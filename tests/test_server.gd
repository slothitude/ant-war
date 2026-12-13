extends SceneTree

## Server acceptance tests (N5 gate): the arena server spun headless IN-TREE
## on the TEST port, driven with real HTTPRequest nodes — health, the full
## live loop (register -> war text -> order accepted -> wrong-side rejected),
## honest 400s on malformed brains, fast-battle completion with the ladder
## file updated, and two concurrent sessions coexisting.
## Run with (a server already bound to the ARENA port does not clash — this
## suite uses TEST_PORT):
##   godot --headless --path . --script res://tests/test_server.gd
## Expected output: SERVER TESTS: PASS

const TEST_PORT := 8921
const ServerScript := preload("res://scripts/server/ant_war_server.gd")
const RunnerScript := preload("res://scripts/simulation/match_runner.gd")
const LADDER_TMP := "user://test_server_ladder.json"
const OVERALL_DEADLINE_MSEC := 120000
const FAST_REPORT_TIMEOUT_MSEC := 45000

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []
var server = null            # ServerScript.ArenaServerNode
var _req: HTTPRequest = null
var live_id := ""


func _initialize() -> void:
	DirAccess.remove_absolute(LADDER_TMP)  # a fresh ladder file for this run
	server = ServerScript.ArenaServerNode.new()
	server.name = "TestArenaServer"
	server.port = TEST_PORT
	server.ladder_path = LADDER_TMP
	root.add_child(server)
	if not server.start():
		print("SERVER TESTS: FAIL (cannot bind test port %d)" % TEST_PORT)
		quit(1)
		return
	run_tests()  # async; the SceneTree keeps processing while we await


