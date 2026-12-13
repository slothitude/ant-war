# ANT WAR — DIARY

## 2026-12-11 — M1 FINISHED: selection, orders, kernel visuals, benchmark

**M1-finish gates: GREEN.** `test_m1.gd` PASS ×2 consecutive (16/16),
`test_m1_sel.gd` PASS ×2 consecutive (17/17), `--import` exit 0 with 0
errors, 25 s headless game run with 0 script/shader errors.

**Built:**
- Selection core in the kernel: `AntSimulation.pick_ant_at(pos, radius)`
  (nearest living ant, -1 if none) — testable headless. The world layer
  raycasts the ground and hands the hit point to the kernel.
- Orders: RMB → one `order_move(ant_id, target)` per selected ant (already
  sim-driven; the plumbing is now exercised by tests).
- SelectionRing: found via `../SelectionRing` (it was looked up as a child
  of WorldController and never found), scaled 2×, material applied, and it
  now RIDES the selected ant every frame; hides on deselect/death.
- Kernel ant translated to `scripts/presentation/ant_visual.gd` from the
  proven `qwen4/.tmp-minproj/ant_min.gd`: sphere-chain body (abdomen/petiole/
  thorax/head) + eyes + antennae + 6 sphere-chain legs, tripod gait driven by
  AntState speed, per-species shell tint, shared mesh/material caches
  (~112 instances/ant, 40 ants). Visuals follow AntState x/z each frame; y is
  the world layer's terrain projection (the sim is a flat y=0 world).
- Benchmark: `tests/bench_m1.gd` — 40 ants, 200 ticks (10 sim-seconds) with
  periodic move orders, prints avg/min FPS-equivalent.
- New suite `tests/test_m1_sel.gd` (pick radius/dead/nearest, order plumbing,
  reorder after arrival, kernel-rig build, visual-follows-AntState).

**Benchmark (Rog, headless, Godot 4.7.1):** 40 ants, 10 sim-seconds,
wall ~0.02–0.03 s, avg tick 0.106–0.129 ms, max tick ~0.3 ms.
FPS-equivalent (ticks/s): **avg 7539 / min 6205** on the final gated run;
3 runs ranged avg 7539–9162, min 6205–8772. ~370× real-time headroom at 40 ants.

**Bugs the milestone flushed out (all fixed):**
- `test_unique_ids` never actually ran — `Array.deduplicate()` doesn't exist
  in Godot 4; it script-errored before asserting, so "15/15" was hollow on
  test 1. Rewrote with a set. Suite is honestly 16/16 now.
- Selection raycast EXCLUDED the ground it was masked to hit — selection
  could never fire. Ring lookup was `get_node_or_null("SelectionRing")` from
  a sibling — never found either.
- Signals were connected AFTER `_spawn_initial_ants` — the 40 spawned ants
  emitted into the void: zero visual nodes ever existed.
- `ant_visual.gd` was dead weight: `%BodyRoot` unique-name lookups with no
  unique names in ant.tscn, and a 2-arg `update_from_simulation` called with
  6 args (per-frame runtime errors). Replaced with the kernel translation.
- Selection-ring shader used Godot-3 `CAMERA_MATRIX` → failed to compile
  once the lookup fix let it load. Now `INV_VIEW_MATRIX` (as the terrain
  shader already does).
- **The battlefield was flat.** `terrain_size.x / terrain_resolution` is
  int/int = `200/512` = 0 in GDScript: every terrain vertex sampled noise at
  (0,0) and every `get_height_at` divided by zero → `lerp(…, inf)` = NaN →
  all 40 ants spawned at NaN y (thousands of `is_finite` rejections). Float
  division restores the heightmap and honest spawn heights.
- Headless `--script` runs enter `_initialize` before the root window is in
  a tree: `_ready` never fires, so `AntVisual` builds its rig lazily inside
  `update_from_simulation` (idempotent).

**Deviations/notes for the owner:**
- `ant_toon_shader.gdshader` and `terrain_toon_shader.gdshader` still carry
  the Godot-3 `CAMERA_MATRIX` — they are referenced NOWHERE (world_controller
  builds its shaders from inline strings) so I left them; delete or port.
- RMB does double duty: press = move order (world) AND orbit-start (camera).
  An orbit drag also issues one order at press point. Fine for M1; disambiguate
  (click vs drag) before M4's order matrix.
