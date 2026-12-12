class_name IntroPanels
extends CanvasLayer

## INTRO MOVIE — the comic IS the game: an in-engine camera director over
## the LIVE diorama (owner directive 12-12: "the cartoon comic should be
## the ant_war engine in gameplay"). Three comic-framed shots of the real
## colony running, lore captions riding on top, abstract story beats (the
## lab, the neural net) as small ink INSETS in the frame corner. Any click
## skips to the title gate; on finish the camera is restored and `finished`
## fires (world_controller then brings up the title gate).
##
## Shot list (over the live world, sim running):
##   1. THE TURF — wide pan along the surface line   "the lab miniaturized
##      the ants."                     + lab inset (corner)
##   2. THE VAULT — descend into the player nest     "every ant runs its own
##      neural net."                   + net inset (corner)
##   3. THE RIVAL — pan to the enemy war side        "build. train. win."
##      + danger vignette
##
## Testable state machine: tick(delta) drives the act clock, click()
## implements the skip law, `finished` fires exactly once.

signal finished

const PANEL_SECONDS := 4.5     # seconds per panel at act rate 1.0
const PANELS := 3

# Camera keyframes per shot: [focus_x, focus_y, dist] on the play plane.
# Panel 1 pans (a → b) along the turf; 2 descends; 3 crosses to the rival.
const SHOT_1_A := Vector3(10.0, -1.0, 42.0)
const SHOT_1_B := Vector3(50.0, -1.0, 42.0)
const SHOT_2 := Vector3(20.0, -12.0, 26.0)
const SHOT_3 := Vector3(44.0, -10.0, 30.0)

# Comic captions (owner lore 12-12).
const CAPTIONS := [
	"the lab miniaturized the ants.",
	"every ant runs its own neural net.",
	"build. train. win.",
]

# XIII comic palette (matches the game's consts).
const COL_PAPER := Color(0.93, 0.90, 0.83)
const COL_INK := Color(0.055, 0.04, 0.04)
const COL_SKY := Color(0.66, 0.82, 0.93)
const COL_CAVE := Color(0.16, 0.12, 0.09)
const COL_ANT := Color(0.72, 0.45, 0.18)
const COL_SEED := Color(0.85, 0.68, 0.30)
const COL_DANGER := Color(0.75, 0.15, 0.10)

# Panel-2 net inset: fixed, plausible weight tables (4→5 relu, 5→4 softmax).
# Deterministic so every play reads the same comic.
const NET_WEIGHTS := [
	[1.8, -0.9, 0.4, 1.2, -1.6,  0.7, 1.9, -0.5, 0.3, -1.1,
	 -0.6, 0.8, 1.5, -1.9, 0.9,  1.1, -0.4, 0.6, 1.7, -0.8],
	[1.4, -0.7, 0.9, -1.2,  1.8,  0.5, 1.1, -1.6, 0.8, -0.4,
	 -1.3, 0.9, 1.6, 0.6, -1.8,  1.0, -0.6, 1.2, -0.9, 1.5],
]

var panel := 0        # 0..PANELS-1
var act := 0.0        # 0..1 progress of the current panel
var _done := false

var _cam: Camera3D            # the cutaway camera, driven by the shots
var _cam_default := Vector3.ZERO   # (focus_x, focus_y, dist) to restore
var _ui: Control              # frame + caption + inset overlay

## Wire the director to the cutaway camera. MUST be called before
## add_child (world_controller passes its cut_cam + defaults).
func setup(cam: Camera3D, default_state: Vector3) -> void:
	_cam = cam
	_cam_default = default_state


func _ready() -> void:
	layer = 25   # above everything; the title gate comes up at layer 20
	_ui = IntroUi.new()
	_ui.intro = self
	_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ui)


## Camera keyframe for the current panel (world_controller-owned camera).
func _shot_target() -> Vector3:
	match panel:
		0:
			var k := act
			return Vector3(lerpf(SHOT_1_A.x, SHOT_1_B.x, k),
					lerpf(SHOT_1_A.y, SHOT_1_B.y, k),
					lerpf(SHOT_1_A.z, SHOT_1_B.z, k))
		1:
			return SHOT_2
		2:
			return SHOT_3
	return Vector3.ZERO


## Advance the act clock; drive the camera toward the shot keyframe.
func tick(delta: float) -> void:
	if _done:
		return
	act += delta / PANEL_SECONDS
	if act >= 1.0:
		act = 1.0
		_next_panel()
	if _cam != null:
		var tgt := _shot_target()
		var k := clampf(delta * 3.0, 0.0, 1.0)
		_cam.position.x = lerpf(_cam.position.x, tgt.x, k)
		_cam.position.y = lerpf(_cam.position.y, tgt.y, k)
		_cam.position.z = lerpf(_cam.position.z, tgt.z, k)
	_ui.queue_redraw()


