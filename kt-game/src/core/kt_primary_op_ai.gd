extends RefCounted
## Deathwatch primary-op candidates from the observed, public battle setup.

const PLAYBOOK := "deathwatch-primary-v1"
const OUTLOOKS := [
	{"weight": 0.25, "kill_rate": 0.30, "carrier_survival": 0.45},
	{"weight": 0.50, "kill_rate": 0.50, "carrier_survival": 0.65},
	{"weight": 0.25, "kill_rate": 0.70, "carrier_survival": 0.82},
]


static func input_for(observation: Dictionary, request_id: String) -> Dictionary:
	var side: String = observation["side"]
	var opponent := "B" if side == "A" else "A"
	var own: Dictionary = observation["sides"][side]
	var enemy: Dictionary = observation["sides"][opponent]
	var friends: Array = observation["operatives"].filter(func(op): return op["side"] == side)
	var foes: Array = observation["operatives"].filter(func(op): return op["side"] == opponent)
	var tough_count := 0
	for op: Dictionary in foes:
		if int(op["wounds_max"]) >= 12:
			tough_count += 1
	var score_tac: Array[int] = []
	var score_kill: Array[int] = []
	var scale := clampf(sqrt(_roster_power(friends) / maxf(1.0, _roster_power(foes))), 0.65, 1.35)
	var team_tac: String = own.get("tac_op", "")
	var toughness_bonus := float(tough_count) / maxi(1, foes.size())
	for outlook: Dictionary in OUTLOOKS:
		var kills := clampi(roundi(foes.size() * float(outlook["kill_rate"]) * scale), 0, foes.size())
		var losses := clampi(roundi(friends.size() * float(outlook["kill_rate"]) / scale), 0, friends.size())
		var kill_grade := KTEngine.kill_op_grade(kills, foes.size()) if not foes.is_empty() else 0
		var enemy_grade := KTEngine.kill_op_grade(losses, friends.size()) if not friends.is_empty() else 0
		score_kill.append(kill_grade + int(kill_grade > enemy_grade))
		var tac_vp := int(own["vp_tac"])
		if team_tac == "dominate":
			var markers := float(kills) * (1.0 + toughness_bonus)
			var tp3 := clampi(roundi(markers * 0.62 * float(outlook["carrier_survival"])), 0, 3)
			var tp4 := clampi(roundi(maxf(0.0, markers * float(outlook["carrier_survival"]) - tp3)), 0, 3)
			tac_vp = mini(6, tac_vp + tp3 + tp4)
		score_tac.append(tac_vp)
	return {
		"schema_version": 1, "request_id": request_id, "decision": "choose_primary", "tp": observation["tp"],
		"playbook": {
			"version": PLAYBOOK,
			"guidance": "选择预计额外VP更高的主要行动。主宰在TP3和TP4结束结算存活携带者的标识，每次最多3VP。击倒耐伤至少12的敌人产生两枚标识。击杀要比较等级门槛。估算用于比较，重点关注标识携带者能否存活。",
		},
		"facts": {
			"map": observation["map"]["name"], "close_quarters": observation["map"].get("close_quarters", false),
			"own_team": own["name"], "opponent_team": enemy["name"], "own_tac_op": team_tac,
			"own_roster": _profiles(friends), "opponent_roster": _profiles(foes), "opponent_tough_count": tough_count,
		},
		"candidates": [
			_candidate("tac", score_tac, "标识携带者需存活至TP3或TP4末"),
			_candidate("kill", score_kill, "额外击倒需要跨过击杀等级门槛"),
		],
	}


static func local_choice(candidates: Array) -> String:
	var best: Dictionary = candidates[0]
	for candidate: Dictionary in candidates:
		var bonus: float = candidate["expected_bonus_vp"]
		var best_bonus: float = best["expected_bonus_vp"]
		if bonus > best_bonus or (is_equal_approx(bonus, best_bonus) and candidate["base_vp_range"][0] > best["base_vp_range"][0]):
			best = candidate
	return best["id"]


static func _profiles(operatives: Array) -> Array[Dictionary]:
	var profiles: Array[Dictionary] = []
	for op: Dictionary in operatives:
		profiles.append({"name": op["name"], "wounds": op["wounds_max"], "save": op["save"], "apl": op["apl_base"]})
	return profiles


static func _roster_power(operatives: Array) -> float:
	var power := 0.0
	for op: Dictionary in operatives:
		var attack := 0.0
		for weapon: Dictionary in op["weapons"]:
			var strength := float(weapon["attacks"]) * (7.0 - float(weapon["hit"])) / 6.0 * float(weapon["normal_dmg"])
			attack = maxf(attack, strength)
		power += float(op["wounds_max"]) + attack
	return power


static func _candidate(id: String, scores: Array[int], risk: String) -> Dictionary:
	var bonus := 0.0
	for index in range(scores.size()):
		bonus += ceilf(scores[index] / 2.0) * float(OUTLOOKS[index]["weight"])
	return {"id": id, "label": KTEngine.PRIMARY_OP_NAMES[id], "base_vp_range": [scores.min(), scores.max()],
		"expected_bonus_vp": bonus, "risk": risk}
