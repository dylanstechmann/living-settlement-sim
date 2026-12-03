extends RefCounted


func run(t: TestHarness) -> void:
	_test_bioprinting_nominal_and_extreme_failure(t)
	_test_regen_nominal_contamination_and_recovery(t)
	_test_artificial_womb_failover_and_latch_reset(t)
	_test_diaper_machine_nominal_and_pinch_jam(t)
	_test_kitchen_cooking_consumption_and_spoilage(t)
	_test_nan_inf_and_atomic_save_roundtrip(t)


func _test_bioprinting_nominal_and_extreme_failure(t: TestHarness) -> void:
	var labs := BioLabsSim.new()
	var hazards := HazardEngine.new()

	t.assert_near(float(labs.bioprinting["nozzle_pressure_kpa"]), 65.0, 1e-4, "default nozzle pressure == 65 kPa")
	t.assert_near(float(labs.bioprinting["printhead_temp_c"]), 37.0, 1e-4, "default printhead temp == 37 C")
	t.assert_near(float(labs.bioprinting["uv_crosslink_mw_cm2"]), 18.0, 1e-4, "default UV == 18 mW/cm2")
	t.assert_near(float(labs.bioprinting["cell_viability_pct"]), 94.0, 1e-4, "default cell viability == 94%")

	var start_res := labs.start_bioprint_batch("vascular_scaffold")
	t.assert_true(bool(start_res.get("ok", false)), "nominal bioprint batch starts cleanly")
	t.assert_eq(str(labs.bioprinting["active_batch"]), "vascular_scaffold", "active_batch recorded")

	var rp_total := 0.0
	for i in range(6):
		var step := labs.step_hours(1.0, 1.0, 1.0, 0.0, hazards, float(i + 1))
		rp_total += float(step.get("research_points_gained", 0.0))

	t.assert_eq(int(labs.bioprinting["completed_constructs"]), 1, "nominal bioprint batch completes within 6h")
	t.assert_eq(str(labs.bioprinting["active_batch"]), "", "active_batch cleared after completion")
	t.assert_gt(rp_total, 5.0, "completed bioprint construct awards Research Points")
	t.assert_false(hazards.has_hazard("bioprint_viability_collapse"), "nominal bioprint raises no collapse hazard")

	# Review Focus #2: Zero Artificial Safety Lockouts
	var fail_start := labs.start_bioprint_batch("cartilage_patch")
	t.assert_true(bool(fail_start.get("ok", false)), "second bioprint batch starts")

	labs.set_bioprint_controls(400.0, 95.0, 200.0, false)
	t.assert_near(float(labs.bioprinting["nozzle_pressure_kpa"]), 400.0, 1e-4, "400 kPa stored verbatim without clamping")
	t.assert_near(float(labs.bioprinting["printhead_temp_c"]), 95.0, 1e-4, "95 C stored verbatim without clamping")
	t.assert_near(float(labs.bioprinting["uv_crosslink_mw_cm2"]), 200.0, 1e-4, "200 mW/cm2 stored verbatim without clamping")
	t.assert_false(bool(labs.bioprinting["sterile_hood_on"]), "sterile_hood_on=false stored verbatim")

	labs.step_hours(1.0, 1.0, 1.0, 0.0, hazards, 10.0)
	t.assert_true(float(labs.bioprinting["cell_viability_pct"]) < 50.0, "extreme parameters drop cell_viability_pct below 50%")
	t.assert_true(hazards.has_hazard("bioprint_viability_collapse"), "bioprint_viability_collapse hazard raised")
	if hazards.has_hazard("bioprint_viability_collapse"):
		var h: Dictionary = hazards.active_hazards["bioprint_viability_collapse"]
		t.assert_eq(str(h.get("severity", "")), "red", "bioprint_viability_collapse severity is red")
		t.assert_eq(str(h.get("zone", "")), "bioprinting_lab", "bioprint_viability_collapse zone is bioprinting_lab")
	t.assert_eq(int(labs.bioprinting["failed_constructs"]), 1, "active batch failed cleanly")
	t.assert_eq(str(labs.bioprinting["active_batch"]), "", "failed batch cleared active_batch")


