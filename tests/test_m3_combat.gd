extends SceneTree
class_name TestM3Combat

## M3 Combat Acceptance Tests — threat gate, engagement, retreat, alarm, grip,
## carrion, queen guard. Run with:
##   godot --headless --path . --script res://tests/test_m3_combat.gd
## Expected output: M3 COMBAT TESTS: PASS
##
## All fights run REAL accelerated ticks (never faked lifecycles): the threat
## gate, steering, damage and deaths all go through the same 20 Hz tick the
## game runs. Casualties are counted from the ant_died signal + the sim's
## dead-ID registry — both sides, honestly.

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	# Headless mode setup
	pass

func _initialize() -> void:  # SceneTree entry: children go under root
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR M3 COMBAT TESTS ===")

	test_threat_gate_cites_candidates_and_subfloor()
	test_soldiers_engage_nearest_enemy_and_both_sides_lose_ant()
	test_wounded_ant_retreats_to_nest()
	test_army_species_never_retreats()
	test_alarm_propagates_allies_answer()
	test_grip_pair_loses_speed_and_releases_on_death()
	test_carrion_drop_is_forageable_food()
	test_queen_guard_morale_events()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("M3 COMBAT TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("M3 COMBAT TESTS: FAIL")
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

func _deaths_for_colony(sim: AntSimulation, death_log: Array, colony_id: int) -> Array:
	var result: Array = []
	for ant_id in death_log:
		var ant = sim.get_ant(ant_id)
		if ant != null and ant.colony_id == colony_id:
			result.append(ant_id)
	return result

func _spawn_worker(sim: AntSimulation, colony, position: Vector3) -> AntState:
	var ant = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER, position, colony.colony_id)
	ant.nest_position = colony.nest_position
	return ant

func _spawn_soldier(sim: AntSimulation, colony, position: Vector3, species: int = AntState.Species.FIRE) -> AntState:
	var ant = sim.spawn_ant(species, AntState.Caste.SOLDIER, position, colony.colony_id)
	ant.nest_position = colony.nest_position
	return ant

# --- 1. M3 law: the gate cites its candidates + confidence; sub-floor keeps task

func test_threat_gate_cites_candidates_and_subfloor() -> void:
	# Threat present: candidates recorded, confidence above the floor.
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-20, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(20, 0, 0), 0.0)
	var scout = _spawn_worker(sim, col_a, Vector3(-30, 0, 0))
	var raider = _spawn_worker(sim, col_b, Vector3(-29.5, 0, 0))  # 0.5 m away

	for i in range(8):
		sim._physics_process(0.05)

	assert_true(scout.last_threat_candidates.size() >= 3, "test_gate_threat_builds_candidates",
		"candidates: " + str(scout.last_threat_candidates.keys()))
	assert_true(scout.last_threat_candidates.has(Combat.ThreatDecision.ENGAGE), "test_gate_cites_engage")
	assert_true(scout.last_threat_candidates.has(Combat.ThreatDecision.ALARM), "test_gate_cites_alarm")
	assert_true(scout.last_threat_decision == Combat.ThreatDecision.ALARM, "test_worker_alarms_not_engages",
		"decision: " + Combat.decision_name(scout.last_threat_decision))
	assert_true(scout.last_threat_confidence > Combat.DECISION_FLOOR, "test_gate_cites_confidence")
	assert_true(scout.task == AntState.Task.DEFEND, "test_gate_alarm_defends", "task: " + str(scout.task))
	# The raider (also a worker, full health) answers with its own gate decision.
	assert_true(raider.last_threat_decision == Combat.ThreatDecision.ALARM, "test_both_sides_run_gate")

	# Sub-floor law: no threat -> only the floor candidate -> previous task kept.
	var sim2 = _new_sim()
	var col2 = sim2.add_colony(Vector3.ZERO, 0.0)
	sim2.add_food_source(Vector3(6, 0, 0), 100.0)
	var forager = _spawn_worker(sim2, col2, Vector3.ZERO)
	sim2.order_forage(forager.id)
	for i in range(10):
		sim2._physics_process(0.05)
	assert_true(forager.task == AntState.Task.FORAGE, "test_subfloor_keeps_forage", "task: " + str(forager.task))
	assert_true(forager.last_threat_candidates.size() == 1, "test_no_threat_only_floor_candidate")
	assert_true(forager.last_threat_decision == -1, "test_no_threat_no_decision_recorded")

