extends RefCounted


func run(t: TestHarness) -> void:
	_test_boot_lazy_worker_tier1_and_compact_top_bar(t)
	_test_soft_contact_panel_ascii_input_capture_and_nominal_vs_overload(t)
	_test_bench_switching_controls_focus_guard_and_play_pause(t)
	_test_visual_asset_tier_toggle_sidecar_and_save_v3_roundtrip(t)
	_test_m3_js_bridge_properties_and_methods(t)
	_test_fix_round_1_regressions(t)
	_test_m20_soft_contact_control_mode_ui_and_bridge(t)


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


func _test_boot_lazy_worker_tier1_and_compact_top_bar(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	# 1) MuJoCoBridge node exists in main.tscn and is wired with strict lazy worker boot (worker_started == false)
	var mj_node := sm.get_node_or_null("MuJoCoBridge")
	t.assert_true(mj_node is MuJoCoBridge, "main.tscn contains MuJoCoBridge child node")
	var mj_prop: Variant = sm.get("mujoco_bridge")
	t.assert_true(mj_prop is MuJoCoBridge, "SettlementMain exposes mujoco_bridge property")
	if mj_prop is MuJoCoBridge:
		var mjb := mj_prop as MuJoCoBridge
		t.assert_false(mjb.worker_started, "Review Focus #3: mujoco_bridge.worker_started == false at initial boot")
		t.assert_false(sm.sim.soft_contact.worker_started, "sim.soft_contact.worker_started == false at initial boot")
		t.assert_eq(sm.sim.soft_contact.backend_mode, "analytical_soft_contact", "initial backend_mode is analytical_soft_contact")

	# 2) Tier-1 PBR assets load automatically at boot (>= 12 instances)
	t.assert_eq(sm.sim.visual_asset_tier, "tier1", "SettlementSim defaults to tier1 visual_asset_tier")
	t.assert_eq(sm.world_builder.visual_asset_tier, "tier1", "WorldBuilder boots with tier1 visual_asset_tier")
	t.assert_true(
		sm.world_builder.tier1_visual_instance_count >= 12,
		"WorldBuilder boots with >= 12 Tier-1 PBR visual instances (got %d)" % sm.world_builder.tier1_visual_instance_count
	)

	# 3) TopTelemetryBar includes compact Bench button, FOCUS_NONE on all buttons, ControlsRow <= 1220px, height <= 92px
	var top_bar := hud.find_child("TopTelemetryBar", true, false) as Control
	t.assert_true(top_bar != null, "TopTelemetryBar exists")
	var bench_btn := hud.find_child("QuickBtn_soft_contact", true, false) as Button
	t.assert_true(bench_btn != null, "TopTelemetryBar has QuickBtn_soft_contact button")
	if bench_btn != null:
		t.assert_eq(bench_btn.text, "Bench", "QuickBtn_soft_contact uses compact label 'Bench'")
		t.assert_eq(bench_btn.focus_mode, Control.FOCUS_NONE, "QuickBtn_soft_contact has FOCUS_NONE")
		_assert_pure_ascii_text(t, bench_btn.text, "QuickBtn_soft_contact")

	if top_bar != null:
		var top_btns := _collect_buttons_under(top_bar)
		t.assert_true(top_btns.size() > 0, "TopTelemetryBar has buttons to verify FOCUS_NONE")
		for b in top_btns:
			t.assert_eq(b.focus_mode, Control.FOCUS_NONE, "TopTelemetryBar button %s has FOCUS_NONE" % b.name)

		var controls_row := top_bar.find_child("ControlsRow", true, false) as Control
		t.assert_true(controls_row != null, "ControlsRow exists inside TopTelemetryBar")
		var sum_w := 0.0
		if controls_row != null:
			for ch in controls_row.get_children():
				if ch is Control:
					sum_w += (ch as Control).get_combined_minimum_size().x + 4.0
		t.assert_true(sum_w <= 1220.0, "ControlsRow fits on 1 row within 1280px with Bench button (sum=%.1f <= 1220px)" % sum_w)
		var bar_h := maxf(top_bar.size.y, top_bar.get_combined_minimum_size().y)
		t.assert_true(bar_h <= 92.0, "TopTelemetryBar remains compact with Bench button (height=%.1f <= 92px)" % bar_h)

	_free_node(main)


func _test_soft_contact_panel_ascii_input_capture_and_nominal_vs_overload(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var player: PlayerController = sm.player

	# Open SoftContactPanel via QuickBtn or open_panel
	var panel := hud.find_child("SoftContactPanel", true, false) as Control
	t.assert_true(panel != null, "SoftContactPanel exists in HudController")
	t.assert_true(hud.open_panel("soft_contact"), "open_panel('soft_contact') succeeds")
	t.assert_eq(hud.get_active_panel(), "soft_contact", "active_panel == 'soft_contact'")
	t.assert_true(player.ui_captures_input, "opening soft_contact sets player.ui_captures_input == true")
	t.assert_true(panel != null and panel.visible, "SoftContactPanel is visible when opened")

	# Pure ASCII audit across every label, button, option button, and RichTextLabel in SoftContactPanel
	var found_close := false
	if panel != null:
		var stack: Array[Node] = [panel]
		while not stack.is_empty():
			var cur: Node = stack.pop_back()
			if cur is Button:
				var b := cur as Button
				_assert_pure_ascii_text(t, b.text, "SoftContactPanel/%s" % b.name)
				if b.name == "ModalCloseButton":
					t.assert_eq(b.text, "X Close [Esc]", "SoftContactPanel ModalCloseButton uses ASCII 'X Close [Esc]'")
					found_close = true
			elif cur is Label:
				_assert_pure_ascii_text(t, (cur as Label).text, "SoftContactPanel/%s" % cur.name)
			elif cur is RichTextLabel:
				_assert_pure_ascii_text(t, (cur as RichTextLabel).get_parsed_text(), "SoftContactPanel/%s" % cur.name)
			elif cur is OptionButton:
				var ob := cur as OptionButton
				for oi in range(ob.item_count):
					_assert_pure_ascii_text(t, ob.get_item_text(oi), "SoftContactPanel/%s[%d]" % [ob.name, oi])
			for ch in cur.get_children():
				stack.append(ch)
	t.assert_true(found_close, "SoftContactPanel includes ModalCloseButton 'X Close [Esc]'")

	var backend_lbl := hud.find_child("SoftContactBackendLabel", true, false) as Label
	var force_spin := hud.find_child("SoftContactForceSpin", true, false) as SpinBox
	var speed_spin := hud.find_child("SoftContactSpeedSpin", true, false) as SpinBox
	var comp_spin := hud.find_child("SoftContactComplianceSpin", true, false) as SpinBox
	var step_btn := hud.find_child("SoftContactStepButton", true, false) as Button
	var reset_btn := hud.find_child("SoftContactResetButton", true, false) as Button
	var hazard_banner := hud.find_child("SoftContactHazardBanner", true, false) as Control
	var hazard_lbl := hud.find_child("SoftContactHazardLabel", true, false) as Label
	var force_bar := hud.find_child("SoftContactForceBar", true, false) as ProgressBar
	var qpos_lbl := hud.find_child("SoftContactQposLabel", true, false) as Label

	t.assert_true(
		backend_lbl != null and force_spin != null and speed_spin != null and comp_spin != null
		and step_btn != null and reset_btn != null and hazard_banner != null and hazard_lbl != null
		and force_bar != null and qpos_lbl != null,
		"all SoftContactPanel core controls and telemetry widgets exist"
	)
	if backend_lbl == null or force_spin == null or step_btn == null or reset_btn == null or hazard_banner == null:
		_free_node(main)
		return

	t.assert_contains(backend_lbl.text, "Analytical Soft-Contact Fallback", "backend status pill shows Analytical Soft-Contact Fallback in headless")

	# Nominal 6 N step on bioprint_gripper_bench
	force_spin.get_line_edit().text = "6"
	step_btn.pressed.emit()
	t.assert_eq(sm.sim.soft_contact.active_bench_id, "bioprint_gripper_bench", "active bench is bioprint_gripper_bench")
	t.assert_true(sm.sim.soft_contact.ncon >= 1, "nominal 6 N step yields ncon >= 1")
	t.assert_true(sm.sim.soft_contact.peak_force_n > 0.5 and sm.sim.soft_contact.peak_force_n < 12.0, "nominal 6 N peak force stays safely below 12 N threshold")
	t.assert_false(sm.sim.soft_contact.fault_active, "nominal 6 N step keeps fault_active == false")
	t.assert_false(sm.sim.hazards.has_hazard("mujoco_bioprint_crush"), "nominal 6 N does not raise mujoco_bioprint_crush")
	t.assert_false(hazard_banner.visible, "hazard banner hidden under nominal 6 N load")
	t.assert_gt(force_bar.value, 10.0, "Contact Force ProgressBar displays live positive force")
	t.assert_contains(qpos_lbl.text, "[", "qpos readout renders vector preview")

	# Unsafe 90 N typed directly into SpinBox (zero safety lockout; .apply() commits without blur/Enter)
	force_spin.get_line_edit().grab_focus()
	force_spin.get_line_edit().text = "90"
	sm._process(0.15)
	hud.refresh_hud()
	t.assert_eq(force_spin.get_line_edit().text, "90", "8 Hz refresh_hud() never clobbers focused SoftContactForceSpin")

	step_btn.pressed.emit()
	t.assert_near(sm.sim.soft_contact.target_force_n, 90.0, 0.01, "Step Bench calls .apply() and commits unclamped 90 N")
	t.assert_gt(sm.sim.soft_contact.peak_force_n, 12.0, "90 N overload exceeds 12 N hydrogel rupture threshold")
	t.assert_true(sm.sim.soft_contact.fault_active, "90 N overload sets fault_active == true")
	t.assert_true(sm.sim.hazards.has_hazard("mujoco_bioprint_crush"), "90 N overload raises mujoco_bioprint_crush in HazardEngine")
	t.assert_true(hazard_banner.visible, "SoftContactHazardBanner visible on 90 N overload")
	t.assert_contains(hazard_lbl.text, "Hydrogel Vascular Rupture", "Hazard banner displays Hydrogel Vascular Rupture reason")
	_assert_pure_ascii_text(t, hazard_lbl.text, "SoftContactHazardLabel(overload)")

	# Reset Bench clears fault, hazard, and banner
	reset_btn.pressed.emit()
	t.assert_false(sm.sim.soft_contact.fault_active, "Reset Bench clears fault_active")
	t.assert_eq(sm.sim.soft_contact.ncon, 0, "Reset Bench clears ncon to 0")
	t.assert_eq(sm.sim.soft_contact.step_count, 0, "Reset Bench clears step_count to 0")
	t.assert_false(sm.sim.hazards.has_hazard("mujoco_bioprint_crush"), "Reset Bench clears mujoco_bioprint_crush hazard")
	t.assert_false(hazard_banner.visible, "Reset Bench hides hazard banner")

	# External WASM snapshot updates backend pill text cleanly
	var mjb: MuJoCoBridge = sm.get("mujoco_bridge") as MuJoCoBridge
	if mjb != null:
		mjb.ingest_external_snapshot({
			"ok": true,
			"bench_id": "bioprint_gripper_bench",
			"backend_mode": "mujoco_wasm_worker",
			"sim_time_s": 0.05,
			"steps_run": 25,
			"ncon": 8,
			"contact_force_n": 4.02,
			"peak_force_n": 6.07,
			"indentation_mm": 1.21,
			"qpos": [0.001, 0.001, 0.0],
			"all_finite": true,
		})
		t.assert_contains(backend_lbl.text, "MuJoCo 4.1.0 WASM Worker", "backend status pill reflects live WASM worker mode")

	# Esc closes panel and restores player input capture == false
	var esc := InputEventKey.new()
	esc.pressed = true
	esc.echo = false
	esc.physical_keycode = KEY_ESCAPE
	esc.keycode = KEY_ESCAPE
	hud._input(esc)
	t.assert_eq(hud.get_active_panel(), "", "Esc closes SoftContactPanel cleanly")
	t.assert_false(player.ui_captures_input, "closing SoftContactPanel restores player.ui_captures_input == false")

	_free_node(main)


func _test_bench_switching_controls_focus_guard_and_play_pause(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	hud.open_panel("soft_contact")
	var btn_diaper := hud.find_child("SoftContactBenchBtn_diaper_soft_actuator_bench", true, false) as Button
	var btn_drone := hud.find_child("SoftContactBenchBtn_drone_fixture_assembly_bench", true, false) as Button
	var force_spin := hud.find_child("SoftContactForceSpin", true, false) as SpinBox
	var force_slider := hud.find_child("SoftContactForceSlider", true, false) as HSlider
	var speed_spin := hud.find_child("SoftContactSpeedSpin", true, false) as SpinBox
	var comp_spin := hud.find_child("SoftContactComplianceSpin", true, false) as SpinBox
	var step_btn := hud.find_child("SoftContactStepButton", true, false) as Button
	var play_btn := hud.find_child("SoftContactPlayPauseButton", true, false) as Button
	var reset_btn := hud.find_child("SoftContactResetButton", true, false) as Button

	t.assert_true(
		btn_diaper != null and btn_drone != null and force_spin != null and force_slider != null
		and speed_spin != null and comp_spin != null and step_btn != null and play_btn != null and reset_btn != null,
		"all SoftContactPanel bench/slider/play controls exist"
	)
	if btn_diaper == null or btn_drone == null or force_spin == null or speed_spin == null or comp_spin == null or step_btn == null or play_btn == null:
		_free_node(main)
		return

	# 1) Switch to Diaper M01 Soft Actuator bench
	btn_diaper.pressed.emit()
	t.assert_eq(sm.sim.soft_contact.active_bench_id, "diaper_soft_actuator_bench", "Bench button switches to diaper_soft_actuator_bench")
	t.assert_near(force_spin.value, 12.0, 0.01, "Diaper bench syncs Force SpinBox to 12.0 N nominal")

	# Slider updates SpinBox cleanly without feedback loops
	force_slider.value = 120.0
	t.assert_near(force_spin.value, 120.0, 0.01, "Force slider syncs to Force SpinBox")
	step_btn.pressed.emit()
	t.assert_true(sm.sim.soft_contact.fault_active, "120 N on diaper bench triggers fault")
	t.assert_true(sm.sim.hazards.has_hazard("mujoco_diaper_pinch"), "120 N on diaper bench raises mujoco_diaper_pinch")
	reset_btn.pressed.emit()
	t.assert_false(sm.sim.hazards.has_hazard("mujoco_diaper_pinch"), "Reset clears mujoco_diaper_pinch")

	# 2) Switch to Drone R2 Fixture bench + focus-safe Speed & Compliance SpinBoxes
	btn_drone.pressed.emit()
	t.assert_eq(sm.sim.soft_contact.active_bench_id, "drone_fixture_assembly_bench", "Bench button switches to drone_fixture_assembly_bench")
	t.assert_near(force_spin.value, 10.0, 0.01, "Drone bench syncs Force SpinBox to 10.0 N nominal")

	speed_spin.get_line_edit().grab_focus()
	speed_spin.get_line_edit().text = "1.75"
	comp_spin.get_line_edit().text = "1.8"
	for _i in range(4):
		sm._process(0.15)
		hud.refresh_hud()
	t.assert_eq(speed_spin.get_line_edit().text, "1.75", "8 Hz refresh preserves focused Speed SpinBox edit")
	t.assert_eq(comp_spin.get_line_edit().text, "1.8", "8 Hz refresh preserves typed Compliance SpinBox edit")

	force_spin.get_line_edit().text = "100"
	step_btn.pressed.emit()
	t.assert_near(sm.sim.soft_contact.actuator_speed, 1.75, 0.01, "Step Bench applies typed Speed SpinBox (1.75)")
	t.assert_near(sm.sim.soft_contact.pad_compliance, 1.8, 0.01, "Step Bench applies typed Compliance SpinBox (1.8)")
	t.assert_true(sm.sim.hazards.has_hazard("mujoco_fixture_jam"), "100 N on drone bench raises mujoco_fixture_jam")
	reset_btn.pressed.emit()
	t.assert_false(sm.sim.hazards.has_hazard("mujoco_fixture_jam"), "Reset clears mujoco_fixture_jam")

	# 3) Play / Pause continuous stepping + automatic pause on panel close
	force_spin.get_line_edit().text = "10"
	t.assert_false(sm.sim.soft_contact.running, "bench starts paused")
	t.assert_eq(play_btn.text, "Play", "Play/Pause button shows 'Play' when paused")
	play_btn.pressed.emit()
	t.assert_true(sm.sim.soft_contact.running, "clicking Play sets sim.soft_contact.running == true")
	t.assert_eq(play_btn.text, "Pause", "Play/Pause button switches to 'Pause' when running")

	var steps_before := sm.sim.soft_contact.step_count
	sm._process(0.12)
	sm._process(0.12)
	t.assert_gt(sm.sim.soft_contact.step_count, steps_before, "main._process steps soft-contact bench continuously while Play active")

	# Clicking Pause stops continuous stepping
	play_btn.pressed.emit()
	t.assert_false(sm.sim.soft_contact.running, "clicking Pause stops sim.soft_contact.running")
	var steps_paused := sm.sim.soft_contact.step_count
	sm._process(0.15)
	sm._process(0.15)
	t.assert_eq(sm.sim.soft_contact.step_count, steps_paused, "paused bench does not step during main._process")

	# Closing SoftContactPanel stops Play cleanly
	play_btn.pressed.emit()
	t.assert_true(sm.sim.soft_contact.running, "re-enabled Play before close")
	hud.close_all_panels()
	t.assert_false(sm.sim.soft_contact.running, "closing SoftContactPanel stops Play automatically")
	var steps_closed := sm.sim.soft_contact.step_count
	sm._process(0.15)
	sm._process(0.15)
	t.assert_eq(sm.sim.soft_contact.step_count, steps_closed, "closed bench stops stepping during main._process")

	_free_node(main)


func _test_visual_asset_tier_toggle_sidecar_and_save_v3_roundtrip(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	hud.open_panel("settings")
	var btn_t1 := hud.find_child("VisualTier1Button", true, false) as Button
	var btn_t0 := hud.find_child("VisualTier0Button", true, false) as Button
	var status_lbl := hud.find_child("VisualTierStatusLabel", true, false) as Label
	var sidecar_in := hud.find_child("SoftContactSidecarUrlInput", true, false) as LineEdit
	var sidecar_btn := hud.find_child("ApplySidecarUrlButton", true, false) as Button
	var sidecar_lbl := hud.find_child("SoftContactSidecarStatusLabel", true, false) as Label

	t.assert_true(
		btn_t1 != null and btn_t0 != null and status_lbl != null
		and sidecar_in != null and sidecar_btn != null and sidecar_lbl != null,
		"SettingsSavePanel includes Visual Assets tier toggle and MuJoCo Sidecar controls"
	)
	if btn_t1 == null or btn_t0 == null or status_lbl == null or sidecar_in == null or sidecar_btn == null or sidecar_lbl == null:
		_free_node(main)
		return

	_assert_pure_ascii_text(t, btn_t1.text, "VisualTier1Button")
	_assert_pure_ascii_text(t, btn_t0.text, "VisualTier0Button")
	_assert_pure_ascii_text(t, status_lbl.text, "VisualTierStatusLabel")
	t.assert_contains(status_lbl.text, "Tier-1 PBR GLB", "initial VisualTierStatusLabel shows Tier-1 PBR GLB")

	# Toggle to Tier-0 Blockout via Settings UI button
	var initial_t1_count := sm.world_builder.tier1_visual_instance_count
	btn_t0.pressed.emit()
	t.assert_eq(sm.sim.visual_asset_tier, "tier0", "VisualTier0Button updates sim.visual_asset_tier == tier0")
	t.assert_eq(sm.world_builder.visual_asset_tier, "tier0", "VisualTier0Button updates world_builder.visual_asset_tier == tier0")
	t.assert_eq(sm.world_builder.tier1_visual_instance_count, 0, "Tier-0 Blockout detaches all PBR visual instances (count == 0)")
	t.assert_contains(status_lbl.text, "Tier-0 Blockout", "VisualTierStatusLabel shows Tier-0 Blockout")

	# Toggle back to Tier-1 PBR GLB via Settings UI button
	btn_t1.pressed.emit()
	t.assert_eq(sm.sim.visual_asset_tier, "tier1", "VisualTier1Button restores sim.visual_asset_tier == tier1")
	t.assert_eq(sm.world_builder.tier1_visual_instance_count, initial_t1_count, "VisualTier1Button restores exact Tier-1 PBR instance count")
	t.assert_contains(status_lbl.text, "Tier-1 PBR GLB", "VisualTierStatusLabel restores Tier-1 PBR GLB")

	# Sidecar URL focus-safe 8 Hz edit + loopback-only enforcement
	sidecar_in.grab_focus()
	sidecar_in.text = "http://localhost:8765"
	for _i in range(4):
		sm._process(0.15)
		hud.refresh_hud()
	t.assert_eq(sidecar_in.text, "http://localhost:8765", "8 Hz refresh_hud() never clobbers typed MuJoCo sidecar URL")

	sidecar_in.text = "https://remote.example.com:8765"
	sidecar_btn.pressed.emit()
	t.assert_eq(sm.sim.soft_contact.sidecar_url, "http://127.0.0.1:8765", "remote sidecar URL rejected without mutating sidecar_url")
	t.assert_eq(sidecar_in.text, "https://remote.example.com:8765", "rejected sidecar URL left in input for typo correction")
	t.assert_contains(sidecar_lbl.text.to_lower(), "loopback", "sidecar status displays loopback validation error")

	sidecar_in.text = "http://localhost:8765"
	sidecar_btn.pressed.emit()
	t.assert_eq(sm.sim.soft_contact.sidecar_url, "http://localhost:8765", "valid loopback sidecar URL accepted and stored")

	# Save/3 round-trip restores visual_asset_tier + soft_contact state without launching web worker
	sm.call("set_visual_asset_tier", "tier0")
	sm.call("select_soft_contact_bench", "drone_fixture_assembly_bench")
	sm.call("set_soft_contact_command", 100.0, 1.3, 0.85)
	sm.call("step_soft_contact", 25)
	t.assert_true(sm.sim.soft_contact.fault_active, "pre-save drone bench overload active")
	var saved_v3 := sm.sim.serialize_save_json()
	t.assert_contains(saved_v3, SettlementSim.SAVE_SCHEMA, "exported save uses " + SettlementSim.SAVE_SCHEMA)

	# Mutate back to defaults
	sm.call("set_visual_asset_tier", "tier1")
	sm.call("select_soft_contact_bench", "bioprint_gripper_bench")
	sm.call("reset_soft_contact_bench")
	t.assert_true(sm.world_builder.tier1_visual_instance_count >= 12, "mutated back to tier1 before restore")
	t.assert_eq(sm.sim.soft_contact.active_bench_id, "bioprint_gripper_bench", "mutated back to bioprint bench before restore")

	# Load save/3 -> must restore visual_asset_tier == tier0 (0 PBR instances) & drone bench fault, with worker_started == false
	var load_res := sm.load_save_json(saved_v3)
	t.assert_true(bool(load_res.get("ok", false)), "load_save_json succeeds for save/3 payload")
	t.assert_eq(sm.sim.visual_asset_tier, "tier0", "save/3 restore sets sim.visual_asset_tier == tier0")
	t.assert_eq(sm.world_builder.visual_asset_tier, "tier0", "save/3 restore updates WorldBuilder to tier0")
	t.assert_eq(sm.world_builder.tier1_visual_instance_count, 0, "save/3 restore detaches PBR instances for tier0")
	t.assert_eq(sm.sim.soft_contact.active_bench_id, "drone_fixture_assembly_bench", "save/3 restore recovers drone_fixture_assembly_bench")
	t.assert_true(sm.sim.soft_contact.fault_active, "save/3 restore recovers soft_contact fault_active")
	t.assert_near(sm.sim.soft_contact.target_force_n, 100.0, 0.01, "save/3 restore recovers target_force_n == 100")
	t.assert_eq(sm.sim.soft_contact.sidecar_url, "http://localhost:8765", "save/3 restore recovers sidecar_url")
	var mjb: MuJoCoBridge = sm.get("mujoco_bridge") as MuJoCoBridge
	if mjb != null:
		t.assert_false(mjb.worker_started, "save/3 restore does not eagerly launch WASM web worker")

	hud.close_all_panels()
	_free_node(main)


func _test_m3_js_bridge_properties_and_methods(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain

	# 1) WEB_BRIDGE_BOOTSTRAP_JS declares all additive M3 properties and methods
	for token in [
		"visualAssetTier",
		"tier1LoadedCount",
		"softContactState",
		"setVisualAssetTier",
		"selectSoftContactBench",
		"setSoftContactCommand",
		"stepSoftContact",
		"resetSoftContactBench",
	]:
		t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, token, "WEB_BRIDGE_BOOTSTRAP_JS declares M3 token: " + token)

	# 2) Initial get_bridge_state() preserves M1+M2 keys and includes all M3 keys
	var st := sm.get_bridge_state()
	for req_key in [
		"ready", "cameraMode", "cashUsd", "activePanel", "qualityTier",
		"voiceSettings", "bioLabsSummary", "kitchenSummary", "activitiesSummary",
		"visualAssetTier", "tier1LoadedCount", "softContactState",
	]:
		t.assert_true(st.has(req_key), "get_bridge_state() includes key: " + req_key)

	t.assert_eq(str(st["visualAssetTier"]), "tier1", "bridge visualAssetTier defaults to tier1")
	t.assert_true(int(st["tier1LoadedCount"]) >= 12, "bridge tier1LoadedCount >= 12 at boot")
	var sc0: Dictionary = st["softContactState"]
	t.assert_false(bool(sc0.get("workerStarted", true)), "bridge softContactState.workerStarted == false at boot")
	t.assert_eq(str(sc0.get("benchId", "")), "bioprint_gripper_bench", "bridge softContactState.benchId defaults to bioprint_gripper_bench")
	t.assert_eq(str(sc0.get("mujocoVersion", "")), "4.1.0", "bridge softContactState.mujocoVersion == 4.1.0")

	# 3) setVisualAssetTier("tier0") and ("tier1") via invoke_bridge_method
	var r_t0: Variant = sm.invoke_bridge_method("setVisualAssetTier", ["tier0"])
	t.assert_true(r_t0 is Dictionary and bool((r_t0 as Dictionary).get("ok", false)), "bridge setVisualAssetTier('tier0') succeeds")
	t.assert_eq(str(sm.get_bridge_state()["visualAssetTier"]), "tier0", "bridge visualAssetTier == tier0")
	t.assert_eq(int(sm.get_bridge_state()["tier1LoadedCount"]), 0, "bridge tier1LoadedCount == 0 under tier0")

	var r_t1: Variant = sm.invoke_bridge_method("setVisualAssetTier", ["tier1"])
	t.assert_true(r_t1 is Dictionary and bool((r_t1 as Dictionary).get("ok", false)), "bridge setVisualAssetTier('tier1') succeeds")
	t.assert_eq(str(sm.get_bridge_state()["visualAssetTier"]), "tier1", "bridge visualAssetTier == tier1")
	t.assert_true(int(sm.get_bridge_state()["tier1LoadedCount"]) >= 12, "bridge tier1LoadedCount >= 12 restored under tier1")

	# 4) openPanel("soft_contact") + selectSoftContactBench + setSoftContactCommand + stepSoftContact + resetSoftContactBench
	t.assert_eq(sm.invoke_bridge_method("openPanel", ["soft_contact"]), true, "bridge openPanel('soft_contact') succeeds")
	t.assert_eq(str(sm.get_bridge_state()["activePanel"]), "soft_contact", "bridge activePanel == soft_contact")

	var sel_res: Variant = sm.invoke_bridge_method("selectSoftContactBench", ["bioprint_gripper_bench"])
	t.assert_true(sel_res is Dictionary and bool((sel_res as Dictionary).get("ok", false)), "bridge selectSoftContactBench succeeds")

	# Null-safe partial command (omitted speed/compliance)
	var cmd_nom: Variant = sm.invoke_bridge_method("setSoftContactCommand", [6.0, null, null])
	t.assert_true(cmd_nom is Dictionary and bool((cmd_nom as Dictionary).get("ok", false)), "null-safe bridge setSoftContactCommand([6.0, null, null]) succeeds")

	var step_nom: Variant = sm.invoke_bridge_method("stepSoftContact", [25])
	t.assert_true(step_nom is Dictionary and bool((step_nom as Dictionary).get("ok", false)), "bridge stepSoftContact(25) succeeds")
	var sc_nom: Dictionary = sm.get_bridge_state()["softContactState"]
	t.assert_true(int(sc_nom.get("ncon", 0)) >= 1, "bridge nominal step produces ncon >= 1")
	t.assert_true(float(sc_nom.get("peakForceN", 999.0)) < 12.0, "bridge nominal step peakForceN < 12 N")
	t.assert_false(bool(sc_nom.get("faultActive", true)), "bridge nominal step faultActive == false")

	# Unsafe 90 N via bridge -> raises mujoco_bioprint_crush
	var cmd_over: Variant = sm.invoke_bridge_method("setSoftContactCommand", [90.0, 0.8, 1.0])
	t.assert_true(cmd_over is Dictionary and bool((cmd_over as Dictionary).get("ok", false)), "bridge setSoftContactCommand(90, 0.8, 1.0) accepted unclamped")
	var step_over: Variant = sm.invoke_bridge_method("stepSoftContact", [])
	t.assert_true(step_over is Dictionary and bool((step_over as Dictionary).get("ok", false)), "bridge stepSoftContact() with default steps succeeds")
	var sc_over: Dictionary = sm.get_bridge_state()["softContactState"]
	t.assert_true(bool(sc_over.get("faultActive", false)), "bridge 90 N overload sets faultActive == true")
	t.assert_true(bool(sc_over.get("hazardTriggered", false)), "bridge 90 N overload sets hazardTriggered == true")
	t.assert_gt(float(sc_over.get("peakForceN", 0.0)), 12.0, "bridge 90 N overload peakForceN > 12 N")
	t.assert_true(sm.sim.hazards.has_hazard("mujoco_bioprint_crush"), "bridge 90 N overload raises mujoco_bioprint_crush")

	# Reset via bridge clears fault & hazard
	var rst_res: Variant = sm.invoke_bridge_method("resetSoftContactBench", [])
	t.assert_true(rst_res is Dictionary and bool((rst_res as Dictionary).get("ok", false)), "bridge resetSoftContactBench() succeeds")
	var sc_rst: Dictionary = sm.get_bridge_state()["softContactState"]
	t.assert_false(bool(sc_rst.get("faultActive", true)), "bridge reset clears faultActive")
	t.assert_eq(int(sc_rst.get("ncon", -1)), 0, "bridge reset clears ncon to 0")
	t.assert_false(sm.sim.hazards.has_hazard("mujoco_bioprint_crush"), "bridge reset clears mujoco_bioprint_crush")

	_free_node(main)


func _test_fix_round_1_regressions(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var mjb: MuJoCoBridge = sm.mujoco_bridge

	# 1) Important #1a: load_save_json auto-pauses soft_contact.running even when save/3 captured running == true
	sm.select_soft_contact_bench("bioprint_gripper_bench")
	sm.step_soft_contact(25)
	sm.set_soft_contact_running(true)
	t.assert_true(sm.sim.soft_contact.running, "pre-save soft_contact.running == true")
	var saved_steps := sm.sim.soft_contact.step_count
	var running_save := sm.sim.serialize_save_json()
	t.assert_contains(running_save, "\"running\": true", "save/3 payload preserves running == true for pure sim round-trip")

	# Reset & load via SettlementMain.load_save_json -> must auto-pause without launching worker or stepping on _process
	sm.reset_soft_contact_bench()
	var load_res := sm.load_save_json(running_save)
	t.assert_true(bool(load_res.get("ok", false)), "load_save_json succeeds for running=true save/3 payload")
	t.assert_false(sm.sim.soft_contact.running, "Important #1: load_save_json auto-pauses sim.soft_contact.running")
	t.assert_false(mjb.worker_started, "Important #1: load_save_json keeps mujoco_bridge.worker_started == false")
	t.assert_eq(sm.sim.soft_contact.step_count, saved_steps, "load_save_json restores exact saved step_count")
	for _i in range(4):
		sm._process(0.15)
	t.assert_eq(sm.sim.soft_contact.step_count, saved_steps, "Important #1: subsequent _process ticks do not step or launch worker after load_save_json")
	t.assert_false(mjb.worker_started, "Important #1: worker_started remains false after _process ticks post-load")

	# 2) Important #1b: close_all_panels() unconditionally stops play even when active_panel != 'soft_contact'
	hud.close_all_panels()
	t.assert_eq(hud.get_active_panel(), "", "no panel open before programmatic Play test")
	sm.set_soft_contact_running(true)
	t.assert_true(sm.sim.soft_contact.running, "programmatic set_soft_contact_running(true) enables play")
	hud.close_all_panels()
	t.assert_false(sm.sim.soft_contact.running, "Important #1: close_all_panels() unconditionally pauses play when no panel was open")
	var steps_after_close := sm.sim.soft_contact.step_count
	sm._process(0.15)
	sm._process(0.15)
	t.assert_eq(sm.sim.soft_contact.step_count, steps_after_close, "step_count stays frozen after unconditional close_all_panels()")

	hud.open_panel("settings")
	sm.set_soft_contact_running(true)
	hud.close_all_panels()
	t.assert_false(sm.sim.soft_contact.running, "Important #1: close_all_panels() stops play even when closing another panel ('settings')")

	# 3) Important #2: Re-opening SoftContactPanel preserves already-active WASM worker or sidecar live state
	hud.open_panel("soft_contact")
	var snap_wasm := mjb.ingest_external_snapshot({
		"ok": true,
		"bench_id": "bioprint_gripper_bench",
		"backend_mode": "mujoco_wasm_worker",
		"sim_time_s": 0.15,
		"step_count": 75,
		"ncon": 8,
		"contact_force_n": 7.5,
		"peak_force_n": 7.5,
		"indentation_mm": 2.25,
		"qpos": [0.002, 0.002, 0.0],
		"all_finite": true,
	})
	t.assert_true(bool(snap_wasm.get("ok", false)), "WASM snapshot ingested cleanly")
	t.assert_true(mjb.worker_started, "worker_started == true while WASM active")
	t.assert_eq(sm.sim.soft_contact.backend_mode, "mujoco_wasm_worker", "backend_mode == mujoco_wasm_worker")

	# Close to inspect 3D VFX, then re-open SoftContactPanel -> live WASM state & backend MUST be preserved!
	hud.close_all_panels()
	hud.open_panel("soft_contact")
	t.assert_true(mjb.worker_started, "Important #2: re-opening soft_contact preserves worker_started == true")
	t.assert_eq(sm.sim.soft_contact.backend_mode, "mujoco_wasm_worker", "Important #2: re-opening soft_contact preserves mujoco_wasm_worker backend")
	t.assert_eq(sm.sim.soft_contact.step_count, 75, "Important #2: re-opening soft_contact preserves step_count == 75")
	t.assert_eq(sm.sim.soft_contact.ncon, 8, "Important #2: re-opening soft_contact preserves ncon == 8")
	t.assert_near(sm.sim.soft_contact.peak_force_n, 7.5, 1e-3, "Important #2: re-opening soft_contact preserves peak_force_n == 7.5")

	# Same preservation check when backend_mode == local_mujoco_sidecar
	mjb.worker_started = false
	sm.sim.soft_contact.worker_started = false
	var snap_sidecar := mjb.ingest_external_snapshot({
		"ok": true,
		"bench_id": "bioprint_gripper_bench",
		"backend_mode": "local_mujoco_sidecar",
		"sim_time_s": 0.10,
		"step_count": 50,
		"ncon": 8,
		"contact_force_n": 6.2,
		"peak_force_n": 6.2,
		"indentation_mm": 1.8,
		"qpos": [0.0018, 0.0018, 0.0],
		"all_finite": true,
	})
	t.assert_true(bool(snap_sidecar.get("ok", false)), "local sidecar snapshot ingested cleanly")
	t.assert_eq(sm.sim.soft_contact.backend_mode, "local_mujoco_sidecar", "backend_mode == local_mujoco_sidecar")
	hud.close_all_panels()
	hud.open_panel("soft_contact")
	t.assert_eq(sm.sim.soft_contact.backend_mode, "local_mujoco_sidecar", "Important #2: re-opening soft_contact preserves local_mujoco_sidecar backend")
	t.assert_eq(sm.sim.soft_contact.step_count, 50, "Important #2: re-opening soft_contact preserves sidecar step_count == 50")
	t.assert_near(sm.sim.soft_contact.peak_force_n, 6.2, 1e-3, "Important #2: re-opening soft_contact preserves sidecar peak_force_n == 6.2")

	# 4) Quick Minor #1: Amber hazard warning banner aligns with force_bar at exact 80% boundary (force_ratio >= 0.8)
	var hazard_banner := hud.find_child("SoftContactHazardBanner", true, false) as Control
	var hazard_lbl := hud.find_child("SoftContactHazardLabel", true, false) as Label
	t.assert_true(hazard_banner != null and hazard_lbl != null, "SoftContactHazardBanner & label exist for boundary test")
	if hazard_banner != null and hazard_lbl != null:
		# bioprint_gripper_bench threshold == 12.0 N -> exact 80% == 9.6 N
		mjb.ingest_external_snapshot({
			"ok": true,
			"bench_id": "bioprint_gripper_bench",
			"backend_mode": "analytical_soft_contact",
			"sim_time_s": 0.12,
			"step_count": 60,
			"ncon": 8,
			"contact_force_n": 9.6,
			"peak_force_n": 9.6,
			"indentation_mm": 2.9,
			"qpos": [0.0029, 0.0029, 0.0],
			"all_finite": true,
		})
		t.assert_false(sm.sim.soft_contact.fault_active, "exact 80% limit (9.6 N / 12.0 N) is not yet faulted")
		t.assert_true(hazard_banner.visible, "Quick Minor #1: amber hazard banner visible at exact force_ratio == 0.8")
		t.assert_contains(hazard_lbl.text, "AMBER WARNING", "Quick Minor #1: amber banner shows AMBER WARNING at exact 80% boundary")

	# 5) Quick Minor #2: setSoftContactCommand rejects non-finite optional args[1..3] while preserving null-safe partial args
	sm.invoke_bridge_method("setSoftContactCommand", [6.0, 0.75, 1.25, 10.0])
	var bad_speed: Variant = sm.invoke_bridge_method("setSoftContactCommand", [6.0, NAN, 1.25])
	t.assert_true(bad_speed is Dictionary and not bool((bad_speed as Dictionary).get("ok", true)), "Quick Minor #2: NAN speed rejected")
	t.assert_eq(str((bad_speed as Dictionary).get("error", "")), "non_finite_command", "Quick Minor #2: NAN speed returns non_finite_command")

	var bad_comp: Variant = sm.invoke_bridge_method("setSoftContactCommand", [6.0, 0.75, INF])
	t.assert_true(bad_comp is Dictionary and not bool((bad_comp as Dictionary).get("ok", true)), "Quick Minor #2: INF compliance rejected")
	t.assert_eq(str((bad_comp as Dictionary).get("error", "")), "non_finite_command", "Quick Minor #2: INF compliance returns non_finite_command")

	var bad_pos: Variant = sm.invoke_bridge_method("setSoftContactCommand", [6.0, 0.75, 1.25, INF])
	t.assert_true(bad_pos is Dictionary and not bool((bad_pos as Dictionary).get("ok", true)), "Quick Minor #2: INF position_mm rejected")
	t.assert_eq(str((bad_pos as Dictionary).get("error", "")), "non_finite_command", "Quick Minor #2: INF position_mm returns non_finite_command")

	var partial_ok: Variant = sm.invoke_bridge_method("setSoftContactCommand", [7.5, null, null, null])
	t.assert_true(partial_ok is Dictionary and bool((partial_ok as Dictionary).get("ok", false)), "Quick Minor #2: null optional args remain valid")
	t.assert_near(sm.sim.soft_contact.target_force_n, 7.5, 1e-4, "partial command updates target_force_n to 7.5")
	t.assert_near(sm.sim.soft_contact.actuator_speed, 0.75, 1e-4, "partial command preserves actuator_speed == 0.75")
	t.assert_near(sm.sim.soft_contact.pad_compliance, 1.25, 1e-4, "partial command preserves pad_compliance == 1.25")
	t.assert_near(sm.sim.soft_contact.command_position_mm, 10.0, 1e-4, "partial command preserves command_position_mm == 10.0")

	hud.close_all_panels()
	_free_node(main)


func _test_m20_soft_contact_control_mode_ui_and_bridge(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	t.assert_true(hud.open_panel("soft_contact"), "M20 open SoftContactPanel succeeds")
	var btn_manual := hud.find_child("SoftContactModeBtn_manual_baseline", true, false) as Button
	var btn_neural := hud.find_child("SoftContactModeBtn_neural_policy", true, false) as Button
	var prov_lbl := hud.find_child("SoftContactPolicyProvenanceLabel", true, false) as Label
	t.assert_true(btn_manual != null, "M20 SoftContactModeBtn_manual_baseline exists")
	t.assert_true(btn_neural != null, "M20 SoftContactModeBtn_neural_policy exists")
	t.assert_true(prov_lbl != null, "M20 SoftContactPolicyProvenanceLabel exists")
	if prov_lbl != null:
		_assert_pure_ascii_text(t, prov_lbl.text, "SoftContactPolicyProvenanceLabel")
		t.assert_true(prov_lbl.text.to_lower().contains("colab") and prov_lbl.text.to_lower().contains("simulation"), "M20 provenance label states Colab training and simulation-only boundary")

	var st0: Dictionary = sm.get_bridge_state().get("softContactState", {}) as Dictionary
	t.assert_eq(str(st0.get("controlMode", "")), "manual_baseline", "M20 bridge defaults controlMode == manual_baseline")
	t.assert_true(bool(st0.get("policyLoaded", false)), "M20 bridge reports policyLoaded == true")
	t.assert_eq(str(st0.get("policyId", "")), "bioprint_gripper_bench_mlp_v1", "M20 bridge reports bioprint policyId")

	# Toggle via button
	if btn_neural != null:
		btn_neural.pressed.emit()
	var st_btn: Dictionary = sm.get_bridge_state().get("softContactState", {}) as Dictionary
	t.assert_eq(str(st_btn.get("controlMode", "")), "neural_policy", "M20 neural button switches controlMode to neural_policy")

	# Toggle via JS bridge RPC + switch bench -> policyId updates
	var bad_rpc: Variant = sm.invoke_bridge_method("setSoftContactControlMode", ["bogus_mode"])
	t.assert_true(bad_rpc is Dictionary and not bool((bad_rpc as Dictionary).get("ok", true)), "M20 bridge rejects bogus controlMode")
	var ok_rpc: Variant = sm.invoke_bridge_method("setSoftContactControlMode", ["manual_baseline"])
	t.assert_true(ok_rpc is Dictionary and bool((ok_rpc as Dictionary).get("ok", false)), "M20 bridge switches back to manual_baseline")
	sm.invoke_bridge_method("setSoftContactControlMode", ["neural_policy"])
	sm.invoke_bridge_method("selectSoftContactBench", ["drone_fixture_assembly_bench"])
	var st_drone: Dictionary = sm.get_bridge_state().get("softContactState", {}) as Dictionary
	t.assert_eq(str(st_drone.get("policyId", "")), "drone_fixture_assembly_bench_mlp_v1", "M20 bench switch updates bridge policyId")
	t.assert_eq(str(st_drone.get("controlMode", "")), "neural_policy", "M20 bench switch preserves neural_policy")

	# Review-Team UX, A11y & Bridge Bootstrap Hardening Checks
	t.assert_true(
		SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS.contains("setSoftContactControlMode")
		and SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS.contains("controlMode:")
		and SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS.contains("policyLoaded:")
		and SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS.contains("policyId:")
		and SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS.contains("policyError:")
		and SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS.contains("policyProvenance:"),
		"M20 hardening WEB_BRIDGE_BOOTSTRAP_JS exposes all softContactState policy keys and setSoftContactControlMode"
	)
	t.assert_false(st_drone.has("policy_provenance"), "M20 hardening bridge softContactState erases duplicate snake_case policy_provenance")
	var sc_panel := hud.find_child("SoftContactPanel", true, false) as Control
	if sc_panel != null:
		var panel_h := sc_panel.offset_bottom - sc_panel.offset_top
		t.assert_true(panel_h > 400.0 and panel_h <= 560.5, "M20 hardening SoftContactPanel layout height in (400, 560] px so Close button never overlaps _status_toast")
	if btn_manual != null and btn_neural != null:
		t.assert_true(btn_manual.toggle_mode and btn_neural.toggle_mode, "M20 hardening mode buttons set toggle_mode=true")
		t.assert_true(btn_manual.button_group != null and btn_manual.button_group == btn_neural.button_group, "M20 hardening mode buttons share a mutually exclusive ButtonGroup")
		t.assert_true(btn_neural.button_pressed and not btn_manual.button_pressed, "M20 hardening button_pressed tracks active neural_policy")
		t.assert_true(not btn_manual.accessibility_name.is_empty() and not btn_neural.accessibility_name.is_empty(), "M20 hardening mode buttons have accessibility_name")
		t.assert_true(not btn_manual.tooltip_text.is_empty() and not btn_neural.tooltip_text.is_empty(), "M20 hardening mode buttons have informative tooltip_text")
		var neur_pressed_sb := btn_neural.get_theme_stylebox("pressed") as StyleBoxFlat
		t.assert_true(neur_pressed_sb != null and neur_pressed_sb.border_width_top == 2, "M20 hardening toggle mode button overrides pressed stylebox with 2px active border")
	if prov_lbl != null:
		t.assert_true(prov_lbl.text.contains("Active: Trained Neural Policy"), "M20 hardening provenance prefixes active neural mode")
		t.assert_true(prov_lbl.text.contains("drone_fixture_assembly_bench_mlp_v1"), "M20 hardening provenance updates on bench switch")
		t.assert_true(prov_lbl.text.contains("overshoot") and not prov_lbl.text.contains(" ov)"), "M20 hardening provenance spells out overshoot")
		t.assert_true(prov_lbl.text.contains("Analytical"), "M20 hardening provenance notes Analytical fallback when MuJoCo worker inactive")
	var telem_lbl := hud.find_child("SoftContactTelemetryLabel", true, false) as Label
	if telem_lbl != null:
		t.assert_true(telem_lbl.text.contains("Mode: Neural"), "M20 hardening telemetry label surfaces active control mode")

	# Click Manual button -> button_pressed flips cleanly, pressed stylebox border uses COL_CYAN, provenance updates
	if btn_manual != null:
		btn_manual.pressed.emit()
	var st_man: Dictionary = sm.get_bridge_state().get("softContactState", {}) as Dictionary
	t.assert_eq(str(st_man.get("controlMode", "")), "manual_baseline", "M20 hardening clicking Manual button switches to manual_baseline")
	if prov_lbl != null:
		t.assert_true(prov_lbl.text.contains("Active: Manual (Baseline)"), "M20 hardening provenance prefixes active manual mode")
	if btn_manual != null and btn_neural != null:
		t.assert_true(btn_manual.button_pressed and not btn_neural.button_pressed, "M20 hardening button_pressed tracks manual_baseline")
		var man_pressed_sb := btn_manual.get_theme_stylebox("pressed") as StyleBoxFlat
		t.assert_true(man_pressed_sb != null and man_pressed_sb.border_color.is_equal_approx(HudController.COL_CYAN), "M20 hardening active Manual toggle renders cyan border (not theme emerald)")

	# Unloaded policies disable neural button with plain-language tooltip, accessibility_description, amber provenance, and bridge policyError
	sm.sim.soft_contact.load_policy_bundle_from_json("{}")
	hud.refresh_hud()
	var st_err: Dictionary = sm.get_bridge_state().get("softContactState", {}) as Dictionary
	t.assert_eq(str(st_err.get("policyError", "")), "invalid_schema", "M20 hardening bridge softContactState.policyError surfaces runtime load error")
	if btn_neural != null:
		t.assert_true(btn_neural.disabled, "M20 hardening neural button disabled when no valid policy loaded")
		t.assert_true(btn_neural.tooltip_text.to_lower().contains("unavailable"), "M20 hardening disabled neural button explains why in tooltip_text")
		t.assert_false(btn_neural.tooltip_text.contains("invalid_schema"), "M20 hardening disabled tooltip translates raw snake_case error codes into plain language")
		t.assert_true(btn_neural.accessibility_description.to_lower().contains("unavailable") and not btn_neural.accessibility_description.contains("invalid_schema"), "M20 hardening disabled neural button uses plain-language accessibility_description")
	if prov_lbl != null:
		t.assert_true(prov_lbl.text.contains("Policy Unavailable") and not prov_lbl.text.contains("| Available:"), "M20 hardening unavailable provenance never shows contradictory '| Available: No validated...'")
		t.assert_true(prov_lbl.get_theme_color("font_color").is_equal_approx(HudController.COL_AMBER), "M20 hardening unavailable provenance uses amber highlight color")

	hud.close_all_panels()
	_free_node(main)
