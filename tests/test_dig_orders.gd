extends SceneTree
class_name TestDigOrders

## DIG ORDERS Acceptance Tests (slice SLICE-B) — the missing RTS verb: the
## player marks ground (CTRL+RMB, world side) and ants excavate (sim side).
## Run with:
##   godot --headless --path . --script res://tests/test_dig_orders.gd
## Expected output: DIG ORDERS TESTS: PASS
##
## Covers:
##   - the cutaway join mapping law (grid cell ↔ sim plane, ONE authority)
##   - order_dig (surface grammar: column + depth, round-robin deal)
##   - order_dig_cell (underground grammar: one exact cell)
##   - the real Task.DIG: walk to the face, carve on the DIG cadence, FIFO
##     queue drain, completion back to IDLE
##   - the grid's own laws honored: bedrock refuses without stalling, spoil
##     lands at the colony nest mound, audit_dig() stays clean
##   - M4 law: order_api_calls counts, ColonyAI audit_no_cheat stays clean
##   - interruption: leaving the task drops the dig queue (no stale digging)
##   - headless law: no attached grid → no digging, nothing crashes
##   - determinism: same seed + same orders → the same carve sequence

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")
const ColonyAIScript := preload("res://scripts/simulation/colony_ai.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []


func _init() -> void:
	pass


func _initialize() -> void:  # SceneTree entry
	seed(20261212)  # deterministic jitter (patrol etc. — none should fire here)
	run_tests()


func run_tests() -> void:
	print("=== ANT WAR DIG ORDERS TESTS ===")

	test_mapping_law_and_null_grid_sentinels()
	test_order_dig_queues_column_round_robin_and_counts()
	test_order_dig_skips_open_cells()
	test_order_dig_cell_exact_grammar()
	test_dig_cadence_carves_at_face()
	test_dig_queue_drains_fifo_then_idle()
	test_bedrock_refuses_without_stall()
	test_spoil_lands_at_the_nest_mound()
	test_interrupt_clears_the_dig_queue()
	test_no_attach_no_dig()
	test_m4_audit_clean()
	test_determinism_same_seed_same_carves()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("DIG ORDERS TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("DIG ORDERS TESTS: FAIL")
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
	assert_true(actual == expected, test_name,
		"Expected " + str(expected) + ", got " + str(actual))


# --- helpers -----------------------------------------------------------

## A headless sim with a world-side grid injected, plus a colony whose nest
## sits at the player mound column (sim x −12 → grid col 20, the hybrid join).
## Returns [sim, grid, colony].
func _new_dig_sim(nest_sim_x: float = -12.0):
	var sim = AntSimulation.new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-60, -60, 120, 120)
	var grid = DigGridScript.new()
	sim.attach_dig_grid(grid)
	var colony = sim.add_colony(Vector3(nest_sim_x, 0.0, 0.0), 300.0, 500.0)
	root.add_child(sim)
	return [sim, grid, colony]


func _tick(sim, n: int) -> void:
	for i in range(n):
		sim._physics_process(0.05)   # exactly one 20 Hz tick per call


func _ant(sim, colony, pos: Vector3) -> AntState:
	return sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER, pos,
		colony.colony_id)


# --- 1. the mapping law ---------------------------------------------------

