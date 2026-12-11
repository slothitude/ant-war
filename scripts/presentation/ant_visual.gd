@tool
extends Node3D
class_name AntVisual

## Ant Visual — Simplified procedural ant rendering for M1
## Part of the PRESENTATION system

@export var ant_data: Node = null
@export var show_debug: bool = false

# Body parts
@onready var body_root: Node3D = %BodyRoot
@onready var head: MeshInstance3D = %Head
@onready var thorax: MeshInstance3D = %Thorax
@onready var abdomen: MeshInstance3D = %Abdomen
@onready var legs_root: Node3D = %LegsRoot

# Leg references (6 legs)
@onready var leg_fl: Node3D = %LegFL
@onready var leg_ml: Node3D = %LegML
@onready var leg_rl: Node3D = %LegRL
@onready var leg_fr: Node3D = %LegFR
@onready var leg_mr: Node3D = %LegMR
@onready var leg_rr: Node3D = %LegRR

# Antenna and mandible references
@onready var antenna_left: Node3D = %AntennaLeft
@onready var antenna_right: Node3D = %AntennaRight
@onready var mandible_left: Node3D = %MandibleLeft
@onready var mandible_right: Node3D = %MandibleRight

# Carried food visual
@onready var carried_food: Node3D = %CarriedFood

# Leg segments per leg: [coxa, hip_joint, femur, knee_joint, tibia]
var leg_segments: Array = []

# Animation state
var animation_time: float = 0.0
var gait_phase: float = 0.0
var gait_frequency: float = 2.7
var stride_length: float = 0.34
var step_height: float = 0.13

# Foot positions (world space)
var foot_world_positions: Array = []
var foot_step_start: Array = []
var foot_step_end: Array = []
var foot_stepping: Array = []
var foot_swing_t: Array = []
var foot_initialized: Array = []
var foot_last_swing: Array = []

# Leg indices: 0=FL, 1=ML, 2=RL, 3=FR, 4=MR, 5=RR
static var TRIPOD_A: Array = [0, 4, 2]
static var TRIPOD_B: Array = [3, 1, 5]
static var LEG_SIDE: Array = [-1, -1, -1, 1, 1, 1]
static var LEG_INDEX: Array = [0, 1, 2, 0, 1, 2]

# Body attachment points (local to body root)
static var LEG_ANCHORS: Array = [
	Vector3(0.12, 0.0, 0.15),    # FL
	Vector3(0.145, 0.0, -0.02),  # ML
	Vector3(0.12, 0.0, -0.17),   # RL
	Vector3(-0.12, 0.0, 0.15),   # FR
	Vector3(-0.145, 0.0, -0.02), # MR
	Vector3(-0.12, 0.0, -0.17),  # RR
]

# Default rest foot offsets from anchor
static var DEFAULT_FOOT_OFFSETS: Array = [
	Vector3(0.31, -0.39, 0.25),   # FL
	Vector3(0.31, -0.39, 0.0),    # ML
	Vector3(0.31, -0.39, -0.25),  # RL
	Vector3(-0.31, -0.39, 0.25),  # FR
	Vector3(-0.31, -0.39, 0.0),   # MR
	Vector3(-0.31, -0.39, -0.25), # RR
]

const TAU = PI * 2

func _ready() -> void:
	_initialize_leg_segments()
	_initialize_foot_positions()
	_create_procedural_meshes()
	_setup_antennae_and_mandibles()
	_setup_carried_food()

func _initialize_leg_segments() -> void:
	leg_segments = []
	var leg_nodes = [leg_fl, leg_ml, leg_rl, leg_fr, leg_mr, leg_rr]
	for leg_node in leg_nodes:
		var segments: Array = []
		for child in leg_node.get_children():
			if child is Node3D:
				segments.append(child)
		while segments.size() < 5:
			var new_seg = Node3D.new()
			leg_node.add_child(new_seg)
			segments.append(new_seg)
		leg_segments.append(segments)

func _initialize_foot_positions() -> void:
	for i in range(6):
		foot_world_positions.append(Vector3.ZERO)
		foot_step_start.append(Vector3.ZERO)
		foot_step_end.append(Vector3.ZERO)
		foot_stepping.append(false)
		foot_swing_t.append(0.0)
		foot_initialized.append(false)
		foot_last_swing.append(false)
	
	for i in range(6):
		var attach = LEG_ANCHORS[i]
		var offset = DEFAULT_FOOT_OFFSETS[i]
		var world_pos = body_root.global_position + body_root.global_transform.basis * (attach + offset)
		foot_world_positions[i] = world_pos
		foot_step_start[i] = world_pos
		foot_step_end[i] = world_pos

