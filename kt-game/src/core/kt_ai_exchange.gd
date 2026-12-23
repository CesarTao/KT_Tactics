extends RefCounted
const Damage := preload("res://src/core/kt_ai_damage.gd")
## Expected exchange over one activation and its sampled replies. All values
## except force are in VP. Enemy primary and unrevealed Tac Ops stay private.

static func _grade(progress: Dictionary, extra: int) -> int:
	return KTEngine.kill_op_grade(int(progress["kills"]) + extra, progress["starting_count"])


static func grade_delta(ours: Dictionary, theirs: Dictionary, kills: int, lost: bool,
		final_tp: bool, primary: bool) -> Vector2:
	var a := _grade(ours,kills)
	var b := _grade(theirs,int(lost))
	var old_a: int = ours["grade"]
	var old_b: int = theirs["grade"]
	if final_tp:
		var lead := signi(a - b)
		var old_lead := signi(old_a - old_b)
		a += int(lead > 0)
		b += int(lead < 0)
		old_a += int(old_lead > 0)
		old_b += int(old_lead < 0)
	var bonus := ceili(a / 2.0) - ceili(old_a / 2.0) if primary else 0
	return Vector2(a - old_a + bonus, b - old_b)


# Estimate remaining contribution from the actual profiles, not faction or
# operative names. Damage already dealt and objective ownership score elsewhere.
static func force(board: KTEngine, op: Dictionary, acting := false) -> float:
	var future := maxi(0,4 - int(board.state["tp"]))
	var ready := not acting and bool(op["ready"])
	if future == 0 and not ready:
		return 0.0
	var best := 0.0
	for w: Dictionary in op["weapons"]:
		var rules: Dictionary = w.get("rules",{})
		var limit := int(rules.get("limited",0))
		if limit > 0 and int(op.get("limited_weapon_uses",{}).get(w["id"],0)) >= limit:
			continue
		var hits := float(w["attacks"]) * clampf((7.0 - float(w["hit"])) / 6.0,0.0,1.0)
		var damage := lerpf(w["normal_dmg"],w["crit_dmg"],0.25)
		var pierce := float(rules.get("piercing",0)) + 0.5 * float(rules.get("piercing_crits",0))
		var power := hits * damage * (1.0 + 0.24 * pierce) + float(rules.get("devastating",0))
		best = maxf(best,power)
	# A weapon that can remove an intact teammate in one activation limits staging.
	var vulnerable := 0
	for ally: Dictionary in board.state["operatives"]:
		if ally["side"] != op["side"] and board._on_board(ally) and best >= float(ally["wounds_cur"]) and (op["pos"] as Vector2).distance_to(ally["pos"]) <= 14.0:
			vulnerable += 1
	var denial := minf(3.0,vulnerable*0.8) + minf(3.5,maxf(0,best-13.0)*0.35)
	var potential := denial + 0.55 * board._op_apl(op) + 0.20 * float(op["wounds_cur"]) + minf(5.0,best * 0.21)
	return potential * (0.24 * future + 0.4 * int(ready))


# Distinct attackers can combine damage. Guard happens before the planned
# casualty, while the same operative cannot make a later reply once removed.
static func loss_probability(hp: float, replies: Array, removed: Dictionary) -> float:
	return Damage.loss(hp,replies,removed)


static func branch_chances(shots: Dictionary, sample: Dictionary) -> Dictionary:
	var extra: Dictionary = sample.get("extra_attack",{})
	if extra.is_empty():
		return shots
	var result := shots.duplicate()
	var uid: String = extra["target_uid"]
	result[uid] = 1.0 - (1.0-float(result.get(uid,0.0))) * (1.0-float(extra["chance"]))
	return result


static func outcomes_for(shots: Dictionary) -> Array:
	var branches := [{"weight":1.0,"removed":{}}]
	for uid: String in shots:
		var chance := clampf(shots[uid],0.0,1.0)
		if chance <= 0.0:
			continue
		var next := []
		for branch: Dictionary in branches:
			var hit := branch.duplicate(true)
			hit["weight"] *= chance
			hit["removed"][uid] = true
			next.append(hit)
			if chance < 1.0:
				branch["weight"] *= 1.0 - chance
				next.append(branch)
		branches = next
	return branches


static func evaluate(board: KTEngine, actor: Dictionary, shots: Dictionary, replies: Array,
		melee: Dictionary = {}, melee_target := "") -> Dictionary:
	var side: String = actor["side"]
	var foe := "A" if side == "B" else "B"
	var ours := board.get_kill_score_progress(side)
	var theirs := board.get_kill_score_progress(foe)
	var primary: bool = board.state["sides"][side]["primary_op"] == "kill"
	var final_tp: bool = board.state["tp"] == 4
	var enemy_dominate := board.public_tac_op_of(foe) == "dominate"
	var result := {"kills":0.0,"loss":0.0,"kill_vp":0.0,"enemy_kill_vp":0.0,"enemy_tokens_vp":0.0,
		"force":0.0,"targets":{}}
	var remaining_pressure := Vector2.ZERO
	var samples := melee.values() if not melee.is_empty() else [{"weight":1.0,"board":board,"replies":replies}]
	var own_value := force(board,actor,true)
	for sample: Dictionary in samples:
		var after: KTEngine = sample["board"]
		var survivor := after.get_op(actor["uid"])
		for outcome: Dictionary in outcomes_for(branch_chances(shots,sample)):
			var removed: Dictionary = outcome["removed"].duplicate()
			if not melee_target.is_empty() and after.get_op(melee_target)["incapacitated"]:
				removed[melee_target] = true
			var weight := float(sample["weight"]) * float(outcome["weight"])
			var rank := 0
			for reply: Dictionary in sample["replies"]:
				if reply.get("window") == "guard" or removed.has(reply["uid"]):
					continue
				remaining_pressure[rank] += weight * float(reply.get("pressure",0.0))
				rank += 1
				if rank == 2:
					break
			var loss := 1.0 if survivor["incapacitated"] else loss_probability(survivor["wounds_cur"],sample["replies"],removed)
			var points := grade_delta(ours,theirs,removed.size(),false,final_tp,primary).lerp(
				grade_delta(ours,theirs,removed.size(),true,final_tp,primary),loss)
			result["kill_vp"] += weight * points.x
			result["enemy_kill_vp"] += weight * points.y
			result["kills"] += weight * removed.size()
			result["loss"] += weight * loss
			result["force"] -= weight * loss * own_value
			for uid: String in removed:
				result["targets"][uid] = float(result["targets"].get(uid,0.0)) + weight
				result["force"] += weight * force(board,board.get_op(uid))
			# Melee deaths already credited by the sampled engine and Dominate
			# forecast. Only subsequent replies can add new enemy tokens here.
			if enemy_dominate and not survivor["incapacitated"] and loss > 0.0:
				var room := clampi(6 - after.op_vp(foe,"tac"),0,3)
				for carrier: Dictionary in after.state["operatives"]:
					if carrier["side"] == foe and after._on_board(carrier) and not removed.has(carrier["uid"]):
						room -= int(carrier.get("dominate_tokens",0))
				var tokens := 2 if int(actor["wounds_max"]) >= 12 else 1
				result["enemy_tokens_vp"] += weight * loss * clampi(room,0,tokens)
	result["net_vp"] = result["kill_vp"] - result["enemy_kill_vp"] - result["enemy_tokens_vp"]
	result["next"] = remaining_pressure.x
	result["later"] = remaining_pressure.y
	return result
