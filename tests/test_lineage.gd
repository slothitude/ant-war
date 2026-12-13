extends SceneTree
class_name TestLineage

## LINEAGE acceptance tests (spec sec 14 gate): every brain carries its
## ancestry (parent, generation, dynasty) and the ladder tracks dynasties so
## the evolution of successful minds is readable history, not a scoreboard.
## Run with:
##   godot --headless --path . --script res://tests/test_lineage.gd
## Expected output: LINEAGE TESTS: PASS
##
## THE FOUNDER LAW: no parent -> generation 0, dynasty = own name.
## THE INHERITANCE LAW: a child of an entry ON THE LADDER inherits that
## entry's dynasty and takes generation + 1; a parent not on the ladder (or
## a brain naming itself) keeps the founder law with a push_warning (the
## warning itself is not assertable headless — the FIELDS are the law).

const BrainScript := preload("res://scripts/simulation/ant_brain.gd")
const RunnerScript := preload("res://scripts/simulation/match_runner.gd")
const SAMPLE_PATH := "res://tests/fixtures/brain_v0_sample.json"

const LADDER_A := "user://test_lineage_ladder_a.json"
const LADDER_B := "user://test_lineage_ladder_b.json"
const LADDER_C := "user://test_lineage_ladder_c.json"

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	pass

