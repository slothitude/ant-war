extends Node3D

## WALKING ANT LAB — the proven kernel walker (predictive stepping, tripod
## gait, 2-bone IK) in the real project, scattering third-party nature assets
## through NatureLoader (runtime GLTF — no .import pipeline in this build).
## Run: Godot --path . res://scenes/walking_ant_lab.tscn -- --shot

const WALK_SPEED := 1.1
const STEP_TIME := 0.24
const STEP_THRESHOLD := 0.65
const LIFT := 0.3
const GROUND_Y := -0.55

const FEMUR := 0.78
const TIBIA := 1.1

# Body sway: tripod weight exchange rocks the body (roll + yaw + lateral
# shift), one full sway per gait cycle (2 x STEP_TIME).
const SWAY_ROLL := 0.10   # rad ~ 6 deg of side-roll
const SWAY_YAW := 0.06    # rad ~ 3.5 deg of shoulder-wiggle
const SWAY_SIDE := 0.07   # m lateral shift toward the planted tripod

# Terrain: gentle FBM hills. terrain_h() is the analytic ground truth — the
# mesh AND its collision are built from it; the walking ant then raycasts the
# live physics scene (terrain body + NatureLoader trimeshes) so feet climb
# rocks and the body rides the ground.
const TERRAIN_MIN := Vector2(-80, -40)
const TERRAIN_MAX := Vector2(80, 140)
const TERRAIN_SEG := 96
const TERRAIN_AMP := 1.0

var noise := FastNoiseLite.new()

const MK := NatureLoader.MEGAKIT
const KK := NatureLoader.KAYKIT

const PAL_TREES := [MK + "CommonTree_2.gltf", MK + "CommonTree_3.gltf",
	MK + "CommonTree_5.gltf"]
const PAL_GIANTS := [MK + "TwistedTree_3.gltf", MK + "TwistedTree_1.gltf"]
const PAL_DEAD := [MK + "DeadTree_1.gltf", MK + "DeadTree_2.gltf"]
const PAL_BUSH := [MK + "Bush_Common_Flowers.gltf", MK + "Bush_Common.gltf"]
const PAL_GRASS := [MK + "Grass_Common_Tall.gltf", MK + "Grass_Wispy_Tall.gltf"]
const PAL_FERN := [MK + "Fern_1.gltf"]
const PAL_SHROOM := [MK + "Mushroom_Common.gltf", MK + "Mushroom_Laetiporus.gltf"]
const PAL_ROCK := [MK + "Rock_Medium_1.gltf", MK + "Rock_Medium_2.gltf",
	MK + "Rock_Medium_3.gltf"]
const PAL_KROCK := [KK + "Rock_3_A_Color1.gltf", KK + "Rock_3_B_Color1.gltf",
	KK + "Rock_1_A_Color1.gltf"]
const PAL_PEBBLE := [MK + "Pebble_Round_1.gltf", MK + "Pebble_Round_2.gltf",
	MK + "Pebble_Round_3.gltf", MK + "Pebble_Round_4.gltf",
	MK + "Pebble_Round_5.gltf"]

var shell_mat := StandardMaterial3D.new()
var leg_mat := StandardMaterial3D.new()
var eye_mat := StandardMaterial3D.new()
var hair_mat := StandardMaterial3D.new()
var ground_mat := StandardMaterial3D.new()

var body_root: Node3D
var leg_rigs := []
var walk_dir := Vector3.BACK  # the ant faces +Z; Godot FORWARD is -Z
var body_pos := Vector3.ZERO
var gait_clock := 0.0

var mesh_femur: SphereMesh
var mesh_tibia: SphereMesh
var mesh_knee: SphereMesh
var cyl_femur: CylinderMesh
var cyl_tibia: CylinderMesh

var cam: Camera3D
var closeup_mode := false


