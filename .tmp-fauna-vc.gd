extends SceneTree

## Probe 2: does the animals FBX carry vertex colors? Which node type is
## each creature root? Surface format flags for the palette creatures.

const PALETTE := ["FireAnt", "BlackAnt", "StagBeetle", "Ladybug", "Snail",
	"BlackWidow", "EmperorScorpion", "Grasshopper", "GreenFrog", "Gecko",
	"Mouse", "Centipede"]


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
	for pname in PALETTE:
		var n := root.find_child(pname, true, false)
		if n == null:
			print("MISS: ", pname)
			continue
		var c := n as Node3D
		var mis: Array = c.find_children("*", "MeshInstance3D", true, false)
		var self_mi := c is MeshInstance3D
		var list: Array = []
		if self_mi:
			list.append(c)
		for m in mis:
			list.append(m)
		var vcol := 0
		var vcol_no := 0
		var snorm := 0
		var tang := 0
		var verts := 0
		var sample := {}
		for m in list:
			var mi := m as MeshInstance3D
			if mi.mesh == null or not (mi.mesh is ArrayMesh):
				continue
			var am := mi.mesh as ArrayMesh
			for s in range(am.get_surface_count()):
				var arr := am.surface_get_arrays(s)
				var colors = arr[Mesh.ARRAY_COLOR]
				verts += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
				if colors != null and (colors as PackedColorArray).size() > 0:
					vcol += 1
					if sample.size() < 4:
						sample[str(mi.name) + "/" + str(s)] = str(colors[0]) + " .. " + str(colors[(colors as PackedColorArray).size() / 2])
				else:
					vcol_no += 1
				var fmt := am.surface_get_format(s)
				if fmt & Mesh.ARRAY_FORMAT_NORMAL: snorm += 1
				if fmt & Mesh.ARRAY_FORMAT_TANGENT: tang += 1
		print("%s: self_is_mesh=%s meshes=%d verts=%d vcol_surfaces=%d novcol=%d normals=%d tangents=%d %s" % [
			pname, str(self_mi), list.size(), verts, vcol, vcol_no, snorm, tang, str(sample)])
	quit(0)
