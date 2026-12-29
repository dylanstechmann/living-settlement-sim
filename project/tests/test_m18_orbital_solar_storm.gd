extends RefCounted

const STORM := "orbital_solar_storm_48h"
const ORBITAL := "orbital_spin_ring"
const HAZARD := "eclss_radiation_storm"


func run(t: TestHarness) -> void:
	_test_storm_phases(t)
	_test_storm_is_orbital_only(t)
	_test_unsheltered_dose_interrupts_fast_forward(t)
	_test_dose_across_phase_boundaries(t)
	_test_shelter_tradeoff(t)
	_test_new_storm_restarts_event_dose(t)
	_test_save_round_trip_and_validation(t)
	_test_weather_report_mentions_radiation(t)
	_test_storm_questions_share_routes(t)
	_test_hud_controls_and_visuals(t)
	_test_weather_menu_names_and_ends_events(t)


func _spawn_main_scene(t: TestHarness) -> Node:
	var packed: PackedScene = load("res://scenes/main.tscn")
	var main := packed.instantiate()
	t.tree.root.add_child(main)
	if not main.is_node_ready():
		main._ready()
	return main


func _free_node(t: TestHarness, node: Node) -> void:
	if node == null:
		return
	if node.get_parent() == t.tree.root:
		t.tree.root.remove_child(node)
	node.free()


func _orbital_sim() -> SettlementSim:
	var sim := SettlementSim.new()
	sim.set_biome_scenario(ORBITAL)
	sim.clock.sim_hours = 6.0
	return sim


func _severity(sim: SettlementSim) -> String:
	if not sim.hazards.has_hazard(HAZARD):
		return ""
	return str(sim.hazards.active_hazards[HAZARD].get("severity", ""))


func _test_storm_phases(t: TestHarness) -> void:
	var weather := WeatherEngine.new()
	t.assert_contains(weather.get_available_sequences(), STORM, "solar storm is listed")
	t.assert_near(weather.radiation_msv_h(), 0.0, 1e-9, "no radiation before the storm")
	t.assert_true(weather.start_sequence(STORM, 0.0), "solar storm starts")
	t.assert_near(weather.sequence_duration_h, 48.0, 1e-6, "solar storm lasts 48h")
	t.assert_near(weather.radiation_msv_h(), 5.0, 1e-6, "peak dose rate on day 1")
	t.assert_near(weather.solar_multiplier(12.0), 0.35, 1e-4, "arrays are partly safed on day 1")
	t.assert_near(weather.wind_kph(), 0.0, 1e-6, "no wind in vacuum")
	t.assert_near(weather.rain_intensity(), 0.0, 1e-6, "no rain in vacuum")
	t.assert_near(weather.ambient_temp_c(12.0), -223.15, 1e-4, "orbital solar storm uses deep-space sink temperature")
	t.assert_true(weather.is_delivery_delayed(), "docking is on hold during the storm")
	t.assert_eq(weather.get_delivery_delay_label(), "ORBITAL SOLAR STORM", "delay label names the orbital solar storm")
	weather.step_sequence(24.0)
	t.assert_near(weather.radiation_msv_h(), 2.0, 1e-6, "dose rate decays on day 2")
	t.assert_near(weather.solar_multiplier(12.0), 0.65, 1e-4, "arrays recover partly on day 2")
	weather.step_sequence(48.0)
	t.assert_eq(weather.active_sequence_id, "", "storm ends at 48h")
	t.assert_near(weather.radiation_msv_h(), 0.0, 1e-9, "radiation clears with the storm")
	t.assert_false(weather.is_delivery_delayed(), "docking resumes")
	t.assert_true(weather.start_sequence("mars_dust_72h", 0.0), "Mars dust storm starts")
	t.assert_eq(weather.get_delivery_delay_label(), "MARS DUST STORM", "delay label names the Mars dust storm")
	weather.clear_sequence()
	weather.set_regime("hurricane_squall")
	t.assert_eq(weather.get_delivery_delay_label(), "HURRICANE SQUALL", "delay label humanizes uppercase regime")
	weather.set_regime("clear")
	var corrupted := WeatherEngine.new()
	corrupted._sequences[STORM]["days"][0]["radiation_msv_h"] = NAN
	corrupted.start_sequence(STORM, 0.0)
	t.assert_near(corrupted.radiation_msv_h(), 0.0, 1e-9, "non-finite radiation reads as zero")
	t.assert_near(corrupted.radiation_dose_msv(-1.0, 49.0), 48.0, 1e-6, "integrated dose skips the bad phase and clips to storm hours")


