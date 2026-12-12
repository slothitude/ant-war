extends Node
class_name WorldController

## World Controller — Terrain, lighting, environment management
## Part of the WORLD system
## Coordinates simulation and presentation
##
## 12-12: 2.5D CUTOVER (owner directive, design §3.1.1) — when CUTAWAY is
## true the world IS the cutaway: DigGrid + UndergroundView stage, side-on
## CutawayCamera, sim plane reinterpreted (sim z≈0 = the surface line).
## The old top-down path stays reachable by flipping the flag.
##
## 12-12 FINAL CANON (spec §8, lane SURFACE-3D): TWO MODES in one
## executable. SURFACE_3D boots BOTH stages — ABOVE GROUND the TRUE 3D
## RA2-style war on the real terrain (SurfaceStage: heightfield, scatter,
## fauna, RTS camera); BELOW GROUND the 2.5D cutaway vault, repositioned
## BELOW the terrain (CUTAWAY_BURY) as the buried base you descend into.
## THE JOIN is the sim's own encoding: sim z≈0 = the surface line, sim
## z<0 = depth. THE PER-ANT MODE SPLIT (SURFACE_Z_EPS): sim z > −0.2 → the
## ant renders ON THE TERRAIN (world x = sim x + CUTAWAY_X_OFF — the same
## frame the vault's grid uses, so nest mouths sit under their mounds —
## with terrain height under the RTS camera); sim z ≤ −0.2 → the ant
## renders INSIDE the buried block (depth maps DOWN below the bury
## offset). ALL projections funnel through _project_ant_position so ants,
## the selection ring, food markers and tracers can never drift apart.

const SURFACE_3D := true
const CUTAWAY := true
const CUTAWAY_VIEW_Z := 1.2      # ants float just in front of the soil faces
const CUTAWAY_X_OFF := 32.0      # sim x∈[-32,32] maps to grid x∈[0,64]

# The bury law (hybrid boot): the whole cutaway stage is one Node3D whose
# internals build from cell_to_world LOCALS (verified — no global coords),
# so positioning the node buries everything inside it. x/z stay 0 so the
# vault's grid frame (world x 0..64) sits directly under its own strip of
# terrain: sim x → world x = sim x + CUTAWAY_X_OFF in BOTH modes.
# y −40 clears the terrain height range (roughly −3.5..+4.5) by ~35 m.
const CUTAWAY_BURY := Vector3(0.0, -40.0, 0.0)

# The per-ant mode split: sim z above this line = surface (terrain view
# under the RTS camera), at/below it = underground (the buried vault).
const SURFACE_Z_EPS := -0.2

# Boot spawn bands (hybrid law): the war starts above ground — loose ants
# and seed food spawn within the surface band so every opening entity is
# visible on the terrain. Nest mouths are the transitions downward.
const SURFACE_SPAWN_Z := Vector2(-0.15, 0.15)

# Hybrid colony mounds ride the TERRAIN at the nest columns (the pure-
# cutaway mounds ride the buried turf line instead — YARD dressing).
const SURFACE_MOUND_Z := 0.0

# G toggle + selection-follow camera law (hybrid boot): the RTS camera
# boots CURRENT (the surface war); G swaps surface↔underground, and
# selecting an ant whose mode differs from the current view follows it.
const SURFACE_TO_UG := true

# The extracted surface builder (spec §8): the old top-down else-branch
# lives in scripts/presentation/surface_stage.gd; these call sites stay
# thin delegates. Preload (not the global class name) per the class-cache
# ordering law.
const SurfaceStageScript := preload("res://scripts/presentation/surface_stage.gd")

# --- Surface diorama (spec 2026-12-12 §5, lane YARD) -------------------------
const DIORAMA_FRONT_Z := 0.6        # grass strip's nearest edge (camera side of the face plane)
const DIORAMA_BACK_DEPTH := -16.0   # back edge z (signed; spec: "back edge at z ≈ -16")
const DIORAMA_ROWS := 8             # depth segments front → back
const DIORAMA_BACK_DROP := 0.4      # back edge relaxes this far below the front line
const DIORAMA_BACK_NOISE := 0.18    # light noise on the relaxed back line (m)
const DIORAMA_UV_SCALE := 2.0       # soil bake repeats every 2 m across the grass strip
const DIORAMA_X_MARGIN := 2.0       # keep props/plane off the very edges of x∈[0,64]
const GRASS_ALBEDO := Color(0.42, 0.52, 0.30)   # soil bake, green-shifted

# Prop bands (z in metres behind the face plane; heights in metres).
const DIORAMA_NEAR_Z := Vector2(-1.6, -4.0)
const DIORAMA_MID_Z := Vector2(-4.0, -9.0)
const DIORAMA_FAR_Z := Vector2(-9.0, -15.0)
const DIORAMA_NEAR_COUNT := 24
const DIORAMA_MID_COUNT := 20
const DIORAMA_FAR_COUNT := 16       # 60 total — spec budget 40–70
const DIORAMA_NEAR_H := Vector2(0.25, 1.2)   # nothing tall up front
const DIORAMA_MID_H := Vector2(0.8, 2.4)
const DIORAMA_FAR_H := Vector2(4.0, 8.0)
const DIORAMA_MID_DEAD_TREE_H := 4.0
const DIORAMA_MID_DEAD_TREE_SCALE := Vector2(0.5, 0.7)  # spec: dead trees ride 0.5–0.7 of base
const DIORAMA_COLONY_CLEAR := 4.0   # metres either side of a nest mouth kept clear (sightlines)
const DIORAMA_PROP_LAYER := 0       # colliders off: diorama props never enter the pick

# Colony mounds (spec §5) — squashed spoil lumps on the grass plane.
const MOUND_PLAYER_COL := 20
const MOUND_ENEMY_COL := 44
const MOUND_Z := -1.2
const MOUND_R := 1.6
const MOUND_H := 0.55
const MOUND_ALBEDO := Color(0.42, 0.29, 0.16)  # = UndergroundView's spoil colour

# Food markers (spec §5: foraging must read on the ant plane).
const FOOD_Z := CUTAWAY_VIEW_Z
const FOOD_REFRESH_SEC := 1.0
const FOOD_MARKER_R := 0.26
const FOOD_MARKER_ALBEDO := Color(0.85, 0.62, 0.25)

# Projectile tracers (owner directive 12-12: ANTS ARE TANKS — soldier shots
# must read on the ant plane). Pool pattern = the food markers above; the
# capsule is Y-aligned, so _dir_basis points its Y along the shot direction.
const TRACER_LENGTH := 0.5
const TRACER_RADIUS := 0.05
const TRACER_COLOR := Color(0.95, 0.78, 0.25)

# Fauna re-band (fauna_field.gd's Z bounds are file consts, not injectable —
# the cutaway pass narrows the instances here instead). Stored (min, max)
# because it feeds clampf; the prop bands above stay (near_z, far_z).
const DIORAMA_FAUNA_Z := Vector2(-14.0, -2.0)

@export var terrain_size: Vector2i = Vector2i(200, 200)
@export var terrain_resolution: int = 512
@export var seed: int = 1337
@export var initial_ant_count: int = 40

var terrain_mesh: MeshInstance3D
var directional_light: DirectionalLight3D
var environment: WorldEnvironment
var ground_collision: StaticBody3D
var simulation: AntSimulation
var ant_container: Node3D
var camera_pivot: Node3D
var rts_camera: RTSCamera

var heightmap: Array[float] = []
var noise: FastNoiseLite
var ant_visuals: Dictionary = {}
var ant_scene: PackedScene
var selection_ring: MeshInstance3D

# Cutaway mode (2.5D)
var dig_grid  # DigGrid — untyped like UndergroundView (class cache ordering)
var cutaway  # UndergroundView
var cut_cam: CutawayCamera
var cut_picker: StaticBody3D
var _dig_script  # loaded dig_grid.gd — CELL/WIDTH/DEPTH consts (see _setup_cutaway)
var _svb_script  # SoilVolumeBuilder script — the bent-slice mapping (tilt law)

# Surface diorama (lane YARD, spec §5)
var _diorama_root: Node3D
var _diorama_noise := FastNoiseLite.new()
var _food_markers: Dictionary = {}   # FoodSource id -> MeshInstance3D
var _food_marker_mesh: SphereMesh
var _food_t := FOOD_REFRESH_SEC      # fire the first marker sync immediately

# Projectile tracers: sim projectile instance id -> pooled MeshInstance3D
# (pool pattern = _food_markers), plus last sim positions for the direction
# fallback when a projectile carries no velocity field.
var _tracers: Dictionary = {}
var _tracer_last: Dictionary = {}
var _tracer_mesh: CapsuleMesh
var _tracer_root: Node3D

# Match flow (jam slice): title gate + victory/defeat referee overlay
var game_over := false
var title_shown := false
var _result_panel: Panel

# NN Simulator (spec 2026-12-12 §5, jam centerpiece, lane SCOPE): TAB over
# the current selection opens the brain view (layer 22 — below the intro
# comic 25, above the title gate 20).
var nn_scope  # NNScope — untyped like cutaway/dig_grid (class-cache ordering law)

