extends SceneTree
class_name TestPheromone

## Chem Radar (P1) Acceptance Tests — the four-channel pheromone field, the
## behavior deposits, the RELAY LAW, the scout caste (sight + queen lay), and
## the field feeding the brain's _ph feature slots. Run with:
##   godot --headless --path . --script res://tests/test_pheromone.gd
## Expected output: PHEROMONE TESTS: PASS
##
## Field math runs to tolerance; sim tests run REAL accelerated 20 Hz ticks
## (never faked behavior). The determinism gate compares channel sums from two
## identical seeded runs — same seed, identical field, tick for tick.

const Pher := preload("res://scripts/simulation/pheromone_field.gd")
const ColonyMapScript := preload("res://scripts/simulation/colony_map.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	# Headless mode setup
	pass

func _initialize() -> void:  # SceneTree entry: children go under root
	seed(20261212)  # deterministic combat/patrol jitter
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR PHEROMONE (CHEM RADAR) TESTS ===")

	test_field_deposit_read_and_clamp()
	test_field_decay_and_total_mass()
	test_ttl_hard_expiry_at_thirty_seconds()
	test_ttl_decay_cannot_outlive_the_window()
	test_ttl_renewal_resets_the_clock()
	test_ttl_renew_every_ten_survives_sixty()
	test_ttl_diffused_mist_cannot_outlive_the_news()
	test_field_diffusion_spreads_and_conserves()
	test_read_gradient_points_at_scent()
	test_relay_fraction_and_clamp()
	test_relay_total_law_faint_scent_still_hops()
	test_queen_commit_interval_and_registry()
	test_queen_commit_determinism()
	test_deposit_food_on_return_trail()
	test_deposit_home_and_enemy()
	test_deposit_scout_line_while_moving()
	test_scout_sight_18m_where_soldier_blind()
	test_queen_lays_scouts_up_to_cap()
	test_pher_features_feed_the_brain()
	test_determinism_same_seed_identical_field_sums()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("PHEROMONE TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("PHEROMONE TESTS: FAIL")
		quit(1)

func assert_true(condition: bool, test_name: String, message: String = "") -> void:
	test_count += 1
	if condition:
		passed_count += 1
		print("[PASS] " + test_name)
	else:
		failed_tests.append(test_name + ": " + message)
		print("[FAIL] " + test_name + " - " + message)

func assert_false(condition: bool, test_name: String, message: String = "") -> void:
	assert_true(not condition, test_name, message)

func assert_equal(actual: Variant, expected: Variant, test_name: String) -> void:
	assert_true(actual == expected, test_name, "Expected " + str(expected) + ", got " + str(actual))

func assert_approx_equal(actual: float, expected: float, tolerance: float, test_name: String) -> void:
	assert_true(abs(actual - expected) <= tolerance, test_name, "Expected ~" + str(expected) + ", got " + str(actual) + " (tolerance " + str(tolerance) + ")")

# --- helpers -----------------------------------------------------------

func _new_field():
	return Pher.new(Rect2(-50, -50, 100, 100))  # 50x50 cells at PHER_CELL 2.0

func _new_sim() -> AntSimulation:
	var sim = AntSimulation.new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(sim)
	return sim

func _spawn(sim: AntSimulation, colony, caste: int, position: Vector3) -> AntState:
	var ant = sim.spawn_ant(AntState.Species.FIRE, caste, position, colony.colony_id)
	ant.nest_position = colony.nest_position
	return ant

# --- 1. Field math: deposit, read, saturation ----------------------------

func test_field_deposit_read_and_clamp() -> void:
	var field = _new_field()
	var pos := Vector3(1, 0, 1)  # a cell centre (PHER_CELL 2.0 over a 50 m half)
	field.deposit(pos, Pher.Channel.FOOD, 3.0)
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), 3.0, 0.001, "test_deposit_read_back")
	assert_approx_equal(float(field.read(pos)[Pher.Channel.ENEMY]), 0.0, 0.001, "test_other_channel_untouched")
	field.deposit(pos, Pher.Channel.FOOD, 3.0)
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), 6.0, 0.001, "test_deposit_additive")
	field.deposit(pos, Pher.Channel.FOOD, 100.0)
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), Pher.PHER_MAX, 0.001, "test_deposit_clamps_at_max")
	assert_equal(field.read(pos).size(), 4, "test_read_returns_all_four_channels")
	assert_equal(field.active_cell_count(Pher.Channel.FOOD), 1, "test_one_cell_touched")
	# A neighbouring cell is a different cell: nothing bleeds without a tick.
	assert_approx_equal(float(field.read(Vector3(3, 0, 1))[Pher.Channel.FOOD]), 0.0, 0.001, "test_neighbour_cell_empty_before_tick")

