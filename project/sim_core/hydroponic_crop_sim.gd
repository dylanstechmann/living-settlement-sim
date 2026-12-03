class_name HydroponicCropSim
extends RefCounted

const CATALOG_PATH := "res://data/catalog.json"

# Player-editable settings (unclamped hazard ranges allowed; only physically non-negative / finite)
var ppfd_umol: float = 350.0
var photoperiod_h: float = 16.0
var target_temp_c: float = 22.0
var target_rh_pct: float = 62.0
var irrigation_l_per_h: float = 6.0
var salt_ec_ms: float = 1.8
var co2_ppm: float = 900.0
var dehumidifier_on: bool = true
var breaker_override_bypass: bool = false
var rack_count: int = 4

# Live state
var actual_temp_c: float = 22.0
var actual_rh_pct: float = 62.0
var vpd_kpa: float = 1.004
var crop_health_pct: float = 100.0
var biomass_kg: float = 0.8
var harvested_food_kg: float = 0.0
var salt_a_kg: float = 20.0
var salt_b_kg: float = 20.0
var grime_pct: float = 0.0
var visual_tint_state: String = "healthy"

var _rack_rated_kw: float = 0.95


func _init() -> void:
	_load_catalog_defaults()
	vpd_kpa = _compute_tetens_vpd_kpa(actual_temp_c, actual_rh_pct)


func _load_catalog_defaults() -> void:
	if not FileAccess.file_exists(CATALOG_PATH):
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var cat: Dictionary = parsed
	for item in cat.get("buildables", []):
		if str(item.get("id", "")) == "hydro_rack_4tier":
			var p_kw := float(item.get("power_kw", 0.95))
			if not is_nan(p_kw) and not is_inf(p_kw) and p_kw > 0.0:
				_rack_rated_kw = p_kw
			break
	for item in cat.get("consumables", []):
		var cid := str(item.get("id", ""))
		if cid == "salt_a_bags":
			var pack := float(item.get("pack_units", 10.0))
			if pack > 0.0:
				salt_a_kg = pack * 2.0
		elif cid == "salt_b_bags":
			var pack := float(item.get("pack_units", 10.0))
			if pack > 0.0:
				salt_b_kg = pack * 2.0


func _sanitize_finite(v: Variant, fallback: float) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return f


func _sanitize_nonneg(v: Variant, fallback: float = 0.0) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return maxf(0.0, f)


func _compute_tetens_vpd_kpa(temp_c: float, rh_pct: float) -> float:
	var t := clampf(_sanitize_finite(temp_c, 22.0), -30.0, 80.0)
	var rh := clampf(_sanitize_finite(rh_pct, 62.0), 0.0, 100.0)
	var es_kpa := 0.61078 * exp((17.27 * t) / (t + 237.3))
	return maxf(0.0, es_kpa * (1.0 - rh / 100.0))


const LIGHTS_START_H := 6.0


func _compute_lit_fraction(hour_of_day: float, dt_h: float, safe_photo_h: float) -> float:
	if safe_photo_h <= 0.0:
		return 0.0
	if safe_photo_h >= 24.0:
		return 1.0
	var hod := fposmod(_sanitize_nonneg(hour_of_day, 12.0), 24.0)
	var t0 := fposmod(hod - LIGHTS_START_H, 24.0)
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return 1.0 if t0 < safe_photo_h else 0.0
	var full_days := int(floor(dt_h / 24.0))
	var lit_h := float(full_days) * safe_photo_h
	var rem_h := dt_h - float(full_days) * 24.0
	var t1 := t0 + rem_h
	var overlap0 := maxf(0.0, minf(t1, safe_photo_h) - maxf(t0, 0.0))
	var overlap1 := maxf(0.0, minf(t1, 24.0 + safe_photo_h) - maxf(t0, 24.0))
	return clampf((lit_h + overlap0 + overlap1) / dt_h, 0.0, 1.0)


