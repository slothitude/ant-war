extends RefCounted
class_name Colony

## Colony — owns the granary, the queen, and the brood (M2)
## Pure data + lifecycle ticks. Durations/costs are the design-doc section 2
## constants; tests may override them per-instance to run accelerated but
## REAL ticked lifecycles (no faked stages).
##
## M2 LAW: the colony never spawns an ant that food did not pay for.
## Every egg debits the granary in full before it exists; every adult
## spawned from brood carries its paid cost and is audited below.

const EGG_COST_WORKER: float = 12.0          # design sec 2: brood cost (worker)
const SOLDIER_COST_MULTIPLIER: float = 3.0   # design sec 2 + M4: soldier x3

# SCOUT lay gate (chem radar P1): the queen lays scouts on a slow cadence when
# food allows, and never more than SCOUT_CAP per colony (counting brood +
# living adults). Scouts pay the worker-class egg cost.
const SCOUT_CAP: int = 4
const SCOUT_LAY_INTERVAL_TICKS: int = 200   # 10 s at 20 Hz — scouts stay rare

const EGG_INCUBATION_S: float = 20.0         # design sec 2: 20 s incubation
const LARVA_DURATION_S: float = 25.0         # design sec 2: 25 s larva
const PUPA_DURATION_S: float = 15.0          # design sec 2: 15 s pupae
const LARVA_FEED_PER_WINDOW: float = 4.0     # design sec 2: 4 food / 10 s
const LARVA_FEED_WINDOW_S: float = 10.0

# Overridable per-instance copies (tests accelerate via these; sim always ticks)
var egg_incubation_s: float = EGG_INCUBATION_S
var larva_duration_s: float = LARVA_DURATION_S
var pupa_duration_s: float = PUPA_DURATION_S
var larva_feed_per_window: float = LARVA_FEED_PER_WINDOW
var larva_feed_window_s: float = LARVA_FEED_WINDOW_S
var brood_capacity: int = 20                 # nest chambers (M2 constant; DIG raises later)

var colony_id: int = 0
var nest_position: Vector3 = Vector3.ZERO
var granary: Granary
var queen: Queen = null
var queen_ant: AntState = null  # the queen's body in the sim (caste QUEEN entity)
var sim = null  # AntSimulation, set by add_colony (untyped: keeps layer decoupled)

var brood: Array = []                # living Brood items
var brood_records: Array = []        # every Brood ever laid (audit trail)
var next_brood_id: int = 1
var dead_brood_ids: Dictionary = {}  # id -> true; IDs are never reused
var default_caste: int = AntState.Caste.WORKER
var pending_caste: int = -1          # player choice for the NEXT egg; -1 = default

# Scout lay bookkeeping (chem radar P1). The first lay is due at
# SCOUT_LAY_INTERVAL_TICKS, not at tick 0 — a colony earns its radar slowly.
var scout_lay_last_tick: int = 0
var total_scouts_laid: int = 0

# Counters (audit + gates)
var total_eggs_laid: int = 0
var total_matured: int = 0
var total_starved: int = 0
var total_larva_fed: float = 0.0
var m2_violations: Array[String] = []  # M2 law breach log — must stay empty

func _init(p_colony_id: int, p_nest_position: Vector3, p_granary_capacity: float = 500.0, p_starting_food: float = 0.0) -> void:
	colony_id = p_colony_id
	nest_position = p_nest_position
	granary = Granary.new(p_granary_capacity, p_starting_food)

func egg_cost(caste: int) -> float:
	if caste == AntState.Caste.SOLDIER:
		return EGG_COST_WORKER * SOLDIER_COST_MULTIPLIER  # 36
	return EGG_COST_WORKER  # worker-class castes (worker, scout) pay 12

## Player/caste choice for the next egg (design 3.5: caste chosen at laying).
func request_caste(caste: int) -> void:
	pending_caste = caste

func consume_pending_caste() -> int:
	var caste: int = default_caste
	if pending_caste >= 0:
		caste = pending_caste
		pending_caste = -1
	return caste

