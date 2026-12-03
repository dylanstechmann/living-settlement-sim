extends RefCounted


func run(t: TestHarness) -> void:
	_test_buildable_placement_bonuses_and_dirty_chunks(t)
	_test_cash_and_level_guards(t)
	_test_player_overlap_nudge_no_lockout(t)
	_test_corridor_blocking_and_robot_integration(t)
	_test_coordinator_stepping_deliveries_and_fast_forward(t)
	_test_strict_atomic_json_save_load(t)


func _test_buildable_placement_bonuses_and_dirty_chunks(t: TestHarness) -> void:
	t.assert_near(CampusLayoutModel.CHUNK_SIZE_M, 16.0, 1e-6, "CHUNK_SIZE_M must be 16.0 m")

	var sim := SettlementSim.new()
	sim.economy.cash_usd = 20000.0
	var far_player := Vector3(-18.0, -8.0, 0.0)

	var base_racks := sim.hydro.rack_count
	var base_batt_cap := sim.power_water.battery_capacity_kwh
	var base_solar := sim.power_water.solar_peak_kw
	var base_cistern := sim.power_water.water_tank_capacity_l
	var base_printers := sim.drone_fab.printer_count

	# Place hydro_rack_4tier strictly inside chunk "0_0" (x in [2.8, 5.2], z in [3.55, 4.45])
	var rack_res := sim.layout.place_item(
		"hydro_rack_4tier",
		"underground",
		Vector3(4.0, -8.0, 4.0),
		0.0,
		Vector3.ONE,
		sim.economy,
		far_player
	)
	t.assert_true(bool(rack_res.get("ok", false)), "placing hydro_rack_4tier succeeds")
	var rack_id := str(rack_res.get("instance_id", ""))
	t.assert_true(not rack_id.is_empty(), "instance_id returned")
	t.assert_near(sim.economy.cash_usd, 20000.0 - 680.0, 1e-4, "hydro_rack_4tier deducts $680")
	t.assert_eq(rack_res.get("dirty_chunks", []), ["0_0"], "only intersecting chunk 0_0 marked dirty")
	t.assert_near((rack_res.get("player_nudge", Vector3.ONE) as Vector3).length(), 0.0, 1e-6, "no player nudge when far")
	t.assert_eq(int(sim.layout.compute_capacity_bonuses().get("grow_rack_count", 0)), 1, "bonus grow_rack_count == 1")
	t.assert_eq(sim.hydro.rack_count, base_racks + 1, "SettlementSim.hydro.rack_count increased immediately")

	# Place battery_cabinet_20kwh straddling x = 16.0 border -> only chunks "0_0" and "1_0" dirty
	var bat_res := sim.layout.place_item(
		"battery_cabinet_20kwh",
		"underground",
		Vector3(16.0, -8.0, 4.0),
		0.0,
		Vector3.ONE,
		sim.economy,
		far_player
	)
	t.assert_true(bool(bat_res.get("ok", false)), "placing battery_cabinet_20kwh succeeds")
	var bat_id := str(bat_res.get("instance_id", ""))
	var bat_chunks: Array = bat_res.get("dirty_chunks", [])
	t.assert_eq(bat_chunks.size(), 2, "border-straddling battery cabinet touches exactly 2 chunks")
	t.assert_contains(bat_chunks, "0_0", "dirty chunks includes 0_0")
	t.assert_contains(bat_chunks, "1_0", "dirty chunks includes 1_0")
	t.assert_near(float(sim.layout.compute_capacity_bonuses().get("extra_battery_kwh", 0.0)), 20.0, 1e-4, "extra_battery_kwh == 20")
	t.assert_near(sim.power_water.battery_capacity_kwh, base_batt_cap + 20.0, 1e-4, "battery_capacity_kwh increased by 20 immediately")

	# Resize battery_cabinet_20kwh to 2x width and move cleanly into chunk "1_0"
	var resize_res := sim.layout.move_or_resize_item(
		bat_id,
		Vector3(20.0, -8.0, 4.0),
		0.0,
		Vector3(2.0, 1.0, 1.0),
		far_player
	)
	t.assert_true(bool(resize_res.get("ok", false)), "resizing battery cabinet succeeds")
	var resize_chunks: Array = resize_res.get("dirty_chunks", [])
	t.assert_eq(resize_chunks.size(), 2, "move/resize returns union of old and new chunks")
	t.assert_contains(resize_chunks, "0_0", "old chunk 0_0 included in dirty_chunks")
	t.assert_contains(resize_chunks, "1_0", "new chunk 1_0 included in dirty_chunks")
	t.assert_near(float(sim.layout.compute_capacity_bonuses().get("extra_battery_kwh", 0.0)), 40.0, 1e-4, "2x resized battery cabinet gives 40 kWh bonus")
	t.assert_near(sim.power_water.battery_capacity_kwh, base_batt_cap + 40.0, 1e-4, "SettlementSim.power_water.battery_capacity_kwh reflects resize immediately")

	# Place solar_panel_row_5kw (surface), water_cistern_200l, and drone_printer_r2
	var solar_res := sim.layout.place_item("solar_panel_row_5kw", "surface", Vector3(6.0, 0.0, 6.0), 0.0, Vector3.ONE, sim.economy, far_player)
	var cistern_res := sim.layout.place_item("water_cistern_200l", "underground", Vector3(14.0, -8.0, 12.0), 0.0, Vector3.ONE, sim.economy, far_player)
	var printer_res := sim.layout.place_item("drone_printer_r2", "underground", Vector3(18.0, -8.0, -12.0), 0.0, Vector3.ONE, sim.economy, far_player)
	t.assert_true(bool(solar_res.get("ok", false)), "solar_panel_row_5kw placed on surface")
	t.assert_true(bool(cistern_res.get("ok", false)), "water_cistern_200l placed underground")
	t.assert_true(bool(printer_res.get("ok", false)), "drone_printer_r2 placed underground")
	t.assert_near(sim.power_water.solar_peak_kw, base_solar + 5.0, 1e-4, "solar_peak_kw increased by 5 kW")
	t.assert_near(sim.power_water.water_tank_capacity_l, base_cistern + 200.0, 1e-4, "water_tank_capacity_l increased by 200 L")
	t.assert_eq(sim.drone_fab.printer_count, base_printers + 1, "printer_count increased by 1")

	# Remove battery cabinet -> bonuses and capacity return cleanly with zero drift
	var rem_res := sim.layout.remove_item(bat_id)
	t.assert_true(bool(rem_res.get("ok", false)), "removing battery cabinet succeeds")
	t.assert_eq(rem_res.get("dirty_chunks", []), ["1_0"], "removing item dirties only its chunk")
	t.assert_near(sim.power_water.battery_capacity_kwh, base_batt_cap, 1e-4, "battery_capacity_kwh returns to exact baseline")
	t.assert_false(sim.layout.items.has(bat_id), "removed item erased from layout.items")


