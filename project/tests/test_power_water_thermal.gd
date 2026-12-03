extends RefCounted


func run(t: TestHarness) -> void:
	_test_sim_clock(t)
	_test_weather_engine(t)
	_test_hazard_engine(t)
	_test_daylight_solar_and_conservation(t)
	_test_discharge_efficiency_and_generator_fuel(t)
	_test_135_vs_140_storm_outage(t)
	_test_extreme_unsafe_override_and_recovery(t)


func _test_sim_clock(t: TestHarness) -> void:
	var clock := SimClock.new()
	t.assert_near(clock.sim_hours, 0.0, 1e-6, "clock starts at 0h")
	t.assert_eq(clock.day_index, 0, "day_index starts at 0")
	t.assert_near(clock.hour_of_day, 0.0, 1e-6, "hour_of_day starts at 0")
	t.assert_false(clock.paused, "clock starts unpaused")
	t.assert_near(clock.speed_scale, 1.0, 1e-6, "clock starts at 1.0x")

	clock.set_speed(60.0)
	t.assert_near(clock.speed_scale, 60.0, 1e-6, "set_speed 60x")
	var dh := clock.step_real_dt(60.0)
	t.assert_near(dh, 1.0, 1e-5, "60 real seconds at 60x == 1.0 sim hour")
	t.assert_near(clock.sim_hours, 1.0, 1e-5, "sim_hours advances to 1.0h")

	clock.toggle_pause()
	t.assert_true(clock.paused, "toggle_pause pauses clock")
	var paused_dh := clock.step_real_dt(60.0)
	t.assert_near(paused_dh, 0.0, 1e-6, "paused step returns 0h")

	clock.toggle_pause()
	t.assert_false(clock.paused, "second toggle_pause resumes")
	t.assert_near(clock.speed_scale, 60.0, 1e-6, "speed_scale restored after unpause")

	var ff_state := {"steps": 0}
	var ff_res := clock.fast_forward(24.0, func(step_dt: float) -> String:
		ff_state["steps"] = int(ff_state["steps"]) + 1
		t.assert_near(step_dt, 0.25, 1e-6, "fast_forward step size is 0.25h")
		if int(ff_state["steps"]) >= 24:
			return "interrupt"
		return ""
	)
	t.assert_true(bool(ff_res.get("interrupted", false)), "fast_forward reports interrupted when cb returns interrupt")
	t.assert_eq(int(ff_state["steps"]), 24, "fast_forward stopped at 24 steps (6.0h)")
	t.assert_near(float(ff_res.get("elapsed_hours", 0.0)), 6.0, 1e-5, "fast_forward elapsed_hours == 6.0h")
	t.assert_near(clock.sim_hours, 7.0, 1e-5, "sim_hours updated to 7.0h after 1h + 6h")

	var full_state := {"steps": 0}
	var full_res := clock.fast_forward(2.0, func(_step_dt: float) -> String:
		full_state["steps"] = int(full_state["steps"]) + 1
		return ""
	)
	t.assert_false(bool(full_res.get("interrupted", true)), "uninterrupted fast_forward finishes")
	t.assert_eq(int(full_state["steps"]), 8, "2.0h in 0.25h increments == 8 steps")
	t.assert_near(clock.sim_hours, 9.0, 1e-5, "sim_hours updated to 9.0h")


func _test_weather_engine(t: TestHarness) -> void:
	var weather := WeatherEngine.new()
	t.assert_eq(weather.regime, "clear", "default regime is clear")
	t.assert_near(weather.solar_multiplier(0.0), 0.0, 1e-6, "midnight solar is 0")
	t.assert_near(weather.solar_multiplier(12.0), 1.0, 1e-4, "clear noon solar is 1.0")
	t.assert_near(weather.rain_intensity(), 0.0, 1e-6, "clear rain is 0")
	t.assert_false(weather.is_delivery_delayed(), "clear does not delay deliveries")

	weather.set_regime("cloudy")
	t.assert_true(weather.solar_multiplier(12.0) > 0.25 and weather.solar_multiplier(12.0) < 1.0, "cloudy reduces noon solar")
	t.assert_false(weather.is_delivery_delayed(), "cloudy does not delay deliveries")

	weather.set_regime("convective_storm")
	t.assert_gt(weather.rain_intensity(), 0.0, "convective_storm has rain")
	t.assert_true(weather.is_delivery_delayed(), "convective_storm delays deliveries")

	weather.set_regime("hurricane_squall")
	t.assert_near(weather.solar_multiplier(12.0), 0.25, 1e-4, "hurricane_squall noon solar == 0.25 anchor")
	t.assert_gt(weather.rain_intensity(), 0.8, "hurricane_squall has heavy rain")
	t.assert_true(weather.is_delivery_delayed(), "hurricane_squall delays deliveries")

	var temp := weather.ambient_temp_c(14.0)
	t.assert_false(is_nan(temp) or is_inf(temp), "ambient_temp_c is finite")


