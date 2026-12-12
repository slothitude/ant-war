extends SceneTree
class_name TestRanged

## RANGED COMBAT Acceptance Tests (TANK-SIM lane) — soldiers get GUNS. Run
## with:
##   godot --headless --path . --script res://tests/test_ranged.gd
## Expected output: RANGED TESTS: PASS
##
## All fights run REAL accelerated ticks (never faked lifecycles), same law as
## the M3 combat tests: the fire hook, projectile flight, damage and deaths
## all go through the same 20 Hz tick the game runs. A ranged kill must land
## through the same damage path as a melee kill — ant_died signal, dead-ID
## registry, carrion drop — so the tests count casualties honestly.

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	# Headless mode setup
	pass

func _initialize() -> void:  # SceneTree entry: children go under root
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR RANGED TESTS ===")

	test_soldier_fires_within_one_tick()
	test_projectile_travels_and_damages_target()
	test_ranged_kill_flows_death_carrion_like_melee()
	test_worker_and_queen_never_fire()
	test_fire_cooldown_blocks_second_shot()
	test_threat_beyond_range_no_fire_approach_continues()
	test_melee_grip_still_forms_when_adjacent()
	test_determinism_identical_projectile_id_sequences()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("RANGED TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("RANGED TESTS: FAIL")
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

# --- helpers -----------------------------------------------------------

func _new_sim() -> AntSimulation:
	var sim = AntSimulation.new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(sim)
	return sim

## Track deaths through the ONE honest channel: the ant_died signal.
func _death_recorder(sim: AntSimulation) -> Array:
	var deaths: Array = []
	sim.ant_died.connect(func(ant_id: int) -> void: deaths.append(ant_id))
	return deaths

func _spawn_worker(sim: AntSimulation, colony, position: Vector3) -> AntState:
	var ant = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER, position, colony.colony_id)
	ant.nest_position = colony.nest_position
	return ant

func _spawn_soldier(sim: AntSimulation, colony, position: Vector3, species: int = AntState.Species.FIRE) -> AntState:
	var ant = sim.spawn_ant(species, AntState.Caste.SOLDIER, position, colony.colony_id)
	ant.nest_position = colony.nest_position
	return ant

## Append any newly seen projectile ids (spawn order). Shots die on impact
## and are freed from the live array, so shot COUNT is tracked by first-seen
## id over the ticks, not by the array's current size.
func _collect_shot_ids(sim: AntSimulation, known: Dictionary, shot_ids: Array) -> void:
	for shot in sim.get_projectiles():
		if not known.has(shot.id):
			known[shot.id] = true
			shot_ids.append(shot.id)

# --- 1. A soldier with a threat at 3 m fires within one tick ---------------

func test_soldier_fires_within_one_tick() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var shooter = _spawn_soldier(sim, col_a, Vector3.ZERO)
	var victim = _spawn_worker(sim, col_b, Vector3(3, 0, 0))  # inside RANGED_RANGE, outside grip
	sim.order_attack(shooter.id, victim.id)

	sim._physics_process(0.05)  # ONE tick

	var shots: Array = sim.get_projectiles()
	assert_equal(shots.size(), 1, "test_fire_projectile_exists_after_one_tick")
	if shots.size() == 1:
		var shot = shots[0]
		assert_equal(shot.shooter_id, shooter.id, "test_fire_shooter_id")
		assert_equal(shot.target_id, victim.id, "test_fire_target_id")
		assert_equal(int(shot.colony_id), int(col_a.colony_id), "test_fire_colony_id")
		assert_equal(shot.damage, Combat.PROJECTILE_DAMAGE, "test_fire_damage_is_const")
		assert_true(shot.alive, "test_fire_shot_alive_in_flight")
		# straight-line aim at the threat's CURRENT position: +x at PROJECTILE_SPEED
		assert_approx_equal(shot.velocity.x, Combat.PROJECTILE_SPEED, 0.001, "test_fire_velocity_toward_threat")
		assert_approx_equal(shot.velocity.z, 0.0, 0.001, "test_fire_velocity_straight_line")
		# 0.6 m per tick at PROJECTILE_SPEED 12 / 20 Hz — the flight law
		assert_approx_equal(shot.position.x, Combat.PROJECTILE_SPEED * 0.05, 0.001, "test_fire_position_advanced_one_tick")
	assert_equal(shooter.ranged_cooldown_tick, Combat.FIRE_COOLDOWN_TICKS, "test_fire_cooldown_set_to_now_plus_interval")