func test_mapping_law_and_null_grid_sentinels() -> void:
	# With a grid: the dig_grid cell law mirrored to the sim plane (vault
	# centred on the sim plane: col x ↔ (x + 0.5)·CELL − 32, row y ↔ −(y+0.5)).
	var parts = _new_dig_sim()
	var sim = parts[0]
	var cell_pos: Vector3 = sim.dig_cell_position(Vector2i(0, 0))
	assert_true(cell_pos.distance_to(Vector3(-31.5, 0.0, -0.5)) < 0.0001,
		"test_cell_position_row0_col0")
	var cell_pos_far: Vector3 = sim.dig_cell_position(Vector2i(63, 31))
	assert_true(cell_pos_far.distance_to(Vector3(31.5, 0.0, -31.5)) < 0.0001,
		"test_cell_position_last_cell")
	assert_equal(sim.dig_column_at(-32.0), 0, "test_column_left_edge")
	assert_equal(sim.dig_column_at(-11.5), 20, "test_column_at_nest")
	assert_equal(sim.dig_column_at(31.9), 63, "test_column_right_edge")
	assert_equal(sim.dig_column_at(999.0), 63, "test_column_clamped_high")
	assert_equal(sim.dig_column_at(-999.0), 0, "test_column_clamped_low")
	assert_equal(sim.dig_row_at(-0.5), 0, "test_row_surface")
	assert_equal(sim.dig_row_at(-6.5), 6, "test_row_six_deep")
	assert_equal(sim.dig_row_at(0.4), 0, "test_row_sky_clamps_to_surface")
	assert_equal(sim.dig_row_at(-999.0), DigGridScript.DEPTH - 1,
		"test_row_clamped_to_depth")
	var cell: Vector2i = sim.dig_cell_at(-11.5, -6.5)
	assert_true(cell == Vector2i(20, 6), "test_cell_at_roundtrip",
		str(cell))
	# Without a grid (headless law): safe sentinels, no dig possible.
	var bare = AntSimulation.new()
	bare.tick_rate = 20.0
	assert_equal(bare.dig_column_at(-12.0), -1, "test_null_grid_column_sentinel")
	assert_true(bare.dig_cell_position(Vector2i(1, 1)) == Vector3.ZERO,
		"test_null_grid_position_sentinel")
	assert_equal(bare.order_dig([1], 5, 3), 0, "test_null_grid_order_dig_refused")
	assert_equal(bare.order_dig_cell([1], Vector2i(5, 5)), 0,
		"test_null_grid_order_dig_cell_refused")


# --- 2. order_dig: queue, round-robin deal, M4 count ----------------------

func test_order_dig_queues_column_round_robin_and_counts() -> void:
	var parts = _new_dig_sim()
	var sim = parts[0]
	var grid = parts[1]
	var colony = parts[2]
	var a = _ant(sim, colony, Vector3(-12.0, 0.0, 0.0))
	var b = _ant(sim, colony, Vector3(-11.0, 0.0, 0.0))
	var c = _ant(sim, colony, Vector3(-13.0, 0.0, 0.0))
	var queued: int = sim.order_dig([a.id, b.id, c.id], 10, 6)
	assert_equal(queued, 6, "test_order_dig_queues_whole_column")
	for ant in [a, b, c]:
		assert_true(int(ant.task) == int(AntState.Task.DIG),
			"test_deal_wakes_ant_%d" % ant.id)
	assert_equal(sim._dig_jobs[a.id].size(), 2, "test_round_robin_two_cells_ant_a")
	assert_equal(sim._dig_jobs[b.id].size(), 2, "test_round_robin_two_cells_ant_b")
	assert_equal(sim._dig_jobs[c.id].size(), 2, "test_round_robin_two_cells_ant_c")
	# The deal order is the queue order: a gets rows 0 and 3, b rows 1/4, c 2/5.
	assert_true(sim._dig_jobs[a.id][0] == Vector2i(10, 0),
		"test_deal_starts_at_row_zero")
	assert_true(sim._dig_jobs[c.id][1] == Vector2i(10, 5),
		"test_deal_round_robin_order")
	assert_equal(int(sim.order_api_calls.get("order_dig", 0)), 1,
		"test_m4_counts_order_dig")
	# Unknown / dead ids deal nothing and still land nothing.
	assert_equal(sim.order_dig([999], 10, 3), 0, "test_unknown_id_refused")
	assert_equal(sim.order_dig([], 10, 3), 0, "test_empty_selection_refused")
	assert_equal(int(sim.order_api_calls.get("order_dig", 0)), 1,
		"test_m4_counts_only_landed_orders")
	assert_true(grid.audit_dig().is_empty(), "test_grid_audit_clean_after_deal")


# --- 3. order_dig skips already-open cells ---------------------------------

func test_order_dig_skips_open_cells() -> void:
	var parts = _new_dig_sim()
	var sim = parts[0]
	var grid = parts[1]
	var colony = parts[2]
	grid.carve(10, 0)
	grid.carve(10, 1)
	grid.deposit_spoil(10, 0, 2.0)   # keep the ledger honest for the skip test
	var ant = _ant(sim, colony, Vector3(-12.0, 0.0, 0.0))
	# Rows 0-1 already dug: only 2..6 remain carvable in a 7-deep order.
	assert_equal(sim.order_dig([ant.id], 10, 7), 5,
		"test_order_dig_skips_open_rows")
	assert_true(sim._dig_jobs[ant.id][0] == Vector2i(10, 2),
		"test_queue_starts_at_first_solid_row")
	# A fully open column orders nothing.
	grid.dig_line(12, 0, 12, 5)
	grid.deposit_spoil(12, 0, 6.0)
	var other = _ant(sim, colony, Vector3(-12.0, 0.0, 0.0))
	assert_equal(sim.order_dig([other.id], 12, 6), 0,
		"test_fully_open_column_orders_nothing")
	assert_false(sim._dig_jobs.has(other.id), "test_no_queue_for_open_column")


