extends RefCounted
class_name MatchRunner

## MatchRunner — the arena match protocol v0 (spec sec 3) + the ELO ladder
## (spec sec 4 v0). Headless, deterministic, no Godot rendering dependencies.
##
## THE MATCH: ONE AntSimulation hosts BOTH colonies — the sim is multi-colony
## by design (the M3 combat tests and the live game both run player + AI
## colonies in a single instance; ColonyAI.check_annihilation needs >= 2).
## Colony A = first add_colony, colony B = second. Each side gets the stock
## colony will (ColonyAI, normal difficulty) through the public order APIs
## (M4 no-cheat law); a brain set {role -> AntBrain} attached per colony
## REPLACES the threat gate's scoring for that colony's ants (the scoring
## seam, spec sec 2). Stock-vs-stock ({}, {}) is the identity battle: both
## sides run the untouched sim law.
##
## DETERMINISM: seed(p_seed) seeds the global RNG — the sim's only dice is
## the calm-defend patrol randf() in _task_defend. Founder placement and the
## food board use a match-seeded RandomNumberGenerator. Same seed + same
## brains = the same battle, tick for tick.
##
## THE SEAM (spec N1, integrated 12-12): AntSimulation._score_threat is the
## pluggable scorer; BrainSim overrides it to run a side's brains. The
## decision→effect mapping lives ONLY in AntSimulation._run_threat_gate —
## no copies.

const TICK_RATE := 20.0
const WORLD_HALF := 50.0
# The chem radar field (untyped const per the class-cache ordering law).
const PheromoneFieldScript = preload("res://scripts/simulation/pheromone_field.gd")
# THE ARENA START (war-balance lane, 12-13). The old start mirrored the
# game's cutaway boot columns (world_controller: CUTAWAY_X_OFF = 32; player
# colony grid col 20 -> sim x -12, enemy col 44 -> sim x +24 = 36 m apart).
# The tick-trace diagnosis: both founding armies marched out at tick 1 and
# met mid-field at tick 89 (~4.5 s) — the forage never started and the
# whole match was one coin-flip grind. Distance is the defense's only
# clock, so the arena spreads to MATCH_NEST_A / MATCH_NEST_B, x -26 / +26
# = 52 m apart: a one-way soldier march (3.2 m/s) is 16.3 s = 326 ticks,
# the mid-field meeting lands ~8 s after a raid launch, and the last 12 m
# of approach (75 ticks) fits inside the alarm->guard answer (~40 ticks,
# see ColonyAI.HOME_ALARM_RADIUS). The LIVE game's boot columns are
# untouched — world_controller owns them; this is the headless arena's
# designed symmetric start.
const MATCH_NEST_A := Vector3(-26.0, 0.0, 0.0)
const MATCH_NEST_B := Vector3(26.0, 0.0, 0.0)
const START_FOOD := 300.0     # symmetric start — an arena, not player-vs-AI
const GRANARY_CAP := 500.0
const FOUNDERS_WORKERS := 12  # the opening hands; both sides open identically
const FOUNDERS_SOLDIERS := 4
const FOOD_SOURCES := 12      # the game's opening board recipe
const FOOD_X_SPAN := 20.0     # the board lives BETWEEN the nests: neutral
                              # ground ~6-46 m from either granary door, so
                              # both economies forage at like distances and
                              # contest the middle (the old 28 span put
                              # sources under the nests themselves)
const FOOD_MIN := 40.0
const FOOD_MAX := 120.0
# ticks_max tiebreak (spec sec 3: winner by "surviving population + economy").
const TIEBREAK_FOOD_SCALE := 0.01  # 100 stored food counts as 1 ant

const DEFAULT_ELO := 1500.0

# --- THE WORLD STATE STRING -------------------------------------------------
#
# The agent war's shared language: the ENTIRE battle rendered as one plain
# txt string, one entity per line. Anything that can read text — an LLM
# agent, a human, a log file — can read this and know the war. Built from
# OBSERVED sim state only (M3 law); deterministic ordering (sorted ids) so
# the same seed + same brains render byte-identical strings tick for tick.

const CASTE_NAMES: Array[String] = ["worker", "soldier", "queen", "male", "scout"]
const TASK_NAMES: Array[String] = ["idle", "move", "forage", "build", "attack", "defend", "nurse", "dig"]


