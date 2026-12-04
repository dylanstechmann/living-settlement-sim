extends RefCounted


func run(t: TestHarness) -> void:
	_test_biome_config(t)
	_test_stoichiometry_closed_form(t)
	_test_architectures_and_solid_carbon(t)
	_test_radiator_sink_ordering(t)
	_test_earth_ambient_and_hazard_clearing(t)
	_test_zero_safety_lockout_hazards(t)
	_test_controls_validation_and_atomic_save(t)


func _load_catalog() -> Dictionary:
	var txt := FileAccess.get_file_as_string("res://data/catalog.json")
	if txt.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(txt)
	if parsed is Dictionary:
		return parsed
	return {}


func _test_biome_config(t: TestHarness) -> void:
	var ids: Array[String] = BiomeConfig.get_biome_ids()
	t.assert_eq(ids.size(), 4, "BiomeConfig has exactly 4 canonical biomes")
	t.assert_eq(ids[0], "earth_underground_fl", "first biome is earth_underground_fl")
	t.assert_contains(ids, "lunar_south_pole", "lunar_south_pole present")
	t.assert_contains(ids, "martian_lava_tube", "martian_lava_tube present")
	t.assert_contains(ids, "orbital_spin_ring", "orbital_spin_ring present")

	t.assert_true(BiomeConfig.is_valid_biome("earth_underground_fl"), "earth_underground_fl valid")
	t.assert_true(BiomeConfig.is_valid_biome("lunar_south_pole"), "lunar_south_pole valid")
	t.assert_true(BiomeConfig.is_valid_biome("martian_lava_tube"), "martian_lava_tube valid")
	t.assert_true(BiomeConfig.is_valid_biome("orbital_spin_ring"), "orbital_spin_ring valid")
	t.assert_false(BiomeConfig.is_valid_biome("venus_cloud_city"), "unknown biome rejected")
	t.assert_false(BiomeConfig.is_valid_biome(""), "empty biome rejected")

	t.assert_eq(BiomeConfig.normalize_biome_id(""), "earth_underground_fl", "empty normalizes to earth")
	t.assert_eq(BiomeConfig.normalize_biome_id("unknown"), "earth_underground_fl", "invalid normalizes to earth")
	t.assert_eq(BiomeConfig.normalize_biome_id("lunar_south_pole"), "lunar_south_pole", "valid biome preserved")

	var catalog := _load_catalog()

	var earth := BiomeConfig.get_biome("earth_underground_fl", catalog)
	t.assert_eq(str(earth.get("title", "")), "Earth Underground Bell Labs (FL)", "earth title")
	t.assert_eq(str(earth.get("short_label", "")), "Earth FL (1.0g)", "earth short label")
	t.assert_near(float(earth.get("gravity_m_s2", 0.0)), 9.81, 1e-4, "earth gravity m/s2")
	t.assert_near(float(earth.get("gravity_scale", 0.0)), 1.0, 1e-4, "earth gravity scale")
	t.assert_near(float(earth.get("exterior_pressure_kpa", -1.0)), 101.3, 1e-4, "earth exterior pressure")
	t.assert_false(bool(earth.get("pressurized_habitat", true)), "earth not pressurized habitat")
	t.assert_near(float(earth.get("fission_nominal_kwe", -1.0)), 0.0, 1e-4, "earth fission 0")
	t.assert_near(float(earth.get("battery_buffer_kwh", -1.0)), 140.0, 1e-3, "earth battery 140 kWh")
	t.assert_true(bool(earth.get("fog_enabled", false)), "earth fog enabled")
	t.assert_eq(str(earth.get("surface_title", "")), "CONCEALED FLORIDA SURFACE PARCEL", "earth surface title")
	t.assert_eq(str(earth.get("provenance", "")), "verified_settlement_007", "earth provenance")

	var lunar := BiomeConfig.get_biome("lunar_south_pole", catalog)
	t.assert_near(float(lunar.get("gravity_m_s2", 0.0)), 1.62, 1e-4, "lunar gravity")
	t.assert_near(float(lunar.get("gravity_scale", 0.0)), 0.165, 1e-4, "lunar gravity scale")
	t.assert_near(float(lunar.get("exterior_pressure_kpa", -1.0)), 0.0, 1e-4, "lunar vacuum")
	t.assert_true(bool(lunar.get("pressurized_habitat", false)), "lunar pressurized")
	t.assert_near(float(lunar.get("sink_temp_k", 0.0)), 200.0, 1e-4, "lunar 200K sink")
	t.assert_near(float(lunar.get("radiator_flux_w_per_m2", 0.0)), 263.779496, 1e-4, "lunar radiator flux")
	t.assert_near(float(lunar.get("fission_nominal_kwe", 0.0)), 43.0, 1e-4, "lunar 43 kWe fission")
	t.assert_near(float(lunar.get("battery_buffer_kwh", 0.0)), 1422.59, 0.02, "lunar 1422.59 kWh buffer")
	t.assert_false(bool(lunar.get("fog_enabled", true)), "lunar fog disabled")
	t.assert_eq(str(lunar.get("surface_title", "")), "LUNAR SOUTH POLE PRESSURIZED AIRLOCK", "lunar surface title")

	var mars := BiomeConfig.get_biome("martian_lava_tube", catalog)
	t.assert_near(float(mars.get("gravity_m_s2", 0.0)), 3.72, 1e-4, "mars gravity")
	t.assert_near(float(mars.get("gravity_scale", 0.0)), 0.379, 1e-4, "mars gravity scale")
	t.assert_near(float(mars.get("exterior_pressure_kpa", -1.0)), 0.65, 1e-4, "mars 0.65 kPa")
	t.assert_true(bool(mars.get("pressurized_habitat", false)), "mars pressurized")
	t.assert_near(float(mars.get("sink_temp_k", 0.0)), 240.0, 1e-4, "mars 240K sink")
	t.assert_near(float(mars.get("radiator_flux_w_per_m2", 0.0)), 180.986585, 1e-4, "mars radiator flux")
	t.assert_near(float(mars.get("fission_nominal_kwe", 0.0)), 43.0, 1e-4, "mars 43 kWe fission")
	t.assert_near(float(mars.get("battery_buffer_kwh", 0.0)), 1422.33, 0.02, "mars 1422.33 kWh buffer")
	t.assert_true(bool(mars.get("dust_storm_possible", false)), "mars dust storms possible")
	t.assert_true(bool(mars.get("fog_enabled", false)), "mars dust haze fog enabled")
	t.assert_eq(str(mars.get("surface_title", "")), "MARTIAN LAVA TUBE PRESSURIZED AIRLOCK", "mars surface title")

	var orbital := BiomeConfig.get_biome("orbital_spin_ring", catalog)
	t.assert_near(float(orbital.get("gravity_m_s2", 0.0)), 6.38, 1e-4, "orbital gravity")
	t.assert_near(float(orbital.get("gravity_scale", 0.0)), 0.65, 1e-4, "orbital gravity scale")
	t.assert_near(float(orbital.get("exterior_pressure_kpa", -1.0)), 0.0, 1e-4, "orbital vacuum")
	t.assert_true(bool(orbital.get("pressurized_habitat", false)), "orbital pressurized")
	t.assert_near(float(orbital.get("sink_temp_k", 0.0)), 50.0, 1e-4, "orbital 50K sink")
	t.assert_near(float(orbital.get("radiator_flux_w_per_m2", 0.0)), 340.595349, 1e-4, "orbital radiator flux")
	t.assert_near(float(orbital.get("fission_nominal_kwe", 0.0)), 43.0, 1e-4, "orbital 43 kWe fission")
	t.assert_near(float(orbital.get("solar_multiplier", 0.0)), 1.25, 1e-4, "orbital solar 1.25x")
	t.assert_eq(str(orbital.get("surface_title", "")), "ORBITAL SPIN-RING PRESSURIZED DECK", "orbital surface title")


