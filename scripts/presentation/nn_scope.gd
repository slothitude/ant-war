class_name NNScope
extends CanvasLayer

## NN SIMULATOR — the in-game view of an ant's brain (spec 2026-12-12 §5,
## the jam centerpiece, lane SCOPE). 2D nodes + weighted lines in the house
## ink style: circles carrying relu/softmax activation glyphs (owner spec:
## "functions are a circle that does the softmax/relu"), weight = line
## thickness, hue by sign (cool positive / warm negative), softmax values
## as the output node's fill level.
##
## REPRESENTATIONAL MODE (open_for_ant): the game has no per-ant brain
## OBJECT yet — the brain seam lands in another lane (spec N1/N2). The view
## renders a REPRESENTATION net: a deterministic pseudo-net seeded by the
## ant id (hash), inputs labeled with the spec §1 perception features,
## outputs the REAL task enum names read from ant_state.gd. This is
## REPRESENTATIONAL UNTIL THE BRAIN SEAM LANDS — when a live AntBrain
## exists on the ant, the caller should hand its brain_v0-shaped dictionary
## to open_for_brain(brain, true) instead.
##
## THE GROW LAW (jam theme: IT GROWS): the view carries a `growth` value
## 0..1 per brain. Weights render thickness*(1+growth); the first hidden
## layer GROWS nodes as growth crosses GROW_THRESHOLDS (up to
## GROW_MAX_EXTRA extra nodes, each wearing an amber ring). Growth is a
## presentation scalar: the sim-side feed (weights strengthen on successful
## task outcomes) lands WITH THE BRAIN SEAM — until then the
## representational view takes growth from set_growth() / GROW_DEFAULT, and
## the extra nodes' weights are deterministic derived values, not training
## history.
##
## Toggle law: TAB opens/closes over the CURRENT SELECTION — only when a
## selection exists (read through selection_provider, wired by
## world_controller to its own _get_selected_ants); ESC closes; layer 22
## (below the intro comic 25, above the title gate 20).
##
## All drawing, zero scene assets (keeps the itch AI disclosure true).

# ------------------------------------------------------- layer + toggle ----
const SCOPE_LAYER := 22          # below intro 25, above title gate 20
const KEY_TOGGLE := KEY_TAB
const KEY_CLOSE := KEY_ESCAPE

# --------------------------------------------------------- the grow law ----
const GROW_NODE_AT := 0.5        # growth crossing -> +1 hidden node
const GROW_NODE_AT_2 := 0.75     # crossing again -> +1 more
const GROW_MAX_EXTRA := 2        # the hidden layer never grows past this
const GROW_THRESHOLDS := [GROW_NODE_AT, GROW_NODE_AT_2]
const GROW_DEFAULT := 0.0        # representational default until the seam feeds it
const GROW_LINE_MULT := 1.0      # line thickness *= (1 + growth * this)

# --------------------------------------------- representational net mode ----
const BASE_HIDDEN_NODES := 6     # the representation's first hidden width
const NEUTRAL_INPUT := 0.5       # mid-range every perception feature
const PERCEPTION_FEATURES := [   # spec §1 inputs, verbatim
	"food_ph", "enemy_ph", "home_ph", "stamina",
	"health", "load", "dig_score", "threat",
]
const BRAIN_SCRIPT_PATH := "res://scripts/presentation/brain_v0.gd"
const ANT_STATE_PATH := "res://scripts/simulation/ant_state.gd"

# ------------------------------------------- XIII ink palette (intro family) ----
const COL_PAPER := Color(0.93, 0.90, 0.83)
const COL_INK := Color(0.055, 0.04, 0.04)
const COL_SKY := Color(0.66, 0.82, 0.93)
const COL_CAVE := Color(0.16, 0.12, 0.09)
const COL_ANT := Color(0.72, 0.45, 0.18)
const COL_SEED := Color(0.85, 0.68, 0.30)
const COL_DANGER := Color(0.75, 0.15, 0.10)
const COL_POS := Color(0.55, 0.72, 0.85)   # cool positive weight (intro net)
const COL_NEG := Color(0.85, 0.45, 0.35)   # warm negative weight (intro net)

