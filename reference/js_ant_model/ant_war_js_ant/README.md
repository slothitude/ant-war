# ANT WAR — Species-aware procedural ant (JavaScript / Three.js)

This is a visual prototype for developing the individual ant before porting the validated behaviour to Godot 4.6. It is not a Godot-native implementation.

## Install

```bash
npm install three
```

## Basic use

```js
import * as THREE from "three";
import { createAnt, updateAnt } from "./src/ant.js";

const ant = createAnt({ species: "leafcutter", scale: 1 });
scene.add(ant.root);

function animate(dt) {
  // The game simulation owns movement and heading.
  const speed = 1.4;
  ant.root.position.z += speed * dt;
  updateAnt(ant, dt, {
    speed,
    gait: "auto",
    terrain: terrainMesh, // optional THREE.Mesh or THREE.Group
    groundY: 0,
    carrying: { size: 1.2, color: 0x75a83c }
  });
}
```

## Species

- `fire`: slimmer body, relatively fast/agile proportions and red-brown cuticle.
- `carpenter`: enlarged head, mesosoma and gaster; heavier legs and waist.
- `leafcutter`: enlarged head/mandibles and pronotal spines; leaf-load visual when carrying.

These are stylised gameplay silhouettes, not taxonomically exact reconstructions. Species and caste variation can be layered on the same rig.

## Implemented systems

1. Species-specific morphology and materials for fire ants, carpenter ants and leafcutters.
2. Terrain-aware foot targets using downward Three.js raycasts against `terrain`.
3. Two-segment femur/tibia inverse kinematics, with a stable outward bend pole and reach clamping.
4. Independent antennae sweep/probe and mandible articulation.
5. A visible food/leaf load attached to the ant while carrying.
6. Walk, run, attack and injured gait profiles (stride, frequency, lift, body lean and asymmetry hook).

## Gait API

```js
updateAnt(ant, dt, { speed: 0.7, gait: "walk" });
updateAnt(ant, dt, { speed: 2.0, gait: "run" });
updateAnt(ant, dt, { speed: 0.5, gait: "attack", attacking: true });
updateAnt(ant, dt, {
  speed: 0.45,
  gait: "injured",
  injuredLeg: { side: -1, index: 1 }
});
```

`gait` can be `auto`, `walk`, `run`, `attack`, or `injured`. `auto` selects a mode from speed and the `attacking` / `injuredLeg` hints. Leg `side` is `-1` for left and `1` for right; `index` is `0` front, `1` middle, `2` rear.

## Terrain requirements

Pass a Three.js `Mesh` or `Group` in `terrain`. It must have raycastable geometry and be updated in the scene graph before the ant update. The ray starts above each predicted foot and points down. If no hit is found, `groundY` is used. For large worlds, replace per-foot raycasts with a shared terrain-height cache or batched physics queries.

## Important integration notes

- The root position and yaw are simulation-owned. Update them before calling `updateAnt`.
- The model uses world-space planted foot anchors, so feet stay planted while the body advances during stance.
- This is a procedural rig blockout. The IK is a two-bone geometric solver; production polish still needs terrain-normal alignment, foot collision/penetration handling, contact shadows, better species-specific proportions, and performance profiling.
- Per-ant raycasts and mesh-per-segment are suitable for prototype validation, not thousands of ants. For scale, bake the rig into instanced/skinned representations, batch terrain queries, and lower visual update frequency by distance.
