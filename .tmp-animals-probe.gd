extends SceneTree

func _initialize() -> void:
	var path := "res://assets/animals/EverythingLibrary_Animals_001.fbx"
	print("PROBE: attempting load(", path, ")")
	var res = load(path)
	if res == null:
		print("PROBE-RESULT: load() returned null — no loader for FBX in this build")
		# sanity: try a gltf for comparison
		var g := "res://assets/kenney/nature-kit/gltf/TreeDead_1.gltf"
		var dir := DirAccess.open("res://assets")
		if dir == null:
			print("PROBE: no res://assets dir")
		quit(0)
		return
	print("PROBE-RESULT: got ", res.get_class())
	if res is PackedScene:
		var root: Node = res.instantiate()
		print("ROOT: ", root.name, " (", root.get_class(), ") children: ", root.get_child_count())
		var count := 0
		for child in root.get_children():
			if count >= 40:
				print("... (truncated at 40)")
				break
			print("CHILD[%d]: %s [%s]" % [count, child.name, child.get_class()])
			count += 1
		var mi_count := 0
		var mis: Array = root.find_children("*", "MeshInstance3D", true, false)
		for mi in mis:
			var m: MeshInstance3D = mi
			if m.mesh == null:
				continue
			var aabb: AABB = m.mesh.get_aabb()
			print("MESH[%d]: %s size=(%.2f, %.2f, %.2f)" % [mi_count, m.mesh.resource_name if m.mesh.resource_name != "" else m.name, aabb.size.x, aabb.size.y, aabb.size.z])
			mi_count += 1
			if mi_count >= 60:
				print("... (meshes truncated at 60)")
				break
		print("TOTAL MeshInstance3D with mesh: ", mi_count)
	quit(0)
