extends SceneTree
class_name TestNurse

## NURSE Acceptance Tests — the tended brood is the vault's heartbeat.
## Run with: godot --headless --path . --script res://tests/test_nurse.gd
## Expected output: NURSE TESTS: PASS
##
## THE NURSE LAW (nurse lane, design 3.2 life cycle): a worker on Task.NURSE
## walks its colony's brood chamber anchor and tends its claimed larva —
## ONE NURSER PER LARVA (nearest-unclaimed, brood-id tiebreak, recomputed
## every tick); within NURSE_REACH the claimed larva books NURSE_ACCEL-fold
## growth, so a tended larva matures in half the time. The AI economy sends
## up to NURSE_MAX idle workers as nurses through order_nurse (M4 law:
## counted, audit-clean). Lifecycles run REAL ticks at 20 Hz; only the
## duration constants are shortened (the test_m2 law — never faked).

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	# Headless mode setup
	pass

func _initialize() -> void:  # SceneTree entry: children go under root
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR NURSE TESTS ===")

	test_tended_larva_grows_two_fold()
	test_tended_larva_matures_first()
	test_tended_larva_eats_the_same_per_second()
	test_one_nurser_per_larva_claim_law()
	test_nurse_stands_down_when_brood_empties()
	test_nurse_walks_the_registered_chamber_anchor()
	test_ai_economy_assigns_nurses()
	test_ai_nurse_cap_is_min_of_larvae_and_max()
	test_non_nurse_workers_unaffected()
	test_nurse_law_deterministic()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("NURSE TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("NURSE TESTS: FAIL")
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

func assert_approx_equal(actual: float, expected: float, tolerance: float, test_name: String) -> void:
	assert_true(abs(actual - expected) <= tolerance, test_name, "Expected ~" + str(expected) + ", got " + str(actual) + " (tolerance " + str(tolerance) + ")")

func assert_equal(actual: Variant, expected: Variant, test_name: String, message: String = "") -> void:
	assert_true(actual == expected, test_name, "Expected " + str(expected) + ", got " + str(actual) + ((". " + message) if message != "" else ""))

# --- helpers -----------------------------------------------------------

func _new_sim() -> AntSimulation:
	var sim = AntSimulation.new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-60, -60, 120, 120)
	root.add_child(sim)
	return sim

## Colony with the design-doc lifecycle constants shortened for tick speed.
## Costs (12 / 36) and the feeding law (4 food / window) stay untouched.
func _brood_colony(sim: AntSimulation, nest: Vector3 = Vector3.ZERO,
		larva_duration_s: float = 0.4):
	var colony = sim.add_colony(nest, 1000.0, 2000.0)
	colony.queen.lay_interval = 9999.0  # this suite lays its own paid eggs
	colony.egg_incubation_s = 0.3
	colony.larva_duration_s = larva_duration_s
	colony.pupa_duration_s = 0.3
	colony.larva_feed_window_s = 1.0
	return colony

func _worker(sim: AntSimulation, colony, pos: Vector3) -> AntState:
	var ant = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER, pos, colony.colony_id)
	ant.nest_position = colony.nest_position
	return ant

func _run_both(sim_a: AntSimulation, sim_b: AntSimulation, ticks: int) -> void:
	for i in range(ticks):
		sim_a._physics_process(0.05)
		sim_b._physics_process(0.05)

func _larvae_of(colony) -> Array:
	var result: Array = []
	for b in colony.brood:
		if b.alive and b.stage == Brood.Stage.LARVA:
			result.append(b)
	return result

func _count_task(sim: AntSimulation, colony, task: int) -> int:
	var count := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony.colony_id and ant.task == task:
			count += 1
	return count

func _ai_nurse_log_count(ai) -> int:
	var count := 0
	for entry in ai.action_log:
		if entry["api"] == "order_nurse":
			count += 1
	return count

## Hatch a paid egg into a larva on real ticks (the M2 lifecycle, accelerated).
## Returns the tick it hatched on.
func _hatch(sim: AntSimulation, egg, max_ticks: int = 100) -> int:
	var ticks := 0
	while egg.stage != Brood.Stage.LARVA and ticks < max_ticks:
		sim._physics_process(0.05)
		ticks += 1
	return ticks