- Sim clamps y to 0 (`_integrate_movement`); visuals ride terrain via the
  world projection. If M2 wants true 3D positions, the sim needs a height
  input, not the visual layer.
- The stray `C:/Users/aaron/.git` home repo does NOT own this project —
  ants has its own repo (master, origin set). Changes are uncommitted, owner
  decides when to commit.

Lessons paid for: the 2× gate is a TRUTH gate, not a formality — the old
suite "passed" with a test that never ran; chase every is_finite/script-error
line to its root even when the gate is green; int/int division bites silently
in Godot (0, not 0.39) and turned a heightmap into NaN; when a headless
`--script` SceneTree skips `_ready`, lazy-build beats tree-entrance
assumptions.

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

## 2026-12-12 — XIII presentation pass (terrain, ink, fauna)
- **Terrain**: walking_ant_lab now builds a 160x200 m FBM heightfield mesh +
  trimesh collision from the same `terrain_h()` (analytic ground truth).
- **Raycast walking**: the ant's body and every foot raycast the live physics
  scene (`_ray_ground`, capped so foliage never eats feet) — feet climb rocks
  via NatureLoader trimesh colliders. Sway added: tripod-timed roll/yaw/side
  shift, one sway per gait cycle.
- **Real assets**: MegaKit + KayKit glTF scattered via NatureLoader (runtime
  GLTFDocument — this build makes no .import artifacts). Ground-snap = AABB
  bottom on terrain height.
- **XIII look**: all surfaces toon-banded (StandardMaterial3D DIFFUSE_TOON +
  rim, textures preserved) + inverted-hull black outline twins
  (xiii_outline.gdshader), width scaled per asset units.
- **Ant v3**: solid tapering cylinder limbs (femur/tibia) replacing beaded
  sphere chains, knee/foot balls, cylinder mandibles + mouth, body hairs
  (sphere-chain speckles), warm red-brown gaster, outlined.
- **Ground texture**: Blender 5.0.1 headless bake (tools/bake_ground_texture.py,
  EMIT bake, 2048²) -> assets/ground/ground_soil.png, UV-mapped 1:1 over the
  terrain. Regenerate: blender --background --factory-startup --python
  tools/bake_ground_texture.py
- **Creature lab** (agent lane): creature_lab.tscn — procedural beetle
  (tripod, domed elytra) + spider (tetrapod, high-arched knees), same kernel
  laws. 3 captures verified.
- **Fauna inventory** (agent lane): EverythingLibrary FBX loads at runtime via
  FBXDocument (ufbx is compiled into this Godot build; no addon exists to
  install). 187 creatures incl. FireAnt, BlackAnt, stag beetles, tarantula,
  black widow, scorpions, mantis, snails, frogs, lizards. Static meshes, NO
  rigs — per-creature AABBs known (recipe: .tmp-animals-probe4.gd, untracked).
- **Licensing caveat**: none of the 3 packs shipped license files — binaries
  gitignored until owner confirms terms (assets/LICENSES-PENDING.md).
- **Regression**: test_m1 + test_m1_sel suites green (0 FAIL/ERROR) after the
  presentation pass. New files: nature_loader.gd, walking_ant_lab.*, 
  creature_lab.*, xiii_outline.gdshader, tools/bake_ground_texture.py.

## 2026-12-12 (2) — Full-RTS turn: XIII in-game, M2 economy green, fauna live
- **THE TERRAIN GHOST (found + slain)**: the battlefield never rendered — every
  triangle wound counter-clockwise and Godot culls backfaces. We had been
  staring at the SKY'S GROUND HALF (0.15,0.12,0.08 = the "black terrain").
  Fix: clockwise index order. Same law the fauna agent hit in its lab.
  Also: terrain UVs were int/int-divided to (0,0) and the hand-rolled normals
  were horizontal (edge×axis crosses) — both fixed.
- **Terrain material**: custom unshaded splat shader retired →
  StandardMaterial3D + Blender soil bake + DIFFUSE_TOON. Receives REAL sun
  shadows now (ants shadow on the ground). Fog off (XIII = crisp).
- **In-game XIII**: AntVisual upgraded — toon materials (shared cache),
  ink outlines, solid cylinder limbs + knee/foot balls, cylinder mandibles +
  mouth, 12 body hairs, tripod sway (roll/side on the gait clock).
- **Nature scatter**: world_controller scatters the MegaKit/KayKit palette
  (18 trees, giants, bushes, 90 grass, rocks, pebbles...) on get_height_at.
