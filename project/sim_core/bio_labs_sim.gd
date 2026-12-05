class_name BioLabsSim
extends RefCounted

const CATALOG_PATH := "res://data/catalog.json"

const DEFAULT_REGEN_ADAPTERS := [
	"cellgemma",
	"arc-state-st",
	"arc-state-se",
	"arc-stack",
	"tahoe-x1",
	"luna",
	"c2s-scale",
	"bionemo-nim",
	"fold-japanfold",
	"omtx",
]

const DEFAULT_DIAPER_CONCEPTS := {
	"M01_gantry": {"nominal_force_n": 18.0, "nominal_dryer_temp_c": 38.0, "power_kw": 0.55},
	"M02_changepod": {"nominal_force_n": 14.0, "nominal_dryer_temp_c": 37.0, "power_kw": 0.62},
	"M03_robonanny": {"nominal_force_n": 16.0, "nominal_dryer_temp_c": 38.0, "power_kw": 0.72},
	"M09_neopod": {"nominal_force_n": 12.0, "nominal_dryer_temp_c": 36.5, "power_kw": 0.48},
}

const BIOPRINT_CONSTRUCT_RP := 12.0
const BIOPRINT_CONSTRUCT_ANTHRO_SKIN := "anthro_vascular_skin"
const REGEN_ASSAY_RP := 15.0
const REGEN_REAGENT_COST_PER_ASSAY := 0.25
const DIAPER_CYCLE_RP := 4.0

# Public sub-bench state dictionaries
var bioprinting: Dictionary = {}
var regen: Dictionary = {}
var womb: Dictionary = {}
var diaper: Dictionary = {}

# Catalog & anchor metadata
var _bench_power_kw: Dictionary = {
	"bioprinting_bench": 0.85,
	"regen_incubator_bench": 0.65,
	"artificial_womb_bench": 1.2,
	"diaper_machine_m01_gantry": 0.55,
}
var _regen_adapters: Dictionary = {}
var _diaper_concepts: Dictionary = {}
var _womb_mean_service_fraction: float = 0.973843
var _womb_min_service_fraction: float = 0.75
var _womb_max_shortfall_ratio: float = 0.25


func _init() -> void:
	_reset_defaults()
	_load_catalog()


func _reset_defaults() -> void:
	bioprinting = {
		"active_batch": "",
		"progress_pct": 0.0,
		"nozzle_pressure_kpa": 65.0,
		"printhead_temp_c": 37.0,
		"uv_crosslink_mw_cm2": 18.0,
		"sterile_hood_on": true,
		"sterility_pct": 100.0,
		"cell_viability_pct": 94.0,
		"completed_constructs": 0,
		"failed_constructs": 0,
	}
	regen = {
		"selected_adapter": "cellgemma",
		"incubator_temp_c": 37.0,
		"incubator_co2_pct": 5.0,
		"media_freshness_pct": 100.0,
		"assay_active": false,
		"assay_progress_pct": 0.0,
		"completed_assays": 0,
		"contaminated": false,
	}
	womb = {
		"redundancy_enabled": true,
		"failover_threshold_v": 0.85,
		"hysteresis_band": 0.05,
		"perfusate_temp_c": 37.0,
		"service_fraction": 1.0,
		"fault_latched": false,
	}
	diaper = {
		"selected_concept": "M01_gantry",
		"actuator_force_n": 18.0,
		"dryer_temp_c": 38.0,
		"sensors_calibrated": true,
		"cartridge_supplies": 24,
		"cycles_passed": 0,
		"cycles_faulted": 0,
		"jammed": false,
	}


func _load_catalog() -> void:
	for aid in DEFAULT_REGEN_ADAPTERS:
		_regen_adapters[aid] = {"id": aid}
	for cid in DEFAULT_DIAPER_CONCEPTS.keys():
		_diaper_concepts[cid] = (DEFAULT_DIAPER_CONCEPTS[cid] as Dictionary).duplicate(true)

	if not FileAccess.file_exists(CATALOG_PATH):
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var cat: Dictionary = parsed

	var anchors: Variant = cat.get("verified_anchors", {})
	if anchors is Dictionary:
		var a_dict: Dictionary = anchors
		if a_dict.has("womb_mean_service_fraction"):
			_womb_mean_service_fraction = clampf(_sanitize_nonneg(a_dict["womb_mean_service_fraction"], 0.973843), 0.1, 1.0)
		if a_dict.has("womb_min_service_fraction"):
			_womb_min_service_fraction = clampf(_sanitize_nonneg(a_dict["womb_min_service_fraction"], 0.75), 0.1, 1.0)
		if a_dict.has("womb_max_shortfall_ratio"):
			_womb_max_shortfall_ratio = clampf(_sanitize_nonneg(a_dict["womb_max_shortfall_ratio"], 0.25), 0.0, 1.0)

	var benches: Variant = cat.get("lab_benches", [])
	if benches is Array:
		for item in benches:
			if item is Dictionary:
				var bid := str(item.get("id", ""))
				var p_kw := _sanitize_nonneg(item.get("power_kw", -1.0), -1.0)
				if not bid.is_empty() and p_kw >= 0.0:
					_bench_power_kw[bid] = p_kw

	var adapters: Variant = cat.get("regen_adapters", [])
	if adapters is Array and not (adapters as Array).is_empty():
		_regen_adapters.clear()
		for entry in adapters:
			if entry is Dictionary:
				var aid := str(entry.get("id", ""))
				if not aid.is_empty():
					_regen_adapters[aid] = (entry as Dictionary).duplicate(true)

	var concepts: Variant = cat.get("diaper_machine_concepts", [])
	if concepts is Array and not (concepts as Array).is_empty():
		_diaper_concepts.clear()
		for entry in concepts:
			if entry is Dictionary:
				var cid := str(entry.get("id", ""))
				if not cid.is_empty():
					_diaper_concepts[cid] = (entry as Dictionary).duplicate(true)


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