# --- 1. THE ACCELERATION: one tended tick doubles the larva's growth -------

func test_tended_larva_grows_two_fold() -> void:
	# A/B: identical colonies, one paid egg each; colony B's nurse stands AT
	# the chamber. One nursing tick advances the tended larva NURSE_ACCEL-fold.
	var sim_a = _new_sim()
	var sim_b = _new_sim()
	var colony_a = _brood_colony(sim_a)
	var colony_b = _brood_colony(sim_b)
	var egg_a = colony_a.lay_egg(AntState.Caste.WORKER)
	var egg_b = colony_b.lay_egg(AntState.Caste.WORKER)
	assert_true(egg_a != null and egg_b != null, "test_accel_eggs_laid")

	var hatch_a := _hatch(sim_a, egg_a)
	var hatch_b := _hatch(sim_b, egg_b)
	assert_true(egg_a.stage == Brood.Stage.LARVA, "test_accel_larva_a")
	assert_true(egg_b.stage == Brood.Stage.LARVA, "test_accel_larva_b")
	assert_true(hatch_a == hatch_b, "test_accel_hatches_in_lockstep",
		"A=" + str(hatch_a) + " B=" + str(hatch_b))

	# The nurse is ordered the tick the larvae exist (the AI economy's own
	# sequence: _living_larvae gates the assignment). The claim lands on the
	# next law pass. One tick later both books are live: A grows the base
	# delta, B the base delta PLUS the tended share (NURSE_ACCEL fold).
	var nurse = _worker(sim_b, colony_b, colony_b.nest_position)  # AT the anchor
	sim_b.order_nurse(nurse.id)
	_run_both(sim_a, sim_b, 1)
	assert_true(sim_b.nurse_claims.has(nurse.id), "test_accel_nurse_claimed_larva")
	assert_true(sim_b.nurse_claims.get(nurse.id, null) == egg_b, "test_accel_claim_is_the_larva")
	assert_true(egg_b.tended, "test_accel_larva_marked_tended")
	assert_false(egg_a.tended, "test_accel_untouched_larva_never_tended")
	assert_approx_equal(egg_a.stage_age, 0.05, 0.001, "test_accel_base_growth_one_tick")
	assert_approx_equal(egg_b.stage_age, 0.1, 0.001, "test_accel_tended_growth_is_two_fold")
	assert_approx_equal(egg_b.stage_age, egg_a.stage_age * 2.0, 0.001, "test_accel_fold_is_two")

# --- 2. THE VITALS: the tended larva matures first (timed A/B) --------------

func test_tended_larva_matures_first() -> void:
	var sim_a = _new_sim()
	var sim_b = _new_sim()
	var colony_a = _brood_colony(sim_a)
	var colony_b = _brood_colony(sim_b)
	var egg_a = colony_a.lay_egg(AntState.Caste.WORKER)
	var egg_b = colony_b.lay_egg(AntState.Caste.WORKER)
	_hatch(sim_a, egg_a)
	_hatch(sim_b, egg_b)
	# The nurse joins the moment the larvae exist (the AI's own sequence).
	var nurse = _worker(sim_b, colony_b, colony_b.nest_position)
	sim_b.order_nurse(nurse.id)

	# Run REAL ticks until each colony's first brood adult matures; the
	# tended side must cross the line strictly earlier — and the untended
	# side must still complete (a real lifecycle, just slower).
	var matured_a := -1
	var matured_b := -1
	var ticks := 0
	while ticks < 600 and (matured_a < 0 or matured_b < 0):
		_run_both(sim_a, sim_b, 1)
		ticks += 1
		if matured_b < 0 and colony_b.total_matured >= 1:
			matured_b = sim_b.tick_count
		if matured_a < 0 and colony_a.total_matured >= 1:
			matured_a = sim_a.tick_count

	assert_true(matured_b > 0, "test_mature_first_tended_matured", "tick=" + str(matured_b))
	assert_true(matured_a > 0, "test_mature_first_untended_matured_too", "tick=" + str(matured_a))
	assert_true(matured_b < matured_a, "test_mature_first_tended_is_first",
		"tended=" + str(matured_b) + " untended=" + str(matured_a))
	# Roughly half the larva stage: the tended life ran ~4 larva ticks, the
	# free-running one ~8 (pupa duration is identical on both sides).
	assert_true(matured_a - matured_b >= 2, "test_mature_first_half_time_gap",
		"gap=" + str(matured_a - matured_b))