func _create_procedural_meshes() -> void:
	var body_mat = _create_standard_material(Color(0.4, 0.2, 0.1))
	var dark_mat = _create_standard_material(Color(0.2, 0.08, 0.06))
	var hi_mat = _create_standard_material(Color(0.65, 0.3, 0.15))
	var eye_mat = _create_standard_material(Color(0.04, 0.03, 0.02))
	var leg_mat = _create_standard_material(Color(0.2, 0.08, 0.06))
	var joint_mat = _create_standard_material(Color(0.4, 0.2, 0.1))
	
	var s = 1.0
	
	if head.mesh == null:
		head.mesh = _create_sphere_mesh(0.23 * s, body_mat)
	head.position = Vector3(0, 0.48, 0.39) * s
	head.scale = Vector3(1, 0.87, 1.04)
	
	if thorax.mesh == null:
		thorax.mesh = _create_sphere_mesh(0.15 * s, hi_mat)
	thorax.position = Vector3(0, 0.48, 0.015) * s
	thorax.scale = Vector3(1, 0.97, 2.0)
	
	if abdomen.mesh == null:
		abdomen.mesh = _create_capsule_mesh(0.25 * s, 0.18 * s, body_mat)
	abdomen.position = Vector3(0, 0.47, -0.66) * s
	abdomen.scale = Vector3(1, 0.84, 1.27)
	
	# Compound eyes
	for side in [-1, 1]:
		var eye_name = "CompoundEye_%d" % side
		if not head.get_parent().has_node(eye_name):
			var eye = MeshInstance3D.new()
			eye.name = eye_name
			eye.mesh = _create_sphere_mesh(0.06 * s, eye_mat)
			eye.position = Vector3(side * 0.205, 0.535, 0.465) * s
			eye.scale = Vector3(1, 1.15, 0.84)
			head.get_parent().add_child(eye)
	
	# Leg segment meshes
	for i in range(6):
		var segments = leg_segments[i]
		# Coxa
		if segments[0].mesh == null:
			segments[0].mesh = _create_cylinder_mesh(0.045 * s, 0.035 * s, 0.0, 8, leg_mat)
		# Hip joint
		if segments[1].mesh == null:
			segments[1].mesh = _create_sphere_mesh(0.058 * s, joint_mat)
		# Femur
		if segments[2].mesh == null:
			segments[2].mesh = _create_cylinder_mesh(0.052 * s, 0.037 * s, 0.12 * s, 9, leg_mat)
		# Knee joint
		if segments[3].mesh == null:
			segments[3].mesh = _create_sphere_mesh(0.043 * s, joint_mat)
		# Tibia
		if segments[4].mesh == null:
			segments[4].mesh = _create_cylinder_mesh(0.031 * s, 0.021 * s, 0.10 * s, 8, leg_mat)

func _create_standard_material(color: Color) -> StandardMaterial3D:
	var mat = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	mat.metallic = 0.0
	return mat

func _create_sphere_mesh(radius: float, material: StandardMaterial3D) -> Mesh:
	var sm = SphereMesh.new()
	sm.radius = radius
	sm.rings = 16
	sm.radial_segments = 16
	sm.surface_set_material(0, material)
	return sm

func _create_cylinder_mesh(radius_top: float, radius_bottom: float, height: float, sides: int, material: StandardMaterial3D) -> Mesh:
	var cm = CylinderMesh.new()
	cm.top_radius = radius_top
	cm.bottom_radius = radius_bottom
	cm.height = max(height, 0.001)
	cm.sides = sides
	cm.surface_set_material(0, material)
	return cm

func _create_capsule_mesh(radius: float, height: float, material: StandardMaterial3D) -> Mesh:
	var cm = CapsuleMesh.new()
	cm.radius = radius
	cm.height = height
	cm.mid_height = height
	cm.surface_set_material(0, material)
	return cm

