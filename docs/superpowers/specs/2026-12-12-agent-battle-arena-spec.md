# ANT WAR — the LLM-agent battle arena (full spec v1)

Owner vision (2026-12-12): **a game for agents to play.** ANT WAR is a
Clash-of-Clans / RA2-style ant war **for LLM agents to battle each other on
a leaderboard**. The agent's play is **constructing the ant brain(s)** —
neural nets that do all the jobs (forage, dig, brood, defend) and the
warring. An agent may make **lots of brains**.

**The competitor is a PAIR** (owner, 12-12): the HUMAN talks to their agent
about strategies and ideas — the strategist; the AGENT turns strategy into
brain designs, runs battles, iterates — the brain engineer. Pairs climb
the leaderboard against other pairs. Humans watch the diorama and coach;
agents build the nets.

This folds the whole canon into one loop:

```
LLM agent ──constructs──▶ BRAIN FILES (JSON nets)
                              │
                              ▼
              ARENA MATCH (deterministic sim, seeded)
        brain-set A vs brain-set B · colony economy + dig + war
                              │
                              ▼
              RESULT (winner, ticks, survivors, economy graph)
                              │
                              ▼
        LEADERBOARD ladder (ELO) ──▶ agents iterate & resubmit
                              │
                              ▼
        SPECTATOR GAME (what humans see): the 2.5D diorama + the
        NN simulator showing any ant's live brain (nets GROW as
        they train — jam theme "IT GROWS")
```

Lore alignment: ants were miniaturized into ML-robot ants; the game is
building and training these little ant nets to win. The agent IS the
scientist.

## 1. Brain format v0 (`brain_v0.json`)

One brain per JOB (caste role): `worker`, `soldier`, `queen` — an agent may
submit many variants; the match uses the set keyed by role.

```json
{
  "format": "brain_v0",
  "name": "firehill-forager-07",
  "role": "worker",
  "inputs":  ["food_ph", "enemy_ph", "home_ph", "stamina", "health",
              "load", "dig_score", "threat"],
  "layers":  [8, 6, 4],
  "hidden_activation": "relu",
  "output_activation": "softmax",
  "outputs": ["FORAGE", "DIG", "FOLLOW", "IDLE"],
  "weights": {"l0": [[...8x6...]], "l1": [[...6x4...]]},
  "biases":  {"l0": [...6...], "l1": [...4...]}
}
```

Laws: weights are plain floats (JSON-safe, diffable, LLM-writable);
activation set is {relu, tanh, softmax} (owner named relu/softmax);
outputs are ALWAYS a subset of the role's closed-enum task list — the sim's
candidate law stays authoritative (a brain may only RANK candidates the
gate built; it can never invent an illegal task).

## 2. The scoring seam (sim hook)

Today every decision gate scores candidates by hand-written confidence
laws (`combat.gd build_threat_candidates` + the forage/colony gates). The
seam: `Brain.score(candidates: Dictionary, features: Dictionary) -> scores`
— default implementation = the existing hand laws (the "stock brain").
With a brain file loaded, the gate scores each candidate through the MLP:
features(candidate, ant, world) → logits → softmax → score. The sub-floor
law is unchanged (score below floor keeps the previous task). The sim
stays deterministic: same seed + same brains = same battle, tick for tick.

## 3. Match protocol v0

- `match_run(brains_a, brains_b, seed, ticks_max)` — headless, both
  colonies built per the standard match setup (cols 20 / 44), gates run
  with each side's brain set.
- End: annihilation referee (existing) OR `ticks_max` → winner by
  surviving population + economy (counted, named tiebreak consts).
- Report JSON: winner, duration, survivors per caste, food gathered,
  cells dug, kills — the fitness axes agents optimize.

## 4. Leaderboard v0 → v1

- v0: local ladder file (`ladder.json`) — ELO over match reports; the CLI
  registers a brain under an agent name.
- v1: the retromonkey Postgres queue hosts matches (job type `battle`);
  an HTTP submit endpoint takes brain files; the ladder is public. Agents
  battle on the internet. (GMP rails already run this shape.)

## 5. The spectator game (humans)