func _test_regen_nominal_contamination_and_recovery(t: TestHarness) -> void:
	var labs := BioLabsSim.new()
	var hazards := HazardEngine.new()
	var econ := ResearchEconomySim.new()

	var initial_kits := float(econ.consumable_stocks.get("reagents_kits", 0.0))
	labs.set_regen_controls("arc-state-st", 37.0, 5.0)
	t.assert_eq(str(labs.regen["selected_adapter"]), "arc-state-st", "catalog regen adapter selected")

	var assay_res := labs.start_regen_assay(econ)
	t.assert_true(bool(assay_res.get("ok", false)), "nominal regen assay starts")
	t.assert_true(float(econ.consumable_stocks.get("reagents_kits", 0.0)) < initial_kits, "regen assay consumes reagent stock")

	var rp_total := 0.0
	for i in range(5):
		var step := labs.step_hours(1.0, 1.0, 1.0, 0.0, hazards, float(i + 1))
		rp_total += float(step.get("research_points_gained", 0.0))

	t.assert_eq(int(labs.regen["completed_assays"]), 1, "nominal regen assay completes")
	t.assert_gt(rp_total, 5.0, "completed regen assay awards Research Points")
	t.assert_false(bool(labs.regen["contaminated"]), "nominal regen culture stays uncontaminated")

	# Review Focus #2: extreme 46 C stores verbatim, contaminates, raises red hazard, recovers via refresh_culture_media
	var assay2 := labs.start_regen_assay(econ)
	t.assert_true(bool(assay2.get("ok", false)), "second regen assay starts")
	labs.set_regen_controls("cellgemma", 46.0, 5.0)
	t.assert_eq(str(labs.regen["selected_adapter"]), "cellgemma", "cellgemma adapter stored verbatim")
	t.assert_near(float(labs.regen["incubator_temp_c"]), 46.0, 1e-4, "46 C incubator temp stored verbatim")
	t.assert_near(float(labs.regen["incubator_co2_pct"]), 5.0, 1e-4, "5% CO2 stored verbatim")

	labs.step_hours(1.0, 1.0, 1.0, 0.0, hazards, 10.0)
	t.assert_true(bool(labs.regen["contaminated"]), "46 C contaminates regen culture")
	t.assert_true(hazards.has_hazard("regen_culture_contaminated"), "regen_culture_contaminated hazard raised")
	if hazards.has_hazard("regen_culture_contaminated"):
		var h: Dictionary = hazards.active_hazards["regen_culture_contaminated"]
		t.assert_eq(str(h.get("severity", "")), "red", "regen_culture_contaminated is red")
		t.assert_eq(str(h.get("zone", "")), "regen_lab", "regen_culture_contaminated zone is regen_lab")
	t.assert_false(bool(labs.regen.get("assay_active", false)), "contaminated assay aborted cleanly")

	# Restore nominal temp and refresh culture media
	labs.set_regen_controls("cellgemma", 37.0, 5.0)
	labs.refresh_culture_media(hazards)
	t.assert_false(bool(labs.regen["contaminated"]), "refresh_culture_media clears contaminated flag")
	t.assert_near(float(labs.regen["media_freshness_pct"]), 100.0, 1e-4, "refresh_culture_media restores 100% freshness")
	t.assert_false(hazards.has_hazard("regen_culture_contaminated"), "refresh_culture_media clears contamination hazard")


