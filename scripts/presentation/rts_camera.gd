extends Camera3D
class_name RTSCamera

## RTS Camera — Classic RTS controls with smooth interpolation
## Part of the PRESENTATION system

@export_group("Movement")
@export var pan_speed: float = 30.0
@export var pan_acceleration: float = 20.0
@export var pan_drag: float = 10.0
@export var edge_pan_enabled: bool = false  # GSCL fix 12-11: stale mouse positions raced the camera to the map edge
@export var edge_pan_margin: float = 20.0
@export var edge_pan_speed: float = 25.0

@export_group("Zoom")
@export var zoom_min: float = 5.0
@export var zoom_max: float = 80.0
@export var zoom_speed: float = 1.5
@export var zoom_smoothing: float = 15.0

@export_group("Orbit")
@export var orbit_enabled: bool = true
@export var orbit_speed: float = 0.005
@export var min_pitch: float = -80.0
@export var max_pitch: float = -15.0
@export var pitch_smoothing: float = 10.0

@export_group("Bounds")
@export var bounds_enabled: bool = true
@export var bounds_margin: float = 10.0
var world_bounds: Rect2 = Rect2(-100, -100, 200, 200)

@export_group("Focus")
@export var focus_smoothing: float = 8.0
@export var follow_target: Node3D = null

# Internal state
var target_position: Vector3 = Vector3.ZERO
var current_velocity: Vector3 = Vector3.ZERO
var target_zoom: float = 20.0
var current_zoom: float = 20.0
var target_pitch: float = -45.0
var current_pitch: float = -45.0
var target_yaw: float = 0.0
var current_yaw: float = 0.0
var is_orbiting: bool = false
var orbit_start_mouse: Vector2 = Vector2.ZERO
var orbit_start_yaw: float = 0.0
var orbit_start_pitch: float = 0.0

var spring_arm: SpringArm3D
var camera_pivot: Node3D

func _ready() -> void:
	# Initialize from current transform
	target_position = global_position
	spring_arm = get_parent() as SpringArm3D
	camera_pivot = spring_arm.get_parent() as Node3D
	current_zoom = spring_arm.spring_length
	target_zoom = current_zoom
	
	var rot = global_rotation
	current_pitch = rad_to_deg(rot.x)
	target_pitch = current_pitch
	current_yaw = rad_to_deg(rot.y)
	target_yaw = current_yaw
	
	# Set initial spring arm length
	spring_arm.spring_length = current_zoom

func _input(event: InputEvent) -> void:
	# Zoom
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			target_zoom = max(target_zoom / zoom_speed, zoom_min)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			target_zoom = min(target_zoom * zoom_speed, zoom_max)
	
	# Orbit start (RMB)
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				is_orbiting = true
				orbit_start_mouse = get_viewport().get_mouse_position()
				orbit_start_yaw = target_yaw
				orbit_start_pitch = target_pitch
			else:
				is_orbiting = false
	
	# Orbit drag
	if event is InputEventMouseMotion and is_orbiting:
		var delta = get_viewport().get_mouse_position() - orbit_start_mouse
		target_yaw = orbit_start_yaw - delta.x * orbit_speed * 100.0
		target_pitch = clamp(orbit_start_pitch - delta.y * orbit_speed * 100.0, min_pitch, max_pitch)

func _process(delta: float) -> void:
	# GSCL fix 12-11: an unfocused window reports stale mouse positions —
	# decay velocity and only clamp; never steer while we are not focused
	if not get_window().has_focus():
		current_velocity = current_velocity.lerp(Vector3.ZERO, pan_drag * delta)
		_interpolate_camera(delta)
		_clamp_to_bounds()
		return
	_handle_pan_input(delta)
	_interpolate_camera(delta)
	_clamp_to_bounds()