# --- 3. THE FEEDING LAW IS UNTOUCHED: same per-second, less wall-clock ------

func test_tended_larva_eats_the_same_per_second() -> void:
	var sim_a = _new_sim()
	var sim_b = _new_sim()
	var colony_a = _brood_colony(sim_a)
	var colony_b = _brood_colony(sim_b)
	var egg_a = colony_a.lay_egg(AntState.Caste.WORKER)
	var egg_b = colony_b.lay_egg(AntState.Caste.WORKER)
	_hatch(sim_a, egg_a)
	_hatch(sim_b, egg_b)
	var nurse = _worker(sim_b, colony_b, colony_b.nest_position)
	sim_b.order_nurse(nurse.id)

	var ticks := 0
	while ticks < 600 and (colony_a.total_matured < 1 or colony_b.total_matured < 1):
		_run_both(sim_a, sim_b, 1)
		ticks += 1

	# The tended larva ran its (shorter) larva stage on the same 4-food/window
	# law: it ate every tick it lived — strictly less wall-clock, so strictly
	# less total food per adult. Both ledgers reconcile (M2 audit).
	assert_true(colony_b.total_larva_fed > 0.0, "test_feeding_tended_was_fed")
	assert_true(colony_b.total_larva_fed < colony_a.total_larva_fed,
		"test_feeding_tended_eats_less_wallclock",
		"tended=" + str(colony_b.total_larva_fed) + " free=" + str(colony_a.total_larva_fed))
	assert_true(colony_a.audit_m2().is_empty(), "test_feeding_audit_clean_a", "; ".join(colony_a.audit_m2()))
	assert_true(colony_b.audit_m2().is_empty(), "test_feeding_audit_clean_b", "; ".join(colony_b.audit_m2()))
	assert_true(colony_a.total_starved == 0 and colony_b.total_starved == 0,
		"test_feeding_no_starvation")

# --- 4. THE CLAIM LAW: one nurser per larva ---------------------------------

func test_one_nurser_per_larva_claim_law() -> void:
	var sim = _new_sim()
	var colony = _brood_colony(sim)
	var b1 = colony.lay_egg(AntState.Caste.WORKER)
	var b2 = colony.lay_egg(AntState.Caste.WORKER)
	_hatch(sim, b1)
	_hatch(sim, b2)
	assert_true(_larvae_of(colony).size() == 2, "test_claim_two_larvae")

	# THREE nurses for TWO larvae: exactly two claims, distinct larvae,
	# distinct claimants; the surplus stands down.
	var n1 = _worker(sim, colony, colony.nest_position + Vector3(0.1, 0, 0))
	var n2 = _worker(sim, colony, colony.nest_position + Vector3(-0.1, 0, 0))
	var n3 = _worker(sim, colony, colony.nest_position + Vector3(0.0, 0, 0.2))
	sim.order_nurse(n1.id)
	sim.order_nurse(n2.id)
	sim.order_nurse(n3.id)
	sim._physics_process(0.05)

	assert_equal(sim.nurse_claims.size(), 2, "test_claim_exactly_two")
	var claimant_ids: Array = sim.nurse_claims.keys()
	var claimed_larvae: Array = sim.nurse_claims.values()
	assert_true(claimant_ids[0] != claimant_ids[1], "test_claim_distinct_nurses")
	assert_true(claimed_larvae[0] != claimed_larvae[1], "test_claim_distinct_larvae")
	assert_true(claimed_larvae.has(b1) and claimed_larvae.has(b2), "test_claim_covers_both_larvae")
	# THE TIEBREAK: larvae are abstract at the chamber (all equidistant), so
	# the nearest-unclaimed rule falls to the brood-id order — the lowest-id
	# nurse takes the lowest-id larva, deterministically.
	assert_true(sim.nurse_claims[n1.id] == b1, "test_claim_lowest_nurse_takes_lowest_larva")
	assert_true(sim.nurse_claims[n2.id] == b2, "test_claim_second_nurse_takes_second_larva")
	# The surplus nurser has nothing to tend: it stood down this same tick.
	assert_equal(_count_task(sim, colony, AntState.Task.NURSE), 2, "test_claim_surplus_stood_down")
	assert_true(n3.task == AntState.Task.IDLE, "test_claim_surplus_is_idle")
	assert_true(n3.target == null, "test_claim_surplus_orders_cleared")
	# Both claimed larvae were tended this tick; both mature faster (pinned
	# by the A/B tests above) — here just the per-larva tended book.
	assert_true(b1.tended and b2.tended, "test_claim_both_larvae_tended")

