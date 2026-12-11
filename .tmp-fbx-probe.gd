extends SceneTree
# probe: GLTFDocument runtime loading (no .import needed)

func _initialize() -> void:
	var paths = [
		"res://assets/megakit/glTF/CommonTree_1.gltf",
		"res://assets/megakit/glTF/Mushroom_Common.gltf",
		"res://assets/kaykit/KayKit_Forest_Nature_Pack_1.0_FREE/Assets/gltf/Bush_1_A_Color1.gltf",
	]
	for p in paths:
		var state := GLTFState.new()
		var doc := GLTFDocument.new()
		var err := doc.append_from_file(ProjectSettings.globalize_path(p), state)
		if err != OK:
			print("PROBE FAIL(", err, "): ", p)
			continue
		var scene: Node = doc.generate_scene(state)
		var aabb := AABB(Vector3(INF, INF, INF), Vector3(-INF, -INF, -INF))
		var meshes := 0
		for node in scene.find_children("*", "MeshInstance3D", true, false):
			meshes += 1
			var a: AABB = node.get_aabb()
			a.position = node.global_transform * a.position
			aabb = aabb.merge(a)
		print("PROBE OK: %s | meshes=%d | aabb=%s | children=%d" % [
			p.get_file(), meshes, aabb.size, scene.get_child_count()])
	quit(0)
