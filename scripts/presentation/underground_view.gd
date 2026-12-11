class_name UndergroundView
extends Node3D

## UNDERGROUND VIEW — XIII-style renderer for the 2.5D soil cross-section
## (OWNER DIRECTIVE, docs/GAME_DESIGN.md 3.1: side-view cutaway, SimAnt-style).
##
## Draw strategy (64x32 = 2048 cells must not mean 2048 draw calls):
##   - ONE MultiMeshInstance3D holds every solid cell (soil, topsoil, bedrock
##     distinguished by per-instance color); carved cells are hidden by
##     scaling their instance to zero. One draw call for the whole block.
##   - A second MultiMesh draws the surface grass strip (one tuft per column,
##     scaled away where row 0 is carved), a third one the spoil mounds.
##   - Tunnels are the empty space: a dark cave plane sits behind the block,
##     pale-blue sky (the Environment background) above the surface line.
##   - Ink: tunnels are outlined by ONE merged black mesh built from the
##     solid/open boundary edges (rebuilt on dig — a few hundred quads), plus
##     a cutaway frame on the grid's left/right/bottom cut faces. The top
##     edge needs no frame — the surface line is inked by the sky boundary.
##     (No per-cell outlines: 2048 inverted-hull twins would be waste; the
##     boundary-ink mesh IS the XIII line work.)
##   - Side-profile ants: presentation props (NOT the sim's AntVisuals) —
##     3 dark spheres + 6 stub legs on one camera-facing plane, marching
##     back/forth along carved horizontal runs with a leg bob.
##
## Usage:
##   var view := UndergroundView.new(); add_child(view)
##   view.setup(grid)          # builds the whole cutaway
##   grid.carve(x, y); view.update_cell(x, y)   # or view.rebuild_dirty()

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")

const INK_Z := -0.55      # ink plane floats just in front of the soil faces
const INK_T := 0.09       # ink line weight (m)
const GRASS_H := 0.18     # turf strip thickness (m)
const ANT_SPEED := 1.4    # m/s along a tunnel
const ANT_BOB_HZ := 7.0   # leg swing frequency
const ANT_BOB_AMP := 0.45 # leg swing amplitude (rad)
const ANT_SCALE := 0.9

# Palette (XIII: flat cel-banded colors + black ink).
const COL_SOIL := Color(0.54, 0.37, 0.22)
const COL_TOPSOIL := Color(0.44, 0.30, 0.18)
const COL_BEDROCK := Color(0.19, 0.19, 0.22)
const COL_BEDROCK_BAND := Color(0.25, 0.25, 0.29)
const COL_GRASS := Color(0.32, 0.50, 0.18)
const COL_MOUND := Color(0.50, 0.35, 0.21)
const COL_CAVE := Color(0.07, 0.05, 0.045)
const COL_SKY := Color(0.63, 0.80, 0.92)
const COL_INK := Color(0.055, 0.04, 0.04)
const COL_ANT := Color(0.17, 0.09, 0.05)

var grid  # DigGrid — untyped so this runs before the global class cache knows DigGrid

var _soil_mm: MultiMesh
var _grass_mm: MultiMesh
var _mound_mm: MultiMesh
var _ink_mi: MeshInstance3D
var _ants_root: Node3D
var _ant_rigs: Array = []
var _noise := FastNoiseLite.new()

var _ant_body_mesh: SphereMesh
var _ant_leg_mesh: CylinderMesh
var _ant_material: StandardMaterial3D


func _ready() -> void:
	_noise.seed = 20261212
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.55   # per-cell tint mottling


# ------------------------------------------------------------- build ----

## Build the whole cutaway from `dig_grid`. Call once, before ants.
func setup(dig_grid) -> void:
	grid = dig_grid
	var W: int = DigGridScript.WIDTH
	var D: int = DigGridScript.DEPTH
	var C: float = DigGridScript.CELL

	_build_environment_and_light()
	_build_cave_backdrop(W, D, C)
	_build_soil_multimesh(W, D, C)
	_build_grass_multimesh(W, C)
	_build_mound_multimesh(W, C)
	_rebuild_ink()

	_ants_root = Node3D.new()
	_ants_root.name = "DemoAnts"
	add_child(_ants_root)


## Cheap refresh after digging: only touches dirty cells' instance
## transforms, refreshes grass/mound heights, rebuilds the boundary ink mesh.
func rebuild_dirty() -> void:
	if grid == null:
		return
	var dirty: Array[Vector2i] = grid.take_dirty()
	if dirty.is_empty():
		return
	var touched := {}
	for c in dirty:
		_update_soil_cell(c.x, c.y)
		touched[c.x] = true
	for x in touched.keys():
		_update_grass_column(x)
	_refresh_mounds()
	_rebuild_ink()


