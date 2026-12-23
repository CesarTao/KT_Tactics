extends RefCounted


static func load_obj(path: String, floor_top_only := false, preserve_obj_x := false) -> ArrayMesh:
	if not FileAccess.file_exists(path):
		return null
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var faces: Array[PackedStringArray] = []
	var stream := FileAccess.open(path, FileAccess.READ)
	var x_sign := 1.0 if preserve_obj_x else -1.0
	while not stream.eof_reached():
		var fields := stream.get_line().strip_edges().replace("\t", " ").split(" ", false)
		if fields.size() < 3:
			continue
		match fields[0]:
			"v", "vn":
				if fields.size() < 4:
					continue
				var coords := Vector3(x_sign * float(fields[1]), float(fields[2]), float(fields[3]))
				if fields[0] == "v":
					vertices.append(coords)
				else:
					normals.append(coords.normalized())
			"vt":
				uv.append(Vector2(float(fields[1]), 1.0 - float(fields[2])))
			"f":
				faces.append(fields.slice(1))
	if vertices.is_empty() or faces.is_empty():
		return null
	var top := -INF
	if floor_top_only:
		for vertex in vertices:
			top = maxf(top, vertex.y)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for face in faces:
		if floor_top_only:
			var is_top := true
			for token in face:
				var vertex := vertices[_index(token.get_slice("/", 0), vertices.size())]
				if vertex.y < top - 0.0001:
					is_top = false
					break
			if not is_top:
				continue
		for i in range(1, face.size() - 1):
			# Godot uses clockwise winding. When retaining OBJ handedness, reverse each triangle.
			var triangle := [face[0], face[i + 1], face[i]] if preserve_obj_x else [face[0], face[i], face[i + 1]]
			for item in triangle:
				var data: PackedStringArray = item.split("/")
				if data.size() > 1 and not data[1].is_empty():
					surface.set_uv(uv[_index(data[1], uv.size())])
				if data.size() > 2 and not data[2].is_empty():
					surface.set_normal(normals[_index(data[2], normals.size())])
				surface.add_vertex(vertices[_index(data[0], vertices.size())])
	if normals.is_empty():
		surface.generate_normals()
	surface.index()
	return surface.commit()


static func _index(value: String, count: int) -> int:
	var raw := int(value)
	return raw - 1 if raw > 0 else count + raw
