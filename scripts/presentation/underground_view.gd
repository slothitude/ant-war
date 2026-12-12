class_name UndergroundView
extends Node3D

## UNDERGROUND VIEW — XIII-style renderer for the 2.5D soil cross-section
## (OWNER DIRECTIVE, docs/GAME_DESIGN.md 3.1: side-view cutaway, SimAnt-style).
##
## Draw strategy — the carve-driven SOIL VOLUME (spec:
## docs/superpowers/specs/2026-12-12-soil-diorama-design.md, "Pandemonium
## diorama block" + "Fallout Shelter vault"):
##   - ONE MeshInstance3D ("SoilVolume") carries the SoilVolumeBuilder mesh:
##     a solid soil block whose carved voids are real geometry. Surface 0 is
##     the cut face (one quad per solid cell, cap-swell strips riding row 0,
##     the left/right/bottom frame); surface 1 is the vault interior (per
##     open cell: a deep back wall + walls toward solid neighbours, bright
##     CHAMBER_TINT for rooms, dim grey for 1-cell tunnels). The pixel-tile
##     MultiMeshes, SkyBand and CaveBackdrop are retired — the block's own
##     depth IS the backdrop.
##   - Two MultiMeshes still ride the surface line: grass tufts (scaled away
##     where row 0 is carved) and the spoil mounds.
##   - Ink: tunnels are outlined by ONE merged black mesh built from every
##     open/solid boundary edge (the underground loop the tiles used to
##     skip), the turf line and cap tops, plus a cutaway frame on the
##     left/right/bottom cut faces. The ink rides the TILTED cut face
##     (SoilVolumeBuilder.face_point — the same Pandemonium bend as the
##     mesh) lifted INK_Z 0.02 toward the camera, so it hugs the bent slice.
##   - Rebuild = full mesh swap per dirty tick (take_dirty() already batches
##     a tick's carves; ~3k quads ≈ low-single-digit ms).
##   - Vault dressing: Kenney Modular Cave Kit furniture on the carved
##     regions (VaultDressing — floors/gates/ladders/trims, warm tinted),
##     rebuilt with the soil per dirty tick.
##   - Side-profile ants: presentation props (NOT the sim's AntVisuals) —
##     3 dark spheres + 6 stub legs on one camera-facing plane, marching
##     back/forth along carved horizontal runs with a leg bob (tunnel runs
##     ride the bent floor line via the same mapping).
##
## Usage:
##   var view := UndergroundView.new(); add_child(view)
##   view.setup(grid)          # builds the whole cutaway
##   grid.carve(x, y); view.update_cell(x, y)   # or view.rebuild_dirty()

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")
const SoilVolumeBuilderScript := preload(
	"res://scripts/presentation/soil_volume_builder.gd")
const VaultDressingScript := preload(
	"res://scripts/presentation/vault_dressing.gd")

const INK_Z := 0.02       # ink hugs the soil face plane — the diorama block
                          # spans z <= 0, so nothing pokes toward the camera
                          # (+Z side: the camera looks from +Z toward -Z,
                          # so +X reads right and the cutaway is not mirrored)
const INK_T := 0.09       # ink line weight (m)
const FRAME_LIFT := 0.25  # cutaway frame stubs rise this far above the line
const GRASS_H := 0.32     # turf strip thickness (m)
const ANT_SPEED := 1.4    # m/s along a tunnel
const ANT_BOB_HZ := 7.0   # leg swing frequency
const ANT_BOB_AMP := 0.45 # leg swing amplitude (rad)
const ANT_SCALE := 1.1

# Palette (XIII: bright toon surface over moody earth + black ink). The soil,
# bedrock and interior tints live in SoilVolumeBuilder now — they are baked
# into the volume mesh as vertex colors.
const COL_GRASS := Color(0.26, 0.46, 0.14)
const COL_MOUND := Color(0.42, 0.29, 0.16)
const COL_SKY_DEEP := Color(0.52, 0.71, 0.87)
const COL_INK := Color(0.055, 0.04, 0.04)
const COL_ANT := Color(0.72, 0.45, 0.18)
const COL_TRUNK := Color(0.40, 0.28, 0.16)
const COL_CANOPY := Color(0.24, 0.42, 0.16)

var grid  # DigGrid — untyped so this runs before the global class cache knows DigGrid

# The soil diorama block: ONE MeshInstance3D carrying the SoilVolumeBuilder
# mesh (surface 0 = cut face, surface 1 = vault interiors). Rebuilds swap the
# whole mesh per dirty tick.
var _soil_builder  # SoilVolumeBuilder — untyped (class-cache ordering law)
var _soil_mi: MeshInstance3D
var _face_mat: StandardMaterial3D
var _interior_mat: StandardMaterial3D
var _grass_mm: MultiMesh
var _mound_mm: MultiMesh
var _ink_mi: MeshInstance3D
var _vault_root: Node3D
var _ants_root: Node3D
var _ant_rigs: Array = []
var _noise := FastNoiseLite.new()

