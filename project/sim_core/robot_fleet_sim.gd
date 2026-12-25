class_name RobotFleetSim
extends RefCounted

const CATALOG_PATH := "res://data/catalog.json"

const BASE_WALK_SPEED_MPS := 1.6
const AMBIENT_TEMP_C := 24.0
const THERMAL_COOL_RATE_PER_H := 2.0
const OVERHEAT_AMBER_C := 75.0
const OVERHEAT_RED_C := 90.0
const MAX_TEMP_C := 125.0
const CHARGER_RATE_KW := 1.5
const CHARGER_EFFICIENCY := 0.92
const DRONE_MAINTENANCE_WORK_H := 0.25

const TASK_TYPES: Array[String] = [
	"idle",
	"follow_player",
	"dock_workshop",
	"recharge",
	"grow_room_tending",
	"cleaning",
	"drone_fabrication",
	"kitchen_prep",
	"bioprinting_assist",
	"regen_lab_assist",
	"maintenance",
	"animal_training",
	"sports_soccer_tennis",
	"weightlifting",
]

const PART_SLOTS: Array[String] = [
	"chassis",
	"arm",
	"gripper",
	"battery_pack",
	"sensor_head",
	"tool_mount",
]

const DEFAULT_COVERING := "none"
const VALID_COVERINGS: Array[String] = [
	"none",
	"legacy_printed_shell",
	"printed_polymer",
	"printed_metal",
	"bioprinted_skin",
]
const ALWAYS_UNLOCKED_COVERINGS: Array[String] = [
	"none",
	"legacy_printed_shell",
]
const FABRICABLE_COVERINGS: Array[String] = [
	"printed_polymer",
	"printed_metal",
	"bioprinted_skin",
]
# Back-compat aliases preserved for existing UI and visual callers
const UNLOCKED_COVERINGS: Array[String] = [
	"none",
	"legacy_printed_shell",
]
const LOCKED_COVERINGS: Array[String] = [
	"printed_polymer",
	"printed_metal",
	"bioprinted_skin",
]

const MAX_ROBOT_FLEET := 6
const CORE_ROBOT_IDS: Array[String] = ["atlas-01", "pocketpal-02"]
const FABRICATED_SLOT_IDS: Array[String] = ["anthro-03", "anthro-04", "anthro-05", "anthro-06"]
const VALID_ARCHETYPES: Array[String] = ["standard_anthro", "compact_lab", "heavy_utility"]
const VALID_ROLE_FOCUSES: Array[String] = [
	"general",
	"maintenance",
	"bioprinting_assist",
	"grow_room_tending",
	"drone_fabrication",
	"motor_lab_subject",
]
const HUMANOID_FABRICATION_COST_USD := 650.0
const HUMANOID_FABRICATION_ENERGY_KWH := 12.0
const DEFAULT_COVERING_OPACITY := 0.65
const FABRICATED_SPAWN_X_OFFSETS: Array[float] = [-1.2, -0.4, 0.4, 1.2]

const VALID_ASSIGNED_TASKS: Array[String] = [
	"idle",
	"tend_crops",
	"maintain_power_water",
	"assist_bioprinting",
	"run_drone_fabrication",
	"patrol_surface_yard",
	"recharge_dock",
	"experiment_motor_lab",
]
const VALID_IRIS_PIGMENTS: Array[String] = [
	"cyan_sensor",
	"amber_hazel",
	"emerald_green",
	"sapphire_blue",
	"warm_brown",
]
const VALID_HAIR_PIGMENTS: Array[String] = [
	"obsidian_black",
	"chestnut_brown",
	"auburn_copper",
	"golden_blonde",
	"silver_platinum",
]
const VALID_EXPERIMENTS: Array[String] = [
	"locomotion_benchmark",
	"dexterous_manipulation",
	"thermal_wear_stress",
	"vascular_skin_flex",
]
const PROMOTION_BUNDLE_SCHEMA := "settlement-sim/contribution/1"
const VALID_PROMOTION_DIRECTIONS: Array[String] = [
	"benchmark_run",
	"covering_trade",
	"policy_direction",
	"fleet_dispatch",
]
const REPO_PROMOTION_DIRECTIONS: Dictionary = {
	"humanoid-robotics": ["benchmark_run", "covering_trade", "policy_direction", "fleet_dispatch"],
	"reversible-iris-color-change": ["pk_optics_scenario", "uncertainty_sweep", "gate_readiness", "pigment_model_note"],
	"base-editing-hub": ["locus_analysis", "editing_window_trade", "mosaicism_scenario", "perturbation_request"],
	"bioprinting-workbench": ["extrusion_parameter_sweep", "scaffold_hypothesis", "vascular_skin_trade", "virtual_cell_exchange"],
	"anagen": ["follicle_atlas_note", "trial_refresh_audit", "virtual_cell_fixture", "pigment_hair_density_trade"],
	"regen-workbench": ["virtual_cell_dry_run", "assay_incubation_sweep", "progress_audit_note", "cross_project_handoff"],
}
const VALID_PROMOTION_AUTHOR_MODES: Array[String] = [
	"single_user",
	"external_contributor",
]
const ZERO_GIT_SHA := "0000000000000000000000000000000000000000"
const ANTHRO_PIN_RES_PATH := "res://data/anthro/anthro-model-pin.json"
const COMPANION_PIN_RES_PATH := "res://data/companions/companion-labs-pin.json"
const MAX_PROMOTION_NOTES_CHARS := 4096
const MAX_PROMOTION_HANDLE_CHARS := 128
const DEFAULT_IRIS_PIGMENT := "cyan_sensor"
const DEFAULT_HAIR_PIGMENT := "obsidian_black"
const MAX_EXPERIMENT_RUNS: int = 64
const AUTO_RECHARGE_ENTER_PCT: float = 25.0
const AUTO_RECHARGE_EXIT_PCT: float = 80.0

const COVERING_SPECS := {
	"none": {
		"cost_usd": 0.0,
		"energy_kwh": 0.0,
		"wear_mult": 1.0,
		"heat_delta_c": 0.0,
		"speed_mult": 1.0,
		"source": "base",
	},
	"legacy_printed_shell": {
		"cost_usd": 0.0,
		"energy_kwh": 0.0,
		"wear_mult": 0.90,
		"heat_delta_c": 0.2,
		"speed_mult": 1.0,
		"source": "legacy",
	},
	"printed_polymer": {
		"cost_usd": 120.0,
		"energy_kwh": 1.5,
		"wear_mult": 0.75,
		"heat_delta_c": 0.3,
		"speed_mult": 0.99,
		"source": "workshop_3d_printer",
	},
	"printed_metal": {
		"cost_usd": 280.0,
		"energy_kwh": 4.0,
		"wear_mult": 0.55,
		"heat_delta_c": 0.1,
		"speed_mult": 0.94,
		"source": "workshop_metal_cnc",
	},
	"bioprinted_skin": {
		"cost_usd": 0.0,
		"energy_kwh": 0.0,
		"wear_mult": 0.70,
		"heat_delta_c": -0.2,
		"speed_mult": 1.0,
		"source": "bioprinting_lab",
	},
}

## Authoritative 3D metric coordinates (1 unit = 1 meter).
## Subsurface Bell Labs campus sits at y = -8.0 m; concealed surface parcel sits at y = 0.0 m.
const ZONE_WAYPOINTS := {
	"central_atrium": Vector3(0.0, -8.0, 0.0),
	"grow_room": Vector3(-16.0, -8.0, 0.0),
	"robot_workshop": Vector3(16.0, -8.0, 0.0),
	"drone_lab": Vector3(16.0, -8.0, -12.0),
	"bio_wing": Vector3(0.0, -8.0, -15.0),
	"bioprinting_lab": Vector3(-4.0, -8.0, -15.0),
	"regen_lab": Vector3(4.0, -8.0, -15.0),
	"kitchen": Vector3(-15.0, -8.0, 12.0),
	"satellite_desk": Vector3(0.0, -8.0, 13.0),
	"utility_core": Vector3(15.0, -8.0, 12.0),
	"surface_shaft": Vector3(0.0, -8.0, 8.0),
	"surface_yard": Vector3(0.0, 0.0, 8.0),
	"animal_pen": Vector3(-18.0, 0.0, -10.0),
	"sports_court": Vector3(18.0, 0.0, -12.0),
	"gym_rack": Vector3(14.0, 0.0, 10.0),
	"drone_pad": Vector3(-14.0, 0.0, 12.0),
	"gig_gate": Vector3(0.0, 0.0, 32.0),
}

const ZONE_ALIASES := {
	"atrium": "central_atrium",
	"grow": "grow_room",
	"grow_house": "grow_room",
	"hydroponics": "grow_room",
	"workshop": "robot_workshop",
	"charging_bay": "robot_workshop",
	"drone": "drone_lab",
	"drone_fab": "drone_lab",
	"bio": "bio_wing",
	"bio_lab": "bio_wing",
	"bioprinting": "bioprinting_lab",
	"regen": "regen_lab",
	"living_quarters": "kitchen",
	"comms": "satellite_desk",
	"comms_lab": "satellite_desk",
	"satellite": "satellite_desk",
	"utility": "utility_core",
	"shaft": "surface_shaft",
	"surface": "surface_yard",
	"yard": "surface_yard",
	"animals": "animal_pen",
	"sports": "sports_court",
	"court": "sports_court",
	"gym": "gym_rack",
	"weights": "gym_rack",
	"gate": "gig_gate",
}

const TASK_SPECS := {
	"idle": {
		"default_zone": "",
		"recommended_skill": "",
		"recommended_part_hint": "",
		"load_mult": 0.12,
		"heat_delta_c": 2.0,
		"wear_per_h": 0.0,
		"cycle_hours": 1.0,
	},
	"follow_player": {
		"default_zone": "",
		"recommended_skill": "walk",
		"recommended_part_hint": "chassis_humanoid_std or chassis_carbon_agile",
		"load_mult": 0.65,
		"heat_delta_c": 12.0,
		"wear_per_h": 0.15,
		"cycle_hours": 1.0,
	},
	"dock_workshop": {
		"default_zone": "robot_workshop",
		"recommended_skill": "",
		"recommended_part_hint": "",
		"load_mult": 0.15,
		"heat_delta_c": 3.0,
		"wear_per_h": 0.0,
		"cycle_hours": 1.0,
	},
	"recharge": {
		"default_zone": "robot_workshop",
		"recommended_skill": "",
		"recommended_part_hint": "",
		"load_mult": 0.0,
		"heat_delta_c": 7.0,
		"wear_per_h": 0.0,
		"cycle_hours": 1.0,
	},
	"grow_room_tending": {
		"default_zone": "grow_room",
		"recommended_skill": "grow_room_tending",
		"recommended_part_hint": "arm_utility_6dof, gripper_dexterous_5f, sensor_head_lidar_bio, or tool_mount_sanitation",
		"load_mult": 0.90,
		"heat_delta_c": 16.0,
		"wear_per_h": 0.25,
		"cycle_hours": 1.0,
	},
	"cleaning": {
		"default_zone": "grow_room",
		"recommended_skill": "cleaning",
		"recommended_part_hint": "tool_mount_sanitation or gripper_parallel_std",
		"load_mult": 0.85,
		"heat_delta_c": 15.0,
		"wear_per_h": 0.22,
		"cycle_hours": 1.0,
	},
	"drone_fabrication": {
		"default_zone": "drone_lab",
		"recommended_skill": "drone_fabrication",
		"recommended_part_hint": "arm_utility_6dof, arm_precision_micro, or tool_mount_diagnostics",
		"load_mult": 0.80,
		"heat_delta_c": 14.0,
		"wear_per_h": 0.20,
		"cycle_hours": 1.0,
	},
	"kitchen_prep": {
		"default_zone": "kitchen",
		"recommended_skill": "kitchen_prep",
		"recommended_part_hint": "gripper_dexterous_5f or tool_mount_sanitation",
		"load_mult": 0.75,
		"heat_delta_c": 13.0,
		"wear_per_h": 0.18,
		"cycle_hours": 0.5,
	},
	"bioprinting_assist": {
		"default_zone": "bioprinting_lab",
		"recommended_skill": "bioprinting_assist",
		"recommended_part_hint": "arm_precision_micro, gripper_dexterous_5f, sensor_head_lidar_bio, or tool_mount_diagnostics",
		"load_mult": 0.75,
		"heat_delta_c": 15.0,
		"wear_per_h": 0.20,
		"cycle_hours": 1.5,
	},
	"regen_lab_assist": {
		"default_zone": "regen_lab",
		"recommended_skill": "regen_lab_assist",
		"recommended_part_hint": "arm_precision_micro, gripper_dexterous_5f, sensor_head_lidar_bio, or tool_mount_diagnostics",
		"load_mult": 0.75,
		"heat_delta_c": 15.0,
		"wear_per_h": 0.20,
		"cycle_hours": 1.5,
	},
	"maintenance": {
		"default_zone": "utility_core",
		"recommended_skill": "maintenance",
		"recommended_part_hint": "arm_utility_6dof, arm_heavy_actuator, or tool_mount_diagnostics",
		"load_mult": 1.05,
		"heat_delta_c": 20.0,
		"wear_per_h": 0.35,
		"cycle_hours": 1.0,
	},
	"animal_training": {
		"default_zone": "animal_pen",
		"recommended_skill": "animal_training",
		"recommended_part_hint": "gripper_dexterous_5f or sensor_head_rgb_imu",
		"load_mult": 0.90,
		"heat_delta_c": 16.0,
		"wear_per_h": 0.25,
		"cycle_hours": 1.0,
	},
	"sports_soccer_tennis": {
		"default_zone": "sports_court",
		"recommended_skill": "sports_soccer_tennis",
		"recommended_part_hint": "chassis_carbon_agile or sensor_head_lidar_bio",
		"load_mult": 1.45,
		"heat_delta_c": 32.0,
		"wear_per_h": 0.55,
		"cycle_hours": 0.5,
	},
	"weightlifting": {
		"default_zone": "gym_rack",
		"recommended_skill": "weightlifting",
		"recommended_part_hint": "arm_heavy_actuator and gripper_heavy_clamp",
		"load_mult": 1.75,
		"heat_delta_c": 44.0,
		"wear_per_h": 0.75,
		"cycle_hours": 0.5,
	},
}

var robots: Dictionary = {}
var spare_parts: Dictionary = {}
var covering_inventory: Dictionary = {
	"printed_polymer": 0,
	"printed_metal": 0,
	"bioprinted_skin": 0,
}
var fabricated_coverings_total: Dictionary = {
	"printed_polymer": 0,
	"printed_metal": 0,
	"bioprinted_skin": 0,
}
var bioprinted_skin_batches: Array[Dictionary] = []
var fabricated_coverings_history: Array[Dictionary] = []
var experiment_runs: Array = []
var _next_experiment_seq: int = 1
var _parts_catalog: Dictionary = {}


func _init() -> void:
	_load_parts_catalog()
	_init_default_robots()


func _load_parts_catalog() -> void:
	_parts_catalog.clear()
	if not FileAccess.file_exists(CATALOG_PATH):
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var cat: Dictionary = parsed
	for entry in cat.get("robot_parts", []):
		if entry is Dictionary:
			var pid := str(entry.get("id", ""))
			if not pid.is_empty():
				_parts_catalog[pid] = entry.duplicate(true)


func _init_default_robots() -> void:
	robots.clear()
	spare_parts.clear()
	covering_inventory = {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	fabricated_coverings_total = {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	bioprinted_skin_batches.clear()
	fabricated_coverings_history.clear()
	experiment_runs.clear()
	_next_experiment_seq = 1

	robots["atlas-01"] = _make_robot(
		"atlas-01",
		"Atlas-01",
		"central_atrium",
		{
			"chassis": "chassis_humanoid_std",
			"arm": "arm_utility_6dof",
			"gripper": "gripper_parallel_std",
			"battery_pack": "battery_pack_1200wh",
			"sensor_head": "sensor_head_rgb_imu",
			"tool_mount": "tool_mount_sanitation",
		},
		"standard_anthro",
		"general",
		false
	)

	robots["pocketpal-02"] = _make_robot(
		"pocketpal-02",
		"PocketPal-02",
		"grow_room",
		{
			"chassis": "chassis_humanoid_std",
			"arm": "arm_utility_6dof",
			"gripper": "gripper_dexterous_5f",
			"battery_pack": "battery_pack_1200wh",
			"sensor_head": "sensor_head_rgb_imu",
			"tool_mount": "tool_mount_diagnostics",
		},
		"compact_lab",
		"grow_room_tending",
		false
	)

	for rid in robots.keys():
		recompute_robot_specs(str(rid))
		var r: Dictionary = robots[rid]
		r["battery_wh"] = float(r.get("max_battery_wh", 1800.0))


func _make_robot(
	id: String,
	display_name: String,
	start_zone: String,
	parts: Dictionary,
	archetype: String = "standard_anthro",
	role_focus: String = "general",
	fabricated: bool = false
) -> Dictionary:
	var canonical_zone := resolve_zone(start_zone)
	if canonical_zone.is_empty():
		canonical_zone = "central_atrium"
	var wp: Vector3 = ZONE_WAYPOINTS[canonical_zone]
	var docked := canonical_zone == "robot_workshop"
	var clean_arch := archetype.strip_edges().to_lower()
	if not VALID_ARCHETYPES.has(clean_arch):
		clean_arch = "standard_anthro"
	var clean_role := role_focus.strip_edges().to_lower()
	if not VALID_ROLE_FOCUSES.has(clean_role):
		clean_role = "general"
	return {
		"id": id,
		"name": display_name,
		"zone": canonical_zone,
		"position": wp,
		"target_zone": canonical_zone,
		"state": "docked" if docked else "idle",
		"current_task": "idle",
		"task_progress_pct": 0.0,
		"assigned_task": "idle",
		"auto_assign": true,
		"task_progress": 0.0,
		"iris_pigment": DEFAULT_IRIS_PIGMENT,
		"hair_pigment": DEFAULT_HAIR_PIGMENT,
		"thermal_throttle": false,
		"battery_wh": 1800.0,
		"max_battery_wh": 1800.0,
		"motor_temp_c": 28.0,
		"wear_pct": 0.0,
		"mass_kg": 54.0,
		"speed_mult": 1.0,
		"speed_mps": BASE_WALK_SPEED_MPS,
		"motor_heat_factor": 1.0,
		"draw_kw": 0.46,
		"draw_w": 460.0,
		"installed_parts": parts.duplicate(true),
		"covering": DEFAULT_COVERING,
		"covering_opacity": DEFAULT_COVERING_OPACITY,
		"archetype": clean_arch,
		"role_focus": clean_role,
		"fabricated": fabricated,
		"skin_metrics": {},
		"unlocked_skills": [],
		"path_blocked": false,
		"path_blocked_reason": "",
		"docked_at_workshop": docked,
		"charging_enabled": true,
		"under_equipped_task": false,
		"strain_mult": 1.0,
		"maintenance_work_h": 0.0,
	}


func _sanitize_nonneg(v: Variant, fallback: float = 0.0) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return maxf(0.0, f)


func _sanitize_finite(v: Variant, fallback: float = 0.0) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return f


func _raise(hazards: HazardEngine, id: String, severity: String, zone: String, message: String, now_h: float) -> void:
	if hazards != null:
		hazards.raise_hazard(id, severity, zone, message, now_h)


func _clear(hazards: HazardEngine, id: String) -> void:
	if hazards != null:
		hazards.clear_hazard(id)


func resolve_zone(zone_name: String) -> String:
	var clean := zone_name.strip_edges().to_lower().replace(" ", "_").replace("-", "_")
	if ZONE_WAYPOINTS.has(clean):
		return clean
	if ZONE_ALIASES.has(clean):
		return str(ZONE_ALIASES[clean])
	return ""


func get_zone_waypoint(zone_id: String) -> Vector3:
	var canonical := resolve_zone(zone_id)
	if canonical.is_empty():
		return ZONE_WAYPOINTS["central_atrium"]
	return ZONE_WAYPOINTS[canonical]


func get_robot(robot_id: String) -> Dictionary:
	if not robots.has(robot_id):
		return {}
	return robots[robot_id]


func get_robot_ids() -> Array[String]:
	var ids: Array[String] = []
	for k in robots.keys():
		ids.append(str(k))
	ids.sort()
	return ids


func get_part_catalog() -> Dictionary:
	return _parts_catalog.duplicate(true)


func get_parts_for_slot(slot: String) -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	for pid in _parts_catalog.keys():
		var spec: Dictionary = _parts_catalog[pid]
		if str(spec.get("slot", "")) == slot:
			list.append(spec.duplicate(true))
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("unit_cost_usd", 0.0)) < float(b.get("unit_cost_usd", 0.0))
	)
	return list


func is_docked_at_workshop(robot_id: String) -> bool:
	if not robots.has(robot_id):
		return false
	var r: Dictionary = robots[robot_id]
	return str(r.get("zone", "")) == "robot_workshop" or bool(r.get("docked_at_workshop", false))