# --- 2. Two colonies fight: soldiers engage nearest enemy, casualties both sides

func test_soldiers_engage_nearest_enemy_and_both_sides_lose_ant() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var death_log := _death_recorder(sim)

	# Two isolated ARMY-soldier duels, 20 m apart (no cross-targeting, no
	# cross-alarm: both poll and ALARM stop well short of the gap). ARMY ants
	# are panic-immune — no retreats, each duel runs honestly to the death.
	# West: full-health A vs pre-wounded B. East: pre-wounded A vs full B.
	var a1 = _spawn_soldier(sim, col_a, Vector3(-10.4, 0, 0), AntState.Species.ARMY)
	var b1 = _spawn_soldier(sim, col_b, Vector3(-9.6, 0, 0), AntState.Species.ARMY)
	b1.health = b1.max_health * 0.25
	var a2 = _spawn_soldier(sim, col_a, Vector3(9.6, 0, 0), AntState.Species.ARMY)
	a2.health = a2.max_health * 0.25
	var b2 = _spawn_soldier(sim, col_b, Vector3(10.4, 0, 0), AntState.Species.ARMY)

	# Gates fire within 5 ticks: each soldier engages its NEAREST enemy.
	var engaged := false
	for i in range(10):
		sim._physics_process(0.05)
		if a1.task == AntState.Task.ATTACK and b1.task == AntState.Task.ATTACK \
				and a2.task == AntState.Task.ATTACK and b2.task == AntState.Task.ATTACK:
			engaged = true
			break
	assert_true(engaged, "test_fight_soldiers_engage")
	if engaged:
		assert_equal(a1.target, b1.id, "test_fight_a1_targets_nearest_enemy")
		assert_equal(b1.target, a1.id, "test_fight_b1_targets_nearest_enemy")
		assert_equal(a2.target, b2.id, "test_fight_a2_targets_nearest_enemy")
		assert_equal(b2.target, a2.id, "test_fight_b2_targets_nearest_enemy")

	# Run the battle out: real ticks only, casualties land via ant_died.
	var ticks := 0
	while ticks < 600:
		sim._physics_process(0.05)
		ticks += 1
		if _deaths_for_colony(sim, death_log, col_a.colony_id).size() >= 1 \
				and _deaths_for_colony(sim, death_log, col_b.colony_id).size() >= 1:
			break

	var a_dead := _deaths_for_colony(sim, death_log, col_a.colony_id)
	var b_dead := _deaths_for_colony(sim, death_log, col_b.colony_id)
	assert_true(a_dead.size() >= 1, "test_fight_casualties_colony_a", "a_dead=" + str(a_dead) + " ticks=" + str(ticks))
	assert_true(b_dead.size() >= 1, "test_fight_casualties_colony_b", "b_dead=" + str(b_dead) + " ticks=" + str(ticks))

	# Honest counting: every reported death is truly dead and marked forever.
	var max_dead_id := 0
	for ant_id in death_log:
		var corpse = sim.get_ant(ant_id)
		assert_true(corpse != null and not corpse.is_alive, "test_fight_death_is_real_" + str(ant_id))
		assert_true(sim.dead_ant_ids.has(ant_id), "test_fight_death_registered_" + str(ant_id))
		max_dead_id = maxi(max_dead_id, ant_id)
	var fresh = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER, Vector3(30, 0, 0), col_a.colony_id)
	assert_true(fresh.id > max_dead_id, "test_fight_ids_never_reused",
		"fresh id " + str(fresh.id) + " vs dead " + str(max_dead_id))
	assert_false(sim.order_move(max_dead_id, Vector3.ZERO), "test_fight_dead_rejects_orders")

# --- 3. Retreat: a wounded ant flees to its nest -------------------------

