extends RefCounted
class_name Chemotaxis

## Chemotaxis — THE NAVIGATION LAW (spec sec 10) + the address decode (sec 11
## preview). Pure static math over PheromoneField: no RNG, no clock, no node.
## Headless-pure — the same law in the sim and in the tests.
##
## THE LAW (spec sec 10): the field is a PROTOCOL, not decoration. An ant
## steers by the RISE of the field at two offsets — "sample the field at two
## offsets, walk toward the rise". FOOD/SCOUT ascent = "go to the communicated
## food"; ENEMY ascent = "converge on the fight"; HOME = the way back. With no
## gradient (fresh map) the caller keeps stock behavior — the radar AUGMENTS
## orders, never replaces the order grammar (senses_signal()).
##
## PER SPECIES: chemotaxis is not one hardcoded law — every species reads the
## dirt in its own dialect (WEIGHTS scales each channel's pull on the climb):
##   FIRE        — balances, leans FOOD/SCOUT (the swarm follows the trail)
##   CARPENTER   — HOME-dominant (the dig site is home)
##   LEAF_CUTTER — FOOD-dominant (the harvest is the point)
##   ARMY        — ENEMY-dominant (converge on the fight)
##   SCOUT caste — species-agnostic: SCOUT 1.0, rest 0.3 (follow clean lines)
## These are the wild-type stock laws; agents own the learned versions.
##
## ADDRESS DECODE (spec sec 11 preview): the 4-channel vector is an ADDRESS —
## FOOD % = longitude (map x), SCOUT % = latitude (map z on the surface),
## ENEMY % = friend-or-foe flag, HOME % = the description bucket (food / dig /
## rally / danger). Reads on the wire are FRACTIONS of PHER_MAX in [0, 1] —
## build them with read_fractions(). Quantization to the percent alphabet
## (ADDRESS_QUANT_STEP) is the ENCODER's job (P3 lane); the decode is linear.

enum AddressKind {
	FOOD_STORE = 0,  # HOME bucket 0 — what lives here: food
	DIG_SITE = 1,    # HOME bucket 1 — dig
	RALLY_POINT = 2, # HOME bucket 2 — rally
	DANGER = 3,      # HOME bucket 3 — danger
}

## Antenna reach in metres (spec sec 10: "sample the field at two offsets").
const AHEAD_M := 1.5
const SIDE_M := 1.0
## Fallback-law floor: a read where every channel sits under this is silence.
const SIGNAL_FLOOR := 0.1
## Address protocol (sec 11): an ENEMY fraction strictly above this = foe.
const FOE_THRESHOLD := 0.5
## Address protocol: the HOME fraction quantizes into this many buckets.
const HOME_BUCKETS := 4
## The field's alphabet: quantized percent steps (~2-5%, sec 11). The decoder
## is linear; the ENCODER snaps its writes to this grid (P3).
const ADDRESS_QUANT_STEP := 0.05
## The scout caste reads species-agnostic — keyed by AntState.Caste.SCOUT
## (a caste, not a species: the scout eye is the same whatever it serves).
const SCOUT_READER := AntState.Caste.SCOUT  # = 4

## Per-species field-reading dialects (spec sec 10, owner: "all species of
## ants make this up for themselves"). Outer keys: AntState.Species plus
## SCOUT_READER. Inner keys: PheromoneField.Channel. A species missing from
## the table falls back to the species-agnostic scout row (weights_for).
const WEIGHTS := {
	AntState.Species.FIRE: {
		PheromoneField.Channel.FOOD: 1.0,
		PheromoneField.Channel.ENEMY: 0.6,
		PheromoneField.Channel.HOME: 0.4,
		PheromoneField.Channel.SCOUT: 0.8,
	},
	AntState.Species.CARPENTER: {
		PheromoneField.Channel.FOOD: 0.7,
		PheromoneField.Channel.ENEMY: 0.3,
		PheromoneField.Channel.HOME: 1.0,
		PheromoneField.Channel.SCOUT: 0.5,
	},
	AntState.Species.LEAF_CUTTER: {
		PheromoneField.Channel.FOOD: 1.0,
		PheromoneField.Channel.ENEMY: 0.2,
		PheromoneField.Channel.HOME: 0.6,
		PheromoneField.Channel.SCOUT: 0.9,
	},
	AntState.Species.ARMY: {
		PheromoneField.Channel.FOOD: 0.3,
		PheromoneField.Channel.ENEMY: 1.0,
		PheromoneField.Channel.HOME: 0.3,
		PheromoneField.Channel.SCOUT: 0.7,
	},
	SCOUT_READER: {
		PheromoneField.Channel.FOOD: 0.3,
		PheromoneField.Channel.ENEMY: 0.3,
		PheromoneField.Channel.HOME: 0.3,
		PheromoneField.Channel.SCOUT: 1.0,
	},
}