func _test_hazard_engine(t: TestHarness) -> void:
	var hazards := HazardEngine.new()
	t.assert_eq(hazards.list_active().size(), 0, "no initial hazards")

	hazards.raise_hazard("h1", "amber", "grow_room", "Warm grow room", 10.0)
	hazards.raise_hazard("h2", "red", "utility_core", "Breaker tripped", 11.0)
	var active := hazards.list_active()
	t.assert_eq(active.size(), 2, "two active hazards listed")

	hazards.clear_hazard("h1")
	t.assert_eq(hazards.list_active().size(), 1, "one hazard after clear")
	t.assert_eq(str(hazards.list_active()[0].get("severity", "")), "red", "remaining hazard is red")


func _test_daylight_solar_and_conservation(t: TestHarness) -> void:
	var sim := PowerWaterThermalSim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()
	weather.set_regime("clear")

	sim.battery_capacity_kwh = 140.0
	sim.battery_soc_kwh = 70.0
	var start_soc := sim.battery_soc_kwh

	var res := sim.step_hours(1.0, {"electrical_kw": 5.0, "water_l": 10.0}, weather, hazards, 12.0)
	var lhs := float(res["solar_kwh"]) + float(res["gen_kwh"]) + float(res["batt_discharge_kwh"])
	var rhs := float(res["served_kwh"]) + float(res["batt_charge_kwh"]) + float(res["curtailed_kwh"])
	t.assert_near(lhs, rhs, 1e-4, "daylight bus energy conservation")
	t.assert_gt(float(res["solar_kwh"]), 5.0, "noon solar exceeds 5 kW load")
	t.assert_gt(sim.battery_soc_kwh, start_soc, "battery charges from surplus solar")
	t.assert_near(float(res["shed_kwh"]), 0.0, 1e-6, "zero shed in daylight surplus")
	t.assert_near(float(res["gen_kwh"]), 0.0, 1e-6, "generator idle during solar surplus")


func _test_discharge_efficiency_and_generator_fuel(t: TestHarness) -> void:
	var sim := PowerWaterThermalSim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()
	weather.set_regime("clear")

	# Nighttime (0.0h) with generator disabled: verify 0.90 discharge efficiency
	sim.battery_capacity_kwh = 140.0
	sim.battery_soc_kwh = 100.0
	sim.battery_floor_kwh = 35.0
	sim.enforce_floor_protection = true
	sim.generator_enabled = false

	var res := sim.step_hours(1.0, {"electrical_kw": 9.0, "water_l": 0.0}, weather, hazards, 0.0)
	t.assert_near(float(res["batt_discharge_kwh"]), 9.0, 1e-4, "delivered 9.0 kWh from battery")
	t.assert_near(sim.battery_soc_kwh, 90.0, 1e-4, "9.0 kWh at 0.90 eff draws 10.0 kWh SOC")

	# Generator fuel rate check: 0.30 L/kWh at 10 kWh => 3.0 L
	sim.battery_soc_kwh = 35.0
	sim.generator_enabled = true
	sim.generator_fuel_l = 100.0
	var gen_res := sim.step_hours(1.0, {"electrical_kw": 10.0, "water_l": 0.0}, weather, hazards, 0.0)
	t.assert_near(float(gen_res["gen_kwh"]), 10.0, 1e-4, "generator supplies 10.0 kWh")
	t.assert_near(float(gen_res["fuel_used_l"]), 3.0, 1e-4, "generator burns 0.30 L/kWh == 3.0 L")
	t.assert_near(sim.generator_fuel_l, 97.0, 1e-4, "fuel tank decremented accurately")
	t.assert_gt(float(gen_res["opex_fuel_usd"]), 0.0, "fuel opex USD tracked")


func _test_135_vs_140_storm_outage(t: TestHarness) -> void:
	# Under a 92.0 kWh nighttime storm outage load with 35.0 kWh floor protection
	# and 0.90 discharge efficiency:
	# 135 kWh pack has (135 - 35) * 0.90 = 90.0 kWh usable -> exhausts & sheds!
	# 140 kWh pack has (140 - 35) * 0.90 = 94.5 kWh usable -> survives with 0 shed!
	var weather := WeatherEngine.new()
	weather.set_regime("convective_storm")

	var sim_135 := PowerWaterThermalSim.new()
	sim_135.battery_capacity_kwh = 135.0
	sim_135.battery_soc_kwh = 135.0
	sim_135.battery_floor_kwh = 35.0
	sim_135.enforce_floor_protection = true
	sim_135.generator_enabled = false
	var hazards_135 := HazardEngine.new()

	var total_shed_135 := 0.0
	for i in range(23):
		var step_res := sim_135.step_hours(1.0, {"electrical_kw": 4.0, "water_l": 2.0}, weather, hazards_135, 18.0 + 0.1)
		total_shed_135 += float(step_res["shed_kwh"])

	t.assert_gt(total_shed_135, 0.0, "135 kWh pack exhausts usable reserve and sheds under 92 kWh outage")
	t.assert_true(
		hazards_135.active_hazards.has("battery_low_soc") or hazards_135.active_hazards.has("power_shed"),
		"135 kWh pack raises low-SOC/shed hazard"
	)

	var sim_140 := PowerWaterThermalSim.new()
	sim_140.battery_capacity_kwh = 140.0
	sim_140.battery_soc_kwh = 140.0
	sim_140.battery_floor_kwh = 35.0
	sim_140.enforce_floor_protection = true
	sim_140.generator_enabled = false
	var hazards_140 := HazardEngine.new()

	var total_shed_140 := 0.0
	for i in range(23):
		var step_res := sim_140.step_hours(1.0, {"electrical_kw": 4.0, "water_l": 2.0}, weather, hazards_140, 18.0 + 0.1)
		total_shed_140 += float(step_res["shed_kwh"])

	t.assert_near(total_shed_140, 0.0, 1e-4, "140 kWh pack survives 92 kWh outage with zero shed")
	t.assert_gt(sim_140.battery_soc_kwh, sim_140.battery_floor_kwh, "140 kWh pack remains above 35 kWh floor")


