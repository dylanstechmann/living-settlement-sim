class_name AnthroRig
extends Node3D

const RIG_MANIFEST_PATH := "res://data/anthro/rig-manifest.json"
const MOTION_CLIPS_PATH := "res://data/anthro/motion-clips.json"
const ENDOSKELETON_GLB_PATH := "res://assets/anthro/anthro01_endoskeleton.glb"

const VALID_VIEW_MODES: Array[String] = ["all", "bones", "muscles", "tendons"]
const VALID_QUALITY_TIERS: Array[String] = ["low", "medium", "high"]
const VALID_COVERING_LAYERS: Array[String] = [
	"none",
	"printed_polymer",
	"printed_metal",
	"bioprinted_skin",
]
const DEFAULT_COVERING_OPACITY := 0.65
const DEFAULT_VASCULAR_PERFUSION_PCT := 88.0
const DEFAULT_HAIR_FOLLICLE_DENSITY := 115.0
const HAIR_VISIBLE_THRESHOLD_PER_CM2 := 5.0
const MUSCLE_UPDATE_INTERVAL_S := 1.0 / 30.0
const LOW_TIER_MUSCLE_COUNT := 64
const DEFAULT_WALK_STRIDE_M := 1.2
const VALID_STATION_PROFILES: Array[String] = [
	"none",
	"work_bench",
	"tend_crops",
	"inspect",
	"recharge_dock",
]
const IRIS_PIGMENT_PALETTE := {
	"cyan_sensor": {
		"albedo": Color(0.1725, 0.9098, 1.0, 1.0),
		"emission": Color(0.1725, 0.9098, 1.0, 1.0),
		"emission_energy": 1.6,
		"roughness": 0.18,
		"metallic": 0.08,
	},
	"amber_hazel": {
		"albedo": Color(0.71, 0.49, 0.18, 1.0),
		"emission": Color(0.48, 0.31, 0.09, 1.0),
		"emission_energy": 0.14,
		"roughness": 0.08,
		"metallic": 0.04,
	},
	"emerald_green": {
		"albedo": Color(0.18, 0.56, 0.34, 1.0),
		"emission": Color(0.10, 0.36, 0.22, 1.0),
		"emission_energy": 0.14,
		"roughness": 0.08,
		"metallic": 0.04,
	},
	"sapphire_blue": {
		"albedo": Color(0.17, 0.43, 0.76, 1.0),
		"emission": Color(0.09, 0.27, 0.50, 1.0),
		"emission_energy": 0.14,
		"roughness": 0.08,
		"metallic": 0.04,
	},
	"warm_brown": {
		"albedo": Color(0.37, 0.21, 0.11, 1.0),
		"emission": Color(0.23, 0.13, 0.06, 1.0),
		"emission_energy": 0.10,
		"roughness": 0.08,
		"metallic": 0.04,
	},
}
const HAIR_PIGMENT_PALETTE := {
	"obsidian_black": Color(0.106, 0.098, 0.106, 1.0),
	"chestnut_brown": Color(0.290, 0.176, 0.114, 1.0),
	"auburn_copper": Color(0.549, 0.243, 0.122, 1.0),
	"golden_blonde": Color(0.800, 0.643, 0.353, 1.0),
	"silver_platinum": Color(0.812, 0.835, 0.863, 1.0),
}
const STATION_MOD_JOINTS: Array[String] = [
	"flex_extension",
	"axial_rotation",
	"lat_bending",
	"elv_angle_r",
	"shoulder_elv_r",
	"shoulder_rot_r",
	"elbow_flexion_r",
	"pro_sup_r",
	"flexion_r",
	"elv_angle_l",
	"shoulder_elv_l",
	"shoulder_rot_l",
	"elbow_flexion_l",
	"pro_sup_l",
	"flexion_l",
	"mp_flexion_r",
	"mcp2_flexion_r",
	"pm2_flexion_r",
	"mcp3_flexion_r",
	"pm3_flexion_r",
	"mcp4_flexion_r",
	"pm4_flexion",
	"mcp5_flexion_r",
	"pm5_flexion_r",
	"mp_flexion_l",
	"mcp2_flexion_l",
	"pm2_flexion_l",
	"mcp3_flexion_l",
	"pm3_flexion_l",
	"mcp4_flexion_l",
	"pm4_flexion_l",
	"mcp5_flexion_l",
	"pm5_flexion_l",
]

# Anatomical root centering in MuJoCo standing space (x=-0.025, y=0.1292)
const STANDING_CENTER_X_M := -0.025
const STANDING_CENTER_Y_M := 0.1292
# Body-local GLB sternum anchor on `torso` (MuJoCo x=0.118 anterior, y=0.315 superior, z=0)
const STERNUM_TORSO_GLB_POS := Vector3(0.118, 0.0, -0.315)

const JTYPE_FREE := 0
const JTYPE_BALL := 1
const JTYPE_SLIDE := 2
const JTYPE_HINGE := 3

# Shared static caches across all AnthroRig instances
static var _static_ready: bool = false
static var _rig_manifest: Dictionary = {}
static var _motion_clips: Dictionary = {}
static var _endo_scene: PackedScene = null
static var _unit_cyl_mesh: ArrayMesh = null
static var _bearing_cap_mesh: ArrayMesh = null
static var _cover_sphere_mesh: SphereMesh = null
static var _cover_limb_mesh: CylinderMesh = null
static var _cover_cyl_mesh: CylinderMesh = null
static var _cover_box_mesh: BoxMesh = null
static var _cover_tube_mesh: CylinderMesh = null

static var _nq: int = 129
static var _body_count: int = 0
static var _body_names: Array[String] = []
static var _body_id_by_name: Dictionary = {}
static var _body_parent_ids: PackedInt32Array = PackedInt32Array()
static var _body_pos: Array[Vector3] = []
static var _body_quat: Array[Quaternion] = []
static var _body_joints: Array = []
static var _joint_by_name: Dictionary = {}
static var _couplings: Array[Dictionary] = []
static var _site_body_ids: PackedInt32Array = PackedInt32Array()
static var _site_local_pos: Array[Vector3] = []
static var _site_id_by_name: Dictionary = {}
static var _muscles: Array[Dictionary] = []
static var _top64_muscle_indices: PackedInt32Array = PackedInt32Array()
static var _ligament_tendons: Array[Dictionary] = []
static var _joint_cap_defs: Array[Dictionary] = []
static var _standing_qpos: PackedFloat64Array = PackedFloat64Array()
static var _standing_min_foot_z_m: float = 0.00937
static var _station_joint_adrs: PackedInt32Array = PackedInt32Array()
static var _station_joint_mins: PackedFloat32Array = PackedFloat32Array()
static var _station_joint_maxs: PackedFloat32Array = PackedFloat32Array()

# Per-instance state
var active_quality_tier: String = "medium"
var active_view_mode: String = "all"
var active_bone_lod: int = 1
var installed_parts: Dictionary = {}

var _is_built: bool = false
var _axis_root: Node3D = null
var _body_container: Node3D = null
var _body_nodes: Array[Node3D] = []
var _lod_meshes_by_tier: Array = [[], [], []]
var _muscle_mm_instance: MultiMeshInstance3D = null
var _muscle_mm: MultiMesh = null
var _muscle_mat: StandardMaterial3D = null
var _joint_caps_mm_instance: MultiMeshInstance3D = null
var _joint_caps_mm: MultiMesh = null
var _joint_caps_mat: StandardMaterial3D = null
var _use_web_batch_mesh: bool = false
var _muscle_batch_instance: MeshInstance3D = null
var _muscle_batch_mesh: ArrayMesh = null
var _joint_caps_batch_instance: MeshInstance3D = null
var _joint_caps_batch_mesh: ArrayMesh = null

var _mat_titanium: StandardMaterial3D = null
var _mat_carbon: StandardMaterial3D = null
var _mat_skull_sensor: StandardMaterial3D = null

var _battery_core_mesh: MeshInstance3D = null
var _lidar_crown_mesh: MeshInstance3D = null
var _tool_pod_mesh: MeshInstance3D = null

# Conformal anatomical covering layer state (lazily instantiated on first non-"none" covering)
var _active_covering_id: String = "none"
var _covering_opacity: float = DEFAULT_COVERING_OPACITY
var _covering_skin_metrics: Dictionary = {}
var _covering_built: bool = false
var _cover_mat_primary: StandardMaterial3D = null
var _cover_mat_accent: StandardMaterial3D = null
var _cover_mat_visor: StandardMaterial3D = null
var _cover_mat_artery: StandardMaterial3D = null
var _cover_mat_vein: StandardMaterial3D = null
var _cover_mat_hair: StandardMaterial3D = null
var _cover_shell_meshes: Array[MeshInstance3D] = []
var _cover_accent_meshes: Array[MeshInstance3D] = []
var _cover_vascular_artery_meshes: Array[MeshInstance3D] = []
var _cover_vascular_vein_meshes: Array[MeshInstance3D] = []
var _cover_hair_root: Node3D = null
var _cover_hair_meshes: Array[MeshInstance3D] = []
var _cover_hair_tier_mid: Array[MeshInstance3D] = []
var _cover_hair_tier_full: Array[MeshInstance3D] = []
var _iris_pigment: String = RobotFleetSim.DEFAULT_IRIS_PIGMENT
var _hair_pigment: String = RobotFleetSim.DEFAULT_HAIR_PIGMENT

var _current_qpos: PackedFloat64Array = PackedFloat64Array()
var _last_body_xpos: Array[Vector3] = []
var _last_body_xquat: Array[Quaternion] = []
var _site_world_cache_m: Array[Vector3] = []
var _muscle_activations: PackedFloat32Array = PackedFloat32Array()
var _prev_muscle_lengths: PackedFloat32Array = PackedFloat32Array()
var _has_prev_lengths: bool = false
var _external_activations: PackedFloat32Array = PackedFloat32Array()
var _use_external_activations: bool = false
var _exact_wrap_points_by_tendon: Dictionary = {}

var _mm_buffer: PackedFloat32Array = PackedFloat32Array()
var _caps_buffer: PackedFloat32Array = PackedFloat32Array()
var _muscle_update_accum: float = 0.0
var _muscle_dirty: bool = true
var _sites_dirty: bool = true
var _pending_activation_dt: float = 0.0
var _muscle_refresh_count: int = 0
var _last_active_muscle_count: int = 0
var _last_muscle_instance_count: int = 0
var _last_belly_instance_count: int = 0
var _last_tendon_instance_count: int = 0
var _last_joint_cap_count: int = 0
var _ground_offset_y: float = -0.00937

# Motion clip blending state
var _idle_phase: float = 0.0
var _walk_phase: float = 0.0
var _work_phase: float = 0.0
var _w_idle: float = 1.0
var _w_walk: float = 0.0
var _w_work: float = 0.0
var _active_hand_posture: String = "open"
var _hand_blend_weights: Dictionary = {
	"open": 1.0,
	"power_grasp": 0.0,
	"pinch": 0.0,
	"point": 0.0,
}
var _active_station_profile: String = "none"
var _manual_station_profile: String = "none"
var _station_profile_phase: float = 0.0
var _station_profile_blend: float = 0.0

# Modular part modifiers
var _arm_radius_scale: float = 1.0
var _arm_tint: Color = Color.WHITE
var _arm_tint_blend: float = 0.0
var _gripper_tint: Color = Color.WHITE
var _gripper_tint_blend: float = 0.0


static func normalize_view_mode(mode: String) -> String:
	var clean := mode.strip_edges().to_lower()
	if VALID_VIEW_MODES.has(clean):
		return clean
	return "all"


static func normalize_quality_tier(tier: String) -> String:
	var clean := tier.strip_edges().to_lower()
	if clean == "med":
		clean = "medium"
	if VALID_QUALITY_TIERS.has(clean):
		return clean
	return "medium"


static func mujoco_pos_to_glb(p: Vector3) -> Vector3:
	return Vector3(p.x, p.z, -p.y)


static func mujoco_quat_to_glb(q: Quaternion) -> Quaternion:
	return Quaternion(q.x, q.z, -q.y, q.w)


static func ensure_static_data_loaded() -> bool:
	if _static_ready:
		return true

	if not FileAccess.file_exists(RIG_MANIFEST_PATH):
		push_error("AnthroRig: missing rig-manifest.json at %s" % RIG_MANIFEST_PATH)
		return false
	var rig_raw := FileAccess.get_file_as_string(RIG_MANIFEST_PATH)
	var rig_parsed: Variant = JSON.parse_string(rig_raw)
	if not (rig_parsed is Dictionary):
		push_error("AnthroRig: failed to parse rig-manifest.json")
		return false
	_rig_manifest = rig_parsed as Dictionary

	if FileAccess.file_exists(MOTION_CLIPS_PATH):
		var clips_raw := FileAccess.get_file_as_string(MOTION_CLIPS_PATH)
		var clips_parsed: Variant = JSON.parse_string(clips_raw)
		if clips_parsed is Dictionary:
			_motion_clips = clips_parsed as Dictionary

	if ResourceLoader.exists(ENDOSKELETON_GLB_PATH) or FileAccess.file_exists(ENDOSKELETON_GLB_PATH):
		var loaded := ResourceLoader.load(ENDOSKELETON_GLB_PATH)
		if loaded is PackedScene:
			_endo_scene = loaded as PackedScene

	_unit_cyl_mesh = _build_unit_cylinder_mesh(5, false)
	_bearing_cap_mesh = _build_unit_cylinder_mesh(6, true)
	_ensure_covering_primitive_meshes()

	_parse_rig_manifest_tables()
	_static_ready = true
	_standing_qpos = apply_couplings(_standing_qpos)
	return true


static func _build_unit_cylinder_mesh(sides: int, include_caps: bool = true) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var white := Color(1.0, 1.0, 1.0, 1.0)
	var half_h := 0.5
	var step := TAU / float(sides)

	# Smooth side wall quads (Godot 4 CW front-face winding)
	for i in range(sides):
		var u0 := float(i) / float(sides)
		var u1 := float(i + 1) / float(sides)
		var a0 := step * float(i)
		var a1 := step * float((i + 1) % sides)
		var n0 := Vector3(cos(a0), 0.0, sin(a0))
		var n1 := Vector3(cos(a1), 0.0, sin(a1))
		var b0 := Vector3(n0.x, -half_h, n0.z)
		var b1 := Vector3(n1.x, -half_h, n1.z)
		var t0 := Vector3(n0.x, half_h, n0.z)
		var t1 := Vector3(n1.x, half_h, n1.z)

		st.set_color(white)
		st.set_uv(Vector2(u0, 0.0))
		st.set_normal(n0)
		st.add_vertex(b0)
		st.set_color(white)
		st.set_uv(Vector2(u1, 1.0))
		st.set_normal(n1)
		st.add_vertex(t1)
		st.set_color(white)
		st.set_uv(Vector2(u0, 1.0))
		st.set_normal(n0)
		st.add_vertex(t0)

		st.set_color(white)
		st.set_uv(Vector2(u0, 0.0))
		st.set_normal(n0)
		st.add_vertex(b0)
		st.set_color(white)
		st.set_uv(Vector2(u1, 0.0))
		st.set_normal(n1)
		st.add_vertex(b1)
		st.set_color(white)
		st.set_uv(Vector2(u1, 1.0))
		st.set_normal(n1)
		st.add_vertex(t1)

	# Top and bottom flat caps (Godot 4 CW front-face winding)
	if include_caps:
		var top_center := Vector3(0.0, half_h, 0.0)
		var bot_center := Vector3(0.0, -half_h, 0.0)
		for i in range(sides):
			var a0 := step * float(i)
			var a1 := step * float((i + 1) % sides)
			var t0 := Vector3(cos(a0), half_h, sin(a0))
			var t1 := Vector3(cos(a1), half_h, sin(a1))
			var b0 := Vector3(cos(a0), -half_h, sin(a0))
			var b1 := Vector3(cos(a1), -half_h, sin(a1))

			st.set_color(white)
			st.set_uv(Vector2(0.5, 0.5))
			st.set_normal(Vector3.UP)
			st.add_vertex(top_center)
			st.set_color(white)
			st.set_uv(Vector2(0.5 + 0.5 * cos(a0), 0.5 + 0.5 * sin(a0)))
			st.set_normal(Vector3.UP)
			st.add_vertex(t0)
			st.set_color(white)
			st.set_uv(Vector2(0.5 + 0.5 * cos(a1), 0.5 + 0.5 * sin(a1)))
			st.set_normal(Vector3.UP)
			st.add_vertex(t1)

			st.set_color(white)
			st.set_uv(Vector2(0.5, 0.5))
			st.set_normal(Vector3.DOWN)
			st.add_vertex(bot_center)
			st.set_color(white)
			st.set_uv(Vector2(0.5 + 0.5 * cos(a1), 0.5 + 0.5 * sin(a1)))
			st.set_normal(Vector3.DOWN)
			st.add_vertex(b1)
			st.set_color(white)
			st.set_uv(Vector2(0.5 + 0.5 * cos(a0), 0.5 + 0.5 * sin(a0)))
			st.set_normal(Vector3.DOWN)
			st.add_vertex(b0)

	# Index the mesh so WebGL 2 MultiMesh uses drawElementsInstanced (deduplicating vertices
	# and avoiding ANGLE/SwiftShader drawArraysInstanced + stride-64 instance-color corruption).
	st.index()
	return st.commit()


