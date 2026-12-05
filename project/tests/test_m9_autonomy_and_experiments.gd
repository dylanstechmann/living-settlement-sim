extends RefCounted


func run(t: TestHarness) -> void:
	_test_autonomous_dispatch_hysteresis_and_manual_pin(t)
	_test_covering_specialization_and_live_settlement_bonuses(t)
	_test_humanoid_experiments_biomes_no_lockouts_cap_and_exports(t)
	_test_iris_and_hair_pigments_validation(t)
	_test_save_v7_roundtrip_migrations_and_fail_closed_rollback(t)
	_test_review_regressions_dual_step_hysteresis_dt_biomes_csv_and_direct_fleet_load(t)


func _test_autonomous_dispatch_hysteresis_and_manual_pin(t: TestHarness) -> void:
	t.assert_eq(RobotFleetSim.VALID_ASSIGNED_TASKS.size(), 8, "VALID_ASSIGNED_TASKS has 8 tasks")
	t.assert_eq(RobotFleetSim.VALID_IRIS_PIGMENTS.size(), 5, "VALID_IRIS_PIGMENTS has 5 pigments")
	t.assert_eq(RobotFleetSim.VALID_HAIR_PIGMENTS.size(), 5, "VALID_HAIR_PIGMENTS has 5 pigments")
	t.assert_eq(RobotFleetSim.VALID_EXPERIMENTS.size(), 4, "VALID_EXPERIMENTS has 4 experiments")
	t.assert_eq(RobotFleetSim.MAX_EXPERIMENT_RUNS, 64, "MAX_EXPERIMENT_RUNS == 64")
	t.assert_near(RobotFleetSim.AUTO_RECHARGE_ENTER_PCT, 25.0, 1e-4, "AUTO_RECHARGE_ENTER_PCT == 25.0")
	t.assert_near(RobotFleetSim.AUTO_RECHARGE_EXIT_PCT, 80.0, 1e-4, "AUTO_RECHARGE_EXIT_PCT == 80.0")

	var sim := SettlementSim.new()
	sim.economy.cash_usd = 10000.0
	sim.power_water.battery_soc_kwh = 135.0

	# Verify defaults on starter core robots (uncovered default preserved!)
	for rid in ["atlas-01", "pocketpal-02"]:
		var r: Dictionary = sim.robots.get_robot(rid)
		t.assert_eq(str(r.get("covering", "")), "none", rid + " default covering == none")
		t.assert_eq(str(r.get("assigned_task", "")), "idle", rid + " default assigned_task == idle")
		t.assert_true(bool(r.get("auto_assign", false)), rid + " default auto_assign == true")
		t.assert_near(float(r.get("task_progress", -1.0)), 0.0, 1e-5, rid + " default task_progress == 0.0")
		t.assert_eq(str(r.get("iris_pigment", "")), "cyan_sensor", rid + " default iris_pigment == cyan_sensor")
		t.assert_eq(str(r.get("hair_pigment", "")), "obsidian_black", rid + " default hair_pigment == obsidian_black")
		t.assert_false(bool(r.get("thermal_throttle", true)), rid + " default thermal_throttle == false")

	# Fabricate remaining 4 humanoids for a full 6-robot fleet covering every role_focus
	t.assert_true(bool(sim.fabricate_humanoid("Maint-03", "heavy_utility", "maintenance").get("ok", false)), "fab anthro-03")
	t.assert_true(bool(sim.fabricate_humanoid("Bio-04", "compact_lab", "bioprinting_assist").get("ok", false)), "fab anthro-04")
	t.assert_true(bool(sim.fabricate_humanoid("Fab-05", "standard_anthro", "drone_fabrication").get("ok", false)), "fab anthro-05")
	t.assert_true(bool(sim.fabricate_humanoid("Lab-06", "standard_anthro", "motor_lab_subject").get("ok", false)), "fab anthro-06")
	t.assert_true(bool(sim.robots.get_robot("anthro-03").get("auto_assign", false)), "fabricated humanoid defaults auto_assign == true")
	t.assert_eq(str(sim.robots.get_robot("anthro-03").get("covering", "")), "none", "fabricated humanoid defaults covering == none")

	var needs := {
		"crop_need": 0.60,
		"power_water_need": 0.60,
		"bioprint_active": true,
		"fab_active": true,
		"surface_need": 0.85,
		"biome_id": "earth_underground_fl",
		"storm_active": false,
	}
	var auto_res := sim.robots.step_autonomous_fleet(0.25, needs)
	t.assert_eq(str(sim.robots.get_robot("pocketpal-02")["assigned_task"]), "tend_crops", "grow_room_tending dispatches to tend_crops")
	t.assert_eq(str(sim.robots.get_robot("anthro-03")["assigned_task"]), "maintain_power_water", "maintenance dispatches to maintain_power_water")
	t.assert_eq(str(sim.robots.get_robot("anthro-04")["assigned_task"]), "assist_bioprinting", "bioprinting_assist dispatches to assist_bioprinting")
	t.assert_eq(str(sim.robots.get_robot("anthro-05")["assigned_task"]), "run_drone_fabrication", "drone_fabrication dispatches to run_drone_fabrication")
	t.assert_eq(str(sim.robots.get_robot("anthro-06")["assigned_task"]), "experiment_motor_lab", "motor_lab_subject dispatches to experiment_motor_lab")
	t.assert_eq(str(sim.robots.get_robot("atlas-01")["assigned_task"]), "patrol_surface_yard", "general dispatches to highest global need (surface_need=0.85)")

	t.assert_gt(float(auto_res.get("crop_health_bonus_per_h", 0.0)), 0.0, "crop_health_bonus_per_h > 0")
	t.assert_gt(float(auto_res.get("power_water_repair_per_h", 0.0)), 0.0, "power_water_repair_per_h > 0")
	t.assert_gt(float(auto_res.get("bioprint_speed_mult", 1.0)), 1.0, "bioprint_speed_mult > 1.0")
	t.assert_gt(float(auto_res.get("bioprint_sterility_bonus_per_h", 0.0)), 0.0, "bioprint_sterility_bonus_per_h > 0")
	t.assert_gt(float(auto_res.get("fab_speed_mult", 1.0)), 1.0, "fab_speed_mult > 1.0")
	t.assert_gt(float(auto_res.get("animal_care_bonus_per_h", 0.0)), 0.0, "animal_care_bonus_per_h > 0")

	var counts: Dictionary = auto_res.get("active_workers_by_task", {})
	var total_counted := 0
	for tk in RobotFleetSim.VALID_ASSIGNED_TASKS:
		total_counted += int(counts.get(tk, 0))
	t.assert_eq(total_counted, 6, "active_workers_by_task accounts for all 6 robots")

	for rid in sim.robots.get_robot_ids():
		var prog := float(sim.robots.get_robot(rid).get("task_progress", 0.0))
		t.assert_true(prog > 0.0 and prog < 1.0, rid + " task_progress advanced smoothly into (0, 1)")

	# When bioprinting finishes (bioprint_active -> false), anthro-04 automatically re-dispatches
	# And when power_water_need drops to 0.0, maintenance anthro-03 shifts to patrol_surface_yard
	var post_bio_needs := needs.duplicate(true)
	post_bio_needs["bioprint_active"] = false
	post_bio_needs["power_water_need"] = 0.0
	sim.robots.step_autonomous_fleet(0.25, post_bio_needs)
	t.assert_true(
		str(sim.robots.get_robot("anthro-04")["assigned_task"]) != "assist_bioprinting",
		"anthro-04 leaves assist_bioprinting once bioprint_active drops to false"
	)
	t.assert_eq(
		str(sim.robots.get_robot("anthro-03")["assigned_task"]),
		"patrol_surface_yard",
		"maintenance shifts to patrol_surface_yard when power_water_need == 0"
	)

	# Auto-recharge entry (< 25%) and hysteresis exit (>= 80%)
	var atlas: Dictionary = sim.robots.robots["atlas-01"]
	var max_bat := float(atlas["max_battery_wh"])
	atlas["battery_wh"] = max_bat * 0.20 # 20% < 25%
	sim.robots.step_autonomous_fleet(0.10, needs)
	var pct_after_1 := (float(atlas["battery_wh"]) / max_bat) * 100.0
	t.assert_eq(str(atlas["assigned_task"]), "recharge_dock", "battery < 25% enters recharge_dock")
	t.assert_true(pct_after_1 > 25.0 and pct_after_1 < 80.0, "0.10h charge lands in hysteresis band (25..80%)")

	# Still inside [25%, 80%) hysteresis band -> MUST stay on recharge_dock
	sim.robots.step_autonomous_fleet(0.15, needs)
	var pct_after_2 := (float(atlas["battery_wh"]) / max_bat) * 100.0
	t.assert_true(pct_after_2 < 80.0, "still below 80% exit threshold")
	t.assert_eq(str(atlas["assigned_task"]), "recharge_dock", "hysteresis holds recharge_dock until >= 80%")

	# Charge past 80% -> exits recharge_dock back to active settlement work
	sim.robots.step_autonomous_fleet(0.75, needs)
	var pct_after_3 := (float(atlas["battery_wh"]) / max_bat) * 100.0
	t.assert_true(pct_after_3 >= 80.0, "charged to >= 80% battery")
	t.assert_true(str(atlas["assigned_task"]) != "recharge_dock", "exited recharge_dock once battery >= 80%")

	# Manual pin with disable_auto = true emits state_mutated and prevents auto reassignment
	var signal_count := {"n": 0}
	sim.state_mutated.connect(func() -> void:
		signal_count["n"] = int(signal_count["n"]) + 1
	)
	var pin_res := sim.set_robot_task("atlas-01", "tend_crops", true)
	t.assert_true(bool(pin_res.get("ok", false)), "set_robot_task manual pin succeeds")
	t.assert_eq(str(pin_res.get("assigned_task", "")), "tend_crops", "assigned_task == tend_crops")
	t.assert_false(bool(pin_res.get("auto_assign", true)), "disable_auto=true clears auto_assign")
	t.assert_eq(int(signal_count["n"]), 1, "set_robot_task emitted state_mutated")

	atlas["battery_wh"] = max_bat * 0.15
	var zero_crop_needs := needs.duplicate(true)
	zero_crop_needs["crop_need"] = 0.0
	sim.robots.step_autonomous_fleet(0.10, zero_crop_needs)
	t.assert_eq(str(atlas["assigned_task"]), "tend_crops", "manual pin holds assigned_task despite low battery and 0 need")

	# Re-enabling auto_assign resumes autonomous recharge immediately
	var re_auto := sim.set_robot_auto_assign("atlas-01", true)
	t.assert_true(bool(re_auto.get("ok", false)), "set_robot_auto_assign(true) succeeds")
	t.assert_eq(int(signal_count["n"]), 2, "set_robot_auto_assign emitted state_mutated")
	sim.robots.step_autonomous_fleet(0.10, zero_crop_needs)
	t.assert_eq(str(atlas["assigned_task"]), "recharge_dock", "re-enabled auto_assign dispatches low-battery robot to recharge_dock")

	# Invalid inputs rejected cleanly without emitting state_mutated
	var bad_task := sim.set_robot_task("atlas-01", "orbit_jupiter", true)
	t.assert_false(bool(bad_task.get("ok", true)), "invalid task rejected")
	t.assert_eq(str(bad_task.get("reason", "")), "invalid_task", "reason == invalid_task")
	var bad_rob := sim.set_robot_task("ghost-99", "tend_crops", true)
	t.assert_false(bool(bad_rob.get("ok", true)), "unknown robot task rejected")
	var bad_auto := sim.set_robot_auto_assign("ghost-99", false)
	t.assert_false(bool(bad_auto.get("ok", true)), "unknown robot auto_assign rejected")
	t.assert_eq(int(signal_count["n"]), 2, "rejected calls did not emit state_mutated")


