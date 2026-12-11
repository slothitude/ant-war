# ANT WAR — context for agents

- This is **ANT WAR**: a Godot real-time biological strategy game
  (project.godot, Godot 4.7). Every ant is an individually simulated entity.
- Godot exe used for builds/tests:
  `C:/Users/aaron/godot-adk-graph-editor/test_env/Godot_v4.7.1-stable_win64.exe`
- Tests: `tests/test_m1.gd` (SceneTree script) — run headless:
  `godot --headless --path . --script res://tests/test_m1.gd`
  Expected: `M1 TESTS: PASS` (15 tests). Harness repaired 2026-12-11
  (root.add_child + _initialize entry) by the that_guy foreman.
- `C:/Users/aaron/ants` is a DIFFERENT, older project — do not confuse them.
