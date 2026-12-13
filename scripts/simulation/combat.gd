extends RefCounted
class_name Combat

## Combat — threat perception, the closed-enum threat gate, grip + carrion (M3)
## Pure data + decision law. No Godot node dependencies — runs headless.
##
## Design doc 3.2 combat + 3.4 threat gate:
##   "engagement when threat within 1.2 m; damage per tick with species/caste
##    multipliers; grip: soldier locks target (both lose speed); retreat when
##    health < 25% unless panic-immune or defending nest."
##   "combat lays ALARM (range 12 m)"
## M3 law: every decision cites its candidates and confidence; sub-floor keeps
## the previous task (never re-task on a coin flip).
##
## Candidate/scoring table (all built from OBSERVED state only):
##   IGNORE  : always present (floor)                       -> 0.0
##   RETREAT : threat seen AND health < 25% AND species not
##             ARMY (panic-immune) AND not defending nest   -> 3.0 + (1 - health_fraction)
##   ENGAGE  : threat seen                                  -> 1.0 + caste engage bias
##                                                        + species engage bias
##                                                        + 0.5 x health_fraction
##   ALARM   : threat seen                                  -> 0.8 + caste alarm bias
## The highest score wins; nothing above the floor keeps the previous task.

enum ThreatDecision {
	IGNORE = 0,
	ENGAGE = 1,
	RETREAT = 2,
	ALARM = 3,
}

const DECISION_NAMES: Dictionary = {
	ThreatDecision.IGNORE: "ignore",
	ThreatDecision.ENGAGE: "engage",
	ThreatDecision.RETREAT: "retreat",
	ThreatDecision.ALARM: "alarm",
}

const DECISION_FLOOR: float = 0.0  # sub-floor: at/below this, keep the previous task

# Design doc 3.2 / 3.4 constants
const ENGAGE_RANGE: float = 1.2              # threat within 1.2 m triggers the gate
const ALARM_RADIUS: float = 12.0             # combat lays ALARM, range 12 m
const RETREAT_HEALTH_FRACTION: float = 0.25  # retreat when health < 25%
const DEFEND_NEST_RADIUS: float = 5.0        # "defending nest" = on DEFEND near home
const GRIP_SPEED_FACTOR: float = 0.25        # gripped pair: both lose speed (25% left)
const GRIP_BREAK_SLACK: float = 0.3          # grip holds while target stays in range + slack
const THREAT_GATE_INTERVAL_TICKS: int = 5    # staggered gate: every 5th tick per ant
const ALARM_MEMORY_TICKS: int = 40           # an alarmed ally holds the defense ~2 s

# RANGED (TANK-SIM lane): soldiers get GUNS. A SOLDIER on ATTACK fires a
# straight-line projectile at a threat inside RANGED_RANGE but beyond melee
# attack_range (grip range); workers/queen never fire. Constants-not-magic.
#
# Damage balance vs the melee grind (the TTK reference):
#   grind = get_attack_damage() x delta(0.05 s) x COMBAT_DAMAGE_RATE(2.0):
#     FIRE soldier = 8.0 base x 2.0 caste x 0.05 x 2.0 = 1.6 dmg/tick
#     (32 DPS while gripped) -> an 80 hp FIRE worker dies in 50 ticks (2.5 s).
#   ranged = PROJECTILE_DAMAGE 4.0 every FIRE_COOLDOWN_TICKS 12
#     = 0.33 dmg/tick (~6.7 DPS) -> 80 hp by rifle alone needs 20 shots
#     = 240 ticks (12 s), ~4.8x slower than the grind. Deliberate: ranged is
#     the APPROACH softener — closing the 6 m gap yields ~3-5 shots
#     (12-20 dmg) before contact, then the grind finishes. Range buys the
#     opening third of the TTK; close range stays melee's job.
const RANGED_RANGE: float = 6.0
const PROJECTILE_SPEED: float = 12.0
const PROJECTILE_DAMAGE: float = 4.0
const FIRE_COOLDOWN_TICKS: int = 12

# SCOUT (chem radar P1): the scout caste polls at RANGED_RANGE x SCOUT_SIGHT_MULT
# = 18 m — "good vision". Sight only: fire control is untouched (the scout never
# fires; should_fire still requires a SOLDIER, canon law).
const SCOUT_SIGHT_MULT: float = 3.0

# Carrion — corpses become food (design 3.2 life cycle); amounts by caste
const CARRION_WORKER: float = 6.0
const CARRION_SOLDIER: float = 10.0
const CARRION_QUEEN: float = 40.0
const CARRION_MALE: float = 6.0  # no doc value; worker-class corpse

