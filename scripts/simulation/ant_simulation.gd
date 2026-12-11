extends Node
class_name AntSimulation
signal ant_spawned(ant: AntState)
signal ant_died(ant_id: int)
signal ant_moved(ant_id: int, new_position: Vector3)
signal ant_task_changed(ant_id: int, new_task: int)

## Ant Simulation — Headless simulation kernel
## Part of the SIMULATION system
## Runs at fixed 20 Hz, independent of render frame rate

@export var tick_rate: float = 20.0
@export var max_ants: int = 10000
@export var spatial_grid_cell_size: float = 2.0

var ants: Dictionary = {}
var next_id: int = 1
var accumulated_time: float = 0.0
var tick_count: int = 0
var spatial_grid: Dictionary = {}
var world_bounds: Rect2 = Rect2(-100, -100, 200, 200)
var simulation_time: float = 0.0

# M2 economy registries
var colonies: Dictionary = {}        # colony_id -> Colony
var food_sources: Dictionary = {}    # source_id -> FoodSource
var next_colony_id: int = 1
var next_food_source_id: int = 1

# Staggered thinking: only 1/N ants think per tick
var think_stagger: int = 20
var think_counter: int = 0

func _ready() -> void:
	# Pre-allocate for performance
	pass

func _physics_process(delta: float) -> void:
	accumulated_time += delta
	var tick_time = 1.0 / tick_rate
	
	while accumulated_time >= tick_time:
		_simulation_tick(tick_time)
		accumulated_time -= tick_time
		tick_count += 1
		simulation_time += tick_time

func _simulation_tick(delta: float) -> void:
	# Clear spatial grid
	spatial_grid.clear()
	
	# Rebuild spatial grid
	for ant in ants.values():
		if ant.is_alive:
			var cell = _world_to_grid(ant.position)
			if not spatial_grid.has(cell):
				spatial_grid[cell] = []
			spatial_grid[cell].append(ant.id)
	
	# Update ants
	think_counter = (think_counter + 1) % think_stagger
	
	for ant in ants.values():
		if not ant.is_alive:
			continue
		
		# Age
		ant.age += delta
		
		# Stamina regeneration
		ant.stamina = min(ant.stamina + delta * 10.0, ant.max_stamina)
		
		# Task execution
		_execute_task(ant, delta)
		
		# Physics integration
		_integrate_movement(ant, delta)
		
		# Clamp to world bounds
		_clamp_to_bounds(ant)

	# Colony economy: queen gate + brood lifecycle, one real tick each (M2)
	for colony in colonies.values():
		if colony.queen != null:
			colony.queen.tick(delta, colony)
		colony.tick_brood(delta, self)

func _execute_task(ant: AntState, delta: float) -> void:
	match ant.task:
		AntState.Task.MOVE:
			_task_move(ant, delta)
		AntState.Task.FORAGE:
			_task_forage(ant, delta)
		AntState.Task.ATTACK:
			_task_attack(ant, delta)
		AntState.Task.DEFEND:
			_task_defend(ant, delta)
		AntState.Task.NURSE:
			_task_nurse(ant, delta)
		AntState.Task.BUILD:
			_task_build(ant, delta)
		AntState.Task.DIG:
			_task_dig(ant, delta)
		_:
			# IDLE - no action
			if ant.velocity.length() > 0.01:
				ant.velocity = ant.velocity.move_toward(Vector3.ZERO, ant.deceleration * delta)

