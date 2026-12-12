extends SceneTree
class_name TestChemotaxis

## Chemotaxis (P2) Acceptance Tests — the navigation law over the chem radar
## and the address decode (spec sec 10 + sec 11 preview). Run with:
##   godot --headless --path . --script res://tests/test_chemotaxis.gd
## Expected output: CHEMOTAXIS TESTS: PASS
##
## Pure-math law, pure-math tests: a PheromoneField with a rising FOOD trail,
## a fake walker that integrates the law the docstrings prescribe, and the
## address decode checked against the spec's own numbers. Determinism gate:
## two identically-laid fields must produce bit-identical walks (the module
## carries no RNG anywhere).

const Pre := preload("res://scripts/simulation/pheromone_field.gd")
const Chem := preload("res://scripts/simulation/chemotaxis.gd")

# The test trail: rises along +X toward the communicated source (SOURCE_POINT)
# — the walks use a 2D point-source hill, the dialects use the +X band. The
# hill's cross-slope matters: a z-uniform band lets front and side antenna
# probes land in one cell (delta exactly 0) and the walker stalls at bad yaws.
const SOURCE_POINT := Vector3(20, 0, 0)
const HILL_PEAK := 12.5   # raw lay value at the source (clamps at PHER_MAX
                          # into a plateau ring d < 5 m)
const HILL_SLOPE := 0.5   # scent falls this much per metre from the source
const HILL_FLOOR := 0.4   # the far-field floor (always some faint scent)
const RISE_PER_M := 0.2   # band ramp: rising along +X from x=2
const PEAK := 8.0
const BAND_HALF_Z := 10.0

# The fake walker's own laws (the ant integrates; chemotaxis only advises).
const WALK_STEP_M := 2.0        # navigate() walk: metres moved per tick
const BEARING_STEP_M := 1.2     # bearing() walk: metres moved per tick
const TURN_PER_TICK := 6.0      # bearing() walk: yaw_turn_rate (rad/tick) —
                                # bearings are gentle analog values, so the
                                # ant's own turn rate does the amplifying
const WALK_TICKS := 20

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

func _init() -> void:
	pass

func _initialize() -> void:  # SceneTree entry
	run_tests()

