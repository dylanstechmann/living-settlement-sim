class_name AnthroBridge
extends Node

signal state_changed(state: Dictionary)
signal twitch_completed(summary: Dictionary)

const PIN_PATH := "res://data/anthro/anthro-model-pin.json"
const RIG_MANIFEST_PATH := "res://data/anthro/rig-manifest.json"
const SMOKE_POLICY_PATH := "res://data/anthro/policies/smoke_untrained.json"
const PHYSICS_XML_WEB_URL := "./anthro/anthro01_physics.xml"
const PHYSICS_XML_PIN_KEY := "web/anthro/anthro01_physics.xml"
const LIVE_ANTHRO_FILES_PREFIX := "/files/humanoid-robotics/"
const LIVE_ANTHRO_PHYSICS_REL_PATH := "robots/anthro-01/model/anthro01_physics.xml"

const EXACT_WRAP_MAX_DISTANCE_M := 8.0
const CUTAWAY_TENDON_OPACITY_THRESHOLD := 0.95
const KINEMATICS_INTERVAL_S := 1.0 / 15.0
const DEFAULT_DT_S := 0.002
const TWITCH_CHUNK_STEPS := 100
const DEFAULT_SIDECAR_URL := "http://127.0.0.1:8766"

const VALID_POLICIES: Array[String] = ["manual", "smoke_untrained"]
const SMOKE_POLICY_WARNING := "WARNING: smoke_untrained (2,000 steps) is a pipeline check only, NOT a walking policy."

const KEY_JOINT_MAP := {
	"elbow_r": "elbow_flexion_r",
	"shoulder_r": "shoulder_elv_r",
	"knee_r": "knee_angle_r",
	"ankle_r": "ankle_angle_r",
	"index_mcp_r": "mcp2_flexion_r",
}

var sim: SettlementSim = null
var robot_visuals_ref: Dictionary = {}

var anthro_loaded: bool = false
var anthro_loading: bool = false
var anthro_mode: String = "kinematic_preview"
var anthro_wrap_points: int = 0
var anthro_policy: String = "manual"
var policy_is_untrained: bool = false
var policy_warning_text: String = ""
var policy_loaded_in_worker: bool = false
var anthro_realtime_ratio: float = 0.0
var anthro_peak_force_n: float = 0.0
var anthro_mean_activation: float = 0.0
var anthro_all_finite: bool = true
var motor_lab_open: bool = false
var motor_lab_robot_id: String = "atlas-01"
var selected_muscle_group: String = "Elbow-Flexor"
var excitation: float = 0.75
var pelvis_weld: bool = true
var twitch_running: bool = false
var twitch_steps_target: int = 0
var twitch_steps_done: int = 0
var twitch_elapsed_ms: float = 0.0
var last_joint_angles: Dictionary = {
	"elbow_r": 0.0,
	"shoulder_r": 0.0,
	"knee_r": 0.0,
	"ankle_r": 0.0,
	"index_mcp_r": 0.0,
}

var expected_physics_sha256: String = ""
var loaded_physics_sha256: String = ""
var mujoco_version: String = "4.1.0"
var sidecar_url: String = DEFAULT_SIDECAR_URL
var status_message: String = "Anthro-01 Kinematic Preview"
var live_anthro_digest: String = ""
var live_policies: Array[Dictionary] = []
var live_physics_xml_url: String = ""
var live_physics_sha256: String = ""
var live_hot_reload_count: int = 0

var _data_loaded: bool = false
var _muscle_groups_ordered: Array[String] = []
var _muscle_group_names_map: Dictionary = {}
var _muscle_group_indices_map: Dictionary = {}
var _muscle_max_forces: PackedFloat32Array = PackedFloat32Array()
var _tendon_names: PackedStringArray = PackedStringArray()
var _joint_qposadr_by_name: Dictionary = {}
var _standing_qpos: PackedFloat64Array = PackedFloat64Array()
var _smoke_policy_raw_json: String = ""
var _smoke_policy_meta: Dictionary = {}

var _js_callbacks: Array = []
var _js_wired: bool = false
var _web_available: bool = false
var _web_worker_failed: bool = false
var _kinematics_accum_s: float = 0.0
var _kinematics_inflight: bool = false
var _kinematics_target_robot_id: String = ""
var _kinematics_epoch: int = 0
var _kinematics_inflight_epoch: int = -1
var _last_sync_quality_tier: String = ""
var _last_sync_player_pos: Vector3 = Vector3.ZERO
var _physics_inflight: bool = false
var _motor_lab_epoch: int = 0
var _physics_inflight_epoch: int = -1
var _pending_twitch_after_load: bool = false
var _pending_twitch_steps: int = 0
var _exact_wrap_robot_id: String = ""
var _motor_lab_override_robot_id: String = ""


func _ready() -> void:
	ensure_data_loaded()
	_refresh_web_capability()


func _exit_tree() -> void:
	if _js_wired and OS.has_feature("web"):
		var a_obj: Variant = _get_web_anthro_interface()
		if a_obj != null:
			a_obj._onAnthroLoaded = null
			a_obj._onAnthroKinematics = null
			a_obj._onAnthroPhysics = null
			a_obj._onPolicyLoaded = null
			a_obj._onAnthroError = null
	_js_callbacks.clear()
	_js_wired = false


func setup(p_sim: SettlementSim, p_robot_visuals: Dictionary = {}) -> void:
	sim = p_sim
	robot_visuals_ref = p_robot_visuals
	ensure_data_loaded()
	_refresh_web_capability()


func bind_robot_visuals(p_robot_visuals: Dictionary) -> void:
	robot_visuals_ref = p_robot_visuals
	if not _exact_wrap_robot_id.is_empty() and not robot_visuals_ref.has(_exact_wrap_robot_id):
		_exact_wrap_robot_id = ""
		_kinematics_target_robot_id = ""
		_kinematics_inflight = false
		_kinematics_epoch += 1
	if not motor_lab_robot_id.is_empty() and not robot_visuals_ref.has(motor_lab_robot_id):
		motor_lab_robot_id = "atlas-01"
		if motor_lab_open:
			close_motor_lab()


