extends RefCounted


func run(t: TestHarness) -> void:
	_test_hydroponics_optimal_growth_and_harvest(t)
	_test_hydroponics_step_size_invariance(t)
	_test_hydroponics_rack_scaling(t)
	_test_hydroponics_extreme_unsafe_controls_and_consequences(t)
	_test_drone_fab_prints_filament_spc_and_summary(t)
	_test_nan_and_negative_resilience(t)


func _test_hydroponics_optimal_growth_and_harvest(t: TestHarness) -> void:
	var hydro := HydroponicCropSim.new()
	var hazards := HazardEngine.new()

	t.assert_near(hydro.ppfd_umol, 350.0, 1e-5, "default ppfd_umol == 350")
	t.assert_near(hydro.photoperiod_h, 16.0, 1e-5, "default photoperiod_h == 16")
	t.assert_near(hydro.target_temp_c, 22.0, 1e-5, "default target_temp_c == 22")
	t.assert_near(hydro.target_rh_pct, 62.0, 1e-5, "default target_rh_pct == 62")
	t.assert_near(hydro.irrigation_l_per_h, 6.0, 1e-5, "default irrigation_l_per_h == 6")
	t.assert_near(hydro.salt_ec_ms, 1.8, 1e-5, "default salt_ec_ms == 1.8")
	t.assert_true(hydro.dehumidifier_on, "default dehumidifier_on == true")
	t.assert_eq(hydro.rack_count, 4, "default rack_count == 4")

	# Tetens VPD at 22 C and 62% RH is ~1.004 kPa
	var initial_biomass := hydro.biomass_kg
	var step0 := hydro.step_hours(1.0, 12.0, 1.0, 1.0, hazards, 12.0)
	t.assert_near(hydro.vpd_kpa, 1.004, 0.05, "Tetens VPD at 22C/62% RH near 1.00 kPa")
	t.assert_gt(hydro.biomass_kg, initial_biomass, "optimal settings increase biomass_kg")
	t.assert_eq(hazards.list_active().size(), 0, "optimal settings raise zero hazards")
	t.assert_eq(hydro.visual_tint_state, "healthy", "optimal settings stay healthy")
	t.assert_true(step0 is Dictionary, "step_hours returns Dictionary")

	# Step 72 hours (3 days) through diurnal cycles to verify harvest
	for h in range(72):
		var hod := fposmod(13.0 + float(h), 24.0)
		hydro.step_hours(1.0, hod, 1.0, 1.0, hazards, 13.0 + float(h))

	t.assert_gt(hydro.harvested_food_kg, 0.0, "optimal hydroponics harvests food over 72h")
	t.assert_gt(hydro.crop_health_pct, 90.0, "crop health stays > 90% under optimal conditions")
	t.assert_eq(hydro.visual_tint_state, "healthy", "visual_tint_state remains healthy after harvest cycle")
	t.assert_false(hazards.has_severity("red"), "zero red hazards during optimal 72h run")


func _test_hydroponics_step_size_invariance(t: TestHarness) -> void:
	var h_quarter := HydroponicCropSim.new()
	var h_hourly := HydroponicCropSim.new()
	var h_daily := HydroponicCropSim.new()
	var hazards := HazardEngine.new()

	h_quarter.biomass_kg = 0.0
	h_hourly.biomass_kg = 0.0
	h_daily.biomass_kg = 0.0

	# Verify dark hour (02:00, dt=1.0) produces zero biomass growth
	var dark_step := h_hourly.step_hours(1.0, 2.0, 1.0, 1.0, hazards, 2.0)
	t.assert_near(float(dark_step["biomass_delta_kg"]), 0.0, 1e-6, "dark hour yields 0 biomass growth even at dt=1.0")
	h_hourly.biomass_kg = 0.0
	h_hourly.grime_pct = 0.0

	var kwh_quarter := 0.0
	for i in range(96):
		var hod := fposmod(float(i) * 0.25, 24.0)
		var res := h_quarter.step_hours(0.25, hod, 1.0, 1.0, hazards, float(i) * 0.25)
		kwh_quarter += float(res["electrical_kw"]) * 0.25

	var kwh_hourly := 0.0
	for i in range(24):
		var hod := fposmod(float(i), 24.0)
		var res := h_hourly.step_hours(1.0, hod, 1.0, 1.0, hazards, float(i))
		kwh_hourly += float(res["electrical_kw"]) * 1.0

	var daily_res := h_daily.step_hours(24.0, 0.0, 1.0, 1.0, hazards, 0.0)
	var kwh_daily := float(daily_res["electrical_kw"]) * 24.0
	var kwh_est := h_daily.estimate_electrical_kw(0.0, 24.0) * 24.0

	t.assert_near(h_quarter.biomass_kg, h_hourly.biomass_kg, 0.02, "96x0.25h vs 24x1.0h biomass invariance")
	t.assert_near(h_daily.biomass_kg, h_quarter.biomass_kg, 0.02, "1x24h vs 96x0.25h biomass invariance")
	t.assert_near(kwh_quarter, kwh_hourly, 1e-3, "96x0.25h vs 24x1.0h electrical energy invariance")
	t.assert_near(kwh_daily, kwh_quarter, 1e-3, "1x24h vs 96x0.25h electrical energy invariance")
	t.assert_near(kwh_est, kwh_daily, 1e-3, "estimate_electrical_kw matches step_hours LED power")


