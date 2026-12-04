class_name DialogueBridge
extends Node

signal response_ready(robot_id: String, result: Dictionary)
signal provider_state_changed(state: Dictionary)

const DEFAULT_ROBOT_ID := "atlas-01"
const DEFAULT_PROVIDER_MODE := "offline_deterministic"
const DEFAULT_LLM_MODEL := VoiceBridge.DEFAULT_LLM_MODEL
const HTTP_TIMEOUT_S := 8.0
const MAX_PENDING_REQUESTS := 16
const MAX_HTTP_BODY_BYTES := 262144
const MAX_JSON_SCAN_CHARS := 32768

var sim: SettlementSim = null
var voice_bridge: VoiceBridge = null
var active_robot_id: String = DEFAULT_ROBOT_ID
var auto_submit_stt: bool = true

# Strict Keyboard-Only / Offline Deterministic defaults (Review Focus #1)
var provider_mode: String = DEFAULT_PROVIDER_MODE
var llm_model: String = DEFAULT_LLM_MODEL
var local_endpoint_url: String = VoiceBridge.DEFAULT_LOCAL_ENDPOINT_URL
var worker_started: bool = false
var webgpu_supported: bool = false
var browser_ai_supported: bool = false
var active_backend_label: String = "Offline Deterministic"
var last_provider_used: String = DEFAULT_PROVIDER_MODE
var last_latency_ms: float = 0.0
var request_in_flight: bool = false
var total_requests: int = 0
var fallback_count: int = 0

var _js_callbacks: Array = []
var _js_wired: bool = false
var _web_available: bool = false
var _web_worker_failed: bool = false
var _request_seq: int = 0
var _active_epoch: int = 0
var _pending_requests: Dictionary = {}
var _http: HTTPRequest = null
var _inflight_http_request_id: int = 0
var _inflight_http_epoch: int = 0
var _connected_voice_bridge: VoiceBridge = null
var _syncing_voice: bool = false
var _sync_tracking_req_id: int = 0
var _sync_resolved_result: Dictionary = {}
var _last_voice_stt_enabled: bool = false
var _last_voice_tts_enabled: bool = false


func _ready() -> void:
	_refresh_web_capabilities()
	active_backend_label = _compute_backend_label()


func _exit_tree() -> void:
	_disconnect_voice_bridge()
	if _js_wired and OS.has_feature("web"):
		var llm_obj: Variant = _get_web_llm_interface()
		if llm_obj != null:
			llm_obj.setCallbacks(null, null, null)
	_js_callbacks.clear()
	_js_wired = false
	if _http != null and is_instance_valid(_http):
		_http.cancel_request()
		_http.queue_free()
	_http = null
	_pending_requests.clear()
	_inflight_http_request_id = 0
	_inflight_http_epoch = 0
	_sync_tracking_req_id = 0
	_sync_resolved_result = {}
	request_in_flight = false


## Wires DialogueBridge to SettlementSim and optional VoiceBridge WITHOUT starting
## the browser LLM Web Worker or issuing any HTTP requests at boot.
func setup(p_sim: SettlementSim, p_voice: VoiceBridge = null) -> void:
	_bump_epoch_and_cancel_inflight()
	_disconnect_voice_bridge()

	sim = p_sim
	voice_bridge = p_voice
	_connect_voice_bridge()

	worker_started = false
	_web_worker_failed = false
	request_in_flight = false
	_refresh_web_capabilities()

	if sim != null:
		sync_from_sim()
	elif voice_bridge != null:
		provider_mode = voice_bridge.provider_mode
		llm_model = voice_bridge.llm_model
		local_endpoint_url = voice_bridge.local_endpoint_url
		active_backend_label = _compute_backend_label()
		provider_state_changed.emit(get_state())
	else:
		active_backend_label = _compute_backend_label()
		provider_state_changed.emit(get_state())


func set_active_robot(robot_id: String) -> void:
	var clean := _sanitize_ascii(robot_id, 64)
	if not clean.is_empty():
		active_robot_id = clean


## Synchronizes provider mode, model, and loopback URL from sim.voice_settings
## (e.g. after save/4 load), cancelling any stale in-flight requests without
## starting the browser Web Worker.
func sync_from_sim() -> void:
	_bump_epoch_and_cancel_inflight()
	if sim == null or not (sim.voice_settings is Dictionary):
		active_backend_label = _compute_backend_label()
		provider_state_changed.emit(get_state())
		return

	var vs: Dictionary = sim.voice_settings
	var next_mode := str(vs.get("provider_mode", DEFAULT_PROVIDER_MODE)).strip_edges()
	if not VoiceBridge.VALID_PROVIDER_MODES.has(next_mode):
		next_mode = DEFAULT_PROVIDER_MODE

	var next_model := VoiceBridge.sanitize_llm_model(str(vs.get("llm_model", DEFAULT_LLM_MODEL)))
	if next_model.is_empty():
		next_model = DEFAULT_LLM_MODEL

	var next_url := str(vs.get("local_endpoint_url", VoiceBridge.DEFAULT_LOCAL_ENDPOINT_URL)).strip_edges()
	if not VoiceBridge.is_loopback_url(next_url):
		next_url = VoiceBridge.DEFAULT_LOCAL_ENDPOINT_URL
		if next_mode == "local_loopback_llm":
			next_mode = DEFAULT_PROVIDER_MODE

	provider_mode = next_mode
	llm_model = next_model
	local_endpoint_url = next_url
	_sync_to_sim_and_voice()
	active_backend_label = _compute_backend_label()
	provider_state_changed.emit(get_state())