# --- 5. STAND-DOWN: brood empties, the nurse goes idle ----------------------

func test_nurse_stands_down_when_brood_empties() -> void:
	var sim = _new_sim()
	var colony = _brood_colony(sim)
	var b = colony.lay_egg(AntState.Caste.WORKER)
	_hatch(sim, b)
	var nurse = _worker(sim, colony, colony.nest_position)
	sim.order_nurse(nurse.id)

	var ticks := 0
	var tended_seen := false
	while colony.brood_count() > 0 and ticks < 400:
		sim._physics_process(0.05)
		ticks += 1
		if b.tended:
			tended_seen = true
	assert_true(colony.brood_count() == 0, "test_stand_down_brood_emptied")
	assert_true(tended_seen, "test_stand_down_larva_was_tended")
	assert_equal(colony.total_matured, 1, "test_stand_down_adult_spawned")
	for i in range(3):  # the stand-down lands the tick after the brood left
		sim._physics_process(0.05)
	assert_true(nurse.task == AntState.Task.IDLE, "test_stand_down_nurse_idle",
		"task=" + str(nurse.task))
	assert_true(nurse.target == null, "test_stand_down_orders_cleared")
	assert_true(sim.nurse_claims.is_empty(), "test_stand_down_no_claims_left")

# --- 6. THE CHAMBER ANCHOR: the nurse walks the STORED chamber, not the nest -

func test_nurse_walks_the_registered_chamber_anchor() -> void:
	var sim = _new_sim()
	# The boot carve plan (world_controller) carves the brood chambers below
	# and beside the nest; no center is stored on the Colony, so the sim
	# keeps a registration seam. Store one and the nurse walks THERE.
	var chamber := Vector3(8.0, 0.0, 0.0)
	var colony = _brood_colony(sim, Vector3.ZERO, 5.0)  # long larva stage: the nurse must arrive in time
	sim.register_brood_chamber(colony.colony_id, chamber)
	var b = colony.lay_egg(AntState.Caste.WORKER)
	_hatch(sim, b)
	# Ordered onto duty while larvae exist (the AI's own sequence); it walks
	# from far away — closer to NEITHER nest nor chamber.
	var nurse = _worker(sim, colony, Vector3(-6.0, 0.0, 0.0))
	sim.order_nurse(nurse.id)

	var ticks := 0
	var arrived := false
	while ticks < 600 and not arrived:
		sim._physics_process(0.05)
		ticks += 1
		if nurse.position.distance_to(chamber) <= AntSimulation.NURSE_REACH:
			arrived = true  # within reach the nurse stops and tends — that IS arrival
	assert_true(arrived, "test_anchor_nurse_arrived", "ticks=" + str(ticks)
		+ " pos=" + str(nurse.position))
	assert_true(nurse.position.distance_to(chamber) <= AntSimulation.NURSE_REACH,
		"test_anchor_at_registered_chamber")
	assert_true(nurse.position.distance_to(colony.nest_position) > 1.0,
		"test_anchor_not_the_default_nest")
	# One more tick at the chamber: the larva (still alive — 5 s stage) is tended.
	sim._physics_process(0.05)
	assert_true(b.alive and b.stage == Brood.Stage.LARVA, "test_anchor_larva_still_growing")
	assert_true(b.tended, "test_anchor_larva_tended_at_chamber")