func _raise(hazards: HazardEngine, id: String, severity: String, zone: String, message: String, now_h: float) -> void:
	if hazards != null:
		hazards.raise_hazard(id, severity, zone, message, now_h)


func _clear(hazards: HazardEngine, id: String) -> void:
	if hazards != null:
		hazards.clear_hazard(id)


func get_regen_adapter_ids() -> Array[String]:
	var ids: Array[String] = []
	for k in _regen_adapters.keys():
		ids.append(str(k))
	ids.sort()
	return ids


func get_diaper_concept_ids() -> Array[String]:
	var ids: Array[String] = []
	for k in _diaper_concepts.keys():
		ids.append(str(k))
	ids.sort()
	return ids


# ==============================================================================
# 1. Bioprinting Workbench (Review Focus #2: unclamped player controls)
# ==============================================================================

func set_bioprint_controls(
	pressure_kpa: float,
	temp_c: float,
	uv_mw: float,
	sterile_hood_on: bool
) -> void:
	bioprinting["nozzle_pressure_kpa"] = _sanitize_nonneg(pressure_kpa, float(bioprinting["nozzle_pressure_kpa"]))
	bioprinting["printhead_temp_c"] = _sanitize_finite(temp_c, float(bioprinting["printhead_temp_c"]))
	bioprinting["uv_crosslink_mw_cm2"] = _sanitize_nonneg(uv_mw, float(bioprinting["uv_crosslink_mw_cm2"]))
	bioprinting["sterile_hood_on"] = sterile_hood_on


func start_bioprint_batch(construct_id: String) -> Dictionary:
	var cid := construct_id.strip_edges()
	if cid.is_empty():
		return {"ok": false, "reason": "empty_construct_id", "construct_id": ""}
	if not str(bioprinting.get("active_batch", "")).is_empty():
		return {
			"ok": false,
			"reason": "batch_already_active",
			"construct_id": str(bioprinting["active_batch"]),
		}
	bioprinting["active_batch"] = cid
	bioprinting["progress_pct"] = 0.0
	return {"ok": true, "reason": "", "construct_id": cid}


func sterilize_bioprinter(hazards: HazardEngine = null) -> void:
	bioprinting["sterile_hood_on"] = true
	bioprinting["sterility_pct"] = 100.0
	if _is_bioprint_env_nominal():
		bioprinting["cell_viability_pct"] = maxf(float(bioprinting["cell_viability_pct"]), 85.0)
		_clear(hazards, "bioprint_viability_collapse")
	_clear(hazards, "bioprint_sterility_breach")


func _is_bioprint_env_nominal() -> bool:
	var p := float(bioprinting["nozzle_pressure_kpa"])
	var t := float(bioprinting["printhead_temp_c"])
	var uv := float(bioprinting["uv_crosslink_mw_cm2"])
	return p >= 25.0 and p <= 130.0 and t >= 30.0 and t <= 42.0 and uv >= 5.0 and uv <= 45.0


# ==============================================================================
# 2. Regenerative Medicine / Virtual-Cell Bench
# ==============================================================================

func set_regen_controls(adapter_id: String, temp_c: float, co2_pct: float) -> void:
	var aid := adapter_id.strip_edges()
	if not aid.is_empty() and _regen_adapters.has(aid):
		regen["selected_adapter"] = aid
	regen["incubator_temp_c"] = _sanitize_finite(temp_c, float(regen["incubator_temp_c"]))
	regen["incubator_co2_pct"] = _sanitize_nonneg(co2_pct, float(regen["incubator_co2_pct"]))