func _test_hydroponics_rack_scaling(t: TestHarness) -> void:
	var hydro := HydroponicCropSim.new()

	hydro.rack_count = 4
	var kw_4 := hydro.compute_electrical_load_kw(12.0)
	var water_4 := hydro.compute_water_demand_l(1.0)
	t.assert_gt(kw_4, 0.0, "4 racks draw positive electrical load")
	t.assert_gt(water_4, 0.0, "4 racks demand positive water")

	hydro.rack_count = 8
	var kw_8 := hydro.compute_electrical_load_kw(12.0)
	var water_8 := hydro.compute_water_demand_l(1.0)
	t.assert_near(kw_8, kw_4 * 2.0, 1e-4, "8 racks draw 2x electrical load of 4 racks")
	t.assert_near(water_8, water_4 * 2.0, 1e-4, "8 racks demand 2x water of 4 racks")

	hydro.rack_count = 0
	t.assert_near(hydro.compute_electrical_load_kw(12.0), 0.0, 1e-6, "0 racks draw 0 kW")
	t.assert_near(hydro.compute_water_demand_l(1.0), 0.0, 1e-6, "0 racks demand 0 L")


func _test_hydroponics_extreme_unsafe_controls_and_consequences(t: TestHarness) -> void:
	# Review Focus #3: NO artificial safety lockouts on set_controls
	var hydro := HydroponicCropSim.new()
	var hazards := HazardEngine.new()
	hydro.set_controls(42.0, 95.0, 1500.0, 8.0, false)
	t.assert_near(hydro.target_temp_c, 42.0, 1e-5, "unsafe target_temp_c=42 stored verbatim")
	t.assert_near(hydro.target_rh_pct, 95.0, 1e-5, "unsafe target_rh_pct=95 stored verbatim")
	t.assert_near(hydro.ppfd_umol, 1500.0, 1e-5, "unsafe ppfd_umol=1500 stored verbatim")
	t.assert_near(hydro.salt_ec_ms, 8.0, 1e-5, "unsafe salt_ec_ms=8.0 stored verbatim")
	t.assert_false(hydro.dehumidifier_on, "dehumidifier_on=false stored verbatim")

	# Heat + dry irrigation extreme scenario
	var hot_dry := HydroponicCropSim.new()
	var hd_hazards := HazardEngine.new()
	hot_dry.target_temp_c = 45.0
	hot_dry.irrigation_l_per_h = 0.0

	for i in range(8):
		hot_dry.step_hours(1.0, 12.0, 1.0, 1.0, hd_hazards, float(i))

	t.assert_true(hot_dry.crop_health_pct < 60.0, "45C + 0 irrigation severely drops crop_health_pct")
	t.assert_true(
		hot_dry.visual_tint_state == "wilted" or hot_dry.visual_tint_state == "burned",
		"extreme heat+dry sets visual_tint_state to wilted or burned"
	)
	t.assert_true(hd_hazards.has_severity("red"), "extreme heat+dry raises red hazard")
	t.assert_true(hd_hazards.has_hazard("crop_heat_stress"), "crop_heat_stress hazard raised")
	t.assert_true(hd_hazards.has_hazard("crop_irrigation_dry"), "crop_irrigation_dry hazard raised")
	t.assert_true(hot_dry.crop_health_pct >= 0.0 and not is_nan(hot_dry.crop_health_pct), "crop_health_pct finite >= 0")
	t.assert_true(hot_dry.salt_a_kg >= 0.0 and hot_dry.salt_b_kg >= 0.0, "salt stocks >= 0")
	t.assert_true(hot_dry.biomass_kg >= 0.0 and not is_inf(hot_dry.biomass_kg), "biomass_kg finite >= 0")

	# Slow recovery when restored (never instant jump to 100%)
	var damaged_health := hot_dry.crop_health_pct
	hot_dry.set_controls(22.0, 62.0, 350.0, 1.8, true, 6.0)
	for i in range(6):
		hot_dry.step_hours(1.0, 12.0, 1.0, 1.0, hd_hazards, 10.0 + float(i))
	t.assert_gt(hot_dry.crop_health_pct, damaged_health, "health slowly recovers under safe settings")
	t.assert_true(hot_dry.crop_health_pct < 95.0, "recovery is gradual, not instant 100%")

	# replant_racks() recovers cleanly
	hot_dry.replant_racks()
	t.assert_near(hot_dry.crop_health_pct, 100.0, 1e-5, "replant_racks restores crop_health_pct to 100")
	t.assert_eq(hot_dry.visual_tint_state, "healthy", "replant_racks restores healthy tint")

	# Salt EC burn check
	var burn_sim := HydroponicCropSim.new()
	var burn_hazards := HazardEngine.new()
	burn_sim.salt_ec_ms = 7.5
	for i in range(6):
		burn_sim.step_hours(1.0, 12.0, 1.0, 1.0, burn_hazards, float(i))
	t.assert_true(burn_hazards.has_hazard("crop_nutrient_burn"), "salt_ec_ms=7.5 triggers crop_nutrient_burn")
	t.assert_true(burn_sim.crop_health_pct < 90.0, "nutrient burn reduces crop health")

	# Dehumidifier off mold risk check
	var mold_sim := HydroponicCropSim.new()
	var mold_hazards := HazardEngine.new()
	mold_sim.dehumidifier_on = false
	for i in range(8):
		mold_sim.step_hours(1.0, 12.0, 1.0, 1.0, mold_hazards, float(i))
	t.assert_gt(mold_sim.actual_rh_pct, 78.0, "dehumidifier_on=false raises actual_rh_pct")
	t.assert_true(mold_hazards.has_hazard("crop_mold_risk"), "dehumidifier_on=false triggers crop_mold_risk")

	# Cleaning and tending helpers
	mold_sim.grime_pct = 60.0
	mold_sim.apply_cleaning(40.0)
	t.assert_near(mold_sim.grime_pct, 20.0, 1e-4, "apply_cleaning reduces grime_pct")
	var pre_tend := hot_dry.crop_health_pct
	hot_dry.crop_health_pct = 75.0
	var gained := hot_dry.apply_tending(1.0)
	t.assert_gt(gained, 0.0, "apply_tending yields positive health boost")
	t.assert_gt(hot_dry.crop_health_pct, 75.0, "apply_tending raises crop_health_pct")
	hot_dry.crop_health_pct = pre_tend


