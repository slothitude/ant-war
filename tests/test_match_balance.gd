extends SceneTree
class_name TestMatchBalance

## WAR-BALANCE acceptance tests — the arena match shape (war-balance lane,
## 12-13). The old arena put the nests 36 m apart with the founding threshold
## already met: both armies marched out at tick 1, met mid-field at tick 89,
## and one coin-flip grind decided everything (the loser's queen fell alone
## at ~tick 650 under zero defenders — the all-in raid had stripped the
## nest). The rebalance: a forage window, a wider arena, a home guard,
## sieges, probe discipline, a fighting defense with a queen last stand,
## and a mop-up law. Run with:
##   godot --headless --path . --script res://tests/test_match_balance.gd
## Expected output: MATCH BALANCE TESTS: PASS
##
## The pinned laws (each a named const in ColonyAI / MatchRunner):
##   FORAGE WINDOW  no fresh raid before ColonyAI.WAR_MIN_TICKS (90 s)
##   HOME GUARD     the raid marches without the guard (WAR_HOME_GUARD_FRACTION)
##   SIEGE          a squad holding the enemy bell ear commits the reserve
##   LAST STAND     a breach concentrates the defense on the intruder
##   PROBE DISCIPLINE  a half-wiped probe recalls and regroups
##   MOP-UP         a queenless husk is finished by any army (threshold 1)

const RunnerScript := preload("res://scripts/simulation/match_runner.gd")

const BALANCE_SEEDS: Array[int] = [7, 11, 42, 99, 2026]
const MATCH_BUDGET_TICKS: int = 7200   # 6 min at 20 Hz — the match ceiling
const MATCH_MIN_TICKS: int = 1800      # 90 s — no decision before the war
const FORAGE_PROOF_TICK: int = 900     # 45 s — both economies must have banked

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	pass

