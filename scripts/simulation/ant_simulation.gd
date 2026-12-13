extends Node
class_name AntSimulation
signal ant_spawned(ant: AntState)
signal ant_died(ant_id: int)
signal ant_moved(ant_id: int, new_position: Vector3)
signal ant_task_changed(ant_id: int, new_task: int)
signal ant_gripped(attacker_id: int, target_id: int)
signal ant_grip_broken(releaser_id: int, partner_id: int)
signal colony_morale_event(colony_id: int, kind: String, detail: Dictionary)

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

# M3 combat state
const COMBAT_DAMAGE_RATE: float = 2.0  # damage_per_tick multiplier (per second of combat)
var dead_ant_ids: Dictionary = {}    # id -> true; IDs are never reused (design 3.2)
var morale_log: Array = []           # colony morale events (hook only; system out of scope)
var _queen_endangered: Dictionary = {}  # colony_id -> bool (emit once per state crossing)

# RANGED (TANK-SIM lane): soldier shots in flight (Projectile instances).
# Advanced every tick; a hit lands through the SAME damage path as the melee
# grind (take_damage -> _finalize_death), so death/carrion/kills flow identically.
var projectiles: Array = []
var next_projectile_id: int = 1

# M3b enemy-AI drivers: ColonyAI instances ticked by the sim. Each drives its
# colony through the public order/queen APIs only (M4 law — no hidden writes).
var ai_drivers: Array = []

# M3b no-cheat audit: every successful call through a public order API is
# counted. ColonyAI.action_log must reconcile against these counters — a
# direct ant-field write would bypass them and show up as a gap.
var order_api_calls: Dictionary = {}  # api name -> successful-call count

# Staggered thinking: only 1/N ants think per tick
var think_stagger: int = 20
var think_counter: int = 0

func _count_order(api: String) -> void:
	order_api_calls[api] = order_api_calls.get(api, 0) + 1

## Attach an enemy-colony driver; the sim ticks it every simulation tick
## (the driver staggers its own decision buckets internally).
func add_ai_driver(ai) -> void:
	ai_drivers.append(ai)

# --- THE CHEM RADAR (P1): pheromone field, deposits, relay -------------------
# The ants leave chemicals; the four strengths ARE the data each ant reads as
# vision (spec sec 9). Deposits follow behavior on the ant's own cadences;
# the RELAY LAW rides the threat gate's staggered poll. The field itself is
# PheromoneField (untyped var per the class-cache ordering law, like dig_grid).

const HOME_RADIUS := 6.0    # "near the nest" — the HOME scent's reach
const DEPOSIT_FOOD := 1.2   # per tick, a RETURN-phase forager laying the trail
const DEPOSIT_ENEMY := 2.0  # per threat-gate run at an ENGAGE
const DEPOSIT_HOME := 0.4   # per tick, any ant inside HOME_RADIUS
const DEPOSIT_SCOUT := 3.0  # per tick, a moving scout painting its line

const PheromoneFieldScript = preload("res://scripts/simulation/pheromone_field.gd")
var pheromones = null  # PheromoneField — always present (created in _init)

func _init() -> void:
	pheromones = PheromoneFieldScript.new(world_bounds)

## The field is sized to the world bounds; a suite that re-bounds the sim
## after ticks started gets a fresh, correctly-sized field (one compare/tick).
func _ensure_pheromone_field() -> void:
	if pheromones == null or pheromones.world_rect != world_bounds:
		pheromones = PheromoneFieldScript.new(world_bounds)

## Behavior -> channel, per tick (the ENEMY lay rides the threat gate's ENGAGE
## instead — see _run_threat_gate).
func _deposit_pheromones(ant: AntState) -> void:
	if pheromones == null:
		return
	var pos: Vector3 = ant.position
	if ant.task == AntState.Task.FORAGE \
			and ant.forage_phase == AntState.ForagePhase.RETURN \
			and ant.carry_food > 0.0:
		pheromones.deposit(pos, PheromoneFieldScript.Channel.FOOD, DEPOSIT_FOOD)
	if ant.position.distance_to(ant.nest_position) <= HOME_RADIUS:
		pheromones.deposit(pos, PheromoneFieldScript.Channel.HOME, DEPOSIT_HOME)
	if ant.caste == AntState.Caste.SCOUT and ant.velocity.length() > 0.1:
		pheromones.deposit(pos, PheromoneFieldScript.Channel.SCOUT, DEPOSIT_SCOUT)

## RELAY LAW — TOTAL (spec sec 12, owner: "all ants re-emit the 4 chems WHEN
## THEY ENCOUNTER THEM"): sample the four chems under the ant and rebroadcast
## EVERY channel it stands on at PHER_RELAY_FACTOR — no sense-minimum gate, a
## whisper hops exactly like a shout. PHER_MAX still clamps the feedback loop
## (the radio's limiter) and a zero channel lays nothing (deposit's own law).
## Runs staggered with the threat gate: scent hops ant-to-ant as the carrier
## moves (the radio).
func _relay_pheromones(ant: AntState) -> void:
	if pheromones == null:
		return
	var sensed: Dictionary = pheromones.read(ant.position)
	for channel in sensed:
		pheromones.relay(ant.position, channel, float(sensed[channel]))

# --- THE QUEEN'S PERMANENT MAP (spec sec 12, milestone P4) -------------------
# The chem field is EPHEMERAL news (the 30-second law). This is what the news
# is FOR: every QUEEN_COMMIT_INTERVAL ticks each colony's queen samples the
# field around herself (ColonyMap.QUEEN_SAMPLES) and COMMITS every decoded
# address the archive law accepts — scout paints -> relay carries -> queen
# archives -> the colony navigates from the archived address. The map survives
# scent death; `colony_maps` is keyed by colony_id and opened at add_colony.

const ColonyMapScript = preload("res://scripts/simulation/colony_map.gd")
const QUEEN_COMMIT_INTERVAL := 60  # ticks between the queen's archive passes

var colony_maps: Dictionary = {}   # colony_id -> Dictionary (the permanent atlas)

## The colony's atlas, read-only view ({} when the colony has none).
func colony_map(colony_id: int) -> Dictionary:
	return colony_maps.get(colony_id, {})

## THE NAVIGATION READ over the queen's map: the entry of `kind` the colony
## should walk to (ColonyMap.nearest — strongest-and-nearest wild-type score).
## {} when nothing of that kind is on the atlas.
func nearest_known(colony_id: int, kind: int, from: Vector3) -> Dictionary:
	return ColonyMapScript.nearest(colony_maps.get(colony_id, {}), kind, from)