func _test_covering_specialization_and_live_settlement_bonuses(t: TestHarness) -> void:
	var fleet := RobotFleetSim.new()
	fleet.fabricate_covering("printed_metal")
	fleet.fabricate_covering("printed_polymer")
	fleet.grant_bioprinted_skin_construct({
		"vascular_perfusion_pct": 90.0,
		"cell_viability_pct": 94.0,
		"hair_follicle_density_per_cm2": 120.0,
	})

	# Uncovered "none": +10% telemetry fidelity, fastest thermal cooling (1.12x)
	var sp_none := fleet.get_covering_specialization("atlas-01")
	t.assert_near(float(sp_none["wear_mult"]), 1.0, 1e-4, "none wear_mult == 1.0")
	t.assert_near(float(sp_none["telemetry_bonus"]), 1.10, 1e-4, "none telemetry_bonus == 1.10")
	t.assert_near(float(sp_none["thermal_dissipation_mult"]), 1.12, 1e-4, "none thermal_dissipation_mult == 1.12")
	t.assert_near(float(sp_none["passive_heal_pct_per_h"]), 0.0, 1e-4, "none passive_heal == 0.0")

	# Legacy shell: balanced 1.0 baseline
	fleet.set_robot_covering("atlas-01", "legacy_printed_shell")
	var sp_leg := fleet.get_covering_specialization("atlas-01")
	t.assert_near(float(sp_leg["wear_mult"]), 1.0, 1e-4, "legacy_printed_shell wear_mult == 1.0")
	t.assert_near(float(sp_leg["telemetry_bonus"]), 1.0, 1e-4, "legacy_printed_shell telemetry_bonus == 1.0")
	t.assert_near(float(sp_leg["thermal_dissipation_mult"]), 1.0, 1e-4, "legacy_printed_shell thermal_dissipation_mult == 1.0")

	# Printed metal: -45% wear, heavy maintenance & fab bonuses
	fleet.set_robot_covering("atlas-01", "printed_metal")
	var sp_metal := fleet.get_covering_specialization("atlas-01")
	t.assert_near(float(sp_metal["wear_mult"]), 0.55, 1e-4, "printed_metal wear_mult == 0.55 (-45% wear)")
	t.assert_near(float(sp_metal["maintenance_bonus"]), 1.25, 1e-4, "printed_metal maintenance_bonus == 1.25")
	t.assert_near(float(sp_metal["fab_bonus"]), 1.15, 1e-4, "printed_metal fab_bonus == 1.15")
	t.assert_near(float(sp_metal["bio_bonus"]), 0.90, 1e-4, "printed_metal bio_bonus == 0.90")
	t.assert_near(float(sp_metal["telemetry_bonus"]), 0.95, 1e-4, "printed_metal telemetry_bonus == 0.95")
	t.assert_near(float(sp_metal["thermal_dissipation_mult"]), 0.92, 1e-4, "printed_metal thermal_dissipation_mult == 0.92")

	# Printed polymer: -25% wear, grow & fab bonuses
	fleet.set_robot_covering("atlas-01", "printed_polymer")
	var sp_poly := fleet.get_covering_specialization("atlas-01")
	t.assert_near(float(sp_poly["wear_mult"]), 0.75, 1e-4, "printed_polymer wear_mult == 0.75 (-25% wear)")
	t.assert_near(float(sp_poly["crop_bonus"]), 1.15, 1e-4, "printed_polymer crop_bonus == 1.15")
	t.assert_near(float(sp_poly["fab_bonus"]), 1.12, 1e-4, "printed_polymer fab_bonus == 1.12")
	t.assert_near(float(sp_poly["maintenance_bonus"]), 1.05, 1e-4, "printed_polymer maintenance_bonus == 1.05")

	# Bioprinted skin: bio/crop/animal bonuses + vascular perfusion passive wear healing
	fleet.set_robot_covering("atlas-01", "bioprinted_skin")
	var sp_skin := fleet.get_covering_specialization("atlas-01")
	t.assert_near(float(sp_skin["wear_mult"]), 0.88, 1e-4, "bioprinted_skin wear_mult == 0.88")
	t.assert_near(float(sp_skin["bio_bonus"]), 1.18, 1e-4, "bioprinted_skin bio_bonus == 1.18")
	t.assert_near(float(sp_skin["crop_bonus"]), 1.10, 1e-4, "bioprinted_skin crop_bonus == 1.10")
	t.assert_near(float(sp_skin["animal_bonus"]), 1.20, 1e-4, "bioprinted_skin animal_bonus == 1.20")
	t.assert_gt(float(sp_skin["passive_heal_pct_per_h"]), 1.0, "90% perfusion grants > 1.0 %/h passive wear healing")

	# Verify passive wear healing when resting or assisting bioprinting (perfusion >= 60%)
	fleet.robots["atlas-01"]["wear_pct"] = 20.0
	fleet.set_robot_task("atlas-01", "idle", true)
	fleet.step_autonomous_fleet(2.0, {})
	var wear_after_rest := float(fleet.robots["atlas-01"]["wear_pct"])
	t.assert_true(wear_after_rest < 18.0, "bioprinted_skin gently healed wear while resting (20%% -> %.2f%%)" % wear_after_rest)

	fleet.set_robot_task("atlas-01", "assist_bioprinting", true)
	fleet.step_autonomous_fleet(1.0, {"bioprint_active": true})
	var wear_after_bio := float(fleet.robots["atlas-01"]["wear_pct"])
	t.assert_true(wear_after_bio < wear_after_rest, "bioprinted_skin also gently heals wear during assist_bioprinting")

	# Below 60% perfusion -> passive healing drops to 0.0
	(fleet.robots["atlas-01"]["skin_metrics"] as Dictionary)["vascular_perfusion_pct"] = 55.0
	var sp_low_perf := fleet.get_covering_specialization("atlas-01")
	t.assert_near(float(sp_low_perf["passive_heal_pct_per_h"]), 0.0, 1e-5, "perfusion < 60% disables passive wear healing")
	fleet.set_robot_task("atlas-01", "idle", true)
	var wear_low_before := float(fleet.robots["atlas-01"]["wear_pct"])
	fleet.step_autonomous_fleet(2.0, {})
	t.assert_near(float(fleet.robots["atlas-01"]["wear_pct"]), wear_low_before, 1e-4, "wear does not passively heal when perfusion < 60%")

	# Verify live SettlementSim wiring: autonomous workers accelerate drone fab & bioprinting vs idle fleet
	var sim_auto := SettlementSim.new()
	var sim_idle := SettlementSim.new()
	for rid in sim_idle.robots.get_robot_ids():
		sim_idle.set_robot_task(rid, "idle", true)
	sim_auto.set_robot_task("atlas-01", "run_drone_fabrication", true)
	sim_auto.set_robot_task("pocketpal-02", "assist_bioprinting", true)

	sim_auto.drone_fab.queue_part("thrust_stand")
	sim_idle.drone_fab.queue_part("thrust_stand")
	sim_auto.bio_labs.start_bioprint_batch("vascular_scaffold")
	sim_idle.bio_labs.start_bioprint_batch("vascular_scaffold")
	sim_auto.bio_labs.bioprinting["sterility_pct"] = 80.0
	sim_idle.bio_labs.bioprinting["sterility_pct"] = 80.0

	var sum_auto := sim_auto.step_hours(1.0)
	sim_idle.step_hours(1.0)
	t.assert_true(sum_auto.has("autonomous_fleet"), "SettlementSim step summary includes autonomous_fleet")
	t.assert_gt(
		float(sim_auto.drone_fab.active_job.get("progress_pct", 0.0)),
		float(sim_idle.drone_fab.active_job.get("progress_pct", 0.0)) + 2.0,
		"autonomous run_drone_fabrication accelerates drone_fab progress"
	)
	t.assert_gt(
		float(sim_auto.bio_labs.bioprinting.get("progress_pct", 0.0)),
		float(sim_idle.bio_labs.bioprinting.get("progress_pct", 0.0)) + 2.0,
		"autonomous assist_bioprinting accelerates bioprinting progress"
	)
	t.assert_gt(
		float(sim_auto.bio_labs.bioprinting.get("sterility_pct", 0.0)),
		float(sim_idle.bio_labs.bioprinting.get("sterility_pct", 0.0)),
		"autonomous assist_bioprinting boosts hood-on sterility recovery"
	)


