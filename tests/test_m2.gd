extends SceneTree
class_name TestM2

## M2 Acceptance Tests — the colony economy (granary, food, queen, brood)
## Run with: godot --headless --path . --script res://tests/test_m2.gd
## Expected output: M2 TESTS: PASS
##
## Lifecycles run REAL ticks at 20 Hz; only the duration constants are
## shortened (the design doc's 20 s / 25 s / 15 s / 8 s values are the
## Colony defaults — never faked, always ticked).

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	# Headless mode setup
	pass

func _initialize() -> void:  # SceneTree entry: children go under root
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR M2 TESTS ===")

	test_granary_deposit_withdraw()
	test_forage_deposits_into_granary()
	test_queen_gate_food_and_capacity()
	test_soldier_costs_x3()
	test_starved_larva_dies()
	test_fed_larva_matures()
	test_growth_20_to_40_food_income_only()
	test_m2_law_no_unpaid_adult()
	test_dead_ids_never_reused()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("M2 TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("M2 TESTS: FAIL")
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

## Colony with the design-doc lifecycle constants shortened for tick speed.
## Costs (12 / 36) and the feeding law (4 food / window) stay untouched.
func _fast_colony(starting_food: float, granary_capacity: float = 500.0):
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, starting_food, granary_capacity)
	colony.queen.lay_interval = 0.25
	colony.egg_incubation_s = 0.3
	colony.larva_duration_s = 0.4
	colony.pupa_duration_s = 0.3
	colony.larva_feed_window_s = 1.0
	return sim

func _count_adults(sim: AntSimulation, colony) -> int:
	var count := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony.colony_id and ant.caste != AntState.Caste.QUEEN:
			count += 1
	return count

func _count_brood_adults(sim: AntSimulation, colony) -> int:
	var count := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.from_brood and ant.colony_id == colony.colony_id:
			count += 1
	return count

# --- 1. Granary: deposit/withdraw, capacity, ledger ----------------------

func test_granary_deposit_withdraw() -> void:
	var g = Granary.new(100.0, 0.0)
	assert_equal(g.food, 0.0, "test_granary_starts_empty")
	assert_equal(g.deposit(30.0), 30.0, "test_granary_deposit_returns_accepted")
	assert_approx_equal(g.food, 30.0, 0.001, "test_granary_food_after_deposit")
	# Capacity clamps
	assert_equal(g.deposit(200.0), 70.0, "test_granary_deposit_clamps_at_capacity")
	assert_approx_equal(g.food, 100.0, 0.001, "test_granary_full")
	# Withdraw never exceeds stock
	assert_equal(g.withdraw(500.0, "test"), 100.0, "test_granary_withdraw_clamped")
	assert_approx_equal(g.food, 0.0, 0.001, "test_granary_emptied")
	assert_true(g.ledger_reconciles(), "test_granary_ledger_reconciles")

# --- 2. Forage loop: source -> carry -> granary --------------------------

func test_forage_deposits_into_granary() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 0.0, 500.0)
	var source = sim.add_food_source(Vector3(6, 0, 0), 100.0)
	var ant = sim.spawn_ant(AntState.Species.LEAF_CUTTER, AntState.Caste.WORKER, Vector3.ZERO, colony.colony_id)
	ant.nest_position = colony.nest_position
	sim.order_forage(ant.id)

	var ticks := 0
	while colony.granary.total_deposited <= 0.0 and ticks < 400:
		sim._physics_process(0.05)
		ticks += 1

	assert_true(colony.granary.total_deposited > 0.0, "test_forage_deposits_into_granary", "no deposit after " + str(ticks) + " ticks")
	assert_true(source.amount < 100.0, "test_forage_depletes_source")
	assert_approx_equal(colony.granary.food, 100.0 - source.amount, 0.01, "test_forage_deposit_matches_take")
	assert_true(ant.task == AntState.Task.FORAGE, "test_forage_loops_after_deposit")
	# Deposit must have been journaled as income (no food invented).
	assert_approx_equal(colony.granary.total_deposited, 100.0 - source.amount, 0.01, "test_forage_income_ledger")

