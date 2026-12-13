extends RefCounted

## arena_session — ONE live arena battle (agent-battle-arena spec sec 3, N5
## build 1). The war feed + the M4-checked order grammar, served by
## scripts/server/ant_war_server.gd over HTTP.
##
## THE BOOT mirrors MatchRunner.run exactly — no copies: the runner's own
## helpers (_spawn_board, _spawn_founders, _report, _deaths_of_colony) do the
## board, the opening hands and the report, and this file only drives them.
## Additions over a plain run(): a DigGrid is attached (world_controller's
## boot pattern — the grid is world-side truth carved with boot nests, so
## order_dig is real), and the session steps in REAL TIME at 20 Hz sim time.
##
## DETERMINISM: one session step == exactly one sim tick of fixed TICK_DT,
## the same tick MatchRunner.run drives by hand — a live session and a
## fast-forwarded session replay the same seed byte for byte.
##
## THE M4 LAW (orders): an HTTP agent may command only ITS OWN side's ants.
## Every order's ant ids are checked against the side's colony_id here;
## targets (order_attack) may be anyone — that is war. All dispatch goes
## through the sim's public order APIs only; _count_order audits the calls.
##
## No class_name on purpose: a fresh script is not in the project's class
## cache until an editor scan runs, and headless --script runs never scan
## (the match_cli law) — every consumer preloads by path.

const TICK_RATE := 20.0
const TICK_DT := 1.0 / TICK_RATE
# The live battle clock: 6 minutes of sim time. End = annihilation (the M3
# referee through ColonyAI.check_annihilation) or this budget -> the runner's
# population + economy tiebreak.
const BATTLE_MAX_TICKS := 7200

const RunnerScript := preload("res://scripts/simulation/match_runner.gd")
const BrainScript := preload("res://scripts/simulation/ant_brain.gd")
const ColonyAIScript := preload("res://scripts/simulation/colony_ai.gd")
const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")

# The agent order grammar: the sim's public order APIs an agent may call.
# (order_dig_cell is the underground grammar alongside order_dig's column
# grammar; both are public M4-counted sim APIs.)
const ORDER_APIS: Array[String] = [
	"order_move", "order_attack", "order_forage", "order_defend",
	"order_attack_move", "order_dig", "order_dig_cell",
]

# --- state -------------------------------------------------------------------

var sim = null            # MatchRunner.BrainSim — not in the tree (hermetic)
var col_a = null          # Colony (side A = first added)
var col_b = null          # Colony (side B = second added)
var dig_grid = null       # DigGrid — the world-side soil this session carves
var _runner = null        # MatchRunner instance: the boot/report helpers
var tick := 0             # battle ticks elapsed (sim ticks, 20 Hz)
var finished := false
var outcome := ""         # "" while running; then "A" / "B" / "draw"
var report: Dictionary = {}
var _deaths: Array = []   # ant ids, via the sim's ant_died signal (M3 law)
var _decided_colony := -1
var _mutual := false
var _acc := 0.0           # sim-time accumulator (the live pace)
var _err := ""            # arg-parse error scratch (no try/catch in GDScript)


## Build the battle. brain_a_json / brain_b_json are brain_v0 JSON TEXT (a
## single brain object; its declared role places it in that side's set) or
## "" for the stock hand laws. Returns {"ok": true} or {"ok": false,
## "error": ...} — a broken brain must never silently become the stock brain.
func open(brain_a_json: String, brain_b_json: String, seed: int) -> Dictionary:
	var brains_a: Dictionary = {}
	var brains_b: Dictionary = {}
	var res_a: Variant = _load_brain(brain_a_json, "A")
	if res_a is String:
		return {"ok": false, "error": res_a}
	brains_a = res_a
	var res_b: Variant = _load_brain(brain_b_json, "B")
	if res_b is String:
		return {"ok": false, "error": res_b}
	brains_b = res_b

	_runner = RunnerScript.new()
	seed(seed)  # the sim's only dice is the calm-defend patrol randf()
	sim = RunnerScript.BrainSim.new()
	sim.tick_rate = RunnerScript.TICK_RATE
	sim.world_bounds = Rect2(-RunnerScript.WORLD_HALF, -RunnerScript.WORLD_HALF,
		RunnerScript.WORLD_HALF * 2.0, RunnerScript.WORLD_HALF * 2.0)

	# THE DIG GRID (world_controller's boot pattern, arena cut): the grid is
	# world-side truth; the sim reaches it by injection. Boot nests are carved
	# under each nest so dig orders land in real soil from tick 0.
	dig_grid = DigGridScript.new()
	_carve_boot_nests()
	sim.attach_dig_grid(dig_grid)

	# The standard match setup, mirrored from MatchRunner.run (no copies).
	col_a = sim.add_colony(RunnerScript.MATCH_NEST_A, RunnerScript.START_FOOD,
		RunnerScript.GRANARY_CAP)
	col_b = sim.add_colony(RunnerScript.MATCH_NEST_B, RunnerScript.START_FOOD,
		RunnerScript.GRANARY_CAP)
	sim.brains_by_colony[int(col_a.colony_id)] = brains_a
	sim.brains_by_colony[int(col_b.colony_id)] = brains_b
	sim.add_ai_driver(ColonyAIScript.new(sim, col_a, ColonyAIScript.DEFAULT_DIFFICULTY))
	sim.add_ai_driver(ColonyAIScript.new(sim, col_b, ColonyAIScript.DEFAULT_DIFFICULTY))
	for ai in sim.ai_drivers:
		ai.war_open_tick = ColonyAIScript.WAR_MIN_TICKS  # the arena's forage window
	_runner._spawn_board(sim, seed)
	if seed % 2 == 1:
		_runner._spawn_founders(sim, col_b)   # the fair coin: seed parity
		_runner._spawn_founders(sim, col_a)   # flips the boot order
	else:
		_runner._spawn_founders(sim, col_a)
		_runner._spawn_founders(sim, col_b)
	sim.ant_died.connect(func(ant_id: int) -> void: _deaths.append(ant_id))
	return {"ok": true, "seed": seed}


