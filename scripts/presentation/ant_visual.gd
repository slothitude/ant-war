extends Node3D
class_name AntVisual

## Ant Visual — the kernel ant: sphere-chain body + limbs, translated from
## the proven walking-ant kernel (qwen4/.tmp-minproj/ant_min.gd, 12-11).
## PRESENTATION only: a pure projection of an AntState. The node follows its
## ant every frame via update_from_simulation(); no simulation state lives
## here. Spheres need no orientation, so nothing can misalign (kernel law).

const MODEL_SCALE := 0.3          # kernel rig is ~5 m long; game ants ~1.6 m
const KERNEL_GROUND_Y := -0.55    # kernel: feet touch this local y

# Per-species shell tint (CARPENTER keeps the kernel's near-black shell)
const SPECIES_SHELL := {
	0: Color(0.45, 0.14, 0.06),   # FIRE
	1: Color(0.12, 0.05, 0.02),   # CARPENTER
	2: Color(0.18, 0.22, 0.08),   # LEAF_CUTTER
	3: Color(0.52, 0.30, 0.06),   # ARMY
}

@export var species_id: int = 1

# Shared resources: 40 ants reuse the same meshes and materials.
static var _mesh_cache: Dictionary = {}
static var _mat_cache: Dictionary = {}

var _rig: Node3D
var _body: Node3D
var _legs: Array = []   # [{hip: Node3D, knee: Node3D, side: float, phase: float}]
var _gait_t := 0.0
var _yaw := 0.0

func _ready() -> void:
	_build_rig()

func _build_rig() -> void:
	if _rig:
		return
	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig)
	_rig.scale = Vector3.ONE * MODEL_SCALE
	_rig.position.y = -KERNEL_GROUND_Y * MODEL_SCALE   # kernel feet land on y = 0

	_body = Node3D.new()
	_body.name = "Body"
	_rig.add_child(_body)
	_build_body(_body)
	_build_legs(_rig)

func _build_body(parent: Node3D) -> void:
	var shell := _shell_material()
	var eye := _material(Color(0.02, 0.02, 0.02), 0.05)

	_ellipsoid(parent, "Abdomen", Vector3(0, 0.42, -1.35), Vector3(0.62, 0.55, 1.25), shell)
	_ellipsoid(parent, "Petiole", Vector3(0, 0.3, -0.15), Vector3(0.16, 0.18, 0.28), shell)
	_ellipsoid(parent, "Thorax", Vector3(0, 0.33, 0.75), Vector3(0.36, 0.36, 0.85), shell)
	_ellipsoid(parent, "Head", Vector3(0, 0.32, 1.75), Vector3(0.42, 0.38, 0.5), shell)
	for s in [1.0, -1.0]:
		_ellipsoid(parent, "Eye%s" % s, Vector3(s * 0.3, 0.55, 2.0), Vector3(0.09, 0.11, 0.11), eye)
		# antennae: two tapering chains per side, elbow up-forward
		_chain(parent, Vector3(s * 0.16, 0.62, 2.05), Vector3(s * 0.4, 1.15, 2.5), 0.05, 6, shell, 0.45)
		_chain(parent, Vector3(s * 0.4, 1.15, 2.5), Vector3(s * 0.5, 1.05, 3.1), 0.03, 5, shell, 0.5)

func _build_legs(parent: Node3D) -> void:
	var shell := _shell_material()
	var attach_z := [0.95, 0.55, 0.15]
	var fwd := [0.3, 0.0, -0.3]
	var idx := 0
	for side in [1.0, -1.0]:
		for i in range(3):
			# tripod gait: (L-front, R-mid, L-back) vs (R-front, L-mid, R-back)
			var phase := 0.0 if (idx % 2) == 0 else PI
			_build_leg(parent, shell, side, i, attach_z[i], fwd[i], phase)
			idx += 1

