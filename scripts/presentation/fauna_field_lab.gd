extends Node3D
## FAUNA FIELD LAB — verification stand for FaunaField.
##
## Gentle sine terrain (400x400 grid mesh displaced by the same height fn
## the FaunaField is given, so creatures must stand ON the slopes, not
## float or sink), sun with shadows, sky-blue env, and the FaunaField
## itself. With --shot: 3 captures at 2.0 / 3.2 / 4.4 s — wide field
## overview, a low hero-cluster closeup (densest multi-species spot the
## scatter produced), and an oblique mid shot — then quit.
##
## Run: Godot --path . res://scenes/fauna_field_lab.tscn -- --shot

const FaunaFieldScript := preload("res://scripts/presentation/fauna_field.gd")

const TERRAIN_SIZE := 400.0
const TERRAIN_DIVS := 96
const SHOT_TIMES := [2.0, 3.2, 4.4]
const SHOT_PATH := "C:/Users/aaron/qwen4/.tmp-fauna-%d.png"

var cam: Camera3D
var field  # FaunaFieldScript.new() — kept untyped so the lab runs even
           # before the global class cache knows FaunaField


## Same function handed to the FaunaField — terrain and fauna must agree.
func _height(x: float, z: float) -> float:
	return sin(x * 0.08) * 1.2 + cos(z * 0.06) * 1.5


func _ready() -> void:
	_build_terrain()
	_build_sky()
	cam = Camera3D.new()
	cam.fov = 60.0
	cam.position = Vector3(-30.0, 34.0, -42.0)
	add_child(cam)
	cam.look_at(Vector3(4.0, 0.0, 55.0))

	field = FaunaFieldScript.new()
	field.name = "FaunaField"
	add_child(field)
	field.setup(Callable(self, "_height"), 20261212)

	for inst in field.get_instances():
		print("  prop %s at %s scale %.3f" % [
			str(inst.get_meta("species")).rpad(16), str(inst.position),
			float(inst.get_meta("scale", 1.0))])
	print("FAUNA FIELD LAB READY — user args: ", OS.get_cmdline_user_args())

	var uargs := OS.get_cmdline_user_args()
	if "--terraincam" in uargs:
		cam.position = Vector3(0.0, 120.0, 10.0)
		cam.look_at(Vector3(0.0, 0.0, 10.0))
		await get_tree().create_timer(1.5).timeout
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(
			"C:/Users/aaron/qwen4/.tmp-fauna-terrain.png")
		get_tree().quit()
	elif "--shot" in uargs:
		await _shots()


# ------------------------------------------------------------- stage ----

## Grid mesh displaced by _height(), smooth normals, toon soil.
func _build_terrain() -> void:
	var row := TERRAIN_DIVS + 1
	var verts := PackedVector3Array()
	verts.resize(row * row)
	for j in range(row):
		var z := -TERRAIN_SIZE * 0.5 + TERRAIN_SIZE * float(j) / float(TERRAIN_DIVS)
		for i in range(row):
			var x := -TERRAIN_SIZE * 0.5 + TERRAIN_SIZE * float(i) / float(TERRAIN_DIVS)
			verts[j * row + i] = Vector3(x, _height(x, z), z)
	var idx := PackedInt32Array()
	for j in range(TERRAIN_DIVS):
		for i in range(TERRAIN_DIVS):
			var a := j * row + i
			var b := a + 1
			var c := a + row
			var d := c + 1
			var nrm := (verts[c] - verts[a]).cross(verts[b] - verts[a])
			# Godot front faces = CLOCKWISE seen from the visible side, so
			# an upward normal needs the opposite of the CCW (a,c,b) order.
			if nrm.y >= 0.0:
				idx.append_array(PackedInt32Array([a, b, c, b, d, c]))
			else:
				idx.append_array(PackedInt32Array([a, c, b, b, c, d]))
	var norms := PackedVector3Array()
	norms.resize(verts.size())
	for t in range(idx.size() / 3):
		var ia := idx[t * 3]
		var ib := idx[t * 3 + 1]
		var ic := idx[t * 3 + 2]
		var fn := (verts[ib] - verts[ia]).cross(verts[ic] - verts[ia]).normalized()
		norms[ia] = norms[ia] + fn
		norms[ib] = norms[ib] + fn
		norms[ic] = norms[ic] + fn
	for k in range(norms.size()):
		norms[k] = norms[k].normalized()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.name = "Terrain"
	mi.mesh = am
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.5, 0.41, 0.28)  # soil
	NatureLoader.toonify(mat)
	mi.material_override = mat
	add_child(mi)


func _build_sky() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, 38.0, 0.0)
	sun.light_energy = 1.0
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 220.0
	add_child(sun)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.6, 0.72, 0.88)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.58, 0.62, 0.72)
	env.ambient_light_energy = 0.45
	we.environment = env
	add_child(we)


# ----------------------------------------------------------- capture ----

## Densest multi-species neighbourhood in the scatter — the closeup aim.
func _find_cluster() -> Vector3:
	var insts: Array = field.get_instances()
	var best_seen := 0
	var best_sum := Vector3.ZERO
	var best_cnt := 0
	for i in range(insts.size()):
		var pi: Vector3 = (insts[i] as Node3D).position
		var seen := {}
		var sum := Vector3.ZERO
		var cnt := 0
		for o in range(insts.size()):
			var q: Vector3 = (insts[o] as Node3D).position
			if Vector2(pi.x - q.x, pi.z - q.z).length() <= 18.0:
				seen[str((insts[o] as Node3D).get_meta("species", "?"))] = true
				sum = sum + q
				cnt += 1
		if cnt >= 3 and seen.size() > best_seen:
			best_seen = seen.size()
			best_sum = sum
			best_cnt = cnt
	if best_seen >= 3:
		var at := best_sum / float(best_cnt)
		print("FAUNA LAB — hero cluster: %d species near (%.1f, %.1f)" % [
			best_seen, at.x, at.z])
		return at
	return Vector3(0.0, 0.0, 50.0)


func _shots() -> void:
	var look := _find_cluster()
	var poses := [
		[Vector3(-30.0, 34.0, -42.0), Vector3(4.0, 0.0, 55.0)],
		[look + Vector3(-11.0, 6.0, -12.0), look + Vector3(0.0, 1.0, 0.0)],
		[look + Vector3(17.0, 10.0, -15.0), look + Vector3(-2.0, 0.5, 7.0)],
	]
	var t_prev := 0.0
	for k in range(3):
		var t: float = SHOT_TIMES[k]
		await get_tree().create_timer(t - t_prev).timeout
		t_prev = t
		cam.position = poses[k][0]
		cam.look_at(poses[k][1])
		if DisplayServer.get_name() == "headless":
			print("FAUNA SHOT %d skipped (headless)" % k)
			continue
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var err := img.save_png(SHOT_PATH % k)
		print("FAUNA SHOT %d err=%d size=%s cam=%s" % [
			k, err, str(img.get_size()), str(cam.position)])
	print("FAUNA FIELD CAPTURED 3 FRAMES")
	get_tree().quit()