## Boot nests: the world_controller's recipe narrowed to the arena's nests —
## an entrance shaft + one brood chamber each. Grid col c sits at sim x c-32
## (DigGrid.WIDTH x CELL centred on the sim plane), so MATCH_NEST_A (-26) is
## col 6 and MATCH_NEST_B (+26) is col 58 — the same mapping the sim's
## dig_column_at uses.
func _carve_boot_nests() -> void:
	for col in [dig_column_for_x(RunnerScript.MATCH_NEST_A.x),
			dig_column_for_x(RunnerScript.MATCH_NEST_B.x)]:
		dig_grid.dig_line(col, 0, col, 4)
		dig_grid.chamber(col - 4, 4, 8, 3)

## Sim x -> the grid column under it (the sim's own mapping).
func dig_column_for_x(sim_x: float) -> int:
	if dig_grid == null:
		return -1
	return clampi(floori((sim_x + float(dig_grid.WIDTH) * float(dig_grid.CELL) * 0.5)
		/ float(dig_grid.CELL)), 0, int(dig_grid.WIDTH) - 1)


## Load one side's brain: "" -> {} (stock laws). A JSON text of one brain_v0
## object; validation is delegated to AntBrain.from_dict after cheap
## pre-checks so the honest error names the real fault.
func _load_brain(brain_json: String, side: String) -> Variant:
	var clean := brain_json.strip_edges()
	if clean == "":
		return {}  # stock
	var parsed: Variant = JSON.parse_string(clean)
	if parsed == null:
		return "brain %s is not valid JSON" % side
	if not (parsed is Dictionary):
		return "brain %s must be a brain_v0 JSON object (got %s)" % [side, _type_name(parsed)]
	var format := str((parsed as Dictionary).get("format", ""))
	if format != BrainScript.FORMAT_ID:
		return "brain %s: unsupported format \"%s\" (want \"%s\")" % [
			side, format, BrainScript.FORMAT_ID]
	var brain = BrainScript.from_dict(parsed)
	if brain == null:
		# from_dict pushed the specific fault; this 400-class error is honest
		# about the authority that rejected the file.
		return "brain %s rejected by AntBrain.from_dict — not a valid brain_v0" % side
	return {str(brain.role): brain}


## THE LIVE PACE: advance real delta; each whole TICK_DT is exactly one sim
## tick. Returns the ticks advanced.
func step(delta: float) -> int:
	if finished:
		return 0
	_acc += delta
	var advanced := 0
	while _acc >= TICK_DT and not finished:
		_acc -= TICK_DT
		_advance_tick()
		advanced += 1
	return advanced


## One tick: drive the sim by hand (the hermetic headless law — a session
## never shares ticks with the engine clock), then the referee.
func _advance_tick() -> void:
	sim._physics_process(TICK_DT)
	tick += 1
	var annih: int = ColonyAIScript.check_annihilation(sim)
	if annih >= 0:
		_decided_colony = annih
		_finish()
		return
	if ColonyAIScript.is_colony_annihilated(sim, col_a) \
			and ColonyAIScript.is_colony_annihilated(sim, col_b):
		_mutual = true
		_finish()
		return
	if tick >= BATTLE_MAX_TICKS:
		_finish()