func _setup_antennae_and_mandibles() -> void:
	# Simple antennae - just Node3D pivots
	antenna_left.position = Vector3(-0.105, 0.13, 0.56)
	antenna_right.position = Vector3(0.105, 0.13, 0.56)
	
	# Mandibles
	var mandibles_dict = { -1: mandible_left, 1: mandible_right }
	for side in mandibles_dict.keys():
		var mandible = mandibles_dict[side]
		mandible.position = Vector3(side * 0.075, 0.355, 0.605)
		if not mandible.has_node("Mandible"):
			var jaw = MeshInstance3D.new()
			jaw.name = "Mandible"
			jaw.mesh = _create_sphere_mesh(0.04, _create_standard_material(Color(0.2, 0.08, 0.06)))
			jaw.position = Vector3(side * 0.025, -0.015, 0.075)
			jaw.rotation = Vector3(-0.22, 0, side * -0.22)
			mandible.add_child(jaw)
		if not mandible.has_node("MandibleTooth"):
			var tooth = MeshInstance3D.new()
			tooth.name = "MandibleTooth"
			tooth.mesh = _create_cone_mesh(0.018, 0.065, 8, _create_standard_material(Color(0.15, 0.08, 0.04)))
			tooth.position = Vector3(side * 0.025, -0.025, 0.17)
			tooth.rotation = Vector3(PI / 2, 0, 0)
			mandible.add_child(tooth)

func _create_cone_mesh(radius: float, height: float, sides: int, material: StandardMaterial3D) -> Mesh:
	# Use CylinderMesh with radius_top=0 to create a cone
	var cm = CylinderMesh.new()
	cm.top_radius = 0.0
	cm.bottom_radius = radius
	cm.height = height
	cm.sides = sides
	cm.surface_set_material(0, material)
	return cm

func _setup_carried_food() -> void:
	var food_mat = _create_standard_material(Color(0.46, 0.66, 0.24))
	if not carried_food.has_node("LeafOrFoodLoad"):
		var leaf = MeshInstance3D.new()
		leaf.name = "LeafOrFoodLoad"
		leaf.mesh = _create_sphere_mesh(0.12, food_mat)
		leaf.position = Vector3(0, 0.31, 0.83)
		leaf.rotation = Vector3(-0.35, 0, 0)
		leaf.scale = Vector3(0.9, 0.12, 1.35)
		carried_food.add_child(leaf)
	carried_food.visible = false
	carried_food.position = Vector3.ZERO

func update_from_simulation(ant: Object, delta: float) -> void:
	ant_data = ant
	if not ant_data:
		return
	
	# Update position and rotation
	global_position = ant_data.position
	global_rotation = ant_data.rotation.get_euler()
	
	# Simple animation based on velocity
	var speed = ant_data.velocity.length()
	
	if speed > 0.1:
		# Walking animation
		animation_time += delta * 10.0 * (speed / 3.0)
		_walk_animation(speed, delta)
	else:
		# Settle feet
		_settle_feet(delta)

func _walk_animation(speed: float, delta: float) -> void:
	gait_phase = fmod(gait_phase + delta * 8.0 * (speed / 3.0), 1.0)
	
	# Simple body bob
	var bob = abs(sin(gait_phase * TAU * 2)) * 0.02 * (speed / 3.0)
	body_root.position.y = lerp(body_root.position.y, bob, 10.0 * delta)
	
	# Update each leg
	for i in range(6):
		var in_group_a = i in TRIPOD_A
		var is_stance = (gait_phase < 0.5 and in_group_a) or (gait_phase >= 0.5 and not in_group_a)
		
		var attach_world = global_position + global_transform.basis * LEG_ANCHORS[i]
		var default_offset = global_transform.basis * DEFAULT_FOOT_OFFSETS[i]
		var target = attach_world + default_offset
		
		if is_stance:
			foot_world_positions[i] = foot_world_positions[i].lerp(target, 15.0 * delta)
		else:
			# Swing phase - lift foot
			var swing_progress = (gait_phase * 2.0) if not in_group_a else (gait_phase * 2.0 - 1.0)
			swing_progress = fmod(swing_progress, 1.0)
			var lift = 4.0 * step_height * swing_progress * (1.0 - swing_progress)
			target.y += lift
			foot_world_positions[i] = foot_world_positions[i].lerp(target, 8.0 * delta)
		
		_solve_simple_ik(i, attach_world, foot_world_positions[i])

func _settle_feet(delta: float) -> void:
	for i in range(6):
		var attach_world = global_position + global_transform.basis * LEG_ANCHORS[i]
		var default_offset = global_transform.basis * DEFAULT_FOOT_OFFSETS[i]
		var target = attach_world + default_offset
		foot_world_positions[i] = foot_world_positions[i].lerp(target, 10.0 * delta)
		_solve_simple_ik(i, attach_world, foot_world_positions[i])