func brood_count() -> int:
	return brood.size()

## Lay one egg of `caste`. Pays FIRST — no credit, no free eggs (M2 law).
## Returns the new Brood or null (couldn't pay / bad caste / no capacity).
func lay_egg(caste: int = -1):
	if caste < 0:
		caste = default_caste
	if caste != AntState.Caste.WORKER and caste != AntState.Caste.SOLDIER \
			and caste != AntState.Caste.SCOUT:
		# M2 scope: queen/male castes are nuptial events only (design 3.5).
		return null
	if brood_count() >= brood_capacity:
		return null
	var cost: float = egg_cost(caste)
	if not granary.has_at_least(cost):
		return null  # cannot pay in full — no credit, no free eggs (M2 law)
	var paid: float = granary.withdraw(cost, "egg_laying")
	if paid < cost - 0.0001:
		return null  # law guard: never lay on a partial debit
	var b := Brood.new(next_brood_id, colony_id, caste, AntState.Species.FIRE, paid, 0)
	next_brood_id += 1
	brood.append(b)
	brood_records.append(b)
	total_eggs_laid += 1
	return b

## Living SCOUT adults + SCOUT brood — the SCOUT_CAP counts both (a scout is
## "bought" the moment its egg exists).
func scout_count() -> int:
	var count := 0
	for b in brood:
		if b.alive and b.caste == AntState.Caste.SCOUT:
			count += 1
	if sim != null:
		for ant in sim.ants.values():
			if ant.is_alive and ant.colony_id == colony_id \
					and ant.caste == AntState.Caste.SCOUT:
				count += 1
	return count

## Lay one SCOUT egg — the chem radar's eyes. Mirrors lay_egg exactly: pays
## FIRST (M2 law — no credit, no free eggs), capacity-gated, SCOUT_CAP-gated.
## Returns the new Brood or null (couldn't pay / no capacity / cap reached).
func lay_scout():
	if brood_count() >= brood_capacity:
		return null
	if scout_count() >= SCOUT_CAP:
		return null
	var cost: float = egg_cost(AntState.Caste.SCOUT)
	if not granary.has_at_least(cost):
		return null  # cannot pay in full — no credit, no free eggs (M2 law)
	var paid: float = granary.withdraw(cost, "egg_laying")
	if paid < cost - 0.0001:
		return null  # law guard: never lay on a partial debit
	var b := Brood.new(next_brood_id, colony_id, AntState.Caste.SCOUT,
		AntState.Species.FIRE, paid, 0)
	next_brood_id += 1
	brood.append(b)
	brood_records.append(b)
	total_eggs_laid += 1
	total_scouts_laid += 1
	return b

## The scout lay gate (chem radar P1), ticked by the sim next to the queen's
## own gate: one SCOUT egg every SCOUT_LAY_INTERVAL_TICKS when food allows,
## capped at SCOUT_CAP per colony. The interval is consumed only on a
## committed lay — a refused lay retries, it never silently skips.
func tick_scout_lay(delta: float, tick_count: int) -> void:
	if queen == null or not queen.alive:
		return
	if tick_count - scout_lay_last_tick < SCOUT_LAY_INTERVAL_TICKS:
		return
	var brood_item = lay_scout()
	if brood_item != null:
		scout_lay_last_tick = tick_count

