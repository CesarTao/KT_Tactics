extends SceneTree

const Report := preload("res://src/ui/kt_ai_battle_report.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var detail := Report._score_details({"base_score":4.0,"urgency_score":0.0,"deferred":true,
		"vox_options":[{"source":"vox","uid":"gun","apl":3,"kind":"dash_shoot","damage":7.0,"kill":0.3,"weight":0.48}]})
	_check(detail.contains("3 APL") and detail.contains("可推迟") and detail.contains("30%"),"Report distinguishes deferred actions and conditional Vox threats")
	var audit := Report._urgency_details({"urgency_threshold":2.0,
		"candidates":[{"uid":"a","id":"p1","score":8.0,"urgency_score":2.0,"review":{"passed":true,"alternative":7.5,"category":"move"}}],
		"omitted":[{"uid":"b","id":"p2","category":"combat","score":10.58,"postponed":true}]})
	_check(audit[0].contains("2.00") and audit[1].contains("7.50") and audit[2].contains("10.58"),"Threshold, same-operative review and highest postponed total")
	var engine := KTEngine.new(128)
	engine.start_match("ai", "A")
	var report := Report.new()
	report.directory = "res://build/playtest/ai-report-tests"
	report.start(engine)
	engine.add_log("实际战斗事件")
	engine.copy_for_ai_estimate().add_log("假设棋盘事件")
	var first_path: String = report.path
	var content := FileAccess.get_file_as_string(first_path) if not first_path.is_empty() else ""
	_check(content.contains("规则事件") and content.contains("实际战斗事件"), "Live rule events feed the timeline")
	_check(not content.contains("假设棋盘事件"), "Hypothetical events stay out of the report")
	report.start(engine)
	engine.add_log("第二局单条事件")
	content = FileAccess.get_file_as_string(report.path) if not report.path.is_empty() else ""
	_check(report.path != first_path and content.count("第二局单条事件") == 1, "Restart records once in a new report")
	report.undo(engine)
	content = FileAccess.get_file_as_string(report.path) if not report.path.is_empty() else ""
	_check(content.contains("撤回"), "Undo is an explicit event in the append-only timeline")
	report.operation(engine, "A", "重投", "玩家防御骰", ["CP 2 → 1"])
	report.operation(engine, "B", "近战操作", "电脑普通出击")
	var second_path: String = report.path
	report.stop()
	engine.start_match("ai", "A")
	content = FileAccess.get_file_as_string(second_path)
	_check(content.contains("玩家重投") and content.contains("AI近战操作") and content.contains("CP 2 → 1"),
		"Operations identify the acting side and record resource changes")
	_check(not content.contains("战局开启"), "Opening the next match never appends to the previous report")
	print("AI battle timeline: %d failed" % failures)
	quit(1 if failures else 0)


func _check(ok: bool, message: String) -> void:
	if ok:
		print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)