- **FaunaField wired**: 12 FBX species (ants, beetles, spiders, scorpion,
  frog, gecko, mouse, centipede...) as toon+outline props on the terrain;
  wiring = height_fn lambda (fauna API takes (x,z) floats).
- **M2 ECONOMY GREEN (agent lane)**: granary/food_source/brood/queen/colony +
  forage FSM — colony grows 20→40 on food income only; starved larva dies;
  fed larva matures; soldier ×36; M2 LAW asserted in spawn_paid_ant.
  test_m2 83→84 assertions green ×2; M1 suites unaffected.
  Design conflicts recorded: SPECIES_STATS vs doc §2; brood capacity
  placeholder 20 until DIG; larva feeding implemented literally (4/window).
- **HUD (agent lane)**: GameHud (RA2-style sidebar) ready + verified in
  hud_lab; wiring pending (needs bootstrap hook — next turn).
- **Regression**: test_m1 17, test_m1_sel 18, test_m2 84 — PASS, 0 FAIL.
- **Deferred**: terrain texture shimmer (grain aliasing at distance),
  warmer soil tint, HUD wiring, drag-box multi-select, combat lane (M3) on
  top of the now-green economy, underground 2.5D cross-section (owner
  directive: underground base is 2.5D, ants in side profile).

## 2026-12-12 (3) — JAM ENTRY: Miwale Weekly AI Jam #5 (owner entered)
- **Deadline 2026-12-16 17:00.** Theme drops at jam start. AI use mandatory,
  disclosed. Windows build required, browser build bonus. New project only —
  ANT WAR started 12-11 (inside the window; owner accepted the gray zone).
- **Asset licenses VERIFIED**: MegaKit = Quaternius CC0; KayKit FREE 1.0 =
  Kay Lousberg CC0; Everything Library Animals = David O'Reilly CC BY 4.0
  (credit line required, now in assets/LICENSES.md). Packs UN-gitignored and
  committed into the repo (LICENSES-PENDING.md retired).
- **Export pipeline**: Godot 4.7.1 export templates downloading (official
  release mirror) → %LOCALAPPDATA%/Godot/export_templates/.
- Jam slice scope: colony economy (M2 green) + combat (lane running) + enemy
  AI colony + victory/defeat + title/end screen + Windows export.

## 2026-12-12 (4) — THE 2.5D GAME IS ALIVE
- **Tile pass green** (agent): cutaway earth = Zonee Work tiles via 7
  MultiMeshes / 4 textures — olive cobble fill darkening with depth, black
  cave voids, tinted-cobble bedrock (pack has no bedrock art — flagged),
  tile05 lips framing tunnels (D/L/R are rotations of one TOP-edge sprite).
  Two-tone locked: bright toon surface / moody pixel earth. Ink trimmed to
  the cutaway frame (tiles carry their own edges). Tiles runtime-loaded
  ONLY (gitignored, license forbids repos). Lip-on-open-cell bug fixed.
- **First full 2.5D game screenshot**: sky / turf line / TWO nest complexes
  (player col 20, enemy col 44) / cobble earth / ants on the line / HUD live
  (42 adults, 13 foraging, 20 t/s). Zero script errors.
- **Battery**: m1 17 · m1sel 18 · m2 84 · m2b_dig 73 · m3_combat 65 ·
  m3b_ai 91 — PASS, 0 FAIL.
- Jam board left: victory/defeat screen (check_annihilation referee), title
  screen, Windows export (templates installed), itch page + AI disclosure.

## 2026-12-12 (5) — THE PIVOT: ANT WAR becomes the agent battle arena
- **Owner vision (12-12, rapid-fire canon)**: a game FOR AGENTS to play —
  CoC/RA2-style ant war for LLM agents battling on a leaderboard. The
  competitor is a PAIR: human strategist + agent brain-engineer. The agent
  constructs brain_v0 JSON nets (one per role; many brains); seeded
  deterministic brain-vs-brain battles; ELO ladder. Lore: ants miniaturized
  by scientists into ML-robot ants; the game is building/training these
  little ant nets to win; the ants got guns. Theme fit: IT GROWS = the nets
  grow.
- **Spec**: docs/superpowers/specs/2026-12-12-agent-battle-arena-spec.md
  (brain format, scoring seam, match protocol, ladder, milestones N1-N6).
