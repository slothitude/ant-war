extends Node3D
class_name AntVisual

## Ant Visual — the kernel ant: body + limbs, translated from the proven
## walking-ant kernel (qwen4/.tmp-minproj/ant_min.gd, 12-11), XIII pass 12-12:
## toon-banded materials, inverted-hull ink outlines, solid cylinder limbs,
## mandibles + mouth, body hairs, tripod sway.
## PRESENTATION only: a pure projection of an AntState. The node follows its
## ant every frame via update_from_simulation(); no simulation state lives
## here. Limb segments are aim-locked local cylinders under animated pivots,
## so nothing can misalign (kernel law).

const MODEL_SCALE := 0.3          # kernel rig is ~5 m long; game ants ~1.6 m
const KERNEL_GROUND_Y := -0.55    # kernel: feet touch this local y

# Sway: tripod weight exchange rocks the body above the planted legs.
const SWAY_ROLL := 0.09
const SWAY_SIDE := 0.05

# Soldier gun (owner directive 12-12: ANTS ARE TANKS — soldiers visibly carry
# Kenney blaster-kit guns). Blaster-E is the kit's scoped rifle — its AABB is
# ~0.19 x 0.28 x 1.64 units, barrel along +Z (stock at -Z, scope/magazine
# around z 0.73), so it points the same way the rig faces with no re-basis.
# The rig is built in kernel units where the ant body is ~4.9 units long
# (abdomen z -2.6 to head front z 2.3): 1.64 * GUN_SCALE = 3.28 rig units
# ≈ 67% of the body — inside the 60-80%-of-body law.
const GUN_PATH := "res://assets/kenney/blaster-kit/Models/GLB format/blaster-e.glb"
# TURRET LAW (owner directive 12-12: "the gun needs to be like a turret on
# the back"): the blaster mounts on the ABDOMEN DECK — elevated, barrel
# forward over the thorax, muzzle reaching the head base. A tank turret
# riding the gait sway.
const GUN_SCALE := 2.4                        # barrel reaches z ≈ 0.8 (past the thorax)
const GUN_MOUNT := Vector3(0, 0.88, -1.2)     # abdomen deck, midline
const GUN_PITCH_RAD := 0.06                   # slight muzzle elevation
const GUN_OUTLINE_WIDTH := 0.03               # gun's own units (~1.64 long)

# RECOIL (owner directive 12-12: "it should shock the ants body when it
# fires"): on last_shot_tick change the body jolts backward and pitches
# up with a hard quadratic decay + a small deterministic shiver, then
# snaps back into the gait sway.
const RECOIL_TIME := 0.28        # seconds of shock
const RECOIL_KICK := 0.55        # backward body jerk (rig units, -Z)
const RECOIL_PITCH := 0.22       # nose-up pitch (rad)
const RECOIL_SHIVER := 0.05      # lateral shiver amplitude (rig units)

# Per-species shell tint (CARPENTER keeps the kernel's near-black shell)
const SPECIES_SHELL := {
	0: Color(0.45, 0.14, 0.06),   # FIRE
	1: Color(0.12, 0.05, 0.02),   # CARPENTER
	2: Color(0.18, 0.22, 0.08),   # LEAF_CUTTER
	3: Color(0.52, 0.30, 0.06),   # ARMY
}

@export var species_id: int = 1
# Caste law: SOLDIER rigs attach the blaster; workers/queens never do.
@export var caste_id: AntState.Caste = AntState.Caste.WORKER

# Shared resources: 40 ants reuse the same meshes and materials.
static var _mesh_cache: Dictionary = {}
static var _mat_cache: Dictionary = {}
# Soldier guns: PackedScenes cached once per run per path; a failed load is
# warned exactly once, then cached as null (no loader thrash).
static var _scene_cache: Dictionary = {}   # path -> PackedScene or null
static var _scene_warned: Dictionary = {}  # paths already warned about

var _rig: Node3D
var _body: Node3D
var _legs: Array = []   # [{hip: Node3D, knee: Node3D, side: float, phase: float}]
var _gait_t := 0.0
var _yaw := 0.0
var _recoil_t := 0.0            # seconds left of shock (0 = settled)
var _seen_shot_tick := -1       # the last_shot_tick this rig already reacted to
# GEN-1: the ant's age rides in every frame from AntState (age-only law).
var age_seconds := 0.0
# The generation of gun actually mounted ("blaster" | "cannon" | "" = bare).
# It may differ from the wanted one when a model failed to import (fallback).
var _gun_kind := ""
# Set when the cannon scene failed to load THIS run: the fallback mount
# stands and the per-frame gate stops retrying the missing resource.
var _cannon_blocked := false