# --- 2. The projectile travels and lands exactly PROJECTILE_DAMAGE ---------

func test_projectile_travels_and_damages_target() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var shooter = _spawn_soldier(sim, col_a, Vector3.ZERO)
	var victim = _spawn_worker(sim, col_b, Vector3(3, 0, 0))
	var max_health: float = victim.max_health
	sim.order_attack(shooter.id, victim.id)

	# 3 m at 0.6 m/tick: the shot lands on the 5th tick (3.0 m covered).
	for i in range(5):
		sim._physics_process(0.05)

	assert_true(victim.is_alive, "test_travel_target_survives_one_hit")
	assert_approx_equal(victim.health, max_health - Combat.PROJECTILE_DAMAGE, 0.001,
		"test_travel_exact_damage_on_hit")
	assert_approx_equal(victim.position.x, 3.0, 0.001, "test_travel_stationary_target_math")
	# the shot is spent on impact and freed from the array
	assert_equal(sim.get_projectiles().size(), 0, "test_travel_spent_shot_freed")
	# exactly one shot flew: the cooldown barred the second (interval not yet up)
	assert_equal(shooter.ranged_cooldown_tick, Combat.FIRE_COOLDOWN_TICKS, "test_travel_only_one_shot_so_far")

# --- 3. A ranged kill flows through the ONE death path, like melee ---------

func test_ranged_kill_flows_death_carrion_like_melee() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var deaths := _death_recorder(sim)
	var grip_log: Array = []
	sim.ant_gripped.connect(func(a: int, b: int) -> void: grip_log.append([a, b]))
	var shooter = _spawn_soldier(sim, col_a, Vector3.ZERO)
	var victim = _spawn_worker(sim, col_b, Vector3(3, 0, 0))
	victim.health = 2.0  # one shot is lethal
	var victim_pos: Vector3 = victim.position
	sim.order_attack(shooter.id, victim.id)

	for i in range(6):
		sim._physics_process(0.05)

	assert_true(deaths.has(victim.id), "test_kill_death_signalled")
	assert_true(sim.dead_ant_ids.has(victim.id), "test_kill_registered_dead_forever")
	var corpse = sim.get_ant(victim.id)
	assert_true(corpse != null and not corpse.is_alive, "test_kill_corpse_is_dead")
	# ranged: no grip was ever formed — the kill came from range, not the grind
	assert_equal(grip_log.size(), 0, "test_kill_no_grip_ranged_only")
	assert_equal(shooter.grip_partner_id, -1, "test_kill_shooter_never_gripped")
	# carrion flows exactly as a melee kill: the corpse becomes forageable food
	var carrion: FoodSource = null
	for source in sim.food_sources.values():
		if source.kind == "carrion" and source.position.distance_to(victim_pos) < 0.1:
			carrion = source
	assert_true(carrion != null, "test_kill_carrion_spawned")
	if carrion != null:
		assert_approx_equal(carrion.amount, Combat.CARRION_WORKER, 0.001, "test_kill_carrion_worker_amount")
		assert_true(carrion.is_usable(), "test_kill_carrion_usable")

# --- 4. The caste law: workers and queens never fire -----------------------

func test_worker_and_queen_never_fire() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var worker = _spawn_worker(sim, col_a, Vector3.ZERO)
	var queen = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.QUEEN, Vector3(0, 0, -4), col_a.colony_id)
	queen.nest_position = col_a.nest_position
	var victim = _spawn_worker(sim, col_b, Vector3(3, 0, 0))
	sim.order_attack(worker.id, victim.id)
	sim.order_attack(queen.id, victim.id)

	for i in range(12):
		sim._physics_process(0.05)

	assert_equal(sim.get_projectiles().size(), 0, "test_nofire_worker_queen_no_projectiles")
	assert_equal(worker.ranged_cooldown_tick, -1, "test_nofire_worker_cooldown_never_set")
	assert_equal(queen.ranged_cooldown_tick, -1, "test_nofire_queen_cooldown_never_set")

# --- 5. The cooldown: no second shot until FIRE_COOLDOWN_TICKS -------------

