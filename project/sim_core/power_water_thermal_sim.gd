class_name PowerWaterThermalSim
extends RefCounted

const CATALOG_PATH := "res://data/catalog.json"

var battery_capacity_kwh: float = 140.0
var battery_soc_kwh: float = 105.0
var battery_floor_kwh: float = 35.0
var enforce_floor_protection: bool = true

var generator_enabled: bool = true
var generator_fuel_l: float = 200.0
var generator_rated_kw: float = 25.0
var generator_fuel_rate_l_per_kwh: float = 0.30
var fuel_price_usd_per_l: float = 1.30

var water_tank_capacity_l: float = 1200.0
var water_cistern_l: float = 600.0
var water_reserve_l: float = 40.0
var water_makeup_outage: bool = false

var subsurface_temp_c: float = 21.5
var breaker_tripped: bool = false
var blackout_active: bool = false
var last_fission_kw: float = 0.0

var solar_peak_kw: float = 20.0
var bus_max_kw: float = 45.0
var battery_discharge_efficiency: float = 0.90
var base_hvac_cooling_kw: float = 6.0
var base_water_makeup_l_per_h: float = 8.0


func _init() -> void:
	_load_catalog_anchors()


func _load_catalog_anchors() -> void:
	if not FileAccess.file_exists(CATALOG_PATH):
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var cat: Dictionary = parsed
	var anchors: Dictionary = cat.get("verified_anchors", {})
	if anchors.has("fl_recommended_battery_kwh"):
		battery_capacity_kwh = maxf(1.0, float(anchors["fl_recommended_battery_kwh"]))
	if anchors.has("fl_generator_kw"):
		generator_rated_kw = maxf(0.0, float(anchors["fl_generator_kw"]))
	if anchors.has("fl_generator_fuel_l_per_kwh"):
		generator_fuel_rate_l_per_kwh = maxf(0.01, float(anchors["fl_generator_fuel_l_per_kwh"]))
	if anchors.has("fl_water_reserve_floor_l"):
		water_reserve_l = maxf(0.0, float(anchors["fl_water_reserve_floor_l"]))
	if anchors.has("fl_water_tank_capacity_l"):
		water_tank_capacity_l = maxf(1.0, float(anchors["fl_water_tank_capacity_l"]))
	for item in cat.get("consumables", []):
		if str(item.get("id", "")) == "fuel_drums":
			var pack_l := float(item.get("pack_units", 50.0))
			var cost := float(item.get("unit_cost_usd", 65.0))
			if pack_l > 0.0 and cost >= 0.0:
				fuel_price_usd_per_l = cost / pack_l
			break


func reset_breaker(hazards: HazardEngine = null) -> void:
	breaker_tripped = false
	blackout_active = false
	if hazards != null:
		hazards.clear_hazard("breaker_overload")
		hazards.clear_hazard("battery_deep_discharge")


func get_state_summary() -> Dictionary:
	return {
		"battery_capacity_kwh": battery_capacity_kwh,
		"battery_soc_kwh": battery_soc_kwh,
		"battery_floor_kwh": battery_floor_kwh,
		"fission_kw": last_fission_kw,
		"solar_peak_kw": solar_peak_kw,
		"water_cistern_l": water_cistern_l,
		"water_tank_capacity_l": water_tank_capacity_l,
		"generator_fuel_l": generator_fuel_l,
		"subsurface_temp_c": subsurface_temp_c,
		"breaker_tripped": breaker_tripped,
		"blackout_active": blackout_active,
	}


func _sanitize_nonneg(v: Variant, fallback: float = 0.0) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return maxf(0.0, f)


func _extract_electrical_kw(loads: Dictionary) -> float:
	if loads.has("electrical_kw"):
		return _sanitize_nonneg(loads["electrical_kw"])
	if loads.has("total_kw"):
		return _sanitize_nonneg(loads["total_kw"])
	var total := 0.0
	for k in ["base_kw", "hydro_kw", "drone_kw", "robot_kw", "hvac_kw", "lab_kw", "eclss_kw"]:
		if loads.has(k):
			total += _sanitize_nonneg(loads[k])
	return total


func _extract_water_l(loads: Dictionary, dt_h: float) -> float:
	if loads.has("water_l"):
		return _sanitize_nonneg(loads["water_l"])
	if loads.has("water_l_per_h"):
		return _sanitize_nonneg(loads["water_l_per_h"]) * dt_h
	return 0.0


func _raise(hazards: HazardEngine, id: String, severity: String, zone: String, message: String, now_h: float) -> void:
	if hazards != null:
		hazards.raise_hazard(id, severity, zone, message, now_h)


