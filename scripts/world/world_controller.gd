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

const CUTAWAY := true
const CUTAWAY_VIEW_Z := 1.2      # ants float just in front of the soil faces
const CUTAWAY_X_OFF := 32.0      # sim x∈[-32,32] maps to grid x∈[0,64]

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

# Match flow (jam slice): title gate + victory/defeat referee overlay
var game_over := false
var title_shown := false
var _result_panel: Panel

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
    
    if CUTAWAY:
        _setup_cutaway()
    else:
        _generate_terrain()
        _scatter_nature()
        var fauna := FaunaField.new()
        fauna.name = "Fauna"
        add_child(fauna)
        fauna.setup(func(x: float, z: float) -> float:
            return get_height_at(Vector3(x, 0.0, z)), seed + 7)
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
    _setup_title()

func _load_ant_scene() -> void:
    ant_scene = preload("res://scenes/ant.tscn")

func _connect_signals() -> void:
    simulation.ant_spawned.connect(_on_ant_spawned)
    simulation.ant_died.connect(_on_ant_died)
    simulation.ant_moved.connect(_on_ant_moved)
    simulation.ant_task_changed.connect(_on_ant_task_changed)

func _setup_camera_bounds() -> void:
    rts_camera.set_bounds(Rect2(-terrain_size.x / 2.0, -terrain_size.y / 2.0, terrain_size.x, terrain_size.y))
    rts_camera.focus_on(Vector3.ZERO, true)

func _generate_terrain() -> void:
    var st = SurfaceTool.new()
    var arr_mesh = ArrayMesh.new()
    
    var vertices: Array[Vector3] = []
    var uvs: Array[Vector2] = []
    var normals: Array[Vector3] = []
    var indices: Array[int] = []
    
    heightmap.resize(terrain_resolution * terrain_resolution)
    
    # Generate heightmap
    # GSCL fix 12-11: terrain_size.x / terrain_resolution was int/int = 0 in
    # GDScript — every vertex sampled noise at (0,0) and the "hills" were a
    # flat plane. Force float division.
    var cell_x := float(terrain_size.x) / terrain_resolution
    var cell_z := float(terrain_size.y) / terrain_resolution
    for z in range(terrain_resolution):
        for x in range(terrain_resolution):
            var wx = (x - terrain_resolution / 2.0) * cell_x
            var wz = (z - terrain_resolution / 2.0) * cell_z
            
            # Base terrain
            var h = noise.get_noise_2d(wx, wz) * 3.0
            
            # Detail noise
            noise.frequency = 0.1
            h += noise.get_noise_2d(wx, wz) * 0.5
            noise.frequency = 0.02
            
            # Erosion-like feature
            var ridge = abs(noise.get_noise_2d(wx * 0.5, wz * 0.5)) * 1.0
            h += ridge
            
            heightmap[z * terrain_resolution + x] = h
            
            vertices.append(Vector3(wx, h, wz))
            # 12-12 fix: int/int division collapsed every UV to (0,0) — the
            # whole terrain sampled ONE soil texel (a dark blotch) and went
            # near-black. Force float division.
            uvs.append(Vector2(float(x) / terrain_resolution, float(z) / terrain_resolution))
    
    # Calculate normals — 12-12 fix: the old loop crossed edge vectors WITH
    # axis vectors, producing horizontal normals → NdotL ≈ 0 → the whole
    # terrain rode shadow_tint (near-black). Proper heightfield normals:
    # central differences on the heightmap, Y weighted by cell size.
    normals.resize(vertices.size())
    for z in range(terrain_resolution):
        for x in range(terrain_resolution):
            var idx = z * terrain_resolution + x
            var xl = heightmap[z * terrain_resolution + max(x - 1, 0)]
            var xr = heightmap[z * terrain_resolution + min(x + 1, terrain_resolution - 1)]
            var zu = heightmap[max(z - 1, 0) * terrain_resolution + x]
            var zd = heightmap[min(z + 1, terrain_resolution - 1) * terrain_resolution + x]
            normals[idx] = Vector3(xl - xr, 2.0 * cell_x, zu - zd).normalized()
    
    # Generate indices (triangles) — 12-12 fix: Godot front faces are
    # CLOCKWISE; the old a,c,b winding made every triangle back-facing and
    # the whole terrain was silently backface-culled (we saw the sky's
    # ground half and read it as "black terrain").
    for gz in range(terrain_resolution - 1):
        for gx in range(terrain_resolution - 1):
            var a = gz * terrain_resolution + gx
            var b = gz * terrain_resolution + gx + 1
            var c = (gz + 1) * terrain_resolution + gx
            var d = (gz + 1) * terrain_resolution + gx + 1

            indices.append(a)
            indices.append(b)
            indices.append(c)

            indices.append(b)
            indices.append(d)
            indices.append(c)
    
    # Use RenderingServer constants for ArrayMesh
    # Use integer constants for ArrayMesh (RenderingServer constants not always exposed)
    const PRIMITIVES_TRIANGLES = 3
    const ARRAY_VERTEX = 0
    const ARRAY_TEX_UV = 2
    const ARRAY_NORMAL = 3
    const ARRAY_INDEX = 9
    
    # GSCL fix 12-11: SurfaceTool methods do not exist on ArrayMesh —
    # build from packed arrays via add_surface_from_arrays instead.
    var arrays = []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(vertices)
    arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array(uvs)
    arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(normals)
    arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(indices)
    arr_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

    terrain_mesh.mesh = arr_mesh
    print("[terrain] surfaces=", arr_mesh.get_surface_count(),
        " aabb=", arr_mesh.get_aabb(),
        " verts=", vertices.size(), " tris=", indices.size() / 3,
        " vis=", terrain_mesh.is_visible_in_tree())
    
    # Apply toon terrain material
    terrain_mesh.material_override = _create_terrain_toon_material()
    
    # Collision
    var collision_shape = CollisionShape3D.new()
    var concave_polygon = ConcavePolygonShape3D.new()
    # GSCL fix 12-11: ConcavePolygonShape3D takes a flat triangle list
    var faces = PackedVector3Array()
    for idx in indices:
        faces.append(vertices[idx])
    concave_polygon.set_faces(faces)  # GSCL fix 12-11: 4.7 setter
    collision_shape.shape = concave_polygon
    ground_collision.add_child(collision_shape)

