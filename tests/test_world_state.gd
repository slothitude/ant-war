extends SceneTree
class_name TestWorldState

## World-state-string acceptance tests: the whole war as one txt string.
## Run with:
##   godot --headless --path . --script res://tests/test_world_state.gd
## Expected output: WORLD STATE TESTS: PASS

const MatchRunnerScript := preload("res://scripts/simulation/match_runner.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _initialize() -> void:  # SceneTree entry
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR WORLD STATE TESTS ===")

	test_header_and_shape()
	test_counts_match_report()
	test_food_lines_present()
	test_deterministic_render()
	test_optional_callback_off_by_default()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("WORLD STATE TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("WORLD STATE TESTS: FAIL")
		quit(1)

func assert_true(condition: bool, test_name: String, message: String = "") -> void:
	test_count += 1
	if condition:
		passed_count += 1
		print("  PASS: " + test_name)
	else:
		failed_tests.append(test_name + (": " + message if message != "" else ""))
		print("  FAIL: " + test_name + (": " + message if message != "" else ""))

func _run_short(ticks: int, seed_val: int, capture := false) -> Dictionary:
	var states: Array = []
	var cb := Callable()
	if capture:
		cb = func(t: int, txt: String) -> void: states.append({"t": t, "txt": txt})
	var runner = MatchRunnerScript.new()
	var report: Dictionary = runner.run({}, {}, seed_val, ticks, cb)
	return {"report": report, "states": states}

func test_header_and_shape() -> void:
	var out := _run_short(20, 42, true)
	assert_true(out["states"].size() == 20, "callback fired once per tick",
		"expected 20 captures, got %d" % out["states"].size())
	var txt: String = out["states"][0]["txt"]
	var lines := txt.strip_edges().split("\n")
	assert_true(lines[0].begins_with("TICK 1 ALIVE A="), "header format",
		"got: " + lines[0])
	var has_colony_a := false
	var has_colony_b := false
	for l in lines:
		if l.begins_with("COLONY A "): has_colony_a = true
		if l.begins_with("COLONY B "): has_colony_b = true
	assert_true(has_colony_a and has_colony_b, "both colonies rendered")
	var ants_ok := true
	for l in lines:
		if l.begins_with("ANT "):
			if not l.contains(" pos=(x") == false and not l.contains(" pos=("):
				ants_ok = false
	var ant_count := 0
	for l in lines:
		if l.begins_with("ANT "): ant_count += 1
	assert_true(ant_count == 34, "34 ants rendered (32 founders + 2 queens)",
		"got %d" % ant_count)

func test_counts_match_report() -> void:
	var out := _run_short(20, 7, true)
	var report: Dictionary = out["report"]
	var last: Dictionary = out["states"].back()
	var lines: PackedStringArray = last["txt"].strip_edges().split("\n")
	var header: String = lines[0]
	var a_alive := int(header.get_slice("A=", 1).get_slice(" ", 0))
	var b_alive := int(header.get_slice("B=", 1).get_slice(" ", 0))
	assert_true(a_alive == report["survivors"]["a_total"],
		"header A count matches report", "txt %d vs report %d" % [a_alive, report["survivors"]["a_total"]])
	assert_true(b_alive == report["survivors"]["b_total"],
		"header B count matches report", "txt %d vs report %d" % [b_alive, report["survivors"]["b_total"]])

func test_food_lines_present() -> void:
	var out := _run_short(5, 99, true)
	var lines: PackedStringArray = out["states"][0]["txt"].strip_edges().split("\n")
	var food_count := 0
	for l in lines:
		if l.begins_with("FOOD "): food_count += 1
	assert_true(food_count == 12, "12 opening food sources rendered",
		"got %d" % food_count)

func test_deterministic_render() -> void:
	var r1 := _run_short(15, 1234, true)
	var r2 := _run_short(15, 1234, true)
	assert_true(r1["states"].back()["txt"] == r2["states"].back()["txt"],
		"same seed renders byte-identical final state")

func test_optional_callback_off_by_default() -> void:
	# 4-arg call still works: no capture callback -> no states recorded.
	var runner = MatchRunnerScript.new()
	var report: Dictionary = runner.run({}, {}, 5, 5)
	assert_true(report.has("winner"), "4-arg run() unaffected by the new param")
