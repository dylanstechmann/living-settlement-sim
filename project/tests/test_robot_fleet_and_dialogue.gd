extends RefCounted


class CustomMockProvider extends DialogueRouter.DialogueProvider:
	var calls: int = 0

	func route_intent(_robot_id: String, text: String, _context: Dictionary) -> Dictionary:
		calls += 1
		if text.to_lower().contains("custom_ping"):
			return {
				"tool_called": "get_status",
				"tool_args": {},
				"reply_override": "MOCK_PROVIDER_ACK",
			}
		return {}


func run(t: TestHarness) -> void:
	_test_initial_fleet_and_catalog_specs(t)
	_test_modular_part_swapping_and_guards(t)
	_test_follow_me_clamp_and_fast_forward_reconciliation(t)
	_test_live_drone_fab_dialogue_and_pluggable_provider(t)
	_test_weightlifting_no_lockout_and_overheat_consequences(t)
	_test_grow_room_cleaning_tending_and_dialogue_routing(t)
	_test_path_blocked_charging_and_resilience(t)
	_test_cumulative_realtime_drone_maintenance(t)


func _test_initial_fleet_and_catalog_specs(t: TestHarness) -> void:
	var fleet := RobotFleetSim.new()

	var expected_tasks := [
		"idle",
		"follow_player",
		"dock_workshop",
		"recharge",
		"grow_room_tending",
		"cleaning",
		"drone_fabrication",
		"kitchen_prep",
		"bioprinting_assist",
		"regen_lab_assist",
		"maintenance",
		"animal_training",
		"sports_soccer_tennis",
		"weightlifting",
	]
	t.assert_eq(RobotFleetSim.TASK_TYPES.size(), expected_tasks.size(), "exact 14 TASK_TYPES")
	for task_name in expected_tasks:
		t.assert_contains(RobotFleetSim.TASK_TYPES, task_name, "TASK_TYPES contains " + task_name)

	for zone_id in ["central_atrium", "grow_room", "robot_workshop", "drone_lab", "bio_wing", "kitchen", "satellite_desk", "utility_core", "surface_yard", "animal_pen", "sports_court", "gym_rack", "gig_gate"]:
		t.assert_contains(RobotFleetSim.ZONE_WAYPOINTS, zone_id, "ZONE_WAYPOINTS has " + zone_id)

	t.assert_contains(fleet.robots, "atlas-01", "atlas-01 initialized")
	t.assert_contains(fleet.robots, "pocketpal-02", "pocketpal-02 initialized")

	var atlas: Dictionary = fleet.robots["atlas-01"]
	t.assert_eq(str(atlas.get("id", "")), "atlas-01", "atlas id")
	t.assert_true(atlas.get("position") is Vector3, "atlas position is Vector3")
	t.assert_false(bool(atlas.get("path_blocked", true)), "path_blocked defaults to false")
	t.assert_near(float(atlas.get("max_battery_wh", 0.0)), 1800.0, 1e-3, "atlas starts with 600 + 1200 = 1800 Wh")
	t.assert_near(float(atlas.get("mass_kg", 0.0)), 54.0, 1e-3, "atlas default catalog mass_kg == 54.0")
	t.assert_gt(float(atlas.get("speed_mps", 0.0)), 0.5, "atlas positive speed_mps")
	t.assert_gt(float(atlas.get("draw_w", 0.0)), 100.0, "atlas positive draw_w")
	t.assert_contains(atlas.get("unlocked_skills", []), "cleaning", "atlas unlocked cleaning")
	t.assert_false((atlas.get("unlocked_skills", []) as Array).has("weightlifting"), "atlas lacks weightlifting initially")