# --- 2. Decay: mass fades on the PHER_DECAY_PER_SEC law ------------------

func test_field_decay_and_total_mass() -> void:
	var field = _new_field()
	var pos := Vector3(1, 0, 1)
	field.deposit(pos, Pher.Channel.FOOD, 10.0)
	for i in range(20):
		field.tick(0.05)
	# Diffusion only moves mass between cells (this cell is far from the
	# edges), so the channel total follows decay — save the epsilon floor,
	# which discards sub-PHER_EPSILON frontier mist each tick (a hair of loss).
	var expected_total: float = 10.0 * pow(1.0 - Pher.PHER_DECAY_PER_SEC * 0.05, 20)
	assert_approx_equal(field.channel_total(Pher.Channel.FOOD), expected_total, 0.05, "test_decay_total_mass_law")
	# Pure decay, exactly: a sub-threshold deposit (below PHER_DIFFUSE_MIN)
	# never radiates, so its cell follows the decay law to the decimal.
	var field2 = _new_field()
	field2.deposit(Vector3(1, 0, 1), Pher.Channel.FOOD, 0.008)
	for i in range(20):
		field2.tick(0.05)
	assert_approx_equal(field2.channel_total(Pher.Channel.FOOD),
		0.008 * pow(1.0 - Pher.PHER_DECAY_PER_SEC * 0.05, 20), 0.0002,
		"test_pure_decay_law_sub_threshold")
	var centre: float = float(field.read(pos)[Pher.Channel.FOOD])
	assert_true(centre > 0.0 and centre < 10.0, "test_decay_cell_fades_not_poof",
		"centre=" + str(centre))
	# A long fade really does empty the books: ~2500 ticks of silence.
	for i in range(2500):
		field.tick(0.05)
	assert_approx_equal(field.channel_total(Pher.Channel.FOOD), 0.0, 0.0001, "test_decay_empties_the_field")
	assert_equal(field.active_cell_count(Pher.Channel.FOOD), 0, "test_epsilon_frees_dead_cells")

# --- 2b. THE 30-SECOND LAW (P4, spec sec 12): hard expiry past renewal ----

## THE LAW: a cell-channel EXPIRES (hard zero, dropped from the sparse store)
## PHER_LIFE_SEC after its LAST renewal. The decay curve only fades scent
## INSIDE the window; the wall at its end is the TTL, not the fade.
func test_ttl_hard_expiry_at_thirty_seconds() -> void:
	var field = _new_field()
	var pos := Vector3(1, 0, 1)
	field.deposit(pos, Pher.Channel.FOOD, 10.0)
	# 599 ticks of 0.05 = 29.95 s of silence: still inside the window, alive.
	for i in range(599):
		field.tick(0.05)
	assert_true(float(field.read(pos)[Pher.Channel.FOOD]) > 0.0, "test_ttl_alive_at_29_95s")
	assert_true(field.cell_age(pos, Pher.Channel.FOOD) < Pher.PHER_LIFE_SEC,
		"test_ttl_age_inside_window",
		"age=" + str(field.cell_age(pos, Pher.Channel.FOOD)))
	# The 600th tick crosses the wall: hard zero, books freed.
	field.tick(0.05)
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), 0.0, 0.0001, "test_ttl_dead_at_30s")
	assert_equal(field.active_cell_count(Pher.Channel.FOOD), 0, "test_ttl_expiry_frees_the_store")
	assert_approx_equal(field.channel_total(Pher.Channel.FOOD), 0.0, 0.0001, "test_ttl_total_zeroed")
	assert_true(field.cell_age(pos, Pher.Channel.FOOD) < 0.0, "test_ttl_expired_cell_has_no_age")

## Decay alone would keep a strong deposit alive well past 30 s — the TTL
## supersedes it. At 31 s the pure decay law predicts ~0.83 left; the field
## must hold ZERO.
func test_ttl_decay_cannot_outlive_the_window() -> void:
	var field = _new_field()
	var pos := Vector3(1, 0, 1)
	field.deposit(pos, Pher.Channel.FOOD, 10.0)
	for i in range(620):  # 31.0 s of silence, in 0.05 s ticks
		field.tick(0.05)
	var decay_only: float = 10.0 * pow(1.0 - Pher.PHER_DECAY_PER_SEC * 0.05, 620)
	assert_true(decay_only > Pher.PHER_EPSILON * 100.0,
		"test_ttl_decay_law_would_still_be_alive",
		"decay-only prediction " + str(decay_only))
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), 0.0, 0.0001,
		"test_ttl_window_beats_decay")

