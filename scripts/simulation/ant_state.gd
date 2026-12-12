extends RefCounted
class_name AntState

## Ant State — Individual ant data container
## Part of the SIMULATION system
## Pure data, no Godot node dependencies — runs headless

enum Species {
	FIRE = 0,
	CARPENTER = 1,
	LEAF_CUTTER = 2,
	ARMY = 3
}

enum Caste {
	WORKER = 0,
	SOLDIER = 1,
	QUEEN = 2,
	MALE = 3,
	SCOUT = 4   # the chem radar's eyes — appended LAST (enum order is load-bearing)
}

enum Task {
	IDLE = 0,
	MOVE = 1,
	FORAGE = 2,
	BUILD = 3,
	ATTACK = 4,
	DEFEND = 5,
	NURSE = 6,
	DIG = 7
}

## Forage sub-states — a closed enum (house decision law: typed choices over
## deterministically built candidates; sub-floor keeps the previous phase).
enum ForagePhase {
	SEEK_SOURCE = 0,   # candidates = known food sources, pick nearest
	COLLECT = 1,       # take up to carry capacity from the source
	RETURN = 2,        # carry home to the nest granary
	DEPOSIT = 3,       # pour the load into the granary
}

var id: int = 0
var species: Species = Species.FIRE
var caste: Caste = Caste.WORKER
var position: Vector3 = Vector3.ZERO
var rotation: Quaternion = Quaternion.IDENTITY
var velocity: Vector3 = Vector3.ZERO
var health: float = 100.0
var max_health: float = 100.0
var stamina: float = 100.0
var max_stamina: float = 100.0
var task: Task = Task.IDLE
var target: Variant = null  # Vector3 position or entity ID (int)
var speed: float = 2.0
var max_speed: float = 3.0
var acceleration: float = 8.0
var deceleration: float = 12.0
var behaviour_state: String = "idle"
var perception_range: float = 5.0
var attack_range: float = 0.8
var is_alive: bool = true
var age: float = 0.0
var carry_load: Variant = null  # Resource reference
var carry_capacity: float = 1.0
var last_damage_time: float = 0.0
var colony_id: int = 0

# Economy / forage fields (M2)
var forage_phase: int = ForagePhase.SEEK_SOURCE
var carry_food: float = 0.0          # food carried home (float, not carry_load resource)
var food_source_id: int = -1         # the source this forager is working (closed-enum pick)
var nest_position: Vector3 = Vector3.ZERO  # colony nest / granary door
var paid_food: float = -1.0          # egg cost debited for this ant; -1 = not colony-spawned (founder)
var from_brood: bool = false         # true only if this adult matured from paid brood

# Combat fields (M3) — data only; the decision law lives in Combat
var grip_partner_id: int = -1        # grip pair: BOTH entries set while the soldier holds the lock
var alarmed: bool = false            # received an ALARM broadcast (combat lays ALARM, 12 m)
var alarm_position: Vector3 = Vector3.ZERO  # where the alarm came from (defenders face it)
var alarm_gate_due_tick: int = -1    # alarmed allies re-run the threat gate soon (staggered)
var alarm_memory_until_tick: int = -1
var last_threat_decision: int = -1   # Combat.ThreatDecision of the last won gate run (-1 = none yet)
var last_threat_confidence: float = 0.0
var last_threat_candidates: Dictionary = {}  # M3 law: the decision cites its candidates
var ranged_cooldown_tick: int = -1
## Alarm suspension (M3): the order an ALARM broadcast put on hold. The alarm
## memory (ALARM_MEMORY_TICKS) IS the documented hold; when it expires the ant
## stands down and resumes exactly this (task + target + forage sub-phase).
## -1 held task = nothing suspended: an ant already on ATTACK/DEFEND when the
## alarm hit kept its own order, so the expiry must never touch it.
var alarm_held_task: int = -1
var alarm_held_target: Variant = null  # Vector3 position or entity ID (int), as held
var alarm_held_forage_phase: int = -1  # ForagePhase mid-loop (only when the held task is FORAGE)
var alarm_hold_until_tick: int = -1    # when this defense hold ends (independent of the alarm bell)
## Presentation hook: the tick this ant last FIRED (set by the sim in
## _try_fire). AntVisual reads it to play the recoil shock.
var last_shot_tick: int = -1   # next tick this ant may fire again (RANGED; -1 = ready/never fired)

# Species-specific base stats
static var SPECIES_STATS: Dictionary = {
	Species.FIRE: {
		"max_health": 80.0,
		"max_speed": 4.0,
		"carry_capacity": 0.8,
		"attack_damage": 8.0,
		"perception_range": 6.0
	},
	Species.CARPENTER: {
		"max_health": 120.0,
		"max_speed": 2.5,
		"carry_capacity": 1.5,
		"attack_damage": 12.0,
		"perception_range": 5.0
	},
	Species.LEAF_CUTTER: {
		"max_health": 90.0,
		"max_speed": 3.0,
		"carry_capacity": 2.0,
		"attack_damage": 6.0,
		"perception_range": 4.0
	},
	Species.ARMY: {
		"max_health": 70.0,
		"max_speed": 5.0,
		"carry_capacity": 0.5,
		"attack_damage": 15.0,
		"perception_range": 7.0
	}
}

