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
	SEND_NURSE = 3,      # brood needs nurses: idle reserves tend the larvae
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
	EconomyDecision.SEND_NURSE: "economy.send_nurse",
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
	"order_nurse",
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

## An alarm this close to home is home's. THE DEFENSE-DEPTH MATH (war-balance
## lane, 12-13): a raider that crosses the bell ear (Combat.ALARM_RADIUS 12 m
## from any own ant) still has ~12 m to cover at the soldier march speed
## 3.2 m/s = 75 ticks of warning. The DEFENSE bucket polls every 10 ticks and
## a home guard answers from inside DEFEND_NEST_RADIUS 5 m (~31 ticks of
## march), so the reply lands well before contact — IF soldiers are home.
## The old 36 m arena broke that arithmetic: both armies marched out at tick 1
## and met mid-field at tick 89, so when the raider reached the loser's nest
## at ~tick 470 every defender was already dead and the queen fell alone at
## ~tick 650. Distance is the defense's only clock (hence the wider arena,
## the forage window and the home guard below).
const HOME_ALARM_RADIUS: float = 8.0
const WAR_PRESS_CONFIDENCE: float = 2.0
const WAR_RECALL_CONFIDENCE: float = 3.0
const DEFEND_ALARM_CONFIDENCE: float = 2.5
## After the home alarm bell goes quiet, the colony keeps the peace this long
## (60 s at 20 Hz) before the WAR bucket plans a NEW conquest raid. A defense
## must not become a conquest: the squad that just repelled a raider holds its
## post at home instead of marching on a passive neighbor as the sequel (the
## defense law: soldiers END the fight within recall distance of home). Active
## raids are untouched — press and recall run on their own laws; only a fresh
## launch from peace waits out the quiet period. PACE NOTE (war-balance lane,
## 12-13): this clock is pinned at 1200 on purpose — the m3b defense suite's
## 1200-tick window is sized around it (a 600 value let a rebuilt colony
## launch a conquest INSIDE that window and annihilate its "passive" dummy,
## which the m3b law forbids: test_defends_home_alarm pins no-verdict). War
## rounds therefore land every 70-90 s; the forage window + mop-up + hunt
## laws carry the pacing instead, and arena matches resolve in the 2-6
## minute band with the longer clock (measured 5012-7077 ticks, 5 seeds).
const WAR_QUIET_AFTER_ALARM_TICKS: int = 1200

## THE FORAGE WINDOW (war-balance lane, 12-13): no FRESH conquest raid may
## launch before this tick — both economies must build before the first
## blood. 1800 ticks = 90 s at the 20 Hz arena clock. The host applies it
## through war_open_tick (MatchRunner sets the arena's drivers at boot); a
## standalone ColonyAI keeps the default 0 = war opens at once, because the
## m3b suites build their own colonies and pin raid-at-strength on their own
## short clocks. Recalls and presses of an ALREADY-marching raid are never
## gated by this — once war is open it runs on its own laws.
const WAR_MIN_TICKS: int = 1800

## THE HOME GUARD (war-balance lane, 12-13): the share of the army that
## STAYS HOME when a raid marches. The old law marched every living soldier
## (the all-in): the loser of the mid-field grind had zero defenders when the
## winner's survivors arrived, so the queen fell unopposed and the match
## collapsed into one coin-flip engagement. Sixty percent holds — MORE than
## marches: a probe raid is deliberately outnumbered at the walls (guard +
## alarm answer + the larva pipe reinforcing at home), so the first raid is
## usually REPELLED rather than decisive. The war then runs rounds — repel,
## counter-raid, siege — instead of one knockout punch (the tick trace:
## at 0.5 the winner of the mid-field grind committed 10 soldiers over the
## walls at t~2400 and the match was over by t~3200 in every seed; one
## coin flip decided everything). See HOME_ALARM_RADIUS for the depth math.
const WAR_HOME_GUARD_FRACTION: float = 0.6

