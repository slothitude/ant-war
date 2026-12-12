class_name VaultDressing
extends RefCounted

## CAVE-KIT VAULT DRESSING — Kenney Modular Cave Kit furniture for the
## carved regions of the soil diorama (spec:
## docs/superpowers/specs/2026-12-12-soil-diorama-design.md §2, "Fallout
## Shelter base-builder read").
##
## Presentation-side only, ZERO sim changes: everything derives from the
## DigGrid carve geometry (SoilVolumeBuilder.is_chamber is the single
## chamber authority), via plan() -> a deterministic placement list, then
## dress() instantiates the kit GLBs under the cutaway node.
##
##   floors  — template-floor pieces on CHAMBER cells (scaled to the cell)
##   gates   — gate-metal-bars at single-cell tunnel mouths (a doorway is an
##             open cell with exactly ONE open 4-neighbour, and that
##             neighbour horizontal; vertical tips belong to shafts)
##   (ladders RETIRED — owner directive 12-12: shafts stay bare)
##             down the run) vertical open run of >= SHAFT_MIN_RUN cells
##   trims   — room-corner pieces at convex chamber corners (exactly two
##             perpendicular open neighbours, the other two solid)
##
## Kit art is stone/grey — every piece is tinted WARM_TINT so the vault
## stays brown/amber inside the earth. GLBs load through the import
## pipeline via NatureLoader.template (load() — pck-safe law) and come
## toon-banded + ink-outlined for free; the AABB is measured and the piece
## normalized to the cell (CELL = 1 m).
##
## Headless-testable: plan() touches no Node and no asset; dress() needs
## only the imported GLB scenes (no viewport).

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")
const SoilBuilderScript := preload(
	"res://scripts/presentation/soil_volume_builder.gd")
const NatureLoaderScript := preload("res://scripts/presentation/nature_loader.gd")

# ---- the kit (import-pipeline paths; the GLB format dir is the imported set)
const KIT_DIR := "res://assets/kenney/modular-cave-kit/Models/GLB format/"
const PIECE_FLOOR := KIT_DIR + "template-floor.glb"
const PIECE_GATE := KIT_DIR + "gate-metal-bars.glb"
const PIECE_TRIM := KIT_DIR + "room-corner.glb"

# ---- perf budget (pieces are real meshes with ink twins) --------------------
const DRESS_MAX_PIECES := 48
const MAX_FLOORS := 24
const MAX_GATES := 8
const MAX_TRIMS := 10   # 24 + 8 + 6 + 10 == DRESS_MAX_PIECES

# ---- the look ---------------------------------------------------------------
const WARM_TINT := Color(0.75, 0.62, 0.48)  # stone/grey kit -> brown/amber
const RECESS_CELLS := 0.6            # piece centre sits this far behind the cut
const FLOOR_FIT := 0.96              # floor span as a fraction of the cell
const GATE_FIT := 0.9                # gate height as a fraction of the cell
const TRIM_FIT := 0.85               # trim span as a fraction of the cell
const SHAFT_MIN_RUN := 3             # vertical run length that makes a shaft
const GATE_YAW_AXIS_X := 90.0        # kit gate spans local Z; turn across x runs

static var _warm_done := {}


# ------------------------------------------------------------- the plan ----