func _test_storm_is_orbital_only(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	for biome in ["earth_underground_fl", "lunar_south_pole", "martian_lava_tube"]:
		sim.set_biome_scenario(biome)
		t.assert_false(sim.start_weather_sequence(STORM), "solar storm rejected in " + biome)
		t.assert_eq(sim.weather.active_sequence_id, "", "no sequence left running in " + biome)
	t.assert_true(sim.start_weather_sequence("mars_dust_72h"), "existing sequences still start normally")

	sim.set_biome_scenario(ORBITAL)
	t.assert_true(sim.start_weather_sequence(STORM), "solar storm starts on the orbital ring")
	t.assert_eq(_severity(sim), "amber", "starting the storm raises the amber hazard immediately")
	sim.set_weather_regime("clear")
	t.assert_near(sim.offworld_eclss.radiation_rate_msv_h, 0.0, 1e-9, "clearing weather zeroes radiation rate immediately")
	t.assert_false(sim.hazards.has_hazard(HAZARD), "clearing weather clears the hazard while paused")

	t.assert_true(sim.start_weather_sequence(STORM), "solar storm restarts cleanly")
	sim.offworld_eclss.set_controls({"storm_shelter_active": true})
	sim.step_hours(1.0)
	t.assert_eq(_severity(sim), "amber", "storm raises an amber hazard")
	t.assert_true(bool(sim.set_biome_scenario(ORBITAL).get("ok", false)), "reselecting the current biome succeeds")
	t.assert_eq(sim.weather.active_sequence_id, STORM, "reselection leaves the storm running")
	t.assert_eq(_severity(sim), "amber", "reselection preserves the hazard")
	t.assert_true(sim.offworld_eclss.storm_shelter_active, "reselection preserves shelter occupancy")
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 1.0, 1e-6, "reselection preserves crew dose")
	sim.set_biome_scenario("lunar_south_pole")
	t.assert_eq(sim.weather.active_sequence_id, "", "leaving orbit ends the storm")
	t.assert_false(sim.hazards.has_hazard(HAZARD), "leaving orbit clears the hazard")
	t.assert_false(sim.offworld_eclss.storm_shelter_active, "leaving orbit empties the shelter")
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 0.0, 1e-9, "leaving orbit clears the event dose")

	# A mismatched state (for example a direct weather mutation) ends on the next step.
	sim.weather.start_sequence(STORM, sim.clock.sim_hours)
	sim.step_hours(0.5)
	t.assert_eq(sim.weather.active_sequence_id, "", "mismatched storm is cleared on the next step")
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 0.0, 1e-9, "mismatched storm gives no dose")


func _test_unsheltered_dose_interrupts_fast_forward(t: TestHarness) -> void:
	var sim := _orbital_sim()
	t.assert_true(sim.start_weather_sequence(STORM), "storm starts")
	t.assert_near(sim.offworld_eclss.radiation_rate_msv_h, 5.0, 1e-6, "dose rate is visible before the clock moves")
	var res := sim.fast_forward(48.0)
	t.assert_true(bool(res.get("interrupted", false)), "fast-forward stops when the dose turns red")
	t.assert_eq(str(res.get("interrupt_hazard_id", "")), HAZARD, "radiation is the interrupting hazard")
	t.assert_near(float(res.get("elapsed_hours", 0.0)), 20.0, 0.5, "100 mSv at 5 mSv/h takes about 20h")
	t.assert_eq(_severity(sim), "red", "unsheltered crew reaches the red threshold")
	sim.fast_forward(48.0, false)
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 168.0, 1e-6, "full unsheltered storm is 168 mSv")
	t.assert_false(sim.hazards.has_hazard(HAZARD), "hazard clears after the storm")


func _test_dose_across_phase_boundaries(t: TestHarness) -> void:
	var sim := _orbital_sim()
	sim.start_weather_sequence(STORM)
	sim.step_hours(23.875)
	var resumed := SettlementSim.new()
	t.assert_true(bool(resumed.load_save_json(sim.serialize_save_json()).get("ok", false)), "save immediately before phase change loads")
	resumed.step_hours(0.25)
	t.assert_near(resumed.offworld_eclss.radiation_event_dose_msv, 120.25, 1e-6, "a step across hour 24 counts exposure on both sides")
	t.assert_near(resumed.offworld_eclss.radiation_rate_msv_h, 2.0, 1e-6, "current rate reflects the new phase")
	resumed.fast_forward(24.0, false)
	t.assert_near(resumed.offworld_eclss.radiation_event_dose_msv, 168.0, 1e-6, "a step across hour 48 counts only the remaining exposure")
	t.assert_near(resumed.offworld_eclss.radiation_rate_msv_h, 0.0, 1e-6, "rate clears at storm end")
	t.assert_false(resumed.hazards.has_hazard(HAZARD), "hazard clears at storm end")