# ------------------------------------------------- layout fractions/consts ----
const CARD_W_FRAC := 0.76        # paper card width / viewport
const CARD_H_FRAC := 0.82        # paper card height / viewport
const HEADER_H_FRAC := 0.11      # title + mode tag + grow meter band
const FOOTER_H_FRAC := 0.06      # hint strip band
const HEADER_PAD_FRAC := 0.04    # header inset / card height
const LABEL_GUTTER_FRAC := 0.17  # card width reserved for node labels
const NODE_R_FRAC := 0.030       # node radius / net-area height
const GLYPH_R_FRAC := 0.016      # activation glyph radius / net-area height
const V_PAD := 1.8               # node-radius vertical breathing room per side
const LINE_W_SCALE := 0.9        # |weight| -> pixels before the grow boost
const MIN_LINE_W := 0.6          # a weight never vanishes
const FILL_FRAC := 0.8           # softmax fill disc / node radius
const NODE_OUTLINE_W := 1.5      # ink outline on every node circle
const GROWN_RING_FRAC := 1.35    # grown-node halo radius / node radius
const GROWN_RING_W := 2.0        # grown-node halo line width
const BORDER_W := 4.0            # paper card ink border
const SCRIM_ALPHA := 0.58        # ink scrim over the live game
const LABEL_H_FRAC := 0.030      # label font height / card height
const METER_W_FRAC := 0.34       # grow meter width / card width
const LINE_ALPHA := 0.8          # base weight lines (intro net value)
const GROWN_LINE_ALPHA := 0.55   # derived weight lines (not yet real)

const FOOTER_HINT := "TAB close · ESC close"
const FOOTER_SEAM := " · representational until the brain seam lands"

# ------------------------------------------------------------------ modes ----
const MODE_NONE := 0
const MODE_BRAIN := 1
const MODE_ANT := 2

var selection_provider: Callable = Callable()  # -> Array[int]; TAB reads it
var growth := GROW_DEFAULT                     # 0..1, the GROW law scalar
var mode := MODE_NONE
var live := false
var title := ""

var _net: Dictionary = {}        # the built view record (see open_for_*)
var _rendered_key := ""          # rebuild only when this changes
var _ui: Control                 # the full-rect drawing child
var _loader                      # BrainV0 script resource — lazy (class-cache law)
var _task_names: Array = []      # REAL Task enum names, cached after first read


func _init() -> void:
	layer = SCOPE_LAYER
	visible = false


func _ready() -> void:
	_ui = ScopeUi.new()
	_ui.scope = self
	_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ui)


# ----------------------------------------------------------- open/close ----

## View a brain_v0-shaped Dictionary (raw JSON dict or a BrainV0.parse
## product — the loader validates either). A malformed brain is refused:
## push_error + close, never draw garbage. `is_live` only relabels the
## header until the brain seam feeds per-tick activations.
func open_for_brain(brain: Dictionary, is_live: bool) -> void:
	var parsed: Variant = null
	var loader = _brain_loader()
	if loader != null and brain is Dictionary:
		parsed = loader.new().parse(brain)
	if parsed == null:
		push_error("nn_scope: open_for_brain refused a malformed brain")
		close()
		return
	_net = {
		"layers": parsed["layers"],
		"inputs": parsed["inputs"],
		"outputs": parsed["outputs"],
		"weights": parsed["weights"],
		"biases": parsed["biases"],
		"hidden_activation": parsed["hidden_activation"],
		"seed_text": String(parsed["name"]),
	}
	_net["fills"] = forward_pass_fills(_net)
	mode = MODE_BRAIN
	live = is_live
	title = "%s · %s" % [String(parsed["name"]), String(parsed["role"])]
	_sync_view()


## View a selected ant. REPRESENTATIONAL until the brain seam lands (see
## header): a deterministic pseudo-net seeded by ant_id, real task outputs.
func open_for_ant(ant_id: int) -> void:
	_net = _representational_net(ant_id)
	_net["fills"] = forward_pass_fills(_net)
	mode = MODE_ANT
	live = false
	title = "ANT #%d" % ant_id
	_sync_view()


func close() -> void:
	mode = MODE_NONE
	visible = false
	_net = {}
	_rendered_key = ""
	_redraw()