func set_robot_zone(robot_id: String, zone_id: String) -> bool:
	if not robots.has(robot_id):
		return false
	var canonical := resolve_zone(zone_id)
	if canonical.is_empty():
		return false
	var r: Dictionary = robots[robot_id]
	r["zone"] = canonical
	r["position"] = ZONE_WAYPOINTS[canonical]
	var docked := canonical == "robot_workshop"
	r["docked_at_workshop"] = docked
	if str(r.get("current_task", "idle")) == "idle" or str(r.get("current_task", "")) == "dock_workshop":
		r["target_zone"] = canonical
		if not bool(r.get("path_blocked", false)):
			r["state"] = "docked" if docked else "idle"
	return true


func set_robot_charging(robot_id: String, enabled: bool) -> bool:
	if not robots.has(robot_id):
		return false
	robots[robot_id]["charging_enabled"] = enabled
	return true


func _get_covering_spec(covering_id: String) -> Dictionary:
	var clean := covering_id.strip_edges().to_lower()
	if COVERING_SPECS.has(clean):
		return COVERING_SPECS[clean]
	return COVERING_SPECS[DEFAULT_COVERING]


func _default_skin_metrics() -> Dictionary:
	return {
		"vascular_perfusion_pct": 88.0,
		"cell_viability_pct": 92.0,
		"hair_follicle_density_per_cm2": 115.0,
	}


func _sanitize_skin_metrics(metrics: Dictionary) -> Dictionary:
	var defaults := _default_skin_metrics()
	return {
		"vascular_perfusion_pct": clampf(
			_sanitize_finite(metrics.get("vascular_perfusion_pct", defaults["vascular_perfusion_pct"]), float(defaults["vascular_perfusion_pct"])),
			50.0,
			100.0
		),
		"cell_viability_pct": clampf(
			_sanitize_finite(metrics.get("cell_viability_pct", defaults["cell_viability_pct"]), float(defaults["cell_viability_pct"])),
			60.0,
			100.0
		),
		"hair_follicle_density_per_cm2": clampf(
			_sanitize_finite(metrics.get("hair_follicle_density_per_cm2", defaults["hair_follicle_density_per_cm2"]), float(defaults["hair_follicle_density_per_cm2"])),
			40.0,
			180.0
		),
	}


func _sanitize_display_name(raw_name: String, slot_id: String) -> String:
	var out := ""
	for i in range(raw_name.length()):
		var cp := raw_name.unicode_at(i)
		if cp >= 32 and cp <= 126:
			out += char(cp)
	out = out.strip_edges()
	if out.length() > 24:
		out = out.substr(0, 24).strip_edges()
	if out.is_empty():
		if slot_id.length() <= 1:
			return slot_id.to_upper()
		return slot_id.substr(0, 1).to_upper() + slot_id.substr(1)
	return out


func _starter_parts_for_archetype(archetype: String) -> Dictionary:
	match archetype:
		"compact_lab":
			return {
				"chassis": "chassis_humanoid_std",
				"arm": "arm_precision_micro",
				"gripper": "gripper_dexterous_5f",
				"battery_pack": "battery_pack_1200wh",
				"sensor_head": "sensor_head_lidar_bio",
				"tool_mount": "tool_mount_diagnostics",
			}
		"heavy_utility":
			return {
				"chassis": "chassis_humanoid_std",
				"arm": "arm_heavy_actuator",
				"gripper": "gripper_heavy_clamp",
				"battery_pack": "battery_pack_2400wh",
				"sensor_head": "sensor_head_rgb_imu",
				"tool_mount": "tool_mount_diagnostics",
			}
		_:
			return {
				"chassis": "chassis_humanoid_std",
				"arm": "arm_utility_6dof",
				"gripper": "gripper_parallel_std",
				"battery_pack": "battery_pack_1200wh",
				"sensor_head": "sensor_head_rgb_imu",
				"tool_mount": "tool_mount_sanitation",
			}


func get_robot_covering(robot_id: String) -> String:
	if not robots.has(robot_id):
		return DEFAULT_COVERING
	var cov := str((robots[robot_id] as Dictionary).get("covering", DEFAULT_COVERING)).strip_edges().to_lower()
	return cov if VALID_COVERINGS.has(cov) else DEFAULT_COVERING


func get_robot_covering_opacity(robot_id: String) -> float:
	if not robots.has(robot_id):
		return DEFAULT_COVERING_OPACITY
	return clampf(
		_sanitize_finite((robots[robot_id] as Dictionary).get("covering_opacity", DEFAULT_COVERING_OPACITY), DEFAULT_COVERING_OPACITY),
		0.0,
		1.0
	)


func is_covering_available_for_robot(robot_id: String, covering_id: String) -> bool:
	var clean := covering_id.strip_edges().to_lower()
	if not VALID_COVERINGS.has(clean):
		return false
	if ALWAYS_UNLOCKED_COVERINGS.has(clean):
		return true
	if robots.has(robot_id) and get_robot_covering(robot_id) == clean:
		return true
	return int(covering_inventory.get(clean, 0)) > 0


func fabricate_covering(
	covering_id: String,
	econ: ResearchEconomySim = null,
	power_water: PowerWaterThermalSim = null,
	now_h: float = 0.0
) -> Dictionary:
	var clean := covering_id.strip_edges().to_lower()
	if not VALID_COVERINGS.has(clean):
		return {
			"ok": false,
			"reason": "unknown_covering",
			"covering": clean,
			"inventory": 0,
			"cost_usd": 0.0,
			"energy_kwh": 0.0,
		}
	if ALWAYS_UNLOCKED_COVERINGS.has(clean):
		return {
			"ok": false,
			"reason": "not_fabricable",
			"covering": clean,
			"inventory": 0,
			"cost_usd": 0.0,
			"energy_kwh": 0.0,
		}
	if clean == "bioprinted_skin":
		return {
			"ok": false,
			"reason": "requires_bioprinting_lab",
			"covering": clean,
			"inventory": int(covering_inventory.get(clean, 0)),
			"cost_usd": 0.0,
			"energy_kwh": 0.0,
		}

	var spec := _get_covering_spec(clean)
	var cost_usd := _sanitize_nonneg(spec.get("cost_usd", 0.0), 0.0)
	var energy_kwh := _sanitize_nonneg(spec.get("energy_kwh", 0.0), 0.0)

	# Atomic pre-flight checks before mutating cash or battery
	if econ != null and cost_usd > 0.0:
		if is_nan(econ.cash_usd) or is_inf(econ.cash_usd) or econ.cash_usd < cost_usd:
			return {
				"ok": false,
				"reason": "insufficient_funds",
				"covering": clean,
				"inventory": int(covering_inventory.get(clean, 0)),
				"cost_usd": cost_usd,
				"energy_kwh": energy_kwh,
			}
	if power_water != null and energy_kwh > 0.0:
		var cur_batt := _sanitize_nonneg(power_water.battery_soc_kwh, 0.0)
		if cur_batt < energy_kwh:
			return {
				"ok": false,
				"reason": "insufficient_battery",
				"covering": clean,
				"inventory": int(covering_inventory.get(clean, 0)),
				"cost_usd": cost_usd,
				"energy_kwh": energy_kwh,
			}

	# Commit debits atomically
	if econ != null and cost_usd > 0.0:
		var debit := econ.spend_cash(cost_usd, true)
		if not bool(debit.get("ok", false)):
			return {
				"ok": false,
				"reason": "insufficient_funds",
				"covering": clean,
				"inventory": int(covering_inventory.get(clean, 0)),
				"cost_usd": cost_usd,
				"energy_kwh": energy_kwh,
			}
	if power_water != null and energy_kwh > 0.0:
		power_water.battery_soc_kwh = maxf(0.0, power_water.battery_soc_kwh - energy_kwh)

	var next_inv := int(covering_inventory.get(clean, 0)) + 1
	var next_total := int(fabricated_coverings_total.get(clean, 0)) + 1
	covering_inventory[clean] = next_inv
	fabricated_coverings_total[clean] = next_total
	fabricated_coverings_history.append({
		"covering": clean,
		"source": str(spec.get("source", "workshop")),
		"cost_usd": cost_usd,
		"energy_kwh": energy_kwh,
		"completed_at_h": _sanitize_nonneg(now_h, 0.0),
	})

	return {
		"ok": true,
		"reason": "",
		"covering": clean,
		"inventory": next_inv,
		"fabricated_total": next_total,
		"cost_usd": cost_usd,
		"energy_kwh": energy_kwh,
	}


func grant_bioprinted_skin_construct(metrics: Dictionary = {}) -> Dictionary:
	var safe_metrics := _sanitize_skin_metrics(metrics)
	var completed_at_h := _sanitize_nonneg(metrics.get("completed_at_h", 0.0), 0.0)
	var batch_record := {
		"vascular_perfusion_pct": float(safe_metrics["vascular_perfusion_pct"]),
		"cell_viability_pct": float(safe_metrics["cell_viability_pct"]),
		"hair_follicle_density_per_cm2": float(safe_metrics["hair_follicle_density_per_cm2"]),
		"completed_at_h": completed_at_h,
	}
	var next_inv := int(covering_inventory.get("bioprinted_skin", 0)) + 1
	var next_total := int(fabricated_coverings_total.get("bioprinted_skin", 0)) + 1
	covering_inventory["bioprinted_skin"] = next_inv
	fabricated_coverings_total["bioprinted_skin"] = next_total
	bioprinted_skin_batches.append(batch_record)
	fabricated_coverings_history.append({
		"covering": "bioprinted_skin",
		"source": "bioprinting_lab",
		"cost_usd": 0.0,
		"energy_kwh": 0.0,
		"completed_at_h": completed_at_h,
	})
	return {
		"ok": true,
		"reason": "",
		"covering": "bioprinted_skin",
		"inventory": next_inv,
		"fabricated_total": next_total,
		"metrics": batch_record.duplicate(true),
	}


func set_robot_covering(robot_id: String, covering: String) -> Dictionary:
	if not robots.has(robot_id):
		return {"ok": false, "reason": "unknown_robot", "robot_id": robot_id, "covering": ""}
	var clean := covering.strip_edges().to_lower()
	var current := get_robot_covering(robot_id)
	if not VALID_COVERINGS.has(clean):
		return {
			"ok": false,
			"reason": "unknown_covering",
			"robot_id": robot_id,
			"requested_covering": clean,
			"covering": current,
		}
	if current == clean:
		return {
			"ok": true,
			"reason": "",
			"changed": false,
			"robot_id": robot_id,
			"covering": clean,
		}
	if FABRICABLE_COVERINGS.has(clean) and int(covering_inventory.get(clean, 0)) <= 0:
		return {
			"ok": false,
			"reason": "requires_fabrication",
			"robot_id": robot_id,
			"requested_covering": clean,
			"covering": current,
		}

	if FABRICABLE_COVERINGS.has(current):
		covering_inventory[current] = int(covering_inventory.get(current, 0)) + 1
	if FABRICABLE_COVERINGS.has(clean):
		covering_inventory[clean] = maxi(0, int(covering_inventory.get(clean, 0)) - 1)

	var r: Dictionary = robots[robot_id]
	r["covering"] = clean
	if clean == "bioprinted_skin":
		if not bioprinted_skin_batches.is_empty():
			var latest: Dictionary = bioprinted_skin_batches[bioprinted_skin_batches.size() - 1]
			r["skin_metrics"] = _sanitize_skin_metrics(latest)
		else:
			r["skin_metrics"] = _default_skin_metrics()
	else:
		r["skin_metrics"] = {}

	recompute_robot_specs(robot_id)
	return {
		"ok": true,
		"reason": "",
		"changed": true,
		"robot_id": robot_id,
		"previous_covering": current,
		"covering": clean,
		"inventory": covering_inventory.duplicate(true),
	}


func set_robot_covering_opacity(robot_id: String, opacity: float) -> Dictionary:
	if not robots.has(robot_id):
		return {
			"ok": false,
			"reason": "unknown_robot",
			"robot_id": robot_id,
			"covering_opacity": DEFAULT_COVERING_OPACITY,
		}
	if is_nan(opacity) or is_inf(opacity):
		return {
			"ok": false,
			"reason": "invalid_opacity",
			"robot_id": robot_id,
			"covering_opacity": get_robot_covering_opacity(robot_id),
		}
	var clamped := clampf(opacity, 0.0, 1.0)
	robots[robot_id]["covering_opacity"] = clamped
	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"covering_opacity": clamped,
	}


func fabricate_humanoid(
	display_name: String = "",
	archetype: String = "standard_anthro",
	role_focus: String = "general",
	econ: ResearchEconomySim = null,
	power_water: PowerWaterThermalSim = null
) -> Dictionary:
	if robots.size() >= MAX_ROBOT_FLEET:
		return {
			"ok": false,
			"reason": "fleet_cap_reached",
			"robot_id": "",
			"count": robots.size(),
			"max_fleet": MAX_ROBOT_FLEET,
		}
	var clean_arch := archetype.strip_edges().to_lower()
	if not VALID_ARCHETYPES.has(clean_arch):
		return {
			"ok": false,
			"reason": "invalid_archetype",
			"robot_id": "",
			"archetype": clean_arch,
		}
	var clean_role := role_focus.strip_edges().to_lower()
	if not VALID_ROLE_FOCUSES.has(clean_role):
		return {
			"ok": false,
			"reason": "invalid_role_focus",
			"robot_id": "",
			"role_focus": clean_role,
		}

	var slot_id := ""
	var slot_idx := 0
	for i in range(FABRICATED_SLOT_IDS.size()):
		var cand := FABRICATED_SLOT_IDS[i]
		if not robots.has(cand):
			slot_id = cand
			slot_idx = i
			break
	if slot_id.is_empty():
		return {
			"ok": false,
			"reason": "fleet_cap_reached",
			"robot_id": "",
			"count": robots.size(),
			"max_fleet": MAX_ROBOT_FLEET,
		}

	var cost_usd := HUMANOID_FABRICATION_COST_USD
	var energy_kwh := HUMANOID_FABRICATION_ENERGY_KWH

	# Atomic pre-flight checks before deducting cash or battery
	if econ != null and cost_usd > 0.0:
		if is_nan(econ.cash_usd) or is_inf(econ.cash_usd) or econ.cash_usd < cost_usd:
			return {
				"ok": false,
				"reason": "insufficient_funds",
				"robot_id": "",
				"cost_usd": cost_usd,
				"energy_kwh": energy_kwh,
			}
	if power_water != null and energy_kwh > 0.0:
		var cur_batt := _sanitize_nonneg(power_water.battery_soc_kwh, 0.0)
		if cur_batt < energy_kwh:
			return {
				"ok": false,
				"reason": "insufficient_battery",
				"robot_id": "",
				"cost_usd": cost_usd,
				"energy_kwh": energy_kwh,
			}

	if econ != null and cost_usd > 0.0:
		var debit := econ.spend_cash(cost_usd, true)
		if not bool(debit.get("ok", false)):
			return {
				"ok": false,
				"reason": "insufficient_funds",
				"robot_id": "",
				"cost_usd": cost_usd,
				"energy_kwh": energy_kwh,
			}
	if power_water != null and energy_kwh > 0.0:
		power_water.battery_soc_kwh = maxf(0.0, power_water.battery_soc_kwh - energy_kwh)

	var safe_name := _sanitize_display_name(display_name, slot_id)
	var starter_parts := _starter_parts_for_archetype(clean_arch)
	var r := _make_robot(slot_id, safe_name, "robot_workshop", starter_parts, clean_arch, clean_role, true)
	var x_off := FABRICATED_SPAWN_X_OFFSETS[mini(slot_idx, FABRICATED_SPAWN_X_OFFSETS.size() - 1)]
	r["position"] = ZONE_WAYPOINTS["robot_workshop"] + Vector3(x_off, 0.0, 0.0)
	robots[slot_id] = r
	recompute_robot_specs(slot_id)
	r["battery_wh"] = float(r.get("max_battery_wh", 1800.0))

	return {
		"ok": true,
		"reason": "",
		"robot_id": slot_id,
		"robot": r.duplicate(true),
		"cost_usd": cost_usd,
		"energy_kwh": energy_kwh,
		"count": robots.size(),
		"max_fleet": MAX_ROBOT_FLEET,
	}


func decommission_humanoid(robot_id: String, hazards: HazardEngine = null) -> Dictionary:
	if not robots.has(robot_id):
		return {
			"ok": false,
			"reason": "unknown_robot",
			"robot_id": robot_id,
		}
	if CORE_ROBOT_IDS.has(robot_id):
		return {
			"ok": false,
			"reason": "core_robot_protected",
			"robot_id": robot_id,
		}

	var equipped := get_robot_covering(robot_id)
	var returned_covering := ""
	if FABRICABLE_COVERINGS.has(equipped):
		covering_inventory[equipped] = int(covering_inventory.get(equipped, 0)) + 1
		returned_covering = equipped

	if hazards != null:
		_clear(hazards, "robot_overheat_%s" % robot_id)
		_clear(hazards, "robot_battery_depleted_%s" % robot_id)
		_clear(hazards, "robot_battery_low_%s" % robot_id)
		_clear(hazards, "robot_path_blocked_%s" % robot_id)

	robots.erase(robot_id)
	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"returned_covering": returned_covering,
		"count": robots.size(),
		"max_fleet": MAX_ROBOT_FLEET,
	}


func get_fleet_summary() -> Dictionary:
	return {
		"count": robots.size(),
		"max_fleet": MAX_ROBOT_FLEET,
		"robot_ids": get_robot_ids(),
		"covering_inventory": covering_inventory.duplicate(true),
		"fabricated_coverings_total": fabricated_coverings_total.duplicate(true),
		"bioprinted_skin_batches_count": bioprinted_skin_batches.size(),
		"experiment_runs_count": experiment_runs.size(),
	}


# ==============================================================================
# Autonomous Work Scheduler, Covering Specialization, Pigments & Experiments (M9)
# ==============================================================================

func set_robot_task(robot_id: String, task_id: String, disable_auto: bool = false) -> Dictionary:
	if not robots.has(robot_id):
		return {
			"ok": false,
			"reason": "unknown_robot",
			"robot_id": robot_id,
			"assigned_task": "",
			"auto_assign": false,
		}
	var r: Dictionary = robots[robot_id]
	var cur_task := str(r.get("assigned_task", "idle"))
	var clean_task := task_id.strip_edges().to_lower()
	if not VALID_ASSIGNED_TASKS.has(clean_task):
		return {
			"ok": false,
			"reason": "invalid_task",
			"robot_id": robot_id,
			"requested_task": clean_task,
			"assigned_task": cur_task,
			"auto_assign": bool(r.get("auto_assign", true)),
		}
	r["assigned_task"] = clean_task
	if cur_task != clean_task:
		r["task_progress"] = 0.0
	if disable_auto:
		r["auto_assign"] = false
	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"assigned_task": clean_task,
		"auto_assign": bool(r.get("auto_assign", true)),
	}


func set_robot_auto_assign(robot_id: String, enabled: bool) -> Dictionary:
	if not robots.has(robot_id):
		return {
			"ok": false,
			"reason": "unknown_robot",
			"robot_id": robot_id,
			"auto_assign": false,
		}
	robots[robot_id]["auto_assign"] = enabled
	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"auto_assign": enabled,
	}


func set_robot_pigments(robot_id: String, iris_pigment: String, hair_pigment: String) -> Dictionary:
	if not robots.has(robot_id):
		return {
			"ok": false,
			"reason": "unknown_robot",
			"robot_id": robot_id,
			"iris_pigment": "",
			"hair_pigment": "",
		}
	var r: Dictionary = robots[robot_id]
	var cur_iris := str(r.get("iris_pigment", DEFAULT_IRIS_PIGMENT))
	var cur_hair := str(r.get("hair_pigment", DEFAULT_HAIR_PIGMENT))
	var clean_iris := iris_pigment.strip_edges().to_lower()
	var clean_hair := hair_pigment.strip_edges().to_lower()

	if not clean_iris.is_empty() and not VALID_IRIS_PIGMENTS.has(clean_iris):
		return {
			"ok": false,
			"reason": "invalid_iris_pigment",
			"robot_id": robot_id,
			"iris_pigment": cur_iris,
			"hair_pigment": cur_hair,
		}
	if not clean_hair.is_empty() and not VALID_HAIR_PIGMENTS.has(clean_hair):
		return {
			"ok": false,
			"reason": "invalid_hair_pigment",
			"robot_id": robot_id,
			"iris_pigment": cur_iris,
			"hair_pigment": cur_hair,
		}

	var next_iris := cur_iris if clean_iris.is_empty() else clean_iris
	var next_hair := cur_hair if clean_hair.is_empty() else clean_hair
	r["iris_pigment"] = next_iris
	r["hair_pigment"] = next_hair
	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"iris_pigment": next_iris,
		"hair_pigment": next_hair,
	}


