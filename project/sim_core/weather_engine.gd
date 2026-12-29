class_name WeatherEngine
extends RefCounted

const VALID_REGIMES := ["clear", "cloudy", "convective_storm", "hurricane_squall"]
const ORBITAL_SOLAR_STORM := "orbital_solar_storm_48h"
const AVAILABLE_SEQUENCES: Array[String] = [
	"clear",
	"storm_3d_fl",
	"heatwave_3d",
	"mars_dust_72h",
	"lunar_eclipse_24h",
	ORBITAL_SOLAR_STORM,
]
## Off-world sequences whose per-day definition overrides solar, wind, and rain.
const OFFWORLD_SEQUENCES: Array[String] = ["mars_dust_72h", "lunar_eclipse_24h", ORBITAL_SOLAR_STORM]
## Sequences that only make sense in one biome. SettlementSim enforces this.
const SEQUENCE_REQUIRED_BIOME := {
	"storm_3d_fl": BiomeConfig.DEFAULT_BIOME_ID,
	"heatwave_3d": BiomeConfig.DEFAULT_BIOME_ID,
	"mars_dust_72h": "martian_lava_tube",
	"lunar_eclipse_24h": "lunar_south_pole",
	ORBITAL_SOLAR_STORM: "orbital_spin_ring",
}
const SEQUENCE_DAY_H := 24.0
const CATALOG_PATH := "res://data/catalog.json"

var regime: String = "clear"
var _squall_solar_mult: float = 0.25

var active_sequence_id: String = ""
var sequence_instance_id: int = 0
var sequence_start_h: float = 0.0
var sequence_elapsed_h: float = 0.0
var sequence_duration_h: float = 0.0

var _sequences: Dictionary = {}
var _current_day_label: String = ""
var _current_grid_solar_outage: bool = false
var _current_water_makeup_outage: bool = false
var _current_heatwave_bonus_c: float = 0.0


func _init() -> void:
	_sequences = _default_sequences()
	_load_anchors()


