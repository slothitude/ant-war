extends SceneTree
class_name TestM1

## M1 Acceptance Tests
## Run with: godot --headless --path . --script res://tests/test_m1.gd
## Expected output: M1 TESTS: PASS

var simulation: AntSimulation
var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	# Headless mode setup
	pass

func _initialize() -> void:  # GSCL fix 12-11: _after_enter_tree is not a SceneTree virtual; tests never ran
	# Create simulation instance
	simulation = AntSimulation.new()
	simulation.tick_rate = 20.0
	simulation.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(simulation)  # GSCL fix 12-11: SceneTree has no self.add_child; children go under root
	
	# Run all tests
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR M1 TESTS ===")
	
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
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("M1 TESTS: FAIL")
		quit(1)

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
# GSCL fix 12-11: Array.deduplicate() does not exist in Godot 4 — the old
# body script-errored before asserting, so this test never actually ran.
func test_unique_ids() -> void:
	var ids: Array[int] = []
	for i in range(50):
		var ant = simulation.spawn_ant(0, 0, Vector3(randf_range(-10, 10), 0, randf_range(-10, 10)))
		ids.append(ant.id)

	var unique_set := {}
	for id in ids:
		unique_set[id] = true

	assert_equal(unique_set.size(), ids.size(), "test_unique_ids")

# Test 2: Ants retain independent simulation states
func test_independent_state() -> void:
	var ant1 = simulation.spawn_ant(0, 0, Vector3(-5, 0, 0))
	var ant2 = simulation.spawn_ant(0, 0, Vector3(5, 0, 0))
	
	# Modify ant1
	simulation.order_move(ant1.id, Vector3(10, 0, 0))
	
	# Tick once
	_physics_tick(0.05)
	
	# Check ant1 moved, ant2 didn't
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
	
	# Tick multiple times
	for i in range(10):
		_physics_tick(0.05)
	
	var updated_ant = simulation.get_ant(ant.id)
	assert_true(updated_ant.position.x > 0.5, "test_movement_towards_target")

# Test 4: Movement doesn't overshoot its destination
func test_no_overshoot() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	simulation.order_move(ant.id, Vector3(5, 0, 0))
	
	# Tick many times - should arrive and stop
	for i in range(100):
		_physics_tick(0.05)
	
	var updated_ant = simulation.get_ant(ant.id)
	var dist = updated_ant.position.distance_to(Vector3(5, 0, 0))
	assert_true(dist < 0.5, "test_no_overshoot", "Distance to target: " + str(dist) + ", task: " + str(updated_ant.task))

# Test 5: Simulation advances using fixed time steps
func test_fixed_timestep() -> void:
	var ant = simulation.spawn_ant(0, 0, Vector3(0, 0, 0))
	simulation.order_move(ant.id, Vector3(10, 0, 0))
	
	var initial_tick = simulation.tick_count
	
	# Simulate 1 second at 20 Hz = 20 ticks
	# But we call _physics_process with varying delta
	_physics_tick(0.03)  # 30ms
	_physics_tick(0.07)  # 70ms (should trigger 1 tick)
	_physics_tick(0.05)  # 50ms (1 tick)
	_physics_tick(0.05)  # 50ms (1 tick)
	_physics_tick(0.05)  # 50ms (1 tick)
	# Total ~250ms = 5 ticks
	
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

func _physics_tick(delta: float) -> void:
	simulation._physics_process(delta)

# Required for SceneTree script
func _ready() -> void:
	pass