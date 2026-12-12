# Soil Diorama — design spec (2026-12-12)

Owner directives, in order received:

1. **The underground looks bad — serious work needed.**
2. **2.5D like Pandemonium! (1996)**: gameplay locked to a 2D plane, but that
   plane lives in a real 3D world — paths curve into depth, camera tracks,
   levels overlap. The 2.5-ness is the world's depth around the play surface.
3. **Fallout Shelter is the base model**: the underground base is the star.
   Dark rock AROUND bright, clean, furnished rooms — room function legible at
   a glance (dollhouse cutaway). NOT dark holes in bright earth.
4. **Ants naturally build the rooms they need** (need-driven chamber
   construction — future sim work: runtime dig orders already exist as
   Task.DIG; nothing calls `dig_grid.carve` during play yet).
5. **FUTURE GOAL (recorded, not this build): ants are tanks** — Tanks 3D
   flavor (arcade destructible battlefield, territorial capture).
   `assets/kenney/blaster-kit/` (CC0) is the rig-parts vocabulary for it.
6. **`assets/kenney/modular-cave-kit/` (CC0)** is the vault-interior
   vocabulary: rooms small/wide/large + variations, corridors in five widths
   with junctions, gates (metal bars/rock), ladders, stairs, wall/floor
   templates.

Owner-approved decisions (AskUserQuestion, this session):
- Depth model: **diorama block** (slice = cut-open block; grass plane +
  surface continue BEHIND the slice; carved voids read DEEP; rock strata
  behind; camera pans x with parallax).
- Cut-face material: **toon + ink soil** (continuous 3D soil mesh, Blender
  bake, ink outlines; Zonee pixel tiles RETIRE — license headache retires
  with them).
- Above ground: **full diorama** (grass plane receding, props at real z
  bands, sky dome).
- Approach: **A — carve-driven soil volume** (one merged mesh; B painted
  depth and C full-voxel rejected).

## Hard laws that bind this build

- DigGrid stays the sole sim authority; ants stay on the 2D play plane
  (canon §3.1.1 unchanged, zero sim rewrite).
- 2× consecutive green gates on new AND all prior suites before anything
  ships (GMP law 1). Constants-not-magic (law 3). Logic separate (law 4):
  the mesh builder is a RefCounted, headless-testable.
- Camera canon: side-on, pans x, zooms, NO orbit (GAME_DESIGN.md §3.1.1).

## §1 The soil block (one mesh, two surfaces)

`scripts/presentation/soil_volume_builder.gd` — NEW RefCounted:
`grid -> ArrayMesh`, headless-testable. One merged mesh, two surfaces.

- **Face (surface 0)**: one quad per SOLID cell at z=0; per-column cap-swell
  strips (the `_terrain_h` swell folds INTO the block — cap MultiMesh
  retires); 3 frame quads (left/right/bottom cut faces, `Z_DEPTH` deep).
  World-space UVs = `world / SOIL_TILE_M` (float-divided; int-division UV
  collapse is a named past bug). Vertex colors: depth-darkening
  (`SOIL_DEPTH_DARKEN` at grid bottom) + bedrock cool tint
  (`COL_BEDROCK_TINT`, tint inherits from the SOLID cell the face belongs
  to).
- **Interiors (surface 1)**: per OPEN cell — back wall at z=−Z_DEPTH + one
  wall per solid neighbor, emitted from the open side only (never both
  sides of a boundary). Winding: clockwise-from-outside per family,
  hardcoded per-family normals, default cull BACK (the CW-winding terrain
  ghost is a named past bug).
