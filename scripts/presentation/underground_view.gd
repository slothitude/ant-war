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

const INK_Z := 0.55       # ink plane floats just in front of the soil faces
                          # (+Z side: the lab camera looks from +Z toward -Z,
                          # so +X reads right and the cutaway is not mirrored)
const INK_T := 0.09       # ink line weight (m)
const GRASS_H := 0.32     # turf strip thickness (m)
const SKY_ROWS := 4.5     # sky band height above the surface line (rows)
const ANT_SPEED := 1.4    # m/s along a tunnel
const ANT_BOB_HZ := 7.0   # leg swing frequency
const ANT_BOB_AMP := 0.45 # leg swing amplitude (rad)
const ANT_SCALE := 1.1

# Pixel-art tileset (assets/underground_tiles — LICENSE: repo-forbidden, the
# folder is gitignored; loaded at runtime by path only, never committed).
# Roles (surveyed): tile02 = olive cobble soil fill; tile04 = near-black cave
# void fill; tile05 = transparent rocky edge overlays (every sprite carries a
# TOP edge — other directions are rotations); tile01 = dark hole pieces
# (unused). Bedrock = soil cobbles tinted cool-dark.
const TILE_BASE := "res://assets/underground_tiles/PNG"
const TILE_SOIL := "tile02"
const TILE_CAVE := "tile04"
const TILE_EDGE := "tile05"
const TILE_SOIL_IDX := 11
const TILE_CAVE_IDX := 11
const TILE_EDGE_IDX := 1

# Palette (XIII: bright toon surface over moody pixel-art earth + black ink).
const COL_SOIL := Color(0.47, 0.32, 0.18)
const COL_TOPSOIL := Color(0.38, 0.26, 0.14)
const COL_GRASS := Color(0.26, 0.46, 0.14)
const COL_MOUND := Color(0.42, 0.29, 0.16)
const COL_CAVE := Color(0.11, 0.085, 0.072)
const COL_SKY := Color(0.66, 0.82, 0.93)
const COL_SKY_DEEP := Color(0.52, 0.71, 0.87)
const COL_INK := Color(0.055, 0.04, 0.04)
const COL_ANT := Color(0.72, 0.45, 0.18)
const COL_TRUNK := Color(0.40, 0.28, 0.16)
const COL_CANOPY := Color(0.24, 0.42, 0.16)
const COL_BEDROCK_TINT := Color(0.52, 0.55, 0.72)  # cool dark cobbles

var grid  # DigGrid — untyped so this runs before the global class cache knows DigGrid

# Pixel-art earth: one MultiMesh per TEXTURE role (tiles can't vary per
# instance). Fills are flat quads facing the camera; the four edge-overlay
# layers are separate MultiMeshes so corner cells compose two lips.
var _soil_mm: MultiMesh
var _cave_mm: MultiMesh
var _bed_mm: MultiMesh
var _edge_u_mm: MultiMesh
var _edge_d_mm: MultiMesh
var _edge_l_mm: MultiMesh
var _edge_r_mm: MultiMesh
var _cap_mm: MultiMesh      # undulating surface-line terrain (top soil row)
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
	_build_sky_band(W, C)
	_build_cave_backdrop(W, D, C)
	_build_earth_multimeshes(W, D, C)
	_build_cap_multimesh(W, C)
	_build_grass_multimesh(W, C)
	_build_mound_multimesh(W, C)
	_build_surface_props(W, C)
	_rebuild_ink()

	_ants_root = Node3D.new()
	_ants_root.name = "DemoAnts"
	add_child(_ants_root)


# --------------------------------------------- surface line (h of x) ----

## Gentle terrain height over the flat grid: the visible top soil row
## follows h(x) — base swell + slow sine + light noise, roughly -0.5..+1.4
## cells (clamped >= 0). `wx` is continuous world metres.
func _terrain_h(wx: float) -> float:
	var h: float = 0.45 + 0.5 * sin(wx * 0.16 + 1.7) \
		+ 0.45 * _noise.get_noise_2d(wx * 0.9, 7.3)
	return maxf(h, 0.0)


## Cap height of column x (whole cells worth of swell above row 0). A column
## whose row 0 is dug out loses its turf cap — the mouth opens to the sky.
func _cap_h(x: int) -> float:
	if grid.is_open(x, 0):
		return 0.0
	return _terrain_h((x + 0.5) * DigGridScript.CELL)