## One archive pass: every living queen samples the field at her feet and
## commits what her ears accept. A dead or missing queen hears nothing — her
## atlas freezes exactly as it was (the record is permanent, news or not).
func _queen_commit_maps() -> void:
	if pheromones == null:
		return
	for colony in colonies.values():
		var queen_ant: AntState = colony.queen_ant
		if queen_ant == null or not queen_ant.is_alive:
			continue
		var map: Dictionary = colony_maps.get(colony.colony_id)
		if map == null:
			map = {}
			colony_maps[colony.colony_id] = map
		colony_maps[colony.colony_id] = ColonyMapScript.commit(
			map, queen_ant.position, pheromones, world_bounds, tick_count)

# --- CHEMOTAXIS FORAGE (spec sec 10 — the radar is the SEEK fallback) -------
# SAFETY LAW: known sources win (the stock loop in _forage_seek runs first),
# the radar is SECOND, the stall is LAST. A forager in SEEK_SOURCE with no
# known source that hears the field walks the FOOD climb toward the
# communicated location instead of standing. On arrival at the trail's rising
# end it registers the discovery — but only if a REAL source stands there; a
# climb that ends on nothing is abandoned after SCOUT_SEARCH_GIVE_UP ticks
# (the trail lied) and the ant returns toward the nest.

const ChemotaxisScript = preload("res://scripts/simulation/chemotaxis.gd")

const ARRIVE_M := 1.5              # arrival: this close to the trail's peak cell
const SCOUT_SEARCH_GIVE_UP := 600  # ticks of climbing with no find: the trail lied
const CHEM_FIND_RADIUS := 3.0      # a real source inside this of the arrival is the find

var field_sources: Dictionary = {}     # WORLD TRUTH: every real food entity (superset of food_sources)
var _chem_peak: Dictionary = {}        # ant_id -> float (best FOOD read on the climb)
var _chem_peak_pos: Dictionary = {}    # ant_id -> Vector3 (where the peak read stood)
var _chem_search_ticks: Dictionary = {}  # ant_id -> int (ticks spent on the search)
var _chem_heading: Dictionary = {}     # ant_id -> Vector3 (the walk's carried heading)

## THE RADAR FALLBACK. `colony` supplies the give-up return target.
func _chem_fallback(ant: AntState, colony, delta: float) -> void:
	if pheromones == null:
		_chem_stall(ant, delta)
		return
	var searching: bool = _chem_search_ticks.has(ant.id)
	if not ChemotaxisScript.senses_signal(pheromones, ant.position):
		# Silence: a forager that never heard anything keeps the stock stall;
		# one mid-search (the trail died under it) keeps burning its budget —
		# the climb it was on has led to nothing.
		_chem_stall(ant, delta)
		if searching:
			_chem_count_or_give_up(ant, colony)
		return
	var climb: Vector3 = ChemotaxisScript.navigate(
		pheromones, ant.position, PheromoneFieldScript.Channel.FOOD, ant.species)
	if climb.length() <= 0.0:
		# The tasked channel is dead air: a fresh forager keeps the stock
		# stall; a searching one rides out the lull on its budget.
		_chem_stall(ant, delta)
		if searching:
			_chem_count_or_give_up(ant, colony)
		return
	# THE WALK integrates the climb — the real ant's steering has momentum
	# (chemotaxis.gd's own doc: the ant integrates the turn, it never about-
	# faces on one sample). A climb pointing STRAIGHT BACK against the carried
	# heading is the carrier's own relay echo standing on its cell — the walk
	# holds its line through it instead of ping-ponging in place.
	var heading: Vector3 = _chem_heading.get(ant.id, climb)
	if climb.normalized().dot(heading.normalized()) < 0.0:
		climb = heading
	_chem_heading[ant.id] = climb
	# Walk the climb: same steering shape as _seek_point, aimed up the gradient.
	var desired: Vector3 = climb.normalized() * ant.max_speed * _speed_factor(ant)
	var steer: Vector3 = desired - ant.velocity
	steer = steer.limit_length(ant.acceleration * delta)
	ant.velocity += steer
	if ant.velocity.length() > 0.01:
		var target_rot = Quaternion(Vector3.UP, ant.velocity.angle_to(Vector3.FORWARD))
		ant.rotation = ant.rotation.slerp(target_rot, 10.0 * delta)
	# The climb's books: track the strongest FOOD read and where it stood.
	var read: float = float(pheromones.read(ant.position).get(
		PheromoneFieldScript.Channel.FOOD, 0.0))
	if read > float(_chem_peak.get(ant.id, -1.0)):
		_chem_peak[ant.id] = read
		_chem_peak_pos[ant.id] = ant.position
	# ARRIVAL: standing on (or within ARRIVE_M of) the strongest cell the climb
	# has shown — a rising-strength cell. A real source there is the find.
	var peak_pos: Vector3 = _chem_peak_pos.get(ant.id, ant.position)
	if ant.position.distance_to(peak_pos) <= ARRIVE_M and _chem_register_find(ant):
		return
	_chem_count_or_give_up(ant, colony)

## One tick of the search budget. Past SCOUT_SEARCH_GIVE_UP the climb has led
## to nothing — the trail lied — and the ant returns toward the nest.
func _chem_count_or_give_up(ant: AntState, colony) -> void:
	var climbed: int = int(_chem_search_ticks.get(ant.id, 0)) + 1
	_chem_search_ticks[ant.id] = climbed
	if climbed >= SCOUT_SEARCH_GIVE_UP:
		_chem_clear(ant.id)
		ant.set_task(AntState.Task.MOVE, colony.nest_position)

## The stock stall, unchanged: no field, no climb — the forager stands.
func _chem_stall(ant: AntState, delta: float) -> void:
	ant.velocity = ant.velocity.move_toward(Vector3.ZERO, ant.deceleration * delta)

## THE DISCOVERY LAW (spec sec 12): arrival is real only if a REAL source
## stands within CHEM_FIND_RADIUS. `field_sources` is world truth (every food
## entity, known or not); `food_sources` is the registry the colony's stock
## forage law reads. A truth-source here GAINS the registry (the find becomes
## stock-law knowledge for everyone); an already-registered one just gets
## locked on. Returns false when nothing real is there — keep climbing.
func _chem_register_find(ant: AntState) -> bool:
	var found = null
	for source in field_sources.values():
		if not source.is_usable():
			continue
		if ant.position.distance_to(source.position) > CHEM_FIND_RADIUS:
			continue
		found = source
		break  # insertion order — deterministic first match
	if found == null:
		return false
	if not food_sources.has(found.id):
		food_sources[found.id] = found   # the source registry GAINS it
	ant.food_source_id = found.id
	_chem_clear(ant.id)
	return true

