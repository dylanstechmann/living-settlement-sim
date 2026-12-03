extends RefCounted


func run(t: TestHarness) -> void:
	_test_initial_state_and_catalog(t)
	_test_order_supply_and_weather_delivery(t)
	_test_insufficient_cash_payment_guard(t)
	_test_satellite_freelance_and_billing_suspension(t)
	_test_surface_gig_outings_stealth_and_no_lockout(t)
	_test_research_milestones_burn_and_autonomy(t)
	_test_nan_and_negative_resilience(t)


func _test_initial_state_and_catalog(t: TestHarness) -> void:
	var econ := ResearchEconomySim.new()
	t.assert_near(econ.cash_usd, 2400.0, 1e-4, "starting cash_usd == 2400.0")
	t.assert_near(econ.total_capex_usd, 0.0, 1e-4, "starting total_capex_usd == 0.0")
	t.assert_near(econ.total_opex_usd, 0.0, 1e-4, "starting total_opex_usd == 0.0")
	t.assert_true(econ.satellite_internet_online, "satellite_internet_online starts true")
	t.assert_near(econ.satellite_bill_usd_per_30d, 150.0, 1e-4, "satellite_bill_usd_per_30d == 150.0")
	t.assert_near(econ.surface_stealth_risk_pct, 0.0, 1e-4, "surface_stealth_risk_pct starts 0.0")
	t.assert_eq(econ.pending_deliveries.size(), 0, "no initial pending deliveries")
	t.assert_eq(econ.completed_milestones.size(), 0, "no initial completed milestones")

	var expected_ids := [
		"vitamins_doses",
		"supplements_doses",
		"peptides_vials",
		"reagents_kits",
		"filament_pla_spools",
		"filament_petg_spools",
		"salt_a_bags",
		"salt_b_bags",
		"fuel_drums",
	]
	for item_id in expected_ids:
		t.assert_contains(econ.consumable_stocks, item_id, "consumable_stocks has " + item_id)