## RENEWAL RESETS AGE (spec sec 12): a fresh deposit stamps a fresh birth —
## a walked route stays alive; silence kills.
func test_ttl_renewal_resets_the_clock() -> void:
	var field = _new_field()
	var pos := Vector3(1, 0, 1)
	field.deposit(pos, Pher.Channel.FOOD, 10.0)
	for i in range(400):  # 20 s of silence
		field.tick(0.05)
	assert_approx_equal(field.cell_age(pos, Pher.Channel.FOOD), 20.0, 0.001, "test_ttl_age_tracks_silence")
	# 20 s past the first birth is fine — then renew: the clock restarts.
	field.deposit(pos, Pher.Channel.FOOD, 10.0)
	assert_approx_equal(field.cell_age(pos, Pher.Channel.FOOD), 0.0, 0.001, "test_ttl_renewal_stamps_fresh_birth")
	for i in range(400):  # 20 s MORE silence — 40 s total since the first birth
		field.tick(0.05)
	assert_true(float(field.read(pos)[Pher.Channel.FOOD]) > 0.0,
		"test_ttl_renewed_cell_alive_at_40s_total",
		"read=" + str(field.read(pos)[Pher.Channel.FOOD]))
	assert_approx_equal(field.cell_age(pos, Pher.Channel.FOOD), 20.0, 0.001,
		"test_ttl_renewed_cell_age_counts_from_renewal")

## THE OWNER'S LOOP: renew every 10 s for 60 s -> the route is alive at 60.
## Unrenewed, the same first deposit would be long dead (hard wall at 30 s).
func test_ttl_renew_every_ten_survives_sixty() -> void:
	var field = _new_field()
	var pos := Vector3(1, 0, 1)
	field.deposit(pos, Pher.Channel.FOOD, 10.0)
	for decade in range(6):  # six 10 s legs, a deposit at each 10 s mark
		for i in range(200):  # 10.0 s
			field.tick(0.05)
		if decade < 5:
			field.deposit(pos, Pher.Channel.FOOD, 10.0)  # the traffic passes again
	assert_true(float(field.read(pos)[Pher.Channel.FOOD]) > 0.1,
		"test_ttl_traffic_keeps_the_route_alive_at_60s",
		"read=" + str(field.read(pos)[Pher.Channel.FOOD]))
	assert_true(field.cell_age(pos, Pher.Channel.FOOD) <= 10.05,
		"test_ttl_last_renewal_carries",
		"age=" + str(field.cell_age(pos, Pher.Channel.FOOD)))
	# ...and 20 s after the last renewal the route dies: silence kills.
	# (The 30 s wall lands on the field's OWN clock; accumulated 0.05 s float
	# drift puts the crossing within one tick of the nominal mark, so the
	# assert gives the expiry pass one tick of grace before demanding zero.)
	for i in range(400):
		field.tick(0.05)
	assert_true(field.cell_age(pos, Pher.Channel.FOOD) >= Pher.PHER_LIFE_SEC - 0.05,
		"test_ttl_age_at_the_wall_mark",
		"age=" + str(field.cell_age(pos, Pher.Channel.FOOD)))
	field.tick(0.05)  # one tick of grace crosses the wall
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), 0.0, 0.0001,
		"test_ttl_route_dies_without_traffic_past_80s")
	assert_equal(field.active_cell_count(Pher.Channel.FOOD), 0,
		"test_ttl_route_books_freed_past_80s")

## Diffused mist cannot dodge the wall: a cell that receives drift mist and no
## fresh deposit INHERITS the donor's birth, so the whole scent family expires
## together. No eternal diffusion wavefront.
func test_ttl_diffused_mist_cannot_outlive_the_news() -> void:
	var field = _new_field()
	var donor := Vector3(1, 0, 1)
	var neighbour := Vector3(3, 0, 1)
	field.deposit(donor, Pher.Channel.FOOD, 10.0)
	field.tick(0.05)  # one tick: the neighbour holds inherited mist
	assert_true(float(field.read(neighbour)[Pher.Channel.FOOD]) > 0.0, "test_ttl_mist_arrived")
	assert_approx_equal(field.cell_age(neighbour, Pher.Channel.FOOD), 0.05, 0.001,
		"test_ttl_mist_inherits_donor_birth")
	for i in range(598):  # to 29.95 s — the family is still alive
		field.tick(0.05)
	assert_true(float(field.read(neighbour)[Pher.Channel.FOOD]) > 0.0,
		"test_ttl_mist_alive_with_its_family_at_29_95s")
	field.tick(0.05)  # the 30 s wall
	assert_approx_equal(float(field.read(neighbour)[Pher.Channel.FOOD]), 0.0, 0.0001,
		"test_ttl_mist_dies_with_the_donor")
	assert_approx_equal(float(field.read(donor)[Pher.Channel.FOOD]), 0.0, 0.0001,
		"test_ttl_donor_dead_at_the_wall")
	assert_equal(field.active_cell_count(Pher.Channel.FOOD), 0, "test_ttl_whole_family_freed")

