class_name FaunaField
extends Node3D
## FAUNA FIELD — static creature props scattered across the battlefield.
##
## Sources the EverythingLibrary animals FBX at runtime (FBXDocument, same
## proven path as .tmp-animals-probe4.gd), extracts ONE template node per
## palette species, toonifies it (NatureLoader style) and deep-scatters a
## fixed count of instances over the play field, feet planted on whatever
## height provider is injected via setup().
##
## Scale law: the pack's per-creature units are wildly inconsistent (a
## BlackAnt is ~1.0 units, a Gecko ~8.9), so every template is normalized
## per species: uniform scale chosen so the template AABB's largest
## dimension equals the species' target size in metres. These are BIG
## drama props — an in-game ant body is ~1.6 m.
##
## Colour law: the FBX materials are placeholders (one shared red
## Mat_Standard) — the real per-creature colour lives in the meshes'
## VERTEX COLORS. So every surface gets a shared toon material with
## vertex_color_use_as_albedo, plus an inverted-hull ink outline
## (NatureLoader.add_outline) sized off each species' own units.

const FBX_PATH := "res://assets/animals/EverythingLibrary_Animals_001.fbx"

## species -> target size (metres) for the AABB's largest dimension.
const TARGET_SIZE := {
	"FireAnt": 2.5,
	"BlackAnt": 2.5,
	"StagBeetle": 3.0,
	"Ladybug": 1.5,
	"Snail": 1.5,
	"BlackWidow": 2.0,
	"EmperorScorpion": 3.0,
	"Grasshopper": 3.5,
	"GreenFrog": 2.5,
	"Gecko": 2.5,
	"Mouse": 2.5,
	"Centipede": 4.0,
}

const COUNT := 30            # instances scattered per field
const BOUNDS_X := 38.0       # x in [-BOUNDS_X, +BOUNDS_X]
const Z_MIN := -8.0
const Z_MAX := 120.0
const MIN_SPACING := 7.0     # metres between instance anchors
const SCALE_JITTER := 0.1    # +/-10% per-instance size variation
const OUTLINE_RATIO := 0.02  # ink width = ratio of species' largest dim

## Static cache: species name -> template Node3D (deep node copy from the
## FBX scene, recentered, toonified, outlined). Built once per process;
## the big FBX scene is FREED after extraction (meshes/materials survive —
## they are refcounted resources the templates still reference).
static var _templates: Dictionary = {}
static var _vc_mat: StandardMaterial3D

var _height_fn: Callable