func _test_order_supply_and_weather_delivery(t: TestHarness) -> void:
	var econ := ResearchEconomySim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()
	weather.set_regime("clear")

	var start_cash := econ.cash_usd
	var start_vials := float(econ.consumable_stocks["peptides_vials"])
	var res := econ.order_supply("peptides_vials", 2, 10.0, weather)
	t.assert_true(bool(res.get("ok", false)), "ordering 2 peptides_vials succeeds")
	t.assert_near(float(res.get("cost_usd", 0.0)), 280.0, 1e-4, "2 peptides_vials cost 280.0")
	t.assert_near(econ.cash_usd, start_cash - 280.0, 1e-4, "cash_usd deducted by exact order cost")
	t.assert_near(econ.total_opex_usd, 280.0, 1e-4, "total_opex_usd tracks supply order")
	t.assert_eq(econ.pending_deliveries.size(), 1, "1 delivery queued")
	var clear_eta := float(res.get("eta_h", 0.0))
	t.assert_near(clear_eta, 130.0, 1e-4, "clear peptides_vials ETA == 10 + 120 = 130h")

	# Storm weather extends ETA
	weather.set_regime("hurricane_squall")
	var storm_res := econ.order_supply("peptides_vials", 1, 10.0, weather)
	t.assert_true(bool(storm_res.get("ok", false)), "storm order succeeds")
	t.assert_gt(float(storm_res.get("eta_h", 0.0)), clear_eta, "storm extends delivery ETA beyond clear ETA")
	t.assert_eq(econ.pending_deliveries.size(), 2, "2 deliveries queued")

	# Test clear delivery arrival and pack_units credit hook for SettlementSim
	var econ2 := ResearchEconomySim.new()
	weather.set_regime("clear")
	var fuel_res := econ2.place_supply_order("fuel_drums", 2, 0.0, weather)
	t.assert_true(bool(fuel_res.get("ok", false)), "place_supply_order fuel_drums succeeds")
	t.assert_near(float(fuel_res.get("cost_usd", 0.0)), 130.0, 1e-4, "2 fuel_drums cost 130.0")

	var mid := econ2.step_hours(47.0, 47.0, weather, hazards)
	t.assert_eq(econ2.pending_deliveries.size(), 1, "fuel delivery still pending at 47h")
	t.assert_eq((mid.get("delivered_items", []) as Array).size(), 0, "no items delivered at 47h")

	var arrival := econ2.step_hours(1.0, 48.0, weather, hazards)
	t.assert_eq(econ2.pending_deliveries.size(), 0, "fuel delivery arrives at 48h")
	var delivered_units: Dictionary = arrival.get("delivered_units", {})
	t.assert_near(float(delivered_units.get("fuel_drums", 0.0)), 100.0, 1e-4, "2 fuel_drums deliver 100 L pack_units")
	t.assert_near(float(econ2.consumable_stocks["fuel_drums"]), 300.0, 1e-4, "consumable_stocks fuel_drums updated to 300 L")

	# Verify peptides delivery updates stock after 120h (minus daily burn 0.1/d * 5d = 0.5)
	var econ3 := ResearchEconomySim.new()
	econ3.order_supply("peptides_vials", 2, 0.0, weather)
	econ3.step_hours(120.0, 120.0, weather, hazards)
	t.assert_near(float(econ3.consumable_stocks["peptides_vials"]), start_vials + 2.0 - 0.5, 1e-3, "peptides_vials delivered + daily burn applied")

	# Verify pack_units delivery hooks for filament & salts + mid-transit storm delay
	var econ4 := ResearchEconomySim.new()
	weather.set_regime("clear")
	econ4.order_supply("filament_pla_spools", 1, 0.0, weather) # 72h -> 1000g
	econ4.order_supply("salt_a_bags", 2, 0.0, weather) # 72h -> 20kg
	weather.set_regime("convective_storm")
	econ4.step_hours(72.0, 72.0, weather, hazards)
	t.assert_eq(econ4.pending_deliveries.size(), 2, "mid-transit storm delays clear-weather orders beyond 72h")
	weather.set_regime("clear")
	var late := econ4.step_hours(36.0, 108.0, weather, hazards)
	t.assert_eq(econ4.pending_deliveries.size(), 0, "delayed orders arrive after storm clears")
	var late_units: Dictionary = late.get("delivered_units", {})
	t.assert_near(float(late_units.get("filament_pla_spools", 0.0)), 1000.0, 1e-4, "PLA spool delivers 1000 g")
	t.assert_near(float(late_units.get("salt_a_bags", 0.0)), 20.0, 1e-4, "2 salt_a_bags deliver 20 kg")


func _test_insufficient_cash_payment_guard(t: TestHarness) -> void:
	var econ := ResearchEconomySim.new()
	var weather := WeatherEngine.new()
	econ.cash_usd = 100.0

	var reject := econ.place_supply_order("peptides_vials", 1, 0.0, weather)
	t.assert_false(bool(reject.get("ok", true)), "order exceeding cash_usd is rejected")
	t.assert_eq(str(reject.get("reason", "")), "insufficient_cash", "rejection reason is insufficient_cash")
	t.assert_near(econ.cash_usd, 100.0, 1e-4, "cash_usd untouched on rejected order")
	t.assert_near(econ.total_opex_usd, 0.0, 1e-4, "total_opex_usd untouched on rejected order")
	t.assert_eq(econ.pending_deliveries.size(), 0, "pending_deliveries untouched on rejected order")

	var spend_reject := econ.spend_cash(150.0)
	t.assert_false(bool(spend_reject.get("ok", true)), "spend_cash exceeding cash_usd is rejected")
	t.assert_eq(str(spend_reject.get("reason", "")), "insufficient_cash", "spend_cash reason is insufficient_cash")
	t.assert_near(econ.cash_usd, 100.0, 1e-4, "cash_usd untouched after rejected spend_cash")

	var bad_qty := econ.order_supply("vitamins_doses", 0, 0.0, weather)
	t.assert_false(bool(bad_qty.get("ok", true)), "zero qty order rejected")
	var bad_item := econ.order_supply("nonexistent_item", 1, 0.0, weather)
	t.assert_false(bool(bad_item.get("ok", true)), "unknown item order rejected")
	t.assert_near(econ.cash_usd, 100.0, 1e-4, "cash_usd remains 100.0 after invalid orders")


