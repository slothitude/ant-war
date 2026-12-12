extends SceneTree
class_name TestMatch

## MatchRunner acceptance tests (N2/N3 gate): the stock-vs-stock baseline
## battle, determinism, the brain-file pipeline, and the exact ELO math.
## Run with:
##   godot --headless --path . --script res://tests/test_match.gd
## Expected output: MATCH TESTS: PASS

const RunnerScript := preload("res://scripts/simulation/match_runner.gd")
const BrainScript := preload("res://scripts/simulation/ant_brain.gd")
const SAMPLE_PATH := "res://tests/fixtures/brain_v0_sample.json"
const LADDER_TMP := "user://test_match_ladder.json"

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	pass

func _initialize() -> void:  # SceneTree entry
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR MATCH TESTS ===")

	test_stock_vs_stock_report_is_well_formed()
	test_two_runs_same_seed_identical()
	test_brain_file_side_runs_end_to_end()
	test_ladder_exact_math_winner_a()
	test_ladder_exact_math_upset()
	test_ladder_draw_keeps_elo()
	test_ladder_file_created_and_saved()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("MATCH TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("MATCH TESTS: FAIL")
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

func assert_approx_equal(actual: float, expected: float, tolerance: float, test_name: String) -> void:
	assert_true(abs(actual - expected) <= tolerance, test_name,
		"Expected ~" + str(expected) + ", got " + str(actual) + " (tolerance " + str(tolerance) + ")")

# --- helpers -----------------------------------------------------------

func _run(seed_value: int, ticks: int, brains_a: Dictionary = {}, brains_b: Dictionary = {}) -> Dictionary:
	return RunnerScript.new().run(brains_a, brains_b, seed_value, ticks)

func _check_report_shape(report: Dictionary, tag: String) -> void:
	assert_true(report.has("winner") and report.has("ticks") and report.has("survivors") \
		and report.has("food_a") and report.has("food_b") and report.has("dug_a") \
		and report.has("dug_b") and report.has("kills_a") and report.has("kills_b"),
		"test_report_has_all_keys_" + tag, "keys: " + str(report.keys()))
	assert_true(["A", "B", "draw"].has(str(report["winner"])),
		"test_report_winner_in_enum_" + tag, "winner: " + str(report["winner"]))
	var ticks: int = int(report["ticks"])
	assert_true(ticks > 0 and ticks <= 1200, "test_report_ticks_in_range_" + tag,
		"ticks: " + str(ticks))
	var survivors: Dictionary = report["survivors"]
	assert_true(survivors.has("a_total") and survivors.has("b_total") \
		and int(survivors["a_total"]) >= 0 and int(survivors["b_total"]) >= 0,
		"test_report_survivors_nonneg_" + tag, "survivors: " + str(survivors))
	assert_true(float(report["food_a"]) >= 0.0 and float(report["food_b"]) >= 0.0,
		"test_report_food_nonneg_" + tag)
	# The honest v0 finding: nothing digs yet, and the runner never invents it.
	assert_true(int(report["dug_a"]) == 0 and int(report["dug_b"]) == 0,
		"test_report_dug_is_honest_zero_" + tag)
	assert_true(int(report["kills_a"]) >= 0 and int(report["kills_b"]) >= 0,
		"test_report_kills_nonneg_" + tag)

# --- 1. The stock-vs-stock baseline battle (zero brain files) -------------

func test_stock_vs_stock_report_is_well_formed() -> void:
	var report := _run(7, 1200)
	_check_report_shape(report, "stock")
	# End semantics: a match that ended BEFORE the budget did so through the
	# annihilation referee, so the loser (or both, on a draw) must have zero
	# living ants. A full-budget run is decided by the tiebreak and both sides
	# may still stand.
	if int(report["ticks"]) < 1200:
		var survivors: Dictionary = report["survivors"]
		if str(report["winner"]) == "A":
			assert_true(int(survivors["b_total"]) == 0, "test_report_annihilation_zero_b",
				"survivors: " + str(survivors))
		elif str(report["winner"]) == "B":
			assert_true(int(survivors["a_total"]) == 0, "test_report_annihilation_zero_a",
				"survivors: " + str(survivors))
		else:
			assert_true(int(survivors["a_total"]) == 0 and int(survivors["b_total"]) == 0,
				"test_report_mutual_annihilation", "survivors: " + str(survivors))
	else:
		assert_true(true, "test_report_tiebreak_run_full_budget")

# --- 2. Determinism: same seed = the same battle, tick for tick ----------

func test_two_runs_same_seed_identical() -> void:
	var r1 := _run(7, 1200)
	var r2 := _run(7, 1200)
	# JSON round-trip comparison: deterministic key order + float formatting
	# makes this an exact whole-report equality check.
	assert_true(JSON.stringify(r1) == JSON.stringify(r2), "test_determinism_same_seed",
		"r1: " + JSON.stringify(r1) + "\nr2: " + JSON.stringify(r2))

# --- 3. The file -> brain -> sim pipeline runs end to end -----------------

func test_brain_file_side_runs_end_to_end() -> void:
	var brain = BrainScript.from_json_file(SAMPLE_PATH)
	assert_true(brain != null, "test_pipeline_brain_loaded")
	if brain == null:
		return
	var brains_a: Dictionary = {"worker": brain}
	var report := _run(11, 600, brains_a, {})
	_check_report_shape(report, "brain")
	# Side B ran pure stock; with this net's outputs not matching the threat
	# gate's names, side A must behave stock-identically too (the seam law:
	# a net that does not speak the gate's names cannot influence it).
	var control := _run(11, 600)
	assert_true(JSON.stringify(report) == JSON.stringify(control),
		"test_pipeline_silent_net_equals_stock",
		"brain report: " + JSON.stringify(report) + "\ncontrol:    " + JSON.stringify(control))

# --- 4-6. The ladder: exact ELO math ---------------------------------------

func _fresh_ladder() -> void:
	DirAccess.remove_absolute(LADDER_TMP)  # ignore "not found" errors

func test_ladder_exact_math_winner_a() -> void:
	_fresh_ladder()
	var ladder: Dictionary = RunnerScript.ladder_update(LADDER_TMP, "alpha", "beta", "A")
	# Two fresh entries (1500/1500) -> expected 0.5 each, K=32: winner +16.
	assert_approx_equal(float(ladder["alpha"]["elo"]), 1516.0, 1e-9, "test_elo_winner_plus_16")
	assert_approx_equal(float(ladder["beta"]["elo"]), 1484.0, 1e-9, "test_elo_loser_minus_16")
	assert_true(int(ladder["alpha"]["wins"]) == 1 and int(ladder["alpha"]["losses"]) == 0
		and int(ladder["alpha"]["draws"]) == 0, "test_elo_winner_record",
		"alpha record: " + str(ladder["alpha"]))
	assert_true(int(ladder["beta"]["losses"]) == 1, "test_elo_loser_record",
		"beta record: " + str(ladder["beta"]))
	# ELO is conservative: both K-scaled deltas must cancel exactly.
	assert_approx_equal(float(ladder["alpha"]["elo"]) + float(ladder["beta"]["elo"]), 3000.0, 1e-9,
		"test_elo_points_conserved")

func test_ladder_exact_math_upset() -> void:
	# Continues the ladder from the previous test: alpha 1516 vs beta 1484.
	# Hand-computed: alpha is the FAVORITE — expected_a = 1 / (1 + 10^(+0.08))
	# = 1 / (1 + 10^((1484 - 1516)/400)) = 0.5459218, so beta's upset win pays
	# 32 * 0.5459218 = 17.4695 both ways.
	var ladder: Dictionary = RunnerScript.ladder_update(LADDER_TMP, "alpha", "beta", "B")
	assert_approx_equal(float(ladder["beta"]["elo"]), 1501.4695, 0.01, "test_elo_upset_winner")
	assert_approx_equal(float(ladder["alpha"]["elo"]), 1498.5305, 0.01, "test_elo_upset_loser")
	assert_approx_equal(float(ladder["alpha"]["elo"]) + float(ladder["beta"]["elo"]), 3000.0, 1e-6,
		"test_elo_points_conserved_upset")
	assert_true(int(ladder["beta"]["wins"]) == 1 and int(ladder["alpha"]["losses"]) == 1,
		"test_elo_upset_records")

func test_ladder_draw_keeps_elo() -> void:
	_fresh_ladder()
	var ladder: Dictionary = RunnerScript.ladder_update(LADDER_TMP, "gamma", "delta", "draw")
	# Evenly matched sides + a draw: ELO does not move, both records count it.
	assert_approx_equal(float(ladder["gamma"]["elo"]), 1500.0, 1e-9, "test_elo_draw_stays_a")
	assert_approx_equal(float(ladder["delta"]["elo"]), 1500.0, 1e-9, "test_elo_draw_stays_b")
	assert_true(int(ladder["gamma"]["draws"]) == 1 and int(ladder["delta"]["draws"]) == 1,
		"test_elo_draw_records")

# --- 7. The ladder file persists -------------------------------------------

func test_ladder_file_created_and_saved() -> void:
	_fresh_ladder()
	assert_false(FileAccess.file_exists(LADDER_TMP), "test_ladder_absent_before_update")
	RunnerScript.ladder_update(LADDER_TMP, "epsilon", "zeta", "A")
	assert_true(FileAccess.file_exists(LADDER_TMP), "test_ladder_file_created")
	var reloaded: Dictionary = RunnerScript.load_ladder(LADDER_TMP)
	assert_true(reloaded.has("epsilon") and reloaded.has("zeta"), "test_ladder_reload_has_names")
	assert_approx_equal(float(reloaded["epsilon"]["elo"]), 1516.0, 1e-9, "test_ladder_reload_elo_saved")
