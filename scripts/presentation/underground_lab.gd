extends Node3D

## UNDERGROUND LAB — the 2.5D cutaway vertical slice. Builds a DigGrid,
## carves a demo nest (vertical shaft from the surface + 2 chambers +
## connecting tunnels), dumps the spoil back as a surface mound, and lets
## UndergroundView render the XIII-style side-view cutaway with side-profile
## ants marching the tunnels. One live carve after setup proves the cheap
## refresh path; the dig ledger audit is printed (must be []).
##
## Run: Godot --path . res://scenes/underground_lab.tscn -- --shot
## (With --shot: PNGs at t=1.0 / t=2.2 to C:/Users/aaron/qwen4/.tmp-under-%d.png
## then quit.)

const DigGridScript := preload("res://scripts/simulation/dig_grid.gd")
const UndergroundViewScript := preload("res://scripts/presentation/underground_view.gd")

const SHOT_PATH := "C:/Users/aaron/qwen4/.tmp-under-%d.png"
const SHOT_TIMES := [1.0, 2.2]

var grid  # DigGrid — untyped until the global class cache knows it
var view  # UndergroundView


func _ready() -> void:
	grid = DigGridScript.new()
	_carve_demo_nest()

	view = UndergroundViewScript.new()
	view.name = "UndergroundView"
	add_child(view)
	view.setup(grid)
	view.add_demo_ants(6)

	_setup_camera()
	_live_carve_demo()

	print("UNDERGROUND LAB READY — nest carved, spoil %.1f, deposited %.1f, audit %s"
		% [grid.spoil_total, grid.spoil_deposited, str(grid.audit_dig())])
	print("USER ARGS: ", OS.get_cmdline_user_args())

	if "--shot" in OS.get_cmdline_user_args():
		await _shots()


## The demo nest: a vertical shaft from the surface down to a junction,
## a queen chamber left-mid, a granary right-deep, tunnels linking both.
## Every carved cell's spoil is dumped back onto the surface as a ridge of
## mounds around the shaft mouth.
func _carve_demo_nest() -> void:
	var shaft_x := 22
	grid.dig_line(shaft_x, 0, shaft_x, 14)          # vertical surface shaft
	grid.chamber(15, 11, 6, 4)                       # queen chamber (left-mid)
	grid.dig_line(21, 13, shaft_x, 13)               # shaft -> queen chamber
	grid.chamber(28, 19, 8, 4)                       # granary (right-deep)
	grid.dig_line(shaft_x, 15, 28, 19)               # shaft -> granary (diagonal)

	# Spoil comes back up: a ridge of mounds spread around the shaft mouth.
	var anchors := [13, 16, 19, 22, 25, 28, 31]
	var per: float = grid.spoil_total / float(anchors.size())
	for ax in anchors:
		grid.deposit_spoil(ax, 0, per)


## Prove the incremental refresh path on a live view: one more shaft cell,
## its spoil deposited, then a targeted update_cell.
func _live_carve_demo() -> void:
	if grid.carve(22, 15):
		grid.deposit_spoil(22, 0, 1.0)
		view.update_cell(22, 15)


func _setup_camera() -> void:
	var C: float = DigGridScript.CELL
	var W: float = float(DigGridScript.WIDTH) * C
	var D: float = float(DigGridScript.DEPTH) * C
	var cam := Camera3D.new()
	cam.name = "LabCamera"
	cam.fov = 50.0
	# Side-on: the cutaway is a picture plane; frame block + mound ridge.
	var cy := -D * 0.5 + 4.0
	cam.look_at_from_position(Vector3(W * 0.5, cy, -50.0),
		Vector3(W * 0.5, cy - 1.0, 0.0))
	cam.current = true
	add_child(cam)


func _shots() -> void:
	for k in range(SHOT_TIMES.size()):
		var wait: float = SHOT_TIMES[k] if k == 0 \
			else SHOT_TIMES[k] - SHOT_TIMES[k - 1]
		await get_tree().create_timer(wait).timeout
		var img := get_viewport().get_texture().get_image()
		var err := img.save_png(SHOT_PATH % k)
		print("FRAME %d @ %.1fs save err=%s size=%s"
			% [k, SHOT_TIMES[k], err, img.get_size()])
	print("UNDERGROUND CAPTURED %d FRAMES" % SHOT_TIMES.size())
	get_tree().quit(0)
