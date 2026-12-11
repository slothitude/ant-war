extends SceneTree

## Probe: palette creature materials + AABBs in the animals FBX.

const PALETTE := ["FireAnt", "BlackAnt", "StagBeetle", "Ladybug", "Snail",
	"BlackWidow", "EmperorScorpion", "Grasshopper", "GreenFrog", "Gecko",
	"Mouse", "Centipede"]


func _xform_aabb(t: Transform3D, a: AABB) -> AABB:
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


func _aabb_of(node: Node3D, xform: Transform3D) -> AABB:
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


func _initialize() -> void:
	var path := "res://assets/animals/EverythingLibrary_Animals_001.fbx"
	var doc = ClassDB.instantiate("FBXDocument")
	var state = ClassDB.instantiate("FBXState")
	var err = doc.append_from_file(path, state, 0)
	print("append err: ", err)
	if err != OK:
		quit(1)
		return
	var scene: Node3D = doc.generate_scene(state)
	var root: Node3D = scene.get_child(0)
	print("root: ", root.name, " children: ", root.get_child_count())
	for pname in PALETTE:
		var n := root.find_child(pname, true, false)
		if n == null:
			print("MISS: ", pname)
			continue
		var c := n as Node3D
		var aabb := _aabb_of(c, Transform3D.IDENTITY)
		var meshes: Array = c.find_children("*", "MeshInstance3D", true, false)
		print("HIT %s: self_xform_scale=%s meshes=%d aabb pos=%s size=%s" % [
			pname, str(c.scale), meshes.size(), str(aabb.position), str(aabb.size)])
		var seen := {}
		for mi in meshes:
			var m3 := mi as MeshInstance3D
			if m3.mesh == null:
				continue
			for s in range(m3.mesh.get_surface_count()):
				var mat := m3.get_active_material(s)
				var key := "?"
				var desc := "null"
				if mat != null:
					var sm := mat as StandardMaterial3D
					key = str(mat.get_instance_id()) + ":" + mat.resource_name
					if not seen.has(key):
						if sm != null:
							desc = "albedo=%s albedo_tex=%s name='%s'" % [
								str(sm.albedo_color),
								"yes" if sm.albedo_texture != null else "no",
								sm.resource_name]
						else:
							desc = "type=" + mat.get_class()
						seen[key] = desc
		for k in seen:
			print("   MAT ", k, " -> ", seen[k])
	quit(0)
