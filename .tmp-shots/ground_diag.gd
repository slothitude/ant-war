extends SceneTree

## GROUND lane diagnostic harness (12-13) — NOT part of the battery.
## Windowed (never headless): renders the REAL SurfaceStage terrain + single
## rig at the SHIPPED terrain_resolution (512), then toggles the grey-mountain
## suspects one at a time and measures pixels.
##   A baseline wide/close · B normal map off · C shadows off · D both off
## Each frame prints mean RGB of a mountain rect + a field rect so the
## diagnosis is measured, not eyeballed.
## Run: godot --path . --script res://.tmp-shots/ground_diag.gd

const SurfaceStageScript := preload("res://scripts/presentation/surface_stage.gd")
const WCScript := preload("res://scripts/world/world_controller.gd")

var wc
var cam: Camera3D
var shooter: Shooter
var gmat: StandardMaterial3D
var sun: DirectionalLight3D


func _initialize() -> void:
	wc = WCScript.new()
	wc.name = "DiagWC"
	root.add_child(wc)

	var terrain_mesh := MeshInstance3D.new()
	terrain_mesh.name = "TerrainMesh"
	root.add_child(terrain_mesh)
	wc.terrain_mesh = terrain_mesh
	var s := DirectionalLight3D.new()
	s.name = "DirectionalLight"
	root.add_child(s)
	wc.directional_light = s
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	root.add_child(we)
	wc.environment = we
	var ground := StaticBody3D.new()
	ground.name = "GroundCollision"
	root.add_child(ground)
	wc.ground_collision = ground

	# The noise rig, verbatim from WC._initialize.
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
	wc.terrain_resolution = 512   # the SHIPPED resolution (not the harness 128)

	SurfaceStageScript.generate_terrain(wc)
	SurfaceStageScript.setup_single_rig(wc)
	gmat = wc.terrain_mesh.material_override
	sun = wc.directional_light

	_print_height_stats()

	cam = Camera3D.new()
	cam.fov = 75.0
	cam.current = true
	root.add_child(cam)

	shooter = Shooter.new()
	shooter.tree_script = self
	root.add_child(shooter)


func aim_wide() -> void:
	# South edge looking north across the whole field: far field up top,
	# ridge silhouettes low in frame (the evidence frame's composition).
	cam.position = Vector3(0, 42, 92)
	cam.rotation_degrees = Vector3(-28, 0, 0)


func aim_close() -> void:
	# Low camera just north of the ridge crest: near-ground read.
	cam.position = Vector3(0, 10, 55)
	cam.rotation_degrees = Vector3(-38, 0, 0)


func _print_height_stats() -> void:
	var res: int = wc.terrain_resolution
	var mn: float = wc.heightmap[0]
	var mx: float = wc.heightmap[0]
	var sum: float = 0.0
	for h in wc.heightmap:
		mn = minf(mn, h)
		mx = maxf(mx, h)
		sum += h
	var mean: float = sum / wc.heightmap.size()
	# Slope distribution: |N x Z| dot UP percentiles over the same map.
	var cell_x: float = float(wc.terrain_size.x) / res
	var dots: Array[float] = []
	for z in range(0, res, 4):
		for x in range(0, res, 4):
			var xl: float = wc.heightmap[z * res + max(x - 1, 0)]
			var xr: float = wc.heightmap[z * res + min(x + 1, res - 1)]
			var zu: float = wc.heightmap[max(z - 1, 0) * res + x]
			var zd: float = wc.heightmap[min(z + 1, res - 1) * res + x]
			var n := Vector3(xl - xr, 2.0 * cell_x, zu - zd).normalized()
			dots.append(n.dot(Vector3.UP))
	dots.sort()
	var pick := func(p: float) -> float:
		return dots[clampi(int(p * float(dots.size() - 1)), 0, dots.size() - 1)]
	print("[diag] height min=", snappedf(mn, 0.01), " max=", snappedf(mx, 0.01),
		" mean=", snappedf(mean, 0.01))
	print("[diag] slope dot(N,UP) p05=", snappedf(pick.call(0.05), 3),
		" p25=", snappedf(pick.call(0.25), 3),
		" p50=", snappedf(pick.call(0.50), 3),
		" p75=", snappedf(pick.call(0.75), 3),
		" p95=", snappedf(pick.call(0.95), 3))


