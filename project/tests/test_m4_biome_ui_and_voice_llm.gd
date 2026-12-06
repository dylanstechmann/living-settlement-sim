extends RefCounted


func run(t: TestHarness) -> void:
	_test_boot_defaults_dialogue_bridge_and_compact_top_bar(t)
	_test_offworld_biome_panel_switching_gravity_and_eclss_hazards(t)
	_test_chat_and_settings_provider_controls_single_stt_tts_and_save_v4(t)
	_test_m4_js_bridge_properties_and_methods(t)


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


func _collect_buttons_under(root_node: Node) -> Array[BaseButton]:
	var out: Array[BaseButton] = []
	if root_node == null:
		return out
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is BaseButton:
			out.append(cur as BaseButton)
		for ch in cur.get_children():
			stack.append(ch)
	return out


func _audit_panel_ascii_and_close_button(t: TestHarness, panel: Node, panel_name: String) -> void:
	var found_close := false
	var stack: Array[Node] = [panel]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is Button:
			var b := cur as Button
			_assert_pure_ascii_text(t, b.text, "%s/%s" % [panel_name, b.name])
			if b.name == "ModalCloseButton":
				t.assert_eq(b.text, "X Close [Esc]", "%s ModalCloseButton uses ASCII 'X Close [Esc]'" % panel_name)
				found_close = true
		elif cur is Label:
			_assert_pure_ascii_text(t, (cur as Label).text, "%s/%s" % [panel_name, cur.name])
		elif cur is RichTextLabel:
			_assert_pure_ascii_text(t, (cur as RichTextLabel).get_parsed_text(), "%s/%s" % [panel_name, cur.name])
		elif cur is OptionButton:
			var ob := cur as OptionButton
			for oi in range(ob.item_count):
				_assert_pure_ascii_text(t, ob.get_item_text(oi), "%s/%s[%d]" % [panel_name, ob.name, oi])
		for ch in cur.get_children():
			stack.append(ch)
	t.assert_true(found_close, "%s includes ModalCloseButton 'X Close [Esc]'" % panel_name)


