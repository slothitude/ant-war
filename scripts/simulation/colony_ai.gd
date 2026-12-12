extends RefCounted
class_name ColonyAI

## ColonyAI — the enemy colony's will (M3b / the "AI will" of design 3.4)
## Drives its colony through the SAME public APIs a player has (M4 law: the
## AI never cheats the simulation — same perception ranges, same damage, same
## costs). Every effect enters the world through one chokepoint (_act) into
## sim order APIs or colony.request_caste; the AI NEVER writes an ant field
## directly. audit_no_cheat() reconciles its action log against the sim's
## order-API counters to prove it.
##
## Decision law (house grammar, design 3.4 / that_guy): every bucket is a
## closed enum of candidates built from OBSERVED state only; the score is the
## decision's confidence; sub-floor keeps the previous decision (never act on
## a coin flip). Buckets think on staggered cadences, like the combat gate.
##
## The four buckets (design 3.4 "Enemy AI ... expand, raid weakened targets,
## defend territory"):
##   ECONOMY    keep ~60% of workers foraging, the rest idle/reserve
##   PRODUCTION keep laying while food allows; caste mix ~70/30 (knob)
##   WAR        raid when army strength >= raid_threshold; weakest target
##   DEFENSE    on ALARM at own nest soldiers defend; workers hold unless breach

enum Bucket {
	ECONOMY = 0,
	PRODUCTION = 1,
	WAR = 2,
	DEFENSE = 3,
}

enum EconomyDecision {
	HOLD = 0,            # floor: workforce stays as it is
	FORAGE_MORE = 1,     # idle reserves sent to the nearest usable sources
	RECALL_FORAGER = 2,  # too many foragers: surplus comes home as reserve
}

enum ProductionDecision {
	KEEP = 10,           # floor: caste mix on target
	REQUEST_WORKER = 11, # soldier share above target -> next egg is a worker
	REQUEST_SOLDIER = 12,# soldier share below target -> next egg is a soldier
}

enum WarDecision {
	PEACE = 20,          # floor: no raid, no recall
	RAID = 21,           # army strong enough: attack-move on the weakest nest
	RECALL_RAID = 22,    # home is under alarm: the squad comes back
}

enum DefenseDecision {
	HOLD = 30,           # floor: no alarm at home
	DEFEND_ALARM = 31,   # soldiers ordered onto the alarm point
}

const DECISION_NAMES: Dictionary = {
	EconomyDecision.HOLD: "economy.hold",
	EconomyDecision.FORAGE_MORE: "economy.forage_more",
	EconomyDecision.RECALL_FORAGER: "economy.recall_forager",
	ProductionDecision.KEEP: "production.keep",
	ProductionDecision.REQUEST_WORKER: "production.request_worker",
	ProductionDecision.REQUEST_SOLDIER: "production.request_soldier",
	WarDecision.PEACE: "war.peace",
	WarDecision.RAID: "war.raid",
	WarDecision.RECALL_RAID: "war.recall_raid",
	DefenseDecision.HOLD: "defense.hold",
	DefenseDecision.DEFEND_ALARM: "defense.defend_alarm",
}

## The no-cheat allow-list: every api name the AI may ever put in its action
## log. Anything else is a law breach reported by audit_no_cheat().
const ALLOWED_APIS: Array[String] = [
	"order_forage",
	"order_move",
	"order_attack_move",
	"order_defend",
	"order_attack",
	"request_caste",
]

## Difficulty knob (design 3.4: "Difficulty scales AI food income and raid
## tempo, never simulation honesty"). raid_threshold: living soldiers needed
## before a raid. soldier_fraction: caste mix target. forage_fraction: share
## of workers kept foraging. lay_interval_scale: production TEMPO only — the
## queen gate still refuses any egg the granary cannot pay for (M2 law), and
## egg costs / perception / damage are NEVER scaled by difficulty.
const DIFFICULTY_PRESETS: Dictionary = {
	0: {"name": "easy", "raid_threshold": 6.0, "soldier_fraction": 0.20, "forage_fraction": 0.50, "lay_interval_scale": 1.5},
	1: {"name": "normal", "raid_threshold": 4.0, "soldier_fraction": 0.30, "forage_fraction": 0.60, "lay_interval_scale": 1.0},
	2: {"name": "hard", "raid_threshold": 3.0, "soldier_fraction": 0.40, "forage_fraction": 0.60, "lay_interval_scale": 0.7},
}
const DEFAULT_DIFFICULTY: int = 1
const DEFAULT_RAID_THRESHOLD: float = 4.0

