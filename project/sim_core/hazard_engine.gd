class_name HazardEngine
extends RefCounted

var active_hazards: Dictionary = {}


func raise_hazard(id: String, severity: String, zone: String, message: String, now_h: float) -> void:
	if id.is_empty():
		return
	var sev := "red" if severity == "red" else "amber"
	var ts := 0.0 if (is_nan(now_h) or is_inf(now_h)) else maxf(0.0, now_h)
	active_hazards[id] = {
		"id": id,
		"severity": sev,
		"zone": zone,
		"message": message,
		"timestamp_h": ts,
	}


func clear_hazard(id: String) -> void:
	active_hazards.erase(id)


func clear_all() -> void:
	active_hazards.clear()


func has_hazard(id: String) -> bool:
	return active_hazards.has(id)


func has_severity(severity: String) -> bool:
	for entry in active_hazards.values():
		if str(entry.get("severity", "")) == severity:
			return true
	return false


func list_active() -> Array:
	var result: Array = []
	for key in active_hazards.keys():
		result.append(active_hazards[key])
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var sa := 0 if str(a.get("severity", "")) == "red" else 1
		var sb := 0 if str(b.get("severity", "")) == "red" else 1
		if sa != sb:
			return sa < sb
		var ta := float(a.get("timestamp_h", 0.0))
		var tb := float(b.get("timestamp_h", 0.0))
		if not is_equal_approx(ta, tb):
			return ta < tb
		return str(a.get("id", "")) < str(b.get("id", ""))
	)
	return result