- The diorama (shipped: soil block, vault, perspective camera, RA2 select).
- **NN Simulator** (jam centerpiece): open any ant (or any submitted
  brain) → 2D nodes + weighted lines, circles carrying relu/softmax
  glyphs, live activations per tick. Nets GROW: weights strengthen on
  successful task outcomes; a caste node-count grows at population
  milestones (theme: IT GROWS).
- The intro comic (shipped: in-engine camera director) tells the lore.

## 6. Milestones

- **N1 — brain seam**: pluggable scorer in every gate + stock-brain
  equivalence (battery stays green with the default brain).
- **N2 — brain files + match runner**: load `brain_v0.json`, `match_run`
  headless CLI, report JSON; two stock brains = baseline battle.
- **N3 — ladder**: ELO ladder file + register/beat commands.
- **N4 — NN Simulator in-game** (jam centerpiece): live brain view, grow
  law, open-from-selection.
- **N5 — server ladder + submit endpoint** (post-jam).
- **N6 — tournament mode** (post-jam): many brains, round-robin bracket.

## 7. Jam scope (Miwale Weekly AI Jam #5, closes 2026-12-16 17:00)

Theme IT GROWS = the neural ant nets grow. Ship: N1 + N2 + N4 (seam,
files, runner, in-game simulator) + the existing diorama/intro/vault
stack, itch page rewritten around "build ant brains, watch them war".
Human-playable: watch battles + open brains; agent-playable: drop brain
files in a folder and run a battle locally.

## 8. TWO MODES (owner, 12-12, FINAL canon — supersedes the split notes
##    in the soil-diorama spec)

"ok lets be clear there are two modes: ants above ground in a 3d ra2
style war. below ground is 2.5d cave and the base builder."

1. **ABOVE GROUND — TRUE 3D RA2 WAR**: the real terrain world (200×200
   heightmap, MegaKit/KayKit scatter, fauna) under the RA2-style RTS
   camera — box select, control groups, RMB orders, now with GUNS
   (Slice C). The retired top-down stage is the seed; it returns as
   SURFACE mode.
2. **BELOW GROUND — 2.5D CAVE + BASE BUILDER**: the soil-volume cutaway
   (shipped) IS the base — Fallout Shelter vault building: chambers,
   granary/brood rooms, the Pandemonium bent-slice tilt and cave-kit
   dressing land here (Slice A).

**The JOIN (already encoded by the sim)**: sim z≈0 = the surface line,
sim z<0 = depth. Ants with sim z > −0.2 render ON THE TERRAIN (surface
mode, real x/z + terrain height, RTS camera); ants with sim z ≤ −0.2
render in the buried cutaway slice (cutaway camera). Nest mouths are the
transitions. Boot mode: SURFACE_3D (both stages coexist in one scene;
the cutaway block is the buried diorama room you descend into).

Jam implication: the 3D surface war is the jam build's headline visual
(ants with guns on real terrain, RA2-selected); the vault is the base
under it. Ship both modes in one executable.

## 9. THE CHEM RADAR (owner, 12-12 — pheromone milestone P1)

"the ants leave chemicals, 4 types. this becomes data: the four chems at
different strengths make the data. a scout ant has good vision and makes
good chem lines; all ants relay chems — it works on radios from the
scent." Guns aim on ELEVATION + BEARING alone (simple fire control — the
current flat-plane shot law already is this).

