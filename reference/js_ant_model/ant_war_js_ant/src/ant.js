import * as THREE from "three";

/**
 * ANT WAR — procedural individual ant model.
 * Local axes: +Z forward, +Y up. Requires Three.js.
 *
 * createAnt({ species: "fire" | "carpenter" | "leafcutter", scale })
 * updateAnt(ant, dt, {
 *   speed, turnRate, gait: "auto"|"walk"|"run"|"attack"|"injured",
 *   terrain: THREE.Object3D, groundY, velocity: THREE.Vector3,
 *   carrying: true | { size, color }, attacking, injuredLeg: { side, index }
 * })
 *
 * The simulation owns root position and yaw. This module owns pose/visuals.
 */

const UP = new THREE.Vector3(0, 1, 0);
const DOWN = new THREE.Vector3(0, -1, 0);
const _a = new THREE.Vector3();
const _b = new THREE.Vector3();
const _c = new THREE.Vector3();
const _d = new THREE.Vector3();
const _raycaster = new THREE.Raycaster();
const TAU = Math.PI * 2;

const SPECIES = {
  fire: {
    body: 0x71301d, dark: 0x32140f, highlight: 0xa64c27,
    head: 0.98, thorax: 0.88, gaster: 0.94, leg: 1.0,
    mandible: 1.0, waist: 0.78, spines: false, description: "slender, fast, aggressive"
  },
  carpenter: {
    body: 0x261b17, dark: 0x100d0b, highlight: 0x594033,
    head: 1.18, thorax: 1.16, gaster: 1.18, leg: 1.08,
    mandible: 1.12, waist: 1.12, spines: false, description: "large, robust, broad-headed"
  },
  leafcutter: {
    body: 0x493027, dark: 0x211713, highlight: 0x80533b,
    head: 1.12, thorax: 0.96, gaster: 0.9, leg: 1.06,
    mandible: 1.28, waist: 0.9, spines: true, description: "large head and powerful cutting jaws"
  }
};

function mat(color, roughness = 0.78, metalness = 0) {
  return new THREE.MeshStandardMaterial({ color, roughness, metalness });
}
function sphere(parent, name, pos, size, material, detail = 18) {
  const mesh = new THREE.Mesh(new THREE.SphereGeometry(1, detail, Math.max(10, Math.floor(detail * .7))), material);
  mesh.name = name; mesh.position.copy(pos); mesh.scale.copy(size);
  mesh.castShadow = true; mesh.receiveShadow = true; parent.add(mesh); return mesh;
}
function segment(parent, name, r0, r1, material, sides = 8) {
  const mesh = new THREE.Mesh(new THREE.CylinderGeometry(r1, r0, 1, sides), material);
  mesh.name = name; mesh.castShadow = true; mesh.receiveShadow = true; parent.add(mesh); return mesh;
}
function between(mesh, from, to) {
  _a.subVectors(to, from);
  const len = Math.max(_a.length(), 0.0001);
  mesh.position.copy(from).addScaledVector(_a, .5);
  mesh.quaternion.setFromUnitVectors(UP, _a.normalize());
  mesh.scale.set(1, len, 1);
}
function smooth(t) { return t * t * (3 - 2 * t); }

function makeAntenna(parent, side, m, scale) {
  const pivot = new THREE.Group();
  pivot.name = side < 0 ? "AntennaLeft" : "AntennaRight";
  pivot.position.set(side * .105 * scale, .13 * scale, .56 * scale);
  parent.add(pivot);
  const socket = sphere(pivot, "AntennaSocket", new THREE.Vector3(), new THREE.Vector3(.034,.034,.034).multiplyScalar(scale), m, 10);
  const p0 = new THREE.Vector3();
  const p1 = new THREE.Vector3(side * .025, .105, .11).multiplyScalar(scale);
  const p2 = new THREE.Vector3(side * .055, .17, .19).multiplyScalar(scale);
  const p3 = new THREE.Vector3(side * .075, .18, .28).multiplyScalar(scale);
  const scape = segment(pivot, "Scape", .018*scale, .014*scale, m);
  const pedicel = segment(pivot, "Pedicel", .014*scale, .011*scale, m, 7);
  const funiculus = segment(pivot, "Funiculus", .011*scale, .008*scale, m, 7);
  between(scape,p0,p1); between(pedicel,p1,p2); between(funiculus,p2,p3);
  const club = sphere(pivot, "AntennaClub", p3, new THREE.Vector3(.025,.025,.06).multiplyScalar(scale), m, 12);
  return { pivot, club, side, phase: side * .7 };
}

