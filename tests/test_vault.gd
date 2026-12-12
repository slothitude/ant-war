extends SceneTree

## Vault dressing tests — the CAVE-KIT VAULT (spec:
## docs/superpowers/specs/2026-12-12-soil-diorama-design.md §2, Fallout
## Shelter base-builder read). VaultDressing must classify carve geometry
## presentation-side (chamber floors, tunnel-mouth gates, shaft ladders,
## corner trims), stay deterministic, never place on solid cells, hold the
## piece budget, load the kit through the import pipeline (pck-safe law),
## strip colliders and warm-tint the stone to brown/amber. Headless-safe.
## Run with: godot --headless --path . --script res://tests/test_vault.gd
## Expected output: VAULT TESTS: PASS

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")
const SoilBuilderScript := preload(
	"res://scripts/presentation/soil_volume_builder.gd")
const NatureLoaderScript := preload("res://scripts/presentation/nature_loader.gd")
const VaultDressingScript := preload(
	"res://scripts/presentation/vault_dressing.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []


func _initialize() -> void:  # SceneTree entry
	run_tests()


func run_tests() -> void:
	print("=== ANT WAR VAULT DRESSING TESTS ===")

	test_standard_nest_plan_counts()
	test_floors_only_on_chamber_cells()
	test_gates_only_on_doorways()
	test_wide_halls_are_not_shafts()
	test_trims_at_chamber_corners()
	test_nothing_on_solid_cells()
	test_plan_determinism()
	test_budget_holds_on_stress_grids()
	test_dress_builds_pieces_headless()
	test_pieces_strip_colliders()
	test_warm_tint_law()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("VAULT TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("VAULT TESTS: FAIL")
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


# ------------------------------------------------------------- fixtures ---

## The STANDARD NEST — the exact carve plan world_controller._setup_cutaway
## lays down (player nest, col 20) plus the enemy hall (col 44).
func _standard_nest():
	var g = DigGridScript.new()
	g.dig_line(20, 0, 20, 4)
	g.chamber(15, 4, 8, 3)     # granary hall
	g.chamber(22, 6, 6, 3)     # brood chambers
	g.dig_line(25, 4, 32, 4)   # tunnel to the deep nursery
	g.chamber(32, 3, 5, 3)     # deep nursery
	g.dig_line(44, 0, 44, 4)
	g.chamber(40, 4, 8, 3)
	g.chamber(46, 6, 5, 3)
	return g


func _in_grid(x: int, y: int) -> bool:
	return x >= 0 and x < DigGridScript.WIDTH \
		and y >= 0 and y < DigGridScript.DEPTH


func _count_chambers(g) -> int:
	var n := 0
	for y in range(DigGridScript.DEPTH):
		for x in range(DigGridScript.WIDTH):
			if SoilBuilderScript.is_chamber(g, x, y):
				n += 1
	return n


# Test-side copies of the dressing classification rules (the law, mirrored).

func _rule_doorway(g, x: int, y: int) -> bool:
	if not _in_grid(x, y) or not g.is_open(x, y):
		return false
	var h := 0
	var v := 0
	if _in_grid(x + 1, y) and g.is_open(x + 1, y):
		h += 1
	if _in_grid(x - 1, y) and g.is_open(x - 1, y):
		h += 1
	if _in_grid(x, y + 1) and g.is_open(x, y + 1):
		v += 1
	if _in_grid(x, y - 1) and g.is_open(x, y - 1):
		v += 1
	return h == 1 and v == 0


func _rule_trim(g, x: int, y: int) -> bool:
	if not _in_grid(x, y) or not g.is_open(x, y):
		return false
	var r: bool = _in_grid(x + 1, y) and g.is_open(x + 1, y)
	var l: bool = _in_grid(x - 1, y) and g.is_open(x - 1, y)
	var d: bool = _in_grid(x, y + 1) and g.is_open(x, y + 1)
	var u: bool = _in_grid(x, y - 1) and g.is_open(x, y - 1)
	var n := 0
	for b in [r, l, d, u]:
		if b:
			n += 1
	if n != 2:
		return false
	return (r and d and not l and not u) or (l and d and not r and not u) \
		or (l and u and not r and not d) or (r and u and not l and not d)


# ---------------------------------------------------------------- tests ---

func test_standard_nest_plan_counts() -> void:
	var g = _standard_nest()
	var p = VaultDressingScript.plan(g)
	var chambers := _count_chambers(g)
	assert_true(chambers > 0, "test_nest_has_chambers", str(chambers))
	assert_equal(p["floors"].size(),
		mini(chambers, VaultDressingScript.MAX_FLOORS),
		"test_floors_match_chamber_count_capped")
	assert_true(p["gates"].size() > 0, "test_nest_has_gates",
		str(p["gates"].size()))
	assert_true(p["ladders"].is_empty(), "test_no_ladders_owner_law",
		"owner directive 12-12: shafts stay bare")
	assert_true(p["trims"].size() > 0, "test_nest_has_trims",
		str(p["trims"].size()))
	assert_equal(p["count"], p["floors"].size() + p["gates"].size()
		+ p["ladders"].size() + p["trims"].size(), "test_plan_count_is_sum")
	assert_true(p["count"] <= VaultDressingScript.DRESS_MAX_PIECES,
		"test_plan_within_budget", str(p["count"]))
	print("  standard nest: floors %d, gates %d, ladders %d, trims %d (total %d)"
		% [p["floors"].size(), p["gates"].size(), p["ladders"].size(),
		p["trims"].size(), p["count"]])


func test_floors_only_on_chamber_cells() -> void:
	for fixture in [_standard_nest(), _warren_grid()]:
		var p = VaultDressingScript.plan(fixture)
		var seen := {}
		for f in p["floors"]:
			var cell: Vector2i = f["cell"]
			assert_true(SoilBuilderScript.is_chamber(fixture, cell.x, cell.y),
				"test_floor_on_chamber_%s" % str(cell))
			assert_false(seen.has(cell), "test_floor_once_%s" % str(cell))
			seen[cell] = true
		assert_true(p["floors"].size() > 0, "test_floors_placed")


func test_gates_only_on_doorways() -> void:
	var g = _standard_nest()
	var p = VaultDressingScript.plan(g)
	var shaft_cells := {}
	for shaft in VaultDressingScript.shafts(g):
		for y in range(shaft["y0"], shaft["y1"] + 1):
			shaft_cells[Vector2i(shaft["x"], y)] = true
	for gate in p["gates"]:
		var cell: Vector2i = gate["cell"]
		assert_true(_rule_doorway(g, cell.x, cell.y),
			"test_gate_on_doorway_%s" % str(cell))
		assert_false(shaft_cells.has(cell),
			"test_gate_not_in_shaft_%s" % str(cell))
	assert_true(p["gates"].size() <= VaultDressingScript.MAX_GATES,
		"test_gates_capped", str(p["gates"].size()))
	# A horizontal 2-cell tunnel gates BOTH its mouths; a lone surface
	# mouth (row 0, no in-grid neighbours) is never a doorway.
	var t = DigGridScript.new()
	t.dig_line(30, 5, 33, 5)
	var tp = VaultDressingScript.plan(t)
	assert_equal(tp["gates"].size(), 2, "test_two_cell_tunnel_two_gates")
	var cells := []
	for gate in tp["gates"]:
		cells.append(gate["cell"])
	assert_true(cells.has(Vector2i(30, 5)) and cells.has(Vector2i(33, 5)),
		"test_gates_at_both_mouths", str(cells))
	var m = DigGridScript.new()
	m.carve(10, 0)
	assert_false(VaultDressingScript.is_doorway(m, 10, 0),
		"test_surface_mouth_not_a_doorway")
	# a mid-tunnel cell (two horizontal neighbours) is not a doorway
	assert_false(VaultDressingScript.is_doorway(t, 31, 5),
		"test_mid_tunnel_not_a_doorway")


func test_wide_halls_are_not_shafts() -> void:
	# a 3-row chamber hall makes vertical runs of 3, but they are WIDE —
	# side neighbours open — so no ladders may appear
	var g = DigGridScript.new()
	g.chamber(20, 10, 6, 3)
	assert_true(VaultDressingScript.shafts(g).is_empty(),
		"test_wide_hall_columns_not_shafts")
	assert_true(VaultDressingScript.plan(g)["ladders"].is_empty(),
		"test_no_ladders_in_wide_hall")


func test_trims_at_chamber_corners() -> void:
	var g = _standard_nest()
	var p = VaultDressingScript.plan(g)
	var seen := {}
	for trim in p["trims"]:
		var cell: Vector2i = trim["cell"]
		assert_true(_rule_trim(g, cell.x, cell.y),
			"test_trim_at_corner_%s" % str(cell))
		assert_false(seen.has(cell), "test_trim_once_%s" % str(cell))
		seen[cell] = true
	assert_true(p["trims"].size() <= VaultDressingScript.MAX_TRIMS,
		"test_trims_capped", str(p["trims"].size()))
	# the granary hall's clean convex corners must dress — its bottom-right
	# corner is absorbed where the brood chamber joins at (22, 6), so the
	# brood hall's own top-right dresses instead. (The nest reaches the trim
	# cap before its deepest corners — the capped law is asserted below.)
	var want := [Vector2i(15, 4), Vector2i(22, 4), Vector2i(15, 6),
		Vector2i(27, 6)]
	for w in want:
		var hit := false
		for trim in p["trims"]:
			if trim["cell"] == w:
				hit = true
		assert_true(hit, "test_hall_corner_trimmed_%s" % str(w))
	assert_equal(p["trims"].size(), VaultDressingScript.MAX_TRIMS,
		"test_nest_reaches_trim_cap")
	# a 4x2 chamber trims all four corners too
	var q = DigGridScript.new()
	q.chamber(10, 10, 4, 2)
	var qp = VaultDressingScript.plan(q)
	var corner_count := 0
	for trim in qp["trims"]:
		if _rule_trim(q, trim["cell"].x, trim["cell"].y):
			corner_count += 1
	assert_equal(corner_count, 4, "test_4x2_chamber_four_trims")


func test_nothing_on_solid_cells() -> void:
	var g = _standard_nest()
	var p = VaultDressingScript.plan(g)
	for family in ["floors", "gates", "ladders", "trims"]:
		for piece in p[family]:
			var cell: Vector2i = piece["cell"]
			assert_true(g.is_open(cell.x, cell.y),
				"test_placement_on_open_cell_%s_%s" % [family, str(cell)])


func test_plan_determinism() -> void:
	var g = _standard_nest()
	var p1 = VaultDressingScript.plan(g)
	var p2 = VaultDressingScript.plan(g)
	assert_true(str(p1) == str(p2), "test_plan_deterministic")


func test_budget_holds_on_stress_grids() -> void:
	assert_true(VaultDressingScript.MAX_FLOORS + VaultDressingScript.MAX_GATES
		+ VaultDressingScript.MAX_TRIMS
		<= VaultDressingScript.DRESS_MAX_PIECES, "test_type_caps_sum_to_budget")
	# warren: every row a full tunnel -> floors capped, nothing else
	var warren = _warren_grid()
	var wp = VaultDressingScript.plan(warren)
	assert_equal(wp["floors"].size(), VaultDressingScript.MAX_FLOORS,
		"test_warren_floors_capped")
	assert_true(wp["count"] <= VaultDressingScript.DRESS_MAX_PIECES,
		"test_warren_within_budget", str(wp["count"]))
	# gate-heavy: twenty 2-cell tunnels -> gates capped at MAX_GATES
	var gg = DigGridScript.new()
	for k in range(20):
		gg.dig_line(2 * k, 4 + (k % 26), 2 * k + 1, 4 + (k % 26))
	var gp = VaultDressingScript.plan(gg)
	assert_equal(gp["gates"].size(), VaultDressingScript.MAX_GATES,
		"test_gates_capped_on_stress")
	assert_true(gp["count"] <= VaultDressingScript.DRESS_MAX_PIECES,
		"test_stress_within_budget", str(gp["count"]))


func _warren_grid() -> Object:
	var g = DigGridScript.new()
	for y in range(4, 30):
		g.dig_line(0, y, DigGridScript.WIDTH - 1, y)
	return g


func test_dress_builds_pieces_headless() -> void:
	var g = _standard_nest()
	var holder := Node3D.new()
	root.add_child(holder)
	var p = VaultDressingScript.plan(g)
	var vault = VaultDressingScript.dress(g, holder)
	assert_true(vault != null, "test_dress_returns_root")
	if vault == null:
		holder.free()
		return
	assert_equal(vault.name, "VaultDressing", "test_dressing_node_named")
	assert_true(vault.get_parent() == holder, "test_dressing_parented")
	assert_equal(vault.get_child_count(), p["count"],
		"test_pieces_match_plan")
	holder.free()


func test_pieces_strip_colliders() -> void:
	var g = _standard_nest()
	var holder := Node3D.new()
	root.add_child(holder)
	var vault = VaultDressingScript.dress(g, holder)
	var pieces := 0
	for child in vault.get_children():
		pieces += 1
		assert_true(child.get_node_or_null("EnvBody") == null,
			"test_piece_has_no_collider_%s" % child.name)
	assert_true(pieces > 0, "test_pieces_actually_checked")
	holder.free()


func test_warm_tint_law() -> void:
	# dress once so the warm pass runs, then inspect the cached template
	var g = _standard_nest()
	var holder := Node3D.new()
	root.add_child(holder)
	VaultDressingScript.dress(g, holder)
	var tmpl: Node3D = NatureLoaderScript.template(
		VaultDressingScript.PIECE_FLOOR)
	assert_true(tmpl != null, "test_kit_loads_import_pipeline")
	if tmpl == null:
		holder.free()
		return
	var tinted := false
	for node in tmpl.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node
		if mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var sm := mi.get_active_material(s) as StandardMaterial3D
			if sm == null:
				continue
			assert_true(
				absf(sm.albedo_color.r - VaultDressingScript.WARM_TINT.r) < 1e-6 \
					and absf(sm.albedo_color.g - VaultDressingScript.WARM_TINT.g) < 1e-6 \
					and absf(sm.albedo_color.b - VaultDressingScript.WARM_TINT.b) < 1e-6,
				"test_piece_tinted_warm", str(sm.albedo_color))
			tinted = true
	assert_true(tinted, "test_tint_actually_checked")
	holder.free()