func ensure_data_loaded() -> bool:
	if _data_loaded:
		return true

	# 1. Load pinned physics XML SHA-256
	if FileAccess.file_exists(PIN_PATH):
		var pin_raw := FileAccess.get_file_as_string(PIN_PATH)
		var pin_parsed: Variant = JSON.parse_string(pin_raw)
		if pin_parsed is Dictionary:
			var files_map: Variant = (pin_parsed as Dictionary).get("files", {})
			if files_map is Dictionary and (files_map as Dictionary).has(PHYSICS_XML_PIN_KEY):
				var entry: Variant = (files_map as Dictionary)[PHYSICS_XML_PIN_KEY]
				if entry is Dictionary:
					expected_physics_sha256 = str((entry as Dictionary).get("sha256", "")).strip_edges().to_lower()

	# 2. Load rig-manifest.json (muscle groups, tendons, joints, standing posture)
	AnthroRig.ensure_static_data_loaded()
	_standing_qpos = AnthroRig.get_standing_qpos()

	var manifest := AnthroRig.get_rig_manifest()
	if manifest.is_empty() and FileAccess.file_exists(RIG_MANIFEST_PATH):
		var raw_m := FileAccess.get_file_as_string(RIG_MANIFEST_PATH)
		var parsed_m: Variant = JSON.parse_string(raw_m)
		if parsed_m is Dictionary:
			manifest = parsed_m as Dictionary

	_tendon_names.clear()
	var tendons_arr: Array = manifest.get("tendons", [])
	_tendon_names.resize(tendons_arr.size())
	for i in range(tendons_arr.size()):
		var t: Dictionary = tendons_arr[i]
		var tid := int(t.get("id", i))
		if tid >= 0 and tid < _tendon_names.size():
			_tendon_names[tid] = str(t.get("name", ""))

	_joint_qposadr_by_name.clear()
	for j_var in manifest.get("joints", []):
		var j: Dictionary = j_var
		_joint_qposadr_by_name[str(j.get("name", ""))] = int(j.get("qposadr", 0))

	var muscles_arr: Array = manifest.get("muscles", [])
	var act_idx_by_name: Dictionary = {}
	_muscle_max_forces.resize(muscles_arr.size())
	for i in range(muscles_arr.size()):
		var m: Dictionary = muscles_arr[i]
		var mid := int(m.get("id", i))
		var mname := str(m.get("name", ""))
		act_idx_by_name[mname] = mid
		if mid >= 0 and mid < _muscle_max_forces.size():
			_muscle_max_forces[mid] = maxf(1.0, float(m.get("max_force", 100.0)))

	_muscle_groups_ordered.clear()
	_muscle_group_names_map.clear()
	_muscle_group_indices_map.clear()
	var mg_dict: Variant = manifest.get("muscle_groups", {})
	if mg_dict is Dictionary:
		var keys_raw: Array = (mg_dict as Dictionary).keys()
		var keys_sorted: Array[String] = []
		for kv in keys_raw:
			keys_sorted.append(str(kv))
		keys_sorted.sort()
		for gname in keys_sorted:
			var mlist_raw: Variant = (mg_dict as Dictionary)[gname]
			if not (mlist_raw is Array):
				continue
			var clean_names: Array[String] = []
			var idx_arr := PackedInt32Array()
			for mn_var in (mlist_raw as Array):
				var mn := str(mn_var)
				clean_names.append(mn)
				if act_idx_by_name.has(mn):
					idx_arr.append(int(act_idx_by_name[mn]))
			_muscle_groups_ordered.append(gname)
			_muscle_group_names_map[gname] = clean_names
			_muscle_group_indices_map[gname] = idx_arr

	if not _muscle_groups_ordered.is_empty() and not _muscle_group_names_map.has(selected_muscle_group):
		selected_muscle_group = _muscle_groups_ordered[0]

	# 3. Load smoke_untrained policy JSON metadata (cached for pure-JS worker upload)
	if FileAccess.file_exists(SMOKE_POLICY_PATH):
		_smoke_policy_raw_json = FileAccess.get_file_as_string(SMOKE_POLICY_PATH)
		var pol_parsed: Variant = JSON.parse_string(_smoke_policy_raw_json)
		if pol_parsed is Dictionary:
			var pd := pol_parsed as Dictionary
			_smoke_policy_meta = {
				"schema": str(pd.get("schema", "")),
				"robot_id": str(pd.get("robot_id", "anthro-01")),
				"task": str(pd.get("task", "stand_balance")),
				"quality": str(pd.get("quality", "smoke_untrained")),
				"training_steps": int(pd.get("training_steps", 2000)),
				"obs_dim": int(pd.get("obs_dim", 1515)),
				"action_dim": int(pd.get("action_dim", 416)),
				"physics_xml_sha256": str(pd.get("physics_xml_sha256", "")).strip_edges().to_lower(),
				"disclaimer": str(pd.get("disclaimer", "")),
			}

	last_joint_angles = _extract_key_joint_angles_from_qpos(_standing_qpos)
	_data_loaded = true
	return true


func get_muscle_groups() -> Array[String]:
	ensure_data_loaded()
	return _muscle_groups_ordered.duplicate()


func get_muscle_group_indices(group_name: String) -> PackedInt32Array:
	ensure_data_loaded()
	if _muscle_group_indices_map.has(group_name):
		return (_muscle_group_indices_map[group_name] as PackedInt32Array).duplicate()
	return PackedInt32Array()


func get_smoke_policy_meta() -> Dictionary:
	ensure_data_loaded()
	return _smoke_policy_meta.duplicate(true)


func get_smoke_policy_raw_json() -> String:
	ensure_data_loaded()
	return _smoke_policy_raw_json


func get_tendon_names() -> PackedStringArray:
	ensure_data_loaded()
	return _tendon_names.duplicate()


func is_exact_wrap_active() -> bool:
	return anthro_mode == "wasm_exact_tendons" or anthro_mode == "motor_lab_wasm"


static func is_covering_tendon_visible(covering: String, covering_opacity: float = 1.0) -> bool:
	var clean := covering.strip_edges().to_lower()
	if clean == "none":
		return true
	if clean == "legacy_printed_shell" or not RobotFleetSim.VALID_COVERINGS.has(clean):
		return false
	if is_nan(covering_opacity) or is_inf(covering_opacity):
		return false
	return covering_opacity < CUTAWAY_TENDON_OPACITY_THRESHOLD


## Pure-GDScript selector enforcing the single-closest-robot WASM exact tendon wrapping cap
## across up to MAX_ROBOT_FLEET (6) robots within max_dist_m (default 8.0 m).
## Eligible robots have covering == "none" OR a conformal cutaway covering with opacity < 0.95.
static func select_closest_live_tendon_robot(
	robots_by_id: Dictionary,
	robot_positions: Dictionary,
	camera_pos: Vector3,
	max_dist_m: float = EXACT_WRAP_MAX_DISTANCE_M
) -> String:
	if robots_by_id.is_empty() or not camera_pos.is_finite():
		return ""
	if is_nan(max_dist_m) or is_inf(max_dist_m) or max_dist_m < 0.0:
		return ""

	var sorted_ids: Array[String] = []
	for k in robots_by_id.keys():
		sorted_ids.append(str(k))
	sorted_ids.sort()

	var best_rid := ""
	var best_dist := INF

	for rid in sorted_ids:
		var entry: Variant = robots_by_id[rid]
		var cov := "none"
		var op := 1.0
		var pos_found := false
		var rpos := Vector3.ZERO

		if entry is Dictionary:
			var d := entry as Dictionary
			cov = str(d.get("covering", "none")).strip_edges().to_lower()
			if d.has("covering_opacity") or d.has("opacity"):
				var raw_op: Variant = d["covering_opacity"] if d.has("covering_opacity") else d["opacity"]
				var tv := typeof(raw_op)
				if tv == TYPE_INT or tv == TYPE_FLOAT:
					op = float(raw_op)
				elif tv == TYPE_STRING and str(raw_op).strip_edges().is_valid_float():
					op = float(str(raw_op).strip_edges())
				else:
					op = NAN
			else:
				op = RobotFleetSim.DEFAULT_COVERING_OPACITY if cov == "bioprinted_skin" else 1.0
			if d.get("position", null) is Vector3:
				rpos = d["position"] as Vector3
				pos_found = true
		elif entry is RobotVisual3D:
			var rv := entry as RobotVisual3D
			if not is_instance_valid(rv) or rv.get_anthro_rig() == null:
				continue
			cov = rv.covering
			op = rv.covering_opacity
			rpos = rv.global_position if rv.is_inside_tree() else rv.position
			pos_found = true
		else:
			continue

		if not is_covering_tendon_visible(cov, op):
			continue

		if robot_positions.has(rid) and robot_positions[rid] is Vector3:
			rpos = robot_positions[rid] as Vector3
			pos_found = true
		if not pos_found or not rpos.is_finite():
			continue

		var dist := camera_pos.distance_to(rpos)
		if not is_finite(dist) or dist < 0.0 or dist > max_dist_m:
			continue
		if dist < best_dist:
			best_dist = dist
			best_rid = rid

	return best_rid


