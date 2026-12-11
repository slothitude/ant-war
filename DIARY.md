# ANT WAR — DIARY

## 2026-12-11 — M1 resuscitation + GSCL integration (that_guy foreman session)

- **The test suite had never run.** Two harness bugs: `add_child()` isn't a
  SceneTree method (parse error on 4.6.1 AND 4.7.1) and `_after_enter_tree`
  is not a `--script` lifecycle callback (the suite hung silently forever).
  Fixed: `root.add_child(...)` + `_initialize()`. M1: **PASS 15/15** —
  first time ever verified.
- **The game had never launched.** Seven 4.7 API breaks ported in
  bootstrap/world_controller/rts_camera (main_scene-as-script, spring_stiffness,
  surface_begin-on-ArrayMesh, light_shadow_*, Sky.mode, hint_albedo,
  CAMERA_MATRIX/LIGHT_DIRECTION, camera .z-on-Vector2, ConcavePolygonShape
  build_faces, fog_mode enum). Verified visually: toon terrain renders.
- **The brain joined the house**: this project is now a GSCL reference —
  docs/GAME_DESIGN.md v2.0 written (six systems, species/castes, pheromones,
  closed-enum per-ant decision law from the that_guy sheriff grammar).
- **d1-2B retired** in the house decision stack; the per-ant decision gates
  will use the same closed-enum grammar (candidates from observed state,
  sub-floor keeps previous task).
- **GMP pipeline adopted**: repo initialized, DIARY law begins, M1-finish
  (selection/orders/benchmark) is the active milestone lane.

Lessons paid for: Godot 4.7 renamed half the 3D API — grep the whole
codebase for dead names BEFORE launching; Bash cwd resets between tool
calls — always absolute paths; the stray C:/Users/aaron/.git swallows
commits from subdirs without their own repo.