func test_fire_cooldown_blocks_second_shot() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var shooter = _spawn_soldier(sim, col_a, Vector3.ZERO)
	var victim = _spawn_worker(sim, col_b, Vector3(5, 0, 0))  # 5 m: room for several shots
	sim.order_attack(shooter.id, victim.id)
	var shot_ids: Array = []
	var known := {}

	sim._physics_process(0.05)  # tick 1: first shot
	_collect_shot_ids(sim, known, shot_ids)
	assert_equal(shot_ids.size(), 1, "test_cooldown_first_shot_fires")
	assert_equal(shooter.ranged_cooldown_tick, Combat.FIRE_COOLDOWN_TICKS, "test_cooldown_value_set")

	for i in range(11):  # ticks 2..12: the barrel is still hot
		sim._physics_process(0.05)
		_collect_shot_ids(sim, known, shot_ids)
	assert_equal(shot_ids.size(), 1, "test_cooldown_blocks_second_shot_in_interval")

	sim._physics_process(0.05)  # tick 13 (tick_count 12): cooldown lifted
	_collect_shot_ids(sim, known, shot_ids)
	assert_equal(shot_ids.size(), 2, "test_cooldown_second_shot_after_interval")

	for i in range(11):  # ticks 14..24: hot again
		sim._physics_process(0.05)
		_collect_shot_ids(sim, known, shot_ids)
	assert_equal(shot_ids.size(), 2, "test_cooldown_blocks_again_next_interval")
	sim._physics_process(0.05)  # tick 25 (tick_count 24): third shot
	_collect_shot_ids(sim, known, shot_ids)
	assert_equal(shot_ids.size(), 3, "test_cooldown_third_shot_after_interval")
	# the spawn sequence is the sim's projectile id sequence: 1, 2, 3
	assert_true(JSON.stringify(shot_ids) == JSON.stringify([1, 2, 3]),
		"test_cooldown_spawn_ids_sequential", "ids: " + str(shot_ids))

# --- 6. A threat beyond RANGED_RANGE draws no fire; approach continues -----

func test_threat_beyond_range_no_fire_approach_continues() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var shooter = _spawn_soldier(sim, col_a, Vector3.ZERO)
	var victim = _spawn_worker(sim, col_b, Vector3(10, 0, 0))  # beyond RANGED_RANGE 6
	sim.order_attack(shooter.id, victim.id)

	for i in range(12):
		sim._physics_process(0.05)

	assert_equal(sim.get_projectiles().size(), 0, "test_far_no_projectiles")
	assert_equal(shooter.ranged_cooldown_tick, -1, "test_far_cooldown_never_set")
	assert_true(shooter.position.x > 0.5, "test_far_approach_continues",
		"shooter x: " + str(shooter.position.x))

# --- 7. Adjacent threats stay melee: grip still forms, no shot -------------

func test_melee_grip_still_forms_when_adjacent() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var soldier = _spawn_soldier(sim, col_a, Vector3.ZERO)
	var victim = _spawn_worker(sim, col_b, Vector3(0.4, 0, 0))  # inside grip range
	sim.order_attack(soldier.id, victim.id)

	var gripped := false
	for i in range(10):
		sim._physics_process(0.05)
		if soldier.grip_partner_id == victim.id and victim.grip_partner_id == soldier.id:
			gripped = true
			break

	assert_true(gripped, "test_melee_grip_still_forms")
	assert_equal(sim.get_projectiles().size(), 0, "test_melee_no_projectiles_at_grip_range")
	assert_equal(soldier.ranged_cooldown_tick, -1, "test_melee_no_cooldown_set")
	assert_true(victim.health < victim.max_health, "test_melee_grind_damage_flows")

# --- 8. Determinism: identical setups fire identical id sequences ----------

func test_determinism_identical_projectile_id_sequences() -> void:
	var ids_a := _run_and_collect_shot_ids(30)
	var ids_b := _run_and_collect_shot_ids(30)
	assert_true(ids_a.size() >= 2, "test_det_shots_fired", "shots: " + str(ids_a))
	assert_true(JSON.stringify(ids_a) == JSON.stringify(ids_b), "test_det_identical_id_sequences",
		"a=" + str(ids_a) + " b=" + str(ids_b))

## Run a fresh identical battle for `ticks` and return the projectile ids in
## spawn order (first-seen order over the live arrays, tick by tick).
func _run_and_collect_shot_ids(ticks: int) -> Array:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var shooter = _spawn_soldier(sim, col_a, Vector3.ZERO)
	var victim = _spawn_worker(sim, col_b, Vector3(5, 0, 0))
	sim.order_attack(shooter.id, victim.id)
	var seen: Array = []
	var known := {}
	for i in range(ticks):
		sim._physics_process(0.05)
		_collect_shot_ids(sim, known, seen)
	sim.free()
	return seen

# Required for SceneTree script
func _ready() -> void:
	pass