## Exact tendon wrapping eligibility gate:
## Active ONLY when ALL 4 conditions hold:
## 1) Browser WASM Anthro bridge is ready & loaded (or web_ready_override == true in unit tests),
## 2) QualityManager tier is "medium" or "high" (disabled on "low"),
## 3) Robot covering == "none" OR conformal cutaway opacity < 0.95 showing tendons,
## 4) Player/camera distance <= 8.0 m.
func should_use_exact_tendon_wrapping(
	quality_tier: String,
	covering: String,
	distance_m: float,
	web_ready_override: Variant = null,
	covering_opacity: float = 1.0
) -> bool:
	var web_ok := false
	if web_ready_override is bool:
		web_ok = bool(web_ready_override)
	else:
		web_ok = OS.has_feature("web") and _web_available and not _web_worker_failed and anthro_loaded
	if not web_ok:
		return false

	var q := AnthroRig.normalize_quality_tier(quality_tier)
	if q != "medium" and q != "high":
		return false

	if not is_covering_tendon_visible(covering, covering_opacity):
		return false

	if not is_finite(distance_m) or distance_m < 0.0 or distance_m > EXACT_WRAP_MAX_DISTANCE_M:
		return false

	return true


## Per-frame exact tendon wrapping sync called from main.gd._process().
## Never eagerly starts the WASM worker on boot; only streams anthroKinematics once anthro_loaded == true.
func step_exact_tendon_sync(
	delta: float,
	quality_tier: String,
	player_pos: Vector3,
	robot_visuals: Dictionary = {}
) -> void:
	ensure_data_loaded()
	if not robot_visuals.is_empty():
		robot_visuals_ref = robot_visuals

	var norm_q := AnthroRig.normalize_quality_tier(quality_tier)
	_last_sync_player_pos = player_pos
	if norm_q != _last_sync_quality_tier:
		_last_sync_quality_tier = norm_q
		_kinematics_epoch += 1
		_kinematics_inflight = false

	if motor_lab_open:
		return

	var best_rid := ""
	var best_rig: AnthroRig = null

	var web_tier_ready := (
		OS.has_feature("web")
		and _web_available
		and not _web_worker_failed
		and anthro_loaded
		and (norm_q == "medium" or norm_q == "high")
	)
	if web_tier_ready:
		var cand_robots: Dictionary = {}
		var cand_positions: Dictionary = {}
		for rid_var in robot_visuals_ref.keys():
			var rid := str(rid_var)
			var rv := robot_visuals_ref[rid_var] as RobotVisual3D
			if rv == null or not is_instance_valid(rv):
				continue
			if rv.get_anthro_rig() == null:
				continue
			cand_robots[rid] = rv
			cand_positions[rid] = rv.global_position if rv.is_inside_tree() else rv.position
		best_rid = select_closest_live_tendon_robot(cand_robots, cand_positions, player_pos, EXACT_WRAP_MAX_DISTANCE_M)
		if not best_rid.is_empty() and cand_robots.has(best_rid):
			best_rig = (cand_robots[best_rid] as RobotVisual3D).get_anthro_rig()

	# Clear exact wraps on any ineligible robots (or all robots when none eligible)
	for rid_var in robot_visuals_ref.keys():
		var rid := str(rid_var)
		if rid == best_rid:
			continue
		var rv := robot_visuals_ref[rid_var] as RobotVisual3D
		if rv == null or not is_instance_valid(rv):
			continue
		var rig := rv.get_anthro_rig()
		if rig != null and rig.is_exact_wrap_mode_active():
			rig.set_exact_tendon_wrap_points(null)

	if best_rid != _exact_wrap_robot_id:
		_kinematics_epoch += 1
		_kinematics_inflight = false
		_kinematics_target_robot_id = ""
		_exact_wrap_robot_id = best_rid

	if best_rid.is_empty() or best_rig == null:
		if anthro_mode == "wasm_exact_tendons" or anthro_wrap_points > 0:
			anthro_mode = "kinematic_preview"
			anthro_wrap_points = 0
			status_message = "Anthro-01 Kinematic Preview"
			state_changed.emit(get_state())
		return

	_kinematics_accum_s += clampf(delta, 0.0, 0.25)
	if _kinematics_inflight or _kinematics_accum_s < KINEMATICS_INTERVAL_S:
		return
	_kinematics_accum_s = 0.0

	var a_obj: Variant = _get_web_anthro_interface()
	if a_obj == null:
		return

	var q_arr := _packed64_to_array(best_rig.get_current_qpos())
	_kinematics_target_robot_id = best_rid
	_kinematics_inflight_epoch = _kinematics_epoch
	_kinematics_inflight = true
	var ok_req: Variant = a_obj.requestKinematics(JSON.stringify(q_arr), _kinematics_epoch)
	if not _js_call_succeeded(ok_req):
		_kinematics_inflight = false


# ==============================================================================
# Motor Lab Test Stand Controller
# ==============================================================================

static func _is_valid_sha256_hex(digest: String) -> bool:
	if digest.length() != 64:
		return false
	for i in range(64):
		var c := digest.unicode_at(i)
		var is_digit := (c >= 48 and c <= 57)
		var is_hex_lower := (c >= 97 and c <= 102)
		if not is_digit and not is_hex_lower:
			return false
	return true


static func is_valid_live_anthro_url(raw_url: String) -> bool:
	var clean := raw_url.strip_edges()
	if clean.is_empty():
		return false
	if not clean.begins_with(LIVE_ANTHRO_FILES_PREFIX) or not clean.ends_with("?raw=1"):
		return false
	if clean.contains("://") or clean.contains("..") or clean.contains("\\") or clean.contains("//"):
		return false
	var rel := clean.substr(LIVE_ANTHRO_FILES_PREFIX.length(), clean.length() - LIVE_ANTHRO_FILES_PREFIX.length() - "?raw=1".length())
	if rel.is_empty() or rel.begins_with("/") or rel.ends_with("/"):
		return false
	for i in range(rel.length()):
		var c := rel.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 45
			or c == 46
			or c == 47
			or c == 95
		)
		if not ok:
			return false
	return true