func _ready() -> void:
	shell_mat.albedo_color = Color(0.23, 0.09, 0.04)
	shell_mat.roughness = 0.35
	leg_mat.albedo_color = Color(0.16, 0.07, 0.03)
	leg_mat.roughness = 0.4
	eye_mat.albedo_color = Color(0.0, 0.0, 0.0)
	eye_mat.roughness = 0.05
	hair_mat.albedo_color = Color(0.35, 0.18, 0.08)
	hair_mat.roughness = 0.8
	ground_mat.albedo_color = Color(0.55, 0.45, 0.3)
	# XIII look: banded toon lighting on everything the ant owns too.
	NatureLoader.toonify(shell_mat)
	NatureLoader.toonify(leg_mat)
	NatureLoader.toonify(hair_mat)
	NatureLoader.toonify(ground_mat)

	noise.seed = 20261212
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.02
	noise.fractal_octaves = 3
	_build_terrain()
	# Blender-baked soil texture (tools/bake_ground_texture.py), mapped 1:1
	# across the whole terrain via the mesh UVs.
	var soil := Image.load_from_file(
		ProjectSettings.globalize_path("res://assets/ground/ground_soil.png"))
	if soil != null:
		soil.generate_mipmaps()
		ground_mat.albedo_texture = ImageTexture.create_from_image(soil)
		ground_mat.albedo_color = Color.WHITE

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	sun.light_energy = 4.0
	sun.shadow_enabled = true
	add_child(sun)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.45, 0.55, 0.65)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.78, 0.85)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	cam = Camera3D.new()
	add_child(cam)

	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	_build_environment(rng)

	body_root = Node3D.new()
	body_root.name = "Body"
	add_child(body_root)
	_build_body()

	var attach := [
		{"x": 0.24, "z": 0.95, "pole_out": 1.5, "fwd": 0.55},
		{"x": 0.26, "z": 0.55, "pole_out": 1.7, "fwd": 0.0},
		{"x": 0.24, "z": 0.15, "pole_out": 1.5, "fwd": -0.55},
	]
	var idx := 0
	for side in [1.0, -1.0]:
		for a in attach:
			leg_rigs.append(_build_leg(side, a["x"], a["z"], a["pole_out"],
				0.0 if (idx % 2) == 0 else 1.0, a["fwd"]))
			idx += 1

	print("WALKING ANT LAB READY — real assets, walking forward at ", WALK_SPEED)
	print("USER ARGS: ", OS.get_cmdline_user_args(), " | ALL: ", OS.get_cmdline_args())

	if "--shot" in OS.get_cmdline_user_args():
		for k in range(3):
			await get_tree().create_timer(2.0 + k * 1.2).timeout
			var img := get_viewport().get_texture().get_image()
			var err := img.save_png("C:/Users/aaron/qwen4/.tmp-env-%d.png" % k)
			print("FRAME %d save err=%s size=%s" % [k, err, img.get_size()])
		print("ENV CAPTURED 3 FRAMES")
		# Bonus portrait frame with the closeup framing, same run.
		closeup_mode = true
		await get_tree().create_timer(0.5).timeout
		var cu := get_viewport().get_texture().get_image()
		cu.save_png("C:/Users/aaron/qwen4/.tmp-ant-closeup.png")
		print("CLOSEUP CAPTURED")
		get_tree().quit()


func _build_body() -> void:
	_ellipsoid(body_root, "Abdomen", Vector3(0, 0.42, -1.35),
		Vector3(0.62, 0.55, 1.25))
	_ellipsoid(body_root, "Petiole", Vector3(0, 0.3, -0.15),
		Vector3(0.16, 0.18, 0.28))
	_ellipsoid(body_root, "Thorax", Vector3(0, 0.33, 0.75),
		Vector3(0.36, 0.36, 0.85))
	_ellipsoid(body_root, "Head", Vector3(0, 0.32, 1.75),
		Vector3(0.42, 0.38, 0.5))
	for s in [1.0, -1.0]:
		_ellipsoid(body_root, "Eye%s" % s, Vector3(s * 0.3, 0.55, 2.0),
			Vector3(0.09, 0.11, 0.11), eye_mat)
		_chain(body_root, Vector3(s * 0.16, 0.62, 2.05),
			Vector3(s * 0.4, 1.15, 2.5), 0.05, 8)
		_chain(body_root, Vector3(s * 0.4, 1.15, 2.5),
			Vector3(s * 0.5, 1.05, 3.1), 0.03, 6)
		_chain(body_root, Vector3(s * 0.08, 0.2, 2.1),
			Vector3(s * 0.25, 0.1, 2.5), 0.04, 5)
		# Mandible: two solid segments curving forward-inward from the head;
		# the tips of the pair nearly meet over the mouth point.
		_limb(body_root, Vector3(s * 0.18, 0.3, 2.12),
			Vector3(s * 0.26, 0.2, 2.5), 0.02, 0.038)
		_limb(body_root, Vector3(s * 0.26, 0.2, 2.5),
			Vector3(s * 0.06, 0.16, 2.72), 0.006, 0.02)
	# Mouth: small dark ball tucked between the mandible tips.
	_ellipsoid(body_root, "Mouth", Vector3(0, 0.22, 2.55),
		Vector3(0.1, 0.08, 0.1), eye_mat)
	_build_hairs()


