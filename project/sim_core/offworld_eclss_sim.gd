class_name OffWorldEclssSim
extends RefCounted

const STOICHIOMETRIC_CO2_CEILING_PCT := 83.095825
const MOLAR_RQ := 0.83095825
const MAX_ALPHA := 0.79657
const PPA_MAX_ALPHA := 0.75
const PPA_MAX_RECOVERY_PCT := 80.0

const O2_DEMAND_PER_RESIDENT_KG_DAY := 0.84
const CO2_GEN_PER_RESIDENT_KG_DAY := 0.96
const O2_TANK_KG_PER_RESIDENT := 100.0
const CARBON_CARTRIDGE_TARE_PER_KG_C := 0.35

# IUPAC standard molar masses (g/mol), matching settlement-007 deep-space O2 trade study
const MOLAR_MASS_O2 := 31.9988
const MOLAR_MASS_CO2 := 44.0095
const MOLAR_MASS_CH4 := 16.04246
const MOLAR_MASS_C := 12.0107

# Declared electrical specific-energy assumptions (settlement-007 deep-space O2 trade study)
const OGA_SPECIFIC_ENERGY_KWH_PER_KG_O2 := 7.0
const PPA_SPECIFIC_ENERGY_KWH_PER_KG_CH4 := 12.0
const PYROLYSIS_MODE_A_SPECIFIC_ENERGY_KWH_PER_KG_CH4 := 8.0
const BOSCH_MODE_B_OVERHEAD_KWH_PER_KG_CO2 := 3.5

# Low-grade habitat-side power-conditioning waste-heat fraction of fission output (290 K loop)
const FISSION_HABITAT_WASTE_FRACTION := 0.06

const MIN_FISSION_KWE := 0.0
const MAX_FISSION_KWE := 60.0
const MIN_RADIATOR_AREA_M2 := 10.0
const MAX_RADIATOR_AREA_M2 := 250.0
const MIN_SCRUBBER_KW := 0.0
const MAX_SCRUBBER_KW := 4.0
const MIN_CREW_COUNT := 1
const MAX_CREW_COUNT := 24

const VALID_ARCHITECTURES: Array[String] = [
	"oga_sabatier_baseline",
	"sabatier_plus_ppa",
	"sabatier_plus_ch4_pyrolysis_mode_a",
	"standalone_bosch_mode_b",
]

const ECLSS_HAZARD_IDS: Array[String] = [
	"eclss_radiator_overheat",
	"eclss_co2_buildup",
	"eclss_cabin_depressurization",
	"eclss_o2_depletion",
	"eclss_fission_scram",
	"eclss_radiation_storm",
]

# Storm shelter tuning. Illustrative game values, not radiation-protection guidance.
const SHELTER_DOSE_FACTOR := 0.2
const SHELTER_POWER_KW := 2.5
const SHELTER_CO2_PENALTY_PPM := 1800.0
const SHELTER_SCRUBBER_TARGET_KW := 3.2
const EVENT_DOSE_RED_MSV := 100.0
const MAX_EVENT_DOSE_MSV := 100000.0

var biome_id: String = BiomeConfig.DEFAULT_BIOME_ID
var architecture_id: String = "oga_sabatier_baseline"
var crew_count: int = 2
var target_o2_recovery_pct: float = 50.0
var alpha_ch4_h2_recovery: float = 0.0
var effective_o2_recovery_pct: float = 50.0

var o2_tank_capacity_kg: float = 200.0
var o2_tank_kg: float = 200.0
var o2_net_drawdown_kg_day: float = 0.0
var o2_endurance_days: float = 238.095238

var solid_carbon_kg: float = 0.0
var solid_carbon_rate_kg_day: float = 0.0
var carbon_cartridge_mass_kg: float = 0.0

var cabin_pressure_kpa: float = 101.3
var cabin_o2_pct: float = 20.9
var cabin_co2_ppm: float = 460.0
var co2_scrubber_power_kw: float = 1.6
var vent_valve_open: bool = false

var fission_enabled: bool = false
var fission_target_kwe: float = 0.0
var fission_output_kwe: float = 0.0
var scram_test_active: bool = false

var radiator_area_m2: float = 95.0
var radiator_required_m2: float = 0.0
var thermal_load_kw: float = 0.0
var radiator_margin_pct: float = 100.0
var eclss_power_kw: float = 0.0

var storm_shelter_active: bool = false
var radiation_rate_msv_h: float = 0.0
var radiation_event_dose_msv: float = 0.0
var radiation_event_start_h: float = -1.0
var radiation_event_instance_id: int = -1

var pressurized_habitat: bool = false
var exterior_pressure_kpa: float = 101.3
var sink_temp_k: float = 295.0
var radiator_flux_w_per_m2: float = 0.0

var _catalog: Dictionary = {}


func _init() -> void:
	configure_for_biome(BiomeConfig.DEFAULT_BIOME_ID)


