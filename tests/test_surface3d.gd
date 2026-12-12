extends SceneTree

## SURFACE-3D hybrid boot tests (spec 2026-12-12 §8, FINAL canon — two modes
## in one executable). Headless-safe:
##   godot --headless --path . --script res://tests/test_surface3d.gd
## Expected output: SURFACE 3D TESTS: PASS
##
## Pins:
##   - BOOT LAW: the hybrid boot constructs BOTH stages — the terrain
##     heightfield AND the cutaway vault, with the vault BURIED below the
##     terrain (CUTAWAY_BURY clears the terrain height range).
##   - THE JOIN / MODE-SPLIT LAW (pure projection math): a surface ant
##     (sim z=0.5) projects ONTO the terrain (world x = sim x + 32 — the
##     vault's own grid frame, pinned by test_rig.gd:167; y = terrain
##     height; z = sim z); an underground ant (sim z=-3) projects INSIDE
##     the buried block (y below the bury offset, within block extents).
##   - CAMERA LAW: the RTS rig boots CURRENT; G flips surface↔underground;
##     selecting an ant whose mode differs from the view follows it.
##   - SINGLE-RIG LAW: exactly one WorldEnvironment + one sun + one fill;
##     the buried stage's private env+sun are stripped; the sun keeps the
##     cutaway toon-band rotation (-28, 18).
##   - SURFACE DRESSING: colony mounds land ON THE TERRAIN at the nest
##     columns (directly above their buried mouths); food markers split by
##     the same mode law.
##
## Boot-law tests use LIGHT scene construction (the bootstrap node shape at
## terrain_resolution 16, scatter/fauna GLTF excluded) rather than the full
## windowed boot — same pattern as the other suites' explicit rigs.