func _task_move(ant: AntState, delta: float) -> void:
	if ant.target is Vector3:
		var target_pos: Vector3 = ant.target
		var to_target = target_pos - ant.position
		to_target.y = 0
		var dist = to_target.length()
		
		if dist < 0.1:
			# Arrived
			ant.velocity = Vector3.ZERO
			ant.task = AntState.Task.IDLE
			ant.behaviour_state = "idle"
			ant.target = null
			emit_signal("ant_task_changed", ant.id, int(AntState.Task.IDLE))
		else:
			# Seek with arrival
			var desired_speed = ant.max_speed
			if dist < 2.0:
				desired_speed *= dist / 2.0  # Slow down on approach
			
			var desired_vel = to_target.normalized() * desired_speed
			var steer = desired_vel - ant.velocity
			steer = steer.limit_length(ant.acceleration * delta)
			ant.velocity += steer
			
			# Face movement direction
			if ant.velocity.length() > 0.01:
				var target_rot = Quaternion(Vector3.UP, ant.velocity.angle_to(Vector3.FORWARD))
				ant.rotation = ant.rotation.slerp(target_rot, 10.0 * delta)

## Forage FSM (M2): SEEK_SOURCE -> COLLECT -> RETURN -> DEPOSIT, then loop.
## COLLECT and DEPOSIT are instant data-layer transitions, so the ant only
## ever occupies SEEK_SOURCE or RETURN between ticks.
## Decision law: candidates (usable food sources) are built from observed
## world state; nearest source wins; no candidates keeps the previous phase
## (sub-floor) instead of guessing a wander.
func _task_forage(ant: AntState, delta: float) -> void:
	var colony = colonies.get(ant.colony_id)
	if colony == null:
		# No colony to feed — the forage loop cannot run.
		ant.task = AntState.Task.IDLE
		ant.velocity = ant.velocity.move_toward(Vector3.ZERO, ant.deceleration * delta)
		return
	match ant.forage_phase:
		AntState.ForagePhase.SEEK_SOURCE:
			_forage_seek(ant, colony, delta)
		AntState.ForagePhase.RETURN:
			_forage_return(ant, colony, delta)
		_:
			# COLLECT/DEPOSIT never linger; reset to seeking.
			ant.forage_phase = AntState.ForagePhase.SEEK_SOURCE

func _forage_seek(ant: AntState, colony, delta: float) -> void:
	# Closed-enum candidates: every usable source the colony knows (M2 =
	# all registered sources; M3 adds pheromone/perception discovery).
	var best_id := -1
	var best_dist := INF
	for source in food_sources.values():
		if not source.is_usable():
			continue
		var d = ant.position.distance_to(source.position)
		if d < best_dist:
			best_dist = d
			best_id = source.id
	if best_id < 0:
		# Sub-floor: no candidates — keep phase, stand still.
		ant.velocity = ant.velocity.move_toward(Vector3.ZERO, ant.deceleration * delta)
		return
	ant.food_source_id = best_id
	var source: FoodSource = food_sources[best_id]
	if _seek_point(ant, source.position, delta, 0.5):
		# COLLECT (instant): take up to carry capacity from the source.
		var taken: float = source.take(ant.carry_capacity)
		ant.carry_food = taken
		if taken <= 0.0:
			ant.forage_phase = AntState.ForagePhase.SEEK_SOURCE  # source died mid-trip
		else:
			ant.forage_phase = AntState.ForagePhase.RETURN

func _forage_return(ant: AntState, colony, delta: float) -> void:
	# The granary door is the colony's nest — single source of truth.
	if _seek_point(ant, colony.nest_position, delta, 0.5):
		# DEPOSIT (instant): pour the load into the colony granary.
		colony.granary.deposit(ant.carry_food)
		ant.carry_food = 0.0
		ant.food_source_id = -1
		ant.forage_phase = AntState.ForagePhase.SEEK_SOURCE

## Seek steering shared by the forage phases. Returns true on arrival.
## Same steering math as _task_move, but leaves task/phase ownership to the caller.
func _seek_point(ant: AntState, target_pos: Vector3, delta: float, arrive_radius: float) -> bool:
	var to_target = target_pos - ant.position
	to_target.y = 0
	var dist = to_target.length()
	if dist <= arrive_radius:
		ant.velocity = Vector3.ZERO
		return true
	var desired_speed = ant.max_speed
	if dist < 2.0:
		desired_speed *= dist / 2.0  # Slow down on approach
	var desired_vel = to_target.normalized() * desired_speed
	var steer = desired_vel - ant.velocity
	steer = steer.limit_length(ant.acceleration * delta)
	ant.velocity += steer
	if ant.velocity.length() > 0.01:
		var target_rot = Quaternion(Vector3.UP, ant.velocity.angle_to(Vector3.FORWARD))
		ant.rotation = ant.rotation.slerp(target_rot, 10.0 * delta)
	return false

