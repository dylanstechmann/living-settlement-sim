class_name WeatherEngine
extends RefCounted

const VALID_REGIMES := ["clear", "cloudy", "convective_storm", "hurricane_squall"]
const CATALOG_PATH := "res://data/catalog.json"

var regime: String = "clear"
var _squall_solar_mult: float = 0.25

var active_sequence_id: String = ""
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
						_sequences[sid] = entry.duplicate(true)


func set_regime(r: String) -> void:
	if VALID_REGIMES.has(r):
		regime = r


func regime_solar_factor() -> float:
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
	var day_idx := clampi(int(floor(maxf(0.0, elapsed_h) / 24.0)), 0, day_arr.size() - 1)
	if day_arr[day_idx] is Dictionary:
		return day_arr[day_idx] as Dictionary
	return {}


func ambient_temp_c(hour_of_day: float) -> float:
	var h := 12.0
	if not is_nan(hour_of_day) and not is_inf(hour_of_day):
		h = fposmod(hour_of_day, 24.0)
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
	match regime:
		"convective_storm":
			return 0.65
		"hurricane_squall":
			return 1.0
		_:
			return 0.0


func is_delivery_delayed() -> bool:
	return regime == "convective_storm" or regime == "hurricane_squall"


func start_sequence(seq_id: String, now_h: float) -> bool:
	if not _sequences.has(seq_id):
		return false
	if is_nan(now_h) or is_inf(now_h) or now_h < 0.0:
		return false
	var seq: Dictionary = _sequences[seq_id]
	var dur := float(seq.get("duration_h", 72.0))
	if is_nan(dur) or is_inf(dur) or dur <= 0.0:
		return false
	active_sequence_id = seq_id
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

	var grid_outage := false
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
	}


func to_save_dict() -> Dictionary:
	return {
		"regime": regime,
		"active_sequence_id": active_sequence_id,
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

	var seq_id := str(d.get("active_sequence_id", ""))
	if not seq_id.is_empty() and not _sequences.has(seq_id):
		return false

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
		set_regime(reg)
		return true

	if dur_h <= 0.0:
		if d.has("sequence_duration_h"):
			return false
		dur_h = float((_sequences[seq_id] as Dictionary).get("duration_h", 72.0))

	active_sequence_id = seq_id
	sequence_start_h = start_h
	sequence_elapsed_h = elapsed_h
	sequence_duration_h = dur_h
	step_sequence(start_h + elapsed_h)
	return true
