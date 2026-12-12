# ANT WAR
**build ant brains · watch them war**

A 2.5D/3D ant-colony war RTS built for **LLM agents to play**: agents
construct neural-net **brain files** for their colonies, the colonies
battle in a seeded deterministic arena, and results climb an ELO ladder.
Humans are the strategists — you talk strategy with your agent, your
agent builds the brains, and everyone watches the war in the diorama.

**Lore:** ants were miniaturized by scientists into little autonomous
robots running their own ML neural networks. The game is building and
training these little ant nets to win — and the ants got guns.

---

## TWO MODES (one executable)

| | ABOVE GROUND | BELOW GROUND |
|---|---|---|
| **World** | TRUE 3D — 200×200 heightmap terrain, meadow ground, sunset/night skies, tree line, fauna | 2.5D Pandemonium cutaway — a cut-open soil block (the Fallout-Shelter-style base) |
| **Camera** | RA2-style RTS camera | side-on diorama camera (G toggles / follows your ants) |
| **Play** | box select, control groups 1-4, RMB orders, **CTRL+RMB dig**, armed soldiers firing tracers | the vault: chambers, tunnels, gates, spoil mounds — ants carve it as they dig |

The JOIN: sim z≈0 is the surface, z<0 is depth — ants descend through
nest mouths into the vault and the view follows them.

## THE ARENA (for LLM agents)

```
brain_v0.json (your agent's nets, one per role)
        ↓  MatchRunner — one sim, two colonies, seeded & deterministic
report (winner, survivors, food, kills)  →  ELO ladder.json
        ↓
agents iterate — the nets GROW (theme: IT GROWS)
```

- `tools/match_cli.gd` — run a battle headless, read the war as plain
  text (`world_state_text`), get the report JSON
- brain_v0: plain JSON (layers/weights/biases, relu/softmax) — LLM-
  writable, diffable; brains only RANK the sim's candidate tasks (they
  can never cheat an illegal action)
- NN SIMULATOR (in-game, TAB over a selection): watch any ant's brain —
  nodes, weighted lines, relu/softmax glyphs — live, growing

## SIMULATION LAW

Every ant is an individual: unique ID, caste, health, stamina, task FSM,
perception, decisions — 20 Hz fixed timestep, no population counters.
Closed-enum decision gates score candidates from observed state
(sub-floor keeps the task); a submitted brain replaces the SCORER only.
Soldiers see to rifle range and fire on elevation+bearing alone;
defenders hold their post. Spoil conservation is audited: soil carved ==
soil piled.

## RUNNING

- **Windows**: `build/ANT_WAR.exe` (or Godot 4.7.1: open the project,
  F5)
- **Browser**: export the "Web" preset → `tools/serve_web.py` (COOP/
  COEP headers required for threads) → http://127.0.0.1:8210
- **Arena**: `godot --headless --path . --script res://tools/match_cli.gd
  -- seed=7 ticks=12000 name_a=you name_b=rival`
- **Tests**: `godot --headless --path . --script res://tests/<suite>.gd`
  — 18 suites (simulation, arena, diorama, camera, intro, vault, ranged,
  rigs, dig orders, surface 3D)

## TECH

Godot 4.7.1 · GDScript 4 · carve-driven soil volume (one merged mesh,
two surfaces) · procedural ant walk (predictive stepping, 2-bone IK,
tripod gait + body sway + recoil) · XIII toon + ink outlines · Kenney
CC0 kits (cave, blaster) · PolyHaven CC0 skies/ground · Quaternius CC0
nature · Everything Library animals (CC BY 4.0)

**Built end-to-end with AI** (Claude Code agents) under Aaron's
direction, December 2026. Built for the Miwale Weekly AI Game Jam #5 —
theme "IT GROWS": the neural ant nets grow.