func start_regen_assay(econ: ResearchEconomySim) -> Dictionary:
	if bool(regen.get("contaminated", false)):
		return {"ok": false, "reason": "culture_contaminated", "adapter_id": str(regen["selected_adapter"])}
	if bool(regen.get("assay_active", false)):
		return {"ok": false, "reason": "assay_already_running", "adapter_id": str(regen["selected_adapter"])}

	if econ != null:
		var avail := _sanitize_nonneg(econ.consumable_stocks.get("reagents_kits", 0.0), 0.0)
		if avail < REGEN_REAGENT_COST_PER_ASSAY:
			return {
				"ok": false,
				"reason": "insufficient_reagents",
				"required_reagents": REGEN_REAGENT_COST_PER_ASSAY,
				"available_reagents": avail,
			}
		econ.consumable_stocks["reagents_kits"] = maxf(0.0, avail - REGEN_REAGENT_COST_PER_ASSAY)

	regen["assay_active"] = true
	regen["assay_progress_pct"] = 0.0
	return {
		"ok": true,
		"reason": "",
		"adapter_id": str(regen["selected_adapter"]),
		"reagents_used": REGEN_REAGENT_COST_PER_ASSAY if econ != null else 0.0,
	}


func refresh_culture_media(hazards: HazardEngine = null) -> void:
	regen["media_freshness_pct"] = 100.0
	regen["contaminated"] = false
	_clear(hazards, "regen_culture_contaminated")
	_clear(hazards, "regen_media_stale")


# ==============================================================================
# 3. Synthetic Artificial Womb Failover & Hysteresis Bench (non-clinical)
# ==============================================================================

func set_womb_controls(
	redundancy_on: bool,
	threshold_v: float,
	hysteresis: float,
	perfusate_temp_c: float
) -> void:
	womb["redundancy_enabled"] = redundancy_on
	womb["failover_threshold_v"] = _sanitize_nonneg(threshold_v, float(womb["failover_threshold_v"]))
	womb["hysteresis_band"] = _sanitize_nonneg(hysteresis, float(womb["hysteresis_band"]))
	womb["perfusate_temp_c"] = _sanitize_finite(perfusate_temp_c, float(womb["perfusate_temp_c"]))


func reset_womb_latch(hazards: HazardEngine = null) -> void:
	womb["fault_latched"] = false
	womb["service_fraction"] = maxf(float(womb["service_fraction"]), _womb_min_service_fraction)
	_clear(hazards, "womb_bus_failover_fault")


# ==============================================================================
# 4. Diaper-Changing Machine Prototype Bench (M01-M09 open-reference concepts)
# ==============================================================================

func set_diaper_controls(
	concept_id: String,
	force_n: float,
	dryer_temp_c: float,
	sensors_calibrated: bool
) -> void:
	var cid := concept_id.strip_edges()
	if not cid.is_empty() and _diaper_concepts.has(cid):
		diaper["selected_concept"] = cid
	diaper["actuator_force_n"] = _sanitize_nonneg(force_n, float(diaper["actuator_force_n"]))
	diaper["dryer_temp_c"] = _sanitize_finite(dryer_temp_c, float(diaper["dryer_temp_c"]))
	diaper["sensors_calibrated"] = sensors_calibrated


func run_diaper_test_cycle(hazards: HazardEngine, now_h: float) -> Dictionary:
	var safe_now_h := _sanitize_nonneg(now_h, 0.0)
	if bool(diaper.get("jammed", false)):
		return {
			"ok": false,
			"passed": false,
			"jammed": true,
			"concept_id": str(diaper["selected_concept"]),
			"research_points_gained": 0.0,
			"reason": "bench_jammed",
		}
	var supplies := int(diaper.get("cartridge_supplies", 0))
	if supplies <= 0:
		return {
			"ok": false,
			"passed": false,
			"jammed": false,
			"concept_id": str(diaper["selected_concept"]),
			"research_points_gained": 0.0,
			"reason": "out_of_cartridges",
		}

	diaper["cartridge_supplies"] = supplies - 1
	var force_n := _sanitize_nonneg(diaper["actuator_force_n"], 18.0)
	var dryer_c := _sanitize_finite(diaper["dryer_temp_c"], 38.0)
	var calibrated := bool(diaper["sensors_calibrated"])
	var concept_id := str(diaper["selected_concept"])

	var pinch_fault := force_n > 50.0 or (not calibrated and force_n > 30.0)
	var thermal_fault := dryer_c > 55.0 or dryer_c < 15.0
	var sensor_fault := not calibrated

	if pinch_fault or thermal_fault or sensor_fault:
		diaper["cycles_faulted"] = int(diaper["cycles_faulted"]) + 1
		diaper["jammed"] = true
		if pinch_fault:
			_raise(
				hazards,
				"diaper_pinch_force_hazard",
				"red",
				"bio_wing",
				"Diaper prototype %s pinch-force fault: %.1f N (calibrated=%s)" % [
					concept_id,
					force_n,
					str(calibrated),
				],
				safe_now_h
			)
		elif thermal_fault:
			_raise(
				hazards,
				"diaper_dryer_overheat",
				"red",
				"bio_wing",
				"Diaper prototype %s dryer temp out of envelope: %.1f C" % [concept_id, dryer_c],
				safe_now_h
			)
		else:
			_raise(
				hazards,
				"diaper_pinch_force_hazard",
				"red",
				"bio_wing",
				"Diaper prototype %s uncalibrated sensor stall" % concept_id,
				safe_now_h
			)
		return {
			"ok": true,
			"passed": false,
			"jammed": true,
			"concept_id": concept_id,
			"force_n": force_n,
			"dryer_temp_c": dryer_c,
			"research_points_gained": 0.0,
			"reason": "pinch_or_sensor_fault",
		}

	diaper["cycles_passed"] = int(diaper["cycles_passed"]) + 1
	_clear(hazards, "diaper_pinch_force_hazard")
	_clear(hazards, "diaper_dryer_overheat")
	return {
		"ok": true,
		"passed": true,
		"jammed": false,
		"concept_id": concept_id,
		"force_n": force_n,
		"dryer_temp_c": dryer_c,
		"research_points_gained": DIAPER_CYCLE_RP,
		"reason": "",
	}


