extends RefCounted
## One short low-priority geometry job. Never carry a live engine, dice,
## opponent orders, equipment inventory or secret objectives onto this worker.
const Routes := preload("res://src/core/kt_ai_routes.gd")
var _thread: Thread
var _last_key := PackedByteArray()
var _stop := Semaphore.new()


func cancel() -> void:
	_last_key.clear()
	if _thread != null:
		_stop.post()


func finish() -> void:
	cancel()
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null


func poll(engine: KTEngine) -> void:
	if _thread != null:
		if _thread.is_alive():
			return
		_thread.wait_to_finish()
		_thread = null
	var state := engine.state
	if not engine._ai_responses.enabled or state.get("mode") != "ai" or state.get("phase") != "FIREFIGHT" \
			or state.get("active_is_counteract",false) or engine.is_ai_turn():
		return
	var human: String = state["human_side"]
	var actors := []
	var targets := []
	var units := []
	for op: Dictionary in state["operatives"]:
		var body := {}
		for field in ["uid","op_id","pos","side","base_radius","deployed","incapacitated"]:
			if op.has(field):
				body[field] = op[field]
		units.append(body)
		if not engine._on_board(op):
			continue
		if op["side"] != human:
			targets.append(body)
		elif op["ready"] and op["uid"] != state["active_op_uid"]:
			var limits := {}
			for kind in ["reposition","dash","charge"]:
				limits[kind] = engine.get_effective_move_inches(op,kind)
			actors.append([body,limits,KTCombat.has_chapter_tactic(state["sides"][human],op,"mobile")])
	if actors.is_empty() or targets.is_empty():
		return
	var map := {}
	for field in ["terrains","open_passages","teleport_pads","passage_features","width","height"]:
		if state["map"].has(field):
			map[field] = state["map"][field]
	var board := {"map":map,"operatives":units,"eq_markers":state.get("eq_markers",[])}
	var memo := engine._ai_responses
	var key := KTEngine.ResponseCache.digest([board,actors,memo.get_instance_id()])
	if key == _last_key:
		return
	var job := Thread.new()
	_stop = Semaphore.new()
	if job.start(_warm.bind(board.duplicate(true),actors,targets,memo,_stop),Thread.PRIORITY_LOW) == OK:
		_thread = job
		_last_key = key


static func _warm(board: Dictionary, actors: Array, targets: Array, memo: RefCounted, stop: Semaphore) -> void:
	var scratch := KTEngine.new(1)
	scratch._ai_responses = memo
	var deadline := Time.get_ticks_msec()+500
	var pairs := []
	for entry: Array in actors:
		for target: Dictionary in targets:
			pairs.append([Vector2(entry[0]["pos"]).distance_squared_to(target["pos"]),entry,target])
	pairs.sort_custom(func(a,b): return a[0]<b[0])
	for pair: Array in pairs:
		var entry: Array = pair[1]
		for kind in ["reposition","dash","charge"]:
			if stop.try_wait() or Time.get_ticks_msec() >= deadline:
				return
			var anchors := Routes.attack_anchors(entry[0],pair[2],kind)
			Routes.sampled(scratch,board,entry[0],kind,anchors,false,[],entry[1][kind],entry[2])
