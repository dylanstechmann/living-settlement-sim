extends RefCounted


func run(t: TestHarness) -> void:
	_test_power_water_fission_and_biome_solar(t)
	_test_biome_aware_weather_sequences(t)
	_test_settlement_biome_switching_and_fission_failover(t)
	_test_dialogue_router_m3_m4_reports_and_llm_helpers(t)
	_test_save_v1_v2_v3_migration_and_save_v4_atomic_rollback(t)


func _assert_ascii_only(t: TestHarness, text: String, label: String) -> void:
	for i in range(text.length()):
		var code := text.unicode_at(i)
		if code != 10 and code != 13 and (code < 32 or code > 126):
			t.fail("non-ASCII character (code %d) in %s: %s" % [code, label, text])
			return
	t.assert_true(not text.is_empty(), "%s is non-empty ASCII" % label)


func _test_power_water_fission_and_biome_solar(t: TestHarness) -> void:
	var pw := PowerWaterThermalSim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()
	weather.set_regime("clear")

	# 1) Default Earth call (trailing optional args omitted) remains 100% backward-compatible
	pw.battery_capacity_kwh = 140.0
	pw.battery_soc_kwh = 70.0
	var earth_res := pw.step_hours(1.0, {"electrical_kw": 5.0, "water_l": 0.0}, weather, hazards, 12.0)
	t.assert_near(pw.last_fission_kw, 0.0, 1e-6, "Earth default last_fission_kw == 0.0")
	t.assert_near(float(earth_res.get("fission_kw", -1.0)), 0.0, 1e-6, "Earth step returns fission_kw == 0.0")
	t.assert_false(pw.blackout_active, "Earth nominal step blackout_active == false")
	var earth_solar_kwh := float(earth_res["solar_kwh"])
	t.assert_near(earth_solar_kwh, 20.0, 1e-4, "Earth clear noon solar == 20.0 kWh")

	# 2) Biome solar multiplier scales solar cleanly (Lunar 0.45x vs Orbital 1.25x vs 0.0)
	var pw_lunar := PowerWaterThermalSim.new()
	pw_lunar.battery_capacity_kwh = 1422.59
	pw_lunar.battery_soc_kwh = 800.0
	pw_lunar.battery_floor_kwh = 355.0
	var lunar_noon := pw_lunar.step_hours(1.0, {"electrical_kw": 10.0, "water_l": 0.0}, weather, HazardEngine.new(), 12.0, 43.0, 0.45)
	t.assert_near(float(lunar_noon["solar_kwh"]), 9.0, 1e-4, "Lunar 0.45x noon solar == 9.0 kWh")
	t.assert_near(float(lunar_noon.get("fission_kw", 0.0)), 43.0, 1e-4, "Lunar fission_kw == 43.0 kWe")
	t.assert_near(pw_lunar.last_fission_kw, 43.0, 1e-4, "PowerWaterThermalSim.last_fission_kw == 43.0")
	t.assert_gt(pw_lunar.battery_soc_kwh, 800.0, "43 kWe fission charges 1422.59 kWh battery pack")
	t.assert_near(float(lunar_noon["shed_kwh"]), 0.0, 1e-6, "zero load shed under 43 kWe fission")

	var lhs := float(lunar_noon["solar_kwh"]) + float(lunar_noon.get("fission_kwh", 0.0)) + float(lunar_noon["gen_kwh"]) + float(lunar_noon["batt_discharge_kwh"])
	var rhs := float(lunar_noon["served_kwh"]) + float(lunar_noon["batt_charge_kwh"]) + float(lunar_noon["curtailed_kwh"])
	t.assert_near(lhs, rhs, 1e-4, "fission + solar bus energy conservation holds")

	# 3) Midnight fission SCRAM (external_fission_kw = 0.0) forces genuine Li-ion battery discharge
	var soc_before_scram := pw_lunar.battery_soc_kwh
	var scram_res := pw_lunar.step_hours(2.0, {"electrical_kw": 12.0, "water_l": 0.0}, weather, HazardEngine.new(), 0.0, 0.0, 0.45)
	t.assert_near(pw_lunar.last_fission_kw, 0.0, 1e-6, "SCRAM sets last_fission_kw == 0.0")
	t.assert_near(float(scram_res["solar_kwh"]), 0.0, 1e-6, "midnight solar == 0.0")
	t.assert_near(float(scram_res["batt_discharge_kwh"]), 24.0, 1e-4, "2h x 12 kW SCRAM served by Li-ion battery")
	t.assert_true(pw_lunar.battery_soc_kwh < soc_before_scram - 20.0, "SCRAM genuinely discharges Li-ion battery SoC")
	t.assert_near(float(scram_res["shed_kwh"]), 0.0, 1e-6, "failover pack prevents load shed during SCRAM")
	t.assert_false(pw_lunar.blackout_active, "failover pack keeps blackout_active == false")

	# 4) Orbital 1.25x solar multiplier boosts noon solar above Earth baseline
	var pw_orb := PowerWaterThermalSim.new()
	var orb_noon := pw_orb.step_hours(1.0, {"electrical_kw": 5.0, "water_l": 0.0}, weather, HazardEngine.new(), 12.0, 43.0, 1.25)
	t.assert_near(float(orb_noon["solar_kwh"]), 25.0, 1e-4, "Orbital 1.25x noon solar == 25.0 kWh")

	# 5) NaN/Inf biome_solar_mult & external_fission_kw sanitized safely
	var nan_res := pw_orb.step_hours(1.0, {"electrical_kw": 5.0, "water_l": 0.0}, weather, HazardEngine.new(), 12.0, NAN, INF)
	t.assert_true(is_finite(float(nan_res["solar_kwh"])) and is_finite(pw_orb.last_fission_kw), "NaN/Inf fission and solar mult stay finite")