func _test_satellite_freelance_and_billing_suspension(t: TestHarness) -> void:
	var econ := ResearchEconomySim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()

	var ok_res := econ.complete_freelance_contract("sat_embedded_firmware", hazards, 1.0)
	t.assert_true(bool(ok_res.get("ok", false)), "freelance succeeds when satellite internet online")
	t.assert_near(float(ok_res.get("earned_usd", 0.0)), 420.0, 1e-4, "sat_embedded_firmware earns 420.0")
	t.assert_near(float(ok_res.get("hours_spent", 0.0)), 4.0, 1e-4, "sat_embedded_firmware takes 4.0h")
	t.assert_near(econ.cash_usd, 2820.0, 1e-4, "cash_usd credited with freelance reward")

	econ.satellite_internet_online = false
	var off_res := econ.complete_freelance_contract("sat_embedded_firmware")
	t.assert_false(bool(off_res.get("ok", true)), "freelance rejected when satellite internet offline")
	t.assert_near(float(off_res.get("earned_usd", 1.0)), 0.0, 1e-4, "offline freelance earns 0")
	t.assert_near(econ.cash_usd, 2820.0, 1e-4, "cash_usd unchanged when freelance rejected")

	# Monthly billing failure suspends internet instead of going negative
	var econ2 := ResearchEconomySim.new()
	econ2.cash_usd = 80.0
	econ2.step_hours(720.0, 720.0, weather, hazards)
	t.assert_near(econ2.cash_usd, 80.0, 1e-4, "monthly bill not deducted when cash < 150.0")
	t.assert_false(econ2.satellite_internet_online, "satellite_internet_online suspended on unpaid bill")
	t.assert_true(hazards.has_hazard("sat_internet_suspended"), "sat_internet_suspended hazard raised")

	var blocked_gig_check := econ2.complete_freelance_contract("sat_microgrid_model")
	t.assert_false(bool(blocked_gig_check.get("ok", true)), "freelance blocked while suspended")

	# Gig outing earns cash while internet is offline, then pay_sat_internet_bill restores online
	var gig_res := econ2.run_surface_gig_outing("gig_solar_inverter_repair", hazards, 725.0)
	t.assert_true(bool(gig_res.get("ok", false)), "surface gig works even with internet suspended")
	t.assert_near(econ2.cash_usd, 420.0, 1e-4, "80 + 340 gig = 420.0")

	var pay_res := econ2.pay_sat_internet_bill(hazards)
	t.assert_true(bool(pay_res.get("ok", false)), "pay_sat_internet_bill succeeds once cash >= bill")
	t.assert_near(econ2.cash_usd, 270.0, 1e-4, "420 - 150 bill = 270.0")
	t.assert_true(econ2.satellite_internet_online, "satellite_internet_online restored after paying bill")
	t.assert_false(hazards.has_hazard("sat_internet_suspended"), "sat_internet_suspended hazard cleared")

	var restored_res := econ2.complete_freelance_contract("sat_cad_parametric")
	t.assert_true(bool(restored_res.get("ok", false)), "freelance works again after bill payment")
	t.assert_near(econ2.cash_usd, 550.0, 1e-4, "270 + 280 = 550.0")

	# Verify auto-restore on step_hours after gig income and amber->red escalation after 72h unpaid
	var econ3 := ResearchEconomySim.new()
	var haz3 := HazardEngine.new()
	econ3.cash_usd = 50.0
	econ3.step_hours(720.0, 720.0, weather, haz3)
	t.assert_eq(str(haz3.active_hazards["sat_internet_suspended"]["severity"]), "amber", "suspension starts amber")
	econ3.step_hours(72.0, 792.0, weather, haz3)
	t.assert_eq(str(haz3.active_hazards["sat_internet_suspended"]["severity"]), "red", "suspension escalates to red after 72h")
	econ3.run_surface_gig_outing("gig_night_courier_run", haz3, 792.0) # +260 -> 310
	var auto_step := econ3.step_hours(1.0, 793.0, weather, haz3)
	t.assert_true(econ3.satellite_internet_online, "step_hours auto-restores satellite internet once cash >= bill")
	t.assert_near(float(auto_step.get("bill_paid_usd", 0.0)), 150.0, 1e-4, "auto-restore pays 150.0 bill")
	t.assert_false(haz3.has_hazard("sat_internet_suspended"), "sat_internet_suspended cleared after auto-restore")