func _test_drone_fab_prints_filament_spc_and_summary(t: TestHarness) -> void:
	var fab := DroneFabSim.new()
	var hazards := HazardEngine.new()

	t.assert_eq(fab.printer_count, 2, "default printer_count == 2")
	t.assert_near(fab.pla_spool_g, 1000.0, 1e-4, "starts with 1000g PLA spool")
	t.assert_near(fab.petg_spool_g, 1000.0, 1e-4, "starts with 1000g PETG spool")
	t.assert_near(fab.weekly_fab_hours_cap, 80.652354, 1e-4, "weekly_fab_hours_cap matches oce_fab_hours_per_week anchor")

	var catalog := fab.get_part_catalog()
	t.assert_near(float(catalog["flex_test_bars"]["mass_g"]), 7.47, 1e-3, "flex_test_bars PLA mass matches catalog")
	t.assert_near(float(catalog["fit_gauge"]["mass_g"]), 4.68, 1e-3, "fit_gauge PLA mass matches catalog")

	t.assert_true(fab.queue_part("tag_enclosure"), "queue_part tag_enclosure succeeds")
	t.assert_false(fab.queue_part("nonexistent_part"), "queue_part rejects unknown part")

	var mid_res := fab.step_hours(0.5, 1.0, 0.0, hazards, 1.0)
	t.assert_true(mid_res is Dictionary, "step_hours returns Dictionary")
	t.assert_eq(str(fab.active_job.get("part_id", "")), "tag_enclosure", "active job is tag_enclosure")
	var p1 := float(fab.active_job.get("progress_pct", 0.0))
	t.assert_near(p1, (1800.0 / 4793.0) * 100.0, 0.2, "0.5h advances 4793s tag_enclosure accurately")
	t.assert_gt(fab.compute_electrical_load_kw(), 0.2, "printing draws electrical load")

	var summary1 := fab.get_status_summary()
	t.assert_contains(summary1, "tag_enclosure", "summary includes active part name")

	var mid_res2 := fab.step_hours(0.25, 1.0, 0.0, hazards, 1.5)
	t.assert_true(mid_res2 is Dictionary, "second step returns Dictionary")
	var p2 := float(fab.active_job.get("progress_pct", 0.0))
	t.assert_gt(p2, p1, "subsequent step advances progress_pct")
	var summary2 := fab.get_status_summary()
	t.assert_true(summary1 != summary2, "get_status_summary updates dynamically with progress")

	# Finish tag_enclosure (4793s == 1.3314h total, 0.75h already elapsed)
	fab.step_hours(1.0, 1.0, 0.0, hazards, 2.5)
	t.assert_near(fab.pla_spool_g, 1000.0 - 13.33, 1e-2, "tag_enclosure deducts exact 13.33g PLA")
	t.assert_eq(fab.spc_pass_count, 1, "completed clean tag_enclosure increments spc_pass_count")
	t.assert_eq(fab.completed_parts.size(), 1, "completed_parts records tag_enclosure")

	# Queue and finish thrust_stand (36.16g PETG, 10564s == 2.9344h)
	t.assert_true(fab.queue_part("thrust_stand"), "queue_part thrust_stand succeeds")
	fab.step_hours(3.5, 1.0, 0.0, hazards, 6.0)
	t.assert_near(fab.petg_spool_g, 1000.0 - 36.16, 1e-2, "thrust_stand deducts exact 36.16g PETG")
	t.assert_eq(fab.spc_pass_count, 2, "completed clean thrust_stand increments spc_pass_count")

	# Brownout/maintenance causes SPC reject
	fab.queue_part("flex_test_bars")
	fab.step_hours(0.5, 0.3, 0.0, hazards, 7.0)
	fab.step_hours(1.0, 1.0, 0.0, hazards, 8.0)
	t.assert_eq(fab.spc_reject_count, 1, "brownout during print triggers SPC reject")
	t.assert_true(hazards.has_hazard("drone_spc_reject"), "SPC reject raises drone_spc_reject hazard")

	# Filament exhaustion clamps >= 0 and raises hazard
	fab.pla_spool_g = 2.0
	fab.queue_part("tag_enclosure")
	fab.step_hours(2.0, 1.0, 0.0, hazards, 10.0)
	t.assert_near(fab.pla_spool_g, 0.0, 1e-6, "pla_spool_g clamps cleanly at 0.0")
	t.assert_true(hazards.has_hazard("drone_filament_empty"), "empty PLA spool raises drone_filament_empty")


func _test_nan_and_negative_resilience(t: TestHarness) -> void:
	var hydro := HydroponicCropSim.new()
	var fab := DroneFabSim.new()
	var hazards := HazardEngine.new()

	hydro.set_controls(NAN, -10.0, NAN, -5.0, true, -2.0)
	var h_res := hydro.step_hours(-1.0, NAN, NAN, -0.5, hazards, NAN)
	t.assert_false(is_nan(hydro.target_temp_c) or is_inf(hydro.target_temp_c), "hydro target_temp_c survives NaN")
	t.assert_true(hydro.crop_health_pct >= 0.0 and not is_nan(hydro.crop_health_pct), "hydro health finite >= 0")
	t.assert_true(h_res is Dictionary, "hydro handles negative dt_h safely")

	var f_res := fab.step_hours(-1.0, NAN, -3.0, hazards, NAN)
	t.assert_true(f_res is Dictionary, "fab handles negative dt_h and NaN safely")
	t.assert_true(fab.pla_spool_g >= 0.0 and not is_nan(fab.pla_spool_g), "fab pla_spool_g finite >= 0")
