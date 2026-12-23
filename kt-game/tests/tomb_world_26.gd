extends "res://tests/tomb_world_02.gd"


func _run() -> void:
	_check(KTData.selectable_map_ids(2025).size() == 12 and KTData.selectable_map_ids(2026).size() == 6, "Season pools")
	for id in KTData.TOMB_WORLD_26_IDS:
		var main: MainGame = MAIN.instantiate()
		root.add_child(main)
		await process_frame
		main._sel_mode = "hotseat"
		main._sel_map_id = id
		main._title_overlay.hide()
		main._start_new_battle()
		var engine := main.engine
		engine.auto_deploy_all()
		main._killzone.sync_visual_positions(true)
		var board: Dictionary = engine.state["map"]
		_check(board["id"] == id and engine.state["phase"] == "INITIATIVE", id + " auto deployment")
		var features: Dictionary = board["passage_features"]
		var hatches := features.values().filter(func(f): return f["kind"] == "hatch")
		_check(hatches.size() == 6 and features.size() == (9 if id.ends_with("01") else 10), id + " passage count")
		var visuals := main._killzone._static_map_root.get_children().filter(func(node): return node.has_meta("tts_guid"))
		var scene: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(board["tts_scene"]))
		_check(visuals.size() == scene["objects"].size(), id + " textured assemblies")
		for pad: Dictionary in board["teleport_pads"].values():
			var visual := main._killzone._static_map_root.get_node_or_null("TTS_" + pad["id"])
			_check(visual != null and _pad_matches(main._killzone, visual, pad), id + " pad alignment")
		var op: Dictionary = engine.state["operatives"][0]
		var uid: String = op["uid"]
		engine.state["phase"] = "FIREFIGHT"
		engine.state["turn_side"] = op["side"]
		engine.activate_operative(uid, "engage")
		for other in engine.state["operatives"]:
			if other["uid"] != uid:
				other["deployed"] = false
		for gate: String in features:
			_check_passage(main, uid, gate, not visuals.is_empty())
		_check_teleport(main, uid)
		main.queue_free()
		await process_frame
	print("Tomb World 2026: %d failed" % failures)
	quit(1 if failures else 0)
