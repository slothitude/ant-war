extends Node3D

## CREATURES LAB — a beetle (left) and a spider (right) walking side by side,
## both built on the proven walking-ant kernel: world-space planted feet,
## predictive stepping, analytic 2-bone IK, sphere-chain limb meshes.
## NO keyframes, NO AnimationPlayer — every frame is solved procedurally.
## Run: Godot --path . res://scenes/creature_lab.tscn -- --shot

const GROUND_Y := -0.55
const WEAVE_AMP := 0.2     # rad — walk-dir yaw wanders +/- this, slowly
const WEAVE_SPEED := 0.35  # how fast the wander itself oscillates

# ------------------------------------------------------------- beetle ----
# Left creature (x=-6): domed elytra shell, short stout legs, slow heavy gait.
const B_WALK_SPEED := 0.7
const B_STEP_TIME := 0.34
const B_STEP_THRESHOLD := 0.42
const B_LIFT := 0.12
const B_FEMUR := 0.45
const B_TIBIA := 0.6
const B_HIP_Y := -0.18
const B_REST_OUT := 0.5
const B_FWD_SCALE := 0.55
const B_POLE_Y := 0.55
const B_SWAY_ROLL := 0.07
const B_SWAY_YAW := 0.04
const B_SWAY_SIDE := 0.045
const B_BOB := 0.02        # slow heavy body bob (the ant uses 0.03, faster)
const B_BUDGET := 2
const B_LEG_R := 0.07

# ------------------------------------------------------------- spider ----
# Right creature (x=+6): small round body, 8 long thin legs, knees arched
# HIGH above the body (pole vector mostly +Y), alternating tetrapod gait.
const S_WALK_SPEED := 1.4
const S_STEP_TIME := 0.20
const S_STEP_THRESHOLD := 0.5
const S_LIFT := 0.35
const S_FEMUR := 1.0
const S_TIBIA := 1.4
const S_LEG_R := 0.045
const S_HIP_Y := 0.46
const S_REST_OUT := 0.8
const S_FWD_SCALE := 0.85
const S_POLE_Y := 1.0      # pole mostly up -> knees arch over the body
const S_SWAY_ROLL := 0.05
const S_SWAY_YAW := 0.03
const S_SWAY_SIDE := 0.03
const S_BOB := 0.03
const S_BUDGET := 4

var b_shell_mat := StandardMaterial3D.new()
var b_body_mat := StandardMaterial3D.new()
var b_leg_mat := StandardMaterial3D.new()
var s_body_mat := StandardMaterial3D.new()
var s_leg_mat := StandardMaterial3D.new()
var eye_mat := StandardMaterial3D.new()
var ground_mat := StandardMaterial3D.new()

var critters := []
var cam: Camera3D


