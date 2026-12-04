extends RefCounted


func run(t: TestHarness) -> void:
	_test_animals_training_feeding_and_weather_exposure(t)
	_test_sports_court_and_gym_zero_lockout(t)
	_test_settlement_m2_wiring_and_storm_propagation(t)
	_test_save_v1_migration_and_save_v2_atomic_rollback(t)


func _test_animals_training_feeding_and_weather_exposure(t: TestHarness) -> void:
	var rec := RecreationAndAnimalsSim.new()
	var kitchen := KitchenSim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()

	t.assert_eq(rec.animals.size(), 2, "initial animals list has 2 companions")
	var rover := rec.get_animal("rover-01")
	var clover := rec.get_animal("clover-02")
	t.assert_eq(str(rover.get("id", "")), "rover-01", "rover-01 present")
	t.assert_eq(str(clover.get("id", "")), "clover-02", "clover-02 present")
	for req_key in ["id", "name", "species", "obedience_pct", "hunger_pct", "hydration_pct", "health_pct", "mood_pct", "sheltered", "last_command"]:
		t.assert_true(rover.has(req_key), "rover-01 has field " + req_key)
		t.assert_true(clover.has(req_key), "clover-02 has field " + req_key)

	# Train sit & fetch -> raises obedience & mood, raises hunger
	var ob_before := float(rover["obedience_pct"])
	var hunger_before := float(rover["hunger_pct"])
	var sit_res := rec.train_animal("rover-01", "sit")
	t.assert_true(bool(sit_res.get("ok", false)), "train_animal('rover-01', 'sit') succeeds")
	t.assert_gt(float(rec.get_animal("rover-01")["obedience_pct"]), ob_before, "sit raises obedience_pct")
	t.assert_gt(float(rec.get_animal("rover-01")["hunger_pct"]), hunger_before, "sit raises hunger_pct")
	t.assert_eq(str(rec.get_animal("rover-01")["last_command"]), "sit", "last_command recorded as sit")

	var ob_after_sit := float(rec.get_animal("rover-01")["obedience_pct"])
	var fetch_res := rec.train_animal("rover-01", "fetch")
	t.assert_true(bool(fetch_res.get("ok", false)), "train_animal('rover-01', 'fetch') succeeds")
	t.assert_gt(float(rec.get_animal("rover-01")["obedience_pct"]), ob_after_sit, "fetch raises obedience_pct further")
	t.assert_eq(str(rec.get_animal("rover-01")["last_command"]), "fetch", "last_command recorded as fetch")

	var heel_res := rec.train_animal("clover-02", "heel")
	var agility_res := rec.train_animal("clover-02", "agility")
	t.assert_true(bool(heel_res.get("ok", false)) and bool(agility_res.get("ok", false)), "heel and agility drills succeed")

	var bad_animal := rec.train_animal("unknown-99", "sit")
	t.assert_false(bool(bad_animal.get("ok", true)), "unknown animal rejected")
	var bad_drill := rec.train_animal("rover-01", "backflip")
	t.assert_false(bool(bad_drill.get("ok", true)), "unknown drill rejected")

	# Feed animals from KitchenSim -> consumes kitchen stock and lowers hunger
	rec.get_animal("rover-01")["hunger_pct"] = 65.0
	rec.get_animal("clover-02")["hunger_pct"] = 70.0
	var raw_before := kitchen.raw_food_kg
	var feed_res := rec.feed_animals(kitchen)
	t.assert_true(bool(feed_res.get("ok", false)), "feed_animals succeeds with kitchen stock")
	t.assert_eq(int(feed_res.get("animals_fed", 0)), 2, "both animals fed")
	t.assert_true(kitchen.raw_food_kg < raw_before, "feed_animals consumes kitchen.raw_food_kg")
	t.assert_true(float(rec.get_animal("rover-01")["hunger_pct"]) < 65.0, "rover-01 hunger_pct lowered by feeding")
	t.assert_true(float(rec.get_animal("clover-02")["hunger_pct"]) < 70.0, "clover-02 hunger_pct lowered by feeding")

	# Empty kitchen rejects feeding cleanly
	var empty_kitchen := KitchenSim.new()
	empty_kitchen.raw_food_kg = 0.0
	empty_kitchen.prepared_meals = 0.0
	var fail_feed := rec.feed_animals(empty_kitchen)
	t.assert_false(bool(fail_feed.get("ok", true)), "feed_animals fails cleanly when kitchen has no food")

	# Review Focus #2: leaving animals unsheltered during hurricane_squall drops health & mood and raises hazard (no lockout!)
	rec.toggle_pen_shelter(false)
	t.assert_false(bool(rec.get_animal("rover-01")["sheltered"]), "toggle_pen_shelter(false) unshelters rover-01")
	t.assert_false(bool(rec.get_animal("clover-02")["sheltered"]), "toggle_pen_shelter(false) unshelters clover-02")

	weather.set_regime("hurricane_squall")
	var health_before := float(rec.get_animal("rover-01")["health_pct"])
	var mood_before := float(rec.get_animal("rover-01")["mood_pct"])
	rec.step_hours(2.0, weather, kitchen, 0.0, 0.0, 0.0, hazards, 10.0)
	t.assert_true(float(rec.get_animal("rover-01")["health_pct"]) < health_before, "unsheltered hurricane_squall drops health_pct")
	t.assert_true(float(rec.get_animal("rover-01")["mood_pct"]) < mood_before, "unsheltered hurricane_squall drops mood_pct")
	t.assert_true(hazards.has_hazard("animal_weather_exposure"), "unsheltered hurricane_squall raises animal_weather_exposure")
	if hazards.has_hazard("animal_weather_exposure"):
		var h: Dictionary = hazards.active_hazards["animal_weather_exposure"]
		t.assert_eq(str(h.get("zone", "")), "animal_pen", "animal_weather_exposure zone is animal_pen")
		t.assert_eq(str(h.get("severity", "")), "red", "hurricane_squall animal exposure severity is red")

	# Sheltering clears weather exposure hazard cleanly
	rec.toggle_pen_shelter(true)
	rec.step_hours(0.5, weather, kitchen, 0.0, 0.0, 0.0, hazards, 11.0)
	t.assert_false(hazards.has_hazard("animal_weather_exposure"), "sheltering clears animal_weather_exposure hazard")

	# Heatwave unsheltered also raises animal_weather_exposure
	weather.start_sequence("heatwave_3d", 0.0)
	weather.step_sequence(15.0)
	rec.toggle_pen_shelter(false)
	rec.step_hours(1.0, weather, kitchen, 0.0, 0.0, 0.0, hazards, 15.0)
	t.assert_true(hazards.has_hazard("animal_weather_exposure"), "unsheltered heatwave_3d raises animal_weather_exposure")