func _clear(hazards: HazardEngine, id: String) -> void:
	if hazards != null:
		hazards.clear_hazard(id)


func step_hours(
	dt_h: float,
	loads: Dictionary,
	weather: WeatherEngine,
	hazards: HazardEngine,
	now_h: float,
	external_fission_kw: float = 0.0,
	biome_solar_mult: float = 1.0
) -> Dictionary:
	battery_capacity_kwh = _sanitize_nonneg(battery_capacity_kwh, 140.0)
	battery_soc_kwh = clampf(_sanitize_nonneg(battery_soc_kwh), 0.0, battery_capacity_kwh)
	battery_floor_kwh = clampf(_sanitize_nonneg(battery_floor_kwh), 0.0, battery_capacity_kwh)
	generator_fuel_l = _sanitize_nonneg(generator_fuel_l)
	water_tank_capacity_l = maxf(1.0, _sanitize_nonneg(water_tank_capacity_l, 1200.0))
	water_cistern_l = clampf(_sanitize_nonneg(water_cistern_l), 0.0, water_tank_capacity_l)
	if is_nan(subsurface_temp_c) or is_inf(subsurface_temp_c):
		subsurface_temp_c = 21.5

	var safe_fission_kw := _sanitize_nonneg(external_fission_kw, 0.0)
	var safe_biome_solar_mult := 1.0
	if not (is_nan(biome_solar_mult) or is_inf(biome_solar_mult)):
		safe_biome_solar_mult = clampf(biome_solar_mult, 0.0, 2.0)
	last_fission_kw = safe_fission_kw

	var safe_now_h := 0.0 if (is_nan(now_h) or is_inf(now_h)) else maxf(0.0, now_h)
	var hour_of_day := fposmod(safe_now_h, 24.0)

	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		blackout_active = breaker_tripped
		return {
			"solar_kwh": 0.0,
			"fission_kw": safe_fission_kw,
			"fission_kwh": 0.0,
			"gen_kwh": 0.0,
			"fuel_used_l": 0.0,
			"shed_kwh": 0.0,
			"water_shortfall_l": 0.0,
			"opex_fuel_usd": 0.0,
			"served_kwh": 0.0,
			"demand_kwh": 0.0,
			"batt_charge_kwh": 0.0,
			"batt_discharge_kwh": 0.0,
			"curtailed_kwh": 0.0,
			"power_available_frac": 0.0 if breaker_tripped else 1.0,
			"water_available_frac": 1.0,
			"subsurface_temp_c": subsurface_temp_c,
			"breaker_tripped": breaker_tripped,
			"blackout_active": blackout_active,
		}

	var solar_mult := weather.solar_multiplier(hour_of_day) if weather != null else 1.0
	var solar_kw := maxf(0.0, solar_peak_kw) * maxf(0.0, solar_mult) * safe_biome_solar_mult
	var solar_kwh := solar_kw * dt_h
	var fission_kwh := safe_fission_kw * dt_h
	var supply_kwh := solar_kwh + fission_kwh

	var demand_kw := _extract_electrical_kw(loads)
	var demand_kwh := demand_kw * dt_h

	var served_kwh := 0.0
	var shed_kwh := 0.0
	var gen_kwh := 0.0
	var fuel_used_l := 0.0
	var opex_fuel_usd := 0.0
	var batt_charge_kwh := 0.0
	var batt_discharge_kwh := 0.0
	var curtailed_kwh := 0.0

	if not breaker_tripped and demand_kw > bus_max_kw:
		breaker_tripped = true
		_raise(
			hazards,
			"breaker_overload",
			"red",
			"utility_core",
			"Main microgrid breaker tripped on %.1f kW overload (limit %.1f kW)" % [demand_kw, bus_max_kw],
			safe_now_h
		)

	if breaker_tripped:
		shed_kwh = demand_kwh
		var headroom_tripped := maxf(0.0, battery_capacity_kwh - battery_soc_kwh)
		batt_charge_kwh = minf(supply_kwh, headroom_tripped)
		battery_soc_kwh = clampf(battery_soc_kwh + batt_charge_kwh, 0.0, battery_capacity_kwh)
		curtailed_kwh = maxf(0.0, supply_kwh - batt_charge_kwh)
	else:
		_clear(hazards, "breaker_overload")
		_clear(hazards, "battery_deep_discharge")

		if supply_kwh >= demand_kwh:
			served_kwh = demand_kwh
			var excess_kwh := supply_kwh - demand_kwh
			var headroom := maxf(0.0, battery_capacity_kwh - battery_soc_kwh)
			batt_charge_kwh = minf(excess_kwh, headroom)
			battery_soc_kwh = clampf(battery_soc_kwh + batt_charge_kwh, 0.0, battery_capacity_kwh)
			curtailed_kwh = maxf(0.0, excess_kwh - batt_charge_kwh)
		else:
			var deficit_kwh := demand_kwh - supply_kwh
			var soc_floor := battery_floor_kwh if enforce_floor_protection else 0.0
			var usable_soc_kwh := maxf(0.0, battery_soc_kwh - soc_floor)
			var eff := clampf(battery_discharge_efficiency, 0.1, 1.0)
			var max_deliverable_kwh := usable_soc_kwh * eff
			batt_discharge_kwh = minf(deficit_kwh, max_deliverable_kwh)
			var soc_drawn_kwh := batt_discharge_kwh / eff
			battery_soc_kwh = maxf(0.0, battery_soc_kwh - soc_drawn_kwh)
			deficit_kwh = maxf(0.0, deficit_kwh - batt_discharge_kwh)

			if deficit_kwh > 1e-9 and generator_enabled and generator_fuel_l > 0.0:
				var max_gen_kwh := maxf(0.0, generator_rated_kw) * dt_h
				var max_fuel_kwh := generator_fuel_l / maxf(0.01, generator_fuel_rate_l_per_kwh)
				gen_kwh = minf(deficit_kwh, minf(max_gen_kwh, max_fuel_kwh))
				fuel_used_l = gen_kwh * generator_fuel_rate_l_per_kwh
				generator_fuel_l = maxf(0.0, generator_fuel_l - fuel_used_l)
				opex_fuel_usd = fuel_used_l * fuel_price_usd_per_l
				deficit_kwh = maxf(0.0, deficit_kwh - gen_kwh)

			shed_kwh = deficit_kwh
			served_kwh = maxf(0.0, demand_kwh - shed_kwh)

			if shed_kwh > 1e-6 and not enforce_floor_protection and battery_soc_kwh <= 1e-6:
				breaker_tripped = true
				_raise(
					hazards,
					"battery_deep_discharge",
					"red",
					"utility_core",
					"Unprotected battery collapsed to 0.0 kWh; undervoltage breaker tripped",
					safe_now_h
				)

	# Electrical & fuel hazard checks
	if shed_kwh > 1e-6:
		_raise(
			hazards,
			"power_shed",
			"red",
			"utility_core",
			"Microgrid load shed: %.2f kWh unserved" % shed_kwh,
			safe_now_h
		)
	else:
		_clear(hazards, "power_shed")

	var soc_pct := (battery_soc_kwh / battery_capacity_kwh * 100.0) if battery_capacity_kwh > 0.0 else 0.0
	if battery_soc_kwh <= 1e-6:
		_raise(hazards, "battery_empty", "red", "utility_core", "Battery bank exhausted (0.0 kWh)", safe_now_h)
		_clear(hazards, "battery_low_soc")
	elif battery_soc_kwh <= battery_floor_kwh + 5.0 or soc_pct <= 30.0:
		_raise(
			hazards,
			"battery_low_soc",
			"amber",
			"utility_core",
			"Battery reserve low: %.1f kWh (%.0f%%)" % [battery_soc_kwh, soc_pct],
			safe_now_h
		)
		_clear(hazards, "battery_empty")
	else:
		_clear(hazards, "battery_low_soc")
		_clear(hazards, "battery_empty")

	if not enforce_floor_protection and battery_soc_kwh < battery_floor_kwh:
		_raise(
			hazards,
			"battery_floor_bypassed",
			"red",
			"utility_core",
			"Battery discharging below %.1f kWh protection floor" % battery_floor_kwh,
			safe_now_h
		)
	else:
		_clear(hazards, "battery_floor_bypassed")

	if generator_enabled and generator_fuel_l <= 1e-6:
		_raise(hazards, "generator_fuel_empty", "red", "surface_yard", "Backup generator diesel tank empty", safe_now_h)
		_clear(hazards, "generator_fuel_low")
	elif generator_enabled and generator_fuel_l < 30.0:
		_raise(
			hazards,
			"generator_fuel_low",
			"amber",
			"surface_yard",
			"Generator fuel low: %.1f L remaining" % generator_fuel_l,
			safe_now_h
		)
		_clear(hazards, "generator_fuel_empty")
	else:
		_clear(hazards, "generator_fuel_low")
		_clear(hazards, "generator_fuel_empty")

	var power_available_frac := 1.0
	if demand_kwh > 1e-9:
		power_available_frac = clampf(served_kwh / demand_kwh, 0.0, 1.0)
	elif breaker_tripped:
		power_available_frac = 0.0
	blackout_active = breaker_tripped or power_available_frac <= 0.05

	# Water cistern balance
	var rain := weather.rain_intensity() if weather != null else 0.0
	var inflow_l := 0.0
	if not water_makeup_outage:
		inflow_l = (base_water_makeup_l_per_h + rain * 10.0) * dt_h
	water_cistern_l = clampf(water_cistern_l + inflow_l, 0.0, water_tank_capacity_l)

	var water_demand_l := _extract_water_l(loads, dt_h)
	var water_shortfall_l := 0.0
	var water_available_frac := 1.0
	if water_demand_l > 1e-9:
		if water_cistern_l >= water_demand_l:
			water_cistern_l = maxf(0.0, water_cistern_l - water_demand_l)
			water_shortfall_l = 0.0
			water_available_frac = 1.0
		else:
			water_shortfall_l = maxf(0.0, water_demand_l - water_cistern_l)
			water_available_frac = clampf(water_cistern_l / water_demand_l, 0.0, 1.0)
			water_cistern_l = 0.0

	if water_cistern_l <= 1e-6:
		_raise(
			hazards,
			"water_cistern_empty",
			"red",
			"utility_core",
			"Potable cistern empty (shortfall %.1f L)" % water_shortfall_l,
			safe_now_h
		)
		_clear(hazards, "water_reserve_low")
	elif water_cistern_l <= water_reserve_l:
		_raise(
			hazards,
			"water_reserve_low",
			"amber",
			"utility_core",
			"Water cistern in reserve floor: %.1f L remaining" % water_cistern_l,
			safe_now_h
		)
		_clear(hazards, "water_cistern_empty")
	else:
		_clear(hazards, "water_reserve_low")
		_clear(hazards, "water_cistern_empty")

	# Subsurface thermal balance (unconditionally stable exponential relaxation)
	var ambient_c := weather.ambient_temp_c(hour_of_day) if weather != null else 26.0
	var earth_coupling_c := 19.5 + 0.15 * (ambient_c - 22.0)
	var served_kw := served_kwh / dt_h
	var extra_thermal_kw := _sanitize_nonneg(loads.get("thermal_kw", 0.0))
	var hvac_cooling_kw := base_hvac_cooling_kw + _sanitize_nonneg(loads.get("extra_hvac_kw", 0.0))
	var net_heat_kw := (served_kw * 0.75 + extra_thermal_kw) - (hvac_cooling_kw * power_available_frac)
	var eq_temp_c := clampf(earth_coupling_c + net_heat_kw * 0.45, 10.0, 55.0)
	var alpha := 1.0 - exp(-dt_h / 4.0)
	subsurface_temp_c = subsurface_temp_c + alpha * (eq_temp_c - subsurface_temp_c)

	if subsurface_temp_c >= 34.0:
		_raise(
			hazards,
			"subsurface_overheat",
			"red",
			"utility_core",
			"Subsurface temperature critical: %.1f C" % subsurface_temp_c,
			safe_now_h
		)
		_clear(hazards, "subsurface_warm")
	elif subsurface_temp_c >= 28.0:
		_raise(
			hazards,
			"subsurface_warm",
			"amber",
			"utility_core",
			"Subsurface temperature elevated: %.1f C" % subsurface_temp_c,
			safe_now_h
		)
		_clear(hazards, "subsurface_overheat")
	else:
		_clear(hazards, "subsurface_warm")
		_clear(hazards, "subsurface_overheat")

	return {
		"solar_kwh": solar_kwh,
		"fission_kw": safe_fission_kw,
		"fission_kwh": fission_kwh,
		"gen_kwh": gen_kwh,
		"fuel_used_l": fuel_used_l,
		"shed_kwh": shed_kwh,
		"water_shortfall_l": water_shortfall_l,
		"opex_fuel_usd": opex_fuel_usd,
		"served_kwh": served_kwh,
		"demand_kwh": demand_kwh,
		"batt_charge_kwh": batt_charge_kwh,
		"batt_discharge_kwh": batt_discharge_kwh,
		"curtailed_kwh": curtailed_kwh,
		"power_available_frac": power_available_frac,
		"water_available_frac": water_available_frac,
		"subsurface_temp_c": subsurface_temp_c,
		"breaker_tripped": breaker_tripped,
		"blackout_active": blackout_active,
	}