func _ready() -> void:
	b_shell_mat.albedo_color = Color(0.045, 0.10, 0.055)  # dark green-black
	b_shell_mat.roughness = 0.25
	b_body_mat.albedo_color = Color(0.07, 0.06, 0.04)
	b_body_mat.roughness = 0.6
	b_leg_mat.albedo_color = Color(0.08, 0.06, 0.045)
	b_leg_mat.roughness = 0.5
	s_body_mat.albedo_color = Color(0.13, 0.085, 0.055)  # dark brown-black
	s_body_mat.roughness = 0.95                           # matte
	s_leg_mat.albedo_color = Color(0.11, 0.07, 0.05)
	s_leg_mat.roughness = 0.9
	eye_mat.albedo_color = Color(0.0, 0.0, 0.0)
	eye_mat.roughness = 0.05
	ground_mat.albedo_color = Color(0.5, 0.41, 0.28)      # soil

	var ground := MeshInstance3D.new()
	var gplane := PlaneMesh.new()
	gplane.size = Vector2(400, 400)
	ground.mesh = gplane
	ground.material_override = ground_mat
	ground.position.y = GROUND_Y
	add_child(ground)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	sun.light_energy = 4.0
	sun.shadow_enabled = true
	add_child(sun)

	cam = Camera3D.new()
	cam.position = Vector3(0.0, 5.0, -12.0)
	add_child(cam)

	# -- beetle: alternating tripod, ant-style gate (same-group takes turns) --
	var beetle := _make_critter("Beetle", -6.0, B_WALK_SPEED, B_STEP_TIME,
		B_STEP_THRESHOLD, B_LIFT, B_FEMUR, B_TIBIA, B_HIP_Y, B_REST_OUT,
		B_FWD_SCALE, B_POLE_Y, B_SWAY_ROLL, B_SWAY_YAW, B_SWAY_SIDE, B_BOB,
		B_BUDGET, "same", B_LEG_R, 0.0)
	_build_beetle_body(beetle["root"])
	var b_attach := [
		{"x": 0.28, "z": 0.62, "pole_out": 1.3, "fwd": 1.0},
		{"x": 0.3, "z": 0.1, "pole_out": 1.5, "fwd": 0.0},
		{"x": 0.28, "z": -0.45, "pole_out": 1.3, "fwd": -1.0},
	]
	var idx := 0
	for side in [1.0, -1.0]:
		for a in b_attach:
			beetle["legs"].append(_build_leg(beetle, side, a["x"], a["z"],
				a["pole_out"], float(idx % 2), a["fwd"]))
			idx += 1
	critters.append(beetle)

	# -- spider: alternating tetrapod, groups {L1,L3,R2,R4} / {L2,L4,R1,R3} --
	# group of a leg = (pair + side offset) % 2, so left pairs 0,2 and right
	# pairs 1,3 share group A — exactly the tetrapod split above.
	var spider := _make_critter("Spider", 6.0, S_WALK_SPEED, S_STEP_TIME,
		S_STEP_THRESHOLD, S_LIFT, S_FEMUR, S_TIBIA, S_HIP_Y, S_REST_OUT,
		S_FWD_SCALE, S_POLE_Y, S_SWAY_ROLL, S_SWAY_YAW, S_SWAY_SIDE, S_BOB,
		S_BUDGET, "cross", S_LEG_R, 2.1)
	_build_spider_body(spider["root"])
	var s_attach := [
		{"x": 0.22, "z": 0.58, "pole_out": 0.15, "fwd": 1.0},
		{"x": 0.24, "z": 0.28, "pole_out": 0.12, "fwd": 0.35},
		{"x": 0.24, "z": -0.1, "pole_out": 0.12, "fwd": -0.35},
		{"x": 0.22, "z": -0.44, "pole_out": 0.15, "fwd": -1.0},
	]
	for side in [1.0, -1.0]:
		var off := 0
		if side < 0.0:
			off = 1
		for p in range(s_attach.size()):
			var a = s_attach[p]
			spider["legs"].append(_build_leg(spider, side, a["x"], a["z"],
				a["pole_out"], float((p + off) % 2), a["fwd"]))
	critters.append(spider)

	print("CREATURES LAB READY — beetle (tripod) + spider (tetrapod), both procedural")
	print("USER ARGS: ", OS.get_cmdline_user_args(), " | ALL: ", OS.get_cmdline_args())

	var uargs := OS.get_cmdline_user_args()
	if "--shot" in uargs or "shot" in uargs:
		for k in range(3):
			await get_tree().create_timer(2.0 + k * 1.2).timeout
			var img := get_viewport().get_texture().get_image()
			var err := img.save_png("C:/Users/aaron/qwen4/.tmp-creatures-%d.png" % k)
			print("FRAME %d save err=%s size=%s" % [k, err, img.get_size()])
		print("CREATURES CAPTURED 3 FRAMES")
		get_tree().quit()


# ------------------------------------------------------------- bodies ----

