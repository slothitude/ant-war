extends SceneTree
class_name TestBrain

## AntBrain acceptance tests (N2 gate): brain_v0 load/validate, the score
## seam math, and the stock identity. Run with:
##   godot --headless --path . --script res://tests/test_brain.gd
## Expected output: BRAIN TESTS: PASS
##
## The sample net is the hand-computed 2-2-2 case: identity weights, zero
## biases, inputs (1, 2) -> relu hidden (1, 2) -> logits (1, 2) ->
## softmax [0.26894142, 0.73105858] (= sigmoid(-1), sigmoid(1)).

const BrainScript := preload("res://scripts/simulation/ant_brain.gd")
const SAMPLE_PATH := "res://tests/fixtures/brain_v0_sample.json"

const P0 := 0.26894142  # softmax([1,2])[0], asserted to 1e-4
const P1 := 0.73105858  # softmax([1,2])[1], asserted to 1e-4

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	pass

func _initialize() -> void:  # SceneTree entry
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR BRAIN TESTS ===")

	test_from_json_file_round_trip()
	test_rejects_missing_format()
	test_rejects_missing_role()
	test_rejects_bad_role()
	test_rejects_weight_shape_mismatch()
	test_rejects_missing_weight_layer()
	test_rejects_unknown_output_name()
	test_score_math_hand_computed()
	test_score_maps_by_task_name_without_labels()
	test_softmax_sums_to_one()
	test_stock_score_identity()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("BRAIN TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("BRAIN TESTS: FAIL")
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
	assert_true(abs(actual - expected) <= tolerance, test_name,
		"Expected ~" + str(expected) + ", got " + str(actual) + " (tolerance " + str(tolerance) + ")")

# --- helpers -----------------------------------------------------------

## Write a (possibly malformed) brain JSON into the user dir and return the
## path. Nothing is ever written into res:// by the tests.
func _write_brain_file(tag: String, body: String) -> String:
	var path := "user://brain_test_%s.json" % tag
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(body)
	file.close()
	return path

func _drop_file(path: String) -> void:
	DirAccess.remove_absolute(path)

## The sample brain's candidates: two tasks the net speaks (FORAGE, IDLE),
## two it does not (DIG, MOVE) carrying non-zero floors to catch a leak.
func _candidates() -> Dictionary:
	return {
		AntState.Task.FORAGE: 0.0,
		AntState.Task.IDLE: 0.0,
		AntState.Task.DIG: 5.0,
		AntState.Task.MOVE: 2.25,
	}

func _labeled_features() -> Dictionary:
	return {
		"ant": {"a": 1.0, "b": 2.0, "threat": 9.0},  # extra keys are ignored
		"cand": {
			AntState.Task.FORAGE: {"threat_dist": 1.0},
			AntState.Task.IDLE: {},
			AntState.Task.DIG: {},
			AntState.Task.MOVE: {},
		},
		"cand_names": {
			AntState.Task.FORAGE: "FORAGE",
			AntState.Task.IDLE: "IDLE",
			AntState.Task.DIG: "DIG",
			AntState.Task.MOVE: "MOVE",
		},
	}

# --- 1. Round trip: a valid brain_v0 file loads with every field ---------

func test_from_json_file_round_trip() -> void:
	var brain = BrainScript.from_json_file(SAMPLE_PATH)
	assert_true(brain != null, "test_load_sample_not_null", "from_json_file returned null")
	if brain == null:
		return
	assert_equal(brain.source_path, SAMPLE_PATH, "test_load_source_path")
	assert_equal(str(brain.brain_name), "sample-forager-00", "test_load_name")
	assert_equal(str(brain.role), "worker", "test_load_role")
	assert_equal(brain.inputs, ["a", "b"] as Array[String], "test_load_inputs")
	assert_equal(brain.layers, [2, 2, 2] as Array[int], "test_load_layers")
	assert_equal(str(brain.hidden_activation), "relu", "test_load_hidden_activation")
	assert_equal(str(brain.output_activation), "softmax", "test_load_output_activation")
	assert_equal(brain.outputs, ["FORAGE", "IDLE"] as Array[String], "test_load_outputs")
	assert_true(brain.weights.size() == 2, "test_load_weight_layers",
		"weights layers: " + str(brain.weights.size()))
	assert_true(brain.weights[0].size() == 2 and brain.weights[0][0].size() == 2,
		"test_load_weight_shape_l0")
	assert_true(brain.biases[1].size() == 2, "test_load_bias_shape_l1")
	# LINEAGE (spec sec 14): the sample brain is old-format (no lineage
	# fields at all) — it must load as a FOUNDER, never gain a phantom
	# ancestry: no parent, generation 0, dynasty = its own name.
	assert_true(brain.is_founder(), "test_load_sample_is_founder")
	assert_equal(brain.parent_name, "", "test_load_sample_parent_empty")
	assert_equal(brain.generation, 0, "test_load_sample_generation_zero")
	assert_equal(brain.dynasty, "sample-forager-00", "test_load_sample_dynasty_own_name")
	assert_equal(brain.lineage(),
		{"parent": "", "generation": 0, "dynasty": "sample-forager-00"},
		"test_load_sample_lineage_dict")

# --- 2-7. Malformed files: push_error + null, never a silent stock brain --

func test_rejects_missing_format() -> void:
	var path := _write_brain_file("no_format", """{
  "role": "worker", "inputs": ["a", "b"], "layers": [2, 2, 2],
  "hidden_activation": "relu", "output_activation": "softmax",
  "outputs": ["FORAGE", "IDLE"],
  "weights": {"l0": [[1, 0], [0, 1]], "l1": [[1, 0], [0, 1]]},
  "biases": {"l0": [0, 0], "l1": [0, 0]}
}""")
	assert_true(BrainScript.from_json_file(path) == null, "test_reject_missing_format")
	_drop_file(path)

func test_rejects_missing_role() -> void:
	var path := _write_brain_file("no_role", """{
  "format": "brain_v0", "inputs": ["a", "b"], "layers": [2, 2, 2],
  "hidden_activation": "relu", "output_activation": "softmax",
  "outputs": ["FORAGE", "IDLE"],
  "weights": {"l0": [[1, 0], [0, 1]], "l1": [[1, 0], [0, 1]]},
  "biases": {"l0": [0, 0], "l1": [0, 0]}
}""")
	assert_true(BrainScript.from_json_file(path) == null, "test_reject_missing_role")
	_drop_file(path)

func test_rejects_bad_role() -> void:
	var path := _write_brain_file("bad_role", """{
  "format": "brain_v0", "role": "drone", "inputs": ["a", "b"], "layers": [2, 2, 2],
  "hidden_activation": "relu", "output_activation": "softmax",
  "outputs": ["FORAGE", "IDLE"],
  "weights": {"l0": [[1, 0], [0, 1]], "l1": [[1, 0], [0, 1]]},
  "biases": {"l0": [0, 0], "l1": [0, 0]}
}""")
	assert_true(BrainScript.from_json_file(path) == null, "test_reject_bad_role")
	_drop_file(path)

func test_rejects_weight_shape_mismatch() -> void:
	# l0 rows are width 3 but layers[1] = 2: the shape law must refuse it.
	var path := _write_brain_file("bad_shape", """{
  "format": "brain_v0", "role": "worker", "inputs": ["a", "b"], "layers": [2, 2, 2],
  "hidden_activation": "relu", "output_activation": "softmax",
  "outputs": ["FORAGE", "IDLE"],
  "weights": {"l0": [[1, 0, 0], [0, 1, 0]], "l1": [[1, 0], [0, 1]]},
  "biases": {"l0": [0, 0], "l1": [0, 0]}
}""")
	assert_true(BrainScript.from_json_file(path) == null, "test_reject_weight_shape_mismatch")
	_drop_file(path)

func test_rejects_missing_weight_layer() -> void:
	var path := _write_brain_file("no_l1", """{
  "format": "brain_v0", "role": "worker", "inputs": ["a", "b"], "layers": [2, 2, 2],
  "hidden_activation": "relu", "output_activation": "softmax",
  "outputs": ["FORAGE", "IDLE"],
  "weights": {"l0": [[1, 0], [0, 1]]},
  "biases": {"l0": [0, 0], "l1": [0, 0]}
}""")
	assert_true(BrainScript.from_json_file(path) == null, "test_reject_missing_weights_l1")
	_drop_file(path)

func test_rejects_unknown_output_name() -> void:
	# Spec sec 1: outputs are ALWAYS a subset of the closed-enum candidate
	# names — a net cannot invent a task the gates never build.
	var path := _write_brain_file("bad_output", """{
  "format": "brain_v0", "role": "worker", "inputs": ["a", "b"], "layers": [2, 2, 2],
  "hidden_activation": "relu", "output_activation": "softmax",
  "outputs": ["FORAGE", "WING_IT"],
  "weights": {"l0": [[1, 0], [0, 1]], "l1": [[1, 0], [0, 1]]},
  "biases": {"l0": [0, 0], "l1": [0, 0]}
}""")
	assert_true(BrainScript.from_json_file(path) == null, "test_reject_unknown_output_name")
	_drop_file(path)

# --- 8-10. The seam math --------------------------------------------------

func test_score_math_hand_computed() -> void:
	var brain = BrainScript.from_json_file(SAMPLE_PATH)
	if brain == null:
		assert_true(false, "test_score_math_hand_computed", "sample brain failed to load")
		return
	var scored: Dictionary = brain.score(_candidates(), _labeled_features())
	assert_true(scored.has(AntState.Task.FORAGE) and scored.has(AntState.Task.IDLE) \
		and scored.has(AntState.Task.DIG) and scored.has(AntState.Task.MOVE),
		"test_score_same_shape", "keys: " + str(scored.keys()))
	assert_approx_equal(float(scored[AntState.Task.FORAGE]), P0, 1e-4, "test_score_forage_softmax_p0")
	assert_approx_equal(float(scored[AntState.Task.IDLE]), P1, 1e-4, "test_score_idle_softmax_p1")
	# Candidates the net does not speak keep their floor score exactly.
	assert_approx_equal(float(scored[AntState.Task.DIG]), 5.0, 1e-9, "test_score_unknown_keeps_floor")
	assert_approx_equal(float(scored[AntState.Task.MOVE]), 2.25, 1e-9, "test_score_unknown_floor_exact")

func test_score_maps_by_task_name_without_labels() -> void:
	# Without cand_names the fallback resolves AntState.Task names; the net's
	# outputs (FORAGE/IDLE) carry no threat-space collisions, so the mapping
	# must land exactly where the labeled case landed.
	var brain = BrainScript.from_json_file(SAMPLE_PATH)
	if brain == null:
		assert_true(false, "test_score_maps_by_task_name_without_labels", "sample brain failed to load")
		return
	var scored: Dictionary = brain.score(_candidates(), {"ant": {"a": 1.0, "b": 2.0}})
	assert_approx_equal(float(scored[AntState.Task.FORAGE]), P0, 1e-4, "test_score_fallback_forage")
	assert_approx_equal(float(scored[AntState.Task.IDLE]), P1, 1e-4, "test_score_fallback_idle")
	assert_approx_equal(float(scored[AntState.Task.DIG]), 5.0, 1e-9, "test_score_fallback_floor")

func test_softmax_sums_to_one() -> void:
	var brain = BrainScript.from_json_file(SAMPLE_PATH)
	if brain == null:
		assert_true(false, "test_softmax_sums_to_one", "sample brain failed to load")
		return
	var scored: Dictionary = brain.score(_candidates(), _labeled_features())
	var total := float(scored[AntState.Task.FORAGE]) + float(scored[AntState.Task.IDLE])
	assert_approx_equal(total, 1.0, 1e-4, "test_softmax_total_is_one")

# --- 11. The stock brain is the identity seam -----------------------------

func test_stock_score_identity() -> void:
	var candidates := {"ignore": 0.0, "engage": 2.4, "alarm": 1.8}
	var scored: Dictionary = BrainScript.stock_score(candidates)
	# The identity seam hands the gate its own scores straight back — the
	# stock brain IS today's hand laws, no copies, no drift.
	assert_true(scored == candidates, "test_stock_score_values_identical")
	assert_true(scored.keys() == candidates.keys(), "test_stock_score_same_keys")