# Caste multipliers
static var CASTE_MULTIPLIERS: Dictionary = {
	Caste.WORKER: {"health": 1.0, "speed": 1.0, "damage": 1.0, "carry": 1.0},
	Caste.SOLDIER: {"health": 2.0, "speed": 0.8, "damage": 2.0, "carry": 0.5},
	Caste.QUEEN: {"health": 10.0, "speed": 0.3, "damage": 0.5, "carry": 0.0},
	Caste.MALE: {"health": 0.5, "speed": 1.5, "damage": 0.2, "carry": 0.0},
	# SCOUT (chem radar P1): a fast, light body — its "good vision" lives in
	# Combat.SCOUT_SIGHT_MULT (radar sight), not in these stats.
	Caste.SCOUT: {"health": 1.0, "speed": 1.2, "damage": 0.5, "carry": 0.5}
}

func _init(p_id: int = 0, p_species: Species = Species.FIRE, p_caste: Caste = Caste.WORKER, p_position: Vector3 = Vector3.ZERO, p_colony_id: int = 0) -> void:
	id = p_id
	species = p_species
	caste = p_caste
	position = p_position
	colony_id = p_colony_id
	_apply_species_caste_stats()

func _apply_species_caste_stats() -> void:
	var s_stats = SPECIES_STATS[species]
	var c_mult = CASTE_MULTIPLIERS[caste]
	
	max_health = s_stats["max_health"] * c_mult["health"]
	health = max_health
	max_speed = s_stats["max_speed"] * c_mult["speed"]
	speed = max_speed
	acceleration = max_speed * 3.0
	deceleration = max_speed * 5.0
	carry_capacity = s_stats["carry_capacity"] * c_mult["carry"]
	attack_range = 0.8 * (1.5 if caste == Caste.SOLDIER else 1.0)
	perception_range = s_stats["perception_range"]
	max_stamina = 100.0 * c_mult["health"]
	stamina = max_stamina

func take_damage(amount: float, attacker_id: int = -1) -> bool:
	if not is_alive:
		return false
	health -= amount
	last_damage_time = 0.0  # Will be set by simulation tick time
	if health <= 0.0:
		health = 0.0
		die()
		return true
	return false

func die() -> void:
	is_alive = false
	task = Task.IDLE
	target = null
	velocity = Vector3.ZERO
	speed = 0.0

func heal(amount: float) -> void:
	if not is_alive:
		return
	health = min(health + amount, max_health)

func set_task(p_task: Task, p_target: Variant = null) -> bool:
	if not is_alive:
		return false
	task = p_task
	target = p_target
	behaviour_state = _task_to_string(p_task)
	return true

func _task_to_string(t: Task) -> String:
	match t:
		Task.IDLE: return "idle"
		Task.MOVE: return "move"
		Task.FORAGE: return "forage"
		Task.BUILD: return "build"
		Task.ATTACK: return "attack"
		Task.DEFEND: return "defend"
		Task.NURSE: return "nurse"
		Task.DIG: return "dig"
	return "unknown"

func can_receive_order() -> bool:
	return is_alive and task != Task.IDLE

func distance_to(point: Vector3) -> float:
	return position.distance_to(point)

func distance_to_ant(other: AntState) -> float:
	return position.distance_to(other.position)

func is_in_attack_range(other: AntState) -> bool:
	return position.distance_to(other.position) <= attack_range + 0.5

func get_attack_damage() -> float:
	var s_stats = SPECIES_STATS[species]
	var c_mult = CASTE_MULTIPLIERS[caste]
	return s_stats["attack_damage"] * c_mult["damage"]

## Damage dealt per tick: base x species x caste (SPECIES_STATS/CASTE_MULTIPLIERS)
## scaled by the sim's per-second combat rate. M3 helper (damage-per-hit style).
func damage_per_tick(delta: float, rate: float = 2.0) -> float:
	return get_attack_damage() * delta * rate

## Grip: a soldier's lock is a flag PAIR — both ants read as gripped (M3).
func is_gripped() -> bool:
	return grip_partner_id >= 0

func duplicate() -> AntState:
	var new_ant = AntState.new(id, species, caste, position, colony_id)
	new_ant.health = health
	new_ant.stamina = stamina
	new_ant.task = task
	new_ant.target = target
	new_ant.velocity = velocity
	new_ant.rotation = rotation
	new_ant.behaviour_state = behaviour_state
	new_ant.is_alive = is_alive
	new_ant.age = age
	new_ant.carry_load = carry_load
	new_ant.last_damage_time = last_damage_time
	new_ant.forage_phase = forage_phase
	new_ant.carry_food = carry_food
	new_ant.food_source_id = food_source_id
	new_ant.nest_position = nest_position
	new_ant.paid_food = paid_food
	new_ant.from_brood = from_brood
	new_ant.grip_partner_id = grip_partner_id
	new_ant.alarmed = alarmed
	new_ant.alarm_position = alarm_position
	new_ant.alarm_gate_due_tick = alarm_gate_due_tick
	new_ant.alarm_memory_until_tick = alarm_memory_until_tick
	new_ant.last_threat_decision = last_threat_decision
	new_ant.last_threat_confidence = last_threat_confidence
	new_ant.last_threat_candidates = last_threat_candidates.duplicate()
	new_ant.alarm_held_task = alarm_held_task
	new_ant.alarm_held_target = alarm_held_target
	new_ant.alarm_held_forage_phase = alarm_held_forage_phase
	new_ant.alarm_hold_until_tick = alarm_hold_until_tick
	return new_ant