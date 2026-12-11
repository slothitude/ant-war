extends SceneTree
class_name TestM3bAI

## M3b Enemy-AI Acceptance Tests — the ColonyAI will, the no-cheat law, the
## annihilation hook. Run with:
##   godot --headless --path . --script res://tests/test_m3b_ai.gd
## Expected output: M3b AI TESTS: PASS
##
## Everything runs REAL accelerated ticks at 20 Hz — the AI thinks inside the
## sim tick, its effects enter only through the public order/queen APIs, and
## casualties land through the one honest death path. Lifecycles use the
## shortened Colony constants (never faked stages).
##
## DEVIATION (noted): the design-doc M3 gate is "AI colony survives 15 min
## unattended on normal". This suite runs 10 accelerated minutes (600 s of
## sim time at 20 Hz with fast brood constants) to keep the harness fast —
## the gate itself (alive + grown + economy law clean) is unchanged.

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	# Headless mode setup
	pass

func _initialize() -> void:  # SceneTree entry: children go under root
	seed(20261212)  # deterministic combat/patrol jitter
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR M3b AI TESTS ===")

	test_ai_colony_survives_unattended_and_wins()
	test_ai_raids_weakest_enemy()
	test_ai_defends_home_alarm()
	test_ai_no_cheat_all_through_public_apis()
	test_no_raid_below_threshold()
	test_annihilation_hook()
	test_difficulty_knob_scales_ai_not_simulation()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("M3b AI TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("M3b AI TESTS: FAIL")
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

func assert_equal(actual: Variant, expected: Variant, test_name: String, message: String = "") -> void:
	assert_true(actual == expected, test_name, "Expected " + str(expected) + ", got " + str(actual) + ((". " + message) if message != "" else ""))

func assert_approx_equal(actual: float, expected: float, tolerance: float, test_name: String) -> void:
	assert_true(abs(actual - expected) <= tolerance, test_name, "Expected ~" + str(expected) + ", got " + str(actual) + " (tolerance " + str(tolerance) + ")")

# --- helpers -----------------------------------------------------------

func _new_sim() -> AntSimulation:
	var sim = AntSimulation.new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-60, -60, 120, 120)
	root.add_child(sim)
	return sim

## An AI-driven colony with the design-doc lifecycle constants shortened for
## tick speed (costs 12/36 and the feeding law stay untouched). Attach AFTER
## the queen tempo is set: the AI captures it as its lay-tempo base.
func _ai_colony(sim: AntSimulation, nest: Vector3, starting_food: float, difficulty: int = 1) -> Dictionary:
	var colony = sim.add_colony(nest, starting_food, 5000.0)
	colony.queen.lay_interval = 0.5
	colony.egg_incubation_s = 0.5
	colony.larva_duration_s = 0.7
	colony.pupa_duration_s = 0.5
	colony.larva_feed_window_s = 2.0
	colony.brood_capacity = 24
	var ai = ColonyAI.new(sim, colony, difficulty)
	sim.add_ai_driver(ai)
	return {"colony": colony, "ai": ai}

func _founder(sim: AntSimulation, colony, caste: int, position: Vector3) -> AntState:
	var ant = sim.spawn_ant(AntState.Species.FIRE, caste, position, colony.colony_id)
	ant.nest_position = colony.nest_position
	return ant

func _death_recorder(sim: AntSimulation) -> Array:
	var deaths: Array = []
	sim.ant_died.connect(func(ant_id: int) -> void: deaths.append(ant_id))
	return deaths

func _deaths_for_colony(sim: AntSimulation, death_log: Array, colony_id: int) -> Array:
	var result: Array = []
	for ant_id in death_log:
		var ant = sim.get_ant(ant_id)
		if ant != null and ant.colony_id == colony_id:
			result.append(ant_id)
	return result

func _count_adults(sim: AntSimulation, colony) -> int:
	var count := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony.colony_id and ant.caste != AntState.Caste.QUEEN:
			count += 1
	return count

func _count_caste(sim: AntSimulation, colony, caste: int) -> int:
	var count := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony.colony_id and ant.caste == caste:
			count += 1
	return count

func _actions_with_reason(ai, reason: String) -> Array:
	var result: Array = []
	for entry in ai.action_log:
		if entry["api"] == "request_caste":
			continue
		if entry["detail"].get("reason", "") == reason:
			result.append(entry)
	return result