## THE QUEEN LAST STAND (war-balance lane, 12-13): when the nest is BREACHED
## (a living enemy inside Combat.DEFEND_NEST_RADIUS of home), the defense
## point is the queen's own cell — soldiers die around her before she does,
## with or without the alarm bell. The old defense only ever answered the
## bell; a raider that slipped past it found the queen alone at the nest
## (800 hp buys ~8 s against one soldier — nothing without an escort).
const QUEEN_LAST_STAND: bool = true
## THE QUEEN GUARD POST (war-balance lane, 12-13): the last stand CONCENTRATES
## — a guard is re-posted onto the queen cell unless it already stands within
## this distance of it. The wall-fight trace showed why the tight radius
## matters: the old order path suppressed re-posting whenever a guard's old
## defend post was "close enough" (within the 5 m defend radius), so five
## rifles held a scattered ring while ONE raider stood at the queen grinding
## her 800 hp for ~500 ticks under their guns. Concentrated, the same rifles
## stack ~1.65 dmg/tick and the raider dies in ~100 — the queen a siege has
## to actually break through to touch.
const QUEEN_GUARD_POST_RADIUS: float = 2.0

## THE SIEGE COMMIT (war-balance lane, 12-13): a raid squad that has held
## ground inside the enemy's BELL EAR (Combat.ALARM_RADIUS 12 m of its nest)
## for this many ticks calls the home guard in. The tick traces fixed the
## line from both sides: at the 5 m walls the commit NEVER fired — the
## fighting defense pounces on anything that touches the breach (see the
## queen last stand), so no probe ever held the walls 100 ticks and matches
## stalled into raids-repelled-forever (all five seeds ran out the budget).
## At the bell ear the commit is the raid's real escalation ladder: the
## probe must BEAT the enemy's hunting guards in a field fight (under the
## fighting-defense law that is a real fight, not statue clubbing) and hold
## the ground 100 ticks before the reserve pours in. If the probe dies
## mid-field the guard never marches — the home nest is never stripped on
## a lost gamble.
const SIEGE_COMMIT_TICKS: int = 100

## THE MOP-UP LAW (war-balance lane, 12-13): against a QUEENLESS target — a
## colony that can never lay another ant and can never win — the raid
## threshold collapses to this and the guard marches too (total war): the
## husk cannot raid back, so home is safe. The diagnosis showed winners
## stalled with 30+ ants against a 1-4-ant husk: the broken wartime economy
## (soldiers cost 36, granary hovering under it) could never re-raise a full
## raid-threshold army, so the husk outlived the budget. Finishing a husk is
## police work, not war — any living soldier may march, and the squad hunts
## the husk's scattered adults (see _raid_objective) instead of camping a
## nest the stragglers never return to.
const RAID_MOPUP_THRESHOLD: int = 1

## PROBE DISCIPLINE (war-balance lane, 12-13): a raid squad down to less
## than half its marching strength is a FAILED probe — the survivors come
## home and the war bucket regroups for RAID_REGROUP_TICKS before the next
## probe marches. Without this the probe ground on at the walls until its
## last ant died (the tick trace: a 65 s static standoff, t~2400-3700,
## raiders whittling a guard they could not break), and the winner of the
## mid-field grind never had to win a second fight. With it the war runs
## rounds: repelled probe -> regroup -> the counter-raid from the side
## whose guard army is still intact -> siege. A raid that ends in VICTORY
## (target annihilated) arms nothing — mop-ups march when they must.
const RAID_ABORT_FRACTION: float = 0.5
const RAID_REGROUP_TICKS: int = 600  # 30 s at 20 Hz between failed probes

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
## The tick the host opens the war — the arena's forage window (ColonyAI.
## WAR_MIN_TICKS, applied by MatchRunner at boot). 0 = always open: a
## standalone ColonyAI (the m3b suites) raids as soon as strength allows.
var war_open_tick: int = 0
## The SIEGE COMMIT clock: the first tick the raid squad held ground inside
## the enemy nest radius, or -1 when it is not at the walls (reset on launch,
## recall, and every think the squad is off the walls — see _run_siege_commit).
var raid_siege_since: int = -1
## The raid's marching strength at launch (probe discipline: the abort test
## compares the living squad against this). 0 = no raid in flight.
var raid_launched_size: int = 0
## The tick the next probe may march after a failed one (RAID_REGROUP_TICKS).
var _raid_regroup_until_tick: int = 0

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
		"order_nurse":
			ok = sim.order_nurse(ant_id)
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

