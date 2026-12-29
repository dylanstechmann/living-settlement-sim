class_name SettlementSim
extends RefCounted

signal state_mutated()

const SAVE_SCHEMA := "living-settlement-sim/save/7"
const SAVE_SCHEMA_V1 := "living-settlement-sim/save/1"
const SAVE_SCHEMA_V2 := "living-settlement-sim/save/2"
const SAVE_SCHEMA_V3 := "living-settlement-sim/save/3"
const SAVE_SCHEMA_V4 := "living-settlement-sim/save/4"
const SAVE_SCHEMA_V5 := "living-settlement-sim/save/5"
const SAVE_SCHEMA_V6 := "living-settlement-sim/save/6"
const SUPPORTED_SAVE_SCHEMAS: Array[String] = [
	"living-settlement-sim/save/1",
	"living-settlement-sim/save/2",
	"living-settlement-sim/save/3",
	"living-settlement-sim/save/4",
	"living-settlement-sim/save/5",
	"living-settlement-sim/save/6",
	"living-settlement-sim/save/7",
]
const CATALOG_PATH := "res://data/catalog.json"
const BASE_FACILITY_LOAD_KW := 0.8
const DOMESTIC_WATER_L_PER_H := 0.5
const MAX_SUBSTEP_H := 0.25

const REQUIRED_SAVE_SECTIONS: Array[String] = [
	"clock",
	"weather",
	"hazards",
	"power_water",
	"hydro",
	"drone_fab",
	"economy",
	"robots",
	"layout",
]

const REQUIRED_SAVE_V2_SECTIONS: Array[String] = [
	"weather_sequence",
	"bio_labs",
	"kitchen",
	"recreation",
	"voice_settings",
	"telemetry_cache",
]

const REQUIRED_SAVE_V3_SECTIONS: Array[String] = [
	"soft_contact",
]

const REQUIRED_SAVE_V4_SECTIONS: Array[String] = [
	"offworld_eclss",
]

const VALID_HYDRO_TINTS: Array[String] = ["healthy", "stressed", "wilted", "burned"]
const VALID_VISUAL_ASSET_TIERS: Array[String] = ["tier1", "tier0"]
const VALID_VOICE_PROVIDER_MODES: Array[String] = [
	"offline_deterministic",
	"browser_webgpu_llm",
	"local_loopback_llm",
]

var clock: SimClock
var weather: WeatherEngine
var hazards: HazardEngine
var power_water: PowerWaterThermalSim
var hydro: HydroponicCropSim
var drone_fab: DroneFabSim
var economy: ResearchEconomySim
var robots: RobotFleetSim
var dialogue: DialogueRouter
var layout: CampusLayoutModel
var bio_labs: BioLabsSim
var kitchen: KitchenSim
var recreation: RecreationAndAnimalsSim
var soft_contact: SoftContactSolverAdapter
var biome_id: String = BiomeConfig.DEFAULT_BIOME_ID
var offworld_eclss: OffWorldEclssSim
var visual_asset_tier: String = "tier1"
var voice_settings: Dictionary = {}

var last_power_self_frac: float = 1.0
var last_water_self_frac: float = 1.0
var last_food_self_frac: float = 1.0
var last_step_summary: Dictionary = {}

var _catalog: Dictionary = {}
var _applied_bonuses: Dictionary = {}
var _layout_blocked_robots: Dictionary = {}
var _suppress_layout_bonus_sync: bool = false
var _weather_sequence_drove_makeup: bool = false


func _default_voice_settings() -> Dictionary:
	return {
		"stt_enabled": false,
		"tts_enabled": false,
		"tts_rate": 1.0,
		"provider_mode": "offline_deterministic",
		"llm_model": "local-instruct",
		"local_endpoint_url": "http://127.0.0.1:11434",
	}


func _load_catalog() -> Dictionary:
	if not FileAccess.file_exists(CATALOG_PATH):
		return {}
	var txt := FileAccess.get_file_as_string(CATALOG_PATH)
	if txt.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(txt)
	if parsed is Dictionary:
		return parsed
	return {}


func _init() -> void:
	_catalog = _load_catalog()
	clock = SimClock.new()
	weather = WeatherEngine.new()
	hazards = HazardEngine.new()
	power_water = PowerWaterThermalSim.new()
	hydro = HydroponicCropSim.new()
	drone_fab = DroneFabSim.new()
	economy = ResearchEconomySim.new()
	robots = RobotFleetSim.new()
	dialogue = DialogueRouter.new()
	layout = CampusLayoutModel.new()
	bio_labs = BioLabsSim.new()
	kitchen = KitchenSim.new()
	recreation = RecreationAndAnimalsSim.new()
	soft_contact = SoftContactSolverAdapter.new()
	biome_id = BiomeConfig.DEFAULT_BIOME_ID
	offworld_eclss = OffWorldEclssSim.new()
	offworld_eclss.configure_for_biome(biome_id, _catalog)
	visual_asset_tier = "tier1"
	voice_settings = _default_voice_settings()

	_applied_bonuses = layout.compute_capacity_bonuses()
	layout.layout_changed.connect(_on_layout_changed)


func get_catalog() -> Dictionary:
	return _catalog


func get_biome_config() -> Dictionary:
	return BiomeConfig.get_biome(biome_id, _catalog)


const LEGACY_CROSS_BIOME_SEQUENCES: Array[String] = [
	"storm_3d_fl",
	"heatwave_3d",
	"mars_dust_72h",
	"lunar_eclipse_24h",
]


func is_weather_sequence_allowed(seq_id: String) -> bool:
	return weather.is_sequence_allowed_for_biome(seq_id, biome_id)


func _sync_weather_side_effects() -> void:
	if _weather_sequence_drove_makeup and weather.active_sequence_id.is_empty():
		power_water.water_makeup_outage = false
		_weather_sequence_drove_makeup = false
	if not weather.is_dust_alert() or biome_id != "martian_lava_tube":
		hazards.clear_hazard("mars_dust_storm")
	var rate := weather.radiation_msv_h() if is_weather_sequence_allowed(weather.active_sequence_id) else 0.0
	offworld_eclss.set_radiation_environment(rate, weather.sequence_start_h, weather.sequence_instance_id)
	offworld_eclss.sync_radiation_hazard(hazards, clock.sim_hours)


func set_weather_regime(regime: String) -> void:
	if WeatherEngine.VALID_REGIMES.has(regime):
		weather.clear_sequence()
	weather.set_regime(regime)
	_sync_weather_side_effects()


func start_weather_sequence(seq_id: String) -> bool:
	if not is_weather_sequence_allowed(seq_id) or not weather.start_sequence(seq_id, clock.sim_hours):
		return false
	# Show the new dose rate and hazard state right away, even while the clock is paused.
	_sync_weather_side_effects()
	return true


func set_biome_scenario(next_biome_id: String) -> Dictionary:
	var clean_id := next_biome_id.strip_edges()
	if not BiomeConfig.is_valid_biome(clean_id):
		return {"ok": false, "error": "unknown_biome", "biome_id": biome_id}
	if clean_id == biome_id:
		# Reselecting a scenario must not reset its running storm, dose, or ECLSS settings.
		return {"ok": true, "biome_id": biome_id, "biome": get_biome_config(), "eclss": offworld_eclss.get_state_summary()}

	var prev_biome := BiomeConfig.get_biome(biome_id, _catalog)
	var prev_pressurized := bool(prev_biome.get("pressurized_habitat", false))

	biome_id = clean_id
	var biome := BiomeConfig.get_biome(biome_id, _catalog)
	var next_pressurized := bool(biome.get("pressurized_habitat", false))

	offworld_eclss.configure_for_biome(biome_id, _catalog)
	power_water.last_fission_kw = offworld_eclss.fission_output_kwe

	sync_layout_bonuses()
	var extra_batt := float(_applied_bonuses.get("extra_battery_kwh", 0.0))
	var prev_cap := maxf(1.0, power_water.battery_capacity_kwh)
	var soc_ratio := clampf(power_water.battery_soc_kwh / prev_cap, 0.0, 1.0)
	var floor_ratio := clampf(power_water.battery_floor_kwh / prev_cap, 0.0, 0.5)
	var base_batt := maxf(1.0, float(biome.get("battery_buffer_kwh", 140.0)))
	power_water.battery_capacity_kwh = base_batt + extra_batt
	power_water.battery_soc_kwh = clampf(soc_ratio * power_water.battery_capacity_kwh, 0.0, power_water.battery_capacity_kwh)
	power_water.battery_floor_kwh = clampf(floor_ratio * power_water.battery_capacity_kwh, 0.0, power_water.battery_capacity_kwh)

	var active_seq := weather.active_sequence_id
	var stale_weather := (
		not is_weather_sequence_allowed(active_seq)
		or (prev_pressurized != next_pressurized and weather.regime != "clear")
	)
	if stale_weather:
		weather.clear_sequence()

	for hid in OffWorldEclssSim.ECLSS_HAZARD_IDS:
		hazards.clear_hazard(hid)
	_sync_weather_side_effects()

	return {
		"ok": true,
		"biome_id": biome_id,
		"biome": biome,
		"eclss": offworld_eclss.get_state_summary(),
	}


func set_visual_asset_tier(tier: String) -> String:
	var clean := tier.strip_edges().to_lower()
	if clean == "tier0" or clean == "0" or clean == "blockout":
		visual_asset_tier = "tier0"
	else:
		visual_asset_tier = "tier1"
	return visual_asset_tier


func _on_layout_changed(_dirty_chunks: Array) -> void:
	if _suppress_layout_bonus_sync:
		return
	sync_layout_bonuses()
	_sync_robot_corridor_blocks(clock.sim_hours)


## Applies exact delta between current CampusLayoutModel capacity bonuses and previously applied bonuses
## so adding, resizing, or removing buildables never compounds or drifts, and preserves manual overrides.
func sync_layout_bonuses() -> Dictionary:
	var bonuses := layout.compute_capacity_bonuses()

	var d_solar := float(bonuses.get("extra_solar_kw", 0.0)) - float(_applied_bonuses.get("extra_solar_kw", 0.0))
	var d_batt := float(bonuses.get("extra_battery_kwh", 0.0)) - float(_applied_bonuses.get("extra_battery_kwh", 0.0))
	var d_cistern := float(bonuses.get("extra_cistern_l", 0.0)) - float(_applied_bonuses.get("extra_cistern_l", 0.0))
	var d_hvac := float(bonuses.get("hvac_cooling_kw", 0.0)) - float(_applied_bonuses.get("hvac_cooling_kw", 0.0))
	var d_racks := int(bonuses.get("grow_rack_count", 0)) - int(_applied_bonuses.get("grow_rack_count", 0))
	var d_printers := int(bonuses.get("printer_count", 0)) - int(_applied_bonuses.get("printer_count", 0))

	if not is_zero_approx(d_solar):
		power_water.solar_peak_kw = maxf(0.0, power_water.solar_peak_kw + d_solar)
	if not is_zero_approx(d_batt):
		power_water.battery_capacity_kwh = maxf(1.0, power_water.battery_capacity_kwh + d_batt)
		power_water.battery_soc_kwh = minf(power_water.battery_soc_kwh, power_water.battery_capacity_kwh)
	if not is_zero_approx(d_cistern):
		power_water.water_tank_capacity_l = maxf(1.0, power_water.water_tank_capacity_l + d_cistern)
		power_water.water_cistern_l = minf(power_water.water_cistern_l, power_water.water_tank_capacity_l)
	if not is_zero_approx(d_hvac):
		power_water.base_hvac_cooling_kw = maxf(0.0, power_water.base_hvac_cooling_kw + d_hvac)
	if d_racks != 0:
		hydro.rack_count = maxi(0, hydro.rack_count + d_racks)
	if d_printers != 0:
		drone_fab.printer_count = maxi(0, drone_fab.printer_count + d_printers)

	_applied_bonuses = bonuses.duplicate(true)
	return bonuses


## Feeds CampusLayoutModel corridor obstructions into RobotFleetSim while preserving
## any externally injected visual NavMesh blocks from RobotVisual3D.
func _sync_robot_corridor_blocks(now_h: float) -> void:
	for rid in robots.get_robot_ids():
		var r: Dictionary = robots.robots[rid]
		var task := str(r.get("current_task", "idle"))
		var cur_zone := str(r.get("zone", "central_atrium"))
		var tgt_zone := str(r.get("target_zone", cur_zone))
		var wants_route := (task != "idle") and (task != "follow_player") and (not tgt_zone.is_empty()) and (cur_zone != tgt_zone)

		if wants_route and layout.check_corridor_blocked(cur_zone, tgt_zone):
			var reason := layout.get_blocking_reason(cur_zone, tgt_zone)
			robots.set_robot_path_blocked(rid, true, reason, hazards, now_h)
			_layout_blocked_robots[rid] = true
		elif _layout_blocked_robots.has(rid):
			robots.set_robot_path_blocked(rid, false, "", hazards, now_h)
			_layout_blocked_robots.erase(rid)


func place_buildable(
	type_id: String,
	level: String,
	pos: Vector3,
	rot_y: float,
	scale: Vector3 = Vector3.ONE,
	player_pos: Vector3 = Vector3(0.0, 9999.0, 0.0)
) -> Dictionary:
	return layout.place_item(type_id, level, pos, rot_y, scale, economy, player_pos)


func move_or_resize_buildable(
	instance_id: String,
	pos: Vector3,
	rot_y: float,
	scale: Vector3,
	player_pos: Vector3 = Vector3(0.0, 9999.0, 0.0)
) -> Dictionary:
	return layout.move_or_resize_item(instance_id, pos, rot_y, scale, player_pos)


func remove_buildable(instance_id: String) -> Dictionary:
	return layout.remove_item(instance_id)