## A reader's dialect: its WEIGHTS row, or the species-agnostic scout row when
## the key is unknown (an int that is neither a Species nor the scout caste).
static func weights_for(reader: int) -> Dictionary:
	return WEIGHTS.get(reader, WEIGHTS[SCOUT_READER])


## The four channels under a point as FRACTIONS of PHER_MAX in [0, 1] — the
## address wire format (sec 11). decode_address/decode_label eat this shape.
static func read_fractions(field: PheromoneField, pos: Vector3) -> Dictionary:
	var raw: Dictionary = field.read(pos)
	var out: Dictionary = {}
	for c in range(PheromoneField.CHANNEL_COUNT):
		out[c] = clampf(float(raw.get(c, 0.0)) / PheromoneField.PHER_MAX, 0.0, 1.0)
	return out


## THE READ (the two-offset bearing, spec sec 10). Samples the field at the
## front antenna (pos + forward * ahead) and the side antenna (pos + side *
## side), both offsets laid along the ant's current facing yaw, and returns
## their delta normalized to [-1, 1]:
##   > 0 — the FRONT antenna reads stronger: the rise is ahead of the nose
##   < 0 — the SIDE antenna reads stronger: the rise is off to its side
## Steering law the ant integrates (the climb; documented so the coordinator's
## merge and the tests agree):
##   yaw += -yaw_turn_rate * bearing * dt
## i.e. a negative bearing turns the nose TOWARD the side antenna (toward the
## rise); a positive bearing straightens onto it. One side antenna cannot null
## the gradient, so the steady climb is a 45-degree diagonal — the real ant's
## trail zig-zag. Geometry: forward = (cos yaw, 0, sin yaw),
## side = (-sin yaw, 0, cos yaw). Normalized against PHER_MAX, clamped.
static func bearing(field: PheromoneField, pos: Vector3, channel: int, ahead: float, side: float, yaw: float) -> float:
	var fwd := Vector3(cos(yaw), 0.0, sin(yaw))
	var side_dir := Vector3(-sin(yaw), 0.0, cos(yaw))
	var ahead_v: float = float(field.read(pos + fwd * ahead).get(channel, 0.0))
	var side_v: float = float(field.read(pos + side_dir * side).get(channel, 0.0))
	return clampf((ahead_v - side_v) / PheromoneField.PHER_MAX, -1.0, 1.0)


## THE STEP — the complete climb for one tick (spec sec 10). Reads ALL four
## channels at the two-offset stencil (+AHEAD_M / -AHEAD_M on both map axes —
## the axis-aligned antenna pair), weights each channel's delta by the
## species dialect, and returns the climb vector:
##   direction = the weighted ascent (y always 0 — the sim is flat-plane)
##   magnitude = weighted signal strength in [0, 1]
##   Vector3.ZERO = nothing to climb -> the caller keeps stock behavior
## `channel` is the ant's nav ORDER: the climb only arms when that channel
## carries live scent in the stencil (channel_live). Live channels OTHER than
## the order still bend the path through the dialect weights — cross-talk is
## real ant behavior: an ARMY ant on FOOD orders still leans toward ENEMY.
static func navigate(field: PheromoneField, pos: Vector3, channel: int, species: int) -> Vector3:
	if not channel_live(field, pos, channel):
		return Vector3.ZERO
	var w: Dictionary = weights_for(species)
	var g := Vector2.ZERO
	for c in range(PheromoneField.CHANNEL_COUNT):
		var wc: float = float(w.get(c, 0.0))
		if wc <= 0.0:
			continue
		g += Vector2(_axis_delta(field, pos, c, true), _axis_delta(field, pos, c, false)) * wc
	if g.length() <= 0.0:
		return Vector3.ZERO
	var strength: float = minf(g.length() / PheromoneField.PHER_MAX, 1.0)
	var dir := g / g.length()
	return Vector3(dir.x * strength, 0.0, dir.y * strength)


