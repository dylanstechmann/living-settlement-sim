class_name KitchenSim
extends RefCounted

const CATALOG_PATH := "res://data/catalog.json"
const KG_PER_MEAL := 0.45
const AMBIENT_TEMP_C := 24.0
const TARGET_FRIDGE_TEMP_C := 4.0

var raw_food_kg: float = 6.0
var prepared_meals: float = 8.0
var spoiled_food_kg: float = 0.0
var fridge_temp_c: float = 4.0
var fridge_enabled: bool = true
var crew_nutrition_pct: float = 95.0
var crew_hydration_pct: float = 95.0
var crew_stamina_pct: float = 95.0
var meals_cooked_total: int = 0
var meals_consumed_total: int = 0

var _galley_rated_kw: float = 1.4


func _init() -> void:
	_load_catalog_defaults()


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
	var benches: Variant = cat.get("lab_benches", [])
	if benches is Array:
		for item in benches:
			if item is Dictionary and str(item.get("id", "")) == "kitchen_galley":
				var p_kw := float(item.get("power_kw", 1.4))
				if not is_nan(p_kw) and not is_inf(p_kw) and p_kw > 0.0:
					_galley_rated_kw = p_kw
				break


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


func _raise(hazards: HazardEngine, id: String, severity: String, message: String, now_h: float) -> void:
	if hazards != null:
		hazards.raise_hazard(id, severity, "kitchen", message, now_h)


func _clear(hazards: HazardEngine, id: String) -> void:
	if hazards != null:
		hazards.clear_hazard(id)


func cook_meals(
	count: int,
	hydro: HydroponicCropSim = null,
	power_frac: float = 1.0
) -> Dictionary:
	if count <= 0:
		return {
			"ok": false,
			"meals_cooked": 0,
			"raw_kg_used": 0.0,
			"hydro_kg_used": 0.0,
			"pantry_kg_used": 0.0,
			"prepared_meals": prepared_meals,
			"reason": "invalid_count",
		}

	var p_frac := clampf(_sanitize_nonneg(power_frac, 1.0), 0.0, 1.0)
	if p_frac <= 0.05:
		return {
			"ok": false,
			"meals_cooked": 0,
			"raw_kg_used": 0.0,
			"hydro_kg_used": 0.0,
			"pantry_kg_used": 0.0,
			"prepared_meals": prepared_meals,
			"reason": "insufficient_power",
		}

	raw_food_kg = _sanitize_nonneg(raw_food_kg, 0.0)
	var hydro_avail := 0.0
	if hydro != null:
		hydro_avail = _sanitize_nonneg(hydro.harvested_food_kg, 0.0)

	var total_avail := hydro_avail + raw_food_kg
	var max_possible := int(floor((total_avail + 1e-6) / KG_PER_MEAL))
	var cooked := mini(count, max_possible)
	if cooked <= 0:
		return {
			"ok": false,
			"meals_cooked": 0,
			"raw_kg_used": 0.0,
			"hydro_kg_used": 0.0,
			"pantry_kg_used": 0.0,
			"prepared_meals": prepared_meals,
			"reason": "insufficient_food",
		}

	var needed_kg := float(cooked) * KG_PER_MEAL
	var from_hydro := minf(needed_kg, hydro_avail)
	if hydro != null and from_hydro > 0.0:
		hydro.harvested_food_kg = maxf(0.0, hydro_avail - from_hydro)
	var from_pantry := minf(needed_kg - from_hydro, raw_food_kg)
	raw_food_kg = maxf(0.0, raw_food_kg - from_pantry)

	prepared_meals = _sanitize_nonneg(prepared_meals, 0.0) + float(cooked)
	meals_cooked_total += cooked

	return {
		"ok": true,
		"meals_cooked": cooked,
		"raw_kg_used": from_hydro + from_pantry,
		"hydro_kg_used": from_hydro,
		"pantry_kg_used": from_pantry,
		"prepared_meals": prepared_meals,
		"reason": "",
	}