## The whole world as a simple txt string. Format (one entity per line):
##   TICK <n> ALIVE A=<pop> B=<pop>
##   COLONY A nest=(x,z) food=<granary> pop=<n>
##   FOOD <id> amt=<remaining> pos=(x,z)
##   ANT <id> A worker forage pos=(x,z) hp=<fraction> load=<carried>
## Colonies are labeled A / B in sorted colony-id order (A = first added).
static func world_state_text(sim, tick: int) -> String:
	var labels: Dictionary = {}  # colony_id -> "A"/"B"
	var col_ids: Array = sim.colonies.keys()
	col_ids.sort()
	for i in range(col_ids.size()):
		labels[int(col_ids[i])] = char(65 + i) if i < 26 else str(col_ids[i])
	var alive := {1: 0, 2: 0}
	for ant in sim.ants.values():
		if ant.is_alive and labels.has(int(ant.colony_id)):
			var label: String = labels[int(ant.colony_id)]
			var idx := 1 if label == "A" else 2
			alive[idx] = alive.get(idx, 0) + 1
	var lines: Array[String] = []
	lines.append("TICK %d ALIVE A=%d B=%d" % [tick, alive[1], alive[2]])
	for cid in col_ids:
		var col = sim.colonies[cid]
		var pop := 0
		for ant in sim.ants.values():
			if ant.is_alive and int(ant.colony_id) == int(cid):
				pop += 1
		lines.append("COLONY %s nest=(%.1f,%.1f) food=%.1f pop=%d" % [
			labels[int(cid)], col.nest_position.x, col.nest_position.z,
			float(col.granary.food), pop])
	var src_ids: Array = sim.food_sources.keys()
	src_ids.sort()
	for sid in src_ids:
		var src = sim.food_sources[sid]
		if not src.depleted:
			lines.append("FOOD %d amt=%.1f pos=(%.1f,%.1f)" % [
				int(sid), float(src.amount), src.position.x, src.position.z])
	var ant_ids: Array = sim.ants.keys()
	ant_ids.sort()
	for aid in ant_ids:
		var ant = sim.ants[aid]
		if not ant.is_alive:
			continue
		var label: String = labels.get(int(ant.colony_id), "S%d" % int(ant.colony_id))
		var caste := int(ant.caste)
		var task := int(ant.task)
		lines.append("ANT %d %s %s %s pos=(%.1f,%.1f) hp=%.2f load=%.1f" % [
			int(aid), label,
			CASTE_NAMES[caste] if caste >= 0 and caste < CASTE_NAMES.size() else str(caste),
			TASK_NAMES[task] if task >= 0 and task < TASK_NAMES.size() else str(task),
			ant.position.x, ant.position.z,
			ant.health / maxf(ant.max_health, 0.001), float(ant.carry_food)])
	return "\n".join(lines) + "\n"