## World Y of the walkable ground at world x (stepped, per column).
func _cap_top_y(wx: float) -> float:
	var col: int = clampi(int(wx / DigGridScript.CELL), 0, DigGridScript.WIDTH - 1)
	return _cap_h(col) * DigGridScript.CELL


## Cheap refresh after digging: a carve changes the cell AND its four
## neighbours (their wall-lip status flips), so refresh that cross, plus
## grass/mound heights and the turf-line ink.
func rebuild_dirty() -> void:
	if grid == null:
		return
	var dirty: Array[Vector2i] = grid.take_dirty()
	if dirty.is_empty():
		return
	var touched := {}
	var cols := {}
	for c in dirty:
		touched[Vector2i(c.x, c.y)] = true
		touched[Vector2i(c.x + 1, c.y)] = true
		touched[Vector2i(c.x - 1, c.y)] = true
		touched[Vector2i(c.x, c.y + 1)] = true
		touched[Vector2i(c.x, c.y - 1)] = true
		cols[c.x] = true
	for c in touched.keys():
		_refresh_cell_groups(c.x, c.y)
	for x in cols.keys():
		_update_grass_column(x)
		_update_cap_column(x)
	_refresh_mounds()
	_rebuild_ink()


## Per-call refresh of one cell after grid.carve(x, y).
func update_cell(x: int, y: int) -> void:
	if grid == null:
		return
	for c in [Vector2i(x, y), Vector2i(x + 1, y), Vector2i(x - 1, y),
			Vector2i(x, y + 1), Vector2i(x, y - 1)]:
		_refresh_cell_groups(c.x, c.y)
	_update_grass_column(x)
	_update_cap_column(x)
	_refresh_mounds()
	_rebuild_ink()


func _update_grass_column(x: int) -> void:
	_grass_mm.set_instance_transform(x, _grass_transform(x))


func _refresh_mounds() -> void:
	var W: int = DigGridScript.WIDTH
	for x in range(W):
		_mound_mm.set_instance_transform(x, _mound_transform(x))


# --------------------------------------------------- pixel-art earth ----

func _quad_tf(x: int, y: int, z: float, rot: float, visible: bool) -> Transform3D:
	var C: float = DigGridScript.CELL
	var pos := Vector3((x + 0.5) * C, -(y + 0.5) * C, z)
	if not visible:
		return Transform3D(Basis.from_scale(Vector3.ZERO), pos)
	return Transform3D(Basis.from_scale(Vector3.ONE).rotated(
		Vector3(0, 0, 1), rot), pos)


## Refresh all earth groups for one cell: fill (soil/bedrock/cave) plus its
## four rocky wall lips.
func _refresh_cell_groups(x: int, y: int) -> void:
	if grid == null:
		return
	var W: int = DigGridScript.WIDTH
	var D: int = DigGridScript.DEPTH
	if x < 0 or x >= W or y < 0 or y >= D:
		return
	var idx := y * W + x
	var open: bool = grid.is_open(x, y)
	var bed := _grid_bedrock(y)
	_soil_mm.set_instance_transform(idx,
		_quad_tf(x, y, 0.0, 0.0, not open and not bed))
	_bed_mm.set_instance_transform(idx,
		_quad_tf(x, y, 0.0, 0.0, not open and bed))
	_cave_mm.set_instance_transform(idx,
		_quad_tf(x, y, -0.06, 0.0, open))
	# Lips live on SOLID cells only, facing a genuinely CARVED neighbour —
	# the turf cap owns the sky boundary at row 0, so no lip toward y < 0.
	var solid := not open
	var lip_u: bool = solid and y > 0 and grid.is_open(x, y - 1)
	var lip_d: bool = solid and y + 1 < D and grid.is_open(x, y + 1)
	var lip_l: bool = solid and x > 0 and grid.is_open(x - 1, y)
	var lip_r: bool = solid and x + 1 < W and grid.is_open(x + 1, y)
	_edge_u_mm.set_instance_transform(idx, _quad_tf(x, y, 0.04, 0.0, lip_u))
	_edge_d_mm.set_instance_transform(idx, _quad_tf(x, y, 0.04, PI, lip_d))
	_edge_l_mm.set_instance_transform(idx, _quad_tf(x, y, 0.04, PI * 0.5, lip_l))
	_edge_r_mm.set_instance_transform(idx, _quad_tf(x, y, 0.04, -PI * 0.5, lip_r))