func consume_meal(econ: ResearchEconomySim = null) -> Dictionary:
	prepared_meals = _sanitize_nonneg(prepared_meals, 0.0)
	if prepared_meals < 1.0 - 1e-6:
		return {
			"ok": false,
			"prepared_meals": prepared_meals,
			"crew_nutrition_pct": crew_nutrition_pct,
			"crew_stamina_pct": crew_stamina_pct,
			"crew_hydration_pct": crew_hydration_pct,
			"vitamin_taken": false,
			"reason": "no_prepared_meals",
		}

	prepared_meals = maxf(0.0, prepared_meals - 1.0)
	meals_consumed_total += 1
	crew_nutrition_pct = clampf(_sanitize_nonneg(crew_nutrition_pct, 95.0) + 22.0, 0.0, 100.0)
	crew_stamina_pct = clampf(_sanitize_nonneg(crew_stamina_pct, 95.0) + 18.0, 0.0, 100.0)
	crew_hydration_pct = clampf(_sanitize_nonneg(crew_hydration_pct, 95.0) + 10.0, 0.0, 100.0)

	var vitamin_taken := false
	if econ != null:
		var vits := _sanitize_nonneg(econ.consumable_stocks.get("vitamins_doses", 0.0), 0.0)
		if vits >= 1.0:
			econ.consumable_stocks["vitamins_doses"] = maxf(0.0, vits - 1.0)
			crew_nutrition_pct = clampf(crew_nutrition_pct + 5.0, 0.0, 100.0)
			crew_stamina_pct = clampf(crew_stamina_pct + 5.0, 0.0, 100.0)
			vitamin_taken = true

	return {
		"ok": true,
		"prepared_meals": prepared_meals,
		"crew_nutrition_pct": crew_nutrition_pct,
		"crew_stamina_pct": crew_stamina_pct,
		"crew_hydration_pct": crew_hydration_pct,
		"vitamin_taken": vitamin_taken,
		"reason": "",
	}


func discard_spoiled_food(hazards: HazardEngine = null) -> float:
	var discarded := _sanitize_nonneg(spoiled_food_kg, 0.0)
	spoiled_food_kg = 0.0
	if fridge_temp_c <= 8.0:
		_clear(hazards, "kitchen_spoilage")
	return discarded


func compute_electrical_load_kw() -> float:
	if not fridge_enabled:
		return 0.02
	var excess := maxf(0.0, _sanitize_finite(fridge_temp_c, TARGET_FRIDGE_TEMP_C) - TARGET_FRIDGE_TEMP_C)
	return minf(_galley_rated_kw, 0.35 + excess * 0.06)


func compute_water_demand_l(dt_h: float) -> float:
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return 0.0
	return 0.35 * dt_h


