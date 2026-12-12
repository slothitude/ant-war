extends RefCounted
class_name PheromoneField

## PheromoneField — THE CHEM RADAR (spec sec 9, milestone P1)
## Four chemical channels over a uniform grid; their strengths ARE the data:
##   FOOD  — foragers walking home lay the trail (the way back to the find)
##   ENEMY — any ant at a threat lays it at the threat-gate run
##   HOME  — everyone near the nest lays it lightly
##   SCOUT — the scout caste paints long clean lines while it moves
## An ant reads the four values under itself as VISION (the radar), and the
## RELAY LAW re-emits a fraction of what it senses — scent-as-radio, signals
## hop ant-to-ant as the carrier moves, not just diffusion.
##
## DETERMINISM: pure math — no RNG, no clock. tick() is double-buffered
## (decay first, then diffusion computed from the post-decay values), so the
## result never depends on cell iteration order: same deposits -> a
## bit-identical field. The headless law holds: no node, no scene, no time.

enum Channel { FOOD, ENEMY, HOME, SCOUT }

const CHANNEL_COUNT := 4

const PHER_CELL := 2.0            # metres per cell (50 m half-world -> 50x50 cells)
const PHER_MAX := 10.0            # a cell saturates here (also the relay's limiter)
const PHER_DECAY_PER_SEC := 0.08  # exponential fade — scent thins out in ~12 s
const PHER_DIFFUSE := 0.02        # per tick, this fraction of a cell leaves to the 4 neighbours
const PHER_DIFFUSE_MIN := 0.01    # a cell must hold this much to radiate (perf floor)
const PHER_EPSILON := 0.0005      # numerically zero — multiplicative decay never reaches 0 alone
const PHER_RELAY_FACTOR := 0.15   # the radio rebroadcast: sensed * this
const PHER_SENSE_MIN := 0.2       # below this an ant hears nothing to relay

var cell_size: float = PHER_CELL
var world_rect: Rect2 = Rect2(-50, -50, 100, 100)
var width: int = 50   # cells along x
var height: int = 50  # cells along z (sim z maps to the rect's y axis)

# Channel -> PackedFloat32Array (width*height). The active-cell books keep
# tick() sparse: a cell that never held scent never costs a tick.
var values: Array = []
var _active: Array = []  # Channel -> Dictionary (flat cell index -> true)

func _init(p_world: Rect2 = Rect2(-50, -50, 100, 100), p_cell: float = PHER_CELL) -> void:
	world_rect = p_world
	cell_size = maxf(p_cell, 0.001)
	width = maxi(1, ceili(p_world.size.x / cell_size))
	height = maxi(1, ceili(p_world.size.y / cell_size))
	for _c in range(CHANNEL_COUNT):
		var arr := PackedFloat32Array()
		arr.resize(width * height)
		values.append(arr)
		_active.append({})

## World point -> flat cell index. Positions outside the rect clamp to the
## edge cell (ants are world-clamped anyway; no write is silently dropped).
func _cell_index(pos: Vector3) -> int:
	var cx: int = clampi(floori((pos.x - world_rect.position.x) / cell_size), 0, width - 1)
	var cy: int = clampi(floori((pos.z - world_rect.position.y) / cell_size), 0, height - 1)
	return cy * width + cx

## Lay one channel's scent at a world point (additive, clamped at PHER_MAX).
func deposit(pos: Vector3, channel: int, strength: float) -> void:
	if channel < 0 or channel >= CHANNEL_COUNT or strength <= 0.0:
		return
	var idx := _cell_index(pos)
	var arr: PackedFloat32Array = values[channel]
	arr[idx] = minf(arr[idx] + strength, PHER_MAX)
	values[channel] = arr
	_active[channel][idx] = true

## The four chem strengths under a world point — the ant's vision.
## {Channel.FOOD: v, Channel.ENEMY: v, Channel.HOME: v, Channel.SCOUT: v}
func read(pos: Vector3) -> Dictionary:
	var idx := _cell_index(pos)
	var out: Dictionary = {}
	for c in range(CHANNEL_COUNT):
		out[c] = float(values[c][idx])
	return out