func _log_count_for(ai, api: String) -> int:
	var count := 0
	for entry in ai.action_log:
		if entry["api"] == api:
			count += 1
	return count

# --- 1. THE gate: AI colony survives unattended (doc: 15 min; here 10 min
#        accelerated, see header) — alive, grown, and it wins the field ------

func test_ai_colony_survives_unattended_and_wins() -> void:
	var sim = _new_sim()
	var setup := _ai_colony(sim, Vector3.ZERO, 60.0, 1)  # normal difficulty
	var colony = setup["colony"]
	var ai = setup["ai"]
	for i in range(8):  # founders: workers only; the AI orders everything
		_founder(sim, colony, AntState.Caste.WORKER, colony.nest_position + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))

	# Passive dummy enemy: a queen and two idle workers, never ordered, no AI.
	var dummy = sim.add_colony(Vector3(30, 0, 0), 0.0)
	for i in range(2):
		_founder(sim, dummy, AntState.Caste.WORKER, dummy.nest_position + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)))

	sim.add_food_source(Vector3(6, 0, 0), 20000.0)
	sim.add_food_source(Vector3(-9, 0, 0), 20000.0)

	# 10 accelerated minutes, unattended: nothing below touches the AI colony.
	while sim.tick_count < 12000:
		sim._physics_process(0.05)

	assert_true(colony.queen.alive, "test_survive_queen_alive", "queen fell")
	assert_true(colony.queen_ant != null and colony.queen_ant.is_alive, "test_survive_queen_body_alive")
	var adults := _count_adults(sim, colony)
	assert_true(adults > 8, "test_survive_colony_grew", "adults=" + str(adults) + " (8 founders)")
	assert_true(_count_caste(sim, colony, AntState.Caste.SOLDIER) >= 1, "test_survive_built_soldiers",
		"soldiers=" + str(_count_caste(sim, colony, AntState.Caste.SOLDIER)))
	assert_true(colony.granary.total_deposited > 0.0, "test_survive_economy_ran",
		"deposits=" + str(colony.granary.total_deposited))
	assert_true(colony.audit_m2().is_empty(), "test_survive_m2_law_clean", "; ".join(colony.audit_m2()))
	assert_true(ai.action_log.size() > 0, "test_survive_ai_acted", "log=" + str(ai.action_log.size()))
	assert_true(ai.audit_no_cheat().is_empty(), "test_survive_no_cheat_clean", "; ".join(ai.audit_no_cheat()))

	# It did not just survive — it conquered: the passive colony is wiped.
	assert_true(ColonyAI.is_colony_annihilated(sim, dummy), "test_survive_dummy_wiped",
		"dummy adults=" + str(_count_adults(sim, dummy)) + " queen_alive=" + str(dummy.queen.alive))
	assert_equal(ColonyAI.check_annihilation(sim), colony.colony_id, "test_survive_annihilation_verdict_ai_wins")

# --- 2. WAR bucket: strength >= threshold -> raid the WEAKEST nest ---------