func send_robot_message(robot_id: String, text: String) -> Dictionary:
	return dialogue.handle_message(robot_id, text, {"sim": self})


func fabricate_covering(covering_id: String) -> Dictionary:
	return robots.fabricate_covering(covering_id, economy, power_water, clock.sim_hours)


func fabricate_humanoid(
	display_name: String = "",
	archetype: String = "standard_anthro",
	role_focus: String = "general"
) -> Dictionary:
	return robots.fabricate_humanoid(display_name, archetype, role_focus, economy, power_water)


func decommission_humanoid(robot_id: String) -> Dictionary:
	var res := robots.decommission_humanoid(robot_id, hazards)
	if bool(res.get("ok", false)):
		_layout_blocked_robots.erase(robot_id)
	return res


func set_robot_covering_opacity(robot_id: String, opacity: float) -> Dictionary:
	return robots.set_robot_covering_opacity(robot_id, opacity)


func set_robot_task(robot_id: String, task_id: String, disable_auto: bool = false) -> Dictionary:
	var res := robots.set_robot_task(robot_id, task_id, disable_auto)
	if bool(res.get("ok", false)):
		state_mutated.emit()
	return res


func set_robot_auto_assign(robot_id: String, enabled: bool) -> Dictionary:
	var res := robots.set_robot_auto_assign(robot_id, enabled)
	if bool(res.get("ok", false)):
		state_mutated.emit()
	return res


func set_robot_pigments(robot_id: String, iris_pigment: String, hair_pigment: String) -> Dictionary:
	var res := robots.set_robot_pigments(robot_id, iris_pigment, hair_pigment)
	if bool(res.get("ok", false)):
		state_mutated.emit()
	return res


func run_humanoid_experiment(robot_id: String, experiment_id: String) -> Dictionary:
	var biome := get_biome_config()
	var gravity_g := clampf(float(biome.get("gravity_scale", 1.0)), 0.05, 3.0)
	var res := robots.run_humanoid_experiment(robot_id, experiment_id, biome_id, gravity_g, clock.sim_hours)
	if bool(res.get("ok", false)):
		var run_d: Dictionary = res.get("run", {})
		var alert_msg := ""
		if bool(run_d.get("thermal_throttle", false)):
			var r := robots.get_robot(robot_id)
			var rname := str(r.get("name", robot_id))
			var temp_c := float(r.get("motor_temp_c", 75.0))
			var sev := "red" if temp_c >= RobotFleetSim.OVERHEAT_RED_C else "amber"
			alert_msg = "%s thermal throttle triggered during %s (%.1f C)" % [
				rname,
				str(run_d.get("experiment_id", experiment_id)),
				temp_c,
			]
			hazards.raise_hazard(
				"robot_overheat_%s" % robot_id,
				sev,
				str(r.get("zone", "robot_workshop")),
				alert_msg,
				clock.sim_hours
			)
		res["alert"] = alert_msg
		state_mutated.emit()
	return res


func run_diaper_test_cycle() -> Dictionary:
	var res := bio_labs.run_diaper_test_cycle(hazards, clock.sim_hours)
	var rp := maxf(0.0, float(res.get("research_points_gained", 0.0)))
	if rp > 0.0:
		economy.research_points += rp
	return res


func perform_lift_set(reps: int) -> Dictionary:
	return recreation.perform_lift_set(reps, kitchen, hazards, clock.sim_hours)


func cook_meals(count: int) -> Dictionary:
	var p_frac := 0.0 if power_water.breaker_tripped else 1.0
	return kitchen.cook_meals(count, hydro, p_frac)


func consume_meal() -> Dictionary:
	return kitchen.consume_meal(economy)


func feed_animals() -> Dictionary:
	return recreation.feed_animals(kitchen)


func get_closed_loop_autonomy_pct() -> float:
	return economy.compute_closed_loop_autonomy_pct(
		last_power_self_frac,
		last_water_self_frac,
		last_food_self_frac
	)


func step_real_dt(dt: float) -> Dictionary:
	sync_layout_bonuses()
	_sync_robot_corridor_blocks(clock.sim_hours)

	var start_h := clock.sim_hours
	var dt_h := clock.step_real_dt(dt)
	if dt_h <= 0.0:
		return {
			"elapsed_hours": 0.0,
			"steps": 0,
			"sim_hours": clock.sim_hours,
		}

	var remaining := dt_h
	var cur_h := start_h
	var steps := 0
	var summary := {}
	while remaining > 1e-9:
		var sub_dt := minf(MAX_SUBSTEP_H, remaining)
		cur_h += sub_dt
		summary = _advance_subsystems(sub_dt, cur_h)
		remaining -= sub_dt
		steps += 1

	summary["elapsed_hours"] = dt_h
	summary["steps"] = steps
	summary["sim_hours"] = clock.sim_hours
	last_step_summary = summary
	return summary


func step_hours(dt_h: float) -> Dictionary:
	sync_layout_bonuses()
	_sync_robot_corridor_blocks(clock.sim_hours)
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return {
			"elapsed_hours": 0.0,
			"steps": 0,
			"sim_hours": clock.sim_hours,
		}

	var remaining := dt_h
	var steps := 0
	var summary := {}
	while remaining > 1e-9:
		var sub_dt := minf(MAX_SUBSTEP_H, remaining)
		clock.sim_hours += sub_dt
		summary = _advance_subsystems(sub_dt, clock.sim_hours)
		remaining -= sub_dt
		steps += 1

	summary["elapsed_hours"] = dt_h
	summary["steps"] = steps
	summary["sim_hours"] = clock.sim_hours
	last_step_summary = summary
	return summary


func fast_forward(hours: float, stop_on_event: bool = true) -> Dictionary:
	sync_layout_bonuses()
	var cancelled_followers := robots.on_fast_forward_started()
	_sync_robot_corridor_blocks(clock.sim_hours)

	var pre_existing_red_ids: Dictionary = {}
	for hid in hazards.active_hazards.keys():
		var entry: Dictionary = hazards.active_hazards[hid]
		if str(entry.get("severity", "")) == "red":
			pre_existing_red_ids[str(hid)] = true

	var interrupt_state := {
		"hazard_id": "",
		"reason": "",
	}

	var step_cb := func(dt_h: float, now_h: float) -> String:
		_advance_subsystems(dt_h, now_h)
		if stop_on_event:
			# Allow previously existing red hazards that cleared and later re-appeared to interrupt
			var cleared_keys: Array[String] = []
			for existing_id in pre_existing_red_ids.keys():
				if not hazards.active_hazards.has(existing_id) or str(hazards.active_hazards[existing_id].get("severity", "")) != "red":
					cleared_keys.append(str(existing_id))
			for ck in cleared_keys:
				pre_existing_red_ids.erase(ck)

			for hid in hazards.active_hazards.keys():
				var h_entry: Dictionary = hazards.active_hazards[hid]
				if str(h_entry.get("severity", "")) == "red" and not pre_existing_red_ids.has(str(hid)):
					interrupt_state["hazard_id"] = str(hid)
					interrupt_state["reason"] = str(h_entry.get("message", str(hid)))
					return "interrupt"
		return ""

	var ff_res := clock.fast_forward(hours, step_cb)
	return {
		"requested_hours": float(ff_res.get("requested_hours", 0.0)),
		"elapsed_hours": float(ff_res.get("elapsed_hours", 0.0)),
		"steps": int(ff_res.get("steps", 0)),
		"interrupted": bool(ff_res.get("interrupted", false)),
		"interrupt_hazard_id": str(interrupt_state["hazard_id"]),
		"interrupt_reason": str(interrupt_state["reason"]),
		"cancelled_followers": cancelled_followers,
		"start_hours": float(ff_res.get("start_hours", 0.0)),
		"end_hours": float(ff_res.get("end_hours", clock.sim_hours)),
	}