func _test_artificial_womb_failover_and_latch_reset(t: TestHarness) -> void:
	var labs := BioLabsSim.new()
	var hazards := HazardEngine.new()

	# Nominal mild dip with redundancy enabled stays >= min_service_fraction (0.75)
	labs.set_womb_controls(true, 0.85, 0.05, 37.0)
	labs.step_hours(1.0, 0.72, 1.0, 0.0, hazards, 1.0)
	t.assert_false(bool(labs.womb["fault_latched"]), "redundant bus rides through mild dip without latching fault")
	t.assert_true(float(labs.womb["service_fraction"]) >= 0.75, "redundant bus keeps service_fraction >= 0.75")
	t.assert_false(hazards.has_hazard("womb_bus_failover_fault"), "no womb failover fault with redundancy enabled")

	# Redundancy disabled during power dip (< 0.8) latches fault and raises red hazard
	labs.set_womb_controls(false, 0.85, 0.05, 37.0)
	t.assert_false(bool(labs.womb["redundancy_enabled"]), "redundancy_enabled=false stored verbatim")
	labs.step_hours(1.0, 0.65, 1.0, 0.0, hazards, 2.0)
	t.assert_true(float(labs.womb["service_fraction"]) < 0.75, "power dip without redundancy drops service_fraction < 0.75")
	t.assert_true(bool(labs.womb["fault_latched"]), "power dip without redundancy latches fault_latched")
	t.assert_true(hazards.has_hazard("womb_bus_failover_fault"), "womb_bus_failover_fault hazard raised")
	if hazards.has_hazard("womb_bus_failover_fault"):
		var h: Dictionary = hazards.active_hazards["womb_bus_failover_fault"]
		t.assert_eq(str(h.get("severity", "")), "red", "womb_bus_failover_fault severity is red")
		t.assert_eq(str(h.get("zone", "")), "bio_wing", "womb_bus_failover_fault zone is bio_wing")

	# Reset latch cleanly
	labs.set_womb_controls(true, 0.85, 0.05, 37.0)
	labs.reset_womb_latch(hazards)
	t.assert_false(bool(labs.womb["fault_latched"]), "reset_womb_latch clears fault_latched")
	t.assert_false(hazards.has_hazard("womb_bus_failover_fault"), "reset_womb_latch clears hazard")
	labs.step_hours(1.0, 1.0, 1.0, 0.0, hazards, 3.0)
	t.assert_near(float(labs.womb["service_fraction"]), 1.0, 0.05, "womb service_fraction recovers after latch reset")


func _test_diaper_machine_nominal_and_pinch_jam(t: TestHarness) -> void:
	var labs := BioLabsSim.new()
	var hazards := HazardEngine.new()

	labs.set_diaper_controls("M09_neopod", 12.0, 36.5, true)
	t.assert_eq(str(labs.diaper["selected_concept"]), "M09_neopod", "M09_neopod concept selected")
	var ok_cycle := labs.run_diaper_test_cycle(hazards, 1.0)
	t.assert_true(bool(ok_cycle.get("ok", false)), "nominal diaper cycle executes")
	t.assert_true(bool(ok_cycle.get("passed", false)), "nominal diaper cycle passes")
	t.assert_eq(int(labs.diaper["cycles_passed"]), 1, "cycles_passed incremented")
	t.assert_false(bool(labs.diaper["jammed"]), "nominal cycle does not jam")

	# Review Focus #2: 180 N + sensors_calibrated = false runs without lockout
	labs.set_diaper_controls("M01_gantry", 180.0, 38.0, false)
	t.assert_eq(str(labs.diaper["selected_concept"]), "M01_gantry", "M01_gantry selected")
	t.assert_near(float(labs.diaper["actuator_force_n"]), 180.0, 1e-4, "180 N stored verbatim without clamping")
	t.assert_false(bool(labs.diaper["sensors_calibrated"]), "sensors_calibrated=false stored verbatim")

	var bad_cycle := labs.run_diaper_test_cycle(hazards, 2.0)
	t.assert_true(bool(bad_cycle.get("ok", false)), "unsafe diaper cycle executes without lockout")
	t.assert_false(bool(bad_cycle.get("passed", true)), "unsafe diaper cycle fails")
	t.assert_true(bool(labs.diaper["jammed"]), "unsafe diaper cycle jams bench")
	t.assert_eq(int(labs.diaper["cycles_faulted"]), 1, "cycles_faulted incremented")
	t.assert_true(hazards.has_hazard("diaper_pinch_force_hazard"), "diaper_pinch_force_hazard raised")
	if hazards.has_hazard("diaper_pinch_force_hazard"):
		var h: Dictionary = hazards.active_hazards["diaper_pinch_force_hazard"]
		t.assert_eq(str(h.get("severity", "")), "red", "diaper_pinch_force_hazard is red")
		t.assert_eq(str(h.get("zone", "")), "bio_wing", "diaper_pinch_force_hazard zone is bio_wing")

	labs.set_diaper_controls("M01_gantry", 18.0, 38.0, true)
	labs.clear_diaper_jam(hazards)
	t.assert_false(bool(labs.diaper["jammed"]), "clear_diaper_jam clears jam")
	t.assert_false(hazards.has_hazard("diaper_pinch_force_hazard"), "clear_diaper_jam clears pinch hazard")