## Drop an ant's chem-climb books (found the source, the trail lied, or died).
func _chem_clear(ant_id: int) -> void:
	_chem_peak.erase(ant_id)
	_chem_peak_pos.erase(ant_id)
	_chem_search_ticks.erase(ant_id)
	_chem_heading.erase(ant_id)

# --- DIG ORDERS (slice SLICE-B): the missing RTS verb ------------------------
# Task.DIG is real now: an ordered ant walks to its cell's cutaway position on
# the sim plane and carves at the face on a fixed cadence. The world controller
# owns the DigGrid (it carves the boot nests and feeds the cutaway view), so
# the sim takes the grid by injection — attach_dig_grid() at boot. dig_grid
# stays null otherwise: no attach, no digging (the headless law — every other
# suite keeps running unchanged). Un-typed var like the world controller's,
# per the class-cache ordering law.

# DIG cadence (constants-not-magic):
const DIG_TICKS_PER_CELL := 25   # 1.25 s of face work per cell at 20 Hz
const DIG_REACH := 1.2           # metres — inside this the ant works the face

var dig_grid = null                 # DigGrid — injected via attach_dig_grid()
var _dig_jobs: Dictionary = {}      # ant_id -> Array[Vector2i] queued cells (FIFO)
var _dig_current: Dictionary = {}   # ant_id -> Vector2i the cell at the face
var _dig_progress: Dictionary = {}  # ant_id -> int ticks worked at the face

## Inject the world's DigGrid. The sim never constructs one — the grid is
## world-side truth (boot nests, the buried cutaway the view renders).
func attach_dig_grid(grid) -> void:
	dig_grid = grid

# --- NURSE (nurse lane): the tended brood is the vault's heartbeat ----------
# A worker on Task.NURSE walks its colony's brood chamber anchor and tends its
# claimed larva: each tick within NURSE_REACH books NURSE_ACCEL-fold growth on
# that larva (a tended larva matures in half the time — design 3.2 life
# cycle, the organism's vitals: cared-for brood thrives). The claim law is
# ONE NURSER PER LARVA, recomputed every tick from living state (nearest-
# unclaimed rule, brood-id tiebreak) — no stale books, full determinism.
# Colony.tick_brood's lifecycle and the 4-food/window feeding law stay
# untouched: the acceleration is extra stage-age booked by Brood.tend_tick.

const NURSE_REACH := 1.2   # metres — inside this of the chamber the nurse tends
const NURSE_ACCEL := 2.0   # growth fold for a tended larva (half the stage time)

var nurse_claims: Dictionary = {}           # ant_id -> Brood (recomputed every tick)
var brood_chamber_anchors: Dictionary = {}  # colony_id -> Vector3 (registered chamber centers)

## THE BROOD CHAMBER ANCHOR — where the brood lives (the vault's cells). The
## boot carve plan (world_controller: granary hall, brood chambers at
## nest_col+2 row 6, deep nursery) carves real chambers into the DigGrid, but
## NO chamber center is stored on the Colony — the sim's existing brood
## position law is the nest (matured brood emerges at nest_position). So the
## anchor is a REGISTERED chamber center when the world boot stores one
## (register_brood_chamber), else the colony's nest granary door. Larvae are
## abstract data, so they all tend at this one chamber point; a future lane
## that gives brood per-cell positions changes only this reader.
func brood_chamber_anchor(colony) -> Vector3:
	var stored: Variant = brood_chamber_anchors.get(colony.colony_id, null)
	if stored is Vector3:
		return stored
	return colony.nest_position

## Store a colony's brood-chamber center (world boot seam — the carve plan's
## chamber, mapped through dig_cell_position). Unregistered colonies keep the
## nest door.
func register_brood_chamber(colony_id: int, chamber_center: Vector3) -> void:
	brood_chamber_anchors[colony_id] = chamber_center

## One tick of the nurse law, BEFORE the ant loop: reset the tended books and
## recompute the claims. Claims come from OBSERVED state only — living NURSE-
## task ants, living LARVA-stage brood — so a matured or starved larva, a
## fallen nurser or a stood-down surplus all resolve with no bookkeeping.
func _update_nurse_law() -> void:
	for colony in colonies.values():
		for b in colony.brood:
			b.tended = false
	nurse_claims.clear()  # recomputed from scratch every tick
	for colony in colonies.values():
		var larvae: Array = []
		for b in colony.brood:
			if b.alive and b.stage == Brood.Stage.LARVA:
				larvae.append(b)
		if larvae.is_empty():
			continue
		var anchor: Vector3 = brood_chamber_anchor(colony)
		var claimed: Dictionary = {}  # Brood -> true (one nurser per larva)
		for ant in ants.values():
			# sim.ants insertion order == id order: nurses claim in id order.
			if not ant.is_alive or ant.colony_id != colony.colony_id \
					or ant.task != AntState.Task.NURSE:
				continue
			# Nearest-unclaimed rule. Larvae are abstract at the chamber, so
			# every larva sits at the anchor distance: the brood-id tiebreak
			# makes the pick deterministic (lowest id among unclaimed).
			var best: Variant = null
			var best_dist: float = INF
			for b in larvae:
				if claimed.has(b):
					continue
				var d: float = ant.position.distance_to(anchor)
				if best == null or d < best_dist or (d == best_dist and b.id < best.id):
					best_dist = d
					best = b
			if best != null:
				nurse_claims[ant.id] = best
				claimed[best] = true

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
	# THE CHEM RADAR (P1): keep the field true to the world bounds, then
	# advance decay + diffusion once per tick, before the ants read or lay.
	_ensure_pheromone_field()
	if pheromones != null:
		pheromones.tick(delta)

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

	# THE NURSE LAW (nurse lane): tended books reset + claims recomputed
	# every tick, from living state only — before any nurse acts on them.
	_update_nurse_law()

	for ant in ants.values():
		if not ant.is_alive:
			continue

		# Age
		ant.age += delta

		# Alarm memory expiry: the alarm bell only rings so long (M3) — a
		# quiet bell clears the flag. The DEFENSE HOLD is its own clock: when
		# it ends the ant stands down and resumes the order the alarm
		# suspended (the raid answer must not eat the economy).
		if ant.alarm_memory_until_tick >= 0 and tick_count > ant.alarm_memory_until_tick:
			ant.alarmed = false
			ant.alarm_memory_until_tick = -1
		if ant.alarm_hold_until_tick >= 0 and tick_count > ant.alarm_hold_until_tick:
			ant.alarm_hold_until_tick = -1
			_stand_down_from_alarm(ant)

		# M3 threat gate — perception poll -> closed-enum decision, staggered
		# (every 5th tick per ant); alarmed allies re-run it sooner.
		if _threat_gate_due(ant):
			_run_threat_gate(ant)

		# Stamina regeneration
		ant.stamina = min(ant.stamina + delta * 10.0, ant.max_stamina)
		
		# Task execution
		_execute_task(ant, delta)
		
		# Physics integration
		_integrate_movement(ant, delta)

		# Clamp to world bounds
		_clamp_to_bounds(ant)

		# CHEM RADAR (P1): behavior lays the scent (FOOD trail / HOME / SCOUT).
		_deposit_pheromones(ant)

	# RANGED (TANK-SIM lane): advance projectiles; a hit applies the melee
	# damage path, so a ranged kill is a kill (carrion, ant_died, dead-ID).
	_tick_projectiles(delta)

	# Colony economy: queen gate + brood lifecycle, one real tick each (M2)
	for colony in colonies.values():
		if colony.queen != null:
			colony.queen.tick(delta, colony)
		colony.tick_brood(delta, self)
		colony.tick_scout_lay(delta, tick_count)  # chem radar: the scout lay gate

	# THE QUEEN'S PERMANENT MAP (P4): every QUEEN_COMMIT_INTERVAL ticks each
	# queen archives the news her ears can hear — ephemeral scent becomes a
	# permanent address. Deterministic: same field + same queen + same tick
	# always commits the same atlas.
	if tick_count > 0 and tick_count % QUEEN_COMMIT_INTERVAL == 0:
		_queen_commit_maps()

	# M3b enemy-AI will: each driver thinks on its own staggered cadence and
	# reaches the world only through the public order/queen APIs (M4 law).
	for ai in ai_drivers:
		ai.think()


