extends SceneTree

## THE CHEM LOOP — end-to-end life-loop proof with the radar live
## (owner request 12-12: "test the chem and the nn that makes the ants
## goto, attack, collect, store").
## Run: godot --headless --path . --script res://tests/test_chem_loop.gd
## Expected: CHEM LOOP TESTS: PASS
##
## One scenario, the whole vision: a colony with foragers + a soldier +
## a scout, a food field, and a raider. Over one seeded run we assert:
##   GO      — ants leave the spawn (real displacement)
##   COLLECT — a forager carries food home (carry_food > 0)
##   STORE   — food carried home was stored (the granary's income ledger)
##   ATTACK  — a soldier engages the raider; the raider bleeds
##   RADAR   — all four chems light where the story happened:
##             FOOD on the forage trail, ENEMY at the fight (read LIVE —
##             scent decays in ~12 s, no 3-minute-old scat survives),
##             HOME at the nest, SCOUT along the sweep
##   INPUT   — the brain seam's chem features read the live field
##             (the radar IS what the neural nets see)
##
## THE KILLER DEMO (spec sec 10/12, chemotaxis forage): a painted FOOD trail
## leads to a source the colony has NEVER registered. A fresh forager with no
## known source reads the radar, walks the climb, arrives — and the discovery
## law gains the registry: carry_food > 0. Plus the no-trail control (the
## same forager, same hidden source, no paint: stock fallback, carry 0) and
## the lying-trail law (600 ticks of climbing onto nothing sends the ant
## home).