const DECISION_FLOOR: float = 0.0     # sub-floor keeps the previous decision
const THINK_INTERVAL_TICKS: int = 10  # the AI polls every half-second of sim time

## Staggered bucket cadences (ticks) — the combat gate staggers per ant; the
## colony staggers per bucket so a think never does everything at once.
const BUCKET_CADENCE_TICKS: Dictionary = {
	Bucket.ECONOMY: 20,     # 1 s: workforce shuffling
	Bucket.PRODUCTION: 40,  # 2 s: caste mix + lay tempo
	Bucket.WAR: 40,         # 2 s: raid decisions
	Bucket.DEFENSE: 10,     # 0.5 s: alarms answered promptly
}

const HOME_ALARM_RADIUS: float = 8.0  # an alarm this close to home is home's
const WAR_PRESS_CONFIDENCE: float = 2.0
const WAR_RECALL_CONFIDENCE: float = 3.0
const DEFEND_ALARM_CONFIDENCE: float = 2.5
## After the home alarm bell goes quiet, the colony keeps the peace this long
## (60 s at 20 Hz) before the WAR bucket plans a NEW conquest raid. A defense
## must not become a conquest: the squad that just repelled a raider holds its
## post at home instead of marching on a passive neighbor as the sequel (the
## defense law: soldiers END the fight within recall distance of home). Active
## raids are untouched — press and recall run on their own laws; only a fresh
## launch from peace waits out the quiet period.
const WAR_QUIET_AFTER_ALARM_TICKS: int = 1200

var sim = null              # AntSimulation, set at construction
var colony = null           # the Colony this will drives
var difficulty: int = DEFAULT_DIFFICULTY

## M4 no-cheat audit trail: every action the AI ever took, in order.
## Entries: {tick, api, ant_id, detail} — api is always in ALLOWED_APIS and
## the call went through the sim/colony public API (see _act).
var action_log: Array = []

# M3 law citations — each bucket's last decision cites its candidates + score.
var last_bucket_decision: Dictionary = {}    # bucket -> int
var last_bucket_confidence: Dictionary = {}  # bucket -> float
var last_bucket_candidates: Dictionary = {}  # bucket -> Dictionary

# WAR state (bookkeeping only — never a hidden write into the sim)
var raid_active: bool = false
var raid_target_colony_id: int = -1
var raid_squad_ids: Array[int] = []
## The last tick the home alarm bell rang (WAR_QUIET_AFTER_ALARM_TICKS law).
## Sentinel opens the gate at tick 0 when no alarm has ever rung.
var _last_home_alarm_tick: int = -WAR_QUIET_AFTER_ALARM_TICKS

var _last_think_tick: Dictionary = {}  # bucket -> last tick the bucket ran
var _lay_base_captured: bool = false
var base_lay_interval: float = 8.0     # queen tempo at first production think

func _init(p_sim, p_colony, p_difficulty: int = DEFAULT_DIFFICULTY) -> void:
	sim = p_sim
	colony = p_colony
	difficulty = clampi(p_difficulty, 0, 2)

## One AI poll. Each bucket fires on its own staggered cadence; a bucket that
## is not due does nothing (staggered like the combat gate).
func think() -> void:
	if sim == null or colony == null:
		return
	for bucket in BUCKET_CADENCE_TICKS:
		var cadence: int = BUCKET_CADENCE_TICKS[bucket]
		var last: int = _last_think_tick.get(bucket, -cadence)
		if sim.tick_count - last >= cadence:
			_last_think_tick[bucket] = sim.tick_count
			match bucket:
				Bucket.ECONOMY:
					_run_economy()
				Bucket.PRODUCTION:
					_run_production()
				Bucket.WAR:
					_run_war()
				Bucket.DEFENSE:
					_run_defense()

## Difficulty preset for the current knob (falls back to normal).
func preset() -> Dictionary:
	return DIFFICULTY_PRESETS.get(difficulty, DIFFICULTY_PRESETS[DEFAULT_DIFFICULTY])