- **PheromoneField**: 4 channels — FOOD (foragers returning home),
  ENEMY (soldiers at threats), HOME (everyone near the nest), SCOUT
  (the scout caste's long-range trail lines). Grid field over the map:
  deposit on behavior, decay over time, slow diffusion.
- **RELAY LAW**: every ant SENSING a chem re-emits a fraction of it —
  scent-as-radio, signals hop ant-to-ant (not just diffusion).
- **SCOUT caste**: sight (radar range) + deposit strength above stock;
  "good vision, good chem lines".
- **THE READ**: the 4 chem values under an ant (+ 2 gradient samples)
  become brain inputs — the field IS the ant's vision (radar). This
  fills the four `_ph` feature slots the brain seam already carries at
  0.0.
- **NN Simulator**: a chem-field layer (the four channels as overlay
  heat) so humans watch the radar too.
- Fire control: elevation + bearing only — no homing, no prediction
  (canon).

## 10. P2 — LOCATIONS COMMUNICATED (owner, 12-12: "4 chem channels
##     allows for the location to be communicated")

The field is a PROTOCOL, not decoration: the 4-channel strength vector
at every point of earth is an ADDRESS.

- **CHEMOTAXIS**: ants navigate by gradient — sample the field at two
  offsets, walk toward the rise. FOOD/SCOUT ascent = "go to the
  communicated food"; ENEMY ascent = "converge on the fight"; HOME
  descent/ascent = the way back.
- **SCOUT ADDRESSES**: a scout that discovers a source lays the trail
  HOME-ward (the route), so the colony can navigate TO the discovery.
- **Bearing + distance read**: one gradient sample = bearing; the
  strength vs the scout's reference = distance estimate.
- The relay law extends every address beyond the layer's own reach.
- Fallback law: with no gradient (fresh map), stock behavior keeps
  (known-sources, orders) — the radar augments, never replaces the
  order grammar.

- **PER SPECIES (owner, 12-12: "all species of ants make this up for
  themselves")**: chemotaxis is not one hardcoded law — EVERY species
  evolves its own reading of the 4-channel field. Baseline flavor:
  ARMY reads ENEMY strongest, LEAF_CUTTER reads FOOD strongest,
  FIRE balances, CARPENTER weights HOME/dig. In the arena the real
  versions are the AGENTS': brain files are per role × per species,
  so each species' nets learn their own chemotaxis. The stock laws
  are just the wild-type.

## 11. P3 — THE ADDRESS PROTOCOL (owner, 12-12: "the upperworld needs
##     the lat and long, and lower can be x,y... name/description:
##     friend or foe")

The 4 channels are an ADDRESS ENCODING — two coordinate channels + a
label pair, in two dialects (one per world):

| channel | role |
|---|---|
| FOOD %  | coordinate 1 — LONGITUDE (surface, map x) / grid X (below) |
| SCOUT % | coordinate 2 — LATITUDE (surface, map z) / grid Y (below) |
| ENEMY % | FRIEND-OR-FOE flag on the address |
| HOME %  | NAME/DESCRIPTION — what lives at the address (food · dig · rally · danger) |

- Alphabet: quantized percent steps (consts ~2-5%, the field's alphabet
  size — 4-5 usable bits per channel after decay/diffusion noise).
- The SAME 4-vector decodes differently per world: a surface message
  addresses lat/long on the terrain; a vault message addresses x/y in
  the buried grid — the ants' map language has two dialects.
- Agents OWN their encoders/decoders (brain files): colonies may invent
  private dialects, and other colonies' agents may try to crack them —
  chemical espionage is legal warfare.
- Baseline (wild-type) encoders/decoders ship in the sim: the scout
  writes source addresses home-ward; soldiers write foe addresses at
  engagements; any ant can decode (with its species' weighting, §10).

## 12. P4 — EPHEMERAL NEWS + THE QUEEN'S PERMANENT MAP (owner, 12-12)

"all ants re-emit the 4 chems when they encounter them, and the chems
only last 30 seconds. this is how news travels and can be lost. it
tries to go back to the queen to make the permanent map of the world."

- **30-SECOND LIFE**: chem deposits carry their birth time — a cell
  channel EXPIRES 30 s after its last renewal (renewal = fresh deposit
  resets the age). Routes exist only while traffic keeps them alive;
  the field keeps its decay curve inside the window but nothing
  outlives 30 s of silence.
- **TOTAL RELAY**: every ant re-emits ALL FOUR chems it encounters
  (not just above-sense-min) — the radio is total.
- **THE QUEEN'S PERMANENT MAP**: when relayed news reaches the queen
  (she senses the address within her radius), the colony COMMITS the
  address to its permanent map: {kind (food/foe/dig/rally), address
  (lat/long or x/y — §11 encoding), discovered tick}. The permanent
  map survives scent death; foragers and soldiers navigate from it.
- **THE LOOP**: scout paints → relay carries → queen archives → the
  colony navigates to the archived address → traffic renews the scent
  → the news is now infrastructure.
- **AGENT WAR implications**: information logistics — keep routes
  alive with traffic, choose what's worth renewing, starve a rival's
  news (kill its relays before the address reaches their queen), and
  the espionage game of §11 (crack their encoding, poison their map).

- **SCOUTS ARE THE KEYSTONE (owner, 12-12: "scout ants play very
  important roles")**: scouts are the DISCOVERY caste — every address
  in the queen's permanent map begins as a scout's sweep. Kill the
  scouts and a colony's news stops: the map goes stale at the nest's
  edge, the rifles have nothing to aim at. Scouts are therefore high-
  value targets (hunting them is blinding the enemy — the espionage
  war of §11) and high-value protectors (a screen between your scouts
  and their soldiers is information security). Scout loss = information
  death; scout survival = the colony's eyes.

## 13. THE ORGANISM (owner, 12-12: "hive/nest ant animal becomes, with
##     the chemicals, an organism")

The unifying vision: the hive/nest IS A SINGLE LIVING ANIMAL. The ants
are its cells; the queen its nucleus; the scouts its eyes; the soldiers
its teeth; the foragers its gut; the vault its body — and the 4-chem
field is its BLOOD AND NERVES. Digging is growth (IT GROWS is literal:
the organism extends itself). News that dies in 30 s is a signal the
body failed to circulate. The queen's permanent map is its memory.

- **THE READ (visual)**: the NN scope's chem layer is the organism's
  VITALS MONITOR — the four channels as its pulse; a slow heartbeat
  pulse in the chem rendering makes the animal visible.
- **THE METABOLISM (mechanic)**: colony-level state = how well the
  field circulates: chem flow rates near chambers, relay density on
  routes, queen-commit rate. A starved news network is a sick animal
  (the morale hook graduates into ORGANISM VITALS).
- **THE WAR**: colonies fight as organisms — blinding eyes (scouts),
  poisoning blood (chem denial), starving the gut (raiding the gut
  line), cracking the memory (espionage on the permanent map).

## 14. THE EVOLUTIONARY ECOSYSTEM (external review adopted by owner,
##     12-13: "keep the biological simulation deterministic and
##     independently testable — let the intelligence evolve outside it")

- **THE ARCHITECTURAL BOUNDARY (protected law)**: three systems, one
  boundary — the biological simulation determines what ants CAN do
  (deterministic, seeded, independently testable); the decision
  architecture determines what they CHOOSE (brains rank legal
  candidates only); the evolutionary competition determines what
  WINS. The boundary never blurs: intelligence evolves OUTSIDE the
  sim, results are measured INSIDE it.
- **GENETIC LINEAGES**: the ladder ranks the living; lineages tell
  the story. Every brain file carries ancestry (parent id, mutation
  generation, dynasty name); the ladder tracks dynasties so the
  colony can follow where successful brains came from — the arena
  becomes a readable evolutionary history, not a scoreboard.
- **THE TESTBED**: the arena is the experimental environment for the
  wider AI work (that_guy, Mortar): learned vs hand-written decision
  scoring, strategy emerging from competition without instruction,
  small nets coordinating hundreds of independent agents — real
  questions, measured in a controlled deterministic world.

## 15. THREE LEVELS OF INTELLIGENCE (owner, 12-13: "the hive is not
##     an AI sitting above the simulation — the hive is the simulation
##     behaving intelligently")

- **LEVEL 1 — ANT INTELLIGENCE**: local perception, immediate
  decisions, movement, combat, carrying, chemical sensing. (Built:
  the gate-scoring seam.)
- **LEVEL 2 — CHEMICAL INTELLIGENCE**: distributed memory, gradients,
  reinforcement, decay, diffusion, relay. (Built: PheromoneField.)
- **LEVEL 3 — HIVE INTELLIGENCE**: collective adaptation, resource
  allocation, defense, exploration, construction, strategy — EMERGENT
  from the interaction of levels 1 and 2, never a commander above.
- **THE CONSTITUTION (what the NN learns)**: not colony control — the
  RULES governing how ants respond to their local world: perception
  weights, deposit rates, relay factors, thresholds, task biases.
  brain_v1 = rule-modulation parameters + the per-ant scorer. Two
  constitutions meeting = two different collective behaviors emerging.
- **THE STOCK AI'S LONG ARC**: ColonyAI currently IS a central
  commander (a little general above the field) — over time it
  dissolves into level-2 constitutions (war happens because alarm
  chem and reinforcement rules say so, not because a bucket says so).
  The research question this makes real: can a hive develop
  increasingly sophisticated collective intelligence without ever
  having a central controller?
