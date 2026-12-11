extends Node

## Bootstrap - Creates the entire scene tree in code
## Avoids scene file parsing issues

@export var terrain_size: Vector2i = Vector2i(200, 200)
@export var terrain_resolution: int = 512
@export var seed: int = 1337
@export var initial_ant_count: int = 40

var world_controller_script: Script
var simulation_script: Script
var ant_visual_script: Script
var rts_camera_script: Script
var ant_scene: PackedScene

func _ready() -> void:
	# Load scripts
	world_controller_script = load("res://scripts/world/world_controller.gd")
	simulation_script = load("res://scripts/simulation/ant_simulation.gd")
	ant_visual_script = load("res://scripts/presentation/ant_visual.gd")
	rts_camera_script = load("res://scripts/presentation/rts_camera.gd")
	ant_scene = load("res://scenes/ant.tscn")
	
	# Create the scene tree
	_create_scene_tree()
	
	# Initialize systems
	call_deferred("_initialize_systems")

	# GSCL diagnostic: `godot --path . -- antwar-shot` renders a few
	# seconds, saves the viewport to PNG, quits. Zero footprint otherwise.
	# FANOUT (owner 12-11): antwar-shot-1/2/3 run diagnostic variants in
	# parallel — each isolates one suspect, all captured to PNG.
	var uargs := OS.get_cmdline_user_args()
	if "antwar-shot" in uargs:
		_capture_and_quit()
	elif "antwar-shot-1" in uargs:
		_diag_variant_1()
		_capture_and_quit("v1-noenv")
	elif "antwar-shot-2" in uargs:
		_diag_variant_2()
		_capture_and_quit("v2-topdown")
	elif "antwar-shot-3" in uargs:
		_diag_variant_3()
		_capture_and_quit("v3-box")
	elif "antwar-shot-4" in uargs:
		var we4 := get_node_or_null("WorldEnvironment")
		if we4:
			we4.queue_free()
		var cam4 := get_node_or_null("RTSCamera")
		if cam4:
			cam4.queue_free()
		var plain4 := Camera3D.new()
		plain4.name = "DiagCamera4"
		add_child(plain4)
		plain4.position = Vector3(0, 60, 0)
		plain4.rotation_degrees = Vector3(-90, 0, 0)
		_diag_variant_3()
		print("[diag4] no environment + top-down camera + box")
		_capture_and_quit("v4-combined")
	elif "antwar-shot-5" in uargs:
		# 12-12 suspect: Nature/Fauna occluding the terrain
		var wc5 := get_node_or_null("WorldController")
		if wc5:
			for n in ["Nature", "Fauna"]:
				var child: Node = wc5.get_node_or_null(n)
				if child:
					child.visible = false
					print("[diag5] hidden: ", n)
		_capture_and_quit("v5-nonature")


func _diag_variant_1() -> void:
	# suspect A: the WorldEnvironment/fog swallows the view — strip it
	var we := get_node_or_null("WorldEnvironment")
	if we:
		we.queue_free()
	print("[diag1] WorldEnvironment removed")


func _diag_variant_2() -> void:
	# suspect B: the camera rig framing — park a plain camera looking
	# straight down at the terrain center, independent of the RTS rig
	var cam := get_node_or_null("RTSCamera")
	if cam:
		cam.queue_free()
	var plain := Camera3D.new()
	plain.name = "DiagCamera"
	add_child(plain)
	plain.position = Vector3(0, 60, 0)
	plain.rotation_degrees = Vector3(-90, 0, 0)
	print("[diag2] plain top-down camera at 60m")


func _diag_variant_3() -> void:
	# suspect C: the terrain mesh itself — replace with a test box
	var tm := get_node_or_null("TerrainMesh")
	if tm:
		var box := BoxMesh.new()
		box.size = Vector3(60, 2, 60)
		tm.mesh = box
		tm.position = Vector3(0, 20, 0)
	print("[diag3] terrain replaced with a box at y=20")