func _task_attack(ant: AntState, delta: float) -> void:
	if ant.target is int:
		var target_id: int = ant.target
		if ants.has(target_id):
			var target_ant = ants[target_id]
			if target_ant.is_alive:
				var dist = ant.position.distance_to(target_ant.position)
				if dist <= ant.attack_range:
					# Attack
					target_ant.take_damage(ant.get_attack_damage() * delta * 2.0, ant.id)
					ant.velocity = Vector3.ZERO
				else:
					# Move to target
					ant.target = target_ant.position
					_task_move(ant, delta)
			else:
				# Target dead
				ant.task = AntState.Task.IDLE
				ant.target = null
		else:
			# Target invalid
			ant.task = AntState.Task.IDLE
			ant.target = null

func _task_defend(ant: AntState, delta: float) -> void:
	if ant.target is Vector3:
		var dist = ant.position.distance_to(ant.target)
		if dist > 5.0:
			ant.task = AntState.Task.MOVE
		else:
			# Patrol around defend point
			if randf() < 0.01:
				var patrol_point = ant.target + Vector3(randf_range(-3, 3), 0, randf_range(-3, 3))
				ant.target = patrol_point
				ant.task = AntState.Task.MOVE

func _task_nurse(ant: AntState, delta: float) -> void:
	# Placeholder: tend to brood
	if ant.target is Vector3:
		_task_move(ant, delta)

func _task_build(ant: AntState, delta: float) -> void:
	# Placeholder: construction
	if ant.target is Vector3:
		_task_move(ant, delta)

func _task_dig(ant: AntState, delta: float) -> void:
	# Placeholder: digging tunnels
	if ant.target is Vector3:
		_task_move(ant, delta)

func _integrate_movement(ant: AntState, delta: float) -> void:
	if ant.velocity.length() > 0.001:
		var old_pos = ant.position
		ant.position += ant.velocity * delta
		ant.position.y = 0.0  # Keep on ground plane
		
		if old_pos != ant.position:
			emit_signal("ant_moved", ant.id, ant.position)

func _clamp_to_bounds(ant: AntState) -> void:
	ant.position.x = clamp(ant.position.x, world_bounds.position.x + 1.0, world_bounds.end.x - 1.0)
	ant.position.z = clamp(ant.position.z, world_bounds.position.y + 1.0, world_bounds.end.y - 1.0)

func _world_to_grid(pos: Vector3) -> Vector3i:
	return Vector3i(
		int(pos.x / spatial_grid_cell_size),
		0,
		int(pos.z / spatial_grid_cell_size)
	)

func get_nearby_ants(position: Vector3, radius: float) -> Array[AntState]:
	var result: Array[AntState] = []
	var center_cell = _world_to_grid(position)
	var cell_radius = int(ceil(radius / spatial_grid_cell_size))
	
	for x in range(center_cell.x - cell_radius, center_cell.x + cell_radius + 1):
		for z in range(center_cell.z - cell_radius, center_cell.z + cell_radius + 1):
			var cell = Vector3i(x, 0, z)
			if spatial_grid.has(cell):
				for ant_id in spatial_grid[cell]:
					if ants.has(ant_id):
						var ant = ants[ant_id]
						if ant.is_alive and ant.position.distance_to(position) <= radius:
							result.append(ant)
	return result

func spawn_ant(species: int, caste: int, position: Vector3, colony_id: int = 0) -> AntState:
	if ants.size() >= max_ants:
		push_error("Max ants reached")
		return null
	
	var ant = AntState.new(next_id, species, caste, position, colony_id)
	ants[next_id] = ant
	next_id += 1
	
	emit_signal("ant_spawned", ant)
	return ant