func _initialize() -> void:
    # Get node references (set by bootstrap)
    if not terrain_mesh:
        var found = get_node_or_null("TerrainMesh")
        if found:
            terrain_mesh = found  # GSCL fix 12-11: bootstrap injects this; never clobber with a failed lookup
    if not directional_light:
        var found_light = get_node_or_null("DirectionalLight")
        if found_light:
            directional_light = found_light
    if not directional_light:
        directional_light = DirectionalLight3D.new()
        directional_light.name = "DirectionalLight"
        add_child(directional_light)
    if not environment:
        environment = get_node_or_null("WorldEnvironment")
    if not ground_collision:
        ground_collision = get_node_or_null("GroundCollision")
    if not simulation:
        simulation = get_node_or_null("Simulation")
    if not ant_container:
        ant_container = get_node_or_null("AntContainer")
    if not camera_pivot:
        camera_pivot = get_node_or_null("CameraPivot")
    if not rts_camera:
        rts_camera = get_node_or_null("RTSCamera")
    
    noise = FastNoiseLite.new()
    noise.seed = seed
    noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
    noise.frequency = 0.02
    noise.fractal_type = FastNoiseLite.FRACTAL_FBM
    noise.fractal_octaves = 4
    noise.fractal_lacunarity = 2.0
    noise.fractal_gain = 0.5
    
    if SURFACE_3D:
        # FINAL CANON (spec §8): both stages in one executable.
        _boot_hybrid()
    elif CUTAWAY:
        _setup_cutaway()
    else:
        _generate_terrain()
        _scatter_nature()
        _add_terrain_fauna()
        _setup_lighting()
        _setup_environment()
    _load_ant_scene()
    # GSCL fix 12-11: connect BEFORE spawning — ants spawned before the
    # signals existed produced zero visual nodes.
    _connect_signals()
    _spawn_initial_ants()
    _setup_camera_bounds()

    # SelectionRing is a Bootstrap sibling (GSCL fix 12-11: "../" — it is
    # not a child of WorldController, the old lookup never found it)
    selection_ring = get_node_or_null("../SelectionRing") as MeshInstance3D
    if selection_ring:
        selection_ring.material_override = _create_selection_ring_material()
        selection_ring.scale = Vector3.ONE * 2.0
        selection_ring.visible = false
    _setup_drag_band()
    _setup_intro()

## Intro movie (owner directive 12-12: the comic IS the game — an in-engine
## camera director over the live diorama) plays first; the title gate comes
## up when it finishes or is skipped. The director drives cut_cam through
## its shot list and restores the default framing on handoff. If the intro
## script ever fails to load, fall straight through to the title.
func _setup_intro() -> void:
    var intro_script: Script = load("res://scripts/presentation/intro_panels.gd")
    if intro_script == null:
        _setup_title()
        return
    var intro = intro_script.new()
    intro.setup(cut_cam, Vector3(cut_cam.focus_x, cut_cam.focus_y,
            cut_cam.target_dist))
    intro.finished.connect(_setup_title)
    add_child(intro)

func _load_ant_scene() -> void:
    ant_scene = preload("res://scenes/ant.tscn")

func _connect_signals() -> void:
    simulation.ant_spawned.connect(_on_ant_spawned)
    simulation.ant_died.connect(_on_ant_died)
    simulation.ant_moved.connect(_on_ant_moved)
    simulation.ant_task_changed.connect(_on_ant_task_changed)

func _setup_camera_bounds() -> void:
    rts_camera.set_bounds(Rect2(-terrain_size.x / 2.0, -terrain_size.y / 2.0, terrain_size.x, terrain_size.y))
    # Hybrid boot: the colony strip occupies world x 0..64 (sim x + 32), so
    # the opening RTS view centres on it; the legacy boot centres on origin.
    rts_camera.focus_on(Vector3(CUTAWAY_X_OFF if SURFACE_3D else 0.0, 0.0, 0.0), true)

# ------------------------------------------------- hybrid boot (spec §8) --

## SURFACE_3D boot: the surface war (old top-down stage, RTS camera current)
## PLUS the cutaway vault buried below the terrain, under ONE lighting rig.
func _boot_hybrid() -> void:
    _generate_terrain()
    _scatter_nature()
    _add_terrain_fauna()
    _setup_cutaway()          # buried cutaway + strip of its stage rig
    _setup_single_rig()       # ONE env + ONE sun + ONE fill for both stages
    _build_surface_dressing() # terrain mounds + world-space marker/tracer roots

## Extracted surface-stage pieces (scripts/presentation/surface_stage.gd).
func _add_terrain_fauna() -> void:
    SurfaceStageScript.add_terrain_fauna(self)

## The single-rig law: the hybrid scene's only environment + sun + fill.
func _setup_single_rig() -> void:
    SurfaceStageScript.setup_single_rig(self)

## ONE-RIG LAW cleanup: the buried UndergroundView built its own env + sun
## (pure-cutaway exclusivity); in hybrid mode the single rig replaces them,
## so the stage's private lights are retired here.
func _strip_stage_rig(stage: Node) -> void:
    for child in stage.get_children():
        if child is WorldEnvironment or child is DirectionalLight3D:
            child.queue_free()

## Hybrid surface dressing: the YARD lane's grass plane / prop bands /
## diorama fauna are retired here (they dressed the cutaway's turf line for
## the side camera; the terrain + scatter dress the real surface now). What
## remains: the two colony mounds ON THE TERRAIN at the nest columns, plus
## the world-space roots the food markers and tracers hang from.
func _build_surface_dressing() -> void:
    if not SURFACE_3D:
        return
    if _diorama_root == null:
        _diorama_root = Node3D.new()
        _diorama_root.name = "SurfaceDressing"
        add_child(_diorama_root)
    _tracer_root = _diorama_root
    _build_terrain_mound(MOUND_PLAYER_COL, "ColonyMoundPlayer")
    _build_terrain_mound(MOUND_ENEMY_COL, "ColonyMoundEnemy")

## A colony mound on the TERRAIN at the nest column. Grid col → world x is
## the join's shared frame: col * CELL + CUTAWAY_BURY.x (= sim x + 32), so
## each mound sits directly ABOVE its buried nest mouth.
func _build_terrain_mound(col: int, mound_name: String) -> void:
    var cell: float = _dig_script.CELL
    var x: float = col * cell + CUTAWAY_BURY.x
    var mi := _mound_mesh_instance(mound_name)
    _diorama_root.add_child(mi)
    mi.position = Vector3(x, get_height_at(Vector3(x, 0.0, SURFACE_MOUND_Z)),
        SURFACE_MOUND_Z)

## Shared mound geometry (same blob law as _build_one_mound: unit sphere
## squashed by MOUND_R/MOUND_H, spoil albedo, ink outline).
func _mound_mesh_instance(mound_name: String) -> MeshInstance3D:
    var mi := MeshInstance3D.new()
    mi.name = mound_name
    var sm := SphereMesh.new()
    sm.radius = 1.0
    sm.height = 2.0
    sm.radial_segments = 20
    sm.rings = 10
    mi.mesh = sm
    mi.material_override = _flat_toon_material(MOUND_ALBEDO)
    NatureLoader.add_outline(mi, 0.02)
    return mi

func _generate_terrain() -> void:
    SurfaceStageScript.generate_terrain(self)

func _setup_lighting() -> void:
    SurfaceStageScript.setup_lighting(self)

func _setup_environment() -> void:
    SurfaceStageScript.setup_environment(self)

func _scatter_nature() -> void:
    SurfaceStageScript.scatter_nature(self)