func _create_scene_tree() -> void:
	# WorldController (root script)
	var world_controller = Node.new()
	world_controller.name = "WorldController"
	world_controller.set_script(world_controller_script)
	add_child(world_controller)
	
	# Simulation
	var simulation = Node.new()
	simulation.name = "Simulation"
	simulation.set_script(simulation_script)
	add_child(simulation)
	
	# CameraPivot
	var camera_pivot = Node3D.new()
	camera_pivot.name = "CameraPivot"
	camera_pivot.position = Vector3(0, 24, 0)  # GSCL fix 12-11: RTS rigs hover above the ground
	add_child(camera_pivot)

	var spring_arm = SpringArm3D.new()
	spring_arm.name = "SpringArm"
	spring_arm.spring_length = 20.0
	spring_arm.rotation_degrees = Vector3(-35, 0, 0)  # GSCL fix 12-11: pitch down to look at the terrain
	spring_arm.collision_mask = 0
	camera_pivot.add_child(spring_arm)
	
	var rts_camera = Camera3D.new()
	rts_camera.name = "RTSCamera"
	rts_camera.set_script(rts_camera_script)
	rts_camera.position = Vector3(0, 0, 0)
	rts_camera.near = 0.1
	rts_camera.far = 500.0
	rts_camera.fov = 60.0
	spring_arm.add_child(rts_camera)
	
	# TerrainMesh
	var terrain_mesh = MeshInstance3D.new()
	terrain_mesh.name = "TerrainMesh"
	terrain_mesh.position = Vector3(0, 0, 0)
	add_child(terrain_mesh)
	
	# DirectionalLight
	var directional_light = DirectionalLight3D.new()
	directional_light.name = "DirectionalLight"
	directional_light.rotation_degrees = Vector3(-45, 30, 0)
	directional_light.light_color = Color(1.0, 0.95, 0.85)
	directional_light.light_energy = 2.5
	directional_light.light_size = 0.1
	directional_light.shadow_enabled = true
	directional_light.directional_shadow_max_distance = 300.0
	add_child(directional_light)
	
	# WorldEnvironment
	var world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	add_child(world_env)
	
	# GroundCollision
	var ground_collision = StaticBody3D.new()
	ground_collision.name = "GroundCollision"
	ground_collision.collision_layer = 1
	ground_collision.collision_mask = 1
	add_child(ground_collision)
	
	# AntContainer
	var ant_container = Node3D.new()
	ant_container.name = "AntContainer"
	add_child(ant_container)
	
	# SelectionRing
	var selection_ring = MeshInstance3D.new()
	selection_ring.name = "SelectionRing"
	selection_ring.visible = false
	var torus_mesh = TorusMesh.new()  # GSCL fix 12-11: CylinderMesh has no inner_radius; Torus does
	torus_mesh.inner_radius = 0.35
	torus_mesh.outer_radius = 0.4
	selection_ring.mesh = torus_mesh
	add_child(selection_ring)
	
	# Store references in WorldController
	world_controller.set("terrain_mesh", terrain_mesh)
	world_controller.set("directional_light", directional_light)
	world_controller.set("environment", world_env)
	world_controller.set("ground_collision", ground_collision)
	world_controller.set("simulation", simulation)
	world_controller.set("ant_container", ant_container)
	world_controller.set("camera_pivot", camera_pivot)
	world_controller.set("rts_camera", rts_camera)
	world_controller.set("terrain_size", Vector2i(200, 200))
	world_controller.set("terrain_resolution", 512)
	world_controller.set("seed", 1337)
	world_controller.set("initial_ant_count", 40)
	world_controller.set("ant_scene", ant_scene)

func _initialize_systems() -> void:
	# Call the WorldController's initialization
	var wc = get_node("WorldController")
	if wc and wc.has_method("_initialize"):
		wc.call("_initialize")
	# RA2-style HUD (12-12): polls the sim each frame; selection updates ride
	# the "game_hud" group so WorldController stays decoupled from the UI.
	var hud := GameHud.new()
	hud.name = "GameHud"
	add_child(hud)
	hud.add_to_group("game_hud")
	if wc and wc.get("simulation"):
		hud.setup(wc.get("simulation"))

func _capture_and_quit(tag: String = "base") -> void:
	await get_tree().create_timer(4.0).timeout
	var cam := get_viewport().get_camera_3d()
	if cam:
		print("[camera] at ", cam.global_position, " looking ", -cam.global_transform.basis.z)
	else:
		print("[camera] NONE in viewport")
	print("=== SCENE TREE ===")
	print_tree_pretty()
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png("user://viewport_capture_%s.png" % tag)
	img.save_png("C:/Users/aaron/qwen4/.tmp-shot-%s.png" % tag)
	print("VIEWPORT SAVED ", tag)
	get_tree().quit()