func _ready() -> void:
	_build_rig()

func _build_rig() -> void:
	if _rig:
		return
	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig)
	_rig.scale = Vector3.ONE * MODEL_SCALE
	_rig.position.y = -KERNEL_GROUND_Y * MODEL_SCALE   # kernel feet land on y = 0

	_body = Node3D.new()
	_body.name = "Body"
	_rig.add_child(_body)
	_build_body(_body)
	_build_legs(_rig)
	_attach_gun()   # caste law: soldiers carry their generation's gun

func _build_body(parent: Node3D) -> void:
	var shell := _shell_material()
	var eye := _material(Color(0.02, 0.02, 0.02), 0.05)
	var hair := _material(Color(0.35, 0.18, 0.08), 0.8)

	_ellipsoid(parent, "Abdomen", Vector3(0, 0.42, -1.35), Vector3(0.62, 0.55, 1.25), shell)
	_ellipsoid(parent, "Petiole", Vector3(0, 0.3, -0.15), Vector3(0.16, 0.18, 0.28), shell)
	_ellipsoid(parent, "Thorax", Vector3(0, 0.33, 0.75), Vector3(0.36, 0.36, 0.85), shell)
	_ellipsoid(parent, "Head", Vector3(0, 0.32, 1.75), Vector3(0.42, 0.38, 0.5), shell)
	for s in [1.0, -1.0]:
		_ellipsoid(parent, "Eye%s" % s, Vector3(s * 0.3, 0.55, 2.0), Vector3(0.09, 0.11, 0.11), eye)
		# antennae: two tapering chains per side, elbow up-forward
		_chain(parent, Vector3(s * 0.16, 0.62, 2.05), Vector3(s * 0.4, 1.15, 2.5), 0.05, 6, shell, 0.45)
		_chain(parent, Vector3(s * 0.4, 1.15, 2.5), Vector3(s * 0.5, 1.05, 3.1), 0.03, 5, shell, 0.5)
		# mandibles: solid tapering pincers curving forward-inward; the mouth
		# ball sits tucked between the tips
		_limb(parent, Vector3(s * 0.18, 0.3, 2.12), Vector3(s * 0.26, 0.2, 2.5), 0.014, 0.024)
		_limb(parent, Vector3(s * 0.26, 0.2, 2.5), Vector3(s * 0.06, 0.16, 2.72), 0.004, 0.013)
	_ellipsoid(parent, "Mouth", Vector3(0, 0.22, 2.55), Vector3(0.1, 0.08, 0.1), eye)
	_build_hairs(parent, hair)

func _build_hairs(parent: Node3D, mat: Material) -> void:
	# body hairs: fine speckle chains breaking up the silhouette (game-lite:
	# 8 per side — the lab's full coat is too many meshes for 40 ants)
	var hairs := [
		[Vector3(0.3, 0.62, -1.7), Vector3(0.5, 0.84, -1.92)],
		[Vector3(0.42, 0.5, -1.45), Vector3(0.64, 0.64, -1.6)],
		[Vector3(0.44, 0.32, -1.1), Vector3(0.68, 0.4, -1.2)],
		[Vector3(0.14, 0.6, 0.5), Vector3(0.22, 0.86, 0.38)],
		[Vector3(0.22, 0.55, 0.85), Vector3(0.36, 0.78, 0.8)],
		[Vector3(0.16, 0.55, 1.95), Vector3(0.26, 0.78, 2.0)],
	]
	for h in hairs:
		_chain(parent, h[0], h[1], 0.014, 4, mat, 0.3)
		_chain(parent, Vector3(-h[0].x, h[0].y, h[0].z),
			Vector3(-h[1].x, h[1].y, h[1].z), 0.014, 4, mat, 0.3)