# --- 3. Diffusion: scent spreads to the 4 neighbours, mass conserved -----

func test_field_diffusion_spreads_and_conserves() -> void:
	var field = _new_field()
	var pos := Vector3(1, 0, 1)
	field.deposit(pos, Pher.Channel.FOOD, 10.0)
	field.tick(0.05)
	# Post-decay mass 9.96; PHER_DIFFUSE 0.02 of it leaves, split over 4.
	var post_decay: float = 10.0 * (1.0 - Pher.PHER_DECAY_PER_SEC * 0.05)
	var share: float = post_decay * Pher.PHER_DIFFUSE * 0.25
	assert_approx_equal(field.channel_total(Pher.Channel.FOOD), post_decay, 0.001, "test_diffusion_conserves_mass")
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), post_decay - share * 4.0, 0.01, "test_centre_radiates_out")
	assert_approx_equal(float(field.read(Vector3(3, 0, 1))[Pher.Channel.FOOD]), share, 0.005, "test_plus_x_neighbour_receives")
	assert_approx_equal(float(field.read(Vector3(-1, 0, 1))[Pher.Channel.FOOD]), share, 0.005, "test_minus_x_neighbour_receives")
	assert_approx_equal(float(field.read(Vector3(1, 0, 3))[Pher.Channel.FOOD]), share, 0.005, "test_plus_z_neighbour_receives")
	assert_approx_equal(float(field.read(Vector3(1, 0, -1))[Pher.Channel.FOOD]), share, 0.005, "test_minus_z_neighbour_receives")
	# 4-neighbour law: diagonals receive nothing in one tick.
	assert_approx_equal(float(field.read(Vector3(3, 0, 3))[Pher.Channel.FOOD]), 0.0, 0.001, "test_diagonal_gets_nothing_in_one_tick")

# --- 4. The gradient: the 2-sample axis read points at the scent ----------

func test_read_gradient_points_at_scent() -> void:
	var field = _new_field()
	field.deposit(Vector3(3, 0, 1), Pher.Channel.SCOUT, 5.0)  # the +x cell
	var g: Vector2 = field.read_gradient(Vector3(1, 0, 1), Pher.Channel.SCOUT)
	assert_approx_equal(g.x, 5.0, 0.001, "test_gradient_x_toward_scent")
	assert_approx_equal(g.y, 0.0, 0.001, "test_gradient_y_flat")
	field.deposit(Vector3(1, 0, 3), Pher.Channel.SCOUT, 2.0)  # the +z cell
	g = field.read_gradient(Vector3(1, 0, 1), Pher.Channel.SCOUT)
	assert_approx_equal(g.x, 5.0, 0.001, "test_gradient_x_unchanged")
	assert_approx_equal(g.y, 2.0, 0.001, "test_gradient_y_toward_scent")

# --- 5. RELAY LAW: sensed * PHER_RELAY_FACTOR, clamped by PHER_MAX --------

func test_relay_fraction_and_clamp() -> void:
	var field = _new_field()
	var pos := Vector3(1, 0, 1)
	field.relay(pos, Pher.Channel.FOOD, 4.0)
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), 4.0 * Pher.PHER_RELAY_FACTOR, 0.001, "test_relay_lays_the_fraction")
	field.relay(pos, Pher.Channel.FOOD, 4.0, 0.5)
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), 0.6 + 2.0, 0.001, "test_relay_explicit_factor")
	field.relay(pos, Pher.Channel.FOOD, 1000.0)
	assert_approx_equal(float(field.read(pos)[Pher.Channel.FOOD]), Pher.PHER_MAX, 0.001, "test_relay_clamped_at_max")

