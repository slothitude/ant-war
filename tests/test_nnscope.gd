extends SceneTree

## NN SCOPE tests (run headless):
##   godot --headless --path . --script res://tests/test_nnscope.gd
## Expected output: NNSCOPE TESTS: PASS
##
## Pins the NN Simulator lane (spec 2026-12-12 §5, jam theme IT GROWS):
##   - brain_v0.gd loads the valid fixture; rejects malformed brains (structure)
##   - NNScope state machine: open_for_brain / open_for_ant / close / is_open
##   - the GROW law: growth crossing each GROW_THRESHOLDS entry adds exactly
##     one hidden node (capped at GROW_MAX_EXTRA); growth 0 = base count;
##     set_growth clamps to 0..1
##   - the toggle law: TAB opens over the provider's selection ONLY; TAB/ESC
##     close; an empty selection never opens
##   - representational mode: deterministic per ant id (same id = same net,
##     different ids differ), real Task enum outputs
##   - headless-safe: opens with no camera/world; pure layout math runs

const ScopeScript := preload("res://scripts/presentation/nn_scope.gd")
const BrainScript := preload("res://scripts/presentation/brain_v0.gd")
const FIXTURE_PATH := "res://tests/fixtures/brain_v0_view.json"

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []


func _initialize() -> void:
	print("=== ANT WAR NN SCOPE TESTS ===")
	test_brain_loads_fixture()
	test_brain_rejects_malformed()
	test_brain_round_trips()
	test_scope_open_for_brain()
	test_scope_refuses_malformed_brain()
	test_grow_law()
	test_representational_net()
	test_toggle_law()
	test_on_selection_follows()
	test_headless_no_world()
	test_chem_mode_cycle()
	test_chem_refresh_cache()
	test_chem_empty_field_grace()
	test_chem_four_channels()
	print("\n=== RESULTS ===")
	print("passed %d/%d" % [passed_count, test_count])
	if passed_count == test_count:
		print("NNSCOPE TESTS: PASS")
	else:
		for f in failed_tests:
			print("[FAIL] " + f)
		print("NNSCOPE TESTS: FAIL")
	quit(1 if passed_count != test_count else 0)


func _mk():  # untyped return: global class cache predates nn_scope.gd (DigGrid law)
	var scope = ScopeScript.new()
	root.add_child(scope)
	return scope


func _check(cond: bool, name: String) -> void:
	test_count += 1
	if cond:
		passed_count += 1
	else:
		failed_tests.append(name)


