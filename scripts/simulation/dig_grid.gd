class_name DigGrid
extends RefCounted

## DIG GRID — the 2D soil cross-section behind the 2.5D underground.
## OWNER DIRECTIVE (docs/GAME_DESIGN.md 3.1, LOCKED): the underground is a
## side-view cutaway (SimAnt-style), NOT full 3D caves. This is the sim-side
## truth of that cutaway: pure data, no Node3D, no rendering. Presentation
## lives in scripts/presentation/underground_view.gd.
##
## Coordinates are grid cells —
##   x: 0..WIDTH-1, left to right
##   y: 0..DEPTH-1, TOP to BOTTOM (row 0 is the surface grass line; y grows
##      downward toward bedrock).
## One cell = CELL metres. The view maps cell (x, y) to world
## ((x + 0.5) * CELL, -(y + 0.5) * CELL, 0).
##
## Layers: rows 0..GRASS_ROWS-1 are turf/topsoil (diggable), rows
## DEPTH-BEDROCK_ROWS..DEPTH-1 are bedrock (UNDIGGABLE), the rest is soil.
##
## SOIL ACCOUNTING (M2-style gate law): soil is never destroyed. Every cell
## carved produces exactly SPOIL_PER_CELL spoil; deposit_spoil() lands spoil
## in per-column surface mounds. audit_dig() returns [] only when
## deposited == carved and every deposited unit sits in a mound — nothing
## vanishes, nothing is invented.

const WIDTH := 64
const DEPTH := 32
const CELL := 1.0
const GRASS_ROWS := 3        # rows 0..2: turf / topsoil
const BEDROCK_ROWS := 2      # bottom rows: undiggable
const SPOIL_PER_CELL := 1.0
const LEDGER_EPS := 1e-4
const MOUND_SPREAD := 3      # deposit spreads across center +/- this many columns

# Ledger (public on purpose: the audit must be able to catch a cheated
# ledger, and tests do exactly that).
var spoil_total: float = 0.0        # spoil produced by carving
var spoil_deposited: float = 0.0    # spoil dumped on the surface so far
var carved_count: int = 0           # cells opened since birth
var mound_heights := PackedFloat32Array()  # surface mound height per column

var _open := PackedByteArray()      # 1 = open (dug out), 0 = solid
var _dirty: Array[Vector2i] = []    # cells carved since last take_dirty()


func _init() -> void:
	_open.resize(WIDTH * DEPTH)   # zero-filled: everything starts solid
	mound_heights.resize(WIDTH)


func _idx(x: int, y: int) -> int:
	return y * WIDTH + x


func in_bounds(x: int, y: int) -> bool:
	return x >= 0 and x < WIDTH and y >= 0 and y < DEPTH


func is_bedrock(y: int) -> bool:
	return y >= DEPTH - BEDROCK_ROWS


## Sky (y < 0) counts as open so the surface line and the tunnel mouth read
## the same to walkers and to the edge-inker. Beyond the side/bottom walls
## is solid earth forever.
func is_open(x: int, y: int) -> bool:
	if y < 0:
		return true
	if not in_bounds(x, y):
		return false
	return _open[_idx(x, y)] == 1


## Carve one cell open. Returns false if it was already open, is bedrock,
## or is out of bounds. Every success adds 1 spoil to the ledger.
func carve(x: int, y: int) -> bool:
	if not in_bounds(x, y) or is_bedrock(y):
		return false
	var i := _idx(x, y)
	if _open[i] == 1:
		return false
	_open[i] = 1
	carved_count += 1
	spoil_total += SPOIL_PER_CELL
	_dirty.append(Vector2i(x, y))
	return true


## Carve a Bresenham line cell by cell (tunnels and shafts). Returns the
## number of cells newly opened (re-carving an open cell is free).
func dig_line(from_x: int, from_y: int, to_x: int, to_y: int) -> int:
	var dug := 0
	var x := from_x
	var y := from_y
	var dx: int = absi(to_x - from_x)
	var dy: int = -absi(to_y - from_y)
	var sx: int = 1 if from_x < to_x else -1
	var sy: int = 1 if from_y < to_y else -1
	var err := dx + dy
	while true:
		if carve(x, y):
			dug += 1
		if x == to_x and y == to_y:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy
			x += sx
		if e2 <= dx:
			err += dx
			y += sy
	return dug