func _test_biome_aware_weather_sequences(t: TestHarness) -> void:
	var weather := WeatherEngine.new()

	# 1) get_available_sequences() includes all 5 sequence IDs
	var seqs: Array[String] = weather.get_available_sequences()
	for expected_id in ["clear", "storm_3d_fl", "heatwave_3d", "mars_dust_72h", "lunar_eclipse_24h"]:
		t.assert_contains(seqs, expected_id, "get_available_sequences() contains " + expected_id)

	# 2) mars_dust_72h: 72h regional dust storm with solar 0.15..0.28, wind 55..85 kph, 0 rain, -48..-62 C, delivery delay + dust alert, recovery at 72h
	t.assert_true(weather.set_sequence("mars_dust_72h", 0.0), "set_sequence('mars_dust_72h') succeeds")
	t.assert_eq(weather.active_sequence_id, "mars_dust_72h", "active_sequence_id == mars_dust_72h")
	t.assert_near(weather.sequence_duration_h, 72.0, 1e-4, "mars_dust_72h duration == 72h")

	for sample_h in [12.0, 36.0, 60.0]:
		var st := weather.step_sequence(sample_h)
		t.assert_true(bool(st.get("active", false)), "mars_dust_72h active at %.1fh" % sample_h)
		var sf := weather.regime_solar_factor()
		t.assert_true(sf >= 0.15 - 1e-4 and sf <= 0.28 + 1e-4, "mars_dust_72h solar_factor in [0.15, 0.28] at %.1fh (got %.3f)" % [sample_h, sf])
		var wk := weather.wind_kph()
		t.assert_true(wk >= 55.0 - 1e-4 and wk <= 85.0 + 1e-4, "mars_dust_72h wind_kph in [55, 85] at %.1fh (got %.1f)" % [sample_h, wk])
		t.assert_near(weather.rainfall_mm_h(), 0.0, 1e-6, "mars_dust_72h rainfall_mm_h == 0.0 at %.1fh" % sample_h)
		t.assert_near(weather.rain_intensity(), 0.0, 1e-6, "mars_dust_72h rain_intensity == 0.0 at %.1fh" % sample_h)
		var tc := weather.ambient_temp_c(12.0)
		t.assert_true(tc >= -62.0 - 1e-4 and tc <= -48.0 + 1e-4, "mars_dust_72h ambient_temp_c in [-62, -48] at %.1fh (got %.1f)" % [sample_h, tc])
		t.assert_true(weather.is_delivery_delayed(), "mars_dust_72h delays deliveries at %.1fh" % sample_h)
		t.assert_true(weather.is_dust_alert(), "mars_dust_72h raises dust alert at %.1fh" % sample_h)

	# Save/load round-trip mid-Mars dust storm
	weather.step_sequence(36.0)
	var mars_saved := weather.to_save_dict()
	var w_mars_load := WeatherEngine.new()
	t.assert_true(w_mars_load.from_save_dict(mars_saved), "WeatherEngine.from_save_dict loads mars_dust_72h")
	t.assert_eq(w_mars_load.active_sequence_id, "mars_dust_72h", "restored mars_dust_72h id")
	t.assert_true(w_mars_load.is_dust_alert(), "restored mars_dust_72h dust alert")

	# Recovery after 72h
	var mars_done := weather.step_sequence(72.0)
	t.assert_false(bool(mars_done.get("active", true)), "mars_dust_72h clears at 72.0h")
	t.assert_eq(weather.active_sequence_id, "", "mars_dust_72h active_sequence_id cleared")
	t.assert_eq(weather.regime, "clear", "mars_dust_72h recovers to clear")
	t.assert_near(weather.regime_solar_factor(), 1.0, 1e-4, "solar factor recovers to 1.0 after mars_dust_72h")
	t.assert_false(weather.is_dust_alert(), "dust alert clears after mars_dust_72h")
	t.assert_false(weather.is_delivery_delayed(), "delivery delay clears after mars_dust_72h")

	# 3) lunar_eclipse_24h: 24h shadow drop (solar=0, wind=0, rain=0, ambient=-170 C, return after 24h)
	t.assert_true(weather.set_sequence("lunar_eclipse_24h", 10.0), "set_sequence('lunar_eclipse_24h', 10.0) succeeds")
	t.assert_eq(weather.active_sequence_id, "lunar_eclipse_24h", "active_sequence_id == lunar_eclipse_24h")
	t.assert_near(weather.sequence_duration_h, 24.0, 1e-4, "lunar_eclipse_24h duration == 24h")

	var ecl_mid := weather.step_sequence(12.0)
	t.assert_true(bool(ecl_mid.get("active", false)), "lunar_eclipse_24h active at 12.0h (local noon)")
	t.assert_near(weather.regime_solar_factor(), 0.0, 1e-6, "lunar_eclipse_24h solar_factor == 0.0")
	t.assert_near(weather.solar_multiplier(12.0), 0.0, 1e-6, "lunar_eclipse_24h solar_multiplier(12.0) == 0.0")
	t.assert_near(weather.wind_kph(), 0.0, 1e-6, "lunar_eclipse_24h wind_kph == 0.0")
	t.assert_near(weather.rainfall_mm_h(), 0.0, 1e-6, "lunar_eclipse_24h rainfall_mm_h == 0.0")
	t.assert_near(weather.ambient_temp_c(12.0), -170.0, 1e-4, "lunar_eclipse_24h ambient_temp_c == -170.0 C")

	# Save/load round-trip mid-lunar eclipse
	var ecl_saved := weather.to_save_dict()
	var w_ecl_load := WeatherEngine.new()
	t.assert_true(w_ecl_load.from_save_dict(ecl_saved), "WeatherEngine.from_save_dict loads lunar_eclipse_24h")
	t.assert_eq(w_ecl_load.active_sequence_id, "lunar_eclipse_24h", "restored lunar_eclipse_24h id")
	t.assert_near(w_ecl_load.ambient_temp_c(12.0), -170.0, 1e-4, "restored lunar_eclipse_24h temp -170 C")

	# Clean return after 24h (10.0 + 24.0 = 34.0h)
	var ecl_done := weather.step_sequence(34.0)
	t.assert_false(bool(ecl_done.get("active", true)), "lunar_eclipse_24h clears after 24h")
	t.assert_eq(weather.active_sequence_id, "", "lunar_eclipse_24h active_sequence_id cleared")
	t.assert_near(weather.solar_multiplier(12.0), 1.0, 1e-4, "noon solar recovers after lunar_eclipse_24h")

	# set_sequence("clear") clears cleanly, invalid sequence rejected
	t.assert_true(weather.set_sequence("storm_3d_fl", 0.0), "set_sequence('storm_3d_fl') works")
	t.assert_true(weather.set_sequence("clear", 0.0), "set_sequence('clear') clears active sequence")
	t.assert_eq(weather.active_sequence_id, "", "set_sequence('clear') leaves active_sequence_id empty")
	t.assert_false(weather.set_sequence("jupiter_great_red_spot", 0.0), "unknown sequence rejected by set_sequence")