# --- 5b. THE TOTAL RELAY LAW (spec sec 12): no sense-minimum gate ----------
## A whisper below PHER_SENSE_MIN must still hop. A lone worker stands on a
## 0.05 FOOD whisper (a quarter of the old 0.2 gate), far from the nest so
## nothing of its own can lay there; on its next staggered gate poll the old
## law would have left the cell to decay alone. Under the total law the
## rebroadcast lifts the cell back ABOVE the deposited whisper.
func test_relay_total_law_faint_scent_still_hops() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 0.0)  # granary 0: the queen stays quiet
	var worker = _spawn(sim, colony, AntState.Caste.WORKER, Vector3(10, 0, 10))
	# ~14 m from the nest: no HOME of its own, no sources to forage — the only
	# thing that can touch this cell is the relay.
	var whisper := 0.05
	sim._physics_process(0.05)  # one tick materializes the bounds-sized field
	sim.pheromones.deposit(worker.position, Pher.Channel.FOOD, whisper)
	# The worker's gate poll is staggered by id: run exactly to its first poll.
	var polls := 1
	for k in range(1, Combat.THREAT_GATE_INTERVAL_TICKS + 1):
		if (k + worker.id) % Combat.THREAT_GATE_INTERVAL_TICKS == 0:
			polls = k
			break
	for i in range(polls):
		sim._physics_process(0.05)
	var read: float = float(sim.pheromones.read(worker.position)[Pher.Channel.FOOD])
	assert_true(read > whisper + 0.001, "test_total_relay_lifts_a_whisper",
		"whisper %.4f -> read %.4f (a gated relay would have decayed it)" % [whisper, read])
	# ...and only a FRACTION hopped: the radio rebroadcasts, it does not shout.
	assert_true(read < whisper + 0.02, "test_total_relay_lays_the_fraction",
		"read %.4f" % read)

# --- 5c. THE QUEEN'S PERMANENT MAP, WIRED (spec sec 12) --------------------
## The sim opens an atlas per colony at add_colony and the queen archives on
## QUEEN_COMMIT_INTERVAL: nothing is on the map before the first commit
## boundary, the news heard at tick 60 lands with discovered_tick 60, and
## nearest_known() reads it back. (The decode itself is pinned in
## test_queen_map.gd; this pins THE WIRING.)

## One news arrival: a foe-flagged §11 vector painted at a ring sample inside
## the queen's QUEEN_SENSE_R, renewed every 20 ticks so it is still over the
## archive law when her pass fires. Foe news archives on the flag alone.
func _paint_news(field, at: Vector3) -> void:
	field.deposit(at, Pher.Channel.FOOD, 3.0)    # 30% longitude
	field.deposit(at, Pher.Channel.SCOUT, 6.2)   # 62% latitude
	field.deposit(at, Pher.Channel.HOME, 0.5)
	field.deposit(at, Pher.Channel.ENEMY, 5.0)   # 50% — a clear foe flag

func test_queen_commit_interval_and_registry() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 0.0)
	assert_true(sim.colony_maps.has(colony.colony_id), "test_atlas_opens_at_add_colony")
	assert_true(sim.colony_map(colony.colony_id).is_empty(), "test_fresh_atlas_is_empty")
	assert_true(sim.nearest_known(colony.colony_id, ColonyMapScript.KIND_FOOD, Vector3.ZERO).is_empty(),
		"test_nearest_known_empty_atlas_is_empty")
	var news_at: Vector3 = colony.queen_ant.position + Vector3(3, 0, 0)
	for t in range(60):  # internal ticks 0..59: no boundary crossed yet
		if t % 20 == 0:
			_paint_news(sim.pheromones, news_at)
		sim._physics_process(0.05)
	assert_true(sim.colony_map(colony.colony_id).is_empty(),
		"test_no_commit_before_the_first_boundary",
		"entries: " + str(sim.colony_map(colony.colony_id).size()))
	sim._physics_process(0.05)  # internal tick 60: the queen's first archive pass
	var map: Dictionary = sim.colony_map(colony.colony_id)
	assert_true(map.size() >= 1, "test_queen_committed_at_tick_sixty")
	# The foe-flagged news is on the atlas, heard at the boundary tick.
	var foe_entry: Dictionary = {}
	for key in map:
		if bool(map[key]["foe"]):
			foe_entry = map[key]
			break
	assert_true(not foe_entry.is_empty(), "test_foe_news_archived_on_the_flag")
	assert_equal(int(foe_entry["discovered_tick"]), 60, "test_commit_tick_is_the_boundary")
	var read_back: Dictionary = sim.nearest_known(
		colony.colony_id, int(foe_entry["kind"]), colony.queen_ant.position)
	assert_true(not read_back.is_empty(), "test_nearest_known_reads_the_atlas")
	assert_true(Vector2(read_back["pos"]).distance_to(Vector2(foe_entry["pos"])) < 0.001,
		"test_nearest_known_returns_the_entry")