func get_covering_specialization(robot_id: String) -> Dictionary:
	var cov := get_robot_covering(robot_id)
	match cov:
		"printed_metal":
			return {
				"covering": "printed_metal",
				"wear_mult": 0.55,
				"maintenance_bonus": 1.25,
				"fab_bonus": 1.15,
				"bio_bonus": 0.90,
				"crop_bonus": 0.95,
				"animal_bonus": 0.90,
				"telemetry_bonus": 0.95,
				"thermal_dissipation_mult": 0.92,
				"passive_heal_pct_per_h": 0.0,
			}
		"printed_polymer":
			return {
				"covering": "printed_polymer",
				"wear_mult": 0.75,
				"maintenance_bonus": 1.05,
				"fab_bonus": 1.12,
				"bio_bonus": 1.00,
				"crop_bonus": 1.15,
				"animal_bonus": 1.00,
				"telemetry_bonus": 0.98,
				"thermal_dissipation_mult": 0.95,
				"passive_heal_pct_per_h": 0.0,
			}
		"bioprinted_skin":
			# Note: COVERING_SPECS["bioprinted_skin"]["wear_mult"] (0.70) models chassis abrasion
			# shielding in M8 step_hours(), whereas M9 covering specialization uses 0.88 for soft
			# dermal stress wear, offset by vascular-perfusion passive wear healing below.
			var heal_rate := 0.0
			if robots.has(robot_id):
				var sm: Variant = (robots[robot_id] as Dictionary).get("skin_metrics", {})
				if sm is Dictionary and not (sm as Dictionary).is_empty():
					var perf := clampf(_sanitize_finite((sm as Dictionary).get("vascular_perfusion_pct", 0.0), 0.0), 0.0, 100.0)
					if perf >= 60.0:
						heal_rate = snappedf(0.4 + ((perf - 60.0) / 40.0) * 1.6, 0.001)
			return {
				"covering": "bioprinted_skin",
				"wear_mult": 0.88,
				"maintenance_bonus": 0.95,
				"fab_bonus": 1.00,
				"bio_bonus": 1.18,
				"crop_bonus": 1.10,
				"animal_bonus": 1.20,
				"telemetry_bonus": 1.00,
				"thermal_dissipation_mult": 1.02,
				"passive_heal_pct_per_h": heal_rate,
			}
		"legacy_printed_shell":
			return {
				"covering": "legacy_printed_shell",
				"wear_mult": 1.00,
				"maintenance_bonus": 1.00,
				"fab_bonus": 1.00,
				"bio_bonus": 1.00,
				"crop_bonus": 1.00,
				"animal_bonus": 1.00,
				"telemetry_bonus": 1.00,
				"thermal_dissipation_mult": 1.00,
				"passive_heal_pct_per_h": 0.0,
			}
		_:
			return {
				"covering": "none",
				"wear_mult": 1.00,
				"maintenance_bonus": 1.00,
				"fab_bonus": 1.00,
				"bio_bonus": 1.00,
				"crop_bonus": 1.00,
				"animal_bonus": 1.00,
				"telemetry_bonus": 1.10,
				"thermal_dissipation_mult": 1.12,
				"passive_heal_pct_per_h": 0.0,
			}


func _autonomous_task_live_need(task_id: String, needs: Dictionary) -> float:
	var crop_need := clampf(_sanitize_nonneg(needs.get("crop_need", 0.35), 0.35), 0.0, 1.0)
	var pw_need := clampf(_sanitize_nonneg(needs.get("power_water_need", 0.35), 0.35), 0.0, 1.0)
	var bio_active := bool(needs.get("bioprint_active", false))
	var fab_active := bool(needs.get("fab_active", false))
	var surf_need := clampf(_sanitize_nonneg(needs.get("surface_need", 0.25), 0.25), 0.0, 1.0)
	var storm_active := bool(needs.get("storm_active", false))

	match task_id:
		"tend_crops":
			return crop_need
		"maintain_power_water":
			return pw_need
		"assist_bioprinting":
			return 0.75 if bio_active else 0.0
		"run_drone_fabrication":
			return 0.75 if fab_active else 0.0
		"patrol_surface_yard":
			return surf_need * (0.45 if storm_active else 1.0)
		"experiment_motor_lab":
			return 0.25
		_:
			return 0.0


func _choose_autonomous_task(robot: Dictionary, needs: Dictionary, assigned_counts: Dictionary) -> String:
	var role := str(robot.get("role_focus", "general")).strip_edges().to_lower()
	var crop_need := clampf(_sanitize_nonneg(needs.get("crop_need", 0.35), 0.35), 0.0, 1.0)
	var pw_need := clampf(_sanitize_nonneg(needs.get("power_water_need", 0.35), 0.35), 0.0, 1.0)
	var bio_active := bool(needs.get("bioprint_active", false))
	var fab_active := bool(needs.get("fab_active", false))
	var surf_need := clampf(_sanitize_nonneg(needs.get("surface_need", 0.25), 0.25), 0.0, 1.0)
	var storm_active := bool(needs.get("storm_active", false))

	var candidates: Array[String] = [
		"tend_crops",
		"maintain_power_water",
		"assist_bioprinting",
		"run_drone_fabrication",
		"patrol_surface_yard",
		"experiment_motor_lab",
	]

	var best_task := ""
	var best_score := 0.001

	for cand in candidates:
		var base_need := _autonomous_task_live_need(cand, needs)
		var score := base_need

		# Role affinity weighting
		match role:
			"grow_room_tending", "agriculture":
				if cand == "tend_crops":
					score = (crop_need * 1.6 + 0.45) if crop_need > 0.001 else 0.0
			"maintenance":
				if cand == "maintain_power_water":
					score = (pw_need * 1.60 + 0.65) if pw_need > 0.001 else 0.0
				elif cand == "patrol_surface_yard":
					var eff_surf := surf_need * (0.45 if storm_active else 1.0)
					score = (eff_surf * 1.05 + 0.15) if eff_surf > 0.001 else 0.0
			"bioprinting_assist", "bio_lab":
				if cand == "assist_bioprinting":
					score = 1.45 if bio_active else 0.0
				elif cand == "tend_crops" and crop_need > 0.001:
					score += 0.15
			"drone_fabrication", "fabrication":
				if cand == "run_drone_fabrication":
					score = 1.45 if fab_active else 0.0
				elif cand == "maintain_power_water" and pw_need > 0.001:
					score += 0.15
			"motor_lab_subject":
				if cand == "experiment_motor_lab":
					score = 1.25
			_:
				# General role avoids motor lab unless nothing else is active, and spreads load
				if cand == "experiment_motor_lab":
					score = 0.05
				var crowd := int(assigned_counts.get(cand, 0))
				if score > 0.001 and crowd > 0:
					score = maxf(0.01, score - 0.08 * float(crowd))

		if score > best_score:
			best_score = score
			best_task = cand

	if not best_task.is_empty():
		return best_task

	# Fallback so active autonomous robots keep busy usefully
	match role:
		"grow_room_tending", "agriculture":
			return "tend_crops"
		"maintenance":
			return "maintain_power_water"
		"motor_lab_subject":
			return "experiment_motor_lab"
		_:
			var fallbacks: Array[String] = ["tend_crops", "maintain_power_water", "patrol_surface_yard"]
			if storm_active:
				fallbacks = ["maintain_power_water", "tend_crops"]
			var pick := fallbacks[0]
			var min_cnt := int(assigned_counts.get(pick, 0))
			for fb in fallbacks:
				var c := int(assigned_counts.get(fb, 0))
				if c < min_cnt:
					min_cnt = c
					pick = fb
			return pick


func _reassign_task_count(counts: Dictionary, old_task: String, new_task: String) -> void:
	if old_task == new_task:
		return
	if not old_task.is_empty() and old_task != "idle" and old_task != "recharge_dock":
		counts[old_task] = maxi(0, int(counts.get(old_task, 0)) - 1)
	if not new_task.is_empty() and new_task != "idle" and new_task != "recharge_dock":
		counts[new_task] = int(counts.get(new_task, 0)) + 1


func step_autonomous_fleet(dt_h: float, settlement_needs: Dictionary = {}) -> Dictionary:
	var active_counts: Dictionary = {}
	for t_id in VALID_ASSIGNED_TASKS:
		active_counts[t_id] = 0

	var zero_res := {
		"crop_health_bonus_per_h": 0.0,
		"power_water_repair_per_h": 0.0,
		"bioprint_speed_mult": 1.0,
		"bioprint_sterility_bonus_per_h": 0.0,
		"fab_speed_mult": 1.0,
		"animal_care_bonus_per_h": 0.0,
		"motor_lab_telemetry_bonus": 1.0,
		"active_workers_by_task": active_counts,
	}
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		for rid in get_robot_ids():
			var task_cur := str((robots[rid] as Dictionary).get("assigned_task", "idle"))
			if not VALID_ASSIGNED_TASKS.has(task_cur):
				task_cur = "idle"
			active_counts[task_cur] = int(active_counts[task_cur]) + 1
		return zero_res

	var safe_dt := dt_h
	var needs: Dictionary = settlement_needs if settlement_needs is Dictionary else {}
	var p_frac := clampf(_sanitize_nonneg(needs.get("power_available_frac", 1.0), 1.0), 0.0, 1.0)
	var already_stepped_in_substep := bool(needs.get("_already_stepped_in_substep", false)) or bool(needs.get("_already_stepped_charging", false))
	var crop_need_v := clampf(_sanitize_nonneg(needs.get("crop_need", 0.35), 0.35), 0.0, 1.0)
	var pw_need_v := clampf(_sanitize_nonneg(needs.get("power_water_need", 0.35), 0.35), 0.0, 1.0)

	var crop_bonus_sum := 0.0
	var pw_repair_sum := 0.0
	var bio_speed_add := 0.0
	var bio_sterility_sum := 0.0
	var fab_speed_add := 0.0
	var animal_care_sum := 0.0
	var motor_telem_add := 0.0

	var robot_ids := get_robot_ids()
	# Pre-seed current autonomous work counts so load-balancing is unbiased by robot ID order
	var assigned_counts: Dictionary = {}
	for rid in robot_ids:
		var rr: Dictionary = robots[rid]
		if str(rr.get("current_task", "idle")) != "idle":
			continue
		var cur_t := str(rr.get("assigned_task", "idle"))
		if VALID_ASSIGNED_TASKS.has(cur_t) and cur_t != "idle" and cur_t != "recharge_dock":
			assigned_counts[cur_t] = int(assigned_counts.get(cur_t, 0)) + 1

	for rid in robot_ids:
		var r: Dictionary = robots[rid]
		var cur_assigned := str(r.get("assigned_task", "idle"))
		if not VALID_ASSIGNED_TASKS.has(cur_assigned):
			cur_assigned = "idle"
			r["assigned_task"] = "idle"
		var cmd_task := str(r.get("current_task", "idle"))

		# Yield completely when an explicit M1-M8 command task is active (no dual-stepping!)
		if cmd_task != "idle":
			r["thermal_throttle"] = float(r.get("motor_temp_c", 28.0)) >= OVERHEAT_AMBER_C
			active_counts[cur_assigned] = int(active_counts.get(cur_assigned, 0)) + 1
			continue

		var max_bat := maxf(100.0, _sanitize_nonneg(r.get("max_battery_wh", 1800.0), 1800.0))
		var bat_wh := clampf(_sanitize_nonneg(r.get("battery_wh", max_bat), max_bat), 0.0, max_bat)
		var bat_pct := (bat_wh / max_bat) * 100.0
		var temp_c := clampf(_sanitize_finite(r.get("motor_temp_c", 28.0), 28.0), -20.0, MAX_TEMP_C)
		var wear_pct := clampf(_sanitize_nonneg(r.get("wear_pct", 0.0), 0.0), 0.0, 100.0)
		var auto_on := bool(r.get("auto_assign", true))
		var can_charge := (p_frac > 0.05) and bool(r.get("charging_enabled", true))
		var cov_spec := get_covering_specialization(rid)

		# 1. Autonomous task selection with battery hysteresis (gated on can_charge!)
		if auto_on:
			if bat_pct < AUTO_RECHARGE_ENTER_PCT and can_charge:
				if cur_assigned != "recharge_dock":
					_reassign_task_count(assigned_counts, cur_assigned, "recharge_dock")
					cur_assigned = "recharge_dock"
					r["assigned_task"] = "recharge_dock"
					r["task_progress"] = 0.0
			elif cur_assigned == "recharge_dock":
				if bat_pct >= AUTO_RECHARGE_EXIT_PCT or not can_charge:
					var next_after_charge := _choose_autonomous_task(r, needs, assigned_counts)
					_reassign_task_count(assigned_counts, cur_assigned, next_after_charge)
					cur_assigned = next_after_charge
					r["assigned_task"] = cur_assigned
					r["task_progress"] = 0.0
			else:
				var role := str(r.get("role_focus", "general")).strip_edges().to_lower()
				var specialty_ready := (
					(role in ["bioprinting_assist", "bio_lab"] and bool(needs.get("bioprint_active", false)) and cur_assigned != "assist_bioprinting")
					or (role in ["drone_fabrication", "fabrication"] and bool(needs.get("fab_active", false)) and cur_assigned != "run_drone_fabrication")
					or (role in ["grow_room_tending", "agriculture"] and crop_need_v >= 0.25 and cur_assigned != "tend_crops")
					or (role == "maintenance" and pw_need_v >= 0.25 and cur_assigned != "maintain_power_water")
				)
				var live_need := _autonomous_task_live_need(cur_assigned, needs)
				if cur_assigned == "idle" or live_need <= 0.001 or specialty_ready:
					var next_t := _choose_autonomous_task(r, needs, assigned_counts)
					if next_t != cur_assigned:
						_reassign_task_count(assigned_counts, cur_assigned, next_t)
						cur_assigned = next_t
						r["assigned_task"] = cur_assigned
						r["task_progress"] = 0.0

		# 2. Execute autonomous shift physics (charging, cooling, passive skin heal, wear & work output)
		var therm_mult := clampf(float(cov_spec.get("thermal_dissipation_mult", 1.0)), 0.5, 2.0)
		var wear_mult := clampf(float(cov_spec.get("wear_mult", 1.0)), 0.2, 2.0)
		var heal_rate := maxf(0.0, float(cov_spec.get("passive_heal_pct_per_h", 0.0)))
		var draw_kw := maxf(0.05, _sanitize_nonneg(r.get("draw_kw", 0.46), 0.46))

		if cur_assigned == "recharge_dock":
			var at_workshop := (str(r.get("zone", "")) == "robot_workshop") or bool(r.get("docked_at_workshop", false))
			var workshop_already_charged := already_stepped_in_substep and at_workshop
			if can_charge and not workshop_already_charged:
				var charge_w := CHARGER_RATE_KW * 1000.0 * p_frac * CHARGER_EFFICIENCY
				bat_wh = clampf(bat_wh + charge_w * safe_dt, 0.0, max_bat)
				r["battery_wh"] = bat_wh
				bat_pct = (bat_wh / max_bat) * 100.0
			r["task_progress"] = clampf(bat_pct / 100.0, 0.0, 1.0)
			if not already_stepped_in_substep:
				var dock_decay := exp(-THERMAL_COOL_RATE_PER_H * therm_mult * safe_dt)
				var dock_eq := AMBIENT_TEMP_C + 5.0
				temp_c = clampf(dock_eq + (temp_c - dock_eq) * dock_decay, -20.0, MAX_TEMP_C)
				r["motor_temp_c"] = temp_c
			if heal_rate > 0.0:
				wear_pct = clampf(wear_pct - heal_rate * safe_dt, 0.0, 100.0)
				r["wear_pct"] = wear_pct
			if auto_on and bat_pct >= AUTO_RECHARGE_EXIT_PCT:
				var resumed := _choose_autonomous_task(r, needs, assigned_counts)
				_reassign_task_count(assigned_counts, cur_assigned, resumed)
				cur_assigned = resumed
				r["assigned_task"] = cur_assigned
				r["task_progress"] = 0.0
		elif cur_assigned == "idle":
			if not already_stepped_in_substep:
				var idle_decay := exp(-THERMAL_COOL_RATE_PER_H * therm_mult * safe_dt)
				var idle_eq := AMBIENT_TEMP_C + 2.0
				temp_c = clampf(idle_eq + (temp_c - idle_eq) * idle_decay, -20.0, MAX_TEMP_C)
				r["motor_temp_c"] = temp_c
			if heal_rate > 0.0:
				wear_pct = clampf(wear_pct - heal_rate * safe_dt, 0.0, 100.0)
				r["wear_pct"] = wear_pct
		else:
			# Active autonomous work task (path_blocked or depleted robots emit zero ghost work)
			var throttled := temp_c >= OVERHEAT_AMBER_C
			var eff := 1.0
			if bat_wh <= 1e-3 or bool(r.get("path_blocked", false)):
				eff = 0.0
			else:
				if temp_c >= OVERHEAT_RED_C:
					eff *= 0.40
				elif throttled:
					eff *= 0.65
				if bat_pct < 15.0:
					eff *= 0.60
				if wear_pct >= 80.0:
					eff *= 0.75

			if eff > 0.0:
				var prog := _sanitize_nonneg(r.get("task_progress", 0.0), 0.0)
				r["task_progress"] = fposmod(prog + safe_dt * 0.45 * eff, 1.0)

				var auto_draw_wh := draw_kw * 0.18 * 1000.0 * safe_dt
				bat_wh = maxf(0.0, bat_wh - auto_draw_wh)
				r["battery_wh"] = bat_wh
				var work_eq := AMBIENT_TEMP_C + (14.0 / therm_mult)
				if already_stepped_in_substep:
					# step_hours() already applied cooling this substep; only apply positive work warming
					if temp_c < work_eq:
						var warm_alpha := 1.0 - exp(-THERMAL_COOL_RATE_PER_H * therm_mult * safe_dt)
						temp_c = clampf(temp_c + (work_eq - temp_c) * warm_alpha, -20.0, MAX_TEMP_C)
						r["motor_temp_c"] = temp_c
				else:
					var work_decay := exp(-THERMAL_COOL_RATE_PER_H * therm_mult * safe_dt)
					temp_c = clampf(work_eq + (temp_c - work_eq) * work_decay, -20.0, MAX_TEMP_C)
					r["motor_temp_c"] = temp_c
				wear_pct = clampf(wear_pct + 0.08 * wear_mult * safe_dt, 0.0, 100.0)
				r["wear_pct"] = wear_pct

				# Bioprinted vascular skin gently heals wear during bio-lab assistance too
				if cur_assigned == "assist_bioprinting" and heal_rate > 0.0:
					wear_pct = clampf(wear_pct - heal_rate * 0.85 * safe_dt, 0.0, 100.0)
					r["wear_pct"] = wear_pct

				match cur_assigned:
					"tend_crops":
						crop_bonus_sum += 1.2 * float(cov_spec.get("crop_bonus", 1.0)) * eff
					"maintain_power_water":
						pw_repair_sum += 1.0 * float(cov_spec.get("maintenance_bonus", 1.0)) * eff
					"assist_bioprinting":
						var bb := float(cov_spec.get("bio_bonus", 1.0))
						bio_speed_add += 0.18 * bb * eff
						bio_sterility_sum += 2.5 * bb * eff
					"run_drone_fabrication":
						fab_speed_add += 0.20 * float(cov_spec.get("fab_bonus", 1.0)) * eff
					"patrol_surface_yard":
						animal_care_sum += 1.0 * float(cov_spec.get("animal_bonus", 1.0)) * eff
					"experiment_motor_lab":
						motor_telem_add += 0.12 * float(cov_spec.get("telemetry_bonus", 1.0)) * eff

		r["thermal_throttle"] = float(r.get("motor_temp_c", 28.0)) >= OVERHEAT_AMBER_C
		active_counts[cur_assigned] = int(active_counts.get(cur_assigned, 0)) + 1

	return {
		"crop_health_bonus_per_h": clampf(crop_bonus_sum, 0.0, 6.0),
		"power_water_repair_per_h": clampf(pw_repair_sum, 0.0, 6.0),
		"bioprint_speed_mult": clampf(1.0 + bio_speed_add, 1.0, 2.0),
		"bioprint_sterility_bonus_per_h": clampf(bio_sterility_sum, 0.0, 8.0),
		"fab_speed_mult": clampf(1.0 + fab_speed_add, 1.0, 2.0),
		"animal_care_bonus_per_h": clampf(animal_care_sum, 0.0, 6.0),
		"motor_lab_telemetry_bonus": clampf(1.0 + motor_telem_add, 1.0, 2.0),
		"active_workers_by_task": active_counts,
	}


func sync_fleet_hazards(hazards: HazardEngine, now_h: float) -> void:
	if hazards == null:
		return
	var safe_now := _sanitize_nonneg(now_h, 0.0)
	for rid in get_robot_ids():
		_sync_robot_hazards(rid, robots[rid], hazards, safe_now)


func _sanitize_ascii_token(raw: String, fallback: String, max_len: int = 64) -> String:
	var out := ""
	for i in range(raw.length()):
		var cp := raw.unicode_at(i)
		if cp >= 32 and cp <= 126:
			out += char(cp)
	out = out.strip_edges()
	if out.length() > max_len:
		out = out.substr(0, max_len).strip_edges()
	return fallback if out.is_empty() else out