func _test_surface_gig_outings_stealth_and_no_lockout(t: TestHarness) -> void:
	var econ := ResearchEconomySim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()

	var gig1 := econ.run_surface_gig_outing("gig_solar_inverter_repair", hazards, 1.0)
	t.assert_true(bool(gig1.get("ok", false)), "first gig succeeds")
	t.assert_near(float(gig1.get("earned_usd", 0.0)), 340.0, 1e-4, "gig_solar_inverter_repair earns 340.0")
	t.assert_near(float(gig1.get("stealth_delta_pct", 0.0)), 14.0, 1e-4, "stealth delta is 14.0%")
	t.assert_near(econ.surface_stealth_risk_pct, 14.0, 1e-4, "surface_stealth_risk_pct rises to 14%")
	t.assert_false(hazards.has_hazard("surface_stealth_risk"), "no stealth hazard at 14%")

	# Push stealth risk into amber (>= 60%) and red (>= 85%)
	econ.run_surface_gig_outing("gig_equipment_weld_fab", hazards, 2.0) # 36%
	econ.run_surface_gig_outing("gig_equipment_weld_fab", hazards, 3.0) # 58%
	econ.run_surface_gig_outing("gig_night_courier_run", hazards, 4.0)  # 68% -> amber
	t.assert_true(econ.surface_stealth_risk_pct >= 60.0 and econ.surface_stealth_risk_pct < 85.0, "stealth in 60..85 amber band")
	t.assert_true(hazards.has_hazard("surface_stealth_risk"), "amber stealth hazard raised >= 60%")
	t.assert_eq(str(hazards.active_hazards["surface_stealth_risk"]["severity"]), "amber", "stealth hazard is amber at 68%")

	econ.run_surface_gig_outing("gig_equipment_weld_fab", hazards, 5.0) # 90% -> red
	t.assert_true(econ.surface_stealth_risk_pct >= 85.0, "stealth >= 85%")
	t.assert_eq(str(hazards.active_hazards["surface_stealth_risk"]["severity"]), "red", "stealth hazard is red >= 85%")

	# No artificial lockout even at >= 90% stealth risk, but carries real scrutiny consequence
	var high_risk_gig := econ.run_surface_gig_outing("gig_equipment_weld_fab", hazards, 6.0)
	t.assert_true(bool(high_risk_gig.get("ok", false)), "high stealth risk never locks out player gig")
	t.assert_near(float(high_risk_gig.get("earned_usd", 0.0)), 490.0, 1e-4, "high risk gig still credits reward_usd")
	t.assert_true(bool(high_risk_gig.get("high_scrutiny", false)), "high risk gig flags real scrutiny consequence")
	t.assert_gt(float(high_risk_gig.get("hours_spent", 0.0)), 6.0, "high stealth scrutiny adds evasion time cost")

	# Stealth decays over idle hours and clears hazard below 60%
	econ.step_hours(100.0, 106.0, weather, hazards)
	t.assert_true(econ.surface_stealth_risk_pct < 60.0, "stealth risk decays over idle hours")
	t.assert_false(hazards.has_hazard("surface_stealth_risk"), "stealth hazard clears below 60%")