function makeMandible(parent, side, m, species, s) {
  const pivot = new THREE.Group();
  pivot.name = side < 0 ? "MandiblePivotLeft" : "MandiblePivotRight";
  pivot.position.set(side * .075*s, .355*s, .605*s);
  parent.add(pivot);
  const jaw = sphere(pivot, "Mandible", new THREE.Vector3(side*.025*s, -.015*s, .075*s),
    new THREE.Vector3(.043*species.mandible*s,.052*s,.125*species.mandible*s), m, 14);
  jaw.rotation.x = -.22; jaw.rotation.z = side * -.22;
  const tooth = new THREE.Mesh(new THREE.ConeGeometry(.018*s,.065*s,8),m);
  tooth.name = "MandibleTooth"; tooth.position.set(side*.025*s,-.025*s,.17*s);
  tooth.rotation.x = Math.PI/2; tooth.castShadow = true; pivot.add(tooth);
  return { pivot, side };
}

function makeLeg(body, side, index, anchor, legMat, jointMat, footMat, s, species) {
  const group = new THREE.Group(); group.name = `Leg_${side}_${index}`; body.add(group);
  const coxa = segment(group,"Coxa",.045*s*species.leg,.035*s*species.leg,legMat,8);
  const hip = sphere(group,"HipJoint",new THREE.Vector3(),new THREE.Vector3(.058,.058,.058).multiplyScalar(s),jointMat,10);
  const femur = segment(group,"Femur",.052*s*species.leg,.037*s*species.leg,legMat,9);
  const kneeJoint = sphere(group,"KneeJoint",new THREE.Vector3(),new THREE.Vector3(.043,.043,.043).multiplyScalar(s),jointMat,10);
  const tibia = segment(group,"Tibia",.031*s*species.leg,.021*s*species.leg,legMat,8);
  const ankleJoint = sphere(group,"AnkleJoint",new THREE.Vector3(),new THREE.Vector3(.026,.026,.026).multiplyScalar(s),jointMat,9);
  const tarsus = segment(group,"Tarsus",.018*s,.010*s,legMat,7);
  const foot = sphere(group,"TarsalFoot",new THREE.Vector3(),new THREE.Vector3(.022,.016,.052).multiplyScalar(s),footMat,9);
  return {
    side,index,anchor:anchor.clone(),group,coxa,hip,femur,kneeJoint,tibia,ankleJoint,tarsus,foot,
    footWorld:new THREE.Vector3(),stepStart:new THREE.Vector3(),stepEnd:new THREE.Vector3(),
    phaseOffset: tripodB(side,index) ? .5 : 0, lastSwing:false, initialized:false,
    swingT:0, stepping:false, s, injured:false, footBaseScale:foot.scale.clone()
  };
}
function tripodB(side,index) {
  // Tripod A: left front + right middle + left rear. Tripod B is its complement.
  return (side===1 && index===0) || (side===-1 && index===1) || (side===1 && index===2);
}

/** Two-bone IK: returns knee between root and target, bent outward and slightly forward. */
function solveTwoBone(root, target, length1, length2, bend, out) {
  _a.subVectors(target,root);
  let distance = _a.length();
  const minD = Math.abs(length1-length2)+1e-5;
  const maxD = length1+length2-1e-5;
  distance = THREE.MathUtils.clamp(distance,minD,maxD);
  _a.normalize();
  const along = (length1*length1-length2*length2+distance*distance)/(2*distance);
  const height = Math.sqrt(Math.max(0,length1*length1-along*along));
  _b.copy(bend).addScaledVector(_a,-bend.dot(_a));
  if (_b.lengthSq()<1e-8) _b.set(1,0,0).addScaledVector(_a,-_a.x);
  _b.normalize();
  out.copy(root).addScaledVector(_a,along).addScaledVector(_b,height);
  return out;
}

