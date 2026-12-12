extends SceneTree

## WAR-BALANCE lane — DIAGNOSTIC pass 2 (rebalanced arena). Same instrumented
## boot as MatchRunner.run() and samples tick-granular evidence of the new
## match shape: raid launch ticks vs the forage window, first contact, first
## death, guard sizes, queen deaths, verdicts, food deposits.
## Run with:
##   godot --headless --path . --script res://tests/test_match_balance.gd

const RunnerScript := preload("res://scripts/simulation/match_runner.gd")

const DIAG_SEEDS: Array[int] = [7, 11, 42, 99, 2026]
const DIAG_TICKS_MAX: int = 7200

func _initialize() -> void:
	for s in DIAG_SEEDS:
		_diag_match(s)
	_forensic_wall_fight(7)
	quit(0)

## Forensic: sample the wall standoff tick by tick (one seed).
func _forensic_wall_fight(p_seed: int) -> void:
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
	if p_seed % 2 == 1:
		runner._spawn_founders(sim, col_b)
		runner._spawn_founders(sim, col_a)
	else:
		runner._spawn_founders(sim, col_a)
		runner._spawn_founders(sim, col_b)
	var tick := 0
	var dt := 1.0 / RunnerScript.TICK_RATE
	while tick < 4000:
		sim._physics_process(dt)
		tick += 1
		if tick % 50 != 0:
			continue
		var line := "t=%d | A: food=%.0f s=%d w=%d b=%d | B: food=%.0f s=%d w=%d b=%d" % [
			tick, float(col_a.granary.food),
			_caste_count(sim, col_a, AntState.Caste.SOLDIER), _caste_count(sim, col_a, AntState.Caste.WORKER),
			col_a.brood_count(),
			float(col_b.granary.food),
			_caste_count(sim, col_b, AntState.Caste.SOLDIER), _caste_count(sim, col_b, AntState.Caste.WORKER),
			col_b.brood_count()]
		for ant in sim.ants.values():
			if not ant.is_alive or ant.caste != AntState.Caste.SOLDIER:
				continue
			var tag: String = "A" if ant.colony_id == int(col_a.colony_id) else "B"
			var d_home: float = ant.position.distance_to(col_a.nest_position if tag == "A" else col_b.nest_position)
			line += " | %s%d %s@%.0fm%s" % [tag, ant.id, _task_name(ant.task), d_home,
				"(al)" if ant.alarmed else ""]
		print(line)

func _caste_count(sim, col, caste: int) -> int:
	var n := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == int(col.colony_id) and ant.caste == caste:
			n += 1
	return n

func _task_name(task: int) -> String:
	return ["idle", "move", "forage", "build", "attack", "defend", "nurse", "dig"][clampi(task, 0, 7)]

