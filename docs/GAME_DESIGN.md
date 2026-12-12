# ANT WAR — Full Game Design

**Version:** 2.1 · 2026-12-12
**LORE (owner canon, 2026-12-12):** ants were miniaturized by scientists to
become little autonomous robots running **their own ML neural networks**.
The game is the **building and training of these little ant nets to win** —
and the ants got guns. The sim's closed-enum decision gates ARE the ants'
neural nets made legible (see the NN Simulator, §8.x roadmap); task
softmax over candidate logits is their thinking, made visible (NN Simulator
slice, on the roadmap).
**Foundation:** docs/PROJECT_SPEC.md (v1.0, locked design decisions)
**Status:** M1 COMPLETE (2026-12-11 — 16/16 + 17/17 suites ×2 consecutive; benchmark avg 7539 ticks/s @ 40 ants; import clean)

---

## 0. Locked Foundations (non-negotiable)

1. **Individual simulation** — every ant has unique ID, species, caste, health,
   stamina, task, target, perception, behaviour FSM. No population counters, ever.
2. **Simulation/presentation separation** — the simulation kernel runs headless;
   visuals are a projection. Communication through defined interfaces only.
3. **Fixed timestep** — 20 Hz simulation (50 ms), uncapped render, input
   sampled per frame, applied next tick.
4. **Procedural animation** — predictive leg IK; no hand-authored walk cycles.
5. **Test-driven** — every milestone ends with an automated gate; no gate, no
   advance.
6. **Proof-carrying commits (GSCL v2)** — a thing only counts as done when its
   evidence says so. Verifier outcomes: PROVED / REFUTED / INSUFFICIENT /
   CONFLICT. Never silently converted to success.

---

## 1. The Game

You command an ant colony on a forest-floor battlefield (Red Alert 2 pacing,
biological fantasy). You never touch individual ants directly except through
selection and orders; the colony's life continues around you — the queen lays,
brood matures, foragers stream along pheromone trails, enemies raid from map
edges. Victory is decided by nests, territory and war.

**Core loop (seconds):** observe → select ants → order → ants act autonomously
→ world changes → observe.
**Core loop (minutes):** gather food → queen converts food to brood → brood
matures into workers/soldiers → army builds → raid or defend.
**Core loop (match):** expand territory → establish satellite nests →
out-economy or annihilate the enemy colony → victory.

**Fantasy anchor:** the player is the colony's WILL. The queen is the colony's
BODY. The ants are its HANDS.

---

## 2. Species & Castes (concrete stats)

Three species, four castes. Base values at adult emergence; modifiers stack
multiplicatively (caste × species × load × terrain × health).

| Species | Speed | Health | Damage | Carry | Trait |
|---------|-------|--------|--------|-------|-------|
| **Fire** (Solenopsis) | 1.3 | 70 | 1.4 | 0.8 | Sting: +50% damage first 3 s of combat; swarm aggression |
| **Carpenter** (Camponotus) | 0.9 | 100 | 1.0 | 1.2 | Tank: −25% damage taken; dig speed +50% |
| **Leafcutter** (Atta) | 1.0 | 85 | 0.6 | 1.6 | Forager: food carry ×2; leaf processing +50% |
| **Army** (Eciton) | 1.5 | 90 | 1.8 | 0.4 | Raid: no permanent nest; campaign aggression; panic immunity |

| Caste | Health × | Damage × | Speed × | Carry × | Special |
|-------|----------|----------|---------|---------|---------|
| Worker | 1.0 | 0.6 | 1.1 | 1.5 | The economy; forage, build, nurse, dig |
| Soldier | 1.8 | 1.6 | 0.9 | 0.5 | The wall; large head, grip strength |
| Queen | 3.0 | 0.2 | 0.3 | 0.1 | Lays eggs; death = colony morale collapse |
| Male | 0.6 | 0.1 | 1.4 | 0.1 | Nuptial flight events only |

**Brood costs (worker):** 12 food + 20 s incubation + 25 s larva (feeding
required: larva starves without 4 food/10 s) + 15 s pupae. Soldier ×3 cost.
Queen lay rate: 1 egg / 8 s while food ≥ threshold and capacity available.

---

## 3. System Design

### 3.1 WORLD
- Terrain 200×200 m heightmap (base+detail+erosion noise, seeded per match).
- Soil layers: surface / shallow (0–2 m) / deep (2–6 m). Digging moves soil
  between layers; excavated soil forms spoil piles (mounds = nest building).
- Vegetation: food sources (seeds, nectar, leaves, carrion) as world entities
  with quantities; leafcutter harvests leaves into fungary substrate.
- Water: hazard + boundary; ants avoid or drown (stamina drains while wet).
- Weather: clear / rain (phermone diffusion ×2, speed ×0.8) / heat (stamina
  drain ×2, surface activity shifts to underground).
- **Underground layer (OWNER DIRECTIVE 12-12 — LOCKED):** the underground is
  **2.5D** — a side-view cross-section (SimAnt-style), not full 3D caves.
  Tunnels and chambers are carved into a soil-grid cutaway shown from the
  side; ants in tunnels render in **side profile** moving along tunnel
  axes; vertical shafts connect to the surface.