- **Lane fan-out #2**: BRAIN (AntBrain + MatchRunner + ladder + match_cli,
  63 tests) + SCOPE (NNScope + BrainV0, 87 checks, TAB-over-selection).
- **N1 SEAM (the elegant one)**: the sim's gates already build closed-enum
  candidates + confidence scores — a brain just replaces the SCORER.
  AntSimulation._score_threat is the pluggable point; BrainSim overrides
  per colony side; effect mapping lives once (the lane's copied block
  deleted at integration). Stock = byte-identical (battery proves it).
- **LIVE**: match_cli stock-vs-stock seed 7 → winner A, 3161 ticks,
  ladder firehill 1530.5 / stock 1469.5. Agent brains plug in by file.
- **NN SIMULATOR (jam centerpiece)**: TAB over a selection = the brain
  view — weighted lines (thickness=|w|, cool +/warm −), relu ramps /
  softmax curves on node circles, softmax fills, GROW LAW: hidden nodes
  appear at growth 0.5/0.75 (capped +2). Representational nets until a
  brain attaches (labeled on-screen).
- **INTRO rewritten**: "the comic IS the game" — in-engine camera director
  over the live diorama (turf sweep → vault dive → rival war side), lore
  captions, lab/net ink insets, camera restored on handoff.
- **Also this turn**: diorama fan-out landed (soil volume + perspective
  camera + surface dressing, 2402-assert diorama suite), title gate FIXED
  (was unclickable since ship — paused tree ate gui_input), export law
  part 2 (NatureLoader import-pipeline load, fauna via
  FBXDocument.append_from_buffer + keep-mode FBX — every raw-path loader
  now pck-safe, export smoke ZERO errors).
- **Battery**: 12 suites ×2 GREEN (brain 29 · match 34 · nnscope 87 ·
  diorama 2402 · camera 25 · intro 12 · m1 16 · m1sel 17 · m2 83 ·
  m2b_dig 72 · m3_combat 64 · m3b_ai 90).
