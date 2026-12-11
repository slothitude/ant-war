extends SceneTree

## M1 Selection & Orders tests — simulation-level plumbing, headless-safe.
## No UI tests: the presentation layer only raycasts and forwards here.
## Run with: godot --headless --path . --script res://tests/test_m1_sel.gd
## Expected output: M1 SELECTION TESTS: PASS

var simulation: AntSimulation
var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _initialize() -> void:
	simulation = AntSimulation.new()
	simulation.tick_rate = 20.0
	simulation.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(simulation)
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR M1 SELECTION/ORDER TESTS ===")

	# Pick tests first — they use quiet corners before the movement tests
	# start moving ants around the origin.
	test_pick_ant_at_selects_nearest()
	test_pick_ant_at_respects_radius()
	test_pick_ant_at_out_of_range_returns_none()
	test_pick_ant_at_ignores_dead()

	test_order_move_sets_target_and_task()
	test_order_move_moves_ant()
	test_order_all_selected_ants()
	test_reorder_after_arrival()

	test_visual_builds_kernel_rig()
	test_visual_follows_ant_state()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("M1 SELECTION TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("M1 SELECTION TESTS: FAIL")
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

# --- selection core (AntSimulation.pick_ant_at) -------------------------

func test_pick_ant_at_selects_nearest() -> void:
	var near_ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	simulation.spawn_ant(0, 0, Vector3(1.2, 0, 0))
	var picked = simulation.pick_ant_at(Vector3(0.1, 0, 0), 1.5)
	assert_equal(picked, near_ant.id, "test_pick_ant_at_selects_nearest")

func test_pick_ant_at_respects_radius() -> void:
	# quiet corner away from the origin ants of the nearest test
	var ant = simulation.spawn_ant(0, 0, Vector3(6, 0, 6))
	assert_equal(simulation.pick_ant_at(Vector3(5.6, 0, 6), 0.1), -1, "test_pick_ant_at_respects_radius")
	assert_equal(simulation.pick_ant_at(Vector3(5.6, 0, 6), 1.5), ant.id, "test_pick_ant_at_within_radius_hits")

func test_pick_ant_at_out_of_range_returns_none() -> void:
	var picked = simulation.pick_ant_at(Vector3(40, 0, 40), 1.5)
	assert_equal(picked, -1, "test_pick_ant_at_out_of_range_returns_none")

func test_pick_ant_at_ignores_dead() -> void:
	var dead_ant = simulation.spawn_ant(0, 0, Vector3(3, 0, 0))
	dead_ant.take_damage(dead_ant.max_health + 10.0)
	var picked = simulation.pick_ant_at(Vector3(3, 0, 0), 1.5)
	assert_equal(picked, -1, "test_pick_ant_at_ignores_dead")

# --- order plumbing (AntSimulation.order_move per selected ant) ---------

func test_order_move_sets_target_and_task() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	var accepted = simulation.order_move(ant.id, Vector3(8, 0, 4))
	assert_true(accepted, "test_order_move_accepted")
	assert_true(ant.task == AntState.Task.MOVE, "test_order_move_task", "task: " + str(ant.task))
	assert_true(ant.target == Vector3(8, 0, 4), "test_order_move_target", "target: " + str(ant.target))

func test_order_move_moves_ant() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	var start = ant.position
	simulation.order_move(ant.id, Vector3(10, 0, 0))
	for i in range(10):
		simulation._physics_process(0.05)
	var moved = simulation.get_ant(ant.id)
	assert_true(moved.position.distance_to(start) > 0.5, "test_order_move_moves_ant")

func test_order_all_selected_ants() -> void:
	var ids: Array[int] = []
	for i in range(4):
		var ant = simulation.spawn_ant(0, 0, Vector3(float(i) * 2.0, 0, 0))
		ids.append(ant.id)
	var order_point = Vector3(-20, 0, 12)
	var all_accepted := true
	for ant_id in ids:
		if not simulation.order_move(ant_id, order_point):
			all_accepted = false
	assert_true(all_accepted, "test_order_all_selected_accepted")
	var all_on_task := true
	for ant_id in ids:
		var ant = simulation.get_ant(ant_id)
		if ant.task != AntState.Task.MOVE or ant.target != order_point:
			all_on_task = false
	assert_true(all_on_task, "test_order_all_selected_tasked")

func test_reorder_after_arrival() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	simulation.order_move(ant.id, Vector3(8, 0, 0))
	for i in range(200):
		simulation._physics_process(0.05)
	var settled = simulation.get_ant(ant.id)
	assert_true(settled.task == AntState.Task.IDLE, "test_reorder_arrived_idle", "task: " + str(settled.task))
	var accepted = simulation.order_move(settled.id, Vector3(-8, 0, 0))
	assert_true(accepted, "test_reorder_accepted_after_arrival")
	assert_true(settled.task == AntState.Task.MOVE, "test_reorder_task_after_arrival")

# --- presentation bridge (AntVisual follows its AntState) ---------------

func test_visual_builds_kernel_rig() -> void:
	var visual = AntVisual.new()
	visual.species_id = AntState.Species.FIRE
	root.add_child(visual)
	# headless SceneTree scripts enter _initialize before the root window is
	# in a tree, so _ready does not fire — build explicitly (idempotent).
	visual._build_rig()
	var rig = visual.get_node_or_null("Rig")
	assert_true(rig != null, "test_visual_builds_kernel_rig")
	var legs := 0
	if rig:
		for child in rig.get_children():
			if child.name.begins_with("Hip"):
				legs += 1
	assert_equal(legs, 6, "test_visual_builds_kernel_rig_legs")
	visual.free()

func test_visual_follows_ant_state() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(7, 0, 9))
	var visual = AntVisual.new()
	visual.update_from_simulation(ant, 0.016)
	assert_true(visual.position.distance_to(ant.position) < 0.001, "test_visual_follows_ant_state",
		"visual at " + str(visual.position) + ", ant at " + str(ant.position))
	visual.free()

func _ready() -> void:
	pass
