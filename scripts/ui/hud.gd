extends CanvasLayer
class_name GameHud

## RA2-style HUD skeleton — presentation only, data-driven, built entirely in code.
## No .tscn required (instantiate GameHud.new() and add_child it).
##
## Polls the simulation object every frame (no signal wiring to sim internals).
## Missing APIs are guarded with `in` checks — a partial sim renders partial data,
## never crashes.
##
## Parent wiring:
##   var hud := GameHud.new()
##   add_child(hud)
##   hud.setup(simulation, visuals_provider)      # visuals_provider: Callable, optional
##   hud.set_selection(ids, details)              # called on selection change
##   hud.set_colony_name("...")                   # optional banner text

const SIDEBAR_WIDTH: float = 300.0
const DEFAULT_COLONY: String = "FIRE HILL"

# ANT WAR palette — soil browns/ambers + ant-red accent
const PANEL_BG: Color = Color(0.09, 0.07, 0.05, 0.85)
const BLOCK_BG: Color = Color(0.15, 0.12, 0.08, 0.92)
const HIGHLIGHT: Color = Color(0.32, 0.24, 0.14, 0.85)
const BORDER_AMBER: Color = Color(0.82, 0.60, 0.24, 0.90)
const ACCENT_RED: Color = Color(0.878, 0.251, 0.122)  # #e0401f
const AMBER: Color = Color(0.96, 0.74, 0.32)
const TEXT_MAIN: Color = Color(0.93, 0.89, 0.80)
const TEXT_DIM: Color = Color(0.70, 0.63, 0.52)

# AntState enum mirrors (int-keyed so any stub / raw ints work)
const TASK_NAMES: Dictionary = {
	0: "idle", 1: "move", 2: "forage", 3: "build",
	4: "attack", 5: "defend", 6: "nurse", 7: "dig"
}
const SPECIES_NAMES: Dictionary = {
	0: "Fire", 1: "Carpenter", 2: "Leaf Cutter", 3: "Army"
}
const CASTE_NAMES: Dictionary = {
	0: "Worker", 1: "Soldier", 2: "Queen", 3: "Male"
}

var _sim: Object = null
var _visuals_provider: Callable = Callable()
var _clock_start_ms: int = 0
var _colony_name: String = DEFAULT_COLONY
var _sel_ids: Array[int] = []
var _sel_details: Array[String] = []

var _built: bool = false
var _root: Control
var _food_value: Label
var _food_note: Label
var _adults_value: Label
var _larvae_value: Label
var _eggs_value: Label
var _tasks_box: VBoxContainer
var _sel_count: Label
var _sel_box: VBoxContainer
var _clock_value: Label
var _tick_value: Label
var _tick_sub: Label
var _task_sig: String = "\t"


func _ready() -> void:
	layer = 10
	if _clock_start_ms == 0:
		_clock_start_ms = Time.get_ticks_msec()
	_root = Control.new()
	_root.name = "HudRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_build_sidebar()
	_build_clock()
	_build_hint_strip()

	# Never steal mouse from the RTS camera / selection layer.
	_set_mouse_ignore(_root)
	_built = true
	_refresh_selection()
	_task_sig = "\t"  # force task rebuild on first poll


func setup(simulation: Object, visuals_provider: Callable = Callable()) -> void:
	## Store sim + visuals refs. Polled in _process — safe before or after add_child.
	_sim = simulation
	_visuals_provider = visuals_provider
	if _clock_start_ms == 0:
		_clock_start_ms = Time.get_ticks_msec()


func set_selection(ids: Array[int], details: Array[String]) -> void:
	## Selection block data — parent wires this from the selection system.
	_sel_ids = ids.duplicate()
	_sel_details = details.duplicate()
	if _built:
		_refresh_selection()


func set_colony_name(colony_name: String) -> void:
	## Optional banner text (defaults to "FIRE HILL").
	_colony_name = colony_name
	if _built and _root.has_node("Sidebar/BannerMargin/BannerRow/BannerText/ColonyName"):
		var lbl: Label = _root.get_node("Sidebar/BannerMargin/BannerRow/BannerText/ColonyName")
		lbl.text = _colony_name