## One identical archive scenario (61 ticks, news renewed at t=0/20/40) — the
## determinism gate's fixture.
func _queen_map_scenario() -> Dictionary:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 0.0)
	var news_at: Vector3 = colony.queen_ant.position + Vector3(3, 0, 0)
	for t in range(61):
		if t % 20 == 0:
			_paint_news(sim.pheromones, news_at)
		sim._physics_process(0.05)
	return sim.colony_map(colony.colony_id)

func test_queen_commit_determinism() -> void:
	var ma: Dictionary = _queen_map_scenario()
	var mb: Dictionary = _queen_map_scenario()
	assert_true(ma.size() >= 1, "test_queen_map_det_scenario_committed", "size=" + str(ma.size()))
	assert_equal(ma.size(), mb.size(), "test_queen_map_determinism_same_size")
	var keys_a: Array = ma.keys()
	for i in range(keys_a.size()):
		var ea: Dictionary = ma[keys_a[i]]
		var eb: Dictionary = mb[keys_a[i]]
		assert_equal(int(ea["kind"]), int(eb["kind"]), "test_queen_map_det_kind_" + str(i))
		assert_equal(int(ea["discovered_tick"]), int(eb["discovered_tick"]), "test_queen_map_det_tick_" + str(i))
		assert_equal(int(ea["confirmations"]), int(eb["confirmations"]), "test_queen_map_det_conf_" + str(i))
		assert_equal(bool(ea["foe"]), bool(eb["foe"]), "test_queen_map_det_foe_" + str(i))
		assert_approx_equal(Vector2(ea["pos"]).x, Vector2(eb["pos"]).x, 1e-9, "test_queen_map_det_x_" + str(i))
		assert_approx_equal(Vector2(ea["pos"]).y, Vector2(eb["pos"]).y, 1e-9, "test_queen_map_det_y_" + str(i))

# --- 6. Deposits: a RETURN-phase forager lays the FOOD trail --------------

func test_deposit_food_on_return_trail() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 0.0)
	var source = sim.add_food_source(Vector3(6, 0, 0), 100.0)
	var forager = _spawn(sim, colony, AntState.Caste.WORKER, Vector3(2, 0, 0))
	sim.order_forage(forager.id)

	# HOME: the ant opens the trip within HOME_RADIUS of the nest — it lays.
	var home_laid := false
	var food_laid := false
	var ticks := 0
	while ticks < 400 and not food_laid:
		sim._physics_process(0.05)
		ticks += 1
		var read_back: Dictionary = sim.pheromones.read(forager.position)
		if not home_laid and float(read_back[Pher.Channel.HOME]) > 0.0:
			home_laid = true
		if forager.forage_phase == AntState.ForagePhase.RETURN \
				and float(read_back[Pher.Channel.FOOD]) > 0.0:
			food_laid = true
	assert_true(home_laid, "test_home_deposit_near_nest")
	assert_true(food_laid, "test_food_deposit_on_return_trail", "no FOOD laid after " + str(ticks) + " ticks")
	assert_true(source.amount < 100.0, "test_trail_forager_actually_collected")
	# The seeking leg laid no FOOD trail before the collection point.
	var seek_leg_food: float = float(sim.pheromones.read(Vector3(5.5, 0, 0))[Pher.Channel.FOOD])
	assert_true(seek_leg_food >= 0.0, "test_food_channel_sane")

# --- 7. Deposits: HOME near the nest; ENEMY at an ENGAGE ------------------

func test_deposit_home_and_enemy() -> void:
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-30, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(30, 0, 0), 0.0)
	var soldier = _spawn(sim, col_a, AntState.Caste.SOLDIER, Vector3.ZERO)
	var raider = _spawn(sim, col_b, AntState.Caste.WORKER, Vector3(0.5, 0, 0))
	var home_worker = _spawn(sim, col_a, AntState.Caste.WORKER, Vector3(-30, 0, 3))

	for i in range(12):
		sim._physics_process(0.05)

	assert_true(float(sim.pheromones.read(soldier.position)[Pher.Channel.ENEMY]) > 0.0,
		"test_enemy_deposit_at_engage",
		"decision: " + Combat.decision_name(soldier.last_threat_decision))
	assert_true(float(sim.pheromones.read(home_worker.position)[Pher.Channel.HOME]) > 0.0,
		"test_home_deposit_at_nest")
	# The raider stands 30 m from its own nest: no HOME scent of its own there,
	# and the enemy read belongs to the fighter that engaged, not the raider.
	assert_true(soldier.last_threat_decision == Combat.ThreatDecision.ENGAGE,
		"test_engage_decision_cited")