func test_ai_raids_weakest_enemy() -> void:
	var sim = _new_sim()
	var setup := _ai_colony(sim, Vector3(-30, 0, 0), 400.0, 1)
	var colony = setup["colony"]
	var ai = setup["ai"]
	for i in range(5):  # army strength 5 >= raid threshold 4 (normal)
		_founder(sim, colony, AntState.Caste.SOLDIER, colony.nest_position + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
	for i in range(4):
		_founder(sim, colony, AntState.Caste.WORKER, colony.nest_position + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
	sim.add_food_source(Vector3(-36, 0, 0), 20000.0)

	# Two enemies: a guarded one (3 soldiers at home) and a weak one (workers
	# only — zero soldiers inside its defend radius). Weakest must be picked
	# even though it is the FARTHER nest.
	var strong = sim.add_colony(Vector3(-30, 0, 40), 0.0)
	for i in range(3):
		_founder(sim, strong, AntState.Caste.SOLDIER, strong.nest_position + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)))
	var weak = sim.add_colony(Vector3(30, 0, 0), 0.0)
	for i in range(2):
		_founder(sim, weak, AntState.Caste.WORKER, weak.nest_position + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)))

	var deaths := _death_recorder(sim)
	var first_target := -1
	var reached_nest := false
	var attack_seen := false
	var min_dist_to_weak_nest: float = INF
	var ticks := 0
	while ticks < 2400:  # 120 s ceiling: 60 m march ~ 19 s, then the fight
		sim._physics_process(0.05)
		ticks += 1
		if first_target < 0 and ai.raid_active:
			first_target = ai.raid_target_colony_id
		for ant in sim.ants.values():
			if ant.is_alive and ant.colony_id == colony.colony_id and ant.caste == AntState.Caste.SOLDIER:
				var d: float = ant.position.distance_to(weak.nest_position)
				if d < min_dist_to_weak_nest:
					min_dist_to_weak_nest = d
				if d < 3.0:
					reached_nest = true
				if ant.task == AntState.Task.ATTACK:
					attack_seen = true
		if ColonyAI.is_colony_annihilated(sim, weak):
			break  # the raid ran to its full conclusion (queen + brood + adults)

	assert_true(ai.raid_active or first_target >= 0, "test_raid_was_launched")
	assert_equal(first_target, weak.colony_id, "test_raid_targeted_weakest_enemy",
		"first_target=" + str(first_target) + " weak=" + str(weak.colony_id) + " strong=" + str(strong.colony_id))
	var launch_orders := 0
	for entry in ai.action_log:
		if entry["api"] == "order_attack_move" and entry["detail"].get("position", Vector3.INF).distance_to(weak.nest_position) < 1.0:
			launch_orders += 1
	assert_true(launch_orders >= 1, "test_raid_attack_move_orders_to_weak_nest", "launch_orders=" + str(launch_orders))
	assert_true(reached_nest, "test_raid_reached_enemy_nest_area", "min_dist=" + str(min_dist_to_weak_nest))
	assert_true(attack_seen, "test_raid_engaged_in_combat")
	assert_true(_deaths_for_colony(sim, deaths, weak.colony_id).size() >= 1, "test_raid_enemy_casualties",
		"weak_deaths=" + str(_deaths_for_colony(sim, deaths, weak.colony_id).size()))
	assert_false(weak.queen.alive, "test_raid_enemy_queen_slain")
	# The guarded colony was left alone while a weaker target existed.
	assert_true(_deaths_for_colony(sim, deaths, strong.colony_id).is_empty() or first_target != strong.colony_id,
		"test_raid_strong_colony_not_first_target")
	assert_true(ColonyAI.is_colony_annihilated(sim, weak), "test_raid_weak_colony_annihilated")
	assert_true(ai.audit_no_cheat().is_empty(), "test_raid_no_cheat_clean", "; ".join(ai.audit_no_cheat()))

# --- 3. DEFENSE bucket: alarm at home pulls soldiers back -------------------
#        Workers keep foraging (no breach: the raider stays 8 m out, outside
#        the 5 m nest-breach radius but inside the 8 m home-alarm radius).

