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
const UNLOCKED_COVERINGS: Array[String] = [
	"none",
	"legacy_printed_shell",
]
const LOCKED_COVERINGS: Array[String] = [
	"printed_polymer",
	"printed_metal",
	"bioprinted_skin",
]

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
		}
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
		}
	)

	for rid in robots.keys():
		recompute_robot_specs(str(rid))
		var r: Dictionary = robots[rid]
		r["battery_wh"] = float(r.get("max_battery_wh", 1800.0))


func _make_robot(id: String, display_name: String, start_zone: String, parts: Dictionary) -> Dictionary:
	var canonical_zone := resolve_zone(start_zone)
	if canonical_zone.is_empty():
		canonical_zone = "central_atrium"
	var wp: Vector3 = ZONE_WAYPOINTS[canonical_zone]
	var docked := canonical_zone == "robot_workshop"
	return {
		"id": id,
		"name": display_name,
		"zone": canonical_zone,
		"position": wp,
		"target_zone": canonical_zone,
		"state": "docked" if docked else "idle",
		"current_task": "idle",
		"task_progress_pct": 0.0,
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


func get_robot_covering(robot_id: String) -> String:
	if not robots.has(robot_id):
		return DEFAULT_COVERING
	var cov := str((robots[robot_id] as Dictionary).get("covering", DEFAULT_COVERING)).strip_edges().to_lower()
	return cov if UNLOCKED_COVERINGS.has(cov) else DEFAULT_COVERING


func set_robot_covering(robot_id: String, covering: String) -> Dictionary:
	if not robots.has(robot_id):
		return {"ok": false, "reason": "unknown_robot", "robot_id": robot_id, "covering": ""}
	var clean := covering.strip_edges().to_lower()
	var current := get_robot_covering(robot_id)
	if LOCKED_COVERINGS.has(clean):
		return {
			"ok": false,
			"reason": "requires fabrication",
			"robot_id": robot_id,
			"requested_covering": clean,
			"covering": current,
		}
	if not UNLOCKED_COVERINGS.has(clean):
		return {
			"ok": false,
			"reason": "invalid_covering",
			"robot_id": robot_id,
			"requested_covering": clean,
			"covering": current,
		}
	robots[robot_id]["covering"] = clean
	return {
		"ok": true,
		"reason": "",
		"robot_id": robot_id,
		"covering": clean,
	}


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
		var at_workshop := str(r.get("zone", "")) == "robot_workshop" or bool(r.get("docked_at_workshop", false))
		var wants_charge := (task == "recharge") or (at_workshop and bool(r.get("charging_enabled", true)) and task in ["dock_workshop", "idle"])
		if at_workshop and wants_charge:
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
			_step_thermal(r, AMBIENT_TEMP_C + 2.0, safe_dt)
			_sync_robot_hazards(rid, r, hazards, safe_now)
			continue

		# 2. Check workshop charging condition (at workshop, recharge/dock/idle with charging_enabled)
		var at_workshop := (cur_zone == "robot_workshop") or bool(r.get("docked_at_workshop", false))
		var is_charging_task := (task == "recharge") or (task in ["dock_workshop", "idle"] and bool(r.get("charging_enabled", true)))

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
					_step_thermal(r, AMBIENT_TEMP_C + 12.0 * heat_factor, travel_h)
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
				_step_thermal(r, AMBIENT_TEMP_C + 12.0 * heat_factor, safe_dt * frac)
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
				_step_thermal(r, AMBIENT_TEMP_C + 7.0, work_dt_h)
				if float(r["battery_wh"]) >= max_bat - 1e-3 and task == "recharge":
					completed_tasks.append({"robot_id": rid, "task": "recharge", "zone": cur_zone})
			else:
				r["state"] = "docked" if deficit_wh <= 1e-3 or task != "recharge" else "waiting_power"
				r["task_progress_pct"] = clampf((bat_wh / max_bat) * 100.0, 0.0, 100.0)
				_step_thermal(r, AMBIENT_TEMP_C + 2.0, work_dt_h)
			_sync_robot_hazards(rid, r, hazards, safe_now)
			continue

		if task == "idle" or (task == "dock_workshop" and at_workshop):
			var idle_kw := draw_kw * float(spec["load_mult"])
			var used_wh := idle_kw * 1000.0 * work_dt_h
			r["battery_wh"] = maxf(0.0, bat_wh - used_wh)
			r["state"] = "docked" if at_workshop else "idle"
			total_active_draw_kw += idle_kw * (work_dt_h / safe_dt)
			_step_thermal(r, AMBIENT_TEMP_C + float(spec["heat_delta_c"]), work_dt_h)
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
		var eq_temp_c := AMBIENT_TEMP_C + float(spec["heat_delta_c"]) * heat_factor * strain_mult
		_step_thermal(r, eq_temp_c, effective_h)
		if usable_frac < 1.0:
			_step_thermal(r, AMBIENT_TEMP_C, work_dt_h * (1.0 - usable_frac))

		# Mechanical wear (elevated under under-equipped strain & overheat)
		var temp_mid := 0.5 * (temp_before + float(r["motor_temp_c"]))
		var wear_rate := float(spec["wear_per_h"]) * (3.0 if under_eq else 1.0)
		if temp_mid >= OVERHEAT_RED_C:
			wear_rate += 4.0
		elif temp_mid >= OVERHEAT_AMBER_C:
			wear_rate += 1.2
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


func to_save_dict() -> Dictionary:
	var saved_robots: Dictionary = {}
	for rid in get_robot_ids():
		var r: Dictionary = robots[rid]
		var pos: Vector3 = r.get("position", Vector3.ZERO)
		saved_robots[rid] = {
			"id": str(r.get("id", rid)),
			"name": str(r.get("name", rid)),
			"zone": str(r.get("zone", "central_atrium")),
			"position": [pos.x, pos.y, pos.z],
			"target_zone": str(r.get("target_zone", "")),
			"state": str(r.get("state", "idle")),
			"current_task": str(r.get("current_task", "idle")),
			"task_progress_pct": float(r.get("task_progress_pct", 0.0)),
			"battery_wh": float(r.get("battery_wh", 1800.0)),
			"motor_temp_c": float(r.get("motor_temp_c", 28.0)),
			"wear_pct": float(r.get("wear_pct", 0.0)),
			"installed_parts": (r.get("installed_parts", {}) as Dictionary).duplicate(true),
			"covering": get_robot_covering(rid),
			"path_blocked": bool(r.get("path_blocked", false)),
			"path_blocked_reason": str(r.get("path_blocked_reason", "")),
			"docked_at_workshop": bool(r.get("docked_at_workshop", false)),
			"charging_enabled": bool(r.get("charging_enabled", true)),
			"maintenance_work_h": _sanitize_nonneg(r.get("maintenance_work_h", 0.0), 0.0),
		}
	return {
		"robots": saved_robots,
		"spare_parts": spare_parts.duplicate(true),
	}


func from_save_dict(data: Dictionary) -> bool:
	if not (data is Dictionary) or not data.has("robots") or not (data["robots"] is Dictionary):
		return false
	var incoming_robots: Dictionary = data["robots"]
	if incoming_robots.is_empty():
		return false

	# Validate before mutating live state
	var next_robots: Dictionary = {}
	for rid_key in incoming_robots.keys():
		var rid := str(rid_key)
		var entry: Variant = incoming_robots[rid_key]
		if not (entry is Dictionary):
			return false
		var e: Dictionary = entry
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
		var r := _make_robot(rid, str(e.get("name", rid)), zone_str, (parts_raw as Dictionary).duplicate(true))
		var cov_str := DEFAULT_COVERING
		if e.has("covering"):
			if typeof(e["covering"]) != TYPE_STRING:
				return false
			var clean_cov := str(e["covering"]).strip_edges().to_lower()
			if not UNLOCKED_COVERINGS.has(clean_cov):
				return false
			cov_str = clean_cov
		r["covering"] = cov_str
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

	var next_spares: Dictionary = {}
	var spares_raw: Variant = data.get("spare_parts", {})
	if spares_raw is Dictionary:
		for k in (spares_raw as Dictionary).keys():
			var cnt := int((spares_raw as Dictionary)[k])
			if cnt > 0:
				next_spares[str(k)] = cnt

	robots = next_robots
	spare_parts = next_spares
	for rid in robots.keys():
		recompute_robot_specs(str(rid))
	return true