## SCOUT SWEEP (chem radar P1, owner canon: "good chem lines"): an idle
## scout self-orders its next outward leg. Golden-angle bearing per id,
## tick-shifted — the sweep rotates as ticks pass. Pure math, deterministic.
const SWEEP_LEG := 8.0            # metres per radial leg
const SWEEP_GOLDEN := 2.399963    # golden-angle rad (even turn spread)
const SWEEP_DRIFT := 0.013        # rad per tick of sweep rotation

func _scout_sweep(ant: AntState) -> void:
	var bearing := fposmod(ant.id * SWEEP_GOLDEN + tick_count * SWEEP_DRIFT, TAU)
	var target := ant.nest_position 			+ Vector3(sin(bearing), 0.0, cos(bearing)) * SWEEP_LEG
	ant.set_task(AntState.Task.MOVE, target)

func _execute_task(ant: AntState, delta: float) -> void:
	# DIG bookkeeping clears the moment an ant leaves the task (a fight, a
	# move order, a patrol) — no stale queue haunts an ant that walked away.
	if ant.task != AntState.Task.DIG:
		_dig_clear(ant.id)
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
			# IDLE - no action (but a SCOUT's nature is the sweep: it
			# self-orders its next radial leg, painting chem lines outward
			# from the nest — golden-angle bearing, tick-shifted so the
			# sweep turns; deterministic, no RNG)
			if ant.caste == AntState.Caste.SCOUT:
				_scout_sweep(ant)
			elif ant.velocity.length() > 0.01:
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
			var desired_speed = ant.max_speed * _speed_factor(ant)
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
		# SAFETY LAW (spec sec 10): no candidates is NOT the end of the seek —
		# the radar is the fallback. A live field is climbed toward the
		# communicated location; silence keeps the old stall.
		_chem_fallback(ant, colony, delta)
		return
	_chem_clear(ant.id)   # a known source won — any climb books are obsolete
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
	var desired_speed = ant.max_speed * _speed_factor(ant)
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

## Grip speed gate (M3): both ants of a locked pair lose speed — design 3.2.
func _speed_factor(ant: AntState) -> float:
	if ant.grip_partner_id >= 0:
		return Combat.GRIP_SPEED_FACTOR
	return 1.0

## Attack (M3): close on the held int target, hit with damage_per_tick, and —
## for soldiers — lock the target in a grip pair (both lose speed, design 3.2).
func _task_attack(ant: AntState, delta: float) -> void:
	if not (ant.target is int):
		ant.task = AntState.Task.IDLE
		ant.target = null
		return
	var target_ant: AntState = ants.get(ant.target, null)
	if target_ant == null or not target_ant.is_alive:
		# Target gone: release any lock and stand by (the gate may re-engage).
		_break_grip(ant)
		ant.task = AntState.Task.IDLE
		ant.target = null
		return
	var dist: float = ant.position.distance_to(target_ant.position)
	if dist <= ant.attack_range:
		# In range: soldiers lock on, everyone hits.
		if ant.caste == AntState.Caste.SOLDIER:
			_form_grip(ant, target_ant)
		if target_ant.take_damage(ant.damage_per_tick(delta, COMBAT_DAMAGE_RATE), ant.id):
			_finalize_death(target_ant)
		_maybe_queen_morale(target_ant)
		ant.velocity = Vector3.ZERO
	else:
		# Chase while keeping the int target (never clobber it with a point).
		if dist > ant.attack_range + Combat.GRIP_BREAK_SLACK:
			_break_grip(ant)
		# RANGED (TANK-SIM lane): a soldier with a cool barrel softens the
		# threat from outside grip range (Combat.should_fire owns the law).
		_try_fire(ant, target_ant, dist)
		_seek_point(ant, target_ant.position, delta, ant.attack_range * 0.8)

func _task_defend(ant: AntState, delta: float) -> void:
	if ant.target is Vector3:
		var post: Vector3 = ant.target
		var dist = ant.position.distance_to(post)
		if dist > 5.0:
			# March to the post — but stay on DEFEND: a defend order is not a
			# move order, so arrival holds the line instead of bouncing to IDLE.
			if _seek_point(ant, post, delta, 4.0):
				ant.velocity = Vector3.ZERO
		else:
			# Hold the line: defending settles velocity to zero.
			ant.velocity = ant.velocity.move_toward(Vector3.ZERO, ant.deceleration * delta)
			# Patrol only when calm — an alarmed defender holds, never wanders,
			# and neither does an ant serving an alarm post (its hold keeps it
			# on duty: a parked threat must not out-walk the answer it drew).
			if not ant.alarmed and ant.alarm_held_task < 0 and randf() < 0.01:
				var patrol_point = post + Vector3(randf_range(-3, 3), 0, randf_range(-3, 3))
				ant.target = patrol_point
				ant.task = AntState.Task.MOVE

