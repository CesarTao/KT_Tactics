extends RefCounted
## The same deterministic sample stream serves incoming and outgoing attacks.
const Damage := preload("res://src/core/kt_ai_damage.gd")
const MELEE_SAMPLES := 64


static func simulate(board: KTEngine, actor: Dictionary, target: Dictionary, detailed := false) -> Dictionary:
	var actor_uid: String = actor["uid"]
	var target_uid: String = target["uid"]
	var attacking := KTAI.pick_best_melee_weapon(actor)
	var defending := KTAI.pick_best_melee_weapon(target)
	if attacking.get("kind") != "melee":
		return {}
	if defending.get("kind") != "melee":
		defending = {"kind":"melee","id":"unarmed","name":"Unarmed","attacks":0,"hit":6,"normal_dmg":0,"crit_dmg":0,"rules":{}}
	var snapshot := board.state.duplicate()
	var fighters: Array = board.state["operatives"].duplicate()
	for i in fighters.size():
		if fighters[i]["uid"] == actor_uid:
			fighters[i] = actor
		elif fighters[i]["uid"] == target_uid:
			fighters[i] = target
	snapshot["operatives"] = fighters
	# Prepare both legal fighter profiles once. The interactive constructor
	# defers rolling, and consumes Shock Assault only on the private attacker.
	var template := KTCombat.create_melee_session(actor.duplicate(),target.duplicate(),attacking,defending,snapshot,null,true)
	var att: Dictionary = template["att"]
	var defence: Dictionary = template["def"]
	var key := []
	if not detailed:
		key = ["duel",att,defence,actor_uid,target_uid,actor["wounds_cur"],target["wounds_cur"],
			snapshot["active_op_uid"] == actor_uid,actor.get("dw_headtaker_unseen",[]).has(target_uid),hash(snapshot["sides"])]
		for unit: Dictionary in [actor,target]:
			var side: Dictionary = snapshot["sides"][unit["side"]]
			var territory := "B" if unit["side"] == "A" else "A"
			key.append([unit["op_id"],unit["team_id"],unit.get("auto_resilient_active",false),unit.get("hoa_drug",""),
				unit.get("ci_inspired",false),unit.get("iron_halo_used",false),unit.get("poisoned",false),
				side["active_ploys"].has("戮敌坚盾") and KTGeometry.wholly_in_territory(unit,territory,snapshot)])
		if board._ai_dice_cache.has(key):
			return board._ai_dice_cache[key]
	var wounds := {}
	var retaliation := {}
	var strategies := {}
	var random := RandomNumberGenerator.new()
	random.seed = 71351
	var results := {}
	var count := 0
	for index in range(MELEE_SAMPLES):
		var scratch := snapshot.duplicate()
		var pieces: Array = []
		for fighter: Dictionary in fighters:
			# Only participants and a healing champion can change in this exchange.
			if fighter["uid"] in [actor_uid,target_uid] or fighter["op_id"] == "pm_champion":
				pieces.append(fighter.duplicate(true))
			else:
				pieces.append(fighter.duplicate(true) if detailed else fighter)
		scratch["operatives"] = pieces
		scratch["sides"] = snapshot["sides"].duplicate(true)
		for field in ["ci_delayed_martyrs","eq_markers"]:
			if snapshot.has(field):
				scratch[field] = snapshot[field].duplicate(true)
		var own := KTCombat._find_op(scratch,actor_uid)
		var foe := KTCombat._find_op(scratch,target_uid)
		var session := template.duplicate(true)
		own["shock_assault_active"] = false
		for field in ["att","def"]:
			var fighter: Dictionary = session[field]
			var attacking_side: bool = field == "att"
			KTCombat._roll_melee_fighter(fighter,scratch["sides"][foe["side"] if attacking_side else own["side"]],random)
			KTCombat._auto_melee_pool_rerolls(fighter,random)
			KTCombat._retain_melee_fighter(fighter,scratch["sides"][own["side"] if attacking_side else foe["side"]])
		KTCombat._record_phase_sweep(session,scratch)
		KTCombat._begin_melee_duel(session,scratch)
		var dice := [session["att"]["crits"],session["att"]["normals"],session["def"]["crits"],session["def"]["normals"]]
		if not strategies.has(dice):
			strategies[dice] = KTCombat._duel_modes(session,scratch)
		session["_ai_melee_modes"] = strategies[dice]
		for exchange in range(32):
			if session["step"] != "duel":
				break
			var action := KTCombat.choose_ai_melee_action(session, scratch)
			if not KTCombat.execute_melee_step(session, action, scratch, random)["ok"]:
				break
		if session["step"] != "resolved":
			continue
		var dealt := maxi(0,int(target["wounds_cur"])-int(foe["wounds_cur"]))
		var taken := maxi(0,int(actor["wounds_cur"])-int(own["wounds_cur"]))
		wounds[dealt] = int(wounds.get(dealt,0))+1
		retaliation[taken] = int(retaliation.get(taken,0))+1
		count += 1
		if not detailed:
			continue
		var copy := board.copy_for_ai_estimate()
		copy.state["operatives"] = scratch["operatives"]
		copy.state["sides"] = scratch["sides"]
		for field in ["ci_delayed_martyrs","eq_markers"]:
			if scratch.has(field):
				copy.state[field] = scratch[field]
		copy.recalculate_objectives_and_kills()
		var kind := "both_up"
		if own["incapacitated"]:
			kind = "both_down" if foe["incapacitated"] else "actor_down"
		elif foe["incapacitated"]:
			kind = "target_down"
		if not results.has(kind):
			results[kind] = {"samples": [], "own_hp": 0.0, "foe_hp": 0.0}
		var group: Dictionary = results[kind]
		group["samples"].append(copy)
		group["own_hp"] += own["wounds_cur"]
		group["foe_hp"] += foe["wounds_cur"]
	if count == 0:
		return {}
	for group: Dictionary in results.values():
		var samples: Array = group["samples"]
		group["weight"] = float(samples.size()) / count
		group["own_hp"] /= samples.size()
		group["foe_hp"] /= samples.size()
		var best_distance := INF
		for sample: KTEngine in samples:
			var distance := absf(float(sample.get_op(actor_uid)["wounds_cur"]) - float(group["own_hp"])) \
				+ absf(float(sample.get_op(target_uid)["wounds_cur"]) - float(group["foe_hp"]))
			if distance < best_distance:
				best_distance = distance
				group["board"] = sample
		group.erase("samples")
	for pool: Dictionary in [wounds,retaliation]:
		for hit: int in pool:
			pool[hit] = float(pool[hit])/count
	var result := {"samples":count,"pool":wounds,"damage":Damage.mean(wounds),
		"return_pool":retaliation,"received":Damage.mean(retaliation),
		"kill":Damage.kill(wounds,target["wounds_cur"]),"loss":Damage.kill(retaliation,actor["wounds_cur"])}
	if detailed:
		result["outcomes"] = results
	else:
		if board._ai_dice_cache.size() > 1024:
			board._ai_dice_cache.clear()
		board._ai_dice_cache[key] = result
	return result