func _test_stoichiometry_closed_form(t: TestHarness) -> void:
	t.assert_near(OffWorldEclssSim.STOICHIOMETRIC_CO2_CEILING_PCT, 83.095825, 1e-6, "stoichiometric CO2 ceiling pin")
	t.assert_near(OffWorldEclssSim.MOLAR_RQ, 0.83095825, 1e-7, "molar RQ pin")
	t.assert_near(OffWorldEclssSim.CARBON_CARTRIDGE_TARE_PER_KG_C, 0.35, 1e-6, "carbon cartridge tare pin")

	t.assert_near(OffWorldEclssSim.compute_o2_recovery_from_alpha(0.0), 0.50, 1e-6, "r_O2(0) == 0.50")
	t.assert_near(OffWorldEclssSim.compute_o2_recovery_from_alpha(0.143967), 0.53878348, 1e-5, "r_O2(0.143967) == 53.878%")
	t.assert_near(OffWorldEclssSim.compute_o2_recovery_from_alpha(0.666667), 0.75, 1e-5, "r_O2(2/3) == 0.75")
	t.assert_near(OffWorldEclssSim.compute_o2_recovery_from_alpha(0.75), 0.80, 1e-6, "r_O2(0.75) == 0.80 PPA ceiling")

	var r_ceil := OffWorldEclssSim.compute_o2_recovery_from_alpha(0.79657)
	t.assert_near(r_ceil, 0.83095825, 1e-5, "r_O2(0.79657) matches stoichiometric CO2 ceiling")
	t.assert_true(r_ceil <= OffWorldEclssSim.STOICHIOMETRIC_CO2_CEILING_PCT / 100.0 + 1e-7, "r_O2 clamped at CO2 ceiling")
	var r_over := OffWorldEclssSim.compute_o2_recovery_from_alpha(0.99)
	t.assert_true(r_over <= OffWorldEclssSim.STOICHIOMETRIC_CO2_CEILING_PCT / 100.0 + 1e-7, "r_O2(0.99) cannot exceed CO2 ceiling")

	t.assert_near(OffWorldEclssSim.compute_required_alpha(0.50), 0.0, 1e-6, "required alpha at 50% == 0")
	t.assert_near(OffWorldEclssSim.compute_required_alpha(0.53878348), 0.143967, 1e-5, "required alpha at 53.88%")
	t.assert_near(OffWorldEclssSim.compute_required_alpha(0.75), 0.666667, 1e-5, "required alpha at 75%")
	t.assert_near(OffWorldEclssSim.compute_required_alpha(0.80), 0.75, 1e-6, "required alpha at 80%")
	t.assert_near(OffWorldEclssSim.compute_required_alpha(0.83095825), 0.79657, 1e-5, "required alpha at CO2 ceiling")


