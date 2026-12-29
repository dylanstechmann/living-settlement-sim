extends RefCounted


func run(t: TestHarness) -> void:
	_test_initial_and_invalid_sequences(t)
	_test_storm_3d_fl_sequence(t)
	_test_heatwave_3d_sequence(t)
	_test_save_load_roundtrip(t)
	_test_biome_weather_selection(t)
	_test_legacy_weather_biome_mismatch(t)
	_test_declarative_weather_metadata_and_paused_clear_cleanup(t)


func _test_initial_and_invalid_sequences(t: TestHarness) -> void:
	var weather := WeatherEngine.new()
	t.assert_eq(weather.active_sequence_id, "", "initial active_sequence_id is empty")
	t.assert_near(weather.sequence_start_h, 0.0, 1e-6, "initial sequence_start_h is 0")
	t.assert_near(weather.sequence_elapsed_h, 0.0, 1e-6, "initial sequence_elapsed_h is 0")
	t.assert_near(weather.sequence_duration_h, 0.0, 1e-6, "initial sequence_duration_h is 0")
	t.assert_false(weather.is_water_makeup_outage(), "initially no water makeup outage")

	var status0 := weather.get_sequence_status()
	t.assert_false(bool(status0.get("active", true)), "initial status inactive")
	t.assert_eq(str(status0.get("sequence_id", "x")), "", "initial status sequence_id empty")

	t.assert_false(weather.start_sequence("unknown_sequence", 0.0), "invalid sequence id rejected")
	t.assert_eq(weather.active_sequence_id, "", "invalid sequence does not set active_sequence_id")
	t.assert_false(weather.start_sequence("storm_3d_fl", NAN), "NaN start_h rejected")


func _test_storm_3d_fl_sequence(t: TestHarness) -> void:
	var weather := WeatherEngine.new()
	t.assert_true(weather.start_sequence("storm_3d_fl", 0.0), "storm_3d_fl starts cleanly")
	t.assert_eq(weather.active_sequence_id, "storm_3d_fl", "active_sequence_id == storm_3d_fl")
	t.assert_near(weather.sequence_duration_h, 72.0, 1e-4, "storm_3d_fl duration == 72h")

	# Day 1 morning (09:00): cloudy, no outage
	var s_d1_am := weather.step_sequence(9.0)
	t.assert_true(bool(s_d1_am.get("active", false)), "Day 1 09:00 active")
	t.assert_eq(str(s_d1_am.get("day_label", "")), "storm-day-1", "Day 1 label")
	t.assert_eq(str(s_d1_am.get("regime", "")), "cloudy", "Day 1 morning cloudy")
	t.assert_false(bool(s_d1_am.get("grid_solar_outage", true)), "Day 1 morning no grid outage")
	t.assert_false(bool(s_d1_am.get("water_makeup_outage", true)), "Day 1 morning no makeup outage")

	# Day 1 15:00-19:00: convective_storm
	var s_d1_storm := weather.step_sequence(15.5)
	t.assert_eq(str(s_d1_storm.get("regime", "")), "convective_storm", "Day 1 15:30 convective_storm")
	t.assert_eq(weather.regime, "convective_storm", "WeatherEngine.regime synced")
	t.assert_true(bool(s_d1_storm.get("grid_solar_outage", false)), "Day 1 15:30 grid outage")
	t.assert_false(bool(s_d1_storm.get("water_makeup_outage", true)), "Day 1 15:30 no makeup outage yet")
	t.assert_true(weather.is_delivery_delayed(), "Day 1 convective storm delays deliveries")

	# Day 1 19:00-22:00: evening makeup-water outage [1140, 1320] min
	var s_d1_makeup := weather.step_sequence(19.5)
	t.assert_true(bool(s_d1_makeup.get("water_makeup_outage", false)), "Day 1 19:30 water_makeup_outage == true")
	t.assert_true(weather.is_water_makeup_outage(), "is_water_makeup_outage() == true at 19:30")
	t.assert_true(weather.is_water_makeup_outage(21.75), "is_water_makeup_outage(21.75) == true")
	t.assert_false(bool(s_d1_makeup.get("grid_solar_outage", true)), "Day 1 19:30 grid outage ended")

	var s_d1_late := weather.step_sequence(22.0)
	t.assert_false(bool(s_d1_late.get("water_makeup_outage", true)), "Day 1 22:00 makeup outage ended")
	t.assert_false(weather.is_water_makeup_outage(), "is_water_makeup_outage() == false at 22:00")

	# Day 2 12:00-19:00 (36.0h..43.0h): hurricane_squall
	var s_d2_squall := weather.step_sequence(36.0)
	t.assert_eq(str(s_d2_squall.get("day_label", "")), "storm-day-2", "Day 2 label")
	t.assert_eq(str(s_d2_squall.get("regime", "")), "hurricane_squall", "Day 2 12:00 hurricane_squall")
	t.assert_true(bool(s_d2_squall.get("grid_solar_outage", false)), "Day 2 12:00 grid outage")
	t.assert_true(weather.is_delivery_delayed(), "Day 2 hurricane squall delays deliveries")
	t.assert_near(weather.solar_multiplier(12.0), 0.25, 1e-4, "Day 2 squall noon solar == 0.25")
	t.assert_false(bool(s_d2_squall.get("water_makeup_outage", true)), "Day 2 has no makeup outage")

	var s_d2_end := weather.step_sequence(43.0)
	t.assert_eq(str(s_d2_end.get("regime", "")), "cloudy", "Day 2 19:00 squall ends -> cloudy")

	# Day 3 15:00-19:00 (63.0h..67.0h): convective_storm recovery day
	var s_d3 := weather.step_sequence(63.5)
	t.assert_eq(str(s_d3.get("day_label", "")), "storm-day-3", "Day 3 label")
	t.assert_eq(str(s_d3.get("regime", "")), "convective_storm", "Day 3 15:30 convective_storm")
	t.assert_near(float(s_d3.get("remaining_h", 0.0)), 8.5, 1e-4, "remaining_h at 63.5h == 8.5h")

	# After 72.0h: sequence clears cleanly
	var s_done := weather.step_sequence(72.0)
	t.assert_false(bool(s_done.get("active", true)), "storm_3d_fl clears at 72.0h")
	t.assert_eq(weather.active_sequence_id, "", "active_sequence_id cleared after 72h")
	t.assert_eq(weather.regime, "clear", "regime returns to clear after 72h")
	t.assert_false(weather.is_water_makeup_outage(), "no makeup outage after 72h")
	t.assert_near(float(s_done.get("remaining_h", -1.0)), 0.0, 1e-6, "remaining_h == 0 after 72h")