func _build_hairs() -> void:
	# Little body hairs: tiny sphere-chains springing off the shell, swept
	# back and outward (real ants are hairy — it breaks up the silhouette).
	var hairs := [
		# abdomen — two rows per side, swept back
		[Vector3(0.3, 0.62, -1.7), Vector3(0.52, 0.86, -1.95)],
		[Vector3(0.42, 0.5, -1.45), Vector3(0.68, 0.66, -1.62)],
		[Vector3(0.46, 0.34, -1.1), Vector3(0.74, 0.42, -1.2)],
		[Vector3(0.4, 0.2, -0.85), Vector3(0.66, 0.2, -0.9)],
		[Vector3(0.28, 0.66, -1.05), Vector3(0.44, 0.94, -1.18)],
		[Vector3(0.2, 0.7, -1.5), Vector3(0.3, 1.0, -1.62)],
		# thorax — top crest and flanks
		[Vector3(0.14, 0.6, 0.5), Vector3(0.22, 0.88, 0.38)],
		[Vector3(0.22, 0.55, 0.85), Vector3(0.38, 0.8, 0.8)],
		[Vector3(0.24, 0.5, 1.1), Vector3(0.42, 0.72, 1.1)],
		[Vector3(0.2, 0.42, 0.3), Vector3(0.36, 0.56, 0.16)],
		# head — crown fringe
		[Vector3(0.16, 0.55, 1.95), Vector3(0.26, 0.8, 2.0)],
		[Vector3(0.2, 0.5, 2.1), Vector3(0.34, 0.7, 2.22)],
	]
	for h in hairs:
		_chain(body_root, h[0], h[1], 0.016, 5, hair_mat)
		_chain(body_root, Vector3(-h[0].x, h[0].y, h[0].z),
			Vector3(-h[1].x, h[1].y, h[1].z), 0.016, 5, hair_mat)


func _ellipsoid(parent: Node3D, name_: String, pos: Vector3, s: Vector3,
		mat: Material = shell_mat) -> void:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 48
	sm.rings = 24
	mi.mesh = sm
	mi.material_override = mat
	parent.add_child(mi)
	mi.position = pos
	mi.scale = s
	NatureLoader.add_outline(mi, 0.012)


## Static tapered limb segment (mandibles): unit cylinder aimed from→to,
## with per-end radii, outlined like the rest of the body.
func _limb(parent: Node3D, from_: Vector3, to_: Vector3, r0: float,
		r1: float) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r0
	cm.bottom_radius = r1
	cm.height = 1.0
	cm.radial_segments = 10
	mi.mesh = cm
	mi.material_override = leg_mat
	parent.add_child(mi)
	var dir := to_ - from_
	var length := maxf(dir.length(), 0.001)
	dir /= length
	var ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 \
		else Vector3.RIGHT
	var xa := ref.cross(dir).normalized()
	var za := dir.cross(xa).normalized()
	mi.transform = Transform3D(Basis(xa, dir, za), (from_ + to_) * 0.5)
	mi.scale = Vector3(1, length, 1)
	NatureLoader.add_outline(mi, 0.01)


func _chain(parent: Node3D, from_: Vector3, to_: Vector3, radius: float,
		count: int, mat: Material = shell_mat) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 12
	mesh.rings = 6
	for k in range(count):
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		parent.add_child(mi)
		mi.position = from_.lerp(to_, float(k) / float(count - 1))


# ------------------------------------------------- environment assets ----

func terrain_h(x: float, z: float) -> float:
	return GROUND_Y + noise.get_noise_2d(x, z) * TERRAIN_AMP


