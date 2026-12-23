extends SceneTree
## Exercise the same scene assembly path as KillzoneView, without a TTS installation.
const Visuals := preload("res://src/board/kt_tts_map_visuals.gd")
var failures := 0
var count := 0


func _initialize() -> void:
	for id in KTData.TOMB_WORLD_MAP_IDS + KTData.TOMB_WORLD_26_IDS:
		var board := KTData.load_map(id)
		var path: String = board.get("tts_scene","")
		if path.is_empty() or not FileAccess.file_exists(path):
			_fail("No scene for "+id)
			continue
		var scene = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not scene is Dictionary or scene.get("objects",[]).is_empty():
			_fail("Invalid scene "+path)
			continue
		for opened in [false,true]:
			for feature in board.passage_features.values():
				feature.open = opened
			var root_node := Node3D.new()
			var groups := Visuals.build(root_node,board)
			for spec in scene.objects:
				var node = groups.get(spec.id)
				var alternate: bool = opened and spec.has("opened")
				var parts: Array = spec.opened if alternate else spec.parts
				var guid: String = spec.opened_guid if alternate else spec.guid
				if node == null or node.get_meta("tts_guid") != guid or node.get_child_count() != parts.size():
					_fail("%s / %s / open=%s" % [id,spec.id,opened])
					continue
				for child: MeshInstance3D in node.get_children():
					var material := child.material_override as StandardMaterial3D
					if child.mesh == null or child.mesh.get_surface_count() == 0 or material == null or material.albedo_texture == null:
						_fail("Missing mesh or texture for "+spec.id)
				count += 1
			root_node.free()
	if Visuals._meshes.size() != 32 or Visuals._materials.size() != 29:
		_fail("Expected 32 meshes and 29 materials")
	print("Tomb World assets: %d groups, %d failed" % [count,failures])
	quit(int(failures > 0))


func _fail(message: String) -> void:
	failures += 1
	push_error(message)
