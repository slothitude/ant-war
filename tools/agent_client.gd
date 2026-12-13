extends SceneTree

## agent_client — THE EXAMPLE AGENT (N5 build 3): documentation-by-example of
## the pure-HTTP agent loop every external agent copies.
##
##   1. start the arena server (one terminal):
##        godot --headless --path . --script res://scripts/server/ant_war_server.gd
##   2. run this client (another terminal):
##        godot --headless --path . --script res://tools/agent_client.gd
##        (optional override: -- base=http://127.0.0.1:9000)
##
## THE LOOP: boot -> POST /battle (stock vs stock, live) -> GET /war/{id}/text
## every 2 s (the radar read) -> issue ONE order_move for a side-A worker
## (walk it to the nearest known food) -> keep reading the feed until the
## referee decides -> GET /war/{id}/report -> print -> exit 0.
##
## Exit codes: 0 = battle completed and the report printed; 1 = the server was
## unreachable, a request failed, or the battle did not decide within the
## client's wait budget (660 s > the arena's 6-minute battle max, so this is
## practically unreachable).

const DEFAULT_BASE := "http://127.0.0.1:8920"
const POLL_INTERVAL := 2.0        # seconds between war-feed reads
const MAX_WAIT_SEC := 660.0       # > BATTLE_MAX_TICKS / TICK_RATE (6 min)
const REQUEST_TIMEOUT := 30.0

var _base := DEFAULT_BASE
var _req: HTTPRequest = null
var _battle_id := ""
var _deadline_msec := 0


func _initialize() -> void:
	for raw in OS.get_cmdline_user_args():
		var pair := String(raw)
		var eq := pair.find("=")
		if eq > 0 and pair.substr(0, eq) == "base":
			_base = pair.substr(eq + 1)
	_req = HTTPRequest.new()
	_req.timeout = REQUEST_TIMEOUT
	root.add_child(_req)
	_deadline_msec = Time.get_ticks_msec() + int(MAX_WAIT_SEC * 1000.0)
	_run()  # async: the loop keeps processing while we await


func _run() -> void:
	# One frame first: HTTPRequest.request() needs the root window inside the
	# active tree (issuing from the _initialize stack fails ERR_UNCONFIGURED).
	await process_frame
	print("AGENT-CLIENT: base=%s" % _base)
	# --- 1. health ----------------------------------------------------------
	var r := await _request("GET", "/health")
	if not _expect(r, 200):
		return
	print("AGENT-CLIENT: server up — %s" % r.raw)

	# --- 2. register the battle (stock vs stock, LIVE) ----------------------
	# brain_a/brain_b = null -> both sides run the sim's stock hand laws. A
	# real agent posts its own brain_v0 JSON object here instead.
	var body := JSON.stringify({
		"name_a": "demo-agent",
		"brain_a": null,
		"name_b": "stock-rival",
		"brain_b": null,
		"seed": 7,
		"live": true,
	})
	r = await _request("POST", "/battle", body)
	if not _expect(r, 200):
		return
	_battle_id = str(r.json.get("battle_id", ""))
	print("AGENT-CLIENT: battle %s opened (demo-agent vs stock-rival, live)" % _battle_id)

	# --- 3-4. read the feed, order once, keep reading -----------------------
	var ordered := false
	while Time.get_ticks_msec() < _deadline_msec:
		r = await _request("GET", "/war/%s/text" % _battle_id)
		if not _expect(r, 200):
			return
		var feed := str(r.json.get("text", ""))
		_print_snippet(feed)
		if not ordered:
			ordered = await _order_one_worker(feed)
		var verdict := _verdict(feed)
		if verdict != "":
			print("AGENT-CLIENT: referee verdict -> %s" % verdict)
			break
		await create_timer(POLL_INTERVAL).timeout

	# --- 5. the report -------------------------------------------------------
	r = await _request("GET", "/war/%s/report" % _battle_id)
	if not _expect(r, 200):
		return
	print("AGENT-CLIENT: REPORT " + r.raw)
	if r.json is Dictionary and bool(r.json.get("finished", false)):
		print("AGENT-CLIENT: DONE")
		quit(0)
	else:
		print("AGENT-CLIENT: FAIL (battle did not decide within %.0f s)" % MAX_WAIT_SEC)
		quit(1)


# --- helpers -----------------------------------------------------------------