## THE NURSE ASSIGNMENT (nurse lane, design 3.2 life cycle): caring brood is
## the base's heartbeat — the vault is a living organism and the larvae are
## its growing cells. When the colony holds LIVING LARVAE and idle workers,
## the economy bucket sends up to NURSE_MAX nurses (one nurser per larva —
## the claim law itself lives in AntSimulation._update_nurse_law). Nurses
## come from the IDLE reserve only: foragers and combat-tasked workers are
## never pulled off duty. Surplus stands down at the sim (an unclaimed nurse
## has no larva to tend) and the workforce returns to forage/idle as before.
const NURSE_MAX: int = 4

## Keep ~forage_fraction of the workers foraging; the rest idle at the nest as
## the defense reserve. Workers on duty (DEFEND/ATTACK, or carrying an alarm)
## are never re-tasked here — the combat layer owns them until it is over.
func _run_economy() -> void:
	var workers: Array = _living_caste(AntState.Caste.WORKER)
	var forage_target: int = int(floor(float(workers.size()) * float(preset()["forage_fraction"])))
	var foragers: Array = []
	var idle_workers: Array = []
	var nurses_on_duty: int = 0
	for w in workers:
		if w.task == AntState.Task.FORAGE:
			foragers.append(w)
		elif w.task == AntState.Task.NURSE:
			nurses_on_duty += 1
		elif w.task == AntState.Task.IDLE and not w.alarmed:
			idle_workers.append(w)
	var gap: int = forage_target - foragers.size()
	var candidates: Dictionary = {EconomyDecision.HOLD: DECISION_FLOOR}
	if gap > 0 and not idle_workers.is_empty():
		candidates[EconomyDecision.FORAGE_MORE] = 1.0 + float(mini(gap, idle_workers.size()))
	if gap < 0 and not foragers.is_empty():
		candidates[EconomyDecision.RECALL_FORAGER] = 1.0 + float(-gap)
	# THE NURSE CANDIDATE: larvae wanting care, bounded by NURSE_MAX, short of
	# nurses already on duty, and only while an idle reserve exists to send.
	var larvae: Array = _living_larvae()
	var nurses_needed: int = mini(larvae.size(), NURSE_MAX)
	var nurse_shortfall: int = nurses_needed - nurses_on_duty
	if nurse_shortfall > 0 and not idle_workers.is_empty():
		candidates[EconomyDecision.SEND_NURSE] = 1.0 + float(mini(nurse_shortfall, idle_workers.size()))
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
		EconomyDecision.SEND_NURSE:
			var want: int = mini(nurse_shortfall, idle_workers.size())
			for i in range(want):
				_act("order_nurse", idle_workers[i].id, {"role": "nurse", "reason": "brood"})
		_:
			pass  # HOLD: sub-floor — the workforce stays as it is

## The colony's living larvae (observed state): the brood the nurse law tends.
func _living_larvae() -> Array:
	var result: Array = []
	for b in colony.brood:
		if b.alive and b.stage == Brood.Stage.LARVA:
			result.append(b)
	return result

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
			raid_siege_since = -1
			raid_launched_size = 0
			target = null
		else:
			_run_siege_commit(target, soldiers)
			_run_probe_discipline()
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
	# THE FORAGE WINDOW (war-balance lane): a fresh raid also waits for the
	# host's war_open_tick — the arena's economy phase, before the first
	# blood (war_open_tick defaults 0: standalone law unchanged).
	elif queen_alive and alarm_point == null \
			and sim.tick_count >= war_open_tick \
			and sim.tick_count >= _raid_regroup_until_tick \
			and sim.tick_count - _last_home_alarm_tick >= WAR_QUIET_AFTER_ALARM_TICKS:
		target = _weakest_enemy_target()
		if target != null:
			# THE MOP-UP LAW: the strength bar collapses against a queenless
			# husk (it can never fight a war again — see RAID_MOPUP_THRESHOLD).
			var need: int = threshold
			if _target_queenless(target):
				need = RAID_MOPUP_THRESHOLD
			if soldiers.size() >= need:
				# Confidence scales with the surplus above the raid threshold.
				candidates[WarDecision.RAID] = 1.0 + float(soldiers.size() - need)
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