func _build_legs(parent: Node3D) -> void:
	var shell := _shell_material()
	var attach_z := [0.95, 0.55, 0.15]
	var fwd := [0.3, 0.0, -0.3]
	var idx := 0
	for side in [1.0, -1.0]:
		for i in range(3):
			# tripod gait: (L-front, R-mid, L-back) vs (R-front, L-mid, R-back)
			var phase := 0.0 if (idx % 2) == 0 else PI
			_build_leg(parent, shell, side, i, attach_z[i], fwd[i], phase)
			idx += 1

func _build_leg(parent: Node3D, mat: Material, side: float, i: int,
		az: float, fwd: float, phase: float) -> void:
	# hip pivot at the thorax side; knee pivot at the joint; solid cylinders
	# fill the segments (locked to the pivots' local space, so pivot rotation
	# animates the whole limb — kernel law).
	var hip := Node3D.new()
	hip.name = "Hip%d%d" % [int(side), i]
	hip.position = Vector3(side * 0.22, 0.18, az + fwd * 0.2)
	parent.add_child(hip)

	# femur up+out, tibia down to the ground (hip.y - 0.73 in kernel units)
	var knee_local := Vector3(side * 0.5, 0.42, fwd * 0.15)
	var foot_local := Vector3(side * 0.6, -0.73, fwd * 0.4)

	_limb(hip, Vector3.ZERO, knee_local, 0.05, 0.028)
	var knee := Node3D.new()
	knee.name = "Knee"
	knee.position = knee_local
	hip.add_child(knee)
	# knee ball covers the joint; foot ball ends the tibia
	_ball(knee, Vector3.ZERO, 0.055, mat)
	_limb(knee, Vector3.ZERO, foot_local - knee_local, 0.03, 0.006)
	_ball(knee, foot_local - knee_local, 0.03, mat)

	_legs.append({"hip": hip, "knee": knee, "side": side, "phase": phase})

# ------------------------------------------------------------- soldier gun --

## Mount the generation-appropriate gun on a SOLDIER rig (caste law:
## workers/queens never carry; GEN-1 law: veterans carry the cannon).
## The gun is an import-pipeline PackedScene instance — toon-banded and ink-
## outlined with the rig's own XIII recipe so it reads as one sculpt.
## Both generations ride the SAME abdomen-deck turret mount.
func _attach_gun() -> void:
	if caste_id != AntState.Caste.SOLDIER:
		return   # caste law: only soldiers carry
	var wanted_kind := "cannon" if age_seconds > CANNON_VETERAN_AGE else "blaster"
	if wanted_kind == _gun_kind:
		return   # already carrying this generation's gun
	var packed := _gun_packed_scene(
		CANNON_PATH if wanted_kind == "cannon" else GUN_PATH)
	if packed == null:
		# Model not importable yet (the cannon .blend needs the owner's
		# Blender import): fall back to the blaster rather than going bare,
		# and remember the miss so the per-frame gate never thrashes.
		if wanted_kind == "cannon":
			_cannon_blocked = true
		wanted_kind = "blaster"
		packed = _gun_packed_scene(GUN_PATH)
		if packed == null:
			return   # failed load already warned once; no gun, no crash
	# Swap: retire the old mount before the new one goes on.
	for old in _body.get_children():
		if old.name == "Gun":
			_body.remove_child(old)
			old.free()
	var gun := packed.instantiate()
	if gun == null or not (gun is Node3D):
		return
	_gun_kind = wanted_kind
	gun.name = "Gun"
	_body.add_child(gun)   # rides the body's gait sway, like a carried arm
	gun.position = GUN_MOUNT
	gun.rotation.x = GUN_PITCH_RAD
	gun.scale = Vector3.ONE * (CANNON_SCALE if wanted_kind == "cannon" else GUN_SCALE)
	# XIII pass on the gun's meshes (same recipe as NatureLoader's
	# _xiii_pass, applied per instance — the cached scene is never mutated).
	var outline_width := CANNON_OUTLINE_WIDTH if wanted_kind == "cannon" \
		else GUN_OUTLINE_WIDTH
	for node in gun.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node
		if mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var m: Material = mi.get_active_material(s)
			if m != null:
				NatureLoader.toonify(m)
				mi.set_surface_override_material(s, m)
		NatureLoader.add_outline(mi, outline_width)

