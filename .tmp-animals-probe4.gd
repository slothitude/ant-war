extends SceneTree

func _initialize() -> void:
	var path := "res://assets/animals/EverythingLibrary_Animals_001.fbx"
	var doc = ClassDB.instantiate("FBXDocument")
	var state = ClassDB.instantiate("FBXState")
	var err = doc.append_from_file(path, state, 0)
	print("append_from_file err: ", err)
	if err != OK:
		quit(0)
		return
	var scene = doc.generate_scene(state)
	print("scene type: ", scene.get_class() if scene != null else "null")
	var root: Node3D = scene
	print("ROOT: ", root.name, " children: ", root.get_child_count())
	var count := 0
	for child in root.get_children():
		if count >= 40:
			print("... truncated at 40 children")
			break
		var extra := ""
		if child is Node3D:
			var c3: Node3D = child
			extra = " pos=(%.1f,%.1f,%.1f)" % [c3.position.x, c3.position.y, c3.position.z]
		print("CHILD[%d]: %s [%s]%s" % [count, child.name, child.get_class(), extra])
		count += 1
	# second level for first child (creature groups)
	if root.get_child_count() > 0:
		var g = root.get_child(0)
		print("GROUP[0] %s children: %d" % [g.name, g.get_child_count()])
		for c in g.get_children():
			print("  SUB: %s [%s]" % [c.name, c.get_class()])
	var mis: Array = root.find_children("*", "MeshInstance3D", true, false)
	print("MeshInstance3D count: ", mis.size())
	var mi_count := 0
	for mi in mis:
		var m: MeshInstance3D = mi
		if m.mesh == null: continue
		var aabb: AABB = m.mesh.get_aabb()
		var nm: String = m.mesh.resource_name if m.mesh.resource_name != "" else str(m.name)
		var par: String = str(m.get_parent().name) if m.get_parent() != null else "?"
		# global aabb too
		var g := m.global_transform * aabb
		print("MESH[%d]: mesh=%s parent=%s local=(%.2f, %.2f, %.2f) world=(%.2f, %.2f, %.2f)" % [mi_count, nm, par, aabb.size.x, aabb.size.y, aabb.size.z, g.size.x, g.size.y, g.size.z])
		mi_count += 1
		if mi_count >= 60:
			print("... meshes truncated at 60 of ", mis.size())
			break
	print("TOTAL meshes with data: ", mi_count)
	quit(0)
