extends RefCounted
class_name Queen

## Queen — the egg layer (M2)
## Lay rate: 1 egg / 8 s by default, gated by (food >= egg cost) AND
## (brood capacity available). Caste is chosen at laying (worker default).
##
## The queen gate runs the house closed-enum decision law (design doc 3.4,
## that_guy grammar): candidates built from observed world state only,
## score = confidence, sub-floor keeps the previous decision (never WAIT->LAY
## on a coin flip — LAY must strictly beat WAIT's floor).

enum QueenDecision {
	WAIT = 0,
	LAY = 1,
}

const DECISION_FLOOR: float = 0.0  # sub-floor: below/at this, keep previous

var lay_interval: float = 8.0       # design: 1 egg / 8 s (tests may override)
var lay_timer: float = 0.0
var alive: bool = true
var total_eggs_laid: int = 0
var last_decision: int = QueenDecision.WAIT
var last_confidence: float = 0.0

func _init(p_lay_interval: float = 8.0) -> void:
	lay_interval = p_lay_interval

## Closed-enum candidates from observed state only.
## Returns {decision: score}; empty candidates keep previous (sub-floor law).
func build_candidates(colony) -> Dictionary:
	var candidates: Dictionary = {}
	# WAIT is the floor candidate — always available, scores 0.
	candidates[QueenDecision.WAIT] = DECISION_FLOOR
	if not alive or colony == null:
		return candidates
	var cost: float = colony.egg_cost(colony.default_caste)
	# Observed state gates: granary can pay AND a brood slot is free.
	var food_ok: bool = colony.granary.has_at_least(cost)
	var capacity_ok: bool = colony.brood_count() < colony.brood_capacity
	if food_ok and capacity_ok:
		# Confidence scales with surplus so the queen lays steadily but
		# never gambles a laying she cannot pay for.
		candidates[QueenDecision.LAY] = clampf(colony.granary.food / maxf(cost, 1.0), 1.0, 2.0)
	return candidates

func decide(colony) -> int:
	var candidates := build_candidates(colony)
	var best: int = QueenDecision.WAIT
	var best_score: float = DECISION_FLOOR  # sub-floor keeps WAIT
	for decision in candidates:
		var score: float = candidates[decision]
		if score > best_score:  # strict > : ties keep the previous (WAIT)
			best = decision
			best_score = score
	last_decision = best
	last_confidence = best_score
	return best

## One queen tick. Returns the laid Brood (or null). The caller (Colony)
## performs the debit + registration — the queen only decides and times.
func tick(delta: float, colony):
	if not alive or colony == null:
		return null
	lay_timer += delta
	if lay_timer < lay_interval:
		return null
	var decision: int = decide(colony)
	if decision != QueenDecision.LAY:
		return null
	lay_timer = 0.0  # consume the interval only on a committed lay
	var caste: int = colony.consume_pending_caste()
	var brood = colony.lay_egg(caste)
	if brood != null:
		total_eggs_laid += 1
	return brood
