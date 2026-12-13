extends SceneTree

## ant_war_server — THE ARENA SERVER (agent-battle-arena spec sec 3-4, N5
## build 2). A headless Godot process agents connect to over HTTP: register
## brains, play live battles (read the war feed, issue orders mid-war), run
## fast ladder battles, get reports.
##
## BOOT (runs FOREVER until SIGTERM / the shutdown flag — never quits on its
## own):
##   godot --headless --path . --script res://scripts/server/ant_war_server.gd
##
## ROUTES (all responses JSON; CORS open — agents come from anywhere):
##   GET  /health          {"ok", "service", "battles", "capacity", ...}
##   POST /battle          {"name_a","brain_a"|"brain_a":null,"name_b","brain_b",
##                          "seed","live"} -> {"battle_id", ...}
##                         brain_* is ONE brain_v0 JSON object or null (= stock
##                         hand laws). live=true steps the war in real time at
##                         20 Hz; live=false fast-forwards to completion and
##                         auto-reports (ladder_update fires once, on finish).
##   GET  /war/{id}/text   the war feed: world_state_text as {"text": "..."}
##                         (JSON per the all-responses law — the string is the
##                         feed verbatim, one entity per line)
##   GET  /war/{id}/state  report-shape snapshot (pops, food, tick, alive)
##   POST /war/{id}/order  {"side":"A"|"B","api":"order_move","args":[...]}
##                         M4-checked dispatch; errors are honest JSON
##   GET  /war/{id}/report final report (+ ladder updated exactly once)
##   GET  /ladder          the ladder JSON
##   OPTIONS *             CORS preflight -> 204
## Unknown route -> 404 JSON; malformed body/brain -> 400 JSON; full arena ->
## 503 JSON. The server NEVER crashes on malformed input (parse-guarded).
##
## THE ORDER GRAMMAR (args arrays; [x,y,z] is a Vector3):
##   order_move      [ant_id, [x,y,z]]
##   order_attack    [attacker_id, target_id]      (target may be the rival)
##   order_forage    [ant_id]
##   order_defend    [ant_id, [x,y,z]]
##   order_attack_move [ant_id, [x,y,z]]
##   order_dig       [[ant_ids], grid_x, depth_rows]
##   order_dig_cell  [[ant_ids], [cx, cy]]
## M4 LAW: the server enforces side ownership — a side's orders may command
## only that side's living ants (checked in arena_session.order).
##
## BOOT NOTE (deviation, honest): --script requires SceneTree/MainLoop, so the
## file extends SceneTree and the server logic lives in the ArenaServerNode
## inner class (tests spin the node in-tree via ArenaServerNode.new()). Godot
## 4.7.1 ships no HTTPServer class (checked against this binary's ClassDB), so
## HTTP/1.1 is hand-rolled on TCPServer + StreamPeerTCP: one short request per
## connection, Connection: close.
##
## DEPLOYMENT (retromonkey): needs the Godot 4.7.1 binary + this project
## synced; run the boot command under a systemd unit (Restart=always,
## ListenStream not needed — the server binds :8920 itself); Caddy reverse-
## proxies /arena/* -> 127.0.0.1:8920 with CORS passthrough. See the lane
## report for the unit sketch.
##
## No class_name on this file: fresh scripts are not in the project's class
## cache until an editor scan runs (the match_cli law) — consumers preload by
## path: `const ServerScript := preload("res://scripts/server/ant_war_server.gd")`.

var _node = null  # ArenaServerNode — the server, alive on the tree


func _initialize() -> void:
	_node = ArenaServerNode.new()
	_node.name = "ArenaServer"
	root.add_child(_node)
	if not _node.start():
		push_error("ant_war_server: cannot listen on port %d (already bound?) — exiting" % _node.port)
		quit(1)
		return
	process_frame.connect(_on_frame)


## THE SHUTDOWN FLAG IS THE ONLY EXIT: the server runs forever until SIGTERM
## ends the process, or this flag drops (set programmatically, e.g. by a
## test/supervisor) — then quit(0).
func _on_frame() -> void:
	if _node != null and _node.shutdown:
		quit(0)