func _test_research_milestones_burn_and_autonomy(t: TestHarness) -> void:
	var econ := ResearchEconomySim.new()
	var base_burn := econ.monthly_net_burn_usd()
	var base_autonomy := econ.compute_closed_loop_autonomy_pct(1.0, 1.0, 1.0)
	t.assert_gt(base_burn, 0.0, "baseline monthly burn is positive")

	# Insufficient research points guard
	econ.research_points = 50.0
	var no_rp := econ.unlock_research_milestone("on_site_vitamin_fermentation")
	t.assert_false(bool(no_rp.get("ok", true)), "milestone rejected with insufficient RP")
	t.assert_eq(econ.completed_milestones.size(), 0, "completed_milestones untouched on RP rejection")

	# Insufficient reagents guard
	econ.research_points = 120.0
	econ.consumable_stocks["reagents_kits"] = 1.0
	var no_reag := econ.unlock_research_milestone("on_site_vitamin_fermentation")
	t.assert_false(bool(no_reag.get("ok", true)), "milestone rejected with insufficient reagents")
	t.assert_near(econ.research_points, 120.0, 1e-4, "research_points untouched when reagents short")

	# Successful unlock
	econ.consumable_stocks["reagents_kits"] = 4.0
	var unlock_ok := econ.unlock_research_milestone("on_site_vitamin_fermentation")
	t.assert_true(bool(unlock_ok.get("ok", false)), "on_site_vitamin_fermentation unlocks cleanly")
	t.assert_near(econ.research_points, 0.0, 1e-4, "120 RP deducted")
	t.assert_near(float(econ.consumable_stocks["reagents_kits"]), 2.0, 1e-4, "2 reagent_kits deducted")
	t.assert_contains(econ.completed_milestones, "on_site_vitamin_fermentation", "milestone recorded")
	t.assert_near(econ.monthly_net_burn_usd(), base_burn - 95.0, 1e-4, "monthly_net_burn_usd reduced by 95.0")
	t.assert_near(econ.compute_closed_loop_autonomy_pct(1.0, 1.0, 1.0), base_autonomy + 12.0, 1e-4, "autonomy increased by 12%")

	# Duplicate unlock rejected
	econ.research_points = 500.0
	var dup := econ.unlock_research_milestone("on_site_vitamin_fermentation")
	t.assert_false(bool(dup.get("ok", true)), "duplicate milestone unlock rejected")

	# Unlock remaining 3 milestones -> 100% autonomy at full power/water/food self-sufficiency
	econ.research_points = 1000.0
	econ.consumable_stocks["reagents_kits"] = 20.0
	t.assert_true(bool(econ.unlock_research_milestone("closed_loop_peptide_synthesis").get("ok", false)), "peptide milestone unlocks")
	t.assert_true(bool(econ.unlock_research_milestone("automated_filament_recycling").get("ok", false)), "filament milestone unlocks")
	t.assert_true(bool(econ.unlock_research_milestone("longevity_biomarker_pipeline").get("ok", false)), "longevity milestone unlocks")
	t.assert_near(econ.compute_closed_loop_autonomy_pct(1.0, 1.0, 1.0), 100.0, 1e-4, "full closed-loop reaches 100% autonomy")


func _test_nan_and_negative_resilience(t: TestHarness) -> void:
	var econ := ResearchEconomySim.new()
	var weather := WeatherEngine.new()
	var hazards := HazardEngine.new()

	var before_cash := econ.cash_usd
	econ.step_hours(NAN, 0.0, weather, hazards)
	econ.step_hours(-5.0, 0.0, weather, hazards)
	t.assert_near(econ.cash_usd, before_cash, 1e-4, "NaN/negative dt_h does not mutate cash_usd")

	var neg_spend := econ.spend_cash(-50.0)
	t.assert_false(bool(neg_spend.get("ok", true)), "negative spend_cash rejected")
	var nan_spend := econ.spend_cash(NAN)
	t.assert_false(bool(nan_spend.get("ok", true)), "NaN spend_cash rejected")
	t.assert_near(econ.cash_usd, before_cash, 1e-4, "cash_usd untouched after invalid spend_cash")

	var aut := econ.compute_closed_loop_autonomy_pct(NAN, INF, -1.0)
	t.assert_false(is_nan(aut) or is_inf(aut), "autonomy calculation resilient to NaN/Inf/negative")
	t.assert_near(aut, 0.0, 1e-4, "invalid fractions sanitize to 0% autonomy")