func run_humanoid_experiment(
	robot_id: String,
	experiment_id: String,
	biome_id: String = BiomeConfig.DEFAULT_BIOME_ID,
	gravity_g: float = 1.0,
	now_h: float = 0.0
) -> Dictionary:
	if not robots.has(robot_id):
		return {"ok": false, "reason": "unknown_robot", "robot_id": robot_id}
	var clean_exp := experiment_id.strip_edges().to_lower()
	if not VALID_EXPERIMENTS.has(clean_exp):
		return {
			"ok": false,
			"reason": "invalid_experiment",
			"robot_id": robot_id,
			"experiment_id": clean_exp,
		}
	if is_nan(gravity_g) or is_inf(gravity_g) or gravity_g < 0.05 or gravity_g > 3.0:
		return {"ok": false, "reason": "invalid_gravity", "robot_id": robot_id}
	if is_nan(now_h) or is_inf(now_h) or now_h < 0.0 or now_h > 1e12:
		return {"ok": false, "reason": "invalid_time", "robot_id": robot_id}

	var clean_biome := _sanitize_ascii_token(biome_id, BiomeConfig.DEFAULT_BIOME_ID, 64)
	var r: Dictionary = robots[robot_id]
	var archetype := str(r.get("archetype", "standard_anthro"))
	var covering := get_robot_covering(robot_id)
	var cov_spec := get_covering_specialization(robot_id)
	var installed: Dictionary = r.get("installed_parts", {})
	var mass_kg := maxf(10.0, _sanitize_nonneg(r.get("mass_kg", 54.0), 54.0))
	var speed_mps := maxf(0.4, _sanitize_nonneg(r.get("speed_mps", BASE_WALK_SPEED_MPS), BASE_WALK_SPEED_MPS))
	var heat_factor := clampf(_sanitize_finite(r.get("motor_heat_factor", 1.0), 1.0), 0.25, 3.0)
	var max_bat := maxf(100.0, _sanitize_nonneg(r.get("max_battery_wh", 1800.0), 1800.0))
	var bat_wh := clampf(_sanitize_nonneg(r.get("battery_wh", max_bat), max_bat), 0.0, max_bat)
	var bat_frac := bat_wh / max_bat
	var temp_c := clampf(_sanitize_finite(r.get("motor_temp_c", 28.0), 28.0), -20.0, MAX_TEMP_C)
	var wear_pct := clampf(_sanitize_nonneg(r.get("wear_pct", 0.0), 0.0), 0.0, 100.0)
	var pre_throttled := temp_c >= OVERHEAT_AMBER_C
	var therm_mult := clampf(float(cov_spec.get("thermal_dissipation_mult", 1.0)), 0.5, 2.0)
	var wear_mult := clampf(float(cov_spec.get("wear_mult", 1.0)), 0.2, 2.0)
	var telem_bonus := float(cov_spec.get("telemetry_bonus", 1.0))

	var metrics: Dictionary = {}
	var summary_str := ""

	match clean_exp:
		"locomotion_benchmark":
			var arch_stab := 94.5 if archetype == "heavy_utility" else (90.5 if archetype == "compact_lab" else 92.5)
			var sensor_bonus := 2.5 if str(installed.get("sensor_head", "")) == "sensor_head_lidar_bio" else 0.0
			var chassis_bonus := 2.0 if str(installed.get("chassis", "")) == "chassis_carbon_agile" else 0.0
			var grav_stab_pen := 6.5 * maxf(0.0, 1.0 - gravity_g) + 5.5 * maxf(0.0, gravity_g - 1.0)
			var com_stab := snappedf(
				clampf(
					arch_stab + sensor_bonus + chassis_bonus - grav_stab_pen - wear_pct * 0.14 - (1.0 - bat_frac) * 8.0 - (12.0 if pre_throttled else 0.0),
					20.0,
					99.8
				),
				0.01
			)
			var cov_mass_mult := 1.09 if covering == "printed_metal" else (1.03 if covering == "printed_polymer" else (1.01 if covering == "bioprinted_skin" else 1.0))
			var peak_torque := snappedf(
				mass_kg * gravity_g * 1.15 * cov_mass_mult * (1.0 + wear_pct * 0.003),
				0.01
			)
			var energy_wh_km := snappedf(
				((mass_kg * (0.45 + 0.55 * gravity_g) * 1.95) / maxf(0.5, speed_mps)) * cov_mass_mult * (1.0 + wear_pct * 0.0025 + (0.12 if pre_throttled else 0.0)),
				0.01
			)
			var arch_sym := 95.8 if archetype == "compact_lab" else (95.2 if archetype == "heavy_utility" else 96.8)
			var gait_sym := snappedf(
				clampf(
					arch_sym - 4.0 * maxf(0.0, 1.0 - gravity_g) - wear_pct * 0.18 - (6.0 if bat_frac < 0.15 else 0.0) - (8.0 if pre_throttled else 0.0),
					30.0,
					99.9
				),
				0.01
			)
			var telem_fid := snappedf(
				clampf(
					88.0 * telem_bonus + (2.0 if str(installed.get("sensor_head", "")) == "sensor_head_lidar_bio" else 0.0) - (5.0 if pre_throttled else 0.0),
					40.0,
					99.9
				),
				0.01
			)
			metrics = {
				"com_stability_pct": com_stab,
				"peak_joint_torque_nm": peak_torque,
				"energy_wh_per_km": energy_wh_km,
				"gait_symmetry_pct": gait_sym,
				"telemetry_fidelity_pct": telem_fid,
			}
			# Honest physical side-effects
			r["battery_wh"] = maxf(0.0, bat_wh - 22.0 * (0.5 + 0.5 * gravity_g))
			r["motor_temp_c"] = clampf(temp_c + (4.5 * gravity_g * heat_factor) / therm_mult, -20.0, MAX_TEMP_C)
			r["wear_pct"] = clampf(wear_pct + 0.35 * gravity_g * wear_mult, 0.0, 100.0)
			summary_str = "Locomotion (%.2fg): stab %.1f%%, torque %.1f Nm, %.1f Wh/km, telem %.1f%%" % [
				gravity_g,
				com_stab,
				peak_torque,
				energy_wh_km,
				telem_fid,
			]

		"dexterous_manipulation":
			var arm_id := str(installed.get("arm", ""))
			var grip_id := str(installed.get("gripper", ""))
			var arm_mult := 0.45 if arm_id == "arm_precision_micro" else (1.45 if arm_id == "arm_heavy_actuator" else 1.0)
			var grip_mult := 0.62 if grip_id == "gripper_dexterous_5f" else (1.65 if grip_id == "gripper_heavy_clamp" else 1.0)
			var cov_acc_mult := 0.80 if covering == "bioprinted_skin" else (1.15 if covering == "printed_metal" else (0.96 if covering == "printed_polymer" else 0.94))
			var pipette_um := snappedf(
				clampf(
					(48.0 * arm_mult * grip_mult * cov_acc_mult + wear_pct * 0.65 + (28.0 if pre_throttled else 0.0) + (18.0 if bat_frac < 0.10 else 0.0)) * (0.95 + 0.05 * gravity_g),
					8.0,
					500.0
				),
				0.01
			)
			var grip_comp_delta := 14.0 if grip_id == "gripper_dexterous_5f" else (-22.0 if grip_id == "gripper_heavy_clamp" else 0.0)
			var cov_comp_delta := 7.5 if covering == "bioprinted_skin" else (-8.0 if covering == "printed_metal" else (2.0 if covering == "printed_polymer" else 3.0))
			var finger_comp := snappedf(
				clampf(78.0 + grip_comp_delta + cov_comp_delta - wear_pct * 0.15 - (9.0 if pre_throttled else 0.0), 20.0, 99.8),
				0.01
			)
			var base_cycle := 12.8 if archetype == "compact_lab" else (17.2 if archetype == "heavy_utility" else 14.2)
			var cycle_s := snappedf(
				base_cycle
				* (0.85 if grip_id == "gripper_dexterous_5f" else 1.0)
				* (0.90 if arm_id == "arm_precision_micro" else 1.0)
				* (0.94 if covering == "bioprinted_skin" else 1.0)
				* (1.35 if pre_throttled else 1.0)
				* (1.25 if bat_frac < 0.10 else 1.0)
				* (1.0 + wear_pct * 0.003),
				0.01
			)
			var grip_stab := snappedf(
				clampf(
					88.0
					+ (6.0 if grip_id == "gripper_dexterous_5f" else 0.0)
					+ (4.5 if covering == "bioprinted_skin" else (-3.0 if covering == "printed_metal" else 0.0))
					- wear_pct * 0.16
					- (10.0 if pre_throttled else 0.0)
					- (8.0 if bat_frac < 0.10 else 0.0),
					25.0,
					99.8
				),
				0.01
			)
			metrics = {
				"pipette_accuracy_um": pipette_um,
				"finger_compliance_pct": finger_comp,
				"cycle_time_s": cycle_s,
				"grip_stability_pct": grip_stab,
			}
			r["battery_wh"] = maxf(0.0, bat_wh - 14.0)
			r["motor_temp_c"] = clampf(temp_c + (3.0 * heat_factor) / therm_mult, -20.0, MAX_TEMP_C)
			r["wear_pct"] = clampf(wear_pct + 0.20 * wear_mult, 0.0, 100.0)
			summary_str = "Dexterity: pipette %.1f um, compliance %.1f%%, cycle %.1f s" % [
				pipette_um,
				finger_comp,
				cycle_s,
			]

		"thermal_wear_stress":
			var heat_rise := (24.0 + 6.0 * gravity_g) * heat_factor / therm_mult
			var peak_temp := clampf(temp_c + heat_rise, -20.0, MAX_TEMP_C)
			var throttled_now := peak_temp >= OVERHEAT_AMBER_C
			var delta_wear := snappedf(
				clampf((3.2 + 0.8 * gravity_g) * wear_mult * (1.35 if throttled_now else 1.0), 0.1, 25.0),
				0.01
			)
			var margin_c := snappedf(OVERHEAT_RED_C - peak_temp, 0.01)
			r["motor_temp_c"] = peak_temp
			r["wear_pct"] = clampf(wear_pct + delta_wear, 0.0, 100.0)
			r["battery_wh"] = maxf(0.0, bat_wh - 45.0)
			metrics = {
				"peak_actuator_temp_c": snappedf(peak_temp, 0.01),
				"delta_wear_pct": delta_wear,
				"thermal_margin_c": margin_c,
				"throttled": throttled_now,
			}
			summary_str = "Thermal/Wear Stress: peak %.1f C, +%.2f%% wear, margin %.1f C%s" % [
				peak_temp,
				delta_wear,
				margin_c,
				" [THROTTLED]" if throttled_now else "",
			]

		"vascular_skin_flex":
			var wearing_skin := (covering == "bioprinted_skin")
			if not wearing_skin:
				metrics = {
					"perfusion_retention_pct": 0.0,
					"follicle_retention_pct": 0.0,
					"dermal_strain_pct": 0.0,
					"wearing_bioprinted_skin": false,
				}
				r["battery_wh"] = maxf(0.0, bat_wh - 8.0)
				r["motor_temp_c"] = clampf(temp_c + 1.5 / therm_mult, -20.0, MAX_TEMP_C)
				summary_str = "Vascular Skin Flex: no bioprinted_skin equipped (0% biological reading)"
			else:
				var sm_raw: Variant = r.get("skin_metrics", {})
				var sm: Dictionary = _sanitize_skin_metrics(sm_raw as Dictionary) if (sm_raw is Dictionary and not (sm_raw as Dictionary).is_empty()) else _default_skin_metrics()
				var base_perf := float(sm["vascular_perfusion_pct"])
				var base_fol := float(sm["hair_follicle_density_per_cm2"])
				var strain := snappedf(
					clampf(8.5 + 3.2 * gravity_g + wear_pct * 0.12 + (4.5 if pre_throttled else 0.0), 2.0, 45.0),
					0.01
				)
				var perf_loss := strain * 0.18 + maxf(0.0, temp_c - 42.0) * 0.35
				var perf_ret := snappedf(clampf(base_perf - perf_loss, 15.0, 100.0), 0.01)
				var fol_ret := snappedf(
					clampf((base_fol / 150.0) * 100.0 - strain * 0.15 - (8.0 if pre_throttled else 0.0), 10.0, 100.0),
					0.01
				)
				metrics = {
					"perfusion_retention_pct": perf_ret,
					"follicle_retention_pct": fol_ret,
					"dermal_strain_pct": strain,
					"wearing_bioprinted_skin": true,
				}
				r["battery_wh"] = maxf(0.0, bat_wh - 12.0)
				r["motor_temp_c"] = clampf(temp_c + 2.2 / therm_mult, -20.0, MAX_TEMP_C)
				r["wear_pct"] = clampf(wear_pct + 0.25 * wear_mult, 0.0, 100.0)
				sm["vascular_perfusion_pct"] = clampf(base_perf - perf_loss * 0.12, 50.0, 100.0)
				r["skin_metrics"] = sm
				summary_str = "Vascular Skin Flex: perfusion %.1f%%, follicles %.1f%%, strain %.1f%%" % [
					perf_ret,
					fol_ret,
					strain,
				]

	var final_throttled := float(r.get("motor_temp_c", 28.0)) >= OVERHEAT_AMBER_C
	r["thermal_throttle"] = final_throttled

	var seq := _next_experiment_seq
	_next_experiment_seq += 1
	var run_id := "exp-%04d" % seq
	var safe_robot_name := str(r.get("name", robot_id))
	if safe_robot_name.length() > 64:
		safe_robot_name = safe_robot_name.substr(0, 64)
	var safe_summary := summary_str
	if safe_summary.length() > 512:
		safe_summary = safe_summary.substr(0, 512)
	var run_dict := {
		"run_id": run_id,
		"seq": seq,
		"robot_id": robot_id,
		"robot_name": safe_robot_name,
		"experiment_id": clean_exp,
		"biome_id": clean_biome,
		"gravity_g": snappedf(gravity_g, 0.001),
		"covering": covering,
		"archetype": archetype,
		"sim_hours": snappedf(now_h, 0.001),
		"thermal_throttle": final_throttled,
		"summary": safe_summary,
		"metrics": metrics,
	}
	experiment_runs.append(run_dict)
	while experiment_runs.size() > MAX_EXPERIMENT_RUNS:
		experiment_runs.pop_front()

	return {
		"ok": true,
		"reason": "",
		"run": run_dict.duplicate(true),
	}


func get_experiment_runs(robot_id: String = "") -> Array:
	var filter_id := robot_id.strip_edges()
	var out: Array = []
	for item in experiment_runs:
		if item is Dictionary:
			var d: Dictionary = item
			if filter_id.is_empty() or str(d.get("robot_id", "")) == filter_id:
				out.append(d.duplicate(true))
	return out


func export_experiment_runs_json(robot_id: String = "") -> String:
	var runs := get_experiment_runs(robot_id)
	var payload := {
		"schema": "living-settlement-sim/experiment-runs/1",
		"simulation_only": true,
		"physical_operation_authorized": false,
		"robot_filter": robot_id.strip_edges(),
		"run_count": runs.size(),
		"runs": runs,
	}
	return JSON.stringify(payload, "  ", true)


static func is_valid_nonzero_hex_sha(raw: String) -> bool:
	var s := raw.strip_edges().to_lower()
	if s.length() != 40 or s == ZERO_GIT_SHA:
		return false
	for i in range(40):
		var cp := s.unicode_at(i)
		var is_digit := (cp >= 48 and cp <= 57)
		var is_hex_lower := (cp >= 97 and cp <= 102)
		if not is_digit and not is_hex_lower:
			return false
	return true


static var _pinned_anthro_sha_loaded: bool = false
static var _pinned_anthro_sha_cache: String = ""
static var _pinned_companion_shas_loaded: bool = false
static var _pinned_companion_shas_cache: Dictionary = {}
static var _pinned_summary_cache: Dictionary = {}


static func _read_pinned_anthro_repo_sha() -> String:
	if _pinned_anthro_sha_loaded:
		return _pinned_anthro_sha_cache
	_pinned_anthro_sha_loaded = true
	_pinned_anthro_sha_cache = ""
	if not FileAccess.file_exists(ANTHRO_PIN_RES_PATH):
		return ""
	var f := FileAccess.open(ANTHRO_PIN_RES_PATH, FileAccess.READ)
	if f == null:
		return ""
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		return ""
	var sha := str((parsed as Dictionary).get("source_commit_sha", "")).strip_edges().to_lower()
	_pinned_anthro_sha_cache = sha if is_valid_nonzero_hex_sha(sha) else ""
	return _pinned_anthro_sha_cache