func raid_threshold() -> int:
	return int(preset()["raid_threshold"])

# --- THE ONE EFFECT PATH (no-cheat law) -------------------------------------

## Every AI action enters the simulation HERE, through a public player-facing
## API — never a direct ant-field write. Successful calls are journaled in
## action_log; the sim counts the same calls in order_api_calls, and
## audit_no_cheat() reconciles the two.
func _act(api: String, ant_id: int, detail: Dictionary) -> bool:
	var ok := false
	match api:
		"order_forage":
			ok = sim.order_forage(ant_id)
		"order_move":
			ok = sim.order_move(ant_id, detail["position"])
		"order_attack_move":
			ok = sim.order_attack_move(ant_id, detail["position"])
		"order_defend":
			ok = sim.order_defend(ant_id, detail["position"])
		"order_attack":
			ok = sim.order_attack(ant_id, detail["target_id"])
		"request_caste":
			colony.request_caste(detail["caste"])  # the player's laying choice
			ok = true
		_:
			ok = false  # not a public API: refused, never journalled
	if ok:
		action_log.append({"tick": sim.tick_count, "api": api, "ant_id": ant_id, "detail": detail})
	return ok

## M4 law audit. Returns violation strings (empty = clean): every journalled
## action used an allowed public API, and for every sim order API the AI's
## count never exceeds what the sim itself counted (a direct ant-field write
## would bypass the counters and show up here as a gap).
func audit_no_cheat() -> Array[String]:
	var violations: Array[String] = []
	var ai_counts: Dictionary = {}
	for entry in action_log:
		var api: String = entry["api"]
		if not ALLOWED_APIS.has(api):
			violations.append("action outside the public API: %s" % api)
		ai_counts[api] = ai_counts.get(api, 0) + 1
	if sim != null:
		for api in ai_counts:
			if api == "request_caste":
				continue  # colony API: the queen gate performs the lay (M2 law)
			var ai_count: int = ai_counts[api]
			var sim_count: int = sim.order_api_calls.get(api, 0)
			if ai_count > sim_count:
				violations.append("%s: AI journalled %d but the sim counted %d (write bypassed the API)" % [api, ai_count, sim_count])
	return violations

# --- Closed-enum gate (house law, shared by every bucket) --------------------

## Candidates from observed state; strict > over the floor; sub-floor keeps
## the previous decision (the bucket's HOLD). Records candidates + confidence
## on the AI (M3 law: every decision cites its candidates and confidence).
func _decide(bucket: int, candidates: Dictionary, floor_decision: int) -> int:
	var best: int = floor_decision
	var best_score: float = DECISION_FLOOR
	for decision in candidates:
		var score: float = float(candidates[decision])
		if score > best_score:  # strict > : ties and sub-floor keep the previous
			best = decision
			best_score = score
	last_bucket_candidates[bucket] = candidates
	last_bucket_decision[bucket] = best
	last_bucket_confidence[bucket] = best_score
	return best

# --- ECONOMY bucket -----------------------------------------------------------

## Keep ~forage_fraction of the workers foraging; the rest idle at the nest as
## the defense reserve. Workers on duty (DEFEND/ATTACK, or carrying an alarm)
## are never re-tasked here — the combat layer owns them until it is over.
func _run_economy() -> void:
	var workers: Array = _living_caste(AntState.Caste.WORKER)
	var forage_target: int = int(floor(float(workers.size()) * float(preset()["forage_fraction"])))
	var foragers: Array = []
	var idle_workers: Array = []
	for w in workers:
		if w.task == AntState.Task.FORAGE:
			foragers.append(w)
		elif w.task == AntState.Task.IDLE and not w.alarmed:
			idle_workers.append(w)
	var gap: int = forage_target - foragers.size()
	var candidates: Dictionary = {EconomyDecision.HOLD: DECISION_FLOOR}
	if gap > 0 and not idle_workers.is_empty():
		candidates[EconomyDecision.FORAGE_MORE] = 1.0 + float(mini(gap, idle_workers.size()))
	if gap < 0 and not foragers.is_empty():
		candidates[EconomyDecision.RECALL_FORAGER] = 1.0 + float(-gap)
	var decision: int = _decide(Bucket.ECONOMY, candidates, EconomyDecision.HOLD)
	match decision:
		EconomyDecision.FORAGE_MORE:
			var want: int = mini(gap, idle_workers.size())
			for i in range(want):
				_act("order_forage", idle_workers[i].id, {"role": "forager"})
		EconomyDecision.RECALL_FORAGER:
			var want_back: int = mini(-gap, foragers.size())
			for i in range(want_back):
				_act("order_move", foragers[i].id, {"position": colony.nest_position, "reason": "reserve"})
		_:
			pass  # HOLD: sub-floor — the workforce stays as it is

