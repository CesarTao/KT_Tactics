extends RefCounted

const ROOT := "res://assets/terrain/tomb_world/"
static var _catalog := {}
static var _scenes := {}
static var _meshes := {}
static var _materials := {}


static func build(parent: Node3D, map_data: Dictionary) -> Dictionary:
	var path := str(map_data.get("tts_scene", ""))
	if path.is_empty():
		return {}
	if _catalog.is_empty():
		if not FileAccess.file_exists(ROOT+"manifest.json"):
			return {}
		var catalog = JSON.parse_string(FileAccess.get_file_as_string(ROOT+"manifest.json"))
		if not catalog is Dictionary or not catalog.has_all(["meshes","textures"]):
			return {}
		_catalog = catalog
	if not _scenes.has(path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		_scenes[path] = parsed.get("objects", []) if parsed is Dictionary else []
	var features: Dictionary = map_data.get("passage_features", {})
	var built := {}
	for spec: Dictionary in _scenes[path]:
		var id: String = spec["id"]
		var is_open := bool(features.get(id, {}).get("open", false))
		var source: Array = spec["opened" if is_open else "parts"]
		var group := Node3D.new()
		group.name = "TTS_" + id
		var guid: String = spec["opened_guid" if is_open else "guid"]
		group.set_meta("tts_guid", guid)
		for part: Dictionary in source:
			var model := _create_mesh(part, id == "floor", id.begins_with("obj_"))
			if model == null:
				group.free()
				group = null
				break
			group.add_child(model)
		if group != null:
			parent.add_child(group)
			built[id] = group
	return built


static func part_basis(part: Dictionary) -> Basis:
	var axes: Array = part["axes"]
	return Basis(_vec(axes[0]), _vec(axes[1]), _vec(axes[2]))


static func mesh_key(file: String, floor_top: bool, mirrored: bool) -> String:
	return file + ("#top" if floor_top else "") + ("#obj-x" if mirrored else "")


static func _asset(group: String, key: String) -> Resource:
	var path: String = _catalog[group].get(key,{}).get("path","")
	if path.is_empty() or not ResourceLoader.exists(ROOT+path):
		return null
	return ResourceLoader.load(ROOT+path)


static func _create_mesh(part: Dictionary, floor_top: bool, marker: bool) -> MeshInstance3D:
	var basis := part_basis(part)
	# Fold the board-coordinate reflection into the OBJ conversion. Rendering a
	# negative instance basis would reverse the visible face and its lighting.
	var preserve_obj_x := basis.determinant() < 0.0
	if preserve_obj_x:
		basis.x = -basis.x
	var key := mesh_key(part.mesh,floor_top,preserve_obj_x)
	if not _meshes.has(key):
		var mesh := _asset("meshes",key) as ArrayMesh
		if mesh == null or mesh.get_surface_count() == 0:
			return null
		_meshes[key] = mesh
	var texture_path: String = part.texture
	if not _materials.has(texture_path):
		var picture := _asset("textures",texture_path) as Texture2D
		if picture == null:
			return null
		var material := StandardMaterial3D.new()
		material.albedo_texture = picture
		material.roughness = 0.85
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		if _catalog.textures[texture_path].alpha:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		_materials[texture_path] = material
	var model := MeshInstance3D.new()
	model.mesh = _meshes[key]
	model.material_override = _materials[texture_path]
	model.transform = Transform3D(basis, _vec(part["origin"]))
	if floor_top or marker:
		model.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return model


static func _vec(values: Array) -> Vector3:
	return Vector3(values[0], values[1], values[2])