static func _parse_rig_manifest_tables() -> void:
	var summary: Dictionary = _rig_manifest.get("model_summary", {})
	_nq = int(summary.get("nq", 129))
	_standing_min_foot_z_m = float(_motion_clips.get("standing_min_foot_z_m", 0.00937))

	var bodies_arr: Array = _rig_manifest.get("bodies", [])
	_body_count = bodies_arr.size()
	_body_names.clear()
	_body_id_by_name.clear()
	_body_parent_ids.resize(_body_count)
	_body_pos.resize(_body_count)
	_body_quat.resize(_body_count)
	_body_joints.resize(_body_count)

	for i in range(_body_count):
		var b: Dictionary = bodies_arr[i]
		var bid := int(b.get("id", i))
		var bname := str(b.get("name", ""))
		_body_names.append(bname)
		_body_id_by_name[bname] = bid
		_body_parent_ids[bid] = int(b.get("parent_id", -1))
		var bp: Array = b.get("pos", [0.0, 0.0, 0.0])
		_body_pos[bid] = Vector3(float(bp[0]), float(bp[1]), float(bp[2]))
		var bq: Array = b.get("quat", [1.0, 0.0, 0.0, 0.0])
		_body_quat[bid] = Quaternion(float(bq[1]), float(bq[2]), float(bq[3]), float(bq[0])).normalized()
		_body_joints[bid] = []

	_joint_by_name.clear()
	var joints_arr: Array = _rig_manifest.get("joints", [])
	for j_var in joints_arr:
		var j: Dictionary = j_var
		var jname := str(j.get("name", ""))
		var jtype_str := str(j.get("type", "hinge"))
		var jtype_code := JTYPE_HINGE
		if jtype_str == "free":
			jtype_code = JTYPE_FREE
		elif jtype_str == "ball":
			jtype_code = JTYPE_BALL
		elif jtype_str == "slide":
			jtype_code = JTYPE_SLIDE
		var jp: Array = j.get("pos", [0.0, 0.0, 0.0])
		var ja: Array = j.get("axis", [0.0, 0.0, 1.0])
		var ref_val: Variant = j.get("ref", 0.0)
		var rec := {
			"id": int(j.get("id", 0)),
			"name": jname,
			"type": jtype_str,
			"type_code": jtype_code,
			"body_id": int(j.get("body_id", 0)),
			"body": str(j.get("body", "")),
			"qposadr": int(j.get("qposadr", 0)),
			"ref": float(ref_val) if ref_val != null else 0.0,
			"pos": Vector3(float(jp[0]), float(jp[1]), float(jp[2])),
			"axis": Vector3(float(ja[0]), float(ja[1]), float(ja[2])),
			"limited": bool(j.get("limited", false)),
			"range": j.get("range", [0.0, 0.0]),
			"qpos0": j.get("qpos0", 0.0),
		}
		_joint_by_name[jname] = rec
		var bid := int(rec["body_id"])
		if bid >= 0 and bid < _body_count:
			(_body_joints[bid] as Array).append(rec)

	_couplings.clear()
	for eq_var in _rig_manifest.get("equality_couplings", []):
		var eq: Dictionary = eq_var
		if not bool(eq.get("active", true)):
			continue
		var poly: Array = eq.get("polycoef", [0.0, 0.0, 0.0, 0.0, 0.0])
		var driver_adr_val: Variant = eq.get("driver_qposadr", null)
		var driver_q0_val: Variant = eq.get("driver_qpos0", null)
		_couplings.append({
			"driven_adr": int(eq.get("driven_qposadr", 0)),
			"driver_adr": int(driver_adr_val) if driver_adr_val != null else -1,
			"y0": float(eq.get("driven_qpos0", 0.0)),
			"x0": float(driver_q0_val) if driver_q0_val != null else 0.0,
			"c0": float(poly[0]),
			"c1": float(poly[1]),
			"c2": float(poly[2]),
			"c3": float(poly[3]),
			"c4": float(poly[4]),
		})

	# Parse 2042 sites
	var sites_arr: Array = _rig_manifest.get("sites", [])
	var nsite := sites_arr.size()
	_site_body_ids.resize(nsite)
	_site_local_pos.resize(nsite)
	_site_id_by_name.clear()
	for i in range(nsite):
		var s: Dictionary = sites_arr[i]
		var sid := int(s.get("id", i))
		var sname := str(s.get("name", ""))
		_site_id_by_name[sname] = sid
		_site_body_ids[sid] = int(_body_id_by_name.get(str(s.get("body", "")), 0))
		var sp: Array = s.get("pos", [0.0, 0.0, 0.0])
		_site_local_pos[sid] = Vector3(float(sp[0]), float(sp[1]), float(sp[2]))

	# Index tendons
	var tendon_by_name: Dictionary = {}
	for t_var in _rig_manifest.get("tendons", []):
		var t: Dictionary = t_var
		tendon_by_name[str(t.get("name", ""))] = t

	# Parse 416 muscles
	_muscles.clear()
	var used_tendons: Dictionary = {}
	for m_var in _rig_manifest.get("muscles", []):
		var m: Dictionary = m_var
		var tname := str(m.get("tendon", ""))
		used_tendons[tname] = true
		var tdict: Dictionary = tendon_by_name.get(tname, {})
		var site_names: Array = tdict.get("sites", [])
		var sids := PackedInt32Array()
		for sn in site_names:
			var sn_str := str(sn)
			if _site_id_by_name.has(sn_str):
				sids.append(int(_site_id_by_name[sn_str]))
		var max_f := maxf(1.0, float(m.get("max_force", 100.0)))
		var grp := str(m.get("group", ""))
		var is_arm := grp.begins_with("Shoulder-") or grp.begins_with("Elbow-")
		var is_gripper := grp.begins_with("Hand-") or grp.begins_with("Wrist-")
		# Scale muscle belly radius organically with sqrt(max_force) within anatomical range
		var base_r := clampf(0.0022 + 0.00014 * sqrt(max_f), 0.0024, 0.0115)
		if is_gripper:
			base_r = clampf(base_r * 0.72, 0.0018, 0.0046)
		_muscles.append({
			"id": int(m.get("id", 0)),
			"name": str(m.get("name", "")),
			"tendon": tname,
			"max_force": max_f,
			"group": grp,
			"site_ids": sids,
			"base_radius": base_r,
			"is_arm": is_arm,
			"is_gripper": is_gripper,
			"length0": float(tdict.get("length0", 0.15)),
		})

	# Deterministic top-64 largest max_force muscle indices for Low quality LOD
	var ranked: Array[Dictionary] = []
	for i in range(_muscles.size()):
		ranked.append({
			"idx": i,
			"max_force": float(_muscles[i]["max_force"]),
			"id": int(_muscles[i]["id"]),
		})
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var fa := float(a["max_force"])
		var fb := float(b["max_force"])
		if not is_equal_approx(fa, fb):
			return fa > fb
		return int(a["id"]) < int(b["id"])
	)
	_top64_muscle_indices.clear()
	var top_n := mini(LOW_TIER_MUSCLE_COUNT, ranked.size())
	for i in range(top_n):
		_top64_muscle_indices.append(int(ranked[i]["idx"]))

	# Non-muscle stabilization tendons (shoulder ligaments)
	_ligament_tendons.clear()
	for t_var in _rig_manifest.get("tendons", []):
		var t: Dictionary = t_var
		var tname := str(t.get("name", ""))
		if used_tendons.has(tname):
			continue
		var sids := PackedInt32Array()
		for sn in t.get("sites", []):
			var sn_str := str(sn)
			if _site_id_by_name.has(sn_str):
				sids.append(int(_site_id_by_name[sn_str]))
		if sids.size() >= 2:
			_ligament_tendons.append({
				"tendon": tname,
				"site_ids": sids,
			})

	# Precompute procedural PEEK/ceramic joint bearing caps (deduplicated per body joint center)
	_joint_cap_defs.clear()
	for bid in range(1, _body_count):
		var b_joints: Array = _body_joints[bid]
		if b_joints.is_empty():
			continue
		var bname := _body_names[bid].to_lower()
		var hinges: Array[Dictionary] = []
		for j in b_joints:
			if int(j["type_code"]) == JTYPE_HINGE:
				hinges.append(j)
		if hinges.is_empty():
			continue
		var is_major_lower := (
			bname.contains("femur") or bname.contains("tibia") or bname.contains("talus") or bname.contains("calcn")
		)
		var is_major_upper := (
			bname.contains("humerus") or bname.contains("ulna") or bname.contains("radius")
			or bname.contains("clavicle") or bname.contains("scapula")
		)
		var is_spine := (
			bname.contains("lumbar") or bname.contains("torso") or bname.contains("neck") or bname.contains("head")
		)
		var is_hand_foot := (
			bname.contains("ph_") or bname.contains("proxph") or bname.contains("midph") or bname.contains("distph")
			or bname.contains("mc_") or bname.contains("firstmc") or bname.contains("secondmc")
			or bname.contains("thirdmc") or bname.contains("fourthmc") or bname.contains("fifthmc")
			or bname.contains("thumb") or bname.contains("lunate") or bname.contains("scaphoid")
			or bname.contains("pisiform") or bname.contains("triquetrum") or bname.contains("capitate")
			or bname.contains("trapezium") or bname.contains("trapezoid") or bname.contains("hamate")
			or bname.contains("toes")
		)
		var cap_r := 0.011
		var cap_len := 0.022
		if is_major_lower:
			cap_r = 0.021 if bname.contains("femur") else 0.017
			cap_len = 0.044 if bname.contains("femur") else 0.036
		elif is_major_upper:
			cap_r = 0.015 if bname.contains("humerus") else 0.012
			cap_len = 0.032 if bname.contains("humerus") else 0.026
		elif is_spine:
			cap_r = 0.012
			cap_len = 0.024
		elif is_hand_foot:
			cap_r = 0.0032
			cap_len = 0.0085

		var is_multi_axis := hinges.size() >= 2
		var primary: Dictionary = hinges[0]
		var j_pos: Vector3 = primary["pos"]
		var j_axis: Vector3 = (primary["axis"] as Vector3).normalized()
		if j_axis.length_squared() < 1e-6:
			j_axis = Vector3.FORWARD
		_joint_cap_defs.append({
			"body_id": bid,
			"local_pos": j_pos,
			"local_axis": j_axis,
			"radius": cap_r * (1.18 if is_multi_axis else 1.0),
			"length": cap_len * (0.48 if is_multi_axis else 1.0),
			"is_collar": is_multi_axis,
		})

	# Precompute standing qpos (couplings applied right after _static_ready = true)
	_standing_qpos.resize(_nq)
	var base_arr: Variant = _motion_clips.get("base_qpos", null)
	if base_arr is Array and (base_arr as Array).size() == _nq:
		var arr: Array = base_arr
		for i in range(_nq):
			_standing_qpos[i] = float(arr[i])
	else:
		_standing_qpos = _build_standing_qpos_from_manifest()

	# Pre-cache joint addresses & anatomical limits for zero-allocation station work modulation
	var n_sj := STATION_MOD_JOINTS.size()
	_station_joint_adrs.resize(n_sj)
	_station_joint_mins.resize(n_sj)
	_station_joint_maxs.resize(n_sj)
	for sj_i in range(n_sj):
		var jn := STATION_MOD_JOINTS[sj_i]
		if _joint_by_name.has(jn):
			var jrec: Dictionary = _joint_by_name[jn]
			_station_joint_adrs[sj_i] = int(jrec.get("qposadr", -1))
			var jrng: Variant = jrec.get("range", [-1.5, 1.5])
			if bool(jrec.get("limited", false)) and jrng is Array and (jrng as Array).size() >= 2:
				_station_joint_mins[sj_i] = float((jrng as Array)[0])
				_station_joint_maxs[sj_i] = float((jrng as Array)[1])
			else:
				_station_joint_mins[sj_i] = -3.14
				_station_joint_maxs[sj_i] = 3.14
		else:
			_station_joint_adrs[sj_i] = -1
			_station_joint_mins[sj_i] = -1.5
			_station_joint_maxs[sj_i] = 1.5


static func _build_standing_qpos_from_manifest() -> PackedFloat64Array:
	var q := PackedFloat64Array()
	q.resize(_nq)
	q.fill(0.0)
	for j_var in _rig_manifest.get("joints", []):
		var j: Dictionary = j_var
		var adr := int(j.get("qposadr", 0))
		var q0: Variant = j.get("qpos0", 0.0)
		if str(j.get("type", "")) == "free":
			if q0 is Array and (q0 as Array).size() == 7:
				for k in range(7):
					q[adr + k] = float((q0 as Array)[k])
			else:
				q[adr + 3] = 1.0
		else:
			q[adr] = float(q0)
	var standing: Dictionary = _rig_manifest.get("standing_posture", {})
	if standing.has("root_z"):
		q[2] = float(standing["root_z"])
	var s_joints: Dictionary = standing.get("joints", {})
	for jname_var in s_joints.keys():
		var jname := str(jname_var)
		if _joint_by_name.has(jname):
			var adr := int((_joint_by_name[jname] as Dictionary)["qposadr"])
			q[adr] = float(s_joints[jname_var])
	return q


static func get_rig_manifest() -> Dictionary:
	ensure_static_data_loaded()
	return _rig_manifest


static func get_motion_clips() -> Dictionary:
	ensure_static_data_loaded()
	return _motion_clips


static func get_standing_qpos() -> PackedFloat64Array:
	ensure_static_data_loaded()
	return _standing_qpos.duplicate()


## Applies all 51 active MuJoCo mjEQ_JOINT polynomial couplings in double precision.
static func apply_couplings(qpos_in: Variant) -> PackedFloat64Array:
	ensure_static_data_loaded()
	var out := PackedFloat64Array()
	out.resize(_nq)
	if qpos_in is PackedFloat64Array:
		var src64 := qpos_in as PackedFloat64Array
		var n := mini(src64.size(), _nq)
		for i in range(n):
			out[i] = src64[i]
	elif qpos_in is PackedFloat32Array:
		var src32 := qpos_in as PackedFloat32Array
		var n := mini(src32.size(), _nq)
		for i in range(n):
			out[i] = float(src32[i])
	elif qpos_in is Array:
		var src_a := qpos_in as Array
		var n := mini(src_a.size(), _nq)
		for i in range(n):
			out[i] = float(src_a[i])
	else:
		return _standing_qpos.duplicate()

	# Normalize root quaternion [w, x, y, z] at qpos[3..6]
	var qw := out[3]
	var qx := out[4]
	var qy := out[5]
	var qz := out[6]
	var qmag := sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
	if qmag < 1e-15:
		out[3] = 1.0
		out[4] = 0.0
		out[5] = 0.0
		out[6] = 0.0
	else:
		var inv_m := 1.0 / qmag
		out[3] = qw * inv_m
		out[4] = qx * inv_m
		out[5] = qy * inv_m
		out[6] = qz * inv_m

	for eq in _couplings:
		var driven_adr := int(eq["driven_adr"])
		var driver_adr := int(eq["driver_adr"])
		var y0 := float(eq["y0"])
		var c0 := float(eq["c0"])
		if driver_adr < 0:
			out[driven_adr] = y0 + c0
		else:
			var dx := out[driver_adr] - float(eq["x0"])
			var c1 := float(eq["c1"])
			var c2 := float(eq["c2"])
			var c3 := float(eq["c3"])
			var c4 := float(eq["c4"])
			out[driven_adr] = y0 + c0 + dx * (c1 + dx * (c2 + dx * (c3 + dx * c4)))

	return out


## Exact MuJoCo forward kinematics in MuJoCo Z-up world coordinates.
## Returns {"xpos": Array[Vector3] (104), "xquat": Array[Quaternion] (104), "qpos": PackedFloat64Array}.
static func compute_fk_mujoco(qpos_in: Variant, run_couplings: bool = true) -> Dictionary:
	ensure_static_data_loaded()
	var qpos: PackedFloat64Array
	if run_couplings:
		qpos = apply_couplings(qpos_in)
	else:
		qpos = PackedFloat64Array()
		qpos.resize(_nq)
		if qpos_in is PackedFloat64Array:
			var s64 := qpos_in as PackedFloat64Array
			for i in range(mini(s64.size(), _nq)):
				qpos[i] = s64[i]
		elif qpos_in is PackedFloat32Array:
			var s32 := qpos_in as PackedFloat32Array
			for i in range(mini(s32.size(), _nq)):
				qpos[i] = float(s32[i])
		elif qpos_in is Array:
			var sa := qpos_in as Array
			for i in range(mini(sa.size(), _nq)):
				qpos[i] = float(sa[i])

	var xpos: Array[Vector3] = []
	var xquat: Array[Quaternion] = []
	xpos.resize(_body_count)
	xquat.resize(_body_count)
	xpos[0] = Vector3.ZERO
	xquat[0] = Quaternion.IDENTITY

	for bid in range(1, _body_count):
		var pid := _body_parent_ids[bid]
		var p_pos: Vector3 = xpos[pid]
		var p_quat: Quaternion = xquat[pid]
		var b_joints: Array = _body_joints[bid]

		if b_joints.size() == 1 and int((b_joints[0] as Dictionary)["type_code"]) == JTYPE_FREE:
			var qadr := int((b_joints[0] as Dictionary)["qposadr"])
			xpos[bid] = Vector3(float(qpos[qadr]), float(qpos[qadr + 1]), float(qpos[qadr + 2]))
			xquat[bid] = Quaternion(
				float(qpos[qadr + 4]),
				float(qpos[qadr + 5]),
				float(qpos[qadr + 6]),
				float(qpos[qadr + 3])
			).normalized()
			continue

		var pos: Vector3 = p_pos + p_quat * _body_pos[bid]
		var quat: Quaternion = (p_quat * _body_quat[bid]).normalized()

		for j_var in b_joints:
			var j: Dictionary = j_var
			var jtype := int(j["type_code"])
			var qadr := int(j["qposadr"])
			if jtype == JTYPE_SLIDE:
				var dq := float(qpos[qadr]) - float(j["ref"])
				pos += (quat * (j["axis"] as Vector3)) * dq
			elif jtype == JTYPE_HINGE:
				var dq := float(qpos[qadr]) - float(j["ref"])
				var jpos: Vector3 = j["pos"]
				var axis: Vector3 = (j["axis"] as Vector3).normalized()
				var anchor: Vector3 = pos + quat * jpos
				var q_rot := Quaternion(axis, dq)
				quat = (quat * q_rot).normalized()
				pos = anchor - quat * jpos
			elif jtype == JTYPE_BALL:
				var jpos_b: Vector3 = j["pos"]
				var anchor_b: Vector3 = pos + quat * jpos_b
				var q_ball := Quaternion(
					float(qpos[qadr + 1]),
					float(qpos[qadr + 2]),
					float(qpos[qadr + 3]),
					float(qpos[qadr])
				).normalized()
				quat = (quat * q_ball).normalized()
				pos = anchor_b - quat * jpos_b

		xpos[bid] = pos
		xquat[bid] = quat

	return {
		"xpos": xpos,
		"xquat": xquat,
		"qpos": qpos,
	}