## Deterministic placement plan for `grid`: scan row-major (y outer, x
## inner), classify each open cell from carve geometry only, and cap every
## family by its named budget. Pure data — no Nodes, no assets:
##
##   { "floors":  [{cell: Vector2i, yaw: float}, ...],
##     "trims":   [...], "count": int }
static func plan(grid) -> Dictionary:
	var out := {"floors": [], "gates": [], "ladders": [], "trims": []}
	var shaft_cells := {}
	for shaft in shafts(grid):
		for y in range(shaft["y0"], shaft["y1"] + 1):
			shaft_cells[Vector2i(shaft["x"], y)] = true
	for y in range(DigGridScript.DEPTH):
		for x in range(DigGridScript.WIDTH):
			if not grid.is_open(x, y):
				continue
			var cell := Vector2i(x, y)
			# floors: every chamber cell (the classification law is the
			# builder's — single source), capped.
			if SoilBuilderScript.is_chamber(grid, x, y) \
					and out["floors"].size() < MAX_FLOORS:
				out["floors"].append({"cell": cell, "yaw": 0.0})
			# gates: single-cell tunnel mouths, capped. Shafts are excluded
			# (their mouths dress as ladders, not doors).
			if is_doorway(grid, x, y) and not shaft_cells.has(cell) \
					and out["gates"].size() < MAX_GATES:
				out["gates"].append({"cell": cell, "yaw": _gate_yaw(grid, x, y)})
			# trims: convex chamber corners, capped.
			var trim_yaw := _corner_trim_yaw(grid, x, y)
			if trim_yaw >= 0.0 and out["trims"].size() < MAX_TRIMS:
				out["trims"].append({"cell": cell, "yaw": trim_yaw})
	# NO LADDERS (owner directive 12-12): shafts stay bare — the
	# ant itself is the ladder.
	# family budget and the whole-plan budget.
	var total: int = out["floors"].size() + out["gates"].size()  \
		+ out["trims"].size()
	out["count"] = mini(total, DRESS_MAX_PIECES)
	return out


## DOORWAY: an open cell with exactly one open in-grid 4-neighbour, and that
## neighbour HORIZONTAL — the mouth of a single-cell-wide tunnel. Sky (row
## -1) never counts (the is_chamber law), so row-0 mouths stay open, and
## vertical-only tips are shaft/step geometry, not doors.
static func is_doorway(grid, x: int, y: int) -> bool:
	if not grid.is_open(x, y):
		return false
	var h_open := 0
	var v_open := 0
	if _open_in(grid, x + 1, y):
		h_open += 1
	if _open_in(grid, x - 1, y):
		h_open += 1
	if _open_in(grid, x, y + 1):
		v_open += 1
	if _open_in(grid, x, y - 1):
		v_open += 1
	return h_open == 1 and v_open == 0


## VERTICAL SHAFTS: maximal vertical open runs of >= SHAFT_MIN_RUN cells that
## are 1-wide (both side neighbours solid for every run cell) — the columns
## of a 3-row chamber hall are wide, not a shaft.
static func shafts(grid) -> Array:
	var out := []
	for x in range(DigGridScript.WIDTH):
		var run_start := -1
		for yy in range(DigGridScript.DEPTH + 1):
			var one_wide: bool = yy < DigGridScript.DEPTH \
				and grid.is_open(x, yy) \
				and not _open_in(grid, x - 1, yy) \
				and not _open_in(grid, x + 1, yy)
			if one_wide:
				if run_start < 0:
					run_start = yy
			elif run_start >= 0:
				var len := yy - run_start
				if len >= SHAFT_MIN_RUN:
					out.append({
						"x": x, "y0": run_start, "y1": yy - 1, "len": len})
				run_start = -1
	return out


static func _open_in(grid, x: int, y: int) -> bool:
	if x < 0 or x >= DigGridScript.WIDTH:
		return false
	if y < 0 or y >= DigGridScript.DEPTH:
		return false
	return grid.is_open(x, y)


## Gate yaw: the kit gate spans local Z, so an x-axis tunnel turns it 90 deg
## to stand ACROSS the passage; vertical passages use it as-authored.
static func _gate_yaw(grid, x: int, y: int) -> float:
	return GATE_YAW_AXIS_X if _open_in(grid, x - 1, y) or _open_in(grid, x + 1, y) \
		else 0.0