func is_open() -> bool:
	return visible and mode != MODE_NONE


## THE GROW LAW scalar: 0..1, clamped. The sim-side feed (weights strengthen
## on successful task outcomes) lands with the brain seam; until then the
## world/test side drives this setter.
func set_growth(g: float) -> void:
	growth = clampf(g, 0.0, 1.0)
	_sync_view()


## The world_controller selection feed: an OPEN view follows the selection
## (the view itself never opens from here — TAB owns opening). Emptying the
## selection closes an open ant view.
func on_selection(ids: Array[int]) -> void:
	if not is_open():
		return
	if ids.is_empty():
		close()
		return
	if mode == MODE_ANT:
		open_for_ant(ids[0])


# -------------------------------------------------------- the grow law ----

## Extra hidden nodes growth has added (one per threshold, capped).
func extra_hidden_nodes() -> int:
	var n := 0
	for t in GROW_THRESHOLDS:
		if growth >= float(t):
			n += 1
	return mini(n, GROW_MAX_EXTRA)


## Total nodes in the first hidden layer: base + grown.
func hidden_node_count() -> int:
	if _net.is_empty():
		return 0
	var layers: Array = _net.get("layers", [])
	if layers.size() < 3:
		return 0
	return int(layers[1]) + extra_hidden_nodes()


## The softmax fills for the current net (see forward_pass_fills).
func output_fills() -> Array[float]:
	var fills: Array[float] = []
	if _net.has("fills"):
		for v in _net["fills"]:
			fills.append(float(v))
	return fills


## Deterministic derived weight for a GROWN node's lines (training history
## lands with the brain seam — until then the view shows a stable, plausible
## net so the grow law reads).
func _grown_weight(grown_i: int, from_i: int, to_i: int) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = (String(_net.get("seed_text", "")) + "/grown/%d/%d/%d"
		% [grown_i, from_i, to_i]).hash()
	return rng.randf_range(-1.6, 1.6)


# --------------------------------------------------- representational net ----

