extends SceneTree

const Damage := preload("res://src/core/kt_ai_damage.gd")
const Combat := preload("res://src/core/kt_deathwatch_combat_ai.gd")
const Duel := preload("res://src/core/kt_ai_duel.gd")
var failed := 0


func check(ok: bool, label: String) -> void:
	print("PASS: " if ok else "FAIL: ",label)
	failed += int(not ok)


func _initialize() -> void:
	var board := KTEngine.new(911)
	board.start_match("hotseat","A","dueller","hardy","tomb_world_01",{"A":"IMP-DW","B":"IMP-DW"})
	board.auto_deploy_all()
	var actor: Dictionary = board.state["operatives"][0]
	var foe: Dictionary = board.state["operatives"][-1]
	for unit: Dictionary in board.state["operatives"]:
		unit["deployed"] = unit == actor or unit == foe
	actor["pos"] = Vector2(2,2)
	foe["pos"] = Vector2(7,2)
	foe["save"] = 3
	foe["op_id"] = "dw_sergeant"
	for side: Dictionary in board.state["sides"].values():
		side["equipment"] = []
		side["active_ploys"] = []
	var weapon := {"id":"rifle","name":"Rifle","kind":"ranged","rules":{},"attacks":4,"normal_dmg":3,"crit_dmg":4,"hit":3}
	var shot := {"valid":true,"obscured":false,"cover":"none"}
	var actual := Combat._shot_value(board,actor,foe,weapon,shot)
	var expected := {}
	# Independent enumeration of all 6^7 outcomes with optimal save assignment.
	for code in 279936:
		var bits := code
		var hits := Vector2i.ZERO
		var saves := Vector2i.ZERO
		for index in 7:
			var face := bits%6+1
			bits = int(bits/6)
			if face >= 3:
				if index < 4:
					hits[int(face == 6)] += 1
				else:
					saves[int(face == 6)] += 1
		var least := 99
		for blocks in range(mini(saves.y,hits.y)+1):
			for pairs in range(mini(int(saves.x/2),hits.y-blocks)+1):
				least = mini(least,4*(hits.y-blocks-pairs)+3*maxi(0,hits.x-saves.y+blocks-saves.x+2*pairs))
		expected[least] = float(expected.get(least,0.0))+1.0/279936
	print("Mean ",actual["damage"]," P8 ",Damage.kill(actual["pool"],8)," P15 ",Damage.kill(actual["pool"],15))
	check(expected.size()==actual["pool"].size() and expected.keys().all(func(d): return absf(actual["pool"].get(d,-1.0)-expected[d]) < 0.0000001),"All damage bins agree with independent enumeration")
	var obscured := Combat._shot_value(board,actor,foe,weapon,shot.merged({"obscured":true},true))
	check(obscured["damage"] < actual["damage"] and obscured["pool"].keys().max() <= 9,"Obscured discards a success and loses critical hits")
	weapon["rules"] = {"balanced":true,"piercing":1,"rending":true,"devastating":2}
	var lethal := Combat._shot_value(board,actor,foe,weapon,shot)
	check(lethal["damage"] > actual["damage"] and lethal["pool"].keys().max()==24 and is_equal_approx(Damage.kill(lethal["pool"],0),1.0),"Rerolls, piercing, rending and mortal damage preserve probability mass")
	foe["pos"] = Vector2(3.5,2)
	var before := var_to_bytes(board.state)
	var rng := board.rng.state
	var outcome := Duel.simulate(board,actor,foe,true)
	var quick := Combat.melee_estimate(board,actor,foe)
	check(outcome["samples"] == 64 and quick["pool"] == outcome["pool"] and quick["return_pool"] == outcome["return_pool"],"Both melee estimators use identical damage and retaliation samples")
	check(before == var_to_bytes(board.state) and rng == board.rng.state,"Forecast leaves real board and RNG untouched")
	_test_policies()
	quit(1 if failed else 0)


func _test_policies() -> void:
	var a := {"uid":"a","wounds_cur":8}
	var d := {"uid":"d","wounds_cur":4}
	var state := {"operatives":[a,d]}
	var pool := {"crits":0,"normals":1,"normal_dmg":4,"crit_dmg":5,"rules":{}}
	var session := {"turn":"attacker","attacker_uid":"a","defender_uid":"d","att":pool,"def":pool.duplicate(true)}
	check(KTCombat.choose_ai_melee_action(session,state)=="strike_norm","First player takes lethal")
	d["wounds_cur"] = 10
	session["def"]["rules"] = {"brutal":true}
	check(KTCombat.choose_ai_melee_action(session,state)=="strike_norm","No illegal normal parry against Brutal")
	session["def"]["rules"] = {}
	session["att"]["normals"] = 2
	session["turn"] = "defender"
	session["_observed_attack_block"] = false
	a["wounds_cur"] = 4
	check(KTCombat.choose_ai_melee_action(session,state)=="strike_norm","Second player kills if able")
	a["wounds_cur"] = 8
	d["wounds_cur"] = 5
	check(KTCombat.choose_ai_melee_action(session,state)=="parry_norm","Second player parries when it saves their life")
	d["wounds_cur"] = 4
	check(KTCombat.choose_ai_melee_action(session,state)=="strike_norm","Second player trades damage if neither policy saves them")
	session["def"]["dueller"] = true
	session["att"]["crits"] = 1
	session["att"]["normals"] = 0
	check(KTCombat.choose_ai_melee_action(session,state)=="parry_norm","Dueller can stop an otherwise lethal critical")
