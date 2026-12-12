extends SceneTree

## GROUND lane visual verification (12-13) — NOT part of the battery.
## Windowed: renders the FIXED terrain from the four reads that matter:
##   v1 wide field · v2 north lee faces · v3 real RTS camera + scatter ·
##   v4 near-ground close-up.
## Run: godot --path . --script res://.tmp-shots/ground_v1.gd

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
	root.add_child(cam)
	shooter = Shooter.new()
	shooter.tree_script = self
	root.add_child(shooter)


func aim(i: int) -> void:
	match i:
		0:   # wide field: south edge, whole map
			cam.position = Vector3(0, 42, 92)
			cam.rotation_degrees = Vector3(-28, 0, 0)
		1:   # north lee faces + crests
			cam.position = Vector3(0, 34, -86)
			cam.rotation_degrees = Vector3(-24, 180, 0)
		2:   # the real RTS rig over the scatter
			cam.position = Vector3(32, 35.5, 16.4)
			cam.rotation_degrees = Vector3(-35, 0, 0)
		3:   # near-ground close-up
			cam.position = Vector3(0, 6, 40)
			cam.rotation_degrees = Vector3(-38, 0, 0)


class Shooter:
	extends Node
	var tree_script: Variant
	var stage := 0

	func _process(_delta: float) -> void:
		stage += 1
		var ts = tree_script
		for i in range(4):
			if stage == 6 + i * 14:
				ts.aim(i)
			elif stage == 12 + i * 14:
				ts.shot("gv1_%d_read%d" % [i, i])
		if stage == 12 + 3 * 14:
			print("GROUND V1 SHOTS DONE")
			ts.quit(0)


func shot(shot_name: String) -> void:
	var img := root.get_texture().get_image()
	img.save_png("res://.tmp-shots/%s.png" % shot_name)
	print("[gv1] saved ", shot_name)
