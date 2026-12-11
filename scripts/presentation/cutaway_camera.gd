extends Camera3D
class_name CutawayCamera

## 2.5D cutaway camera (12-12): orthographic, side-on from +Z (the cutaway
## faces +Z — from -Z it renders mirrored, UndergroundView law). Pans along
## x, wheel zooms by shrinking the ortho height. No orbit, no pitch.

@export var pan_speed: float = 24.0
@export var zoom_min: float = 8.0
@export var zoom_max: float = 46.0
@export var zoom_speed: float = 2.2
@export var smoothing: float = 10.0

var focus_x: float = 32.0          # metres along the cutaway
var focus_y: float = -10.0         # metres below/above the surface line
var target_size: float = 40.0

const PLANE_Z := 0.0               # the cutaway plane (ink at 0.55)

func _ready() -> void:
	projection = Camera3D.PROJECTION_ORTHOGONAL
	position = Vector3(focus_x, focus_y, 30.0)
	look_at(Vector3(focus_x, focus_y, PLANE_Z))   # +Z toward -Z: unmirrored
	size = target_size

func _process(delta: float) -> void:
	var k := clampf(smoothing * delta, 0.0, 1.0)
	position.x = lerpf(position.x, focus_x, k)
	position.y = lerpf(position.y, focus_y, k)
	size = lerpf(size, target_size, k)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			target_size = maxf(target_size - zoom_speed, zoom_min)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			target_size = minf(target_size + zoom_speed, zoom_max)
	elif event is InputEventMouseMotion and event.button_mask \
			and MOUSE_BUTTON_MASK_MIDDLE:
		var ppm := size / maxf(get_viewport().get_visible_rect().size.y, 1.0)
		focus_x = clampf(focus_x - event.relative.x * ppm, 0.0, 64.0)
		focus_y = clampf(focus_y + event.relative.y * ppm, -34.0, 6.0)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_A, KEY_LEFT:
				focus_x = maxf(focus_x - pan_speed * get_process_delta_time(), 0.0)
			KEY_D, KEY_RIGHT:
				focus_x = minf(focus_x + pan_speed * get_process_delta_time(), 64.0)