func _test_extreme_unsafe_override_and_recovery(t: TestHarness) -> void:
	var sim := PowerWaterThermalSim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()
	weather.set_regime("hurricane_squall")

	sim.enforce_floor_protection = false
	sim.generator_enabled = false
	sim.water_makeup_outage = true
	sim.battery_soc_kwh = 50.0
	sim.water_cistern_l = 30.0

	# 60 kW overload + heavy water draw during hurricane_squall
	var res := sim.step_hours(2.0, {"electrical_kw": 60.0, "water_l": 100.0}, weather, hazards, 12.0)

	t.assert_true(sim.breaker_tripped, "60 kW overload trips breaker_tripped = true")
	t.assert_gt(float(res["shed_kwh"]), 0.0, "overload sheds unserved load")
	t.assert_gt(float(res["water_shortfall_l"]), 0.0, "water shortfall recorded when cistern empties")
	t.assert_true(sim.battery_soc_kwh >= 0.0 and not is_nan(sim.battery_soc_kwh) and not is_inf(sim.battery_soc_kwh), "battery_soc_kwh finite and >= 0")
	t.assert_true(sim.water_cistern_l >= 0.0 and not is_nan(sim.water_cistern_l) and not is_inf(sim.water_cistern_l), "water_cistern_l finite and >= 0")
	t.assert_true(not is_nan(sim.subsurface_temp_c) and not is_inf(sim.subsurface_temp_c), "subsurface_temp_c finite")

	var saw_red := false
	for h in hazards.list_active():
		if str(h.get("severity", "")) == "red":
			saw_red = true
			break
	t.assert_true(saw_red, "extreme override raises at least one red hazard")

	# Verify unprotected battery collapse to 0 without going negative
	sim.reset_breaker()
	t.assert_false(sim.breaker_tripped, "reset_breaker clears breaker_tripped")
	sim.battery_soc_kwh = 10.0
	var collapse_res := sim.step_hours(2.0, {"electrical_kw": 20.0, "water_l": 0.0}, weather, hazards, 22.0)
	t.assert_near(sim.battery_soc_kwh, 0.0, 1e-6, "unprotected battery clamps cleanly at 0.0 kWh")
	t.assert_gt(float(collapse_res["shed_kwh"]), 0.0, "battery collapse sheds remaining demand")
	t.assert_true(sim.breaker_tripped, "unprotected collapse trips undervoltage breaker")

	# Clean recovery after reset_breaker + daylight solar
	sim.reset_breaker()
	weather.set_regime("clear")
	var recover_res := sim.step_hours(1.0, {"electrical_kw": 4.0, "water_l": 0.0}, weather, hazards, 12.0)
	t.assert_false(sim.breaker_tripped, "breaker stays clear after safe reset")
	t.assert_near(float(recover_res["shed_kwh"]), 0.0, 1e-6, "zero shed after recovery")
	t.assert_gt(sim.battery_soc_kwh, 0.0, "battery recharges after recovery")

	# Energy conservation during breaker trip & thermal overheat check
	var trip_lhs := float(res["solar_kwh"]) + float(res["gen_kwh"]) + float(res["batt_discharge_kwh"])
	var trip_rhs := float(res["served_kwh"]) + float(res["batt_charge_kwh"]) + float(res["curtailed_kwh"])
	t.assert_near(trip_lhs, trip_rhs, 1e-4, "bus energy conserved even during breaker trip")

	var hot_sim := PowerWaterThermalSim.new()
	var hot_hazards := HazardEngine.new()
	hot_sim.step_hours(12.0, {"electrical_kw": 2.0, "thermal_kw": 40.0, "water_l": 0.0}, weather, hot_hazards, 12.0)
	t.assert_gt(hot_sim.subsurface_temp_c, 34.0, "excess subsurface heat raises temperature > 34 C")
	t.assert_true(hot_hazards.has_hazard("subsurface_overheat"), "subsurface_overheat red hazard raised")

	# NaN / negative resilience
	var nan_res := hot_sim.step_hours(1.0, {"electrical_kw": NAN, "water_l": -5.0}, weather, hot_hazards, 12.0)
	t.assert_false(is_nan(float(nan_res["served_kwh"])) or is_nan(hot_sim.water_cistern_l), "NaN/negative inputs remain finite")