## THE REFEREE: the runner's own report (winner by annihilation, else the
## population + economy tiebreak over the budget).
func _finish() -> void:
	finished = true
	report = _runner._report(sim, col_a, col_b, _deaths, tick, _decided_colony, _mutual)
	outcome = str(report.get("winner", "draw"))


## THE WAR FEED: the whole battle as one plain txt string (one entity per
## line). The agent's radar read.
func text() -> String:
	if sim == null:
		return ""
	return RunnerScript.world_state_text(sim, tick)


## Report-shape snapshot while the war runs (pops, food, tick, alive); the
## same keys the final report carries.
func state_snapshot() -> Dictionary:
	if sim == null:
		return {}
	return {
		"tick": tick,
		"finished": finished,
		"winner": outcome,
		"survivors": {
			"a_total": _runner._living_for(sim, int(col_a.colony_id)),
			"b_total": _runner._living_for(sim, int(col_b.colony_id)),
		},
		"food_a": float(col_a.granary.food),
		"food_b": float(col_b.granary.food),
		# Honest v0: the sim cannot attribute digs per colony yet — never
		# invented (the MatchRunner report law).
		"dug_a": 0,
		"dug_b": 0,
		"kills_a": _runner._deaths_of_colony(sim, _deaths, int(col_b.colony_id)),
		"kills_b": _runner._deaths_of_colony(sim, _deaths, int(col_a.colony_id)),
	}


## The final report; before completion an honest unfinished marker.
func report_now() -> Dictionary:
	if not finished:
		return {"finished": false, "tick": tick}
	return report


## Release the sim (a BrainSim is a Node — the server's reaper calls this so
## a reaped session leaks nothing).
func free_sim() -> void:
	if sim != null and is_instance_valid(sim):
		sim.free()
	sim = null
	dig_grid = null


# --- ORDERS (the M4 gate) ----------------------------------------------------

## Dispatch one agent order to this side's ants. Returns {"ok": true, ...}
## or {"ok": false, "error": ...} — errors are honest and route to the agent
## as 400-class JSON.
func order(side_name: String, api: String, args: Array) -> Dictionary:
	_err = ""
	if finished:
		return {"ok": false, "error": "battle finished at tick %d — orders are closed" % tick}
	var cid := _colony_id_for(side_name)
	if cid < 0:
		return {"ok": false, "error": "unknown side \"%s\" (want \"A\" or \"B\")" % str(side_name)}
	if not ORDER_APIS.has(api):
		return {"ok": false, "error": "unknown api \"%s\" (want one of: %s)" % [
			str(api), ", ".join(ORDER_APIS)]}
	if not (args is Array):
		return {"ok": false, "error": "args must be a JSON array"}

	match api:
		"order_move":
			if args.size() != 2:
				return _bad_args(api, 2, args.size())
			var ant_id: Variant = _own_ant(args[0], cid, side_name)
			if ant_id == null: return _err_dict()
			var target: Variant = _vec3_arg(args[1], "args[1] target")
			if target == null: return _err_dict()
			return {"ok": true, "api": api, "side": side_name, "ant_id": ant_id,
				"applied": sim.order_move(ant_id, target)}
		"order_attack":
			if args.size() != 2:
				return _bad_args(api, 2, args.size())
			var attacker: Variant = _own_ant(args[0], cid, side_name)
			if attacker == null: return _err_dict()
			var target_id: Variant = _int_arg(args[1], "args[1] target_id")
			if target_id == null: return _err_dict()
			# THE TARGET may be anyone — that is war; only the COMMANDED ant
			# is ownership-checked (the sim validates the target itself).
			return {"ok": true, "api": api, "side": side_name, "ant_id": attacker,
				"applied": sim.order_attack(attacker, target_id)}
		"order_forage":
			if args.size() != 1:
				return _bad_args(api, 1, args.size())
			var ant_id: Variant = _own_ant(args[0], cid, side_name)
			if ant_id == null: return _err_dict()
			return {"ok": true, "api": api, "side": side_name, "ant_id": ant_id,
				"applied": sim.order_forage(ant_id)}
		"order_defend":
			if args.size() != 2:
				return _bad_args(api, 2, args.size())
			var ant_id: Variant = _own_ant(args[0], cid, side_name)
			if ant_id == null: return _err_dict()
			var post: Variant = _vec3_arg(args[1], "args[1] post")
			if post == null: return _err_dict()
			return {"ok": true, "api": api, "side": side_name, "ant_id": ant_id,
				"applied": sim.order_defend(ant_id, post)}
		"order_attack_move":
			if args.size() != 2:
				return _bad_args(api, 2, args.size())
			var ant_id: Variant = _own_ant(args[0], cid, side_name)
			if ant_id == null: return _err_dict()
			var target: Variant = _vec3_arg(args[1], "args[1] target")
			if target == null: return _err_dict()
			return {"ok": true, "api": api, "side": side_name, "ant_id": ant_id,
				"applied": sim.order_attack_move(ant_id, target)}
		"order_dig":
			if args.size() != 3:
				return _bad_args(api, 3, args.size())
			var diggers: Variant = _own_ants(args[0], cid, side_name)
			if diggers == null: return _err_dict()
			var grid_x: Variant = _int_arg(args[1], "args[1] grid_x")
			if grid_x == null: return _err_dict()
			var depth: Variant = _int_arg(args[2], "args[2] depth_rows")
			if depth == null: return _err_dict()
			var queued: int = sim.order_dig(diggers, grid_x, depth)
			return {"ok": true, "api": api, "side": side_name, "queued": queued}
		"order_dig_cell":
			if args.size() != 2:
				return _bad_args(api, 2, args.size())
			var diggers: Variant = _own_ants(args[0], cid, side_name)
			if diggers == null: return _err_dict()
			var cell: Variant = _vec2i_arg(args[1], "args[1] cell")
			if cell == null: return _err_dict()
			var queued: int = sim.order_dig_cell(diggers, cell)
			return {"ok": true, "api": api, "side": side_name, "queued": queued}
	return {"ok": false, "error": "unhandled api \"%s\"" % str(api)}  # unreachable


