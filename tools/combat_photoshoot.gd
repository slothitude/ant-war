extends SceneTree

## COMBAT PHOTO SHOOT (dev tool): boots the real game, takes command,
## then parks the cutaway camera on soldiers to capture —
##   gun_1_closeup : an extreme close-up of a soldier's gun mounting
##   gun_2_firing  : the moment a tracer is in flight
##   gun_3_impact  : a beat later (impact/second shot)
## Run WINDOWED (not headless — this needs a real render):
##   godot --path . --script res://tools/combat_photoshoot.gd
## Frames land in .tmp-shots/ as PNGs.

const ANT_STATE := preload("res://scripts/simulation/ant_state.gd")
const OUT_DIR := "res://.tmp-shots"

var _t := 0.0
var _phase := "boot"        # boot -> command -> closeup -> war -> done
var _wc                     # WorldController
var _hero                    # the soldier being photographed
var _impact_t := -1.0
var _last_shot_t := -10.0
var _shots: Array[String] = []
var _incited := false
var _snapped_war := false
var _toggle_t := -1.0
var _vault_t := -1.0


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/bootstrap.tscn")
	root.add_child(scene.instantiate())
	process_frame.connect(_frame)


func _frame() -> void:
	var delta := root.get_process_delta_time()
	_t += delta
	# hard timeout: never haunt the machine
	if _t > 120.0:
		_finish()
		return
	if int(_t * 2.0) != int((_t - delta) * 2.0):
		var wc_probe = _find_world_controller()
		var shots_n := -1
		if wc_probe != null and wc_probe.simulation != null 				and wc_probe.simulation.has_method("get_projectiles"):
			shots_n = wc_probe.simulation.get_projectiles().size()
		print("t=%.1f phase=%s wc=%s title=%s shots=%d" % [
			_t, _phase, wc_probe != null,
			wc_probe != null and wc_probe.title_shown, shots_n])
	match _phase:
		"boot":
			_wc = _find_world_controller()
			if _wc != null and _wc.title_shown:
				_take_command()
				_phase = "closeup"
		"closeup":
			# gun positioning: the tightest shot on any live soldier
			var soldier = _pick_soldier(false)
			if soldier == null:
				return
			_hero = soldier
			_aim_camera(soldier.position, 5.0)
			if _t > 20.0:   # let the smoothing settle on the close-up
				_snap("gun_1_closeup")
				# ground close-up: park the lens on bare terrain
				_aim_camera(Vector3(30.0, 0.0, 6.0), 4.0)
				_snap("ground_closeup")
				_phase = "war"
		"war":
			# INCITE: once, march every soldier of the first colony at the
			# nearest enemy soldier — public order APIs only (M4 law) — so
			# the rifles open up while the camera is parked.
			# DIAGNOSTIC RUN: war NOT incited — clean ground frames
			# follow a fighting soldier ON THE TERRAIN (RTS rig); snap
			# when a shot is in the air
			var fighter = _pick_soldier(true)
			if fighter != null:
				_hero = fighter
				_aim_rts(fighter.position)
			if not _snapped_war and _t - _last_shot_t > 1.5:
				_snap("war_1_surface")
				_snapped_war = true
				_toggle_t = _t + 2.0
			var sim = _wc.simulation
			if sim != null and sim.has_method("get_projectiles"):
				var shots: Array = sim.get_projectiles()
				if not shots.is_empty() and _t - _last_shot_t > 1.5:
					_snap("gun_2_firing")
					_last_shot_t = _t
					_impact_t = _t + 0.35
			# then flip to the buried vault and snap the underground mode
			if _snapped_war and _toggle_t > 0.0 and _t >= _toggle_t:
				_wc._toggle_view_camera()
				_toggle_t = -1.0
				_vault_t = _t + 3.0
			if _vault_t > 0.0 and _t >= _vault_t:
				_snap("war_2_vault")
				_finish()


func _find_world_controller():
	# recursive: bootstrap nests the controller somewhere under the scene
	var stack := [root.get_child(root.get_child_count() - 1)]
	while not stack.is_empty():
		var n = stack.pop_back()
		if n != null and "title_shown" in n and "cutaway" in n:
			return n
		stack.append_array(n.get_children())
	return null


func _take_command() -> void:
	paused = false                     # the title gate IS the pause
	_wc.title_shown = false
	var overlay = _wc.get_node_or_null("TitleOverlay")
	if overlay != null:
		overlay.queue_free()


## Incite the war: every soldier of colony A attack-moves at the enemy
## nest; every soldier of colony B defends at its own nest mouth. Public
## order APIs only — the same laws an LLM agent plays by (M4).
func _incite_war() -> void:
	if _wc == null or _wc.simulation == null:
		return
	var sim = _wc.simulation
	var cols: Array = sim.colonies.values()
	if cols.size() < 2:
		return
	var nest_a = cols[0].nest_position
	var nest_b = cols[1].nest_position
	for ant in sim.ants.values():
		if not ant.is_alive or int(ant.caste) != int(ANT_STATE.Caste.SOLDIER):
			continue
		if int(ant.colony_id) == int(cols[0].colony_id):
			sim.order_attack_move(ant.id, nest_b)
		else:
			sim.order_defend(ant.id, nest_a)
	print("PHOTO: war incited")


func _pick_soldier(fighting: bool):
	if _wc == null or _wc.simulation == null:
		return null
	var best = null
	for ant in _wc.simulation.ants.values():
		if not ant.is_alive or int(ant.caste) != int(ANT_STATE.Caste.SOLDIER):
			continue
		if fighting:
			if int(ant.task) != int(ANT_STATE.Task.ATTACK):
				continue
			return ant   # first fighting soldier wins
		if best == null:
			best = ant
	return best


## Drive the cutaway camera THROUGH its state (position lerps to this in
## CutawayCamera._process — direct position writes would fight it).
func _aim_camera(sim_pos: Vector3, dist: float) -> void:
	if _wc == null or _wc.cut_cam == null:
		return
	var proj: Vector3 = _wc._project_ant_position(sim_pos)
	_wc.cut_cam.focus_x = proj.x
	_wc.cut_cam.focus_y = proj.y
	_wc.cut_cam.target_dist = dist


func _aim_rts(sim_pos: Vector3) -> void:
	if _wc == null or _wc.rts_camera == null:
		return
	var world: Vector3 = _wc._project_ant_position(sim_pos)
	_wc.rts_camera.focus_on(world, true)


func _snap(name: String) -> void:
	if _shots.has(name):
		return
	var img := root.get_texture().get_image()
	if img == null:
		return
	var path := "%s/%s.png" % [OUT_DIR, name]
	img.save_png(path)
	_shots.append(name)
	print("PHOTO: saved ", name)


func _finish() -> void:
	print("PHOTO SHOOT DONE: ", ", ".join(_shots))
	quit(0)
