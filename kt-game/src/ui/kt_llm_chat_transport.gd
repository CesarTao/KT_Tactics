extends Node
## OpenAI-compatible Chat Completions transport. The supplied key stays in memory.

const DEFAULT_TIMEOUT_SECONDS := 30.0
const MAX_RESPONSE_BYTES := 65536
const MAX_OUTPUT_TOKENS := 2048
const RECOVERY_OUTPUT_TOKENS := 4096
const DEEPSEEK_ENDPOINT := "https://api.deepseek.com/chat/completions"
const DEEPSEEK_MODEL := "deepseek-v4-pro"
const OUTPUT_LIMIT_REASONS := ["length", "max_tokens", "max_output_tokens"]
const KNOWN_FINISH_REASONS := ["stop", "end_turn", "stop_sequence", "content_filter", "tool_calls", "function_call", "tool_use", "refusal"]
const Vault := preload("res://src/ui/kt_llm_vault.gd")
var session_key := ""
var deepseek_session_key := ""
var _request: HTTPRequest


signal vault_ready
var restoring := false


func _ready() -> void:
	restoring = true
	for service in ["deepseek","claude"]:
		if KTSettings.get_value("llm/remember_"+service):
			var address: String = DEEPSEEK_ENDPOINT if service == "deepseek" else KTSettings.get_value("llm/endpoint")
			var restored := await Vault.access(get_tree(),"get",service,address)
			if restored.has("key"):
				set_session(service,restored.key)
	restoring = false
	vault_ready.emit()


func set_session(service: String, value: String) -> void:
	if service == "deepseek":
		deepseek_session_key = value
	else:
		session_key = value


func is_enabled() -> bool:
	return not restoring and _configured(_configuration())


func _configuration() -> Dictionary:
	var provider := active_provider()
	if provider == "deepseek":
		return _deepseek_configuration()
	var url: String = KTSettings.get_value("llm/endpoint")
	var available := url.begins_with("http://") or not _request_key(provider).is_empty()
	return {"enabled": KTSettings.get_value("llm/enabled") and available, "provider": provider, "endpoint": url,
		"model": KTSettings.get_value("llm/model")}


func _deepseek_configuration() -> Dictionary:
	return {"enabled": KTSettings.get_value("llm/enabled") and _has_deepseek_key(),
		"provider": "deepseek", "endpoint": DEEPSEEK_ENDPOINT, "model": DEEPSEEK_MODEL}


func _selected_provider() -> String:
	return str(KTSettings.get_value("llm/provider"))


func active_provider(backup := false) -> String:
	return "deepseek" if backup or _selected_provider() == "deepseek" else "claude"


func _deepseek_key() -> String:
	return deepseek_session_key if not deepseek_session_key.is_empty() else OS.get_environment("WHKT_DEEPSEEK_API_KEY").strip_edges()


func _has_deepseek_key() -> bool:
	var key := _deepseek_key()
	return not key.is_empty() and not key.contains("\r") and not key.contains("\n")


func backup_available() -> bool:
	return _selected_provider() == "claude" and _has_deepseek_key()


func _request_key(provider: String) -> String:
	if provider == "deepseek":
		return _deepseek_key()
	if not session_key.is_empty():
		return session_key
	if str(KTSettings.get_value("llm/endpoint")).begins_with("http://"):
		return ""
	return OS.get_environment("WHKT_LLM_API_KEY").strip_edges()


static func _configured(config: Dictionary) -> bool:
	return config["enabled"] and valid_endpoint(config["endpoint"]) and not config["model"].strip_edges().is_empty()


static func valid_endpoint(endpoint: String) -> bool:
	var pattern := RegEx.new()
	pattern.compile("^(https://[^/?#@\\s]+|http://(localhost|127\\.0\\.0\\.1)(:[0-9]+)?)/[^?#@\\s]*chat/completions$")
	return pattern.search(endpoint) != null


func request_decision(input: Dictionary, callback: Callable) -> bool:
	var config := _attempt_configuration(input)
	if restoring or not _configured(config) or is_instance_valid(_request):
		return false
	var provider: String = config.get("provider", "claude")
	var key := _request_key(provider)
	if key.contains("\r") or key.contains("\n"):
		return false
	var headers := PackedStringArray(["Content-Type: application/json", "Accept: application/json"])
	if not key.is_empty():
		headers.append("Authorization: Bearer " + key)
	var request := HTTPRequest.new()
	var tuning: Dictionary = input.get("_transport", {})
	request.timeout = float(tuning.get("timeout_ms", DEFAULT_TIMEOUT_SECONDS * 1000.0)) / 1000.0
	request.max_redirects = 0
	request.body_size_limit = MAX_RESPONSE_BYTES
	_request = request
	add_child(request)
	var body := chat_body(config["model"], input, provider)
	request.request_completed.connect(_completed.bind(request, callback, body["max_tokens"]), CONNECT_ONE_SHOT)
	var error := request.request(config["endpoint"], headers, HTTPClient.METHOD_POST, JSON.stringify(body))
	if error != OK:
		cancel()
		return false
	return true


func _attempt_configuration(input: Dictionary) -> Dictionary:
	return _deepseek_configuration() if input.get("_transport", {}).get("backup", false) else _configuration()


func cancel() -> void:
	if is_instance_valid(_request):
		var request := _request
		_request = null
		request.cancel_request()
		request.queue_free()