# --- 7. THE ASSIGNMENT: the AI economy orders nurses through the public API --

func test_ai_economy_assigns_nurses() -> void:
	var sim = _new_sim()
	# Long-lived larvae: the economy thinks on a 20-tick cadence, so the brood
	# must still be larvae across several thinks (the 0.4 s suite default
	# matures too fast to see an assignment land).
	var colony = _brood_colony(sim, Vector3.ZERO, 4.0)
	var ai = ColonyAI.new(sim, colony, 1)  # normal
	sim.add_ai_driver(ai)
	var b1 = colony.lay_egg(AntState.Caste.WORKER)
	var b2 = colony.lay_egg(AntState.Caste.WORKER)
	_hatch(sim, b1)
	_hatch(sim, b2)
	# The idle reserve: three workers standing at the nest.
	for i in range(3):
		_worker(sim, colony, colony.nest_position + Vector3(float(i) * 0.3, 0, 0))

	# The economy thinks on the first tick (cadence 20); nurses appear within
	# a couple of thinks whichever way the forage/nurse confidences land.
	var ticks := 0
	while ticks < 100 and _count_task(sim, colony, AntState.Task.NURSE) < 1:
		sim._physics_process(0.05)
		ticks += 1
	assert_true(_count_task(sim, colony, AntState.Task.NURSE) >= 1,
		"test_ai_nurses_assigned", "ticks=" + str(ticks))
	var larvae_now: int = _larvae_of(colony).size()
	assert_true(_count_task(sim, colony, AntState.Task.NURSE) <= mini(larvae_now, ColonyAI.NURSE_MAX),
		"test_ai_nurse_count_bounded")
	# THE M4 LAW: the AI reached the world through the counted public API —
	# its journal reconciles against the sim's own counters, audit clean.
	assert_true(ai.audit_no_cheat().is_empty(), "test_ai_audit_clean",
		"; ".join(ai.audit_no_cheat()))
	assert_true(sim.order_api_calls.get("order_nurse", 0) >= _ai_nurse_log_count(ai),
		"test_ai_order_nurse_counted")

# --- 8. THE CAP: NURSE_MAX and the larva bound -------------------------------

func test_ai_nurse_cap_is_min_of_larvae_and_max() -> void:
	# (a) ONE larva, MANY idle: exactly one nurser (the larva bound). A long
	# larva stage so the brood is still a LARVA (claims are larva-only) when
	# the settle window ends.
	var sim = _new_sim()
	var colony = _brood_colony(sim, Vector3.ZERO, 8.0)
	var ai = ColonyAI.new(sim, colony, 1)
	sim.add_ai_driver(ai)
	var b = colony.lay_egg(AntState.Caste.WORKER)
	_hatch(sim, b)
	for i in range(5):
		_worker(sim, colony, colony.nest_position + Vector3(float(i) * 0.3, 0, 0))
	var ticks := 0
	while ticks < 200 and _count_task(sim, colony, AntState.Task.NURSE) < 1:
		sim._physics_process(0.05)
		ticks += 1
	for i in range(40):  # settle: forage/nurse confidences converge
		sim._physics_process(0.05)
	assert_equal(_count_task(sim, colony, AntState.Task.NURSE), 1, "test_cap_larva_bound_one_nurse")
	assert_true(ai.audit_no_cheat().is_empty(), "test_cap_audit_clean_a")

	# (b) MANY larvae, enough idle: the NURSE_MAX cap holds.
	var sim2 = _new_sim()
	var colony2 = _brood_colony(sim2, Vector3.ZERO, 4.0)
	var ai2 = ColonyAI.new(sim2, colony2, 1)
	sim2.add_ai_driver(ai2)
	var eggs: Array = []
	for i in range(6):
		eggs.append(colony2.lay_egg(AntState.Caste.WORKER))
	for e in eggs:
		_hatch(sim2, e)
	for i in range(5):
		_worker(sim2, colony2, colony2.nest_position + Vector3(float(i) * 0.3, 0, 0))
	ticks = 0
	while ticks < 200 and _count_task(sim2, colony2, AntState.Task.NURSE) < ColonyAI.NURSE_MAX:
		sim2._physics_process(0.05)
		ticks += 1
	assert_equal(_count_task(sim2, colony2, AntState.Task.NURSE), ColonyAI.NURSE_MAX,
		"test_cap_never_exceeds_nurse_max")
	assert_true(_larvae_of(colony2).size() >= ColonyAI.NURSE_MAX, "test_cap_larvae_outnumber_nurses")
	assert_true(ai2.audit_no_cheat().is_empty(), "test_cap_audit_clean_b")

