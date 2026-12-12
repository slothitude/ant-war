class_name SoilVolumeBuilder
extends RefCounted

## SOIL VOLUME BUILDER — the carve-driven soil diorama block (spec:
## docs/superpowers/specs/2026-12-12-soil-diorama-design.md). Replaces the
## retired pixel-tile MultiMesh underground with ONE merged ArrayMesh of two
## surfaces ("Pandemonium diorama block" + "Fallout Shelter vault"):
##   surface 0 — the cut FACE toward the camera: one quad per SOLID cell at
##               z=0, the cap-swell strips riding row 0 (the old cap
##               MultiMesh folds in here), and the three frame quads (left /
##               right / bottom cut faces, Z_DEPTH_CELLS deep).
##   surface 1 — vault INTERIORS: per OPEN cell a back wall Z_DEPTH_CELLS
##               behind the (tilted) cut face and one wall quad per solid
##               neighbour, emitted from the open side only (a boundary is
##               never double-emitted). Chambers
##               (>= 2 open 4-neighbours, or a horizontal/vertical run of
##               >= 2 open cells) carry the bright CHAMBER_TINT; single-cell
##               tunnels stay dim (INTERIOR_DARKEN grey). Fallout-Shelter
##               law: dark rock AROUND bright rooms, not dark holes in
##               bright earth.
##
## ONE MAPPING LAW: every world position routes through cell_to_world()
## (grid cell -> cell centre in metres); quad corners are averages of the
## adjacent cell centres (_corner) plus depth/cap offsets.
##
## PANDemonium TILT (spec "The world split"): the slice BENDS into depth.
## Rows above TILT_START_ROW stay vertical (the turf / nest-mouth band);
## deeper rows tilt by up to DEPTH_TILT_MAX_DEG, so a cell centre maps to
##   (x·C, -(y·C)·cos θ, -(y·C)·sin θ·TILT_PUSH)
## — down AND into the screen, θ growing with depth. Because every corner
## derives from cell centres, one row band of the face is a planar
## parallelogram (the y/z offset depends only on the grid row), so shared
## corners, UV continuity and the winding law all survive the bend.
## face_point() is the same mapping for fractional grid-corner coordinates —
## ink, dressing and ant floors ride the identical bend.
##
## NORMALS: still the hardcoded per-family axes (NOT recomputed from the
## tilted corners). At a 22° max tilt the shading error is small and the
## toon banding hides it; if a visual gate disagrees, the fallback is
## computing per-quad normals from the tilted corners (documented, allowed).
##
## UVs derive from the same corner positions (world / SOIL_TILE_M — FLOAT
## division; the int-division UV collapse is a named past bug).
##
## WINDING LAW: Godot culls backfaces and its front faces are CLOCKWISE when
## viewed from the normal side (the old a,c,b order culled the terrain — a
## named past bug). Every quad here is emitted TL,TR,BR,BL as seen from its
## hardcoded per-family normal; tests/test_diorama.gd checks the winding
## against QuadMesh, Godot's own +Z-facing quad.
##
## Headless-testable: build() touches no Node, no viewport and no file (the
## material factories load the soil bake; the mesh does not).

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")

# ---- block shape (cells) ---------------------------------------------------
const Z_DEPTH_CELLS := 2.5   # diorama block thickness behind the cut face

# ---- Pandemonium tilt (the bent slice) --------------------------------------
# Rows <= TILT_START_ROW stay vertical (the turf / nest-mouth band: the nest
# mouths and the first chambers read true); deeper rows bend up to
# DEPTH_TILT_MAX_DEG at the bedrock, pushed TILT_PUSH of their depth INTO
# the screen (how far depth recedes — tuned once, here).
const DEPTH_TILT_MAX_DEG := 22.0
const TILT_START_ROW := 6
const TILT_PUSH := 0.55

# ---- material / texture ----------------------------------------------------
const SOIL_TILE_M := 8.0     # world metres per soil-bake UV tile (float law)
const SOIL_BAKE := "res://assets/ground/ground_soil.png"
const FACE_ALBEDO := Color(0.82, 0.63, 0.45)
const INTERIOR_ALBEDO := Color(0.55, 0.42, 0.30)
const INTERIOR_EMISSION := Color(0.38, 0.24, 0.13)
const EMISSION_ENERGY := 0.35