func set_provider_mode(mode: String) -> Dictionary:
	var clean_mode := mode.strip_edges()
	if not VoiceBridge.VALID_PROVIDER_MODES.has(clean_mode):
		return {
			"ok": false,
			"reason": "invalid_provider_mode",
			"provider_mode": provider_mode,
			"state": get_state(),
		}

	if clean_mode == "local_loopback_llm" and not VoiceBridge.is_loopback_url(local_endpoint_url):
		return {
			"ok": false,
			"reason": "loopback_only_enforced",
			"provider_mode": provider_mode,
			"local_endpoint_url": local_endpoint_url,
			"state": get_state(),
		}

	if clean_mode != provider_mode:
		_bump_epoch_and_cancel_inflight()

	if clean_mode == "browser_webgpu_llm":
		_web_worker_failed = false
		_refresh_web_capabilities()

	provider_mode = clean_mode
	_sync_to_sim_and_voice()
	active_backend_label = _compute_backend_label()
	var state := get_state()
	provider_state_changed.emit(state)
	return {
		"ok": true,
		"reason": "",
		"provider_mode": provider_mode,
		"state": state,
	}


func set_llm_model(model: String) -> Dictionary:
	var clean_model := VoiceBridge.sanitize_llm_model(model)
	if clean_model.is_empty():
		return {
			"ok": false,
			"reason": "invalid_llm_model",
			"llm_model": llm_model,
			"state": get_state(),
		}
	llm_model = clean_model
	_sync_to_sim_and_voice()
	active_backend_label = _compute_backend_label()
	var state := get_state()
	provider_state_changed.emit(state)
	return {
		"ok": true,
		"reason": "",
		"llm_model": llm_model,
		"state": state,
	}


func set_local_endpoint_url(url: String) -> Dictionary:
	var clean_url := url.strip_edges()
	if not VoiceBridge.is_loopback_url(clean_url):
		return {
			"ok": false,
			"reason": "loopback_only_enforced",
			"local_endpoint_url": local_endpoint_url,
			"state": get_state(),
		}
	if clean_url != local_endpoint_url:
		_bump_epoch_and_cancel_inflight()
	local_endpoint_url = clean_url
	_sync_to_sim_and_voice()
	active_backend_label = _compute_backend_label()
	var state := get_state()
	provider_state_changed.emit(state)
	return {
		"ok": true,
		"reason": "",
		"local_endpoint_url": local_endpoint_url,
		"state": state,
	}


## Allocates a tracked pending request ID for external async callbacks or headless unit tests.
func begin_external_request(
	robot_id: String,
	text: String,
	source: String = "external",
	provider_requested: String = ""
) -> int:
	var clean_robot_id := _resolve_robot_id(robot_id)
	var clean_text := text.strip_edges()
	var clean_source := source.strip_edges()
	if clean_source.is_empty():
		clean_source = "external"
	var prov := provider_requested.strip_edges()
	if prov.is_empty():
		prov = provider_mode
	total_requests += 1
	var req_id := _register_pending_request(clean_robot_id, clean_text, clean_source, prov, Time.get_ticks_msec())
	provider_state_changed.emit(get_state())
	return req_id


