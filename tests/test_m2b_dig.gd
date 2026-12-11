extends SceneTree
class_name TestM2bDig

## M2b Acceptance Tests — the dig grid (2.5D underground cross-section):
## carve/lines/chambers, bedrock refusal, spoil accounting and the dig
## ledger gate (soil is never destroyed — audit_dig()).
## Run with: godot --headless --path . --script res://tests/test_m2b_dig.gd
## Expected output: M2B TESTS: PASS

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []


func _init() -> void:
	pass


func _initialize() -> void:  # SceneTree entry
	run_tests()


func run_tests() -> void:
	print("=== ANT WAR M2B DIG TESTS ===")

	test_carve_and_is_open()
	test_bedrock_and_bounds_refusal()
	test_sky_and_outside_reads()
	test_dig_line_horizontal()
	test_dig_line_diagonal()
	test_chamber_rectangle()
	test_spoil_total_matches_carved()
	test_mound_deposit_grows()
	test_audit_clean_after_mixed_script()
	test_audit_catches_vanished_soil()
	test_audit_catches_cheated_ledger()
	test_audit_catches_invented_soil()
	test_horizontal_runs()
	test_take_dirty_reports_carves()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("M2B TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("M2B TESTS: FAIL")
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


func _new_grid():
	return DigGridScript.new()


func _count_open(g) -> int:
	var n := 0
	for y in range(DigGridScript.DEPTH):
		for x in range(DigGridScript.WIDTH):
			if g.is_open(x, y):
				n += 1
	return n


# --- 1. carve / is_open ---------------------------------------------------

func test_carve_and_is_open() -> void:
	var g = _new_grid()
	assert_false(g.is_open(5, 5), "test_grid_starts_solid")
	assert_true(g.carve(5, 5), "test_carve_first_succeeds")
	assert_true(g.is_open(5, 5), "test_carve_opens_cell")
	assert_false(g.carve(5, 5), "test_carve_twice_refused")
	assert_false(g.is_open(6, 5), "test_neighbour_stays_solid")


func test_bedrock_and_bounds_refusal() -> void:
	var g = _new_grid()
	var bottom: int = DigGridScript.DEPTH - 1
	assert_true(g.is_bedrock(bottom), "test_bottom_row_is_bedrock")
	assert_true(g.is_bedrock(bottom - 1), "test_bedrock_two_rows")
	assert_false(g.is_bedrock(bottom - 2), "test_above_bedrock_diggable")
	assert_false(g.carve(5, bottom), "test_carve_bedrock_refused")
	assert_false(g.carve(5, bottom - 1), "test_carve_bedrock_row2_refused")
	assert_false(g.is_open(5, bottom), "test_bedrock_stays_solid")
	assert_false(g.carve(-1, 5), "test_carve_negative_x_refused")
	assert_false(g.carve(DigGridScript.WIDTH, 5), "test_carve_x_overflow_refused")
	assert_false(g.carve(5, DigGridScript.DEPTH), "test_carve_y_overflow_refused")
	assert_false(g.carve(5, -1), "test_carve_sky_refused")


func test_sky_and_outside_reads() -> void:
	var g = _new_grid()
	assert_true(g.is_open(3, -1), "test_sky_above_surface_is_open")
	assert_true(g.is_open(0, -4), "test_deep_sky_is_open")
	assert_false(g.is_open(-1, 5), "test_outside_left_is_solid")
	assert_false(g.is_open(DigGridScript.WIDTH, 5), "test_outside_right_is_solid")


# --- 2. dig_line -----------------------------------------------------------

func test_dig_line_horizontal() -> void:
	var g = _new_grid()
	var dug: int = g.dig_line(2, 10, 7, 10)
	assert_equal(dug, 6, "test_dig_line_carves_six_cells")
	for x in range(2, 8):
		assert_true(g.is_open(x, 10), "test_dig_line_cell_open_%d" % x)
	assert_false(g.is_open(8, 10), "test_dig_line_stops_at_end")
	assert_equal(g.dig_line(2, 10, 7, 10), 0, "test_dig_line_recarve_free")


func test_dig_line_diagonal() -> void:
	var g = _new_grid()
	var dug: int = g.dig_line(2, 4, 5, 7)
	assert_equal(dug, 4, "test_dig_line_diagonal_steps")
	assert_true(g.is_open(2, 4), "test_diagonal_starts_open")
	assert_true(g.is_open(5, 7), "test_diagonal_ends_open")
	assert_true(g.is_open(3, 5), "test_diagonal_midway_open")


# --- 3. chamber ------------------------------------------------------------

func test_chamber_rectangle() -> void:
	var g = _new_grid()
	var dug: int = g.chamber(3, 3, 4, 2)
	assert_equal(dug, 8, "test_chamber_carves_full_rect")
	for y in range(3, 5):
		for x in range(3, 7):
			assert_true(g.is_open(x, y), "test_chamber_cell_%d_%d" % [x, y])
	assert_false(g.is_open(7, 3), "test_chamber_right_wall_solid")
	assert_false(g.is_open(3, 5), "test_chamber_floor_solid")
	# Overlap: only the genuinely new cells count (x 7..8 on both rows).
	var again: int = g.chamber(5, 3, 4, 2)
	assert_equal(again, 4, "test_chamber_overlap_counts_new_only")
	assert_equal(g.carved_count, 12, "test_chamber_ledger_after_overlap")


# --- 4. spoil accounting -----------------------------------------------------

func test_spoil_total_matches_carved() -> void:
	var g = _new_grid()
	g.carve(5, 5)
	g.dig_line(10, 8, 14, 8)
	g.chamber(20, 12, 3, 3)
	assert_equal(g.spoil_total, 1.0 + 5.0 + 9.0, "test_spoil_total_is_one_per_cell")
	assert_equal(g.carved_count, 15, "test_carved_count")
	assert_equal(_count_open(g), 15, "test_open_cells_match_carved_count")
	assert_equal(g.spoil_deposited, 0.0, "test_no_deposit_yet")


func test_mound_deposit_grows() -> void:
	var g = _new_grid()
	assert_equal(g.mound_height(10), 0.0, "test_mounds_start_flat")
	g.deposit_spoil(10, 0, 5.0)
	assert_true(g.mound_height(10) > 0.0, "test_deposit_builds_mound")
	var first: float = g.mound_height(10)
	g.deposit_spoil(10, 0, 5.0)
	assert_true(g.mound_height(10) > first, "test_mound_grows_on_second_deposit")
	assert_equal(g.spoil_deposited, 10.0, "test_deposit_ledger")
	assert_true(g.deposit_spoil(10, 0, -3.0) == 0.0,
		"test_negative_deposit_refused")
	var sum := 0.0
	for x in range(DigGridScript.WIDTH):
		sum += g.mound_height(x)
	assert_true(abs(sum - 10.0) < 0.001, "test_mound_holds_all_deposited")


func test_audit_clean_after_mixed_script() -> void:
	var g = _new_grid()
	g.dig_line(22, 0, 22, 14)        # shaft
	g.chamber(15, 11, 6, 4)          # queen chamber
	g.dig_line(21, 13, 22, 13)       # link
	g.chamber(28, 19, 8, 4)          # granary
	g.dig_line(22, 15, 28, 19)       # diagonal link
	var carved: float = g.spoil_total
	var anchors := [13, 16, 19, 22, 25, 28, 31]
	var per: float = carved / float(anchors.size())
	for ax in anchors:
		g.deposit_spoil(ax, 0, per)
	assert_true(abs(g.spoil_deposited - carved) < 0.001,
		"test_mixed_script_deposit_matches")
	var audit: PackedStringArray = g.audit_dig()
	assert_true(audit.is_empty(), "test_audit_clean_after_mixed_script",
		"; ".join(audit))


# --- 5. the gate catches cheats ---------------------------------------------

func test_audit_catches_vanished_soil() -> void:
	var g = _new_grid()
	for i in range(5):
		g.carve(3 + i, 6)
	assert_equal(g.spoil_total, 5.0, "test_vanish_setup_carved_five")
	g.deposit_spoil(4, 0, 2.0)   # only 2 of 5 spoil brought up
	var audit: PackedStringArray = g.audit_dig()
	assert_false(audit.is_empty(), "test_audit_flags_missing_deposit")
	var caught := false
	for v in audit:
		if "vanished" in v:
			caught = true
	assert_true(caught, "test_audit_names_vanished_soil", "; ".join(audit))


func test_audit_catches_cheated_ledger() -> void:
	var g = _new_grid()
	g.chamber(10, 10, 3, 3)      # carve 9
	g.deposit_spoil(11, 0, 9.0)  # deposit all 9 -> clean
	assert_true(g.audit_dig().is_empty(), "test_cheat_setup_clean")
	g.spoil_deposited = 1.0      # the cheat: rewrite the ledger
	var audit: PackedStringArray = g.audit_dig()
	assert_false(audit.is_empty(), "test_audit_catches_ledger_cheat",
		"; ".join(audit))


func test_audit_catches_invented_soil() -> void:
	var g = _new_grid()
	g.carve(5, 5)
	g.deposit_spoil(5, 0, 4.0)   # carved 1, deposited 4
	var audit: PackedStringArray = g.audit_dig()
	assert_false(audit.is_empty(), "test_audit_flags_invented_deposit")
	var caught := false
	for v in audit:
		if "invented" in v:
			caught = true
	assert_true(caught, "test_audit_names_invented_soil", "; ".join(audit))


# --- 6. helpers --------------------------------------------------------------

func test_horizontal_runs() -> void:
	var g = _new_grid()
	g.chamber(10, 12, 6, 2)   # two 6-long rows
	var runs: Array = g.horizontal_runs(4)
	assert_equal(runs.size(), 2, "test_runs_finds_two_rows")
	var r: Dictionary = runs[0]
	assert_equal(r["len"], 6, "test_run_length")
	assert_equal(r["x0"], 10, "test_run_x0")
	assert_equal(r["x1"], 15, "test_run_x1_inclusive")
	assert_true(r["y"] == 12 or r["y"] == 13, "test_run_row")
	var long_only: Array = g.horizontal_runs(7)
	assert_true(long_only.is_empty(), "test_runs_min_len_filters")


func test_take_dirty_reports_carves() -> void:
	var g = _new_grid()
	g.carve(4, 4)
	g.carve(5, 4)
	g.carve(4, 4)   # already open -> not dirty
	var dirty: Array[Vector2i] = g.take_dirty()
	assert_equal(dirty.size(), 2, "test_dirty_lists_new_carves")
	assert_true(g.take_dirty().is_empty(), "test_dirty_consumed")