## Mean RGB of a fractional rect of the current viewport, for measured color.
func region_mean(rx: float, ry: float, rw: float, rh: float) -> Color:
	var img := root.get_texture().get_image()
	var w := img.get_width()
	var h := img.get_height()
	var x0 := int(rx * float(w))
	var y0 := int(ry * float(h))
	var x1 := clampi(int((rx + rw) * float(w)), x0 + 1, w)
	var y1 := clampi(int((ry + rh) * float(h)), y0 + 1, h)
	var r: float = 0.0
	var g: float = 0.0
	var b: float = 0.0
	var n: int = 0
	for y in range(y0, y1, 3):
		for x in range(x0, x1, 3):
			var c := img.get_pixel(x, y)
			r += c.r
			g += c.g
			b += c.b
			n += 1
	return Color(r / float(n), g / float(n), b / float(n))


class Shooter:
	extends Node
	var tree_script: Variant
	var stage := 0

	func _process(_delta: float) -> void:
		stage += 1
		var ts = tree_script
		if stage == 6:
			ts.aim_wide()
		elif stage == 12:
			ts.shot("diagA_wide_base", Rect2(0.30, 0.10, 0.40, 0.22),
				Rect2(0.40, 0.72, 0.25, 0.22))
		elif stage == 16:
			ts.aim_close()
		elif stage == 22:
			ts.shot("diagA_close_base", Rect2(0.30, 0.10, 0.40, 0.22),
				Rect2(0.40, 0.60, 0.25, 0.25))
			ts.gmat.normal_enabled = false
		elif stage == 28:
			ts.shot("diagB_wide_nonormal", Rect2(0.30, 0.10, 0.40, 0.22),
				Rect2(0.40, 0.72, 0.25, 0.22))
		elif stage == 32:
			ts.aim_close()
		elif stage == 38:
			ts.shot("diagB_close_nonormal", Rect2(0.30, 0.10, 0.40, 0.22),
				Rect2(0.40, 0.60, 0.25, 0.25))
			ts.gmat.normal_enabled = true
			ts.sun.shadow_enabled = false
		elif stage == 44:
			ts.shot("diagC_wide_noshadow", Rect2(0.30, 0.10, 0.40, 0.22),
				Rect2(0.40, 0.72, 0.25, 0.22))
		elif stage == 48:
			ts.aim_close()
		elif stage == 54:
			ts.shot("diagC_close_noshadow", Rect2(0.30, 0.10, 0.40, 0.22),
				Rect2(0.40, 0.60, 0.25, 0.25))
			ts.gmat.normal_enabled = false
		elif stage == 60:
			ts.shot("diagD_wide_bare", Rect2(0.30, 0.10, 0.40, 0.22),
				Rect2(0.40, 0.72, 0.25, 0.22))
			print("DIAG SHOTS DONE")
			ts.quit(0)

	func _exit_tree() -> void:
		pass


func shot(shot_name: String, field_rect: Rect2, mount_rect: Rect2) -> void:
	var img := root.get_texture().get_image()
	var path := "res://.tmp-shots/%s.png" % shot_name
	img.save_png(path)
	var f := region_mean(field_rect.position.x, field_rect.position.y,
		field_rect.size.x, field_rect.size.y)
	var m := region_mean(mount_rect.position.x, mount_rect.position.y,
		mount_rect.size.x, mount_rect.size.y)
	print("[diag] ", shot_name,
		" field=", int(f.r * 255), ",", int(f.g * 255), ",", int(f.b * 255),
		" mount=", int(m.r * 255), ",", int(m.g * 255), ",", int(m.b * 255))