func _test_shelter_tradeoff(t: TestHarness) -> void:
	var sim := _orbital_sim()
	var power_before := sim.offworld_eclss.eclss_power_kw
	var res := sim.offworld_eclss.set_controls({"storm_shelter_active": true})
	t.assert_true(bool(res.get("ok", false)), "crew can enter the shelter")
	t.assert_near(sim.offworld_eclss.eclss_power_kw - power_before, OffWorldEclssSim.SHELTER_POWER_KW, 1e-6, "shelter draws extra power")
	sim.start_weather_sequence(STORM)
	var ff := sim.fast_forward(47.0)
	t.assert_false(bool(ff.get("interrupted", true)), "sheltered crew rides out the storm")
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 33.2, 1e-6, "shelter cuts the dose by 80 percent")
	t.assert_eq(_severity(sim), "amber", "sheltered dose never turns red")
	t.assert_gt(sim.offworld_eclss.cabin_co2_ppm, 1500.0, "crowded shelter raises CO2 at default scrubbing")
	sim.offworld_eclss.set_controls({"co2_scrubber_power_kw": 0.9})
	sim.step_hours(8.0)
	t.assert_true(sim.hazards.has_hazard("eclss_co2_buildup"), "weak scrubbing in the shelter raises a CO2 hazard")
	sim.offworld_eclss.set_controls({"co2_scrubber_power_kw": 3.4})
	sim.step_hours(12.0)
	t.assert_true(sim.offworld_eclss.cabin_co2_ppm < 700.0, "stronger scrubbing fixes shelter CO2")

	t.assert_false(bool(sim.offworld_eclss.set_controls({"storm_shelter_active": 1}).get("ok", true)), "non-bool shelter value rejected")
	t.assert_true(sim.offworld_eclss.storm_shelter_active, "rejected control leaves the shelter unchanged")
	var earth := SettlementSim.new()
	earth.offworld_eclss.set_controls({"storm_shelter_active": true})
	t.assert_false(earth.offworld_eclss.storm_shelter_active, "Earth has no storm shelter")


func _test_new_storm_restarts_event_dose(t: TestHarness) -> void:
	var sim := _orbital_sim()
	sim.start_weather_sequence(STORM)
	sim.step_hours(4.0)
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 20.0, 0.1, "first storm dose accumulates")
	sim.weather.clear_sequence()
	sim.step_hours(1.0)
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 20.0, 0.1, "dose stays readable after the storm")
	sim.start_weather_sequence(STORM)
	sim.step_hours(1.0)
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 5.0, 0.1, "a new storm starts its own dose count")
	sim.clock.sim_hours = 1_000_000.0
	sim.start_weather_sequence(STORM)
	sim.step_hours(1.0)
	sim.start_weather_sequence(STORM)
	t.assert_near(sim.offworld_eclss.radiation_event_dose_msv, 0.0, 1e-6, "a late-game restart does not reuse the previous storm's dose")

	# Restarting a storm at the exact same sim_hours (e.g., paused clock) must still reset dose via sequence_instance_id.
	var same_h_sim := _orbital_sim()
	same_h_sim.clock.sim_hours = 12.0
	t.assert_true(same_h_sim.start_weather_sequence(STORM), "first storm starts at sim_hours=12.0")
	var inst1 := same_h_sim.weather.sequence_instance_id
	t.assert_gt(inst1, 0, "sequence_instance_id increments on start_sequence")
	same_h_sim.step_hours(2.0)
	t.assert_near(same_h_sim.offworld_eclss.radiation_event_dose_msv, 10.0, 0.1, "dose accumulates before same-hour restart")
	same_h_sim.clock.sim_hours = 12.0
	same_h_sim.set_weather_regime("clear")
	t.assert_true(same_h_sim.start_weather_sequence(STORM), "second storm starts at identical sim_hours=12.0")
	t.assert_gt(same_h_sim.weather.sequence_instance_id, inst1, "second storm gets strictly greater sequence_instance_id")
	t.assert_near(same_h_sim.offworld_eclss.radiation_event_dose_msv, 0.0, 1e-6, "same-sim_hours restart resets radiation_event_dose_msv via sequence_instance_id")

	# Legacy 2-arg set_radiation_environment with negative sentinel event_start_h must not repeatedly zero dose.
	var leg_eclss := OffWorldEclssSim.new()
	leg_eclss.configure_for_biome(ORBITAL)
	leg_eclss.set_radiation_environment(5.0, 10.0)
	leg_eclss.radiation_event_dose_msv = 15.0
	leg_eclss.set_radiation_environment(5.0, -1.0)
	t.assert_near(leg_eclss.radiation_event_dose_msv, 15.0, 1e-6, "2-arg negative sentinel event_start_h preserves dose")