function updateLegPose(ant, leg, localFoot) {
  const s=leg.s, side=leg.side, i=leg.index, species=ant.species;
  // Keep these vectors private: the segment-placement helper uses shared scratch vectors.
  const hip = new THREE.Vector3(leg.anchor.x*.82,leg.anchor.y,leg.anchor.z);
  const coxaEnd = new THREE.Vector3(side*.235*s,leg.anchor.y-.015*s,leg.anchor.z+(i===0?.025:i===2?-.025:0));
  const knee = new THREE.Vector3();
  const ankle = localFoot.clone().add(new THREE.Vector3(-side*.025*s,.065*s,0));
  const femurLen = [.29,.31,.30][i]*s*species.leg;
  const tibiaLen = [.39,.42,.40][i]*s*species.leg;
  const bend = new THREE.Vector3(side*.9,.35,i===0?.45:i===2?-.45:.05);
  solveTwoBone(coxaEnd,ankle,femurLen,tibiaLen,bend,knee);
  leg.hip.position.copy(hip); between(leg.coxa,hip,coxaEnd);
  between(leg.femur,coxaEnd,knee); leg.kneeJoint.position.copy(knee);
  between(leg.tibia,knee,ankle); leg.ankleJoint.position.copy(ankle);
  between(leg.tarsus,ankle,localFoot); leg.foot.position.copy(localFoot);
}

function addFood(body, s) {
  const holder = new THREE.Group(); holder.name="CarriedFood"; body.add(holder);
  const foodMat = mat(0x76a83c,.95);
  const leaf = new THREE.Mesh(new THREE.SphereGeometry(.12*s,14,10),foodMat);
  leaf.name="LeafOrFoodLoad"; leaf.scale.set(.9,.12,1.35); leaf.rotation.x=-.35;
  leaf.position.set(0,.31*s,.83*s); leaf.castShadow=true; holder.add(leaf);
  const vein = segment(holder,"LeafVein",.006*s,.003*s,mat(0xc5d88b),6);
  between(vein,new THREE.Vector3(0,.32*s,.72*s),new THREE.Vector3(0,.32*s,.98*s));
  holder.visible=false;
  return holder;
}

export function createAnt(options={}) {
  const speciesName=options.species ?? "fire";
  const species=SPECIES[speciesName] ?? SPECIES.fire;
  const s=options.scale ?? 1;
  const bodyMat=mat(options.color ?? species.body,.74);
  const darkMat=mat(options.darkColor ?? species.dark,.7);
  const hiMat=mat(options.highlightColor ?? species.highlight,.62);
  const eyeMat=mat(0x090706,.22,.04);
  const legMat=mat(species.dark,.78), jointMat=mat(species.body,.72), footMat=mat(0x120e0b,.9);
  const root=new THREE.Group(); root.name=`Ant_${speciesName}`; root.scale.setScalar(1);
  const body=new THREE.Group(); body.name="Body"; root.add(body);

  sphere(body,"Head",new THREE.Vector3(0,.48,.39).multiplyScalar(s),new THREE.Vector3(.235*species.head,.205*species.head,.245*species.head).multiplyScalar(s),bodyMat,28);
  sphere(body,"Clypeus",new THREE.Vector3(0,.405,.575).multiplyScalar(s),new THREE.Vector3(.14,.085,.075).multiplyScalar(s),hiMat,18);
  sphere(body,"Mesosoma",new THREE.Vector3(0,.48,.015).multiplyScalar(s),new THREE.Vector3(.155*species.thorax,.15*species.thorax,.31*species.thorax).multiplyScalar(s),hiMat,24);
  sphere(body,"Pronotum",new THREE.Vector3(0,.49,.19).multiplyScalar(s),new THREE.Vector3(.17,.145,.14).multiplyScalar(s),bodyMat,20);
  sphere(body,"Petiole",new THREE.Vector3(0,.47,-.255).multiplyScalar(s),new THREE.Vector3(.075*species.waist,.085,.105).multiplyScalar(s),darkMat,16);
  sphere(body,"PostPetiole",new THREE.Vector3(0,.465,-.37).multiplyScalar(s),new THREE.Vector3(.085*species.waist,.09,.085).multiplyScalar(s),hiMat,16);
  sphere(body,"Gaster",new THREE.Vector3(0,.47,-.66).multiplyScalar(s),new THREE.Vector3(.245*species.gaster,.205*species.gaster,.31*species.gaster).multiplyScalar(s),bodyMat,28);
  for(let j=0;j<3;j++) sphere(body,`GasterBand_${j}`,new THREE.Vector3(0,.47,-(.48+j*.105)).multiplyScalar(s),new THREE.Vector3(.247*species.gaster,.205*species.gaster,.022).multiplyScalar(s),darkMat,18);

  for(const side of [-1,1]) {
    sphere(body,`CompoundEye_${side}`,new THREE.Vector3(side*.205,.535,.465).multiplyScalar(s),new THREE.Vector3(.062,.071,.052).multiplyScalar(s),eyeMat,18);
  }
  const antennae=[makeAntenna(body,-1,darkMat,s),makeAntenna(body,1,darkMat,s)];
  const mandibles=[makeMandible(body,-1,darkMat,species,s),makeMandible(body,1,darkMat,species,s)];
  for(const side of [-1,1]) sphere(body,`MaxillaryPalp_${side}`,new THREE.Vector3(side*.13,.34,.56).multiplyScalar(s),new THREE.Vector3(.018,.045,.025).multiplyScalar(s),hiMat,10);
  if(species.spines) for(const side of [-1,1]) {
    const spine=new THREE.Mesh(new THREE.ConeGeometry(.035*s,.16*s,8),darkMat);
    spine.name=`PronotalSpine_${side}`; spine.position.set(side*.13*s,.61*s,-.02*s);
    spine.rotation.z=side*Math.PI/2; spine.castShadow=true; body.add(spine);
  }

  const legs=[];
  const anchors=[{z:.15,x:.12},{z:-.02,x:.145},{z:-.17,x:.12}];
  for(const side of [-1,1]) for(let i=0;i<3;i++) {
    const a=anchors[i];
    legs.push(makeLeg(body,side,i,new THREE.Vector3(side*a.x*s,.43*s,a.z*s),legMat,jointMat,footMat,s,species));
  }
  const food=addFood(body,s);
  const ant={root,body,legs,antennae,mandibles,food,s,species,speciesName,
    gaitPhase:0,gaitFrequency:2.7,strideLength:.34*s,stepHeight:.13*s,
    speed:0,turnRate:0,bodyBob:0,mode:"walk",_terrain:null,_groundY:0};
  root.updateMatrixWorld(true);
  for(const leg of legs) {
    const local=new THREE.Vector3(leg.side*.43*s,.035*s,leg.anchor.z+(leg.index===0?.34:leg.index===2?-.36:0));
    leg.footWorld.copy(body.localToWorld(local.clone())); leg.initialized=true;
  }
  return ant;
}

