extends SceneTree

## GROUND lane diag 2 (12-13): reproduce the SLATE lee faces (camera looking
## SOUTH so ridge north faces fill frame), isolate the contour-banding source
## (normal map vs shadow acne), and print real slope percentiles (no lambda).
## Run: godot --path . --script res://.tmp-shots/ground_diag2.gd

const SurfaceStageScript := preload("res://scripts/presentation/surface_stage.gd")
const WCScript := preload("res://scripts/world/world_controller.gd")

var wc
var cam: Camera3D
var shooter: Shooter
var gmat: StandardMaterial3D
var sun: DirectionalLight3D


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
	wc.terrain_resolution = 512

	SurfaceStageScript.generate_terrain(wc)
	SurfaceStageScript.setup_single_rig(wc)
	gmat = wc.terrain_mesh.material_override
	sun = wc.directional_light

	_slope_stats()

	cam = Camera3D.new()
	cam.fov = 75.0
	cam.current = true
	root.add_child(cam)
	shooter = Shooter.new()
	shooter.tree_script = self
	root.add_child(shooter)


func aim_north() -> void:
	# North edge looking SOUTH: ridge north (lee) faces toward the camera.
	cam.position = Vector3(0, 34, -86)
	cam.rotation_degrees = Vector3(-24, 180, 0)


func aim_north_close() -> void:
	cam.position = Vector3(0, 9, -40)
	cam.rotation_degrees = Vector3(-30, 180, 0)


func _slope_stats() -> void:
	var res: int = wc.terrain_resolution
	var cell_x: float = float(wc.terrain_size.x) / res
	var dots: Array[float] = []
	var hs: Array[float] = []
	for z in range(0, res, 2):
		for x in range(0, res, 2):
			var xl: float = wc.heightmap[z * res + maxi(x - 1, 0)]
			var xr: float = wc.heightmap[z * res + mini(x + 1, res - 1)]
			var zu: float = wc.heightmap[maxi(z - 1, 0) * res + x]
			var zd: float = wc.heightmap[mini(z + 1, res - 1) * res + x]
			var n := Vector3(xl - xr, 2.0 * cell_x, zu - zd).normalized()
			dots.append(n.dot(Vector3.UP))
			hs.append(wc.heightmap[z * res + x])
	dots.sort()
	hs.sort()
	var dn := float(dots.size() - 1)
	var hn := float(hs.size() - 1)
	print("[diag2] height p10=", snappedf(hs[int(0.10 * hn)], 2),
		" p50=", snappedf(hs[int(0.50 * hn)], 2),
		" p90=", snappedf(hs[int(0.90 * hn)], 2))
	print("[diag2] slope dot(N,UP) p05=", snappedf(dots[int(0.05 * dn)], 3),
		" p25=", snappedf(dots[int(0.25 * dn)], 3),
		" p50=", snappedf(dots[int(0.50 * dn)], 3),
		" p75=", snappedf(dots[int(0.75 * dn)], 3),
		" p95=", snappedf(dots[int(0.95 * dn)], 3))
	print("[diag2] slope deg p05=", snappedf(rad_to_deg(acos(dots[int(0.05 * dn)])), 1),
		" p50=", snappedf(rad_to_deg(acos(dots[int(0.50 * dn)])), 1),
		" p95=", snappedf(rad_to_deg(acos(dots[int(0.95 * dn)])), 1))


func region_mean(rx: float, ry: float, rw: float, rh: float) -> Color:
	var img := root.get_texture().get_image()
	var w := img.get_width()
	var h := img.get_height()
	var r: float = 0.0
	var g: float = 0.0
	var b: float = 0.0
	var n: int = 0
	for y in range(int(ry * h), int((ry + rh) * h), 2):
		for x in range(int(rx * w), int((rx + rw) * w), 2):
			var c := img.get_pixel(x, y)
			r += c.r
			g += c.g
			b += c.b
			n += 1
	return Color(r / float(n), g / float(n), b / float(n))


func shot(shot_name: String, dark_rect: Rect2) -> void:
	var img := root.get_texture().get_image()
	img.save_png("res://.tmp-shots/%s.png" % shot_name)
	var d := region_mean(dark_rect.position.x, dark_rect.position.y,
		dark_rect.size.x, dark_rect.size.y)
	print("[diag2] ", shot_name, " darkrect=",
		int(d.r * 255), ",", int(d.g * 255), ",", int(d.b * 255))


class Shooter:
	extends Node
	var tree_script: Variant
	var stage := 0

	func _process(_delta: float) -> void:
		stage += 1
		var ts = tree_script
		if stage == 6:
			ts.aim_north()
		elif stage == 12:
			ts.shot("d2A_north_base", Rect2(0.35, 0.55, 0.30, 0.30))
		elif stage == 16:
			ts.aim_north_close()
		elif stage == 22:
			ts.shot("d2A_northclose_base", Rect2(0.35, 0.45, 0.30, 0.35))
			ts.gmat.normal_enabled = false
		elif stage == 28:
			ts.shot("d2B_north_nonormal", Rect2(0.35, 0.55, 0.30, 0.30))
			ts.gmat.normal_enabled = true
			ts.gmat.normal_scale = 0.4
			ts.sun.shadow_enabled = false
		elif stage == 34:
			ts.shot("d2C_north_softnor_noshadow", Rect2(0.35, 0.55, 0.30, 0.30))
			print("DIAG2 DONE")
			ts.quit(0)
