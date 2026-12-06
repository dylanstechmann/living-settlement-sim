class_name RobotVisual3D
extends CharacterBody3D

const COLLISION_LAYER_WORLD := 1
const COLLISION_LAYER_PLAYER := 2
const COLLISION_LAYER_ROBOT := 4

const FOLLOW_STANDOFF_M := 2.0
const ARRIVAL_RADIUS_M := 0.55
const STATION_ARRIVAL_RADIUS_M := 0.60
const THERMAL_GLOW_THRESHOLD_C := 65.0
const FAST_FORWARD_JUMP_H := 0.05
const ASSETS_MANIFEST_PATH := "res://data/assets-manifest.json"

const SHAFT_COLUMN_XZ := Vector2(0.0, 8.0)
const SHAFT_UNDERGROUND_LANDING := Vector3(0.0, -8.0, 6.25)
const SHAFT_UNDERGROUND_EXIT := Vector3(0.0, -8.0, 6.25)
const SHAFT_SURFACE_LANDING := Vector3(0.0, 0.0, 6.0)
const SHAFT_SURFACE_EXIT := Vector3(0.0, 0.05, 6.0)
const SURFACE_YARD_SAFE_POS := Vector3(0.0, 0.0, 5.2)
const SHAFT_VERTICAL_TOLERANCE_M := 0.15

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
const ANTHRO_ATLAS_SCALE := 1.0
const ANTHRO_POCKETPAL_SCALE := 1.44 / 1.68867
const ANTHRO_HEAVY_SCALE := 1.08
const FLEET_ACCENT_COLORS := {
	"atlas-01": Color(0.13, 0.83, 0.93, 1.0),
	"pocketpal-02": Color(0.20, 0.83, 0.60, 1.0),
	"anthro-03": Color(0.96, 0.62, 0.04, 1.0),
	"anthro-04": Color(0.65, 0.55, 0.98, 1.0),
	"anthro-05": Color(0.98, 0.44, 0.52, 1.0),
	"anthro-06": Color(0.38, 0.65, 0.98, 1.0),
}
const ROBOT_SLOT_ORDER: Array[String] = [
	"atlas-01",
	"pocketpal-02",
	"anthro-03",
	"anthro-04",
	"anthro-05",
	"anthro-06",
]
const TASK_BADGE_LABELS := {
	"idle": "Idle",
	"tend_crops": "Tending Crops",
	"maintain_power_water": "Power & Water",
	"assist_bioprinting": "Bioprinting",
	"run_drone_fabrication": "Drone Fab",
	"patrol_surface_yard": "Surface Patrol",
	"recharge_dock": "Recharging",
	"experiment_motor_lab": "Motor Lab",
}
## Deterministic walkable 3D station waypoints for all 8 VALID_ASSIGNED_TASKS x 6 staggered robot slots.
## Every position sits strictly inside walkable room floor bounds in WorldBuilder, clear of walls,
## racks, benches, consoles, stairs, holo-table, charger pillars, and shaft cutouts.
const TASK_STATION_WAYPOINTS := {
	"idle": {
		"zone": "central_atrium",
		"bounds_zone": "central_atrium",
		"anim_profile": "none",
		"slots": [
			{"pos": Vector3(-3.2, -8.0, -1.2), "look_at": Vector3(0.0, -8.0, -3.8)},
			{"pos": Vector3(3.2, -8.0, -1.2), "look_at": Vector3(0.0, -8.0, -3.8)},
			{"pos": Vector3(-4.8, -8.0, 0.8), "look_at": Vector3(0.0, -8.0, 0.0)},
			{"pos": Vector3(4.8, -8.0, 0.8), "look_at": Vector3(0.0, -8.0, 0.0)},
			{"pos": Vector3(-3.2, -8.0, -3.6), "look_at": Vector3(0.0, -8.0, -3.8)},
			{"pos": Vector3(3.2, -8.0, -3.6), "look_at": Vector3(0.0, -8.0, -3.8)},
		],
	},
	"tend_crops": {
		"zone": "grow_room",
		"bounds_zone": "grow_room",
		"anim_profile": "tend_crops",
		"slots": [
			{"pos": Vector3(-17.5, -8.0, -2.2), "look_at": Vector3(-17.5, -8.0, -4.1)},
			{"pos": Vector3(-14.5, -8.0, -2.2), "look_at": Vector3(-14.5, -8.0, -4.1)},
			{"pos": Vector3(-17.5, -8.0, 2.2), "look_at": Vector3(-17.5, -8.0, 4.1)},
			{"pos": Vector3(-14.5, -8.0, 2.2), "look_at": Vector3(-14.5, -8.0, 4.1)},
			{"pos": Vector3(-20.2, -8.0, -2.2), "look_at": Vector3(-20.5, -8.0, -4.1)},
			{"pos": Vector3(-11.8, -8.0, 2.2), "look_at": Vector3(-11.5, -8.0, 4.1)},
		],
	},
	"maintain_power_water": {
		"zone": "utility_core",
		"bounds_zone": "utility_core",
		"anim_profile": "work_bench",
		"slots": [
			{"pos": Vector3(16.8, -8.0, 9.8), "look_at": Vector3(18.8, -8.0, 9.8)},
			{"pos": Vector3(16.8, -8.0, 14.6), "look_at": Vector3(18.8, -8.0, 14.6)},
			{"pos": Vector3(15.0, -8.0, 12.8), "look_at": Vector3(15.0, -8.0, 14.5)},
			{"pos": Vector3(16.8, -8.0, 11.4), "look_at": Vector3(18.8, -8.0, 10.6)},
			{"pos": Vector3(13.2, -8.0, 10.2), "look_at": Vector3(18.8, -8.0, 9.8)},
			{"pos": Vector3(13.2, -8.0, 12.8), "look_at": Vector3(15.0, -8.0, 14.5)},
		],
	},
	"assist_bioprinting": {
		"zone": "bioprinting_lab",
		"bounds_zone": "bio_wing",
		"anim_profile": "work_bench",
		"slots": [
			{"pos": Vector3(-6.4, -8.0, -17.8), "look_at": Vector3(-6.4, -8.0, -19.4)},
			{"pos": Vector3(-4.8, -8.0, -17.6), "look_at": Vector3(-6.4, -8.0, -19.4)},
			{"pos": Vector3(-7.2, -8.0, -16.2), "look_at": Vector3(-6.4, -8.0, -19.4)},
			{"pos": Vector3(-4.6, -8.0, -15.4), "look_at": Vector3(-6.4, -8.0, -19.4)},
			{"pos": Vector3(-6.4, -8.0, -12.6), "look_at": Vector3(-6.4, -8.0, -10.8)},
			{"pos": Vector3(-4.4, -8.0, -13.2), "look_at": Vector3(-6.4, -8.0, -10.8)},
		],
	},
	"run_drone_fabrication": {
		"zone": "drone_lab",
		"bounds_zone": "drone_lab",
		"anim_profile": "work_bench",
		"slots": [
			{"pos": Vector3(14.1, -8.0, -14.0), "look_at": Vector3(12.2, -8.0, -14.0)},
			{"pos": Vector3(14.1, -8.0, -12.4), "look_at": Vector3(12.2, -8.0, -12.5)},
			{"pos": Vector3(14.1, -8.0, -15.6), "look_at": Vector3(12.2, -8.0, -15.5)},
			{"pos": Vector3(18.1, -8.0, -14.0), "look_at": Vector3(19.8, -8.0, -14.0)},
			{"pos": Vector3(16.0, -8.0, -12.6), "look_at": Vector3(16.0, -8.0, -14.5)},
			{"pos": Vector3(18.1, -8.0, -11.6), "look_at": Vector3(19.8, -8.0, -14.0)},
		],
	},
	"patrol_surface_yard": {
		"zone": "surface_yard",
		"bounds_zone": "surface_yard",
		"anim_profile": "inspect",
		"slots": [
			{"pos": Vector3(-2.4, 0.0, 3.6), "look_at": Vector3(0.0, 0.0, -6.0)},
			{"pos": Vector3(2.4, 0.0, 3.6), "look_at": Vector3(0.0, 0.0, -6.0)},
			{"pos": Vector3(-2.6, 0.0, 0.4), "look_at": Vector3(8.5, 0.0, 1.5)},
			{"pos": Vector3(3.6, 0.0, 0.4), "look_at": Vector3(-7.5, 0.0, -3.0)},
			{"pos": Vector3(-1.8, 0.0, -5.2), "look_at": Vector3(0.0, 0.0, -16.0)},
			{"pos": Vector3(3.4, 0.0, -5.2), "look_at": Vector3(8.5, 0.0, -2.0)},
		],
	},
	"recharge_dock": {
		"zone": "robot_workshop",
		"bounds_zone": "robot_workshop",
		"anim_profile": "recharge_dock",
		"slots": [
			{"pos": Vector3(18.6, -8.0, -3.2), "look_at": Vector3(21.4, -8.0, -3.2)},
			{"pos": Vector3(18.6, -8.0, 0.0), "look_at": Vector3(21.4, -8.0, 0.0)},
			{"pos": Vector3(18.6, -8.0, 3.2), "look_at": Vector3(21.4, -8.0, 3.2)},
			{"pos": Vector3(17.1, -8.0, -3.2), "look_at": Vector3(21.4, -8.0, -3.2)},
			{"pos": Vector3(17.1, -8.0, 0.0), "look_at": Vector3(21.4, -8.0, 0.0)},
			{"pos": Vector3(17.1, -8.0, 3.2), "look_at": Vector3(21.4, -8.0, 3.2)},
		],
	},
	"experiment_motor_lab": {
		"zone": "robot_workshop",
		"bounds_zone": "robot_workshop",
		"anim_profile": "inspect",
		"slots": [
			{"pos": Vector3(14.5, -8.0, 3.4), "look_at": Vector3(14.5, -8.0, 5.4)},
			{"pos": Vector3(12.6, -8.0, -2.5), "look_at": Vector3(10.2, -8.0, -2.5)},
			{"pos": Vector3(15.5, -8.0, -3.5), "look_at": Vector3(16.0, -8.0, 0.0)},
			{"pos": Vector3(13.2, -8.0, 0.8), "look_at": Vector3(14.5, -8.0, 5.4)},
			{"pos": Vector3(16.2, -8.0, 1.8), "look_at": Vector3(14.5, -8.0, 5.4)},
			{"pos": Vector3(14.0, -8.0, -1.5), "look_at": Vector3(10.2, -8.0, -2.5)},
		],
	},
}

var robot_id: String = ""
var display_name: String = ""
var sim: SettlementSim = null

var current_visual_parts: Dictionary = {}
var nav_agent: NavigationAgent3D = null
var status_label: Label3D = null
var status_led_mesh: MeshInstance3D = null
var status_led_material: StandardMaterial3D = null
var fleet_collar_accent_mesh: MeshInstance3D = null
var fleet_collar_accent_material: StandardMaterial3D = null
var thermal_glow_active: bool = false
var last_nav_blocked: bool = false
var last_step_mode: String = "idle"
var visual_asset_tier: String = "tier1"
var active_quality_tier: String = "medium"
var covering: String = "none"
var covering_opacity: float = RobotFleetSim.DEFAULT_COVERING_OPACITY
var covering_skin_metrics: Dictionary = {}
var archetype: String = "standard_anthro"
var anthro_view_mode: String = "all"
var motor_lab_pose_override: bool = false
var station_walk_paused: bool = false
var iris_pigment: String = RobotFleetSim.DEFAULT_IRIS_PIGMENT
var hair_pigment: String = RobotFleetSim.DEFAULT_HAIR_PIGMENT
var assigned_task: String = "idle"
var task_progress: float = 0.0
var thermal_throttle: bool = false

var _rig_root: Node3D = null
var _anthro_pivot: Node3D = null
var _anthro_rig: AnthroRig = null
var _tier1_pivot: Node3D = null
var _tier1_visual: Node3D = null
var _tier1_visor_material: StandardMaterial3D = null
var _tier1_lidar_ring: MeshInstance3D = null
var _tier1_battery_accent: MeshInstance3D = null
var _tier1_tool_pod_accent: MeshInstance3D = null
var _tier0_body_meshes: Array[Node3D] = []
var _chassis_mesh: MeshInstance3D = null
var _left_leg_pivot: Node3D = null
var _right_leg_pivot: Node3D = null
var _left_leg_mesh: MeshInstance3D = null
var _right_leg_mesh: MeshInstance3D = null
var _left_shoulder_pivot: Node3D = null
var _right_shoulder_pivot: Node3D = null
var _left_arm_mesh: MeshInstance3D = null
var _right_arm_mesh: MeshInstance3D = null
var _left_gripper_mesh: MeshInstance3D = null
var _right_gripper_mesh: MeshInstance3D = null
var _battery_pack_mesh: MeshInstance3D = null
var _sensor_head_mesh: MeshInstance3D = null
var _head_visor_mesh: MeshInstance3D = null
var _lidar_turret_mesh: MeshInstance3D = null
var _tool_mount_mesh: MeshInstance3D = null

var _manifest_assets: Dictionary = {}
var _rig_built: bool = false
var _rig_scale: float = 1.0
var _walk_phase: float = 0.0
var _pulse_time: float = 0.0
var _last_seen_sim_hours: float = 0.0
var _visual_marked_blocked: bool = false
var _shaft_phase: String = ""
var _shaft_target_level: String = ""
var _last_sim_state: String = "idle"
var _last_sim_task: String = "idle"
var _active_work_anim: String = "idle"
var _at_autonomous_station: bool = false
var _last_anthro_process_frame: int = -1
var _anthro_deferred_dt: float = 0.0
var _last_player_dist_m: float = 0.0
var _last_synced_skin_sig: String = ""
var _last_synced_iris_pigment: String = ""
var _last_synced_hair_pigment: String = ""
var _last_accent_robot_id: String = ""


static func get_robot_slot_index(p_robot_id: String) -> int:
	var clean := p_robot_id.strip_edges().to_lower()
	var idx := ROBOT_SLOT_ORDER.find(clean)
	if idx >= 0:
		return idx
	return absi(clean.hash()) % ROBOT_SLOT_ORDER.size()