static func _ensure_pinned_companion_shas_loaded() -> void:
	if _pinned_companion_shas_loaded:
		return
	_pinned_companion_shas_loaded = true
	_pinned_companion_shas_cache = {}
	if not FileAccess.file_exists(COMPANION_PIN_RES_PATH):
		return
	var f := FileAccess.open(COMPANION_PIN_RES_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		return
	var repos_var: Variant = (parsed as Dictionary).get("repos", {})
	if not (repos_var is Dictionary):
		return
	for raw_id in (repos_var as Dictionary).keys():
		var rid := str(raw_id).strip_edges()
		if rid.is_empty():
			continue
		var entry_var: Variant = (repos_var as Dictionary).get(raw_id, null)
		if not (entry_var is Dictionary):
			continue
		var sha := str((entry_var as Dictionary).get("source_commit_sha", "")).strip_edges().to_lower()
		if is_valid_nonzero_hex_sha(sha):
			_pinned_companion_shas_cache[rid] = sha


static func read_pinned_companion_repo_sha(repo_id: String) -> String:
	var clean_repo := repo_id.strip_edges()
	if clean_repo == "humanoid-robotics":
		return _read_pinned_anthro_repo_sha()
	if clean_repo.is_empty():
		return ""
	_ensure_pinned_companion_shas_loaded()
	return str(_pinned_companion_shas_cache.get(clean_repo, ""))


static func get_pinned_companion_repo_ids() -> Array[String]:
	var ids: Array[String] = []
	if not _read_pinned_anthro_repo_sha().is_empty():
		ids.append("humanoid-robotics")
	_ensure_pinned_companion_shas_loaded()
	var comp_ids: Array[String] = []
	for k in _pinned_companion_shas_cache.keys():
		comp_ids.append(str(k))
	comp_ids.sort()
	for cid in comp_ids:
		if not ids.has(cid):
			ids.append(cid)
	return ids


static func _is_valid_pinned_repo_id(repo_id: String) -> bool:
	var n := repo_id.length()
	if n == 0 or n > 64:
		return false
	for i in range(n):
		var c := repo_id.unicode_at(i)
		var is_alnum := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
		if i == 0:
			if not is_alnum:
				return false
		elif not (is_alnum or c == 45 or c == 95):
			return false
	return true


static func read_pinned_companion_summary(repo_id: String) -> Dictionary:
	var clean_repo := repo_id.strip_edges()
	if not _is_valid_pinned_repo_id(clean_repo):
		return {}
	if _pinned_summary_cache.has(clean_repo):
		return (_pinned_summary_cache[clean_repo] as Dictionary).duplicate(true)
	var res_path := "res://data/companions/%s.summary.json" % clean_repo
	if not FileAccess.file_exists(res_path):
		return {}
	var f := FileAccess.open(res_path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		return {}
	_pinned_summary_cache[clean_repo] = (parsed as Dictionary).duplicate(true)
	return (_pinned_summary_cache[clean_repo] as Dictionary).duplicate(true)


static func is_reserved_contribution_id(cid: String) -> bool:
	var low := cid.strip_edges().to_lower()
	if low.is_empty() or low == "schema" or low == "readme":
		return true
	if low.begins_with("schema.") or low.begins_with("schema_") or low.begins_with("example_"):
		return true
	return false


static func get_allowed_promotion_directions(repo_id: String = "humanoid-robotics") -> Array[String]:
	var out: Array[String] = []
	var clean_repo := repo_id.strip_edges()
	if REPO_PROMOTION_DIRECTIONS.has(clean_repo):
		for d in (REPO_PROMOTION_DIRECTIONS[clean_repo] as Array):
			out.append(str(d))
		return out
	for rk in REPO_PROMOTION_DIRECTIONS.keys():
		for d in (REPO_PROMOTION_DIRECTIONS[rk] as Array):
			var ds := str(d)
			if not out.has(ds):
				out.append(ds)
	return out


static func sanitize_contribution_slug(raw: String, fallback: String = "contrib-run") -> String:
	var out := ""
	var trimmed := raw.strip_edges()
	for i in range(trimmed.length()):
		var cp := trimmed.unicode_at(i)
		var is_alpha_num := ((cp >= 48 and cp <= 57) or (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122))
		var is_punct := (cp == 45 or cp == 46 or cp == 95)
		if is_alpha_num or is_punct:
			out += char(cp)
		elif cp == 32 or cp == 47:
			if not out.is_empty() and not out.ends_with("-"):
				out += "-"
		if out.length() >= 95:
			break
	while not out.is_empty():
		var first_cp := out.unicode_at(0)
		var first_ok := ((first_cp >= 48 and first_cp <= 57) or (first_cp >= 65 and first_cp <= 90) or (first_cp >= 97 and first_cp <= 122))
		if first_ok:
			break
		out = out.substr(1)
	if out.length() < 3:
		return fallback
	return out


static func has_disallowed_host_path(text: String) -> bool:
	var lower := text.to_lower()
	if lower.contains("/workspace/") or lower.contains("/home/") or lower.contains("/users/"):
		return true
	if lower.contains("c:\\") or lower.contains("d:\\"):
		return true
	return false


static func sanitize_promotion_notes(raw: String) -> String:
	var clean := ""
	for i in range(raw.length()):
		var cp := raw.unicode_at(i)
		if cp == 0:
			continue
		if cp == 10 or cp == 9 or (cp >= 32 and cp <= 126):
			clean += char(cp)
		elif cp == 13:
			continue
		if clean.length() >= MAX_PROMOTION_NOTES_CHARS:
			break
	return clean.strip_edges()


static func _json_values_are_finite(val: Variant) -> bool:
	if val is float:
		return is_finite(float(val))
	if val is Array:
		for item in (val as Array):
			if not _json_values_are_finite(item):
				return false
	elif val is Dictionary:
		for k in (val as Dictionary).keys():
			if not _json_values_are_finite((val as Dictionary)[k]):
				return false
	return true


static func validate_promotion_bundle_dict(bundle: Variant, repo_id: String = "") -> Dictionary:
	if not (bundle is Dictionary):
		return {"ok": false, "reason": "bundle_not_dict"}
	var d := bundle as Dictionary
	if str(d.get("schema", "")) != PROMOTION_BUNDLE_SCHEMA:
		return {"ok": false, "reason": "invalid_schema"}
	if not (d.get("simulation_only", null) is bool) or not bool(d.get("simulation_only", false)):
		return {"ok": false, "reason": "simulation_only_must_be_true"}
	if not (d.get("physical_operation_authorized", null) is bool) or bool(d.get("physical_operation_authorized", true)):
		return {"ok": false, "reason": "physical_operation_must_be_false"}
	if not (d.get("manufacturing_release", null) is bool) or bool(d.get("manufacturing_release", true)):
		return {"ok": false, "reason": "manufacturing_release_must_be_false"}
	if not (d.get("human_review_required", null) is bool) or not bool(d.get("human_review_required", false)):
		return {"ok": false, "reason": "human_review_required_must_be_true"}

	var cid := str(d.get("contribution_id", ""))
	if cid.length() < 3 or cid.length() > 96 or cid.contains("..") or sanitize_contribution_slug(cid, "") != cid or is_reserved_contribution_id(cid):
		return {"ok": false, "reason": "invalid_contribution_id"}

	var created_at := str(d.get("created_at", ""))
	if created_at.length() < 19 or not created_at.contains("T"):
		return {"ok": false, "reason": "invalid_created_at"}

	var save_id := str(d.get("save_id", ""))
	if save_id.is_empty() or save_id.length() > 128:
		return {"ok": false, "reason": "invalid_save_id"}

	var sim_sha := str(d.get("sim_sha", "")).strip_edges().to_lower()
	if sim_sha == ZERO_GIT_SHA:
		return {"ok": false, "reason": "zero_sim_sha_rejected"}
	if not sim_sha.is_empty() and sim_sha != "auto" and not is_valid_nonzero_hex_sha(sim_sha):
		return {"ok": false, "reason": "invalid_sim_sha"}

	var repo_sha := str(d.get("repo_sha", "")).strip_edges().to_lower()
	if repo_sha == ZERO_GIT_SHA:
		return {"ok": false, "reason": "invalid_repo_sha"}
	if not repo_sha.is_empty() and repo_sha != "auto" and not is_valid_nonzero_hex_sha(repo_sha):
		return {"ok": false, "reason": "invalid_repo_sha"}

	var author_v: Variant = d.get("author", null)
	if not (author_v is Dictionary):
		return {"ok": false, "reason": "invalid_author"}
	var author := author_v as Dictionary
	var handle := str(author.get("handle", "")).strip_edges()
	var mode := str(author.get("mode", "")).strip_edges()
	if handle.is_empty() or handle.length() > MAX_PROMOTION_HANDLE_CHARS or not VALID_PROMOTION_AUTHOR_MODES.has(mode):
		return {"ok": false, "reason": "invalid_author_fields"}

	var target_repo := repo_id.strip_edges()
	var effective_repo := target_repo if not target_repo.is_empty() else "humanoid-robotics"
	var allowed_dirs := get_allowed_promotion_directions(effective_repo)
	var dir_v: Variant = d.get("direction", null)
	if dir_v is String:
		var dir_str := str(dir_v).strip_edges()
		if dir_str.is_empty() or not allowed_dirs.has(dir_str):
			return {"ok": false, "reason": "invalid_direction"}
	elif dir_v is Dictionary:
		if (dir_v as Dictionary).is_empty():
			return {"ok": false, "reason": "invalid_direction"}
	else:
		return {"ok": false, "reason": "invalid_direction"}

	var metrics_v: Variant = d.get("metrics", null)
	if not (metrics_v is Dictionary) or (metrics_v as Dictionary).is_empty():
		return {"ok": false, "reason": "metrics_must_be_non_empty_object"}
	var metrics := metrics_v as Dictionary
	if not _json_values_are_finite(metrics):
		return {"ok": false, "reason": "non_finite_metrics"}
	if effective_repo == "humanoid-robotics":
		if metrics.has("benchmark_id") and not VALID_EXPERIMENTS.has(str(metrics["benchmark_id"])):
			return {"ok": false, "reason": "invalid_benchmark_id"}
		if metrics.has("runs"):
			if not (metrics["runs"] is Array):
				return {"ok": false, "reason": "runs_must_be_array"}
			for item in (metrics["runs"] as Array):
				if not (item is Dictionary):
					return {"ok": false, "reason": "run_entry_must_be_dict"}
				var r := item as Dictionary
				if not VALID_EXPERIMENTS.has(str(r.get("experiment_id", ""))):
					return {"ok": false, "reason": "invalid_run_experiment_id"}
				if not VALID_COVERINGS.has(str(r.get("covering", ""))):
					return {"ok": false, "reason": "invalid_run_covering"}
				if not VALID_ARCHETYPES.has(str(r.get("archetype", ""))):
					return {"ok": false, "reason": "invalid_run_archetype"}
	elif metrics.has("runs") and not (metrics["runs"] is Array):
		return {"ok": false, "reason": "runs_must_be_array"}

	var notes := str(d.get("notes", ""))
	if notes.length() > MAX_PROMOTION_NOTES_CHARS or has_disallowed_host_path(notes):
		return {"ok": false, "reason": "invalid_notes"}

	if effective_repo == "anagen":
		var forbidden_slug := "geroscience" + "-compound-atlas"
		if JSON.stringify(d).to_lower().contains(forbidden_slug):
			return {"ok": false, "reason": "domain_boundary_violation"}
		if metrics.has("authorizing") and metrics["authorizing"] is bool and bool(metrics["authorizing"]):
			return {"ok": false, "reason": "domain_boundary_violation"}
		if metrics.has("human_owner_approval_required") and (not (metrics["human_owner_approval_required"] is bool) or not bool(metrics["human_owner_approval_required"])):
			return {"ok": false, "reason": "domain_boundary_violation"}
	elif effective_repo == "bioprinting-workbench":
		if metrics.has("publicationReviewStatus") and str(metrics["publicationReviewStatus"]) != "not-approved":
			return {"ok": false, "reason": "domain_boundary_violation"}
		for fk in ["claimsTissueViability", "claimsPrintability", "biologicalMaterialPresent", "clinicalOrSurgicalRelease"]:
			if metrics.has(fk) and metrics[fk] is bool and bool(metrics[fk]):
				return {"ok": false, "reason": "domain_boundary_violation"}
	elif effective_repo == "regen-workbench":
		if metrics.has("scientific_review") and str(metrics["scientific_review"]) != "not_established_by_this_tool":
			return {"ok": false, "reason": "domain_boundary_violation"}
		for fk in ["confirmatory_claim_allowed", "physical_or_clinical_authorization", "clinical_or_cosmetic_intervention_authorized"]:
			if metrics.has(fk) and metrics[fk] is bool and bool(metrics[fk]):
				return {"ok": false, "reason": "domain_boundary_violation"}
	elif effective_repo == "reversible-iris-color-change":
		if metrics.has("pooled_across_scenarios") and (not (metrics["pooled_across_scenarios"] is bool) or bool(metrics["pooled_across_scenarios"])):
			return {"ok": false, "reason": "domain_boundary_violation"}
		for fk in ["human_intervention_authorized", "confirmatory_claim_allowed", "missing_strata_coerced_to_zero", "pooled"]:
			if metrics.has(fk) and metrics[fk] is bool and bool(metrics[fk]):
				return {"ok": false, "reason": "domain_boundary_violation"}
		for pk in ["pooled_wilson_ci", "wilson_ci", "wilson_interval", "pooled_estimate", "pooled_ci", "pooled_p_value", "pooled_scenarios"]:
			if metrics.has(pk):
				return {"ok": false, "reason": "domain_boundary_violation"}
	elif effective_repo == "base-editing-hub":
		for fk in ["guide_design_or_protocol_provided", "personal_genome_accepted", "clinical_or_therapeutic_authorized", "confirmatory_claim_allowed"]:
			if metrics.has(fk) and metrics[fk] is bool and bool(metrics[fk]):
				return {"ok": false, "reason": "domain_boundary_violation"}

	return {"ok": true}


func build_promotion_bundle_payload(options: Dictionary = {}) -> Dictionary:
	var target_repo := str(options.get("repo_id", "humanoid-robotics")).strip_edges()
	if target_repo.is_empty():
		target_repo = "humanoid-robotics"
	var robot_filter := str(options.get("robot_id", "")).strip_edges()
	var runs := get_experiment_runs(robot_filter)
	var day_count := int(options.get("day_count", 1))
	var sim_hours_val := float(options.get("sim_hours", 0.0))
	if not is_finite(sim_hours_val) or sim_hours_val < 0.0:
		sim_hours_val = 0.0
	var gravity_g_val := float(options.get("gravity_g", 0.165))
	if not is_finite(gravity_g_val) or gravity_g_val <= 0.0:
		gravity_g_val = 0.165
	var biome_id := _sanitize_ascii_token(str(options.get("biome_id", "lunar_baseline")), "lunar_baseline", 48)
	if biome_id.is_empty():
		biome_id = "lunar_baseline"

	var allowed_dirs := get_allowed_promotion_directions(target_repo)
	var default_dir := allowed_dirs[0] if not allowed_dirs.is_empty() else "benchmark_run"
	var raw_dir_v: Variant = options.get("direction", default_dir)
	var direction_val: Variant = default_dir
	var direction_slug := default_dir
	if raw_dir_v is Dictionary and not (raw_dir_v as Dictionary).is_empty():
		direction_val = (raw_dir_v as Dictionary).duplicate(true)
		direction_slug = str((raw_dir_v as Dictionary).get("kind", default_dir)).strip_edges().to_lower()
		if direction_slug.is_empty():
			direction_slug = default_dir
	else:
		var raw_direction := str(raw_dir_v).strip_edges().to_lower()
		direction_val = raw_direction if allowed_dirs.has(raw_direction) else default_dir
		direction_slug = str(direction_val)

	var raw_mode := str(options.get("author_mode", "external_contributor")).strip_edges().to_lower()
	var author_mode := raw_mode if VALID_PROMOTION_AUTHOR_MODES.has(raw_mode) else "external_contributor"

	var raw_handle := sanitize_promotion_notes(str(options.get("author_handle", "")))
	if raw_handle.is_empty() or has_disallowed_host_path(raw_handle):
		raw_handle = "local-owner" if author_mode == "single_user" else "external-contributor"
	raw_handle = raw_handle.substr(0, MAX_PROMOTION_HANDLE_CHARS)

	var raw_sim_sha := str(options.get("sim_sha", "")).strip_edges().to_lower()
	var sim_sha := ""
	if is_valid_nonzero_hex_sha(raw_sim_sha):
		sim_sha = raw_sim_sha
	elif raw_sim_sha == "auto":
		sim_sha = "auto"

	var raw_repo_sha := str(options.get("repo_sha", "")).strip_edges().to_lower()
	var repo_sha := ""
	if is_valid_nonzero_hex_sha(raw_repo_sha):
		repo_sha = raw_repo_sha
	elif raw_repo_sha == "auto":
		repo_sha = "auto"
	else:
		repo_sha = read_pinned_companion_repo_sha(target_repo)

	var custom_metrics_v: Variant = options.get("custom_metrics", null)
	var metrics: Dictionary = {}
	var run_count_for_cid := 0
	var digest_extra: Variant = {}
	if custom_metrics_v is Dictionary and not (custom_metrics_v as Dictionary).is_empty():
		metrics = (custom_metrics_v as Dictionary).duplicate(true)
		metrics["day_count"] = day_count
		metrics["sim_hours"] = snappedf(sim_hours_val, 0.001)
		metrics["biome_id"] = biome_id
		run_count_for_cid = int(metrics.get("run_count", 1))
		digest_extra = metrics
	else:
		var exp_ids: Array[String] = []
		var coverings_tested: Array[String] = []
		var archetypes_tested: Array[String] = []
		var latest_benchmark_id := ""
		var max_peak_temp := 0.0
		var efficiency_sum := 0.0
		var efficiency_n := 0
		for item in runs:
			if not (item is Dictionary):
				continue
			var r := item as Dictionary
			var eid := str(r.get("experiment_id", ""))
			if VALID_EXPERIMENTS.has(eid):
				latest_benchmark_id = eid
				if not exp_ids.has(eid):
					exp_ids.append(eid)
			var cov := str(r.get("covering", ""))
			if VALID_COVERINGS.has(cov) and not coverings_tested.has(cov):
				coverings_tested.append(cov)
			var arch := str(r.get("archetype", ""))
			if VALID_ARCHETYPES.has(arch) and not archetypes_tested.has(arch):
				archetypes_tested.append(arch)
			var m_v: Variant = r.get("metrics", {})
			if m_v is Dictionary:
				var md := m_v as Dictionary
				var pt := float(md.get("peak_temp_c", 0.0))
				if is_finite(pt) and pt > max_peak_temp:
					max_peak_temp = pt
				if md.has("thermal_headroom_c"):
					var thr := float(md.get("thermal_headroom_c", 0.0))
					if is_finite(thr):
						efficiency_sum += thr
						efficiency_n += 1

		var fleet_coverings: Dictionary = {}
		for rid in get_robot_ids():
			var rb: Dictionary = robots[rid]
			fleet_coverings[rid] = str(rb.get("covering", DEFAULT_COVERING))

		metrics = {
			"run_count": runs.size(),
			"fleet_count": robots.size(),
			"day_count": day_count,
			"sim_hours": snappedf(sim_hours_val, 0.001),
			"biome_id": biome_id,
			"gravity_g": snappedf(gravity_g_val, 0.001),
			"experiment_ids": exp_ids,
			"coverings_tested": coverings_tested,
			"archetypes_tested": archetypes_tested,
			"fleet_coverings": fleet_coverings,
			"max_peak_temp_c": snappedf(max_peak_temp, 0.01),
			"avg_thermal_headroom_c": snappedf(efficiency_sum / float(efficiency_n), 0.01) if efficiency_n > 0 else 0.0,
			"runs": runs,
		}
		if not latest_benchmark_id.is_empty():
			metrics["benchmark_id"] = latest_benchmark_id
		run_count_for_cid = runs.size()
		digest_extra = fleet_coverings

	var created_at := str(options.get("created_at", "")).strip_edges()
	if created_at.length() < 19 or not created_at.contains("T"):
		created_at = Time.get_datetime_string_from_system(true) + "Z"

	var digest_seed := JSON.stringify({
		"repo_id": target_repo,
		"direction": direction_val,
		"biome_id": biome_id,
		"day": day_count,
		"runs": run_count_for_cid,
		"extra": digest_extra,
		"created_at": created_at,
	})
	var short_hash := digest_seed.sha256_text().substr(0, 8)
	var save_id := str(options.get("save_id", "")).strip_edges()
	if save_id.is_empty() or save_id.length() > 128:
		save_id = "save7-day%03d-%s" % [maxi(1, day_count), short_hash]

	var default_cid := "contrib-%s-d%03d-r%02d-%s" % [direction_slug.replace("_", "-"), maxi(1, day_count), maxi(0, run_count_for_cid), short_hash]
	var raw_cid := str(options.get("contribution_id", ""))
	var contrib_id := sanitize_contribution_slug(raw_cid, default_cid) if not raw_cid.strip_edges().is_empty() else sanitize_contribution_slug(default_cid, "contrib-run-001")
	if is_reserved_contribution_id(contrib_id):
		contrib_id = sanitize_contribution_slug(default_cid, "contrib-run-001")

	var notes := sanitize_promotion_notes(str(options.get("notes", "")))
	if has_disallowed_host_path(notes):
		notes = ""
	var sim_sha_pinned := is_valid_nonzero_hex_sha(sim_sha)
	if not sim_sha_pinned and sim_sha != "auto" and bool(options.get("append_unpinned_note", true)):
		var pin_note := "SIM_SHA_UNPINNED: Run from exported build/Hub or pin 40-hex sim_sha before submitting a PR."
		if notes.is_empty():
			notes = pin_note
		elif notes.length() + pin_note.length() + 3 <= MAX_PROMOTION_NOTES_CHARS:
			notes = notes + " | " + pin_note

	return {
		"schema": PROMOTION_BUNDLE_SCHEMA,
		"contribution_id": contrib_id,
		"created_at": created_at,
		"save_id": save_id,
		"sim_sha": sim_sha,
		"repo_sha": repo_sha,
		"author": {
			"handle": raw_handle,
			"mode": author_mode,
		},
		"direction": direction_val,
		"metrics": metrics,
		"notes": notes,
		"simulation_only": true,
		"physical_operation_authorized": false,
		"manufacturing_release": false,
		"human_review_required": true,
	}


func export_promotion_bundle_json(options: Dictionary = {}) -> String:
	return JSON.stringify(build_promotion_bundle_payload(options), "  ", true)


func _csv_escape_cell(raw_val: String, neutralize_formula: bool = true) -> String:
	var has_leading_ctl := false
	if not raw_val.is_empty():
		var first_raw_cp := raw_val.unicode_at(0)
		if first_raw_cp == 9 or first_raw_cp == 10 or first_raw_cp == 13:
			has_leading_ctl = true
	var ascii_only := ""
	for i in range(raw_val.length()):
		var cp := raw_val.unicode_at(i)
		if cp == 9 or cp == 10 or cp == 13:
			ascii_only += " "
		elif cp >= 32 and cp <= 126:
			ascii_only += char(cp)
		else:
			ascii_only += "?"
	var safe := ascii_only
	if neutralize_formula and not safe.is_empty():
		var trimmed_left := safe.lstrip(" \t\r\n")
		var leading_trigger := (not trimmed_left.is_empty()) and (trimmed_left.substr(0, 1) in ["=", "+", "-", "@"])
		if has_leading_ctl or leading_trigger:
			safe = "'" + safe
	var needs_quote := safe.contains(",") or safe.contains("\"") or safe.contains("\n") or safe.contains("\r")
	if needs_quote:
		return "\"" + safe.replace("\"", "\"\"") + "\""
	return safe


func export_experiment_runs_csv(robot_id: String = "") -> String:
	var lines: Array[String] = [
		"run_id,seq,robot_id,robot_name,experiment_id,biome_id,gravity_g,covering,archetype,sim_hours,thermal_throttle,summary,metrics_json"
	]
	for item in get_experiment_runs(robot_id):
		var d: Dictionary = item
		var metrics_str := JSON.stringify(d.get("metrics", {}), "", true)
		var row: Array[String] = [
			_csv_escape_cell(str(d.get("run_id", "")), true),
			_csv_escape_cell(str(int(d.get("seq", 0))), false),
			_csv_escape_cell(str(d.get("robot_id", "")), true),
			_csv_escape_cell(str(d.get("robot_name", "")), true),
			_csv_escape_cell(str(d.get("experiment_id", "")), true),
			_csv_escape_cell(str(d.get("biome_id", "")), true),
			_csv_escape_cell("%.3f" % float(d.get("gravity_g", 1.0)), false),
			_csv_escape_cell(str(d.get("covering", "none")), true),
			_csv_escape_cell(str(d.get("archetype", "standard_anthro")), true),
			_csv_escape_cell("%.3f" % float(d.get("sim_hours", 0.0)), false),
			"true" if bool(d.get("thermal_throttle", false)) else "false",
			_csv_escape_cell(str(d.get("summary", "")), true),
			_csv_escape_cell(metrics_str, true),
		]
		lines.append(",".join(row))
	return "\n".join(lines) + "\n"


## Syncs live 3D visual pose back into authoritative sim state (used by RobotVisual3D during 1x-10x follow/walk).
func sync_robot_pose(robot_id: String, pos: Vector3, zone_id: String = "") -> bool:
	if not robots.has(robot_id):
		return false
	if is_nan(pos.x) or is_nan(pos.y) or is_nan(pos.z) or is_inf(pos.x) or is_inf(pos.y) or is_inf(pos.z):
		return false
	var r: Dictionary = robots[robot_id]
	r["position"] = pos
	if not zone_id.strip_edges().is_empty():
		var canonical := resolve_zone(zone_id)
		if not canonical.is_empty():
			r["zone"] = canonical
			r["docked_at_workshop"] = (canonical == "robot_workshop")
	else:
		# Infer nearest zone on same level so fast-forward reconciliation snaps to the right room
		var best_zone := str(r.get("zone", "central_atrium"))
		var best_dist := INF
		for zid in ZONE_WAYPOINTS.keys():
			var wp: Vector3 = ZONE_WAYPOINTS[zid]
			if absf(wp.y - pos.y) > 3.5:
				continue
			var d := pos.distance_to(wp)
			if d < best_dist:
				best_dist = d
				best_zone = str(zid)
		r["zone"] = best_zone
		r["docked_at_workshop"] = (best_zone == "robot_workshop")
	return true


## Pre-flight T5 <-> T6 seam: SettlementSim and RobotVisual3D report corridor/navmesh blocks here.
func set_robot_path_blocked(
	robot_id: String,
	blocked: bool,
	reason: String = "",
	hazards: HazardEngine = null,
	now_h: float = 0.0
) -> bool:
	if not robots.has(robot_id):
		return false
	var r: Dictionary = robots[robot_id]
	r["path_blocked"] = blocked
	r["path_blocked_reason"] = reason.strip_edges() if blocked else ""
	var hid := "robot_path_blocked_%s" % robot_id
	if blocked:
		if str(r.get("state", "")) != "battery_depleted":
			r["state"] = "path_blocked"
		var suffix := (": " + str(r["path_blocked_reason"])) if not str(r["path_blocked_reason"]).is_empty() else ""
		_raise(
			hazards,
			hid,
			"amber",
			str(r.get("zone", "central_atrium")),
			"%s path blocked%s" % [str(r.get("name", robot_id)), suffix],
			_sanitize_nonneg(now_h, 0.0)
		)
	else:
		_clear(hazards, hid)
		if str(r.get("state", "")) == "path_blocked":
			var task := str(r.get("current_task", "idle"))
			if task == "follow_player":
				r["state"] = "following"
			elif task == "idle":
				r["state"] = "docked" if is_docked_at_workshop(robot_id) else "idle"
			elif str(r.get("zone", "")) != str(r.get("target_zone", "")):
				r["state"] = "moving"
			else:
				r["state"] = "working"
	return true


func recompute_robot_specs(robot_id: String) -> void:
	if not robots.has(robot_id):
		return
	var r: Dictionary = robots[robot_id]
	var installed: Dictionary = r.get("installed_parts", {})

	var total_mass := 0.0
	var total_battery_wh := 0.0
	var total_power_kw := 0.0
	var speed_mult := 1.0
	var heat_factor := 1.0
	var skill_set: Dictionary = {}

	for slot in PART_SLOTS:
		var part_id := str(installed.get(slot, ""))
		if part_id.is_empty() or not _parts_catalog.has(part_id):
			continue
		var spec: Dictionary = _parts_catalog[part_id]
		total_mass += _sanitize_nonneg(spec.get("mass_kg", 0.0), 0.0)
		total_battery_wh += _sanitize_nonneg(spec.get("battery_wh_bonus", 0.0), 0.0)
		total_power_kw += _sanitize_nonneg(spec.get("power_kw", 0.0), 0.0)
		var part_speed := _sanitize_finite(spec.get("speed_mult", 1.0), 1.0)
		if part_speed > 0.05:
			speed_mult *= part_speed
		var part_heat := _sanitize_finite(spec.get("motor_heat_factor", 1.0), 1.0)
		if part_heat > 0.05:
			heat_factor *= part_heat
		var skills: Array = spec.get("skills_unlocked", [])
		for sk in skills:
			var sk_str := str(sk).strip_edges()
			if not sk_str.is_empty():
				skill_set[sk_str] = true

	var cov_spec := _get_covering_spec(get_robot_covering(robot_id))
	var cov_speed_mult := _sanitize_finite(cov_spec.get("speed_mult", 1.0), 1.0)
	if cov_speed_mult > 0.05:
		speed_mult *= cov_speed_mult

	var unlocked: Array[String] = []
	for sk_key in skill_set.keys():
		unlocked.append(str(sk_key))
	unlocked.sort()

	var safe_max_bat := maxf(100.0, total_battery_wh)
	var safe_speed_mult := clampf(speed_mult, 0.35, 2.5)
	var safe_heat_factor := clampf(heat_factor, 0.25, 3.0)

	r["mass_kg"] = maxf(1.0, total_mass)
	r["max_battery_wh"] = safe_max_bat
	r["battery_wh"] = clampf(_sanitize_nonneg(r.get("battery_wh", safe_max_bat), safe_max_bat), 0.0, safe_max_bat)
	r["draw_kw"] = maxf(0.05, total_power_kw)
	r["draw_w"] = float(r["draw_kw"]) * 1000.0
	r["speed_mult"] = safe_speed_mult
	r["speed_mps"] = clampf(BASE_WALK_SPEED_MPS * safe_speed_mult, 0.4, 4.0)
	r["motor_heat_factor"] = safe_heat_factor
	r["unlocked_skills"] = unlocked

	# Refresh task strain evaluation against updated parts/skills
	var eval := _evaluate_task_fit(r, str(r.get("current_task", "idle")))
	r["under_equipped_task"] = bool(eval["under_equipped"])
	r["strain_mult"] = float(eval["strain_mult"])


func _evaluate_task_fit(robot: Dictionary, task_type: String) -> Dictionary:
	var warnings: Array[String] = []
	var under_equipped := false
	var strain_mult := 1.0

	if not TASK_SPECS.has(task_type):
		return {"warnings": warnings, "under_equipped": false, "strain_mult": 1.0}

	var spec: Dictionary = TASK_SPECS[task_type]
	var rec_skill := str(spec.get("recommended_skill", ""))
	var hint := str(spec.get("recommended_part_hint", ""))
	var unlocked: Array = robot.get("unlocked_skills", [])
	var installed: Dictionary = robot.get("installed_parts", {})

	if not rec_skill.is_empty() and not unlocked.has(rec_skill):
		under_equipped = true
		strain_mult = 2.0
		var hint_clause := (" (recommended: %s)" % hint) if not hint.is_empty() else ""
		warnings.append(
			"Missing recommended skill '%s'%s; robot will operate slower with elevated motor heat and wear." % [
				rec_skill,
				hint_clause,
			]
		)
	elif task_type == "weightlifting" and str(installed.get("arm", "")) != "arm_heavy_actuator":
		under_equipped = true
		strain_mult = 1.5
		warnings.append(
			"Recommended 'arm_heavy_actuator' is not installed for weightlifting; expect elevated motor heat and actuator wear."
		)

	return {
		"warnings": warnings,
		"under_equipped": under_equipped,
		"strain_mult": strain_mult,
	}


func swap_part(robot_id: String, slot: String, part_id: String, econ: ResearchEconomySim = null) -> Dictionary:
	if not robots.has(robot_id):
		return {"ok": false, "reason": "unknown_robot", "cost_usd": 0.0}
	if not PART_SLOTS.has(slot):
		return {"ok": false, "reason": "invalid_slot", "cost_usd": 0.0}
	if not _parts_catalog.has(part_id):
		return {"ok": false, "reason": "unknown_part", "cost_usd": 0.0}

	var part_spec: Dictionary = _parts_catalog[part_id]
	if str(part_spec.get("slot", "")) != slot:
		return {"ok": false, "reason": "slot_mismatch", "cost_usd": 0.0}

	if not is_docked_at_workshop(robot_id):
		return {"ok": false, "reason": "must_dock_at_workshop", "cost_usd": 0.0}

	var r: Dictionary = robots[robot_id]
	var installed: Dictionary = r["installed_parts"]
	var prev_part_id := str(installed.get(slot, ""))
	if prev_part_id == part_id:
		return {
			"ok": true,
			"reason": "",
			"already_installed": true,
			"robot_id": robot_id,
			"slot": slot,
			"previous_part_id": prev_part_id,
			"part_id": part_id,
			"part_name": str(part_spec.get("name", part_id)),
			"cost_usd": 0.0,
			"from_inventory": true,
			"mass_kg": float(r["mass_kg"]),
			"max_battery_wh": float(r["max_battery_wh"]),
			"speed_mult": float(r["speed_mult"]),
			"speed_mps": float(r["speed_mps"]),
			"motor_heat_factor": float(r["motor_heat_factor"]),
			"unlocked_skills": (r["unlocked_skills"] as Array).duplicate(),
		}

	var spare_count := int(spare_parts.get(part_id, 0))
	var used_spare := spare_count > 0
	var unit_cost := _sanitize_nonneg(part_spec.get("unit_cost_usd", 0.0), 0.0)
	var charged_usd := 0.0

	if not used_spare and unit_cost > 0.0:
		if econ == null:
			return {"ok": false, "reason": "economy_required", "cost_usd": unit_cost}
		var debit := econ.spend_cash(unit_cost, true)
		if not bool(debit.get("ok", false)):
			return {
				"ok": false,
				"reason": str(debit.get("reason", "insufficient_cash")),
				"cost_usd": unit_cost,
			}
		charged_usd = unit_cost

	# Commit inventory & equipped slot swap only after payment succeeds
	if used_spare:
		if spare_count <= 1:
			spare_parts.erase(part_id)
		else:
			spare_parts[part_id] = spare_count - 1
	if not prev_part_id.is_empty():
		spare_parts[prev_part_id] = int(spare_parts.get(prev_part_id, 0)) + 1

	installed[slot] = part_id
	recompute_robot_specs(robot_id)

	return {
		"ok": true,
		"reason": "",
		"already_installed": false,
		"robot_id": robot_id,
		"slot": slot,
		"previous_part_id": prev_part_id,
		"part_id": part_id,
		"part_name": str(part_spec.get("name", part_id)),
		"cost_usd": charged_usd,
		"from_inventory": used_spare,
		"mass_kg": float(r["mass_kg"]),
		"max_battery_wh": float(r["max_battery_wh"]),
		"speed_mult": float(r["speed_mult"]),
		"speed_mps": float(r["speed_mps"]),
		"motor_heat_factor": float(r["motor_heat_factor"]),
		"unlocked_skills": (r["unlocked_skills"] as Array).duplicate(),
	}


## Assigns any valid task without artificial lockouts. Missing recommended skills/parts emit
## clear warnings and cause realistic speed, motor heat, and wear consequences during execution.
func assign_task(robot_id: String, task_type: String, target_zone: String = "") -> Dictionary:
	if not robots.has(robot_id):
		return {"ok": false, "reason": "unknown_robot", "warnings": []}
	if not TASK_TYPES.has(task_type):
		return {"ok": false, "reason": "unknown_task", "warnings": []}

	var r: Dictionary = robots[robot_id]
	var spec: Dictionary = TASK_SPECS[task_type]
	var resolved_target := ""
	if not target_zone.strip_edges().is_empty():
		resolved_target = resolve_zone(target_zone)
		if resolved_target.is_empty():
			return {"ok": false, "reason": "unknown_zone", "warnings": []}
	else:
		resolved_target = str(spec.get("default_zone", ""))
		if resolved_target.is_empty():
			resolved_target = str(r.get("zone", "central_atrium"))

	var fit := _evaluate_task_fit(r, task_type)
	var warnings: Array = fit["warnings"]

	r["current_task"] = task_type
	r["target_zone"] = resolved_target
	r["task_progress_pct"] = 0.0
	r["maintenance_work_h"] = 0.0
	r["under_equipped_task"] = bool(fit["under_equipped"])
	r["strain_mult"] = float(fit["strain_mult"])

	if task_type == "recharge":
		r["charging_enabled"] = true

	var cur_zone := str(r.get("zone", "central_atrium"))
	if task_type == "follow_player":
		r["target_zone"] = ""
		r["docked_at_workshop"] = false
		r["state"] = "path_blocked" if bool(r.get("path_blocked", false)) else "following"
	elif task_type == "idle":
		r["target_zone"] = cur_zone
		r["state"] = "docked" if is_docked_at_workshop(robot_id) else "idle"
	else:
		if cur_zone != resolved_target:
			r["docked_at_workshop"] = false
			r["state"] = "path_blocked" if bool(r.get("path_blocked", false)) else "moving"
		else:
			r["docked_at_workshop"] = (cur_zone == "robot_workshop")
			if task_type == "dock_workshop":
				r["state"] = "docked"
			elif task_type == "recharge":
				r["state"] = "charging"
			else:
				r["state"] = "working"

	if bool(r.get("path_blocked", false)) and cur_zone != resolved_target:
		warnings.append("Path to %s is currently blocked%s." % [
			resolved_target,
			(": " + str(r.get("path_blocked_reason", ""))) if not str(r.get("path_blocked_reason", "")).is_empty() else "",
		])

	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"task_type": task_type,
		"target_zone": str(r["target_zone"]),
		"under_equipped": bool(r["under_equipped_task"]),
		"warnings": warnings,
	}


func dock_at_workshop(robot_id: String) -> Dictionary:
	return assign_task(robot_id, "dock_workshop", "robot_workshop")


## Review Focus #4: "Follow me" MUST clamp SimClock speed to 1.0x so the robot walks faithfully beside the player.
func command_follow(robot_id: String, clock: SimClock = null) -> Dictionary:
	if not robots.has(robot_id):
		return {"ok": false, "reason": "unknown_robot"}

	var r: Dictionary = robots[robot_id]
	r["current_task"] = "follow_player"
	r["target_zone"] = ""
	r["task_progress_pct"] = 0.0
	r["maintenance_work_h"] = 0.0
	r["docked_at_workshop"] = false
	r["under_equipped_task"] = false
	r["strain_mult"] = 1.0
	r["state"] = "path_blocked" if bool(r.get("path_blocked", false)) else "following"

	var speed_clamped := false
	if clock != null:
		if not is_equal_approx(clock.speed_scale, 1.0) or clock.paused:
			speed_clamped = true
		clock.set_speed(1.0)

	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"current_task": "follow_player",
		"speed_clamped": speed_clamped,
		"path_blocked": bool(r.get("path_blocked", false)),
		"path_blocked_reason": str(r.get("path_blocked_reason", "")),
	}