# --- 4. order_dig_cell: the exact-cell grammar ------------------------------

func test_order_dig_cell_exact_grammar() -> void:
	var parts = _new_dig_sim()
	var sim = parts[0]
	var grid = parts[1]
	var ant = _ant(sim, parts[2], Vector3(-12.0, 0.0, 0.0))
	assert_equal(sim.order_dig_cell([ant.id], Vector2i(30, 8)), 1,
		"test_exact_cell_queues_one")
	assert_true(sim._dig_jobs[ant.id][0] == Vector2i(30, 8),
		"test_exact_cell_is_the_marked_cell")
	# The same mark while the cell is still SOLID stacks (a queued cell is not
	# an open cell — nothing has been carved yet).
	assert_equal(sim.order_dig_cell([ant.id], Vector2i(30, 8)), 1,
		"test_exact_solid_cell_stacks")
	# Once the cell is actually CARVED the same mark orders nothing.
	grid.carve(30, 8)
	grid.deposit_spoil(30, 0, 1.0)   # the manual carve keeps the ledger honest
	assert_equal(sim.order_dig_cell([ant.id], Vector2i(30, 8)), 0,
		"test_exact_open_cell_refused")
	assert_equal(sim.order_dig_cell([ant.id], Vector2i(-1, 3)), 0,
		"test_exact_out_of_bounds_refused")
	assert_equal(sim.order_dig_cell([ant.id], Vector2i(30, DigGridScript.DEPTH)),
		0, "test_exact_below_grid_refused")
	assert_equal(int(sim.order_api_calls.get("order_dig_cell", 0)), 2,
		"test_m4_counts_order_dig_cell")


# --- 5. the real Task.DIG: cadence at the face ------------------------------

func test_dig_cadence_carves_at_face() -> void:
	var parts = _new_dig_sim()
	var sim = parts[0]
	var grid = parts[1]
	# The ant stands exactly at the face of cell (20, 6).
	var ant = _ant(sim, parts[2], sim.dig_cell_position(Vector2i(20, 6)))
	assert_equal(sim.order_dig_cell([ant.id], Vector2i(20, 6)), 1,
		"test_cadence_order_landed")
	_tick(sim, AntSimulation.DIG_TICKS_PER_CELL - 1)
	assert_false(grid.is_open(20, 6), "test_cadence_not_carved_early")
	_tick(sim, 1)
	assert_true(grid.is_open(20, 6), "test_cadence_carves_on_the_tick")
	assert_equal(grid.spoil_total, 1.0, "test_cadence_spoil_produced")
	assert_true(grid.spoil_deposited > 0.0, "test_cadence_spoil_deposited")
	assert_true(grid.audit_dig().is_empty(), "test_cadence_audit_clean",
		"; ".join(grid.audit_dig()))
	# One cell queued: the ant finishes back to IDLE.
	_tick(sim, 2)
	assert_true(int(ant.task) == int(AntState.Task.IDLE),
		"test_cadence_returns_to_idle")
	assert_true(sim._dig_jobs.is_empty(), "test_cadence_queue_empty")
	assert_true(sim._dig_current.is_empty(), "test_cadence_current_empty")


# --- 6. the FIFO queue drains cell by cell ----------------------------------