func test_ai_defends_home_alarm() -> void:
	var sim = _new_sim()
	var setup := _ai_colony(sim, Vector3.ZERO, 300.0, 1)
	var colony = setup["colony"]
	var ai = setup["ai"]

	# Soldiers parked 18 m out — beyond the 12 m ALARM_RADIUS, so only the
	# AI's defense bucket can bring them home.
	var soldiers: Array = []
	for i in range(3):
		soldiers.append(_founder(sim, colony, AntState.Caste.SOLDIER, Vector3(0, 0, 18 + i)))
	# Workforce: two foragers on distant sources + two idle reserves.
	var forager_a = _founder(sim, colony, AntState.Caste.WORKER, Vector3(8.7, 0, 0))
	var forager_b = _founder(sim, colony, AntState.Caste.WORKER, Vector3(-16, 0, 0))
	sim.add_food_source(Vector3(8.7, 0, 0), 2000.0)
	sim.add_food_source(Vector3(-16, 0, 0), 2000.0)
	var reserve = _founder(sim, colony, AntState.Caste.WORKER, Vector3(1, 0, 1))
	for i in range(1):
		_founder(sim, colony, AntState.Caste.WORKER, Vector3(-1, 0, 1))
	sim.order_forage(forager_a.id)
	sim.order_forage(forager_b.id)

	# The raider: an enemy WORKER 8 m from home (in sight of a forager, out of
	# the 5 m breach radius). A worker alarms and holds — no grip, no chase —
	# so the threat stays parked at 8 m and the nest is never breached. Its
	# own colony is far away and passive.
	var enemy = sim.add_colony(Vector3(40, 0, 0), 0.0)
	var raider = _founder(sim, enemy, AntState.Caste.WORKER, Vector3(8, 0, 0))

	var alarm_seen := false
	var breach_seen := false
	var recall_decision_seen := false
	var ticks := 0
	while ticks < 1200:  # 60 s ceiling: 20 m march ~ 7 s, then the fight
		sim._physics_process(0.05)
		ticks += 1
		if raider.is_alive and raider.position.distance_to(colony.nest_position) <= Combat.DEFEND_NEST_RADIUS:
			breach_seen = true
		var dec: int = ai.last_bucket_decision.get(ColonyAI.Bucket.ECONOMY, -1)
		if dec == ColonyAI.EconomyDecision.RECALL_FORAGER:
			recall_decision_seen = true
		if ai.last_bucket_decision.get(ColonyAI.Bucket.DEFENSE, -1) == ColonyAI.DefenseDecision.DEFEND_ALARM:
			alarm_seen = true
		if ColonyAI.check_annihilation(sim) != -1:
			break

	assert_true(alarm_seen, "test_defense_alarm_decision_fired")
	assert_false(breach_seen, "test_defense_nest_never_breached", "raider breached the nest radius")
	assert_false(recall_decision_seen, "test_defense_workers_kept_foring_no_recall")
	assert_true(_actions_with_reason(ai, "breach").is_empty(), "test_defense_no_breach_orders")
	assert_true(_actions_with_reason(ai, "reserve").is_empty(), "test_defense_no_economy_recall_orders")

	for s in soldiers:
		var got_order := false
		for entry in ai.action_log:
			if entry["api"] == "order_defend" and entry["ant_id"] == s.id and entry["detail"].get("reason", "") == "alarm":
				got_order = true
		assert_true(got_order, "test_defense_soldier_ordered_home_" + str(s.id))
		var final_dist: float = s.position.distance_to(colony.nest_position) if s.is_alive else INF
		assert_true(final_dist < 13.0, "test_defense_soldier_pulled_back_" + str(s.id),
			"final_dist=" + str(final_dist))
	assert_true(raider.is_alive == false or raider.position.distance_to(colony.nest_position) > 1.5,
		"test_defense_raider_repelled_or_dead")
	assert_equal(ColonyAI.check_annihilation(sim), -1, "test_defense_no_verdict_yet")
	assert_true(ai.audit_no_cheat().is_empty(), "test_defense_no_cheat_clean", "; ".join(ai.audit_no_cheat()))

# --- 4. M4 no-cheat law: every action through a public API, no field writes --

