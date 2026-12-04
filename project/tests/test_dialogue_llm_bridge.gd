extends RefCounted


class _MockWebDialogueBridge extends DialogueBridge:
	var mock_mode: String = "sync_error" # "sync_error" | "sync_result" | "async"
	var last_prompt_json: String = ""
	var dispatch_count: int = 0

	func _is_web_runtime() -> bool:
		return true

	func _dispatch_web_llm_intent(
		req_id: int,
		_robot_id: String,
		_text: String,
		prompt_json: String
	) -> bool:
		dispatch_count += 1
		last_prompt_json = prompt_json
		if mock_mode == "sync_error":
			_on_js_llm_error(["worker_init_failed"])
			return false
		if mock_mode == "sync_result":
			_on_js_llm_result([JSON.stringify({
				"request_id": req_id,
				"tool_called": "follow_player",
				"tool_args": {},
				"latency_ms": 4.2,
				"webgpu_active": true,
				"backend_label": "Browser WebGPU Worker",
			})])
			return true
		return true


class _MockLoopbackDialogueBridge extends DialogueBridge:
	var dispatched_ids: Array[int] = []

	func _is_web_runtime() -> bool:
		return false

	func _is_headless() -> bool:
		return false

	func _dispatch_loopback_http(req_id: int, _full_url: String, _body_dict: Dictionary) -> bool:
		dispatched_ids.append(req_id)
		_inflight_http_request_id = req_id
		_inflight_http_epoch = _active_epoch
		return true


func run(t: TestHarness) -> void:
	_test_boot_defaults_and_lazy_worker_invariant(t)
	_test_loopback_security_and_provider_mode_switching(t)
	_test_headless_graceful_fallback_for_webgpu_and_loopback(t)
	_test_ingest_provider_response_valid_invalid_and_stale_guards(t)
	_test_http_response_parser_and_request_builder(t)
	_test_full_stt_dialogue_tool_tts_chain_and_keyboard_only_silence(t)
	_test_review_fix_reentrancy_fifo_auto_stt_and_minors(t)


func _assert_ascii_only(t: TestHarness, text: String, label: String) -> void:
	for i in range(text.length()):
		var code := text.unicode_at(i)
		if code < 32 or code > 126:
			t.fail("non-ASCII character (code %d) in %s: %s" % [code, label, text])
			return
	t.assert_true(not text.is_empty(), "%s is non-empty ASCII" % label)