func _press(scope, keycode: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = true
	scope._unhandled_input(ev)


func _load_fixture():
	return BrainScript.new().load_from_file(FIXTURE_PATH)


func _raw_fixture() -> Dictionary:
	var f := FileAccess.open(FIXTURE_PATH, FileAccess.READ)
	return JSON.parse_string(f.get_as_text())


func _bad(mutator: Callable, label: String) -> void:
	var d: Dictionary = _raw_fixture()
	mutator.call(d)
	var out = BrainScript.new().parse(d)
	_check(out == null, "rejects: " + label)


# ------------------------------------------------------------ brain_v0 ----

func test_brain_loads_fixture() -> void:
	var brain = _load_fixture()
	_check(brain != null, "fixture loads (valid brain_v0)")
	if brain == null:
		return
	_check(brain["format"] == "brain_v0", "fixture format kept")
	_check(brain["name"] == "scope-fixture-forager", "fixture name kept")
	_check(brain["role"] == "worker", "fixture role kept")
	_check(brain["layers"] == [8, 6, 4], "fixture layers [8, 6, 4]")
	_check(brain["inputs"].size() == 8, "fixture 8 perception inputs")
	_check(brain["outputs"] == ["FORAGE", "DIG", "FOLLOW", "IDLE"],
		"fixture outputs kept")
	_check(brain["hidden_activation"] == "relu", "fixture relu hidden")
	_check(brain["output_activation"] == "softmax", "fixture softmax output")
	var weights: Array = brain["weights"]
	_check(weights.size() == 2, "fixture 2 weight matrices (layer gaps)")
	_check(weights[0].size() == 8, "l0 is 8 rows")
	_check(weights[0][0].size() == 6, "l0 is 6 cols")
	_check(weights[1].size() == 6, "l1 is 6 rows")
	_check(weights[1][0].size() == 4, "l1 is 4 cols")
	_check(brain["biases"][0].size() == 6, "l0 bias vector of 6")
	_check(brain["biases"][1].size() == 4, "l1 bias vector of 4")


func test_brain_rejects_malformed() -> void:
	var out = BrainScript.new().parse("not a brain")
	_check(out == null, "rejects: non-Dictionary brain")
	_bad(func(d): d.erase("format"), "missing format")
	_bad(func(d): d["format"] = "brain_v9", "wrong format id")
	_bad(func(d): d["name"] = "", "empty name")
	_bad(func(d): d["role"] = "drone", "role outside the closed set")
	_bad(func(d): d["inputs"] = [], "empty inputs")
	_bad(func(d): d["inputs"] = ["a", "a", "a", "a", "a", "a", "a", "a"],
		"duplicate input names")
	_bad(func(d): d["layers"] = [7, 6, 4], "layers[0] != inputs count")
	_bad(func(d): d["outputs"] = ["A", "B"], "last layer != outputs count")
	_bad(func(d): d["layers"] = [8], "single-layer net (needs in + out)")
	_bad(func(d): d["hidden_activation"] = "step", "hidden activation outside the set")
	_bad(func(d): d["output_activation"] = "relu",
		"output activation must be softmax")
	_bad(func(d): d["weights"].erase("l1"), "missing weight matrix")
	_bad(func(d): d["weights"]["l0"] = d["weights"]["l0"].slice(0, 7),
		"weight matrix wrong row count")
	_bad(func(d): d["weights"]["l0"][0].pop_back(),
		"weight matrix wrong col count")
	_bad(func(d): d["weights"]["l1"][0][0] = "heavy", "non-numeric weight")
	_bad(func(d): d["biases"].erase("l0"), "missing bias vector")
	_bad(func(d): d["biases"]["l1"].pop_back(), "bias vector wrong size")


func test_brain_round_trips() -> void:
	var norm = _load_fixture()
	_check(norm != null and BrainScript.new().parse(norm) != null,
		"normalized brain re-parses (raw JSON dict and parse product share a shape)")


# --------------------------------------------------------------- NNScope ----

func test_scope_open_for_brain() -> void:
	var scope = _mk()
	_check(scope.layer == scope.SCOPE_LAYER, "scope rides layer 22")
	_check(not scope.is_open(), "a fresh scope is closed")
	scope.open_for_brain(_load_fixture(), true)
	_check(scope.is_open(), "open_for_brain opens the view")
	_check(scope.visible, "open_for_brain sets visible")
	_check(scope.mode == scope.MODE_BRAIN, "brain mode")
	_check(scope._net["layers"] == [8, 6, 4], "brain layers rendered")
	_check(scope.live, "live flag kept")
	var fills := scope.output_fills()
	_check(fills.size() == 4, "one softmax fill per output")
	var total := 0.0
	for v in fills:
		total += v
	_check(absf(total - 1.0) < 1e-3, "softmax fills sum to 1")
	_check(fills[1] > fills[0] or fills[0] > fills[1],
		"fills differentiate outputs")
	# raw JSON dict path (caller skipped the loader)
	var raw_scope = _mk()
	raw_scope.open_for_brain(_raw_fixture(), false)
	_check(raw_scope.is_open() and not raw_scope.live,
		"open_for_brain accepts a raw JSON dict shape")
	raw_scope.free()
	scope.free()


func test_scope_refuses_malformed_brain() -> void:
	var scope = _mk()
	scope.open_for_brain({}, true)
	_check(not scope.is_open(), "empty brain refused (never draw garbage)")
	scope.open_for_brain({"format": "brain_v9", "name": "x"}, true)
	_check(not scope.is_open(), "wrong-format brain refused")
	scope.free()


func test_grow_law() -> void:
	# representational mode: base hidden width = BASE_HIDDEN_NODES
	var scope = _mk()
	scope.open_for_ant(7)
	var base: int = int(scope.BASE_HIDDEN_NODES)
	scope.set_growth(0.0)
	_check(scope.hidden_node_count() == base, "growth 0 renders the base net")
	_check(scope.extra_hidden_nodes() == 0, "growth 0 adds no nodes")
	scope.set_growth(0.6)   # crosses GROW_NODE_AT only
	_check(scope.extra_hidden_nodes() == 1, "growth 0.6 crosses GROW_NODE_AT -> +1")
	_check(scope.hidden_node_count() == base + 1,
		"hidden node count grows by 1 past the first threshold")
	scope.set_growth(0.8)   # crosses GROW_NODE_AT_2 too
	_check(scope.extra_hidden_nodes() == 2, "growth 0.8 crosses the second threshold")
	_check(scope.hidden_node_count() == base + 2,
		"hidden node count grows by 1 again at the second threshold")
	scope.set_growth(1.0)
	_check(scope.hidden_node_count() == base + scope.GROW_MAX_EXTRA,
		"the hidden layer never grows past GROW_MAX_EXTRA")
	scope.set_growth(5.0)
	_check(scope.growth == 1.0, "set_growth clamps to 1")
	scope.set_growth(-2.0)
	_check(scope.growth == 0.0, "set_growth clamps to 0")
	_check(scope.GROW_THRESHOLDS.size() == scope.GROW_MAX_EXTRA,
		"as many thresholds as the grow law defines")
	# brain mode grows too: the fixture's first hidden layer is 6 wide
	var brain_scope = _mk()
	brain_scope.open_for_brain(_load_fixture(), false)
	_check(brain_scope.hidden_node_count() == 6, "brain base hidden count")
	brain_scope.set_growth(0.6)
	_check(brain_scope.hidden_node_count() == 7, "brain net grows past the threshold")
	scope.free()
	brain_scope.free()


func test_representational_net() -> void:
	var scope = _mk()
	scope.open_for_ant(42)
	_check(scope.is_open(), "open_for_ant opens the view")
	_check(scope.mode == scope.MODE_ANT, "ant mode")
	_check(scope._net["layers"] == [8, scope.BASE_HIDDEN_NODES, 8],
		"representation: 8 features -> %d hidden -> 8 tasks"
		% int(scope.BASE_HIDDEN_NODES))
	_check(scope._net["inputs"] == scope.PERCEPTION_FEATURES,
		"inputs are the spec §1 perception features, verbatim")
	# outputs = the REAL task enum names from ant_state.gd, in enum order
	var as_script = load("res://scripts/simulation/ant_state.gd")
	var t: Dictionary = as_script.Task
	var expected := []
	for k in t.keys():
		expected.append([int(t[k]), String(k)])
	expected.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
	var names := []
	for e in expected:
		names.append(String(e[1]))
	_check(scope._net["outputs"] == names,
		"outputs are the real Task enum names (read from ant_state.gd)")
	# determinism: same ant id = same net; different id = different net
	var w42 = scope._net["weights"].duplicate(true)
	scope.open_for_ant(42)
	_check(scope._net["weights"] == w42, "same ant id redraws the same net")
	scope.open_for_ant(43)
	_check(scope._net["weights"] != w42, "different ant id -> different net")
	_check(scope.title == "ANT #43", "the view names the viewed ant")
	scope.free()


func test_toggle_law() -> void:
	var scope = _mk()
	_press(scope, KEY_TAB)
	_check(not scope.is_open(), "TAB with no selection provider never opens")
	_press(scope, KEY_ESCAPE)
	_check(not scope.is_open(), "ESC on a closed scope stays closed")
	scope.selection_provider = func(): return [7]
	_press(scope, KEY_TAB)
	_check(scope.is_open(), "TAB opens over the selected ant")
	_check(scope.title == "ANT #7", "the view follows the provider's selection")
	_press(scope, KEY_TAB)
	_check(not scope.is_open() and not scope.visible,
		"TAB again closes (the toggle law flips visible)")
	scope.selection_provider = func(): return []
	_press(scope, KEY_TAB)
	_check(not scope.is_open(), "TAB over an empty selection never opens")
	scope.selection_provider = func(): return [12]
	_press(scope, KEY_TAB)
	_check(scope.is_open(), "reopen after close")
	_press(scope, KEY_ESCAPE)
	_check(not scope.is_open(), "ESC closes the open view")
	scope.free()


func test_on_selection_follows() -> void:
	var scope = _mk()
	scope.on_selection([3])
	_check(not scope.is_open(), "on_selection never opens the view (TAB owns opening)")
	scope.open_for_ant(5)
	scope.on_selection([9])
	_check(scope.title == "ANT #9", "an open view follows the selection")
	scope.on_selection([])
	_check(not scope.is_open(), "emptying the selection closes an open view")
	scope.on_selection([3])
	_check(not scope.is_open(), "a closed view stays closed on selection")
	scope.free()


func test_headless_no_world() -> void:
	# no camera, no simulation, no world — the scope must open and compute
	# its layout math without a single crash (headless _draw is fine unrendered)
	var scope = _mk()
	scope.open_for_ant(1)
	_check(scope.is_open(), "opens with no camera/world")
	var g: Dictionary = scope._geometry(Vector2(800, 600))
	_check(not g.is_empty(), "pure layout math runs headless")
	var card: Rect2 = g["card"]
	_check(card.position.x >= 0.0 and card.position.y >= 0.0
		and card.end.x <= 800.0 and card.end.y <= 600.0,
		"the paper card stays inside the viewport")
	_check(int(g["col_counts"][1]) == int(scope.BASE_HIDDEN_NODES),
		"geometry counts the base hidden layer")
	scope.set_growth(0.9)
	g = scope._geometry(Vector2(800, 600))
	_check(int(g["col_counts"][1]) == int(scope.BASE_HIDDEN_NODES) + 2,
		"geometry counts grown nodes")
	scope.close()
	_check(not scope.is_open() and scope._net.is_empty(), "close clears the view")
	var brain_scope = _mk()
	brain_scope.open_for_brain(_load_fixture(), true)
	_check(brain_scope._geometry(Vector2(640, 400)).size() > 0,
		"brain mode layout math runs headless too")
	scope.free()
	brain_scope.free()


# ---------------------------------------------------- chem field layer ----
# Pins the CHEM RADAR (spec 2026-12-12 §9, lane SCOPE-CHEM):
#   - mode cycle law: while open TAB cycles brain -> chem -> brain (ESC still
#     closes; selection-follow unchanged); with NO sim context TAB keeps the
#     legacy close law (the field seam is another lane's landing)
#   - the cache law: one read() per tile ONCE per CHEM_REFRESH_SEC; redraws
#     and in-window ticks never re-sample
#   - empty-field grace: no field / a field-less sim -> paper tiles at zero,
#     layout math + footer note, never a crash
#   - four channels: the cache holds 4 channel grids with distinct values,
#     read defensively through BOTH key styles (Channel ints and names)

class ChemField extends RefCounted:
	var calls: int = 0
	var samples: Dictionary = {}   # channel key -> strength (mixed key styles)
	var first_pos := Vector3.ZERO

	func read(pos: Vector3) -> Dictionary:
		if calls == 0:
			first_pos = pos
		calls += 1
		return samples.duplicate()


class ChemSim extends RefCounted:
	var world_bounds := Rect2(-50, -50, 100, 100)
	var field = null
	var field_override = null      # returned instead of field when set

	func get_pheromone_field():
		return field_override if field_override != null else field


class ChemSimVar extends RefCounted:
	# the LANDED seam shape: the sim carries the field as a plain `pheromones`
	# var (no getter method) — the scope's resolver must accept both shapes
	var world_bounds := Rect2(-50, -50, 100, 100)
	var pheromones = null


func test_chem_mode_cycle() -> void:
	var scope = _mk()
	# no sim context (pure headless): TAB keeps the legacy close law
	scope.selection_provider = func(): return [7]
	_press(scope, KEY_TAB)
	_check(scope.is_open(), "chem cycle: opens over the selection")
	_check(scope.view_mode == "brain", "a fresh open starts on the brain view")
	_press(scope, KEY_TAB)
	_check(not scope.is_open(),
		"no sim context: TAB still closes (the legacy toggle law)")
	scope.free()
	# with a sim context (even a field-less one): TAB cycles, ESC closes
	var scope2 = _mk()
	var sim = ChemSim.new()        # field stays null -> chem renders offline
	scope2.sim_provider = func(): return sim
	scope2.selection_provider = func(): return [7]
	_press(scope2, KEY_TAB)
	_check(scope2.is_open() and scope2.view_mode == "brain",
		"opens on the brain view even with a sim context")
	_press(scope2, KEY_TAB)
	_check(scope2.is_open() and scope2.view_mode == "chem",
		"TAB cycles brain -> chem while open")
	_check(scope2.title == "ANT #7", "chem mode keeps the selection's title")
	_check("chem" in scope2._footer_hint(), "the footer names the chem mode")
	_press(scope2, KEY_TAB)
	_check(scope2.is_open() and scope2.view_mode == "brain",
		"TAB cycles chem -> brain")
	_press(scope2, KEY_TAB)
	_check(scope2.is_open() and scope2.view_mode == "chem", "the cycle loops")
	_press(scope2, KEY_ESCAPE)
	_check(not scope2.is_open() and scope2.view_mode == "brain",
		"ESC closes and the next open starts on brain again")
	_press(scope2, KEY_TAB)
	scope2.on_selection([9])
	_check(scope2.is_open() and scope2.title == "ANT #9",
		"selection-follow is unchanged across the cycle")
	_check(scope2.MODES == ["brain", "chem"], "the cycle is exactly brain -> chem")
	scope2.free()


func test_chem_refresh_cache() -> void:
	var scope = _mk()
	var field = ChemField.new()
	field.samples = {0: 0.5}       # channel key style: the Channel int
	var sim = ChemSim.new()
	sim.field = field
	scope.sim_provider = func(): return sim
	scope.open_for_ant(3)
	_check(field.calls == 0, "the brain view never samples the field")
	scope.selection_provider = func(): return [3]
	_press(scope, KEY_TAB)         # the cycle INTO chem refreshes immediately
	_check(scope.view_mode == "chem", "refresh law: the cycle enters chem")
	var per_refresh: int = scope.CHEM_GRID * scope.CHEM_GRID
	var after_entry: int = field.calls
	_check(after_entry == per_refresh,
		"entering chem samples one read per tile (%d calls)" % after_entry)
	_check(scope._chem_ready and scope._chem_cache.size() == scope.CHEM_CHANNELS.size(),
		"after refresh the cache is populated")
	_check(absf(scope.chem_tile_strength(0, 0, 0) - 0.5) < 1e-6,
		"the cache carries the sampled strengths")
	var bounds: Rect2 = scope._chem_bounds()
	_check(bounds.has_point(Vector2(field.first_pos.x, field.first_pos.z)),
		"tile centers are sampled inside the sim world bounds")
	# redraws never re-sample (the cache law) — _redraw drives the draw child
	scope._redraw()
	_check(field.calls == after_entry, "redraws do not re-sample")
	# ticks within CHEM_REFRESH_SEC do not re-sample either
	scope.tick(scope.CHEM_REFRESH_SEC * 0.5)
	scope.tick(scope.CHEM_REFRESH_SEC * 0.4)
	_check(field.calls == after_entry,
		"ticks within CHEM_REFRESH_SEC do not re-sample")
	# crossing the window re-samples exactly once per window
	scope.tick(scope.CHEM_REFRESH_SEC)   # 0.9 + 1.0 >= 1.0
	_check(field.calls == after_entry + per_refresh,
		"crossing CHEM_REFRESH_SEC re-samples the grid once")
	scope.free()


func test_chem_empty_field_grace() -> void:
	var scope = _mk()
	var sim = ChemSim.new()        # get_pheromone_field() -> null
	scope.sim_provider = func(): return sim
	scope.open_for_ant(11)
	scope.cycle_view_mode()
	_check(scope.view_mode == "chem", "empty field: the chem view still opens")
	_check(not scope._chem_ready and scope._chem_cache.is_empty(),
		"empty field: no cache is built")
	_check(scope.chem_tile_strength(0, 0, 0) == 0.0, "empty field: tiles read zero")
	_check(scope.chem_channel_max(0) == 0.0, "empty field: the channel max is zero")
	_check("field offline" in scope._footer_hint(), "the footer says field offline")
	_check("OFFLINE" in scope._mode_tag(), "the header tag says offline")
	# layout math must run headless without a field and stay on the card
	var g: Dictionary = scope._chem_geometry(Vector2(800, 600))
	_check(g["tiles"].size() == scope.CHEM_CHANNELS.size(),
		"empty field: four mini heat-grids are laid out")
	var inside := true
	var square := true
	var area: Rect2 = g["area"]
	for t_v in g["tiles"]:
		var t: Rect2 = t_v
		inside = inside and area.encloses(t)
		square = square and absf(t.size.x - t.size.y) < 0.01
	_check(inside, "the four mini grids stay inside the card area")
	_check(square, "the four mini grids are square")
	# defensive seam law: a sim WITHOUT get_pheromone_field is offline too
	scope.sim_provider = func(): return RefCounted.new()
	scope.refresh_chem()
	_check(not scope._chem_ready, "a sim without get_pheromone_field is offline")
	# and so is a field WITHOUT read()
	var sim2 = ChemSim.new()
	sim2.field_override = RefCounted.new()
	scope.sim_provider = func(): return sim2
	scope.refresh_chem()
	_check(not scope._chem_ready, "a field without read() is offline")
	# an offline chem view still ticks and cycles without a crash
	scope.tick(0.5)
	scope.cycle_view_mode()
	_check(scope.is_open() and scope.view_mode == "brain",
		"offline chem ticks and cycles back without a crash")
	scope.free()


func test_chem_four_channels() -> void:
	var scope = _mk()
	var field = ChemField.new()
	# deliberately MIXED key styles: Channel ints AND channel names
	field.samples = {0: 0.9, "ENEMY": 0.2, 2: 0.7, "SCOUT": 0.1}
	var sim = ChemSim.new()
	sim.field = field
	scope.sim_provider = func(): return sim
	scope.open_for_ant(5)
	scope.cycle_view_mode()
	_check(scope._chem_cache.size() == 4, "the cache holds 4 channel grids")
	var expected := [0.9, 0.2, 0.7, 0.1]
	for ci in range(4):
		var v0: float = scope.chem_tile_strength(ci, 0, 0)
		_check(absf(v0 - float(expected[ci])) < 1e-6,
			"channel %d sampled its own strength (defensive key law)" % ci)
		_check(scope.chem_channel_max(ci) > 0.0, "channel %d carries a max" % ci)
		var distinct := true
		for cj in range(4):
			if cj != ci and absf(scope.chem_tile_strength(cj, 0, 0) - v0) < 1e-6:
				distinct = false
		_check(distinct, "channel %d differs from the others" % ci)
	_check(scope.CHEM_CHANNELS == ["FOOD", "ENEMY", "HOME", "SCOUT"],
		"the channels are in spec §9 order")
	var hues: Array = scope.CHEM_HUES
	_check(hues.size() == 4, "four channel hues")
	var uniq := true
	for i in range(hues.size()):
		for j in range(i + 1, hues.size()):
			if hues[i] == hues[j]:
				uniq = false
	_check(uniq, "the four channel hues differ")
	# the LANDED seam shape: a sim carrying the field as the `pheromones` var
	# (no getter) resolves too, and samples the same strengths
	var sim_var = ChemSimVar.new()
	sim_var.pheromones = field
	scope.sim_provider = func(): return sim_var
	scope.refresh_chem()
	_check(scope._chem_ready, "the landed `pheromones`-var seam resolves too")
	_check(absf(scope.chem_tile_strength(0, 0, 0) - 0.9) < 1e-6,
		"the var-shaped field samples the same strengths")
	scope.free()