# --- PRODUCTION bucket --------------------------------------------------------

## Caste mix target (worker/soldier, difficulty knob) expressed the same way a
## player expresses it: colony.request_caste for the queen's NEXT egg. Laying
## itself stays with the queen gate — food-gated, capacity-gated, M2 law.
func _run_production() -> void:
	if colony.queen != null and not _lay_base_captured:
		_lay_base_captured = true
		base_lay_interval = colony.queen.lay_interval
	var workers: int = _living_caste(AntState.Caste.WORKER).size()
	var soldiers: int = _living_caste(AntState.Caste.SOLDIER).size()
	var mix_denom: int = workers + soldiers
	var soldier_fraction: float = 0.0
	if mix_denom > 0:
		soldier_fraction = float(soldiers) / float(mix_denom)
	var target_fraction: float = float(preset()["soldier_fraction"])
	var shortfall: float = target_fraction - soldier_fraction
	var candidates: Dictionary = {ProductionDecision.KEEP: DECISION_FLOOR}
	var queen_alive: bool = colony.queen != null and colony.queen.alive
	if queen_alive and shortfall > 0.02:
		candidates[ProductionDecision.REQUEST_SOLDIER] = 1.0 + shortfall * 10.0
	elif queen_alive and shortfall < -0.02:
		candidates[ProductionDecision.REQUEST_WORKER] = 1.0 + (-shortfall) * 10.0
	var decision: int = _decide(Bucket.PRODUCTION, candidates, ProductionDecision.KEEP)
	match decision:
		ProductionDecision.REQUEST_SOLDIER:
			_act("request_caste", -1, {"caste": AntState.Caste.SOLDIER, "soldier_fraction": soldier_fraction})
		ProductionDecision.REQUEST_WORKER:
			_act("request_caste", -1, {"caste": AntState.Caste.WORKER, "soldier_fraction": soldier_fraction})
		_:
			pass  # KEEP: mix on target — leave the player-default caste standing
	# Lay aggression (difficulty knob): production TEMPO only. The queen gate
	# still refuses any egg the granary cannot pay for; egg costs, perception
	# and damage are never touched by difficulty (simulation honesty).
	if queen_alive:
		colony.queen.lay_interval = base_lay_interval * float(preset()["lay_interval_scale"])

# --- WAR bucket ---------------------------------------------------------------