class BrainSim extends AntSimulation:
	## The sim with the brain seam bolted onto the threat gate. Colonies with
	## no attached brain (or no brain for an ant's role) run the stock law
	## untouched via super() — the identity seam is the sim's own code path.
	const ROLE_FOR_CASTE: Dictionary = {
		AntState.Caste.WORKER: "worker",
		AntState.Caste.SOLDIER: "soldier",
		AntState.Caste.QUEEN: "queen",
		AntState.Caste.MALE: "worker",  # worker-class file, like Combat's carrion
	}

	# colony_id -> {role: AntBrain} (duck-typed: any object with score())
	var brains_by_colony: Dictionary = {}

	func _brain_for(ant: AntState):
		var role_brains: Dictionary = brains_by_colony.get(int(ant.colony_id), {})
		var brain = role_brains.get(str(ROLE_FOR_CASTE.get(ant.caste, "worker")), null)
		if brain != null and brain.has_method("score"):
			return brain
		return null

	## The N1 seam (ant_simulation.gd): score candidates through this side's
	## brain when one is attached; no brain → the stock law via super().
	## Effects live in AntSimulation._run_threat_gate — the single authority
	## (this subclass no longer copies the mapping).
	func _score_threat(ant: AntState, threat: AntState) -> int:
		var brain = _brain_for(ant)
		if brain == null:
			return super._score_threat(ant, threat)  # stock law, byte-for-byte
		var candidates := Combat.build_threat_candidates(ant, threat)
		var scored: Dictionary = brain.score(candidates, _threat_features(ant, threat, candidates))
		# Strict > over the floor: sub-floor keeps the previous task (M3 law).
		var best := -1
		var best_score: float = Combat.DECISION_FLOOR
		for decision in scored:
			var value: float = float(scored[decision])
			if value > best_score:
				best = decision
				best_score = value
		ant.last_threat_candidates = scored  # the decision cites its candidates
		if best >= 0:
			ant.last_threat_decision = best
			ant.last_threat_confidence = best_score
		else:
			ant.last_threat_confidence = Combat.DECISION_FLOOR
		return best if best >= 0 else Combat.ThreatDecision.IGNORE

	## Gate features, built from OBSERVED state only (M3 law). "ant" = the
	## ant's own floats; "cand" = per-candidate context (informative to the
	## NN viewer; the v0 score law is one softmax pass over the ant vector);
	## "cand_names" labels each candidate key with its closed-enum name so a
	## net maps by NAME (keys 0..3 are shared by Task and ThreatDecision).
	func _threat_features(ant: AntState, threat, candidates: Dictionary) -> Dictionary:
		var health_fraction: float = ant.health / maxf(ant.max_health, 0.001)
		var threat_dist := 0.0
		var threat_health := 0.0
		if threat != null:
			threat_dist = ant.position.distance_to(threat.position)
			threat_health = threat.health / maxf(threat.max_health, 0.001)
		# THE CHEM RADAR (P1): the four pheromone strengths under the ant ARE
		# the ant's vision — the field feeds the brain directly (spec sec 9).
		var ph_read: Dictionary = {}
		if pheromones != null:
			ph_read = pheromones.read(ant.position)
		var ant_f: Dictionary = {
			"health": ant.health,
			"health_fraction": health_fraction,
			"max_health": ant.max_health,
			"stamina": ant.stamina,
			"stamina_fraction": ant.stamina / maxf(ant.max_stamina, 0.001),
			"caste": float(ant.caste),
			"species": float(ant.species),
			"task": float(ant.task),
			"colony_id": float(ant.colony_id),
			"age": ant.age,
			"speed": ant.speed,
			"max_speed": ant.max_speed,
			"load": ant.carry_food,
			"carry_capacity": ant.carry_capacity,
			"gripped": 1.0 if ant.grip_partner_id >= 0 else 0.0,
			"alarmed": 1.0 if ant.alarmed else 0.0,
			"home_dist": ant.position.distance_to(ant.nest_position),
			"threat": 0.0 if threat == null else 1.0,
			"threat_dist": threat_dist,
			"threat_health_fraction": threat_health,
			# The pheromone channels (spec sec 1 input list + scout_ph from P1):
			# present even when the field is absent so nets written to the
			# spec's example input list degrade cleanly instead of erroring.
			"food_ph": float(ph_read.get(PheromoneFieldScript.Channel.FOOD, 0.0)),
			"enemy_ph": float(ph_read.get(PheromoneFieldScript.Channel.ENEMY, 0.0)),
			"home_ph": float(ph_read.get(PheromoneFieldScript.Channel.HOME, 0.0)),
			"scout_ph": float(ph_read.get(PheromoneFieldScript.Channel.SCOUT, 0.0)),
			"dig_score": 0.0,
		}
		var cand: Dictionary = {}
		var names: Dictionary = {}
		for decision in candidates:
			var cf: Dictionary = {}
			if threat != null:
				cf["threat_dist"] = threat_dist
				cf["threat_health_fraction"] = threat_health
			if decision == Combat.ThreatDecision.RETREAT:
				cf["home_dist"] = ant_f["home_dist"]
			cand[decision] = cf
			names[decision] = Combat.decision_name(decision).to_upper()
		return {"ant": ant_f, "cand": cand, "cand_names": names}