# Confidence biases — read off the ant's own identity (observed state, not dice)
const ENGAGE_BIAS: Dictionary = {
	AntState.Caste.WORKER: 0.0,
	AntState.Caste.SOLDIER: 1.5,
	AntState.Caste.QUEEN: -10.0,  # the queen never duels: she alarms or retreats
	AntState.Caste.MALE: -0.5,
	AntState.Caste.SCOUT: -0.5,   # the scout is the radar, not a duelist
}
const ALARM_BIAS: Dictionary = {
	AntState.Caste.WORKER: 1.0,  # workers call the colony in rather than duel
	AntState.Caste.SOLDIER: 0.0,
	AntState.Caste.QUEEN: 0.5,
	AntState.Caste.MALE: 1.0,
	AntState.Caste.SCOUT: 1.5,   # the scout's job is to call the colony in
}
const SPECIES_ENGAGE_BIAS: Dictionary = {
	AntState.Species.FIRE: 0.2,        # swarm aggression (design sec 2 trait)
	AntState.Species.CARPENTER: 0.0,
	AntState.Species.LEAF_CUTTER: -0.2,
	AntState.Species.ARMY: 1.0,        # campaign aggression (design sec 2 trait)
}

static func decision_name(decision: int) -> String:
	return DECISION_NAMES.get(decision, "unknown")

## Carrion food value of a corpse, by caste (constants above).
static func carrion_amount(caste: int) -> float:
	match caste:
		AntState.Caste.SOLDIER:
			return CARRION_SOLDIER
		AntState.Caste.QUEEN:
			return CARRION_QUEEN
		AntState.Caste.MALE:
			return CARRION_MALE
		_:
			return CARRION_WORKER

## ARMY species is panic-immune (design sec 2: "Raid ... panic immunity").
static func is_panic_immune(ant: AntState) -> bool:
	return ant.species == AntState.Species.ARMY

## "Defending nest": holding a DEFEND post at home — such an ant never flees.
static func is_defending_nest(ant: AntState) -> bool:
	return ant.task == AntState.Task.DEFEND \
		and ant.position.distance_to(ant.nest_position) <= DEFEND_NEST_RADIUS

## Closed-enum candidates built from observed state only (see table above).
## `threat` may be null — then only the floor candidate exists.
static func build_threat_candidates(ant: AntState, threat: AntState) -> Dictionary:
	var candidates: Dictionary = {}
	# Floor candidate: always available, scores the floor (sub-floor keeps task).
	candidates[ThreatDecision.IGNORE] = DECISION_FLOOR
	if threat == null:
		return candidates  # no threat observed -> nothing to score
	var health_fraction: float = ant.health / maxf(ant.max_health, 0.001)
	# RETREAT: wounded flight — not built for panic-immune or nest defenders.
	if health_fraction < RETREAT_HEALTH_FRACTION \
			and not is_panic_immune(ant) \
			and not is_defending_nest(ant):
		candidates[ThreatDecision.RETREAT] = 3.0 + (1.0 - health_fraction)
	# ENGAGE: fight confidence from caste/species identity + current health.
	candidates[ThreatDecision.ENGAGE] = 1.0 \
		+ float(ENGAGE_BIAS[ant.caste]) \
		+ float(SPECIES_ENGAGE_BIAS[ant.species]) \
		+ health_fraction * 0.5
	# ALARM: call the colony in (the worker's answer to a raider).
	candidates[ThreatDecision.ALARM] = 0.8 + float(ALARM_BIAS[ant.caste])
	return candidates

## Run the threat gate for one ant. Records candidates + confidence on the ant
## (M3 law: every decision cites its candidates and confidence). Returns the
## winning decision, or IGNORE when nothing beat the floor (sub-floor keeps
## the previous task; the last standing decision stays cited).
static func decide_threat(ant: AntState, threat: AntState) -> int:
	var candidates := build_threat_candidates(ant, threat)
	var best: int = -1
	var best_score: float = DECISION_FLOOR
	for decision in candidates:
		var score: float = candidates[decision]
		if score > best_score:  # strict > : ties and sub-floor keep the previous task
			best = decision
			best_score = score
	ant.last_threat_candidates = candidates
	if best >= 0:
		ant.last_threat_decision = best
		ant.last_threat_confidence = best_score
	else:
		ant.last_threat_confidence = DECISION_FLOOR
	return best if best >= 0 else ThreatDecision.IGNORE

## The fire decision (TANK-SIM lane): only a SOLDIER on ATTACK fires, only at
## a threat inside RANGED_RANGE but beyond melee attack_range (grip range is
## the grind's), and only with a cool barrel (per-ant cooldown tick). Built
## from OBSERVED state + named consts only — no RNG (determinism law). The
## sim calls this from its ATTACK approach; the helper owns the law, the sim
## only executes it.
static func should_fire(ant: AntState, target_dist: float, tick_count: int) -> bool:
	if ant.caste != AntState.Caste.SOLDIER:
		return false  # workers/queen never fire (owner law: soldiers get GUNS)
	# TANK LAW (defend-and-fire): DEFEND soldiers hold the post and SHOOT —
	# the old ATTACK-only gate made the threat gate's _try_fire dead code
	# for defenders, so holding ants were statues (named past bug).
	if ant.task != AntState.Task.ATTACK and ant.task != AntState.Task.DEFEND:
		return false
	if target_dist > RANGED_RANGE:
		return false  # beyond rifle range: keep closing
	if target_dist <= ant.attack_range:
		return false  # grip range: the melee grind owns it
	if ant.ranged_cooldown_tick >= 0 and tick_count < ant.ranged_cooldown_tick:
		return false  # barrel still hot
	return true