static func compute_o2_recovery_from_alpha(alpha: float) -> float:
	if not is_finite(alpha):
		return 0.5
	var clamped := clampf(alpha, 0.0, MAX_ALPHA)
	return 1.0 / (2.0 - clamped)


static func compute_required_alpha(recovery_fraction: float) -> float:
	if not is_finite(recovery_fraction):
		return 0.0
	var clamped := clampf(recovery_fraction, 0.5, STOICHIOMETRIC_CO2_CEILING_PCT / 100.0)
	return maxf(0.0, 2.0 - 1.0 / clamped)


static func compute_required_radiator_area_m2(heat_load_kw: float, flux_w_per_m2: float) -> float:
	if not is_finite(heat_load_kw):
		return 0.0
	var safe_flux := 1.0 if (not is_finite(flux_w_per_m2)) else maxf(1.0, flux_w_per_m2)
	return (maxf(0.0, heat_load_kw) * 1000.0) / safe_flux


static func get_architecture_max_recovery_pct(arch_id: String) -> float:
	match arch_id:
		"oga_sabatier_baseline":
			return 50.0
		"sabatier_plus_ppa":
			return PPA_MAX_RECOVERY_PCT
		"sabatier_plus_ch4_pyrolysis_mode_a", "standalone_bosch_mode_b":
			return STOICHIOMETRIC_CO2_CEILING_PCT
		_:
			return 50.0


func configure_for_biome(p_biome_id: String, catalog: Dictionary = {}) -> void:
	if not catalog.is_empty():
		_catalog = catalog.duplicate(true)
	biome_id = BiomeConfig.normalize_biome_id(p_biome_id)
	var biome := BiomeConfig.get_biome(biome_id, _catalog)

	pressurized_habitat = bool(biome.get("pressurized_habitat", false))
	exterior_pressure_kpa = float(biome.get("exterior_pressure_kpa", 101.3))
	sink_temp_k = float(biome.get("sink_temp_k", 295.0))
	radiator_flux_w_per_m2 = float(biome.get("radiator_flux_w_per_m2", 0.0))

	fission_enabled = pressurized_habitat
	fission_target_kwe = float(biome.get("fission_nominal_kwe", 0.0)) if pressurized_habitat else 0.0
	scram_test_active = false
	vent_valve_open = false
	storm_shelter_active = false
	radiation_rate_msv_h = 0.0
	radiation_event_dose_msv = 0.0
	radiation_event_start_h = -1.0
	radiation_event_instance_id = -1
	cabin_pressure_kpa = 101.3
	cabin_o2_pct = 20.9
	cabin_co2_ppm = 520.0 if pressurized_habitat else 460.0

	_recompute_instantaneous(0.0, true)


func set_architecture(arch_id: String) -> bool:
	var trimmed := arch_id.strip_edges()
	if not VALID_ARCHITECTURES.has(trimmed):
		return false
	architecture_id = trimmed
	if architecture_id == "oga_sabatier_baseline":
		effective_o2_recovery_pct = 50.0
		alpha_ch4_h2_recovery = 0.0
	_recompute_instantaneous(0.0, true)
	return true