func _test_save_round_trip_and_validation(t: TestHarness) -> void:
	var sim := _orbital_sim()
	sim.start_weather_sequence(STORM)
	sim.offworld_eclss.set_controls({"storm_shelter_active": true})
	sim.step_hours(10.0)
	var raw := sim.serialize_save_json()
	var loaded := SettlementSim.new()
	t.assert_true(bool(loaded.load_save_json(raw).get("ok", false)), "mid-storm save loads")
	t.assert_eq(loaded.weather.active_sequence_id, STORM, "storm survives the save")
	t.assert_eq(loaded.weather.sequence_instance_id, sim.weather.sequence_instance_id, "sequence_instance_id survives save/load")
	t.assert_eq(loaded.offworld_eclss.radiation_event_instance_id, sim.offworld_eclss.radiation_event_instance_id, "radiation_event_instance_id survives save/load")
	t.assert_true(loaded.offworld_eclss.storm_shelter_active, "shelter state survives the save")
	t.assert_near(loaded.offworld_eclss.radiation_rate_msv_h, 5.0, 1e-6, "dose rate is restored immediately after loading")
	sim.step_hours(2.0)
	loaded.step_hours(2.0)
	t.assert_near(loaded.offworld_eclss.radiation_event_dose_msv, 12.0, 0.1, "dose continues instead of restarting")
	t.assert_near(loaded.offworld_eclss.radiation_event_dose_msv, sim.offworld_eclss.radiation_event_dose_msv, 1e-4, "loaded run matches the original")

	# Legacy cross-biome sequences (e.g. mars_dust_72h saved on Earth) still drop only the stale sequence,
	# while newer biome-locked sequences (orbital_solar_storm_48h) fail closed atomically.
	var legacy_root: Dictionary = JSON.parse_string(raw)
	legacy_root["biome_id"] = "earth_underground_fl"
	(legacy_root["offworld_eclss"] as Dictionary)["biome_id"] = "earth_underground_fl"
	(legacy_root["weather_sequence"] as Dictionary)["active_sequence_id"] = "mars_dust_72h"
	(legacy_root["weather_sequence"] as Dictionary)["sequence_duration_h"] = 72.0
	var legacy_load := SettlementSim.new()
	t.assert_true(bool(legacy_load.load_save_dict(legacy_root).get("ok", false)), "legacy cross-biome sequence drops cleanly on load")
	t.assert_eq(legacy_load.weather.active_sequence_id, "", "legacy cross-biome sequence cleared after load")
	t.assert_eq(legacy_load.weather.sequence_instance_id, sim.weather.sequence_instance_id, "legacy cross-biome drop preserves sequence_instance_id")

	# Pre-Milestone 19 save/7 without sequence_instance_id / radiation_event_instance_id continues mid-storm dose cleanly,
	# and starting a new storm after reload resets dose cleanly.
	var pre_m19_root: Dictionary = JSON.parse_string(raw)
	(pre_m19_root["weather_sequence"] as Dictionary).erase("sequence_instance_id")
	(pre_m19_root["offworld_eclss"] as Dictionary).erase("radiation_event_instance_id")
	var pre_m19_load := SettlementSim.new()
	t.assert_true(bool(pre_m19_load.load_save_dict(pre_m19_root).get("ok", false)), "pre-M19 mid-storm save loads without instance IDs")
	pre_m19_load.step_hours(2.0)
	t.assert_near(pre_m19_load.offworld_eclss.radiation_event_dose_msv, 12.0, 0.1, "pre-M19 mid-storm save continues dose without resetting")
	t.assert_true(pre_m19_load.start_weather_sequence(STORM), "new storm on pre-M19 loaded save starts cleanly")
	t.assert_near(pre_m19_load.offworld_eclss.radiation_event_dose_msv, 0.0, 1e-6, "new storm on pre-M19 loaded save resets event dose")

	# Restarting a storm after loading a mid-storm save at the exact same sim_hours (without clearing first) resets dose.
	var same_h_reload := SettlementSim.new()
	t.assert_true(bool(same_h_reload.load_save_json(raw).get("ok", false)), "mid-storm reload succeeds for same-hour restart")
	same_h_reload.clock.sim_hours = same_h_reload.weather.sequence_start_h
	t.assert_true(same_h_reload.start_weather_sequence(STORM), "restarting storm on reloaded save at identical sim_hours succeeds")
	t.assert_near(same_h_reload.offworld_eclss.radiation_event_dose_msv, 0.0, 1e-6, "restarting storm on reloaded save resets dose")

	# A tampered save pairing orbital_solar_storm_48h with Earth must be rejected atomically.
	var bad_root: Dictionary = JSON.parse_string(raw)
	bad_root["biome_id"] = "earth_underground_fl"
	(bad_root["offworld_eclss"] as Dictionary)["biome_id"] = "earth_underground_fl"
	var guard_sim := _orbital_sim()
	t.assert_false(bool(guard_sim.load_save_dict(bad_root).get("ok", true)), "mismatched biome/storm save is rejected")
	t.assert_eq(guard_sim.biome_id, ORBITAL, "rejected save leaves existing biome untouched")
	t.assert_eq(guard_sim.offworld_eclss.biome_id, ORBITAL, "rejected save leaves ECLSS biome untouched")
	t.assert_eq(guard_sim.weather.active_sequence_id, "", "rejected save leaves weather untouched")
	t.assert_near(guard_sim.offworld_eclss.radiation_rate_msv_h, 0.0, 1e-9, "rejected save leaves dose rate untouched")

	# Loading a save whose storm was cleared must not keep a stale radiation hazard.
	var cleared_root: Dictionary = JSON.parse_string(raw)
	var cleared_seq: Dictionary = cleared_root["weather_sequence"]
	cleared_seq["active_sequence_id"] = ""
	cleared_seq["sequence_start_h"] = 0.0
	cleared_seq["sequence_elapsed_h"] = 0.0
	cleared_seq["sequence_duration_h"] = 0.0
	var cleared_load := SettlementSim.new()
	t.assert_true(bool(cleared_load.load_save_dict(cleared_root).get("ok", false)), "cleared-weather save loads")
	t.assert_eq(cleared_load.weather.active_sequence_id, "", "cleared-weather save has no active sequence")
	t.assert_near(cleared_load.offworld_eclss.radiation_rate_msv_h, 0.0, 1e-9, "cleared-weather load zeroes the dose rate")
	t.assert_false(cleared_load.hazards.has_hazard(HAZARD), "cleared-weather load removes a stale radiation hazard")
	t.assert_near(cleared_load.offworld_eclss.radiation_event_dose_msv, 10.0, 0.1, "past event dose stays readable")
	t.assert_eq(cleared_load.weather.sequence_instance_id, sim.weather.sequence_instance_id, "cleared-weather load preserves sequence_instance_id")
	t.assert_true(cleared_load.start_weather_sequence(STORM), "new storm after cleared-weather load starts cleanly")
	t.assert_near(cleared_load.offworld_eclss.radiation_event_dose_msv, 0.0, 1e-6, "new storm after cleared-weather load resets event dose")

	# Loading an active storm without its hazard block restores the derived hazard immediately.
	var no_hazard_root: Dictionary = JSON.parse_string(raw)
	(no_hazard_root["hazards"]["active_hazards"] as Dictionary).erase(HAZARD)
	var synced_load := SettlementSim.new()
	t.assert_true(bool(synced_load.load_save_dict(no_hazard_root).get("ok", false)), "save without hazard block loads")
	t.assert_true(synced_load.hazards.has_hazard(HAZARD), "active storm load restores its radiation hazard")
	t.assert_eq(_severity(synced_load), "amber", "restored storm hazard is amber below the red threshold")

	var saved := sim.offworld_eclss.to_save_dict()
	var old_save := saved.duplicate(true)
	for key in ["storm_shelter_active", "radiation_event_dose_msv", "radiation_event_start_h"]:
		old_save.erase(key)
	var old_eclss := OffWorldEclssSim.new()
	t.assert_true(old_eclss.from_save_dict(old_save), "saves from before Milestone 18 still load")
	t.assert_false(old_eclss.storm_shelter_active, "older saves default to an empty shelter")
	t.assert_near(old_eclss.radiation_event_dose_msv, 0.0, 1e-9, "older saves default to zero dose")

	# Full SettlementSim backward compatibility with a pre-Milestone 18 save/7 payload.
	var pre_m18_root: Dictionary = JSON.parse_string(raw)
	var pre_m18_seq: Dictionary = pre_m18_root["weather_sequence"]
	pre_m18_seq["active_sequence_id"] = ""
	pre_m18_seq["sequence_start_h"] = 0.0
	pre_m18_seq["sequence_elapsed_h"] = 0.0
	pre_m18_seq["sequence_duration_h"] = 0.0
	var pre_m18_eclss: Dictionary = pre_m18_root["offworld_eclss"]
	for key in ["storm_shelter_active", "radiation_event_dose_msv", "radiation_event_start_h"]:
		pre_m18_eclss.erase(key)
	var pre_m18_sim := SettlementSim.new()
	t.assert_true(bool(pre_m18_sim.load_save_dict(pre_m18_root).get("ok", false)), "full pre-Milestone 18 save/7 loads cleanly")
	t.assert_false(pre_m18_sim.offworld_eclss.storm_shelter_active, "full pre-M18 save defaults to empty shelter")
	t.assert_near(pre_m18_sim.offworld_eclss.radiation_event_dose_msv, 0.0, 1e-9, "full pre-M18 save defaults to zero dose")

	var late_game_save := saved.duplicate(true)
	late_game_save["radiation_event_start_h"] = 1e11
	t.assert_true(OffWorldEclssSim.new().from_save_dict(late_game_save), "late-game storm start hour up to 1e12 loads")

	for bad in [
		["storm_shelter_active", "yes"],
		["radiation_event_dose_msv", -1.0],
		["radiation_event_dose_msv", OffWorldEclssSim.MAX_EVENT_DOSE_MSV + 1.0],
		["radiation_event_dose_msv", NAN],
		["radiation_event_start_h", "soon"],
		["radiation_event_start_h", -2.0],
		["radiation_event_start_h", -0.5],
		["radiation_event_instance_id", "bad"],
		["radiation_event_instance_id", -2],
		["radiation_event_instance_id", 1e13],
		["radiation_event_instance_id", 1e20],
	]:
		var tampered := saved.duplicate(true)
		tampered[bad[0]] = bad[1]
		t.assert_false(OffWorldEclssSim.new().from_save_dict(tampered), "invalid %s=%s rejected" % [str(bad[0]), str(bad[1])])

	var bad_w_seq := sim.weather.to_save_dict()
	for bad_inst in [-1, "bad", 1.5, true]:
		var tampered_w := bad_w_seq.duplicate(true)
		tampered_w["sequence_instance_id"] = bad_inst
		t.assert_false(WeatherEngine.new().from_save_dict(tampered_w), "invalid sequence_instance_id=%s rejected" % str(bad_inst))
		var bad_sim_root: Dictionary = JSON.parse_string(raw)
		(bad_sim_root["weather_sequence"] as Dictionary)["sequence_instance_id"] = bad_inst
		var atomic_guard := _orbital_sim()
		t.assert_false(bool(atomic_guard.load_save_dict(bad_sim_root).get("ok", true)), "SettlementSim rejects invalid sequence_instance_id=%s atomically" % str(bad_inst))
		t.assert_eq(atomic_guard.weather.active_sequence_id, "", "rejected sequence_instance_id leaves live sim untouched")