## THE MATCH PROTOCOL (spec sec 3). brains_a / brains_b are {role: AntBrain}
## sets ({} = stock). Returns the report:
##   {winner "A"/"B"/"draw", ticks, survivors {a_total, b_total},
##    food_a, food_b, dug_a, dug_b, kills_a, kills_b}
func run(brains_a: Dictionary, brains_b: Dictionary, p_seed: int, ticks_max: int,
		on_state: Callable = Callable()) -> Dictionary:
	# on_state (optional): called every tick as on_state.call(tick, world_txt)
	# — the war feed. Cheap to ignore; when null the match runs exactly as
	# before (the state string only exists when someone asks for it).
	seed(p_seed)  # the global RNG is the sim's only dice (calm defend patrol)
	var sim := BrainSim.new()
	sim.tick_rate = TICK_RATE
	sim.world_bounds = Rect2(-WORLD_HALF, -WORLD_HALF, WORLD_HALF * 2.0, WORLD_HALF * 2.0)
	# Deliberately NOT added to the tree: a hermetic headless run must never
	# share its ticks with the engine clock, so _physics_process is driven by
	# hand, one tick per call.
	var col_a = sim.add_colony(MATCH_NEST_A, START_FOOD, GRANARY_CAP)
	var col_b = sim.add_colony(MATCH_NEST_B, START_FOOD, GRANARY_CAP)
	sim.brains_by_colony[int(col_a.colony_id)] = brains_a
	sim.brains_by_colony[int(col_b.colony_id)] = brains_b
	sim.add_ai_driver(ColonyAI.new(sim, col_a, ColonyAI.DEFAULT_DIFFICULTY))
	sim.add_ai_driver(ColonyAI.new(sim, col_b, ColonyAI.DEFAULT_DIFFICULTY))
	# THE FORAGE WINDOW (war-balance lane): the arena's drivers hold fresh
	# conquest raids until ColonyAI.WAR_MIN_TICKS (90 s) so both economies
	# build first. Standalone ColonyAI drivers (the m3b suites) keep the
	# default open gate — this is the ARENA's phase law, applied at boot.
	for ai in sim.ai_drivers:
		ai.war_open_tick = ColonyAI.WAR_MIN_TICKS
	_spawn_board(sim, p_seed)
	# THE FAIR COIN (war-balance lane): the sim's micro-timing is ant-id
	# sensitive — the threat gate staggers by (tick + id), so the side whose
	# founders spawn FIRST (lower ids) polls a phase set the other lacks and
	# grips marginally earlier in the symmetric mid-field grind; the siege
	# commit then amplifies that micro-lead into the whole war (the tick
	# trace: one boot order won 5 of 5 seeds by the identical timeline). The
	# seed parity flips the boot order, so across the ladder the loaded phase
	# favors A on even seeds and B on odd ones — deterministic per seed
	# (same seed + same brains replays tick for tick), fair across seeds.
	if p_seed % 2 == 1:
		_spawn_founders(sim, col_b)
		_spawn_founders(sim, col_a)
	else:
		_spawn_founders(sim, col_a)
		_spawn_founders(sim, col_b)
	# THE ONE honest casualty channel: the ant_died signal (M3 counting law).
	var deaths: Array = []
	sim.ant_died.connect(func(ant_id: int) -> void: deaths.append(ant_id))
	var decided_colony: int = -1  # the surviving colony id once one side falls
	var mutual := false
	var tick := 0
	var dt := 1.0 / TICK_RATE
	var budget := maxi(ticks_max, 1)
	while tick < budget:
		sim._physics_process(dt)
		tick += 1
		if on_state.is_valid():
			on_state.call(tick, world_state_text(sim, tick))
		var annih: int = ColonyAI.check_annihilation(sim)
		if annih >= 0:
			decided_colony = annih
			break
		if ColonyAI.is_colony_annihilated(sim, col_a) \
				and ColonyAI.is_colony_annihilated(sim, col_b):
			mutual = true  # both wiped in the same breath: nobody wins
			break
	var report := _report(sim, col_a, col_b, deaths, tick, decided_colony, mutual)
	sim.free()
	return report


## The opening board: the game's recipe (12 seed sources across the surface
## line), laid out from the match seed.
func _spawn_board(sim, p_seed: int) -> void:
	var world_rng := RandomNumberGenerator.new()
	world_rng.seed = p_seed + 3
	for i in range(FOOD_SOURCES):
		var src := Vector3(world_rng.randf_range(-FOOD_X_SPAN, FOOD_X_SPAN), 0.0,
			world_rng.randf_range(-1.0, 1.0))
		sim.add_food_source(src, world_rng.randf_range(FOOD_MIN, FOOD_MAX), "seed")