func clear_diaper_jam(hazards: HazardEngine = null) -> void:
	diaper["jammed"] = false
	_clear(hazards, "diaper_pinch_force_hazard")
	_clear(hazards, "diaper_dryer_overheat")


func restock_diaper_cartridges(count: int = 24) -> void:
	diaper["cartridge_supplies"] = maxi(0, int(diaper["cartridge_supplies"]) + maxi(0, count))


# ==============================================================================
# Aggregate Electrical, Water, Stepping, Status & Atomic Save/Load
# ==============================================================================

func compute_electrical_load_kw() -> float:
	var bio_base := float(_bench_power_kw.get("bioprinting_bench", 0.85))
	var regen_base := float(_bench_power_kw.get("regen_incubator_bench", 0.65))
	var womb_base := float(_bench_power_kw.get("artificial_womb_bench", 1.2))
	var diaper_cid := str(diaper.get("selected_concept", "M01_gantry"))
	var diaper_base := float((_diaper_concepts.get(diaper_cid, {}) as Dictionary).get("power_kw", 0.55))

	var bio_kw := bio_base if not str(bioprinting.get("active_batch", "")).is_empty() else 0.14
	if bool(bioprinting.get("sterile_hood_on", true)):
		bio_kw += 0.10
	var uv := _sanitize_nonneg(bioprinting.get("uv_crosslink_mw_cm2", 18.0), 18.0)
	bio_kw += minf(1.5, uv * 0.002)

	var regen_kw := regen_base * (1.0 if bool(regen.get("assay_active", false)) else 0.28)
	var r_temp := _sanitize_finite(regen.get("incubator_temp_c", 37.0), 37.0)
	regen_kw += absf(r_temp - 22.0) * 0.008

	var womb_standby := 0.35 if bool(womb.get("redundancy_enabled", true)) else 0.25
	var womb_kw := womb_base * womb_standby
	if bool(womb.get("fault_latched", false)):
		womb_kw *= 0.35

	var diaper_kw := diaper_base * 0.10

	return maxf(0.0, bio_kw + regen_kw + womb_kw + diaper_kw)


func compute_water_demand_l(dt_h: float) -> float:
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return 0.0
	var rate_l_per_h := 0.25 # Womb perfusate & incubator humidification baseline
	if not str(bioprinting.get("active_batch", "")).is_empty():
		rate_l_per_h += 0.35
	if bool(regen.get("assay_active", false)):
		rate_l_per_h += 0.20
	return rate_l_per_h * dt_h