func _test_heatwave_3d_sequence(t: TestHarness) -> void:
	var weather := WeatherEngine.new()
	var normal_15 := weather.ambient_temp_c(15.0)
	t.assert_near(normal_15, 32.0, 1e-4, "clear baseline 15:00 ambient temp is 32.0 C")

	t.assert_true(weather.start_sequence("heatwave_3d", 0.0), "heatwave_3d starts cleanly")
	t.assert_eq(weather.active_sequence_id, "heatwave_3d", "active_sequence_id == heatwave_3d")

	var peak_temp := weather.ambient_temp_c(15.0)
	t.assert_true(peak_temp >= 38.0 and peak_temp <= 43.0, "heatwave 15:00 temp in 38..43 C range")
	t.assert_near(peak_temp - normal_15, 10.5, 1e-4, "heatwave adds +10.5 C during afternoon peak")

	var s_peak := weather.step_sequence(15.0)
	t.assert_true(bool(s_peak.get("active", false)), "heatwave active at 15h")
	t.assert_eq(str(s_peak.get("regime", "")), "clear", "heatwave keeps clear sky regime")
	t.assert_near(float(s_peak.get("heatwave_temp_bonus_c", 0.0)), 10.5, 1e-4, "heatwave_temp_bonus_c == 10.5")

	var s_done := weather.step_sequence(72.0)
	t.assert_false(bool(s_done.get("active", true)), "heatwave clears at 72.0h")
	t.assert_eq(weather.active_sequence_id, "", "heatwave active_sequence_id cleared")
	t.assert_near(weather.ambient_temp_c(15.0), 32.0, 1e-4, "ambient temp returns to baseline after heatwave")

	# Manual clear_sequence() works mid-sequence
	t.assert_true(weather.start_sequence("heatwave_3d", 10.0), "heatwave restarts at 10h")
	weather.clear_sequence()
	t.assert_eq(weather.active_sequence_id, "", "clear_sequence clears active_sequence_id")
	t.assert_near(weather.ambient_temp_c(15.0), 32.0, 1e-4, "ambient temp baseline after clear_sequence")