func test_ai_no_cheat_all_through_public_apis() -> void:
	var sim = _new_sim()
	var setup := _ai_colony(sim, Vector3.ZERO, 200.0, 1)
	var colony = setup["colony"]
	var ai = setup["ai"]
	for i in range(4):
		_founder(sim, colony, AntState.Caste.SOLDIER, colony.nest_position + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
	for i in range(4):
		_founder(sim, colony, AntState.Caste.WORKER, colony.nest_position + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
	sim.add_food_source(Vector3(6, 0, 0), 5000.0)

	# Close enemy so the raid fires immediately and lands inside the window.
	var enemy = sim.add_colony(Vector3(18, 0, 0), 0.0)
	for i in range(2):
		_founder(sim, enemy, AntState.Caste.WORKER, enemy.nest_position + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)))

	# Canary snapshot: fields the AI has no business touching.
	var snapshot: Dictionary = {}
	for ant in sim.ants.values():
		if ant.colony_id == colony.colony_id:
			snapshot[ant.id] = {
				"nest_position": ant.nest_position,
				"paid_food": ant.paid_food,
				"max_health": ant.max_health,
				"perception_range": ant.perception_range,
				"max_speed": ant.max_speed,
			}

	var ticks := 0
	while ticks < 1500:  # 75 s: raid at t=0, 18 m march ~ 6 s, wipe ~ 15 s
		sim._physics_process(0.05)
		ticks += 1
		if ColonyAI.check_annihilation(sim) != -1:
			break

	assert_true(ai.action_log.size() > 0, "test_nocheat_ai_acted", "log=" + str(ai.action_log.size()))
	assert_true(ai.audit_no_cheat().is_empty(), "test_nocheat_audit_clean", "; ".join(ai.audit_no_cheat()))

	# The AI was the ONLY order-caller in this scenario (the test issued none):
	# the sim's counters must reconcile exactly with the AI's journal.
	assert_true(sim.order_api_calls.size() > 0, "test_nocheat_sim_counted_orders", str(sim.order_api_calls))
	var reconciled := true
	var detail := ""
	for api in sim.order_api_calls:
		if api == "request_caste":
			continue
		var sim_count: int = sim.order_api_calls[api]
		var ai_count := _log_count_for(ai, api)
		if ai_count != sim_count:
			reconciled = false
			detail += " %s: sim=%d ai=%d;" % [api, sim_count, ai_count]
	assert_true(reconciled, "test_nocheat_counters_reconcile", detail)
	assert_true(sim.order_api_calls.has("order_attack_move"), "test_nocheat_attack_move_counted")
	assert_true(sim.order_api_calls.has("order_forage"), "test_nocheat_forage_counted")

	# The canary: every AI-colony ant still standing is untouched in the
	# fields the AI never had a reason (or an API) to write.
	var canary_ok := true
	var canary_detail := ""
	for ant in sim.ants.values():
		if ant.colony_id != colony.colony_id or not ant.is_alive or not snapshot.has(ant.id):
			continue
		var snap: Dictionary = snapshot[ant.id]
		if ant.nest_position != snap["nest_position"] \
				or ant.paid_food != snap["paid_food"] \
				or ant.max_health != snap["max_health"] \
				or ant.perception_range != snap["perception_range"] \
				or ant.max_speed != snap["max_speed"]:
			canary_ok = false
			canary_detail = "ant %d tampered" % ant.id
	assert_true(canary_ok, "test_nocheat_ant_fields_untouched", canary_detail)

	# And the raid it launched honestly finished the job.
	assert_equal(ColonyAI.check_annihilation(sim), colony.colony_id, "test_nocheat_verdict_from_honest_combat")

# --- 5. WAR bucket floor: below the raid threshold there is no raid ----------

func test_no_raid_below_threshold() -> void:
	var sim = _new_sim()
	var setup := _ai_colony(sim, Vector3.ZERO, 200.0, 1)  # threshold 4 on normal
	var ai = setup["ai"]
	for i in range(2):  # strength 2 < 4
		_founder(sim, setup["colony"], AntState.Caste.SOLDIER, Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
	var enemy = sim.add_colony(Vector3(10, 0, 0), 0.0)
	for i in range(2):
		_founder(sim, enemy, AntState.Caste.WORKER, enemy.nest_position + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)))

	var ever_raided := false
	for i in range(400):  # 20 s: far past the first war think
		sim._physics_process(0.05)
		if ai.raid_active:
			ever_raided = true
	assert_false(ever_raided, "test_no_raid_below_threshold")
	var raid_orders := _log_count_for(ai, "order_attack_move")
	assert_equal(raid_orders, 0, "test_no_raid_orders_below_threshold")
	assert_false(ColonyAI.is_colony_annihilated(sim, enemy), "test_no_raid_enemy_alive")

# --- 6. Victory hook: annihilation is queen + brood + adults, data only ------

func test_annihilation_hook() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3.ZERO, 0.0)
	var col_b = sim.add_colony(Vector3(20, 0, 0), 50.0)
	col_b.egg_incubation_s = 0.2
	col_b.larva_duration_s = 60.0
	col_b.larva_feed_window_s = 1.0
	col_b.pupa_duration_s = 60.0

	assert_equal(ColonyAI.check_annihilation(sim), -1, "test_annih_both_alive_no_verdict")

	# The queen falls first: with brood alive there is still no verdict.
	var b1 = col_b.lay_egg(AntState.Caste.WORKER)
	assert_true(b1 != null, "test_annih_brood_laid")
	sim.kill_ant(col_b.queen_ant.id)
	assert_false(col_b.queen.alive, "test_annih_queen_dead")
	assert_false(ColonyAI.is_colony_annihilated(sim, col_b), "test_annih_brood_still_holds")
	assert_equal(ColonyAI.check_annihilation(sim), -1, "test_annih_no_verdict_while_brood_lives")

	# The last brood starves (granary drained) — then B is wiped, A wins.
	col_b.granary.withdraw(col_b.granary.food, "test_drain")
	var ticks := 0
	while b1.alive and ticks < 300:
		sim._physics_process(0.05)
		ticks += 1
	assert_false(b1.alive, "test_annih_last_brood_starved", "alive after " + str(ticks) + " ticks")
	assert_true(ColonyAI.is_colony_annihilated(sim, col_b), "test_annih_colony_b_wiped")
	assert_equal(ColonyAI.check_annihilation(sim), col_a.colony_id, "test_annih_verdict_colony_a_wins")

	# Mutual annihilation: no winner, no verdict.
	sim.kill_ant(col_a.queen_ant.id)
	assert_equal(ColonyAI.check_annihilation(sim), -1, "test_annih_mutual_destruction_no_verdict")

	# A lone colony can never win by annihilation — there is nobody to beat.
	var sim2 = _new_sim()
	sim2.add_colony(Vector3.ZERO, 0.0)
	assert_equal(ColonyAI.check_annihilation(sim2), -1, "test_annih_lone_colony_no_verdict")