func _setup_cutaway() -> void:
    # The world IS the cutaway (§3.1.1). DigGrid is the soil authority;
    # UndergroundView renders it; the RTS orbit rig is retired for the
    # side-on CutawayCamera. A picking box stands in for terrain rays.
    var DigGridScript := load("res://scripts/simulation/dig_grid.gd")
    var UndergroundViewScript := load(
        "res://scripts/presentation/underground_view.gd")
    dig_grid = DigGridScript.new()
    _dig_script = DigGridScript   # kept for CELL/WIDTH consts in the diorama
    _svb_script = load("res://scripts/presentation/soil_volume_builder.gd")

    # DIG ORDERS (slice SLICE-B): the sim reaches the world's grid by
    # injection — dig execution lives in the sim, the grid (and its boot
    # nests) stay world-side. Headless law: no attach, no digging.
    if simulation != null:
        simulation.attach_dig_grid(dig_grid)

    # Player nest: entrance shaft near the left third + brood/granary
    # chambers, per the design (colony spreads downward).
    var nest_col := 20
    dig_grid.dig_line(nest_col, 0, nest_col, 4)
    dig_grid.chamber(nest_col - 5, 4, 8, 3)    # granary hall
    dig_grid.chamber(nest_col + 2, 6, 6, 3)    # brood chambers
    dig_grid.dig_line(nest_col + 5, 4, nest_col + 12, 4)
    dig_grid.chamber(nest_col + 12, 3, 5, 3)   # deep nursery

    # Enemy nest, right third (grid col 44 = sim x +12): the AI colony digs
    # in at match start; its will (ColonyAI) is attached after spawn below.
    var foe_col := 44
    dig_grid.dig_line(foe_col, 0, foe_col, 4)
    dig_grid.chamber(foe_col - 4, 4, 8, 3)
    dig_grid.chamber(foe_col + 2, 6, 5, 3)

    cutaway = UndergroundViewScript.new()
    cutaway.name = "Cutaway"
    add_child(cutaway)
    cutaway.setup(dig_grid)

    if SURFACE_3D:
        # THE BURY LAW (hybrid boot, spec §8): the whole cutaway stage is
        # one Node3D and everything inside builds from cell_to_world LOCALS
        # (ink, grass/mound multimeshes, soil faces, props — verified), so
        # positioning the node buries the entire vault without touching its
        # internals. x/z stay 0 → the vault's grid frame (world x 0..64)
        # sits directly under its own strip of terrain; y −40 clears the
        # terrain height range by ~35 m.
        cutaway.position = CUTAWAY_BURY
        # ONE-RIG LAW: the stage's private env + sun retire; the single
        # hybrid rig (SurfaceStage.setup_single_rig) replaces them.
        _strip_stage_rig(cutaway)
    # Picking box: rays from the side camera hit this instead of terrain.
    # Buried with the stage in hybrid mode (same +CUTAWAY_BURY shift).
    cut_picker = StaticBody3D.new()
    cut_picker.name = "CutPicker"
    var shape := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = Vector3(64.0, 38.0, 2.0)
    shape.shape = box
    cut_picker.add_child(shape)
    cut_picker.position = Vector3(32.0, -15.0, 0.0) + CUTAWAY_BURY
    add_child(cut_picker)

    if SURFACE_3D:
        # CAMERA RULES (hybrid): the RTS rig stays alive and boots CURRENT
        # (the surface war); the side-on camera rides INSIDE the buried
        # block, so its cutaway-space rig coords (focus/dist) keep meaning
        # what they always did — world = bury + local.
        cut_cam = CutawayCamera.new()
        cut_cam.name = "CutawayCamera"
        cutaway.add_child(cut_cam)
        if rts_camera:
            rts_camera.make_current()
    else:
        # Retire the orbit rig; the side-on ortho camera takes the viewport.
        if rts_camera:
            rts_camera.process_mode = Node.PROCESS_MODE_DISABLED
            var pivot := rts_camera.get_parent()
            if pivot and pivot != self:
                pivot.process_mode = Node.PROCESS_MODE_DISABLED
        cut_cam = CutawayCamera.new()
        cut_cam.name = "CutawayCamera"
        add_child(cut_cam)
        cut_cam.make_current()

        # Spec §5 retired list: the controller's own sun is a "third light"
        # in pure-cutaway mode — UndergroundView owns env + lights, so the
        # injected DirectionalLight goes dark here (hybrid keeps it: it IS
        # the single rig's sun).
        if directional_light:
            directional_light.visible = false

        # Dress the surface diorama: grass strip, prop bands, mounds, food
        # markers, fauna (all cutaway-only; the hybrid dressing is
        # _build_surface_dressing in the boot order instead).
        _build_diorama_surface()

    # NN Simulator (spec §5, lane SCOPE): created with the cutaway stage; it
    # reads the live selection through the controller's own _get_selected_ants,
    # so its TAB toggle can only ever open over a real selection.
    var scope_script: Script = load("res://scripts/presentation/nn_scope.gd")
    if scope_script:
        nn_scope = scope_script.new()
        nn_scope.selection_provider = Callable(self, "_get_selected_ants")
        add_child(nn_scope)

func cutaway_surface_y(sim_x: float) -> float:
    # Sim x → grid column → the walkable surface top (visual height).
    return cutaway._cap_top_y(sim_x + CUTAWAY_X_OFF)

# ---------------------------------------------------- surface diorama ----
# Spec 2026-12-12 §5/§6 (lane YARD). Everything here is cutaway-only: the
# top-down path keeps _generate_terrain + _scatter_nature + its own env.

func _build_diorama_surface() -> void:
    if not CUTAWAY or cutaway == null:
        return
    # Same noise recipe as underground_view._noise (its _ready) so the
    # duplicated swell formula below samples identically.
    _diorama_noise.seed = 20261212
    _diorama_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
    _diorama_noise.frequency = 0.55
    _diorama_root = Node3D.new()
    _diorama_root.name = "DioramaSurface"
    add_child(_diorama_root)
    _tracer_root = _diorama_root   # tracers ride the same plane as the markers
    _build_grass_plane()
    _scatter_diorama_props()
    _build_colony_mounds()
    _add_diorama_fauna()
    # _food_t starts at FOOD_REFRESH_SEC so the first _process tick syncs
    # the opening food sources without waiting a second.

## DUPLICATED surface line. Authority: SoilVolumeBuilder.terrain_h /
## .cap_height (soil_volume_builder.gd — the view's _cap_h delegates there).
## The contract pins lane YARD to this file only, so the per-column swell
## formula is copied, not shared — if the swell ever changes, change BOTH or
## the grass strip's front edge will seam.
## Returns world Y of the turf cap at world x (stepped per grid column; a
## column whose row 0 is dug out has no cap — ground sits at row 0).
func _diorama_front_y(wx: float) -> float:
    if _dig_script == null:
        return 0.0
    var cell: float = _dig_script.CELL
    var col := clampi(int(wx / cell), 0, int(_dig_script.WIDTH) - 1)
    if dig_grid.is_open(col, 0):
        return 0.0
    var wcol: float = (col + 0.5) * cell
    var h: float = 0.45 + 0.5 * sin(wcol * 0.16 + 1.7) \
        + 0.45 * _diorama_noise.get_noise_2d(wcol * 0.9, 7.3)
    return maxf(h, 0.0) * cell

## The grass plane's height at (wx, wz): pinned to the cap-swell line at the
## front edge, relaxing DIORAMA_BACK_DROP below it toward the back. This is
## also the injected height fn for props and FaunaField.
func _diorama_ground_y(wx: float, wz: float) -> float:
    var front_y := _diorama_front_y(wx)
    var t := clampf((DIORAMA_FRONT_Z - wz)
        / (DIORAMA_FRONT_Z - DIORAMA_BACK_DEPTH), 0.0, 1.0)
    var back_y := front_y - DIORAMA_BACK_DROP \
        + DIORAMA_BACK_NOISE * _diorama_noise.get_noise_2d(wx * 0.33, wz * 0.61)
    return lerpf(front_y, back_y, t)

func _build_grass_plane() -> void:
    var cell: float = _dig_script.CELL
    var cols: int = _dig_script.WIDTH
    var steps := DIORAMA_ROWS
    var levels := steps + 1
    var verts := {}
    for gx in range(cols + 1):
        var wx: float = gx * cell
        for k in range(levels):
            var wz := lerpf(DIORAMA_FRONT_Z, DIORAMA_BACK_DEPTH,
                float(k) / float(steps))
            # Front row rides the stepped cap line exactly (no seam); the
            # back relaxes by the drop + light noise.
            var y := _diorama_front_y(wx) if k == 0 else _diorama_ground_y(wx, wz)
            verts[Vector2i(gx, k)] = Vector3(wx, y, wz)
    var st := SurfaceTool.new()
    st.begin(Mesh.PRIMITIVE_TRIANGLES)
    for gx in range(cols):
        for k in range(steps):
            # Same winding family as _generate_terrain's proven up-facing
            # ground quads: the NEAR edge plays that code's larger-z role.
            var a: Vector3 = verts[Vector2i(gx, k + 1)]          # far left
            var b: Vector3 = verts[Vector2i(gx + 1, k + 1)]      # far right
            var c: Vector3 = verts[Vector2i(gx, k)]              # near left
            var d: Vector3 = verts[Vector2i(gx + 1, k)]          # near right
            for v in [a, b, c, b, d, c]:
                st.set_normal(Vector3.UP)
                st.set_uv(Vector2(v.x / DIORAMA_UV_SCALE, v.z / DIORAMA_UV_SCALE))
                st.add_vertex(v)
    var mi := MeshInstance3D.new()
    mi.name = "DioramaGrass"
    mi.mesh = st.commit()
    mi.material_override = _create_diorama_grass_material()
    _diorama_root.add_child(mi)

func _scatter_diorama_props() -> void:
    var rng := RandomNumberGenerator.new()
    rng.seed = seed + 11
    # NEAR band carries the sightline keep-out: nothing at all within
    # DIORAMA_COLONY_CLEAR of either nest mouth (the mounds + food markers
    # there must stay legible; "no tall props" — we clear everything, which
    # is strictly stronger).
    _spawn_prop_band(rng, DIORAMA_NEAR_COUNT, DIORAMA_NEAR_Z, DIORAMA_NEAR_H,
        _diorama_near_palette(), true)
    _spawn_prop_band(rng, DIORAMA_MID_COUNT, DIORAMA_MID_Z, DIORAMA_MID_H,
        _diorama_mid_palette(), false)
    _spawn_prop_band(rng, DIORAMA_FAR_COUNT, DIORAMA_FAR_Z, DIORAMA_FAR_H,
        _diorama_far_palette(), false)