func _test_boot_defaults_and_lazy_worker_invariant(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var vb := VoiceBridge.new()
	var db := DialogueBridge.new()
	if t.tree != null:
		t.tree.root.add_child(vb)
		t.tree.root.add_child(db)

	vb.setup(sim)
	db.setup(sim, vb)

	# Review Focus #1: Keyboard-Only default & strict lazy worker invariant at boot
	t.assert_eq(db.provider_mode, "offline_deterministic", "DialogueBridge boots in offline_deterministic")
	t.assert_eq(db.llm_model, "local-instruct", "DialogueBridge defaults llm_model to local-instruct")
	t.assert_eq(db.local_endpoint_url, "http://127.0.0.1:11434", "DialogueBridge defaults to loopback URL")
	t.assert_false(db.worker_started, "DialogueBridge worker_started == false at boot")
	t.assert_false(db.request_in_flight, "DialogueBridge request_in_flight == false at boot")
	t.assert_eq(db.total_requests, 0, "DialogueBridge total_requests == 0 at boot")
	t.assert_eq(db.fallback_count, 0, "DialogueBridge fallback_count == 0 at boot")
	t.assert_false(vb.stt_enabled, "VoiceBridge stt_enabled == false at boot")
	t.assert_false(vb.tts_enabled, "VoiceBridge tts_enabled == false at boot")
	t.assert_eq(vb.llm_model, "local-instruct", "VoiceBridge defaults llm_model to local-instruct")
	_assert_ascii_only(t, db.active_backend_label, "active_backend_label")

	var st := db.get_state()
	t.assert_eq(str(st.get("provider_mode", "")), "offline_deterministic", "get_state reports offline_deterministic")
	t.assert_eq(str(st.get("llm_model", "")), "local-instruct", "get_state reports llm_model")
	t.assert_false(bool(st.get("worker_started", true)), "get_state reports worker_started == false")
	t.assert_eq(int(st.get("fallback_count", -1)), 0, "get_state reports fallback_count == 0")

	# Model setting validation, ASCII sanitization & 80-char cap
	var m_ok := db.set_llm_model("  gemma-3-1b-webgpu  ")
	t.assert_true(bool(m_ok.get("ok", false)), "valid llm_model accepted")
	t.assert_eq(db.llm_model, "gemma-3-1b-webgpu", "llm_model trimmed and stored")
	t.assert_eq(vb.llm_model, "gemma-3-1b-webgpu", "VoiceBridge synced llm_model")
	t.assert_eq(str(sim.voice_settings.get("llm_model", "")), "gemma-3-1b-webgpu", "sim.voice_settings synced llm_model")

	var m_bad := db.set_llm_model("   \n\t  ")
	t.assert_false(bool(m_bad.get("ok", true)), "blank llm_model rejected")
	t.assert_eq(db.llm_model, "gemma-3-1b-webgpu", "llm_model unchanged on blank rejection")

	var long_name := "a".repeat(120)
	var m_long := db.set_llm_model(long_name)
	t.assert_true(bool(m_long.get("ok", false)), "long ASCII llm_model sanitized and accepted")
	t.assert_eq(db.llm_model.length(), 80, "llm_model capped to <= 80 chars")

	# sync_from_sim restores saved settings without starting worker
	sim.voice_settings["provider_mode"] = "browser_webgpu_llm"
	sim.voice_settings["llm_model"] = "qwen-2.5-0.5b"
	db.sync_from_sim()
	t.assert_eq(db.provider_mode, "browser_webgpu_llm", "sync_from_sim restores browser_webgpu_llm")
	t.assert_eq(db.llm_model, "qwen-2.5-0.5b", "sync_from_sim restores llm_model")
	t.assert_false(db.worker_started, "sync_from_sim never starts worker")

	# Cleanup
	if db.get_parent() != null:
		db.get_parent().remove_child(db)
	if vb.get_parent() != null:
		vb.get_parent().remove_child(vb)
	db.free()
	vb.free()


func _test_loopback_security_and_provider_mode_switching(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var vb := VoiceBridge.new()
	var db := DialogueBridge.new()
	vb.setup(sim)
	db.setup(sim, vb)

	# Review Focus #2: Strict loopback enforcement including ? and # rejection
	for bad_url in [
		"",
		"https://evil.example.com",
		"https://evil.example.com/v1/chat/completions",
		"http://127.0.0.1:11434?q=1",
		"http://127.0.0.1:11434#frag",
		"http://localhost:8080/v1?mode=fast",
		"http://127.0.0.1@evil.com:11434",
		"http://localhost.evil.com:11434",
		"http://0.0.0.0:11434",
		"http://192.168.1.50:11434",
		"ftp://127.0.0.1:21",
	]:
		t.assert_false(VoiceBridge.is_loopback_url(bad_url), "VoiceBridge.is_loopback_url rejects: %s" % bad_url)
		var rej := db.set_local_endpoint_url(bad_url)
		t.assert_false(bool(rej.get("ok", true)), "DialogueBridge.set_local_endpoint_url rejects: %s" % bad_url)
		t.assert_eq(str(rej.get("reason", "")), "loopback_only_enforced", "reason == loopback_only_enforced for: %s" % bad_url)
		t.assert_eq(db.local_endpoint_url, "http://127.0.0.1:11434", "local_endpoint_url unchanged after rejection")

	for good_url in [
		"http://127.0.0.1:11434",
		"http://127.0.0.1:8080/v1",
		"http://localhost:11434/api/chat",
		"http://[::1]:11434",
	]:
		t.assert_true(VoiceBridge.is_loopback_url(good_url), "VoiceBridge.is_loopback_url accepts: %s" % good_url)
		var acc := db.set_local_endpoint_url(good_url)
		t.assert_true(bool(acc.get("ok", false)), "DialogueBridge.set_local_endpoint_url accepts: %s" % good_url)
		t.assert_eq(db.local_endpoint_url, good_url, "local_endpoint_url updated to: %s" % good_url)
		t.assert_eq(str(sim.voice_settings.get("local_endpoint_url", "")), good_url, "sim.voice_settings synced URL")

	# Provider mode switching validation
	var bad_mode := db.set_provider_mode("cloud_remote_api")
	t.assert_false(bool(bad_mode.get("ok", true)), "unknown provider mode rejected")
	t.assert_eq(str(bad_mode.get("reason", "")), "invalid_provider_mode", "reason == invalid_provider_mode")

	var web_mode := db.set_provider_mode("browser_webgpu_llm")
	t.assert_true(bool(web_mode.get("ok", false)), "browser_webgpu_llm mode accepted")
	t.assert_eq(db.provider_mode, "browser_webgpu_llm", "DialogueBridge provider_mode updated")
	t.assert_eq(vb.provider_mode, "browser_webgpu_llm", "VoiceBridge provider_mode synced")
	t.assert_false(db.worker_started, "switching to browser_webgpu_llm does NOT eagerly spawn worker")

	var loop_mode := db.set_provider_mode("local_loopback_llm")
	t.assert_true(bool(loop_mode.get("ok", false)), "local_loopback_llm mode accepted")
	t.assert_eq(db.provider_mode, "local_loopback_llm", "DialogueBridge provider_mode == local_loopback_llm")

	var back_off := db.set_provider_mode("offline_deterministic")
	t.assert_true(bool(back_off.get("ok", false)), "offline_deterministic mode accepted")
	t.assert_eq(db.provider_mode, "offline_deterministic", "DialogueBridge restored offline_deterministic")

	db.free()
	vb.free()


func _test_headless_graceful_fallback_for_webgpu_and_loopback(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.set_biome_scenario("lunar_south_pole")
	var vb := VoiceBridge.new()
	var db := DialogueBridge.new()
	vb.setup(sim)
	db.setup(sim, vb)

	var received: Array[Dictionary] = []
	db.response_ready.connect(func(rid: String, res: Dictionary) -> void:
		received.append({"robot_id": rid, "result": res})
	)

	# 1. browser_webgpu_llm in headless desktop falls back gracefully to offline_deterministic
	db.set_provider_mode("browser_webgpu_llm")
	var res_web := db.submit_message("atlas-01", "Check O2 closure and fission reactor status", "keyboard")
	t.assert_true(bool(res_web.get("ok", false)), "headless browser_webgpu_llm returns ok via fallback")
	t.assert_false(bool(res_web.get("async_pending", true)), "headless fallback resolves synchronously")
	t.assert_false(db.worker_started, "headless fallback never sets worker_started")
	t.assert_eq(str(res_web.get("tool_called", "")), "report_lab_metrics", "fallback executes real report_lab_metrics tool")
	t.assert_eq(str((res_web.get("tool_args", {}) as Dictionary).get("lab", "")), "eclss", "fallback targets eclss lab")
	t.assert_true(bool(res_web.get("fallback_used", false)), "fallback_used == true on headless webgpu fallback")
	t.assert_eq(str(res_web.get("provider_used", "")), "offline_deterministic_fallback", "provider_used tagged offline_deterministic_fallback")
	t.assert_eq(db.fallback_count, 1, "fallback_count incremented to 1")
	t.assert_eq(db.total_requests, 1, "total_requests == 1")
	t.assert_eq(received.size(), 1, "response_ready emitted once")
	t.assert_eq(vb.tts_spoken_count, 0, "TTS remains silent when tts_enabled == false")

	# 2. local_loopback_llm in headless desktop falls back gracefully while executing real tools
	db.set_provider_mode("local_loopback_llm")
	var res_loop := db.submit_message("atlas-01", "follow me", "keyboard")
	t.assert_true(bool(res_loop.get("ok", false)), "headless local_loopback_llm returns ok via fallback")
	t.assert_false(bool(res_loop.get("async_pending", true)), "headless loopback fallback resolves synchronously")
	t.assert_eq(str(res_loop.get("tool_called", "")), "follow_player", "loopback fallback executes real follow_player tool")
	t.assert_eq(str(sim.robots.robots["atlas-01"]["current_task"]), "follow_player", "robot actually switched to follow_player")
	t.assert_eq(db.fallback_count, 2, "fallback_count incremented to 2")
	t.assert_eq(db.total_requests, 2, "total_requests == 2")
	t.assert_eq(received.size(), 2, "response_ready emitted twice")
	t.assert_eq(vb.tts_spoken_count, 0, "TTS still silent when tts_enabled == false")

	db.free()
	vb.free()


func _test_ingest_provider_response_valid_invalid_and_stale_guards(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.set_biome_scenario("lunar_south_pole")
	var vb := VoiceBridge.new()
	var db := DialogueBridge.new()
	vb.setup(sim)
	db.setup(sim, vb)

	var events: Array[Dictionary] = []
	db.response_ready.connect(func(rid: String, res: Dictionary) -> void:
		events.append({"robot_id": rid, "result": res})
	)

	# 1. Valid tool call: follow_player (TTS disabled -> silent)
	var req1 := db.begin_external_request("atlas-01", "come with me", "keyboard", "browser_webgpu_llm")
	t.assert_true(req1 > 0, "begin_external_request allocates positive request_id")
	t.assert_true(db.request_in_flight, "request_in_flight == true while pending")

	var out1 := db.ingest_provider_response(req1, {
		"tool_called": "follow_player",
		"tool_args": {},
		"latency_ms": 14.5,
		"backend_label": "Browser WebGPU Worker",
		"webgpu_active": true,
	})
	t.assert_true(bool(out1.get("ok", false)), "valid follow_player intent ingested cleanly")
	t.assert_false(bool(out1.get("fallback_used", true)), "valid intent does not trigger fallback")
	t.assert_eq(str(out1.get("tool_called", "")), "follow_player", "executed follow_player")
	t.assert_eq(str(out1.get("provider_used", "")), "browser_webgpu_llm", "provider_used preserved")
	t.assert_eq(str(sim.robots.robots["atlas-01"]["current_task"]), "follow_player", "authoritative GDScript tool executed on fleet")
	t.assert_false(db.request_in_flight, "request_in_flight cleared after ingest")
	t.assert_near(db.last_latency_ms, 14.5, 1e-3, "last_latency_ms recorded")
	t.assert_eq(vb.tts_spoken_count, 0, "TTS NEVER speaks when tts_enabled == false")
	t.assert_eq(events.size(), 1, "response_ready emitted for valid ingest")

	# 2. Replay of consumed request_id is rejected cleanly (stale request_id guard)
	var replay := db.ingest_provider_response(req1, {"tool_called": "stay_here", "tool_args": {}})
	t.assert_false(bool(replay.get("ok", true)), "replayed request_id rejected")
	t.assert_true(bool(replay.get("ignored", false)), "replayed request_id marked ignored")
	t.assert_eq(str(sim.robots.robots["atlas-01"]["current_task"]), "follow_player", "stale replay never mutates robot state")
	t.assert_eq(events.size(), 1, "stale replay emits no response_ready")

	# Unknown request_id also rejected cleanly
	var bogus := db.ingest_provider_response(999999, {"tool_called": "stay_here", "tool_args": {}})
	t.assert_false(bool(bogus.get("ok", true)), "unknown request_id rejected")
	t.assert_true(bool(bogus.get("ignored", false)), "unknown request_id marked ignored")

	# 3. Valid report_lab_metrics with {"lab": "eclss"} + TTS enabled
	vb.set_tts_enabled(true)
	var req2 := db.begin_external_request("atlas-01", "check lunar oxygen", "keyboard", "local_loopback_llm")
	var out2 := db.ingest_provider_response(req2, {
		"tool_called": "report_lab_metrics",
		"tool_args": {"lab": "eclss"},
		"reply_override": "Atlas-01 Lunar ECLSS nominal.",
	})
	t.assert_true(bool(out2.get("ok", false)), "valid report_lab_metrics eclss ingested")
	t.assert_eq(str(out2.get("tool_called", "")), "report_lab_metrics", "tool_called == report_lab_metrics")
	t.assert_eq(str((out2.get("tool_result", {}) as Dictionary).get("biome_id", "")), "lunar_south_pole", "authoritative ECLSS tool_result populated")
	t.assert_eq(str(out2.get("reply", "")), "Atlas-01 Lunar ECLSS nominal.", "sanitized reply_override applied")
	t.assert_eq(vb.tts_spoken_count, 1, "TTS speaks when tts_enabled == true")
	t.assert_eq(vb.last_tts_spoken_text, "Atlas-01 Lunar ECLSS nominal.", "TTS spoke exact response text")

	# 4. Hallucinated / invalid tool name triggers deterministic fallback cleanly
	vb.set_tts_enabled(false)
	var pre_fb := db.fallback_count
	var req3 := db.begin_external_request("atlas-01", "stay here", "keyboard", "browser_webgpu_llm")
	var out3 := db.ingest_provider_response(req3, {
		"tool_called": "launch_orbital_laser",
		"tool_args": {"power": 9000},
	})
	t.assert_true(bool(out3.get("ok", false)), "hallucinated tool resolves cleanly via deterministic fallback")
	t.assert_true(bool(out3.get("fallback_used", false)), "fallback_used == true on hallucinated tool")
	t.assert_eq(str(out3.get("provider_used", "")), "offline_deterministic_fallback", "provider_used == offline_deterministic_fallback")
	t.assert_eq(str(out3.get("tool_called", "")), "stay_here", "deterministic fallback ran safe parsed tool stay_here")
	t.assert_eq(str(sim.robots.robots["atlas-01"]["current_task"]), "idle", "stay_here executed safely")
	t.assert_eq(db.fallback_count, pre_fb + 1, "fallback_count incremented on hallucinated tool")
	t.assert_eq(vb.tts_spoken_count, 1, "TTS stayed silent because tts_enabled == false")

	# 5. Nested invalid tool_args triggers deterministic fallback cleanly
	var req4 := db.begin_external_request("atlas-01", "recharge", "keyboard", "local_loopback_llm")
	var out4 := db.ingest_provider_response(req4, {
		"tool_called": "recharge",
		"tool_args": {"nested": {"bad": true}},
	})
	t.assert_true(bool(out4.get("fallback_used", false)), "nested tool_args triggers fallback")
	t.assert_eq(str(out4.get("tool_called", "")), "recharge", "deterministic fallback ran recharge")
	t.assert_eq(db.fallback_count, pre_fb + 2, "fallback_count incremented on invalid tool_args")

	# 6. Epoch invalidation via sync_from_sim() cancels stale pending requests
	var req_stale := db.begin_external_request("atlas-01", "follow me", "keyboard", "local_loopback_llm")
	t.assert_true(db.request_in_flight, "request_in_flight true before sync_from_sim")
	db.sync_from_sim()
	t.assert_false(db.request_in_flight, "sync_from_sim clears in-flight pending requests")
	var stale_res := db.ingest_provider_response(req_stale, {"tool_called": "follow_player", "tool_args": {}})
	t.assert_false(bool(stale_res.get("ok", true)), "epoch-invalidated request rejected")
	t.assert_true(bool(stale_res.get("ignored", false)), "epoch-invalidated request marked ignored")

	db.free()
	vb.free()


func _test_http_response_parser_and_request_builder(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var prompt_payload := DialogueRouter.build_llm_tool_prompt("atlas-01", "follow me", {"sim": sim})

	# Ollama default port 11434 -> /api/chat
	var ollama_req := DialogueBridge.build_loopback_chat_request("http://127.0.0.1:11434", "llama3.2", prompt_payload)
	t.assert_true(bool(ollama_req.get("ok", false)), "Ollama loopback request built")
	t.assert_eq(str(ollama_req.get("url", "")), "http://127.0.0.1:11434/api/chat", "port 11434 defaults to /api/chat")
	t.assert_eq(str(ollama_req.get("format", "")), "ollama", "port 11434 uses ollama payload format")

	# OpenAI custom loopback port -> /v1/chat/completions
	var openai_req := DialogueBridge.build_loopback_chat_request("http://127.0.0.1:8080", "local-instruct", prompt_payload)
	t.assert_true(bool(openai_req.get("ok", false)), "OpenAI loopback request built")
	t.assert_eq(str(openai_req.get("url", "")), "http://127.0.0.1:8080/v1/chat/completions", "non-11434 defaults to /v1/chat/completions")
	t.assert_eq(str(openai_req.get("format", "")), "openai", "non-11434 uses openai payload format")

	# Non-loopback refused at request builder layer as defense-in-depth
	var evil_req := DialogueBridge.build_loopback_chat_request("https://evil.example.com", "gpt", prompt_payload)
	t.assert_false(bool(evil_req.get("ok", true)), "request builder refuses non-loopback URL")

	# Parse OpenAI choices[0].message.content (including markdown fenced JSON)
	var openai_body := JSON.stringify({
		"choices": [{
			"message": {
				"role": "assistant",
				"content": "```json\n{\"tool_called\": \"follow_player\", \"tool_args\": {}}\n```",
			}
		}]
	})
	var p_oai := DialogueBridge.extract_intent_from_http_response(openai_body)
	t.assert_true(bool(p_oai.get("ok", false)), "parses fenced OpenAI chat completion JSON")
	t.assert_eq(str((p_oai.get("payload", {}) as Dictionary).get("tool_called", "")), "follow_player", "extracted follow_player from OpenAI body")

	# Parse Ollama message.content
	var ollama_body := JSON.stringify({
		"message": {
			"role": "assistant",
			"content": "{\"tool_called\": \"report_lab_metrics\", \"tool_args\": {\"lab\": \"eclss\"}}",
		},
		"done": true,
	})
	var p_oll := DialogueBridge.extract_intent_from_http_response(ollama_body)
	t.assert_true(bool(p_oll.get("ok", false)), "parses Ollama /api/chat JSON")
	t.assert_eq(str(((p_oll.get("payload", {}) as Dictionary).get("tool_args", {}) as Dictionary).get("lab", "")), "eclss", "extracted eclss from Ollama body")

	# Reject malformed JSON
	var p_bad := DialogueBridge.extract_intent_from_http_response("not json at all")
	t.assert_false(bool(p_bad.get("ok", true)), "rejects non-JSON HTTP response")


func _test_full_stt_dialogue_tool_tts_chain_and_keyboard_only_silence(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.set_biome_scenario("martian_lava_tube")
	var vb := VoiceBridge.new()
	var db := DialogueBridge.new()
	vb.setup(sim)
	db.setup(sim, vb)
	db.set_active_robot("atlas-01")

	var responses: Array[Dictionary] = []
	db.response_ready.connect(func(rid: String, res: Dictionary) -> void:
		responses.append({"robot_id": rid, "result": res})
	)

	# 1. Keyboard-Only default (stt_enabled == false, tts_enabled == false): STT ignored, keyboard works silently
	t.assert_false(vb.simulate_stt_transcript("follow me", true), "STT transcript ignored when stt_enabled == false")
	t.assert_eq(responses.size(), 0, "no response fired when STT disabled")
	t.assert_eq(vb.tts_spoken_count, 0, "TTS silent in Keyboard-Only mode")

	var kb_res := db.submit_message("atlas-01", "Check Mars O2 closure and fission status", "keyboard")
	t.assert_true(bool(kb_res.get("ok", false)), "keyboard submission succeeds in Keyboard-Only mode")
	t.assert_eq(str(kb_res.get("tool_called", "")), "report_lab_metrics", "keyboard routed to report_lab_metrics")
	t.assert_eq(str((kb_res.get("tool_args", {}) as Dictionary).get("lab", "")), "eclss", "keyboard targeted eclss")
	t.assert_eq(responses.size(), 1, "response_ready fired for keyboard input")
	t.assert_eq(vb.tts_spoken_count, 0, "TTS remains silent in Keyboard-Only mode after keyboard submit")

	# 2. Full STT -> DialogueBridge -> Tool -> TTS pipeline when explicitly enabled
	vb.set_stt_enabled(true)
	vb.set_tts_enabled(true)
	t.assert_true(vb.simulate_stt_transcript("follow me", true), "simulated STT accepted when stt_enabled == true")
	t.assert_eq(responses.size(), 2, "STT triggered DialogueBridge.response_ready")
	var stt_out: Dictionary = responses[1]["result"]
	t.assert_eq(str(responses[1]["robot_id"]), "atlas-01", "STT routed to active_robot_id atlas-01")
	t.assert_eq(str(stt_out.get("source", "")), "stt", "result tagged with source == stt")
	t.assert_eq(str(stt_out.get("tool_called", "")), "follow_player", "STT executed follow_player")
	t.assert_eq(str(sim.robots.robots["atlas-01"]["current_task"]), "follow_player", "robot task updated via STT chain")
	t.assert_eq(vb.tts_spoken_count, 1, "TTS spoke robot reply in full STT->Tool->TTS chain")
	t.assert_eq(vb.last_tts_spoken_text, str(stt_out.get("reply", "")), "TTS spoke exact live reply")

	# 3. Second STT query for ECLSS metrics speaks updated live telemetry
	t.assert_true(vb.simulate_stt_transcript("report eclss status", true), "second STT transcript accepted")
	t.assert_eq(responses.size(), 3, "second STT triggered response_ready")
	var eclss_out: Dictionary = responses[2]["result"]
	t.assert_eq(str((eclss_out.get("tool_args", {}) as Dictionary).get("lab", "")), "eclss", "second STT targeted eclss")
	t.assert_contains(str(eclss_out.get("reply", "")), "Martian Subsurface Lava Tube", "live Mars biome telemetry spoken")
	t.assert_eq(vb.tts_spoken_count, 2, "TTS spoken count == 2")

	# 4. Returning to Keyboard-Only preset mutes STT and TTS immediately
	vb.set_keyboard_only_mode()
	t.assert_false(vb.simulate_stt_transcript("stay here", true), "STT ignored again after Keyboard-Only preset")
	db.submit_message("atlas-01", "stay here", "keyboard")
	t.assert_eq(vb.tts_spoken_count, 2, "TTS stays muted after Keyboard-Only preset")

	# 5. Direct Web callback seams (_on_js_llm_state, _on_js_llm_result, _on_js_llm_error)
	db.set_provider_mode("browser_webgpu_llm")
	db._on_js_llm_state([JSON.stringify({
		"workerStarted": true,
		"webgpuSupported": true,
		"browserAiSupported": false,
		"backendLabel": "Browser WebGPU Worker",
	})])
	t.assert_true(db.worker_started, "_on_js_llm_state updates worker_started")
	t.assert_true(db.webgpu_supported, "_on_js_llm_state updates webgpu_supported")
	t.assert_eq(db.active_backend_label, "Browser WebGPU Worker", "_on_js_llm_state updates backend label")

	var js_req := db.begin_external_request("atlas-01", "follow me", "keyboard", "browser_webgpu_llm")
	db._on_js_llm_result([JSON.stringify({
		"request_id": js_req,
		"tool_called": "follow_player",
		"tool_args": {},
		"latency_ms": 9.2,
		"webgpu_active": true,
	})])
	t.assert_eq(str(sim.robots.robots["atlas-01"]["current_task"]), "follow_player", "_on_js_llm_result executes valid tool")

	# Worker error latches failure and resolves pending browser request via deterministic fallback
	var pre_err_fb := db.fallback_count
	var err_req := db.begin_external_request("atlas-01", "stay here", "keyboard", "browser_webgpu_llm")
	t.assert_true(err_req > 0, "error fallback test allocated pending request_id")
	db._on_js_llm_error(["webgpu_device_lost"])
	t.assert_false(db.worker_started, "_on_js_llm_error clears worker_started")
	t.assert_true(bool(db.get_state().get("web_worker_failed", false)), "_on_js_llm_error latches web_worker_failed")
	t.assert_eq(db.fallback_count, pre_err_fb + 1, "_on_js_llm_error resolves pending request via fallback")
	t.assert_eq(str(sim.robots.robots["atlas-01"]["current_task"]), "idle", "_on_js_llm_error fallback executed stay_here")
	t.assert_false(db.request_in_flight, "_on_js_llm_error clears request_in_flight")
	t.assert_eq(vb.tts_spoken_count, 2, "TTS stayed silent during error fallback because tts_enabled == false")

	db.free()
	vb.free()


func _test_review_fix_reentrancy_fifo_auto_stt_and_minors(t: TestHarness) -> void:
	# 1. Important #1 + Minor #3: Synchronous JS _onError inside routeIntent() must NOT double-execute
	var sim_web := SettlementSim.new()
	var vb_web := VoiceBridge.new()
	var mweb := _MockWebDialogueBridge.new()
	vb_web.setup(sim_web)
	mweb.setup(sim_web, vb_web)
	mweb.set_llm_model("gemma-3-1b-webgpu")
	mweb.set_provider_mode("browser_webgpu_llm")

	var web_events: Array[Dictionary] = []
	mweb.response_ready.connect(func(rid: String, res: Dictionary) -> void:
		web_events.append({"robot_id": rid, "result": res})
	)

	mweb.mock_mode = "sync_error"
	var err_out := mweb.submit_message("atlas-01", "follow me", "keyboard")
	t.assert_true(bool(err_out.get("ok", false)), "sync JS error resolves cleanly")
	t.assert_false(bool(err_out.get("async_pending", true)), "sync JS error returns async_pending == false")
	t.assert_true(bool(err_out.get("fallback_used", false)), "sync JS error uses deterministic fallback")
	t.assert_eq(str(err_out.get("user_text", "")), "follow me", "sync JS error preserves user_text")
	t.assert_eq(mweb.fallback_count, 1, "sync JS error increments fallback_count exactly ONCE (no double execution)")
	t.assert_eq(web_events.size(), 1, "sync JS error emits response_ready exactly ONCE")
	t.assert_false(mweb.request_in_flight, "request_in_flight == false after sync JS error")
	t.assert_contains(mweb.last_prompt_json, "\"llm_model\":\"gemma-3-1b-webgpu\"", "WebGPU prompt JSON includes llm_model")

	# Synchronous JS _onResult inside routeIntent() also avoids double-execution & clears request_in_flight
	mweb.set_provider_mode("browser_webgpu_llm")
	mweb.mock_mode = "sync_result"
	var res_out := mweb.submit_message("atlas-01", "follow me", "keyboard")
	t.assert_true(bool(res_out.get("ok", false)), "sync JS result resolves cleanly")
	t.assert_false(bool(res_out.get("async_pending", true)), "sync JS result returns async_pending == false")
	t.assert_false(bool(res_out.get("fallback_used", true)), "sync JS result does not fall back")
	t.assert_eq(str(res_out.get("tool_called", "")), "follow_player", "sync JS result executes follow_player")
	t.assert_eq(str(res_out.get("user_text", "")), "follow me", "sync JS result includes user_text")
	t.assert_eq(mweb.fallback_count, 1, "sync JS result does not increment fallback_count")
	t.assert_eq(web_events.size(), 2, "sync JS result emits response_ready exactly ONCE")
	t.assert_false(mweb.request_in_flight, "request_in_flight == false after sync JS result")

	# Minor #1: Empty JS result payload with fallback request_id in js_args[1] resolves cleanly
	var empty_req := mweb.begin_external_request("atlas-01", "stay here", "keyboard", "browser_webgpu_llm")
	t.assert_true(mweb.request_in_flight, "request_in_flight true before empty JS result")
	mweb._on_js_llm_result(["", empty_req])
	t.assert_false(mweb.request_in_flight, "empty JS result with js_args[1] clears request_in_flight")
	t.assert_eq(mweb.fallback_count, 2, "empty JS result increments fallback_count")
	t.assert_eq(str(sim_web.robots.robots["atlas-01"]["current_task"]), "idle", "empty JS result fallback executed stay_here")

	mweb.free()
	vb_web.free()

	# 2. Important #3 + Minor #2: Concurrent local_loopback_llm HTTP requests preserve FIFO order
	var sim_loop := SettlementSim.new()
	var vb_loop := VoiceBridge.new()
	var mloop := _MockLoopbackDialogueBridge.new()
	if t.tree != null:
		t.tree.root.add_child(vb_loop)
		t.tree.root.add_child(mloop)
	vb_loop.setup(sim_loop)
	mloop.setup(sim_loop, vb_loop)
	mloop.set_provider_mode("local_loopback_llm")

	var loop_events: Array[Dictionary] = []
	mloop.response_ready.connect(func(rid: String, res: Dictionary) -> void:
		loop_events.append({"robot_id": rid, "result": res})
	)

	var sub1 := mloop.submit_message("atlas-01", "follow me", "keyboard")
	t.assert_true(bool(sub1.get("async_pending", false)), "first loopback HTTP request is async_pending")
	var req_id_1 := int(sub1.get("request_id", 0))
	t.assert_true(req_id_1 > 0, "first loopback request allocated request_id")
	t.assert_true(mloop.request_in_flight, "request_in_flight == true during first HTTP request")

	# Second message supersedes first in FIFO order before dispatching second HTTP request
	var sub2 := mloop.submit_message("atlas-01", "stay here", "keyboard")
	t.assert_true(bool(sub2.get("async_pending", false)), "second loopback HTTP request is async_pending")
	var req_id_2 := int(sub2.get("request_id", 0))
	t.assert_true(req_id_2 > req_id_1, "second request allocated newer request_id")
	t.assert_eq(loop_events.size(), 1, "superseded first request emitted response_ready in FIFO order")
	var ev1: Dictionary = loop_events[0]["result"]
	t.assert_eq(str(ev1.get("user_text", "")), "follow me", "first emitted response matches superseded utterance")
	t.assert_eq(str(ev1.get("tool_called", "")), "follow_player", "first superseded request ran follow_player")
	t.assert_eq(str(ev1.get("fallback_reason", "")), "superseded_by_newer_request", "superseded fallback_reason recorded")
	t.assert_eq(str(sim_loop.robots.robots["atlas-01"]["current_task"]), "follow_player", "robot executed first command before second")

	# Late response for superseded first request is ignored cleanly
	var late1 := mloop.ingest_provider_response(req_id_1, {"tool_called": "recharge", "tool_args": {}})
	t.assert_true(bool(late1.get("ignored", false)), "late response for superseded HTTP request ignored")

	# Response for second request runs AFTER first AND cannot spoof webgpu_supported (Minor #2)
	var out2 := mloop.ingest_provider_response(req_id_2, {
		"tool_called": "stay_here",
		"tool_args": {},
		"webgpu_active": true,
		"backend_label": "Spoofed WebGPU",
	})
	t.assert_true(bool(out2.get("ok", false)), "second loopback HTTP response ingested cleanly")
	t.assert_eq(str(out2.get("user_text", "")), "stay here", "second response carries user_text")
	t.assert_eq(str(sim_loop.robots.robots["atlas-01"]["current_task"]), "idle", "FIFO preserved: second command stay_here wins")
	t.assert_false(mloop.request_in_flight, "request_in_flight cleared after second HTTP response")
	t.assert_false(mloop.webgpu_supported, "loopback HTTP response cannot flip webgpu_supported to true")
	t.assert_true(mloop.active_backend_label.begins_with("Local Loopback LLM"), "loopback HTTP response cannot spoof backend_label")

	# 3. Important #2 + Minor #4: auto_submit_stt guard & provider_state_changed on STT/TTS toggle
	var state_events: Array[Dictionary] = []
	mloop.provider_state_changed.connect(func(st: Dictionary) -> void:
		state_events.append(st)
	)
	var pre_state_n := state_events.size()
	vb_loop.set_stt_enabled(true)
	t.assert_true(state_events.size() > pre_state_n, "STT toggle emits DialogueBridge.provider_state_changed")
	t.assert_true(bool(state_events[state_events.size() - 1].get("stt_enabled", false)), "provider_state_changed reflects stt_enabled == true")

	var pre_tts_n := state_events.size()
	vb_loop.set_tts_enabled(true)
	t.assert_true(state_events.size() > pre_tts_n, "TTS toggle emits DialogueBridge.provider_state_changed")
	t.assert_true(bool(state_events[state_events.size() - 1].get("tts_enabled", false)), "provider_state_changed reflects tts_enabled == true")

	mloop.set_provider_mode("offline_deterministic")
	mloop.auto_submit_stt = false
	var pre_ev_n := loop_events.size()
	t.assert_true(vb_loop.simulate_stt_transcript("follow me", true), "VoiceBridge still emits stt_final_received")
	t.assert_eq(loop_events.size(), pre_ev_n, "auto_submit_stt == false suppresses automatic DialogueBridge submission")

	mloop.auto_submit_stt = true
	t.assert_true(vb_loop.simulate_stt_transcript("follow me", true), "STT accepted with auto_submit_stt == true")
	t.assert_eq(loop_events.size(), pre_ev_n + 1, "auto_submit_stt == true submits STT utterance automatically")
	t.assert_eq(str((loop_events[loop_events.size() - 1]["result"] as Dictionary).get("user_text", "")), "follow me", "STT response_ready carries user_text")

	if mloop.get_parent() != null:
		mloop.get_parent().remove_child(mloop)
	if vb_loop.get_parent() != null:
		vb_loop.get_parent().remove_child(vb_loop)
	mloop.free()
	vb_loop.free()