func run_tests() -> void:
	print("=== ANT WAR CHEMOTAXIS (NAVIGATION LAW) TESTS ===")

	test_bearing_sign_and_range()
	test_bearing_steers_walker_from_any_yaw()
	test_navigate_climbs_and_reaches_source()
	test_navigate_fallback_when_order_channel_dead()
	test_species_weighting_dialects()
	test_scout_caste_species_agnostic_eye()
	test_decode_address_spec_numbers()
	test_decode_label_foe_and_buckets()
	test_senses_signal_fallback()
	test_determinism_bit_identical_walks()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("CHEMOTAXIS TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("CHEMOTAXIS TESTS: FAIL")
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
	assert_true(abs(actual - expected) <= tolerance, test_name, "Expected ~" + str(expected) + ", got " + str(actual) + " (tolerance " + str(tolerance) + ")")

# --- helpers -----------------------------------------------------------

func _new_field():
	return Pre.new(Rect2(-50, -50, 100, 100))  # 50x50 cells at PHER_CELL 2.0

## Lay a rising trail along +X: v(x) = min(1 + (x-2)*RISE, PEAK), banded
## across z so antenna probes at +/-SIDE_M never leave the scent.
func _lay_rising_band(field, channel: int) -> void:
	var x: float = 2.0
	while x <= 46.0:
		var v: float = minf(1.0 + (x - 2.0) * RISE_PER_M, PEAK)
		var z: float = -BAND_HALF_Z
		while z <= BAND_HALF_Z:
			field.deposit(Vector3(x, 0.0, z), channel, v)
			z += Pre.PHER_CELL
		x += Pre.PHER_CELL

func _trail_value(x: float) -> float:
	return minf(1.0 + (x - 2.0) * RISE_PER_M, PEAK)

## Lay the communicated source as a point hill: scent rises toward
## SOURCE_POINT, falling HILL_SLOPE per metre of distance, floored so the far
## field never goes fully silent. The raw near-source value (HILL_PEAK, above
## PHER_MAX) is deliberate: deposit clamps it into a plateau, and the wide
## slope ring keeps a live gradient under the walker while it swings its nose
## around from a bad heading. Values are computed at each cell's CENTER so the
## +/-z rows stay symmetric about the source's z.
func _lay_source_hill(field, channel: int) -> void:
	var x: float = 0.0
	while x <= 46.0:
		var z: float = -20.0
		while z <= 20.0:
			var center := Vector2(x + 1.0, z + 1.0)
			var dist: float = center.distance_to(Vector2(SOURCE_POINT.x, SOURCE_POINT.z))
			var v: float = maxf(HILL_PEAK - dist * HILL_SLOPE, HILL_FLOOR)
			field.deposit(Vector3(x, 0.0, z), channel, v)
			z += Pre.PHER_CELL
		x += Pre.PHER_CELL

# --- the read (bearing) ------------------------------------------------

func test_bearing_sign_and_range() -> void:
	var field = _new_field()
	_lay_rising_band(field, Pre.Channel.FOOD)
	var pos := Vector3(5, 0, 0)

	# Facing up the rise: the FRONT antenna reads stronger -> delta > 0.
	var b_up: float = Chem.bearing(field, pos, Pre.Channel.FOOD, Chem.AHEAD_M, Chem.SIDE_M, 0.0)
	assert_true(b_up > 0.0, "bearing faces rise = positive", "got " + str(b_up))

	# Facing away from the rise: the SIDE antenna reads stronger -> delta < 0.
	var b_away: float = Chem.bearing(field, pos, Pre.Channel.FOOD, Chem.AHEAD_M, Chem.SIDE_M, PI)
	assert_true(b_away < 0.0, "bearing faces away = negative", "got " + str(b_away))

	# Saturation normalizes to exactly +/-1 (full cell vs empty cell). The
	# full cells are placed where each probe lands: yaw 0 probes (7,0,0) front
	# / (5.5,0,1) side; yaw PI probes (4,0,0) front / (5.5,0,-1) side.
	var sat = _new_field()
	sat.deposit(Vector3(7, 0, 0), Pre.Channel.FOOD, Pre.PHER_MAX)
	sat.deposit(Vector3(5, 0, -1), Pre.Channel.FOOD, Pre.PHER_MAX)
	var b_max: float = Chem.bearing(sat, Vector3(5.5, 0, 0), Pre.Channel.FOOD, Chem.AHEAD_M, Chem.SIDE_M, 0.0)
	assert_approx_equal(b_max, 1.0, 0.0001, "bearing saturates at +1")
	var b_min: float = Chem.bearing(sat, Vector3(5.5, 0, 0), Pre.Channel.FOOD, Chem.AHEAD_M, Chem.SIDE_M, PI)
	assert_approx_equal(b_min, -1.0, 0.0001, "bearing saturates at -1")

	# Always inside [-1, 1], whatever the yaw.
	var in_range := true
	var yaw: float = 0.0
	while yaw < TAU:
		var b: float = Chem.bearing(field, pos, Pre.Channel.FOOD, Chem.AHEAD_M, Chem.SIDE_M, yaw)
		if b < -1.0 or b > 1.0:
			in_range = false
		yaw += 0.3
	assert_true(in_range, "bearing always within [-1, 1]", "sweep left the range")

func test_bearing_steers_walker_from_any_yaw() -> void:
	# A fake walker integrates the documented steering law:
	#   yaw += -TURN_PER_TICK * bearing;  pos += forward(yaw) * BEARING_STEP_M
	# From any start yaw the walker must net-displace TOWARD the source. The
	# field is the point-source hill: real 2D structure, so the antenna pair
	# never reads a flat null at a bad heading.
	var field = _new_field()
	_lay_source_hill(field, Pre.Channel.FOOD)
	var start := Vector3(5, 0, 0)
	var start_yaws: Array[float] = [0.0, 0.9, 2.0, 3.5, 5.0]

	var all_climbed := true
	var detail := ""
	for yaw0 in start_yaws:
		var pos := start
		var yaw: float = yaw0
		for _tick in range(WALK_TICKS):
			var b: float = Chem.bearing(field, pos, Pre.Channel.FOOD, Chem.AHEAD_M, Chem.SIDE_M, yaw)
			yaw += -TURN_PER_TICK * b
			pos += Vector3(cos(yaw), 0.0, sin(yaw)) * BEARING_STEP_M
		var displacement: Vector3 = pos - start
		var toward: Vector3 = SOURCE_POINT - start
		var projection: float = displacement.dot(toward.normalized())
		if displacement.x <= 2.0 or projection <= 2.0:
			all_climbed = false
			detail += " yaw=%s -> pos=%s proj=%s;" % [str(yaw0), str(pos), str(projection)]
	assert_true(all_climbed, "bearing steers walker toward the rise from any start yaw", detail)

# --- the step (navigate) -----------------------------------------------

func test_navigate_climbs_and_reaches_source() -> void:
	var field = _new_field()
	_lay_source_hill(field, Pre.Channel.FOOD)
	var pos := Vector3(5, 0, 0)
	var min_dist := 1e12
	var moved := 0.0
	for _tick in range(WALK_TICKS):
		var climb: Vector3 = Chem.navigate(field, pos, Pre.Channel.FOOD, AntState.Species.FIRE)
		if climb == Vector3.ZERO:
			break  # parked on the plateau — the gradient is spent
		pos += climb.normalized() * WALK_STEP_M
		moved += WALK_STEP_M
		min_dist = minf(min_dist, pos.distance_to(SOURCE_POINT))
	var final_dist: float = pos.distance_to(SOURCE_POINT)
	assert_true(moved > 10.0, "navigate walk actually travels", "moved " + str(moved) + " m")
	assert_true(min_dist <= 3.0, "the walk reaches the source within tolerance (closest pass)", "closest " + str(min_dist))
	assert_true(final_dist <= 5.0, "the walk reaches the source within tolerance (parks)", "final " + str(final_dist) + " at " + str(pos))
	# The climb points straight up the rise on this band (no z cross-talk).
	var mid := Chem.navigate(field, Vector3(5, 0, 0), Pre.Channel.FOOD, AntState.Species.FIRE)
	assert_true(mid.x > 0.0 and abs(mid.z) < 0.0001, "climb direction follows the +X rise", str(mid))

func test_navigate_fallback_when_order_channel_dead() -> void:
	# Fresh map: no signal at all -> the fallback law keeps stock behavior.
	var empty = _new_field()
	assert_true(Chem.navigate(empty, Vector3(5, 0, 0), Pre.Channel.FOOD, AntState.Species.FIRE) == Vector3.ZERO, "navigate on fresh map returns ZERO")
	assert_true(Chem.senses_signal(empty, Vector3(5, 0, 0)) == false, "has_signal on fresh map is false")

	# Food underfoot but the ORDER points at HOME (dead channel) -> no climb:
	# the radar augments orders, it does not re-task the ant.
	var food_field = _new_field()
	_lay_rising_band(food_field, Pre.Channel.FOOD)
	var wrong_order: Vector3 = Chem.navigate(food_field, Vector3(5, 0, 0), Pre.Channel.HOME, AntState.Species.FIRE)
	assert_true(wrong_order == Vector3.ZERO, "navigate keeps stock when the ordered channel is dead", str(wrong_order))
	# ...while has_signal (any channel) still reports the world is loud.
	assert_true(Chem.senses_signal(food_field, Vector3(5, 0, 0)), "has_signal sees other channels underfoot")

# --- per-species dialects ----------------------------------------------

func test_species_weighting_dialects() -> void:
	# ARMY: steers hard on an ENEMY-only field, barely on a FOOD-only one.
	var enemy_field = _new_field()
	_lay_rising_band(enemy_field, Pre.Channel.ENEMY)
	var food_field = _new_field()
	_lay_rising_band(food_field, Pre.Channel.FOOD)
	var pos := Vector3(5, 0, 0)

	var army_enemy: Vector3 = Chem.navigate(enemy_field, pos, Pre.Channel.ENEMY, AntState.Species.ARMY)
	var army_food: Vector3 = Chem.navigate(food_field, pos, Pre.Channel.FOOD, AntState.Species.ARMY)
	assert_true(army_enemy.length() > 0.0 and army_enemy.x > 0.0, "ARMY steers on an ENEMY-only field", str(army_enemy))
	assert_true(army_food.length() > 0.0, "ARMY still leans toward FOOD, barely", str(army_food))
	assert_true(army_enemy.length() > army_food.length() * 2.5, "ARMY's dialect reads ENEMY ~3x stronger than FOOD",
		"enemy " + str(army_enemy.length()) + " vs food " + str(army_food.length()))

	# LEAF_CUTTER reads FOOD like ARMY reads ENEMY (both weight 1.0 vs 0.3).
	var leaf_food: Vector3 = Chem.navigate(food_field, pos, Pre.Channel.FOOD, AntState.Species.LEAF_CUTTER)
	assert_true(leaf_food.length() > army_food.length() * 2.5, "LEAF_CUTTER's dialect reads FOOD ~3x stronger than ARMY's",
		"leaf " + str(leaf_food.length()) + " vs army " + str(army_food.length()))

	# Cross-talk: on a mixed field (FOOD rising +X, ENEMY rising +Z) each
	# dialect bends the SAME dirt toward its own obsession.
	var mixed = _new_field()
	_lay_rising_band(mixed, Pre.Channel.FOOD)                    # FOOD rise along +X
	var ex: float = -BAND_HALF_Z
	while ex <= BAND_HALF_Z:                                     # ENEMY rise along +Z,
		var ez: float = -BAND_HALF_Z                             # banded in x around the walker
		while ez <= 30.0:
			var ve: float = minf(1.0 + (ez + BAND_HALF_Z) * RISE_PER_M, PEAK)
			mixed.deposit(Vector3(ex, 0.0, ez), Pre.Channel.ENEMY, ve)
			ez += Pre.PHER_CELL
		ex += Pre.PHER_CELL
	var army_bend: Vector3 = Chem.navigate(mixed, pos, Pre.Channel.FOOD, AntState.Species.ARMY)
	var leaf_bend: Vector3 = Chem.navigate(mixed, pos, Pre.Channel.FOOD, AntState.Species.LEAF_CUTTER)
	assert_true(army_bend.length() > 0.0 and army_bend.z > army_bend.x, "ARMY on FOOD orders bends toward the ENEMY rise", str(army_bend))
	assert_true(leaf_bend.length() > 0.0 and leaf_bend.x > leaf_bend.z, "LEAF_CUTTER on FOOD orders holds the FOOD rise", str(leaf_bend))

func test_scout_caste_species_agnostic_eye() -> void:
	# The scout caste (a caste, not a species) reads SCOUT 1.0 / rest 0.3.
	var scout_field = _new_field()
	_lay_rising_band(scout_field, Pre.Channel.SCOUT)
	var food_field = _new_field()
	_lay_rising_band(food_field, Pre.Channel.FOOD)
	var pos := Vector3(5, 0, 0)

	var eye_scout: Vector3 = Chem.navigate(scout_field, pos, Pre.Channel.SCOUT, Chem.SCOUT_READER)
	var eye_food: Vector3 = Chem.navigate(food_field, pos, Pre.Channel.FOOD, Chem.SCOUT_READER)
	assert_true(eye_scout.length() > 0.0 and eye_scout.x > 0.0, "scout eye follows SCOUT lines", str(eye_scout))
	assert_true(eye_scout.length() > eye_food.length() * 2.5, "scout eye reads SCOUT ~3x stronger than FOOD",
		"scout " + str(eye_scout.length()) + " vs food " + str(eye_food.length()))
	# An unknown reader key falls back to the species-agnostic row.
	var fallback_w: Dictionary = Chem.weights_for(999)
	assert_true(fallback_w == Chem.weights_for(Chem.SCOUT_READER), "unknown reader falls back to the scout row")

# --- the address (spec sec 11 preview) ---------------------------------

func test_decode_address_spec_numbers() -> void:
	# Spec table read: FOOD 0.5 / SCOUT 0.75 on a 100x100 world -> (50, 75).
	var read_vec := {
		Pre.Channel.FOOD: 0.5,
		Pre.Channel.SCOUT: 0.75,
	}
	var point: Vector2 = Chem.decode_address(read_vec, Rect2(0, 0, 100, 100))
	assert_approx_equal(point.x, 50.0, 0.0001, "FOOD fraction decodes longitude x")
	assert_approx_equal(point.y, 75.0, 0.0001, "SCOUT fraction decodes latitude y")

	# The world's own origin offsets the address (the sim's default rect).
	var shifted: Vector2 = Chem.decode_address(read_vec, Rect2(-50, -50, 100, 100))
	assert_approx_equal(shifted.x, 0.0, 0.0001, "decode respects the world origin x")
	assert_approx_equal(shifted.y, 25.0, 0.0001, "decode respects the world origin y")

	# Out-of-range fractions clamp to the map edges; missing channels read 0.
	var clamped: Vector2 = Chem.decode_address({Pre.Channel.FOOD: 1.5, Pre.Channel.SCOUT: -0.5}, Rect2(0, 0, 100, 100))
	assert_approx_equal(clamped.x, 100.0, 0.0001, "decode clamps above 1.0")
	assert_approx_equal(clamped.y, 0.0, 0.0001, "decode clamps below 0.0")
	var silent: Vector2 = Chem.decode_address({}, Rect2(0, 0, 100, 100))
	assert_approx_equal(silent.x, 0.0, 0.0001, "decode of an empty vector reads the origin x")
	assert_approx_equal(silent.y, 0.0, 0.0001, "decode of an empty vector reads the origin y")

	# Round trip: fractions built by read_fractions() decode where they were laid.
	var field = _new_field()
	var laid := Vector3(20, 0, 30)
	field.deposit(laid, Pre.Channel.FOOD, Pre.PHER_MAX * 0.7)
	field.deposit(laid, Pre.Channel.SCOUT, Pre.PHER_MAX * 0.4)
	var decoded: Vector2 = Chem.decode_address(Chem.read_fractions(field, laid), Rect2(0, 0, 100, 100))
	assert_approx_equal(decoded.x, 70.0, 0.0001, "read_fractions -> decode_address round trip x")
	assert_approx_equal(decoded.y, 40.0, 0.0001, "read_fractions -> decode_address round trip y")

func test_decode_label_foe_and_buckets() -> void:
	# ENEMY fraction > 0.5 is a foe (strictly above).
	assert_true(Chem.decode_label({Pre.Channel.ENEMY: 0.51})["foe"] == true, "ENEMY 0.51 = foe")
	assert_true(Chem.decode_label({Pre.Channel.ENEMY: 0.5})["foe"] == false, "ENEMY exactly 0.5 = not foe")
	assert_true(Chem.decode_label({Pre.Channel.ENEMY: 0.4})["foe"] == false, "ENEMY 0.4 = friend")
	assert_true(Chem.decode_label({})["foe"] == false, "silent address = friend")

	# HOME fraction buckets the description 0-3: food / dig / rally / danger.
	assert_true(Chem.decode_label({Pre.Channel.HOME: 0.0})["kind"] == Chem.AddressKind.FOOD_STORE, "HOME 0.0 = food bucket")
	assert_true(Chem.decode_label({Pre.Channel.HOME: 0.25})["kind"] == Chem.AddressKind.DIG_SITE, "HOME 0.25 = dig bucket")
	assert_true(Chem.decode_label({Pre.Channel.HOME: 0.5})["kind"] == Chem.AddressKind.RALLY_POINT, "HOME 0.5 = rally bucket")
	assert_true(Chem.decode_label({Pre.Channel.HOME: 0.9})["kind"] == Chem.AddressKind.DANGER, "HOME 0.9 = danger bucket")
	assert_true(Chem.decode_label({Pre.Channel.HOME: 1.0})["kind"] == Chem.AddressKind.DANGER, "HOME 1.0 clamps into the last bucket")
	assert_true(Chem.decode_label({})["kind"] == Chem.AddressKind.FOOD_STORE, "silent address = food bucket")

	# Both halves decode off one live field read (the wire format end to end).
	var field = _new_field()
	field.deposit(Vector3(0, 0, 0), Pre.Channel.ENEMY, Pre.PHER_MAX * 0.6)
	field.deposit(Vector3(0, 0, 0), Pre.Channel.HOME, Pre.PHER_MAX * 0.3)
	var label: Dictionary = Chem.decode_label(Chem.read_fractions(field, Vector3(0, 0, 0)))
	assert_true(label["foe"] == true, "field-decoded label flags the foe")
	assert_true(label["kind"] == Chem.AddressKind.DIG_SITE, "field-decoded label names the dig site (0.3 bucket 1)")

# --- the fallback law ---------------------------------------------------

func test_senses_signal_fallback() -> void:
	var field = _new_field()
	var pos := Vector3(5, 0, 0)
	assert_false(Chem.senses_signal(field, pos), "fresh map has no signal")
	field.deposit(pos, Pre.Channel.FOOD, 0.05)
	assert_false(Chem.senses_signal(field, pos), "scent under the floor is still silence")
	field.deposit(pos, Pre.Channel.FOOD, 0.25)  # cell now holds 0.30
	assert_true(Chem.senses_signal(field, pos), "scent at/above the floor is signal")
	assert_false(Chem.senses_signal(field, pos, 0.5), "a stricter floor silences faint scent")
	field.deposit(pos, Pre.Channel.ENEMY, 1.0)
	assert_true(Chem.senses_signal(field, pos, 0.5), "any channel above the floor counts (ENEMY)")

# --- determinism ---------------------------------------------------------

func test_determinism_bit_identical_walks() -> void:
	# Two identically-laid fields -> bit-identical walks. The law carries no
	# RNG and reads no clock: same deposits, identical decisions, tick for tick.
	var field_a = _new_field()
	_lay_source_hill(field_a, Pre.Channel.FOOD)
	var field_b = _new_field()
	_lay_source_hill(field_b, Pre.Channel.FOOD)

	var pos_a := Vector3(5, 0, 0)
	var pos_b := Vector3(5, 0, 0)
	var identical := true
	for _tick in range(WALK_TICKS):
		var climb_a: Vector3 = Chem.navigate(field_a, pos_a, Pre.Channel.FOOD, AntState.Species.FIRE)
		var climb_b: Vector3 = Chem.navigate(field_b, pos_b, Pre.Channel.FOOD, AntState.Species.FIRE)
		if climb_a != climb_b or pos_a != pos_b:
			identical = false
			break
		if climb_a == Vector3.ZERO:
			break
		pos_a += climb_a.normalized() * WALK_STEP_M
		pos_b += climb_b.normalized() * WALK_STEP_M
	assert_true(identical and pos_a == pos_b, "two identical fields walk bit-identically", str(pos_a) + " vs " + str(pos_b))

	# Repeated reads of the same state return identical values (no hidden state).
	var b1: float = Chem.bearing(field_a, Vector3(9, 0, 0), Pre.Channel.FOOD, Chem.AHEAD_M, Chem.SIDE_M, 0.7)
	var b2: float = Chem.bearing(field_a, Vector3(9, 0, 0), Pre.Channel.FOOD, Chem.AHEAD_M, Chem.SIDE_M, 0.7)
	assert_true(b1 == b2, "bearing is a pure function (repeated call identical)")
	var n1: Vector3 = Chem.navigate(field_a, Vector3(9, 0, 0), Pre.Channel.FOOD, AntState.Species.FIRE)
	var n2: Vector3 = Chem.navigate(field_a, Vector3(9, 0, 0), Pre.Channel.FOOD, AntState.Species.FIRE)
	assert_true(n1 == n2, "navigate is a pure function (repeated call identical)")