func _test_modular_part_swapping_and_guards(t: TestHarness) -> void:
	var fleet := RobotFleetSim.new()
	var econ := ResearchEconomySim.new()
	var hazards := HazardEngine.new()

	# Outside robot_workshop must reject cleanly with must_dock_at_workshop
	fleet.set_robot_zone("atlas-01", "central_atrium")
	var start_cash := econ.cash_usd
	var undocked := fleet.swap_part("atlas-01", "battery_pack", "battery_pack_2400wh", econ)
	t.assert_false(bool(undocked.get("ok", true)), "swap outside workshop must fail")
	t.assert_eq(str(undocked.get("reason", "")), "must_dock_at_workshop", "reason is must_dock_at_workshop")
	t.assert_near(econ.cash_usd, start_cash, 1e-4, "cash unchanged on undocked swap")
	t.assert_eq(str(fleet.robots["atlas-01"]["installed_parts"]["battery_pack"]), "battery_pack_1200wh", "parts unchanged on undocked swap")

	# Dock atlas-01 at robot_workshop via task + step
	var dock_res := fleet.assign_task("atlas-01", "dock_workshop", "robot_workshop")
	t.assert_true(bool(dock_res.get("ok", false)), "dock_workshop task succeeds")
	fleet.step_hours(0.25, 1.0, null, null, hazards, 0.25)
	t.assert_eq(str(fleet.robots["atlas-01"]["zone"]), "robot_workshop", "atlas arrived at robot_workshop")
	t.assert_true(bool(fleet.robots["atlas-01"]["docked_at_workshop"]), "atlas docked_at_workshop == true")

	# Insufficient cash guard must reject without mutating parts or cash
	econ.cash_usd = 200.0
	var broke := fleet.swap_part("atlas-01", "battery_pack", "battery_pack_2400wh", econ)
	t.assert_false(bool(broke.get("ok", true)), "unaffordable swap rejected")
	t.assert_eq(str(broke.get("reason", "")), "insufficient_cash", "reason is insufficient_cash")
	t.assert_near(econ.cash_usd, 200.0, 1e-4, "cash unchanged on insufficient_cash")
	t.assert_eq(str(fleet.robots["atlas-01"]["installed_parts"]["battery_pack"]), "battery_pack_1200wh", "battery_pack unchanged on insufficient_cash")
	t.assert_near(float(fleet.robots["atlas-01"]["max_battery_wh"]), 1800.0, 1e-3, "max_battery_wh unchanged on insufficient_cash")

	# Slot mismatch rejected cleanly
	econ.cash_usd = 5000.0
	var mismatch := fleet.swap_part("atlas-01", "gripper", "arm_heavy_actuator", econ)
	t.assert_false(bool(mismatch.get("ok", true)), "slot mismatch rejected")
	t.assert_eq(str(mismatch.get("reason", "")), "slot_mismatch", "reason is slot_mismatch")
	t.assert_near(econ.cash_usd, 5000.0, 1e-4, "cash unchanged on slot mismatch")

	# Valid swap: battery_pack -> battery_pack_2400wh ($860, +6.3 kg, +1200 Wh, unlocks extended_shift)
	var old_mass := float(fleet.robots["atlas-01"]["mass_kg"])
	var old_speed_mult := float(fleet.robots["atlas-01"]["speed_mult"])
	var old_heat_factor := float(fleet.robots["atlas-01"]["motor_heat_factor"])
	var swap_bat := fleet.swap_part("atlas-01", "battery_pack", "battery_pack_2400wh", econ)
	t.assert_true(bool(swap_bat.get("ok", false)), "battery_pack swap succeeds when docked & funded")
	t.assert_near(float(swap_bat.get("cost_usd", 0.0)), 860.0, 1e-4, "battery_pack_2400wh costs $860")
	t.assert_near(econ.cash_usd, 5000.0 - 860.0, 1e-4, "cash deducted by $860")
	t.assert_near(econ.total_capex_usd, 860.0, 1e-4, "capex tracks robot part purchase")
	t.assert_near(float(fleet.robots["atlas-01"]["max_battery_wh"]), 3000.0, 1e-3, "max_battery_wh updated to 3000 Wh")
	t.assert_near(float(fleet.robots["atlas-01"]["mass_kg"]), old_mass + 6.3, 1e-3, "mass_kg increased by 6.3 kg")
	t.assert_true(float(fleet.robots["atlas-01"]["speed_mult"]) < old_speed_mult, "speed_mult updated for heavier battery")
	t.assert_true(float(fleet.robots["atlas-01"]["motor_heat_factor"]) < old_heat_factor, "motor_heat_factor updated")
	t.assert_contains(fleet.robots["atlas-01"]["unlocked_skills"], "extended_shift", "extended_shift unlocked")

	# Valid swap: gripper -> gripper_dexterous_5f ($780, +0.7 kg, unlocks bioprinting_assist & regen_lab_assist)
	var pre_grip_mass := float(fleet.robots["atlas-01"]["mass_kg"])
	var swap_grip := fleet.swap_part("atlas-01", "gripper", "gripper_dexterous_5f", econ)
	t.assert_true(bool(swap_grip.get("ok", false)), "gripper swap succeeds when docked & funded")
	t.assert_near(float(swap_grip.get("cost_usd", 0.0)), 780.0, 1e-4, "gripper_dexterous_5f costs $780")
	t.assert_near(econ.cash_usd, 5000.0 - 860.0 - 780.0, 1e-4, "cash deducted by $780")
	t.assert_near(float(fleet.robots["atlas-01"]["mass_kg"]), pre_grip_mass + 0.7, 1e-3, "mass_kg increased by 0.7 kg")
	t.assert_contains(fleet.robots["atlas-01"]["unlocked_skills"], "bioprinting_assist", "bioprinting_assist unlocked")
	t.assert_contains(fleet.robots["atlas-01"]["unlocked_skills"], "regen_lab_assist", "regen_lab_assist unlocked")

	# Downgrading back to owned spare battery_pack_1200wh costs $0 and clamps battery_wh to 1800 Wh
	fleet.robots["atlas-01"]["battery_wh"] = 3000.0
	var cash_before_reinstall := econ.cash_usd
	var swap_back := fleet.swap_part("atlas-01", "battery_pack", "battery_pack_1200wh", econ)
	t.assert_true(bool(swap_back.get("ok", false)), "reinstalling owned spare succeeds")
	t.assert_near(float(swap_back.get("cost_usd", -1.0)), 0.0, 1e-4, "reinstalling owned spare costs $0")
	t.assert_near(econ.cash_usd, cash_before_reinstall, 1e-4, "cash unchanged when reinstalling owned spare")
	t.assert_near(float(fleet.robots["atlas-01"]["max_battery_wh"]), 1800.0, 1e-3, "max_battery_wh back to 1800 Wh")
	t.assert_near(float(fleet.robots["atlas-01"]["battery_wh"]), 1800.0, 1e-3, "battery_wh clamped to new max_battery_wh")