func apply_live_anthro_update(payload: Dictionary) -> Dictionary:
	ensure_data_loaded()
	if payload.is_empty():
		return {"ok": false, "reason": "empty_payload", "reloaded": false}

	var src: Dictionary = payload
	if payload.has("data") and payload["data"] is Dictionary and not payload.has("anthro_digest"):
		src = payload["data"] as Dictionary

	var explicit_url := str(src.get("physics_xml_url", "")).strip_edges()
	var explicit_sha := str(src.get("physics_xml_sha256", "")).strip_edges().to_lower()
	var file_digests: Dictionary = {}
	if src.get("file_digests", null) is Dictionary:
		file_digests = src["file_digests"] as Dictionary

	var candidate_url := explicit_url
	var candidate_sha := explicit_sha

	if not candidate_url.is_empty():
		if not is_valid_live_anthro_url(candidate_url):
			return {
				"ok": false,
				"reason": "invalid_live_anthro_url",
				"reloaded": false,
			}
	elif file_digests.has(LIVE_ANTHRO_PHYSICS_REL_PATH):
		candidate_url = "%s%s?raw=1" % [LIVE_ANTHRO_FILES_PREFIX, LIVE_ANTHRO_PHYSICS_REL_PATH]

	if candidate_sha.is_empty() and file_digests.has(LIVE_ANTHRO_PHYSICS_REL_PATH):
		candidate_sha = str(file_digests[LIVE_ANTHRO_PHYSICS_REL_PATH]).strip_edges().to_lower()

	if not explicit_sha.is_empty() and not _is_valid_sha256_hex(explicit_sha):
		return {
			"ok": false,
			"reason": "invalid_physics_sha256",
			"reloaded": false,
		}
	if not candidate_url.is_empty() and not _is_valid_sha256_hex(candidate_sha):
		if not explicit_url.is_empty():
			return {
				"ok": false,
				"reason": "invalid_physics_sha256",
				"reloaded": false,
			}
		candidate_url = ""
		candidate_sha = ""

	var new_digest := str(src.get("anthro_digest", "")).strip_edges().to_lower()
	if not new_digest.is_empty() and not _is_valid_sha256_hex(new_digest):
		return {
			"ok": false,
			"reason": "invalid_anthro_digest",
			"reloaded": false,
		}

	var parsed_policies: Array[Dictionary] = []
	var pol_raw: Variant = src.get("policies", null)
	if pol_raw is Array:
		for item_var in (pol_raw as Array):
			if item_var is Dictionary:
				var pd := item_var as Dictionary
				var p_rel := str(pd.get("rel_path", "")).strip_edges()
				var p_sha := str(pd.get("sha256", "")).strip_edges().to_lower()
				if not p_sha.is_empty() and not _is_valid_sha256_hex(p_sha):
					continue
				var p_url := ""
				if not p_rel.is_empty():
					var test_url := "%s%s?raw=1" % [LIVE_ANTHRO_FILES_PREFIX, p_rel]
					if is_valid_live_anthro_url(test_url):
						p_url = test_url
				parsed_policies.append({
					"name": str(pd.get("name", "")),
					"task": str(pd.get("task", "")),
					"quality": str(pd.get("quality", "")),
					"rel_path": p_rel,
					"raw_url": p_url,
					"sha256": p_sha,
				})

	var prev_digest := live_anthro_digest
	var digest_changed := (not new_digest.is_empty() and new_digest != prev_digest)
	if not new_digest.is_empty():
		live_anthro_digest = new_digest
	if pol_raw is Array:
		live_policies = parsed_policies

	var reloaded := false
	if not candidate_url.is_empty() and _is_valid_sha256_hex(candidate_sha):
		var current_active_sha := loaded_physics_sha256 if not loaded_physics_sha256.is_empty() else expected_physics_sha256
		live_physics_xml_url = candidate_url
		live_physics_sha256 = candidate_sha
		if candidate_sha != current_active_sha:
			if OS.has_feature("web") and not _web_worker_failed and (anthro_loaded or motor_lab_open):
				_refresh_web_capability()
				var a_obj: Variant = _get_web_anthro_interface()
				if a_obj != null and not _web_worker_failed:
					var standing_json := JSON.stringify(_packed64_to_array(_standing_qpos))
					var groups_json := JSON.stringify(_muscle_group_names_map)
					var dispatched: Variant = a_obj.requestLoadAnthro(
						candidate_url,
						candidate_sha,
						standing_json,
						groups_json
					)
					if _js_call_succeeded(dispatched):
						anthro_loading = true
						live_hot_reload_count += 1
						reloaded = true
						status_message = "Hot-reloading live Anthro-01 model..."

	var state := get_state()
	state_changed.emit(state)
	return {
		"ok": true,
		"reloaded": reloaded,
		"digest_changed": digest_changed,
		"anthro_digest": live_anthro_digest,
		"policy_count": live_policies.size(),
		"live_physics_xml_url": live_physics_xml_url,
		"live_physics_sha256": live_physics_sha256,
	}


func clear_live_anthro_metadata() -> void:
	live_anthro_digest = ""
	live_policies.clear()
	live_physics_xml_url = ""
	live_physics_sha256 = ""
	state_changed.emit(get_state())


func load_anthro_in_worker() -> Dictionary:
	ensure_data_loaded()
	var clean_sha := expected_physics_sha256.strip_edges().to_lower()
	if not _is_valid_sha256_hex(clean_sha):
		status_message = "Anthro-01 SHA-256 Pin Missing or Invalid"
		state_changed.emit(get_state())
		return {
			"ok": false,
			"reason": "invalid_expected_sha256",
			"anthro_loaded": false,
		}
	expected_physics_sha256 = clean_sha
	if not OS.has_feature("web"):
		return {
			"ok": false,
			"reason": "web_wasm_unavailable",
			"anthro_loaded": anthro_loaded,
		}
	_refresh_web_capability()
	if _web_worker_failed or not _web_available:
		return {
			"ok": false,
			"reason": "web_worker_unavailable",
			"anthro_loaded": anthro_loaded,
		}
	if anthro_loaded:
		return {
			"ok": true,
			"already_loaded": true,
			"anthro_loaded": true,
		}
	if anthro_loading:
		return {
			"ok": true,
			"loading": true,
			"anthro_loaded": false,
		}

	var a_obj: Variant = _get_web_anthro_interface()
	if a_obj == null:
		_web_worker_failed = true
		return {"ok": false, "reason": "anthro_bridge_missing", "anthro_loaded": false}

	var standing_json := JSON.stringify(_packed64_to_array(_standing_qpos))
	var groups_json := JSON.stringify(_muscle_group_names_map)
	var dispatched: Variant = a_obj.requestLoadAnthro(
		PHYSICS_XML_WEB_URL,
		expected_physics_sha256,
		standing_json,
		groups_json
	)
	if _js_call_succeeded(dispatched):
		anthro_loading = true
		status_message = "Loading MuJoCo %s Anthro-01 Physics..." % mujoco_version
		state_changed.emit(get_state())
		return {"ok": true, "loading": true, "anthro_loaded": false}

	_web_worker_failed = true
	status_message = "Anthro-01 WASM Load Failed (Kinematic Fallback)"
	state_changed.emit(get_state())
	return {"ok": false, "reason": "worker_dispatch_failed", "anthro_loaded": false}


func open_motor_lab(robot_id: String = "atlas-01") -> Dictionary:
	ensure_data_loaded()
	var clean_rid := robot_id.strip_edges()
	if clean_rid.is_empty():
		clean_rid = "atlas-01"
	if sim != null and sim.robots.get_robot(clean_rid).is_empty():
		clean_rid = "atlas-01"

	var switching_robot := (
		not _motor_lab_override_robot_id.is_empty()
		and _motor_lab_override_robot_id != clean_rid
	)
	if switching_robot:
		_motor_lab_epoch += 1
		twitch_running = false
		_pending_twitch_after_load = false
		_pending_twitch_steps = 0
		_physics_inflight = false
		_clear_rig_motor_lab_overrides(_motor_lab_override_robot_id)
	elif not motor_lab_open:
		_motor_lab_epoch += 1

	if not motor_lab_open or switching_robot:
		_kinematics_epoch += 1
		_kinematics_inflight = false
		_kinematics_target_robot_id = ""
		if not _exact_wrap_robot_id.is_empty() and _exact_wrap_robot_id != clean_rid:
			var prev_wrap_rv := _get_robot_visual(_exact_wrap_robot_id)
			if prev_wrap_rv != null:
				var prev_wrap_rig := prev_wrap_rv.get_anthro_rig()
				if prev_wrap_rig != null and prev_wrap_rig.is_exact_wrap_mode_active():
					prev_wrap_rig.set_exact_tendon_wrap_points(null)
		_exact_wrap_robot_id = ""

	motor_lab_open = true
	motor_lab_robot_id = clean_rid
	_motor_lab_override_robot_id = clean_rid
	_set_robot_motor_lab_override(clean_rid, true)

	if OS.has_feature("web") and not _web_worker_failed:
		_refresh_web_capability()
		if _web_available and not _web_worker_failed:
			anthro_mode = "motor_lab_wasm"
			if not anthro_loaded and not anthro_loading:
				load_anthro_in_worker()
			else:
				status_message = "Motor Lab Ready (MuJoCo %s WASM)" % mujoco_version
		else:
			anthro_mode = "motor_lab_kinematic_fallback"
			status_message = "Motor Lab Active (Kinematic Fallback)"
	else:
		anthro_mode = "motor_lab_kinematic_fallback"
		status_message = "Motor Lab Active (Kinematic Fallback)"

	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func close_motor_lab() -> Dictionary:
	ensure_data_loaded()
	_motor_lab_epoch += 1
	_kinematics_epoch += 1
	motor_lab_open = false
	twitch_running = false
	_pending_twitch_after_load = false
	_pending_twitch_steps = 0
	_physics_inflight = false
	_kinematics_inflight = false
	_kinematics_target_robot_id = ""
	_exact_wrap_robot_id = ""

	if not _motor_lab_override_robot_id.is_empty():
		_clear_rig_motor_lab_overrides(_motor_lab_override_robot_id)
		_motor_lab_override_robot_id = ""

	anthro_wrap_points = 0
	anthro_mode = "kinematic_preview"
	status_message = "Anthro-01 Kinematic Preview"

	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func set_selected_muscle_group(group_name: String) -> Dictionary:
	ensure_data_loaded()
	var clean := group_name.strip_edges()
	if not _muscle_group_names_map.has(clean):
		return {
			"ok": false,
			"reason": "unknown_muscle_group",
			"selected_muscle_group": selected_muscle_group,
		}
	selected_muscle_group = clean
	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func set_excitation(val: float) -> float:
	ensure_data_loaded()
	if is_finite(val):
		excitation = clampf(val, 0.0, 1.0)
	var state := get_state()
	state_changed.emit(state)
	return excitation