func _build_leg(parent: Node3D, mat: Material, side: float, i: int,
		az: float, fwd: float, phase: float) -> void:
	# hip pivot at the thorax side; knee pivot at the joint; chains fill the
	# segments. Animating the pivots animates the whole limb.
	var hip := Node3D.new()
	hip.name = "Hip%d%d" % [int(side), i]
	hip.position = Vector3(side * 0.22, 0.18, az + fwd * 0.2)
	parent.add_child(hip)

	# femur up+out, tibia down to the ground (hip.y - 0.73 in kernel units)
	var knee_local := Vector3(side * 0.5, 0.42, fwd * 0.15)
	var foot_local := Vector3(side * 0.6, -0.73, fwd * 0.4)

	_chain(hip, Vector3.ZERO, knee_local, 0.09, 6, mat, 0.5)
	var knee := Node3D.new()
	knee.name = "Knee"
	knee.position = knee_local
	hip.add_child(knee)
	_chain(knee, Vector3.ZERO, foot_local - knee_local, 0.075, 8, mat, 0.4)

	_legs.append({"hip": hip, "knee": knee, "side": side, "phase": phase})

func update_from_simulation(ant: Object, delta: float) -> void:
	if ant == null:
		return
	if not _rig:
		_build_rig()   # lazy build: works even before tree entry (headless tests)
	# AntContainer sits at the origin, so local position == world position.
	position = ant.position

	var speed: float = ant.velocity.length()
	if speed > 0.05:
		# the rig faces +Z (kernel layout); yaw from velocity
		_yaw = lerp_angle(_yaw, atan2(ant.velocity.x, ant.velocity.z), clampf(10.0 * delta, 0.0, 1.0))
	rotation.y = _yaw

	# Tripod gait, kernel law: hip sweeps forward/back, knee flexes as the
	# leg lifts. Rate and amplitude ride the ant's speed; idle ants settle
	# into the neutral pose.
	var drive := clampf(speed / 1.0, 0.0, 1.0)
	_gait_t += delta * 9.0 * clampf(speed / 2.0, 0.0, 2.0)
	var swing_amount := 0.22 * drive
	for L in _legs:
		var wave := sin(_gait_t * 9.0 + L["phase"])
		L["hip"].rotation.y = L["side"] * -0.15 + wave * swing_amount * L["side"]
		L["knee"].rotation.x = -0.25 - 0.18 * maxf(wave, 0.0) * drive
	_body.position.y = 0.02 * absf(sin(_gait_t * 4.5)) * drive

static func _sphere_mesh(radius: float) -> SphereMesh:
	var key := snappedf(radius, 0.0001)
	if not _mesh_cache.has(key):
		var sm := SphereMesh.new()
		sm.radius = radius
		sm.height = radius * 2.0
		sm.radial_segments = 12
		sm.rings = 6
		_mesh_cache[key] = sm
	return _mesh_cache[key]

static func _material(albedo: Color, roughness: float = 0.35) -> StandardMaterial3D:
	var key := "%s|%.2f" % [albedo.to_html(), roughness]
	if not _mat_cache.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = albedo
		m.roughness = roughness
		m.metallic = 0.0
		_mat_cache[key] = m
	return _mat_cache[key]

func _shell_material() -> StandardMaterial3D:
	return _material(SPECIES_SHELL.get(species_id, Color(0.12, 0.05, 0.02)))

func _ellipsoid(parent: Node3D, node_name: String, pos: Vector3, s: Vector3,
		mat: Material) -> void:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = _sphere_mesh(1.0)   # unit sphere; scale makes the ellipsoid
	mi.material_override = mat
	mi.position = pos
	mi.scale = s   # Godot-frame scales, per the kernel
	parent.add_child(mi)

func _chain(parent: Node3D, from_pos: Vector3, to_pos: Vector3, radius: float,
		count: int, mat: Material, taper_factor: float) -> void:
	# dense sphere chain along from_pos -> to_pos: a smooth limb
	var mesh := _sphere_mesh(radius)
	for k in range(count):
		var t := float(k) / float(count - 1)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.scale = Vector3.ONE * lerpf(1.0, taper_factor, t)
		parent.add_child(mi)
		mi.position = from_pos.lerp(to_pos, t)