func test_dig_queue_drains_fifo_then_idle() -> void:
	var parts = _new_dig_sim()
	var sim = parts[0]
	var grid = parts[1]
	var ant = _ant(sim, parts[2], sim.dig_cell_position(Vector2i(20, 0)))
	assert_equal(sim.order_dig([ant.id], 20, 3), 3, "test_fifo_orders_three")
	var ticks := 0
	while ticks < 2000 and (not grid.is_open(20, 2)
			or int(ant.task) != int(AntState.Task.IDLE)):
		sim._physics_process(0.05)
		ticks += 1
	assert_true(grid.is_open(20, 0), "test_fifo_first_cell_open")
	assert_true(grid.is_open(20, 1), "test_fifo_second_cell_open")
	assert_true(grid.is_open(20, 2), "test_fifo_third_cell_open")
	assert_true(int(ant.task) == int(AntState.Task.IDLE),
		"test_fifo_finishes_idle")
	assert_true(ticks < 2000, "test_fifo_finished_in_budget",
		"took " + str(ticks) + " ticks")
	assert_equal(grid.carved_count, 3, "test_fifo_ledger")
	assert_true(grid.audit_dig().is_empty(), "test_fifo_audit_clean",
		"; ".join(grid.audit_dig()))
	# The ant dug DOWN: its sim z ended below the surface line (underground
	# by the hybrid mode split), well past the row it started on.
	assert_true(ant.position.z < -1.0, "test_digging_ant_is_underground",
		str(ant.position))


# --- 7. bedrock refuses — and never stalls ----------------------------------

func test_bedrock_refuses_without_stall() -> void:
	var parts = _new_dig_sim()
	var sim = parts[0]
	var grid = parts[1]
	var ant = _ant(sim, parts[2], Vector3(-12.0, 0.0, 0.0))
	# Full-depth order: the last two rows are bedrock (the grid refuses).
	assert_equal(sim.order_dig([ant.id], 5, DigGridScript.DEPTH),
		DigGridScript.DEPTH, "test_bedrock_order_queues_all_rows")
	var bottom_diggable: int = DigGridScript.DEPTH - DigGridScript.BEDROCK_ROWS
	var ticks := 0
	while ticks < 8000 and int(ant.task) != int(AntState.Task.IDLE):
		sim._physics_process(0.05)
		ticks += 1
	assert_true(int(ant.task) == int(AntState.Task.IDLE),
		"test_bedrock_ant_finishes_idle")
	assert_true(ticks < 8000, "test_bedrock_no_stall",
		"still digging after " + str(ticks) + " ticks")
	for y in range(bottom_diggable):
		assert_true(grid.is_open(5, y), "test_bedrock_soil_open_row_%d" % y)
	assert_false(grid.is_open(5, DigGridScript.DEPTH - 1),
		"test_bedrock_bottom_row_solid")
	assert_false(grid.is_open(5, DigGridScript.DEPTH - 2),
		"test_bedrock_row_above_solid")
	assert_equal(grid.carved_count, bottom_diggable,
		"test_bedrock_refusal_not_counted")
	assert_true(grid.audit_dig().is_empty(), "test_bedrock_audit_clean",
		"; ".join(grid.audit_dig()))


# --- 8. the spoil law: carved soil lands at the colony nest mound -----------

func test_spoil_lands_at_the_nest_mound() -> void:
	var parts = _new_dig_sim(-12.0)   # nest sim x −12 → grid col 20
	var sim = parts[0]
	var grid = parts[1]
	var ant = _ant(sim, parts[2], sim.dig_cell_position(Vector2i(20, 4)))
	assert_equal(sim.order_dig([ant.id], 20, 2), 2, "test_mound_orders_two")
	var ticks := 0
	while ticks < 2000 and int(ant.task) != int(AntState.Task.IDLE):
		sim._physics_process(0.05)
		ticks += 1
	assert_equal(grid.spoil_total, 2.0, "test_mound_two_cells_produced_two")
	assert_true(absf(grid.spoil_deposited - 2.0) < 0.001,
		"test_mound_deposit_matches_carve")
	assert_true(grid.mound_height(20) > 0.0, "test_mound_grows_at_nest_column")
	var mound_sum := 0.0
	for x in range(DigGridScript.WIDTH):
		mound_sum += grid.mound_height(x)
	assert_true(absf(mound_sum - 2.0) < 0.001, "test_mound_holds_all_spoil")
	assert_true(grid.audit_dig().is_empty(), "test_mound_audit_clean",
		"; ".join(grid.audit_dig()))


# --- 9. interruption: leaving the task drops the queue ----------------------