func _advance_subsystems(dt_h: float, now_h: float) -> Dictionary:
	var bonuses := sync_layout_bonuses()
	_sync_robot_corridor_blocks(now_h)

	# Multi-day weather sequence propagation (Review Focus #5):
	# Drive power_water.water_makeup_outage ONLY while a sequence is active, preserving manual overrides otherwise.
	var had_active_seq := not weather.active_sequence_id.is_empty()
	if not is_weather_sequence_allowed(weather.active_sequence_id):
		weather.clear_sequence()
	# Integrate the elapsed interval before step_sequence changes phases or clears it.
	var outside_dose_msv := weather.radiation_dose_msv(now_h - dt_h, now_h)
	var weather_seq_res := weather.step_sequence(now_h)
	if bool(weather_seq_res.get("active", false)):
		power_water.water_makeup_outage = bool(weather_seq_res.get("water_makeup_outage", false))
		_weather_sequence_drove_makeup = true
	elif had_active_seq or _weather_sequence_drove_makeup:
		power_water.water_makeup_outage = false
		_weather_sequence_drove_makeup = false

	if weather.is_dust_alert():
		hazards.raise_hazard(
			"mars_dust_storm",
			"amber",
			"surface_yard",
			"Martian regional dust storm active (wind %.0f kph, solar %.0f%%); surface deliveries delayed." % [
				weather.wind_kph(),
				weather.regime_solar_factor() * 100.0,
			],
			now_h
		)
	else:
		hazards.clear_hazard("mars_dust_storm")

	var biome := BiomeConfig.get_biome(biome_id, _catalog)
	var is_offworld := bool(biome.get("pressurized_habitat", false))

	var hour_of_day := fposmod(now_h, 24.0)
	var hydro_kw := hydro.compute_electrical_load_kw(hour_of_day, dt_h)
	var drone_kw := drone_fab.compute_electrical_load_kw()
	var robot_charge_kw := robots.compute_charging_load_kw(dt_h)
	var econ_kw := economy.compute_electrical_load_kw()
	var bio_kw := bio_labs.compute_electrical_load_kw()
	var kitchen_kw := kitchen.compute_electrical_load_kw()
	var aux_kw := float(bonuses.get("aux_power_kw", 0.0))
	var eclss_kw := 0.0
	var external_fission_kw := 0.0
	var biome_solar_mult := 1.0
	if is_offworld:
		offworld_eclss.set_radiation_environment(
			weather.radiation_msv_h(),
			weather.sequence_start_h,
			weather.sequence_instance_id
		)
		offworld_eclss.step_hours(0.0, 0.0, not power_water.breaker_tripped, null, now_h)
		external_fission_kw = offworld_eclss.fission_output_kwe
		eclss_kw = offworld_eclss.eclss_power_kw
		biome_solar_mult = float(biome.get("solar_multiplier", 1.0))

	var hydro_water_l := hydro.compute_water_demand_l(dt_h)
	var bio_water_l := bio_labs.compute_water_demand_l(dt_h)
	var kitchen_water_l := kitchen.compute_water_demand_l(dt_h)
	var rec_water_l := recreation.compute_water_demand_l(dt_h)
	var loads := {
		"base_kw": BASE_FACILITY_LOAD_KW + aux_kw + kitchen_kw,
		"hydro_kw": hydro_kw,
		"drone_kw": drone_kw,
		"robot_kw": robot_charge_kw,
		"lab_kw": econ_kw + bio_kw,
		"eclss_kw": eclss_kw,
		"water_l": hydro_water_l + bio_water_l + kitchen_water_l + rec_water_l + DOMESTIC_WATER_L_PER_H * dt_h,
	}

	var pw_res := power_water.step_hours(
		dt_h,
		loads,
		weather,
		hazards,
		now_h,
		external_fission_kw,
		biome_solar_mult
	)
	var power_frac := float(pw_res.get("power_available_frac", 1.0))
	var water_frac := float(pw_res.get("water_available_frac", 1.0))

	var eclss_res: Dictionary = {}
	if is_offworld:
		var served_kw_tick := float(pw_res.get("served_kwh", 0.0)) / maxf(1e-6, dt_h)
		var external_heat_kw := maxf(0.0, served_kw_tick - eclss_kw)
		eclss_res = offworld_eclss.step_hours(dt_h, external_heat_kw, not power_water.blackout_active, hazards, now_h, outside_dose_msv)
	else:
		eclss_res = offworld_eclss.step_hours(dt_h, 0.0, true, hazards, now_h)

	var hydro_res := hydro.step_hours(dt_h, hour_of_day, power_frac, water_frac, hazards, now_h)
	var robot_res := robots.step_hours(dt_h, power_frac, hydro, drone_fab, hazards, now_h)

	# Autonomous fleet scheduler & covering specialization bonuses (M9)
	var crop_need := 0.0
	if hydro.rack_count > 0:
		crop_need = clampf(
			(100.0 - hydro.crop_health_pct) / 40.0 + (hydro.grime_pct / 80.0) + 0.25,
			0.0,
			1.0
		)
	var batt_frac := power_water.battery_soc_kwh / maxf(1.0, power_water.battery_capacity_kwh)
	var cistern_frac := power_water.water_cistern_l / maxf(1.0, power_water.water_tank_capacity_l)
	var pw_need := clampf(
		maxf(1.0 - batt_frac, 1.0 - cistern_frac)
		+ (0.35 if power_water.subsurface_temp_c >= 26.0 else 0.0)
		+ (0.45 if drone_fab.maintenance_needed else 0.0)
		+ 0.15,
		0.0,
		1.0
	)
	var bioprint_active := not str(bio_labs.bioprinting.get("active_batch", "")).is_empty() or bool(bio_labs.regen.get("assay_active", false))
	var fab_active := not drone_fab.active_job.is_empty() or not drone_fab.job_queue.is_empty()
	var max_animal_hunger := 0.0
	for a_entry in recreation.animals:
		max_animal_hunger = maxf(max_animal_hunger, float((a_entry as Dictionary).get("hunger_pct", 0.0)))
	var surface_need := clampf(
		(max_animal_hunger / 100.0) * 0.65 + (economy.surface_stealth_risk_pct / 100.0) * 0.35 + 0.15,
		0.0,
		1.0
	)
	var storm_active := (weather.regime in ["convective_storm", "hurricane_squall", "dust_storm"]) or weather.is_dust_alert() or weather.radiation_msv_h() > 0.0
	var settlement_needs := {
		"crop_need": crop_need,
		"power_water_need": pw_need,
		"bioprint_active": bioprint_active,
		"fab_active": fab_active,
		"surface_need": surface_need,
		"biome_id": biome_id,
		"storm_active": storm_active,
		"power_available_frac": power_frac,
		"_already_stepped_in_substep": true,
	}
	var auto_res := robots.step_autonomous_fleet(dt_h, settlement_needs)
	robots.sync_fleet_hazards(hazards, now_h)

	var auto_crop_bonus := float(auto_res.get("crop_health_bonus_per_h", 0.0))
	if auto_crop_bonus > 0.0 and hydro.rack_count > 0 and hydro.crop_health_pct > 5.0:
		hydro.apply_cleaning(minf(4.0, auto_crop_bonus * 1.2) * dt_h)
		if hydro.crop_health_pct < 100.0:
			hydro.crop_health_pct = clampf(hydro.crop_health_pct + minf(1.8, auto_crop_bonus * 0.45) * dt_h, 0.0, 100.0)
			hydro_res["crop_health_pct"] = hydro.crop_health_pct

	var auto_pw_repair := float(auto_res.get("power_water_repair_per_h", 0.0))
	if auto_pw_repair > 0.0:
		if power_water.subsurface_temp_c > 22.5:
			power_water.subsurface_temp_c = maxf(22.5, power_water.subsurface_temp_c - minf(0.4, auto_pw_repair * 0.12) * dt_h)
		if not power_water.water_makeup_outage and power_water.water_cistern_l < power_water.water_tank_capacity_l:
			power_water.water_cistern_l = clampf(
				power_water.water_cistern_l + minf(0.6, auto_pw_repair * 0.25) * dt_h,
				0.0,
				power_water.water_tank_capacity_l
			)
		if not drone_fab.maintenance_needed and drone_fab.wear_hours > 0.0:
			drone_fab.wear_hours = maxf(0.0, drone_fab.wear_hours - minf(0.25, auto_pw_repair * 0.10) * dt_h)

	var auto_fab_boost := maxf(0.0, float(auto_res.get("fab_speed_mult", 1.0)) - 1.0)
	var tend_boost := clampf(float(robot_res.get("drone_tending_boost", 0.0)) + auto_fab_boost, 0.0, 2.0)
	var drone_res := drone_fab.step_hours(dt_h, power_frac, tend_boost, hazards, now_h)

	var robot_bio_boost := float(robot_res.get("research_rate_bonus", 0.0))
	var auto_bio_boost := maxf(0.0, float(auto_res.get("bioprint_speed_mult", 1.0)) - 1.0)
	var bio_step_boost := clampf(robot_bio_boost + auto_bio_boost, 0.0, 2.0)
	var bio_res := bio_labs.step_hours(dt_h, power_frac, water_frac, bio_step_boost, hazards, now_h)
	var auto_sterility_bonus := float(auto_res.get("bioprint_sterility_bonus_per_h", 0.0))
	if auto_sterility_bonus > 0.0 and bool(bio_labs.bioprinting.get("sterile_hood_on", false)) and power_frac >= 0.3:
		bio_labs.bioprinting["sterility_pct"] = clampf(
			float(bio_labs.bioprinting.get("sterility_pct", 100.0)) + minf(6.0, auto_sterility_bonus) * dt_h,
			0.0,
			100.0
		)
	if bool(bio_res.get("anthro_skin_completed", false)):
		var skin_grant := robots.grant_bioprinted_skin_construct(bio_res.get("anthro_skin_metrics", {}))
		bio_res["anthro_skin_grant"] = skin_grant

	var robot_kitchen_h := float(robot_res.get("kitchen_work_h", 0.0))
	var kitchen_res := kitchen.step_hours(dt_h, power_frac, water_frac, hydro, economy, robot_kitchen_h, hazards, now_h)

	var robot_animal_h := float(robot_res.get("animal_training_h", 0.0))
	var robot_sports_h := float(robot_res.get("recreation_h", 0.0))
	var robot_gym_h := float(robot_res.get("strength_training_h", 0.0))
	var rec_res := recreation.step_hours(dt_h, weather, kitchen, robot_animal_h, robot_sports_h, robot_gym_h, hazards, now_h)
	var auto_animal_care := float(auto_res.get("animal_care_bonus_per_h", 0.0))
	if auto_animal_care > 0.0:
		for a_care in recreation.animals:
			var ad: Dictionary = a_care
			if bool(ad.get("sheltered", true)):
				ad["mood_pct"] = clampf(float(ad.get("mood_pct", 85.0)) + minf(3.0, auto_animal_care * 0.6) * dt_h, 0.0, 100.0)
				ad["hydration_pct"] = clampf(float(ad.get("hydration_pct", 95.0)) + minf(2.0, auto_animal_care * 0.4) * dt_h, 0.0, 100.0)

	var total_research_bonus := robot_bio_boost + float(bonuses.get("research_rate_bonus", 0.0))
	var econ_res := economy.step_hours(dt_h, now_h, weather, hazards, power_frac, total_research_bonus)

	var bio_rp := maxf(0.0, float(bio_res.get("research_points_gained", 0.0)))
	if bio_rp > 0.0:
		economy.research_points += bio_rp
		econ_res["research_points"] = economy.research_points
		econ_res["research_points_gained"] = float(econ_res.get("research_points_gained", 0.0)) + bio_rp

	# Credit delivered physical consumables into their owning subsystems
	var delivered_units: Dictionary = econ_res.get("delivered_units", {})
	if delivered_units.has("fuel_drums"):
		power_water.generator_fuel_l += maxf(0.0, float(delivered_units["fuel_drums"]))
	if delivered_units.has("filament_pla_spools"):
		drone_fab.pla_spool_g += maxf(0.0, float(delivered_units["filament_pla_spools"]))
	if delivered_units.has("filament_petg_spools"):
		drone_fab.petg_spool_g += maxf(0.0, float(delivered_units["filament_petg_spools"]))
	if delivered_units.has("salt_a_bags"):
		hydro.salt_a_kg += maxf(0.0, float(delivered_units["salt_a_bags"]))
	if delivered_units.has("salt_b_bags"):
		hydro.salt_b_kg += maxf(0.0, float(delivered_units["salt_b_bags"]))

	# Keep economy mirror aligned with physical consumable balances
	economy.consumable_stocks["fuel_drums"] = power_water.generator_fuel_l
	economy.consumable_stocks["filament_pla_spools"] = drone_fab.pla_spool_g
	economy.consumable_stocks["filament_petg_spools"] = drone_fab.petg_spool_g
	economy.consumable_stocks["salt_a_bags"] = hydro.salt_a_kg
	economy.consumable_stocks["salt_b_bags"] = hydro.salt_b_kg

	# Update closed-loop autonomy telemetry fractions
	var demand_kwh := float(pw_res.get("demand_kwh", 0.0))
	var served_kwh := float(pw_res.get("served_kwh", 0.0))
	var gen_kwh := float(pw_res.get("gen_kwh", 0.0))
	if demand_kwh > 1e-6:
		last_power_self_frac = clampf((served_kwh - gen_kwh) / demand_kwh, 0.0, 1.0)
	else:
		last_power_self_frac = 0.0 if power_water.breaker_tripped else 1.0
	last_water_self_frac = clampf(water_frac, 0.0, 1.0)
	last_food_self_frac = clampf((float(hydro.rack_count) / 4.0) * (hydro.crop_health_pct / 100.0), 0.0, 1.0)

	return {
		"biome_id": biome_id,
		"weather_sequence": weather_seq_res,
		"power_water": pw_res,
		"offworld_eclss": eclss_res,
		"hydro": hydro_res,
		"robots": robot_res,
		"autonomous_fleet": auto_res,
		"drone_fab": drone_res,
		"bio_labs": bio_res,
		"kitchen": kitchen_res,
		"recreation": rec_res,
		"economy": econ_res,
		"autonomy_pct": get_closed_loop_autonomy_pct(),
	}


# ==============================================================================
# Strict Deterministic Atomic JSON Save / Load (Review Focus #5)
# ==============================================================================

func serialize_save_json() -> String:
	return JSON.stringify(to_save_dict(), "  ", true)


func to_save_dict() -> Dictionary:
	var saved_hazards: Dictionary = {}
	var h_keys: Array[String] = []
	for hk in hazards.active_hazards.keys():
		h_keys.append(str(hk))
	h_keys.sort()
	for hk in h_keys:
		var he: Dictionary = hazards.active_hazards[hk]
		saved_hazards[hk] = {
			"id": str(he.get("id", hk)),
			"severity": str(he.get("severity", "amber")),
			"zone": str(he.get("zone", "")),
			"message": str(he.get("message", "")),
			"timestamp_h": float(he.get("timestamp_h", 0.0)),
		}

	var saved_stocks: Dictionary = {}
	var s_keys: Array[String] = []
	for sk in economy.consumable_stocks.keys():
		s_keys.append(str(sk))
	s_keys.sort()
	for sk in s_keys:
		saved_stocks[sk] = float(economy.consumable_stocks[sk])

	var saved_deliveries: Array = []
	for order in economy.pending_deliveries:
		saved_deliveries.append({
			"item_id": str(order.get("item_id", "")),
			"qty": int(order.get("qty", 0)),
			"pack_units": float(order.get("pack_units", 1.0)),
			"units_total": float(order.get("units_total", 0.0)),
			"cost_usd": float(order.get("cost_usd", 0.0)),
			"ordered_at_h": float(order.get("ordered_at_h", 0.0)),
			"eta_h": float(order.get("eta_h", 0.0)),
			"remaining_h": float(order.get("remaining_h", 0.0)),
			"weather_delayed": bool(order.get("weather_delayed", false)),
		})

	var saved_milestones: Array[String] = []
	for m_id in economy.completed_milestones:
		saved_milestones.append(str(m_id))

	var saved_queue: Array = []
	for job in drone_fab.job_queue:
		saved_queue.append(_serialize_drone_job(job))

	var saved_completed: Array = []
	for part in drone_fab.completed_parts:
		if part is Dictionary:
			var pd: Dictionary = part
			saved_completed.append({
				"part_id": str(pd.get("part_id", "")),
				"material": str(pd.get("material", "pla")),
				"mass_g": float(pd.get("mass_g", 0.0)),
				"spc_passed": bool(pd.get("spc_passed", true)),
				"completed_at_h": float(pd.get("completed_at_h", 0.0)),
			})

	var payload := {
		"schema": SAVE_SCHEMA,
		"clock": {
			"sim_hours": float(clock.sim_hours),
			"speed_scale": float(clock.speed_scale),
			"paused": bool(clock.paused),
			"last_nonzero_speed": float(clock._last_nonzero_speed),
		},
		"weather": {
			"regime": str(weather.regime),
		},
		"weather_sequence": {
			"active_sequence_id": str(weather.active_sequence_id),
			"sequence_instance_id": int(weather.sequence_instance_id),
			"sequence_start_h": float(weather.sequence_start_h),
			"sequence_elapsed_h": float(weather.sequence_elapsed_h),
			"sequence_duration_h": float(weather.sequence_duration_h),
		},
		"hazards": {
			"active_hazards": saved_hazards,
		},
		"power_water": {
			"battery_capacity_kwh": float(power_water.battery_capacity_kwh),
			"battery_soc_kwh": float(power_water.battery_soc_kwh),
			"battery_floor_kwh": float(power_water.battery_floor_kwh),
			"enforce_floor_protection": bool(power_water.enforce_floor_protection),
			"generator_enabled": bool(power_water.generator_enabled),
			"generator_fuel_l": float(power_water.generator_fuel_l),
			"generator_rated_kw": float(power_water.generator_rated_kw),
			"generator_fuel_rate_l_per_kwh": float(power_water.generator_fuel_rate_l_per_kwh),
			"fuel_price_usd_per_l": float(power_water.fuel_price_usd_per_l),
			"water_tank_capacity_l": float(power_water.water_tank_capacity_l),
			"water_cistern_l": float(power_water.water_cistern_l),
			"water_reserve_l": float(power_water.water_reserve_l),
			"water_makeup_outage": bool(power_water.water_makeup_outage),
			"subsurface_temp_c": float(power_water.subsurface_temp_c),
			"breaker_tripped": bool(power_water.breaker_tripped),
			"solar_peak_kw": float(power_water.solar_peak_kw),
			"bus_max_kw": float(power_water.bus_max_kw),
			"battery_discharge_efficiency": float(power_water.battery_discharge_efficiency),
			"base_hvac_cooling_kw": float(power_water.base_hvac_cooling_kw),
			"base_water_makeup_l_per_h": float(power_water.base_water_makeup_l_per_h),
		},
		"hydro": {
			"ppfd_umol": float(hydro.ppfd_umol),
			"photoperiod_h": float(hydro.photoperiod_h),
			"target_temp_c": float(hydro.target_temp_c),
			"target_rh_pct": float(hydro.target_rh_pct),
			"irrigation_l_per_h": float(hydro.irrigation_l_per_h),
			"salt_ec_ms": float(hydro.salt_ec_ms),
			"co2_ppm": float(hydro.co2_ppm),
			"dehumidifier_on": bool(hydro.dehumidifier_on),
			"breaker_override_bypass": bool(hydro.breaker_override_bypass),
			"rack_count": int(hydro.rack_count),
			"actual_temp_c": float(hydro.actual_temp_c),
			"actual_rh_pct": float(hydro.actual_rh_pct),
			"vpd_kpa": float(hydro.vpd_kpa),
			"crop_health_pct": float(hydro.crop_health_pct),
			"biomass_kg": float(hydro.biomass_kg),
			"harvested_food_kg": float(hydro.harvested_food_kg),
			"salt_a_kg": float(hydro.salt_a_kg),
			"salt_b_kg": float(hydro.salt_b_kg),
			"grime_pct": float(hydro.grime_pct),
			"visual_tint_state": str(hydro.visual_tint_state),
		},
		"drone_fab": {
			"printer_count": int(drone_fab.printer_count),
			"active_job": {} if drone_fab.active_job.is_empty() else _serialize_drone_job(drone_fab.active_job),
			"job_queue": saved_queue,
			"completed_parts": saved_completed,
			"pla_spool_g": float(drone_fab.pla_spool_g),
			"petg_spool_g": float(drone_fab.petg_spool_g),
			"spc_pass_count": int(drone_fab.spc_pass_count),
			"spc_reject_count": int(drone_fab.spc_reject_count),
			"maintenance_needed": bool(drone_fab.maintenance_needed),
			"wear_hours": float(drone_fab.wear_hours),
			"weekly_fab_hours_used": float(drone_fab.weekly_fab_hours_used),
			"weekly_fab_hours_cap": float(drone_fab.weekly_fab_hours_cap),
		},
		"economy": {
			"cash_usd": float(economy.cash_usd),
			"total_capex_usd": float(economy.total_capex_usd),
			"total_opex_usd": float(economy.total_opex_usd),
			"total_revenue_usd": float(economy.total_revenue_usd),
			"satellite_internet_online": bool(economy.satellite_internet_online),
			"satellite_bill_usd_per_30d": float(economy.satellite_bill_usd_per_30d),
			"billing_period_hours": float(economy.billing_period_hours),
			"hours_since_last_bill": float(economy.hours_since_last_bill),
			"sat_bill_unpaid": bool(economy.sat_bill_unpaid),
			"sat_suspended_hours": float(economy.sat_suspended_hours),
			"surface_stealth_risk_pct": float(economy.surface_stealth_risk_pct),
			"stealth_decay_pct_per_hour": float(economy.stealth_decay_pct_per_hour),
			"consumable_stocks": saved_stocks,
			"pending_deliveries": saved_deliveries,
			"completed_milestones": saved_milestones,
			"research_points": float(economy.research_points),
			"research_rate_per_hour": float(economy.research_rate_per_hour),
			"completed_freelance_count": int(economy.completed_freelance_count),
			"total_freelance_hours": float(economy.total_freelance_hours),
			"completed_gig_count": int(economy.completed_gig_count),
			"total_gig_hours": float(economy.total_gig_hours),
		},
		"robots": robots.to_save_dict(),
		"layout": layout.to_save_dict(),
		"bio_labs": bio_labs.to_save_dict(),
		"kitchen": kitchen.to_save_dict(),
		"recreation": recreation.to_save_dict(),
		"soft_contact": soft_contact.to_save_dict(),
		"biome_id": str(biome_id),
		"offworld_eclss": offworld_eclss.to_save_dict(),
		"visual_asset_tier": str(visual_asset_tier),
		"voice_settings": _serialize_voice_settings(),
		"telemetry_cache": {
			"last_power_self_frac": float(last_power_self_frac),
			"last_water_self_frac": float(last_water_self_frac),
			"last_food_self_frac": float(last_food_self_frac),
		},
	}

	return payload