func _test_architectures_and_solid_carbon(t: TestHarness) -> void:
	var catalog := _load_catalog()
	var hazards := HazardEngine.new()

	# 1) OGA + Sabatier baseline (24-resident reference check: 50% locked, 0 solid carbon, 10.08 kg/day drawdown)
	var sim_sab := OffWorldEclssSim.new()
	sim_sab.configure_for_biome("lunar_south_pole", catalog)
	var res_sab := sim_sab.set_controls({"crew_count": 24, "architecture_id": "oga_sabatier_baseline", "target_o2_recovery_pct": 75.0})
	t.assert_true(bool(res_sab.get("ok", false)), "sabatier controls accepted")
	sim_sab.step_hours(24.0, 18.367228, true, hazards, 24.0)
	t.assert_near(sim_sab.effective_o2_recovery_pct, 50.0, 1e-4, "sabatier locks effective recovery to 50%")
	t.assert_near(sim_sab.alpha_ch4_h2_recovery, 0.0, 1e-6, "sabatier alpha == 0")
	t.assert_near(sim_sab.o2_net_drawdown_kg_day, 10.08, 1e-3, "sabatier 24-crew net O2 drawdown 10.08 kg/day")
	t.assert_near(sim_sab.solid_carbon_kg, 0.0, 1e-6, "sabatier zero solid carbon")
	t.assert_near(sim_sab.carbon_cartridge_mass_kg, 0.0, 1e-6, "sabatier zero cartridge mass")

	# 2) Sabatier + PPA (zero solid carbon; reaches 75% and caps honestly at 80% PPA stoichiometric ceiling)
	var sim_ppa := OffWorldEclssSim.new()
	sim_ppa.configure_for_biome("lunar_south_pole", catalog)
	sim_ppa.set_controls({"crew_count": 24, "architecture_id": "sabatier_plus_ppa", "target_o2_recovery_pct": 75.0})
	sim_ppa.step_hours(24.0, 18.367228, true, hazards, 24.0)
	t.assert_near(sim_ppa.effective_o2_recovery_pct, 75.0, 1e-4, "PPA achieves 75% recovery")
	t.assert_near(sim_ppa.alpha_ch4_h2_recovery, 0.666667, 1e-4, "PPA alpha at 75% is 2/3")
	t.assert_near(sim_ppa.o2_net_drawdown_kg_day, 5.04, 1e-3, "PPA 75% halves net O2 drawdown to 5.04 kg/day")
	t.assert_near(sim_ppa.solid_carbon_kg, 0.0, 1e-6, "PPA zero solid carbon (C2H2 vented)")
	t.assert_near(sim_ppa.carbon_cartridge_mass_kg, 0.0, 1e-6, "PPA zero cartridge mass")

	sim_ppa.set_controls({"target_o2_recovery_pct": 83.095825})
	sim_ppa.step_hours(1.0, 18.367228, true, hazards, 25.0)
	t.assert_near(sim_ppa.effective_o2_recovery_pct, 80.0, 1e-4, "PPA honestly caps at 80% (alpha=0.75) stoichiometric ceiling")
	t.assert_near(sim_ppa.alpha_ch4_h2_recovery, 0.75, 1e-5, "PPA max alpha == 0.75")

	# 3) Mode A CH4 Pyrolysis (solid carbon + 0.35 kg/kg C cartridge tare; reaches full 83.095825% CO2 ceiling)
	var sim_a := OffWorldEclssSim.new()
	sim_a.configure_for_biome("lunar_south_pole", catalog)
	sim_a.set_controls({"crew_count": 24, "architecture_id": "sabatier_plus_ch4_pyrolysis_mode_a", "target_o2_recovery_pct": 75.0})
	sim_a.step_hours(24.0, 18.367228, true, hazards, 24.0)
	t.assert_near(sim_a.effective_o2_recovery_pct, 75.0, 1e-4, "Mode A achieves 75% recovery")
	t.assert_near(sim_a.solid_carbon_kg, 3.783512, 0.01, "Mode A 24-crew 75% produces ~3.7835 kg/day solid C")
	t.assert_near(sim_a.carbon_cartridge_mass_kg, sim_a.solid_carbon_kg * 0.35, 1e-4, "Mode A cartridge tare == 0.35 * solid_carbon_kg")

	sim_a.set_controls({"target_o2_recovery_pct": 83.095825})
	sim_a.step_hours(1.0, 18.367228, true, hazards, 25.0)
	t.assert_near(sim_a.effective_o2_recovery_pct, 83.095825, 1e-4, "Mode A reaches 83.095825% CO2 ceiling")

	# 4) Mode B Standalone Bosch (higher solid carbon per day than Mode A + 0.35 kg/kg C cartridge tare)
	var sim_b := OffWorldEclssSim.new()
	sim_b.configure_for_biome("lunar_south_pole", catalog)
	sim_b.set_controls({"crew_count": 24, "architecture_id": "standalone_bosch_mode_b", "target_o2_recovery_pct": 75.0})
	sim_b.step_hours(24.0, 18.367228, true, hazards, 24.0)
	t.assert_near(sim_b.effective_o2_recovery_pct, 75.0, 1e-4, "Mode B achieves 75% recovery")
	t.assert_near(sim_b.solid_carbon_kg, 5.675269, 0.01, "Mode B 24-crew 75% produces ~5.6753 kg/day solid C")
	t.assert_gt(sim_b.solid_carbon_kg, sim_a.solid_carbon_kg * 1.1, "Mode B produces strictly more solid carbon than Mode A")
	t.assert_near(sim_b.carbon_cartridge_mass_kg, sim_b.solid_carbon_kg * 0.35, 1e-4, "Mode B cartridge tare == 0.35 * solid_carbon_kg")

	t.assert_false(sim_b.set_architecture("imaginary_reactor"), "unknown architecture rejected cleanly")
	t.assert_eq(sim_b.architecture_id, "standalone_bosch_mode_b", "rejected architecture does not mutate state")