## Per-frame GEN-1 gate: re-arm when the ant's age crosses the veteran gate
## (age-only law). Cheap: no tree search unless the generation changed; a
## cannon that failed to import blocks the retry so the fallback mount is
## mounted once at the crossing and never thrashed per frame.
func _refresh_gun() -> void:
	if caste_id != AntState.Caste.SOLDIER:
		return
	var wanted_kind := "cannon" if age_seconds > CANNON_VETERAN_AGE else "blaster"
	if wanted_kind == _gun_kind:
		return
	if wanted_kind == "cannon" and _cannon_blocked:
		return
	_attach_gun()

# GEN-1 CANNON (owner canon 12-12: "1st generation ants" carried cannons):
# soldiers of an older AGE swap the blaster for the cannon. The swap is by
# age only — a deterministic presentation law (no RNG, no colony state).
const CANNON_VETERAN_AGE := 90.0   # seconds of ant.age; ABOVE this = veteran
# BLOCKER (12-12): the only cannon source is cannon_01_1k.blend, and Godot
# imports .blend ONLY when the editor's Blender path is set
# (filesystem/import/blender/blender_path is "" in editor_settings-4.7.tres),
# so headless load() returns null today. The path below is the importable
# res:// path — once the owner enables Blender import (or drops an exported
# cannon_01.glb next to the .blend and flips this const), GEN-1 veterans
# re-arm automatically with zero other edits.
const CANNON_PATH := "res://assets/blender-scenes/cannon_01/cannon_01_1k.blend"
# Mount law: the cannon rides the SAME abdomen-deck turret consts as the
# blaster (GUN_MOUNT/GUN_PITCH above). Scale estimate ~70% of the 4.9-unit
# body (the PolyHaven cannon is ~2.4 m at glb scale) — re-measure the AABB
# once the model actually imports.
const CANNON_SCALE := 1.4
const CANNON_OUTLINE_WIDTH := 0.02   # cannon's own units

static func _wanted_gun_path(age: float, caste: AntState.Caste) -> String:
	## The deterministic GEN-1 law: non-soldiers never carry; soldiers above
	## the veteran gate carry the cannon, everyone younger the blaster.
	if caste != AntState.Caste.SOLDIER:
		return ""
	if age > CANNON_VETERAN_AGE:
		return CANNON_PATH
	return GUN_PATH

static func _gun_packed_scene(path: String) -> PackedScene:
	## Import-pipeline load, cached per path (pck-safe in exports and dev).
	## Raw-path GLTF + globalize_path is the named past bug class — same law
	## as NatureLoader. A failed load is warned exactly once per path, then
	## cached as null so it never thrashes the loader.
	if _scene_cache.has(path):
		return _scene_cache[path]
	var packed := load(path) as PackedScene
	if packed == null and not _scene_warned.has(path):
		_scene_warned[path] = true
		push_warning("AntVisual: gun model failed to load/import: " + path
			+ " — that generation keeps the previous gun")
	_scene_cache[path] = packed
	return packed

func update_from_simulation(ant: Object, delta: float) -> void:
	if ant == null:
		return
	if not _rig:
		_build_rig()   # lazy build: works even before tree entry (headless tests)
	# AntContainer sits at the origin, so local position == world position.
	position = ant.position

	# GEN-1 CANNON: the age rides in every frame; the mount re-arms once the
	# ant crosses the veteran gate (deterministic: age only, no RNG).
	if "age" in ant:
		age_seconds = ant.age
		_refresh_gun()

	var speed: float = ant.velocity.length()
	if speed > 0.05:
		# the rig faces +Z (kernel layout); yaw from velocity
		_yaw = lerp_angle(_yaw, atan2(ant.velocity.x, ant.velocity.z), clampf(10.0 * delta, 0.0, 1.0))
	rotation.y = _yaw

	# Tripod gait, kernel law: hip sweeps forward/back, knee flexes as the
	# leg lifts. Rate and amplitude ride the ant's speed; idle ants settle
	# into the neutral pose. Sway rides the same clock (one sway per cycle).
	var drive := clampf(speed / 1.0, 0.0, 1.0)
	_gait_t += delta * 9.0 * clampf(speed / 2.0, 0.0, 2.0)
	var swing_amount := 0.22 * drive
	var sway := sin(_gait_t * 4.5)
	for L in _legs:
		var wave := sin(_gait_t * 9.0 + L["phase"])
		L["hip"].rotation.y = L["side"] * -0.15 + wave * swing_amount * L["side"]
		L["knee"].rotation.x = -0.25 - 0.18 * maxf(wave, 0.0) * drive
	_body.position.y = 0.02 * absf(sin(_gait_t * 4.5)) * drive
	_body.position.x = sway * SWAY_SIDE * drive
	_body.rotation.z = sway * SWAY_ROLL * drive

	# RECOIL SHOCK: a fresh shot jolts the body backward (-Z), pitches the
	# nose up, and shivers it laterally — hard quadratic decay, then the
	# gait sway reclaims the pose. phase from the ant id keeps squads from
	# shivering in lockstep (determinism law: no RNG).
	if "last_shot_tick" in ant and ant.last_shot_tick >= 0 \
			and ant.last_shot_tick != _seen_shot_tick:
		_seen_shot_tick = ant.last_shot_tick
		_recoil_t = RECOIL_TIME
	if _recoil_t > 0.0:
		_recoil_t = maxf(_recoil_t - delta, 0.0)
		var k := _recoil_t / RECOIL_TIME
		var shiver := sin(float(ant.id) * 1.7 + _recoil_t * 90.0)
		_body.position.z = -RECOIL_KICK * k * k
		_body.rotation.x = -RECOIL_PITCH * k
		_body.position.x += RECOIL_SHIVER * k * shiver