func _serialize_voice_settings() -> Dictionary:
	var defaults := _default_voice_settings()
	return {
		"stt_enabled": bool(voice_settings.get("stt_enabled", defaults["stt_enabled"])),
		"tts_enabled": bool(voice_settings.get("tts_enabled", defaults["tts_enabled"])),
		"tts_rate": float(voice_settings.get("tts_rate", defaults["tts_rate"])),
		"provider_mode": str(voice_settings.get("provider_mode", defaults["provider_mode"])),
		"llm_model": str(voice_settings.get("llm_model", defaults["llm_model"])),
		"local_endpoint_url": str(voice_settings.get("local_endpoint_url", defaults["local_endpoint_url"])),
	}


func _serialize_drone_job(job: Dictionary) -> Dictionary:
	return {
		"part_id": str(job.get("part_id", "")),
		"progress_pct": float(job.get("progress_pct", 0.0)),
		"material": str(job.get("material", "pla")),
		"mass_g": float(job.get("mass_g", 0.0)),
		"print_s": float(job.get("print_s", 1.0)),
		"elapsed_s": float(job.get("elapsed_s", 0.0)),
		"consumed_g": float(job.get("consumed_g", 0.0)),
		"had_brownout": bool(job.get("had_brownout", false)),
	}


func _is_num(v: Variant) -> bool:
	var tv := typeof(v)
	if tv != TYPE_INT and tv != TYPE_FLOAT:
		return false
	var f := float(v)
	return not is_nan(f) and not is_inf(f)


func _req_float(d: Dictionary, key: String, min_v: float, max_v: float, section: String) -> Dictionary:
	if not d.has(key) or not _is_num(d[key]):
		return {"ok": false, "error": "%s.%s must be a finite number" % [section, key]}
	var f := float(d[key])
	if f < min_v or f > max_v:
		return {"ok": false, "error": "%s.%s out of range [%s, %s]" % [section, key, str(min_v), str(max_v)]}
	return {"ok": true, "value": f}


func _req_int(d: Dictionary, key: String, min_v: int, section: String) -> Dictionary:
	if not d.has(key) or not _is_num(d[key]):
		return {"ok": false, "error": "%s.%s must be an integer" % [section, key]}
	var f := float(d[key])
	if f < float(min_v) or absf(f - round(f)) > 1e-4:
		return {"ok": false, "error": "%s.%s must be an integer >= %d" % [section, key, min_v]}
	return {"ok": true, "value": int(round(f))}


func _req_bool(d: Dictionary, key: String, section: String) -> Dictionary:
	if not d.has(key) or typeof(d[key]) != TYPE_BOOL:
		return {"ok": false, "error": "%s.%s must be a bool" % [section, key]}
	return {"ok": true, "value": bool(d[key])}


func _req_str(d: Dictionary, key: String, section: String) -> Dictionary:
	if not d.has(key) or typeof(d[key]) != TYPE_STRING:
		return {"ok": false, "error": "%s.%s must be a String" % [section, key]}
	return {"ok": true, "value": str(d[key])}


func _validate_drone_job(raw: Variant, label: String) -> Dictionary:
	if not (raw is Dictionary):
		return {"ok": false, "error": "%s must be a Dictionary" % label}
	var j: Dictionary = raw
	var pid := _req_str(j, "part_id", label)
	if not pid["ok"] or str(pid["value"]).is_empty():
		return {"ok": false, "error": "%s.part_id must be a non-empty String" % label}
	var mat := _req_str(j, "material", label)
	if not mat["ok"] or not (str(mat["value"]) in ["pla", "petg"]):
		return {"ok": false, "error": "%s.material must be 'pla' or 'petg'" % label}
	var prog := _req_float(j, "progress_pct", 0.0, 100.0, label)
	if not prog["ok"]:
		return prog
	var mass := _req_float(j, "mass_g", 0.0, 1e9, label)
	if not mass["ok"]:
		return mass
	var print_s := _req_float(j, "print_s", 1e-3, 1e9, label)
	if not print_s["ok"]:
		return print_s
	var elapsed_s := _req_float(j, "elapsed_s", 0.0, 1e9, label)
	if not elapsed_s["ok"]:
		return elapsed_s
	var consumed_g := _req_float(j, "consumed_g", 0.0, 1e9, label)
	if not consumed_g["ok"]:
		return consumed_g
	var brownout := _req_bool(j, "had_brownout", label)
	if not brownout["ok"]:
		return brownout
	return {
		"ok": true,
		"value": {
			"part_id": str(pid["value"]),
			"progress_pct": float(prog["value"]),
			"material": str(mat["value"]),
			"mass_g": float(mass["value"]),
			"print_s": float(print_s["value"]),
			"elapsed_s": float(elapsed_s["value"]),
			"consumed_g": float(consumed_g["value"]),
			"had_brownout": bool(brownout["value"]),
		},
	}