func _spawn_prop_band(rng: RandomNumberGenerator, count: int, z_band: Vector2,
        h_band: Vector2, palette: Array, colony_clear: bool) -> void:
    for i in range(count):
        var path: String = palette[rng.randi_range(0, palette.size() - 1)]
        var x := DIORAMA_X_MARGIN
        var z: float = lerpf(z_band.x, z_band.y, 0.5)
        for _try in range(16):
            x = rng.randf_range(DIORAMA_X_MARGIN, 64.0 - DIORAMA_X_MARGIN)
            z = rng.randf_range(z_band.x, z_band.y)
            if colony_clear and _near_colony_mouth(x):
                continue
            break
        var h: float = lerpf(h_band.x, h_band.y, rng.randf())
        if path.contains("DeadTree"):
            # Spec: mid-band dead trees are scaled 0.5–0.7 of their base.
            h = DIORAMA_MID_DEAD_TREE_H \
                * rng.randf_range(DIORAMA_MID_DEAD_TREE_SCALE.x,
                    DIORAMA_MID_DEAD_TREE_SCALE.y)
        var pos := Vector3(x, _diorama_ground_y(x, z), z)
        var inst := NatureLoader.spawn(_diorama_root, path, pos, h,
            rng.randf_range(0.0, 360.0))
        if inst:
            _mark_diorama_prop(inst)

## True when x sits within DIORAMA_COLONY_CLEAR of a nest mouth column.
func _near_colony_mouth(x: float) -> bool:
    var cell: float = _dig_script.CELL
    return absf(x - MOUND_PLAYER_COL * cell) < DIORAMA_COLONY_CLEAR \
        or absf(x - MOUND_ENEMY_COL * cell) < DIORAMA_COLONY_CLEAR

func _mark_diorama_prop(inst: Node3D) -> void:
    # Pick law (spec §6): diorama props never enter the pick. NatureLoader
    # templates bake layer-1 trimesh colliders; each band copy drops to
    # layer 0, and the "diorama_prop" prefix keeps them filterable by name.
    inst.name = "diorama_prop_" + inst.name
    for body in inst.find_children("*", "StaticBody3D", true, false):
        body.collision_layer = DIORAMA_PROP_LAYER
        body.collision_mask = 0

func _diorama_near_palette() -> Array:
    # Nothing tall: pebbles, mushrooms, tufts, small rocks.
    var MK := NatureLoader.MEGAKIT
    var KK := NatureLoader.KAYKIT
    return [
        MK + "Pebble_Round_1.gltf", MK + "Pebble_Round_2.gltf",
        MK + "Pebble_Round_3.gltf",
        MK + "Mushroom_Common.gltf", MK + "Mushroom_Laetiporus.gltf",
        MK + "Grass_Common_Tall.gltf",
        KK + "Rock_1_A_Color1.gltf", KK + "Rock_3_A_Color1.gltf",
    ]

func _diorama_mid_palette() -> Array:
    # Bushes, ferns, medium rocks, dead trees (scaled 0.5–0.7).
    var MK := NatureLoader.MEGAKIT
    var KK := NatureLoader.KAYKIT
    return [
        MK + "Bush_Common_Flowers.gltf", MK + "Bush_Common.gltf",
        KK + "Bush_1_A_Color1.gltf", KK + "Bush_4_A_Color1.gltf",
        MK + "Fern_1.gltf",
        MK + "Rock_Medium_1.gltf", MK + "Rock_Medium_2.gltf",
        MK + "DeadTree_1.gltf", MK + "DeadTree_2.gltf",
    ]

func _diorama_far_palette() -> Array:
    # Backdrop canopy: full-size trees + twisted heroes.
    var MK := NatureLoader.MEGAKIT
    var KK := NatureLoader.KAYKIT
    return [
        MK + "CommonTree_2.gltf", MK + "CommonTree_3.gltf",
        MK + "CommonTree_5.gltf",
        KK + "Tree_1_A_Color1.gltf", KK + "Tree_2_B_Color1.gltf",
        MK + "TwistedTree_3.gltf", MK + "TwistedTree_1.gltf",
    ]

func _build_colony_mounds() -> void:
    _build_one_mound(MOUND_PLAYER_COL, "ColonyMoundPlayer")
    _build_one_mound(MOUND_ENEMY_COL, "ColonyMoundEnemy")

## A squashed spoil lump (the same "blob on the line" approach UndergroundView
## uses for spoil mounds), half-buried on the grass plane.
func _build_one_mound(col: int, mound_name: String) -> void:
    var cell: float = _dig_script.CELL
    var x: float = col * cell
    var mi := _mound_mesh_instance(mound_name)
    _diorama_root.add_child(mi)
    mi.position = Vector3(x, _diorama_ground_y(x, MOUND_Z), MOUND_Z)
    mi.scale = Vector3(MOUND_R, MOUND_H, MOUND_R)

func _flat_toon_material(col: Color) -> StandardMaterial3D:
    var mat := StandardMaterial3D.new()
    mat.albedo_color = col
    NatureLoader.toonify(mat)
    return mat

# -------------------------------------------------------- food markers ----

## Keep one toon pebble marker per live FoodSource, riding the ant plane.
## Polls on FOOD_REFRESH_SEC (add_food_source has no signal to hook).
func _refresh_food_markers(delta: float) -> void:
    if not CUTAWAY or cutaway == null:
        return
    _food_t += delta
    if _food_t < FOOD_REFRESH_SEC:
        return
    _food_t = 0.0
    var live := {}
    for source in simulation.food_sources.values():
        if not source.is_usable():
            continue
        live[source.id] = true
        if not _food_markers.has(source.id):
            _food_markers[source.id] = _make_food_marker()
        _food_markers[source.id].global_position = _project_food_position(source)
    for id in _food_markers.keys():
        if not live.has(id):
            _food_markers[id].queue_free()
            _food_markers.erase(id)

## Sim food position → the same funnel projection ants get (mode split
## included): surface food rides the terrain, underground food rides the
## buried block's ant plane.
func _project_food_position(source: FoodSource) -> Vector3:
    return _project_ant_position(source.position)

func _make_food_marker() -> MeshInstance3D:
    if _food_marker_mesh == null:
        var sm := SphereMesh.new()
        sm.radius = FOOD_MARKER_R
        sm.height = FOOD_MARKER_R * 2.0
        sm.radial_segments = 16
        sm.rings = 8
        _food_marker_mesh = sm
    var mi := MeshInstance3D.new()
    mi.name = "FoodMarker"
    mi.mesh = _food_marker_mesh
    mi.material_override = _flat_toon_material(FOOD_MARKER_ALBEDO)
    NatureLoader.add_outline(mi, 0.015)
    _diorama_root.add_child(mi)
    return mi

# ------------------------------------------------------- tracer pool -------

## One pooled tracer per live sim projectile (TANK-SIM lane API:
## get_projectiles() -> Array of objects with position/colony_id/alive).
## Positions ride THE ant projection (_project_ant_position — projectiles
## fly on the sim plane), orientation follows the shot direction. The sim
## is polled defensively: before the other lane's get_projectiles() lands,
## this is a silent no-op so the gates stay green.
func _refresh_tracers(_delta: float) -> void:
    if simulation == null or not simulation.has_method("get_projectiles"):
        return
    var live := {}
    var projs: Array = simulation.get_projectiles()
    for proj in projs:
        if proj == null or not proj.alive:
            continue
        var id: int = proj.get_instance_id()
        live[id] = true
        var mi: MeshInstance3D = _tracers.get(id)
        if mi == null:
            mi = _make_tracer()
            mi.name = "Tracer_%d" % id   # readable, unique among siblings
            _tracers[id] = mi
        mi.position = _project_ant_position(proj.position)
        mi.basis = _dir_basis(_tracer_direction(id, proj))
        _tracer_last[id] = proj.position
    for id in _tracers.keys():
        if not live.has(id):
            _tracers[id].queue_free()
            _tracers.erase(id)
            _tracer_last.erase(id)

## Shot direction: an explicit velocity field when the projectile carries
## one, else the frame-to-frame sim-position delta, else +X (rig forward).
func _tracer_direction(id: int, proj) -> Vector3:
    var v = proj.get("velocity")
    if v is Vector3 and v.length() > 0.0001:
        return v.normalized()
    if _tracer_last.has(id):
        var d: Vector3 = proj.position - _tracer_last[id]
        if d.length() > 0.0001:
            return d.normalized()
    return Vector3.RIGHT

## Orthonormal basis whose Y carries `dir` (the capsule mesh is Y-aligned;
## same construction as AntVisual._limb, Y playing the cylinder axis).
func _dir_basis(dir: Vector3) -> Basis:
    var ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
    var xa := ref.cross(dir).normalized()
    var za := dir.cross(xa).normalized()
    return Basis(xa, dir, za)

func _make_tracer() -> MeshInstance3D:
    if _tracer_mesh == null:
        var cm := CapsuleMesh.new()
        cm.radius = TRACER_RADIUS
        cm.height = TRACER_LENGTH
        cm.radial_segments = 8
        cm.rings = 4
        _tracer_mesh = cm
    var mi := MeshInstance3D.new()
    mi.name = "Tracer"
    mi.mesh = _tracer_mesh
    mi.material_override = _flat_toon_material(TRACER_COLOR)
    NatureLoader.add_outline(mi, 0.01)
    (_tracer_root if _tracer_root else self).add_child(mi)
    return mi

# ------------------------------------------------------------- fauna ------