func test_wounded_ant_retreats_to_nest() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-8, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(8, 0, 0), 0.0)
	var worker = _spawn_worker(sim, col_a, Vector3.ZERO)
	worker.health = worker.max_health * 0.2  # well under the 25% retreat floor
	# Threat: a worker parked inside ENGAGE_RANGE (workers alarm and hold —
	# no grip, no chase — so the retreat itself is what's under test).
	var threat = _spawn_worker(sim, col_b, Vector3(1.0, 0, 0))

	var start_dist: float = worker.position.distance_to(col_a.nest_position)
	for i in range(40):
		sim._physics_process(0.05)

	var end_dist: float = worker.position.distance_to(col_a.nest_position)
	assert_true(worker.last_threat_decision == Combat.ThreatDecision.RETREAT, "test_retreat_decision_cited",
		"decision: " + Combat.decision_name(worker.last_threat_decision))
	assert_true(end_dist < start_dist - 1.0, "test_retreat_moves_toward_nest",
		"dist %.2f -> %.2f" % [start_dist, end_dist])
	assert_true(worker.task != AntState.Task.ATTACK, "test_retreat_not_fighting")
	assert_true(worker.is_alive, "test_retreat_survived_the_flight")

# --- 4. ARMY species is panic-immune: wounded army ants never retreat ----

func test_army_species_never_retreats() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-8, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(8, 0, 0), 0.0)
	var army_ant = _spawn_soldier(sim, col_a, Vector3.ZERO, AntState.Species.ARMY)
	army_ant.health = army_ant.max_health * 0.2  # would retreat if not panic-immune
	var victim = _spawn_worker(sim, col_b, Vector3(1.0, 0, 0))  # within 1.2 m

	var start_dist: float = army_ant.position.distance_to(col_a.nest_position)
	for i in range(20):
		sim._physics_process(0.05)

	assert_true(army_ant.last_threat_decision == Combat.ThreatDecision.ENGAGE, "test_army_engages_wounded",
		"decision: " + Combat.decision_name(army_ant.last_threat_decision))
	assert_false(army_ant.last_threat_candidates.has(Combat.ThreatDecision.RETREAT), "test_army_no_retreat_candidate")
	assert_true(army_ant.task == AntState.Task.ATTACK, "test_army_task_attack", "task: " + str(army_ant.task))
	var end_dist: float = army_ant.position.distance_to(col_a.nest_position)
	assert_true(end_dist >= start_dist - 0.2, "test_army_does_not_flee_home",
		"dist %.2f -> %.2f" % [start_dist, end_dist])

# --- 5. Alarm: an engagement alarms allies within 12 m; they answer -------

func test_alarm_propagates_allies_answer() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var defender = _spawn_soldier(sim, col_a, Vector3.ZERO)
	var ally_worker = _spawn_worker(sim, col_a, Vector3(0, 0, 8))    # 8 m: inside ALARM_RADIUS
	var ally_soldier = _spawn_soldier(sim, col_a, Vector3(0, 0, -8)) # 8 m: inside ALARM_RADIUS
	var far_worker = _spawn_worker(sim, col_a, Vector3(0, 0, 20))    # 20 m: outside
	var raider = _spawn_soldier(sim, col_b, Vector3(0.9, 0, 0))      # within ENGAGE_RANGE

	var engaged := false
	for i in range(10):
		sim._physics_process(0.05)
		if defender.task == AntState.Task.ATTACK:
			engaged = true
			break
	assert_true(engaged, "test_alarm_engagement_happened")

	assert_true(ally_worker.alarmed, "test_alarm_worker_alarmed")
	assert_true(ally_soldier.alarmed, "test_alarm_soldier_alarmed")
	assert_false(far_worker.alarmed, "test_alarm_beyond_radius_silent")
	# Answering the alarm = defend, engage, or march to the alarm point.
	assert_true(_answering_alarm(ally_worker, raider.position), "test_alarm_worker_answers",
		"task: " + str(ally_worker.task))
	assert_true(_answering_alarm(ally_soldier, raider.position), "test_alarm_soldier_answers",
		"task: " + str(ally_soldier.task))
	# Allies face the alarm point (the raider), not their own navels.
	assert_true(ally_worker.alarm_position.distance_to(raider.position) < 2.0,
		"test_alarm_points_at_threat")