func set_controls(p: Dictionary) -> Dictionary:
	if not (p is Dictionary):
		return {"ok": false, "error": "controls payload must be a Dictionary"}

	var next_arch := architecture_id
	var next_target_o2 := target_o2_recovery_pct
	var next_fission_kwe := fission_target_kwe
	var next_fission_enabled := fission_enabled
	var next_radiator := radiator_area_m2
	var next_scrubber := co2_scrubber_power_kw
	var next_scram := scram_test_active
	var next_vent := vent_valve_open
	var next_crew := crew_count
	var next_shelter := storm_shelter_active

	if p.has("architecture_id"):
		if typeof(p["architecture_id"]) != TYPE_STRING:
			return {"ok": false, "error": "architecture_id must be a String"}
		var cand_arch := str(p["architecture_id"]).strip_edges()
		if not VALID_ARCHITECTURES.has(cand_arch):
			return {"ok": false, "error": "unknown ECLSS architecture: " + cand_arch}
		next_arch = cand_arch

	if p.has("target_o2_recovery_pct"):
		var v := _parse_finite_float(p["target_o2_recovery_pct"])
		if not v["ok"]:
			return {"ok": false, "error": "target_o2_recovery_pct must be a finite number"}
		next_target_o2 = clampf(float(v["value"]), 50.0, STOICHIOMETRIC_CO2_CEILING_PCT)

	if p.has("fission_target_kwe"):
		var v := _parse_finite_float(p["fission_target_kwe"])
		if not v["ok"]:
			return {"ok": false, "error": "fission_target_kwe must be a finite number"}
		next_fission_kwe = clampf(float(v["value"]), MIN_FISSION_KWE, MAX_FISSION_KWE)

	if p.has("fission_enabled"):
		if typeof(p["fission_enabled"]) != TYPE_BOOL:
			return {"ok": false, "error": "fission_enabled must be a bool"}
		next_fission_enabled = bool(p["fission_enabled"])

	if p.has("radiator_area_m2"):
		var v := _parse_finite_float(p["radiator_area_m2"])
		if not v["ok"]:
			return {"ok": false, "error": "radiator_area_m2 must be a finite number"}
		next_radiator = clampf(float(v["value"]), MIN_RADIATOR_AREA_M2, MAX_RADIATOR_AREA_M2)

	if p.has("co2_scrubber_power_kw"):
		var v := _parse_finite_float(p["co2_scrubber_power_kw"])
		if not v["ok"]:
			return {"ok": false, "error": "co2_scrubber_power_kw must be a finite number"}
		next_scrubber = clampf(float(v["value"]), MIN_SCRUBBER_KW, MAX_SCRUBBER_KW)

	if p.has("scram_test_active"):
		if typeof(p["scram_test_active"]) != TYPE_BOOL:
			return {"ok": false, "error": "scram_test_active must be a bool"}
		next_scram = bool(p["scram_test_active"])

	if p.has("vent_valve_open"):
		if typeof(p["vent_valve_open"]) != TYPE_BOOL:
			return {"ok": false, "error": "vent_valve_open must be a bool"}
		next_vent = bool(p["vent_valve_open"])

	if p.has("storm_shelter_active"):
		if typeof(p["storm_shelter_active"]) != TYPE_BOOL:
			return {"ok": false, "error": "storm_shelter_active must be a bool"}
		next_shelter = bool(p["storm_shelter_active"])

	if p.has("crew_count"):
		var vi := _parse_finite_int(p["crew_count"])
		if not vi["ok"]:
			return {"ok": false, "error": "crew_count must be a finite integer"}
		next_crew = clampi(int(vi["value"]), MIN_CREW_COUNT, MAX_CREW_COUNT)

	# Atomic commit
	var prev_crew := crew_count
	architecture_id = next_arch
	target_o2_recovery_pct = next_target_o2
	fission_target_kwe = next_fission_kwe
	fission_enabled = next_fission_enabled
	radiator_area_m2 = next_radiator
	co2_scrubber_power_kw = next_scrubber
	scram_test_active = next_scram
	vent_valve_open = next_vent
	crew_count = next_crew
	storm_shelter_active = next_shelter and pressurized_habitat

	if crew_count != prev_crew:
		var fill_frac := clampf(o2_tank_kg / maxf(1.0, o2_tank_capacity_kg), 0.0, 1.0)
		o2_tank_capacity_kg = float(crew_count) * O2_TANK_KG_PER_RESIDENT
		o2_tank_kg = fill_frac * o2_tank_capacity_kg

	_recompute_instantaneous(0.0, true)
	return {"ok": true, "state": get_state_summary()}


## Sets the outside dose rate. A new storm (new sequence instance ID, or different start time
## for pre-M19 callers/saves without instance IDs) restarts the event dose.
func set_radiation_environment(rate_msv_h: float, event_start_h: float, event_instance_id: int = -1) -> void:
	radiation_rate_msv_h = maxf(0.0, rate_msv_h) if (is_finite(rate_msv_h) and pressurized_habitat) else 0.0
	if radiation_rate_msv_h <= 0.0:
		return
	var is_new_event := false
	if event_instance_id > 0:
		is_new_event = (event_instance_id != radiation_event_instance_id)
	elif is_finite(event_start_h) and event_start_h >= 0.0:
		is_new_event = (event_start_h != radiation_event_start_h)
	if is_new_event:
		radiation_event_instance_id = event_instance_id if event_instance_id > 0 else -1
		if is_finite(event_start_h) and event_start_h >= 0.0:
			radiation_event_start_h = event_start_h
		radiation_event_dose_msv = 0.0