func _diag_match(p_seed: int) -> void:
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
	var deaths: Array = []  # {tick, colony_id, caste}
	sim.ant_died.connect(func(ant_id: int) -> void:
		var ant: AntState = sim.get_ant(ant_id)
		if ant != null:
			deaths.append({"tick": sim.tick_count, "col": int(ant.colony_id), "caste": int(ant.caste)}))
	var ai_a: ColonyAI = sim.ai_drivers[0]
	var ai_b: ColonyAI = sim.ai_drivers[1]
	var events: Array[String] = []
	var first_contact: int = -1
	var first_death: int = -1
	var queen_dead: Dictionary = {}  # colony -> tick
	var last_stand_seen := {int(col_a.colony_id): false, int(col_b.colony_id): false}
	var raid_launch_ticks := {int(col_a.colony_id): [], int(col_b.colony_id): []}
	var guard_at_launch := {int(col_a.colony_id): [], int(col_b.colony_id): []}
	var prev_raid := {int(col_a.colony_id): false, int(col_b.colony_id): false}
	var squad_size_at_last_check := {int(col_a.colony_id): 0, int(col_b.colony_id): 0}
	var deposits_900 := {int(col_a.colony_id): 0.0, int(col_b.colony_id): 0.0}
	var last_stand_orders := {int(col_a.colony_id): 0, int(col_b.colony_id): 0}
	var tick := 0
	var dt := 1.0 / RunnerScript.TICK_RATE
	var verdict_tick: int = -1
	var verdict_col: int = -1
	while tick < DIAG_TICKS_MAX:
		sim._physics_process(dt)
		tick += 1
		if tick == 900:
			for col in [col_a, col_b]:
				deposits_900[int(col.colony_id)] = float(col.granary.total_deposited)
		if first_contact < 0:
			for ant in sim.ants.values():
				if ant.is_alive and ant.task == AntState.Task.ATTACK and ant.target is int:
					var t: AntState = sim.get_ant(int(ant.target))
					if t != null and t.is_alive and t.colony_id != ant.colony_id:
						first_contact = tick
						events.append("t=%d FIRST CONTACT %d vs %d" % [tick, int(ant.colony_id), int(t.colony_id)])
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
				raid_launch_ticks[cid].append(tick)
				guard_at_launch[cid].append("%d+%d" % [squad, guard])
				events.append("t=%d RAID LAUNCH col=%d squad=%d guard=%d target=%d (squad list grew: siege commits show as later growth)" % [tick, cid, squad, guard, ai.raid_target_colony_id])
			elif ai.raid_active and prev_raid[cid] and ai.raid_squad_ids.size() > squad_size_at_last_check.get(cid, 0):
				events.append("t=%d SIEGE COMMIT col=%d squad now %d" % [tick, cid, ai.raid_squad_ids.size()])
			squad_size_at_last_check[cid] = ai.raid_squad_ids.size()
			prev_raid[cid] = ai.raid_active
			for entry in ai.action_log:
				pass
			var dec: int = ai.last_bucket_decision.get(ColonyAI.Bucket.DEFENSE, -1)
			if dec == ColonyAI.DefenseDecision.DEFEND_ALARM:
				for entry in ai.action_log:
					if int(entry["tick"]) == tick and entry["api"] == "order_defend" \
							and entry["detail"].get("reason", "") == "last_stand":
						last_stand_seen[cid] = true
						last_stand_orders[cid] = int(last_stand_orders[cid]) + 1
		for col in [col_a, col_b]:
			var cid := int(col.colony_id)
			if not queen_dead.has(cid) and col.queen_ant != null and not col.queen_ant.is_alive:
				queen_dead[cid] = tick
				events.append("t=%d QUEEN DEAD col=%d" % [tick, cid])
		if first_death < 0 and deaths.size() > 0:
			first_death = int(deaths[0]["tick"])
		var annih: int = ColonyAI.check_annihilation(sim)
		if annih >= 0:
			verdict_tick = tick
			verdict_col = annih
			break
		if ColonyAI.is_colony_annihilated(sim, col_a) and ColonyAI.is_colony_annihilated(sim, col_b):
			verdict_tick = tick
			verdict_col = -2
			break
	var d_a := 0
	var d_b := 0
	var s_a := 0
	var s_b := 0
	var w_a := 0
	var w_b := 0
	for d in deaths:
		if d["col"] == int(col_a.colony_id):
			d_a += 1
			if int(d["caste"]) == int(AntState.Caste.SOLDIER): s_a += 1
			if int(d["caste"]) == int(AntState.Caste.WORKER): w_a += 1
		else:
			d_b += 1
			if int(d["caste"]) == int(AntState.Caste.SOLDIER): s_b += 1
			if int(d["caste"]) == int(AntState.Caste.WORKER): w_b += 1
	print("\n--- seed %d: verdict_tick=%d winner_col=%d contact=%d first_death=%d ---"
		% [p_seed, verdict_tick, verdict_col, first_contact, first_death])
	print("  deposits@900 A=%.1f B=%.1f | final food A=%.1f B=%.1f | pop A=%d B=%d"
		% [deposits_900[int(col_a.colony_id)], deposits_900[int(col_b.colony_id)],
		   float(col_a.granary.food), float(col_b.granary.food),
		   runner._living_for(sim, int(col_a.colony_id)), runner._living_for(sim, int(col_b.colony_id))])
	print("  deaths A=%d (s=%d w=%d) B=%d (s=%d w=%d) | raids A=%s B=%s | last_stand A=%s(%d) B=%s(%d)"
		% [d_a, s_a, w_a, d_b, s_b, w_b,
		   str(guard_at_launch[int(col_a.colony_id)]), str(guard_at_launch[int(col_b.colony_id)]),
		   str(last_stand_seen[int(col_a.colony_id)]), last_stand_orders[int(col_a.colony_id)],
		   str(last_stand_seen[int(col_b.colony_id)]), last_stand_orders[int(col_b.colony_id)]])
	for e in events:
		print("  " + e)
	var audit_a: Array[String] = ai_a.audit_no_cheat()
	var audit_b: Array[String] = ai_b.audit_no_cheat()
	if not audit_a.is_empty() or not audit_b.is_empty():
		print("  AUDIT: A=" + "; ".join(audit_a) + " B=" + "; ".join(audit_b))
	sim.free()