## An ally "answers" an alarm: it defends, engages, or is marching to the
## alarm point (the DEFEND hold flips to MOVE while the point is > 5 m away).
func _answering_alarm(ant: AntState, alarm_point: Vector3) -> bool:
	if ant.task == AntState.Task.DEFEND or ant.task == AntState.Task.ATTACK:
		return true
	if ant.task == AntState.Task.MOVE and ant.target is Vector3:
		return ant.target.distance_to(alarm_point) < 2.0
	return false

# --- 6. Grip: a locked pair loses speed; death releases the lock ----------

func test_grip_pair_loses_speed_and_releases_on_death() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var gripper := _spawn_soldier(sim, col_a, Vector3.ZERO)
	var victim = _spawn_worker(sim, col_b, Vector3(0.4, 0, 0))   # within ENGAGE_RANGE
	# Control worker: same caste/species, same order, out of any engagement.
	var control = _spawn_worker(sim, col_b, Vector3(0.4, 0, 3.0))
	var grip_log: Array = []
	var break_log: Array = []
	sim.ant_gripped.connect(func(a: int, b: int) -> void: grip_log.append([a, b]))
	sim.ant_grip_broken.connect(func(a: int, b: int) -> void: break_log.append([a, b]))

	var gripped := false
	for i in range(10):
		sim._physics_process(0.05)
		if gripper.grip_partner_id == victim.id and victim.grip_partner_id == gripper.id:
			gripped = true
			break
	assert_true(gripped, "test_grip_pair_formed", "grip_log=" + str(grip_log))
	assert_true(grip_log.size() >= 1, "test_grip_signal_fired")

	# Both flee toward the same point; only the victim is gripped.
	var victim_start: Vector3 = victim.position
	var control_start: Vector3 = control.position
	var grip_cap_ok := true
	for i in range(30):
		sim.order_move(victim.id, Vector3(8, 0, 0))   # re-assert intent over the gate
		sim.order_move(control.id, Vector3(8, 0, 0))
		sim._physics_process(0.05)
		if gripper.grip_partner_id == victim.id:
			var victim_cap: float = victim.max_speed * Combat.GRIP_SPEED_FACTOR
			var gripper_cap: float = gripper.max_speed * Combat.GRIP_SPEED_FACTOR
			if victim.velocity.length() > victim_cap + 0.05:
				grip_cap_ok = false
			if gripper.velocity.length() > gripper_cap + 0.05:
				grip_cap_ok = false
	assert_true(grip_cap_ok, "test_grip_velocity_capped_while_locked")
	var victim_travel: float = victim.position.distance_to(victim_start)
	var control_travel: float = control.position.distance_to(control_start)
	assert_true(victim_travel < control_travel, "test_gripped_ant_covers_less_ground",
		"victim %.2f m vs control %.2f m" % [victim_travel, control_travel])

	# Death releases the lock on BOTH sides — through the one death path.
	var death_log := _death_recorder(sim)
	sim.kill_ant(victim.id)
	assert_true(death_log.has(victim.id), "test_grip_death_signalled")
	assert_equal(gripper.grip_partner_id, -1, "test_grip_released_on_death")
	assert_true(break_log.size() >= 1, "test_grip_break_signal_fired")

# --- 7. Carrion: a combat death spawns forageable food by caste -----------

