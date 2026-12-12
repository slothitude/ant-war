extends SceneTree

## Scratch verification harness for the polish lane (12-12) — NOT part of the
## battery. Windowed (never headless): renders the REAL SurfaceStage terrain
## material + single rig, shoots sunset and night frames, exits.
## Same light-boot shape as tests/test_surface3d.gd's make_light_boot.
## Run: godot --path . --script res://.tmp-shots/verify_polish.gd

const SurfaceStageScript := preload("res://scripts/presentation/surface_stage.gd")
const WCScript := preload("res://scripts/world/world_controller.gd")

var wc

func _initialize() -> void:
	wc = WCScript.new()
	wc.name = "VerifyWC"
	root.add_child(wc)

	var terrain_mesh := MeshInstance3D.new()
	terrain_mesh.name = "TerrainMesh"
	root.add_child(terrain_mesh)
	wc.terrain_mesh = terrain_mesh
	var sun := DirectionalLight3D.new()
	sun.name = "DirectionalLight"
	root.add_child(sun)
	wc.directional_light = sun
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	root.add_child(we)
	wc.environment = we
	var ground := StaticBody3D.new()
	ground.name = "GroundCollision"
	root.add_child(ground)
	wc.ground_collision = ground

	# The noise rig (same as WC._initialize's sampler, light-boot style).
	var terrain_noise := FastNoiseLite.new()
	terrain_noise.seed = 1337
	terrain_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	terrain_noise.frequency = 0.02
	terrain_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	terrain_noise.fractal_octaves = 4
	terrain_noise.fractal_lacunarity = 2.0
	terrain_noise.fractal_gain = 0.5
	wc.noise = terrain_noise
	wc.terrain_size = Vector2i(200, 200)
	wc.terrain_resolution = 128

	var cam := Camera3D.new()
	# The RTS rig's angle: pivot (0,24,0) + SpringArm 20 at -35 deg
	cam.position = Vector3(0, 35, 22)
	cam.rotation_degrees = Vector3(-50, 0, 0)   # near ground mid-frame, far field at top
	cam.current = true
	root.add_child(cam)

	SurfaceStageScript.generate_terrain(wc)
	SurfaceStageScript.setup_single_rig(wc)   # sunset default + N toggle node

	var shooter := Shooter.new()
	shooter.wc = wc
	shooter.stage_script = SurfaceStageScript
	root.add_child(shooter)

class Shooter:
	extends Node
	var wc
	var stage_script: GDScript
	var stage := 0

	func _process(_delta: float) -> void:
		stage += 1
		if stage == 8:
			_capture("polish_sunset")
			_press_n()   # the REAL toggle path: through _unhandled_input
		elif stage == 16:
			_capture("polish_night")
			print("sun energy after N = ", wc.directional_light.light_energy)
			print("VERIFY SHOTS DONE")
			get_tree().quit(0)

	func _press_n() -> void:
		var ev := InputEventKey.new()
		ev.keycode = KEY_N
		ev.pressed = true
		Input.parse_input_event(ev)

	func _capture(shot_name: String) -> void:
		var img := get_viewport().get_texture().get_image()
		var path := "res://.tmp-shots/%s.png" % shot_name
		img.save_png(path)
		print("saved ", path, " ", img.get_size())
