extends RefCounted


func run(t: TestHarness) -> void:
	_test_unfabricated_coverings_and_atomic_fabrication(t)
	_test_covering_physics_effects_in_step(t)
	_test_bioprinting_anthro_vascular_skin_nominal_and_unsafe(t)
	_test_multi_humanoid_fleet_fabrication_decommission_and_stepping(t)
	_test_save_v6_roundtrip_migrations_and_atomic_rollback(t)


func _test_unfabricated_coverings_and_atomic_fabrication(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var fleet := sim.robots

	t.assert_eq(RobotFleetSim.MAX_ROBOT_FLEET, 6, "MAX_ROBOT_FLEET == 6")
	t.assert_eq(fleet.get_robot_covering("atlas-01"), "none", "atlas-01 defaults to covering == none")
	t.assert_eq(fleet.get_robot_covering("pocketpal-02"), "none", "pocketpal-02 defaults to covering == none")
	t.assert_near(fleet.get_robot_covering_opacity("atlas-01"), 0.65, 1e-4, "atlas-01 default covering_opacity == 0.65")
	t.assert_eq(str(fleet.robots["atlas-01"].get("archetype", "")), "standard_anthro", "atlas-01 archetype == standard_anthro")
	t.assert_eq(str(fleet.robots["pocketpal-02"].get("archetype", "")), "compact_lab", "pocketpal-02 archetype == compact_lab")
	t.assert_eq(str(fleet.robots["pocketpal-02"].get("role_focus", "")), "grow_room_tending", "pocketpal-02 role_focus == grow_room_tending")
	t.assert_false(bool(fleet.robots["atlas-01"].get("fabricated", true)), "atlas-01 fabricated == false")
	t.assert_false(bool(fleet.robots["pocketpal-02"].get("fabricated", true)), "pocketpal-02 fabricated == false")

	# Always-unlocked coverings available immediately; fabricable coverings unavailable until fabricated
	t.assert_true(fleet.is_covering_available_for_robot("atlas-01", "none"), "none available by default")
	t.assert_true(fleet.is_covering_available_for_robot("atlas-01", "legacy_printed_shell"), "legacy_printed_shell available by default")
	for fab_cov in RobotFleetSim.FABRICABLE_COVERINGS:
		t.assert_false(fleet.is_covering_available_for_robot("atlas-01", fab_cov), "unfabricated covering unavailable: " + fab_cov)
		var rej := fleet.set_robot_covering("atlas-01", fab_cov)
		t.assert_false(bool(rej.get("ok", true)), "unfabricated covering rejected: " + fab_cov)
		t.assert_eq(str(rej.get("reason", "")), "requires_fabrication", "reason == requires_fabrication for " + fab_cov)
		t.assert_eq(fleet.get_robot_covering("atlas-01"), "none", "covering unchanged after rejection: " + fab_cov)

	# Unknown robot / unknown covering rejected cleanly
	var bad_rob := fleet.set_robot_covering("ghost-99", "none")
	t.assert_false(bool(bad_rob.get("ok", true)), "unknown robot rejected")
	t.assert_eq(str(bad_rob.get("reason", "")), "unknown_robot", "unknown robot reason == unknown_robot")
	var bad_cov := fleet.set_robot_covering("atlas-01", "vibranium_plate")
	t.assert_false(bool(bad_cov.get("ok", true)), "unknown covering rejected")
	t.assert_eq(str(bad_cov.get("reason", "")), "unknown_covering", "unknown covering reason == unknown_covering")

	# Fabricate validation: unknown, not_fabricable, requires_bioprinting_lab
	t.assert_eq(str(sim.fabricate_covering("plasma_cloak").get("reason", "")), "unknown_covering", "fabricate unknown rejected")
	t.assert_eq(str(sim.fabricate_covering("none").get("reason", "")), "not_fabricable", "fabricate none rejected")
	t.assert_eq(str(sim.fabricate_covering("legacy_printed_shell").get("reason", "")), "not_fabricable", "fabricate legacy_printed_shell rejected")
	t.assert_eq(str(sim.fabricate_covering("bioprinted_skin").get("reason", "")), "requires_bioprinting_lab", "fabricate bioprinted_skin requires BioLabsSim")

	# Atomic short-funds guard: deducts NOTHING from cash or battery
	sim.economy.cash_usd = 50.0
	sim.power_water.battery_soc_kwh = 100.0
	var short_cash := sim.fabricate_covering("printed_polymer")
	t.assert_false(bool(short_cash.get("ok", true)), "short cash rejects printed_polymer fabrication")
	t.assert_eq(str(short_cash.get("reason", "")), "insufficient_funds", "short cash reason == insufficient_funds")
	t.assert_near(sim.economy.cash_usd, 50.0, 1e-4, "cash unchanged on insufficient_funds")
	t.assert_near(sim.power_water.battery_soc_kwh, 100.0, 1e-4, "battery unchanged on insufficient_funds")
	t.assert_eq(int(fleet.covering_inventory["printed_polymer"]), 0, "inventory unchanged on insufficient_funds")

	# Atomic short-battery guard: deducts NOTHING from cash or battery
	sim.economy.cash_usd = 1000.0
	sim.power_water.battery_soc_kwh = 1.0
	var short_batt := sim.fabricate_covering("printed_polymer")
	t.assert_false(bool(short_batt.get("ok", true)), "short battery rejects printed_polymer fabrication")
	t.assert_eq(str(short_batt.get("reason", "")), "insufficient_battery", "short battery reason == insufficient_battery")
	t.assert_near(sim.economy.cash_usd, 1000.0, 1e-4, "cash unchanged on insufficient_battery")
	t.assert_near(sim.power_water.battery_soc_kwh, 1.0, 1e-4, "battery unchanged on insufficient_battery")
	t.assert_eq(int(fleet.covering_inventory["printed_polymer"]), 0, "inventory unchanged on insufficient_battery")

	# Nominal fabrication of printed_polymer ($120, 1.5 kWh) and printed_metal ($280, 4.0 kWh)
	sim.economy.cash_usd = 2000.0
	sim.power_water.battery_soc_kwh = 100.0
	sim.clock.sim_hours = 12.5
	var fab_poly := sim.fabricate_covering("printed_polymer")
	t.assert_true(bool(fab_poly.get("ok", false)), "printed_polymer fabrication succeeds")
	t.assert_near(sim.economy.cash_usd, 1880.0, 1e-4, "printed_polymer deducts $120")
	t.assert_near(sim.power_water.battery_soc_kwh, 98.5, 1e-4, "printed_polymer deducts 1.5 kWh")
	t.assert_eq(int(fab_poly.get("inventory", 0)), 1, "printed_polymer inventory == 1")
	t.assert_eq(int(fleet.fabricated_coverings_total["printed_polymer"]), 1, "printed_polymer fabricated total == 1")

	sim.clock.sim_hours = 18.25
	var fab_metal := sim.fabricate_covering("printed_metal")
	t.assert_true(bool(fab_metal.get("ok", false)), "printed_metal fabrication succeeds")
	t.assert_near(sim.economy.cash_usd, 1600.0, 1e-4, "printed_metal deducts $280")
	t.assert_near(sim.power_water.battery_soc_kwh, 94.5, 1e-4, "printed_metal deducts 4.0 kWh")
	t.assert_eq(int(fleet.covering_inventory["printed_metal"]), 1, "printed_metal inventory == 1")
	t.assert_eq(fleet.fabricated_coverings_history.size(), 2, "fabricated_coverings_history records both crafts")
	t.assert_near(float(fleet.fabricated_coverings_history[0].get("completed_at_h", -1.0)), 12.5, 1e-4, "polymer craft history timestamp matches clock.sim_hours")
	t.assert_near(float(fleet.fabricated_coverings_history[1].get("completed_at_h", -1.0)), 18.25, 1e-4, "metal craft history timestamp matches clock.sim_hours")

	# Equip consumes 1 unit; second robot cannot equip when stock == 0; same-covering is no-op
	t.assert_true(fleet.is_covering_available_for_robot("atlas-01", "printed_polymer"), "printed_polymer available once fabricated")
	var eq_poly := fleet.set_robot_covering("atlas-01", "printed_polymer")
	t.assert_true(bool(eq_poly.get("ok", false)), "atlas-01 equips printed_polymer")
	t.assert_true(bool(eq_poly.get("changed", false)), "equip sets changed == true")
	t.assert_eq(fleet.get_robot_covering("atlas-01"), "printed_polymer", "atlas-01 wears printed_polymer")
	t.assert_eq(int(fleet.covering_inventory["printed_polymer"]), 0, "equip consumed 1 printed_polymer")
	t.assert_true(fleet.is_covering_available_for_robot("atlas-01", "printed_polymer"), "wearing robot still reports covering available")
	t.assert_false(fleet.is_covering_available_for_robot("pocketpal-02", "printed_polymer"), "other robot cannot equip depleted covering")

	var noop_res := fleet.set_robot_covering("atlas-01", "printed_polymer")
	t.assert_true(bool(noop_res.get("ok", false)), "re-equipping current covering succeeds")
	t.assert_false(bool(noop_res.get("changed", true)), "re-equipping current covering sets changed == false")
	t.assert_eq(int(fleet.covering_inventory["printed_polymer"]), 0, "no-op leaves inventory intact")

	# Direct switch printed_polymer -> printed_metal returns 1 polymer and consumes 1 metal
	var sw_metal := fleet.set_robot_covering("atlas-01", "printed_metal")
	t.assert_true(bool(sw_metal.get("ok", false)), "switching polymer -> metal succeeds")
	t.assert_eq(int(fleet.covering_inventory["printed_polymer"]), 1, "previous printed_polymer returned to inventory")
	t.assert_eq(int(fleet.covering_inventory["printed_metal"]), 0, "new printed_metal consumed from inventory")

	# Unequip to none returns 1 printed_metal back to inventory
	var un_res := fleet.set_robot_covering("atlas-01", "none")
	t.assert_true(bool(un_res.get("ok", false)), "unequip to none succeeds")
	t.assert_eq(int(fleet.covering_inventory["printed_metal"]), 1, "unequipping metal returned 1 unit to inventory")
	t.assert_eq(fleet.get_robot_covering("atlas-01"), "none", "atlas-01 back to none")


func _test_covering_physics_effects_in_step(t: TestHarness) -> void:
	# Compare identical maintenance workload across none, printed_polymer, printed_metal, bioprinted_skin
	var results: Dictionary = {}
	for cov in ["none", "printed_polymer", "printed_metal", "bioprinted_skin"]:
		var fleet := RobotFleetSim.new()
		var hazards := HazardEngine.new()
		if cov == "printed_polymer" or cov == "printed_metal":
			t.assert_true(bool(fleet.fabricate_covering(cov).get("ok", false)), "fabricate " + cov)
		elif cov == "bioprinted_skin":
			t.assert_true(bool(fleet.grant_bioprinted_skin_construct({}).get("ok", false)), "grant bioprinted_skin")
		if cov != "none":
			t.assert_true(bool(fleet.set_robot_covering("atlas-01", cov).get("ok", false)), "equip " + cov)

		var spd := float(fleet.robots["atlas-01"]["speed_mps"])
		fleet.set_robot_zone("atlas-01", "utility_core")
		fleet.assign_task("atlas-01", "maintenance", "utility_core")
		fleet.step_hours(1.0, 1.0, null, null, hazards, 1.0)
		results[cov] = {
			"speed_mps": spd,
			"wear_pct": float(fleet.robots["atlas-01"]["wear_pct"]),
			"motor_temp_c": float(fleet.robots["atlas-01"]["motor_temp_c"]),
		}

	# Speed ordering: printed_metal (0.94x) < printed_polymer (0.99x) < none (1.0x) == bioprinted_skin (1.0x)
	t.assert_true(
		float(results["printed_metal"]["speed_mps"]) < float(results["printed_polymer"]["speed_mps"]),
		"printed_metal is slower than printed_polymer"
	)
	t.assert_true(
		float(results["printed_polymer"]["speed_mps"]) < float(results["none"]["speed_mps"]),
		"printed_polymer is slightly slower than uncovered none"
	)
	t.assert_near(
		float(results["bioprinted_skin"]["speed_mps"]),
		float(results["none"]["speed_mps"]),
		1e-4,
		"bioprinted_skin preserves 1.0x walking speed"
	)

	# Wear ordering: printed_metal (0.55x) < bioprinted_skin (0.70x) < printed_polymer (0.75x) < none (1.0x)
	t.assert_true(
		float(results["printed_metal"]["wear_pct"]) < float(results["bioprinted_skin"]["wear_pct"]),
		"printed_metal reduces wear more than bioprinted_skin"
	)
	t.assert_true(
		float(results["bioprinted_skin"]["wear_pct"]) < float(results["printed_polymer"]["wear_pct"]),
		"bioprinted_skin reduces wear more than printed_polymer"
	)
	t.assert_true(
		float(results["printed_polymer"]["wear_pct"]) < float(results["none"]["wear_pct"]),
		"printed_polymer reduces wear compared to uncovered none"
	)

	# Thermal ordering: bioprinted_skin (-0.2 C) < none (0.0 C) < printed_metal (+0.1 C) < printed_polymer (+0.3 C)
	t.assert_true(
		float(results["bioprinted_skin"]["motor_temp_c"]) < float(results["none"]["motor_temp_c"]),
		"vascularized bioprinted_skin cools motor slightly below uncovered none"
	)
	t.assert_true(
		float(results["none"]["motor_temp_c"]) < float(results["printed_metal"]["motor_temp_c"]),
		"printed_metal runs slightly warmer than none"
	)
	t.assert_true(
		float(results["printed_metal"]["motor_temp_c"]) < float(results["printed_polymer"]["motor_temp_c"]),
		"printed_polymer traps slightly more heat than printed_metal"
	)

	# Verify actual travel distance reflects speed_mult during step_hours
	var f_none := RobotFleetSim.new()
	var f_metal := RobotFleetSim.new()
	f_metal.fabricate_covering("printed_metal")
	f_metal.set_robot_covering("atlas-01", "printed_metal")
	f_none.assign_task("atlas-01", "dock_workshop", "robot_workshop")
	f_metal.assign_task("atlas-01", "dock_workshop", "robot_workshop")
	f_none.step_hours(0.001, 1.0, null, null, null, 0.001)
	f_metal.step_hours(0.001, 1.0, null, null, null, 0.001)
	var dist_none := (f_none.robots["atlas-01"]["position"] as Vector3).distance_to(RobotFleetSim.ZONE_WAYPOINTS["central_atrium"])
	var dist_metal := (f_metal.robots["atlas-01"]["position"] as Vector3).distance_to(RobotFleetSim.ZONE_WAYPOINTS["central_atrium"])
	t.assert_true(dist_metal < dist_none - 0.1, "printed_metal travels shorter distance in same dt_h (%.3f < %.3f)" % [dist_metal, dist_none])


func _test_bioprinting_anthro_vascular_skin_nominal_and_unsafe(t: TestHarness) -> void:
	# 1. Nominal anthro_vascular_skin batch automatically credits RobotFleetSim on SettlementSim.step_hours
	var sim := SettlementSim.new()
	t.assert_eq(BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN, "anthro_vascular_skin", "BIOPRINT_CONSTRUCT_ANTHRO_SKIN constant matches")
	var start_res := sim.bio_labs.start_bioprint_batch(BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN)
	t.assert_true(bool(start_res.get("ok", false)), "anthro_vascular_skin batch started")
	t.assert_eq(int(sim.robots.covering_inventory["bioprinted_skin"]), 0, "bioprinted_skin inventory starts at 0")

	sim.step_hours(5.0)
	t.assert_eq(int(sim.bio_labs.bioprinting["completed_constructs"]), 1, "anthro_vascular_skin completed cleanly")
	t.assert_eq(int(sim.robots.covering_inventory["bioprinted_skin"]), 1, "SettlementSim credited 1 bioprinted_skin to fleet inventory")
	t.assert_eq(int(sim.robots.fabricated_coverings_total["bioprinted_skin"]), 1, "fabricated_coverings_total[bioprinted_skin] == 1")
	t.assert_eq(sim.robots.bioprinted_skin_batches.size(), 1, "1 skin batch recorded in bioprinted_skin_batches")

	var batch: Dictionary = sim.robots.bioprinted_skin_batches[0]
	var vp := float(batch.get("vascular_perfusion_pct", 0.0))
	var cv := float(batch.get("cell_viability_pct", 0.0))
	var hf := float(batch.get("hair_follicle_density_per_cm2", 0.0))
	t.assert_true(vp >= 55.0 and vp <= 99.0, "vascular_perfusion_pct in [55, 99] (got %.2f)" % vp)
	t.assert_true(cv >= 60.0 and cv <= 100.0, "cell_viability_pct in [60, 100] (got %.2f)" % cv)
	t.assert_true(hf >= 50.0 and hf <= 150.0, "hair_follicle_density_per_cm2 in [50, 150] (got %.2f)" % hf)

	# Equip bioprinted_skin on atlas-01 and verify skin_metrics & covering_opacity controls
	var eq_skin := sim.robots.set_robot_covering("atlas-01", "bioprinted_skin")
	t.assert_true(bool(eq_skin.get("ok", false)), "atlas-01 equips bioprinted_skin")
	t.assert_eq(sim.robots.get_robot_covering("atlas-01"), "bioprinted_skin", "atlas-01 covering == bioprinted_skin")
	t.assert_eq(int(sim.robots.covering_inventory["bioprinted_skin"]), 0, "equipping bioprinted_skin consumed 1 stock")
	var sm: Dictionary = sim.robots.robots["atlas-01"].get("skin_metrics", {})
	t.assert_near(float(sm.get("vascular_perfusion_pct", 0.0)), vp, 1e-4, "atlas-01 skin_metrics.vascular_perfusion_pct matches batch")
	t.assert_near(float(sm.get("cell_viability_pct", 0.0)), cv, 1e-4, "atlas-01 skin_metrics.cell_viability_pct matches batch")
	t.assert_near(float(sm.get("hair_follicle_density_per_cm2", 0.0)), hf, 1e-4, "atlas-01 skin_metrics.hair_follicle_density_per_cm2 matches batch")

	# covering_opacity clamping & NaN/INF rejection
	var op_ok := sim.set_robot_covering_opacity("atlas-01", 0.35)
	t.assert_true(bool(op_ok.get("ok", false)), "set_robot_covering_opacity(0.35) succeeds")
	t.assert_near(sim.robots.get_robot_covering_opacity("atlas-01"), 0.35, 1e-4, "opacity set to 0.35")
	t.assert_near(float(sim.set_robot_covering_opacity("atlas-01", -0.5).get("covering_opacity", -1.0)), 0.0, 1e-4, "negative opacity clamped to 0.0")
	t.assert_near(float(sim.set_robot_covering_opacity("atlas-01", 2.5).get("covering_opacity", -1.0)), 1.0, 1e-4, "excess opacity clamped to 1.0")
	t.assert_true(bool(sim.set_robot_covering_opacity("atlas-01", 0.42).get("ok", false)), "restore opacity 0.42")
	t.assert_false(bool(sim.set_robot_covering_opacity("atlas-01", NAN).get("ok", true)), "NaN opacity rejected")
	t.assert_false(bool(sim.set_robot_covering_opacity("atlas-01", INF).get("ok", true)), "INF opacity rejected")
	t.assert_false(bool(sim.set_robot_covering_opacity("atlas-01", -INF).get("ok", true)), "-INF opacity rejected")
	t.assert_near(sim.robots.get_robot_covering_opacity("atlas-01"), 0.42, 1e-4, "opacity unchanged after NaN/INF rejections")
	t.assert_false(bool(sim.set_robot_covering_opacity("ghost-99", 0.5).get("ok", true)), "unknown robot opacity rejected")

	# 2. Unsafe overheated/unsterile anthro_vascular_skin batch (zero lockouts!) collapses viability and grants 0 skin
	var unsafe_sim := SettlementSim.new()
	unsafe_sim.bio_labs.set_bioprint_controls(380.0, 92.0, 190.0, false)
	t.assert_near(float(unsafe_sim.bio_labs.bioprinting["printhead_temp_c"]), 92.0, 1e-4, "unsafe 92 C stored verbatim (zero lockout)")
	t.assert_true(bool(unsafe_sim.bio_labs.start_bioprint_batch(BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN).get("ok", false)), "unsafe skin batch starts without lockout")
	unsafe_sim.step_hours(5.0)
	t.assert_true(unsafe_sim.hazards.has_hazard("bioprint_viability_collapse"), "unsafe skin batch raises bioprint_viability_collapse hazard")
	t.assert_eq(int(unsafe_sim.bio_labs.bioprinting["failed_constructs"]), 1, "unsafe skin batch counted as failed")
	t.assert_eq(int(unsafe_sim.robots.covering_inventory["bioprinted_skin"]), 0, "unsafe skin batch grants 0 bioprinted_skin")
	t.assert_eq(int(unsafe_sim.robots.fabricated_coverings_total["bioprinted_skin"]), 0, "unsafe skin batch fabricated total remains 0")

	# 3. Borderline unsterile hood quality-gate check (viability >= 50% but sterility < 50% at 100% progress)
	var unsterile_sim := SettlementSim.new()
	unsterile_sim.bio_labs.bioprinting["sterile_hood_on"] = false
	unsterile_sim.bio_labs.bioprinting["sterility_pct"] = 40.0
	unsterile_sim.bio_labs.bioprinting["cell_viability_pct"] = 85.0
	unsterile_sim.bio_labs.start_bioprint_batch(BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN)
	unsterile_sim.bio_labs.bioprinting["progress_pct"] = 96.0
	unsterile_sim.step_hours(0.25)
	t.assert_eq(int(unsterile_sim.bio_labs.bioprinting["failed_constructs"]), 1, "unsterile quality gate fails anthro_vascular_skin batch")
	t.assert_eq(int(unsterile_sim.robots.covering_inventory["bioprinted_skin"]), 0, "unsterile skin batch grants 0 bioprinted_skin")
	t.assert_true(unsterile_sim.hazards.has_hazard("bioprint_viability_collapse"), "unsterile quality gate raises bioprint_viability_collapse hazard")
	# Subsequent 0.25 h substep while still unsterile must NOT auto-clear the collapse hazard before sterilization
	unsterile_sim.step_hours(0.25)
	t.assert_true(unsterile_sim.hazards.has_hazard("bioprint_viability_collapse"), "bioprint_viability_collapse persists while sterility < 50% until sterilized")
	unsterile_sim.bio_labs.sterilize_bioprinter(unsterile_sim.hazards)
	t.assert_false(unsterile_sim.hazards.has_hazard("bioprint_viability_collapse"), "sterilize_bioprinter clears bioprint_viability_collapse")


func _test_multi_humanoid_fleet_fabrication_decommission_and_stepping(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 5000.0
	sim.power_water.battery_soc_kwh = 120.0

	# Invalid archetype / role_focus rejected without deducting cash or battery
	var bad_arch := sim.fabricate_humanoid("BadBot", "mech_titan", "general")
	t.assert_false(bool(bad_arch.get("ok", true)), "invalid archetype rejected")
	t.assert_eq(str(bad_arch.get("reason", "")), "invalid_archetype", "reason == invalid_archetype")
	t.assert_near(sim.economy.cash_usd, 5000.0, 1e-4, "cash unchanged on invalid_archetype")

	var bad_role := sim.fabricate_humanoid("BadRole", "standard_anthro", "space_pirate")
	t.assert_false(bool(bad_role.get("ok", true)), "invalid role_focus rejected")
	t.assert_eq(str(bad_role.get("reason", "")), "invalid_role_focus", "reason == invalid_role_focus")
	t.assert_near(sim.power_water.battery_soc_kwh, 120.0, 1e-4, "battery unchanged on invalid_role_focus")

	# Atomic short-funds and short-battery checks
	sim.economy.cash_usd = 400.0
	var broke := sim.fabricate_humanoid("NoCash", "standard_anthro", "general")
	t.assert_false(bool(broke.get("ok", true)), "insufficient cash rejects humanoid fabrication")
	t.assert_eq(str(broke.get("reason", "")), "insufficient_funds", "reason == insufficient_funds")
	t.assert_near(sim.economy.cash_usd, 400.0, 1e-4, "cash unchanged on insufficient_funds")
	t.assert_near(sim.power_water.battery_soc_kwh, 120.0, 1e-4, "battery unchanged on insufficient_funds")

	sim.economy.cash_usd = 5000.0
	sim.power_water.battery_soc_kwh = 5.0
	var low_batt := sim.fabricate_humanoid("NoBatt", "standard_anthro", "general")
	t.assert_false(bool(low_batt.get("ok", true)), "insufficient battery rejects humanoid fabrication")
	t.assert_eq(str(low_batt.get("reason", "")), "insufficient_battery", "reason == insufficient_battery")
	t.assert_near(sim.economy.cash_usd, 5000.0, 1e-4, "cash unchanged on insufficient_battery")
	t.assert_near(sim.power_water.battery_soc_kwh, 5.0, 1e-4, "battery unchanged on insufficient_battery")

	# Fabricate 4 humanoids: anthro-03..06
	sim.economy.cash_usd = 5000.0
	sim.power_water.battery_soc_kwh = 120.0
	var specs := [
		["", "standard_anthro", "maintenance", "anthro-03", "Anthro-03"],
		["BioAssist-04", "compact_lab", "bioprinting_assist", "anthro-04", "BioAssist-04"],
		["HeavyUnitWithAnExtraLongDisplayNameOver24Chars", "heavy_utility", "drone_fabrication", "anthro-05", "HeavyUnitWithAnExtraLong"],
		["   " + char(8212) + "   ", "standard_anthro", "motor_lab_subject", "anthro-06", "Anthro-06"],
	]
	var seen_x: Array[float] = []
	for i in range(specs.size()):
		var sp: Array = specs[i]
		var cash_before := sim.economy.cash_usd
		var batt_before := sim.power_water.battery_soc_kwh
		var res := sim.fabricate_humanoid(str(sp[0]), str(sp[1]), str(sp[2]))
		t.assert_true(bool(res.get("ok", false)), "fabricate slot %d succeeds" % i)
		var rid := str(res.get("robot_id", ""))
		t.assert_eq(rid, str(sp[3]), "allocated slot id == " + str(sp[3]))
		t.assert_near(sim.economy.cash_usd, cash_before - 650.0, 1e-4, "deducted $650 for " + rid)
		t.assert_near(sim.power_water.battery_soc_kwh, batt_before - 12.0, 1e-4, "deducted 12 kWh for " + rid)
		var rob: Dictionary = sim.robots.robots[rid]
		t.assert_eq(str(rob["name"]), str(sp[4]), "sanitized display name for " + rid)
		t.assert_eq(str(rob["covering"]), "none", rid + " defaults to uncovered none")
		t.assert_true(bool(rob["fabricated"]), rid + " fabricated == true")
		t.assert_eq(str(rob["zone"]), "robot_workshop", rid + " spawns in robot_workshop")
		t.assert_eq(str(rob["archetype"]), str(sp[1]), rid + " archetype preserved")
		t.assert_eq(str(rob["role_focus"]), str(sp[2]), rid + " role_focus preserved")
		var pos: Vector3 = rob["position"]
		var x_off := pos.x - RobotFleetSim.ZONE_WAYPOINTS["robot_workshop"].x
		t.assert_true(x_off >= -1.21 and x_off <= 1.21, rid + " workshop X offset within [-1.2, 1.2]")
		for prev_x in seen_x:
			t.assert_true(absf(pos.x - prev_x) > 0.25, rid + " does not overlap prior fabricated spawn X")
		seen_x.append(pos.x)

	# Verify archetype starter parts applied (heavy_utility gets 2400Wh battery + heavy actuator)
	t.assert_near(float(sim.robots.robots["anthro-05"]["max_battery_wh"]), 3000.0, 1e-3, "heavy_utility starts with 3000 Wh pack")
	t.assert_eq(str(sim.robots.robots["anthro-04"]["installed_parts"]["arm"]), "arm_precision_micro", "compact_lab starts with arm_precision_micro")

	# 7th robot refused with fleet_cap_reached and zero deductions
	var cap_cash := sim.economy.cash_usd
	var cap_batt := sim.power_water.battery_soc_kwh
	var seventh := sim.fabricate_humanoid("TooMany", "standard_anthro", "general")
	t.assert_false(bool(seventh.get("ok", true)), "7th robot refused")
	t.assert_eq(str(seventh.get("reason", "")), "fleet_cap_reached", "7th robot reason == fleet_cap_reached")
	t.assert_near(sim.economy.cash_usd, cap_cash, 1e-4, "cash unchanged on fleet_cap_reached")
	t.assert_near(sim.power_water.battery_soc_kwh, cap_batt, 1e-4, "battery unchanged on fleet_cap_reached")

	# Core robots protected from decommission; unknown robot rejected
	t.assert_eq(str(sim.decommission_humanoid("atlas-01").get("reason", "")), "core_robot_protected", "atlas-01 protected")
	t.assert_eq(str(sim.decommission_humanoid("pocketpal-02").get("reason", "")), "core_robot_protected", "pocketpal-02 protected")
	t.assert_eq(str(sim.decommission_humanoid("ghost-99").get("reason", "")), "unknown_robot", "unknown robot decommission rejected")

	# Equip polymer covering on anthro-03, decommission anthro-03 -> covering returned & slot reused
	t.assert_true(bool(sim.fabricate_covering("printed_polymer").get("ok", false)), "fabricate polymer for anthro-03")
	t.assert_true(bool(sim.robots.set_robot_covering("anthro-03", "printed_polymer").get("ok", false)), "equip polymer on anthro-03")
	t.assert_eq(int(sim.robots.covering_inventory["printed_polymer"]), 0, "polymer inventory == 0 while equipped")
	sim.hazards.raise_hazard("robot_overheat_anthro-03", "amber", "robot_workshop", "Test heat", 1.0)
	var dec_res := sim.decommission_humanoid("anthro-03")
	t.assert_true(bool(dec_res.get("ok", false)), "decommission anthro-03 succeeds")
	t.assert_eq(str(dec_res.get("returned_covering", "")), "printed_polymer", "returned_covering == printed_polymer")
	t.assert_eq(int(sim.robots.covering_inventory["printed_polymer"]), 1, "polymer returned to inventory on decommission")
	t.assert_false(sim.robots.robots.has("anthro-03"), "anthro-03 removed from robots")
	t.assert_false(sim.hazards.has_hazard("robot_overheat_anthro-03"), "decommission cleared robot-specific hazard")

	# Subsequent fabrication reuses lowest unused slot anthro-03
	var reuse := sim.fabricate_humanoid("Anthro-03 Reborn", "standard_anthro", "maintenance")
	t.assert_true(bool(reuse.get("ok", false)), "re-fabrication after decommission succeeds")
	t.assert_eq(str(reuse.get("robot_id", "")), "anthro-03", "lowest unused slot anthro-03 reused")

	var summary := sim.robots.get_fleet_summary()
	t.assert_eq(int(summary.get("count", 0)), 6, "fleet summary count == 6")
	t.assert_eq(int(summary.get("max_fleet", 0)), 6, "fleet summary max_fleet == 6")
	t.assert_eq((summary.get("robot_ids", []) as Array).size(), 6, "fleet summary lists all 6 robot_ids")

	# Step all 6 robots simultaneously on distinct tasks and confirm finite state & subsystem outputs
	sim.robots.set_robot_zone("atlas-01", "utility_core")
	sim.robots.assign_task("atlas-01", "maintenance", "utility_core")
	sim.robots.set_robot_zone("pocketpal-02", "grow_room")
	sim.robots.assign_task("pocketpal-02", "grow_room_tending", "grow_room")
	sim.robots.set_robot_zone("anthro-03", "bioprinting_lab")
	sim.robots.assign_task("anthro-03", "bioprinting_assist", "bioprinting_lab")
	sim.robots.set_robot_zone("anthro-04", "drone_lab")
	sim.robots.assign_task("anthro-04", "drone_fabrication", "drone_lab")
	sim.robots.set_robot_zone("anthro-05", "kitchen")
	sim.robots.assign_task("anthro-05", "kitchen_prep", "kitchen")
	sim.robots.set_robot_zone("anthro-06", "grow_room")
	sim.robots.assign_task("anthro-06", "cleaning", "grow_room")

	var step_sum := sim.step_hours(1.0)
	var rob_res: Dictionary = step_sum.get("robots", {})
	t.assert_gt(float(rob_res.get("maintenance_work_h", 0.0)), 0.0, "6-robot step produced maintenance_work_h")
	t.assert_gt(float(rob_res.get("research_rate_bonus", 0.0)), 0.0, "6-robot step produced bioprinting_assist research_rate_bonus")
	t.assert_gt(float(rob_res.get("drone_tending_boost", 0.0)), 0.0, "6-robot step produced drone_fabrication drone_tending_boost")
	t.assert_gt(float(rob_res.get("kitchen_work_h", 0.0)), 0.0, "6-robot step produced kitchen_work_h")
	t.assert_gt(float(rob_res.get("cleaning_work_h", 0.0)), 0.0, "6-robot step produced cleaning_work_h")
	for rid in sim.robots.get_robot_ids():
		var r: Dictionary = sim.robots.robots[rid]
		t.assert_true(is_finite(float(r["battery_wh"])), rid + " battery_wh finite")
		t.assert_true(is_finite(float(r["motor_temp_c"])), rid + " motor_temp_c finite")
		t.assert_true(is_finite(float(r["wear_pct"])), rid + " wear_pct finite")

	# RecreationAndAnimalsSim.record_goal recognizes fabricated humanoids anthro-03..06
	var r_score0 := int(sim.recreation.sports.get("robot_score", 0))
	sim.recreation.record_goal("anthro-03")
	sim.recreation.record_goal("anthro-06")
	t.assert_eq(int(sim.recreation.sports.get("robot_score", 0)), r_score0 + 2, "record_goal recognizes anthro-03 and anthro-06 as robot scorers")


func _test_save_v6_roundtrip_migrations_and_atomic_rollback(t: TestHarness) -> void:
	t.assert_eq(SettlementSim.SAVE_SCHEMA, "living-settlement-sim/save/7", "SAVE_SCHEMA == living-settlement-sim/save/7")

	# 1. Build rich 6-robot save/6 state with all 3 fabricable coverings, skin metrics, and custom opacity
	var src := SettlementSim.new()
	src.economy.cash_usd = 10000.0
	src.power_water.battery_soc_kwh = 130.0
	t.assert_true(bool(src.fabricate_humanoid("Maint-03", "standard_anthro", "maintenance").get("ok", false)), "fab anthro-03")
	t.assert_true(bool(src.fabricate_humanoid("Bio-04", "compact_lab", "bioprinting_assist").get("ok", false)), "fab anthro-04")
	t.assert_true(bool(src.fabricate_humanoid("Heavy-05", "heavy_utility", "drone_fabrication").get("ok", false)), "fab anthro-05")
	t.assert_true(bool(src.fabricate_humanoid("Motor-06", "standard_anthro", "motor_lab_subject").get("ok", false)), "fab anthro-06")

	t.assert_true(bool(src.fabricate_covering("printed_polymer").get("ok", false)), "fab polymer #1")
	t.assert_true(bool(src.fabricate_covering("printed_polymer").get("ok", false)), "fab polymer #2")
	t.assert_true(bool(src.fabricate_covering("printed_metal").get("ok", false)), "fab metal #1")
	src.bio_labs.start_bioprint_batch(BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN)
	src.step_hours(5.0)
	t.assert_eq(int(src.robots.covering_inventory["bioprinted_skin"]), 1, "grown 1 bioprinted_skin")

	t.assert_true(bool(src.robots.set_robot_covering("atlas-01", "bioprinted_skin").get("ok", false)), "atlas wears bioprinted_skin")
	t.assert_true(bool(src.set_robot_covering_opacity("atlas-01", 0.32).get("ok", false)), "atlas opacity == 0.32")
	t.assert_true(bool(src.robots.set_robot_covering("anthro-03", "printed_polymer").get("ok", false)), "anthro-03 wears printed_polymer")
	t.assert_true(bool(src.robots.set_robot_covering("anthro-05", "printed_metal").get("ok", false)), "anthro-05 wears printed_metal")

	var raw_v6 := src.serialize_save_json()
	var parsed_v6: Dictionary = JSON.parse_string(raw_v6)
	t.assert_eq(str(parsed_v6.get("schema", "")), SettlementSim.SAVE_SCHEMA, "exported save uses " + SettlementSim.SAVE_SCHEMA)

	var dst := SettlementSim.new()
	var load_v6 := dst.load_save_json(raw_v6)
	t.assert_true(bool(load_v6.get("ok", false)), "save/6 loads cleanly: " + str(load_v6.get("error", "")))
	t.assert_eq(dst.robots.robots.size(), 6, "save/6 restored all 6 robots")
	t.assert_eq(dst.robots.get_robot_covering("atlas-01"), "bioprinted_skin", "save/6 restored atlas-01 bioprinted_skin")
	t.assert_near(dst.robots.get_robot_covering_opacity("atlas-01"), 0.32, 1e-4, "save/6 restored atlas-01 opacity == 0.32")
	t.assert_eq(dst.robots.get_robot_covering("anthro-03"), "printed_polymer", "save/6 restored anthro-03 printed_polymer")
	t.assert_eq(dst.robots.get_robot_covering("anthro-05"), "printed_metal", "save/6 restored anthro-05 printed_metal")
	t.assert_eq(int(dst.robots.covering_inventory["printed_polymer"]), 1, "save/6 restored 1 spare polymer")
	t.assert_eq(int(dst.robots.fabricated_coverings_total["printed_polymer"]), 2, "save/6 restored fabricated_total[printed_polymer] == 2")
	t.assert_eq(dst.robots.bioprinted_skin_batches.size(), 1, "save/6 restored bioprinted_skin_batches")
	t.assert_true(not (dst.robots.robots["atlas-01"]["skin_metrics"] as Dictionary).is_empty(), "save/6 restored atlas-01 skin_metrics")
	t.assert_eq(dst.serialize_save_json(), raw_v6, "save/6 round-trip is byte-for-byte deterministic")

	# 2. Genuine save/1, save/2, save/3, save/4, AND save/5 -> save/6 migrations (stripping ALL M8 fields!)
	var base := SettlementSim.new()
	base.economy.cash_usd = 4321.5
	base.robots.set_robot_covering("atlas-01", "legacy_printed_shell")
	var base_v6: Dictionary = JSON.parse_string(base.serialize_save_json())

	var legacy_robots_v5: Dictionary = (base_v6["robots"] as Dictionary).duplicate(true)
	legacy_robots_v5.erase("covering_inventory")
	legacy_robots_v5.erase("fabricated_coverings_total")
	legacy_robots_v5.erase("bioprinted_skin_batches")
	legacy_robots_v5.erase("fabricated_coverings_history")
	legacy_robots_v5.erase("experiment_runs")
	legacy_robots_v5.erase("next_experiment_seq")
	for rid in (legacy_robots_v5["robots"] as Dictionary).keys():
		var rd: Dictionary = legacy_robots_v5["robots"][rid]
		rd.erase("covering_opacity")
		rd.erase("archetype")
		rd.erase("role_focus")
		rd.erase("fabricated")
		rd.erase("skin_metrics")
		rd.erase("assigned_task")
		rd.erase("auto_assign")
		rd.erase("task_progress")
		rd.erase("iris_pigment")
		rd.erase("hair_pigment")
		rd.erase("thermal_throttle")

	var legacy_robots_v1_v4: Dictionary = legacy_robots_v5.duplicate(true)
	for rid in (legacy_robots_v1_v4["robots"] as Dictionary).keys():
		(legacy_robots_v1_v4["robots"][rid] as Dictionary).erase("covering")

	# Build genuine v1, v2, v3, v4, v5 dicts
	var v1_dict := {"schema": "living-settlement-sim/save/1"}
	for s1 in SettlementSim.REQUIRED_SAVE_SECTIONS:
		v1_dict[s1] = (base_v6[s1] as Dictionary).duplicate(true)
	v1_dict["robots"] = legacy_robots_v1_v4.duplicate(true)

	var v2_dict := v1_dict.duplicate(true)
	v2_dict["schema"] = "living-settlement-sim/save/2"
	for s2 in SettlementSim.REQUIRED_SAVE_V2_SECTIONS:
		v2_dict[s2] = (base_v6[s2] as Dictionary).duplicate(true)
	(v2_dict["voice_settings"] as Dictionary).erase("llm_model")

	var v3_dict := v2_dict.duplicate(true)
	v3_dict["schema"] = "living-settlement-sim/save/3"
	v3_dict["soft_contact"] = (base_v6["soft_contact"] as Dictionary).duplicate(true)
	v3_dict["visual_asset_tier"] = "tier1"

	var v4_dict := v3_dict.duplicate(true)
	v4_dict["schema"] = "living-settlement-sim/save/4"
	v4_dict["biome_id"] = "earth_underground_fl"
	v4_dict["offworld_eclss"] = (base_v6["offworld_eclss"] as Dictionary).duplicate(true)
	(v4_dict["voice_settings"] as Dictionary)["llm_model"] = "local-instruct"

	var v5_dict := v4_dict.duplicate(true)
	v5_dict["schema"] = "living-settlement-sim/save/5"
	v5_dict["robots"] = legacy_robots_v5.duplicate(true)

	var migrations := [
		["save/1", v1_dict, "none"],
		["save/2", v2_dict, "none"],
		["save/3", v3_dict, "none"],
		["save/4", v4_dict, "none"],
		["save/5", v5_dict, "legacy_printed_shell"],
	]
	for m in migrations:
		# Start from a dirty 6-robot M8 sim to verify clean reset on migration!
		var dirty := SettlementSim.new()
		dirty.load_save_json(raw_v6)
		t.assert_eq(dirty.robots.robots.size(), 6, "dirty sim starts with 6 robots before " + str(m[0]))
		var m_res := dirty.load_save_json(JSON.stringify(m[1]))
		t.assert_true(bool(m_res.get("ok", false)), str(m[0]) + " migrates cleanly to save/6: " + str(m_res.get("error", "")))
		t.assert_eq(dirty.robots.robots.size(), 2, str(m[0]) + " resets fleet to 2 saved robots")
		t.assert_eq(dirty.robots.get_robot_covering("atlas-01"), str(m[2]), str(m[0]) + " sets atlas-01 covering == " + str(m[2]))
		t.assert_eq(int(dirty.robots.covering_inventory["printed_polymer"]), 0, str(m[0]) + " resets polymer inventory to 0")
		t.assert_eq(int(dirty.robots.fabricated_coverings_total["bioprinted_skin"]), 0, str(m[0]) + " resets fabricated_total to 0")
		t.assert_near(dirty.robots.get_robot_covering_opacity("atlas-01"), 0.65, 1e-4, str(m[0]) + " defaults covering_opacity to 0.65")
		t.assert_near(dirty.economy.cash_usd, 4321.5, 1e-4, str(m[0]) + " preserves cash_usd")

	# 3. Atomic rollback on corrupt or unfabricated-covering save payloads
	var pre_snapshot := dst.serialize_save_json()
	var bad_cases: Array[Dictionary] = []

	# 3a. Unfabricated covering equipped (fabricated_coverings_total == 0)
	var b_unfab: Dictionary = JSON.parse_string(raw_v6)
	(b_unfab["robots"] as Dictionary)["fabricated_coverings_total"]["bioprinted_skin"] = 0
	bad_cases.append({"name": "unfabricated_equipped_skin", "payload": b_unfab})

	# 3b. Forged inventory exceeding fabricated_coverings_total
	var b_forged_inv: Dictionary = JSON.parse_string(raw_v6)
	(b_forged_inv["robots"] as Dictionary)["covering_inventory"]["printed_metal"] = 5
	bad_cases.append({"name": "forged_covering_inventory", "payload": b_forged_inv})

	# 3c. Fleet exceeding MAX_ROBOT_FLEET (7 robots)
	var b_overcap: Dictionary = JSON.parse_string(raw_v6)
	var r7: Dictionary = ((b_overcap["robots"] as Dictionary)["robots"]["anthro-06"] as Dictionary).duplicate(true)
	r7["id"] = "anthro-07"
	(b_overcap["robots"] as Dictionary)["robots"]["anthro-07"] = r7
	bad_cases.append({"name": "fleet_over_cap_7", "payload": b_overcap})

	# 3d. Core robot deleted
	var b_no_core: Dictionary = JSON.parse_string(raw_v6)
	(b_no_core["robots"] as Dictionary)["robots"].erase("pocketpal-02")
	bad_cases.append({"name": "missing_core_robot", "payload": b_no_core})

	# 3e. Core robot marked fabricated = true
	var b_core_fab: Dictionary = JSON.parse_string(raw_v6)
	((b_core_fab["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["fabricated"] = true
	bad_cases.append({"name": "core_robot_fabricated_true", "payload": b_core_fab})

	# 3f. Out-of-range covering_opacity
	var b_bad_op: Dictionary = JSON.parse_string(raw_v6)
	((b_bad_op["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["covering_opacity"] = 1.8
	bad_cases.append({"name": "covering_opacity_out_of_range", "payload": b_bad_op})

	# 3g. Invalid archetype
	var b_bad_arch: Dictionary = JSON.parse_string(raw_v6)
	((b_bad_arch["robots"] as Dictionary)["robots"]["anthro-03"] as Dictionary)["archetype"] = "giant_mecha"
	bad_cases.append({"name": "invalid_archetype", "payload": b_bad_arch})

	# 3h. Missing covering_inventory in save/6
	var b_no_inv: Dictionary = JSON.parse_string(raw_v6)
	(b_no_inv["robots"] as Dictionary).erase("covering_inventory")
	bad_cases.append({"name": "save6_missing_covering_inventory", "payload": b_no_inv})

	# 3i. Unfabricated printed_polymer smuggled into save/5 (without fabricated_coverings_total)
	var b_v5_smuggle: Dictionary = v5_dict.duplicate(true)
	((b_v5_smuggle["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["covering"] = "printed_polymer"
	bad_cases.append({"name": "save5_smuggled_printed_polymer", "payload": b_v5_smuggle})

	# 3j. Fabricable printed_polymer smuggled into save/5 WITH injected save/6 fabricated_coverings_total
	var b_v5_smuggle_inj: Dictionary = v5_dict.duplicate(true)
	((b_v5_smuggle_inj["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["covering"] = "printed_polymer"
	(b_v5_smuggle_inj["robots"] as Dictionary)["fabricated_coverings_total"] = {
		"printed_polymer": 1,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	(b_v5_smuggle_inj["robots"] as Dictionary)["covering_inventory"] = {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	bad_cases.append({"name": "save5_smuggled_with_injected_totals", "payload": b_v5_smuggle_inj})

	# 3k. Fabricated humanoid slot anthro-03 marked fabricated = false
	var b_fab_false: Dictionary = JSON.parse_string(raw_v6)
	((b_fab_false["robots"] as Dictionary)["robots"]["anthro-03"] as Dictionary)["fabricated"] = false
	bad_cases.append({"name": "fabricated_slot_marked_false", "payload": b_fab_false})

	# 3l. Negative covering_inventory and negative fabricated_coverings_total
	var b_neg_inv: Dictionary = JSON.parse_string(raw_v6)
	(b_neg_inv["robots"] as Dictionary)["covering_inventory"]["printed_polymer"] = -1
	bad_cases.append({"name": "negative_covering_inventory", "payload": b_neg_inv})

	var b_neg_tot: Dictionary = JSON.parse_string(raw_v6)
	(b_neg_tot["robots"] as Dictionary)["fabricated_coverings_total"]["printed_metal"] = -1
	bad_cases.append({"name": "negative_fabricated_coverings_total", "payload": b_neg_tot})

	for bc in bad_cases:
		var cname := str(bc["name"])
		var rej := dst.load_save_json(JSON.stringify(bc["payload"]))
		t.assert_false(bool(rej.get("ok", true)), "corrupt save rejected: " + cname)
		t.assert_true(not str(rej.get("error", "")).is_empty(), "error message returned for " + cname)
		t.assert_eq(dst.serialize_save_json(), pre_snapshot, "atomic rollback preserved full state after " + cname)

	# 4. Direct load_save_dict() rollback tests for non-finite NAN/INF values (cannot be JSON-encoded)
	var dict_bad_cases: Array[Dictionary] = []

	var d_nan_op: Dictionary = JSON.parse_string(raw_v6)
	((d_nan_op["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["covering_opacity"] = NAN
	dict_bad_cases.append({"name": "dict_nan_covering_opacity", "payload": d_nan_op})

	var d_inf_op: Dictionary = JSON.parse_string(raw_v6)
	((d_inf_op["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["covering_opacity"] = INF
	dict_bad_cases.append({"name": "dict_inf_covering_opacity", "payload": d_inf_op})

	var d_nan_sm: Dictionary = JSON.parse_string(raw_v6)
	(((d_nan_sm["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["skin_metrics"] as Dictionary)["vascular_perfusion_pct"] = NAN
	dict_bad_cases.append({"name": "dict_nan_skin_metrics_perfusion", "payload": d_nan_sm})

	var d_inf_sm: Dictionary = JSON.parse_string(raw_v6)
	(((d_inf_sm["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["skin_metrics"] as Dictionary)["hair_follicle_density_per_cm2"] = INF
	dict_bad_cases.append({"name": "dict_inf_skin_metrics_hair", "payload": d_inf_sm})

	var d_neg_inv: Dictionary = JSON.parse_string(raw_v6)
	(d_neg_inv["robots"] as Dictionary)["covering_inventory"]["printed_polymer"] = -2
	dict_bad_cases.append({"name": "dict_negative_covering_inventory", "payload": d_neg_inv})

	var d_neg_tot: Dictionary = JSON.parse_string(raw_v6)
	(d_neg_tot["robots"] as Dictionary)["fabricated_coverings_total"]["bioprinted_skin"] = -1
	dict_bad_cases.append({"name": "dict_negative_fabricated_total", "payload": d_neg_tot})

	var d_fab_false: Dictionary = JSON.parse_string(raw_v6)
	((d_fab_false["robots"] as Dictionary)["robots"]["anthro-03"] as Dictionary)["fabricated"] = false
	dict_bad_cases.append({"name": "dict_anthro03_fabricated_false", "payload": d_fab_false})

	dict_bad_cases.append({"name": "dict_save5_smuggled_injected_totals", "payload": b_v5_smuggle_inj.duplicate(true)})

	for dbc in dict_bad_cases:
		var dname := str(dbc["name"])
		var drej := dst.load_save_dict(dbc["payload"])
		t.assert_false(bool(drej.get("ok", true)), "load_save_dict rejects: " + dname)
		t.assert_true(not str(drej.get("error", "")).is_empty(), "load_save_dict error returned for " + dname)
		t.assert_eq(dst.serialize_save_json(), pre_snapshot, "load_save_dict atomic rollback preserved state after " + dname)

	# Also verify RobotFleetSim.from_save_dict directly rejects anthro-03.fabricated == false
	var direct_fleet := RobotFleetSim.new()
	var fleet_bad_fab: Dictionary = (d_fab_false["robots"] as Dictionary).duplicate(true)
	t.assert_false(direct_fleet.from_save_dict(fleet_bad_fab), "RobotFleetSim.from_save_dict directly rejects anthro-03.fabricated == false")