func _initialize() -> void:  # SceneTree entry
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR LINEAGE TESTS ===")

	# --- the brain carries its ancestry ---
	test_brain_founder_law()
	test_brain_declared_lineage()
	test_brain_child_dynasty_seed()
	test_brain_rejects_negative_generation()
	test_brain_rejects_fractional_generation()
	test_brain_rejects_empty_parent()
	test_brain_rejects_empty_dynasty()
	test_brain_forward_compat_old_format()
	test_brain_lineage_never_touches_scoring()

	# --- the ladder tracks dynasties ---
	test_ladder_founder_law()
	test_ladder_inheritance_law()
	test_ladder_dynasty_tracked_across_names()
	test_ladder_unknown_parent_is_founder()
	test_ladder_self_parent_is_founder()
	test_ladder_existing_entry_never_restamps()
	test_ladder_elo_fields_untouched()
	test_ladder_determinism()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("LINEAGE TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("LINEAGE TESTS: FAIL")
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

# --- helpers -----------------------------------------------------------

## A minimal valid 2-2-2 brain_v0 body (identity weights, zero biases), with
## `extras` spliced in as raw JSON (lineage fields, or junk for forward-compat).
func _brain_body(brain_name: String, extras: String = "") -> String:
	var comma := ",\n" if not extras.strip_edges().is_empty() else ""
	return """{
  "format": "brain_v0",
  "name": "%s"%s%s,
  "role": "worker",
  "inputs": ["a", "b"],
  "layers": [2, 2, 2],
  "hidden_activation": "relu",
  "output_activation": "softmax",
  "outputs": ["FORAGE", "IDLE"],
  "weights": {"l0": [[1, 0], [0, 1]], "l1": [[1, 0], [0, 1]]},
  "biases": {"l0": [0, 0], "l1": [0, 0]}
}""" % [brain_name, comma, extras]

## Write the body into the user dir (never res://) and load it through the
## real file seam, so the lineage law holds for from_json_file too.
func _load_brain(tag: String, brain_name: String, extras: String = ""):
	var path := "user://brain_lineage_%s.json" % tag
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(_brain_body(brain_name, extras))
	file.close()
	var brain = BrainScript.from_json_file(path)
	DirAccess.remove_absolute(path)
	return brain

func _candidates() -> Dictionary:
	return {
		AntState.Task.FORAGE: 0.0,
		AntState.Task.IDLE: 0.0,
		AntState.Task.DIG: 5.0,  # the net does not speak DIG: floor kept
	}

func _features() -> Dictionary:
	return {
		"ant": {"a": 1.0, "b": 2.0},
		"cand": {
			AntState.Task.FORAGE: {},
			AntState.Task.IDLE: {},
			AntState.Task.DIG: {},
		},
		"cand_names": {
			AntState.Task.FORAGE: "FORAGE",
			AntState.Task.IDLE: "IDLE",
			AntState.Task.DIG: "DIG",
		},
	}

func _drop_ladder(path: String) -> void:
	DirAccess.remove_absolute(path)

## The lineage keys a fresh entry must carry, asserted in one go.
func _assert_entry_lineage(ladder: Dictionary, entry_name: String, want_parent: Variant,
		want_generation: int, want_dynasty: String, test_tag: String) -> void:
	assert_true(ladder.has(entry_name), "test_" + test_tag + "_entry_exists", entry_name)
	if not ladder.has(entry_name):
		return
	var entry: Dictionary = ladder[entry_name]
	assert_true(entry.get("parent", "?") == want_parent,
		"test_" + test_tag + "_parent",
		"parent: " + str(entry.get("parent")) + " want " + str(want_parent))
	assert_true(int(entry.get("generation", -1)) == want_generation,
		"test_" + test_tag + "_generation",
		"generation: " + str(entry.get("generation")) + " want " + str(want_generation))
	assert_true(str(entry.get("dynasty", "")) == want_dynasty,
		"test_" + test_tag + "_dynasty",
		"dynasty: " + str(entry.get("dynasty")) + " want " + str(want_dynasty))

# --- 1. THE BRAIN CARRIES ITS ANCESTRY -------------------------------------

func test_brain_founder_law() -> void:
	var brain = _load_brain("founder", "firehill")
	assert_true(brain != null, "test_brain_founder_loads", "from_json_file returned null")
	if brain == null:
		return
	assert_true(brain.is_founder(), "test_brain_founder_is_founder")
	assert_equal(brain.parent_name, "", "test_brain_founder_parent_empty")
	assert_equal(brain.generation, 0, "test_brain_founder_generation_zero")
	assert_equal(brain.dynasty, "firehill", "test_brain_founder_dynasty_is_own_name")
	assert_equal(brain.lineage(), {"parent": "", "generation": 0, "dynasty": "firehill"},
		"test_brain_founder_lineage_dict")

func test_brain_declared_lineage() -> void:
	var brain = _load_brain("declared", "mortar-iv",
		'"parent": "mortar-iii", "generation": 3, "dynasty": "Mortar"')
	assert_true(brain != null, "test_brain_declared_loads", "from_json_file returned null")
	if brain == null:
		return
	assert_false(brain.is_founder(), "test_brain_declared_not_founder")
	assert_equal(brain.parent_name, "mortar-iii", "test_brain_declared_parent")
	assert_equal(brain.generation, 3, "test_brain_declared_generation")
	assert_equal(brain.dynasty, "Mortar", "test_brain_declared_dynasty")
	assert_equal(brain.lineage(),
		{"parent": "mortar-iii", "generation": 3, "dynasty": "Mortar"},
		"test_brain_declared_lineage_dict")

func test_brain_child_dynasty_seed() -> void:
	# A child that names its parent but carries no dynasty inherits the parent
	# NAME as its dynasty seed (exact when the parent was a founder); the
	# ladder re-resolves the true dynasty against the parent's real entry.
	var brain = _load_brain("seed", "mortar-iv", '"parent": "mortar-iii", "generation": 3')
	assert_true(brain != null, "test_brain_seed_loads", "from_json_file returned null")
	if brain == null:
		return
	assert_equal(brain.dynasty, "mortar-iii", "test_brain_seed_dynasty_inherits_parent_name")

func test_brain_rejects_negative_generation() -> void:
	var brain = _load_brain("neg_gen", "bad-line",
		'"parent": "x", "generation": -1')
	assert_true(brain == null, "test_brain_reject_negative_generation",
		"a negative generation must be a rejected brain, not a clamped one")

func test_brain_rejects_fractional_generation() -> void:
	var brain = _load_brain("frac_gen", "bad-line",
		'"parent": "x", "generation": 1.5')
	assert_true(brain == null, "test_brain_reject_fractional_generation",
		"a fractional generation must be a rejected brain")

func test_brain_rejects_empty_parent() -> void:
	var brain = _load_brain("empty_parent", "bad-line", '"parent": ""')
	assert_true(brain == null, "test_brain_reject_empty_parent",
		"a present-but-empty parent must be rejected, not read as founder")

func test_brain_rejects_empty_dynasty() -> void:
	var brain = _load_brain("empty_dynasty", "bad-line", '"dynasty": ""')
	assert_true(brain == null, "test_brain_reject_empty_dynasty",
		"a present-but-empty dynasty must be rejected")

func test_brain_forward_compat_old_format() -> void:
	# An old-format brain (no lineage fields) plus an UNKNOWN extra field:
	# both load fine, as founders — unknown fields never break the v0 loader.
	var brain = _load_brain("compat", "sample-forager-00", '"mood": "sunny"')
	assert_true(brain != null, "test_brain_compat_unknown_field_loads",
		"an unknown field must be ignored, not rejected")
	if brain != null:
		assert_true(brain.is_founder(), "test_brain_compat_is_founder")
		assert_equal(brain.dynasty, "sample-forager-00", "test_brain_compat_dynasty")
	var sample = BrainScript.from_json_file(SAMPLE_PATH)
	assert_true(sample != null, "test_brain_compat_sample_fixture_loads")
	if sample != null:
		assert_true(sample.is_founder(), "test_brain_compat_sample_is_founder")
		assert_equal(sample.generation, 0, "test_brain_compat_sample_generation")
		assert_equal(sample.dynasty, "sample-forager-00", "test_brain_compat_sample_dynasty")

func test_brain_lineage_never_touches_scoring() -> void:
	# Lineage is metadata: the same net with and without ancestry fields must
	# produce byte-identical scores (the seam math stays untouched).
	var plain = _load_brain("score_plain", "twin")
	var lined = _load_brain("score_lined", "twin",
		'"parent": "twin-zero", "generation": 4, "dynasty": "Twin"')
	assert_true(plain != null and lined != null, "test_brain_score_twins_load")
	if plain == null or lined == null:
		return
	var scored_plain: Dictionary = plain.score(_candidates(), _features())
	var scored_lined: Dictionary = lined.score(_candidates(), _features())
	assert_true(scored_plain == scored_lined, "test_brain_score_identical_with_lineage",
		"plain: " + str(scored_plain) + " lined: " + str(scored_lined))
	# And the floor law survives: DIG keeps its floor score in both.
	assert_equal(float(scored_lined[AntState.Task.DIG]), 5.0, "test_brain_score_floor_kept")

# --- 2. THE LADDER TRACKS DYNASTIES -----------------------------------------

func test_ladder_founder_law() -> void:
	_drop_ladder(LADDER_A)
	var ladder: Dictionary = RunnerScript.ladder_update(LADDER_A, "firehill", "stock", "A")
	_assert_entry_lineage(ladder, "firehill", null, 0, "firehill", "founder_a")
	_assert_entry_lineage(ladder, "stock", null, 0, "stock", "founder_b")
	_drop_ladder(LADDER_A)

func test_ladder_inheritance_law() -> void:
	# Match 1 crowns the founder. Match 2 fields a child of that founder: it
	# inherits the parent's dynasty and takes generation + 1. Match 3 fields
	# the grandchild: dynasty holds, generation climbs again.
	_drop_ladder(LADDER_B)
	RunnerScript.ladder_update(LADDER_B, "mortar-i", "stock", "A")
	var ladder2: Dictionary = RunnerScript.ladder_update(LADDER_B, "mortar-ii", "stock", "B", 32.0, "mortar-i")
	_assert_entry_lineage(ladder2, "mortar-ii", "mortar-i", 1, "mortar-i", "child")
	var ladder3: Dictionary = RunnerScript.ladder_update(LADDER_B, "mortar-iii", "stock", "A", 32.0, "mortar-ii")
	_assert_entry_lineage(ladder3, "mortar-iii", "mortar-ii", 2, "mortar-i", "grandchild")
	_drop_ladder(LADDER_B)

func test_ladder_dynasty_tracked_across_names() -> void:
	# THE STORY (spec sec 14): three brains, three different names, ONE
	# dynasty — the ladder tracks the line, not just individuals. The second
	# match fields BOTH descendants at once: the parent is registered (A
	# before B) in the same call, so the grandchild still inherits.
	_drop_ladder(LADDER_C)
	RunnerScript.ladder_update(LADDER_C, "mortar-i", "stock", "A")
	var ladder: Dictionary = RunnerScript.ladder_update(
		LADDER_C, "mortar-ii", "mortar-iii", "A", 32.0, "mortar-i", "mortar-ii")
	assert_true(str(ladder["mortar-i"]["dynasty"]) == "mortar-i",
		"test_dynasty_founder_dynasty", str(ladder["mortar-i"]["dynasty"]))
	assert_true(str(ladder["mortar-ii"]["dynasty"]) == "mortar-i",
		"test_dynasty_child_shares_founder_dynasty", str(ladder["mortar-ii"]["dynasty"]))
	assert_true(str(ladder["mortar-iii"]["dynasty"]) == "mortar-i",
		"test_dynasty_grandchild_shares_founder_dynasty", str(ladder["mortar-iii"]["dynasty"]))
	assert_true("mortar-ii" != "mortar-iii", "test_dynasty_names_differ")
	var generations: Array = [int(ladder["mortar-i"]["generation"]),
		int(ladder["mortar-ii"]["generation"]), int(ladder["mortar-iii"]["generation"])]
	assert_true(generations == [0, 1, 2], "test_dynasty_generations_climb", str(generations))
	var dynasties: Array = [str(ladder["mortar-i"]["dynasty"]),
		str(ladder["mortar-ii"]["dynasty"]), str(ladder["mortar-iii"]["dynasty"])]
	assert_true(dynasties.count(dynasties[0]) == dynasties.size(),
		"test_dynasty_all_three_one_line", str(dynasties))
	_drop_ladder(LADDER_C)

func test_ladder_unknown_parent_is_founder() -> void:
	_drop_ladder(LADDER_A)
	# "ghost" was never ranked: the child keeps the founder law (the warning
	# fires headless-visible on stderr; the FIELDS are the assertable law).
	var ladder: Dictionary = RunnerScript.ladder_update(LADDER_A, "orphan", "stock", "A", 32.0, "ghost")
	_assert_entry_lineage(ladder, "orphan", null, 0, "orphan", "orphan")
	_drop_ladder(LADDER_A)

func test_ladder_self_parent_is_founder() -> void:
	_drop_ladder(LADDER_A)
	var ladder: Dictionary = RunnerScript.ladder_update(LADDER_A, "narcissus", "stock", "draw", 32.0, "narcissus")
	_assert_entry_lineage(ladder, "narcissus", null, 0, "narcissus", "self_parent")
	_drop_ladder(LADDER_A)

func test_ladder_existing_entry_never_restamps() -> void:
	_drop_ladder(LADDER_B)
	RunnerScript.ladder_update(LADDER_B, "alpha", "beta", "A")
	# alpha is already ranked: a later update claiming a parent for it must
	# move only the ELO, never the lineage.
	var ladder: Dictionary = RunnerScript.ladder_update(LADDER_B, "alpha", "gamma", "B", 32.0, "beta")
	_assert_entry_lineage(ladder, "alpha", null, 0, "alpha", "existing_alpha")
	# And the second match's ELO actually landed (proof the update happened).
	assert_true(float(ladder["alpha"]["elo"]) < 1500.0,
		"test_existing_alpha_elo_moved", str(ladder["alpha"]["elo"]))
	_drop_ladder(LADDER_B)

func test_ladder_elo_fields_untouched() -> void:
	# THE CONTRACT: lineage fields are ADDITIVE. The exact legacy math —
	# 1500 start, k=32, symmetric expectations, the W/L/D counters — must be
	# byte-for-byte the old law, lineage or no lineage.
	_drop_ladder(LADDER_C)
	var ladder: Dictionary = RunnerScript.ladder_update(LADDER_C, "alpha", "beta", "A", 32.0, "", "ghost")
	# expected_a = 1/(1+10^((1500-1500)/400)) = 0.5 -> elo += 32*(1-0.5) = 16.
	assert_true(absf(float(ladder["alpha"]["elo"]) - 1516.0) < 1e-9,
		"test_elo_alpha_1516", str(ladder["alpha"]["elo"]))
	assert_true(absf(float(ladder["beta"]["elo"]) - 1484.0) < 1e-9,
		"test_elo_beta_1484", str(ladder["beta"]["elo"]))
	assert_equal(int(ladder["alpha"]["wins"]), 1, "test_elo_alpha_wins")
	assert_equal(int(ladder["beta"]["losses"]), 1, "test_elo_beta_losses")
	assert_equal(int(ladder["beta"]["draws"]), 0, "test_elo_beta_draws_zero")
	# beta declared a parent that was not on the ladder: founder law held.
	_assert_entry_lineage(ladder, "beta", null, 0, "beta", "elo_founder_beta")
	# Round trip: the saved file must carry null parent, not the string "null".
	var reloaded: Dictionary = RunnerScript.load_ladder(LADDER_C)
	assert_true(reloaded.has("alpha") and reloaded["alpha"].get("parent") == null,
		"test_elo_roundtrip_parent_null", str(reloaded.get("alpha", {})))
	assert_equal(int(reloaded["beta"]["generation"]), 0, "test_elo_roundtrip_generation")
	_drop_ladder(LADDER_C)

func test_ladder_determinism() -> void:
	# Same seed of updates -> the same ladder bytes, twice, into two files.
	_drop_ladder(LADDER_A)
	_drop_ladder(LADDER_B)
	var history: Array = [
		["mortar-i", "stock", "A", 32.0, ""],
		["mortar-ii", "stock", "B", 32.0, "mortar-i"],
		["mortar-iii", "stock", "A", 32.0, "mortar-ii"],
		["mortar-iii", "mortar-ii", "draw", 32.0, ""],
	]
	for row in history:
		RunnerScript.ladder_update(LADDER_A, row[0], row[1], row[2], row[3], row[4])
		RunnerScript.ladder_update(LADDER_B, row[0], row[1], row[2], row[3], row[4])
	assert_true(_file_text(LADDER_A) == _file_text(LADDER_B),
		"test_ladder_determinism_identical_bytes",
		"two identical update histories must write byte-identical ladders")
	# A change in declared lineage changes the story, deterministically: the
	# same matches with an unknown parent give a different (still stable)
	# ladder than the founder path.
	_drop_ladder(LADDER_C)
	for row in history:
		RunnerScript.ladder_update(LADDER_C, row[0], row[1], row[2], row[3], "ghost")
	assert_true(_file_text(LADDER_C) != _file_text(LADDER_A),
		"test_ladder_lineage_changes_the_story", "founder vs orphan law must differ")
	_drop_ladder(LADDER_A)
	_drop_ladder(LADDER_B)
	_drop_ladder(LADDER_C)

func _file_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return "<missing>"
	var text := file.get_as_text()
	file.close()
	return text