func _setup_lighting() -> void:
    directional_light.light_color = Color(1.0, 0.95, 0.85)
    directional_light.light_energy = 2.5
    directional_light.light_size = 0.1
    directional_light.shadow_enabled = true
    directional_light.directional_shadow_max_distance = 300.0
    directional_light.shadow_normal_bias = 0.1
    directional_light.shadow_bias = 0.01
    directional_light.rotation_degrees = Vector3(-45, 30, 0)
    
    # Ambient fill light
    var fill_light = DirectionalLight3D.new()
    fill_light.light_color = Color(0.3, 0.4, 0.5)
    fill_light.light_energy = 0.5
    fill_light.rotation_degrees = Vector3(45, -30, 0)
    fill_light.shadow_enabled = false
    add_child(fill_light)

func _setup_environment() -> void:
    var env = Environment.new()
    env.background_mode = Environment.BG_SKY
    var sky = Sky.new()
    var sky_mat = ProceduralSkyMaterial.new()  # GSCL fix 12-11: Sky.mode is Godot-3 API
    sky_mat.sky_top_color = Color(0.4, 0.5, 0.7)
    sky_mat.sky_horizon_color = Color(0.55, 0.6, 0.7)
    sky_mat.ground_bottom_color = Color(0.15, 0.12, 0.08)
    sky_mat.ground_horizon_color = Color(0.3, 0.35, 0.4)
    sky_mat.sun_angle_max = 30.0
    sky.sky_material = sky_mat
    env.sky = sky
    env.background_energy_multiplier = 1.2
    
    # Fog: XIII look wants crisp ink lines — fog off (was 50-200m depth fog
    # that turned the whole battlefield into grey mush from game camera).
    env.fog_enabled = false
    
    # Ambient occlusion — SSAO removed from Environment in Godot 4.7
    # (screen-space effects now live in the renderer settings); skipped.
    
    environment.environment = env