## Submits a user message (from keyboard or STT) through the configured provider backend.
## All tool side effects execute authoritatively in GDScript via DialogueRouter.
func submit_message(robot_id: String, text: String, source: String = "keyboard") -> Dictionary:
	var clean_robot_id := _resolve_robot_id(robot_id)
	var clean_text := text.strip_edges()
	var clean_source := source.strip_edges()
	if clean_source.is_empty():
		clean_source = "keyboard"

	if sim == null:
		return {
			"ok": false,
			"error": "no_sim",
			"async_pending": false,
			"robot_id": clean_robot_id,
			"source": clean_source,
		}

	var started_ms := Time.get_ticks_msec()
	total_requests += 1

	# 1. Default Offline Deterministic path (zero network/worker overhead)
	if provider_mode == "offline_deterministic":
		return _execute_offline_deterministic(
			clean_robot_id,
			clean_text,
			clean_source,
			started_ms,
			false,
			"offline_deterministic",
			"",
			0
		)

	# 2. Lazy Client-Side Browser WebGPU / Tool-Calling Web Worker path
	if provider_mode == "browser_webgpu_llm":
		if _is_web_runtime() and not _web_worker_failed:
			var prompt_payload := DialogueRouter.build_llm_tool_prompt(clean_robot_id, clean_text, {"sim": sim})
			prompt_payload["llm_model"] = llm_model
			var req_id := _register_pending_request(
				clean_robot_id,
				clean_text,
				clean_source,
				"browser_webgpu_llm",
				started_ms
			)
			_sync_tracking_req_id = req_id
			_sync_resolved_result = {}
			var dispatched := _dispatch_web_llm_intent(
				req_id,
				clean_robot_id,
				clean_text,
				JSON.stringify(prompt_payload)
			)
			var sync_out: Dictionary = _sync_resolved_result
			_sync_tracking_req_id = 0
			_sync_resolved_result = {}

			# If a JS _onError or _onResult callback fired synchronously inside routeIntent(),
			# req_id has already been resolved and erased — return it without double-executing.
			if not _pending_requests.has(req_id):
				request_in_flight = not _pending_requests.is_empty()
				if not sync_out.is_empty():
					return sync_out
				return {
					"ok": false,
					"ignored": true,
					"async_pending": false,
					"request_id": req_id,
					"robot_id": clean_robot_id,
					"source": clean_source,
					"user_text": clean_text,
				}

			if dispatched:
				worker_started = true
				request_in_flight = not _pending_requests.is_empty()
				active_backend_label = _compute_backend_label()
				provider_state_changed.emit(get_state())
				return {
					"ok": true,
					"async_pending": true,
					"request_id": req_id,
					"robot_id": clean_robot_id,
					"source": clean_source,
					"user_text": clean_text,
					"provider_used": "browser_webgpu_llm",
				}

			_pending_requests.erase(req_id)
			request_in_flight = not _pending_requests.is_empty()
			_web_worker_failed = true
			worker_started = false
			return _execute_offline_deterministic(
				clean_robot_id,
				clean_text,
				clean_source,
				started_ms,
				true,
				"offline_deterministic_fallback",
				"web_llm_worker_dispatch_failed",
				req_id
			)

		var web_reason := "web_worker_failed_latched" if _web_worker_failed else "non_web_runtime"
		return _execute_offline_deterministic(
			clean_robot_id,
			clean_text,
			clean_source,
			started_ms,
			true,
			"offline_deterministic_fallback",
			web_reason,
			0
		)

	# 3. Desktop Local Loopback HTTP LLM path (strictly non-Web & loopback-only)
	if provider_mode == "local_loopback_llm":
		if _is_web_runtime():
			return _execute_offline_deterministic(
				clean_robot_id,
				clean_text,
				clean_source,
				started_ms,
				true,
				"offline_deterministic_fallback",
				"loopback_http_disabled_on_web",
				0
			)
		if not VoiceBridge.is_loopback_url(local_endpoint_url):
			return _execute_offline_deterministic(
				clean_robot_id,
				clean_text,
				clean_source,
				started_ms,
				true,
				"offline_deterministic_fallback",
				"loopback_only_enforced",
				0
			)
		# Preserve strict FIFO command ordering: if an older HTTP request is still in flight,
		# cancel it and resolve it via deterministic fallback BEFORE running the newer command.
		if _inflight_http_request_id != 0:
			var superseded_id := _inflight_http_request_id
			_inflight_http_request_id = 0
			_inflight_http_epoch = 0
			if _http != null and is_instance_valid(_http):
				_http.cancel_request()
			_resolve_pending_with_fallback(superseded_id, "superseded_by_newer_request")

		if _is_headless() or not is_inside_tree():
			return _execute_offline_deterministic(
				clean_robot_id,
				clean_text,
				clean_source,
				started_ms,
				true,
				"offline_deterministic_fallback",
				"headless_or_not_in_tree",
				0
			)

		var prompt_payload := DialogueRouter.build_llm_tool_prompt(clean_robot_id, clean_text, {"sim": sim})
		var req_spec := build_loopback_chat_request(local_endpoint_url, llm_model, prompt_payload)
		if not bool(req_spec.get("ok", false)):
			return _execute_offline_deterministic(
				clean_robot_id,
				clean_text,
				clean_source,
				started_ms,
				true,
				"offline_deterministic_fallback",
				str(req_spec.get("error", "loopback_request_invalid")),
				0
			)

		var req_id := _register_pending_request(
			clean_robot_id,
			clean_text,
			clean_source,
			"local_loopback_llm",
			started_ms
		)
		var posted := _dispatch_loopback_http(req_id, str(req_spec["url"]), req_spec["body"] as Dictionary)
		if posted:
			request_in_flight = not _pending_requests.is_empty()
			active_backend_label = _compute_backend_label()
			provider_state_changed.emit(get_state())
			return {
				"ok": true,
				"async_pending": true,
				"request_id": req_id,
				"robot_id": clean_robot_id,
				"source": clean_source,
				"user_text": clean_text,
				"provider_used": "local_loopback_llm",
			}

		_pending_requests.erase(req_id)
		request_in_flight = not _pending_requests.is_empty()
		return _execute_offline_deterministic(
			clean_robot_id,
			clean_text,
			clean_source,
			started_ms,
			true,
			"offline_deterministic_fallback",
			"loopback_http_dispatch_failed",
			0
		)

	return _execute_offline_deterministic(
		clean_robot_id,
		clean_text,
		clean_source,
		started_ms,
		true,
		"offline_deterministic_fallback",
		"unknown_provider_mode",
		0
	)