func _test_follow_me_clamp_and_fast_forward_reconciliation(t: TestHarness) -> void:
	var fleet := RobotFleetSim.new()
	var clock := SimClock.new()
	var dialogue := DialogueRouter.new()

	clock.set_speed(60.0)
	t.assert_near(clock.speed_scale, 60.0, 1e-4, "clock initially at 60x")

	var ctx := {
		"robots": fleet,
		"clock": clock,
	}
	var res := dialogue.handle_message("atlas-01", "follow me", ctx)
	t.assert_eq(str(res.get("tool_called", "")), "follow_player", "follow me routes to follow_player tool")
	t.assert_eq(str(fleet.robots["atlas-01"]["current_task"]), "follow_player", "atlas-01 current_task == follow_player")
	t.assert_near(clock.speed_scale, 1.0, 1e-4, "follow me clamps clock.speed_scale to 1.0")
	t.assert_false(clock.paused, "follow me unpauses clock at 1.0x")

	# Non-follow robot assigned to grow_room_tending should keep its task across fast-forward
	fleet.assign_task("pocketpal-02", "grow_room_tending", "grow_room")
	# Simulate mid-room follow offset before fast-forward
	fleet.robots["atlas-01"]["position"] = Vector3(3.5, -8.0, 2.2)

	var cancelled := fleet.on_fast_forward_started()
	t.assert_contains(cancelled, "atlas-01", "atlas-01 cancelled from follow_player on fast-forward")
	t.assert_eq(str(fleet.robots["atlas-01"]["current_task"]), "idle", "atlas-01 transitions cleanly to idle")
	t.assert_eq(str(fleet.robots["pocketpal-02"]["current_task"]), "grow_room_tending", "pocketpal-02 keeps grow_room_tending on fast-forward")
	var zone_wp: Vector3 = RobotFleetSim.ZONE_WAYPOINTS[str(fleet.robots["atlas-01"]["zone"])]
	t.assert_true((fleet.robots["atlas-01"]["position"] as Vector3).distance_to(zone_wp) < 1e-3, "atlas-01 position reconciled to authoritative zone waypoint")