func _scatter_nature() -> void:
    # XIII pass 12-12: real forest-floor dressing via NatureLoader (runtime
    # GLTF, toon + ink outlines applied per template). Sizes are heights in
    # metres; keep-out clears the colony's centre staging ground.
    const MK := NatureLoader.MEGAKIT
    const KK := NatureLoader.KAYKIT
    var nature_root := Node3D.new()
    nature_root.name = "Nature"
    add_child(nature_root)
    var rng := RandomNumberGenerator.new()
    rng.seed = seed
    # (palette, count, h_min, h_max, keep_out_radius)
    var plan := [
        [[MK + "CommonTree_2.gltf", MK + "CommonTree_3.gltf",
            MK + "CommonTree_5.gltf", KK + "Tree_1_A_Color1.gltf",
            KK + "Tree_2_B_Color1.gltf"], 18, 18.0, 40.0, 22.0],
        [[MK + "TwistedTree_3.gltf", MK + "TwistedTree_1.gltf"],
            2, 45.0, 65.0, 38.0],
        [[MK + "DeadTree_1.gltf", MK + "DeadTree_2.gltf"], 5, 22.0, 34.0, 26.0],
        [[MK + "Bush_Common_Flowers.gltf", MK + "Bush_Common.gltf"],
            26, 1.6, 3.4, 12.0],
        [[KK + "Bush_1_A_Color1.gltf", KK + "Bush_2_C_Color1.gltf",
            KK + "Bush_4_A_Color1.gltf"], 18, 0.9, 2.2, 10.0],
        [[MK + "Grass_Common_Tall.gltf", MK + "Grass_Wispy_Tall.gltf"],
            90, 1.4, 3.2, 0.0],
        [[MK + "Fern_1.gltf"], 8, 2.0, 3.6, 14.0],
        [[MK + "Mushroom_Common.gltf", MK + "Mushroom_Laetiporus.gltf"],
            16, 0.5, 1.6, 6.0],
        [[MK + "Rock_Medium_1.gltf", MK + "Rock_Medium_2.gltf",
            MK + "Rock_Medium_3.gltf"], 12, 1.2, 3.6, 16.0],
        [[KK + "Rock_3_A_Color1.gltf", KK + "Rock_3_B_Color1.gltf",
            KK + "Rock_1_A_Color1.gltf"], 10, 0.8, 2.4, 12.0],
        [[MK + "Pebble_Round_1.gltf", MK + "Pebble_Round_2.gltf",
            MK + "Pebble_Round_3.gltf"], 44, 0.3, 0.9, 3.0],
    ]
    var half := terrain_size.x * 0.5 - 6.0
    for entry in plan:
        var pal: Array = entry[0]
        var count: int = entry[1]
        var h_min: float = entry[2]
        var h_max: float = entry[3]
        var keep_out: float = entry[4]
        for i in range(count):
            var path: String = pal[rng.randi_range(0, pal.size() - 1)]
            var pos := Vector3.ZERO
            for _try in range(20):
                pos = Vector3(rng.randf_range(-half, half), 0.0,
                    rng.randf_range(-half, half))
                if pos.length() >= keep_out:
                    break
            pos.y = get_height_at(pos)
            NatureLoader.spawn(nature_root, path, pos,
                rng.randf_range(h_min, h_max), rng.randf_range(0.0, 360.0))

func _setup_cutaway() -> void:
    # The world IS the cutaway (§3.1.1). DigGrid is the soil authority;
    # UndergroundView renders it; the RTS orbit rig is retired for the
    # side-on CutawayCamera. A picking box stands in for terrain rays.
    var DigGridScript := load("res://scripts/simulation/dig_grid.gd")
    var UndergroundViewScript := load(
        "res://scripts/presentation/underground_view.gd")
    dig_grid = DigGridScript.new()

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

    # Picking box: rays from the side camera hit this instead of terrain.
    cut_picker = StaticBody3D.new()
    cut_picker.name = "CutPicker"
    var shape := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = Vector3(64.0, 38.0, 2.0)
    shape.shape = box
    cut_picker.add_child(shape)
    cut_picker.position = Vector3(32.0, -15.0, 0.0)
    add_child(cut_picker)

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