func command_stay(robot_id: String) -> Dictionary:
	if not robots.has(robot_id):
		return {"ok": false, "reason": "unknown_robot"}
	var r: Dictionary = robots[robot_id]
	var cur_zone := str(r.get("zone", "central_atrium"))
	r["current_task"] = "idle"
	r["target_zone"] = cur_zone
	r["task_progress_pct"] = 0.0
	r["maintenance_work_h"] = 0.0
	r["under_equipped_task"] = false
	r["strain_mult"] = 1.0
	r["state"] = "docked" if is_docked_at_workshop(robot_id) else "idle"
	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"zone": cur_zone,
		"current_task": "idle",
	}


## Review Focus #4: Fast-forward jumps cancel follow_player cleanly and snap back onto authoritative waypoints.
func on_fast_forward_started() -> Array[String]:
	var cancelled: Array[String] = []
	for rid in get_robot_ids():
		var r: Dictionary = robots[rid]
		if str(r.get("current_task", "")) == "follow_player":
			var cur_zone := resolve_zone(str(r.get("zone", "central_atrium")))
			if cur_zone.is_empty():
				cur_zone = "central_atrium"
			r["zone"] = cur_zone
			r["position"] = ZONE_WAYPOINTS[cur_zone]
			r["current_task"] = "idle"
			r["target_zone"] = cur_zone
			r["task_progress_pct"] = 0.0
			r["maintenance_work_h"] = 0.0
			r["under_equipped_task"] = false
			r["strain_mult"] = 1.0
			r["docked_at_workshop"] = (cur_zone == "robot_workshop")
			r["state"] = "docked" if bool(r["docked_at_workshop"]) else "idle"
			cancelled.append(rid)
	return cancelled


func repair_robot(robot_id: String, amount_pct: float = 100.0) -> Dictionary:
	if not robots.has(robot_id):
		return {"ok": false, "reason": "unknown_robot"}
	if not is_docked_at_workshop(robot_id):
		return {"ok": false, "reason": "must_dock_at_workshop"}
	var r: Dictionary = robots[robot_id]
	var amt := _sanitize_nonneg(amount_pct, 0.0)
	r["wear_pct"] = clampf(_sanitize_nonneg(r.get("wear_pct", 0.0), 0.0) - amt, 0.0, 100.0)
	return {"ok": true, "reason": "", "wear_pct": float(r["wear_pct"])}


func compute_charging_load_kw(dt_h: float = 0.0) -> float:
	var total_kw := 0.0
	var use_dt := not is_nan(dt_h) and not is_inf(dt_h) and dt_h > 1e-6
	for rid in robots.keys():
		var r: Dictionary = robots[rid]
		var task := str(r.get("current_task", "idle"))
		var assigned := str(r.get("assigned_task", "idle"))
		var at_workshop := str(r.get("zone", "")) == "robot_workshop" or bool(r.get("docked_at_workshop", false))
		var idle_autonomous := assigned in ["idle", "recharge_dock"]
		var wants_charge := (
			(at_workshop and task == "recharge")
			or (at_workshop and task == "dock_workshop" and bool(r.get("charging_enabled", true)))
			or (at_workshop and task == "idle" and idle_autonomous and bool(r.get("charging_enabled", true)))
			or (task == "idle" and assigned == "recharge_dock" and bool(r.get("charging_enabled", true)))
		)
		if wants_charge:
			var bat := _sanitize_nonneg(r.get("battery_wh", 0.0), 0.0)
			var max_bat := maxf(100.0, _sanitize_nonneg(r.get("max_battery_wh", 1800.0), 1800.0))
			var deficit_wh := maxf(0.0, max_bat - bat)
			if deficit_wh > 1e-3:
				if use_dt:
					var avg_kw := deficit_wh / (CHARGER_EFFICIENCY * 1000.0 * dt_h)
					total_kw += minf(CHARGER_RATE_KW, avg_kw)
				else:
					total_kw += CHARGER_RATE_KW
	return total_kw


func get_drone_tending_boost() -> float:
	var boost := 0.0
	for rid in robots.keys():
		var r: Dictionary = robots[rid]
		if str(r.get("current_task", "")) == "drone_fabrication" and str(r.get("zone", "")) == "drone_lab":
			if float(r.get("battery_wh", 0.0)) > 1e-3 and not bool(r.get("path_blocked", false)):
				var eff := 0.55 if bool(r.get("under_equipped_task", false)) else 1.0
				boost += 0.35 * eff
	return clampf(boost, 0.0, 1.5)


func get_research_rate_bonus() -> float:
	var bonus := 0.0
	for rid in robots.keys():
		var r: Dictionary = robots[rid]
		var task := str(r.get("current_task", ""))
		var z := str(r.get("zone", ""))
		if (task == "bioprinting_assist" and z in ["bioprinting_lab", "bio_wing"]) or (task == "regen_lab_assist" and z in ["regen_lab", "bio_wing"]):
			if float(r.get("battery_wh", 0.0)) > 1e-3 and not bool(r.get("path_blocked", false)):
				var eff := 0.55 if bool(r.get("under_equipped_task", false)) else 1.0
				bonus += 0.25 * eff
	return clampf(bonus, 0.0, 1.5)


func _compute_travel_distance_m(from_pos: Vector3, to_pos: Vector3) -> float:
	# Cross-level transit routes via the vertical surface access shaft for honest path length
	var same_level := absf(from_pos.y - to_pos.y) < 1.0
	if same_level:
		return from_pos.distance_to(to_pos)
	var shaft_bottom: Vector3 = ZONE_WAYPOINTS["surface_shaft"]
	var shaft_top: Vector3 = ZONE_WAYPOINTS["surface_yard"]
	if from_pos.y < -1.0:
		return from_pos.distance_to(shaft_bottom) + shaft_bottom.distance_to(shaft_top) + shaft_top.distance_to(to_pos)
	return from_pos.distance_to(shaft_top) + shaft_top.distance_to(shaft_bottom) + shaft_bottom.distance_to(to_pos)