func _test_live_drone_fab_dialogue_and_pluggable_provider(t: TestHarness) -> void:
	var fleet := RobotFleetSim.new()
	var drone_fab := DroneFabSim.new()
	var hazards := HazardEngine.new()
	var dialogue := DialogueRouter.new()

	t.assert_true(drone_fab.queue_part("tag_enclosure"), "queue tag_enclosure")
	drone_fab.step_hours(0.5, 1.0, 0.0, hazards, 0.5)
	var pct1 := float(drone_fab.active_job.get("progress_pct", 0.0))
	t.assert_gt(pct1, 10.0, "tag_enclosure progressed after 0.5h")

	var ctx := {
		"robots": fleet,
		"drone_fab": drone_fab,
		"hazards": hazards,
	}
	var r1 := dialogue.handle_message("atlas-01", "report your progress on drone fabrication", ctx)
	t.assert_eq(str(r1.get("tool_called", "")), "report_lab_metrics", "drone progress routes to report_lab_metrics")
	var reply1 := str(r1.get("reply", ""))
	t.assert_contains(reply1, "tag_enclosure", "reply1 includes active part name")
	t.assert_contains(reply1, "%.1f%%" % pct1, "reply1 includes live percentage")
	t.assert_contains(reply1, "SPC", "reply1 includes SPC status")

	# Advance print further and verify reply updates dynamically
	drone_fab.step_hours(0.5, 1.0, 0.0, hazards, 1.0)
	var pct2 := float(drone_fab.active_job.get("progress_pct", 0.0))
	t.assert_gt(pct2, pct1 + 20.0, "tag_enclosure advanced further")
	var r2 := dialogue.handle_message("atlas-01", "what is your progress on drone fabrication", ctx)
	var reply2 := str(r2.get("reply", ""))
	t.assert_contains(reply2, "tag_enclosure", "reply2 includes active part name")
	t.assert_contains(reply2, "%.1f%%" % pct2, "reply2 reflects updated live percentage")
	t.assert_true(reply1 != reply2, "reply updates dynamically with DroneFabSim state")

	# Complete tag_enclosure and start thrust_stand -> reply reflects completed count + new part
	drone_fab.queue_part("thrust_stand")
	drone_fab.step_hours(1.0, 1.0, 0.0, hazards, 2.0)
	t.assert_eq(drone_fab.completed_parts.size(), 1, "1 part completed")
	t.assert_eq(drone_fab.spc_pass_count, 1, "1 SPC pass recorded")
	var r3 := dialogue.handle_message("atlas-01", "report your progress on drone fabrication", ctx)
	var reply3 := str(r3.get("reply", ""))
	t.assert_contains(reply3, "thrust_stand", "reply3 switches to new active part thrust_stand")
	t.assert_contains(reply3, "1 pass", "reply3 reflects live SPC pass count")

	# Pluggable DialogueProvider class override
	var mock_provider := CustomMockProvider.new()
	dialogue.provider = mock_provider
	var mock_res := dialogue.handle_message("atlas-01", "custom_ping please", ctx)
	t.assert_eq(mock_provider.calls, 1, "custom DialogueProvider called")
	t.assert_eq(str(mock_res.get("reply", "")), "MOCK_PROVIDER_ACK", "custom DialogueProvider reply returned")
	dialogue.provider = null

	# Pluggable provider_fn Callable slot override
	dialogue.provider_fn = func(_rid: String, _txt: String, _c: Dictionary) -> Dictionary:
		return {
			"tool_called": "get_status",
			"tool_args": {},
			"reply_override": "CALLABLE_PROVIDER_OK",
		}
	var fn_res := dialogue.handle_message("atlas-01", "anything", ctx)
	t.assert_eq(str(fn_res.get("reply", "")), "CALLABLE_PROVIDER_OK", "provider_fn callable slot works")
	dialogue.provider_fn = Callable()