func step_hours(
	dt_h: float,
	external_heat_kw: float,
	power_available: bool,
	hazards: HazardEngine,
	now_h: float,
	outside_dose_msv: float = -1.0
) -> Dictionary:
	var safe_now_h := 0.0 if (not is_finite(now_h)) else maxf(0.0, now_h)
	var safe_ext_heat := 0.0 if (not is_finite(external_heat_kw)) else maxf(0.0, external_heat_kw)

	if not pressurized_habitat:
		fission_enabled = false
		fission_output_kwe = 0.0
		eclss_power_kw = 0.0
		thermal_load_kw = 0.0
		radiator_required_m2 = 0.0
		radiator_margin_pct = 100.0
		cabin_pressure_kpa = 101.3
		cabin_o2_pct = 20.9
		cabin_co2_ppm = 460.0
		o2_net_drawdown_kg_day = 0.0
		solid_carbon_rate_kg_day = 0.0
		o2_endurance_days = 999.0
		_clear_all_eclss_hazards(hazards)
		return get_state_summary()

	_recompute_instantaneous(safe_ext_heat, power_available)

	if not is_finite(dt_h) or dt_h <= 0.0:
		_sync_offworld_hazards(hazards, safe_now_h)
		return get_state_summary()

	var dt_days := dt_h / 24.0

	# SettlementSim supplies the full interval exposure. Standalone steps can use a constant rate.
	var exposure := radiation_rate_msv_h * dt_h if outside_dose_msv == -1.0 else outside_dose_msv
	var dose_factor := SHELTER_DOSE_FACTOR if storm_shelter_active else 1.0
	if is_finite(exposure) and exposure > 0.0:
		radiation_event_dose_msv = minf(MAX_EVENT_DOSE_MSV, radiation_event_dose_msv + exposure * dose_factor)

	# O2 reserve drawdown and solid-carbon / cartridge accumulation
	o2_tank_kg = maxf(0.0, o2_tank_kg - o2_net_drawdown_kg_day * dt_days)
	solid_carbon_kg = maxf(0.0, solid_carbon_kg + solid_carbon_rate_kg_day * dt_days)
	carbon_cartridge_mass_kg = solid_carbon_kg * CARBON_CARTRIDGE_TARE_PER_KG_C
	o2_endurance_days = o2_tank_kg / maxf(0.001, o2_net_drawdown_kg_day)

	# Cabin O2 percentage
	if o2_tank_kg > 0.0 and cabin_pressure_kpa >= 72.0:
		cabin_o2_pct = lerpf(cabin_o2_pct, 20.9, clampf(dt_h * 0.5, 0.0, 1.0))
	elif o2_tank_kg <= 0.0:
		cabin_o2_pct = maxf(12.0, cabin_o2_pct - 0.85 * dt_h)

	# Cabin CO2 dynamics (scrubber >= 0.8 kW & powered scrubs toward ~520 ppm; otherwise builds up)
	if power_available and co2_scrubber_power_kw >= 0.8:
		var target_co2 := clampf(520.0 - (co2_scrubber_power_kw - 1.6) * 40.0, 420.0, 750.0)
		if storm_shelter_active:
			# The whole crew shares one small volume, so it takes about SHELTER_SCRUBBER_TARGET_KW of scrubbing to keep up.
			target_co2 += SHELTER_CO2_PENALTY_PPM * clampf((SHELTER_SCRUBBER_TARGET_KW - co2_scrubber_power_kw) / (SHELTER_SCRUBBER_TARGET_KW - 0.8), 0.0, 1.0)
		cabin_co2_ppm = lerpf(cabin_co2_ppm, target_co2, clampf(dt_h * 0.65, 0.0, 1.0))
	else:
		var deficit_frac := 1.0 if (not power_available) else clampf((0.8 - co2_scrubber_power_kw) / 0.8, 0.0, 1.0)
		var buildup_ppm_h := (380.0 + 110.0 * float(crew_count)) * deficit_frac
		cabin_co2_ppm = clampf(cabin_co2_ppm + buildup_ppm_h * dt_h, 350.0, 25000.0)

	# Cabin pressure & manual vent valve (no artificial safety lockouts)
	if vent_valve_open:
		var delta_p := maxf(0.0, cabin_pressure_kpa - exterior_pressure_kpa)
		var drop_rate_kpa_h := maxf(24.0, delta_p * 0.55)
		cabin_pressure_kpa = maxf(exterior_pressure_kpa, cabin_pressure_kpa - drop_rate_kpa_h * dt_h)
	elif cabin_pressure_kpa < 101.3 and power_available and o2_tank_kg > 0.5:
		var gain_kpa := minf(101.3 - cabin_pressure_kpa, 18.0 * dt_h)
		cabin_pressure_kpa = minf(101.3, cabin_pressure_kpa + gain_kpa)
		o2_tank_kg = maxf(0.0, o2_tank_kg - (gain_kpa * 0.015))
		o2_endurance_days = o2_tank_kg / maxf(0.001, o2_net_drawdown_kg_day)

	_sync_offworld_hazards(hazards, safe_now_h)
	return get_state_summary()