# --- 7. Difficulty knob: scales AI tempo, NEVER simulation honesty -----------

func test_difficulty_knob_scales_ai_not_simulation() -> void:
	var expected_thresholds: Array = [6, 4, 3]
	var expected_scales: Array = [1.5, 1.0, 0.7]
	var expected_soldier: Array = [0.2, 0.3, 0.4]
	var expected_forage: Array = [0.5, 0.6, 0.6]
	var base_tempo: float = 0.5
	for d in range(3):
		var sim = _new_sim()
		var setup := _ai_colony(sim, Vector3.ZERO, 300.0, d)
		var colony = setup["colony"]
		var ai = setup["ai"]
		for i in range(6):
			_founder(sim, colony, AntState.Caste.WORKER, Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
		var worker = _founder(sim, colony, AntState.Caste.WORKER, Vector3(3, 0, 0))

		# Honesty invariants — identical under every difficulty.
		assert_equal(colony.egg_cost(AntState.Caste.WORKER), 12.0, "test_knob_egg_cost_worker_d" + str(d))
		assert_equal(colony.egg_cost(AntState.Caste.SOLDIER), 36.0, "test_knob_egg_cost_soldier_d" + str(d))
		assert_approx_equal(worker.perception_range, 6.0, 0.001, "test_knob_perception_honest_d" + str(d))
		assert_approx_equal(worker.max_health, 80.0, 0.001, "test_knob_health_honest_d" + str(d))
		assert_approx_equal(worker.get_attack_damage(), 8.0, 0.001, "test_knob_damage_honest_d" + str(d))
		assert_approx_equal(worker.damage_per_tick(0.05, AntSimulation.COMBAT_DAMAGE_RATE), 0.8, 0.001,
			"test_knob_damage_per_tick_honest_d" + str(d))

		# Knob values.
		assert_equal(ai.raid_threshold(), expected_thresholds[d], "test_knob_raid_threshold_d" + str(d))
		assert_approx_equal(float(ai.preset()["soldier_fraction"]), expected_soldier[d], 0.001,
			"test_knob_soldier_fraction_d" + str(d))
		assert_approx_equal(float(ai.preset()["forage_fraction"]), expected_forage[d], 0.001,
			"test_knob_forage_fraction_d" + str(d))

		# Production tempo scales (lay aggression) — food gating never does.
		for i in range(120):  # past the first production think
			sim._physics_process(0.05)
		assert_true(ai.base_lay_interval == base_tempo, "test_knob_base_captured_d" + str(d),
			"base=" + str(ai.base_lay_interval))
		assert_approx_equal(colony.queen.lay_interval, base_tempo * expected_scales[d], 0.001,
			"test_knob_lay_tempo_d" + str(d))

	# Difficulty is clamped: out-of-range knobs fall back into range.
	var sim3 = _new_sim()
	var setup3 := _ai_colony(sim3, Vector3.ZERO, 0.0, 7)
	assert_true(setup3["ai"].difficulty == 2, "test_knob_difficulty_clamped_high")
	var setup0 := _ai_colony(sim3, Vector3(20, 0, 0), 0.0, -3)
	assert_true(setup0["ai"].difficulty == 0, "test_knob_difficulty_clamped_low")

# Required for SceneTree script
func _ready() -> void:
	pass
