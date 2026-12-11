# ANT WAR — itch.io page copy (Miwale Weekly AI Jam #5)

## Title
ANT WAR

## Tagline
dig · forage · war

## Short description (capsule)
A 2.5D ant-colony war RTS told like a graphic novel. Command FIRE HILL:
foragers haul seeds to the granary, the queen turns food into brood, soldiers
grip and grind the enemy — and your rival colony's AI will does the same,
honestly, one cutaway slice of earth at a time. Annihilate their queen,
brood and workers before they annihilate yours.

## Long description
You are the WILL of an ant colony. The queen is its BODY. The ants are its
HANDS.

ANT WAR plays out in a single cutaway of earth — sky above, the turf line
with its trees, and the whole dark world your colony carves below. Every ant
is individually simulated at 20 Hz: a nameless worker becomes a forager,
hauls seeds home, feeds the larvae; the queen lays only what food has paid
for; soldiers lock enemies in a grip and grind them down; the fallen become
carrion that feeds the colony. War is honest on both sides — the enemy AI
runs on the same costs, the same perception, the same laws.

**How to play**
- LMB select (drag = box select) · RMB move · CTRL+1..4 control groups
- Your colony digs its own nest — chambers and tunnels are carved soil,
  and every grain carved comes back up as a spoil mound
- Grow: food → eggs → larvae (feed them!) → pupae → adults
- Win: annihilate the rival colony — queen, brood and all
- Lose: FIRE HILL falls the same way

**Tech** (for the curious)
- Godot 4.7.1 · every ant simulated at a fixed 20 Hz (no population counters)
- Predictive-stepping procedural ant walk (no keyframes), 2-bone IK, tripod
  gait with body sway
- Closed-enum decision gates for every ant and the enemy AI — candidates
  from observed state, confidence-scored, sub-floor keeps the previous task
- Spoil conservation: soil carved == soil piled (audited in code)
- XIII-style toon + ink outlines; Blender-baked soil; pixel-art earth

## Credits
- Game, code, design: built end-to-end with AI (see disclosure) under
  Aaron's direction, December 2026
- "Stylized Nature MegaKit" by Quaternius — CC0
- "KayKit Forest Nature Pack 1.0 FREE" by Kay Lousberg — CC0
- Animals: Everything Library © David O'Reilly, CC BY 4.0
- "Underground Tileset" by Zonee Work — purchased license (in-game use)

## AI DISCLOSURE (for the jam's AI Tools Used field)
This game was built with AI tools end-to-end: code (Claude Code agents —
gameplay, simulation, AI opponent, tests), art pipeline (Blender scripting
for the baked ground texture), design docs, and this page. Direction,
playtesting, asset selection, and every project decision were made by the
human owner (slothitude). Asset packs are third-party (credited above) and
used under their licenses. No generative art models were used — all visuals
are hand-made packs + procedural geometry.