## One HTTP exchange. Returns {"ok", "code", "json", "raw"}.
func _request(method: String, path: String, body: String = "") -> Dictionary:
	var m := HTTPClient.METHOD_GET if method == "GET" else HTTPClient.METHOD_POST
	var err := _req.request(_base + path, ["Content-Type: application/json"], m, body)
	if err != OK:
		return {"ok": false, "code": 0, "json": null, "raw": "", "error": "request() error %d" % err}
	var res: Array = await _req.request_completed
	var raw := (res[3] as PackedByteArray).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(raw)
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "code": int(res[1]), "json": parsed, "raw": raw,
			"error": "transport result %d" % int(res[0])}
	return {"ok": true, "code": int(res[1]), "json": parsed, "raw": raw}


## Honest failure print + exit 1 (the loop must never hang or lie).
func _expect(r: Dictionary, code: int) -> bool:
	if not bool(r.get("ok", false)) or int(r.get("code", 0)) != code:
		print("AGENT-CLIENT: FAIL — expected HTTP %d, got code %s %s %s" % [
			code, str(r.get("code", 0)), str(r.get("error", "")), str(r.get("raw", ""))])
		quit(1)
		return false
	return true


## THE RADAR READ, printed as a snippet: the TICK line + the colony lines.
func _print_snippet(feed: String) -> void:
	var lines := feed.split("\n", false)
	var shown := 0
	for line in lines:
		var parts := line.split(" ", false)
		if parts.size() > 0 and (parts[0] == "TICK" or parts[0] == "COLONY"):
			print("FEED " + line)
			shown += 1
		if shown >= 3:
			break
	if shown < 3 and lines.size() > 0:
		print("FEED " + str(lines[0]))


## THE ONE ORDER: find a side-A worker and a known food source in the feed,
## then order_move the worker to the food (a real agent would run its whole
## strategy here). Returns true once an order has been issued (attempted).
func _order_one_worker(feed: String) -> bool:
	var worker_id := -1
	var food := Vector2.ZERO  # (x, z) of the first live source on the board
	for line in feed.split("\n", false):
		var parts := line.split(" ", false)
		if parts.size() >= 4 and parts[0] == "ANT" and parts[2] == "A" \
				and parts[3] == "worker" and worker_id < 0:
			worker_id = int(parts[1])
		elif parts.size() >= 4 and parts[0] == "FOOD" and food == Vector2.ZERO:
			var px := line.find("pos=(")
			if px >= 0:
				var coords := line.substr(px + 5).trim_suffix(")").split(",")
				if coords.size() == 2:
					food = Vector2(coords[0].to_float(), coords[1].to_float())
		if worker_id >= 0 and food != Vector2.ZERO:
			break
	if worker_id < 0:
		print("AGENT-CLIENT: no side-A worker on the feed yet — no order")
		return true  # nothing to command; keep reading
	var target := Vector3(food.x, 0.0, food.y) if food != Vector2.ZERO \
		else Vector3(0.0, 0.0, 0.0)
	var body := JSON.stringify({
		"side": "A",
		"api": "order_move",
		"args": [worker_id, [target.x, target.y, target.z]],
	})
	var r := await _request("POST", "/war/%s/order" % _battle_id, body)
	if bool(r.get("ok", false)) and int(r.get("code", 0)) == 200:
		print("AGENT-CLIENT: order accepted — worker %d moves to (%.1f, %.1f) [%s]" % [
			worker_id, target.x, target.z, str(r.json.get("queued", r.raw))])
	else:
		print("AGENT-CLIENT: order refused — " + r.raw)
	return true


## "" while the war still stands; "A=x B=y annihilation" / "tiebreak budget"
## once the referee can decide.
func _verdict(feed: String) -> String:
	var lines := feed.split("\n", false)
	if lines.is_empty():
		return ""
	var head := String(lines[0]).split(" ", false)
	if head.size() < 4 or head[0] != "TICK":
		return ""
	var tick := int(head[1])
	var alive_a := -1
	var alive_b := -1
	for i in range(2, head.size()):
		var kv := String(head[i]).split("=")
		if kv.size() == 2 and kv[0] == "A":
			alive_a = int(kv[1])
		if kv.size() == 2 and kv[0] == "B":
			alive_b = int(kv[1])
	if alive_a == 0 or alive_b == 0:
		return "annihilation at tick %d (A=%d B=%d)" % [tick, alive_a, alive_b]
	if tick >= 7200:
		return "tiebreak budget reached at tick %d" % tick
	return ""