func test_carrion_drop_is_forageable_food() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3(-12, 0, 0), 0.0)
	var death_log := _death_recorder(sim)

	var worker = _spawn_worker(sim, colony, Vector3(4, 0, 0))
	var soldier = _spawn_soldier(sim, colony, Vector3(-4, 0, 0))
	var worker_pos: Vector3 = worker.position
	var soldier_pos: Vector3 = soldier.position

	assert_true(sim.kill_ant(worker.id), "test_carrion_worker_killed")
	assert_true(sim.kill_ant(soldier.id), "test_carrion_soldier_killed")
	assert_true(death_log.size() == 2, "test_carrion_deaths_signalled")

	var worker_carrion: FoodSource = null
	var soldier_carrion: FoodSource = null
	for source in sim.food_sources.values():
		if source.kind == "carrion" and source.position.distance_to(worker_pos) < 0.1:
			worker_carrion = source
		if source.kind == "carrion" and source.position.distance_to(soldier_pos) < 0.1:
			soldier_carrion = source
	assert_true(worker_carrion != null, "test_carrion_worker_spawned")
	assert_true(soldier_carrion != null, "test_carrion_soldier_spawned")
	if worker_carrion != null:
		assert_approx_equal(worker_carrion.amount, Combat.CARRION_WORKER, 0.001, "test_carrion_worker_amount_6")
		assert_true(worker_carrion.is_usable(), "test_carrion_worker_usable")
	if soldier_carrion != null:
		assert_approx_equal(soldier_carrion.amount, Combat.CARRION_SOLDIER, 0.001, "test_carrion_soldier_amount_10")

	# The economy eats corpses: a forager hauls carrion into the granary.
	var scavenger = _spawn_worker(sim, colony, worker_pos)
	sim.order_forage(scavenger.id)
	var ticks := 0
	while colony.granary.total_deposited <= 0.0 and ticks < 400:
		sim._physics_process(0.05)
		ticks += 1
	assert_true(colony.granary.total_deposited > 0.0, "test_carrion_forageable_into_granary",
		"no deposit after " + str(ticks) + " ticks")

# --- 8. Queen guard: enemy queen is a valid target; her danger is morale --

func test_queen_guard_morale_events() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-6, 0, 0), 100.0)
	var col_b = sim.add_colony(Vector3(6, 0, 0), 0.0)
	var morale_events: Array = []
	sim.colony_morale_event.connect(func(cid: int, kind: String, _detail: Dictionary) -> void:
		morale_events.append([cid, kind]))

	var queen_body: AntState = col_a.queen_ant
	assert_true(queen_body != null and queen_body.caste == AntState.Caste.QUEEN, "test_queen_body_exists")
	queen_body.health = queen_body.max_health * 0.24  # below the danger line
	var raider = _spawn_soldier(sim, col_b, Vector3(-5.5, 0, 0))  # 0.5 m from the queen

	# A hit lands -> queen endangered fires; her own gate cites RETREAT by t4.
	for i in range(20):
		sim._physics_process(0.05)
	var kinds: Array = []
	for ev in morale_events:
		kinds.append(ev[1])
	assert_true(kinds.has("queen_endangered"), "test_queen_endangered_event", "events: " + str(kinds))
	assert_true(queen_body.last_threat_decision == Combat.ThreatDecision.RETREAT,
		"test_wounded_queen_retreats", "decision: " + Combat.decision_name(queen_body.last_threat_decision))

	# The raider kills her: queen_slain + the colony's egg layer falls silent.
	var kill_ticks := 0
	while kill_ticks < 400:
		sim._physics_process(0.05)
		kill_ticks += 1
		if not queen_body.is_alive:
			break
	assert_false(queen_body.is_alive, "test_queen_slain_in_combat", "ticks=" + str(kill_ticks))
	assert_true(sim.dead_ant_ids.has(queen_body.id), "test_queen_id_dead_forever")
	for ev in morale_events:
		kinds.append(ev[1])
	assert_true(kinds.has("queen_slain"), "test_queen_slain_event", "events: " + str(kinds))
	assert_false(col_a.queen.alive, "test_queen_layer_dead")
	# She WOULD lay at this interval with food in store — if she were alive.
	col_a.queen.lay_interval = 0.25
	var eggs_before: int = col_a.total_eggs_laid
	for i in range(30):
		sim._physics_process(0.05)
	assert_equal(col_a.total_eggs_laid, eggs_before, "test_dead_queen_lays_no_eggs")
	# A queen's corpse is the richest carrion on the field.
	var queen_carrion_found := false
	for source in sim.food_sources.values():
		if source.kind == "carrion" and source.position.distance_to(queen_body.position) < 0.1:
			assert_approx_equal(source.amount, Combat.CARRION_QUEEN, 0.001, "test_carrion_queen_amount_40")
			queen_carrion_found = true
	assert_true(queen_carrion_found, "test_carrion_queen_spawned")

# Required for SceneTree script
func _ready() -> void:
	pass