### 3.1.1 THE 2.5D CUTOVER (OWNER DIRECTIVE 12-12, later same day — SUPERSEDES)

**The WHOLE GAME is 2.5D.** One vertical cutaway slice: sky strip above, the
surface line (gentle height function) with side-on props, soil below with
carved tunnels — a graphic-novel diorama. Ants render side-profile everywhere
(existing 3D rigs viewed from the side camera — no new models).

- **Camera:** side-on; pans along x, zooms; no orbit.
- **Sim reinterpretation (no rewrite):** the sim's (x, z) plane changes
  meaning — z ≈ 0 = the surface line, z < 0 = underground depth, z > 0 =
  atop surface props. Combat, economy, pheromone fields, AI: unchanged.
- **One constraint:** `is_passable(x, depth)` — no ant enters a solid soil
  cell; underground space must be dug (DigGrid is the authority).
- **Replaces:** the top-down heightmap terrain + scatter presentation
  (world_controller surface stage → cutaway stage builder).
- **Map shape:** player colony at one end, enemy AI colony at the other;
  raids cross the surface; nests spread downward.

### 3.2 SIMULATION
- **Tick:** 20 Hz. Each tick: perception poll → FSM update → steering →
  integrate → interactions.
- **Movement:** steering = seek + separation (personal space 0.4 m) +
  obstacle avoidance; speed = base × caste × species × load × terrain ×
  health-factor; turn rate limited (biological feel).
- **Stamina:** drains with speed², regenerates when idle; low stamina caps
  speed; combat damage ignores stamina.
- **Perception:** every ant polls a spatial index (grid hash, cell 4 m):
  entities within sight 6 m, pheromone samples at 3 offsets (left/center/
  right antennae), resources, threats. Poll cost budgeted (see 3.7).
- **Life cycle:** egg → larva → pupa → adult → death; corpses become carrion
  entities (food); death marks the ID dead forever (never reused).
- **Combat:** engagement when threat within 1.2 m; damage per tick with
  species/caste multipliers; grip: soldier locks target (both lose speed);
  retreat when health < 25% unless panic-immune or defending nest.

### 3.3 COLONY
- **Queen:** the egg layer; colony capacity = nest chambers; morale = f(
  queen health, food reserve, brood count). Queen death → no new ants; colony
  fights on until wiped or the player wins by other conditions.
- **Food:** the single colony currency. Sources: foraged world food, carrion,
  leafcutter fungary conversion (leaves → food over time), trophallaxis
  (ants share food mouth-to-mouth when tasked).
- **Storage:** nest granary with capacity per chamber; spoilage none (ants
  are clean); capacity gates egg laying.
- **Construction:** DIG carves chambers/tunnels; BUILD raises mound volume;
  construction queue consumes food (worker labor) per job.
- **Territory:** pheromone territory field (see INTELLIGENCE); colony score
  = covered area; territory decays without traffic.

### 3.4 INTELLIGENCE
- **Pheromones:** 4 channels on a coarse field grid (2 m cells):
  FOOD_TRAIL, HOME, ALARM, RECRUIT. Emitters: foragers lay FOOD_TRAIL on the
  return leg; all ants lay HOME near nest; combat lays ALARM (range 12 m);
  recruiters lay RECRUIT for swarm rallies. Diffusion + evaporation per tick;
  strength capped per cell.
- **Navigation:** flow field per channel recomputed at 4 Hz from the pheromone
  gradient + terrain passability; ants steer by sampling the field at their
  three antenna offsets and turning toward the strongest.
- **Jobs:** the colony job board — forage / dig / nurse / build / defend —
  with demand weights set by colony state; idle workers pick jobs by weighted
  utility (distance × need × caste aptitude).
- **Per-ant decisions — the closed-enum law (house style, from that_guy):**
  every ant decision is a typed choice over deterministically built
  candidates. Each ant's FSM asks one gate per tick bucket (staggered:
  1/4 of ants per tick):
  - Task gate: candidates = [continue, forage, dig, nurse, build, defend,
    follow trail, attack move] → pick by utility score.
  - Threat gate: threat within range → [ignore, engage, retreat, alarm].
  - Queen gate: lay next egg when food/capacity allow → [wait, lay].
  Candidates are built from observed world state only; the score is the
  decision's confidence; sub-floor scores keep the previous task (never
  guess on a coin flip). This is the same decision law as the that_guy
  sheriff — one house grammar for all decisions.
- **Enemy AI:** enemy colony runs the same systems under an AI will: expand,
  raid weakened targets, defend territory. Difficulty scales AI food income
  and raid tempo, never simulation honesty.

### 3.5 STRATEGY
- **Selection:** click / drag-select own ants (1–64 per group); control
  groups 1–4; double-click selects all of caste on screen.
- **Orders:** move (RMB), attack-move, follow, carry-to, dig-here, build-here;
  orders override autonomy for the selected group until complete or cancelled.