func _build_terrain() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var nx := TERRAIN_SEG
	var nz := TERRAIN_SEG
	var dx := (TERRAIN_MAX.x - TERRAIN_MIN.x) / nx
	var dz := (TERRAIN_MAX.y - TERRAIN_MIN.y) / nz
	var span := TERRAIN_MAX - TERRAIN_MIN
	for iz in range(nz):
		for ix in range(nx):
			var x0 := TERRAIN_MIN.x + ix * dx
			var z0 := TERRAIN_MIN.y + iz * dz
			var p00 := Vector3(x0, terrain_h(x0, z0), z0)
			var p10 := Vector3(x0 + dx, terrain_h(x0 + dx, z0), z0)
			var p11 := Vector3(x0 + dx, terrain_h(x0 + dx, z0 + dz), z0 + dz)
			var p01 := Vector3(x0, terrain_h(x0, z0 + dz), z0 + dz)
			var uv00 := Vector2((x0 - TERRAIN_MIN.x) / span.x,
				(z0 - TERRAIN_MIN.y) / span.y)
			var uv10 := Vector2((x0 + dx - TERRAIN_MIN.x) / span.x,
				(z0 - TERRAIN_MIN.y) / span.y)
			var uv11 := Vector2((x0 + dx - TERRAIN_MIN.x) / span.x,
				(z0 + dz - TERRAIN_MIN.y) / span.y)
			var uv01 := Vector2((x0 - TERRAIN_MIN.x) / span.x,
				(z0 + dz - TERRAIN_MIN.y) / span.y)
			st.set_uv(uv00); st.add_vertex(p00)
			st.set_uv(uv10); st.add_vertex(p10)
			st.set_uv(uv11); st.add_vertex(p11)
			st.set_uv(uv00); st.add_vertex(p00)
			st.set_uv(uv11); st.add_vertex(p11)
			st.set_uv(uv01); st.add_vertex(p01)
	st.generate_normals()
	var mesh := st.commit()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = ground_mat
	add_child(mi)
	# Collision: trimesh from the same faces the ant will raycast.
	var faces := PackedVector3Array()
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx_v: Variant = arrays[Mesh.ARRAY_INDEX]
	if idx_v == null:
		faces = verts  # triangle soup: verts already come in face order
	else:
		var idx: PackedInt32Array = idx_v
		for i in range(0, idx.size(), 3):
			faces.append(verts[idx[i]])
			faces.append(verts[idx[i + 1]])
			faces.append(verts[idx[i + 2]])
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)


## Live physics ground height under (x, z): ray straight down through the
## terrain AND every asset collider — the ant walks on the world as-is.
## max_y caps what counts as ground: anything higher (grass blades, canopy)
## is ignored so feet never teleport onto foliage.
func _ray_ground(x: float, z: float, from_y: float, max_y := INF) -> float:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(x, from_y, z), Vector3(x, GROUND_Y - 4.0, z))
	var hit := space.intersect_ray(q)
	if hit.is_empty() or hit.position.y > max_y:
		return terrain_h(x, z)
	return hit.position.y


func _build_environment(rng: RandomNumberGenerator) -> void:
	var env_root := Node3D.new()
	env_root.name = "Environment"
	add_child(env_root)
	# (palette, count, height range, keep-out from the ant's walking line)
	_scatter_pal(env_root, rng, PAL_TREES, 7, 50.0, 75.0, 14.0)
	_scatter_pal(env_root, rng, PAL_GIANTS, 2, 60.0, 85.0, 16.0)
	_scatter_pal(env_root, rng, PAL_DEAD, 3, 40.0, 60.0, 12.0)
	_scatter_pal(env_root, rng, PAL_BUSH, 20, 3.5, 7.0, 3.5)
	_scatter_pal(env_root, rng, PAL_GRASS, 80, 3.0, 6.5, 2.5)
	_scatter_pal(env_root, rng, PAL_FERN, 7, 4.5, 6.5, 6.0)
	_scatter_pal(env_root, rng, PAL_SHROOM, 16, 1.0, 3.0, 2.0)
	_scatter_pal(env_root, rng, PAL_ROCK, 10, 2.0, 6.0, 5.0)
	_scatter_pal(env_root, rng, PAL_KROCK, 8, 1.5, 4.0, 5.0)
	_scatter_pal(env_root, rng, PAL_PEBBLE, 45, 0.5, 1.8, 1.5)


func _scatter_pal(parent: Node3D, rng: RandomNumberGenerator, pal: Array,
		count: int, h_min: float, h_max: float, keep_x: float) -> void:
	for i in range(count):
		var path: String = pal[rng.randi_range(0, pal.size() - 1)]
		var pos := _scatter(rng, 38.0, 120.0, keep_x)
		var h: float = rng.randf_range(h_min, h_max)
		var yaw: float = rng.randf_range(0.0, 360.0)
		NatureLoader.spawn(parent, path, pos, h, yaw)