func _recompute_instantaneous(external_heat_kw: float, power_available: bool) -> void:
	if not pressurized_habitat:
		effective_o2_recovery_pct = 50.0
		alpha_ch4_h2_recovery = 0.0
		fission_output_kwe = 0.0
		eclss_power_kw = 0.0
		thermal_load_kw = 0.0
		radiator_required_m2 = 0.0
		radiator_margin_pct = 100.0
		o2_net_drawdown_kg_day = 0.0
		solid_carbon_rate_kg_day = 0.0
		o2_endurance_days = 999.0
		return

	# Fission supply
	if fission_enabled and not scram_test_active:
		fission_output_kwe = clampf(fission_target_kwe, MIN_FISSION_KWE, MAX_FISSION_KWE)
	else:
		fission_output_kwe = 0.0

	# O2 closure stoichiometry
	var arch_max_pct := get_architecture_max_recovery_pct(architecture_id)
	if architecture_id == "oga_sabatier_baseline":
		effective_o2_recovery_pct = 50.0
		alpha_ch4_h2_recovery = 0.0
	else:
		effective_o2_recovery_pct = clampf(target_o2_recovery_pct, 50.0, arch_max_pct)
		alpha_ch4_h2_recovery = compute_required_alpha(effective_o2_recovery_pct / 100.0)

	var crew_o2_kg_day := float(crew_count) * O2_DEMAND_PER_RESIDENT_KG_DAY

	if power_available:
		var r_frac := effective_o2_recovery_pct / 100.0
		var recovered_o2_kg_day := crew_o2_kg_day * r_frac
		o2_net_drawdown_kg_day = crew_o2_kg_day * (1.0 - r_frac)
		var co2_reduced_kg_day := recovered_o2_kg_day * (MOLAR_MASS_CO2 / MOLAR_MASS_O2)
		var ch4_produced_kg_day := co2_reduced_kg_day * (MOLAR_MASS_CH4 / MOLAR_MASS_CO2)
		var o2_reactor_power_kw := 0.0

		match architecture_id:
			"oga_sabatier_baseline":
				solid_carbon_rate_kg_day = 0.0
				o2_reactor_power_kw = (OGA_SPECIFIC_ENERGY_KWH_PER_KG_O2 * recovered_o2_kg_day) / 24.0
			"sabatier_plus_ppa":
				var ch4_proc_ppa := ch4_produced_kg_day * (alpha_ch4_h2_recovery / PPA_MAX_ALPHA)
				solid_carbon_rate_kg_day = 0.0
				o2_reactor_power_kw = (
					OGA_SPECIFIC_ENERGY_KWH_PER_KG_O2 * recovered_o2_kg_day
					+ PPA_SPECIFIC_ENERGY_KWH_PER_KG_CH4 * ch4_proc_ppa
				) / 24.0
			"sabatier_plus_ch4_pyrolysis_mode_a":
				var ch4_proc_a := ch4_produced_kg_day * alpha_ch4_h2_recovery
				solid_carbon_rate_kg_day = ch4_proc_a * (MOLAR_MASS_C / MOLAR_MASS_CH4)
				o2_reactor_power_kw = (
					OGA_SPECIFIC_ENERGY_KWH_PER_KG_O2 * recovered_o2_kg_day
					+ PYROLYSIS_MODE_A_SPECIFIC_ENERGY_KWH_PER_KG_CH4 * ch4_proc_a
				) / 24.0
			"standalone_bosch_mode_b":
				solid_carbon_rate_kg_day = co2_reduced_kg_day * (MOLAR_MASS_C / MOLAR_MASS_CO2)
				o2_reactor_power_kw = (
					OGA_SPECIFIC_ENERGY_KWH_PER_KG_O2 * recovered_o2_kg_day
					+ BOSCH_MODE_B_OVERHEAD_KWH_PER_KG_CO2 * co2_reduced_kg_day
				) / 24.0

		eclss_power_kw = o2_reactor_power_kw + clampf(co2_scrubber_power_kw, MIN_SCRUBBER_KW, MAX_SCRUBBER_KW)
		if storm_shelter_active:
			eclss_power_kw += SHELTER_POWER_KW
	else:
		o2_net_drawdown_kg_day = crew_o2_kg_day
		solid_carbon_rate_kg_day = 0.0
		eclss_power_kw = 0.0

	o2_endurance_days = o2_tank_kg / maxf(0.001, o2_net_drawdown_kg_day)

	# 290 K passive thermal radiator sizing at biome sink flux
	var fission_waste_kw := fission_output_kwe * FISSION_HABITAT_WASTE_FRACTION
	thermal_load_kw = maxf(0.0, external_heat_kw) + eclss_power_kw + fission_waste_kw
	radiator_required_m2 = compute_required_radiator_area_m2(thermal_load_kw, radiator_flux_w_per_m2)
	if radiator_required_m2 <= 1e-4:
		radiator_margin_pct = 100.0
	else:
		radiator_margin_pct = ((radiator_area_m2 - radiator_required_m2) / radiator_required_m2) * 100.0