## NURSE (nurse lane): walk the brood chamber anchor, then tend. The claim
## (one nurser per larva) was resolved this tick by _update_nurse_law; a
## nurse without one — brood empty, matured out, or every larva already has
## its nurser — STANDS DOWN to idle (the economy re-tasks the reserve). At
## the chamber (within NURSE_REACH) the nurse holds position and books the
## tended growth on its claimed larva; the claim holds while it walks.
func _task_nurse(ant: AntState, delta: float) -> void:
	var colony = colonies.get(ant.colony_id)
	if colony == null:
		_nurse_stand_down(ant)
		return
	var larva: Variant = nurse_claims.get(ant.id, null)
	if larva == null:
		# Unclaimed: no larva left to tend (or all claimed by other nurses).
		_nurse_stand_down(ant)
		return
	var anchor: Vector3 = brood_chamber_anchor(colony)
	if ant.position.distance_to(anchor) > NURSE_REACH:
		# March the chamber; the claim holds while walking.
		_seek_point(ant, anchor, delta, NURSE_REACH * 0.5)
		return
	# At the chamber: hold position and tend the claimed larva.
	ant.velocity = ant.velocity.move_toward(Vector3.ZERO, ant.deceleration * delta)
	larva.tend_tick(delta, NURSE_ACCEL)

## A nurse off duty: back to idle, orders cleared (the AI economy re-tasks
## idle workers; a player-ordered nurse that loses its brood ends its order).
func _nurse_stand_down(ant: AntState) -> void:
	ant.task = AntState.Task.IDLE
	ant.behaviour_state = "idle"
	ant.target = null
	ant.velocity = Vector3.ZERO
	emit_signal("ant_task_changed", ant.id, int(AntState.Task.IDLE))

func _task_build(ant: AntState, delta: float) -> void:
	# Placeholder: construction
	if ant.target is Vector3:
		_task_move(ant, delta)

## DIG (slice SLICE-B): walk to the current cell, then carve at the face on
## the DIG_TICKS_PER_CELL cadence. The queue drains cell by cell; a refused
## carve (bedrock, bounds, already open — the grid's own law) is skipped, so
## an ant never stalls on it. Queue empty → the order is complete (IDLE).
func _task_dig(ant: AntState, delta: float) -> void:
	var current: Variant = _dig_current.get(ant.id)
	if current == null:
		current = _dig_pop_next_cell(ant.id)
		if current == null:
			# Queue drained: dig order complete.
			_dig_clear(ant.id)
			ant.task = AntState.Task.IDLE
			ant.behaviour_state = "idle"
			ant.target = null
			emit_signal("ant_task_changed", ant.id, int(AntState.Task.IDLE))
			return
		_dig_current[ant.id] = current
		_dig_progress[ant.id] = 0
		ant.target = dig_cell_position(current)   # projection/HUD-facing anchor
	var cell: Vector2i = current
	var face: Vector3 = dig_cell_position(cell)
	if ant.position.distance_to(face) <= DIG_REACH:
		# At the face: stand still and work the cadence.
		ant.velocity = ant.velocity.move_toward(Vector3.ZERO, ant.deceleration * delta)
		_dig_progress[ant.id] = int(_dig_progress.get(ant.id, 0)) + 1
		if int(_dig_progress[ant.id]) >= DIG_TICKS_PER_CELL:
			_dig_carve_cell(ant, cell)
	else:
		# The cadence only counts ticks AT the face — walking resets it.
		_dig_progress[ant.id] = 0
		_seek_point(ant, face, delta, DIG_REACH * 0.5)

## Next queued cell for an ant (FIFO). null when the queue is empty.
func _dig_pop_next_cell(ant_id: int) -> Variant:
	var jobs: Array = _dig_jobs.get(ant_id, [])
	if jobs.is_empty():
		return null
	var cell: Variant = jobs.pop_front()
	if jobs.is_empty():
		_dig_jobs.erase(ant_id)
	return cell

## One cadence unit lands: carve the cell, then either advance to the next
## queued cell or finish the order. Spoil law: every carved cell produces
## SPOIL_PER_CELL, carried up and dumped at the digger's colony nest column
## (fallback: the cell's own column when the ant has no colony).
func _dig_carve_cell(ant: AntState, cell: Vector2i) -> void:
	if dig_grid.carve(cell.x, cell.y):
		var anchor: int = cell.x
		var colony = colonies.get(ant.colony_id)
		if colony != null:
			anchor = dig_column_at(colony.nest_position.x)
		dig_grid.deposit_spoil(anchor, 0, dig_grid.SPOIL_PER_CELL)
	_dig_current.erase(ant.id)
	_dig_progress[ant.id] = 0

## Drop an ant's dig bookkeeping (order complete, interrupted, or dead).
func _dig_clear(ant_id: int) -> void:
	_dig_jobs.erase(ant_id)
	_dig_current.erase(ant_id)
	_dig_progress.erase(ant_id)

func _integrate_movement(ant: AntState, delta: float) -> void:
	# Grip law (design 3.2): a locked pair loses speed — cap both every tick.
	if ant.grip_partner_id >= 0:
		ant.velocity = ant.velocity.limit_length(ant.max_speed * Combat.GRIP_SPEED_FACTOR)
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
			_finalize_death(ant)
			return true
	return false

# --- M3 COMBAT: threat gate, alarm, grip, death, carrion, morale -----------

## Staggered gate schedule: every THREAT_GATE_INTERVAL_TICKS-th tick per ant
## (offset by id so the colony's gates spread out), plus an immediate re-run
## for alarmed allies (set by _broadcast_alarm).
func _threat_gate_due(ant: AntState) -> bool:
	if ant.alarm_gate_due_tick >= 0 and tick_count >= ant.alarm_gate_due_tick:
		return true
	return (tick_count + ant.id) % Combat.THREAT_GATE_INTERVAL_TICKS == 0

## One combat poll over the spatial grid: the nearest enemy ant (a different
## colony) within ENGAGE_RANGE. Doc 3.2: perception poll -> FSM update.
func _combat_poll(ant: AntState) -> AntState:
	var nearest: AntState = null
	var nearest_dist: float = INF
	# SIGHT LAW (tanks, owner canon "the ants got guns"): a soldier sees to
	# RIFLE range — without this the 6 m weapon is dead code (the gate only
	# woke at ENGAGE_RANGE 1.2 m, so fire only ever happened in the last
	# 0.6 m of a melee approach). Everyone else keeps mandible sight.
	# CHEM RADAR (P1): a SCOUT is the radar caste — RANGED_RANGE x
	# SCOUT_SIGHT_MULT = 18 m of good vision. Fire control is untouched.
	var sight: float = Combat.ENGAGE_RANGE
	if ant.caste == AntState.Caste.SOLDIER:
		sight = Combat.RANGED_RANGE
	elif ant.caste == AntState.Caste.SCOUT:
		sight = Combat.RANGED_RANGE * Combat.SCOUT_SIGHT_MULT
	for other in get_nearby_ants(ant.position, sight):
		if other.id == ant.id or other.colony_id == ant.colony_id:
			continue
		var d: float = ant.position.distance_to(other.position)
		if d < nearest_dist:
			nearest_dist = d
			nearest = other
	return nearest