func _test_weather_report_mentions_radiation(t: TestHarness) -> void:
	var sim := _orbital_sim()
	var router := DialogueRouter.new()
	var calm := str(router.handle_message("atlas-01", "What is the radiation level?", {"sim": sim}).get("reply", ""))
	t.assert_contains(calm, "Weather", "radiation questions reach the weather report")
	t.assert_false(calm.contains("mSv"), "no dose line without a storm")
	var pre_storm_shelter := str(router.handle_message("atlas-01", "What is the shelter status?", {"sim": sim}).get("reply", ""))
	t.assert_contains(pre_storm_shelter, "Storm shelter EMPTY", "pre-storm ECLSS shelter query reports shelter state in orbit")
	t.assert_contains(pre_storm_shelter, "0.0 mSv", "pre-storm ECLSS shelter query reports zero dose")
	sim.start_weather_sequence(STORM)
	sim.step_hours(1.0)
	var stormy := str(router.handle_message("atlas-01", "What is the radiation level?", {"sim": sim}).get("reply", ""))
	t.assert_contains(stormy, "5.0 mSv/h", "report gives the dose rate")
	t.assert_contains(stormy, "shelter EMPTY", "report gives the shelter state")
	var prompt: Dictionary = DialogueRouter.build_llm_tool_prompt("atlas-01", "What is the radiation level?", {"sim": sim})
	var snap: Dictionary = prompt.get("telemetry_snapshot", {})
	t.assert_near(float((snap.get("weather", {}) as Dictionary).get("rad_msv_h", -1.0)), 5.0, 1e-4, "snapshot exposes radiation rate")
	t.assert_near(float((snap.get("eclss", {}) as Dictionary).get("dose_msv", -1.0)), 5.0, 0.1, "snapshot exposes event dose")
	t.assert_false(bool((snap.get("eclss", {}) as Dictionary).get("shelter", true)), "snapshot exposes shelter state")
	sim.set_weather_regime("clear")
	var post_storm_empty := str(router.handle_message("atlas-01", "What is the radiation level?", {"sim": sim}).get("reply", ""))
	t.assert_contains(post_storm_empty, "5.0 mSv", "post-storm weather report retains crew dose even when shelter is empty")
	t.assert_contains(post_storm_empty, "shelter EMPTY", "post-storm weather report shows empty shelter")
	var eclss_post_storm := str(router.handle_message("atlas-01", "What is the shelter status?", {"sim": sim}).get("reply", ""))
	t.assert_contains(eclss_post_storm, "Storm shelter EMPTY", "ECLSS shelter report exposes shelter state")
	t.assert_contains(eclss_post_storm, "5.0 mSv", "ECLSS shelter report exposes retained crew dose")
	sim.offworld_eclss.set_controls({"storm_shelter_active": true})
	var residual := str(router.handle_message("atlas-01", "What is the radiation level?", {"sim": sim}).get("reply", ""))
	t.assert_contains(residual, "0.0 mSv/h", "report still shows radiation after the storm clears")
	t.assert_contains(residual, "shelter OCCUPIED", "report shows a crew still in the shelter")
	var eclss_occupied := str(router.handle_message("atlas-01", "What is the shelter status?", {"sim": sim}).get("reply", ""))
	t.assert_contains(eclss_occupied, "Storm shelter OCCUPIED", "ECLSS report shows occupied shelter")


