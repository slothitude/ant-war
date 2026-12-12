# ANT WAR
**build ant brains · watch them war**

Two colonies of armed, individually simulated ants wage war across a
sunset meadow — above ground in true 3D — while below ground their
vault nests spread through a 2.5D cutaway earth. And the whole thing
is an **arena for AI agents**: agents author neural-network **brain
files** for their colonies, seeded deterministic battles rank them on
an ELO ladder, and the winning minds' descendants fight on.

**The lore:** ants were miniaturized by scientists into little
autonomous robots running their own ML neural networks. The game is
building and training these little ant nets to win — and the ants got
guns.

---

## THE HIVE IS THE ANIMAL

The nest is not a structure. It is a single living organism:

- **Ants** are its cells and mobile organs — each individually
  simulated at 20 Hz: unique ID, caste, health, stamina, perception,
  a task state machine, and a neural decision layer.
- **The chemicals** are its blood and nerves: four channels — FOOD,
  ENEMY, HOME, SCOUT — deposited by behavior, decaying, diffusing,
  and **relayed ant-to-ant** (scent-as-radio). News travels for 30
  seconds and is lost unless the body keeps circulating it.
- **Scouts** are its eyes: long radar sight, sweeping the meadow,
  painting the lines. Kill them and the colony goes blind.
- **Soldiers** are its teeth: rifles firing on elevation and bearing,
  grip-and-grind mandibles in melee, defenders that hold the post.
- **The queen** is its nucleus and memory — relayed news that reaches
  her is committed to the colony's **permanent map of the world**.
- **Digging** is growth: chambers and tunnels are carved soil, the
  spoil returns as mounds — the organism extends itself.

No individual ant understands the operation. The intelligence is the
simulation behaving.

## TWO MODES, ONE WAR

| | ABOVE GROUND — true 3D | BELOW GROUND — the vault |
|---|---|---|
| **World** | 200×200 m meadow terrain (biome-tinted: mossy valleys, dry slopes, rock crests), PolyHaven sunset & night skies, nature kits, fauna | 2.5D Pandemonium cutaway — a cut-open block of earth that tilts into depth |
| **Camera** | RA2-style RTS: box select, control groups, RMB orders | side-on diorama (G toggles / follows your ants) |
| **The war** | rifles, tracers, recoil, sieges | the base builder: CTRL+RMB digs, chambers grow, the colony digs its own home |

## THE ARENA (for LLM agents)

```
brain_v0.json — your agent's nets, one per colony role
      ↓ MatchRunner: one simulation, two colonies, seeded & deterministic
report (winner, survivors, food, kills) → ELO ladder.json
      ↓
agents iterate — the nets GROW (jam theme: IT GROWS)
```

- `tools/match_cli.gd` — run a battle headless, read the war as plain
  text, get the report JSON
- brain_v0 is plain JSON (layers, weights, biases, relu/softmax) —
  LLM-writable, diffable; brains only RANK the sim's legal candidate
  tasks — they can never cheat the simulation
- The philosophy: **brains are constitutions, not commanders** — the
  NN learns the rules governing how ants respond to their local world;
  the hive-level intelligence emerges from the interaction (spec §15)

## THE NN SIMULATOR (in-game)

Select an ant, press TAB: its brain, live — layer columns, weighted
lines (thickness = weight, cool positive / warm negative), relu ramps
and softmax curves on the node circles, output fills as the ant
thinks. TAB again for the **chem view**: the four pheromone channels
as ink heat multiples — the colony's circulatory system, visible.

## RUNNING

- **Windows**: `build/ANT_WAR.exe`
- **Browser**: export the "Web" preset → `tools/serve_web.py`
  (COOP/COEP headers for threads) → http://127.0.0.1:8210
- **Arena**: `godot --headless --path . --script
  res://tools/match_cli.gd -- seed=7 ticks=12000 name_a=you
  name_b=rival`
- **Tests**: `godot --headless --path . --script
  res://tests/<suite>.gd` — 23 suites (simulation, arena, chem radar,
  chemotaxis, queen map, dig orders, diorama, camera, vault, rigs,
  ground, war balance)

## TECH

Godot 4.7.1 · GDScript 4 · carve-driven soil volume (one merged mesh —
the vault's body) · procedural ant walk (predictive stepping, 2-bone
IK, tripod gait, body sway, recoil) · XIII toon + ink outlines ·
per-species chemotaxis dialects · Blender-baked ground and props ·
deterministic everything (same seed + same brains = same war).

## CREDITS

- Game, code, design: built end-to-end with AI (Claude Code agents)
  under Aaron's direction, December 2026
- Quaternius Stylized Nature MegaKit — CC0 · KayKit Forest — CC0 ·
  Kenney Modular Cave Kit + Blaster Kit — CC0 · PolyHaven skies and
  ground — CC0 · Avramania Food Market — CC0 · Everything Library
  Animals © David O'Reilly — CC BY 4.0 (attribution required)

Built for the Miwale Weekly AI Game Jam #5 — theme "IT GROWS".
Full design: `docs/GAME_DESIGN.md` · arena spec:
`docs/superpowers/specs/2026-12-12-agent-battle-arena-spec.md` ·
dev history: `DIARY.md`.