func step_hours(
	dt_h: float,
	power_frac: float,
	water_frac: float,
	robot_bio_boost: float,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	var elec_kw := compute_electrical_load_kw()
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return {
			"electrical_kw": elec_kw,
			"water_demand_l": 0.0,
			"research_points_gained": 0.0,
			"constructs_delta": 0,
			"assays_delta": 0,
			"anthro_skin_completed": false,
			"anthro_skin_metrics": {},
		}

	var safe_dt := maxf(0.0, dt_h)
	var p_frac := clampf(_sanitize_nonneg(power_frac, 1.0), 0.0, 1.0)
	var w_frac := clampf(_sanitize_nonneg(water_frac, 1.0), 0.0, 1.0)
	var bio_boost := clampf(_sanitize_nonneg(robot_bio_boost, 0.0), 0.0, 2.0)
	var safe_now_h := _sanitize_nonneg(now_h, 0.0)

	var water_dem_l := compute_water_demand_l(safe_dt)
	var rp_gained := 0.0
	var constructs_delta := 0
	var assays_delta := 0

	# --- 1. Bioprinting Workbench step ---
	var bio_res := _step_bioprinting(safe_dt, p_frac, w_frac, bio_boost, hazards, safe_now_h)
	constructs_delta += int(bio_res["constructs_delta"])
	rp_gained += float(bio_res["rp_gained"])

	# --- 2. Regenerative Medicine Bench step ---
	var regen_res := _step_regen(safe_dt, p_frac, bio_boost, hazards, safe_now_h)
	assays_delta += int(regen_res["assays_delta"])
	rp_gained += float(regen_res["rp_gained"])

	# --- 3. Artificial Womb Failover & Hysteresis Bench step ---
	var womb_rp := _step_womb(safe_dt, p_frac, hazards, safe_now_h)
	rp_gained += womb_rp

	# --- 4. Diaper Machine Prototype hazard persistence check ---
	if bool(diaper.get("jammed", false)) and hazards != null:
		if not hazards.has_hazard("diaper_pinch_force_hazard") and not hazards.has_hazard("diaper_dryer_overheat"):
			_raise(
				hazards,
				"diaper_pinch_force_hazard",
				"red",
				"bio_wing",
				"Diaper prototype %s jammed and requires clearing" % str(diaper["selected_concept"]),
				safe_now_h
			)

	return {
		"electrical_kw": compute_electrical_load_kw(),
		"water_demand_l": water_dem_l,
		"research_points_gained": rp_gained,
		"constructs_delta": constructs_delta,
		"assays_delta": assays_delta,
		"anthro_skin_completed": bool(bio_res.get("anthro_skin_completed", false)),
		"anthro_skin_metrics": (bio_res.get("anthro_skin_metrics", {}) as Dictionary).duplicate(true),
	}


func _step_bioprinting(
	dt_h: float,
	p_frac: float,
	w_frac: float,
	bio_boost: float,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	var pressure := _sanitize_nonneg(bioprinting["nozzle_pressure_kpa"], 65.0)
	var temp_c := _sanitize_finite(bioprinting["printhead_temp_c"], 37.0)
	var uv_mw := _sanitize_nonneg(bioprinting["uv_crosslink_mw_cm2"], 18.0)
	var hood_on := bool(bioprinting["sterile_hood_on"])
	var sterility := clampf(_sanitize_nonneg(bioprinting["sterility_pct"], 100.0), 0.0, 100.0)
	var viability := clampf(_sanitize_nonneg(bioprinting["cell_viability_pct"], 94.0), 0.0, 100.0)

	if hood_on and p_frac >= 0.3:
		sterility = clampf(sterility + 8.0 * dt_h, 0.0, 100.0)
	else:
		sterility = clampf(sterility - 18.0 * dt_h, 0.0, 100.0)
	bioprinting["sterility_pct"] = sterility

	if sterility < 65.0:
		_raise(
			hazards,
			"bioprint_sterility_breach",
			"amber",
			"bioprinting_lab",
			"Bioprinter hood unsterile (%.0f%%); contamination risk" % sterility,
			now_h
		)
	else:
		_clear(hazards, "bioprint_sterility_breach")

	var viability_loss_per_h := 0.0
	if pressure > 140.0:
		viability_loss_per_h += (pressure - 140.0) * 0.25
	elif pressure < 20.0:
		viability_loss_per_h += (20.0 - pressure) * 0.8

	if temp_c > 42.0:
		viability_loss_per_h += (temp_c - 42.0) * 2.5
	elif temp_c < 25.0:
		viability_loss_per_h += (25.0 - temp_c) * 1.5

	if uv_mw > 50.0:
		viability_loss_per_h += (uv_mw - 50.0) * 0.4
	if sterility < 70.0:
		viability_loss_per_h += (70.0 - sterility) * 0.35
	if p_frac < 0.25 and not str(bioprinting["active_batch"]).is_empty():
		viability_loss_per_h += 12.0

	if viability_loss_per_h > 0.0:
		viability = clampf(viability - viability_loss_per_h * dt_h, 0.0, 100.0)
	else:
		viability = clampf(viability + 4.0 * dt_h * (0.5 + 0.5 * w_frac), 0.0, 96.0)
	bioprinting["cell_viability_pct"] = viability

	var constructs_delta := 0
	var rp_gained := 0.0
	var anthro_skin_completed := false
	var anthro_skin_metrics: Dictionary = {}
	var active_batch := str(bioprinting.get("active_batch", ""))

	if viability < 50.0:
		_raise(
			hazards,
			"bioprint_viability_collapse",
			"red",
			"bioprinting_lab",
			"Bioprint cell viability collapsed to %.1f%% (P=%.0fkPa, T=%.1fC, UV=%.0fmW)" % [
				viability,
				pressure,
				temp_c,
				uv_mw,
			],
			now_h
		)
		if not active_batch.is_empty():
			bioprinting["failed_constructs"] = int(bioprinting["failed_constructs"]) + 1
			bioprinting["active_batch"] = ""
			bioprinting["progress_pct"] = 0.0
	else:
		if viability >= 75.0 and sterility >= 50.0:
			_clear(hazards, "bioprint_viability_collapse")
		if not active_batch.is_empty() and p_frac > 0.2:
			var speed_pct_per_h := 25.0 * p_frac * (0.5 + 0.5 * w_frac) * (1.0 + bio_boost)
			var next_prog := float(bioprinting["progress_pct"]) + speed_pct_per_h * dt_h
			if next_prog >= 100.0:
				if active_batch == BIOPRINT_CONSTRUCT_ANTHRO_SKIN and (viability < 60.0 or sterility < 50.0):
					bioprinting["failed_constructs"] = int(bioprinting["failed_constructs"]) + 1
					bioprinting["active_batch"] = ""
					bioprinting["progress_pct"] = 0.0
					_raise(
						hazards,
						"bioprint_viability_collapse",
						"red",
						"bioprinting_lab",
						"Anthro vascular skin construct failed quality gate (viability=%.1f%%, sterility=%.1f%%)" % [
							viability,
							sterility,
						],
						now_h
					)
				else:
					bioprinting["completed_constructs"] = int(bioprinting["completed_constructs"]) + 1
					bioprinting["active_batch"] = ""
					bioprinting["progress_pct"] = 0.0
					constructs_delta = 1
					rp_gained = BIOPRINT_CONSTRUCT_RP
					if active_batch == BIOPRINT_CONSTRUCT_ANTHRO_SKIN:
						var media_fresh := clampf(_sanitize_nonneg(regen.get("media_freshness_pct", 100.0), 100.0), 0.0, 100.0)
						var vascular_perfusion := clampf(viability * 0.96 + (sterility - 80.0) * 0.15, 55.0, 99.0)
						var hair_density := clampf(95.0 + (media_fresh - 50.0) * 0.65, 50.0, 150.0)
						anthro_skin_completed = true
						anthro_skin_metrics = {
							"cell_viability_pct": viability,
							"vascular_perfusion_pct": vascular_perfusion,
							"hair_follicle_density_per_cm2": hair_density,
							"completed_at_h": now_h,
						}
			else:
				bioprinting["progress_pct"] = next_prog

	return {
		"constructs_delta": constructs_delta,
		"rp_gained": rp_gained,
		"anthro_skin_completed": anthro_skin_completed,
		"anthro_skin_metrics": anthro_skin_metrics,
	}


func _step_regen(
	dt_h: float,
	p_frac: float,
	bio_boost: float,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	var temp_c := _sanitize_finite(regen["incubator_temp_c"], 37.0)
	var co2_pct := _sanitize_nonneg(regen["incubator_co2_pct"], 5.0)
	var freshness := clampf(_sanitize_nonneg(regen["media_freshness_pct"], 100.0), 0.0, 100.0)

	var decay_rate := 1.2
	if absf(temp_c - 37.0) > 2.0:
		decay_rate += absf(temp_c - 37.0) * 1.5
	if absf(co2_pct - 5.0) > 1.5:
		decay_rate += absf(co2_pct - 5.0) * 1.5
	if p_frac < 0.3:
		decay_rate += 5.0

	freshness = clampf(freshness - decay_rate * dt_h, 0.0, 100.0)
	regen["media_freshness_pct"] = freshness

	var severe_contamination := (
		temp_c >= 44.0
		or temp_c <= 15.0
		or co2_pct >= 15.0
		or co2_pct <= 0.2
		or freshness <= 5.0
	)
	if severe_contamination:
		regen["contaminated"] = true

	var assays_delta := 0
	var rp_gained := 0.0

	if bool(regen.get("contaminated", false)):
		_raise(
			hazards,
			"regen_culture_contaminated",
			"red",
			"regen_lab",
			"Regen culture contaminated (T=%.1fC, CO2=%.1f%%, media=%.0f%%)" % [temp_c, co2_pct, freshness],
			now_h
		)
		if bool(regen.get("assay_active", false)):
			regen["assay_active"] = false
			regen["assay_progress_pct"] = 0.0
		_clear(hazards, "regen_media_stale")
	else:
		_clear(hazards, "regen_culture_contaminated")
		if freshness < 30.0:
			_raise(
				hazards,
				"regen_media_stale",
				"amber",
				"regen_lab",
				"Regen incubator media freshness low (%.0f%%)" % freshness,
				now_h
			)
		else:
			_clear(hazards, "regen_media_stale")

		if bool(regen.get("assay_active", false)) and p_frac > 0.2:
			var temp_ok := temp_c >= 34.0 and temp_c <= 40.0
			var co2_ok := co2_pct >= 3.0 and co2_pct <= 7.0
			var env_mult := 1.0 if (temp_ok and co2_ok) else 0.45
			var rate_pct_per_h := 34.0 * p_frac * env_mult * (1.0 + bio_boost)
			var next_prog := float(regen["assay_progress_pct"]) + rate_pct_per_h * dt_h
			if next_prog >= 100.0:
				regen["completed_assays"] = int(regen["completed_assays"]) + 1
				regen["assay_active"] = false
				regen["assay_progress_pct"] = 0.0
				assays_delta = 1
				rp_gained = REGEN_ASSAY_RP
			else:
				regen["assay_progress_pct"] = next_prog

	return {"assays_delta": assays_delta, "rp_gained": rp_gained}


func _step_womb(
	dt_h: float,
	p_frac: float,
	hazards: HazardEngine,
	now_h: float
) -> float:
	var redundancy_on := bool(womb["redundancy_enabled"])
	var threshold_v := _sanitize_nonneg(womb["failover_threshold_v"], 0.85)
	var hyst := _sanitize_nonneg(womb["hysteresis_band"], 0.05)
	var perf_temp := _sanitize_finite(womb["perfusate_temp_c"], 37.0)

	if bool(womb.get("fault_latched", false)):
		womb["service_fraction"] = minf(float(womb["service_fraction"]), 0.55)
		_raise(
			hazards,
			"womb_bus_failover_fault",
			"red",
			"bio_wing",
			"Synthetic womb bus failover fault latched (reset required)",
			now_h
		)
		return 0.0

	var dip_triggered := p_frac < 0.80 or p_frac < threshold_v
	if dip_triggered:
		var can_ride_through := (
			redundancy_on
			and p_frac >= 0.40
			and hyst >= 0.01
			and threshold_v <= 0.98
		)
		if can_ride_through:
			var svc := clampf(_womb_mean_service_fraction - maxf(0.0, 0.85 - p_frac) * 0.45, _womb_min_service_fraction, 1.0)
			womb["service_fraction"] = svc
		else:
			womb["service_fraction"] = clampf(p_frac * 0.72, 0.0, _womb_min_service_fraction - 0.10)
			womb["fault_latched"] = true
			_raise(
				hazards,
				"womb_bus_failover_fault",
				"red",
				"bio_wing",
				"Synthetic womb bus failover fault latched (bus=%.2f, redundancy=%s)" % [p_frac, str(redundancy_on)],
				now_h
			)
			return 0.0
	else:
		womb["service_fraction"] = 1.0
		_clear(hazards, "womb_bus_failover_fault")

	if perf_temp > 41.0 or perf_temp < 33.0:
		womb["service_fraction"] = minf(float(womb["service_fraction"]), 0.72)
		_raise(
			hazards,
			"womb_thermal_bus_drift",
			"amber",
			"bio_wing",
			"Synthetic womb perfusate thermal drift: %.1f C" % perf_temp,
			now_h
		)
		return 0.0
	else:
		_clear(hazards, "womb_thermal_bus_drift")

	return 0.5 * dt_h if (dip_triggered and float(womb["service_fraction"]) >= _womb_min_service_fraction) else 0.0


func get_status_summary() -> String:
	var bio_str := "BioPrint:%s(%.0f%%,viab %.0f%%)" % [
		str(bioprinting["active_batch"]) if not str(bioprinting["active_batch"]).is_empty() else "idle",
		float(bioprinting["progress_pct"]),
		float(bioprinting["cell_viability_pct"]),
	]
	var regen_str := "Regen:%s(%s,%.0f%%)" % [
		str(regen["selected_adapter"]),
		"CONTAM" if bool(regen["contaminated"]) else ("active" if bool(regen["assay_active"]) else "idle"),
		float(regen["assay_progress_pct"]),
	]
	var womb_str := "WombBus:svc %.2f%s" % [
		float(womb["service_fraction"]),
		"[LATCH]" if bool(womb["fault_latched"]) else "",
	]
	var diaper_str := "CareBench:%s(pass %d/fault %d%s)" % [
		str(diaper["selected_concept"]),
		int(diaper["cycles_passed"]),
		int(diaper["cycles_faulted"]),
		",JAM" if bool(diaper["jammed"]) else "",
	]
	return "%s | %s | %s | %s" % [bio_str, regen_str, womb_str, diaper_str]


# ==============================================================================
# Save / Load (strict atomic validation before mutating live state)
# ==============================================================================

func to_save_dict() -> Dictionary:
	return {
		"bioprinting": bioprinting.duplicate(true),
		"regen": regen.duplicate(true),
		"womb": womb.duplicate(true),
		"diaper": diaper.duplicate(true),
	}


func from_save_dict(d: Dictionary) -> bool:
	if not (d is Dictionary):
		return false
	for sec in ["bioprinting", "regen", "womb", "diaper"]:
		if not d.has(sec) or not (d[sec] is Dictionary):
			return false

	# --- Validate bioprinting ---
	var db: Dictionary = d["bioprinting"]
	if typeof(db.get("active_batch", null)) != TYPE_STRING:
		return false
	if typeof(db.get("sterile_hood_on", null)) != TYPE_BOOL:
		return false
	var b_prog := _val_float(db, "progress_pct", 0.0, 100.0)
	var b_press := _val_float(db, "nozzle_pressure_kpa", 0.0, 1e6)
	var b_temp := _val_float(db, "printhead_temp_c", -273.15, 1e6)
	var b_uv := _val_float(db, "uv_crosslink_mw_cm2", 0.0, 1e6)
	var b_ster := _val_float(db, "sterility_pct", 0.0, 100.0)
	var b_viab := _val_float(db, "cell_viability_pct", 0.0, 100.0)
	var b_comp := _val_int(db, "completed_constructs", 0)
	var b_fail := _val_int(db, "failed_constructs", 0)
	if not b_prog["ok"] or not b_press["ok"] or not b_temp["ok"] or not b_uv["ok"] or not b_ster["ok"] or not b_viab["ok"] or not b_comp["ok"] or not b_fail["ok"]:
		return false

	# --- Validate regen ---
	var dr: Dictionary = d["regen"]
	if typeof(dr.get("selected_adapter", null)) != TYPE_STRING:
		return false
	var sel_adapter := str(dr["selected_adapter"])
	if not _regen_adapters.has(sel_adapter):
		return false
	if typeof(dr.get("assay_active", null)) != TYPE_BOOL or typeof(dr.get("contaminated", null)) != TYPE_BOOL:
		return false
	var r_temp := _val_float(dr, "incubator_temp_c", -273.15, 1e6)
	var r_co2 := _val_float(dr, "incubator_co2_pct", 0.0, 100.0)
	var r_fresh := _val_float(dr, "media_freshness_pct", 0.0, 100.0)
	var r_prog := _val_float(dr, "assay_progress_pct", 0.0, 100.0)
	var r_comp := _val_int(dr, "completed_assays", 0)
	if not r_temp["ok"] or not r_co2["ok"] or not r_fresh["ok"] or not r_prog["ok"] or not r_comp["ok"]:
		return false

	# --- Validate womb ---
	var dw: Dictionary = d["womb"]
	if typeof(dw.get("redundancy_enabled", null)) != TYPE_BOOL or typeof(dw.get("fault_latched", null)) != TYPE_BOOL:
		return false
	var w_thresh := _val_float(dw, "failover_threshold_v", 0.0, 100.0)
	var w_hyst := _val_float(dw, "hysteresis_band", 0.0, 100.0)
	var w_temp := _val_float(dw, "perfusate_temp_c", -273.15, 1e6)
	var w_svc := _val_float(dw, "service_fraction", 0.0, 1.0)
	if not w_thresh["ok"] or not w_hyst["ok"] or not w_temp["ok"] or not w_svc["ok"]:
		return false

	# --- Validate diaper ---
	var dd: Dictionary = d["diaper"]
	if typeof(dd.get("selected_concept", null)) != TYPE_STRING:
		return false
	var sel_concept := str(dd["selected_concept"])
	if not _diaper_concepts.has(sel_concept):
		return false
	if typeof(dd.get("sensors_calibrated", null)) != TYPE_BOOL or typeof(dd.get("jammed", null)) != TYPE_BOOL:
		return false
	var dp_force := _val_float(dd, "actuator_force_n", 0.0, 1e6)
	var dp_temp := _val_float(dd, "dryer_temp_c", -273.15, 1e6)
	var dp_sup := _val_int(dd, "cartridge_supplies", 0)
	var dp_pass := _val_int(dd, "cycles_passed", 0)
	var dp_fault := _val_int(dd, "cycles_faulted", 0)
	if not dp_force["ok"] or not dp_temp["ok"] or not dp_sup["ok"] or not dp_pass["ok"] or not dp_fault["ok"]:
		return false

	# --- Atomic commit ---
	bioprinting = {
		"active_batch": str(db["active_batch"]),
		"progress_pct": float(b_prog["value"]),
		"nozzle_pressure_kpa": float(b_press["value"]),
		"printhead_temp_c": float(b_temp["value"]),
		"uv_crosslink_mw_cm2": float(b_uv["value"]),
		"sterile_hood_on": bool(db["sterile_hood_on"]),
		"sterility_pct": float(b_ster["value"]),
		"cell_viability_pct": float(b_viab["value"]),
		"completed_constructs": int(b_comp["value"]),
		"failed_constructs": int(b_fail["value"]),
	}
	regen = {
		"selected_adapter": sel_adapter,
		"incubator_temp_c": float(r_temp["value"]),
		"incubator_co2_pct": float(r_co2["value"]),
		"media_freshness_pct": float(r_fresh["value"]),
		"assay_active": bool(dr["assay_active"]),
		"assay_progress_pct": float(r_prog["value"]),
		"completed_assays": int(r_comp["value"]),
		"contaminated": bool(dr["contaminated"]),
	}
	womb = {
		"redundancy_enabled": bool(dw["redundancy_enabled"]),
		"failover_threshold_v": float(w_thresh["value"]),
		"hysteresis_band": float(w_hyst["value"]),
		"perfusate_temp_c": float(w_temp["value"]),
		"service_fraction": float(w_svc["value"]),
		"fault_latched": bool(dw["fault_latched"]),
	}
	diaper = {
		"selected_concept": sel_concept,
		"actuator_force_n": float(dp_force["value"]),
		"dryer_temp_c": float(dp_temp["value"]),
		"sensors_calibrated": bool(dd["sensors_calibrated"]),
		"cartridge_supplies": int(dp_sup["value"]),
		"cycles_passed": int(dp_pass["value"]),
		"cycles_faulted": int(dp_fault["value"]),
		"jammed": bool(dd["jammed"]),
	}
	return true


func _val_float(d: Dictionary, key: String, min_v: float, max_v: float) -> Dictionary:
	if not d.has(key):
		return {"ok": false}
	var raw: Variant = d[key]
	var vt := typeof(raw)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return {"ok": false}
	var f := float(raw)
	if is_nan(f) or is_inf(f) or f < min_v or f > max_v:
		return {"ok": false}
	return {"ok": true, "value": f}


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