func _test_sports_court_and_gym_zero_lockout(t: TestHarness) -> void:
	var rec := RecreationAndAnimalsSim.new()
	var kitchen := KitchenSim.new()
	var hazards := HazardEngine.new()

	# Sports court mode switch + kick & goal tracking
	t.assert_eq(str(rec.sports["mode"]), "soccer", "default sport mode is soccer")
	t.assert_true(rec.set_sport_mode("tennis"), "set_sport_mode('tennis') succeeds")
	t.assert_eq(str(rec.sports["mode"]), "tennis", "sport mode updated to tennis")
	t.assert_false(rec.set_sport_mode("polo"), "invalid sport mode rejected")
	t.assert_eq(str(rec.sports["mode"]), "tennis", "invalid mode leaves sport mode unchanged")
	t.assert_true(rec.set_sport_mode("soccer"), "set_sport_mode('soccer') switches back")

	var kick_p := rec.record_kick(9.5, false)
	var kick_r := rec.record_kick(7.0, true)
	t.assert_true(bool(kick_p.get("ok", false)) and bool(kick_r.get("ok", false)), "player and robot kicks succeed")
	t.assert_eq(int(rec.sports["rallies_completed"]), 2, "rallies_completed tracked across kicks")
	rec.record_goal("player")
	rec.record_goal("player")
	rec.record_goal("robot")
	t.assert_eq(int(rec.sports["player_score"]), 2, "player_score == 2")
	t.assert_eq(int(rec.sports["robot_score"]), 1, "robot_score == 1")

	# Weightlifting nominal lift at 60 kg
	t.assert_near(float(rec.gym["barbell_load_kg"]), 60.0, 1e-4, "default barbell_load_kg == 60 kg")
	var str_before := float(rec.gym["player_strength_index"])
	var nom_lift := rec.perform_lift_set(5, kitchen, hazards, 1.0)
	t.assert_true(bool(nom_lift.get("ok", false)), "nominal 60 kg lift succeeds")
	t.assert_false(bool(nom_lift.get("overloaded", true)), "nominal 60 kg lift is not overloaded")
	t.assert_eq(int(rec.gym["reps_completed"]), 5, "reps_completed incremented to 5")
	t.assert_gt(float(rec.gym["player_strength_index"]), str_before, "nominal lift builds player_strength_index")
	t.assert_false(hazards.has_hazard("gym_overload_strain"), "nominal lift raises no strain hazard")

	# Review Focus #2: extreme 300 kg and 220 kg fatigued lift accepted without clamping or banning
	rec.set_barbell_load_kg(300.0)
	t.assert_near(float(rec.gym["barbell_load_kg"]), 300.0, 1e-4, "300 kg barbell load stored verbatim without clamp")
	rec.set_barbell_load_kg(220.0)
	t.assert_near(float(rec.gym["barbell_load_kg"]), 220.0, 1e-4, "220 kg barbell load stored verbatim without clamp")

	rec.gym["player_fatigue_pct"] = 55.0
	var stam_before := kitchen.crew_stamina_pct
	var fat_before := float(rec.gym["player_fatigue_pct"])
	var heavy_lift := rec.perform_lift_set(5, kitchen, hazards, 2.0)
	t.assert_true(bool(heavy_lift.get("ok", false)), "220 kg fatigued lift executes without lockout")
	t.assert_true(bool(heavy_lift.get("overloaded", false)), "220 kg fatigued lift flags overloaded == true")
	t.assert_true(bool(rec.gym["strain_warning_active"]), "strain_warning_active set true")
	t.assert_gt(float(rec.gym["player_fatigue_pct"]), fat_before, "220 kg fatigued lift raises player_fatigue_pct")
	t.assert_true(kitchen.crew_stamina_pct < stam_before, "220 kg fatigued lift drains kitchen.crew_stamina_pct")
	t.assert_true(hazards.has_hazard("gym_overload_strain"), "220 kg fatigued lift raises gym_overload_strain hazard")
	if hazards.has_hazard("gym_overload_strain"):
		var gh: Dictionary = hazards.active_hazards["gym_overload_strain"]
		t.assert_eq(str(gh.get("zone", "")), "gym_rack", "gym_overload_strain zone is gym_rack")
		t.assert_true(str(gh.get("severity", "")) in ["amber", "red"], "gym_overload_strain severity is amber/red")

	# NaN/Inf sanitization
	rec.set_barbell_load_kg(NAN)
	t.assert_near(float(rec.gym["barbell_load_kg"]), 220.0, 1e-4, "NaN barbell load ignored safely")
	rec.set_barbell_load_kg(INF)
	t.assert_near(float(rec.gym["barbell_load_kg"]), 220.0, 1e-4, "Inf barbell load ignored safely")

	# RecreationAndAnimalsSim save/load roundtrip & atomic rejection
	var saved := rec.to_save_dict()
	var rec2 := RecreationAndAnimalsSim.new()
	t.assert_true(rec2.from_save_dict(saved), "RecreationAndAnimalsSim valid save loads")
	t.assert_eq(int(rec2.sports["player_score"]), 2, "sports player_score roundtrips")
	t.assert_near(float(rec2.gym["barbell_load_kg"]), 220.0, 1e-4, "gym barbell_load_kg roundtrips")
	t.assert_true(bool(rec2.gym["strain_warning_active"]), "gym strain_warning_active roundtrips")

	var bad_rec := saved.duplicate(true)
	(bad_rec["sports"] as Dictionary)["mode"] = "invalid_sport"
	t.assert_false(rec2.from_save_dict(bad_rec), "invalid sports.mode rejected")
	t.assert_eq(str(rec2.sports["mode"]), "soccer", "atomic reject preserves live sports.mode")


