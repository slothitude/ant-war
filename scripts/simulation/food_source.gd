extends RefCounted
class_name FoodSource

## FoodSource — a world food entity with a quantity (M2)
## Simple data entity: seeds / nectar / carrion. No visuals here — the
## presentation layer projects it. Foragers deplete it via take().

var id: int = 0
var kind: String = "seed"
var position: Vector3 = Vector3.ZERO
var amount: float = 0.0
var depleted: bool = false

func _init(p_id: int = 0, p_position: Vector3 = Vector3.ZERO, p_amount: float = 0.0, p_kind: String = "seed") -> void:
	id = p_id
	position = p_position
	amount = maxf(p_amount, 0.0)
	kind = p_kind

## Take up to request from the source. Returns what was actually taken.
func take(request: float) -> float:
	if depleted or request <= 0.0:
		return 0.0
	var taken: float = minf(request, amount)
	amount -= taken
	if amount <= 0.0001:
		amount = 0.0
		depleted = true
	return taken

func is_usable() -> bool:
	return not depleted and amount > 0.0
