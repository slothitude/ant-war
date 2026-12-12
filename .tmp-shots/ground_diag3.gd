extends SceneTree

## GROUND lane diag 3 (12-13): the A/B that identifies the evidence frame's
## flat slate faceted masses. Same terrain + single rig + the REAL scatter
## plan from the REAL RTS camera transform, captured with the scatter visible
## and then hidden. If the slate pyramids vanish with the scatter, they are
## the toon-banded giant trees, not the terrain.
## Run: godot --path . --script res://.tmp-shots/ground_diag3.gd

const SurfaceStageScript := preload("res://scripts/presentation/surface_stage.gd")
const WCScript := preload("res://scripts/world/world_controller.gd")

var wc
var cam: Camera3D
var shooter: Shooter


func _initialize() -> void:
	wc = WCScript.new()
	root.add_child(wc)
	var terrain_mesh := MeshInstance3D.new()
	root.add_child(terrain_mesh)
	wc.terrain_mesh = terrain_mesh
	var s := DirectionalLight3D.new()
	root.add_child(s)
	wc.directional_light = s
	var we := WorldEnvironment.new()
	root.add_child(we)
	wc.environment = we
	var ground := StaticBody3D.new()
	root.add_child(ground)
	wc.ground_collision = ground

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
	wc.terrain_resolution = 256

	SurfaceStageScript.generate_terrain(wc)
	SurfaceStageScript.scatter_nature(wc)
	SurfaceStageScript.setup_single_rig(wc)

	cam = Camera3D.new()
	cam.fov = 75.0
	cam.current = true
	# The real RTS rig: pivot (32,24,0) + SpringArm 20 at -35 deg.
	cam.position = Vector3(32, 35.5, 16.4)
	cam.rotation_degrees = Vector3(-35, 0, 0)
	root.add_child(cam)
	shooter = Shooter.new()
	shooter.tree_script = self
	root.add_child(shooter)


class Shooter:
	extends Node
	var tree_script: Variant
	var stage := 0

	func _process(_delta: float) -> void:
		stage += 1
		var ts = tree_script
		if stage == 20:
			ts.shot("d3A_rts_scatter_on")
			var nature: Node = ts.wc.find_child("Nature", true, false)
			print("[diag3] nature children=", nature.get_child_count()
				if nature != null else -1)
			if nature != null:
				nature.visible = false
		elif stage == 26:
			ts.shot("d3B_rts_scatter_off")
			print("DIAG3 DONE")
			ts.quit(0)

	func _exit_tree() -> void:
		pass


func shot(shot_name: String) -> void:
	var img := root.get_texture().get_image()
	img.save_png("res://.tmp-shots/%s.png" % shot_name)
	print("[diag3] saved ", shot_name)