func _build_beetle_body(root: Node3D) -> void:
	# front is +Z; small abdomen tucked under the domed shell
	_ellipsoid(root, "Abdomen", Vector3(0, -0.24, -0.62),
		Vector3(0.34, 0.26, 0.8), b_body_mat)
	_ellipsoid(root, "Thorax", Vector3(0, -0.1, 0.42),
		Vector3(0.3, 0.24, 0.42), b_body_mat)
	_ellipsoid(root, "Pronotum", Vector3(0, -0.07, 0.0),
		Vector3(0.4, 0.28, 0.42), b_shell_mat)
	_ellipsoid(root, "Head", Vector3(0, -0.14, 0.86),
		Vector3(0.2, 0.18, 0.24), b_body_mat)
	for s in [1.0, -1.0]:
		# domed elytra: two squashed spheres meeting at the midline
		_ellipsoid(root, "Elytra%s" % s, Vector3(s * 0.16, -0.03, -0.5),
			Vector3(0.29, 0.29, 1.15), b_shell_mat)
		_ellipsoid(root, "Eye%s" % s, Vector3(s * 0.1, -0.06, 1.05),
			Vector3(0.04, 0.05, 0.04), eye_mat)
		# tiny antennae
		_chain(root, Vector3(s * 0.06, -0.02, 1.0),
			Vector3(s * 0.18, 0.16, 1.35), 0.018, 5, b_body_mat)
		_chain(root, Vector3(s * 0.18, 0.16, 1.35),
			Vector3(s * 0.3, 0.2, 1.7), 0.014, 4, b_body_mat)


func _build_spider_body(root: Node3D) -> void:
	# small round body: cephalothorax forward (+Z), abdomen behind
	_ellipsoid(root, "Ceph", Vector3(0, 0.55, 0.42),
		Vector3(0.3, 0.26, 0.36), s_body_mat)
	_ellipsoid(root, "Pedicel", Vector3(0, 0.56, 0.02),
		Vector3(0.07, 0.07, 0.12), s_body_mat)
	_ellipsoid(root, "Abdomen", Vector3(0, 0.62, -0.42),
		Vector3(0.36, 0.33, 0.46), s_body_mat)
	_ellipsoid(root, "Chel", Vector3(0, 0.5, 0.76),
		Vector3(0.06, 0.05, 0.1), s_body_mat)
	for s in [1.0, -1.0]:
		_ellipsoid(root, "Eye%s" % s, Vector3(s * 0.11, 0.66, 0.68),
			Vector3(0.045, 0.045, 0.045), eye_mat)


func _ellipsoid(parent: Node3D, name_: String, pos: Vector3, s: Vector3,
		mat: Material) -> void:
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


func _chain(parent: Node3D, from_: Vector3, to_: Vector3, radius: float,
		count: int, mat: Material) -> void:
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


# -------------------------------------------------------------- rigging ----

func _make_critter(name_: String, x0: float, speed: float, step_time: float,
		step_thresh: float, lift: float, femur: float, tibia: float,
		hip_y: float, rest_out: float, fwd_scale: float, pole_y: float,
		sway_roll: float, sway_yaw: float, sway_side: float, bob: float,
		budget: int, gate: String, leg_r: float,
		weave_phase: float) -> Dictionary:
	var root := Node3D.new()
	root.name = name_
	add_child(root)
	var mf := SphereMesh.new()
	mf.radius = leg_r
	mf.height = leg_r * 2.0
	mf.radial_segments = 12
	mf.rings = 6
	var mt := SphereMesh.new()
	mt.radius = leg_r * 0.85
	mt.height = leg_r * 1.7
	mt.radial_segments = 12
	mt.rings = 6
	var mk := SphereMesh.new()
	mk.radius = leg_r * 1.3
	mk.height = leg_r * 2.6
	mk.radial_segments = 12
	mk.rings = 6
	var leg_mat: Material = b_leg_mat if gate == "same" else s_leg_mat
	var pos := Vector3(x0, 0.0, 0.0)
	root.position = pos
	return {
		"root": root, "legs": [], "pos": pos, "clock": 0.0,
		"speed": speed, "step_time": step_time, "step_thresh": step_thresh,
		"lift": lift, "femur": femur, "tibia": tibia, "hip_y": hip_y,
		"rest_out": rest_out, "fwd_scale": fwd_scale, "pole_y": pole_y,
		"sway_roll": sway_roll, "sway_yaw": sway_yaw, "sway_side": sway_side,
		"bob": bob, "budget": budget, "gate": gate, "leg_r": leg_r,
		"weave_phase": weave_phase, "mf": mf, "mt": mt, "mk": mk,
		"leg_mat": leg_mat,
	}