func _test_weightlifting_no_lockout_and_overheat_consequences(t: TestHarness) -> void:
	var fleet := RobotFleetSim.new()
	var econ := ResearchEconomySim.new()
	var hazards := HazardEngine.new()
	econ.cash_usd = 5000.0

	# Upgrade pocketpal-02 with heavy actuator arm & heavy clamp while docked
	fleet.set_robot_zone("pocketpal-02", "robot_workshop")
	t.assert_true(bool(fleet.swap_part("pocketpal-02", "arm", "arm_heavy_actuator", econ).get("ok", false)), "pocketpal gets arm_heavy_actuator")
	t.assert_true(bool(fleet.swap_part("pocketpal-02", "gripper", "gripper_heavy_clamp", econ).get("ok", false)), "pocketpal gets gripper_heavy_clamp")

	# Position both at gym_rack so comparison isolates workload thermal/wear rates cleanly
	fleet.set_robot_zone("atlas-01", "gym_rack")
	fleet.set_robot_zone("pocketpal-02", "gym_rack")

	# Assigning weightlifting to unequipped atlas-01 MUST succeed with a warning (no hard lockout!)
	var warn_assign := fleet.assign_task("atlas-01", "weightlifting", "gym_rack")
	t.assert_true(bool(warn_assign.get("ok", false)), "unequipped weightlifting succeeds without lockout")
	t.assert_gt((warn_assign.get("warnings", []) as Array).size(), 0, "unequipped weightlifting emits clear warning")

	# Equipped pocketpal-02 assigns cleanly with no warnings
	var clean_assign := fleet.assign_task("pocketpal-02", "weightlifting", "gym_rack")
	t.assert_true(bool(clean_assign.get("ok", false)), "equipped weightlifting succeeds")
	t.assert_eq((clean_assign.get("warnings", []) as Array).size(), 0, "equipped weightlifting emits no warnings")

	# Step 0.5h -> unequipped atlas-01 crosses >= 75C amber overheat; pocketpal-02 stays cool
	fleet.step_hours(0.5, 1.0, null, null, hazards, 0.5)
	var atlas_temp_half := float(fleet.robots["atlas-01"]["motor_temp_c"])
	var pal_temp_half := float(fleet.robots["pocketpal-02"]["motor_temp_c"])
	t.assert_gt(atlas_temp_half, pal_temp_half + 15.0, "unequipped robot heats up much faster")
	t.assert_gt(float(fleet.robots["atlas-01"]["wear_pct"]), float(fleet.robots["pocketpal-02"]["wear_pct"]), "unequipped robot accumulates more wear")
	t.assert_true(atlas_temp_half >= 75.0, "unequipped weightlifting crosses 75C overheat threshold")
	t.assert_true(hazards.has_hazard("robot_overheat_atlas-01"), "amber/red overheat hazard raised for atlas-01")
	t.assert_false(hazards.has_hazard("robot_overheat_pocketpal-02"), "equipped pocketpal-02 has no overheat hazard")

	# Step another 0.75h -> unequipped atlas-01 escalates to >= 90C red overheat
	fleet.step_hours(0.75, 1.0, null, null, hazards, 1.25)
	t.assert_true(float(fleet.robots["atlas-01"]["motor_temp_c"]) >= 90.0, "sustained unequipped lifting crosses 90C red threshold")
	t.assert_eq(str(hazards.active_hazards["robot_overheat_atlas-01"]["severity"]), "red", "overheat hazard escalates to red >= 90C")
	t.assert_true(float(fleet.robots["pocketpal-02"]["motor_temp_c"]) < 75.0, "equipped robot stays below 75C")