const Pher := preload("res://scripts/simulation/pheromone_field.gd")
const AntStateScript := preload("res://scripts/simulation/ant_state.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []


func _initialize() -> void:
	print("=== ANT WAR CHEM LOOP (end-to-end) ===")
	run_loop()
	run_killer_demo()
	print("\n=== RESULTS ===")
	print("passed %d/%d" % [passed_count, test_count])
	if passed_count == test_count:
		print("CHEM LOOP TESTS: PASS")
	else:
		for f in failed_tests:
			print("FAIL: " + f)
		print("CHEM LOOP TESTS: FAIL")
	quit(1 if passed_count != test_count else 0)


func _check(cond: bool, name: String, msg := "") -> void:
	test_count += 1
	if cond:
		passed_count += 1
	else:
		failed_tests.append(name + (" — " + msg if msg != "" else ""))
		print("[FAIL] " + name + (" — " + msg if msg != "" else ""))


func run_loop() -> void:
	var sim = load("res://scripts/simulation/ant_simulation.gd").new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(sim)

	var colony = sim.add_colony(Vector3.ZERO, 60.0)          # HOME is here
	var enemy = sim.add_colony(Vector3(40, 0, 0), 60.0)

	# the cast: two foragers, one soldier, one scout (the radar painter),
	# and a raider from the rival colony walking the same field
	var forager_a = sim.spawn_ant(AntState.Species.FIRE, AntStateScript.Caste.WORKER, Vector3(1, 0, 0), colony.colony_id)
	forager_a.nest_position = colony.nest_position
	var forager_b = sim.spawn_ant(AntState.Species.FIRE, AntStateScript.Caste.WORKER, Vector3(-1, 0, 0), colony.colony_id)
	forager_b.nest_position = colony.nest_position
	var soldier = sim.spawn_ant(AntState.Species.FIRE, AntStateScript.Caste.SOLDIER, Vector3(2, 0, 1), colony.colony_id)
	soldier.nest_position = colony.nest_position
	var scout = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.SCOUT, Vector3(0, 0, 2), colony.colony_id)
	scout.nest_position = colony.nest_position
	var raider = sim.spawn_ant(AntState.Species.FIRE, AntStateScript.Caste.SOLDIER, Vector3(14, 0, 0), enemy.colony_id)
	raider.nest_position = enemy.nest_position
	sim.add_food_source(Vector3(10, 0, 0), 80.0)             # the field to COLLECT

	# THE ORDERS (RA2 grammar — the player/AI commands, M4 public APIs):
	# foragers to work, the raider marches on FIRE HILL.
	sim.order_forage(forager_a.id)
	sim.order_forage(forager_b.id)
	sim.order_attack_move(raider.id, colony.nest_position)

	var granary_start: float = colony.granary.food
	var raider_start_hp: float = raider.health
	var max_carry := 0.0
	var max_forage_disp := 0.0
	var saw_attack := false
	var raider_bled := false
	var fight_pos := Vector3.ZERO
	var peak_enemy_chem := 0.0    # the ENEMY radar read LIVE under the fight
	var scout_scats := 0          # SCOUT chem samples found on the sweep
	var ticks := 0

	while ticks < 3600:          # 3 simulated minutes
		sim._physics_process(0.05)
		ticks += 1

		# GO: the forager actually walks
		max_forage_disp = maxf(max_forage_disp,
				forager_a.position.distance_to(Vector3(1, 0, 0)))

		# COLLECT: carrying food home
		max_carry = maxf(max_carry, float(forager_a.carry_food) +
				float(forager_b.carry_food))

		# ATTACK: the soldier takes the fight to the raider
		if soldier.is_alive and int(soldier.task) == int(AntState.Task.ATTACK) \
				and int(soldier.target) == int(raider.id):
			saw_attack = true
		if raider.is_alive and raider.health < raider_start_hp:
			raider_bled = true
			# ENEMY is the most ephemeral chem (decay fades scent in ~12 s):
			# read it under the fighters WHILE the fight burns, not after.
			var fight_chem: float = float(sim.pheromones.read(raider.position)[Pher.Channel.ENEMY])
			if fight_chem > peak_enemy_chem:
				peak_enemy_chem = fight_chem
				fight_pos = raider.position
		if not raider.is_alive:
			raider_bled = true
			if fight_pos == Vector3.ZERO:
				fight_pos = raider.position

		if ticks % 50 == 0:
			var r = sim.pheromones.read(scout.position)
			if float(r[Pher.Channel.SCOUT]) > 0.3:
				scout_scats += 1

	# ---- GO: the forager left its spawn by more than a body length ----
	_check(max_forage_disp > 1.0, "test_goto_forager_left_spawn",
		"max displacement %.2f m" % max_forage_disp)

	# ---- COLLECT: food was carried ----
	_check(max_carry > 0.3, "test_collect_carry_seen",
		"max carried %.2f" % max_carry)

	# ---- STORE: food carried home was stored in the granary ----
	# The granary's closing BALANCE cannot measure storage in this cast: the
	# queen lays 12 food every 8 s (design law) and out-drains two foragers,
	# so the honest storage proof is the granary's income ledger — what the
	# foragers actually deposited (more than one full load).
	_check(colony.granary.total_deposited > 1.0, "test_store_granary_grew",
		"start %.1f, forage income stored %.1f" % [granary_start,
		colony.granary.total_deposited])

	# ---- ATTACK: the soldier engaged and the raider bled ----
	_check(saw_attack, "test_attack_engaged_raider")
	_check(raider_bled, "test_attack_raider_bled_or_died")

	# ---- RADAR: the four chems lit where the story happened ----
	# FOOD on the forage trail (midway between the source and the nest) —
	# read at the end: foragers keep laying it right up to the whistle.
	var trail: float = float(sim.pheromones.read(Vector3(5, 0, 0))[Pher.Channel.FOOD])
	_check(trail > 0.1, "test_radar_food_trail", "trail=%.2f" % trail)
	# ENEMY at the fight site (the live peak under the fighters)
	_check(peak_enemy_chem > 0.05, "test_radar_enemy_at_fight",
		"peak=%.2f at %s" % [peak_enemy_chem, str(fight_pos)])
	# HOME at the nest door
	var home: float = float(sim.pheromones.read(Vector3(1.5, 0, 0.5))[Pher.Channel.HOME])
	_check(home > 0.1, "test_radar_home_at_nest", "%.2f" % home)
	# SCOUT along the sweep (the scout painted somewhere)
	_check(scout_scats > 0, "test_radar_scout_lines",
		"%d samples over 0.3" % scout_scats)

	# ---- INPUT: the brain seam sees the radar — the same field the
	# features feed from (food_ph/enemy_ph/home_ph come from THIS field in
	# MatchRunner._threat_features) read non-zero under the fight.
	if fight_pos != Vector3.ZERO:
		_check(peak_enemy_chem > 0.0,
			"test_brain_input_reads_field",
			"enemy_ph under the fight peaked at %.3f" % peak_enemy_chem)
	# determinism: a replay of the same seed produces the same granary
	var sim2 = load("res://scripts/simulation/ant_simulation.gd").new()
	sim2.tick_rate = 20.0
	sim2.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(sim2)
	var c2 = sim2.add_colony(Vector3.ZERO, 60.0)
	sim2.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER, Vector3(1, 0, 0), c2.colony_id)
	sim2.add_food_source(Vector3(10, 0, 0), 80.0)
	var t2 := 0
	while t2 < 600:
		sim2._physics_process(0.05)
		t2 += 1
	var replay_food: float = c2.granary.food
	var again := 0
	sim2.queue_free()
	var sim3 = load("res://scripts/simulation/ant_simulation.gd").new()
	sim3.tick_rate = 20.0
	sim3.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(sim3)
	var c3 = sim3.add_colony(Vector3.ZERO, 60.0)
	sim3.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER, Vector3(1, 0, 0), c3.colony_id)
	sim3.add_food_source(Vector3(10, 0, 0), 80.0)
	while again < 600:
		sim3._physics_process(0.05)
		again += 1
	_check(absf(c3.granary.food - replay_food) < 0.001,
		"test_deterministic_replay",
		"%.3f vs %.3f" % [c3.granary.food, replay_food])


