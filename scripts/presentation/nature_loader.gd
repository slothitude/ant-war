class_name NatureLoader
extends Object
## Nature-asset loader — loads the packs through the standard import
## pipeline: load() is pck-safe in exports and in dev (as long as the
## project was imported first — the gate flow's `--headless --import`
## step). The original GLTFDocument + globalize_path loader bypassed the
## pck and silently missed every prop in exports — named past bug class.
## Each file instantiates once, the
## generated scene is cached as a template, and spawns deep-duplicate it.
##
## Spawns are size-normalized: every category passes a target height and the
## template is uniformly scaled so its AABB height matches (packs disagree
## about units — KayKit bushes are 0.27 m, MegaKit trees are 7 m).
##
## XIII look: every surface is toon-banded (StandardMaterial3D
## DIFFUSE_MODE_TOON, textures preserved) and every mesh gets an inverted-
## hull outline twin (xiii_outline.gdshader) — applied to the TEMPLATE once
## so all duplicates inherit.

static var _templates := {}

# OUTLINE LAW (owner 12-13: "the outline seems too thin"): ink is measured
# in WORLD metres and re-widened per spawn — template widths live in asset
# units, and spawn() rescales instances (a 65 m-native tree squeezed to
# 12 m carried its ink down to a hair — named past bug).
const OUTLINE_WORLD_WIDTH := 0.04   # owner-tuned: 0.1 too thick, hair too thin

const MEGAKIT := "res://assets/megakit/glTF/"
const KAYKIT := "res://assets/kaykit/KayKit_Forest_Nature_Pack_1.0_FREE/Assets/gltf/"


static func _xform_aabb(t: Transform3D, a: AABB) -> AABB:
	var corners := PackedVector3Array()
	for i in 8:
		var c := a.position
		if i & 1: c.x += a.size.x
		if i & 2: c.y += a.size.y
		if i & 4: c.z += a.size.z
		corners.append(t * c)
	var out := AABB(corners[0], Vector3.ZERO)
	for c in corners:
		out = out.expand(c)
	return out


static func _aabb_of(node: Node3D, xform: Transform3D) -> AABB:
	var result := AABB(Vector3.INF, Vector3.ZERO)
	if node is MeshInstance3D:
		result = _xform_aabb(xform * node.transform, node.get_aabb())
	for c in node.get_children():
		if c is Node3D:
			var sub := _aabb_of(c, xform * node.transform)
			if sub.size != Vector3.ZERO:
				result = result if result.size != Vector3.ZERO else sub
				result = result.merge(sub)
	return result


static func template(path: String, soft_toon: bool = false) -> Node3D:
	var cache_key := path if not soft_toon else path + "?soft"
	if _templates.has(cache_key):
		return _templates[cache_key]
	# Import-pipeline load (pck-safe in exports; raw-file GLTFDocument parsing
	# needed globalize_path, which bypasses the pck — named past bug class).
	var packed: PackedScene = load(path)
	if packed == null:
		push_error("NatureLoader: cannot load " + path)
		return null
	var scene := packed.instantiate()
	if scene == null or not (scene is Node3D):
		push_error("NatureLoader: not a 3D scene: " + path)
		return null
	var aabb := _aabb_of(scene, Transform3D.IDENTITY)
	scene.set_meta("aabb", aabb)
	_ensure_collider(scene)
	# Outline width scales with the asset's own units (KayKit ~0.3m models
	# vs MegaKit ~7m trees) so the line weight reads the same on screen.
	var dim: float = maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z))
	_xiii_pass(scene, clampf(dim * 0.02, 0.004, 0.25), soft_toon)
	_templates[cache_key] = scene
	return scene


static var _outline_shader: Shader