func _test_grow_room_cleaning_tending_and_dialogue_routing(t: TestHarness) -> void:
	var fleet := RobotFleetSim.new()
	var hydro := HydroponicCropSim.new()
	var drone_fab := DroneFabSim.new()
	var clock := SimClock.new()
	var hazards := HazardEngine.new()
	var dialogue := DialogueRouter.new()

	hydro.grime_pct = 55.0
	hydro.crop_health_pct = 72.0

	var ctx := {
		"robots": fleet,
		"clock": clock,
		"hydro": hydro,
		"drone_fab": drone_fab,
		"hazards": hazards,
	}

	var clean_cmd := dialogue.handle_message("atlas-01", "clean the grow room", ctx)
	t.assert_eq(str(clean_cmd.get("tool_called", "")), "clean_area", "clean command routes to clean_area")
	t.assert_eq(str(fleet.robots["atlas-01"]["current_task"]), "cleaning", "atlas-01 assigned cleaning")
	t.assert_eq(str(fleet.robots["atlas-01"]["target_zone"]), "grow_room", "atlas-01 targeting grow_room")

	var tend_cmd := dialogue.handle_message("pocketpal-02", "tend the grow room", ctx)
	t.assert_eq(str(tend_cmd.get("tool_called", "")), "assign_task", "tend command routes to assign_task")
	t.assert_eq(str(fleet.robots["pocketpal-02"]["current_task"]), "grow_room_tending", "pocketpal-02 assigned grow_room_tending")

	for i in range(6):
		fleet.step_hours(0.5, 1.0, hydro, drone_fab, hazards, float(i + 1) * 0.5)

	t.assert_true(hydro.grime_pct < 20.0, "cleaning + tending significantly reduces hydro.grime_pct")
	t.assert_gt(hydro.crop_health_pct, 76.0, "grow_room_tending boosts hydro.crop_health_pct")

	# Verify routing for all remaining natural dialogue intents
	var intent_checks := [
		["dock at workshop", "dock_at_workshop", "dock_workshop"],
		["recharge", "recharge", "recharge"],
		["train animals", "assign_task", "animal_training"],
		["play soccer", "assign_task", "sports_soccer_tennis"],
		["weightlifting", "assign_task", "weightlifting"],
		["work in bioprinting lab", "assign_task", "bioprinting_assist"],
		["work in regen lab", "assign_task", "regen_lab_assist"],
		["help in kitchen", "assign_task", "kitchen_prep"],
		["do maintenance", "assign_task", "maintenance"],
	]
	for check in intent_checks:
		var msg := str(check[0])
		var exp_tool := str(check[1])
		var exp_task := str(check[2])
		var resp := dialogue.handle_message("atlas-01", msg, ctx)
		t.assert_eq(str(resp.get("tool_called", "")), exp_tool, "intent '%s' tool_called" % msg)
		t.assert_eq(str(fleet.robots["atlas-01"]["current_task"]), exp_task, "intent '%s' sets task %s" % [msg, exp_task])

	var status_resp := dialogue.handle_message("atlas-01", "status", ctx)
	t.assert_eq(str(status_resp.get("tool_called", "")), "get_status", "status routes to get_status")
	t.assert_contains(str(status_resp.get("reply", "")), "Atlas-01", "status reply names Atlas-01")

	# Disambiguation checks: battery charge query stays get_status; printer repair routes to maintenance in drone_lab
	var charge_q := dialogue.handle_message("atlas-01", "what is your battery charge?", ctx)
	t.assert_eq(str(charge_q.get("tool_called", "")), "get_status", "battery charge query routes to get_status, not recharge")

	drone_fab.maintenance_needed = true
	var maint_cmd := dialogue.handle_message("atlas-01", "repair drone printer", ctx)
	t.assert_eq(str(maint_cmd.get("tool_called", "")), "assign_task", "repair drone printer routes to assign_task")
	t.assert_eq(str(fleet.robots["atlas-01"]["current_task"]), "maintenance", "repair drone printer assigns maintenance")
	t.assert_eq(str(fleet.robots["atlas-01"]["target_zone"]), "drone_lab", "repair drone printer targets drone_lab")
	fleet.step_hours(0.5, 1.0, hydro, drone_fab, hazards, 4.0)
	t.assert_false(drone_fab.maintenance_needed, "maintenance robot clears drone_fab.maintenance_needed")