func _test_save_load_roundtrip(t: TestHarness) -> void:
	var w1 := WeatherEngine.new()
	t.assert_true(w1.start_sequence("storm_3d_fl", 5.0), "start storm at 5.0h")
	w1.step_sequence(19.5)
	var saved := w1.to_save_dict()

	var w2 := WeatherEngine.new()
	t.assert_true(w2.from_save_dict(saved), "from_save_dict succeeds for active storm")
	t.assert_eq(w2.active_sequence_id, "storm_3d_fl", "round-trip active_sequence_id")
	t.assert_near(w2.sequence_start_h, 5.0, 1e-5, "round-trip sequence_start_h")
	t.assert_near(w2.sequence_elapsed_h, 14.5, 1e-5, "round-trip sequence_elapsed_h")
	t.assert_near(w2.sequence_duration_h, 72.0, 1e-5, "round-trip sequence_duration_h")
	t.assert_true(w2.is_water_makeup_outage(), "round-trip preserves water_makeup_outage at 19.5h")

	# Invalid dict must fail atomically without corrupting w2
	t.assert_false(w2.from_save_dict({"regime": "tornado_bogus", "active_sequence_id": ""}), "invalid regime rejected")
	t.assert_false(w2.from_save_dict({"regime": "clear", "active_sequence_id": "bogus_seq"}), "invalid sequence rejected")
	t.assert_false(w2.from_save_dict({"regime": "clear", "active_sequence_id": "storm_3d_fl", "sequence_elapsed_h": -5.0}), "negative elapsed rejected")
	t.assert_eq(w2.active_sequence_id, "storm_3d_fl", "w2 untouched after rejected loads")


func _test_biome_weather_selection(t: TestHarness) -> void:
	var home_biome := {
		"storm_3d_fl": "earth_underground_fl",
		"heatwave_3d": "earth_underground_fl",
		"mars_dust_72h": "martian_lava_tube",
		"lunar_eclipse_24h": "lunar_south_pole",
		"orbital_solar_storm_48h": "orbital_spin_ring",
	}
	var sim := SettlementSim.new()
	for biome in BiomeConfig.BIOME_IDS:
		sim.set_biome_scenario(biome)
		for seq_id: String in home_biome:
			var compatible: bool = biome == home_biome[seq_id]
			var before := sim.weather.to_save_dict()
			t.assert_eq(sim.start_weather_sequence(seq_id), compatible, "%s start in %s" % [seq_id, biome])
			if compatible:
				t.assert_eq(sim.weather.active_sequence_id, seq_id, "compatible sequence runs")
			else:
				t.assert_eq(sim.weather.to_save_dict(), before, "rejected sequence leaves existing weather unchanged")
		t.assert_true(sim.start_weather_sequence("clear"), "all biomes can clear their weather")
		t.assert_eq(sim.weather.active_sequence_id, "", "clear removes the active sequence")


func _test_legacy_weather_biome_mismatch(t: TestHarness) -> void:
	# Previous versions allowed Mars dust on Earth. Keep those saves playable.
	var old_sim := SettlementSim.new()
	old_sim.weather.start_sequence("mars_dust_72h", 0.0)
	old_sim.power_water.water_makeup_outage = true
	old_sim.hazards.raise_hazard("mars_dust_storm", "amber", "surface_yard", "Stale dust alert", 0.0)
	old_sim.hazards.raise_hazard("other_alert", "amber", "utility_core", "Unrelated alert", 0.0)
	old_sim.economy.cash_usd = 1234.0
	var raw: Dictionary = JSON.parse_string(old_sim.serialize_save_json())
	for schema in [SettlementSim.SAVE_SCHEMA, SettlementSim.SAVE_SCHEMA_V3]:
		var saved := raw.duplicate(true)
		saved["schema"] = schema
		if schema == SettlementSim.SAVE_SCHEMA_V3:
			saved.erase("biome_id")
			saved.erase("offworld_eclss")
		var loaded := SettlementSim.new()
		t.assert_true(bool(loaded.load_save_dict(saved).get("ok", false)), "old cross-biome weather does not invalidate " + schema)
		t.assert_eq(loaded.weather.active_sequence_id, "", "incompatible weather is cleared on load")
		t.assert_eq(loaded.weather.regime, "clear", "wrong-biome weather does not leave a cloudy regime")
		t.assert_false(loaded.power_water.water_makeup_outage, "incompatible sequence's water outage is cleared")
		t.assert_false(loaded.hazards.has_hazard("mars_dust_storm"), "stale dust hazard is cleared")
		t.assert_true(loaded.hazards.has_hazard("other_alert"), "unrelated hazard is preserved")
		t.assert_near(loaded.economy.cash_usd, 1234.0, 1e-6, "unrelated save state is preserved")

	# Save/3 defaults to Earth, so it cannot contain an orbital-only event.
	old_sim.weather.start_sequence("orbital_solar_storm_48h", 0.0)
	var orbital_legacy: Dictionary = JSON.parse_string(old_sim.serialize_save_json())
	orbital_legacy["schema"] = SettlementSim.SAVE_SCHEMA_V3
	orbital_legacy.erase("biome_id")
	orbital_legacy.erase("offworld_eclss")
	var target := SettlementSim.new()
	var before := target.serialize_save_json()
	t.assert_false(bool(target.load_save_dict(orbital_legacy).get("ok", true)), "orbital-only event is rejected in a save with no orbital biome")
	t.assert_true(target.serialize_save_json() == before, "rejected save does not alter current state")