func select_policy(policy_id: String) -> Dictionary:
	ensure_data_loaded()
	var clean := policy_id.strip_edges().to_lower()
	if not VALID_POLICIES.has(clean):
		return {
			"ok": false,
			"reason": "unknown_policy",
			"anthro_policy": anthro_policy,
		}

	anthro_policy = clean
	policy_is_untrained = (anthro_policy == "smoke_untrained")
	policy_warning_text = SMOKE_POLICY_WARNING if policy_is_untrained else ""

	if policy_is_untrained and OS.has_feature("web") and not _web_worker_failed:
		_refresh_web_capability()
		var a_obj: Variant = _get_web_anthro_interface()
		if a_obj != null and not _smoke_policy_raw_json.is_empty() and not policy_loaded_in_worker:
			a_obj.requestLoadPolicy(_smoke_policy_raw_json)

	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func set_pelvis_weld(enabled: bool) -> bool:
	pelvis_weld = enabled
	state_changed.emit(get_state())
	return pelvis_weld


func set_sidecar_url(url: String) -> Dictionary:
	var clean := url.strip_edges()
	if not SoftContactSolverAdapter.is_loopback_url(clean):
		return {
			"ok": false,
			"reason": "loopback_only_enforced",
			"sidecar_url": sidecar_url,
		}
	sidecar_url = clean
	return {
		"ok": true,
		"reason": "",
		"sidecar_url": sidecar_url,
	}


func run_twitch_test(
	duration_s: float = 2.0,
	group_override: String = "",
	excitation_override: float = -1.0
) -> Dictionary:
	ensure_data_loaded()
	if twitch_running:
		var busy := get_state()
		busy["ok"] = false
		busy["reason"] = "twitch_already_running"
		return busy

	if not group_override.strip_edges().is_empty():
		var g_res := set_selected_muscle_group(group_override)
		if not bool(g_res.get("ok", false)):
			return g_res
	if is_finite(excitation_override) and excitation_override >= 0.0:
		excitation = clampf(excitation_override, 0.0, 1.0)

	var safe_dur := clampf(duration_s if is_finite(duration_s) else 2.0, 0.1, 4.0)
	var total_steps := clampi(int(round(safe_dur / DEFAULT_DT_S)), 50, 2000)

	if not motor_lab_open:
		open_motor_lab(motor_lab_robot_id)

	_motor_lab_epoch += 1

	if OS.has_feature("web") and not _web_worker_failed:
		_refresh_web_capability()
		var a_obj: Variant = _get_web_anthro_interface()
		if a_obj != null and not _web_worker_failed:
			twitch_running = true
			twitch_steps_target = total_steps
			twitch_steps_done = 0
			twitch_elapsed_ms = 0.0
			anthro_peak_force_n = 0.0
			anthro_all_finite = true
			anthro_mode = "motor_lab_wasm"

			if not anthro_loaded:
				_pending_twitch_after_load = true
				_pending_twitch_steps = total_steps
				if not anthro_loading:
					load_anthro_in_worker()
				var loading_state := get_state()
				loading_state["ok"] = true
				loading_state["async_pending"] = true
				state_changed.emit(loading_state)
				return loading_state

			if anthro_policy == "smoke_untrained" and not policy_loaded_in_worker and not _smoke_policy_raw_json.is_empty():
				a_obj.requestLoadPolicy(_smoke_policy_raw_json)

			_dispatch_next_wasm_physics_chunk(true)
			var pending_state := get_state()
			pending_state["ok"] = true
			pending_state["async_pending"] = true
			state_changed.emit(pending_state)
			return pending_state

	return _run_deterministic_fallback_twitch(safe_dur, total_steps)


func reset_stand() -> Dictionary:
	ensure_data_loaded()
	_motor_lab_epoch += 1
	twitch_running = false
	twitch_steps_done = 0
	twitch_steps_target = 0
	twitch_elapsed_ms = 0.0
	_pending_twitch_after_load = false
	_pending_twitch_steps = 0
	_physics_inflight = false
	anthro_peak_force_n = 0.0
	anthro_mean_activation = 0.0
	anthro_wrap_points = 0
	anthro_all_finite = true
	last_joint_angles = _extract_key_joint_angles_from_qpos(_standing_qpos)

	var rv := _get_robot_visual(motor_lab_robot_id)
	if rv != null:
		var rig := rv.get_anthro_rig()
		if rig != null:
			rig.apply_qpos(_standing_qpos, false, 0.0, false)
			rig.set_muscle_activations(null, false)
			rig.set_exact_tendon_wrap_points(null, false)
			rig.refresh_muscles_now()
			rv.sync_anthro_sternum_led()

	if OS.has_feature("web") and anthro_loaded and not _web_worker_failed:
		var a_obj: Variant = _get_web_anthro_interface()
		if a_obj != null:
			a_obj.requestResetAnthro(
				JSON.stringify(_packed64_to_array(_standing_qpos)),
				_motor_lab_epoch
			)

	status_message = "Motor Lab Stand Reset"
	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


# ==============================================================================
# Snapshot Ingestion (WASM Worker, Loopback Sidecar, and Unit Tests)
# ==============================================================================

