extends SceneTree

## Intro movie state-machine tests (run headless):
##   godot --headless --path . --script res://tests/test_intro.gd
## Expected output: INTRO TESTS: PASS
##
## The drawing itself is verified by the human visual gate (captures); these
## tests pin the SEQUENCE + SKIP laws that must never regress:
##   - act clock advances per tick at PANEL_SECONDS rate
##   - panels advance in order, finishing the last one emits finished ONCE
##   - the skip law: click() finishes immediately, exactly once
##   - after finish, tick is inert (no double-emit, no further advance)

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []

const IntroScript := preload("res://scripts/presentation/intro_panels.gd")


func _initialize() -> void:
	print("=== ANT WAR INTRO MOVIE TESTS ===")
	test_act_rate()
	test_panel_order_and_finish_signal()
	test_skip_law()
	test_inert_after_finish()
	print("\n=== RESULTS ===")
	print("passed %d/%d" % [passed_count, test_count])
	if passed_count == test_count:
		print("INTRO TESTS: PASS")
	else:
		for f in failed_tests:
			print("[FAIL] " + f)
		print("INTRO TESTS: FAIL")
	quit(1 if passed_count != test_count else 0)


func _mk():  # untyped return: global class cache predates intro_panels.gd (DigGrid law)
	var intro = IntroScript.new()
	root.add_child(intro)
	return intro


func _check(cond: bool, name: String) -> void:
	test_count += 1
	if cond:
		passed_count += 1
	else:
		failed_tests.append(name)


## tick(dt) advances act by dt / PANEL_SECONDS.
func test_act_rate() -> void:
	var intro = _mk()
	var before: float = intro.act
	intro.tick(1.0)
	_check(absf(intro.act - before - 1.0 / intro.PANEL_SECONDS) < 1e-5,
			"act advances at 1/PANEL_SECONDS per second")
	_check(intro.panel == 0, "first tick does not advance the panel")
	if not intro.is_queued_for_deletion():
		intro.free()


## Panels advance in order; completing the last emits finished exactly once.
func test_panel_order_and_finish_signal() -> void:
	var intro = _mk()
	var fired: Array[int] = []
	intro.finished.connect(func() -> void: fired.append(1))
	for p in range(intro.PANELS):
		_check(intro.panel == p, "on panel %d before completion" % p)
		intro.tick(intro.PANEL_SECONDS)   # exactly one panel's worth
	_check(intro.is_done(), "last panel completion finishes the movie")
	_check(fired.size() == 1, "finished fired exactly once")
	if not intro.is_queued_for_deletion():
		intro.free()


## Any click finishes immediately — mid-first-panel, no partial credit.
func test_skip_law() -> void:
	var intro = _mk()
	var fired: Array[int] = []
	intro.finished.connect(func() -> void: fired.append(1))
	intro.tick(0.1)   # a little way into panel 0
	intro.click()
	_check(intro.is_done(), "click finishes the movie")
	_check(fired.size() == 1, "skip fires finished once")
	var again = _mk()
	again.tick(intro.PANEL_SECONDS * 2.5)   # deep into panel 2
	again.click()
	_check(again.is_done(), "click finishes from a later panel too")
	if not again.is_queued_for_deletion():
		again.free()
	if not intro.is_queued_for_deletion():
		intro.free()


## After finish, tick and click are inert: no second signal, no state change.
func test_inert_after_finish() -> void:
	var intro = _mk()
	var fired: Array[int] = []
	intro.finished.connect(func() -> void: fired.append(1))
	intro.click()
	var panel_at: int = intro.panel
	intro.tick(10.0)
	intro.click()
	intro.click()
	_check(fired.size() == 1, "no double-finish from tick+clicks after done")
	_check(intro.panel == panel_at, "panel frozen after done")
	if not intro.is_queued_for_deletion():
		intro.free()
