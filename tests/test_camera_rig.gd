extends SceneTree

## CutawayCamera rig tests — perspective math + bounds, headless-safe.
## Pure-function math lives in CutawayCamera statics (calc_meters_per_pixel,
## calc_visible_height) so it is testable without a viewport; the rig tests
## drive the live camera node directly. Run with:
##   godot --headless --path . --script res://tests/test_camera_rig.gd
## Expected output: CAMERA TESTS: PASS

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []


func _initialize() -> void:
	run_tests()


func run_tests() -> void:
	print("=== ANT WAR CAMERA RIG TESTS ===")
	test_projection_is_perspective()
	test_default_framing_matches_ortho_default()
	test_meters_per_pixel_formula()
	test_ppm_scales_linearly_with_distance()
	test_zoom_clamps_at_min()
	test_zoom_clamps_at_max()
	test_pan_screen_moves_focus_opposite_drag()
	test_pan_screen_clamps_to_bounds()
	test_pan_x_clamps_to_bounds()
	test_no_yaw_pitch_ever()
	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))
	if failed_tests.size() == 0:
		print("CAMERA TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("CAMERA TESTS: FAIL")
		quit(1)


func assert_true(condition: bool, test_name: String, message: String = "") -> void:
	test_count += 1
	if condition:
		passed_count += 1
		print("[PASS] " + test_name)
	else:
		failed_tests.append(test_name + ": " + message)
		print("[FAIL] " + test_name + " - " + message)


func assert_close(actual: float, expected: float, test_name: String,
		eps: float = 1e-6) -> void:
	assert_true(absf(actual - expected) <= eps, test_name,
		"Expected ~" + str(expected) + ", got " + str(actual))


## Fresh rig per test: headless SceneTree scripts enter _initialize before
## the root window is in a tree, so _ready does not fire — build explicitly.
func make_rig() -> CutawayCamera:
	var cam := CutawayCamera.new()
	root.add_child(cam)
	cam._ready()
	return cam


func test_projection_is_perspective() -> void:
	var cam := make_rig()
	assert_true(cam.projection == Camera3D.PROJECTION_PERSPECTIVE,
		"test_projection_is_perspective",
		"projection: " + str(cam.projection))
	assert_close(cam.fov, CutawayCamera.CAM_FOV_DEG, "test_fov_is_35")
	assert_close(cam.position.z, CutawayCamera.CAM_DIST_DEFAULT,
		"test_camera_sits_on_plus_z_at_default_dist")
	cam.free()


func test_default_framing_matches_ortho_default() -> void:
	var cam := make_rig()
	# Visible height at the play plane z=0 from the rig's own state:
	var h := CutawayCamera.calc_visible_height(cam.position.z, cam.fov)
	var expected := 2.0 * 62.0 * tan(deg_to_rad(35.0) / 2.0)
	assert_close(h, expected, "test_default_visible_height_formula")
	# Framing parity: 62 m @ 35 deg ~ the old ortho default size of 40 m.
	assert_true(absf(h - 40.0) < 1.5, "test_default_framing_parity_old_ortho",
		"visible height " + str(h) + " vs old ortho 40.0")
	cam.free()


func test_meters_per_pixel_formula() -> void:
	# Pure function: the perspective ppm law at the known default.
	var ppm := CutawayCamera.calc_meters_per_pixel(
		CutawayCamera.CAM_DIST_DEFAULT, CutawayCamera.CAM_FOV_DEG, 720.0)
	var expected := 2.0 * 62.0 * tan(deg_to_rad(35.0) / 2.0) / 720.0
	assert_close(ppm, expected, "test_meters_per_pixel_default_720")
	# The live camera starts rig-state-ready so its pan math (which reads
	# _dist) agrees with the static law before any smoothing tick runs.
	var cam := make_rig()
	assert_close(cam._dist, CutawayCamera.CAM_DIST_DEFAULT,
		"test_live_dist_initialized_to_default")
	assert_close(cam.target_dist, CutawayCamera.CAM_DIST_DEFAULT,
		"test_target_dist_initialized_to_default")
	cam.free()


func test_ppm_scales_linearly_with_distance() -> void:
	var near_ppm := CutawayCamera.calc_meters_per_pixel(20.0,
		CutawayCamera.CAM_FOV_DEG, 720.0)
	var far_ppm := CutawayCamera.calc_meters_per_pixel(40.0,
		CutawayCamera.CAM_FOV_DEG, 720.0)
	assert_close(far_ppm, near_ppm * 2.0, "test_ppm_doubles_with_dist")


func test_zoom_clamps_at_min() -> void:
	var cam := make_rig()
	for _i in range(200):
		cam.apply_wheel_zoom(-1)
	assert_close(cam.target_dist, CutawayCamera.CAM_DIST_MIN,
		"test_zoom_clamps_at_min")
	cam.sync_rig()
	assert_close(cam.position.z, CutawayCamera.CAM_DIST_MIN,
		"test_zoom_min_rigs_distance")
	cam.free()


func test_zoom_clamps_at_max() -> void:
	var cam := make_rig()
	for _i in range(400):
		cam.apply_wheel_zoom(1)
	assert_close(cam.target_dist, CutawayCamera.CAM_DIST_MAX,
		"test_zoom_clamps_at_max")
	cam.sync_rig()
	assert_close(cam.position.z, CutawayCamera.CAM_DIST_MAX,
		"test_zoom_max_rigs_distance")
	cam.free()


func test_pan_screen_moves_focus_opposite_drag() -> void:
	var cam := make_rig()
	var ppm := CutawayCamera.calc_meters_per_pixel(
		CutawayCamera.CAM_DIST_DEFAULT, CutawayCamera.CAM_FOV_DEG, 720.0)
	# Drag right 100 px: focus moves LEFT 100*ppm metres (no clamp yet).
	cam.focus_x = 32.0
	cam.focus_y = -10.0
	cam.pan_screen(Vector2(100.0, 0.0), 720.0)
	assert_close(cam.focus_x, 32.0 - 100.0 * ppm,
		"test_pan_screen_drag_right_moves_focus_left")
	# Drag down 100 px (positive screen y): focus rises 100*ppm metres.
	cam.focus_x = 32.0
	cam.focus_y = -10.0
	cam.pan_screen(Vector2(0.0, 100.0), 720.0)
	assert_close(cam.focus_y, -10.0 + 100.0 * ppm,
		"test_pan_screen_drag_down_moves_focus_up")
	cam.free()


func test_pan_screen_clamps_to_bounds() -> void:
	var cam := make_rig()
	cam.focus_x = 32.0
	cam.focus_y = -10.0
	cam.pan_screen(Vector2(1e6, 0.0), 720.0)
	assert_close(cam.focus_x, CutawayCamera.BOUND_X_MIN,
		"test_pan_screen_clamps_x_min")
	cam.pan_screen(Vector2(-2e6, 0.0), 720.0)
	assert_close(cam.focus_x, CutawayCamera.BOUND_X_MAX,
		"test_pan_screen_clamps_x_max")
	cam.pan_screen(Vector2(0.0, 1e6), 720.0)
	assert_close(cam.focus_y, CutawayCamera.BOUND_Y_MAX,
		"test_pan_screen_clamps_y_max_raised_sky_frame")
	cam.pan_screen(Vector2(0.0, -2e6), 720.0)
	assert_close(cam.focus_y, CutawayCamera.BOUND_Y_MIN,
		"test_pan_screen_clamps_y_min_bedrock")
	cam.free()


func test_pan_x_clamps_to_bounds() -> void:
	var cam := make_rig()
	cam.focus_x = 0.0
	cam.pan_x(-1000.0)
	assert_close(cam.focus_x, CutawayCamera.BOUND_X_MIN, "test_pan_x_clamp_min")
	cam.pan_x(1e6)
	assert_close(cam.focus_x, CutawayCamera.BOUND_X_MAX, "test_pan_x_clamp_max")
	cam.free()


func test_no_yaw_pitch_ever() -> void:
	var cam := make_rig()
	# Run pan + zoom operations, then re-rig: the basis must stay identity,
	# so yaw/pitch structurally cannot drift from zero (no orbit, canon).
	cam.pan_screen(Vector2(300.0, -200.0), 720.0)
	cam.apply_wheel_zoom(-1)
	cam.apply_wheel_zoom(1)
	cam.apply_wheel_zoom(-1)
	cam.sync_rig()
	assert_close(cam.rotation.x, 0.0, "test_no_pitch_after_ops")
	assert_close(cam.rotation.y, 0.0, "test_no_yaw_after_ops")
	assert_close(cam.rotation.z, 0.0, "test_no_roll_after_ops")
	assert_true(cam.transform.basis.is_equal_approx(Basis.IDENTITY),
		"test_basis_stays_identity")
	cam.free()