func _add_diorama_fauna() -> void:
    # Height fn = the grass-plane fn. fauna_field.gd's Z bounds are file
    # consts (not injectable), so the cutaway pass narrows the finished
    # instances into the diorama bands here — no edit to that file. Fauna
    # anchors arrive in sim-ish x (±BOUNDS_X); x is shifted to grid coords.
    var fauna := FaunaField.new()
    fauna.name = "Fauna"
    _diorama_root.add_child(fauna)
    fauna.setup(_diorama_ground_y, seed + 7)
    for inst in fauna.get_instances():
        var p: Vector3 = inst.position
        var nx := clampf(p.x + CUTAWAY_X_OFF, DIORAMA_X_MARGIN,
            64.0 - DIORAMA_X_MARGIN)
        var nz := clampf(p.z, DIORAMA_FAUNA_Z.x, DIORAMA_FAUNA_Z.y)
        inst.position = Vector3(nx, _diorama_ground_y(nx, nz), nz)

## Title gate (jam slice): the whole tree pauses until the player clicks.
func _setup_title() -> void:
    var overlay := CanvasLayer.new()
    overlay.name = "TitleOverlay"
    overlay.layer = 20
    add_child(overlay)
    var panel := Panel.new()
    var style := StyleBoxFlat.new()
    style.bg_color = Color(0.07, 0.05, 0.04, 0.92)
    style.border_color = Color(0.88, 0.45, 0.12)
    style.set_border_width_all(2)
    style.set_corner_radius_all(6)
    style.set_content_margin_all(28)
    panel.add_theme_stylebox_override("panel", style)
    panel.anchor_left = 0.5
    panel.anchor_right = 0.5
    panel.anchor_top = 0.5
    panel.anchor_bottom = 0.5
    panel.offset_left = -260
    panel.offset_right = 260
    panel.offset_top = -140
    panel.offset_bottom = 140
    panel.mouse_filter = Control.MOUSE_FILTER_STOP
    # gui_input must flow while the tree is PAUSED (this gate IS the pause):
    # a default-process_mode panel receives no GUI events when paused —
    # the title screen would be unclickable forever (named past bug).
    panel.process_mode = Node.PROCESS_MODE_WHEN_PAUSED
    overlay.add_child(panel)
    var vb := VBoxContainer.new()
    vb.set_anchors_preset(Control.PRESET_FULL_RECT)
    vb.alignment = BoxContainer.ALIGNMENT_CENTER
    panel.add_child(vb)
    var title := Label.new()
    title.text = "ANT WAR"
    title.add_theme_font_size_override("font_size", 64)
    title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    vb.add_child(title)
    var sub := Label.new()
    sub.text = "dig  ·  forage  ·  war"
    sub.add_theme_font_size_override("font_size", 22)
    sub.add_theme_color_override("font_color", Color(0.85, 0.65, 0.3))
    sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    vb.add_child(sub)
    var hint := Label.new()
    hint.text = "grow the colony — annihilate FIRE HILL's rivals\nclick to take command"
    hint.add_theme_font_size_override("font_size", 16)
    hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    vb.add_child(hint)
    title_shown = true
    get_tree().paused = true
    panel.connect("gui_input", func(e: InputEvent) -> void:
        if e is InputEventMouseButton and e.pressed:
            title_shown = false
            get_tree().paused = false
            overlay.queue_free())

## Victory / defeat referee: polls the annihilation hook once a second.
var _referee_t := 0.0
func _check_match_result(delta: float) -> void:
    if game_over:
        return
    _referee_t += delta
    if _referee_t < 1.0:
        return
    _referee_t = 0.0
    var AI := load("res://scripts/simulation/colony_ai.gd")
    var winner: int = AI.check_annihilation(simulation)
    if winner == -1:
        return
    game_over = true
    var mine = simulation.colonies.values()[0]
    var won: bool = winner == mine.colony_id
    var overlay := CanvasLayer.new()
    overlay.name = "ResultOverlay"
    overlay.layer = 19
    add_child(overlay)
    _result_panel = Panel.new()
    var style := StyleBoxFlat.new()
    style.bg_color = Color(0.05, 0.04, 0.03, 0.9)
    style.border_color = Color(0.9, 0.75, 0.2) if won \
        else Color(0.7, 0.2, 0.12)
    style.set_border_width_all(3)
    style.set_corner_radius_all(8)
    style.set_content_margin_all(36)
    _result_panel.add_theme_stylebox_override("panel", style)
    _result_panel.anchor_left = 0.5
    _result_panel.anchor_right = 0.5
    _result_panel.anchor_top = 0.4
    _result_panel.anchor_bottom = 0.4
    _result_panel.offset_left = -300
    _result_panel.offset_right = 300
    _result_panel.offset_top = -110
    _result_panel.offset_bottom = 110
    overlay.add_child(_result_panel)
    var vb := VBoxContainer.new()
    vb.set_anchors_preset(Control.PRESET_FULL_RECT)
    vb.alignment = BoxContainer.ALIGNMENT_CENTER
    _result_panel.add_child(vb)
    var big := Label.new()
    big.text = "VICTORY" if won else "DEFEAT"
    big.add_theme_font_size_override("font_size", 72)
    big.add_theme_color_override("font_color",
        Color(0.95, 0.8, 0.25) if won else Color(0.85, 0.3, 0.2))
    big.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    vb.add_child(big)
    var sub := Label.new()
    sub.text = ("the rival colony is annihilated — the mound is yours"
        if won else
        "FIRE HILL has fallen — queen, brood and workers all")
    sub.add_theme_font_size_override("font_size", 18)
    sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    vb.add_child(sub)

func _spawn_initial_ants() -> void:
    # M2 hook-up (12-12): the colony exists in the live game now — queen +
    # granary at the nest, food sources out in the world — while the loose
    # ants stay the player's starting hands. Every third ant is ordered to
    # forage so the economy visibly runs.
    simulation.add_colony(Vector3(-CUTAWAY_X_OFF + 20.0, 0.0, 0.0),
        300.0, 500.0)
    # Enemy colony, right third: same sim honesty, driven by ColonyAI.
    var foe_colony = simulation.add_colony(
        Vector3(CUTAWAY_X_OFF - 20.0 + 12.0, 0.0, 0.0), 220.0, 420.0)
    var AI := load("res://scripts/simulation/colony_ai.gd")
    simulation.add_ai_driver(AI.new(simulation, foe_colony, 1))  # normal
    var world_rng := RandomNumberGenerator.new()
    world_rng.seed = seed + 3
    for i in range(12):
        # Food along the surface line, sim plane z≈0 — hybrid law: within
        # the SURFACE band so every opening source reads on the terrain
        # (the nest mouths are the transitions downward, not the food).
        var src := Vector3(world_rng.randf_range(-28.0, 28.0), 0.0,
            world_rng.randf_range(SURFACE_SPAWN_Z.x, SURFACE_SPAWN_Z.y))
        simulation.add_food_source(src, world_rng.randf_range(40, 120), "seed")

    var species_list = [AntState.Species.FIRE, AntState.Species.CARPENTER, AntState.Species.LEAF_CUTTER, AntState.Species.ARMY]
    var caste_list = [AntState.Caste.WORKER, AntState.Caste.SOLDIER]

    for i in range(initial_ant_count):
        var species = species_list[randi() % species_list.size()]
        var caste = caste_list[randi() % caste_list.size()]
        # Hybrid law: loose ants spawn within the SURFACE band — the war
        # starts above ground.
        var pos = Vector3(randf_range(-26.0, 26.0), 0,
            randf_range(SURFACE_SPAWN_Z.x, SURFACE_SPAWN_Z.y))
        simulation.spawn_ant(species, caste, pos, 1)
        if i % 3 == 0:
            simulation.order_forage(i)

func _on_ant_spawned(ant: AntState) -> void:
    var visual = ant_scene.instantiate()
    visual.name = "Ant_%d" % ant.id
    visual.species_id = ant.species   # tint before _ready builds the rig
    visual.caste_id = ant.caste       # THE gun hook: soldiers rig up armed
    visual.position = ant.position
    visual.rotation = ant.rotation.get_euler()
    ant_container.add_child(visual)
    ant_visuals[ant.id] = visual

func _on_ant_died(ant_id: int) -> void:
    if ant_visuals.has(ant_id):
        var visual = ant_visuals[ant_id]
        visual.queue_free()
        ant_visuals.erase(ant_id)

func _on_ant_moved(ant_id: int, new_position: Vector3) -> void:
    # Position updates handled in _process for smooth interpolation
    pass

func _on_ant_task_changed(ant_id: int, new_task: int) -> void:
    # Could trigger visual feedback
    pass

func _process(delta: float) -> void:
    # Update visual ants from simulation
    for ant_id in ant_visuals:
        if simulation.ants.has(ant_id):
            var ant = simulation.ants[ant_id]
            var visual = ant_visuals[ant_id]
            if visual and visual.has_method("update_from_simulation"):
                visual.update_from_simulation(ant, delta)
                if CUTAWAY:
                    visual.position = _project_ant_position(ant.position)
                else:
                    # The sim is a flat y=0 world (it clamps y); terrain height is
                    # WORLD knowledge, so the projection snaps visuals onto it.
                    visual.position.y = get_height_at(ant.position)
    _update_selection_visual()
    _refresh_food_markers(delta)
    _refresh_tracers(delta)
    _check_match_result(delta)
    _refresh_view_hint()