func _test_declarative_weather_metadata_and_paused_clear_cleanup(t: TestHarness) -> void:
	# 1. _load_anchors() preserves declarative required_biome on catalog-merged sequences.
	var w := WeatherEngine.new()
	var fl_def: Dictionary = w._sequences.get("storm_3d_fl", {})
	t.assert_eq(str(fl_def.get("required_biome", "")), BiomeConfig.DEFAULT_BIOME_ID, "_load_anchors preserves required_biome on storm_3d_fl")

	# 2. Declarative null/empty required_biome, null delay_banner_label, and explicit per-day delivery_delayed=false override.
	w._sequences["synthetic_multi_day"] = {
		"id": "synthetic_multi_day",
		"duration_h": 48.0,
		"required_biome": null,
		"delivery_delayed": true,
		"delay_banner_label": null,
		"days": [
			{"day_index": 1, "label": "day-1", "base_regime": "clear", "delivery_delayed": false},
			{"day_index": 2, "label": "day-2", "base_regime": "clear"},
		],
	}
	t.assert_eq(w.get_required_biome("synthetic_multi_day"), "", "null required_biome returns empty string instead of <null>")
	t.assert_true(w.is_sequence_allowed_for_biome("synthetic_multi_day", "lunar_south_pole"), "null required_biome allows any biome")
	t.assert_true(w.start_sequence("synthetic_multi_day", 0.0), "synthetic declarative sequence starts")
	t.assert_false(w.is_delivery_delayed(), "explicit day_def.delivery_delayed=false overrides sequence delivery_delayed=true")
	t.assert_eq(w.get_delivery_delay_label(), "CLEAR", "null delay_banner_label falls back to regime instead of <null>")
	w.step_sequence(24.0)
	t.assert_true(w.is_delivery_delayed(), "day 2 without override inherits sequence delivery_delayed=true")

	# Explicit empty/null required_biome override on a built-in sequence clears SEQUENCE_REQUIRED_BIOME fallback.
	w._sequences["mars_dust_72h"]["required_biome"] = ""
	t.assert_eq(w.get_required_biome("mars_dust_72h"), "", "empty required_biome override clears static fallback")

	# 3. Paused set_weather_regime('clear') clears mars_dust_storm and sequence-driven water_makeup_outage while preserving manual override.
	var mars_sim := SettlementSim.new()
	mars_sim.set_biome_scenario("martian_lava_tube")
	t.assert_true(mars_sim.start_weather_sequence("mars_dust_72h"), "mars dust starts")
	mars_sim.step_hours(0.5)
	t.assert_true(mars_sim.hazards.has_hazard("mars_dust_storm"), "mars_dust_storm active during dust sequence")
	mars_sim.set_weather_regime("clear")
	t.assert_false(mars_sim.hazards.has_hazard("mars_dust_storm"), "paused set_weather_regime('clear') clears mars_dust_storm immediately")

	var fl_sim := SettlementSim.new()
	fl_sim.start_weather_sequence("storm_3d_fl")
	fl_sim.clock.sim_hours = 19.5
	fl_sim.step_hours(0.25)
	t.assert_true(fl_sim.power_water.water_makeup_outage, "storm_3d_fl sets water_makeup_outage in makeup window")
	fl_sim.set_weather_regime("clear")
	t.assert_false(fl_sim.power_water.water_makeup_outage, "paused set_weather_regime('clear') clears sequence-driven water_makeup_outage")

	var manual_sim := SettlementSim.new()
	manual_sim.power_water.water_makeup_outage = true
	manual_sim.set_weather_regime("clear")
	t.assert_true(manual_sim.power_water.water_makeup_outage, "paused set_weather_regime('clear') preserves manual water_makeup_outage")