## Per-call refresh of one cell after grid.carve(x, y).
func update_cell(x: int, y: int) -> void:
	if grid == null:
		return
	_update_soil_cell(x, y)
	_update_grass_column(x)
	_refresh_mounds()
	_rebuild_ink()


func _update_soil_cell(x: int, y: int) -> void:
	var W: int = DigGridScript.WIDTH
	_soil_mm.set_instance_transform(y * W + x, _cell_transform(x, y))


func _update_grass_column(x: int) -> void:
	_grass_mm.set_instance_transform(x, _grass_transform(x))


func _refresh_mounds() -> void:
	var W: int = DigGridScript.WIDTH
	for x in range(W):
		_mound_mm.set_instance_transform(x, _mound_transform(x))


func _cell_transform(x: int, y: int) -> Transform3D:
	var C: float = DigGridScript.CELL
	var pos := Vector3((x + 0.5) * C, -(y + 0.5) * C, 0.0)
	if grid.is_open(x, y):
		return Transform3D(Basis.from_scale(Vector3.ZERO), pos)  # carved away
	return Transform3D(Basis.from_scale(Vector3.ONE), pos)


func _grass_transform(x: int) -> Transform3D:
	var C: float = DigGridScript.CELL
	var pos := Vector3((x + 0.5) * C, GRASS_H * 0.5, 0.0)
	if grid.is_open(x, 0):
		return Transform3D(Basis.from_scale(Vector3.ZERO), pos)
	return Transform3D(Basis.from_scale(Vector3.ONE), pos)


func _mound_transform(x: int) -> Transform3D:
	var C: float = DigGridScript.CELL
	var h: float = grid.mound_height(x)
	if h <= 0.001:
		return Transform3D(Basis.from_scale(Vector3.ZERO),
			Vector3((x + 0.5) * C, 0.0, 0.0))
	return Transform3D(Basis.from_scale(Vector3(0.92, h, 0.92)),
		Vector3((x + 0.5) * C, h * 0.5, 0.0))


# ------------------------------------------------- multi-mesh blocks ----

func _unit_box() -> BoxMesh:
	var box := BoxMesh.new()
	box.size = Vector3(DigGridScript.CELL, DigGridScript.CELL, DigGridScript.CELL)
	return box


func _toon_vertex_color_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	NatureLoader.toonify(mat)
	return mat


func _build_soil_multimesh(W: int, D: int, C: float) -> void:
	_soil_mm = MultiMesh.new()
	_soil_mm.transform_format = MultiMesh.TRANSFORM_3D
	_soil_mm.use_colors = true
	_soil_mm.mesh = _unit_box()
	_soil_mm.instance_count = W * D
	for y in range(D):
		for x in range(W):
			var idx := y * W + x
			_soil_mm.set_instance_transform(idx, _cell_transform(x, y))
			_soil_mm.set_instance_color(idx, _cell_color(x, y))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "SoilBlock"
	mmi.multimesh = _soil_mm
	mmi.material_override = _toon_vertex_color_material()
	add_child(mmi)


## Per-cell albedo: mottled warm brown soil, darker damp topsoil band,
## gently darkening with depth, banded dark-grey bedrock.
func _cell_color(x: int, y: int) -> Color:
	var D: int = DigGridScript.DEPTH
	var mottle: float = _noise.get_noise_2d(float(x), float(y)) * 0.06
	var depth: float = float(y) / float(D)
	if _grid_bedrock(y):
		var band: Color = COL_BEDROCK_BAND if (y % 2) == 0 else COL_BEDROCK
		return band.darkened(maxf(mottle, 0.0))
	var base: Color = COL_TOPSOIL if y < DigGridScript.GRASS_ROWS else COL_SOIL
	var out: Color = base.darkened(depth * 0.22 + maxf(mottle, 0.0))
	if mottle < 0.0:
		out = out.lightened(-mottle)
	return out


func _grid_bedrock(y: int) -> bool:
	return y >= DigGridScript.DEPTH - DigGridScript.BEDROCK_ROWS


func _build_grass_multimesh(W: int, C: float) -> void:
	var tuft := BoxMesh.new()
	tuft.size = Vector3(C, GRASS_H, C * 0.94)
	_grass_mm = MultiMesh.new()
	_grass_mm.transform_format = MultiMesh.TRANSFORM_3D
	_grass_mm.use_colors = true
	_grass_mm.mesh = tuft
	_grass_mm.instance_count = W
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	for x in range(W):
		_grass_mm.set_instance_transform(x, _grass_transform(x))
		_grass_mm.set_instance_color(x,
			COL_GRASS.darkened(rng.randf_range(-0.06, 0.14)))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "GrassStrip"
	mmi.multimesh = _grass_mm
	mmi.material_override = _toon_vertex_color_material()
	add_child(mmi)