- **Jam board left**: itch page rewritten (build ant brains · watch them
  war), Qwen-Image cover art (owner's call), itch upload + jam submit
  (owner gate — publish is theirs).

## 2026-12-12 (6) — SLICE C: THE ANTS ARE TANKS (armed + ranged)
- **Owner directive**: "ants are tanks" (Tanks 3D flavor). Lanes TANK-SIM +
  TANK-RIG, disjoint files, cross-verified each other's code mid-flight.
- **Ranged lane (sim)**: Projectile (pure math, straight-line, no RNG —
  determinism law); soldiers fire within 6 m when out of grip range,
  12-tick cooldown, per-ant ranged_cooldown_tick (the one ant_state field).
  Hits flow the EXACT melee damage path (take_damage → _finalize_death →
  carrion/kill identical). Balance: rifle ≈ 6.7 DPS vs grind 32 DPS —
  guns soften the approach, mandibles end it. Workers/queens never fire.
- **Rig lane (presentation)**: blaster-e.glb (scoped rifle, longest in the
  kit, +Z barrel = no re-basis) at GUN_SCALE 2.0 ≈ 67% of body length,
  mounted on the head, rides gait sway; toon + ink outline; caste law
  (soldiers only, _attach_gun returns early otherwise). Tracer pool
  (capsule, 0.5 m, warm gold) driven from sim.get_projectiles() through
  the same 2.5D projection ants use; has_method guard keeps it safe
  pre-sim-lane.
- **Arena freebie**: BrainSim extends AntSimulation → brain-vs-brain
  matches now include gunfights, zero runner edits. match_cli wars are
  armed wars.
- **Battery**: 14 suites ×2 GREEN (ranged 42 · rig 20 · brain 29 ·
  match 34 · nnscope 87 · diorama 2402 · camera 25 · intro 12 ·
  m1 16 · m1sel 17 · m2 83 · m2b_dig 72 · m3_combat 64 · m3b_ai 90).
  Export rebuilt, smoke ZERO errors.
- **Deferred (post-jam)**: territorial capture mode, destructible props,
  enemy AI tiers on the ranged lane.

## 2026-12-12 (7) — TWO MODES: TRUE-3D WAR ABOVE, THE VAULT BELOW
- **Owner canon final**: "there are two modes: ants above ground in a 3d
  ra2 style war. below ground is 2.5d cave and the base builder."
- **SURFACE-3D lane**: SURFACE_3D boot — the old top-down stage returns
  (extracted to surface_stage.gd: terrain 262k verts, scatter, fauna,
  RTS rig) AND the cutaway vault coexists BURIED (CUTAWAY_BURY 0,-40,0).
  ONE lighting rig for both worlds (the env wars end: 1 WE + sun/fill;
  the vault's env/sun strip at boot). Camera law: RTS boots current;
  G toggles; selection auto-follows across modes. Pick/order world→sim
  conversion for the RTS rays.
- **THE JOIN (spec §8)**: sim z > -0.2 → surface ant (terrain height,
  RTS); sim z <= -0.2 → buried vault ant (cutaway mapping). ALL
  projections funnel through _project_ant_position (ring/markers/
  tracers ride it). test_surface3d 53 asserts pin the split law.
- **Integration polish**: G-entry re-frames the vault (focus block
  center, dist 62 — the toggle used to land wherever the intro parked
  the rig); sun 1.9 (one rig serving terrain + vault).
- **TANK SIGHT LAW (separate commit)**: soldiers see to RANGED_RANGE —
  the 6m rifle was DEAD CODE (gate woke at 1.2m; fire only in the last
  0.6m of approach). DEFEND soldiers HOLD AND FIRE (never chase —
  defense solidity; m3b defense tests encoded the old law and now pass
  under the new one).
- **Food Market pack** (Avramania, CC0) committed — food props for the
  granary/markers at next dressing pass.
- **Photos**: gun_1 closeup (blaster-e on soldiers, both colonies
  armed), war_1 terrain war live, war_2 THE VAULT (both nests, inked
  chambers, 20 defenders holding below). Firing/impact frames captured
  mid-lane (re-shoot at final dressing).
- **Battery**: 15 suites ×2 GREEN (surface3d 53 new asserts).
  Export rebuilt, smoke ZERO errors.
- **Deferred**: surface far-shading/mountain read (grey facets at
  distance — toon band vs shadow investigation), enemy-nest sim-offset
  mismatch (predates today), intro v2 on the surface camera.

## 2026-12-12 (8) — TILT WIRED, NO LADDERS, POLYHAVEN SKY+GROUND, WEB BUILD
- **The JOIN closed**: world_controller's ant projection now rides
  SoilVolumeBuilder.cell_to_world — underground ants descend INTO the
  screen on the bent slice (the Pandemonium read, spec §8). The pinned
  x-assert moved to the cell-center law (37.5 not 37.0 — ants stand IN
  their cells).
- **NO LADDERS (owner directive)**: VaultDressing retires the ladder law
  — shafts stay bare ("the ant itself is the ladder"). test_vault flips
  to the no-ladder law. (My filter-based removal scarred the file twice —
  total line + a match-branch orphan — both healed, 18 suites green.)
- **ART (owner picks, PolyHaven CC0)**: sunset_meadow_path HDRI = the
  dusk battlefield sky; rogland_clear_night HDRI banked for a night mode;
  grass_medium_01 triplanar on the terrain (normal map, uv 48). Export
  law applied to all five files (keep-mode raws; smoke 0 errors).
- **Blender scenes intake**: cannon_01 (GEN-1 ANT ARTILLERY — owner
  canon, LOL) + grass_ground .blends (PolyHaven CC0) for the Blender
  scenes lane.
- **README rewritten**: the arena vision, two modes, brain_v0, run
  commands, tech stack.
- **Battery**: 18 suites GREEN (adds test_dig_orders 116, test_vault 239,
  test_surface3d 53, test_world_state 9). Windows + Web exports rebuilt
  from the integrated tree.
- **Deferred to P1 lane**: the chem radar (4 pheromones, relay law,
  scout caste — spec §9, task #9); surface far-shading read.

## 2026-12-12 (9) — P1: THE CHEM RADAR (owner vision, shipped)
- **The field**: PheromoneField — 4 channels (FOOD/ENEMY/HOME/SCOUT),
  2 m cells, deposit clamp 10, multiplicative decay (~12 s fade),
  mass-conserving double-buffered diffusion. NO RNG, NO clock —
  deterministic.
- **THE RELAY LAW**: every ant's staggered perception poll reads the
  field and RE-EMITS sensed chems at 0.15× into its own cell — scent
  hops ant-to-ant, the radio works.
- **THE SCOUT**: new caste (enum appended last), 18 m radar sight
  (RANGED_RANGE × 3), 3×/tick SCOUT deposits, capped at 4 per colony
  (queen lays every 10 s when food allows). THE SWEEP: an idle scout
  self-orders its next radial leg (golden-angle bearing, tick-drifted) —
  scouts never stand; they paint the lines (owner canon "good chem
  lines").
- **THE READ**: the field fills the brain seam's food_ph/enemy_ph/
  home_ph slots + scout_ph — the radar IS the ants' vision input now.
- **THE VIEW**: NN Simulator gains the chem layer (TAB cycles brain →
  chem): four ink heat multiples, 32×32 cached samples per second,
  channel hues (amber/red/green/cyan), field-offline grace.
- War feed reads scouts as "scout". Batteries: 19 suites GREEN
  (pheromone 59 + nnscope 138 new checks). Exports rebuilt (win+web),
  smoke clean.
- **Deferred**: scout bucket in ColonyAI (stock AI doesn't command
  scouts yet — the sweep gives them autonomy), chem gradients feeding
  steering, night mode with the banked HDRI.

## 2026-12-12 (10) — THE WALL: every law green, both exports clean
- **DIAG-FORAGE root cause**: the alarm hold was "2 s by documentation,
  forever by implementation" — an alarm permanently consumed a worker's
  order (freeze → no forage → the colony starved while a source sat
  10 m away). Fixed: alarm suspension is edge-triggered with expiry —
  stand-down RESUMES the suspended order (task + target + forage phase).
- **test_chem_loop 11/11**: the life-loop proof — GO 8.5 m · COLLECT
  1.6 carried · STORE 43.2 in the granary · ATTACK both checks · all
  four chems lit (FOOD trail / ENEMY fight / HOME nest / SCOUT sweep)
  · brain inputs read the field · deterministic replay.
- **TRACE-DEFENSE root cause**: the sequel raid — 40 ticks after the
  bell quieted, the WAR bucket launched a conquest of the passive
  neighbor and the recalled defense squad became the raid column.
  Fixed: WAR_QUIET_AFTER_ALARM_TICKS = 1200 (home bleeds → peace for
  60 s; pure-peace raids untouched, open at tick 0). m3b 90/90 ×2.
- **POLISH landed**: the GREY MOUNTAINS SOLVED — they were the
  procedural sky's ground hemisphere showing beyond the map, never
  terrain; sunset panorama properly wired; grass uv 48→2 (mip collapse
  was the diary's old "shimmer"); ground switched to the owner's
  grass_ground bake; night mode on N (rogland HDRI, dim cool sun);
  gen-1 cannon turret variant live (Blender 5.0 path configured — the
  .blend now imports).
- **Export law hardened once more**: keep-mode for polyhaven +
  blender-scenes raws; the PIZ-compressed EXR normal re-saved
  uncompressed via headless Blender (runtime decode declined it).
  BOTH exports rebuilt: Windows + Web, smoke ZERO errors.
- **Battery**: 21 suites ×2 GREEN. Pushed to GitHub.

## 2026-12-13 — WAR BALANCE: matches become wars
- **The diagnosis (5 seeds, tick-traced)**: the old arena died at t=1 —
  BOTH ColonyAIs launched an all-in raid with every founding soldier
  (threshold met at spawn), contact at 4.5 s, the grind decided by
  micro-noise, then a zombie mop-up (queenless husks running past
  budget, winner broke).
- **The rebalance (colony_ai.gd, constants-not-magic)**: FORAGE WINDOW
  (WAR_MIN_TICKS 1800 — no raids before 90 s), HOME GUARD (raids
  march at 0.6× strength — probes repelled, wars run ROUNDS), SIEGE
  COMMIT (100 ticks holding the enemy bell ear calls the guard in),
  QUEEN LAST STAND (breach pounces the whole guard onto the intruder),
  FIGHTING DEFENSE (hunt orders — the single biggest fix), PROBE
  DISCIPLINE (sub-half-strength recalls + regroups), MOP-UP HUNT (no
  more zombie husks). Match runner: nests spread −26/+26 (52 m),
  food between, seed-parity founder boot (the fair coin).
- **THE RESULT (5 seeds)**: forage phase (both sides bank 28–67 food
  by t=900) → first raid t=1801 → raid rounds → sieges both ways →
  verdicts 3.6–5.9 MINUTES, winner variety A×2/B×2/tiebreak.
  test_match_balance 52 asserts.
- **BUG FOUND BY THE LANE, FIXED BY ME**: DEFEND soldiers could never
  fire — should_fire demanded ATTACK while the tank law stopped
  defenders from chasing (defense statues). Now DEFEND + rifle band
  = holding-and-shooting, for real.
- **Battery**: 24 suites ×2 GREEN (match_balance 52 new asserts).
  Windows + Web exports rebuilt; smoke 0 errors. Pushed.

## 2026-12-13 (2) — THE CHEM LANGUAGE COMPLETE (P-INT)
- **TOTAL RELAY**: the sense-min gate removed — every channel an ant
  encounters is rebroadcast (owner: "all ants re-emit the 4 chems when
  they encounter them"). A 0.05 whisper still hops.
- **THE QUEEN'S PERMANENT MAP**: colony atlases opened per colony; the
  queen commits every 60 ticks — news reaching her is archived (foe
  flag alone commits). colony_map(id) + nearest_known(id, kind, from)
  exposed. (Known quirk: the nest's own HOME saturation archives
  phantom corner entries — decode-law tweak queued.)
- **CHEMOTAXIS FORAGE — THE KILLER DEMO**: a forager with NO registered
  source walks the scout's painted trail, DISCOVERS the source (the
  registry gains it), collects a full 0.8 load, makes four round trips.
  Control run without the trail: carry 0.00, displacement 0. THE
  LOCATION WAS COMMUNICATED AND RECEIVED. Safety law: known sources
  win; the radar is the fallback; a lying trail ends in a disciplined
  return home after 600 search ticks.
- **Carried-heading integration law**: a climb pointing straight against
  the walker's heading is ignored that tick (the carrier's own relay
  echo otherwise imprisons it in its current cell — debugged from
  ping-pong traces). Silence ticks burn the give-up budget (no eternal
  parking).
- **Battery**: 24 suites ×2 GREEN (pheromone 108, chem_loop 20, nnscope
  138). Windows + Web rebuilt, smoke 0 errors. Pushed.

## 2026-12-13 (3) — WAR-BALANCE + P-INT + LINEAGE + NURSE + ANT-SERVER integrated
- **WAR-BALANCE**: the 20s annihilation diagnosed (tick-1 all-in raid
  coin flip + zombie mop-up) and rebalanced — FORAGE WINDOW (90 s),
  HOME GUARD probes, SIEGE COMMIT, QUEEN LAST STAND, FIGHTING DEFENSE,
  PROBE DISCIPLINE, MOP-UP HUNT; nests 52 m apart, seed-parity founders.
  Matches 3.6–5.9 min, winner variety across seeds. test_match_balance 52.
- **P-INT**: chem language complete — TOTAL RELAY (sense-min gate gone),
  the QUEEN'S PERMANENT MAP (60-tick commits, nearest_known), CHEMOTAXIS
  FORAGE with the killer demo: an unregistered forager FOLLOWS THE
  SCOUT'S TRAIL to the source (carry 0.8, four round trips; the no-trail
  control never leaves home). test_pheromone 108, test_chem_loop 20.
- **LINEAGE**: brain ancestry (parent/generation/dynasty) in brain files
  + the ladder schema; founders vs inheritance laws; forward-compat.
  test_lineage 76.
- **NURSE**: brood care real — workers tend claimed larvae (2×
  maturation, one nurser per larva, deterministic claims), ColonyAI
  SEND_NURSE bucket, M4-clean. test_nurse 58.
- **ANT-SERVER**: the arena door — headless Godot HTTP server (hand-
  rolled HTTP/1.1 on TCPServer), brain registration, live battles with
  the war feed + M4-checked order dispatch, fast ladder battles, ELO
  updates, agent_client proving the full loop over pure HTTP (a live
  war ran 5.7 min to a referee verdict). test_server 40.
- **POLISH**: gen-1 cannon turret variant (Blender 5.0 path configured —
  .blend imports), night mode on N, THE GREY MOUNTAINS SOLVED (they
  were the sky's ground hemisphere + 18-65 m toon trees, never terrain;
  trees now 8-18 m, rim softened), ground tile law (uv 0.4 — the
  "antialiasing" was tile magnification; uv 48 was the shimmer).
- **FINAL BATTERY**: 25 suites ×2 GREEN (test_ground 33, match_balance 52,
  server 40, lineage 76, nurse 58, chem_loop 20, chemotaxis 53,
  queen_map 72, nnscope 138, ranged 42, rig 31, diorama 4426...).
  Exports: Windows + Web, smoke 0 errors. The jam build is whole.