func _colony_id_for(side_name: String) -> int:
	if sim == null:
		return -1
	var key := str(side_name).to_upper()
	if key == "A":
		return int(col_a.colony_id)
	if key == "B":
		return int(col_b.colony_id)
	return -1


## THE OWNERSHIP CHECK: the commanded ant must be a LIVING ant of the
## ordering side's colony. Anything else is refused by name.
func _own_ant(value: Variant, cid: int, side_name: String) -> Variant:
	var ant_id: Variant = _int_arg(value, "ant id")
	if ant_id == null:
		return null
	var ant = sim.get_ant(ant_id)
	if ant == null or not ant.is_alive:
		_err = "ant %d is not a living ant in this battle" % int(ant_id)
		return null
	if int(ant.colony_id) != cid:
		_err = "ant %d belongs to the rival colony — the M4 law: an agent commands only its own side's ants" % int(ant_id)
		return null
	return ant_id


func _own_ants(value: Variant, cid: int, side_name: String) -> Variant:
	if not (value is Array):
		_err = "ant ids must be a JSON array of ints (got %s)" % _type_name(value)
		return null
	var ids: Array = []
	for item in value:
		var ant_id: Variant = _own_ant(item, cid, side_name)
		if ant_id == null:
			return null
		ids.append(ant_id)
	return ids


# --- arg parse helpers (parse-guard; the server never crashes on junk) -------

func _int_arg(value: Variant, what: String) -> Variant:
	if value is int:
		return value
	if value is float and absf(value - roundf(value)) < 1e-9:
		return int(roundf(value))
	return _fail("%s must be an integer (got %s)" % [what, _type_name(value)])


func _vec3_arg(value: Variant, what: String) -> Variant:
	if not (value is Array) or (value as Array).size() != 3:
		return _fail("%s must be [x, y, z] (got %s)" % [what, _type_name(value)])
	var out := Vector3.ZERO
	for i in 3:
		var n: Variant = (value as Array)[i]
		if not (n is float or n is int):
			return _fail("%s must hold numbers (got %s)" % [what, _type_name(n)])
		if i == 0:
			out.x = float(n)
		elif i == 1:
			out.y = float(n)
		else:
			out.z = float(n)
	return out


func _vec2i_arg(value: Variant, what: String) -> Variant:
	if not (value is Array) or (value as Array).size() != 2:
		return _fail("%s must be [x, y] grid cell (got %s)" % [what, _type_name(value)])
	var x: Variant = _int_arg((value as Array)[0], what + "[0]")
	if x == null: return null
	var y: Variant = _int_arg((value as Array)[1], what + "[1]")
	if y == null: return null
	return Vector2i(x, y)


func _fail(msg: String) -> Variant:
	_err = msg
	return null


func _err_dict() -> Dictionary:
	return {"ok": false, "error": _err}


func _bad_args(api: String, want: int, got: int) -> Dictionary:
	return {"ok": false, "error": "%s wants %d args (got %d)" % [api, want, got]}


func _type_name(value: Variant) -> String:
	if value == null:
		return "null"
	return type_string(typeof(value))