func _test_radiator_sink_ordering(t: TestHarness) -> void:
	var catalog := _load_catalog()
	var flux_50k := float(BiomeConfig.get_biome("orbital_spin_ring", catalog)["radiator_flux_w_per_m2"])
	var flux_200k := float(BiomeConfig.get_biome("lunar_south_pole", catalog)["radiator_flux_w_per_m2"])
	var flux_240k := float(BiomeConfig.get_biome("martian_lava_tube", catalog)["radiator_flux_w_per_m2"])

	var area_50k := OffWorldEclssSim.compute_required_radiator_area_m2(21.307228, flux_50k)
	var area_200k := OffWorldEclssSim.compute_required_radiator_area_m2(21.307228, flux_200k)
	var area_240k := OffWorldEclssSim.compute_required_radiator_area_m2(21.307228, flux_240k)

	t.assert_near(area_50k, 62.558776, 0.02, "50K 290K-radiator area matches settlement-007")
	t.assert_near(area_200k, 80.776665, 0.02, "200K 290K-radiator area matches settlement-007")
	t.assert_near(area_240k, 117.728217, 0.02, "240K 290K-radiator area matches settlement-007")
	t.assert_gt(area_200k, area_50k, "Lunar 200K requires more radiator area than Orbital 50K")
	t.assert_gt(area_240k, area_200k, "Mars 240K requires more radiator area than Lunar 200K")

	# Verify identical heat load in live step_hours preserves Orbital < Lunar < Mars ordering
	var req_areas := {}
	for bid in ["orbital_spin_ring", "lunar_south_pole", "martian_lava_tube"]:
		var s := OffWorldEclssSim.new()
		s.configure_for_biome(bid, catalog)
		s.step_hours(1.0, 15.0, true, HazardEngine.new(), 1.0)
		req_areas[bid] = s.radiator_required_m2
	t.assert_gt(float(req_areas["lunar_south_pole"]), float(req_areas["orbital_spin_ring"]), "live step Lunar required area > Orbital")
	t.assert_gt(float(req_areas["martian_lava_tube"]), float(req_areas["lunar_south_pole"]), "live step Mars required area > Lunar")