## The raid marches with the army MINUS the home guard (THE HOME GUARD law,
## WAR_HOME_GUARD_FRACTION): the nest is never left bare against a live
## enemy. total_war (the MOP-UP LAW against a queenless husk) sends everyone:
## a husk cannot raid back, so home is safe. Deterministic pick: soldiers
## arrive in id order, the tail marches, the head holds. A one-ant army is
## all guard — nobody marches (the launch simply does not happen).
func _raid_squad(soldiers: Array, total_war: bool = false) -> Array:
	if soldiers.is_empty():
		return []
	if total_war:
		return soldiers
	var guard_size: int = maxi(1, floori(float(soldiers.size()) * WAR_HOME_GUARD_FRACTION))
	var squad_size: int = soldiers.size() - guard_size
	if squad_size <= 0:
		return []
	return soldiers.slice(guard_size)

## THE SIEGE COMMIT (war-balance lane): the raid squad holding ground inside
## the enemy's BELL EAR (Combat.ALARM_RADIUS of its nest — see SIEGE_COMMIT_
## TICKS for why the line is the bell ear, not the 5 m breach radius) for
## SIEGE_COMMIT_TICKS calls the home guard in — probe first, siege only what
## is being won. The probe's clock resets whenever the squad is pushed off
## the line. Committed guards join the raid roster (they press and recall
## with it from then on); ants already gripping a target are left to their
## fight.
func _run_siege_commit(target, soldiers: Array) -> void:
	var inside := false
	for ant_id in raid_squad_ids:
		var ant = sim.get_ant(ant_id)
		if ant != null and ant.is_alive \
				and ant.position.distance_to(target.nest_position) <= Combat.ALARM_RADIUS:
			inside = true
			break
	if not inside:
		raid_siege_since = -1  # the probe was pushed off the walls
		return
	if raid_siege_since < 0:
		raid_siege_since = sim.tick_count
	if sim.tick_count - raid_siege_since < SIEGE_COMMIT_TICKS:
		return
	var squad_set: Dictionary = {}
	for ant_id in raid_squad_ids:
		squad_set[int(ant_id)] = true
	var objective: Vector3 = _raid_objective(target)
	for s in soldiers:
		var sid := int(s.id)
		if squad_set.has(sid) or s.task == AntState.Task.ATTACK:
			continue  # already in, or already gripping someone
		raid_squad_ids.append(sid)
		_act("order_attack_move", sid, {"position": objective, "reason": "siege"})

## THE RAID OBJECTIVE (war-balance lane): the enemy nest while its queen
## lives — break the colony at its granary door — else the living husk ant
## nearest home (THE HUNT: a queenless colony's last adults can scatter to
## far sources and never come home, so raiders camping the nest starve
## waiting; the squad hunts the stragglers instead). Deterministic pick.
func _raid_objective(target) -> Vector3:
	if not _target_queenless(target):
		return target.nest_position
	var best: AntState = null
	var best_dist: float = INF
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == target.colony_id:
			var d: float = colony.nest_position.distance_to(ant.position)
			if d < best_dist:
				best_dist = d
				best = ant
	if best != null:
		return best.position
	return target.nest_position  # nothing left to hunt: the nest it is

## A target is a husk when its queen can never lay again (the MOP-UP LAW's
## test). Observed state only — the queen body and its aliveness.
func _target_queenless(enemy_colony) -> bool:
	return enemy_colony.queen == null or not enemy_colony.queen.alive \
		or enemy_colony.queen_ant == null or not enemy_colony.queen_ant.is_alive

