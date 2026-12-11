# ANT WAR
**A real-time biological strategy game**  
ameisateur.de

---

## Overview

ANT WAR is a real-time strategy game where every ant is an individually simulated entity. No population counters, no approximations — each ant has a unique ID, health, stamina, task, perception, and decision-making.

**Engine:** Godot 4.6  
**Rendering:** 3D realistic  
**Simulation:** Individual ants at 20 Hz fixed timestep  
**Reference:** Command & Conquer: Red Alert 2

---

## Architecture

Six independent systems communicating through defined interfaces:

| System | Responsibility |
|--------|----------------|
| **WORLD** | Terrain, soil, vegetation, water, obstacles, weather, environmental resources |
| **SIMULATION** | Individual ants, life cycles, movement, health, perception, interactions |
| **COLONY** | Queen, population, workers, food, construction, reproduction, territory |
| **INTELLIGENCE** | Pheromones, navigation, jobs, decision-making, group coordination, enemy AI |
| **STRATEGY** | Player commands, construction, production, warfare, factions, technology, victory |
| **PRESENTATION** | 3D rendering, animation, camera, interface, sound, effects, multiplayer |

---

## Milestones

| Milestone | Focus | Status |
|-----------|-------|--------|
| **M1 — The World** | Terrain, camera, individual ant simulation, selection, orders | ✅ Done (2026-12-11) |
| **M2 — The Colony** | Queen, brood, food, construction, territory | ⏳ Planned |
| **M3 — Intelligence** | Pheromones, navigation, jobs, coordination, AI | ⏳ Planned |
| **M4 — Strategy** | Commands, production, warfare, factions, tech, victory | ⏳ Planned |
| **M5 — Polish** | Visuals, sound, effects, multiplayer, optimization | ⏳ Planned |

---

## M1 — The World: Acceptance Gates

All must pass before advancing:

- [x] Godot project opens without errors
- [x] 3D battlefield renders
- [x] 40+ independent ants spawn
- [x] Individual movement works
- [x] RTS camera works (WASD/arrows move, wheel zooms)
- [x] Mouse selection works (left click selects, right click orders)
- [x] Movement orders work
- [x] All automated tests pass (`godot --headless --path . --script res://tests/test_m1.gd` — 16/16, plus `tests/test_m1_sel.gd` 17/17, both ×2 consecutive)
- [x] Performance benchmark recorded (see DIARY.md: 40 ants, avg 7539 ticks/s, min 6205)

---

## Running the Project

```bash
# Open in Godot Editor
godot --path .

# Run headless tests
godot --headless --path . --script res://tests/test_m1.gd

# Expected output: M1 TESTS: PASS
```

---

## Controls

| Input | Action |
|-------|--------|
| WASD / Arrows | Move camera |
| Mouse Wheel | Zoom camera |
| Left Click | Select ant |
| Right Click | Order selected ant to move |
| Shift + Left Click | Drag selection (planned M1.4) |

---

## Project Structure

```
ANT_WAR/
├── project.godot
├── README.md
├── docs/
│   └── PROJECT_SPEC.md
├── scenes/
│   └── main.tscn
├── scripts/
│   ├── world/
│   │   └── world_controller.gd
│   ├── simulation/
│   │   ├── ant_state.gd
│   │   └── ant_simulation.gd
│   └── presentation/
│       ├── ant_visual.gd
│       └── rts_camera.gd
└── tests/
    └── test_m1.gd
```

---

## Design Principles

1. **Individual simulation** — Every ant is an entity with unique state
2. **Simulation/presentation separation** — Simulation runs headless; visuals are optional
3. **Fixed timestep** — 20 Hz simulation clock, decoupled from render frame rate
4. **Procedural animation** — Predictive leg IK, no hand-authored walk cycles
5. **Scalable from day one** — Spatial indexing, instanced rendering, LOD
6. **Test-driven** — Every milestone has automated acceptance tests

---

## License

Proprietary — ameisateur.de