func _test_path_blocked_charging_and_resilience(t: TestHarness) -> void:
	var fleet := RobotFleetSim.new()
	var hazards := HazardEngine.new()
	var clock := SimClock.new()
	var dialogue := DialogueRouter.new()

	# Pre-flight ruling: path_blocked halts travel, raises amber hazard, and surfaces in dialogue
	fleet.set_robot_zone("atlas-01", "central_atrium")
	fleet.assign_task("atlas-01", "grow_room_tending", "grow_room")
	fleet.set_robot_path_blocked("atlas-01", true, "partition blocking doorway", hazards, 5.0)
	t.assert_true(bool(fleet.robots["atlas-01"]["path_blocked"]), "path_blocked flag is true")
	t.assert_true(hazards.has_hazard("robot_path_blocked_atlas-01"), "amber path_blocked hazard raised")
	t.assert_eq(str(hazards.active_hazards["robot_path_blocked_atlas-01"]["severity"]), "amber", "path_blocked severity is amber")

	fleet.step_hours(1.0, 1.0, null, null, hazards, 6.0)
	t.assert_eq(str(fleet.robots["atlas-01"]["zone"]), "central_atrium", "blocked robot does not teleport through obstacle")
	t.assert_eq(str(fleet.robots["atlas-01"]["state"]), "path_blocked", "blocked robot reports path_blocked state")

	var ctx := {"robots": fleet, "clock": clock, "hazards": hazards}
	var st_blocked := dialogue.handle_message("atlas-01", "status", ctx)
	t.assert_contains(str(st_blocked.get("reply", "")).to_lower(), "blocked", "status reply explains blocked path")
	var fl_blocked := dialogue.handle_message("atlas-01", "follow me", ctx)
	t.assert_contains(str(fl_blocked.get("reply", "")).to_lower(), "blocked", "follow reply notes blocked path")

	# Clearing path_blocked clears hazard and allows movement to resume
	fleet.set_robot_path_blocked("atlas-01", false, "", hazards, 6.5)
	t.assert_false(hazards.has_hazard("robot_path_blocked_atlas-01"), "path_blocked hazard cleared")
	fleet.assign_task("atlas-01", "grow_room_tending", "grow_room")
	fleet.step_hours(0.25, 1.0, null, null, hazards, 6.75)
	t.assert_eq(str(fleet.robots["atlas-01"]["zone"]), "grow_room", "unblocked robot arrives at grow_room")

	# Charging behavior at robot_workshop
	fleet.set_robot_zone("atlas-01", "robot_workshop")
	fleet.robots["atlas-01"]["battery_wh"] = 600.0
	fleet.assign_task("atlas-01", "recharge", "robot_workshop")
	var unpowered := fleet.step_hours(0.5, 0.0, null, null, hazards, 7.25)
	t.assert_near(float(fleet.robots["atlas-01"]["battery_wh"]), 600.0, 1e-3, "no charging when bus_power_frac == 0")
	t.assert_near(float(unpowered.get("charging_kw", 1.0)), 0.0, 1e-4, "charging_kw == 0 when bus unpowered")

	var powered := fleet.step_hours(0.5, 1.0, null, null, hazards, 7.75)
	t.assert_gt(float(fleet.robots["atlas-01"]["battery_wh"]), 1000.0, "battery recharges from powered workshop bus")
	t.assert_gt(float(powered.get("charging_kw", 0.0)), 0.5, "charging_kw reports positive bus demand")

	# Docked without charging stays docked (does not switch to working)
	fleet.set_robot_charging("atlas-01", false)
	fleet.assign_task("atlas-01", "dock_workshop", "robot_workshop")
	fleet.step_hours(0.25, 1.0, null, null, hazards, 8.0)
	t.assert_eq(str(fleet.robots["atlas-01"]["state"]), "docked", "dock_workshop with charging disabled stays docked")
	fleet.set_robot_charging("atlas-01", true)
	fleet.assign_task("atlas-01", "recharge", "robot_workshop")

	# sync_robot_pose updates position & infers zone
	t.assert_true(fleet.sync_robot_pose("pocketpal-02", Vector3(15.5, -8.0, 0.2)), "sync_robot_pose succeeds")
	t.assert_eq(str(fleet.robots["pocketpal-02"]["zone"]), "robot_workshop", "sync_robot_pose infers robot_workshop")
	t.assert_true(bool(fleet.robots["pocketpal-02"]["docked_at_workshop"]), "sync_robot_pose sets docked_at_workshop")

	# NaN / negative dt_h resilience and save/load round-trip
	var snap_bat := float(fleet.robots["atlas-01"]["battery_wh"])
	fleet.step_hours(NAN, 1.0, null, null, hazards, 8.0)
	fleet.step_hours(-2.0, 1.0, null, null, hazards, 8.0)
	t.assert_near(float(fleet.robots["atlas-01"]["battery_wh"]), snap_bat, 1e-4, "NaN/negative dt_h does not corrupt battery_wh")

	var saved := fleet.to_save_dict()
	var restored := RobotFleetSim.new()
	t.assert_true(restored.from_save_dict(saved), "from_save_dict succeeds on valid save")
	t.assert_near(float(restored.robots["atlas-01"]["battery_wh"]), snap_bat, 1e-4, "battery_wh preserved across save/load")
	t.assert_eq(str(restored.robots["atlas-01"]["current_task"]), "recharge", "current_task preserved across save/load")