func _lights_are_on(hour_of_day: float, safe_photo_h: float) -> bool:
	return _compute_lit_fraction(hour_of_day, 0.0, safe_photo_h) > 0.5


func _raise(hazards: HazardEngine, id: String, severity: String, message: String, now_h: float) -> void:
	if hazards != null:
		hazards.raise_hazard(id, severity, "grow_room", message, now_h)


func _clear(hazards: HazardEngine, id: String) -> void:
	if hazards != null:
		hazards.clear_hazard(id)


func set_controls(
	p_temp_c: float,
	p_rh_pct: float,
	p_ppfd: float,
	p_ec_ms: float,
	p_dehumidifier_on: bool,
	p_irrigation_l_per_h: float = -1.0,
	p_photoperiod_h: float = -1.0,
	p_co2_ppm: float = -1.0
) -> void:
	# Store player-entered unsafe values verbatim (no artificial safety lockouts)
	target_temp_c = maxf(-50.0, _sanitize_finite(p_temp_c, target_temp_c))
	target_rh_pct = clampf(_sanitize_finite(p_rh_pct, target_rh_pct), 0.0, 100.0)
	ppfd_umol = _sanitize_nonneg(p_ppfd, ppfd_umol)
	salt_ec_ms = _sanitize_nonneg(p_ec_ms, salt_ec_ms)
	dehumidifier_on = p_dehumidifier_on

	if not is_nan(p_irrigation_l_per_h) and not is_inf(p_irrigation_l_per_h) and p_irrigation_l_per_h >= 0.0:
		irrigation_l_per_h = p_irrigation_l_per_h
	if not is_nan(p_photoperiod_h) and not is_inf(p_photoperiod_h) and p_photoperiod_h >= 0.0:
		photoperiod_h = clampf(p_photoperiod_h, 0.0, 24.0)
	if not is_nan(p_co2_ppm) and not is_inf(p_co2_ppm) and p_co2_ppm >= 0.0:
		co2_ppm = p_co2_ppm


func compute_electrical_load_kw(hour_of_day: float, dt_h: float = 0.0) -> float:
	var racks := maxi(0, rack_count)
	if racks == 0:
		return 0.0
	var safe_ppfd := _sanitize_nonneg(ppfd_umol, 350.0)
	var safe_photo := clampf(_sanitize_nonneg(photoperiod_h, 16.0), 0.0, 24.0)
	var lit_frac := _compute_lit_fraction(hour_of_day, dt_h, safe_photo)
	var base_per_rack_kw := maxf(0.1, _rack_rated_kw - 0.75)
	var led_per_rack_kw := 0.75 * (safe_ppfd / 350.0) * lit_frac
	var dehum_per_rack_kw := 0.15 if dehumidifier_on else 0.0
	var climate_per_rack_kw := absf(_sanitize_finite(target_temp_c, 22.0) - 21.5) * 0.02
	return float(racks) * (base_per_rack_kw + led_per_rack_kw + dehum_per_rack_kw + climate_per_rack_kw)


func estimate_electrical_kw(hour_of_day: float, dt_h: float = 0.0) -> float:
	return compute_electrical_load_kw(hour_of_day, dt_h)


func compute_water_demand_l(dt_h: float) -> float:
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return 0.0
	var racks := maxi(0, rack_count)
	if racks == 0:
		return 0.0
	var safe_irrig := _sanitize_nonneg(irrigation_l_per_h, 6.0)
	return safe_irrig * (float(racks) / 4.0) * dt_h


func apply_tending(quality: float) -> float:
	var q := clampf(_sanitize_nonneg(quality, 0.0), 0.0, 1.5)
	if q <= 0.0 or maxi(0, rack_count) == 0:
		return 0.0
	var before := crop_health_pct
	crop_health_pct = clampf(crop_health_pct + 2.5 * q, 0.0, 100.0)
	grime_pct = clampf(grime_pct - 4.0 * q, 0.0, 100.0)
	_update_visual_tint_state(false, false, false)
	return maxf(0.0, crop_health_pct - before)