func _build_mound_multimesh(W: int, C: float) -> void:
	var lump := BoxMesh.new()
	lump.size = Vector3(C, C, C)
	_mound_mm = MultiMesh.new()
	_mound_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mound_mm.use_colors = true
	_mound_mm.mesh = lump
	_mound_mm.instance_count = W
	var rng := RandomNumberGenerator.new()
	rng.seed = 78
	for x in range(W):
		_mound_mm.set_instance_transform(x, _mound_transform(x))
		_mound_mm.set_instance_color(x,
			COL_MOUND.darkened(rng.randf_range(-0.04, 0.12)))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "SpoilMounds"
	mmi.multimesh = _mound_mm
	mmi.material_override = _toon_vertex_color_material()
	add_child(mmi)


func _build_cave_backdrop(W: int, D: int, C: float) -> void:
	var mi := MeshInstance3D.new()
	mi.name = "CaveBackdrop"
	var box := BoxMesh.new()
	box.size = Vector3(W * C + 1.0, D * C + 1.0, 0.2)
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = COL_CAVE
	mi.material_override = mat
	mi.position = Vector3(W * C * 0.5, -D * C * 0.5, 0.8)
	add_child(mi)


# ------------------------------------------------------------- ink ------

## Solid = earth. Beyond the side/bottom walls the earth continues; above
## row 0 is sky (never solid).
func _solid(x: int, y: int) -> bool:
	if y < 0:
		return false
	if x < 0 or x >= DigGridScript.WIDTH or y >= DigGridScript.DEPTH:
		return true
	return not grid.is_open(x, y)


## Rebuild the boundary ink: every open cell (sky row included) inks its
## faces that touch solid earth — that is the surface line and every tunnel
## wall in one merged mesh — plus the cutaway frame on the grid's cut faces.
func _rebuild_ink() -> void:
	var W: int = DigGridScript.WIDTH
	var D: int = DigGridScript.DEPTH
	var C: float = DigGridScript.CELL
	if _ink_mi == null:
		_ink_mi = MeshInstance3D.new()
		_ink_mi.name = "BoundaryInk"
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.albedo_color = COL_INK
		_ink_mi.material_override = mat
		add_child(_ink_mi)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ht := INK_T * 0.5
	# y = -1 is the sky row: its bottom-neighbour check inks the surface line.
	for y in range(-1, D):
		for x in range(W):
			var open_here: bool = y < 0 or grid.is_open(x, y)
			if not open_here:
				continue
			var left := x * C
			var right := left + C
			var top := -y * C
			var bot := top - C
			if _solid(x, y - 1):
				_ink_quad(st, left, top - ht, right, top + ht)
			if _solid(x, y + 1):
				_ink_quad(st, left, bot - ht, right, bot + ht)
			if _solid(x - 1, y):
				_ink_quad(st, left - ht, bot, left + ht, top)
			if _solid(x + 1, y):
				_ink_quad(st, right - ht, bot, right + ht, top)
	# Cutaway frame: the left/right/bottom CUT faces of the block. (The top
	# edge is the living surface line, already inked above.)
	_ink_quad(st, -ht, 0.25, ht, -D * C - ht)                 # left cut
	_ink_quad(st, W * C - ht, 0.25, W * C + ht, -D * C - ht)  # right cut
	_ink_quad(st, -ht, -D * C - ht, W * C + ht, -D * C + ht)  # bottom cut
	_ink_mi.mesh = st.commit()


func _ink_quad(st: SurfaceTool, x0: float, y0: float, x1: float, y1: float) -> void:
	var z := INK_Z
	st.add_vertex(Vector3(x0, y0, z))
	st.add_vertex(Vector3(x1, y0, z))
	st.add_vertex(Vector3(x1, y1, z))
	st.add_vertex(Vector3(x0, y0, z))
	st.add_vertex(Vector3(x1, y1, z))
	st.add_vertex(Vector3(x0, y1, z))


# ------------------------------------------------------ env + light ----

func _build_environment_and_light() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-28, 18, 0)
	sun.light_energy = 1.6
	add_child(sun)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = COL_SKY          # pale blue sky above the surface
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.82, 0.78, 0.72)
	env.ambient_light_energy = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


# -------------------------------------------------- side-profile ants ----

## Presentation props (NOT the sim's AntVisuals): place `n` side-profile ants
## marching back and forth along carved horizontal runs.
func add_demo_ants(n: int) -> void:
	if grid == null or n <= 0:
		return
	var runs: Array = grid.horizontal_runs(4)
	if runs.is_empty():
		push_warning("UndergroundView: no carved runs — dig first")
		return
	runs.sort_custom(func(a, b): return a["len"] > b["len"])
	for i in range(n):
		var run: Dictionary = runs[i % runs.size()]
		_spawn_ant(run, i)