func step_hours(
	dt_h: float,
	bus_power_frac: float,
	hydro: HydroponicCropSim,
	drone_fab: DroneFabSim,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	var empty_result := {
		"charging_kw": 0.0,
		"active_draw_kw": 0.0,
		"completed_tasks": [],
		"drone_tending_boost": get_drone_tending_boost(),
		"research_rate_bonus": get_research_rate_bonus(),
		"maintenance_work_h": 0.0,
		"cleaning_work_h": 0.0,
		"kitchen_work_h": 0.0,
		"animal_training_h": 0.0,
		"recreation_h": 0.0,
		"strength_training_h": 0.0,
	}
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return empty_result

	var safe_dt := dt_h
	var safe_now := _sanitize_nonneg(now_h, 0.0)
	var p_frac := clampf(_sanitize_nonneg(bus_power_frac, 1.0), 0.0, 1.0)

	var total_charging_kw := 0.0
	var total_active_draw_kw := 0.0
	var completed_tasks: Array[Dictionary] = []
	var drone_tending_boost := 0.0
	var research_rate_bonus := 0.0
	var maintenance_work_h := 0.0
	var cleaning_work_h := 0.0
	var kitchen_work_h := 0.0
	var animal_training_h := 0.0
	var recreation_h := 0.0
	var strength_training_h := 0.0

	for rid in get_robot_ids():
		var r: Dictionary = robots[rid]
		# Sanitize mutable state
		var max_bat := maxf(100.0, _sanitize_nonneg(r.get("max_battery_wh", 1800.0), 1800.0))
		r["max_battery_wh"] = max_bat
		r["battery_wh"] = clampf(_sanitize_nonneg(r.get("battery_wh", max_bat), max_bat), 0.0, max_bat)
		r["motor_temp_c"] = clampf(_sanitize_finite(r.get("motor_temp_c", 28.0), 28.0), -20.0, MAX_TEMP_C)
		r["wear_pct"] = clampf(_sanitize_nonneg(r.get("wear_pct", 0.0), 0.0), 0.0, 100.0)
		r["maintenance_work_h"] = _sanitize_nonneg(r.get("maintenance_work_h", 0.0), 0.0)
		var speed_mps := maxf(0.4, _sanitize_nonneg(r.get("speed_mps", BASE_WALK_SPEED_MPS), BASE_WALK_SPEED_MPS))
		var draw_kw := maxf(0.05, _sanitize_nonneg(r.get("draw_kw", 0.46), 0.46))
		var heat_factor := clampf(_sanitize_finite(r.get("motor_heat_factor", 1.0), 1.0), 0.25, 3.0)
		var cov_spec := _get_covering_spec(get_robot_covering(rid))
		var cov_wear_mult := clampf(_sanitize_nonneg(cov_spec.get("wear_mult", 1.0), 1.0), 0.1, 3.0)
		var cov_heat_delta_c := _sanitize_finite(cov_spec.get("heat_delta_c", 0.0), 0.0)

		var task := str(r.get("current_task", "idle"))
		if not TASK_SPECS.has(task):
			task = "idle"
			r["current_task"] = "idle"
		if task != "maintenance":
			r["maintenance_work_h"] = 0.0
		var spec: Dictionary = TASK_SPECS[task]

		# Sync path_blocked hazard each step even if set externally without passing HazardEngine
		var blocked := bool(r.get("path_blocked", false))
		var block_hid := "robot_path_blocked_%s" % rid
		if blocked:
			var reason_str := str(r.get("path_blocked_reason", ""))
			var suffix := (": " + reason_str) if not reason_str.is_empty() else ""
			_raise(
				hazards,
				block_hid,
				"amber",
				str(r.get("zone", "central_atrium")),
				"%s path blocked%s" % [str(r.get("name", rid)), suffix],
				safe_now
			)
		else:
			_clear(hazards, block_hid)

		var cur_zone := str(r.get("zone", "central_atrium"))
		var tgt_zone := str(r.get("target_zone", cur_zone))
		var needs_travel := (not tgt_zone.is_empty()) and (cur_zone != tgt_zone) and (task != "idle") and (task != "follow_player")
		var bat_wh := float(r["battery_wh"])

		# 1. Handle path_blocked during navigation
		if blocked and (needs_travel or task == "follow_player"):
			r["state"] = "path_blocked"
			var idle_wh := draw_kw * 0.12 * 1000.0 * safe_dt
			r["battery_wh"] = maxf(0.0, bat_wh - idle_wh)
			total_active_draw_kw += draw_kw * 0.12
			_step_thermal(r, AMBIENT_TEMP_C + 2.0 + cov_heat_delta_c, safe_dt)
			_sync_robot_hazards(rid, r, hazards, safe_now)
			continue

		# 2. Check workshop charging condition (skip passive idle charging while working autonomously!)
		var at_workshop := (cur_zone == "robot_workshop") or bool(r.get("docked_at_workshop", false))
		var assigned_t := str(r.get("assigned_task", "idle"))
		var is_charging_task := (
			(task == "recharge")
			or (task == "dock_workshop" and bool(r.get("charging_enabled", true)))
			or (task == "idle" and (assigned_t in ["idle", "recharge_dock"]) and bool(r.get("charging_enabled", true)))
		)

		# If robot is battery-depleted and NOT able to charge at workshop right now, it stalls
		if bat_wh <= 1e-6 and not (at_workshop and is_charging_task and p_frac > 0.05):
			r["state"] = "battery_depleted"
			_step_thermal(r, AMBIENT_TEMP_C, safe_dt)
			_sync_robot_hazards(rid, r, hazards, safe_now)
			continue

		# 3. Authoritative waypoint travel
		var work_dt_h := safe_dt
		if needs_travel and ZONE_WAYPOINTS.has(tgt_zone):
			var cur_pos: Vector3 = r.get("position", get_zone_waypoint(cur_zone))
			var tgt_pos: Vector3 = ZONE_WAYPOINTS[tgt_zone]
			var dist_m := _compute_travel_distance_m(cur_pos, tgt_pos)
			var walk_draw_kw := draw_kw * 0.75
			var max_step_m := speed_mps * safe_dt * 3600.0

			if max_step_m >= dist_m - 1e-4:
				var travel_h := dist_m / (speed_mps * 3600.0)
				var energy_needed_wh := walk_draw_kw * 1000.0 * travel_h
				if bat_wh >= energy_needed_wh:
					bat_wh -= energy_needed_wh
					r["battery_wh"] = bat_wh
					r["position"] = tgt_pos
					r["zone"] = tgt_zone
					cur_zone = tgt_zone
					r["docked_at_workshop"] = (cur_zone == "robot_workshop")
					at_workshop = bool(r["docked_at_workshop"])
					work_dt_h = maxf(0.0, safe_dt - travel_h)
					total_active_draw_kw += walk_draw_kw * (travel_h / safe_dt)
					_step_thermal(r, AMBIENT_TEMP_C + 12.0 * heat_factor + cov_heat_delta_c, travel_h)
				else:
					var frac := bat_wh / maxf(1e-6, energy_needed_wh)
					r["position"] = cur_pos.move_toward(tgt_pos, dist_m * frac)
					r["battery_wh"] = 0.0
					r["state"] = "battery_depleted"
					r["docked_at_workshop"] = false
					work_dt_h = 0.0
			else:
				var energy_needed_wh := walk_draw_kw * 1000.0 * safe_dt
				var frac := minf(1.0, bat_wh / maxf(1e-6, energy_needed_wh))
				r["position"] = cur_pos.move_toward(tgt_pos, max_step_m * frac)
				r["battery_wh"] = maxf(0.0, bat_wh - energy_needed_wh * frac)
				r["docked_at_workshop"] = false
				r["state"] = "moving" if frac >= 1.0 - 1e-6 else "battery_depleted"
				total_active_draw_kw += walk_draw_kw * frac
				_step_thermal(r, AMBIENT_TEMP_C + 12.0 * heat_factor + cov_heat_delta_c, safe_dt * frac)
				if frac < 1.0:
					_step_thermal(r, AMBIENT_TEMP_C, safe_dt * (1.0 - frac))
				work_dt_h = 0.0

		if work_dt_h <= 1e-9:
			_sync_robot_hazards(rid, r, hazards, safe_now)
			continue

		# 4. Execute task at destination / current zone
		bat_wh = float(r["battery_wh"])
		if at_workshop and is_charging_task:
			var deficit_wh := maxf(0.0, max_bat - bat_wh)
			if deficit_wh > 1e-3 and p_frac > 0.05:
				var avail_charge_w := CHARGER_RATE_KW * 1000.0 * p_frac * CHARGER_EFFICIENCY
				var added_wh := minf(deficit_wh, avail_charge_w * work_dt_h)
				r["battery_wh"] = clampf(bat_wh + added_wh, 0.0, max_bat)
				var charge_time_frac := (added_wh / maxf(1e-6, avail_charge_w * safe_dt))
				total_charging_kw += CHARGER_RATE_KW * p_frac * clampf(charge_time_frac, 0.0, 1.0)
				r["state"] = "charging"
				r["task_progress_pct"] = clampf((float(r["battery_wh"]) / max_bat) * 100.0, 0.0, 100.0)
				_step_thermal(r, AMBIENT_TEMP_C + 7.0 + cov_heat_delta_c, work_dt_h)
				if float(r["battery_wh"]) >= max_bat - 1e-3 and task == "recharge":
					completed_tasks.append({"robot_id": rid, "task": "recharge", "zone": cur_zone})
			else:
				r["state"] = "docked" if deficit_wh <= 1e-3 or task != "recharge" else "waiting_power"
				r["task_progress_pct"] = clampf((bat_wh / max_bat) * 100.0, 0.0, 100.0)
				_step_thermal(r, AMBIENT_TEMP_C + 2.0 + cov_heat_delta_c, work_dt_h)
			_sync_robot_hazards(rid, r, hazards, safe_now)
			continue

		if task == "idle" or (task == "dock_workshop" and at_workshop):
			var idle_kw := draw_kw * float(spec["load_mult"])
			var used_wh := idle_kw * 1000.0 * work_dt_h
			r["battery_wh"] = maxf(0.0, bat_wh - used_wh)
			r["state"] = "docked" if at_workshop else "idle"
			total_active_draw_kw += idle_kw * (work_dt_h / safe_dt)
			_step_thermal(r, AMBIENT_TEMP_C + float(spec["heat_delta_c"]) + cov_heat_delta_c, work_dt_h)
			_sync_robot_hazards(rid, r, hazards, safe_now)
			continue

		# Active physical job (including follow_player and all 10 settlement tasks)
		var under_eq := bool(r.get("under_equipped_task", false))
		var strain_mult := maxf(1.0, _sanitize_finite(r.get("strain_mult", 1.0), 1.0))
		var eff := 0.55 if under_eq else 1.0
		var load_kw := draw_kw * float(spec["load_mult"]) * (1.35 if under_eq else 1.0)
		var energy_req_wh := load_kw * 1000.0 * work_dt_h
		var usable_frac := minf(1.0, bat_wh / maxf(1e-6, energy_req_wh))
		var effective_h := work_dt_h * usable_frac
		r["battery_wh"] = maxf(0.0, bat_wh - energy_req_wh * usable_frac)
		total_active_draw_kw += load_kw * (effective_h / safe_dt)

		# Thermal integration (analytical exponential toward task equilibrium -> step-size invariant)
		var temp_before := float(r["motor_temp_c"])
		var eq_temp_c := AMBIENT_TEMP_C + float(spec["heat_delta_c"]) * heat_factor * strain_mult + cov_heat_delta_c
		_step_thermal(r, eq_temp_c, effective_h)
		if usable_frac < 1.0:
			_step_thermal(r, AMBIENT_TEMP_C, work_dt_h * (1.0 - usable_frac))

		# Mechanical wear (elevated under under-equipped strain & overheat, modulated by covering protection)
		var temp_mid := 0.5 * (temp_before + float(r["motor_temp_c"]))
		var wear_rate := float(spec["wear_per_h"]) * (3.0 if under_eq else 1.0) * cov_wear_mult
		if temp_mid >= OVERHEAT_RED_C:
			wear_rate += 4.0 * cov_wear_mult
		elif temp_mid >= OVERHEAT_AMBER_C:
			wear_rate += 1.2 * cov_wear_mult
		r["wear_pct"] = clampf(float(r["wear_pct"]) + wear_rate * effective_h, 0.0, 100.0)

		# State & task progress cycle
		if usable_frac < 1.0 - 1e-6:
			r["state"] = "battery_depleted"
		elif task == "follow_player":
			r["state"] = "following"
		else:
			r["state"] = "working"

		var cycle_h := maxf(0.1, float(spec.get("cycle_hours", 1.0)))
		var pct := float(r.get("task_progress_pct", 0.0)) + (effective_h * eff / cycle_h) * 100.0
		while pct >= 100.0 and task != "follow_player":
			pct -= 100.0
			completed_tasks.append({"robot_id": rid, "task": task, "zone": cur_zone})
		r["task_progress_pct"] = clampf(pct, 0.0, 100.0) if task != "follow_player" else 0.0

		# Subsystem effects
		match task:
			"grow_room_tending":
				if cur_zone == "grow_room" and hydro != null and effective_h > 0.0:
					var q_total := eff * effective_h * 0.8
					while q_total > 1e-6:
						var chunk := minf(1.0, q_total)
						hydro.apply_tending(chunk)
						q_total -= chunk
			"cleaning":
				cleaning_work_h += effective_h * eff
				if cur_zone == "grow_room" and hydro != null and effective_h > 0.0:
					hydro.apply_cleaning(10.0 * eff * effective_h)
			"drone_fabrication":
				if cur_zone == "drone_lab" and effective_h > 0.0:
					drone_tending_boost += 0.35 * eff * (effective_h / safe_dt)
			"bioprinting_assist":
				if cur_zone in ["bioprinting_lab", "bio_wing"] and effective_h > 0.0:
					research_rate_bonus += 0.25 * eff * (effective_h / safe_dt)
			"regen_lab_assist":
				if cur_zone in ["regen_lab", "bio_wing"] and effective_h > 0.0:
					research_rate_bonus += 0.25 * eff * (effective_h / safe_dt)
			"maintenance":
				var maint_delta := effective_h * eff
				maintenance_work_h += maint_delta
				if drone_fab != null and drone_fab.maintenance_needed and cur_zone in ["drone_lab", "utility_core"]:
					var accum := _sanitize_nonneg(r.get("maintenance_work_h", 0.0), 0.0) + maint_delta
					if accum >= DRONE_MAINTENANCE_WORK_H - 1e-6:
						drone_fab.perform_maintenance(hazards)
						r["maintenance_work_h"] = 0.0
					else:
						r["maintenance_work_h"] = accum
				else:
					r["maintenance_work_h"] = 0.0
				if cur_zone == "robot_workshop" and effective_h > 0.0:
					for other_id in robots.keys():
						if other_id != rid and is_docked_at_workshop(str(other_id)):
							robots[other_id]["wear_pct"] = maxf(0.0, float(robots[other_id]["wear_pct"]) - 12.0 * eff * effective_h)
			"kitchen_prep":
				kitchen_work_h += effective_h * eff
			"animal_training":
				animal_training_h += effective_h * eff
			"sports_soccer_tennis":
				recreation_h += effective_h * eff
			"weightlifting":
				strength_training_h += effective_h * eff

		_sync_robot_hazards(rid, r, hazards, safe_now)

	return {
		"charging_kw": total_charging_kw,
		"active_draw_kw": total_active_draw_kw,
		"completed_tasks": completed_tasks,
		"drone_tending_boost": clampf(drone_tending_boost, 0.0, 1.5),
		"research_rate_bonus": clampf(research_rate_bonus, 0.0, 1.5),
		"maintenance_work_h": maintenance_work_h,
		"cleaning_work_h": cleaning_work_h,
		"kitchen_work_h": kitchen_work_h,
		"animal_training_h": animal_training_h,
		"recreation_h": recreation_h,
		"strength_training_h": strength_training_h,
	}


func _step_thermal(robot: Dictionary, eq_temp_c: float, dt_h: float) -> void:
	if dt_h <= 0.0:
		return
	var cur_t := clampf(_sanitize_finite(robot.get("motor_temp_c", AMBIENT_TEMP_C), AMBIENT_TEMP_C), -20.0, MAX_TEMP_C)
	var target_t := clampf(_sanitize_finite(eq_temp_c, AMBIENT_TEMP_C), -20.0, MAX_TEMP_C)
	var decay := exp(-THERMAL_COOL_RATE_PER_H * dt_h)
	robot["motor_temp_c"] = clampf(target_t + (cur_t - target_t) * decay, -20.0, MAX_TEMP_C)


func _sync_robot_hazards(robot_id: String, robot: Dictionary, hazards: HazardEngine, now_h: float) -> void:
	var rname := str(robot.get("name", robot_id))
	var zone := str(robot.get("zone", "central_atrium"))
	var temp_c := float(robot.get("motor_temp_c", 28.0))
	var bat_wh := float(robot.get("battery_wh", 0.0))
	var max_bat := maxf(100.0, float(robot.get("max_battery_wh", 1800.0)))
	var soc := bat_wh / max_bat

	var heat_id := "robot_overheat_%s" % robot_id
	if temp_c >= OVERHEAT_RED_C:
		_raise(hazards, heat_id, "red", zone, "%s critical motor overheat (%.1f C)" % [rname, temp_c], now_h)
	elif temp_c >= OVERHEAT_AMBER_C:
		_raise(hazards, heat_id, "amber", zone, "%s elevated motor temperature (%.1f C)" % [rname, temp_c], now_h)
	else:
		_clear(hazards, heat_id)

	var empty_id := "robot_battery_depleted_%s" % robot_id
	var low_id := "robot_battery_low_%s" % robot_id
	if bat_wh <= 1e-6:
		_raise(hazards, empty_id, "red", zone, "%s battery depleted (0 Wh); recharge at workshop" % rname, now_h)
		_clear(hazards, low_id)
	elif soc < 0.20:
		_raise(hazards, low_id, "amber", zone, "%s low battery (%.0f%% / %.0f Wh)" % [rname, soc * 100.0, bat_wh], now_h)
		_clear(hazards, empty_id)
	else:
		_clear(hazards, empty_id)
		_clear(hazards, low_id)


func get_robot_status_summary(robot_id: String) -> String:
	if not robots.has(robot_id):
		return "Unknown robot: %s" % robot_id
	var r: Dictionary = robots[robot_id]
	var bat := float(r.get("battery_wh", 0.0))
	var max_bat := maxf(100.0, float(r.get("max_battery_wh", 1800.0)))
	var pct := (bat / max_bat) * 100.0
	var summary := "%s | Zone: %s | Task: %s (%.0f%%, %s) | Battery: %.0f/%.0f Wh (%.0f%%) | Motor: %.1f C | Wear: %.1f%%" % [
		str(r.get("name", robot_id)),
		str(r.get("zone", "")),
		str(r.get("current_task", "idle")),
		float(r.get("task_progress_pct", 0.0)),
		str(r.get("state", "idle")),
		bat,
		max_bat,
		pct,
		float(r.get("motor_temp_c", 28.0)),
		float(r.get("wear_pct", 0.0)),
	]
	if bool(r.get("path_blocked", false)):
		var reason := str(r.get("path_blocked_reason", ""))
		summary += " | PATH BLOCKED%s" % ((": " + reason) if not reason.is_empty() else "")
	return summary


func _serialize_covering_counts(src: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for cov in FABRICABLE_COVERINGS:
		out[cov] = maxi(0, int(src.get(cov, 0)))
	return out


func _serialize_skin_metrics(src: Variant) -> Dictionary:
	if not (src is Dictionary) or (src as Dictionary).is_empty():
		return {}
	return _sanitize_skin_metrics(src as Dictionary)


func _is_finite_num(v: Variant) -> bool:
	var tv := typeof(v)
	if tv != TYPE_INT and tv != TYPE_FLOAT:
		return false
	var f := float(v)
	return not is_nan(f) and not is_inf(f)


func _parse_nonneg_int(v: Variant) -> Dictionary:
	if not _is_finite_num(v):
		return {"ok": false, "value": 0}
	var f := float(v)
	if f < 0.0 or absf(f - round(f)) > 1e-4:
		return {"ok": false, "value": 0}
	return {"ok": true, "value": int(round(f))}


func _validate_experiment_run_entry(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {"ok": false}
	var d: Dictionary = raw
	if typeof(d.get("run_id", null)) != TYPE_STRING:
		return {"ok": false}
	var raw_run_id := str(d["run_id"])
	var run_id := raw_run_id.strip_edges()
	if run_id.is_empty() or raw_run_id.length() > 64:
		return {"ok": false}
	var seq_p := _parse_nonneg_int(d.get("seq", null))
	if not bool(seq_p["ok"]) or int(seq_p["value"]) < 1:
		return {"ok": false}
	if typeof(d.get("robot_id", null)) != TYPE_STRING:
		return {"ok": false}
	var rid := str(d["robot_id"])
	if not CORE_ROBOT_IDS.has(rid) and not FABRICATED_SLOT_IDS.has(rid):
		return {"ok": false}
	if typeof(d.get("robot_name", null)) != TYPE_STRING or str(d["robot_name"]).length() > 64:
		return {"ok": false}
	if typeof(d.get("experiment_id", null)) != TYPE_STRING or not VALID_EXPERIMENTS.has(str(d["experiment_id"])):
		return {"ok": false}
	if typeof(d.get("biome_id", null)) != TYPE_STRING:
		return {"ok": false}
	var raw_biome := str(d["biome_id"])
	var biome_str := raw_biome.strip_edges()
	if biome_str.is_empty() or raw_biome.length() > 64:
		return {"ok": false}
	if not _is_finite_num(d.get("gravity_g", null)):
		return {"ok": false}
	var grav := float(d["gravity_g"])
	if grav < 0.05 or grav > 3.0:
		return {"ok": false}
	if typeof(d.get("covering", null)) != TYPE_STRING or not VALID_COVERINGS.has(str(d["covering"])):
		return {"ok": false}
	if typeof(d.get("archetype", null)) != TYPE_STRING or not VALID_ARCHETYPES.has(str(d["archetype"])):
		return {"ok": false}
	if not _is_finite_num(d.get("sim_hours", null)) or float(d["sim_hours"]) < 0.0 or float(d["sim_hours"]) > 1e12:
		return {"ok": false}
	if typeof(d.get("thermal_throttle", null)) != TYPE_BOOL:
		return {"ok": false}
	if typeof(d.get("summary", null)) != TYPE_STRING or str(d["summary"]).length() > 512:
		return {"ok": false}
	if not (d.get("metrics", null) is Dictionary):
		return {"ok": false}
	var raw_metrics: Dictionary = d["metrics"]
	var clean_metrics: Dictionary = {}
	for mk in raw_metrics.keys():
		if typeof(mk) != TYPE_STRING or str(mk).is_empty():
			return {"ok": false}
		var mv: Variant = raw_metrics[mk]
		var mvt := typeof(mv)
		if mvt == TYPE_BOOL:
			clean_metrics[str(mk)] = bool(mv)
		elif _is_finite_num(mv):
			clean_metrics[str(mk)] = float(mv)
		else:
			return {"ok": false}
	return {
		"ok": true,
		"value": {
			"run_id": run_id,
			"seq": int(seq_p["value"]),
			"robot_id": rid,
			"robot_name": str(d["robot_name"]),
			"experiment_id": str(d["experiment_id"]),
			"biome_id": biome_str,
			"gravity_g": grav,
			"covering": str(d["covering"]),
			"archetype": str(d["archetype"]),
			"sim_hours": float(d["sim_hours"]),
			"thermal_throttle": bool(d["thermal_throttle"]),
			"summary": str(d["summary"]),
			"metrics": clean_metrics,
		},
	}


func to_save_dict() -> Dictionary:
	var saved_robots: Dictionary = {}
	for rid in get_robot_ids():
		var r: Dictionary = robots[rid]
		var pos: Vector3 = r.get("position", Vector3.ZERO)
		var assigned_t := str(r.get("assigned_task", "idle"))
		if not VALID_ASSIGNED_TASKS.has(assigned_t):
			assigned_t = "idle"
		var iris_p := str(r.get("iris_pigment", DEFAULT_IRIS_PIGMENT))
		if not VALID_IRIS_PIGMENTS.has(iris_p):
			iris_p = DEFAULT_IRIS_PIGMENT
		var hair_p := str(r.get("hair_pigment", DEFAULT_HAIR_PIGMENT))
		if not VALID_HAIR_PIGMENTS.has(hair_p):
			hair_p = DEFAULT_HAIR_PIGMENT
		saved_robots[rid] = {
			"id": str(r.get("id", rid)),
			"name": str(r.get("name", rid)),
			"zone": str(r.get("zone", "central_atrium")),
			"position": [pos.x, pos.y, pos.z],
			"target_zone": str(r.get("target_zone", "")),
			"state": str(r.get("state", "idle")),
			"current_task": str(r.get("current_task", "idle")),
			"task_progress_pct": float(r.get("task_progress_pct", 0.0)),
			"assigned_task": assigned_t,
			"auto_assign": bool(r.get("auto_assign", true)),
			"task_progress": clampf(_sanitize_nonneg(r.get("task_progress", 0.0), 0.0), 0.0, 1.0),
			"iris_pigment": iris_p,
			"hair_pigment": hair_p,
			"thermal_throttle": bool(r.get("thermal_throttle", false)),
			"battery_wh": float(r.get("battery_wh", 1800.0)),
			"motor_temp_c": float(r.get("motor_temp_c", 28.0)),
			"wear_pct": float(r.get("wear_pct", 0.0)),
			"installed_parts": (r.get("installed_parts", {}) as Dictionary).duplicate(true),
			"covering": get_robot_covering(rid),
			"covering_opacity": get_robot_covering_opacity(rid),
			"archetype": str(r.get("archetype", "standard_anthro")),
			"role_focus": str(r.get("role_focus", "general")),
			"fabricated": bool(r.get("fabricated", not CORE_ROBOT_IDS.has(rid))),
			"skin_metrics": _serialize_skin_metrics(r.get("skin_metrics", {})),
			"path_blocked": bool(r.get("path_blocked", false)),
			"path_blocked_reason": str(r.get("path_blocked_reason", "")),
			"docked_at_workshop": bool(r.get("docked_at_workshop", false)),
			"charging_enabled": bool(r.get("charging_enabled", true)),
			"maintenance_work_h": _sanitize_nonneg(r.get("maintenance_work_h", 0.0), 0.0),
		}

	var saved_batches: Array[Dictionary] = []
	for b in bioprinted_skin_batches:
		var clean_b := _sanitize_skin_metrics(b)
		saved_batches.append({
			"vascular_perfusion_pct": float(clean_b["vascular_perfusion_pct"]),
			"cell_viability_pct": float(clean_b["cell_viability_pct"]),
			"hair_follicle_density_per_cm2": float(clean_b["hair_follicle_density_per_cm2"]),
			"completed_at_h": _sanitize_nonneg(b.get("completed_at_h", 0.0), 0.0),
		})

	var saved_history: Array[Dictionary] = []
	for h in fabricated_coverings_history:
		saved_history.append({
			"covering": str(h.get("covering", "")),
			"source": str(h.get("source", "workshop")),
			"cost_usd": _sanitize_nonneg(h.get("cost_usd", 0.0), 0.0),
			"energy_kwh": _sanitize_nonneg(h.get("energy_kwh", 0.0), 0.0),
			"completed_at_h": _sanitize_nonneg(h.get("completed_at_h", 0.0), 0.0),
		})

	var saved_experiments: Array = []
	for item in experiment_runs:
		if item is Dictionary:
			var vr := _validate_experiment_run_entry(item)
			if bool(vr.get("ok", false)):
				saved_experiments.append(vr["value"])

	return {
		"robots": saved_robots,
		"spare_parts": spare_parts.duplicate(true),
		"covering_inventory": _serialize_covering_counts(covering_inventory),
		"fabricated_coverings_total": _serialize_covering_counts(fabricated_coverings_total),
		"bioprinted_skin_batches": saved_batches,
		"fabricated_coverings_history": saved_history,
		"experiment_runs": saved_experiments,
		"next_experiment_seq": maxi(1, _next_experiment_seq),
	}


func from_save_dict(data: Dictionary) -> bool:
	if not (data is Dictionary) or not data.has("robots") or not (data["robots"] is Dictionary):
		return false
	var incoming_robots: Dictionary = data["robots"]
	if incoming_robots.is_empty() or incoming_robots.size() > MAX_ROBOT_FLEET:
		return false
	for core_id in CORE_ROBOT_IDS:
		if not incoming_robots.has(core_id):
			return false

	# Validate covering_inventory & fabricated_coverings_total (optional for save/1..5 migration)
	var next_inv := {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	if data.has("covering_inventory"):
		if not (data["covering_inventory"] is Dictionary):
			return false
		var raw_inv: Dictionary = data["covering_inventory"]
		for k in raw_inv.keys():
			var cov_k := str(k)
			if not FABRICABLE_COVERINGS.has(cov_k):
				return false
			var parsed := _parse_nonneg_int(raw_inv[k])
			if not bool(parsed["ok"]):
				return false
			next_inv[cov_k] = int(parsed["value"])

	var next_fab_total := {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	if data.has("fabricated_coverings_total"):
		if not (data["fabricated_coverings_total"] is Dictionary):
			return false
		var raw_tot: Dictionary = data["fabricated_coverings_total"]
		for k in raw_tot.keys():
			var cov_k := str(k)
			if not FABRICABLE_COVERINGS.has(cov_k):
				return false
			var parsed := _parse_nonneg_int(raw_tot[k])
			if not bool(parsed["ok"]):
				return false
			next_fab_total[cov_k] = int(parsed["value"])

	var next_skin_batches: Array[Dictionary] = []
	if data.has("bioprinted_skin_batches"):
		if not (data["bioprinted_skin_batches"] is Array):
			return false
		for bv in (data["bioprinted_skin_batches"] as Array):
			if not (bv is Dictionary):
				return false
			var bd: Dictionary = bv
			if not _is_finite_num(bd.get("vascular_perfusion_pct", null)) or not _is_finite_num(bd.get("cell_viability_pct", null)) or not _is_finite_num(bd.get("hair_follicle_density_per_cm2", null)):
				return false
			var vp := float(bd["vascular_perfusion_pct"])
			var cv := float(bd["cell_viability_pct"])
			var hf := float(bd["hair_follicle_density_per_cm2"])
			if vp < 50.0 or vp > 100.0 or cv < 60.0 or cv > 100.0 or hf < 40.0 or hf > 180.0:
				return false
			var ch := 0.0
			if bd.has("completed_at_h"):
				if not _is_finite_num(bd["completed_at_h"]) or float(bd["completed_at_h"]) < 0.0:
					return false
				ch = float(bd["completed_at_h"])
			next_skin_batches.append({
				"vascular_perfusion_pct": vp,
				"cell_viability_pct": cv,
				"hair_follicle_density_per_cm2": hf,
				"completed_at_h": ch,
			})

	var next_history: Array[Dictionary] = []
	if data.has("fabricated_coverings_history"):
		if not (data["fabricated_coverings_history"] is Array):
			return false
		for hv in (data["fabricated_coverings_history"] as Array):
			if not (hv is Dictionary):
				return false
			var hd: Dictionary = hv
			if typeof(hd.get("covering", null)) != TYPE_STRING or not FABRICABLE_COVERINGS.has(str(hd["covering"])):
				return false
			if typeof(hd.get("source", null)) != TYPE_STRING or str(hd["source"]).strip_edges().is_empty():
				return false
			if not _is_finite_num(hd.get("cost_usd", null)) or float(hd["cost_usd"]) < 0.0:
				return false
			if not _is_finite_num(hd.get("energy_kwh", null)) or float(hd["energy_kwh"]) < 0.0:
				return false
			var h_at := 0.0
			if hd.has("completed_at_h"):
				if not _is_finite_num(hd["completed_at_h"]) or float(hd["completed_at_h"]) < 0.0:
					return false
				h_at = float(hd["completed_at_h"])
			next_history.append({
				"covering": str(hd["covering"]),
				"source": str(hd["source"]),
				"cost_usd": float(hd["cost_usd"]),
				"energy_kwh": float(hd["energy_kwh"]),
				"completed_at_h": h_at,
			})

	# Validate M9 experiment_runs & next_experiment_seq (optional for save/1..6 migration)
	var next_experiments: Array = []
	var max_seen_seq := 0
	if data.has("experiment_runs"):
		if not (data["experiment_runs"] is Array):
			return false
		var raw_exps: Array = data["experiment_runs"]
		if raw_exps.size() > MAX_EXPERIMENT_RUNS:
			return false
		for ev in raw_exps:
			var vr := _validate_experiment_run_entry(ev)
			if not bool(vr.get("ok", false)):
				return false
			var clean_ev: Dictionary = vr["value"]
			max_seen_seq = maxi(max_seen_seq, int(clean_ev["seq"]))
			next_experiments.append(clean_ev)

	var next_seq := maxi(1, max_seen_seq + 1)
	if data.has("next_experiment_seq"):
		var parsed_seq := _parse_nonneg_int(data["next_experiment_seq"])
		if not bool(parsed_seq["ok"]) or int(parsed_seq["value"]) < 1:
			return false
		var seq_val := int(parsed_seq["value"])
		if seq_val <= max_seen_seq:
			return false
		next_seq = seq_val

	# Validate all robots before mutating live state
	var next_robots: Dictionary = {}
	var equipped_counts := {
		"printed_polymer": 0,
		"printed_metal": 0,
		"bioprinted_skin": 0,
	}
	for rid_key in incoming_robots.keys():
		if typeof(rid_key) != TYPE_STRING:
			return false
		var rid := str(rid_key)
		if not CORE_ROBOT_IDS.has(rid) and not FABRICATED_SLOT_IDS.has(rid):
			return false
		var entry: Variant = incoming_robots[rid_key]
		if not (entry is Dictionary):
			return false
		var e: Dictionary = entry
		if e.has("id") and (typeof(e["id"]) != TYPE_STRING or str(e["id"]) != rid):
			return false
		var zone_str := resolve_zone(str(e.get("zone", "central_atrium")))
		if zone_str.is_empty():
			zone_str = "central_atrium"
		var pos_val: Vector3 = ZONE_WAYPOINTS[zone_str]
		var pos_raw: Variant = e.get("position", null)
		if pos_raw is Array and (pos_raw as Array).size() == 3:
			var arr: Array = pos_raw
			pos_val = Vector3(
				_sanitize_finite(arr[0], pos_val.x),
				_sanitize_finite(arr[1], pos_val.y),
				_sanitize_finite(arr[2], pos_val.z)
			)
		var parts_raw: Variant = e.get("installed_parts", {})
		if not (parts_raw is Dictionary):
			return false
		var task_str := str(e.get("current_task", "idle"))
		if not TASK_TYPES.has(task_str):
			task_str = "idle"

		var default_arch := "compact_lab" if rid == "pocketpal-02" else "standard_anthro"
		var arch_str := default_arch
		if e.has("archetype"):
			if typeof(e["archetype"]) != TYPE_STRING:
				return false
			var clean_arch := str(e["archetype"]).strip_edges().to_lower()
			if not VALID_ARCHETYPES.has(clean_arch):
				return false
			arch_str = clean_arch

		var default_role := "grow_room_tending" if rid == "pocketpal-02" else "general"
		var role_str := default_role
		if e.has("role_focus"):
			if typeof(e["role_focus"]) != TYPE_STRING:
				return false
			var clean_role := str(e["role_focus"]).strip_edges().to_lower()
			if not VALID_ROLE_FOCUSES.has(clean_role):
				return false
			role_str = clean_role

		var fab_flag := not CORE_ROBOT_IDS.has(rid)
		if e.has("fabricated"):
			if typeof(e["fabricated"]) != TYPE_BOOL:
				return false
			fab_flag = bool(e["fabricated"])
			if CORE_ROBOT_IDS.has(rid) and fab_flag:
				return false
			if FABRICATED_SLOT_IDS.has(rid) and not fab_flag:
				return false

		var r := _make_robot(rid, str(e.get("name", rid)), zone_str, (parts_raw as Dictionary).duplicate(true), arch_str, role_str, fab_flag)
		var cov_str := DEFAULT_COVERING
		if e.has("covering"):
			if typeof(e["covering"]) != TYPE_STRING:
				return false
			var clean_cov := str(e["covering"]).strip_edges().to_lower()
			if not VALID_COVERINGS.has(clean_cov):
				return false
			cov_str = clean_cov
		r["covering"] = cov_str
		if FABRICABLE_COVERINGS.has(cov_str):
			equipped_counts[cov_str] = int(equipped_counts[cov_str]) + 1

		var op_val := DEFAULT_COVERING_OPACITY
		if e.has("covering_opacity"):
			if not _is_finite_num(e["covering_opacity"]):
				return false
			var fop := float(e["covering_opacity"])
			if fop < 0.0 or fop > 1.0:
				return false
			op_val = fop
		r["covering_opacity"] = op_val

		var sm_out: Dictionary = {}
		if e.has("skin_metrics"):
			if not (e["skin_metrics"] is Dictionary):
				return false
			var sm_raw: Dictionary = e["skin_metrics"]
			if not sm_raw.is_empty():
				if not _is_finite_num(sm_raw.get("vascular_perfusion_pct", null)) or not _is_finite_num(sm_raw.get("cell_viability_pct", null)) or not _is_finite_num(sm_raw.get("hair_follicle_density_per_cm2", null)):
					return false
				var svp := float(sm_raw["vascular_perfusion_pct"])
				var scv := float(sm_raw["cell_viability_pct"])
				var shf := float(sm_raw["hair_follicle_density_per_cm2"])
				if svp < 50.0 or svp > 100.0 or scv < 60.0 or scv > 100.0 or shf < 40.0 or shf > 180.0:
					return false
				sm_out = {
					"vascular_perfusion_pct": svp,
					"cell_viability_pct": scv,
					"hair_follicle_density_per_cm2": shf,
				}
		r["skin_metrics"] = sm_out

		# Validate M9 per-robot fields (optional for save/1..6 migration; fail-closed if present)
		var assigned_t := "idle"
		if e.has("assigned_task"):
			if typeof(e["assigned_task"]) != TYPE_STRING:
				return false
			var clean_at := str(e["assigned_task"]).strip_edges().to_lower()
			if not VALID_ASSIGNED_TASKS.has(clean_at):
				return false
			assigned_t = clean_at
		r["assigned_task"] = assigned_t

		var auto_flag := true
		if e.has("auto_assign"):
			if typeof(e["auto_assign"]) != TYPE_BOOL:
				return false
			auto_flag = bool(e["auto_assign"])
		r["auto_assign"] = auto_flag

		var prog_val := 0.0
		if e.has("task_progress"):
			if not _is_finite_num(e["task_progress"]):
				return false
			var fprog := float(e["task_progress"])
			if fprog < 0.0 or fprog > 1.0:
				return false
			prog_val = fprog
		r["task_progress"] = prog_val

		var iris_p := DEFAULT_IRIS_PIGMENT
		if e.has("iris_pigment"):
			if typeof(e["iris_pigment"]) != TYPE_STRING:
				return false
			var clean_ip := str(e["iris_pigment"]).strip_edges().to_lower()
			if not VALID_IRIS_PIGMENTS.has(clean_ip):
				return false
			iris_p = clean_ip
		r["iris_pigment"] = iris_p

		var hair_p := DEFAULT_HAIR_PIGMENT
		if e.has("hair_pigment"):
			if typeof(e["hair_pigment"]) != TYPE_STRING:
				return false
			var clean_hp := str(e["hair_pigment"]).strip_edges().to_lower()
			if not VALID_HAIR_PIGMENTS.has(clean_hp):
				return false
			hair_p = clean_hp
		r["hair_pigment"] = hair_p

		var throttle_flag := false
		if e.has("thermal_throttle"):
			if typeof(e["thermal_throttle"]) != TYPE_BOOL:
				return false
			throttle_flag = bool(e["thermal_throttle"])
		r["thermal_throttle"] = throttle_flag

		r["position"] = pos_val
		var tgt := str(e.get("target_zone", zone_str))
		r["target_zone"] = resolve_zone(tgt) if not tgt.is_empty() else ""
		r["state"] = str(e.get("state", "idle"))
		r["current_task"] = task_str
		r["task_progress_pct"] = clampf(_sanitize_nonneg(e.get("task_progress_pct", 0.0), 0.0), 0.0, 100.0)
		r["battery_wh"] = _sanitize_nonneg(e.get("battery_wh", 1800.0), 1800.0)
		r["motor_temp_c"] = clampf(_sanitize_finite(e.get("motor_temp_c", 28.0), 28.0), -20.0, MAX_TEMP_C)
		r["wear_pct"] = clampf(_sanitize_nonneg(e.get("wear_pct", 0.0), 0.0), 0.0, 100.0)
		r["path_blocked"] = bool(e.get("path_blocked", false))
		r["path_blocked_reason"] = str(e.get("path_blocked_reason", ""))
		r["docked_at_workshop"] = bool(e.get("docked_at_workshop", zone_str == "robot_workshop"))
		r["charging_enabled"] = bool(e.get("charging_enabled", true))
		r["maintenance_work_h"] = _sanitize_nonneg(e.get("maintenance_work_h", 0.0), 0.0)
		next_robots[rid] = r

	# Enforce covering fabrication conservation (rejects forged/unfabricated coverings!)
	for cov in FABRICABLE_COVERINGS:
		var eq_cnt := int(equipped_counts[cov])
		var inv_cnt := int(next_inv[cov])
		var tot_cnt := int(next_fab_total[cov])
		if eq_cnt > tot_cnt or (eq_cnt + inv_cnt) > tot_cnt:
			return false

	var next_spares: Dictionary = {}
	var spares_raw: Variant = data.get("spare_parts", {})
	if spares_raw is Dictionary:
		for k in (spares_raw as Dictionary).keys():
			var parsed_sp := _parse_nonneg_int((spares_raw as Dictionary)[k])
			if not bool(parsed_sp["ok"]):
				return false
			var cnt := int(parsed_sp["value"])
			if cnt > 0:
				next_spares[str(k)] = cnt
	elif data.has("spare_parts"):
		return false

	robots = next_robots
	spare_parts = next_spares
	covering_inventory = next_inv
	fabricated_coverings_total = next_fab_total
	bioprinted_skin_batches = next_skin_batches
	fabricated_coverings_history = next_history
	experiment_runs = next_experiments
	_next_experiment_seq = next_seq
	for rid in robots.keys():
		recompute_robot_specs(str(rid))
	return true