static func get_station_waypoint(task_id: String, robot_slot: int = 0) -> Dictionary:
	var clean := task_id.strip_edges().to_lower()
	if not TASK_STATION_WAYPOINTS.has(clean):
		clean = "idle"
	var entry: Dictionary = TASK_STATION_WAYPOINTS[clean]
	var slots: Array = entry.get("slots", [])
	var slot_idx := posmod(robot_slot, maxi(1, slots.size()))
	var slot_d: Dictionary = slots[slot_idx] if not slots.is_empty() else {"pos": Vector3(0.0, -8.0, 0.0), "look_at": Vector3(0.0, -8.0, -3.8)}
	return {
		"task_id": clean,
		"slot": slot_idx,
		"zone": str(entry.get("zone", "central_atrium")),
		"bounds_zone": str(entry.get("bounds_zone", "central_atrium")),
		"anim_profile": str(entry.get("anim_profile", "none")),
		"position": slot_d.get("pos", Vector3(0.0, -8.0, 0.0)) as Vector3,
		"look_at": slot_d.get("look_at", Vector3(0.0, -8.0, -3.8)) as Vector3,
	}


static func get_task_badge_label(task_id: String) -> String:
	var clean := task_id.strip_edges().to_lower()
	if TASK_BADGE_LABELS.has(clean):
		return str(TASK_BADGE_LABELS[clean])
	return clean.replace("_", " ").capitalize()


func get_active_work_animation() -> String:
	return _active_work_anim


func _init() -> void:
	collision_layer = COLLISION_LAYER_ROBOT
	collision_mask = COLLISION_LAYER_WORLD | COLLISION_LAYER_PLAYER | COLLISION_LAYER_ROBOT
	floor_max_angle = deg_to_rad(46.0)
	floor_snap_length = 0.2


func setup(p_robot_id: String, p_sim: SettlementSim) -> void:
	robot_id = p_robot_id
	sim = p_sim
	_load_manifest()
	var r: Dictionary = sim.robots.get_robot(robot_id) if sim != null else {}
	if not r.is_empty():
		archetype = str(r.get("archetype", "compact_lab" if _is_pocketpal() else "standard_anthro")).strip_edges().to_lower()
		covering = sim.robots.get_robot_covering(robot_id)
		covering_opacity = sim.robots.get_robot_covering_opacity(robot_id)
		var sm: Variant = r.get("skin_metrics", {})
		covering_skin_metrics = (sm as Dictionary).duplicate(true) if sm is Dictionary else {}
		_last_synced_skin_sig = _skin_metrics_sig(covering_skin_metrics)
		_last_sim_state = str(r.get("state", "idle"))
		_last_sim_task = str(r.get("current_task", "idle"))
		var r_iris := str(r.get("iris_pigment", RobotFleetSim.DEFAULT_IRIS_PIGMENT)).strip_edges().to_lower()
		iris_pigment = r_iris if RobotFleetSim.VALID_IRIS_PIGMENTS.has(r_iris) else RobotFleetSim.DEFAULT_IRIS_PIGMENT
		var r_hair := str(r.get("hair_pigment", RobotFleetSim.DEFAULT_HAIR_PIGMENT)).strip_edges().to_lower()
		hair_pigment = r_hair if RobotFleetSim.VALID_HAIR_PIGMENTS.has(r_hair) else RobotFleetSim.DEFAULT_HAIR_PIGMENT
		var r_atask := str(r.get("assigned_task", "idle")).strip_edges().to_lower()
		assigned_task = r_atask if RobotFleetSim.VALID_ASSIGNED_TASKS.has(r_atask) else "idle"
		var r_prog := float(r.get("task_progress", 0.0))
		task_progress = clampf(r_prog, 0.0, 1.0) if is_finite(r_prog) else 0.0
		thermal_throttle = bool(r.get("thermal_throttle", false))
	else:
		archetype = "compact_lab" if _is_pocketpal() else "standard_anthro"
	_rig_scale = _get_rig_scale_for_archetype()
	_last_accent_robot_id = ""
	_last_synced_iris_pigment = ""
	_last_synced_hair_pigment = ""
	_ensure_rig()
	_apply_fleet_accent_visual()
	display_name = str(r.get("name", robot_id))
	name = "Robot_%s" % robot_id

	# Register as interactable so PlayerController.get_focused_interactable() detects robots automatically.
	if not is_in_group("interactable"):
		add_to_group("interactable")
	if not is_in_group("robot_visual"):
		add_to_group("robot_visual")
	var talk_label := "[E] Talk to %s" % display_name
	set_meta("interactable_id", "robot_" + robot_id)
	set_meta("interactable_type", "robot")
	set_meta("interactable_kind", "robot")
	set_meta("robot_id", robot_id)
	set_meta("interactable_label", talk_label)
	set_meta("interactable_prompt", talk_label)
	set_meta("interactable_zone", str(r.get("zone", "central_atrium")))

	if sim != null:
		_last_seen_sim_hours = sim.clock.sim_hours

	if not r.is_empty():
		var init_pos: Vector3 = _safe_walkable_pos(r.get("position", Vector3(0.0, -8.0, 0.0)), str(r.get("zone", "")))
		_set_world_pos(init_pos)
		sync_installed_parts(r.get("installed_parts", {}))
		_update_visual_indicators(r, bool(r.get("path_blocked", false)), 0.0)


## Explicitly snaps the 3D robot to authoritative SettlementSim state (for Task 9 Load Save & teleports).
func reconcile_to_sim() -> Dictionary:
	_ensure_rig()
	if sim == null or robot_id.is_empty():
		return {"ok": false, "reason": "not_setup"}
	var r: Dictionary = sim.robots.get_robot(robot_id)
	if r.is_empty():
		return {"ok": false, "reason": "unknown_robot"}

	_shaft_phase = ""
	_shaft_target_level = ""
	_visual_marked_blocked = false
	_at_autonomous_station = false
	_last_seen_sim_hours = float(sim.clock.sim_hours)
	velocity = Vector3.ZERO

	apply_robot_state(r, null, false)

	var auth_pos: Vector3 = _safe_walkable_pos(r.get("position", _get_world_pos()), str(r.get("zone", "")))
	_set_world_pos(auth_pos)
	last_nav_blocked = bool(r.get("path_blocked", false))
	last_step_mode = "reconciled"
	_last_sim_state = str(r.get("state", "idle"))
	_last_sim_task = str(r.get("current_task", "idle"))
	_sync_work_anim_from_state(last_nav_blocked, float(r.get("battery_wh", 1.0)))
	if has_anthro_rig() and not motor_lab_pose_override:
		_anthro_rig.set_station_work_profile(_get_allowed_station_profile_for_rig(last_nav_blocked, float(r.get("battery_wh", 1.0))))
	_animate_walk_limbs(0.0, 0.0)
	_update_visual_indicators(r, last_nav_blocked, 0.0)
	return _build_step_summary(r)


func get_shaft_phase() -> String:
	return _shaft_phase


func _load_manifest() -> void:
	if not _manifest_assets.is_empty():
		return
	if not FileAccess.file_exists(ASSETS_MANIFEST_PATH):
		return
	var raw := FileAccess.get_file_as_string(ASSETS_MANIFEST_PATH)
	if raw.is_empty():
		return
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		var d: Dictionary = parsed
		if d.get("assets", null) is Dictionary:
			_manifest_assets = (d["assets"] as Dictionary).duplicate(true)


func _manifest_part(part_id: String, fallback_hex: String, fallback_rough: float = 0.45) -> Dictionary:
	if _manifest_assets.has(part_id):
		var entry: Dictionary = _manifest_assets[part_id]
		if entry.get("tier0_procedural", null) is Dictionary:
			return entry["tier0_procedural"]
	return {
		"albedo_hex": fallback_hex,
		"roughness": fallback_rough,
		"size_m": [0.2, 0.2, 0.2],
	}