## Carve a rectangular chamber (w x h cells, from the top-left corner).
## Returns the number of cells newly opened.
func chamber(x: int, y: int, w: int, h: int) -> int:
	var dug := 0
	for cy in range(y, y + h):
		for cx in range(x, x + w):
			if carve(cx, cy):
				dug += 1
	return dug


## Dump `amount` of spoil onto the surface, building a mound anchored at
## column x (spread +/- MOUND_SPREAD columns with linear falloff, so dumps
## make ridges rather than 1-cell needles). `y` is accepted for call-site
## symmetry with the dig API — spoil is always carried up and dumped on the
## surface row. Returns the amount recorded (<= 0 is refused).
func deposit_spoil(x: int, y: int, amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	var cx: int = clampi(x, 0, WIDTH - 1)
	var weights := {}
	var wsum := 0.0
	for k in range(-MOUND_SPREAD, MOUND_SPREAD + 1):
		var col: int = clampi(cx + k, 0, WIDTH - 1)
		var w: float = 1.0 / (1.0 + float(absi(k)))
		if weights.has(col):
			var prev: float = weights[col]
			weights[col] = prev + w
		else:
			weights[col] = w
		wsum += w
	for col in weights.keys():
		var share: float = weights[col]
		mound_heights[col] += amount * share / wsum
	spoil_deposited += amount
	return amount


func mound_height(x: int) -> float:
	if x < 0 or x >= WIDTH:
		return 0.0
	return mound_heights[x]


func open_count() -> int:
	var n := 0
	for y in range(DEPTH):
		for x in range(WIDTH):
			if _open[_idx(x, y)] == 1:
				n += 1
	return n


## THE GATE. Returns [] only when the dig ledger reconciles:
##   1. open cells == carved_count (the grid's own state is consistent)
##   2. spoil_deposited == spoil_total (everything carved was brought up)
##   3. sum(mound_heights) == spoil_deposited (deposits landed in mounds)
## The colony never destroys soil — anything else is a violation string.
func audit_dig() -> PackedStringArray:
	var problems := PackedStringArray()
	var open_now := open_count()
	if open_now != carved_count:
		problems.append("grid ledger: carved_count %d but %d cells open"
			% [carved_count, open_now])
	if absf(spoil_deposited - spoil_total) > LEDGER_EPS:
		if spoil_deposited < spoil_total:
			problems.append("vanished soil: carved %.3f spoil, only %.3f deposited"
				% [spoil_total, spoil_deposited])
		else:
			problems.append("invented soil: deposited %.3f but only %.3f carved"
				% [spoil_deposited, spoil_total])
	var mound_sum := 0.0
	for i in range(mound_heights.size()):
		mound_sum += mound_heights[i]
	if absf(mound_sum - spoil_deposited) > LEDGER_EPS:
		problems.append("mound ledger: %.3f deposited but mounds hold %.3f"
			% [spoil_deposited, mound_sum])
	return problems


## Maximal horizontal runs of open cells (for placing walkers in tunnels).
## Returns Array of Dictionary {y, x0, x1, len}, x1 inclusive, len >= min_len.
func horizontal_runs(min_len: int) -> Array:
	var runs := []
	for y in range(DEPTH):
		var start := -1
		for x in range(WIDTH + 1):
			var solid: bool = x == WIDTH or not is_open(x, y)
			if not solid and start < 0:
				start = x
			elif solid and start >= 0:
				var length := x - start
				if length >= min_len:
					runs.append({"y": y, "x0": start, "x1": x - 1, "len": length})
				start = -1
	return runs


## Cells carved since the last call (presentation uses this for cheap
## incremental refresh). Consumes the list.
func take_dirty() -> Array[Vector2i]:
	var out := _dirty
	_dirty = []
	return out