## Convex chamber-corner trim yaw, or -1.0 when this cell is not a corner:
## exactly two open in-grid neighbours, perpendicular to each other, the
## other two solid. The four cases rotate the kit room-corner into the room.
static func _corner_trim_yaw(grid, x: int, y: int) -> float:
	if not grid.is_open(x, y):
		return -1.0
	var r := _open_in(grid, x + 1, y)
	var l := _open_in(grid, x - 1, y)
	var d := _open_in(grid, x, y + 1)
	var u := _open_in(grid, x, y - 1)
	var open_n := 0
	for b in [r, l, d, u]:
		if b:
			open_n += 1
	if open_n != 2:
		return -1.0
	if r and d and not l and not u:
		return 0.0        # top-left corner of the room
	if l and d and not r and not u:
		return 90.0       # top-right
	if l and u and not r and not d:
		return 180.0      # bottom-right
	if r and u and not l and not d:
		return 270.0      # bottom-left
	return -1.0


# ----------------------------------------------------------- the build ----

## Instantiate the plan under `cutaway` and return the dressing root (named
## "VaultDressing"). Pieces ride the tilted face (the SoilVolumeBuilder
## mapping), recessed behind the cut so nothing pokes through the slice.
## Missing kit assets degrade to an empty node — dressing never breaks the
## view.
static func dress(grid, cutaway: Node3D) -> Node3D:
	var root := Node3D.new()
	root.name = "VaultDressing"
	if cutaway != null:
		cutaway.add_child(root)
	var the_plan := plan(grid)
	var c: float = DigGridScript.CELL
	var budget := DRESS_MAX_PIECES
	for family in ["floors", "gates", "ladders", "trims"]:
		for piece in the_plan[family]:
			if budget <= 0:
				return root
			budget -= 1
			_place(root, piece, family, c)
	return root


static func _place(root: Node3D, piece: Dictionary, family: String,
		c: float) -> void:
	var cell: Vector2i = piece["cell"]
	var face := SoilBuilderScript.face_point(
		float(cell.x) + 0.5, float(cell.y) + 1.0)   # the cell's floor line
	var pos := Vector3(face.x, face.y, face.z - RECESS_CELLS * c)
	match family:
		"floors":
			_spawn(root, PIECE_FLOOR, pos, FLOOR_FIT * c, 2, piece["yaw"])
		"gates":
			_spawn(root, PIECE_GATE, pos, GATE_FIT * c, 1, piece["yaw"])
		"trims":
			_spawn(root, PIECE_TRIM, pos, TRIM_FIT * c, 2, piece["yaw"])


## Duplicate a kit template, normalize the chosen AABB axis to `target`
## metres, sit its AABB bottom-centre on `pos`, yaw it, parent it. The
## template's physics body is stripped (dressing is backdrop, not a pick
## target — spec §6 puts diorama props off the pick layer).
static func _spawn(root: Node3D, path: String, pos: Vector3, target: float,
		span_axis: int, yaw_deg: float) -> Node3D:
	var tmpl: Node3D = NatureLoaderScript.template(path)
	if tmpl == null:
		return null
	_warm(tmpl)
	var inst: Node3D = tmpl.duplicate()
	var body := inst.get_node_or_null("EnvBody")
	if body != null:
		body.free()
	var aabb: AABB = tmpl.get_meta("aabb")
	var dim: float = maxf(aabb.size[span_axis], 0.0001)
	var s: float = target / dim
	var basis := Basis(Vector3.UP, deg_to_rad(yaw_deg)) \
		* Basis.from_scale(Vector3.ONE * s)
	var bottom_center := Vector3(aabb.get_center().x, aabb.position.y,
		aabb.get_center().z)
	inst.transform = Transform3D(basis, pos - basis * bottom_center)
	root.add_child(inst)
	return inst


## Stone/grey kit art -> warm vault: multiply the template's material albedo
## by WARM_TINT once per template (templates are cached, so this is
## idempotent and inherited by every later duplicate).
static func _warm(tmpl: Node3D) -> void:
	if _warm_done.has(tmpl):
		return
	_warm_done[tmpl] = true
	for node in tmpl.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node
		if mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var m: Material = mi.get_active_material(s)
			var sm := m as StandardMaterial3D
			if sm != null:
				sm.albedo_color = WARM_TINT
				mi.set_surface_override_material(s, sm)