func _test_kitchen_cooking_consumption_and_spoilage(t: TestHarness) -> void:
	var kitchen := KitchenSim.new()
	var hydro := HydroponicCropSim.new()
	var econ := ResearchEconomySim.new()
	var hazards := HazardEngine.new()

	hydro.harvested_food_kg = 4.5
	var initial_meals := kitchen.prepared_meals
	var cook_res := kitchen.cook_meals(4, hydro, 1.0)
	t.assert_true(bool(cook_res.get("ok", false)), "cook_meals succeeds")
	t.assert_eq(int(cook_res.get("meals_cooked", 0)), 4, "cooked 4 meals")
	t.assert_near(kitchen.prepared_meals, initial_meals + 4.0, 1e-4, "prepared_meals increased by 4")
	t.assert_true(hydro.harvested_food_kg < 4.5, "hydro.harvested_food_kg consumed when cooking")
	t.assert_eq(kitchen.meals_cooked_total, 4, "meals_cooked_total == 4")

	# Consume meal restores crew nutrition & stamina
	kitchen.crew_nutrition_pct = 55.0
	kitchen.crew_stamina_pct = 60.0
	var meals_before_eat := kitchen.prepared_meals
	var eat_res := kitchen.consume_meal(econ)
	t.assert_true(bool(eat_res.get("ok", false)), "consume_meal succeeds")
	t.assert_near(kitchen.prepared_meals, meals_before_eat - 1.0, 1e-4, "consume_meal decrements prepared_meals")
	t.assert_gt(kitchen.crew_nutrition_pct, 55.0, "consume_meal restores crew_nutrition_pct")
	t.assert_gt(kitchen.crew_stamina_pct, 60.0, "consume_meal restores crew_stamina_pct")

	# Fridge disabled warms fridge_temp_c and spoils meals with kitchen_spoilage hazard
	kitchen.fridge_enabled = false
	var meals_before_spoil := kitchen.prepared_meals
	for h in range(8):
		kitchen.step_hours(1.0, 1.0, 1.0, hydro, econ, 0.0, hazards, float(h + 1))

	t.assert_gt(kitchen.fridge_temp_c, 12.0, "disabling fridge warms fridge_temp_c toward ambient")
	t.assert_true(kitchen.prepared_meals < meals_before_spoil, "warm fridge spoils prepared_meals")
	t.assert_gt(kitchen.spoiled_food_kg, 0.0, "spoiled meals convert into spoiled_food_kg")
	t.assert_true(hazards.has_hazard("kitchen_spoilage"), "kitchen_spoilage hazard raised")
	if hazards.has_hazard("kitchen_spoilage"):
		t.assert_eq(str(hazards.active_hazards["kitchen_spoilage"].get("zone", "")), "kitchen", "kitchen_spoilage zone is kitchen")

	# Re-enable fridge with full power cools back down, then power_frac=0.0 warms again
	kitchen.fridge_enabled = true
	for h in range(8):
		kitchen.step_hours(1.0, 1.0, 1.0, hydro, econ, 0.0, hazards, float(20 + h))
	t.assert_true(kitchen.fridge_temp_c < 6.0, "re-enabling fridge with power cools back below 6 C")
	kitchen.discard_spoiled_food(hazards)
	t.assert_false(hazards.has_hazard("kitchen_spoilage"), "discard_spoiled_food after cooling clears spoilage hazard")

	var meals_before_outage := kitchen.prepared_meals
	for h in range(8):
		kitchen.step_hours(1.0, 0.0, 1.0, hydro, econ, 0.0, hazards, float(30 + h))
	t.assert_gt(kitchen.fridge_temp_c, 12.0, "power_frac=0.0 warms fridge even when fridge_enabled=true")
	t.assert_true(kitchen.prepared_meals < meals_before_outage, "power outage spoils meals")
	t.assert_true(hazards.has_hazard("kitchen_spoilage"), "power outage raises kitchen_spoilage")


