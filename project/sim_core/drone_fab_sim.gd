class_name DroneFabSim
extends RefCounted

const CATALOG_PATH := "res://data/catalog.json"

var printer_count: int = 2
var active_job: Dictionary = {}
var job_queue: Array[Dictionary] = []
var completed_parts: Array = []
var pla_spool_g: float = 1000.0
var petg_spool_g: float = 1000.0
var spc_pass_count: int = 0
var spc_reject_count: int = 0
var maintenance_needed: bool = false

var wear_hours: float = 0.0
var weekly_fab_hours_used: float = 0.0
var weekly_fab_hours_cap: float = 80.652354

var _printer_power_kw: float = 0.35
var _part_specs: Dictionary = {
	"tag_enclosure": {"material": "pla", "mass_g": 13.33, "print_s": 4793.0},
	"thrust_stand": {"material": "petg", "mass_g": 36.16, "print_s": 10564.0},
	"flex_test_bars": {"material": "pla", "mass_g": 7.47, "print_s": 2685.0},
	"fit_gauge": {"material": "pla", "mass_g": 4.68, "print_s": 1685.0},
}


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

	if anchors.has("drone_tag_enclosure_pla_g"):
		_part_specs["tag_enclosure"]["mass_g"] = maxf(0.1, float(anchors["drone_tag_enclosure_pla_g"]))
	if anchors.has("drone_tag_enclosure_print_s"):
		_part_specs["tag_enclosure"]["print_s"] = maxf(1.0, float(anchors["drone_tag_enclosure_print_s"]))
	if anchors.has("drone_thrust_stand_petg_g"):
		_part_specs["thrust_stand"]["mass_g"] = maxf(0.1, float(anchors["drone_thrust_stand_petg_g"]))
	if anchors.has("drone_thrust_stand_print_s"):
		_part_specs["thrust_stand"]["print_s"] = maxf(1.0, float(anchors["drone_thrust_stand_print_s"]))
	if anchors.has("drone_flex_test_bars_pla_g"):
		_part_specs["flex_test_bars"]["mass_g"] = maxf(0.1, float(anchors["drone_flex_test_bars_pla_g"]))
	if anchors.has("drone_fit_gauge_pla_g"):
		_part_specs["fit_gauge"]["mass_g"] = maxf(0.1, float(anchors["drone_fit_gauge_pla_g"]))
	if anchors.has("oce_fab_hours_per_week"):
		weekly_fab_hours_cap = maxf(1.0, float(anchors["oce_fab_hours_per_week"]))

	for item in cat.get("buildables", []):
		if str(item.get("id", "")) == "drone_printer_r2":
			var p_kw := float(item.get("power_kw", 0.35))
			if not is_nan(p_kw) and not is_inf(p_kw) and p_kw > 0.0:
				_printer_power_kw = p_kw
			break
	for item in cat.get("consumables", []):
		var cid := str(item.get("id", ""))
		if cid == "filament_pla_spools":
			var pack_g := float(item.get("pack_units", 1000.0))
			if pack_g > 0.0:
				pla_spool_g = pack_g
		elif cid == "filament_petg_spools":
			var pack_g := float(item.get("pack_units", 1000.0))
			if pack_g > 0.0:
				petg_spool_g = pack_g


func _sanitize_nonneg(v: Variant, fallback: float = 0.0) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return maxf(0.0, f)


func _normalize_part_id(part_id: String) -> String:
	var key := part_id.strip_edges().to_lower()
	if key.begins_with("drone_"):
		key = key.substr("drone_".length())
	return key


func _raise(hazards: HazardEngine, id: String, severity: String, message: String, now_h: float) -> void:
	if hazards != null:
		hazards.raise_hazard(id, severity, "drone_lab", message, now_h)


func _clear(hazards: HazardEngine, id: String) -> void:
	if hazards != null:
		hazards.clear_hazard(id)


func get_part_catalog() -> Dictionary:
	return _part_specs.duplicate(true)


func compute_electrical_load_kw() -> float:
	var printers := maxi(0, printer_count)
	if printers == 0:
		return 0.0
	if active_job.is_empty():
		return 0.02 * float(printers)
	return _printer_power_kw + 0.02 * float(maxi(0, printers - 1))