## The skip law: any click finishes the whole movie immediately.
func click() -> void:
	_finish()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		click()


func _process(delta: float) -> void:
	tick(delta)


func _next_panel() -> void:
	if panel >= PANELS - 1:
		_finish()
		return
	panel += 1
	act = 0.0


func _finish() -> void:
	if _done:
		return
	_done = true
	# restore the player's camera before the title gate takes over
	if _cam != null:
		_cam.position = Vector3(_cam_default.x, _cam_default.y, _cam_default.z)
	finished.emit()
	queue_free()


func is_done() -> bool:
	return _done


# ----------------------------------------------------------------- ui ----

## The comic overlay: ink page frame + caption strip + the story-beat inset.
## All drawing, zero scene assets (keeps the itch AI disclosure true).
class IntroUi extends Control:
	var intro  # IntroPanels — untyped (class-cache ordering law)

	func _draw() -> void:
		if intro == null:
			return
		var s := size
		intro._frame(self, s)
		intro._caption(self, s)
		match intro.panel:
			0: intro._inset_lab(self, _inset_rect(s))
			1: intro._inset_net(self, _inset_rect(s))
			2:
				# danger vignette on the war shot
				var k: float = clampf((intro.act - 0.7) / 0.3, 0.0, 1.0)
				intro._vignette(self, s, k)

	func _inset_rect(s: Vector2) -> Rect2:
		var w := s.x * 0.20
		return Rect2(s.x - w - s.y * 0.06, s.y * 0.06, w, w * 0.72)


func _frame(c: CanvasItem, s: Vector2) -> void:
	# comic page border: double ink rule, top/bottom caption gutters clear
	var m := s.y * 0.035
	c.draw_rect(Rect2(m, m, s.x - 2 * m, s.y - 2 * m), COL_INK, false, 5.0)
	c.draw_rect(Rect2(m * 1.7, m * 1.7, s.x - 3.4 * m, s.y - 3.4 * m),
			Color(COL_INK, 0.6), false, 1.5)


func _caption(c: CanvasItem, s: Vector2) -> void:
	# paper caption strip, ink text (draw_string pos = LEFT of the layout
	# rect even when centered — named gotcha)
	var font := ThemeDB.fallback_font
	var w := s.x * 0.7
	var h := s.y * 0.06
	var rect := Rect2((s.x - w) / 2.0, s.y * 0.885, w, h)
	c.draw_rect(rect, Color(COL_PAPER, 0.85))
	c.draw_rect(rect, COL_INK, false, 3.0)
	c.draw_string(font, rect.position + Vector2(0, h * 0.62), CAPTIONS[panel],
			HORIZONTAL_ALIGNMENT_CENTER, w, h * 0.5, COL_INK)


func _vignette(c: CanvasItem, s: Vector2, k: float) -> void:
	if k <= 0.0:
		return
	c.draw_rect(Rect2(Vector2.ZERO, s), Color(COL_DANGER, k * 0.14))


# -------------------------------------------------------------- insets ----

func _inset_header(c: CanvasItem, rect: Rect2) -> void:
	c.draw_rect(rect, Color(COL_PAPER, 0.92))
	c.draw_rect(rect, COL_INK, false, 3.0)


## THE LAB (shot 1 inset): chamber ring, ant in, smaller bot ant out.
func _inset_lab(c: CanvasItem, rect: Rect2) -> void:
	_inset_header(c, rect)
	var s := rect.size
	var o := rect.position
	var ring_c := o + s * Vector2(0.5, 0.5)
	var ring_r := s.y * 0.30
	_ellipse(c, ring_c, Vector2(ring_r * 1.2, ring_r), 0.0, COL_PAPER,
			COL_INK, 2.5)
	var walk := clampf(act / 0.5, 0.0, 1.0)
	_ant_glyph(c, o + s * Vector2(0.10 + 0.25 * walk, 0.72), s.y * 0.09,
			COL_INK)
	if act > 0.5:
		var out_k := clampf((act - 0.5) / 0.5, 0.0, 1.0)
		_bot_glyph(c, o + s * Vector2(0.62 + 0.30 * out_k, 0.72),
				s.y * 0.05, COL_ANT)
	# beam
	if act > 0.35 and act < 0.65:
		var k := (act - 0.35) / 0.3
		c.draw_line(ring_c + Vector2(-ring_r, 0), ring_c + Vector2(ring_r, 0),
				Color(COL_SKY, 0.9), s.y * 0.03 * sin(k * PI))