## The threat gate (M3, closed-enum law): threat within ENGAGE_RANGE builds
## [ignore, engage, retreat, alarm]; score = confidence; sub-floor keeps the
## previous task. The decision is cited on the ant (candidates + confidence).
func _run_threat_gate(ant: AntState) -> void:
	ant.alarm_gate_due_tick = -1  # consume any pending alarm re-run
	_relay_pheromones(ant)        # RELAY LAW: every gate poll rebroadcasts what it senses
	var threat: AntState = _combat_poll(ant)
	var decision: int = _score_threat(ant, threat)
	match decision:
		Combat.ThreatDecision.ENGAGE:
			if threat != null:
				# CHEM RADAR (P1): an ant at a threat lays the ENEMY scent —
				# the whole colony reads the radar.
				if pheromones != null:
					pheromones.deposit(ant.position,
						PheromoneFieldScript.Channel.ENEMY, DEPOSIT_ENEMY)
				# SCOUT LAW (owner canon: scouts are the KEYSTONE eyes —
				# "scout survival = the colony's eyes"): a scout REPORTS
				# and RUNS — it never solo-engages (0.5-damage teeth dying
				# at the enemy nest annihilated whole colonies in m3b —
				# named past bug); its weapon is the alarm.
				if ant.caste == AntState.Caste.SCOUT:
					ant.set_task(AntState.Task.MOVE, ant.nest_position)
				# TANK LAW: a DEFEND soldier holds the post — it fires at
				# sight but never converts to the ATTACK chase (defense
				# solidity; the rifle makes holding-and-shooting real).
				# Everyone else takes the chase.
				elif ant.task == AntState.Task.DEFEND:
					_try_fire(ant, threat,
							ant.position.distance_to(threat.position))
				else:
					ant.set_task(AntState.Task.ATTACK, threat.id)
				_broadcast_alarm(ant, threat.position)
		Combat.ThreatDecision.RETREAT:
			ant.set_task(AntState.Task.MOVE, ant.nest_position)
		Combat.ThreatDecision.ALARM:
			_broadcast_alarm(ant, ant.position)
			# THE ALARMING ANT HOLDS ITS POST while the danger it called out
			# stays in sight: every ALARM decision re-extends its defense
			# hold. When the danger leaves sight the calls stop, the hold's
			# own clock runs out, and the ant stands down to its held order.
			if ant.task != AntState.Task.DEFEND:
				_suspend_for_alarm(ant)
				ant.set_task(AntState.Task.DEFEND, ant.position)
			elif ant.alarm_held_task >= 0:
				ant.alarm_hold_until_tick = tick_count + Combat.ALARM_MEMORY_TICKS
		_:
			pass  # IGNORE / sub-floor: keep the previous task

## The scoring seam (N1, agent-battle spec §2): the default is the stock
## hand law (Combat.decide_threat). A brain-carrying subclass (MatchRunner's
## BrainSim) overrides THIS to score the closed-enum candidates through its
## nets — the effect mapping above stays the single authority. Same law as
## the gates: candidates come from build_threat_candidates, sub-floor keeps
## the previous task, the decision cites its candidates + confidence.
func _score_threat(ant: AntState, threat: AntState) -> int:
	return Combat.decide_threat(ant, threat)

## Combat lays ALARM (design 3.4, range 12 m): the bell re-rings on every
## broadcast while a threat stands (`alarmed` + the staggered gate re-run stay
## live — ColonyAI reads the bell), and any ally without a combat task turns
## to defend the alarm point — the "defend/engage" answer to a raid.
## The DEFENSE HOLD is armed once per wave: an ally already ringing keeps
## serving (or resuming) its own order instead of being re-ordered — and its
## order re-ordered — by every repeat broadcast of the standing threat.
func _broadcast_alarm(source: AntState, threat_position: Vector3) -> void:
	for ally in get_nearby_ants(source.position, Combat.ALARM_RADIUS):
		if ally.id == source.id or ally.colony_id != source.colony_id:
			continue
		var was_ringing: bool = ally.alarmed
		ally.alarmed = true
		ally.alarm_position = threat_position
		ally.alarm_memory_until_tick = tick_count + Combat.ALARM_MEMORY_TICKS
		if was_ringing:
			continue  # the bell re-rang; the answer it already gave stands
		if ally.alarm_gate_due_tick < 0 or ally.alarm_gate_due_tick > tick_count + 1:
			ally.alarm_gate_due_tick = tick_count + 1 + (ally.id % 2)
		if ally.task != AntState.Task.ATTACK and ally.task != AntState.Task.DEFEND:
			_suspend_for_alarm(ally)
			ally.set_task(AntState.Task.DEFEND, threat_position)

## Put the ant's current order on hold while it serves an alarm (M3 law: the
## defense hold is ALARM_MEMORY_TICKS, not forever). First hold wins — an ant
## already holding (or with nothing orderable) records nothing new.
func _suspend_for_alarm(ant: AntState) -> void:
	if ant.alarm_held_task >= 0:
		return
	ant.alarm_held_task = int(ant.task)
	ant.alarm_held_target = ant.target
	ant.alarm_held_forage_phase = ant.forage_phase \
			if ant.task == AntState.Task.FORAGE else -1
	ant.alarm_hold_until_tick = tick_count + Combat.ALARM_MEMORY_TICKS

## The alarm hold is over: resume exactly what the alarm suspended — a forager
## returns to its loop (mid-trip phase included, cargo untouched), a mover
## keeps its waypoint, an idle ant stands by. Ants that held their OWN combat
## order (ATTACK/DEFEND, e.g. a player's defend post) were never suspended and
## pass straight through.
func _stand_down_from_alarm(ant: AntState) -> void:
	if ant.alarm_held_task < 0:
		return
	ant.set_task(ant.alarm_held_task, ant.alarm_held_target)
	if ant.alarm_held_forage_phase >= 0:
		ant.forage_phase = ant.alarm_held_forage_phase
	ant.alarm_held_task = -1
	ant.alarm_held_target = null
	ant.alarm_held_forage_phase = -1

## Grip (design 3.2): a soldier locks its target — a flag PAIR, both entries
## set, both ants slowed (see _speed_factor / _integrate_movement).
func _form_grip(attacker: AntState, target: AntState) -> void:
	if not target.is_alive:
		return
	if attacker.grip_partner_id == target.id and target.grip_partner_id == attacker.id:
		return  # already locked
	_break_grip(attacker)
	_break_grip(target)
	attacker.grip_partner_id = target.id
	target.grip_partner_id = attacker.id
	emit_signal("ant_gripped", attacker.id, target.id)