## The deterministic pseudo-net for one ant (hash-seeded by ant_id — same
## ant always draws the same net, different ants differ).
func _representational_net(ant_id: int) -> Dictionary:
	var n_in := PERCEPTION_FEATURES.size()
	var n_mid := BASE_HIDDEN_NODES
	var out_names := ant_task_names()
	var n_out := maxi(out_names.size(), 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = ("nnscope/ant/%d" % ant_id).hash()
	var weights := [_rand_matrix(rng, n_in, n_mid), _rand_matrix(rng, n_mid, n_out)]
	var biases := [_rand_vector(rng, n_mid), _rand_vector(rng, n_out)]
	return {
		"layers": [n_in, n_mid, n_out],
		"inputs": PERCEPTION_FEATURES.duplicate(),
		"outputs": out_names,
		"weights": weights,
		"biases": biases,
		"hidden_activation": "relu",
		"seed_text": "ant_%d" % ant_id,
	}


func _rand_matrix(rng: RandomNumberGenerator, rows: int, cols: int) -> Array:
	var out: Array = []
	for _r in range(rows):
		out.append(_rand_vector(rng, cols))
	return out


func _rand_vector(rng: RandomNumberGenerator, n: int) -> Array:
	var out: Array = []
	for _i in range(n):
		out.append(rng.randf_range(-1.8, 1.8))
	return out


## The REAL task enum names (ant_state.gd), in enum order — the ant's actual
## decision alphabet, not a hand mirror.
func ant_task_names() -> Array:
	if _task_names.is_empty():
		var script = load(ANT_STATE_PATH)
		if script != null and script.get_script_constant_map().has("Task"):
			var t: Dictionary = script.get_script_constant_map()["Task"]
			var entries := []
			for k in t.keys():
				entries.append([int(t[k]), String(k)])
			entries.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
			for e in entries:
				_task_names.append(String(e[1]))
	return _task_names


# --------------------------------------------------------- forward pass ----

## The softmax fills: a REAL forward pass at NEUTRAL features (0.5 — the
## mid-range of every perception input) through the net's relu + softmax.
## The honest "what would this net think right now" snapshot; live per-tick
## activations land with the brain seam. Returns fills 0..1 summing to ~1.
func forward_pass_fills(net: Dictionary) -> Array[float]:
	var fills: Array[float] = []
	var layers: Array = net.get("layers", [])
	var weights: Array = net.get("weights", [])
	var biases: Array = net.get("biases", [])
	if layers.size() < 2 or int(weights.size()) != int(layers.size()) - 1 \
			or int(biases.size()) != int(layers.size()) - 1:
		return fills
	var acts := PackedFloat32Array()
	acts.resize(int(layers[0]))
	acts.fill(NEUTRAL_INPUT)
	for l in range(weights.size()):
		var mat: Array = weights[l]
		var bias: Array = biases[l]
		var rows := int(mat.size())
		var cols := int((mat[0] as Array).size())
		var nxt := PackedFloat32Array()
		nxt.resize(cols)
		for j in range(cols):
			var acc := float(bias[j])
			for i in range(rows):
				acc += acts[i] * float((mat[i] as Array)[j])
			nxt[j] = acc
		if l == int(weights.size()) - 1:
			# output law: softmax (loader pins it; representation follows)
			var total := 0.0
			for j in range(cols):
				nxt[j] = exp(nxt[j])
				total += nxt[j]
			if total > 0.0:
				for j in range(cols):
					nxt[j] /= total
		else:
			for j in range(cols):
				nxt[j] = maxf(nxt[j], 0.0)   # hidden law: relu
		acts = nxt
	for v in acts:
		fills.append(v)
	return fills


# -------------------------------------------------------------- toggle law ----

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if event.keycode == KEY_CLOSE:
		if is_open():
			close()
		return
	if event.keycode == KEY_TOGGLE:
		if is_open():
			close()
			return
		# only ever over a REAL selection (the toggle law)
		if not selection_provider.is_valid():
			return
		var ids_v: Variant = selection_provider.call()
		if not (ids_v is Array) or (ids_v as Array).is_empty():
			return
		open_for_ant(int((ids_v as Array)[0]))


# ------------------------------------------------------------ view sync ----

func _sync_view() -> void:
	visible = true
	var key := "%d|%s|%.4f" % [mode, title, growth]
	if key != _rendered_key:
		_rendered_key = key
	_redraw()


func _redraw() -> void:
	if _ui:
		_ui.queue_redraw()


func _brain_loader():
	if _loader == null:
		_loader = load(BRAIN_SCRIPT_PATH)
	return _loader


# ------------------------------------------------------- geometry (pure) ----

## Pure layout math, no drawing — headless-testable; _draw_scope consumes it.
func _geometry(s: Vector2) -> Dictionary:
	var card := Rect2(
		(s.x - s.x * CARD_W_FRAC) * 0.5,
		(s.y - s.y * CARD_H_FRAC) * 0.5,
		s.x * CARD_W_FRAC, s.y * CARD_H_FRAC)
	var head := card.position.y + card.size.y * HEADER_H_FRAC
	var foot := card.position.y + card.size.y * (1.0 - FOOTER_H_FRAC)
	var area := Rect2(card.position.x, head, card.size.x, foot - head)
	var layers: Array = _net.get("layers", [])
	var extra := extra_hidden_nodes()
	var col_counts: Array = []
	for l in range(layers.size()):
		var n := int(layers[l])
		if l == 1:
			n += extra   # the GROW law: the first hidden layer grows
		col_counts.append(n)
	var col_xs: Array = []
	var gutter := area.size.x * LABEL_GUTTER_FRAC
	var net_x := area.position.x + gutter
	var net_w := area.size.x - 2.0 * gutter
	var cols := int(col_counts.size())
	for l in range(cols):
		col_xs.append(net_x + net_w * float(l) / float(maxi(cols - 1, 1)))
	return {
		"card": card,
		"area": area,
		"col_counts": col_counts,
		"col_xs": col_xs,
		"node_r": area.size.y * NODE_R_FRAC,
		"glyph_r": area.size.y * GLYPH_R_FRAC,
		"font_h": card.size.y * LABEL_H_FRAC,
	}


func _node_pos(g: Dictionary, l: int, i: int) -> Vector2:
	var area: Rect2 = g["area"]
	var counts: Array = g["col_counts"]
	var xs: Array = g["col_xs"]
	var n := int(counts[l])
	var r: float = g["node_r"]
	var top := area.position.y + r * V_PAD
	var span := area.size.y - r * 2.0 * V_PAD
	var y := area.position.y + area.size.y * 0.5
	if n > 1:
		y = top + span * float(i) / float(n - 1)
	return Vector2(float(xs[l]), y)


# ----------------------------------------------------------------- drawing ----

func _draw_scope(c: CanvasItem, s: Vector2) -> void:
	if mode == MODE_NONE or _net.is_empty():
		return
	c.draw_rect(Rect2(Vector2.ZERO, s), Color(COL_INK, SCRIM_ALPHA))
	var g := _geometry(s)
	var card: Rect2 = g["card"]
	c.draw_rect(card, COL_PAPER)
	c.draw_rect(card, COL_INK, false, BORDER_W)
	c.draw_rect(card.grow(-BORDER_W * 0.6), Color(COL_INK, 0.5), false, 1.5)
	_draw_header(c, g)
	_draw_net(c, g)
	_draw_footer(c, g)


func _draw_header(c: CanvasItem, g: Dictionary) -> void:
	var card: Rect2 = g["card"]
	var font := ThemeDB.fallback_font
	var fh: float = g["font_h"]
	var pad := card.size.y * HEADER_PAD_FRAC
	var ty := card.position.y + fh * 1.35
	c.draw_string(font, Vector2(card.position.x + pad, ty), title,
		HORIZONTAL_ALIGNMENT_LEFT, card.size.x * 0.6, fh, COL_INK)
	var tag_w := card.size.x * 0.42
	c.draw_string(font,
		Vector2(card.position.x + card.size.x - pad - tag_w, ty), _mode_tag(),
		HORIZONTAL_ALIGNMENT_RIGHT, tag_w, fh, _mode_tag_color())
	# the GROW meter: fill = growth, ink ticks = the node thresholds
	var meter := Rect2(card.position.x + pad,
		card.position.y + card.size.y * HEADER_H_FRAC - fh * 0.85,
		card.size.x * METER_W_FRAC, fh * 0.22)
	c.draw_rect(meter, Color(COL_INK, 0.14))
	c.draw_rect(Rect2(meter.position,
		Vector2(meter.size.x * growth, meter.size.y)), COL_ANT)
	for t in GROW_THRESHOLDS:
		var tx := meter.position.x + meter.size.x * clampf(float(t), 0.0, 1.0)
		c.draw_line(Vector2(tx, meter.position.y - 2.0),
			Vector2(tx, meter.position.y + meter.size.y + 2.0), COL_INK, 1.2)
	c.draw_string(font,
		Vector2(meter.position.x + meter.size.x + pad * 0.4,
			meter.position.y + meter.size.y + fh * 0.35),
		"IT GROWS %d%%" % roundi(growth * 100.0),
		HORIZONTAL_ALIGNMENT_LEFT, card.size.x * 0.3, fh * 0.9, COL_INK)


func _draw_net(c: CanvasItem, g: Dictionary) -> void:
	var layers: Array = _net["layers"]
	var weights: Array = _net["weights"]
	var counts: Array = g["col_counts"]
	var inputs: Array = _net["inputs"]
	var outputs: Array = _net["outputs"]
	var fills: Array = _net.get("fills", [])
	var font := ThemeDB.fallback_font
	var fh: float = g["font_h"]
	var node_r: float = g["node_r"]
	# 1) weighted lines first (they sit under the nodes)
	for l in range(weights.size()):
		var n0 := int(counts[l])
		var n1 := int(counts[l + 1])
		var base_n0 := int(layers[l])
		var base_n1 := int(layers[l + 1])
		var mat: Array = weights[l]
		for j in range(n1):
			for i in range(n0):
				var w := 0.0
				var grown := false
				if j >= base_n1:      # a line INTO a grown node
					grown = true
					w = _grown_weight(j - base_n1, i, -1)
				elif i >= base_n0:    # a line OUT of a grown node
					grown = true
					w = _grown_weight(i - base_n0, -1, j)
				else:
					w = float((mat[i] as Array)[j])
				var hue := COL_POS if w > 0.0 else COL_NEG
				var alpha := GROWN_LINE_ALPHA if grown else LINE_ALPHA
				var thick := absf(w) * LINE_W_SCALE \
					* (1.0 + growth * GROW_LINE_MULT)
				c.draw_line(_node_pos(g, l, i), _node_pos(g, l + 1, j),
					Color(hue, alpha), maxf(thick, MIN_LINE_W))
	# 2) nodes: circles + softmax fill + activation glyphs
	var last := int(counts.size()) - 1
	for l in range(counts.size()):
		var n := int(counts[l])
		var base_n := int(layers[l])
		for i in range(n):
			var p := _node_pos(g, l, i)
			var is_out := l == last
			var is_hid := l >= 1 and not is_out
			var grown := l == 1 and i >= base_n
			if grown:
				c.draw_circle(p, node_r * GROWN_RING_FRAC,
					Color(COL_SEED, 0.9), false, GROWN_RING_W)
			c.draw_circle(p, node_r, COL_ANT)
			if is_out and i < fills.size():
				var fill := clampf(float(fills[i]), 0.0, 1.0)
				if fill > 0.0:
					c.draw_circle(p, node_r * FILL_FRAC * fill, COL_SEED)
			c.draw_circle(p, node_r, COL_INK, false, NODE_OUTLINE_W)
			if is_hid or is_out:
				_activation_glyph(c, p, float(g["glyph_r"]), is_out)
	# 3) labels: perception features left, task names + softmax pct right
	for i in range(int(counts[0])):
		var p := _node_pos(g, 0, i)
		var label := String(inputs[i]) if i < inputs.size() else ""
		var lw := float(g["area"].size.x) * LABEL_GUTTER_FRAC - node_r * 2.0
		c.draw_string(font, Vector2(p.x - node_r - 2.0 - lw, p.y + fh * 0.35),
			label, HORIZONTAL_ALIGNMENT_RIGHT, lw, fh * 0.85, COL_INK)
	for i in range(int(counts[last])):
		var p := _node_pos(g, last, i)
		var label := String(outputs[i]) if i < outputs.size() else ""
		if i < fills.size():
			label += " %d%%" % roundi(clampf(float(fills[i]), 0.0, 1.0) * 100.0)
		c.draw_string(font, Vector2(p.x + node_r + 2.0, p.y + fh * 0.35),
			label, HORIZONTAL_ALIGNMENT_LEFT,
			float(g["area"].size.x) * LABEL_GUTTER_FRAC, fh * 0.85, COL_INK)


func _draw_footer(c: CanvasItem, g: Dictionary) -> void:
	var card: Rect2 = g["card"]
	var font := ThemeDB.fallback_font
	var fh: float = g["font_h"] * 0.85
	var y := card.position.y + card.size.y - fh * 0.6
	var hint := FOOTER_HINT
	if mode == MODE_ANT:
		hint += FOOTER_SEAM
	c.draw_string(font, Vector2(card.position.x + card.size.y * HEADER_PAD_FRAC,
		y), hint, HORIZONTAL_ALIGNMENT_LEFT, card.size.x * 0.85, fh,
		Color(COL_INK, 0.75))


func _mode_tag() -> String:
	if mode == MODE_BRAIN:
		return "BRAIN · LIVE" if live else "BRAIN · SNAPSHOT"
	if mode == MODE_ANT:
		return "REPRESENTATIONAL"
	return ""


func _mode_tag_color() -> Color:
	if mode == MODE_ANT:
		return COL_DANGER   # the honest warning: this is not yet a real brain
	return COL_ANT


## Activation glyphs (owner spec 12-12, copied from intro_panels.gd:
## "functions are a circle that does the softmax/relu"): hidden nodes carry
## a relu ramp, outputs a softmax curve.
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


# ------------------------------------------------------------------ ui ----

## The full-rect drawing child (house pattern — IntroPanels.IntroUi).
class ScopeUi extends Control:
	var scope  # NNScope — untyped (class-cache ordering law)

	func _draw() -> void:
		if scope == null:
			return
		scope._draw_scope(self, size)