## The opening hands: 12 workers + 4 soldiers on a fixed ring around the nest
## (16 offsets, one per founder — deterministic without touching the RNG).
## Half the workers start the economy; soldiers hold the nest. The stock
## ColonyAI will tops everything up from here.
func _spawn_founders(sim, colony) -> void:
	var ring: Array[Vector3] = [
		Vector3(1.0, 0, 0), Vector3(-1.0, 0, 0), Vector3(0, 0, 1.0), Vector3(0, 0, -1.0),
		Vector3(2.0, 0, 1.0), Vector3(2.0, 0, -1.0), Vector3(-2.0, 0, 1.0), Vector3(-2.0, 0, -1.0),
		Vector3(3.0, 0, 0), Vector3(-3.0, 0, 0), Vector3(0, 0, 3.0), Vector3(0, 0, -3.0),
		Vector3(1.5, 0, 2.5), Vector3(-1.5, 0, 2.5), Vector3(1.5, 0, -2.5), Vector3(-1.5, 0, -2.5),
	]
	var i := 0
	for _w in range(FOUNDERS_WORKERS):
		var ant = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER,
			colony.nest_position + ring[i % ring.size()], colony.colony_id)
		ant.nest_position = colony.nest_position
		if i % 2 == 0:
			sim.order_forage(ant.id)
		i += 1
	for _s in range(FOUNDERS_SOLDIERS):
		var ant = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.SOLDIER,
			colony.nest_position + ring[i % ring.size()], colony.colony_id)
		ant.nest_position = colony.nest_position
		sim.order_defend(ant.id, colony.nest_position)
		i += 1


func _report(sim, col_a, col_b, deaths: Array, ticks: int, decided_colony: int, mutual: bool) -> Dictionary:
	var a_total := _living_for(sim, int(col_a.colony_id))
	var b_total := _living_for(sim, int(col_b.colony_id))
	var food_a: float = float(col_a.granary.food)
	var food_b: float = float(col_b.granary.food)
	var kills_a := _deaths_of_colony(sim, deaths, int(col_b.colony_id))  # A's kills = B's dead
	var kills_b := _deaths_of_colony(sim, deaths, int(col_a.colony_id))
	var winner := "draw"
	if not mutual:
		if decided_colony == int(col_a.colony_id):
			winner = "A"
		elif decided_colony == int(col_b.colony_id):
			winner = "B"
		else:
			# ticks_max reached: population + economy tiebreak (named consts).
			var score_a := float(a_total) + food_a * TIEBREAK_FOOD_SCALE
			var score_b := float(b_total) + food_b * TIEBREAK_FOOD_SCALE
			if score_a > score_b:
				winner = "A"
			elif score_b > score_a:
				winner = "B"
	return {
		"winner": winner,
		"ticks": ticks,
		"survivors": {"a_total": a_total, "b_total": b_total},
		"food_a": food_a,
		"food_b": food_b,
		# NOT EXPOSED (v0 finding, reported honestly, never invented): the
		# sim's DIG task is a movement stub and DigGrid is world-side with no
		# colony attribution — nothing digs in v0, so both stay 0.
		"dug_a": 0,
		"dug_b": 0,
		"kills_a": kills_a,
		"kills_b": kills_b,
	}


func _living_for(sim, colony_id: int) -> int:
	var count := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony_id:
			count += 1
	return count


## Casualties attributed through the sim (dead adults stay in sim.ants as
## corpses; the ant_died signal is the only death channel that was counted).
func _deaths_of_colony(sim, deaths: Array, colony_id: int) -> int:
	var count := 0
	for ant_id in deaths:
		var corpse = sim.get_ant(ant_id)
		if corpse != null and corpse.colony_id == colony_id:
			count += 1
	return count


# --- THE LADDER (spec sec 4 v0 + sec 14 lineages): ELO over ladder.json ------
#
# Each entry is {"elo", "wins", "losses", "draws"} (THE RANK, untouched) plus
# the LINEAGE (sec 14: the ladder ranks the living, lineages tell the story):
#   "parent"     — the parent brain's NAME, or null for a founder
#   "generation" — 0 = founder; a child is its parent's generation + 1
#   "dynasty"    — inherited from the parent; a founder's dynasty is its own
#                  name, so two differently named brains of one line share
#                  one dynasty key and the evolution of successful minds is
#                  readable history, not just a scoreboard.
# The parent must ALREADY be on the ladder (a parent is a previous
# generation); an unknown / self-declared parent falls back to the founder
# law with a push_warning, never a rejection — an old ladder without
# lineage keys keeps working and its entries simply register fresh with the
# founder law when first seen.

