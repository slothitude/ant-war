# ANT WAR — Project Specification

**Version:** 1.0  
**Engine:** Godot 4.6  
**Milestone:** M1 — The World  
**Reference:** Command & Conquer: Red Alert 2

---

## 1. Foundational Design Decisions

### 1.1 Individual Ant Simulation

Every ant is a fully simulated entity with:

- **Unique ID** — Integer identifier, never reused
- **Species & Caste** — Fire ant / Carpenter ant / Leafcutter; Worker / Soldier / Queen / Male
- **Position & Orientation** — `Vector3` position, `Quaternion` rotation
- **Health & Stamina** — Float values, 0–100
- **Current Task** — Enum: `IDLE`, `MOVE`, `FORAGE`, `BUILD`, `ATTACK`, `DEFEND`, `NURSE`, `DIG`
- **Target** — `Vector3` position or entity ID
- **Movement Speed** — Base speed modified by caste, load, terrain, health
- **Behaviour State** — Finite state machine
- **Perception** — Nearby entities, pheromones, resources, threats
- **Decision-Making** — Utility-based or GOAP planner
- **Individual Life Cycle** — Egg → Larva → Pupae → Adult → Death

**Critical:** We do NOT fake thousands of ants using population counters. Individual state is non-negotiable.

### 1.2 Simulation/Presentation Separation

The simulation kernel runs independently of Godot's scene tree:

- Can run headless for testing, AI training, multiplayer server
- Visual representation (nodes, meshes, animations) is a separate layer
- Communication via defined interfaces only

### 1.3 Fixed Timestep

- Simulation tick rate: **20 Hz** (50 ms per tick)
- Render frame rate: Uncapped, interpolated
- Input sampled at render frame, applied at next simulation tick

---

## 2. Six-System Architecture

### 2.1 WORLD
Terrain generation, soil layers, vegetation, water bodies, obstacles, weather, environmental resources.

### 2.2 SIMULATION
Individual ant entities, life cycles, movement physics, health/stamina, perception, interactions (combat, feeding, trophallaxis).

### 2.3 COLONY
Queen management, population tracking, caste ratios, food storage, construction queue, reproduction, territory claims.

### 2.4 INTELLIGENCE
Pheromone fields (diffusion/evaporation), navigation mesh / flow fields, job board, decision-making, group coordination, enemy AI.

### 2.5 STRATEGY
Player input, command queue, building placement, unit production, warfare, faction mechanics, technology tree, victory conditions.

### 2.6 PRESENTATION
3D rendering, procedural ant animation, camera, UI, sound, particle effects, multiplayer visualization.

---

## 3. M1 — The World: Detailed Specification

### 3.1 Terrain (M1.1)
- Procedural forest-floor battlefield (200×200 m)
- Heightmap from layered noise (base + detail + erosion)
- Texture splatting: soil, leaf litter, moss, rock
- Collision mesh for ant navigation
- Underground layer (separate heightmap, connected by tunnels)

### 3.2 Camera (M1.0 — Done)
- RTS-style: pan (WASD), orbit (RMB + drag), zoom (wheel)
- Bounds clamping to terrain
- Smooth interpolation
- Minimap sync (planned)

### 3.3 Ant Simulation Core (M1.0 — Done)
- `AntState` — Data class for individual ant
- `AntSimulation` — Headless simulation kernel
- Unique ID allocation
- Fixed 20 Hz tick
- Movement: seek target, arrive behavior, no overshoot
- Health/damage system
- Death state (cannot receive orders)

### 3.4 Selection & Orders (M1.0 — Partial)
- Single ant selection (left click raycast)
- Move order (right click → target position)
- Multi-select drag box (M1.4)

### 3.5 Navigation (M1.2)
- Grid-based spatial index (uniform grid, 2 m cells)
- A* on navigation mesh for pathfinding
- Local obstacle avoidance (steering)
- Terrain slope affects speed

### 3.6 Ant Perception (M1.3)
- Vision cone (angle, distance, occlusion)
- Antennal contact (close range, 360°)
- Pheromone sampling at position
- Threat assessment

### 3.7 Performance (M1.5)
- Spatial grid for O(1) neighbor queries
- Staggered thinking (1/20 ants think per tick)
- Instanced rendering for distant ants
- Profiling hooks

### 3.8 Visuals (M1.6)
- Procedural ant model (capsules/spheres → anatomical meshes)
- Six-legged predictive IK animation
- Alternating tripod gait
- Ground-following feet (raycasts)
- Body lean on turns
- LOD: full / simplified / billboard

---

## 4. Data Structures

### 4.1 AntState (scripts/simulation/ant_state.gd)