- **Rebuild = full mesh swap per dirty tick** (~3k quads ≈ low-single-digit
  ms; `take_dirty()` already batches a tick's carves). Chunked-strip
  escape hatch documented, NOT built.
- Material: proven surface recipe — `ground_soil.png` bake (loaded via
  plain `res://`, NEVER `globalize_path` — that bug shipped this morning),
  DIFFUSE_TOON, anisotropic filter, rim OFF, vertex_color_use_as_albedo.

## §2 Vault interiors (Fallout Shelter model)

- **Chambers (bright rooms)**: multi-cell open regions present as dollhouse
  rooms — back wall / floor / ceiling in clean bright packed-earth material
  (near face brightness; the contrast that reads depth is the dark soil
  AROUND bright rooms). Determined presentation-side from carve geometry
  (open-region size/width), zero sim change.
- **Tunnels (dim warren)**: 1-cell corridors keep the darker interior
  material. Nest reads as "dark warren connecting bright halls".
- **Chamber dressing (slice 3)**: Kenney modular-cave-kit GLB modules placed
  in chamber regions — floors, wall trims, gates at doorways, ladders at
  shafts; room function dressing (granary seed piles, brood pods, queen
  dais) keyed off the carve plan. Rooms-as-needed = dressing follows what
  ants actually carve.
- Doorway rings inked (see §3) = the vault-entrance read.

## §3 Ink

`_rebuild_ink` gains the underground loop it always promised (predicate
exists at underground_view.gd:576-581; today it skips because tile lips
carried edges — tiles retire). Every tunnel silhouette + recess opening
ring inked in the same merged mesh. **INK_Z drops 0.55 → ~0.02**: ink hugs
the face plane so it reads under the perspective camera (block spans
z ≤ 0, so nothing pokes through). No ink on interior walls — the opening
ring projects onto them from a level camera.

## §4 Camera (the Pandemonium trick)

`cutaway_camera.gd` → **perspective**: FOV 35°, distance 62 default
(reproduces today's framing), zoom = distance-only ∈ [13, 74], yaw/pitch 0
forever. Pan math rewritten for perspective ppm
(`2·dist·tan(fov/2)/viewport_height`). Bounds: focus_x ∈ [0,64],
focus_y ∈ [−34, ~+10]. True parallax falls out free (near props ~16%
faster across screen than far canopy).

## §5 Surface diorama

- Grass plane: SurfaceTool strip, 64 cols × 8 depth rows, front edge pinned
  per-column to the cap-swell line (no seam), relaxing ~0.4 m to the back
  edge at z≈−16 (`DIORAMA_BACK_DEPTH`); soil bake + green-shifted tint,
  toon.
- Props (existing MegaKit/KayKit, toonified+outlined via NatureLoader):
  near z −1.6..−4 (pebbles/mushrooms/tufts, nothing tall), mid −4..−9
  (bushes/ferns/rocks), far −9..−15 (backdrop canopy). Colony nest mounds
  at `MOUND_Z ≈ −1.2`. Food markers ride the ant plane (`FOOD_Z =
  CUTAWAY_VIEW_Z = 1.2`) so foraging reads exactly. FaunaField re-pointed
  at the bands (it already takes injected height + z bounds).
- **Env/lights consolidated**: ONE environment owned by the cutaway stage
  (ProceduralSky from the tuned colors + depth fog `HAZE_DENSITY ≈ 0.012`
  beginning past the far band) + ONE sun frozen at (−28°, 18°) — the
  toon-band trick: face in light band, recess floors/walls in dark band —
  + one cool fill ≤ 0.3 (kills the mud). Controller's duplicate env +
  third light SKIP in cutaway mode. SkyBand box + CaveBackdrop RETIRE
  (backdrop sits at z=−0.8, inside the new recess range).
- Sim ants: untouched at z=1.2. Demo-ant props stay lab-only.

## §6 Correctness fixes folded in (found by design lanes)

- Selection ring renders in sim coords (floats ~32 m off in x) → use the
  same projection ants get.
- Box-select unprojects through the DISABLED rts_camera → unproject through
  CutawayCamera against an invisible pick plane at z=CUTAWAY_VIEW_Z;
  diorama props carry colliders — put them on a non-pick layer.
- `world_controller.gd:806` loads the soil bake via `globalize_path` —
  same pck-bypassing bug class fixed in underground_view this morning;
  exports silently miss the surface bake. Fix to plain `res://`.

## §7 Tests + verification

- `tests/test_diorama.gd` (new, lane VAULT): quad counts per face family,
  hardcoded normals present, world-space UV continuity across shared
  edges, bedrock tint law, cap-mouth law (dug column → swell strip 0),
  rebuild determinism, bright-chamber vs dim-tunnel material assignment.
- `tests/test_camera_rig.gd` (new, lane EYE): perspective framing equals
  old ortho default, zoom→distance mapping, pan math, bounds.
- Full existing battery stays green 2×: m1 17 · m1sel 18 · m2 84 ·
  m2b_dig 73 · m3_combat 65 · m3b_ai 91.
- Visual gate (owner's eyes): windowed capture lane before/after at
  default + dug-in states.

## Build slices + lanes

- Lane intake (done): Kenney packs committed, LICENSES.md updated.
- Lane VAULT: soil_volume_builder.gd + underground_view.gd integration
  (retire tile MultiMeshes/backdrop/skyband/cap; swap builder mesh on
  dirty ticks; keep grass/mounds) + test_diorama.gd.
- Lane EYE: cutaway_camera.gd perspective rewrite + test_camera_rig.gd.
- Lane YARD: world_controller.gd dressing bands + env consolidation +
  selection/pick fixes + globalize_path fix.
- After lanes: full battery 2× → visual capture gate → chamber dressing
  slice (cave kit) → DIARY.

## Retired list

Zonee underground_tiles (loader + MultiMeshes + TILE_* consts +
TILE_BOOST), `_cap_mm`, SkyBand, CaveBackdrop, controller duplicate
environment + third light, `INK_Z = 0.55` (→ 0.02), ortho camera rig.

## Future goals recorded (NOT this build)

- Ants as tanks (Tanks 3D flavor): destructible battlefield, territorial
  capture; blaster-kit rig vocabulary.
- **Combat model (owner, 12-12): the above-ground world is 3D but combat
  plays like RA2** — drag-box multi-select, control groups, RMB orders on
  the diorama surface (the RA2 selection kit from the top-down era is the
  base; lane YARD's pick-plane fix re-powers it in cutaway).
- Need-driven runtime digging (ants carve the rooms they need; Task.DIG
  exists, nothing calls carve during play yet).

## The world split (owner, 12-12, latest word)

- **Above ground**: full 3D world (diorama), played RA2-style.
- **The base / underground: 2.5D like Pandemonium** — the slice itself
  bends into depth. Grid rows map to world through ONE recede mapping:
  deeper rows go DOWN and INTO the screen (world_z recedes with grid y, a
  gradual tilt), so a descending nest reads as a curved ribbon carrying
  you into the earth — Pandemonium's "2D surface twisting through a 3D
  world", vertical-slice edition. Sim stays 2D; the bend is presentation
  mapping only.
- Implementation path: the flat block ships first (lanes VAULT/EYE/YARD),
  with `SoilVolumeBuilder.cell_to_world()` as the single world-mapping
  helper (amended into the lane mid-flight). The Pandemonium tilt is then
  a follow-up slice: change the mapping (y → down·cosθ, back·sinθ with θ
  growing on depth), re-route ant underground projection + ink + camera
  bounds through the same helper.