# tools/test_dialogue_routes.cjs runs the same cases through the browser worker and the Python bridge.
func _test_storm_questions_share_routes(t: TestHarness) -> void:
	var cases: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://tests/storm_routing_cases.json"))
	t.assert_true(cases is Array and not (cases as Array).is_empty(), "storm routing cases load")
	if not cases is Array:
		return
	for entry in cases:
		var route: Dictionary = DialogueRouter.new().parse_and_route("atlas-01", str(entry["text"]))
		t.assert_eq(route.get("tool_called"), entry["tool"], "tool for: " + str(entry["text"]))
		if entry["tool"] == "report_lab_metrics":
			t.assert_eq((route.get("tool_args", {}) as Dictionary).get("lab"), entry["lab"], "lab for: " + str(entry["text"]))


func _test_hud_controls_and_visuals(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	main.set_biome_scenario(ORBITAL)
	var hud: Node = main.hud
	hud.open_panel("biome")
	var storm_btn := hud.find_child("BiomeWeatherBtn_" + STORM, true, false) as Button
	var shelter_btn := hud.find_child("EclssShelterButton", true, false) as Button
	var details := hud.find_child("EclssDetailsLabel", true, false) as Label
	var weather_selector := hud.find_child("WeatherSelector", true, false) as OptionButton
	var dust_btn := hud.find_child("BiomeWeatherBtn_mars_dust_72h", true, false) as Button
	var eclipse_btn := hud.find_child("BiomeWeatherBtn_lunar_eclipse_24h", true, false) as Button
	t.assert_true(storm_btn != null and shelter_btn != null and details != null, "storm controls exist")
	if storm_btn == null or shelter_btn == null or details == null:
		_free_node(t, main)
		return

	t.assert_false(storm_btn.disabled, "storm button is enabled on the orbital ring")
	t.assert_eq(storm_btn.tooltip_text, "", "enabled storm button has no stale disabled tooltip")
	t.assert_false(shelter_btn.disabled, "shelter button is enabled on the orbital ring")
	t.assert_contains(shelter_btn.tooltip_text, "80%", "off-world shelter tooltip shows dose reduction")
	t.assert_true(dust_btn != null and dust_btn.disabled, "Mars dust button is disabled in orbit")
	t.assert_contains(dust_btn.tooltip_text, "Available only in", "disabled Mars dust button explains why")
	t.assert_true(eclipse_btn != null and eclipse_btn.disabled, "lunar eclipse button is disabled in orbit")
	t.assert_true(weather_selector != null, "top bar weather selector exists")
	if weather_selector != null:
		for i in range(HudController.WEATHER_OPTION_ITEMS.size()):
			var entry := HudController.WEATHER_OPTION_ITEMS[i]
			var expect_disabled: bool = entry["kind"] == "sequence" and entry["id"] != STORM
			t.assert_eq(weather_selector.is_item_disabled(i), expect_disabled, "orbit disables every event but its own: " + str(entry["id"]))
			if expect_disabled:
				t.assert_contains(weather_selector.get_item_tooltip(i), "Available only in", "disabled top-bar sequence has tooltip: " + str(entry["id"]))
			else:
				t.assert_eq(weather_selector.get_item_tooltip(i), "", "enabled top-bar item clears tooltip: " + str(entry["id"]))
	main.consequence_vfx.update_from_sim(0.05)
	var sun: DirectionalLight3D = main.get_sun_light()
	var clear_energy := sun.light_energy
	storm_btn.pressed.emit()
	t.assert_eq(main.sim.weather.active_sequence_id, STORM, "storm button starts the storm")
	var vfx: Dictionary = main.consequence_vfx.update_from_sim(0.05)
	t.assert_true(bool(vfx.get("solar_storm_active", false)), "visuals report the storm")
	t.assert_gt(sun.light_energy, clear_energy * 1.3, "storm brightens the sun")

	# Satellite Desk delay banner names the orbital solar storm instead of CLEAR.
	hud.open_panel("satellite_desk")
	var sat_banner := hud.find_child("SatStormBanner", true, false) as Label
	t.assert_true(sat_banner != null, "Satellite Desk delay banner exists")
	if sat_banner != null:
		t.assert_true(sat_banner.visible, "Satellite Desk shows delay banner during orbital solar storm")
		t.assert_eq(sat_banner.autowrap_mode, TextServer.AUTOWRAP_WORD_SMART, "Satellite Desk delay banner enables word wrap")
		t.assert_contains(sat_banner.text, "ORBITAL SOLAR STORM", "delay banner names the orbital solar storm")
		t.assert_contains(sat_banner.text, "1.5x", "delay banner shows exact 1.5x orbital delay multiplier")
		t.assert_false(sat_banner.text.contains("1.75x"), "delay banner does not show 1.75x when orbital delay is 1.5x")

	# Trimmed whitespace in startWeatherSequence succeeds on orbit.
	var trimmed_start: Variant = main.invoke_bridge_method("startWeatherSequence", ["  " + STORM + "  "])
	t.assert_true(trimmed_start is Dictionary and bool((trimmed_start as Dictionary).get("ok", false)), "web bridge trims startWeatherSequence sequence id")

	hud.open_panel("biome")
	shelter_btn.pressed.emit()
	t.assert_true(main.sim.offworld_eclss.storm_shelter_active, "shelter button moves the crew in")
	hud.refresh_hud()
	t.assert_contains(shelter_btn.text, "CREW INSIDE", "shelter button shows the crew inside")
	t.assert_contains(details.text, "5.0 mSv/h outside (1.0 mSv/h crew)", "details show reduced sheltered dose rate")
	t.assert_contains(details.text, "Crew Storm Dose", "details show the storm dose")
	var bridge: Variant = main.invoke_bridge_method("setEclssControls", [{"stormShelterActive": false}])
	t.assert_true(bridge is Dictionary and bool((bridge as Dictionary).get("ok", false)), "web bridge accepts stormShelterActive")
	t.assert_false(main.sim.offworld_eclss.storm_shelter_active, "web bridge empties the shelter")

	# Mars rejects orbital storm via web bridge with an explicit error payload, and shows MARS DUST STORM on Satellite Desk.
	main.set_biome_scenario("martian_lava_tube")
	var mars_reject: Variant = main.invoke_bridge_method("startWeatherSequence", [STORM])
	t.assert_true(mars_reject is Dictionary and not bool((mars_reject as Dictionary).get("ok", true)), "Mars rejects orbital solar storm via web bridge")
	t.assert_eq(str((mars_reject as Dictionary).get("error", "")), "incompatible_biome", "web bridge reports incompatible_biome error")
	t.assert_eq(str((mars_reject as Dictionary).get("required_biome", "")), ORBITAL, "web bridge reports required_biome")
	var unknown_reject: Variant = main.invoke_bridge_method("startWeatherSequence", ["not_a_real_sequence"])
	t.assert_eq(str((unknown_reject as Dictionary).get("error", "")), "unknown_sequence", "web bridge reports unknown_sequence error")
	t.assert_true(main.start_weather_sequence("mars_dust_72h"), "Mars dust storm starts on Mars")
	hud.open_panel("satellite_desk")
	if sat_banner != null:
		t.assert_true(sat_banner.visible, "Satellite Desk shows delay banner during Mars dust storm")
		t.assert_contains(sat_banner.text, "MARS DUST STORM", "delay banner names the Mars dust storm")
	main.set_weather_regime("clear")
	hud.refresh_hud()
	if sat_banner != null:
		t.assert_false(sat_banner.visible, "Satellite Desk hides delay banner once weather clears")

	hud.open_panel("biome")
	main.set_biome_scenario("earth_underground_fl")
	hud.refresh_hud()
	if weather_selector != null:
		for i in range(HudController.WEATHER_OPTION_ITEMS.size()):
			var entry := HudController.WEATHER_OPTION_ITEMS[i]
			var expect_disabled_fl: bool = entry["id"] in ["lunar_eclipse_24h", "mars_dust_72h", STORM]
			t.assert_eq(weather_selector.is_item_disabled(i), expect_disabled_fl, "Florida disables only off-world events: " + str(entry["id"]))
			if expect_disabled_fl:
				t.assert_contains(weather_selector.get_item_tooltip(i), "Available only in", "disabled off-world item has tooltip in Florida: " + str(entry["id"]))
			else:
				t.assert_eq(weather_selector.get_item_tooltip(i), "", "enabled Earth item clears tooltip in Florida: " + str(entry["id"]))
	t.assert_true(storm_btn.disabled, "storm button is disabled in Florida")
	t.assert_true(shelter_btn.disabled, "shelter button is disabled in Florida")
	t.assert_contains(shelter_btn.tooltip_text, "pressurized off-world habitats", "disabled shelter button explains why on Earth")
	storm_btn.pressed.emit()
	t.assert_eq(main.sim.weather.active_sequence_id, "", "storm button does nothing in Florida")
	shelter_btn.pressed.emit()
	t.assert_false(main.sim.offworld_eclss.storm_shelter_active, "shelter button does nothing in Florida")
	_free_node(t, main)


func _test_weather_menu_names_and_ends_events(t: TestHarness) -> void:
	var main := _spawn_main_scene(t)
	var menu := main.hud.find_child("WeatherSelector", true, false) as OptionButton
	t.assert_true(menu != null, "top bar weather menu exists")
	if menu == null:
		_free_node(t, main)
		return
	for event in [
		["lunar_south_pole", "lunar_eclipse_24h", "1d Eclipse"],
		["martian_lava_tube", "mars_dust_72h", "3d Mars Dust"],
		[ORBITAL, STORM, "2d Solar Storm"],
	]:
		main.set_biome_scenario(event[0])
		t.assert_true(main.start_weather_sequence(event[1]), "event starts: " + event[1])
		main.hud.refresh_hud()
		t.assert_eq(menu.get_item_text(menu.selected), event[2], "top bar names the running event: " + event[1])
		# A click in the menu emits index_pressed; the button ignores a click on the entry it already shows.
		menu.get_popup().index_pressed.emit(0)
		t.assert_eq(main.sim.weather.active_sequence_id, "", "choosing Clear ends the event: " + event[1])
		t.assert_eq(menu.get_item_text(menu.selected), "Clear", "top bar shows Clear afterwards: " + event[1])

	var storm_idx := -1
	for i in range(menu.item_count):
		if menu.get_item_text(i) == "2d Solar Storm":
			storm_idx = i
			break
	t.assert_true(storm_idx >= 0, "2d Solar Storm item exists in top bar menu")
	if storm_idx >= 0:
		menu.get_popup().index_pressed.emit(storm_idx)
		t.assert_eq(main.sim.weather.active_sequence_id, STORM, "the solar storm also starts from the top bar")
	_free_node(t, main)