func _sync_offworld_hazards(hazards: HazardEngine, now_h: float) -> void:
	if hazards == null:
		return

	# 1) Radiator thermal rejection margin
	if radiator_required_m2 > 0.0 and radiator_area_m2 < radiator_required_m2 * 0.90:
		hazards.raise_hazard(
			"eclss_radiator_overheat",
			"red",
			"eclss_core",
			"290 K passive radiator undersized (%.1f m2 vs %.1f m2 required at %.0f K sink)." % [
				radiator_area_m2,
				radiator_required_m2,
				sink_temp_k,
			],
			now_h
		)
	elif radiator_required_m2 > 0.0 and radiator_area_m2 < radiator_required_m2:
		hazards.raise_hazard(
			"eclss_radiator_overheat",
			"amber",
			"eclss_core",
			"290 K passive radiator margin negative (%.1f m2 vs %.1f m2 required)." % [
				radiator_area_m2,
				radiator_required_m2,
			],
			now_h
		)
	else:
		hazards.clear_hazard("eclss_radiator_overheat")

	# 2) Cabin CO2 buildup
	if cabin_co2_ppm > 5000.0:
		hazards.raise_hazard(
			"eclss_co2_buildup",
			"red",
			"eclss_core",
			"Cabin CO2 critical at %.0f ppm (> 5000 ppm); restore CO2 scrubber power." % cabin_co2_ppm,
			now_h
		)
	elif cabin_co2_ppm > 2000.0:
		hazards.raise_hazard(
			"eclss_co2_buildup",
			"amber",
			"eclss_core",
			"Cabin CO2 elevated at %.0f ppm (> 2000 ppm)." % cabin_co2_ppm,
			now_h
		)
	else:
		hazards.clear_hazard("eclss_co2_buildup")

	# 3) Cabin depressurization
	if cabin_pressure_kpa < 72.0:
		hazards.raise_hazard(
			"eclss_cabin_depressurization",
			"red",
			"eclss_core",
			"Cabin depressurization critical at %.1f kPa (< 72 kPa); close manual vent valve." % cabin_pressure_kpa,
			now_h
		)
	elif cabin_pressure_kpa < 88.0:
		hazards.raise_hazard(
			"eclss_cabin_depressurization",
			"amber",
			"eclss_core",
			"Cabin pressure dropping at %.1f kPa (< 88 kPa)." % cabin_pressure_kpa,
			now_h
		)
	else:
		hazards.clear_hazard("eclss_cabin_depressurization")

	# 4) O2 reserve depletion
	var o2_frac := o2_tank_kg / maxf(1.0, o2_tank_capacity_kg)
	if o2_frac < 0.10:
		hazards.raise_hazard(
			"eclss_o2_depletion",
			"red",
			"eclss_core",
			"Tanked O2 reserve critical (%.1f kg / %.0f%% remaining)." % [o2_tank_kg, o2_frac * 100.0],
			now_h
		)
	elif o2_frac < 0.20:
		hazards.raise_hazard(
			"eclss_o2_depletion",
			"amber",
			"eclss_core",
			"Tanked O2 reserve low (%.1f kg / %.0f%% remaining)." % [o2_tank_kg, o2_frac * 100.0],
			now_h
		)
	else:
		hazards.clear_hazard("eclss_o2_depletion")

	# 5) Fission reactor SCRAM
	if scram_test_active:
		hazards.raise_hazard(
			"eclss_fission_scram",
			"amber",
			"utility_core",
			"Surface fission reactor SCRAM active (0.0 kWe); failover battery pack carrying load.",
			now_h
		)
	else:
		hazards.clear_hazard("eclss_fission_scram")

	# 6) Solar storm radiation
	sync_radiation_hazard(hazards, now_h)


func sync_radiation_hazard(hazards: HazardEngine, now_h: float) -> void:
	if hazards == null:
		return
	if pressurized_habitat and radiation_rate_msv_h > 0.0:
		var over_limit := radiation_event_dose_msv >= EVENT_DOSE_RED_MSV
		var advice := "crew is in the storm shelter" if storm_shelter_active else "move crew to the storm shelter (Biome panel)"
		hazards.raise_hazard(
			"eclss_radiation_storm",
			"red" if over_limit else "amber",
			"eclss_core",
			"Solar storm: %.1f mSv/h outside, crew event dose %.1f of %.0f mSv; %s." % [
				radiation_rate_msv_h,
				radiation_event_dose_msv,
				EVENT_DOSE_RED_MSV,
				advice,
			],
			now_h
		)
	else:
		hazards.clear_hazard("eclss_radiation_storm")


func _clear_all_eclss_hazards(hazards: HazardEngine) -> void:
	if hazards == null:
		return
	for hid in ECLSS_HAZARD_IDS:
		hazards.clear_hazard(hid)


