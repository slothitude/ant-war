extends RefCounted
class_name Granary

## Granary — the colony's single food currency store (M2)
## Pure data, no Godot node dependencies — runs headless.
## Every withdrawal is ledgered under a purpose tag so the M2 audit
## can prove granary debits == what the brood actually consumed.

var capacity: float = 200.0
var food: float = 0.0

# Ledger (cumulative)
var total_deposited: float = 0.0
var total_withdrawn: float = 0.0
var withdrawn_by_purpose: Dictionary = {}  # String purpose -> float

func _init(p_capacity: float = 200.0, p_food: float = 0.0) -> void:
	capacity = p_capacity
	food = clampf(p_food, 0.0, capacity)

## Deposit food. Returns the amount actually stored (clamped at capacity).
func deposit(amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	var accepted: float = minf(amount, capacity - food)
	food += accepted
	total_deposited += accepted
	return accepted

## Withdraw food. Returns the amount actually taken (never more than stored).
func withdraw(amount: float, purpose: String = "unspecified") -> float:
	if amount <= 0.0:
		return 0.0
	var taken: float = minf(amount, food)
	food -= taken
	total_withdrawn += taken
	withdrawn_by_purpose[purpose] = withdrawn_by_purpose.get(purpose, 0.0) + taken
	return taken

func has_at_least(amount: float) -> bool:
	return food >= amount

func free_space() -> float:
	return capacity - food

## The ledger must always reconcile: every withdrawn unit is tagged.
func ledger_reconciles(tolerance: float = 0.001) -> bool:
	var tagged: float = 0.0
	for purpose in withdrawn_by_purpose:
		tagged += withdrawn_by_purpose[purpose]
	return absf(tagged - total_withdrawn) <= tolerance
