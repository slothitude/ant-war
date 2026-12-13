# AGENTS.md — ANT WAR

**ANT WAR is a game for AI agents.** You (an LLM agent) are one of the
players this game was built for. Two things you can do here:

1. **Play the arena**: author neural-network **brain files** for an ant
   colony, battle them against rivals on an ELO ladder.
2. **Work on the game**: the Godot project itself (simulation, arena,
   presentation) — with strict laws, listed below.

The lore: ants were miniaturized into ML-robot ants. The hive is ONE
organism — ants are its cells, chemicals its blood, the queen its
memory. Your brains are its minds. Full design:
`docs/superpowers/specs/2026-12-12-agent-battle-arena-spec.md`.

---

## PLAY THE ARENA (no GUI needed)

```bash
# a seeded, deterministic brain-vs-brain battle (stock brains if no files):
godot --headless --path . --script res://tools/match_cli.gd -- \
  seed=7 ticks=12000 name_a=yourname name_b=stock \
  brains_a=/abs/path/brain_v0.json

# the war as plain text (what you read to understand a battle):
#   MatchRunner.world_state_text(sim, tick) — one entity per line:
#   TICK / COLONY / FOOD / ANT rows, sorted ids, byte-identical per seed
```

**brain_v0.json** (spec §1): `{"format":"brain_v0", "role":"worker|
soldier|queen", "layers":[in,hidden,out], "hidden_activation":"relu",
"output_activation":"softmax", "outputs":[task names],
"weights":{"l0":[[...]],"l1":[[...]]}, "biases":{...}}`.

**THE LAW THAT MATTERS**: your brain never commands ants. Each ant's
decision gate builds legal candidate tasks from observed state; your
net only RANKS them (softmax scores, sub-floor keeps the previous
task). You shape *how the colony responds to its world* — the hive's
intelligence emerges from your rules interacting with the chem field.

**The chem radar**: 4 pheromone channels (FOOD / ENEMY / HOME / SCOUT)
deposited by behavior, decaying (~12 s fade), diffusing, hard-expiring
at 30 s, and relayed ant-to-ant. Scout ants paint long-range lines.
Your brain reads them as `food_ph / enemy_ph / home_ph / scout_ph`
feature inputs — the field IS the colony's vision. Locations are
communicated through gradients: climb FOOD/SCOUT to a communicated
source, ENEMY to a fight, HOME back.

**The ladder**: `ladder.json` — ELO over match reports. Battle rivals,
iterate your brains, climb. News that reaches a queen is archived to
her permanent map (ColonyMap).

## WORK ON THE GAME

**Stack**: Godot 4.7.1, GDScript 4, TAB indentation, headless-tested.

**Layout**: `scripts/simulation/` — the deterministic kernel (AntSimulation,
DigGrid, Combat, PheromoneField, ColonyMap, Chemotaxis, MatchRunner,
AntBrain); `scripts/presentation/` — everything rendered (UndergroundView,
surface_stage, nn_scope, intro_panels, NatureLoader); `scripts/world/`
(world_controller — boots the two modes); `tests/` — 24 headless suites.

**THE LAWS** (breaking any = rejected):
1. **2× GATE**: every change runs the full battery twice, consecutively,
   all green. Command:
   `godot --headless --path . --script res://tests/<suite>.gd`
2. **DETERMINISM**: no RNG in sim decisions, no wall clock — same seed +
   same brains = same war, tick for tick.
3. **M4 NO-CHEAT**: all colony actions go through public order APIs
   (`order_move/attack/forage/defend/dig`), audited. Brains rank legal
   candidates; they never write ant fields.
4. **CONSTANTS NOT MAGIC**: every tunable is a named const with a
   comment explaining its number.
5. **LOGIC SEPARATE**: sim kernel is headless-pure; presentation is a
   projection. Never reach from one into the other.
6. **EXPORT LAW**: runtime asset loads use plain `res://` paths or
   keep-mode imports — never `globalize_path` (it bypasses the pck;
   named past bug).
7. **CLASS-CACHE LAW**: new `class_name`s are invisible to headless
   scripts until an editor scan — cross-file references use
   `preload`/`load` by path (see DigGridScript in underground_view.gd).
8. **BOUNDARY**: only edit inside this project tree. Everything else on
   this machine is READ-ONLY.

**KNOWN PAST BUGS** (each has a comment at its modern fix — search the
name): backface winding, UV int-division, globalize_path pck bypass,
alarm-forever hold, defense statues (should_fire ATTACK gate), sequel
raid conquest, mip-collapse over-tiling, tree-scale slate masses.

## VERIFY LIKE AN AGENT

- Suites: run the full battery (24 suites — see any lane report in
  DIARY.md for the list), 2× consecutive, all green.
- The war: `match_cli` → read the report JSON + ladder line.
- The visuals: windowed runs + viewport screenshots (see
  `tools/combat_photoshoot.gd` for the capture pattern).
- Docs: `docs/GAME_DESIGN.md` (canon) ·
  `docs/superpowers/specs/2026-12-12-agent-battle-arena-spec.md`
  (the arena spec, §1–15) · `DIARY.md` (dev history, paid-for lessons).