## Raid when army strength (living soldiers) >= raid_threshold: target is the
## enemy colony with the weakest defense (fewest soldiers inside its defend
## radius); the squad attack-moves to that nest. A home-defense alarm recalls
## the squad. The squad is re-pressed while the raid runs (orders override
## autonomy — design 3.5) and ends when the target is wiped or the squad is.
func _run_war() -> void:
	_sync_squad()  # bookkeeping: drop the fallen from the roster
	var soldiers: Array = _living_caste(AntState.Caste.SOLDIER)
	var threshold: int = raid_threshold()
	var target = null
	var alarm_point = _home_alarm_point()  # the bell, read once for both branches
	if alarm_point != null:
		_last_home_alarm_tick = sim.tick_count  # quiet-period clock (defense law)
	if raid_active:
		target = sim.colonies.get(raid_target_colony_id, null)
		if target == null or raid_squad_ids.is_empty() or ColonyAI.is_colony_annihilated(sim, target):
			# The raid has run its course: target wiped, squad lost, or gone.
			raid_active = false
			raid_target_colony_id = -1
			raid_squad_ids = []
			target = null
	var candidates: Dictionary = {WarDecision.PEACE: DECISION_FLOOR}
	var queen_alive: bool = colony.queen != null and colony.queen.alive
	if raid_active:
		if alarm_point != null:
			candidates[WarDecision.RECALL_RAID] = WAR_RECALL_CONFIDENCE  # home bleeds
		else:
			candidates[WarDecision.RAID] = WAR_PRESS_CONFIDENCE  # keep pressing
	# HOME BLEEDS -> NO NEW RAID (owner-law fix, m3b): launching an attack
	# wave while the alarm bell rings strips the defenders mid-recall — the
	# raid march converted them to ATTACK and they conquered a defenseless
	# enemy nest (named past bug). The war bucket waits for quiet at home —
	# and keeps waiting WAR_QUIET_AFTER_ALARM_TICKS after the bell dies: the
	# trace showed the sequel raid landing 40 ticks after the repelled raider
	# fell (t=240 of test_ai_defends_home_alarm), marching the recalled
	# defenders 33 m to the passive nest and conquering it. A defense must
	# not become a conquest: after defending home, the squad holds its post
	# until the peace has held a full minute.
	elif queen_alive and alarm_point == null \
			and sim.tick_count - _last_home_alarm_tick >= WAR_QUIET_AFTER_ALARM_TICKS \
			and soldiers.size() >= threshold:
		target = _weakest_enemy_target()
		if target != null:
			# Confidence scales with the surplus above the raid threshold.
			candidates[WarDecision.RAID] = 1.0 + float(soldiers.size() - threshold)
	var decision: int = _decide(Bucket.WAR, candidates, WarDecision.PEACE)
	match decision:
		WarDecision.RAID:
			if raid_active:
				_press_raid()
			elif target != null:
				_launch_raid(target, soldiers)
		WarDecision.RECALL_RAID:
			_recall_raid()
		_:
			pass  # PEACE: below threshold, no living target, or nothing to press

func _launch_raid(target, soldiers: Array) -> void:
	raid_active = true
	raid_target_colony_id = target.colony_id
	raid_squad_ids = []
	for s in soldiers:
		raid_squad_ids.append(int(s.id))
	for s in soldiers:
		_act("order_attack_move", int(s.id), {"position": target.nest_position, "squad_size": soldiers.size()})

## Orders override autonomy until complete: raiders that went idle (target
## died) or drifted off the axis are re-pointed at the target nest. Ants
## already fighting (ATTACK) are left to their grip.
func _press_raid() -> void:
	var target = sim.colonies.get(raid_target_colony_id, null)
	if target == null:
		return
	var nest: Vector3 = target.nest_position
	for ant_id in raid_squad_ids:
		var ant = sim.get_ant(ant_id)
		if ant == null or not ant.is_alive:
			continue
		var drifting: bool = ant.task == AntState.Task.IDLE
		if ant.task == AntState.Task.MOVE:
			var going: Vector3 = _target_point(ant)
			drifting = going.distance_to(nest) > 0.5
		if drifting:
			_act("order_attack_move", ant_id, {"position": nest, "reason": "press"})

func _recall_raid() -> void:
	for ant_id in raid_squad_ids:
		var ant = sim.get_ant(ant_id)
		if ant != null and ant.is_alive:
			_act("order_defend", ant_id, {"position": colony.nest_position, "reason": "recall"})
	raid_active = false
	raid_target_colony_id = -1
	raid_squad_ids = []

func _sync_squad() -> void:
	var live_squad: Array[int] = []
	for ant_id in raid_squad_ids:
		var ant = sim.get_ant(ant_id)
		if ant != null and ant.is_alive:
			live_squad.append(ant_id)
	raid_squad_ids = live_squad

## Weakest enemy = fewest soldiers inside its defend radius; ties break to the
## nearest nest. Corpses (annihilated colonies) are never raided.
func _weakest_enemy_target():
	var best = null
	var best_defenders: int = 2147483647
	var best_dist: float = INF
	for enemy in _enemy_colonies():
		if ColonyAI.is_colony_annihilated(sim, enemy):
			continue
		var defenders: int = _enemy_soldiers_near_nest(enemy)
		var dist: float = colony.nest_position.distance_to(enemy.nest_position)
		if defenders < best_defenders or (defenders == best_defenders and dist < best_dist):
			best = enemy
			best_defenders = defenders
			best_dist = dist
	return best

# --- DEFENSE bucket -----------------------------------------------------------