# --- 3. Queen gate: food-gated AND capacity-gated -------------------------

func test_queen_gate_food_and_capacity() -> void:
	# Food gate: 5 food < worker cost 12 -> WAIT, no egg.
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 5.0, 500.0)
	colony.queen.lay_interval = 0.1
	for i in range(30):
		sim._physics_process(0.05)
	assert_equal(colony.total_eggs_laid, 0, "test_queen_waits_without_food")
	assert_approx_equal(colony.granary.food, 5.0, 0.001, "test_queen_no_debit_while_waiting")

	# Food arrives -> LAY, debit 12.
	colony.granary.deposit(100.0)
	for i in range(30):
		sim._physics_process(0.05)
		if colony.total_eggs_laid >= 1:
			break
	assert_true(colony.total_eggs_laid >= 1, "test_queen_lays_when_fed")
	assert_approx_equal(colony.granary.food, 105.0 - 12.0, 0.001, "test_queen_lay_debits_12")

	# Capacity gate: brood_capacity 1, egg still incubating -> no second egg.
	var sim2 = _new_sim()
	var colony2 = sim2.add_colony(Vector3.ZERO, 1000.0, 500.0)
	colony2.queen.lay_interval = 0.1
	colony2.brood_capacity = 1
	colony2.egg_incubation_s = 100.0  # brood slot stays occupied
	for i in range(60):
		sim2._physics_process(0.05)
	assert_equal(colony2.total_eggs_laid, 1, "test_queen_capacity_blocks_second_egg")
	assert_equal(colony2.brood_count(), 1, "test_queen_capacity_brood_holds_one")

# --- 4. Soldier costs x3 ---------------------------------------------------

func test_soldier_costs_x3() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 100.0, 500.0)
	assert_equal(colony.egg_cost(AntState.Caste.SOLDIER), 36.0, "test_soldier_egg_cost_is_36")
	assert_equal(colony.egg_cost(AntState.Caste.WORKER), 12.0, "test_worker_egg_cost_is_12")

	var s_brood = colony.lay_egg(AntState.Caste.SOLDIER)
	assert_true(s_brood != null, "test_soldier_egg_laid")
	assert_equal(s_brood.paid_food, 36.0, "test_soldier_debit_36")
	assert_approx_equal(colony.granary.food, 64.0, 0.001, "test_soldier_granary_after_36")
	assert_equal(s_brood.caste, AntState.Caste.SOLDIER, "test_soldier_caste_held_at_laying")

	var w_brood = colony.lay_egg(AntState.Caste.WORKER)
	assert_equal(w_brood.paid_food, 12.0, "test_worker_debit_12")
	assert_approx_equal(colony.granary.food, 52.0, 0.001, "test_granary_after_both_lays")
	# The queen's pending caste choice must reset to worker default.
	colony.request_caste(AntState.Caste.SOLDIER)
	assert_equal(colony.consume_pending_caste(), AntState.Caste.SOLDIER, "test_pending_caste_consumed_once")
	assert_equal(colony.consume_pending_caste(), AntState.Caste.WORKER, "test_caste_default_is_worker")

# --- 5. Starved larva dies --------------------------------------------------