static func _sphere_mesh(radius: float) -> SphereMesh:
	var key := snappedf(radius, 0.0001)
	if not _mesh_cache.has(key):
		var sm := SphereMesh.new()
		sm.radius = radius
		sm.height = radius * 2.0
		sm.radial_segments = 12
		sm.rings = 6
		_mesh_cache[key] = sm
	return _mesh_cache[key]

static func _material(albedo: Color, roughness: float = 0.35) -> StandardMaterial3D:
	var key := "%s|%.2f" % [albedo.to_html(), roughness]
	if not _mat_cache.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = albedo
		m.roughness = roughness
		m.metallic = 0.0
		NatureLoader.toonify(m)   # XIII: banded toon + rim on everything
		_mat_cache[key] = m
	return _mat_cache[key]

func _shell_material() -> StandardMaterial3D:
	return _material(SPECIES_SHELL.get(species_id, Color(0.12, 0.05, 0.02)))

func _ellipsoid(parent: Node3D, node_name: String, pos: Vector3, s: Vector3,
		mat: Material) -> void:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = _sphere_mesh(1.0)   # unit sphere; scale makes the ellipsoid
	mi.material_override = mat
	mi.position = pos
	mi.scale = s   # Godot-frame scales, per the kernel
	parent.add_child(mi)
	NatureLoader.add_outline(mi, 0.012)

## Solid tapered limb segment: unit cylinder aimed from→to in the pivot's
## local space (set once at build; pivot animation carries it).
func _limb(parent: Node3D, from_pos: Vector3, to_pos: Vector3, r0: float,
		r1: float) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r0
	cm.bottom_radius = r1
	cm.height = 1.0
	cm.radial_segments = 10
	mi.mesh = cm
	mi.material_override = _shell_material()
	parent.add_child(mi)
	var dir := to_pos - from_pos
	var length := maxf(dir.length(), 0.001)
	dir /= length
	var ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var xa := ref.cross(dir).normalized()
	var za := dir.cross(xa).normalized()
	mi.transform = Transform3D(Basis(xa, dir, za), (from_pos + to_pos) * 0.5)
	mi.scale = Vector3(1, length, 1)
	NatureLoader.add_outline(mi, 0.006)

func _ball(parent: Node3D, at: Vector3, radius: float,
		mat: Material = null) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _sphere_mesh(radius)
	mi.material_override = mat if mat else _shell_material()
	mi.position = at
	parent.add_child(mi)
	NatureLoader.add_outline(mi, 0.008)

func _chain(parent: Node3D, from_pos: Vector3, to_pos: Vector3, radius: float,
		count: int, mat: Material, taper_factor: float) -> void:
	# dense sphere chain along from_pos -> to_pos: a smooth limb
	var mesh := _sphere_mesh(radius)
	for k in range(count):
		var t := float(k) / float(count - 1)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.scale = Vector3.ONE * lerpf(1.0, taper_factor, t)
		parent.add_child(mi)
		mi.position = from_pos.lerp(to_pos, t)