## One ELO update + save. Entries are created at 1500 on first sight;
## winner is "A", "B" or "draw". parent_a / parent_b (optional, spec sec 14)
## are each side's declared parent brain name; they resolve at FIRST
## REGISTRATION only — an entry already on the ladder never re-stamps its
## lineage. Returns the new ladder. Unknown verdicts leave the ladder
## untouched (push_error, no save).
static func ladder_update(ladder_path: String, name_a: String, name_b: String,
		winner: String, k: float = 32.0, parent_a: String = "",
		parent_b: String = "") -> Dictionary:
	if winner != "A" and winner != "B" and winner != "draw":
		push_error("MatchRunner.ladder_update: unknown winner \"%s\" (want A/B/draw) — ladder untouched" % winner)
		return load_ladder(ladder_path)
	var ladder: Dictionary = load_ladder(ladder_path)
	_register(ladder, name_a, parent_a)
	_register(ladder, name_b, parent_b)
	var elo_a: float = float(ladder[name_a]["elo"])
	var elo_b: float = float(ladder[name_b]["elo"])
	var expected_a: float = 1.0 / (1.0 + pow(10.0, (elo_b - elo_a) / 400.0))
	var score_a := 0.5
	if winner == "A":
		score_a = 1.0
	elif winner == "B":
		score_a = 0.0
	ladder[name_a]["elo"] = elo_a + k * (score_a - expected_a)
	ladder[name_b]["elo"] = elo_b + k * ((1.0 - score_a) - (1.0 - expected_a))
	match winner:
		"A":
			ladder[name_a]["wins"] = int(ladder[name_a]["wins"]) + 1
			ladder[name_b]["losses"] = int(ladder[name_b]["losses"]) + 1
		"B":
			ladder[name_b]["wins"] = int(ladder[name_b]["wins"]) + 1
			ladder[name_a]["losses"] = int(ladder[name_a]["losses"]) + 1
		_:
			ladder[name_a]["draws"] = int(ladder[name_a]["draws"]) + 1
			ladder[name_b]["draws"] = int(ladder[name_b]["draws"]) + 1
	save_ladder(ladder_path, ladder)
	return ladder


static func load_ladder(ladder_path: String) -> Dictionary:
	var file := FileAccess.open(ladder_path, FileAccess.READ)
	if file == null:
		return {}  # a fresh ladder
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if parsed == null or not (parsed is Dictionary):
		push_error("MatchRunner.load_ladder: %s is not a ladder JSON object — starting fresh" % ladder_path)
		return {}
	return parsed


static func save_ladder(ladder_path: String, ladder: Dictionary) -> bool:
	var file := FileAccess.open(ladder_path, FileAccess.WRITE)
	if file == null:
		push_error("MatchRunner.save_ladder: cannot write %s (error %d)" % [
			ladder_path, FileAccess.get_open_error()])
		return false
	file.store_string(JSON.stringify(ladder, "  ") + "\n")
	return true


## First sight of a brain: create its entry with the founder lineage law
## (parent null, generation 0, dynasty = own name), then re-resolve when the
## declared parent IS on the ladder — the child inherits the parent's
## dynasty and takes generation + 1. A declared parent that is absent (or
## the brain naming itself as parent) keeps the founder law with a warning:
## a lineage must trace through real entries, never through a guess.
## Legacy entries (a pre-lineage ladder) keep whatever they carry; when such
## an entry acts as a parent, its missing keys read as founder defaults.
static func _register(ladder: Dictionary, entry_name: String,
		parent_name: String = "") -> void:
	if ladder.has(entry_name):
		return  # already ranked: ELO and lineage stay as they are
	ladder[entry_name] = {
		"elo": DEFAULT_ELO, "wins": 0, "losses": 0, "draws": 0,
		"parent": null, "generation": 0, "dynasty": entry_name,
	}
	var declared := parent_name.strip_edges()
	if declared.is_empty():
		return
	if declared == entry_name:
		push_warning("MatchRunner._register: \"%s\" declares itself as its own parent — registered under the founder law" % entry_name)
		return
	if not ladder.has(declared):
		push_warning("MatchRunner._register: \"%s\" declares parent \"%s\" but the parent is not on the ladder — registered under the founder law (dynasty = own name, generation 0)" % [
			entry_name, declared])
		return
	var parent_entry: Dictionary = ladder[declared]
	ladder[entry_name]["parent"] = declared
	ladder[entry_name]["generation"] = int(parent_entry.get("generation", 0)) + 1
	ladder[entry_name]["dynasty"] = str(parent_entry.get("dynasty", declared))
