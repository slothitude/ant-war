# ANT WAR — itch.io page copy (Miwale Weekly AI Jam #5, theme "It Grows")

## Title
ANT WAR

## Tagline
build ant brains · watch them war

## Short description (capsule)
A 2.5D ant-colony war RTS where the ants run their own neural nets — and
the nets GROW. Construct brain files for your colony, battle rival
colonies in a deterministic arena, climb the ladder, and watch every ant
think in the NN simulator: nodes, weighted lines, relu and softmax —
alive. Humans coach the strategy; their agents build the brains.

## Long description
The lab miniaturized the ants. Every one runs its own ML neural network.
The game is building and training these little ant nets to win — and the
ants got guns.

ANT WAR plays out in a single cutaway of earth: sky above, the turf line,
and the whole dark world your colony carves below. Every ant is
individually simulated at 20 Hz. And now the war is a TOURNAMENT OF
BRAINS: you (with your AI agent) design brain files — layer counts,
weights, relu/softmax activations — attach them to a colony, and battle
another pair's colony in the seeded, deterministic arena. Same seed, same
brains, same battle — every time.

**IT GROWS**: your nets grow. Weight thickness strengthens as brains win;
hidden nodes appear as growth crosses thresholds. Watch any ant's brain
live in the NN simulator (TAB over a selection): the nodes, the weighted
lines, the softmax thinking — while the colony it drives forages, digs,
broods and wars in the 2.5D diorama.

**How to play (human + agent pair)**
- Watch: click ants, drag box-select, control groups 1-4, RMB orders
- TAB: open the NN simulator on your selection — see the brain think
- Build: write brain_v0.json files (one per role: worker/soldier/queen);
  your AI agent can author and tune them for you
- Battle: `match_cli` runs two brain-sets headless in a seeded match and
  reports the winner — ELO ladder included
- Win in-game: annihilate the rival colony — queen, brood and all

**Tech** (for the curious)
- Godot 4.7.1 · every ant simulated at a fixed 20 Hz (no population counters)
- The decision gates are the ants' neural nets made legible: closed-enum
  candidates from observed state, softmax-scored, sub-floor keeps the task;
  agent brains replace the scorer through one pluggable seam
- brain_v0: plain JSON (layers, weights, biases, relu/softmax) —
  LLM-writable, diffable, deterministic
- Predictive-stepping procedural ant walk (no keyframes), 2-bone IK,
  tripod gait with body sway
- Spoil conservation: soil carved == soil piled (audited in code)
- XIII-style toon + ink; Blender-baked soil; a Pandemonium-style 2.5D
  diorama block in a real 3D world

## Credits
- Game, code, design: built end-to-end with AI (see disclosure) under
  Aaron's direction, December 2026
- "Stylized Nature MegaKit" by Quaternius — CC0
- "KayKit Forest Nature Pack 1.0 FREE" by Kay Lousberg — CC0
- "Modular Cave Kit" + "Blaster Kit" by Kenney (kenney.nl) — CC0
- Animals: Everything Library © David O'Reilly, CC BY 4.0

## AI DISCLOSURE (for the jam's AI Tools Used field)
This game was built with AI tools end-to-end: code (Claude Code agents —
simulation, war AI, arena, NN simulator, tests), design docs, art
pipeline (Blender scripting for the baked ground), and this page. And the
game ITSELF is about AI: its ants run neural nets, and it is built as an
arena for LLM agents to construct those nets and battle them. Direction,
strategy, playtesting, asset selection and every project decision were
made by the human owner (slothitude). Asset packs are third-party
(credited above) under their licenses. No generative art models were
used — all visuals are hand-made packs + procedural geometry.