func _handle_pan_input(delta: float) -> void:
	var input_dir = Vector3.ZERO
	
	# WASD / Arrow keys
	if Input.is_action_pressed("move_forward"):
		input_dir.z -= 1.0
	if Input.is_action_pressed("move_backward"):
		input_dir.z += 1.0
	if Input.is_action_pressed("move_left"):
		input_dir.x -= 1.0
	if Input.is_action_pressed("move_right"):
		input_dir.x += 1.0
	
	# Edge panning
	if edge_pan_enabled:
		var mouse_pos = get_viewport().get_mouse_position()
		var viewport_size = get_viewport().get_visible_rect().size
		
		if mouse_pos.x < edge_pan_margin:
			input_dir.x -= 1.0
		elif mouse_pos.x > viewport_size.x - edge_pan_margin:
			input_dir.x += 1.0
		
		if mouse_pos.y < edge_pan_margin:
			input_dir.z -= 1.0
		elif mouse_pos.y > viewport_size.y - edge_pan_margin:
			input_dir.z += 1.0
	
	if input_dir.length() > 0:
		input_dir = input_dir.normalized()
		# Transform to camera-relative (ignore pitch)
		var yaw_rad = deg_to_rad(current_yaw)
		var forward = Vector3(-sin(yaw_rad), 0, -cos(yaw_rad))
		var right = Vector3(cos(yaw_rad), 0, -sin(yaw_rad))
		
		var world_dir = forward * input_dir.z + right * input_dir.x
		current_velocity += world_dir * pan_acceleration * delta
	else:
		# Drag
		current_velocity = current_velocity.lerp(Vector3.ZERO, pan_drag * delta)
	
	# Clamp velocity
	current_velocity = current_velocity.limit_length(pan_speed)
	
	# Update target position
	target_position += current_velocity * delta

func _interpolate_camera(delta: float) -> void:
	# Position
	if camera_pivot:
		var p = camera_pivot.global_position.lerp(target_position, focus_smoothing * delta)
		p.y = camera_pivot.global_position.y  # GSCL fix 12-11: rig height is owned by the bootstrap, not the ground target
		camera_pivot.global_position = p
	else:
		global_position = global_position.lerp(target_position, focus_smoothing * delta)
	
	# Zoom (spring arm length)
	if spring_arm:
		current_zoom = lerp(current_zoom, target_zoom, zoom_smoothing * delta)
		spring_arm.spring_length = current_zoom
	
	# Rotation
	current_yaw = lerp_angle(current_yaw, target_yaw, pitch_smoothing * delta)
	current_pitch = lerp(current_pitch, target_pitch, pitch_smoothing * delta)
	
	if camera_pivot:
		camera_pivot.rotation = Vector3(deg_to_rad(current_pitch), deg_to_rad(current_yaw), 0)
	else:
		global_rotation = Vector3(deg_to_rad(current_pitch), deg_to_rad(current_yaw), 0)

func _clamp_to_bounds() -> void:
	if not bounds_enabled:
		return
	
	var half_extents = Vector2(world_bounds.size.x / 2.0 - bounds_margin, world_bounds.size.y / 2.0 - bounds_margin)
	var center = Vector2(world_bounds.position.x + world_bounds.size.x / 2.0, world_bounds.position.y + world_bounds.size.y / 2.0)
	
	var pos2d = Vector2(target_position.x, target_position.z)
	pos2d.x = clamp(pos2d.x, center.x - half_extents.x, center.x + half_extents.x)
	pos2d.y = clamp(pos2d.y, center.y - half_extents.y, center.y + half_extents.y)
	
	target_position.x = pos2d.x
	target_position.z = pos2d.y

func focus_on(position: Vector3, instant: bool = false) -> void:
	target_position = position
	if instant:
		if camera_pivot:
			camera_pivot.global_position = position
		else:
			global_position = position

func set_bounds(bounds: Rect2) -> void:
	world_bounds = bounds

func get_target_position() -> Vector3:
	return target_position

func get_current_zoom() -> float:
	return current_zoom