func _scatter(rng: RandomNumberGenerator, spread_x: float, spread_z: float,
		keep_x: float) -> Vector3:
	var pos := Vector3.ZERO
	for _try in range(24):
		pos = Vector3(rng.randf_range(-spread_x, spread_x),
			0.0, rng.randf_range(-8.0, spread_z))
		if abs(pos.x) >= keep_x:
			pos.y = terrain_h(pos.x, pos.z)
			return pos
	pos.y = terrain_h(pos.x, pos.z)
	return pos  # gave up keeping clear — take it


# ------------------------------------------------------------ legs ----

func _build_leg(side: float, hx: float, hz: float, pole_out: float,
		tripod: float, fwd: float) -> Dictionary:
	var rig := {
		"side": side, "hx": hx, "hz": hz, "pole_out": pole_out,
		"fwd": fwd, "tripod": tripod, "spheres": [], "planted": Vector3.ZERO,
		"swing_from": Vector3.ZERO, "swing_to": Vector3.ZERO,
		"swing_t": 0.0, "knee_ball": null,
	}
	if mesh_femur == null:
		mesh_femur = SphereMesh.new()
		mesh_femur.radius = 0.075
		mesh_femur.height = 0.15
		mesh_femur.radial_segments = 12
		mesh_femur.rings = 6
		mesh_tibia = SphereMesh.new()
		mesh_tibia.radius = 0.06
		mesh_tibia.height = 0.12
		mesh_tibia.radial_segments = 12
		mesh_tibia.rings = 6
		mesh_knee = SphereMesh.new()
		mesh_knee.radius = 0.1
		mesh_knee.height = 0.2
		mesh_knee.radial_segments = 12
		mesh_knee.rings = 6
		# Solid limb cylinders (height 1, Y axis — stretched + aimed per
		# frame). Sphere chains left gaps that read as droplets.
		cyl_femur = CylinderMesh.new()
		cyl_femur.top_radius = 0.03
		cyl_femur.bottom_radius = 0.05
		cyl_femur.height = 1.0
		cyl_femur.radial_segments = 10
		cyl_tibia = CylinderMesh.new()
		cyl_tibia.top_radius = 0.008
		cyl_tibia.bottom_radius = 0.03
		cyl_tibia.height = 1.0
		cyl_tibia.radial_segments = 10
	var fem := MeshInstance3D.new()
	fem.mesh = cyl_femur
	fem.material_override = leg_mat
	add_child(fem)
	NatureLoader.add_outline(fem, 0.012)
	rig["spheres"].append(fem)
	var tib := MeshInstance3D.new()
	tib.mesh = cyl_tibia
	tib.material_override = leg_mat
	add_child(tib)
	NatureLoader.add_outline(tib, 0.008)
	rig["spheres"].append(tib)
	var foot := MeshInstance3D.new()
	foot.mesh = mesh_tibia
	foot.material_override = leg_mat
	add_child(foot)
	rig["spheres"].append(foot)
	var knee_ball := MeshInstance3D.new()
	knee_ball.mesh = mesh_knee
	knee_ball.material_override = leg_mat
	add_child(knee_ball)
	NatureLoader.add_outline(knee_ball, 0.014)
	rig["knee_ball"] = knee_ball

	var hip0 := _hip_world(Vector3.ZERO)
	rig["planted"] = Vector3(hip0.x + side * 0.45, GROUND_Y, hip0.z)
	return rig


func _hip_world(local: Vector3) -> Vector3:
	return body_pos + Vector3(local.x, 0.28, local.z)


## Aim a unit-height Y-axis cylinder mesh along from_→to_ (solid limbs).
func _aim_cylinder(mi: MeshInstance3D, from_: Vector3, to_: Vector3) -> void:
	var dir := to_ - from_
	var length := maxf(dir.length(), 0.001)
	dir /= length
	var ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 \
		else Vector3.RIGHT
	var xa := ref.cross(dir).normalized()
	var za := dir.cross(xa).normalized()
	mi.transform = Transform3D(Basis(xa, dir, za), (from_ + to_) * 0.5)
	mi.scale = Vector3(1, length, 1)


func _solve_knee(hip: Vector3, foot: Vector3, pole_dir: Vector3) -> Vector3:
	var to_foot := foot - hip
	var d: float = clamp(to_foot.length(), 0.05, FEMUR + TIBIA - 0.02)
	var dir := to_foot / d
	var a := (FEMUR * FEMUR - TIBIA * TIBIA + d * d) / (2.0 * d)
	var h := sqrt(max(FEMUR * FEMUR - a * a, 0.0001))
	var pole := pole_dir - dir * pole_dir.dot(dir)
	if pole.length() < 0.001:
		pole = Vector3(0, 0, 1)
	return hip + dir * a + pole.normalized() * h


