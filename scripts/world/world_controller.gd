extends Node
class_name WorldController

## World Controller — Terrain, lighting, environment management
## Part of the WORLD system
## Coordinates simulation and presentation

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
    
    _generate_terrain()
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
            uvs.append(Vector2(x / terrain_resolution, z / terrain_resolution))
    
    # Calculate normals
    normals.resize(vertices.size())
    for z in range(terrain_resolution):
        for x in range(terrain_resolution):
            var idx = z * terrain_resolution + x
            var n = Vector3(0, 1, 0)
            var count = 0
            
            if x > 0:
                n += (vertices[idx] - vertices[idx - 1]).cross(Vector3(0, 1, 0)).normalized()
                count += 1
            if x < terrain_resolution - 1:
                n += Vector3(0, 1, 0).cross(vertices[idx + 1] - vertices[idx]).normalized()
                count += 1
            if z > 0:
                n += (vertices[idx] - vertices[idx - terrain_resolution]).cross(Vector3(1, 0, 0)).normalized()
                count += 1
            if z < terrain_resolution - 1:
                n += Vector3(1, 0, 0).cross(vertices[idx + terrain_resolution] - vertices[idx]).normalized()
                count += 1
            
            if count > 0:
                normals[idx] = (n / count).normalized()
    
    # Generate indices (triangles)
    for gz in range(terrain_resolution - 1):
        for gx in range(terrain_resolution - 1):
            var a = gz * terrain_resolution + gx
            var b = gz * terrain_resolution + gx + 1
            var c = (gz + 1) * terrain_resolution + gx
            var d = (gz + 1) * terrain_resolution + gx + 1
            
            indices.append(a)
            indices.append(c)
            indices.append(b)
            
            indices.append(b)
            indices.append(c)
            indices.append(d)
    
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
    
    # Fog for depth
    env.fog_enabled = true
    env.fog_mode = 1  # GSCL fix: FOG_MODE_DEPTH (begin/end distances)
    env.fog_depth_begin = 50.0
    env.fog_depth_end = 200.0
    env.fog_light_color = Color(0.3, 0.35, 0.4)  # GSCL fix: depth fog uses fog_light_color
    
    # Ambient occlusion — SSAO removed from Environment in Godot 4.7
    # (screen-space effects now live in the renderer settings); skipped.
    
    environment.environment = env

func _spawn_initial_ants() -> void:
    var species_list = [AntState.Species.FIRE, AntState.Species.CARPENTER, AntState.Species.LEAF_CUTTER, AntState.Species.ARMY]
    var caste_list = [AntState.Caste.WORKER, AntState.Caste.SOLDIER]
    
    for i in range(initial_ant_count):
        var species = species_list[randi() % species_list.size()]
        var caste = caste_list[randi() % caste_list.size()]
        var pos = Vector3(randf_range(-20, 20), 0, randf_range(-20, 20))
        pos.y = get_height_at(pos)
        simulation.spawn_ant(species, caste, pos, 1)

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
                # The sim is a flat y=0 world (it clamps y); terrain height is
                # WORLD knowledge, so the projection snaps visuals onto it.
                visual.position.y = get_height_at(ant.position)
    _update_selection_visual()

func _input(event: InputEvent) -> void:
    # Handle selection and orders
    if event is InputEventMouseButton:
        if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
            _handle_selection(event.position)
        elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
            _handle_move_order(event.position)

func _handle_selection(screen_pos: Vector2) -> void:
    if not rts_camera:
        return
    var from = rts_camera.project_ray_origin(screen_pos)
    var to = from + rts_camera.project_ray_normal(screen_pos) * 1000.0

    var space_state = rts_camera.get_world_3d().direct_space_state
    var query = PhysicsRayQueryParameters3D.create(from, to)
    query.collision_mask = 1  # Ground layer
    # GSCL fix 12-11: the ground IS layer 1 — excluding it meant the ray hit
    # nothing and selection could never fire.

    var result = space_state.intersect_ray(query)
    if not result:
        _deselect_all()
        return
    # The pick lives in the simulation kernel (testable headless): nearest
    # living ant within pick radius of the ground hit.
    var ant_id = simulation.pick_ant_at(result.position, 1.5)
    if ant_id != -1:
        _select_ant(ant_id)
    else:
        _deselect_all()

func _handle_move_order(screen_pos: Vector2) -> void:
    if not rts_camera or selected_ants.is_empty():
        return
    var from = rts_camera.project_ray_origin(screen_pos)
    var to = from + rts_camera.project_ray_normal(screen_pos) * 1000.0

    var space_state = rts_camera.get_world_3d().direct_space_state
    var query = PhysicsRayQueryParameters3D.create(from, to)
    query.collision_mask = 1

    var result = space_state.intersect_ray(query)
    if result:
        var target_pos: Vector3 = result.position
        target_pos.y = 0.0
        # Order every selected ant: one simulation order_move per ant
        for ant_id in _get_selected_ants():
            simulation.order_move(ant_id, target_pos)

var selected_ants: Array[int] = []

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

func _create_terrain_toon_material() -> ShaderMaterial:
    var mat = ShaderMaterial.new()
    var shader = Shader.new()
    shader.code = _get_terrain_toon_shader_source()
    mat.shader = shader
    mat.set_shader_parameter("light_bands", 4)
    mat.set_shader_parameter("shadow_tint", Color(0.5, 0.45, 0.4))
    mat.set_shader_parameter("highlight_tint", Color(1.15, 1.1, 1.0))
    # Note: For full texture splatting, assign texture_soil, texture_leaf_litter, etc.
    # For now, use uniform colors via fallback in shader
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
    // GSCL fix 12-11: samplers are unassigned (texture splatting is a
    // future pass) — the procedural height/slope splat is the shipping path.
    float slope = 1.0 - clamp(v_normal.y, 0.0, 1.0);
    float height_factor = clamp((v_world_y + 3.0) / 6.0, 0.0, 1.0);
    vec4 blend;
    blend.r = 1.0 - smoothstep(0.2, 0.6, slope);
    blend.g = smoothstep(0.1, 0.4, slope) * (1.0 - height_factor);
    blend.b = smoothstep(0.3, 0.7, height_factor) * (1.0 - slope);
    blend.a = smoothstep(0.5, 0.8, slope) * height_factor;
    vec3 albedo = soil_color.rgb * blend.r + leaf_color.rgb * blend.g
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