func _test_cumulative_realtime_drone_maintenance(t: TestHarness) -> void:
	# Regression test: real-time small ticks (0.02h << 0.25h) must accumulate maintenance work
	# and complete DroneFabSim maintenance cleanly once cumulative effective work reaches 0.25h.
	var fleet := RobotFleetSim.new()
	var drone_fab := DroneFabSim.new()
	var hazards := HazardEngine.new()

	drone_fab.maintenance_needed = true
	hazards.raise_hazard("drone_printer_maintenance", "amber", "drone_lab", "Calibration needed", 0.0)

	# Place atlas-01 directly in drone_lab so each 0.02h tick contributes exact 0.02h effective work
	fleet.set_robot_zone("atlas-01", "drone_lab")
	fleet.assign_task("atlas-01", "maintenance", "drone_lab")

	# 12 ticks * 0.02h = 0.24h (< 0.25h threshold): maintenance must remain needed
	for i in range(12):
		fleet.step_hours(0.02, 1.0, null, drone_fab, hazards, float(i + 1) * 0.02)
	t.assert_true(drone_fab.maintenance_needed, "drone maintenance still needed before 0.25h cumulative work (0.24h)")
	t.assert_near(float(fleet.robots["atlas-01"]["maintenance_work_h"]), 0.24, 1e-4, "cumulative maintenance_work_h == 0.24h")
	t.assert_true(hazards.has_hazard("drone_printer_maintenance"), "maintenance hazard still active at 0.24h")

	# Save/load mid-maintenance preserves maintenance_work_h
	var mid_save := fleet.to_save_dict()
	var restored := RobotFleetSim.new()
	t.assert_true(restored.from_save_dict(mid_save), "mid-maintenance save restores cleanly")
	t.assert_near(float(restored.robots["atlas-01"]["maintenance_work_h"]), 0.24, 1e-4, "maintenance_work_h preserved across save/load")

	# 13th tick crosses 0.26h >= 0.25h on restored fleet -> completes maintenance & resets accumulator
	restored.step_hours(0.02, 1.0, null, drone_fab, hazards, 0.26)
	t.assert_false(drone_fab.maintenance_needed, "drone maintenance completes across small ticks at >= 0.25h cumulative")
	t.assert_false(hazards.has_hazard("drone_printer_maintenance"), "drone_printer_maintenance hazard cleared")
	t.assert_near(float(restored.robots["atlas-01"]["maintenance_work_h"]), 0.0, 1e-4, "maintenance_work_h resets to 0.0 after completion")

	# Also verify 30 x 0.02h real-time ticks starting from another zone (travel + work) clears maintenance
	var fleet2 := RobotFleetSim.new()
	var drone_fab2 := DroneFabSim.new()
	var haz2 := HazardEngine.new()
	drone_fab2.maintenance_needed = true
	fleet2.set_robot_zone("atlas-01", "central_atrium")
	fleet2.assign_task("atlas-01", "maintenance", "drone_lab")
	for i in range(30):
		fleet2.step_hours(0.02, 1.0, null, drone_fab2, haz2, float(i + 1) * 0.02)
	t.assert_false(drone_fab2.maintenance_needed, "30 x 0.02h real-time ticks including travel clears drone maintenance")

	# Switching away from maintenance resets partial maintenance_work_h
	drone_fab2.maintenance_needed = true
	fleet2.step_hours(0.10, 1.0, null, drone_fab2, haz2, 0.70)
	t.assert_near(float(fleet2.robots["atlas-01"]["maintenance_work_h"]), 0.10, 1e-4, "partial maintenance accumulated")
	fleet2.assign_task("atlas-01", "idle")
	t.assert_near(float(fleet2.robots["atlas-01"]["maintenance_work_h"]), 0.0, 1e-4, "switching away from maintenance resets accumulator")