## Deterministic ingestion seam shared by browser WebGPU worker callbacks, loopback HTTP
## responses, and headless unit tests. Strictly validates request_id, epoch, and tool intent
## before executing any authoritative tool in GDScript.
func ingest_provider_response(request_id: int, raw_payload: Dictionary) -> Dictionary:
	if sim == null:
		return {
			"ok": false,
			"ignored": true,
			"reason": "no_sim",
			"request_id": request_id,
		}

	if not _pending_requests.has(request_id):
		return {
			"ok": false,
			"ignored": true,
			"reason": "stale_or_unknown_request_id",
			"request_id": request_id,
		}

	var pending: Dictionary = _pending_requests[request_id]
	_pending_requests.erase(request_id)
	request_in_flight = not _pending_requests.is_empty()

	if int(pending.get("epoch", -1)) != _active_epoch:
		provider_state_changed.emit(get_state())
		return {
			"ok": false,
			"ignored": true,
			"reason": "stale_epoch",
			"request_id": request_id,
		}

	var robot_id := str(pending.get("robot_id", active_robot_id))
	var original_text := str(pending.get("text", ""))
	var source := str(pending.get("source", "keyboard"))
	var started_ms := int(pending.get("started_ms", Time.get_ticks_msec()))
	var provider_requested := str(pending.get("provider_requested", provider_mode))
	if provider_requested.is_empty():
		provider_requested = provider_mode

	var latency_ms := _resolve_latency_ms(raw_payload, started_ms)

	if raw_payload.has("ok") and typeof(raw_payload["ok"]) == TYPE_BOOL and not bool(raw_payload["ok"]):
		var err_reason := _sanitize_ascii(str(raw_payload.get("error", "provider_returned_not_ok")), 80)
		if err_reason.is_empty():
			err_reason = "provider_returned_not_ok"
		return _execute_offline_deterministic(
			robot_id,
			original_text,
			source,
			started_ms,
			true,
			"offline_deterministic_fallback",
			err_reason,
			request_id,
			latency_ms
		)

	var validated := DialogueRouter.validate_provider_intent(raw_payload)
	if not bool(validated.get("ok", false)):
		var val_err := str(validated.get("error", "invalid_intent"))
		return _execute_offline_deterministic(
			robot_id,
			original_text,
			source,
			started_ms,
			true,
			"offline_deterministic_fallback",
			val_err,
			request_id,
			latency_ms
		)

	var tool_called := str(validated["tool_called"])
	var tool_args: Dictionary = validated["tool_args"]
	var reply_override := str(validated.get("reply_override", ""))

	var exec_out := sim.dialogue.execute_tool(robot_id, tool_called, tool_args, {"sim": sim})
	var reply := str(exec_out.get("reply", ""))
	if not reply_override.is_empty():
		reply = reply_override

	if provider_requested == "browser_webgpu_llm":
		if raw_payload.has("webgpu_active") and typeof(raw_payload["webgpu_active"]) == TYPE_BOOL:
			if bool(raw_payload["webgpu_active"]):
				webgpu_supported = true
		if raw_payload.has("backend_label") and typeof(raw_payload["backend_label"]) == TYPE_STRING:
			var clean_lbl := _sanitize_ascii(str(raw_payload["backend_label"]), 80)
			if not clean_lbl.is_empty():
				active_backend_label = clean_lbl
			else:
				active_backend_label = _compute_backend_label()
		else:
			active_backend_label = _compute_backend_label()
	else:
		active_backend_label = _compute_backend_label()

	last_provider_used = provider_requested
	last_latency_ms = latency_ms

	var out := {
		"ok": true,
		"ignored": false,
		"async_pending": false,
		"request_id": request_id,
		"robot_id": robot_id,
		"source": source,
		"user_text": original_text,
		"reply": reply,
		"tool_called": tool_called,
		"tool_args": tool_args,
		"tool_result": exec_out.get("tool_result", {}),
		"provider_used": provider_requested,
		"fallback_used": false,
		"fallback_reason": "",
		"latency_ms": latency_ms,
	}

	if request_id > 0 and request_id == _sync_tracking_req_id:
		_sync_resolved_result = out

	_maybe_speak(reply)
	response_ready.emit(robot_id, out)
	provider_state_changed.emit(get_state())
	return out


func get_state() -> Dictionary:
	return {
		"provider_mode": provider_mode,
		"llm_model": llm_model,
		"local_endpoint_url": local_endpoint_url,
		"worker_started": worker_started,
		"webgpu_supported": webgpu_supported,
		"browser_ai_supported": browser_ai_supported,
		"web_worker_failed": _web_worker_failed,
		"active_backend_label": active_backend_label,
		"last_provider_used": last_provider_used,
		"last_latency_ms": last_latency_ms,
		"request_in_flight": request_in_flight,
		"total_requests": total_requests,
		"fallback_count": fallback_count,
		"active_robot_id": active_robot_id,
		"auto_submit_stt": auto_submit_stt,
		"stt_enabled": voice_bridge.stt_enabled if voice_bridge != null else false,
		"tts_enabled": voice_bridge.tts_enabled if voice_bridge != null else false,
	}


# ==============================================================================
# Pure Static Loopback Request Builder & HTTP Response Parser (Testable)
# ==============================================================================

## Builds a strictly loopback-validated OpenAI (/v1/chat/completions) or Ollama (/api/chat)
## POST request specification.
static func build_loopback_chat_request(
	endpoint_url: String,
	model: String,
	prompt_payload: Dictionary
) -> Dictionary:
	var clean_url := endpoint_url.strip_edges()
	if not VoiceBridge.is_loopback_url(clean_url):
		return {"ok": false, "error": "loopback_only_enforced"}

	var clean_model := VoiceBridge.sanitize_llm_model(model)
	if clean_model.is_empty():
		clean_model = DEFAULT_LLM_MODEL

	var lower := clean_url.to_lower()
	var after_scheme := clean_url.substr(8) if lower.begins_with("https://") else clean_url.substr(7)
	var slash_idx := after_scheme.find("/")
	var authority := after_scheme if slash_idx < 0 else after_scheme.substr(0, slash_idx)
	var path := "" if slash_idx < 0 else after_scheme.substr(slash_idx)

	var port_str := ""
	if authority.begins_with("["):
		var close_idx := authority.find("]")
		if close_idx >= 0:
			var tail := authority.substr(close_idx + 1)
			if tail.begins_with(":"):
				port_str = tail.substr(1)
	else:
		var colon_idx := authority.find(":")
		if colon_idx >= 0:
			port_str = authority.substr(colon_idx + 1)

	var clean_base := clean_url.trim_suffix("/")
	var clean_path := path.trim_suffix("/").to_lower()

	var full_url := ""
	var req_format := "openai"
	if clean_path.ends_with("/api/chat"):
		full_url = clean_base
		req_format = "ollama"
	elif clean_path.ends_with("/v1/chat/completions"):
		full_url = clean_base
		req_format = "openai"
	elif clean_path.ends_with("/v1"):
		full_url = "%s/chat/completions" % clean_base
		req_format = "openai"
	elif clean_path.is_empty() and port_str == "11434":
		full_url = "%s/api/chat" % clean_base
		req_format = "ollama"
	else:
		full_url = "%s/v1/chat/completions" % clean_base
		req_format = "openai"

	if not VoiceBridge.is_loopback_url(full_url):
		return {"ok": false, "error": "loopback_only_enforced"}

	var messages := [
		{"role": "system", "content": str(prompt_payload.get("system_prompt", ""))},
		{"role": "user", "content": str(prompt_payload.get("user_message", ""))},
	]
	var body: Dictionary = {}
	if req_format == "ollama":
		body = {
			"model": clean_model,
			"stream": false,
			"format": "json",
			"messages": messages,
		}
	else:
		body = {
			"model": clean_model,
			"temperature": 0.0,
			"messages": messages,
		}

	return {
		"ok": true,
		"error": "",
		"url": full_url,
		"format": req_format,
		"body": body,
	}