func _test_humanoid_experiments_biomes_no_lockouts_cap_and_exports(t: TestHarness) -> void:
	# 1. Locomotion benchmark across Earth (1.0g), Mars (0.38g), Lunar (0.17g) + uncovered telemetry bonus
	var sim_earth := SettlementSim.new()
	var sim_mars := SettlementSim.new()
	var sim_lunar := SettlementSim.new()
	sim_mars.set_biome_scenario("martian_lava_tube")
	sim_lunar.set_biome_scenario("lunar_south_pole")

	var exp_e := sim_earth.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
	var exp_m := sim_mars.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
	var exp_l := sim_lunar.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
	t.assert_true(bool(exp_e.get("ok", false)) and bool(exp_m.get("ok", false)) and bool(exp_l.get("ok", false)), "locomotion_benchmark runs across all 3 biomes")

	var me: Dictionary = (exp_e["run"] as Dictionary)["metrics"]
	var mm: Dictionary = (exp_m["run"] as Dictionary)["metrics"]
	var ml: Dictionary = (exp_l["run"] as Dictionary)["metrics"]
	t.assert_true(
		float(ml["peak_joint_torque_nm"]) < float(mm["peak_joint_torque_nm"]) and float(mm["peak_joint_torque_nm"]) < float(me["peak_joint_torque_nm"]),
		"peak_joint_torque_nm scales with biome gravity (lunar < mars < earth)"
	)
	t.assert_true(
		float(ml["energy_wh_per_km"]) < float(mm["energy_wh_per_km"]) and float(mm["energy_wh_per_km"]) < float(me["energy_wh_per_km"]),
		"energy_wh_per_km scales with biome gravity (lunar < mars < earth)"
	)
	t.assert_eq(str((exp_l["run"] as Dictionary)["biome_id"]), "lunar_south_pole", "biome_id recorded from SettlementSim")

	# Uncovered "none" has higher telemetry_fidelity_pct than "printed_metal"
	var sim_metal := SettlementSim.new()
	sim_metal.economy.cash_usd = 5000.0
	sim_metal.fabricate_covering("printed_metal")
	sim_metal.robots.set_robot_covering("atlas-01", "printed_metal")
	var exp_metal := sim_metal.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
	t.assert_gt(
		float(me["telemetry_fidelity_pct"]),
		float(((exp_metal["run"] as Dictionary)["metrics"] as Dictionary)["telemetry_fidelity_pct"]) + 8.0,
		"uncovered none yields +10% telemetry fidelity over printed_metal"
	)

	# 2. Dexterous manipulation: precision compact_lab + bioprinted_skin outperforms heavy_utility + printed_metal
	var sim_dex := SettlementSim.new()
	sim_dex.economy.cash_usd = 10000.0
	sim_dex.power_water.battery_soc_kwh = 135.0
	sim_dex.fabricate_humanoid("Lab-03", "compact_lab", "bioprinting_assist")
	sim_dex.fabricate_humanoid("Heavy-04", "heavy_utility", "maintenance")
	sim_dex.robots.grant_bioprinted_skin_construct({})
	sim_dex.fabricate_covering("printed_metal")
	sim_dex.robots.set_robot_covering("anthro-03", "bioprinted_skin")
	sim_dex.robots.set_robot_covering("anthro-04", "printed_metal")
	var dex_lab := sim_dex.run_humanoid_experiment("anthro-03", "dexterous_manipulation")
	var dex_hvy := sim_dex.run_humanoid_experiment("anthro-04", "dexterous_manipulation")
	var m_lab: Dictionary = (dex_lab["run"] as Dictionary)["metrics"]
	var m_hvy: Dictionary = (dex_hvy["run"] as Dictionary)["metrics"]
	t.assert_true(float(m_lab["pipette_accuracy_um"]) < float(m_hvy["pipette_accuracy_um"]), "compact_lab + bioprinted_skin has finer pipette accuracy (lower um)")
	t.assert_gt(float(m_lab["finger_compliance_pct"]), float(m_hvy["finger_compliance_pct"]), "compact_lab + bioprinted_skin has higher finger compliance")
	t.assert_true(float(m_lab["cycle_time_s"]) < float(m_hvy["cycle_time_s"]), "compact_lab + bioprinted_skin has faster cycle time")

	# 3. Thermal/wear stress: printed_metal takes least wear, uncovered none stays coolest
	var stress_res: Dictionary = {}
	for cov in ["none", "printed_polymer", "printed_metal"]:
		var fl := RobotFleetSim.new()
		if cov != "none":
			fl.fabricate_covering(cov)
			fl.set_robot_covering("atlas-01", cov)
		var r_s := fl.run_humanoid_experiment("atlas-01", "thermal_wear_stress", "earth_underground_fl", 1.0, 5.0)
		stress_res[cov] = (r_s["run"] as Dictionary)["metrics"]
	t.assert_true(
		float(stress_res["printed_metal"]["delta_wear_pct"]) < float(stress_res["printed_polymer"]["delta_wear_pct"]),
		"printed_metal takes less stress wear than printed_polymer"
	)
	t.assert_true(
		float(stress_res["printed_polymer"]["delta_wear_pct"]) < float(stress_res["none"]["delta_wear_pct"]),
		"printed_polymer takes less stress wear than uncovered none"
	)
	t.assert_true(
		float(stress_res["none"]["peak_actuator_temp_c"]) < float(stress_res["printed_metal"]["peak_actuator_temp_c"]),
		"uncovered none runs coolest under thermal_wear_stress"
	)

	# 4. Zero safety lockouts: overheated + depleted robot still runs and raises honest throttle alert + hazard
	var sim_hot := SettlementSim.new()
	var hot_signals := {"n": 0}
	sim_hot.state_mutated.connect(func() -> void:
		hot_signals["n"] = int(hot_signals["n"]) + 1
	)
	sim_hot.robots.robots["atlas-01"]["motor_temp_c"] = 82.0
	sim_hot.robots.robots["atlas-01"]["battery_wh"] = 0.0
	var hot_run := sim_hot.run_humanoid_experiment("atlas-01", "thermal_wear_stress")
	t.assert_true(bool(hot_run.get("ok", false)), "zero safety lockout: overheated 0 Wh robot still runs experiment")
	t.assert_true(bool((hot_run["run"] as Dictionary).get("thermal_throttle", false)), "thermal_throttle flagged true")
	t.assert_true(bool(((hot_run["run"] as Dictionary)["metrics"] as Dictionary).get("throttled", false)), "metrics.throttled == true")
	t.assert_true(not str(hot_run.get("alert", "")).is_empty(), "concise thermal throttle alert returned")
	t.assert_true(sim_hot.hazards.has_hazard("robot_overheat_atlas-01"), "thermal throttle raises robot_overheat hazard")
	t.assert_eq(int(hot_signals["n"]), 1, "run_humanoid_experiment emitted state_mutated")

	# 5. Vascular skin flex: honest zero readings without bioprinted_skin, real readings with bioprinted_skin
	var fl_skin := RobotFleetSim.new()
	var flex_bare := fl_skin.run_humanoid_experiment("atlas-01", "vascular_skin_flex", "earth_underground_fl", 1.0, 2.0)
	var m_bare: Dictionary = (flex_bare["run"] as Dictionary)["metrics"]
	t.assert_false(bool(m_bare["wearing_bioprinted_skin"]), "bare robot reports wearing_bioprinted_skin == false")
	t.assert_near(float(m_bare["perfusion_retention_pct"]), 0.0, 1e-4, "bare robot reports 0% perfusion retention")
	t.assert_near(float(m_bare["follicle_retention_pct"]), 0.0, 1e-4, "bare robot reports 0% follicle retention")

	fl_skin.grant_bioprinted_skin_construct({
		"vascular_perfusion_pct": 91.0,
		"cell_viability_pct": 95.0,
		"hair_follicle_density_per_cm2": 135.0,
	})
	fl_skin.set_robot_covering("atlas-01", "bioprinted_skin")
	var flex_bio := fl_skin.run_humanoid_experiment("atlas-01", "vascular_skin_flex", "earth_underground_fl", 1.0, 3.0)
	var m_bio: Dictionary = (flex_bio["run"] as Dictionary)["metrics"]
	t.assert_true(bool(m_bio["wearing_bioprinted_skin"]), "skinned robot reports wearing_bioprinted_skin == true")
	t.assert_gt(float(m_bio["perfusion_retention_pct"]), 70.0, "skinned robot reports realistic positive perfusion retention")
	t.assert_gt(float(m_bio["follicle_retention_pct"]), 70.0, "skinned robot reports realistic positive follicle retention")
	t.assert_gt(float(m_bio["dermal_strain_pct"]), 5.0, "skinned robot reports positive dermal strain")

	# 6. Validation errors rejected cleanly without appending runs
	var runs_before_bad := fl_skin.experiment_runs.size()
	t.assert_false(bool(fl_skin.run_humanoid_experiment("ghost-99", "locomotion_benchmark").get("ok", true)), "unknown robot rejected")
	t.assert_false(bool(fl_skin.run_humanoid_experiment("atlas-01", "warp_drive_test").get("ok", true)), "unknown experiment rejected")
	t.assert_false(bool(fl_skin.run_humanoid_experiment("atlas-01", "locomotion_benchmark", "earth_fl", NAN, 0.0).get("ok", true)), "NaN gravity rejected")
	t.assert_false(bool(fl_skin.run_humanoid_experiment("atlas-01", "locomotion_benchmark", "earth_fl", 0.01, 0.0).get("ok", true)), "gravity < 0.05 rejected")
	t.assert_false(bool(fl_skin.run_humanoid_experiment("atlas-01", "locomotion_benchmark", "earth_fl", 5.0, 0.0).get("ok", true)), "gravity > 3.0 rejected")
	t.assert_false(bool(fl_skin.run_humanoid_experiment("atlas-01", "locomotion_benchmark", "earth_fl", 1.0, -1.0).get("ok", true)), "negative now_h rejected")
	t.assert_eq(fl_skin.experiment_runs.size(), runs_before_bad, "invalid experiment calls appended 0 runs")

	# 7. FIFO 64-run cap + robot filter + JSON/CSV export + formula-injection neutralization
	var fl_cap := RobotFleetSim.new()
	fl_cap.robots["atlas-01"]["name"] = "=CMD|'/C calc'!A0,Test"
	for i in range(70):
		var rid := "atlas-01" if (i % 2 == 0) else "pocketpal-02"
		var exp_name := RobotFleetSim.VALID_EXPERIMENTS[i % RobotFleetSim.VALID_EXPERIMENTS.size()]
		var r_cap := fl_cap.run_humanoid_experiment(rid, exp_name, "earth_underground_fl", 1.0, float(i) * 0.25)
		t.assert_true(bool(r_cap.get("ok", false)), "cap run %d succeeded" % i)

	t.assert_eq(fl_cap.experiment_runs.size(), RobotFleetSim.MAX_EXPERIMENT_RUNS, "FIFO cap enforces exactly 64 stored runs")
	t.assert_eq(int((fl_cap.experiment_runs[0] as Dictionary)["seq"]), 7, "oldest 6 runs evicted (first remaining seq == 7)")
	t.assert_eq(int((fl_cap.experiment_runs[63] as Dictionary)["seq"]), 70, "latest run seq == 70")
	t.assert_eq(str((fl_cap.experiment_runs[63] as Dictionary)["run_id"]), "exp-0070", "deterministic run_id == exp-0070")
	t.assert_eq(fl_cap.get_experiment_runs("atlas-01").size(), 32, "robot filter returns 32 atlas-01 runs")
	t.assert_eq(fl_cap.get_experiment_runs("pocketpal-02").size(), 32, "robot filter returns 32 pocketpal-02 runs")

	var exp_json_str := fl_cap.export_experiment_runs_json("atlas-01")
	var parsed_json: Variant = JSON.parse_string(exp_json_str)
	t.assert_true(parsed_json is Dictionary, "export_experiment_runs_json produces valid JSON object")
	var pj: Dictionary = parsed_json
	t.assert_eq(str(pj.get("schema", "")), "living-settlement-sim/experiment-runs/1", "export schema matches living-settlement-sim/experiment-runs/1")
	t.assert_true(bool(pj.get("simulation_only", false)), "simulation_only == true")
	t.assert_false(bool(pj.get("physical_operation_authorized", true)), "physical_operation_authorized == false")
	t.assert_eq(int(pj.get("run_count", 0)), 32, "filtered JSON run_count == 32")

	var exp_csv := fl_cap.export_experiment_runs_csv("atlas-01")
	var csv_lines := exp_csv.strip_edges().split("\n")
	t.assert_eq(csv_lines.size(), 33, "CSV has 1 header + 32 data rows")
	t.assert_true(csv_lines[0].begins_with("run_id,seq,robot_id,robot_name,experiment_id,"), "CSV header matches schema")
	t.assert_contains(exp_csv, "\"'=CMD|'/C calc'!A0,Test\"", "CSV escapes comma and neutralizes leading '=' formula injection")
	var all_ascii := true
	for ci in range(exp_csv.length()):
		var cp := exp_csv.unicode_at(ci)
		if cp != 10 and (cp < 32 or cp > 126):
			all_ascii = false
			break
	t.assert_true(all_ascii, "export_experiment_runs_csv output is strictly pure ASCII")