func test_interrupt_clears_the_dig_queue() -> void:
	var parts = _new_dig_sim()
	var sim = parts[0]
	var grid = parts[1]
	var ant = _ant(sim, parts[2], sim.dig_cell_position(Vector2i(20, 0)))
	sim.order_dig([ant.id], 20, 2)
	_tick(sim, 3)
	sim.order_move(ant.id, Vector3(20.0, 0.0, 5.0))
	_tick(sim, 1)
	assert_true(int(ant.task) == int(AntState.Task.MOVE),
		"test_interrupt_task_is_move")
	assert_true(sim._dig_jobs.is_empty(), "test_interrupt_queue_dropped")
	assert_true(sim._dig_current.is_empty(), "test_interrupt_current_dropped")
	_tick(sim, 100)
	assert_equal(grid.carved_count, 0, "test_interrupt_nothing_carved")


# --- 10. headless law: no grid attached, no digging --------------------------

func test_no_attach_no_dig() -> void:
	var sim = AntSimulation.new()
	sim.tick_rate = 20.0
	sim.world_bounds = Rect2(-60, -60, 120, 120)
	var colony = sim.add_colony(Vector3(-12.0, 0.0, 0.0), 100.0)
	var ant = sim.spawn_ant(AntState.Species.FIRE, AntState.Caste.WORKER,
		Vector3(-12.0, 0.0, 0.0), colony.colony_id)
	root.add_child(sim)
	assert_equal(sim.order_dig([ant.id], 20, 4), 0,
		"test_headless_order_dig_refused")
	assert_equal(sim.order_dig_cell([ant.id], Vector2i(20, 4)), 0,
		"test_headless_order_dig_cell_refused")
	# Even a stale DIG task cannot carve (and cannot crash) without a grid.
	ant.set_task(AntState.Task.DIG, Vector3(-11.5, 0.0, -4.5))
	_tick(sim, 40)
	assert_true(int(ant.task) == int(AntState.Task.IDLE),
		"test_headless_dig_task_degrades_to_idle")
	assert_equal(sim.order_api_calls.size(), 0, "test_headless_no_counts")


# --- 11. the M4 audit stays clean with a live AI driver ----------------------

func test_m4_audit_clean() -> void:
	var parts = _new_dig_sim()
	var sim = parts[0]
	var grid = parts[1]
	var ant = _ant(sim, parts[2], Vector3(-12.0, 0.0, 0.0))
	sim.order_dig([ant.id], 25, 2)
	sim.order_dig_cell([ant.id], Vector2i(26, 3))
	var ai = ColonyAIScript.new(sim, parts[2], 0)
	var violations: Array[String] = ai.audit_no_cheat()
	assert_true(violations.is_empty(), "test_no_cheat_audit_clean_with_dig",
		"; ".join(violations))
	assert_true(sim.order_api_calls.has("order_dig")
		and sim.order_api_calls.has("order_dig_cell"),
		"test_order_apis_counted_for_audit")


# --- 12. determinism: same seed + same orders → same carve sequence ----------

func test_determinism_same_seed_same_carves() -> void:
	var sims := []
	var grids := []
	for run in range(2):
		var parts = _new_dig_sim()
		sims.append(parts[0])
		grids.append(parts[1])
		var ant = _ant(parts[0], parts[2], Vector3(-11.0, 0.0, 0.0))
		parts[0].order_dig([ant.id], 30, 4)
	var carve_log: Array = []
	for tick in range(1200):
		var marks: Array = []
		for i in range(2):
			sims[i]._physics_process(0.05)
			marks.append(grids[i].take_dirty())
		carve_log.append(marks)
		var mismatch := false
		for cell in marks[0]:
			if not marks[1].has(cell):
				mismatch = true
		if marks[0].size() != marks[1].size() or mismatch:
			assert_true(false, "test_determinism_carve_sequence",
				"diverged at tick " + str(tick))
			return
	var g0 = grids[0]
	var g1 = grids[1]
	assert_equal(g0.carved_count, g1.carved_count,
		"test_determinism_carved_count")
	assert_true(absf(g0.spoil_deposited - g1.spoil_deposited) < 0.0001,
		"test_determinism_spoil_deposited")
	var mounds_match := true
	for x in range(DigGridScript.WIDTH):
		if absf(g0.mound_height(x) - g1.mound_height(x)) > 0.0001:
			mounds_match = false
	assert_true(mounds_match, "test_determinism_mound_heights")
	assert_true(g0.carved_count > 0, "test_determinism_setup_dug_something",
		"no cells carved in " + str(carve_log.size()) + " ticks")