func _default_sequences() -> Dictionary:
	return {
		"storm_3d_fl": {
			"id": "storm_3d_fl",
			"duration_h": 72.0,
			"required_biome": SEQUENCE_REQUIRED_BIOME["storm_3d_fl"],
			"delivery_delayed": false,
			"days": [
				{
					"day_index": 1,
					"label": "storm-day-1",
					"base_regime": "cloudy",
					"outage_regime": "convective_storm",
					"outage_intervals": [15, 16, 17, 18],
					"makeup_outage_minutes": [1140, 1320],
				},
				{
					"day_index": 2,
					"label": "storm-day-2",
					"base_regime": "cloudy",
					"outage_regime": "hurricane_squall",
					"outage_intervals": [12, 13, 14, 15, 16, 17, 18],
					"makeup_outage_minutes": null,
				},
				{
					"day_index": 3,
					"label": "storm-day-3",
					"base_regime": "cloudy",
					"outage_regime": "convective_storm",
					"outage_intervals": [15, 16, 17, 18],
					"makeup_outage_minutes": null,
				},
			],
		},
		"heatwave_3d": {
			"id": "heatwave_3d",
			"duration_h": 72.0,
			"required_biome": SEQUENCE_REQUIRED_BIOME["heatwave_3d"],
			"delivery_delayed": false,
			"days": [
				{
					"day_index": 1,
					"label": "heatwave-day-1",
					"base_regime": "clear",
					"peak_hours": [11, 12, 13, 14, 15, 16, 17, 18],
					"temp_bonus_c": 10.5,
					"off_peak_bonus_c": 4.0,
				},
				{
					"day_index": 2,
					"label": "heatwave-day-2",
					"base_regime": "clear",
					"peak_hours": [11, 12, 13, 14, 15, 16, 17, 18],
					"temp_bonus_c": 10.5,
					"off_peak_bonus_c": 4.0,
				},
				{
					"day_index": 3,
					"label": "heatwave-day-3",
					"base_regime": "clear",
					"peak_hours": [11, 12, 13, 14, 15, 16, 17, 18],
					"temp_bonus_c": 10.5,
					"off_peak_bonus_c": 4.0,
				},
			],
		},
		"mars_dust_72h": {
			"id": "mars_dust_72h",
			"duration_h": 72.0,
			"required_biome": SEQUENCE_REQUIRED_BIOME["mars_dust_72h"],
			"delivery_delayed": true,
			"delay_banner_label": "MARS DUST STORM",
			"days": [
				{
					"day_index": 1,
					"label": "mars-dust-day-1",
					"base_regime": "cloudy",
					"solar_factor": 0.28,
					"wind_kph": 58.0,
					"ambient_base_c": -50.0,
					"grid_solar_outage": true,
					"delivery_delayed": true,
					"dust_alert": true,
				},
				{
					"day_index": 2,
					"label": "mars-dust-day-2",
					"base_regime": "cloudy",
					"solar_factor": 0.15,
					"wind_kph": 85.0,
					"ambient_base_c": -60.0,
					"grid_solar_outage": true,
					"delivery_delayed": true,
					"dust_alert": true,
				},
				{
					"day_index": 3,
					"label": "mars-dust-day-3",
					"base_regime": "cloudy",
					"solar_factor": 0.24,
					"wind_kph": 65.0,
					"ambient_base_c": -52.0,
					"grid_solar_outage": true,
					"delivery_delayed": true,
					"dust_alert": true,
				},
			],
		},
		"lunar_eclipse_24h": {
			"id": "lunar_eclipse_24h",
			"duration_h": 24.0,
			"required_biome": SEQUENCE_REQUIRED_BIOME["lunar_eclipse_24h"],
			"delivery_delayed": false,
			"days": [
				{
					"day_index": 1,
					"label": "lunar-eclipse-day-1",
					"base_regime": "clear",
					"solar_factor": 0.0,
					"wind_kph": 0.0,
					"ambient_fixed_c": -170.0,
					"grid_solar_outage": true,
					"delivery_delayed": false,
					"dust_alert": false,
				},
			],
		},
		# Illustrative game values, not a space-weather or radiation-protection model.
		ORBITAL_SOLAR_STORM: {
			"id": ORBITAL_SOLAR_STORM,
			"duration_h": 48.0,
			"required_biome": SEQUENCE_REQUIRED_BIOME[ORBITAL_SOLAR_STORM],
			"delivery_delayed": true,
			"delay_banner_label": "ORBITAL SOLAR STORM",
			"days": [
				{
					"day_index": 1,
					"label": "solar-storm-peak",
					"base_regime": "clear",
					"solar_factor": 0.35,
					"wind_kph": 0.0,
					"ambient_fixed_c": -223.15,
					"grid_solar_outage": true,
					"radiation_msv_h": 5.0,
				},
				{
					"day_index": 2,
					"label": "solar-storm-decay",
					"base_regime": "clear",
					"solar_factor": 0.65,
					"wind_kph": 0.0,
					"ambient_fixed_c": -223.15,
					"grid_solar_outage": true,
					"radiation_msv_h": 2.0,
				},
			],
		},
	}


func _load_anchors() -> void:
	if not FileAccess.file_exists(CATALOG_PATH):
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		var anchors: Dictionary = parsed.get("verified_anchors", {})
		if anchors.has("fl_squall_solar_mult"):
			var val := float(anchors["fl_squall_solar_mult"])
			if not is_nan(val) and not is_inf(val) and val >= 0.0:
				_squall_solar_mult = val
		var seqs: Variant = parsed.get("weather_sequences", [])
		if seqs is Array:
			for entry in seqs:
				if entry is Dictionary:
					var sid := str(entry.get("id", ""))
					if not sid.is_empty() and entry.has("days") and entry["days"] is Array:
						var merged: Dictionary = (
							(_sequences[sid] as Dictionary).duplicate(true)
							if (_sequences.has(sid) and _sequences[sid] is Dictionary)
							else {}
						)
						for k in entry.keys():
							var ev: Variant = entry[k]
							merged[k] = ev.duplicate(true) if (ev is Dictionary or ev is Array) else ev
						_sequences[sid] = merged