## Extracts a tool-intent Dictionary from OpenAI (/v1/chat/completions), Ollama (/api/chat),
## or direct JSON responses, safely unwrapping markdown code fences when present.
static func extract_intent_from_http_response(raw_body: String) -> Dictionary:
	var trimmed := raw_body.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "error": "empty_response"}

	var parser := JSON.new()
	if parser.parse(trimmed) != OK or not (parser.data is Dictionary):
		return {"ok": false, "error": "invalid_json"}

	var root: Dictionary = parser.data

	# 1. Direct intent JSON payload
	if root.has("tool_called"):
		return {"ok": true, "payload": root}

	# 2. OpenAI chat completions: choices[0].message.content (or choices[0].text)
	var content_text := ""
	var choices_var: Variant = root.get("choices", null)
	if choices_var is Array and not (choices_var as Array).is_empty():
		var first_choice: Variant = (choices_var as Array)[0]
		if first_choice is Dictionary:
			var msg_var: Variant = (first_choice as Dictionary).get("message", null)
			if msg_var is Dictionary and typeof((msg_var as Dictionary).get("content", null)) == TYPE_STRING:
				content_text = str((msg_var as Dictionary)["content"])
			elif typeof((first_choice as Dictionary).get("text", null)) == TYPE_STRING:
				content_text = str((first_choice as Dictionary)["text"])

	# 3. Ollama /api/chat: message.content (or /api/generate: response)
	if content_text.is_empty():
		var ollama_msg: Variant = root.get("message", null)
		if ollama_msg is Dictionary and typeof((ollama_msg as Dictionary).get("content", null)) == TYPE_STRING:
			content_text = str((ollama_msg as Dictionary)["content"])
		elif typeof(root.get("response", null)) == TYPE_STRING:
			content_text = str(root["response"])

	if content_text.strip_edges().is_empty():
		return {"ok": false, "error": "missing_message_content"}

	var extracted := extract_json_object_from_text(content_text)
	if not bool(extracted.get("ok", false)):
		return extracted
	return {"ok": true, "payload": extracted["payload"]}


## Parses a JSON object from raw model text, stripping optional ```json ... ``` fences
## or locating the first balanced top-level {...} JSON object.
static func extract_json_object_from_text(raw_text: String) -> Dictionary:
	var candidate := raw_text.strip_edges()
	if candidate.is_empty():
		return {"ok": false, "error": "empty_content"}

	if candidate.length() > MAX_JSON_SCAN_CHARS:
		candidate = candidate.substr(0, MAX_JSON_SCAN_CHARS)

	var direct_parser := JSON.new()
	if direct_parser.parse(candidate) == OK and direct_parser.data is Dictionary:
		return {"ok": true, "payload": direct_parser.data as Dictionary}

	# Scan for the first balanced JSON object respecting quoted strings & escapes
	var start_idx := -1
	var depth := 0
	var in_string := false
	var escaped := false
	for i in range(candidate.length()):
		var ch := candidate.unicode_at(i)
		if in_string:
			if escaped:
				escaped = false
			elif ch == 92: # '\'
				escaped = true
			elif ch == 34: # '"'
				in_string = false
			continue

		if ch == 34: # '"'
			in_string = true
		elif ch == 123: # '{'
			if depth == 0:
				start_idx = i
			depth += 1
		elif ch == 125: # '}'
			if depth > 0:
				depth -= 1
				if depth == 0 and start_idx >= 0:
					var slice := candidate.substr(start_idx, i - start_idx + 1)
					var slice_parser := JSON.new()
					if slice_parser.parse(slice) == OK and slice_parser.data is Dictionary:
						return {"ok": true, "payload": slice_parser.data as Dictionary}
					start_idx = -1

	return {"ok": false, "error": "content_not_json_object"}


# ==============================================================================
# Internal Helpers, VoiceBridge Wiring, Web Bridge & Loopback HTTP
# ==============================================================================