func ingest_kinematics_snapshot(snapshot: Dictionary, target_rig: AnthroRig = null) -> Dictionary:
	ensure_data_loaded()
	if not bool(snapshot.get("ok", true)):
		return {"ok": false, "reason": "invalid_kinematics_snapshot"}

	var wraps_dict := _decode_wrap_points_dict(snapshot)
	var total_pts := int(snapshot.get("total_wrap_points", snapshot.get("totalWrapPoints", 0)))
	if total_pts <= 0 and not wraps_dict.is_empty():
		for tname_var in wraps_dict.keys():
			var pts_var: Variant = wraps_dict[tname_var]
			if pts_var is Array:
				total_pts += (pts_var as Array).size()

	var rig := target_rig
	if rig == null:
		var rid := _kinematics_target_robot_id if not _kinematics_target_robot_id.is_empty() else _exact_wrap_robot_id
		var rv := _get_robot_visual(rid)
		if rv != null:
			rig = rv.get_anthro_rig()

	if rig != null and not wraps_dict.is_empty():
		rig.set_exact_tendon_wrap_points(wraps_dict)

	anthro_wrap_points = total_pts
	if not motor_lab_open and total_pts > 0:
		anthro_mode = "wasm_exact_tendons"
		status_message = "Anthro-01 MuJoCo Exact Tendons (%d pts)" % total_pts

	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func ingest_physics_snapshot(snapshot: Dictionary, target_rig: AnthroRig = null) -> Dictionary:
	ensure_data_loaded()
	if not bool(snapshot.get("ok", true)):
		return {"ok": false, "reason": "invalid_physics_snapshot"}

	var is_reset := bool(snapshot.get("is_reset", false))
	var steps_done := int(snapshot.get("steps_completed", snapshot.get("stepsCompleted", 0)))
	var elapsed_ms := float(snapshot.get("elapsed_ms", snapshot.get("elapsedMs", 0.0)))
	var snap_rt := float(snapshot.get("realtime_ratio", snapshot.get("realtimeRatio", 0.0)))
	var snap_finite := bool(snapshot.get("all_finite", snapshot.get("allFinite", true)))
	var snap_peak := float(snapshot.get("peak_force_n", snapshot.get("peakForceN", 0.0)))
	var snap_mean_act := float(snapshot.get("mean_activation", snapshot.get("meanActivation", 0.0)))
	var total_pts := int(snapshot.get("total_wrap_points", snapshot.get("totalWrapPoints", 0)))

	if snapshot.has("mujoco_version"):
		mujoco_version = str(snapshot.get("mujoco_version", mujoco_version))
	if is_reset:
		anthro_peak_force_n = 0.0
		anthro_mean_activation = 0.0
		anthro_all_finite = snap_finite
	else:
		anthro_all_finite = anthro_all_finite and snap_finite
		if twitch_running and steps_done > 0:
			twitch_steps_done += steps_done
			twitch_elapsed_ms += maxf(0.0, elapsed_ms)
			anthro_peak_force_n = maxf(anthro_peak_force_n, snap_peak)
			if twitch_elapsed_ms > 0.01:
				anthro_realtime_ratio = (float(twitch_steps_done) * DEFAULT_DT_S * 1000.0) / twitch_elapsed_ms
			elif snap_rt > 0.0:
				anthro_realtime_ratio = snap_rt
		else:
			anthro_peak_force_n = snap_peak
			if snap_rt > 0.0:
				anthro_realtime_ratio = snap_rt
		anthro_mean_activation = clampf(snap_mean_act, 0.0, 1.0)

	var wraps_dict := _decode_wrap_points_dict(snapshot)
	if total_pts <= 0 and not wraps_dict.is_empty():
		for tname_var in wraps_dict.keys():
			var pts_var: Variant = wraps_dict[tname_var]
			if pts_var is Array:
				total_pts += (pts_var as Array).size()
	if is_reset:
		anthro_wrap_points = 0
	elif total_pts > 0:
		anthro_wrap_points = total_pts

	var rv := _get_robot_visual(motor_lab_robot_id)
	var rig := target_rig
	if rig == null and rv != null:
		rig = rv.get_anthro_rig()

	var qpos_raw: Variant = snapshot.get("qpos", null)
	if qpos_raw is Array and (qpos_raw as Array).size() >= _standing_qpos.size():
		var q64 := PackedFloat64Array()
		q64.resize(_standing_qpos.size())
		for i in range(_standing_qpos.size()):
			q64[i] = float((qpos_raw as Array)[i])
		last_joint_angles = _extract_key_joint_angles_from_qpos(q64)
		if rig != null:
			rig.apply_qpos(q64, false, 0.0, false)

	var j_angles_raw: Variant = snapshot.get("joint_angles", snapshot.get("jointAngles", null))
	if j_angles_raw is Dictionary and not (j_angles_raw as Dictionary).is_empty():
		for k in KEY_JOINT_MAP.keys():
			if (j_angles_raw as Dictionary).has(k):
				last_joint_angles[k] = float((j_angles_raw as Dictionary)[k])

	if rig != null:
		if is_reset:
			rig.set_muscle_activations(null, false)
			rig.set_exact_tendon_wrap_points(null, false)
		else:
			var acts_raw: Variant = snapshot.get("activations", null)
			if acts_raw is Array and not (acts_raw as Array).is_empty():
				rig.set_muscle_activations(acts_raw, false)
			if not wraps_dict.is_empty():
				rig.set_exact_tendon_wrap_points(wraps_dict, false)
		rig.refresh_muscles_now()
		if rv != null:
			rv.sync_anthro_sternum_led()

	anthro_loaded = true
	if motor_lab_open:
		anthro_mode = "motor_lab_wasm"
	elif total_pts > 0:
		anthro_mode = "wasm_exact_tendons"

	if twitch_running:
		if not anthro_all_finite or twitch_steps_done >= twitch_steps_target:
			twitch_running = false
			status_message = "Motor Lab Twitch Complete (%.2fx RT | Peak %.1f N)" % [
				anthro_realtime_ratio,
				anthro_peak_force_n,
			]
			var done_state := get_state()
			done_state["ok"] = true
			state_changed.emit(done_state)
			twitch_completed.emit(done_state)
			return done_state
		else:
			status_message = "Motor Lab Stepping (%d/%d | %.2fx RT)" % [
				twitch_steps_done,
				twitch_steps_target,
				anthro_realtime_ratio,
			]
			if OS.has_feature("web") and not _web_worker_failed:
				_dispatch_next_wasm_physics_chunk(false)

	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func get_state() -> Dictionary:
	ensure_data_loaded()
	var backend_label := "mujoco_wasm_%s" % mujoco_version if (anthro_loaded and not _web_worker_failed) else "kinematic_preview"
	return {
		"anthroLoaded": anthro_loaded,
		"anthroMode": anthro_mode,
		"anthroWrapPoints": anthro_wrap_points,
		"anthroPolicy": anthro_policy,
		"anthroRealtimeRatio": snappedf(anthro_realtime_ratio, 0.001),
		"anthroPeakForceN": snappedf(anthro_peak_force_n, 0.01),
		"anthroAllFinite": anthro_all_finite,
		"motorLabOpen": motor_lab_open,
		"anthro_loaded": anthro_loaded,
		"anthro_loading": anthro_loading,
		"anthro_mode": anthro_mode,
		"anthro_wrap_points": anthro_wrap_points,
		"anthro_policy": anthro_policy,
		"policy_is_untrained": policy_is_untrained,
		"policy_warning_text": policy_warning_text,
		"policy_loaded_in_worker": policy_loaded_in_worker,
		"anthro_realtime_ratio": snappedf(anthro_realtime_ratio, 0.001),
		"anthro_peak_force_n": snappedf(anthro_peak_force_n, 0.01),
		"anthro_mean_activation": snappedf(anthro_mean_activation, 0.0001),
		"anthro_all_finite": anthro_all_finite,
		"motor_lab_open": motor_lab_open,
		"motor_lab_robot_id": motor_lab_robot_id,
		"selected_muscle_group": selected_muscle_group,
		"excitation": snappedf(excitation, 0.001),
		"pelvis_weld": pelvis_weld,
		"twitch_running": twitch_running,
		"twitch_steps_done": twitch_steps_done,
		"twitch_steps_target": twitch_steps_target,
		"joint_angles": last_joint_angles.duplicate(true),
		"mujoco_version": mujoco_version,
		"backend_label": backend_label,
		"expected_physics_sha256": expected_physics_sha256,
		"loaded_physics_sha256": loaded_physics_sha256,
		"live_anthro_digest": live_anthro_digest,
		"live_policy_count": live_policies.size(),
		"live_hot_reload_count": live_hot_reload_count,
		"sidecar_url": sidecar_url,
		"status_message": status_message,
	}


# ==============================================================================
# Internal Helpers, Deterministic Fallback & Web JavaScriptBridge
# ==============================================================================