var _ant_body_mesh: SphereMesh
var _ant_leg_mesh: CylinderMesh
var _ant_material: StandardMaterial3D


func _ready() -> void:
	_noise.seed = 20261212
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.55   # canopy-blob mottling (soil tints live in the builder)


# ------------------------------------------------------------- build ----

## Build the whole cutaway from `dig_grid`. Call once, before ants.
func setup(dig_grid) -> void:
	grid = dig_grid
	var W: int = DigGridScript.WIDTH
	var C: float = DigGridScript.CELL

	_build_environment_and_light()
	_soil_builder = SoilVolumeBuilderScript.new()
	_rebuild_soil()
	_build_grass_multimesh(W, C)
	_build_mound_multimesh(W, C)
	_build_surface_props(W, C)
	_rebuild_ink()
	_rebuild_vault()

	_ants_root = Node3D.new()
	_ants_root.name = "DemoAnts"
	add_child(_ants_root)


# ------------------------------------------------- the soil block -------

## Build/swap the soil volume mesh: surface 0 (cut face) + surface 1 (vault
## interiors) with their override materials. Full rebuild is the accepted
## pattern — take_dirty() batches a tick's carves and the ink mesh already
## rebuilds whole.
func _rebuild_soil() -> void:
	if _soil_mi == null:
		_soil_mi = MeshInstance3D.new()
		_soil_mi.name = "SoilVolume"
		add_child(_soil_mi)
		if _face_mat == null:
			_face_mat = SoilVolumeBuilderScript.face_material()
			_interior_mat = SoilVolumeBuilderScript.interior_material()
	_soil_mi.mesh = _soil_builder.build(grid)
	# Overrides bind AFTER the mesh exists: the override array is sized by
	# surface count, so setting them before the first mesh is silently
	# dropped ("Index p_surface = 0 is out of bounds" — named past bug).
	_soil_mi.set_surface_override_material(0, _face_mat)
	_soil_mi.set_surface_override_material(1, _interior_mat)


# --------------------------------------------- surface line (h of x) ----

## Cap height of column x (whole cells worth of swell above row 0). A column
## whose row 0 is dug out loses its turf cap — the mouth opens to the sky.
## The law lives in SoilVolumeBuilder (the cap strips inside the mesh use
## the same function, so grass tufts and soil agree to the millimetre).
func _cap_h(x: int) -> float:
	if grid == null:
		return 0.0
	return _soil_builder.cap_height(grid, x)


## World Y of the walkable ground at world x (stepped, per column).
func _cap_top_y(wx: float) -> float:
	var col: int = clampi(int(wx / DigGridScript.CELL), 0, DigGridScript.WIDTH - 1)
	return _cap_h(col) * DigGridScript.CELL


## Cheap refresh after digging: the soil block rebuilds whole (carves flip
## faces, walls and interiors across the whole boundary), then grass/mound
## heights and the ink.
func rebuild_dirty() -> void:
	if grid == null:
		return
	var dirty: Array[Vector2i] = grid.take_dirty()
	if dirty.is_empty():
		return
	var cols := {}
	for c in dirty:
		cols[c.x] = true
	_rebuild_soil()
	for x in cols.keys():
		_update_grass_column(x)
	_refresh_mounds()
	_rebuild_ink()
	_rebuild_vault()


## Per-call refresh of one cell after grid.carve(x, y).
func update_cell(x: int, y: int) -> void:
	if grid == null:
		return
	_rebuild_soil()
	_update_grass_column(x)
	_refresh_mounds()
	_rebuild_ink()
	_rebuild_vault()


## Re-dress the vault: the dressing derives from carve geometry only, so any
## carve changes the plan. Rebuilding = free the root and re-place (the kit
## templates are cached by NatureLoader, so this is cheap instantiation).
func _rebuild_vault() -> void:
	if _vault_root != null:
		_vault_root.free()
		_vault_root = null
	if grid == null:
		return
	_vault_root = VaultDressingScript.dress(grid, self)


func _update_grass_column(x: int) -> void:
	_grass_mm.set_instance_transform(x, _grass_transform(x))