func _solve_simple_ik(leg_index: int, attach_pos: Vector3, target_pos: Vector3) -> void:
	var segments = leg_segments[leg_index]
	if segments.size() < 5:
		return
	
	var coxa = segments[0]
	var hip = segments[1]
	var femur = segments[2]
	var knee = segments[3]
	var tibia = segments[4]
	
	# Simple 2-segment IK
	var to_target = target_pos - attach_pos
	var dist = to_target.length()
	
	# Leg segment lengths
	var femur_len = 0.12
	var tibia_len = 0.10
	var total_len = femur_len + tibia_len
	
	dist = clamp(dist, 0.05, total_len * 0.95)
	var dir = to_target.normalized() if dist > 0.001 else -Vector3.UP
	var reachable = attach_pos + dir * dist
	
	# Coxa rotation (yaw)
	var horizontal = Vector3(dir.x, 0, dir.z).normalized()
	if horizontal.length() < 0.001:
		horizontal = -global_transform.basis.z
	var coxa_angle = atan2(horizontal.x, horizontal.z)
	coxa.global_rotation = Vector3(0, coxa_angle, 0)
	
	# Femur/tibia in leg plane
	var leg_forward = -global_transform.basis.z.rotated(Vector3.UP, coxa_angle)
	var leg_right = Vector3.UP.cross(leg_forward).normalized()
	
	var local_target = to_local(reachable)
	var local_attach = to_local(attach_pos)
	var local_vec = local_target - local_attach
	
	var x = local_vec.length()
	var y = local_vec.y
	var d_sq = x*x + y*y
	
	var cos_knee = (femur_len*femur_len + tibia_len*tibia_len - d_sq) / (2.0 * femur_len * tibia_len)
	cos_knee = clamp(cos_knee, -1.0, 1.0)
	var knee_angle = acos(cos_knee)
	
	var alpha = atan2(y, x)
	var cos_hip = (femur_len*femur_len + d_sq - tibia_len*tibia_len) / (2.0 * femur_len * sqrt(max(0.001, d_sq)))
	cos_hip = clamp(cos_hip, -1.0, 1.0)
	var hip_angle = alpha + acos(cos_hip)
	
	# Apply
	hip.global_position = global_position + global_transform.basis * (LEG_ANCHORS[leg_index] * 0.8)
	_between_nodes(coxa, hip.global_position, global_position + global_transform.basis * LEG_ANCHORS[leg_index])
	
	var coxa_end = global_position + global_transform.basis * (LEG_ANCHORS[leg_index] + Vector3(0, -0.015, 0))
	var knee_pos = _solve_two_bone(coxa_end, reachable, femur_len, tibia_len, leg_right)
	
	_between_nodes(femur, coxa_end, knee_pos)
	knee.global_position = knee_pos
	_between_nodes(tibia, knee_pos, reachable)

func _solve_two_bone(root: Vector3, target: Vector3, len1: float, len2: float, bend_dir: Vector3) -> Vector3:
	var to_target = target - root
	var dist = max(to_target.length(), 0.0001)
	var min_d = abs(len1 - len2) + 1e-5
	var max_d = len1 + len2 - 1e-5
	dist = clamp(dist, min_d, max_d)
	
	to_target = to_target.normalized()
	var along = (len1*len1 - len2*len2 + dist*dist) / (2.0 * dist)
	var height = sqrt(max(0.0, len1*len1 - along*along))
	
	var bend = bend_dir - to_target * bend_dir.dot(to_target)
	if bend.length_squared() < 1e-8:
		bend = Vector3(1, 0, 0) - to_target * to_target.x
	bend = bend.normalized()
	
	return root + to_target * along + bend * height

func _between_nodes(node: Node3D, from_pos: Vector3, to_pos: Vector3) -> void:
	var diff = to_pos - from_pos
	var len = max(diff.length(), 0.0001)
	node.global_position = from_pos + diff * 0.5
	if diff.length() > 0.001:
		node.look_at(to_pos, Vector3.UP)
	if node is MeshInstance3D and node.mesh:
		node.scale = Vector3(node.scale.x, len, node.scale.z)

func set_ant_data(data: Object) -> void:
	ant_data = data