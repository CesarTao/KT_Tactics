extends RefCounted
## Turn priorities weigh public match facts. Each is advice to the local planner.

const PLAYBOOK := "deathwatch-turn-v1"


static func situation(observation: Dictionary) -> Dictionary:
	var side: String = observation["side"]
	var enemy_side := "B" if side == "A" else "A"
	var own: Dictionary = observation["sides"][side]
	var enemy: Dictionary = observation["sides"][enemy_side]
	var facts := {
		"own_ready": 0, "own_alive": 0, "own_markers": 0, "enemy_ready": 0,
		"enemy_alive": 0, "enemy_wounded": 0, "own_lost": 0, "kills": 0,
		"own_secured": 0, "enemy_secured": 0, "own_controlled": 0, "enemy_controlled": 0,
		"own_cp": own["cp"], "own_vp": own["vp"], "enemy_vp": enemy["vp"],
		"own_key_vp": own["vp_key"], "own_tac_vp": own["vp_tac"],
		"own_tac_op": own.get("tac_op", ""), "own_primary_op": own.get("primary_op", ""),
		"own_carriers": [],
	}
	for op: Dictionary in observation["operatives"]:
		var friendly: bool = op["side"] == side
		if op["incapacitated"]:
			facts["own_lost" if friendly else "kills"] += 1
		elif op["deployed"]:
			facts["own_alive" if friendly else "enemy_alive"] += 1
			if op["ready"]:
				facts["own_ready" if friendly else "enemy_ready"] += 1
			if not friendly and int(op["wounds_cur"]) * 2 < int(op["wounds_max"]):
				facts["enemy_wounded"] += 1
			var markers := int(op.get("dominate_tokens", 0)) if friendly else 0
			if markers > 0:
				facts["own_markers"] += markers
				facts["own_carriers"].append({"name": op["name"], "markers": markers, "wounds": op["wounds_cur"]})
	var secured_signature: Array[String] = []
	var objective_ids: Array = observation["objectives"].keys()
	objective_ids.sort()
	for id in objective_ids:
		var point: Dictionary = observation["objectives"][id]
		var secured: String = point.get("secured_by", "")
		var controlled: String = point.get("controlled_by", "")
		secured_signature.append(secured)
		if not secured.is_empty():
			facts["own_secured" if secured == side else "enemy_secured"] += 1
		if not controlled.is_empty():
			facts["own_controlled" if controlled == side else "enemy_controlled"] += 1
	var enemy_start := int(facts["kills"]) + int(facts["enemy_alive"])
	var grade := KTEngine.kill_op_grade(facts["kills"], enemy_start) if enemy_start else 0
	facts["kill_grade"] = grade
	facts["kills_to_next_grade"] = 0
	for count in range(int(facts["kills"]) + 1, enemy_start + 1):
		if KTEngine.kill_op_grade(count, enemy_start) > grade:
			facts["kills_to_next_grade"] = count - int(facts["kills"])
			break
	facts["secured_signature"] = secured_signature
	var passage_ids: Array[String] = []
	for passage: Dictionary in observation["map"].get("open_passages", []):
		passage_ids.append(passage["id"])
	passage_ids.sort()
	facts["open_passages"] = passage_ids
	return facts


static func significant_change(before: Dictionary, after: Dictionary, tp: int) -> bool:
	return before["own_lost"] != after["own_lost"] or before["kill_grade"] != after["kill_grade"] \
		or before["secured_signature"] != after["secured_signature"] \
		or before["open_passages"] != after["open_passages"] \
		or (tp >= 3 and abs(int(before["own_markers"]) - int(after["own_markers"])) >= 2)


static func candidates(facts: Dictionary, tp: int) -> Array[Dictionary]:
	var priorities: Array[Dictionary] = [
		{"id": "objectives", "label": "争夺目标点", "reason": "抢占目标点、扭转控制并减少对方得分"},
		{"id": "hunt", "label": "跨越击杀门槛", "reason": "优先消灭能够推进击杀等级或造成即时威胁的敌人"},
		{"id": "protect", "label": "保护携带者", "reason": "使主宰标识携带者存活至转折点结算"},
	]
	var protect: bool = tp >= 3 and facts["own_markers"] > 0 and facts["own_tac_op"] == "dominate" and facts["own_tac_vp"] < 6
	var hunt: bool = tp >= 2 and facts["kills_to_next_grade"] == 1 and facts["own_controlled"] >= facts["enemy_controlled"]
	var best := "protect" if protect else ("hunt" if hunt else "objectives")
	if not protect:
		priorities.pop_back()
	if tp == 1 or facts["enemy_alive"] == 0:
		priorities.remove_at(1)
	priorities.sort_custom(func(a, b): return a["id"] == best and b["id"] != best)
	return priorities


static func input_for(observation: Dictionary, facts: Dictionary, options: Array[Dictionary]) -> Dictionary:
	var prompt_facts := facts.duplicate(true)
	prompt_facts.erase("secured_signature")
	prompt_facts["map"] = observation["map"]["name"]
	return {
		"schema_version": 1, "decision": "plan_turn", "tp": observation["tp"], "facts": prompt_facts,
		"candidates": options,
		"playbook": {"version": PLAYBOOK, "guidance": "TP1优先隐匿部署和占住交战位置。TP2争取目标与优质交战。TP3和TP4比较本轮可得关键、主宰与击杀VP。主宰每轮最多3VP，保护足够携带者。追杀应能跨击杀等级或阻止对手得分。"},
	}