func queue_part(part_id: String) -> bool:
	if maxi(0, printer_count) <= 0:
		return false
	var canonical := _normalize_part_id(part_id)
	if not _part_specs.has(canonical):
		return false
	var spec: Dictionary = _part_specs[canonical]
	var job := {
		"part_id": canonical,
		"progress_pct": 0.0,
		"material": str(spec["material"]),
		"mass_g": float(spec["mass_g"]),
		"print_s": float(spec["print_s"]),
		"elapsed_s": 0.0,
		"consumed_g": 0.0,
		"had_brownout": false,
	}
	if active_job.is_empty():
		active_job = job
	else:
		job_queue.append(job)
	return true


func perform_maintenance(hazards: HazardEngine = null) -> void:
	wear_hours = 0.0
	maintenance_needed = false
	_clear(hazards, "drone_printer_maintenance")


func step_hours(
	dt_h: float,
	power_available_frac: float,
	robot_tending_boost: float,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	printer_count = maxi(0, printer_count)
	pla_spool_g = _sanitize_nonneg(pla_spool_g, 0.0)
	petg_spool_g = _sanitize_nonneg(petg_spool_g, 0.0)
	wear_hours = _sanitize_nonneg(wear_hours, 0.0)
	weekly_fab_hours_used = _sanitize_nonneg(weekly_fab_hours_used, 0.0)

	var safe_now_h := _sanitize_nonneg(now_h, 0.0)
	var p_frac := clampf(_sanitize_nonneg(power_available_frac, 1.0), 0.0, 1.0)
	var tend_boost := clampf(_sanitize_nonneg(robot_tending_boost, 0.0), 0.0, 2.0)

	if active_job.is_empty() and not job_queue.is_empty():
		active_job = job_queue.pop_front()

	var filament_used_g := 0.0
	var parts_completed_this_step: Array[String] = []

	if not (is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0) and printer_count > 0 and p_frac > 0.05:
		var remaining_dt_h := dt_h
		var maint_mult := 0.75 if maintenance_needed else 1.0
		var speed_mult := p_frac * (1.0 + tend_boost) * maint_mult

		while remaining_dt_h > 1e-7 and not active_job.is_empty():
			if p_frac < 0.70:
				active_job["had_brownout"] = true

			var mat := str(active_job.get("material", "pla"))
			var avail_g := pla_spool_g if mat == "pla" else petg_spool_g
			var mass_g := float(active_job.get("mass_g", 10.0))
			var print_s := maxf(1.0, float(active_job.get("print_s", 3600.0)))
			var elapsed_s := float(active_job.get("elapsed_s", 0.0))
			var consumed_g := float(active_job.get("consumed_g", 0.0))

			if avail_g <= 1e-6 and consumed_g < mass_g - 1e-6:
				_raise(
					hazards,
					"drone_filament_empty",
					"red",
					"Drone Fab %s filament spool empty; print paused" % mat.to_upper(),
					safe_now_h
				)
				break

			var rem_s := maxf(0.0, print_s - elapsed_s)
			var rem_g := maxf(0.0, mass_g - consumed_g)
			var step_s := remaining_dt_h * 3600.0 * speed_mult
			var max_s_from_filament := (avail_g / maxf(1e-6, mass_g)) * print_s if rem_g > 0.0 else rem_s
			var advance_s := minf(step_s, minf(rem_s, max_s_from_filament))

			if advance_s <= 1e-7:
				if avail_g <= 1e-6:
					_raise(
						hazards,
						"drone_filament_empty",
						"red",
						"Drone Fab %s filament spool empty; print paused" % mat.to_upper(),
						safe_now_h
					)
				break

			var new_elapsed_s := elapsed_s + advance_s
			var target_consumed_g := minf(mass_g, mass_g * (new_elapsed_s / print_s))
			var delta_g := clampf(target_consumed_g - consumed_g, 0.0, avail_g)

			if mat == "pla":
				pla_spool_g = maxf(0.0, pla_spool_g - delta_g)
			else:
				petg_spool_g = maxf(0.0, petg_spool_g - delta_g)

			filament_used_g += delta_g
			consumed_g += delta_g
			elapsed_s = new_elapsed_s

			active_job["elapsed_s"] = elapsed_s
			active_job["consumed_g"] = consumed_g
			active_job["progress_pct"] = clampf((elapsed_s / print_s) * 100.0, 0.0, 100.0)

			var dt_consumed_h := advance_s / (3600.0 * maxf(1e-6, speed_mult))
			remaining_dt_h = maxf(0.0, remaining_dt_h - dt_consumed_h)
			wear_hours += advance_s / 3600.0
			weekly_fab_hours_used += advance_s / 3600.0

			if elapsed_s >= print_s - 1e-3:
				# Ensure exact catalog mass deduction at completion if spool permitted
				var leftover_g := maxf(0.0, mass_g - consumed_g)
				if leftover_g > 0.0:
					var cur_spool := pla_spool_g if mat == "pla" else petg_spool_g
					var settle_g := minf(leftover_g, cur_spool)
					if mat == "pla":
						pla_spool_g = maxf(0.0, pla_spool_g - settle_g)
					else:
						petg_spool_g = maxf(0.0, petg_spool_g - settle_g)
					filament_used_g += settle_g
					consumed_g += settle_g

				var passed := (not maintenance_needed) and (not bool(active_job.get("had_brownout", false)))
				if passed:
					spc_pass_count += 1
					_clear(hazards, "drone_spc_reject")
				else:
					spc_reject_count += 1
					_raise(
						hazards,
						"drone_spc_reject",
						"amber",
						"SPC tolerance reject on %s (brownout/maintenance)" % str(active_job.get("part_id", "")),
						safe_now_h
					)

				var pid := str(active_job.get("part_id", ""))
				completed_parts.append({
					"part_id": pid,
					"material": mat,
					"mass_g": mass_g,
					"spc_passed": passed,
					"completed_at_h": safe_now_h,
				})
				parts_completed_this_step.append(pid)
				active_job = job_queue.pop_front() if not job_queue.is_empty() else {}

	# Check filament low/empty and maintenance hazards
	if pla_spool_g <= 1e-6 or petg_spool_g <= 1e-6:
		if not active_job.is_empty():
			var active_mat := str(active_job.get("material", "pla"))
			var active_spool := pla_spool_g if active_mat == "pla" else petg_spool_g
			if active_spool <= 1e-6:
				_raise(
					hazards,
					"drone_filament_empty",
					"red",
					"Drone Fab %s filament spool empty; print paused" % active_mat.to_upper(),
					safe_now_h
				)
			else:
				_clear(hazards, "drone_filament_empty")
		else:
			_clear(hazards, "drone_filament_empty")
	else:
		_clear(hazards, "drone_filament_empty")

	if pla_spool_g < 150.0 or petg_spool_g < 150.0:
		_raise(
			hazards,
			"drone_filament_low",
			"amber",
			"Filament spool reserve low (PLA %.0fg, PETG %.0fg)" % [pla_spool_g, petg_spool_g],
			safe_now_h
		)
	else:
		_clear(hazards, "drone_filament_low")

	if wear_hours >= 40.0:
		maintenance_needed = true
	if maintenance_needed:
		_raise(
			hazards,
			"drone_printer_maintenance",
			"amber",
			"3D printer nozzle/bed calibration maintenance needed",
			safe_now_h
		)
	else:
		_clear(hazards, "drone_printer_maintenance")

	return {
		"electrical_kw": compute_electrical_load_kw(),
		"filament_used_g": filament_used_g,
		"completed_parts": parts_completed_this_step,
		"active_part_id": str(active_job.get("part_id", "")),
		"progress_pct": float(active_job.get("progress_pct", 0.0)),
		"spc_pass_count": spc_pass_count,
		"spc_reject_count": spc_reject_count,
	}


func get_status_summary() -> String:
	var maint_tag := " [MAINT]" if maintenance_needed else ""
	if not active_job.is_empty():
		var pid := str(active_job.get("part_id", ""))
		var mat := str(active_job.get("material", "pla")).to_upper()
		var pct := float(active_job.get("progress_pct", 0.0))
		return "Printing %s (%s, %.1f%%) | PLA %.0fg, PETG %.0fg | SPC %d pass / %d reject%s" % [
			pid,
			mat,
			pct,
			pla_spool_g,
			petg_spool_g,
			spc_pass_count,
			spc_reject_count,
			maint_tag,
		]
	return "Idle (%d printers) | PLA %.0fg, PETG %.0fg | SPC %d pass / %d reject%s" % [
		printer_count,
		pla_spool_g,
		petg_spool_g,
		spc_pass_count,
		spc_reject_count,
		maint_tag,
	]