func _test_earth_ambient_and_hazard_clearing(t: TestHarness) -> void:
	var catalog := _load_catalog()
	var hazards := HazardEngine.new()
	var sim := OffWorldEclssSim.new()

	# First trigger off-world hazards on Lunar
	sim.configure_for_biome("lunar_south_pole", catalog)
	sim.set_controls({
		"radiator_area_m2": 15.0,
		"co2_scrubber_power_kw": 0.0,
		"vent_valve_open": true,
		"scram_test_active": true,
	})
	sim.step_hours(10.0, 15.0, true, hazards, 10.0)
	t.assert_true(hazards.has_hazard("eclss_radiator_overheat"), "lunar overheat raised before Earth switch")
	t.assert_true(hazards.has_hazard("eclss_cabin_depressurization"), "lunar depressurization raised before Earth switch")

	# Now switch back to Earth Underground FL and step
	sim.configure_for_biome("earth_underground_fl", catalog)
	sim.step_hours(1.0, 15.0, true, hazards, 11.0)
	t.assert_near(sim.cabin_pressure_kpa, 101.3, 1e-3, "Earth cabin ambient pressure 101.3 kPa")
	t.assert_near(sim.cabin_o2_pct, 20.9, 1e-3, "Earth cabin ambient O2 20.9%")
	t.assert_true(sim.cabin_co2_ppm >= 420.0 and sim.cabin_co2_ppm <= 520.0, "Earth ambient CO2 420..520 ppm")
	t.assert_near(sim.fission_output_kwe, 0.0, 1e-6, "Earth fission output 0 kWe")
	t.assert_near(sim.eclss_power_kw, 0.0, 1e-6, "Earth ECLSS power 0 kW")
	t.assert_false(hazards.has_hazard("eclss_radiator_overheat"), "Earth clears radiator overheat")
	t.assert_false(hazards.has_hazard("eclss_co2_buildup"), "Earth clears CO2 buildup")
	t.assert_false(hazards.has_hazard("eclss_cabin_depressurization"), "Earth clears depressurization")
	t.assert_false(hazards.has_hazard("eclss_o2_depletion"), "Earth clears O2 depletion")
	t.assert_false(hazards.has_hazard("eclss_fission_scram"), "Earth clears fission scram")