const WCScript := preload("res://scripts/world/world_controller.gd")
const SurfaceStageScript := preload("res://scripts/presentation/surface_stage.gd")
const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")
const SimScript := preload("res://scripts/simulation/ant_simulation.gd")
const RTSScript := preload("res://scripts/presentation/rts_camera.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

const BURY := Vector3(0.0, -40.0, 0.0)   # mirrors WorldController.CUTAWAY_BURY


func _initialize() -> void:
	# Headless SceneTree scripts enter _initialize BEFORE the root window is
	# in a tree (repo law) — the camera-law tests need the live viewport and
	# the boot assertions read global transforms, so the suite runs on the
	# first idle frame when the root is live.
	call_deferred("_run_suite")


func _run_suite() -> void:
	run_tests()


func run_tests() -> void:
	print("=== ANT WAR SURFACE-3D HYBRID TESTS ===")

	test_boot_law_constants()
	test_hybrid_boot_constructs_both_stages()
	test_bury_clears_terrain_range()
	test_single_rig_law()
	test_rts_boots_current_and_g_toggles()
	test_selection_follows_mode()
	test_mode_split_surface_ant()
	test_mode_split_underground_ant()
	test_projection_guard_without_terrain()
	test_mounds_land_on_terrain()
	test_food_markers_split_by_mode()
	test_tracers_split_by_mode()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("SURFACE 3D TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("SURFACE 3D TESTS: FAIL")
		quit(1)


func assert_true(condition: bool, test_name: String, message: String = "") -> void:
	test_count += 1
	if condition:
		passed_count += 1
		print("[PASS] " + test_name)
	else:
		failed_tests.append(test_name + ": " + message)
		print("[FAIL] " + test_name + " - " + message)


func assert_equal(actual: Variant, expected: Variant, test_name: String) -> void:
	assert_true(actual == expected, test_name,
		"Expected " + str(expected) + ", got " + str(actual))


func assert_near(actual: float, expected: float, tol: float,
		test_name: String) -> void:
	assert_true(absf(actual - expected) <= tol, test_name,
		"Expected ~" + str(expected) + ", got " + str(actual))


# ------------------------------------------------------------- rig --------

## Light hybrid boot: the bootstrap node shape (TerrainMesh / DirectionalLight
## / WorldEnvironment / GroundCollision / Simulation / AntContainer / RTS rig)
## plus the hybrid boot pieces — WITHOUT the heavy GLTF scatter + fauna.
## terrain_resolution 16 keeps the heightmap trivial.
func make_light_boot() -> Dictionary:
	var boot := Node3D.new()
	boot.name = "Surface3DBoot"
	root.add_child(boot)

	var wc = WCScript.new()
	wc.name = "WorldController"
	boot.add_child(wc)

	var terrain_mesh := MeshInstance3D.new()
	terrain_mesh.name = "TerrainMesh"
	boot.add_child(terrain_mesh)
	var sun := DirectionalLight3D.new()
	sun.name = "DirectionalLight"
	boot.add_child(sun)
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	boot.add_child(we)
	var ground := StaticBody3D.new()
	ground.name = "GroundCollision"
	boot.add_child(ground)
	var sim = SimScript.new()
	sim.name = "Simulation"
	boot.add_child(sim)
	var ants := Node3D.new()
	ants.name = "AntContainer"
	boot.add_child(ants)
	var pivot := Node3D.new()
	pivot.name = "CameraPivot"
	pivot.position = Vector3(0, 24, 0)
	boot.add_child(pivot)
	var arm := SpringArm3D.new()
	arm.name = "SpringArm"
	arm.spring_length = 20.0
	arm.collision_mask = 0
	arm.rotation_degrees = Vector3(-35, 0, 0)
	pivot.add_child(arm)
	var rc = RTSScript.new()
	rc.name = "RTSCamera"
	arm.add_child(rc)

	wc.terrain_mesh = terrain_mesh
	wc.directional_light = sun
	wc.environment = we
	wc.ground_collision = ground
	wc.simulation = sim
	wc.ant_container = ants
	wc.camera_pivot = pivot
	wc.rts_camera = rc
	# The noise rig lives in WC._initialize (which the light boot skips) —
	# replicate it so the heightfield builder has its sampler.
	var terrain_noise := FastNoiseLite.new()
	terrain_noise.seed = 1337
	terrain_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	terrain_noise.frequency = 0.02
	terrain_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	terrain_noise.fractal_octaves = 4
	terrain_noise.fractal_lacunarity = 2.0
	terrain_noise.fractal_gain = 0.5
	wc.noise = terrain_noise
	wc.terrain_resolution = 16   # light heightmap: 256 samples
	wc.initial_ant_count = 0     # the gate builds its own ants

	# The hybrid boot pieces (same order as _boot_hybrid, GLTF steps skipped).
	SurfaceStageScript.generate_terrain(wc)
	wc._setup_cutaway()
	SurfaceStageScript.setup_single_rig(wc)
	wc._build_surface_dressing()
	wc._setup_camera_bounds()
	return {"boot": boot, "wc": wc}


func _live_lights(boot: Node) -> int:
	var n := 0
	for l in boot.find_children("*", "DirectionalLight3D", true, false):
		if not l.is_queued_for_deletion():
			n += 1
	return n


func _live_environments(boot: Node) -> int:
	var n := 0
	for e in boot.find_children("*", "WorldEnvironment", true, false):
		if not e.is_queued_for_deletion():
			n += 1
	return n


# ---------------------------------------------------------------- tests ----

func test_boot_law_constants() -> void:
	assert_true(WCScript.SURFACE_3D == true, "test_surface_3d_boot_law_is_on")
	assert_true(WCScript.CUTAWAY == true, "test_cutaway_flag_stays_underground_mode")
	assert_true(WCScript.CUTAWAY_BURY.y < -20.0, "test_bury_is_deep",
		str(WCScript.CUTAWAY_BURY))
	assert_equal(WCScript.CUTAWAY_BURY.x, 0.0, "test_bury_x_keeps_grid_frame")
	assert_equal(WCScript.CUTAWAY_BURY.z, 0.0, "test_bury_z_keeps_grid_frame")
	assert_true(WCScript.SURFACE_Z_EPS == -0.2, "test_surface_z_eps_matches_spec")


func test_hybrid_boot_constructs_both_stages() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	# Stage 1: the terrain heightfield exists.
	assert_true(wc.terrain_mesh.mesh != null, "test_terrain_mesh_exists")
	assert_true(wc.heightmap.size() > 0, "test_heightmap_filled")
	# Stage 2: the cutaway vault exists AND is buried.
	assert_true(wc.cutaway != null, "test_cutaway_stage_exists")
	if wc.cutaway != null:
		assert_equal(wc.cutaway.position, WCScript.CUTAWAY_BURY,
			"test_cutaway_buried_at_bury_offset")
		assert_true(wc.cutaway.global_position.y < -20.0,
			"test_cutaway_global_y_below_terrain")
		var soil = wc.cutaway.find_child("SoilVolume", true, false)
		assert_true(soil != null and soil.mesh != null,
			"test_buried_vault_soil_alive")
		assert_true(wc.cut_cam != null and wc.cut_cam.get_parent() == wc.cutaway,
			"test_cut_camera_rides_buried_block")
	# The buried pick box rides the bury shift too.
	assert_true(wc.cut_picker != null
		and wc.cut_picker.global_position.y <= WCScript.CUTAWAY_BURY.y,
		"test_cut_picker_buried")
	rig["boot"].free()


func test_bury_clears_terrain_range() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	var min_h: float = wc.heightmap[0]
	for h in wc.heightmap:
		min_h = minf(min_h, h)
	var max_h: float = wc.heightmap[0]
	for h in wc.heightmap:
		max_h = maxf(max_h, h)
	# The buried block's highest point (turf caps ride +~1.4 local) must sit
	# a wide margin below the terrain's deepest point.
	assert_true(WCScript.CUTAWAY_BURY.y + 2.0 < min_h - 10.0,
		"test_bury_clears_height_range",
		"bury top %s vs terrain min %s / max %s" % [WCScript.CUTAWAY_BURY.y + 2.0, min_h, max_h])
	rig["boot"].free()


func test_single_rig_law() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	var boot: Node = rig["boot"]
	assert_equal(_live_environments(boot), 1, "test_exactly_one_environment")
	assert_equal(_live_lights(boot), 2, "test_exactly_sun_plus_fill")
	assert_true(wc.environment.environment != null, "test_env_assigned")
	if wc.environment.environment != null:
		assert_true(wc.environment.environment.background_mode
			== Environment.BG_SKY, "test_env_sky_for_surface_war")
	# The sun keeps the cutaway toon-band rotation (UndergroundView law).
	# Quaternion roundtrip adds float dust, so compare per-axis with slack.
	var sun_rot: Vector3 = wc.directional_light.rotation_degrees
	assert_true(absf(sun_rot.x + 28.0) < 0.01 and absf(sun_rot.y - 18.0) < 0.01
		and absf(sun_rot.z) < 0.01, "test_sun_keeps_toon_band_rotation",
		str(sun_rot))
	assert_true(wc.directional_light.visible, "test_sun_visible_in_hybrid")
	# The buried stage's private rig is stripped (nothing queued left inside).
	assert_equal(_live_environments(wc.cutaway), 0,
		"test_stage_private_env_stripped")
	assert_equal(_live_lights(wc.cutaway), 0,
		"test_stage_private_sun_stripped")
	rig["boot"].free()


func test_rts_boots_current_and_g_toggles() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	# Boot law: the RTS camera is CURRENT (the surface war is the headline).
	assert_true(wc.get_viewport().get_camera_3d() == wc.rts_camera,
		"test_rts_camera_boots_current")
	# G flips underground...
	wc._toggle_view_camera()
	assert_true(wc.get_viewport().get_camera_3d() == wc.cut_cam,
		"test_g_toggles_to_underground")
	# ...and back to the surface.
	wc._toggle_view_camera()
	assert_true(wc.get_viewport().get_camera_3d() == wc.rts_camera,
		"test_g_toggles_back_to_surface")
	rig["boot"].free()


func test_selection_follows_mode() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	# Start underground (G), then select a SURFACE ant → follow to the RTS rig.
	wc._toggle_view_camera()
	var surface_ant = wc.simulation.spawn_ant(0, 0, Vector3(5.0, 0.0, 0.5))
	wc.selected_ants.append(surface_ant.id)
	wc._maybe_follow_selection_view()
	assert_true(wc.get_viewport().get_camera_3d() == wc.rts_camera,
		"test_surface_selection_pulls_view_to_surface")
	# Select an UNDERGROUND ant → follow into the buried block.
	wc.selected_ants.clear()
	var ug_ant = wc.simulation.spawn_ant(0, 0, Vector3(5.0, 0.0, -3.0))
	wc.selected_ants.append(ug_ant.id)
	wc._maybe_follow_selection_view()
	assert_true(wc.get_viewport().get_camera_3d() == wc.cut_cam,
		"test_underground_selection_pulls_view_underground")
	rig["boot"].free()


func test_mode_split_surface_ant() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	# A surface ant (sim z=0.5 > SURFACE_Z_EPS) projects ONTO the terrain:
	# world x = sim x + 32 (the vault's grid frame), y = terrain height,
	# z = sim z.
	var p: Vector3 = wc._project_ant_position(Vector3(5.0, 0.0, 0.5))
	var expected_x: float = 5.0 + WCScript.CUTAWAY_X_OFF
	assert_near(p.x, expected_x, 0.001, "test_surface_x_uses_vault_frame")
	assert_near(p.z, 0.5, 0.001, "test_surface_z_is_sim_z")
	var expected_y: float = wc.get_height_at(Vector3(expected_x, 0.0, 0.5))
	assert_true(absf(p.y - expected_y) < 0.5, "test_surface_y_rides_terrain",
		"proj y %s vs terrain %s" % [p.y, expected_y])
	rig["boot"].free()


func test_mode_split_underground_ant() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	# An underground ant (sim z=-3 <= SURFACE_Z_EPS) projects INSIDE the
	# buried block: y below the bury offset, within the block's extents.
	var p: Vector3 = wc._project_ant_position(Vector3(5.0, 0.0, -3.0))
	# PANDEMONIUM TILT law: the underground x rides the CELL CENTER on the
	# bent slice ((cell+0.5)*CELL = 37.5), not the raw +32 offset — the ant
	# stands in its cell, and the cell recedes with the bend (z follows).
	assert_near(p.x, 37.5 + WCScript.CUTAWAY_BURY.x,
		0.001, "test_underground_x_uses_vault_frame")
	assert_near(p.z, WCScript.CUTAWAY_VIEW_Z + WCScript.CUTAWAY_BURY.z,
		0.001, "test_underground_z_rides_ant_plane")
	assert_true(p.y < WCScript.CUTAWAY_BURY.y,
		"test_underground_y_below_bury_offset", str(p.y))
	var block_bottom: float = WCScript.CUTAWAY_BURY.y \
		- DigGridScript.DEPTH * DigGridScript.CELL
	assert_true(p.y >= block_bottom and p.y <= WCScript.CUTAWAY_BURY.y,
		"test_underground_inside_block_extents",
		"y %s vs block [%s, %s]" % [p.y, block_bottom, WCScript.CUTAWAY_BURY.y])
	# And the split boundary itself: the eps line routes, not the sign.
	assert_true(wc._is_underground_point(Vector3(0, 0, -0.2)),
		"test_eps_line_is_underground")
	assert_true(not wc._is_underground_point(Vector3(0, 0, -0.19)),
		"test_above_eps_is_surface")
	rig["boot"].free()


func test_projection_guard_without_terrain() -> void:
	# Bare controller (no terrain generated, no cutaway): the surface branch
	# must degrade to a flat plane, not crash on the empty heightmap — this
	# is the path test_rig's tracer gate rides in hybrid mode.
	var wc = WCScript.new()
	var p: Vector3 = wc._project_ant_position(Vector3(4.0, 0.0, 0.25))
	assert_near(p.y, 0.0, 0.001, "test_bare_controller_surface_guard")
	assert_near(p.x, 4.0 + WCScript.CUTAWAY_X_OFF, 0.001,
		"test_bare_controller_x_frame")
	wc.free()


func test_mounds_land_on_terrain() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	for case in [[WCScript.MOUND_PLAYER_COL, "ColonyMoundPlayer"],
			[WCScript.MOUND_ENEMY_COL, "ColonyMoundEnemy"]]:
		var col: int = case[0]
		var mound: Node3D = wc._diorama_root.find_child(case[1], true, false)
		assert_true(mound != null, "test_mound_exists_%d" % col)
		if mound == null:
			continue
		var expected_x: float = col * DigGridScript.CELL + WCScript.CUTAWAY_BURY.x
		assert_near(mound.position.x, expected_x, 0.001,
			"test_mound_%d_above_buried_mouth" % col)
		var expected_y: float = wc.get_height_at(
			Vector3(mound.position.x, 0.0, WCScript.SURFACE_MOUND_Z))
		assert_near(mound.position.y, expected_y, 0.01,
			"test_mound_%d_sits_on_terrain" % col)
	rig["boot"].free()


func test_food_markers_split_by_mode() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	var surface_food = wc.simulation.add_food_source(Vector3(5.0, 0.0, 0.5), 50.0, "seed")
	var deep_food = wc.simulation.add_food_source(Vector3(7.0, 0.0, -3.0), 50.0, "seed")
	wc._refresh_food_markers(2.0)   # force the sync tick
	assert_equal(wc._food_markers.size(), 2, "test_two_food_markers")
	if wc._food_markers.size() == 2:
		var ms: MeshInstance3D = wc._food_markers[surface_food.id]
		var md: MeshInstance3D = wc._food_markers[deep_food.id]
		assert_near(ms.position.y, wc.get_height_at(Vector3(37.0, 0.0, 0.5)),
			0.01, "test_surface_food_marker_on_terrain")
		assert_near(ms.position.x, 37.0, 0.001, "test_surface_food_marker_x")
		assert_true(md.position.y < WCScript.CUTAWAY_BURY.y,
			"test_deep_food_marker_in_buried_block", str(md.position))
	rig["boot"].free()


func test_tracers_split_by_mode() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	var surface_shot = Projectile.new(1, -1, -1, 0,
		Vector3(9.0, 0.0, 0.5), Vector3(2.0, 0.0, 0.0))
	var deep_shot = Projectile.new(2, -1, -1, 0,
		Vector3(3.0, 0.0, -5.0), Vector3.ZERO)
	wc.simulation.projectiles = [surface_shot, deep_shot]
	wc._refresh_tracers(0.016)
	var tracers = wc.find_children("Tracer*", "MeshInstance3D", true, false)
	assert_equal(tracers.size(), 2, "test_two_tracers")
	if tracers.size() == 2:
		# Each tracer must sit exactly on one of the two funnel projections
		# (terrain for the surface shot, buried block for the deep shot).
		var expected_a: Vector3 = wc._project_ant_position(surface_shot.position)
		var expected_b: Vector3 = wc._project_ant_position(deep_shot.position)
		assert_near(expected_a.y,
			wc.get_height_at(Vector3(41.0, 0.0, 0.5)), 0.01,
			"test_surface_tracer_expected_on_terrain")
		assert_true(expected_b.y < WCScript.CUTAWAY_BURY.y,
			"test_deep_tracer_expected_in_block")
		var ok := true
		for mi in tracers:
			if mi.position.distance_to(expected_a) > 0.001 \
					and mi.position.distance_to(expected_b) > 0.001:
				ok = false
		assert_true(ok, "test_tracers_ride_the_funnel")
	rig["boot"].free()