func _test_iris_and_hair_pigments_validation(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	for ip in RobotFleetSim.VALID_IRIS_PIGMENTS:
		var r_i := sim.set_robot_pigments("atlas-01", ip, "")
		t.assert_true(bool(r_i.get("ok", false)), "valid iris pigment accepted: " + ip)
		t.assert_eq(str(sim.robots.get_robot("atlas-01")["iris_pigment"]), ip, "iris_pigment updated to " + ip)
		t.assert_eq(str(sim.robots.get_robot("atlas-01")["hair_pigment"]), "obsidian_black", "empty hair_pigment preserved existing value")

	for hp in RobotFleetSim.VALID_HAIR_PIGMENTS:
		var r_h := sim.set_robot_pigments("atlas-01", "", hp)
		t.assert_true(bool(r_h.get("ok", false)), "valid hair pigment accepted: " + hp)
		t.assert_eq(str(sim.robots.get_robot("atlas-01")["hair_pigment"]), hp, "hair_pigment updated to " + hp)
		t.assert_eq(str(sim.robots.get_robot("atlas-01")["iris_pigment"]), "warm_brown", "empty iris_pigment preserved existing value")

	# Atomic rejection when either pigment is invalid
	var r_both := sim.set_robot_pigments("atlas-01", "emerald_green", "auburn_copper")
	t.assert_true(bool(r_both.get("ok", false)), "setting both pigments succeeds")
	var bad_iris := sim.set_robot_pigments("atlas-01", "neon_laser", "golden_blonde")
	t.assert_false(bool(bad_iris.get("ok", true)), "invalid iris rejects atomically")
	t.assert_eq(str(bad_iris.get("reason", "")), "invalid_iris_pigment", "reason == invalid_iris_pigment")
	t.assert_eq(str(sim.robots.get_robot("atlas-01")["iris_pigment"]), "emerald_green", "iris unchanged on invalid iris")
	t.assert_eq(str(sim.robots.get_robot("atlas-01")["hair_pigment"]), "auburn_copper", "hair unchanged on atomic invalid iris rejection")

	var bad_hair := sim.set_robot_pigments("atlas-01", "sapphire_blue", "radioactive_green")
	t.assert_false(bool(bad_hair.get("ok", true)), "invalid hair rejects atomically")
	t.assert_eq(str(bad_hair.get("reason", "")), "invalid_hair_pigment", "reason == invalid_hair_pigment")
	t.assert_eq(str(sim.robots.get_robot("atlas-01")["iris_pigment"]), "emerald_green", "iris unchanged on atomic invalid hair rejection")
	t.assert_eq(str(sim.robots.get_robot("atlas-01")["hair_pigment"]), "auburn_copper", "hair unchanged on invalid hair")

	var bad_robot := sim.set_robot_pigments("ghost-99", "amber_hazel", "chestnut_brown")
	t.assert_false(bool(bad_robot.get("ok", true)), "unknown robot pigment update rejected")


func _test_save_v7_roundtrip_migrations_and_fail_closed_rollback(t: TestHarness) -> void:
	t.assert_eq(SettlementSim.SAVE_SCHEMA, "living-settlement-sim/save/7", "SAVE_SCHEMA == living-settlement-sim/save/7")

	# 1. Build rich 6-robot save/7 state with M9 tasks, pigments, experiments, and coverings
	var src := SettlementSim.new()
	src.economy.cash_usd = 12000.0
	src.power_water.battery_soc_kwh = 135.0
	src.fabricate_humanoid("Maint-03", "heavy_utility", "maintenance")
	src.fabricate_humanoid("Bio-04", "compact_lab", "bioprinting_assist")
	src.fabricate_humanoid("Fab-05", "standard_anthro", "drone_fabrication")
	src.fabricate_humanoid("Lab-06", "standard_anthro", "motor_lab_subject")

	src.fabricate_covering("printed_polymer")
	src.fabricate_covering("printed_metal")
	src.robots.grant_bioprinted_skin_construct({
		"vascular_perfusion_pct": 91.5,
		"cell_viability_pct": 94.0,
		"hair_follicle_density_per_cm2": 128.0,
	})
	src.robots.set_robot_covering("atlas-01", "bioprinted_skin")
	src.robots.set_robot_covering("anthro-03", "printed_metal")
	src.robots.set_robot_covering("anthro-05", "printed_polymer")

	src.set_robot_task("atlas-01", "assist_bioprinting", true)
	src.robots.robots["atlas-01"]["task_progress"] = 0.625
	src.set_robot_pigments("atlas-01", "emerald_green", "auburn_copper")
	src.set_robot_pigments("pocketpal-02", "amber_hazel", "silver_platinum")
	src.set_robot_task("anthro-03", "maintain_power_water", false)

	src.clock.sim_hours = 14.5
	src.run_humanoid_experiment("atlas-01", "vascular_skin_flex")
	src.set_biome_scenario("martian_lava_tube")
	src.clock.sim_hours = 18.0
	src.run_humanoid_experiment("anthro-03", "locomotion_benchmark")
	src.robots.robots["anthro-06"]["motor_temp_c"] = 80.0
	src.run_humanoid_experiment("anthro-06", "thermal_wear_stress")

	var raw_v7 := src.serialize_save_json()
	var parsed_v7: Dictionary = JSON.parse_string(raw_v7)
	t.assert_eq(str(parsed_v7.get("schema", "")), "living-settlement-sim/save/7", "exported save uses save/7")

	var dst := SettlementSim.new()
	var load_v7 := dst.load_save_json(raw_v7)
	t.assert_true(bool(load_v7.get("ok", false)), "save/7 loads cleanly: " + str(load_v7.get("error", "")))
	t.assert_eq(dst.robots.robots.size(), 6, "save/7 restored all 6 robots")
	t.assert_eq(str(dst.robots.get_robot("atlas-01")["assigned_task"]), "assist_bioprinting", "save/7 restored assigned_task")
	t.assert_false(bool(dst.robots.get_robot("atlas-01")["auto_assign"]), "save/7 restored auto_assign == false")
	t.assert_near(float(dst.robots.get_robot("atlas-01")["task_progress"]), 0.625, 1e-4, "save/7 restored task_progress")
	t.assert_eq(str(dst.robots.get_robot("atlas-01")["iris_pigment"]), "emerald_green", "save/7 restored iris_pigment")
	t.assert_eq(str(dst.robots.get_robot("atlas-01")["hair_pigment"]), "auburn_copper", "save/7 restored hair_pigment")
	t.assert_eq(str(dst.robots.get_robot("pocketpal-02")["iris_pigment"]), "amber_hazel", "save/7 restored pocketpal iris")
	t.assert_eq(str(dst.robots.get_robot("pocketpal-02")["hair_pigment"]), "silver_platinum", "save/7 restored pocketpal hair")
	t.assert_true(bool(dst.robots.get_robot("anthro-06")["thermal_throttle"]), "save/7 restored thermal_throttle == true")
	t.assert_eq(dst.robots.experiment_runs.size(), 3, "save/7 restored all 3 experiment_runs")
	t.assert_eq(str((dst.robots.experiment_runs[2] as Dictionary)["run_id"]), "exp-0003", "save/7 restored run_id sequence")
	t.assert_eq(dst.serialize_save_json(), raw_v7, "save/7 round-trip is byte-for-byte deterministic")

	# Next run after save/7 reload continues sequence monotonically at exp-0004
	var next_r := dst.run_humanoid_experiment("atlas-01", "dexterous_manipulation")
	t.assert_eq(str((next_r["run"] as Dictionary)["run_id"]), "exp-0004", "next experiment seq continues at exp-0004")
	# Reload back to clean 3-run baseline for rollback tests
	dst.load_save_json(raw_v7)

	# 2. Genuine save/1, save/2, save/3, save/4, save/5, AND save/6 -> save/7 migrations
	var base := SettlementSim.new()
	base.economy.cash_usd = 5552.5
	base.power_water.battery_soc_kwh = 120.0
	base.fabricate_covering("printed_polymer")
	base.robots.set_robot_covering("atlas-01", "printed_polymer")
	var base_v7: Dictionary = JSON.parse_string(base.serialize_save_json())

	# Genuine save/6: keeps M8 covering_inventory / fabricated_coverings_total, strips ALL M9 fields
	var v6_dict: Dictionary = base_v7.duplicate(true)
	v6_dict["schema"] = "living-settlement-sim/save/6"
	var v6_rob_sec: Dictionary = v6_dict["robots"]
	v6_rob_sec.erase("experiment_runs")
	v6_rob_sec.erase("next_experiment_seq")
	for rid in (v6_rob_sec["robots"] as Dictionary).keys():
		var rd: Dictionary = v6_rob_sec["robots"][rid]
		rd.erase("assigned_task")
		rd.erase("auto_assign")
		rd.erase("task_progress")
		rd.erase("iris_pigment")
		rd.erase("hair_pigment")
		rd.erase("thermal_throttle")

	# Build genuine v5..v1 from a clean base without fabricable coverings
	var base_legacy := SettlementSim.new()
	base_legacy.economy.cash_usd = 5432.5
	base_legacy.robots.set_robot_covering("atlas-01", "legacy_printed_shell")
	var legacy_v7: Dictionary = JSON.parse_string(base_legacy.serialize_save_json())
	var legacy_rob_v5: Dictionary = (legacy_v7["robots"] as Dictionary).duplicate(true)
	for drop_k in ["covering_inventory", "fabricated_coverings_total", "bioprinted_skin_batches", "fabricated_coverings_history", "experiment_runs", "next_experiment_seq"]:
		legacy_rob_v5.erase(drop_k)
	for rid in (legacy_rob_v5["robots"] as Dictionary).keys():
		var rd5: Dictionary = legacy_rob_v5["robots"][rid]
		for rdrop in ["covering_opacity", "archetype", "role_focus", "fabricated", "skin_metrics", "assigned_task", "auto_assign", "task_progress", "iris_pigment", "hair_pigment", "thermal_throttle"]:
			rd5.erase(rdrop)

	var legacy_rob_v1_v4: Dictionary = legacy_rob_v5.duplicate(true)
	for rid in (legacy_rob_v1_v4["robots"] as Dictionary).keys():
		(legacy_rob_v1_v4["robots"][rid] as Dictionary).erase("covering")

	var v1_dict := {"schema": "living-settlement-sim/save/1"}
	for s1 in SettlementSim.REQUIRED_SAVE_SECTIONS:
		v1_dict[s1] = (legacy_v7[s1] as Dictionary).duplicate(true)
	v1_dict["robots"] = legacy_rob_v1_v4.duplicate(true)

	var v2_dict := v1_dict.duplicate(true)
	v2_dict["schema"] = "living-settlement-sim/save/2"
	for s2 in SettlementSim.REQUIRED_SAVE_V2_SECTIONS:
		v2_dict[s2] = (legacy_v7[s2] as Dictionary).duplicate(true)
	(v2_dict["voice_settings"] as Dictionary).erase("llm_model")

	var v3_dict := v2_dict.duplicate(true)
	v3_dict["schema"] = "living-settlement-sim/save/3"
	v3_dict["soft_contact"] = (legacy_v7["soft_contact"] as Dictionary).duplicate(true)
	v3_dict["visual_asset_tier"] = "tier1"

	var v4_dict := v3_dict.duplicate(true)
	v4_dict["schema"] = "living-settlement-sim/save/4"
	v4_dict["biome_id"] = "earth_underground_fl"
	v4_dict["offworld_eclss"] = (legacy_v7["offworld_eclss"] as Dictionary).duplicate(true)
	(v4_dict["voice_settings"] as Dictionary)["llm_model"] = "local-instruct"

	var v5_dict := v4_dict.duplicate(true)
	v5_dict["schema"] = "living-settlement-sim/save/5"
	v5_dict["robots"] = legacy_rob_v5.duplicate(true)

	var migrations := [
		["save/1", v1_dict, "none"],
		["save/2", v2_dict, "none"],
		["save/3", v3_dict, "none"],
		["save/4", v4_dict, "none"],
		["save/5", v5_dict, "legacy_printed_shell"],
		["save/6", v6_dict, "printed_polymer"],
	]
	for m in migrations:
		var dirty := SettlementSim.new()
		dirty.load_save_json(raw_v7)
		t.assert_eq(dirty.robots.experiment_runs.size(), 3, "dirty sim starts with 3 runs before " + str(m[0]))
		var m_res := dirty.load_save_json(JSON.stringify(m[1]))
		t.assert_true(bool(m_res.get("ok", false)), str(m[0]) + " migrates cleanly to save/7: " + str(m_res.get("error", "")))
		var a1: Dictionary = dirty.robots.get_robot("atlas-01")
		t.assert_eq(dirty.robots.get_robot_covering("atlas-01"), str(m[2]), str(m[0]) + " sets covering == " + str(m[2]))
		t.assert_eq(str(a1["assigned_task"]), "idle", str(m[0]) + " defaults assigned_task to idle")
		t.assert_true(bool(a1["auto_assign"]), str(m[0]) + " defaults auto_assign to true")
		t.assert_near(float(a1["task_progress"]), 0.0, 1e-5, str(m[0]) + " defaults task_progress to 0.0")
		t.assert_eq(str(a1["iris_pigment"]), "cyan_sensor", str(m[0]) + " defaults iris_pigment to cyan_sensor")
		t.assert_eq(str(a1["hair_pigment"]), "obsidian_black", str(m[0]) + " defaults hair_pigment to obsidian_black")
		t.assert_false(bool(a1["thermal_throttle"]), str(m[0]) + " defaults thermal_throttle to false")
		t.assert_eq(dirty.robots.experiment_runs.size(), 0, str(m[0]) + " resets experiment_runs to []")
		t.assert_near(dirty.economy.cash_usd, 5432.5, 1e-4, str(m[0]) + " preserves cash_usd")
		var post_mig_run := dirty.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
		t.assert_eq(str((post_mig_run["run"] as Dictionary)["run_id"]), "exp-0001", str(m[0]) + " migration reset _next_experiment_seq to 1")

	# 3. Fail-closed atomic rollback on malformed save/7 and save/6 smuggling payloads
	var pre_snapshot := dst.serialize_save_json()
	var bad_json_cases: Array[Dictionary] = []

	var b_bad_task: Dictionary = JSON.parse_string(raw_v7)
	((b_bad_task["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["assigned_task"] = "laser_mining"
	bad_json_cases.append({"name": "bad_assigned_task", "payload": b_bad_task})

	var b_bad_auto: Dictionary = JSON.parse_string(raw_v7)
	((b_bad_auto["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["auto_assign"] = "yes"
	bad_json_cases.append({"name": "non_bool_auto_assign", "payload": b_bad_auto})

	var b_bad_prog_hi: Dictionary = JSON.parse_string(raw_v7)
	((b_bad_prog_hi["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["task_progress"] = 1.5
	bad_json_cases.append({"name": "task_progress_over_1", "payload": b_bad_prog_hi})

	var b_bad_prog_neg: Dictionary = JSON.parse_string(raw_v7)
	((b_bad_prog_neg["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["task_progress"] = -0.1
	bad_json_cases.append({"name": "task_progress_negative", "payload": b_bad_prog_neg})

	var b_bad_iris: Dictionary = JSON.parse_string(raw_v7)
	((b_bad_iris["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["iris_pigment"] = "ultraviolet_beam"
	bad_json_cases.append({"name": "bad_iris_pigment", "payload": b_bad_iris})

	var b_bad_hair: Dictionary = JSON.parse_string(raw_v7)
	((b_bad_hair["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["hair_pigment"] = "neon_plasma"
	bad_json_cases.append({"name": "bad_hair_pigment", "payload": b_bad_hair})

	var b_bad_throttle: Dictionary = JSON.parse_string(raw_v7)
	((b_bad_throttle["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["thermal_throttle"] = 1
	bad_json_cases.append({"name": "non_bool_thermal_throttle", "payload": b_bad_throttle})

	var b_missing_exp: Dictionary = JSON.parse_string(raw_v7)
	(b_missing_exp["robots"] as Dictionary).erase("experiment_runs")
	bad_json_cases.append({"name": "save7_missing_experiment_runs", "payload": b_missing_exp})

	var b_missing_task: Dictionary = JSON.parse_string(raw_v7)
	((b_missing_task["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary).erase("assigned_task")
	bad_json_cases.append({"name": "save7_missing_assigned_task", "payload": b_missing_task})

	var b_bad_exp_id: Dictionary = JSON.parse_string(raw_v7)
	(((b_bad_exp_id["robots"] as Dictionary)["experiment_runs"] as Array)[0] as Dictionary)["experiment_id"] = "fake_exp"
	bad_json_cases.append({"name": "bad_experiment_id", "payload": b_bad_exp_id})

	var b_bad_exp_metric: Dictionary = JSON.parse_string(raw_v7)
	((((b_bad_exp_metric["robots"] as Dictionary)["experiment_runs"] as Array)[0] as Dictionary)["metrics"] as Dictionary)["nested"] = [1, 2]
	bad_json_cases.append({"name": "nested_experiment_metric", "payload": b_bad_exp_metric})

	var b_bad_seq: Dictionary = JSON.parse_string(raw_v7)
	(b_bad_seq["robots"] as Dictionary)["next_experiment_seq"] = 2
	bad_json_cases.append({"name": "next_experiment_seq_collision", "payload": b_bad_seq})

	var b_overcap_exp: Dictionary = JSON.parse_string(raw_v7)
	var sample_run: Dictionary = (((b_overcap_exp["robots"] as Dictionary)["experiment_runs"] as Array)[0] as Dictionary).duplicate(true)
	var big_arr: Array = []
	for i in range(RobotFleetSim.MAX_EXPERIMENT_RUNS + 1):
		var c: Dictionary = sample_run.duplicate(true)
		c["seq"] = i + 1
		c["run_id"] = "exp-%04d" % (i + 1)
		big_arr.append(c)
	(b_overcap_exp["robots"] as Dictionary)["experiment_runs"] = big_arr
	(b_overcap_exp["robots"] as Dictionary)["next_experiment_seq"] = RobotFleetSim.MAX_EXPERIMENT_RUNS + 2
	bad_json_cases.append({"name": "oversized_experiment_runs_65", "payload": b_overcap_exp})

	# save/6 covering smuggling: unfabricated covering equipped and forged covering inventory
	var b_v6_smuggle_eq: Dictionary = v6_dict.duplicate(true)
	(b_v6_smuggle_eq["robots"] as Dictionary)["fabricated_coverings_total"]["printed_polymer"] = 0
	bad_json_cases.append({"name": "save6_smuggled_equipped_polymer", "payload": b_v6_smuggle_eq})

	var b_v6_smuggle_inv: Dictionary = v6_dict.duplicate(true)
	(b_v6_smuggle_inv["robots"] as Dictionary)["covering_inventory"]["printed_metal"] = 2
	bad_json_cases.append({"name": "save6_smuggled_inventory_metal", "payload": b_v6_smuggle_inv})

	for bc in bad_json_cases:
		var cname := str(bc["name"])
		var rej := dst.load_save_json(JSON.stringify(bc["payload"]))
		t.assert_false(bool(rej.get("ok", true)), "load_save_json rejects: " + cname)
		t.assert_true(not str(rej.get("error", "")).is_empty(), "error message returned for " + cname)
		t.assert_eq(dst.serialize_save_json(), pre_snapshot, "atomic rollback preserved full state after " + cname)

	# 4. Direct load_save_dict() rollback tests for non-finite NAN/INF values
	var bad_dict_cases: Array[Dictionary] = []

	var d_nan_prog: Dictionary = JSON.parse_string(raw_v7)
	((d_nan_prog["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["task_progress"] = NAN
	bad_dict_cases.append({"name": "dict_nan_task_progress", "payload": d_nan_prog})

	var d_inf_prog: Dictionary = JSON.parse_string(raw_v7)
	((d_inf_prog["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["task_progress"] = INF
	bad_dict_cases.append({"name": "dict_inf_task_progress", "payload": d_inf_prog})

	var d_nan_metric: Dictionary = JSON.parse_string(raw_v7)
	((((d_nan_metric["robots"] as Dictionary)["experiment_runs"] as Array)[0] as Dictionary)["metrics"] as Dictionary)["dermal_strain_pct"] = NAN
	bad_dict_cases.append({"name": "dict_nan_experiment_metric", "payload": d_nan_metric})

	var d_inf_grav: Dictionary = JSON.parse_string(raw_v7)
	(((d_inf_grav["robots"] as Dictionary)["experiment_runs"] as Array)[0] as Dictionary)["gravity_g"] = INF
	bad_dict_cases.append({"name": "dict_inf_experiment_gravity", "payload": d_inf_grav})

	bad_dict_cases.append({"name": "dict_save6_smuggled_polymer", "payload": b_v6_smuggle_eq.duplicate(true)})

	for dbc in bad_dict_cases:
		var dname := str(dbc["name"])
		var drej := dst.load_save_dict(dbc["payload"])
		t.assert_false(bool(drej.get("ok", true)), "load_save_dict rejects: " + dname)
		t.assert_true(not str(drej.get("error", "")).is_empty(), "load_save_dict error returned for " + dname)
		t.assert_eq(dst.serialize_save_json(), pre_snapshot, "load_save_dict atomic rollback preserved state after " + dname)


func _test_review_regressions_dual_step_hysteresis_dt_biomes_csv_and_direct_fleet_load(t: TestHarness) -> void:
	# 1. Dual-stepping non-double-counting, path_blocked zero ghost work, and fabricated workshop battery drain
	var fl_dual := RobotFleetSim.new()
	fl_dual.set_robot_task("atlas-01", "assist_bioprinting", false)
	fl_dual.set_robot_task("pocketpal-02", "tend_crops", true)
	fl_dual.assign_task("atlas-01", "maintenance", "utility_core")
	fl_dual.assign_task("pocketpal-02", "follow_player")
	var bat_a0 := float(fl_dual.robots["atlas-01"]["battery_wh"])
	var bat_p0 := float(fl_dual.robots["pocketpal-02"]["battery_wh"])
	var temp_a0 := float(fl_dual.robots["atlas-01"]["motor_temp_c"])
	var wear_a0 := float(fl_dual.robots["atlas-01"]["wear_pct"])
	var dual_res := fl_dual.step_autonomous_fleet(0.5, {
		"crop_need": 0.9,
		"power_water_need": 0.9,
		"bioprint_active": true,
		"fab_active": true,
		"surface_need": 0.9,
	})
	t.assert_near(float(dual_res["crop_health_bonus_per_h"]), 0.0, 1e-6, "follow_player yields and emits 0 crop bonus")
	t.assert_near(float(dual_res["bioprint_speed_mult"]), 1.0, 1e-6, "active current_task yields and emits 0 bioprint bonus")
	t.assert_near(float(dual_res["power_water_repair_per_h"]), 0.0, 1e-6, "active current_task yields and emits 0 maintenance bonus")
	t.assert_near(float(fl_dual.robots["atlas-01"]["battery_wh"]), bat_a0, 1e-6, "yielding robot battery_wh untouched by step_autonomous_fleet")
	t.assert_near(float(fl_dual.robots["pocketpal-02"]["battery_wh"]), bat_p0, 1e-6, "follow_player battery_wh untouched by step_autonomous_fleet")
	t.assert_near(float(fl_dual.robots["atlas-01"]["motor_temp_c"]), temp_a0, 1e-6, "yielding robot motor_temp_c untouched")
	t.assert_near(float(fl_dual.robots["atlas-01"]["wear_pct"]), wear_a0, 1e-6, "yielding robot wear_pct untouched")

	# path_blocked robot emits zero autonomous bonuses and zero task_progress
	var fl_blk := RobotFleetSim.new()
	fl_blk.set_robot_task("atlas-01", "tend_crops", true)
	fl_blk.set_robot_task("pocketpal-02", "idle", true)
	fl_blk.set_robot_path_blocked("atlas-01", true, "blocked_corridor")
	var blk_res := fl_blk.step_autonomous_fleet(0.5, {"crop_need": 1.0})
	t.assert_near(float(blk_res["crop_health_bonus_per_h"]), 0.0, 1e-6, "path_blocked robot emits 0 crop bonus")
	t.assert_near(float(fl_blk.robots["atlas-01"]["task_progress"]), 0.0, 1e-6, "path_blocked robot task_progress stays 0.0")

	# Fabricated anthro-03 in robot_workshop drains battery while working autonomously (no infinite passive workshop charging!)
	var sim_ws := SettlementSim.new()
	sim_ws.economy.cash_usd = 5000.0
	sim_ws.power_water.battery_soc_kwh = 130.0
	t.assert_true(bool(sim_ws.fabricate_humanoid("Maint-03", "standard_anthro", "maintenance").get("ok", false)), "fab anthro-03 in workshop")
	var bat_start := float(sim_ws.robots.get_robot("anthro-03")["battery_wh"])
	sim_ws.step_hours(2.0)
	var bat_after := float(sim_ws.robots.get_robot("anthro-03")["battery_wh"])
	t.assert_eq(str(sim_ws.robots.get_robot("anthro-03")["assigned_task"]), "maintain_power_water", "anthro-03 works autonomously on maintain_power_water")
	t.assert_true(bat_after < bat_start - 100.0, "fabricated anthro-03 drains battery while working autonomously in SettlementSim (%.1f < %.1f)" % [bat_after, bat_start])

	# Verify hydro_res["crop_health_pct"] stays synced after autonomous crop tending
	sim_ws.hydro.crop_health_pct = 82.0
	var step_sync := sim_ws.step_hours(0.25)
	t.assert_near(float((step_sync["hydro"] as Dictionary)["crop_health_pct"]), sim_ws.hydro.crop_health_pct, 1e-5, "hydro_res.crop_health_pct matches hydro.crop_health_pct after autonomous tending")

	# Verify specialty wake-up for grow_room_tending and maintenance when needs recover >= 0.25
	var fl_wake := RobotFleetSim.new()
	fl_wake.fabricate_humanoid("Maint-03", "standard_anthro", "maintenance")
	fl_wake.step_autonomous_fleet(0.25, {"crop_need": 0.0, "power_water_need": 0.0, "surface_need": 0.8})
	t.assert_eq(str(fl_wake.get_robot("pocketpal-02")["assigned_task"]), "patrol_surface_yard", "grow_room_tending shifts away when crop_need == 0")
	t.assert_eq(str(fl_wake.get_robot("anthro-03")["assigned_task"]), "patrol_surface_yard", "maintenance shifts away when power_water_need == 0")
	fl_wake.step_autonomous_fleet(0.25, {"crop_need": 0.4, "power_water_need": 0.4, "surface_need": 0.8})
	t.assert_eq(str(fl_wake.get_robot("pocketpal-02")["assigned_task"]), "tend_crops", "grow_room_tending wakes back to tend_crops when crop_need >= 0.25")
	t.assert_eq(str(fl_wake.get_robot("anthro-03")["assigned_task"]), "maintain_power_water", "maintenance wakes back to maintain_power_water when power_water_need >= 0.25")

	# 2. Hysteresis with charging_enabled == false and power_available_frac == 0.0 (both < 25% and 25..80%)
	var fl_hyst := RobotFleetSim.new()
	var max_b := float(fl_hyst.robots["atlas-01"]["max_battery_wh"])
	fl_hyst.robots["atlas-01"]["battery_wh"] = max_b * 0.20
	fl_hyst.set_robot_charging("atlas-01", false)
	fl_hyst.step_autonomous_fleet(0.25, {"crop_need": 0.6, "power_available_frac": 1.0})
	t.assert_true(str(fl_hyst.robots["atlas-01"]["assigned_task"]) != "recharge_dock", "charging_enabled=false at <25% does not trap on recharge_dock")

	fl_hyst.set_robot_charging("atlas-01", true)
	fl_hyst.robots["atlas-01"]["battery_wh"] = max_b * 0.20
	fl_hyst.step_autonomous_fleet(0.25, {"crop_need": 0.6, "power_available_frac": 0.0})
	t.assert_true(str(fl_hyst.robots["atlas-01"]["assigned_task"]) != "recharge_dock", "blackout (power_available_frac=0) at <25% does not trap on recharge_dock")

	# At 50% battery while on recharge_dock, losing power or disabling charging exits recharge_dock
	fl_hyst.robots["atlas-01"]["battery_wh"] = max_b * 0.50
	fl_hyst.robots["atlas-01"]["assigned_task"] = "recharge_dock"
	fl_hyst.step_autonomous_fleet(0.10, {"crop_need": 0.6, "power_available_frac": 0.0})
	t.assert_true(str(fl_hyst.robots["atlas-01"]["assigned_task"]) != "recharge_dock", "blackout at 50% exits recharge_dock")

	fl_hyst.robots["atlas-01"]["battery_wh"] = max_b * 0.50
	fl_hyst.robots["atlas-01"]["assigned_task"] = "recharge_dock"
	fl_hyst.set_robot_charging("atlas-01", false)
	fl_hyst.step_autonomous_fleet(0.10, {"crop_need": 0.6, "power_available_frac": 1.0})
	t.assert_true(str(fl_hyst.robots["atlas-01"]["assigned_task"]) != "recharge_dock", "charging_enabled=false at 50% exits recharge_dock")

	# When battery hits 0 Wh with can_charge == false, stalls cleanly; resumes recharge as soon as can_charge == true
	fl_hyst.robots["atlas-01"]["battery_wh"] = 0.0
	fl_hyst.set_robot_task("pocketpal-02", "idle", true)
	var stall_res := fl_hyst.step_autonomous_fleet(0.25, {"crop_need": 0.8, "power_available_frac": 0.0})
	t.assert_near(float(stall_res["crop_health_bonus_per_h"]), 0.0, 1e-6, "0 Wh robot emits 0 work bonuses when unable to charge")
	fl_hyst.set_robot_charging("atlas-01", true)
	fl_hyst.step_autonomous_fleet(0.25, {"crop_need": 0.8, "power_available_frac": 1.0})
	t.assert_eq(str(fl_hyst.robots["atlas-01"]["assigned_task"]), "recharge_dock", "0 Wh robot enters recharge_dock as soon as power & charging return")
	t.assert_gt(float(fl_hyst.robots["atlas-01"]["battery_wh"]), 100.0, "recharged once power restored")

	# 3. step_autonomous_fleet with dt_h = 0.0, negative dt_h, NAN, INF
	var fl_dt := RobotFleetSim.new()
	fl_dt.set_robot_task("atlas-01", "tend_crops", true)
	var snap_bat_dt := float(fl_dt.robots["atlas-01"]["battery_wh"])
	for bad_dt in [0.0, -1.0, NAN, INF, -INF]:
		var dt_res := fl_dt.step_autonomous_fleet(bad_dt, {"crop_need": 1.0})
		t.assert_near(float(dt_res["crop_health_bonus_per_h"]), 0.0, 1e-6, "invalid/zero dt_h emits 0 crop bonus")
		t.assert_near(float(dt_res["bioprint_speed_mult"]), 1.0, 1e-6, "invalid/zero dt_h emits 1.0 bioprint mult")
		t.assert_eq(int((dt_res["active_workers_by_task"] as Dictionary)["tend_crops"]), 1, "invalid/zero dt_h still reports active_workers_by_task")
		t.assert_near(float(fl_dt.robots["atlas-01"]["battery_wh"]), snap_bat_dt, 1e-6, "invalid/zero dt_h leaves battery_wh untouched")

	# 4. All 4 biomes including orbital_spin_ring (0.65g) + default BiomeConfig.DEFAULT_BIOME_ID + now_h > 1e12 rejection
	var torques: Dictionary = {}
	var energies: Dictionary = {}
	for bid in ["lunar_south_pole", "martian_lava_tube", "orbital_spin_ring", "earth_underground_fl"]:
		var sb := SettlementSim.new()
		sb.set_biome_scenario(bid)
		var rb := sb.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
		t.assert_true(bool(rb.get("ok", false)), "locomotion_benchmark runs on biome " + bid)
		t.assert_eq(str((rb["run"] as Dictionary)["biome_id"]), bid, "biome_id preserved for " + bid)
		torques[bid] = float(((rb["run"] as Dictionary)["metrics"] as Dictionary)["peak_joint_torque_nm"])
		energies[bid] = float(((rb["run"] as Dictionary)["metrics"] as Dictionary)["energy_wh_per_km"])
	t.assert_true(
		float(torques["lunar_south_pole"]) < float(torques["martian_lava_tube"])
		and float(torques["martian_lava_tube"]) < float(torques["orbital_spin_ring"])
		and float(torques["orbital_spin_ring"]) < float(torques["earth_underground_fl"]),
		"peak_joint_torque_nm strictly ordered across all 4 biomes (lunar < mars < orbital < earth)"
	)
	t.assert_true(
		float(energies["lunar_south_pole"]) < float(energies["martian_lava_tube"])
		and float(energies["martian_lava_tube"]) < float(energies["orbital_spin_ring"])
		and float(energies["orbital_spin_ring"]) < float(energies["earth_underground_fl"]),
		"energy_wh_per_km strictly ordered across all 4 biomes (lunar < mars < orbital < earth)"
	)
	var fl_def := RobotFleetSim.new()
	var def_exp := fl_def.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
	t.assert_eq(str((def_exp["run"] as Dictionary)["biome_id"]), BiomeConfig.DEFAULT_BIOME_ID, "default biome_id uses BiomeConfig.DEFAULT_BIOME_ID")
	t.assert_false(bool(fl_def.run_humanoid_experiment("atlas-01", "locomotion_benchmark", "", 1.0, 2e12).get("ok", true)), "now_h > 1e12 rejected")

	# 5. CSV formula neutralization for +, -, @, \t, \r, \n, leading whitespace before =, and embedded newline
	var fl_csv := RobotFleetSim.new()
	var payloads := [
		["+1+1", "'+1+1"],
		["-2+3", "'-2+3"],
		["@SUM(A1:B2)", "'@SUM(A1:B2)"],
		["\t=1+1", "' =1+1"],
		["\r=1+1", "' =1+1"],
		["\n=CMD", "' =CMD"],
		["  =1+1", "'  =1+1"],
		["Line1\nLine2", "Line1 Line2"],
	]
	for p_pair in payloads:
		fl_csv.robots["atlas-01"]["name"] = str(p_pair[0])
		fl_csv.run_humanoid_experiment("atlas-01", "dexterous_manipulation")
	var csv_out := fl_csv.export_experiment_runs_csv("atlas-01")
	t.assert_false(csv_out.contains("\r"), "CSV output contains zero raw CR bytes")
	var csv_rows := csv_out.strip_edges().split("\n")
	t.assert_eq(csv_rows.size(), payloads.size() + 1, "CSV row count stays exact (no intra-cell newline splitting)")
	for idx in range(payloads.size()):
		var expected_tok := str((payloads[idx] as Array)[1])
		t.assert_contains(csv_rows[idx + 1], "," + expected_tok + ",", "CSV neutralized cell %d -> %s" % [idx, expected_tok])

	# 6. Direct RobotFleetSim.from_save_dict() fail-closed validation on malformed M9 payloads
	var fl_good := RobotFleetSim.new()
	fl_good.set_robot_task("atlas-01", "tend_crops", true)
	fl_good.set_robot_pigments("atlas-01", "sapphire_blue", "golden_blonde")
	fl_good.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
	var good_dict := fl_good.to_save_dict()
	var fl_target := RobotFleetSim.new()
	t.assert_true(fl_target.from_save_dict(good_dict), "direct RobotFleetSim.from_save_dict accepts valid M9 payload")
	var target_snap := JSON.stringify(fl_target.to_save_dict(), "", true)

	var direct_bad: Array[Dictionary] = []
	var db1 := good_dict.duplicate(true)
	(db1["robots"]["atlas-01"] as Dictionary)["assigned_task"] = "bad_task"
	direct_bad.append({"name": "direct_bad_assigned_task", "data": db1})

	var db2 := good_dict.duplicate(true)
	(db2["robots"]["atlas-01"] as Dictionary)["iris_pigment"] = "infrared"
	direct_bad.append({"name": "direct_bad_iris_pigment", "data": db2})

	var db3 := good_dict.duplicate(true)
	(db3["robots"]["atlas-01"] as Dictionary)["hair_pigment"] = "plasma_pink"
	direct_bad.append({"name": "direct_bad_hair_pigment", "data": db3})

	var db4 := good_dict.duplicate(true)
	(db4["robots"]["atlas-01"] as Dictionary)["task_progress"] = NAN
	direct_bad.append({"name": "direct_nan_task_progress", "data": db4})

	var db5 := good_dict.duplicate(true)
	(db5["robots"]["atlas-01"] as Dictionary)["auto_assign"] = 1
	direct_bad.append({"name": "direct_non_bool_auto_assign", "data": db5})

	var db6 := good_dict.duplicate(true)
	((db6["experiment_runs"] as Array)[0] as Dictionary)["robot_name"] = "A".repeat(65)
	direct_bad.append({"name": "direct_oversized_robot_name", "data": db6})

	var db7 := good_dict.duplicate(true)
	((db7["experiment_runs"] as Array)[0] as Dictionary)["summary"] = "S".repeat(513)
	direct_bad.append({"name": "direct_oversized_summary", "data": db7})

	var db8 := good_dict.duplicate(true)
	((db8["experiment_runs"] as Array)[0] as Dictionary)["run_id"] = " ".repeat(60) + "exp-1"
	direct_bad.append({"name": "direct_oversized_raw_run_id", "data": db8})

	var db9 := good_dict.duplicate(true)
	db9["next_experiment_seq"] = 1
	direct_bad.append({"name": "direct_seq_collision", "data": db9})

	for entry in direct_bad:
		t.assert_false(fl_target.from_save_dict(entry["data"]), "RobotFleetSim.from_save_dict rejects: " + str(entry["name"]))
		t.assert_eq(JSON.stringify(fl_target.to_save_dict(), "", true), target_snap, "direct from_save_dict atomic rollback preserved state after " + str(entry["name"]))

	# Verify SettlementSim also rejects oversized robot_name and summary symmetrically
	var sim_len := SettlementSim.new()
	sim_len.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
	var base_len_dict := sim_len.to_save_dict()
	var bad_rname := base_len_dict.duplicate(true)
	(((bad_rname["robots"] as Dictionary)["experiment_runs"] as Array)[0] as Dictionary)["robot_name"] = "R".repeat(65)
	t.assert_false(bool(sim_len.load_save_dict(bad_rname).get("ok", true)), "SettlementSim rejects >64 char experiment robot_name")
	var bad_sum := base_len_dict.duplicate(true)
	(((bad_sum["robots"] as Dictionary)["experiment_runs"] as Array)[0] as Dictionary)["summary"] = "S".repeat(513)
	t.assert_false(bool(sim_len.load_save_dict(bad_sum).get("ok", true)), "SettlementSim rejects >512 char experiment summary")