func apply_cleaning(amount: float) -> void:
	var clean_amt := _sanitize_nonneg(amount, 0.0)
	grime_pct = clampf(grime_pct - clean_amt, 0.0, 100.0)


func replant_racks() -> void:
	var racks := maxi(0, rack_count)
	crop_health_pct = 100.0
	biomass_kg = 0.2 * float(racks)
	grime_pct = minf(grime_pct, 10.0)
	visual_tint_state = "healthy"


func step_hours(
	dt_h: float,
	hour_of_day: float,
	power_available_frac: float,
	water_available_frac: float,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	# Sanitize state fields without clamping intentional unsafe player targets
	ppfd_umol = _sanitize_nonneg(ppfd_umol, 350.0)
	photoperiod_h = clampf(_sanitize_nonneg(photoperiod_h, 16.0), 0.0, 24.0)
	target_temp_c = maxf(-50.0, _sanitize_finite(target_temp_c, 22.0))
	target_rh_pct = clampf(_sanitize_finite(target_rh_pct, 62.0), 0.0, 100.0)
	irrigation_l_per_h = _sanitize_nonneg(irrigation_l_per_h, 6.0)
	salt_ec_ms = _sanitize_nonneg(salt_ec_ms, 1.8)
	co2_ppm = _sanitize_nonneg(co2_ppm, 900.0)
	rack_count = maxi(0, rack_count)

	actual_temp_c = _sanitize_finite(actual_temp_c, 22.0)
	actual_rh_pct = clampf(_sanitize_finite(actual_rh_pct, 62.0), 5.0, 99.0)
	crop_health_pct = clampf(_sanitize_finite(crop_health_pct, 100.0), 0.0, 100.0)
	biomass_kg = _sanitize_nonneg(biomass_kg, 0.0)
	harvested_food_kg = _sanitize_nonneg(harvested_food_kg, 0.0)
	salt_a_kg = _sanitize_nonneg(salt_a_kg, 0.0)
	salt_b_kg = _sanitize_nonneg(salt_b_kg, 0.0)
	grime_pct = clampf(_sanitize_finite(grime_pct, 0.0), 0.0, 100.0)

	var safe_now_h := _sanitize_nonneg(now_h, 0.0)
	var safe_hod := fposmod(_sanitize_nonneg(hour_of_day, 12.0), 24.0)
	var p_frac := clampf(_sanitize_nonneg(power_available_frac, 1.0), 0.0, 1.0)
	var w_frac := clampf(_sanitize_nonneg(water_available_frac, 1.0), 0.0, 1.0)

	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		vpd_kpa = _compute_tetens_vpd_kpa(actual_temp_c, actual_rh_pct)
		return {
			"electrical_kw": compute_electrical_load_kw(safe_hod),
			"water_demand_l": 0.0,
			"biomass_delta_kg": 0.0,
			"harvested_delta_kg": 0.0,
			"vpd_kpa": vpd_kpa,
			"actual_temp_c": actual_temp_c,
			"actual_rh_pct": actual_rh_pct,
			"crop_health_pct": crop_health_pct,
			"visual_tint_state": visual_tint_state,
		}

	var lit_frac := _compute_lit_fraction(safe_hod, dt_h, photoperiod_h)
	var active_lit_frac := lit_frac if p_frac > 0.1 else 0.0

	# Temperature relaxation toward player target (+ excessive lamp heat if PPFD extreme)
	var lamp_heat_c := maxf(0.0, (ppfd_umol / 350.0) - 1.0) * 1.5 * active_lit_frac
	var lamp_heat_contrib := lamp_heat_c * (1.0 if (breaker_override_bypass or ppfd_umol > 900.0) else 0.25)
	var eq_temp_c := lerpf(21.5, target_temp_c, p_frac) + lamp_heat_contrib
	var temp_alpha := 1.0 - exp(-dt_h / 1.0)
	actual_temp_c += temp_alpha * (eq_temp_c - actual_temp_c)

	# Humidity relaxation: dehumidifier controls toward target_rh_pct; if off/unpowered, canopy transpiration drives RH high
	var eq_rh_pct := target_rh_pct
	if not dehumidifier_on or p_frac <= 0.2:
		if rack_count > 0:
			var transpiration_rh := 88.0 + minf(8.0, float(rack_count) * 1.5)
			eq_rh_pct = clampf(maxf(target_rh_pct, transpiration_rh), 15.0, 98.0)
		else:
			eq_rh_pct = clampf(maxf(target_rh_pct, 68.0), 15.0, 98.0)
	var rh_alpha := 1.0 - exp(-dt_h / 1.5)
	actual_rh_pct = clampf(actual_rh_pct + rh_alpha * (eq_rh_pct - actual_rh_pct), 5.0, 99.0)

	vpd_kpa = _compute_tetens_vpd_kpa(actual_temp_c, actual_rh_pct)

	var elec_kw := compute_electrical_load_kw(safe_hod, dt_h)
	var water_dem_l := compute_water_demand_l(dt_h)

	if rack_count == 0:
		_clear_all_crop_hazards(hazards)
		visual_tint_state = "healthy"
		return {
			"electrical_kw": 0.0,
			"water_demand_l": 0.0,
			"biomass_delta_kg": 0.0,
			"harvested_delta_kg": 0.0,
			"vpd_kpa": vpd_kpa,
			"actual_temp_c": actual_temp_c,
			"actual_rh_pct": actual_rh_pct,
			"crop_health_pct": crop_health_pct,
			"visual_tint_state": visual_tint_state,
		}

	var effective_irrig := irrigation_l_per_h * w_frac * (1.0 if p_frac > 0.1 else 0.0)
	var rack_scale := float(rack_count) / 4.0

	# Nutrient salt consumption (Salt A + Salt B)
	var salt_rate_kg_per_h := 0.004 * rack_scale * (salt_ec_ms / 1.8) * clampf(effective_irrig / 6.0, 0.0, 2.5)
	var salt_used_each := salt_rate_kg_per_h * dt_h
	salt_a_kg = maxf(0.0, salt_a_kg - salt_used_each)
	salt_b_kg = maxf(0.0, salt_b_kg - salt_used_each)

	# Grime accumulation (faster under mold/high-RH conditions)
	var grime_before := grime_pct
	var grime_rate := 0.35 + (0.65 if actual_rh_pct >= 80.0 else 0.0)
	grime_pct = clampf(grime_pct + grime_rate * dt_h, 0.0, 100.0)
	var grime_mid := (grime_before + grime_pct) * 0.5

	# Consequence physics & HazardEngine checks
	var damage_rate_per_h := 0.0
	var burn_active := false
	var wilt_active := false
	var any_stress := false

	# 1. Temperature stress
	if actual_temp_c >= 35.0:
		damage_rate_per_h += 4.5 + (actual_temp_c - 35.0) * 0.8
		burn_active = actual_temp_c >= 40.0
		any_stress = true
		_raise(hazards, "crop_heat_stress", "red", "Grow room critical heat: %.1f C" % actual_temp_c, safe_now_h)
		_clear(hazards, "crop_cold_stress")
	elif actual_temp_c >= 29.0:
		damage_rate_per_h += 0.8 + (actual_temp_c - 29.0) * 0.4
		any_stress = true
		_raise(hazards, "crop_heat_stress", "amber", "Grow room elevated temperature: %.1f C" % actual_temp_c, safe_now_h)
		_clear(hazards, "crop_cold_stress")
	elif actual_temp_c <= 10.0:
		damage_rate_per_h += 3.5 + (10.0 - actual_temp_c) * 0.5
		wilt_active = true
		any_stress = true
		_raise(hazards, "crop_cold_stress", "red", "Grow room freezing/cold stress: %.1f C" % actual_temp_c, safe_now_h)
		_clear(hazards, "crop_heat_stress")
	elif actual_temp_c <= 14.0:
		damage_rate_per_h += 0.8
		any_stress = true
		_raise(hazards, "crop_cold_stress", "amber", "Grow room too cool: %.1f C" % actual_temp_c, safe_now_h)
		_clear(hazards, "crop_heat_stress")
	else:
		_clear(hazards, "crop_heat_stress")
		_clear(hazards, "crop_cold_stress")

	# 2. Irrigation / drought stress
	if effective_irrig <= 0.1:
		damage_rate_per_h += 6.5
		wilt_active = true
		any_stress = true
		_raise(hazards, "crop_irrigation_dry", "red", "Hydroponic irrigation dry (0.0 L/h delivered)", safe_now_h)
	elif effective_irrig < 2.5:
		damage_rate_per_h += 2.0
		wilt_active = true
		any_stress = true
		_raise(hazards, "crop_irrigation_dry", "amber", "Hydroponic irrigation low: %.1f L/h" % effective_irrig, safe_now_h)
	else:
		_clear(hazards, "crop_irrigation_dry")

	# 3. Nutrient EC / salt depletion
	if salt_ec_ms >= 5.0:
		damage_rate_per_h += 5.0 + (salt_ec_ms - 5.0) * 1.2
		burn_active = true
		any_stress = true
		_raise(hazards, "crop_nutrient_burn", "red", "Severe nutrient salt burn: EC %.1f mS/cm" % salt_ec_ms, safe_now_h)
		_clear(hazards, "crop_nutrient_low")
	elif salt_ec_ms >= 3.2:
		damage_rate_per_h += 1.2
		burn_active = true
		any_stress = true
		_raise(hazards, "crop_nutrient_burn", "amber", "Elevated nutrient EC risk: %.1f mS/cm" % salt_ec_ms, safe_now_h)
		_clear(hazards, "crop_nutrient_low")
	elif salt_ec_ms < 0.6:
		damage_rate_per_h += 0.8
		any_stress = true
		_raise(hazards, "crop_nutrient_low", "amber", "Low nutrient EC: %.1f mS/cm" % salt_ec_ms, safe_now_h)
		_clear(hazards, "crop_nutrient_burn")
	else:
		_clear(hazards, "crop_nutrient_burn")
		_clear(hazards, "crop_nutrient_low")

	if salt_a_kg <= 1e-6 or salt_b_kg <= 1e-6:
		damage_rate_per_h += 2.5
		any_stress = true
		_raise(hazards, "crop_nutrient_depleted", "red", "Hydroponic Salt A/B stock exhausted", safe_now_h)
	else:
		_clear(hazards, "crop_nutrient_depleted")

	# 4. Light scorch / photobleaching
	if photoperiod_h > 0.0 and ppfd_umol >= 1100.0:
		damage_rate_per_h += (3.0 + (ppfd_umol - 1100.0) * 0.005) * active_lit_frac
		burn_active = true
		any_stress = true
		_raise(hazards, "crop_light_scorch", "red", "Extreme PPFD light scorch: %.0f umol/m2/s" % ppfd_umol, safe_now_h)
	elif photoperiod_h > 0.0 and ppfd_umol >= 850.0:
		damage_rate_per_h += 0.7 * active_lit_frac
		any_stress = true
		_raise(hazards, "crop_light_scorch", "amber", "High PPFD canopy stress: %.0f umol/m2/s" % ppfd_umol, safe_now_h)
	else:
		_clear(hazards, "crop_light_scorch")

	# 5. Humidity & mold risk
	if actual_rh_pct >= 88.0:
		damage_rate_per_h += 2.5
		any_stress = true
		_raise(hazards, "crop_mold_risk", "red", "High humidity mold outbreak risk: %.0f%% RH" % actual_rh_pct, safe_now_h)
	elif actual_rh_pct >= 78.0:
		damage_rate_per_h += 0.9
		any_stress = true
		_raise(hazards, "crop_mold_risk", "amber", "Elevated humidity mold risk: %.0f%% RH" % actual_rh_pct, safe_now_h)
	else:
		_clear(hazards, "crop_mold_risk")

	# 6. Extreme VPD & grime penalties
	if vpd_kpa > 2.5:
		damage_rate_per_h += 1.2 * (vpd_kpa - 2.5)
		wilt_active = true
		any_stress = true
	if grime_pct >= 70.0:
		damage_rate_per_h += 0.4
		any_stress = true
		_raise(hazards, "crop_grime_buildup", "amber", "Grow room bio-grime at %.0f%%; cleaning needed" % grime_pct, safe_now_h)
	else:
		_clear(hazards, "crop_grime_buildup")

	# Health change (slow recovery only when completely stress-free)
	if damage_rate_per_h > 0.0:
		crop_health_pct = clampf(crop_health_pct - damage_rate_per_h * dt_h, 0.0, 100.0)
	else:
		crop_health_pct = clampf(crop_health_pct + 1.25 * dt_h, 0.0, 100.0)

	# Biomass growth & harvest
	var biomass_before := biomass_kg
	var harvested_before := harvested_food_kg
	var nutrient_ok := salt_a_kg > 1e-6 and salt_b_kg > 1e-6 and salt_ec_ms >= 0.4
	if crop_health_pct > 15.0 and effective_irrig > 0.5 and nutrient_ok and p_frac > 0.1:
		var ppfd_factor := clampf(ppfd_umol / 350.0, 0.0, 1.35)
		var co2_factor := clampf(co2_ppm / 900.0, 0.5, 1.25)
		var health_factor := crop_health_pct / 100.0
		var grime_factor := 1.0 - (grime_mid / 250.0)
		var stress_penalty := 0.25 if damage_rate_per_h > 2.0 else (0.7 if damage_rate_per_h > 0.0 else 1.0)
		var growth_kg := 0.06 * float(rack_count) * active_lit_frac * ppfd_factor * co2_factor * health_factor * grime_factor * stress_penalty * dt_h
		biomass_kg = maxf(0.0, biomass_kg + growth_kg)

		var harvest_threshold_kg := 1.0 * float(rack_count)
		var residual_kg := 0.25 * float(rack_count)
		if biomass_kg >= harvest_threshold_kg:
			var yield_kg := biomass_kg - residual_kg
			biomass_kg = residual_kg
			harvested_food_kg += maxf(0.0, yield_kg)
	elif crop_health_pct <= 15.0:
		biomass_kg = maxf(0.0, biomass_kg - 0.05 * float(rack_count) * dt_h)

	_update_visual_tint_state(burn_active, wilt_active, any_stress)

	return {
		"electrical_kw": elec_kw,
		"water_demand_l": water_dem_l,
		"biomass_delta_kg": biomass_kg - biomass_before,
		"harvested_delta_kg": harvested_food_kg - harvested_before,
		"vpd_kpa": vpd_kpa,
		"actual_temp_c": actual_temp_c,
		"actual_rh_pct": actual_rh_pct,
		"crop_health_pct": crop_health_pct,
		"visual_tint_state": visual_tint_state,
	}


func _update_visual_tint_state(burn_active: bool, wilt_active: bool, any_stress: bool) -> void:
	if burn_active and crop_health_pct < 90.0:
		visual_tint_state = "burned"
	elif (wilt_active and crop_health_pct < 90.0) or crop_health_pct < 40.0:
		visual_tint_state = "wilted"
	elif crop_health_pct < 80.0 or any_stress:
		visual_tint_state = "stressed"
	else:
		visual_tint_state = "healthy"


func _clear_all_crop_hazards(hazards: HazardEngine) -> void:
	for hid in [
		"crop_heat_stress",
		"crop_cold_stress",
		"crop_irrigation_dry",
		"crop_nutrient_burn",
		"crop_nutrient_low",
		"crop_nutrient_depleted",
		"crop_light_scorch",
		"crop_mold_risk",
		"crop_grime_buildup",
	]:
		_clear(hazards, hid)