func _test_settlement_m2_wiring_and_storm_propagation(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	t.assert_eq(SettlementSim.SAVE_SCHEMA, "living-settlement-sim/save/3", "SettlementSim.SAVE_SCHEMA == living-settlement-sim/save/3")
	t.assert_true(sim.bio_labs is BioLabsSim, "SettlementSim owns BioLabsSim")
	t.assert_true(sim.kitchen is KitchenSim, "SettlementSim owns KitchenSim")
	t.assert_true(sim.recreation is RecreationAndAnimalsSim, "SettlementSim owns RecreationAndAnimalsSim")
	t.assert_false(bool(sim.voice_settings.get("stt_enabled", true)), "default voice_settings.stt_enabled == false (Keyboard-Only)")
	t.assert_false(bool(sim.voice_settings.get("tts_enabled", true)), "default voice_settings.tts_enabled == false (Keyboard-Only)")
	t.assert_near(float(sim.voice_settings.get("tts_rate", 0.0)), 1.0, 1e-4, "default voice_settings.tts_rate == 1.0")
	t.assert_eq(str(sim.voice_settings.get("provider_mode", "")), "offline_deterministic", "default provider_mode == offline_deterministic")
	t.assert_eq(str(sim.voice_settings.get("local_endpoint_url", "")), "http://127.0.0.1:11434", "default local_endpoint_url is loopback")

	# BioLabs RP feeds into economy.research_points when bioprint construct completes
	var sim_rp := SettlementSim.new()
	var sim_ctrl := SettlementSim.new()
	t.assert_true(bool(sim_rp.bio_labs.start_bioprint_batch("vascular_scaffold").get("ok", false)), "bioprint batch started on SettlementSim")
	sim_rp.step_hours(5.0)
	sim_ctrl.step_hours(5.0)
	t.assert_eq(int(sim_rp.bio_labs.bioprinting["completed_constructs"]), 1, "bioprint batch completed via SettlementSim stepping")
	t.assert_gt(sim_rp.economy.research_points, sim_ctrl.economy.research_points + 10.0, "completed bioprint construct credited RP to economy.research_points")

	# Robot activity hours propagate into recreation (animal training, sports court, weightlifting) and kitchen
	var sim_rob := SettlementSim.new()
	sim_rob.robots.set_robot_zone("atlas-01", "animal_pen")
	sim_rob.robots.assign_task("atlas-01", "animal_training", "animal_pen")
	sim_rob.robots.set_robot_zone("pocketpal-02", "sports_court")
	sim_rob.robots.assign_task("pocketpal-02", "sports_soccer_tennis", "sports_court")
	var ob0 := float(sim_rob.recreation.get_animal("rover-01")["obedience_pct"])
	sim_rob.step_hours(1.0)
	t.assert_gt(float(sim_rob.recreation.get_animal("rover-01")["obedience_pct"]), ob0, "robot animal_training raises animal obedience via SettlementSim")
	t.assert_gt(float(sim_rob.recreation.sports["rallies_completed"]), 0.0, "robot sports_soccer_tennis increments rallies_completed via SettlementSim")

	# Robot weightlifting & kitchen_prep propagation + synchronous diaper RP credit
	sim_rob.robots.set_robot_zone("atlas-01", "gym_rack")
	sim_rob.robots.assign_task("atlas-01", "weightlifting", "gym_rack")
	sim_rob.robots.set_robot_zone("pocketpal-02", "kitchen")
	sim_rob.robots.assign_task("pocketpal-02", "kitchen_prep", "kitchen")
	sim_rob.kitchen.prepared_meals = 1.0
	var gym_reps0 := int(sim_rob.recreation.gym["reps_completed"])
	sim_rob.step_hours(1.0)
	t.assert_gt(float(sim_rob.recreation.gym["reps_completed"]), float(gym_reps0), "robot weightlifting increments gym reps via SettlementSim")
	t.assert_gt(sim_rob.kitchen.prepared_meals, 1.0, "robot kitchen_prep cooks meals when stock < 3 via SettlementSim")

	var rp_before_diaper := sim_rob.economy.research_points
	var diaper_res := sim_rob.run_diaper_test_cycle()
	t.assert_true(bool(diaper_res.get("passed", false)), "SettlementSim.run_diaper_test_cycle() passes at nominal settings")
	t.assert_near(sim_rob.economy.research_points - rp_before_diaper, BioLabsSim.DIAPER_CYCLE_RP, 1e-4, "run_diaper_test_cycle credits RP to economy")

	# BioLabs + Kitchen electrical loads feed into PowerWaterThermalSim demand_kwh (1.0 h = 4x 0.25 h substeps)
	var sim_idle := SettlementSim.new()
	var sim_busy := SettlementSim.new()
	sim_busy.bio_labs.start_bioprint_batch("vascular_scaffold")
	sim_busy.bio_labs.start_regen_assay(sim_busy.economy)
	var s_idle := sim_idle.step_hours(1.0)
	var s_busy := sim_busy.step_hours(1.0)
	t.assert_gt(
		float((s_busy["power_water"] as Dictionary)["demand_kwh"]),
		float((s_idle["power_water"] as Dictionary)["demand_kwh"]) + 0.25,
		"active BioLabs benches increase PowerWaterThermalSim electrical demand (> 1.0 kW delta per 0.25 h substep)"
	)
	t.assert_true(
		sim_busy.power_water.battery_soc_kwh < sim_idle.power_water.battery_soc_kwh - 1.0,
		"active BioLabs benches draw > 1.0 kWh extra battery energy over 1.0 h night step"
	)

	# Manual water_makeup_outage override preserved when NO weather sequence is active
	var sim_manual := SettlementSim.new()
	sim_manual.power_water.water_makeup_outage = true
	sim_manual.step_hours(1.0)
	t.assert_true(sim_manual.power_water.water_makeup_outage, "manual water_makeup_outage preserved when no sequence active")

	# Review Focus #5: storm_3d_fl Day 1 water-makeup outage and Day 2 squall across +48h fast-forward
	var sim_storm := SettlementSim.new()
	sim_storm.recreation.toggle_pen_shelter(false)
	t.assert_true(sim_storm.weather.start_sequence("storm_3d_fl", 0.0), "storm_3d_fl started at 0.0h")

	# Step to Day 1 19:30 (inside [19:00..22:00] water makeup outage window)
	sim_storm.fast_forward(19.5, false)
	t.assert_true(sim_storm.power_water.water_makeup_outage, "storm_3d_fl Day 1 19:30 drives power_water.water_makeup_outage == true")
	var cistern_19_5 := sim_storm.power_water.water_cistern_l
	sim_storm.step_hours(2.0) # 19:30 -> 21:30 still in makeup outage
	t.assert_true(sim_storm.power_water.water_makeup_outage, "storm_3d_fl Day 1 21:30 still in water makeup outage")
	t.assert_true(sim_storm.power_water.water_cistern_l < cistern_19_5, "cistern drains during Day 1 water makeup outage")

	# Advance into Day 2 hurricane squall (12:00..19:00 => 36h..43h, stop at 38.0h)
	sim_storm.fast_forward(16.5, false) # 21.5 + 16.5 = 38.0h
	t.assert_eq(sim_storm.weather.regime, "hurricane_squall", "storm_3d_fl Day 2 14:00 (38h) is hurricane_squall")
	t.assert_false(sim_storm.power_water.water_makeup_outage, "Day 2 clears Day 1 water_makeup_outage")
	t.assert_true(sim_storm.hazards.has_hazard("animal_weather_exposure"), "unsheltered animals during Day 2 squall raise animal_weather_exposure")

	# Complete full +48h (from 38.0h -> 48.0h) and confirm finite non-negative state & no breaker trip
	sim_storm.fast_forward(10.0, false)
	t.assert_near(sim_storm.clock.sim_hours, 48.0, 1e-3, "storm_3d_fl advanced to 48.0h")
	t.assert_eq(sim_storm.weather.active_sequence_id, "storm_3d_fl", "storm_3d_fl still active at 48.0h")
	t.assert_false(sim_storm.power_water.breaker_tripped, "default idle loads do not overload 45 kW bus during storm")
	t.assert_false(is_nan(sim_storm.power_water.battery_soc_kwh), "battery_soc_kwh finite after 48h storm")
	t.assert_false(is_nan(sim_storm.kitchen.fridge_temp_c), "fridge_temp_c finite after 48h storm")

	# Advance past 72h -> sequence clears cleanly to clear sky
	sim_storm.fast_forward(24.5, false)
	t.assert_eq(sim_storm.weather.active_sequence_id, "", "storm_3d_fl clears after 72h")
	t.assert_eq(sim_storm.weather.regime, "clear", "weather returns to clear after 72h storm sequence")
	t.assert_false(sim_storm.power_water.water_makeup_outage, "water_makeup_outage cleared after sequence end")


func _test_save_v1_migration_and_save_v2_atomic_rollback(t: TestHarness) -> void:
	# 1. Build a genuine M1 living-settlement-sim/save/1 payload (ONLY 9 M1 sections, NO M2 keys!)
	var src := SettlementSim.new()
	src.clock.sim_hours = 42.25
	src.clock.set_speed(10.0)
	src.weather.set_regime("cloudy")
	src.economy.cash_usd = 7777.5
	src.economy.research_points = 91.25
	src.power_water.battery_soc_kwh = 99.5
	src.power_water.water_cistern_l = 510.0
	src.hydro.target_temp_c = 25.5
	src.hydro.crop_health_pct = 82.0
	src.hazards.raise_hazard("legacy_alert", "amber", "grow_room", "Legacy v1 alert", 42.25)

	var v2_dict: Dictionary = JSON.parse_string(src.serialize_save_json())
	var v1_dict := {"schema": "living-settlement-sim/save/1"}
	for m1_sec in SettlementSim.REQUIRED_SAVE_SECTIONS:
		v1_dict[m1_sec] = v2_dict[m1_sec]
	var v1_json := JSON.stringify(v1_dict, "  ", true)

	# Dirty target sim's M2 subsystems before loading v1
	var target := SettlementSim.new()
	target.bio_labs.bioprinting["completed_constructs"] = 9
	target.kitchen.prepared_meals = 1.0
	target.kitchen.fridge_enabled = false
	target.recreation.set_barbell_load_kg(240.0)
	target.recreation.record_goal("player")
	target.voice_settings["stt_enabled"] = true
	target.voice_settings["tts_enabled"] = true
	target.weather.start_sequence("heatwave_3d", 0.0)

	var v1_res := target.load_save_json(v1_json)
	t.assert_true(bool(v1_res.get("ok", false)), "genuine M1 save/1 payload loads cleanly")
	t.assert_eq(str(v1_res.get("error", "err")), "", "no error loading save/1")

	# Verify M1 state preserved
	t.assert_near(target.clock.sim_hours, 42.25, 1e-4, "save/1 clock.sim_hours restored")
	t.assert_near(target.economy.cash_usd, 7777.5, 1e-4, "save/1 cash_usd restored")
	t.assert_near(target.economy.research_points, 91.25, 1e-4, "save/1 research_points restored")
	t.assert_eq(target.weather.regime, "cloudy", "save/1 weather.regime restored")
	t.assert_near(target.power_water.battery_soc_kwh, 99.5, 1e-4, "save/1 battery_soc_kwh restored")
	t.assert_near(target.hydro.target_temp_c, 25.5, 1e-4, "save/1 hydro.target_temp_c restored")
	t.assert_true(target.hazards.has_hazard("legacy_alert"), "save/1 active hazard restored")

	# Verify M2 subsystems cleanly initialized to safe defaults
	t.assert_eq(int(target.bio_labs.bioprinting["completed_constructs"]), 0, "save/1 resets bio_labs to safe default")
	t.assert_true(target.kitchen.fridge_enabled, "save/1 resets kitchen.fridge_enabled to true default")
	t.assert_near(target.kitchen.prepared_meals, 8.0, 1e-4, "save/1 resets kitchen.prepared_meals to default 8.0")
	t.assert_near(float(target.recreation.gym["barbell_load_kg"]), 60.0, 1e-4, "save/1 resets gym barbell load to 60 kg")
	t.assert_eq(int(target.recreation.sports["player_score"]), 0, "save/1 resets sports player_score to 0")
	t.assert_false(bool(target.voice_settings["stt_enabled"]), "save/1 resets voice_settings.stt_enabled to Keyboard-Only false")
	t.assert_false(bool(target.voice_settings["tts_enabled"]), "save/1 resets voice_settings.tts_enabled to Keyboard-Only false")
	t.assert_eq(target.weather.active_sequence_id, "", "save/1 clears active weather sequence")

	# 2. Paused save/2 round-trip preserves get_closed_loop_autonomy_pct() and all M2 subsystems
	var sim_v2 := SettlementSim.new()
	sim_v2.clock.sim_hours = 19.5
	sim_v2.clock.set_speed(0.0) # paused!
	sim_v2.weather.start_sequence("storm_3d_fl", 0.0)
	sim_v2.weather.step_sequence(19.5)
	sim_v2.bio_labs.set_bioprint_controls(190.0, 41.0, 32.0, false)
	sim_v2.bio_labs.start_bioprint_batch("cornea_sheet")
	sim_v2.bio_labs.bioprinting["completed_constructs"] = 2
	sim_v2.kitchen.raw_food_kg = 9.25
	sim_v2.kitchen.prepared_meals = 5.5
	sim_v2.kitchen.fridge_enabled = false
	sim_v2.recreation.train_animal("rover-01", "fetch")
	sim_v2.recreation.set_sport_mode("tennis")
	sim_v2.recreation.record_goal("player")
	sim_v2.recreation.set_barbell_load_kg(185.0)
	sim_v2.voice_settings = {
		"stt_enabled": true,
		"tts_enabled": true,
		"tts_rate": 1.25,
		"provider_mode": "local_loopback_llm",
		"local_endpoint_url": "http://127.0.0.1:11434",
	}
	sim_v2.last_power_self_frac = 0.62
	sim_v2.last_water_self_frac = 0.74
	sim_v2.last_food_self_frac = 0.55
	var autonomy_before := sim_v2.get_closed_loop_autonomy_pct()

	var raw_v2 := sim_v2.serialize_save_json()
	var parsed_v2: Dictionary = JSON.parse_string(raw_v2)
	t.assert_eq(str(parsed_v2.get("schema", "")), "living-settlement-sim/save/3", "serialized schema is living-settlement-sim/save/3")
	t.assert_true(parsed_v2.has("telemetry_cache"), "save/2 includes telemetry_cache")
	t.assert_true(parsed_v2.has("weather_sequence"), "save/2 includes weather_sequence")
	t.assert_true(parsed_v2.has("bio_labs"), "save/2 includes bio_labs")
	t.assert_true(parsed_v2.has("kitchen"), "save/2 includes kitchen")
	t.assert_true(parsed_v2.has("recreation"), "save/2 includes recreation")
	t.assert_true(parsed_v2.has("voice_settings"), "save/2 includes voice_settings")

	var loaded_v2 := SettlementSim.new()
	var bio_ref := loaded_v2.bio_labs
	var kitchen_ref := loaded_v2.kitchen
	var rec_ref := loaded_v2.recreation
	var voice_ref := loaded_v2.voice_settings
	var load_v2_res := loaded_v2.load_save_json(raw_v2)
	t.assert_true(bool(load_v2_res.get("ok", false)), "valid save/2 loads cleanly")
	t.assert_true(loaded_v2.bio_labs == bio_ref, "load_save_json preserves bio_labs object reference")
	t.assert_true(loaded_v2.kitchen == kitchen_ref, "load_save_json preserves kitchen object reference")
	t.assert_true(loaded_v2.recreation == rec_ref, "load_save_json preserves recreation object reference")
	t.assert_true(loaded_v2.voice_settings == voice_ref, "load_save_json preserves voice_settings dictionary reference")
	t.assert_true(loaded_v2.clock.paused, "paused state preserved on save/2 load")
	t.assert_near(loaded_v2.get_closed_loop_autonomy_pct(), autonomy_before, 1e-4, "paused save/2 round-trip preserves get_closed_loop_autonomy_pct()")
	t.assert_eq(loaded_v2.weather.active_sequence_id, "storm_3d_fl", "save/2 preserves weather_sequence active_sequence_id")
	t.assert_true(loaded_v2.weather.is_water_makeup_outage(), "save/2 preserves storm_3d_fl 19:30 makeup outage state")
	t.assert_eq(str(loaded_v2.bio_labs.bioprinting["active_batch"]), "cornea_sheet", "save/2 preserves bio_labs active_batch")
	t.assert_near(loaded_v2.kitchen.raw_food_kg, 9.25, 1e-4, "save/2 preserves kitchen.raw_food_kg")
	t.assert_false(loaded_v2.kitchen.fridge_enabled, "save/2 preserves kitchen.fridge_enabled")
	t.assert_eq(str(loaded_v2.recreation.sports["mode"]), "tennis", "save/2 preserves recreation.sports.mode")
	t.assert_near(float(loaded_v2.recreation.gym["barbell_load_kg"]), 185.0, 1e-4, "save/2 preserves gym.barbell_load_kg")
	t.assert_true(bool(loaded_v2.voice_settings["stt_enabled"]), "save/2 preserves voice_settings.stt_enabled")
	t.assert_near(float(loaded_v2.voice_settings["tts_rate"]), 1.25, 1e-4, "save/2 preserves voice_settings.tts_rate")
	t.assert_eq(str(loaded_v2.voice_settings["provider_mode"]), "local_loopback_llm", "save/2 preserves provider_mode")
	t.assert_eq(loaded_v2.serialize_save_json(), raw_v2, "save/2 full JSON round-trip is byte-for-byte deterministic")

	# 3. Review Focus #4: Corrupt save/2 payloads fail atomically without mutating live M1 or M2 state
	var pre_snapshot := loaded_v2.serialize_save_json()
	var corrupt_cases: Array[Dictionary] = []

	var c_missing_kitchen: Dictionary = JSON.parse_string(raw_v2)
	(c_missing_kitchen["economy"] as Dictionary)["cash_usd"] = 1.0
	c_missing_kitchen.erase("kitchen")
	corrupt_cases.append({"name": "missing_kitchen_section", "payload": c_missing_kitchen})

	var c_bad_bio: Dictionary = JSON.parse_string(raw_v2)
	(c_bad_bio["economy"] as Dictionary)["cash_usd"] = 2.0
	((c_bad_bio["bio_labs"] as Dictionary)["bioprinting"] as Dictionary)["completed_constructs"] = -3
	corrupt_cases.append({"name": "negative_bioprint_constructs", "payload": c_bad_bio})

	var c_bad_rec: Dictionary = JSON.parse_string(raw_v2)
	(c_bad_rec["economy"] as Dictionary)["cash_usd"] = 3.0
	((c_bad_rec["recreation"] as Dictionary)["sports"] as Dictionary)["mode"] = "invalid_game"
	corrupt_cases.append({"name": "invalid_recreation_sport_mode", "payload": c_bad_rec})

	var c_bad_voice: Dictionary = JSON.parse_string(raw_v2)
	(c_bad_voice["voice_settings"] as Dictionary)["provider_mode"] = "external_cloud_api"
	corrupt_cases.append({"name": "invalid_voice_provider_mode", "payload": c_bad_voice})

	var c_bad_wseq: Dictionary = JSON.parse_string(raw_v2)
	(c_bad_wseq["weather_sequence"] as Dictionary)["active_sequence_id"] = "bogus_cyclone"
	corrupt_cases.append({"name": "invalid_weather_sequence_id", "payload": c_bad_wseq})

	var c_bad_telem: Dictionary = JSON.parse_string(raw_v2)
	(c_bad_telem["telemetry_cache"] as Dictionary)["last_power_self_frac"] = 2.5
	corrupt_cases.append({"name": "out_of_range_telemetry_cache", "payload": c_bad_telem})

	for cc in corrupt_cases:
		var cname := str(cc["name"])
		var cres := loaded_v2.load_save_json(JSON.stringify(cc["payload"]))
		t.assert_false(bool(cres.get("ok", true)), "corrupt save/2 rejected: " + cname)
		t.assert_true(not str(cres.get("error", "")).is_empty(), "corrupt save/2 returns error: " + cname)
		t.assert_eq(loaded_v2.serialize_save_json(), pre_snapshot, "atomic rollback leaves M1 & M2 100% untouched after: " + cname)