## Defaults-only biome check (prefer instance method is_sequence_allowed_for_biome for catalog-merged sequences).
static func is_sequence_allowed_in_biome(seq_id: String, biome_id: String) -> bool:
	return str(SEQUENCE_REQUIRED_BIOME.get(seq_id, biome_id)) == biome_id


func get_required_biome(seq_id: String) -> String:
	if _sequences.has(seq_id) and _sequences[seq_id] is Dictionary:
		var seq := _sequences[seq_id] as Dictionary
		if seq.has("required_biome"):
			var raw: Variant = seq["required_biome"]
			return (raw as String).strip_edges() if raw is String else ""
	return str(SEQUENCE_REQUIRED_BIOME.get(seq_id, ""))


func is_sequence_allowed_for_biome(seq_id: String, biome_id: String) -> bool:
	var req := get_required_biome(seq_id)
	return req.is_empty() or req == biome_id


func get_available_sequences() -> Array[String]:
	var out: Array[String] = []
	for sid in AVAILABLE_SEQUENCES:
		out.append(sid)
	for k in _sequences.keys():
		var ks := str(k)
		if not ks.is_empty() and not out.has(ks):
			out.append(ks)
	return out


func set_sequence(seq_id: String, now_h: float = 0.0) -> bool:
	var clean := seq_id.strip_edges()
	if clean.is_empty() or clean == "clear":
		if is_nan(now_h) or is_inf(now_h) or now_h < 0.0:
			return false
		clear_sequence()
		return true
	return start_sequence(clean, now_h)


func set_regime(r: String) -> void:
	if VALID_REGIMES.has(r):
		regime = r


func regime_solar_factor() -> float:
	if OFFWORLD_SEQUENCES.has(active_sequence_id):
		var day_def := _current_day_def(active_sequence_id, sequence_elapsed_h)
		if day_def.has("solar_factor"):
			return clampf(float(day_def["solar_factor"]), 0.0, 1.0)
	match regime:
		"clear":
			return 1.0
		"cloudy":
			return 0.55
		"convective_storm":
			return 0.35
		"hurricane_squall":
			return _squall_solar_mult
		_:
			return 1.0


func solar_multiplier(hour_of_day: float) -> float:
	if is_nan(hour_of_day) or is_inf(hour_of_day):
		return 0.0
	if active_sequence_id == "lunar_eclipse_24h":
		return 0.0
	var h := fposmod(hour_of_day, 24.0)
	if h <= 6.0 or h >= 18.0:
		return 0.0
	var diurnal := sin(PI * (h - 6.0) / 12.0)
	return maxf(0.0, diurnal * regime_solar_factor())


func _heatwave_bonus_for_hour(seq_id: String, day_def: Dictionary, hour_of_day: float) -> float:
	if seq_id != "heatwave_3d" or not day_def.has("temp_bonus_c"):
		return 0.0
	var hour_slot := int(floor(hour_of_day))
	var peak_hours: Variant = day_def.get("peak_hours", [])
	if peak_hours is Array:
		for ph in peak_hours:
			if int(ph) == hour_slot:
				return float(day_def.get("temp_bonus_c", 10.5))
	return float(day_def.get("off_peak_bonus_c", 4.0))


func _current_day_def(seq_id: String, elapsed_h: float) -> Dictionary:
	if not _sequences.has(seq_id):
		return {}
	var seq: Dictionary = _sequences[seq_id]
	var days: Variant = seq.get("days", [])
	if not (days is Array) or (days as Array).is_empty():
		return {}
	var day_arr: Array = days
	var day_idx := clampi(int(floor(maxf(0.0, elapsed_h) / SEQUENCE_DAY_H)), 0, day_arr.size() - 1)
	if day_arr[day_idx] is Dictionary:
		return day_arr[day_idx] as Dictionary
	return {}