# --- 9. THE RESERVE HOLDS: non-nurse workers are untouched -------------------

func test_non_nurse_workers_unaffected() -> void:
	var sim = _new_sim()
	# A long larva stage: tended, it still outlives the forager's first
	# round trip (out 4 m, home again, ~60 ticks — the deposit must land
	# while the brood is still a tended larva).
	var colony = _brood_colony(sim, Vector3.ZERO, 8.0)
	var b = colony.lay_egg(AntState.Caste.WORKER)
	_hatch(sim, b)
	var source = sim.add_food_source(Vector3(4, 0, 0), 100.0)
	var forager = _worker(sim, colony, Vector3.ZERO)
	sim.order_forage(forager.id)
	var mover = _worker(sim, colony, Vector3.ZERO)
	sim.order_move(mover.id, Vector3(-40.0, 0, 30.0))  # a long march: still moving at deposit
	var nurse = _worker(sim, colony, colony.nest_position)
	sim.order_nurse(nurse.id)

	var ticks := 0
	while colony.granary.total_deposited <= 0.0 and ticks < 200:
		sim._physics_process(0.05)
		ticks += 1
	assert_true(colony.granary.total_deposited > 0.0, "test_reserve_forager_deposited",
		"ticks=" + str(ticks))
	assert_true(forager.task == AntState.Task.FORAGE, "test_reserve_forager_keeps_loop")
	assert_true(source.amount < 100.0, "test_reserve_source_depleted")
	assert_true(mover.task == AntState.Task.MOVE, "test_reserve_mover_still_moving")
	# And the nurse still works the brood the whole time.
	assert_true(b.tended, "test_reserve_nurse_tended")
	assert_true(sim.nurse_claims.has(nurse.id), "test_reserve_nurse_claimed")

# --- 10. DETERMINISM: same build + same orders = same law -------------------

func test_nurse_law_deterministic() -> void:
	var sim_a = _new_sim()
	var sim_b = _new_sim()
	var colony_a = _brood_colony(sim_a)
	var colony_b = _brood_colony(sim_b)
	var b1 = colony_a.lay_egg(AntState.Caste.WORKER)
	var b2 = colony_b.lay_egg(AntState.Caste.WORKER)
	_hatch(sim_a, b1)
	_hatch(sim_b, b2)
	var n_a = _worker(sim_a, colony_a, colony_a.nest_position)
	var n_b = _worker(sim_b, colony_b, colony_b.nest_position)
	sim_a.order_nurse(n_a.id)
	sim_b.order_nurse(n_b.id)

	for i in range(120):
		sim_a._physics_process(0.05)
		sim_b._physics_process(0.05)

	assert_equal(sim_a.tick_count, sim_b.tick_count, "test_det_ticks")
	assert_equal(colony_a.brood_count(), colony_b.brood_count(), "test_det_brood_count")
	assert_true(b1.stage == b2.stage, "test_det_stage")
	assert_true(b1.stage_age == b2.stage_age, "test_det_stage_age",
		str(b1.stage_age) + " vs " + str(b2.stage_age))
	assert_true(n_a.task == n_b.task, "test_det_task")
	assert_true(n_a.position == n_b.position, "test_det_position",
		str(n_a.position) + " vs " + str(n_b.position))
	assert_equal(sim_a.nurse_claims.size(), sim_b.nurse_claims.size(), "test_det_claims")
	assert_equal(colony_a.total_matured, colony_b.total_matured, "test_det_matured")

# Required for SceneTree script
func _ready() -> void:
	pass