func _spawn_ant(run: Dictionary, i: int) -> void:
	var C: float = DigGridScript.CELL
	var y: int = run["y"]
	var x_min: float = run["x0"] * C + 0.45
	var x_max: float = (run["x1"] + 1) * C - 0.45
	var floor_y := -(y + 1) * C

	if _ant_body_mesh == null:
		_ant_body_mesh = SphereMesh.new()
		_ant_body_mesh.radius = 1.0
		_ant_body_mesh.height = 2.0
		_ant_body_mesh.radial_segments = 20
		_ant_body_mesh.rings = 10
		_ant_leg_mesh = CylinderMesh.new()
		_ant_leg_mesh.top_radius = 0.02
		_ant_leg_mesh.bottom_radius = 0.03
		_ant_leg_mesh.height = 1.0
		_ant_leg_mesh.radial_segments = 8
		_ant_material = StandardMaterial3D.new()
		_ant_material.albedo_color = COL_ANT
		_ant_material.roughness = 0.45
		NatureLoader.toonify(_ant_material)

	var root := Node3D.new()
	root.name = "ProfileAnt%d" % i
	_ants_root.add_child(root)

	# One plane-facing rig: body parts live in the XY plane (camera looks
	# down -Z), head toward +x; flipping direction is a 180 deg yaw.
	var body_y := 0.27
	var parts := [
		["Abdomen", Vector3(-0.24, body_y, 0.0), Vector3(0.30, 0.22, 0.15)],
		["Thorax", Vector3(0.04, body_y, 0.0), Vector3(0.19, 0.17, 0.13)],
		["Head", Vector3(0.29, body_y - 0.01, 0.0), Vector3(0.14, 0.13, 0.12)],
	]
	for p in parts:
		var mi := MeshInstance3D.new()
		mi.name = p[0]
		mi.mesh = _ant_body_mesh
		mi.material_override = _ant_material
		root.add_child(mi)
		mi.position = p[1]
		mi.scale = p[2]
		NatureLoader.add_outline(mi, 0.012)

	# 6 stub legs on 3 profile pairs (front/mid/rear), pivoted at the hip so
	# rotation.z swings the tip — the bob.
	var legs: Array = []
	var hips := [-0.12, 0.04, 0.20]
	var bases := [-0.55, 0.0, 0.55]   # rear sweeps back, front sweeps forward
	var li := 0
	for pair in range(3):
		for s in [1.0, -1.0]:
			var pivot := Node3D.new()
			pivot.name = "Leg%d" % li
			root.add_child(pivot)
			pivot.position = Vector3(hips[pair] + s * 0.02, 0.16, 0.0)
			var seg := MeshInstance3D.new()
			seg.mesh = _ant_leg_mesh
			seg.material_override = _ant_material
			pivot.add_child(seg)
			seg.position = Vector3(0, -0.09, 0)
			seg.scale = Vector3(1, 0.18, 1)
			NatureLoader.add_outline(seg, 0.008)
			legs.append({"pivot": pivot, "base": bases[pair],
				"phase": PI * float(li % 2)})
			li += 1

	root.position = Vector3(lerpf(x_min, x_max, 0.5), floor_y, 0.0)
	root.scale = Vector3.ONE * ANT_SCALE
	_ant_rigs.append({
		"root": root, "legs": legs,
		"x_min": x_min, "x_max": x_max,
		"pos": lerpf(x_min, x_max, 0.5),
		"dir": 1.0 if i % 2 == 0 else -1.0,
		"clock": float(i) * 0.7,
		"floor_y": floor_y,
	})


func _process(delta: float) -> void:
	if _ant_rigs.is_empty():
		return
	for rig in _ant_rigs:
		var clock: float = rig["clock"] + delta
		rig["clock"] = clock
		var pos: float = rig["pos"] + rig["dir"] * ANT_SPEED * delta
		if pos >= rig["x_max"]:
			pos = rig["x_max"]
			rig["dir"] = -1.0
		elif pos <= rig["x_min"]:
			pos = rig["x_min"]
			rig["dir"] = 1.0
		rig["pos"] = pos
		var root: Node3D = rig["root"]
		root.position.x = pos
		root.rotation.y = 0.0 if rig["dir"] > 0.0 else PI  # head leads
		root.position.y = rig["floor_y"] \
			+ 0.015 * absf(sin(clock * ANT_BOB_HZ * 0.5))
		for leg in rig["legs"]:
			var pivot: Node3D = leg["pivot"]
			var base: float = leg["base"]
			var phase: float = leg["phase"]
			pivot.rotation.z = base \
				+ sin(clock * ANT_BOB_HZ + phase) * ANT_BOB_AMP