func test_starved_larva_dies() -> void:
	# Granary holds exactly one egg's worth: after laying, zero food.
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 12.0, 500.0)
	colony.egg_incubation_s = 0.2      # hatches fast...
	colony.larva_duration_s = 60.0     # ...but the window must kill it, not the stage end
	colony.larva_feed_window_s = 1.0   # 4 food / 1 s demand
	var b = colony.lay_egg(AntState.Caste.WORKER)
	assert_true(b != null, "test_starve_egg_laid")
	assert_approx_equal(colony.granary.food, 0.0, 0.001, "test_starve_granary_zero_after_lay")

	var ticks := 0
	while b.alive and ticks < 120:  # 6 s ceiling; death expected ~1.2 s
		sim._physics_process(0.05)
		ticks += 1

	assert_false(b.alive, "test_starved_larva_dies", "alive after " + str(ticks) + " ticks")
	assert_true(b.starved, "test_starved_larva_marked_starved")
	assert_true(b.hunger >= colony.larva_feed_per_window - 0.001, "test_starved_larva_full_window_unfed")
	assert_true(colony.dead_brood_ids.has(b.id), "test_starved_larva_id_marked_dead")
	assert_approx_equal(colony.total_larva_fed, 0.0, 0.001, "test_starved_larva_never_fed")
	assert_equal(colony.total_matured, 0, "test_starved_larva_never_matures")
	assert_approx_equal(colony.granary.food, 0.0, 0.001, "test_starve_granary_stays_zero")

# --- 6. Fed larva matures (egg -> larva -> pupa -> adult) -------------------

func test_fed_larva_matures() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 1000.0, 2000.0)  # capacity must hold the 1000 start
	colony.egg_incubation_s = 0.3
	colony.larva_duration_s = 0.4
	colony.pupa_duration_s = 0.3
	colony.larva_feed_window_s = 1.0
	var b = colony.lay_egg(AntState.Caste.WORKER)
	assert_true(b != null, "test_mature_egg_laid")

	var ticks := 0
	var adult = null
	while ticks < 400 and adult == null:  # 20 s ceiling; expected ~1.1 s
		sim._physics_process(0.05)
		ticks += 1
		for ant in sim.ants.values():
			if ant.from_brood:
				adult = ant

	assert_true(adult != null, "test_fed_larva_matures_to_adult", "no adult after " + str(ticks) + " ticks")
	if adult != null:
		assert_true(adult.caste == AntState.Caste.WORKER, "test_adult_caste_from_laying")
		assert_equal(adult.paid_food, 12.0, "test_adult_carries_paid_cost")
		assert_true(adult.position.distance_to(colony.nest_position) < 2.0, "test_adult_emerges_at_nest")
	assert_equal(colony.total_matured, 1, "test_matured_count")
	assert_equal(b.stage, Brood.Stage.PUPA, "test_brood_finished_at_pupa")
	assert_true(colony.brood.is_empty(), "test_brood_list_emptied")
	# Feeding consumed the larva's window demand on top of the egg cost.
	assert_true(colony.granary.food <= 988.0 and colony.granary.food >= 980.0, "test_mature_granary_debited_egg_plus_feeding")
	assert_true(colony.audit_m2().is_empty(), "test_mature_audit_clean")

# --- 7. Growth gate: 20 -> 40 adults on food income only --------------------