func _test_settlement_biome_switching_and_fission_failover(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	t.assert_eq(sim.biome_id, "earth_underground_fl", "SettlementSim defaults to earth_underground_fl")
	t.assert_true(sim.offworld_eclss is OffWorldEclssSim, "SettlementSim owns OffWorldEclssSim")
	t.assert_near(sim.power_water.battery_capacity_kwh, 140.0, 1e-3, "Earth default battery capacity == 140.0 kWh")

	# Reject unknown biome cleanly without mutating live state
	var bad_biome := sim.set_biome_scenario("venus_cloud_city")
	t.assert_false(bool(bad_biome.get("ok", true)), "unknown biome rejected")
	t.assert_eq(str(bad_biome.get("error", "")), "unknown_biome", "unknown biome error == unknown_biome")
	t.assert_eq(sim.biome_id, "earth_underground_fl", "failed switch preserves biome_id")

	# 1) Switch to Lunar South Pole -> 43 kWe fission, 200 K sink, 1422.59 kWh battery buffer
	var ratio_before := sim.power_water.battery_soc_kwh / sim.power_water.battery_capacity_kwh
	var lunar_res := sim.set_biome_scenario("lunar_south_pole")
	t.assert_true(bool(lunar_res.get("ok", false)), "set_biome_scenario('lunar_south_pole') succeeds")
	t.assert_eq(sim.biome_id, "lunar_south_pole", "biome_id updated to lunar_south_pole")
	t.assert_near(sim.power_water.battery_capacity_kwh, 1422.59, 0.05, "lunar battery buffer == 1422.59 kWh")
	t.assert_near(sim.power_water.battery_soc_kwh / sim.power_water.battery_capacity_kwh, ratio_before, 1e-3, "lunar switch preserves SoC ratio")
	t.assert_near(sim.offworld_eclss.fission_output_kwe, 43.0, 1e-4, "lunar fission_output_kwe == 43.0")
	t.assert_near(sim.offworld_eclss.sink_temp_k, 200.0, 1e-4, "lunar sink_temp_k == 200 K")

	# Nominal lunar step at midnight (0..2h): 43 kWe fission sustains bus & charges Li-ion pack
	var soc_lunar_0 := sim.power_water.battery_soc_kwh
	var lunar_step := sim.step_hours(2.0)
	t.assert_near(sim.power_water.last_fission_kw, 43.0, 1e-4, "lunar step feeds 43 kWe fission into PowerWaterThermalSim")
	t.assert_gt(sim.power_water.battery_soc_kwh, soc_lunar_0 + 20.0, "lunar 43 kWe fission charges Li-ion failover pack")
	t.assert_false(sim.power_water.blackout_active, "no blackout on nominal lunar fission")
	t.assert_true(lunar_step.has("offworld_eclss"), "step summary includes offworld_eclss telemetry")

	# Reactor SCRAM on Lunar South Pole shifts load cleanly onto Li-ion failover pack
	var scram_ctrl := sim.offworld_eclss.set_controls({"scram_test_active": true})
	t.assert_true(bool(scram_ctrl.get("ok", false)), "SCRAM control enabled on lunar_south_pole")
	var soc_before_scram := sim.power_water.battery_soc_kwh
	sim.step_hours(2.0) # 2.0h..4.0h (still midnight/pre-dawn, 0 solar)
	t.assert_near(sim.offworld_eclss.fission_output_kwe, 0.0, 1e-6, "SCRAM drops offworld_eclss fission to 0.0 kWe")
	t.assert_near(sim.power_water.last_fission_kw, 0.0, 1e-6, "SCRAM drops PowerWaterThermalSim fission to 0.0 kWe")
	t.assert_true(sim.power_water.battery_soc_kwh < soc_before_scram - 5.0, "SCRAM shifts load onto Li-ion buffer cleanly")
	t.assert_false(sim.power_water.blackout_active, "Li-ion buffer prevents blackout during 2h SCRAM")
	t.assert_true(sim.hazards.has_hazard("eclss_fission_scram"), "SCRAM raises eclss_fission_scram hazard")

	# 2) Switch to Martian Lava Tube -> 240 K sink, 1422.33 kWh buffer, Mars dust storm sequence
	var mars_res := sim.set_biome_scenario("martian_lava_tube")
	t.assert_true(bool(mars_res.get("ok", false)), "set_biome_scenario('martian_lava_tube') succeeds")
	t.assert_eq(sim.biome_id, "martian_lava_tube", "biome_id == martian_lava_tube")
	t.assert_near(sim.power_water.battery_capacity_kwh, 1422.33, 0.05, "mars battery buffer == 1422.33 kWh")
	t.assert_near(sim.offworld_eclss.sink_temp_k, 240.0, 1e-4, "mars sink_temp_k == 240 K")
	t.assert_near(sim.offworld_eclss.fission_output_kwe, 43.0, 1e-4, "mars fission_output_kwe == 43.0")
	t.assert_false(sim.hazards.has_hazard("eclss_fission_scram"), "switching biome clears stale lunar SCRAM hazard")

	t.assert_true(sim.weather.set_sequence("mars_dust_72h", sim.clock.sim_hours), "start mars_dust_72h on Mars")
	sim.step_hours(1.0)
	t.assert_true(sim.hazards.has_hazard("mars_dust_storm"), "mars_dust_72h raises amber mars_dust_storm hazard")
	var mars_rad_req := sim.offworld_eclss.radiator_required_m2

	# 3) Switch to Orbital Spin-Ring -> 50 K sink (strictly smaller radiator required than Mars 240 K), clears stale Mars dust storm
	var orb_res := sim.set_biome_scenario("orbital_spin_ring")
	t.assert_true(bool(orb_res.get("ok", false)), "set_biome_scenario('orbital_spin_ring') succeeds")
	t.assert_eq(sim.biome_id, "orbital_spin_ring", "biome_id == orbital_spin_ring")
	t.assert_near(sim.power_water.battery_capacity_kwh, 1422.59, 0.05, "orbital battery buffer == 1422.59 kWh")
	t.assert_near(sim.offworld_eclss.sink_temp_k, 50.0, 1e-4, "orbital sink_temp_k == 50 K")
	t.assert_eq(sim.weather.active_sequence_id, "", "switching from Mars to Orbital clears stale mars_dust_72h")
	t.assert_false(sim.hazards.has_hazard("mars_dust_storm"), "switching to Orbital clears mars_dust_storm hazard")
	sim.step_hours(1.0)
	t.assert_gt(mars_rad_req, sim.offworld_eclss.radiator_required_m2, "Mars 240 K requires strictly more radiator area than Orbital 50 K")

	# 4) Return to Earth Underground FL -> 140 kWh buffer, 0 fission, clears all off-world ECLSS hazards
	sim.offworld_eclss.set_controls({"vent_valve_open": true, "radiator_area_m2": 15.0})
	sim.step_hours(2.0)
	t.assert_true(sim.hazards.has_hazard("eclss_cabin_depressurization"), "off-world depressurization hazard active before Earth switch")

	var earth_back := sim.set_biome_scenario("earth_underground_fl")
	t.assert_true(bool(earth_back.get("ok", false)), "switch back to earth_underground_fl succeeds")
	t.assert_near(sim.power_water.battery_capacity_kwh, 140.0, 1e-3, "Earth switch restores 140.0 kWh battery capacity")
	t.assert_near(sim.offworld_eclss.fission_output_kwe, 0.0, 1e-6, "Earth switch zeroes fission_output_kwe")
	t.assert_near(sim.power_water.last_fission_kw, 0.0, 1e-6, "Earth switch zeroes power_water.last_fission_kw")
	for hid in OffWorldEclssSim.ECLSS_HAZARD_IDS:
		t.assert_false(sim.hazards.has_hazard(hid), "Earth switch clears ECLSS hazard: " + hid)
	sim.step_hours(1.0)
	t.assert_near(sim.power_water.last_fission_kw, 0.0, 1e-6, "Earth tick keeps fission at 0.0 kWe")


func _test_dialogue_router_m3_m4_reports_and_llm_helpers(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.set_biome_scenario("lunar_south_pole")
	sim.offworld_eclss.set_controls({
		"architecture_id": "sabatier_plus_ch4_pyrolysis_mode_a",
		"target_o2_recovery_pct": 75.0,
		"radiator_area_m2": 110.0,
	})
	sim.step_hours(2.0)

	# 1) Live ECLSS / Biome dialogue report
	var r_eclss := sim.send_robot_message("atlas-01", "Check O2 closure and fission reactor status")
	t.assert_eq(str(r_eclss.get("tool_called", "")), "report_lab_metrics", "ECLSS query routes to report_lab_metrics")
	t.assert_eq(str((r_eclss.get("tool_args", {}) as Dictionary).get("lab", "")), "eclss", "ECLSS query targets lab == eclss")
	var eclss_reply := str(r_eclss.get("reply", ""))
	_assert_ascii_only(t, eclss_reply, "eclss reply")
	t.assert_contains(eclss_reply, "Lunar South Pole", "ECLSS reply reports biome title")
	t.assert_contains(eclss_reply, "1.62", "ECLSS reply reports gravity m/s2")
	t.assert_contains(eclss_reply, "75.0%", "ECLSS reply reports O2 recovery %")
	t.assert_contains(eclss_reply, "sabatier_plus_ch4_pyrolysis_mode_a", "ECLSS reply reports architecture")
	t.assert_contains(eclss_reply, "101.3 kPa", "ECLSS reply reports cabin pressure kPa")
	t.assert_contains(eclss_reply, "CO2", "ECLSS reply reports CO2 ppm")
	t.assert_contains(eclss_reply, "43.0 kWe", "ECLSS reply reports fission kWe")
	t.assert_contains(eclss_reply.to_lower(), "radiator", "ECLSS reply reports radiator margin")
	var eclss_tr: Dictionary = r_eclss.get("tool_result", {})
	t.assert_true(bool(eclss_tr.get("ok", false)), "ECLSS tool_result.ok == true")
	t.assert_near(float(eclss_tr.get("fission_output_kwe", 0.0)), 43.0, 1e-3, "ECLSS tool_result has fission_output_kwe")

	# Direct "biome" lab alias works too
	var r_biome_alias := sim.dialogue.execute_tool("atlas-01", "report_lab_metrics", {"lab": "biome"}, {"sim": sim})
	t.assert_true(bool((r_biome_alias.get("tool_result", {}) as Dictionary).get("ok", false)), "report_lab_metrics(lab='biome') succeeds")
	t.assert_contains(str(r_biome_alias.get("reply", "")), "Lunar South Pole", "biome alias reports live biome title")

	# Habitat / air pressure queries route to eclss while nozzle/water pressure do not hijack
	var r_hab_p := sim.dialogue.parse_and_route("atlas-01", "check habitat pressure", {"sim": sim})
	t.assert_eq(str((r_hab_p.get("tool_args", {}) as Dictionary).get("lab", "")), "eclss", "habitat pressure query routes to eclss")
	var r_air_p := sim.dialogue.parse_and_route("atlas-01", "what is the air pressure", {"sim": sim})
	t.assert_eq(str((r_air_p.get("tool_args", {}) as Dictionary).get("lab", "")), "eclss", "air pressure query routes to eclss")
	var r_water_p := sim.dialogue.parse_and_route("atlas-01", "check water pressure", {"sim": sim})
	t.assert_eq(str((r_water_p.get("tool_args", {}) as Dictionary).get("lab", "")), "power_water", "water pressure query still routes to power_water")

	# 2) Live MuJoCo Soft-Contact bench dialogue report (nominal + overload)
	sim.soft_contact.select_bench("bioprint_gripper_bench")
	sim.soft_contact.set_command(6.0, 0.5, 1.0)
	sim.soft_contact.step_analytical(15, sim.hazards, sim.clock.sim_hours)

	var r_sc_nom := sim.send_robot_message("atlas-01", "Check MuJoCo soft-contact bench")
	t.assert_eq(str(r_sc_nom.get("tool_called", "")), "report_lab_metrics", "MuJoCo query routes to report_lab_metrics")
	t.assert_eq(str((r_sc_nom.get("tool_args", {}) as Dictionary).get("lab", "")), "soft_contact", "MuJoCo query targets lab == soft_contact")
	var sc_nom_reply := str(r_sc_nom.get("reply", ""))
	_assert_ascii_only(t, sc_nom_reply, "soft_contact nominal reply")
	t.assert_contains(sc_nom_reply, "bioprint_gripper_bench", "soft_contact reply names active bench")
	t.assert_contains(sc_nom_reply, "analytical_soft_contact", "soft_contact reply names backend mode")
	t.assert_contains(sc_nom_reply, "12.0 N", "soft_contact reply names force limit")
	t.assert_contains(sc_nom_reply, "ncon=", "soft_contact reply reports ncon")
	t.assert_contains(sc_nom_reply, "NOMINAL", "soft_contact nominal reply reports NOMINAL status")

	sim.soft_contact.set_command(90.0, 0.8, 1.0)
	sim.soft_contact.step_analytical(15, sim.hazards, sim.clock.sim_hours)
	var r_sc_fault := sim.send_robot_message("atlas-01", "Check MuJoCo soft-contact bench")
	t.assert_contains(str(r_sc_fault.get("reply", "")), "FAULT", "soft_contact overload reply reports FAULT status")

	var r_sc_grip := sim.send_robot_message("atlas-01", "Check bioprint gripper bench status")
	t.assert_eq(str((r_sc_grip.get("tool_args", {}) as Dictionary).get("lab", "")), "soft_contact", "bioprint gripper bench query routes to soft_contact")

	# 3) DialogueRouter.build_llm_tool_prompt()
	var prompt_a := DialogueRouter.build_llm_tool_prompt("atlas-01", "Check O2 closure and fission reactor status", {"sim": sim})
	var prompt_b := DialogueRouter.build_llm_tool_prompt("atlas-01", "Check O2 closure and fission reactor status", {"sim": sim})
	for req_k in ["system_prompt", "user_message", "robot_id", "valid_tools", "telemetry_snapshot"]:
		t.assert_true(prompt_a.has(req_k), "build_llm_tool_prompt includes key: " + req_k)
	t.assert_eq(str(prompt_a["robot_id"]), "atlas-01", "prompt robot_id matches")
	t.assert_eq(str(prompt_a["user_message"]), "Check O2 closure and fission reactor status", "prompt user_message matches")
	t.assert_eq((prompt_a["valid_tools"] as Array).size(), DialogueRouter.VALID_TOOLS.size(), "prompt valid_tools matches VALID_TOOLS")
	var prompt_json_a := JSON.stringify(prompt_a, "", true)
	var prompt_json_b := JSON.stringify(prompt_b, "", true)
	t.assert_eq(prompt_json_a, prompt_json_b, "build_llm_tool_prompt is deterministic and JSON-serializable")
	t.assert_true(prompt_json_a.length() <= 4096, "prompt payload length is bounded (<= 4096 chars)")
	_assert_ascii_only(t, str(prompt_a["system_prompt"]), "llm system_prompt")
	t.assert_contains(prompt_json_a, "lunar_south_pole", "prompt quotes real live biome")
	t.assert_contains(prompt_json_a, "bioprint_gripper_bench", "prompt quotes real live MuJoCo bench")
	var f_ws := "/" + "workspace/"
	var f_home := "/" + "home/" + "vscode/"
	var f_users := "/" + "Users/"
	t.assert_false(prompt_json_a.contains(f_ws) or prompt_json_a.contains(f_home) or prompt_json_a.contains(f_users), "prompt leaks zero host paths")

	# 4) DialogueRouter.validate_provider_intent()
	var valid_in := {
		"tool_called": "report_lab_metrics",
		"tool_args": {
			"lab": "eclss",
			"count": 3,
			"ratio": 0.75,
			"verbose": true,
		},
		"reply_override": "Atlas\tchecked\nreactor " + char(8212) + " ok!",
	}
	var val_ok := DialogueRouter.validate_provider_intent(valid_in)
	t.assert_true(bool(val_ok.get("ok", false)), "valid provider intent accepted")
	t.assert_eq(str(val_ok.get("tool_called", "")), "report_lab_metrics", "validated tool_called preserved")
	t.assert_eq(str((val_ok["tool_args"] as Dictionary).get("lab", "")), "eclss", "validated string arg preserved")
	t.assert_eq(int((val_ok["tool_args"] as Dictionary).get("count", 0)), 3, "validated int arg preserved")
	t.assert_near(float((val_ok["tool_args"] as Dictionary).get("ratio", 0.0)), 0.75, 1e-6, "validated float arg preserved")
	t.assert_true(bool((val_ok["tool_args"] as Dictionary).get("verbose", false)), "validated bool arg preserved")
	_assert_ascii_only(t, str(val_ok.get("reply_override", "")), "sanitized reply_override")

	# Long reply_override capped cleanly at <= 480 chars
	var long_reply := "A".repeat(650)
	var val_long := DialogueRouter.validate_provider_intent({"tool_called": "get_status", "reply_override": long_reply})
	t.assert_true(bool(val_long.get("ok", false)), "long reply_override sanitized and accepted")
	t.assert_true(str(val_long.get("reply_override", "")).length() <= 480, "reply_override capped at <= 480 chars")

	# Rejections: non-dict, unknown tool, non-dict args, nested args, NaN/Inf args, >8 args, >128 char arg, non-string reply_override
	t.assert_false(bool(DialogueRouter.validate_provider_intent(null).get("ok", true)), "null intent rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent(["get_status"]).get("ok", true)), "array intent rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent("get_status").get("ok", true)), "string intent rejected")

	var bad_tool := DialogueRouter.validate_provider_intent({"tool_called": "exec_shell_cmd", "tool_args": {}})
	t.assert_false(bool(bad_tool.get("ok", true)), "unknown tool rejected")
	t.assert_eq(str(bad_tool.get("error", "")), "invalid_tool", "unknown tool returns error == invalid_tool")

	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": 123}).get("ok", true)), "non-string tool_called rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "get_status", "tool_args": ["not_dict"]}).get("ok", true)), "non-dict tool_args rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "get_status", "tool_args": {"nested": {"a": 1}}}).get("ok", true)), "nested dict tool_args rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "get_status", "tool_args": {"arr": [1, 2]}}).get("ok", true)), "nested array tool_args rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "get_status", "tool_args": {"x": NAN}}).get("ok", true)), "NaN tool_arg rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "get_status", "tool_args": {"x": INF}}).get("ok", true)), "Inf tool_arg rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "get_status", "tool_args": {"s": "Z".repeat(129)}}).get("ok", true)), "oversized (>128) string tool_arg rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "get_status", "tool_args": {"k1": 1, "k2": 2, "k3": 3, "k4": 4, "k5": 5, "k6": 6, "k7": 7, "k8": 8, "k9": 9}}).get("ok", true)), ">8 keys in tool_args rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "report_lab_metrics", "tool_args": {" lab": "eclss"}}).get("ok", true)), "leading-space tool_args key rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "report_lab_metrics", "tool_args": {"lab ": "eclss"}}).get("ok", true)), "trailing-space tool_args key rejected")
	t.assert_false(bool(DialogueRouter.validate_provider_intent({"tool_called": "get_status", "reply_override": {"bad": true}}).get("ok", true)), "non-string reply_override rejected")