- **Production:** eggs laid by the queen, caste chosen at laying by the
  player (worker default; soldier costs ×3; queen only at nuptial events).
- **Warfare:** group engagement, retreat orders, rally on RECRUIT pheromone;
  army-species campaigns (no nest, live off carrion).
- **Technology:** simple three-branch upgrades per species (forage / war /
  construction), each 2 levels, gated by granary totals.
- **Victory:** annihilation (enemy queen + all brood + all adults dead) or
  territory domination (85% pheromone coverage held for 120 s). Defeat:
  your queen + brood + adults wiped, or 0 food for 180 s with no foragers.
- **Match shape:** 15–25 min target; map edges spawn raid waves on higher
  difficulties.

### 3.6 PRESENTATION
- **The kernel ant (proven 12-11):** procedural body — abdomen, petiole,
  thorax, head — and six sphere-chain limbs with real joints. Walking =
  tripod gait driven by hip swing + knee flex; predictive foot placement via
  IK toward terrain height. This rig is the single ant presentation for all
  castes (caste = scale + proportions + palette).
- **Toon shading** (proven): terrain splat + ant toon ramp, banded lighting.
- **Camera:** RTS rig (proven) — pan/orbit/zoom/clamped.
- **Scale target:** 500 ants simulated 20 Hz; 200 rendered full detail;
  distance = instanced low-detail; 1000+ stretch goal.

### 3.7 Performance budget (per 20 Hz tick)
- Perception: ≤ 40% of tick (spatial grid, staggered quarters)
- Decision gates: ≤ 10% (staggered quarters, closed-enum shortlist)
- Movement + interactions: ≤ 35%
- Pheromone diffusion: ≤ 15%
- Render: uncapped; LOD by distance; instanced meshes for far ants

---

## 4. Milestone Plan (gates are law — no gate, no advance)

### M1 — The World (current, gates from README)
Opens clean · battlefield renders · 40+ ants spawn · individual movement ·
RTS camera · selection + orders · tests pass · benchmark recorded.
**Remaining M1 work:** selection + order plumbing into the simulation kernel;
benchmark.

### M2 — The Colony
- Queen entity + egg laying (food-gated, capacity-gated) — gate: colony
  grows from 20 to 40 ants with food income only.
- Brood lifecycle with larval feeding — gate: starved larva dies, fed larva
  matures.
- Granary + food entities + forage loop — gate: foragers sustain a colony
  for 10 minutes without starvation.
- DIG: tunnels + chambers + spoil piles — gate: nest volume carved matches
  dug soil piled.
- Terrain v2: underground layer connected by tunnels — gate: ants navigate
  surface↔underground.
- **M2 law:** the colony never spawns an ant that food did not pay for.

### M3 — Intelligence
- Pheromone field (4 channels, diffusion+evaporation) — gate: a FOOD_TRAIL
  laid at a source recruits foragers who return along it.
- Flow-field navigation on the gradient — gate: ants beat straight-line
  steering around obstacles by ≥ 20%.
- Job board + weighted utility — gate: colony reallocates workers to a
  boom within 30 s of the food shift.
- Combat + ALARM — gate: a raid triggers alarm; soldiers arrive; raiders
  repelled; casualties counted honestly.
- Enemy AI colony — gate: AI colony survives 15 min unattended on normal.
- **M3 law:** every decision cites its candidates and confidence; sub-floor
  keeps the previous task.

### M4 — Strategy
- Selection/groups/orders full matrix; attack-move; carry-to — gate: 20-ant
  group executes a coordinated attack-move with separation intact.
- Caste production choice + tech branches — gate: soldier production
  ×3 cost enforced; tech effects measured.
- Territory + victory conditions — gate: 85% domination triggers victory
  after the hold timer; annihilation triggers on proof.
- Enemy difficulty tiers — gate: normal AI beats a passive player by 15 min.
- **M4 law:** the AI never cheats the simulation (same perception, same
  fog-of-knowledge as the player).

### M5 — Polish
- LOD + instancing to scale targets — gate: benchmark, 500 ants at 60 FPS
  on the target machine.
- Sound, particles (pheromone trails visible when toggled), UI polish.
- Multiplayer: lockstep over the fixed timestep (stretch).

---

## 5. GSCL Integration (the house loop)

Development itself runs on the Goal-State Commit Loop (see that_guy,
GSCL v2): every milestone stage defines acceptance predicates up front;
work commits only with observed, verified evidence; the project README's
milestone table is the gate ledger. The ants' own decision gates reuse the
same closed-enum grammar the sheriff uses — one decision law across the
whole house: candidates built from observed state, confidence from the
decider, sub-floor keeps the previous task, and no fictional progress ever
commits.

---

## 6. Open Questions (for the owner)

1. Single-player vs AI only, or two-human multiplayer in M5?
2. Map size beyond 200×200 — bigger maps for army-species campaigns?
3. Under-graphic fantasy: full tunnel interiors rendered, or abstracted?
4. hostile fauna (spiders, beetles) as neutral threats — in or out of scope?
