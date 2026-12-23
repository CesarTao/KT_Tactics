extends SceneTree
## Compare the complete ordered candidate lists, including risk, rolls and replies.
const Planner := preload("res://src/core/kt_ai_tactical_planner.gd")
# The raw signatures are printed for before/after comparisons on the same
# Godot build. Cross-build verification compares all modes within this run.
const CachePath := "res://src/core/kt_ai_response_cache.gd"

func _initialize() -> void:
	var errors := 0
	for i in 3:
		var e := KTEngine.new(7)
		var dw := "B" if i else "A"
		var map := "tomb_world_02_tts" if i else "tomb_world_06_tts"
		e.start_match("hotseat","A","dueller","hardy",map,{"A":"IMP-DW","B":"IMP-KAS"} if not i else {"A":"IMP-KAS","B":"IMP-DW"})
		e.auto_deploy_all()
		e.state["phase"] = "FIREFIGHT"
		e.state["tp"] = [1,3,4][i]
		e.state["turn_side"] = dw
		var picked := false
		for unit: Dictionary in e.state["operatives"]:
			if unit["side"] == dw:
				unit["ready"] = not picked
				picked = true
		if i == 2:
			var actor: Dictionary = e.state["operatives"].filter(func(u):return u["side"]==dw)[0]
			var enemy: Dictionary = e.state["operatives"][0]
			e.state["map"]["terrains"] = []
			e.state["map"]["passage_features"] = {}
			e.state["map"]["open_passages"] = []
			actor["pos"] = Vector2(14,11)
			enemy["pos"] = Vector2(19,11)
			enemy["order"] = "engage"
			for u: Dictionary in e.state["operatives"]:
				if u != actor and u != enemy:
					u["deployed"] = false
					u["ready"] = false
		e.recalculate_objectives_and_kills()
		var before := var_to_bytes(e.state)
		var rng := e.rng.state
		var reference := PackedByteArray()
		var cached := FileAccess.file_exists(CachePath)
		for mode in (["off","cold","warm"] if cached else ["baseline"]):
			if cached:
				e.get("_ai_responses").enabled = mode != "off"
			var start := Time.get_ticks_msec()
			var plans := Planner.activation_options(e,dw)
			var elapsed := Time.get_ticks_msec()-start
			var data := var_to_bytes(plans)
			if reference.is_empty():
				reference = data
			var digest := HashingContext.new()
			digest.start(HashingContext.HASH_SHA256)
			digest.update(data)
			print(i," ",mode," ",elapsed," ms ",plans.size()," ",digest.finish().hex_encode()," ",e.get("_ai_responses").stats() if cached else {})
			if data != reference or plans.is_empty() or before != var_to_bytes(e.state) or rng != e.rng.state:
				errors += 1
		if cached and i == 1:
			# A real intervening activation changes order, ready pool and
			# timing, while leaving most of the movement geometry intact.
			e.state["turn_side"] = "A"
			var other: Dictionary = e.state["operatives"][0]
			if not e.activate_operative(other["uid"],"engage")["ok"]:
				errors += 1
			e.end_operative_activation()
			var updated := PackedByteArray()
			var changed := var_to_bytes(e.state)
			for reuse in [false,true]:
				e.get("_ai_responses").enabled = reuse
				var t := Time.get_ticks_msec()
				var opts := Planner.activation_options(e,dw)
				var bytes := var_to_bytes(opts)
				if not reuse:
					updated = bytes
				print("After activation reuse=",reuse," ",Time.get_ticks_msec()-t," ms ",opts.size()," options")
				if updated != bytes or opts.is_empty() or changed != var_to_bytes(e.state):
					errors += 1
	print("Equivalence failures ",errors)
	quit(int(errors>0))
