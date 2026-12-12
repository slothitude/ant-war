extends SceneTree

## Tank-rig tests — soldier ants visibly carry blaster guns, projectile
## tracers pool and ride the ant projection. Presentation-only: structure,
## not pixels (headless-safe, no viewport dependency).
## Run with: godot --headless --path . --script res://tests/test_rig.gd
## Expected output: TANK RIG TESTS: PASS

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _initialize() -> void:
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR TANK RIG TESTS ===")

	test_soldier_rig_carries_gun()
	test_worker_rig_has_no_gun()
	test_queen_rig_has_no_gun()
	test_gun_is_toon_and_outlined()
	test_gun_scales_by_named_const()
	test_cannon_path_selection_by_age()
	test_veteran_swap_rearms_the_mount()
	test_worker_never_gains_the_cannon()
	test_tracers_guard_without_sim_api()
	test_tracer_pool_matches_projection()
	test_tracers_pool_not_respawned()
	test_tracer_orientation()
	test_tracers_clear_when_gone()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("TANK RIG TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("TANK RIG TESTS: FAIL")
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
	assert_true(actual == expected, test_name, "Expected " + str(expected) + ", got " + str(actual))

# --- gun rig (AntVisual + caste law) --------------------------------------

func _gun_of(visual: AntVisual) -> Node:
	return visual.find_child("Gun", true, false)

func test_soldier_rig_carries_gun() -> void:
	var visual = AntVisual.new()
	visual.species_id = AntState.Species.FIRE
	visual.caste_id = AntState.Caste.SOLDIER
	root.add_child(visual)
	# headless SceneTree scripts enter _initialize before the root window is
	# in a tree, so _ready does not fire — build explicitly (idempotent).
	visual._build_rig()
	assert_true(_gun_of(visual) != null, "test_soldier_rig_carries_gun")
	visual.free()

func test_worker_rig_has_no_gun() -> void:
	var visual = AntVisual.new()
	visual.caste_id = AntState.Caste.WORKER
	visual._build_rig()
	assert_true(_gun_of(visual) == null, "test_worker_rig_has_no_gun")
	visual.free()

func test_queen_rig_has_no_gun() -> void:
	var visual = AntVisual.new()
	visual.caste_id = AntState.Caste.QUEEN
	visual._build_rig()
	assert_true(_gun_of(visual) == null, "test_queen_rig_has_no_gun")
	visual.free()

func test_gun_is_toon_and_outlined() -> void:
	var visual = AntVisual.new()
	visual.caste_id = AntState.Caste.SOLDIER
	visual._build_rig()
	var gun = _gun_of(visual)
	assert_true(gun != null, "test_gun_is_toon_and_outlined_gun_present")
	if gun:
		var meshes: int = 0
		var toon: int = 0
		var outlined: int = 0
		for mi in gun.find_children("*", "MeshInstance3D", true, false):
			if mi.mesh == null or mi.name == "Outline":
				continue   # the ink twin carries a ShaderMaterial by design
			meshes += 1
			var m = mi.get_active_material(0)
			if m != null and m.diffuse_mode == BaseMaterial3D.DIFFUSE_TOON:
				toon += 1
			if mi.find_child("Outline", false, false) != null:
				outlined += 1
		assert_true(meshes > 0, "test_gun_is_toon_and_outlined_meshes",
			"gun has no meshes")
		assert_equal(toon, meshes, "test_gun_is_toon_and_outlined_toon")
		assert_equal(outlined, meshes, "test_gun_is_toon_and_outlined_ink")
	visual.free()

func test_gun_scales_by_named_const() -> void:
	var visual = AntVisual.new()
	visual.caste_id = AntState.Caste.SOLDIER
	visual._build_rig()
	var gun = _gun_of(visual)
	assert_true(gun != null, "test_gun_scales_by_named_const_gun_present")
	if gun:
		assert_equal(gun.scale, Vector3.ONE * AntVisual.GUN_SCALE,
			"test_gun_scales_by_named_const")
	visual.free()

# --- GEN-1 cannon (age law, polish lane 12-12) ------------------------------

func test_cannon_path_selection_by_age() -> void:
	# The deterministic law: path selection is by AGE only (plus the caste
	# gate). Young soldiers carry the blaster...
	assert_equal(AntVisual._wanted_gun_path(0.0, AntState.Caste.SOLDIER),
		AntVisual.GUN_PATH, "test_cannon_young_soldier_keeps_blaster")
	# ...AT the gate is still young (the swap is strictly ABOVE it)...
	assert_equal(AntVisual._wanted_gun_path(AntVisual.CANNON_VETERAN_AGE,
		AntState.Caste.SOLDIER), AntVisual.GUN_PATH,
		"test_cannon_gate_is_exclusive")
	# ...above it, GEN-1 veterans carry the cannon.
	assert_equal(AntVisual._wanted_gun_path(AntVisual.CANNON_VETERAN_AGE + 1.0,
		AntState.Caste.SOLDIER), AntVisual.CANNON_PATH,
		"test_cannon_veteran_wants_cannon")
	# Non-soldiers never carry, at any age.
	assert_equal(AntVisual._wanted_gun_path(0.0, AntState.Caste.WORKER), "",
		"test_cannon_worker_never_carries")
	assert_equal(AntVisual._wanted_gun_path(999.0, AntState.Caste.QUEEN), "",
		"test_cannon_queen_never_carries")

func test_veteran_swap_rearms_the_mount() -> void:
	var visual = AntVisual.new()
	visual.caste_id = AntState.Caste.SOLDIER
	visual._build_rig()
	var young_gun = _gun_of(visual)
	assert_true(young_gun != null, "test_veteran_swap_young_gun_present")
	# Cross the veteran gate at runtime through the real projection API: the
	# mount must re-arm a FRESH Gun node (model availability may differ, but
	# the swap + the XIII recipe are the law under test).
	var ant = AntState.new(7, AntState.Species.FIRE, AntState.Caste.SOLDIER)
	ant.age = AntVisual.CANNON_VETERAN_AGE + 1.0
	visual.update_from_simulation(ant, 0.016)
	var veteran_gun = _gun_of(visual)
	assert_true(veteran_gun != null, "test_veteran_swap_still_armed")
	assert_true(veteran_gun != young_gun, "test_veteran_swap_rearms_mount")
	if veteran_gun != null:
		var meshes: int = 0
		var toon: int = 0
		var outlined: int = 0
		for mi in veteran_gun.find_children("*", "MeshInstance3D", true, false):
			if mi.mesh == null or mi.name == "Outline":
				continue
			meshes += 1
			var m = mi.get_active_material(0)
			if m != null and m.diffuse_mode == BaseMaterial3D.DIFFUSE_TOON:
				toon += 1
			if mi.find_child("Outline", false, false) != null:
				outlined += 1
		assert_true(meshes > 0 and toon == meshes and outlined == meshes,
			"test_veteran_swap_keeps_toon_recipe")
	# Same ant, one tick later (age unchanged): the mount is STABLE — no
	# per-frame re-arm churn.
	ant.age = AntVisual.CANNON_VETERAN_AGE + 1.1
	visual.update_from_simulation(ant, 0.016)
	assert_true(_gun_of(visual) == veteran_gun,
		"test_veteran_swap_is_stable_per_frame")
	visual.free()

func test_worker_never_gains_the_cannon() -> void:
	# GEN-1 is soldiers-only: an ancient worker still fights bare-mandibled.
	var visual = AntVisual.new()
	visual.caste_id = AntState.Caste.WORKER
	visual._build_rig()
	var ant = AntState.new(8, AntState.Species.FIRE, AntState.Caste.WORKER)
	ant.age = AntVisual.CANNON_VETERAN_AGE + 10.0
	visual.update_from_simulation(ant, 0.016)
	assert_true(_gun_of(visual) == null, "test_cannon_worker_stays_bare")
	visual.free()

# --- tracer pool (WorldController over TANK-SIM's real projectile API) ----

## Live tracers only: queue_free() defers until the end of a frame, which
## never arrives inside a synchronous SceneTree script — count unqueued nodes.
func _tracer_count(wc: WorldController) -> int:
	var n := 0
	for mi in wc.find_children("Tracer*", "MeshInstance3D", true, false):
		if not mi.is_queued_for_deletion():
			n += 1
	return n

func test_tracers_guard_without_sim_api() -> void:
	# Defensive gate: a null simulation, and a sim with no live projectiles,
	# must both be silent no-ops — zero tracers, no crash (this was also the
	# mid-flight gate while the TANK-SIM lane's get_projectiles() landed).
	var wc = WorldController.new()
	wc.simulation = null
	wc._refresh_tracers(0.016)
	assert_equal(_tracer_count(wc), 0, "test_tracers_guard_null_simulation")
	wc.simulation = AntSimulation.new()   # real API, empty projectiles
	wc._refresh_tracers(0.016)
	assert_equal(_tracer_count(wc), 0, "test_tracers_guard_without_sim_api")
	wc.free()

func test_tracer_pool_matches_projection() -> void:
	var wc = WorldController.new()
	var sim = AntSimulation.new()
	wc.simulation = sim
	# The real TANK-SIM projectile class (position/colony_id/alive/velocity).
	var a = Projectile.new(1, -1, -1, 0, Vector3(0.0, 0.0, 0.0), Vector3(2.0, 0.0, 0.0))
	var b = Projectile.new(2, -1, -1, 1, Vector3(10.0, 0.0, 0.0), Vector3.ZERO)
	var c = Projectile.new(3, -1, -1, 0, Vector3(-12.0, 0.0, 0.0), Vector3.ZERO)
	sim.projectiles = [a, b, c]
	wc._refresh_tracers(0.016)
	var tracers = wc.find_children("Tracer*", "MeshInstance3D", true, false)
	assert_equal(tracers.size(), 3, "test_tracer_pool_matches_projection_count")
	if tracers.size() == 3:
		var all_ok := true
		for p in [a, b, c]:
			var expected: Vector3 = wc._project_ant_position(p.position)
			var found := false
			for mi in tracers:
				if mi.position.distance_to(expected) < 0.001:
					found = true
					# absolute cutaway mapping too: sim x -> grid coords
					if absf(mi.position.x - (p.position.x + 32.0)) > 0.001:
						found = false
					if mi.material_override == null or \
							mi.material_override.diffuse_mode != BaseMaterial3D.DIFFUSE_TOON:
						found = false
			if not found:
				all_ok = false
		assert_true(all_ok, "test_tracer_pool_matches_projection_coords")
	wc.free()

func test_tracers_pool_not_respawned() -> void:
	var wc = WorldController.new()
	var sim = AntSimulation.new()
	wc.simulation = sim
	var p = Projectile.new(1, -1, -1, 0, Vector3(1.0, 0.0, 0.0), Vector3.ZERO)
	sim.projectiles = [p]
	wc._refresh_tracers(0.016)
	var first = wc.find_children("Tracer*", "MeshInstance3D", true, false)
	assert_equal(first.size(), 1, "test_tracers_pool_not_respawned_first")
	if first.size() == 1:
		p.position = Vector3(2.0, 0.0, 0.0)
		wc._refresh_tracers(0.016)
		var second = wc.find_children("Tracer*", "MeshInstance3D", true, false)
		assert_equal(second.size(), 1, "test_tracers_pool_not_respawned_same_count")
		if second.size() == 1:
			assert_true(second[0] == first[0],
				"test_tracers_pool_not_respawned_same_node")
	wc.free()

func test_tracer_orientation() -> void:
	var wc = WorldController.new()
	var sim = AntSimulation.new()
	wc.simulation = sim
	var fast = Projectile.new(1, -1, -1, 0, Vector3(0.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0))
	var slow = Projectile.new(2, -1, -1, 0, Vector3(5.0, 0.0, 0.0), Vector3.ZERO)
	sim.projectiles = [fast, slow]
	wc._refresh_tracers(0.016)
	slow.position = Vector3(6.0, 0.0, 0.0)   # +X step: delta-derived direction
	wc._refresh_tracers(0.016)
	var tracers = wc.find_children("Tracer*", "MeshInstance3D", true, false)
	assert_equal(tracers.size(), 2, "test_tracer_orientation_count")
	if tracers.size() == 2:
		var ok := true
		for mi in tracers:
			var fwd: Vector3 = mi.basis.y   # capsule is Y-aligned
			if fwd.dot(Vector3.RIGHT) < 0.999:
				ok = false
		assert_true(ok, "test_tracer_orientation_points_along_shot")
	wc.free()

func test_tracers_clear_when_gone() -> void:
	var wc = WorldController.new()
	var sim = AntSimulation.new()
	wc.simulation = sim
	var p = Projectile.new(1, -1, -1, 0, Vector3(3.0, 0.0, 0.0), Vector3.ZERO)
	var dead = Projectile.new(2, -1, -1, 1, Vector3(9.0, 0.0, 0.0), Vector3.ZERO)
	dead.alive = false   # the sim keeps expired shots out of its array, but
	sim.projectiles = [p, dead]   # the pool must also skip a dead one
	wc._refresh_tracers(0.016)
	assert_equal(_tracer_count(wc), 1, "test_tracers_clear_when_gone_live")
	sim.projectiles = []   # shot spent: the sim drops it from the array
	wc._refresh_tracers(0.016)
	assert_equal(_tracer_count(wc), 0, "test_tracers_clear_when_gone_dead_or_cleared")
	wc.free()