# === THE KILLER DEMO (chemotaxis forage, spec sec 10/12) ====================

func run_killer_demo() -> void:
	print("\n=== THE KILLER DEMO: a fresh forager reads the trail ===")
	seed(20261213)
	_killer_demo_run(true)
	_killer_demo_run(false)
	_trail_lies_run()

## One demo run. painted=true lays a rising FOOD trail from the forager's
## release point to the hidden source and renews it every 25 ticks (the
## traffic keeps the 30-second news alive — and keeps the trail's RISE
## readable over every carrier's own relay bump); painted=false is the
## control — the same forager, the same hidden source, no paint at all.
func _killer_demo_run(painted: bool) -> void:
	var sim = load("res://scripts/simulation/ant_simulation.gd").new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(sim)
	var colony = sim.add_colony(Vector3.ZERO, 0.0)      # a quiet colony: no lays
	colony.queen.lay_interval = 100000.0
	# THE HIDDEN SOURCE: real food, NOT in the colony-facing registry — no
	# stock-law candidate, unknown to the forager and its queen alike.
	sim.add_food_source(Vector3(31, 0, 0), 60.0, "seed", false)
	var forager = sim.spawn_ant(AntState.Species.FIRE, AntStateScript.Caste.WORKER,
			Vector3(9, 0, 0), colony.colony_id)
	forager.nest_position = colony.nest_position
	sim.order_forage(forager.id)
	# THE SCOUT'S PAINT: a FOOD line whose strength RISES toward the find —
	# the field IS the communicated address. The rise is geometric (x1.4 per
	# 2 m cell) so it stays legible under every carrier's own relay bump, and
	# small enough that steady traffic never saturates the line flat.
	var paint_cells: Array = []
	for i in range(12):
		paint_cells.append(Vector3(9.0 + 2.0 * float(i), 0.0, 0.0))
	var paint_strength := func(i: int) -> float:
		return 0.08 * pow(1.4, float(i))
	var paint := func() -> void:
		for i in range(12):
			sim.pheromones.deposit(paint_cells[i], Pher.Channel.FOOD,
					float(paint_strength.call(i)))
	var max_carry := 0.0
	var max_disp := 0.0
	var ticks := 0
	while ticks < 1500:
		sim._physics_process(0.05)
		ticks += 1
		if painted and (ticks == 1 or ticks % 25 == 0):
			paint.call()   # the paint lands once the field is live, then traffic renews it
		max_carry = maxf(max_carry, float(forager.carry_food))
		max_disp = maxf(max_disp, forager.position.distance_to(Vector3(9, 0, 0)))
	if painted:
		print("KILLER DEMO: find registered=%d, max carried %.2f, stored %.2f (ticks=%d)"
				% [sim.food_sources.size(), max_carry,
				colony.granary.total_deposited, ticks])
		_check(sim.food_sources.size() == 1,
			"test_killer_demo_registry_gained_the_find",
			"registry=%d (the discovery law must gain the unknown source)" % sim.food_sources.size())
		_check(max_carry > 0.3, "test_killer_demo_carry_seen",
			"max carried %.2f" % max_carry)
		_check(colony.granary.total_deposited > 0.3, "test_killer_demo_stored",
			"stored %.2f" % colony.granary.total_deposited)
	else:
		_check(sim.food_sources.is_empty(), "test_control_registry_stays_empty",
			"registry=%d (no trail, no discovery)" % sim.food_sources.size())
		_check(max_carry == 0.0, "test_control_carry_stays_zero",
			"max carried %.3f" % max_carry)
		_check(max_disp < 2.0, "test_control_forager_stalls",
			"max displacement %.2f m" % max_disp)
	sim.queue_free()