func _make_mat(col: Color, rough: float = 0.45, metal: float = 0.20, emit_col: Color = Color.BLACK, emit_energy: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	# Primitive BoxMesh / CylinderMesh do not carry ARRAY_COLOR -> keep false for WebGL 2 & WebGPU safety.
	mat.vertex_color_use_as_albedo = false
	mat.albedo_color = col
	mat.roughness = clampf(rough, 0.05, 1.0)
	mat.metallic = clampf(metal, 0.0, 1.0)
	if emit_energy > 0.001:
		mat.emission_enabled = true
		mat.emission = emit_col
		mat.emission_energy_multiplier = emit_energy
	return mat


func _ensure_rig() -> void:
	if _rig_built:
		if _rig_root != null:
			_rig_root.scale = Vector3.ONE * _rig_scale
		if _anthro_pivot != null:
			_anthro_pivot.scale = Vector3.ONE * _get_anthro_scale()
		return
	_rig_built = true

	# Physics capsule anchored with feet at local y = 0.0
	var col := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col == null:
		col = CollisionShape3D.new()
		col.name = "CollisionShape3D"
		var cap := CapsuleShape3D.new()
		cap.radius = 0.36 * _rig_scale
		cap.height = 1.65 * _rig_scale
		col.shape = cap
		col.position = Vector3(0.0, cap.height * 0.5, 0.0)
		add_child(col)

	# NavigationAgent3D for smooth Recast NavMesh pathing at 1x-10x
	nav_agent = get_node_or_null("NavigationAgent3D") as NavigationAgent3D
	if nav_agent == null:
		nav_agent = NavigationAgent3D.new()
		nav_agent.name = "NavigationAgent3D"
		nav_agent.path_desired_distance = 0.50
		nav_agent.target_desired_distance = 0.85
		nav_agent.path_max_distance = 1.5
		nav_agent.radius = 0.48
		nav_agent.height = 1.70
		add_child(nav_agent)

	_rig_root = Node3D.new()
	_rig_root.name = "RigRoot"
	_rig_root.scale = Vector3.ONE * _rig_scale
	add_child(_rig_root)

	var leg_mat := _make_mat(Color.html("#525c68"), 0.52, 0.25)

	# Articulated legs
	_left_leg_pivot = Node3D.new()
	_left_leg_pivot.name = "LeftLegPivot"
	_left_leg_pivot.position = Vector3(-0.13, 0.78, 0.0)
	_rig_root.add_child(_left_leg_pivot)
	_left_leg_mesh = _add_box_mesh(_left_leg_pivot, "LeftLegMesh", Vector3(0.0, -0.39, 0.0), Vector3(0.14, 0.78, 0.16), leg_mat)

	_right_leg_pivot = Node3D.new()
	_right_leg_pivot.name = "RightLegPivot"
	_right_leg_pivot.position = Vector3(0.13, 0.78, 0.0)
	_rig_root.add_child(_right_leg_pivot)
	_right_leg_mesh = _add_box_mesh(_right_leg_pivot, "RightLegMesh", Vector3(0.0, -0.39, 0.0), Vector3(0.14, 0.78, 0.16), leg_mat)

	# Modular torso chassis
	_chassis_mesh = _add_box_mesh(
		_rig_root,
		"ChassisMesh",
		Vector3(0.0, 1.09, 0.0),
		Vector3(0.44, 0.58, 0.28),
		_make_mat(Color.html("#c2cad2"), 0.42, 0.30)
	)

	# Modular chest/back battery pack
	_battery_pack_mesh = _add_box_mesh(
		_rig_root,
		"BatteryPackMesh",
		Vector3(0.0, 1.10, 0.20),
		Vector3(0.30, 0.36, 0.16),
		_make_mat(Color.html("#2b7a5b"), 0.46, 0.18)
	)

	# Modular articulated arms + end-effector grippers
	_left_shoulder_pivot = Node3D.new()
	_left_shoulder_pivot.name = "LeftShoulderPivot"
	_left_shoulder_pivot.position = Vector3(-0.32, 1.32, 0.0)
	_rig_root.add_child(_left_shoulder_pivot)
	_left_arm_mesh = _add_box_mesh(
		_left_shoulder_pivot,
		"LeftArmMesh",
		Vector3(0.0, -0.29, 0.0),
		Vector3(0.14, 0.58, 0.14),
		_make_mat(Color.html("#8f9aa6"), 0.44, 0.28)
	)
	_left_gripper_mesh = _add_box_mesh(
		_left_shoulder_pivot,
		"LeftGripperMesh",
		Vector3(0.0, -0.64, 0.0),
		Vector3(0.10, 0.14, 0.08),
		_make_mat(Color.html("#4c5661"), 0.50, 0.30)
	)

	_right_shoulder_pivot = Node3D.new()
	_right_shoulder_pivot.name = "RightShoulderPivot"
	_right_shoulder_pivot.position = Vector3(0.32, 1.32, 0.0)
	_rig_root.add_child(_right_shoulder_pivot)
	_right_arm_mesh = _add_box_mesh(
		_right_shoulder_pivot,
		"RightArmMesh",
		Vector3(0.0, -0.29, 0.0),
		Vector3(0.14, 0.58, 0.14),
		_make_mat(Color.html("#8f9aa6"), 0.44, 0.28)
	)
	_right_gripper_mesh = _add_box_mesh(
		_right_shoulder_pivot,
		"RightGripperMesh",
		Vector3(0.0, -0.64, 0.0),
		Vector3(0.10, 0.14, 0.08),
		_make_mat(Color.html("#4c5661"), 0.50, 0.30)
	)

	# Modular sensor head + visor + toggleable LiDAR turret
	_sensor_head_mesh = _add_box_mesh(
		_rig_root,
		"SensorHeadMesh",
		Vector3(0.0, 1.54, 0.0),
		Vector3(0.20, 0.22, 0.22),
		_make_mat(Color.html("#dbe2e8"), 0.32, 0.22)
	)
	_head_visor_mesh = _add_box_mesh(
		_sensor_head_mesh,
		"HeadVisorMesh",
		Vector3(0.0, 0.01, -0.115),
		Vector3(0.18, 0.07, 0.03),
		_make_mat(Color.html("#1a2b38"), 0.18, 0.35, Color(0.22, 0.80, 0.95), 0.75)
	)

	_lidar_turret_mesh = MeshInstance3D.new()
	_lidar_turret_mesh.name = "LidarTurretMesh"
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.068
	cyl.bottom_radius = 0.078
	cyl.height = 0.09
	cyl.radial_segments = 12
	_lidar_turret_mesh.mesh = cyl
	_lidar_turret_mesh.material_override = _make_mat(
		Color.html("#284a63"),
		0.24,
		0.40,
		Color(0.18, 0.92, 0.78),
		1.15
	)
	_lidar_turret_mesh.position = Vector3(0.0, 0.165, 0.0)
	_lidar_turret_mesh.visible = false
	_sensor_head_mesh.add_child(_lidar_turret_mesh)

	# Modular hip/back tool pod
	_tool_mount_mesh = _add_box_mesh(
		_rig_root,
		"ToolMountMesh",
		Vector3(0.27, 0.84, 0.10),
		Vector3(0.16, 0.24, 0.16),
		_make_mat(Color.html("#6ab08c"), 0.40, 0.25)
	)

	# Chest collar status LED
	status_led_material = _make_mat(
		Color.html("#22e87a"),
		0.20,
		0.10,
		Color(0.22, 0.92, 0.48),
		1.4
	)
	status_led_mesh = _add_box_mesh(
		self,
		"StatusLedMesh",
		Vector3(0.0, 1.32 * _rig_scale, -0.155 * _rig_scale),
		Vector3(0.16, 0.05, 0.04) * _rig_scale,
		status_led_material
	)

	# Distinct fleet collar / chest identification trim per robot ID
	var accent_col := get_fleet_accent_color()
	fleet_collar_accent_material = _make_mat(
		accent_col,
		0.24,
		0.30,
		accent_col,
		0.65
	)
	fleet_collar_accent_mesh = _add_box_mesh(
		self,
		"FleetCollarAccentMesh",
		Vector3(0.0, 1.375 * _rig_scale, -0.145 * _rig_scale),
		Vector3(0.19, 0.022, 0.032),
		fleet_collar_accent_material
	)

	# Overhead floating status badge
	status_label = Label3D.new()
	status_label.name = "StatusLabel"
	status_label.position = Vector3(0.0, 2.02 * _get_anthro_scale(), 0.0)
	status_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	status_label.font_size = 36
	status_label.pixel_size = 0.0045
	status_label.modulate = Color(0.92, 0.98, 1.0)
	status_label.outline_modulate = Color(0.06, 0.09, 0.12)
	status_label.outline_size = 7
	status_label.text = display_name
	add_child(status_label)

	_tier0_body_meshes = [
		_left_leg_mesh,
		_right_leg_mesh,
		_chassis_mesh,
		_battery_pack_mesh,
		_left_arm_mesh,
		_right_arm_mesh,
		_left_gripper_mesh,
		_right_gripper_mesh,
		_sensor_head_mesh,
		_head_visor_mesh,
		_tool_mount_mesh,
	]

	# Anatomical Anthro-01 endoskeleton pivot (Atlas=1.0x, PocketPal=1.44/1.68867x uniform)
	_anthro_pivot = Node3D.new()
	_anthro_pivot.name = "AnthroPivot"
	_anthro_pivot.scale = Vector3.ONE * _get_anthro_scale()
	add_child(_anthro_pivot)

	# Tier-1 sculpted legacy shell pivot (unscaled 1:1 metric so Atlas=1.65m and PocketPal=1.44m match manifest exact sizes)
	_tier1_pivot = Node3D.new()
	_tier1_pivot.name = "Tier1Pivot"
	add_child(_tier1_pivot)

	var is_pp := _is_pocketpal()
	var crown_y := 1.46 if is_pp else 1.67
	_tier1_lidar_ring = MeshInstance3D.new()
	_tier1_lidar_ring.name = "Tier1LidarCrown"
	var crown_cyl := CylinderMesh.new()
	crown_cyl.top_radius = 0.062
	crown_cyl.bottom_radius = 0.072
	crown_cyl.height = 0.055
	crown_cyl.radial_segments = 14
	_tier1_lidar_ring.mesh = crown_cyl
	_tier1_lidar_ring.position = Vector3(0.0, crown_y, 0.0)
	_tier1_lidar_ring.material_override = _make_mat(
		Color.html("#1e4e68"),
		0.22,
		0.45,
		Color(0.18, 0.95, 0.82),
		1.45
	)
	_tier1_lidar_ring.visible = false
	_tier1_pivot.add_child(_tier1_lidar_ring)

	_tier1_battery_accent = _add_box_mesh(
		_tier1_pivot,
		"Tier1BatteryCellAccent",
		Vector3(0.0, 1.00 if is_pp else 1.22, 0.195 if is_pp else 0.215),
		Vector3(0.16, 0.22, 0.05),
		_make_mat(Color.html("#1e5688"), 0.28, 0.30, Color(0.22, 0.72, 1.0), 1.35)
	)
	_tier1_battery_accent.visible = false

	_tier1_tool_pod_accent = _add_box_mesh(
		_tier1_pivot,
		"Tier1ToolPodAccent",
		Vector3(0.21 if is_pp else 0.23, 0.76 if is_pp else 0.86, 0.05),
		Vector3(0.07, 0.15, 0.10),
		_make_mat(Color.html("#6ab08c"), 0.34, 0.30, Color(0.32, 0.85, 0.65), 0.55)
	)
	_tier1_tool_pod_accent.visible = false

	set_visual_asset_tier(visual_asset_tier, null, active_quality_tier)


func _is_pocketpal() -> bool:
	return robot_id.to_lower().contains("pocketpal")


func _get_rig_scale_for_archetype() -> float:
	if archetype == "compact_lab":
		return 0.87
	if archetype == "heavy_utility":
		return ANTHRO_HEAVY_SCALE
	if _is_pocketpal() and archetype.is_empty():
		return 0.87
	return 1.0


func _get_anthro_scale() -> float:
	if archetype == "compact_lab":
		return ANTHRO_POCKETPAL_SCALE
	if archetype == "heavy_utility":
		return ANTHRO_HEAVY_SCALE
	if _is_pocketpal() and archetype.is_empty():
		return ANTHRO_POCKETPAL_SCALE
	return ANTHRO_ATLAS_SCALE


func get_anthro_scale() -> float:
	return _get_anthro_scale()


func get_fleet_accent_color() -> Color:
	var key := robot_id.strip_edges().to_lower()
	if FLEET_ACCENT_COLORS.has(key):
		return FLEET_ACCENT_COLORS[key] as Color
	if key.contains("pocketpal"):
		return FLEET_ACCENT_COLORS["pocketpal-02"] as Color
	if key.contains("atlas"):
		return FLEET_ACCENT_COLORS["atlas-01"] as Color
	var h := float(abs(key.hash()) % 360) / 360.0
	return Color.from_hsv(h, 0.65, 0.92, 1.0)


func _apply_fleet_accent_visual() -> void:
	_last_accent_robot_id = robot_id
	var col := get_fleet_accent_color()
	if fleet_collar_accent_material != null:
		fleet_collar_accent_material.albedo_color = col
		fleet_collar_accent_material.emission_enabled = true
		fleet_collar_accent_material.emission = col
		fleet_collar_accent_material.emission_energy_multiplier = 0.65
	if status_label != null:
		status_label.modulate = Color(0.92, 0.98, 1.0).lerp(col, 0.18)


func _skin_metrics_sig(metrics: Dictionary) -> String:
	if metrics.is_empty():
		return ""
	return "%.2f|%.2f|%.2f" % [
		float(metrics.get("vascular_perfusion_pct", -1.0)),
		float(metrics.get("cell_viability_pct", -1.0)),
		float(metrics.get("hair_follicle_density_per_cm2", -1.0)),
	]


func _get_tier1_asset_id() -> String:
	return "robot_pocketpal_02" if _is_pocketpal() else "robot_atlas_01"


func _get_tier1_target_size() -> Vector3:
	return Vector3(0.58, 1.44, 0.36) if _is_pocketpal() else Vector3(0.68, 1.65, 0.38)


func has_anthro_rig() -> bool:
	return (
		_anthro_rig != null
		and is_instance_valid(_anthro_rig)
		and not _anthro_rig.is_queued_for_deletion()
		and _anthro_pivot != null
		and _anthro_rig.get_parent() == _anthro_pivot
	)


func get_anthro_rig() -> AnthroRig:
	return _anthro_rig if has_anthro_rig() else null


func has_legacy_shell_visual() -> bool:
	return (
		_tier1_visual != null
		and is_instance_valid(_tier1_visual)
		and not _tier1_visual.is_queued_for_deletion()
		and _tier1_pivot != null
		and _tier1_visual.get_parent() == _tier1_pivot
	)


func get_legacy_shell_visual() -> Node3D:
	return _tier1_visual if has_legacy_shell_visual() else null


func has_tier1_visual() -> bool:
	return has_anthro_rig() or has_legacy_shell_visual()


func get_tier1_visual() -> Node3D:
	if has_anthro_rig():
		return _anthro_rig
	return _tier1_visual if has_legacy_shell_visual() else null


func set_covering(
	new_covering: String,
	fabricated_or_lib: Variant = null,
	opacity: float = -1.0,
	skin_metrics: Variant = null,
	lib_override: AssetLibrary = null
) -> Dictionary:
	_ensure_rig()
	var clean := new_covering.strip_edges().to_lower()
	if not VALID_COVERINGS.has(clean):
		return {
			"ok": false,
			"reason": "invalid_covering",
			"error": "invalid_covering",
			"robot_id": robot_id,
			"requested_covering": clean,
			"covering": covering,
		}

	var lib: AssetLibrary = lib_override
	var has_explicit_fabricated := false
	var explicit_fabricated := false
	if fabricated_or_lib is AssetLibrary:
		lib = fabricated_or_lib as AssetLibrary
	elif fabricated_or_lib is bool:
		has_explicit_fabricated = true
		explicit_fabricated = bool(fabricated_or_lib)

	if RobotFleetSim.FABRICABLE_COVERINGS.has(clean):
		var allowed := false
		if has_explicit_fabricated:
			allowed = explicit_fabricated
		elif sim != null and not robot_id.is_empty():
			allowed = sim.robots.is_covering_available_for_robot(robot_id, clean)
		if not allowed:
			return {
				"ok": false,
				"reason": "requires_fabrication",
				"error": "requires_fabrication",
				"robot_id": robot_id,
				"requested_covering": clean,
				"covering": covering,
			}

	if sim != null and not robot_id.is_empty() and not has_explicit_fabricated:
		if sim.robots.get_robot_covering(robot_id) != clean:
			var sim_res := sim.robots.set_robot_covering(robot_id, clean)
			if not bool(sim_res.get("ok", false)):
				var fail_reason := str(sim_res.get("reason", "requires_fabrication"))
				return {
					"ok": false,
					"reason": fail_reason,
					"error": fail_reason,
					"robot_id": robot_id,
					"requested_covering": clean,
					"covering": covering,
				}

	covering = clean
	if not is_nan(opacity) and not is_inf(opacity) and opacity >= 0.0:
		covering_opacity = clampf(opacity, 0.0, 1.0)
	elif sim != null and not robot_id.is_empty():
		covering_opacity = sim.robots.get_robot_covering_opacity(robot_id)

	if skin_metrics == null:
		if clean == "bioprinted_skin" and sim != null and not robot_id.is_empty():
			var r_now := sim.robots.get_robot(robot_id)
			var sm: Variant = r_now.get("skin_metrics", {})
			covering_skin_metrics = (sm as Dictionary).duplicate(true) if sm is Dictionary else {}
		elif clean != "bioprinted_skin":
			covering_skin_metrics.clear()
	elif skin_metrics is Dictionary:
		var sm_dict := skin_metrics as Dictionary
		if sm_dict.is_empty() or clean != "bioprinted_skin":
			covering_skin_metrics.clear()
		else:
			covering_skin_metrics = sm_dict.duplicate(true)
	elif clean != "bioprinted_skin":
		covering_skin_metrics.clear()
	_last_synced_skin_sig = _skin_metrics_sig(covering_skin_metrics)

	set_visual_asset_tier(visual_asset_tier, lib, active_quality_tier)
	return {
		"ok": true,
		"reason": "",
		"error": "",
		"robot_id": robot_id,
		"covering": covering,
		"covering_opacity": covering_opacity,
	}


func set_covering_opacity(opacity: float) -> float:
	if is_nan(opacity) or is_inf(opacity):
		return covering_opacity
	covering_opacity = clampf(opacity, 0.0, 1.0)
	if has_anthro_rig() and covering != "legacy_printed_shell":
		_anthro_rig.set_covering_layer(covering, covering_opacity, null)
	return covering_opacity


func apply_robot_state(robot_dict: Dictionary, lib: AssetLibrary = null, update_badge: bool = true) -> void:
	_ensure_rig()
	if robot_dict.is_empty():
		return

	var new_name := str(robot_dict.get("name", display_name))
	if not new_name.is_empty() and new_name != display_name:
		display_name = new_name
		var talk_label := "[E] Talk to %s" % display_name
		set_meta("interactable_label", talk_label)
		set_meta("interactable_prompt", talk_label)

	var new_arch := str(robot_dict.get("archetype", archetype)).strip_edges().to_lower()
	if not new_arch.is_empty() and new_arch != archetype:
		archetype = new_arch
		_rig_scale = _get_rig_scale_for_archetype()
		if _rig_root != null:
			_rig_root.scale = Vector3.ONE * _rig_scale
		if _anthro_pivot != null:
			_anthro_pivot.scale = Vector3.ONE * _get_anthro_scale()
		if status_label != null:
			status_label.position.y = 2.02 * _get_anthro_scale()
		_sync_tier1_modular_accents()

	if robot_dict.get("installed_parts", null) is Dictionary:
		_maybe_sync_parts(robot_dict["installed_parts"])

	var target_cov := str(robot_dict.get("covering", covering)).strip_edges().to_lower()
	if not VALID_COVERINGS.has(target_cov):
		target_cov = "none"
	var raw_op: Variant = robot_dict.get("covering_opacity", covering_opacity)
	var target_op := covering_opacity
	if raw_op != null:
		var tv := typeof(raw_op)
		if tv == TYPE_INT or tv == TYPE_FLOAT:
			var op_f := float(raw_op)
			if not is_nan(op_f) and not is_inf(op_f):
				target_op = clampf(op_f, 0.0, 1.0)
		elif tv == TYPE_STRING and str(raw_op).strip_edges().is_valid_float():
			var op_fs := float(str(raw_op).strip_edges())
			if not is_nan(op_fs) and not is_inf(op_fs):
				target_op = clampf(op_fs, 0.0, 1.0)
	var sm_raw: Variant = robot_dict.get("skin_metrics", {})
	var target_sm: Dictionary = (sm_raw as Dictionary).duplicate(true) if sm_raw is Dictionary else {}
	var next_sig := _skin_metrics_sig(target_sm)

	var cov_changed := (target_cov != covering)
	var op_changed := absf(target_op - covering_opacity) > 1e-4
	var sm_changed := (next_sig != _last_synced_skin_sig)

	if cov_changed:
		var allow_fab := RobotFleetSim.FABRICABLE_COVERINGS.has(target_cov)
		if allow_fab:
			var fab_ok := true if (sim == null or robot_id.is_empty()) else sim.robots.is_covering_available_for_robot(robot_id, target_cov)
			set_covering(target_cov, fab_ok, target_op, target_sm, lib)
		else:
			set_covering(target_cov, lib, target_op, target_sm)
	elif op_changed or sm_changed:
		covering_opacity = target_op
		covering_skin_metrics = target_sm
		_last_synced_skin_sig = next_sig
		if has_anthro_rig() and covering != "legacy_printed_shell":
			_anthro_rig.set_covering_layer(covering, covering_opacity, covering_skin_metrics)

	# Sync M9 bioprinted iris & Anagen hair pigments (only when changed or rig out of sync)
	var raw_iris := str(robot_dict.get("iris_pigment", iris_pigment)).strip_edges().to_lower()
	var target_iris := raw_iris if RobotFleetSim.VALID_IRIS_PIGMENTS.has(raw_iris) else iris_pigment
	var raw_hair := str(robot_dict.get("hair_pigment", hair_pigment)).strip_edges().to_lower()
	var target_hair := raw_hair if RobotFleetSim.VALID_HAIR_PIGMENTS.has(raw_hair) else hair_pigment
	iris_pigment = target_iris
	hair_pigment = target_hair
	if has_anthro_rig():
		if (
			iris_pigment != _last_synced_iris_pigment
			or hair_pigment != _last_synced_hair_pigment
			or _anthro_rig.get_iris_pigment() != iris_pigment
			or _anthro_rig.get_hair_pigment() != hair_pigment
		):
			_anthro_rig.set_bioprinted_pigments(iris_pigment, hair_pigment)
			_last_synced_iris_pigment = iris_pigment
			_last_synced_hair_pigment = hair_pigment

	# Sync M9 autonomous task, progress, thermal throttle & work animation state
	if robot_dict.has("assigned_task"):
		var raw_at := str(robot_dict.get("assigned_task", "idle")).strip_edges().to_lower()
		if RobotFleetSim.VALID_ASSIGNED_TASKS.has(raw_at):
			if raw_at != assigned_task:
				_at_autonomous_station = false
			assigned_task = raw_at
	if robot_dict.has("task_progress"):
		var raw_tp: Variant = robot_dict.get("task_progress", task_progress)
		if typeof(raw_tp) == TYPE_INT or typeof(raw_tp) == TYPE_FLOAT:
			var f_tp := float(raw_tp)
			if is_finite(f_tp):
				task_progress = clampf(f_tp, 0.0, 1.0)
	if robot_dict.has("thermal_throttle"):
		thermal_throttle = bool(robot_dict.get("thermal_throttle", false))
	if robot_dict.has("state"):
		_last_sim_state = str(robot_dict.get("state", _last_sim_state))
	if robot_dict.has("current_task"):
		_last_sim_task = str(robot_dict.get("current_task", _last_sim_task))

	var r_blocked := bool(robot_dict.get("path_blocked", last_nav_blocked))
	var r_bat_wh := float(robot_dict.get("battery_wh", 1.0))
	_sync_work_anim_from_state(r_blocked, r_bat_wh)
	if has_anthro_rig() and not motor_lab_pose_override:
		_anthro_rig.set_station_work_profile(_get_allowed_station_profile_for_rig(r_blocked, r_bat_wh))

	if update_badge and (
		robot_dict.has("assigned_task")
		or robot_dict.has("current_task")
		or robot_dict.has("task_progress")
		or robot_dict.has("thermal_throttle")
		or robot_dict.has("battery_wh")
		or robot_dict.has("motor_temp_c")
	):
		_update_status_badge(robot_dict, r_blocked)

	if _last_accent_robot_id != robot_id:
		_apply_fleet_accent_visual()


func _get_allowed_station_profile_for_rig(is_blocked: bool, bat_wh: float) -> String:
	var is_halted := is_blocked or _last_sim_state == "path_blocked" or _last_sim_state == "battery_depleted" or bat_wh <= 1e-6
	if is_halted or _last_sim_state == "moving" or _last_sim_state == "following":
		return "none"
	if _last_sim_task == "idle" and assigned_task != "idle" and not _at_autonomous_station:
		return "none"
	return _active_work_anim if AnthroRig.VALID_STATION_PROFILES.has(_active_work_anim) else "none"


func _sync_work_anim_from_state(is_blocked: bool = false, bat_wh: float = 1.0) -> void:
	var is_halted := is_blocked or _last_sim_state == "path_blocked" or _last_sim_state == "battery_depleted" or bat_wh <= 1e-6
	if is_halted:
		_at_autonomous_station = false
		_active_work_anim = "idle"
		return
	if _last_sim_state == "moving" or _last_sim_state == "following":
		_active_work_anim = "walk"
		return
	if _last_sim_task != "idle":
		match _last_sim_task:
			"grow_room_tending", "cleaning":
				_active_work_anim = "tend_crops"
			"bioprinting_assist", "drone_fabrication", "maintenance", "kitchen_prep":
				_active_work_anim = "work_bench"
			"regen_lab_assist", "animal_training":
				_active_work_anim = "inspect"
			"recharge", "dock_workshop":
				_active_work_anim = "recharge_dock"
			"follow_player":
				_active_work_anim = "idle"
			_:
				_active_work_anim = "work_bench" if _last_sim_state == "working" else "idle"
		return
	if assigned_task != "idle":
		if _at_autonomous_station:
			var wp_info := get_station_waypoint(assigned_task, get_robot_slot_index(robot_id))
			var prof := str(wp_info.get("anim_profile", "none"))
			_active_work_anim = prof if prof != "none" else "idle"
		elif last_step_mode in ["station_walk", "shaft_approach", "shaft_vertical", "shaft_exit"]:
			_active_work_anim = "walk"
		else:
			_active_work_anim = "idle"
		return
	if _last_sim_state == "charging" or _last_sim_state == "docked":
		_active_work_anim = "recharge_dock"
	else:
		_active_work_anim = "idle"


func set_anthro_view_mode(mode: String) -> String:
	anthro_view_mode = AnthroRig.normalize_view_mode(mode)
	if has_anthro_rig():
		_anthro_rig.set_anthro_view_mode(anthro_view_mode)
	return anthro_view_mode


func apply_lod_quality_tier(quality_tier: String) -> int:
	active_quality_tier = AssetLibrary.normalize_quality_tier(quality_tier)
	if has_anthro_rig():
		return _anthro_rig.apply_quality_tier(active_quality_tier)
	if has_legacy_shell_visual():
		return AssetLibrary.apply_lod_tier_to_subtree(_tier1_visual, active_quality_tier)
	return 0


func set_visual_asset_tier(tier: String, lib: AssetLibrary = null, quality_tier: String = "") -> bool:
	_ensure_rig()
	visual_asset_tier = AssetLibrary.normalize_visual_tier(tier)
	if not quality_tier.is_empty():
		active_quality_tier = AssetLibrary.normalize_quality_tier(quality_tier)

	if visual_asset_tier == "tier0":
		_detach_anthro_rig()
		_detach_tier1_visual()
		_set_tier0_body_visible(true)
		_sync_tier1_modular_accents()
		return false

	# Tier-1 + Anthro-01 Endoskeleton (uncovered "none" OR conformal M8 coverings on AnthroRig)
	if covering != "legacy_printed_shell":
		_detach_tier1_visual()
		if not has_anthro_rig():
			var rig := AnthroRig.new()
			_anthro_pivot.add_child(rig)
			if rig.setup(active_quality_tier, anthro_view_mode):
				_anthro_rig = rig
			else:
				_anthro_pivot.remove_child(rig)
				rig.free()
		if has_anthro_rig():
			_anthro_rig.apply_quality_tier(active_quality_tier)
			_anthro_rig.set_anthro_view_mode(anthro_view_mode)
			if not current_visual_parts.is_empty():
				_anthro_rig.apply_installed_parts(current_visual_parts)
			if covering != "none" or _anthro_rig.has_covering_layer():
				_anthro_rig.set_covering_layer(covering, covering_opacity, covering_skin_metrics)
			_anthro_rig.set_bioprinted_pigments(iris_pigment, hair_pigment)
			_set_tier0_body_visible(false)
			_sync_tier1_modular_accents()
			if sim != null and not robot_id.is_empty():
				var r_live := sim.robots.get_robot(robot_id)
				if not r_live.is_empty():
					_update_visual_indicators(r_live, last_nav_blocked, 0.0)
			return true
		_set_tier0_body_visible(true)
		_sync_tier1_modular_accents()
		return false

	# Tier-1 + covering == "legacy_printed_shell" -> Milestone 6 Tripo H3.1 GLB
	_detach_anthro_rig()
	var wanted_id := _get_tier1_asset_id()
	if has_legacy_shell_visual() and str(_tier1_visual.get_meta("tier1_asset_id", "")) == wanted_id:
		AssetLibrary.apply_lod_tier_to_subtree(_tier1_visual, active_quality_tier)
		_set_tier0_body_visible(false)
		_sync_tier1_modular_accents()
		return true

	_detach_tier1_visual()
	var use_lib := lib if lib != null else AssetLibrary.new()
	var prev_lib_tier := use_lib.visual_asset_tier
	if AssetLibrary.normalize_visual_tier(prev_lib_tier) != "tier1":
		use_lib.set_visual_asset_tier("tier1")
	var vis := use_lib.instantiate_visual(wanted_id, _get_tier1_target_size(), active_quality_tier)
	if lib != null and prev_lib_tier != use_lib.visual_asset_tier:
		use_lib.set_visual_asset_tier(prev_lib_tier)

	if vis != null and _tier1_pivot != null:
		_bind_tier1_visor_material(vis)
		_tier1_pivot.add_child(vis)
		_tier1_visual = vis
		_set_tier0_body_visible(false)
		_sync_tier1_modular_accents()
		if sim != null and not robot_id.is_empty():
			var r_live := sim.robots.get_robot(robot_id)
			if not r_live.is_empty():
				_update_visual_indicators(r_live, last_nav_blocked, 0.0)
		return true

	_set_tier0_body_visible(true)
	_sync_tier1_modular_accents()
	return false


func _detach_anthro_rig() -> void:
	if _anthro_rig != null and is_instance_valid(_anthro_rig):
		if _anthro_rig.get_parent() != null:
			_anthro_rig.get_parent().remove_child(_anthro_rig)
		_anthro_rig.free()
	_anthro_rig = null


func _detach_tier1_visual() -> void:
	if _tier1_visual != null and is_instance_valid(_tier1_visual):
		if _tier1_visual.get_parent() != null:
			_tier1_visual.get_parent().remove_child(_tier1_visual)
		_tier1_visual.free()
	_tier1_visual = null
	_tier1_visor_material = null


func _set_tier0_body_visible(is_vis: bool) -> void:
	for node in _tier0_body_meshes:
		if node != null and is_instance_valid(node):
			node.visible = is_vis


func _bind_tier1_visor_material(vis: Node3D) -> void:
	_tier1_visor_material = StandardMaterial3D.new()
	_tier1_visor_material.vertex_color_use_as_albedo = true
	_tier1_visor_material.albedo_color = Color.html("#2ce8ff")
	_tier1_visor_material.roughness = 0.16
	_tier1_visor_material.metallic = 0.05
	_tier1_visor_material.emission_enabled = true
	_tier1_visor_material.emission = Color.html("#3cf2ff")
	_tier1_visor_material.emission_energy_multiplier = 1.6

	var stack: Array[Node] = [vis]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				for s_idx in range(mi.mesh.get_surface_count()):
					var arrays := mi.mesh.surface_get_arrays(s_idx)
					if arrays.size() <= Mesh.ARRAY_COLOR or arrays[Mesh.ARRAY_COLOR] == null:
						continue
					var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
					if cols.is_empty():
						continue
					var bmat := mi.mesh.surface_get_material(s_idx)
					if bmat != null and str(bmat.resource_name).strip_edges() == "PBR_robot_visor_emissive":
						mi.set_surface_override_material(s_idx, _tier1_visor_material)
		for ch in cur.get_children():
			stack.append(ch)


func _sync_tier1_modular_accents() -> void:
	var legacy_active := has_legacy_shell_visual()
	var anthro_active := has_anthro_rig()
	var is_pp := _is_pocketpal()
	if _tier1_lidar_ring != null:
		_tier1_lidar_ring.position.y = 1.46 if is_pp else 1.67
		_tier1_lidar_ring.visible = legacy_active and (str(current_visual_parts.get("sensor_head", "")) == "sensor_head_lidar_bio")
	if _tier1_battery_accent != null:
		_tier1_battery_accent.position = Vector3(0.0, 1.00 if is_pp else 1.22, 0.195 if is_pp else 0.215)
		_tier1_battery_accent.visible = legacy_active and (str(current_visual_parts.get("battery_pack", "")) == "battery_pack_2400wh")
	if _tier1_tool_pod_accent != null:
		var t_id := str(current_visual_parts.get("tool_mount", ""))
		var is_diag := (t_id == "tool_mount_diagnostics")
		var x_side := -1.0 if is_diag else 1.0
		_tier1_tool_pod_accent.position = Vector3(x_side * (0.21 if is_pp else 0.23), 0.76 if is_pp else 0.86, 0.05)
		_tier1_tool_pod_accent.visible = legacy_active and not t_id.is_empty()
		if _tier1_tool_pod_accent.material_override is StandardMaterial3D:
			var tmat := _tier1_tool_pod_accent.material_override as StandardMaterial3D
			tmat.albedo_color = Color.html("#b8963e") if is_diag else Color.html("#6ab08c")
			tmat.emission = Color(0.98, 0.72, 0.20) if is_diag else Color(0.32, 0.85, 0.65)
			tmat.emission_energy_multiplier = 0.75 if is_diag else 0.55
	if status_led_mesh != null:
		if anthro_active:
			status_led_mesh.scale = Vector3(0.70, 0.70, 0.70)
			_update_anthro_sternum_led()
		elif legacy_active:
			status_led_mesh.scale = Vector3.ONE
			if is_pp:
				# Tripo H3.1 PocketPal-02 pearl chest spans y=0.88..1.05 (front surface z=-0.160 at y=0.99)
				status_led_mesh.position = Vector3(0.0, 0.99, -0.162)
			else:
				# Tripo H3.1 Atlas-01 brushed aluminum chest cuirass spans y=1.12..1.26 (front surface z=-0.135 at y=1.20)
				status_led_mesh.position = Vector3(0.0, 1.20, -0.138)
		else:
			status_led_mesh.scale = Vector3.ONE
			status_led_mesh.position = Vector3(0.0, 1.32 * _rig_scale, -0.155 * _rig_scale)
	if fleet_collar_accent_mesh != null and status_led_mesh != null:
		var s := _get_anthro_scale() if anthro_active else _rig_scale
		fleet_collar_accent_mesh.scale = Vector3(0.82, 0.82, 0.82) * s if anthro_active else Vector3.ONE * s
		fleet_collar_accent_mesh.position = status_led_mesh.position + Vector3(0.0, 0.052 * s, 0.008 * s)


func _update_anthro_sternum_led() -> void:
	if status_led_mesh != null and has_anthro_rig() and _anthro_pivot != null:
		status_led_mesh.position = _anthro_pivot.transform * _anthro_rig.get_sternum_local_pos()
		if fleet_collar_accent_mesh != null:
			var s := _get_anthro_scale()
			fleet_collar_accent_mesh.position = status_led_mesh.position + Vector3(0.0, 0.052 * s, 0.008 * s)


func set_motor_lab_override(enabled: bool) -> void:
	motor_lab_pose_override = enabled


func sync_anthro_sternum_led() -> void:
	_update_anthro_sternum_led()


func _add_box_mesh(parent: Node3D, node_name: String, pos: Vector3, size: Vector3, mat: StandardMaterial3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.position = pos
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func sync_installed_parts(installed_parts: Dictionary) -> void:
	_ensure_rig()
	if installed_parts.is_empty():
		return

	if installed_parts.has("chassis"):
		var cid := str(installed_parts["chassis"])
		current_visual_parts["chassis"] = cid
		_apply_chassis_visual(cid)

	if installed_parts.has("arm"):
		var aid := str(installed_parts["arm"])
		current_visual_parts["arm"] = aid
		_apply_arm_visual(aid)

	if installed_parts.has("gripper"):
		var gid := str(installed_parts["gripper"])
		current_visual_parts["gripper"] = gid
		_apply_gripper_visual(gid)

	if installed_parts.has("battery_pack"):
		var bid := str(installed_parts["battery_pack"])
		current_visual_parts["battery_pack"] = bid
		_apply_battery_visual(bid)

	if installed_parts.has("sensor_head"):
		var sid := str(installed_parts["sensor_head"])
		current_visual_parts["sensor_head"] = sid
		_apply_sensor_head_visual(sid)

	if installed_parts.has("tool_mount"):
		var tid := str(installed_parts["tool_mount"])
		current_visual_parts["tool_mount"] = tid
		_apply_tool_mount_visual(tid)

	if has_anthro_rig():
		_anthro_rig.apply_installed_parts(current_visual_parts)
	_sync_tier1_modular_accents()


func _apply_chassis_visual(part_id: String) -> void:
	var spec := _manifest_part(part_id, "#c2cad2", 0.42)
	var col := Color.html(str(spec.get("albedo_hex", "#c2cad2")))
	var rough := float(spec.get("roughness", 0.42))
	var box_size := Vector3(0.44, 0.58, 0.28)
	var leg_col := Color.html("#525c68")
	if part_id == "chassis_carbon_agile":
		box_size = Vector3(0.39, 0.56, 0.24)
		leg_col = Color.html("#22272e")
	elif robot_id.to_lower().contains("pocketpal"):
		col = col.lerp(Color.html("#79a3b8"), 0.42)

	(_chassis_mesh.mesh as BoxMesh).size = box_size
	_chassis_mesh.material_override = _make_mat(col, rough, 0.30 if part_id != "chassis_carbon_agile" else 0.18)
	var leg_mat := _make_mat(leg_col, 0.48, 0.24)
	_left_leg_mesh.material_override = leg_mat
	_right_leg_mesh.material_override = leg_mat


func _apply_arm_visual(part_id: String) -> void:
	var spec := _manifest_part(part_id, "#8f9aa6", 0.44)
	var col := Color.html(str(spec.get("albedo_hex", "#8f9aa6")))
	var rough := float(spec.get("roughness", 0.44))
	var arm_size := Vector3(0.14, 0.58, 0.14)
	var shoulder_x := 0.32
	if part_id == "arm_heavy_actuator":
		arm_size = Vector3(0.21, 0.62, 0.21)
		shoulder_x = 0.36
	elif part_id == "arm_precision_micro":
		arm_size = Vector3(0.10, 0.56, 0.10)
		shoulder_x = 0.30

	_left_shoulder_pivot.position.x = -shoulder_x
	_right_shoulder_pivot.position.x = shoulder_x
	(_left_arm_mesh.mesh as BoxMesh).size = arm_size
	(_right_arm_mesh.mesh as BoxMesh).size = arm_size
	_left_arm_mesh.position.y = -arm_size.y * 0.5
	_right_arm_mesh.position.y = -arm_size.y * 0.5
	_left_gripper_mesh.position.y = -arm_size.y - 0.08
	_right_gripper_mesh.position.y = -arm_size.y - 0.08

	var mat := _make_mat(col, rough, 0.32)
	_left_arm_mesh.material_override = mat
	_right_arm_mesh.material_override = mat


func _apply_gripper_visual(part_id: String) -> void:
	var spec := _manifest_part(part_id, "#4c5661", 0.50)
	var col := Color.html(str(spec.get("albedo_hex", "#4c5661")))
	var rough := float(spec.get("roughness", 0.50))
	var g_size := Vector3(0.10, 0.14, 0.08)
	var emit_col := Color.BLACK
	var emit_energy := 0.0
	if part_id == "gripper_dexterous_5f":
		g_size = Vector3(0.11, 0.18, 0.09)
		emit_col = Color(0.24, 0.72, 0.85)
		emit_energy = 0.35
	elif part_id == "gripper_heavy_clamp":
		g_size = Vector3(0.17, 0.20, 0.14)

	(_left_gripper_mesh.mesh as BoxMesh).size = g_size
	(_right_gripper_mesh.mesh as BoxMesh).size = g_size
	var mat := _make_mat(col, rough, 0.36, emit_col, emit_energy)
	_left_gripper_mesh.material_override = mat
	_right_gripper_mesh.material_override = mat


func _apply_battery_visual(part_id: String) -> void:
	var spec := _manifest_part(part_id, "#2b7a5b", 0.46)
	var col := Color.html(str(spec.get("albedo_hex", "#2b7a5b")))
	var rough := float(spec.get("roughness", 0.46))
	var b_size := Vector3(0.30, 0.36, 0.16)
	var emit_col := Color(0.14, 0.65, 0.42)
	var emit_energy := 0.35
	var z_off := 0.20
	if part_id == "battery_pack_2400wh":
		b_size = Vector3(0.38, 0.48, 0.24)
		emit_col = Color(0.18, 0.68, 1.0)
		emit_energy = 1.35
		z_off = 0.24

	(_battery_pack_mesh.mesh as BoxMesh).size = b_size
	_battery_pack_mesh.position = Vector3(0.0, 1.10, z_off)
	_battery_pack_mesh.material_override = _make_mat(col, rough, 0.22, emit_col, emit_energy)


func _apply_sensor_head_visual(part_id: String) -> void:
	var spec := _manifest_part(part_id, "#dbe2e8", 0.32)
	var col := Color.html(str(spec.get("albedo_hex", "#dbe2e8")))
	var rough := float(spec.get("roughness", 0.32))
	var is_lidar := (part_id == "sensor_head_lidar_bio")
	var h_size := Vector3(0.23, 0.26, 0.24) if is_lidar else Vector3(0.20, 0.22, 0.22)

	(_sensor_head_mesh.mesh as BoxMesh).size = h_size
	_sensor_head_mesh.material_override = _make_mat(col, rough, 0.24)
	_head_visor_mesh.position = Vector3(0.0, 0.01, -h_size.z * 0.5 - 0.01)
	_head_visor_mesh.material_override = _make_mat(
		Color.html("#152a38"),
		0.16,
		0.40,
		Color(0.22, 0.95, 0.78) if is_lidar else Color(0.25, 0.78, 0.98),
		1.15 if is_lidar else 0.75
	)
	if _lidar_turret_mesh != null:
		_lidar_turret_mesh.visible = is_lidar
		_lidar_turret_mesh.position.y = h_size.y * 0.5 + 0.045


func _apply_tool_mount_visual(part_id: String) -> void:
	var spec := _manifest_part(part_id, "#6ab08c", 0.40)
	var col := Color.html(str(spec.get("albedo_hex", "#6ab08c")))
	var rough := float(spec.get("roughness", 0.40))
	var t_size := Vector3(0.16, 0.26, 0.16)
	var emit_col := Color(0.45, 0.35, 0.95)
	var emit_energy := 0.45
	var pos := Vector3(0.27, 0.84, 0.10)
	if part_id == "tool_mount_diagnostics":
		t_size = Vector3(0.20, 0.20, 0.19)
		emit_col = Color(0.98, 0.72, 0.20)
		emit_energy = 0.65
		pos = Vector3(-0.27, 0.86, 0.10)

	(_tool_mount_mesh.mesh as BoxMesh).size = t_size
	_tool_mount_mesh.position = pos
	_tool_mount_mesh.material_override = _make_mat(col, rough, 0.30, emit_col, emit_energy)


## Compatibility alias matching task-8-brief.md signature.
func sync_from_sim(robot_state: Dictionary, player_pos: Vector3, sim_speed: float, dt: float) -> Dictionary:
	if robot_state.has("installed_parts") and robot_state["installed_parts"] is Dictionary:
		_maybe_sync_parts(robot_state["installed_parts"])
	if sim != null and not robot_id.is_empty():
		var prev_speed := sim.clock.speed_scale
		if sim_speed > 0.0 and not is_equal_approx(sim_speed, prev_speed):
			sim.clock.speed_scale = sim_speed
		var res := step_visual(dt, player_pos, null)
		sim.clock.speed_scale = prev_speed
		return res

	# Standalone update when sim is not bound
	apply_robot_state(robot_state)
	var auth_pos: Vector3 = robot_state.get("position", _get_world_pos())
	var blocked := bool(robot_state.get("path_blocked", false))
	if not blocked:
		if sim_speed > 10.0:
			_set_world_pos(_get_world_pos().move_toward(auth_pos, maxf(12.0, 2.0 * sim_speed) * maxf(0.001, dt)))
		else:
			_set_world_pos(_get_world_pos().move_toward(auth_pos, RobotFleetSim.BASE_WALK_SPEED_MPS * maxf(0.001, dt)))
	_update_visual_indicators(robot_state, blocked, dt)
	return {
		"ok": true,
		"robot_id": robot_id,
		"mode": "blocked" if blocked else "sync_from_sim",
		"position": _get_world_pos(),
		"path_blocked": blocked,
		"thermal_glow": thermal_glow_active,
		"led_color": status_led_material.emission if status_led_material != null else Color.WHITE,
	}


func step_visual(dt: float, player_pos: Vector3, world_builder: WorldBuilder = null) -> Dictionary:
	_ensure_rig()
	if sim == null or robot_id.is_empty():
		return {"ok": false, "reason": "not_setup"}

	var r: Dictionary = sim.robots.get_robot(robot_id)
	if r.is_empty():
		return {"ok": false, "reason": "unknown_robot"}

	var safe_dt := maxf(0.0, dt) if (not is_nan(dt) and not is_inf(dt)) else 0.0
	_pulse_time += safe_dt
	_last_player_dist_m = _get_world_pos().distance_to(player_pos)

	# Auto-sync modular visual sub-meshes, archetype, covering, opacity & skin metrics (badge updated once at end of step_visual)
	apply_robot_state(r, null, false)

	var speed_scale := float(sim.clock.speed_scale)
	var now_h := float(sim.clock.sim_hours)
	var sim_hours_jump := now_h - _last_seen_sim_hours
	_last_seen_sim_hours = now_h

	var auth_pos: Vector3 = r.get("position", _get_world_pos())
	var task := str(r.get("current_task", "idle"))
	var state := str(r.get("state", "idle"))
	_last_sim_state = state
	_last_sim_task = task
	var target_zone := str(r.get("target_zone", ""))
	var sim_path_blocked := bool(r.get("path_blocked", false))
	var bat_wh := float(r.get("battery_wh", 0.0))
	var speed_mps := maxf(0.4, float(r.get("speed_mps", RobotFleetSim.BASE_WALK_SPEED_MPS)))
	var moving_speed_anim := 0.0
	var is_blocked := false

	# 1) Fast-forward or load-save time jump reconciliation (both forward +6h and backward save loads)
	if absf(sim_hours_jump) > FAST_FORWARD_JUMP_H:
		_shaft_phase = ""
		_shaft_target_level = ""
		_visual_marked_blocked = false
		_at_autonomous_station = false
		_set_world_pos(_safe_walkable_pos(auth_pos, str(r.get("zone", ""))))
		velocity = Vector3.ZERO
		is_blocked = sim_path_blocked
		last_nav_blocked = is_blocked
		last_step_mode = "fast_forward_sync"
		_sync_work_anim_from_state(is_blocked, bat_wh)
		if has_anthro_rig() and not motor_lab_pose_override:
			_anthro_rig.set_station_work_profile(_get_allowed_station_profile_for_rig(is_blocked, bat_wh))
		_animate_walk_limbs(0.0, safe_dt)
		_update_visual_indicators(r, is_blocked, safe_dt)
		return _build_step_summary(r)

	# 1b) Never move or teleport a robot while Motor Lab or Workshop inspect camera is focused on it (even at >10x speed!)
	if motor_lab_pose_override or station_walk_paused:
		velocity = Vector3.ZERO
		last_nav_blocked = false
		last_step_mode = "motor_lab_inspect"
		_animate_walk_limbs(0.0, 0.0 if (sim.clock.paused or speed_scale <= 0.0) else safe_dt)
		_update_visual_indicators(r, false, safe_dt)
		return _build_step_summary(r)

	# 2) High-speed (> 10x) interpolation toward authoritative sim position (never desyncs!)
	if speed_scale > 10.0:
		_shaft_phase = ""
		_shaft_target_level = ""
		_at_autonomous_station = false
		var my_pos := _get_world_pos()
		var safe_auth := _safe_walkable_pos(auth_pos, str(r.get("zone", "")))
		var catchup_speed := maxf(speed_mps * speed_scale * 0.25, 16.0)
		var next_pos := my_pos.move_toward(safe_auth, catchup_speed * maxf(safe_dt, 0.016))
		var moved_dist := next_pos.distance_to(my_pos)
		if moved_dist > 1e-4:
			_face_horizontal(safe_auth - my_pos, safe_dt)
			moving_speed_anim = minf(3.0, moved_dist / maxf(safe_dt, 0.016))
		_set_world_pos(next_pos)
		velocity = Vector3.ZERO
		is_blocked = sim_path_blocked
		last_nav_blocked = is_blocked
		last_step_mode = "high_speed_sync"
		_sync_work_anim_from_state(is_blocked, bat_wh)
		if has_anthro_rig() and not motor_lab_pose_override:
			_anthro_rig.set_station_work_profile(_get_allowed_station_profile_for_rig(is_blocked, bat_wh))
		_animate_walk_limbs(moving_speed_anim, safe_dt)
		_update_visual_indicators(r, is_blocked, safe_dt)
		return _build_step_summary(r)

	# 3) Real-time (1x - 10x) NavigationAgent3D steering & blocked-corridor honesty
	if sim.clock.paused or speed_scale <= 0.0:
		velocity = Vector3.ZERO
		last_nav_blocked = sim_path_blocked
		last_step_mode = "paused"
		_animate_walk_limbs(0.0, 0.0)
		_update_visual_indicators(r, sim_path_blocked, 0.0)
		return _build_step_summary(r)

	if bat_wh <= 1e-6 or state == "battery_depleted":
		_at_autonomous_station = false
		_active_work_anim = "idle"
		if has_anthro_rig() and not motor_lab_pose_override:
			_anthro_rig.set_station_work_profile("none")
		velocity = Vector3.ZERO
		last_nav_blocked = false
		last_step_mode = "depleted"
		_animate_walk_limbs(0.0, safe_dt)
		_update_visual_indicators(r, false, safe_dt)
		return _build_step_summary(r)

	var cur_pos := _get_world_pos()
	var cur_zone := _resolve_zone_for_pos(cur_pos, world_builder)
	var dest_pos := cur_pos
	var dest_zone := cur_zone
	var stop_radius := ARRIVAL_RADIUS_M
	var wants_move := false
	var is_autonomous_nav := false
	var station_look_at := cur_pos
	var station_anim_profile := "idle"

	if task == "follow_player":
		dest_pos = _safe_walkable_pos(player_pos, _resolve_zone_for_pos(player_pos, world_builder))
		dest_zone = _resolve_zone_for_pos(dest_pos, world_builder)
		stop_radius = FOLLOW_STANDOFF_M
		wants_move = true
	elif task != "idle" and not target_zone.is_empty() and RobotFleetSim.ZONE_WAYPOINTS.has(target_zone):
		dest_pos = _safe_walkable_pos(RobotFleetSim.ZONE_WAYPOINTS[target_zone], target_zone)
		dest_zone = target_zone
		stop_radius = ARRIVAL_RADIUS_M
		wants_move = true
	elif task == "idle" and assigned_task != "idle":
		var wp_info := get_station_waypoint(assigned_task, get_robot_slot_index(robot_id))
		dest_zone = str(wp_info.get("zone", "central_atrium"))
		dest_pos = _safe_walkable_pos(wp_info.get("position", cur_pos) as Vector3, dest_zone)
		station_look_at = wp_info.get("look_at", dest_pos) as Vector3
		station_anim_profile = str(wp_info.get("anim_profile", "work_bench"))
		stop_radius = STATION_ARRIVAL_RADIUS_M
		wants_move = true
		is_autonomous_nav = true

	var step_speed := speed_mps * clampf(speed_scale, 1.0, 10.0)

	# Never strand a robot mid-shaft if told idle/stay while in vertical or exit phase
	if not wants_move and (_shaft_phase == "vertical" or _shaft_phase == "exit"):
		return _step_shaft_vertical_or_exit(r, cur_pos, step_speed, safe_dt, world_builder)

	if not wants_move:
		_shaft_phase = ""
		_shaft_target_level = ""
		_at_autonomous_station = false
		_active_work_anim = "recharge_dock" if (state == "charging" or state == "docked") else "idle"
		if _visual_marked_blocked or sim_path_blocked:
			_visual_marked_blocked = false
			sim.robots.set_robot_path_blocked(robot_id, false, "", sim.hazards, now_h)
		velocity = Vector3.ZERO
		last_nav_blocked = false
		last_step_mode = "idle"
		_animate_walk_limbs(0.0, safe_dt)
		_update_visual_indicators(r, false, safe_dt)
		return _build_step_summary(r)

	var cur_level := _pos_level(cur_pos)
	var dest_level := _pos_level(dest_pos)
	var needs_level_change := (cur_level != dest_level)

	# Maintain cross-level shaft transit state machine
	if _shaft_phase == "vertical":
		if dest_level != _shaft_target_level:
			_shaft_target_level = dest_level
		return _step_shaft_vertical_or_exit(r, cur_pos, step_speed, safe_dt, world_builder)
	elif _shaft_phase == "exit":
		return _step_shaft_vertical_or_exit(r, cur_pos, step_speed, safe_dt, world_builder)
	elif needs_level_change:
		_shaft_phase = "approach"
		_shaft_target_level = dest_level
	else:
		_shaft_phase = ""
		_shaft_target_level = ""

	# Check layout corridor graph for the full route
	var layout_blocked := (cur_zone != dest_zone) and sim.layout.check_corridor_blocked(cur_zone, dest_zone)
	var block_reason := ""
	if layout_blocked:
		block_reason = sim.layout.get_blocking_reason(cur_zone, dest_zone)

	# Determine the active same-level NavMesh goal (either shaft approach landing or final destination)
	var nav_goal_pos := dest_pos
	var nav_goal_zone := dest_zone
	var active_stop_radius := stop_radius
	if _shaft_phase == "approach":
		nav_goal_pos = SHAFT_UNDERGROUND_LANDING if cur_level == "underground" else SHAFT_SURFACE_LANDING
		nav_goal_zone = "surface_shaft" if cur_level == "underground" else "surface_yard"
		active_stop_radius = 0.65

	var horiz_dist := Vector2(nav_goal_pos.x - cur_pos.x, nav_goal_pos.z - cur_pos.z).length()

	var nav_query := {"has_nav": false, "blocked": false, "next_pos": nav_goal_pos}
	if not layout_blocked and horiz_dist > active_stop_radius:
		nav_query = _query_navigation_agent(cur_pos, nav_goal_pos)
		if bool(nav_query["blocked"]):
			block_reason = "navigation mesh path unreachable to %s" % nav_goal_zone

	var nav_blocked := bool(nav_query["blocked"])
	var nav_confirmed_clear := bool(nav_query["has_nav"]) and not nav_blocked
	var stale_saved_block := false
	if sim_path_blocked and not layout_blocked and not nav_blocked:
		var prev_reason := str(r.get("path_blocked_reason", "")).to_lower()
		if _visual_marked_blocked or nav_confirmed_clear or horiz_dist <= active_stop_radius:
			stale_saved_block = true
		elif prev_reason.begins_with("corridor blocked") or prev_reason.begins_with("navigation mesh"):
			stale_saved_block = true

	var externally_blocked := sim_path_blocked and not stale_saved_block
	is_blocked = externally_blocked or layout_blocked or nav_blocked

	if is_blocked:
		_at_autonomous_station = false
		_active_work_anim = "idle"
		if has_anthro_rig() and not motor_lab_pose_override:
			_anthro_rig.set_station_work_profile("none")
		velocity = Vector3.ZERO
		last_nav_blocked = true
		last_step_mode = "blocked"
		if layout_blocked or nav_blocked:
			_visual_marked_blocked = true
			var final_reason := block_reason if not block_reason.is_empty() else str(r.get("path_blocked_reason", "path obstructed"))
			sim.robots.set_robot_path_blocked(robot_id, true, final_reason, sim.hazards, now_h)
		_animate_walk_limbs(0.0, safe_dt)
		_update_visual_indicators(r, true, safe_dt)
		return _build_step_summary(r)

	# Path is clear — release any previous visual or stale saved block
	if _visual_marked_blocked or stale_saved_block:
		_visual_marked_blocked = false
		sim.robots.set_robot_path_blocked(robot_id, false, "", sim.hazards, now_h)

	last_nav_blocked = false

	# Transition from shaft approach into vertical transit once at solid shaft landing
	if _shaft_phase == "approach" and horiz_dist <= active_stop_radius + 0.03:
		_at_autonomous_station = false
		_active_work_anim = "walk"
		_shaft_phase = "vertical"
		return _step_shaft_vertical_or_exit(r, cur_pos, step_speed, safe_dt, world_builder)

	# Already within standoff / arrival radius on destination level?
	if _shaft_phase.is_empty() and horiz_dist <= stop_radius + 0.03:
		velocity = Vector3.ZERO
		if task == "follow_player":
			_at_autonomous_station = false
			_active_work_anim = "idle"
			_face_horizontal(dest_pos - cur_pos, safe_dt)
			last_step_mode = "follow_standoff"
		elif is_autonomous_nav:
			_at_autonomous_station = true
			_active_work_anim = station_anim_profile if station_anim_profile != "none" else "idle"
			if has_anthro_rig() and not motor_lab_pose_override:
				var rig_prof := _active_work_anim if AnthroRig.VALID_STATION_PROFILES.has(_active_work_anim) else "none"
				_anthro_rig.set_station_work_profile(rig_prof)
			_face_horizontal(station_look_at - cur_pos, safe_dt)
			sim.robots.sync_robot_pose(robot_id, cur_pos, dest_zone)
			last_step_mode = "station_recharge" if assigned_task == "recharge_dock" else "station_work"
		else:
			_at_autonomous_station = false
			sim.robots.sync_robot_pose(robot_id, cur_pos, dest_zone)
			last_step_mode = "arrived"
		_animate_walk_limbs(0.0, safe_dt)
		_update_visual_indicators(r, false, safe_dt)
		return _build_step_summary(r)

	# Steer smoothly along NavigationAgent3D path (or corridor doorway graph fallback when headless/unbaked)
	_at_autonomous_station = false
	if has_anthro_rig() and not motor_lab_pose_override:
		_anthro_rig.set_station_work_profile("none")
	var steer_target: Vector3 = nav_query["next_pos"] if bool(nav_query["has_nav"]) else _next_corridor_waypoint(cur_pos, cur_zone, nav_goal_pos, nav_goal_zone)
	var to_next := steer_target - cur_pos
	var move_dir := Vector3(to_next.x, 0.0, to_next.z)
	var max_step := step_speed * safe_dt
	var remain_to_goal := maxf(0.0, horiz_dist - (stop_radius - 0.05)) if (task == "follow_player" and _shaft_phase.is_empty()) else horiz_dist
	var step_len := minf(max_step, remain_to_goal)

	if move_dir.length_squared() > 1e-6 and step_len > 1e-6:
		var dir_norm := move_dir.normalized()
		_face_horizontal(dir_norm, safe_dt)
		var next_pos := cur_pos + dir_norm * step_len
		next_pos.y = cur_pos.y
		var prev_vy := velocity.y
		var applied_speed := step_len / maxf(safe_dt, 1e-4)
		velocity = dir_norm * applied_speed
		if is_inside_tree() and Engine.is_in_physics_frame():
			if not is_on_floor():
				velocity.y = maxf(prev_vy - 14.5 * safe_dt, -20.0)
			move_and_slide()
		else:
			_set_world_pos(next_pos)
		moving_speed_anim = step_speed
	else:
		velocity = Vector3.ZERO

	var updated_pos := _get_world_pos()
	var updated_zone := _resolve_zone_for_pos(updated_pos, world_builder)
	sim.robots.sync_robot_pose(robot_id, updated_pos, updated_zone)
	if _shaft_phase == "approach":
		last_step_mode = "shaft_approach"
		_active_work_anim = "walk"
	elif is_autonomous_nav:
		last_step_mode = "station_walk"
		_active_work_anim = "walk"
	else:
		last_step_mode = "follow_player" if task == "follow_player" else "nav_walk"
		_active_work_anim = "walk"

	_animate_walk_limbs(moving_speed_anim, safe_dt)
	_update_visual_indicators(r, false, safe_dt)
	return _build_step_summary(r)


func _step_shaft_vertical_or_exit(
	r: Dictionary,
	cur_pos: Vector3,
	step_speed: float,
	safe_dt: float,
	world_builder: WorldBuilder
) -> Dictionary:
	var target_lvl := _shaft_target_level if not _shaft_target_level.is_empty() else "surface"
	var target_y := _level_floor_y(target_lvl)
	var climb_speed := maxf(step_speed, 2.4)
	var anim_speed := climb_speed

	if _shaft_phase == "vertical":
		var col_delta := Vector2(SHAFT_COLUMN_XZ.x - cur_pos.x, SHAFT_COLUMN_XZ.y - cur_pos.z)
		var col_dist := col_delta.length()
		var y_diff := target_y - cur_pos.y

		if absf(y_diff) <= SHAFT_VERTICAL_TOLERANCE_M:
			var landed_y := 0.05 if target_lvl == "surface" else CampusLayoutModel.UNDERGROUND_FLOOR_Y
			_set_world_pos(Vector3(SHAFT_COLUMN_XZ.x, landed_y, SHAFT_COLUMN_XZ.y))
			velocity = Vector3.ZERO
			_shaft_phase = "exit"
			last_step_mode = "shaft_exit"
		elif col_dist > 0.12:
			# First step cleanly into the center of the clear shaft column with zero gravity
			var horiz_step := minf(step_speed * safe_dt, col_dist)
			var dir2 := col_delta / col_dist
			var dir3 := Vector3(dir2.x, 0.0, dir2.y)
			_face_horizontal(dir3, safe_dt)
			var next_pos := Vector3(cur_pos.x + dir2.x * horiz_step, cur_pos.y, cur_pos.z + dir2.y * horiz_step)
			_move_kinematic_no_gravity(next_pos, dir3 * (horiz_step / maxf(safe_dt, 1e-4)))
			last_step_mode = "shaft_vertical"
		else:
			# Vertical climb/descent strictly to target_y with gravity disabled
			var dy := clampf(y_diff, -climb_speed * safe_dt, climb_speed * safe_dt)
			var next_y := cur_pos.y + dy
			var next_pos := Vector3(SHAFT_COLUMN_XZ.x, next_y, SHAFT_COLUMN_XZ.y)
			var vel_vec := Vector3(
				(SHAFT_COLUMN_XZ.x - cur_pos.x) / maxf(safe_dt, 1e-4),
				dy / maxf(safe_dt, 1e-4),
				(SHAFT_COLUMN_XZ.y - cur_pos.z) / maxf(safe_dt, 1e-4)
			)
			_move_kinematic_no_gravity(next_pos, vel_vec)
			last_step_mode = "shaft_vertical"
			if absf(next_y - target_y) <= SHAFT_VERTICAL_TOLERANCE_M:
				var landed_y := 0.05 if target_lvl == "surface" else CampusLayoutModel.UNDERGROUND_FLOOR_Y
				_set_world_pos(Vector3(SHAFT_COLUMN_XZ.x, landed_y, SHAFT_COLUMN_XZ.y))
				velocity = Vector3.ZERO
				_shaft_phase = "exit"
	elif _shaft_phase == "exit":
		# Step smoothly north onto solid floor outside the hatch hole with gravity disabled
		var exit_pos := SHAFT_SURFACE_EXIT if target_lvl == "surface" else SHAFT_UNDERGROUND_EXIT
		var ex_delta := Vector2(exit_pos.x - cur_pos.x, exit_pos.z - cur_pos.z)
		var ex_dist := ex_delta.length()
		if ex_dist <= 0.20:
			_set_world_pos(exit_pos)
			velocity = Vector3.ZERO
			_shaft_phase = ""
			_shaft_target_level = ""
			last_step_mode = "shaft_exit"
			anim_speed = 0.0
		else:
			var step_len := minf(step_speed * safe_dt, ex_dist)
			var dir2 := ex_delta / ex_dist
			var dir3 := Vector3(dir2.x, 0.0, dir2.y)
			_face_horizontal(dir3, safe_dt)
			var next_pos := Vector3(cur_pos.x + dir2.x * step_len, exit_pos.y, cur_pos.z + dir2.y * step_len)
			_move_kinematic_no_gravity(next_pos, dir3 * (step_len / maxf(safe_dt, 1e-4)))
			last_step_mode = "shaft_exit"
			if Vector2(exit_pos.x - next_pos.x, exit_pos.z - next_pos.z).length() <= 0.20:
				_set_world_pos(exit_pos)
				velocity = Vector3.ZERO
				_shaft_phase = ""
				_shaft_target_level = ""

	var updated_pos := _get_world_pos()
	var updated_zone := _resolve_zone_for_pos(updated_pos, world_builder)
	sim.robots.sync_robot_pose(robot_id, updated_pos, updated_zone)
	last_nav_blocked = false
	_animate_walk_limbs(anim_speed, safe_dt)
	_update_visual_indicators(r, false, safe_dt)
	return _build_step_summary(r)


func _move_kinematic_no_gravity(target_pos: Vector3, vel_vec: Vector3) -> void:
	velocity = vel_vec
	if is_inside_tree() and Engine.is_in_physics_frame():
		move_and_slide()
	else:
		_set_world_pos(target_pos)


func _pos_level(pos: Vector3) -> String:
	return "underground" if pos.y < -3.0 else "surface"


func _level_floor_y(lvl: String) -> float:
	return CampusLayoutModel.UNDERGROUND_FLOOR_Y if lvl == "underground" else CampusLayoutModel.SURFACE_FLOOR_Y


func _safe_walkable_pos(pos: Vector3, zone_id: String = "") -> Vector3:
	# ZONE_WAYPOINTS["surface_yard"] = (0, 0, 8) sits directly over the open 2.4 m x 2.4 m shaft hatch cutout;
	# redirect surface hatch-hole targets to solid Ground_North just outside HatchHouse's open north doorway.
	var over_surface_hatch := (pos.y > -0.5 and pos.y < 1.5 and absf(pos.x) < 1.25 and absf(pos.z - 8.0) < 1.25)
	if zone_id == "surface_yard" and over_surface_hatch:
		return SURFACE_YARD_SAFE_POS
	if over_surface_hatch:
		return SURFACE_YARD_SAFE_POS
	return pos


func _query_navigation_agent(cur_pos: Vector3, dest_pos: Vector3) -> Dictionary:
	if nav_agent == null or not is_inside_tree():
		return {"has_nav": false, "blocked": false, "next_pos": dest_pos}

	var nav_map := nav_agent.get_navigation_map()
	if not nav_map.is_valid():
		return {"has_nav": false, "blocked": false, "next_pos": dest_pos}
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0:
		return {"has_nav": false, "blocked": false, "next_pos": dest_pos}
	if NavigationServer3D.map_get_regions(nav_map).is_empty():
		return {"has_nav": false, "blocked": false, "next_pos": dest_pos}

	var closest_start := NavigationServer3D.map_get_closest_point(nav_map, cur_pos)
	var closest_end := NavigationServer3D.map_get_closest_point(nav_map, dest_pos)
	var start_on_nav := closest_start.distance_to(cur_pos) <= 2.2
	var end_on_nav := closest_end.distance_to(dest_pos) <= 2.2
	if not (start_on_nav and end_on_nav):
		return {"has_nav": false, "blocked": false, "next_pos": dest_pos}

	nav_agent.target_position = closest_end
	var next_pt := nav_agent.get_next_path_position()
	var agent_reachable := nav_agent.is_target_reachable()

	var path := NavigationServer3D.map_get_path(nav_map, closest_start, closest_end, true)
	var path_reaches := (not path.is_empty()) and (path[path.size() - 1].distance_to(closest_end) <= 1.8)

	if (not agent_reachable) or (not path_reaches):
		return {"has_nav": true, "blocked": true, "next_pos": cur_pos}

	# Advance past any start/stitch vertex that is already within 0.25 m horizontally (ignoring Recast Y offset)
	if Vector2(next_pt.x - cur_pos.x, next_pt.z - cur_pos.z).length() < 0.25:
		next_pt = closest_end
		for pt in path:
			if Vector2(pt.x - cur_pos.x, pt.z - cur_pos.z).length() >= 0.25:
				next_pt = pt
				break

	return {"has_nav": true, "blocked": false, "next_pos": next_pt}


func _next_corridor_waypoint(cur_pos: Vector3, cur_zone: String, dest_pos: Vector3, dest_zone: String) -> Vector3:
	if cur_zone.is_empty() or dest_zone.is_empty() or cur_zone == dest_zone:
		return dest_pos
	# Floor-level open shaft bay (y = -8.0) has no walls blocking atrium traffic (e.g. walking south to satellite_desk)
	var bfs_start := cur_zone
	if bfs_start == "surface_shaft" and dest_zone != "surface_shaft" and cur_pos.y < -7.0:
		bfs_start = "central_atrium"
		if bfs_start == dest_zone:
			return dest_pos
	# BFS over same-level CampusLayoutModel.DOORWAYS so corridor walks stay inside doorways even without NavMesh
	var queue: Array[String] = [bfs_start]
	var visited: Dictionary = {bfs_start: true}
	var parent_edge: Dictionary = {}
	var found := false
	while not queue.is_empty():
		var z: String = queue.pop_front()
		if z == dest_zone:
			found = true
			break
		for dw in CampusLayoutModel.DOORWAYS:
			if str(dw.get("level", "")) == "shaft":
				continue
			var za := str(dw.get("a", ""))
			var zb := str(dw.get("b", ""))
			var nxt := ""
			if za == z:
				nxt = zb
			elif zb == z:
				nxt = za
			else:
				continue
			if not visited.has(nxt):
				visited[nxt] = true
				parent_edge[nxt] = {
					"prev": z,
					"pos": dw.get("position", dest_pos) as Vector3,
					"axis": str(dw.get("axis", "")),
					"width_m": float(dw.get("width_m", 3.0)),
				}
				queue.append(nxt)
	if not found:
		return dest_pos

	# Walk back to the first hop leaving bfs_start
	var step_zone := dest_zone
	var first_hop_zone := dest_zone
	var first_door_pos := dest_pos
	var first_door_axis := ""
	var first_door_width := 3.0
	while step_zone != bfs_start and parent_edge.has(step_zone):
		var edge: Dictionary = parent_edge[step_zone]
		var prev_z := str(edge.get("prev", ""))
		if prev_z == bfs_start:
			first_hop_zone = step_zone
			first_door_pos = edge.get("pos", dest_pos) as Vector3
			first_door_axis = str(edge.get("axis", ""))
			first_door_width = float(edge.get("width_m", 3.0))
			break
		step_zone = prev_z

	var next_target := dest_pos if first_hop_zone == dest_zone else (RobotFleetSim.ZONE_WAYPOINTS.get(first_hop_zone, dest_pos) as Vector3)
	var dist_to_door := Vector2(first_door_pos.x - cur_pos.x, first_door_pos.z - cur_pos.z).length()
	if dist_to_door <= 0.35:
		return next_target

	# Keep capsule centers strictly clear of door jambs: switch to next_target once past the doorway plane
	# or within 0.15 m of the doorway plane inside the tightened central jamb-clearance window.
	var cur_center: Vector3 = RobotFleetSim.ZONE_WAYPOINTS.get(bfs_start, cur_pos) as Vector3
	var next_center: Vector3 = RobotFleetSim.ZONE_WAYPOINTS.get(first_hop_zone, dest_pos) as Vector3
	var safe_lat := maxf(0.45, first_door_width * 0.5 - 0.55)
	if first_door_axis == "x":
		var dir_x := signf(next_center.x - cur_center.x)
		if absf(dir_x) < 0.5:
			dir_x = signf(next_center.x - first_door_pos.x)
		var prog_x := (cur_pos.x - first_door_pos.x) * dir_x
		var lat_z := absf(cur_pos.z - first_door_pos.z)
		if prog_x >= 0.05 or (prog_x >= -0.15 and lat_z <= safe_lat):
			return next_target
	elif first_door_axis == "z":
		var dir_z := signf(next_center.z - cur_center.z)
		if absf(dir_z) < 0.5:
			dir_z = signf(next_center.z - first_door_pos.z)
		var prog_z := (cur_pos.z - first_door_pos.z) * dir_z
		var lat_x := absf(cur_pos.x - first_door_pos.x)
		if prog_z >= 0.05 or (prog_z >= -0.15 and lat_x <= safe_lat):
			return next_target

	return first_door_pos


func _maybe_sync_parts(installed_parts: Dictionary) -> void:
	var changed := false
	for slot in RobotFleetSim.PART_SLOTS:
		var wanted := str(installed_parts.get(slot, ""))
		if not wanted.is_empty() and str(current_visual_parts.get(slot, "")) != wanted:
			changed = true
			break
	if changed:
		sync_installed_parts(installed_parts)


func _update_visual_indicators(r: Dictionary, is_blocked: bool, _dt: float) -> void:
	var bat_wh := float(r.get("battery_wh", 0.0))
	var max_bat := maxf(100.0, float(r.get("max_battery_wh", 1800.0)))
	var bat_pct := clampf((bat_wh / max_bat) * 100.0, 0.0, 100.0)
	var motor_temp_c := float(r.get("motor_temp_c", 28.0))
	var task := str(r.get("current_task", "idle"))
	var state := str(r.get("state", "idle"))
	var zone := str(r.get("zone", "central_atrium"))

	set_meta("interactable_zone", zone)

	# Thermal glow when motor_temp_c > 65 C
	thermal_glow_active = (motor_temp_c > THERMAL_GLOW_THRESHOLD_C)
	var heat_frac := clampf((motor_temp_c - THERMAL_GLOW_THRESHOLD_C) / 30.0, 0.0, 1.0)
	var heat_col := Color(1.0, lerpf(0.55, 0.18, heat_frac), 0.08)
	var heat_energy := lerpf(0.45, 2.1, heat_frac) if thermal_glow_active else 0.0
	for mi in [_chassis_mesh, _left_arm_mesh, _right_arm_mesh]:
		if mi != null and mi.material_override is StandardMaterial3D:
			var sm := mi.material_override as StandardMaterial3D
			sm.emission_enabled = thermal_glow_active
			if thermal_glow_active:
				sm.emission = heat_col
				sm.emission_energy_multiplier = heat_energy
			else:
				sm.emission_energy_multiplier = 0.0

	# Status LED color & pulse
	if status_led_material != null:
		var led_col := Color(0.32, 0.76, 0.72)
		var led_energy := 0.85
		if state == "battery_depleted" or bat_wh <= 1e-6 or motor_temp_c >= RobotFleetSim.OVERHEAT_RED_C:
			var p_red := 0.5 + 0.5 * sin(_pulse_time * 9.0)
			led_col = Color(1.0, 0.16, 0.14)
			led_energy = lerpf(1.6, 3.6, p_red)
		elif is_blocked or state == "path_blocked" or motor_temp_c >= RobotFleetSim.OVERHEAT_AMBER_C or bat_pct < 20.0:
			var p_amb := 0.5 + 0.5 * sin(_pulse_time * 5.0)
			led_col = Color(1.0, 0.68, 0.12)
			led_energy = lerpf(1.4, 2.8, p_amb)
		elif state == "charging":
			led_col = Color(0.24, 0.78, 1.0)
			led_energy = 1.6
		elif state == "following" or task == "follow_player":
			led_col = Color(0.24, 0.96, 0.82)
			led_energy = 1.5
		elif state == "working" or state == "moving":
			led_col = Color(0.22, 0.92, 0.48)
			led_energy = 1.35

		status_led_material.albedo_color = led_col
		status_led_material.emission_enabled = true
		status_led_material.emission = led_col
		status_led_material.emission_energy_multiplier = led_energy

		if _tier1_visor_material != null:
			_tier1_visor_material.emission_enabled = true
			if thermal_glow_active:
				_tier1_visor_material.albedo_color = heat_col
				_tier1_visor_material.emission = heat_col
				_tier1_visor_material.emission_energy_multiplier = maxf(1.35, heat_energy)
			else:
				var visor_col := led_col.lerp(Color(0.22, 0.92, 1.0), 0.35)
				_tier1_visor_material.albedo_color = visor_col
				_tier1_visor_material.emission = visor_col
				_tier1_visor_material.emission_energy_multiplier = maxf(1.2, led_energy)

		if has_anthro_rig():
			var skull_mat := _anthro_rig.get_skull_sensor_material()
			if skull_mat != null:
				if thermal_glow_active:
					skull_mat.emission_enabled = true
					skull_mat.albedo_color = heat_col
					skull_mat.emission = heat_col
					skull_mat.emission_energy_multiplier = maxf(1.35, heat_energy)
				elif _anthro_rig.is_bioprinted_iris_active():
					_anthro_rig.apply_iris_pigment_visual()
				else:
					var eye_col := led_col.lerp(Color(0.22, 0.92, 1.0), 0.35)
					skull_mat.albedo_color = eye_col
					skull_mat.roughness = 0.18
					skull_mat.metallic = 0.08
					skull_mat.emission_enabled = true
					skull_mat.emission = eye_col
					skull_mat.emission_energy_multiplier = maxf(1.2, led_energy)

	# Overhead status badge
	_update_status_badge(r, is_blocked)


func _update_status_badge(r: Dictionary, is_blocked: bool) -> void:
	if status_label == null:
		return
	var fallback_r: Dictionary = sim.robots.get_robot(robot_id) if (sim != null and not robot_id.is_empty()) else {}
	var bat_wh := float(r.get("battery_wh", fallback_r.get("battery_wh", 1800.0)))
	var max_bat := maxf(100.0, float(r.get("max_battery_wh", fallback_r.get("max_battery_wh", 1800.0))))
	var bat_pct := clampf((bat_wh / max_bat) * 100.0, 0.0, 100.0)
	var motor_temp_c := float(r.get("motor_temp_c", fallback_r.get("motor_temp_c", 28.0)))
	var task := str(r.get("current_task", _last_sim_task))
	var a_task := str(r.get("assigned_task", assigned_task))
	var state := str(r.get("state", _last_sim_state))
	var throttled := bool(r.get("thermal_throttle", thermal_throttle)) or (motor_temp_c >= RobotFleetSim.OVERHEAT_AMBER_C)
	var is_hot := (motor_temp_c > THERMAL_GLOW_THRESHOLD_C)

	var disp_task := task.replace("_", " ").capitalize() if task != "idle" else get_task_badge_label(a_task)
	var suffix := ""
	if is_blocked or state == "path_blocked":
		suffix = " [BLOCKED]"
	elif state == "battery_depleted":
		suffix = " [DEPLETED]"
	elif throttled:
		suffix = " [THROTTLED]"
	elif is_hot:
		suffix = " [HOT %.0fC]" % motor_temp_c
	var pct_int := int(round(bat_pct))
	var tp := clampf(float(r.get("task_progress", task_progress)), 0.0, 1.0)
	var next_text := ""
	if task == "idle" and a_task != "idle" and a_task != "recharge_dock" and tp > 0.005:
		next_text = "%s\n%s (%d%%) | Bat %d%%%s" % [display_name, disp_task, int(round(tp * 100.0)), pct_int, suffix]
	else:
		next_text = "%s\n%s | Bat %d%%%s" % [display_name, disp_task, pct_int, suffix]
	if status_label.text != next_text:
		status_label.text = next_text


func _animate_walk_limbs(speed: float, dt: float) -> void:
	if has_anthro_rig() and not motor_lab_pose_override:
		var run_anthro_step := true
		var step_dt := dt
		if is_inside_tree() and Engine.is_in_physics_frame() and dt > 0.0:
			_anthro_deferred_dt = minf(_anthro_deferred_dt + dt, 0.35)
			var cur_frame := Engine.get_process_frames()
			if cur_frame == _last_anthro_process_frame:
				run_anthro_step = false
			elif _last_player_dist_m > 14.0 and _anthro_deferred_dt < 0.25:
				run_anthro_step = false
			else:
				_last_anthro_process_frame = cur_frame
				step_dt = _anthro_deferred_dt
				_anthro_deferred_dt = 0.0
		if run_anthro_step:
			if last_step_mode == "paused":
				_update_anthro_sternum_led()
			else:
				var anim_state := _last_sim_state
				var anim_working := (_last_sim_state == "working")
				var anim_task := _last_sim_task
				if last_step_mode == "depleted" or _last_sim_state == "battery_depleted":
					anim_state = "battery_depleted"
					anim_working = false
					anim_task = ""
				elif last_step_mode == "blocked" or last_nav_blocked or _last_sim_state == "path_blocked":
					anim_state = "path_blocked"
					anim_working = false
					anim_task = ""
				elif _last_sim_task == "idle" and assigned_task != "idle":
					if speed > 0.08:
						anim_state = "moving"
						anim_working = false
						anim_task = assigned_task
					elif _at_autonomous_station:
						if _active_work_anim == "recharge_dock":
							anim_state = "charging"
							anim_working = false
							anim_task = "recharge_dock"
						else:
							anim_state = "working"
							anim_working = true
							anim_task = _active_work_anim
				_anthro_rig.step_kinematic(
					step_dt,
					anim_state,
					speed,
					anim_working,
					anim_task
				)
				_update_anthro_sternum_led()

	if _left_leg_pivot == null or _right_leg_pivot == null:
		return
	var alpha := clampf(dt * 10.0, 0.0, 1.0)
	if speed > 0.15:
		_walk_phase += dt * clampf(speed, 0.5, 4.0) * 4.5
		var swing := sin(_walk_phase) * 0.42
		_left_leg_pivot.rotation.x = swing
		_right_leg_pivot.rotation.x = -swing
		if _left_shoulder_pivot != null and _right_shoulder_pivot != null:
			_left_shoulder_pivot.rotation.x = -swing * 0.7
			_right_shoulder_pivot.rotation.x = swing * 0.7
		if _tier1_pivot != null and has_legacy_shell_visual():
			_tier1_pivot.position.y = lerpf(_tier1_pivot.position.y, absf(sin(_walk_phase)) * 0.036, alpha)
			_tier1_pivot.rotation.x = lerpf(_tier1_pivot.rotation.x, -clampf(speed * 0.025, 0.02, 0.08), alpha)
			_tier1_pivot.rotation.z = lerpf(_tier1_pivot.rotation.z, sin(_walk_phase) * 0.026, alpha)
	else:
		_left_leg_pivot.rotation.x = lerpf(_left_leg_pivot.rotation.x, 0.0, alpha)
		_right_leg_pivot.rotation.x = lerpf(_right_leg_pivot.rotation.x, 0.0, alpha)
		if _left_shoulder_pivot != null and _right_shoulder_pivot != null:
			_left_shoulder_pivot.rotation.x = lerpf(_left_shoulder_pivot.rotation.x, 0.0, alpha)
			_right_shoulder_pivot.rotation.x = lerpf(_right_shoulder_pivot.rotation.x, 0.0, alpha)
		if _tier1_pivot != null:
			_tier1_pivot.position.y = lerpf(_tier1_pivot.position.y, 0.0, alpha)
			_tier1_pivot.rotation.x = lerpf(_tier1_pivot.rotation.x, 0.0, alpha)
			_tier1_pivot.rotation.z = lerpf(_tier1_pivot.rotation.z, 0.0, alpha)


func _face_horizontal(dir: Vector3, dt: float) -> void:
	var h := Vector3(dir.x, 0.0, dir.z)
	if h.length_squared() <= 1e-6:
		return
	var target_yaw := atan2(-h.x, -h.z)
	if dt <= 0.0:
		rotation.y = target_yaw
	else:
		rotation.y = lerp_angle(rotation.y, target_yaw, clampf(dt * 10.0, 0.0, 1.0))


func _resolve_zone_for_pos(pos: Vector3, _world_builder: WorldBuilder) -> String:
	# Surface level (y >= -2.0): exact surface sub-zone bounds, defaulting to open surface_yard
	if pos.y >= -2.0:
		if pos.x <= -12.5 and pos.z >= -14.5 and pos.z <= -5.5:
			return "animal_pen"
		if pos.x >= 12.5 and pos.z >= -19.5 and pos.z <= -4.5:
			return "sports_court"
		if pos.x >= 10.0 and pos.z >= 7.0 and pos.z <= 15.0:
			return "gym_rack"
		if pos.x <= -10.0 and pos.z >= 7.5 and pos.z <= 16.5:
			return "drone_pad"
		if pos.z >= 26.5:
			return "gig_gate"
		return "surface_yard"

	# Underground vertical shaft bay strictly restricted to the actual 2.4 m x 2.4 m shaft opening around (0, -8, 8)
	if absf(pos.x) <= 1.25 and pos.z >= 6.75 and pos.z <= 9.25:
		return "surface_shaft"

	# Exact bounds from WorldBuilder.ZONE_BOUNDS_UNDERGROUND (non-atrium rooms first so doorway boundaries resolve cleanly)
	for zid in ["grow_room", "robot_workshop", "drone_lab", "bio_wing", "kitchen", "satellite_desk", "utility_core"]:
		var b: Dictionary = WorldBuilder.ZONE_BOUNDS_UNDERGROUND[zid]
		var bmin: Vector2 = b["min"]
		var bmax: Vector2 = b["max"]
		if pos.x >= bmin.x and pos.x <= bmax.x and pos.z >= bmin.y and pos.z <= bmax.y:
			if zid == "bio_wing":
				if pos.x <= -2.0:
					return "bioprinting_lab"
				if pos.x >= 2.0:
					return "regen_lab"
				return "bio_wing"
			return zid

	# Central Atrium main bounds plus SW/SE vestibules connecting to kitchen & utility_core
	var ab: Dictionary = WorldBuilder.ZONE_BOUNDS_UNDERGROUND["central_atrium"]
	var amin: Vector2 = ab["min"]
	var amax: Vector2 = ab["max"]
	if pos.x >= amin.x and pos.x <= amax.x and pos.z >= amin.y and pos.z <= amax.y:
		return "central_atrium"
	if pos.z >= 9.5 and pos.z <= 11.2 and ((pos.x >= -9.0 and pos.x <= -7.2) or (pos.x >= 7.2 and pos.x <= 9.0)):
		return "central_atrium"

	# Nearest underground room AABB fallback (never Voronoi centroid, so surface_shaft cannot steal atrium corridors)
	var best_zone := "central_atrium"
	var best_d2 := INF
	for zid_var in WorldBuilder.ZONE_BOUNDS_UNDERGROUND.keys():
		var zid := str(zid_var)
		var b: Dictionary = WorldBuilder.ZONE_BOUNDS_UNDERGROUND[zid]
		var bmin: Vector2 = b["min"]
		var bmax: Vector2 = b["max"]
		var cx := clampf(pos.x, bmin.x, bmax.x)
		var cz := clampf(pos.z, bmin.y, bmax.y)
		var d2 := (pos.x - cx) * (pos.x - cx) + (pos.z - cz) * (pos.z - cz)
		if d2 < best_d2:
			best_d2 = d2
			best_zone = zid
	if best_zone == "bio_wing":
		if pos.x <= -2.0:
			return "bioprinting_lab"
		if pos.x >= 2.0:
			return "regen_lab"
	return best_zone


func _build_step_summary(r: Dictionary) -> Dictionary:
	var bat_wh := float(r.get("battery_wh", 0.0))
	var max_bat := maxf(100.0, float(r.get("max_battery_wh", 1800.0)))
	return {
		"ok": true,
		"robot_id": robot_id,
		"mode": last_step_mode,
		"position": _get_world_pos(),
		"zone": str(r.get("zone", "")),
		"path_blocked": last_nav_blocked,
		"thermal_glow": thermal_glow_active,
		"led_color": status_led_material.emission if status_led_material != null else Color.WHITE,
		"battery_pct": clampf((bat_wh / max_bat) * 100.0, 0.0, 100.0),
	}


func _get_world_pos() -> Vector3:
	if is_inside_tree():
		return global_position
	return position


func _set_world_pos(world_pos: Vector3) -> void:
	if is_inside_tree():
		global_position = world_pos
	else:
		position = world_pos