func _execute_offline_deterministic(
	robot_id: String,
	text: String,
	source: String,
	started_ms: int,
	is_fallback: bool,
	provider_tag: String,
	fallback_reason: String = "",
	request_id: int = 0,
	explicit_latency_ms: float = -1.0
) -> Dictionary:
	if is_fallback:
		fallback_count += 1

	var res := sim.dialogue.handle_message(robot_id, text, {"sim": sim})
	var reply := str(res.get("reply", ""))
	var latency_ms := explicit_latency_ms if explicit_latency_ms >= 0.0 else float(maxi(0, Time.get_ticks_msec() - started_ms))

	last_provider_used = provider_tag
	last_latency_ms = latency_ms
	active_backend_label = _compute_backend_label()

	var out := {
		"ok": true,
		"ignored": false,
		"async_pending": false,
		"request_id": request_id,
		"robot_id": robot_id,
		"source": source,
		"user_text": text,
		"reply": reply,
		"tool_called": str(res.get("tool_called", "get_status")),
		"tool_args": res.get("tool_args", {}),
		"tool_result": res.get("tool_result", {}),
		"provider_used": provider_tag,
		"fallback_used": is_fallback,
		"fallback_reason": fallback_reason,
		"latency_ms": latency_ms,
	}

	if request_id > 0 and request_id == _sync_tracking_req_id:
		_sync_resolved_result = out

	_maybe_speak(reply)
	response_ready.emit(robot_id, out)
	provider_state_changed.emit(get_state())
	return out


func _resolve_pending_with_fallback(request_id: int, reason: String) -> void:
	if sim == null or not _pending_requests.has(request_id):
		return
	var pending: Dictionary = _pending_requests[request_id]
	_pending_requests.erase(request_id)
	request_in_flight = not _pending_requests.is_empty()
	if int(pending.get("epoch", -1)) != _active_epoch:
		provider_state_changed.emit(get_state())
		return
	_execute_offline_deterministic(
		str(pending.get("robot_id", active_robot_id)),
		str(pending.get("text", "")),
		str(pending.get("source", "keyboard")),
		int(pending.get("started_ms", Time.get_ticks_msec())),
		true,
		"offline_deterministic_fallback",
		reason,
		request_id
	)


func _register_pending_request(
	robot_id: String,
	text: String,
	source: String,
	provider_requested: String,
	started_ms: int
) -> int:
	_request_seq += 1
	var req_id := _request_seq
	if _pending_requests.size() >= MAX_PENDING_REQUESTS:
		var oldest_id := -1
		for k in _pending_requests.keys():
			var kid := int(k)
			if oldest_id < 0 or kid < oldest_id:
				oldest_id = kid
		if oldest_id >= 0:
			_pending_requests.erase(oldest_id)

	_pending_requests[req_id] = {
		"request_id": req_id,
		"robot_id": robot_id,
		"text": text,
		"source": source,
		"epoch": _active_epoch,
		"started_ms": started_ms,
		"provider_requested": provider_requested,
	}
	request_in_flight = true
	return req_id


func _bump_epoch_and_cancel_inflight() -> void:
	_active_epoch += 1
	_pending_requests.clear()
	_inflight_http_request_id = 0
	_inflight_http_epoch = 0
	_sync_tracking_req_id = 0
	_sync_resolved_result = {}
	request_in_flight = false
	if _http != null and is_instance_valid(_http):
		_http.cancel_request()


func _resolve_robot_id(robot_id: String) -> String:
	var clean := _sanitize_ascii(robot_id, 64)
	if not clean.is_empty():
		return clean
	if not active_robot_id.is_empty():
		return active_robot_id
	return DEFAULT_ROBOT_ID


func _resolve_latency_ms(raw_payload: Dictionary, started_ms: int) -> float:
	if raw_payload.has("latency_ms"):
		var lv: Variant = raw_payload["latency_ms"]
		if typeof(lv) == TYPE_INT or typeof(lv) == TYPE_FLOAT:
			var lf := float(lv)
			if is_finite(lf) and lf >= 0.0 and lf <= 600000.0:
				return lf
	return float(maxi(0, Time.get_ticks_msec() - started_ms))


func _maybe_speak(reply: String) -> void:
	if voice_bridge != null and voice_bridge.tts_enabled:
		voice_bridge.speak(reply)


func _connect_voice_bridge() -> void:
	if voice_bridge == null:
		return
	if not voice_bridge.stt_final_received.is_connected(_on_voice_stt_final):
		voice_bridge.stt_final_received.connect(_on_voice_stt_final)
	if not voice_bridge.settings_changed.is_connected(_on_voice_settings_changed):
		voice_bridge.settings_changed.connect(_on_voice_settings_changed)
	_connected_voice_bridge = voice_bridge
	_last_voice_stt_enabled = voice_bridge.stt_enabled
	_last_voice_tts_enabled = voice_bridge.tts_enabled


func _disconnect_voice_bridge() -> void:
	if _connected_voice_bridge != null and is_instance_valid(_connected_voice_bridge):
		if _connected_voice_bridge.stt_final_received.is_connected(_on_voice_stt_final):
			_connected_voice_bridge.stt_final_received.disconnect(_on_voice_stt_final)
		if _connected_voice_bridge.settings_changed.is_connected(_on_voice_settings_changed):
			_connected_voice_bridge.settings_changed.disconnect(_on_voice_settings_changed)
	_connected_voice_bridge = null


func _on_voice_stt_final(transcript: String) -> void:
	if not auto_submit_stt or voice_bridge == null or not voice_bridge.stt_enabled:
		return
	var clean := transcript.strip_edges()
	if clean.is_empty():
		return
	submit_message(active_robot_id, clean, "stt")