func kill_ant(ant_id: int) -> bool:
	if ants.has(ant_id):
		var ant = ants[ant_id]
		if ant.is_alive:
			ant.die()
			emit_signal("ant_died", ant_id)
			return true
	return false

func remove_ant(ant_id: int) -> bool:
	if ants.has(ant_id):
		ants.erase(ant_id)
		return true
	return false

func order_move(ant_id: int, target: Vector3) -> bool:
	if ants.has(ant_id):
		var ant = ants[ant_id]
		if ant.is_alive:
			ant.set_task(AntState.Task.MOVE, target)
			return true
	return false

func order_attack(attacker_id: int, target_id: int) -> bool:
	if ants.has(attacker_id) and ants.has(target_id):
		var ant = ants[attacker_id]
		var target = ants[target_id]
		if ant.is_alive and target.is_alive:
			ant.set_task(AntState.Task.ATTACK, target_id)
			return true
	return false

## Assign a FORAGE order; the ant enters the forage FSM at SEEK_SOURCE.
func order_forage(ant_id: int) -> bool:
	if ants.has(ant_id):
		var ant = ants[ant_id]
		if ant.is_alive:
			ant.set_task(AntState.Task.FORAGE)
			ant.forage_phase = AntState.ForagePhase.SEEK_SOURCE
			return true
	return false

## Register a colony: granary + queen (as a real AntState entity at the nest).
func add_colony(nest_position: Vector3, starting_food: float = 0.0, granary_capacity: float = 500.0) -> Colony:
	var cid: int = next_colony_id
	next_colony_id += 1
	var colony := Colony.new(cid, nest_position, granary_capacity, starting_food)
	colony.sim = self
	colony.queen = Queen.new()
	colony.queen_ant = spawn_ant(AntState.Species.FIRE, AntState.Caste.QUEEN, nest_position, cid)
	colonies[cid] = colony
	return colony

## Register a world food source (seeds etc. — data only; visuals are a projection).
func add_food_source(position: Vector3, amount: float, kind: String = "seed") -> FoodSource:
	var source := FoodSource.new(next_food_source_id, position, amount, kind)
	next_food_source_id += 1
	food_sources[source.id] = source
	return source

## M2 LAW spawn path — the ONLY way the colony produces an adult.
## Asserts in code that the granary debit covers the caste's egg cost.
func spawn_paid_ant(colony, caste: int, species: int, position: Vector3, paid_food: float) -> AntState:
	var cost: float = colony.egg_cost(caste)
	assert(paid_food >= cost - 0.0001, "M2 LAW: colony spawned an ant that food did not pay for")
	if paid_food < cost - 0.0001:
		return null  # belt + braces if asserts are stripped
	var ant = spawn_ant(species, caste, position, colony.colony_id)
	if ant == null:
		return null
	ant.paid_food = paid_food
	ant.from_brood = true
	ant.nest_position = colony.nest_position
	return ant

## Selection core — nearest living ant within max_radius of a world point.
## The presentation layer raycasts and hands us the ground hit; the pick
## itself lives here so it is testable headless. Returns -1 for none.
func pick_ant_at(click_position: Vector3, max_radius: float = 1.5) -> int:
	var best_id := -1
	var best_dist := max_radius
	for ant in ants.values():
		if not ant.is_alive:
			continue
		var dist = ant.position.distance_to(click_position)
		if dist <= best_dist:
			best_dist = dist
			best_id = ant.id
	return best_id

func get_ant(ant_id: int) -> AntState:
	return ants.get(ant_id, null)

func get_all_ants() -> Array[AntState]:
	return ants.values()

func get_living_ants() -> Array[AntState]:
	var result: Array[AntState] = []
	for ant in ants.values():
		if ant.is_alive:
			result.append(ant)
	return result

func get_ant_count() -> int:
	return ants.size()

func get_living_count() -> int:
	var count = 0
	for ant in ants.values():
		if ant.is_alive:
			count += 1
	return count