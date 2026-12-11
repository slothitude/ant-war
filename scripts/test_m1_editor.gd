@tool
extends Node

## Editor-run test script - attach to a node in main scene and run scene
## Or run from Output log via: `run_test()`

class_name TestM1Editor

var simulation: AntSimulation
var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _ready() -> void:
	if Engine.is_editor_hint():
		return
	await get_tree().process_frame  # Wait one frame for nodes to be ready
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR M1 EDITOR TESTS ===")
	
	# Get simulation from scene
	simulation = get_node_or_null("%Simulation")
	if not simulation:
		simulation = AntSimulation.new()
		add_child(simulation)
	
	test_unique_ids()
	test_independent_state()
	test_movement_towards_target()
	test_no_overshoot()
	test_fixed_timestep()
	test_damage_reduces_health()
	test_lethal_damage_kills()
	test_dead_ants_reject_orders()
	test_unknown_id_rejected()
	
	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))
	
	if failed_tests.size() == 0:
		print("M1 TESTS: PASS")
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("M1 TESTS: FAIL")

func assert_true(condition: bool, test_name: String, message: String = "") -> void:
	test_count += 1
	if condition:
		passed_count += 1
		print("[PASS] " + test_name)
	else:
		failed_tests.append(test_name + ": " + message)
		print("[FAIL] " + test_name + " - " + message)

func assert_false(condition: bool, test_name: String, message: String = "") -> void:
	assert_true(not condition, test_name, message)

func assert_equal(actual: Variant, expected: Variant, test_name: String) -> void:
	assert_true(actual == expected, test_name, "Expected " + str(expected) + ", got " + str(actual))

func assert_approx_equal(actual: float, expected: float, tolerance: float, test_name: String) -> void:
	assert_true(abs(actual - expected) <= tolerance, test_name, "Expected ~" + str(expected) + ", got " + str(actual) + " (tolerance " + str(tolerance) + ")")

# Test 1: Every ant receives a unique ID
func test_unique_ids() -> void:
	var ids: Array[int] = []
	for i in range(50):
		var ant = simulation.spawn_ant(0, 0, Vector3(randf_range(-10, 10), 0, randf_range(-10, 10)))
		ids.append(ant.id)
	
	var unique_ids = ids.duplicate()
	unique_ids = unique_ids.deduplicate()
	
	assert_equal(unique_ids.size(), ids.size(), "test_unique_ids")

# Test 2: Ants retain independent simulation states
func test_independent_state() -> void:
	var ant1 = simulation.spawn_ant(0, 0, Vector3(-5, 0, 0))
	var ant2 = simulation.spawn_ant(0, 0, Vector3(5, 0, 0))
	
	simulation.order_move(ant1.id, Vector3(10, 0, 0))
	
	# Simulate one physics tick manually
	simulation._physics_process(0.05)
	
	var a1 = simulation.get_ant(ant1.id)
	var a2 = simulation.get_ant(ant2.id)
	
	assert_true(a1.position.x > -5.0, "test_independent_state_ant1_moved")
	assert_approx_equal(a2.position.x, 5.0, 0.1, "test_independent_state_ant2_stationary")
	assert_true(a1.task == AntState.Task.MOVE, "test_independent_state_ant1_task")
	assert_true(a2.task == AntState.Task.IDLE, "test_independent_state_ant2_task")

# Test 3: An ant moves towards its assigned target
func test_movement_towards_target() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	simulation.order_move(ant.id, Vector3(10, 0, 0))
	
	for i in range(10):
		simulation._physics_process(0.05)
	
	var updated_ant = simulation.get_ant(ant.id)
	assert_true(updated_ant.position.x > 0.5, "test_movement_towards_target")

# Test 4: Movement doesn't overshoot its destination
func test_no_overshoot() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	simulation.order_move(ant.id, Vector3(5, 0, 0))
	
	for i in range(100):
		simulation._physics_process(0.05)
	
	var updated_ant = simulation.get_ant(ant.id)
	var dist = updated_ant.position.distance_to(Vector3(5, 0, 0))
	assert_true(dist < 0.5, "test_no_overshoot", "Distance to target: " + str(dist) + ", task: " + str(updated_ant.task))

# Test 5: Simulation advances using fixed time steps
func test_fixed_timestep() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	simulation.order_move(ant.id, Vector3(10, 0, 0))
	
	var initial_tick = simulation.tick_count
	
	simulation._physics_process(0.03)
	simulation._physics_process(0.07)
	simulation._physics_process(0.05)
	simulation._physics_process(0.05)
	simulation._physics_process(0.05)
	
	var expected_ticks = initial_tick + 5
	assert_equal(simulation.tick_count, expected_ticks, "test_fixed_timestep")

# Test 6: Damage reduces health
func test_damage_reduces_health() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	var initial_health = ant.health
	
	ant.take_damage(25.0)
	
	assert_approx_equal(ant.health, initial_health - 25.0, 0.01, "test_damage_reduces_health")

# Test 7: Lethal damage kills an ant
func test_lethal_damage_kills() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	
	ant.take_damage(ant.max_health + 10.0)
	
	assert_false(ant.is_alive, "test_lethal_damage_kills")
	assert_equal(ant.health, 0.0, "test_lethal_damage_health_zero")
	assert_equal(ant.task, AntState.Task.IDLE, "test_lethal_damage_task_idle")

# Test 8: Dead ants cannot receive movement orders
func test_dead_ants_reject_orders() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	ant.take_damage(ant.max_health + 10.0)
	
	var result = simulation.order_move(ant.id, Vector3(10, 0, 0))
	
	assert_false(result, "test_dead_ants_reject_orders")
	assert_equal(ant.task, AntState.Task.IDLE, "test_dead_ants_task_unchanged")

# Test 9: Unknown ant IDs are rejected
func test_unknown_id_rejected() -> void:
	var result = simulation.order_move(99999, Vector3(10, 0, 0))
	assert_false(result, "test_unknown_id_rejected_order_move")
	
	var ant = simulation.get_ant(99999)
	assert_true(ant == null, "test_unknown_id_rejected_get_ant")