```gdscript
class_name AntState
enum Caste { WORKER, SOLDIER, QUEEN, MALE }
enum Species { FIRE, CARPENTER, LEAF_CUTTER, ARMY }
enum Task { IDLE, MOVE, FORAGE, BUILD, ATTACK, DEFEND, NURSE, DIG }

var id: int
var species: Species
var caste: Caste
var position: Vector3
var rotation: Quaternion
var health: float = 100.0
var stamina: float = 100.0
var task: Task = Task.IDLE
var target: Variant  # Vector3 or entity ID
var speed: float = 2.0
var max_speed: float = 3.0
var behaviour_state: String = "idle"
var perception_range: float = 5.0
var is_alive: bool = true
var age: float = 0.0
var carry_load: Variant = null
```

### 4.2 AntSimulation (scripts/simulation/ant_simulation.gd)

```gdscript
class_name AntSimulation
signal ant_spawned(ant: AntState)
signal ant_died(ant_id: int)
signal ant_moved(ant_id: int, new_pos: Vector3)

var ants: Dictionary[int, AntState] = {}
var next_id: int = 1
var tick_rate: float = 20.0
var accumulated_time: float = 0.0
var spatial_grid: SpatialGrid
var tick_count: int = 0

func _physics_process(delta: float) -> void:
    accumulated_time += delta
    var tick_time = 1.0 / tick_rate
    while accumulated_time >= tick_time:
        _simulation_tick(tick_time)
        accumulated_time -= tick_time
        tick_count += 1

func spawn_ant(species: AntState.Species, caste: AntState.Caste, position: Vector3) -> AntState:
    ...

func kill_ant(ant_id: int) -> void:
    ...

func order_move(ant_id: int, target: Vector3) -> bool:
    ...

func _simulation_tick(delta: float) -> void:
    ...
```

---

## 5. M1 Testing & Acceptance

### 5.1 Test Suite (tests/test_m1.gd)

| Test | Description |
|------|-------------|
| `test_unique_ids` | Every ant receives a unique integer ID |
| `test_independent_state` | Ants retain independent simulation states |
| `test_movement_towards_target` | Ant moves toward assigned target |
| `test_no_overshoot` | Movement doesn't overshoot destination |
| `test_fixed_timestep` | Simulation advances using fixed time steps |
| `test_damage_reduces_health` | Damage reduces health |
| `test_lethal_damage_kills` | Lethal damage kills ant |
| `test_dead_ants_reject_orders` | Dead ants cannot receive movement orders |
| `test_unknown_id_rejected` | Unknown ant IDs are rejected |

### 5.2 Run Command

```bash
godot --headless --path . --script res://tests/test_m1.gd
```

### 5.3 Expected Output

```
M1 TESTS: PASS
```

---

## 6. M1 Completion Checklist

- [ ] Godot project opens without errors
- [ ] 3D battlefield renders
- [ ] 40+ independent ants spawn
- [ ] Individual movement works
- [ ] RTS camera works
- [ ] Mouse selection works
- [ ] Movement orders work
- [ ] All automated tests pass
- [ ] Performance benchmark recorded

---

## 7. Scaling Strategy (Future-Proofing)

| Count | Approach |
|-------|----------|
| 100 | Full simulation, full visuals |
| 1,000 | Full simulation, instanced rendering, staggered thinking |
| 10,000 | Full simulation, spatial grid, LOD visuals, frustum culling |
| 100,000 | Partitioned simulation, GPU compute for movement, billboard distant |

**Key principle:** Simulation data lives in arrays/dictionaries, NOT in scene tree nodes. Visual nodes are created/destroyed based on camera distance.

---

## 8. Procedural Animation Specification (M1.6)

### 8.1 Leg Anatomy (per leg)
- Coxa (hip) — attaches to thorax
- Femur — upper leg
- Tibia — lower leg
- Tarsus — foot

### 8.2 Tripod Gait
Group A: Front-Left, Middle-Right, Rear-Left  
Group B: Front-Right, Middle-Left, Rear-Right

### 8.3 Predictive Foot Placement
```
P(t) = (1-t)P₀ + tP₁          # Horizontal
Y(t) = 4H·t·(1-t)             # Vertical arc
```

### 8.4 Two-Segment IK
Solve femur/tibia angles for target foot position.

### 8.5 Body Response
- Lean into turns (proportional to angular velocity)
- Bob with stride frequency
- Posture shift when carrying

---

## 9. Asset Pipeline

| Stage | Tool | Output |
|-------|------|--------|
| Modeling | Blender (Python procedural) | `.blend` |
| Export | Blender → glTF 2.0 | `.glb` |
| Import | Godot 4.6 | `.godot/imported/` |
| Runtime | Godot | Scene instances |

**Source of truth:** Blender `.blend` files (procedurally generated). GLB is build artifact.

---

## 10. Version History

| Version | Date | Author | Changes |
|---------|------|--------|---------|
| 1.0 | 2026 | — | Initial specification for M1 |