# ---- shading laws ----------------------------------------------------------
const SOIL_DEPTH_DARKEN := 0.3      # face darkness gained at grid bottom
const INTERIOR_DARKEN := 0.55       # tunnel dim factor (grey multiplier)
const CHAMBER_TINT := Color(0.78, 0.60, 0.43)     # bright vault rooms
const COL_BEDROCK_TINT := Color(0.46, 0.49, 0.66) # cool strata at the bottom
const COL_TOPSOIL := Color(0.44, 0.30, 0.17)      # cap-swell strips
const CHAMBER_NEIGHBOURS := 2     # open 4-neighbours that make a room
const CHAMBER_MIN_RUN := 2        # run length that makes a room
const CAP_EPS := 0.05             # swell below this many cells reads as flat

# ---- cap-swell terrain law (copied from the old underground_view law so
# the grass strip and the cap strips agree to the millimetre) ---------------
const NOISE_SEED := 20261212
const NOISE_FREQUENCY := 0.55
const CAP_BASE := 0.45
const CAP_SINE := 0.5
const CAP_SINE_RATE := 0.16
const CAP_SINE_PHASE := 1.7
const CAP_NOISE := 0.45
const CAP_NOISE_RATE := 0.9
const CAP_NOISE_Y := 7.3

# ---- hardcoded per-family normals (never computed from crossed edges) ------
const NORMAL_FRONT := Vector3(0, 0, 1)    # cut face / back walls
const NORMAL_LEFT := Vector3(-1, 0, 0)    # x=0 frame + walls into west cells
const NORMAL_RIGHT := Vector3(1, 0, 0)    # x=W frame + walls into east cells
const NORMAL_UP := Vector3(0, 1, 0)       # floors (wall into the cell above)
const NORMAL_DOWN := Vector3(0, -1, 0)    # ceilings (wall into the cell below)

var _noise := FastNoiseLite.new()


func _init() -> void:
	_noise.seed = NOISE_SEED
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = NOISE_FREQUENCY


# ------------------------------------------------- the one mapping law ----

## Tilt angle of grid row `gy` (radians): 0 down to TILT_START_ROW, then
## growing linearly to DEPTH_TILT_MAX_DEG at the bedrock. Out-of-grid rows
## (cap corners above row 0, frame corners at DEPTH) clamp to the range.
## Public: ant projection, camera bounds and the ink all share this law.
static func tilt_angle(gy: int) -> float:
	if gy <= TILT_START_ROW:
		return 0.0
	var t: float = clampf(
		float(gy - TILT_START_ROW) / float(DigGridScript.DEPTH - TILT_START_ROW),
		0.0, 1.0)
	return deg_to_rad(DEPTH_TILT_MAX_DEG * t)


## Grid cell -> world metres (cell CENTRE) — THE Pandemonium mapping:
## down AND into the screen. Every corner the builder emits derives from
## this function (via _corner + depth/cap offsets), so the bend propagates
## through the whole mesh from this one function.
static func cell_to_world(gp: Vector2i) -> Vector3:
	var c: float = DigGridScript.CELL
	var a := tilt_angle(gp.y)
	var half := (gp.y + 0.5) * c
	return Vector3((gp.x + 0.5) * c,
		-half * cos(a),
		-half * sin(a) * TILT_PUSH)


## Point on the CUT FACE at grid-corner coordinates (gx, gy in cells;
## fractional allowed — the ink lines and dressing sit between corners).
## Within one row band the face is a planar parallelogram (the y/z part of a
## corner depends only on the grid row), so linear interpolation here lands
## exactly on the mesh the builder emitted.
static func face_point(gxf: float, gyf: float) -> Vector3:
	var gx0 := floori(gxf)
	var gy0 := floori(gyf)
	var top := _corner(gx0, gy0)
	var down := _corner(gx0, gy0 + 1) - top
	return top + Vector3((gxf - float(gx0)) * DigGridScript.CELL, 0.0, 0.0) \
		+ down * (gyf - float(gy0))


## Grid vertex shared by cells (x-1..x, y-1..y): the average of the four
## adjacent cell centres. cell_to_world is pure, so frame and cap corners
## use out-of-grid coordinates freely.
static func _corner(x: int, y: int) -> Vector3:
	var c := Vector3.ZERO
	for d in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 0)]:
		c += cell_to_world(Vector2i(x + d.x, y + d.y))
	return c * 0.25


## Depth offset behind the cut face (z = -Z_DEPTH plane).
static func _depth_offset() -> Vector3:
	return Vector3(0, 0, -Z_DEPTH_CELLS * DigGridScript.CELL)


# ------------------------------------------------------- terrain laws ----