func _on_voice_settings_changed(settings: Dictionary) -> void:
	if _syncing_voice:
		return
	var changed := false
	var transport_changed := false

	var next_mode := str(settings.get("provider_mode", provider_mode)).strip_edges()
	if VoiceBridge.VALID_PROVIDER_MODES.has(next_mode) and next_mode != provider_mode:
		provider_mode = next_mode
		changed = true
		transport_changed = true
		if provider_mode == "browser_webgpu_llm":
			_web_worker_failed = false
			_refresh_web_capabilities()

	var next_model := VoiceBridge.sanitize_llm_model(str(settings.get("llm_model", llm_model)))
	if not next_model.is_empty() and next_model != llm_model:
		llm_model = next_model
		changed = true

	var next_url := str(settings.get("local_endpoint_url", local_endpoint_url)).strip_edges()
	if VoiceBridge.is_loopback_url(next_url) and next_url != local_endpoint_url:
		local_endpoint_url = next_url
		changed = true
		transport_changed = true

	var cur_stt := bool(settings.get("stt_enabled", voice_bridge.stt_enabled if voice_bridge != null else false))
	var cur_tts := bool(settings.get("tts_enabled", voice_bridge.tts_enabled if voice_bridge != null else false))
	if cur_stt != _last_voice_stt_enabled or cur_tts != _last_voice_tts_enabled:
		_last_voice_stt_enabled = cur_stt
		_last_voice_tts_enabled = cur_tts
		changed = true

	if transport_changed:
		_bump_epoch_and_cancel_inflight()
	if changed:
		active_backend_label = _compute_backend_label()
		provider_state_changed.emit(get_state())


func _sync_to_sim_and_voice() -> void:
	if sim != null:
		sim.voice_settings["provider_mode"] = provider_mode
		sim.voice_settings["llm_model"] = llm_model
		sim.voice_settings["local_endpoint_url"] = local_endpoint_url
	if voice_bridge != null and is_instance_valid(voice_bridge):
		var vb_changed := (
			voice_bridge.provider_mode != provider_mode
			or voice_bridge.llm_model != llm_model
			or voice_bridge.local_endpoint_url != local_endpoint_url
		)
		_syncing_voice = true
		voice_bridge.provider_mode = provider_mode
		voice_bridge.llm_model = llm_model
		voice_bridge.local_endpoint_url = local_endpoint_url
		if sim != null:
			voice_bridge.sim = sim
		if vb_changed:
			voice_bridge.settings_changed.emit(voice_bridge.get_settings())
		_syncing_voice = false


func _compute_backend_label() -> String:
	match provider_mode:
		"browser_webgpu_llm":
			if _web_worker_failed:
				return "Offline Fallback (Web AI Unavailable)"
			if worker_started and webgpu_supported:
				return "Browser WebGPU Worker"
			if worker_started:
				return "Browser Local Worker"
			if webgpu_supported:
				return "Browser WebGPU Ready (Worker Idle)"
			if browser_ai_supported:
				return "Browser On-Device AI Ready (Idle)"
			return "Browser AI Ready (Offline Fallback)"
		"local_loopback_llm":
			return "Local Loopback LLM (%s)" % llm_model
		_:
			return "Offline Deterministic"


func _is_web_runtime() -> bool:
	return OS.has_feature("web")


func _is_headless() -> bool:
	return DisplayServer.get_name().to_lower().contains("headless")


func _dispatch_web_llm_intent(
	req_id: int,
	robot_id: String,
	text: String,
	prompt_json: String
) -> bool:
	_refresh_web_capabilities()
	var llm_obj: Variant = _get_web_llm_interface()
	if llm_obj == null:
		return false
	_wire_web_callbacks()
	var dispatched: Variant = llm_obj.routeIntent(req_id, robot_id, text, prompt_json)
	return _js_dispatch_succeeded(dispatched)


static func _sanitize_ascii(raw: String, max_len: int) -> String:
	var out := ""
	var prev_space := false
	var scan_limit := mini(raw.length(), max_len * 4)
	for i in range(scan_limit):
		var code := raw.unicode_at(i)
		if code == 9 or code == 10 or code == 13 or code == 32:
			if not prev_space and not out.is_empty():
				out += " "
				prev_space = true
		elif code > 32 and code <= 126:
			out += char(code)
			prev_space = false
		if out.length() >= max_len:
			break
	return out.strip_edges()


func _js_dispatch_succeeded(ret: Variant) -> bool:
	if ret is bool:
		return bool(ret)
	if ret is Dictionary:
		return bool((ret as Dictionary).get("ok", false))
	if ret is JavaScriptObject:
		var ok_prop: Variant = ret.ok
		if ok_prop is bool:
			return bool(ok_prop)
	return false


func _get_web_llm_interface() -> Variant:
	if not OS.has_feature("web"):
		return null
	var win := JavaScriptBridge.get_interface("window")
	if win == null:
		return null
	return win.__LIVING_SETTLEMENT_LLM__


## Reads browser capability flags and wires JS callbacks WITHOUT calling routeIntent()
## or spawning the Web Worker.
func _refresh_web_capabilities() -> void:
	if not OS.has_feature("web"):
		_web_available = false
		webgpu_supported = false
		browser_ai_supported = false
		return
	var llm_obj: Variant = _get_web_llm_interface()
	_web_available = (llm_obj != null)
	if _web_available:
		webgpu_supported = bool(llm_obj.webgpuSupported)
		browser_ai_supported = bool(llm_obj.browserAiSupported)
		worker_started = bool(llm_obj.workerStarted)
		_wire_web_callbacks()
	else:
		webgpu_supported = false
		browser_ai_supported = false
		worker_started = false


func _wire_web_callbacks() -> void:
	if _js_wired or not OS.has_feature("web"):
		return
	var llm_obj: Variant = _get_web_llm_interface()
	if llm_obj == null:
		return

	var cb_result := JavaScriptBridge.create_callback(_on_js_llm_result)
	var cb_state := JavaScriptBridge.create_callback(_on_js_llm_state)
	var cb_error := JavaScriptBridge.create_callback(_on_js_llm_error)

	# Retain all callback references on self so GDScript GC never frees them.
	_js_callbacks.append(cb_result)
	_js_callbacks.append(cb_state)
	_js_callbacks.append(cb_error)

	llm_obj.setCallbacks(cb_result, cb_state, cb_error)
	_js_wired = true