func _completed(result: int, status: int, headers: PackedStringArray, body: PackedByteArray,
		request: HTTPRequest, callback: Callable, output_budget: int) -> void:
	if request != _request:
		return
	_request = null
	request.queue_free()
	if result != HTTPRequest.RESULT_SUCCESS:
		var code := "timeout" if result == HTTPRequest.RESULT_TIMEOUT else "network"
		callback.call(_failure(code, "transport", {"http_status": status, "transport_result": result,
			"response_bytes": body.size(), "output_budget": output_budget}))
		return
	var response := parse_chat_response(status, body)
	response["diagnostics"]["output_budget"] = output_budget
	if status in [429, 503]:
		for header in headers:
			if header.to_lower().begins_with("retry-after:"):
				var seconds := header.substr(12).strip_edges()
				if seconds.is_valid_int():
					response["diagnostics"]["retry_after_ms"] = clampi(int(seconds), 0, 3600) * 1000
				break
	callback.call(response)


static func chat_body(model: String, input: Dictionary, provider := "claude") -> Dictionary:
	var instruction := "你是杀戮小队电脑方的战术顾问。根据提供的局面、战术手册和预估，选择 candidates 中的一项。" \
		+ "比较预估净得分与对手可能的回应，风险只代表已搜索范围。" \
		+ "只输出一个完整的 JSON 对象，包含 schema_version、request_id、candidate_id、reason 四个字段。" \
		+ "沿用输入的版本和请求编号。candidate_id 必须来自候选。reason 用一句中文说明最重要的取舍，最多80字符。"
	if not input.get("win_plan_options", []).is_empty():
		instruction += "若局面变化需要调整当前 win_plan，可在同一 JSON 额外给出 win_plan_id，必须来自 win_plan_options。" \
			+ "保持原计划时省略 win_plan_id。candidate_id 仍必须来自 candidates。"
	var expanded: bool = input.get("_transport", {}).get("expand_output", false)
	var payload := input.duplicate()
	payload.erase("_transport")
	var body := {"model": model, "stream": false, "max_tokens": RECOVERY_OUTPUT_TOKENS if expanded else MAX_OUTPUT_TOKENS, "messages": [
		{"role": "system", "content": instruction}, {"role": "user", "content": JSON.stringify(payload)},
	]}
	if provider == "deepseek":
		body["thinking"] = {"type": "disabled"}
		body["response_format"] = {"type": "json_object"}
	return body


static func parse_chat_response(status: int, body: PackedByteArray) -> Dictionary:
	var diagnostics := {"http_status": status, "response_bytes": body.size()}
	if status < 200 or status >= 300:
		return _failure("http_%d" % status, "http", diagnostics)
	var parser := JSON.new()
	if parser.parse(body.get_string_from_utf8()) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _failure("invalid_response", "envelope_json", diagnostics)
	var envelope: Dictionary = parser.data
	_record_usage(envelope.get("usage"), diagnostics)
	var choices = envelope.get("choices")
	if typeof(choices) != TYPE_ARRAY or choices.is_empty() or typeof(choices[0]) != TYPE_DICTIONARY:
		return _failure("invalid_response", "envelope_choices", diagnostics)
	var choice: Dictionary = choices[0]
	var finish = choice.get("finish_reason")
	if finish is String and not finish.is_empty():
		diagnostics["finish_reason"] = finish if finish in OUTPUT_LIMIT_REASONS or finish in KNOWN_FINISH_REASONS else "other"
	var failure_code := "truncated_response" if finish in OUTPUT_LIMIT_REASONS else "invalid_response"
	var message = choice.get("message")
	if typeof(message) != TYPE_DICTIONARY:
		return _failure(failure_code, "envelope_message", diagnostics)
	if message.get("refusal") != null and not str(message["refusal"]).is_empty():
		return _failure("model_refusal", "refusal", diagnostics)
	var content = message.get("content")
	diagnostics["content_type"] = type_string(typeof(content))
	if content != null and not content is String and not content is Array:
		return _failure(failure_code, "content_type", diagnostics)
	var decision := _text_content(content)
	diagnostics["content_chars"] = decision.length()
	decision = decision.strip_edges()
	if decision.is_empty():
		return _failure(failure_code, "empty_content", diagnostics)
	diagnostics["content_format"] = "json"
	var line_end := decision.find("\n")
	if decision.ends_with("```") and line_end >= 0 \
			and decision.substr(0, line_end).strip_edges().to_lower() in ["```json", "```"]:
		decision = decision.substr(line_end + 1, decision.length() - line_end - 4).strip_edges()
		diagnostics["content_format"] = "fenced_json"
	if parser.parse(decision) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _failure(failure_code, "decision_json", diagnostics)
	diagnostics["stage"] = "parsed"
	return {"ok": true, "decision": parser.data, "diagnostics": diagnostics}


static func _text_content(content: Variant) -> String:
	if content is String:
		return content
	var text_parts := PackedStringArray()
	if content is Array:
		for part in content:
			if part is Dictionary and part.get("type") in ["text", "output_text"] and part.get("text") is String:
				text_parts.append(part["text"])
	return "".join(text_parts)


static func _record_usage(usage: Variant, diagnostics: Dictionary) -> void:
	if not usage is Dictionary:
		return
	for key: String in ["prompt_tokens", "completion_tokens"]:
		_record_count(diagnostics, key, usage.get(key))
	var details = usage.get("completion_tokens_details")
	if details is Dictionary:
		_record_count(diagnostics, "reasoning_tokens", details.get("reasoning_tokens"))


static func _record_count(diagnostics: Dictionary, key: String, value: Variant) -> void:
	if typeof(value) in [TYPE_INT, TYPE_FLOAT] and value >= 0 and value <= 2147483647 and value == floorf(value):
		diagnostics[key] = int(value)


static func _failure(code: String, stage: String, diagnostics: Dictionary) -> Dictionary:
	diagnostics["stage"] = stage
	return {"ok": false, "code": code, "diagnostics": diagnostics}