func test_growth_20_to_40_food_income_only() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 0.0, 100000.0)  # zero starting food
	colony.queen.lay_interval = 0.25
	colony.egg_incubation_s = 0.4
	colony.larva_duration_s = 0.4
	colony.pupa_duration_s = 0.4
	colony.larva_feed_window_s = 1.0
	colony.brood_capacity = 30
	var source_a = sim.add_food_source(Vector3(8, 0, 0), 50000.0)
	var source_b = sim.add_food_source(Vector3(-8, 0, 0), 50000.0)

	var founder_ids := {}
	for i in range(20):
		var ant = sim.spawn_ant(AntState.Species.LEAF_CUTTER, AntState.Caste.WORKER, Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)), colony.colony_id)
		ant.carry_capacity = 2.0
		ant.nest_position = colony.nest_position
		founder_ids[ant.id] = true
		sim.order_forage(ant.id)

	assert_equal(_count_adults(sim, colony), 20, "test_growth_starts_at_20")

	# Run real ticks until 40 adults. No free spawning anywhere in the loop.
	var max_ticks := 6000  # 300 s ceiling; expect ~40-60 s
	var reached := false
	while sim.tick_count < max_ticks:
		sim._physics_process(0.05)
		if _count_adults(sim, colony) >= 40:
			reached = true
			break

	assert_true(reached, "test_growth_20_to_40_food_income_only", "adults=" + str(_count_adults(sim, colony)) + " ticks=" + str(sim.tick_count) + " granary=" + str(colony.granary.food) + " laid=" + str(colony.total_eggs_laid) + " matured=" + str(colony.total_matured) + " starved=" + str(colony.total_starved))

	# No free spawning: every new adult came from paid brood.
	assert_equal(_count_brood_adults(sim, colony), colony.total_matured, "test_growth_brood_adults_match_matured")
	for ant in sim.ants.values():
		if ant.from_brood:
			assert_true(ant.paid_food >= colony.egg_cost(ant.caste) - 0.001, "test_growth_every_adult_paid")

	# Food income only: granary deposits == what foragers took from sources,
	# less what is still in transit (carry is bounded by 20 x 2.0).
	var taken_from_world: float = (50000.0 - source_a.amount) + (50000.0 - source_b.amount)
	assert_approx_equal(colony.granary.total_deposited, taken_from_world, 45.0, "test_growth_income_only_from_sources_in_transit")
	assert_true(colony.total_starved == 0, "test_growth_no_starvation_under_income")

	# Granary debits sum == egg costs + feeding (adults + larvae + corpses all paid).
	var violations = colony.audit_m2()
	assert_true(violations.is_empty(), "test_growth_audit_clean", "; ".join(violations))

# --- 8. M2 law enforcement: no adult exists whose food was never paid -------

func test_m2_law_no_unpaid_adult() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 100.0, 500.0)

	# A brood item that paid nothing must be refused at the spawn gate.
	var unpaid = Brood.new(99999, colony.colony_id, AntState.Caste.WORKER, AntState.Species.FIRE, 0.0)
	var count_before: int = sim.get_ant_count()
	var violations_before: int = colony.m2_violations.size()
	var result = colony._spawn_adult(sim, unpaid)
	assert_true(result == null, "test_m2_law_unpaid_brood_refused")
	assert_equal(sim.get_ant_count(), count_before, "test_m2_law_no_ant_created")
	assert_true(colony.m2_violations.size() > violations_before, "test_m2_law_violation_logged")

	# The audit catches an adult whose payment was tampered away.
	var ant = sim.spawn_paid_ant(colony, AntState.Caste.WORKER, AntState.Species.FIRE, Vector3.ZERO, 12.0)
	assert_true(ant != null and ant.from_brood, "test_m2_law_paid_spawn_ok")
	ant.paid_food = 0.0
	var violations = colony.audit_m2()
	var caught := false
	for v in violations:
		if "unpaid" in v:
			caught = true
	assert_true(caught, "test_m2_law_audit_catches_unpaid_adult", "; ".join(violations))

# --- 9. Death marks IDs dead forever ----------------------------------------

func test_dead_ids_never_reused() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 12.0, 500.0)
	colony.egg_incubation_s = 0.2
	colony.larva_feed_window_s = 1.0
	var b1 = colony.lay_egg(AntState.Caste.WORKER)
	var ticks := 0
	while b1.alive and ticks < 120:
		sim._physics_process(0.05)
		ticks += 1
	assert_false(b1.alive, "test_ids_first_brood_dead")

	# Refund the colony and lay again: the new brood gets a fresh ID.
	colony.granary.deposit(12.0)
	var b2 = colony.lay_egg(AntState.Caste.WORKER)
	assert_true(b2 != null, "test_ids_second_brood_laid")
	assert_true(b2.id != b1.id, "test_ids_dead_brood_id_not_reused")
	assert_true(not colony.dead_brood_ids.has(b2.id), "test_ids_new_brood_not_marked_dead")

# Required for SceneTree script
func _ready() -> void:
	pass