func _process(_delta: float) -> void:
	if not _built:
		return
	_update_clock()
	if _sim == null:
		return
	if not is_instance_valid(_sim):
		_sim = null
		return

	# --- ants snapshot (guarded) ---
	var ants: Dictionary = {}
	if "ants" in _sim:
		var raw: Variant = _sim.get("ants")
		if raw is Dictionary:
			ants = raw

	var adults: int = 0
	var task_counts: Dictionary = {}
	var larvae: int = _count_brood("larvae")
	var eggs: int = _count_brood("eggs")

	for a in ants.values():
		if "is_alive" in a:
			var alive: bool = bool(a.is_alive)
			if not alive:
				continue
		adults += 1
		if "task" in a:
			var t: int = int(a.task)
			task_counts[t] = int(task_counts.get(t, 0)) + 1

	# --- resources (no granary in sim yet -> 0 + note) ---
	var food: int = 0
	var note: String = "no granary yet"
	if "food_stored" in _sim:
		food = int(_sim.get("food_stored"))
		note = "in store"
	elif "granary" in _sim:
		var g: Variant = _sim.get("granary")
		if g is Dictionary:
			if "food" in g:
				food = int(g.get("food"))
				note = "granary"
			else:
				note = "granary empty"
		else:
			food = int(g)
			note = "granary"
	_food_value.text = str(food)
	_food_note.text = note

	# --- population ---
	_adults_value.text = str(adults)
	_larvae_value.text = str(larvae)
	_eggs_value.text = str(eggs)

	# --- tasks (rebuild rows only when the mix changes) ---
	var sig := _task_signature(task_counts)
	if sig != _task_sig:
		_task_sig = sig
		_rebuild_task_rows(task_counts)

	# --- tick readout ---
	if "tick_rate" in _sim:
		_tick_value.text = "%.1f t/s" % float(_sim.get("tick_rate"))
	if "tick_count" in _sim:
		_tick_sub.text = "tick %d" % int(_sim.get("tick_count"))


# ---------------------------------------------------------------- sidebar ---

func _build_sidebar() -> void:
	var sidebar := PanelContainer.new()
	sidebar.name = "Sidebar"
	sidebar.anchor_left = 0.0
	sidebar.anchor_top = 0.0
	sidebar.anchor_right = 0.0
	sidebar.anchor_bottom = 1.0
	sidebar.offset_left = 0.0
	sidebar.offset_top = 0.0
	sidebar.offset_right = SIDEBAR_WIDTH
	sidebar.offset_bottom = 0.0
	sidebar.add_theme_stylebox_override("panel", _panel_style())
	_root.add_child(sidebar)

	var margin := MarginContainer.new()
	margin.name = "SidebarMargin"
	for m in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(m, 8)
	margin.add_theme_constant_override("margin_top", 10)
	sidebar.add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 7)
	margin.add_child(col)

	_build_banner(col)
	col.add_child(_make_spacer(2))
	_build_resources(col)
	col.add_child(_make_spacer(2))
	_build_population(col)
	col.add_child(_make_spacer(2))
	_build_tasks(col)

	var flex := Control.new()  # pushes SELECTION to the bottom, RA2-style
	flex.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(flex)

	_build_selection(col)


func _build_banner(parent: VBoxContainer) -> void:
	var banner := PanelContainer.new()
	banner.name = "Banner"
	var sb := _block_style()
	sb.bg_color = Color(0.19, 0.13, 0.08, 0.95)
	sb.border_color = Color(ACCENT_RED.r, ACCENT_RED.g, ACCENT_RED.b, 0.55)
	banner.add_theme_stylebox_override("panel", sb)

	var bm := MarginContainer.new()
	bm.name = "BannerMargin"
	bm.add_theme_constant_override("margin_left", 10)
	bm.add_theme_constant_override("margin_right", 10)
	bm.add_theme_constant_override("margin_top", 8)
	bm.add_theme_constant_override("margin_bottom", 8)
	banner.add_child(bm)

	var row := HBoxContainer.new()
	row.name = "BannerRow"
	row.add_theme_constant_override("separation", 10)
	bm.add_child(row)

	var stripe := ColorRect.new()
	stripe.color = ACCENT_RED
	stripe.custom_minimum_size = Vector2(6, 0)
	stripe.size_flags_vertical = Control.SIZE_FILL
	row.add_child(stripe)

	var text := VBoxContainer.new()
	text.name = "BannerText"
	text.add_theme_constant_override("separation", 0)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text)

	var subtitle := Label.new()
	subtitle.text = "ANT WAR · COMMAND"
	subtitle.add_theme_font_size_override("font_size", 11)
	subtitle.add_theme_color_override("font_color", TEXT_DIM)
	text.add_child(subtitle)

	var name_lbl := Label.new()
	name_lbl.name = "ColonyName"
	name_lbl.text = _colony_name
	name_lbl.clip_text = true
	name_lbl.add_theme_font_size_override("font_size", 24)
	name_lbl.add_theme_color_override("font_color", TEXT_MAIN)
	text.add_child(name_lbl)

	parent.add_child(banner)