## FALLBACK LAW: false when all four channels sit under min_strength at pos —
## a fresh map. The caller keeps stock behavior; the radar augments, never
## replaces orders (spec sec 10). NOTE: named senses_signal (not has_signal)
## because Object already carries a native has_signal(StringName) — a static
## of that name here is a hard parse error in Godot 4.
static func senses_signal(field: PheromoneField, pos: Vector3, min_strength := SIGNAL_FLOOR) -> bool:
	var raw: Dictionary = field.read(pos)
	for c in range(PheromoneField.CHANNEL_COUNT):
		if float(raw.get(c, 0.0)) >= min_strength:
			return true
	return false


## The tasked channel carries live scent at pos or anywhere in the antenna
## stencil (the +/-AHEAD_M climb reads). Arms navigate(); keeps the climb
## honest at trail edges, where the ant's own cell can be empty but the
## neighbor cell holds the line.
static func channel_live(field: PheromoneField, pos: Vector3, channel: int) -> bool:
	var probes: Array[Vector3] = [
		pos,
		pos + Vector3(AHEAD_M, 0.0, 0.0),
		pos - Vector3(AHEAD_M, 0.0, 0.0),
		pos + Vector3(0.0, 0.0, AHEAD_M),
		pos - Vector3(0.0, 0.0, AHEAD_M),
	]
	for p in probes:
		if float(field.read(p).get(channel, 0.0)) > 0.0:
			return true
	return false


## ADDRESS DECODE (spec sec 11 preview) — the 4-vector is an address. FOOD
## fraction x world width = map x (longitude); SCOUT fraction x world height
## = map y (latitude, the sim's z axis). ENEMY and HOME decode as the label —
## see decode_label(). `read_vec` holds FRACTIONS of PHER_MAX in [0, 1]
## (read_fractions builds it); out-of-range values clamp. The point is the
## rect-relative world point (the world's own origin offsets it).
static func decode_address(read_vec: Dictionary, world: Rect2) -> Vector2:
	var fx: float = clampf(float(read_vec.get(PheromoneField.Channel.FOOD, 0.0)), 0.0, 1.0)
	var fy: float = clampf(float(read_vec.get(PheromoneField.Channel.SCOUT, 0.0)), 0.0, 1.0)
	return Vector2(world.position.x + fx * world.size.x, world.position.y + fy * world.size.y)


## The label half of the address (spec sec 11): ENEMY fraction > FOE_THRESHOLD
## = foe flag; HOME fraction quantizes into HOME_BUCKETS description buckets
## (AddressKind: 0 food / 1 dig / 2 rally / 3 danger). Same fraction wire
## format as decode_address.
static func decode_label(read_vec: Dictionary) -> Dictionary:
	var foe_frac: float = clampf(float(read_vec.get(PheromoneField.Channel.ENEMY, 0.0)), 0.0, 1.0)
	var home_frac: float = clampf(float(read_vec.get(PheromoneField.Channel.HOME, 0.0)), 0.0, 1.0)
	var kind: int = clampi(int(home_frac * float(HOME_BUCKETS)), 0, HOME_BUCKETS - 1)
	return {"foe": foe_frac > FOE_THRESHOLD, "kind": kind}


## Two-offset read on one map axis: value ahead minus value behind, +/- the
## antenna reach. x_axis=true walks the x axis, false the z axis (the field's
## rect y). Reads go through field.read() so out-of-world probes clamp to the
## edge cell like every other ant sense.
static func _axis_delta(field: PheromoneField, pos: Vector3, channel: int, x_axis: bool) -> float:
	var step := Vector3(AHEAD_M, 0.0, 0.0) if x_axis else Vector3(0.0, 0.0, AHEAD_M)
	var ahead_v: float = float(field.read(pos + step).get(channel, 0.0))
	var behind_v: float = float(field.read(pos - step).get(channel, 0.0))
	return ahead_v - behind_v