func _test_save_v1_v2_v3_migration_and_save_v4_atomic_rollback(t: TestHarness) -> void:
	t.assert_eq(SettlementSim.SAVE_SCHEMA, "living-settlement-sim/save/5", "SettlementSim.SAVE_SCHEMA == living-settlement-sim/save/5")

	# Build rich baseline state for generating genuine v1/v2/v3 payloads
	var base := SettlementSim.new()
	base.clock.sim_hours = 63.25
	base.clock.set_speed(10.0)
	base.weather.set_regime("cloudy")
	base.economy.cash_usd = 9421.5
	base.economy.research_points = 210.0
	base.power_water.battery_soc_kwh = 91.5
	base.bio_labs.bioprinting["completed_constructs"] = 4
	base.kitchen.raw_food_kg = 13.5
	base.recreation.set_barbell_load_kg(165.0)
	base.voice_settings["tts_enabled"] = true
	base.set_visual_asset_tier("tier0")
	base.soft_contact.select_bench("drone_fixture_assembly_bench")
	base.soft_contact.set_command(85.0, 1.2, 0.8)
	base.soft_contact.step_analytical(12, base.hazards, 63.25)

	var full_v4_dict: Dictionary = JSON.parse_string(base.serialize_save_json())
	t.assert_eq(str(full_v4_dict.get("schema", "")), "living-settlement-sim/save/5", "serialized schema is living-settlement-sim/save/5")
	t.assert_eq(str(full_v4_dict.get("biome_id", "")), "earth_underground_fl", "default save/4 biome_id == earth_underground_fl")
	t.assert_true(full_v4_dict.has("offworld_eclss"), "save/4 includes offworld_eclss section")
	t.assert_eq(str((full_v4_dict["voice_settings"] as Dictionary).get("llm_model", "")), "local-instruct", "save/4 includes voice_settings.llm_model default")

	# 1) Genuine save/1 -> save/4 migration (ONLY M1 sections)
	var v1_dict := {"schema": "living-settlement-sim/save/1"}
	for s1 in SettlementSim.REQUIRED_SAVE_SECTIONS:
		v1_dict[s1] = full_v4_dict[s1]
	var sim_v1 := SettlementSim.new()
	sim_v1.set_biome_scenario("lunar_south_pole")
	var eclss_ref_v1 := sim_v1.offworld_eclss
	var res_v1 := sim_v1.load_save_json(JSON.stringify(v1_dict))
	t.assert_true(bool(res_v1.get("ok", false)), "genuine save/1 migrates cleanly into save/4")
	t.assert_true(sim_v1.offworld_eclss == eclss_ref_v1, "save/1 migration preserves offworld_eclss object reference")
	t.assert_eq(sim_v1.biome_id, "earth_underground_fl", "save/1 defaults biome_id to earth_underground_fl")
	t.assert_eq(sim_v1.offworld_eclss.biome_id, "earth_underground_fl", "save/1 defaults offworld_eclss to earth_underground_fl")
	t.assert_false(sim_v1.offworld_eclss.pressurized_habitat, "save/1 offworld_eclss pressurized_habitat == false")
	t.assert_eq(str(sim_v1.voice_settings.get("llm_model", "")), "local-instruct", "save/1 initializes voice_settings.llm_model")
	t.assert_near(sim_v1.economy.cash_usd, 9421.5, 1e-4, "save/1 preserves cash_usd")

	# 2) Genuine save/2 -> save/4 migration (M1 + M2, NO M3/M4 keys, NO llm_model!)
	var v2_dict := {"schema": "living-settlement-sim/save/2"}
	for s1 in SettlementSim.REQUIRED_SAVE_SECTIONS:
		v2_dict[s1] = full_v4_dict[s1]
	for s2 in SettlementSim.REQUIRED_SAVE_V2_SECTIONS:
		v2_dict[s2] = (full_v4_dict[s2] as Dictionary).duplicate(true)
	(v2_dict["voice_settings"] as Dictionary).erase("llm_model")
	var sim_v2 := SettlementSim.new()
	sim_v2.set_biome_scenario("martian_lava_tube")
	var eclss_ref_v2 := sim_v2.offworld_eclss
	var res_v2 := sim_v2.load_save_json(JSON.stringify(v2_dict))
	t.assert_true(bool(res_v2.get("ok", false)), "genuine save/2 migrates cleanly into save/4")
	t.assert_true(sim_v2.offworld_eclss == eclss_ref_v2, "save/2 migration preserves offworld_eclss object reference")
	t.assert_eq(sim_v2.biome_id, "earth_underground_fl", "save/2 defaults biome_id to earth_underground_fl")
	t.assert_eq(int(sim_v2.bio_labs.bioprinting["completed_constructs"]), 4, "save/2 preserves bio_labs")
	t.assert_true(bool(sim_v2.voice_settings.get("tts_enabled", false)), "save/2 preserves tts_enabled")
	t.assert_eq(str(sim_v2.voice_settings.get("llm_model", "")), "local-instruct", "save/2 defaults missing llm_model to local-instruct")

	# 3) Genuine save/3 -> save/4 migration (M1 + M2 + M3, NO M4 biome_id/offworld_eclss, NO llm_model!)
	var v3_dict := {"schema": "living-settlement-sim/save/3"}
	for s1 in SettlementSim.REQUIRED_SAVE_SECTIONS:
		v3_dict[s1] = full_v4_dict[s1]
	for s2 in SettlementSim.REQUIRED_SAVE_V2_SECTIONS:
		v3_dict[s2] = (full_v4_dict[s2] as Dictionary).duplicate(true)
	(v3_dict["voice_settings"] as Dictionary).erase("llm_model")
	v3_dict["soft_contact"] = (full_v4_dict["soft_contact"] as Dictionary).duplicate(true)
	v3_dict["visual_asset_tier"] = "tier0"
	var sim_v3 := SettlementSim.new()
	sim_v3.set_biome_scenario("orbital_spin_ring")
	var eclss_ref_v3 := sim_v3.offworld_eclss
	var res_v3 := sim_v3.load_save_json(JSON.stringify(v3_dict))
	t.assert_true(bool(res_v3.get("ok", false)), "genuine save/3 migrates cleanly into save/4")
	t.assert_true(sim_v3.offworld_eclss == eclss_ref_v3, "save/3 migration preserves offworld_eclss object reference")
	t.assert_eq(sim_v3.biome_id, "earth_underground_fl", "save/3 defaults biome_id to earth_underground_fl")
	t.assert_eq(sim_v3.offworld_eclss.biome_id, "earth_underground_fl", "save/3 defaults offworld_eclss to earth_underground_fl")
	t.assert_eq(sim_v3.visual_asset_tier, "tier0", "save/3 preserves visual_asset_tier == tier0")
	t.assert_eq(sim_v3.soft_contact.active_bench_id, "drone_fixture_assembly_bench", "save/3 preserves soft_contact active_bench_id")
	t.assert_eq(str(sim_v3.voice_settings.get("llm_model", "")), "local-instruct", "save/3 defaults missing llm_model to local-instruct")

	# 4) Full save/4 round-trip with off-world biome, ECLSS pyrolysis, Mars dust storm, and browser_webgpu_llm
	var src_v4 := SettlementSim.new()
	src_v4.set_biome_scenario("martian_lava_tube")
	src_v4.offworld_eclss.set_controls({
		"architecture_id": "sabatier_plus_ch4_pyrolysis_mode_a",
		"target_o2_recovery_pct": 78.0,
		"radiator_area_m2": 145.0,
		"crew_count": 4,
	})
	src_v4.weather.set_sequence("mars_dust_72h", 0.0)
	src_v4.step_hours(6.0)
	src_v4.voice_settings["provider_mode"] = "browser_webgpu_llm"
	src_v4.voice_settings["llm_model"] = "gemma-3-1b-webgpu"
	src_v4.voice_settings["local_endpoint_url"] = "http://127.0.0.1:11434"
	var raw_v4 := src_v4.serialize_save_json()

	var loaded_v4 := SettlementSim.new()
	var eclss_ref_v4 := loaded_v4.offworld_eclss
	var load_v4_res := loaded_v4.load_save_json(raw_v4)
	t.assert_true(bool(load_v4_res.get("ok", false)), "valid save/4 loads cleanly")
	t.assert_true(loaded_v4.offworld_eclss == eclss_ref_v4, "save/4 preserves offworld_eclss object reference")
	t.assert_eq(loaded_v4.biome_id, "martian_lava_tube", "save/4 preserves biome_id == martian_lava_tube")
	t.assert_eq(loaded_v4.offworld_eclss.architecture_id, "sabatier_plus_ch4_pyrolysis_mode_a", "save/4 preserves ECLSS architecture")
	t.assert_near(loaded_v4.offworld_eclss.target_o2_recovery_pct, 78.0, 1e-4, "save/4 preserves target_o2_recovery_pct")
	t.assert_eq(loaded_v4.offworld_eclss.crew_count, 4, "save/4 preserves crew_count")
	t.assert_gt(loaded_v4.offworld_eclss.solid_carbon_kg, 0.0, "save/4 preserves accumulated solid_carbon_kg")
	t.assert_eq(loaded_v4.weather.active_sequence_id, "mars_dust_72h", "save/4 preserves mars_dust_72h weather")
	t.assert_eq(str(loaded_v4.voice_settings["provider_mode"]), "browser_webgpu_llm", "save/4 preserves browser_webgpu_llm")
	t.assert_eq(str(loaded_v4.voice_settings["llm_model"]), "gemma-3-1b-webgpu", "save/4 preserves llm_model")
	t.assert_eq(loaded_v4.serialize_save_json(), raw_v4, "save/4 round-trip is byte-for-byte deterministic")

	# 5) Corrupt save/4 & smuggled remote local_endpoint_url fail atomically without mutating live state
	var pre_snapshot := loaded_v4.serialize_save_json()
	var corrupt_cases: Array[Dictionary] = []

	var c_missing_eclss: Dictionary = JSON.parse_string(raw_v4)
	(c_missing_eclss["economy"] as Dictionary)["cash_usd"] = 1.0
	c_missing_eclss.erase("offworld_eclss")
	corrupt_cases.append({"name": "missing_offworld_eclss", "payload": c_missing_eclss})

	var c_missing_biome: Dictionary = JSON.parse_string(raw_v4)
	(c_missing_biome["economy"] as Dictionary)["cash_usd"] = 2.0
	c_missing_biome.erase("biome_id")
	corrupt_cases.append({"name": "missing_biome_id", "payload": c_missing_biome})

	var c_bad_biome: Dictionary = JSON.parse_string(raw_v4)
	c_bad_biome["biome_id"] = "jupiter_orbit"
	corrupt_cases.append({"name": "unknown_biome_id", "payload": c_bad_biome})

	var c_mismatch_biome: Dictionary = JSON.parse_string(raw_v4)
	c_mismatch_biome["biome_id"] = "lunar_south_pole"
	corrupt_cases.append({"name": "mismatched_eclss_biome_id", "payload": c_mismatch_biome})

	var c_bad_arch: Dictionary = JSON.parse_string(raw_v4)
	(c_bad_arch["offworld_eclss"] as Dictionary)["architecture_id"] = "magic_oxygen"
	corrupt_cases.append({"name": "unknown_eclss_architecture", "payload": c_bad_arch})

	var c_bad_o2: Dictionary = JSON.parse_string(raw_v4)
	(c_bad_o2["offworld_eclss"] as Dictionary)["o2_tank_kg"] = -10.0
	corrupt_cases.append({"name": "negative_eclss_o2_tank", "payload": c_bad_o2})

	for bad_url in [
		"https://evil.example.com/v1",
		"http://127.0.0.1@evil.com:11434",
		"http://localhost.evil.com:11434",
		"http://127.0.0.1:11434?leak=1",
		"http://127.0.0.1:11434#frag",
		"http://192.168.1.50:11434",
	]:
		var c_url: Dictionary = JSON.parse_string(raw_v4)
		(c_url["economy"] as Dictionary)["cash_usd"] = 9.0
		(c_url["voice_settings"] as Dictionary)["local_endpoint_url"] = bad_url
		corrupt_cases.append({"name": "smuggled_url_" + bad_url, "payload": c_url})

	var c_bad_provider: Dictionary = JSON.parse_string(raw_v4)
	(c_bad_provider["voice_settings"] as Dictionary)["provider_mode"] = "remote_cloud_llm"
	corrupt_cases.append({"name": "invalid_provider_mode", "payload": c_bad_provider})

	var c_missing_model: Dictionary = JSON.parse_string(raw_v4)
	(c_missing_model["voice_settings"] as Dictionary).erase("llm_model")
	corrupt_cases.append({"name": "missing_llm_model_in_save_v4", "payload": c_missing_model})

	for cc in corrupt_cases:
		var cname := str(cc["name"])
		var cres := loaded_v4.load_save_json(JSON.stringify(cc["payload"]))
		t.assert_false(bool(cres.get("ok", true)), "corrupt save/4 rejected: " + cname)
		t.assert_true(not str(cres.get("error", "")).is_empty(), "corrupt save/4 returns error: " + cname)
		t.assert_false(loaded_v4.from_save_dict(cc["payload"]), "from_save_dict rejects corrupt save/4: " + cname)
		t.assert_eq(loaded_v4.serialize_save_json(), pre_snapshot, "atomic rollback leaves live state 100% unchanged after: " + cname)