func _build_resources(parent: VBoxContainer) -> void:
	var vb := _make_block(parent, "RESOURCES")
	_food_value = Label.new()
	_food_value.text = "0"
	_food_value.clip_text = true
	_food_value.add_theme_font_size_override("font_size", 42)
	_food_value.add_theme_color_override("font_color", AMBER)
	vb.add_child(_food_value)
	_food_note = Label.new()
	_food_note.text = "no granary yet"
	_food_note.clip_text = true
	_food_note.add_theme_font_size_override("font_size", 12)
	_food_note.add_theme_color_override("font_color", TEXT_DIM)
	vb.add_child(_food_note)


func _build_population(parent: VBoxContainer) -> void:
	var vb := _make_block(parent, "POPULATION")
	_adults_value = _add_row(vb, "adults", "0")
	_larvae_value = _add_row(vb, "larvae", "0")
	_eggs_value = _add_row(vb, "eggs", "0")


func _build_tasks(parent: VBoxContainer) -> void:
	var vb := _make_block(parent, "TASKS")
	_tasks_box = VBoxContainer.new()
	_tasks_box.name = "TaskRows"
	_tasks_box.add_theme_constant_override("separation", 1)
	vb.add_child(_tasks_box)


func _build_selection(parent: VBoxContainer) -> void:
	var vb := _make_block(parent, "SELECTION")
	_sel_count = Label.new()
	_sel_count.text = "0 selected"
	_sel_count.clip_text = true
	_sel_count.add_theme_font_size_override("font_size", 20)
	_sel_count.add_theme_color_override("font_color", AMBER)
	vb.add_child(_sel_count)
	_sel_box = VBoxContainer.new()
	_sel_box.name = "SelRows"
	_sel_box.add_theme_constant_override("separation", 1)
	vb.add_child(_sel_box)


func _build_clock() -> void:
	var panel := PanelContainer.new()
	panel.name = "ClockPanel"
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	panel.anchor_bottom = 0.0
	panel.offset_left = -270.0
	panel.offset_right = -12.0
	panel.offset_top = 12.0
	panel.offset_bottom = 12.0  # height clamps to content
	panel.add_theme_stylebox_override("panel", _panel_style())
	_root.add_child(panel)

	var margin := MarginContainer.new()
	for m in ["margin_left", "margin_right"]:
		margin.add_theme_constant_override(m, 12)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	panel.add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	margin.add_child(row)

	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 0)
	row.add_child(left)
	var lt := Label.new()
	lt.text = "GAME TIME"
	lt.add_theme_font_size_override("font_size", 11)
	lt.add_theme_color_override("font_color", TEXT_DIM)
	left.add_child(lt)
	_clock_value = Label.new()
	_clock_value.text = "00:00"
	_clock_value.add_theme_font_size_override("font_size", 30)
	_clock_value.add_theme_color_override("font_color", AMBER)
	left.add_child(_clock_value)

	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 0)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(right)
	var rt := Label.new()
	rt.text = "TICK RATE"
	rt.add_theme_font_size_override("font_size", 11)
	rt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	rt.add_theme_color_override("font_color", TEXT_DIM)
	right.add_child(rt)
	_tick_value = Label.new()
	_tick_value.text = "-- t/s"
	_tick_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_tick_value.add_theme_font_size_override("font_size", 17)
	_tick_value.add_theme_color_override("font_color", TEXT_MAIN)
	right.add_child(_tick_value)
	_tick_sub = Label.new()
	_tick_sub.text = "tick --"
	_tick_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_tick_sub.add_theme_font_size_override("font_size", 12)
	_tick_sub.add_theme_color_override("font_color", TEXT_DIM)
	right.add_child(_tick_sub)


func _build_hint_strip() -> void:
	var panel := PanelContainer.new()
	panel.name = "HintStrip"
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -400.0
	panel.offset_right = -12.0
	panel.offset_top = -12.0
	panel.offset_bottom = -12.0  # height clamps to content
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN  # clamp grows UP, not off-screen
	var sb := _panel_style()
	sb.bg_color = Color(PANEL_BG.r, PANEL_BG.g, PANEL_BG.b, 0.55)
	panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(panel)

	var lbl := Label.new()
	lbl.text = "LMB select · RMB move · drag = box select"
	lbl.clip_text = true
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", TEXT_DIM)
	panel.add_child(lbl)