func _test_nan_inf_and_atomic_save_roundtrip(t: TestHarness) -> void:
	var labs := BioLabsSim.new()
	labs.set_bioprint_controls(NAN, INF, -50.0, false)
	t.assert_false(is_nan(float(labs.bioprinting["nozzle_pressure_kpa"])), "NaN nozzle pressure sanitized")
	t.assert_false(is_inf(float(labs.bioprinting["printhead_temp_c"])), "Inf printhead temp sanitized")
	t.assert_true(float(labs.bioprinting["uv_crosslink_mw_cm2"]) >= 0.0, "negative UV sanitized to >= 0")

	labs.set_regen_controls("cellgemma", NAN, -10.0)
	t.assert_false(is_nan(float(labs.regen["incubator_temp_c"])), "NaN regen temp sanitized")
	t.assert_true(float(labs.regen["incubator_co2_pct"]) >= 0.0, "negative CO2 sanitized to >= 0")

	labs.set_womb_controls(false, NAN, -1.0, INF)
	t.assert_false(is_nan(float(labs.womb["failover_threshold_v"])), "NaN womb threshold sanitized")
	t.assert_true(float(labs.womb["hysteresis_band"]) >= 0.0, "negative hysteresis sanitized")
	t.assert_false(is_inf(float(labs.womb["perfusate_temp_c"])), "Inf perfusate temp sanitized")

	labs.set_diaper_controls("M02_changepod", -25.0, NAN, true)
	t.assert_true(float(labs.diaper["actuator_force_n"]) >= 0.0, "negative diaper force sanitized")
	t.assert_false(is_nan(float(labs.diaper["dryer_temp_c"])), "NaN dryer temp sanitized")

	# BioLabsSim save roundtrip & atomic rejection
	labs.start_bioprint_batch("bone_matrix")
	labs.bioprinting["completed_constructs"] = 3
	labs.regen["completed_assays"] = 2
	labs.diaper["cycles_passed"] = 5
	var saved_labs := labs.to_save_dict()

	var labs2 := BioLabsSim.new()
	t.assert_true(labs2.from_save_dict(saved_labs), "BioLabsSim valid save loads")
	t.assert_eq(str(labs2.bioprinting["active_batch"]), "bone_matrix", "BioLabsSim active_batch roundtrips")
	t.assert_eq(int(labs2.bioprinting["completed_constructs"]), 3, "completed_constructs roundtrips")
	t.assert_eq(int(labs2.regen["completed_assays"]), 2, "completed_assays roundtrips")
	t.assert_eq(str(labs2.diaper["selected_concept"]), "M02_changepod", "diaper selected_concept roundtrips")
	t.assert_eq(int(labs2.diaper["cycles_passed"]), 5, "diaper cycles_passed roundtrips")

	var bad_labs := saved_labs.duplicate(true)
	(bad_labs["bioprinting"] as Dictionary)["completed_constructs"] = -4
	t.assert_false(labs2.from_save_dict(bad_labs), "negative completed_constructs rejected")
	t.assert_eq(int(labs2.bioprinting["completed_constructs"]), 3, "atomic reject preserves live BioLabsSim state")

	# KitchenSim save roundtrip & atomic rejection
	var k1 := KitchenSim.new()
	k1.raw_food_kg = 11.5
	k1.prepared_meals = 6.0
	k1.spoiled_food_kg = 1.2
	k1.fridge_temp_c = 7.5
	k1.fridge_enabled = false
	k1.meals_cooked_total = 9
	var saved_k := k1.to_save_dict()

	var k2 := KitchenSim.new()
	t.assert_true(k2.from_save_dict(saved_k), "KitchenSim valid save loads")
	t.assert_near(k2.raw_food_kg, 11.5, 1e-4, "KitchenSim raw_food_kg roundtrips")
	t.assert_near(k2.prepared_meals, 6.0, 1e-4, "KitchenSim prepared_meals roundtrips")
	t.assert_near(k2.spoiled_food_kg, 1.2, 1e-4, "KitchenSim spoiled_food_kg roundtrips")
	t.assert_near(k2.fridge_temp_c, 7.5, 1e-4, "KitchenSim fridge_temp_c roundtrips")
	t.assert_false(k2.fridge_enabled, "KitchenSim fridge_enabled roundtrips")
	t.assert_eq(k2.meals_cooked_total, 9, "KitchenSim meals_cooked_total roundtrips")

	var bad_k := saved_k.duplicate(true)
	bad_k["raw_food_kg"] = -1.0
	t.assert_false(k2.from_save_dict(bad_k), "negative raw_food_kg rejected")
	t.assert_near(k2.raw_food_kg, 11.5, 1e-4, "atomic reject preserves live KitchenSim state")
