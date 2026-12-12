extends SceneTree
class_name TestDiorama

## Diorama tests — the carve-driven soil volume (spec:
## docs/superpowers/specs/2026-12-12-soil-diorama-design.md). The builder
## must emit a two-surface ArrayMesh whose quad families, world-space UVs,
## vertex-color laws (depth darken / bedrock tint / topsoil caps / bright
## chambers vs dim tunnels), cap-mouth law, boundary dedup, Godot-CW winding
## and rebuild determinism all hold — plus the UndergroundView integration
## (SoilVolume node, override materials, full mesh swap per dirty tick).
## Run with: godot --headless --path . --script res://tests/test_diorama.gd
## Expected output: DIORAMA TESTS: PASS

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")
const SoilBuilderScript := preload(
	"res://scripts/presentation/soil_volume_builder.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

const EPS := 1e-4
# Mesh-committed vertex colors are quantized to 8 bits (1/255 ≈ 0.0039), so
# color laws compare with a half-tolerant quantization margin, not 1e-6.
const COLOR_QUANT := 0.005


func _init() -> void:
	pass


func _initialize() -> void:  # SceneTree entry
	run_tests()


func run_tests() -> void:
	print("=== ANT WAR DIORAMA TESTS ===")

	test_mesh_two_surfaces()
	test_winding_matches_quadmesh_oracle()
	test_front_quads_match_solid_cells()
	test_frame_quads()
	test_cap_strips_follow_cap_height()
	test_mouth_law()
	test_bedrock_tint()
	test_uv_continuity_and_float_law()
	test_interior_quad_counts()
	test_no_boundary_double_emit()
	test_chamber_tunnel_colors()
	test_is_chamber_hand_cases()
	test_determinism()
	test_material_recipe()
	test_view_integration()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("DIORAMA TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("DIORAMA TESTS: FAIL")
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


func assert_near(actual: float, expected: float, tolerance: float,
		test_name: String) -> void:
	assert_true(abs(actual - expected) <= tolerance, test_name,
		"Expected ~" + str(expected) + ", got " + str(actual))


# ------------------------------------------------------------- fixtures ---

## Chamber (4x2, rows 10-11 cols 10-13) + a Bresenham stair (diagonal steps
## are never 4-adjacent, so each step is an isolated tunnel cell) + one
## isolated single cell. Open cells: 8 + 4 + 1 = 13; boundary edges:
## 12 (chamber walls + floors) + 16 (stair) + 4 (single) = 32.
func _scenario_grid():
	var g = DigGridScript.new()
	g.chamber(10, 10, 4, 2)
	g.dig_line(2, 4, 5, 7)
	g.carve(30, 20)
	return g


func _open_count(g) -> int:
	var n := 0
	for y in range(DigGridScript.DEPTH):
		for x in range(DigGridScript.WIDTH):
			if g.is_open(x, y):
				n += 1
	return n


## Test-side copy of the "earth continues" predicate (view _solid / builder
## solid_side): sky is open, beyond side/bottom walls is solid forever.
func _test_solid(g, x: int, y: int) -> bool:
	if y < 0:
		return false
	if x < 0 or x >= DigGridScript.WIDTH or y >= DigGridScript.DEPTH:
		return true
	return not g.is_open(x, y)


## Open-cell edge count toward solid neighbours (one wall per edge).
func _boundary_edges(g) -> int:
	var n := 0
	for y in range(DigGridScript.DEPTH):
		for x in range(DigGridScript.WIDTH):
			if not g.is_open(x, y):
				continue
			for d in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
				if _test_solid(g, x + d[0], y + d[1]):
					n += 1
	return n


# ---------------------------------------------------------- quad access ---

## The builder emits every quad as 6 consecutive vertices (two triangles).
func _quads(mesh: ArrayMesh, surf: int) -> Array:
	var a: Array = mesh.surface_get_arrays(surf)
	var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
	var cols: PackedColorArray = a[Mesh.ARRAY_COLOR]
	var out := []
	for q in range(verts.size() / 6):
		var vs := []
		var ns := []
		var us := []
		var cs := []
		for k in range(6):
			vs.append(verts[q * 6 + k])
			ns.append(norms[q * 6 + k])
			us.append(uvs[q * 6 + k])
			cs.append(cols[q * 6 + k])
		out.append({"v": vs, "n": ns, "uv": us, "c": cs})
	return out


func _quad_normal(q: Dictionary) -> Vector3:
	return q["n"][0]


## SurfaceTool's commit path can leave ~1e-5 float dust on exact axis
## normals (e.g. (-0.000015, -0.000015, 1.0)), and Vector3.is_equal_approx
## is relative — it never forgives dust against an exact 0 component. The
## family law compares with an absolute tolerance instead.
func _normal_near(a: Vector3, b: Vector3) -> bool:
	return absf(a.x - b.x) <= 1e-3 and absf(a.y - b.y) <= 1e-3 \
		and absf(a.z - b.z) <= 1e-3


func _quad_min(q: Dictionary, axis: int) -> float:
	var m: float = q["v"][0][axis]
	for v in q["v"]:
		m = minf(m, v[axis])
	return m


func _quad_max(q: Dictionary, axis: int) -> float:
	var m: float = q["v"][0][axis]
	for v in q["v"]:
		m = maxf(m, v[axis])
	return m


func _is_plane_z1(q: Dictionary) -> bool:
	if not _normal_near(_quad_normal(q), Vector3(0, 0, 1)):
		return false
	for v in q["v"]:
		if absf(v.z) > EPS:
			return false
	return true


func _is_front_cell(q: Dictionary) -> bool:
	return _is_plane_z1(q) and _quad_max(q, 1) <= EPS


func _is_cap(q: Dictionary) -> bool:
	return _is_plane_z1(q) and _quad_min(q, 1) >= -EPS


func _quad_by_normal(quads: Array, n: Vector3) -> Array:
	var out := []
	for q in quads:
		if _normal_near(_quad_normal(q), n):
			out.append(q)
	return out


## First quad on the given plane (every vertex at coordinate `val` along
## `axis`) whose normal matches `n`. Returns {} when absent.
func _find_quad(quads: Array, n: Vector3, axis: int, val: float) -> Dictionary:
	for q in quads:
		if not _normal_near(_quad_normal(q), n):
			continue
		var on_plane := true
		for v in q["v"]:
			if absf(v[axis] - val) > EPS:
				on_plane = false
				break
		if on_plane:
			return q
	return {}


func _front_quad_of(mesh: ArrayMesh, x: int, y: int) -> Dictionary:
	for q in _quads(mesh, 0):
		if _is_front_cell(q) and absf(_quad_min(q, 0) - float(x)) <= EPS \
				and absf(_quad_max(q, 1) + float(y)) <= EPS:
			return q
	return {}


func _rh_normal(q: Dictionary) -> Vector3:
	var v: Array = q["v"]
	return (v[1] - v[0]).cross(v[2] - v[0])


# ---------------------------------------------------------------- tests ---

func test_mesh_two_surfaces() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	assert_true(mesh != null, "test_build_returns_mesh")
	assert_equal(mesh.get_surface_count(), 2, "test_mesh_has_two_surfaces")


## Godot's own +Z-facing quad is the winding oracle: derive its right-hand
## normal sign (CW-from-front law ⇒ RH normal is OPPOSITE the face normal),
## then require every hardcoded family of the builder to obey the same law.
func test_winding_matches_quadmesh_oracle() -> void:
	var qm := QuadMesh.new()
	var arrs: Array = qm.get_mesh_arrays()
	var verts: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX]
	var inds: PackedInt32Array = arrs[Mesh.ARRAY_INDEX]
	var a := verts[inds[0]]
	var b := verts[inds[1]]
	var c := verts[inds[2]]
	var oracle := (b - a).cross(c - a)
	assert_true(absf(oracle.z) > 1e-5,
		"test_quadmesh_oracle_is_planar_z", str(oracle))
	# QuadMesh faces +Z: if its RH normal points -Z, Godot fronts are
	# clockwise viewed from the normal side and the RH normal of a front
	# quad is the NEGATIVE of the assigned normal.
	var cw_law := oracle.z < 0.0
	assert_true(cw_law, "test_godot_front_is_clockwise",
		"QuadMesh RH normal is +Z — convention changed, flip the builder")

	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var q0 := _quads(mesh, 0)
	var q1 := _quads(mesh, 1)
	var cases := [
		["cut face (+Z)", q0[0], Vector3(0, 0, 1)],
		["cap strip (+Z)", _first_cap(q0), Vector3(0, 0, 1)],
		["left frame (-X)", _find_quad(q0, Vector3(-1, 0, 0), 0, 0.0),
			Vector3(-1, 0, 0)],
		["right frame (+X)", _find_quad(q0, Vector3(1, 0, 0), 0, 64.0),
			Vector3(1, 0, 0)],
		["bottom frame (-Y)", _find_quad(q0, Vector3(0, -1, 0), 1, -32.0),
			Vector3(0, -1, 0)],
		["interior back wall (+Z)", _find_quad(q1, Vector3(0, 0, 1), 2, -2.5),
			Vector3(0, 0, 1)],
		["east wall (-X)", _find_quad(q1, Vector3(-1, 0, 0), 0, 31.0),
			Vector3(-1, 0, 0)],
		["west wall (+X)", _find_quad(q1, Vector3(1, 0, 0), 0, 30.0),
			Vector3(1, 0, 0)],
		["floor (+Y)", _find_quad(q1, Vector3(0, 1, 0), 1, -21.0),
			Vector3(0, 1, 0)],
		["ceiling (-Y)", _find_quad(q1, Vector3(0, -1, 0), 1, -20.0),
			Vector3(0, -1, 0)],
	]
	for case_ in cases:
		var label: String = case_[0]
		var q: Dictionary = case_[1]
		var assigned: Vector3 = case_[2]
		if q.is_empty():
			assert_true(false, "test_winding_" + label, "quad not found")
			continue
		var expected := -assigned if cw_law else assigned
		var rh := _rh_normal(q)
		# direction law (the cross product carries quad area, not unit length)
		assert_true(rh.normalized().dot(expected) > 0.999,
			"test_winding_" + label,
			"RH normal " + str(rh) + " vs expected " + str(expected))


func _first_cap(quads: Array) -> Dictionary:
	for q in quads:
		if _is_cap(q):
			return q
	return {}


func test_front_quads_match_solid_cells() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var fronts := []
	for q in _quads(mesh, 0):
		if _is_front_cell(q):
			fronts.append(q)
	var solid := DigGridScript.WIDTH * DigGridScript.DEPTH - _open_count(g)
	assert_equal(fronts.size(), solid, "test_front_quads_equal_solid_cells")


func test_frame_quads() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var q0 := _quads(mesh, 0)
	var left := _quad_by_normal(q0, Vector3(-1, 0, 0))
	var right := _quad_by_normal(q0, Vector3(1, 0, 0))
	var bottom := _quad_by_normal(q0, Vector3(0, -1, 0))
	assert_equal(left.size(), 1, "test_left_frame_single_quad")
	assert_equal(right.size(), 1, "test_right_frame_single_quad")
	assert_equal(bottom.size(), 1, "test_bottom_frame_single_quad")
	if left.size() == 1:
		var q: Dictionary = left[0]
		assert_near(_quad_max(q, 1), 0.0, EPS, "test_left_frame_tops_at_surface")
		assert_near(_quad_min(q, 1), -32.0, EPS, "test_left_frame_bottom_row")
		assert_near(_quad_min(q, 2), -2.5, EPS, "test_left_frame_depth_back")
	if bottom.size() == 1:
		var q: Dictionary = bottom[0]
		assert_near(_quad_min(q, 0), 0.0, EPS, "test_bottom_frame_left_edge")
		assert_near(_quad_max(q, 0), 64.0, EPS, "test_bottom_frame_right_edge")


func test_cap_strips_follow_cap_height() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var caps := []
	for q in _quads(mesh, 0):
		if _is_cap(q):
			caps.append(q)
	var expect := 0
	for x in range(DigGridScript.WIDTH):
		if bld.cap_height(g, x) >= SoilBuilderScript.CAP_EPS:
			expect += 1
	assert_true(expect > 0, "test_cap_scenario_has_strips",
		"terrain law flattened every column — check the swell consts")
	assert_equal(caps.size(), expect, "test_cap_strips_only_where_swell")
	var seen := {}
	for q in caps:
		var col := int(round(_quad_min(q, 0)))
		assert_false(seen.has(col), "test_one_cap_strip_per_column_%d" % col)
		seen[col] = true
		assert_near(_quad_max(q, 0), float(col) + 1.0, EPS,
			"test_cap_span_%d" % col)
		assert_near(_quad_min(q, 1), 0.0, EPS, "test_cap_base_%d" % col)
		assert_near(_quad_max(q, 1), bld.cap_height(g, col) * DigGridScript.CELL,
			1e-3, "test_cap_top_follows_swell_%d" % col)
		for c in q["c"]:
			assert_true(_color_near(c, SoilBuilderScript.COL_TOPSOIL, COLOR_QUANT),
				"test_cap_topsoil_tint_%d" % col, str(c))


func test_mouth_law() -> void:
	var g = DigGridScript.new()
	var bld = SoilBuilderScript.new()
	var before := _cap_strip_count(bld, g)
	assert_true(bld.cap_height(g, 7) > SoilBuilderScript.CAP_EPS,
		"test_column7_has_cap_before_dig", str(bld.cap_height(g, 7)))
	g.carve(7, 0)
	assert_equal(bld.cap_height(g, 7), 0.0, "test_dug_column_loses_cap")
	var mesh = bld.build(g)
	var q0 := _quads(mesh, 0)
	var caps := []
	for q in q0:
		if _is_cap(q):
			caps.append(q)
	assert_equal(caps.size(), before - 1, "test_mouth_law_strip_count")
	for q in caps:
		assert_true(absf(_quad_min(q, 0) - 7.0) > EPS,
			"test_no_strip_at_dug_column", str(_quad_min(q, 0)))
	assert_true(caps.size() > 0, "test_other_columns_keep_caps")


func _cap_strip_count(bld, g) -> int:
	var mesh = bld.build(g)
	var n := 0
	for q in _quads(mesh, 0):
		if _is_cap(q):
			n += 1
	return n


func test_bedrock_tint() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var bed_rows := 0
	var cool_seen := false
	for q in _quads(mesh, 0):
		if not _is_front_cell(q):
			continue
		var row := int(round(-_quad_max(q, 1)))
		if row >= DigGridScript.DEPTH - DigGridScript.BEDROCK_ROWS:
			bed_rows += 1
			for k in range(6):
				var v: Vector3 = q["v"][k]
				var c: Color = q["c"][k]
				# independent copy of the documented law: depth shade x cool tint
				var s: float = 1.0 - SoilBuilderScript.SOIL_DEPTH_DARKEN \
					* clampf(-v.y / 32.0, 0.0, 1.0)
				var expect := Color(
					SoilBuilderScript.COL_BEDROCK_TINT.r * s,
					SoilBuilderScript.COL_BEDROCK_TINT.g * s,
					SoilBuilderScript.COL_BEDROCK_TINT.b * s, 1.0)
				assert_true(_color_near(c, expect, COLOR_QUANT),
					"test_bedrock_front_tint_row_%d" % row, str(c) + " vs " + str(expect))
				cool_seen = true
		elif row == 15:
			for k in range(6):
				var v: Vector3 = q["v"][k]
				var c: Color = q["c"][k]
				var s: float = 1.0 - SoilBuilderScript.SOIL_DEPTH_DARKEN \
					* clampf(-v.y / 32.0, 0.0, 1.0)
				assert_near(c.r, s, COLOR_QUANT, "test_soil_front_shade_row_15")
				assert_near(c.g, s, COLOR_QUANT, "test_soil_front_shade_green_row_15")
	assert_equal(bed_rows, 128, "test_both_bedrock_rows_faced")
	assert_true(cool_seen, "test_bedrock_tint_actually_checked")


func test_uv_continuity_and_float_law() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var qa := _front_quad_of(mesh, 40, 15)
	var qb := _front_quad_of(mesh, 41, 15)
	assert_true(not qa.is_empty(), "test_front_quad_40_15_found")
	assert_true(not qb.is_empty(), "test_front_quad_41_15_found")
	if qa.is_empty() or qb.is_empty():
		return
	# shared edge at world x = 41: both sides must carry identical world UVs
	var ua := []
	var ub := []
	for k in range(6):
		if absf(qa["v"][k].x - 41.0) <= EPS:
			ua.append(qa["uv"][k])
		if absf(qb["v"][k].x - 41.0) <= EPS:
			ub.append(qb["uv"][k])
	assert_equal(ua.size(), 3, "test_shared_edge_three_verts_a")
	assert_equal(ub.size(), 3, "test_shared_edge_three_verts_b")
	for uv in ua:
		assert_near(uv.x, 41.0 / SoilBuilderScript.SOIL_TILE_M, 1e-6,
			"test_uv_float_division_law")
		var matched := false
		for uv2 in ub:
			if absf(uv.x - uv2.x) <= 1e-6 and absf(uv.y - uv2.y) <= 1e-6:
				matched = true
		assert_true(matched, "test_uv_continuous_across_shared_edge",
			str(ua) + " vs " + str(ub))


## Surface 1 quad law: one wall per open/solid boundary edge (2 triangles
## each) + one back-wall quad per open cell — i.e. walls in triangles ==
## 2 x boundary edges, back walls in quads == open cells; no boundary is
## ever emitted from both sides (checked separately below).
func test_interior_quad_counts() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var s1 := _quads(mesh, 1)
	var edges := _boundary_edges(g)
	var open_cells := _open_count(g)
	assert_equal(edges, 32, "test_scenario_boundary_edges")
	assert_equal(open_cells, 13, "test_scenario_open_cells")
	assert_equal(s1.size(), edges + open_cells, "test_interior_total_quads")
	var backs := 0
	for q in s1:
		if _normal_near(_quad_normal(q), Vector3(0, 0, 1)):
			backs += 1
	assert_equal(backs, open_cells, "test_back_wall_per_open_cell")
	assert_equal(s1.size() - backs, edges, "test_wall_per_boundary_edge")
	var arrs: Array = mesh.surface_get_arrays(1)
	assert_equal(arrs[Mesh.ARRAY_VERTEX].size(), 6 * (edges + open_cells),
		"test_interior_vertex_count")


func test_no_boundary_double_emit() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var keys := {}
	for q in _quads(mesh, 1):
		var n := _quad_normal(q)
		var key := ""
		if n.z > 0.5:
			# back wall: one per open cell
			key = "back_%d_%d" % [int(round(q["v"][0].x)),
				int(round(-_quad_max(q, 1)))]
		elif absf(n.x) > 0.5:
			var wx := _quad_min(q, 0)
			var row := int(round(-_quad_max(q, 1)))
			var k := int(round(wx))
			var open_col := k - 1 if n.x < 0 else k
			var solid_col := k if n.x < 0 else k - 1
			assert_false(_test_solid(g, open_col, row),
				"test_wall_open_side_is_open_x_%s" % key, str(wx))
			assert_true(_test_solid(g, solid_col, row),
				"test_wall_solid_side_is_solid_x_%s" % key, str(wx))
			key = "v_%d_%d_%d" % [k, row, 1 if n.x > 0 else -1]
		else:
			var wy := _quad_min(q, 1)
			var col := int(round(_quad_min(q, 0)))
			var r := int(round(-wy))
			var open_row := r - 1 if n.y > 0 else r
			var solid_row := r if n.y > 0 else r - 1
			assert_false(_test_solid(g, col, open_row),
				"test_wall_open_side_is_open_y", str(wy))
			assert_true(_test_solid(g, col, solid_row),
				"test_wall_solid_side_is_solid_y", str(wy))
			key = "h_%d_%d_%d" % [col, r, 1 if n.y > 0 else -1]
		assert_false(keys.has(key), "test_boundary_emitted_once_" + key)
		keys[key] = true
	assert_true(keys.size() >= 32, "test_interior_keys_present")


## Test-side copy of the classification rule (>= 2 open 4-neighbours, or a
## horizontal/vertical run of >= 2), then every back wall's vertex color.
func _rule_is_chamber(g, x: int, y: int) -> bool:
	var n := 0
	for d in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
		var nx: int = x + d[0]
		var ny: int = y + d[1]
		if nx >= 0 and nx < DigGridScript.WIDTH \
				and ny >= 0 and ny < DigGridScript.DEPTH \
				and g.is_open(nx, ny):
			n += 1
	if n >= 2:
		return true
	var span := 1
	var k: int = x - 1
	while k >= 0 and g.is_open(k, y):
		span += 1
		k -= 1
	k = x + 1
	while k < DigGridScript.WIDTH and g.is_open(k, y):
		span += 1
		k += 1
	if span >= 2:
		return true
	span = 1
	k = y - 1
	while k >= 0 and g.is_open(x, k):
		span += 1
		k -= 1
	k = y + 1
	while k < DigGridScript.DEPTH and g.is_open(x, k):
		span += 1
		k += 1
	return span >= 2


func _tunnel_grey() -> Color:
	return Color(SoilBuilderScript.INTERIOR_DARKEN,
		SoilBuilderScript.INTERIOR_DARKEN,
		SoilBuilderScript.INTERIOR_DARKEN, 1.0)


func test_chamber_tunnel_colors() -> void:
	var g = _scenario_grid()
	var bld = SoilBuilderScript.new()
	var mesh = bld.build(g)
	var q1 := _quads(mesh, 1)
	var checked := 0
	for y in range(DigGridScript.DEPTH):
		for x in range(DigGridScript.WIDTH):
			if not g.is_open(x, y):
				continue
			var rule := _rule_is_chamber(g, x, y)
			assert_true(bld.is_chamber(g, x, y) == rule,
				"test_builder_matches_classification_rule_%d_%d" % [x, y])
			# back wall of this cell: +Z plane at z=-2.5 spanning the cell rect
			var back := {}
			for q in q1:
				if not _normal_near(_quad_normal(q), Vector3(0, 0, 1)):
					continue
				if absf(_quad_min(q, 2) + SoilBuilderScript.Z_DEPTH_CELLS) > EPS:
					continue
				if absf(_quad_min(q, 0) - float(x)) <= EPS \
						and absf(_quad_max(q, 1) + float(y)) <= EPS:
					back = q
					break
			assert_true(not back.is_empty(),
				"test_back_wall_found_%d_%d" % [x, y])
			if back.is_empty():
				continue
			var expect: Color = SoilBuilderScript.CHAMBER_TINT if rule \
				else _tunnel_grey()
			for c in back["c"]:
				assert_true(_color_near(c, expect, COLOR_QUANT),
					"test_interior_tint_%d_%d" % [x, y], str(c) + " vs " + str(expect))
			checked += 1
	assert_equal(checked, 13, "test_all_open_cells_tinted")


func test_is_chamber_hand_cases() -> void:
	var bld = SoilBuilderScript.new()
	var t = DigGridScript.new()
	t.carve(5, 5)
	assert_false(bld.is_chamber(t, 5, 5), "test_isolated_cell_is_tunnel")
	t.carve(6, 6)
	assert_false(bld.is_chamber(t, 5, 5),
		"test_diagonal_step_still_tunnel_a")
	assert_false(bld.is_chamber(t, 6, 6),
		"test_diagonal_step_still_tunnel_b")
	t.carve(1, 1)
	t.carve(2, 1)
	assert_true(bld.is_chamber(t, 1, 1), "test_horizontal_run_is_chamber_a")
	assert_true(bld.is_chamber(t, 2, 1), "test_horizontal_run_is_chamber_b")
	t.carve(40, 3)
	t.carve(40, 4)
	assert_true(bld.is_chamber(t, 40, 3), "test_vertical_run_is_chamber_a")
	assert_true(bld.is_chamber(t, 40, 4), "test_vertical_run_is_chamber_b")
	t.carve(10, 10)
	t.carve(10, 11)
	t.carve(11, 11)
	assert_true(bld.is_chamber(t, 10, 10), "test_l_corner_via_vertical_run")
	assert_true(bld.is_chamber(t, 10, 11), "test_l_corner_via_two_neighbours")
	assert_true(bld.is_chamber(t, 11, 11), "test_l_corner_via_horizontal_run")
	var q = DigGridScript.new()
	q.chamber(20, 20, 2, 2)
	for cy in range(20, 22):
		for cx in range(20, 22):
			assert_true(bld.is_chamber(q, cx, cy),
				"test_2x2_chamber_%d_%d" % [cx, cy])
	var s = DigGridScript.new()
	s.carve(50, 0)
	assert_false(bld.is_chamber(s, 50, 0),
		"test_sky_neighbour_never_promotes_tunnel")


func test_determinism() -> void:
	var g = _scenario_grid()
	var m1 = SoilBuilderScript.new().build(g)
	var m2 = SoilBuilderScript.new().build(g)
	assert_equal(m1.get_surface_count(), 2, "test_determinism_surfaces")
	for s in range(2):
		var a1: Array = m1.surface_get_arrays(s)
		var a2: Array = m2.surface_get_arrays(s)
		assert_true(a1[Mesh.ARRAY_VERTEX] == a2[Mesh.ARRAY_VERTEX],
			"test_determinism_vertices_s%d" % s)
		assert_true(a1[Mesh.ARRAY_NORMAL] == a2[Mesh.ARRAY_NORMAL],
			"test_determinism_normals_s%d" % s)
		assert_true(a1[Mesh.ARRAY_TEX_UV] == a2[Mesh.ARRAY_TEX_UV],
			"test_determinism_uvs_s%d" % s)
		assert_true(a1[Mesh.ARRAY_COLOR] == a2[Mesh.ARRAY_COLOR],
			"test_determinism_colors_s%d" % s)


func test_material_recipe() -> void:
	var face = SoilBuilderScript.face_material()
	assert_true(face != null, "test_face_material_exists")
	assert_true(face.albedo_texture != null,
		"test_soil_bake_loads_res_path",
		"Image.load_from_file failed on " + SoilBuilderScript.SOIL_BAKE)
	assert_true(face.vertex_color_use_as_albedo,
		"test_face_vertex_color_albedo")
	assert_true(face.diffuse_mode == BaseMaterial3D.DIFFUSE_TOON,
		"test_face_diffuse_toon")
	assert_true(face.specular_mode == BaseMaterial3D.SPECULAR_DISABLED,
		"test_face_specular_disabled")
	assert_true(not face.rim_enabled, "test_face_rim_off")
	assert_near(face.roughness, 1.0, 1e-6, "test_face_roughness")
	assert_near(face.albedo_color.r,
		SoilBuilderScript.FACE_ALBEDO.r, 1e-6, "test_face_albedo")
	var inter = SoilBuilderScript.interior_material()
	assert_true(inter.emission_enabled, "test_interior_emission_on")
	assert_true(_color_near(inter.emission,
		SoilBuilderScript.INTERIOR_EMISSION, 1e-6), "test_interior_emission_color")
	assert_near(inter.emission_energy_multiplier,
		SoilBuilderScript.EMISSION_ENERGY, 1e-6, "test_interior_emission_energy")
	assert_near(inter.albedo_color.r,
		SoilBuilderScript.INTERIOR_ALBEDO.r, 1e-6, "test_interior_albedo")
	assert_true(inter.texture_filter ==
		BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
		"test_anisotropic_filter")


func test_view_integration() -> void:
	var ViewScript = load("res://scripts/presentation/underground_view.gd")
	assert_true(ViewScript != null, "test_view_script_parses")
	if ViewScript == null:
		return
	assert_equal(ViewScript.INK_Z, 0.02, "test_ink_z_hugs_face_plane")
	var g = _scenario_grid()
	var view = ViewScript.new()
	view.name = "CutawayTest"
	root.add_child(view)
	view.setup(g)
	var soil: MeshInstance3D = view.get_node_or_null("SoilVolume")
	assert_true(soil != null, "test_view_has_soil_volume_node")
	if soil == null:
		view.free()
		return
	assert_true(soil.mesh != null and soil.mesh.get_surface_count() == 2,
		"test_view_soil_mesh_two_surfaces")
	assert_true(soil.get_surface_override_material(0) != null,
		"test_view_face_override_material")
	assert_true(soil.get_surface_override_material(1) != null,
		"test_view_interior_override_material")
	assert_true(view.get_node_or_null("CaveBackdrop") == null,
		"test_cave_backdrop_retired")
	assert_true(view.get_node_or_null("SkyBand") == null,
		"test_sky_band_retired")
	assert_true(view.get_node_or_null("SurfaceLine") == null,
		"test_cap_multimesh_retired")
	assert_true(view.get_node_or_null("GrassStrip") != null,
		"test_grass_strip_kept")
	assert_true(view.get_node_or_null("SpoilMounds") != null,
		"test_spoil_mounds_kept")
	# the underground ink loop must be alive: every scenario boundary edge
	# (28) plus turf/cap/frame lines, all at INK_Z
	var ink = view.get_node_or_null("BoundaryInk")
	assert_true(ink != null and ink.mesh != null, "test_boundary_ink_exists")
	if ink != null and ink.mesh != null:
		var ia: Array = ink.mesh.surface_get_arrays(0)
		var iv: PackedVector3Array = ia[Mesh.ARRAY_VERTEX]
		assert_true(iv.size() >= 32 * 6, "test_underground_ink_quads_present",
			"vertex count " + str(iv.size()))
		var on_plane := true
		for v in iv:
			if absf(v.z - ViewScript.INK_Z) > 1e-6:
				on_plane = false
		assert_true(on_plane, "test_ink_hugs_face_plane", "vertex off INK_Z")
	# dirty ticks swap the whole mesh (full rebuild is the accepted pattern)
	var old_mesh = soil.mesh
	g.carve(50, 12)
	view.rebuild_dirty()
	assert_true(soil.mesh != null and soil.mesh != old_mesh,
		"test_rebuild_dirty_swaps_mesh")
	var old_mesh2 = soil.mesh
	g.carve(51, 13)
	view.update_cell(51, 13)
	assert_true(soil.mesh != null and soil.mesh != old_mesh2,
		"test_update_cell_swaps_mesh")
	# grass cap height follows the builder law (single source: delegation)
	var probe = SoilBuilderScript.new()
	assert_near(view._cap_h(7), probe.cap_height(g, 7), 1e-6,
		"test_view_cap_height_delegates")
	g.carve(7, 0)
	view.rebuild_dirty()
	assert_near(view._cap_h(7), 0.0, EPS, "test_view_cap_mouth_law")
	view.free()


func _color_near(c: Color, expect: Color, tol: float) -> bool:
	return absf(c.r - expect.r) <= tol and absf(c.g - expect.g) <= tol \
		and absf(c.b - expect.b) <= tol