func ambient_temp_c(hour_of_day: float) -> float:
	var h := 12.0
	if not is_nan(hour_of_day) and not is_inf(hour_of_day):
		h = fposmod(hour_of_day, 24.0)
	if active_sequence_id == ORBITAL_SOLAR_STORM:
		var orb_def := _current_day_def(active_sequence_id, sequence_elapsed_h)
		return float(orb_def.get("ambient_fixed_c", -223.15))
	if active_sequence_id == "lunar_eclipse_24h":
		var ecl_def := _current_day_def(active_sequence_id, sequence_elapsed_h)
		return float(ecl_def.get("ambient_fixed_c", -170.0))
	if active_sequence_id == "mars_dust_72h":
		var mars_def := _current_day_def(active_sequence_id, sequence_elapsed_h)
		var mars_base := float(mars_def.get("ambient_base_c", -54.0))
		return clampf(mars_base + 2.0 * sin(PI * (h - 9.0) / 12.0), -62.0, -48.0)
	var base := 27.0 + 5.0 * sin(PI * (h - 9.0) / 12.0)
	var offset := 0.0
	match regime:
		"cloudy":
			offset = -2.0
		"convective_storm":
			offset = -4.5
		"hurricane_squall":
			offset = -5.5
		_:
			offset = 0.0
	var heatwave_bonus := 0.0
	if active_sequence_id == "heatwave_3d":
		var day_def := _current_day_def(active_sequence_id, sequence_elapsed_h)
		heatwave_bonus = _heatwave_bonus_for_hour(active_sequence_id, day_def, h)
	return base + offset + heatwave_bonus


func rain_intensity() -> float:
	if OFFWORLD_SEQUENCES.has(active_sequence_id):
		return 0.0
	match regime:
		"convective_storm":
			return 0.65
		"hurricane_squall":
			return 1.0
		_:
			return 0.0


func rainfall_mm_h() -> float:
	return rain_intensity() * 25.0


func wind_kph() -> float:
	if OFFWORLD_SEQUENCES.has(active_sequence_id):
		var day_def := _current_day_def(active_sequence_id, sequence_elapsed_h)
		if day_def.has("wind_kph"):
			return maxf(0.0, float(day_def["wind_kph"]))
	match regime:
		"clear":
			return 8.0
		"cloudy":
			return 14.0
		"convective_storm":
			return 42.0
		"hurricane_squall":
			return 95.0
		_:
			return 8.0


func is_dust_alert() -> bool:
	if active_sequence_id != "mars_dust_72h":
		return false
	var day_def := _current_day_def(active_sequence_id, sequence_elapsed_h)
	return bool(day_def.get("dust_alert", true))


## Unshielded dose rate outside the habitat; zero if the active phase has no radiation.
func radiation_msv_h() -> float:
	return _day_radiation_rate(_current_day_def(active_sequence_id, sequence_elapsed_h))


## Integrate exposure over each phase that overlaps [from_h, to_h], before advancing the weather.
func radiation_dose_msv(from_h: float, to_h: float) -> float:
	if active_sequence_id.is_empty() or not is_finite(from_h) or not is_finite(to_h):
		return 0.0
	var from_elapsed := maxf(0.0, from_h - sequence_start_h)
	var to_elapsed := minf(sequence_duration_h, to_h - sequence_start_h)
	if to_elapsed <= from_elapsed:
		return 0.0
	var seq: Dictionary = _sequences.get(active_sequence_id, {})
	var days: Variant = seq.get("days", [])
	if not (days is Array):
		return 0.0
	var dose := 0.0
	for i in range(days.size()):
		var phase_start := maxf(from_elapsed, i * SEQUENCE_DAY_H)
		# As in _current_day_def, the final phase lasts until the sequence ends.
		var phase_end := to_elapsed if i == days.size() - 1 else minf(to_elapsed, (i + 1) * SEQUENCE_DAY_H)
		if phase_end > phase_start:
			dose += _day_radiation_rate(days[i]) * (phase_end - phase_start)
	return dose


static func _day_radiation_rate(day_def: Variant) -> float:
	if not (day_def is Dictionary):
		return 0.0
	var value: Variant = day_def.get("radiation_msv_h", 0.0)
	if (value is float or value is int) and is_finite(float(value)):
		return maxf(0.0, float(value))
	return 0.0


func is_delivery_delayed() -> bool:
	if not active_sequence_id.is_empty() and _sequences.has(active_sequence_id):
		var seq: Dictionary = _sequences[active_sequence_id]
		var day_def := _current_day_def(active_sequence_id, sequence_elapsed_h)
		if day_def.has("delivery_delayed"):
			if bool(day_def["delivery_delayed"]):
				return true
		elif bool(seq.get("delivery_delayed", false)):
			return true
	return regime == "convective_storm" or regime == "hurricane_squall"