func step_hours(
	dt_h: float,
	power_frac: float,
	water_frac: float,
	hydro: HydroponicCropSim,
	_econ: ResearchEconomySim,
	robot_kitchen_boost: float,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	raw_food_kg = _sanitize_nonneg(raw_food_kg, 0.0)
	prepared_meals = _sanitize_nonneg(prepared_meals, 0.0)
	spoiled_food_kg = _sanitize_nonneg(spoiled_food_kg, 0.0)
	fridge_temp_c = _sanitize_finite(fridge_temp_c, TARGET_FRIDGE_TEMP_C)
	crew_nutrition_pct = clampf(_sanitize_nonneg(crew_nutrition_pct, 95.0), 0.0, 100.0)
	crew_hydration_pct = clampf(_sanitize_nonneg(crew_hydration_pct, 95.0), 0.0, 100.0)
	crew_stamina_pct = clampf(_sanitize_nonneg(crew_stamina_pct, 95.0), 0.0, 100.0)

	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return {
			"electrical_kw": compute_electrical_load_kw(),
			"water_demand_l": 0.0,
			"meals_spoiled": 0.0,
			"spoiled_kg_delta": 0.0,
			"fridge_temp_c": fridge_temp_c,
			"crew_nutrition_pct": crew_nutrition_pct,
			"crew_hydration_pct": crew_hydration_pct,
			"crew_stamina_pct": crew_stamina_pct,
		}

	var safe_dt := maxf(0.0, dt_h)
	var p_frac := clampf(_sanitize_nonneg(power_frac, 1.0), 0.0, 1.0)
	var w_frac := clampf(_sanitize_nonneg(water_frac, 1.0), 0.0, 1.0)
	var kitchen_boost := clampf(_sanitize_nonneg(robot_kitchen_boost, 0.0), 0.0, 2.0)
	var safe_now_h := _sanitize_nonneg(now_h, 0.0)

	# 1. Cold-chain thermal dynamics (zero safety lockout: fridge_enabled=false warms toward ambient)
	if fridge_enabled and p_frac >= 0.25:
		var cool_alpha := 1.0 - exp(-0.65 * p_frac * safe_dt)
		fridge_temp_c = fridge_temp_c + (TARGET_FRIDGE_TEMP_C - fridge_temp_c) * cool_alpha
	else:
		var warm_alpha := 1.0 - exp(-0.28 * safe_dt)
		fridge_temp_c = fridge_temp_c + (AMBIENT_TEMP_C - fridge_temp_c) * warm_alpha

	# 2. Meal spoilage when fridge temperature exceeds safe cold-chain threshold (8 C)
	var meals_spoiled := 0.0
	var spoiled_kg_delta := 0.0
	if fridge_temp_c > 8.0:
		if prepared_meals > 1e-6:
			var excess_norm := clampf((fridge_temp_c - 8.0) / 16.0, 0.05, 1.0)
			var spoil_frac := 1.0 - exp(-0.22 * excess_norm * safe_dt)
			meals_spoiled = minf(prepared_meals, prepared_meals * spoil_frac)
			prepared_meals = maxf(0.0, prepared_meals - meals_spoiled)
			spoiled_kg_delta = meals_spoiled * KG_PER_MEAL
			spoiled_food_kg += spoiled_kg_delta
		var sev := "red" if (fridge_temp_c >= 14.0 or spoiled_food_kg >= 0.8) else "amber"
		_raise(
			hazards,
			"kitchen_spoilage",
			sev,
			"Galley cold-chain warm (%.1f C); %.1f kg spoiled" % [fridge_temp_c, spoiled_food_kg],
			safe_now_h
		)
	else:
		if spoiled_food_kg < 0.1:
			_clear(hazards, "kitchen_spoilage")

	# 3. Optional robot-assisted meal prep when stock is low
	if kitchen_boost > 0.0 and prepared_meals < 3.0 and p_frac >= 0.3:
		cook_meals(1, hydro, p_frac)

	# 4. Crew nutrition, hydration & stamina
	crew_nutrition_pct = clampf(crew_nutrition_pct - 1.4 * safe_dt, 0.0, 100.0)
	if w_frac >= 0.5:
		crew_hydration_pct = clampf(crew_hydration_pct + (95.0 - crew_hydration_pct) * (1.0 - exp(-0.5 * safe_dt)), 0.0, 100.0)
	else:
		crew_hydration_pct = clampf(crew_hydration_pct - (2.5 * (1.0 - w_frac)) * safe_dt, 0.0, 100.0)

	var stamina_decay := 1.2
	if crew_nutrition_pct < 40.0:
		stamina_decay += 1.5
	crew_stamina_pct = clampf(crew_stamina_pct - stamina_decay * safe_dt, 0.0, 100.0)

	if crew_nutrition_pct < 25.0:
		_raise(hazards, "crew_malnutrition", "red" if crew_nutrition_pct < 10.0 else "amber", "Crew nutrition low (%.0f%%); eat prepared meal" % crew_nutrition_pct, safe_now_h)
	else:
		_clear(hazards, "crew_malnutrition")

	if crew_hydration_pct < 25.0:
		_raise(hazards, "crew_dehydration", "red" if crew_hydration_pct < 10.0 else "amber", "Crew hydration low (%.0f%%)" % crew_hydration_pct, safe_now_h)
	else:
		_clear(hazards, "crew_dehydration")

	return {
		"electrical_kw": compute_electrical_load_kw(),
		"water_demand_l": compute_water_demand_l(safe_dt),
		"meals_spoiled": meals_spoiled,
		"spoiled_kg_delta": spoiled_kg_delta,
		"fridge_temp_c": fridge_temp_c,
		"crew_nutrition_pct": crew_nutrition_pct,
		"crew_hydration_pct": crew_hydration_pct,
		"crew_stamina_pct": crew_stamina_pct,
	}


func get_status_summary() -> String:
	return "Galley: %.1f meals | Raw %.1fkg | Fridge %.1fC (%s) | Crew Nutr %.0f%% Hydr %.0f%% Stam %.0f%%" % [
		prepared_meals,
		raw_food_kg,
		fridge_temp_c,
		"ON" if fridge_enabled else "OFF",
		crew_nutrition_pct,
		crew_hydration_pct,
		crew_stamina_pct,
	]


func to_save_dict() -> Dictionary:
	return {
		"raw_food_kg": raw_food_kg,
		"prepared_meals": prepared_meals,
		"spoiled_food_kg": spoiled_food_kg,
		"fridge_temp_c": fridge_temp_c,
		"fridge_enabled": fridge_enabled,
		"crew_nutrition_pct": crew_nutrition_pct,
		"crew_hydration_pct": crew_hydration_pct,
		"crew_stamina_pct": crew_stamina_pct,
		"meals_cooked_total": meals_cooked_total,
		"meals_consumed_total": meals_consumed_total,
	}


func from_save_dict(d: Dictionary) -> bool:
	if not (d is Dictionary):
		return false
	if typeof(d.get("fridge_enabled", null)) != TYPE_BOOL:
		return false

	var f_specs := {
		"raw_food_kg": [0.0, 1e9],
		"prepared_meals": [0.0, 1e9],
		"spoiled_food_kg": [0.0, 1e9],
		"fridge_temp_c": [-273.15, 1e6],
		"crew_nutrition_pct": [0.0, 100.0],
		"crew_hydration_pct": [0.0, 100.0],
		"crew_stamina_pct": [0.0, 100.0],
	}
	var parsed_f := {}
	for k in f_specs.keys():
		if not d.has(k):
			return false
		var raw: Variant = d[k]
		var vt := typeof(raw)
		if vt != TYPE_INT and vt != TYPE_FLOAT:
			return false
		var fv := float(raw)
		var rng: Array = f_specs[k]
		if is_nan(fv) or is_inf(fv) or fv < float(rng[0]) or fv > float(rng[1]):
			return false
		parsed_f[k] = fv

	var i_cooked := _val_int(d, "meals_cooked_total", 0)
	if not i_cooked["ok"]:
		return false
	var i_consumed := 0
	if d.has("meals_consumed_total"):
		var ic := _val_int(d, "meals_consumed_total", 0)
		if not ic["ok"]:
			return false
		i_consumed = int(ic["value"])

	raw_food_kg = float(parsed_f["raw_food_kg"])
	prepared_meals = float(parsed_f["prepared_meals"])
	spoiled_food_kg = float(parsed_f["spoiled_food_kg"])
	fridge_temp_c = float(parsed_f["fridge_temp_c"])
	fridge_enabled = bool(d["fridge_enabled"])
	crew_nutrition_pct = float(parsed_f["crew_nutrition_pct"])
	crew_hydration_pct = float(parsed_f["crew_hydration_pct"])
	crew_stamina_pct = float(parsed_f["crew_stamina_pct"])
	meals_cooked_total = int(i_cooked["value"])
	meals_consumed_total = i_consumed
	return true


func _val_int(d: Dictionary, key: String, min_v: int) -> Dictionary:
	if not d.has(key):
		return {"ok": false}
	var raw: Variant = d[key]
	var vt := typeof(raw)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return {"ok": false}
	var f := float(raw)
	if is_nan(f) or is_inf(f) or not is_equal_approx(f, floor(f)):
		return {"ok": false}
	var iv := int(round(f))
	if iv < min_v:
		return {"ok": false}
	return {"ok": true, "value": iv}