## The 2-sample axis gradient: value ahead minus value behind, one cell each
## way on both axes. Vector2.x is the x-axis delta, Vector2.y the z-axis
## delta — an ant points itself the way the scent grows.
func read_gradient(pos: Vector3, channel: int) -> Vector2:
	var arr: PackedFloat32Array = values[channel]
	var ahead_x: float = arr[_cell_index(pos + Vector3(cell_size, 0.0, 0.0))]
	var behind_x: float = arr[_cell_index(pos - Vector3(cell_size, 0.0, 0.0))]
	var ahead_z: float = arr[_cell_index(pos + Vector3(0.0, 0.0, cell_size))]
	var behind_z: float = arr[_cell_index(pos - Vector3(0.0, 0.0, cell_size))]
	return Vector2(ahead_x - behind_x, ahead_z - behind_z)

## RELAY LAW: an ant that senses a chem re-emits a fraction of it where it
## stands — scent hops ant-to-ant as the carrier moves. PHER_MAX clamps the
## feedback loop (a radio's limiter); decay and PHER_SENSE_MIN keep it honest.
func relay(pos: Vector3, channel: int, sensed_strength: float, factor: float = PHER_RELAY_FACTOR) -> void:
	deposit(pos, channel, sensed_strength * factor)

## One field tick: decay, then diffusion. Diffusion is double-buffered —
## every outflow is computed from the post-decay values, so cell order never
## changes the result (determinism law; no RNG anywhere).
func tick(delta: float) -> void:
	var decay_factor: float = maxf(0.0, 1.0 - PHER_DECAY_PER_SEC * delta)
	for c in range(CHANNEL_COUNT):
		var active: Dictionary = _active[c]
		if active.is_empty():
			continue
		var arr: PackedFloat32Array = values[c]
		# 1) DECAY — multiplicative fade; sub-epsilon scent is numerically zero.
		var still_active: Dictionary = {}
		for idx in active:
			var v: float = float(arr[idx]) * decay_factor
			if v < PHER_EPSILON:
				v = 0.0
			arr[idx] = v
			if v > 0.0:
				still_active[idx] = true
		# 2) DIFFUSION — PHER_DIFFUSE of a radiating cell splits evenly over
		#    the 4 neighbours (mass-conserving; edge cells radiate off-map).
		var inflow: Dictionary = {}
		for idx in still_active:
			var v2: float = float(arr[idx])
			if v2 < PHER_DIFFUSE_MIN:
				continue  # too faint to radiate — it still decays until epsilon
			var out_total: float = v2 * PHER_DIFFUSE
			arr[idx] = v2 - out_total
			var share: float = out_total * 0.25
			var cx: int = int(idx) % width
			var cy: int = floori(float(idx) / float(width))
			if cx > 0:
				inflow[idx - 1] = float(inflow.get(idx - 1, 0.0)) + share
			if cx < width - 1:
				inflow[idx + 1] = float(inflow.get(idx + 1, 0.0)) + share
			if cy > 0:
				inflow[idx - width] = float(inflow.get(idx - width, 0.0)) + share
			if cy < height - 1:
				inflow[idx + width] = float(inflow.get(idx + width, 0.0)) + share
		for nidx in inflow:
			var nv: float = float(arr[nidx]) + float(inflow[nidx])
			arr[nidx] = nv
			if nv > 0.0:
				still_active[nidx] = true
		values[c] = arr
		_active[c] = still_active

## Sum of one channel's live scent (tests + the determinism gate).
func channel_total(channel: int) -> float:
	var arr: PackedFloat32Array = values[channel]
	var total := 0.0
	for idx in _active[channel]:
		total += float(arr[idx])
	return total

## How many cells hold live scent on a channel (bookkeeping + tests).
func active_cell_count(channel: int) -> int:
	return _active[channel].size()
