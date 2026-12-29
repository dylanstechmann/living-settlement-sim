extends RefCounted


func run(t: TestHarness) -> void:
	_test_voice_toggles_keyboard_only_and_stt_tts_flow(t)
	_test_m2_panels_input_capture_ascii_and_top_bar_fit(t)
	_test_m2_interactable_routing(t)
	_test_m2_zero_lockout_consoles_and_spinbox_apply(t)
	_test_m2_save_load_sync_and_physics_step(t)
	_test_m2_extended_js_bridge_state_and_methods(t)
	_test_fix_round_1_live_runtime_regressions(t)
	_test_final_review_polish_regressions(t)


func _spawn_main_scene(t: TestHarness) -> Node:
	var packed := ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(packed is PackedScene, "main.tscn loads as PackedScene")
	if not (packed is PackedScene):
		return null
	var main := (packed as PackedScene).instantiate()
	t.tree.root.add_child(main)
	return main


func _free_node(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()


func _assert_pure_ascii_text(t: TestHarness, text: String, label: String) -> void:
	for i in range(text.length()):
		var code := text.unicode_at(i)
		if code != 10 and code != 13 and (code < 32 or code > 126):
			t.fail("non-ASCII char (code %d) in %s: %s" % [code, label, text])
			return
	t.assert_true(true, "%s uses pure ASCII" % label)


func _test_voice_toggles_keyboard_only_and_stt_tts_flow(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	var vb_raw: Variant = sm.get("voice_bridge")
	var ae_raw: Variant = sm.get("activity_entities")
	t.assert_true(vb_raw is VoiceBridge, "SettlementMain wires VoiceBridge")
	t.assert_true(ae_raw is ActivityEntities3D, "SettlementMain wires ActivityEntities3D")
	if not (vb_raw is VoiceBridge):
		_free_node(main)
		return
	var vb: VoiceBridge = vb_raw as VoiceBridge

	# Open Robot Chat Drawer -> defaults strictly to Keyboard-Only (STT Off, TTS Off)
	t.assert_true(hud.open_panel("chat"), "open_panel('chat') succeeds")
	t.assert_false(vb.stt_enabled, "default stt_enabled == false on chat open")
	t.assert_false(vb.tts_enabled, "default tts_enabled == false on chat open")

	var chat_panel := hud.find_child("RobotChatDrawer", true, false) as Control
	var kb_btn := hud.find_child("KeyboardOnlyButton", true, false) as Button
	var stt_chk := hud.find_child("SttToggleCheck", true, false) as CheckButton
	var mic_btn := hud.find_child("MicSpeakButton", true, false) as Button
	var tts_chk := hud.find_child("TtsToggleCheck", true, false) as CheckButton
	var stop_btn := hud.find_child("StopAudioButton", true, false) as Button
	var rate_opt := hud.find_child("TtsRateOption", true, false) as OptionButton
	var status_lbl := hud.find_child("VoiceStatusLabel", true, false) as Label
	var chat_in := hud.get_chat_input()

	t.assert_true(
		chat_panel != null and kb_btn != null and stt_chk != null and mic_btn != null
		and tts_chk != null and stop_btn != null and rate_opt != null and status_lbl != null and chat_in != null,
		"RobotChatDrawer voice/keyboard strip controls all exist"
	)
	if kb_btn == null or stt_chk == null or mic_btn == null or tts_chk == null or stop_btn == null or rate_opt == null or status_lbl == null:
		_free_node(main)
		return

	t.assert_false(stt_chk.button_pressed, "SttToggleCheck starts unchecked")
	t.assert_false(tts_chk.button_pressed, "TtsToggleCheck starts unchecked")
	t.assert_true(mic_btn.disabled, "MicSpeakButton disabled when STT is off")
	t.assert_eq(status_lbl.text, "Keyboard Only (STT/TTS Off)", "VoiceStatusLabel shows Keyboard-Only default")
	t.assert_true(chat_in.editable, "ChatInput LineEdit is always editable")

	# Typing in Keyboard-Only mode submits normally and does NOT trigger TTS
	chat_in.text = "bioprint status"
	chat_in.text_submitted.emit("bioprint status")
	t.assert_eq(chat_in.text, "", "submitting keyboard chat clears ChatInput")
	t.assert_contains(hud.get_chat_transcript_text().to_lower(), "viability", "keyboard command produces live bioprint reply")
	t.assert_eq(vb.tts_spoken_count, 0, "Keyboard-Only mode never speaks TTS")
	t.assert_eq(vb.last_tts_spoken_text, "", "last_tts_spoken_text stays empty in Keyboard-Only mode")

	# Toggle TTS ON -> keyboard typing stays enabled and replies speak automatically
	tts_chk.button_pressed = true
	t.assert_true(vb.tts_enabled, "TtsToggleCheck enables voice_bridge.tts_enabled")
	t.assert_false(vb.stt_enabled, "STT stays off when only TTS toggled")
	t.assert_true(mic_btn.disabled, "MicSpeakButton remains disabled while STT is off")

	var settings_tts := hud.find_child("SettingsTtsToggleCheck", true, false) as CheckButton
	t.assert_true(settings_tts != null and settings_tts.button_pressed, "SettingsTtsToggleCheck mirrors TTS ON")

	chat_in.text = "kitchen status"
	chat_in.text_submitted.emit("kitchen status")
	t.assert_eq(vb.tts_spoken_count, 1, "TTS speaks robot reply when tts_enabled == true")
	t.assert_contains(vb.last_tts_spoken_text.to_lower(), "fridge", "last_tts_spoken_text holds live kitchen reply")
	t.assert_true(vb.is_speaking, "voice_bridge.is_speaking active after speak_reply")

	stop_btn.pressed.emit()
	t.assert_false(vb.is_speaking, "StopAudioButton halts active TTS speech")

	# Rate option changes tts_rate
	t.assert_eq(rate_opt.item_count, 4, "TtsRateOption has 4 rate presets (0.8x, 1.0x, 1.25x, 1.5x)")
	rate_opt.select(2)
	rate_opt.item_selected.emit(2)
	t.assert_near(vb.tts_rate, 1.25, 0.01, "TtsRateOption updates tts_rate to 1.25x")

	# Toggle STT ON -> MicSpeakButton enabled, headless click degrades gracefully, interim doesn't clobber typing, final routes to chat + TTS
	stt_chk.button_pressed = true
	t.assert_true(vb.stt_enabled, "SttToggleCheck enables voice_bridge.stt_enabled")
	t.assert_false(mic_btn.disabled, "MicSpeakButton enabled when STT is on")

	mic_btn.pressed.emit()
	t.assert_eq(vb.status_message, "Browser STT unavailable - keyboard active", "headless mic click degrades gracefully")
	t.assert_eq(status_lbl.text, "Browser STT unavailable - keyboard active", "VoiceStatusLabel reflects graceful fallback")

	# Interim transcript must NOT clobber in-progress keyboard text
	chat_in.text = "my typed draft"
	t.assert_true(vb.simulate_stt_transcript("report bio", false), "interim transcript accepted when STT on")
	t.assert_eq(chat_in.text, "my typed draft", "interim STT never clobbers keyboard LineEdit text")
	t.assert_contains(status_lbl.text, "report bio", "interim STT previews cleanly in VoiceStatusLabel")

	# Final STT transcript routes directly into live chat + TTS
	sm.sim.bio_labs.start_bioprint_batch("vascular_graft_test")
	t.assert_true(vb.simulate_stt_transcript("report bioprinting", true), "final STT transcript accepted when STT on")
	t.assert_contains(hud.get_chat_transcript_text(), "vascular_graft_test", "final STT routes into live robot chat transcript")
	t.assert_eq(vb.tts_spoken_count, 2, "final STT reply automatically spoken via TTS")
	t.assert_contains(vb.last_tts_spoken_text, "vascular_graft_test", "TTS spoke live bioprinting batch reply")

	# Clicking KeyboardOnlyButton immediately disables both STT & TTS while keyboard typing continues working
	kb_btn.pressed.emit()
	t.assert_false(vb.stt_enabled, "KeyboardOnlyButton disables STT")
	t.assert_false(vb.tts_enabled, "KeyboardOnlyButton disables TTS")
	t.assert_false(stt_chk.button_pressed, "SttToggleCheck unchecked after KeyboardOnlyButton")
	t.assert_false(tts_chk.button_pressed, "TtsToggleCheck unchecked after KeyboardOnlyButton")
	t.assert_true(mic_btn.disabled, "MicSpeakButton disabled after KeyboardOnlyButton")
	t.assert_eq(status_lbl.text, "Keyboard Only (STT/TTS Off)", "VoiceStatusLabel reset to Keyboard-Only status")

	var spoken_before := vb.tts_spoken_count
	chat_in.text = "weather status"
	chat_in.text_submitted.emit("weather status")
	t.assert_eq(vb.tts_spoken_count, spoken_before, "keyboard chat after KeyboardOnlyButton does not speak TTS")
	t.assert_contains(hud.get_chat_transcript_text().to_lower(), "weather", "keyboard typing continues working after KeyboardOnlyButton")

	# Settings-only Local AI Provider strict loopback enforcement UI
	hud.open_panel("settings")
	var prov_opt := hud.find_child("ProviderModeOption", true, false) as OptionButton
	var url_in := hud.find_child("LocalEndpointInput", true, false) as LineEdit
	var prov_btn := hud.find_child("ApplyProviderButton", true, false) as Button
	var prov_lbl := hud.find_child("ProviderStatusLabel", true, false) as Label
	t.assert_true(
		prov_opt != null and url_in != null and prov_btn != null and prov_lbl != null,
		"Settings Local AI Provider controls exist"
	)
	if prov_opt != null and url_in != null and prov_btn != null and prov_lbl != null:
		prov_opt.select(1) # local_loopback_llm
		url_in.text = "https://api.example.com/v1"
		prov_btn.pressed.emit()
		t.assert_eq(vb.provider_mode, "offline_deterministic", "remote URL rejected by Settings provider UI")
		t.assert_contains(prov_lbl.text.to_lower(), "loopback", "ProviderStatusLabel displays loopback validation error")

		prov_opt.select(1)
		url_in.text = "http://127.0.0.1:11434"
		prov_btn.pressed.emit()
		t.assert_eq(vb.provider_mode, "local_loopback_llm", "valid loopback URL accepted by Settings provider UI")

		prov_opt.select(0)
		prov_btn.pressed.emit()
		t.assert_eq(vb.provider_mode, "offline_deterministic", "switching back to Offline Deterministic succeeds")

	hud.close_all_panels()
	_free_node(main)


func _test_m2_panels_input_capture_ascii_and_top_bar_fit(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var player: PlayerController = sm.player

	# 1) New M2 modal panels exist and enforce Review Focus #5 input capture
	for spec in [
		{"key": "bio_labs", "node": "BioLabsPanel"},
		{"key": "kitchen", "node": "KitchenPanel"},
		{"key": "activities", "node": "ActivitiesPanel"},
	]:
		var pkey := str(spec["key"])
		var pnode := hud.find_child(str(spec["node"]), true, false) as Control
		t.assert_true(pnode != null, "M2 modal panel built: " + str(spec["node"]))
		t.assert_true(hud.open_panel(pkey), "open_panel('%s') succeeds" % pkey)
		t.assert_eq(hud.get_active_panel(), pkey, "active_panel == '%s'" % pkey)
		t.assert_true(player.ui_captures_input, "open_panel('%s') sets player.ui_captures_input == true" % pkey)
		hud.close_all_panels()
		t.assert_false(player.ui_captures_input, "closing '%s' restores ui_captures_input == false" % pkey)

	# 2) TopTelemetryBar quick-launch buttons (Labs, Kitchen, Yard) & multi-day weather options + compact 1280px fit
	for qid in ["bio_labs", "kitchen", "activities"]:
		var qbtn := hud.find_child("QuickBtn_%s" % qid, true, false) as Button
		t.assert_true(qbtn != null, "Top bar quick button exists: QuickBtn_%s" % qid)
		if qbtn != null:
			t.assert_eq(qbtn.focus_mode, Control.FOCUS_NONE, "QuickBtn_%s has FOCUS_NONE" % qid)

	var w_opt := hud.find_child("WeatherSelector", true, false) as OptionButton
	t.assert_true(w_opt != null, "WeatherSelector exists")
	if w_opt != null:
		t.assert_eq(w_opt.focus_mode, Control.FOCUS_NONE, "WeatherSelector has FOCUS_NONE")
		t.assert_eq(w_opt.item_count, 9, "WeatherSelector includes 4 regimes + 2 Florida sequences + 3 off-world events")
		var items: Array[String] = []
		for i in range(w_opt.item_count):
			items.append(w_opt.get_item_text(i))
		t.assert_contains(items, "3d FL Storm", "WeatherSelector includes '3d FL Storm'")
		t.assert_contains(items, "3d Heatwave", "WeatherSelector includes '3d Heatwave'")

		# Select 3d FL Storm and 3d Heatwave via WeatherSelector
		var storm_idx := items.find("3d FL Storm")
		w_opt.select(storm_idx)
		w_opt.item_selected.emit(storm_idx)
		t.assert_eq(sm.sim.weather.active_sequence_id, "storm_3d_fl", "selecting '3d FL Storm' starts storm_3d_fl")

		var heat_idx := items.find("3d Heatwave")
		w_opt.select(heat_idx)
		w_opt.item_selected.emit(heat_idx)
		t.assert_eq(sm.sim.weather.active_sequence_id, "heatwave_3d", "selecting '3d Heatwave' starts heatwave_3d")

		# Selecting Clear clears sequence
		w_opt.select(0)
		w_opt.item_selected.emit(0)
		t.assert_eq(sm.sim.weather.active_sequence_id, "", "selecting 'Clear' clears active sequence")
		t.assert_eq(sm.sim.weather.regime, "clear", "selecting 'Clear' sets regime clear")

	# Compact TopTelemetryBar check at 1280x720
	var top_bar := hud.find_child("TopTelemetryBar", true, false) as Control
	var controls_row := top_bar.find_child("ControlsRow", true, false) as Control if top_bar != null else null
	var sum_w := 0.0
	if controls_row != null:
		for ch in controls_row.get_children():
			if ch is Control:
				sum_w += (ch as Control).get_combined_minimum_size().x + 4.0
	t.assert_true(sum_w <= 1220.0, "TopTelemetryBar ControlsRow stays <= 1220px with M2 buttons (got %.1f)" % sum_w)
	var bar_h := maxf(top_bar.size.y, top_bar.get_combined_minimum_size().y) if top_bar != null else 999.0
	t.assert_true(bar_h <= 92.0, "TopTelemetryBar height stays <= 92px with M2 buttons (got %.1f)" % bar_h)

	# 3) Pure ASCII check across all M2 modals & close buttons (9 total modals!)
	var close_count := 0
	for panel_name in ["BioLabsPanel", "KitchenPanel", "ActivitiesPanel", "RobotChatDrawer", "SettingsSavePanel"]:
		var root_p := hud.find_child(panel_name, true, false)
		t.assert_true(root_p != null, "panel present for ASCII audit: " + panel_name)
		if root_p == null:
			continue
		var stack: Array[Node] = [root_p]
		while not stack.is_empty():
			var cur: Node = stack.pop_back()
			if cur is Button:
				var b := cur as Button
				_assert_pure_ascii_text(t, b.text, "%s/%s" % [panel_name, b.name])
				if b.name == "ModalCloseButton":
					t.assert_eq(b.text, "X Close [Esc]", "%s ModalCloseButton uses ASCII 'X Close [Esc]'" % panel_name)
					close_count += 1
			elif cur is Label:
				_assert_pure_ascii_text(t, (cur as Label).text, "%s/%s" % [panel_name, cur.name])
			elif cur is OptionButton:
				var ob := cur as OptionButton
				for oi in range(ob.item_count):
					_assert_pure_ascii_text(t, ob.get_item_text(oi), "%s/%s[%d]" % [panel_name, ob.name, oi])
			for ch in cur.get_children():
				stack.append(ch)
	t.assert_eq(close_count, 5, "verified ASCII close buttons on all 5 M2/updated modals")

	_free_node(main)


func _test_m2_interactable_routing(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var player: PlayerController = sm.player

	var bio_tabs := hud.find_child("BioLabsTabs", true, false) as TabContainer
	var act_tabs := hud.find_child("ActivitiesTabs", true, false) as TabContainer
	t.assert_true(bio_tabs != null and bio_tabs.get_tab_count() == 4, "BioLabsTabs has 4 tabs")
	t.assert_true(act_tabs != null and act_tabs.get_tab_count() == 3, "ActivitiesTabs has 3 tabs")

	for case in [
		{"id": "bioprint_bench", "panel": "bio_labs", "tab": 0, "tabs": "bio"},
		{"id": "regen_bench", "panel": "bio_labs", "tab": 1, "tabs": "bio"},
		{"id": "womb_bench", "panel": "bio_labs", "tab": 2, "tabs": "bio"},
		{"id": "diaper_bench", "panel": "bio_labs", "tab": 3, "tabs": "bio"},
		{"id": "bio_terminal", "panel": "bio_labs", "tab": -1, "tabs": ""},
		{"id": "kitchen_counter", "panel": "kitchen", "tab": -1, "tabs": ""},
		{"id": "animal_pen", "panel": "activities", "tab": 0, "tabs": "act"},
		{"id": "sports_court", "panel": "activities", "tab": 1, "tabs": "act"},
		{"id": "gym_rack", "panel": "activities", "tab": 2, "tabs": "act"},
	]:
		var iid := str(case["id"])
		player.interact_requested.emit({"id": iid, "kind": "console", "label": iid})
		t.assert_eq(hud.get_active_panel(), str(case["panel"]), "interact_requested '%s' opens '%s'" % [iid, str(case["panel"])])
		t.assert_true(player.ui_captures_input, "interact_requested '%s' captures input" % iid)
		if str(case["tabs"]) == "bio" and bio_tabs != null:
			t.assert_eq(bio_tabs.current_tab, int(case["tab"]), "interact_requested '%s' selects BioLabs tab %d" % [iid, int(case["tab"])])
		elif str(case["tabs"]) == "act" and act_tabs != null:
			t.assert_eq(act_tabs.current_tab, int(case["tab"]), "interact_requested '%s' selects Activities tab %d" % [iid, int(case["tab"])])

	hud.close_all_panels()
	_free_node(main)


func _test_m2_zero_lockout_consoles_and_spinbox_apply(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	# --- 1) BioLabsPanel: Bioprinting (400 kPa unsafe pressure -> viability collapse) ---
	hud.open_panel("bio_labs")
	var bp_press := hud.find_child("BioprintPressureSpin", true, false) as SpinBox
	var bp_temp := hud.find_child("BioprintTempSpin", true, false) as SpinBox
	var bp_uv := hud.find_child("BioprintUvSpin", true, false) as SpinBox
	var bp_hood := hud.find_child("BioprintHoodCheck", true, false) as CheckBox
	var bp_apply := hud.find_child("BioprintApplyButton", true, false) as Button
	var bp_start := hud.find_child("BioprintStartBatchButton", true, false) as Button
	var bp_steril := hud.find_child("BioprintSterilizeButton", true, false) as Button
	t.assert_true(
		bp_press != null and bp_temp != null and bp_uv != null and bp_hood != null
		and bp_apply != null and bp_start != null and bp_steril != null,
		"Bioprinting tab controls all exist"
	)
	if bp_press != null and bp_apply != null and bp_start != null:
		# Typed SpinBox value without Enter/blur must commit via .apply()!
		bp_press.get_line_edit().text = "400"
		bp_temp.get_line_edit().text = "54"
		bp_uv.get_line_edit().text = "160"
		bp_hood.button_pressed = false
		bp_apply.pressed.emit()
		t.assert_near(float(sm.sim.bio_labs.bioprinting["nozzle_pressure_kpa"]), 400.0, 0.1, "BioprintPressureSpin commits 400 kPa with zero lockout")
		t.assert_near(float(sm.sim.bio_labs.bioprinting["printhead_temp_c"]), 54.0, 0.1, "BioprintTempSpin commits 54 C with zero lockout")
		t.assert_near(float(sm.sim.bio_labs.bioprinting["uv_crosslink_mw_cm2"]), 160.0, 0.1, "BioprintUvSpin commits 160 mW/cm2 with zero lockout")
		t.assert_false(bool(sm.sim.bio_labs.bioprinting["sterile_hood_on"]), "BioprintHoodCheck disables sterile hood")

		bp_start.pressed.emit()
		sm.fast_forward_hours(2.0, false)
		t.assert_true(sm.sim.hazards.has_hazard("bioprint_viability_collapse"), "400 kPa + 54 C bioprint raises bioprint_viability_collapse")

		# Restore nominal & sterilize
		bp_press.get_line_edit().text = "65"
		bp_temp.get_line_edit().text = "37"
		bp_uv.get_line_edit().text = "18"
		bp_hood.button_pressed = true
		bp_apply.pressed.emit()
		bp_steril.pressed.emit()
		t.assert_false(sm.sim.hazards.has_hazard("bioprint_viability_collapse"), "Sterilize Hood clears viability collapse once nominal")

	# --- 2) BioLabsPanel: Regen / Virtual Cell (10 adapters, assay & contamination) ---
	var reg_opt := hud.find_child("RegenAdapterOption", true, false) as OptionButton
	var reg_temp := hud.find_child("RegenTempSpin", true, false) as SpinBox
	var reg_co2 := hud.find_child("RegenCo2Spin", true, false) as SpinBox
	var reg_apply := hud.find_child("RegenApplyButton", true, false) as Button
	var reg_start := hud.find_child("RegenStartAssayButton", true, false) as Button
	var reg_refresh := hud.find_child("RegenRefreshMediaButton", true, false) as Button
	t.assert_true(
		reg_opt != null and reg_temp != null and reg_co2 != null
		and reg_apply != null and reg_start != null and reg_refresh != null,
		"Regen tab controls all exist"
	)
	if reg_opt != null and reg_apply != null and reg_start != null:
		t.assert_eq(reg_opt.item_count, 10, "RegenAdapterOption lists all 10 catalog.json adapters")
		var tahoe_idx := -1
		for ri in range(reg_opt.item_count):
			if reg_opt.get_item_text(ri).contains("tahoe-x1"):
				tahoe_idx = ri
				break
		t.assert_true(tahoe_idx >= 0, "RegenAdapterOption contains tahoe-x1 adapter")
		if tahoe_idx >= 0:
			reg_opt.select(tahoe_idx)
			reg_apply.pressed.emit()
			t.assert_eq(str(sm.sim.bio_labs.regen["selected_adapter"]), "tahoe-x1", "RegenApplyButton commits selected tahoe-x1 adapter")
		reg_start.pressed.emit()
		t.assert_true(bool(sm.sim.bio_labs.regen["assay_active"]), "Run Virtual-Cell Assay starts assay")
		reg_temp.get_line_edit().text = "48"
		reg_co2.get_line_edit().text = "18"
		reg_apply.pressed.emit()
		t.assert_near(float(sm.sim.bio_labs.regen["incubator_temp_c"]), 48.0, 0.1, "RegenTempSpin commits 48 C with zero lockout")
		sm.fast_forward_hours(0.5, false)
		t.assert_true(sm.sim.hazards.has_hazard("regen_culture_contaminated"), "48 C regen raises regen_culture_contaminated")
		reg_temp.get_line_edit().text = "37"
		reg_co2.get_line_edit().text = "5"
		reg_apply.pressed.emit()
		reg_refresh.pressed.emit()
		t.assert_false(bool(sm.sim.bio_labs.regen["contaminated"]), "Refresh Media clears regen contamination")

	# --- 3) BioLabsPanel: Artificial Womb (explicit non-clinical label + failover controls) ---
	var womb_disc := hud.find_child("WombDisclaimerLabel", true, false) as Label
	var womb_red := hud.find_child("WombRedundancyCheck", true, false) as CheckBox
	var womb_thr := hud.find_child("WombThresholdSpin", true, false) as SpinBox
	var womb_hys := hud.find_child("WombHysteresisSpin", true, false) as SpinBox
	var womb_tmp := hud.find_child("WombTempSpin", true, false) as SpinBox
	var womb_apply := hud.find_child("WombApplyButton", true, false) as Button
	var womb_reset := hud.find_child("WombResetLatchButton", true, false) as Button
	t.assert_true(
		womb_disc != null and womb_red != null and womb_thr != null and womb_hys != null
		and womb_tmp != null and womb_apply != null and womb_reset != null,
		"Artificial Womb tab controls all exist"
	)
	if womb_disc != null and womb_apply != null:
		t.assert_contains(womb_disc.text, "Synthetic Failover & Hysteresis Bench - No Clinical Claims", "Womb bench explicitly disclaims clinical claims")
		womb_red.button_pressed = false
		womb_thr.get_line_edit().text = "0.90"
		womb_hys.get_line_edit().text = "0.02"
		womb_tmp.get_line_edit().text = "38.0"
		womb_apply.pressed.emit()
		t.assert_false(bool(sm.sim.bio_labs.womb["redundancy_enabled"]), "WombRedundancyCheck disables redundancy")
		t.assert_near(float(sm.sim.bio_labs.womb["failover_threshold_v"]), 0.90, 0.01, "WombThresholdSpin commits 0.90")
		sm.sim.bio_labs.step_hours(0.25, 0.50, 1.0, 0.0, sm.sim.hazards, sm.sim.clock.sim_hours + 0.25)
		t.assert_true(bool(sm.sim.bio_labs.womb["fault_latched"]), "bus dip with redundancy off latches womb fault")
		womb_reset.pressed.emit()
		t.assert_false(bool(sm.sim.bio_labs.womb["fault_latched"]), "Reset Failover Latch clears womb fault latch")

	# --- 4) BioLabsPanel: Diaper Machine (180 N uncalibrated cycle -> pinch fault + jam) ---
	var dp_opt := hud.find_child("DiaperConceptOption", true, false) as OptionButton
	var dp_force := hud.find_child("DiaperForceSpin", true, false) as SpinBox
	var dp_dryer := hud.find_child("DiaperDryerSpin", true, false) as SpinBox
	var dp_cal := hud.find_child("DiaperCalibratedCheck", true, false) as CheckBox
	var dp_run := hud.find_child("DiaperRunCycleButton", true, false) as Button
	var dp_clear := hud.find_child("DiaperClearJamButton", true, false) as Button
	var dp_restock := hud.find_child("DiaperRestockButton", true, false) as Button
	t.assert_true(
		dp_opt != null and dp_force != null and dp_dryer != null and dp_cal != null
		and dp_run != null and dp_clear != null and dp_restock != null,
		"Diaper Machine tab controls all exist"
	)
	if dp_opt != null and dp_force != null and dp_run != null:
		t.assert_eq(dp_opt.item_count, 4, "DiaperConceptOption lists all 4 M01-M09 concepts")
		dp_force.get_line_edit().text = "180"
		dp_cal.button_pressed = false
		dp_run.pressed.emit()
		t.assert_near(float(sm.sim.bio_labs.diaper["actuator_force_n"]), 180.0, 0.1, "DiaperForceSpin commits 180 N with zero lockout")
		t.assert_true(bool(sm.sim.bio_labs.diaper["jammed"]), "180 N uncalibrated diaper cycle jams bench")
		t.assert_true(sm.sim.hazards.has_hazard("diaper_pinch_force_hazard"), "180 N uncalibrated diaper cycle raises diaper_pinch_force_hazard")

		dp_clear.pressed.emit()
		t.assert_false(bool(sm.sim.bio_labs.diaper["jammed"]), "Clear Jam unjams diaper bench")
		var cart_before := int(sm.sim.bio_labs.diaper["cartridge_supplies"])
		dp_restock.pressed.emit()
		t.assert_gt(int(sm.sim.bio_labs.diaper["cartridge_supplies"]), cart_before, "Restock Cartridges adds supplies")

	# --- 5) KitchenPanel (fridge OFF -> spoilage hazard, cook & eat meals) ---
	hud.open_panel("kitchen")
	var k_fridge := hud.find_child("KitchenFridgeCheck", true, false) as BaseButton
	var k_cook2 := hud.find_child("KitchenCook2Button", true, false) as Button
	var k_eat := hud.find_child("KitchenEatMealButton", true, false) as Button
	t.assert_true(k_fridge != null and k_cook2 != null and k_eat != null, "KitchenPanel buttons exist")
	if k_fridge != null and k_cook2 != null and k_eat != null:
		var meals_before := sm.sim.kitchen.prepared_meals
		k_cook2.pressed.emit()
		t.assert_near(sm.sim.kitchen.prepared_meals, meals_before + 2.0, 0.01, "Cook 2 Meals increments prepared_meals by 2")
		k_eat.pressed.emit()
		t.assert_near(sm.sim.kitchen.prepared_meals, meals_before + 1.0, 0.01, "Eat Meal decrements prepared_meals by 1")

		k_fridge.button_pressed = false
		t.assert_false(sm.sim.kitchen.fridge_enabled, "KitchenFridgeCheck disables fridge with zero lockout")
		sm.fast_forward_hours(6.0, false)
		t.assert_true(sm.sim.hazards.has_hazard("kitchen_spoilage"), "fridge=false + 6h raises kitchen_spoilage hazard")
		k_fridge.button_pressed = true

	# --- 6) ActivitiesPanel (Animal Pen, Sports Court, Weightlifting 220 kg overload) ---
	hud.open_panel("activities")
	var train_btn := hud.find_child("TrainBtn_rover-01_agility", true, false) as Button
	var feed_btn := hud.find_child("FeedAnimalsButton", true, false) as Button
	var shelter_chk := hud.find_child("AnimalShelterCheck", true, false) as CheckBox
	var tennis_btn := hud.find_child("SportModeTennisButton", true, false) as Button
	var kick_btn := hud.find_child("SportsKickButton", true, false) as Button
	var gym_load := hud.find_child("GymLoadSpin", true, false) as SpinBox
	var gym_reps := hud.find_child("GymRepsSpin", true, false) as SpinBox
	var gym_lift := hud.find_child("GymLiftSetButton", true, false) as Button
	t.assert_true(
		train_btn != null and feed_btn != null and shelter_chk != null and tennis_btn != null
		and kick_btn != null and gym_load != null and gym_reps != null and gym_lift != null,
		"ActivitiesPanel controls all exist"
	)
	if train_btn != null and shelter_chk != null and tennis_btn != null and kick_btn != null and gym_load != null and gym_reps != null and gym_lift != null:
		var ob0 := float(sm.sim.recreation.get_animal("rover-01")["obedience_pct"])
		train_btn.pressed.emit()
		t.assert_gt(float(sm.sim.recreation.get_animal("rover-01")["obedience_pct"]), ob0, "TrainBtn_rover-01_agility raises Rover-01 obedience")
		feed_btn.pressed.emit()
		shelter_chk.button_pressed = false
		t.assert_false(sm.sim.recreation.is_pen_sheltered(), "AnimalShelterCheck toggles shelter OFF")

		tennis_btn.pressed.emit()
		t.assert_eq(str(sm.sim.recreation.sports["mode"]), "tennis", "SportModeTennisButton switches court to tennis")
		var kicks0 := int(sm.sim.recreation.sports["total_kicks"])
		kick_btn.pressed.emit()
		t.assert_eq(int(sm.sim.recreation.sports["total_kicks"]), kicks0 + 1, "SportsKickButton kicks ball cleanly")

		# 220 kg unsafe barbell lift (zero lockout -> gym_overload_strain hazard + 3D lift anim!)
		gym_load.get_line_edit().text = "220"
		gym_reps.get_line_edit().text = "8"
		gym_lift.pressed.emit()
		t.assert_near(float(sm.sim.recreation.gym["barbell_load_kg"]), 220.0, 0.1, "GymLoadSpin commits 220 kg with zero lockout")
		t.assert_true(sm.sim.hazards.has_hazard("gym_overload_strain"), "220 kg lift raises gym_overload_strain hazard")
		var ae_check: ActivityEntities3D = sm.get("activity_entities") as ActivityEntities3D
		t.assert_true(ae_check != null and ae_check.lift_anim_active, "GymLiftSetButton triggers ActivityEntities3D lift animation")

	hud.close_all_panels()
	_free_node(main)


func _test_m2_save_load_sync_and_physics_step(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	var vb: VoiceBridge = sm.get("voice_bridge") as VoiceBridge
	var ae: ActivityEntities3D = sm.get("activity_entities") as ActivityEntities3D
	t.assert_true(vb != null and ae != null, "voice_bridge and activity_entities present for save/load sync")
	if vb == null or ae == null:
		_free_node(main)
		return

	# Configure distinct M2 state and serialize
	vb.set_stt_enabled(true)
	vb.set_tts_enabled(true)
	vb.set_tts_rate(1.5)
	sm.sim.bio_labs.set_bioprint_controls(110.0, 39.0, 32.0, false)
	sm.sim.kitchen.fridge_enabled = false
	sm.sim.recreation.set_barbell_load_kg(145.0)
	sm.sim.recreation.toggle_pen_shelter(false)
	var snap := sm.sim.serialize_save_json()

	# Mutate to different state
	vb.set_keyboard_only_mode()
	sm.sim.bio_labs.set_bioprint_controls(65.0, 37.0, 18.0, true)
	sm.sim.kitchen.fridge_enabled = true
	sm.sim.recreation.set_barbell_load_kg(60.0)
	sm.sim.recreation.toggle_pen_shelter(true)
	hud.sync_controls_from_sim()

	# Direct load_save_json must sync VoiceBridge + ALL M2 HUD controls
	var loaded := sm.load_save_json(snap)
	t.assert_true(bool(loaded.get("ok", false)), "direct load_save_json succeeds for M2 state")
	t.assert_true(vb.stt_enabled, "load_save_json restores voice_bridge.stt_enabled == true")
	t.assert_true(vb.tts_enabled, "load_save_json restores voice_bridge.tts_enabled == true")
	t.assert_near(vb.tts_rate, 1.5, 0.01, "load_save_json restores voice_bridge.tts_rate == 1.5")

	var stt_chk := hud.find_child("SttToggleCheck", true, false) as CheckButton
	var tts_chk := hud.find_child("TtsToggleCheck", true, false) as CheckButton
	var bp_press := hud.find_child("BioprintPressureSpin", true, false) as SpinBox
	var k_fridge := hud.find_child("KitchenFridgeCheck", true, false) as BaseButton
	var gym_load := hud.find_child("GymLoadSpin", true, false) as SpinBox
	var shelter_chk := hud.find_child("AnimalShelterCheck", true, false) as CheckBox
	t.assert_true(stt_chk != null and stt_chk.button_pressed, "load_save_json syncs SttToggleCheck")
	t.assert_true(tts_chk != null and tts_chk.button_pressed, "load_save_json syncs TtsToggleCheck")
	t.assert_true(bp_press != null and is_equal_approx(bp_press.value, 110.0), "load_save_json syncs BioprintPressureSpin to 110")
	t.assert_true(k_fridge != null and not k_fridge.button_pressed, "load_save_json syncs KitchenFridgeCheck to false")
	t.assert_true(gym_load != null and is_equal_approx(gym_load.value, 145.0), "load_save_json syncs GymLoadSpin to 145")
	t.assert_true(shelter_chk != null and not shelter_chk.button_pressed, "load_save_json syncs AnimalShelterCheck to false")

	# _physics_process steps ActivityEntities3D cleanly with finite ball & animal positions
	ae.kick_ball(Vector3(0.0, 0.25, -1.0), 8.0, false)
	for _i in range(5):
		sm._physics_process(0.05)
	var ball: RigidBody3D = ae.get_sports_ball()
	t.assert_true(ball != null and not is_nan(ball.position.x) and not is_inf(ball.position.z), "SportsBall3D remains finite after _physics_process")
	t.assert_eq(ae.barbell_plate_pairs, 4, "barbell_plate_pairs synced to 145 kg load (4 pairs)")

	_free_node(main)


func _test_m2_extended_js_bridge_state_and_methods(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain

	# Verify WEB_BRIDGE_BOOTSTRAP_JS declares all new M2 properties and methods
	for token in [
		"voiceSettings",
		"lastTtsText",
		"ttsSpokenCount",
		"weatherSequence",
		"bioLabsSummary",
		"kitchenSummary",
		"activitiesSummary",
		"setVoiceSettings",
		"setKeyboardOnlyMode",
		"simulateVoiceInput",
		"startWeatherSequence",
		"setBioprintControls",
		"runDiaperCycle",
		"cookMeals",
		"trainAnimal",
		"kickBall",
		"performLift",
	]:
		t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, token, "WEB_BRIDGE_BOOTSTRAP_JS exposes M2 token: " + token)

	# Verify all 15 M1 + 7 M2 fields exist in get_bridge_state()
	var st := sm.get_bridge_state()
	for req_key in [
		"ready", "cameraMode", "cashUsd", "batterySocKwh", "cropHealthPct",
		"activeHazards", "robotStates", "buildModeActive", "activePanel",
		"qualityTier", "simHours", "autonomyPct", "weatherRegime",
		"playerPosition", "mobileHudVisible",
		"voiceSettings", "lastTtsText", "ttsSpokenCount", "weatherSequence",
		"bioLabsSummary", "kitchenSummary", "activitiesSummary",
	]:
		t.assert_true(st.has(req_key), "bridge state contains key: " + req_key)

	var vs: Dictionary = st["voiceSettings"]
	t.assert_false(bool(vs.get("stt_enabled", true)), "bridge voiceSettings defaults stt_enabled == false")
	t.assert_false(bool(vs.get("tts_enabled", true)), "bridge voiceSettings defaults tts_enabled == false")
	t.assert_eq(str(st["lastTtsText"]), "", "bridge lastTtsText starts empty")
	t.assert_eq(int(st["ttsSpokenCount"]), 0, "bridge ttsSpokenCount starts 0")
	t.assert_eq(str(st["weatherSequence"]), "", "bridge weatherSequence starts empty")

	# 1) setVoiceSettings + simulateVoiceInput + setKeyboardOnlyMode
	var vs_res: Variant = sm.invoke_bridge_method("setVoiceSettings", [true, true, 1.25])
	t.assert_true(vs_res is Dictionary and bool((vs_res as Dictionary).get("stt_enabled", false)), "bridge setVoiceSettings enables STT")
	t.assert_true(vs_res is Dictionary and bool((vs_res as Dictionary).get("tts_enabled", false)), "bridge setVoiceSettings enables TTS")
	t.assert_near(float((sm.get_bridge_state()["voiceSettings"] as Dictionary).get("tts_rate", 0.0)), 1.25, 0.01, "bridge voiceSettings reflects tts_rate 1.25")

	var sv_res: Variant = sm.invoke_bridge_method("simulateVoiceInput", ["kitchen status"])
	t.assert_true(sv_res is Dictionary and bool((sv_res as Dictionary).get("ok", false)), "bridge simulateVoiceInput succeeds when STT on")
	t.assert_eq(int(sm.get_bridge_state()["ttsSpokenCount"]), 1, "bridge ttsSpokenCount == 1 after simulateVoiceInput with TTS on")
	t.assert_contains(str(sm.get_bridge_state()["lastTtsText"]).to_lower(), "fridge", "bridge lastTtsText updated after simulateVoiceInput")

	var kb_res: Variant = sm.invoke_bridge_method("setKeyboardOnlyMode", [])
	t.assert_true(kb_res is Dictionary and bool((kb_res as Dictionary).get("ok", false)), "bridge setKeyboardOnlyMode succeeds")
	t.assert_false(bool((sm.get_bridge_state()["voiceSettings"] as Dictionary).get("stt_enabled", true)), "bridge setKeyboardOnlyMode disables STT")
	t.assert_false(bool((sm.get_bridge_state()["voiceSettings"] as Dictionary).get("tts_enabled", true)), "bridge setKeyboardOnlyMode disables TTS")

	var sv_off: Variant = sm.invoke_bridge_method("simulateVoiceInput", ["status"])
	t.assert_true(sv_off is Dictionary and not bool((sv_off as Dictionary).get("ok", true)), "bridge simulateVoiceInput ignored when Keyboard-Only")

	# 2) startWeatherSequence
	var seq_res: Variant = sm.invoke_bridge_method("startWeatherSequence", ["storm_3d_fl"])
	t.assert_true(seq_res is Dictionary and bool((seq_res as Dictionary).get("ok", false)), "bridge startWeatherSequence('storm_3d_fl') succeeds")
	t.assert_eq(str(sm.get_bridge_state()["weatherSequence"]), "storm_3d_fl", "bridge weatherSequence == 'storm_3d_fl'")

	# 3) setBioprintControls (unsafe 380 kPa -> zero lockout)
	var bio_res: Variant = sm.invoke_bridge_method("setBioprintControls", [380.0, 48.0, 120.0, false])
	t.assert_true(bio_res is Dictionary and bool((bio_res as Dictionary).get("ok", false)), "bridge setBioprintControls succeeds")
	var bio_sum: Dictionary = sm.get_bridge_state()["bioLabsSummary"]
	t.assert_near(float((bio_sum["bioprinting"] as Dictionary)["nozzle_pressure_kpa"]), 380.0, 0.1, "bridge bioLabsSummary reflects 380 kPa")

	# 4) runDiaperCycle (180 N uncalibrated -> pinch hazard & jam)
	var dp_res: Variant = sm.invoke_bridge_method("runDiaperCycle", [180.0, false])
	t.assert_true(dp_res is Dictionary and bool((dp_res as Dictionary).get("jammed", false)), "bridge runDiaperCycle(180, false) jams cleanly")
	t.assert_true(sm.sim.hazards.has_hazard("diaper_pinch_force_hazard"), "bridge runDiaperCycle raises diaper_pinch_force_hazard")

	# 5) cookMeals
	var meals_pre := sm.sim.kitchen.prepared_meals
	var cook_res: Variant = sm.invoke_bridge_method("cookMeals", [3])
	t.assert_true(cook_res is Dictionary and bool((cook_res as Dictionary).get("ok", false)), "bridge cookMeals(3) succeeds")
	var kit_sum: Dictionary = sm.get_bridge_state()["kitchenSummary"]
	t.assert_near(float(kit_sum["prepared_meals"]), meals_pre + 3.0, 0.01, "bridge kitchenSummary reflects +3 meals")

	# 6) trainAnimal
	var ob_pre := float(sm.sim.recreation.get_animal("rover-01")["obedience_pct"])
	var tr_res: Variant = sm.invoke_bridge_method("trainAnimal", ["rover-01", "fetch"])
	t.assert_true(tr_res is Dictionary and bool((tr_res as Dictionary).get("ok", false)), "bridge trainAnimal('rover-01', 'fetch') succeeds")
	t.assert_gt(float(sm.sim.recreation.get_animal("rover-01")["obedience_pct"]), ob_pre, "bridge trainAnimal increases obedience")

	# 7) kickBall
	var kicks_pre := int(sm.sim.recreation.sports["total_kicks"])
	var kick_res: Variant = sm.invoke_bridge_method("kickBall", [12.0])
	t.assert_true(kick_res is Dictionary and bool((kick_res as Dictionary).get("ok", false)), "bridge kickBall(12.0) succeeds")
	var act_sum: Dictionary = sm.get_bridge_state()["activitiesSummary"]
	t.assert_eq(int((act_sum["sports"] as Dictionary)["total_kicks"]), kicks_pre + 1, "bridge activitiesSummary reflects kickBall")

	# 8) performLift (240 kg x 6 reps -> overload strain hazard)
	var lift_res: Variant = sm.invoke_bridge_method("performLift", [240.0, 6])
	t.assert_true(lift_res is Dictionary and bool((lift_res as Dictionary).get("ok", false)), "bridge performLift(240, 6) succeeds")
	t.assert_true(bool((lift_res as Dictionary).get("overloaded", false)), "bridge performLift(240, 6) triggers overload")
	t.assert_true(sm.sim.hazards.has_hazard("gym_overload_strain"), "bridge performLift raises gym_overload_strain")
	var act_sum2: Dictionary = sm.get_bridge_state()["activitiesSummary"]
	t.assert_near(float((act_sum2["gym"] as Dictionary)["barbell_load_kg"]), 240.0, 0.1, "bridge activitiesSummary reflects 240 kg load")

	# Null-safe partial M2 bridge calls (JS undefined -> null in JSON args array)
	var vs_partial: Variant = sm.invoke_bridge_method("setVoiceSettings", [true, null])
	t.assert_true(vs_partial is Dictionary and bool((vs_partial as Dictionary).get("stt_enabled", false)), "null-safe setVoiceSettings([true, null]) enables STT")
	t.assert_false(bool((vs_partial as Dictionary).get("tts_enabled", true)), "null-safe setVoiceSettings([true, null]) preserves TTS=false")
	sm.invoke_bridge_method("setKeyboardOnlyMode", [])

	var bp_partial: Variant = sm.invoke_bridge_method("setBioprintControls", [390.0, null, null, null])
	t.assert_true(bp_partial is Dictionary and bool((bp_partial as Dictionary).get("ok", false)), "null-safe setBioprintControls succeeds")
	t.assert_near(float(sm.sim.bio_labs.bioprinting["nozzle_pressure_kpa"]), 390.0, 0.1, "null-safe setBioprintControls updates pressure to 390 kPa")
	t.assert_near(float(sm.sim.bio_labs.bioprinting["printhead_temp_c"]), 48.0, 0.1, "null-safe setBioprintControls preserves existing temp 48 C")

	_free_node(main)


func _test_fix_round_1_live_runtime_regressions(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var vb: VoiceBridge = sm.voice_bridge
	var ae: ActivityEntities3D = sm.activity_entities

	# 1) Critical: Settings Local AI Provider edits & interim STT preview survive 8 Hz refresh_hud() / _process(0.2) ticks
	hud.open_panel("settings")
	var prov_opt := hud.find_child("ProviderModeOption", true, false) as OptionButton
	var url_in := hud.find_child("LocalEndpointInput", true, false) as LineEdit
	var prov_btn := hud.find_child("ApplyProviderButton", true, false) as Button
	var settings_status := hud.find_child("SettingsVoiceStatusLabel", true, false) as Label
	t.assert_true(
		prov_opt != null and url_in != null and prov_btn != null and settings_status != null,
		"Settings provider and voice status controls exist for 8 Hz regression test"
	)
	if prov_opt != null and url_in != null and prov_btn != null and settings_status != null:
		# Uncommitted provider mode + URL must NOT snap back during live 8 Hz ticks
		prov_opt.select(1) # Local Loopback LLM
		url_in.text = "http://127.0.0.1:8088/v1"
		url_in.release_focus()
		for _i in range(4):
			sm._process(0.2)
			hud.refresh_hud()
		t.assert_eq(prov_opt.selected, 1, "ProviderModeOption stays on Local Loopback LLM across 8 Hz refresh ticks")
		t.assert_eq(url_in.text, "http://127.0.0.1:8088/v1", "unfocused LocalEndpointInput preserves typed URL across 8 Hz refresh ticks")

		# Rejected invalid URL stays in input so user can fix typo
		url_in.text = "https://remote.example.com/v1"
		prov_btn.pressed.emit()
		t.assert_eq(vb.provider_mode, "offline_deterministic", "invalid remote URL rejected without mutating provider_mode")
		t.assert_eq(prov_opt.selected, 1, "rejected apply leaves ProviderModeOption on user selection")
		t.assert_eq(url_in.text, "https://remote.example.com/v1", "rejected apply leaves typed URL intact for correction")

		# Fix URL to valid loopback, survive more 8 Hz ticks, and commit cleanly
		url_in.text = "http://127.0.0.1:8088/v1"
		sm._process(0.2)
		hud.refresh_hud()
		prov_btn.pressed.emit()
		t.assert_eq(vb.provider_mode, "local_loopback_llm", "ApplyProviderButton commits local_loopback_llm after 8 Hz ticks")
		t.assert_eq(vb.local_endpoint_url, "http://127.0.0.1:8088/v1", "ApplyProviderButton commits custom loopback URL")

		# Interim STT preview in SettingsVoiceStatusLabel survives 8 Hz refresh_hud() ticks
		vb.set_stt_enabled(true)
		t.assert_true(vb.simulate_stt_transcript("check galley", false), "interim STT fires while Settings panel open")
		t.assert_contains(settings_status.text, "Hearing: check galley", "SettingsVoiceStatusLabel shows interim STT preview")
		for _j in range(4):
			sm._process(0.2)
			hud.refresh_hud()
		t.assert_contains(settings_status.text, "Hearing: check galley", "interim STT preview in SettingsVoiceStatusLabel survives 8 Hz refresh ticks")
		vb.set_keyboard_only_mode()

	# 2) Important #1 & #2a: Immediate barbell_plate_pairs sync after performLift/set_gym_barbell_load & no anim on invalid reps
	t.assert_false(ae.lift_anim_active, "lift_anim_active starts false")
	var bad_lift := hud.perform_gym_lift_set(120.0, 0)
	t.assert_false(bool(bad_lift.get("ok", true)), "perform_gym_lift_set(120, 0) fails cleanly")
	t.assert_false(ae.lift_anim_active, "invalid 0-rep lift does NOT trigger lift_anim_active")
	t.assert_eq(int((sm.get_bridge_state()["activitiesSummary"] as Dictionary)["barbell_plate_pairs"]), 3, "barbell_plate_pairs synced immediately to 3 pairs at 120 kg")

	hud.set_gym_barbell_load(180.0)
	t.assert_eq(int((sm.get_bridge_state()["activitiesSummary"] as Dictionary)["barbell_plate_pairs"]), 5, "set_gym_barbell_load(180) syncs barbell_plate_pairs immediately to 5")

	# Immediately after invoke_bridge_method("performLift", [240.0, 6]) WITHOUT calling _physics_process:
	var heavy_res: Variant = sm.invoke_bridge_method("performLift", [240.0, 6])
	t.assert_true(heavy_res is Dictionary and bool((heavy_res as Dictionary).get("ok", false)), "bridge performLift(240, 6) succeeds")
	t.assert_true(ae.lift_anim_active, "valid performLift(240, 6) triggers lift_anim_active")
	t.assert_eq(
		int((sm.get_bridge_state()["activitiesSummary"] as Dictionary)["barbell_plate_pairs"]),
		6,
		"bridge activitiesSummary.barbell_plate_pairs immediately reads 6 after performLift(240, 6)"
	)

	# 3) Important #2b: Bridge runDiaperCycle(180.0, false) immediately syncs BioLabsPanel Diaper UI controls
	hud.open_bio_labs_tab("diaper")
	var dp_force := hud.find_child("DiaperForceSpin", true, false) as SpinBox
	var dp_cal := hud.find_child("DiaperCalibratedCheck", true, false) as CheckBox
	t.assert_true(dp_force != null and dp_cal != null, "DiaperForceSpin and DiaperCalibratedCheck exist")
	if dp_force != null and dp_cal != null:
		t.assert_near(dp_force.value, 18.0, 0.1, "DiaperForceSpin starts at 18 N")
		t.assert_true(dp_cal.button_pressed, "DiaperCalibratedCheck starts checked")
		var dp_bridge: Variant = sm.invoke_bridge_method("runDiaperCycle", [180.0, false])
		t.assert_true(dp_bridge is Dictionary and bool((dp_bridge as Dictionary).get("jammed", false)), "bridge runDiaperCycle(180, false) jams")
		t.assert_near(dp_force.value, 180.0, 0.1, "DiaperForceSpin immediately synced to 180.0 after bridge runDiaperCycle")
		t.assert_false(dp_cal.button_pressed, "DiaperCalibratedCheck immediately synced to false after bridge runDiaperCycle")

	hud.close_all_panels()
	_free_node(main)


func _test_final_review_polish_regressions(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var vb: VoiceBridge = sm.voice_bridge

	# 1) BioLabsTabs tab 1 title renders cleanly as "Regen / Virtual Cell" without Godot '/' -> '_' sanitization
	var bio_tabs := hud.find_child("BioLabsTabs", true, false) as TabContainer
	t.assert_true(bio_tabs != null and bio_tabs.get_tab_count() == 4, "BioLabsTabs has 4 tabs")
	if bio_tabs != null:
		t.assert_eq(bio_tabs.get_tab_title(0), "Bioprinting", "BioLabsTabs tab 0 title is 'Bioprinting'")
		t.assert_eq(bio_tabs.get_tab_title(1), "Regen / Virtual Cell", "BioLabsTabs tab 1 title is exact 'Regen / Virtual Cell'")
		t.assert_eq(bio_tabs.get_tab_title(2), "Artificial Womb & Pins", "BioLabsTabs tab 2 title is 'Artificial Womb & Pins'")
		t.assert_eq(bio_tabs.get_tab_title(3), "Diaper Machine & Pin", "BioLabsTabs tab 3 title is 'Diaper Machine & Pin'")

	# 2) HazardTicker labels word-wrap inside bounded width without overflowing behind centered modals
	sm.sim.hazards.raise_hazard(
		"test_long_m2_hazard",
		"amber",
		"bio_wing",
		"Extended synthetic M2 bio wing alert text that must wrap cleanly inside the top-left hazard ticker box without stretching horizontally behind open modals",
		sm.sim.clock.sim_hours
	)
	hud.refresh_hud()
	var ticker := hud.find_child("HazardTicker", true, false) as Control
	t.assert_true(ticker != null and ticker.visible, "HazardTicker stays visible when hazards active")
	if ticker != null:
		var wrapped_labels := 0
		var stack: Array[Node] = [ticker]
		while not stack.is_empty():
			var cur: Node = stack.pop_back()
			if cur is Label:
				var lbl := cur as Label
				if lbl.text.begins_with("[AMBER] [bio_wing]"):
					wrapped_labels += 1
					t.assert_eq(lbl.autowrap_mode, TextServer.AUTOWRAP_WORD_SMART, "HazardTicker item label uses AUTOWRAP_WORD_SMART")
					t.assert_true(lbl.custom_minimum_size.x >= 336.0 and lbl.custom_minimum_size.x <= 360.0, "HazardTicker item label enforces wrapped width (got %.1f)" % lbl.custom_minimum_size.x)
			for ch in cur.get_children():
				stack.append(ch)
		t.assert_eq(wrapped_labels, 1, "found wrapped HazardTicker label for active long hazard")
		var ticker_min_w := ticker.get_combined_minimum_size().x
		t.assert_true(ticker_min_w <= 400.0, "HazardTicker minimum width stays bounded <= 400px (got %.1f)" % ticker_min_w)

	# 3) SettingsSavePanel ProviderStatusLabel clarifies M2 deterministic routing & updates cleanly on save/2 restore
	hud.open_panel("settings")
	var prov_opt := hud.find_child("ProviderModeOption", true, false) as OptionButton
	var url_in := hud.find_child("LocalEndpointInput", true, false) as LineEdit
	var prov_btn := hud.find_child("ApplyProviderButton", true, false) as Button
	var prov_lbl := hud.find_child("ProviderStatusLabel", true, false) as Label
	t.assert_true(
		prov_opt != null and url_in != null and prov_btn != null and prov_lbl != null,
		"Settings provider controls exist for save-restore status test"
	)
	if prov_opt != null and url_in != null and prov_btn != null and prov_lbl != null:
		var default_save := sm.sim.serialize_save_json()
		prov_opt.select(1)
		url_in.text = "http://127.0.0.1:8088/v1"
		prov_btn.pressed.emit()
		t.assert_eq(vb.provider_mode, "local_loopback_llm", "Apply commits local_loopback_llm")
		t.assert_contains(prov_lbl.text, "http://127.0.0.1:8088/v1", "ProviderStatusLabel includes saved loopback URL")
		t.assert_contains(prov_lbl.text.to_lower(), "offline deterministic fallback", "ProviderStatusLabel clarifies local loopback HTTP with offline deterministic fallback")
		_assert_pure_ascii_text(t, prov_lbl.text, "ProviderStatusLabel(loopback apply)")

		var loopback_save := sm.sim.serialize_save_json()

		# Switch back to offline_deterministic via UI
		prov_opt.select(0)
		prov_btn.pressed.emit()
		t.assert_eq(vb.provider_mode, "offline_deterministic", "Apply restores offline_deterministic")
		t.assert_contains(prov_lbl.text, "Offline Deterministic", "ProviderStatusLabel resets to Offline Deterministic")

		# Restore saved local_loopback_llm via load_save_json -> ProviderStatusLabel must update without clicking Apply
		var load_lb := sm.load_save_json(loopback_save)
		t.assert_true(bool(load_lb.get("ok", false)), "load_save_json restores local_loopback_llm save")
		t.assert_eq(prov_opt.selected, 1, "load_save_json selects Local Loopback LLM option")
		t.assert_eq(url_in.text, "http://127.0.0.1:8088/v1", "load_save_json restores custom loopback URL")
		t.assert_contains(prov_lbl.text, "http://127.0.0.1:8088/v1", "ProviderStatusLabel refreshed with restored loopback URL after load_save_json")
		t.assert_contains(prov_lbl.text.to_lower(), "offline deterministic fallback", "ProviderStatusLabel refreshed with loopback fallback status after load_save_json")
		_assert_pure_ascii_text(t, prov_lbl.text, "ProviderStatusLabel(loopback restore)")

		# Restore default offline_deterministic save -> ProviderStatusLabel resets cleanly
		var load_def := sm.load_save_json(default_save)
		t.assert_true(bool(load_def.get("ok", false)), "load_save_json restores offline_deterministic save")
		t.assert_eq(prov_opt.selected, 0, "load_save_json selects Offline Deterministic option")
		t.assert_contains(prov_lbl.text, "Offline Deterministic", "ProviderStatusLabel refreshed back to Offline Deterministic on save restore")

	# 4) WeatherSelector widened to >= 108px while ControlsRow & TopTelemetryBar still fit 1280x720
	var w_opt := hud.find_child("WeatherSelector", true, false) as OptionButton
	t.assert_true(w_opt != null, "WeatherSelector exists for width check")
	if w_opt != null:
		t.assert_true(w_opt.custom_minimum_size.x >= 108.0, "WeatherSelector custom_minimum_size.x >= 108.0 (got %.1f)" % w_opt.custom_minimum_size.x)
	var top_bar := hud.find_child("TopTelemetryBar", true, false) as Control
	var controls_row := top_bar.find_child("ControlsRow", true, false) as Control if top_bar != null else null
	var sum_w := 0.0
	if controls_row != null:
		for ch in controls_row.get_children():
			if ch is Control:
				sum_w += (ch as Control).get_combined_minimum_size().x + 4.0
	t.assert_true(sum_w <= 1220.0, "widened WeatherSelector keeps ControlsRow <= 1220px (got %.1f)" % sum_w)
	var bar_h := maxf(top_bar.size.y, top_bar.get_combined_minimum_size().y) if top_bar != null else 999.0
	t.assert_true(bar_h <= 92.0, "widened WeatherSelector keeps TopTelemetryBar height <= 92px (got %.1f)" % bar_h)

	hud.close_all_panels()
	_free_node(main)
