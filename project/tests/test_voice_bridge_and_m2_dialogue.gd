extends RefCounted


class _NonHeadlessVoiceBridge extends VoiceBridge:
	func _is_headless() -> bool:
		return false


func run(t: TestHarness) -> void:
	_test_voice_bridge_keyboard_only_defaults_and_toggles(t)
	_test_voice_bridge_stt_dialogue_tts_roundtrip_and_save_sync(t)
	_test_voice_bridge_loopback_only_enforcement(t)
	_test_m2_dialogue_bio_labs_live_reports(t)
	_test_m2_dialogue_kitchen_recreation_and_weather_reports(t)
	_test_m1_dialogue_intents_preserved(t)
	_test_final_review_dialogue_and_voice_regressions(t)


func _assert_ascii_only(t: TestHarness, text: String, label: String) -> void:
	for i in range(text.length()):
		var code := text.unicode_at(i)
		if code < 32 or code > 126:
			t.fail("non-ASCII character (code %d) in %s: %s" % [code, label, text])
			return
	t.assert_true(not text.is_empty(), "%s is non-empty ASCII" % label)


func _test_voice_bridge_keyboard_only_defaults_and_toggles(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var vb := VoiceBridge.new()
	if t.tree != null:
		t.tree.root.add_child(vb)

	# Review Focus #1: Strict Keyboard-Only defaults before and after setup()
	t.assert_false(vb.stt_enabled, "fresh VoiceBridge defaults stt_enabled == false")
	t.assert_false(vb.tts_enabled, "fresh VoiceBridge defaults tts_enabled == false")
	t.assert_false(vb.is_listening, "fresh VoiceBridge defaults is_listening == false")
	t.assert_false(vb.is_speaking, "fresh VoiceBridge defaults is_speaking == false")
	t.assert_near(vb.tts_rate, 1.0, 1e-4, "fresh VoiceBridge defaults tts_rate == 1.0")
	t.assert_eq(vb.provider_mode, "offline_deterministic", "default provider_mode == offline_deterministic")
	t.assert_eq(vb.local_endpoint_url, "http://127.0.0.1:11434", "default local_endpoint_url == loopback")
	t.assert_eq(vb.status_message, "Keyboard Only (STT/TTS Off)", "default ASCII keyboard-only status")
	t.assert_eq(vb.tts_spoken_count, 0, "default tts_spoken_count == 0")
	t.assert_eq(vb.last_tts_spoken_text, "", "default last_tts_spoken_text empty")
	t.assert_eq(vb.last_stt_transcript, "", "default last_stt_transcript empty")

	vb.setup(sim)
	t.assert_false(vb.stt_enabled, "setup() preserves stt_enabled == false")
	t.assert_false(vb.tts_enabled, "setup() preserves tts_enabled == false")
	t.assert_false(vb.is_listening, "setup() never auto-starts listening or mic prompts")
	t.assert_false(vb.is_speaking, "setup() never auto-speaks")

	# Signal trackers
	var sig := {
		"settings_count": 0,
		"interim": "",
		"final": "",
		"final_count": 0,
		"stt_events": [],
		"tts_events": [],
	}
	vb.settings_changed.connect(func(_s: Dictionary) -> void:
		sig["settings_count"] = int(sig["settings_count"]) + 1
	)
	vb.stt_interim_received.connect(func(txt: String) -> void:
		sig["interim"] = txt
	)
	vb.stt_final_received.connect(func(txt: String) -> void:
		sig["final"] = txt
		sig["final_count"] = int(sig["final_count"]) + 1
	)
	vb.stt_state_changed.connect(func(listening: bool, st: String) -> void:
		(sig["stt_events"] as Array).append({"listening": listening, "status": st})
	)
	vb.tts_state_changed.connect(func(speaking: bool, txt: String) -> void:
		(sig["tts_events"] as Array).append({"speaking": speaking, "text": txt})
	)

	# When TTS is off, speak_reply returns false and does not count
	t.assert_false(vb.speak_reply("hello"), "speak_reply returns false when tts_enabled == false")
	t.assert_eq(vb.tts_spoken_count, 0, "tts_spoken_count remains 0 when TTS disabled")
	t.assert_eq(vb.last_tts_spoken_text, "", "last_tts_spoken_text remains empty when TTS disabled")
	t.assert_false(vb.is_speaking, "is_speaking remains false when TTS disabled")

	# When STT is off, simulate_stt_transcript and start_listening are rejected/ignored
	t.assert_false(vb.simulate_stt_transcript("status"), "simulate_stt_transcript ignored when stt_enabled == false")
	t.assert_eq(int(sig["final_count"]), 0, "no stt_final_received emitted when STT off")
	var start_off := vb.start_listening()
	t.assert_false(bool(start_off.get("ok", true)), "start_listening fails when stt_enabled == false")
	t.assert_eq(str(start_off.get("reason", "")), "stt_disabled", "reason == stt_disabled when STT off")

	# Independently enable TTS (STT remains off)
	var tts_on := vb.set_tts_enabled(true)
	t.assert_true(bool(tts_on.get("ok", false)), "set_tts_enabled(true) succeeds")
	t.assert_true(vb.tts_enabled, "tts_enabled == true")
	t.assert_false(vb.stt_enabled, "stt_enabled remains false when toggling TTS only")
	t.assert_true(bool(sim.voice_settings.get("tts_enabled", false)), "sim.voice_settings synced tts_enabled == true")
	t.assert_false(bool(sim.voice_settings.get("stt_enabled", true)), "sim.voice_settings keeps stt_enabled == false")

	t.assert_false(vb.speak_reply("   "), "speak_reply ignores blank text")
	t.assert_true(vb.speak_reply("Atlas standing by."), "speak_reply returns true when TTS enabled")
	t.assert_eq(vb.tts_spoken_count, 1, "tts_spoken_count incremented to 1")
	t.assert_eq(vb.last_tts_spoken_text, "Atlas standing by.", "last_tts_spoken_text recorded")
	t.assert_true(vb.is_speaking, "is_speaking true during active speech")

	# Turning TTS off immediately stops active speech
	vb.set_tts_enabled(false)
	t.assert_false(vb.tts_enabled, "tts_enabled == false after toggle off")
	t.assert_false(vb.is_speaking, "set_tts_enabled(false) immediately stops active speech")
	t.assert_false(bool(sim.voice_settings.get("tts_enabled", true)), "sim.voice_settings synced tts_enabled == false")
	t.assert_false(vb.speak_reply("should be muted"), "speak_reply muted again after toggle off")

	# Independently enable STT (TTS remains off)
	var stt_on := vb.set_stt_enabled(true)
	t.assert_true(bool(stt_on.get("ok", false)), "set_stt_enabled(true) succeeds")
	t.assert_true(vb.stt_enabled, "stt_enabled == true")
	t.assert_false(vb.tts_enabled, "tts_enabled remains false when toggling STT only")
	t.assert_false(vb.is_listening, "enabling STT does not auto-start microphone recording")
	t.assert_true(bool(sim.voice_settings.get("stt_enabled", false)), "sim.voice_settings synced stt_enabled == true")

	# In headless environment (no browser SpeechRecognition), start_listening degrades gracefully
	var start_headless := vb.start_listening()
	t.assert_false(bool(start_headless.get("ok", true)), "headless start_listening degrades gracefully")
	t.assert_eq(str(start_headless.get("reason", "")), "stt_unavailable", "headless start_listening returns stt_unavailable")
	t.assert_eq(vb.status_message, "Browser STT unavailable - keyboard active", "graceful ASCII fallback status message")
	t.assert_false(vb.is_listening, "is_listening remains false on stt_unavailable")

	# Simulated STT transcripts work when STT is enabled
	t.assert_true(vb.simulate_stt_transcript("report bio", false), "interim transcript accepted when STT on")
	t.assert_eq(str(sig["interim"]), "report bio", "stt_interim_received emitted")
	t.assert_eq(int(sig["final_count"]), 0, "interim does not emit final")
	t.assert_true(vb.simulate_stt_transcript("report bioprinting", true), "final transcript accepted when STT on")
	t.assert_eq(str(sig["final"]), "report bioprinting", "stt_final_received emitted")
	t.assert_eq(vb.last_stt_transcript, "report bioprinting", "last_stt_transcript updated")

	# set_stt_enabled(false) immediately stops active listening
	vb.is_listening = true
	vb.set_stt_enabled(false)
	t.assert_false(vb.is_listening, "set_stt_enabled(false) immediately stops active listening")
	t.assert_false(vb.simulate_stt_transcript("status", true), "simulate_stt_transcript ignored after STT disabled")

	# set_keyboard_only_mode() one-click preset turns both off, stops active listening/speaking, syncs sim
	vb.set_stt_enabled(true)
	vb.set_tts_enabled(true)
	vb.is_listening = true
	vb.speak_reply("Active briefing")
	t.assert_true(vb.is_listening and vb.is_speaking, "both listening and speaking active before keyboard-only preset")

	var kb_res := vb.set_keyboard_only_mode()
	t.assert_true(bool(kb_res.get("ok", false)), "set_keyboard_only_mode returns ok")
	t.assert_false(vb.stt_enabled, "keyboard-only sets stt_enabled == false")
	t.assert_false(vb.tts_enabled, "keyboard-only sets tts_enabled == false")
	t.assert_false(vb.is_listening, "keyboard-only stops active listening")
	t.assert_false(vb.is_speaking, "keyboard-only stops active speaking")
	t.assert_eq(vb.status_message, "Keyboard Only (STT/TTS Off)", "keyboard-only sets clear ASCII status")
	t.assert_false(bool(sim.voice_settings.get("stt_enabled", true)), "sim.voice_settings stt_enabled == false")
	t.assert_false(bool(sim.voice_settings.get("tts_enabled", true)), "sim.voice_settings tts_enabled == false")
	var snap := vb.get_status_snapshot()
	t.assert_true(bool(snap.get("keyboard_only", false)), "snapshot reports keyboard_only == true")
	t.assert_eq(str(snap.get("status_message", "")), "Keyboard Only (STT/TTS Off)", "snapshot status_message matches")

	# Rate clamping & NaN guard
	vb.set_tts_rate(0.2)
	t.assert_near(vb.tts_rate, 0.6, 1e-4, "tts_rate clamped at min 0.6")
	vb.set_tts_rate(3.5)
	t.assert_near(vb.tts_rate, 1.8, 1e-4, "tts_rate clamped at max 1.8")
	vb.set_tts_rate(1.25)
	t.assert_near(vb.tts_rate, 1.25, 1e-4, "tts_rate accepts valid 1.25")
	vb.set_tts_rate(NAN)
	t.assert_near(vb.tts_rate, 1.25, 1e-4, "tts_rate ignores NaN")
	t.assert_near(float(sim.voice_settings.get("tts_rate", 0.0)), 1.25, 1e-4, "sim.voice_settings synced tts_rate")

	if vb.get_parent() != null:
		vb.get_parent().remove_child(vb)
	vb.free()


func _test_voice_bridge_stt_dialogue_tts_roundtrip_and_save_sync(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var vb := VoiceBridge.new()
	vb.setup(sim)

	sim.bio_labs.start_bioprint_batch("cartilage_ring_01")
	sim.step_hours(1.0)

	# Wire STT -> DialogueRouter -> TTS round-trip
	var last_routed := {"tool": "", "reply": ""}
	vb.stt_final_received.connect(func(transcript: String) -> void:
		var out := sim.send_robot_message("atlas-01", transcript)
		last_routed["tool"] = str(out.get("tool_called", ""))
		last_routed["reply"] = str(out.get("reply", ""))
		vb.speak_reply(str(out.get("reply", "")))
	)

	vb.set_stt_enabled(true)
	vb.set_tts_enabled(true)
	vb.set_tts_rate(1.15)
	t.assert_true(vb.simulate_stt_transcript("report bioprinting", true), "simulated STT fires round-trip")
	t.assert_eq(str(last_routed["tool"]), "report_lab_metrics", "STT routed to report_lab_metrics")
	t.assert_contains(str(last_routed["reply"]), "cartilage_ring_01", "routed reply contains live batch name")
	t.assert_eq(vb.last_tts_spoken_text, str(last_routed["reply"]), "TTS spoke exact live router reply")
	t.assert_eq(vb.tts_spoken_count, 1, "TTS spoken count == 1 after round-trip")

	# Save/2 round-trip restores voice_settings into VoiceBridge via sync_from_sim()
	var saved_json := sim.serialize_save_json()
	var sim2 := SettlementSim.new()
	var load_res := sim2.load_save_json(saved_json)
	t.assert_true(bool(load_res.get("ok", false)), "save/2 with voice_settings loads cleanly")

	var vb2 := VoiceBridge.new()
	vb2.setup(sim2)
	t.assert_true(vb2.stt_enabled, "vb2 synced stt_enabled == true from loaded save")
	t.assert_true(vb2.tts_enabled, "vb2 synced tts_enabled == true from loaded save")
	t.assert_near(vb2.tts_rate, 1.15, 1e-4, "vb2 synced tts_rate == 1.15 from loaded save")
	t.assert_false(vb2.is_listening, "vb2 never auto-starts listening after save restore")

	# sync_from_sim() updates live VoiceBridge when sim reloads Keyboard-Only save
	var kb_sim := SettlementSim.new()
	var kb_json := kb_sim.serialize_save_json()
	t.assert_true(bool(sim2.load_save_json(kb_json).get("ok", false)), "reload default keyboard-only save")
	vb2.is_listening = true
	vb2.speak_reply("before reload")
	vb2.sync_from_sim()
	t.assert_false(vb2.stt_enabled, "sync_from_sim restored stt_enabled == false")
	t.assert_false(vb2.tts_enabled, "sync_from_sim restored tts_enabled == false")
	t.assert_false(vb2.is_listening, "sync_from_sim stopped listening when restored false")
	t.assert_false(vb2.is_speaking, "sync_from_sim stopped speaking when restored false")

	# Crafted save with remote URL must be sanitized back to loopback by sync_from_sim()
	sim2.voice_settings["provider_mode"] = "local_loopback_llm"
	sim2.voice_settings["local_endpoint_url"] = "https://api.example.com/v1"
	vb2.sync_from_sim()
	t.assert_eq(vb2.provider_mode, "offline_deterministic", "sync_from_sim rejects smuggled remote provider")
	t.assert_eq(vb2.local_endpoint_url, "http://127.0.0.1:11434", "sync_from_sim restores loopback default URL")

	vb.free()
	vb2.free()


func _test_voice_bridge_loopback_only_enforcement(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var vb := VoiceBridge.new()
	vb.setup(sim)

	# Review Focus #3: Valid loopback URLs
	for good_url in [
		"http://127.0.0.1:11434",
		"http://127.0.0.1:11434/api/chat",
		"http://localhost:8080/v1",
		"https://localhost:8443/v1",
		"http://localhost",
		"http://[::1]:11434",
		"http://[::1]/v1",
	]:
		t.assert_true(vb.is_loopback_url(good_url), "valid loopback URL accepted: %s" % good_url)

	# Review Focus #3: Remote & spoofed URLs (including query/fragment) MUST be rejected
	for bad_url in [
		"",
		"https://api.example.com/v1",
		"http://api.openai.com/v1/chat/completions",
		"https://localhost:8443/v1?mode=fast",
		"http://127.0.0.1:11434#frag",
		"http://127.0.0.1@evil.com",
		"http://localhost@evil.com:11434",
		"http://localhost.evil.com:11434",
		"http://127.0.0.1.evil.com:11434",
		"http://127.0.0.1\\@evil.com",
		"http://0.0.0.0:11434",
		"http://192.168.1.10:11434",
		"ftp://127.0.0.1:21",
		"javascript:alert(1)",
		"http://127.0.0.1:99999",
		"http://127.0.0.1:abc",
		"http://127.0.0.1:",
		"http://[::1]evil.com",
	]:
		t.assert_false(vb.is_loopback_url(bad_url), "non-loopback/spoofed URL rejected: %s" % bad_url)

	# Reject remote endpoint without mutating provider_mode or local_endpoint_url
	var rej_remote := vb.set_provider_mode("local_loopback_llm", "https://api.example.com/v1")
	t.assert_false(bool(rej_remote.get("ok", true)), "remote endpoint rejected")
	t.assert_eq(str(rej_remote.get("reason", "")), "loopback_only_enforced", "reason == loopback_only_enforced")
	t.assert_eq(vb.provider_mode, "offline_deterministic", "provider_mode unchanged after rejection")
	t.assert_eq(vb.local_endpoint_url, "http://127.0.0.1:11434", "local_endpoint_url unchanged after rejection")

	var rej_userinfo := vb.set_provider_mode("local_loopback_llm", "http://127.0.0.1@evil.com")
	t.assert_false(bool(rej_userinfo.get("ok", true)), "userinfo spoof rejected")
	t.assert_eq(str(rej_userinfo.get("reason", "")), "loopback_only_enforced", "userinfo spoof reason == loopback_only_enforced")

	var rej_subdomain := vb.set_provider_mode("local_loopback_llm", "http://localhost.evil.com:11434")
	t.assert_false(bool(rej_subdomain.get("ok", true)), "localhost subdomain spoof rejected")
	t.assert_eq(str(rej_subdomain.get("reason", "")), "loopback_only_enforced", "subdomain spoof reason == loopback_only_enforced")

	# Accept valid loopback endpoints
	var ok_ip := vb.set_provider_mode("local_loopback_llm", "http://127.0.0.1:11434")
	t.assert_true(bool(ok_ip.get("ok", false)), "http://127.0.0.1:11434 accepted")
	t.assert_eq(vb.provider_mode, "local_loopback_llm", "provider_mode updated to local_loopback_llm")
	t.assert_eq(str(sim.voice_settings.get("provider_mode", "")), "local_loopback_llm", "sim.voice_settings synced provider_mode")

	var ok_v6 := vb.set_provider_mode("local_loopback_llm", "http://[::1]:11434")
	t.assert_true(bool(ok_v6.get("ok", false)), "http://[::1]:11434 accepted")
	t.assert_eq(vb.local_endpoint_url, "http://[::1]:11434", "local_endpoint_url updated to IPv6 loopback")

	# Invalid mode name rejected cleanly
	var bad_mode := vb.set_provider_mode("cloud_remote_api", "http://127.0.0.1:11434")
	t.assert_false(bool(bad_mode.get("ok", true)), "unknown provider mode rejected")
	t.assert_eq(str(bad_mode.get("reason", "")), "invalid_provider_mode", "reason == invalid_provider_mode")

	# Switching back to offline_deterministic succeeds
	var back_off := vb.set_provider_mode("offline_deterministic")
	t.assert_true(bool(back_off.get("ok", false)), "switch back to offline_deterministic succeeds")
	t.assert_eq(vb.provider_mode, "offline_deterministic", "provider_mode back to offline_deterministic")

	vb.free()


func _test_m2_dialogue_bio_labs_live_reports(t: TestHarness) -> void:
	var sim := SettlementSim.new()

	# 1. Bioprinting live telemetry
	sim.bio_labs.start_bioprint_batch("organoid_scaffold_a")
	sim.step_hours(1.0)
	var bio_pct1 := float(sim.bio_labs.bioprinting["progress_pct"])
	t.assert_gt(bio_pct1, 10.0, "bioprint batch progressed")

	var r_bio1 := sim.send_robot_message("atlas-01", "report bioprinting")
	t.assert_eq(str(r_bio1.get("tool_called", "")), "report_lab_metrics", "report bioprinting routes to report_lab_metrics")
	t.assert_eq(str((r_bio1.get("tool_args", {}) as Dictionary).get("lab", "")), "bioprinting", "lab == bioprinting (not drone_fab)")
	var bio_reply1 := str(r_bio1.get("reply", ""))
	_assert_ascii_only(t, bio_reply1, "bioprint reply1")
	t.assert_contains(bio_reply1, "organoid_scaffold_a", "bioprint reply includes active batch")
	t.assert_contains(bio_reply1, "%.1f%%" % bio_pct1, "bioprint reply includes live progress")
	t.assert_contains(bio_reply1.to_lower(), "viability", "bioprint reply includes viability")
	t.assert_contains(bio_reply1.to_lower(), "sterility", "bioprint reply includes sterility")

	sim.step_hours(1.0)
	var r_bio2 := sim.send_robot_message("atlas-01", "bioprint status")
	var bio_reply2 := str(r_bio2.get("reply", ""))
	t.assert_true(bio_reply1 != bio_reply2, "bioprint status updates dynamically as sim advances")
	var r_bio3 := sim.send_robot_message("atlas-01", "bioprinting progress")
	t.assert_eq(str((r_bio3.get("tool_args", {}) as Dictionary).get("lab", "")), "bioprinting", "bioprinting progress routes to bioprinting")

	# 2. Regen Med / Virtual-Cell live telemetry
	sim.bio_labs.set_regen_controls("tahoe-x1", 37.2, 5.1)
	var start_assay := sim.bio_labs.start_regen_assay(sim.economy)
	t.assert_true(bool(start_assay.get("ok", false)), "regen assay started")
	sim.step_hours(1.0)
	var assay_pct := float(sim.bio_labs.regen["assay_progress_pct"])
	t.assert_gt(assay_pct, 10.0, "regen assay progressed")

	for regen_q in ["report regen lab", "virtual cell status", "regen status"]:
		var r_reg := sim.send_robot_message("atlas-01", regen_q)
		t.assert_eq(str(r_reg.get("tool_called", "")), "report_lab_metrics", "'%s' routes to report_lab_metrics" % regen_q)
		t.assert_eq(str((r_reg.get("tool_args", {}) as Dictionary).get("lab", "")), "regen", "'%s' targets regen lab" % regen_q)
		var reg_reply := str(r_reg.get("reply", ""))
		_assert_ascii_only(t, reg_reply, regen_q)
		t.assert_contains(reg_reply, "tahoe-x1", "'%s' reports selected adapter" % regen_q)
		t.assert_contains(reg_reply, "CO2", "'%s' reports CO2 in clean ASCII" % regen_q)
		t.assert_contains(reg_reply, "%.1f%%" % assay_pct, "'%s' reports live assay progress" % regen_q)

	# Induce regen contamination and confirm reply reflects it cleanly
	sim.bio_labs.set_regen_controls("tahoe-x1", 46.0, 5.0)
	sim.step_hours(0.25)
	var r_reg_contam := sim.send_robot_message("atlas-01", "regen status")
	t.assert_contains(str(r_reg_contam.get("reply", "")), "CONTAMINATED", "regen status reports contamination")

	# 3. Artificial Womb synthetic bus bench live telemetry
	for womb_q in ["womb status", "failover status", "artificial womb"]:
		var r_womb := sim.send_robot_message("atlas-01", womb_q)
		t.assert_eq(str(r_womb.get("tool_called", "")), "report_lab_metrics", "'%s' routes to report_lab_metrics" % womb_q)
		t.assert_eq(str((r_womb.get("tool_args", {}) as Dictionary).get("lab", "")), "womb", "'%s' targets womb" % womb_q)
		var womb_reply := str(r_womb.get("reply", ""))
		_assert_ascii_only(t, womb_reply, womb_q)
		t.assert_contains(womb_reply.to_lower(), "synthetic", "'%s' explicitly notes synthetic bus bench" % womb_q)
		t.assert_contains(womb_reply, "1.00", "'%s' reports live service_fraction" % womb_q)

	# Induce womb failover latch and confirm reply updates dynamically
	sim.bio_labs.set_womb_controls(false, 0.85, 0.05, 37.0)
	sim.bio_labs.step_hours(0.25, 0.50, 1.0, 0.0, sim.hazards, sim.clock.sim_hours + 0.25)
	t.assert_true(bool(sim.bio_labs.womb["fault_latched"]), "womb failover fault latched")
	var r_womb_fault := sim.send_robot_message("atlas-01", "womb status")
	var womb_fault_reply := str(r_womb_fault.get("reply", ""))
	t.assert_contains(womb_fault_reply.to_lower(), "latched: yes", "womb status reports fault_latched state")

	# 4. Diaper Machine prototype bench live telemetry
	sim.bio_labs.set_diaper_controls("M02_changepod", 14.0, 37.0, true)
	var pass_cyc := sim.run_diaper_test_cycle()
	t.assert_true(bool(pass_cyc.get("passed", false)), "diaper cycle passes cleanly")
	for d_q in ["diaper machine status", "diaper status"]:
		var r_dia := sim.send_robot_message("atlas-01", d_q)
		t.assert_eq(str(r_dia.get("tool_called", "")), "report_lab_metrics", "'%s' routes to report_lab_metrics" % d_q)
		t.assert_eq(str((r_dia.get("tool_args", {}) as Dictionary).get("lab", "")), "diaper", "'%s' targets diaper" % d_q)
		var dia_reply := str(r_dia.get("reply", ""))
		_assert_ascii_only(t, dia_reply, d_q)
		t.assert_contains(dia_reply, "M02_changepod", "'%s' reports selected concept" % d_q)
		t.assert_contains(dia_reply, "14.0 N", "'%s' reports force N" % d_q)
		t.assert_contains(dia_reply, "1 passed / 0 faulted", "'%s' reports live passed/faulted counts" % d_q)

	sim.bio_labs.set_diaper_controls("M02_changepod", 65.0, 37.0, true)
	sim.run_diaper_test_cycle()
	var r_dia_jam := sim.send_robot_message("atlas-01", "diaper status")
	t.assert_contains(str(r_dia_jam.get("reply", "")), "JAMMED", "diaper status reflects jammed state")


func _test_m2_dialogue_kitchen_recreation_and_weather_reports(t: TestHarness) -> void:
	var sim := SettlementSim.new()

	# 1. Kitchen live telemetry
	sim.cook_meals(3)
	var expected_meals := sim.kitchen.prepared_meals
	for k_q in ["kitchen status", "how many meals", "food status"]:
		var r_kit := sim.send_robot_message("atlas-01", k_q)
		t.assert_eq(str(r_kit.get("tool_called", "")), "report_lab_metrics", "'%s' routes to report_lab_metrics" % k_q)
		t.assert_eq(str((r_kit.get("tool_args", {}) as Dictionary).get("lab", "")), "kitchen", "'%s' targets kitchen" % k_q)
		var kit_reply := str(r_kit.get("reply", ""))
		_assert_ascii_only(t, kit_reply, k_q)
		t.assert_contains(kit_reply, "%.1f" % expected_meals, "'%s' reports live prepared meals" % k_q)
		t.assert_contains(kit_reply.to_lower(), "fridge", "'%s' reports fridge temperature" % k_q)

	sim.kitchen.fridge_enabled = false
	sim.step_hours(6.0)
	var r_kit_warm := sim.send_robot_message("atlas-01", "kitchen status")
	var kit_warm_reply := str(r_kit_warm.get("reply", ""))
	t.assert_contains(kit_warm_reply, "OFF", "kitchen status reports fridge OFF")
	t.assert_gt(sim.kitchen.spoiled_food_kg, 0.0, "warm fridge spoiled some meals")
	t.assert_contains(kit_warm_reply, "%.1f kg" % sim.kitchen.spoiled_food_kg, "kitchen status reports spoiled kg")

	# 2. Animals, Sports, Gym, and combined Recreation live telemetry
	sim.recreation.train_animal("rover-01", "agility")
	sim.recreation.toggle_pen_shelter(false)
	var rover := sim.recreation.get_animal("rover-01")
	var rover_ob := float(rover["obedience_pct"])

	var r_ani := sim.send_robot_message("atlas-01", "animal status")
	t.assert_eq(str(r_ani.get("tool_called", "")), "report_lab_metrics", "animal status routes to report_lab_metrics")
	t.assert_eq(str((r_ani.get("tool_args", {}) as Dictionary).get("lab", "")), "animals", "animal status targets animals")
	var ani_reply := str(r_ani.get("reply", ""))
	_assert_ascii_only(t, ani_reply, "animal status")
	t.assert_contains(ani_reply, "Rover-01", "animal status names Rover-01")
	t.assert_contains(ani_reply, "%.0f%%" % rover_ob, "animal status reports live obedience")
	t.assert_contains(ani_reply.to_lower(), "unsheltered", "animal status reports shelter state")

	sim.recreation.set_sport_mode("tennis")
	sim.recreation.record_kick(11.0, false)
	sim.recreation.record_goal("player")
	sim.recreation.record_goal("robot")
	var r_sp := sim.send_robot_message("atlas-01", "sports status")
	t.assert_eq(str(r_sp.get("tool_called", "")), "report_lab_metrics", "sports status routes to report_lab_metrics")
	t.assert_eq(str((r_sp.get("tool_args", {}) as Dictionary).get("lab", "")), "sports", "sports status targets sports")
	var sp_reply := str(r_sp.get("reply", ""))
	_assert_ascii_only(t, sp_reply, "sports status")
	t.assert_contains(sp_reply.to_lower(), "tennis", "sports status reports mode")
	t.assert_contains(sp_reply, "1 - Robot 1", "sports status reports live score")

	sim.recreation.set_barbell_load_kg(145.0)
	sim.perform_lift_set(5)
	var r_gym := sim.send_robot_message("atlas-01", "gym status")
	t.assert_eq(str(r_gym.get("tool_called", "")), "report_lab_metrics", "gym status routes to report_lab_metrics")
	t.assert_eq(str((r_gym.get("tool_args", {}) as Dictionary).get("lab", "")), "gym", "gym status targets gym")
	var gym_reply := str(r_gym.get("reply", ""))
	_assert_ascii_only(t, gym_reply, "gym status")
	t.assert_contains(gym_reply, "145 kg", "gym status reports barbell load")
	t.assert_contains(gym_reply.to_lower(), "fatigue", "gym status reports fatigue")

	var r_rec := sim.send_robot_message("atlas-01", "recreation status")
	t.assert_eq(str(r_rec.get("tool_called", "")), "report_lab_metrics", "recreation status routes to report_lab_metrics")
	t.assert_eq(str((r_rec.get("tool_args", {}) as Dictionary).get("lab", "")), "recreation", "recreation status targets recreation")
	var rec_reply := str(r_rec.get("reply", ""))
	_assert_ascii_only(t, rec_reply, "recreation status")
	t.assert_contains(rec_reply, "Rover-01", "recreation status includes animals")
	t.assert_contains(rec_reply.to_lower(), "tennis", "recreation status includes sports")
	t.assert_contains(rec_reply, "145 kg", "recreation status includes gym load")

	# 3. Weather Sequences live telemetry
	sim.clock.sim_hours = 19.5 # Storm day 1 makeup outage window (1140..1320 min == 19:00..22:00)
	t.assert_true(sim.weather.start_sequence("storm_3d_fl", 19.5), "start storm_3d_fl sequence")
	sim.step_hours(0.25)

	for w_q in ["weather status", "storm forecast"]:
		var r_w := sim.send_robot_message("atlas-01", w_q)
		t.assert_eq(str(r_w.get("tool_called", "")), "report_lab_metrics", "'%s' routes to report_lab_metrics" % w_q)
		t.assert_eq(str((r_w.get("tool_args", {}) as Dictionary).get("lab", "")), "weather", "'%s' targets weather" % w_q)
		var w_reply := str(r_w.get("reply", ""))
		_assert_ascii_only(t, w_reply, w_q)
		t.assert_contains(w_reply, "storm_3d_fl", "'%s' reports active storm sequence" % w_q)
		t.assert_contains(w_reply.to_lower(), "outage: yes", "'%s' reports active water makeup outage" % w_q)

	sim.weather.start_sequence("heatwave_3d", sim.clock.sim_hours)
	var r_hw := sim.send_robot_message("atlas-01", "heatwave status")
	t.assert_eq(str((r_hw.get("tool_args", {}) as Dictionary).get("lab", "")), "weather", "heatwave status targets weather")
	var hw_reply := str(r_hw.get("reply", ""))
	_assert_ascii_only(t, hw_reply, "heatwave status")
	t.assert_contains(hw_reply, "heatwave_3d", "heatwave status reports heatwave_3d sequence")


func _test_m1_dialogue_intents_preserved(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.drone_fab.queue_part("tag_enclosure")
	sim.step_hours(0.5)

	var df_res := sim.send_robot_message("atlas-01", "report your progress on drone fabrication")
	t.assert_eq(str(df_res.get("tool_called", "")), "report_lab_metrics", "M1 drone fab query preserved")
	t.assert_eq(str((df_res.get("tool_args", {}) as Dictionary).get("lab", "")), "drone_fab", "M1 drone fab lab preserved")
	t.assert_contains(str(df_res.get("reply", "")), "tag_enclosure", "M1 drone fab reply preserved")

	var follow_res := sim.send_robot_message("atlas-01", "follow me")
	t.assert_eq(str(follow_res.get("tool_called", "")), "follow_player", "M1 follow me preserved")

	var stay_res := sim.send_robot_message("atlas-01", "stay here")
	t.assert_eq(str(stay_res.get("tool_called", "")), "stay_here", "M1 stay here preserved")

	var checks := [
		["clean the grow room", "clean_area", "cleaning"],
		["tend grow room", "assign_task", "grow_room_tending"],
		["work in bioprinting lab", "assign_task", "bioprinting_assist"],
		["work in regen lab", "assign_task", "regen_lab_assist"],
		["help in kitchen", "assign_task", "kitchen_prep"],
		["train animals", "assign_task", "animal_training"],
		["play soccer", "assign_task", "sports_soccer_tennis"],
		["weightlifting", "assign_task", "weightlifting"],
		["dock at workshop", "dock_at_workshop", "dock_workshop"],
		["recharge", "recharge", "recharge"],
	]
	for item in checks:
		var msg := str(item[0])
		var resp := sim.send_robot_message("atlas-01", msg)
		t.assert_eq(str(resp.get("tool_called", "")), str(item[1]), "M1 intent '%s' preserved" % msg)
		t.assert_eq(str(sim.robots.robots["atlas-01"]["current_task"]), str(item[2]), "M1 task '%s' preserved" % msg)

	# Substring disambiguation & missing-subsystem graceful handling
	var pending_q := sim.send_robot_message("atlas-01", "status of pending tasks")
	t.assert_eq(str(pending_q.get("tool_called", "")), "get_status", "'pending' does not false-match animals 'pen'")

	var isolated_router := DialogueRouter.new()
	var fleet_only := RobotFleetSim.new()
	var missing_bio := isolated_router.handle_message("atlas-01", "report bioprinting", {"robots": fleet_only})
	t.assert_false(bool((missing_bio.get("tool_result", {}) as Dictionary).get("ok", true)), "missing bio_labs returns ok == false")
	t.assert_contains(str(missing_bio.get("reply", "")).to_lower(), "not connected", "missing bio_labs returns clean ASCII error")


func _test_final_review_dialogue_and_voice_regressions(t: TestHarness) -> void:
	var sim := SettlementSim.new()

	# 1) Calibration & maintenance commands for diaper machine / artificial womb route to maintenance in bio_wing
	for cmd in ["calibrate diaper machine", "maintain artificial womb"]:
		var res := sim.send_robot_message("atlas-01", cmd)
		t.assert_eq(str(res.get("tool_called", "")), "assign_task", "'%s' routes to assign_task" % cmd)
		var args: Dictionary = res.get("tool_args", {})
		t.assert_eq(str(args.get("task_type", "")), "maintenance", "'%s' assigns maintenance task" % cmd)
		t.assert_eq(str(args.get("target_zone", "")), "bio_wing", "'%s' targets bio_wing zone" % cmd)
		_assert_ascii_only(t, str(res.get("reply", "")), cmd)

	# Status queries for diaper machine / artificial womb still route to report_lab_metrics
	var r_dp := sim.send_robot_message("atlas-01", "diaper machine status")
	t.assert_eq(str(r_dp.get("tool_called", "")), "report_lab_metrics", "'diaper machine status' still routes to report_lab_metrics")
	t.assert_eq(str((r_dp.get("tool_args", {}) as Dictionary).get("lab", "")), "diaper", "'diaper machine status' targets diaper lab")

	var r_wb := sim.send_robot_message("atlas-01", "artificial womb status")
	t.assert_eq(str(r_wb.get("tool_called", "")), "report_lab_metrics", "'artificial womb status' still routes to report_lab_metrics")
	t.assert_eq(str((r_wb.get("tool_args", {}) as Dictionary).get("lab", "")), "womb", "'artificial womb status' targets womb lab")

	# 2) Non-headless VoiceBridge without OS/browser TTS voices clears is_speaking instead of latching true
	var nh_vb := _NonHeadlessVoiceBridge.new()
	nh_vb.setup(sim)
	var tts_events: Array = []
	nh_vb.tts_state_changed.connect(func(speaking: bool, text: String) -> void:
		tts_events.append({"speaking": speaking, "text": text})
	)
	nh_vb.set_tts_enabled(true)
	t.assert_true(nh_vb.speak_reply("Atlas standing by."), "non-headless speak_reply records speech")
	t.assert_eq(nh_vb.tts_spoken_count, 1, "non-headless speak_reply increments tts_spoken_count")
	t.assert_eq(nh_vb.last_tts_spoken_text, "Atlas standing by.", "non-headless speak_reply records last_tts_spoken_text")
	t.assert_false(nh_vb.is_speaking, "non-headless missing-voice fallback clears is_speaking instead of latching true")
	t.assert_true(tts_events.size() >= 2, "non-headless missing-voice emits start and clear tts_state_changed events")
	if not tts_events.is_empty():
		var last_ev: Dictionary = tts_events[tts_events.size() - 1]
		t.assert_false(bool(last_ev.get("speaking", true)), "final tts_state_changed event reports speaking == false")
		t.assert_eq(str(last_ev.get("text", "")), "Atlas standing by.", "final tts_state_changed event carries spoken text")
	nh_vb.free()