## Release one side of a grip pair (and the partner's back-reference).
func _break_grip(ant: AntState) -> void:
	if ant.grip_partner_id < 0:
		return
	var partner_id: int = ant.grip_partner_id
	var partner: AntState = ants.get(partner_id, null)
	ant.grip_partner_id = -1
	if partner != null and partner.grip_partner_id == ant.id:
		partner.grip_partner_id = -1
	emit_signal("ant_grip_broken", ant.id, partner_id)

# --- RANGED COMBAT (TANK-SIM lane): soldiers get GUNS ------------------------

## Fire hook: on the ATTACK approach (threat beyond grip range but inside
## RANGED_RANGE), a soldier with a cool barrel spawns a straight-line shot at
## the threat's CURRENT position — no homing, no RNG (determinism law).
## Combat.should_fire owns the decision law; this only executes it: id-sequence
## spawn, velocity toward the target scaled to PROJECTILE_SPEED, per-ant
## cooldown set to now + FIRE_COOLDOWN_TICKS.
func _try_fire(ant: AntState, target_ant: AntState, dist: float) -> void:
	if not Combat.should_fire(ant, dist, tick_count):
		return
	var to_target: Vector3 = target_ant.position - ant.position
	to_target.y = 0.0
	if to_target.length() <= 0.0001:
		return  # zero-length aim: nothing to shoot at
	var shot := Projectile.new(
		next_projectile_id, ant.id, target_ant.id, ant.colony_id,
		ant.position, to_target.normalized() * Combat.PROJECTILE_SPEED,
		Combat.PROJECTILE_DAMAGE, Projectile.PROJECTILE_TTL_TICKS)
	next_projectile_id += 1
	projectiles.append(shot)
	ant.ranged_cooldown_tick = tick_count + Combat.FIRE_COOLDOWN_TICKS
	ant.last_shot_tick = tick_count   # presentation: AntVisual's recoil shock

## One tick of ranged flight: advance every projectile, and on a hit apply the
## EXACT damage path the melee grind uses (take_damage -> _finalize_death +
## queen morale), so a ranged kill flows identically to a melee kill. Spent
## shots and TTL expiries are freed from the array here.
func _tick_projectiles(delta: float) -> void:
	var survivors: Array = []
	for shot in projectiles:
		shot.tick(delta)
		if not shot.alive:
			continue  # TTL expired in flight — freed without a hit
		var target: AntState = ants.get(shot.target_id, null)
		if target != null and shot.has_hit(target):
			if target.take_damage(shot.damage, shot.shooter_id):
				_finalize_death(target)
			_maybe_queen_morale(target)
			continue  # impact — the shot is spent
		survivors.append(shot)
	projectiles = survivors

## RANGED (TANK-SIM lane): the live projectiles, for the presentation lane.
## Read-only projection — the sim owns the array.
func get_projectiles() -> Array:
	return projectiles

## THE ONE DEATH PATH (M3): combat damage and kill_ant both land here, once —
## ant_died signal, the ID recorded dead forever (never reused), the corpse
## dropped as carrion food, any grip released, a queen's fall raising the
## colony morale event and silencing the egg layer (design 3.3).
func _finalize_death(ant: AntState) -> void:
	if dead_ant_ids.has(ant.id):
		return  # already reported — never double-count a death
	dead_ant_ids[ant.id] = true
	_break_grip(ant)
	_dig_clear(ant.id)   # a digger's queue dies with it
	_chem_clear(ant.id)  # so does a climber's trail books
	# Corpses become carrion entities — food the economy can forage (design 3.2).
	var carrion: FoodSource = add_food_source(ant.position, Combat.carrion_amount(ant.caste), "carrion")
	if ant.caste == AntState.Caste.QUEEN:
		var colony = colonies.get(ant.colony_id)
		if colony != null:
			if colony.queen != null:
				colony.queen.alive = false  # queen death -> no new ants (design 3.3)
			_record_morale(ant.colony_id, "queen_slain", {"ant_id": ant.id, "carrion_id": carrion.id})
	emit_signal("ant_died", ant.id)

## Queen guard hook: the enemy queen is a valid target; when her health runs
## low the colony gets a morale event (log + signal only — the full morale
## system is out of M3 scope).
func _maybe_queen_morale(ant: AntState) -> void:
	if ant.caste != AntState.Caste.QUEEN or not ant.is_alive:
		return
	var colony = colonies.get(ant.colony_id)
	if colony == null:
		return
	var fraction: float = ant.health / maxf(ant.max_health, 0.001)
	var endangered: bool = fraction < Combat.RETREAT_HEALTH_FRACTION
	var was: bool = _queen_endangered.get(ant.colony_id, false)
	if endangered and not was:
		_queen_endangered[ant.colony_id] = true
		_record_morale(ant.colony_id, "queen_endangered", {"ant_id": ant.id, "health_fraction": fraction})
	elif not endangered and was:
		_queen_endangered[ant.colony_id] = false
		_record_morale(ant.colony_id, "queen_recovering", {"ant_id": ant.id, "health_fraction": fraction})

func _record_morale(colony_id: int, kind: String, detail: Dictionary) -> void:
	morale_log.append({"colony_id": colony_id, "kind": kind, "tick": tick_count, "detail": detail})
	emit_signal("colony_morale_event", colony_id, kind, detail)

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
			_count_order("order_move")
			return true
	return false

func order_attack(attacker_id: int, target_id: int) -> bool:
	if ants.has(attacker_id) and ants.has(target_id):
		var ant = ants[attacker_id]
		var target = ants[target_id]
		if ant.is_alive and target.is_alive:
			ant.set_task(AntState.Task.ATTACK, target_id)
			_count_order("order_attack")
			return true
	return false

## Assign a FORAGE order; the ant enters the forage FSM at SEEK_SOURCE.
func order_forage(ant_id: int) -> bool:
	if ants.has(ant_id):
		var ant = ants[ant_id]
		if ant.is_alive:
			ant.set_task(AntState.Task.FORAGE)
			ant.forage_phase = AntState.ForagePhase.SEEK_SOURCE
			_count_order("order_forage")
			return true
	return false

## Attack-move (M4 order matrix): advance to the point and fight anything met
## on the way. The order carries no target the ant cannot see — engagement is
## the ant's OWN threat gate (same perception as everyone else), so this is
## the shared player/AI attack-move, never an aimbot.
func order_attack_move(ant_id: int, target: Vector3) -> bool:
	if ants.has(ant_id):
		var ant = ants[ant_id]
		if ant.is_alive:
			ant.set_task(AntState.Task.MOVE, target)
			_count_order("order_attack_move")
			return true
	return false