# --- THE SERVER NODE ---------------------------------------------------------

class ArenaServerNode extends Node:

	const ArenaSessionScript := preload("res://scripts/server/arena_session.gd")
	const RunnerScript := preload("res://scripts/simulation/match_runner.gd")

	const ARENA_PORT := 8920
	const LIVE_SESSIONS := 4          # concurrent battle cap
	const REPORT_TTL_TICKS := 7200    # a finished report is retained this many
	                                  # sim ticks (one battle length) until reaped
	const FAST_TICKS_PER_FRAME := 240 # live=false battles: sim ticks per frame
	const TICK_RATE := 20.0
	const TICK_DT := 1.0 / TICK_RATE
	const MAX_BODY_BYTES := 1048576   # 1 MiB request body cap
	const MAX_HEAD_BYTES := 16384     # request head cap
	const CONN_TIMEOUT_USEC := 8000000  # 8 s for a stalled request

	var port: int = ARENA_PORT
	var ladder_path := "res://ladder.json"
	var shutdown := false             # the ONLY exit signal (boot quits on it)
	var battles_opened := 0
	var sessions: Dictionary = {}     # battle_id -> BattleEntry
	var _next_battle := 1
	var _server: TCPServer = null
	var _conns: Array = []            # Conn refs
	var _last_usec := 0


	func start() -> bool:
		_server = TCPServer.new()
		var err := _server.listen(port, "0.0.0.0")
		if err != OK:
			push_error("ArenaServerNode: listen(%d) failed (%d)" % [port, err])
			return false
		set_process(true)
		return true


	## Orderly stop (tests / supervisors): free every session's sim, drop
	## connections, close the socket. The standalone boot uses the shutdown
	## flag instead; this is the node-level teardown.
	func stop() -> void:
		for id in sessions.keys():
			var entry: BattleEntry = sessions[id]
			if entry.session != null and entry.session.sim != null:
				entry.session.free_sim()
		sessions.clear()
		for c in _conns:
			if c.peer != null:
				c.peer.disconnect_from_host()
		_conns.clear()
		if _server != null:
			_server.stop()


	func _process(delta: float) -> void:
		_accept_connections()
		_pump_connections()
		_tick_sessions(delta)
		_reap_sessions()


	# --- SESSIONS --------------------------------------------------------

	func _tick_sessions(delta: float) -> void:
		var now := Time.get_ticks_usec()
		var frame_delta := 0.0
		if _last_usec > 0:
			frame_delta = float(now - _last_usec) / 1000000.0
		_last_usec = now
		frame_delta = clampf(frame_delta, 0.0, 1.0)  # a stall must never
		                                             # fast-forward a live war
		for id in sessions.keys():
			var entry: BattleEntry = sessions[id]
			var sess = entry.session
			if sess == null:
				continue
			if sess.finished:
				# Retention runs at the LIVE pace for every session: a fast
				# battle's agent still reads its report in wall-clock terms.
				entry.retention_ticks += frame_delta * TICK_RATE
			elif entry.live:
				sess.step(frame_delta)
			else:
				sess.step(float(FAST_TICKS_PER_FRAME) * TICK_DT)
			if sess.finished and not entry.laddered:
				# THE LADDER, exactly once per battle (spec sec 4 v0).
				entry.laddered = true
				RunnerScript.ladder_update(ladder_path, entry.name_a, entry.name_b,
					str(sess.outcome))


	func _reap_sessions() -> void:
		var doomed: Array = []
		for id in sessions.keys():
			var entry: BattleEntry = sessions[id]
			if entry.session != null and entry.session.finished \
					and entry.retention_ticks >= float(REPORT_TTL_TICKS):
				doomed.append(id)
		for id in doomed:
			_reap(id)


	func _reap(id: String) -> void:
		var entry: BattleEntry = sessions.get(id, null)
		if entry == null:
			return
		if entry.session != null and entry.session.sim != null:
			entry.session.free_sim()
		sessions.erase(id)


	## Capacity law: when the arena is full, the OLDEST FINISHED session is
	## reaped (its report has been retained; a new war takes the slot).
	## Returns the reaped id or "" when nothing can be reaped.
	func _reap_oldest_finished() -> String:
		var oldest_id := ""
		var oldest_seq := 2147483647
		for id in sessions.keys():
			var entry: BattleEntry = sessions[id]
			if entry.session != null and entry.session.finished and entry.seq < oldest_seq:
				oldest_seq = entry.seq
				oldest_id = id
		if oldest_id == "":
			return ""
		_reap(oldest_id)
		return oldest_id


	func _entry(id: String) -> BattleEntry:
		var entry: Variant = sessions.get(id, null)
		if entry is BattleEntry:
			return entry
		return null


	# --- HTTP (hand-rolled on TCPServer: 4.7.1 has no HTTPServer) --------

	func _accept_connections() -> void:
		while _server.is_connection_available():
			var peer := _server.take_connection()
			peer.set_no_delay(true)
			_conns.append(Conn.new(peer))


	func _pump_connections() -> void:
		var now := Time.get_ticks_usec()
		for i in range(_conns.size() - 1, -1, -1):
			var c: Conn = _conns[i]
			if c.handled:
				_drop(i)
				continue
			c.peer.poll()
			var status: int = c.peer.get_status()
			if status == StreamPeerTCP.STATUS_ERROR or status == StreamPeerTCP.STATUS_NONE:
				_drop(i)
				continue
			var avail: int = c.peer.get_available_bytes()
			if avail > 0:
				var res: Array = c.peer.get_partial_data(avail)
				if res[0] != OK:
					_drop(i)
					continue
				c.buf.append_array(res[1])
				c.usec = now
			if c.buf.size() > MAX_BODY_BYTES + MAX_HEAD_BYTES:
				_respond(c, 413, {"error": "request exceeds the %d-byte cap" % MAX_BODY_BYTES})
				continue
			if _try_handle(c):
				continue  # responded; dropped next frame
			if now - c.usec > CONN_TIMEOUT_USEC:
				_drop(i)  # a stalled client owes nothing; the socket goes


	func _drop(i: int) -> void:
		var c: Conn = _conns[i]
		if c.peer != null:
			c.peer.disconnect_from_host()
		_conns.remove_at(i)


	func _try_handle(c: Conn) -> bool:
		var head_end := _find_head_end(c.buf)
		if head_end < 0:
			return false
		var head := c.buf.slice(0, head_end).get_string_from_utf8()
		var lines := head.split("\r\n", false)
		if lines.is_empty():
			_respond(c, 400, {"error": "malformed HTTP request head"})
			return true
		var req_parts := String(lines[0]).split(" ", false)
		if req_parts.size() != 3:
			_respond(c, 400, {"error": "malformed HTTP request line"})
			return true
		var method := String(req_parts[0]).to_upper()
		var raw_path := String(req_parts[1])
		var headers: Dictionary = {}
		for i in range(1, lines.size()):
			var h := String(lines[i])
			var colon := h.find(":")
			if colon > 0:
				headers[h.substr(0, colon).strip_edges().to_lower()] = h.substr(colon + 1).strip_edges()
		var content_length := 0
		if headers.has("content-length"):
			content_length = String(headers["content-length"]).to_int()
			if content_length < 0 or content_length > MAX_BODY_BYTES:
				_respond(c, 413, {"error": "request body too large"})
				return true
		var body_start := head_end + 4
		if c.buf.size() < body_start + content_length:
			return false  # the body is still arriving
		var body := c.buf.slice(body_start, body_start + content_length).get_string_from_utf8()
		_route(c, method, raw_path.split("?")[0], body)
		return true


	func _find_head_end(buf: PackedByteArray) -> int:
		var n := buf.size()
		if n < 4:
			return -1
		for i in range(n - 3):
			if buf[i] == 13 and buf[i + 1] == 10 and buf[i + 2] == 13 and buf[i + 3] == 10:
				return i
		return -1


	func _respond(c: Conn, code: int, obj: Variant) -> void:
		var body := JSON.stringify(obj) if code != 204 else ""
		var payload := body.to_utf8_buffer()
		var head := "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\n\r\n" % [
			code, _reason(code), payload.size()]
		c.peer.put_data(head.to_utf8_buffer() + payload)
		c.handled = true


	func _reason(code: int) -> String:
		match code:
			200: return "OK"
			204: return "No Content"
			400: return "Bad Request"
			404: return "Not Found"
			405: return "Method Not Allowed"
			413: return "Payload Too Large"
			503: return "Service Unavailable"
		return "Unknown"


	# --- ROUTES ----------------------------------------------------------

	func _route(c: Conn, method: String, path: String, body: String) -> void:
		if method == "OPTIONS":
			_respond(c, 204, {})  # CORS preflight
			return
		if path == "/health":
			if method != "GET":
				_respond(c, 405, {"error": "/health is GET-only (got %s)" % method})
				return
			_respond(c, 200, {
				"ok": true,
				"service": "ant-war-arena",
				"battles": sessions.size(),
				"capacity": LIVE_SESSIONS,
				"battles_opened": battles_opened,
				"port": port,
			})
			return
		if path == "/battle":
			if method != "POST":
				_respond(c, 405, {"error": "/battle is POST-only (got %s)" % method})
				return
			_h_battle(c, body)
			return
		if path == "/ladder":
			if method != "GET":
				_respond(c, 405, {"error": "/ladder is GET-only (got %s)" % method})
				return
			_respond(c, 200, {"ladder": RunnerScript.load_ladder(ladder_path)})
			return
		if path.begins_with("/war/"):
			var parts := path.split("/", false)  # ["war", id, action]
			if parts.size() != 3:
				_respond(c, 404, {"error": "unknown route %s" % path})
				return
			_h_war(c, method, String(parts[1]), String(parts[2]), body)
			return
		_respond(c, 404, {"error": "unknown route \"%s\" (want /health, /battle, /war/{id}/..., /ladder)" % path})


	func _h_battle(c: Conn, body: String) -> void:
		var data: Variant = JSON.parse_string(body)
		if data == null or not (data is Dictionary):
			_respond(c, 400, {"error": "battle body must be a JSON object"})
			return
		var data_d: Dictionary = data
		var name_a: Variant = data_d.get("name_a", "side_a")
		var name_b: Variant = data_d.get("name_b", "side_b")
		if not (name_a is String) or not (name_b is String):
			_respond(c, 400, {"error": "name_a and name_b must be strings"})
			return
		var brain_a_json := ""
		var brain_b_json := ""
		var brain_a: Variant = data_d.get("brain_a", null)
		var brain_b: Variant = data_d.get("brain_b", null)
		if brain_a != null:
			if not (brain_a is Dictionary):
				_respond(c, 400, {"error": "brain_a must be a brain_v0 JSON object or null (= stock)"})
				return
			brain_a_json = JSON.stringify(brain_a)
		if brain_b != null:
			if not (brain_b is Dictionary):
				_respond(c, 400, {"error": "brain_b must be a brain_v0 JSON object or null (= stock)"})
				return
			brain_b_json = JSON.stringify(brain_b)
		var seed_v: Variant = _http_int(data_d.get("seed", 7))
		if seed_v == null:
			_respond(c, 400, {"error": "seed must be an integer"})
			return
		var live: Variant = data_d.get("live", false)
		if not (live is bool):
			_respond(c, 400, {"error": "live must be true or false"})
			return
		# Capacity: full arena -> reap the oldest finished; none finished -> 503.
		if sessions.size() >= LIVE_SESSIONS and _reap_oldest_finished() == "":
			_respond(c, 503, {"error": "arena full: %d concurrent battles, none finished to reap" % LIVE_SESSIONS})
			return
		var sess = ArenaSessionScript.new()
		var open_res: Dictionary = sess.open(brain_a_json, brain_b_json, int(seed_v))
		if not bool(open_res.get("ok", false)):
			_respond(c, 400, {"error": str(open_res.get("error", "battle failed to open"))})
			return
		var id := "b%d" % _next_battle
		_next_battle += 1
		battles_opened += 1
		var entry := BattleEntry.new()
		entry.id = id
		entry.session = sess
		entry.name_a = str(name_a)
		entry.name_b = str(name_b)
		entry.live = bool(live)
		entry.seq = battles_opened
		sessions[id] = entry
		_respond(c, 200, {
			"battle_id": id,
			"live": entry.live,
			"seed": int(seed_v),
			"names": [entry.name_a, entry.name_b],
			"report_url": "/war/%s/report" % id,
			"text_url": "/war/%s/text" % id,
		})


	func _h_war(c: Conn, method: String, id: String, action: String, body: String) -> void:
		var entry := _entry(id)
		if entry == null:
			_respond(c, 404, {"error": "unknown battle_id \"%s\"" % id})
			return
		var sess = entry.session
		match action:
			"text":
				if method != "GET":
					_respond(c, 405, {"error": "/war/{id}/text is GET-only (got %s)" % method})
					return
				_respond(c, 200, {
					"battle_id": id,
					"tick": int(sess.tick),
					"finished": bool(sess.finished),
					"text": sess.text(),
				})
			"state":
				if method != "GET":
					_respond(c, 405, {"error": "/war/{id}/state is GET-only (got %s)" % method})
					return
				var snap: Dictionary = sess.state_snapshot()
				snap["battle_id"] = id
				_respond(c, 200, snap)
			"report":
				if method != "GET":
					_respond(c, 405, {"error": "/war/{id}/report is GET-only (got %s)" % method})
					return
				if not bool(sess.finished):
					_respond(c, 200, {"battle_id": id, "finished": false, "tick": int(sess.tick)})
					return
				_respond(c, 200, {
					"battle_id": id,
					"name_a": entry.name_a,
					"name_b": entry.name_b,
					"finished": true,
					"winner": str(sess.outcome),
					"report": sess.report_now(),
				})
			"order":
				if method != "POST":
					_respond(c, 405, {"error": "/war/{id}/order is POST-only (got %s)" % method})
					return
				_h_order(c, id, sess, body)
			_:
				_respond(c, 404, {"error": "unknown war route \"%s\" (want text, state, order, report)" % action})


	func _h_order(c: Conn, id: String, sess, body: String) -> void:
		var data: Variant = JSON.parse_string(body)
		if data == null or not (data is Dictionary):
			_respond(c, 400, {"error": "order body must be a JSON object {side, api, args}"})
			return
		var data_d: Dictionary = data
		var side: Variant = data_d.get("side", null)
		var api: Variant = data_d.get("api", null)
		if not (side is String):
			_respond(c, 400, {"error": "side must be \"A\" or \"B\""})
			return
		if not (api is String):
			_respond(c, 400, {"error": "api must be a string (e.g. \"order_move\")"})
			return
		var args: Variant = data_d.get("args", [])
		if not (args is Array):
			_respond(c, 400, {"error": "args must be a JSON array"})
			return
		var res: Dictionary = sess.order(str(side), str(api), args)
		if bool(res.get("ok", false)):
			res["battle_id"] = id
			_respond(c, 200, res)
		else:
			_respond(c, 400, {"battle_id": id, "error": str(res.get("error", "order refused"))})


	func _http_int(value: Variant) -> Variant:
		if value is int:
			return value
		if value is float and absf(value - roundf(value)) < 1e-9:
			return int(roundf(value))
		return null


	# --- wire records (reference semantics: no packed-array-in-dict traps) --

	class Conn:
		var peer: StreamPeerTCP
		var buf := PackedByteArray()
		var usec := 0
		var handled := false

		func _init(p_peer: StreamPeerTCP) -> void:
			peer = p_peer
			usec = Time.get_ticks_usec()


	class BattleEntry:
		var id := ""
		var session = null  # ArenaSession
		var name_a := ""
		var name_b := ""
		var live := false
		var seq := 0
		var retention_ticks := 0.0
		var laddered := false