func _test_zero_safety_lockout_hazards(t: TestHarness) -> void:
	var catalog := _load_catalog()

	# 1) Undersized radiator -> red eclss_radiator_overheat
	var h_rad := HazardEngine.new()
	var s_rad := OffWorldEclssSim.new()
	s_rad.configure_for_biome("martian_lava_tube", catalog)
	var r1 := s_rad.set_controls({"radiator_area_m2": 20.0})
	t.assert_true(bool(r1.get("ok", false)), "undersized radiator 20 m2 permitted (no safety lockout)")
	s_rad.step_hours(1.0, 15.0, true, h_rad, 1.0)
	t.assert_true(h_rad.has_hazard("eclss_radiator_overheat"), "undersized radiator raises eclss_radiator_overheat")
	t.assert_eq(str(h_rad.active_hazards["eclss_radiator_overheat"]["severity"]), "red", "severely undersized radiator is red")
	t.assert_gt(0.0, s_rad.radiator_margin_pct, "undersized radiator margin is negative")

	# 2) Disabled CO2 scrubber -> amber then red eclss_co2_buildup
	var h_co2 := HazardEngine.new()
	var s_co2 := OffWorldEclssSim.new()
	s_co2.configure_for_biome("lunar_south_pole", catalog)
	var r2 := s_co2.set_controls({"co2_scrubber_power_kw": 0.0})
	t.assert_true(bool(r2.get("ok", false)), "0 kW CO2 scrubber permitted (no safety lockout)")
	s_co2.step_hours(3.5, 10.0, true, h_co2, 3.5)
	t.assert_gt(s_co2.cabin_co2_ppm, 2000.0, "CO2 exceeds 2000 ppm with scrubber off")
	t.assert_true(h_co2.has_hazard("eclss_co2_buildup"), "CO2 buildup hazard raised")
	t.assert_eq(str(h_co2.active_hazards["eclss_co2_buildup"]["severity"]), "amber", "CO2 > 2000 ppm is amber")
	s_co2.step_hours(6.0, 10.0, true, h_co2, 9.5)
	t.assert_gt(s_co2.cabin_co2_ppm, 5000.0, "CO2 exceeds 5000 ppm with prolonged scrubber off")
	t.assert_eq(str(h_co2.active_hazards["eclss_co2_buildup"]["severity"]), "red", "CO2 > 5000 ppm is red")

	# Restoring scrubber scrubs CO2 back down
	s_co2.set_controls({"co2_scrubber_power_kw": 2.0})
	for _i in range(12):
		s_co2.step_hours(1.0, 10.0, true, h_co2, 20.0)
	t.assert_true(s_co2.cabin_co2_ppm < 1000.0, "restoring scrubber brings CO2 back under 1000 ppm")
	t.assert_false(h_co2.has_hazard("eclss_co2_buildup"), "restored scrubber clears CO2 hazard")

	# 3) Manual vent valve open -> depressurizes toward exterior & raises red eclss_cabin_depressurization
	for bid in ["lunar_south_pole", "martian_lava_tube", "orbital_spin_ring"]:
		var h_vent := HazardEngine.new()
		var s_vent := OffWorldEclssSim.new()
		s_vent.configure_for_biome(bid, catalog)
		var r3 := s_vent.set_controls({"vent_valve_open": true})
		t.assert_true(bool(r3.get("ok", false)), "manual vent valve permitted on " + bid)
		s_vent.step_hours(2.0, 10.0, true, h_vent, 2.0)
		t.assert_true(s_vent.cabin_pressure_kpa < 72.0, "venting drops cabin pressure below 72 kPa on " + bid)
		t.assert_true(h_vent.has_hazard("eclss_cabin_depressurization"), "venting raises depressurization hazard on " + bid)
		t.assert_eq(str(h_vent.active_hazards["eclss_cabin_depressurization"]["severity"]), "red", "depressurization is red on " + bid)

		# Close vent valve -> repressurizes back to 101.3 kPa
		s_vent.set_controls({"vent_valve_open": false})
		for _i in range(10):
			s_vent.step_hours(1.0, 10.0, true, h_vent, 12.0)
		t.assert_near(s_vent.cabin_pressure_kpa, 101.3, 0.5, "closing vent repressurizes cabin on " + bid)
		t.assert_false(h_vent.has_hazard("eclss_cabin_depressurization"), "repressurized cabin clears hazard on " + bid)

	# 4) Reactor SCRAM test -> fission_output_kwe drops to 0.0 and raises amber eclss_fission_scram
	var h_scram := HazardEngine.new()
	var s_scram := OffWorldEclssSim.new()
	s_scram.configure_for_biome("lunar_south_pole", catalog)
	s_scram.step_hours(1.0, 10.0, true, h_scram, 1.0)
	t.assert_near(s_scram.fission_output_kwe, 43.0, 1e-4, "nominal lunar fission output 43 kWe")
	t.assert_false(h_scram.has_hazard("eclss_fission_scram"), "no scram hazard when nominal")

	s_scram.set_controls({"scram_test_active": true})
	s_scram.step_hours(1.0, 10.0, true, h_scram, 2.0)
	t.assert_near(s_scram.fission_output_kwe, 0.0, 1e-6, "scram drops fission output to 0 kWe")
	t.assert_true(h_scram.has_hazard("eclss_fission_scram"), "scram raises eclss_fission_scram")
	t.assert_eq(str(h_scram.active_hazards["eclss_fission_scram"]["severity"]), "amber", "scram hazard is amber")

	# 5) O2 tank depletion -> amber (<20%) then red (<10%) eclss_o2_depletion
	var h_o2 := HazardEngine.new()
	var s_o2 := OffWorldEclssSim.new()
	s_o2.configure_for_biome("orbital_spin_ring", catalog)
	s_o2.o2_tank_kg = s_o2.o2_tank_capacity_kg * 0.15
	s_o2.step_hours(1.0, 10.0, true, h_o2, 1.0)
	t.assert_true(h_o2.has_hazard("eclss_o2_depletion"), "O2 < 20% raises eclss_o2_depletion")
	t.assert_eq(str(h_o2.active_hazards["eclss_o2_depletion"]["severity"]), "amber", "O2 at 15% is amber")
	s_o2.o2_tank_kg = s_o2.o2_tank_capacity_kg * 0.05
	s_o2.step_hours(1.0, 10.0, true, h_o2, 2.0)
	t.assert_eq(str(h_o2.active_hazards["eclss_o2_depletion"]["severity"]), "red", "O2 at 5% is red")