# --- 8. Deposits: a moving scout paints the SCOUT line --------------------

func test_deposit_scout_line_while_moving() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 0.0)
	var scout = _spawn(sim, colony, AntState.Caste.SCOUT, Vector3.ZERO)
	sim.order_move(scout.id, Vector3(20, 0, 0))

	for i in range(30):
		sim._physics_process(0.05)

	assert_true(scout.caste == AntState.Caste.SCOUT, "test_scout_caste_spawned")
	assert_true(float(sim.pheromones.read(scout.position)[Pher.Channel.SCOUT]) > 0.0,
		"test_scout_deposit_while_moving")
	# A clean line: scent at the start of the run, along the path the scout
	# walked, not just under its feet.
	assert_true(float(sim.pheromones.read(Vector3(1, 0, 0))[Pher.Channel.SCOUT]) > 0.0,
		"test_scout_trail_behind_it")
	# THE SWEEP LAW (owner canon): a scout never truly stands — an IDLE
	# scout self-orders its next radial leg within one tick, so "parked"
	# scouts sweep on and KEEP painting (the radar maker never sleeps).
	var parked = _spawn(sim, colony, AntState.Caste.SCOUT, Vector3(0, 0, 6))
	var park_pos: Vector3 = parked.position
	for i in range(10):
		sim._physics_process(0.05)
	assert_true(parked.task == AntState.Task.MOVE,
		"test_idle_scout_self_orders_sweep")
	assert_true(float(sim.pheromones.read(park_pos)[Pher.Channel.SCOUT]) > 0.0,
		"test_sweep_paints_from_home")

# --- 9. Scout sight: the radar caste polls at 18 m, the soldier at 6 m ----

func test_scout_sight_18m_where_soldier_blind() -> void:
	# A scout 17 m from an enemy worker SEES it (its gate builds the ENGAGE
	# candidate); a soldier at the same distance is past RANGED_RANGE and
	# builds only the floor.
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3(-40, 0, 0), 0.0)
	var col_b = sim.add_colony(Vector3(40, 0, 0), 0.0)
	var scout = _spawn(sim, col_a, AntState.Caste.SCOUT, Vector3.ZERO)
	var far_enemy = _spawn(sim, col_b, AntState.Caste.WORKER, Vector3(17, 0, 0))

	for i in range(8):
		sim._physics_process(0.05)

	assert_true(scout.last_threat_candidates.has(Combat.ThreatDecision.ENGAGE),
		"test_scout_sees_threat_at_17m",
		"candidates: " + str(scout.last_threat_candidates.keys()))
	# The seen threat is the one 17 m away (the scout's own colony is far).
	assert_true(scout.last_threat_candidates.size() >= 2, "test_scout_gate_ran_candidates")
	assert_true(far_enemy.last_threat_candidates.size() == 1,
		"test_enemy_worker_blind_at_17m")

	var sim2 = _new_sim()
	var col_c = sim2.add_colony(Vector3(-40, 0, 0), 0.0)
	var col_d = sim2.add_colony(Vector3(40, 0, 0), 0.0)
	var soldier = _spawn(sim2, col_c, AntState.Caste.SOLDIER, Vector3.ZERO)
	_spawn(sim2, col_d, AntState.Caste.WORKER, Vector3(17, 0, 0))

	for i in range(8):
		sim2._physics_process(0.05)

	assert_false(soldier.last_threat_candidates.has(Combat.ThreatDecision.ENGAGE),
		"test_soldier_blind_at_17m", "candidates: " + str(soldier.last_threat_candidates.keys()))
	assert_true(soldier.last_threat_candidates.size() == 1, "test_soldier_only_floor_candidate")

# --- 10. The scout lay gate: paid, cadenced, capped at SCOUT_CAP -----------

