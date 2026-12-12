extends RefCounted
class_name Projectile

## Projectile (TANK-SIM lane) — one soldier's ranged shot: the "ants are
## tanks, soldiers get GUNS" upgrade. Pure math: no physics engine, no RNG,
## no Godot node dependencies — runs headless and deterministic.
##
## Flight law: a STRAIGHT-LINE shot at the threat's CURRENT position (no
## homing) advanced at the sim's PROJECTILE_SPEED for every second of the
## 20 Hz tick. A hit is a pure distance test against the target's live
## AntState; the damage itself lands through the SAME take_damage path the
## melee grind uses (see AntSimulation._tick_projectiles), so death, carrion
## and kill counting flow identically to a melee kill.
##
## Constants split: the projectile's own physics (hit radius, TTL) live here;
## the fire-decision constants (RANGED_RANGE, PROJECTILE_SPEED,
## PROJECTILE_DAMAGE, FIRE_COOLDOWN_TICKS) live in Combat next to the
## fire-decision helper (Combat.should_fire).

const PROJECTILE_HIT_RADIUS: float = 0.35  # hit when within this of the target
const PROJECTILE_TTL_TICKS: int = 40       # flies at most 40 ticks, then dies (TTL)

var id: int = 0
var shooter_id: int = -1
var target_id: int = -1
var colony_id: int = 0
var position: Vector3 = Vector3.ZERO
var velocity: Vector3 = Vector3.ZERO
var damage: float = 0.0
var ttl_ticks: int = PROJECTILE_TTL_TICKS
var alive: bool = true

func _init(p_id: int = 0, p_shooter_id: int = -1, p_target_id: int = -1, p_colony_id: int = 0, p_position: Vector3 = Vector3.ZERO, p_velocity: Vector3 = Vector3.ZERO, p_damage: float = 0.0, p_ttl_ticks: int = PROJECTILE_TTL_TICKS) -> void:
	id = p_id
	shooter_id = p_shooter_id
	target_id = p_target_id
	colony_id = p_colony_id
	position = p_position
	velocity = p_velocity
	damage = p_damage
	ttl_ticks = p_ttl_ticks

## Advance one sim tick: straight-line flight + TTL decay. `alive` flips
## false on expiry; the sim frees expired shots from its array.
func tick(delta: float) -> void:
	if not alive:
		return
	position += velocity * delta
	ttl_ticks -= 1
	if ttl_ticks <= 0:
		alive = false

## Hit test against the target's live AntState: the target must still be
## alive and the projectile within PROJECTILE_HIT_RADIUS of it. Pure
## distance math — no physics engine, no dice.
func has_hit(target: AntState) -> bool:
	if target == null or not target.is_alive:
		return false
	return position.distance_to(target.position) <= PROJECTILE_HIT_RADIUS