## THE ant projection — the JOIN funnel (spec §6 + §8). ONE helper so ant
## visuals, the selection ring, food markers and tracers can never drift
## apart. Routes by the PER-ANT MODE SPLIT on sim z:
##   sim z > SURFACE_Z_EPS  → SURFACE ant: rides the real terrain under the
##     RTS camera. World x = sim x + CUTAWAY_X_OFF — the SAME frame the
##     buried vault's grid uses, so a nest mouth sits directly under its
##     mound — with world z = sim z and terrain height under it. (The +32
##     shift is pinned by tests/test_rig.gd:167; raw sim coords were the
##     pre-hybrid top-down law only.)
##   sim z <= SURFACE_Z_EPS → UNDERGROUND ant: INSIDE the buried block —
##     world = CUTAWAY_BURY + local, where local y is DEPTH below the
##     block's surface line (sim z is negative downward, so local y = sim
##     z; rows descend at negative local y, dig_grid cell law). The old
##     −sim.z branch rendered depth UPWARD — dead code (the sim's
##     _task_dig is a placeholder; no ant ever reached z<−0.2 shipped) and
##     sign-inverted; the buried block makes the sign observable.
## In pure-cutaway mode (SURFACE_3D false) the shipped projection law is
## kept untouched. In legacy top-down mode (CUTAWAY false) sim == world.
func _project_ant_position(ant_pos: Vector3) -> Vector3:
    if not CUTAWAY:
        return ant_pos   # legacy top-down: the sim plane IS the world plane
    if _is_underground_point(ant_pos):
        if SURFACE_3D:
            # PANDEMONIUM TILT: underground ants ride the BENT slice —
            # SoilVolumeBuilder.cell_to_world carries depth down AND into
            # the screen (spec §8; same mapping the soil mesh uses).
            var cell := Vector2i(
                clampi(int((ant_pos.x + CUTAWAY_X_OFF) / _dig_script.CELL),
                        0, _dig_script.WIDTH - 1),
                clampi(int(-ant_pos.z / _dig_script.CELL),
                        0, _dig_script.DEPTH - 1))
            var c2w: Vector3 = _svb_script.cell_to_world(cell)
            return Vector3(
                c2w.x + CUTAWAY_BURY.x,
                c2w.y + CUTAWAY_BURY.y,
                c2w.z + CUTAWAY_VIEW_Z + CUTAWAY_BURY.z)
        return Vector3(ant_pos.x + CUTAWAY_X_OFF, -ant_pos.z, CUTAWAY_VIEW_Z)
    if SURFACE_3D:
        var wx: float = ant_pos.x + CUTAWAY_X_OFF
        return Vector3(wx, _terrain_height(wx, ant_pos.z), ant_pos.z)
    return Vector3(ant_pos.x + CUTAWAY_X_OFF,
        cutaway_surface_y(ant_pos.x) if cutaway else 0.0, CUTAWAY_VIEW_Z)

## THE MODE SPLIT: sim z at/below the surface line's tolerance is depth.
func _is_underground_point(sim_pos: Vector3) -> bool:
    return sim_pos.z <= SURFACE_Z_EPS

## Terrain height at world (x, z); 0.0 before the terrain exists (a bare
## controller — headless tests build projection math off a fresh instance,
## and test_rig's tracer gate rides this path).
func _terrain_height(wx: float, wz: float) -> float:
    if heightmap.is_empty():
        return 0.0
    return get_height_at(Vector3(wx, 0.0, wz))

# ---------------------------------------------------- hybrid camera law ---

## True when the viewport's current camera is the buried side-on rig.
func _view_is_underground() -> bool:
    var cam := get_viewport().get_camera_3d()
    return cam != null and cam == cut_cam

## G toggle (hybrid law): swap the current camera between the surface RTS
## rig and the buried cutaway rig. The hint line refreshes via _process.
func _toggle_view_camera() -> void:
    if not SURFACE_TO_UG:
        return
    if _view_is_underground():
        if rts_camera:
            rts_camera.make_current()
    elif cut_cam:
        # frame the vault: the intro/cutaway shots park this rig anywhere,
        # so every underground entry re-frames on the block center
        cut_cam.focus_x = float(_dig_script.WIDTH) * 0.5 * float(_dig_script.CELL)
        cut_cam.focus_y = -14.0
        cut_cam.target_dist = 62.0
        cut_cam.make_current()

## Follow your ants (hybrid law): when the first selected ant's mode
## differs from the current camera's mode, switch views.
func _maybe_follow_selection_view() -> void:
    if not SURFACE_3D or selected_ants.is_empty():
        return
    var ant = simulation.get_ant(selected_ants[0])
    if ant == null or not ant.is_alive:
        return
    if _is_underground_point(ant.position) != _view_is_underground():
        _toggle_view_camera()

## HUD hint line (bottom-right): gains the G toggle + current view. The HUD
## builds its HintStrip label with fixed text and no setter, so the
## controller rewrites the label through the "game_hud" group (read-only
## node access — hud.gd is untouched). Runs on view change only.
var _hint_view := ""
func _refresh_view_hint() -> void:
    if not SURFACE_3D:
        return
    var view := "underground" if _view_is_underground() else "surface"
    if view == _hint_view:
        return
    _hint_view = view
    var hud = get_tree().get_first_node_in_group("game_hud")
    if hud == null:
        return
    var strip: Node = hud.find_child("HintStrip", true, false)
    if strip == null:
        return
    for child in strip.get_children():
        if child is Label:
            child.text = "LMB select · RMB move · CTRL+RMB dig · drag = box select · G = surface/underground (now: %s)" % view

# --- DIG orders (slice SLICE-B): the missing RTS verb -----------------------
# Grammar (RA2): RMB = move; CTRL+RMB = the modified order — DIG. Surface
# view: the click marks the grid COLUMN nearest the pick (sim x → grid col
# through the sim's dig_column_at law), ants dig DOWN from row 0 — the player
# marks WHERE. Underground (cutaway) view: the click marks the EXACT cell
# (the buried-vault pick unshifts through the same join the selection uses).
# Both route into the sim's public order APIs (M4 law: order_dig/order_dig_cell).
const INPUT_DIG_MODIFIER := KEY_CTRL  # the modified-order key (RA2 grammar)
const INPUT_DIG_SURFACE_DEPTH := 12  # cells below row 0 a surface mark digs
                                     # (§3.1 shallow+deep zone; well above bedrock row 30)

func _input(event: InputEvent) -> void:
    # Handle selection, box-select drag, orders, control groups
    if event is InputEventMouseButton:
        if event.button_index == MOUSE_BUTTON_LEFT:
            if event.pressed:
                _drag_active = true
                _drag_start = event.position
                _drag_end = event.position
            elif _drag_active:
                _drag_active = false
                _drag_band.visible = false
                _drag_end = event.position
                if _drag_start.distance_to(_drag_end) < DRAG_THRESHOLD:
                    _handle_selection(_drag_start)      # click
                else:
                    _handle_box_select(_drag_start, _drag_end)
        elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
            # INPUT_DIG_MODIFIER (CTRL) held = the modified order: DIG.
            if event.ctrl_pressed or Input.is_key_pressed(INPUT_DIG_MODIFIER):
                _handle_dig_order(event.position)
            else:
                _handle_move_order(event.position)
    elif event is InputEventMouseMotion and _drag_active:
        _drag_end = event.position
        var rect := Rect2(_drag_start, _drag_end - _drag_start).abs()
        _drag_band.position = rect.position
        _drag_band.size = rect.size
        _drag_band.visible = true
    elif event is InputEventKey and event.pressed and not event.echo:
        if SURFACE_3D and event.keycode == KEY_G:
            _toggle_view_camera()   # hybrid law: surface ↔ underground
        _handle_control_group_key(event.keycode)

const DIORAMA_PICK_NORMAL := Vector3(0, 0, 1)

func _handle_box_select(a: Vector2, b: Vector2) -> void:
    # Every living ant whose screen projection falls in the drag rect,
    # routed by VIEW in hybrid mode: the buried side-on camera selects in
    # the vault (the cutaway path), the RTS camera selects on the terrain.
    if CUTAWAY and not SURFACE_3D:
        _handle_box_select_cutaway(a, b)
        return
    if SURFACE_3D and _view_is_underground():
        _handle_box_select_cutaway(a, b)
        return
    if not rts_camera:
        return
    var rect := Rect2(a, b - a).abs()
    selected_ants.clear()
    for ant_id in simulation.ants:
        var ant = simulation.ants[ant_id]
        if not ant.is_alive:
            continue
        if SURFACE_3D and _is_underground_point(ant.position):
            continue   # route by the ant's MODE: surface drag never grabs vault ants
        # Hybrid law: the projected position IS the ant's world anchor
        # (terrain height in y); legacy keeps raw sim coords.
        var world_pos: Vector3 = (_project_ant_position(ant.position)
            if SURFACE_3D else ant.position) + Vector3(0, 0.4, 0)
        if rts_camera.is_position_behind(world_pos):
            continue
        if rect.has_point(rts_camera.unproject_position(world_pos)):
            selected_ants.append(ant_id)
    _update_selection_visual()

