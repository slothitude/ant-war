extends SceneTree

## match_cli — the arena command line (spec sec 3/4, milestones N2+N3).
##
##   godot --headless --path . --script res://tools/match_cli.gd -- \
##     brains_a=res://tests/fixtures/brain_v0_sample.json brains_b=stock \
##     seed=7 ticks=12000 name_a=firehill name_b=stock
##
## brain args accept "stock" (no files: both sides run today's hand laws —
## the identity battle) or comma-separated brain_v0 JSON paths; each file
## joins the side's brain set under its declared role. Prints the match
## report as ONE JSON line (agent-parseable), then the ladder line.
## ladder.json lands at the project root by default; override ladder=<path>.
## Exit 0 on a completed match, 1 on a bad brain file.
##
## Both classes load by path (not global class_name): this script runs before
## any editor scan registers new classes in the project's class cache.

const RunnerScript := preload("res://scripts/simulation/match_runner.gd")
const BrainScript := preload("res://scripts/simulation/ant_brain.gd")

const DEFAULT_LADDER := "res://ladder.json"
const STOCK := "stock"

var _ok := true

func _initialize() -> void:
	var args := _parse_args()
	var runner = RunnerScript.new()
	var brains_a: Dictionary = _load_brain_set(str(args.get("brains_a", STOCK)), "A")
	var brains_b: Dictionary = _load_brain_set(str(args.get("brains_b", STOCK)), "B")
	if not _ok:
		print("MATCH: FAIL (bad brain file)")
		quit(1)
		return
	var seed_value: int = int(String(args.get("seed", "7")).to_int())
	var ticks: int = int(String(args.get("ticks", "12000")).to_int())
	var name_a := String(args.get("name_a", "side_a"))
	var name_b := String(args.get("name_b", "side_b"))
	var ladder_path := String(args.get("ladder", DEFAULT_LADDER))
	print("MATCH: %s vs %s  seed=%d ticks=%d  brains_a=%s brains_b=%s" % [
		name_a, name_b, seed_value, ticks,
		str(args.get("brains_a", STOCK)), str(args.get("brains_b", STOCK))])
	var report: Dictionary = runner.run(brains_a, brains_b, seed_value, ticks)
	print(JSON.stringify(report))
	var ladder: Dictionary = RunnerScript.ladder_update(
		ladder_path, name_a, name_b, str(report["winner"]))
	print("LADDER: " + _ladder_line(ladder, name_a) + " | " + _ladder_line(ladder, name_b))
	print("MATCH: DONE")
	quit(0)

func _parse_args() -> Dictionary:
	var args: Dictionary = {}
	for raw in OS.get_cmdline_user_args():
		var pair := String(raw)
		var eq := pair.find("=")
		if eq < 0:
			continue
		args[pair.substr(0, eq)] = pair.substr(eq + 1)
	return args

## "stock" -> {} (no brains: the stock hand laws). Otherwise comma-separated
## brain_v0 files, each loaded under its declared role.
func _load_brain_set(spec: String, side: String) -> Dictionary:
	var spec_clean := spec.strip_edges()
	if spec_clean == "" or spec_clean == STOCK:
		return {}
	var brains: Dictionary = {}
	for path in spec_clean.split(",", false):
		var brain = BrainScript.from_json_file(path.strip_edges())
		if brain == null:
			push_error("match_cli: side %s brain file failed to load: %s" % [side, path])
			_ok = false
			return {}
		brains[brain.role] = brain
	return brains

func _ladder_line(ladder: Dictionary, entry_name: String) -> String:
	if not ladder.has(entry_name):
		return "%s unranked" % entry_name
	var entry: Dictionary = ladder[entry_name]
	return "%s elo=%.1f (%dW %dL %dD)" % [
		entry_name, float(entry["elo"]),
		int(entry["wins"]), int(entry["losses"]), int(entry["draws"])]