func _build_leg(c: Dictionary, side: float, hx: float, hz: float,
		pole_out: float, group: float, fwd: float) -> Dictionary:
	var rig := {
		"side": side, "hx": hx, "hz": hz, "pole_out": pole_out,
		"fwd": fwd, "group": group, "spheres": [], "planted": Vector3.ZERO,
		"swing_from": Vector3.ZERO, "swing_to": Vector3.ZERO,
		"swing_t": 0.0, "knee_ball": null,
	}
	var leg_r: float = c["leg_r"]
	rig["n_fem"] = clampi(int(ceil(c["femur"] / (leg_r * 1.6))) + 1, 3, 24)
	rig["n_tib"] = clampi(int(ceil(c["tibia"] / (leg_r * 1.6))) + 1, 3, 26)
	for k in range(rig["n_fem"]):
		var mi := MeshInstance3D.new()
		mi.mesh = c["mf"]
		mi.material_override = c["leg_mat"]
		add_child(mi)
		rig["spheres"].append(mi)
	for k in range(rig["n_tib"]):
		var mi := MeshInstance3D.new()
		mi.mesh = c["mt"]
		mi.material_override = c["leg_mat"]
		add_child(mi)
		rig["spheres"].append(mi)
	var knee_ball := MeshInstance3D.new()
	knee_ball.mesh = c["mk"]
	knee_ball.material_override = c["leg_mat"]
	add_child(knee_ball)
	rig["knee_ball"] = knee_ball
	# initial plant: straight out from the hip, on the ground
	var hip0: Vector3 = c["pos"] + Vector3(side * hx, c["hip_y"], hz)
	rig["planted"] = Vector3(hip0.x + side * c["rest_out"], GROUND_Y, hip0.z)
	return rig


func _solve_knee(hip: Vector3, foot: Vector3, pole_dir: Vector3,
		femur: float, tibia: float) -> Vector3:
	var to_foot := foot - hip
	var d: float = clamp(to_foot.length(), 0.05, femur + tibia - 0.02)
	var dir := to_foot / d
	var a := (femur * femur - tibia * tibia + d * d) / (2.0 * d)
	var h := sqrt(max(femur * femur - a * a, 0.0001))
	var pole := pole_dir - dir * pole_dir.dot(dir)
	if pole.length() < 0.001:
		pole = Vector3(0, 1, 0)
	return hip + dir * a + pole.normalized() * h


func _rot_y(v: Vector3, s: float, co: float) -> Vector3:
	return Vector3(v.x * co + v.z * s, v.y, -v.x * s + v.z * co)


# --------------------------------------------------------------- walk ----

func _process(delta: float) -> void:
	for c in critters:
		_step_critter(c, delta)
	# one camera framed on BOTH creatures: midpoint target, lerped follow
	if critters.size() == 2:
		var mid: Vector3 = (critters[0]["pos"] + critters[1]["pos"]) * 0.5
		var cam_target := mid + Vector3(0.0, 0.25, 1.5)
		var cam_want := mid + Vector3(0.0, 4.6, -11.5)
		cam.global_position = cam.global_position.lerp(cam_want, 1.2 * delta)
		cam.look_at(cam_target)