func _handle_box_select_cutaway(a: Vector2, b: Vector2) -> void:
    # Spec §6: the drag rect must unproject through the LIVE CutawayCamera,
    # not the disabled rts_camera. Both corner rays are intersected with the
    # invisible pick plane at z = CUTAWAY_VIEW_Z (where the ants ride) and
    # the world-space rect between them selects. (Note: Plane's d is
    # normal·p, so a plane THROUGH z = CUTAWAY_VIEW_Z is built from that
    # point — the sign convention differs from the Hesse form.)
    if not cut_cam:
        return
    # The pick plane rides the ants: world z = bury + CUTAWAY_VIEW_Z in
    # hybrid mode (identity in pure-cutaway, where the bury is zero).
    var plane := Plane(DIORAMA_PICK_NORMAL,
        Vector3(CUTAWAY_BURY.x, CUTAWAY_BURY.y,
            CUTAWAY_BURY.z + CUTAWAY_VIEW_Z))
    var hit_a = _cut_ray_plane_hit(a, plane)
    var hit_b = _cut_ray_plane_hit(b, plane)
    if hit_a == null or hit_b == null:
        return
    var rect := Rect2(
        Vector2(minf(hit_a.x, hit_b.x), minf(hit_a.y, hit_b.y)),
        (Vector2(hit_b.x, hit_b.y) - Vector2(hit_a.x, hit_a.y)).abs())
    selected_ants.clear()
    for ant_id in simulation.ants:
        var ant = simulation.ants[ant_id]
        if not ant.is_alive:
            continue
        var world_pos := _project_ant_position(ant.position)
        if rect.has_point(Vector2(world_pos.x, world_pos.y)):
            selected_ants.append(ant_id)
    _update_selection_visual()

## Screen point → CutawayCamera ray → hit on the pick plane (or null).
func _cut_ray_plane_hit(screen: Vector2, plane: Plane):
    var from := cut_cam.project_ray_origin(screen)
    var dir := cut_cam.project_ray_normal(screen)
    return plane.intersects_ray(from, dir)

func _handle_selection(screen_pos: Vector2) -> void:
    var cam := get_viewport().get_camera_3d()
    if cam == null:
        return
    var from = cam.project_ray_origin(screen_pos)
    var to = from + cam.project_ray_normal(screen_pos) * 1000.0

    var space_state = cam.get_world_3d().direct_space_state
    var query = PhysicsRayQueryParameters3D.create(from, to)
    query.collision_mask = 1  # Ground layer
    # GSCL fix 12-11: the ground IS layer 1 — excluding it meant the ray hit
    # nothing and selection could never fire.

    var result = space_state.intersect_ray(query)
    if not result:
        _deselect_all()
        return
    # World hit → sim coords for the pick kernel. Underground view: the ray
    # hits the buried picking box (world = bury + local); surface view in
    # hybrid mode: the ray hits the terrain, whose colony strip carries the
    # same +CUTAWAY_X_OFF frame — both unshift x back to sim. Legacy
    # top-down keeps raw coords (sim == world).
    var pick_pos: Vector3 = result.position
    if CUTAWAY and _view_is_underground():
        pick_pos = Vector3(pick_pos.x - CUTAWAY_X_OFF - CUTAWAY_BURY.x, 0.0,
            pick_pos.z - CUTAWAY_BURY.z)
    elif SURFACE_3D:
        pick_pos = Vector3(pick_pos.x - CUTAWAY_X_OFF, 0.0, pick_pos.z)
    # The pick lives in the simulation kernel (testable headless): nearest
    # living ant within pick radius of the ground hit.
    var ant_id = simulation.pick_ant_at(pick_pos, 1.5)
    if ant_id != -1:
        _select_ant(ant_id)
    else:
        _deselect_all()

func _handle_move_order(screen_pos: Vector2) -> void:
    if selected_ants.is_empty():
        return
    var cam := get_viewport().get_camera_3d()
    if cam == null:
        return
    var from = cam.project_ray_origin(screen_pos)
    var to = from + cam.project_ray_normal(screen_pos) * 1000.0

    var space_state = cam.get_world_3d().direct_space_state
    var query = PhysicsRayQueryParameters3D.create(from, to)
    query.collision_mask = 1

    var result = space_state.intersect_ray(query)
    if result:
        var target_pos: Vector3 = result.position
        if CUTAWAY and _view_is_underground():
            # Click point on the buried cutaway → sim plane coords (surface).
            target_pos = Vector3(
                target_pos.x - CUTAWAY_X_OFF - CUTAWAY_BURY.x, 0.0, 0.0)
        elif SURFACE_3D:
            # Click point on the terrain → sim coords (the colony strip's
            # +CUTAWAY_X_OFF frame unshifts back; z is shared).
            target_pos = Vector3(target_pos.x - CUTAWAY_X_OFF, 0.0,
                target_pos.z)
        else:
            target_pos.y = 0.0
        # Order every selected ant: one simulation order_move per ant
        for ant_id in _get_selected_ants():
            simulation.order_move(ant_id, target_pos)

## CTRL+RMB (INPUT_DIG_MODIFIER): the DIG order — selected ants excavate.
## Surface view: the pick marks the grid COLUMN nearest the click and the
## ants dig DOWN from row 0 (INPUT_DIG_SURFACE_DEPTH). Underground view: the
## pick marks the EXACT cell — the buried-vault hit unshifts to sim coords
## through the same join as _handle_selection (world = bury + local; sim
## x = world x − CUTAWAY_X_OFF − bury.x, sim z = the hit's depth below the
## bury line). The sim owns the queue/assign law (M4 public API).
func _handle_dig_order(screen_pos: Vector2) -> void:
    if selected_ants.is_empty() or simulation == null:
        return
    var result = _ray_hit_ground(screen_pos)
    if result.is_empty():
        return
    var hit: Vector3 = result.position
    if _view_is_underground():
        # Underground: one exact cell (grid row = the hit's depth below the
        # vault's surface line, col = the hit's x in the vault's own frame).
        var cell: Vector2i = simulation.dig_cell_at(
            hit.x - CUTAWAY_X_OFF - CUTAWAY_BURY.x,
            hit.y - CUTAWAY_BURY.y)
        simulation.order_dig_cell(selected_ants.duplicate(), cell)
    else:
        # Surface: mark WHERE (the column under the click); ants dig DOWN.
        var sim_x: float = hit.x
        if SURFACE_3D:
            sim_x -= CUTAWAY_X_OFF   # the colony strip's shared +32 frame
        simulation.order_dig(selected_ants.duplicate(),
            simulation.dig_column_at(sim_x), INPUT_DIG_SURFACE_DEPTH)

## Screen point → live camera ray → ground/box hit dictionary (empty on miss).
## The same pick _handle_selection and _handle_move_order ride.
func _ray_hit_ground(screen_pos: Vector2) -> Dictionary:
    var cam := get_viewport().get_camera_3d()
    if cam == null:
        return {}
    var from = cam.project_ray_origin(screen_pos)
    var to = from + cam.project_ray_normal(screen_pos) * 1000.0
    var space_state = cam.get_world_3d().direct_space_state
    var query = PhysicsRayQueryParameters3D.create(from, to)
    query.collision_mask = 1  # Ground layer
    return space_state.intersect_ray(query)

var selected_ants: Array[int] = []

# RA2 selection (12-12): drag-box multi-select + control groups 1-4.
var _drag_active := false
var _drag_start := Vector2.ZERO
var _drag_end := Vector2.ZERO
var _drag_band: Panel
var control_groups: Dictionary = {}   # slot 0-3 -> Array[int]
const DRAG_THRESHOLD := 8.0

func _setup_drag_band() -> void:
    var overlay := CanvasLayer.new()
    overlay.name = "DragOverlay"
    add_child(overlay)
    _drag_band = Panel.new()
    var style := StyleBoxFlat.new()
    style.bg_color = Color(1.0, 0.6, 0.2, 0.10)
    style.border_color = Color(1.0, 0.72, 0.3, 0.9)
    style.set_border_width_all(1)
    _drag_band.add_theme_stylebox_override("panel", style)
    _drag_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _drag_band.visible = false
    overlay.add_child(_drag_band)

func _handle_control_group_key(keycode: int) -> void:
    var slot := -1
    match keycode:
        KEY_1: slot = 0
        KEY_2: slot = 1
        KEY_3: slot = 2
        KEY_4: slot = 3
    if slot < 0:
        return
    if Input.is_key_pressed(KEY_CTRL):
        control_groups[slot] = selected_ants.duplicate()
    else:
        var living: Array[int] = []
        for ant_id in control_groups.get(slot, []):
            var ant = simulation.get_ant(ant_id)
            if ant and ant.is_alive:
                living.append(ant_id)
        if living.size() > 0:
            selected_ants = living
            _update_selection_visual()

func _select_ant(ant_id: int) -> void:
    selected_ants = [ant_id]
    _update_selection_visual()

func _deselect_all() -> void:
    selected_ants.clear()
    _update_selection_visual()

func _get_selected_ants() -> Array[int]:
    return selected_ants.duplicate()