func _process(delta: float) -> void:
	gait_clock += delta
	body_pos += walk_dir * WALK_SPEED * delta
	# Body rides the live ground (terrain + rocks via raycast), with bob.
	var ground_y := _ray_ground(body_pos.x, body_pos.z, body_pos.y + 1.5,
		body_pos.y + 0.8)
	body_pos.y = ground_y
	# Sway: weight rocks toward the planted tripod; one full sway per gait
	# cycle. Feet stay planted (world-space IK) — the body sways above them.
	var sway: float = sin(gait_clock * PI / STEP_TIME)
	body_root.position = body_pos + Vector3(sway * SWAY_SIDE, 0.0, 0.0)
	body_root.position.y = ground_y \
		+ 0.03 * abs(sin(gait_clock * PI / (STEP_TIME * 2.0)))
	body_root.rotation.z = sway * SWAY_ROLL
	body_root.rotation.y = cos(gait_clock * PI / STEP_TIME) * SWAY_YAW

	var swing_budget := 0
	for rig in leg_rigs:
		var side: float = rig["side"]
		var hip := body_pos + Vector3(side * rig["hx"], 0.28, rig["hz"])
		var rest_x: float = hip.x + side * 0.78
		var rest_z: float = hip.z + rig["fwd"] * 0.55
		var rest := Vector3(rest_x, _ray_ground(rest_x, rest_z,
				hip.y + 1.0, hip.y + 0.6), rest_z)
		var lead := walk_dir * (STEP_TIME * 0.5 * WALK_SPEED)
		var tgt_x := rest.x + lead.x
		var tgt_z := rest.z + lead.z
		var target := Vector3(tgt_x, _ray_ground(tgt_x, tgt_z,
				hip.y + 1.0, hip.y + 0.6), tgt_z)
		var other_swinging := false
		for other in leg_rigs:
			if other != rig and other["tripod"] == rig["tripod"] \
					and other["swing_t"] > 0.0:
				other_swinging = true
				break
		if rig["swing_t"] > 0.0:
			rig["swing_t"] -= delta
			var k: float = 1.0 - max(rig["swing_t"], 0.0) / STEP_TIME
			rig["planted"] = rig["swing_from"].lerp(rig["swing_to"], k)
			rig["planted"].y = rig["planted"].y + sin(k * PI) * LIFT
			if rig["swing_t"] <= 0.0:
				rig["planted"] = rig["swing_to"]
				rig["swing_t"] = 0.0
		elif (rig["planted"] - target).length() > STEP_THRESHOLD \
				and not other_swinging and swing_budget < 2:
			rig["swing_from"] = rig["planted"]
			rig["swing_to"] = target
			rig["swing_t"] = STEP_TIME
			swing_budget += 1

		var foot: Vector3 = rig["planted"]
		if rig["swing_t"] > 0.0:
			var k: float = 1.0 - rig["swing_t"] / STEP_TIME
			foot = rig["swing_from"].lerp(rig["swing_to"], k)
			foot.y += sin(k * PI) * LIFT

		var pole := Vector3(side * rig["pole_out"], 0.4, 0.0)
		var knee := _solve_knee(hip, foot, pole)

		var femur_cyl: MeshInstance3D = rig["spheres"][0]
		var tibia_cyl: MeshInstance3D = rig["spheres"][1]
		var foot_ball: MeshInstance3D = rig["spheres"][2]
		_aim_cylinder(femur_cyl, hip, knee)
		_aim_cylinder(tibia_cyl, knee, foot)
		rig["knee_ball"].global_position = knee
		foot_ball.global_position = foot

	var cam_target := body_pos + Vector3(0, 0.2, 1.2)
	var cam_want := body_pos + Vector3(-4.0, 4.2, -5.5)
	if closeup_mode:
		# Portrait: head-and-mouth in frame with the whole ant readable.
		cam_target = body_pos + Vector3(0, 0.3, 1.3)
		cam_want = body_pos + Vector3(-2.2, 1.6, -2.8)
	cam.global_position = cam.global_position.lerp(cam_want, 1.5 * delta)
	cam.look_at(cam_target)