func get_delivery_delay_label() -> String:
	if not active_sequence_id.is_empty() and _sequences.has(active_sequence_id):
		var seq: Dictionary = _sequences[active_sequence_id]
		var raw_label: Variant = seq.get("delay_banner_label", "")
		if raw_label is String:
			var label := (raw_label as String).strip_edges()
			if not label.is_empty():
				return label
	return regime.replace("_", " ").to_upper()


func start_sequence(seq_id: String, now_h: float) -> bool:
	if is_nan(now_h) or is_inf(now_h) or now_h < 0.0:
		return false
	if seq_id == "clear":
		clear_sequence()
		return true
	if not _sequences.has(seq_id):
		return false
	var seq: Dictionary = _sequences[seq_id]
	var dur := float(seq.get("duration_h", 72.0))
	if is_nan(dur) or is_inf(dur) or dur <= 0.0:
		return false
	active_sequence_id = seq_id
	sequence_instance_id += 1
	sequence_start_h = now_h
	sequence_elapsed_h = 0.0
	sequence_duration_h = dur
	step_sequence(now_h)
	return true


func clear_sequence() -> void:
	active_sequence_id = ""
	sequence_start_h = 0.0
	sequence_elapsed_h = 0.0
	sequence_duration_h = 0.0
	_current_day_label = ""
	_current_grid_solar_outage = false
	_current_water_makeup_outage = false
	_current_heatwave_bonus_c = 0.0
	regime = "clear"


func _evaluate_sequence_at(seq_id: String, start_h: float, duration_h: float, now_h: float) -> Dictionary:
	var elapsed := maxf(0.0, now_h - start_h)
	if elapsed >= duration_h:
		return {"expired": true}

	var day_def := _current_day_def(seq_id, elapsed)
	var day_label := str(day_def.get("label", ""))
	var hour_of_day := fposmod(now_h, 24.0)
	var hour_slot := int(floor(hour_of_day))
	var minute_of_day := hour_of_day * 60.0

	var grid_outage := bool(day_def.get("grid_solar_outage", false))
	var eval_regime := str(day_def.get("base_regime", "clear"))
	var outage_intervals: Variant = day_def.get("outage_intervals", [])
	if outage_intervals is Array:
		for iv in outage_intervals:
			if int(iv) == hour_slot:
				grid_outage = true
				eval_regime = str(day_def.get("outage_regime", "convective_storm"))
				break

	var makeup_outage := false
	var makeup_window: Variant = day_def.get("makeup_outage_minutes", null)
	if makeup_window is Array and (makeup_window as Array).size() >= 2:
		var m_start := float(makeup_window[0])
		var m_end := float(makeup_window[1])
		if minute_of_day >= m_start and minute_of_day < m_end:
			makeup_outage = true

	var bonus_c := _heatwave_bonus_for_hour(seq_id, day_def, hour_of_day)
	return {
		"expired": false,
		"active": true,
		"sequence_id": seq_id,
		"day_label": day_label,
		"regime": eval_regime,
		"grid_solar_outage": grid_outage,
		"water_makeup_outage": makeup_outage,
		"heatwave_temp_bonus_c": bonus_c,
		"elapsed_h": elapsed,
		"remaining_h": maxf(0.0, duration_h - elapsed),
	}


func step_sequence(now_h: float) -> Dictionary:
	if active_sequence_id.is_empty():
		return get_sequence_status()
	if is_nan(now_h) or is_inf(now_h):
		return get_sequence_status()

	var ev := _evaluate_sequence_at(active_sequence_id, sequence_start_h, sequence_duration_h, now_h)
	if bool(ev.get("expired", false)):
		clear_sequence()
		return get_sequence_status()

	sequence_elapsed_h = float(ev["elapsed_h"])
	_current_day_label = str(ev["day_label"])
	_current_grid_solar_outage = bool(ev["grid_solar_outage"])
	_current_water_makeup_outage = bool(ev["water_makeup_outage"])
	_current_heatwave_bonus_c = float(ev["heatwave_temp_bonus_c"])
	set_regime(str(ev["regime"]))
	return get_sequence_status()