func _update_selection_visual() -> void:
    # The ring rides the first selected ant every frame; it hides itself on
    # deselect or when the selected ant dies.
    if not selection_ring:
        return
    var ant = null
    if selected_ants.size() > 0:
        ant = simulation.get_ant(selected_ants[0])
    if ant and ant.is_alive:
        selection_ring.visible = true
        # Spec §6: the ring must ride the same projection the ant visuals
        # get (raw ant.position is sim coords — ~32 m off in x).
        var anchor: Vector3 = _project_ant_position(ant.position) if CUTAWAY \
            else ant.position
        selection_ring.global_position = anchor + Vector3(0, 0.06, 0)
    else:
        selection_ring.visible = false
    _maybe_follow_selection_view()   # hybrid law: follow your ants
    _push_selection_to_hud()

func _push_selection_to_hud() -> void:
    # Decoupled UI feed: the HUD lives in the "game_hud" group (bootstrap
    # wires it); absent HUD = silent no-op.
    var hud = get_tree().get_first_node_in_group("game_hud")
    if hud == null or not hud.has_method("set_selection"):
        return
    var ids: Array[int] = []
    var details: Array[String] = []
    for ant_id in selected_ants:
        var ant = simulation.get_ant(ant_id)
        if ant and ant.is_alive:
            ids.append(ant_id)
            details.append("%s %s" % [
                AntState.Caste.keys()[ant.caste],
                AntState.Species.keys()[ant.species]])
    hud.set_selection(ids, details)
    # NN scope feed (lane SCOPE): an OPEN simulator view follows the
    # selection (the view never opens from here — TAB owns opening).
    if nn_scope:
        nn_scope.on_selection(ids)

func get_height_at(world_pos: Vector3) -> float:
    # GSCL fix 12-11: cell size was int/int = 0 → division by zero →
    # fx = inf → lerp(…, inf) = NaN for every height query.
    var cell_size_x := float(terrain_size.x) / terrain_resolution
    var cell_size_z := float(terrain_size.y) / terrain_resolution
    var x = world_pos.x + terrain_size.x / 2.0
    var z = world_pos.z + terrain_size.y / 2.0
    
    var gx = int(x / cell_size_x)
    var gz = int(z / cell_size_z)
    
    gx = clamp(gx, 0, terrain_resolution - 2)
    gz = clamp(gz, 0, terrain_resolution - 2)
    
    var fx = (x / cell_size_x) - gx
    var fz = (z / cell_size_z) - gz
    
    var h00 = heightmap[gz * terrain_resolution + gx]
    var h10 = heightmap[gz * terrain_resolution + gx + 1]
    var h01 = heightmap[(gz + 1) * terrain_resolution + gx]
    var h11 = heightmap[(gz + 1) * terrain_resolution + gx + 1]
    
    return lerp(lerp(h00, h10, fx), lerp(h01, h11, fx), fz)

func get_normal_at(world_pos: Vector3) -> Vector3:
    var eps = 0.1
    var h = get_height_at(world_pos)
    var hx = get_height_at(world_pos + Vector3(eps, 0, 0))
    var hz = get_height_at(world_pos + Vector3(0, 0, eps))
    return Vector3(h - hx, eps, h - hz).normalized()

func is_position_valid(pos: Vector3) -> bool:
    return pos.x >= -terrain_size.x / 2.0 and pos.x <= terrain_size.x / 2.0 \
       and pos.z >= -terrain_size.y / 2.0 and pos.z <= terrain_size.y / 2.0

func _create_terrain_toon_material() -> StandardMaterial3D:
    # XIII pass 12-12: the custom splat shader fought us all day (broken
    # normals, dead-end texture path) — the lab proved the simple path:
    # StandardMaterial3D + the Blender-baked soil + DIFFUSE_TOON bands, and
    # it receives REAL sun shadows (the unshaded splat never could).
    return _create_soil_toon_material(Color(0.92, 0.74, 0.56))  # warm the pale bake

## Diorama grass strip: same proven recipe, green-shifted albedo (spec §5).
## Cull is DISABLED because the side-on camera rides the strip's eye level —
## it must read from below as well as above.
func _create_diorama_grass_material() -> StandardMaterial3D:
    var mat := _create_soil_toon_material(GRASS_ALBEDO)
    mat.cull_mode = BaseMaterial3D.CULL_DISABLED
    return mat

## Shared soil-bake toon material. Spec §6 globalize fix (12-12):
## ProjectSettings.globalize_path bypasses the pck and silently misses the
## bake in exports — Image.load_from_file("res://...") IS pck-aware, so
## load directly (same fix as the soil-volume loader in underground_view).
func _create_soil_toon_material(albedo: Color) -> StandardMaterial3D:
    var mat = StandardMaterial3D.new()
    var soil := Image.load_from_file("res://assets/ground/ground_soil.png")
    if soil:
        soil.generate_mipmaps()
        mat.albedo_texture = ImageTexture.create_from_image(soil)
    else:
        mat.albedo_color = Color(0.45, 0.38, 0.28)  # bake-missing fallback
    mat.albedo_color = albedo
    mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
    mat.roughness = 1.0
    mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
    return mat

func _get_terrain_toon_shader_source() -> String:
    return """
shader_type spatial;
render_mode unshaded, shadows_disabled;

uniform sampler2D texture_soil : hint_default_white;
uniform sampler2D texture_leaf_litter : hint_default_white;
uniform sampler2D texture_moss : hint_default_white;
uniform sampler2D texture_rock : hint_default_white;
uniform sampler2D texture_blend : hint_default_white;

uniform vec4 soil_color : source_color = vec4(0.25, 0.18, 0.12, 1.0);
uniform vec4 leaf_color : source_color = vec4(0.35, 0.25, 0.12, 1.0);
uniform vec4 moss_color : source_color = vec4(0.20, 0.35, 0.15, 1.0);
uniform vec4 rock_color : source_color = vec4(0.35, 0.35, 0.32, 1.0);

uniform int light_bands = 4;
uniform vec4 shadow_tint : source_color = vec4(0.5, 0.45, 0.4, 1.0);
uniform vec4 highlight_tint : source_color = vec4(1.15, 1.1, 1.0, 1.0);
uniform vec3 light_direction = vec3(0.5, 0.707, 0.5);  // GSCL fix: toward the sun, not away

varying vec3 v_normal;
varying vec3 v_view_dir;
varying vec3 v_light_dir;
varying vec2 v_uv;
varying float v_world_y;  // GSCL fix: VERTEX is view-space in fragment(); height must ride from vertex()

void vertex() {
    v_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
    v_world_y = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
    v_view_dir = normalize(INV_VIEW_MATRIX[3].xyz - (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
    v_light_dir = normalize(light_direction);
    v_uv = UV;
}

void fragment() {
    float slope = 1.0 - clamp(v_normal.y, 0.0, 1.0);
    float height_factor = clamp((v_world_y + 3.0) / 6.0, 0.0, 1.0);
    vec4 blend;
    blend.r = 1.0 - smoothstep(0.2, 0.6, slope);
    blend.g = smoothstep(0.1, 0.4, slope) * (1.0 - height_factor);
    blend.b = smoothstep(0.3, 0.7, height_factor) * (1.0 - slope);
    blend.a = smoothstep(0.5, 0.8, slope) * height_factor;
    // XIII pass 12-12: the flat-ground channel samples the baked soil
    // texture 1:1 (UVs are 0..1 across the terrain); other channels keep
    // their uniform colors.
    vec3 soil_tex = texture(texture_soil, v_uv).rgb;
    vec3 albedo = soil_tex * blend.r + leaf_color.rgb * blend.g
                + moss_color.rgb * blend.b + rock_color.rgb * blend.a;
    
    float NdotL = max(dot(v_normal, v_light_dir), 0.0);
    float banded = NdotL;
    if (light_bands > 1) {
        banded = floor(NdotL * float(light_bands) + 0.02) / float(light_bands - 1);
    }
    
    vec3 lit = mix(albedo * shadow_tint.rgb, albedo, banded);
    lit = mix(lit, albedo * highlight_tint.rgb, smoothstep(0.7, 0.85, banded));
    
    float ao = 1.0 - smoothstep(-0.1, 0.3, v_normal.y);
    lit *= mix(1.0, 0.7, ao * 0.3);
    
    ALBEDO = lit;
    ALPHA = 1.0;
}
"""

func _create_selection_ring_material() -> ShaderMaterial:
    var mat = ShaderMaterial.new()
    var shader = Shader.new()
    shader.code = _get_selection_ring_shader_source()
    mat.shader = shader
    return mat

func _get_selection_ring_shader_source() -> String:
    return """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled;

uniform vec4 ring_color : source_color = vec4(0.2, 0.8, 1.0, 0.6);
uniform float ring_width = 0.05;
uniform float pulse_speed = 3.0;
uniform float pulse_amount = 0.3;

varying vec3 v_normal;
varying vec3 v_view_dir;

void vertex() {
    v_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
    // GSCL fix 12-11: CAMERA_MATRIX is Godot 3 — the 4.x world-camera
    // built-in is INV_VIEW_MATRIX (same fix the terrain shader already has).
    v_view_dir = normalize(INV_VIEW_MATRIX[3].xyz - (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
}

void fragment() {
    float facing = abs(dot(v_normal, v_view_dir));
    float edge = 1.0 - smoothstep(0.0, ring_width, facing);
    float pulse = sin(TIME * pulse_speed) * pulse_amount + 1.0;
    ALBEDO = ring_color.rgb * edge * pulse;
    ALPHA = ring_color.a * edge * pulse;
}
"""