extends SceneTree
class_name TestQueenMap

## THE QUEEN'S PERMANENT MAP (P4) Acceptance Tests — the §11 address decode,
## THE ARCHIVE LAW (commit), the merge law (confirmations), the navigation
## read (nearest), THE PERMANENCE LAW (scent death never erases the map), the
## counter-intel seam, and determinism. Run with:
##   godot --headless --path . --script res://tests/test_queen_map.gd
## Expected output: QUEEN MAP TESTS: PASS
##
## The field is PheromoneField (the 30-second law lives there); the map is
## ColonyMap (the archive). The coordinator wires the queen; these tests are
## the law proof. The decode is exercised against hand-encoded §11 vectors —
## FOOD % = longitude/x, SCOUT % = latitude/z, ENEMY % = foe flag, HOME % =
## the description band — over the alphabet's MAP_PCT_STEP 4% grid.

const Pher := preload("res://scripts/simulation/pheromone_field.gd")
const ColonyMapScript := preload("res://scripts/simulation/colony_map.gd")

const WORLD := Rect2(-50, -50, 100, 100)
const ADDR_TOL := 0.001          # chosen targets decode exactly (they sit on band centres)
const ALPHA_TOL := 2.01          # the alphabet law: within half a 4% step (2 m of a 100 m world)

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	pass

