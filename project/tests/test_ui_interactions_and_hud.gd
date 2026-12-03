extends RefCounted


func run(t: TestHarness) -> void:
	_test_main_boot_and_ui_hotkey_isolation(t)
	_test_robot_chat_drawer_live_commands(t)
	_test_grow_console_unclamped_consequences_and_breaker(t)
	_test_workshop_part_swap_updates_visuals_and_cash(t)
	_test_satellite_desk_and_surface_gigs(t)
	_test_build_bar_settings_corrupt_save_and_mobile_hud(t)
	_test_web_js_bridge_state_and_methods(t)
	_test_interactable_routing_widgets_and_null_safe_bridge(t)
	_test_fix_round_1_regressions(t)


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


func _make_key_event(keycode: Key, unicode_val: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.echo = false
	ev.physical_keycode = keycode
	ev.keycode = keycode
	ev.unicode = unicode_val
	return ev


func _test_main_boot_and_ui_hotkey_isolation(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	t.assert_true(main != null, "main.tscn instantiated")
	if main == null:
		return

	t.assert_true(main is SettlementMain, "Main root uses SettlementMain script")
	if not (main is SettlementMain):
		_free_node(main)
		return

	var sm := main as SettlementMain
	t.assert_true(sm.is_ready, "SettlementMain is_ready after _ready()")
	t.assert_true(sm.sim is SettlementSim, "SettlementMain owns SettlementSim")
	t.assert_true(sm.hud is HudController, "HudLayer uses HudController script")
	t.assert_true(sm.build_mode is BuildModeController, "BuildModeController wired on Main")
	t.assert_true(sm.consequence_vfx is ConsequenceVfx, "ConsequenceVfx wired on Main")
	t.assert_true(sm.get_robot_visual("atlas-01") is RobotVisual3D, "atlas-01 RobotVisual3D spawned")
	t.assert_true(sm.get_robot_visual("pocketpal-02") is RobotVisual3D, "pocketpal-02 RobotVisual3D spawned")
	t.assert_eq(sm.nav_manager.get_chunk_count(), 36, "ChunkedNavManager initialized 6x6 chunks across [-40, 40]")

	var player: PlayerController = sm.player
	var hud: HudController = sm.hud
	var bm: BuildModeController = sm.build_mode

	# Initially no modal open and player controls active
	t.assert_eq(hud.get_active_panel(), "", "no modal panel open on boot")
	t.assert_false(player.ui_captures_input, "player.ui_captures_input starts false")
	t.assert_false(player.is_ui_input_captured(), "player.is_ui_input_captured() starts false")

	# Verify styled panels exist
	for panel_node_name in [
		"TopTelemetryBar",
		"HazardTicker",
		"InteractPrompt",
		"GrowConsole",
		"RobotChatDrawer",
		"WorkshopPanel",
		"SatelliteDeskPanel",
		"GigModal",
		"BuildBar",
		"SettingsSavePanel",
		"MobileTouchHud",
	]:
		t.assert_true(
			hud.find_child(panel_node_name, true, false) != null,
			"HudController builds UI node: " + panel_node_name
		)

	# Review Focus #5: opening Robot Chat Drawer captures input and blocks v/b/e/t/w/a/s/d/space
	t.assert_true(hud.open_panel("chat"), "open_panel('chat') succeeds")
	t.assert_eq(hud.get_active_panel(), "chat", "active panel is 'chat'")
	t.assert_true(player.ui_captures_input, "opening chat sets player.ui_captures_input == true")
	t.assert_true(player.is_ui_input_captured(), "is_ui_input_captured() == true while chat open")

	var chat_input := hud.get_chat_input()
	t.assert_true(chat_input is LineEdit, "chat input is LineEdit")
	if chat_input != null:
		chat_input.grab_focus()

	var cam_before := player.camera_mode
	var build_before := bm.active
	var pos_before := player.global_position
	player.velocity = Vector3.ZERO
	player.set_grounded_override(true)

	# Typing v b e t w a s d and firing hotkey actions must NOT toggle camera/build or move player
	for act in ["toggle_camera", "toggle_build", "interact", "open_chat", "toggle_pause", "jump"]:
		var ev := InputEventAction.new()
		ev.action = act
		ev.pressed = true
		t.assert_false(player.handle_hotkey_event(ev), "chat modal blocks hotkey action " + act)

	for pair in [
		[KEY_V, 118],
		[KEY_B, 98],
		[KEY_E, 101],
		[KEY_T, 116],
		[KEY_W, 119],
		[KEY_A, 97],
		[KEY_S, 115],
		[KEY_D, 100],
	]:
		var kev := _make_key_event(pair[0] as Key, int(pair[1]))
		t.assert_false(player.handle_hotkey_event(kev), "chat modal blocks raw key %d" % int(pair[1]))

	player.step_controller(0.1, {"move": Vector2(1.0, 1.0), "jump_just_pressed": true})
	t.assert_eq(player.camera_mode, cam_before, "camera mode unchanged while chat open")
	t.assert_eq(bm.active, build_before, "build mode unchanged while chat open")
	t.assert_near(player.global_position.distance_to(pos_before), 0.0, 1e-4, "player position frozen while chat open")
	t.assert_near(player.velocity.length(), 0.0, 1e-4, "player velocity zero while chat open")

	# Opening Grow Console keeps input captured
	t.assert_true(hud.open_panel("grow"), "open_panel('grow') succeeds")
	t.assert_eq(hud.get_active_panel(), "grow", "active panel switched to 'grow'")
	t.assert_true(player.ui_captures_input, "grow console keeps ui_captures_input == true")

	# Closing all panels releases input capture cleanly (including LineEdit focus!)
	hud.close_all_panels()
	t.assert_eq(hud.get_active_panel(), "", "close_all_panels clears active_panel")
	t.assert_false(player.ui_captures_input, "close_all_panels restores ui_captures_input == false")
	t.assert_false(player.is_ui_input_captured(), "close_all_panels restores is_ui_input_captured() == false")

	# Hotkeys work again after closing
	var cam_ev := InputEventAction.new()
	cam_ev.action = "toggle_camera"
	cam_ev.pressed = true
	t.assert_true(player.handle_hotkey_event(cam_ev), "toggle_camera works once modal closed")
	t.assert_eq(player.camera_mode, "first_person", "camera toggled to first_person after closing modal")

	_free_node(main)


func _test_robot_chat_drawer_live_commands(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	# Queue a real DroneFabSim print and advance slightly so progress is live
	t.assert_true(sm.sim.drone_fab.queue_part("tag_enclosure"), "queue tag_enclosure in DroneFabSim")
	sm.advance_sim_hours(0.5)

	hud.open_panel("chat")
	var rep := hud.submit_chat_message("atlas-01", "report your progress on drone fabrication")
	t.assert_eq(str(rep.get("tool_called", "")), "report_lab_metrics", "drone progress query routes to report_lab_metrics")
	t.assert_contains(str(rep.get("reply", "")), "tag_enclosure", "reply cites live DroneFabSim active part")
	t.assert_contains(hud.get_chat_transcript_text(), "tag_enclosure", "chat transcript displays dynamic drone progress reply")

	# Review Focus #4: "follow me" clamps speed to 1.0x and updates robot task
	sm.sim.clock.set_speed(60.0)
	t.assert_near(sm.sim.clock.speed_scale, 60.0, 0.01, "clock set to 60x before follow me")
	var fol := hud.submit_chat_message("atlas-01", "follow me")
	t.assert_eq(str(fol.get("tool_called", "")), "follow_player", "follow me routes to follow_player")
	t.assert_near(sm.sim.clock.speed_scale, 1.0, 0.01, "follow me clamps SimClock speed to 1.0x")
	t.assert_eq(str(sm.sim.robots.get_robot("atlas-01").get("current_task", "")), "follow_player", "atlas-01 switched to follow_player")
	t.assert_contains(hud.get_chat_transcript_text(), "follow me", "chat transcript logs user prompt")

	hud.close_all_panels()
	_free_node(main)


func _test_grow_console_unclamped_consequences_and_breaker(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	hud.open_panel("grow")
	# Extreme unsafe settings: NO artificial safety lockout!
	hud.apply_grow_controls(45.0, 92.0, 1400.0, 6.5, false)
	t.assert_near(sm.sim.hydro.target_temp_c, 45.0, 0.01, "Grow Console accepts 45 C with zero lockout")
	t.assert_near(sm.sim.hydro.target_rh_pct, 92.0, 0.01, "Grow Console accepts 92% RH with zero lockout")
	t.assert_near(sm.sim.hydro.ppfd_umol, 1400.0, 0.1, "Grow Console accepts 1400 PPFD with zero lockout")
	t.assert_near(sm.sim.hydro.salt_ec_ms, 6.5, 0.01, "Grow Console accepts 6.5 EC with zero lockout")
	t.assert_false(sm.sim.hydro.dehumidifier_on, "Grow Console toggles dehumidifier off")

	sm.fast_forward_hours(6.0, false)
	t.assert_true(sm.sim.hydro.crop_health_pct < 90.0, "extreme 45 C + 6.5 EC damages crops")
	t.assert_true(sm.sim.hazards.has_hazard("crop_heat_stress"), "45 C raises crop_heat_stress hazard")
	t.assert_true(sm.sim.hydro.visual_tint_state != "healthy", "crop visual tint degrades from healthy")
	t.assert_true(
		sm.world_builder.plant_canopy_material.albedo_color != ConsequenceVfx.CANOPY_COLORS["healthy"],
		"ConsequenceVfx updates canopy albedo tint after extreme Grow Console settings"
	)

	var ticker := hud.find_child("HazardTicker", true, false) as Control
	t.assert_true(ticker != null and ticker.visible, "HazardTicker visible when hazards active")

	# Breaker tripped quick reset button in HUD
	sm.sim.power_water.breaker_tripped = true
	sm.sim.hazards.raise_hazard("breaker_overload", "red", "utility_core", "Test overload", sm.sim.clock.sim_hours)
	hud.refresh_hud()
	var reset_btn := hud.find_child("ResetBreakerButton", true, false) as Button
	t.assert_true(reset_btn != null and reset_btn.visible, "ResetBreakerButton visible when breaker tripped")
	if reset_btn != null:
		reset_btn.pressed.emit()
	t.assert_false(sm.sim.power_water.breaker_tripped, "ResetBreakerButton resets tripped breaker")

	# Replant restores crop health cleanly
	hud.replant_grow_racks()
	t.assert_near(sm.sim.hydro.crop_health_pct, 100.0, 0.01, "replant_grow_racks restores 100% crop health")

	_free_node(main)


func _test_workshop_part_swap_updates_visuals_and_cash(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	hud.open_panel("workshop")
	var cash_start := sm.sim.economy.cash_usd

	# Atlas-01 starts in central_atrium -> swap rejected until docked
	var bad_swap := hud.swap_robot_part("atlas-01", "battery_pack", "battery_pack_2400wh")
	t.assert_false(bool(bad_swap.get("ok", true)), "part swap rejected when robot not docked at workshop")
	t.assert_eq(str(bad_swap.get("reason", "")), "must_dock_at_workshop", "reason == must_dock_at_workshop")
	t.assert_near(sm.sim.economy.cash_usd, cash_start, 1e-4, "rejected swap does not debit cash")

	# Dock atlas-01 at workshop and swap battery_pack -> 2400Wh
	sm.sim.robots.set_robot_zone("atlas-01", "robot_workshop")
	var ok_swap := hud.swap_robot_part("atlas-01", "battery_pack", "battery_pack_2400wh")
	t.assert_true(bool(ok_swap.get("ok", false)), "part swap succeeds when docked and affordable")
	t.assert_near(sm.sim.economy.cash_usd, cash_start - 860.0, 0.01, "part swap debits $860 USD")
	t.assert_eq(
		str(sm.sim.robots.get_robot("atlas-01")["installed_parts"]["battery_pack"]),
		"battery_pack_2400wh",
		"sim robot installed_parts updated"
	)
	var atlas_vis := sm.get_robot_visual("atlas-01")
	t.assert_eq(
		str(atlas_vis.current_visual_parts.get("battery_pack", "")),
		"battery_pack_2400wh",
		"RobotVisual3D immediately synced new battery_pack_2400wh visual"
	)

	# Repair docked robot
	sm.sim.robots.robots["atlas-01"]["wear_pct"] = 42.0
	var rep_res := hud.repair_robot("atlas-01")
	t.assert_true(bool(rep_res.get("ok", false)), "repair_robot succeeds at workshop")
	t.assert_near(float(sm.sim.robots.get_robot("atlas-01")["wear_pct"]), 0.0, 0.01, "wear reduced to 0%")

	_free_node(main)


func _test_satellite_desk_and_surface_gigs(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	hud.open_panel("satellite_desk")
	var cash0 := sm.sim.economy.cash_usd
	var hours0 := sm.sim.clock.sim_hours

	# Freelance contract credits cash and advances sim hours
	var fc_res := hud.complete_freelance_contract("sat_embedded_firmware")
	t.assert_true(bool(fc_res.get("ok", false)), "complete_freelance_contract succeeds")
	t.assert_near(sm.sim.economy.cash_usd, cash0 + 420.0, 0.01, "freelance contract credits +$420")
	t.assert_near(sm.sim.clock.sim_hours, hours0 + 4.0, 0.01, "freelance contract advances sim by 4.0 h")

	# Affordable supply order
	var cash_before_order := sm.sim.economy.cash_usd
	var ord_ok := hud.order_supply("vitamins_doses", 1)
	t.assert_true(bool(ord_ok.get("ok", false)), "order_supply vitamins_doses succeeds")
	t.assert_near(sm.sim.economy.cash_usd, cash_before_order - 28.0, 0.01, "supply order debits $28")
	t.assert_eq(sm.sim.economy.pending_deliveries.size(), 1, "pending delivery queued")

	# Unaffordable supply order fails cleanly without touching cash
	var cash_before_fail := sm.sim.economy.cash_usd
	var ord_fail := hud.order_supply("peptides_vials", 999)
	t.assert_false(bool(ord_fail.get("ok", true)), "unaffordable supply order rejected")
	t.assert_eq(str(ord_fail.get("reason", "")), "insufficient_cash", "reason == insufficient_cash")
	t.assert_near(sm.sim.economy.cash_usd, cash_before_fail, 1e-4, "cash untouched after failed order")
	t.assert_true(not hud.last_error_message.is_empty(), "HUD records clear error message on failed order")

	# Closed-loop research milestone unlock
	var burn_before := sm.sim.economy.monthly_net_burn_usd()
	sm.sim.economy.research_points = 150.0
	var ms_res := hud.unlock_research_milestone("on_site_vitamin_fermentation")
	t.assert_true(bool(ms_res.get("ok", false)), "unlock_research_milestone succeeds")
	t.assert_contains(sm.sim.economy.completed_milestones, "on_site_vitamin_fermentation", "milestone recorded")
	t.assert_true(sm.sim.economy.monthly_net_burn_usd() < burn_before, "milestone permanently reduces monthly net burn")

	# Surface gig outing
	hud.open_panel("gig")
	var cash_before_gig := sm.sim.economy.cash_usd
	var stealth_before := sm.sim.economy.surface_stealth_risk_pct
	var gig_res := hud.run_surface_gig("gig_solar_inverter_repair")
	t.assert_true(bool(gig_res.get("ok", false)), "run_surface_gig succeeds")
	t.assert_near(sm.sim.economy.cash_usd, cash_before_gig + 340.0, 0.01, "gig credits +$340")
	t.assert_gt(sm.sim.economy.surface_stealth_risk_pct, stealth_before, "gig raises stealth risk")

	_free_node(main)


func _test_build_bar_settings_corrupt_save_and_mobile_hud(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud

	# Build Mode Bar is non-modal so player can still walk/aim
	hud.close_all_panels()
	sm.build_mode.set_active(true)
	t.assert_true(hud.is_build_bar_visible(), "BuildBar visible when build_mode active")
	t.assert_false(sm.player.ui_captures_input, "BuildBar does NOT capture player movement input")

	t.assert_true(sm.build_mode.select_buildable("storage_shelf"), "select storage_shelf")
	sm.build_mode.set_ghost_pose(Vector3(4.5, -8.0, 2.5), "underground")
	var place_res := sm.build_mode.confirm_place(true)
	t.assert_true(bool(place_res.get("ok", false)), "buildable placement succeeds")
	var placed_id := str(place_res.get("instance_id", ""))
	t.assert_true(sm.world_builder.get_dynamic_buildable_node(placed_id) != null, "placed buildable spawned in WorldBuilder")

	# Opening Settings modal exits Build Mode cleanly & captures input
	hud.open_panel("settings")
	t.assert_false(sm.build_mode.active, "opening modal exits Build Mode")
	t.assert_true(sm.player.ui_captures_input, "settings panel captures player input")

	# Quality tier switch
	sm.set_quality_tier("low")
	t.assert_eq(sm.quality_manager.current_tier, "low", "set_quality_tier('low') updates QualityManager")
	sm.set_quality_tier("high")
	t.assert_eq(sm.quality_manager.current_tier, "high", "set_quality_tier('high') updates QualityManager")

	# Export save, reject corrupt JSON without touching live state, then restore valid save
	sm.sim.hydro.target_temp_c = 27.5
	var saved_json := hud.export_save_json()
	t.assert_true(saved_json.contains("living-settlement-sim/save/1"), "export_save_json emits schema header")

	var cash_before_corrupt := sm.sim.economy.cash_usd
	var bad_load := hud.import_save_json("{broken")
	t.assert_false(bool(bad_load.get("ok", true)), "corrupt save JSON rejected")
	t.assert_near(sm.sim.economy.cash_usd, cash_before_corrupt, 1e-4, "corrupt save leaves cash_usd untouched")
	t.assert_true(not hud.last_error_message.is_empty(), "corrupt save sets visible error banner text")

	sm.sim.economy.cash_usd = 55.0
	sm.sim.hydro.target_temp_c = 13.0
	var good_load := hud.import_save_json(saved_json)
	t.assert_true(bool(good_load.get("ok", false)), "valid save JSON reloads cleanly")
	t.assert_near(sm.sim.economy.cash_usd, cash_before_corrupt, 0.01, "reload restores cash_usd")
	t.assert_near(sm.sim.hydro.target_temp_c, 27.5, 0.01, "reload restores hydro target_temp_c")
	t.assert_true(sm.world_builder.get_dynamic_buildable_node(placed_id) != null, "reload preserves placed buildable 3D node")

	# Mobile touch controls visibility toggle
	hud.set_mobile_controls_visible(true)
	t.assert_true(hud.is_mobile_controls_visible(), "MobileTouchHud shows when toggled on")
	hud.set_mobile_controls_visible(false)
	t.assert_false(hud.is_mobile_controls_visible(), "MobileTouchHud hides when toggled off")

	_free_node(main)


func _test_web_js_bridge_state_and_methods(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain

	var st := sm.get_bridge_state()
	for req_key in [
		"ready",
		"cameraMode",
		"cashUsd",
		"batterySocKwh",
		"cropHealthPct",
		"activeHazards",
		"robotStates",
		"buildModeActive",
		"activePanel",
		"qualityTier",
		"simHours",
		"autonomyPct",
		"weatherRegime",
		"playerPosition",
		"mobileHudVisible",
	]:
		t.assert_true(st.has(req_key), "bridge state contains required key: " + req_key)

	t.assert_eq(st["ready"], true, "bridge ready == true")
	t.assert_eq(st["cameraMode"], "third_person", "bridge initial cameraMode == third_person")
	t.assert_true(st["robotStates"] is Dictionary and (st["robotStates"] as Dictionary).has("atlas-01"), "bridge robotStates includes atlas-01")
	t.assert_true(st["playerPosition"] is Array and (st["playerPosition"] as Array).size() == 3, "bridge playerPosition has [x,y,z]")

	# Exercise ALL T10 bridge methods
	t.assert_eq(sm.invoke_bridge_method("openPanel", ["grow"]), true, "bridge openPanel('grow')")
	t.assert_eq(sm.get_bridge_state()["activePanel"], "grow", "bridge reflects activePanel == grow")

	sm.invoke_bridge_method("setGrowTemp", [46.0])
	t.assert_near(sm.sim.hydro.target_temp_c, 46.0, 0.01, "bridge setGrowTemp(46.0)")

	sm.invoke_bridge_method("setGrowControls", [44.0, 90.0, 1250.0, 5.5, false])
	t.assert_near(sm.sim.hydro.target_temp_c, 44.0, 0.01, "bridge setGrowControls temp")
	t.assert_near(sm.sim.hydro.salt_ec_ms, 5.5, 0.01, "bridge setGrowControls EC")
	t.assert_false(sm.sim.hydro.dehumidifier_on, "bridge setGrowControls dehum")

	sm.invoke_bridge_method("closePanels", [])
	t.assert_eq(sm.get_bridge_state()["activePanel"], "", "bridge closePanels clears activePanel")

	var cam_res := str(sm.invoke_bridge_method("toggleCamera", []))
	t.assert_eq(cam_res, "first_person", "bridge toggleCamera switches to first_person")
	t.assert_eq(sm.get_bridge_state()["cameraMode"], "first_person", "bridge state reflects cameraMode")

	var cmd_res: Variant = sm.invoke_bridge_method("sendRobotCommand", ["atlas-01", "follow me"])
	t.assert_true(cmd_res is Dictionary and str((cmd_res as Dictionary).get("tool_called", "")) == "follow_player", "bridge sendRobotCommand follow me")
	t.assert_eq(
		str((sm.get_bridge_state()["robotStates"] as Dictionary)["atlas-01"]["current_task"]),
		"follow_player",
		"bridge robotStates reflects follow_player"
	)

	var bm_on := bool(sm.invoke_bridge_method("toggleBuildMode", []))
	t.assert_true(bm_on, "bridge toggleBuildMode activates build mode")
	t.assert_eq(sm.get_bridge_state()["buildModeActive"], true, "bridge state reflects buildModeActive")

	var placed: Variant = sm.invoke_bridge_method("placeBuildItem", ["storage_shelf", "underground", 4.0, -8.0, 3.0])
	t.assert_true(placed is Dictionary and bool((placed as Dictionary).get("ok", false)), "bridge placeBuildItem succeeds")

	sm.invoke_bridge_method("setWeather", ["hurricane_squall"])
	t.assert_eq(sm.get_bridge_state()["weatherRegime"], "hurricane_squall", "bridge setWeather updates weatherRegime")

	sm.invoke_bridge_method("setQuality", ["low"])
	t.assert_eq(sm.get_bridge_state()["qualityTier"], "low", "bridge setQuality updates qualityTier")

	var ff_res: Variant = sm.invoke_bridge_method("fastForward", [6.0, false])
	t.assert_true(ff_res is Dictionary and float((ff_res as Dictionary).get("elapsed_hours", 0.0)) >= 5.9, "bridge fastForward advances 6h")
	t.assert_gt(float(sm.get_bridge_state()["simHours"]), 5.9, "bridge state reflects simHours > 5.9")
	t.assert_true((sm.get_bridge_state()["activeHazards"] as Array).size() > 0, "bridge activeHazards populated after 44 C + 6h")

	var exported := str(sm.invoke_bridge_method("exportSaveJson", []))
	t.assert_true(exported.contains("living-settlement-sim/save/1"), "bridge exportSaveJson returns valid save")
	var bad_bridge_load: Variant = sm.invoke_bridge_method("loadSaveJson", ["{not-json"])
	t.assert_true(bad_bridge_load is Dictionary and not bool((bad_bridge_load as Dictionary).get("ok", true)), "bridge loadSaveJson rejects corrupt JSON")
	var ok_bridge_load: Variant = sm.invoke_bridge_method("loadSaveJson", [exported])
	t.assert_true(ok_bridge_load is Dictionary and bool((ok_bridge_load as Dictionary).get("ok", false)), "bridge loadSaveJson restores valid JSON")

	_free_node(main)


func _test_interactable_routing_widgets_and_null_safe_bridge(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var player: PlayerController = sm.player

	# Interactable signal routing opens exact matching modals
	for pair in [
		[{"id": "grow_console", "kind": "grow_console", "label": "Grow"}, "grow"],
		[{"id": "workshop_terminal", "kind": "workshop_terminal", "label": "Workshop"}, "workshop"],
		[{"id": "satellite_desk", "kind": "satellite_desk", "label": "Sat"}, "satellite_desk"],
		[{"id": "gig_gate", "kind": "gig_gate", "label": "Gig"}, "gig"],
		[{"id": "robot_pocketpal-02", "kind": "robot", "label": "Talk to PocketPal-02"}, "chat"],
	]:
		player.interact_requested.emit(pair[0])
		t.assert_eq(hud.get_active_panel(), str(pair[1]), "interact_requested routes to panel: " + str(pair[1]))
		t.assert_true(player.ui_captures_input, "routed modal captures player input: " + str(pair[1]))

	# Direct UI LineEdit submit signal works on RobotChatDrawer
	var chat_in := hud.get_chat_input()
	chat_in.text = "status"
	chat_in.text_submitted.emit("status")
	t.assert_eq(chat_in.text, "", "submitting chat clears ChatInput")
	t.assert_contains(hud.get_chat_transcript_text(), "PocketPal-02", "PocketPal-02 selected via interact_requested and replied")

	# Direct UI button click on Satellite Desk freelance contract
	hud.open_panel("satellite_desk")
	var cash0 := sm.sim.economy.cash_usd
	var fc_btn := hud.find_child("CompleteContract_sat_embedded_firmware", true, false) as Button
	t.assert_true(fc_btn != null, "CompleteContract_sat_embedded_firmware button exists")
	if fc_btn != null:
		fc_btn.pressed.emit()
	t.assert_near(sm.sim.economy.cash_usd, cash0 + 420.0, 0.01, "clicking freelance contract button credits cash")

	# Direct UI ImportJsonButton with corrupt JSON in SaveJsonText
	hud.open_panel("settings")
	var save_box := hud.find_child("SaveJsonText", true, false) as TextEdit
	var imp_btn := hud.find_child("ImportJsonButton", true, false) as Button
	var status_lbl := hud.find_child("SaveStatusLabel", true, false) as Label
	t.assert_true(save_box != null and imp_btn != null and status_lbl != null, "Settings save widgets exist")
	var cash_before_bad := sm.sim.economy.cash_usd
	if save_box != null and imp_btn != null:
		save_box.text = "{corrupt-ui-payload"
		imp_btn.pressed.emit()
	t.assert_near(sm.sim.economy.cash_usd, cash_before_bad, 1e-4, "corrupt UI import leaves cash untouched")
	t.assert_contains(status_lbl.text, "Invalid save JSON", "SaveStatusLabel shows clear error banner")

	# Null-safe JS bridge invocation (JS undefined -> null in JSON array)
	var res_null: Variant = sm.invoke_bridge_method("setGrowControls", [41.5, null, null, null, false])
	t.assert_true(res_null is Dictionary and bool((res_null as Dictionary).get("ok", false)), "null-safe setGrowControls succeeds")
	t.assert_near(sm.sim.hydro.target_temp_c, 41.5, 0.01, "null-safe setGrowControls applied temp 41.5 C")
	t.assert_false(sm.sim.hydro.dehumidifier_on, "null-safe setGrowControls applied dehum=false")

	_free_node(main)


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


func _test_fix_round_1_regressions(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	if not (main is SettlementMain):
		_free_node(main)
		return
	var sm := main as SettlementMain
	var hud: HudController = sm.hud
	var player: PlayerController = sm.player

	# 1) All non-modal HUD buttons MUST use FOCUS_NONE so Space/Arrow keys never get hijacked
	for container_name in [
		"TopTelemetryBar",
		"HazardTicker",
		"InteractPrompt",
		"BuildBar",
		"MobileTouchHud",
	]:
		var container := hud.find_child(container_name, true, false)
		t.assert_true(container != null, "non-modal container exists: " + container_name)
		var btns := _collect_buttons_under(container)
		t.assert_true(btns.size() > 0, "container has buttons to verify focus_mode: " + container_name)
		for btn in btns:
			t.assert_eq(
				btn.focus_mode,
				Control.FOCUS_NONE,
				"non-modal button %s/%s has FOCUS_NONE" % [container_name, btn.name]
			)

	# 2) Workshop part options display Δmass, Δpwr (kW), USD cost, and provenance tag
	hud.open_panel("workshop")
	var arm_opt := hud.find_child("SlotOption_arm", true, false) as OptionButton
	t.assert_true(arm_opt != null and arm_opt.item_count >= 2, "Workshop SlotOption_arm populated")
	if arm_opt != null:
		var found_heavy := false
		for i in range(arm_opt.item_count):
			var txt := arm_opt.get_item_text(i)
			t.assert_contains(txt, "Δmass", "workshop part row includes Δmass: " + txt)
			t.assert_contains(txt, "Δpwr", "workshop part row includes Δpwr: " + txt)
			t.assert_contains(txt, "kW", "workshop part row includes kW: " + txt)
			t.assert_contains(txt, "$", "workshop part row includes USD cost: " + txt)
			t.assert_contains(txt, "[open_reference_estimate]", "workshop part row includes provenance tag: " + txt)
			if txt.contains("High-Torque Heavy Actuator"):
				found_heavy = true
				t.assert_contains(txt, "Δmass +6.5 kg", "heavy actuator shows accurate +6.5 kg delta vs utility arm")
				t.assert_contains(txt, "Δpwr +0.14 kW", "heavy actuator shows accurate +0.14 kW delta vs utility arm")
		t.assert_true(found_heavy, "found heavy actuator option in Workshop arm slot")

	# 3) Chat transcript is NOT rewritten at 8 Hz when unchanged, and BBCode is escaped with [lb]
	hud.open_panel("chat")
	var chat_rtl := hud.find_child("ChatTranscript", true, false) as RichTextLabel
	t.assert_true(chat_rtl != null, "ChatTranscript exists")
	var renders_after_open := hud.chat_transcript_render_count
	hud.refresh_hud()
	hud.refresh_hud()
	t.assert_eq(
		hud.chat_transcript_render_count,
		renders_after_open,
		"calling refresh_hud() twice without new chat messages does not rewrite ChatTranscript"
	)
	hud.submit_chat_message("atlas-01", "[color=red]test[/color]")
	t.assert_eq(
		hud.chat_transcript_render_count,
		renders_after_open + 1,
		"new chat message triggers exactly one ChatTranscript update"
	)
	if chat_rtl != null:
		t.assert_contains(chat_rtl.text, "[lb]color=red]test[lb]/color]", "BBCode brackets escaped with [lb] in ChatTranscript")
		t.assert_contains(chat_rtl.get_parsed_text(), "[color=red]test[/color]", "escaped BBCode renders literally to user")
	var renders_after_msg := hud.chat_transcript_render_count
	hud.refresh_hud()
	hud.refresh_hud()
	t.assert_eq(
		hud.chat_transcript_render_count,
		renders_after_msg,
		"subsequent refresh_hud() ticks do not overwrite ChatTranscript"
	)

	# 4) StatusToast renders AFTER ModalBackdrop in tree order & TopTelemetryBar stays compact (<= 92px)
	var hud_root := hud.get_node_or_null("HudRoot")
	var modal_bg := hud.find_child("ModalBackdrop", true, false) as Control
	var toast := hud.find_child("StatusToast", true, false) as Control
	var top_bar := hud.find_child("TopTelemetryBar", true, false) as Control
	t.assert_true(hud_root != null and modal_bg != null and toast != null and top_bar != null, "root/backdrop/toast/top_bar exist")
	if hud_root != null and modal_bg != null and toast != null:
		t.assert_eq(toast.get_parent(), hud_root, "StatusToast is direct child of HudRoot")
		t.assert_eq(modal_bg.get_parent(), hud_root, "ModalBackdrop is direct child of HudRoot")
		t.assert_gt(float(toast.get_index()), float(modal_bg.get_index()), "StatusToast sits AFTER ModalBackdrop in tree order")
	if top_bar != null:
		var controls_row := top_bar.find_child("ControlsRow", true, false) as Control
		t.assert_true(controls_row != null, "ControlsRow exists inside TopTelemetryBar")
		var sum_controls_w := 0.0
		if controls_row != null:
			for ch in controls_row.get_children():
				if ch is Control:
					sum_controls_w += (ch as Control).get_combined_minimum_size().x + 4.0
		t.assert_true(sum_controls_w <= 1220.0, "ControlsRow fits comfortably on one row within 1280px (sum=%.1f)" % sum_controls_w)
		var bar_h := maxf(top_bar.size.y, top_bar.get_combined_minimum_size().y)
		t.assert_true(bar_h <= 92.0, "TopTelemetryBar remains compact (height=%.1f <= 92px)" % bar_h)

	# 5) Mobile touch overlay has explicit Climb button + resets stuck D-pad/Climb input on open_panel
	hud.close_all_panels()
	hud.set_mobile_controls_visible(true)
	for mb_name in [
		"MobileJumpButton",
		"MobileClimbButton",
		"MobileInteractButton",
		"MobileCameraButton",
		"MobileChatButton",
		"MobileBuildButton",
	]:
		var mb := hud.find_child(mb_name, true, false) as Button
		t.assert_true(mb != null, "MobileTouchHud contains button: " + mb_name)

	var climb_btn := hud.find_child("MobileClimbButton", true, false) as Button
	if climb_btn != null:
		climb_btn.button_down.emit()
		var vstate_down := player.get_virtual_input_state()
		t.assert_gt((vstate_down["move"] as Vector2).y, 0.5, "holding MobileClimbButton drives upward climb move input")
		# Opening a modal mid-press must clear stuck virtual climb/D-pad state cleanly
		hud.open_panel("grow")
		var vstate_after_modal := player.get_virtual_input_state()
		t.assert_near((vstate_after_modal["move"] as Vector2).length(), 0.0, 1e-4, "open_panel clears held mobile climb/D-pad input")

	_free_node(main)