func _test_controls_validation_and_atomic_save(t: TestHarness) -> void:
	var catalog := _load_catalog()
	var sim := OffWorldEclssSim.new()
	sim.configure_for_biome("martian_lava_tube", catalog)
	sim.set_controls({
		"architecture_id": "sabatier_plus_ch4_pyrolysis_mode_a",
		"target_o2_recovery_pct": 75.0,
		"fission_target_kwe": 45.0,
		"radiator_area_m2": 130.0,
		"co2_scrubber_power_kw": 2.2,
		"crew_count": 6,
	})
	sim.step_hours(12.0, 14.0, true, HazardEngine.new(), 12.0)

	# Non-finite and bad-type control payloads rejected atomically without mutation
	var before_rad := sim.radiator_area_m2
	var before_arch := sim.architecture_id
	var bad_nan := sim.set_controls({"radiator_area_m2": NAN, "architecture_id": "sabatier_plus_ppa"})
	t.assert_false(bool(bad_nan.get("ok", true)), "NaN control rejected")
	t.assert_near(sim.radiator_area_m2, before_rad, 1e-6, "NaN rejection leaves radiator unchanged")
	t.assert_eq(sim.architecture_id, before_arch, "NaN rejection leaves architecture unchanged")

	var bad_inf := sim.set_controls({"fission_target_kwe": INF})
	t.assert_false(bool(bad_inf.get("ok", true)), "INF control rejected")

	var bad_arch := sim.set_controls({"architecture_id": "nuclear_magic_o2"})
	t.assert_false(bool(bad_arch.get("ok", true)), "unknown architecture control rejected")

	# Round-trip save/load
	var saved := sim.to_save_dict()
	var summary := sim.get_state_summary()
	t.assert_eq(str(summary.get("biome_id", "")), "martian_lava_tube", "summary includes biome_id")
	t.assert_eq(str(summary.get("architecture_id", "")), "sabatier_plus_ch4_pyrolysis_mode_a", "summary includes architecture_id")

	var restored := OffWorldEclssSim.new()
	t.assert_true(restored.from_save_dict(saved), "valid save dict loads cleanly")
	t.assert_eq(restored.biome_id, sim.biome_id, "restored biome_id")
	t.assert_eq(restored.architecture_id, sim.architecture_id, "restored architecture_id")
	t.assert_eq(restored.crew_count, sim.crew_count, "restored crew_count")
	t.assert_near(restored.target_o2_recovery_pct, sim.target_o2_recovery_pct, 1e-5, "restored target_o2_recovery_pct")
	t.assert_near(restored.effective_o2_recovery_pct, sim.effective_o2_recovery_pct, 1e-5, "restored effective_o2_recovery_pct")
	t.assert_near(restored.o2_tank_kg, sim.o2_tank_kg, 1e-5, "restored o2_tank_kg")
	t.assert_near(restored.solid_carbon_kg, sim.solid_carbon_kg, 1e-5, "restored solid_carbon_kg")
	t.assert_near(restored.carbon_cartridge_mass_kg, sim.carbon_cartridge_mass_kg, 1e-5, "restored carbon_cartridge_mass_kg")
	t.assert_near(restored.radiator_area_m2, sim.radiator_area_m2, 1e-5, "restored radiator_area_m2")
	t.assert_near(restored.fission_target_kwe, sim.fission_target_kwe, 1e-5, "restored fission_target_kwe")

	# Corrupt save dicts rejected atomically without mutating live state
	var bad_biome := saved.duplicate(true)
	bad_biome["biome_id"] = "europa_ice_drill"
	t.assert_false(restored.from_save_dict(bad_biome), "unknown biome in save rejected")
	t.assert_eq(restored.biome_id, "martian_lava_tube", "live biome unchanged after corrupt biome load")

	var bad_arch_save := saved.duplicate(true)
	bad_arch_save["architecture_id"] = "bogus_arch"
	t.assert_false(restored.from_save_dict(bad_arch_save), "unknown architecture in save rejected")
	t.assert_eq(restored.architecture_id, "sabatier_plus_ch4_pyrolysis_mode_a", "live arch unchanged")

	var bad_nan_save := saved.duplicate(true)
	bad_nan_save["cabin_pressure_kpa"] = NAN
	t.assert_false(restored.from_save_dict(bad_nan_save), "NaN field in save rejected")
	t.assert_near(restored.cabin_pressure_kpa, sim.cabin_pressure_kpa, 1e-5, "live pressure unchanged")

	var bad_tank_save := saved.duplicate(true)
	bad_tank_save["o2_tank_kg"] = -5.0
	t.assert_false(restored.from_save_dict(bad_tank_save), "negative o2_tank_kg in save rejected")
	t.assert_near(restored.o2_tank_kg, sim.o2_tank_kg, 1e-5, "live o2_tank_kg unchanged")

	var bad_bool_save := saved.duplicate(true)
	bad_bool_save["vent_valve_open"] = "yes"
	t.assert_false(restored.from_save_dict(bad_bool_save), "non-bool vent_valve_open in save rejected")