func _step_critter(c: Dictionary, delta: float) -> void:
	c["clock"] = c["clock"] + delta
	var clock: float = c["clock"]
	# gentle sine weave in walk direction so they don't march straight
	var yaw: float = WEAVE_AMP * sin(clock * WEAVE_SPEED + c["weave_phase"])
	var ys := sin(yaw)
	var yc := cos(yaw)
	# both creatures face +Z; Godot FORWARD is -Z, so forward = Vector3.BACK
	# (same convention as the walking ant)
	var walk_dir := _rot_y(Vector3.BACK, ys, yc)
	var speed: float = c["speed"]
	c["pos"] = c["pos"] + walk_dir * speed * delta
	var pos: Vector3 = c["pos"]
	var step_time: float = c["step_time"]

	# sway: weight rocks toward the planted side; feet stay planted in world
	# space (the body sways above them). One full sway per gait cycle.
	var sway: float = sin(clock * PI / step_time)
	var side_dir := _rot_y(Vector3(1, 0, 0), ys, yc)
	c["root"].position = pos + side_dir * (sway * c["sway_side"])
	c["root"].position.y = pos.y + c["bob"] * abs(sin(clock * PI / (step_time * 2.0)))
	c["root"].rotation.y = atan2(walk_dir.x, walk_dir.z) \
		+ cos(clock * PI / step_time) * c["sway_yaw"]
	c["root"].rotation.z = sway * c["sway_roll"]

	var swing_budget := 0
	for rig in c["legs"]:
		var side: float = rig["side"]
		var hip := pos + _rot_y(Vector3(side * rig["hx"], c["hip_y"], rig["hz"]), ys, yc)
		var rest := hip + _rot_y(
			Vector3(side * c["rest_out"], 0.0, rig["fwd"] * c["fwd_scale"]), ys, yc)
		rest.y = GROUND_Y
		var lead := walk_dir * (step_time * 0.5 * speed)
		var target := rest + lead

		# gate: beetle (ant-style) — same-group legs take turns;
		# spider — whole tetrapod group swings together, groups alternate.
		var want_together: bool = c["gate"] == "cross"
		var blocking := false
		for other in c["legs"]:
			if other == rig or other["swing_t"] <= 0.0:
				continue
			var together: bool = other["group"] == rig["group"]
			if together != want_together:
				blocking = true
				break

		if rig["swing_t"] > 0.0:
			rig["swing_t"] = rig["swing_t"] - delta
			var k: float = 1.0 - max(rig["swing_t"], 0.0) / step_time
			rig["planted"] = rig["swing_from"].lerp(rig["swing_to"], k)
			rig["planted"].y = GROUND_Y + sin(k * PI) * c["lift"]
			if rig["swing_t"] <= 0.0:
				rig["planted"] = rig["swing_to"]
				rig["planted"].y = GROUND_Y
				rig["swing_t"] = 0.0
		elif (rig["planted"] - target).length() > c["step_thresh"] \
				and not blocking and swing_budget < c["budget"]:
			rig["swing_from"] = rig["planted"]
			rig["swing_to"] = target
			rig["swing_t"] = step_time
			swing_budget += 1

		var foot: Vector3 = rig["planted"]
		# beetle knees bow out-and-up; spider pole is mostly +Y so the long
		# femurs arch high above the body
		var pole := _rot_y(Vector3(side * rig["pole_out"], c["pole_y"], 0.0), ys, yc)
		var knee := _solve_knee(hip, foot, pole, c["femur"], c["tibia"])

		var spheres: Array = rig["spheres"]
		var n_fem: int = rig["n_fem"]
		for k in range(n_fem):
			spheres[k].global_position = hip.lerp(knee, float(k + 1) / float(n_fem + 1))
		rig["knee_ball"].global_position = knee
		var n_tib: int = rig["n_tib"]
		for k in range(n_tib):
			spheres[n_fem + k].global_position = knee.lerp(foot,
				float(k + 1) / float(n_tib + 1))