## Gentle terrain height over the flat grid: base swell + slow sine + light
## noise, roughly -0.5..+1.4 cells (clamped >= 0). `wx` is world metres.
## Same law (and same noise seed/rate) as the view's grass strip used before
## the cap MultiMesh folded into this mesh.
func terrain_h(wx: float) -> float:
	var h: float = CAP_BASE + CAP_SINE * sin(wx * CAP_SINE_RATE + CAP_SINE_PHASE) \
		+ CAP_NOISE * _noise.get_noise_2d(wx * CAP_NOISE_RATE, CAP_NOISE_Y)
	return maxf(h, 0.0)


## Cap height of column x, in cells of swell above row 0. A column whose row
## 0 is dug out loses its cap — the mouth opens to the sky (mouth law).
func cap_height(grid, x: int) -> float:
	if grid.is_open(x, 0):
		return 0.0
	return terrain_h((x + 0.5) * DigGridScript.CELL)


# ------------------------------------------------------- classification --

## Chamber vs tunnel: a chamber has >= CHAMBER_NEIGHBOURS open 4-neighbours
## (interior of a carved region) or rides a horizontal/vertical run of
## >= CHAMBER_MIN_RUN open cells (corridors count as rooms; isolated stair
## steps stay tunnels). Sky above row 0 is open but never counts.
static func is_chamber(grid, x: int, y: int) -> bool:
	var W: int = DigGridScript.WIDTH
	var D: int = DigGridScript.DEPTH
	var open_n := 0
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var nx: int = x + d.x
		var ny: int = y + d.y
		if nx >= 0 and nx < W and ny >= 0 and ny < D and grid.is_open(nx, ny):
			open_n += 1
	if open_n >= CHAMBER_NEIGHBOURS:
		return true
	var h_run := 1
	var k: int = x - 1
	while k >= 0 and grid.is_open(k, y):
		h_run += 1
		k -= 1
	k = x + 1
	while k < W and grid.is_open(k, y):
		h_run += 1
		k += 1
	if h_run >= CHAMBER_MIN_RUN:
		return true
	var v_run := 1
	k = y - 1
	while k >= 0 and grid.is_open(x, k):
		v_run += 1
		k -= 1
	k = y + 1
	while k < D and grid.is_open(x, k):
		v_run += 1
		k += 1
	return v_run >= CHAMBER_MIN_RUN


## Vertex tint of one open cell's interior quads: bright packed earth for
## chambers, dim grey for tunnels.
static func interior_color(grid, x: int, y: int) -> Color:
	if is_chamber(grid, x, y):
		return CHAMBER_TINT
	return Color(INTERIOR_DARKEN, INTERIOR_DARKEN, INTERIOR_DARKEN, 1.0)


## Earth continues past the side/bottom walls; above row 0 is sky (never
## solid). Same predicate the view's inker uses.
static func solid_side(grid, x: int, y: int) -> bool:
	if y < 0:
		return false
	if x < 0 or x >= DigGridScript.WIDTH or y >= DigGridScript.DEPTH:
		return true
	return not grid.is_open(x, y)


static func _is_bedrock(y: int) -> bool:
	return y >= DigGridScript.DEPTH - DigGridScript.BEDROCK_ROWS


# ------------------------------------------------------------- build ----

## Build the whole block from `dig_grid`. Full rebuild per dirty tick is the
## accepted pattern (~3k quads ≈ low-single-digit ms; take_dirty() already
## batches a tick's carves).
func build(grid) -> ArrayMesh:
	var st_face := SurfaceTool.new()
	st_face.begin(Mesh.PRIMITIVE_TRIANGLES)
	_face_surface(grid, st_face)
	var st_int := SurfaceTool.new()
	st_int.begin(Mesh.PRIMITIVE_TRIANGLES)
	_interior_surface(grid, st_int)
	var mesh := ArrayMesh.new()
	st_face.commit(mesh)
	st_int.commit(mesh)
	return mesh