## XIII toon banding on a StandardMaterial3D (keeps textures/colors).
## soft=true = FOLIAGE mode (owner 12-13: "the trees look bad, lots of
## gray"): no hard toon band (the dark band read as slate on big
## canopies), per-pixel shading with a warm brightness lift instead —
## the ink outline still carries the XIII read.
static func toonify(mat: Material, soft: bool = false) -> void:
	var sm := mat as StandardMaterial3D
	if sm == null:
		return
	if not soft:
		sm.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	sm.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	sm.rim_enabled = true
	sm.rim = 0.22
	sm.rim_tint = 0.5
	if soft:
		sm.albedo_color = sm.albedo_color * Color(1.14, 1.16, 1.05)


## Add an inverted-hull outline twin under a mesh (same mesh, black shell).
static func add_outline(mi: MeshInstance3D, width: float) -> void:
	if mi.mesh == null:
		return
	if _outline_shader == null:
		_outline_shader = load(
			"res://scripts/presentation/xiii_outline.gdshader")
	var twin := MeshInstance3D.new()
	twin.name = "Outline"
	twin.mesh = mi.mesh
	twin.material_override = ShaderMaterial.new()
	twin.material_override.shader = _outline_shader
	twin.material_override.set_shader_parameter("width", width)
	twin.transform = Transform3D.IDENTITY
	mi.add_child(twin)


## Toon + outline every mesh under the template root.
static func _xiii_pass(root: Node3D, width: float,
		soft_toon: bool = false) -> void:
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node
		if mi.mesh == null:
			continue
		for s in range(mi.mesh.get_surface_count()):
			var m: Material = mi.get_active_material(s)
			if m != null:
				toonify(m, soft_toon)
				mi.set_surface_override_material(s, m)
		add_outline(mi, width)


## Transform of `node` relative to `ancestor` (both Node3D, ancestor in chain).
static func _rel_xform(ancestor: Node3D, node: Node3D) -> Transform3D:
	var t := node.transform
	var cur: Node3D = node.get_parent_node_3d()
	while cur != null and cur != ancestor:
		t = cur.transform * t
		cur = cur.get_parent_node_3d()
	return t


## Build a StaticBody3D + trimesh collision for every mesh under the template
## (done once; all later duplicates inherit it).
static func _ensure_collider(tmpl: Node3D) -> void:
	if tmpl.has_meta("collider"):
		return
	var body := StaticBody3D.new()
	body.name = "EnvBody"
	for node in tmpl.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node
		if mi.mesh == null:
			continue
		var shape := mi.mesh.create_trimesh_shape()
		if shape == null:
			continue
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.transform = _rel_xform(tmpl, mi)
		body.add_child(cs)
	tmpl.add_child(body)
	tmpl.set_meta("collider", true)


## Spawn a duplicate of the asset scaled so its height (Y extent) equals
## target_h metres. Returns the instanced root, already parented.
static func spawn(parent: Node3D, path: String, pos: Vector3, target_h: float,
		yaw_deg: float = -1.0, uniform := true, soft_toon: bool = false) -> Node3D:
	var tmpl := template(path, soft_toon)
	if tmpl == null:
		return null
	var inst: Node3D = tmpl.duplicate()
	var aabb: AABB = tmpl.get_meta("aabb")
	var s: float = (target_h / max(aabb.size.y, 0.0001)) if uniform else 1.0
	inst.scale = Vector3.ONE * s
	# Re-widen the ink to the world law: the template's widths are in asset
	# units and instance scaling multiplies them visually, so divide out the
	# spawn scale — every prop reads the same bold line on screen.
	for twin in inst.find_children("Outline", "MeshInstance3D", true, false):
		if twin.material_override is ShaderMaterial:
			twin.material_override.set_shader_parameter(
				"width", OUTLINE_WORLD_WIDTH / s)
	# Sit on the ground: lift so the model's AABB bottom (its min-y corner,
	# whatever convention the pack used) lands exactly on pos.y.
	inst.position = pos + Vector3(0, -aabb.position.y * s, 0)
	inst.rotation.y = deg_to_rad(yaw_deg if yaw_deg >= 0.0 else randf() * 360.0)
	parent.add_child(inst)
	return inst