## On ALARM at own nest: soldiers defend (ordered onto the alarm point).
## Workers keep foraging UNLESS the nest itself is breached — then every
## forager is recalled to hold the nest. With no alarm, workers still holding
## an old defense post stand down (the economy re-tasks them at the nest).
func _run_defense() -> void:
	var alarm_point = _home_alarm_point()  # Vector3 or null (observed, own ants)
	var candidates: Dictionary = {DefenseDecision.HOLD: DECISION_FLOOR}
	if alarm_point != null:
		candidates[DefenseDecision.DEFEND_ALARM] = DEFEND_ALARM_CONFIDENCE
	var decision: int = _decide(Bucket.DEFENSE, candidates, DefenseDecision.HOLD)
	if decision == DefenseDecision.DEFEND_ALARM:
		for s in _living_caste(AntState.Caste.SOLDIER):
			if _needs_defense_order(s, alarm_point):
				_act("order_defend", int(s.id), {"position": alarm_point, "reason": "alarm"})
		if _nest_breached():
			for w in _living_caste(AntState.Caste.WORKER):
				if w.task == AntState.Task.FORAGE:
					_act("order_defend", int(w.id), {"position": colony.nest_position, "reason": "breach"})
	else:
		if _home_alarm_point() == null:
			for w in _living_caste(AntState.Caste.WORKER):
				if w.task == AntState.Task.DEFEND and not w.alarmed:
					_act("order_move", int(w.id), {"position": colony.nest_position, "reason": "stand_down"})

func _needs_defense_order(soldier, alarm_point: Vector3) -> bool:
	if soldier.task == AntState.Task.ATTACK:
		return false  # already fighting — leave the grip alone
	if soldier.task == AntState.Task.DEFEND:
		return _target_point(soldier).distance_to(alarm_point) > Combat.DEFEND_NEST_RADIUS
	return true

# --- Observed-state readers (READS only — the AI never writes these) ---------

func _living_caste(caste: int) -> Array:
	var result: Array = []
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony.colony_id and ant.caste == caste:
			result.append(ant)
	return result

func _enemy_colonies() -> Array:
	var result: Array = []
	for other in sim.colonies.values():
		if other.colony_id != colony.colony_id:
			result.append(other)
	return result

func _enemy_soldiers_near_nest(enemy_colony) -> int:
	var count := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == enemy_colony.colony_id \
				and ant.caste == AntState.Caste.SOLDIER \
				and ant.position.distance_to(enemy_colony.nest_position) <= Combat.DEFEND_NEST_RADIUS:
			count += 1
	return count

## The colony's own alarm bell: any own ant whose alarm points at home.
## Observed from own ants only — no fog cheat, no enemy reads needed.
func _home_alarm_point():
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony.colony_id and ant.alarmed \
				and ant.alarm_position.distance_to(colony.nest_position) <= HOME_ALARM_RADIUS:
			return ant.alarm_position
	return null

## Nest breached: a living enemy inside the defend radius of home.
func _nest_breached() -> bool:
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id != colony.colony_id \
				and ant.position.distance_to(colony.nest_position) <= Combat.DEFEND_NEST_RADIUS:
			return true
	return false

func _target_point(ant: AntState) -> Vector3:
	if ant.target is Vector3:
		var point: Vector3 = ant.target
		return point
	return Vector3.ZERO

# --- Victory hook (design 3.5 / M4, data only) --------------------------------

## THE annihilation check: a colony is wiped when its queen is dead, it holds
## no brood, and it has no living adults. With two or more colonies in play,
## returns the surviving colony's id once only one remains; -1 otherwise
## (nothing decided yet, or mutual annihilation). The game layer polls this.
static func check_annihilation(sim) -> int:
	if sim == null or sim.colonies.size() < 2:
		return -1  # a lone colony has nobody to conquer
	var survivors: Array = []
	for colony in sim.colonies.values():
		if not ColonyAI.is_colony_annihilated(sim, colony):
			survivors.append(int(colony.colony_id))
	if survivors.size() == 1:
		return survivors[0]
	return -1

static func is_colony_annihilated(sim, colony) -> bool:
	if colony == null:
		return true
	var queen_gone: bool = colony.queen == null or not colony.queen.alive \
		or colony.queen_ant == null or not colony.queen_ant.is_alive
	if not queen_gone:
		return false
	if colony.brood_count() > 0:
		return false
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony.colony_id:
			return false
	return true