## THE NET (shot 2 inset): 4→5 relu → 4 softmax, weights = line weight.
func _inset_net(c: CanvasItem, rect: Rect2) -> void:
	_inset_header(c, rect)
	var s := rect.size
	var o := rect.position
	var layers := [4, 5, 4]
	var col_x := [s.x * 0.16, s.x * 0.5, s.x * 0.84]
	var top := s.y * 0.22
	var span := s.y * 0.56
	var t_line := clampf(act / 0.6, 0.0, 1.0)
	for l in range(2):
		var n0: int = layers[l]
		var n1: int = layers[l + 1]
		for i in range(n0):
			for j in range(n1):
				var w: float = NET_WEIGHTS[l][i * n1 + j]
				var line_t := clampf(t_line * float(n0 * n1)
						- float(l * n0 * n1 + i * n1 + j), 0.0, 1.0)
				if line_t <= 0.0:
					continue
				var a := o + Vector2(col_x[l],
						top + span * float(i) / float(n0 - 1))
				var b := o + Vector2(col_x[l + 1],
						top + span * float(j) / float(n1 - 1))
				var col := Color(0.55, 0.72, 0.85) if w > 0.0 \
						else Color(0.85, 0.45, 0.35)
				c.draw_line(a, a.lerp(b, line_t), Color(col, 0.8),
						maxf(absf(w) * 0.8, 0.6))
	var t_node := clampf((act - 0.1) / 0.5, 0.0, 1.0)
	for l in range(3):
		var n: int = layers[l]
		for i in range(n):
			var p := o + Vector2(col_x[l],
					top + span * float(i) / float(n - 1))
			if t_node >= float(l + 1) / 3.0 - 0.01:
				c.draw_circle(p, s.y * 0.030, COL_ANT)
				c.draw_circle(p, s.y * 0.030, COL_INK, false, 1.5)
				_activation_glyph(c, p, s.y * 0.016, l == 2)


# ------------------------------------------------------- glyph toolbox ----

func _ellipse(c: CanvasItem, pos: Vector2, radii: Vector2, rot: float,
		fill: Color, outline := Color(0, 0, 0, 0), outline_w := 0.0) -> void:
	# explicit polygon — draw_set_transform scales LINE WIDTH too, which
	# blurs outlines (named gotcha)
	var pts := PackedVector2Array()
	var line := PackedVector2Array()
	for i in range(24):
		var v := Vector2.from_angle(TAU * i / 24.0)
		pts.append(pos + (v * radii).rotated(rot))
		line.append(pos + (v * radii).rotated(rot))
	c.draw_colored_polygon(pts, fill)
	if outline_w > 0.0:
		line.append(line[0])
		c.draw_polyline(line, outline, outline_w)


func _ant_glyph(c: CanvasItem, pos: Vector2, r: float, col: Color) -> void:
	# tiny ink ant: three balls + leg strokes
	for seg in 3:
		var off := Vector2((seg - 1) * r * 0.9, 0)
		c.draw_circle(pos + off, r * (0.42 if seg == 1 else 0.30), col)
	for leg in 3:
		var lx := (leg - 1) * r * 0.7
		for side in 2:
			c.draw_line(Vector2(pos.x + lx, pos.y + r * 0.2),
					Vector2(pos.x + lx + (0.5 if side == 0 else -0.5) * r * 0.7,
							pos.y + r * 0.8), COL_INK, 1.4)


func _bot_glyph(c: CanvasItem, pos: Vector2, r: float, col: Color) -> void:
	_ant_glyph(c, pos, r, col)
	# antenna + gun barrel: the miniaturized soldier
	c.draw_line(pos + Vector2(-r * 0.3, -r * 0.6),
			pos + Vector2(-r * 0.9, -r * 1.6), COL_INK, 1.4)
	c.draw_circle(pos + Vector2(-r * 0.9, -r * 1.6), r * 0.16, COL_INK)
	c.draw_line(pos + Vector2(r * 0.8, -r * 0.2),
			pos + Vector2(r * 2.0, -r * 0.45), COL_INK, 2.2)


## Activation glyphs (owner spec 12-12: "functions are a circle that does
## the softmax/relu"): hidden nodes carry a relu ramp, outputs a softmax.
func _activation_glyph(c: CanvasItem, center: Vector2, r: float,
		softmax: bool) -> void:
	var pts := PackedVector2Array()
	if softmax:
		for i in range(9):
			var x := -1.0 + 2.0 * float(i) / 8.0
			var y := -0.9 + 1.2 * (1.0 - exp(-1.6 * (x + 1.0)))
			pts.append(center + Vector2(x * r, -y * r))
	else:
		pts = PackedVector2Array([
			center + Vector2(-r, r * 0.8), center + Vector2(0, r * 0.8),
			center + Vector2(r, -r * 0.8)])
	c.draw_polyline(pts, COL_INK, 1.4)