## Build the field. height_fn must take (x: float, z: float) -> float
## (world terrain height, e.g. WorldController.get_height_at).
func setup(height_fn: Callable, rng_seed: int) -> void:
	_height_fn = height_fn
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var templates := _build_templates()
	var names: Array = templates.keys()
	names.sort()
	if names.is_empty():
		push_error("FaunaField: no palette species resolved from " + FBX_PATH)
		return

	# deterministic round-robin over species, shuffled by the seeded rng
	var order: Array = []
	for i in range(COUNT):
		order.append(i % names.size())
	for i in range(order.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = order[i]
		order[i] = order[j]
		order[j] = tmp

	var placed: Array = []  # Vector3 anchors already used
	for k in range(COUNT):
		var species: String = names[order[k]]
		var tmpl: Node3D = templates[species]
		var maxdim: float = tmpl.get_meta("maxdim")
		var target: float = TARGET_SIZE[species]
		var pos := Vector3.ZERO
		for attempt in range(12):
			pos = Vector3(rng.randf_range(-BOUNDS_X, BOUNDS_X), 0.0,
				rng.randf_range(Z_MIN, Z_MAX))
			var clear := true
			for p in placed:
				if Vector2(pos.x - p.x, pos.z - p.z).length() < MIN_SPACING:
					clear = false
					break
			if clear:
				break
		placed.append(pos)
		var y := 0.0
		if _height_fn.is_valid():
			y = _height_fn.call(pos.x, pos.z)
		var s: float = (target / maxdim) \
			* rng.randf_range(1.0 - SCALE_JITTER, 1.0 + SCALE_JITTER)
		var inst: Node3D = tmpl.duplicate()
		inst.scale = Vector3.ONE * s
		inst.position = Vector3(pos.x, y, pos.z)
		inst.rotation.y = rng.randf_range(0.0, TAU)
		inst.set_meta("species", species)
		inst.set_meta("scale", s)
		add_child(inst)
	print("FAUNA FIELD — scattered %d instances over x[%.0f, %.0f] z[%.0f, %.0f]" % [
		COUNT, -BOUNDS_X, BOUNDS_X, Z_MIN, Z_MAX])


## Instances currently in the field (each carries meta "species"/"scale").
func get_instances() -> Array:
	var out: Array = []
	for c in get_children():
		if c is Node3D and c.has_meta("species"):
			out.append(c)
	return out


# ---------------------------------------------------------- templates ----

static func _build_templates() -> Dictionary:
	if not _templates.is_empty():
		return _templates
	var doc = ClassDB.instantiate("FBXDocument")
	var state = ClassDB.instantiate("FBXState")
	# FileAccess bytes + append_from_buffer: pck-aware in exports. The raw
	# FBX ships via importer=keep (assets/animals/*.fbx.import) — file-path
	# loaders bypass the pck in exports (named past bug class).
	var bytes := FileAccess.get_file_as_bytes(FBX_PATH)
	var err: int = doc.append_from_buffer(bytes, FBX_PATH, state, 0)
	if err != OK:
		push_error("FaunaField: FBX append_from_file failed err=" + str(err))
		return _templates
	var scene: Node3D = doc.generate_scene(state)
	if scene == null or scene.get_child_count() == 0:
		push_error("FaunaField: FBX generated an empty scene")
		if scene != null:
			scene.free()
		return _templates
	var root: Node3D = scene.get_child(0)  # "ANIMALS" library root
	var missed: Array = []
	for species in TARGET_SIZE:
		var src := root.find_child(species, true, false)
		if src == null or not (src is Node3D):
			missed.append(species)
			continue
		_templates[species] = _make_template(species, src as Node3D)
	if missed.size() > 0:
		print("FAUNA FIELD — palette misses (skipped): ", ", ".join(missed))
	print("FAUNA FIELD — %d/%d species resolved from FBX" % [
		_templates.size(), TARGET_SIZE.size()])
	for species in _templates:
		var tmpl: Node3D = _templates[species]
		var maxdim: float = tmpl.get_meta("maxdim")
		var target: float = TARGET_SIZE[species]
		print("  %s  pack_maxdim=%.3f -> target %.1f m  (scale %.4f)" % [
			species.rpad(16), maxdim, target, target / maxdim])
	# The big scene is dropped: templates are deep node copies, and the
	# meshes/materials they reference are refcounted and stay alive.
	scene.free()
	return _templates


## One species template: deep copy of the creature node, root transform
## reset (the pack bakes odd scales/offsets on creature roots), recentred
## so it spin-pivots on its own middle with its feet at y=0, toonified and
## outlined once for all future duplicates.
static func _make_template(species: String, src: Node3D) -> Node3D:
	var dupe: Node3D = src.duplicate()
	dupe.transform = Transform3D.IDENTITY
	var tmpl := Node3D.new()
	tmpl.name = species
	tmpl.add_child(dupe)
	var aabb := NatureLoader._aabb_of(dupe, Transform3D.IDENTITY)
	var maxdim: float = maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z))
	dupe.position = Vector3(-aabb.get_center().x, -aabb.position.y,
		-aabb.get_center().z)
	tmpl.set_meta("aabb", AABB(
		Vector3(-aabb.size.x * 0.5, 0.0, -aabb.size.z * 0.5), aabb.size))
	tmpl.set_meta("maxdim", maxdim)

	# collect meshes FIRST (outlines add twins we must not double-process)
	var meshes: Array = []
	if dupe is MeshInstance3D:
		meshes.append(dupe)   # e.g. GreenFrog's root IS the mesh
	for m in dupe.find_children("*", "MeshInstance3D", true, false):
		meshes.append(m)
	var mat := _vc_toon_mat()
	var width := clampf(maxdim * OUTLINE_RATIO, 0.004, 0.25)
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var orig := mi.get_active_material(s)
			if orig != null:
				NatureLoader.toonify(orig)  # keep any real materials toon too
		mi.material_override = mat  # vertex colours are the real palette
		NatureLoader.add_outline(mi, width)
	return tmpl


## Shared toon material for all species: the pack's colour is per-vertex.
static func _vc_toon_mat() -> StandardMaterial3D:
	if _vc_mat == null:
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.roughness = 0.85
		m.metallic = 0.0
		NatureLoader.toonify(m)
		_vc_mat = m
	return _vc_mat