## Defend the given post: march there if far (still DEFEND — a defend order is
## not a move order), hold the line on arrival.
func order_defend(ant_id: int, post: Vector3) -> bool:
	if ants.has(ant_id):
		var ant = ants[ant_id]
		if ant.is_alive:
			ant.set_task(AntState.Task.DEFEND, post)
			_count_order("order_defend")
			return true
	return false

# --- NURSE ORDER (nurse lane): public API (M4 law: counted, audit-able) ------

## Assign the NURSE order: the ant walks its colony's brood chamber anchor and
## tends its claimed larva (the claim law lives in _update_nurse_law; one
## nurser per larva). The AI economy assigns nurses through HERE — never a
## direct ant-field write. A nurse whose brood runs out stands down itself.
func order_nurse(ant_id: int) -> bool:
	if ants.has(ant_id):
		var ant = ants[ant_id]
		if ant.is_alive:
			ant.set_task(AntState.Task.NURSE)
			_count_order("order_nurse")
			return true
	return false

# --- DIG ORDERS (slice SLICE-B): public APIs (M4 law: counted, audit-able) --

## Cutaway join mapping (ONE authority). dig_grid cell law mirrored to the sim
## plane: grid col x ↔ sim x = (x + 0.5)·CELL − WIDTH·CELL/2 (the vault is
## centred on the sim plane), row y ↔ sim z = −(y + 0.5)·CELL. Ants walk to
## these true positions; the world controller's clicks unshift through the
## same law, so marks and ants can never drift apart.
func dig_cell_position(cell: Vector2i) -> Vector3:
	if dig_grid == null:
		return Vector3.ZERO
	var cell_size: float = float(dig_grid.CELL)
	var half: float = float(dig_grid.WIDTH) * cell_size * 0.5
	return Vector3((float(cell.x) + 0.5) * cell_size - half, 0.0,
		-(float(cell.y) + 0.5) * cell_size)

## Sim x → the grid column whose cell contains it (clamped into the grid).
func dig_column_at(sim_x: float) -> int:
	if dig_grid == null:
		return -1
	var half: float = float(dig_grid.WIDTH) * float(dig_grid.CELL) * 0.5
	return clampi(floori((sim_x + half) / float(dig_grid.CELL)),
		0, int(dig_grid.WIDTH) - 1)

## Sim z (negative downward) → the grid row whose cell contains it (clamped).
func dig_row_at(sim_z: float) -> int:
	if dig_grid == null:
		return -1
	return clampi(floori(-sim_z / float(dig_grid.CELL)),
		0, int(dig_grid.DEPTH) - 1)

## The exact cell under a sim-plane point (both axes clamped into the grid).
func dig_cell_at(sim_x: float, sim_z: float) -> Vector2i:
	return Vector2i(dig_column_at(sim_x), dig_row_at(sim_z))

## DIG order — surface grammar: mark the column `grid_x`, the ants dig DOWN
## from row 0 through `depth_rows`. Cells are dealt round-robin over the
## ordered ants (each digger gets its own FIFO queue); already-open cells are
## skipped at order time (nothing to carve), bedrock is NOT pre-filtered — the
## grid refuses at the face and the ant moves on. Returns the cells queued.
func order_dig(ant_ids: Array, grid_x: int, depth_rows: int) -> int:
	if dig_grid == null or depth_rows <= 0:
		return 0
	var cells: Array[Vector2i] = []
	for y in range(depth_rows):
		if not dig_grid.in_bounds(grid_x, y):
			break
		if dig_grid.is_open(grid_x, y):
			continue
		cells.append(Vector2i(grid_x, y))
	if cells.is_empty():
		return 0
	var queued: int = _dig_deal(ant_ids, cells)
	if queued > 0:
		_count_order("order_dig")
	return queued

## DIG order — underground grammar: the player marked ONE exact cell.
## Returns 1 when the order landed, 0 when the cell is outside the grid,
## already open, or no ordered ant is alive.
func order_dig_cell(ant_ids: Array, cell: Vector2i) -> int:
	if dig_grid == null or not dig_grid.in_bounds(cell.x, cell.y) \
			or dig_grid.is_open(cell.x, cell.y):
		return 0
	var cells: Array[Vector2i] = [cell]
	var queued: int = _dig_deal(ant_ids, cells)
	if queued > 0:
		_count_order("order_dig_cell")
	return queued

## Deal cells to living ordered ants round-robin and wake each digger into
## Task.DIG. A digger already working keeps its in-flight cell (the cadence
## restarts on a stacked order); new cells append to its queue.
func _dig_deal(ant_ids: Array, cells: Array[Vector2i]) -> int:
	var diggers: Array[AntState] = []
	for ant_id in ant_ids:
		var ant: AntState = ants.get(ant_id, null)
		if ant != null and ant.is_alive:
			diggers.append(ant)
	if diggers.is_empty():
		return 0
	for i in range(cells.size()):
		var digger: AntState = diggers[i % diggers.size()]
		if not _dig_jobs.has(digger.id):
			_dig_jobs[digger.id] = []
		_dig_jobs[digger.id].append(cells[i])
		digger.set_task(AntState.Task.DIG)
		_dig_progress[digger.id] = 0
	return cells.size()

## Register a colony: granary + queen (as a real AntState entity at the nest).
func add_colony(nest_position: Vector3, starting_food: float = 0.0, granary_capacity: float = 500.0) -> Colony:
	var cid: int = next_colony_id
	next_colony_id += 1
	var colony := Colony.new(cid, nest_position, granary_capacity, starting_food)
	colony.sim = self
	colony.queen = Queen.new()
	colony.queen_ant = spawn_ant(AntState.Species.FIRE, AntState.Caste.QUEEN, nest_position, cid)
	colony.queen_ant.nest_position = nest_position  # a retreating queen must know home
	colonies[cid] = colony
	colony_maps[cid] = {}   # THE QUEEN'S PERMANENT MAP: the atlas opens empty
	return colony

## Register a world food source (seeds etc. — data only; visuals are a
## projection). `known` = the colony-facing registry gains it immediately
## (stock forage candidates). known=false stages a REAL but undiscovered
## source into field_sources (world truth) only — the chemotaxis discovery
## law (spec sec 10/12) is what can put it into the registry later.
func add_food_source(position: Vector3, amount: float, kind: String = "seed",
		known: bool = true) -> FoodSource:
	var source := FoodSource.new(next_food_source_id, position, amount, kind)
	next_food_source_id += 1
	field_sources[source.id] = source
	if known:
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