## Runtime tile loading (LICENSE: the pack forbids repo inclusion — the
## folder is gitignored and stays untracked; res:// resolves at runtime).
func _tile_texture(dir: String, idx: int) -> Texture2D:
	var path := "%s/%s/sprite_%02d.png" % [TILE_BASE, dir, idx]
	# FileAccess (via load_from_file) is pck-aware — globalize_path is not,
	# and in an export the tiles live in the pck, not beside the exe.
	var img := Image.load_from_file(path)
	if img == null:
		push_warning("UndergroundView: missing tile " + path)
		return null
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Pixel art: unshaded + nearest-with-mipmaps so tiles stay moody and flat;
## per-instance vertex color provides the variation one texture can't. The
## pack's art is dark, so the material carries an HDR boost to keep the
## cobbles readable while the tints stay moody.
const TILE_BOOST := Color(1.75, 1.7, 1.55)


func _pixel_material(tex: Texture2D) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.albedo_color = TILE_BOOST
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	return mat


func _quad_mesh() -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(DigGridScript.CELL, DigGridScript.CELL)
	return q


func _earth_group(name_: String, tex: Texture2D, W: int, D: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _quad_mesh()
	mm.instance_count = W * D
	var mmi := MultiMeshInstance3D.new()
	mmi.name = name_
	mmi.multimesh = mm
	if tex != null:
		mmi.material_override = _pixel_material(tex)
	add_child(mmi)
	return mm


func _build_earth_multimeshes(W: int, D: int, C: float) -> void:
	var soil_tex := _tile_texture(TILE_SOIL, TILE_SOIL_IDX)
	var cave_tex := _tile_texture(TILE_CAVE, TILE_CAVE_IDX)
	var edge_tex := _tile_texture(TILE_EDGE, TILE_EDGE_IDX)
	_soil_mm = _earth_group("SoilTiles", soil_tex, W, D)
	_cave_mm = _earth_group("CaveTiles", cave_tex, W, D)
	_bed_mm = _earth_group("BedrockTiles", soil_tex, W, D)
	_edge_u_mm = _earth_group("LipUpTiles", edge_tex, W, D)
	_edge_d_mm = _earth_group("LipDownTiles", edge_tex, W, D)
	_edge_l_mm = _earth_group("LipLeftTiles", edge_tex, W, D)
	_edge_r_mm = _earth_group("LipRightTiles", edge_tex, W, D)
	for y in range(D):
		for x in range(W):
			_refresh_cell_groups(x, y)
			var idx := y * W + x
			_soil_mm.set_instance_color(idx, _soil_tint(x, y))
			_cave_mm.set_instance_color(idx, _cave_tint(x, y))
			_bed_mm.set_instance_color(idx, _bed_tint(x, y))
			var e := _lip_tint(x, y)
			_edge_u_mm.set_instance_color(idx, e)
			_edge_d_mm.set_instance_color(idx, e)
			_edge_l_mm.set_instance_color(idx, e)
			_edge_r_mm.set_instance_color(idx, e)


## Tints multiply the tile texture: soil goes moody with depth, bedrock reads
## as cool dark cobbles, lips darken slightly with depth.
func _mottle(x: int, y: int) -> float:
	return _noise.get_noise_2d(float(x), float(y)) * 0.05


func _soil_tint(x: int, y: int) -> Color:
	var D: int = DigGridScript.DEPTH
	var depth: float = float(y) / float(D)
	return Color(1, 1, 1).darkened(depth * 0.3 + maxf(_mottle(x, y), 0.0))


func _cave_tint(x: int, y: int) -> Color:
	return Color(1, 1, 1).darkened(maxf(_mottle(x, y), 0.0))


func _bed_tint(x: int, y: int) -> Color:
	var band: float = 0.85 if (y % 2) == 0 else 1.0
	return COL_BEDROCK_TINT * band


func _lip_tint(x: int, y: int) -> Color:
	var D: int = DigGridScript.DEPTH
	var depth: float = float(y) / float(D)
	return Color(1, 1, 1).darkened(depth * 0.12 + maxf(_mottle(x, y), 0.0))


func _grass_transform(x: int) -> Transform3D:
	var C: float = DigGridScript.CELL
	var s := _grass_scale(x)
	var pos := Vector3((x + 0.5) * C, _cap_h(x) * C + GRASS_H * s * 0.5, 0.0)
	if grid.is_open(x, 0):
		return Transform3D(Basis.from_scale(Vector3.ZERO), pos)
	return Transform3D(Basis.from_scale(Vector3(1.0, s, 1.0)), pos)


## Per-column tuft height jitter (deterministic), so the turf line reads as
## grass rather than a painted stripe.
func _grass_scale(x: int) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = 900 + x
	return rng.randf_range(0.7, 1.4)


func _mound_transform(x: int) -> Transform3D:
	var C: float = DigGridScript.CELL
	var h: float = grid.mound_height(x)
	if h <= 0.001:
		return Transform3D(Basis.from_scale(Vector3.ZERO),
			Vector3((x + 0.5) * C, 0.0, 0.0))
	# Full cell width: adjacent columns merge into one continuous mound.
	return Transform3D(Basis.from_scale(Vector3(1.0, h, 1.0)),
		Vector3((x + 0.5) * C, h * 0.5, 0.0))


# ------------------------------------------------- multi-mesh blocks ----

func _toon_vertex_color_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	NatureLoader.toonify(mat)
	# Rim OFF for cells: box side faces exposed at carve boundaries are seen
	# edge-on and catch grazing rim light, reading as pale sliver artifacts
	# along tunnel walls. Banding comes from DIFFUSE_TOON alone.
	mat.rim_enabled = false
	return mat


func _grid_bedrock(y: int) -> bool:
	return y >= DigGridScript.DEPTH - DigGridScript.BEDROCK_ROWS


func _build_sky_band(W: int, C: float) -> void:
	var mi := MeshInstance3D.new()
	mi.name = "SkyBand"
	var box := BoxMesh.new()
	box.size = Vector3(W * C + 2.0, SKY_ROWS * C, 0.2)
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = COL_SKY
	mi.material_override = mat
	mi.position = Vector3(W * C * 0.5, SKY_ROWS * C * 0.5, -0.85)
	add_child(mi)


## The visible top soil row follows the terrain height: one swell box per
## column, stacked on row 0 (zero where the turf is dug out).
func _cap_transform(x: int) -> Transform3D:
	var C: float = DigGridScript.CELL
	var h := _cap_h(x)
	var pos := Vector3((x + 0.5) * C, h * C * 0.5, 0.0)
	if h <= 0.001:
		return Transform3D(Basis.from_scale(Vector3.ZERO), pos)
	return Transform3D(Basis.from_scale(Vector3(1.0, h * C, 1.0)), pos)


func _cap_hue(x: int) -> Color:
	var rng := RandomNumberGenerator.new()
	rng.seed = 500 + x
	return COL_TOPSOIL.lightened(0.05).darkened(rng.randf_range(-0.04, 0.10))


func _build_cap_multimesh(W: int, C: float) -> void:
	_cap_mm = MultiMesh.new()
	_cap_mm.transform_format = MultiMesh.TRANSFORM_3D
	_cap_mm.use_colors = true
	var cap_box := BoxMesh.new()
	cap_box.size = Vector3(DigGridScript.CELL, DigGridScript.CELL, DigGridScript.CELL)
	_cap_mm.mesh = cap_box
	_cap_mm.instance_count = W
	for x in range(W):
		_cap_mm.set_instance_transform(x, _cap_transform(x))
		_cap_mm.set_instance_color(x, _cap_hue(x))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "SurfaceLine"
	mmi.multimesh = _cap_mm
	mmi.material_override = _toon_vertex_color_material()
	add_child(mmi)


func _update_cap_column(x: int) -> void:
	_cap_mm.set_instance_transform(x, _cap_transform(x))


# ------------------------------------------- surface line props --------

## 2-3 side-on props standing on the surface line: trunk + blob-canopy
## trees, blob bushes — toon-banded with ink outlines (NatureLoader helpers).
func _build_surface_props(W: int, C: float) -> void:
	var root := Node3D.new()
	root.name = "SurfaceProps"
	add_child(root)
	var plan := [[8, "tree"], [40, "bush"], [54, "tree"]]
	for p in plan:
		var x: int = p[0]
		var holder := Node3D.new()
		holder.name = "Prop_%s_%d" % [p[1], x]
		holder.position = Vector3((x + 0.5) * C, _cap_h(x) * C, -0.15)
		root.add_child(holder)
		if p[1] == "tree":
			_build_tree(holder)
		else:
			_build_bush(holder)


func _build_tree(holder: Node3D) -> void:
	var trunk := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.07
	cyl.bottom_radius = 0.12
	cyl.height = 2.4
	cyl.radial_segments = 10
	trunk.mesh = cyl
	trunk.material_override = _flat_toon_material(COL_TRUNK)
	holder.add_child(trunk)
	trunk.position = Vector3(0, 1.2, 0)
	NatureLoader.add_outline(trunk, 0.02)
	var r := [0.85, 0.6, 0.55]
	var offs := [Vector3(0, 2.75, 0), Vector3(0.55, 2.25, 0), Vector3(-0.5, 2.35, 0)]
	for k in range(3):
		_blob(holder, offs[k], r[k])


func _build_bush(holder: Node3D) -> void:
	var r := [0.55, 0.4, 0.42]
	var offs := [Vector3(0, 0.42, 0), Vector3(0.42, 0.3, 0), Vector3(-0.38, 0.32, 0)]
	for k in range(3):
		_blob(holder, offs[k], r[k])


func _blob(parent: Node3D, pos: Vector3, radius: float) -> void:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 24
	sm.rings = 12
	mi.mesh = sm
	mi.material_override = _flat_toon_material(
		COL_CANOPY.darkened(_noise.get_noise_2d(pos.x, pos.y) * 0.15))
	parent.add_child(mi)
	mi.position = pos
	mi.scale = Vector3.ONE * radius
	NatureLoader.add_outline(mi, 0.025)


## Toon material from a flat color (props; rim kept on — discrete props
## don't produce the edge-on sliver artifacts the cell boxes did).
func _flat_toon_material(col: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	NatureLoader.toonify(mat)
	return mat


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
	mi.position = Vector3(W * C * 0.5, -D * C * 0.5, -0.8)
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
	# TURF LINE ONLY. The pixel tiles carry their own rocky tunnel-wall lips,
	# so underground boundaries get no ink (don't double-outline). The sky
	# row inks the FLAT surface line where no turf cap rides above it.
	for x in range(W):
		if grid.is_open(x, 0):
			continue
		if _cap_h(x) > 0.05:
			continue
		var left := x * C
		var right := left + C
		_ink_quad(st, left, -ht, right, ht)
	# Undulating surface line: ink rides the cap tops, stepping where the
	# swell changes (including the drop into a dug-open mouth).
	for x in range(W):
		var h := _cap_h(x)
		if h <= 0.05:
			continue
		var left := x * C
		var right := left + C
		var top := h * C
		_ink_quad(st, left, top - ht, right, top + ht)
		var hn: float = _cap_h(x + 1) if x + 1 < W else 0.0
		if absf(hn - h) > 0.05:
			var tn := hn * C
			_ink_quad(st, right - ht, minf(top, tn), right + ht, maxf(top, tn))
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
	sun.light_energy = 1.35
	add_child(sun)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = COL_SKY_DEEP     # deeper blue beyond the sky band
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.80, 0.76, 0.70)
	env.ambient_light_energy = 0.85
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
		var C: float = DigGridScript.CELL
		_spawn_ant_walker(run["x0"] * C + 0.45, (run["x1"] + 1) * C - 0.45,
			-(run["y"] + 1) * C, i, false)


## Side-profile ants walking the SURFACE LINE (outside the nest mound),
## riding the stepped terrain height.
func add_surface_ants(n: int) -> void:
	if grid == null or n <= 0:
		return
	var bands := [[1.5, 12.0], [33.0, 62.5]]
	for i in range(n):
		var b: Array = bands[i % bands.size()]
		_spawn_ant_walker(b[0], b[1], 0.0, i, true)


func _spawn_ant_walker(x_min: float, x_max: float, floor_y: float, i: int,
		on_surface: bool) -> void:
	var C: float = DigGridScript.CELL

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
		"surface": on_surface,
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
		# Ground line: tunnels ride a flat floor; surface ants follow the
		# stepped terrain height.
		var ground_y: float = _cap_top_y(pos) if rig["surface"] else rig["floor_y"]
		root.position.y = ground_y + 0.015 * absf(sin(clock * ANT_BOB_HZ * 0.5))
		for leg in rig["legs"]:
			var pivot: Node3D = leg["pivot"]
			var base: float = leg["base"]
			var phase: float = leg["phase"]
			pivot.rotation.z = base \
				+ sin(clock * ANT_BOB_HZ + phase) * ANT_BOB_AMP