func _refresh_mounds() -> void:
	var W: int = DigGridScript.WIDTH
	for x in range(W):
		_mound_mm.set_instance_transform(x, _mound_transform(x))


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
## faces that touch solid earth — that is the surface line, every tunnel
## wall and recess opening in one merged mesh — plus the cutaway frame on
## the grid's cut faces. The ink rides the TILTED cut face through
## SoilVolumeBuilder.face_point (one mapping, one Pandemonium bend), lifted
## INK_Z toward the camera; the block still spans z <= 0, so nothing pokes
## toward the perspective camera.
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
	var ht := INK_T * 0.5 / C      # ink half-weight, in cells
	var lift := FRAME_LIFT / C
	# TURF LINE. The sky row inks the FLAT surface line where no turf cap
	# rides above it (grid line 0 is in the vertical band — z stays 0).
	for x in range(W):
		if grid.is_open(x, 0):
			continue
		if _cap_h(x) > 0.05:
			continue
		_ink_face_quad(st, [_fp(x, -ht), _fp(x + 1, -ht),
			_fp(x + 1, ht), _fp(x, ht)])
	# UNDERGROUND BOUNDARIES. Every open grid cell inks its edges that touch
	# solid earth — every tunnel silhouette and recess opening ring in the
	# same merged mesh (the tile lips used to carry these; tiles retired).
	# Sky (y < 0) is never solid, so row-0 mouths open upward uninked.
	for y in range(D):
		for x in range(W):
			if not grid.is_open(x, y):
				continue
			if _solid(x + 1, y):
				_ink_face_quad(st, [_fp(x + 1 - ht, y), _fp(x + 1 + ht, y),
					_fp(x + 1 + ht, y + 1), _fp(x + 1 - ht, y + 1)])
			if _solid(x - 1, y):
				_ink_face_quad(st, [_fp(x - ht, y), _fp(x + ht, y),
					_fp(x + ht, y + 1), _fp(x - ht, y + 1)])
			if _solid(x, y + 1):
				_ink_face_quad(st, [_fp(x, y + 1 - ht), _fp(x + 1, y + 1 - ht),
					_fp(x + 1, y + 1 + ht), _fp(x, y + 1 + ht)])
			if _solid(x, y - 1):
				_ink_face_quad(st, [_fp(x, y - ht), _fp(x + 1, y - ht),
					_fp(x + 1, y + ht), _fp(x, y + ht)])
	# Undulating surface line: ink rides the cap tops, stepping where the
	# swell changes (including the drop into a dug-open mouth). The cap band
	# is vertical (grid line 0 is above TILT_START_ROW), so the swell is a
	# pure +y lift on the flat face.
	for x in range(W):
		var h := _cap_h(x)
		if h <= 0.05:
			continue
		var swell := Vector3(0, h * C, 0)
		_ink_face_quad(st, [_fp(x, -ht) + swell, _fp(x + 1, -ht) + swell,
			_fp(x + 1, ht) + swell, _fp(x, ht) + swell])
		var hn: float = _cap_h(x + 1) if x + 1 < W else 0.0
		if absf(hn - h) > 0.05:
			var swell_n := Vector3(0, hn * C, 0)
			_ink_face_quad(st, [_fp(x + 1 - ht, 0) + swell,
				_fp(x + 1 + ht, 0) + swell,
				_fp(x + 1 + ht, 0) + swell_n,
				_fp(x + 1 - ht, 0) + swell_n])
	# Cutaway frame: the left/right/bottom CUT faces of the block, riding
	# the bend band by band. (The top edge is the living surface line,
	# already inked above; the stubs rise FRAME_LIFT into the sky band.)
	for gy in range(D):
		_ink_face_quad(st, [_fp(-ht, gy), _fp(ht, gy),
			_fp(ht, gy + 1), _fp(-ht, gy + 1)])                         # left cut
		_ink_face_quad(st, [_fp(W - ht, gy), _fp(W + ht, gy),
			_fp(W + ht, gy + 1), _fp(W - ht, gy + 1)])                  # right cut
	_ink_face_quad(st, [_fp(-ht, -lift), _fp(ht, -lift),
		_fp(ht, 0), _fp(-ht, 0)])                                       # left stub
	_ink_face_quad(st, [_fp(W - ht, -lift), _fp(W + ht, -lift),
		_fp(W + ht, 0), _fp(W - ht, 0)])                                # right stub
	_ink_face_quad(st, [_fp(-ht, D - ht), _fp(W + ht, D - ht),
		_fp(W + ht, D + ht), _fp(-ht, D + ht)])                         # bottom cut
	_ink_mi.mesh = st.commit()


## Point on the tilted cut face at grid-corner coordinates (gx, gy in cells;
## fractional allowed), lifted INK_Z toward the camera — the ink follows the
## same Pandemonium bend as the soil mesh (one mapping, one bend).
func _fp(gxf: float, gyf: float) -> Vector3:
	return SoilVolumeBuilderScript.face_point(gxf, gyf) + Vector3(0, 0, INK_Z)


## One ink quad from four absolute face points (6 vertices; the ink material
## is unshaded with cull disabled, so winding is free).
func _ink_face_quad(st: SurfaceTool, p: Array) -> void:
	for k in [0, 1, 2, 0, 2, 3]:
		st.add_vertex(p[k])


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
		# Ride the tilted floor line: world x is true across the bend, the
		# y/z of the run's floor band come from the one mapping.
		var floor_p: Vector3 = SoilVolumeBuilderScript.face_point(
			float(run["x0"]) + 0.5, float(run["y"]) + 1.0)
		_spawn_ant_walker(run["x0"] * C + 0.45, (run["x1"] + 1) * C - 0.45,
			floor_p.y, i, false, floor_p.z)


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
		on_surface: bool, floor_z := 0.0) -> void:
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

	root.position = Vector3(lerpf(x_min, x_max, 0.5), floor_y, floor_z)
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