func _run_deterministic_fallback_twitch(duration_s: float, total_steps: int) -> Dictionary:
	var qpos := _standing_qpos.duplicate()
	var n_m := _muscle_max_forces.size()
	var acts := PackedFloat32Array()
	acts.resize(n_m)
	acts.fill(0.08)

	var peak_f := 0.0
	var eff_exc := clampf(excitation, 0.0, 1.0)
	if anthro_policy == "smoke_untrained":
		# Deterministic untrained policy pipeline preview across all 416 muscles
		for i in range(n_m):
			var a := clampf(0.06 + 0.14 * absf(sin(float(i + 1) * 0.37 + duration_s)), 0.0, 1.0)
			acts[i] = a
			peak_f = maxf(peak_f, a * _muscle_max_forces[i])
		_apply_fallback_joint_delta(qpos, "elbow_flexion_r", 0.35)
		_apply_fallback_joint_delta(qpos, "shoulder_elv_r", 0.22)
		_apply_fallback_joint_delta(qpos, "knee_angle_r", 0.12)
	else:
		var indices := get_muscle_group_indices(selected_muscle_group)
		for idx in indices:
			if idx >= 0 and idx < n_m:
				acts[idx] = eff_exc
				peak_f = maxf(peak_f, eff_exc * _muscle_max_forces[idx])
		_apply_fallback_group_deflection(qpos, selected_muscle_group, eff_exc)

	qpos = AnthroRig.apply_couplings(qpos)
	var act_sum := 0.0
	for i in range(n_m):
		act_sum += acts[i]

	anthro_mode = "motor_lab_kinematic_fallback"
	anthro_peak_force_n = peak_f
	anthro_mean_activation = act_sum / float(maxi(1, n_m))
	anthro_all_finite = true
	anthro_realtime_ratio = 1.0
	twitch_running = false
	twitch_steps_target = total_steps
	twitch_steps_done = total_steps
	last_joint_angles = _extract_key_joint_angles_from_qpos(qpos)
	status_message = "Motor Lab Kinematic Fallback (%s | Peak %.1f N)" % [
		selected_muscle_group if not policy_is_untrained else "smoke_untrained",
		anthro_peak_force_n,
	]

	var rv := _get_robot_visual(motor_lab_robot_id)
	if rv != null:
		var rig := rv.get_anthro_rig()
		if rig != null:
			rig.apply_qpos(qpos, false, 0.0, false)
			rig.set_muscle_activations(acts, false)
			rig.refresh_muscles_now()
			rv.sync_anthro_sternum_led()

	var state := get_state()
	state["ok"] = true
	state["async_pending"] = false
	state_changed.emit(state)
	twitch_completed.emit(state)
	return state


func _apply_fallback_joint_delta(qpos: PackedFloat64Array, joint_name: String, delta_rad: float) -> void:
	if not _joint_qposadr_by_name.has(joint_name):
		return
	var adr := int(_joint_qposadr_by_name[joint_name])
	if adr >= 0 and adr < qpos.size():
		qpos[adr] += delta_rad


func _apply_fallback_group_deflection(qpos: PackedFloat64Array, group_name: String, exc: float) -> void:
	var g := group_name.to_lower()
	if g.contains("elbow-flexor"):
		_apply_fallback_joint_delta(qpos, "elbow_flexion_r", 1.35 * exc)
		_apply_fallback_joint_delta(qpos, "elbow_flexion_l", 1.35 * exc)
	elif g.contains("elbow-extensor"):
		_apply_fallback_joint_delta(qpos, "elbow_flexion_r", 0.05 * exc)
	elif g.contains("shoulder-abductor"):
		_apply_fallback_joint_delta(qpos, "shoulder_elv_r", 0.85 * exc)
		_apply_fallback_joint_delta(qpos, "shoulder_elv_l", 0.85 * exc)
	elif g.contains("shoulder"):
		_apply_fallback_joint_delta(qpos, "shoulder_elv_r", 0.45 * exc)
	elif g.contains("hand") or g.contains("wrist"):
		_apply_fallback_joint_delta(qpos, "mcp2_flexion_r", 0.95 * exc)
		_apply_fallback_joint_delta(qpos, "mcp3_flexion_r", 0.95 * exc)
		_apply_fallback_joint_delta(qpos, "mcp4_flexion_r", 0.95 * exc)
		_apply_fallback_joint_delta(qpos, "mcp5_flexion_r", 0.95 * exc)
	elif g.contains("knee") or g.contains("hamstring"):
		_apply_fallback_joint_delta(qpos, "knee_angle_r", 0.55 * exc)
	elif g.contains("ankle"):
		_apply_fallback_joint_delta(qpos, "ankle_angle_r", 0.30 * exc)
	elif g.contains("hip"):
		_apply_fallback_joint_delta(qpos, "hip_flexion_r", 0.40 * exc)
	else:
		_apply_fallback_joint_delta(qpos, "flex_extension", 0.18 * exc)


func _dispatch_next_wasm_physics_chunk(reset_standing: bool) -> void:
	if _physics_inflight or not OS.has_feature("web") or _web_worker_failed:
		return
	var a_obj: Variant = _get_web_anthro_interface()
	if a_obj == null:
		return
	var remaining := maxi(0, twitch_steps_target - twitch_steps_done)
	if remaining <= 0:
		twitch_running = false
		return
	var chunk := mini(TWITCH_CHUNK_STEPS, remaining)
	var use_pol := (anthro_policy == "smoke_untrained")
	var grp_exc: Dictionary = {}
	if not use_pol:
		grp_exc[selected_muscle_group] = excitation
	var opts := {
		"steps": chunk,
		"groupExcitations": grp_exc,
		"usePolicy": use_pol,
		"pelvisWeld": pelvis_weld,
		"phase": 0.0,
		"resetToStanding": reset_standing,
		"epoch": _motor_lab_epoch,
	}
	_physics_inflight_epoch = _motor_lab_epoch
	_physics_inflight = true
	var ok_req: Variant = a_obj.requestPhysics(JSON.stringify(opts))
	if not _js_call_succeeded(ok_req):
		_physics_inflight = false
		twitch_running = false


func _decode_wrap_points_dict(snapshot: Dictionary) -> Dictionary:
	var direct: Variant = snapshot.get("wrap_points_by_tendon", null)
	if direct is Dictionary and not (direct as Dictionary).is_empty():
		return direct as Dictionary

	var flat_raw: Variant = snapshot.get("wrap_points_flat", null)
	var counts_raw: Variant = snapshot.get("wrap_counts", null)
	if not (flat_raw is Array) or not (counts_raw is Array):
		return {}

	var flat: Array = flat_raw as Array
	var counts: Array = counts_raw as Array
	var out: Dictionary = {}
	var ptr := 0
	var nt := mini(counts.size(), _tendon_names.size())
	var flat_len := flat.size()
	for t in range(nt):
		var num := int(counts[t])
		if num < 2:
			ptr += maxi(0, num) * 3
			continue
		var pts: Array[Vector3] = []
		pts.resize(num)
		var valid := true
		for k in range(num):
			if ptr + 2 >= flat_len:
				valid = false
				break
			pts[k] = Vector3(float(flat[ptr]), float(flat[ptr + 1]), float(flat[ptr + 2]))
			ptr += 3
		if valid:
			var tname := _tendon_names[t]
			if not tname.is_empty():
				out[tname] = pts
	return out


func _extract_key_joint_angles_from_qpos(qpos: PackedFloat64Array) -> Dictionary:
	var out: Dictionary = {}
	for alias in KEY_JOINT_MAP.keys():
		var jname := str(KEY_JOINT_MAP[alias])
		var adr := int(_joint_qposadr_by_name.get(jname, -1))
		if adr >= 0 and adr < qpos.size():
			out[alias] = snappedf(rad_to_deg(float(qpos[adr])), 0.01)
		else:
			out[alias] = 0.0
	return out


func _packed64_to_array(arr: PackedFloat64Array) -> Array:
	var out: Array = []
	out.resize(arr.size())
	for i in range(arr.size()):
		out[i] = float(arr[i])
	return out