func _initialize() -> void:  # SceneTree entry
	seed(20261212)
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR QUEEN'S PERMANENT MAP TESTS (P4) ===")

	test_decode_addresses_per_the_protocol()
	test_kind_bands_decode_to_the_four_buckets()
	test_foe_flag_is_the_enemy_percent()
	test_commit_archives_a_food_address()
	test_commit_archives_the_foe_flag_alone()
	test_commit_skips_below_the_archive_law()
	test_commit_needs_the_queen_to_sense_it()
	test_one_hearing_per_commit()
	test_merge_two_commits_one_entry_two_confirmations()
	test_nearest_by_kind_the_strongest_nearest_read()
	test_nearest_empty_kind_returns_nothing()
	test_permanence_field_death_does_not_erase_the_map()
	test_stale_prune_is_a_deliberate_noop()
	test_mark_lost_strikes_navigation_keeps_the_record()
	test_determinism_same_inputs_identical_map()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("QUEEN MAP TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("QUEEN MAP TESTS: FAIL")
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
	return Pher.new(WORLD)  # 100 m across, 2 m cells

## The §11 ENCODER for the tests (the wild-type write side, inverted): given a
## world address, lay the 4-vector that DECODES to it, at the queen's feet —
## FOOD % carries longitude/x, SCOUT % latitude/z, ENEMY % the foe flag,
## HOME % the description band's raw strength. pct = world coord + 50 on a
## 100 m world, so targets at (coord + 50) % 4 == 2 land exactly on band
## centres and decode to the decimal.
func _encode(field, target: Vector2, home_strength: float, foe: bool, at: Vector3) -> void:
	var food: float = (target.x - WORLD.position.x) / WORLD.size.x * Pher.PHER_MAX
	var scout: float = (target.y - WORLD.position.y) / WORLD.size.y * Pher.PHER_MAX
	field.deposit(at, Pher.Channel.FOOD, food)
	field.deposit(at, Pher.Channel.SCOUT, scout)
	field.deposit(at, Pher.Channel.HOME, home_strength)
	if foe:
		field.deposit(at, Pher.Channel.ENEMY, 0.5 * Pher.PHER_MAX)  # 50% — a clear flag

func _first_entry(map: Dictionary) -> Dictionary:
	for key in map:
		return map[key]
	return {}

## One NEWS ARRIVAL: a fresh field carrying one encoded §11 vector at the
## queen's feet (the relay carried it; the scent that carried it is its own).
## Each commit() call gets its own field — deposits are additive per cell, so
## stacking two arrivals on one field would smear the second address.
func _news_field(target: Vector2, home_strength: float, foe: bool, at: Vector3):
	var field = _new_field()
	_encode(field, target, home_strength, foe, at)
	return field

# --- 1. THE §11 DECODE — the duplicated wild-type law --------------------

func test_decode_addresses_per_the_protocol() -> void:
	# FOOD 30% x SCOUT 62% -> world (-20, 12) on a 100 m rect.
	var chem := {0: 3.0, 1: 0.0, 2: 1.2, 3: 6.2}
	var d: Dictionary = ColonyMapScript.decode_read(chem, Pher.PHER_MAX, WORLD)
	var pos: Vector2 = d["pos"]
	assert_approx_equal(pos.x, -20.0, ADDR_TOL, "test_decode_food_pct_is_longitude_x")
	assert_approx_equal(pos.y, 12.0, ADDR_TOL, "test_decode_scout_pct_is_latitude_z")
	assert_false(bool(d["foe"]), "test_decode_no_enemy_no_foe")
	# The alphabet: a raw percent between band centres quantizes to the nearest
	# 4% step centre — the address language is coarse on purpose (spec sec 11).
	var chem2 := {0: 3.5, 1: 0.0, 2: 1.2, 3: 6.2}  # FOOD 35% raw -> 34% step centre
	var d2: Dictionary = ColonyMapScript.decode_read(chem2, Pher.PHER_MAX, WORLD)
	assert_approx_equal(Vector2(d2["pos"]).x, -16.0, ADDR_TOL, "test_decode_quantizes_to_the_alphabet")

func test_kind_bands_decode_to_the_four_buckets() -> void:
	# Four equal HOME bands in enum order: FOOD | FOE | DIG | RALLY (band
	# edges at 25/50/75% — the quantized percent bands, PHER_MAX-scaled).
	var cases := [[0.8, 0], [2.8, 1], [5.4, 2], [7.8, 3]]  # 8% 28% 54% 78% -> bands 0 1 2 3
	for c in cases:
		var chem := {0: 3.0, 1: 0.0, 2: float(c[0]), 3: 6.2}
		var d: Dictionary = ColonyMapScript.decode_read(chem, Pher.PHER_MAX, WORLD)
		assert_equal(int(d["kind"]), int(c[1]), "test_home_band_" + str(c[0]) + "_decodes_kind_" + str(c[1]))
		# ...and the raw strength rides along for the commit gate.
		assert_approx_equal(float(d["home_strength"]), float(c[0]), 0.0001,
			"test_home_strength_rides_with_band_" + str(c[1]))

func test_foe_flag_is_the_enemy_percent() -> void:
	var chem := {0: 3.0, 1: 1.0, 2: 1.2, 3: 6.2}  # ENEMY 10% — below the flag floor
	assert_false(bool(ColonyMapScript.decode_read(chem, Pher.PHER_MAX, WORLD)["foe"]),
		"test_enemy_below_floor_is_friend")
	var chem2 := {0: 3.0, 1: 2.5, 2: 1.2, 3: 6.2}  # ENEMY 25% — at/over MAP_FOE_PCT_MIN
	assert_true(bool(ColonyMapScript.decode_read(chem2, Pher.PHER_MAX, WORLD)["foe"]),
		"test_enemy_over_floor_is_foe")

# --- 2. THE ARCHIVE LAW — commit -----------------------------------------

func test_commit_archives_a_food_address() -> void:
	var field = _new_field()
	var map: Dictionary = {}
	var queen := Vector3(-30, 0, 0)
	_encode(field, Vector2(-20, 12), 1.2, false, queen)  # FOOD band, over COMMIT_MIN
	var out: Dictionary = ColonyMapScript.commit(map, queen, field, WORLD, 100)
	assert_equal(map.size(), 1, "test_commit_one_entry")
	var e: Dictionary = _first_entry(map)
	assert_equal(int(e["kind"]), ColonyMapScript.KIND_FOOD, "test_commit_food_bucket")
	assert_false(bool(e["foe"]), "test_commit_food_is_friend")
	assert_equal(int(e["discovered_tick"]), 100, "test_commit_records_the_discovery_tick")
	assert_equal(int(e["confirmations"]), 1, "test_commit_first_hearing")
	assert_true(Vector2(e["pos"]).distance_to(Vector2(-20, 12)) <= ALPHA_TOL,
		"test_commit_address_decoded_within_the_alphabet",
		str(e["pos"]))
	assert_true(out == map, "test_commit_returns_the_map")

func test_commit_archives_the_foe_flag_alone() -> void:
	# Danger is archived on the flag alone: weak HOME (below COMMIT_MIN), foe set.
	var field = _new_field()
	var map: Dictionary = {}
	var queen := Vector3(-30, 0, 0)
	_encode(field, Vector2(-20, 12), 0.8, true, queen)  # FOOD band but 0.8 < COMMIT_MIN
	ColonyMapScript.commit(map, queen, field, WORLD, 40)
	assert_equal(map.size(), 1, "test_foe_flag_commits_alone")
	var e: Dictionary = _first_entry(map)
	assert_true(bool(e["foe"]), "test_foe_entry_is_foe")
	assert_equal(int(e["kind"]), ColonyMapScript.KIND_FOOD, "test_foe_entry_keeps_its_home_band")

func test_commit_skips_below_the_archive_law() -> void:
	var field = _new_field()
	var map: Dictionary = {}
	var queen := Vector3(-30, 0, 0)
	# A whisper below COMMIT_MIN with no flag: news without a commit law.
	_encode(field, Vector2(-20, 12), 0.4, false, queen)
	ColonyMapScript.commit(map, queen, field, WORLD, 10)
	assert_equal(map.size(), 0, "test_weak_unflagged_news_is_not_archived")
	# A loud RALLY description: the gate covers foe/food/dig only (spec law).
	var field2 = _new_field()
	var map2: Dictionary = {}
	_encode(field2, Vector2(-20, 12), 8.0, false, queen)  # 80% -> RALLY band
	ColonyMapScript.commit(map2, queen, field2, WORLD, 10)
	assert_equal(map2.size(), 0, "test_rally_band_has_no_commit_law_yet")

func test_commit_needs_the_queen_to_sense_it() -> void:
	# The news must REACH the queen: a scent one cell past her QUEEN_SENSE_R
	# ring reads zero under every sample — nothing is archived (the relay law,
	# not the archive, is what carries news across the map).
	var field = _new_field()
	var map: Dictionary = {}
	var queen := Vector3(-30, 0, 0)
	_encode(field, Vector2(-20, 12), 1.2, false, queen + Vector3(6, 0, 0))
	ColonyMapScript.commit(map, queen, field, WORLD, 10)
	assert_equal(map.size(), 0, "test_out_of_earshot_news_is_not_archived")
	# ...and within her ring she hears it.
	var field2 = _new_field()
	var map2: Dictionary = {}
	_encode(field2, Vector2(-20, 12), 1.2, false, queen + Vector3(3, 0, 0))
	ColonyMapScript.commit(map2, queen, field2, WORLD, 10)
	assert_equal(map2.size(), 1, "test_within_earshot_news_is_archived")

func test_one_hearing_per_commit() -> void:
	# THE QUEEN HEARD IT ONCE: the same address laid on every one of her nine
	# sample points decodes nine times in ONE commit call and opens ONE entry
	# with ONE confirmation — confirmations count news arrivals (commit
	# calls), not sample points.
	var field = _new_field()
	var map: Dictionary = {}
	var queen := Vector3(-30, 0, 0)
	var s: int = 0
	while s < ColonyMapScript.QUEEN_SAMPLES.size():
		_encode(field, Vector2(-20, 12), 1.2, false,
			queen + ColonyMapScript.QUEEN_SAMPLES[s] * ColonyMapScript.QUEEN_SENSE_R)
		s += 1
	ColonyMapScript.commit(map, queen, field, WORLD, 10)
	assert_equal(map.size(), 1, "test_nine_samples_open_one_entry")
	assert_equal(int(_first_entry(map)["confirmations"]), 1, "test_one_hearing_counts_once")

# --- 3. THE MERGE LAW — confirmations, not duplicates ---------------------

func test_merge_two_commits_one_entry_two_confirmations() -> void:
	var map: Dictionary = {}
	var queen := Vector3(-30, 0, 0)
	ColonyMapScript.commit(map, queen, _news_field(Vector2(-20, 12), 1.2, false, queen), WORLD, 100)
	var first: Dictionary = _first_entry(map)
	var first_pos: Vector2 = first["pos"]
	# A second news arrival 4 m away (same bucket, inside MAP_MERGE_RADIUS):
	# the entry MERGES — confirmations 2, the discovery point and tick stay
	# FIRST hear, the strength refreshes to the latest news.
	ColonyMapScript.commit(map, queen, _news_field(first_pos + Vector2(3, 0), 1.8, false, queen), WORLD, 200)
	assert_equal(map.size(), 1, "test_merge_no_duplicate_entry")
	assert_equal(int(first["confirmations"]), 2, "test_merge_confirmations_grow")
	assert_equal(int(first["discovered_tick"]), 100, "test_merge_keeps_first_discovery_tick")
	assert_true(Vector2(first["pos"]).distance_to(first_pos) <= ALPHA_TOL,
		"test_merge_keeps_first_discovery_point")
	assert_approx_equal(float(first["strength"]), 1.8, 0.0001, "test_merge_refreshes_strength")

# --- 4. THE NAVIGATION READ — nearest() -----------------------------------

## Two DIG addresses on the atlas, one hearing each (equal evidence):
## D1 near the query (weak whisper), D2 far away (loud). Both decode exact.
func _navigation_map() -> Dictionary:
	var map: Dictionary = {}
	var d1_queen := Vector3(-18, 0, 12)
	var d2_queen := Vector3(-44, 0, 12)
	ColonyMapScript.commit(map, d1_queen, _news_field(Vector2(-20, 12), 5.2, false, d1_queen), WORLD, 100)
	ColonyMapScript.commit(map, d2_queen, _news_field(Vector2(-46, 12), 7.0, false, d2_queen), WORLD, 110)
	return map

func test_nearest_by_kind_the_strongest_nearest_read() -> void:
	var map: Dictionary = _navigation_map()
	assert_equal(map.size(), 2, "test_navigation_map_two_entries")
	# At equal evidence the NEARER address wins.
	var near_read: Dictionary = ColonyMapScript.nearest(map, ColonyMapScript.KIND_DIG, Vector3(-18, 0, 12))
	assert_true(not near_read.is_empty(), "test_nearest_finds_dig")
	assert_true(Vector2(near_read["pos"]).distance_to(Vector2(-20, 12)) <= ALPHA_TOL,
		"test_nearest_equal_evidence_prefers_near")
	# THE STRONGEST/NEAREST LAW: the well-confirmed loud address beats the
	# nearer whisper — confirmations * strength / (1 + distance). Eight more
	# arrivals confirm D2 (fresh field each: news arrives, scent dies).
	var d2_queen := Vector3(-44, 0, 12)
	for c in range(8):
		ColonyMapScript.commit(map, d2_queen,
			_news_field(Vector2(-46, 12), 7.0, false, d2_queen), WORLD, 120 + c)
	assert_equal(int(map["%d:%d:%d" % [ColonyMapScript.KIND_DIG, -7, 2]]["confirmations"]), 9,
		"test_nine_arrivals_nine_confirmations")
	var far_read: Dictionary = ColonyMapScript.nearest(map, ColonyMapScript.KIND_DIG, Vector3(-24, 0, 12))
	assert_true(not far_read.is_empty(), "test_nearest_still_finds_dig")
	assert_true(Vector2(far_read["pos"]).distance_to(Vector2(-44, 12)) <= ALPHA_TOL,
		"test_nearest_strong_evidence_beats_near_whisper",
		str(far_read.get("pos")))

func test_nearest_empty_kind_returns_nothing() -> void:
	var map: Dictionary = _navigation_map()
	assert_true(ColonyMapScript.nearest(map, ColonyMapScript.KIND_FOOD, Vector3.ZERO).is_empty(),
		"test_nearest_no_food_entries_returns_empty")
	assert_true(ColonyMapScript.nearest(map, ColonyMapScript.KIND_RALLY, Vector3.ZERO).is_empty(),
		"test_nearest_no_rally_entries_returns_empty")
	assert_true(ColonyMapScript.nearest({}, ColonyMapScript.KIND_FOE, Vector3.ZERO).is_empty(),
		"test_nearest_empty_map_returns_empty")

# --- 5. THE PERMANENCE LAW — the map outlives the scent -------------------

func test_permanence_field_death_does_not_erase_the_map() -> void:
	var field = _new_field()
	var map: Dictionary = {}
	var queen := Vector3(-30, 0, 0)
	_encode(field, Vector2(-20, 12), 1.2, false, queen)
	ColonyMapScript.commit(map, queen, field, WORLD, 100)
	# THE 30-SECOND LAW: 31 s of silence kills every cell in the field.
	for i in range(620):
		field.tick(0.05)
	for c in range(4):
		assert_approx_equal(field.channel_total(c), 0.0, 0.0001, "test_field_scent_dead_channel_" + str(c))
	# THE PERMANENCE LAW: the archive does not follow the scent down.
	assert_equal(map.size(), 1, "test_map_survives_scent_death")
	var e: Dictionary = _first_entry(map)
	assert_true(Vector2(e["pos"]).distance_to(Vector2(-20, 12)) <= ALPHA_TOL,
		"test_archived_address_survives")
	assert_equal(int(e["confirmations"]), 1, "test_archived_confirmations_survive")

func test_stale_prune_is_a_deliberate_noop() -> void:
	var map: Dictionary = _navigation_map()
	var snapshot: Dictionary = {}
	for key in map:
		snapshot[key] = str(map[key])
	var out: Dictionary = ColonyMapScript.stale_prune(map, 999999)
	assert_true(out == map, "test_stale_prune_returns_the_map")
	assert_equal(map.size(), 2, "test_stale_prune_erases_nothing")
	for key in map:
		assert_true(snapshot.has(key) and snapshot[key] == str(map[key]),
			"test_stale_prune_entry_untouched_" + str(key))
	assert_equal(ColonyMapScript.MAP_FORGET_TICKS, 36000, "test_forget_horizon_const_pinned")

# --- 6. COUNTER-INTEL — mark_lost ------------------------------------------

func test_mark_lost_strikes_navigation_keeps_the_record() -> void:
	var map: Dictionary = _navigation_map()
	var read: Dictionary = ColonyMapScript.nearest(map, ColonyMapScript.KIND_DIG, Vector3(-18, 0, 12))
	assert_false(read.is_empty(), "test_counterintel_navigation_alive_before")
	ColonyMapScript.mark_lost(read, 500)
	# Struck from navigation — but the colony FALLS BACK to the next address
	# of the kind (a poisoned food find does not blind the foragers to others).
	var fallback: Dictionary = ColonyMapScript.nearest(map, ColonyMapScript.KIND_DIG, Vector3(-18, 0, 12))
	assert_true(not fallback.is_empty(), "test_navigation_falls_back_to_next_address")
	assert_true(Vector2(fallback["pos"]).distance_to(Vector2(-44, 12)) <= ALPHA_TOL,
		"test_lost_entry_is_not_the_fallback")
	# Strike the last one too: navigation has nothing left to aim at.
	ColonyMapScript.mark_lost(fallback, 600)
	assert_true(ColonyMapScript.nearest(map, ColonyMapScript.KIND_DIG, Vector3(-18, 0, 12)).is_empty(),
		"test_lost_entry_skipped_by_navigation")
	# ...and both stay retained in the atlas: the map is permanent, losses
	# included (the counter-intel history is part of the record).
	assert_equal(map.size(), 2, "test_lost_entries_still_in_the_map")
	assert_true(bool(read["lost"]), "test_lost_flag_set")
	assert_equal(int(read["lost_tick"]), 500, "test_lost_tick_recorded")

# --- 7. DETERMINISM — same inputs, identical map ---------------------------

func _commit_scenario() -> Dictionary:
	var map: Dictionary = {}
	var queen := Vector3(-30, 0, 0)
	# Arrival one: a friend food address. Arrival two: the same address comes
	# back FOE-flagged (each arrival its own field — scent does not stack).
	ColonyMapScript.commit(map, queen, _news_field(Vector2(-20, 12), 1.2, false, queen), WORLD, 100)
	ColonyMapScript.commit(map, queen, _news_field(Vector2(-20, 12), 1.8, true, queen), WORLD, 200)
	return map

func test_determinism_same_inputs_identical_map() -> void:
	var a: Dictionary = _commit_scenario()
	var b: Dictionary = _commit_scenario()
	assert_equal(a.size(), b.size(), "test_determinism_same_entry_count")
	assert_equal(a.size(), 1, "test_determinism_scenario_merged_one_entry")
	var keys_a: Array = a.keys()
	for i in range(keys_a.size()):
		var ea: Dictionary = a[keys_a[i]]
		var eb: Dictionary = b[keys_a[i]]
		assert_equal(int(ea["kind"]), int(eb["kind"]), "test_determinism_kind_" + str(i))
		assert_equal(int(ea["confirmations"]), int(eb["confirmations"]), "test_determinism_confirmations_" + str(i))
		assert_equal(int(ea["discovered_tick"]), int(eb["discovered_tick"]), "test_determinism_tick_" + str(i))
		assert_equal(bool(ea["foe"]), bool(eb["foe"]), "test_determinism_foe_" + str(i))
		assert_approx_equal(Vector2(ea["pos"]).x, Vector2(eb["pos"]).x, 1e-9, "test_determinism_pos_x_" + str(i))
		assert_approx_equal(Vector2(ea["pos"]).y, Vector2(eb["pos"]).y, 1e-9, "test_determinism_pos_y_" + str(i))
	# The foe flag ORs across arrivals: evidence is never un-seen.
	assert_true(bool(_first_entry(a)["foe"]), "test_determinism_foe_or_accumulates")

# Required for SceneTree script
func _ready() -> void:
	pass