func _on_js_llm_result(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var raw := str(js_args[0]).strip_edges()
	if not raw.is_empty():
		var parser := JSON.new()
		if parser.parse(raw) == OK and parser.data is Dictionary:
			var d: Dictionary = parser.data
			var req_id := _parse_positive_request_id(d.get("request_id", 0))
			if req_id > 0:
				ingest_provider_response(req_id, d)
				return
	if js_args.size() > 1:
		var fallback_req_id := _parse_positive_request_id(js_args[1])
		if fallback_req_id > 0:
			_resolve_pending_with_fallback(fallback_req_id, "web_llm_malformed_result")


static func _parse_positive_request_id(raw_id: Variant) -> int:
	if typeof(raw_id) != TYPE_INT and typeof(raw_id) != TYPE_FLOAT:
		return 0
	var fid := float(raw_id)
	if not is_finite(fid) or fid < 1.0 or fid > 2147483647.0:
		return 0
	if absf(fid - round(fid)) > 1e-4:
		return 0
	return int(round(fid))


func _on_js_llm_state(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var first := str(js_args[0]).strip_edges()
	var parser := JSON.new()
	if first.begins_with("{") and parser.parse(first) == OK and parser.data is Dictionary:
		var d: Dictionary = parser.data
		if d.has("webgpu_supported"):
			webgpu_supported = bool(d["webgpu_supported"])
		elif d.has("webgpuSupported"):
			webgpu_supported = bool(d["webgpuSupported"])
		if d.has("browser_ai_supported"):
			browser_ai_supported = bool(d["browser_ai_supported"])
		elif d.has("browserAiSupported"):
			browser_ai_supported = bool(d["browserAiSupported"])
		if d.has("worker_started"):
			worker_started = bool(d["worker_started"])
		elif d.has("workerStarted"):
			worker_started = bool(d["workerStarted"])
		var lbl_raw := str(d.get("backend_label", d.get("backendLabel", "")))
		var clean_lbl := _sanitize_ascii(lbl_raw, 80)
		if not clean_lbl.is_empty():
			active_backend_label = clean_lbl
		else:
			active_backend_label = _compute_backend_label()
	else:
		var clean_lbl := _sanitize_ascii(first, 80)
		if not clean_lbl.is_empty():
			active_backend_label = clean_lbl
		if js_args.size() > 1 and typeof(js_args[1]) == TYPE_BOOL:
			webgpu_supported = bool(js_args[1])
		if js_args.size() > 2 and typeof(js_args[2]) == TYPE_BOOL:
			worker_started = bool(js_args[2])
	provider_state_changed.emit(get_state())


func _on_js_llm_error(js_args: Array) -> void:
	_web_worker_failed = true
	worker_started = false
	var err_text := _sanitize_ascii(str(js_args[0]) if js_args.size() > 0 else "web_llm_worker_error", 80)
	if err_text.is_empty():
		err_text = "web_llm_worker_error"

	var web_pending_ids: Array[int] = []
	for k in _pending_requests.keys():
		var entry: Dictionary = _pending_requests[k]
		if str(entry.get("provider_requested", "")) == "browser_webgpu_llm":
			web_pending_ids.append(int(k))
	web_pending_ids.sort()

	for req_id in web_pending_ids:
		_resolve_pending_with_fallback(req_id, err_text)

	active_backend_label = _compute_backend_label()
	provider_state_changed.emit(get_state())


func _dispatch_loopback_http(req_id: int, full_url: String, body_dict: Dictionary) -> bool:
	if OS.has_feature("web") or _is_headless() or not is_inside_tree():
		return false
	if not VoiceBridge.is_loopback_url(full_url):
		return false
	if _http == null or not is_instance_valid(_http):
		_http = HTTPRequest.new()
		_http.name = "LoopbackLLMHTTPRequest"
		_http.timeout = HTTP_TIMEOUT_S
		_http.body_size_limit = MAX_HTTP_BODY_BYTES
		add_child(_http)
		_http.request_completed.connect(_on_http_request_completed)

	var headers := PackedStringArray(["Content-Type: application/json"])
	var payload := JSON.stringify(body_dict)
	var err := _http.request(full_url, headers, HTTPClient.METHOD_POST, payload)
	if err == OK:
		_inflight_http_request_id = req_id
		_inflight_http_epoch = _active_epoch
		return true
	return false


func _on_http_request_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray
) -> void:
	var completed_req_id := _inflight_http_request_id
	var completed_epoch := _inflight_http_epoch
	_inflight_http_request_id = 0
	_inflight_http_epoch = 0
	if completed_req_id == 0:
		return

	if completed_epoch != _active_epoch:
		_pending_requests.erase(completed_req_id)
		request_in_flight = not _pending_requests.is_empty()
		return

	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_resolve_pending_with_fallback(
			completed_req_id,
			"loopback_http_error_%d_%d" % [result, response_code]
		)
		return

	var raw_text := body.get_string_from_utf8()
	var parsed := extract_intent_from_http_response(raw_text)
	if not bool(parsed.get("ok", false)):
		_resolve_pending_with_fallback(
			completed_req_id,
			str(parsed.get("error", "loopback_invalid_response"))
		)
		return

	ingest_provider_response(completed_req_id, parsed["payload"] as Dictionary)
