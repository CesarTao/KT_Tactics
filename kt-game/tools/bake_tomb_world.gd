extends SceneTree
## Maintenance only. Run with -- <absolute path to the TTS Mods directory>.
const Obj := preload("res://src/board/kt_tts_obj.gd")
const Visuals := preload("res://src/board/kt_tts_map_visuals.gd")
const ROOT := "res://assets/terrain/tomb_world/"
var catalog := {"meshes":{}, "textures":{}, "source":"TTS Workshop 3573927734"}
var cache: String


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]):
		push_error("Pass the absolute Mods directory after --")
		quit(1)
		return
	cache = args[0]
	for folder in ["meshes","textures"]:
		if DirAccess.make_dir_recursive_absolute(ROOT+folder) != OK:
			quit(1)
			return
	var scenes := 0
	for file in DirAccess.get_files_at("res://data/maps"):
		if not file.begins_with("tomb_world_") or not file.ends_with("_scene.json"):
			continue
		scenes += 1
		var scene = JSON.parse_string(FileAccess.get_file_as_string("res://data/maps/"+file))
		if not scene is Dictionary or not scene.get("objects") is Array:
			push_error(file)
			quit(1)
			return
		for spec: Dictionary in scene.objects:
			for state in ["parts","opened"]:
				for part: Dictionary in spec.get(state,[]):
					if not _bake(part,spec.id=="floor"):
						push_error("Could not bake %s / %s / %s" % [file,spec.id,state])
						quit(1)
						return
	if scenes == 0 or catalog.meshes.is_empty() or catalog.textures.is_empty():
		quit(1)
		return
	var output := FileAccess.open(ROOT+"manifest.json",FileAccess.WRITE)
	if output == null:
		quit(1)
		return
	output.store_line(JSON.stringify(catalog,"  ",true))
	output.close()
	print("Scenes %d, meshes %d, textures %d" % [scenes,catalog.meshes.size(),catalog.textures.size()])
	quit()


func _bake(part: Dictionary, floor_top: bool) -> bool:
	var mirrored := Visuals.part_basis(part).determinant() < 0.0
	var key := Visuals.mesh_key(part.mesh,floor_top,mirrored)
	if part.mesh.get_file() != part.mesh or part.texture.get_file() != part.texture:
		return false
	if not catalog.meshes.has(key):
		var path := cache.path_join("Models").path_join(part.mesh)
		var mesh := Obj.load_obj(path,floor_top,mirrored)
		if mesh == null or mesh.get_surface_count() == 0:
			return false
		if not _store_mesh(mesh,path,key):
			return false
	if not catalog.textures.has(part.texture):
		var path := cache.path_join("Images").path_join(part.texture)
		var image := Image.load_from_file(path)
		if image == null or image.is_empty():
			return false
		var digest := FileAccess.get_sha256(path)
		var local := "textures/"+digest.left(20)+"."+path.get_extension()
		if DirAccess.copy_absolute(path,ROOT+local) != OK:
			return false
		var settings := ConfigFile.new()
		var config := ROOT+local+".import"
		if FileAccess.file_exists(config):
			settings.load(config)
		settings.set_value("remap","importer","texture")
		settings.set_value("params","compress/mode",0)
		settings.set_value("params","process/fix_alpha_border",false)
		settings.set_value("params","mipmaps/generate",true)
		settings.set_value("params","detect_3d/compress_to",0)
		if settings.save(config) != OK:
			return false
		catalog.textures[part.texture] = {"path":local,"source_sha256":digest,
			"alpha":image.detect_alpha() != Image.ALPHA_NONE}
	return true


func _store_mesh(mesh: ArrayMesh, source: String, key: String) -> bool:
	var digest := FileAccess.get_sha256(source)
	var suffix := key.substr(source.get_file().length()).replace("#","_")
	var path := "meshes/"+digest.left(20)+suffix+".res"
	if ResourceSaver.save(mesh,ROOT+path,ResourceSaver.FLAG_COMPRESS) != OK:
		return false
	catalog.meshes[key] = {"path":path,"source_sha256":digest,"source":source.get_file()}
	return true
