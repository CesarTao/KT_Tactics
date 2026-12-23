class_name KTEngine
extends RefCounted

## Core Turn, Activation, Ploy, Objective & Scoring State Machine for Kill Team (KT24).

signal rule_event(message: String, tp: int)

const Dice := preload("res://src/core/kt_rule_dice.gd")
const Legion := preload("res://src/core/kt_legion.gd")
const Crit := preload("res://src/core/kt_crit_ops.gd")


func mission() -> int:
	return state.get("mission",1)


func mission_title() -> String:
	return Crit.title(state.get("season",2026),state.get("mission_number",mission()))


func default_unlock(side: String) -> String:
	var far := Crit.objective(self,"B" if side == "A" else "A")
	var center := Crit.objective(self,"")
	var points: Dictionary = state["objectives_state"]
	return center if points[center]["controlled_by"] == side and points[far]["controlled_by"] != side else far


const Celestian := preload("res://src/core/kt_celestian_rules.gd")
const CelestianActions := preload("res://src/core/kt_celestian_actions.gd")

var state: Dictionary = {}
var undo_stack: Array[String] = []
var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _ai_revision := 0
var _ai_snapshot := PackedByteArray()
var _ai_rng_state := 0
var tac_interactive := false
var _ai_projection := false
var _ai_public_tac_ops := {}
const ResponseCache := preload("res://src/core/kt_ai_response_cache.gd")
var _ai_responses := ResponseCache.new()
var _ai_dice_cache := {} # Shared only within one isolated projection tree.


func _init(seed_val: int = 0) -> void:
	if seed_val != 0:
		rng.seed = seed_val
	else:
		rng.randomize()


## Isolated board for estimates. Never seed it from the live match.
func copy_for_ai_estimate() -> KTEngine:
	var copy := KTEngine.new(1)
	copy.state = state.duplicate(true)
	copy._teams = _teams.duplicate(true)
	copy._roster_override = _roster_override.duplicate(true)
	copy._ai_projection = true
	copy._ai_responses = _ai_responses
	if _ai_projection:
		copy._ai_public_tac_ops = _ai_public_tac_ops
		copy._ai_dice_cache = _ai_dice_cache
	else:
		for side_id: String in state.get("sides", {}):
			var revealed := public_tac_op_of(side_id)
			if not revealed.is_empty():
				copy._ai_public_tac_ops[side_id] = revealed
	return copy


func start_match(
	mode: String = "ai", # "ai" | "hotseat"
	human_side: String = "A",
	aod_primary: String = "sharpshooter",
	aod_secondary: String = "dueller",
	map_id: String = KTData.DEFAULT_MAP_ID,
	team_picks: Dictionary = {},
	crit_id := 1, season := 2026
) -> void:
	_ai_responses = ResponseCache.new()
	_ai_revision += 1
	undo_stack.clear()
	var map_data := KTData.load_map(map_id)
	_teams = {}
	for side in ["A", "B"]:
		var fallback := "IMP-AOD" if side == "A" else "CHAOS-PM"
		var team_id := str(team_picks.get(side, fallback))
		_teams[side] = KTData.get_team(team_id if KTData.PLAYABLE_TEAM_IDS.has(team_id) else fallback)

	state = {
		"season":season,"mission_number":clampi(crit_id,1,9),
		"mission":Crit.rules_id(season,clampi(crit_id,1,9)),
		"mode": mode,
		"human_side": human_side,
		"tp": 1,
		"phase": "INITIATIVE", # "INITIATIVE" | "STRATEGY" | "FIREFIGHT" | "GAME_OVER"
		"initiative_side": "A",
		"turn_side": "A",
		"consecutive_strategy_passes": 0,
		"active_op_uid": "",
		"active_is_counteract": false,
		"guard_queue": [],
		"guard_combat_uid": "",
		"counteract_declined": false,
		"counteract_declined_side": "",
		"map": map_data,
		"markers": [], # e.g. Cloud of Flies marker
		"objectives_state": {
			"obj_1": {"controlled_by": "", "secured_by": "", "apl_a": 0, "apl_b": 0},
			"obj_2": {"controlled_by": "", "secured_by": "", "apl_a": 0, "apl_b": 0},
			"obj_3": {"controlled_by": "", "secured_by": "", "apl_a": 0, "apl_b": 0},
		},
		"sides": {
			"A": _new_side("A", _teams["A"], aod_primary, aod_secondary),
			"B": _new_side("B", _teams["B"], aod_primary, aod_secondary),
		},
		"operatives": [],
		"log": [],
	}

	_roster_override = {}

	# Rulebook p.105 "1.设置战斗": pre-battle roll-off (ties re-rolled). The winner has the pre-battle
	# initiative: they choose a drop zone (the opponent takes the other) and deploy first.
	var pre := Dice.contest(rng, "战前拼骰", {}, "双方各投一枚 D6，胜方选择降落区或领取重投先手权卡。平局重投。")
	var pre_a := pre[0]
	var pre_b := pre[1]
	var first := "A" if pre_a > pre_b else "B"
	Dice.result(rng, "%s 赢得战前拼骰" % state["sides"][first]["name"])
	state["phase"] = "DROPZONE"
	state["setup"] = {
		"first_side": first, "roll_a": pre_a, "roll_b": pre_b,
		"select_side": first,
		"rosters": {"A": [], "B": []},
		"equipment": {"A": [], "B": []},
		"grenade_mix": {"A": {}, "B": {}},
		"equip_done": {"A": false, "B": false},
		"equip_side": first,
	}
	state["turn_side"] = first
	# The side WITHOUT pre-battle initiative wins a tied TP1 initiative roll (校注 p.106)
	state["initiative_side"] = first
	recalculate_objectives_and_kills()
	if mission() == Crit.ORB:
		state["orb"] = Crit.objective(self,"")
	add_log("%d 主任务 · %d %s" % [season,state["mission_number"],mission_title()])
	add_log("⚔️ 战局开启：%s ·【%s】迎战【%s】！" % [map_data["name"], state["sides"]["A"]["name"], state["sides"]["B"]["name"]])
	add_log("🎲 战前拼骰 %d : %d → 【%s】赢得战前拼骰，可选择降落区或领取重投先手权卡。" % [pre_a, pre_b, str(state["sides"][first]["name"])])


static func _new_side(side: String, team: Dictionary, primary: String, secondary: String) -> Dictionary:
	var is_aod: bool = team["team_id"] == "IMP-AOD"
	return {
		"id": side, "team_id": team["team_id"], "name": team["name"],
		"cp": 2, "vp_key": 0, "vp_kill": 0, "vp_tac": 0, "vp_by_tp": {}, "primary_op": "",
		"init_cards": [], "init_roll": 0, "active_ploys": [], "used_ploys_tp": [],
		"primary_tactic": primary if is_aod else "",
		"secondary_tactic": secondary if is_aod else "",
		"temp_tactic": "", "combat_doctrine": "", "doctrine_free_used": [],
		"purity_used_tp": false, "heroic_used_tp": false, "has_plague_bell": false,
		"grenades": {"frag": 0, "krak": 0, "smoke": 0, "stun": 0},
	}


# ==============================================================================
# PRE-BATTLE SETUP: drop zone choice -> operative selection -> deployment
# ==============================================================================

var _teams: Dictionary = {}
var _roster_override: Dictionary = {}


## Side that must act now during DROPZONE / SELECT ("" otherwise).
func setup_side() -> String:
	var ph := str(state.get("phase", ""))
	if ph == "DROPZONE":
		return str(state["setup"]["first_side"])
	if ph == "SELECT":
		return str(state["setup"]["select_side"])
	if ph == "EQUIP":
		return str(state["setup"]["equip_side"])
	if ph == "TACOP":
		return str(state["setup"]["tac_side"])
	return ""


## The pre-battle initiative holder picks a drop zone. `take_other` = true swaps the two zones
## (map data assigns zone A to side A by default).
func yield_prebattle(side: String) -> bool:
	if state["phase"] != "DROPZONE" or state["setup"].get("yielded",false) or setup_side() != side:
		return false
	push_undo()
	var first := "B" if side == "A" else "A"
	state["setup"].merge({"first_side":first,"select_side":first,"equip_side":first,"yielded":true},true)
	state["initiative_side"] = first
	state["turn_side"] = first
	add_log("【%s】选择重投先手权卡，由对手选择降落区" % state["sides"][side]["name"])
	return true


func choose_drop_zone(take_other: bool) -> Dictionary:
	if str(state["phase"]) != "DROPZONE":
		return {"ok": false}
	push_undo()
	var first := str(state["setup"]["first_side"])
	if take_other:
		var tmp: Rect2 = state["map"]["drop_zone_a"]
		state["map"]["drop_zone_a"] = state["map"]["drop_zone_b"]
		state["map"]["drop_zone_b"] = tmp
		if state["map"].has("spawn_a") and state["map"].has("spawn_b"):
			var tmp_sp: Array = state["map"]["spawn_a"]
			state["map"]["spawn_a"] = state["map"]["spawn_b"]
			state["map"]["spawn_b"] = tmp_sp
		_touch_terrain(state["map"])
	state["phase"] = "SELECT"
	state["turn_side"] = first
	# p.105: the opponent takes the other drop zone and gains the Re-roll initiative card
	var second := "B" if first == "A" else "A"
	state["sides"][second]["init_cards"] = [INIT_CARD_REROLL]
	add_log("🧭 【%s】选定降落区；【%s】获得重投先手权卡。双方秘密选择出战特工。" % [str(state["sides"][first]["name"]), str(state["sides"][second]["name"])])
	return {"ok": true}


func default_roster(side_id: String) -> Array:
	var team: Dictionary = _teams.get(side_id, {})
	return (team.get("canonical_roster", []) as Array).duplicate()


func roster_pool(side_id: String) -> Array:
	return (_teams.get(side_id, {}) as Dictionary).get("operatives", [])


static func roster_allows_duplicate(team: Dictionary, tpl: Dictionary) -> bool:
	return bool(tpl.get("roster_repeatable", false)) or (
		str(team.get("team_id", "")) == "IMP-AOD" and str(tpl.get("role", "")) == "战士")


static func roster_counts_toward_keyword_limit(tpl: Dictionary, limit: Dictionary) -> bool:
	var keyword := str(limit.get("keyword", ""))
	return not keyword.is_empty() and (tpl.get("keywords", []).has(keyword) or tpl.get("roster_tags", []).has(keyword))


static func validate_roster(team: Dictionary, ids: Array, require_full := true) -> Dictionary:
	var by_id := {}
	for o in team.get("operatives", []):
		by_id[str(o["id"])] = o
	var target := int(team.get("roster_size", 6))
	if ids.size() > target or (require_full and ids.size() != target):
		return {"ok": false, "reason": "需要正好 %d 名特工（当前 %d 名）" % [target, ids.size()]}
	var keyword_limit: Dictionary = team.get("roster_keyword_limit", {})
	var limited_keyword := str(keyword_limit.get("keyword", ""))
	var limited_count := 0
	var leaders := 0
	var counts := {}
	var occupied_groups := {}
	for id_v in ids:
		var id := str(id_v)
		if not by_id.has(id):
			return {"ok": false, "reason": "未知特工"}
		var template: Dictionary = by_id[id]
		var unique_group := str(template.get("roster_unique_group", ""))
		if not unique_group.is_empty():
			if occupied_groups.has(unique_group):
				return {"ok": false, "reason": "【%s】的不同武器配置合计最多选择 1 名" % unique_group}
			occupied_groups[unique_group] = true
		counts[id] = int(counts.get(id, 0)) + 1
		if str(template.get("role", "")) == "领袖":
			leaders += 1
		if roster_counts_toward_keyword_limit(template, keyword_limit):
			limited_count += 1
	var required_leaders := int(team.get("required_leaders", 1))
	if required_leaders > 0 and (leaders > required_leaders or (require_full and leaders != required_leaders)):
		return {"ok": false, "reason": "必须正好选择 %d 名领袖（当前 %d 名）" % [required_leaders, leaders]}
	if limited_count > int(keyword_limit.get("limit", 0)):
		var limited_label := str(keyword_limit.get("label", limited_keyword))
		return {"ok": false, "reason": "【%s】最多选择 %d 名" % [limited_label, int(keyword_limit["limit"])]}
	for id in counts.keys():
		if int(counts[id]) > 1 and not roster_allows_duplicate(team, by_id[id]):
			return {"ok": false, "reason": "【%s】最多选择 1 名" % str(by_id[id]["name"])}
	return {"ok": true, "reason": ""}


func confirm_roster(side_id: String, ids: Array, hoa_drug := "agility") -> Dictionary:
	if str(state["phase"]) != "SELECT" or side_id != setup_side():
		return {"ok": false, "msg": "现在不是该方选择特工"}
	var chk := validate_roster(_teams[side_id], ids)
	if not bool(chk["ok"]):
		return {"ok": false, "msg": str(chk["reason"])}
	if "hoa_elixicant" in ids and not HOA_DRUGS.has(hoa_drug):
		return {"ok": false, "msg": "请选择有效的战斗药剂"}
	push_undo()
	if "hoa_elixicant" in ids:
		state["sides"][side_id]["hoa_team_drug"] = hoa_drug
	state["setup"]["rosters"][side_id] = ids.duplicate()
	var other := "B" if side_id == "A" else "A"
	if (state["setup"]["rosters"][other] as Array).is_empty():
		state["setup"]["select_side"] = other
		state["turn_side"] = other
		add_log("📋 【%s】已选定出战特工（暂不公开）。" % str(state["sides"][side_id]["name"]))
	else:
		state["phase"] = "ROSTER_REVEAL"
		add_log("📋 双方同时揭示出战特工。")
	return {"ok": true, "msg": ""}


func confirm_roster_reveal() -> bool:
	if state.get("phase") != "ROSTER_REVEAL":
		return false
	push_undo()
	var first: String = state["setup"]["first_side"]
	state["phase"] = "EQUIP"
	state["setup"]["equip_side"] = first
	state["turn_side"] = first
	return true


## Equipment selection can be enabled before an item's battlefield effect is implemented.
func equipment_options(side_id: String) -> Array:
	var out: Array = []
	for e in (_teams.get(side_id, {}) as Dictionary).get("rule_entries", []):
		if e.get("category") == "阵营装备" and bool(e.get("selectable", e.get("implemented", true))):
			out.append(e)
	return out


func default_equipment(side_id: String) -> Array:
	var out: Array = []
	var limit := equipment_limit(side_id)
	for e in equipment_options(side_id):
		if out.size() < limit and bool(e.get("implemented", true)) and bool(e.get("default_pick", true)):
			out.append(str(e["id"]))
	return out


func equipment_limit(side_id: String) -> int:
	var selected: Array = state["setup"]["rosters"][side_id]
	var limit := 4
	for template: Dictionary in roster_pool(side_id):
		if selected.has(template["id"]):
			limit += int(template.get("extra_equipment", 0))
	return limit


func confirm_equipment(side_id: String, ids: Array, opts: Dictionary = {}) -> Dictionary:
	if str(state["phase"]) != "EQUIP" or side_id != setup_side():
		return {"ok": false, "msg": "现在不是该方选择装备"}
	var limit := equipment_limit(side_id)
	if ids.size() > limit:
		return {"ok": false, "msg": "最多选择 %d 件装备选项" % limit}
	var known := {}
	for e in equipment_options(side_id):
		known[str(e["id"])] = true
	for u in universal_equipment_options():
		if bool(u["implemented"]):
			known[str(u["id"])] = true
	var seen := {}
	for i in ids:
		if not known.has(str(i)):
			return {"ok": false, "msg": "该小队没有这件装备"}
		if seen.has(str(i)):
			return {"ok": false, "msg": "每种装备选项只能选择一次"}
		seen[str(i)] = true
	for k in opts.keys():
		if not (str(k) in ["utility", "explosive", "hoa_omen"]):
			return {"ok": false, "msg": "未知的手雷分配选项"}
	var util_opt: String = "mix"
	if opts.has("utility"):
		if typeof(opts["utility"]) != TYPE_STRING or not (str(opts["utility"]) in ["smoke2", "stun2", "mix"]):
			return {"ok": false, "msg": "功能型手雷选项无效"}
		util_opt = str(opts["utility"])
	if seen.has("ci_psy_shock") and seen.has("UNI-EQ-utilitygrenades"):
		util_opt = "smoke2"
	var exp_opt: String = "mix"
	if opts.has("explosive"):
		if typeof(opts["explosive"]) != TYPE_STRING or not (str(opts["explosive"]) in ["frag2", "krak2", "mix"]):
			return {"ok": false, "msg": "爆破型手雷选项无效"}
		exp_opt = str(opts["explosive"])
	var omen := str(opts.get("hoa_omen", ""))
	if not omen.is_empty() and not hoa_omen_choices(side_id).any(func(choice): return choice["uid"] == omen):
		return {"ok": false, "msg": "预示须选择另一名友方特工或一名敌方特工"}
	push_undo()
	if not omen.is_empty():
		state["sides"][side_id]["hoa_omen_target"] = omen
	state["setup"]["equipment"][side_id] = ids.duplicate()
	if not (state["setup"] as Dictionary).has("grenade_mix"):
		state["setup"]["grenade_mix"] = {"A": {}, "B": {}}
	state["setup"]["grenade_mix"][side_id] = {"utility": util_opt, "explosive": exp_opt}
	state["setup"]["equip_done"][side_id] = true
	var other := "B" if side_id == "A" else "A"
	if not bool(state["setup"]["equip_done"][other]):
		state["setup"]["equip_side"] = other
		state["turn_side"] = other
		add_log("🎒 【%s】已选定装备（暂不公开）。" % str(state["sides"][side_id]["name"]))
	else:
		for sid in ["A", "B"]:
			var names := PackedStringArray()
			for entry: Dictionary in selected_equipment_entries(sid):
				names.append(str(entry["title"]))
			add_log("🎒 揭示装备 ·【%s】：%s" % [str(state["sides"][sid]["name"]), "无" if names.is_empty() else "、".join(names)])
			var omen_target: String = state["sides"][sid].get("hoa_omen_target", "")
			for choice in hoa_omen_choices(sid):
				if choice["uid"] == omen_target:
					add_log("【%s】预示：%s。" % [state["sides"][sid]["name"], choice["name"]])
		state["phase"] = "EQUIPMENT_REVEAL"
	return {"ok": true, "msg": ""}


func selected_equipment_entries(side_id: String) -> Array[Dictionary]:
	var catalog := {}
	for entry: Dictionary in equipment_options(side_id) + universal_equipment_options():
		catalog[entry["id"]] = entry
	var selected: Array[Dictionary] = []
	for id: String in state["setup"]["equipment"][side_id]:
		if catalog.has(id):
			selected.append(catalog[id])
	return selected


func confirm_equipment_reveal() -> bool:
	if state.get("phase") != "EQUIPMENT_REVEAL":
		return false
	push_undo()
	var first: String = state["setup"]["first_side"]
	state["phase"] = "TACOP"
	state["setup"]["tac_side"] = first
	state["turn_side"] = first
	return true


# ==============================================================================
# TAC OPS (rulebook p.106 / p.109). Card text lives in data/core/tac_ops.json.
# ==============================================================================

const Tac26 := preload("res://src/core/kt_tac_2026.gd")
static var _tac_catalog := {}


static func tac_op_catalog(season := 2025) -> Array:
	if not _tac_catalog.has(season):
		var path := "res://data/core/tac_ops_2026.json" if season==2026 else "res://data/core/tac_ops.json"
		_tac_catalog[season] = JSON.parse_string(FileAccess.get_file_as_string(path)).tac_ops
	return _tac_catalog[season]


static func tac_op_info(tac_id: String) -> Dictionary:
	for t in tac_op_catalog(2026 if tac_id.begins_with("26_") else 2025):
		if str(t["id"]) == tac_id:
			return t
	return {}


## Tac ops a side may pick: those of its kill team's archetypes (p.106).
func tac_op_options(side_id: String) -> Array:
	var res: Array = []
	var arch: Array = (_teams.get(side_id, {}) as Dictionary).get("archetypes", [])
	for t in tac_op_catalog(state.get("season",2025)):
		if arch.has(str(t["archetype"])):
			res.append(t)
	return res


func default_tac_op(side_id: String) -> String:
	var first_ok := ""
	for t in tac_op_options(side_id):
		if not bool(t["implemented"]):
			continue
		if str(t["id"]) in ["dominate","26_line"]:
			return str(t["id"])
		if first_ok.is_empty():
			first_ok = str(t["id"])
	return first_ok


func tac_op_of(side_id: String) -> String:
	return str(state["sides"][side_id].get("tac_op", ""))


## A hypothetical reveal cannot make a previously secret Tac Op public to the AI.
func public_tac_op_of(side_id: String) -> String:
	if _ai_projection:
		return _ai_public_tac_ops.get(side_id, "")
	return tac_op_of(side_id) if state["sides"][side_id].get("tac_revealed", false) else ""


func choose_tac_op(side_id: String, tac_id: String) -> Dictionary:
	if str(state["phase"]) != "TACOP" or side_id != setup_side():
		return {"ok": false, "msg": "现在不是该方选择战术行动 op"}
	var info := {}
	for t in tac_op_options(side_id):
		if str(t["id"]) == tac_id:
			info = t
	if info.is_empty():
		return {"ok": false, "msg": "该战术行动 op 不属于本小队的原型"}
	if not bool(info["implemented"]):
		return {"ok": false, "msg": "该战术行动 op 尚未实装"}
	push_undo()
	state["sides"][side_id]["tac_op"] = tac_id
	state["sides"][side_id]["tac_revealed"] = false
	add_log("🂡 【%s】秘密选定了战术行动 op。" % str(state["sides"][side_id]["name"]))
	var other := "B" if side_id == "A" else "A"
	if tac_op_of(other).is_empty():
		state["setup"]["tac_side"] = other
		state["turn_side"] = other
	else:
		_begin_deploy()
	return {"ok": true, "msg": ""}


func _tac_reveal(side_id: String) -> void:
	var ss: Dictionary = state["sides"][side_id]
	if bool(ss.get("tac_revealed", false)):
		return
	ss["tac_revealed"] = true
	add_log("🂡 【%s】揭示战术行动 op《%s》！" % [str(ss["name"]), str(tac_op_info(tac_op_of(side_id)).get("name", ""))])


## Score tac op VP (max 6 per op, p.106; `tp_cap` = the card's per-turning-point cap, 0 = none).
func _tac_gain(side_id: String, n: int, tp_cap: int, why: String) -> int:
	var ss: Dictionary = state["sides"][side_id]
	var gain := mini(n, 6 - int(ss["vp_tac"]))
	if tp_cap > 0:
		gain = mini(gain, tp_cap - int(ss.get("tac_tp_gain", 0)))
	if gain <= 0:
		return 0
	_tac_reveal(side_id)
	_record_turning_point_vp(side_id, "tac", gain)
	ss["tac_tp_gain"] = int(ss.get("tac_tp_gain", 0)) + gain
	add_log("🏅 【%s】战术行动《%s》+%d VP：%s" % [str(ss["name"]), str(tac_op_info(tac_op_of(side_id)).get("name", "")), gain, why])
	return gain


func _record_turning_point_vp(side_id: String, source: String, points: int) -> void:
	var side: Dictionary = state["sides"][side_id]
	var total_key := "vp_" + source
	side[total_key] = int(side[total_key]) + points
	var history: Dictionary = side.get("vp_by_tp", {})
	var tp := int(state["tp"])
	var row: Dictionary = history.get(tp, {"key": 0, "tac": 0})
	row[source] = int(row[source]) + points
	history[tp] = row
	side["vp_by_tp"] = history


func _tac_new_tp() -> void:
	for sid in ["A", "B"]:
		state["sides"][sid]["tac_tp_gain"] = 0
	# Sweep markers last "until the next strategy phase"; Clear is per turning point.
	for oid in state["objectives_state"].keys():
		var tt: Dictionary = state["objectives_state"][oid].get("tac", {})
		for k in tt.keys():
			if str(k).begins_with("sweep_") or str(k).begins_with("cleared_"):
				tt.erase(k)
	for op in state["operatives"]:
		op["is_envoy"] = false
		op["surveilled_by"] = []
		op["damaged_tp"] = false
		op["wounds_seen"] = int(op["wounds_cur"])


func _op_contests_objective(op: Dictionary, obj: Dictionary) -> bool:
	if mission() == Crit.CELL:
		var carrier: String = state["objectives_state"][obj["id"]].get("carrier","")
		if carrier != "":
			return op["uid"] == carrier
	var p: Vector2 = op["pos"]
	if p.x < 0.0 or p.y < 0.0 or op.get("hoa_intimidated_tp", 0) == state["tp"]:
		return false
	var opos: Vector2 = obj["pos"]
	var terrains: Array = state["map"]["terrains"]
	var z_op := KTGeometry.elevation_at(p, terrains)
	var z_obj := KTGeometry.elevation_at(opos, terrains)
	# Core rules p.19: contesting an objective marker requires it to be in Control Range (within 1" of 40mm marker, |dz| <= 2", AND visible).
	return KTGeometry.in_control_range_at(p, float(op["base_radius"]), z_op, opos, 0.787, z_obj, terrains)


static func _dist_to_rect(p: Vector2, r: Rect2) -> float:
	var dx := maxf(maxf(r.position.x - p.x, 0.0), p.x - r.end.x)
	var dy := maxf(maxf(r.position.y - p.y, 0.0), p.y - r.end.y)
	return Vector2(dx, dy).length()


func _wholly_in_enemy_territory(op: Dictionary) -> bool:
	return KTGeometry.wholly_in_territory(op, "B" if op["side"] == "A" else "A", state)


## Called from recalculate_objectives_and_kills(): tracks damage taken this TP and resolves every
## newly incapacitated operative once for the tac ops that react to kills.
func _process_casualties() -> void:
	var tp := int(state["tp"])
	for op in state["operatives"]:
		if int(op["wounds_cur"]) < int(op.get("wounds_seen", int(op["wounds_max"]))):
			op["damaged_tp"] = true
		op["wounds_seen"] = int(op["wounds_cur"])
		if not op["incapacitated"] or bool(op.get("casualty_done", false)) or op["uid"] in state.get("ci_delayed_martyrs", []):
			continue
		op["casualty_done"] = true
		var ci_killer := get_op(str(op.get("killed_by", "")))
		Legion.casualty(self, ci_killer, op)
		if not ci_killer.is_empty() and ci_killer["side"] != op["side"] and int(op["wounds_max"]) >= 6:
			CelestianActions.inspire(self, ci_killer)
		CelestianActions.martyrdom(self, op)
		if op.get("op_id") == "kas_demo" and op.get("kas_mine_carried", not op.get("kas_mine_used", false)):
			op["kas_mine_carried"] = false
			op["kas_mine_used"] = true
			if _kas_mine_pos_ok(op, op["pos"]):
				_eq_marks().append({"kind": "kas_mine", "pos": op["pos"], "side": op["side"], "owner": op["uid"]})
		if op.get("guard_active", false):
			_clear_guard(op)
		if not bool(op.get("deployed", true)):
			continue
		var v_side := str(op["side"])
		var k_side := "B" if v_side == "A" else "A"
		var tough: bool = int(op["wounds_max"]) >= 12
		if tac_op_of(k_side).begins_with("26_"):
			Tac26.casualty(self,op,ci_killer)

		# 殉道者: a friendly operative incapacitated while contesting an objective leaves a marker there
		if tac_op_of(v_side) == "martyrs":
			for obj in state["map"]["objectives"]:
				if _op_contests_objective(op, obj):
					var ost: Dictionary = state["objectives_state"][str(obj["id"])]
					ost["martyr_" + v_side] = int(ost.get("martyr_" + v_side, 0)) + 1
					_tac_reveal(v_side)
					add_log("🕯️ 【%s】在争夺【%s】时倒下：该目标获得 1 枚殉道者标记。" % [str(op["name"]), str(obj["name"])])

		# 扫荡清理: an enemy incapacitated while contesting an objective leaves our Sweep marker on it
		if tac_op_of(k_side) == "sweep_clear":
			for obj2 in state["map"]["objectives"]:
				if _op_contests_objective(op, obj2):
					_tac_obj(str(obj2["id"]))["sweep_" + k_side] = true
					_tac_reveal(k_side)
		# 窃取情报: every incapacitated enemy leaves one of our Intel markers
		if tac_op_of(k_side) == "steal_intel":
			_eq_marks().append({"kind": "intel", "side": k_side, "pos": op["pos"]})
			_tac_reveal(k_side)
		# Anything the casualty carried drops where it fell
		for c in op.get("carried", []):
			if c["item"] == "battery":
				continue
			_eq_marks().append({"kind": str(c["item"]), "side": str(c["team"]), "pos": op["pos"]})
		op["carried"] = []

		var killer := get_op(str(op.get("killed_by", "")))
		if killer.is_empty() or str(killer["side"]) != k_side:
			continue
		# 主宰: the killer gains a Dominate token (two if the victim has 12+ wounds, V11.5 errata)
		if tac_op_of(k_side) == "dominate":
			killer["dominate_tokens"] = int(killer.get("dominate_tokens", 0)) + (2 if tough else 1)
			_tac_reveal(k_side)
			add_log("👁️ 【%s】获得 %d 枚主宰标记。" % [str(killer["name"]), 2 if tough else 1])
		# 击溃: kill made by a friendly operative within 6" of the enemy drop zone
		if tac_op_of(k_side) == "rout" and tp >= 2:
			var enemy_dz: Rect2 = state["map"]["drop_zone_a"] if v_side == "A" else state["map"]["drop_zone_b"]
			if _dist_to_rect(killer["pos"], enemy_dz) - float(killer["base_radius"]) <= 6.0:
				_tac_gain(k_side, 2 if tough else 1, 2, "在敌方降落区 6\" 内击杀【%s】" % str(op["name"]))


## 特使 (strategic gambit): may this side name an Envoy now?
func can_choose_envoy(side_id: String) -> bool:
	if not _is_strategy_turn(side_id) or tac_op_of(side_id) != "envoy":
		return false
	var tp := int(state["tp"])
	if tp < 2 or int(state["sides"][side_id].get("envoy_tp", 0)) == tp:
		return false
	return not envoy_candidates(side_id).is_empty()


func envoy_candidates(side_id: String) -> Array[Dictionary]:
	var res: Array[Dictionary] = []
	var ss: Dictionary = state["sides"][side_id]
	var prev := str(ss.get("envoy_uid", "")) if int(ss.get("envoy_tp", 0)) == int(state["tp"]) - 1 else ""
	for op in state["operatives"]:
		if str(op["side"]) == side_id and not op["incapacitated"] and str(op["uid"]) != prev:
			res.append(op)
	return res


func choose_envoy(side_id: String, uid: String) -> Dictionary:
	if not can_choose_envoy(side_id):
		return {"ok": false, "msg": "现在不能指定特使"}
	var pick := {}
	for op in envoy_candidates(side_id):
		if str(op["uid"]) == uid:
			pick = op
	if pick.is_empty():
		return {"ok": false, "msg": "不能选择该特工作为特使（上一转折点的特使不能连任）"}
	push_undo()
	var ss: Dictionary = state["sides"][side_id]
	ss["envoy_uid"] = uid
	ss["envoy_tp"] = int(state["tp"])
	for e_op in state["operatives"]:
		if str(e_op["side"]) == side_id:
			e_op["is_envoy"] = str(e_op["uid"]) == uid
	_tac_reveal(side_id)
	add_log("🕊️ 【%s】指定【%s】为本转折点的特使。" % [str(ss["name"]), str(pick["name"])])
	state["consecutive_strategy_passes"] = 0
	state["turn_side"] = "B" if side_id == "A" else "A"
	return {"ok": true}


func _score_tac_op_end_of_tp() -> void:
	var tp := int(state["tp"])
	for sid in ["A", "B"]:
		var ss: Dictionary = state["sides"][sid]
		var tac := tac_op_of(sid)
		if tac.begins_with("26_"):
			Tac26.score(self,sid,tac,tp)
			continue
		if tac == "dominate" and tp >= 3:
			# Remove tokens from friendly operatives that are not incapacitated: 1VP each, max 3 per TP
			var room := mini(3, 6 - int(ss["vp_tac"]))
			var removed := 0
			for op in state["operatives"]:
				if str(op["side"]) != sid or op["incapacitated"]:
					continue
				var take := mini(int(op.get("dominate_tokens", 0)), room - removed)
				if take > 0:
					op["dominate_tokens"] = int(op["dominate_tokens"]) - take
					removed += take
			if removed > 0:
				_tac_gain(sid, removed, 3, "移除 %d 枚主宰标记" % removed)
		elif tac == "martyrs" and tp >= 2:
			# Remove markers from objectives friendly operatives contest: 1VP each, 2VP if also controlled
			var key: String = "martyr_" + str(sid)
			var apl_key := "apl_a" if sid == "A" else "apl_b"
			var left := mini(2, 6 - int(ss["vp_tac"]))
			for want in [2, 1]:
				for oid in state["objectives_state"].keys():
					var ost: Dictionary = state["objectives_state"][oid]
					var worth := 2 if str(ost["controlled_by"]) == sid else 1
					while left > 0 and worth == want and int(ost.get(key, 0)) > 0 and int(ost[apl_key]) > 0:
						ost[key] = int(ost[key]) - 1
						left -= _tac_gain(sid, mini(worth, left), 2, "移除【%s】上的殉道者标记" % str(oid).to_upper())
		elif tac == "envoy" and tp >= 2 and int(ss.get("envoy_tp", 0)) == tp:
			var env := get_op(str(ss.get("envoy_uid", "")))
			if not env.is_empty() and not env["incapacitated"] and _wholly_in_enemy_territory(env) \
					and KTGeometry.is_in_enemy_control_range(env, env["pos"], state).is_empty():
				var unhurt: bool = not bool(env.get("damaged_tp", false))
				_tac_gain(sid, 2 if unhurt else 1, 0, "特使【%s】完全位于敌方领地%s" % [str(env["name"]), "且本转折点未受伤害" if unhurt else ""])
		_score_tac_op_extended(str(sid), tac, tp)
		if tp >= 4 and not tac.is_empty() and not bool(ss.get("tac_revealed", false)):
			_tac_reveal(sid)


# ==============================================================================
# UNIVERSAL EQUIPMENT (rulebook p.98-103) + pre-battle equipment set-up (p.106 step 3:
# starting with the initiative player, players alternate setting up ONE item at a time).
# Option text lives in data/core/universal_equipment.json.
# ==============================================================================

static var _uni_catalog: Array = []

const MINE_RADIUS := 0.4
const SMOKE_RADIUS := 1.4
## Selected option id -> items to set up before the battle.
const EQ_DEPLOYABLES := {
	"UNI-EQ-ammocache": {"kind": "ammo_cache", "count": 1},
	"UNI-EQ-razorwire": {"kind": "razor_wire", "count": 1},
	"UNI-EQ-comms": {"kind": "comms", "count": 1},
	"UNI-EQ-mines": {"kind": "mine", "count": 1},
	"UNI-EQ-lightbarricades": {"kind": "light_barricade", "count": 2},
	"UNI-EQ-heavybarricade": {"kind": "heavy_barricade", "count": 1},
	"UNI-EQ-ladders": {"kind": "ladder", "count": 2},
	"UNI-EQ-portablebarricade": {"kind": "portable_barricade", "count": 1},
}
## Footprints in inches (校注 p.98-102; markers = 20mm circle with MINE_RADIUS).
const EQ_ITEM_SPECS := {
	"ammo_cache": {"name": "弹药储备", "size": Vector2(0.8, 0.8), "terrain": "", "height": 0.0},
	"razor_wire": {"name": "铁丝网", "size": Vector2(2.9, 0.6), "terrain": "razor_wire", "height": 1.5},
	"comms": {"name": "通讯装置", "size": Vector2(0.8, 0.8), "terrain": "", "height": 0.0},
	"mine": {"name": "地雷", "size": Vector2(0.8, 0.8), "terrain": "", "height": 0.0},
	"light_barricade": {"name": "轻型掩体", "size": Vector2(2.0, 0.3), "terrain": "light", "height": 1.0},
	"heavy_barricade": {"name": "重型掩体", "size": Vector2(1.5, 0.7), "terrain": "heavy_low", "height": 1.9},
	"ladder": {"name": "爬梯", "size": Vector2(0.8, 0.8), "terrain": "", "height": 0.0},
	"portable_barricade": {"name": "可移动掩体", "size": Vector2(1.0, 0.7), "terrain": "light", "height": 1.6},
}


static func universal_equipment_options() -> Array:
	if _uni_catalog.is_empty():
		var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://data/core/universal_equipment.json"))
		if typeof(parsed) == TYPE_DICTIONARY:
			_uni_catalog = parsed.get("options", [])
	return _uni_catalog


static func equipment_item_name(kind: String) -> String:
	return str(EQ_ITEM_SPECS[kind]["name"])


static func equipment_height(kind: String) -> float:
	return float(EQ_ITEM_SPECS[kind]["height"])


## Axis-aligned footprint centred on `pos`; `rot` turns it 90 degrees.
static func equipment_rect(kind: String, pos: Vector2, rot: bool) -> Rect2:
	var sz: Vector2 = EQ_ITEM_SPECS[kind]["size"]
	if rot:
		sz = Vector2(sz.y, sz.x)
	return Rect2(pos - sz * 0.5, sz)


func eq_deploy_side() -> String:
	return str(state.get("eq_deploy", {}).get("turn_side", ""))


func eq_pending(side_id: String) -> Array:
	return state.get("eq_deploy", {}).get("pending", {}).get(side_id, [])


## A side's territory: its half of the killzone.
func territory_rect(side_id: String) -> Rect2:
	return KTGeometry.territory_rect(side_id, state["map"])


## Area an item must be wholly inside: own territory, or within 4" of own drop zone (heavy barricade).
func equipment_zone(side_id: String, kind: String) -> Rect2:
	if kind == "heavy_barricade":
		var own: Rect2 = state["map"]["drop_zone_a"] if side_id == "A" else state["map"]["drop_zone_b"]
		return own.grow(4.0).intersection(Rect2(0.0, 0.0, float(state["map"]["width"]), float(state["map"]["height"])))
	return territory_rect(side_id)


func validate_equipment_pos(side_id: String, kind: String, pos: Vector2, rot: bool) -> Dictionary:
	if not EQ_ITEM_SPECS.has(kind):
		return {"ok": false, "reason": "未知装备"}
	var spec: Dictionary = EQ_ITEM_SPECS[kind]
	var is_marker: bool = str(spec["terrain"]) == ""
	var can_cover_objective := kind in ["razor_wire", "light_barricade", "heavy_barricade"]
	var rect := equipment_rect(kind, pos, rot)
	if not equipment_zone(side_id, kind).encloses(rect):
		return {"ok": false, "reason": "必须完全位于己方降落区 4\" 内" if kind == "heavy_barricade" else "必须完全位于己方领地内"}
	if not is_marker or kind in ["ladder", "mine"]:
		# Shortest edge-to-edge distance, including diagonal corners.
		for feature: Dictionary in state["map"].get("passage_features", {}).values():
			var opening: Rect2 = feature["blocker"]["rect"]
			var gap := (opening.get_center() - rect.get_center()).abs() - (opening.size + rect.size) * 0.5
			var clearance := KTGeometry.point_to_rect_distance(pos, opening) - MINE_RADIUS if is_marker else gap.max(Vector2.ZERO).length()
			if clearance <= 2.0 + 0.00001:
				return {"ok": false, "reason": "装备任一点须距舱门和破拆门超过 2″"}
	for obj in state["map"]["objectives"]:
		var o_pos: Vector2 = obj["pos"]
		if kind == "mine":
			if o_pos.distance_to(pos) - MINE_RADIUS - 0.79 < 2.0:
				return {"ok": false, "reason": "地雷须位于其他标识 2\" 外"}
		elif is_marker:
			if o_pos.distance_to(pos) < MINE_RADIUS + 0.79:
				return {"ok": false, "reason": "不能压住目标标识"}
		elif not can_cover_objective and KTGeometry.point_to_rect_distance(o_pos, rect) < 0.79:
			return {"ok": false, "reason": "不能压住目标标识"}
	var near_climbable := false
	for t in state["map"]["terrains"]:
		var tr: Rect2 = t["rect"]
		var tk := str(t.get("kind", ""))
		if kind == "ladder":
			if (tk == "vantage" or KTGeometry.is_impassable_terrain(t)) and tr.has_point(pos):
				return {"ok": false, "reason": "爬梯不能放在制高点或不可通行地形内部"}
			if bool(t.get("equipment", false)) and KTGeometry.point_to_rect_distance(pos, tr) - MINE_RADIUS < 2.0:
				return {"ok": false, "reason": "爬梯须位于其他装备地形 2\" 外"}
			if tk in ["heavy_wall", "vantage"] and float(t.get("elevation", 0.0)) >= 2.0:
				if KTGeometry.point_to_rect_distance(pos, tr) <= 0.35:
					near_climbable = true
		elif is_marker:
			if KTGeometry.is_impassable_terrain(t) and KTGeometry.circle_intersects_rect(pos, MINE_RADIUS, tr):
				return {"ok": false, "reason": "不能放在地形上"}
		else:
			if rect.intersects(tr):
				return {"ok": false, "reason": "须放在杀戮区地面上，不能与地形重叠"}
			if bool(t.get("equipment", false)) and rect.grow(2.0).intersects(tr):
				return {"ok": false, "reason": "须位于其他装备地形 2\" 外"}
	if kind == "ladder" and not near_climbable:
		return {"ok": false, "reason": "爬梯须靠在至少 2\" 高的重型墙体或制高点地形旁"}
	if is_marker:
		for m in state.get("eq_markers", []):
			var mp: Vector2 = m["pos"]
			var mk := str(m.get("kind", ""))
			if kind == "mine" or mk == "mine":
				if mp.distance_to(pos) - 2.0 * MINE_RADIUS < 2.0:
					return {"ok": false, "reason": "地雷与其他标识须相距 2\" 以上"}
			elif kind == "ladder" and mk == "ladder":
				if mp.distance_to(pos) - 2.0 * MINE_RADIUS < 2.0:
					return {"ok": false, "reason": "爬梯须位于其他爬梯 2\" 外"}
			if mp.distance_to(pos) < 2.0 * MINE_RADIUS:
				return {"ok": false, "reason": "不能与其他标识重叠"}
	return {"ok": true, "reason": ""}


## Called at the end of _begin_deploy(): if anybody took equipment that is set up before the battle,
## the EQDEPLOY phase runs before operatives are deployed.
func _begin_equipment_deploy() -> void:
	var pending := {"A": [], "B": []}
	var has_any := false
	for sid in ["A", "B"]:
		for eid in state["setup"]["equipment"][sid]:
			if EQ_DEPLOYABLES.has(str(eid)):
				var dd: Dictionary = EQ_DEPLOYABLES[str(eid)]
				for _i in range(int(dd["count"])):
					(pending[sid] as Array).append(str(dd["kind"]))
					has_any = true
	if not has_any:
		return
	var first := str(state["setup"]["first_side"])
	var turn := first if not (pending[first] as Array).is_empty() else ("B" if first == "A" else "A")
	state["phase"] = "EQDEPLOY"
	state["eq_deploy"] = {"turn_side": turn, "pending": pending, "placed": 0}
	state["turn_side"] = turn
	add_log("🧱 部署特工之前，双方从【%s】开始轮流部署战前装备（每次一件）。" % str(state["sides"][turn]["name"]))


func deploy_equipment(side_id: String, kind: String, pos: Vector2, rot: bool) -> Dictionary:
	if str(state["phase"]) != "EQDEPLOY" or side_id != eq_deploy_side():
		return {"ok": false, "msg": "现在不是该方部署装备"}
	if not eq_pending(side_id).has(kind):
		return {"ok": false, "msg": "没有待部署的这件装备"}
	var chk := validate_equipment_pos(side_id, kind, pos, rot)
	if not bool(chk["ok"]):
		return {"ok": false, "msg": str(chk["reason"])}
	push_undo()
	var d: Dictionary = state["eq_deploy"]
	(d["pending"][side_id] as Array).erase(kind)
	var spec: Dictionary = EQ_ITEM_SPECS[kind]
	if str(spec["terrain"]) == "":
		if not state.has("eq_markers"):
			state["eq_markers"] = []
		state["eq_markers"].append({"kind": kind, "side": side_id, "pos": pos})
	else:
		var terr_entry := {
			"id": "eq_%s_%s_%d" % [side_id, kind, int(d["placed"])],
			"name": str(spec["name"]),
			"kind": str(spec["terrain"]),
			"elevation": float(spec["height"]),
			"blocks_los_ground": kind == "heavy_barricade",
			"rect": equipment_rect(kind, pos, rot),
			"parent": "",
			"equipment": true,
			"side": side_id,
		}
		if kind == "portable_barricade":
			terr_entry["portable"] = true
		state["map"]["terrains"].append(terr_entry)
		_touch_terrain(state["map"])
	d["placed"] = int(d["placed"]) + 1
	add_log("🧱 【%s】部署【%s】于 (%.1f\", %.1f\")。" % [str(state["sides"][side_id]["name"]), str(spec["name"]), pos.x, pos.y])
	_eq_advance(side_id)
	return {"ok": true, "msg": "", "kind": kind, "pos": pos}


## Setting equipment up is optional ("您可以"): discard whatever this side has left.
func skip_equipment_deploy(side_id: String) -> Dictionary:
	if str(state["phase"]) != "EQDEPLOY" or side_id != eq_deploy_side():
		return {"ok": false, "msg": "现在不是该方部署装备"}
	push_undo()
	(state["eq_deploy"]["pending"][side_id] as Array).clear()
	add_log("🧱 【%s】放弃部署剩余装备。" % str(state["sides"][side_id]["name"]))
	_eq_advance(side_id)
	return {"ok": true, "msg": ""}


func _eq_advance(side_id: String) -> void:
	var other := "B" if side_id == "A" else "A"
	var d: Dictionary = state["eq_deploy"]
	if not (d["pending"][other] as Array).is_empty():
		d["turn_side"] = other
	elif (d["pending"][side_id] as Array).is_empty():
		state.erase("eq_deploy")
		state["phase"] = "DEPLOY"
		state["turn_side"] = str(state["deploy"]["turn_side"])
		add_log("📍 装备部署完毕。【%s】先部署特工。" % str(state["sides"][state["turn_side"]]["name"]))
		return
	state["turn_side"] = str(d["turn_side"])


## AI placement: barricades just in front of own drop zone (parallel to it), the mine a little further out,
## and ladders along climbable heavy walls / vantage structures inside own territory.
func ai_equipment_spot(side_id: String, kind: String) -> Dictionary:
	if kind == "ladder":
		var terr_zone := territory_rect(side_id)
		for t in state["map"]["terrains"]:
			var tk := str(t.get("kind", ""))
			if not (tk in ["heavy_wall", "vantage"]) or float(t.get("elevation", 0.0)) < 2.0:
				continue
			var tr: Rect2 = t["rect"]
			if not terr_zone.intersects(tr.grow(0.5)):
				continue
			# Probe points 0.2" outside each of the 4 edges of this climbable structure
			var samples: Array[Vector2] = []
			for frac_v in [0.5, 0.25, 0.75, 0.15, 0.85]:
				var frac_i: float = float(frac_v)
				var px: float = tr.position.x + tr.size.x * frac_i
				var py: float = tr.position.y + tr.size.y * frac_i
				samples.append(Vector2(px, tr.position.y - 0.2))
				samples.append(Vector2(px, tr.end.y + 0.2))
				samples.append(Vector2(tr.position.x - 0.2, py))
				samples.append(Vector2(tr.end.x + 0.2, py))
			for cand_l in samples:
				if bool(validate_equipment_pos(side_id, kind, cand_l, false)["ok"]):
					return {"ok": true, "pos": cand_l, "rot": false}
		return {"ok": false}
	var own: Rect2 = state["map"]["drop_zone_a"] if side_id == "A" else state["map"]["drop_zone_b"]
	var horizontal := own.size.x >= own.size.y
	var w := float(state["map"]["width"])
	var h := float(state["map"]["height"])
	var c := own.get_center()
	var inward := 1.0
	var edge := 0.0
	if horizontal:
		inward = 1.0 if c.y < h * 0.5 else -1.0
		edge = own.end.y if inward > 0.0 else own.position.y
	else:
		inward = 1.0 if c.x < w * 0.5 else -1.0
		edge = own.end.x if inward > 0.0 else own.position.x
	var depth := 2.6 if kind == "mine" else 1.2
	var rot := not horizontal
	var long_len := own.size.x if horizontal else own.size.y
	var n_done := int(state.get("eq_deploy", {}).get("placed", 0))
	for attempt in range(80):
		var frac := fposmod(0.5 + 0.21 * float(n_done) + 0.137 * float(attempt), 1.0)
		var along := 1.5 + frac * (long_len - 3.0)
		var dd := depth + 0.4 * float(attempt % 4)
		var cand := Vector2(own.position.x + along, edge + inward * dd) if horizontal else Vector2(edge + inward * dd, own.position.y + along)
		if bool(validate_equipment_pos(side_id, kind, cand, rot)["ok"]):
			return {"ok": true, "pos": cand, "rot": rot}
	return {"ok": false}


func ai_eq_deploy_next() -> Dictionary:
	var side := eq_deploy_side()
	if side.is_empty() or str(state["phase"]) != "EQDEPLOY":
		return {"ok": false}
	var pend := eq_pending(side)
	if pend.is_empty():
		return {"ok": false}
	var kind := str(pend[0])
	var spot := ai_equipment_spot(side, kind)
	if not bool(spot["ok"]):
		push_undo()
		pend.erase(kind)
		add_log("🧱 【%s】找不到合法位置，放弃部署【%s】。" % [str(state["sides"][side]["name"]), equipment_item_name(kind)])
		_eq_advance(side)
		return {"ok": true, "skipped": true, "kind": kind}
	return deploy_equipment(side, kind, spot["pos"], bool(spot["rot"]))


## 地雷: the first time the marker is within an operative's control range (1", visible; friend or
## foe), remove it and inflict D3+3 damage on that operative. Returns true if a mine went off.
func _mine_check(op: Dictionary, pos: Vector2) -> bool:
	var marks: Array = state.get("eq_markers", [])
	var terrains: Array = state["map"]["terrains"]
	var z := KTGeometry.elevation_at(pos, terrains)
	for i in range(marks.size()):
		var m: Dictionary = marks[i]
		var kind: String = m["kind"]
		if kind not in ["mine", "kas_mine"] or (kind == "kas_mine" and m["owner"] == op["uid"]):
			continue
		var mp: Vector2 = m["pos"]
		# The marker lies on whatever floor it was set up on (a mine inside a vantage footprint sits
		# on the deck, exactly as an operative standing there would).
		var mz := KTGeometry.elevation_at(mp, terrains)
		if KTGeometry.in_control_range_at(pos, float(op["base_radius"]), z, mp, MINE_RADIUS, mz, terrains):
			marks.remove_at(i)
			var mine_rolls := Dice.pool(rng, 2 if kind == "kas_mine" else 1, 6 if kind == "kas_mine" else 3,
				"热熔地雷" if kind == "kas_mine" else "地雷", op, "掷骰合计 +3 点伤害。", "", m.get("side",""))
			var dmg := int(mine_rolls.reduce(func(a,b): return a+b)) + 3
			Dice.result(rng, "基础伤害 %d" % dmg)
			var before_m: int = int(op["wounds_cur"])
			if kind == "kas_mine":
				op["kas_mine_interrupted"] = true
				op["pos"] = pos
			dmg = kasrkin_before_damage(op, dmg, {}, str(m.get("owner", "")))
			op["wounds_cur"] = maxi(0, before_m - dmg)
			var lost_m: int = before_m - int(op["wounds_cur"])
			add_log("💥 【%s】触发%s，受到 %d 点伤害（剩余 %d/%d）！" % [op["name"], "热熔地雷" if kind == "kas_mine" else "地雷", dmg, op["wounds_cur"], op["wounds_max"]])
			_trigger_grandfathers_blessing(op, lost_m)
			if int(op["wounds_cur"]) <= 0:
				op["incapacitated"] = true
				if kind == "kas_mine":
					op["killed_by"] = m["owner"]
				add_log("💀 【%s】被地雷炸倒！" % str(op["name"]))
			return true
	return false


func _kas_mine_pos_ok(op: Dictionary, pos: Vector2) -> bool:
	if not _kas_board_point(pos) or not _op_reaches_marker(op, pos):
		return false
	for enemy: Dictionary in state["operatives"]:
		if enemy["side"] != op["side"] and _on_board(enemy) and _op_reaches_marker(enemy, pos):
			return false
	return true


func _kas_mine_index(op: Dictionary) -> int:
	var marks := _eq_marks()
	for i in marks.size():
		if marks[i].get("kind") == "kas_mine" and marks[i]["owner"] == op["uid"] and _op_reaches_marker(op, marks[i]["pos"]):
			return i
	return -1


## Plague Marine Champion: Grandfather's Blessing (慈父赐福) — whenever a poisoned enemy within 7" loses wounds,
## heal up to that amount (max 3 per TP, while Champion is not incapacitated; CHAOS-PM.json errata).
func _trigger_grandfathers_blessing(victim: Dictionary, lost: int) -> void:
	if lost <= 0 or not bool(victim.get("poisoned", false)):
		return
	var terrains_g: Array = state["map"]["terrains"]
	var z_v := KTGeometry.elevation_at(victim["pos"], terrains_g)
	for op in state["operatives"]:
		if not bool(op["incapacitated"]) and bool(op.get("deployed", true)) and str(op["op_id"]) == "pm_champion" and str(op["side"]) != str(victim["side"]):
			var z_c := KTGeometry.elevation_at(op["pos"], terrains_g)
			var d := KTGeometry.edge_distance_3d(op["pos"], float(op["base_radius"]), z_c, victim["pos"], float(victim["base_radius"]), z_v)
			var healed_tp := int(op.get("blessing_healed_tp", 0))
			if d <= 7.05 and healed_tp < 3 and int(op["wounds_cur"]) < int(op["wounds_max"]):
				var can_heal := mini(lost, mini(3 - healed_tp, int(op["wounds_max"]) - int(op["wounds_cur"])))
				if can_heal > 0:
					op["wounds_cur"] = int(op["wounds_cur"]) + can_heal
					op["blessing_healed_tp"] = healed_tp + can_heal
					add_log("💚 慈父赐福：瘟疫勇士吸收疫病恢复 +%d 耐伤！" % can_heal)


## Walk a move path; mines go off where the operative first comes within range. Returns where the
## operative ends up (the blast point if it was incapacitated on the way).
func _walk_through_mines(op: Dictionary, waypoints: Array[Vector2]) -> Vector2:
	var last: Vector2 = waypoints[waypoints.size() - 1]
	if (state.get("eq_markers", []) as Array).is_empty():
		return last
	for i in range(1, waypoints.size()):
		var a: Vector2 = waypoints[i - 1]
		var b: Vector2 = waypoints[i]
		var steps := maxi(1, int(ceil(a.distance_to(b) / 0.25)))
		for s in range(1, steps + 1):
			var p := a.lerp(b, float(s) / float(steps))
			if _mine_check(op, p):
				if op["incapacitated"]:
					return p
				if op.get("kas_mine_interrupted", false):
					var landing := _kas_nearest_landing(op, p, a)
					var actual_path: Array[Vector2] = waypoints.slice(0, i)
					actual_path.append(landing)
					var moved := 0.0
					for segment in range(1, actual_path.size()):
						moved += ceilf(maxf(0.0, actual_path[segment].distance_to(actual_path[segment - 1]) - 0.0001))
					op["kas_mine_partial_cost"] = moved + KTGeometry._open_passage_crossing_cost(state["map"].get("open_passages", []), actual_path)
					return landing
	return last


func _kas_nearest_landing(op: Dictionary, point: Vector2, fallback: Vector2) -> Vector2:
	if KTGeometry.is_valid_stand_pos(point, op["base_radius"], op["uid"], state)["ok"]:
		return point
	for ring in range(1, 65):
		for direction in range(32):
			var pos := point + Vector2.RIGHT.rotated(TAU * direction / 32.0) * (ring * 0.05)
			if KTGeometry.is_valid_stand_pos(pos, op["base_radius"], op["uid"], state)["ok"]:
				return pos
	return fallback


func _find_contact_portable_barricade_idx(op: Dictionary) -> int:
	var terrains: Array = state["map"]["terrains"]
	var op_pos: Vector2 = op["pos"]
	var r := float(op["base_radius"])
	var best_idx := -1
	var best_d := 999.0
	for i in range(terrains.size()):
		var t: Dictionary = terrains[i]
		if not bool(t.get("portable", false)):
			continue
		var d := KTGeometry.point_to_rect_distance(op_pos, t["rect"]) - r
		if d <= 0.25 and d < best_d:
			best_d = d
			best_idx = i
	return best_idx


func _has_deployed_ammo_cache(side_id: String) -> bool:
	for m in state.get("eq_markers", []):
		if str(m.get("kind", "")) == "ammo_cache" and str(m.get("side", "")) == side_id:
			return true
	return false


func _find_usable_ammo_cache(op: Dictionary) -> Dictionary:
	if not _servo_armed(op) and not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty():
		return {}
	var terrains: Array = state["map"]["terrains"]
	var op_pos: Vector2 = op["pos"]
	var op_r := float(op["base_radius"])
	var op_z := KTGeometry.elevation_at(op_pos, terrains)
	var tp := int(state["tp"])
	var side_id := str(op["side"])
	for m in state.get("eq_markers", []):
		var md: Dictionary = m
		if str(md.get("kind", "")) != "ammo_cache" or str(md.get("side", "")) != side_id:
			continue
		if int(md.get("used_tp", 0)) == tp:
			continue
		var mp: Vector2 = md["pos"]
		var mz := KTGeometry.elevation_at(mp, terrains)
		if not KTGeometry.in_control_range_at(op_pos, op_r, op_z, mp, MINE_RADIUS, mz, terrains):
			continue
		var friendly_apl := 0
		var enemy_apl := 0
		for other in state["operatives"]:
			if not _on_board(other):
				continue
			var o_pos: Vector2 = other["pos"]
			var o_r := float(other["base_radius"])
			var o_z := KTGeometry.elevation_at(o_pos, terrains)
			if KTGeometry.in_control_range_at(o_pos, o_r, o_z, mp, MINE_RADIUS, mz, terrains):
				var eff_o: int = _op_apl(other, true)
				if str(other["side"]) == side_id:
					friendly_apl += eff_o
				else:
					enemy_apl += eff_o
		if friendly_apl > enemy_apl:
			return md
	return {}


# ==============================================================================
# TAC OPS, part 2: 侧翼 / 插旗 / 放置装置 / 回收 / 扫荡清理 / 追踪敌军 / 敌情 / 窃取情报
# Card text: data/core/tac_ops.json. Sweep & Clear scoring follows the V11.5 errata (rulebook p.111).
# Mission actions and scoring start in turning point 2 (card default).
# ==============================================================================

const _TAC_PROBE_WEAPON := {"id": "tac_probe", "name": "", "kind": "ranged", "attacks": 0, "hit": 6, "normal_dmg": 0, "crit_dmg": 0, "rules": {}}
const FLANK_CN := {"west": "西", "east": "东", "north": "北", "south": "南"}


func _on_board(op: Dictionary) -> bool:
	var p: Vector2 = op["pos"]
	return not bool(op["incapacitated"]) and bool(op.get("deployed", true)) and p.x >= 0.0 and p.y >= 0.0


func _op_apl(op: Dictionary, for_marker: bool = false) -> int:
	if for_marker and op.get("hoa_intimidated_tp", 0) == state["tp"]:
		return 0
	var eff := KTCombat.effective_apl(op, state)
	# CHAOS-PM Icon Bearer: treat APL as 1 higher when determining control of ANY marker (cumulative with mods).
	if for_marker and str(op["op_id"]) in ["pm_icon_bearer", "ci_censor", "ld_ancient"]:
		eff += 1
	return eff


func _tac_obj(oid: String) -> Dictionary:
	var ost: Dictionary = state["objectives_state"][oid]
	if not ost.has("tac"):
		ost["tac"] = {}
	var t: Dictionary = ost["tac"]
	return t


func _tac_side(side_id: String) -> Dictionary:
	var ss: Dictionary = state["sides"][side_id]
	if not ss.has("tac_state"):
		ss["tac_state"] = {}
	var t: Dictionary = ss["tac_state"]
	return t


func _eq_marks() -> Array:
	if not state.has("eq_markers"):
		state["eq_markers"] = []
	var m: Array = state["eq_markers"]
	return m


## The killzone is split into two flanks by the line that runs from one drop zone to the other
## through the centre (perpendicular to the line that separates the two territories).
func flank_definition() -> Dictionary:
	var own: Rect2 = state["map"]["drop_zone_a"]
	var w := float(state["map"]["width"])
	var h := float(state["map"]["height"])
	if own.size.x >= own.size.y:
		return {"axis": "x", "line": w * 0.5, "flanks": ["west", "east"]}
	return {"axis": "y", "line": h * 0.5, "flanks": ["north", "south"]}


## Flank a base is wholly within ("" when it straddles the dividing line).
func flank_of(pos: Vector2, radius: float) -> String:
	var fd := flank_definition()
	var names: Array = fd["flanks"]
	var line := float(fd["line"])
	var v: float = pos.x if str(fd["axis"]) == "x" else pos.y
	if v + radius <= line:
		return str(names[0])
	if v - radius >= line:
		return str(names[1])
	return ""


func _pos_in_enemy_territory(side_id: String, pos: Vector2, radius: float) -> bool:
	if pos.x < 0.0 or pos.y < 0.0:
		return false
	var et := territory_rect("B" if side_id == "A" else "A")
	return et.grow(0.001).encloses(Rect2(pos - Vector2(radius, radius), Vector2(radius, radius) * 2.0))


## Side whose operatives (wholly within the flank AND wholly within enemy territory) have the higher total APL.
func flank_controller(flank: String) -> String:
	var apl := {"A": 0, "B": 0}
	for o in state["operatives"]:
		var od: Dictionary = o
		if not _on_board(od):
			continue
		var p: Vector2 = od["pos"]
		var r := float(od["base_radius"])
		var sd := str(od["side"])
		if flank_of(p, r) == flank and _pos_in_enemy_territory(sd, p, r):
			apl[sd] = int(apl[sd]) + _op_apl(od)
	if int(apl["A"]) > int(apl["B"]):
		return "A"
	if int(apl["B"]) > int(apl["A"]):
		return "B"
	return ""


## "A" / "B" = objective inside that side's territory, "" = on the centre line.
func objective_owner(obj: Dictionary) -> String:
	var p: Vector2 = obj["pos"]
	var w := float(state["map"]["width"])
	var h := float(state["map"]["height"])
	var ta := territory_rect("A")
	var off: float = (p.y - h * 0.5) if ta.size.x >= w - 0.01 else (p.x - w * 0.5)
	if absf(off) < 0.5:
		return ""
	return "A" if ta.has_point(p) else "B"


## Objective this operative contests and its side controls ("" if none).
func _controlled_objective_of(op: Dictionary) -> String:
	for obj in state["map"]["objectives"]:
		var oid := str(obj["id"])
		if _op_contests_objective(op, obj) and str(state["objectives_state"][oid]["controlled_by"]) == str(op["side"]):
			return oid
	return ""


## Total APL per side of the operatives that have the marker at `pos` within control range.
func _marker_apl(pos: Vector2, ignored_uid: String = "", exclude_engaged := "") -> Dictionary:
	var terrains: Array = state["map"]["terrains"]
	var mz := KTGeometry.elevation_at(pos, terrains)
	var res := {"A": 0, "B": 0}
	var contestants: Array[Dictionary] = []
	for o in state["operatives"]:
		var od: Dictionary = o
		if od["uid"] == ignored_uid or not _on_board(od):
			continue
		if od.side == exclude_engaged and not Tac26.free_of_enemy(self,od):
			continue
		var op_pos: Vector2 = od["pos"]
		var oz := KTGeometry.elevation_at(op_pos, terrains)
		if KTGeometry.in_control_range_at(op_pos, float(od["base_radius"]), oz, pos, MINE_RADIUS, mz, terrains):
			var sd := str(od["side"])
			res[sd] = int(res[sd]) + _op_apl(od, true)
			contestants.append(od)
	for side: String in ["A", "B"]:
		res[side] = maxi(0, int(res[side]) - Celestian.marker_penalty(state, contestants, side, ignored_uid))
	for side: String in ["A", "B"]:
		if int(res["A"]) == 2 and int(res["B"]) == 2:
			var tie: Dictionary = state["sides"][side].get("kas_ties", {})
			if tie.get("pos") == pos and tie.get("type") == "mission" and tie.get("active") == state["active_op_uid"]:
				res[side] = 3
	return res


func _op_reaches_marker(op: Dictionary, pos: Vector2) -> bool:
	var terrains: Array = state["map"]["terrains"]
	var op_pos: Vector2 = op["pos"]
	return KTGeometry.in_control_range_at(op_pos, float(op["base_radius"]), KTGeometry.elevation_at(op_pos, terrains), pos, MINE_RADIUS, KTGeometry.elevation_at(pos, terrains), terrains)


func _banner_spot_check(op: Dictionary) -> Dictionary:
	var sid := str(op["side"])
	var tac_state: Dictionary = state["sides"][sid].get("tac_state", {})
	if bool(tac_state.get("banner_used", false)):
		return {"ok": false, "reason": "本场战斗已经插过旗（只能插旗一次）"}
	var p: Vector2 = op["pos"]
	if not _pos_in_enemy_territory(sid, p, MINE_RADIUS):
		return {"ok": false, "reason": "旗帜须完全位于对手领地内"}
	return {"ok": true, "reason": ""}


func _banner_marker_vp(side_id: String, pos: Vector2, ignored_uid: String = "") -> int:
	if not _pos_in_enemy_territory(side_id, pos, MINE_RADIUS):
		return 0
	var other := "B" if side_id == "A" else "A"
	var apl := _marker_apl(pos, ignored_uid)
	if int(apl[side_id]) <= int(apl[other]):
		return 0
	return 2 if int(apl[other]) == 0 else 1


## Carry limit: at most 2 Intel markers, or 1 Intel marker + 1 other marker.
func _can_carry(op: Dictionary, item: String) -> bool:
	var carried: Array = op.get("carried", [])
	if carried.size() >= 2:
		return false
	if item == "intel":
		return true
	for c in carried:
		if str(c["item"]) != "intel":
			return false
	return true


func _carried_count(side_id: String, item: String, ignored_uid: String = "") -> int:
	var n := 0
	for o in state["operatives"]:
		var od: Dictionary = o
		if od["uid"] == ignored_uid or str(od["side"]) != side_id or not _on_board(od):
			continue
		for c in od.get("carried", []):
			if str(c["item"]) == item and str(c["team"]) == side_id:
				n += 1
	return n


## Index of a friendly Intel / Retrieval marker this operative's side controls and can pick up (-1 if none).
func _pickup_marker_index(op: Dictionary) -> int:
	var sid := str(op["side"])
	var other := "B" if sid == "A" else "A"
	var marks: Array = state.get("eq_markers", [])
	for i in range(marks.size()):
		var m: Dictionary = marks[i]
		var mk := str(m.get("kind", ""))
		if mk in ["intel", "retrieval", "key"] and str(m["side"]) == sid and _can_carry(op, mk) and _op_reaches_marker(op, m["pos"]):
			var apl := _marker_apl(m["pos"])
			if int(apl[sid]) > int(apl[other]):
				return i
	return -1


## Index of an enemy banner this operative's side controls (-1 if none).
func _banner_grab_index(op: Dictionary) -> int:
	var sid := str(op["side"])
	var other := "B" if sid == "A" else "A"
	var marks: Array = state.get("eq_markers", [])
	for i in range(marks.size()):
		var m: Dictionary = marks[i]
		if str(m.get("kind", "")) != "banner" or str(m["side"]) == sid:
			continue
		if not _op_reaches_marker(op, m["pos"]) or not _can_carry(op, "banner"):
			continue
		var apl := _marker_apl(m["pos"])
		if int(apl[sid]) > int(apl[other]):
			return i
	return -1


## 敌情: ready enemy operatives visible to and more than 6" from this operative.
func surveil_targets(op: Dictionary) -> Array[Dictionary]:
	var res: Array[Dictionary] = []
	var sid := str(op["side"])
	var terrains: Array = state["map"]["terrains"]
	var op_pos: Vector2 = op["pos"]
	var op_r := float(op["base_radius"])
	var op_z := KTGeometry.elevation_at(op_pos, terrains)
	for o in state["operatives"]:
		var od: Dictionary = o
		if not _on_board(od) or str(od["side"]) == sid or not bool(od["ready"]):
			continue
		if (od.get("surveilled_by", []) as Array).has(sid):
			continue
		var t_pos: Vector2 = od["pos"]
		var t_r := float(od["base_radius"])
		var t_z := KTGeometry.elevation_at(t_pos, terrains)
		if KTGeometry.edge_distance_3d(op_pos, op_r, op_z, t_pos, t_r, t_z) <= 6.0:
			continue
		if KTGeometry.has_visibility(op_pos, op_r, op_z, t_pos, t_r, t_z, terrains):
			res.append(od)
	return res


## 追踪敌军: enemy operatives that are outside every friendly control range, within 6" of a friendly
## Conceal-order operative that could target them while not being a valid target for them.
func tracked_enemies(side_id: String) -> Array[Dictionary]:
	var res: Array[Dictionary] = []
	var terrains: Array = state["map"]["terrains"]
	for t in state["operatives"]:
		var td: Dictionary = t
		if not _on_board(td) or str(td["side"]) == side_id:
			continue
		var t_pos: Vector2 = td["pos"]
		var t_r := float(td["base_radius"])
		var t_z := KTGeometry.elevation_at(t_pos, terrains)
		var in_cr := false
		var tracked := false
		for f in state["operatives"]:
			var fd: Dictionary = f
			if not _on_board(fd) or str(fd["side"]) != side_id:
				continue
			var f_pos: Vector2 = fd["pos"]
			var f_r := float(fd["base_radius"])
			var f_z := KTGeometry.elevation_at(f_pos, terrains)
			if KTGeometry.in_control_range_at(f_pos, f_r, f_z, t_pos, t_r, t_z, terrains):
				in_cr = true
				break
			if tracked or str(fd["order"]) != "conceal":
				continue
			if KTGeometry.edge_distance_3d(f_pos, f_r, f_z, t_pos, t_r, t_z) > 6.001:
				continue
			if not bool(KTGeometry.evaluate_shot(fd, td, _TAC_PROBE_WEAPON, state).get("valid", false)):
				continue
			if bool(KTGeometry.evaluate_shot(td, fd, _TAC_PROBE_WEAPON, state).get("valid", false)):
				continue
			tracked = true
		if tracked and not in_cr:
			res.append(td)
	return res


## Enemy operatives a targeted unique action may pick.
func unique_action_targets(op: Dictionary, ability_id: String) -> Array[Dictionary]:
	if ability_id in ["ci_soul_mentor", "ci_recount_deeds"]:
		return ci_action_targets(op, ability_id)
	if ability_id == "eq_stun":
		return stun_targets(op)
	if ability_id == "tac_26_intercept":
		return Tac26.targets(self,op)
	if ability_id == "tac_surveil":
		return surveil_targets(op)
	if ability_id in ["kas_vox", "kas_medikit", "kas_tactical_command"]:
		return _kasrkin_friendly_targets(op, ability_id)
	if ability_id in ["hoa_elixir", "hoa_grenade", "hoa_mark"]:
		return hoa_action_targets(op, ability_id)
	var none: Array[Dictionary] = []
	return none


func execute_target_action(uid: String, ability_id: String, target_uid: String) -> Dictionary:
	if ability_id in ["ci_soul_mentor", "ci_recount_deeds"]:
		return CelestianActions.use_action(self, uid, ability_id, target_uid)
	if ability_id == "eq_stun":
		return use_stun_grenade(uid, target_uid)
	if ability_id in ["kas_vox", "kas_medikit"]:
		return use_kasrkin_action(uid, ability_id, target_uid)
	if ability_id in ["hoa_grenade", "hoa_mark"]:
		return use_hoa_action(uid, ability_id, target_uid)
	return _execute_tac_action(get_op(uid), ability_id, target_uid)


## Mission actions granted by the side's tac op (plus picking up markers / grabbing an enemy banner).
func _tac_actions(op: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if op.get("hoa_intimidated_tp", 0) == state["tp"]:
		return out
	var sid := str(op["side"])
	var tac := tac_op_of(sid)
	var taken: Array = op["actions_taken"]
	var engaged := not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty()
	var assisted := _servo_armed(op)
	var cost := 0 if assisted else 1
	var base_ok: bool = int(op["ap_left"]) >= cost and (not engaged or assisted) and int(state["tp"]) >= 2
	var why := ""
	if int(state["tp"]) < 2:
		why = "任务行动从第 2 转折点开始"
	elif engaged and not assisted:
		why = "位于敌方控制范围内时不能执行任务行动"
	var oid := _controlled_objective_of(op)
	var carried: Array = op.get("carried", [])
	var objective_tac: Dictionary = state["objectives_state"].get(oid, {}).get("tac", {})

	if tac.begins_with("26_") or tac_op_of(Tac26.other(sid))=="26_devices":
		out.append_array(Tac26.actions(self,op))
	if tac == "plant_banner":
		var chk := _banner_spot_check(op)
		var ok: bool = base_ok and bool(chk["ok"]) and not taken.has("tac_plant_banner")
		out.append({"id": "tac_plant_banner", "name": "插旗 (1AP)", "cost": 1, "enabled": ok,
			"desc": "在脚下放置旗帜标识（只能插旗一次，可被敌方拾取）" if ok else (why if not why.is_empty() else str(chk["reason"]))})
	elif tac == "plant_devices":
		var ok_d: bool = base_ok and not oid.is_empty() and not bool(objective_tac.get("device_" + sid, false))
		out.append({"id": "tac_plant_device", "name": "放置装置 (1AP)", "cost": 1, "enabled": ok_d and not taken.has("tac_plant_device"),
			"desc": "对己方控制的目标标识放置装置" if ok_d else (why if not why.is_empty() else "需控制一个尚无己方装置的目标标识")})
	elif tac == "retrieval":
		var ok_s: bool = base_ok and not oid.is_empty() and carried.is_empty()
		if ok_s:
			ok_s = not bool(objective_tac.get("searched_" + sid, false))
		out.append({"id": "tac_search", "name": "搜索 (1AP)", "cost": 1, "enabled": ok_s and not taken.has("tac_search"),
			"desc": "搜索己方控制的目标：获得 1 枚回收标记并立即 +1VP" if ok_s else (why if not why.is_empty() else "需控制一个未搜索过的目标，且未携带任何标记")})
	elif tac == "sweep_clear":
		var ok_c: bool = base_ok and not oid.is_empty()
		if ok_c:
			ok_c = not bool(objective_tac.get("cleared_" + sid, false))
		out.append({"id": "tac_clear", "name": "清理 (1AP)", "cost": 1, "enabled": ok_c and not taken.has("tac_clear"),
			"desc": "清理己方控制的目标标识" if ok_c else (why if not why.is_empty() else "需控制一个本转折点尚未清理的目标标识")})
	elif tac == "surveil":
		var ok_v: bool = base_ok and str(op["order"]) == "conceal" and not surveil_targets(op).is_empty()
		out.append({"id": "tac_surveil", "name": "侦查 (1AP)", "cost": 1, "needs_target": true, "enabled": ok_v and not taken.has("tac_surveil"),
			"desc": "选择 6\" 外可见的一名敌方就绪特工，使其受到监控" if ok_v else (why if not why.is_empty() else "需持隐匿命令，且有 6\" 外可见的敌方就绪特工")})

	# Rulebook p.14: Pick Up Marker is a universal action (allowed in TP1 too, e.g. dropped Steal Intel markers).
	if _pickup_marker_index(op) >= 0:
		var pickup_ok: bool = int(op["ap_left"]) >= 1 and not engaged and not taken.has("tac_pickup")
		var pickup_why: String = "位于敌方控制范围内时不能拾取标识" if engaged else ("本激活已执行过拾取标识" if taken.has("tac_pickup") else "AP 不足")
		out.append({"id": "tac_pickup", "name": "拾取标识 (1AP)", "cost": 1, "enabled": pickup_ok,
			"desc": "拾取己方控制的己方情报 / 回收标记 / 密钥" if pickup_ok else pickup_why})
	if _banner_grab_index(op) >= 0:
		out.append({"id": "tac_grab_banner", "name": "夺旗 (1AP)", "cost": 1, "enabled": base_ok and not taken.has("tac_grab_banner"),
			"desc": "拾取己方控制的敌方旗帜" if base_ok else why})
	if assisted:
		for action: Dictionary in out:
			if action["id"] not in ["tac_pickup","tac_26_destroy"]:
				action["cost"] = 0
				action["name"] = str(action["name"]).replace("1AP", "0AP")
	return out


func _execute_tac_action(op: Dictionary, ability_id: String, target_uid: String) -> Dictionary:
	if ability_id.begins_with("tac_26_"):
		return Tac26.perform(self,op,ability_id,target_uid)
	if has_guard_interrupt():
		return {"ok": false, "msg": "请先处理戒备反应"}
	if op.is_empty() or str(state.get("active_op_uid", "")) != str(op["uid"]):
		return {"ok": false, "msg": "该特工未处于当前激活"}
	var act := {}
	for a in _tac_actions(op):
		if str(a["id"]) == ability_id:
			act = a
	if act.is_empty() or not bool(act["enabled"]):
		return {"ok": false, "msg": str(act.get("desc", "当前无法执行该行动"))}
	var sid := str(op["side"])
	var target := {}
	if ability_id == "tac_surveil":
		for t in surveil_targets(op):
			if str(t["uid"]) == target_uid:
				target = t
		if target.is_empty():
			return {"ok": false, "msg": "请在棋盘上选择 6\" 外可见的敌方就绪特工"}
	push_undo()
	op["ap_left"] = int(op["ap_left"]) - int(act["cost"])
	(op["actions_taken"] as Array).append(ability_id)
	var marks := _eq_marks()
	var oid := _controlled_objective_of(op)
	if not op.has("carried"):
		op["carried"] = []
	var carried: Array = op["carried"]
	var oname := str(op["name"])
	match ability_id:
		"tac_plant_banner":
			marks.append({"kind": "banner", "side": sid, "pos": op["pos"]})
			_tac_side(sid)["banner_used"] = true
			_tac_reveal(sid)
			add_log("🚩 【%s】插下旗帜！" % oname)
		"tac_grab_banner":
			var b_idx := _banner_grab_index(op)
			var bm: Dictionary = marks[b_idx]
			carried.append({"item": "banner", "team": str(bm["side"])})
			marks.remove_at(b_idx)
			add_log("🚩 【%s】夺走了敌方旗帜！" % oname)
		"tac_plant_device":
			_tac_obj(oid)["device_" + sid] = true
			_tac_reveal(sid)
			add_log("📟 【%s】在【%s】放置装置。" % [oname, oid.to_upper()])
		"tac_search":
			_tac_obj(oid)["searched_" + sid] = true
			carried.append({"item": "retrieval", "team": sid})
			add_log("🔎 【%s】搜索【%s】，获得 1 枚回收标记。" % [oname, oid.to_upper()])
			_tac_gain(sid, 1, 0, "搜索【%s】" % oid.to_upper())
		"tac_clear":
			_tac_obj(oid)["cleared_" + sid] = true
			_tac_reveal(sid)
			add_log("🧹 【%s】清理了【%s】。" % [oname, oid.to_upper()])
		"tac_surveil":
			if not target.has("surveilled_by"):
				target["surveilled_by"] = []
			(target["surveilled_by"] as Array).append(sid)
			_tac_reveal(sid)
			add_log("📡 【%s】开始监控【%s】。" % [oname, str(target["name"])])
		"tac_pickup":
			var p_idx := _pickup_marker_index(op)
			var pm: Dictionary = marks[p_idx]
			carried.append({"item": str(pm["kind"]), "team": sid})
			marks.remove_at(p_idx)
			add_log("📦 【%s】拾取了 1 枚%s标记。" % [oname, {"intel":"情报","key":"密钥","retrieval":"回收"}[pm["kind"]]])
	if ability_id != "tac_pickup":
		_consume_servo(op)
	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok": true}


func _score_tac_op_extended(sid: String, tac: String, tp: int) -> void:
	var other := "B" if sid == "A" else "A"
	var apl_opp := "apl_b" if sid == "A" else "apl_a"
	if tac == "flank":
		var held: Array = []
		var names: Array = flank_definition()["flanks"]
		for f in names:
			if flank_controller(str(f)) == sid:
				held.append(str(f))
		if tp >= 2:
			var prev: Array = _tac_side(sid).get("flank_tp3", [])
			for f in held:
				_tac_gain(sid, 2 if (tp >= 4 and prev.has(f)) else 1, 2, "控制%s侧翼" % str(FLANK_CN.get(f, f)))
		if tp == 3:
			_tac_side(sid)["flank_tp3"] = held
	elif tac == "plant_banner" and tp >= 2:
		for m in _eq_marks():
			var md: Dictionary = m
			if str(md.get("kind", "")) != "banner" or str(md["side"]) != sid:
				continue
			var vp := _banner_marker_vp(sid, md["pos"])
			if vp > 0:
				_tac_gain(sid, vp, 2, "控制敌方领地内的旗帜" + ("且无敌方争夺" if vp == 2 else ""))
	elif tac == "plant_devices" and tp >= 2:
		for obj in state["map"]["objectives"]:
			var od: Dictionary = obj
			var oid := str(od["id"])
			if not bool(_tac_obj(oid).get("device_" + sid, false)):
				continue
			if objective_owner(od) == other:
				_tac_gain(sid, 1, 2, "敌方目标【%s】有己方装置" % oid.to_upper())
			elif int(state["objectives_state"][oid][apl_opp]) > 0:
				_tac_gain(sid, 1, 2, "敌方争夺的目标【%s】有己方装置" % oid.to_upper())
	elif tac == "sweep_clear" and tp >= 2:
		# V11.5 errata (PDF p.111):
		# (1) If AT LEAST ONE non-home objective is cleared & uncontested -> 1VP (or 2VP if that objective also has a friendly sweep marker).
		# (2) If an objective friendly operatives control has a friendly sweep marker -> 1VP. (Max 2VP/TP)
		var cleared_any_id := ""
		var cleared_swept_id := ""
		var swept_ctrl_id := ""
		for obj in state["map"]["objectives"]:
			var od2: Dictionary = obj
			var oid2 := str(od2["id"])
			var ost: Dictionary = state["objectives_state"][oid2]
			var tt := _tac_obj(oid2)
			var swept := bool(tt.get("sweep_" + sid, false))
			if bool(tt.get("cleared_" + sid, false)) and objective_owner(od2) != sid and int(ost[apl_opp]) == 0:
				if swept:
					cleared_swept_id = oid2
				elif cleared_any_id.is_empty():
					cleared_any_id = oid2
			if swept and str(ost["controlled_by"]) == sid and swept_ctrl_id.is_empty():
				swept_ctrl_id = oid2
		if not cleared_swept_id.is_empty():
			_tac_gain(sid, 2, 2, "【%s】已清理、带扫荡标记且无敌方争夺" % cleared_swept_id.to_upper())
		elif not cleared_any_id.is_empty():
			_tac_gain(sid, 1, 2, "【%s】已清理且无敌方争夺" % cleared_any_id.to_upper())
		if not swept_ctrl_id.is_empty():
			_tac_gain(sid, 1, 2, "控制带扫荡标记的【%s】" % swept_ctrl_id.to_upper())
	elif tac == "track_enemy" and tp >= 2:
		var n_tr := tracked_enemies(sid).size()
		if n_tr >= 2:
			_tac_gain(sid, 2, 2, "追踪 %d 名敌方特工" % n_tr)
		elif n_tr == 1:
			_tac_gain(sid, 2 if tp >= 4 else 1, 2, "追踪 1 名敌方特工")
	elif tac == "surveil" and tp >= 2:
		var terrains: Array = state["map"]["terrains"]
		for t in state["operatives"]:
			var td: Dictionary = t
			if not _on_board(td) or not (td.get("surveilled_by", []) as Array).has(sid):
				continue
			var t_pos: Vector2 = td["pos"]
			var seen := false
			for f in state["operatives"]:
				var fd: Dictionary = f
				if seen or not _on_board(fd) or str(fd["side"]) != sid:
					continue
				var f_pos: Vector2 = fd["pos"]
				seen = KTGeometry.has_visibility(f_pos, float(fd["base_radius"]), KTGeometry.elevation_at(f_pos, terrains), t_pos, float(td["base_radius"]), KTGeometry.elevation_at(t_pos, terrains), terrains)
			if seen:
				_tac_gain(sid, 1, 2, "监控【%s】" % str(td["name"]))
	elif tac == "steal_intel":
		var n_int := _carried_count(sid, "intel")
		if tp >= 2 and n_int > 0:
			_tac_gain(sid, 1, 1, "己方特工携带情报标记")
		if tp >= 4 and n_int > 0:
			_tac_gain(sid, n_int, 0, "战斗结束时携带 %d 枚情报标记" % n_int)
	elif tac == "retrieval" and tp >= 4:
		var n_ret := _carried_count(sid, "retrieval")
		if n_ret > 0:
			_tac_gain(sid, n_ret, 0, "战斗结束时携带 %d 枚回收标记" % n_ret)


## Pure read-only one-line progress summary for `side_id`'s chosen Tac Op (r4b_tacops_ui.md #3.3).
## By default returns "" until `tac_revealed == true` so unrevealed secret Tac Ops never leak.
func tac_status_text(side_id: String, include_secret: bool = false) -> String:
	var tac: String = tac_op_of(side_id)
	if tac.is_empty():
		return ""
	if not include_secret and not bool(state["sides"][side_id].get("tac_revealed", false)):
		return ""
	var info: Dictionary = tac_op_info(tac)
	var nm: String = str(info.get("name", tac))
	var vp_t: int = int(state["sides"][side_id].get("vp_tac", 0))
	var other: String = "B" if side_id == "A" else "A"
	var detail: String = Tac26.status(self,side_id,tac) if tac.begins_with("26_") else ""

	match tac:
		"flank":
			var f_names: Array = flank_definition()["flanks"]
			var f_parts: PackedStringArray = PackedStringArray()
			for fn_v in f_names:
				var fn: String = str(fn_v)
				var ctrl: String = flank_controller(fn)
				f_parts.append("%s %s" % [str(FLANK_CN.get(fn, fn)), "✔" if ctrl == side_id else "✘"])
			detail = " / ".join(f_parts)
		"plant_banner":
			var used: bool = bool(_tac_side(side_id).get("banner_used", false))
			if not used:
				detail = "尚未插旗"
			else:
				var on_table := false
				var held_ok := false
				for m_v in _eq_marks():
					var md: Dictionary = m_v
					if str(md.get("kind", "")) == "banner" and str(md.get("side", "")) == side_id:
						on_table = true
						var apl_b: Dictionary = _marker_apl(md["pos"])
						held_ok = _pos_in_enemy_territory(side_id, md["pos"], MINE_RADIUS) and int(apl_b[side_id]) > int(apl_b[other])
						break
				detail = ("旗帜受控 ✔" if held_ok else "旗帜未受控 ✘") if on_table else "旗帜已被夺走"
		"dominate":
			var dom_n: int = 0
			for o_v in state["operatives"]:
				var od: Dictionary = o_v
				if str(od["side"]) == side_id and not bool(od["incapacitated"]):
					dom_n += int(od.get("dominate_tokens", 0))
			detail = "存活携带 %d 枚标记" % dom_n
		"plant_devices":
			var dev_n: int = 0
			for oid in state["objectives_state"].keys():
				if bool(_tac_obj(str(oid)).get("device_" + side_id, false)):
					dev_n += 1
			detail = "已装装置 %d / %d" % [dev_n, (state["map"]["objectives"] as Array).size()]
		"retrieval":
			var srch_n: int = 0
			for oid_r in state["objectives_state"].keys():
				if bool(_tac_obj(str(oid_r)).get("searched_" + side_id, false)):
					srch_n += 1
			detail = "已搜 %d 处 · 携带 %d 枚" % [srch_n, _carried_count(side_id, "retrieval")]
		"martyrs":
			var mar_n: int = 0
			for oid_m in state["objectives_state"].keys():
				mar_n += int(state["objectives_state"][oid_m].get("martyr_" + side_id, 0))
			detail = "场上殉道标记 %d 枚" % mar_n
		"sweep_clear":
			var sw_n: int = 0
			var cl_n: int = 0
			for oid_s in state["objectives_state"].keys():
				var td_s: Dictionary = _tac_obj(str(oid_s))
				if bool(td_s.get("sweep_" + side_id, false)):
					sw_n += 1
				if bool(td_s.get("cleared_" + side_id, false)):
					cl_n += 1
			detail = "扫荡 %d · 已清理 %d" % [sw_n, cl_n]
		"track_enemy":
			detail = "当前追踪 %d 名" % tracked_enemies(side_id).size()
		"surveil":
			var sv_n: int = 0
			for o_sv in state["operatives"]:
				var od_sv: Dictionary = o_sv
				if _on_board(od_sv) and (od_sv.get("surveilled_by", []) as Array).has(side_id):
					sv_n += 1
			detail = "监控敌军 %d 名" % sv_n
		"envoy":
			var ss_e: Dictionary = state["sides"][side_id]
			if int(ss_e.get("envoy_tp", 0)) == int(state.get("tp", 1)):
				var env_op: Dictionary = get_op(str(ss_e.get("envoy_uid", "")))
				if env_op.is_empty() or bool(env_op["incapacitated"]):
					detail = "特使已阵亡 ✘"
				else:
					var in_et: bool = _wholly_in_enemy_territory(env_op)
					detail = "%s %s" % [str(env_op.get("role", env_op["name"])), "就位✔" if in_et else "推进中"]
			else:
				detail = "战略阶段指定" if int(state.get("tp", 1)) >= 2 else "TP2 起指定"
		"rout":
			detail = "敌降落区 6\" 内击杀得分"
		"steal_intel":
			var ground_i: int = 0
			for m_i in _eq_marks():
				var md_i: Dictionary = m_i
				if str(md_i.get("kind", "")) == "intel" and str(md_i.get("side", "")) == side_id:
					ground_i += 1
			detail = "携带 %d 枚 · 待拾 %d 枚" % [_carried_count(side_id, "intel"), ground_i]

	return "%s (%d/6VP)%s" % [nm, vp_t, (" · " + detail) if not detail.is_empty() else ""]


const EQ_BLIGHT_GRENADE_ID := "eq_blight_grenade"
const EQ_FRAG_GRENADE_ID := "eq_frag_grenade"
const EQ_KRAK_GRENADE_ID := "eq_krak_grenade"


func grenades_left(side_id: String, kind: String) -> int:
	var sides_d: Dictionary = state.get("sides", {})
	var ss: Dictionary = sides_d.get(side_id, {})
	var g: Dictionary = ss.get("grenades", {})
	return maxi(0, int(g.get(kind, 0)))


## Apply the revealed equipment to side state and freshly spawned operatives.
func _apply_equipment() -> void:
	var aod_data: Dictionary = KTData.get_team("IMP-AOD")
	var frag_src: Dictionary = {}
	var krak_src: Dictionary = {}
	for ao in aod_data.get("operatives", []):
		var aod_op: Dictionary = ao
		if str(aod_op.get("id", "")) == "aod_grenadier":
			for aw in aod_op.get("weapons", []):
				var awd: Dictionary = aw
				if str(awd.get("id", "")) == "aod_grenadier_frag":
					frag_src = awd
				elif str(awd.get("id", "")) == "aod_grenadier_krak":
					krak_src = awd

	var setup_d: Dictionary = state.get("setup", {})
	var gmix_all: Dictionary = setup_d.get("grenade_mix", {})

	for sid in ["A", "B"]:
		var ss: Dictionary = state["sides"][sid]
		var eq_ids: Array = (state["setup"]["equipment"][sid] as Array).duplicate()
		ss["equipment"] = eq_ids
		ss["has_plague_bell"] = KTCombat.has_equipment(ss, "bell")

		var gmix: Dictionary = gmix_all.get(sid, {})
		var util_opt: String = str(gmix.get("utility", "mix"))
		var exp_opt: String = str(gmix.get("explosive", "mix"))
		var smoke_n := 0
		var stun_n := 0
		if eq_ids.has("ci_psy_shock"):
			stun_n = 2
			smoke_n = 2 if eq_ids.has("UNI-EQ-utilitygrenades") else 0
		elif eq_ids.has("UNI-EQ-utilitygrenades"):
			if util_opt == "smoke2":
				smoke_n = 2
			elif util_opt == "stun2":
				stun_n = 2
			else:
				smoke_n = 1
				stun_n = 1
		var frag_n := 0
		var krak_n := 0
		if eq_ids.has("UNI-EQ-explosivegrenades"):
			if exp_opt == "frag2":
				frag_n = 2
			elif exp_opt == "krak2":
				krak_n = 2
			else:
				frag_n = 1
				krak_n = 1
		ss["grenades"] = {"frag": frag_n, "krak": krak_n, "smoke": smoke_n, "stun": stun_n}

		var ammo: bool = KTCombat.has_equipment(ss, "plagueammo")
		var gren_tpl: Dictionary = {}
		if KTCombat.has_equipment(ss, "blightgrenade"):
			# "您不能在战斗中使用本武器超过两次"
			ss["blight_grenades_left"] = 2
			for o in (_teams[sid] as Dictionary).get("operatives", []):
				for w in o.get("weapons", []):
					if str(w["id"]) == "pm_bombardier_blight_grenade":
						gren_tpl = w
		for op in state["operatives"]:
			if str(op["side"]) != sid:
				continue
			if eq_ids.has("kas_dagger"):
				op["weapons"].append({"id": "kas_dagger", "name": "格斗匕首", "kind": "melee", "attacks": 3,
					"hit": 4, "normal_dmg": 3, "crit_dmg": 4, "rules": {}, "keywords": []})
			if ammo:
				# 瘟疫弹药: boltguns and bolt pistols gain Poison and Severe
				for w in op["weapons"]:
					if str(w["name"]) in ["爆矢枪", "爆矢手枪"]:
						w["rules"]["poison"] = true
						w["rules"]["severe"] = true
						var kws: Array = w.get("keywords", [])
						for kw in ["严重", "毒素"]:
							if not kws.has(kw):
								kws.append(kw)
						w["keywords"] = kws
						w["profile"] = str(w.get("profile", "")) + " · 严重、毒素（瘟疫弹药）"
			# The Bombardier carries his own grenades (better profile, not counted against the limit)
			if not gren_tpl.is_empty() and str(op["op_id"]) != "pm_bombardier":
				var g: Dictionary = gren_tpl.duplicate(true)
				g["id"] = EQ_BLIGHT_GRENADE_ID
				g["hit"] = 4
				g["rules"]["toxic"] = false
				g["keywords"] = ["范围 6\"", "爆炸 2\"", "集中", "严重", "毒素"]
				g["profile"] = "4A · 4+ · 2/4 · 范围 6\"、爆炸 2\"、集中、严重、毒素（全队限 2 次）"
				(op["weapons"] as Array).append(g)
			# Explosive grenades: not issued to aod_grenadier / pm_bombardier (they carry their own)
			if not (str(op["op_id"]) in ["aod_grenadier", "pm_bombardier"]):
				if frag_n > 0 and not frag_src.is_empty():
					var fg: Dictionary = frag_src.duplicate(true)
					fg["id"] = EQ_FRAG_GRENADE_ID
					fg["hit"] = 4
					fg["profile"] = str(fg.get("profile", "")).replace("3+", "4+") + ("（全队限 %d 次）" % frag_n)
					(op["weapons"] as Array).append(fg)
				if krak_n > 0 and not krak_src.is_empty():
					var kg: Dictionary = krak_src.duplicate(true)
					kg["id"] = EQ_KRAK_GRENADE_ID
					kg["hit"] = 4
					kg["profile"] = str(kg.get("profile", "")).replace("3+", "4+") + ("（全队限 %d 次）" % krak_n)
					(op["weapons"] as Array).append(kg)


## 排毒口: is `op` within 3" of an enemy operative whose team took the Poison Vents?
func _ventilator_in_range(op: Dictionary) -> bool:
	var opp := "B" if str(op["side"]) == "A" else "A"
	if not KTCombat.has_equipment(state["sides"][opp], "ventilator"):
		return false
	var terrains_v: Array = state["map"]["terrains"]
	var z_op := KTGeometry.elevation_at(op["pos"], terrains_v)
	for o in state["operatives"]:
		if o["incapacitated"] or str(o["side"]) != opp or not bool(o.get("deployed", true)):
			continue
		var z_o := KTGeometry.elevation_at(o["pos"], terrains_v)
		if KTGeometry.edge_distance_3d(op["pos"], float(op["base_radius"]), z_op, o["pos"], float(o["base_radius"]), z_o) <= 3.05:
			return true
	return false


## Rulebook p.106 "3.部署特工": players alternate placing thirds of their team (rounded up, larger
## groups first: 6 -> 2/2/2, 7 -> 3/2/2) fully inside their own drop zone with a Conceal order.
func _begin_deploy() -> void:
	_roster_override = state["setup"]["rosters"]
	state["operatives"].clear()
	_spawn_roster("A", _teams["A"], state["map"]["spawn_a"])
	_spawn_roster("B", _teams["B"], state["map"]["spawn_b"])
	for op in state["operatives"]:
		op["deployed"] = false
		op["pos"] = Vector2(-99.0, -99.0)
	_apply_equipment()
	state["start_counts"] = {"A": _count_side_ops("A"), "B": _count_side_ops("B")}
	var first := str(state["setup"]["first_side"])
	state["phase"] = "DEPLOY"
	state["deploy"] = {
		"first_side": first,
		"turn_side": first,
		"groups": {"A": _deployment_groups("A"), "B": _deployment_groups("B")},
		"group_idx": {"A": 0, "B": 0},
		"placed_in_group": {"A": 0, "B": 0},
	}
	state["turn_side"] = first
	recalculate_objectives_and_kills()
	add_log("📍 【%s】先部署。双方轮流部署特工（每次 1/3 小队，须完全位于己方降落区内并持隐匿命令）。" % str(state["sides"][first]["name"]))
	for sid in ["A","B"]:
		if state["sides"][sid]["team_id"] == Legion.TEAM:
			add_log("%s 方 · 应援而至，部署军士及另一名特工，其余六人进入预备队。" % sid)
	_begin_equipment_deploy()


## Run drop-zone choice and operative selection with defaults for whoever has not acted yet.
func auto_setup() -> void:
	if str(state["phase"]) == "DROPZONE":
		choose_drop_zone(false)
	var guard := 0
	while str(state["phase"]) == "SELECT" and guard < 4:
		guard += 1
		var sd := setup_side()
		confirm_roster(sd, default_roster(sd))
	if state["phase"] == "ROSTER_REVEAL":
		confirm_roster_reveal()
	guard = 0
	while str(state["phase"]) == "EQUIP" and guard < 4:
		guard += 1
		var es := setup_side()
		confirm_equipment(es, default_equipment(es))
	if state["phase"] == "EQUIPMENT_REVEAL":
		confirm_equipment_reveal()
	guard = 0
	while str(state["phase"]) == "TACOP" and guard < 4:
		guard += 1
		var ts := setup_side()
		choose_tac_op(ts, default_tac_op(ts))


func _in_enemy_territory(op: Dictionary) -> bool:
	var own: Rect2 = state["map"]["drop_zone_a"] if str(op["side"]) == "A" else state["map"]["drop_zone_b"]
	var w := float(state["map"]["width"])
	var h := float(state["map"]["height"])
	var c := own.get_center()
	var pp: Vector2 = op["pos"]
	if own.size.x >= own.size.y:
		return (pp.y > h * 0.5) if c.y < h * 0.5 else (pp.y < h * 0.5)
	return (pp.x > w * 0.5) if c.x < w * 0.5 else (pp.x < w * 0.5)


func _count_side_ops(side_id: String) -> int:
	var n := 0
	for op in state["operatives"]:
		if str(op["side"]) == side_id:
			n += 1
	return n


## Split n operatives into three groups, as even as possible, earlier groups larger (WCW FAQ).
func _deployment_groups(sid: String) -> Array[int]:
	return _deploy_groups(2 if state["sides"][sid]["team_id"] == Legion.TEAM else _count_side_ops(sid))


static func _deploy_groups(n: int) -> Array[int]:
	var base := int(n / 3)
	var rem := n % 3
	var out: Array[int] = []
	for i in range(3):
		out.append(base + (1 if i < rem else 0))
	return out


# ==============================================================================
# PHASE 0: DEPLOYMENT (alternating thirds into own drop zone, Conceal order)
# ==============================================================================

func deploy_side() -> String:
	return str(state.get("deploy", {}).get("turn_side", ""))


func deploy_remaining_in_group(side_id: String) -> int:
	var d: Dictionary = state.get("deploy", {})
	if d.is_empty():
		return 0
	var gi := int(d["group_idx"][side_id])
	var groups: Array = d["groups"][side_id]
	if gi >= groups.size():
		return 0
	return int(groups[gi]) - int(d["placed_in_group"][side_id])


func undeployed_ops(side_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for op in state["operatives"]:
		if str(op["side"]) == side_id and not bool(op.get("deployed", false)):
			out.append(op)
	if state["sides"][side_id]["team_id"] == Legion.TEAM:
		if out.size() <= 6:
			return []
		if out.size() == 7 and out.any(func(o): return o["op_id"] in Legion.SERGEANTS):
			return out.filter(func(o): return o["op_id"] in Legion.SERGEANTS)
	return out


## Legal spot check for a deployment: base fully inside the side's drop zone, on the ground floor,
## not overlapping terrain or other operatives.
func validate_deploy_pos(op: Dictionary, pos: Vector2) -> Dictionary:
	if op.get("team_id") == Legion.TEAM:
		if state["phase"] == "FIREFIGHT":
			return Legion.landing(self, op, pos)
		if not undeployed_ops(op["side"]).has(op):
			return {"ok": false, "reason": "应援而至须部署军士和另一名特工"}
	var dz: Rect2 = state["map"]["drop_zone_a"] if str(op["side"]) == "A" else state["map"]["drop_zone_b"]
	var r := float(op["base_radius"])
	var inner := Rect2(dz.position + Vector2(r, r), dz.size - Vector2(2.0 * r, 2.0 * r))
	if not inner.has_point(pos):
		return {"ok": false, "reason": "底座必须完全位于己方降落区内"}
	var stand := KTGeometry.is_valid_stand_pos(pos, r, str(op["uid"]), state)
	if not bool(stand["ok"]):
		return {"ok": false, "reason": str(stand.get("reason", "该位置被地形或其他特工占据"))}
	return {"ok": true, "reason": ""}


func deploy_operative(uid: String, pos: Vector2, opening_role := "", opening_objective := "") -> Dictionary:
	if str(state["phase"]) != "DEPLOY":
		return {"ok": false, "msg": "当前不是部署阶段"}
	var op := get_op(uid)
	if op.is_empty() or bool(op.get("deployed", false)):
		return {"ok": false, "msg": "该特工已部署"}
	var side := str(op["side"])
	if side != deploy_side():
		return {"ok": false, "msg": "现在由对方部署"}
	var chk := validate_deploy_pos(op, pos)
	if not bool(chk["ok"]):
		return {"ok": false, "msg": str(chk["reason"])}
	push_undo()
	op["pos"] = pos
	op["deployed"] = true
	op["order"] = "conceal"
	if not opening_role.is_empty() and not opening_objective.is_empty():
		op["dw_opening_role"] = opening_role
		op["dw_opening_objective"] = opening_objective
	_mine_check(op, pos)
	var d: Dictionary = state["deploy"]
	d["placed_in_group"][side] = int(d["placed_in_group"][side]) + 1
	add_log("📍 【%s】部署【%s】于降落区 (%.1f\", %.1f\")，隐匿命令。" % [str(state["sides"][side]["name"]), str(op["name"]), pos.x, pos.y])

	# Group complete -> hand over to the other side (if they still have operatives to place)
	if deploy_remaining_in_group(side) <= 0:
		d["group_idx"][side] = int(d["group_idx"][side]) + 1
		d["placed_in_group"][side] = 0
		var other := "B" if side == "A" else "A"
		if not undeployed_ops(other).is_empty():
			d["turn_side"] = other
		elif undeployed_ops(side).is_empty():
			d["turn_side"] = ""
	state["turn_side"] = str(d["turn_side"]) if not str(d["turn_side"]).is_empty() else state["turn_side"]

	if undeployed_ops("A").is_empty() and undeployed_ops("B").is_empty():
		state["phase"] = "INITIATIVE"
		state.erase("deploy")
		recalculate_objectives_and_kills()
		add_log("✅ 双方部署完毕。请投掷第 1 转折点先手骰。")
	return {"ok": true, "msg": "", "uid": uid}


## Complete the whole deployment with the AI placer for both sides (tests, screenshots, quick-start).
func auto_deploy_all() -> void:
	auto_setup()
	var eq_guard := 0
	while str(state["phase"]) == "EQDEPLOY" and eq_guard < 32:
		eq_guard += 1
		if not bool(ai_eq_deploy_next().get("ok", false)):
			break
	var guard := 0
	while str(state["phase"]) == "DEPLOY" and guard < 64:
		guard += 1
		if not bool(ai_deploy_next().get("ok", false)):
			break


## AI deployment: pick a clear spot in own drop zone, spread along it, snipers/gunners toward the
## middle so they get early sightlines, melee toward the flanks closer to objectives.
func ai_deploy_next() -> Dictionary:
	var side := deploy_side()
	if side.is_empty():
		return {"ok": false}
	var pending := undeployed_ops(side)
	if pending.is_empty():
		return {"ok": false}
	var op: Dictionary = pending[0]
	var dz: Rect2 = state["map"]["drop_zone_a"] if side == "A" else state["map"]["drop_zone_b"]
	var r := float(op["base_radius"])
	var placed_n := _count_side_ops(side) - pending.size()
	var total := 2 if op.get("team_id") == Legion.TEAM else _count_side_ops(side)
	var horizontal := dz.size.x >= dz.size.y
	var best := Vector2.ZERO
	var found := false
	# Spread candidates along the zone's long axis; probe outward from the ideal slot
	var frac := (float(placed_n) + 0.5) / float(maxi(1, total))
	for attempt in range(40):
		var jitter := float(attempt) * 0.35 * (1.0 if attempt % 2 == 0 else -1.0)
		var along := frac * (dz.size.x if horizontal else dz.size.y) + jitter
		var across := (dz.size.y if horizontal else dz.size.x) * (0.5 + 0.25 * sin(float(attempt) * 1.7))
		var cand := dz.position + (Vector2(along, across) if horizontal else Vector2(across, along))
		cand.x = clampf(cand.x, dz.position.x + r + 0.05, dz.end.x - r - 0.05)
		cand.y = clampf(cand.y, dz.position.y + r + 0.05, dz.end.y - r - 0.05)
		if bool(validate_deploy_pos(op, cand)["ok"]):
			best = cand
			found = true
			break
	if not found:
		return {"ok": false}
	return deploy_operative(str(op["uid"]), best)


## Duplicate labels belong to this roster only. IDs and card templates stay unchanged.
static func roster_letters(ids: Array, templates: Dictionary) -> Array[String]:
	var names: Array[String] = []
	var letters: Array[String] = []
	for id in ids:
		names.append(str(templates.get(id,{}).get("name",id)))
	for i in names.size():
		letters.append(String.chr(65 + names.slice(0,i).count(names[i])) if names.count(names[i]) > 1 else "")
	return letters


func _spawn_roster(side_id: String, team_data: Dictionary, spawns: Array) -> void:
	var roster_ids: Array = team_data.get("canonical_roster", [])
	var picked: Array = _roster_override.get(side_id, [])
	if not picked.is_empty():
		roster_ids = picked
	var ops_by_id := {}
	for o in team_data.get("operatives", []):
		ops_by_id[o["id"]] = o

	var letters := roster_letters(roster_ids, ops_by_id)
	var spectrals := 0
	for idx in range(roster_ids.size()):
		var op_id := str(roster_ids[idx])
		if not ops_by_id.has(op_id):
			continue
		var tpl: Dictionary = ops_by_id[op_id]
		var def_wids: Array = tpl.get("default_weapon_ids", [])
		var equipped_weapons: Array = []
		for w in tpl.get("weapons", []):
			if def_wids.is_empty() or def_wids.has(w["id"]):
				equipped_weapons.append(w.duplicate(true))

		var pos: Vector2 = spawns[idx % spawns.size()]
		var side: Dictionary = state["sides"][side_id]
		var has_siege := str(side["primary_tactic"]) == "siege_specialist" or str(side["secondary_tactic"]) == "siege_specialist"

		state["operatives"].append({
			"uid": "%s_%d_%s" % [side_id, idx + 1, op_id],
			"side": side_id,
			"team_id": str(team_data.get("team_id", "")),
			"op_id": op_id,
			"name": str(tpl["name"]) + letters[idx],
			"roster_letter": letters[idx],
			"role": str(tpl.get("role", "")),
			"keywords": tpl.get("keywords", []).duplicate(),
			"apl_base": int(tpl["apl"]),
			"apl_mod": 0,
			"ap_left": int(tpl["apl"]),
			"move_base": float(tpl["move_inches"]),
			"save": int(tpl["save"]),
			"wounds_max": int(tpl["wounds"]),
			"wounds_cur": int(tpl["wounds"]),
			"base_mm": int(tpl["base_mm"]),
			"base_radius": float(tpl["base_radius_inches"]),
			"pos": pos,
			"order": "conceal", # Start concealed in Drop Zone!
			"ready": true,
			"incapacitated": false,
			"counteracted_tp": false,
			"guard_active": false,
			"poisoned": false,
			"camo_cloak": op_id == "aod_sniper",
			"has_innate_stealthy": op_id == "aod_sniper",
			"siege_saturate": has_siege,
			"ignore_obscured": false,
			"iron_halo_used": false,
			"vitality_used_tp": false,
			"blessing_healed_tp": 0,
			"shock_assault_active": false,
			"auto_resilient_active": false,
			"stun_skip_current_end": false,
			"charged_this_tp": false,
			"moved_distance_tp": 0.0,
			"moved_distance_activation": 0.0,
			"moved_reposition_or_charge": false,
			"heavy_fired_this_activation": false,
			"heavy_dash_only_fired": false,
			"actions_taken": [],
			"shoot_count": 0,
			"fight_count": 0,
			"bolt_or_psychic_shot": false,
			"heavy_sniper_shot": false,
			"psychic_weapons_used": [],
			"portrait": str(tpl.get("portrait", "")),
			"portrait_focus_x": float(tpl.get("portrait_focus_x", 0.5)),
			"standee": str(tpl.get("standee", "")),
			"cards": tpl.get("cards", []).duplicate(),
			"card_notice": str(tpl.get("card_notice", "")),
			"hoa_drug": str(side.get("hoa_team_drug", "")),
			"weapons": equipped_weapons,
			"abilities": tpl.get("abilities", []).duplicate(true),
		})
		if op_id == "ld_spectral":
			if spectrals % 4 != 0:
				state["operatives"].back()["mini_id"] = "ld_spectral%d" % (spectrals % 4 + 1)
			spectrals += 1


func push_undo() -> void:
	if _ai_projection:
		return
	var snap := var_to_str(state)
	undo_stack.append(snap)
	if undo_stack.size() > 30:
		undo_stack.pop_front()


func can_undo() -> bool:
	return not undo_stack.is_empty()


func pop_undo() -> bool:
	if undo_stack.is_empty():
		return false
	var raw: String = undo_stack.pop_back()
	var restored = str_to_var(raw)
	if typeof(restored) == TYPE_DICTIONARY:
		state = restored
		_ai_revision += 1
		return true
	return false


## State can change through the UI and combat as well as the AI command interface.
## Compare live data so that those changes also invalidate a previously issued command.
func ai_revision() -> String:
	var snapshot := var_to_bytes(state)
	if snapshot != _ai_snapshot or rng.state != _ai_rng_state:
		_ai_snapshot = snapshot
		_ai_rng_state = rng.state
		_ai_revision += 1
	return "%d:%d" % [get_instance_id(), _ai_revision]


func is_ai_side(side_id: String) -> bool:
	return state.get("mode") == "ai" and side_id != state.get("human_side")


func is_ai_turn() -> bool:
	if str(state.get("mode", "ai")) != "ai":
		return false
	var phase := str(state.get("phase", ""))
	if phase == "DEPLOY":
		return deploy_side() != str(state["human_side"])
	if phase == "EQDEPLOY":
		return eq_deploy_side() != str(state["human_side"])
	if phase in ["DROPZONE", "SELECT", "EQUIP", "TACOP"]:
		return setup_side() != str(state["human_side"])
	if phase in ["GAME_OVER", "ROSTER_REVEAL", "EQUIPMENT_REVEAL"] or strategy_end_pending():
		return false
	if phase == "INITIATIVE":
		return init_pending() and str(state["init"]["turn"]) != str(state["human_side"])
	var ai_side := "B" if str(state["human_side"]) == "A" else "A"
	return str(state.get("turn_side", "")) == ai_side


func get_op(uid: String) -> Dictionary:
	for op in state["operatives"]:
		if str(op["uid"]) == uid:
			return op
	return {}


func add_log(msg: String) -> void:
	if _ai_projection:
		return
	var tp := int(state.get("tp", 1))
	var prefix := "[TP%d]" % tp
	state["log"].append("%s %s" % [prefix, msg])
	if state["log"].size() > 120:
		state["log"].pop_front()
	rule_event.emit(msg, tp)


# ==============================================================================
# PHASE 1: INITIATIVE & READY STEP
# ==============================================================================

const INIT_CARD_REROLL := 0


## True between the initiative roll and the end of the initiative-card step (p.106 step 4).
func init_pending() -> bool:
	return str(state.get("phase", "")) == "INITIATIVE" and state.has("init") and not bool(state["init"].get("resolved", true))


## A side's current roll-off result including card modifiers (may exceed 6 or drop below 1).
func init_value(side_id: String) -> int:
	return int(state["init"]["roll"][side_id]) + int(state["init"]["mod"][side_id])


## Side currently winning the roll-off. Ties are NOT re-rolled: the player who does not
## currently have initiative wins (in TP1: the player without the pre-battle initiative).
func init_leader() -> String:
	var va := init_value("A")
	var vb := init_value("B")
	if va > vb:
		return "A"
	if vb > va:
		return "B"
	return "B" if str(state["initiative_side"]) == "A" else "A"


func roll_initiative() -> Dictionary:
	if str(state["phase"]) != "INITIATIVE" or init_pending():
		return {"ok": false}
	push_undo()

	var ra := rng.randi_range(1, 6)
	var rb := rng.randi_range(1, 6)
	state["sides"]["A"]["init_roll"] = ra
	state["sides"]["B"]["init_roll"] = rb
	state["init"] = {"resolved": false, "roll": {"A": ra, "B": rb}, "mod": {"A": 0, "B": 0}, "passes": 0, "turn": "", "winner": ""}
	add_log("🎲 TP%d 先手权拼骰：%s [%d] vs %s [%d]。" % [
		int(state["tp"]), state["sides"]["A"]["name"], ra, state["sides"]["B"]["name"], rb])

	# Starting with the loser of the roll-off, players alternate playing an initiative card or passing.
	var lead := init_leader()
	var loser := "B" if lead == "A" else "A"
	var lead_cards: Array = state["sides"][lead]["init_cards"]
	var loser_cards: Array = state["sides"][loser]["init_cards"]
	if lead_cards.is_empty() and loser_cards.is_empty():
		_resolve_initiative()
	elif loser_cards.is_empty():
		state["init"]["passes"] = 1
		state["init"]["turn"] = lead
		state["turn_side"] = lead
	else:
		state["init"]["turn"] = loser
		state["turn_side"] = loser
	return {"ok": true, "roll_a": ra, "roll_b": rb, "winner": init_leader() if init_pending() else str(state["init"]["winner"]), "pending": init_pending()}


## Play an initiative card. `card` 0 = re-roll (the new result overrides every earlier modifier);
## 1/2/3 = modify own result by +N (sign >= 0) or -N (sign < 0).
func init_play_card(side_id: String, card: int, sign: int = 1) -> Dictionary:
	if not init_pending() or init_choosing() or code_pending() or str(state["init"]["turn"]) != side_id:
		return {"ok": false, "msg": "当前不是该方使用先手权卡的时机"}
	if not (state["sides"][side_id]["init_cards"] as Array).has(card):
		return {"ok": false, "msg": "没有这张先手权卡"}
	push_undo()
	(state["sides"][side_id]["init_cards"] as Array).erase(card)
	var sname := str(state["sides"][side_id]["name"])
	if card == INIT_CARD_REROLL:
		var r := rng.randi_range(1, 6)
		state["init"]["roll"][side_id] = r
		state["init"]["mod"][side_id] = 0
		state["sides"][side_id]["init_roll"] = r
		add_log("🔁 【%s】打出重投先手权卡 → 新结果 [%d]。" % [sname, r])
	else:
		var delta := card if sign >= 0 else -card
		state["init"]["mod"][side_id] = int(state["init"]["mod"][side_id]) + delta
		add_log("🎴 【%s】打出 %+d 先手权卡 → 结果修正为 [%d]。" % [sname, delta, init_value(side_id)])
	state["init"]["passes"] = 0
	_init_advance(side_id)
	return {"ok": true, "reroll": card == INIT_CARD_REROLL}


func init_pass(side_id: String) -> Dictionary:
	if not init_pending() or init_choosing() or code_pending() or str(state["init"]["turn"]) != side_id:
		return {"ok": false, "msg": "当前不是该方行动"}
	push_undo()
	state["init"]["passes"] = int(state["init"]["passes"]) + 1
	if int(state["init"]["passes"]) >= 2:
		_resolve_initiative()
	else:
		_init_advance(side_id)
	return {"ok": true}


## Hand the card step to the opponent; a player holding no cards can only pass.
func _init_advance(side_id: String) -> void:
	var other := "B" if side_id == "A" else "A"
	if (state["sides"][other]["init_cards"] as Array).is_empty():
		state["init"]["passes"] = int(state["init"]["passes"]) + 1
		if int(state["init"]["passes"]) >= 2 or (state["sides"][side_id]["init_cards"] as Array).is_empty():
			_resolve_initiative()
			return
		state["init"]["turn"] = side_id
		state["turn_side"] = side_id
	else:
		state["init"]["turn"] = other
		state["turn_side"] = other


## Roll + both players pass on initiative cards (tests, scripted flows).
func auto_initiative() -> Dictionary:
	var res := roll_initiative()
	while init_pending() and not init_choosing():
		init_pass(str(state["init"]["turn"]))
	if init_choosing():
		choose_initiative(state["init"]["winner"],true)
		while code_pending():
			assign_code(state["init"]["turn"],available_codes()[0])
	if bool(res.get("ok", false)):
		res["winner"] = str(state["init"]["winner"])
	return res


func _resolve_initiative() -> void:
	var winner := init_leader()
	state["init"].merge({"winner":winner,"turn":winner,"choosing":true},true)
	state["turn_side"] = winner


func init_choosing() -> bool:
	return init_pending() and state["init"].get("choosing",false)


func choose_initiative(side: String, first: bool) -> Dictionary:
	if not init_choosing() or state["init"]["winner"] != side:
		return {"ok":false,"msg":"仅拼骰胜方可选择顺序"}
	push_undo()
	var tp := int(state["tp"])
	var ra := init_value("A")
	var rb := init_value("B")
	var other := "B" if side == "A" else "A"
	var winner := side if first else other
	state["init"]["initiative_side"] = winner
	state["init"]["choosing"] = false
	state["init"]["resolved"] = true
	add_log("【%s】赢得拼骰，选择%s" % [state["sides"][side]["name"], "先手" if first else "后手"])

	# Except in TP4, the LOSER of the roll-off gains the initiative card numbered after this TP.
	var card_note := ""
	if tp < 4:
		var card_side := other
		(state["sides"][card_side]["init_cards"] as Array).append(tp)
		card_note = "【%s】获得 +%d/-%d 先手权卡。" % [str(state["sides"][card_side]["name"]), tp, tp]

	state["initiative_side"] = winner
	state["turn_side"] = winner
	state["consecutive_strategy_passes"] = 0

	# Ready step (rulebook p.8): each player gains 1CP; after TP1 the player WITHOUT initiative gains 2CP instead.
	# (The 2CP from pre-battle setup, p.106, are the starting CP.)
	if tp == 1:
		state["sides"]["A"]["cp"] = int(state["sides"]["A"]["cp"]) + 1
		state["sides"]["B"]["cp"] = int(state["sides"]["B"]["cp"]) + 1
	else:
		var loser := "B" if winner == "A" else "A"
		state["sides"][winner]["cp"] = int(state["sides"][winner]["cp"]) + 1
		state["sides"][loser]["cp"] = int(state["sides"][loser]["cp"]) + 2

	# Reset per-TP side & operative states
	for sid in ["A", "B"]:
		state["sides"][sid]["active_ploys"].clear()
		state["sides"][sid]["used_ploys_tp"].clear()
		state["sides"][sid]["combat_doctrine"] = ""
		state["sides"][sid]["temp_tactic"] = ""
		state["sides"][sid]["purity_used_tp"] = false
		state["sides"][sid]["shields_used_tp"] = false
		state["sides"][sid]["auspex_used_tp"] = false
		state["sides"][sid]["heroic_used_tp"] = false
		state["sides"][sid]["activations_tp"] = 0
		state["sides"][sid].erase("dw_mission_order")
		for key in ["kas_skills", "kas_sweep", "kas_grenades", "kas_medic_used", "kas_relic_used", "kas_ties"]:
			state["sides"][sid].erase(key)
		for key in ["hoa_first_plan", "hoa_competition", "hoa_refined_uses", "hoa_coating_used", "hoa_chain_used"]:
			state["sides"][sid].erase(key)

	state["markers"].clear()
	if state.has("eq_markers"):
		var eq_marks: Array = state["eq_markers"]
		for index in range(eq_marks.size() - 1, -1, -1):
			if eq_marks[index].get("kind") == "kas_sweep":
				eq_marks.remove_at(index)
		for m in eq_marks:
			var md: Dictionary = m
			if str(md.get("kind", "")) == "smoke" and int(md.get("tp_placed", 99)) < tp and int(md.get("acts_left", -1)) < 0:
				var d3 := Dice.one(rng, 3, "烟雾手雷 · 持续时间", md, "经过 D3 次激活或本转折点结束时移除烟雾。")
				md["acts_left"] = d3
				Dice.result(rng,"烟雾将在 %d 次激活后或转折点结束时移除" % d3)
				add_log("💨 烟雾手雷就绪步骤掷骰 D3 = %d（将在 %d 次激活完成后或本转折点结束时移除）。" % [d3, d3])
	state["counteract_declined"] = false
	state["counteract_declined_side"] = ""
	_tac_new_tp()
	for op in state["operatives"]:
		op.erase("kas_bonus_skills")
		op.erase("hoa_mark_target")
		op.erase("hoa_trophy_used")
		if not op["incapacitated"]:
			op["ready"] = true
			op["counteracted_tp"] = false
			op["guard_active"] = false
			op["charged_this_tp"] = false
			op["moved_distance_tp"] = 0.0
			op["moved_distance_activation"] = 0.0
			op["moved_reposition_or_charge"] = false
			op["heavy_fired_this_activation"] = false
			op["heavy_dash_only_fired"] = false
			op["vitality_used_tp"] = false
			op["blessing_healed_tp"] = 0
			op["shock_assault_active"] = false
			op["auto_resilient_active"] = false

	for sid in state["sides"]:
		if state["sides"][sid]["team_id"] == Legion.TEAM:
			Legion.ready(self, sid)
	Crit.ready(self)
	state["phase"] = "STRATEGY"
	for sid in [winner, "B" if winner == "A" else "A"]:
		var adrenal: Array[Dictionary] = []
		for op in state["operatives"]:
			if op["side"] == sid and op.get("hoa_drug") == "adrenalight" and _on_board(op):
				adrenal.append(op)
		_hoa_offer("adrenalight", sid, adrenal)
	var win_name := str(state["sides"][winner]["name"])
	add_log("🎲 先手权结算：%s [%d] vs %s [%d] → 【%s】夺得 TP%d 先手权！%s进入战略阶段。" % [
		state["sides"]["A"]["name"], ra, state["sides"]["B"]["name"], rb, win_name, tp, card_note])
	if (mission() in [9,Crit.CLAIM] and tp > 1) or mission() == Crit.REBOOT:
		state["phase"] = "INITIATIVE"
		state["init"].merge({"resolved":false,"turn":winner,"code_step":0},true)
	return {"ok":true}


func code_pending() -> bool:
	return init_pending() and state["init"].has("code_step")


func available_codes() -> Array:
	if mission() == Crit.REBOOT:
		return [1,2,3]
	if mission() == Crit.CLAIM:
		var side: String = state["init"]["turn"]
		var claims: Dictionary = state["sides"][side].get("claims",{})
		return [1,2,3,4,5,6].filter(func(n): return not claims.has("obj_"+str((n-1)%3+1)))
	return [1,2,3,4,5,6].filter(func(n): return n not in state.get("codes",{}).values())


func assign_code(side: String, number: int) -> Dictionary:
	if not code_pending() or state["init"]["turn"] != side or number not in available_codes():
		return {"ok":false,"msg":"请按顺序选择未分配的代码"}
	push_undo()
	var step: int = state["init"]["code_step"]
	if mission() in [Crit.CLAIM,Crit.REBOOT]:
		if mission() == Crit.CLAIM:
			var id := "obj_"+str((number-1)%3+1)
			var team: Dictionary = state["sides"][side]
			if not team.has("claims"):
				team["claims"] = {}
			team["claims"][id] = {"tp":state["tp"],"control":number<=3}
			add_log("【%s】申索 %s · %s" % [side,id,"己方控制" if number<=3 else "敌方不争夺"])
		elif step == 0:
			state["secret_choice"] = number
		else:
			var prior: int = state["secret_choice"]
			state.erase("secret_choice")
			var disabled := number if number == prior else 6-prior-number
			state["disabled_point"] = "obj_"+str(disabled)
			add_log("重启 · 先手选择 %d，后手选择 %d，%d 号点钝化" % [prior,number,disabled])
		if step == 0:
			state["init"]["code_step"] = 1
			state["init"]["turn"] = "B" if side == "A" else "A"
		else:
			state["init"].erase("code_step")
			state["init"]["resolved"] = true
			state["phase"] = "STRATEGY"
		return {"ok":true}
	var oid := Crit.objective(self, "" if step == 2 else side)
	state["codes"][oid] = number
	add_log("【%s】为 %s 指派代码 %d" % [state["sides"][side]["name"],oid,number])
	if step == 2:
		state["init"].erase("code_step")
		state["init"]["resolved"] = true
		state["phase"] = "STRATEGY"
	else:
		state["init"]["code_step"] += 1
		state["init"]["turn"] = "B" if side == "A" else "A"
	return {"ok":true}


# ==============================================================================
# PHASE 2: STRATEGY PHASE (Strategic Ploys & Pass)
# ==============================================================================

func _live_operative(side_id: String, op_id: String) -> Dictionary:
	for op: Dictionary in state["operatives"]:
		if op["side"] == side_id and op["op_id"] == op_id and _on_board(op):
			return op
	return {}


func deathwatch_ploy_cost(side_id: String, category: String) -> int:
	var side: Dictionary = state["sides"][side_id]
	if side["team_id"] == "IMP-DW" and not side.get("dw_command_used", []).has(category):
		if not _live_operative(side_id, "dw_sergeant").is_empty():
			return 0
	return 1


func _spend_deathwatch_command(side: Dictionary, category: String) -> void:
	var used: Array = side.get("dw_command_used", [])
	used.append(category)
	side["dw_command_used"] = used
	add_log("战略指挥：守望军士使本次%s计谋免费。" % ("战略" if category == "strategy" else "交战"))


func deathwatch_scrambler(side_id: String) -> Dictionary:
	if not _is_strategy_turn(side_id) or needs_primary_op(side_id):
		return {}
	var source := _live_operative(side_id, "dw_disruptor")
	if source.is_empty():
		return {}
	var side: Dictionary = state["sides"][side_id]
	var used := int(side.get("dw_scrambler_used_tp", 0)) == int(state["tp"])
	var targets: Array[String] = []
	if not used:
		var terrains: Array = state["map"]["terrains"]
		var z_source := KTGeometry.elevation_at(source["pos"], terrains)
		for target: Dictionary in state["operatives"]:
			if target["side"] == side_id or not _on_board(target):
				continue
			var z_target := KTGeometry.elevation_at(target["pos"], terrains)
			var inches := KTGeometry.edge_distance_3d(source["pos"], source["base_radius"], z_source,
					target["pos"], target["base_radius"], z_target)
			if inches <= 6.0001 or KTGeometry.has_visibility(source["pos"], source["base_radius"], z_source,
					target["pos"], target["base_radius"], z_target, terrains):
				targets.append(target["uid"])
	return {"source_uid": source["uid"], "targets": targets, "used": used}


func use_deathwatch_scrambler(uid: String, target_uid: String) -> Dictionary:
	var source := get_op(uid)
	if source.is_empty():
		return {"ok": false, "msg": "干扰者不在场"}
	var side_id: String = source["side"]
	var plan := deathwatch_scrambler(side_id)
	if plan.get("source_uid") != uid or target_uid not in plan.get("targets", []):
		return {"ok": false, "msg": "需选择可见或 6 寸内的敌方特工，且每转折点限一次"}
	push_undo()
	var target := get_op(target_uid)
	var roll := Dice.one(rng, 6, "先进全相干扰器", target, "目标须等待 D6 名队友先激活，或成为最后一名就绪特工。", side_id)
	Dice.result(rng,"须等待 %d 名队友先激活，或成为最后一名就绪特工" % roll)
	state["sides"][side_id]["dw_scrambler_used_tp"] = state["tp"]
	target["dw_disrupted_tp"] = state["tp"]
	target["dw_disrupted_until"] = roll
	add_log("先进全相干扰器：【%s】受干扰（D6 = %d）。其余队友先激活 %d 名，或等到他成为最后一名待激活特工。" % [target["name"], roll, roll])
	state["consecutive_strategy_passes"] = 0
	state["turn_side"] = target["side"]
	return {"ok": true, "roll": roll}


func disruption_remaining(op: Dictionary) -> int:
	if int(op.get("dw_disrupted_tp", 0)) != int(state.get("tp", 1)):
		return 0
	var side_id: String = op["side"]
	if op.get("team_id") == Legion.TEAM and op["ready"] and op.get("deployed",true) and not state["operatives"].any(func(other): return other["side"] == side_id and other["uid"] != op["uid"] and other["ready"] and _on_board(other)):
		return 0
	if op["ready"] and count_ready_operatives(side_id) <= 1:
		return 0
	return maxi(0, int(op["dw_disrupted_until"]) - int(state["sides"][side_id].get("activations_tp", 0)))


const KAS_SKILLS := {
	"focus": "集火目标", "move": "迅速出击", "calm": "沉着冷静", "cadia": "为了卡迪亚！",
}
const KAS_STRATEGY := {
	"kas_elimination": ["灭敌弹幕", "高能武器对无法保留掩护豁免或受扫描的目标获得关键穿刺 1，高能齐射枪改为穿刺 1。"],
	"kas_engage_cover": ["利用掩体", "己方有掩护的特工可重掷一枚防御骰。"],
	"kas_sweep": ["肃清扫荡", "放置标识。双方均在标识水平 5″ 内时，己方射击获得无休。"],
	"kas_relocate": ["转移位置", "选择离敌方 3″ 外的友军，让附近合格的特工各执行一次免费冲刺。首个转折点不可用。"],
}
const KAS_MOVES := ["reposition", "dash", "charge", "fall_back", "barricade_move"]

const HOA_TEAM := "XEN-HOA"
const HOA_DRUGS := {"painbringer": "痛苦使者", "adrenalight": "肾上腺素", "agility": "激越药"}
const HOA_STRATEGY := {
	"hoa_blade_artists": ["刀艺师", "近战武器获得撕裂。"],
	"hoa_sadists": ["无情施虐者", "射击或近战攻击受伤的目标时获得平衡。"],
	"hoa_darkness": ["死亡从暗中袭来", "在激活时可指定无法有效射击本特工的敌人，首次攻击该敌人可将一枚普通成功升级为暴击。"],
	"hoa_dwellers": ["夜之住民", "满足距离和地形条件时可重掷一枚防御骰。"],
}
const HOA_FIREFIGHT := {
	"hoa_cruel": "残酷诡计", "hoa_venomous_scheme": "邪恶计划",
	"hoa_arrogance": "可憎傲慢", "hoa_prey": "掠食伤者",
}


func hoa_omen_choices(side: String) -> Array[Dictionary]:
	var rosters: Dictionary = state["setup"]["rosters"]
	var choices: Array[Dictionary] = []
	if "hoa_skysplinter" not in rosters[side]:
		return choices
	for who in [side, "B" if side == "A" else "A"]:
		var templates: Dictionary = {}
		for profile: Dictionary in _teams[who]["operatives"]:
			templates[profile["id"]] = profile
		var ids: Array = rosters[who]
		for i in range(ids.size()):
			var id: String = ids[i]
			if who != side or id != "hoa_skysplinter":
				choices.append({"uid": "%s_%d_%s" % [who, i + 1, id],
					"name": "%s方 · %s（%d）" % [who, templates[id]["name"], i + 1]})
	return choices


func spend_hoa_pain(uid: String, sensory: bool) -> bool:
	var op := get_op(uid)
	var flag := "hoa_sensory_used" if sensory else "hoa_boost_used"
	if op.is_empty() or op["team_id"] != HOA_TEAM or not _on_board(op) or int(op.get("hoa_pain", 0)) <= 0 or op.get(flag, false):
		return false
	var side: Dictionary = state["sides"][op["side"]]
	if side.get(flag, false):
		return false
	op["hoa_pain"] -= 1
	op[flag] = true
	side[flag] = true
	return true


func hoa_give_pain(uid: String, amount: int) -> void:
	var op := get_op(uid)
	if op.is_empty() or op["team_id"] != HOA_TEAM or not _on_board(op) or amount <= 0:
		return
	op["hoa_pain"] = int(op.get("hoa_pain", 0)) + amount
	add_log("痛苦之力：%s 获得 %d 枚痛苦指示物。" % [op["name"], amount])
	var side: Dictionary = state["sides"][op["side"]]
	if not side.get("hoa_competition", false):
		var candidates: Array[Dictionary] = []
		for ally in state["operatives"]:
			if ally["side"] == op["side"] and ally["op_id"] == "hoa_agent" and _on_board(ally) and int(ally.get("hoa_pain", 0)) == 0:
				candidates.append(ally)
		_hoa_offer("competition", op["side"], candidates)


func hoa_snapshot_action(op: Dictionary) -> void:
	if op.get("team_id") != HOA_TEAM:
		return
	var snapshot := {}
	for enemy in state["operatives"]:
		if enemy["side"] != op["side"] and _on_board(enemy):
			snapshot[enemy["uid"]] = int(enemy["wounds_cur"])
	op["hoa_wounds_before"] = snapshot


func hoa_complete_action(op: Dictionary) -> void:
	if op.get("team_id") != HOA_TEAM:
		return
	var snapshot: Dictionary = op.get("hoa_wounds_before", {})
	var pain := 0
	var killed := false
	for uid in snapshot:
		var enemy := get_op(uid)
		if enemy.is_empty():
			continue
		var maximum: int = enemy["wounds_max"]
		if enemy["incapacitated"]:
			killed = true
			pain = maxi(pain, 2 if maximum >= 12 else 1)
			if op["op_id"] == "hoa_duellist" and not op.get("hoa_trophy_used", false) and _kas_distance(op, enemy) <= 1.0001 and _kas_visible(op, enemy):
				var targets: Array[Dictionary] = []
				for other in state["operatives"]:
					if other["side"] != op["side"] and _on_board(other) and (
						(_kas_distance(op, other) <= 6.0001 and _kas_visible(op, other))
						or (_kas_distance(enemy, other) <= 6.0001 and _kas_visible(enemy, other))):
						targets.append(other)
				_hoa_offer("trophy", op["side"], targets, op["uid"])
		elif int(snapshot[uid]) * 2 >= maximum and int(enemy["wounds_cur"]) * 2 < maximum:
			pain = maxi(pain, 1)
	hoa_give_pain(op["uid"], pain)
	if (killed and _on_board(op) and not state["sides"][op["side"]].get("hoa_boost_used", false)
			and int(op.get("hoa_pain", 0)) > 0):
		var own: Array[Dictionary] = [op]
		_hoa_offer("momentum", op["side"], own, op["uid"])
	hoa_snapshot_action(op)


func hoa_flay_rewards(uids: Array) -> void:
	for uid in uids:
		var flayer := get_op(uid)
		if flayer.is_empty():
			continue
		var allies: Array[Dictionary] = []
		for ally in state["operatives"]:
			if ally["side"] == flayer["side"] and _on_board(ally) and _kas_distance(flayer, ally) <= 6.0001:
				allies.append(ally)
		_hoa_offer("flay", flayer["side"], allies, flayer["uid"])


func hoa_offer() -> Dictionary:
	var offers: Array = state.get("hoa_offers", [])
	return {} if offers.is_empty() else offers[0]


func _hoa_offer(kind: String, side: String, choices: Array[Dictionary], source := "") -> void:
	if choices.is_empty() or is_ai_side(side):
		return
	if not state.has("hoa_offers"):
		state["hoa_offers"] = []
	for offer in state["hoa_offers"]:
		if offer["kind"] == kind and offer["side"] == side and offer["source"] == source:
			return
	state["hoa_offers"].append({"kind": kind, "side": side, "choices": choices.map(func(op): return op["uid"]), "source": source})


func resolve_hoa_offer(uid := "", record_undo := true) -> bool:
	var offer := hoa_offer()
	if offer.is_empty() or (not uid.is_empty() and uid not in offer["choices"]):
		return false
	if uid.is_empty() and offer["kind"] == "adrenalight":
		return false
	if record_undo:
		push_undo()
	state["hoa_offers"].pop_front()
	var op := get_op(uid)
	var source: String = offer["source"]
	if op.is_empty() or not _on_board(op):
		return uid.is_empty()
	var side: Dictionary = state["sides"][offer["side"]]
	match offer["kind"]:
		"competition":
			if not side.get("hoa_competition", false) and int(op.get("hoa_pain", 0)) == 0:
				side["hoa_competition"] = true
				hoa_give_pain(uid, 1)
		"trophy":
			var duellist := get_op(source)
			duellist["hoa_trophy_used"] = true
			op["hoa_intimidated_tp"] = state["tp"]
			recalculate_objectives_and_kills()
		"momentum":
			if spend_hoa_pain(uid, false):
				_queue_kasrkin_followup("hoa_dash", offer["side"], [uid])
		"flay", "adrenalight":
			hoa_give_pain(uid, 1)
	return true


func use_hoa_invigoration(uid: String, kind: String) -> bool:
	var op := get_op(uid)
	if state["active_op_uid"] != uid or op.is_empty() or has_guard_interrupt() or not hoa_offer().is_empty():
		return false
	if kind not in ["apl", "heal"] or (kind == "apl" and state["active_is_counteract"]):
		return false
	if kind == "heal" and int(op["wounds_cur"]) >= int(op["wounds_max"]):
		return false
	if int(op.get("hoa_pain", 0)) <= 0 or state["sides"][op["side"]].get("hoa_boost_used", false):
		return false
	push_undo()
	if not spend_hoa_pain(uid, false):
		undo_stack.pop_back()
		return false
	if kind == "apl":
		var before := _op_apl(op)
		op["hoa_bonus_apl"] = true
		op["ap_left"] += _op_apl(op) - before
	else:
		Dice.heal(rng, op, "加速恢复", 1, 1)
	add_log("【%s】发动%s。" % [op["name"], "黑暗仇恨" if kind == "apl" else "加速恢复"])
	recalculate_objectives_and_kills()
	return true


func hoa_ploy_cost(side: String, id: String, base := 1) -> int:
	var tax: Dictionary = state.get("hoa_ploy_tax", {}).get(side, {})
	return base + int(tax.get("id") == id)


func hoa_commit_ploy_payment(side: String, id: String, base: int) -> void:
	var cost := hoa_ploy_cost(side, id, base)
	var owner: String = state.get("hoa_ploy_tax", {}).get(side, {}).get("owner", "")
	if cost > base:
		state["hoa_ploy_tax"].erase(side)
	if cost <= 0:
		return
	var other := "B" if side == "A" else "A"
	var other_state: Dictionary = state["sides"][other]
	if other_state["team_id"] == HOA_TEAM and not is_ai_side(other) and owner != other and not state.get("hoa_ploy_tax", {}).has(side):
		if "hoa_venomous_scheme" not in other_state["used_ploys_tp"] and int(other_state["cp"]) >= hoa_ploy_cost(other, "hoa_venomous_scheme"):
			state["hoa_scheme_offer"] = {"side": other, "enemy": side, "id": id}


func use_hoa_ploy(side: String, id: String) -> bool:
	if not HOA_FIREFIGHT.has(id) or state["sides"][side]["team_id"] != HOA_TEAM:
		return false
	var ss: Dictionary = state["sides"][side]
	var cost := hoa_ploy_cost(side, id)
	if id in ss["used_ploys_tp"] or int(ss["cp"]) < cost:
		return false
	var op := get_op(str(state["active_op_uid"]))
	if id == "hoa_cruel" and (op.is_empty() or op["side"] != side or state["active_is_counteract"] or op["actions_taken"].has("fall_back")):
		return false
	if id == "hoa_arrogance" and (state["phase"] != "FIREFIGHT" or state["turn_side"] != side or not op.is_empty() or count_ready_operatives(side) == 0):
		return false
	var scheme: Dictionary = state.get("hoa_scheme_offer", {})
	if id == "hoa_venomous_scheme" and (scheme.is_empty() or scheme["side"] != side):
		return false
	if id == "hoa_venomous_scheme":
		state.erase("hoa_scheme_offer")
	ss["cp"] -= cost
	ss["used_ploys_tp"].append(id)
	hoa_commit_ploy_payment(side, id, 1)
	add_log("【%s】使用%s（%d CP）。" % [ss["name"], HOA_FIREFIGHT[id], cost])
	match id:
		"hoa_cruel":
			op["hoa_cruel"] = true
		"hoa_arrogance":
			_advance_firefight_turn(side)
		"hoa_venomous_scheme":
			if not state.has("hoa_ploy_tax"):
				state["hoa_ploy_tax"] = {}
			state["hoa_ploy_tax"][scheme["enemy"]] = {"id": scheme["id"], "owner": side}
	return true


func resolve_hoa_scheme(use_ploy: bool) -> bool:
	var offer: Dictionary = state.get("hoa_scheme_offer", {})
	if offer.is_empty():
		return false
	if use_ploy:
		return use_hoa_ploy(offer["side"], "hoa_venomous_scheme")
	state.erase("hoa_scheme_offer")
	return true


func hoa_darkness_targets(op: Dictionary) -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	if (op.get("team_id") != HOA_TEAM or is_ai_side(op["side"]) or state["active_is_counteract"]
			or not state["sides"][op["side"]]["active_ploys"].has("死亡从暗中袭来")):
		return choices
	for enemy in state["operatives"]:
		if enemy["side"] == op["side"] or not _on_board(enemy):
			continue
		var threatened := false
		for weapon in enemy["weapons"]:
			if (weapon["kind"] == "ranged" and (enemy["order"] == "engage" or weapon["rules"].get("silent", false))
					and KTGeometry.evaluate_shot(enemy, op, weapon, state).get("valid", false)):
				threatened = true
				break
		if not threatened:
			choices.append(enemy)
	return choices


func can_hoa_pain_vision(op: Dictionary) -> bool:
	return (str(op.get("op_id", "")).begins_with("hoa_archsybarite") and state["active_op_uid"] == op["uid"]
			and not state["active_is_counteract"] and not is_ai_side(op["side"]) and not op.get("hoa_vision_used", false)
			and int(op.get("hoa_pain", 0)) == 0)


func hoa_pain_vision(op: Dictionary) -> void:
	if can_hoa_pain_vision(op):
		op["hoa_vision_used"] = true
		hoa_give_pain(op["uid"], 1)


func hoa_action_targets(op: Dictionary, ability: String) -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	var limit := 3.0 if ability == "hoa_elixir" else 6.0 if ability == "hoa_grenade" else INF
	for target in state["operatives"]:
		if not _on_board(target) or (target["side"] == op["side"]) != (ability == "hoa_elixir"):
			continue
		if target["uid"] == op["uid"] or (_kas_distance(op, target) <= limit + 0.0001 and _kas_visible(op, target)):
			choices.append(target)
	return choices


func _hoa_specialist_actions(op: Dictionary) -> Array[Dictionary]:
	var actions: Array[Dictionary] = []
	var options := {
		"hoa_disciple": ["hoa_grenade", "折磨手雷"], "hoa_elixicant": ["hoa_elixir", "阴谋团酏剂师"],
		"hoa_skysplinter": ["hoa_mark", "标记"],
	}
	if not options.has(op["op_id"]) or not kasrkin_free_action().is_empty():
		return actions
	var spec: Array = options[op["op_id"]]
	var id: String = spec[0]
	var enabled: bool = (state["active_op_uid"] == op["uid"] and _on_board(op) and int(op["ap_left"]) >= 1
		and not op["actions_taken"].has(id) and not _kas_engaged(op) and not hoa_action_targets(op, id).is_empty())
	if id == "hoa_mark" and int(op["shoot_count"]) >= 2:
		enabled = false
	actions.append({"id": id, "name": spec[1], "cost": 1, "enabled": enabled, "needs_target": true, "desc": "选择合法的可见特工。"})
	return actions


func _hoa_effect_damage(op: Dictionary, damage: int, source: String) -> void:
	damage = kasrkin_before_damage(op, damage, {}, source)
	var actual := mini(damage, int(op["wounds_cur"]))
	op["wounds_cur"] -= actual
	_trigger_grandfathers_blessing(op, actual)
	if int(op["wounds_cur"]) == 0:
		op["incapacitated"] = true
		op["ready"] = false
		op["killed_by"] = source


func use_hoa_action(uid: String, ability: String, target_uid: String, choice := "") -> Dictionary:
	var op := get_op(uid)
	var target := get_op(target_uid)
	if (op.is_empty() or target.is_empty() or has_guard_interrupt() or not hoa_offer().is_empty()
			or not _hoa_specialist_actions(op).any(func(act): return act["id"] == ability and act["enabled"])
			or not hoa_action_targets(op, ability).has(target)):
		return {"ok": false, "msg": "不能对该特工执行此行动"}
	if ability == "hoa_elixir" and choice != "heal" and (not HOA_DRUGS.has(choice) or target.get("hoa_drug", "") == choice):
		return {"ok": false, "msg": "请选择一种不同的战斗药剂"}
	push_undo()
	op["ap_left"] -= 1
	op["actions_taken"].append(ability)
	match ability:
		"hoa_mark":
			op["hoa_mark_target"] = target_uid
		"hoa_elixir":
			if choice == "heal":
				Dice.heal(rng, target, "阴谋团酏剂师", 2, 0)
			else:
				target["hoa_drug"] = choice
		"hoa_grenade":
			for affected in state["operatives"]:
				if not _on_board(affected) or _kas_distance(target, affected) > 1.0001:
					continue
				var threshold := 3 - int(affected["save"] >= 4)
				var passed := Dice.one(rng,6,"折磨手雷",affected,"%d+ 使目标中毒并受到 D3 点伤害。" % threshold, op["side"]) >= threshold
				Dice.result(rng,"中毒 · 继续结算伤害" if passed else "未受影响")
				if passed:
					affected["hoa_poison"] = uid
					_hoa_effect_damage(affected, Dice.one(rng,3,"折磨手雷 · 伤害",affected,"对该目标造成 D3 点伤害。",op["side"]), uid)
	add_log("【%s】对【%s】执行%s。" % [op["name"], target["name"], _hoa_specialist_actions(op)[0]["name"]])
	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok": true}


func can_use_hoa_refined(op: Dictionary, weapon: Dictionary) -> bool:
	var side: Dictionary = state["sides"][op["side"]]
	return (op["team_id"] == HOA_TEAM and str(weapon["id"]).begins_with("hoa_splinter_")
		and KTCombat.has_equipment(side, "hoa_refined") and int(side.get("hoa_refined_uses", 0)) < 2)


func apply_hoa_refined(op: Dictionary, weapon: Dictionary) -> Dictionary:
	if not can_use_hoa_refined(op, weapon):
		return {}
	var profile := weapon.duplicate(true)
	profile["normal_dmg"] = int(profile["normal_dmg"]) + 1
	profile["hoa_refined"] = true
	return profile


func hoa_chain_offer() -> Dictionary:
	return state.get("hoa_chain_offer", {})


func _offer_hoa_chain(op: Dictionary, waypoints: Array[Vector2], teleport: bool) -> bool:
	for enemy in KTGeometry.is_in_enemy_control_range(op, op["pos"], state):
		if enemy["team_id"] != HOA_TEAM or is_ai_side(enemy["side"]):
			continue
		var s: Dictionary = state["sides"][enemy["side"]]
		if not KTCombat.has_equipment(s, "hoa_chain_trap") or s.get("hoa_chain_used", false):
			continue
		var in_range := KTGeometry.is_in_enemy_control_range(enemy, enemy["pos"], state)
		if in_range.size() == 1 and in_range[0]["uid"] == op["uid"]:
			state["hoa_chain_offer"] = {"side": enemy["side"], "target": op["uid"], "source": enemy["uid"],
				"waypoints": waypoints.duplicate(), "teleport": teleport}
			return true
	return false


func resolve_hoa_chain(use_trap: bool) -> Dictionary:
	var offer := hoa_chain_offer()
	if offer.is_empty():
		return {"ok": false}
	state.erase("hoa_chain_offer")
	var op := get_op(offer["target"])
	var trapper := get_op(offer["source"])
	if use_trap and _on_board(trapper) and _on_board(op):
		push_undo()
		state["sides"][offer["side"]]["hoa_chain_used"] = true
		var rolls := Dice.pool(rng, 1 if op["wounds_max"] > trapper["wounds_max"] else 2, 6, "链式陷阱", op, "任一结果为 4+ 时阻止后撤。", "", trapper["side"])
		Dice.result(rng,"后撤被阻止" if rolls.max() >= 4 else "允许后撤")
		if rolls.max() >= 4:
			op["hoa_chain_denied"] = true
			add_log("链式陷阱：%s 无法在本次激活后撤。" % op["name"])
			return {"ok": true}
	return execute_move(offer["target"], "fall_back", offer["waypoints"], offer["teleport"], true)


func kasrkin_skill_limit(side_id: String) -> int:
	for op: Dictionary in state["operatives"]:
		if op["side"] == side_id and str(op["op_id"]).begins_with("kas_sergeant_") and _on_board(op):
			return 2
	return 1


func can_use_kasrkin_skills(side_id: String) -> bool:
	var side: Dictionary = state["sides"].get(side_id, {})
	return _is_strategy_turn(side_id) and side.get("team_id") == "IMP-KAS" \
		and not side.has("kas_skills") and not needs_primary_op(side_id) and kasrkin_followup().is_empty()


func use_kasrkin_skills(side_id: String, choices: Array) -> Dictionary:
	if not can_use_kasrkin_skills(side_id) or choices.is_empty() or choices.size() > kasrkin_skill_limit(side_id):
		return {"ok": false, "msg": "当前无法使用该数量的熟练技巧"}
	var labels: Array[String] = []
	for skill: String in choices:
		if not KAS_SKILLS.has(skill) or labels.has(KAS_SKILLS[skill]):
			return {"ok": false, "msg": "请选择不同的熟练技巧"}
		labels.append(KAS_SKILLS[skill])
	push_undo()
	state["sides"][side_id]["kas_skills"] = choices.duplicate()
	for label: String in labels:
		state["sides"][side_id]["active_ploys"].append(label)
	add_log("【%s】选择熟练技巧：%s" % [state["sides"][side_id]["name"], "、".join(labels)])
	state["consecutive_strategy_passes"] = 0
	state["turn_side"] = "B" if side_id == "A" else "A"
	return {"ok": true}


func _kas_has_skill(op: Dictionary, skill: String) -> bool:
	return KTCombat.has_kas_skill(state["sides"][op["side"]], op, skill)


func ci_offer() -> Dictionary:
	return CelestianActions.offer(self)


func ci_resolve_offer(uid := "", choice := "") -> bool:
	if not CelestianActions.resolve(self, uid, choice):
		return false
	_ci_resume()
	return true


func _ci_resume() -> void:
	if not ci_offer().is_empty() or not kasrkin_followup().is_empty() or not kasrkin_free_action().is_empty():
		return
	var finish: String = state.get("ci_finish_activation", "")
	if not finish.is_empty() and state["active_op_uid"] == finish and not has_guard_interrupt():
		state.erase("ci_finish_activation")
		end_operative_activation()
	var actor: String = state.get("ci_action_end", "")
	if not actor.is_empty() and not has_guard_interrupt():
		state.erase("ci_action_end")
		complete_operative_action(get_op(actor))


func ci_action_targets(op: Dictionary, ability: String) -> Array[Dictionary]:
	return CelestianActions.targets(self, op, ability)


func ci_firefight_cost(side: String, op: Dictionary) -> int:
	return 0 if op.get("side") == side and Celestian.ploy_free(state, op) else 1


func ci_pay_firefight(side: String, id: String, op: Dictionary, record_undo := false) -> bool:
	if not Celestian.is_celestian(op) or op["side"] != side or state["phase"] != "FIREFIGHT":
		return false
	var player: Dictionary = state["sides"][side]
	var cost := ci_firefight_cost(side, op)
	if player["used_ploys_tp"].has(id) or int(player["cp"]) < cost:
		return false
	if record_undo:
		push_undo()
	player["cp"] -= cost
	player["used_ploys_tp"].append(id)
	if cost == 0:
		Celestian.consume_free(state, op)
	add_log("【%s】发动《穷追不舍》（%d CP）。" % [op["name"], cost])
	return true


func ci_guardian(target: Dictionary, weapon: Dictionary = {}) -> Dictionary:
	if not Celestian.is_celestian(target) or not _on_board(target):
		return {}
	var rules: Dictionary = weapon.get("rules", {})
	if float(rules.get("blast", 0)) > 0.0 or float(rules.get("torrent", 0)) > 0.0 \
			or weapon.get("keywords", []).any(func(word): return str(word).begins_with("洪流")):
		return {}
	for ally: Dictionary in state["operatives"]:
		if ally["side"] == target["side"] and ally["uid"] != target["uid"] and ally["op_id"] == "ci_abjuror" \
				and _on_board(ally) and int(ally.get("ci_guardian_tp", 0)) != int(state["tp"]) \
				and Celestian.distance(state, ally, target) <= 2.0001 and Celestian.visible(state, ally, target):
			return ally
	return {}


func ci_claim_guardian(guardian: Dictionary) -> void:
	guardian["ci_guardian_tp"] = state["tp"]
	add_log("守圣者 · %s 成为此次攻击的目标。" % guardian["name"])


func ci_after_combat(session: Dictionary) -> void:
	if session.get("kind") != "shooting" or session.get("ci_embers_checked", false):
		return
	session["ci_embers_checked"] = true
	var source := get_op(str(session.get("attacker_uid", "")))
	var target := get_op(str(session.get("defender_uid", "")))
	var weapon: Dictionary = session.get("weapon", {})
	if source.get("op_id") != "ci_cremator" or not _on_board(source) or not Celestian.on_board(target) \
			or not str(weapon.get("id", "")).begins_with("ci_hand_flamer_") or int(session.get("total_damage_dealt", 0)) <= 0 \
			or int(source.get("ci_embers_tp", 0)) == int(state["tp"]):
		return
	var choices: Array[String] = []
	for ally: Dictionary in state["operatives"]:
		if Celestian.is_celestian(ally) and ally["side"] == source["side"] and _on_board(ally) \
				and Celestian.distance(state, source, ally) <= 6.0001:
			choices.append(ally["uid"])
	if not choices.is_empty():
		CelestianActions.enqueue(self, {"kind": "embers", "side": source["side"], "source": source["uid"], "choices": choices})


func ci_ultimatum(side: String) -> Dictionary:
	if not _is_strategy_turn(side) or not ci_offer().is_empty():
		return {}
	for op: Dictionary in state["operatives"]:
		if op["op_id"] != "ci_mortisanctus" or op["side"] != side or not _on_board(op) or op.has("ci_oath_target"):
			continue
		var targets: Array[Dictionary] = []
		for enemy: Dictionary in state["operatives"]:
			if enemy["side"] != side and _on_board(enemy) and Celestian.distance(state, op, enemy) <= 8.0001:
				targets.append(enemy)
		return {"source": op["uid"], "targets": targets}
	return {}


func ci_issue_ultimatum(side: String, target_uid: String) -> Dictionary:
	var plan := ci_ultimatum(side)
	var target := get_op(target_uid)
	if plan.is_empty() or target not in plan["targets"]:
		return {"ok": false, "msg": "请选择 8″ 内的敌方特工"}
	push_undo()
	var source := get_op(plan["source"])
	source["ci_oath_target"] = target_uid
	state["consecutive_strategy_passes"] = 0
	state["turn_side"] = target["side"]
	add_log("炽誓绝谕 · %s 向 %s 发出绝谕。" % [source["name"], target["name"]])
	CelestianActions.enqueue(self, {"kind": "ultimatum", "side": target["side"], "source": source["uid"]})
	return {"ok": true}


func ci_suspicion_targets(side: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var speakers: Array[Dictionary] = []
	for op: Dictionary in state["operatives"]:
		if not _on_board(op):
			continue
		if op["side"] != side:
			out.append({"id": op["uid"], "label": op["name"], "target": op})
		elif op["op_id"] == "ci_denuncia" and op.get("ci_inspired", false):
			speakers.append(op)
	for goal: Dictionary in state["map"]["objectives"]:
		out.append({"id": "goal:" + str(goal["id"]), "label": goal.get("name", goal["id"]), "target": goal})
	for index in range(state["markers"].size()):
		var marker: Dictionary = state["markers"][index]
		if marker.has("pos"):
			out.append({"id": "marker:" + str(index), "label": marker.get("name", marker.get("kind", "标识")), "target": marker})
	var equipment_marks := _eq_marks()
	for index in range(equipment_marks.size()):
		var marker: Dictionary = equipment_marks[index]
		if marker.has("pos"):
			out.append({"id": "field:" + str(index), "label": marker.get("name", marker.get("kind", "标识")), "target": marker})
	for entry: Dictionary in out:
		entry["cost"] = 1
		var anchor: Dictionary = entry["target"]
		for speaker: Dictionary in speakers:
			if Celestian.distance(state, speaker, anchor) <= 6.0001 or Celestian.visible(state, speaker, anchor):
				entry["cost"] = 0
				break
	return out


func _ci_mark_suspicion(side: String, entry: Dictionary) -> void:
	var anchor: Dictionary = entry["target"]
	for enemy: Dictionary in state["operatives"]:
		if enemy["side"] == side or not _on_board(enemy):
			continue
		var marked := false
		if anchor.has("uid"):
			marked = anchor["uid"] == enemy["uid"] or (Celestian.distance(state, enemy, anchor) <= 2.0001 and Celestian.visible(state, enemy, anchor))
		elif str(entry["id"]).begins_with("goal:"):
			marked = _op_contests_objective(enemy, anchor)
		else:
			marked = _op_reaches_marker(enemy, anchor["pos"])
		if marked:
			if not enemy.has("ci_suspicion"):
				enemy["ci_suspicion"] = {}
			enemy["ci_suspicion"][side] = state["tp"]
			add_log("怀疑与肃清 · %s 获得怀疑指示物。" % enemy["name"])


func _kas_distance(a: Dictionary, b: Dictionary) -> float:
	var terrain: Array = state["map"]["terrains"]
	return KTGeometry.edge_distance_3d(a["pos"], a["base_radius"], KTGeometry.elevation_at(a["pos"], terrain),
		b["pos"], b["base_radius"], KTGeometry.elevation_at(b["pos"], terrain))


func _kas_visible(a: Dictionary, b: Dictionary) -> bool:
	var terrain: Array = state["map"]["terrains"]
	return KTGeometry.has_visibility(a["pos"], a["base_radius"], KTGeometry.elevation_at(a["pos"], terrain),
		b["pos"], b["base_radius"], KTGeometry.elevation_at(b["pos"], terrain), terrain)


func _kas_engaged(op: Dictionary) -> bool:
	return not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty()


func kasrkin_medic_offer() -> Dictionary:
	var queue: Array = state.get("kas_medic_offers", [])
	return {} if queue.is_empty() else queue[0]


func kasrkin_before_damage(target: Dictionary, damage: int, session: Dictionary, source_uid := "") -> int:
	if target.get("team_id") != "IMP-KAS" or damage < int(target["wounds_cur"]) or is_ai_side(target["side"]):
		return damage
	if state.get("kas_rescue_protected", []).has(target["uid"]):
		return maxi(0, int(target["wounds_cur"]) - 1)
	var side: Dictionary = state["sides"][target["side"]]
	if side.get("kas_medic_used", false) or not _on_board(target) or _kas_engaged(target):
		return damage
	for op: Dictionary in state["operatives"]:
		if op["op_id"] != "kas_medic" or op == target or op["side"] != target["side"] or not _on_board(op) or _kas_engaged(op):
			continue
		if session.get("kas_shooting_targets", []).has(op["uid"]) or _kas_distance(op, target) > 3.0001 or not _kas_visible(op, target):
			continue
		side["kas_medic_used"] = true
		if not state.has("kas_medic_offers"):
			state["kas_medic_offers"] = []
		if not state.has("kas_rescue_protected"):
			state["kas_rescue_protected"] = []
		var killer: String = session.get("defender_uid", "") if session.get("attacker_uid") == target["uid"] else session.get("attacker_uid", source_uid)
		state["kas_medic_offers"].append({"medic_uid": op["uid"], "target_uid": target["uid"], "side": target["side"], "killer": killer})
		state["kas_rescue_protected"].append(target["uid"])
		return maxi(0, int(target["wounds_cur"]) - 1)
	return damage


func resolve_kasrkin_medic(accept: bool) -> void:
	var offer := kasrkin_medic_offer()
	if offer.is_empty():
		return
	state["kas_medic_offers"].pop_front()
	var medic := get_op(offer["medic_uid"])
	var target := get_op(offer["target_uid"])
	if accept and _on_board(medic):
		target["kas_saved_tp"] = state["tp"]
		for op: Dictionary in [medic, target]:
			op["kas_rescue_penalty"] = true
			if state["active_op_uid"] == op["uid"] and not state["active_is_counteract"]:
				op["kas_penalty_skip_end"] = true
		if state["active_op_uid"] == target["uid"] and not state["active_is_counteract"]:
			state["kas_end_after_action"] = target["uid"]
		_queue_kasrkin_followup("medic_dash", offer["side"], [target["uid"]], "", medic["uid"])
		add_log("医务兵！【%s】救下【%s】。" % [medic["name"], target["name"]])
	else:
		target["wounds_cur"] = 0
		target["incapacitated"] = true
		target["killed_by"] = offer["killer"]
		_trigger_grandfathers_blessing(target, 1)
		add_log("【%s】未接受救援，已失能。" % target["name"])
	recalculate_objectives_and_kills()
	if kasrkin_medic_offer().is_empty() and state.has("kas_pending_action_end"):
		var finished := get_op(state["kas_pending_action_end"])
		state.erase("kas_pending_action_end")
		complete_operative_action(finished)


func finish_kasrkin_damage_action() -> void:
	if kasrkin_medic_offer().is_empty():
		state.erase("kas_rescue_protected")


func finish_kasrkin_forced_activation() -> void:
	var uid: String = state.get("kas_end_after_action", "")
	if uid.is_empty() or not kasrkin_followup().is_empty() or not kasrkin_free_action().is_empty() or has_guard_interrupt():
		return
	state.erase("kas_end_after_action")
	if state["active_op_uid"] == uid:
		end_operative_activation()


func _kas_board_point(pos: Vector2) -> bool:
	return Rect2(0, 0, float(state["map"]["width"]), float(state["map"]["height"])).has_point(pos)


func kasrkin_point_preview(uid: String, ability: String, pos: Vector2) -> Dictionary:
	if ability == "kas_place_mine":
		var op := get_op(uid)
		return {"ok": not op.is_empty() and _kas_mine_pos_ok(op, pos), "reason": "须在自身控制范围内且在敌方控制范围外"}
	return {"ok": _kas_board_point(pos), "reason": "须在杀戮区内"}


func kasrkin_tie_markers(side_id: String, after_firefight: bool) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var side: Dictionary = state["sides"][side_id]
	if side["team_id"] != "IMP-KAS" or int(side["cp"]) < hoa_ploy_cost(side_id, "kas_no_ground") or side["used_ploys_tp"].has("kas_no_ground"):
		return result
	if after_firefight:
		for obj: Dictionary in state["map"]["objectives"]:
			result.append({"id": obj["id"], "label": obj["name"], "pos": obj["pos"], "type": "objective"})
	else:
		for mark: Dictionary in _eq_marks():
			if mark["side"] == side_id and mark["kind"] in ["intel", "retrieval", "banner","key"]:
				var label: String = {"key":"密钥", "intel": "情报标识", "retrieval": "回收标识", "banner": "旗帜"}[mark["kind"]]
				result.append({"id": mark["kind"], "type": "mission", "pos": mark["pos"],
					"label": "%s (%.1f, %.1f)" % [label, mark["pos"].x, mark["pos"].y]})
	return result


func use_kasrkin_tie(side_id: String, chosen: Dictionary, after_firefight: bool) -> Dictionary:
	if state["phase"] != "FIREFIGHT" or has_guard_interrupt() or not kasrkin_free_action().is_empty() \
			or not kasrkin_tie_markers(side_id, after_firefight).has(chosen):
		return {"ok": false, "msg": "当前不能对该标识使用寸土不让"}
	var active := get_op(str(state["active_op_uid"]))
	var offer := kasrkin_followup()
	if after_firefight:
		if offer.get("kind") != "no_ground_end" or offer.get("side") != side_id:
			return {"ok": false, "msg": "当前不是交战结束时机"}
	elif active.is_empty() or active["side"] != side_id or not offer.is_empty():
		return {"ok": false, "msg": "须在己方特工激活期间使用"}
	push_undo()
	var side: Dictionary = state["sides"][side_id]
	side["cp"] = int(side["cp"]) - hoa_ploy_cost(side_id, "kas_no_ground")
	side["used_ploys_tp"].append("kas_no_ground")
	hoa_commit_ploy_payment(side_id, "kas_no_ground", 1)
	side["kas_ties"] = chosen.duplicate()
	side["kas_ties"]["active"] = state["active_op_uid"]
	add_log("【%s】对 %s 发动寸土不让。" % [side["name"], chosen["label"]])
	recalculate_objectives_and_kills()
	if after_firefight:
		state["kas_followups"].pop_front()
		_finish_turning_point()
	return {"ok": true}


func _set_kasrkin_sweep(side_id: String, pos: Vector2) -> void:
	state["sides"][side_id]["kas_sweep"] = pos
	var marks := _eq_marks()
	for i in range(marks.size() - 1, -1, -1):
		if marks[i].get("kind") == "kas_sweep" and marks[i]["side"] == side_id:
			marks.remove_at(i)
	marks.append({"kind": "kas_sweep", "side": side_id, "pos": pos})


func kasrkin_relocate_targets(side_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for op: Dictionary in state["operatives"]:
		if op["side"] != side_id or not _on_board(op):
			continue
		if not state["operatives"].any(func(enemy):
			return enemy["side"] != side_id and _on_board(enemy) and _kas_distance(op, enemy) <= 3.0001):
			result.append(op)
	return result


func kasrkin_followup() -> Dictionary:
	var pending: Array = state.get("kas_followups", [])
	return {} if pending.is_empty() else pending[0]


func _queue_kasrkin_followup(kind: String, side_id: String, uids: Array, source := "", destination := "") -> void:
	if uids.is_empty() or is_ai_side(side_id):
		return
	if not state.has("kas_followups"):
		state["kas_followups"] = []
	state["kas_followups"].append({"kind": kind, "side": side_id, "uids": uids.duplicate(), "source": source, "destination": destination})


func _kasrkin_open_firefight() -> void:
	var side_id := "B" if state["initiative_side"] == "A" else "A"
	var side: Dictionary = state["sides"][side_id]
	if side["team_id"] != "IMP-KAS" or int(side["cp"]) < 1:
		return
	var choices: Array[String] = []
	for op: Dictionary in state["operatives"]:
		if op["side"] == side_id and _on_board(op):
			choices.append(op["uid"])
	_queue_kasrkin_followup("seize", side_id, choices)


const KAS_TEMPORARY_FIELDS := ["ap_left", "actions_taken", "shoot_count", "fight_count", "kas_first_shot_rapid",
	"moved_reposition_or_charge", "moved_distance_activation", "heavy_fired_this_activation", "heavy_reposition_only_fired",
	"heavy_dash_only_fired", "bolt_or_psychic_shot", "heavy_sniper_shot", "psychic_weapons_used"]


func kasrkin_free_action() -> Dictionary:
	return state.get("kas_free_action", {})


func begin_kasrkin_followup(uid: String, engage := true) -> Dictionary:
	var offer := kasrkin_followup()
	var op := get_op(uid)
	if offer.is_empty() or not offer["uids"].has(uid) or op.is_empty() or not _on_board(op) \
			or has_guard_interrupt() or not kasrkin_free_action().is_empty():
		return {"ok": false, "msg": "当前不能由这名特工执行插入行动"}
	var kind: String = offer["kind"]
	if kind == "mine_dash" and state["active_op_uid"] == uid and int(op["shoot_count"]) >= 2:
		return {"ok": false, "msg": "迅速开火两次后，本次激活不能移动"}
	var side: Dictionary = state["sides"][offer["side"]]
	var ploy := "kas_seize" if kind == "seize" else ("kas_cover_retreat" if kind == "cover" else "")
	var cost := hoa_ploy_cost(offer["side"], ploy)
	if not ploy.is_empty() and (int(side["cp"]) < cost or side["used_ploys_tp"].has(ploy)):
		return {"ok": false, "msg": "该交战计谋不可用"}
	push_undo()
	var saved := {}
	for field: String in KAS_TEMPORARY_FIELDS:
		if op.has(field):
			saved[field] = op[field]
		match field:
			"actions_taken", "psychic_weapons_used": op[field] = []
			"ap_left": op[field] = 1
			"shoot_count", "fight_count", "moved_distance_activation": op[field] = 0
			_: op[field] = false
	state["kas_free_action"] = {"kind": kind, "uid": uid, "saved": saved,
		"active": state["active_op_uid"], "phase": state["phase"], "turn": state["turn_side"],
		"counteract": state["active_is_counteract"], "order": op["order"], "destination": offer["destination"], "source": offer["source"]}
	state["phase"] = "FIREFIGHT"
	state["turn_side"] = op["side"]
	state["active_op_uid"] = uid
	state["active_is_counteract"] = false
	if kind == "cover" and engage:
		op["order"] = "engage"
	if not ploy.is_empty():
		side["cp"] = int(side["cp"]) - cost
		side["used_ploys_tp"].append(ploy)
		hoa_commit_ploy_payment(offer["side"], ploy, 1)
		add_log("【%s】发动%s" % [side["name"], "把握先机" if kind == "seize" else "掩护撤退"])
	if kind == "relocate":
		offer["uids"].erase(uid)
		if offer["uids"].is_empty():
			state["kas_followups"].pop_front()
	else:
		state["kas_followups"].pop_front()
	return {"ok": true}


func skip_kasrkin_followup() -> void:
	if not kasrkin_free_action().is_empty():
		push_undo()
		_finish_kasrkin_free_action(false)
	elif not kasrkin_followup().is_empty() and not has_guard_interrupt():
		push_undo()
		var offer: Dictionary = state["kas_followups"].pop_front()
		if offer["kind"] == "cover":
			complete_operative_action(get_op(offer["source"]))
		elif offer["kind"] == "no_ground_end":
			_finish_turning_point()
	finish_kasrkin_forced_activation()
	_ci_resume()


func _finish_kasrkin_free_action(committed: bool) -> void:
	var context: Dictionary = state.get("kas_free_action", {})
	if context.is_empty():
		return
	state.erase("kas_free_action")
	var op := get_op(context["uid"])
	for field: String in KAS_TEMPORARY_FIELDS:
		if context["saved"].has(field):
			op[field] = context["saved"][field]
		else:
			op.erase(field)
	if not committed:
		op["order"] = context["order"]
	state["active_op_uid"] = context["active"]
	state["phase"] = context["phase"]
	state["turn_side"] = context["turn"]
	state["active_is_counteract"] = context["counteract"]
	if committed and context["active"] == context["uid"] and context["kind"] in ["mine_dash", "medic_dash"]:
		op["kas_moved_free"] = true
	if context["kind"] == "cover":
		if has_guard_interrupt():
			state["kas_cover_complete"] = context["source"]
		else:
			complete_operative_action(get_op(context["source"]))
	if str(context["kind"]).begins_with("ci_stride_"):
		_ci_resume()


func _filter_kasrkin_free_actions(op: Dictionary, actions: Dictionary) -> void:
	var context := kasrkin_free_action()
	if context.get("uid") != op["uid"]:
		return
	for id: String in actions:
		var kind: String = context["kind"]
		var allowed := (id == "dash" if kind in ["relocate", "mine_dash", "medic_dash", "hoa_dash", "ci_stride_dash"] else
			id == "charge" if kind == "ci_stride_charge" else
			id == "shoot" if kind == "cover" else id not in KAS_MOVES and int(actions[id]["cost"]) == 1)
		if not allowed:
			actions[id]["enabled"] = false
			actions[id]["reason"] = "当前插入行动不可选"


func get_strategic_ploy_options(side_id: String) -> Array[Dictionary]:
	var side_state: Dictionary = state["sides"][side_id]
	var team_id := str(side_state["team_id"])
	var used: Array = side_state["used_ploys_tp"]
	var out: Array[Dictionary] = []

	if team_id == "IMP-AOD":
		# IMP-AOD Doctrine Warfare (条令战争): while aod_sergeant (Devastator/Tactical) or aod_assault_sergeant
		# (Assault/Tactical) is in the killzone, once per battle each, that Combat Doctrine costs 0CP!
		var has_sgt := false
		var has_asgt := false
		for s_op in state["operatives"]:
			var sod: Dictionary = s_op
			if str(sod["side"]) != side_id or not _on_board(sod):
				continue
			if str(sod["op_id"]) == "aod_sergeant":
				has_sgt = true
			elif str(sod["op_id"]) == "aod_assault_sergeant":
				has_asgt = true
		var free_used: Array = side_state.get("doctrine_free_used", [])
		var free_dev: bool = has_sgt and not free_used.has("doctrine_devastator")
		var free_tac: bool = (has_sgt or has_asgt) and not free_used.has("doctrine_tactical")
		var free_ass: bool = has_asgt and not free_used.has("doctrine_assault")
		out.append({
			"id": "doctrine_devastator",
			"ploy_key": "战斗条令",
			"title": "战斗条令：毁灭 (>6\"平衡)%s" % (" (军士0CP!)" if free_dev else ""),
			"cost": 0 if free_dev else 1,
			"used": used.has("战斗条令"),
			"free_doctrine": free_dev,
			"desc": "对 6\" 外目标远程射击获得【平衡】（免费重掷 1 枚攻击骰）。"
		})
		out.append({
			"id": "doctrine_tactical",
			"ploy_key": "战斗条令",
			"title": "战斗条令：战术 (≤6\"平衡)%s" % (" (军士0CP!)" if free_tac else ""),
			"cost": 0 if free_tac else 1,
			"used": used.has("战斗条令"),
			"free_doctrine": free_tac,
			"desc": "对 6\" 内目标远程射击获得【平衡】（免费重掷 1 枚攻击骰）。"
		})
		out.append({
			"id": "doctrine_assault",
			"ploy_key": "战斗条令",
			"title": "战斗条令：突击 (近战平衡)%s" % (" (军士0CP!)" if free_ass else ""),
			"cost": 0 if free_ass else 1,
			"used": used.has("战斗条令"),
			"free_doctrine": free_ass,
			"desc": "近战与反击获得【平衡】（免费重掷 1 枚攻击骰）。"
		})
		out.append({
			"id": "know_no_fear",
			"ploy_key": "他们无所畏惧",
			"title": "他们无所畏惧",
			"cost": 1,
			"used": used.has("他们无所畏惧"),
			"desc": "本转折点忽略全部死亡天使特工因【受创】导致的移动与命中恶化。"
		})
		out.append({
			"id": "indomitus",
			"ploy_key": "不屈不挠",
			"title": "不屈不挠",
			"cost": 1,
			"used": used.has("不屈不挠"),
			"desc": "被射击掷出 2 枚以上防御失败时，自动将其中 1 枚转化为普通豁免成功！"
		})
	elif team_id == "CHAOS-PM":
		# CHAOS-PM Strategic Ploys
		var free_contagion := false
		for op in state["operatives"]:
			if op["side"] == side_id and _on_board(op) and str(op["op_id"]) == "pm_icon_bearer" and _in_enemy_territory(op):
				free_contagion = true
				break
		out.append({
			"id": "contagion",
			"ploy_key": "传染",
			"title": "传染%s" % (" (圣像0CP!)" if free_contagion else ""),
			"cost": 0 if free_contagion else 1,
			"used": used.has("传染"),
			"desc": "3\" 内可见带毒敌军（或持徽手 3\" 内任意敌军）移动 -2\" 且命中恶化 +1！"
		})
		out.append({
			"id": "plodding_death",
			"ploy_key": "慢步死亡",
			"title": "慢步死亡",
			"cost": 1,
			"used": used.has("慢步死亡"),
			"desc": "移动不超过 3\" 的激活中射击/近战及全部反击获得【无休】重掷！"
		})
		out.append({
			"id": "cloud_of_flies",
			"ploy_key": "飞蝇云",
			"title": "飞蝇云",
			"cost": 1,
			"used": used.has("飞蝇云"),
			"desc": "在战团中心释放飞蝇云标识，1\" 内友军受 3\" 外射击自动享有【重型遮挡】！"
		})
		var has_nurgling_tgt: bool = not _find_nurgling_victim(side_id).is_empty()
		out.append({
			"id": "nurglings",
			"ploy_key": "纳垢灵",
			"title": "纳垢灵骚扰",
			"cost": 1,
			"used": used.has("纳垢灵"),
			"can_use": has_nurgling_tgt,
			"desc": "令 3\" 内（或 7\" 内带毒）最近一名敌方特工陷入纠缠，APL -1！" if has_nurgling_tgt else "当前 3\" 内无敌军且 7\" 内无带毒敌军（暂不可发动）"
		})
	elif team_id == "IMP-DW":
		var cost := deathwatch_ploy_cost(side_id, "strategy")
		for choice in [["dw_mission_conceal", "隐匿"], ["dw_mission_engage", "交战"]]:
			out.append({"id": choice[0], "ploy_key": "任务战术", "title": "任务战术 · " + choice[1],
				"cost": cost, "used": used.has("任务战术"), "desc": "攻击或反击带该命令的目标时获得平衡。"})
		out.append({"id": "dw_long_vigil", "ploy_key": "漫长警戒", "title": "漫长警戒",
			"cost": cost, "used": used.has("漫长警戒"), "desc": "完全位于己方领地内的友军可重投一枚防御骰。"})
		out.append({"id": "dw_shield", "ploy_key": "戮敌坚盾", "title": "戮敌坚盾",
			"cost": cost, "used": used.has("戮敌坚盾"), "desc": "完全位于敌方领地内时，至少 4 点的普通武器伤害减少 1。"})
		out.append({
			"id": "know_no_fear", "ploy_key": "他们无所畏惧", "title": "他们无所畏惧",
			"cost": deathwatch_ploy_cost(side_id, "strategy"), "used": used.has("他们无所畏惧"),
			"desc": "本转折点忽略受创导致的属性变化。"
		})
	elif team_id == "IMP-KAS":
		for id: String in KAS_STRATEGY:
			var spec: Array = KAS_STRATEGY[id]
			var targets: Array = kasrkin_relocate_targets(side_id) if id == "kas_relocate" else []
			var can_use := id != "kas_relocate" or (int(state["tp"]) > 1 and not targets.is_empty())
			var free := id == "kas_relocate" and targets.any(func(op): return op["op_id"] == "kas_recon")
			out.append({"id": id, "ploy_key": spec[0], "title": spec[0], "desc": spec[1],
				"cost": 0 if free else 1, "used": used.has(spec[0]), "can_use": can_use,
				"requires_choice": id in ["kas_relocate", "kas_sweep"]})
	elif team_id == HOA_TEAM:
		for id in HOA_STRATEGY:
			var spec: Array = HOA_STRATEGY[id]
			out.append({"id": id, "title": spec[0], "ploy_key": spec[0], "desc": spec[1], "cost": 1, "used": used.has(spec[0])})
	elif team_id == Legion.TEAM:
		for entry: Dictionary in KTData.get_ploys(team_id, "战略计谋"):
			var heal: bool = entry.id == "ld_heal"
			out.append({"id":entry.id, "title":entry.title, "ploy_key":entry.title, "desc":entry.body,
				"cost":1, "used":used.has(entry.title), "requires_choice":heal,
				"can_use":not heal or not legion_wounded(side_id).is_empty()})
	elif team_id == Celestian.TEAM:
		var targets := ci_suspicion_targets(side_id)
		for entry: Dictionary in KTData.get_ploys(team_id, "战略计谋"):
			var id: String = entry["id"]
			var suspicion := id == "ci_suspicion"
			var free := suspicion and targets.any(func(target): return int(target["cost"]) == 0)
			out.append({"id": id, "title": entry["title"], "ploy_key": entry["title"], "desc": entry["body"],
				"cost": 0 if free else 1, "used": used.has(entry["title"]), "requires_choice": suspicion,
				"can_use": not suspicion or not targets.is_empty()})
	return out


func legion_wounded(sid: String) -> Array:
	return state["operatives"].filter(func(o): return o["side"] == sid and _on_board(o) and o["wounds_cur"] < o["wounds_max"])


func use_strategic_ploy(side_id: String, option_id: String, choice: Variant = null) -> Dictionary:
	if not _is_strategy_turn(side_id) or not kasrkin_followup().is_empty() or not ci_offer().is_empty():
		return {"ok": false, "msg": "当前不是该方的战略计谋时机"}

	if state["sides"][side_id].get("ld_markers",[]).size() == 1:
		return {"ok":false,"msg":"请先放置第二枚具现标识"}
	var options := get_strategic_ploy_options(side_id)
	var chosen := {}
	for opt in options:
		if str(opt["id"]) == option_id:
			chosen = opt
			break
	if chosen.is_empty():
		return {"ok": false, "msg": "未找到计谋"}
	if bool(chosen["used"]):
		return {"ok": false, "msg": "本转折点已使用过该战略计谋"}

	var side_state: Dictionary = state["sides"][side_id]
	var cost := int(chosen["cost"])
	if option_id == "ld_heal" and not legion_wounded(side_id).has(get_op(str(choice))):
		return {"ok":false, "msg":"请选择受伤的场上特工"}
	var suspicion_target := {}
	if option_id == "ci_suspicion":
		for target: Dictionary in ci_suspicion_targets(side_id):
			if target["id"] == choice:
				suspicion_target = target
				break
		if suspicion_target.is_empty():
			return {"ok": false, "msg": "请选择一个敌方特工或标识"}
		cost = int(suspicion_target["cost"])
	var relocations: Array[String] = []
	if option_id == "kas_sweep" and (not choice is Vector2 or not _kas_board_point(choice)):
		return {"ok": false, "msg": "请选择杀戮区内的位置"}
	if option_id == "kas_relocate":
		var anchor := get_op(str(choice))
		if not chosen.get("can_use", false) or not kasrkin_relocate_targets(side_id).has(anchor):
			return {"ok": false, "msg": "请选择距离所有敌方特工 3″ 外的友方特工"}
		cost = 0 if anchor["op_id"] == "kas_recon" else 1
		for op: Dictionary in kasrkin_relocate_targets(side_id):
			if op == anchor or _kas_distance(anchor, op) <= 3.0001:
				relocations.append(op["uid"])
	if int(side_state["cp"]) < cost:
		return {"ok": false, "msg": "CP 命令点不足"}

	var nurgling_victim := {}
	if option_id == "nurglings":
		nurgling_victim = _find_nurgling_victim(side_id)
		if nurgling_victim.is_empty():
			return {"ok": false, "msg": "3\" 内无敌方特工（或 7\" 内无带毒敌军）"}

	push_undo()
	if cost == 0 and side_state["team_id"] == "IMP-DW":
		_spend_deathwatch_command(side_state, "strategy")
	if side_state["team_id"] == HOA_TEAM:
		side_state["hoa_first_plan"] = true
	side_state["cp"] = int(side_state["cp"]) - cost
	var pkey := str(chosen["ploy_key"])
	side_state["used_ploys_tp"].append(pkey)
	if not side_state["active_ploys"].has(pkey):
		side_state["active_ploys"].append(pkey)
	if option_id == "ld_heal":
		var healed := get_op(str(choice))
		healed["wounds_cur"] = mini(healed["wounds_max"], healed["wounds_cur"] + Legion.level(healed, state))
	elif option_id == "ld_malice":
		side_state["ld_malice"] = mini(4, state["tp"])
	if option_id in ["dw_mission_conceal", "dw_mission_engage"]:
		side_state["dw_mission_order"] = "conceal" if option_id == "dw_mission_conceal" else "engage"
	if option_id == "kas_sweep":
		_set_kasrkin_sweep(side_id, choice)
	if not suspicion_target.is_empty():
		_ci_mark_suspicion(side_id, suspicion_target)

	if option_id == "doctrine_devastator":
		side_state["combat_doctrine"] = "devastator"
		if bool(chosen.get("free_doctrine", false)):
			if not side_state.has("doctrine_free_used"):
				side_state["doctrine_free_used"] = []
			(side_state["doctrine_free_used"] as Array).append(option_id)
	elif option_id == "doctrine_tactical":
		side_state["combat_doctrine"] = "tactical"
		if bool(chosen.get("free_doctrine", false)):
			if not side_state.has("doctrine_free_used"):
				side_state["doctrine_free_used"] = []
			(side_state["doctrine_free_used"] as Array).append(option_id)
	elif option_id == "doctrine_assault":
		side_state["combat_doctrine"] = "assault"
		if bool(chosen.get("free_doctrine", false)):
			if not side_state.has("doctrine_free_used"):
				side_state["doctrine_free_used"] = []
			(side_state["doctrine_free_used"] as Array).append(option_id)
	elif option_id == "cloud_of_flies":
		# Place Cloud of Flies at the Plague Marine that has advanced furthest from its own zone
		var own_dz: Rect2 = state["map"]["drop_zone_a"] if side_id == "A" else state["map"]["drop_zone_b"]
		var anchor := Vector2(15.0, 11.0)
		var best_d := -1.0
		for op in state["operatives"]:
			if op["incapacitated"] or str(op["side"]) != side_id:
				continue
			var d := (op["pos"] as Vector2).distance_to(own_dz.get_center())
			if d > best_d:
				best_d = d
				anchor = op["pos"]
		state["markers"].append({"kind": "cloud_of_flies", "side": side_id, "pos": anchor, "name": "飞蝇云"})
	elif option_id == "nurglings":
		if not nurgling_victim.is_empty():
			var opp_side: Dictionary = state["sides"][nurgling_victim["side"]]
			if not KTCombat.has_chapter_tactic(opp_side, nurgling_victim, "resolute"):
				nurgling_victim["apl_mod"] = maxi(-1, int(nurgling_victim.get("apl_mod", 0)) - 1)
			add_log("🐛 纳垢灵扑向【%s】，使其下次激活 APL -1！" % str(nurgling_victim["name"]))

	add_log("🃏 【%s】发动战略计谋《%s》(-%dCP)" % [str(side_state["name"]), str(chosen["title"]), cost])
	state["consecutive_strategy_passes"] = 0
	state["turn_side"] = "B" if side_id == "A" else "A"
	if not relocations.is_empty():
		_queue_kasrkin_followup("relocate", side_id, relocations)
	return {"ok": true}


func _find_nurgling_victim(pm_side: String) -> Dictionary:
	var best := {}
	var best_d := 999.0
	var terrains_n: Array = state["map"]["terrains"]
	for enemy in state["operatives"]:
		if enemy["incapacitated"] or not bool(enemy.get("deployed", true)) or str(enemy["side"]) == pm_side:
			continue
		var max_r := 7.05 if bool(enemy.get("poisoned", false)) else 3.05
		var z_en := KTGeometry.elevation_at(enemy["pos"], terrains_n)
		for pm in state["operatives"]:
			if pm["incapacitated"] or not bool(pm.get("deployed", true)) or str(pm["side"]) != pm_side:
				continue
			var z_pm := KTGeometry.elevation_at(pm["pos"], terrains_n)
			var d := KTGeometry.edge_distance_3d(pm["pos"], float(pm["base_radius"]), z_pm, enemy["pos"], float(enemy["base_radius"]), z_en)
			if d <= max_r and d < best_d:
				best_d = d
				best = enemy
	return best


const PRIMARY_OP_NAMES := {"key": "关键行动", "kill": "击杀行动", "tac": "战术行动"}


## Rulebook p.106: in TP1, as a strategic gambit, each player secretly picks one of the three ops
## as their Primary Op. Revealed at the end of the battle for bonus VP (half of that op, rounded up).
func needs_primary_op(side_id: String) -> bool:
	return str(state.get("phase", "")) == "STRATEGY" and int(state["tp"]) == 1 and str(state["sides"][side_id]["primary_op"]).is_empty()


func choose_primary_op(side_id: String, op_id: String) -> Dictionary:
	if not _is_strategy_turn(side_id):
		return {"ok": false, "msg": "当前不是该方行动"}
	if not needs_primary_op(side_id):
		return {"ok": false, "msg": "主要行动 op 只能在第一转折点选择一次"}
	if not PRIMARY_OP_NAMES.has(op_id):
		return {"ok": false, "msg": "未知的行动 op"}
	push_undo()
	state["sides"][side_id]["primary_op"] = op_id
	add_log("🂠 【%s】秘密选定了主要行动 op（战斗结束时揭示）。" % str(state["sides"][side_id]["name"]))
	state["consecutive_strategy_passes"] = 0
	state["turn_side"] = "B" if side_id == "A" else "A"
	return {"ok": true}


## VP a side has scored from one op ("key" | "kill" | "tac").
func op_vp(side_id: String, op_id: String) -> int:
	return int(state["sides"][side_id].get("vp_" + op_id, 0))


## End-of-battle Primary Op bonus: half the VP scored from that op, rounded up.
func primary_bonus(side_id: String) -> int:
	var prim := str(state["sides"][side_id]["primary_op"])
	if prim.is_empty():
		return 0
	return int((op_vp(side_id, prim) + 1) / 2)


func strategy_end_pending() -> bool:
	return state.get("phase") == "STRATEGY" and int(state.get("consecutive_strategy_passes", 0)) >= 2


func _is_strategy_turn(side_id: String, allow_reply := false) -> bool:
	return (allow_reply or not state.has("t26_reply")) and state.get("phase") == "STRATEGY" and state["turn_side"] == side_id and not strategy_end_pending()


func pass_strategy(side_id: String, wait_for_confirmation := false) -> Dictionary:
	if state.has("t26_reply"):
		return {"ok":false,"msg":"请先从对手提名的三人中选择两人"}
	if state["sides"].get(side_id,{}).get("ld_markers",[]).size() == 1:
		return {"ok":false,"msg":"请先放置第二枚具现标识"}
	if not _is_strategy_turn(side_id) or not kasrkin_followup().is_empty() or not hoa_offer().is_empty() or not ci_offer().is_empty():
		return {"ok": false, "msg": "当前不是该方行动"}
	if needs_primary_op(side_id):
		return {"ok": false, "msg": "第一转折点须先秘密选择主要行动 op（规则 p.106）"}
	push_undo()
	var side: Dictionary = state["sides"][side_id]
	if side["team_id"] == HOA_TEAM and not side.get("hoa_first_plan", false):
		side["hoa_first_plan"] = true
		if state["operatives"].any(func(op):
			return op["side"] == side_id and str(op["op_id"]).begins_with("hoa_archsybarite") and _on_board(op)):
			side["cp"] += 1
			add_log("狡诈：%s 获得 1 CP。" % side["name"])
	add_log("⏭️ 【%s】跳过战略计谋。" % str(side["name"]))
	state["consecutive_strategy_passes"] = int(state["consecutive_strategy_passes"]) + 1
	if not strategy_end_pending():
		state["turn_side"] = "B" if side_id == "A" else "A"
	elif not wait_for_confirmation:
		_enter_firefight()
	return {"ok": true}


func confirm_strategy_end() -> Dictionary:
	if not strategy_end_pending():
		return {"ok": false, "msg": "双方尚未连续跳过战略行动"}
	push_undo()
	_enter_firefight()
	return {"ok": true}


func _enter_firefight() -> void:
	state["phase"] = "FIREFIGHT"
	state["turn_side"] = str(state["initiative_side"])
	_kasrkin_open_firefight()
	add_log("⏭️ 双方准备就绪，正式进入 TP%d【交战阶段】！" % int(state["tp"]))


# ==============================================================================
# PHASE 3: FIREFIGHT PHASE (Activations, Movement, Actions, Counteract)
# ==============================================================================

func can_operative_be_selected_for_turn(op: Dictionary) -> Dictionary:
	if not ci_offer().is_empty():
		return {"ok": false, "reason": "请先处理洁天使隐伏者的抉择"}
	if has_guard_interrupt():
		return {"ok": false, "reason": "请先处理戒备反应"}
	if not kasrkin_medic_offer().is_empty() or not kasrkin_followup().is_empty():
		return {"ok": false, "reason": "请先处理当前插入行动"}
	if not hoa_offer().is_empty() or state.has("hoa_scheme_offer") or state.has("hoa_chain_offer"):
		return {"ok": false, "reason": "请先处理执政官之手的抉择"}
	if str(state["phase"]) != "FIREFIGHT":
		return {"ok": false, "counteract": false, "reason": "当前不在交战阶段"}
	if not str(state["active_op_uid"]).is_empty():
		return {"ok": false, "counteract": false, "reason": "已有正在激活的特工"}
	if op["incapacitated"] or str(op["side"]) != str(state["turn_side"]):
		return {"ok": false, "counteract": false, "reason": "轮到【%s】行动" % str(state["sides"][state["turn_side"]]["name"])}
	if op.get("team_id") == Legion.TEAM and not op.get("deployed", true) and not Legion.reserves(self, op["side"]).has(op):
		return {"ok":false, "counteract":false, "reason":"预备队须等待场上特工激活完毕"}
	var remaining := disruption_remaining(op)
	if remaining > 0:
		return {"ok": false, "counteract": false, "reason": "受干扰：需另有 %d 名队友先激活，或最后激活" % remaining}

	var my_ready := count_ready_operatives(str(op["side"]))
	var opp_side := "B" if str(op["side"]) == "A" else "A"
	var opp_ready := count_ready_operatives(opp_side)

	if bool(op["ready"]):
		return {"ok": true, "counteract": false, "reason": "点击激活该特工"}

	# Counteract check (反应): All friendly operatives expended, opponent still has ready operatives,
	# and Astartes allows Counteract regardless of Engage/Conceal order!
	var order_allows := _counter_order(op)
	if my_ready == 0 and opp_ready > 0 and order_allows and not bool(op["counteracted_tp"]) and not bool(state.get("counteract_declined", false)) and int(op.get("dw_guard_rearm_tp", 0)) != int(state["tp"]):
		var reason := "可免费执行两项不同的反应行动（各限 1AP）" if op.get("team_id") == "IMP-DW" else "可执行反应（免费 1AP 行动）"
		return {"ok": true, "counteract": true, "reason": reason}

	return {"ok": false, "counteract": false, "reason": "该特工本转折点已行动完毕"}


func count_ready_operatives(side_id: String) -> int:
	var c := 0
	var reserves := 0
	for op in state["operatives"]:
		if not op["incapacitated"] and str(op["side"]) == side_id and bool(op["ready"]):
			if not op.get("deployed", true) and op.get("team_id") == Legion.TEAM:
				reserves += 1
			else:
				c += 1
	if reserves > 0:
		c += mini(reserves, maxi(0, 2 - int(state["sides"][side_id].get("ld_arrivals", 0))))
	return c


func activate_operative(uid: String, chosen_order: String = "", clear_poison_first := false, point := Vector2.INF, choice := "", flag := false) -> Dictionary:
	var op := get_op(uid)
	if op.is_empty():
		return {"ok": false, "msg": "特工不存在"}
	var check := can_operative_be_selected_for_turn(op)
	if not bool(check["ok"]):
		return {"ok": false, "msg": str(check["reason"])}

	var arrival := {}
	if op.get("team_id") == Legion.TEAM:
		if not op.get("deployed", true):
			arrival = Legion.landing(self, op, point)
			if not arrival.ok:
				return {"ok":false, "msg":arrival.reason}
			if arrival.forced:
				chosen_order = "engage"
		else:
			point = op["pos"]
		if not choice.is_empty() and (arrival.is_empty() or op["op_id"] != "ld_spectral" or choice not in ["dash","fire"]):
			return {"ok":false, "msg":"仅诡影具现时可使用复仇烈焰"}
		if flag and (check.counteract or not Legion.banner(self, op, point)):
			return {"ok":false, "msg":"无法使用殁亡旌旗"}
	push_undo()
	var is_counteract := bool(check["counteract"])
	state["active_op_uid"] = uid
	state["active_is_counteract"] = is_counteract
	for side in state["sides"].values():
		side.erase("hoa_boost_used")
		side.erase("hoa_sensory_used")
	for fighter in state["operatives"]:
		fighter.erase("hoa_boost_used")
		fighter.erase("hoa_sensory_used")
	for key in ["hoa_cruel", "hoa_chain_denied", "hoa_darkness_target", "hoa_vision_used"]:
		op.erase(key)
	if not is_counteract:
		op.erase("hoa_bonus_apl")

	op["ignore_obscured"] = false # Sniper Optics expires on next activation start
	op["auspex_active"] = false
	if not is_counteract:
		op.erase("kas_scan")
	op["dw_auspex_active"] = false
	op["dw_servo_armed"] = false
	op["dw_cuff_used"] = is_counteract
	op.erase("ci_pursuit_active")
	op.erase("ci_charge_pursuit_reserved")
	op["dw_sweep_targets"] = []
	if op.get("op_id") == "dw_headhunter":
		_record_headtaker_visibility(op)
	op["moved_distance_activation"] = 0.0
	op["moved_reposition_or_charge"] = false
	op["heavy_fired_this_activation"] = false
	op["heavy_dash_only_fired"] = false
	op["heavy_reposition_only_fired"] = false
	op["actions_taken"] = []
	op.erase("kas_moved_free")
	op["shoot_count"] = 0
	op.erase("first_shot_weapon_id")
	op["fight_count"] = 0
	op["bolt_or_psychic_shot"] = false
	op["heavy_sniper_shot"] = false
	op["psychic_weapons_used"] = []

	if op.get("team_id") == Legion.TEAM:
		Legion.start(self, op, point, arrival, choice, flag)
		if is_counteract and op["op_id"] in Legion.SERGEANTS and chosen_order in ["conceal","engage"]:
			op["order"] = chosen_order
	if is_counteract:
		if op.get("guard_active",false):
			_clear_guard(op)
			add_log("【%s】放弃戒备并反应" % op["name"])
		op["counteracted_tp"] = true
		if op.get("team_id") == "IMP-DW":
			op["ap_left"] = 2
			add_log("⚡ 【%s】发起反应：可免费执行两项不同的行动，各限 1AP，合计最多移动 2″。" % op["name"])
		else:
			op["ap_left"] = 1
			add_log("⚡ 【%s】发起【反应】（获得 1AP，移动最多 2″）。" % str(op["name"]))
	else:
		if chosen_order in ["conceal", "engage"]:
			op["order"] = chosen_order
		if clear_poison_first and can_dw_clear_activation_poison(op):
			op["poisoned"] = false
			op["dw_cuff_used"] = true
			add_log("圣图斯-V 型生物监测手环：%s 清除毒素。" % op["name"])
		var side_state: Dictionary = state["sides"][op["side"]]
		side_state["activations_tp"] = int(side_state.get("activations_tp", 0)) + 1
		var eff_apl := int(op["apl_base"])
		if not KTCombat.has_chapter_tactic(side_state, op, "resolute"):
			eff_apl = maxi(1, eff_apl + int(op["apl_mod"]))
		if op.get("team_id") in ["IMP-KAS", HOA_TEAM, Celestian.TEAM, Legion.TEAM]:
			eff_apl = _op_apl(op)
		op["ap_left"] = eff_apl
		op["dw_cuff_ap_adjustment"] = int(op["apl_base"]) - eff_apl

		# Poison tick on activation! 排毒口 (within 3" of an enemy Plague Marine): no token -> D3, gain one
		# on a 3; already poisoned -> D3 damage instead of 1.
		var vented := _ventilator_in_range(op)
		if vented and not bool(op["poisoned"]):
			if Dice.one(rng,3,"排毒口 · 毒雾",op,"D3 掷出 3 时获得毒素指示物。") == 3:
				op["poisoned"] = true
				add_log("☣️ 排毒口毒雾（D3 = 3）：【%s】获得毒素指示物！" % str(op["name"]))
			Dice.result(rng,"获得毒素指示物" if op["poisoned"] else "未中毒")
		elif bool(op["poisoned"]):
			var pdmg := Dice.one(rng,3,"排毒口 · 毒伤",op,"已中毒，受到 D3 点伤害。") if vented else 1
			pdmg = kasrkin_before_damage(op, pdmg, {})
			if not kasrkin_medic_offer().is_empty():
				state["kas_pending_action_end"] = uid
			var before_p: int = int(op["wounds_cur"])
			op["wounds_cur"] = maxi(0, before_p - pdmg)
			var lost_p: int = before_p - int(op["wounds_cur"])
			add_log("☣️ 纳垢毒素发作%s！【%s】在激活开始时失去 %d 点耐伤（剩余 %d/%d）！" % [
				"（排毒口：D3）" if vented else "", str(op["name"]), pdmg, int(op["wounds_cur"]), int(op["wounds_max"])
			])
			_trigger_grandfathers_blessing(op, lost_p)
			if int(op["wounds_cur"]) <= 0:
				op["incapacitated"] = true
				op["ready"] = false
				state["active_op_uid"] = ""
				add_log("💀 【%s】被毒素侵蚀倒下！" % str(op["name"]))
				_tick_smoke_after_activation()
				recalculate_objectives_and_kills()
				_advance_firefight_turn(str(op["side"]))
				return {"ok": true, "died_to_poison": true}

		if op.has("hoa_poison"):
			_hoa_effect_damage(op, Dice.one(rng,3,"毒素",op,"激活时受到 D3 点伤害。"), op["hoa_poison"])
			recalculate_objectives_and_kills()
			if op["incapacitated"]:
				end_operative_activation()
				return {"ok": true, "died_to_poison": true}
		var ord_cn := "隐匿" if str(op["order"]) == "conceal" else "交战"
		add_log("▶ 激活【%s】（%s命令 · %d AP）" % [str(op["name"]), ord_cn, int(op["ap_left"])])
		if Celestian.is_celestian(op) and not is_ai_side(op["side"]) \
				and side_state.get("equipment", []).has("ci_flagellator") \
				and int(side_state.get("ci_flagellant_tp", 0)) != int(state["tp"]):
			CelestianActions.enqueue(self, {"kind": "flagellator", "side": op["side"], "source": uid})

	hoa_snapshot_action(op)
	return {"ok": true, "counteract": is_counteract}


func set_active_order(order_str: String) -> void:
	if has_guard_interrupt() or not kasrkin_free_action().is_empty() or not kasrkin_followup().is_empty():
		return
	var uid := str(state.get("active_op_uid", ""))
	if uid.is_empty() or bool(state.get("active_is_counteract", false)):
		return
	var op := get_op(uid)
	if not op.is_empty() and op["actions_taken"].is_empty():
		op["order"] = order_str
		add_log("🔄 【%s】将命令切换为【%s】" % [str(op["name"]), "隐匿" if order_str == "conceal" else "交战"])


func get_effective_move_inches(op: Dictionary, action_kind: String) -> float:
	if action_kind == "barricade_move":
		return maxf(0.0, get_effective_move_inches(op, "reposition") - 2.0)
	if bool(state.get("active_is_counteract", false)):
		# Rulebook p.11: Counteract operative cannot move more than 2" TOTAL across the entire Counteract (even with Wrath of Vengeance!).
		return maxf(0.0, 2.0 - float(op.get("moved_distance_activation", 0.0)))
	if action_kind == "dash":
		return 3.0
	if action_kind == "charge" and kasrkin_free_action().get("kind") == "ci_stride_charge":
		return 3.0

	var side_state: Dictionary = state["sides"][op["side"]]
	var m := float(op["move_base"]) - (2.0 if op.get("ld_form",false) else 0.0)
	if action_kind == "reposition" and _kas_has_skill(op, "move"):
		m += 1.0
	if action_kind == "charge":
		m += 2.0
	if op.get("ci_pursuit_active", false) or (action_kind == "charge" and ci_charge_pursuit_reserved(op)):
		return m + (1.0 if op.get("ci_inspired", false) or action_kind == "charge" else 0.0)

	var ignore_wounded: bool = bool(side_state["active_ploys"].has("他们无所畏惧")) or (str(side_state["team_id"]) == "CHAOS-PM" and bool(side_state.get("has_plague_bell", false)))
	var wounded: bool = (int(op["wounds_cur"]) * 2 < int(op["wounds_max"])) and not ignore_wounded and op.get("hoa_drug") != "agility"
	if wounded:
		m -= 2.0
	elif KTCombat.is_contagion_affected(op, state) or Celestian.null_field_affects(state, op):
		m -= 2.0

	return maxf(2.0, m)


func ci_charge_pursuit_reserved(op: Dictionary) -> bool:
	return op.get("ci_charge_pursuit_reserved", false) and state["active_op_uid"] == op["uid"] \
		and kasrkin_free_action().is_empty() and not state["sides"][op["side"]]["used_ploys_tp"].has("ci_pursuit") \
		and (int(state["sides"][op["side"]]["cp"]) > 0 or int(op.get("ci_exemplar_tp", 0)) != int(state["tp"]))


const BREACHING_CHARGE_EQUIPMENT := "UNI-EQ-breachingcharge"
const TERRAIN_ACTIONS := {
	"operate_hatch": {"label": "操作舱门", "kind": "hatch", "target": "舱门", "cost": 1},
	"breach": {"label": "破拆", "kind": "breach", "target": "完整破拆墙", "cost": 2},
	"breach_fast": {"label": "快速破拆", "kind": "breach", "target": "完整破拆墙", "cost": 1, "action": "breach"},
	"breach_charge": {"label": "破拆炸药", "kind": "breach", "target": "完整破拆墙", "cost": 1, "action": "breach"},
}


func _deathwatch_counteract(op: Dictionary) -> bool:
	return bool(state.get("active_is_counteract", false)) and op.get("team_id") == "IMP-DW"


func get_available_actions(op: Dictionary) -> Dictionary:
	var side_state: Dictionary = state["sides"][op["side"]]
	var ap := int(op["ap_left"])
	var taken: Array = op["actions_taken"]
	var engaged := not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty()
	var mobile := KTCombat.has_chapter_tactic(side_state, op, "mobile")

	var move_blocked := taken.has("reposition") or taken.has("charge") or taken.has("fall_back")
	var dash_blocked := taken.has("dash") or taken.has("charge")
	var heavy_fired := bool(op.get("heavy_fired_this_activation", false))
	var heavy_dash_only_fired := bool(op.get("heavy_dash_only_fired", false))
	var heavy_reposition_only_fired := bool(op.get("heavy_reposition_only_fired", false))
	var heavy_blocks_non_dash := heavy_fired or heavy_dash_only_fired
	var heavy_blocks_dash := heavy_fired or heavy_reposition_only_fired
	var heavy_blocks_other_moves := heavy_blocks_non_dash or heavy_reposition_only_fired
	var heavy_move_reason := "本轮使用了重型（仅限转移）武器" if heavy_reposition_only_fired and not heavy_fired else "本轮已使用重型武器，不能再移动"

	var fb_cost := maxi(0, (1 if mobile else 2) - int(op.get("hoa_cruel", false)))
	var charge_order_ok: bool = op["order"] == "engage" or op.get("op_id") == "dw_headhunter"

	# Shooting and Fighting share activation caps. Deathwatch Counteract also forbids combining the two.
	var has_ranged := false
	var has_silent := false
	for w in op["weapons"]:
		if str(w["kind"]) == "ranged":
			has_ranged = true
			if bool(w["rules"].get("silent", false)):
				has_silent = true
	var can_shoot_order := (str(op["order"]) == "engage") or has_silent
	var deathwatch_reaction := _deathwatch_counteract(op)
	var shoot_cap := 1 if (bool(state["active_is_counteract"]) or int(op["fight_count"]) >= 2) else 2
	if op.get("team_id") == HOA_TEAM and (op["op_id"] != "hoa_skysplinter" or taken.has("hoa_mark")):
		shoot_cap = 1
	if op.get("team_id") == Legion.TEAM and Legion.level(op, state) < 3:
		shoot_cap = 1
	if deathwatch_reaction and int(op["fight_count"]) > 0:
		shoot_cap = 0
	var usable_ranged: Array = get_usable_ranged_weapons(op) if (has_ranged and int(op["shoot_count"]) < shoot_cap) else []
	var may_fire := has_ranged and ap >= 1 and int(op["shoot_count"]) < shoot_cap and can_shoot_order and not engaged
	var can_shoot := may_fire and not usable_ranged.is_empty()
	var can_guard: bool = op["order"] == "engage" and may_fire and not state["active_is_counteract"] and not op.get("guard_active",false) and (op.get("team_id") != "IMP-KAS" or int(op["shoot_count"]) == 0) and (can_shoot or not get_usable_ranged_weapons(op,false,true).is_empty())
	var shoot_cost := 1
	if can_shoot and op.get("team_id") == "IMP-DW":
		shoot_cost = 2
		for weapon: Dictionary in usable_ranged:
			shoot_cost = mini(shoot_cost, shooting_action_cost(op, weapon))
	var shoot_reason := "选择远程武器瞄准射击"
	if not has_ranged:
		shoot_reason = "该特工未装备远程武器"
	elif engaged:
		shoot_reason = "处于敌方 1\" 控制范围内，无法远程射击"
	elif not can_shoot_order:
		shoot_reason = "【隐匿】命令下无法开火（除非武器带有【安静】词条，或先切换为交战命令）"
	elif shoot_cap == 0:
		shoot_reason = "死亡守望同一次反应中不能同时射击和近战"
	elif int(op["shoot_count"]) >= shoot_cap:
		shoot_reason = "已达本次激活射击次数上限"
	elif ap < 1:
		shoot_reason = "AP 不足"
	elif usable_ranged.is_empty():
		shoot_reason = "当前无可用远程武器，请检查重型、有限次数及二次射击的 AP 花费" if op.get("team_id") == "IMP-DW" else "本激活无可用远程武器（受重型移动限制或阿斯塔特双射须含爆矢/灵能）"

	var fight_cap := 1 if (bool(state["active_is_counteract"]) or int(op["shoot_count"]) >= 2) else 2
	if op.get("team_id") == "IMP-KAS":
		fight_cap = 1
	elif op.get("team_id") == HOA_TEAM and op["op_id"] != "hoa_duellist":
		fight_cap = 1
	if op.get("team_id") == Legion.TEAM and Legion.level(op, state) < 3:
		fight_cap = 1
	if deathwatch_reaction and int(op["shoot_count"]) > 0:
		fight_cap = 0
	var hatch_fight: bool = not engaged and not state["map"].get("open_passages",[]).is_empty() and not _hatch_targets(op).is_empty()
	var can_fight := ap >= 1 and int(op["fight_count"]) < fight_cap and (engaged or hatch_fight)
	var fight_reason := "与控制范围内的敌方特工展开近战搏杀" if engaged else "需位于敌方 1\" 控制范围内才可近战"
	if hatch_fight:
		fight_reason = "舱门争斗 · 选择开口另一侧 2″ 内的敌人，可隐匿发起"
	if fight_cap == 0:
		fight_reason = "死亡守望同一次反应中不能同时射击和近战"

	# All nine Crit Ops share this action slot. The code sequence uses the Ready step.
	var can_secure := false
	var secure_obj_id := ""
	var assisted := _servo_armed(op)
	var secure_cost := (2 if mission() == Crit.REBOOT else 1)-int(assisted)
	if mission() in [9,Crit.CLAIM]:
		secure_cost = 0
	if mission() == Crit.CELL:
		assisted = false
		secure_cost = mini(3,5-int(state["tp"]))
	if int(state["tp"]) >= 2 and ap >= secure_cost and (not engaged or assisted) and (not taken.has("secure") or mission() == Crit.DATA) and op.get("hoa_intimidated_tp", 0) != state["tp"]:
		for obj in state["map"]["objectives"]:
			var oid := str(obj["id"])
			if _op_contests_objective(op, obj) and Crit.legal(self,op,oid):
				can_secure = true
				secure_obj_id = oid
				break

	if state["active_is_counteract"] and secure_cost > 1:
		can_secure = false
	var pb_idx := _find_contact_portable_barricade_idx(op)
	var can_barricade_move := ap >= 1 and not engaged and not move_blocked and not heavy_blocks_other_moves and not bool(state["active_is_counteract"]) and pb_idx >= 0
	var barricade_reason := "携可移动掩体推进 %.0f\"" % get_effective_move_inches(op, "barricade_move")
	if not can_barricade_move:
		if heavy_blocks_other_moves:
			barricade_reason = heavy_move_reason
		elif pb_idx < 0:
			barricade_reason = "需与可移动掩体接触"
		elif engaged:
			barricade_reason = "处于敌方 1\" 控制范围内，无法执行与掩体移动"
		elif bool(state["active_is_counteract"]):
			barricade_reason = "反应激活中不能执行与掩体移动"
		elif move_blocked:
			barricade_reason = "本次激活已执行过移动行动"
		else:
			barricade_reason = "AP 不足"

	var is_ca_act: bool = bool(state["active_is_counteract"])
	var ca_move_exhausted: bool = is_ca_act and (2.0 - float(op.get("moved_distance_activation", 0.0)) < 0.5)
	var ca_blocks_fb: bool = is_ca_act and fb_cost > 1 # Rulebook p.11 + 1.2 FAQ: Counteract only permits 1AP/0AP actions (even with Wrath of Vengeance)
	var dash_reason := "反应冲刺 %.0f\"" % get_effective_move_inches(op, "dash") if is_ca_act else "冲刺突进 3\"（可与转移组合推进）"
	if heavy_blocks_dash:
		dash_reason = heavy_move_reason
	elif ca_move_exhausted:
		dash_reason = "反应期间总移动上限为 2\""

	var actions := {
		"reposition": {
			"enabled": ap >= 1 and not move_blocked and not engaged and not heavy_blocks_non_dash and not ca_move_exhausted,
			"cost": 1,
			"reason": "本轮已使用重型武器，不能再移动" if heavy_blocks_non_dash else ("反应期间总移动上限为 2\"" if ca_move_exhausted else ("常规移动 %.0f\"" % get_effective_move_inches(op, "reposition") if not engaged else "被敌方近战锁定，请后撤"))
		},
		"barricade_move": {
			"enabled": can_barricade_move,
			"cost": 1,
			"reason": barricade_reason
		},
		"dash": {
			"enabled": ap >= 1 and not dash_blocked and not engaged and not heavy_blocks_dash and not ca_move_exhausted,
			"cost": 1,
			"reason": dash_reason
		},
		"charge": {
			"enabled": ap >= 1 and not move_blocked and not taken.has("dash") and not heavy_blocks_other_moves and not ca_move_exhausted and (not engaged or mobile) and charge_order_ok,
			"cost": 1,
			"reason": heavy_move_reason if heavy_blocks_other_moves else ("反应期间总移动上限为 2\"" if ca_move_exhausted else ("冲锋 %.0f\" 突入敌方 1\" 控制圈！" % get_effective_move_inches(op, "charge") if charge_order_ok else "【隐匿】命令下不能发起冲锋"))
		},
		"fall_back": {
			"enabled": ap >= fb_cost and not move_blocked and not heavy_blocks_other_moves and not ca_move_exhausted and not ca_blocks_fb and engaged and not op.get("hoa_chain_denied", false),
			"cost": fb_cost,
			"reason": heavy_move_reason if heavy_blocks_other_moves else ("反应期间不能执行 2AP 后撤（需机动战团战术降至 1AP）" if ca_blocks_fb else ("反应期间总移动上限为 2\"" if ca_move_exhausted else ("消耗 %dAP 脱离敌方近战控制圈" % fb_cost)))
		},
		"shoot": {
			"enabled": can_shoot,
			"cost": shoot_cost,
			"reason": shoot_reason
		},
		"guard": {
			"enabled": can_guard,
			"cost": shoot_cost,
			"reason": "迅速开火的第二次行动不能用于戒备" if op.get("team_id") == "IMP-KAS" and int(op["shoot_count"]) > 0 else ("该特工已在戒备" if op.get("guard_active", false) else (shoot_reason if not can_shoot else "选择武器进入戒备，计作一次射击"))
		},
		"fight": {
			"enabled": can_fight,
			"hatch": hatch_fight,
			"cost": 1,
			"reason": fight_reason
		},
		"secure": {
			"enabled": can_secure,
			"cost": secure_cost,
			"obj_id": secure_obj_id,
			"reason": Crit.HELP[mission()] if can_secure or mission() in [9,Crit.CLAIM] else ("任务行动从第 2 转折点开始" if int(state["tp"]) < 2 else "须控制并争夺合法目标点，且满足任务行动条件。"+Crit.HELP[mission()])
		},
	}
	var passages: Dictionary = state["map"].get("passage_features", {})
	if not passages.is_empty():
		for action in TERRAIN_ACTIONS:
			if action == "breach_fast" and not (_piercing_breach(op) or _servo_breach(op)):
				continue
			if action == "breach_charge" and not _breaching_charge_available(op):
				continue
			actions[action] = _terrain_action_info(op, action, passages)
	if op.get("team_id") == "IMP-KAS" and int(op["shoot_count"]) >= 2:
		for move_id: String in KAS_MOVES:
			actions[move_id]["enabled"] = false
			actions[move_id]["reason"] = "迅速开火两次后，本次激活不能移动"
	if state["active_is_counteract"]:
		actions["guard"].merge({"enabled":false,"reason":"反应期间无法戒备"},true)
	elif op["order"] != "engage":
		actions["guard"].merge({"enabled":false,"reason":"仅交战命令下可以戒备"},true)
	elif can_guard and not can_shoot:
		actions["guard"]["reason"] = "重型武器移动后仍可戒备"
	if taken.has("breach_fast"):
		for blocked in ["charge","shoot","guard"]:
			actions[blocked].merge({"enabled":false,"reason":"快速破拆后本次不能冲锋、射击或戒备"},true)
	_filter_kasrkin_free_actions(op, actions)
	if Crit.carrying(op):
		actions["dash"].merge({"enabled":false,"reason":"携带密钥时不能冲刺"},true)
	if not kasrkin_medic_offer().is_empty() or (not kasrkin_followup().is_empty() and kasrkin_free_action().is_empty()):
		for info: Dictionary in actions.values():
			info["enabled"] = false
			info["reason"] = "请先处理当前插入行动"
	if has_guard_interrupt():
		for info: Dictionary in actions.values():
			info["enabled"] = false
			info["reason"] = "请先处理戒备反应"
	return actions


func _piercing_breach(op: Dictionary) -> bool:
	for weapon: Dictionary in op["weapons"]:
		var rules: Dictionary = weapon.get("rules",{})
		if rules.get("blast",0) or rules.get("torrent",0):
			continue
		if int(rules.get("piercing",0)) >= 2 or int(rules.get("piercing_crits",0)) >= 2:
			return true
	return false


func _servo_breach(op: Dictionary) -> bool:
	return op.get("team_id") == "IMP-DW" and _servo_armed(op)


# Only use this for choosing a fight. An open passage does not extend control
# for objectives, movement, or firing restrictions.
func fight_targets(op: Dictionary) -> Array[Dictionary]:
	var targets := KTGeometry.is_in_enemy_control_range(op,op["pos"],state)
	return targets if not targets.is_empty() else _hatch_targets(op)


func _hatch_targets(op: Dictionary) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	var pos: Vector2 = op["pos"]
	for gate: Dictionary in state["map"].get("open_passages",[]):
		var center: Vector2 = gate["rect"].get_center()
		if pos.distance_to(center) > float(op["base_radius"])+0.001:
			continue
		var axis := Vector2.RIGHT if gate["axis"] == 0 else Vector2.DOWN
		for enemy: Dictionary in state["operatives"]:
			if enemy["side"] == op["side"] or not _on_board(enemy):
				continue
			var other: Vector2 = enemy["pos"]
			if (pos-center).dot(axis)*(other-center).dot(axis) >= 0:
				continue
			if pos.distance_to(other) <= 2.0001 + float(op["base_radius"]) + float(enemy["base_radius"]) and enemy not in targets:
				targets.append(enemy)
	return targets


func _breaching_charge_available(op: Dictionary) -> bool:
	var side: Dictionary = state["sides"][op["side"]]
	return KTCombat.has_equipment(side, BREACHING_CHARGE_EQUIPMENT) and not side.get("breaching_charge_used", false)


func _terrain_action_info(op: Dictionary, action: String, passages: Dictionary, requested := "") -> Dictionary:
	var spec: Dictionary = TERRAIN_ACTIONS[action]
	var base_action: String = spec.get("action", action)
	var result := {"enabled": false, "cost": spec["cost"], "reason": "需由当前激活的特工执行"}
	if has_guard_interrupt():
		result["reason"] = "请先处理戒备反应"
		return result
	if op.is_empty() or state["phase"] != "FIREFIGHT" or state["active_op_uid"] != op["uid"] or not _on_board(op):
		return result
	if action == "breach_fast":
		if not (_piercing_breach(op) or _servo_breach(op)):
			result["reason"] = "需要穿刺 2、关键穿刺 2 或已启用的监察伺服机仆"
			return result
		if op["shoot_count"] > 0 or op["actions_taken"].has("charge"):
			result["reason"] = "本次已冲锋或射击，不能快速破拆"
			return result
		if not _servo_breach(op) and not KTGeometry.is_in_enemy_control_range(op,op["pos"],state).is_empty():
			result["reason"] = "敌方控制范围内需要启用监察伺服机仆"
			return result
	if action == "breach_charge" and not _breaching_charge_available(op):
		result["reason"] = "需要未使用的破拆炸药"
		return result
	if bool(state["active_is_counteract"]) and spec["cost"] > 1:
		result["reason"] = "反应激活时只能执行 1 AP 或 0 AP 的行动"
		return result
	if _deathwatch_counteract(op) and op["actions_taken"].has(base_action):
		result["reason"] = "同一次反应不能重复执行该行动"
		return result
	if int(op["ap_left"]) < int(spec["cost"]):
		result["reason"] = "需要 %d AP" % spec["cost"]
		return result

	var target := ""
	var closest := INF
	var targets: Array[String] = []
	var blocked := false
	for id: String in passages:
		var gate: Dictionary = passages[id]
		if gate["kind"] != spec["kind"] or (base_action == "breach" and gate["open"]):
			continue
		var rect: Rect2 = gate["blocker"]["rect"]
		var distance := maxf(0.0, KTGeometry.point_to_rect_distance(op["pos"], rect) - float(op["base_radius"]))
		if distance > 1.0001:
			continue
		if gate["open"] and state["operatives"].any(func(o): return _on_board(o) and KTGeometry.circle_intersects_rect(o["pos"],o["base_radius"],rect)):
			blocked = true
			continue
		targets.append(id)
		if distance < closest or (distance == closest and id < target):
			target = id
			closest = distance
	result["targets"] = targets
	if requested != "":
		target = requested if requested in targets else ""
	if target.is_empty():
		result["reason"] = "舱门的开口被底盘占用，无法关闭" if blocked else "底盘边缘 1″ 内没有可操作的%s" % spec["target"]
		return result
	var closing: bool = passages[target]["open"]
	result["enabled"] = true
	result["target"] = target
	result["reason"] = ("破拆最近的墙体" if base_action == "breach" else ("关闭最近的舱门" if closing else "打开最近的舱门"))
	if action == "breach_fast":
		result["reason"] = ("消耗监察伺服机仆破拆" if _servo_breach(op) else "武器破拆") + "，本次不能冲锋、射击或戒备"
	if targets.size() > 1:
		result["reason"] = "可点选 %d 个目标之一。"%targets.size() + result["reason"].replace("最近的","所选的")
	if action == "breach_charge":
		result["reason"] += "，消耗破拆炸药（每场一次）"
	return result


func execute_terrain_action(uid: String, action: String, requested := "") -> Dictionary:
	if state.is_empty() or not TERRAIN_ACTIONS.has(action):
		return {"ok": false, "msg": "未知地形行动"}
	var map: Dictionary = state["map"]
	var passages: Dictionary = map.get("passage_features", {})
	var op := get_op(uid)
	var info := _terrain_action_info(op, action, passages, requested)
	if not info["enabled"]:
		return {"ok": false, "msg": info["reason"]}
	if action in ["breach_charge","breach_fast"]:
		var available: Dictionary = get_available_actions(op)[action]
		if not available["enabled"]:
			return {"ok": false, "msg": available["reason"]}
	push_undo()
	var base_action: String = TERRAIN_ACTIONS[action].get("action", action)
	if action == "breach_charge":
		state["sides"][op["side"]]["breaching_charge_used"] = true
	var id: String = info["target"]
	var feature: Dictionary = passages[id]
	var opening := not bool(feature["open"])
	_set_passage_open(map, id, opening)
	op["ap_left"] = int(op["ap_left"]) - int(info["cost"])
	op["actions_taken"].append(base_action)
	if action == "breach_fast":
		if _servo_breach(op):
			_consume_servo(op)
		op["actions_taken"].append("breach_fast")
	var message := "墙体已破拆" if base_action == "breach" else ("舱门已打开" if opening else "舱门已关闭")
	if action == "breach_charge":
		message = "使用破拆炸药，" + message
	add_log("🚪 【%s】%s（%d AP）" % [op["name"], message, info["cost"]])
	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok": true, "target": id, "msg": message}


func preview_open_hatch(id: String) -> Dictionary:
	var board := state.duplicate()
	var map: Dictionary = state["map"].duplicate()
	var features: Dictionary = map["passage_features"].duplicate()
	features[id] = features[id].duplicate()
	map["passage_features"] = features
	map["terrains"] = map["terrains"].duplicate()
	map["open_passages"] = map["open_passages"].duplicate()
	_set_passage_open(map, id, true)
	board["map"] = map
	return board


static func _set_passage_open(map: Dictionary, id: String, opening: bool) -> void:
	var feature: Dictionary = map["passage_features"][id]
	feature["open"] = opening
	var terrains: Array = map["terrains"]
	var open_passages: Array = map["open_passages"]
	if opening:
		for i in range(terrains.size() - 1, -1, -1):
			if str(terrains[i].get("id", "")) == id:
				terrains.remove_at(i)
				break
		open_passages.append({"id": id, "kind": feature["kind"], "rect": feature["blocker"]["rect"], "axis": feature["axis"], "wall_ids": feature["wall_ids"]})
	else:
		terrains.append(feature["blocker"].duplicate(true))
		map["open_passages"] = open_passages.filter(func(p: Dictionary) -> bool: return p["id"] != id)
	_touch_terrain(map)


static func _touch_terrain(map: Dictionary) -> void:
	# Keep the rules/profile ID stable. The board observes this revision for redraws.
	map["terrain_revision"] = int(map.get("terrain_revision", 0)) + 1


const DW_MELTA_BOMB := "dw_breacher_melta"
const DW_SECOND_SHOT_WEAPONS := [
	"dw_breacher_launcher_frag", "dw_breacher_launcher_krak",
	"dw_bombard_slug", "dw_bombard_frag",
	"dw_gunner_plasma_standard", "dw_gunner_plasma_overcharge",
	"dw_hordeslayer_flame", "dw_hordeslayer_burst", "dw_hordeslayer_spray",
	"dw_sergeant_plasma_standard", "dw_sergeant_plasma_overcharge",
	"dw_marksman_mobile", "dw_marksman_heavy",
]
const DW_SPECIAL_AMMO := {
	"blast": {"value": 1.0, "label": "爆炸 1″"},
	"devastating": {"value": 1, "label": "毁灭 1"},
	"lethal": {"value": 5, "label": "致命 5+"},
	"piercing_crits": {"value": 1, "label": "关键穿刺 1"},
	"saturate": {"value": true, "label": "集中"},
	"severe": {"value": true, "label": "严重"},
}


func get_special_ammo_choices(op: Dictionary, weapon: Dictionary) -> Array[String]:
	var choices: Array[String] = []
	if op.get("team_id") != "IMP-DW" or weapon.get("kind") != "ranged":
		return choices
	var side: Dictionary = state["sides"][op["side"]]
	var used_this_tp := int(side.get("special_ammo_used_tp", 0)) == int(state["tp"])
	if used_this_tp and (not KTCombat.has_equipment(side, "dw_rule_6") or bool(side.get("dw_ammo_reserve_used", false))):
		return choices
	if weapon["id"] in [EQ_FRAG_GRENADE_ID, EQ_KRAK_GRENADE_ID, DW_MELTA_BOMB]:
		return choices
	for rule: String in DW_SPECIAL_AMMO:
		if used_this_tp and side.get("dw_first_special_ammo") == rule:
			continue
		if rule != "blast" or float(weapon["rules"].get("torrent", 0.0)) <= 0:
			choices.append(rule)
	return choices


func apply_special_ammo(op: Dictionary, weapon: Dictionary, ammo: String) -> Dictionary:
	if ammo.is_empty():
		return weapon
	if ammo not in get_special_ammo_choices(op, weapon):
		return {}
	var profile := weapon.duplicate(true)
	var rules: Dictionary = profile["rules"]
	var spec: Dictionary = DW_SPECIAL_AMMO[ammo]
	var value: Variant = spec["value"]
	# Keep a stronger value already present on the weapon.
	if ammo == "lethal":
		value = mini(int(rules.get("lethal", 6)), int(value))
	elif rules.has(ammo) and value is float:
		value = maxf(float(rules[ammo]), value)
	elif rules.has(ammo) and value is int:
		value = maxi(int(rules[ammo]), value)
	if rules.get(ammo) != value:
		var keywords: Array = profile.get("keywords", [])
		keywords.append(spec["label"])
		profile["keywords"] = keywords
	rules[ammo] = value
	profile["special_ammo"] = ammo
	return profile


func shooting_action_cost(op: Dictionary, weapon: Dictionary) -> int:
	if int(op["shoot_count"]) == 0:
		return 1
	if op.get("team_id") == "IMP-DW":
		var first: String = op.get("first_shot_weapon_id", "")
		var second: String = weapon["id"]
		return 2 if (DW_MELTA_BOMB in [first, second] or (first in DW_SECOND_SHOT_WEAPONS and second in DW_SECOND_SHOT_WEAPONS)) else 1
	var name := str(weapon["name"])
	return 2 if (bool(op["heavy_sniper_shot"]) and (name.contains("爆矢狙击步枪") or name.contains("重型爆矢枪"))) else 1


func get_usable_ranged_weapons(op: Dictionary, free_guard := false, declaring_guard := false) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if op.get("actions_taken",[]).has("breach_fast") and op["uid"] == state.get("active_op_uid"):
		return out
	var deathwatch: bool = op.get("team_id") == "IMP-DW"
	var kasrkin: bool = op.get("team_id") == "IMP-KAS"
	var is_conceal := str(op["order"]) == "conceal"
	var second_shot := int(op["shoot_count"]) >= 1
	var moved_non_dash := bool(op["moved_reposition_or_charge"])
	var taken: Array = op["actions_taken"]
	var moved_any := moved_non_dash or taken.has("dash") or bool(op.get("kas_moved_free", false))
	var uses: Dictionary = op.get("limited_weapon_uses", {})
	var witch_suppressed := Celestian.witch_suppressed(state, op) if op["weapons"].any(func(w): return w.get("rules", {}).get("psychic", false)) else false

	for w in op["weapons"]:
		if str(w["kind"]) != "ranged":
			continue
		if kasrkin and w.get("kas_hidden", false) and op.get("kas_shot_in_battle", false):
			continue
		var rules: Dictionary = w["rules"]
		if witch_suppressed and rules.get("psychic", false):
			continue
		if is_conceal and not bool(rules.get("silent", false)):
			continue
		var limit := int(rules.get("limited", 0))
		if limit > 0 and int(uses.get(w["id"], 0)) >= limit:
			continue
		if free_guard:
			out.append(w)
			continue
		if not declaring_guard and bool(rules.get("heavy", false)) and not (op["op_id"] == "ld_flamer" and op.get("ld_arrived", false)):
			if rules.get("heavy_move_only") == "reposition":
				if taken.has("dash") or taken.has("charge") or taken.has("fall_back") or taken.has("barricade_move"):
					continue
			elif bool(rules.get("heavy_dash_only", false)):
				if moved_non_dash:
					continue
			elif moved_any:
				continue
		if op.get("team_id") == Legion.TEAM and second_shot and (Legion.level(op, state) < 3 or (not op["bolt_or_psychic_shot"] and w["id"] not in Legion.BOLTS)):
			continue
		if deathwatch:
			if shooting_action_cost(op, w) > int(op["ap_left"]):
				continue
		elif kasrkin and second_shot:
			if moved_any or not op.get("kas_first_shot_rapid", false) or not w.get("kas_rapid", false):
				continue
		elif op.get("team_id") == HOA_TEAM and second_shot:
			if op["op_id"] != "hoa_skysplinter" or taken.has("hoa_mark") or (op.get("first_shot_weapon_id") == "hoa_razorwing") == (w["id"] == "hoa_razorwing"):
				continue
		elif second_shot:
			# Astartes double-shoot constraint!
			var wname := str(w["name"])
			var is_bolt_or_psy := wname.contains("爆矢") or bool(rules.get("psychic", false))
			if not bool(op["bolt_or_psychic_shot"]) and not is_bolt_or_psy:
				continue
			if bool(rules.get("psychic", false)) and op["psychic_weapons_used"].has(w["id"]):
				continue
			if shooting_action_cost(op, w) == 2 and int(op["ap_left"]) < 2:
				continue
		out.append(w)
	return out


func execute_move(uid: String, action_kind: String, waypoints: Array[Vector2], use_teleport: bool = false, skip_hoa_chain := false) -> Dictionary:
	if action_kind not in ["reposition", "dash", "charge", "fall_back", "barricade_move"]:
		return {"ok": false, "msg": "未知移动行动"}
	var op := get_op(uid)
	if op.is_empty() or str(state["active_op_uid"]) != uid:
		return {"ok": false, "msg": "该特工未处于当前激活"}
	var acts := get_available_actions(op)
	if not acts.has(action_kind) or not bool(acts[action_kind]["enabled"]):
		return {"ok": false, "msg": "当前无法执行该移动"}
	var free_move := kasrkin_free_action()
	if str(free_move.get("kind", "")).begins_with("ci_stride_"):
		var fallen := get_op(free_move["source"])
		if waypoints.size() < 2 or fallen.is_empty():
			return {"ok": false, "msg": "疾步需要指定有效的移动终点"}
		var landing := op.duplicate()
		landing["pos"] = waypoints[-1]
		if Celestian.distance(state, landing, fallen) >= Celestian.distance(state, op, fallen) - 0.0001:
			return {"ok": false, "msg": "疾步必须在比起点更靠近殉道特工的位置结束"}

	var terrains: Array = state["map"]["terrains"]
	var removed_pb_idx := -1
	var removed_barricade: Dictionary = {}
	if action_kind == "barricade_move":
		removed_pb_idx = _find_contact_portable_barricade_idx(op)
		if removed_pb_idx < 0:
			return {"ok": false, "msg": "需与可移动掩体接触"}
		removed_barricade = terrains[removed_pb_idx]
		terrains.remove_at(removed_pb_idx)
		if waypoints.size() >= 2:
			var start_z := KTGeometry.elevation_at(waypoints[0], terrains)
			for wp in waypoints:
				if not is_equal_approx(KTGeometry.elevation_at(wp, terrains), start_z):
					terrains.insert(removed_pb_idx, removed_barricade)
					return {"ok": false, "msg": "与掩体移动时不能攀爬"}

	var side_state: Dictionary = state["sides"][op["side"]]
	var mobile := KTCombat.has_chapter_tactic(side_state, op, "mobile")
	var max_m := get_effective_move_inches(op, action_kind)
	var check := KTGeometry.validate_move_path(waypoints, op, action_kind, max_m, state, mobile, use_teleport)
	var context := kasrkin_free_action()
	if context.get("kind") == "medic_dash" and check["ok"]:
		var medic := get_op(context["destination"])
		var landing := op.duplicate()
		landing["pos"] = waypoints[-1]
		if medic.is_empty() or not _on_board(medic) or _kas_distance(medic, landing) > 1.0001 or not _kas_visible(medic, landing):
			check = {"ok": false, "reason": "救援冲刺必须在医疗兵控制范围内结束"}
	if removed_pb_idx >= 0:
		terrains.insert(removed_pb_idx, removed_barricade)
	if not bool(check["ok"]):
		return {"ok": false, "msg": str(check["reason"])}
	if action_kind == "barricade_move":
		# "不能攀爬、跳落或者跳跃": any surcharge over the segmented horizontal ceil length means something was climbed over
		var plain_len := 0.0
		for wi in range(waypoints.size() - 1):
			var sl := waypoints[wi].distance_to(waypoints[wi + 1])
			if sl >= 0.05:
				plain_len += ceilf(maxf(0.0, sl - 1e-4))
		if float(check["cost"]) - float(check.get("passage_cost", 0)) > plain_len + 0.05:
			return {"ok": false, "msg": "与掩体移动时不能攀爬或翻越地形"}

	var cover: Array[String] = []
	if action_kind == "fall_back":
		if not skip_hoa_chain and _offer_hoa_chain(op, waypoints, use_teleport):
			return {"ok": false, "pending": true}
		cover = _kas_cover_retreat_choices(op)
	if op.get("ld_form", false) and (state["active_is_counteract"] or not Legion.can_pay(self, op, "ld_form")):
		return {"ok":false, "msg":"无法支付诡影形体"}
	push_undo()
	if op.get("ld_form", false):
		Legion.pay(self, op, "ld_form")
		op.erase("ld_form")
	op.erase("kas_mine_interrupted")
	if action_kind == "charge":
		var reserved := ci_charge_pursuit_reserved(op)
		CelestianActions.inspire(self, op)
		if reserved and ci_pay_firefight(op["side"], "ci_pursuit", op):
			op["ci_pursuit_active"] = true
		if reserved:
			op.erase("ci_charge_pursuit_reserved")
	if removed_pb_idx >= 0:
		(state["map"]["terrains"] as Array).remove_at(removed_pb_idx)
	var cost_ap := int(acts[action_kind]["cost"])
	op["ap_left"] = int(op["ap_left"]) - cost_ap
	var teleported := bool(check.get("teleported", false))
	if teleported:
		op["pos"] = waypoints[-1]
		_mine_check(op, op["pos"])
	else:
		op["pos"] = _walk_through_mines(op, waypoints)
	var mine_interrupted := bool(op.get("kas_mine_interrupted", false))
	op.erase("kas_mine_interrupted")
	var travelled := float(op.get("kas_mine_partial_cost", check["cost"]))
	op.erase("kas_mine_partial_cost")
	op["moved_distance_tp"] = float(op["moved_distance_tp"]) + travelled
	op["moved_distance_activation"] = float(op.get("moved_distance_activation", 0.0)) + travelled
	if action_kind in ["reposition", "charge", "fall_back", "barricade_move"]:
		op["moved_reposition_or_charge"] = true
	if action_kind == "charge" and not mine_interrupted:
		op["charged_this_tp"] = true
	if action_kind == "barricade_move":
		op["actions_taken"].append("reposition")
	op["actions_taken"].append(action_kind)

	var label_map := {"reposition": "转移", "dash": "冲刺", "charge": "冲锋", "fall_back": "后撤", "barricade_move": "与掩体移动"}
	var move_label: String = label_map[action_kind]
	if teleported:
		add_log("【%s】通过传送台执行【%s】" % [op["name"], move_label])
	else:
		add_log("🏃 【%s】执行【%s】推进 %.1f\"" % [op["name"], move_label, travelled])
	if op.get("guard_active", false):
		_clear_guard(op)
		add_log("【%s】移动后结束戒备" % op["name"])
	if action_kind == "barricade_move":
		var cur_terrains: Array = state["map"]["terrains"]
		var dir := Vector2(0.0, -1.0)
		for wi in range(waypoints.size() - 1, 0, -1):
			var seg := waypoints[wi] - waypoints[wi - 1]
			if seg.length_squared() > 1e-6:
				dir = seg.normalized()
				break
		var end_pos: Vector2 = op["pos"]
		var r := float(op["base_radius"])
		var center := end_pos + dir * (r + 0.4)
		var rot := absf(dir.x) > absf(dir.y)
		var new_rect := equipment_rect("portable_barricade", center, rot)
		var board_rect := Rect2(0.0, 0.0, float(state["map"]["width"]), float(state["map"]["height"]))
		var can_redeploy := board_rect.encloses(new_rect)
		if can_redeploy:
			for t in cur_terrains:
				var tr: Rect2 = t["rect"]
				if new_rect.intersects(tr):
					can_redeploy = false
					break
				if bool(t.get("equipment", false)) and new_rect.grow(2.0).intersects(tr):
					can_redeploy = false
					break
		if can_redeploy:
			for obj_b in state["map"]["objectives"]:
				if KTGeometry.point_to_rect_distance(obj_b["pos"], new_rect) < 0.787:
					can_redeploy = false
					break
		if can_redeploy:
			for op_b in state["operatives"]:
				var obd: Dictionary = op_b
				if not _on_board(obd):
					continue
				if KTGeometry.circle_intersects_rect(obd["pos"], float(obd["base_radius"]) * 0.92, new_rect):
					can_redeploy = false
					break
		if can_redeploy and not bool(op["incapacitated"]):
			removed_barricade["rect"] = new_rect
			cur_terrains.append(removed_barricade)
			add_log("🧱 【%s】重新部署可移动掩体于 (%.1f\", %.1f\")。" % [str(op["name"]), center.x, center.y])
		else:
			add_log("🧱 可移动掩体在新位置无法合法部署，已从杀戮区移除。")
		_touch_terrain(state["map"])
	recalculate_objectives_and_kills()
	if action_kind == "charge" and not mine_interrupted and _on_board(op):
		var source := Legion.ghost(self, op)
		if not source.is_empty():
			if is_ai_side(source["side"]):
				Legion.ghost_damage(self,source,op)
			else:
				state["ld_ghost_offer"] = source["uid"]
	if not cover.is_empty() and not mine_interrupted and _on_board(op):
		_queue_kasrkin_followup("cover", op["side"], cover, uid)
	else:
		complete_operative_action(op)
	return {"ok": true, "mine": bool(op["incapacitated"]), "teleported": teleported,
		"distance": travelled, "passage_cost": check.get("passage_cost", 0)}


func _kas_cover_retreat_choices(op: Dictionary) -> Array[String]:
	var candidates: Array[String] = []
	var side: Dictionary = state["sides"][op["side"]]
	if op.get("team_id") != "IMP-KAS" or int(side["cp"]) < 1 or side["used_ploys_tp"].has("kas_cover_retreat"):
		return candidates
	for ally: Dictionary in state["operatives"]:
		if ally != op and ally["side"] == op["side"] and _on_board(ally) and not _kas_engaged(ally) \
				and _kas_distance(op, ally) <= 6.0001 and _kas_visible(ally, op):
			candidates.append(ally["uid"])
	return candidates


func _record_headtaker_visibility(op: Dictionary) -> void:
	op["dw_headtaker_unseen"] = headtaker_unseen_targets(op)


func headtaker_unseen_targets(op: Dictionary) -> Array[String]:
	var terrains: Array = state["map"]["terrains"]
	var height := KTGeometry.elevation_at(op["pos"], terrains)
	var unseen: Array[String] = []
	for enemy: Dictionary in state["operatives"]:
		if enemy["side"] != op["side"] and _on_board(enemy) and not KTGeometry.has_visibility(enemy["pos"], enemy["base_radius"],
				KTGeometry.elevation_at(enemy["pos"], terrains), op["pos"], op["base_radius"], height, terrains):
			unseen.append(enemy["uid"])
	return unseen


func _servo_available(op: Dictionary) -> bool:
	var side: Dictionary = state["sides"][op["side"]]
	return not state.get("active_is_counteract", false) and KTCombat.has_equipment(side, "dw_rule_4") and not side.get("dw_servo_disabled", false) and int(side.get("dw_servo_used_tp", 0)) != int(state["tp"])


func _servo_armed(op: Dictionary) -> bool:
	return bool(op.get("dw_servo_armed", false)) and _servo_available(op)


func _consume_servo(op: Dictionary) -> void:
	if not _servo_armed(op):
		return
	var side: Dictionary = state["sides"][op["side"]]
	op["dw_servo_armed"] = false
	side["dw_servo_used_tp"] = state["tp"]
	add_log("监察伺服机仆：%s 执行任务行动。" % op["name"])
	if not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty():
		var contest := Dice.contest(rng,"监察伺服机仆拼骰",op,"使用者与敌方依次投 D6。敌方胜出时本场装备失效，平局重投。")
		var own := contest[0]
		var foe := contest[1]
		Dice.result(rng, "本场装备失效" if foe > own else "保留装备")
		if foe > own:
			side["dw_servo_disabled"] = true
		add_log("监察伺服机仆拼骰 %d 对 %d。%s" % [own, foe, "本场装备失效。" if foe > own else "装备保留。"])


func _cuff_available(op: Dictionary, before_activation := false) -> bool:
	if state.get("active_is_counteract",false):
		return false
	return _on_board(op) and KTCombat.has_equipment(state["sides"][op["side"]], "dw_rule_5") and (before_activation or not op.get("dw_cuff_used", false)) and KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty()


func can_dw_clear_activation_poison(op: Dictionary) -> bool:
	return bool(op.get("poisoned", false)) and _cuff_available(op, true)


const DW_CUFF_OPTIONS := {
	"dw_cuff_heal": "恢复耐伤", "dw_cuff_apl": "清除 APL 修正", "dw_cuff_poison": "移除毒素",
	"dw_cuff_neutron": "移除中子碎片", "dw_cuff_fear": "移除恐惧试剂",
}
const DW_CUFF_ACTIONS := ["dw_cuff_heal", "dw_cuff_poison", "dw_cuff_apl"]


func get_dw_cuff_choices(op: Dictionary) -> Array[String]:
	var choices: Array[String] = []
	if op.is_empty() or state.get("active_is_counteract", false) or not _cuff_available(op):
		return choices
	for option: String in DW_CUFF_ACTIONS:
		if _cuff_option_available(op, option):
			choices.append(option)
	return choices


func _cuff_option_available(op: Dictionary, option: String) -> bool:
	match option:
		"dw_cuff_heal": return int(op["wounds_cur"]) < int(op["wounds_max"])
		"dw_cuff_apl": return int(op.get("apl_mod", 0)) != 0
		"dw_cuff_poison": return bool(op.get("poisoned", false))
		"dw_cuff_neutron": return bool(op.get("neutron_fragment", false))
		"dw_cuff_fear": return bool(op.get("fear_reagent", false))
	return false


func _use_cuff(op: Dictionary, option: String) -> Dictionary:
	if not _cuff_available(op) or state.get("active_is_counteract", false) or not _cuff_option_available(op, option):
		return {"ok": false, "msg": "当前无法使用生物监测手环的这个选项"}
	push_undo()
	op["dw_cuff_used"] = true
	match option:
		"dw_cuff_heal":
			Dice.heal(rng, op, "生物监测手环", 1, 0)
		"dw_cuff_apl":
			op["ap_left"] = maxi(0, int(op["ap_left"]) + int(op.get("dw_cuff_ap_adjustment", 0)))
			op["apl_mod"] = 0
			op["stun_skip_current_end"] = false
		"dw_cuff_poison": op["poisoned"] = false
		"dw_cuff_neutron": op.erase("neutron_fragment")
		"dw_cuff_fear": op.erase("fear_reagent")
	add_log("圣图斯-V 型生物监测手环：%s %s。" % [op["name"], DW_CUFF_OPTIONS[option]])
	recalculate_objectives_and_kills()
	return {"ok": true}


func battery_placement(op: Dictionary, pos: Vector2) -> Dictionary:
	var id := Crit.battery(op)
	if mission() != Crit.CELL or not pos.is_finite() or not _on_board(op) or not kasrkin_free_action().is_empty():
		return {"ok":false,"reason":"当前不能放置电池"}
	if id == "" or state["active_op_uid"] != op["uid"] or state["phase"] != "FIREFIGHT" or has_guard_interrupt() or op["ap_left"] < 1 or op["actions_taken"].has("tac_pickup") or op["actions_taken"].has("place_battery"):
		return {"ok":false,"reason":"不能在拾取电池的激活内放置，放置需要 1 AP"}
	var map: Dictionary = state["map"]
	if not Rect2(0,0,map["width"],map["height"]).grow(-0.787).has_point(pos) or not _op_contests_battery_pos(op,pos):
		return {"ok":false,"reason":"须完整放在场内且在特工控制范围内"}
	for terrain in map["terrains"]:
		if terrain.get("kind") == "heavy" and KTGeometry.circle_intersects_rect(pos,0.787,terrain["rect"]):
			return {"ok":false,"reason":"目标标识不能与墙体重叠"}
	return {"ok":true,"objective":id}


func _op_contests_battery_pos(op: Dictionary,pos: Vector2) -> bool:
	var terrain: Array = state["map"]["terrains"]
	return KTGeometry.in_control_range_at(op["pos"],op["base_radius"],KTGeometry.elevation_at(op["pos"],terrain),pos,0.787,KTGeometry.elevation_at(pos,terrain),terrain)


func place_battery(op: Dictionary, pos: Vector2) -> Dictionary:
	var result := battery_placement(op,pos)
	if not result["ok"]:
		return result
	push_undo()
	var id: String = result["objective"]
	state["objectives_state"][id].erase("carrier")
	for obj in state["map"]["objectives"]:
		if obj["id"] == id:
			obj["pos"] = pos
	op["carried"] = op["carried"].filter(func(c): return c["item"] != "battery")
	op["ap_left"] -= 1
	op["actions_taken"].append("place_battery")
	add_log("【%s】放置电池 %s" % [op["name"],id])
	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok":true}


func execute_secure_objective(uid: String, destination := "") -> Dictionary:
	var op := get_op(uid)
	if op.is_empty() or state["active_op_uid"] != uid or state["phase"] != "FIREFIGHT" or not _on_board(op):
		return {"ok":false,"msg":"需由当前激活的特工执行任务行动"}
	var acts := get_available_actions(op)
	var goal: String = acts["secure"]["obj_id"]
	if not acts["secure"]["enabled"]:
		return {"ok":false,"msg":acts["secure"]["reason"]}
	if mission() == Crit.ORB:
		if destination == "":
			destination = Crit.orb_choice(self,op["side"],goal)
		if destination not in Crit.orb_destinations(self,goal):
			return {"ok":false,"msg":"宝球只能在中央与侧点之间移动"}
	if mission() == Crit.DATA:
		var options := Crit.data_options(self,op,goal)
		if destination == "":
			destination = options[0]
		if destination not in options:
			return {"ok":false,"msg":"当前不能执行该数据行动"}
	if mission() == 8:
		if destination == "":
			destination = default_unlock(op["side"])
		if destination not in [Crit.objective(self,""),Crit.objective(self,"B" if op["side"] == "A" else "A")]:
			return {"ok":false,"msg":"请选择中央或敌方目标点"}
	push_undo()
	var oid := str(acts["secure"]["obj_id"])
	op["ap_left"] = int(op["ap_left"]) - int(acts["secure"]["cost"])
	op["actions_taken"].append("upload" if mission() == Crit.DATA and destination == "upload" else "secure")
	Crit.perform(self,op,oid,destination)
	if mission() != Crit.CELL:
		_consume_servo(op)
	var label: String = "传输数据" if destination == "upload" else Crit.ACTIONS[mission()]
	add_log("🚩 【%s】%s · %s" % [op["name"],label,oid.to_upper()+(" → "+destination if mission()==Crit.ORB else "")])
	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok": true}


func get_unique_actions(op: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not kasrkin_medic_offer().is_empty() or (not kasrkin_followup().is_empty() and kasrkin_free_action().is_empty()):
		return out
	var ap := int(op["ap_left"])
	var engaged := not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty()
	var oid := str(op["op_id"])
	out.append_array(CelestianActions.options(self, op))
	if op.get("team_id") == HOA_TEAM:
		out.append_array(_hoa_specialist_actions(op))
	if op.get("team_id") == "IMP-KAS":
		out.append_array(_kasrkin_unique_actions(op))
		if not kasrkin_tie_markers(op["side"], false).is_empty() and kasrkin_free_action().is_empty():
			out.append({"id": "kas_no_ground", "name": "寸土不让", "cost": 0, "enabled": not has_guard_interrupt(),
				"desc": "1 CP。指定一枚己方任务标识，在符合条件时赢得 2 对 2 的争夺。"})
	if op.get("team_id") == "IMP-DW" and not state.get("active_is_counteract", false):
		if _servo_available(op):
			out.append({"id": "dw_servo", "name": "监察伺服机仆", "cost": 0, "enabled": true,
				"desc": "取消本次待用机仆" if _servo_armed(op) else "启用后，下一次任务行动少花 1 AP，且可在敌方控制范围内执行。也可选择快速破拆，之后本次不可冲锋或射击。"})
		if not get_dw_cuff_choices(op).is_empty():
			out.append({"id": "dw_cuff", "name": "生物监测手环", "cost": 0,
				"enabled": true, "desc": "圣图斯-V 型生物监测手环，每次激活可选一项。"})

	if oid == "aod_sniper":
		out.append({
			"id": "aod_optics",
			"name": "瞄准 (1AP)",
			"enabled": ap >= 1 and not engaged and not bool(op["ignore_obscured"]),
			"desc": "开启歼灭者光学瞄具：本次激活射击无视敌方【重型遮挡】！"
		})
	elif oid == "pm_fighter":
		var flail_cap := 1 if bool(state["active_is_counteract"]) else 2
		out.append({
			"id": "pm_flail",
			"name": "腐蚀连枷横扫 (1AP)",
			"enabled": ap >= 1 and str(op["order"]) == "engage" and int(op["fight_count"]) < flail_cap and not (op["actions_taken"] as Array).has("pm_flail"),
			"desc": "对 2\" 内所有可见特工造成 D3+2 伤害，掷出 3 附带纳垢毒素！"
		})
	elif oid == "pm_plaguecaster":
		var has_miasma_tgt: bool = not _find_miasma_target(op).is_empty()
		var psychic_ok := not Celestian.witch_suppressed(state, op)
		var miasma_ok: bool = psychic_ok and ap >= 1 and not engaged and not (op["actions_taken"] as Array).has("pm_miasma") and has_miasma_tgt
		out.append({
			"id": "pm_miasma",
			"name": "有毒瘴气 (1AP·灵能)",
			"enabled": miasma_ok,
			"desc": "令 7\" 内可见敌军或有效射击目标感染毒素；若已带毒则直接造成 3 点灵能腐蚀伤害！" if has_miasma_tgt else "7\" 内无可见敌军且无有效射击目标"
		})
		out.append({
			"id": "pm_vitality",
			"name": "腐烂活力 (1AP·灵能)",
			"enabled": psychic_ok and ap >= 1 and not engaged and not bool(op["vitality_used_tp"]),
			"desc": "为 3\" 内受伤最重的友军掷 2D6 恢复耐伤（和为圣数 7 时怒回 7 血！）"
		})
	if _has_deployed_ammo_cache(str(op["side"])):
		var usable_cache := _find_usable_ammo_cache(op)
		var repeated: bool = _deathwatch_counteract(op) and op["actions_taken"].has("eq_resupply")
		out.append({
			"id": "eq_resupply",
			"name": "补充弹药 (0AP)",
			"enabled": not usable_cache.is_empty() and not repeated,
			"desc": "控制一枚本转折点尚未使用的己方弹药储备：直到下个转折点开始，使用数据卡武器射击时可重掷 1 枚攻击骰。"
		})
	var side_id := str(op["side"])
	var smoke_n := grenades_left(side_id, "smoke") + int(_kasrkin_grenade_available(op, "smoke"))
	if smoke_n > 0:
		out.append({
			"id": "eq_smoke",
			"name": "烟雾手雷 (1AP·剩 %d)" % smoke_n,
			"enabled": ap >= 1 and not engaged and not (op["actions_taken"] as Array).has("eq_smoke"),
			"needs_point": true,
			"desc": "在 6\" 内可见位置放置烟雾标识：完全位于烟雾内的特工对 2\" 外的特工而言被遮挡，反之亦然"
		})
	var stun_n := grenades_left(side_id, "stun") + int(_kasrkin_grenade_available(op, "stun"))
	if stun_n > 0:
		out.append({
			"id": "eq_stun",
			"name": "震荡手雷 (1AP·剩 %d)" % stun_n,
			"enabled": ap >= 1 and not engaged and not (op["actions_taken"] as Array).has("eq_stun") and not stun_targets(op).is_empty(),
			"needs_target": true,
			"desc": "选择 6\" 内可见的一名敌方特工：它及其 1\" 内的每名其他特工掷 D6，3+ 则 APL -1 直到其下一次激活结束"
		})
	out.append_array(_tac_actions(op))
	var context := kasrkin_free_action()
	if not context.is_empty():
		if context["kind"] != "seize":
			out.clear()
		else:
			out = out.filter(func(action): return int(action.get("cost", 1)) == 1)
	return out


func _kasrkin_grenade_available(op: Dictionary, kind: String) -> bool:
	return op.get("op_id") == "kas_trooper" and not state["sides"][op["side"]].get("kas_grenades", []).has(kind)


func _kasrkin_spend_grenade(op: Dictionary, kind: String) -> bool:
	if not _kasrkin_grenade_available(op, kind):
		return false
	var side: Dictionary = state["sides"][op["side"]]
	if not side.has("kas_grenades"):
		side["kas_grenades"] = []
	side["kas_grenades"].append(kind)
	return true


func _kasrkin_friendly_targets(op: Dictionary, ability_id: String) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	for ally: Dictionary in state["operatives"]:
		if ally["side"] != op["side"] or not _on_board(ally):
			continue
		if ability_id == "kas_vox" and ally != op and not ally.get("kas_vox", false) and _op_apl(ally) < 3:
			targets.append(ally)
		elif ability_id == "kas_medikit" and ally != op and _kas_distance(op, ally) <= 1.0001 and _kas_visible(op, ally) \
				and int(ally["wounds_cur"]) < int(ally["wounds_max"]) and ally.get("kas_saved_tp", 0) != state["tp"]:
			targets.append(ally)
		elif ability_id == "kas_tactical_command" and not kasrkin_tactical_skills(ally).is_empty():
			targets.append(ally)
	return targets


func kasrkin_tactical_skills(op: Dictionary) -> Array[String]:
	var skills: Array[String] = []
	for skill: String in KAS_SKILLS:
		if not _kas_has_skill(op, skill):
			skills.append(skill)
	return skills


func _kasrkin_unique_actions(op: Dictionary) -> Array[Dictionary]:
	var specs: Array[Dictionary] = []
	var id: String = op["op_id"]
	var taken: Array = op["actions_taken"]
	if id == "kas_recon":
		specs.append({"id": "kas_scan", "name": "扫描", "cost": 1, "desc": "8″ 内的敌人受到扫描。"})
	elif id == "kas_vox":
		specs.append({"id": "kas_vox", "name": "战斗通讯", "cost": 1, "needs_target": true, "desc": "为另一名卡舍津特工增加 1 APL，每次激活可用两次。"})
	elif id == "kas_medic":
		specs.append({"id": "kas_medikit", "name": "医疗包", "cost": 0, "needs_target": true, "desc": "恢复控制范围内一名合格的友军 2D3 耐伤。"})
	elif id.begins_with("kas_sergeant_"):
		specs.append({"id": "kas_tactical_command", "name": "战术指挥", "cost": 0, "desc": "指定一名特工获得额外技巧，或移动扫荡标识。"})
	elif id == "kas_demo":
		if op.get("kas_mine_carried", not op.get("kas_mine_used", false)):
			specs.append({"id": "kas_place_mine", "name": "放置热熔地雷", "cost": 1, "needs_point": true, "desc": "放置携带的热熔地雷，然后可以免费冲刺。"})
		elif _kas_mine_index(op) >= 0:
			specs.append({"id": "kas_pick_mine", "name": "拾取热熔地雷", "cost": 1, "desc": "拾回控制范围内的己方热熔地雷。"})
	for spec: Dictionary in specs:
		var ability: String = spec["id"]
		spec["enabled"] = not _kas_engaged(op) and not has_guard_interrupt() and int(op["ap_left"]) >= int(spec["cost"]) \
			and taken.count(ability) < (2 if ability == "kas_vox" else 1) \
			and (not spec.get("needs_target", false) or not _kasrkin_friendly_targets(op, ability).is_empty())
	return specs


func use_kasrkin_action(uid: String, ability: String, target_uid := "", choice: Variant = null) -> Dictionary:
	var op := get_op(uid)
	if op.is_empty() or state.get("active_op_uid") != uid:
		return {"ok": false, "msg": "该特工未处于当前激活"}
	var valid := get_unique_actions(op).filter(func(spec): return spec["id"] == ability and spec["enabled"])
	if valid.is_empty():
		return {"ok": false, "msg": "当前无法执行此行动"}
	var target := get_op(target_uid)
	if ability in ["kas_vox", "kas_medikit"] or (ability == "kas_tactical_command" and choice is String):
		if not _kasrkin_friendly_targets(op, ability).has(target):
			return {"ok": false, "msg": "请选择一名符合条件的友方特工"}
	if ability == "kas_tactical_command":
		if choice is Vector2:
			if not state["sides"][op["side"]].has("kas_sweep") or not _kas_board_point(choice):
				return {"ok": false, "msg": "必须已有肃清扫荡标识，且新位置须在棋盘内"}
		elif not choice is String or not kasrkin_tactical_skills(target).has(choice):
			return {"ok": false, "msg": "请选择目标缺少的一项熟练技巧"}
	if ability == "kas_place_mine" and (not choice is Vector2 or not _kas_mine_pos_ok(op, choice)):
		return {"ok": false, "msg": "请选择底盘控制范围内、敌方控制范围外的合法地面"}
	push_undo()
	var spec: Dictionary = valid[0]
	op["ap_left"] = int(op["ap_left"]) - int(spec["cost"])
	op["actions_taken"].append(ability)
	match ability:
		"kas_scan": op["kas_scan"] = true
		"kas_vox": target["kas_vox"] = true
		"kas_medikit":
			Dice.heal(rng, target, "医疗包", 2, 0)
		"kas_tactical_command":
			if choice is Vector2:
				_set_kasrkin_sweep(op["side"], choice)
			else:
				var skills: Array = target.get("kas_bonus_skills", [])
				skills.append(choice)
				target["kas_bonus_skills"] = skills
		"kas_place_mine":
			op["kas_mine_carried"] = false
			op["kas_mine_used"] = true
			_eq_marks().append({"kind": "kas_mine", "pos": choice, "side": op["side"], "owner": uid})
			if kasrkin_free_action().get("kind") != "seize":
				_queue_kasrkin_followup("mine_dash", op["side"], [uid])
		"kas_pick_mine":
			_eq_marks().remove_at(_kas_mine_index(op))
			op["kas_mine_carried"] = true
	add_log("【%s】执行【%s】" % [op["name"], spec["name"]])
	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok": true}


func validate_smoke_pos(op: Dictionary, pos: Vector2) -> Dictionary:
	var w := float(state["map"]["width"])
	var h := float(state["map"]["height"])
	if pos.x < 0.0 or pos.x > w or pos.y < 0.0 or pos.y > h:
		return {"ok": false, "reason": "落点超出杀戮区边界"}
	var op_pos: Vector2 = op["pos"]
	var r := float(op["base_radius"])
	var terrains: Array = state["map"]["terrains"]
	var z_op := KTGeometry.elevation_at(op_pos, terrains)
	var z_pos := KTGeometry.elevation_at(pos, terrains)
	if KTGeometry.edge_distance_3d(op_pos, r, z_op, pos, 0.0, z_pos) > 6.001:
		return {"ok": false, "reason": "落点超出 6\" 投掷距离"}
	if not KTGeometry.has_visibility(op_pos, r, z_op, pos, MINE_RADIUS, z_pos, terrains):
		return {"ok": false, "reason": "落点对该特工不可见"}
	return {"ok": true, "reason": ""}


func use_smoke_grenade(uid: String, pos: Vector2) -> Dictionary:
	if has_guard_interrupt():
		return {"ok": false, "msg": "请先处理戒备反应"}
	var op := get_op(uid)
	if op.is_empty() or str(state.get("active_op_uid", "")) != uid:
		return {"ok": false, "msg": "该特工未处于当前激活"}
	if int(op["ap_left"]) < 1:
		return {"ok": false, "msg": "AP 不足"}
	if not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty():
		return {"ok": false, "msg": "处于敌方控制范围内，不能投掷烟雾手雷"}
	var side := str(op["side"])
	if grenades_left(side, "smoke") <= 0 and not _kasrkin_grenade_available(op, "smoke"):
		return {"ok": false, "msg": "烟雾手雷已用完"}
	# Core rules: an operative cannot perform the same action more than once in an activation
	if (op["actions_taken"] as Array).has("eq_smoke"):
		return {"ok": false, "msg": "同一次激活中不能重复执行同一行动"}
	var chk := validate_smoke_pos(op, pos)
	if not bool(chk["ok"]):
		return {"ok": false, "msg": str(chk["reason"])}
	push_undo()
	op["ap_left"] = int(op["ap_left"]) - 1
	(op["actions_taken"] as Array).append("eq_smoke")
	var ss: Dictionary = state["sides"][side]
	if not ss.has("grenades"):
		ss["grenades"] = {"frag": 0, "krak": 0, "smoke": 0, "stun": 0}
	var gdict: Dictionary = ss["grenades"]
	if not _kasrkin_spend_grenade(op, "smoke"):
		gdict["smoke"] = maxi(0, int(gdict.get("smoke", 0)) - 1)
	if not state.has("eq_markers"):
		state["eq_markers"] = []
	var tp := int(state["tp"])
	(state["eq_markers"] as Array).append({
		"kind": "smoke",
		"side": side,
		"pos": pos,
		"tp_placed": tp,
		"acts_left": -1,
	})
	add_log("💨 【%s】投掷烟雾手雷于 (%.1f\", %.1f\")（装备库存剩余 %d 枚）。" % [op["name"], pos.x, pos.y, gdict["smoke"]])
	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok": true}


func stun_targets(op: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var terrains: Array = state["map"]["terrains"]
	var op_pos: Vector2 = op["pos"]
	var op_r := float(op["base_radius"])
	var op_z := KTGeometry.elevation_at(op_pos, terrains)
	var my_side := str(op["side"])
	for other in state["operatives"]:
		var od: Dictionary = other
		if bool(od["incapacitated"]) or not bool(od.get("deployed", true)) or str(od["side"]) == my_side:
			continue
		var t_pos: Vector2 = od["pos"]
		var t_r := float(od["base_radius"])
		var t_z := KTGeometry.elevation_at(t_pos, terrains)
		if KTGeometry.edge_distance_3d(op_pos, op_r, op_z, t_pos, t_r, t_z) > 6.001:
			continue
		if KTGeometry.has_visibility(op_pos, op_r, op_z, t_pos, t_r, t_z, terrains):
			out.append(od)
	return out


func use_stun_grenade(uid: String, target_uid: String) -> Dictionary:
	if has_guard_interrupt():
		return {"ok": false, "msg": "请先处理戒备反应"}
	var op := get_op(uid)
	if op.is_empty() or str(state.get("active_op_uid", "")) != uid:
		return {"ok": false, "msg": "该特工未处于当前激活"}
	if int(op["ap_left"]) < 1:
		return {"ok": false, "msg": "AP 不足"}
	if not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty():
		return {"ok": false, "msg": "处于敌方控制范围内，不能投掷震荡手雷"}
	var side := str(op["side"])
	if grenades_left(side, "stun") <= 0 and not _kasrkin_grenade_available(op, "stun"):
		return {"ok": false, "msg": "震荡手雷已用完"}
	var target: Dictionary = {}
	for cand in stun_targets(op):
		if str(cand["uid"]) == target_uid:
			target = cand
			break
	if target.is_empty():
		return {"ok": false, "msg": "目标须为 6\" 内可见的敌方特工"}
	if (op["actions_taken"] as Array).has("eq_stun"):
		return {"ok": false, "msg": "同一次激活中不能重复执行同一行动"}
	push_undo()
	op["ap_left"] = int(op["ap_left"]) - 1
	(op["actions_taken"] as Array).append("eq_stun")
	var ss: Dictionary = state["sides"][side]
	if not ss.has("grenades"):
		ss["grenades"] = {"frag": 0, "krak": 0, "smoke": 0, "stun": 0}
	var gdict: Dictionary = ss["grenades"]
	if not _kasrkin_spend_grenade(op, "stun"):
		gdict["stun"] = maxi(0, int(gdict.get("stun", 0)) - 1)

	var t_pos: Vector2 = target["pos"]
	var t_r := float(target["base_radius"])
	var stun_terrains: Array = state["map"]["terrains"]
	var z_t := KTGeometry.elevation_at(t_pos, stun_terrains)
	var affected: Array[Dictionary] = [target]
	for other in state["operatives"]:
		var od: Dictionary = other
		if bool(od["incapacitated"]) or not bool(od.get("deployed", true)) or str(od["uid"]) == str(target["uid"]):
			continue
		var o_pos: Vector2 = od["pos"]
		var o_r := float(od["base_radius"])
		var z_o := KTGeometry.elevation_at(o_pos, stun_terrains)
		if KTGeometry.edge_distance_3d(t_pos, t_r, z_t, o_pos, o_r, z_o) <= 1.001:
			affected.append(od)

	var rolls: Array = []
	var active_uid := str(state.get("active_op_uid", ""))
	for victim in affected:
		var psychic: bool = ss.get("equipment", []).has("ci_psy_shock")
		var roll := Dice.one(rng,6,"灭灵手雷" if psychic else "震荡手雷",victim,
			"逐人判定 · 3+ 时 APL -1，持续至其下一次激活结束。" + (" 命中时额外造成伤害。" if psychic else ""),side)
		var v_side: Dictionary = state["sides"][str(victim["side"])]
		var resolute: bool = KTCombat.has_chapter_tactic(v_side, victim, "resolute")
		var stunned := false
		if roll >= 3:
			if resolute:
				add_log("⚡ 震荡手雷检定【%s】掷出 %d（3+）：因【坚决】战团战术忽略 APL 减值。" % [str(victim["name"]), roll])
			else:
				stunned = true
				victim["apl_mod"] = maxi(-1, int(victim.get("apl_mod", 0)) - 1)
				victim["stun_skip_current_end"] = (active_uid == str(victim["uid"]))
				add_log("⚡ 震荡手雷检定【%s】掷出 %d（3+）：APL -1 直到其下一次激活结束！" % [str(victim["name"]), roll])
		else:
			add_log("⚡ 震荡手雷检定【%s】掷出 %d（未达 3+）：未受影响。" % [str(victim["name"]), roll])
		var outcome := "APL -1" if stunned else ("坚决 · 忽略 APL 减值" if roll >= 3 else "未受影响")
		rolls.append({"uid": str(victim["uid"]), "roll": roll, "stunned": stunned})
		if roll >= 3 and ss.get("equipment", []).has("ci_psy_shock"):
			var damage := roll if victim == target and victim.get("keywords", []).has("灵能者") else ceili(float(roll) * 0.5)
			CelestianActions.damage(self, op, victim, damage)
			add_log("灭灵手雷 · %s 额外受到 %d 点伤害。" % [victim["name"], damage])
			outcome += " · 额外 %d 点伤害" % damage
		Dice.result(rng,outcome)

	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok": true, "rolls": rolls}


## CHAOS-PM Poisonous Miasma (有毒瘴气): enemy operative visible within 7" OR a valid shooting target.
func _find_miasma_target(op: Dictionary) -> Dictionary:
	var best := {}
	var best_score := -999.0
	var terrains_m: Array = state["map"]["terrains"]
	var z_me := KTGeometry.elevation_at(op["pos"], terrains_m)
	for enemy in state["operatives"]:
		if bool(enemy["incapacitated"]) or not bool(enemy.get("deployed", true)) or str(enemy["side"]) == str(op["side"]) or Celestian.is_celestian(enemy):
			continue
		var z_e := KTGeometry.elevation_at(enemy["pos"], terrains_m)
		var d := KTGeometry.edge_distance_3d(op["pos"], float(op["base_radius"]), z_me, enemy["pos"], float(enemy["base_radius"]), z_e)
		var eligible := false
		if d <= 7.05 and KTGeometry.has_visibility(op["pos"], float(op["base_radius"]), z_me, enemy["pos"], float(enemy["base_radius"]), z_e, terrains_m):
			eligible = true
		elif bool(KTGeometry.evaluate_shot(op, enemy, _TAC_PROBE_WEAPON, state).get("valid", false)):
			eligible = true
		if eligible:
			# Prefer already-poisoned enemy (immediate 3 dmg), then closer enemy
			var sc: float = (100.0 if bool(enemy.get("poisoned", false)) else 0.0) - d
			if sc > best_score:
				best_score = sc
				best = enemy
	return best


func execute_unique_action(uid: String, ability_id: String) -> Dictionary:
	if ability_id.begins_with("ci_"):
		return CelestianActions.use_action(self, uid, ability_id)
	if ability_id.begins_with("kas_"):
		return use_kasrkin_action(uid, ability_id)
	if has_guard_interrupt():
		return {"ok": false, "msg": "请先处理戒备反应"}
	if ability_id == "dw_cuff":
		return {"ok": false, "msg": "请选择手环效果"}
	var op := get_op(uid)
	if op.is_empty():
		return {"ok": false, "msg": "无效特工"}
	if ability_id == "dw_servo" or DW_CUFF_OPTIONS.has(ability_id):
		if state.get("active_is_counteract", false):
			return {"ok":false,"msg":"反应中不能使用手环或伺服颅骨"}
		if state.get("active_op_uid") != uid:
			return {"ok": false, "msg": "该特工未处于当前激活"}
		if ability_id != "dw_servo":
			return _use_cuff(op, ability_id)
		if not _servo_available(op):
			return {"ok": false, "msg": "监察伺服机仆当前不可用"}
		push_undo()
		op["dw_servo_armed"] = not _servo_armed(op)
		return {"ok": true}
	if ability_id.begins_with("tac_"):
		return _execute_tac_action(op, ability_id, "")
	if ability_id == "eq_smoke":
		return {"ok": false, "msg": "请在棋盘上选择烟雾手雷的落点"}
	if ability_id == "eq_stun":
		return {"ok": false, "msg": "请在棋盘上选择震荡手雷的目标"}
	if ability_id == "eq_resupply":
		if _deathwatch_counteract(op) and op["actions_taken"].has(ability_id):
			return {"ok": false, "msg": "同一次反应不能重复执行该行动"}
		var cache := _find_usable_ammo_cache(op)
		if cache.is_empty():
			return {"ok": false, "msg": "需不在敌方控制范围内，且控制一枚本转折点未使用的己方弹药储备标识"}
		push_undo()
		# Rulebook p.11: Counteract permits a single 1AP or 0AP action; consume the Counteract action slot!
		if bool(state.get("active_is_counteract", false)):
			op["ap_left"] = maxi(0, int(op["ap_left"]) - 1)
		op["actions_taken"].append(ability_id)
		var tp := int(state["tp"])
		cache["used_tp"] = tp
		_consume_servo(op)
		op["ammo_resupply_tp"] = tp
		add_log("📦 【%s】执行【补充弹药】(0AP)：本转折点使用数据卡武器射击可重掷 1 枚攻击骰！" % str(op["name"]))
		recalculate_objectives_and_kills()
		complete_operative_action(op)
		return {"ok": true}
	if str(state.get("active_op_uid", "")) != uid:
		return {"ok": false, "msg": "该特工未处于当前激活"}
	if int(op["ap_left"]) < 1:
		return {"ok": false, "msg": "AP 不足"}

	# Pre-validate unique action preconditions BEFORE pushing undo / mutating ap_left & actions_taken!
	if ability_id in ["pm_miasma", "pm_vitality"] and Celestian.witch_suppressed(state, op):
		return {"ok": false, "msg": "猎巫武器封锁了该特工的灵能行动"}
	var miasma_target := {}
	if ability_id == "aod_optics":
		if str(op["op_id"]) != "aod_sniper" or bool(op["ignore_obscured"]) or not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty():
			return {"ok": false, "msg": "当前无法执行瞄准"}
	elif ability_id == "pm_miasma":
		if str(op["op_id"]) != "pm_plaguecaster" or (op["actions_taken"] as Array).has("pm_miasma"):
			return {"ok": false, "msg": "同一次激活中不能重复执行有毒瘴气"}
		if not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty():
			return {"ok": false, "msg": "处于敌方控制范围内，不能执行有毒瘴气"}
		miasma_target = _find_miasma_target(op)
		if miasma_target.is_empty():
			return {"ok": false, "msg": "7\" 内没有可见的敌方特工"}
	elif ability_id == "pm_vitality":
		if str(op["op_id"]) != "pm_plaguecaster" or bool(op["vitality_used_tp"]) or not KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty():
			return {"ok": false, "msg": "当前无法执行腐烂活力"}
	elif ability_id == "pm_flail":
		var fcap := 1 if bool(state["active_is_counteract"]) else 2
		if str(op["op_id"]) != "pm_fighter" or (op["actions_taken"] as Array).has("pm_flail") or int(op["fight_count"]) >= fcap or str(op["order"]) != "engage":
			return {"ok": false, "msg": "当前无法执行腐蚀连枷横扫"}

	push_undo()
	op["ap_left"] = int(op["ap_left"]) - 1
	op["actions_taken"].append(ability_id)

	if ability_id == "aod_optics":
		op["ignore_obscured"] = true
		add_log("🔭 【歼灭者狙击手】开启【瞄准】：本轮射击完全无视重型遮挡！")
	elif ability_id == "pm_flail":
		op["fight_count"] = int(op["fight_count"]) + 1
		var hit_any := 0
		var flail_terrains: Array = state["map"]["terrains"]
		var z_flail := KTGeometry.elevation_at(op["pos"], flail_terrains)
		for other in state["operatives"]:
			var od_fl: Dictionary = other
			if not _on_board(od_fl) or str(od_fl["uid"]) == str(op["uid"]):
				continue
			var z_other_fl := KTGeometry.elevation_at(od_fl["pos"], flail_terrains)
			var d := KTGeometry.edge_distance_3d(op["pos"], float(op["base_radius"]), z_flail, od_fl["pos"], float(od_fl["base_radius"]), z_other_fl)
			if d <= 2.05 and KTGeometry.has_visibility(op["pos"], float(op["base_radius"]), z_flail, od_fl["pos"], float(od_fl["base_radius"]), z_other_fl, flail_terrains):
				var d3 := Dice.one(rng,3,"瘟疫连枷",od_fl,"造成 D3+2 点伤害。对敌人掷出 3 时施加毒素。",op["side"])
				var dmg := kasrkin_before_damage(od_fl, d3 + 2, {}, uid)
				var before_fl: int = int(od_fl["wounds_cur"])
				od_fl["wounds_cur"] = maxi(0, before_fl - dmg)
				var lost_fl: int = before_fl - int(od_fl["wounds_cur"])
				Dice.result(rng,"失去 %d 点耐伤%s" % [lost_fl," · 中毒" if d3 == 3 and od_fl.side != op.side else ""])
				_trigger_grandfathers_blessing(od_fl, lost_fl)
				if d3 == 3 and str(od_fl["side"]) != str(op["side"]):
					od_fl["poisoned"] = true
				if int(od_fl["wounds_cur"]) <= 0:
					od_fl["incapacitated"] = true
					od_fl["killed_by"] = str(op["uid"])
				hit_any += 1
				add_log("⛓️ 腐蚀连枷横扫命中【%s】，造成 %d 点伤害！" % [str(od_fl["name"]), dmg])
		if hit_any == 0:
			add_log("⛓️ 【瘟疫斗士】挥舞腐蚀连枷（2\" 内暂无目标）。")
	elif ability_id == "pm_miasma":
		if bool(miasma_target["poisoned"]):
			var before_ms: int = int(miasma_target["wounds_cur"])
			miasma_target["wounds_cur"] = maxi(0, before_ms - kasrkin_before_damage(miasma_target, 3, {}, uid))
			var lost_ms: int = before_ms - int(miasma_target["wounds_cur"])
			_trigger_grandfathers_blessing(miasma_target, lost_ms)
			if int(miasma_target["wounds_cur"]) <= 0:
				miasma_target["incapacitated"] = true
				miasma_target["killed_by"] = str(op["uid"])
			add_log("☠️ 【恶瘟投放者】释放有毒瘴气：引爆【%s】体内毒素造成 3 点真实伤害！" % str(miasma_target["name"]))
		else:
			miasma_target["poisoned"] = true
			add_log("☣️ 【恶瘟投放者】释放有毒瘴气：【%s】感染纳垢毒素！" % str(miasma_target["name"]))
	elif ability_id == "pm_vitality":
		op["vitality_used_tp"] = true
		var ally_best := op
		var max_missing := int(op["wounds_max"]) - int(op["wounds_cur"])
		var vit_terrains: Array = state["map"]["terrains"]
		var z_vit := KTGeometry.elevation_at(op["pos"], vit_terrains)
		for ally in state["operatives"]:
			var ad: Dictionary = ally
			if not _on_board(ad) or str(ad["side"]) != str(op["side"]) or Celestian.witch_suppressed(state, ad):
				continue
			var miss := int(ad["wounds_max"]) - int(ad["wounds_cur"])
			var z_a := KTGeometry.elevation_at(ad["pos"], vit_terrains)
			var d := KTGeometry.edge_distance_3d(op["pos"], float(op["base_radius"]), z_vit, ad["pos"], float(ad["base_radius"]), z_a)
			if d <= 3.05 and miss > max_missing and KTGeometry.has_visibility(op["pos"], float(op["base_radius"]), z_vit, ad["pos"], float(ad["base_radius"]), z_a, vit_terrains):
				max_missing = miss
				ally_best = ad
		var healing := Dice.pool(rng,2,6,"腐烂活力",ally_best,"取较高的点数恢复耐伤，合计为 7 时恢复 7 点。")
		var r1 := healing[0]
		var r2 := healing[1]
		var heal := 7 if (r1 + r2 == 7) else maxi(r1, r2)
		var before := int(ally_best["wounds_cur"])
		ally_best["wounds_cur"] = mini(int(ally_best["wounds_max"]), before + heal)
		Dice.result(rng,"恢复 %d 点耐伤" % (ally_best["wounds_cur"]-before))
		add_log("💚 腐烂活力 (掷出 %d+%d)：【%s】恢复 +%d 点耐伤！" % [r1, r2, str(ally_best["name"]), int(ally_best["wounds_cur"]) - before])

	recalculate_objectives_and_kills()
	complete_operative_action(op)
	return {"ok": true}


func commit_shooting_action_cost(attacker: Dictionary, weapon: Dictionary, action: String = "shoot") -> bool:
	if attacker.get("actions_taken",[]).has("breach_fast") or (action == "guard" and state["active_is_counteract"]):
		return false
	var wid := str(weapon.get("id", ""))
	var ammo := str(weapon.get("special_ammo", ""))
	if attacker.get("team_id") == HOA_TEAM:
		if (state.get("active_op_uid") != attacker["uid"] or action not in ["shoot", "guard"]
				or not get_available_actions(attacker)[action]["enabled"]
				or not get_usable_ranged_weapons(attacker,false,action == "guard").any(func(w): return w["id"] == wid)):
			return false
		if weapon.get("hoa_refined", false):
			if action != "shoot" or not can_use_hoa_refined(attacker, weapon):
				return false
			var hoa_side: Dictionary = state["sides"][attacker["side"]]
			hoa_side["hoa_refined_uses"] = int(hoa_side.get("hoa_refined_uses", 0)) + 1
		if int(attacker["shoot_count"]) == 0:
			attacker["first_shot_weapon_id"] = wid if action == "shoot" else "guard"
	if attacker.get("team_id") == Legion.TEAM:
		if state.get("active_op_uid") != attacker["uid"] or action not in ["shoot","guard"] or not get_available_actions(attacker)[action]["enabled"] or not get_usable_ranged_weapons(attacker,false,action == "guard").any(func(w): return w["id"] == wid):
			return false
		if weapon.get("ld_shells",false):
			if action != "shoot" or not Legion.can_shells(state, attacker, weapon):
				return false
			state["sides"][attacker["side"]]["ld_shells_tp"] = state["tp"]
			attacker["ld_shells_tp"] = state["tp"]
	if attacker.get("team_id") == "IMP-KAS":
		if state.get("active_op_uid") != attacker["uid"] or action not in ["shoot", "guard"] \
				or not get_available_actions(attacker)[action]["enabled"] \
				or not get_usable_ranged_weapons(attacker,false,action == "guard").any(func(w): return w["id"] == wid):
			return false
		if int(attacker["shoot_count"]) == 0:
			attacker["kas_first_shot_rapid"] = action == "shoot" and weapon.get("kas_rapid", false)
		attacker["kas_shot_in_battle"] = true
	if attacker.get("team_id") == "IMP-DW":
		if (state.get("active_op_uid") != attacker["uid"] or action not in ["shoot", "guard"]
				or not get_available_actions(attacker)[action]["enabled"]
				or not get_usable_ranged_weapons(attacker,false,action == "guard").any(func(w): return w["id"] == wid)):
			return false
		if not ammo.is_empty() and (action != "shoot" or ammo not in get_special_ammo_choices(attacker, weapon)):
			return false
		if int(attacker["shoot_count"]) == 0:
			attacker["first_shot_weapon_id"] = wid
		if not ammo.is_empty():
			_spend_special_ammo(attacker, ammo)
	var cost := shooting_action_cost(attacker, weapon)
	var wname := str(weapon["name"])
	var is_heavy_sniper := wname.contains("爆矢狙击步枪") or wname.contains("重型爆矢枪")
	attacker["ap_left"] = maxi(0, int(attacker["ap_left"]) - cost)
	attacker["shoot_count"] = int(attacker["shoot_count"]) + 1
	attacker["actions_taken"].append(action)
	var w_rules: Dictionary = weapon.get("rules", {})
	if action != "guard" and bool(w_rules.get("heavy", false)) and not (attacker["op_id"] == "ld_flamer" and attacker.get("ld_arrived", false)):
		if w_rules.get("heavy_move_only") == "reposition":
			attacker["heavy_reposition_only_fired"] = true
		elif bool(w_rules.get("heavy_dash_only", false)):
			attacker["heavy_dash_only_fired"] = true
		else:
			attacker["heavy_fired_this_activation"] = true
	if wname.contains("爆矢") or bool(w_rules.get("psychic", false)):
		attacker["bolt_or_psychic_shot"] = true
	if is_heavy_sniper:
		attacker["heavy_sniper_shot"] = true
	if bool(w_rules.get("psychic", false)):
		attacker["psychic_weapons_used"].append(weapon["id"])
	_consume_ranged_weapon_use(attacker, weapon)
	return true


func _consume_ranged_weapon_use(attacker: Dictionary, weapon: Dictionary) -> void:
	var wid: String = weapon["id"]
	if int(weapon["rules"].get("limited", 0)) > 0:
		var uses: Dictionary = attacker.get("limited_weapon_uses", {})
		uses[wid] = int(uses.get(wid, 0)) + 1
		attacker["limited_weapon_uses"] = uses
	if wid in [EQ_BLIGHT_GRENADE_ID, EQ_FRAG_GRENADE_ID, EQ_KRAK_GRENADE_ID]:
		_consume_team_grenade(str(attacker["side"]), wid)


func _consume_team_grenade(side_id: String, weapon_id: String) -> void:
	var gs: Dictionary = state["sides"][side_id]
	var label := ""
	var left := 0
	if weapon_id == EQ_BLIGHT_GRENADE_ID:
		left = maxi(0, int(gs.get("blight_grenades_left", 0)) - 1)
		gs["blight_grenades_left"] = left
		label = "疫病手雷"
	elif weapon_id == EQ_FRAG_GRENADE_ID or weapon_id == EQ_KRAK_GRENADE_ID:
		var kind := "frag" if weapon_id == EQ_FRAG_GRENADE_ID else "krak"
		label = "破片手雷" if weapon_id == EQ_FRAG_GRENADE_ID else "穿甲手雷"
		if not gs.has("grenades"):
			gs["grenades"] = {"frag": 0, "krak": 0, "smoke": 0, "stun": 0}
		var gdict: Dictionary = gs["grenades"]
		left = maxi(0, int(gdict.get(kind, 0)) - 1)
		gdict[kind] = left
	else:
		return
	add_log("💣 %s已使用（全队剩余 %d 次）。" % [label, left])
	if left <= 0:
		for o in state["operatives"]:
			if str(o["side"]) == side_id:
				o["weapons"] = (o["weapons"] as Array).filter(func(w): return str(w.get("id", "")) != weapon_id)


func commit_melee_action_cost(attacker: Dictionary) -> bool:
	if attacker.get("team_id") in ["IMP-DW", "IMP-KAS", HOA_TEAM, Legion.TEAM] and (state.get("active_op_uid") != attacker["uid"]
			or not get_available_actions(attacker)["fight"]["enabled"]):
		return false
	attacker["ap_left"] = maxi(0, int(attacker["ap_left"]) - 1)
	attacker["fight_count"] = int(attacker["fight_count"]) + 1
	attacker["actions_taken"].append("fight")
	return true


func _find_virulent_poison_target(side_id: String, op: Dictionary) -> Dictionary:
	if op.is_empty() or bool(op["incapacitated"]):
		return {}
	var terrains_vp: Array = state["map"]["terrains"]
	var z_op_vp := KTGeometry.elevation_at(op["pos"], terrains_vp)
	var best_vp_d := 999.0
	var vp_target := {}
	for enemy in state["operatives"]:
		if bool(enemy["incapacitated"]) or not bool(enemy.get("deployed", true)) or str(enemy["side"]) == side_id or bool(enemy.get("poisoned", false)):
			continue
		var z_ev := KTGeometry.elevation_at(enemy["pos"], terrains_vp)
		var d_vp := KTGeometry.edge_distance_3d(op["pos"], float(op["base_radius"]), z_op_vp, enemy["pos"], float(enemy["base_radius"]), z_ev)
		if d_vp <= 3.05:
			if d_vp < best_vp_d:
				best_vp_d = d_vp
				vp_target = enemy
		elif d_vp <= 7.05:
			if KTGeometry.has_visibility(op["pos"], float(op["base_radius"]), z_op_vp, enemy["pos"], float(enemy["base_radius"]), z_ev, terrains_vp):
				if d_vp < best_vp_d:
					best_vp_d = d_vp
					vp_target = enemy
	return vp_target


func is_auspex_tracking_window(op: Dictionary) -> bool:
	return (not op.is_empty() and state.get("phase") == "FIREFIGHT"
			and state.get("active_op_uid") == op["uid"] and _deathwatch_counteract(op)
			and op["actions_taken"].is_empty() and not has_guard_interrupt())


func deathwatch_firefight_cost(side_id: String, ploy_id: String, target_uid := "") -> int:
	if ploy_id == "dw_advanced_auspex" and _disruptor_grants_scan(side_id, target_uid):
		return 0
	return deathwatch_ploy_cost(side_id, "firefight")


func can_use_dw_combat_ploy(side_id: String, ploy_id: String, target_uid := "") -> bool:
	var side: Dictionary = state["sides"][side_id]
	return state["phase"] == "FIREFIGHT" and side["team_id"] == "IMP-DW" and not side["used_ploys_tp"].has(ploy_id) and int(side["cp"]) >= deathwatch_firefight_cost(side_id, ploy_id, target_uid)


func _disruptor_grants_scan(side_id: String, target_uid: String) -> bool:
	var source := _live_operative(side_id, "dw_disruptor")
	var target := get_op(target_uid)
	if source.is_empty() or target.is_empty() or not _on_board(target) or target["side"] == side_id:
		return false
	if not KTGeometry.is_in_enemy_control_range(source, source["pos"], state).is_empty():
		return false
	var terrain: Array = state["map"]["terrains"]
	return KTGeometry.has_visibility(source["pos"], source["base_radius"], KTGeometry.elevation_at(source["pos"], terrain),
			target["pos"], target["base_radius"], KTGeometry.elevation_at(target["pos"], terrain), terrain)


func use_deathwatch_xenos(session: Dictionary, pool: String, indices: Array, mode: String) -> Dictionary:
	if mode.is_empty() or mode != KTCombat.xenos_reroll_mode(session, pool, state) or not KTCombat.valid_reroll_selection(KTCombat.combat_dice(session, pool), indices, mode):
		return {"ok": false, "msg": "当前目标或骰子不符合《异形，决不饶恕》"}
	var wing := "defender" if pool == "def" else "attacker"
	var result := use_firefight_ploy(session[wing + "_side"], "dw_xenos", session[wing + "_uid"], false)
	if result["ok"]:
		KTCombat._apply_combat_reroll(session, pool, indices, mode, state, rng)
	return result


func use_firefight_ploy(side_id: String, ploy_id: String, context_op_uid: String = "", record_undo: bool = true, target_uid := "") -> Dictionary:
	var side_state: Dictionary = state["sides"][side_id]
	var ploy_teams := {
		"wrath_of_vengeance": "IMP-AOD",
		"shock_assault": "IMP-AOD",
		"virulent_poison": "CHAOS-PM",
		"disgustingly_resilient": "CHAOS-PM",
		"auspex_tracking": "IMP-DW",
		"dw_xenos": "IMP-DW",
		"dw_advanced_auspex": "IMP-DW",
		"dw_transhuman": "IMP-DW",
	}
	if ploy_teams.get(ploy_id) != side_state["team_id"]:
		return {"ok": false, "msg": "该小队不能使用此交战计谋"}
	if side_state["used_ploys_tp"].has(ploy_id):
		return {"ok": false, "msg": "本转折点已使用过该交战计谋"}

	var op := get_op(context_op_uid) if not context_op_uid.is_empty() else get_op(str(state.get("active_op_uid", "")))
	if not op.is_empty() and op["side"] != side_id:
		return {"ok": false, "msg": "需指定己方特工"}
	if ploy_id.begins_with("dw_") and (state["phase"] != "FIREFIGHT" or op.is_empty() or not _on_board(op)):
		return {"ok": false, "msg": "只能由在场的死亡守望特工在交战中使用"}

	# Pre-validate AoD firefight ploy timing requirements (IMP-AOD cards)
	if ploy_id == "wrath_of_vengeance":
		if op.is_empty() or not bool(state.get("active_is_counteract", false)):
			return {"ok": false, "msg": "《复仇之怒》只能在反应期间使用"}
	elif ploy_id == "shock_assault":
		if op.is_empty() or not bool(op.get("charged_this_tp", false)):
			return {"ok": false, "msg": "《震慑突袭》需本转折点执行过冲锋行动"}
	elif ploy_id == "auspex_tracking" and not is_auspex_tracking_window(op):
		return {"ok": false, "msg": "《占卜仪追踪》只能在死亡守望反应的首个行动前使用"}

	# Pre-validate virulent_poison target per CHAOS-PM.json: within 3" OR within 7" & visible from active PM
	var vp_target := {}
	if ploy_id == "virulent_poison":
		if op.is_empty() or bool(op["incapacitated"]):
			return {"ok": false, "msg": "需由活跃的瘟疫战士特工发动致命毒素"}
		vp_target = _find_virulent_poison_target(side_id, op)
		if vp_target.is_empty():
			return {"ok": false, "msg": "3\" 内或 7\" 内可见范围内没有未中毒的敌方特工"}

	elif ploy_id == "disgustingly_resilient":
		if op.is_empty() or bool(op["incapacitated"]) or str(op["side"]) != side_id:
			return {"ok": false, "msg": "需指定存活的己方瘟疫战士特工"}

	var cost := 1
	var use_heroic := false
	var free_scan := false
	if side_state["team_id"] == "IMP-DW":
		free_scan = ploy_id == "dw_advanced_auspex" and _disruptor_grants_scan(side_id, target_uid)
		cost = 0 if free_scan else deathwatch_ploy_cost(side_id, "firefight")
	elif ploy_id == "wrath_of_vengeance" and not op.is_empty() and str(op["order"]) == "engage" and KTCombat.has_equipment(side_state, "chapterreliquaries"):
		cost = 0 # 战团圣物
	elif not op.is_empty() and str(op["op_id"]) == "aod_captain" and not bool(side_state.get("heroic_used_tp", false)):
		cost = 0
		use_heroic = true

	var base_cost := cost
	cost = hoa_ploy_cost(side_id, ploy_id, base_cost)
	if int(side_state["cp"]) < cost:
		return {"ok": false, "msg": "CP 命令点不足"}

	if record_undo:
		push_undo()
	if base_cost == 0 and side_state["team_id"] == "IMP-DW" and not free_scan:
		_spend_deathwatch_command(side_state, "firefight")
	if use_heroic:
		side_state["heroic_used_tp"] = true
	side_state["cp"] = int(side_state["cp"]) - cost
	side_state["used_ploys_tp"].append(ploy_id)
	hoa_commit_ploy_payment(side_id, ploy_id, base_cost)

	if ploy_id == "shock_assault" and not op.is_empty():
		op["shock_assault_active"] = true
		add_log("⚡ 交战计谋《震慑突袭》生效：【%s】本次近战获得【震荡】且首次出击伤害 +1！" % str(op["name"]))
	elif ploy_id == "wrath_of_vengeance" and not op.is_empty():
		op["ap_left"] = int(op["ap_left"]) + 1
		add_log("🔥 交战计谋《复仇之怒》生效：【%s】获得额外 1AP 行动点数！" % str(op["name"]))
	elif ploy_id == "auspex_tracking":
		op["order"] = "engage" if op["order"] == "conceal" else "conceal"
		add_log("交战计谋《占卜仪追踪》：【%s】切换为%s命令。" % [op["name"], "交战" if op["order"] == "engage" else "隐匿"])
	elif ploy_id == "dw_advanced_auspex":
		op["dw_auspex_active"] = true
		add_log("%s发动先进鸟卜扫描（%d CP）。" % ["鸟卜仪三角定位：" if free_scan else "", cost])
	elif ploy_id == "virulent_poison" and not vp_target.is_empty():
		vp_target["poisoned"] = true
		add_log("☣️ 交战计谋《致命毒素》：【%s】远距感染纳垢毒素！" % str(vp_target["name"]))
	elif ploy_id == "disgustingly_resilient" and not op.is_empty():
		op["auto_resilient_active"] = true
		add_log("🦠 交战计谋《恶心韧性》：【%s】本轮受击免掷骰必减 1 伤！" % str(op["name"]))

	return {"ok": true}


func _tick_smoke_after_activation() -> void:
	if not state.has("eq_markers"):
		return
	var marks: Array = state["eq_markers"]
	var mi := marks.size() - 1
	while mi >= 0:
		var m: Dictionary = marks[mi]
		if str(m.get("kind", "")) == "smoke" and int(m.get("acts_left", -1)) > 0:
			var rem: int = int(m["acts_left"]) - 1
			m["acts_left"] = rem
			if rem <= 0:
				marks.remove_at(mi)
				add_log("💨 烟雾区域在指定次数激活完成后消散移除。")
		mi -= 1


func _spend_special_ammo(attacker: Dictionary, ammo: String) -> void:
	var side: Dictionary = state["sides"][attacker["side"]]
	if int(side.get("special_ammo_used_tp", 0)) == int(state["tp"]):
		side["dw_ammo_reserve_used"] = true
		add_log("死亡守望·弹药储备：本转折点可第二次使用特制弹药。")
	else:
		side["dw_first_special_ammo"] = ammo
	side["special_ammo_used_tp"] = state["tp"]
	add_log("【%s】使用特制弹药：%s" % [attacker["name"], DW_SPECIAL_AMMO[ammo]["label"]])


func execute_guard(uid: String, weapon_id: String, ammo := "") -> Dictionary:
	var op := get_op(uid)
	if op.is_empty() or state.get("phase") != "FIREFIGHT" or state.get("active_op_uid") != uid or not _on_board(op):
		return {"ok": false, "msg": "需由当前激活的特工执行"}
	var info: Dictionary = get_available_actions(op)["guard"]
	if not info["enabled"]:
		return {"ok": false, "msg": info["reason"]}
	for weapon in get_usable_ranged_weapons(op,false,true):
		if weapon["id"] == weapon_id:
			if not ammo.is_empty() and ammo not in get_special_ammo_choices(op, weapon):
				return {"ok": false, "msg": "当前无法预约该特制弹药"}
			push_undo()
			if not commit_shooting_action_cost(op, weapon, "guard"):
				undo_stack.pop_back()
				return {"ok":false,"msg":"无法支付戒备费用"}
			op["guard_active"] = true
			op["guard_weapon"] = weapon.duplicate(true)
			if not ammo.is_empty():
				op["dw_guard_ammo"] = ammo
			add_log("【%s】持【%s】进入戒备" % [op["name"], weapon["name"]])
			complete_operative_action(op)
			return {"ok": true}
	return {"ok": false, "msg": "当前武器不可用于戒备"}


func has_guard_interrupt() -> bool:
	return state.has("ld_ghost_offer") or state.has("ld_fear") or not state.get("guard_queue", []).is_empty() or not str(state.get("guard_combat_uid", "")).is_empty()


func complete_operative_action(op: Dictionary) -> void:
	if state.get("phase") != "FIREFIGHT" or op.is_empty() or state.get("active_op_uid") != op["uid"] or has_guard_interrupt():
		return
	if not kasrkin_medic_offer().is_empty():
		state["kas_pending_action_end"] = op["uid"]
		return
	if not ci_offer().is_empty():
		state["ci_action_end"] = op["uid"]
		return
	finish_kasrkin_damage_action()
	hoa_complete_action(op)
	var queue: Array = []
	for watcher: Dictionary in state["operatives"]:
		if watcher["side"] != op["side"] and not _guard_offer_for(watcher).is_empty():
			queue.append(watcher["uid"])
	state["guard_queue"] = queue
	_advance_guard_queue()
	if kasrkin_free_action().get("uid") == op["uid"]:
		_finish_kasrkin_free_action(true)
	finish_kasrkin_forced_activation()


func get_guard_offer() -> Dictionary:
	var queue: Array = state.get("guard_queue", [])
	if queue.is_empty() or not str(state.get("guard_combat_uid", "")).is_empty():
		return {}
	return _guard_offer_for(get_op(queue[0]))


func _guard_offer_for(op: Dictionary) -> Dictionary:
	if not bool(op.get("guard_active", false)) or not _on_board(op) or disruption_remaining(op) > 0:
		return {}
	var weapon: Dictionary = op.get("guard_weapon", {})
	var engaged := KTGeometry.is_in_enemy_control_range(op, op["pos"], state)
	var in_melee := not engaged.is_empty()
	var options: Array[Dictionary] = []
	if op["weapons"].any(func(w): return w["kind"] == "melee"):
		for enemy: Dictionary in fight_targets(op):
			options.append({"kind": "fight", "hatch":not in_melee, "target_uid": enemy["uid"]})
	var can_fire: bool = not weapon.is_empty() and (op["order"] == "engage" or bool(weapon.get("rules", {}).get("silent", false)))
	if can_fire and weapon.get("rules", {}).get("psychic", false):
		can_fire = not Celestian.witch_suppressed(state, op)
	if can_fire:
		var candidates: Array = engaged if in_melee else state["operatives"]
		for target: Dictionary in candidates:
			if target["side"] == op["side"] or not _on_board(target):
				continue
			var evaluation := KTGeometry.evaluate_shot(op, target, weapon, state, null, in_melee)
			if evaluation["valid"]:
				options.append({"kind": "point_blank" if in_melee else "shoot",
					"target_uid": target["uid"], "shot_eval": evaluation})
	if options.is_empty():
		return {}
	return {"uid": op["uid"], "side": op["side"], "engaged": in_melee, "weapon": weapon, "options": options}


func begin_guard_response(kind: String, target_uid: String) -> Dictionary:
	var offer := get_guard_offer()
	if offer.is_empty():
		return {}
	for option: Dictionary in offer["options"]:
		if option["kind"] == kind and option["target_uid"] == target_uid:
			push_undo()
			state["guard_queue"].pop_front()
			state["guard_combat_uid"] = offer["uid"]
			state["guard_combat_kind"] = kind
			hoa_snapshot_action(get_op(offer["uid"]))
			var response := option.duplicate()
			response["uid"] = offer["uid"]
			response["weapon"] = offer["weapon"]
			if kind in ["shoot", "point_blank"]:
				var watcher := get_op(offer["uid"])
				var ammo: String = watcher.get("dw_guard_ammo", "")
				if not ammo.is_empty():
					var profile := apply_special_ammo(watcher, offer["weapon"], ammo)
					if not profile.is_empty():
						var evaluation := KTGeometry.evaluate_shot(watcher, get_op(target_uid), profile, state, null, kind == "point_blank")
						if evaluation["valid"]:
							_spend_special_ammo(watcher, ammo)
							response["weapon"] = profile
							response["shot_eval"] = evaluation
			return response
	return {}


func decline_guard_response() -> void:
	var offer := get_guard_offer()
	if offer.is_empty():
		return
	push_undo()
	state["guard_queue"].pop_front()
	if offer["engaged"]:
		var operative := get_op(offer["uid"])
		_clear_guard(operative)
		add_log("【%s】放弃近战反应，结束戒备" % operative["name"])
	_advance_guard_queue()


func dw_guard_rearm_weapons(uid: String) -> Array[Dictionary]:
	var op := get_op(uid)
	var close_quarters: bool = bool(state["map"].get("close_quarters", str(state["map"]["id"]).begins_with("tomb_world_")))
	if close_quarters and op.get("order") == "engage" and state.get("guard_combat_uid") == uid and state.get("guard_combat_kind") in ["shoot", "point_blank"] and op.get("op_id") == "dw_marksman" and _on_board(op) and not op.get("counteracted_tp", false) and int(op.get("dw_guard_rearm_tp", 0)) != int(state["tp"]) and KTGeometry.is_in_enemy_control_range(op, op["pos"], state).is_empty():
		return get_usable_ranged_weapons(op, true)
	return []


func finish_guard_response(rearm_weapon_id := "") -> void:
	var uid := str(state.get("guard_combat_uid", ""))
	if uid.is_empty():
		return
	var op := get_op(uid)
	hoa_complete_action(op)
	hoa_snapshot_action(get_op(str(state["active_op_uid"])))
	_clear_guard(op)
	if not rearm_weapon_id.is_empty():
		for weapon in dw_guard_rearm_weapons(uid):
			if weapon["id"] == rearm_weapon_id:
				op["dw_guard_rearm_tp"] = state["tp"]
				op["guard_active"] = true
				op["guard_weapon"] = weapon.duplicate(true)
				_consume_ranged_weapon_use(op, weapon)
				add_log("机警神射手：%s 持【%s】免费再次戒备，本转折点不能反应。" % [op["name"], weapon["name"]])
				break
	op["counteracted_tp"] = true
	op["dw_auspex_active"] = false
	state["guard_combat_uid"] = ""
	state.erase("guard_combat_kind")
	_advance_guard_queue()


func _advance_guard_queue() -> void:
	if not ci_offer().is_empty():
		return
	var queue: Array = state.get("guard_queue", [])
	while not queue.is_empty() and _guard_offer_for(get_op(queue[0])).is_empty():
		queue.pop_front()
	if not queue.is_empty():
		return
	_ci_resume()
	if state.has("kas_cover_complete"):
		var source := get_op(state["kas_cover_complete"])
		state.erase("kas_cover_complete")
		complete_operative_action(source)
		return
	finish_kasrkin_forced_activation()
	var active := get_op(str(state.get("active_op_uid", "")))
	if not active.is_empty() and (active["incapacitated"] or (state["active_is_counteract"] and int(active["ap_left"]) <= 0 and not state.has("dw_pending_sweep"))):
		end_operative_activation()


func _clear_guard(op: Dictionary) -> void:
	op["guard_active"] = false
	op.erase("guard_weapon")
	op.erase("dw_guard_ammo")


func end_operative_activation() -> void:
	if (has_guard_interrupt() or not kasrkin_medic_offer().is_empty() or not kasrkin_followup().is_empty()
			or not kasrkin_free_action().is_empty() or not hoa_offer().is_empty() or state.has("hoa_chain_offer")
			or state.has("hoa_scheme_offer") or not ci_offer().is_empty()):
		return
	var uid := str(state.get("active_op_uid", ""))
	if uid.is_empty():
		return
	var op := get_op(uid)
	var is_counteract := bool(state["active_is_counteract"])
	if not op.is_empty():
		if not is_counteract and op["op_id"] == "ci_reliquarius" and _on_board(op) and op.get("ci_inspired", false) \
				and int(op.get("ci_zealot_tp", 0)) != int(state["tp"]):
			var controls := not _controlled_objective_of(op).is_empty()
			for marker: Dictionary in _eq_marks():
				if marker.get("kind", "") in ["banner", "intel", "retrieval"] and marker.get("side", "") == op["side"] \
						and marker.has("pos") and _op_reaches_marker(op, marker["pos"]):
					var apl := _marker_apl(marker["pos"])
					controls = controls or int(apl[op["side"]]) > int(apl["B" if op["side"] == "A" else "A"])
			if controls:
				var allies: Array[Dictionary] = Celestian.allies(state, op, 6.0, false, false)
				if not allies.is_empty():
					op["ci_zealot_tp"] = state["tp"]
					CelestianActions.enqueue(self, {"kind": "zealot", "side": op["side"], "source": uid,
						"choices": allies.map(func(ally): return ally["uid"])})
					if not ci_offer().is_empty():
						state["ci_finish_activation"] = uid
						return
		var side: Dictionary = state["sides"][op["side"]]
		if op.get("team_id") == Legion.TEAM:
			_process_casualties()
			Legion.finish(self, op)
		var tie: Dictionary = side.get("kas_ties", {})
		if tie.get("type") == "mission" and tie.get("active") == uid:
			side.erase("kas_ties")
		if not is_counteract:
			op["ready"] = false
			op.erase("kas_vox")
			if op.get("kas_penalty_skip_end", false):
				op.erase("kas_penalty_skip_end")
			else:
				op.erase("kas_rescue_penalty")
			# Clear Stun APL mod at end of activation (respecting Audit Fix #4 skip flag!)
			if int(op["apl_mod"]) < 0:
				if bool(op["stun_skip_current_end"]):
					op["stun_skip_current_end"] = false
				else:
					op["apl_mod"] = 0
		op["shock_assault_active"] = false
		op["auto_resilient_active"] = false
		op["dw_auspex_active"] = false

	for fighter in state["operatives"]:
		fighter.erase("ld_wrath")
	if not is_counteract:
		_tick_smoke_after_activation()

	state["active_op_uid"] = ""
	state["active_is_counteract"] = false
	recalculate_objectives_and_kills()

	var just_acted_side := str(op["side"]) if not op.is_empty() else str(state["turn_side"])
	_advance_firefight_turn(just_acted_side)


func _advance_firefight_turn(just_acted_side: String) -> void:
	if bool(state.get("counteract_declined", false)) and str(state.get("counteract_declined_side", "")) != just_acted_side:
		state["counteract_declined"] = false
		state["counteract_declined_side"] = ""
	var other_side := "B" if just_acted_side == "A" else "A"
	var ready_a := count_ready_operatives("A")
	var ready_b := count_ready_operatives("B")

	if ready_a == 0 and ready_b == 0:
		state["counteract_declined"] = false
		state["counteract_declined_side"] = ""
		_finish_turning_point()
		return

	# Check if other_side has ready operatives OR eligible counteract operatives
	if count_ready_operatives(other_side) > 0 or _has_counteract_available(other_side):
		state["turn_side"] = other_side
	elif count_ready_operatives(just_acted_side) > 0 or _has_counteract_available(just_acted_side):
		state["turn_side"] = just_acted_side
	else:
		state["counteract_declined"] = false
		state["counteract_declined_side"] = ""
		_finish_turning_point()


func _counter_order(op: Dictionary) -> bool:
	if op.get("team_id") == Legion.TEAM:
		return op.get("deployed", true) and (op["order"] == "engage" or Legion.level(op, state) >= 2)
	return not Celestian.is_celestian(op) or op["order"] == "engage"


func _has_counteract_available(side_id: String) -> bool:
	if bool(state.get("counteract_declined", false)):
		return false
	var opp := "B" if side_id == "A" else "A"
	if count_ready_operatives(side_id) > 0 or count_ready_operatives(opp) == 0:
		return false
	for op in state["operatives"]:
		if not _counter_order(op):
			continue
		if not op["incapacitated"] and str(op["side"]) == side_id and not bool(op["counteracted_tp"]) and int(op.get("dw_guard_rearm_tp", 0)) != int(state["tp"]):
			return true
	return false


func pass_counteract(side_id: String) -> void:
	if has_guard_interrupt():
		return
	state["counteract_declined"] = true
	state["counteract_declined_side"] = side_id
	add_log("⏭️ 【%s】放弃本次反应机会。" % str(state["sides"][side_id]["name"]))
	_advance_firefight_turn(side_id)


func recalculate_objectives_and_kills() -> void:
	if mission() == Crit.CELL:
		Crit.sync_batteries(self)
	_process_casualties()
	for obj in state["map"]["objectives"]:
		var oid := str(obj["id"])
		var apl_a := 0
		var apl_b := 0
		var contestants: Array[Dictionary] = []

		for op in state["operatives"]:
			if not _on_board(op):
				continue
			if _op_contests_objective(op, obj):
				contestants.append(op)
				var eff := _op_apl(op, true)
				if str(op["side"]) == "A":
					apl_a += eff
				else:
					apl_b += eff

		apl_a = maxi(0, apl_a - Celestian.marker_penalty(state, contestants, "A"))
		apl_b = maxi(0, apl_b - Celestian.marker_penalty(state, contestants, "B"))
		state["objectives_state"][oid]["apl_a"] = apl_a
		state["objectives_state"][oid]["apl_b"] = apl_b
		if state["objectives_state"][oid].has("carrier"):
			state["objectives_state"][oid]["controlled_by"] = get_op(state["objectives_state"][oid]["carrier"])["side"]
		elif apl_a > apl_b:
			state["objectives_state"][oid]["controlled_by"] = "A"
		elif apl_b > apl_a:
			state["objectives_state"][oid]["controlled_by"] = "B"
		else:
			var owners: Array[String] = []
			if apl_a == 2:
				for side: String in ["A", "B"]:
					var tie: Dictionary = state["sides"][side].get("kas_ties", {})
					if tie.get("type") == "objective" and tie.get("id") == oid:
						owners.append(side)
			state["objectives_state"][oid]["controlled_by"] = owners[0] if owners.size() == 1 else ""

	# Kill Op (rulebook p.107): each new Kill Grade is worth 1 VP; grade thresholds depend on how
	# many operatives the ENEMY started with. Track starting counts once.
	# start_counts is written once by _begin_deploy(); before that there are no operatives yet.
	if not state.has("start_counts"):
		return
	var dead_a := 0
	var dead_b := 0
	for op in state["operatives"]:
		if op["incapacitated"]:
			if str(op["side"]) == "A":
				dead_a += 1
			else:
				dead_b += 1
	# kill_bonus = the end-of-battle "+1 VP if your Kill Grade is higher" (set in _finish_turning_point)
	state["sides"]["A"]["vp_kill"] = kill_op_vp(dead_b, int(state["start_counts"]["B"])) + int(state["sides"]["A"].get("kill_bonus", 0))
	state["sides"]["B"]["vp_kill"] = kill_op_vp(dead_a, int(state["start_counts"]["A"])) + int(state["sides"]["B"].get("kill_bonus", 0))

	# Wipeout does NOT end the battle (p.107 "5.结束战斗"): the surviving side plays out the
	# remaining turning points. Only the 4th TP ends the game.
	if dead_a >= int(state["start_counts"]["A"]) or dead_b >= int(state["start_counts"]["B"]):
		if not bool(state.get("wipeout_logged", false)):
			state["wipeout_logged"] = true
			add_log("💀 一方小队已被打光——战斗仍将继续至四个转折点结束。")


## Kill Op VP for `kills` enemy operatives down, given the enemy's starting count (rulebook p.107 table).
## Thresholds are the cumulative kills needed to reach Kill Grade 1..5.
const KILL_GRADE_TABLE := {
	5:  [1, 2, 3, 4, 5],
	6:  [1, 2, 4, 5, 6],
	7:  [1, 3, 4, 6, 7],
	8:  [2, 3, 5, 6, 8],
	9:  [2, 4, 5, 7, 9],
	10: [2, 4, 6, 8, 10],
	11: [2, 4, 7, 9, 11],
	12: [2, 5, 7, 10, 12],
	13: [3, 5, 8, 10, 13],
	14: [3, 6, 8, 11, 14],
}


static func kill_op_vp(kills: int, enemy_start: int) -> int:
	return kill_op_grade(kills, enemy_start)


## Kill Grade 0..5 for the given kill count (used by the end-of-battle +1 VP comparison).
static func kill_op_grade(kills: int, enemy_start: int) -> int:
	var row: Array = KILL_GRADE_TABLE.get(clampi(enemy_start, 5, 14), KILL_GRADE_TABLE[6])
	var g := 0
	for t in row:
		if kills >= int(t):
			g += 1
	return g


func get_kill_score_progress(side_id: String) -> Dictionary:
	var enemy := "B" if side_id == "A" else "A"
	var starting_count := int(state.get("start_counts", {}).get(enemy, 0))
	var kills := 0
	for op: Dictionary in state["operatives"]:
		if op["side"] == enemy and op["incapacitated"]:
			kills += 1
	var row: Array = KILL_GRADE_TABLE.get(clampi(starting_count, 5, 14), KILL_GRADE_TABLE[6])
	var grade := kill_op_grade(kills, starting_count)
	var next := int(row[grade]) - kills if starting_count > 0 and grade < row.size() else 0
	return {"kills": kills, "starting_count": starting_count, "grade": grade, "next": next}


static func secure_points(own: int, opponent: int) -> int:
	return int(own > 0) + int(own > opponent)


# Control permits the action. Only a completed Secure changes the persistent owner.
func secure_gains(capture := "", side := "") -> Dictionary:
	if mission() != 1:
		return Crit.gains(self)
	var counts := {"A":0,"B":0}
	for id in state["objectives_state"]:
		var owner: String = side if id == capture else state["objectives_state"][id]["secured_by"]
		if counts.has(owner):
			counts[owner] += 1
	var gains := {"A":0,"B":0}
	if int(state["tp"]) >= 2:
		for team: String in counts:
			var other := "B" if team == "A" else "A"
			gains[team] = mini(maxi(0,6-op_vp(team,"key")),secure_points(counts[team],counts[other]))
	return gains


func _score_key_op_end_of_tp() -> void:
	Crit.settle(self)
	var gains := secure_gains()
	var gain_a: int = gains["A"]
	var gain_b: int = gains["B"]
	if gain_a > 0:
		_record_turning_point_vp("A", "key", gain_a)
		add_log("🏅 【%s】关键行动计分 +%d VP！" % [state["sides"]["A"]["name"], gain_a])
	if gain_b > 0:
		_record_turning_point_vp("B", "key", gain_b)
		add_log("🏅 【%s】关键行动计分 +%d VP！" % [state["sides"]["B"]["name"], gain_b])


func _finish_turning_point() -> void:
	if not state.get("kas_end_tp_checked", false):
		state["kas_end_tp_checked"] = true
		for side: String in [state["initiative_side"], "B" if state["initiative_side"] == "A" else "A"]:
			if not kasrkin_tie_markers(side, true).is_empty():
				_queue_kasrkin_followup("no_ground_end", side, [side])
	if not kasrkin_followup().is_empty():
		return
	if Tac26.before_score(self):
		return
	state.erase("kas_end_tp_checked")
	for op: Dictionary in state["operatives"]:
		_clear_guard(op)
	state["guard_queue"] = []
	state["guard_combat_uid"] = ""
	state.erase("guard_combat_kind")
	state.erase("dw_pending_sweep")
	if state.has("eq_markers"):
		var marks: Array = state["eq_markers"]
		var removed_smoke := 0
		var mi := marks.size() - 1
		while mi >= 0:
			var m: Dictionary = marks[mi]
			if str(m.get("kind", "")) == "smoke" and int(m.get("acts_left", -1)) >= 0:
				marks.remove_at(mi)
				removed_smoke += 1
			mi -= 1
		if removed_smoke > 0:
			add_log("💨 转折点结束，%d 处已结算的烟雾区域消散移除。" % removed_smoke)
	recalculate_objectives_and_kills()
	_score_key_op_end_of_tp()
	_score_tac_op_end_of_tp()
	var tp := int(state["tp"])
	if tp >= 4:
		# End of battle Kill Grade superiority +1 VP & Primary Op bonus!
		var dead_kills: Dictionary = {"A": 0, "B": 0}
		for op in state["operatives"]:
			if op["incapacitated"]:
				dead_kills[str(op["side"])] = int(dead_kills[str(op["side"])]) + 1
		var grade_a := kill_op_grade(int(dead_kills["B"]), int(state["start_counts"]["B"]))
		var grade_b := kill_op_grade(int(dead_kills["A"]), int(state["start_counts"]["A"]))
		if grade_a > grade_b:
			state["sides"]["A"]["kill_bonus"] = 1
			add_log("🏅 【%s】击杀等级 %d 高于对手，+1 VP！" % [state["sides"]["A"]["name"], grade_a])
		elif grade_b > grade_a:
			state["sides"]["B"]["kill_bonus"] = 1
			add_log("🏅 【%s】击杀等级 %d 高于对手，+1 VP！" % [state["sides"]["B"]["name"], grade_b])
		recalculate_objectives_and_kills()
		state["phase"] = "GAME_OVER"
		add_log("🏁 第 4 转折点结束！全场战斗结算完成！")
	else:
		state["tp"] = tp + 1
		state["phase"] = "INITIATIVE"
		add_log("🔔 第 %d 转折点结束！请投掷第 %d 转折点先手权骰。" % [tp, tp + 1])


func get_total_vp(side_id: String) -> int:
	var s: Dictionary = state["sides"][side_id]
	var base_vp := int(s["vp_key"]) + int(s["vp_kill"]) + int(s["vp_tac"])
	if str(state["phase"]) == "GAME_OVER":
		base_vp += primary_bonus(side_id)
	return base_vp