func _validate_robots_section(
	raw: Variant,
	require_covering: bool = false,
	is_v6_or_newer: bool = false,
	is_v7: bool = false
) -> Dictionary:
	if not (raw is Dictionary):
		return {"ok": false, "error": "robots section must be a Dictionary"}
	var d: Dictionary = raw
	if not d.has("robots") or not (d["robots"] is Dictionary):
		return {"ok": false, "error": "robots.robots must be a Dictionary"}
	var rmap: Dictionary = d["robots"]
	if rmap.is_empty():
		return {"ok": false, "error": "robots.robots cannot be empty"}
	if rmap.size() > RobotFleetSim.MAX_ROBOT_FLEET:
		return {"ok": false, "error": "robots.robots exceeds MAX_ROBOT_FLEET (%d)" % RobotFleetSim.MAX_ROBOT_FLEET}
	for core_id in RobotFleetSim.CORE_ROBOT_IDS:
		if not rmap.has(core_id):
			return {"ok": false, "error": "robots.robots missing core robot '%s'" % core_id}

	var inv_counts := {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	if is_v6_or_newer or d.has("covering_inventory"):
		if not d.has("covering_inventory") or not (d["covering_inventory"] is Dictionary):
			return {"ok": false, "error": "robots.covering_inventory must be a Dictionary"}
		var raw_inv: Dictionary = d["covering_inventory"]
		for ck in raw_inv.keys():
			if typeof(ck) != TYPE_STRING or not RobotFleetSim.FABRICABLE_COVERINGS.has(str(ck)):
				return {"ok": false, "error": "robots.covering_inventory unknown covering '%s'" % str(ck)}
			var cr := _req_int(raw_inv, str(ck), 0, "robots.covering_inventory")
			if not cr["ok"]:
				return cr
			inv_counts[str(ck)] = int(cr["value"])

	var fab_totals := {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	if is_v6_or_newer or d.has("fabricated_coverings_total"):
		if not d.has("fabricated_coverings_total") or not (d["fabricated_coverings_total"] is Dictionary):
			return {"ok": false, "error": "robots.fabricated_coverings_total must be a Dictionary"}
		var raw_tot: Dictionary = d["fabricated_coverings_total"]
		for tk in raw_tot.keys():
			if typeof(tk) != TYPE_STRING or not RobotFleetSim.FABRICABLE_COVERINGS.has(str(tk)):
				return {"ok": false, "error": "robots.fabricated_coverings_total unknown covering '%s'" % str(tk)}
			var tr := _req_int(raw_tot, str(tk), 0, "robots.fabricated_coverings_total")
			if not tr["ok"]:
				return tr
			fab_totals[str(tk)] = int(tr["value"])

	if is_v6_or_newer or d.has("bioprinted_skin_batches"):
		if not d.has("bioprinted_skin_batches") or not (d["bioprinted_skin_batches"] is Array):
			return {"ok": false, "error": "robots.bioprinted_skin_batches must be an Array"}
		for bi in range((d["bioprinted_skin_batches"] as Array).size()):
			var bv: Variant = (d["bioprinted_skin_batches"] as Array)[bi]
			if not (bv is Dictionary):
				return {"ok": false, "error": "robots.bioprinted_skin_batches[%d] must be a Dictionary" % bi}
			var bd: Dictionary = bv
			var blbl := "robots.bioprinted_skin_batches[%d]" % bi
			var bvp := _req_float(bd, "vascular_perfusion_pct", 50.0, 100.0, blbl)
			var bcv := _req_float(bd, "cell_viability_pct", 60.0, 100.0, blbl)
			var bhf := _req_float(bd, "hair_follicle_density_per_cm2", 40.0, 180.0, blbl)
			if not bvp["ok"] or not bcv["ok"] or not bhf["ok"]:
				return {"ok": false, "error": "Invalid metrics in %s" % blbl}
			if bd.has("completed_at_h"):
				var bch := _req_float(bd, "completed_at_h", 0.0, 1e12, blbl)
				if not bch["ok"]:
					return bch

	if is_v6_or_newer or d.has("fabricated_coverings_history"):
		if not d.has("fabricated_coverings_history") or not (d["fabricated_coverings_history"] is Array):
			return {"ok": false, "error": "robots.fabricated_coverings_history must be an Array"}
		for hi in range((d["fabricated_coverings_history"] as Array).size()):
			var hv: Variant = (d["fabricated_coverings_history"] as Array)[hi]
			if not (hv is Dictionary):
				return {"ok": false, "error": "robots.fabricated_coverings_history[%d] must be a Dictionary" % hi}
			var hd: Dictionary = hv
			var hlbl := "robots.fabricated_coverings_history[%d]" % hi
			var hcov := _req_str(hd, "covering", hlbl)
			var hsrc := _req_str(hd, "source", hlbl)
			var hcost := _req_float(hd, "cost_usd", 0.0, 1e12, hlbl)
			var heng := _req_float(hd, "energy_kwh", 0.0, 1e12, hlbl)
			if not hcov["ok"] or not hsrc["ok"] or not hcost["ok"] or not heng["ok"]:
				return {"ok": false, "error": "Invalid fields in %s" % hlbl}
			if not RobotFleetSim.FABRICABLE_COVERINGS.has(str(hcov["value"])):
				return {"ok": false, "error": "%s.covering '%s' is not a fabricable covering" % [hlbl, str(hcov["value"])]}
			if str(hsrc["value"]).strip_edges().is_empty():
				return {"ok": false, "error": "%s.source cannot be empty" % hlbl}

	var max_exp_seq := 0
	if is_v7 or d.has("experiment_runs"):
		if not d.has("experiment_runs") or not (d["experiment_runs"] is Array):
			return {"ok": false, "error": "robots.experiment_runs must be an Array"}
		var exp_arr: Array = d["experiment_runs"]
		if exp_arr.size() > RobotFleetSim.MAX_EXPERIMENT_RUNS:
			return {"ok": false, "error": "robots.experiment_runs exceeds MAX_EXPERIMENT_RUNS (%d)" % RobotFleetSim.MAX_EXPERIMENT_RUNS}
		for ei in range(exp_arr.size()):
			var ev: Variant = exp_arr[ei]
			if not (ev is Dictionary):
				return {"ok": false, "error": "robots.experiment_runs[%d] must be a Dictionary" % ei}
			var ed: Dictionary = ev
			var elbl := "robots.experiment_runs[%d]" % ei
			var erid := _req_str(ed, "run_id", elbl)
			var eseq := _req_int(ed, "seq", 1, elbl)
			var erob := _req_str(ed, "robot_id", elbl)
			var ername := _req_str(ed, "robot_name", elbl)
			var eexp := _req_str(ed, "experiment_id", elbl)
			var ebio := _req_str(ed, "biome_id", elbl)
			var egrav := _req_float(ed, "gravity_g", 0.05, 3.0, elbl)
			var ecov := _req_str(ed, "covering", elbl)
			var earch := _req_str(ed, "archetype", elbl)
			var esimh := _req_float(ed, "sim_hours", 0.0, 1e12, elbl)
			var ethr := _req_bool(ed, "thermal_throttle", elbl)
			var esum := _req_str(ed, "summary", elbl)
			if not erid["ok"] or not eseq["ok"] or not erob["ok"] or not ername["ok"] or not eexp["ok"] or not ebio["ok"] or not egrav["ok"] or not ecov["ok"] or not earch["ok"] or not esimh["ok"] or not ethr["ok"] or not esum["ok"]:
				return {"ok": false, "error": "Invalid fields in %s" % elbl}
			if str(erid["value"]).strip_edges().is_empty() or str(erid["value"]).length() > 64:
				return {"ok": false, "error": "%s.run_id must be a non-empty String (<= 64 chars)" % elbl}
			var rob_id_s := str(erob["value"])
			if not RobotFleetSim.CORE_ROBOT_IDS.has(rob_id_s) and not RobotFleetSim.FABRICATED_SLOT_IDS.has(rob_id_s):
				return {"ok": false, "error": "%s.robot_id '%s' is not a valid robot slot" % [elbl, rob_id_s]}
			if str(ername["value"]).length() > 64:
				return {"ok": false, "error": "%s.robot_name exceeds 64 chars" % elbl}
			if not RobotFleetSim.VALID_EXPERIMENTS.has(str(eexp["value"])):
				return {"ok": false, "error": "%s.experiment_id must be one of %s" % [elbl, str(RobotFleetSim.VALID_EXPERIMENTS)]}
			if str(ebio["value"]).strip_edges().is_empty() or str(ebio["value"]).length() > 64:
				return {"ok": false, "error": "%s.biome_id must be a non-empty String (<= 64 chars)" % elbl}
			if str(esum["value"]).length() > 512:
				return {"ok": false, "error": "%s.summary exceeds 512 chars" % elbl}
			if not RobotFleetSim.VALID_COVERINGS.has(str(ecov["value"])):
				return {"ok": false, "error": "%s.covering is invalid" % elbl}
			if not RobotFleetSim.VALID_ARCHETYPES.has(str(earch["value"])):
				return {"ok": false, "error": "%s.archetype is invalid" % elbl}
			if not ed.has("metrics") or not (ed["metrics"] is Dictionary):
				return {"ok": false, "error": "%s.metrics must be a Dictionary" % elbl}
			for mk in (ed["metrics"] as Dictionary).keys():
				if typeof(mk) != TYPE_STRING or str(mk).is_empty():
					return {"ok": false, "error": "%s.metrics keys must be non-empty Strings" % elbl}
				var mv: Variant = (ed["metrics"] as Dictionary)[mk]
				if typeof(mv) != TYPE_BOOL and not _is_num(mv):
					return {"ok": false, "error": "%s.metrics[%s] must be a bool or finite number" % [elbl, str(mk)]}
			max_exp_seq = maxi(max_exp_seq, int(eseq["value"]))

	if is_v7 or d.has("next_experiment_seq"):
		var nseq := _req_int(d, "next_experiment_seq", 1, "robots")
		if not nseq["ok"]:
			return nseq
		if int(nseq["value"]) <= max_exp_seq:
			return {"ok": false, "error": "robots.next_experiment_seq must exceed highest experiment_runs seq"}

	var equipped_counts := {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}

	for rid_key in rmap.keys():
		if typeof(rid_key) != TYPE_STRING or str(rid_key).is_empty():
			return {"ok": false, "error": "robots.robots key must be a non-empty String"}
		var rid_str := str(rid_key)
		if not RobotFleetSim.CORE_ROBOT_IDS.has(rid_str) and not RobotFleetSim.FABRICATED_SLOT_IDS.has(rid_str):
			return {"ok": false, "error": "robots.robots unknown robot id '%s'" % rid_str}
		var entry: Variant = rmap[rid_key]
		if not (entry is Dictionary):
			return {"ok": false, "error": "robot '%s' must be a Dictionary" % rid_str}
		var e: Dictionary = entry
		var lbl := "robots.%s" % rid_str
		for skey in ["id", "name", "zone", "target_zone", "state", "current_task", "path_blocked_reason"]:
			var sr := _req_str(e, skey, lbl)
			if not sr["ok"]:
				return sr
		if str(e["id"]) != rid_str:
			return {"ok": false, "error": "%s.id mismatches key '%s'" % [lbl, rid_str]}
		for nkey in ["task_progress_pct", "battery_wh", "wear_pct", "maintenance_work_h"]:
			var nr := _req_float(e, nkey, 0.0, 1e9, lbl)
			if not nr["ok"]:
				return nr
		var temp_r := _req_float(e, "motor_temp_c", -50.0, 250.0, lbl)
		if not temp_r["ok"]:
			return temp_r
		for bkey in ["path_blocked", "docked_at_workshop", "charging_enabled"]:
			var br := _req_bool(e, bkey, lbl)
			if not br["ok"]:
				return br
		if not e.has("position") or not (e["position"] is Array) or (e["position"] as Array).size() != 3:
			return {"ok": false, "error": "%s.position must be a 3-element numeric Array" % lbl}
		for coord in e["position"]:
			if not _is_num(coord):
				return {"ok": false, "error": "%s.position contains non-finite value" % lbl}
		if not e.has("installed_parts") or not (e["installed_parts"] is Dictionary):
			return {"ok": false, "error": "%s.installed_parts must be a Dictionary" % lbl}
		if robots.resolve_zone(str(e["zone"])).is_empty():
			return {"ok": false, "error": "%s.zone '%s' is not a valid zone" % [lbl, str(e["zone"])]}
		if not str(e["target_zone"]).is_empty() and robots.resolve_zone(str(e["target_zone"])).is_empty():
			return {"ok": false, "error": "%s.target_zone '%s' is not a valid zone" % [lbl, str(e["target_zone"])]}
		if not RobotFleetSim.TASK_TYPES.has(str(e["current_task"])):
			return {"ok": false, "error": "%s.current_task '%s' is not a valid task" % [lbl, str(e["current_task"])]}
		var part_cat := robots.get_part_catalog()
		for slot_k in (e["installed_parts"] as Dictionary).keys():
			if not RobotFleetSim.PART_SLOTS.has(str(slot_k)):
				return {"ok": false, "error": "%s.installed_parts has unknown slot '%s'" % [lbl, str(slot_k)]}
			if typeof((e["installed_parts"] as Dictionary)[slot_k]) != TYPE_STRING:
				return {"ok": false, "error": "%s.installed_parts[%s] must be a String" % [lbl, str(slot_k)]}
			var pid := str((e["installed_parts"] as Dictionary)[slot_k])
			if not pid.is_empty() and not part_cat.has(pid):
				return {"ok": false, "error": "%s.installed_parts[%s] unknown part '%s'" % [lbl, str(slot_k), pid]}
		if require_covering or e.has("covering"):
			var cov_r := _req_str(e, "covering", lbl)
			if not cov_r["ok"]:
				return cov_r
			var clean_cov := str(cov_r["value"]).strip_edges().to_lower()
			if not RobotFleetSim.VALID_COVERINGS.has(clean_cov):
				return {"ok": false, "error": "%s.covering '%s' must be one of %s" % [lbl, clean_cov, str(RobotFleetSim.VALID_COVERINGS)]}
			if RobotFleetSim.FABRICABLE_COVERINGS.has(clean_cov):
				if not is_v6_or_newer:
					return {"ok": false, "error": "%s.covering '%s' requires fabrication in save/6+" % [lbl, clean_cov]}
				equipped_counts[clean_cov] = int(equipped_counts[clean_cov]) + 1
		if is_v6_or_newer or e.has("covering_opacity"):
			var op_r := _req_float(e, "covering_opacity", 0.0, 1.0, lbl)
			if not op_r["ok"]:
				return op_r
		if is_v6_or_newer or e.has("archetype"):
			var arch_r := _req_str(e, "archetype", lbl)
			if not arch_r["ok"] or not RobotFleetSim.VALID_ARCHETYPES.has(str(arch_r["value"]).strip_edges().to_lower()):
				return {"ok": false, "error": "%s.archetype must be one of %s" % [lbl, str(RobotFleetSim.VALID_ARCHETYPES)]}
		if is_v6_or_newer or e.has("role_focus"):
			var role_r := _req_str(e, "role_focus", lbl)
			if not role_r["ok"] or not RobotFleetSim.VALID_ROLE_FOCUSES.has(str(role_r["value"]).strip_edges().to_lower()):
				return {"ok": false, "error": "%s.role_focus must be one of %s" % [lbl, str(RobotFleetSim.VALID_ROLE_FOCUSES)]}
		if is_v6_or_newer or e.has("fabricated"):
			var fab_r := _req_bool(e, "fabricated", lbl)
			if not fab_r["ok"]:
				return fab_r
			if RobotFleetSim.CORE_ROBOT_IDS.has(rid_str) and bool(fab_r["value"]):
				return {"ok": false, "error": "%s.fabricated cannot be true for core robot" % lbl}
			if RobotFleetSim.FABRICATED_SLOT_IDS.has(rid_str) and not bool(fab_r["value"]):
				return {"ok": false, "error": "%s.fabricated cannot be false for fabricated humanoid slot" % lbl}
		if is_v6_or_newer or e.has("skin_metrics"):
			if not e.has("skin_metrics") or not (e["skin_metrics"] is Dictionary):
				return {"ok": false, "error": "%s.skin_metrics must be a Dictionary" % lbl}
			var sm: Dictionary = e["skin_metrics"]
			if not sm.is_empty():
				var svp := _req_float(sm, "vascular_perfusion_pct", 50.0, 100.0, lbl + ".skin_metrics")
				var scv := _req_float(sm, "cell_viability_pct", 60.0, 100.0, lbl + ".skin_metrics")
				var shf := _req_float(sm, "hair_follicle_density_per_cm2", 40.0, 180.0, lbl + ".skin_metrics")
				if not svp["ok"] or not scv["ok"] or not shf["ok"]:
					return {"ok": false, "error": "Invalid metrics in %s.skin_metrics" % lbl}
		if is_v7 or e.has("assigned_task"):
			var at_r := _req_str(e, "assigned_task", lbl)
			if not at_r["ok"] or not RobotFleetSim.VALID_ASSIGNED_TASKS.has(str(at_r["value"]).strip_edges().to_lower()):
				return {"ok": false, "error": "%s.assigned_task must be one of %s" % [lbl, str(RobotFleetSim.VALID_ASSIGNED_TASKS)]}
		if is_v7 or e.has("auto_assign"):
			var aa_r := _req_bool(e, "auto_assign", lbl)
			if not aa_r["ok"]:
				return aa_r
		if is_v7 or e.has("task_progress"):
			var tp_r := _req_float(e, "task_progress", 0.0, 1.0, lbl)
			if not tp_r["ok"]:
				return tp_r
		if is_v7 or e.has("iris_pigment"):
			var ip_r := _req_str(e, "iris_pigment", lbl)
			if not ip_r["ok"] or not RobotFleetSim.VALID_IRIS_PIGMENTS.has(str(ip_r["value"]).strip_edges().to_lower()):
				return {"ok": false, "error": "%s.iris_pigment must be one of %s" % [lbl, str(RobotFleetSim.VALID_IRIS_PIGMENTS)]}
		if is_v7 or e.has("hair_pigment"):
			var hp_r := _req_str(e, "hair_pigment", lbl)
			if not hp_r["ok"] or not RobotFleetSim.VALID_HAIR_PIGMENTS.has(str(hp_r["value"]).strip_edges().to_lower()):
				return {"ok": false, "error": "%s.hair_pigment must be one of %s" % [lbl, str(RobotFleetSim.VALID_HAIR_PIGMENTS)]}
		if is_v7 or e.has("thermal_throttle"):
			var tt_r := _req_bool(e, "thermal_throttle", lbl)
			if not tt_r["ok"]:
				return tt_r

	for cov in RobotFleetSim.FABRICABLE_COVERINGS:
		var eq_cnt := int(equipped_counts[cov])
		var inv_cnt := int(inv_counts[cov])
		var tot_cnt := int(fab_totals[cov])
		if eq_cnt > tot_cnt:
			return {"ok": false, "error": "Unfabricated covering '%s' equipped (%d > fabricated total %d)" % [cov, eq_cnt, tot_cnt]}
		if (eq_cnt + inv_cnt) > tot_cnt:
			return {"ok": false, "error": "Covering '%s' equipped+inventory (%d) exceeds fabricated_coverings_total (%d)" % [cov, eq_cnt + inv_cnt, tot_cnt]}

	if d.has("spare_parts"):
		if not (d["spare_parts"] is Dictionary):
			return {"ok": false, "error": "robots.spare_parts must be a Dictionary"}
		for pk in (d["spare_parts"] as Dictionary).keys():
			var pr := _req_int(d["spare_parts"], str(pk), 0, "robots.spare_parts")
			if not pr["ok"]:
				return pr

	# Dry-run load on an isolated RobotFleetSim instance so live fleet is never touched on error
	var staged_fleet := RobotFleetSim.new()
	if not staged_fleet.from_save_dict(d):
		return {"ok": false, "error": "robots section failed RobotFleetSim.from_save_dict validation"}
	return {"ok": true, "error": "", "raw_dict": d.duplicate(true)}


## Strictly parses and validates the entire JSON payload BEFORE mutating ANY live state.
## Returns {ok: bool, error: String}.
func load_save_json(raw_json: String) -> Dictionary:
	if raw_json.strip_edges().is_empty():
		return {"ok": false, "error": "Save JSON is empty"}

	var parser := JSON.new()
	var parse_err := parser.parse(raw_json)
	if parse_err != OK:
		return {
			"ok": false,
			"error": "JSON parse error at line %d: %s" % [parser.get_error_line(), parser.get_error_message()],
		}
	if not (parser.data is Dictionary):
		return {"ok": false, "error": "Save JSON root must be an object"}

	return load_save_dict(parser.data as Dictionary)


func from_save_dict(d: Dictionary) -> bool:
	if not (d is Dictionary):
		return false
	return bool(load_save_dict(d).get("ok", false))


## Strictly validates a decoded save Dictionary (save/1..save/7) BEFORE mutating live state.
## Returns {ok: bool, error: String}.
func load_save_dict(root: Dictionary) -> Dictionary:
	if not (root is Dictionary):
		return {"ok": false, "error": "Save payload root must be a Dictionary"}
	if not root.has("schema") or typeof(root["schema"]) != TYPE_STRING:
		return {"ok": false, "error": "Missing or invalid 'schema' field"}
	var schema_str := str(root["schema"])
	if not SUPPORTED_SAVE_SCHEMAS.has(schema_str):
		return {
			"ok": false,
			"error": "Unsupported save schema '%s' (expected '%s', '%s', '%s', '%s', '%s', '%s', or '%s')" % [
				schema_str,
				SAVE_SCHEMA_V1,
				SAVE_SCHEMA_V2,
				SAVE_SCHEMA_V3,
				SAVE_SCHEMA_V4,
				SAVE_SCHEMA_V5,
				SAVE_SCHEMA_V6,
				SAVE_SCHEMA,
			],
		}
	var is_v2_or_newer := (
		schema_str == SAVE_SCHEMA_V2
		or schema_str == SAVE_SCHEMA_V3
		or schema_str == SAVE_SCHEMA_V4
		or schema_str == SAVE_SCHEMA_V5
		or schema_str == SAVE_SCHEMA_V6
		or schema_str == SAVE_SCHEMA
	)
	var is_v3_or_newer := (
		schema_str == SAVE_SCHEMA_V3
		or schema_str == SAVE_SCHEMA_V4
		or schema_str == SAVE_SCHEMA_V5
		or schema_str == SAVE_SCHEMA_V6
		or schema_str == SAVE_SCHEMA
	)
	var is_v4_or_newer := (
		schema_str == SAVE_SCHEMA_V4
		or schema_str == SAVE_SCHEMA_V5
		or schema_str == SAVE_SCHEMA_V6
		or schema_str == SAVE_SCHEMA
	)
	var is_v5_or_newer := (
		schema_str == SAVE_SCHEMA_V5
		or schema_str == SAVE_SCHEMA_V6
		or schema_str == SAVE_SCHEMA
	)
	var is_v6_or_newer := (schema_str == SAVE_SCHEMA_V6 or schema_str == SAVE_SCHEMA)
	var is_v7 := (schema_str == SAVE_SCHEMA)

	for sec in REQUIRED_SAVE_SECTIONS:
		if not root.has(sec) or not (root[sec] is Dictionary):
			return {"ok": false, "error": "Missing or invalid required section '%s'" % sec}

	if is_v2_or_newer:
		for sec_v2 in REQUIRED_SAVE_V2_SECTIONS:
			if not root.has(sec_v2) or not (root[sec_v2] is Dictionary):
				return {"ok": false, "error": "Missing or invalid required save/2 section '%s'" % sec_v2}

	if is_v3_or_newer:
		for sec_v3 in REQUIRED_SAVE_V3_SECTIONS:
			if not root.has(sec_v3) or not (root[sec_v3] is Dictionary):
				return {"ok": false, "error": "Missing or invalid required save/3 section '%s'" % sec_v3}
		if not root.has("visual_asset_tier") or typeof(root["visual_asset_tier"]) != TYPE_STRING:
			return {"ok": false, "error": "Missing or invalid save/3 field 'visual_asset_tier'"}
		if not VALID_VISUAL_ASSET_TIERS.has(str(root["visual_asset_tier"])):
			return {"ok": false, "error": "visual_asset_tier must be one of %s" % str(VALID_VISUAL_ASSET_TIERS)}

	if is_v4_or_newer:
		for sec_v4 in REQUIRED_SAVE_V4_SECTIONS:
			if not root.has(sec_v4) or not (root[sec_v4] is Dictionary):
				return {"ok": false, "error": "Missing or invalid required save/4 section '%s'" % sec_v4}
		if not root.has("biome_id") or typeof(root["biome_id"]) != TYPE_STRING:
			return {"ok": false, "error": "Missing or invalid save/4 field 'biome_id'"}
		if not BiomeConfig.is_valid_biome(str(root["biome_id"]).strip_edges()):
			return {"ok": false, "error": "biome_id must be a valid BiomeConfig ID"}

	# --- 1. Validate clock ---
	var d_clock: Dictionary = root["clock"]
	var c_hours := _req_float(d_clock, "sim_hours", 0.0, 1e12, "clock")
	if not c_hours["ok"]:
		return {"ok": false, "error": str(c_hours["error"])}
	var c_speed := _req_float(d_clock, "speed_scale", 0.0, 10000.0, "clock")
	if not c_speed["ok"]:
		return {"ok": false, "error": str(c_speed["error"])}
	var c_paused := _req_bool(d_clock, "paused", "clock")
	if not c_paused["ok"]:
		return {"ok": false, "error": str(c_paused["error"])}
	var c_last_nz := 1.0
	if d_clock.has("last_nonzero_speed"):
		var lnz := _req_float(d_clock, "last_nonzero_speed", 0.01, 10000.0, "clock")
		if not lnz["ok"]:
			return {"ok": false, "error": str(lnz["error"])}
		c_last_nz = float(lnz["value"])

	# --- 2. Validate weather ---
	var d_weather: Dictionary = root["weather"]
	var w_regime := _req_str(d_weather, "regime", "weather")
	if not w_regime["ok"] or not WeatherEngine.VALID_REGIMES.has(str(w_regime["value"])):
		return {"ok": false, "error": "weather.regime must be one of %s" % str(WeatherEngine.VALID_REGIMES)}

	# --- 3. Validate hazards ---
	var d_haz: Dictionary = root["hazards"]
	if not d_haz.has("active_hazards") or not (d_haz["active_hazards"] is Dictionary):
		return {"ok": false, "error": "hazards.active_hazards must be a Dictionary"}
	var staged_hazards: Dictionary = {}
	for hk in (d_haz["active_hazards"] as Dictionary).keys():
		var hv: Variant = (d_haz["active_hazards"] as Dictionary)[hk]
		if not (hv is Dictionary):
			return {"ok": false, "error": "hazard '%s' must be a Dictionary" % str(hk)}
		var hd: Dictionary = hv
		var lbl := "hazards.%s" % str(hk)
		var hid := _req_str(hd, "id", lbl)
		var hsev := _req_str(hd, "severity", lbl)
		var hzone := _req_str(hd, "zone", lbl)
		var hmsg := _req_str(hd, "message", lbl)
		var hts := _req_float(hd, "timestamp_h", 0.0, 1e12, lbl)
		if not hid["ok"] or not hsev["ok"] or not hzone["ok"] or not hmsg["ok"] or not hts["ok"]:
			return {"ok": false, "error": "Invalid fields in %s" % lbl}
		if not (str(hsev["value"]) in ["amber", "red"]):
			return {"ok": false, "error": "%s.severity must be 'amber' or 'red'" % lbl}
		staged_hazards[str(hk)] = {
			"id": str(hid["value"]),
			"severity": str(hsev["value"]),
			"zone": str(hzone["value"]),
			"message": str(hmsg["value"]),
			"timestamp_h": float(hts["value"]),
		}

	# --- 4. Validate power_water ---
	var d_pw: Dictionary = root["power_water"]
	var pw_floats := {}
	var pw_float_specs := {
		"battery_capacity_kwh": [1.0, 1e9],
		"battery_soc_kwh": [0.0, 1e9],
		"battery_floor_kwh": [0.0, 1e9],
		"generator_fuel_l": [0.0, 1e9],
		"generator_rated_kw": [0.0, 1e6],
		"generator_fuel_rate_l_per_kwh": [0.01, 100.0],
		"fuel_price_usd_per_l": [0.0, 1e5],
		"water_tank_capacity_l": [1.0, 1e9],
		"water_cistern_l": [0.0, 1e9],
		"water_reserve_l": [0.0, 1e9],
		"subsurface_temp_c": [-50.0, 150.0],
		"solar_peak_kw": [0.0, 1e6],
		"bus_max_kw": [1.0, 1e6],
		"battery_discharge_efficiency": [0.1, 1.0],
		"base_hvac_cooling_kw": [0.0, 1e6],
		"base_water_makeup_l_per_h": [0.0, 1e6],
	}
	for k in pw_float_specs.keys():
		var rng: Array = pw_float_specs[k]
		var r := _req_float(d_pw, str(k), float(rng[0]), float(rng[1]), "power_water")
		if not r["ok"]:
			return {"ok": false, "error": str(r["error"])}
		pw_floats[k] = float(r["value"])
	var pw_bools := {}
	for bk in ["enforce_floor_protection", "generator_enabled", "water_makeup_outage", "breaker_tripped"]:
		var br := _req_bool(d_pw, bk, "power_water")
		if not br["ok"]:
			return {"ok": false, "error": str(br["error"])}
		pw_bools[bk] = bool(br["value"])
	if float(pw_floats["battery_soc_kwh"]) > float(pw_floats["battery_capacity_kwh"]) + 1e-3:
		return {"ok": false, "error": "power_water.battery_soc_kwh exceeds battery_capacity_kwh"}
	if float(pw_floats["water_cistern_l"]) > float(pw_floats["water_tank_capacity_l"]) + 1e-3:
		return {"ok": false, "error": "power_water.water_cistern_l exceeds water_tank_capacity_l"}

	# --- 5. Validate hydro ---
	var d_hy: Dictionary = root["hydro"]
	var hy_floats := {}
	var hy_float_specs := {
		"ppfd_umol": [0.0, 1e6],
		"photoperiod_h": [0.0, 24.0],
		"target_temp_c": [-50.0, 150.0],
		"target_rh_pct": [0.0, 100.0],
		"irrigation_l_per_h": [0.0, 1e6],
		"salt_ec_ms": [0.0, 100.0],
		"co2_ppm": [0.0, 1e6],
		"actual_temp_c": [-50.0, 150.0],
		"actual_rh_pct": [0.0, 100.0],
		"vpd_kpa": [0.0, 100.0],
		"crop_health_pct": [0.0, 100.0],
		"biomass_kg": [0.0, 1e9],
		"harvested_food_kg": [0.0, 1e9],
		"salt_a_kg": [0.0, 1e9],
		"salt_b_kg": [0.0, 1e9],
		"grime_pct": [0.0, 100.0],
	}
	for k in hy_float_specs.keys():
		var rng: Array = hy_float_specs[k]
		var r := _req_float(d_hy, str(k), float(rng[0]), float(rng[1]), "hydro")
		if not r["ok"]:
			return {"ok": false, "error": str(r["error"])}
		hy_floats[k] = float(r["value"])
	var hy_racks := _req_int(d_hy, "rack_count", 0, "hydro")
	if not hy_racks["ok"]:
		return {"ok": false, "error": str(hy_racks["error"])}
	var hy_dehum := _req_bool(d_hy, "dehumidifier_on", "hydro")
	if not hy_dehum["ok"]:
		return {"ok": false, "error": str(hy_dehum["error"])}
	var hy_bypass := _req_bool(d_hy, "breaker_override_bypass", "hydro")
	if not hy_bypass["ok"]:
		return {"ok": false, "error": str(hy_bypass["error"])}
	var hy_tint := _req_str(d_hy, "visual_tint_state", "hydro")
	if not hy_tint["ok"] or not VALID_HYDRO_TINTS.has(str(hy_tint["value"])):
		return {"ok": false, "error": "hydro.visual_tint_state must be one of %s" % str(VALID_HYDRO_TINTS)}

	# --- 6. Validate drone_fab ---
	var d_df: Dictionary = root["drone_fab"]
	var df_printers := _req_int(d_df, "printer_count", 0, "drone_fab")
	if not df_printers["ok"]:
		return {"ok": false, "error": str(df_printers["error"])}
	var df_pass := _req_int(d_df, "spc_pass_count", 0, "drone_fab")
	if not df_pass["ok"]:
		return {"ok": false, "error": str(df_pass["error"])}
	var df_rej := _req_int(d_df, "spc_reject_count", 0, "drone_fab")
	if not df_rej["ok"]:
		return {"ok": false, "error": str(df_rej["error"])}
	var df_maint := _req_bool(d_df, "maintenance_needed", "drone_fab")
	if not df_maint["ok"]:
		return {"ok": false, "error": str(df_maint["error"])}
	var df_pla := _req_float(d_df, "pla_spool_g", 0.0, 1e9, "drone_fab")
	if not df_pla["ok"]:
		return {"ok": false, "error": str(df_pla["error"])}
	var df_petg := _req_float(d_df, "petg_spool_g", 0.0, 1e9, "drone_fab")
	if not df_petg["ok"]:
		return {"ok": false, "error": str(df_petg["error"])}
	var df_wear := _req_float(d_df, "wear_hours", 0.0, 1e9, "drone_fab")
	if not df_wear["ok"]:
		return {"ok": false, "error": str(df_wear["error"])}
	var df_wk_used := _req_float(d_df, "weekly_fab_hours_used", 0.0, 1e9, "drone_fab")
	if not df_wk_used["ok"]:
		return {"ok": false, "error": str(df_wk_used["error"])}
	var df_wk_cap := _req_float(d_df, "weekly_fab_hours_cap", 1.0, 1e6, "drone_fab")
	if not df_wk_cap["ok"]:
		return {"ok": false, "error": str(df_wk_cap["error"])}

	if not d_df.has("active_job") or not (d_df["active_job"] is Dictionary):
		return {"ok": false, "error": "drone_fab.active_job must be a Dictionary"}
	var staged_active_job: Dictionary = {}
	if not (d_df["active_job"] as Dictionary).is_empty():
		var aj := _validate_drone_job(d_df["active_job"], "drone_fab.active_job")
		if not aj["ok"]:
			return {"ok": false, "error": str(aj["error"])}
		staged_active_job = aj["value"]

	if not d_df.has("job_queue") or not (d_df["job_queue"] is Array):
		return {"ok": false, "error": "drone_fab.job_queue must be an Array"}
	var staged_queue: Array[Dictionary] = []
	for qi in range((d_df["job_queue"] as Array).size()):
		var qj := _validate_drone_job((d_df["job_queue"] as Array)[qi], "drone_fab.job_queue[%d]" % qi)
		if not qj["ok"]:
			return {"ok": false, "error": str(qj["error"])}
		staged_queue.append(qj["value"])

	if not d_df.has("completed_parts") or not (d_df["completed_parts"] is Array):
		return {"ok": false, "error": "drone_fab.completed_parts must be an Array"}
	var staged_completed: Array = []
	for ci in range((d_df["completed_parts"] as Array).size()):
		var cp: Variant = (d_df["completed_parts"] as Array)[ci]
		if not (cp is Dictionary):
			return {"ok": false, "error": "drone_fab.completed_parts[%d] must be a Dictionary" % ci}
		var cpd: Dictionary = cp
		var clbl := "drone_fab.completed_parts[%d]" % ci
		var cpid := _req_str(cpd, "part_id", clbl)
		var cmat := _req_str(cpd, "material", clbl)
		var cmass := _req_float(cpd, "mass_g", 0.0, 1e9, clbl)
		var cspc := _req_bool(cpd, "spc_passed", clbl)
		var cat_h := _req_float(cpd, "completed_at_h", 0.0, 1e12, clbl)
		if not cpid["ok"] or not cmat["ok"] or not cmass["ok"] or not cspc["ok"] or not cat_h["ok"]:
			return {"ok": false, "error": "Invalid fields in %s" % clbl}
		staged_completed.append({
			"part_id": str(cpid["value"]),
			"material": str(cmat["value"]),
			"mass_g": float(cmass["value"]),
			"spc_passed": bool(cspc["value"]),
			"completed_at_h": float(cat_h["value"]),
		})

	# --- 7. Validate economy ---
	var d_ec: Dictionary = root["economy"]
	var ec_floats := {}
	var ec_float_specs := {
		"cash_usd": [0.0, 1e12],
		"total_capex_usd": [0.0, 1e12],
		"total_opex_usd": [0.0, 1e12],
		"total_revenue_usd": [0.0, 1e12],
		"satellite_bill_usd_per_30d": [0.0, 1e9],
		"billing_period_hours": [1.0, 1e9],
		"hours_since_last_bill": [0.0, 1e9],
		"sat_suspended_hours": [0.0, 1e9],
		"surface_stealth_risk_pct": [0.0, 100.0],
		"stealth_decay_pct_per_hour": [0.0, 100.0],
		"research_points": [0.0, 1e12],
		"research_rate_per_hour": [0.0, 1e6],
		"total_freelance_hours": [0.0, 1e12],
		"total_gig_hours": [0.0, 1e12],
	}
	for k in ec_float_specs.keys():
		var rng: Array = ec_float_specs[k]
		var r := _req_float(d_ec, str(k), float(rng[0]), float(rng[1]), "economy")
		if not r["ok"]:
			return {"ok": false, "error": str(r["error"])}
		ec_floats[k] = float(r["value"])
	var ec_sat_on := _req_bool(d_ec, "satellite_internet_online", "economy")
	if not ec_sat_on["ok"]:
		return {"ok": false, "error": str(ec_sat_on["error"])}
	var ec_unpaid := _req_bool(d_ec, "sat_bill_unpaid", "economy")
	if not ec_unpaid["ok"]:
		return {"ok": false, "error": str(ec_unpaid["error"])}
	var ec_fc := _req_int(d_ec, "completed_freelance_count", 0, "economy")
	if not ec_fc["ok"]:
		return {"ok": false, "error": str(ec_fc["error"])}
	var ec_gc := _req_int(d_ec, "completed_gig_count", 0, "economy")
	if not ec_gc["ok"]:
		return {"ok": false, "error": str(ec_gc["error"])}

	if not d_ec.has("consumable_stocks") or not (d_ec["consumable_stocks"] is Dictionary):
		return {"ok": false, "error": "economy.consumable_stocks must be a Dictionary"}
	var staged_stocks: Dictionary = {}
	for sk in (d_ec["consumable_stocks"] as Dictionary).keys():
		var sr := _req_float(d_ec["consumable_stocks"], str(sk), 0.0, 1e12, "economy.consumable_stocks")
		if not sr["ok"]:
			return {"ok": false, "error": str(sr["error"])}
		staged_stocks[str(sk)] = float(sr["value"])

	if not d_ec.has("pending_deliveries") or not (d_ec["pending_deliveries"] is Array):
		return {"ok": false, "error": "economy.pending_deliveries must be an Array"}
	var staged_deliveries: Array[Dictionary] = []
	for di in range((d_ec["pending_deliveries"] as Array).size()):
		var dv: Variant = (d_ec["pending_deliveries"] as Array)[di]
		if not (dv is Dictionary):
			return {"ok": false, "error": "economy.pending_deliveries[%d] must be a Dictionary" % di}
		var dd: Dictionary = dv
		var dlbl := "economy.pending_deliveries[%d]" % di
		var did := _req_str(dd, "item_id", dlbl)
		var dqty := _req_int(dd, "qty", 1, dlbl)
		var dpack := _req_float(dd, "pack_units", 0.0, 1e9, dlbl)
		var dunits := _req_float(dd, "units_total", 0.0, 1e9, dlbl)
		var dcost := _req_float(dd, "cost_usd", 0.0, 1e12, dlbl)
		var dord := _req_float(dd, "ordered_at_h", 0.0, 1e12, dlbl)
		var deta := _req_float(dd, "eta_h", 0.0, 1e12, dlbl)
		var drem := _req_float(dd, "remaining_h", 0.0, 1e12, dlbl)
		var ddel := _req_bool(dd, "weather_delayed", dlbl)
		if not did["ok"] or not dqty["ok"] or not dpack["ok"] or not dunits["ok"] or not dcost["ok"] or not dord["ok"] or not deta["ok"] or not drem["ok"] or not ddel["ok"]:
			return {"ok": false, "error": "Invalid fields in %s" % dlbl}
		staged_deliveries.append({
			"item_id": str(did["value"]),
			"qty": int(dqty["value"]),
			"pack_units": float(dpack["value"]),
			"units_total": float(dunits["value"]),
			"cost_usd": float(dcost["value"]),
			"ordered_at_h": float(dord["value"]),
			"eta_h": float(deta["value"]),
			"remaining_h": float(drem["value"]),
			"weather_delayed": bool(ddel["value"]),
		})

	if not d_ec.has("completed_milestones") or not (d_ec["completed_milestones"] is Array):
		return {"ok": false, "error": "economy.completed_milestones must be an Array"}
	var staged_milestones: Array[String] = []
	for mv in (d_ec["completed_milestones"] as Array):
		if typeof(mv) != TYPE_STRING or str(mv).is_empty():
			return {"ok": false, "error": "economy.completed_milestones entries must be non-empty Strings"}
		staged_milestones.append(str(mv))

	# --- 8. Validate robots ---
	var robots_val := _validate_robots_section(root["robots"], is_v5_or_newer, is_v6_or_newer, is_v7)
	if not bool(robots_val.get("ok", false)):
		return {"ok": false, "error": str(robots_val.get("error", "invalid robots section"))}

	# --- 9. Validate layout ---
	var layout_val := layout.validate_save_dict(root["layout"])
	if not bool(layout_val.get("ok", false)):
		return {"ok": false, "error": str(layout_val.get("error", "invalid layout section"))}

	# --- 10-15. Validate M2 sections (save/2 & save/3) or prepare safe defaults (save/1 migration) ---
	var staged_weather_dict: Dictionary = {}
	var staged_bio_dict: Dictionary = {}
	var staged_kitchen_dict: Dictionary = {}
	var staged_rec_dict: Dictionary = {}
	var staged_voice: Dictionary = _default_voice_settings()
	var staged_power_self := 0.0 if bool(pw_bools["breaker_tripped"]) else 1.0
	var staged_water_self := 0.0 if float(pw_floats["water_cistern_l"]) <= 1e-6 else 1.0
	var staged_food_self := clampf(
		(float(hy_racks["value"]) / 4.0) * (float(hy_floats["crop_health_pct"]) / 100.0),
		0.0,
		1.0
	)

	if is_v2_or_newer:
		# 10. Validate weather_sequence
		var d_wseq: Dictionary = root["weather_sequence"]
		var ws_id := _req_str(d_wseq, "active_sequence_id", "weather_sequence")
		var ws_start := _req_float(d_wseq, "sequence_start_h", 0.0, 1e12, "weather_sequence")
		var ws_elapsed := _req_float(d_wseq, "sequence_elapsed_h", 0.0, 1e12, "weather_sequence")
		var ws_dur := _req_float(d_wseq, "sequence_duration_h", 0.0, 1e12, "weather_sequence")
		if not ws_id["ok"] or not ws_start["ok"] or not ws_elapsed["ok"] or not ws_dur["ok"]:
			return {"ok": false, "error": "Invalid fields in weather_sequence"}
		var seq_id_str := str(ws_id["value"])
		if not seq_id_str.is_empty() and float(ws_elapsed["value"]) > float(ws_dur["value"]) + 1e-3:
			return {"ok": false, "error": "weather_sequence.sequence_elapsed_h exceeds sequence_duration_h"}
		staged_weather_dict = {
			"regime": str(w_regime["value"]),
			"active_sequence_id": seq_id_str,
			"sequence_start_h": float(ws_start["value"]),
			"sequence_elapsed_h": float(ws_elapsed["value"]),
			"sequence_duration_h": float(ws_dur["value"]),
		}
		if d_wseq.has("sequence_instance_id"):
			staged_weather_dict["sequence_instance_id"] = d_wseq["sequence_instance_id"]
		var staged_weather := WeatherEngine.new()
		if not staged_weather.from_save_dict(staged_weather_dict):
			return {"ok": false, "error": "weather_sequence failed WeatherEngine validation"}
		staged_weather_dict = staged_weather.to_save_dict()

		# 11. Validate bio_labs (isolated dry-run)
		var staged_bio := BioLabsSim.new()
		if not staged_bio.from_save_dict(root["bio_labs"]):
			return {"ok": false, "error": "bio_labs section failed BioLabsSim validation"}
		staged_bio_dict = staged_bio.to_save_dict()

		# 12. Validate kitchen (isolated dry-run)
		var staged_kitchen := KitchenSim.new()
		if not staged_kitchen.from_save_dict(root["kitchen"]):
			return {"ok": false, "error": "kitchen section failed KitchenSim validation"}
		staged_kitchen_dict = staged_kitchen.to_save_dict()

		# 13. Validate recreation (isolated dry-run)
		var staged_rec := RecreationAndAnimalsSim.new()
		if not staged_rec.from_save_dict(root["recreation"]):
			return {"ok": false, "error": "recreation section failed RecreationAndAnimalsSim validation"}
		staged_rec_dict = staged_rec.to_save_dict()

		# 14. Validate voice_settings
		var d_vs: Dictionary = root["voice_settings"]
		var vs_stt := _req_bool(d_vs, "stt_enabled", "voice_settings")
		var vs_tts := _req_bool(d_vs, "tts_enabled", "voice_settings")
		var vs_rate := _req_float(d_vs, "tts_rate", 0.25, 4.0, "voice_settings")
		var vs_mode := _req_str(d_vs, "provider_mode", "voice_settings")
		var vs_url := _req_str(d_vs, "local_endpoint_url", "voice_settings")
		if not vs_stt["ok"] or not vs_tts["ok"] or not vs_rate["ok"] or not vs_mode["ok"] or not vs_url["ok"]:
			return {"ok": false, "error": "Invalid fields in voice_settings"}
		if not VALID_VOICE_PROVIDER_MODES.has(str(vs_mode["value"])):
			return {"ok": false, "error": "voice_settings.provider_mode must be one of %s" % str(VALID_VOICE_PROVIDER_MODES)}
		var clean_vs_url := str(vs_url["value"]).strip_edges()
		if not SoftContactSolverAdapter.is_loopback_url(clean_vs_url):
			return {"ok": false, "error": "voice_settings.local_endpoint_url must be a strict loopback URL"}
		var clean_llm_model := "local-instruct"
		if is_v4_or_newer or d_vs.has("llm_model"):
			var vs_model := _req_str(d_vs, "llm_model", "voice_settings")
			if not vs_model["ok"]:
				return {"ok": false, "error": str(vs_model["error"])}
			clean_llm_model = str(vs_model["value"]).strip_edges()
			if clean_llm_model.is_empty() or clean_llm_model.length() > 128:
				return {"ok": false, "error": "voice_settings.llm_model must be a non-empty String (<= 128 chars)"}
			for mi in range(clean_llm_model.length()):
				var mc := clean_llm_model.unicode_at(mi)
				if mc < 32 or mc > 126:
					return {"ok": false, "error": "voice_settings.llm_model must be printable ASCII"}
		staged_voice = {
			"stt_enabled": bool(vs_stt["value"]),
			"tts_enabled": bool(vs_tts["value"]),
			"tts_rate": float(vs_rate["value"]),
			"provider_mode": str(vs_mode["value"]),
			"llm_model": clean_llm_model,
			"local_endpoint_url": clean_vs_url,
		}

		# 15. Validate telemetry_cache
		var d_tc: Dictionary = root["telemetry_cache"]
		var tc_p := _req_float(d_tc, "last_power_self_frac", 0.0, 1.0, "telemetry_cache")
		var tc_w := _req_float(d_tc, "last_water_self_frac", 0.0, 1.0, "telemetry_cache")
		var tc_f := _req_float(d_tc, "last_food_self_frac", 0.0, 1.0, "telemetry_cache")
		if not tc_p["ok"] or not tc_w["ok"] or not tc_f["ok"]:
			return {"ok": false, "error": "Invalid fields in telemetry_cache"}
		staged_power_self = float(tc_p["value"])
		staged_water_self = float(tc_w["value"])
		staged_food_self = float(tc_f["value"])
	else:
		# Clean save/1 -> save/2 migration defaults
		staged_weather_dict = {
			"regime": str(w_regime["value"]),
			"active_sequence_id": "",
			"sequence_start_h": 0.0,
			"sequence_elapsed_h": 0.0,
			"sequence_duration_h": 0.0,
		}
		staged_bio_dict = BioLabsSim.new().to_save_dict()
		staged_kitchen_dict = KitchenSim.new().to_save_dict()
		staged_rec_dict = RecreationAndAnimalsSim.new().to_save_dict()

	# --- 16-17. Validate M3 sections (save/3 & save/4) or prepare safe defaults (save/1 & save/2 migration) ---
	var staged_soft_contact_dict: Dictionary = {}
	var staged_visual_asset_tier := "tier1"
	if is_v3_or_newer:
		var staged_soft := SoftContactSolverAdapter.new()
		if not staged_soft.from_save_dict(root["soft_contact"]):
			return {"ok": false, "error": "soft_contact section failed SoftContactSolverAdapter validation"}
		staged_soft_contact_dict = staged_soft.to_save_dict()
		staged_visual_asset_tier = str(root["visual_asset_tier"])
	else:
		staged_soft_contact_dict = SoftContactSolverAdapter.new().to_save_dict()
		staged_visual_asset_tier = "tier1"

	# --- 18-19. Validate M4 sections (save/4 & save/5) or prepare safe Earth defaults (save/1, save/2, save/3 migration) ---
	var staged_biome_id := BiomeConfig.DEFAULT_BIOME_ID
	var staged_eclss_dict: Dictionary = {}
	if is_v4_or_newer:
		staged_biome_id = str(root["biome_id"]).strip_edges()
		var staged_eclss := OffWorldEclssSim.new()
		staged_eclss.configure_for_biome(staged_biome_id, _catalog)
		if not staged_eclss.from_save_dict(root["offworld_eclss"]):
			return {"ok": false, "error": "offworld_eclss section failed OffWorldEclssSim validation"}
		if staged_eclss.biome_id != staged_biome_id:
			return {"ok": false, "error": "offworld_eclss.biome_id mismatches top-level biome_id"}
		staged_eclss_dict = staged_eclss.to_save_dict()
	else:
		var def_eclss := OffWorldEclssSim.new()
		def_eclss.configure_for_biome(BiomeConfig.DEFAULT_BIOME_ID, _catalog)
		staged_eclss_dict = def_eclss.to_save_dict()

	var staged_seq_id := str(staged_weather_dict.get("active_sequence_id", "")).strip_edges()
	if not weather.is_sequence_allowed_for_biome(staged_seq_id, staged_biome_id):
		if not LEGACY_CROSS_BIOME_SEQUENCES.has(staged_seq_id):
			return {"ok": false, "error": "weather_sequence.active_sequence_id is incompatible with biome_id"}
		# Older saves could start legacy events in the wrong biome. Drop the event, not the save.
		staged_weather_dict = {
			"regime": "clear",
			"sequence_instance_id": int(staged_weather_dict.get("sequence_instance_id", 0)),
		}
		pw_bools["water_makeup_outage"] = false
		staged_hazards.erase("mars_dust_storm")

	# ==========================================================================
	# ALL SECTIONS VALIDATED — ATOMIC COMMIT BEGINS HERE
	# ==========================================================================

	clock.sim_hours = float(c_hours["value"])
	clock.speed_scale = float(c_speed["value"])
	clock.paused = bool(c_paused["value"])
	clock._last_nonzero_speed = c_last_nz

	weather.from_save_dict(staged_weather_dict)
	_weather_sequence_drove_makeup = not weather.active_sequence_id.is_empty()

	hazards.active_hazards = staged_hazards

	power_water.battery_capacity_kwh = float(pw_floats["battery_capacity_kwh"])
	power_water.battery_soc_kwh = float(pw_floats["battery_soc_kwh"])
	power_water.battery_floor_kwh = float(pw_floats["battery_floor_kwh"])
	power_water.enforce_floor_protection = bool(pw_bools["enforce_floor_protection"])
	power_water.generator_enabled = bool(pw_bools["generator_enabled"])
	power_water.generator_fuel_l = float(pw_floats["generator_fuel_l"])
	power_water.generator_rated_kw = float(pw_floats["generator_rated_kw"])
	power_water.generator_fuel_rate_l_per_kwh = float(pw_floats["generator_fuel_rate_l_per_kwh"])
	power_water.fuel_price_usd_per_l = float(pw_floats["fuel_price_usd_per_l"])
	power_water.water_tank_capacity_l = float(pw_floats["water_tank_capacity_l"])
	power_water.water_cistern_l = float(pw_floats["water_cistern_l"])
	power_water.water_reserve_l = float(pw_floats["water_reserve_l"])
	power_water.water_makeup_outage = bool(pw_bools["water_makeup_outage"])
	power_water.subsurface_temp_c = float(pw_floats["subsurface_temp_c"])
	power_water.breaker_tripped = bool(pw_bools["breaker_tripped"])
	power_water.solar_peak_kw = float(pw_floats["solar_peak_kw"])
	power_water.bus_max_kw = float(pw_floats["bus_max_kw"])
	power_water.battery_discharge_efficiency = float(pw_floats["battery_discharge_efficiency"])
	power_water.base_hvac_cooling_kw = float(pw_floats["base_hvac_cooling_kw"])
	power_water.base_water_makeup_l_per_h = float(pw_floats["base_water_makeup_l_per_h"])

	hydro.ppfd_umol = float(hy_floats["ppfd_umol"])
	hydro.photoperiod_h = float(hy_floats["photoperiod_h"])
	hydro.target_temp_c = float(hy_floats["target_temp_c"])
	hydro.target_rh_pct = float(hy_floats["target_rh_pct"])
	hydro.irrigation_l_per_h = float(hy_floats["irrigation_l_per_h"])
	hydro.salt_ec_ms = float(hy_floats["salt_ec_ms"])
	hydro.co2_ppm = float(hy_floats["co2_ppm"])
	hydro.dehumidifier_on = bool(hy_dehum["value"])
	hydro.breaker_override_bypass = bool(hy_bypass["value"])
	hydro.rack_count = int(hy_racks["value"])
	hydro.actual_temp_c = float(hy_floats["actual_temp_c"])
	hydro.actual_rh_pct = float(hy_floats["actual_rh_pct"])
	hydro.vpd_kpa = float(hy_floats["vpd_kpa"])
	hydro.crop_health_pct = float(hy_floats["crop_health_pct"])
	hydro.biomass_kg = float(hy_floats["biomass_kg"])
	hydro.harvested_food_kg = float(hy_floats["harvested_food_kg"])
	hydro.salt_a_kg = float(hy_floats["salt_a_kg"])
	hydro.salt_b_kg = float(hy_floats["salt_b_kg"])
	hydro.grime_pct = float(hy_floats["grime_pct"])
	hydro.visual_tint_state = str(hy_tint["value"])

	drone_fab.printer_count = int(df_printers["value"])
	drone_fab.active_job = staged_active_job
	drone_fab.job_queue = staged_queue
	drone_fab.completed_parts = staged_completed
	drone_fab.pla_spool_g = float(df_pla["value"])
	drone_fab.petg_spool_g = float(df_petg["value"])
	drone_fab.spc_pass_count = int(df_pass["value"])
	drone_fab.spc_reject_count = int(df_rej["value"])
	drone_fab.maintenance_needed = bool(df_maint["value"])
	drone_fab.wear_hours = float(df_wear["value"])
	drone_fab.weekly_fab_hours_used = float(df_wk_used["value"])
	drone_fab.weekly_fab_hours_cap = float(df_wk_cap["value"])

	economy.cash_usd = float(ec_floats["cash_usd"])
	economy.total_capex_usd = float(ec_floats["total_capex_usd"])
	economy.total_opex_usd = float(ec_floats["total_opex_usd"])
	economy.total_revenue_usd = float(ec_floats["total_revenue_usd"])
	economy.satellite_internet_online = bool(ec_sat_on["value"])
	economy.satellite_bill_usd_per_30d = float(ec_floats["satellite_bill_usd_per_30d"])
	economy.billing_period_hours = float(ec_floats["billing_period_hours"])
	economy.hours_since_last_bill = float(ec_floats["hours_since_last_bill"])
	economy.sat_bill_unpaid = bool(ec_unpaid["value"])
	economy.sat_suspended_hours = float(ec_floats["sat_suspended_hours"])
	economy.surface_stealth_risk_pct = float(ec_floats["surface_stealth_risk_pct"])
	economy.stealth_decay_pct_per_hour = float(ec_floats["stealth_decay_pct_per_hour"])
	economy.consumable_stocks = staged_stocks
	economy.pending_deliveries = staged_deliveries
	economy.completed_milestones = staged_milestones
	economy.research_points = float(ec_floats["research_points"])
	economy.research_rate_per_hour = float(ec_floats["research_rate_per_hour"])
	economy.completed_freelance_count = int(ec_fc["value"])
	economy.total_freelance_hours = float(ec_floats["total_freelance_hours"])
	economy.completed_gig_count = int(ec_gc["value"])
	economy.total_gig_hours = float(ec_floats["total_gig_hours"])

	robots.from_save_dict(robots_val["raw_dict"])

	# Commit M2, M3 & M4 subsystems in place to preserve external object references
	bio_labs.from_save_dict(staged_bio_dict)
	kitchen.from_save_dict(staged_kitchen_dict)
	recreation.from_save_dict(staged_rec_dict)
	soft_contact.from_save_dict(staged_soft_contact_dict)
	biome_id = staged_biome_id
	offworld_eclss.from_save_dict(staged_eclss_dict)
	_sync_weather_side_effects()
	power_water.last_fission_kw = offworld_eclss.fission_output_kwe
	power_water.blackout_active = power_water.breaker_tripped
	visual_asset_tier = staged_visual_asset_tier
	voice_settings.clear()
	for vk in staged_voice.keys():
		voice_settings[vk] = staged_voice[vk]
	last_power_self_frac = staged_power_self
	last_water_self_frac = staged_water_self
	last_food_self_frac = staged_food_self

	# Apply layout and notify external listeners (WorldBuilder / ChunkedNavManager) while
	# suppressing bonus re-application so saved capacities are NOT double-bonused.
	_suppress_layout_bonus_sync = true
	layout.apply_validated_save(layout_val, true)
	_applied_bonuses = layout.compute_capacity_bonuses()
	_suppress_layout_bonus_sync = false

	# Re-index layout-owned corridor blocks without disturbing saved external blocks
	_layout_blocked_robots.clear()
	for rid in robots.get_robot_ids():
		var r: Dictionary = robots.robots[rid]
		var task := str(r.get("current_task", "idle"))
		var cur_zone := str(r.get("zone", "central_atrium"))
		var tgt_zone := str(r.get("target_zone", cur_zone))
		var wants_route := (task != "idle") and (task != "follow_player") and (not tgt_zone.is_empty()) and (cur_zone != tgt_zone)
		if bool(r.get("path_blocked", false)) and wants_route and layout.check_corridor_blocked(cur_zone, tgt_zone):
			_layout_blocked_robots[rid] = true

	return {"ok": true, "error": ""}
