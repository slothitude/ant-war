extends Node3D

## HUD LAB — verification scene for the RA2-style HUD skeleton (scripts/ui/hud.gd).
## Dark 3D backdrop (plane + sun) + a FAKE simulation stub (RefCounted) holding
## real AntState objects so the HUD renders live-looking numbers.
##
## Run windowed + capture:  godot --path . res://scenes/hud_lab.tscn -- --shot
## Captures 1 frame at t=1.0 to C:/Users/aaron/qwen4/.tmp-hud.png then quits.

const SHOT_PATH: String = "C:/Users/aaron/qwen4/.tmp-hud.png"


class FakeSim:
	extends RefCounted
	## Minimal mirror of AntSimulation's public fields the HUD polls.
	## NOTE: no granary/food_stored and no larvae/eggs on purpose — exercises
	## the HUD's guarded "missing API" paths.
	var ants: Dictionary = {}
	var tick_rate: float = 20.0
	var tick_count: int = 0
	var simulation_time: float = 0.0


var _stub: FakeSim


func _ready() -> void:
	_build_world()
	_build_stub()
	_build_hud()
	print("HUD LAB READY — ants=%d" % _stub.ants.size())
	if "--shot" in OS.get_cmdline_user_args():
		_capture()


func _process(delta: float) -> void:
	# Keep the stub feeling live for the capture.
	if _stub != null:
		_stub.tick_count += 1
		_stub.simulation_time += delta
		var i := 0
		for a in _stub.ants.values():
			i += 1
			if a.task == AntState.Task.FORAGE:
				a.position.x += sin(_stub.simulation_time * 1.5 + i) * delta * 1.2
				a.position.z += cos(_stub.simulation_time * 1.1 + i) * delta * 1.2


# ------------------------------------------------------------------ 3D ---

func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.03, 0.03, 0.025)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.45, 0.40, 0.33)
	e.ambient_light_energy = 0.5
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	sun.light_energy = 1.1
	sun.light_color = Color(1.0, 0.93, 0.80)
	sun.shadow_enabled = true
	add_child(sun)

	var plane := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(60, 60)
	plane.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.12, 0.08)
	mat.roughness = 1.0
	mesh.material = mat
	add_child(plane)

	var cam := Camera3D.new()
	cam.position = Vector3(4, 13, 15)
	cam.rotation_degrees = Vector3(-48, 10, 0)
	cam.fov = 60.0
	add_child(cam)


# ------------------------------------------------------------ fake sim ---

func _build_stub() -> void:
	_stub = FakeSim.new()
	var specs: Array[Dictionary] = [
		{"sp": AntState.Species.FIRE, "ca": AntState.Caste.WORKER,
			"task": AntState.Task.FORAGE, "pos": Vector3(-5, 0, 2)},
		{"sp": AntState.Species.FIRE, "ca": AntState.Caste.WORKER,
			"task": AntState.Task.FORAGE, "pos": Vector3(-3, 0, 4)},
		{"sp": AntState.Species.FIRE, "ca": AntState.Caste.SOLDIER,
			"task": AntState.Task.DEFEND, "pos": Vector3(0, 0, 0)},
		{"sp": AntState.Species.CARPENTER, "ca": AntState.Caste.WORKER,
			"task": AntState.Task.DIG, "pos": Vector3(3, 0, -2)},
		{"sp": AntState.Species.CARPENTER, "ca": AntState.Caste.WORKER,
			"task": AntState.Task.NURSE, "pos": Vector3(1, 0, -4)},
		{"sp": AntState.Species.LEAF_CUTTER, "ca": AntState.Caste.WORKER,
			"task": AntState.Task.IDLE, "pos": Vector3(5, 0, 3)},
	]
	var id := 1
	for s in specs:
		var ant := AntState.new(id, s["sp"], s["ca"], s["pos"], 0)
		ant.set_task(s["task"], s["pos"] + Vector3(2, 0, 1))
		_stub.ants[id] = ant
		id += 1


# ----------------------------------------------------------------- HUD ---

func _build_hud() -> void:
	var hud := GameHud.new()
	add_child(hud)
	hud.setup(_stub, Callable())  # visuals provider not needed in the lab
	var sids: Array[int] = [1, 3, 5]
	var sdet: Array[String] = [
		"Fire · worker · hp 80",
		"Fire · soldier · hp 160",
		"Leaf Cutter · worker · hp 90",
	]
	hud.set_selection(sids, sdet)


func _capture() -> void:
	await get_tree().create_timer(1.0).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(SHOT_PATH)
	print("HUD SHOT: err=%s size=%s path=%s" % [err, img.get_size(), SHOT_PATH])
	get_tree().quit(0)