func run_tests() -> void:
	# One frame first: the first HTTPRequest.request() must land after the
	# root window is inside the active tree (a request issued inside the
	# _initialize stack fails with ERR_UNCONFIGURED).
	await process_frame
	print("=== ANT WAR SERVER TESTS ===")

	await test_health_and_honest_404s()
	if _out_of_time(): return
	await test_malformed_inputs_are_honest_400s()
	if _out_of_time(): return
	await test_live_loop()
	if _out_of_time(): return
	await test_two_sessions_coexist()
	if _out_of_time(): return
	await test_fast_battle_completion_updates_ladder()
	if _out_of_time(): return
	await test_live_report_is_honest()
	if _out_of_time(): return
	await test_stop_frees_everything()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("SERVER TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("SERVER TESTS: FAIL")
		quit(1)


# --- house-style asserts -----------------------------------------------------

func assert_true(condition: bool, test_name: String, message: String = "") -> void:
	test_count += 1
	if condition:
		passed_count += 1
		print("[PASS] " + test_name)
	else:
		failed_tests.append(test_name + ": " + message)
		print("[FAIL] " + test_name + " - " + message)


func _out_of_time() -> bool:
	if Time.get_ticks_msec() > OVERALL_DEADLINE_MSEC:
		assert_true(false, "test_overall_deadline", "suite exceeded %d ms" % OVERALL_DEADLINE_MSEC)
		return true
	return false


# --- HTTP helpers: one real request over the loopback ------------------------

func _http(method: String, path: String, body: String = "") -> Dictionary:
	if _req == null:
		_req = HTTPRequest.new()
		_req.timeout = 15.0
		root.add_child(_req)
	var m := HTTPClient.METHOD_GET if method == "GET" else HTTPClient.METHOD_POST
	var err := _req.request(
		"http://127.0.0.1:%d%s" % [TEST_PORT, path],
		["Content-Type: application/json"], m, body)
	if err != OK:
		return {"ok": false, "code": 0, "json": null, "raw": "", "error": "request() error %d" % err}
	var res: Array = await _req.request_completed
	var raw := (res[3] as PackedByteArray).get_string_from_utf8()
	return {
		"ok": int(res[0]) == HTTPRequest.RESULT_SUCCESS,
		"code": int(res[1]),
		"json": JSON.parse_string(raw),
		"raw": raw,
		"error": "",
	}


## The parsed body as a Dictionary ({} when it was not an object) — every
## field access below goes through this so a null body can never abort a
## coroutine mid-suite.
func _jobj(r: Dictionary) -> Dictionary:
	var j: Variant = r.get("json", null)
	return j if j is Dictionary else {}


func _open_battle(body: Dictionary) -> Dictionary:
	return await _http("POST", "/battle", JSON.stringify(body))


func _sleep(sec: float) -> void:
	await create_timer(sec).timeout


func _first_worker_of(feed: String, side: String) -> int:
	for line in feed.split("\n", false):
		var parts := line.split(" ", false)
		if parts.size() >= 5 and parts[0] == "ANT" and parts[2] == side \
				and parts[3] == "worker":
			return int(parts[1])
	return -1


func _feed_has_tick(r: Dictionary) -> bool:
	return str(_jobj(r).get("text", "")).find("TICK") >= 0


# --- 1. health + honest 404/405 ---------------------------------------------

func test_health_and_honest_404s() -> void:
	var r := await _http("GET", "/health")
	assert_true(r.ok and r.code == 200, "test_health_200", r.raw)
	var j := _jobj(r)
	assert_true(bool(j.get("ok", false)) and str(j.get("service", "")) == "ant-war-arena" \
		and j.has("battles"), "test_health_shape", r.raw)

	r = await _http("GET", "/no-such-route")
	assert_true(r.code == 404 and _jobj(r).has("error"),
		"test_unknown_route_404_json", r.raw)

	r = await _http("GET", "/war/does-not-exist/text")
	assert_true(r.code == 404 and _jobj(r).has("error"),
		"test_unknown_battle_404", r.raw)

	r = await _http("POST", "/health", "{}")
	assert_true(r.code == 405 and _jobj(r).has("error"),
		"test_wrong_method_405_health", r.raw)

	r = await _http("GET", "/battle")
	assert_true(r.code == 405 and _jobj(r).has("error"),
		"test_wrong_method_405_battle", r.raw)


# --- 2. malformed input -> honest 400-class JSON -----------------------------

func test_malformed_inputs_are_honest_400s() -> void:
	var r := await _http("POST", "/battle", "this is not json")
	assert_true(r.code == 400 and _jobj(r).has("error"),
		"test_malformed_body_400", r.raw)

	r = await _open_battle({"brain_a": "nope"})
	assert_true(r.code == 400 and _jobj(r).has("error"),
		"test_brain_a_wrong_type_400", r.raw)

	r = await _open_battle({"brain_a": {"format": "brain_v9", "role": "worker"}})
	assert_true(r.code == 400 and str(_jobj(r).get("error", "")).find("brain") >= 0,
		"test_malformed_brain_400_honest", r.raw)

	r = await _open_battle({"brain_b": {"format": "brain_v0", "role": "boss",
		"inputs": ["a"], "layers": [1, 1], "outputs": ["IDLE"],
		"weights": {"l0": [[0.0]]}, "biases": {"l0": [0.0]}}})
	assert_true(r.code == 400 and str(_jobj(r).get("error", "")).find("B") >= 0,
		"test_bad_brain_role_400_names_side", r.raw)

	r = await _open_battle({"live": "yes"})
	assert_true(r.code == 400 and _jobj(r).has("error"),
		"test_bad_live_type_400", r.raw)

	# A refused battle must not leave a session behind.
	r = await _http("GET", "/health")
	assert_true(int(_jobj(r).get("battles", -1)) == 0,
		"test_refused_battles_leave_no_session", r.raw)


# --- 3. THE FULL LIVE LOOP ---------------------------------------------------

func test_live_loop() -> void:
	var r := await _open_battle({"name_a": "server-test-a", "brain_a": null,
		"name_b": "server-test-b", "brain_b": null, "seed": 7, "live": true})
	assert_true(r.code == 200 and str(_jobj(r).get("battle_id", "")) != "",
		"test_live_battle_opens", r.raw)
	if r.code != 200:
		return
	live_id = str(_jobj(r)["battle_id"])

	await _sleep(0.6)  # a few live ticks pass (20 Hz sim time)

	r = await _http("GET", "/war/%s/text" % live_id)
	assert_true(r.code == 200 and _feed_has_tick(r),
		"test_war_text_has_tick", r.raw.substr(0, 200))

	var feed := str(_jobj(r).get("text", ""))
	var a_worker := _first_worker_of(feed, "A")
	var b_worker := _first_worker_of(feed, "B")
	assert_true(a_worker >= 0 and b_worker >= 0, "test_feed_shows_both_sides",
		"a=%d b=%d" % [a_worker, b_worker])
	if a_worker < 0 or b_worker < 0:
		return

	# THE WRONG-SIDE ORDER (the M4 gate): side B cannot command A's ant.
	var calls_before := _order_count("order_move")
	r = await _http("POST", "/war/%s/order" % live_id, JSON.stringify({
		"side": "B", "api": "order_move", "args": [a_worker, [0.0, 0.0, 0.0]]}))
	assert_true(r.code == 400 and str(_jobj(r).get("error", "")).length() > 0,
		"test_wrong_side_order_rejected", r.raw)
	assert_true(_order_count("order_move") == calls_before,
		"test_rejected_order_never_counts", "order_move count moved")

	# The honest accept: side A commands its own ant (and so does B).
	r = await _http("POST", "/war/%s/order" % live_id, JSON.stringify({
		"side": "A", "api": "order_move", "args": [a_worker, [0.0, 0.0, 0.0]]}))
	assert_true(r.code == 200 and bool(_jobj(r).get("ok", false)),
		"test_side_a_order_accepted", r.raw)
	r = await _http("POST", "/war/%s/order" % live_id, JSON.stringify({
		"side": "B", "api": "order_move", "args": [b_worker, [0.0, 0.0, 0.0]]}))
	assert_true(r.code == 200 and bool(_jobj(r).get("ok", false)),
		"test_side_b_order_accepted", r.raw)
	assert_true(_order_count("order_move") == calls_before + 2,
		"test_accepted_orders_count_in_m4_audit",
		"count=%d want=%d" % [_order_count("order_move"), calls_before + 2])

	# Honest refusals around the grammar.
	r = await _http("POST", "/war/%s/order" % live_id, JSON.stringify({
		"side": "A", "api": "order_nuke", "args": []}))
	assert_true(r.code == 400 and str(_jobj(r).get("error", "")).find("unknown api") >= 0,
		"test_unknown_api_400", r.raw)
	r = await _http("POST", "/war/%s/order" % live_id, JSON.stringify({
		"side": "A", "api": "order_move", "args": [a_worker]}))
	assert_true(r.code == 400 and str(_jobj(r).get("error", "")).find("args") >= 0,
		"test_bad_arg_count_400", r.raw)
	r = await _http("POST", "/war/%s/order" % live_id, JSON.stringify({
		"side": "C", "api": "order_forage", "args": [a_worker]}))
	assert_true(r.code == 400 and str(_jobj(r).get("error", "")).find("side") >= 0,
		"test_unknown_side_400", r.raw)

	# The war-state snapshot exists mid-battle (report shape).
	r = await _http("GET", "/war/%s/state" % live_id)
	var snap := _jobj(r)
	assert_true(r.code == 200 and snap.has("survivors") and snap.has("tick") \
		and snap.has("food_a"), "test_state_snapshot_report_shape", r.raw.substr(0, 200))


func _order_count(api: String) -> int:
	var entry: Variant = server.sessions.get(live_id, null)
	if entry == null or entry.session == null or entry.session.sim == null:
		return -1
	return int(entry.session.sim.order_api_calls.get(api, 0))


# --- 4. two concurrent sessions coexist --------------------------------------

func test_two_sessions_coexist() -> void:
	var r := await _open_battle({"name_a": "co-a", "name_b": "co-b", "seed": 11,
		"live": true})
	assert_true(r.code == 200 and str(_jobj(r).get("battle_id", "")) != live_id,
		"test_second_battle_distinct_id", r.raw)
	if r.code != 200:
		return
	var second := str(_jobj(r)["battle_id"])
	var t1 := await _http("GET", "/war/%s/text" % live_id)
	var t2 := await _http("GET", "/war/%s/text" % second)
	assert_true(t1.code == 200 and t2.code == 200 \
		and _feed_has_tick(t1) and _feed_has_tick(t2),
		"test_two_sessions_both_feed", "")
	var health := await _http("GET", "/health")
	assert_true(int(_jobj(health).get("battles", 0)) >= 2,
		"test_health_counts_both", health.raw)


# --- 5. fast battle completes, ladder file updates, report retained ----------

func test_fast_battle_completion_updates_ladder() -> void:
	var r := await _open_battle({"name_a": "fast-a", "name_b": "fast-b",
		"seed": 7, "live": false})
	assert_true(r.code == 200 and str(_jobj(r).get("battle_id", "")) != "",
		"test_fast_battle_opens", r.raw)
	if r.code != 200:
		return
	var fast_id := str(_jobj(r)["battle_id"])

	# Poll for the auto-report (fast-forward finishes it in a blink; the cap
	# is generous because a full-budget tiebreak is still a finish).
	var deadline := Time.get_ticks_msec() + FAST_REPORT_TIMEOUT_MSEC
	var report: Dictionary = {}
	while Time.get_ticks_msec() < deadline:
		r = await _http("GET", "/war/%s/report" % fast_id)
		if _jobj(r).get("finished", false) == true:
			report = _jobj(r)
			break
		await _sleep(0.25)
	assert_true(not report.is_empty(), "test_fast_battle_finishes", "timeout")
	if report.is_empty():
		return
	var rep: Dictionary = report.get("report", {})
	assert_true(rep.has("winner") and rep.has("ticks") and rep.has("survivors") \
		and rep.has("kills_a"), "test_fast_report_shape", r.raw.substr(0, 200))
	assert_true(["A", "B", "draw"].has(str(rep.get("winner", ""))),
		"test_fast_report_winner_enum", str(rep.get("winner", "?")))

	# THE LADDER FILE: updated exactly once, with both names registered.
	var ladder: Dictionary = RunnerScript.load_ladder(LADDER_TMP)
	assert_true(ladder.has("fast-a") and ladder.has("fast-b"),
		"test_ladder_file_has_names", str(ladder.keys()))
	var rec_a: Dictionary = ladder.get("fast-a", {})
	var rec_b: Dictionary = ladder.get("fast-b", {})
	var games_a := int(rec_a.get("wins", 0)) + int(rec_a.get("losses", 0)) \
		+ int(rec_a.get("draws", 0))
	var games_b := int(rec_b.get("wins", 0)) + int(rec_b.get("losses", 0)) \
		+ int(rec_b.get("draws", 0))
	assert_true(games_a == 1 and games_b == 1,
		"test_ladder_records_exactly_one_battle",
		"a=%s b=%s" % [str(rec_a), str(rec_b)])
	# Exactly once: the two entries must be point-conservative (one ELO update).
	assert_true(absf(float(rec_a.get("elo", 0.0)) + float(rec_b.get("elo", 0.0)) - 3000.0) < 1e-6,
		"test_ladder_elo_points_conserved", str(rec_a) + " / " + str(rec_b))

	r = await _http("GET", "/ladder")
	assert_true(r.code == 200 \
		and (_jobj(r).get("ladder", {}) as Dictionary).has("fast-a"),
		"test_ladder_route_serves_the_file", r.raw.substr(0, 200))

	# THE REPORT IS RETAINED: still there after completion.
	r = await _http("GET", "/war/%s/report" % fast_id)
	assert_true(r.code == 200 and bool(_jobj(r).get("finished", false)),
		"test_report_retained_after_finish", r.raw.substr(0, 120))


# --- 6. the live battle's report is honest before completion ------------------

func test_live_report_is_honest() -> void:
	var r := await _http("GET", "/war/%s/report" % live_id)
	var j := _jobj(r)
	assert_true(r.code == 200 and j.has("finished"),
		"test_live_report_has_finished_flag", r.raw.substr(0, 120))
	if not j.has("finished"):
		return
	if bool(j["finished"]):
		assert_true(j.has("winner") and j.has("report"),
			"test_finished_live_report_shape", r.raw.substr(0, 200))
	else:
		assert_true(int(j.get("tick", -1)) >= 0,
			"test_unfinished_live_report_has_tick", r.raw.substr(0, 120))


# --- 7. orderly teardown frees every session ---------------------------------

func test_stop_frees_everything() -> void:
	server.stop()
	assert_true(server.sessions.is_empty(), "test_stop_clears_sessions", "")
	# The listener went down with it (a fresh HTTP call here would just
	# connect-refuse; introspection asserts the same fact without noise).
	assert_true(server._server == null or not server._server.is_listening(),
		"test_stop_closed_listener", "")