## Surface 0: solid-cell cut faces + cap-swell strips + the three frame
## quads. All on the z=0 plane (normal +Z) except the side/bottom frame.
func _face_surface(grid, st: SurfaceTool) -> void:
	var W: int = DigGridScript.WIDTH
	var D: int = DigGridScript.DEPTH
	# one quad per SOLID cell on the cut face (winding: TL,TR,BR,BL seen
	# from +Z = clockwise = Godot front)
	for y in range(D):
		for x in range(W):
			if grid.is_open(x, y):
				continue
			var tl := _corner(x, y)
			var tr := _corner(x + 1, y)
			var br := _corner(x + 1, y + 1)
			var bl := _corner(x, y + 1)
			var bed := _is_bedrock(y)
			var pts := _pts(tl, tr, br, bl)
			_emit_quad(st, pts, NORMAL_FRONT,
				_cols(_front_color(tl.y, bed), _front_color(tr.y, bed),
					_front_color(br.y, bed), _front_color(bl.y, bed)),
				_uvs_plane_z(pts))
	# cap-swell strips riding row 0 (skip below CAP_EPS — and a carved row 0
	# gives cap_height 0, so the mouth stays open: mouth law)
	for x in range(W):
		var h := cap_height(grid, x)
		if h < CAP_EPS:
			continue
		var swell := Vector3(0, h * DigGridScript.CELL, 0)
		var bl := _corner(x, 0)
		var br := _corner(x + 1, 0)
		var tl := bl + swell
		var tr := br + swell
		var pts := _pts(tl, tr, br, bl)
		_emit_quad(st, pts, NORMAL_FRONT, _cols_same(COL_TOPSOIL),
			_uvs_plane_z(pts))
	# the three frame quads: left / right / bottom cut faces of the block
	var back := _depth_offset()
	var tlf := _corner(0, 0)      # top-left, front plane
	var trf := _corner(W, 0)      # top-right, front plane
	var blf := _corner(0, D)      # bottom-left, front plane
	var brf := _corner(W, D)      # bottom-right, front plane
	var pts_left := _pts(tlf + back, tlf, blf, blf + back)
	_emit_quad(st, pts_left, NORMAL_LEFT,
		_cols(_front_color(pts_left[0].y, false), _front_color(pts_left[1].y, false),
			_front_color(pts_left[2].y, false), _front_color(pts_left[3].y, false)),
		_uvs_plane_x(pts_left))
	var pts_right := _pts(trf, trf + back, brf + back, brf)
	_emit_quad(st, pts_right, NORMAL_RIGHT,
		_cols(_front_color(pts_right[0].y, false), _front_color(pts_right[1].y, false),
			_front_color(pts_right[2].y, false), _front_color(pts_right[3].y, false)),
		_uvs_plane_x(pts_right))
	var pts_bottom := _pts(blf, brf, brf + back, blf + back)
	_emit_quad(st, pts_bottom, NORMAL_DOWN, _cols_same(
			_front_color(blf.y, false)), _uvs_plane_y(pts_bottom))


## Surface 1: per OPEN cell — back wall at z=-Z_DEPTH, then one wall per
## solid neighbour, emitted from the open side only (a boundary is emitted
## exactly once), spanning z in [-Z_DEPTH, 0]. Normals point INTO the open
## cell and are hardcoded per family.
func _interior_surface(grid, st: SurfaceTool) -> void:
	var W: int = DigGridScript.WIDTH
	var D: int = DigGridScript.DEPTH
	var back := _depth_offset()
	for y in range(D):
		for x in range(W):
			if not grid.is_open(x, y):
				continue
			var tint := interior_color(grid, x, y)
			var cols := _cols_same(tint)
			# back wall (normal +Z: seen from inside the cell)
			var pts_back := _pts(_corner(x, y) + back, _corner(x + 1, y) + back,
				_corner(x + 1, y + 1) + back, _corner(x, y + 1) + back)
			_emit_quad(st, pts_back, NORMAL_FRONT, cols, _uvs_plane_z(pts_back))
			# east neighbour solid -> wall on the shared edge, facing west
			if solid_side(grid, x + 1, y):
				var wt := _corner(x + 1, y)
				var wb := _corner(x + 1, y + 1)
				var pts := _pts(wt + back, wt, wb, wb + back)
				_emit_quad(st, pts, NORMAL_LEFT, cols, _uvs_plane_x(pts))
			# west neighbour solid -> wall facing east (into this cell)
			if solid_side(grid, x - 1, y):
				var wt := _corner(x, y)
				var wb := _corner(x, y + 1)
				var pts := _pts(wt, wt + back, wb + back, wb)
				_emit_quad(st, pts, NORMAL_RIGHT, cols, _uvs_plane_x(pts))
			# south (below) neighbour solid -> floor, facing up into the cell
			if solid_side(grid, x, y + 1):
				var wl := _corner(x, y + 1)
				var wr := _corner(x + 1, y + 1)
				var pts := _pts(wl + back, wr + back, wr, wl)
				_emit_quad(st, pts, NORMAL_UP, cols, _uvs_plane_y(pts))
			# north (above) neighbour solid -> ceiling, facing down. Sky
			# (y < 0) is never solid: row-0 mouths open upward.
			if solid_side(grid, x, y - 1):
				var wl := _corner(x, y)
				var wr := _corner(x + 1, y)
				var pts := _pts(wl, wr, wr + back, wl + back)
				_emit_quad(st, pts, NORMAL_DOWN, cols, _uvs_plane_y(pts))