func _get_robot_visual(rid: String) -> RobotVisual3D:
	if rid.is_empty() or not robot_visuals_ref.has(rid):
		return null
	var rv := robot_visuals_ref[rid] as RobotVisual3D
	if rv != null and is_instance_valid(rv):
		return rv
	return null


func _set_robot_motor_lab_override(rid: String, enabled: bool) -> void:
	var rv := _get_robot_visual(rid)
	if rv != null:
		rv.set_motor_lab_override(enabled)


func _clear_rig_motor_lab_overrides(rid: String) -> void:
	var rv := _get_robot_visual(rid)
	if rv == null:
		return
	rv.set_motor_lab_override(false)
	var rig := rv.get_anthro_rig()
	if rig != null:
		rig.set_muscle_activations(null, false)
		rig.set_exact_tendon_wrap_points(null, false)
		rig.refresh_muscles_now()


func _js_call_succeeded(ret: Variant) -> bool:
	if ret == null:
		return true
	if ret is bool:
		return bool(ret)
	if ret is Dictionary:
		return bool((ret as Dictionary).get("ok", false))
	return false


func _get_web_anthro_interface() -> Variant:
	if not OS.has_feature("web"):
		return null
	var win := JavaScriptBridge.get_interface("window")
	if win == null:
		return null
	return win.__LIVING_SETTLEMENT_ANTHRO__


func _refresh_web_capability() -> void:
	if not OS.has_feature("web"):
		_web_available = false
		return
	var a_obj: Variant = _get_web_anthro_interface()
	_web_available = (a_obj != null)
	if _web_available:
		if bool(a_obj.workerFailed):
			_web_worker_failed = true
			anthro_loaded = false
		_wire_web_callbacks()


func _wire_web_callbacks() -> void:
	if _js_wired or not OS.has_feature("web"):
		return
	var a_obj: Variant = _get_web_anthro_interface()
	if a_obj == null:
		return

	var cb_loaded := JavaScriptBridge.create_callback(_on_js_anthro_loaded)
	var cb_kin := JavaScriptBridge.create_callback(_on_js_anthro_kinematics)
	var cb_phys := JavaScriptBridge.create_callback(_on_js_anthro_physics)
	var cb_pol := JavaScriptBridge.create_callback(_on_js_policy_loaded)
	var cb_err := JavaScriptBridge.create_callback(_on_js_anthro_error)

	# Retain all callback references on self so GDScript GC never frees them.
	_js_callbacks.append(cb_loaded)
	_js_callbacks.append(cb_kin)
	_js_callbacks.append(cb_phys)
	_js_callbacks.append(cb_pol)
	_js_callbacks.append(cb_err)

	a_obj._onAnthroLoaded = cb_loaded
	a_obj._onAnthroKinematics = cb_kin
	a_obj._onAnthroPhysics = cb_phys
	a_obj._onPolicyLoaded = cb_pol
	a_obj._onAnthroError = cb_err
	_js_wired = true


func _on_js_anthro_loaded(js_args: Array) -> void:
	anthro_loading = false
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	anthro_loaded = bool(d.get("ok", false))
	loaded_physics_sha256 = str(d.get("sha256", "")).strip_edges().to_lower()
	if d.has("mujocoVersion"):
		mujoco_version = str(d.get("mujocoVersion", mujoco_version))
	var ja: Variant = d.get("jointAngles", null)
	if ja is Dictionary:
		for k in KEY_JOINT_MAP.keys():
			if (ja as Dictionary).has(k):
				last_joint_angles[k] = float((ja as Dictionary)[k])

	if anthro_loaded:
		if motor_lab_open:
			anthro_mode = "motor_lab_wasm"
			anthro_wrap_points = int(d.get("totalWrapPoints", 0))
			status_message = "Motor Lab Active (MuJoCo %s WASM)" % mujoco_version
		else:
			anthro_mode = "kinematic_preview"
			anthro_wrap_points = 0
			status_message = "Anthro-01 Kinematic Preview"

		if _pending_twitch_after_load and motor_lab_open:
			_pending_twitch_after_load = false
			var a_obj: Variant = _get_web_anthro_interface()
			if a_obj != null and anthro_policy == "smoke_untrained" and not policy_loaded_in_worker and not _smoke_policy_raw_json.is_empty():
				a_obj.requestLoadPolicy(_smoke_policy_raw_json)
			_dispatch_next_wasm_physics_chunk(true)
		else:
			_pending_twitch_after_load = false

	state_changed.emit(get_state())


func _on_js_anthro_kinematics(js_args: Array) -> void:
	if js_args.is_empty():
		_kinematics_inflight = false
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		_kinematics_inflight = false
		return
	var d := parsed as Dictionary
	var reply_epoch := int(d.get("epoch", -1))
	if reply_epoch == _kinematics_inflight_epoch:
		_kinematics_inflight = false
	if motor_lab_open or reply_epoch != _kinematics_epoch:
		return
	var rid := _kinematics_target_robot_id
	var rv := _get_robot_visual(rid)
	if rv == null:
		return
	var rig := rv.get_anthro_rig()
	if rig == null:
		return
	var rpos := rv.global_position if rv.is_inside_tree() else rv.position
	var dist := _last_sync_player_pos.distance_to(rpos)
	if not should_use_exact_tendon_wrapping(_last_sync_quality_tier, rv.covering, dist, null, rv.covering_opacity):
		return
	_kinematics_inflight = false
	ingest_kinematics_snapshot(d, rig)


func _on_js_anthro_physics(js_args: Array) -> void:
	if js_args.is_empty():
		_physics_inflight = false
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		_physics_inflight = false
		return
	var d := parsed as Dictionary
	var reply_epoch := int(d.get("epoch", -1))
	var is_reset := bool(d.get("is_reset", false))
	if not is_reset and reply_epoch == _physics_inflight_epoch:
		_physics_inflight = false
	if not motor_lab_open or reply_epoch != _motor_lab_epoch:
		return
	if not is_reset:
		_physics_inflight = false
	ingest_physics_snapshot(d)


func _on_js_policy_loaded(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if parsed is Dictionary and bool((parsed as Dictionary).get("ok", false)):
		policy_loaded_in_worker = true
		state_changed.emit(get_state())


func _on_js_anthro_error(js_args: Array) -> void:
	anthro_loading = false
	_kinematics_inflight = false
	_physics_inflight = false
	twitch_running = false
	_pending_twitch_after_load = false
	_pending_twitch_steps = 0
	_kinematics_epoch += 1
	_motor_lab_epoch += 1
	var err_text := str(js_args[0]).strip_edges() if js_args.size() > 0 else "anthro_worker_error"
	var a_obj: Variant = _get_web_anthro_interface()
	if a_obj != null:
		var js_loaded := bool(a_obj.anthroLoaded)
		var js_failed := bool(a_obj.workerFailed)
		if not js_loaded or js_failed:
			anthro_loaded = false
		if js_failed:
			_web_worker_failed = true
	else:
		anthro_loaded = false
	if (
		err_text.contains("mujoco_worker_")
		or err_text.contains("mujoco_wasm_worker_error")
		or err_text.contains("worker_unavailable")
		or err_text.contains("worker_disposed")
	):
		_web_worker_failed = true
		anthro_loaded = false
	if not anthro_loaded or _web_worker_failed:
		anthro_wrap_points = 0
		if not _exact_wrap_robot_id.is_empty():
			var erv := _get_robot_visual(_exact_wrap_robot_id)
			if erv != null:
				var erig := erv.get_anthro_rig()
				if erig != null and erig.is_exact_wrap_mode_active():
					erig.set_exact_tendon_wrap_points(null)
			_exact_wrap_robot_id = ""
	status_message = "Anthro-01 Fallback (%s)" % err_text
	anthro_mode = "motor_lab_kinematic_fallback" if motor_lab_open else "kinematic_preview"
	state_changed.emit(get_state())