static func compute_site_world_pos_mujoco(
	site_id: int,
	body_xpos: Array[Vector3],
	body_xquat: Array[Quaternion]
) -> Vector3:
	ensure_static_data_loaded()
	if site_id < 0 or site_id >= _site_body_ids.size():
		return Vector3.ZERO
	var bid := _site_body_ids[site_id]
	return body_xpos[bid] + body_xquat[bid] * _site_local_pos[site_id]


static func get_site_id_by_name(site_name: String) -> int:
	ensure_static_data_loaded()
	return int(_site_id_by_name.get(site_name, -1))


func setup(quality_tier: String = "medium", view_mode: String = "all") -> bool:
	if not ensure_static_data_loaded():
		return false
	active_quality_tier = normalize_quality_tier(quality_tier)
	active_view_mode = normalize_view_mode(view_mode)

	if not _is_built:
		_build_rig_scene()
		_is_built = true

	apply_quality_tier(active_quality_tier)
	set_anthro_view_mode(active_view_mode)
	apply_qpos(_standing_qpos, true)
	if _active_covering_id != "none":
		set_covering_layer(_active_covering_id, _covering_opacity, _covering_skin_metrics)
	_apply_bioprinted_pigments()
	return true


func _build_rig_scene() -> void:
	name = "AnthroRig"
	set_meta("anthro_rig", true)

	_axis_root = Node3D.new()
	_axis_root.name = "AnthroAxisRoot"
	_axis_root.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	_ground_offset_y = -_standing_min_foot_z_m
	_axis_root.position = Vector3(STANDING_CENTER_X_M, _ground_offset_y, -STANDING_CENTER_Y_M)
	add_child(_axis_root)

	_body_container = Node3D.new()
	_body_container.name = "BodyContainer"
	_axis_root.add_child(_body_container)

	# Isolated per-robot PBR bone & skull eye-sensor materials (all opt into baked COLOR_0 AO!)
	_mat_titanium = StandardMaterial3D.new()
	_mat_titanium.resource_name = "PBR_endo_titanium"
	_mat_titanium.vertex_color_use_as_albedo = true
	_mat_titanium.albedo_color = Color.html("#c6ced6")
	_mat_titanium.metallic = 0.86
	_mat_titanium.roughness = 0.28
	_mat_titanium.cull_mode = BaseMaterial3D.CULL_DISABLED

	_mat_carbon = StandardMaterial3D.new()
	_mat_carbon.resource_name = "PBR_endo_carbon"
	_mat_carbon.vertex_color_use_as_albedo = true
	_mat_carbon.albedo_color = Color.html("#343a42")
	_mat_carbon.metallic = 0.18
	_mat_carbon.roughness = 0.42
	_mat_carbon.cull_mode = BaseMaterial3D.CULL_DISABLED

	_mat_skull_sensor = StandardMaterial3D.new()
	_mat_skull_sensor.resource_name = "PBR_endo_skull_sensor"
	_mat_skull_sensor.vertex_color_use_as_albedo = true
	_mat_skull_sensor.albedo_color = Color.html("#2ce8ff")
	_mat_skull_sensor.metallic = 0.08
	_mat_skull_sensor.roughness = 0.18
	_mat_skull_sensor.emission_enabled = true
	_mat_skull_sensor.emission = Color.html("#2ce8ff")
	_mat_skull_sensor.emission_energy_multiplier = 1.6
	_mat_skull_sensor.cull_mode = BaseMaterial3D.CULL_DISABLED

	_body_nodes.resize(_body_count)
	for i in range(_body_count):
		_body_nodes[i] = null
	_lod_meshes_by_tier = [[], [], []]

	# Instantiate GLB and flatten all 103 non-world MuJoCo body nodes directly under BodyContainer
	# so apply_qpos sets exact world transforms via C with zero accumulated parent drift!
	if _endo_scene != null:
		var inst := _endo_scene.instantiate()
		if inst is Node3D:
			var glb_root := inst as Node3D
			var collected: Dictionary = {}
			_collect_nodes_by_name(glb_root, collected)

			for bid in range(1, _body_count):
				var bname := _body_names[bid]
				var bnode: Node3D = collected.get(bname, null) as Node3D
				if bnode != null:
					_clear_owner_recursive(bnode)
					var p := bnode.get_parent()
					if p != null:
						p.remove_child(bnode)
					_body_container.add_child(bnode)
					bnode.transform = Transform3D.IDENTITY
					_body_nodes[bid] = bnode

					# Index LOD children & bind isolated per-robot PBR materials; restrict shadow pass
					# to the 13 primary structural bones so small carpals/phalanges do not flood shadows
					var casts_major_shadow := (
						bname == "torso"
						or bname == "pelvis"
						or bname == "head"
						or bname == "humerus_r"
						or bname == "humerus_l"
						or bname == "ulna_r"
						or bname == "ulna_l"
						or bname == "femur_r"
						or bname == "femur_l"
						or bname == "tibia_r"
						or bname == "tibia_l"
						or bname == "calcn_r"
						or bname == "calcn_l"
					)
					for lod_idx in range(3):
						var lod_child := bnode.get_node_or_null(NodePath("%s__LOD%d" % [bname, lod_idx])) as MeshInstance3D
						if lod_child != null:
							(_lod_meshes_by_tier[lod_idx] as Array).append(lod_child)
							_bind_bone_materials(lod_child)
							if not casts_major_shadow:
								lod_child.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

			glb_root.free()

	# Ensure every body slot exists as a Node3D even if a meshless body was stripped
	for bid in range(1, _body_count):
		if _body_nodes[bid] == null:
			var dummy := Node3D.new()
			dummy.name = _body_names[bid]
			_body_container.add_child(dummy)
			_body_nodes[bid] = dummy

	# Build 6-slot modular attachment meshes on torso, head, and ulna_r
	_build_modular_attachments()

	# On WebGL 2, dynamic MultiMesh.buffer updates trigger ANGLE/SwiftShader vertex-fetch
	# corruption, so render via a single dynamic indexed ArrayMesh per category (1 draw call,
	# full per-vertex activation coloring) while keeping MultiMesh active on native/headless.
	_use_web_batch_mesh = OS.has_feature("web")

	# Build MultiMesh for artificial-muscle fibers & UHMWPE tendon cables (WebGL 2 safe!)
	_muscle_mat = StandardMaterial3D.new()
	_muscle_mat.resource_name = "PBR_anthro_muscle_tendon"
	_muscle_mat.vertex_color_use_as_albedo = true
	_muscle_mat.albedo_color = Color.WHITE
	_muscle_mat.roughness = 0.42
	_muscle_mat.metallic = 0.12

	_muscle_mm = MultiMesh.new()
	_muscle_mm.transform_format = MultiMesh.TRANSFORM_3D
	_muscle_mm.use_colors = true
	_muscle_mm.use_custom_data = false
	_muscle_mm.mesh = _unit_cyl_mesh
	_muscle_mm.instance_count = 0

	_muscle_mm_instance = MultiMeshInstance3D.new()
	_muscle_mm_instance.name = "AnthroMuscleTendonMM"
	_muscle_mm_instance.multimesh = _muscle_mm
	_muscle_mm_instance.material_override = _muscle_mat
	_muscle_mm_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_muscle_mm_instance.visible = not _use_web_batch_mesh
	_axis_root.add_child(_muscle_mm_instance)

	if _use_web_batch_mesh:
		_muscle_batch_mesh = ArrayMesh.new()
		_muscle_batch_instance = MeshInstance3D.new()
		_muscle_batch_instance.name = "AnthroMuscleTendonBatch"
		_muscle_batch_instance.mesh = _muscle_batch_mesh
		_muscle_batch_instance.material_override = _muscle_mat
		_muscle_batch_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_axis_root.add_child(_muscle_batch_instance)

	# Build MultiMesh for machined PEEK/ceramic joint bearing caps (WebGL 2 safe!)
	_joint_caps_mat = StandardMaterial3D.new()
	_joint_caps_mat.resource_name = "PBR_anthro_joint_bearing"
	_joint_caps_mat.vertex_color_use_as_albedo = true
	_joint_caps_mat.albedo_color = Color.WHITE
	_joint_caps_mat.roughness = 0.30
	_joint_caps_mat.metallic = 0.25

	_joint_caps_mm = MultiMesh.new()
	_joint_caps_mm.transform_format = MultiMesh.TRANSFORM_3D
	_joint_caps_mm.use_colors = true
	_joint_caps_mm.use_custom_data = false
	_joint_caps_mm.mesh = _bearing_cap_mesh
	_joint_caps_mm.instance_count = 0 if _use_web_batch_mesh else _joint_cap_defs.size()

	_joint_caps_mm_instance = MultiMeshInstance3D.new()
	_joint_caps_mm_instance.name = "AnthroJointCapsMM"
	_joint_caps_mm_instance.multimesh = _joint_caps_mm
	_joint_caps_mm_instance.material_override = _joint_caps_mat
	_joint_caps_mm_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_joint_caps_mm_instance.visible = not _use_web_batch_mesh
	_axis_root.add_child(_joint_caps_mm_instance)

	if _use_web_batch_mesh:
		_joint_caps_batch_mesh = ArrayMesh.new()
		_joint_caps_batch_instance = MeshInstance3D.new()
		_joint_caps_batch_instance.name = "AnthroJointCapsBatch"
		_joint_caps_batch_instance.mesh = _joint_caps_batch_mesh
		_joint_caps_batch_instance.material_override = _joint_caps_mat
		_joint_caps_batch_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_axis_root.add_child(_joint_caps_batch_instance)

	# Initialize per-muscle activation buffers
	var n_m := _muscles.size()
	_muscle_activations.resize(n_m)
	_muscle_activations.fill(0.12)
	_prev_muscle_lengths.resize(n_m)
	_prev_muscle_lengths.fill(0.0)
	_site_world_cache_m.resize(_site_body_ids.size())
	_current_qpos = _standing_qpos.duplicate()


func _clear_owner_recursive(node: Node) -> void:
	node.owner = null
	for ch in node.get_children():
		_clear_owner_recursive(ch)


func _collect_nodes_by_name(node: Node, out: Dictionary) -> void:
	out[str(node.name)] = node
	for ch in node.get_children():
		_collect_nodes_by_name(ch, out)


func _bind_bone_materials(mi: MeshInstance3D) -> void:
	if mi == null or mi.mesh == null:
		return
	var sc := mi.mesh.get_surface_count()
	for s_idx in range(sc):
		var bmat := mi.mesh.surface_get_material(s_idx)
		var mname := str(bmat.resource_name).strip_edges() if bmat != null else ""
		if mname == "PBR_endo_skull_sensor":
			mi.set_surface_override_material(s_idx, _mat_skull_sensor)
		elif mname == "PBR_endo_carbon":
			mi.set_surface_override_material(s_idx, _mat_carbon)
		else:
			mi.set_surface_override_material(s_idx, _mat_titanium)