func cutaway_surface_y(sim_x: float) -> float:
    # Sim x → grid column → the walkable surface top (visual height).
    return cutaway._cap_top_y(sim_x + CUTAWAY_X_OFF)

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
        # Food along the surface line, sim plane z≈0 (the cutaway reading).
        var src := Vector3(world_rng.randf_range(-28.0, 28.0), 0.0,
            world_rng.randf_range(-1.0, 1.0))
        simulation.add_food_source(src, world_rng.randf_range(40, 120), "seed")

    var species_list = [AntState.Species.FIRE, AntState.Species.CARPENTER, AntState.Species.LEAF_CUTTER, AntState.Species.ARMY]
    var caste_list = [AntState.Caste.WORKER, AntState.Caste.SOLDIER]

    for i in range(initial_ant_count):
        var species = species_list[randi() % species_list.size()]
        var caste = caste_list[randi() % caste_list.size()]
        var pos = Vector3(randf_range(-26.0, 26.0), 0, randf_range(-1.5, 1.5))
        simulation.spawn_ant(species, caste, pos, 1)
        if i % 3 == 0:
            simulation.order_forage(i)

func _on_ant_spawned(ant: AntState) -> void:
    var visual = ant_scene.instantiate()
    visual.name = "Ant_%d" % ant.id
    visual.species_id = ant.species   # tint before _ready builds the rig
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
                    # 2.5D projection: sim (x, z≈0) → cutaway plane. x maps
                    # to grid coords; y rides the stepped surface line.
                    # (z<0 tunnel ants map to -z depth once DIG orders exist.)
                    var vx: float = ant.position.x + CUTAWAY_X_OFF
                    var vy: float = cutaway_surface_y(ant.position.x)
                    if ant.position.z < -0.2:
                        vy = -ant.position.z   # underground depth
                    visual.position = Vector3(vx, vy, CUTAWAY_VIEW_Z)
                else:
                    # The sim is a flat y=0 world (it clamps y); terrain height is
                    # WORLD knowledge, so the projection snaps visuals onto it.
                    visual.position.y = get_height_at(ant.position)
    _update_selection_visual()
    _check_match_result(delta)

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
            _handle_move_order(event.position)
    elif event is InputEventMouseMotion and _drag_active:
        _drag_end = event.position
        var rect := Rect2(_drag_start, _drag_end - _drag_start).abs()
        _drag_band.position = rect.position
        _drag_band.size = rect.size
        _drag_band.visible = true
    elif event is InputEventKey and event.pressed and not event.echo:
        _handle_control_group_key(event.keycode)

func _handle_box_select(a: Vector2, b: Vector2) -> void:
    # Every living ant whose screen projection falls in the drag rect.
    if not rts_camera:
        return
    var rect := Rect2(a, b - a).abs()
    selected_ants.clear()
    for ant_id in simulation.ants:
        var ant = simulation.ants[ant_id]
        if not ant.is_alive:
            continue
        var world_pos: Vector3 = ant.position + Vector3(0, 0.4, 0)
        if rts_camera.is_position_behind(world_pos):
            continue
        if rect.has_point(rts_camera.unproject_position(world_pos)):
            selected_ants.append(ant_id)
    _update_selection_visual()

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
    # Cutaway: the ray hits the picking box in view coords; the pick test
    # needs sim coords (x shifted back, z≈0 plane).
    var pick_pos: Vector3 = result.position
    if CUTAWAY:
        pick_pos = Vector3(pick_pos.x - CUTAWAY_X_OFF, 0.0,
            pick_pos.z)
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
        if CUTAWAY:
            # Click point on the cutaway → sim plane coords (surface).
            target_pos = Vector3(target_pos.x - CUTAWAY_X_OFF, 0.0, 0.0)
        else:
            target_pos.y = 0.0
        # Order every selected ant: one simulation order_move per ant
        for ant_id in _get_selected_ants():
            simulation.order_move(ant_id, target_pos)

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
        selection_ring.global_position = ant.position + Vector3(0, 0.06, 0)
    else:
        selection_ring.visible = false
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
    var mat = StandardMaterial3D.new()
    var soil := Image.load_from_file(ProjectSettings.globalize_path(
        "res://assets/ground/ground_soil.png"))
    if soil:
        soil.generate_mipmaps()
        mat.albedo_texture = ImageTexture.create_from_image(soil)
    else:
        mat.albedo_color = Color(0.45, 0.38, 0.28)
    mat.albedo_color = Color(0.92, 0.74, 0.56)   # warm the pale bake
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