func _test_cash_and_level_guards(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 100.0

	var broke_res := sim.layout.place_item(
		"battery_cabinet_20kwh",
		"underground",
		Vector3(4.0, -8.0, 4.0),
		0.0,
		Vector3.ONE,
		sim.economy,
		Vector3(0.0, -8.0, 0.0)
	)
	t.assert_false(bool(broke_res.get("ok", true)), "unaffordable buildable placement rejected")
	t.assert_eq(str(broke_res.get("reason", "")), "insufficient_cash", "reason is insufficient_cash")
	t.assert_near(sim.economy.cash_usd, 100.0, 1e-4, "cash unchanged on failed placement")
	t.assert_eq(sim.layout.items.size(), 0, "layout.items unchanged on failed placement")

	sim.economy.cash_usd = 5000.0
	var bad_level := sim.layout.place_item(
		"solar_panel_row_5kw",
		"underground",
		Vector3(4.0, -8.0, 4.0),
		0.0,
		Vector3.ONE,
		sim.economy,
		Vector3(0.0, -8.0, 0.0)
	)
	t.assert_false(bool(bad_level.get("ok", true)), "surface-only solar panel rejected underground")
	t.assert_eq(str(bad_level.get("reason", "")), "level_not_allowed", "reason is level_not_allowed")
	t.assert_near(sim.economy.cash_usd, 5000.0, 1e-4, "cash unchanged on level_not_allowed")
	t.assert_eq(sim.layout.items.size(), 0, "layout.items unchanged on level_not_allowed")


func _test_player_overlap_nudge_no_lockout(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 5000.0

	var player_pos := Vector3(2.0, -8.0, 2.0)
	var overlap_res := sim.layout.place_item(
		"partition_wall_4m",
		"underground",
		player_pos,
		0.0,
		Vector3.ONE,
		sim.economy,
		player_pos
	)
	t.assert_true(bool(overlap_res.get("ok", false)), "overlapping partition succeeds (zero hard lockout)")
	t.assert_contains(overlap_res.get("warnings", []), "player_overlap_nudged", "emits player_overlap_nudged warning")
	var nudge: Vector3 = overlap_res.get("player_nudge", Vector3.ZERO)
	t.assert_gt(nudge.length(), 0.4, "player_nudge is non-zero and clears capsule radius")
	t.assert_near(nudge.y, 0.0, 1e-6, "player_nudge is purely horizontal")

	# Verify nudged position is now clear of the placed partition
	var nudged_pos := player_pos + nudge
	var wall_id := str(overlap_res.get("instance_id", ""))
	var recheck := sim.layout.move_or_resize_item(wall_id, player_pos, 0.0, Vector3.ONE, nudged_pos)
	t.assert_near((recheck.get("player_nudge", Vector3.ONE) as Vector3).length(), 0.0, 1e-6, "nudged player position no longer overlaps wall")

	# Rotated 45 deg partition overlapping player still nudges cleanly outside rotated OBB
	var rot_pos := Vector3(-3.0, -8.0, 3.0)
	var rot_res := sim.layout.place_item(
		"partition_wall_4m",
		"underground",
		rot_pos,
		PI * 0.25,
		Vector3.ONE,
		sim.economy,
		rot_pos + Vector3(0.1, 0.0, 0.1)
	)
	t.assert_true(bool(rot_res.get("ok", false)), "rotated overlapping partition succeeds")
	t.assert_contains(rot_res.get("warnings", []), "player_overlap_nudged", "rotated overlap emits warning")
	var rot_nudge: Vector3 = rot_res.get("player_nudge", Vector3.ZERO)
	t.assert_gt(rot_nudge.length(), 0.4, "rotated overlap computes non-zero nudge")

	# Surface item directly above underground player must NOT nudge underground player
	var surf_res := sim.layout.place_item(
		"surface_shed_module",
		"surface",
		Vector3(player_pos.x, 0.0, player_pos.z),
		0.0,
		Vector3.ONE,
		sim.economy,
		player_pos
	)
	t.assert_true(bool(surf_res.get("ok", false)), "surface shed placed above underground player")
	t.assert_false((surf_res.get("warnings", []) as Array).has("player_overlap_nudged"), "surface item does not overlap underground player")
	t.assert_near((surf_res.get("player_nudge", Vector3.ONE) as Vector3).length(), 0.0, 1e-6, "no nudge across levels")


func _test_corridor_blocking_and_robot_integration(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 5000.0

	t.assert_false(sim.layout.check_corridor_blocked("grow_room", "robot_workshop"), "corridor open initially")
	t.assert_false(sim.layout.check_corridor_blocked("central_atrium", "surface_yard"), "surface shaft open initially")

	# Assign pocketpal-02 (in grow_room) to dock at robot_workshop
	var assign_res := sim.robots.assign_task("pocketpal-02", "dock_workshop", "robot_workshop")
	t.assert_true(bool(assign_res.get("ok", false)), "pocketpal-02 assigned to robot_workshop")

	# Place partition_wall_4m rotated 90 deg directly across the Grow Room doorway (-9, -8, 0)
	var wall_res := sim.layout.place_item(
		"partition_wall_4m",
		"underground",
		Vector3(-9.0, -8.0, 0.0),
		PI * 0.5,
		Vector3.ONE,
		sim.economy,
		Vector3(0.0, -8.0, 0.0)
	)
	t.assert_true(bool(wall_res.get("ok", false)), "blocking doorway partition succeeds (zero hard lockout)")
	t.assert_contains(wall_res.get("warnings", []), "corridor_narrow_or_blocked", "blocking doorway emits corridor_narrow_or_blocked warning")
	t.assert_true(sim.layout.check_corridor_blocked("grow_room", "central_atrium"), "grow_room <-> central_atrium blocked")
	t.assert_true(sim.layout.check_corridor_blocked("grow_room", "robot_workshop"), "grow_room <-> robot_workshop blocked")
	t.assert_false(sim.layout.check_corridor_blocked("central_atrium", "robot_workshop"), "unrelated central_atrium <-> robot_workshop remains open")

	# Step sim -> pocketpal-02 must report path_blocked = true, emit amber alert, and NOT teleport through wall
	sim.step_hours(0.25)
	var pp: Dictionary = sim.robots.robots["pocketpal-02"]
	t.assert_true(bool(pp.get("path_blocked", false)), "pocketpal-02 path_blocked == true when doorway walled off")
	t.assert_eq(str(pp.get("zone", "")), "grow_room", "pocketpal-02 did not teleport through blocking wall")
	t.assert_true(sim.hazards.has_hazard("robot_path_blocked_pocketpal-02"), "amber robot_path_blocked hazard raised")
	t.assert_eq(str(sim.hazards.active_hazards["robot_path_blocked_pocketpal-02"]["severity"]), "amber", "path blocked hazard severity is amber")

	# Externally injected visual NavMesh block on atlas-01 must be preserved across steps
	sim.robots.set_robot_path_blocked("atlas-01", true, "visual_navmesh_clutter", sim.hazards, sim.clock.sim_hours)
	sim.step_hours(0.25)
	t.assert_true(bool(sim.robots.robots["atlas-01"].get("path_blocked", false)), "external visual NavMesh block preserved by SettlementSim")

	# Removing the partition unblocks corridor and lets pocketpal-02 reach robot_workshop
	var wall_id := str(wall_res.get("instance_id", ""))
	var rem_res := sim.layout.remove_item(wall_id)
	t.assert_true(bool(rem_res.get("ok", false)), "blocking partition removed")
	t.assert_false(sim.layout.check_corridor_blocked("grow_room", "robot_workshop"), "corridor open again after wall removal")
	t.assert_false(bool(sim.robots.robots["pocketpal-02"].get("path_blocked", true)), "pocketpal-02 unblocked after wall removal")
	sim.step_hours(0.25)
	t.assert_eq(str(sim.robots.robots["pocketpal-02"].get("zone", "")), "robot_workshop", "pocketpal-02 reaches robot_workshop once unblocked")

	# Walkable floor pad (0.18 m tall) and overhead LED bar (y = -5.5 m) inside doorway must NOT block corridor
	var pad_res := sim.layout.place_item("robot_charger_pad", "underground", Vector3(-9.0, -8.0, 0.0), 0.0, Vector3.ONE, sim.economy, Vector3(-9.0, -8.0, 0.0))
	var led_res := sim.layout.place_item("grow_led_bar", "underground", Vector3(-9.0, -5.5, 0.0), PI * 0.5, Vector3.ONE, sim.economy, Vector3(-9.0, -8.0, 0.0))
	t.assert_true(bool(pad_res.get("ok", false)) and bool(led_res.get("ok", false)), "charger pad and overhead LED placed in doorway")
	t.assert_false(sim.layout.check_corridor_blocked("grow_room", "central_atrium"), "walkable pad and overhead LED do not block doorway")

	# Blocking drone_lab doorway (16, -8, -6.5) blocks central_atrium <-> drone_lab but leaves central_atrium <-> robot_workshop open
	var drone_wall := sim.layout.place_item("partition_wall_4m", "underground", Vector3(16.0, -8.0, -6.5), 0.0, Vector3.ONE, sim.economy, Vector3(0.0, -8.0, 0.0))
	t.assert_true(bool(drone_wall.get("ok", false)), "drone_lab doorway wall placed")
	t.assert_true(sim.layout.check_corridor_blocked("central_atrium", "drone_lab"), "central_atrium <-> drone_lab blocked")
	t.assert_false(sim.layout.check_corridor_blocked("central_atrium", "robot_workshop"), "central_atrium <-> robot_workshop still open")

	# Blocking surface hatch (0, 0, 8) blocks central_atrium <-> surface_yard
	var hatch_block := sim.layout.place_item("surface_shed_module", "surface", Vector3(0.0, 0.0, 8.0), 0.0, Vector3.ONE, sim.economy, Vector3(10.0, 0.0, 10.0))
	t.assert_true(bool(hatch_block.get("ok", false)), "surface shed placed over hatch")
	t.assert_contains(hatch_block.get("warnings", []), "corridor_narrow_or_blocked", "blocking surface hatch emits corridor warning")
	t.assert_true(sim.layout.check_corridor_blocked("central_atrium", "surface_yard"), "underground <-> surface blocked when hatch obstructed")


func _test_coordinator_stepping_deliveries_and_fast_forward(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 5000.0

	# Paused clock does not advance
	sim.clock.set_speed(0.0)
	var paused_res := sim.step_real_dt(10.0)
	t.assert_near(float(paused_res.get("elapsed_hours", -1.0)), 0.0, 1e-6, "paused step_real_dt advances 0 hours")

	# Unpaused at 60x advances clock and subsystems
	sim.clock.set_speed(60.0)
	var step_res := sim.step_real_dt(60.0) # 60s * 60x = 3600s = 1.0 h
	t.assert_near(float(step_res.get("elapsed_hours", 0.0)), 1.0, 1e-4, "step_real_dt advances 1.0 sim hour at 60x")
	t.assert_near(sim.clock.sim_hours, 1.0, 1e-4, "clock.sim_hours == 1.0")

	# Supply delivery crediting into PowerWaterThermalSim, DroneFabSim, HydroponicCropSim
	sim.power_water.generator_fuel_l = 100.0
	sim.drone_fab.pla_spool_g = 400.0
	sim.hydro.salt_a_kg = 5.0
	t.assert_true(bool(sim.economy.order_supply("fuel_drums", 1, sim.clock.sim_hours, sim.weather).get("ok", false)), "fuel drum ordered")
	t.assert_true(bool(sim.economy.order_supply("filament_pla_spools", 1, sim.clock.sim_hours, sim.weather).get("ok", false)), "PLA spool ordered")
	t.assert_true(bool(sim.economy.order_supply("salt_a_bags", 1, sim.clock.sim_hours, sim.weather).get("ok", false)), "Salt A bag ordered")

	sim.fast_forward(76.0, false)
	t.assert_gt(sim.power_water.generator_fuel_l, 130.0, "delivered fuel drum credited to power_water.generator_fuel_l")
	t.assert_near(sim.drone_fab.pla_spool_g, 1400.0, 1e-3, "delivered PLA spool (+1000 g) credited to drone_fab.pla_spool_g")
	t.assert_gt(sim.hydro.salt_a_kg, 13.0, "delivered Salt A bag (+10 kg) credited to hydro.salt_a_kg")

	# Fast-forward cancels follow_player and interrupts early on NEW red hazard
	var follow_reply := sim.dialogue.handle_message("atlas-01", "follow me", {"sim": sim})
	t.assert_eq(str(follow_reply.get("tool_called", "")), "follow_player", "dialogue routed follow_player via sim context")
	t.assert_near(sim.clock.speed_scale, 1.0, 1e-6, "follow me clamped speed to 1.0x")

	sim.hydro.set_controls(45.0, 62.0, 350.0, 1.8, true)
	var ff_res := sim.fast_forward(6.0, true)
	t.assert_eq(str(sim.robots.robots["atlas-01"].get("current_task", "")), "idle", "fast_forward cancelled follow_player")
	t.assert_contains(ff_res.get("cancelled_followers", []), "atlas-01", "cancelled_followers lists atlas-01")
	t.assert_true(bool(ff_res.get("interrupted", false)), "fast_forward interrupted on new red hazard")
	t.assert_true(float(ff_res.get("elapsed_hours", 6.0)) < 6.0, "fast_forward stopped before full 6h on red hazard")
	t.assert_true(sim.hazards.has_hazard("crop_heat_stress"), "crop_heat_stress hazard raised")

	# Pre-existing red hazard alone must NOT immediately halt a subsequent fast_forward(1.0, true)
	var ff_pre := sim.fast_forward(1.0, true)
	t.assert_false(bool(ff_pre.get("interrupted", true)), "pre-existing red hazard does not spuriously halt fast_forward")
	t.assert_near(float(ff_pre.get("elapsed_hours", 0.0)), 1.0, 1e-4, "fast_forward completes full 1.0h when no NEW red hazard appears")

	# Lab workbench research bonus & air scrubber HVAC bonus propagate into economy & power_water
	var sim_bonus := SettlementSim.new()
	sim_bonus.economy.cash_usd = 5000.0
	var base_hvac := sim_bonus.power_water.base_hvac_cooling_kw
	sim_bonus.place_buildable("air_scrubber_unit", "underground", Vector3(3.0, -8.0, 3.0), 0.0, Vector3.ONE)
	t.assert_near(sim_bonus.power_water.base_hvac_cooling_kw, base_hvac + 2.5, 1e-4, "air_scrubber_unit adds +2.5 kW HVAC cooling")
	var rp_before := sim_bonus.economy.research_points
	sim_bonus.place_buildable("lab_workbench", "underground", Vector3(-3.0, -8.0, -14.0), 0.0, Vector3.ONE)
	sim_bonus.step_hours(1.0)
	t.assert_near(sim_bonus.economy.research_points - rp_before, 2.0 * 1.15, 1e-3, "lab_workbench boosts research rate by +15%")


func _test_strict_atomic_json_save_load(t: TestHarness) -> void:
	var sim1 := SettlementSim.new()
	sim1.economy.cash_usd = 12345.75
	sim1.economy.research_points = 185.5
	sim1.clock.sim_hours = 37.5
	sim1.clock.set_speed(10.0)
	sim1.weather.set_regime("convective_storm")

	# Place buildables (including resized battery cabinet)
	var rack_res := sim1.layout.place_item("hydro_rack_4tier", "underground", Vector3(4.0, -8.0, 4.0), 0.25, Vector3.ONE, sim1.economy, Vector3(0.0, -8.0, 0.0))
	var bat_res := sim1.layout.place_item("battery_cabinet_20kwh", "underground", Vector3(12.0, -8.0, 3.0), 0.5, Vector3(1.5, 1.0, 1.0), sim1.economy, Vector3(0.0, -8.0, 0.0))
	t.assert_true(bool(rack_res.get("ok", false)) and bool(bat_res.get("ok", false)), "placed items before save")

	# Mutate power/water, hydro, drone_fab, economy, hazards, and robot parts
	sim1.power_water.battery_soc_kwh = 88.25
	sim1.power_water.water_cistern_l = 412.5
	sim1.power_water.generator_fuel_l = 123.4
	sim1.hydro.target_temp_c = 26.5
	sim1.hydro.crop_health_pct = 73.25
	sim1.hydro.biomass_kg = 2.45
	sim1.hydro.grime_pct = 21.5
	sim1.drone_fab.queue_part("tag_enclosure")
	sim1.drone_fab.step_hours(0.5, 1.0, 0.0, sim1.hazards, sim1.clock.sim_hours)
	sim1.economy.order_supply("peptides_vials", 2, sim1.clock.sim_hours, sim1.weather)
	sim1.hazards.raise_hazard("custom_test_alert", "amber", "bio_wing", "Test alert", sim1.clock.sim_hours)

	sim1.robots.set_robot_zone("atlas-01", "robot_workshop")
	var swap_res := sim1.robots.swap_part("atlas-01", "battery_pack", "battery_pack_2400wh", sim1.economy)
	t.assert_true(bool(swap_res.get("ok", false)), "swapped atlas-01 battery pack before save")

	var raw_json := sim1.serialize_save_json()
	t.assert_true(not raw_json.is_empty(), "serialize_save_json returns non-empty string")
	t.assert_eq(sim1.serialize_save_json(), raw_json, "serialize_save_json is deterministic")

	# Load into a brand-new SettlementSim and assert exact preservation + layout_changed signal notification
	var sim2 := SettlementSim.new()
	var load_signal_chunks := {"received": []}
	sim2.layout.layout_changed.connect(func(chunks: Array) -> void:
		load_signal_chunks["received"] = chunks
	)
	var load_ok := sim2.load_save_json(raw_json)
	t.assert_true(bool(load_ok.get("ok", false)), "valid save loads cleanly")
	t.assert_eq(str(load_ok.get("error", "err")), "", "no error on valid save load")
	t.assert_contains(load_signal_chunks["received"], "0_0", "load_save_json notifies layout_changed listeners with dirty chunks")

	t.assert_near(sim2.clock.sim_hours, sim1.clock.sim_hours, 1e-4, "clock.sim_hours round-tripped")
	t.assert_near(sim2.clock.speed_scale, 10.0, 1e-4, "clock.speed_scale round-tripped")
	t.assert_eq(sim2.weather.regime, "convective_storm", "weather.regime round-tripped")
	t.assert_near(sim2.economy.cash_usd, sim1.economy.cash_usd, 1e-4, "cash_usd round-tripped")
	t.assert_near(sim2.economy.research_points, sim1.economy.research_points, 1e-4, "research_points round-tripped")
	t.assert_eq(sim2.economy.pending_deliveries.size(), 1, "pending_deliveries round-tripped")
	t.assert_near(sim2.power_water.battery_soc_kwh, 88.25, 1e-4, "battery_soc_kwh round-tripped")
	t.assert_near(sim2.power_water.battery_capacity_kwh, sim1.power_water.battery_capacity_kwh, 1e-4, "battery_capacity_kwh (with layout bonus) round-tripped without double-counting")
	t.assert_near(sim2.power_water.water_cistern_l, 412.5, 1e-4, "water_cistern_l round-tripped")
	t.assert_near(sim2.hydro.crop_health_pct, 73.25, 1e-4, "crop_health_pct round-tripped")
	t.assert_eq(sim2.hydro.rack_count, sim1.hydro.rack_count, "hydro.rack_count round-tripped without double-counting")
	t.assert_eq(str(sim2.drone_fab.active_job.get("part_id", "")), "tag_enclosure", "drone_fab.active_job round-tripped")
	t.assert_near(sim2.drone_fab.pla_spool_g, sim1.drone_fab.pla_spool_g, 1e-4, "drone_fab.pla_spool_g round-tripped")
	t.assert_eq(str(sim2.robots.robots["atlas-01"]["installed_parts"]["battery_pack"]), "battery_pack_2400wh", "robot installed_parts round-tripped")
	t.assert_eq(int(sim2.robots.spare_parts.get("battery_pack_1200wh", 0)), 1, "robot spare_parts round-tripped")
	t.assert_eq(sim2.layout.items.size(), 2, "layout.items count round-tripped")
	t.assert_true(sim2.hazards.has_hazard("custom_test_alert"), "active hazards round-tripped")
	t.assert_eq(sim2.serialize_save_json(), raw_json, "full JSON round-trip is identical")

	# Review Focus #5: Corrupt, empty, wrong-schema, and partially-corrupt payloads must fail atomically
	var pre_cash := sim2.economy.cash_usd
	var pre_soc := sim2.power_water.battery_soc_kwh
	var pre_items := sim2.layout.items.size()
	var pre_json := sim2.serialize_save_json()

	for bad_case in [
		{"name": "malformed_json", "raw": "{bad json"},
		{"name": "empty_object", "raw": "{}"},
		{"name": "wrong_schema", "raw": "{\"schema\":\"living-settlement-sim/save/999\"}"},
		{"name": "non_object_root", "raw": "[1, 2, 3]"},
	]:
		var res := sim2.load_save_json(str(bad_case["raw"]))
		t.assert_false(bool(res.get("ok", true)), "rejects " + str(bad_case["name"]))
		t.assert_true(not str(res.get("error", "")).is_empty(), "returns error message for " + str(bad_case["name"]))
		t.assert_near(sim2.economy.cash_usd, pre_cash, 1e-4, "cash unchanged after " + str(bad_case["name"]))
		t.assert_near(sim2.power_water.battery_soc_kwh, pre_soc, 1e-4, "battery SOC unchanged after " + str(bad_case["name"]))
		t.assert_eq(sim2.layout.items.size(), pre_items, "layout.items unchanged after " + str(bad_case["name"]))
		t.assert_eq(sim2.serialize_save_json(), pre_json, "full state 100% unchanged after " + str(bad_case["name"]))

	# Partial corruption test 1: valid clock + modified cash_usd, but corrupted layout section late in payload
	var partial: Dictionary = JSON.parse_string(raw_json)
	(partial["economy"] as Dictionary)["cash_usd"] = 1.0
	(partial["layout"] as Dictionary)["items"] = {"bad_id": {"id": "bad_id", "type_id": "nonexistent_buildable", "level": "underground", "position": [0, -8, 0], "rotation_y": 0.0, "scale": [1, 1, 1]}}
	var partial_res := sim2.load_save_json(JSON.stringify(partial))
	t.assert_false(bool(partial_res.get("ok", true)), "rejects partially corrupt save with unknown buildable")
	t.assert_near(sim2.economy.cash_usd, pre_cash, 1e-4, "atomic load leaves cash_usd 100% unchanged on late validation failure")
	t.assert_eq(sim2.layout.items.size(), pre_items, "atomic load leaves layout.items 100% unchanged on late validation failure")
	t.assert_eq(sim2.serialize_save_json(), pre_json, "atomic load leaves entire SettlementSim 100% unchanged on partial corruption")

	# Partial corruption test 2: physically impossible battery_soc_kwh > battery_capacity_kwh
	var bad_soc: Dictionary = JSON.parse_string(raw_json)
	(bad_soc["power_water"] as Dictionary)["battery_soc_kwh"] = 9999.0
	var bad_soc_res := sim2.load_save_json(JSON.stringify(bad_soc))
	t.assert_false(bool(bad_soc_res.get("ok", true)), "rejects save where battery_soc_kwh exceeds battery_capacity_kwh")
	t.assert_eq(sim2.serialize_save_json(), pre_json, "atomic load unchanged after impossible battery SOC")

	# Partial corruption test 3: invalid robot part ID inside robots section
	var bad_part: Dictionary = JSON.parse_string(raw_json)
	((bad_part["robots"] as Dictionary)["robots"]["atlas-01"]["installed_parts"] as Dictionary)["arm"] = "fake_laser_arm"
	var bad_part_res := sim2.load_save_json(JSON.stringify(bad_part))
	t.assert_false(bool(bad_part_res.get("ok", true)), "rejects save with unknown robot part_id")
	t.assert_eq(sim2.serialize_save_json(), pre_json, "atomic load unchanged after unknown robot part")