func _test_boot_defaults_dialogue_bridge_and_compact_top_bar(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	# 1) DialogueBridge node wired under Main with strict Keyboard-Only / Offline Deterministic / Lazy Worker defaults
	var db_node := sm.get_node_or_null("DialogueBridge")
	t.assert_true(db_node is DialogueBridge, "main.tscn contains DialogueBridge child node")
	var db_prop: Variant = sm.get("dialogue_bridge")
	t.assert_true(db_prop is DialogueBridge, "SettlementMain exposes dialogue_bridge property")
	if db_prop is DialogueBridge:
		var db := db_prop as DialogueBridge
		t.assert_false(db.worker_started, "dialogue_bridge.worker_started == false at initial boot")
		t.assert_eq(db.provider_mode, "offline_deterministic", "dialogue_bridge boots in offline_deterministic")
		t.assert_eq(db.llm_model, VoiceBridge.DEFAULT_LLM_MODEL, "dialogue_bridge defaults llm_model to local-instruct")
		t.assert_true(db.sim == sm.sim, "dialogue_bridge bound to live SettlementSim")
		t.assert_true(db.voice_bridge == sm.voice_bridge, "dialogue_bridge bound to live VoiceBridge")

	t.assert_false(sm.voice_bridge.stt_enabled, "STT defaults OFF at boot")
	t.assert_false(sm.voice_bridge.tts_enabled, "TTS defaults OFF at boot")

	# 2) Biome defaults strictly to Earth Underground (FL), 1.0g, OffWorldSurfaceRig hidden
	t.assert_eq(sm.sim.biome_id, "earth_underground_fl", "sim boots on earth_underground_fl")
	t.assert_eq(sm.world_builder.active_biome_id, "earth_underground_fl", "world_builder boots on earth_underground_fl")
	t.assert_false(sm.world_builder.offworld_surface_rig.visible, "OffWorldSurfaceRig hidden on Earth boot")
	t.assert_near(sm.player.gravity_scale, 1.0, 1e-4, "player boots with 1.0g gravity_scale")

	# 3) TopTelemetryBar includes compact Biome button, FOCUS_NONE on all buttons, ControlsRow <= 1220px, height <= 92px
	var top_bar := hud.find_child("TopTelemetryBar", true, false) as Control
	t.assert_true(top_bar != null, "TopTelemetryBar exists")
	var biome_btn := hud.find_child("QuickBtn_biome", true, false) as Button
	t.assert_true(biome_btn != null, "TopTelemetryBar has QuickBtn_biome button")
	if biome_btn != null:
		t.assert_eq(biome_btn.text, "Biome", "QuickBtn_biome uses compact ASCII label 'Biome'")
		t.assert_eq(biome_btn.focus_mode, Control.FOCUS_NONE, "QuickBtn_biome uses FOCUS_NONE")
		_assert_pure_ascii_text(t, biome_btn.text, "QuickBtn_biome")

	if top_bar != null:
		var top_btns := _collect_buttons_under(top_bar)
		t.assert_true(top_btns.size() > 0, "TopTelemetryBar contains buttons")
		for b in top_btns:
			t.assert_eq(b.focus_mode, Control.FOCUS_NONE, "TopTelemetryBar button %s uses FOCUS_NONE" % b.name)
			_assert_pure_ascii_text(t, b.text, "TopTelemetryBar/%s" % b.name)

		var controls_row := top_bar.find_child("ControlsRow", true, false) as Control
		t.assert_true(controls_row != null, "ControlsRow exists inside TopTelemetryBar")
		var sum_w := 0.0
		if controls_row != null:
			for ch in controls_row.get_children():
				if ch is Control:
					sum_w += (ch as Control).get_combined_minimum_size().x + 4.0
		t.assert_true(sum_w <= 1220.0, "ControlsRow fits on 1 row within 1280px with Biome button (sum=%.1f <= 1220px)" % sum_w)
		var bar_h := maxf(top_bar.size.y, top_bar.get_combined_minimum_size().y)
		t.assert_true(bar_h <= 92.0, "TopTelemetryBar stays compact with Biome button (height=%.1f <= 92px)" % bar_h)

	_free_node(main)


func _test_offworld_biome_panel_switching_gravity_and_eclss_hazards(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var player: PlayerController = sm.player

	# 1) Open OffWorldBiomePanel via canonical key & aliases, verify input capture & pure ASCII
	var panel := hud.find_child("OffWorldBiomePanel", true, false) as Control
	t.assert_true(panel != null, "OffWorldBiomePanel exists in HudController")
	t.assert_true(hud.open_panel("eclss"), "open_panel('eclss') alias opens biome panel")
	t.assert_eq(hud.get_active_panel(), "biome", "alias 'eclss' resolves to active_panel == 'biome'")
	hud.close_all_panels()
	t.assert_true(hud.open_panel("offworld"), "open_panel('offworld') alias opens biome panel")
	t.assert_eq(hud.get_active_panel(), "biome", "alias 'offworld' resolves to active_panel == 'biome'")
	t.assert_true(player.ui_captures_input, "opening OffWorldBiomePanel sets player.ui_captures_input == true")
	t.assert_true(panel != null and panel.visible, "OffWorldBiomePanel is visible when opened")

	if panel != null:
		_audit_panel_ascii_and_close_button(t, panel, "OffWorldBiomePanel")

	# 2) Scenario buttons switch all 4 biomes, updating 3D OffWorldSurfaceRig & PlayerController gravity_scale
	var btn_earth := hud.find_child("BiomeBtn_earth_underground_fl", true, false) as Button
	var btn_lunar := hud.find_child("BiomeBtn_lunar_south_pole", true, false) as Button
	var btn_mars := hud.find_child("BiomeBtn_martian_lava_tube", true, false) as Button
	var btn_orbital := hud.find_child("BiomeBtn_orbital_spin_ring", true, false) as Button
	var badge_lbl := hud.find_child("BiomeBadgeLabel", true, false) as Label
	t.assert_true(
		btn_earth != null and btn_lunar != null and btn_mars != null and btn_orbital != null and badge_lbl != null,
		"all 4 biome switcher buttons and BiomeBadgeLabel exist"
	)
	if btn_earth == null or btn_lunar == null or btn_mars == null or btn_orbital == null or badge_lbl == null:
		_free_node(main)
		return

	btn_lunar.pressed.emit()
	t.assert_eq(sm.sim.biome_id, "lunar_south_pole", "Lunar button switches sim to lunar_south_pole")
	t.assert_eq(sm.world_builder.active_biome_id, "lunar_south_pole", "WorldBuilder switches to lunar_south_pole")
	t.assert_true(sm.world_builder.offworld_surface_rig.visible, "OffWorldSurfaceRig visible on Lunar South Pole")
	t.assert_near(player.gravity_scale, 0.165, 1e-3, "Lunar South Pole sets player gravity_scale to 0.165")
	t.assert_contains(badge_lbl.text, "Lunar South Pole", "BiomeBadgeLabel shows Lunar South Pole")

	btn_orbital.pressed.emit()
	t.assert_eq(sm.sim.biome_id, "orbital_spin_ring", "Orbital button switches sim to orbital_spin_ring")
	t.assert_true(sm.world_builder.offworld_surface_rig.visible, "OffWorldSurfaceRig visible on Orbital Spin-Ring")
	t.assert_near(player.gravity_scale, 0.65, 1e-3, "Orbital Spin-Ring sets player gravity_scale to 0.65")

	btn_mars.pressed.emit()
	t.assert_eq(sm.sim.biome_id, "martian_lava_tube", "Mars button switches sim to martian_lava_tube")
	t.assert_true(sm.world_builder.offworld_surface_rig.visible, "OffWorldSurfaceRig visible on Martian Lava Tube")
	t.assert_near(player.gravity_scale, 0.379, 1e-3, "Martian Lava Tube sets player gravity_scale to 0.379")
	t.assert_contains(badge_lbl.text, "Martian", "BiomeBadgeLabel shows Martian Lava Tube")

	# 3) O2 Architecture switching, focus-safe 8 Hz SpinBox edits, and Solid Carbon telemetry
	var arch_ppa := hud.find_child("EclssArchBtn_sabatier_plus_ppa", true, false) as Button
	var arch_pyro := hud.find_child("EclssArchBtn_sabatier_plus_ch4_pyrolysis_mode_a", true, false) as Button
	var arch_bosch := hud.find_child("EclssArchBtn_standalone_bosch_mode_b", true, false) as Button
	var o2_slider := hud.find_child("EclssO2RecoverySlider", true, false) as HSlider
	var o2_spin := hud.find_child("EclssO2RecoverySpin", true, false) as SpinBox
	var fission_spin := hud.find_child("EclssFissionSpin", true, false) as SpinBox
	var rad_slider := hud.find_child("EclssRadiatorSlider", true, false) as HSlider
	var rad_spin := hud.find_child("EclssRadiatorSpin", true, false) as SpinBox
	var scrub_spin := hud.find_child("EclssScrubberSpin", true, false) as SpinBox
	var apply_btn := hud.find_child("EclssApplyButton", true, false) as Button
	var scram_btn := hud.find_child("EclssScramButton", true, false) as Button
	var vent_btn := hud.find_child("EclssVentButton", true, false) as Button
	var step_btn := hud.find_child("EclssStep1hButton", true, false) as Button
	var hazard_banner := hud.find_child("EclssHazardBanner", true, false) as Control
	var hazard_lbl := hud.find_child("EclssHazardLabel", true, false) as Label
	var details_lbl := hud.find_child("EclssDetailsLabel", true, false) as Label
	var dust_btn := hud.find_child("BiomeWeatherBtn_mars_dust_72h", true, false) as Button
	t.assert_true(
		arch_ppa != null and arch_pyro != null and arch_bosch != null
		and o2_spin != null and fission_spin != null and rad_spin != null and scrub_spin != null
		and apply_btn != null and scram_btn != null and vent_btn != null and step_btn != null
		and hazard_banner != null and hazard_lbl != null and details_lbl != null and dust_btn != null,
		"all OffWorldBiomePanel ECLSS architecture, SpinBox, action, weather, and telemetry controls exist"
	)
	if arch_ppa == null or o2_spin == null or rad_spin == null or apply_btn == null or vent_btn == null or scram_btn == null or step_btn == null or hazard_banner == null or hazard_lbl == null:
		_free_node(main)
		return

	arch_ppa.pressed.emit()
	t.assert_eq(sm.sim.offworld_eclss.architecture_id, "sabatier_plus_ppa", "Sabatier + PPA button switches ECLSS architecture")

	if o2_slider != null:
		t.assert_near(o2_slider.step, 0.1, 1e-6, "EclssO2RecoverySlider uses 0.1 step for exact 83.1% ceiling")
	t.assert_near(o2_spin.step, 0.1, 1e-6, "EclssO2RecoverySpin uses 0.1 step for exact 83.1% ceiling")
	if rad_slider != null:
		t.assert_near(rad_slider.max_value, OffWorldEclssSim.MAX_RADIATOR_AREA_M2, 1e-4, "EclssRadiatorSlider max matches MAX_RADIATOR_AREA_M2 (250)")
	t.assert_near(rad_spin.max_value, OffWorldEclssSim.MAX_RADIATOR_AREA_M2, 1e-4, "EclssRadiatorSpin max matches MAX_RADIATOR_AREA_M2 (250)")

	# Focus-safe SpinBox edit survives 8 Hz refresh_hud() ticks and commits via .apply() on Apply click
	o2_spin.get_line_edit().grab_focus()
	o2_spin.get_line_edit().text = "78.0"
	for _i in range(4):
		sm._process(0.15)
		hud.refresh_hud()
	t.assert_eq(o2_spin.get_line_edit().text, "78.0", "8 Hz refresh_hud() preserves focused EclssO2RecoverySpin edit")
	apply_btn.pressed.emit()
	t.assert_near(sm.sim.offworld_eclss.effective_o2_recovery_pct, 78.0, 0.1, "Apply ECLSS commits 78.0% O2 recovery under sabatier_plus_ppa")
	t.assert_gt(sm.sim.offworld_eclss.alpha_ch4_h2_recovery, 0.7, "78% O2 recovery computes alpha > 0.7")

	# Solid-carbon producing mode (CH4 Pyrolysis Mode A) + 1h step updates solid carbon & cartridge mass
	arch_pyro.pressed.emit()
	step_btn.pressed.emit()
	t.assert_gt(sm.sim.offworld_eclss.solid_carbon_kg, 0.0, "CH4 Pyrolysis Mode A accumulates solid_carbon_kg after +1h step")
	t.assert_gt(sm.sim.offworld_eclss.carbon_cartridge_mass_kg, 0.0, "CH4 Pyrolysis Mode A accumulates carbon_cartridge_mass_kg")
	t.assert_contains(details_lbl.text, "Solid Carbon:", "EclssDetailsLabel displays solid carbon & cartridge mass")

	# 4) Zero-lockout undersized radiator -> red eclss_radiator_overheat hazard & red banner
	rad_spin.get_line_edit().text = "15"
	apply_btn.pressed.emit()
	t.assert_near(sm.sim.offworld_eclss.radiator_area_m2, 15.0, 0.1, "EclssRadiatorSpin accepts 15 m2 with zero safety lockout")
	t.assert_true(sm.sim.hazards.has_hazard("eclss_radiator_overheat"), "undersized 15 m2 radiator raises eclss_radiator_overheat")
	t.assert_eq(str(sm.sim.hazards.active_hazards["eclss_radiator_overheat"].get("severity", "")), "red", "15 m2 radiator triggers RED overheat severity")
	t.assert_true(hazard_banner.visible, "EclssHazardBanner visible on radiator overheat")
	t.assert_contains(hazard_lbl.text.to_lower(), "radiator", "EclssHazardLabel reports radiator overheat")
	_assert_pure_ascii_text(t, hazard_lbl.text, "EclssHazardLabel(overheat)")
	t.assert_true(sm.world_builder.radiator_wings_node.scale.x < 0.5, "3D RadiatorWings scale shrinks when radiator undersized")

	# Restore radiator to safe 140 m2 -> overheat clears
	rad_spin.get_line_edit().text = "140"
	apply_btn.pressed.emit()
	t.assert_false(sm.sim.hazards.has_hazard("eclss_radiator_overheat"), "140 m2 radiator clears eclss_radiator_overheat")

	# 5) Zero-lockout manual vent valve -> red eclss_cabin_depressurization hazard
	vent_btn.pressed.emit()
	t.assert_true(sm.sim.offworld_eclss.vent_valve_open, "Toggle Manual Vent Valve opens vent_valve_open without lockout")
	sm.advance_sim_hours(2.0)
	t.assert_true(sm.sim.offworld_eclss.cabin_pressure_kpa < 72.0, "open vent valve depressurizes cabin below 72 kPa")
	t.assert_true(sm.sim.hazards.has_hazard("eclss_cabin_depressurization"), "venting raises eclss_cabin_depressurization")
	t.assert_eq(str(sm.sim.hazards.active_hazards["eclss_cabin_depressurization"].get("severity", "")), "red", "depressurization < 72 kPa is RED")
	t.assert_true(hazard_banner.visible, "EclssHazardBanner visible on depressurization")
	t.assert_contains(hazard_lbl.text.to_lower(), "depressurization", "EclssHazardLabel reports depressurization")

	# 6) Reactor SCRAM + Mars dust 72h weather button
	scram_btn.pressed.emit()
	t.assert_true(sm.sim.offworld_eclss.scram_test_active, "Toggle Reactor SCRAM enables scram_test_active")
	t.assert_near(sm.sim.offworld_eclss.fission_output_kwe, 0.0, 1e-4, "SCRAM drops fission_output_kwe to 0.0 kWe")
	t.assert_true(sm.sim.hazards.has_hazard("eclss_fission_scram"), "SCRAM raises eclss_fission_scram hazard")

	dust_btn.pressed.emit()
	t.assert_eq(sm.sim.weather.active_sequence_id, "mars_dust_72h", "Mars Dust 72h button starts mars_dust_72h sequence")

	# 7) Returning to Earth FL clears off-world hazards, hides rig, and restores 1.0g
	btn_earth.pressed.emit()
	t.assert_eq(sm.sim.biome_id, "earth_underground_fl", "Earth button restores earth_underground_fl")
	t.assert_false(sm.world_builder.offworld_surface_rig.visible, "returning to Earth hides OffWorldSurfaceRig")
	t.assert_near(player.gravity_scale, 1.0, 1e-4, "returning to Earth restores 1.0g gravity_scale")
	t.assert_false(sm.sim.hazards.has_hazard("eclss_cabin_depressurization"), "returning to Earth clears depressurization hazard")
	t.assert_false(sm.sim.hazards.has_hazard("eclss_fission_scram"), "returning to Earth clears fission SCRAM hazard")
	t.assert_false(hazard_banner.visible, "returning to Earth hides EclssHazardBanner")

	# Esc closes panel cleanly
	var esc := InputEventKey.new()
	esc.pressed = true
	esc.echo = false
	esc.physical_keycode = KEY_ESCAPE
	esc.keycode = KEY_ESCAPE
	hud._input(esc)
	t.assert_eq(hud.get_active_panel(), "", "Esc closes OffWorldBiomePanel")
	t.assert_false(player.ui_captures_input, "closing OffWorldBiomePanel restores ui_captures_input == false")

	_free_node(main)


func _test_chat_and_settings_provider_controls_single_stt_tts_and_save_v4(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var vb: VoiceBridge = sm.voice_bridge
	var db: DialogueBridge = sm.get("dialogue_bridge") as DialogueBridge
	if db == null:
		t.fail("SettlementMain.dialogue_bridge is null")
		_free_node(main)
		return

	# 1) RobotChatDrawer 3-way provider selector & status pill
	hud.open_panel("chat")
	var chat_panel := hud.find_child("RobotChatDrawer", true, false) as Control
	if chat_panel != null:
		_audit_panel_ascii_and_close_button(t, chat_panel, "RobotChatDrawer")

	var btn_off := hud.find_child("ChatProviderBtn_offline_deterministic", true, false) as Button
	var btn_webgpu := hud.find_child("ChatProviderBtn_browser_webgpu_llm", true, false) as Button
	var btn_loop := hud.find_child("ChatProviderBtn_local_loopback_llm", true, false) as Button
	var pill_lbl := hud.find_child("DialogueProviderStatusLabel", true, false) as Label
	var kb_btn := hud.find_child("KeyboardOnlyButton", true, false) as Button
	t.assert_true(
		btn_off != null and btn_webgpu != null and btn_loop != null and pill_lbl != null and kb_btn != null,
		"RobotChatDrawer 3-way provider buttons and live status pill exist"
	)
	if btn_off == null or btn_webgpu == null or btn_loop == null or pill_lbl == null or kb_btn == null:
		_free_node(main)
		return

	t.assert_contains(pill_lbl.text, "Offline Deterministic", "initial chat provider pill shows Offline Deterministic")

	# Switch to Browser WebGPU AI -> worker stays strictly lazy (worker_started == false)
	btn_webgpu.pressed.emit()
	t.assert_eq(db.provider_mode, "browser_webgpu_llm", "ChatProviderBtn switches DialogueBridge to browser_webgpu_llm")
	t.assert_eq(vb.provider_mode, "browser_webgpu_llm", "VoiceBridge synced to browser_webgpu_llm")
	t.assert_false(db.worker_started, "selecting browser_webgpu_llm does NOT eagerly spawn worker before message submit")
	t.assert_contains(pill_lbl.text, db.active_backend_label, "chat provider pill truthfully reflects active_backend_label")
	var prov_status_lbl := hud.find_child("ProviderStatusLabel", true, false) as Label
	if prov_status_lbl != null:
		t.assert_contains(prov_status_lbl.text, db.active_backend_label, "ProviderStatusLabel refreshed on provider_state_changed")

	# Submit chat command in browser_webgpu_llm headless -> clean deterministic fallback, 1 transcript render
	var renders_before := hud.chat_transcript_render_count
	var reqs_before := db.total_requests
	var res_chat := hud.submit_chat_message("atlas-01", "eclss status")
	t.assert_true(bool(res_chat.get("ok", false)), "submit_chat_message succeeds via DialogueBridge")
	t.assert_eq(str(res_chat.get("tool_called", "")), "report_lab_metrics", "eclss status routes to report_lab_metrics")
	t.assert_eq(db.total_requests, reqs_before + 1, "keyboard submit executes exactly 1 DialogueBridge request")
	t.assert_eq(hud.chat_transcript_render_count, renders_before + 1, "keyboard submit triggers exactly 1 ChatTranscript render")
	t.assert_contains(hud.get_chat_transcript_text(), "Biome & ECLSS", "chat transcript shows live ECLSS reply")

	# Switch to Local Loopback LLM and back to Offline Deterministic
	btn_loop.pressed.emit()
	t.assert_eq(db.provider_mode, "local_loopback_llm", "ChatProviderBtn switches to local_loopback_llm")
	t.assert_contains(pill_lbl.text, "Local Loopback LLM", "chat provider pill reflects Local Loopback LLM")
	btn_off.pressed.emit()
	t.assert_eq(db.provider_mode, "offline_deterministic", "ChatProviderBtn restores offline_deterministic")

	# 2) CRITICAL: Single-owner STT -> DialogueBridge -> Tool -> TTS (NO double-submission, NO double-TTS!)
	vb.set_stt_enabled(true)
	vb.set_tts_enabled(true)
	var reqs_pre_stt := db.total_requests
	var tts_pre_stt := vb.tts_spoken_count
	var log_pre_stt := hud.get_chat_log().size()

	t.assert_true(vb.simulate_stt_transcript("eclss status", true), "STT final transcript accepted")
	t.assert_eq(db.total_requests, reqs_pre_stt + 1, "STT triggers EXACTLY ONE DialogueBridge submission (no double-submit)")
	t.assert_eq(vb.tts_spoken_count, tts_pre_stt + 1, "STT reply triggers EXACTLY ONE TTS utterance (no double-TTS)")
	t.assert_eq(hud.get_chat_log().size(), log_pre_stt + 2, "STT appends exactly 1 user entry + 1 robot reply entry")

	# 2b) End-to-end async DialogueBridge request -> [Thinking...] pill -> single transcript + single TTS on completion
	var async_renders_pre := hud.chat_transcript_render_count
	var async_tts_pre := vb.tts_spoken_count
	var ext_req_id := db.begin_external_request("atlas-01", "check habitat oxygen", "keyboard", "browser_webgpu_llm")
	t.assert_true(db.request_in_flight, "async request sets dialogue_bridge.request_in_flight == true")
	t.assert_contains(pill_lbl.text, "Thinking...", "chat provider pill indicates Thinking... while async request in flight")
	var ing_res := db.ingest_provider_response(ext_req_id, {
		"ok": true,
		"tool_called": "report_lab_metrics",
		"tool_args": {"lab": "eclss"},
		"latency_ms": 18.0,
	})
	t.assert_true(bool(ing_res.get("ok", false)), "ingest_provider_response resolves async request cleanly")
	t.assert_false(db.request_in_flight, "request_in_flight cleared after async response")
	t.assert_false(pill_lbl.text.contains("Thinking..."), "Thinking... indicator cleared after async response")
	t.assert_eq(hud.chat_transcript_render_count, async_renders_pre + 1, "async response renders ChatTranscript exactly once")
	t.assert_eq(vb.tts_spoken_count, async_tts_pre + 1, "async response triggers exactly one TTS utterance")
	t.assert_contains(hud.get_chat_transcript_text(), "check habitat oxygen", "async user_text logged in ChatTranscript")

	# One-click Keyboard Only preset disables STT & TTS cleanly
	kb_btn.pressed.emit()
	t.assert_false(vb.stt_enabled, "KeyboardOnlyButton disables STT")
	t.assert_false(vb.tts_enabled, "KeyboardOnlyButton disables TTS")
	var tts_after_kb := vb.tts_spoken_count
	hud.submit_chat_message("atlas-01", "status")
	t.assert_eq(vb.tts_spoken_count, tts_after_kb, "Keyboard-Only chat never speaks TTS")

	# 3) SettingsSavePanel 3-way OptionButton, focus-safe LlmModelInput, and save/4 placeholder
	hud.open_panel("settings")
	var settings_panel := hud.find_child("SettingsSavePanel", true, false) as Control
	if settings_panel != null:
		_audit_panel_ascii_and_close_button(t, settings_panel, "SettingsSavePanel")

	var prov_opt := hud.find_child("ProviderModeOption", true, false) as OptionButton
	var model_in := hud.find_child("LlmModelInput", true, false) as LineEdit
	var model_btn := hud.find_child("ApplyLlmModelButton", true, false) as Button
	var save_txt := hud.find_child("SaveJsonText", true, false) as TextEdit
	t.assert_true(
		prov_opt != null and model_in != null and model_btn != null and save_txt != null,
		"SettingsSavePanel includes 3-way ProviderModeOption, LlmModelInput, ApplyLlmModelButton, and SaveJsonText"
	)
	if prov_opt != null and model_in != null and model_btn != null and save_txt != null:
		t.assert_eq(prov_opt.item_count, 3, "ProviderModeOption exposes all 3 providers (Offline, Loopback, WebGPU)")
		t.assert_contains(save_txt.placeholder_text, SettlementSim.SAVE_SCHEMA, "SaveJsonText placeholder references " + SettlementSim.SAVE_SCHEMA)

		# Focus-safe 8 Hz edit of LlmModelInput
		model_in.grab_focus()
		model_in.text = "qwen2.5:3b-instruct"
		for _j in range(4):
			sm._process(0.2)
			hud.refresh_hud()
		t.assert_eq(model_in.text, "qwen2.5:3b-instruct", "8 Hz refresh_hud() preserves focused LlmModelInput edit")
		model_btn.pressed.emit()
		t.assert_eq(db.llm_model, "qwen2.5:3b-instruct", "ApplyLlmModelButton commits dialogue_bridge.llm_model")
		t.assert_eq(vb.llm_model, "qwen2.5:3b-instruct", "ApplyLlmModelButton syncs voice_bridge.llm_model")
		t.assert_eq(str(sm.sim.voice_settings.get("llm_model", "")), "qwen2.5:3b-instruct", "ApplyLlmModelButton persists llm_model in sim.voice_settings")

		# Settings ProviderModeOption index 2 selects Browser WebGPU AI without launching worker
		var prov_apply_btn := hud.find_child("ApplyProviderButton", true, false) as Button
		t.assert_true(prov_apply_btn != null, "ApplyProviderButton exists")
		if prov_apply_btn != null:
			prov_opt.select(2)
			prov_apply_btn.pressed.emit()
			t.assert_eq(db.provider_mode, "browser_webgpu_llm", "Settings ProviderModeOption index 2 commits browser_webgpu_llm")
			t.assert_false(db.worker_started, "Settings switch to browser_webgpu_llm keeps worker lazy")

			# Invalid non-ASCII model name inside ApplyProviderButton surfaces clear error in ProviderStatusLabel
			var saved_model := db.llm_model
			model_in.text = char(8212) + char(8212)
			prov_apply_btn.pressed.emit()
			t.assert_eq(db.llm_model, saved_model, "ApplyProviderButton rejects invalid non-ASCII model without mutating llm_model")
			if prov_status_lbl != null:
				t.assert_contains(prov_status_lbl.text.to_lower(), "rejected", "ApplyProviderButton surfaces invalid LLM model error in ProviderStatusLabel")

	# 4) Atomic save/4 round-trip restores biome, 3D rig, gravity, ECLSS, and DialogueBridge provider without launching worker
	sm.call("set_biome_scenario", "orbital_spin_ring")
	sm.call("set_eclss_architecture", "standalone_bosch_mode_b")
	sm.call("set_eclss_controls", {"target_o2_recovery_pct": 83.1, "radiator_area_m2": 240.0})
	sm.call("set_dialogue_provider", "browser_webgpu_llm")
	sm.call("set_llm_model", "qwen2.5:3b-instruct")
	var saved_v4 := sm.sim.serialize_save_json()
	t.assert_contains(saved_v4, SettlementSim.SAVE_SCHEMA, "serialize_save_json writes " + SettlementSim.SAVE_SCHEMA)

	# Mutate back to Earth / baseline / offline
	sm.call("set_biome_scenario", "earth_underground_fl")
	sm.call("set_eclss_architecture", "oga_sabatier_baseline")
	sm.call("set_dialogue_provider", "offline_deterministic")
	sm.call("set_llm_model", "local-instruct")
	t.assert_eq(sm.sim.biome_id, "earth_underground_fl", "mutated back to Earth prior to save/4 load")

	var load_res := sm.load_save_json(saved_v4)
	t.assert_true(bool(load_res.get("ok", false)), "load_save_json succeeds for M4 save/4 payload")
	t.assert_eq(sm.sim.biome_id, "orbital_spin_ring", "save/4 restores sim.biome_id == orbital_spin_ring")
	t.assert_eq(sm.world_builder.active_biome_id, "orbital_spin_ring", "save/4 restores WorldBuilder biome visuals")
	t.assert_true(sm.world_builder.offworld_surface_rig.visible, "save/4 restores visible OffWorldSurfaceRig")
	t.assert_near(sm.player.gravity_scale, 0.65, 1e-3, "save/4 restores player gravity_scale == 0.65")
	t.assert_eq(sm.sim.offworld_eclss.architecture_id, "standalone_bosch_mode_b", "save/4 restores ECLSS architecture")
	t.assert_near(sm.sim.offworld_eclss.target_o2_recovery_pct, 83.095825, 0.1, "save/4 restores exact 83.1% stoichiometric ceiling")
	t.assert_near(sm.sim.offworld_eclss.radiator_area_m2, 240.0, 0.1, "save/4 restores radiator_area_m2 == 240.0 without 200 m2 truncation")
	t.assert_gt(sm.sim.offworld_eclss.thermal_load_kw, 0.0, "paused load_save_json immediately computes exact thermal_load_kw")
	t.assert_gt(sm.sim.offworld_eclss.radiator_required_m2, 0.0, "paused load_save_json immediately computes exact radiator_required_m2")
	t.assert_eq(db.provider_mode, "browser_webgpu_llm", "save/4 restores dialogue_bridge.provider_mode")
	t.assert_eq(db.llm_model, "qwen2.5:3b-instruct", "save/4 restores dialogue_bridge.llm_model")
	t.assert_false(db.worker_started, "save/4 restore does NOT eagerly start browser LLM worker")
	if model_in != null:
		t.assert_eq(model_in.text, "qwen2.5:3b-instruct", "save/4 syncs Settings LlmModelInput")
	var rad_spin := hud.find_child("EclssRadiatorSpin", true, false) as SpinBox
	if rad_spin != null:
		t.assert_near(rad_spin.value, 240.0, 0.1, "save/4 syncs EclssRadiatorSpin to 240.0 without truncation")

	hud.close_all_panels()
	_free_node(main)


func _test_m4_js_bridge_properties_and_methods(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain

	# 1) WEB_BRIDGE_BOOTSTRAP_JS declares all additive M4 properties & methods
	for token in [
		"biomeId",
		"biomeState",
		"eclssState",
		"dialogueProviderState",
		"setBiomeScenario",
		"setEclssArchitecture",
		"setEclssControls",
		"setDialogueProvider",
		"setLlmModel",
		"sendRobotDialogueAsync",
		"sendRobotChat",
	]:
		t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, token, "WEB_BRIDGE_BOOTSTRAP_JS declares M4 token: " + token)

	# 2) Initial get_bridge_state() preserves M1+M2+M3 keys and includes all 4 M4 keys
	var st := sm.get_bridge_state()
	for req_key in [
		"ready", "cameraMode", "cashUsd", "activePanel", "qualityTier",
		"voiceSettings", "bioLabsSummary", "kitchenSummary", "activitiesSummary",
		"visualAssetTier", "tier1LoadedCount", "softContactState",
		"biomeId", "biomeState", "eclssState", "dialogueProviderState",
	]:
		t.assert_true(st.has(req_key), "get_bridge_state() includes key: " + req_key)

	t.assert_eq(str(st["biomeId"]), "earth_underground_fl", "bridge biomeId defaults to earth_underground_fl")
	var b0: Dictionary = st["biomeState"]
	t.assert_near(float(b0.get("gravityScale", 0.0)), 1.0, 1e-3, "bridge biomeState.gravityScale defaults to 1.0")
	var dp0: Dictionary = st["dialogueProviderState"]
	t.assert_eq(str(dp0.get("providerMode", "")), "offline_deterministic", "bridge dialogueProviderState.providerMode defaults to offline_deterministic")
	t.assert_false(bool(dp0.get("workerStarted", true)), "bridge dialogueProviderState.workerStarted defaults to false")

	# 3) setBiomeScenario via invoke_bridge_method
	var bad_biome: Variant = sm.invoke_bridge_method("setBiomeScenario", ["jupiter_cloud_city"])
	t.assert_true(bad_biome is Dictionary and not bool((bad_biome as Dictionary).get("ok", true)), "bridge rejects unknown biome")
	var ok_biome: Variant = sm.invoke_bridge_method("setBiomeScenario", ["lunar_south_pole"])
	t.assert_true(ok_biome is Dictionary and bool((ok_biome as Dictionary).get("ok", false)), "bridge setBiomeScenario('lunar_south_pole') succeeds")
	t.assert_eq(str(sm.get_bridge_state()["biomeId"]), "lunar_south_pole", "bridge biomeId updated to lunar_south_pole")
	t.assert_near(sm.player.gravity_scale, 0.165, 1e-3, "bridge setBiomeScenario updates player gravity_scale")
	t.assert_true(sm.world_builder.offworld_surface_rig.visible, "bridge setBiomeScenario shows OffWorldSurfaceRig")

	# 4) setEclssArchitecture & setEclssControls (both Dictionary and JSON String + camelCase support)
	var bad_arch: Variant = sm.invoke_bridge_method("setEclssArchitecture", ["warp_core"])
	t.assert_true(bad_arch is Dictionary and not bool((bad_arch as Dictionary).get("ok", true)), "bridge rejects unknown ECLSS architecture")
	var ok_arch: Variant = sm.invoke_bridge_method("setEclssArchitecture", ["sabatier_plus_ppa"])
	t.assert_true(ok_arch is Dictionary and bool((ok_arch as Dictionary).get("ok", false)), "bridge setEclssArchitecture('sabatier_plus_ppa') succeeds")
	t.assert_eq(str((sm.get_bridge_state()["eclssState"] as Dictionary).get("architectureId", "")), "sabatier_plus_ppa", "bridge eclssState.architectureId updated")

	var ctrl_dict: Variant = sm.invoke_bridge_method("setEclssControls", [{
		"target_o2_recovery_pct": 79.0,
		"radiator_area_m2": 18.0,
		"vent_valve_open": true,
	}])
	t.assert_true(ctrl_dict is Dictionary and bool((ctrl_dict as Dictionary).get("ok", false)), "bridge setEclssControls(Dictionary) succeeds")
	var ec1: Dictionary = sm.get_bridge_state()["eclssState"]
	t.assert_near(float(ec1.get("effectiveO2RecoveryPct", 0.0)), 79.0, 0.1, "bridge eclssState reflects 79.0% O2 recovery")
	t.assert_near(float(ec1.get("radiatorAreaM2", 0.0)), 18.0, 0.1, "bridge eclssState reflects 18.0 m2 radiator")
	t.assert_true(sm.sim.hazards.has_hazard("eclss_radiator_overheat"), "bridge undersized radiator raises eclss_radiator_overheat")

	var ctrl_json: Variant = sm.invoke_bridge_method("setEclssControls", ['{"radiatorAreaM2": 120.0, "ventValveOpen": false, "scramTestActive": true}'])
	t.assert_true(ctrl_json is Dictionary and bool((ctrl_json as Dictionary).get("ok", false)), "bridge setEclssControls(JSON string with camelCase) succeeds")
	var ec2: Dictionary = sm.get_bridge_state()["eclssState"]
	t.assert_near(float(ec2.get("radiatorAreaM2", 0.0)), 120.0, 0.1, "bridge JSON string updates radiatorAreaM2 to 120.0")
	t.assert_false(bool(ec2.get("ventValveOpen", true)), "bridge JSON string closes ventValveOpen")
	t.assert_true(bool(ec2.get("scramTestActive", false)), "bridge JSON string activates scramTestActive")
	t.assert_false(sm.sim.hazards.has_hazard("eclss_radiator_overheat"), "restoring 120 m2 clears overheat hazard")

	# 5) setDialogueProvider, setLlmModel, sendRobotDialogueAsync, and sendRobotChat
	var p_web: Variant = sm.invoke_bridge_method("setDialogueProvider", ["browser_webgpu_llm"])
	t.assert_true(p_web is Dictionary and bool((p_web as Dictionary).get("ok", false)), "bridge setDialogueProvider('browser_webgpu_llm') succeeds")
	t.assert_eq(str((sm.get_bridge_state()["dialogueProviderState"] as Dictionary).get("providerMode", "")), "browser_webgpu_llm", "bridge reflects browser_webgpu_llm")

	var p_bad_url: Variant = sm.invoke_bridge_method("setDialogueProvider", ["local_loopback_llm", "https://evil.example.com/v1"])
	t.assert_true(p_bad_url is Dictionary and not bool((p_bad_url as Dictionary).get("ok", true)), "bridge rejects non-loopback endpoint URL")

	var m_res: Variant = sm.invoke_bridge_method("setLlmModel", ["llama3.2:3b"])
	t.assert_true(m_res is Dictionary and bool((m_res as Dictionary).get("ok", false)), "bridge setLlmModel('llama3.2:3b') succeeds")
	t.assert_eq(str((sm.get_bridge_state()["dialogueProviderState"] as Dictionary).get("llmModel", "")), "llama3.2:3b", "bridge dialogueProviderState reflects llama3.2:3b")

	sm.invoke_bridge_method("setDialogueProvider", ["offline_deterministic"])
	var async_res: Variant = sm.invoke_bridge_method("sendRobotDialogueAsync", ["atlas-01", "eclss status"])
	t.assert_true(async_res is Dictionary and bool((async_res as Dictionary).get("ok", false)), "bridge sendRobotDialogueAsync succeeds")
	t.assert_eq(str((async_res as Dictionary).get("tool_called", "")), "report_lab_metrics", "bridge sendRobotDialogueAsync routes eclss status")
	t.assert_eq(str((async_res as Dictionary).get("provider_used", "")), "offline_deterministic", "bridge sendRobotDialogueAsync reports provider_used")

	var chat_res: Variant = sm.invoke_bridge_method("sendRobotChat", ["atlas-01", "follow me"])
	t.assert_true(chat_res is Dictionary and str((chat_res as Dictionary).get("tool_called", "")) == "follow_player", "bridge sendRobotChat routes cleanly through DialogueBridge")

	var pose_res: Variant = sm.invoke_bridge_method("setPlayerPose", ["1e500", 0.0, 2.0, 545.0])
	t.assert_true(pose_res is Dictionary and bool((pose_res as Dictionary).get("ok", false)), "bridge setPlayerPose handles huge string float & wraps yaw")
	if pose_res is Dictionary:
		var pos_arr: Array = (pose_res as Dictionary).get("position", [])
		if pos_arr.size() == 3:
			t.assert_near(float(pos_arr[0]), 0.0, 1e-4, "_arg_float ignores infinite string '1e500' and falls back to 0.0")
		t.assert_near(float((pose_res as Dictionary).get("yaw_deg", 0.0)), -175.0, 1e-4, "setPlayerPose wraps 545 deg to -175 deg")

	_free_node(main)