func _make_solid_mat(col: Color, rough: float, metal: float, emit_col: Color, emit_energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	# Primitive CylinderMesh / BoxMesh lack ARRAY_COLOR -> keep false for WebGL 2 safety
	m.vertex_color_use_as_albedo = false
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	if emit_energy > 0.001:
		m.emission_enabled = true
		m.emission = emit_col
		m.emission_energy_multiplier = emit_energy
	return m


func _build_modular_attachments() -> void:
	# 1. Battery energy core mounted cleanly inside the carbon ribcage (`torso` body)
	var torso_bid := int(_body_id_by_name.get("torso", -1))
	if torso_bid > 0 and _body_nodes[torso_bid] != null:
		_battery_core_mesh = MeshInstance3D.new()
		_battery_core_mesh.name = "AnthroBatteryCore"
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.042
		cyl.bottom_radius = 0.042
		cyl.height = 0.14
		cyl.radial_segments = 12
		_battery_core_mesh.mesh = cyl
		# In GLB torso-local space, +Y_m (up along spine) maps to -Z_g
		_battery_core_mesh.position = Vector3(0.012, 0.0, -0.255)
		_battery_core_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		_battery_core_mesh.material_override = _make_solid_mat(
			Color.html("#1e8a5c"), 0.28, 0.25, Color(0.16, 0.88, 0.56), 1.05
		)
		_body_nodes[torso_bid].add_child(_battery_core_mesh)

	# 2. LiDAR crown ring mounted cleanly on top of the titanium skull (`head` body)
	var head_bid := int(_body_id_by_name.get("head", -1))
	if head_bid > 0 and _body_nodes[head_bid] != null:
		_lidar_crown_mesh = MeshInstance3D.new()
		_lidar_crown_mesh.name = "AnthroLidarCrown"
		var lcyl := CylinderMesh.new()
		lcyl.top_radius = 0.046
		lcyl.bottom_radius = 0.052
		lcyl.height = 0.032
		lcyl.radial_segments = 14
		_lidar_crown_mesh.mesh = lcyl
		_lidar_crown_mesh.position = Vector3(0.004, 0.0, -0.156)
		_lidar_crown_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		_lidar_crown_mesh.material_override = _make_solid_mat(
			Color.html("#1e4e68"), 0.22, 0.45, Color(0.18, 0.95, 0.82), 1.45
		)
		_lidar_crown_mesh.visible = false
		_body_nodes[head_bid].add_child(_lidar_crown_mesh)

	# 3. Utility tool pod strapped onto outer right forearm (`ulna_r` body)
	var ulna_r_bid := int(_body_id_by_name.get("ulna_r", -1))
	if ulna_r_bid > 0 and _body_nodes[ulna_r_bid] != null:
		_tool_pod_mesh = MeshInstance3D.new()
		_tool_pod_mesh.name = "AnthroForearmToolPod"
		var tbox := BoxMesh.new()
		tbox.size = Vector3(0.044, 0.036, 0.092)
		_tool_pod_mesh.mesh = tbox
		_tool_pod_mesh.position = Vector3(-0.005, 0.046, 0.125)
		_tool_pod_mesh.material_override = _make_solid_mat(
			Color.html("#5ab890"), 0.34, 0.30, Color(0.28, 0.92, 0.68), 0.65
		)
		_body_nodes[ulna_r_bid].add_child(_tool_pod_mesh)


func get_skull_sensor_material() -> StandardMaterial3D:
	return _mat_skull_sensor


func get_iris_material() -> StandardMaterial3D:
	return _mat_skull_sensor


func get_iris_pigment() -> String:
	return _iris_pigment


func get_hair_pigment() -> String:
	return _hair_pigment


func is_bioprinted_iris_active() -> bool:
	return _active_covering_id == "bioprinted_skin" and _covering_opacity > 0.02


func set_bioprinted_pigments(iris_pigment: String, hair_pigment: String) -> Dictionary:
	var clean_iris := iris_pigment.strip_edges().to_lower()
	var clean_hair := hair_pigment.strip_edges().to_lower()
	if not RobotFleetSim.VALID_IRIS_PIGMENTS.has(clean_iris) or not RobotFleetSim.VALID_HAIR_PIGMENTS.has(clean_hair):
		return {
			"ok": false,
			"reason": "invalid_pigment",
			"error": "invalid_pigment",
			"iris_pigment": _iris_pigment,
			"hair_pigment": _hair_pigment,
		}
	_iris_pigment = clean_iris
	_hair_pigment = clean_hair
	_apply_bioprinted_pigments()
	return {
		"ok": true,
		"reason": "",
		"error": "",
		"iris_pigment": _iris_pigment,
		"hair_pigment": _hair_pigment,
	}


func apply_iris_pigment_visual() -> void:
	if _mat_skull_sensor == null:
		return
	var spec: Dictionary
	if is_bioprinted_iris_active():
		spec = IRIS_PIGMENT_PALETTE.get(_iris_pigment, IRIS_PIGMENT_PALETTE["cyan_sensor"])
	else:
		spec = IRIS_PIGMENT_PALETTE["cyan_sensor"]
	_mat_skull_sensor.albedo_color = spec["albedo"] as Color
	_mat_skull_sensor.roughness = float(spec["roughness"])
	_mat_skull_sensor.metallic = float(spec["metallic"])
	_mat_skull_sensor.emission_enabled = true
	_mat_skull_sensor.emission = spec["emission"] as Color
	_mat_skull_sensor.emission_energy_multiplier = float(spec["emission_energy"])


func _apply_hair_pigment_visual() -> void:
	if _cover_mat_hair == null:
		return
	var hair_col: Color = HAIR_PIGMENT_PALETTE.get(_hair_pigment, HAIR_PIGMENT_PALETTE["obsidian_black"])
	if _active_covering_id == "bioprinted_skin" and _covering_opacity < 0.20:
		_cover_mat_hair.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_cover_mat_hair.albedo_color = Color(hair_col.r, hair_col.g, hair_col.b, clampf(_covering_opacity * 5.0, 0.0, 1.0))
	else:
		_cover_mat_hair.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		_cover_mat_hair.albedo_color = hair_col


func _apply_bioprinted_pigments() -> void:
	_apply_hair_pigment_visual()
	apply_iris_pigment_visual()


func get_active_station_profile() -> String:
	return _active_station_profile


func set_station_work_profile(profile: String) -> String:
	var clean := profile.strip_edges().to_lower()
	if not VALID_STATION_PROFILES.has(clean):
		clean = "none"
	_manual_station_profile = clean
	_active_station_profile = clean
	return _active_station_profile


func get_bone_titanium_material() -> StandardMaterial3D:
	return _mat_titanium


func get_bone_carbon_material() -> StandardMaterial3D:
	return _mat_carbon


func get_muscle_multimesh_instance() -> MultiMeshInstance3D:
	return _muscle_mm_instance


func get_joint_caps_multimesh_instance() -> MultiMeshInstance3D:
	return _joint_caps_mm_instance


func get_active_bone_lod() -> int:
	return active_bone_lod


func get_active_muscle_count() -> int:
	return _last_active_muscle_count


func get_muscle_tendon_instance_count() -> int:
	return _last_muscle_instance_count


func get_belly_instance_count() -> int:
	return _last_belly_instance_count


func get_tendon_instance_count() -> int:
	return _last_tendon_instance_count


func get_joint_cap_instance_count() -> int:
	return _last_joint_cap_count


func get_muscle_refresh_count() -> int:
	return _muscle_refresh_count


func get_current_qpos() -> PackedFloat64Array:
	return _current_qpos.duplicate()


func get_body_node(body_name: String) -> Node3D:
	var bid := int(_body_id_by_name.get(body_name, -1))
	if bid > 0 and bid < _body_nodes.size():
		return _body_nodes[bid]
	return null


static func _ensure_covering_primitive_meshes() -> void:
	if _cover_sphere_mesh == null:
		_cover_sphere_mesh = SphereMesh.new()
		_cover_sphere_mesh.radius = 0.5
		_cover_sphere_mesh.height = 1.0
		_cover_sphere_mesh.radial_segments = 14
		_cover_sphere_mesh.rings = 8
	if _cover_limb_mesh == null:
		_cover_limb_mesh = CylinderMesh.new()
		_cover_limb_mesh.bottom_radius = 0.54
		_cover_limb_mesh.top_radius = 0.40
		_cover_limb_mesh.height = 1.0
		_cover_limb_mesh.radial_segments = 12
		_cover_limb_mesh.rings = 1
	if _cover_cyl_mesh == null:
		_cover_cyl_mesh = CylinderMesh.new()
		_cover_cyl_mesh.bottom_radius = 0.50
		_cover_cyl_mesh.top_radius = 0.46
		_cover_cyl_mesh.height = 1.0
		_cover_cyl_mesh.radial_segments = 12
		_cover_cyl_mesh.rings = 1
	if _cover_box_mesh == null:
		_cover_box_mesh = BoxMesh.new()
		_cover_box_mesh.size = Vector3.ONE
	if _cover_tube_mesh == null:
		_cover_tube_mesh = CylinderMesh.new()
		_cover_tube_mesh.top_radius = 0.5
		_cover_tube_mesh.bottom_radius = 0.5
		_cover_tube_mesh.height = 1.0
		_cover_tube_mesh.radial_segments = 6
		_cover_tube_mesh.rings = 1


func get_covering_id() -> String:
	return _active_covering_id


func get_covering_opacity() -> float:
	return _covering_opacity


func has_covering_layer() -> bool:
	return _active_covering_id != "none"


func get_covering_primary_material() -> StandardMaterial3D:
	return _cover_mat_primary


func get_covering_accent_material() -> StandardMaterial3D:
	return _cover_mat_accent


func get_covering_visor_material() -> StandardMaterial3D:
	return _cover_mat_visor


func get_covering_hair_material() -> StandardMaterial3D:
	return _cover_mat_hair


func get_covering_vascular_arterial_material() -> StandardMaterial3D:
	return _cover_mat_artery


func get_covering_vascular_venous_material() -> StandardMaterial3D:
	return _cover_mat_vein


func get_covering_hair_root() -> Node3D:
	return _cover_hair_root


func _are_hands_unobscured() -> bool:
	for bid in range(1, _body_count):
		var bname := _body_names[bid].to_lower()
		var is_hand_or_finger := (
			bname.contains("proxph")
			or bname.contains("midph")
			or bname.contains("distph")
			or bname.contains("thumb")
			or bname.contains("firstmc")
			or bname.contains("secondmc")
			or bname.contains("thirdmc")
			or bname.contains("fourthmc")
			or bname.contains("fifthmc")
			or bname.contains("lunate")
			or bname.contains("scaphoid")
			or bname.contains("pisiform")
			or bname.contains("triquetrum")
			or bname.contains("capitate")
			or bname.contains("trapezium")
			or bname.contains("trapezoid")
			or bname.contains("hamate")
		)
		if not is_hand_or_finger:
			continue
		var bnode := _body_nodes[bid]
		if bnode == null:
			continue
		for ch in bnode.get_children():
			if str(ch.name).begins_with("Cover"):
				return false
	return true


func get_covering_stats() -> Dictionary:
	var vis_shells := 0
	for mi in _cover_shell_meshes:
		if mi != null and is_instance_valid(mi) and mi.visible:
			vis_shells += 1
	var vis_accents := 0
	for mi in _cover_accent_meshes:
		if mi != null and is_instance_valid(mi) and mi.visible:
			vis_accents += 1
	var vis_vasc := 0
	for mi in _cover_vascular_artery_meshes:
		if mi != null and is_instance_valid(mi) and mi.visible:
			vis_vasc += 1
	for mi in _cover_vascular_vein_meshes:
		if mi != null and is_instance_valid(mi) and mi.visible:
			vis_vasc += 1
	var vis_hair := 0
	var hair_root_vis := _cover_hair_root != null and is_instance_valid(_cover_hair_root) and _cover_hair_root.visible
	if hair_root_vis:
		for mi in _cover_hair_meshes:
			if mi != null and is_instance_valid(mi) and mi.visible:
				vis_hair += 1
	var perf_pct := _get_sanitized_skin_metric("vascular_perfusion_pct", DEFAULT_VASCULAR_PERFUSION_PCT, 0.0, 100.0)
	var hair_density := _get_sanitized_skin_metric("hair_follicle_density_per_cm2", DEFAULT_HAIR_FOLLICLE_DENSITY, 0.0, 180.0)
	return {
		"covering": _active_covering_id,
		"opacity": _covering_opacity,
		"visible_shell_count": vis_shells,
		"visible_accent_count": vis_accents,
		"visible_vascular_count": vis_vasc,
		"visible_hair_count": vis_hair,
		"total_visible_covering_meshes": vis_shells + vis_accents + vis_vasc + vis_hair,
		"hands_unobscured": _are_hands_unobscured(),
		"dermal_alpha": _cover_mat_primary.albedo_color.a if _cover_mat_primary != null else 0.0,
		"primary_metallic": _cover_mat_primary.metallic if _cover_mat_primary != null else 0.0,
		"primary_roughness": _cover_mat_primary.roughness if _cover_mat_primary != null else 0.0,
		"arterial_color": _cover_mat_artery.albedo_color if _cover_mat_artery != null else Color.BLACK,
		"venous_color": _cover_mat_vein.albedo_color if _cover_mat_vein != null else Color.BLACK,
		"vascular_perfusion_pct": perf_pct,
		"hair_follicle_density_per_cm2": hair_density,
		"hair_visible": hair_root_vis and vis_hair > 0,
		"hair_scale": _cover_hair_root.scale.x if (_cover_hair_root != null and is_instance_valid(_cover_hair_root)) else 0.0,
	}


func _get_sanitized_skin_metric(key: String, default_val: float, min_val: float, max_val: float) -> float:
	if not _covering_skin_metrics.has(key):
		return default_val
	var raw: Variant = _covering_skin_metrics[key]
	if raw == null:
		return default_val
	var tv := typeof(raw)
	var f := NAN
	if tv == TYPE_INT or tv == TYPE_FLOAT:
		f = float(raw)
	elif tv == TYPE_STRING and str(raw).strip_edges().is_valid_float():
		f = float(str(raw).strip_edges())
	else:
		return default_val
	if is_nan(f) or is_inf(f):
		return default_val
	return clampf(f, min_val, max_val)


## Applies or clears a conformal anatomical covering layer over the 104-body AnthroRig
## while keeping all 5 articulated fingers and palmar tendons unobstructed.
## Pass skin_metrics = null (default) to preserve existing bioprinted_skin metrics, or {} to reset to defaults.
func set_covering_layer(
	covering_id: String,
	opacity: float = DEFAULT_COVERING_OPACITY,
	skin_metrics: Variant = null
) -> Dictionary:
	var clean := covering_id.strip_edges().to_lower()
	if not VALID_COVERING_LAYERS.has(clean):
		return {
			"ok": false,
			"error": "invalid_covering",
			"reason": "invalid_covering",
			"covering": _active_covering_id,
			"opacity": _covering_opacity,
		}

	var safe_opacity := DEFAULT_COVERING_OPACITY
	if not is_nan(opacity) and not is_inf(opacity):
		safe_opacity = clampf(opacity, 0.0, 1.0)

	_active_covering_id = clean
	_covering_opacity = safe_opacity
	if skin_metrics == null:
		if clean != "bioprinted_skin":
			_covering_skin_metrics.clear()
	elif skin_metrics is Dictionary:
		var sm_dict := skin_metrics as Dictionary
		if sm_dict.is_empty() or clean != "bioprinted_skin":
			_covering_skin_metrics.clear()
		else:
			_covering_skin_metrics = sm_dict.duplicate(true)
	elif clean != "bioprinted_skin":
		_covering_skin_metrics.clear()

	if not _is_built:
		setup(active_quality_tier, active_view_mode)

	if clean == "none":
		_hide_all_covering_meshes()
		apply_iris_pigment_visual()
		return {
			"ok": true,
			"error": "",
			"reason": "",
			"covering": _active_covering_id,
			"opacity": _covering_opacity,
		}

	_ensure_covering_layer_built()
	_apply_covering_visual_mode()
	return {
		"ok": true,
		"error": "",
		"reason": "",
		"covering": _active_covering_id,
		"opacity": _covering_opacity,
	}


func _hide_all_covering_meshes() -> void:
	for mi in _cover_shell_meshes:
		if mi != null and is_instance_valid(mi):
			mi.visible = false
	for mi in _cover_accent_meshes:
		if mi != null and is_instance_valid(mi):
			mi.visible = false
	for mi in _cover_vascular_artery_meshes:
		if mi != null and is_instance_valid(mi):
			mi.visible = false
	for mi in _cover_vascular_vein_meshes:
		if mi != null and is_instance_valid(mi):
			mi.visible = false
	if _cover_hair_root != null and is_instance_valid(_cover_hair_root):
		_cover_hair_root.visible = false


func _add_cover_mesh(
	body_name: String,
	node_name: String,
	mesh_res: Mesh,
	pos: Vector3,
	rot_deg: Vector3,
	scl: Vector3,
	mat: StandardMaterial3D,
	bucket: Array[MeshInstance3D]
) -> MeshInstance3D:
	var bnode := get_body_node(body_name)
	if bnode == null:
		return null
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh_res
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.scale = scl
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	bnode.add_child(mi)
	bucket.append(mi)
	return mi


func _ensure_covering_layer_built() -> void:
	if _covering_built:
		return
	_covering_built = true
	_ensure_covering_primitive_meshes()

	# Per-rig isolated covering materials (primitive meshes have no ARRAY_COLOR -> keep vertex_color_use_as_albedo = false)
	_cover_mat_primary = StandardMaterial3D.new()
	_cover_mat_primary.resource_name = "PBR_anthro_covering_primary"
	_cover_mat_primary.vertex_color_use_as_albedo = false
	_cover_mat_primary.cull_mode = BaseMaterial3D.CULL_BACK
	_cover_mat_primary.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	_cover_mat_primary.render_priority = 1

	_cover_mat_accent = StandardMaterial3D.new()
	_cover_mat_accent.resource_name = "PBR_anthro_covering_accent"
	_cover_mat_accent.vertex_color_use_as_albedo = false
	_cover_mat_accent.cull_mode = BaseMaterial3D.CULL_BACK
	_cover_mat_accent.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	_cover_mat_accent.render_priority = 2

	_cover_mat_visor = StandardMaterial3D.new()
	_cover_mat_visor.resource_name = "PBR_anthro_covering_visor"
	_cover_mat_visor.vertex_color_use_as_albedo = false
	_cover_mat_visor.albedo_color = Color.html("#142636")
	_cover_mat_visor.roughness = 0.16
	_cover_mat_visor.metallic = 0.45
	_cover_mat_visor.emission_enabled = true
	_cover_mat_visor.emission = Color.html("#28d8f0")
	_cover_mat_visor.emission_energy_multiplier = 0.75
	_cover_mat_visor.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	_cover_mat_visor.render_priority = 2

	_cover_mat_artery = StandardMaterial3D.new()
	_cover_mat_artery.resource_name = "PBR_anthro_vascular_artery"
	_cover_mat_artery.vertex_color_use_as_albedo = false
	_cover_mat_artery.roughness = 0.36
	_cover_mat_artery.metallic = 0.04

	_cover_mat_vein = StandardMaterial3D.new()
	_cover_mat_vein.resource_name = "PBR_anthro_vascular_vein"
	_cover_mat_vein.vertex_color_use_as_albedo = false
	_cover_mat_vein.roughness = 0.38
	_cover_mat_vein.metallic = 0.04

	_cover_mat_hair = StandardMaterial3D.new()
	_cover_mat_hair.resource_name = "PBR_anthro_anagen_hair"
	_cover_mat_hair.vertex_color_use_as_albedo = false
	_cover_mat_hair.albedo_color = Color.html("#2f221b")
	_cover_mat_hair.roughness = 0.72
	_cover_mat_hair.metallic = 0.04
	_cover_mat_hair.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	_cover_mat_hair.render_priority = 2

	# --- 1. Primary conformal anatomical shells (body-local: +X anterior, +Y right, -Z superior) ---
	# Hands/fingers are NEVER covered so all 5 articulated titanium fingers & tendons remain clearly visible.
	_add_cover_mesh("pelvis", "CoverMesh_pelvis", _cover_sphere_mesh, Vector3(-0.068, 0.0, 0.024), Vector3.ZERO, Vector3(0.172, 0.278, 0.220), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("torso", "CoverMesh_torso", _cover_sphere_mesh, Vector3(0.010, 0.0, -0.255), Vector3.ZERO, Vector3(0.232, 0.304, 0.335), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("torso", "CoverMesh_abdomen", _cover_cyl_mesh, Vector3(-0.008, 0.0, -0.088), Vector3(90.0, 0.0, 0.0), Vector3(0.186, 0.165, 0.244), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("neck", "CoverMesh_neck", _cover_cyl_mesh, Vector3(-0.025, 0.0, -0.456), Vector3(90.0, 0.0, 0.0), Vector3(0.096, 0.112, 0.096), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("head", "CoverMesh_head", _cover_sphere_mesh, Vector3(0.003, 0.0, -0.056), Vector3.ZERO, Vector3(0.182, 0.154, 0.204), _cover_mat_primary, _cover_shell_meshes)

	# Upper arms + deltoid caps
	_add_cover_mesh("humerus_r", "CoverMesh_deltoid_r", _cover_sphere_mesh, Vector3(0.002, -0.006, 0.014), Vector3.ZERO, Vector3(0.112, 0.112, 0.118), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("humerus_l", "CoverMesh_deltoid_l", _cover_sphere_mesh, Vector3(0.002, 0.006, 0.014), Vector3.ZERO, Vector3(0.112, 0.112, 0.118), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("humerus_r", "CoverMesh_humerus_r", _cover_limb_mesh, Vector3(0.001, -0.005, 0.144), Vector3(90.0, 0.0, 0.0), Vector3(0.094, 0.285, 0.094), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("humerus_l", "CoverMesh_humerus_l", _cover_limb_mesh, Vector3(0.001, 0.005, 0.144), Vector3(90.0, 0.0, 0.0), Vector3(0.094, 0.285, 0.094), _cover_mat_primary, _cover_shell_meshes)

	# Forearms stopping cleanly at wrist cuff (leaving carpal/metacarpal/5-finger hands 100% open)
	_add_cover_mesh("ulna_r", "CoverMesh_forearm_r", _cover_limb_mesh, Vector3(0.005, 0.014, 0.106), Vector3(90.0, 0.0, 0.0), Vector3(0.078, 0.210, 0.078), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("ulna_l", "CoverMesh_forearm_l", _cover_limb_mesh, Vector3(0.005, -0.014, 0.106), Vector3(90.0, 0.0, 0.0), Vector3(0.078, 0.210, 0.078), _cover_mat_primary, _cover_shell_meshes)

	# Thighs, shins, and feet (foot cover stays strictly above sole z <= 0.006 so grounding at y=0 stays exact)
	_add_cover_mesh("femur_r", "CoverMesh_femur_r", _cover_limb_mesh, Vector3(-0.002, 0.008, 0.200), Vector3(90.0, 0.0, 0.0), Vector3(0.148, 0.405, 0.148), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("femur_l", "CoverMesh_femur_l", _cover_limb_mesh, Vector3(-0.002, -0.008, 0.200), Vector3(90.0, 0.0, 0.0), Vector3(0.148, 0.405, 0.148), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("tibia_r", "CoverMesh_tibia_r", _cover_limb_mesh, Vector3(-0.006, 0.004, 0.204), Vector3(90.0, 0.0, 0.0), Vector3(0.112, 0.375, 0.112), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("tibia_l", "CoverMesh_tibia_l", _cover_limb_mesh, Vector3(-0.006, -0.004, 0.204), Vector3(90.0, 0.0, 0.0), Vector3(0.112, 0.375, 0.112), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("calcn_r", "CoverMesh_foot_r", _cover_sphere_mesh, Vector3(0.090, 0.003, -0.022), Vector3.ZERO, Vector3(0.218, 0.090, 0.052), _cover_mat_primary, _cover_shell_meshes)
	_add_cover_mesh("calcn_l", "CoverMesh_foot_l", _cover_sphere_mesh, Vector3(0.090, -0.003, -0.022), Vector3.ZERO, Vector3(0.218, 0.090, 0.052), _cover_mat_primary, _cover_shell_meshes)

	# --- 2. Structural seam rings, beveled armor plates & visor (for printed_polymer & printed_metal) ---
	_add_cover_mesh("torso", "CoverAccent_chest_plate", _cover_box_mesh, Vector3(0.118, 0.0, -0.270), Vector3.ZERO, Vector3(0.024, 0.205, 0.145), _cover_mat_accent, _cover_accent_meshes)
	_add_cover_mesh("torso", "CoverAccent_waist_ring", _cover_tube_mesh, Vector3(-0.006, 0.0, -0.068), Vector3(90.0, 0.0, 0.0), Vector3(0.194, 0.024, 0.252), _cover_mat_accent, _cover_accent_meshes)
	_add_cover_mesh("head", "CoverAccent_visor", _cover_box_mesh, Vector3(0.088, 0.0, -0.068), Vector3.ZERO, Vector3(0.022, 0.118, 0.036), _cover_mat_visor, _cover_accent_meshes)
	_add_cover_mesh("humerus_r", "CoverAccent_pauldron_r", _cover_box_mesh, Vector3(0.004, 0.044, 0.026), Vector3(0.0, 0.0, -14.0), Vector3(0.098, 0.028, 0.102), _cover_mat_accent, _cover_accent_meshes)
	_add_cover_mesh("humerus_l", "CoverAccent_pauldron_l", _cover_box_mesh, Vector3(0.004, -0.044, 0.026), Vector3(0.0, 0.0, 14.0), Vector3(0.098, 0.028, 0.102), _cover_mat_accent, _cover_accent_meshes)
	_add_cover_mesh("ulna_r", "CoverAccent_wrist_cuff_r", _cover_tube_mesh, Vector3(0.005, 0.014, 0.205), Vector3(90.0, 0.0, 0.0), Vector3(0.068, 0.022, 0.068), _cover_mat_accent, _cover_accent_meshes)
	_add_cover_mesh("ulna_l", "CoverAccent_wrist_cuff_l", _cover_tube_mesh, Vector3(0.005, -0.014, 0.205), Vector3(90.0, 0.0, 0.0), Vector3(0.068, 0.022, 0.068), _cover_mat_accent, _cover_accent_meshes)
	_add_cover_mesh("tibia_r", "CoverAccent_knee_guard_r", _cover_box_mesh, Vector3(0.056, 0.004, 0.026), Vector3.ZERO, Vector3(0.026, 0.076, 0.082), _cover_mat_accent, _cover_accent_meshes)
	_add_cover_mesh("tibia_l", "CoverAccent_knee_guard_l", _cover_box_mesh, Vector3(0.056, -0.004, 0.026), Vector3.ZERO, Vector3(0.026, 0.076, 0.082), _cover_mat_accent, _cover_accent_meshes)

	# --- 3. Subdermal arterial (crimson) & venous (blue-violet) vascular network (for bioprinted_skin) ---
	# Every vessel tube and both endpoints sit strictly inside their parent dermal shell envelope.
	# Torso thoracic/subclavian vessels (strictly inside CoverMesh_torso ellipsoid norm_r2 <= 0.80)
	_add_cover_mesh("torso", "CoverVascularArtery_torso_r", _cover_tube_mesh, Vector3(0.078, 0.052, -0.255), Vector3(90.0, 0.0, 0.0), Vector3(0.009, 0.165, 0.009), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("torso", "CoverVascularArtery_torso_l", _cover_tube_mesh, Vector3(0.078, -0.052, -0.255), Vector3(90.0, 0.0, 0.0), Vector3(0.009, 0.165, 0.009), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("torso", "CoverVascularVein_torso_r", _cover_tube_mesh, Vector3(0.070, 0.074, -0.255), Vector3(90.0, 0.0, 0.0), Vector3(0.008, 0.155, 0.008), _cover_mat_vein, _cover_vascular_vein_meshes)
	_add_cover_mesh("torso", "CoverVascularVein_torso_l", _cover_tube_mesh, Vector3(0.070, -0.074, -0.255), Vector3(90.0, 0.0, 0.0), Vector3(0.008, 0.155, 0.008), _cover_mat_vein, _cover_vascular_vein_meshes)

	# Neck carotid artery + jugular vein (strictly inside CoverMesh_neck center (-0.025, 0, -0.456), r_outer <= 0.034 m)
	_add_cover_mesh("neck", "CoverVascularArtery_neck_r", _cover_tube_mesh, Vector3(-0.005, 0.022, -0.456), Vector3(90.0, 0.0, 0.0), Vector3(0.007, 0.092, 0.007), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("neck", "CoverVascularVein_neck_l", _cover_tube_mesh, Vector3(-0.007, -0.023, -0.456), Vector3(90.0, 0.0, 0.0), Vector3(0.007, 0.092, 0.007), _cover_mat_vein, _cover_vascular_vein_meshes)

	# Upper arm brachial artery + cephalic vein (strictly inside distally tapered CoverMesh_humerus distal_r = 0.0376 m)
	_add_cover_mesh("humerus_r", "CoverVascularArtery_arm_r", _cover_tube_mesh, Vector3(0.025, -0.016, 0.144), Vector3(90.0, 0.0, 0.0), Vector3(0.0065, 0.245, 0.0065), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("humerus_l", "CoverVascularArtery_arm_l", _cover_tube_mesh, Vector3(0.025, 0.016, 0.144), Vector3(90.0, 0.0, 0.0), Vector3(0.0065, 0.245, 0.0065), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("humerus_r", "CoverVascularVein_arm_r", _cover_tube_mesh, Vector3(0.021, 0.011, 0.144), Vector3(90.0, 0.0, 0.0), Vector3(0.0065, 0.240, 0.0065), _cover_mat_vein, _cover_vascular_vein_meshes)
	_add_cover_mesh("humerus_l", "CoverVascularVein_arm_l", _cover_tube_mesh, Vector3(0.021, -0.011, 0.144), Vector3(90.0, 0.0, 0.0), Vector3(0.0065, 0.240, 0.0065), _cover_mat_vein, _cover_vascular_vein_meshes)

	# Forearm radial artery + basilic vein (strictly inside CoverMesh_forearm distal_r = 0.0312 m, stopping before wrist)
	_add_cover_mesh("ulna_r", "CoverVascularArtery_forearm_r", _cover_tube_mesh, Vector3(0.025, 0.006, 0.106), Vector3(90.0, 0.0, 0.0), Vector3(0.0055, 0.178, 0.0055), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("ulna_l", "CoverVascularArtery_forearm_l", _cover_tube_mesh, Vector3(0.025, -0.006, 0.106), Vector3(90.0, 0.0, 0.0), Vector3(0.0055, 0.178, 0.0055), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("ulna_r", "CoverVascularVein_forearm_r", _cover_tube_mesh, Vector3(0.021, 0.028, 0.106), Vector3(90.0, 0.0, 0.0), Vector3(0.0055, 0.178, 0.0055), _cover_mat_vein, _cover_vascular_vein_meshes)
	_add_cover_mesh("ulna_l", "CoverVascularVein_forearm_l", _cover_tube_mesh, Vector3(0.021, -0.028, 0.106), Vector3(90.0, 0.0, 0.0), Vector3(0.0055, 0.178, 0.0055), _cover_mat_vein, _cover_vascular_vein_meshes)

	# Thigh & shin femoral/tibial vessels (strictly inside CoverMesh_femur distal_r = 0.0592 m & CoverMesh_tibia distal_r = 0.0448 m)
	_add_cover_mesh("femur_r", "CoverVascularArtery_femur_r", _cover_tube_mesh, Vector3(0.042, -0.006, 0.200), Vector3(90.0, 0.0, 0.0), Vector3(0.008, 0.355, 0.008), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("femur_l", "CoverVascularArtery_femur_l", _cover_tube_mesh, Vector3(0.042, 0.006, 0.200), Vector3(90.0, 0.0, 0.0), Vector3(0.008, 0.355, 0.008), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("femur_r", "CoverVascularVein_femur_r", _cover_tube_mesh, Vector3(0.036, 0.032, 0.200), Vector3(90.0, 0.0, 0.0), Vector3(0.008, 0.350, 0.008), _cover_mat_vein, _cover_vascular_vein_meshes)
	_add_cover_mesh("femur_l", "CoverVascularVein_femur_l", _cover_tube_mesh, Vector3(0.036, -0.032, 0.200), Vector3(90.0, 0.0, 0.0), Vector3(0.008, 0.350, 0.008), _cover_mat_vein, _cover_vascular_vein_meshes)
	_add_cover_mesh("tibia_r", "CoverVascularArtery_tibia_r", _cover_tube_mesh, Vector3(0.027, -0.006, 0.204), Vector3(90.0, 0.0, 0.0), Vector3(0.0065, 0.325, 0.0065), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("tibia_l", "CoverVascularArtery_tibia_l", _cover_tube_mesh, Vector3(0.027, 0.006, 0.204), Vector3(90.0, 0.0, 0.0), Vector3(0.0065, 0.325, 0.0065), _cover_mat_artery, _cover_vascular_artery_meshes)
	_add_cover_mesh("tibia_r", "CoverVascularVein_tibia_r", _cover_tube_mesh, Vector3(0.021, 0.023, 0.204), Vector3(90.0, 0.0, 0.0), Vector3(0.0065, 0.320, 0.0065), _cover_mat_vein, _cover_vascular_vein_meshes)
	_add_cover_mesh("tibia_l", "CoverVascularVein_tibia_l", _cover_tube_mesh, Vector3(0.021, -0.023, 0.204), Vector3(90.0, 0.0, 0.0), Vector3(0.0065, 0.320, 0.0065), _cover_mat_vein, _cover_vascular_vein_meshes)

	# --- 4. Anagen scalp hair crown mounted on `head` body node ---
	var head_node := get_body_node("head")
	if head_node != null:
		_cover_hair_root = Node3D.new()
		_cover_hair_root.name = "CoverHairCrown"
		_cover_hair_root.position = Vector3(-0.006, 0.0, -0.116)
		_cover_hair_root.visible = false
		head_node.add_child(_cover_hair_root)

		var hair_specs := [
			["CoverHair_Cap", Vector3(-0.002, 0.0, -0.004), Vector3.ZERO, Vector3(0.194, 0.166, 0.114), 0],
			["CoverHair_Occiput", Vector3(-0.054, 0.0, 0.036), Vector3.ZERO, Vector3(0.106, 0.160, 0.132), 0],
			["CoverHair_Fringe", Vector3(0.052, 0.006, -0.016), Vector3(0.0, 12.0, -16.0), Vector3(0.108, 0.144, 0.054), 0],
			["CoverHair_TempleR", Vector3(-0.010, 0.074, 0.022), Vector3.ZERO, Vector3(0.122, 0.042, 0.094), 1],
			["CoverHair_TempleL", Vector3(-0.010, -0.074, 0.022), Vector3.ZERO, Vector3(0.122, 0.042, 0.094), 1],
			["CoverHair_CrownVolume", Vector3(0.004, -0.006, -0.034), Vector3.ZERO, Vector3(0.166, 0.150, 0.068), 2],
		]
		for hs in hair_specs:
			var hmi := MeshInstance3D.new()
			hmi.name = str(hs[0])
			hmi.mesh = _cover_sphere_mesh
			hmi.position = hs[1] as Vector3
			hmi.rotation_degrees = hs[2] as Vector3
			hmi.scale = hs[3] as Vector3
			hmi.material_override = _cover_mat_hair
			hmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_cover_hair_root.add_child(hmi)
			_cover_hair_meshes.append(hmi)
			var tier_lvl := int(hs[4])
			if tier_lvl == 1:
				_cover_hair_tier_mid.append(hmi)
			elif tier_lvl == 2:
				_cover_hair_tier_full.append(hmi)


func _apply_covering_visual_mode() -> void:
	var mode := _active_covering_id
	var op := clampf(_covering_opacity, 0.0, 1.0)
	var is_opaque := op >= 0.99

	var show_shells := (mode != "none") and (op > 0.02)
	var show_accents := (mode == "printed_polymer" or mode == "printed_metal") and (op > 0.02)
	var show_vascular := (mode == "bioprinted_skin") and (op > 0.02) and (not is_opaque)

	if mode == "printed_polymer":
		var base_col := Color.html("#3a434f")
		_cover_mat_primary.albedo_color = Color(base_col.r, base_col.g, base_col.b, 1.0 if is_opaque else op)
		_cover_mat_primary.roughness = 0.62
		_cover_mat_primary.metallic = 0.08
		_cover_mat_primary.emission_enabled = false
		_cover_mat_primary.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if is_opaque else BaseMaterial3D.TRANSPARENCY_ALPHA

		var seam_col := Color.html("#28d8f0")
		_cover_mat_accent.albedo_color = Color(seam_col.r, seam_col.g, seam_col.b, 1.0 if is_opaque else maxf(op, 0.25))
		_cover_mat_accent.roughness = 0.34
		_cover_mat_accent.metallic = 0.20
		_cover_mat_accent.emission_enabled = true
		_cover_mat_accent.emission = seam_col
		_cover_mat_accent.emission_energy_multiplier = 0.65
		_cover_mat_accent.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if is_opaque else BaseMaterial3D.TRANSPARENCY_ALPHA

		_cover_mat_visor.albedo_color = Color(0.08, 0.15, 0.22, 1.0 if is_opaque else maxf(op, 0.35))
		_cover_mat_visor.emission = Color.html("#28d8f0")
		_cover_mat_visor.emission_energy_multiplier = 0.75
		_cover_mat_visor.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if is_opaque else BaseMaterial3D.TRANSPARENCY_ALPHA

	elif mode == "printed_metal":
		var ti_col := Color.html("#98a5b4")
		_cover_mat_primary.albedo_color = Color(ti_col.r, ti_col.g, ti_col.b, 1.0 if is_opaque else op)
		_cover_mat_primary.roughness = 0.28
		_cover_mat_primary.metallic = 0.82
		_cover_mat_primary.emission_enabled = false
		_cover_mat_primary.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if is_opaque else BaseMaterial3D.TRANSPARENCY_ALPHA

		var armor_trim := Color.html("#e89e2e")
		_cover_mat_accent.albedo_color = Color(armor_trim.r, armor_trim.g, armor_trim.b, 1.0 if is_opaque else maxf(op, 0.25))
		_cover_mat_accent.roughness = 0.26
		_cover_mat_accent.metallic = 0.72
		_cover_mat_accent.emission_enabled = true
		_cover_mat_accent.emission = armor_trim
		_cover_mat_accent.emission_energy_multiplier = 0.85
		_cover_mat_accent.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if is_opaque else BaseMaterial3D.TRANSPARENCY_ALPHA

		_cover_mat_visor.albedo_color = Color(0.10, 0.13, 0.18, 1.0 if is_opaque else maxf(op, 0.35))
		_cover_mat_visor.emission = Color.html("#f0a830")
		_cover_mat_visor.emission_energy_multiplier = 0.90
		_cover_mat_visor.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if is_opaque else BaseMaterial3D.TRANSPARENCY_ALPHA

	elif mode == "bioprinted_skin":
		var perf_pct := _get_sanitized_skin_metric("vascular_perfusion_pct", DEFAULT_VASCULAR_PERFUSION_PCT, 0.0, 100.0)
		var perf_t := clampf(perf_pct / 100.0, 0.0, 1.0)

		# Pale cool dermis at low perfusion -> warm living anatomical skin at high perfusion
		var pale_skin := Color(0.74, 0.68, 0.64)
		var warm_skin := Color(0.86, 0.68, 0.57)
		var dermis := pale_skin.lerp(warm_skin, perf_t)
		_cover_mat_primary.albedo_color = Color(dermis.r, dermis.g, dermis.b, 1.0 if is_opaque else op)
		_cover_mat_primary.roughness = 0.52
		_cover_mat_primary.metallic = 0.02
		_cover_mat_primary.emission_enabled = false
		_cover_mat_primary.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED if is_opaque else BaseMaterial3D.TRANSPARENCY_ALPHA

		# Subdermal arterial (warm crimson) and venous (deep blue-violet) capillary vitality
		var art_low := Color(0.45, 0.26, 0.28)
		var art_high := Color(0.90, 0.14, 0.18)
		var art_col := art_low.lerp(art_high, perf_t)
		_cover_mat_artery.albedo_color = Color(art_col.r, art_col.g, art_col.b, 1.0)
		_cover_mat_artery.emission_enabled = true
		_cover_mat_artery.emission = art_col
		_cover_mat_artery.emission_energy_multiplier = lerpf(0.05, 0.45, perf_t)

		var vein_low := Color(0.32, 0.34, 0.42)
		var vein_high := Color(0.20, 0.28, 0.80)
		var vein_col := vein_low.lerp(vein_high, perf_t)
		_cover_mat_vein.albedo_color = Color(vein_col.r, vein_col.g, vein_col.b, 1.0)
		_cover_mat_vein.emission_enabled = true
		_cover_mat_vein.emission = vein_col
		_cover_mat_vein.emission_energy_multiplier = lerpf(0.03, 0.30, perf_t)

	var shadow_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if (show_shells and is_opaque) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for mi in _cover_shell_meshes:
		if mi != null and is_instance_valid(mi):
			mi.visible = show_shells
			mi.cast_shadow = shadow_mode
	for mi in _cover_accent_meshes:
		if mi != null and is_instance_valid(mi):
			mi.visible = show_accents
	for mi in _cover_vascular_artery_meshes:
		if mi != null and is_instance_valid(mi):
			mi.visible = show_vascular
	for mi in _cover_vascular_vein_meshes:
		if mi != null and is_instance_valid(mi):
			mi.visible = show_vascular

	# Anagen scalp hair crown visibility & fullness scaling from hair_follicle_density_per_cm2
	if _cover_hair_root != null and is_instance_valid(_cover_hair_root):
		if mode != "bioprinted_skin":
			_cover_hair_root.visible = false
		else:
			var density := _get_sanitized_skin_metric("hair_follicle_density_per_cm2", DEFAULT_HAIR_FOLLICLE_DENSITY, 0.0, 180.0)
			if density <= HAIR_VISIBLE_THRESHOLD_PER_CM2 or op <= 0.02:
				_cover_hair_root.visible = false
			else:
				_cover_hair_root.visible = true
				var norm_d := clampf((density - HAIR_VISIBLE_THRESHOLD_PER_CM2) / (180.0 - HAIR_VISIBLE_THRESHOLD_PER_CM2), 0.0, 1.0)
				var s_xy := lerpf(0.78, 1.14, norm_d)
				var s_z := lerpf(0.74, 1.18, norm_d)
				_cover_hair_root.scale = Vector3(s_xy, s_xy, s_z)
				for hmi in _cover_hair_meshes:
					if hmi != null and is_instance_valid(hmi):
						hmi.visible = true
				for mid_mi in _cover_hair_tier_mid:
					if mid_mi != null and is_instance_valid(mid_mi):
						mid_mi.visible = density >= 55.0
				for full_mi in _cover_hair_tier_full:
					if full_mi != null and is_instance_valid(full_mi):
						full_mi.visible = density >= 100.0
				_apply_hair_pigment_visual()

	apply_iris_pigment_visual()


## Returns the sternum front anchor in AnthroRig local coordinates so RobotVisual3D
## can seat StatusLedMesh flush on the torso sternum every frame.
func get_sternum_local_pos() -> Vector3:
	if _axis_root == null:
		return Vector3(0.0, 1.35, -0.05)
	var torso_bid := int(_body_id_by_name.get("torso", -1))
	if torso_bid <= 0 or torso_bid >= _body_nodes.size() or _body_nodes[torso_bid] == null:
		return Vector3(0.0, 1.35, -0.05)
	var torso_node: Node3D = _body_nodes[torso_bid]
	return _axis_root.transform * (torso_node.transform * STERNUM_TORSO_GLB_POS)


## Returns standing/current combined AABB across active bone LOD meshes in AnthroRig local space.
func compute_local_bones_aabb() -> AABB:
	var lod_list: Array = _lod_meshes_by_tier[clampi(active_bone_lod, 0, 2)]
	var combined := AABB()
	var has_any := false
	var axis_xf := _axis_root.transform if _axis_root != null else Transform3D.IDENTITY
	for mi_var in lod_list:
		var mi := mi_var as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var pnode := mi.get_parent() as Node3D
		if pnode == null:
			continue
		var xf := axis_xf * pnode.transform * mi.transform
		var local_bb := mi.mesh.get_aabb()
		for ix in [0.0, 1.0]:
			for iy in [0.0, 1.0]:
				for iz in [0.0, 1.0]:
					var pt := xf * (local_bb.position + Vector3(local_bb.size.x * ix, local_bb.size.y * iy, local_bb.size.z * iz))
					if not has_any:
						combined = AABB(pt, Vector3.ZERO)
						has_any = true
					else:
						combined = combined.expand(pt)
	return combined


func _maybe_refresh_muscles_if_visible() -> void:
	if _is_built and not _last_body_xpos.is_empty() and ((not is_inside_tree()) or is_visible_in_tree()):
		refresh_muscles_now()


func apply_quality_tier(tier: String) -> int:
	active_quality_tier = normalize_quality_tier(tier)
	if active_quality_tier == "high":
		active_bone_lod = 0
	elif active_quality_tier == "medium":
		active_bone_lod = 1
	else:
		active_bone_lod = 2

	var updated := 0
	for lod_idx in range(3):
		var show_this := (lod_idx == active_bone_lod)
		var arr: Array = _lod_meshes_by_tier[lod_idx]
		for mi_var in arr:
			var mi := mi_var as MeshInstance3D
			if mi != null and is_instance_valid(mi):
				mi.visible = show_this
				updated += 1

	_muscle_dirty = true
	_maybe_refresh_muscles_if_visible()
	return updated


func set_anthro_view_mode(mode: String) -> String:
	active_view_mode = normalize_view_mode(mode)
	_apply_bone_view_mode_styling()
	_muscle_dirty = true
	_maybe_refresh_muscles_if_visible()
	return active_view_mode


func _apply_bone_view_mode_styling() -> void:
	if _mat_titanium == null or _mat_carbon == null:
		return
	var is_muscle_focus := (active_view_mode == "muscles")
	var base_ti := Color.html("#565e68") if str(installed_parts.get("chassis", "")) == "chassis_carbon_agile" else Color.html("#c6ced6")
	var base_cb := Color.html("#262b32") if str(installed_parts.get("chassis", "")) == "chassis_carbon_agile" else Color.html("#343a42")
	if is_muscle_focus:
		_mat_titanium.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat_carbon.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat_titanium.albedo_color = Color(base_ti.r * 0.65, base_ti.g * 0.65, base_ti.b * 0.65, 0.36)
		_mat_carbon.albedo_color = Color(base_cb.r * 0.65, base_cb.g * 0.65, base_cb.b * 0.65, 0.36)
	else:
		_mat_titanium.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		_mat_carbon.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		_mat_titanium.albedo_color = base_ti
		_mat_carbon.albedo_color = base_cb


func apply_installed_parts(parts: Dictionary) -> void:
	if not parts.is_empty():
		for k in parts.keys():
			installed_parts[str(k)] = str(parts[k])

	# 1. chassis -> stealth carbon-titanium vs brushed Ti-6Al-4V
	var chassis_id := str(installed_parts.get("chassis", "chassis_humanoid_std"))
	if _mat_titanium != null:
		if chassis_id == "chassis_carbon_agile":
			_mat_titanium.metallic = 0.62
			_mat_titanium.roughness = 0.36
		else:
			_mat_titanium.metallic = 0.86
			_mat_titanium.roughness = 0.28
	_apply_bone_view_mode_styling()

	# 2. arm -> muscle bundle thickness & actuator fiber tint
	var arm_id := str(installed_parts.get("arm", "arm_utility_6dof"))
	if arm_id == "arm_heavy_actuator":
		_arm_radius_scale = 1.25
		_arm_tint = Color.html("#d96b38")
		_arm_tint_blend = 0.42
	elif arm_id == "arm_precision_micro":
		_arm_radius_scale = 0.82
		_arm_tint = Color.html("#32c5d8")
		_arm_tint_blend = 0.48
	else:
		_arm_radius_scale = 1.0
		_arm_tint = Color.WHITE
		_arm_tint_blend = 0.0

	# 3. gripper -> hand/forearm finger-flexor muscle & tendon tint
	var gripper_id := str(installed_parts.get("gripper", "gripper_parallel_std"))
	if gripper_id == "gripper_dexterous_5f":
		_gripper_tint = Color.html("#22c7b8")
		_gripper_tint_blend = 0.55
	elif gripper_id == "gripper_heavy_clamp":
		_gripper_tint = Color.html("#e89a28")
		_gripper_tint_blend = 0.55
	else:
		_gripper_tint = Color.WHITE
		_gripper_tint_blend = 0.0

	# 4. battery_pack -> ribcage energy core size & glow color
	var bat_id := str(installed_parts.get("battery_pack", "battery_pack_1200wh"))
	if _battery_core_mesh != null:
		var is_2400 := (bat_id == "battery_pack_2400wh")
		_battery_core_mesh.scale = Vector3(1.32, 1.28, 1.32) if is_2400 else Vector3.ONE
		if _battery_core_mesh.material_override is StandardMaterial3D:
			var bmat := _battery_core_mesh.material_override as StandardMaterial3D
			bmat.albedo_color = Color.html("#1a66c4") if is_2400 else Color.html("#1e8a5c")
			bmat.emission_enabled = true
			bmat.emission = Color(0.20, 0.72, 1.0) if is_2400 else Color(0.16, 0.88, 0.56)
			bmat.emission_energy_multiplier = 1.65 if is_2400 else 1.05

	# 5. sensor_head -> LiDAR crown ring visibility on skull
	var head_id := str(installed_parts.get("sensor_head", "sensor_head_rgb_imu"))
	if _lidar_crown_mesh != null:
		_lidar_crown_mesh.visible = (head_id == "sensor_head_lidar_bio")

	# 6. tool_mount -> right forearm utility pod tint & visibility
	var tool_id := str(installed_parts.get("tool_mount", ""))
	if _tool_pod_mesh != null:
		_tool_pod_mesh.visible = not tool_id.is_empty()
		var is_diag := (tool_id == "tool_mount_diagnostics")
		if _tool_pod_mesh.material_override is StandardMaterial3D:
			var tmat := _tool_pod_mesh.material_override as StandardMaterial3D
			tmat.albedo_color = Color.html("#c49a38") if is_diag else Color.html("#5ab890")
			tmat.emission_enabled = true
			tmat.emission = Color(0.98, 0.72, 0.20) if is_diag else Color(0.28, 0.92, 0.68)
			tmat.emission_energy_multiplier = 0.85 if is_diag else 0.60

	_muscle_dirty = true
	_maybe_refresh_muscles_if_visible()


## Task-5-ready hook: accept MuJoCo-frame wrap polylines per tendon from mujoco-worker.js,
## or clear back to kinematic straight-line site routing when null or empty.
func set_exact_tendon_wrap_points(wrap_points_by_tendon: Variant, refresh_now: bool = true) -> void:
	_exact_wrap_points_by_tendon.clear()
	if wrap_points_by_tendon is Dictionary and not (wrap_points_by_tendon as Dictionary).is_empty():
		var src := wrap_points_by_tendon as Dictionary
		for tname_var in src.keys():
			var pts_raw: Variant = src[tname_var]
			if not (pts_raw is Array):
				continue
			var pts_out: Array[Vector3] = []
			for p_var in (pts_raw as Array):
				if p_var is Vector3:
					pts_out.append(p_var as Vector3)
				elif p_var is Array and (p_var as Array).size() == 3:
					var pa := p_var as Array
					pts_out.append(Vector3(float(pa[0]), float(pa[1]), float(pa[2])))
			if pts_out.size() >= 2:
				_exact_wrap_points_by_tendon[str(tname_var)] = pts_out
	_muscle_dirty = true
	if refresh_now:
		_maybe_refresh_muscles_if_visible()


func is_exact_wrap_mode_active() -> bool:
	return not _exact_wrap_points_by_tendon.is_empty()


## Task-5-ready hook: override muscle activations from MuJoCo physics (or pass null for kinematic activation).
func set_muscle_activations(activations: Variant, refresh_now: bool = true) -> void:
	ensure_static_data_loaded()
	if activations == null:
		_use_external_activations = false
		_muscle_dirty = true
		if refresh_now:
			_maybe_refresh_muscles_if_visible()
		return
	var n_m := _muscles.size()
	_external_activations.resize(n_m)
	if activations is PackedFloat32Array:
		var a32 := activations as PackedFloat32Array
		for i in range(n_m):
			_external_activations[i] = clampf(a32[i] if i < a32.size() else 0.12, 0.0, 1.0)
		_use_external_activations = true
	elif activations is Array:
		var arr := activations as Array
		for i in range(n_m):
			_external_activations[i] = clampf(float(arr[i]) if i < arr.size() else 0.12, 0.0, 1.0)
		_use_external_activations = true
	else:
		_use_external_activations = false
	_muscle_dirty = true
	if refresh_now:
		_maybe_refresh_muscles_if_visible()


## Applies a 129-element MuJoCo qpos directly to all 103 non-world body nodes via C = R_x(-90 deg).
func apply_qpos(
	qpos_in: Variant,
	force_refresh_muscles: bool = true,
	dt_for_activation: float = 0.0,
	run_couplings: bool = true
) -> Dictionary:
	if not _is_built:
		setup(active_quality_tier, active_view_mode)
	var fk := compute_fk_mujoco(qpos_in, run_couplings)
	_current_qpos = fk["qpos"] as PackedFloat64Array
	_last_body_xpos = fk["xpos"] as Array[Vector3]
	_last_body_xquat = fk["xquat"] as Array[Quaternion]

	for bid in range(1, _body_count):
		var bnode := _body_nodes[bid]
		if bnode != null:
			var pg := mujoco_pos_to_glb(_last_body_xpos[bid])
			var qg := mujoco_quat_to_glb(_last_body_xquat[bid])
			bnode.transform = Transform3D(Basis(qg), pg)

	_sites_dirty = true
	if dt_for_activation > 0.0 and is_finite(dt_for_activation):
		_pending_activation_dt += dt_for_activation

	if force_refresh_muscles:
		_muscle_dirty = true
		_maybe_refresh_muscles_if_visible()
	return fk


func _update_site_cache_and_activations(dt: float) -> void:
	var nsite := _site_body_ids.size()
	if _site_world_cache_m.size() != nsite:
		_site_world_cache_m.resize(nsite)
	for sid in range(nsite):
		var bid := _site_body_ids[sid]
		_site_world_cache_m[sid] = _last_body_xpos[bid] + _last_body_xquat[bid] * _site_local_pos[sid]

	var n_m := _muscles.size()
	if _use_external_activations and _external_activations.size() == n_m:
		return

	var can_diff := _has_prev_lengths and dt > 1e-4 and is_finite(dt)
	var smooth_alpha := clampf(dt * 12.0, 0.0, 1.0) if can_diff else 1.0
	for i in range(n_m):
		var m: Dictionary = _muscles[i]
		var sids: PackedInt32Array = m["site_ids"]
		var path_len := 0.0
		var scount := sids.size()
		for k in range(scount - 1):
			path_len += _site_world_cache_m[sids[k]].distance_to(_site_world_cache_m[sids[k + 1]])
		if can_diff:
			var dl_dt := (path_len - _prev_muscle_lengths[i]) / dt
			var target_act := clampf(0.12 + 2.5 * maxf(0.0, -dl_dt), 0.0, 1.0)
			_muscle_activations[i] = lerpf(_muscle_activations[i], target_act, smooth_alpha)
		elif not _has_prev_lengths:
			_muscle_activations[i] = 0.12
		_prev_muscle_lengths[i] = path_len
	_has_prev_lengths = true


func refresh_muscles_now() -> void:
	if not _is_built or _last_body_xpos.is_empty():
		return
	if _sites_dirty:
		_update_site_cache_and_activations(_pending_activation_dt)
		_sites_dirty = false
		_pending_activation_dt = 0.0
	_muscle_dirty = false
	_muscle_update_accum = 0.0
	_muscle_refresh_count += 1
	_rebuild_muscle_tendon_multimesh()
	_rebuild_joint_caps_multimesh()


func _rebuild_muscle_tendon_multimesh() -> void:
	if _muscle_mm == null or _muscle_mm_instance == null:
		return

	if active_view_mode == "bones":
		_muscle_mm_instance.visible = false
		_muscle_mm.visible_instance_count = 0
		if _muscle_batch_instance != null:
			_muscle_batch_instance.visible = false
		_last_active_muscle_count = 0
		_last_muscle_instance_count = 0
		_last_belly_instance_count = 0
		_last_tendon_instance_count = 0
		return

	_muscle_mm_instance.visible = not _use_web_batch_mesh
	if _muscle_batch_instance != null:
		_muscle_batch_instance.visible = _use_web_batch_mesh
	var draw_belly := (active_view_mode == "all" or active_view_mode == "muscles")
	var draw_tendons := (active_view_mode == "all" or active_view_mode == "tendons")
	var split_high := (active_quality_tier == "high") or (active_view_mode == "muscles") or (active_view_mode == "tendons")

	var indices: PackedInt32Array
	if active_quality_tier == "low":
		indices = _top64_muscle_indices
	else:
		indices = PackedInt32Array()
		indices.resize(_muscles.size())
		for i in range(_muscles.size()):
			indices[i] = i

	_last_active_muscle_count = indices.size()

	# First pass: collect segment records (p0_glb, p1_glb, radius, color, is_belly)
	# Pre-size flat float buffer generously and trim/copy once to avoid per-instance API calls.
	var cap_instances := indices.size() * 4 + 64
	if active_quality_tier != "low":
		cap_instances = 3200
	if _mm_buffer.size() < cap_instances * 16:
		_mm_buffer.resize(cap_instances * 16)

	var inst_idx := 0
	var belly_cnt := 0
	var tendon_cnt := 0
	var has_wraps := not _exact_wrap_points_by_tendon.is_empty()

	var base_tendon_col := Color(0.84, 0.88, 0.93, 1.0)
	var rest_belly_col := Color(0.56, 0.14, 0.13, 1.0)
	var hot_belly_col := Color(1.0, 0.56, 0.14, 1.0)

	for m_loop in range(indices.size()):
		var mi := indices[m_loop]
		var m: Dictionary = _muscles[mi]
		var tname: String = m["tendon"]
		var raw_act := _external_activations[mi] if (_use_external_activations and mi < _external_activations.size()) else _muscle_activations[mi]
		var act := clampf(raw_act, 0.0, 1.0)
		var base_r: float = float(m["base_radius"])
		var is_arm: bool = bool(m["is_arm"])
		var is_gripper: bool = bool(m["is_gripper"])

		if is_arm:
			base_r *= _arm_radius_scale

		var r_belly := base_r * (1.0 + 0.14 * act)
		var r_tendon := clampf(base_r * 0.42, 0.0011, 0.0030)

		var belly_col := rest_belly_col.lerp(hot_belly_col, act)
		if is_arm and _arm_tint_blend > 0.001:
			belly_col = belly_col.lerp(_arm_tint, _arm_tint_blend)
		if is_gripper and _gripper_tint_blend > 0.001:
			belly_col = belly_col.lerp(_gripper_tint, _gripper_tint_blend)
		var tendon_col := base_tendon_col
		if is_gripper and _gripper_tint_blend > 0.001:
			tendon_col = base_tendon_col.lerp(_gripper_tint, _gripper_tint_blend * 0.65)

		# Gather ordered polyline points in GLB space
		var pts: Array[Vector3] = []
		if has_wraps and _exact_wrap_points_by_tendon.has(tname):
			var wpts: Array = _exact_wrap_points_by_tendon[tname]
			for wp in wpts:
				pts.append(mujoco_pos_to_glb(wp as Vector3))
		else:
			var sids: PackedInt32Array = m["site_ids"]
			for k in range(sids.size()):
				pts.append(mujoco_pos_to_glb(_site_world_cache_m[sids[k]]))

		var npts := pts.size()
		if npts < 2:
			continue

		if not split_high:
			# Medium/Low "all" mode: 1 crisp segment per site-to-site span (ends subtle tendon tint if >= 3 spans)
			var nsegs := npts - 1
			for k in range(nsegs):
				var is_end_tendon := (nsegs >= 3) and (k == 0 or k == nsegs - 1)
				var col := tendon_col if is_end_tendon else belly_col
				var rad := r_tendon if is_end_tendon else r_belly
				if (inst_idx + 1) * 16 > _mm_buffer.size():
					_mm_buffer.resize((inst_idx + 256) * 16)
				if _write_segment_to_buffer(_mm_buffer, inst_idx * 16, pts[k], pts[k + 1], rad, col):
					inst_idx += 1
					if is_end_tendon:
						tendon_cnt += 1
					else:
						belly_cnt += 1
		else:
			# High quality (or dedicated muscles/tendons view): exact arc-length split into
			# [0.0..0.20] UHMWPE tendon, [0.20..0.80] artificial-muscle belly, [0.80..1.0] UHMWPE tendon!
			var cum: PackedFloat32Array = PackedFloat32Array()
			cum.resize(npts)
			cum[0] = 0.0
			for k in range(1, npts):
				cum[k] = cum[k - 1] + pts[k - 1].distance_to(pts[k])
			var total_l := cum[npts - 1]
			if total_l < 1e-5:
				continue
			var s_lo := total_l * 0.20
			var s_hi := total_l * 0.80

			for k in range(npts - 1):
				var a := cum[k]
				var b := cum[k + 1]
				var seg_l := b - a
				if seg_l < 1e-6:
					continue
				var pa := pts[k]
				var pb := pts[k + 1]
				var inv_l := 1.0 / seg_l

				# Cut points inside (a, b)
				var cuts: Array[float] = [a]
				if s_lo > a + 1e-6 and s_lo < b - 1e-6:
					cuts.append(s_lo)
				if s_hi > a + 1e-6 and s_hi < b - 1e-6:
					cuts.append(s_hi)
				cuts.append(b)

				for c_idx in range(cuts.size() - 1):
					var ca := cuts[c_idx]
					var cb := cuts[c_idx + 1]
					var mid := 0.5 * (ca + cb)
					var is_belly_sub := (mid >= s_lo and mid <= s_hi)
					if is_belly_sub and not draw_belly:
						continue
					if (not is_belly_sub) and not draw_tendons:
						continue
					var t0 := (ca - a) * inv_l
					var t1 := (cb - a) * inv_l
					var sp0 := pa.lerp(pb, t0)
					var sp1 := pa.lerp(pb, t1)
					var col := belly_col if is_belly_sub else tendon_col
					var rad := r_belly if is_belly_sub else r_tendon
					if (inst_idx + 1) * 16 > _mm_buffer.size():
						_mm_buffer.resize((inst_idx + 256) * 16)
					if _write_segment_to_buffer(_mm_buffer, inst_idx * 16, sp0, sp1, rad, col):
						inst_idx += 1
						if is_belly_sub:
							belly_cnt += 1
						else:
							tendon_cnt += 1

	# Add the 8 non-muscle UHMWPE shoulder stabilization ligaments on high quality or tendons view
	if draw_tendons and (active_quality_tier == "high" or active_view_mode == "tendons"):
		for lig in _ligament_tendons:
			var lig_tname: String = str(lig.get("tendon", ""))
			var lig_pts: Array[Vector3] = []
			if has_wraps and _exact_wrap_points_by_tendon.has(lig_tname):
				var lwpts: Array = _exact_wrap_points_by_tendon[lig_tname]
				for wp in lwpts:
					lig_pts.append(mujoco_pos_to_glb(wp as Vector3))
			else:
				var sids: PackedInt32Array = lig["site_ids"]
				for k in range(sids.size()):
					lig_pts.append(mujoco_pos_to_glb(_site_world_cache_m[sids[k]]))
			for k in range(lig_pts.size() - 1):
				if (inst_idx + 1) * 16 > _mm_buffer.size():
					_mm_buffer.resize((inst_idx + 64) * 16)
				if _write_segment_to_buffer(_mm_buffer, inst_idx * 16, lig_pts[k], lig_pts[k + 1], 0.0020, base_tendon_col):
					inst_idx += 1
					tendon_cnt += 1

	_last_muscle_instance_count = inst_idx
	_last_belly_instance_count = belly_cnt
	_last_tendon_instance_count = tendon_cnt

	if _use_web_batch_mesh and _muscle_batch_instance != null and _muscle_batch_mesh != null:
		_muscle_mm_instance.visible = false
		_muscle_batch_instance.visible = inst_idx > 0
		if inst_idx > 0:
			build_batched_tubes_mesh_into(_muscle_batch_mesh, _mm_buffer, inst_idx, 4)
		else:
			_muscle_batch_mesh.clear_surfaces()
		return

	if _muscle_mm.instance_count != inst_idx:
		_muscle_mm.instance_count = inst_idx
	if inst_idx > 0:
		var upload := _mm_buffer.slice(0, inst_idx * 16)
		_muscle_mm.buffer = upload
		_muscle_mm.visible_instance_count = inst_idx
	else:
		_muscle_mm.visible_instance_count = 0


func _rebuild_joint_caps_multimesh() -> void:
	if _joint_caps_mm == null or _joint_caps_mm_instance == null:
		return
	if active_quality_tier == "low":
		_joint_caps_mm_instance.visible = false
		_joint_caps_mm.visible_instance_count = 0
		if _joint_caps_batch_instance != null:
			_joint_caps_batch_instance.visible = false
		_last_joint_cap_count = 0
		return

	var count := _joint_cap_defs.size()
	if _caps_buffer.size() < count * 16:
		_caps_buffer.resize(count * 16)

	var ceramic_col := Color(0.82, 0.80, 0.75, 1.0)
	var peek_col := Color(0.28, 0.32, 0.38, 1.0)
	var written := 0

	for i in range(count):
		var cdef: Dictionary = _joint_cap_defs[i]
		var bid := int(cdef["body_id"])
		var b_pos: Vector3 = _last_body_xpos[bid]
		var b_quat: Quaternion = _last_body_xquat[bid]
		var w_center_m := b_pos + b_quat * (cdef["local_pos"] as Vector3)
		var w_axis_m := (b_quat * (cdef["local_axis"] as Vector3)).normalized()
		var half_l := float(cdef["length"]) * 0.5
		var p0 := mujoco_pos_to_glb(w_center_m - w_axis_m * half_l)
		var p1 := mujoco_pos_to_glb(w_center_m + w_axis_m * half_l)
		var col := peek_col if bool(cdef["is_collar"]) else ceramic_col
		if _write_segment_to_buffer(_caps_buffer, written * 16, p0, p1, float(cdef["radius"]), col):
			written += 1

	_last_joint_cap_count = written
	if _use_web_batch_mesh and _joint_caps_batch_instance != null and _joint_caps_batch_mesh != null:
		_joint_caps_mm_instance.visible = false
		_joint_caps_batch_instance.visible = written > 0
		if written > 0:
			build_batched_tubes_mesh_into(_joint_caps_batch_mesh, _caps_buffer, written, 6)
		else:
			_joint_caps_batch_mesh.clear_surfaces()
		return

	if _joint_caps_mm.instance_count != written:
		_joint_caps_mm.instance_count = written
	_joint_caps_mm_instance.visible = written > 0
	if written > 0:
		_joint_caps_mm.buffer = _caps_buffer.slice(0, written * 16) if _caps_buffer.size() != written * 16 else _caps_buffer
	_joint_caps_mm.visible_instance_count = written


## Packs N tube segments from a flat 16-float-per-instance buffer into a single indexed
## ArrayMesh with Godot 4 CW outward winding and explicit per-vertex COLOR_0 (1 draw call).
static func build_batched_tubes_mesh_into(
	mesh: ArrayMesh,
	buf: PackedFloat32Array,
	count: int,
	sides: int = 4
) -> ArrayMesh:
	if mesh == null:
		mesh = ArrayMesh.new()
	mesh.clear_surfaces()
	var safe_count := mini(count, buf.size() / 16)
	if safe_count <= 0 or sides < 3:
		return mesh

	var cos_tbl := PackedFloat32Array()
	var sin_tbl := PackedFloat32Array()
	cos_tbl.resize(sides)
	sin_tbl.resize(sides)
	var step := TAU / float(sides)
	for s in range(sides):
		var ang := step * float(s)
		cos_tbl[s] = cos(ang)
		sin_tbl[s] = sin(ang)

	var verts_per_seg := sides * 2
	var idxs_per_seg := sides * 6
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idxs := PackedInt32Array()
	verts.resize(safe_count * verts_per_seg)
	norms.resize(safe_count * verts_per_seg)
	cols.resize(safe_count * verts_per_seg)
	idxs.resize(safe_count * idxs_per_seg)

	var written_segs := 0
	for i in range(safe_count):
		var o := i * 16
		var bx := Vector3(buf[o + 0], buf[o + 4], buf[o + 8])
		var by := Vector3(buf[o + 1], buf[o + 5], buf[o + 9])
		var bz := Vector3(buf[o + 2], buf[o + 6], buf[o + 10])
		var orig := Vector3(buf[o + 3], buf[o + 7], buf[o + 11])
		var col := Color(buf[o + 12], buf[o + 13], buf[o + 14], buf[o + 15])

		if (
			not bx.is_finite()
			or not by.is_finite()
			or not bz.is_finite()
			or not orig.is_finite()
			or not is_finite(col.r)
			or not is_finite(col.g)
			or not is_finite(col.b)
			or not is_finite(col.a)
		):
			continue
		if bx.length_squared() < 1e-12 or by.length_squared() < 1e-12 or bz.length_squared() < 1e-12:
			continue

		var dx := bx.normalized()
		var dz := bz.normalized()
		var half_by := by * 0.5
		var bot_orig := orig - half_by
		var top_orig := orig + half_by
		var vb := written_segs * verts_per_seg
		var ib := written_segs * idxs_per_seg

		for s in range(sides):
			var cs := cos_tbl[s]
			var sn := sin_tbl[s]
			var radial := bx * cs + bz * sn
			var raw_nrm := dx * cs + dz * sn
			var nrm := raw_nrm.normalized() if raw_nrm.length_squared() >= 1e-12 else Vector3.UP
			verts[vb + s] = bot_orig + radial
			norms[vb + s] = nrm
			cols[vb + s] = col
			verts[vb + sides + s] = top_orig + radial
			norms[vb + sides + s] = nrm
			cols[vb + sides + s] = col

			var s_next := (s + 1) % sides
			var b0 := vb + s
			var b1 := vb + s_next
			var t0 := vb + sides + s
			var t1 := vb + sides + s_next
			var io := ib + s * 6
			# Godot 4 CW outward front-face winding (matching _build_unit_cylinder_mesh)
			idxs[io + 0] = b0
			idxs[io + 1] = t1
			idxs[io + 2] = t0
			idxs[io + 3] = b0
			idxs[io + 4] = b1
			idxs[io + 5] = t1

		written_segs += 1

	if written_segs <= 0:
		return mesh
	if written_segs < safe_count:
		verts.resize(written_segs * verts_per_seg)
		norms.resize(written_segs * verts_per_seg)
		cols.resize(written_segs * verts_per_seg)
		idxs.resize(written_segs * idxs_per_seg)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idxs
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _write_segment_to_buffer(
	buf: PackedFloat32Array,
	offset: int,
	p0: Vector3,
	p1: Vector3,
	radius: float,
	col: Color
) -> bool:
	if offset < 0 or offset + 16 > buf.size():
		return false
	if not is_finite(radius) or radius <= 1e-6:
		return false
	if not p0.is_finite() or not p1.is_finite():
		return false
	var diff := p1 - p0
	var seg_len := diff.length()
	if seg_len < 1e-5 or not is_finite(seg_len):
		return false
	var origin := (p0 + p1) * 0.5
	var dir_y := diff / seg_len
	var ref := Vector3(1.0, 0.0, 0.0) if absf(dir_y.x) < 0.85 else Vector3(0.0, 0.0, 1.0)
	var dir_x := dir_y.cross(ref).normalized()
	var dir_z := dir_x.cross(dir_y)

	# Row-major 3x4 Transform3D (Basis columns = dir_x*r, dir_y*seg_len, dir_z*r) + RGBA color
	buf[offset + 0] = dir_x.x * radius
	buf[offset + 1] = dir_y.x * seg_len
	buf[offset + 2] = dir_z.x * radius
	buf[offset + 3] = origin.x

	buf[offset + 4] = dir_x.y * radius
	buf[offset + 5] = dir_y.y * seg_len
	buf[offset + 6] = dir_z.y * radius
	buf[offset + 7] = origin.y

	buf[offset + 8] = dir_x.z * radius
	buf[offset + 9] = dir_y.z * seg_len
	buf[offset + 10] = dir_z.z * radius
	buf[offset + 11] = origin.z

	buf[offset + 12] = col.r
	buf[offset + 13] = col.g
	buf[offset + 14] = col.b
	buf[offset + 15] = col.a
	return true


## Smoothly blends motion clips (idle_breathing, walk, work_reach) and hand postures
## (open, power_grasp, pinch, point) from motion-clips.json and updates FK + muscles.
func step_kinematic(
	delta: float,
	sim_state_str: String,
	ground_speed_m_s: float,
	working_flag: bool,
	task_str: String = ""
) -> void:
	if not _is_built:
		setup(active_quality_tier, active_view_mode)

	var safe_dt := clampf(delta, 0.0, 0.25) if (is_finite(delta) and delta > 0.0) else 0.0
	var clean_state := sim_state_str.strip_edges().to_lower()
	var clean_task := task_str.strip_edges().to_lower()
	var speed := maxf(0.0, ground_speed_m_s) if is_finite(ground_speed_m_s) else 0.0

	var halted_state := (clean_state == "battery_depleted" or clean_state == "path_blocked")
	var is_moving := (not halted_state) and (speed > 0.08 or (clean_state in ["moving", "following"] and speed > 0.02))
	var station_profile := _resolve_station_profile(clean_state, clean_task, is_moving, working_flag)
	_active_station_profile = station_profile
	var is_working := (not is_moving) and (not halted_state) and (
		working_flag
		or clean_state == "working"
		or station_profile in ["work_bench", "tend_crops", "inspect"]
	)

	# Blend weights smoothly between idle_breathing, walk, and work_reach
	var target_walk := 1.0 if is_moving else 0.0
	var target_work := 1.0 if is_working else 0.0
	var target_idle := 1.0 if (not is_moving and not is_working) else 0.0
	var blend_alpha := clampf(safe_dt * 7.5, 0.0, 1.0) if safe_dt > 0.0 else 1.0

	_w_walk = lerpf(_w_walk, target_walk, blend_alpha)
	_w_work = lerpf(_w_work, target_work, blend_alpha)
	_w_idle = lerpf(_w_idle, target_idle, blend_alpha)
	var w_sum := maxf(1e-6, _w_walk + _w_work + _w_idle)
	_w_walk /= w_sum
	_w_work /= w_sum
	_w_idle /= w_sum

	var target_station_blend := 1.0 if (not is_moving and station_profile != "none") else 0.0
	_station_profile_blend = lerpf(_station_profile_blend, target_station_blend, blend_alpha)
	if safe_dt > 0.0:
		_station_profile_phase = fposmod(_station_profile_phase + safe_dt * 1.45, TAU)

	# Advance clip phases
	var clips_dict: Dictionary = _motion_clips.get("clips", {})
	var idle_dur := maxf(0.2, float((clips_dict.get("idle_breathing", {}) as Dictionary).get("duration_s", 3.2)))
	var work_dur := maxf(0.2, float((clips_dict.get("work_reach", {}) as Dictionary).get("duration_s", 2.4)))
	var walk_stride := maxf(0.4, float((clips_dict.get("walk", {}) as Dictionary).get("stride_m", DEFAULT_WALK_STRIDE_M)))

	var breath_rate := 0.25 if clean_state == "battery_depleted" else 1.0
	_idle_phase = fposmod(_idle_phase + (safe_dt * breath_rate) / idle_dur, 1.0)
	_work_phase = fposmod(_work_phase + safe_dt / work_dur, 1.0)
	if speed > 0.02:
		_walk_phase = fposmod(_walk_phase + (speed * safe_dt) / walk_stride, 1.0)
	elif is_moving:
		_walk_phase = fposmod(_walk_phase + safe_dt, 1.0)

	# Determine desired hand posture (power_grasp tending/working, pinch bench/inspect, open idle/walking/dock)
	var target_hp := "open"
	if station_profile == "recharge_dock":
		target_hp = "open"
	elif station_profile == "work_bench" or station_profile == "inspect":
		target_hp = "pinch"
	elif station_profile == "tend_crops":
		target_hp = "power_grasp"
	elif is_working:
		if clean_task in ["bioprinting_assist", "regen_lab_assist", "drone_fabrication", "maintenance"]:
			target_hp = "pinch"
		else:
			target_hp = "power_grasp"
	elif clean_task.contains("inspect") or clean_state == "inspecting":
		target_hp = "pinch"
	_active_hand_posture = target_hp

	var hp_alpha := clampf(safe_dt * 8.0, 0.0, 1.0) if safe_dt > 0.0 else 1.0
	for hp_k in _hand_blend_weights.keys():
		var tgt := 1.0 if str(hp_k) == target_hp else 0.0
		_hand_blend_weights[hp_k] = lerpf(float(_hand_blend_weights[hp_k]), tgt, hp_alpha)

	var blended_q := _sample_blended_qpos()

	# Update FK & body nodes immediately; skip redundant couplings (already solved in _sample_blended_qpos)
	apply_qpos(blended_q, false, safe_dt, false)

	if is_inside_tree() and not is_visible_in_tree():
		_muscle_dirty = true
		return

	_muscle_update_accum += safe_dt
	var interval_s := (1.0 / 12.0) if _use_web_batch_mesh else MUSCLE_UPDATE_INTERVAL_S
	if _muscle_dirty or _muscle_update_accum >= interval_s or safe_dt == 0.0:
		refresh_muscles_now()


func _sample_blended_qpos() -> PackedFloat64Array:
	var clips_dict: Dictionary = _motion_clips.get("clips", {})
	if clips_dict.is_empty():
		return _standing_qpos.duplicate()

	var q_out := _standing_qpos.duplicate()
	var root_pos := Vector3.ZERO
	var root_quat := Quaternion.IDENTITY
	var quat_accum_w := 0.0

	var active_clips: Array = [
		["idle_breathing", _idle_phase, _w_idle],
		["walk", _walk_phase, _w_walk],
		["work_reach", _work_phase, _w_work],
	]

	# Accumulate deltas from base_qpos across weighted active clips
	var delta_accum: Dictionary = {}
	for entry in active_clips:
		var cname := str(entry[0])
		var ph := float(entry[1])
		var w := float(entry[2])
		if w <= 1e-4 or not clips_dict.has(cname):
			continue
		var sampled := _sample_clip_frame(clips_dict[cname] as Dictionary, ph)
		root_pos += (sampled["root_pos"] as Vector3) * w
		var sq: Quaternion = sampled["root_quat"]
		if quat_accum_w <= 1e-6:
			root_quat = sq
			quat_accum_w = w
		else:
			var t := w / (quat_accum_w + w)
			root_quat = root_quat.slerp(sq, t).normalized()
			quat_accum_w += w

		var jvals: Dictionary = sampled["joints"]
		for jname_var in jvals.keys():
			var jname := str(jname_var)
			if not _joint_by_name.has(jname):
				continue
			var adr := int((_joint_by_name[jname] as Dictionary)["qposadr"])
			var d_val := float(jvals[jname_var]) - _standing_qpos[adr]
			delta_accum[adr] = float(delta_accum.get(adr, 0.0)) + d_val * w

	if quat_accum_w > 1e-6:
		root_pos /= quat_accum_w
		q_out[0] = root_pos.x
		q_out[1] = root_pos.y
		q_out[2] = root_pos.z
		q_out[3] = root_quat.w
		q_out[4] = root_quat.x
		q_out[5] = root_quat.y
		q_out[6] = root_quat.z

	for adr_var in delta_accum.keys():
		var adr := int(adr_var)
		q_out[adr] = _standing_qpos[adr] + float(delta_accum[adr_var])

	# Overlay blended hand posture angles
	var hand_postures: Dictionary = _motion_clips.get("hand_postures", {})
	if not hand_postures.is_empty():
		var hp_acc: Dictionary = {}
		var hp_wsum: Dictionary = {}
		for hp_name_var in _hand_blend_weights.keys():
			var hp_w := float(_hand_blend_weights[hp_name_var])
			if hp_w <= 1e-4 or not hand_postures.has(hp_name_var):
				continue
			var pmap: Dictionary = hand_postures[hp_name_var]
			for jname_var in pmap.keys():
				var jname := str(jname_var)
				if not _joint_by_name.has(jname):
					continue
				var adr := int((_joint_by_name[jname] as Dictionary)["qposadr"])
				hp_acc[adr] = float(hp_acc.get(adr, 0.0)) + float(pmap[jname_var]) * hp_w
				hp_wsum[adr] = float(hp_wsum.get(adr, 0.0)) + hp_w
		for adr_var in hp_acc.keys():
			var adr := int(adr_var)
			var ws := float(hp_wsum[adr_var])
			if ws > 1e-4:
				q_out[adr] = float(hp_acc[adr_var]) / ws

	if _station_profile_blend > 1e-4 and _active_station_profile != "none":
		_apply_station_work_modulation(q_out)

	return apply_couplings(q_out)


func _resolve_station_profile(clean_state: String, clean_task: String, is_moving: bool, working_flag: bool) -> String:
	if is_moving or clean_state == "battery_depleted" or clean_state == "path_blocked":
		return "none"
	if clean_state == "work_bench" or clean_state == "tend_crops" or clean_state == "inspect" or clean_state == "recharge_dock":
		return clean_state
	if clean_task == "work_bench" or clean_task == "tend_crops" or clean_task == "inspect" or clean_task == "recharge_dock":
		return clean_task
	if clean_task == "grow_room_tending" or clean_task == "cleaning":
		return "tend_crops"
	if (
		clean_task == "assist_bioprinting"
		or clean_task == "bioprinting_assist"
		or clean_task == "run_drone_fabrication"
		or clean_task == "drone_fabrication"
		or clean_task == "maintain_power_water"
		or clean_task == "maintenance"
		or clean_task == "kitchen_prep"
	):
		return "work_bench"
	if (
		clean_task == "experiment_motor_lab"
		or clean_task == "patrol_surface_yard"
		or clean_task == "regen_lab_assist"
		or clean_task == "animal_training"
		or clean_state == "inspecting"
	):
		return "inspect"
	if clean_task == "recharge" or clean_task == "dock_workshop" or clean_state == "charging" or clean_state == "docked":
		return "recharge_dock"
	if _manual_station_profile != "none" and (clean_task.is_empty() or clean_task == "idle"):
		return _manual_station_profile
	if working_flag or clean_state == "working":
		return "work_bench"
	return "none"


func _add_station_joint_delta(q_out: PackedFloat64Array, sj_idx: int, delta_rad: float) -> void:
	if sj_idx < 0 or sj_idx >= _station_joint_adrs.size():
		return
	var adr := _station_joint_adrs[sj_idx]
	if adr < 0 or adr >= q_out.size():
		return
	var next_v := float(q_out[adr]) + delta_rad * _station_profile_blend
	q_out[adr] = clampf(next_v, _station_joint_mins[sj_idx], _station_joint_maxs[sj_idx])


func _blend_station_joint_target(q_out: PackedFloat64Array, sj_idx: int, target_rad: float) -> void:
	if sj_idx < 0 or sj_idx >= _station_joint_adrs.size():
		return
	var adr := _station_joint_adrs[sj_idx]
	if adr < 0 or adr >= q_out.size():
		return
	var clamped_t := clampf(target_rad, _station_joint_mins[sj_idx], _station_joint_maxs[sj_idx])
	q_out[adr] = lerpf(float(q_out[adr]), clamped_t, _station_profile_blend)


## Zero-allocation articulated upper-limb, trunk/head gaze & 5-finger fine manipulation modulation
## matching STATION_MOD_JOINTS indices (0=flex_extension, 1=axial_rotation, 2=lat_bending,
## 3..8=right arm/wrist, 9..14=left arm/wrist, 15..23=right 5 fingers, 24..32=left 5 fingers).
func _apply_station_work_modulation(q_out: PackedFloat64Array) -> void:
	var ph := _station_profile_phase
	var s1 := sin(ph)
	var c1 := cos(ph)
	var s2 := sin(ph * 2.0)

	match _active_station_profile:
		"work_bench":
			# Gentle forward bench gaze nod + alternating precision elbow/wrist work + 5-finger manipulation curl
			_add_station_joint_delta(q_out, 0, -0.06 + 0.025 * s1)
			_add_station_joint_delta(q_out, 1, 0.04 * c1)
			_add_station_joint_delta(q_out, 4, 0.22 + 0.06 * s1)
			_add_station_joint_delta(q_out, 6, 0.26 + 0.08 * c1)
			_add_station_joint_delta(q_out, 7, 0.18 * s1)
			_add_station_joint_delta(q_out, 8, -0.10 + 0.08 * s2)
			_add_station_joint_delta(q_out, 10, 0.20 - 0.05 * s1)
			_add_station_joint_delta(q_out, 12, 0.24 - 0.07 * c1)
			_add_station_joint_delta(q_out, 13, -0.15 * s1)
			_add_station_joint_delta(q_out, 14, -0.08 - 0.06 * s2)
			# Right & left articulated 5-finger fine bench manipulation oscillation
			_add_station_joint_delta(q_out, 15, 0.12 * s1)
			_add_station_joint_delta(q_out, 16, 0.22 + 0.14 * s1)
			_add_station_joint_delta(q_out, 17, 0.20 + 0.14 * c1)
			_add_station_joint_delta(q_out, 18, 0.20 + 0.12 * c1)
			_add_station_joint_delta(q_out, 19, 0.18 + 0.12 * s2)
			_add_station_joint_delta(q_out, 20, 0.16 + 0.10 * s1)
			_add_station_joint_delta(q_out, 21, 0.15 + 0.10 * c1)
			_add_station_joint_delta(q_out, 22, 0.14 + 0.10 * s2)
			_add_station_joint_delta(q_out, 23, 0.14 + 0.08 * s1)
			_add_station_joint_delta(q_out, 24, 0.10 * c1)
			_add_station_joint_delta(q_out, 25, 0.18 - 0.12 * s1)
			_add_station_joint_delta(q_out, 26, 0.16 + 0.12 * c1)
			_add_station_joint_delta(q_out, 27, 0.16 - 0.10 * c1)
			_add_station_joint_delta(q_out, 28, 0.15 + 0.10 * s2)
			_add_station_joint_delta(q_out, 29, 0.14 - 0.08 * s1)
			_add_station_joint_delta(q_out, 30, 0.13 + 0.08 * c1)
			_add_station_joint_delta(q_out, 31, 0.12 + 0.08 * s2)
			_add_station_joint_delta(q_out, 32, 0.12 - 0.08 * s1)

		"tend_crops":
			# Elevated canopy reach + lateral rack sweep + articulated 5-finger pruning/harvesting curl
			_add_station_joint_delta(q_out, 0, -0.03 + 0.04 * s1)
			_add_station_joint_delta(q_out, 1, 0.07 * sin(ph * 0.5))
			_add_station_joint_delta(q_out, 3, 0.14 * s1)
			_add_station_joint_delta(q_out, 4, 0.34 + 0.14 * s1)
			_add_station_joint_delta(q_out, 6, 0.22 + 0.12 * c1)
			_add_station_joint_delta(q_out, 7, 0.24 * c1)
			_add_station_joint_delta(q_out, 8, 0.10 * s2)
			_add_station_joint_delta(q_out, 9, -0.12 * s1)
			_add_station_joint_delta(q_out, 10, 0.30 - 0.12 * s1)
			_add_station_joint_delta(q_out, 12, 0.26 - 0.10 * c1)
			_add_station_joint_delta(q_out, 13, -0.20 * c1)
			_add_station_joint_delta(q_out, 14, -0.08 * s2)
			# Synchronized 5-finger canopy grip & release wave
			var curl_r := 0.24 + 0.18 * (0.5 + 0.5 * s1)
			var curl_l := 0.24 + 0.18 * (0.5 - 0.5 * s1)
			_add_station_joint_delta(q_out, 15, 0.16 * s1)
			_add_station_joint_delta(q_out, 16, curl_r)
			_add_station_joint_delta(q_out, 17, curl_r * 0.9)
			_add_station_joint_delta(q_out, 18, curl_r)
			_add_station_joint_delta(q_out, 19, curl_r * 0.9)
			_add_station_joint_delta(q_out, 20, curl_r * 0.85)
			_add_station_joint_delta(q_out, 21, curl_r * 0.85)
			_add_station_joint_delta(q_out, 22, curl_r * 0.80)
			_add_station_joint_delta(q_out, 23, curl_r * 0.80)
			_add_station_joint_delta(q_out, 24, -0.14 * s1)
			_add_station_joint_delta(q_out, 25, curl_l)
			_add_station_joint_delta(q_out, 26, curl_l * 0.9)
			_add_station_joint_delta(q_out, 27, curl_l)
			_add_station_joint_delta(q_out, 28, curl_l * 0.9)
			_add_station_joint_delta(q_out, 29, curl_l * 0.85)
			_add_station_joint_delta(q_out, 30, curl_l * 0.85)
			_add_station_joint_delta(q_out, 31, curl_l * 0.80)
			_add_station_joint_delta(q_out, 32, curl_l * 0.80)

		"inspect":
			# Focused inspection gaze + raised right forearm diagnostic wrist turn + delicate index/thumb pinch
			_add_station_joint_delta(q_out, 0, -0.07 + 0.03 * c1)
			_add_station_joint_delta(q_out, 1, 0.09 * sin(ph * 0.6))
			_add_station_joint_delta(q_out, 2, 0.025 * s1)
			_add_station_joint_delta(q_out, 4, 0.30 + 0.06 * s1)
			_add_station_joint_delta(q_out, 6, 0.44 + 0.08 * c1)
			_add_station_joint_delta(q_out, 7, 0.30 * s1)
			_add_station_joint_delta(q_out, 8, 0.08 * c1)
			_add_station_joint_delta(q_out, 10, 0.08 + 0.03 * c1)
			_add_station_joint_delta(q_out, 12, 0.16 + 0.04 * s1)
			_add_station_joint_delta(q_out, 15, 0.14 + 0.08 * s1)
			_add_station_joint_delta(q_out, 16, 0.28 + 0.10 * s1)
			_add_station_joint_delta(q_out, 17, 0.24 + 0.10 * c1)
			_add_station_joint_delta(q_out, 18, 0.14 + 0.06 * c1)
			_add_station_joint_delta(q_out, 20, 0.10)
			_add_station_joint_delta(q_out, 22, 0.08)

		"recharge_dock":
			# Calm, symmetric upright charging standby posture with relaxed arms and open 5-finger hands
			_blend_station_joint_target(q_out, 0, -0.01 + 0.01 * sin(ph * 0.5))
			_blend_station_joint_target(q_out, 1, 0.0)
			_blend_station_joint_target(q_out, 2, 0.0)
			_blend_station_joint_target(q_out, 4, 0.08)
			_blend_station_joint_target(q_out, 6, 0.18 + 0.02 * sin(ph * 0.5))
			_blend_station_joint_target(q_out, 7, 0.0)
			_blend_station_joint_target(q_out, 8, 0.0)
			_blend_station_joint_target(q_out, 10, 0.08)
			_blend_station_joint_target(q_out, 12, 0.18 + 0.02 * sin(ph * 0.5))
			_blend_station_joint_target(q_out, 13, 0.0)
			_blend_station_joint_target(q_out, 14, 0.0)
			for fi in range(15, 33):
				_blend_station_joint_target(q_out, fi, 0.06)


func _sample_clip_frame(clip: Dictionary, phase: float) -> Dictionary:
	var n_frames := maxi(1, int(clip.get("frame_count", 1)))
	var loop := bool(clip.get("loop", true))
	var root_pos_arr: Array = clip.get("root_pos", [])
	var root_quat_arr: Array = clip.get("root_quat", [])
	var tracks: Dictionary = clip.get("tracks", {})

	var i0 := 0
	var i1 := 0
	var frac := 0.0
	if n_frames > 1:
		var f_pos := fposmod(phase, 1.0) * float(n_frames)
		i0 = int(floor(f_pos)) % n_frames
		i1 = (i0 + 1) % n_frames if loop else mini(i0 + 1, n_frames - 1)
		frac = f_pos - floor(f_pos)

	var rp0: Array = root_pos_arr[i0]
	var rp1: Array = root_pos_arr[i1]
	var rpos := Vector3(
		lerpf(float(rp0[0]), float(rp1[0]), frac),
		lerpf(float(rp0[1]), float(rp1[1]), frac),
		lerpf(float(rp0[2]), float(rp1[2]), frac)
	)

	var rq0: Array = root_quat_arr[i0]
	var rq1: Array = root_quat_arr[i1]
	var q0 := Quaternion(float(rq0[1]), float(rq0[2]), float(rq0[3]), float(rq0[0])).normalized()
	var q1 := Quaternion(float(rq1[1]), float(rq1[2]), float(rq1[3]), float(rq1[0])).normalized()
	var rquat := q0.slerp(q1, frac).normalized()

	var jvals: Dictionary = {}
	for jname_var in tracks.keys():
		var arr: Array = tracks[jname_var]
		if arr.size() >= n_frames:
			jvals[str(jname_var)] = lerpf(float(arr[i0]), float(arr[i1]), frac)

	return {
		"root_pos": rpos,
		"root_quat": rquat,
		"joints": jvals,
	}