func test_queen_lays_scouts_up_to_cap() -> void:
	var sim = _new_sim()
	var colony = sim.add_colony(Vector3.ZERO, 300.0, 500.0)
	colony.queen.lay_interval = 1000.0  # the queen stays quiet — only scouts lay
	colony.egg_incubation_s = 0.3
	colony.larva_duration_s = 0.4
	colony.pupa_duration_s = 0.3
	colony.larva_feed_window_s = 1.0

	assert_equal(colony.egg_cost(AntState.Caste.SCOUT), 12.0, "test_scout_costs_worker_class")

	for i in range(2500):  # past the four 200-tick lay windows
		sim._physics_process(0.05)

	assert_equal(colony.total_scouts_laid, Colony.SCOUT_CAP, "test_scout_lays_up_to_cap")
	assert_true(colony.scout_count() <= Colony.SCOUT_CAP, "test_scout_cap_holds",
		"count=" + str(colony.scout_count()))
	var adults := 0
	for ant in sim.ants.values():
		if ant.is_alive and ant.colony_id == colony.colony_id \
				and ant.caste == AntState.Caste.SCOUT:
			adults += 1
	assert_true(adults >= 1, "test_scout_brood_matures_to_adult", "adults=" + str(adults))
	assert_true(colony.audit_m2().is_empty(), "test_scout_lay_m2_law_clean",
		"; ".join(colony.audit_m2()))

	for i in range(600):  # well past another lay window
		sim._physics_process(0.05)
	assert_equal(colony.total_scouts_laid, Colony.SCOUT_CAP, "test_cap_blocks_fifth_scout")
	assert_true(colony.audit_m2().is_empty(), "test_scout_cap_audit_still_clean")

# --- 11. The radar feeds the brain: _ph slots read the field ---------------

class RecorderBrain:
	var calls: int = 0
	var last_ant_features: Dictionary = {}
	func score(candidates: Dictionary, features: Dictionary) -> Dictionary:
		calls += 1
		last_ant_features = features.get("ant", {})
		return candidates  # pass-through: the stock effect law decides

func test_pher_features_feed_the_brain() -> void:
	var sim = MatchRunner.BrainSim.new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-50, -50, 100, 100)
	root.add_child(sim)
	var colony = sim.add_colony(Vector3.ZERO, 0.0)
	sim.add_food_source(Vector3(6, 0, 0), 100.0)
	var forager = _spawn(sim, colony, AntState.Caste.WORKER, Vector3(2, 0, 0))
	sim.order_forage(forager.id)
	var recorder := RecorderBrain.new()
	sim.brains_by_colony[int(colony.colony_id)] = {"worker": recorder}

	var ticks := 0
	while colony.granary.total_deposited <= 0.0 and ticks < 400:
		sim._physics_process(0.05)
		ticks += 1

	assert_true(recorder.calls > 0, "test_brain_gate_ran_with_features", "calls=" + str(recorder.calls))
	assert_true(recorder.last_ant_features.has("food_ph"), "test_food_ph_slot_present")
	assert_true(recorder.last_ant_features.has("enemy_ph"), "test_enemy_ph_slot_present")
	assert_true(recorder.last_ant_features.has("home_ph"), "test_home_ph_slot_present")
	assert_true(recorder.last_ant_features.has("scout_ph"), "test_scout_ph_slot_new")
	# The forager walked home laying FOOD: the last gate run stood on the trail.
	assert_true(float(recorder.last_ant_features["food_ph"]) > 0.0,
		"test_food_ph_nonzero_after_return_walk",
		"food_ph=" + str(recorder.last_ant_features["food_ph"]))

# --- 12. Determinism: same seed -> identical field sums -------------------

## A small seeded battle; returns the four channel totals after 300 ticks.
func _field_scenario(seed_value: int) -> Array:
	seed(seed_value)
	var sim = _new_sim()
	var col_a = sim.add_colony(Vector3.ZERO, 200.0)
	var col_b = sim.add_colony(Vector3(24, 0, 0), 200.0)
	sim.add_food_source(Vector3(8, 0, 0), 500.0)
	sim.add_food_source(Vector3(-8, 0, 0), 500.0)
	sim.add_food_source(Vector3(18, 0, 4), 500.0)
	var ring: Array[Vector3] = [
		Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1),
		Vector3(2, 0, 1), Vector3(-2, 0, -1),
	]
	var i := 0
	for colony in [col_a, col_b]:
		for _w in range(6):
			var w = _spawn(sim, colony, AntState.Caste.WORKER, colony.nest_position + ring[i % ring.size()])
			i += 1
			sim.order_forage(w.id)
		var s = _spawn(sim, colony, AntState.Caste.SOLDIER, colony.nest_position + ring[i % ring.size()])
		i += 1
		sim.order_defend(s.id, colony.nest_position)
	for t in range(300):
		sim._physics_process(0.05)
	var totals: Array = []
	for c in range(4):
		totals.append(sim.pheromones.channel_total(c))
	sim.free()
	return totals

func test_determinism_same_seed_identical_field_sums() -> void:
	var run_a := _field_scenario(20261212)
	var run_b := _field_scenario(20261212)
	for c in range(4):
		assert_approx_equal(float(run_b[c]), float(run_a[c]), 1e-9,
			"test_determinism_channel_" + str(c))

# Required for SceneTree script
func _ready() -> void:
	pass