## Advance the whole brood by one real tick. Matured larvae ask the sim to
## spawn the paid adult (caste fixed at laying). Returns adults spawned.
func tick_brood(delta: float, sim_ref) -> Array:
	var spawned_adults: Array = []
	if sim_ref == null:
		sim_ref = sim
	var feed_rate: float = larva_feed_per_window / maxf(larva_feed_window_s, 0.001)
	var still_alive: Array = []
	for b in brood:
		if not b.alive:
			continue
		b.stage_age += delta
		match b.stage:
			Brood.Stage.EGG:
				if b.stage_age >= egg_incubation_s:
					b.advance_stage()
				still_alive.append(b)
			Brood.Stage.LARVA:
				# Hunger accrues every tick; the granary feeds what it can.
				b.hunger += feed_rate * delta
				var want: float = minf(b.hunger, larva_feed_per_window)
				if want > 0.0 and granary.food > 0.0:
					var fed: float = granary.withdraw(want, "larva_feeding")
					b.hunger -= fed
					b.fed_total += fed
					total_larva_fed += fed
				if b.hunger >= larva_feed_per_window - 0.0001:
					# A full feeding window passed unfed: the larva starves.
					b.kill_starved()
					total_starved += 1
					dead_brood_ids[b.id] = true
					continue
				if b.stage_age >= larva_duration_s:
					b.advance_stage()
					still_alive.append(b)
				else:
					still_alive.append(b)
			Brood.Stage.PUPA:
				if b.stage_age >= pupa_duration_s:
					# EGG->LARVA->PUPA complete: spawn the paid adult.
					var ant = _spawn_adult(sim_ref, b)
					if ant != null:
						spawned_adults.append(ant)
						total_matured += 1
					# (adult not appended: it left the brood list)
				else:
					still_alive.append(b)
			_:
				still_alive.append(b)
	brood = still_alive
	return spawned_adults

## M2 LAW enforcement point. Refuses to spawn an adult the food never paid for.
func _spawn_adult(sim_ref, b: Brood):
	var cost: float = egg_cost(b.caste)
	if b.paid_food < cost - 0.0001:
		var msg: String = "M2 LAW VIOLATION: brood %d (caste %d) paid %.2f < cost %.2f" % [b.id, b.caste, b.paid_food, cost]
		m2_violations.append(msg)
		push_error(msg)
		return null  # the colony never spawns an ant food did not pay for
	return sim_ref.spawn_paid_ant(self, b.caste, b.species, nest_position, b.paid_food)

## Audit the M2 law + ledger reconciliation. Returns violation strings (empty = clean).
func audit_m2() -> Array[String]:
	var violations: Array[String] = []
	if not granary.ledger_reconciles():
		violations.append("granary ledger does not reconcile")
	# Every egg ever laid paid exactly its cost, no credit.
	var egg_debits: float = 0.0
	for b in brood_records:
		if b.paid_food < egg_cost(b.caste) - 0.0001:
			violations.append("brood %d paid %.2f < cost %.2f" % [b.id, b.paid_food, egg_cost(b.caste)])
		egg_debits += b.paid_food
	var tagged_eggs: float = granary.withdrawn_by_purpose.get("egg_laying", 0.0)
	if absf(tagged_eggs - egg_debits) > 0.001:
		violations.append("egg debit mismatch: ledger %.3f vs records %.3f" % [tagged_eggs, egg_debits])
	# Larva feeding debits match what larvae actually ate.
	var tagged_feed: float = granary.withdrawn_by_purpose.get("larva_feeding", 0.0)
	if absf(tagged_feed - total_larva_fed) > 0.001:
		violations.append("feeding debit mismatch: ledger %.3f vs eaten %.3f" % [tagged_feed, total_larva_fed])
	# Total debits == egg costs + feeding (adults + larvae + corpses all paid).
	if absf(granary.total_withdrawn - (egg_debits + total_larva_fed)) > 0.001:
		violations.append("total debits %.3f != paid costs %.3f" % [granary.total_withdrawn, egg_debits + total_larva_fed])
	# Every living brood-spawned adult carries its paid cost.
	if sim != null:
		for ant in sim.ants.values():
			if ant.from_brood and ant.colony_id == colony_id:
				if ant.paid_food < egg_cost(ant.caste) - 0.0001:
					violations.append("adult %d unpaid (paid %.2f)" % [ant.id, ant.paid_food])
	# Every death is permanent — IDs never reused.
	for b in brood:
		if not b.alive and not dead_brood_ids.has(b.id):
			violations.append("dead brood %d not marked dead" % b.id)
	violations.append_array(m2_violations)
	return violations