# ------------------------------------------------------------- row helpers ---

func _make_block(parent: VBoxContainer, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _block_style())
	var margin := MarginContainer.new()
	for m in ["margin_left", "margin_right"]:
		margin.add_theme_constant_override(m, 10)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 7)
	panel.add_child(margin)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	margin.add_child(vb)

	var header := Label.new()
	header.text = title
	header.clip_text = true
	header.add_theme_font_size_override("font_size", 14)
	header.add_theme_color_override("font_color", AMBER)
	vb.add_child(header)
	var stripe := ColorRect.new()
	stripe.color = ACCENT_RED
	stripe.custom_minimum_size = Vector2(34, 2)
	vb.add_child(stripe)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 3)
	vb.add_child(gap)

	parent.add_child(panel)
	return vb


func _add_row(parent: VBoxContainer, label_text: String, value_text: String) -> Label:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label_text
	# NOTE: no clip_text here — clip_text collapses min width to 0 inside an
	# HBox, so the expanding value label would squeeze the row label invisible.
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", TEXT_DIM)
	row.add_child(l)
	var v := Label.new()
	v.text = value_text
	v.clip_text = true
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_font_size_override("font_size", 17)
	v.add_theme_color_override("font_color", TEXT_MAIN)
	row.add_child(v)
	parent.add_child(row)
	return v


func _make_spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c


func _rebuild_task_rows(task_counts: Dictionary) -> void:
	for c in _tasks_box.get_children():
		_tasks_box.remove_child(c)
		c.queue_free()
	var keys: Array = task_counts.keys()
	keys.sort()
	if keys.is_empty():
		var empty := Label.new()
		empty.text = "no ants"
		empty.add_theme_font_size_override("font_size", 14)
		empty.add_theme_color_override("font_color", TEXT_DIM)
		_tasks_box.add_child(empty)
		return
	for k in keys:
		var name_str: String = String(TASK_NAMES.get(int(k), "task %d" % int(k)))
		_add_row(_tasks_box, name_str, str(int(task_counts[k])))


func _refresh_selection() -> void:
	if _sel_count == null:
		return
	_sel_count.text = "%d selected" % _sel_ids.size()
	for c in _sel_box.get_children():
		_sel_box.remove_child(c)
		c.queue_free()
	if _sel_ids.is_empty():
		var empty := Label.new()
		empty.text = "nothing selected"
		empty.add_theme_font_size_override("font_size", 14)
		empty.add_theme_color_override("font_color", TEXT_DIM)
		_sel_box.add_child(empty)
		return
	for d in _sel_details:
		var l := Label.new()
		l.text = String(d)
		l.clip_text = true
		l.add_theme_font_size_override("font_size", 14)
		l.add_theme_color_override("font_color", TEXT_MAIN)
		_sel_box.add_child(l)


# ---------------------------------------------------------------- polling ---

func _count_brood(prop: String) -> int:
	if _sim == null or not (prop in _sim):
		return 0
	var raw: Variant = _sim.get(prop)
	if raw is Array:
		return raw.size()
	if raw is Dictionary:
		return raw.size()
	if raw is int or raw is float:
		return int(raw)
	return 0


func _task_signature(task_counts: Dictionary) -> String:
	var parts: Array[String] = []
	var keys: Array = task_counts.keys()
	keys.sort()
	for k in keys:
		parts.append("%d=%d" % [int(k), int(task_counts[k])])
	return ",".join(parts)


func _update_clock() -> void:
	if _clock_start_ms == 0:
		return
	var elapsed_ms: int = Time.get_ticks_msec() - _clock_start_ms
	var secs: int = int(elapsed_ms / 1000.0)
	_clock_value.text = "%02d:%02d" % [int(secs / 60.0), secs % 60]


# ----------------------------------------------------------------- styling ---

func _panel_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL_BG
	sb.border_color = BORDER_AMBER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 2.0
	sb.content_margin_right = 2.0
	sb.content_margin_top = 2.0
	sb.content_margin_bottom = 2.0
	return sb


func _block_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = BLOCK_BG
	sb.border_color = Color(BORDER_AMBER.r, BORDER_AMBER.g, BORDER_AMBER.b, 0.55)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	# RA2 bevel feel: 2px highlight along the top edge
	sb.border_width_top = 2
	sb.border_width_bottom = 1
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.content_margin_left = 2.0
	sb.content_margin_right = 2.0
	return sb


func _set_mouse_ignore(node: Node) -> void:
	if node is Control:
		var c: Control = node
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_set_mouse_ignore(child)