function terrainHeight(ant, worldPoint, terrain, groundY) {
  if(!terrain) return groundY;
  _raycaster.set(_a.copy(worldPoint).setY(worldPoint.y+20),DOWN);
  _raycaster.far=50;
  const hits=_raycaster.intersectObject(terrain,true);
  return hits.length ? hits[0].point.y : groundY;
}

function modeSettings(mode) {
  switch(mode) {
    case "run": return {freq:1.65,stride:1.38,lift:1.25,lean:.065};
    case "attack": return {freq:1.22,stride:.66,lift:.72,lean:.10};
    case "injured": return {freq:.62,stride:.58,lift:.42,lean:.13};
    default: return {freq:1,stride:1,lift:1,lean:.025};
  }
}

/** Update visuals. Pass a terrain mesh/group for downward raycasts. */
export function updateAnt(ant, deltaSeconds, options={}) {
  const dt=Math.min(Math.max(deltaSeconds,0),.05);
  const speed=Math.max(0,options.speed ?? ant.speed);
  const turnRate=options.turnRate ?? 0;
  let mode=options.gait ?? "auto";
  if(mode==="auto") mode=options.attacking?"attack":options.injuredLeg?"injured":speed>1.2?"run":"walk";
  const settings=modeSettings(mode);
  const groundY=options.groundY ?? 0;
  const terrain=options.terrain ?? null;
  ant.speed=speed; ant.turnRate=turnRate; ant.mode=mode;
  ant.food.visible=!!options.carrying;
  if(options.carrying && typeof options.carrying==="object") {
    const load=options.carrying;
    ant.food.scale.setScalar(load.size ?? 1);
    const leaf=ant.food.getObjectByName("LeafOrFoodLoad");
    if(leaf && load.color!==undefined) leaf.material.color.setHex(load.color);
  } else ant.food.scale.setScalar(1);

  const normalized=THREE.MathUtils.clamp(speed/1.8,0,1.5);
  const moving=normalized>.025;
  const cycleRate=ant.gaitFrequency*settings.freq*(.3+normalized*1.75);
  if(moving) ant.gaitPhase=(ant.gaitPhase+dt*cycleRate*TAU)%TAU;
  ant.body.position.y=THREE.MathUtils.damp(ant.body.position.y,moving?Math.abs(Math.sin(ant.gaitPhase*2))*.018*normalized:0,12,dt);
  ant.body.rotation.z=THREE.MathUtils.damp(ant.body.rotation.z,-turnRate*.035,8,dt);
  ant.body.rotation.x=THREE.MathUtils.damp(ant.body.rotation.x,moving?-settings.lean*normalized:0,7,dt);
  if(mode==="injured") ant.body.rotation.z+=Math.sin(ant.gaitPhase)*.012;

  ant.root.updateMatrixWorld(true);
  const forward=new THREE.Vector3(0,0,1).applyQuaternion(ant.root.quaternion);
  const velocity=options.velocity?.clone?.() ?? forward.clone().multiplyScalar(speed);
  const swingFraction=mode==="run"?.43:mode==="attack"?.34:mode==="injured"?.25:.38;

  for(const leg of ant.legs) {
    const hurt=options.injuredLeg && options.injuredLeg.side===leg.side && options.injuredLeg.index===leg.index;
    leg.injured=!!hurt;
    const phase=((ant.gaitPhase/TAU+leg.phaseOffset)%1+1)%1;
    const inSwing=phase<swingFraction;
    const localFoot=new THREE.Vector3();
    if(!leg.initialized) {
      const seed=leg.anchor.clone().add(new THREE.Vector3(leg.side*.3,-.39,leg.index===0?.25:leg.index===2?-.25:0));
      leg.footWorld.copy(ant.body.localToWorld(seed)); leg.initialized=true;
    }
    if(moving && inSwing && !leg.lastSwing) {
      leg.stepping=true; leg.swingT=0; leg.stepStart.copy(leg.footWorld);
      const stride=ant.strideLength*settings.stride*(hurt?.52:1);
      const predicted=leg.anchor.clone();
      predicted.x+=leg.side*.31*ant.s;
      predicted.z+=(leg.index===0?.32:leg.index===2?-.32:0)*ant.s;
      predicted.addScaledVector(forward,stride*.55);
      const target=ant.root.localToWorld(predicted);
      target.addScaledVector(velocity,.16);
      target.y=terrainHeight(ant,target,terrain,groundY)+.025*ant.s;
      leg.stepEnd.copy(target);
    }
    if(leg.stepping && moving) {
      leg.swingT=Math.min(1,leg.swingT+dt*cycleRate/swingFraction);
      const t=smooth(leg.swingT);
      leg.footWorld.lerpVectors(leg.stepStart,leg.stepEnd,t);
      leg.footWorld.y=THREE.MathUtils.lerp(leg.stepStart.y,leg.stepEnd.y,t)+Math.sin(Math.PI*t)*ant.stepHeight*settings.lift;
      if(leg.swingT>=1) { leg.footWorld.copy(leg.stepEnd); leg.stepping=false; }
    } else if(!moving) {
      leg.stepping=false;
      const rest=leg.anchor.clone();
      rest.x+=leg.side*.31*ant.s;
      rest.z+=(leg.index===0?.30:leg.index===2?-.30:0)*ant.s;
      rest.y=0;
      const restWorld=ant.root.localToWorld(rest);
      restWorld.y=terrainHeight(ant,restWorld,terrain,groundY)+.025*ant.s;
      leg.footWorld.lerp(restWorld,1-Math.exp(-8*dt));
    } else if(!leg.stepping) {
      // Stance foot remains fixed in world space; body moves over it.
    }
    leg.lastSwing=inSwing;
    localFoot.copy(ant.body.worldToLocal(leg.footWorld.clone()));
    // Ground-normal adaptation: orient the tarsal foot to the sampled surface.
    updateLegPose(ant,leg,localFoot);
    leg.foot.scale.copy(leg.footBaseScale).multiplyScalar(hurt ? .75 : 1);
  }

  // Sensory antennae sweep and probe independently, with a faster response in attack mode.
  const antennaRate=mode==="attack"?9:mode==="run"?6:3.2;
  for(const antenna of ant.antennae) {
    const p=ant.gaitPhase*antennaRate*.22+antenna.phase;
    antenna.pivot.rotation.x=.12+Math.sin(p)*.19+(mode==="attack"?.18:0);
    antenna.pivot.rotation.y=antenna.side*(.12+Math.cos(p*.73)*.22);
    antenna.pivot.rotation.z=antenna.side*(-.22+Math.sin(p*.61)*.12);
  }
  // Mandibles open/close while feeding or attacking; otherwise make small exploratory motions.
  const jawActivity=mode==="attack"?.75:(options.carrying ? .25 : .12);
  for(const jaw of ant.mandibles) {
    const oscillation=Math.sin(ant.gaitPhase*(mode==="attack"?4:1.7)+jaw.side)*jawActivity;
    jaw.pivot.rotation.y=jaw.side*(.12+oscillation*.32);
    jaw.pivot.rotation.x=-.08+Math.max(0,oscillation)*.12;
  }
}