func is_water_makeup_outage(now_h: float = -1.0) -> bool:
	if active_sequence_id.is_empty():
		return false
	if now_h < 0.0 or is_nan(now_h) or is_inf(now_h):
		return _current_water_makeup_outage
	var ev := _evaluate_sequence_at(active_sequence_id, sequence_start_h, sequence_duration_h, now_h)
	if bool(ev.get("expired", false)):
		return false
	return bool(ev.get("water_makeup_outage", false))


func get_sequence_status() -> Dictionary:
	var is_active := not active_sequence_id.is_empty()
	var remaining := maxf(0.0, sequence_duration_h - sequence_elapsed_h) if is_active else 0.0
	return {
		"active": is_active,
		"sequence_id": active_sequence_id,
		"day_label": _current_day_label if is_active else "",
		"regime": regime,
		"grid_solar_outage": _current_grid_solar_outage if is_active else false,
		"water_makeup_outage": _current_water_makeup_outage if is_active else false,
		"heatwave_temp_bonus_c": _current_heatwave_bonus_c if is_active else 0.0,
		"remaining_h": remaining,
		"solar_factor": regime_solar_factor(),
		"wind_kph": wind_kph(),
		"rainfall_mm_h": rainfall_mm_h(),
		"dust_alert": is_dust_alert(),
		"delivery_delayed": is_delivery_delayed(),
		"radiation_msv_h": radiation_msv_h(),
	}


func to_save_dict() -> Dictionary:
	return {
		"regime": regime,
		"active_sequence_id": active_sequence_id,
		"sequence_instance_id": sequence_instance_id,
		"sequence_start_h": sequence_start_h,
		"sequence_elapsed_h": sequence_elapsed_h,
		"sequence_duration_h": sequence_duration_h,
	}


func from_save_dict(d: Dictionary) -> bool:
	if not (d is Dictionary):
		return false
	var reg := str(d.get("regime", ""))
	if not VALID_REGIMES.has(reg):
		return false

	var seq_id := str(d.get("active_sequence_id", "")).strip_edges()
	if seq_id == "clear":
		seq_id = ""
	if not seq_id.is_empty() and not _sequences.has(seq_id):
		return false

	# Added in Milestone 19; pre-M19 saves omit sequence_instance_id and default to 0.
	var inst_id := 0
	if d.has("sequence_instance_id"):
		var iv: Variant = d["sequence_instance_id"]
		var ivt := typeof(iv)
		if ivt != TYPE_INT and ivt != TYPE_FLOAT:
			return false
		var ifv := float(iv)
		if not is_finite(ifv) or ifv < 0.0 or ifv > 1e12 or absf(ifv - round(ifv)) > 1e-4:
			return false
		inst_id = int(round(ifv))

	var start_v: Variant = d.get("sequence_start_h", 0.0)
	var elapsed_v: Variant = d.get("sequence_elapsed_h", 0.0)
	var dur_v: Variant = d.get("sequence_duration_h", 0.0)
	for v in [start_v, elapsed_v, dur_v]:
		var vt := typeof(v)
		if vt != TYPE_INT and vt != TYPE_FLOAT:
			return false
		var fv := float(v)
		if is_nan(fv) or is_inf(fv) or fv < 0.0:
			return false

	var start_h := float(start_v)
	var elapsed_h := float(elapsed_v)
	var dur_h := float(dur_v)

	if seq_id.is_empty():
		clear_sequence()
		sequence_instance_id = inst_id
		set_regime(reg)
		return true

	if dur_h <= 0.0:
		if d.has("sequence_duration_h"):
			return false
		dur_h = float((_sequences[seq_id] as Dictionary).get("duration_h", 72.0))

	active_sequence_id = seq_id
	sequence_instance_id = inst_id
	sequence_start_h = start_h
	sequence_elapsed_h = elapsed_h
	sequence_duration_h = dur_h
	step_sequence(start_h + elapsed_h)
	return true