func _launch_raid(target, soldiers: Array) -> void:
	var total_war: bool = _target_queenless(target)
	var squad: Array = _raid_squad(soldiers, total_war)
	if squad.is_empty():
		return  # the whole army IS the guard: nobody marches this think
	var objective: Vector3 = _raid_objective(target)
	raid_active = true
	raid_target_colony_id = target.colony_id
	raid_squad_ids = []
	raid_siege_since = -1
	raid_launched_size = squad.size()
	for s in squad:
		raid_squad_ids.append(int(s.id))
	for s in squad:
		_act("order_attack_move", int(s.id), {"position": objective, "squad_size": squad.size()})

## Orders override autonomy until complete: raiders that went idle (target
## died) or drifted off the axis are re-pointed at the raid objective (the
## enemy nest, or the hunted husk ant once the queen is down). Ants already
## fighting (ATTACK) are left to their grip.
func _press_raid() -> void:
	var target = sim.colonies.get(raid_target_colony_id, null)
	if target == null:
		return
	var objective: Vector3 = _raid_objective(target)
	for ant_id in raid_squad_ids:
		var ant = sim.get_ant(ant_id)
		if ant == null or not ant.is_alive:
			continue
		var drifting: bool = ant.task == AntState.Task.IDLE
		if ant.task == AntState.Task.MOVE:
			var going: Vector3 = _target_point(ant)
			drifting = going.distance_to(objective) > 0.5
		if drifting:
			_act("order_attack_move", ant_id, {"position": objective, "reason": "press"})

## PROBE DISCIPLINE (war-balance lane): a raid squad that fell below half
## its marching strength is a failed probe — recall the survivors home and
## arm the regroup clock so the next probe marches only after
## RAID_REGROUP_TICKS. Called from the war think while the raid lives;
## _sync_squad has already pruned the fallen. A squad at exactly half or
## better keeps pressing (a 3-man probe down to 2 still fights).
func _run_probe_discipline() -> void:
	if raid_launched_size <= 0:
		return
	var alive: int = raid_squad_ids.size()
	if float(alive) < float(raid_launched_size) * RAID_ABORT_FRACTION:
		_recall_raid()
		_raid_regroup_until_tick = sim.tick_count + RAID_REGROUP_TICKS
		raid_launched_size = 0

func _recall_raid() -> void:
	for ant_id in raid_squad_ids:
		var ant = sim.get_ant(ant_id)
		if ant != null and ant.is_alive:
			_act("order_defend", ant_id, {"position": colony.nest_position, "reason": "recall"})
	raid_active = false
	raid_target_colony_id = -1
	raid_squad_ids = []
	raid_siege_since = -1
	raid_launched_size = 0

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