# --------------------------------------------------------- quad emit ----

static func _pts(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> Array[Vector3]:
	return [a, b, c, d]


static func _cols(a: Color, b: Color, c: Color, d: Color) -> Array[Color]:
	return [a, b, c, d]


static func _cols_same(t: Color) -> Array[Color]:
	return [t, t, t, t]


## One quad = 6 vertices (two triangles, 0-1-2 / 0-2-3 over corners
## TL,TR,BR,BL as seen from the normal side = Godot's clockwise front).
func _emit_quad(st: SurfaceTool, corners: Array[Vector3], normal: Vector3,
		colors: Array[Color], uvs: Array[Vector2]) -> void:
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_normal(normal)
		st.set_color(colors[i])
		st.set_uv(uvs[i])
		st.add_vertex(corners[i])


# ------------------------------------------------------------- uvs ------
# World-space, from the same corner positions the geometry uses: uv =
# (the two varying axes) / SOIL_TILE_M — FLOAT division (int division once
# collapsed every UV to (0,0)).

static func _uvs_plane_z(corners: Array[Vector3]) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for c in corners:
		out.append(Vector2(c.x, c.y) / SOIL_TILE_M)
	return out


static func _uvs_plane_x(corners: Array[Vector3]) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for c in corners:
		out.append(Vector2(c.z, c.y) / SOIL_TILE_M)
	return out


static func _uvs_plane_y(corners: Array[Vector3]) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for c in corners:
		out.append(Vector2(c.x, c.z) / SOIL_TILE_M)
	return out


# ------------------------------------------------------------ colors ----

## Depth darkening down the cut face: 1.0 at row 0, 1.0-SOIL_DEPTH_DARKEN at
## the bottom (interpolated per vertex, so quads shade smoothly).
static func _depth_shade(wy: float) -> float:
	var span: float = float(DigGridScript.DEPTH) * DigGridScript.CELL
	var t: float = clampf(-wy / span, 0.0, 1.0)
	return 1.0 - SOIL_DEPTH_DARKEN * t


## Front-face vertex colour: white (or the cool bedrock strata) scaled by
## the depth shade. Alpha stays 1 — the tint is RGB-only.
static func _front_color(wy: float, bedrock: bool) -> Color:
	var shade := _depth_shade(wy)
	var base := COL_BEDROCK_TINT if bedrock else Color(1.0, 1.0, 1.0, 1.0)
	return Color(base.r * shade, base.g * shade, base.b * shade, 1.0)


# --------------------------------------------------------- materials ----
# The proven XIII recipe (world_controller.gd soil terrain): Blender-baked
# soil + DIFFUSE_TOON bands + anisotropic filter + vertex-color albedo, rim
# OFF (rim catches grazing light on edge-on walls and reads as pale slivers).

static func face_material() -> StandardMaterial3D:
	return _soil_material(FACE_ALBEDO, false)


## Chambers glow faintly from within (emission); tunnels stay dim because
## their vertex tint darkens the albedo.
static func interior_material() -> StandardMaterial3D:
	return _soil_material(INTERIOR_ALBEDO, true)


static func _soil_material(albedo: Color, glow: bool) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	# Plain res:// + Image.load_from_file: pck-aware. NEVER globalize_path —
	# in an export the bake lives in the pck, not beside the exe (named bug).
	var soil := Image.load_from_file(SOIL_BAKE)
	if soil != null:
		soil.generate_mipmaps()
		mat.albedo_texture = ImageTexture.create_from_image(soil)
	else:
		push_warning("SoilVolumeBuilder: missing soil bake " + SOIL_BAKE)
	mat.albedo_color = albedo
	mat.vertex_color_use_as_albedo = true
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	mat.roughness = 1.0
	mat.rim_enabled = false
	if glow:
		mat.emission_enabled = true
		mat.emission = INTERIOR_EMISSION
		mat.emission_energy_multiplier = EMISSION_ENERGY
	return mat