func get_state_summary() -> Dictionary:
	return {
		"biome_id": biome_id,
		"pressurized_habitat": pressurized_habitat,
		"exterior_pressure_kpa": exterior_pressure_kpa,
		"sink_temp_k": sink_temp_k,
		"radiator_flux_w_per_m2": radiator_flux_w_per_m2,
		"architecture_id": architecture_id,
		"architecture_max_o2_recovery_pct": get_architecture_max_recovery_pct(architecture_id),
		"crew_count": crew_count,
		"target_o2_recovery_pct": target_o2_recovery_pct,
		"alpha_ch4_h2_recovery": alpha_ch4_h2_recovery,
		"effective_o2_recovery_pct": effective_o2_recovery_pct,
		"o2_tank_kg": o2_tank_kg,
		"o2_tank_capacity_kg": o2_tank_capacity_kg,
		"o2_net_drawdown_kg_day": o2_net_drawdown_kg_day,
		"o2_endurance_days": o2_endurance_days,
		"solid_carbon_kg": solid_carbon_kg,
		"solid_carbon_rate_kg_day": solid_carbon_rate_kg_day,
		"carbon_cartridge_mass_kg": carbon_cartridge_mass_kg,
		"cabin_pressure_kpa": cabin_pressure_kpa,
		"cabin_o2_pct": cabin_o2_pct,
		"cabin_co2_ppm": cabin_co2_ppm,
		"co2_scrubber_power_kw": co2_scrubber_power_kw,
		"vent_valve_open": vent_valve_open,
		"fission_enabled": fission_enabled,
		"fission_target_kwe": fission_target_kwe,
		"fission_output_kwe": fission_output_kwe,
		"scram_test_active": scram_test_active,
		"radiator_area_m2": radiator_area_m2,
		"radiator_required_m2": radiator_required_m2,
		"thermal_load_kw": thermal_load_kw,
		"radiator_margin_pct": radiator_margin_pct,
		"eclss_power_kw": eclss_power_kw,
		"storm_shelter_active": storm_shelter_active,
		"radiation_rate_msv_h": radiation_rate_msv_h,
		"radiation_event_dose_msv": radiation_event_dose_msv,
	}


func to_save_dict() -> Dictionary:
	return {
		"biome_id": biome_id,
		"architecture_id": architecture_id,
		"crew_count": int(crew_count),
		"target_o2_recovery_pct": float(target_o2_recovery_pct),
		"o2_tank_kg": float(o2_tank_kg),
		"o2_tank_capacity_kg": float(o2_tank_capacity_kg),
		"solid_carbon_kg": float(solid_carbon_kg),
		"carbon_cartridge_mass_kg": float(carbon_cartridge_mass_kg),
		"cabin_pressure_kpa": float(cabin_pressure_kpa),
		"cabin_o2_pct": float(cabin_o2_pct),
		"cabin_co2_ppm": float(cabin_co2_ppm),
		"co2_scrubber_power_kw": float(co2_scrubber_power_kw),
		"vent_valve_open": vent_valve_open,
		"fission_enabled": fission_enabled,
		"fission_target_kwe": float(fission_target_kwe),
		"scram_test_active": scram_test_active,
		"radiator_area_m2": float(radiator_area_m2),
		"storm_shelter_active": storm_shelter_active,
		"radiation_event_dose_msv": float(radiation_event_dose_msv),
		"radiation_event_start_h": float(radiation_event_start_h),
		"radiation_event_instance_id": int(radiation_event_instance_id),
	}


