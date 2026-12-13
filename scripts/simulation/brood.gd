extends RefCounted
class_name Brood

## Brood — one individual going egg -> larva -> pupa -> adult (M2)
## Pure data. Durations are config values held by the Colony so tests can
## override them (the lifecycle itself always runs on real ticks).
## Costs (design doc section 2): worker 12 food, soldier x3 = 36.
## Larva feeding: 4 food / 10 s; an unfed window starves it to death.

enum Stage {
	EGG = 0,
	LARVA = 1,
	PUPA = 2,
}

var id: int = 0
var colony_id: int = 0
var caste: int = AntState.Caste.WORKER  # chosen at laying, held through to adult
var species: int = AntState.Species.FIRE
var stage: int = Stage.EGG
var stage_age: float = 0.0
var paid_food: float = 0.0  # egg cost actually debited from the granary at laying
var hunger: float = 0.0     # unfed food demand accumulated this window (larva only)
var fed_total: float = 0.0  # food this larva has actually eaten
var alive: bool = true
var starved: bool = false
var laid_at_tick: int = 0

# THE NURSER ACCELERATION HOOK (nurse lane): a larva a nurser TENDS grows the
# nurse law's acceleration fold — cared-for brood thrives (the vault is a
# living organism; the nurse is its heartbeat). `tended` is the per-tick book:
# AntSimulation resets it every tick, its nurse law sets it when the claimed
# larva is tended within reach, and tend_tick() books the extra growth ON TOP
# of Colony.tick_brood's base delta — the M2 lifecycle and the 4-food/window
# feeding law are untouched (a tended larva only runs its larva stage in half
# the wall-clock, eating the same per-second).
var tended: bool = false

## Book one tick of nurser tending. `base_delta` is the colony's tick delta
## (the base share tick_brood adds separately); `accel` is the nurse law's
## fold (AntSimulation.NURSE_ACCEL). Only a LIVING LARVA grows — eggs and
## pupae are watched, not hurried (design 3.2: tending accelerates larval
## growth). The maturity check stays where the M2 laws pinned it: inside
## Colony.tick_brood's own stage-age comparison.
func tend_tick(base_delta: float, accel: float) -> void:
	tended = true
	if not alive or stage != Stage.LARVA:
		return
	stage_age += base_delta * maxf(accel - 1.0, 0.0)

func _init(p_id: int, p_colony_id: int, p_caste: int = AntState.Caste.WORKER, p_species: int = AntState.Species.FIRE, p_paid: float = 0.0, p_tick: int = 0) -> void:
	id = p_id
	colony_id = p_colony_id
	caste = p_caste
	species = p_species
	paid_food = p_paid
	laid_at_tick = p_tick

func advance_stage() -> void:
	stage_age = 0.0
	match stage:
		Stage.EGG:
			stage = Stage.LARVA
		Stage.LARVA:
			stage = Stage.PUPA
			hunger = 0.0
		Stage.PUPA:
			stage = Stage.EGG  # replaced by adult spawn; kept harmless
		_:
			stage = Stage.EGG

func kill_starved() -> void:
	alive = false
	starved = true

func stage_name() -> String:
	match stage:
		Stage.EGG: return "egg"
		Stage.LARVA: return "larva"
		Stage.PUPA: return "pupa"
	return "unknown"
