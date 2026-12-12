extends Camera3D
class_name CutawayCamera

## 2.5D cutaway camera (12-12): PERSPECTIVE, side-on from +Z (the cutaway
## faces +Z — from -Z it renders mirrored, UndergroundView law). Pans along
## x, wheel zooms by moving the camera's DISTANCE from the z=0 play plane.
## No orbit, no pitch — yaw/pitch structurally pinned to zero (identity
## basis; canon GAME_DESIGN.md §3.1.1).
##
## WHY perspective (spec 2026-12-12 §4, the Pandemonium trick): parallax is
## the point — near props cross the screen faster than the far canopy, and
## an orthographic camera cannot parallax at all (equal distances project
## equal, whatever their z). Depth only reads if distance modulates scale.
##
## Ink-hug: ink now hugs the face plane (z ~ 0.02; the old 0.55 lip would
## loom/parallax wrongly under this camera), ants ride z = 1.2. The camera
## must keep the play plane sharp — no DOF, no near-plane cutting into the
## face: CAM_NEAR stays well under the closest ink offset.
##
## Math note: perspective metres-per-pixel is 2*dist*tan(fov/2)/viewport_h
## (the old ortho size/viewport_h formula is invalid for this rig). Zoom
## multiplies distance by a step per notch; visible height at the play
## plane is 2*dist*tan(fov/2), so 62 m at 35 deg fov ~ the old ortho
## default size of 40 m (framing parity at default only, not across range).

const CAM_FOV_DEG := 35.0        # vertical fov, degrees
const CAM_DIST_DEFAULT := 62.0   # reproduces the old ortho 40 m framing
const CAM_DIST_MIN := 13.0       # was ortho zoom_max 46 (closest)
const CAM_DIST_MAX := 74.0       # was ortho zoom_min 8 (widest)
const ZOOM_STEP_IN := 0.9        # wheel up: 10% closer per notch
const ZOOM_STEP_OUT := 1.1       # wheel down: 10% farther per notch
const PAN_SPEED := 24.0          # A/D metres per second
const FOLLOW_SPEED := 10.0       # smoothing follow, per second (old feel)
const CAM_NEAR := 0.1            # well below the ink offset (~0.02+margin)
const FOCUS_START_X := 32.0      # mid of the 64 m cutaway
const FOCUS_START_Y := -10.0     # metres below the surface line
const BOUND_X_MIN := 0.0
const BOUND_X_MAX := 64.0
const BOUND_Y_MIN := -34.0       # bedrock floor
const BOUND_Y_MAX := 10.0        # raised: sky/trees frame at zoom-out

const PLANE_Z := 0.0             # the cutaway play plane (ink hugs ~0.02)

var focus_x: float = FOCUS_START_X
var focus_y: float = FOCUS_START_Y
var target_dist: float = CAM_DIST_DEFAULT
var _dist: float = CAM_DIST_DEFAULT   # smoothed live distance


## Perspective metres per screen pixel at the play plane (z = PLANE_Z):
## the full vertical frame covers 2*dist*tan(fov/2) metres.
static func calc_meters_per_pixel(dist: float, fov_deg: float,
		viewport_h: float) -> float:
	var half_frame := calc_visible_height(dist, fov_deg)
	return half_frame / maxf(viewport_h, 1.0)


## Vertical metres visible on the z = PLANE_Z plane for a camera `dist`
## metres away with vertical fov `fov_deg`.
static func calc_visible_height(dist: float, fov_deg: float) -> float:
	return 2.0 * dist * tan(deg_to_rad(fov_deg) * 0.5)


func _ready() -> void:
	projection = Camera3D.PROJECTION_PERSPECTIVE
	fov = CAM_FOV_DEG
	near = CAM_NEAR
	sync_rig()


## Snap the transform to the focus + distance state. The basis is left as
## identity — a level camera on +Z already looks down -Z with +X reading
## RIGHT (from -Z it would render mirrored) — so yaw/pitch cannot drift.
func sync_rig() -> void:
	_dist = target_dist
	position = Vector3(focus_x, focus_y, _dist)
	transform.basis = Basis.IDENTITY


func _process(delta: float) -> void:
	var k := clampf(FOLLOW_SPEED * delta, 0.0, 1.0)
	position.x = lerpf(position.x, focus_x, k)
	position.y = lerpf(position.y, focus_y, k)
	_dist = lerpf(_dist, target_dist, k)
	position.z = _dist


## One wheel notch. direction < 0 = zoom in (closer), > 0 = zoom out.
func apply_wheel_zoom(direction: int) -> void:
	if direction < 0:
		target_dist = maxf(target_dist * ZOOM_STEP_IN, CAM_DIST_MIN)
	else:
		target_dist = minf(target_dist * ZOOM_STEP_OUT, CAM_DIST_MAX)


## Drag pan in pixels (screen-space drag), clamped to the diorama bounds.
## Pan moves focus OPPOSITE to the drag: dragging right pulls the world
## right, so the focus point moves left.
func pan_screen(delta_px: Vector2, viewport_h: float) -> void:
	var ppm := calc_meters_per_pixel(_dist, CAM_FOV_DEG, viewport_h)
	pan_x(-delta_px.x * ppm)
	pan_y(delta_px.y * ppm)


func pan_x(metres: float) -> void:
	focus_x = clampf(focus_x + metres, BOUND_X_MIN, BOUND_X_MAX)


func pan_y(metres: float) -> void:
	focus_y = clampf(focus_y + metres, BOUND_Y_MIN, BOUND_Y_MAX)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			apply_wheel_zoom(-1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			apply_wheel_zoom(1)
	elif event is InputEventMouseMotion and event.button_mask \
			and MOUSE_BUTTON_MASK_MIDDLE:
		pan_screen(event.relative,
			maxf(get_viewport().get_visible_rect().size.y, 1.0))
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_A, KEY_LEFT:
				pan_x(-PAN_SPEED * get_process_delta_time())
			KEY_D, KEY_RIGHT:
				pan_x(PAN_SPEED * get_process_delta_time())