func from_save_dict(d: Dictionary) -> bool:
	if not (d is Dictionary):
		return false

	if typeof(d.get("biome_id", null)) != TYPE_STRING:
		return false
	var next_biome := str(d["biome_id"]).strip_edges()
	if not BiomeConfig.is_valid_biome(next_biome):
		return false

	if typeof(d.get("architecture_id", null)) != TYPE_STRING:
		return false
	var next_arch := str(d["architecture_id"]).strip_edges()
	if not VALID_ARCHITECTURES.has(next_arch):
		return false

	for bkey in ["vent_valve_open", "fission_enabled", "scram_test_active"]:
		if not d.has(bkey) or typeof(d[bkey]) != TYPE_BOOL:
			return false

	var v_crew := _parse_finite_int(d.get("crew_count", null))
	if not v_crew["ok"]:
		return false
	var next_crew := int(v_crew["value"])
	if next_crew < MIN_CREW_COUNT or next_crew > MAX_CREW_COUNT:
		return false

	var v_target_o2 := _parse_bounded_float(d, "target_o2_recovery_pct", 50.0, STOICHIOMETRIC_CO2_CEILING_PCT + 1e-4)
	var v_cap := _parse_bounded_float(d, "o2_tank_capacity_kg", 1.0, 1e6)
	var v_tank := _parse_bounded_float(d, "o2_tank_kg", 0.0, 1e6)
	var v_c := _parse_bounded_float(d, "solid_carbon_kg", 0.0, 1e8)
	var v_cart := _parse_bounded_float(d, "carbon_cartridge_mass_kg", 0.0, 1e8)
	var v_pres := _parse_bounded_float(d, "cabin_pressure_kpa", 0.0, 150.0)
	var v_o2 := _parse_bounded_float(d, "cabin_o2_pct", 0.0, 100.0)
	var v_co2 := _parse_bounded_float(d, "cabin_co2_ppm", 0.0, 100000.0)
	var v_scrub := _parse_bounded_float(d, "co2_scrubber_power_kw", MIN_SCRUBBER_KW, MAX_SCRUBBER_KW)
	var v_fiss := _parse_bounded_float(d, "fission_target_kwe", MIN_FISSION_KWE, MAX_FISSION_KWE)
	var v_rad := _parse_bounded_float(d, "radiator_area_m2", MIN_RADIATOR_AREA_M2, MAX_RADIATOR_AREA_M2)

	if (
		not v_target_o2["ok"] or not v_cap["ok"] or not v_tank["ok"]
		or not v_c["ok"] or not v_cart["ok"] or not v_pres["ok"]
		or not v_o2["ok"] or not v_co2["ok"] or not v_scrub["ok"]
		or not v_fiss["ok"] or not v_rad["ok"]
	):
		return false

	# Added in Milestone 18; saves written before then have no storm fields.
	if typeof(d.get("storm_shelter_active", false)) != TYPE_BOOL:
		return false
	var storm_fields := {
		"radiation_event_dose_msv": d.get("radiation_event_dose_msv", 0.0),
		"radiation_event_start_h": d.get("radiation_event_start_h", -1.0),
	}
	var v_dose := _parse_bounded_float(storm_fields, "radiation_event_dose_msv", 0.0, MAX_EVENT_DOSE_MSV)
	var v_storm_start := _parse_bounded_float(storm_fields, "radiation_event_start_h", -1.0, 1e12)
	if not v_dose["ok"] or not v_storm_start["ok"]:
		return false
	var next_storm_start := float(v_storm_start["value"])
	if next_storm_start < 0.0 and not is_equal_approx(next_storm_start, -1.0):
		return false
	# Added in Milestone 19; pre-M19 saves omit radiation_event_instance_id and default to -1.
	var next_event_inst := -1
	if d.has("radiation_event_instance_id"):
		var v_inst_f := _parse_bounded_float(d, "radiation_event_instance_id", -1.0, 1e12)
		if not v_inst_f["ok"]:
			return false
		var inst_f := float(v_inst_f["value"])
		if absf(inst_f - round(inst_f)) > 1e-4:
			return false
		next_event_inst = int(round(inst_f))

	var next_cap := float(v_cap["value"])
	var next_tank := float(v_tank["value"])
	if next_tank > next_cap + 1e-4:
		return false

	# Atomic commit
	var biome := BiomeConfig.get_biome(next_biome, _catalog)
	biome_id = next_biome
	pressurized_habitat = bool(biome.get("pressurized_habitat", false))
	exterior_pressure_kpa = float(biome.get("exterior_pressure_kpa", 101.3))
	sink_temp_k = float(biome.get("sink_temp_k", 295.0))
	radiator_flux_w_per_m2 = float(biome.get("radiator_flux_w_per_m2", 0.0))

	architecture_id = next_arch
	crew_count = next_crew
	target_o2_recovery_pct = clampf(float(v_target_o2["value"]), 50.0, STOICHIOMETRIC_CO2_CEILING_PCT)
	o2_tank_capacity_kg = next_cap
	o2_tank_kg = minf(next_tank, next_cap)
	solid_carbon_kg = float(v_c["value"])
	carbon_cartridge_mass_kg = float(v_cart["value"])
	cabin_pressure_kpa = float(v_pres["value"])
	cabin_o2_pct = float(v_o2["value"])
	cabin_co2_ppm = float(v_co2["value"])
	co2_scrubber_power_kw = float(v_scrub["value"])
	vent_valve_open = bool(d["vent_valve_open"])
	fission_enabled = bool(d["fission_enabled"])
	fission_target_kwe = float(v_fiss["value"])
	scram_test_active = bool(d["scram_test_active"])
	radiator_area_m2 = float(v_rad["value"])
	storm_shelter_active = bool(d.get("storm_shelter_active", false)) and pressurized_habitat
	radiation_rate_msv_h = 0.0
	radiation_event_dose_msv = float(v_dose["value"])
	radiation_event_start_h = -1.0 if next_storm_start < 0.0 else next_storm_start
	radiation_event_instance_id = next_event_inst

	_recompute_instantaneous(0.0, true)
	return true


func _parse_finite_float(raw: Variant) -> Dictionary:
	var vt := typeof(raw)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return {"ok": false}
	var f := float(raw)
	if not is_finite(f):
		return {"ok": false}
	return {"ok": true, "value": f}


func _parse_bounded_float(d: Dictionary, key: String, min_v: float, max_v: float) -> Dictionary:
	if not d.has(key):
		return {"ok": false}
	var res := _parse_finite_float(d[key])
	if not res["ok"]:
		return {"ok": false}
	var f := float(res["value"])
	if f < min_v or f > max_v:
		return {"ok": false}
	return {"ok": true, "value": f}


func _parse_finite_int(raw: Variant) -> Dictionary:
	var vt := typeof(raw)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return {"ok": false}
	var f := float(raw)
	if not is_finite(f) or absf(f - round(f)) > 1e-4:
		return {"ok": false}
	return {"ok": true, "value": int(round(f))}