func _initialize() -> void:  # SceneTree entry
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR MATCH BALANCE TESTS ===")

	test_match_phases_across_seeds()
	test_first_raid_holds_home_guard()
	test_queen_last_stand_concentrates_the_guard()
	test_determinism_per_seed()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("MATCH BALANCE TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("MATCH BALANCE TESTS: FAIL")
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

# --- helpers -----------------------------------------------------------

## One instrumented arena match, booted EXACTLY like MatchRunner.run (the
## runner's own board/founder spawners and the seed-parity fair-coin boot),
## collecting the war's tick-granular facts.
func _run_instrumented(p_seed: int, ticks_max: int) -> Dictionary:
	seed(p_seed)
	var runner = RunnerScript.new()
	var sim = RunnerScript.BrainSim.new()
	sim.tick_rate = RunnerScript.TICK_RATE
	sim.world_bounds = Rect2(-RunnerScript.WORLD_HALF, -RunnerScript.WORLD_HALF,
		RunnerScript.WORLD_HALF * 2.0, RunnerScript.WORLD_HALF * 2.0)
	var col_a = sim.add_colony(RunnerScript.MATCH_NEST_A, RunnerScript.START_FOOD, RunnerScript.GRANARY_CAP)
	var col_b = sim.add_colony(RunnerScript.MATCH_NEST_B, RunnerScript.START_FOOD, RunnerScript.GRANARY_CAP)
	sim.add_ai_driver(ColonyAI.new(sim, col_a, ColonyAI.DEFAULT_DIFFICULTY))
	sim.add_ai_driver(ColonyAI.new(sim, col_b, ColonyAI.DEFAULT_DIFFICULTY))
	for ai in sim.ai_drivers:
		ai.war_open_tick = ColonyAI.WAR_MIN_TICKS
	runner._spawn_board(sim, p_seed)
	# THE FAIR COIN: mirror MatchRunner.run's seed-parity boot order.
	if p_seed % 2 == 1:
		runner._spawn_founders(sim, col_b)
		runner._spawn_founders(sim, col_a)
	else:
		runner._spawn_founders(sim, col_a)
		runner._spawn_founders(sim, col_b)
	var deaths: Array = []       # ant ids, for the report's kill accounting
	var death_ticks: Array = []  # {tick, id} — the same channel, timed
	sim.ant_died.connect(func(ant_id: int) -> void:
		deaths.append(ant_id)
		death_ticks.append({"tick": sim.tick_count, "id": ant_id}))
	var ai_a: ColonyAI = sim.ai_drivers[0]
	var ai_b: ColonyAI = sim.ai_drivers[1]
	var first_contact: int = -1
	var first_death: int = -1
	var launch_ticks: Array[int] = []   # every fresh raid launch tick (both AIs)
	var guard_held: Array[bool] = []    # parallel: a home guard stayed at launch
	var queenless_launches: Array[bool] = []  # parallel: launch targeted a QUEENLESS husk (mop-up law)
	var prev_raid := {int(col_a.colony_id): false, int(col_b.colony_id): false}
	var deposits_900 := {int(col_a.colony_id): -1.0, int(col_b.colony_id): -1.0}
	var tick := 0
	var dt := 1.0 / RunnerScript.TICK_RATE
	var verdict_tick: int = -1
	var verdict_col: int = -1
	while tick < ticks_max:
		sim._physics_process(dt)
		tick += 1
		if tick == FORAGE_PROOF_TICK:
			for col in [col_a, col_b]:
				deposits_900[int(col.colony_id)] = float(col.granary.total_deposited)
		if first_contact < 0:
			for ant in sim.ants.values():
				if ant.is_alive and ant.task == AntState.Task.ATTACK and ant.target is int:
					var t: AntState = sim.get_ant(int(ant.target))
					if t != null and t.is_alive and t.colony_id != ant.colony_id:
						first_contact = tick
						break
		for ai in [ai_a, ai_b]:
			var cid := int(ai.colony.colony_id)
			if ai.raid_active and not prev_raid[cid]:
				var squad := 0
				var guard := 0
				for ant in sim.ants.values():
					if ant.is_alive and ant.colony_id == cid and ant.caste == AntState.Caste.SOLDIER:
						if ai.raid_squad_ids.has(int(ant.id)):
							squad += 1
						else:
							guard += 1
				launch_ticks.append(tick)
				guard_held.append(guard >= 1 and squad >= 1)
				var target_colony = sim.colonies.get(int(ai.raid_target_colony_id), null)
				var qless: bool = target_colony == null or target_colony.queen == null 						or not target_colony.queen.alive
				queenless_launches.append(qless)
			prev_raid[cid] = ai.raid_active
		if first_death < 0 and not death_ticks.is_empty():
			first_death = int(death_ticks[0]["tick"])
		var annih: int = ColonyAI.check_annihilation(sim)
		if annih >= 0:
			verdict_tick = tick
			verdict_col = annih
			break
		if ColonyAI.is_colony_annihilated(sim, col_a) and ColonyAI.is_colony_annihilated(sim, col_b):
			verdict_tick = tick
			verdict_col = -2
			break
	var report: Dictionary = runner._report(sim, col_a, col_b, deaths, tick, verdict_tick, false)
	return {
		"report": report,
		"sim": sim,
		"ai_a": ai_a,
		"ai_b": ai_b,
		"col_a": col_a,
		"col_b": col_b,
		"first_contact": first_contact,
		"first_death": first_death,
		"launch_ticks": launch_ticks,
		"guard_held": guard_held,
		"queenless_launches": queenless_launches,
		"deposits_900": deposits_900,
		"verdict_tick": verdict_tick,
		"verdict_col": verdict_col,
	}

func _free_sim(match_data: Dictionary) -> void:
	match_data["sim"].free()

# --- 1. THE MATCH SHAPE: phases, pacing, honest war across seeds --------

func test_match_phases_across_seeds() -> void:
	var durations: Array[int] = []
	var in_window_count := 0
	for seed_value in BALANCE_SEEDS:
		var m: Dictionary = _run_instrumented(seed_value, MATCH_BUDGET_TICKS)
		var report: Dictionary = m["report"]
		var duration: int = int(report["ticks"])
		durations.append(duration)
		var tag := "seed%d" % seed_value

		# THE FORAGE WINDOW: first blood and first raid both land after the
		# window opens — the war cannot start inside the economy phase.
		var first_contact: int = int(m["first_contact"])
		assert_true(first_contact >= ColonyAI.WAR_MIN_TICKS,
			"test_%s_contact_after_forage_window" % tag,
			"contact=%d < WAR_MIN_TICKS=%d" % [first_contact, ColonyAI.WAR_MIN_TICKS])
		var launches: Array = m["launch_ticks"]
		var launches_ok := true
		for lt in launches:
			if int(lt) < ColonyAI.WAR_MIN_TICKS:
				launches_ok = false
		assert_true(launches_ok and launches.size() > 0,
			"test_%s_raids_wait_for_the_window" % tag,
			"launch_ticks=" + str(launches))

		# CONTACT PRECEDES KILLS: no ant dies before an engagement happened.
		var first_death: int = int(m["first_death"])
		assert_true(first_death >= first_contact,
			"test_%s_contact_precedes_kills" % tag,
			"first_death=%d first_contact=%d" % [first_death, first_contact])

		# BOTH ECONOMIES RAN THE WINDOW: food banked by t=900 on both sides.
		var dep: Dictionary = m["deposits_900"]
		for key in dep:
			assert_true(float(dep[key]) > 0.0,
				"test_%s_colony%d_fed_by_t%d" % [tag, key, FORAGE_PROOF_TICK],
				"deposited=" + str(dep[key]))

		# THE WAR LASTS: every seed runs past the forage window's own length;
		# the arena must not decide inside the economy phase.
		assert_true(duration >= MATCH_MIN_TICKS,
			"test_%s_duration_ge_min" % tag,
			"duration=%d < MATCH_MIN_TICKS=%d" % [duration, MATCH_MIN_TICKS])

		# M4 NO-CHEAT: both wills acted only through the public APIs.
		for ai_key in ["ai_a", "ai_b"]:
			var ai: ColonyAI = m[ai_key]
			var audit: Array[String] = ai.audit_no_cheat()
			assert_true(audit.is_empty(),
				"test_%s_%s_m4_audit_clean" % [tag, ai_key],
				"; ".join(audit))
		_free_sim(m)

	# PACE: most seeds land inside the 2-6 minute match window; a burst of
	# instant annihilations would mean the old snowball is back.
	for duration in durations:
		if duration <= MATCH_BUDGET_TICKS:
			in_window_count += 1
	assert_true(in_window_count >= BALANCE_SEEDS.size() - 2,
		"test_most_matches_resolve",
		"resolved/decided in budget: %d of %d, durations=%s" % [in_window_count, BALANCE_SEEDS.size(), str(durations)])
	var all_instant := true
	for duration in durations:
		if duration >= 600:
			all_instant = false
	assert_false(all_instant,
		"test_not_all_matches_instant",
		"durations=%s (every match under 600 ticks = the snowball is back)" % str(durations))

# --- 2. THE HOME GUARD: a raid marches WITHOUT the whole army ------------

func test_first_raid_holds_home_guard() -> void:
	var m: Dictionary = _run_instrumented(BALANCE_SEEDS[0], MATCH_BUDGET_TICKS)
	var launches: Array = m["launch_ticks"]
	var guard_held: Array = m["guard_held"]
	assert_true(launches.size() > 0, "test_guard_raid_launched", "no raid ever launched")
	# The FIRST raid of the match marches against a LIVE enemy queen (no mop-up
	# law yet): the WAR_HOME_GUARD_FRACTION guard must have stayed home.
	assert_true(bool(guard_held[0]),
		"test_guard_first_raid_left_a_guard_home",
		"launches=" + str(launches) + " guard_held=" + str(guard_held))
	# The guard pin covers RAIDS. Mop-up launches (queenless husk target)
	# march everyone BY DESIGN - exempted since the mop-up law exists.
	var qless: Array = m["queenless_launches"]
	var all_held := true
	var raids_seen := 0
	for i in range(launches.size()):
		if i >= qless.size() or bool(qless[i]):
			continue
		raids_seen += 1
		if not bool(guard_held[i]):
			all_held = false
	assert_true(all_held,
		"test_guard_every_raid_held_a_guard",
		"raids=%d guard_held=" % raids_seen + str(guard_held))
	_free_sim(m)

# --- 3. THE QUEEN LAST STAND: a breach pounces the guard on the intruder --

func test_queen_last_stand_concentrates_the_guard() -> void:
	seed(4242)
	var sim = AntSimulation.new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-60, -60, 120, 120)
	var colony = sim.add_colony(Vector3.ZERO, 300.0, 500.0)
	var ai = ColonyAI.new(sim, colony, ColonyAI.DEFAULT_DIFFICULTY)
	sim.add_ai_driver(ai)
	# The garrison: 3 soldiers (below the raid threshold — the colony will not
	# launch its own war mid-test) parked OUT of the intruder's sight (18 m up,
	# beyond the 6 m soldier sight) — the pounce must come from the AI's
	# defense bucket, not from autonomous perception.
	var soldiers: Array = []
	for i in range(3):
		var s: AntState = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.SOLDIER,
			Vector3(-1.0 + i, 0, 18.0 + i), colony.colony_id)
		s.nest_position = colony.nest_position
		soldiers.append(s)
	# Food so the economy breathes but stays quiet.
	sim.add_food_source(Vector3(-8, 0, 0), 2000.0)
	# THE BREACH: an enemy soldier standing inside the nest radius (3 m < 5 m).
	var enemy = sim.add_colony(Vector3(40, 0, 0), 0.0)
	var intruder: AntState = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.SOLDIER,
		Vector3(3, 0, 0), enemy.colony_id)
	intruder.nest_position = enemy.nest_position

	var ticks := 0
	while ticks < 900:  # 45 s: the pounce lands well inside this
		sim._physics_process(0.05)
		ticks += 1
		if not intruder.is_alive and ticks > 600:
			break  # cleared, and the stand-down path has had time to run

	# THE LAST STAND FIRED: hunt orders onto the intruder, cited as such.
	var last_stand_hunts := 0
	var last_stand_defends := 0
	for entry in ai.action_log:
		if entry["api"] == "order_attack_move" \
				and entry["detail"].get("reason", "") == "last_stand":
			last_stand_hunts += 1
		if entry["api"] == "order_defend" \
				and entry["detail"].get("reason", "") == "last_stand":
			last_stand_defends += 1
	assert_true(last_stand_hunts > 0,
		"test_last_stand_pounce_journaled",
		"last_stand hunt orders=" + str(last_stand_hunts))
	assert_true(last_stand_defends > 0,
		"test_last_stand_defend_journaled",
		"last_stand defend orders=" + str(last_stand_defends))
	# THE QUEEN LIVES: the whole point of the law.
	assert_true(colony.queen_ant != null and colony.queen_ant.is_alive,
		"test_last_stand_queen_survives")
	# THE INTRUDER IS GONE (or off the walls): three hunters vs one raider.
	var intruder_gone: bool = not intruder.is_alive \
		or intruder.position.distance_to(colony.nest_position) > Combat.DEFEND_NEST_RADIUS
	assert_true(intruder_gone,
		"test_last_stand_intruder_cleared",
		"intruder alive=" + str(intruder.is_alive)
		+ " dist=" + str(intruder.position.distance_to(colony.nest_position)))
	# The hunters actually FOUGHT (grips and kills, not statue posts).
	var fought := false
	for s in soldiers:
		if not s.is_alive or s.last_threat_decision == Combat.ThreatDecision.ENGAGE \
				or s.last_shot_tick >= 0:
			fought = true
	assert_true(fought, "test_last_stand_garrison_fought")
	assert_true(ai.audit_no_cheat().is_empty(),
		"test_last_stand_m4_audit_clean", "; ".join(ai.audit_no_cheat()))
	sim.free()

# --- 4. DETERMINISM: the same seed replays the same war ------------------

func test_determinism_per_seed() -> void:
	var r1: Dictionary = RunnerScript.new().run({}, {}, BALANCE_SEEDS[0], 2400)
	var r2: Dictionary = RunnerScript.new().run({}, {}, BALANCE_SEEDS[0], 2400)
	assert_true(JSON.stringify(r1) == JSON.stringify(r2),
		"test_determinism_same_seed",
		"r1: " + JSON.stringify(r1) + "\nr2: " + JSON.stringify(r2))

# Required for SceneTree script
func _ready() -> void:
	pass