## On ALARM at own nest: soldiers defend (ordered onto the alarm point) and
## then HUNT — the defend order is the m3b journal law, the attack-move is
## the operative order. THE FIGHTING-DEFENSE FIX (war-balance lane, 12-13):
## the tick trace showed DEFEND soldiers never fight — Combat.should_fire
## requires task ATTACK (the threat gate's DEFEND fire branch is dead code)
## and a DEFEND ant never converts to the chase — so home guards were
## statues: one raider ground a queen down for ~500 ticks under nine
## "guards", another held a colony's alarm bell hostage for 1100 ticks
## while its whole army stood paralysed. An attack-move soldier walking the
## answer ENGAGES on its own sight (same perception as everyone — no cheat)
## and fights: chase, grip, fire. THE QUEEN LAST STAND: when the nest itself
## is BREACHED and the queen lives, the hunt point is the INTRUDER'S CELL at
## the walls (the queen is where the intruder is) — soldiers pile onto it.
## Workers keep foraging UNLESS the nest is breached — then every forager is
## recalled to hold the nest. With no alarm, workers still holding an old
## defense post stand down (the economy re-tasks them at the nest).
func _run_defense() -> void:
	var alarm_point = _home_alarm_point()  # Vector3 or null (observed, own ants)
	var queen_alive: bool = colony.queen_ant != null and colony.queen_ant.is_alive
	var breach_point: Variant = _breach_point()  # Vector3 or null (observed)
	var last_stand: bool = QUEEN_LAST_STAND and queen_alive and breach_point != null
	# Defense point: the intruder at the walls FIRST (last stand), else the
	# alarm bell's position, else nothing (HOLD).
	var defend_point = alarm_point
	var hunt_point: Variant = alarm_point
	var reason := "alarm"
	if last_stand:
		defend_point = breach_point
		hunt_point = breach_point
		reason = "last_stand"
	var candidates: Dictionary = {DefenseDecision.HOLD: DECISION_FLOOR}
	if defend_point != null:
		candidates[DefenseDecision.DEFEND_ALARM] = DEFEND_ALARM_CONFIDENCE
	var decision: int = _decide(Bucket.DEFENSE, candidates, DefenseDecision.HOLD)
	if decision == DefenseDecision.DEFEND_ALARM:
		for s in _living_caste(AntState.Caste.SOLDIER):
			if s.task == AntState.Task.ATTACK:
				continue  # already gripping the threat — leave the fight alone
			# THE JOURNALED ANSWER (m3b law): the defend order onto the point.
			var post_radius: float = QUEEN_GUARD_POST_RADIUS if last_stand else Combat.DEFEND_NEST_RADIUS
			if _needs_defense_order(s, defend_point, post_radius):
				_act("order_defend", int(s.id), {"position": defend_point, "reason": reason})
			# THE OPERATIVE ORDER (fighting-defense fix): attack-move onto the
			# threat so the soldier ENGAGES and fights on its own sight. The
			# reason cites the law that ordered it (the last stand cites
			# itself; a plain alarm answer hunts under "hunt"). An ant already
			# marching this exact hunt is left alone (no spam).
			if _needs_hunt_order(s, hunt_point):
				_act("order_attack_move", int(s.id), {
					"position": hunt_point,
					"reason": "last_stand" if last_stand else "hunt",
				})
		if breach_point != null:
			for w in _living_caste(AntState.Caste.WORKER):
				if w.task == AntState.Task.FORAGE:
					_act("order_defend", int(w.id), {"position": colony.nest_position, "reason": "breach"})
	else:
		if _home_alarm_point() == null:
			for w in _living_caste(AntState.Caste.WORKER):
				if w.task == AntState.Task.DEFEND and not w.alarmed:
					_act("order_move", int(w.id), {"position": colony.nest_position, "reason": "stand_down"})

## Whether this soldier still needs the attack-move hunt onto `point`:
## anything not already gripping (ATTACK) and not already marching the same
## hunt (MOVE to within 0.5 m of it) is re-pointed. A DEFEND ant is ALWAYS
## re-pointed — under the current fire law a DEFEND ant cannot fight, so
## holding a defend post is holding a statue post.
func _needs_hunt_order(soldier, point: Vector3) -> bool:
	if soldier.task == AntState.Task.MOVE and soldier.target is Vector3:
		return _target_point(soldier).distance_to(point) > 0.5
	if soldier.task == AntState.Task.ATTACK:
		return false
	return true

## The intruder at the walls: the enemy ant nearest the nest inside the
## breach radius (deterministic: nearest wins, id order breaks ties), or
## null when the nest is not breached. Observed state only.
func _breach_point():  # Variant: Vector3 or null
	var best: AntState = null
	var best_dist: float = INF
	for ant in sim.ants.values():
		if not ant.is_alive or ant.colony_id == colony.colony_id:
			continue
		var d: float = ant.position.distance_to(colony.nest_position)
		if d <= Combat.DEFEND_NEST_RADIUS and d < best_dist:
			best_dist = d
			best = ant
	if best != null:
		return best.position
	return null

## Whether this soldier still needs a defense order onto `point`.
## `post_radius` is the tolerance: an ant already holding a post within the
## radius of `point` is left alone (no re-order spam). The last stand calls
## with the tight QUEEN_GUARD_POST_RADIUS — concentration is the whole law.
func _needs_defense_order(soldier, point: Vector3, post_radius: float = Combat.DEFEND_NEST_RADIUS) -> bool:
	if soldier.task == AntState.Task.ATTACK:
		return false  # already fighting — leave the grip alone
	if soldier.task == AntState.Task.DEFEND:
		return _target_point(soldier).distance_to(point) > post_radius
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