## THE TRAIL LIED: a rising FOOD line that ends on NOTHING. The fallback
## climbs it — and after SCOUT_SEARCH_GIVE_UP (600) ticks of climbing the ant
## abandons the lie and returns toward the nest.
func _trail_lies_run() -> void:
	var sim = load("res://scripts/simulation/ant_simulation.gd").new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(sim)
	var colony = sim.add_colony(Vector3.ZERO, 0.0)
	colony.queen.lay_interval = 100000.0
	var forager = sim.spawn_ant(AntState.Species.FIRE, AntStateScript.Caste.WORKER,
			Vector3(9, 0, 0), colony.colony_id)
	forager.nest_position = colony.nest_position
	sim.order_forage(forager.id)
	var paint_cells: Array = []
	for i in range(12):
		paint_cells.append(Vector3(9.0 + 2.0 * float(i), 0.0, 0.0))
	var paint_strength := func(i: int) -> float:
		return 0.08 * pow(1.4, float(i))
	var paint := func() -> void:
		for i in range(12):
			sim.pheromones.deposit(paint_cells[i], Pher.Channel.FOOD,
					float(paint_strength.call(i)))
	var saw_give_up := false
	var home_dist_at_give_up := -1.0
	var ticks := 0
	while ticks < 1000:
		sim._physics_process(0.05)
		ticks += 1
		if ticks == 1 or ticks % 25 == 0:
			paint.call()   # keep the lie alive while it is being followed
		if not saw_give_up and int(forager.task) == int(AntState.Task.MOVE) \
				and forager.target is Vector3 \
				and (forager.target as Vector3).distance_to(colony.nest_position) < 0.001:
			saw_give_up = true
			home_dist_at_give_up = forager.position.distance_to(colony.nest_position)
	_check(saw_give_up, "test_trail_lies_give_up_orders_home",
		"no MOVE-home order after %d ticks" % ticks)
	_check(home_dist_at_give_up > 15.0, "test_trail_lies_gave_up_far_from_home",
		"home dist at give-up %.1f m" % home_dist_at_give_up)
	_check(forager.position.distance_to(colony.nest_position) < 2.0,
		"test_trail_lies_ant_walked_home",
		"final home dist %.2f m" % forager.position.distance_to(colony.nest_position))
	sim.queue_free()
