class_name WeatherEngine
extends RefCounted

const VALID_REGIMES := ["clear", "cloudy", "convective_storm", "hurricane_squall"]
const CATALOG_PATH := "res://data/catalog.json"

var regime: String = "clear"
var _squall_solar_mult: float = 0.25


func _init() -> void:
	_load_anchors()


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
	return base + offset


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
