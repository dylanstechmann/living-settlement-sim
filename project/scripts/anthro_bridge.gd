class_name AnthroBridge
extends Node

signal state_changed(state: Dictionary)
signal twitch_completed(summary: Dictionary)
signal policies_changed(policies: Array)
signal policy_upload_completed(result: Dictionary)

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

const MAX_POLICY_JSON_BYTES := 16 * 1024 * 1024
const POLICY_SCHEMA := "humanoid-robotics/anthro-policy/1"
const POLICY_OBS_DIM := 1515
const POLICY_ACTION_DIM := 416
const POLICY_MIN_TRAINED_STEPS := 100000
const MAX_UPLOADED_POLICIES := 16
const MAX_LAYER_DIM := 16384
const MAX_NESTED_ARRAY_DEPTH := 4
const FLOAT32_MAX_FINITE := 3.4028234e38
const VALID_POLICY_ACTIVATIONS: Array[String] = ["tanh", "relu", "linear"]
const VALID_POLICY_SQUASHES: Array[String] = ["clip_0_1", "none"]
const RESERVED_POLICY_IDS: Array[String] = ["manual", "smoke_untrained", "__proto__", "constructor", "prototype"]
const FORBIDDEN_POLICY_KEYS: Array[String] = ["__proto__", "constructor", "prototype"]
const VALID_POLICIES: Array[String] = ["manual", "smoke_untrained"]
const SMOKE_POLICY_LABEL := "smoke_untrained (2,000 steps - untrained pipeline check)"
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
var available_policies: Array[Dictionary] = []
var hub_discovered_policies: Array[Dictionary] = []
var last_policy_upload_result: Dictionary = {}

var showcase_player: AnthroShowcasePlayer = AnthroShowcasePlayer.new()
var showcase_loaded: bool = false
var showcase_active: bool = false
var showcase_playing: bool = false
var showcase_loop: bool = true
var showcase_clip_id: String = ""
var showcase_time_s: float = 0.0
var showcase_duration_s: float = 0.0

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
var _uploaded_policy_raw_json: Dictionary = {}
var _loaded_worker_policy_id: String = ""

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
			a_obj._onPolicyRegistered = null
			a_obj._onPolicyRejected = null
			a_obj._onPolicyUploadResult = null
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

	_seed_default_available_policies()
	_load_bundled_showcase_clips()
	last_joint_angles = _extract_key_joint_angles_from_qpos(_standing_qpos)
	_data_loaded = true
	return true


func _load_bundled_showcase_clips() -> void:
	showcase_loaded = false
	var res := showcase_player.load_from_file(AnthroShowcasePlayer.SHOWCASE_CLIPS_PATH)
	if bool(res.get("ok", false)):
		showcase_loaded = true
		var clips := showcase_player.get_clip_list()
		if not clips.is_empty():
			if showcase_clip_id.is_empty() or not showcase_player.has_clip(showcase_clip_id):
				showcase_clip_id = str(clips[0].get("clip_id", ""))
			var meta := showcase_player.get_clip_meta(showcase_clip_id)
			showcase_duration_s = float(meta.get("duration_s", 0.0))


func get_showcase_clips() -> Array[Dictionary]:
	ensure_data_loaded()
	return showcase_player.get_clip_list()


func get_showcase_state() -> Dictionary:
	ensure_data_loaded()
	var meta := showcase_player.get_clip_meta(showcase_clip_id) if showcase_loaded and not showcase_clip_id.is_empty() else {}
	var prog := clampf(showcase_time_s / maxf(1e-6, showcase_duration_s), 0.0, 1.0) if showcase_duration_s > 0.0 else 0.0
	return {
		"loaded": showcase_loaded,
		"active": showcase_active,
		"playing": showcase_playing,
		"loop": showcase_loop,
		"clip_id": showcase_clip_id,
		"time_s": snappedf(showcase_time_s, 0.001),
		"duration_s": snappedf(showcase_duration_s, 0.001),
		"progress": snappedf(prog, 0.001),
		"clip_count": showcase_player.get_clip_list().size() if showcase_loaded else 0,
		"active_clip_meta": meta,
		"simulation_only": true,
		"physical_operation_authorized": false,
	}


func select_showcase_clip(clip_id: String, apply_frame: bool = true) -> Dictionary:
	ensure_data_loaded()
	if not showcase_loaded:
		return {"ok": false, "reason": "showcase_not_loaded", "error": showcase_player.last_error}
	var clean_id := clip_id.strip_edges()
	if not showcase_player.has_clip(clean_id):
		return {"ok": false, "reason": "unknown_showcase_clip", "error": "Unknown clip: %s" % clean_id}
	showcase_clip_id = clean_id
	var meta := showcase_player.get_clip_meta(clean_id)
	showcase_duration_s = float(meta.get("duration_s", 0.0))
	showcase_time_s = 0.0
	if apply_frame:
		showcase_active = true
		anthro_mode = "showcase_clip_replay"
		status_message = "Showcase Clip: %s (SIMULATION ONLY)" % str(meta.get("title", clean_id))
		_apply_current_showcase_frame(0.0)
	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func play_showcase_clip(clip_id: String = "", loop: bool = true) -> Dictionary:
	ensure_data_loaded()
	if not showcase_loaded:
		return {"ok": false, "reason": "showcase_not_loaded", "error": showcase_player.last_error}
	var target_id := clip_id.strip_edges() if not clip_id.strip_edges().is_empty() else showcase_clip_id
	if target_id.is_empty():
		var clips := showcase_player.get_clip_list()
		if clips.is_empty():
			return {"ok": false, "reason": "showcase_empty", "error": "No showcase clips available"}
		target_id = str(clips[0].get("clip_id", ""))
	if not showcase_player.has_clip(target_id):
		return {"ok": false, "reason": "unknown_showcase_clip", "error": "Unknown clip: %s" % target_id}
	if not motor_lab_open:
		open_motor_lab(motor_lab_robot_id)
	if twitch_running:
		twitch_running = false
		_pending_twitch_after_load = false
		_physics_inflight = false
	var switched := (target_id != showcase_clip_id)
	showcase_clip_id = target_id
	var meta := showcase_player.get_clip_meta(target_id)
	showcase_duration_s = float(meta.get("duration_s", 0.0))
	if switched or showcase_time_s >= showcase_duration_s:
		showcase_time_s = 0.0
	showcase_loop = loop
	showcase_active = true
	showcase_playing = true
	anthro_mode = "showcase_clip_replay"
	status_message = "Replaying %s (SIMULATION ONLY)" % str(meta.get("title", target_id))
	_apply_current_showcase_frame(0.0)
	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func pause_showcase_clip() -> Dictionary:
	ensure_data_loaded()
	showcase_playing = false
	if showcase_active:
		var meta := showcase_player.get_clip_meta(showcase_clip_id)
		status_message = "Paused %s @ %.2fs (SIMULATION ONLY)" % [str(meta.get("title", showcase_clip_id)), showcase_time_s]
	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func seek_showcase_clip(time_s: float) -> Dictionary:
	ensure_data_loaded()
	if not showcase_loaded or showcase_clip_id.is_empty():
		return {"ok": false, "reason": "showcase_not_loaded", "error": "Showcase clip not loaded"}
	if not motor_lab_open:
		open_motor_lab(motor_lab_robot_id)
	var safe_t := clampf(time_s if is_finite(time_s) else 0.0, 0.0, maxf(0.0, showcase_duration_s))
	showcase_time_s = safe_t
	showcase_active = true
	anthro_mode = "showcase_clip_replay"
	_apply_current_showcase_frame(0.0)
	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func stop_showcase_clip(restore_stand: bool = true) -> Dictionary:
	ensure_data_loaded()
	showcase_playing = false
	showcase_active = false
	showcase_time_s = 0.0
	var rv := _get_robot_visual(motor_lab_robot_id)
	if rv != null:
		var rig := rv.get_anthro_rig()
		if rig != null:
			showcase_player.clear_props(rig)
			if restore_stand:
				rig.apply_qpos(_standing_qpos, false, 0.0, false)
				rig.set_muscle_activations(null, false)
				rig.refresh_muscles_now()
				rv.sync_anthro_sternum_led()
	if motor_lab_open:
		anthro_mode = "motor_lab_wasm" if (OS.has_feature("web") and _web_available and not _web_worker_failed) else "motor_lab_kinematic_fallback"
		status_message = "Showcase Stopped (Motor Lab Ready)"
	var state := get_state()
	state["ok"] = true
	state_changed.emit(state)
	return state


func step_showcase_playback(delta: float) -> void:
	if not (showcase_loaded and showcase_active and showcase_playing and motor_lab_open):
		return
	if showcase_clip_id.is_empty() or showcase_duration_s <= 0.0:
		return
	var dt := clampf(delta if is_finite(delta) else 0.0, 0.0, 0.1)
	if dt <= 0.0:
		return
	showcase_time_s += dt
	if showcase_time_s >= showcase_duration_s:
		if showcase_loop:
			showcase_time_s = fposmod(showcase_time_s, showcase_duration_s)
		else:
			showcase_time_s = showcase_duration_s
			showcase_playing = false
	_apply_current_showcase_frame(dt)


func _apply_current_showcase_frame(dt: float) -> void:
	if not showcase_loaded or showcase_clip_id.is_empty():
		return
	var rv := _get_robot_visual(motor_lab_robot_id)
	var rig := rv.get_anthro_rig() if rv != null else null
	if rig != null:
		var sample := showcase_player.apply_to_rig(rig, showcase_clip_id, showcase_time_s, dt)
		if bool(sample.get("ok", false)):
			var qpos: PackedFloat64Array = sample["qpos"] as PackedFloat64Array
			last_joint_angles = _extract_key_joint_angles_from_qpos(qpos)
			rv.sync_anthro_sternum_led()
	else:
		var sample := showcase_player.sample_frame(showcase_clip_id, showcase_time_s)
		if bool(sample.get("ok", false)):
			var qpos: PackedFloat64Array = sample["qpos"] as PackedFloat64Array
			last_joint_angles = _extract_key_joint_angles_from_qpos(qpos)


func _seed_default_available_policies() -> void:
	if not available_policies.is_empty():
		return
	var smoke_steps := int(_smoke_policy_meta.get("training_steps", 2000))
	var smoke_quality := str(_smoke_policy_meta.get("quality", "smoke_untrained"))
	var smoke_sha := str(_smoke_policy_meta.get("physics_xml_sha256", expected_physics_sha256)).strip_edges().to_lower()
	available_policies.append({
		"id": "smoke_untrained",
		"label": SMOKE_POLICY_LABEL,
		"quality": smoke_quality,
		"training_steps": smoke_steps,
		"task": str(_smoke_policy_meta.get("task", "stand_balance")),
		"source": "bundled",
		"is_untrained": true,
		"simulation_only": true,
		"physics_xml_sha256": smoke_sha,
		"disclaimer": str(_smoke_policy_meta.get("disclaimer", "")),
	})


func get_available_policies() -> Array[Dictionary]:
	ensure_data_loaded()
	var out: Array[Dictionary] = []
	for entry in available_policies:
		out.append(entry.duplicate(true))
	return out


func set_hub_discovered_policies(policies: Array) -> void:
	ensure_data_loaded()
	hub_discovered_policies.clear()
	var seen: Dictionary = {}
	for item in policies:
		if not (item is Dictionary):
			continue
		var d := item as Dictionary
		var pid := str(d.get("policy_id", d.get("id", ""))).strip_edges()
		if not is_valid_policy_id(pid) or RESERVED_POLICY_IDS.has(pid.to_lower()) or seen.has(pid):
			continue
		seen[pid] = true
		var qual := str(d.get("quality", "hub_policy")).strip_edges()
		if qual.is_empty():
			qual = "hub_policy"
		var steps := maxi(0, int(d.get("training_steps", 0)))
		var is_untr := bool(d.get("is_untrained", _compute_policy_is_untrained(qual, steps)))
		var entry := {
			"id": pid,
			"policy_id": pid,
			"filename": str(d.get("filename", "%s.json" % pid)),
			"quality": qual,
			"training_steps": steps,
			"task": str(d.get("task", "stand_balance")),
			"is_untrained": is_untr,
			"physics_xml_sha256": str(d.get("physics_xml_sha256", "")).strip_edges().to_lower(),
			"source_relpath": str(d.get("source_relpath", "")),
			"bytes": maxi(0, int(d.get("bytes", 0))),
			"mtime_utc": str(d.get("mtime_utc", "")),
			"source": "hub_repo",
			"simulation_only": true,
		}
		entry["label"] = format_policy_label(entry)
		hub_discovered_policies.append(entry)
	policies_changed.emit(get_available_policies())
	state_changed.emit(get_state())


func get_hub_discovered_policies() -> Array[Dictionary]:
	ensure_data_loaded()
	var out: Array[Dictionary] = []
	for entry in hub_discovered_policies:
		out.append(entry.duplicate(true))
	return out


func get_active_policy_info() -> Dictionary:
	ensure_data_loaded()
	if anthro_policy == "manual":
		return {
			"id": "manual",
			"label": "Manual Muscle Excitation",
			"quality": "manual",
			"training_steps": 0,
			"task": "manual",
			"source": "builtin",
			"is_untrained": false,
			"simulation_only": true,
			"physics_xml_sha256": "",
		}
	for entry in available_policies:
		if str(entry.get("id", "")) == anthro_policy:
			return entry.duplicate(true)
	return {}


static func is_valid_policy_id(policy_id: String) -> bool:
	var clean := policy_id.strip_edges()
	if clean.is_empty() or clean.length() > 64:
		return false
	for i in range(clean.length()):
		var c := clean.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 45
			or c == 46
			or c == 95
		)
		if not ok:
			return false
	return true


static func _is_pure_ascii_str(text: String) -> bool:
	for i in range(text.length()):
		var c := text.unicode_at(i)
		if c < 32 or c > 126:
			return false
	return true


static func _find_forbidden_policy_key(dict: Dictionary) -> String:
	for k in FORBIDDEN_POLICY_KEYS:
		if dict.has(k):
			return k
	return ""


static func _is_strict_json_number(val: Variant) -> bool:
	var tv := typeof(val)
	if tv != TYPE_INT and tv != TYPE_FLOAT:
		return false
	var f := float(val)
	return not is_nan(f) and not is_inf(f)


static func _is_strict_float32_json_number(val: Variant) -> bool:
	if not _is_strict_json_number(val):
		return false
	var f := float(val)
	return absf(f) <= FLOAT32_MAX_FINITE


static func _is_strict_json_int(val: Variant) -> bool:
	var tv := typeof(val)
	if tv == TYPE_INT:
		return true
	if tv == TYPE_FLOAT:
		var f := float(val)
		if is_nan(f) or is_inf(f):
			return false
		return f == floor(f)
	return false


static func _is_valid_strict_base64(raw: String) -> bool:
	var clean := raw.strip_edges()
	var n := clean.length()
	if n == 0 or (n % 4) != 0:
		return false
	var pad_count := 0
	for i in range(n):
		var c := clean.unicode_at(i)
		if c == 61: # '='
			pad_count += 1
			if pad_count > 2 or i < n - 2:
				return false
			continue
		if pad_count > 0:
			return false
		var ok := (
			(c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or (c >= 48 and c <= 57)
			or c == 43
			or c == 47
		)
		if not ok:
			return false
	return true


static func _validate_strict_float_array(
	arr_var: Variant,
	expected_len: int,
	field_name: String,
	reason_code: String,
	has_min: bool = false,
	min_val: float = 0.0,
	strict_gt: bool = false
) -> Dictionary:
	if not (arr_var is Array):
		return {
			"ok": false,
			"reason": reason_code,
			"error": "Policy %s must be an array of length %d" % [field_name, expected_len],
		}
	var arr := arr_var as Array
	if arr.size() != expected_len:
		return {
			"ok": false,
			"reason": reason_code,
			"error": "Policy %s length %d != %d" % [field_name, arr.size(), expected_len],
		}
	for i in range(expected_len):
		var item: Variant = arr[i]
		if not _is_strict_float32_json_number(item):
			return {
				"ok": false,
				"reason": reason_code,
				"error": "Policy %s[%d] must be a finite Float32 number" % [field_name, i],
			}
		var fv := float(item)
		if has_min:
			if (strict_gt and fv <= min_val) or (not strict_gt and fv < min_val):
				return {
					"ok": false,
					"reason": reason_code,
					"error": "Policy %s[%d]=%s violates lower bound %s" % [field_name, i, str(fv), str(min_val)],
				}
	return {"ok": true}


static func _validate_nested_numeric_array(
	arr_var: Variant,
	field_name: String,
	reason_code: String,
	depth: int = 0
) -> Dictionary:
	if depth > MAX_NESTED_ARRAY_DEPTH:
		return {
			"ok": false,
			"reason": reason_code,
			"error": "Policy %s exceeds max nesting depth %d" % [field_name, MAX_NESTED_ARRAY_DEPTH],
		}
	if not (arr_var is Array):
		return {"ok": false, "reason": reason_code, "error": "Policy %s must be an array" % field_name}
	var arr := arr_var as Array
	for i in range(arr.size()):
		var item: Variant = arr[i]
		if item is Array:
			var sub := _validate_nested_numeric_array(item, "%s[%d]" % [field_name, i], reason_code, depth + 1)
			if not bool(sub.get("ok", false)):
				return sub
		elif not _is_strict_float32_json_number(item):
			return {
				"ok": false,
				"reason": reason_code,
				"error": "Policy %s[%d] contains non-numeric or non-Float32-finite entry" % [field_name, i],
			}
	return {"ok": true}


static func _compute_policy_is_untrained(quality: String, training_steps: int) -> bool:
	var q_low := quality.strip_edges().to_lower()
	return q_low.contains("untrained") or q_low.contains("smoke") or training_steps < POLICY_MIN_TRAINED_STEPS


static func format_steps_commas(steps: int) -> String:
	var s := str(maxi(0, steps))
	var out := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		if count > 0 and (count % 3) == 0:
			out = "," + out
		out = s.substr(i, 1) + out
		count += 1
	return out


static func format_policy_label(entry: Dictionary) -> String:
	var pid := str(entry.get("id", entry.get("policy_id", "")))
	if pid == "smoke_untrained":
		return SMOKE_POLICY_LABEL
	var qual := str(entry.get("quality", "custom_uploaded"))
	var steps := int(entry.get("training_steps", 0))
	var untrained := bool(entry.get("is_untrained", _compute_policy_is_untrained(qual, steps)))
	var prefix := "[Hub] " if str(entry.get("source", "")) == "hub_repo" else ""
	if untrained:
		return "%s%s (%s | %s steps - UNTRAINED)" % [prefix, pid, qual, format_steps_commas(steps)]
	return "%s%s (%s | %s steps | sim-only)" % [prefix, pid, qual, format_steps_commas(steps)]


func _active_expected_physics_sha256() -> String:
	ensure_data_loaded()
	if not loaded_physics_sha256.is_empty():
		return loaded_physics_sha256.strip_edges().to_lower()
	return expected_physics_sha256.strip_edges().to_lower()


func validate_policy_json(json_text: String, expected_sha_override: String = "") -> Dictionary:
	ensure_data_loaded()
	if json_text.is_empty():
		return {"ok": false, "reason": "empty_policy_json", "error": "Policy JSON is empty"}
	if json_text.length() > MAX_POLICY_JSON_BYTES:
		return {
			"ok": false,
			"reason": "policy_too_large",
			"error": "Policy JSON exceeds %d byte limit" % MAX_POLICY_JSON_BYTES,
		}
	var utf8_bytes := json_text.to_utf8_buffer()
	if utf8_bytes.size() > MAX_POLICY_JSON_BYTES:
		return {
			"ok": false,
			"reason": "policy_too_large",
			"error": "Policy JSON size (%d bytes) exceeds %d byte limit" % [utf8_bytes.size(), MAX_POLICY_JSON_BYTES],
		}
	if json_text.strip_edges().is_empty():
		return {"ok": false, "reason": "empty_policy_json", "error": "Policy JSON is empty"}

	# Use JSON.new().parse() so invalid JSON fails closed without emitting engine errors to stderr.
	var parser := JSON.new()
	var parse_err := parser.parse(json_text)
	if parse_err != OK:
		return {
			"ok": false,
			"reason": "invalid_json",
			"error": "Policy JSON parse failed at line %d: %s" % [parser.get_error_line(), parser.get_error_message()],
		}
	if not (parser.data is Dictionary):
		return {
			"ok": false,
			"reason": "invalid_policy_root",
			"error": "Policy JSON root must be an object",
		}
	var obj := parser.data as Dictionary
	var bad_root_key := _find_forbidden_policy_key(obj)
	if not bad_root_key.is_empty():
		return {
			"ok": false,
			"reason": "invalid_policy_key",
			"error": "Policy root contains forbidden key '%s'" % bad_root_key,
		}

	var schema_val: Variant = obj.get("schema", null)
	if typeof(schema_val) != TYPE_STRING or str(schema_val) != POLICY_SCHEMA:
		return {
			"ok": false,
			"reason": "invalid_schema",
			"error": "Unsupported policy schema: %s (expected %s)" % [str(schema_val), POLICY_SCHEMA],
		}

	var robot_id_str := "anthro-01"
	if obj.has("robot_id") and obj["robot_id"] != null and not (typeof(obj["robot_id"]) == TYPE_STRING and str(obj["robot_id"]).is_empty()):
		if typeof(obj["robot_id"]) != TYPE_STRING or str(obj["robot_id"]).strip_edges() != "anthro-01":
			return {
				"ok": false,
				"reason": "invalid_robot_id",
				"error": "Unsupported policy robot_id: %s" % str(obj["robot_id"]),
			}
		robot_id_str = "anthro-01"

	var obs_dim_raw: Variant = obj.get("obs_dim", null)
	if not _is_strict_json_int(obs_dim_raw) or int(obs_dim_raw) != POLICY_OBS_DIM:
		return {
			"ok": false,
			"reason": "invalid_obs_dim",
			"error": "Expected obs_dim=%d, got %s" % [POLICY_OBS_DIM, str(obs_dim_raw)],
		}

	var act_dim_raw: Variant = obj.get("action_dim", null)
	if not _is_strict_json_int(act_dim_raw) or int(act_dim_raw) != POLICY_ACTION_DIM:
		return {
			"ok": false,
			"reason": "invalid_action_dim",
			"error": "Expected action_dim=%d, got %s" % [POLICY_ACTION_DIM, str(act_dim_raw)],
		}

	var training_steps_int := 0
	if obj.has("training_steps"):
		var ts_raw: Variant = obj["training_steps"]
		if not _is_strict_json_int(ts_raw) or int(ts_raw) < 0:
			return {
				"ok": false,
				"reason": "invalid_training_steps",
				"error": "Policy training_steps must be a non-negative integer",
			}
		training_steps_int = int(ts_raw)

	var quality_str := "custom_uploaded"
	if obj.has("quality"):
		var q_raw: Variant = obj["quality"]
		if typeof(q_raw) != TYPE_STRING:
			return {"ok": false, "reason": "invalid_quality", "error": "Policy quality must be a string"}
		var q_clean := str(q_raw).strip_edges()
		if q_clean.is_empty() or q_clean.length() > 64 or not _is_pure_ascii_str(q_clean):
			return {
				"ok": false,
				"reason": "invalid_quality",
				"error": "Policy quality must be 1..64 printable ASCII characters",
			}
		quality_str = q_clean

	var task_str := "stand_balance"
	if obj.has("task") and obj["task"] != null:
		if typeof(obj["task"]) != TYPE_STRING:
			return {"ok": false, "reason": "invalid_task", "error": "Policy task must be a string"}
		var t_clean := str(obj["task"]).strip_edges()
		if not t_clean.is_empty() and t_clean.length() <= 64 and _is_pure_ascii_str(t_clean):
			task_str = t_clean

	var pol_sha := ""
	if obj.has("physics_xml_sha256") and obj["physics_xml_sha256"] != null and not (typeof(obj["physics_xml_sha256"]) == TYPE_STRING and str(obj["physics_xml_sha256"]).is_empty()):
		if typeof(obj["physics_xml_sha256"]) != TYPE_STRING:
			return {
				"ok": false,
				"reason": "invalid_physics_sha256",
				"error": "Policy physics_xml_sha256 must be a 64-char hex string",
			}
		pol_sha = str(obj["physics_xml_sha256"]).strip_edges().to_lower()
		if not _is_valid_sha256_hex(pol_sha):
			return {
				"ok": false,
				"reason": "invalid_physics_sha256",
				"error": "Policy physics_xml_sha256 is not a valid 64-char lowercase SHA-256",
			}
		var active_sha := expected_sha_override.strip_edges().to_lower() if not expected_sha_override.strip_edges().is_empty() else _active_expected_physics_sha256()
		if not active_sha.is_empty() and pol_sha != active_sha:
			return {
				"ok": false,
				"reason": "physics_hash_mismatch",
				"error": "Policy physics_xml_sha256 (%s) mismatches active physics XML (%s)" % [pol_sha.left(12), active_sha.left(12)],
			}

	var mean_check := _validate_strict_float_array(obj.get("obs_mean", null), POLICY_OBS_DIM, "obs_mean", "invalid_obs_mean")
	if not bool(mean_check.get("ok", false)):
		return mean_check

	var std_check := _validate_strict_float_array(obj.get("obs_std", null), POLICY_OBS_DIM, "obs_std", "invalid_obs_std", true, 0.0, true)
	if not bool(std_check.get("ok", false)):
		return std_check

	if obj.has("obs_var"):
		var var_check := _validate_strict_float_array(obj["obs_var"], POLICY_OBS_DIM, "obs_var", "invalid_obs_var", true, 0.0, false)
		if not bool(var_check.get("ok", false)):
			return var_check

	if obj.has("obs_rms"):
		var rms_raw: Variant = obj["obs_rms"]
		if rms_raw is Array:
			var rms_arr_check := _validate_strict_float_array(rms_raw, POLICY_OBS_DIM, "obs_rms", "invalid_obs_rms", true, 0.0, false)
			if not bool(rms_arr_check.get("ok", false)):
				return rms_arr_check
		elif rms_raw is Dictionary:
			var rms_d := rms_raw as Dictionary
			var bad_rms_key := _find_forbidden_policy_key(rms_d)
			if not bad_rms_key.is_empty():
				return {
					"ok": false,
					"reason": "invalid_policy_key",
					"error": "Policy obs_rms contains forbidden key '%s'" % bad_rms_key,
				}
			if rms_d.has("mean"):
				var rm_chk := _validate_strict_float_array(rms_d["mean"], POLICY_OBS_DIM, "obs_rms.mean", "invalid_obs_rms")
				if not bool(rm_chk.get("ok", false)):
					return rm_chk
			if rms_d.has("var"):
				var rv_chk := _validate_strict_float_array(rms_d["var"], POLICY_OBS_DIM, "obs_rms.var", "invalid_obs_rms", true, 0.0, false)
				if not bool(rv_chk.get("ok", false)):
					return rv_chk
			if rms_d.has("std"):
				var rs_chk := _validate_strict_float_array(rms_d["std"], POLICY_OBS_DIM, "obs_rms.std", "invalid_obs_rms", true, 0.0, true)
				if not bool(rs_chk.get("ok", false)):
					return rs_chk
			if rms_d.has("count"):
				if not _is_strict_float32_json_number(rms_d["count"]) or float(rms_d["count"]) < 0.0:
					return {"ok": false, "reason": "invalid_obs_rms", "error": "Policy obs_rms.count must be a finite Float32 >= 0"}
		else:
			return {"ok": false, "reason": "invalid_obs_rms", "error": "Policy obs_rms must be an array or object"}

	if obj.has("obs_clip"):
		if not _is_strict_float32_json_number(obj["obs_clip"]) or float(obj["obs_clip"]) <= 0.0:
			return {"ok": false, "reason": "invalid_obs_clip", "error": "Policy obs_clip must be a finite Float32 > 0"}

	if obj.has("action_squash") and obj["action_squash"] != null:
		if typeof(obj["action_squash"]) != TYPE_STRING:
			return {"ok": false, "reason": "invalid_action_squash", "error": "Policy action_squash must be a string"}
		var clean_sq := str(obj["action_squash"]).strip_edges().to_lower()
		if not VALID_POLICY_SQUASHES.has(clean_sq):
			return {
				"ok": false,
				"reason": "invalid_action_squash",
				"error": "Unsupported action_squash: %s" % str(obj["action_squash"]),
			}

	var layers_raw: Variant = obj.get("layers", null)
	if not (layers_raw is Array):
		return {"ok": false, "reason": "missing_layers", "error": "Policy missing layers array"}
	var layers_arr := layers_raw as Array
	if layers_arr.is_empty() or layers_arr.size() > 32:
		return {"ok": false, "reason": "missing_layers", "error": "Policy must contain 1..32 MLP layers"}

	var expected_in := POLICY_OBS_DIM
	for l_idx in range(layers_arr.size()):
		var layer_var: Variant = layers_arr[l_idx]
		if not (layer_var is Dictionary):
			return {"ok": false, "reason": "invalid_layer", "error": "Policy layer %d must be an object" % l_idx}
		var layer := layer_var as Dictionary
		var bad_layer_key := _find_forbidden_policy_key(layer)
		if not bad_layer_key.is_empty():
			return {
				"ok": false,
				"reason": "invalid_policy_key",
				"error": "Policy layer %d contains forbidden key '%s'" % [l_idx, bad_layer_key],
			}
		if not _is_strict_json_int(layer.get("in_dim", null)) or not _is_strict_json_int(layer.get("out_dim", null)):
			return {
				"ok": false,
				"reason": "layer_dim_mismatch",
				"error": "Policy layer %d in_dim/out_dim must be integers" % l_idx,
			}
		var in_dim := int(layer["in_dim"])
		var out_dim := int(layer["out_dim"])
		if in_dim != expected_in or in_dim <= 0 or in_dim > MAX_LAYER_DIM or out_dim <= 0 or out_dim > MAX_LAYER_DIM:
			return {
				"ok": false,
				"reason": "layer_dim_mismatch",
				"error": "Policy layer %d dim mismatch or out of range %d->%d (expected in=%d, max=%d)" % [l_idx, in_dim, out_dim, expected_in, MAX_LAYER_DIM],
			}

		var act_raw: Variant = layer.get("activation", null)
		if typeof(act_raw) != TYPE_STRING:
			return {
				"ok": false,
				"reason": "unsupported_activation",
				"error": "Policy layer %d missing activation string" % l_idx,
			}
		var act_clean := str(act_raw).strip_edges().to_lower()
		if not VALID_POLICY_ACTIVATIONS.has(act_clean):
			return {
				"ok": false,
				"reason": "unsupported_activation",
				"error": "Policy layer %d unsupported activation: %s" % [l_idx, str(act_raw)],
			}

		if layer.has("weight"):
			var rw_chk := _validate_nested_numeric_array(layer["weight"], "layers[%d].weight" % l_idx, "invalid_layer_weights")
			if not bool(rw_chk.get("ok", false)):
				return rw_chk
		if layer.has("weights"):
			var rws_chk := _validate_nested_numeric_array(layer["weights"], "layers[%d].weights" % l_idx, "invalid_layer_weights")
			if not bool(rws_chk.get("ok", false)):
				return rws_chk
		if layer.has("bias"):
			var rb_chk := _validate_nested_numeric_array(layer["bias"], "layers[%d].bias" % l_idx, "invalid_layer_biases")
			if not bool(rb_chk.get("ok", false)):
				return rb_chk
		if layer.has("biases"):
			var rbs_chk := _validate_nested_numeric_array(layer["biases"], "layers[%d].biases" % l_idx, "invalid_layer_biases")
			if not bool(rbs_chk.get("ok", false)):
				return rbs_chk

		var w_b64_raw: Variant = layer.get("weight_f32_b64", null)
		var b_b64_raw: Variant = layer.get("bias_f32_b64", null)
		if typeof(w_b64_raw) != TYPE_STRING or not _is_valid_strict_base64(str(w_b64_raw)):
			return {
				"ok": false,
				"reason": "invalid_layer_weights",
				"error": "Policy layer %d has missing or invalid base64 weight_f32_b64" % l_idx,
			}
		if typeof(b_b64_raw) != TYPE_STRING or not _is_valid_strict_base64(str(b_b64_raw)):
			return {
				"ok": false,
				"reason": "invalid_layer_biases",
				"error": "Policy layer %d has missing or invalid base64 bias_f32_b64" % l_idx,
			}

		var w_bytes := Marshalls.base64_to_raw(str(w_b64_raw).strip_edges())
		var expected_w_bytes := out_dim * in_dim * 4
		if w_bytes.size() != expected_w_bytes:
			return {
				"ok": false,
				"reason": "invalid_layer_weights",
				"error": "Policy layer %d weight bytes %d != %d" % [l_idx, w_bytes.size(), expected_w_bytes],
			}
		var b_bytes := Marshalls.base64_to_raw(str(b_b64_raw).strip_edges())
		var expected_b_bytes := out_dim * 4
		if b_bytes.size() != expected_b_bytes:
			return {
				"ok": false,
				"reason": "invalid_layer_biases",
				"error": "Policy layer %d bias bytes %d != %d" % [l_idx, b_bytes.size(), expected_b_bytes],
			}

		var w_floats := w_bytes.to_float32_array()
		for wi in range(w_floats.size()):
			var wv := w_floats[wi]
			if is_nan(wv) or is_inf(wv):
				return {
					"ok": false,
					"reason": "non_finite_weights",
					"error": "Policy layer %d contains non-finite weight at index %d" % [l_idx, wi],
				}
		var b_floats := b_bytes.to_float32_array()
		for bi in range(b_floats.size()):
			var bv := b_floats[bi]
			if is_nan(bv) or is_inf(bv):
				return {
					"ok": false,
					"reason": "non_finite_biases",
					"error": "Policy layer %d contains non-finite bias at index %d" % [l_idx, bi],
				}
		expected_in = out_dim

	if expected_in != POLICY_ACTION_DIM:
		return {
			"ok": false,
			"reason": "layer_dim_mismatch",
			"error": "Policy final layer out_dim %d != action_dim %d" % [expected_in, POLICY_ACTION_DIM],
		}

	var is_untrained := _compute_policy_is_untrained(quality_str, training_steps_int)
	var disclaimer_str := str(obj.get("disclaimer", "")) if typeof(obj.get("disclaimer", "")) == TYPE_STRING else ""
	return {
		"ok": true,
		"reason": "",
		"error": "",
		"schema": POLICY_SCHEMA,
		"robot_id": robot_id_str,
		"task": task_str,
		"quality": quality_str,
		"training_steps": training_steps_int,
		"obs_dim": POLICY_OBS_DIM,
		"action_dim": POLICY_ACTION_DIM,
		"physics_xml_sha256": pol_sha,
		"layer_count": layers_arr.size(),
		"is_untrained": is_untrained,
		"simulation_only": true,
		"disclaimer": disclaimer_str,
	}


func register_uploaded_policy_json(
	policy_id: String,
	json_text: String,
	auto_select: bool = true,
	source_override: String = "client_upload"
) -> Dictionary:
	ensure_data_loaded()
	var clean_id := policy_id.strip_edges()
	if not is_valid_policy_id(clean_id):
		var bad_id_res := {
			"ok": false,
			"policy_id": clean_id,
			"reason": "invalid_policy_id",
			"error": "Policy ID must be 1..64 ASCII characters matching [A-Za-z0-9_.-]",
		}
		last_policy_upload_result = bad_id_res.duplicate(true)
		policy_upload_completed.emit(bad_id_res.duplicate(true))
		return bad_id_res

	if RESERVED_POLICY_IDS.has(clean_id.to_lower()):
		var resv_res := {
			"ok": false,
			"policy_id": clean_id,
			"reason": "reserved_policy_id",
			"error": "Policy ID '%s' is reserved for built-in modes" % clean_id,
		}
		last_policy_upload_result = resv_res.duplicate(true)
		policy_upload_completed.emit(resv_res.duplicate(true))
		return resv_res

	var val := validate_policy_json(json_text)
	if not bool(val.get("ok", false)):
		var fail_res := {
			"ok": false,
			"policy_id": clean_id,
			"reason": str(val.get("reason", "invalid_policy")),
			"error": str(val.get("error", "Policy validation failed")),
		}
		last_policy_upload_result = fail_res.duplicate(true)
		policy_upload_completed.emit(fail_res.duplicate(true))
		return fail_res

	var already_exists := _uploaded_policy_raw_json.has(clean_id)
	if not already_exists and _uploaded_policy_raw_json.size() >= MAX_UPLOADED_POLICIES:
		var cap_res := {
			"ok": false,
			"policy_id": clean_id,
			"reason": "too_many_uploaded_policies",
			"error": "Maximum %d uploaded policies reached" % MAX_UPLOADED_POLICIES,
		}
		last_policy_upload_result = cap_res.duplicate(true)
		policy_upload_completed.emit(cap_res.duplicate(true))
		return cap_res

	var clean_source := "hub_repo" if source_override == "hub_repo" else "client_upload"
	var entry := {
		"id": clean_id,
		"label": "",
		"quality": str(val["quality"]),
		"training_steps": int(val["training_steps"]),
		"task": str(val["task"]),
		"source": clean_source,
		"is_untrained": bool(val["is_untrained"]),
		"simulation_only": true,
		"physics_xml_sha256": str(val["physics_xml_sha256"]),
		"layer_count": int(val["layer_count"]),
		"disclaimer": str(val["disclaimer"]),
	}
	entry["label"] = format_policy_label(entry)

	var replaced := false
	for i in range(available_policies.size()):
		if str(available_policies[i].get("id", "")) == clean_id:
			available_policies[i] = entry
			replaced = true
			break
	if not replaced:
		available_policies.append(entry)

	_uploaded_policy_raw_json[clean_id] = json_text
	if _loaded_worker_policy_id == clean_id:
		policy_loaded_in_worker = false
		_loaded_worker_policy_id = ""

	if OS.has_feature("web") and not _web_worker_failed:
		_refresh_web_capability()
		var a_obj: Variant = _get_web_anthro_interface()
		if a_obj != null:
			a_obj.requestRegisterUploadedPolicy(clean_id, json_text, _active_expected_physics_sha256(), auto_select)

	if auto_select:
		select_policy(clean_id, true)

	var ok_res := {
		"ok": true,
		"policy_id": clean_id,
		"label": str(entry["label"]),
		"quality": str(entry["quality"]),
		"training_steps": int(entry["training_steps"]),
		"task": str(entry["task"]),
		"source": clean_source,
		"is_untrained": bool(entry["is_untrained"]),
		"simulation_only": true,
		"physics_xml_sha256": str(entry["physics_xml_sha256"]),
		"layer_count": int(entry["layer_count"]),
		"reason": "",
		"error": "",
	}
	last_policy_upload_result = ok_res.duplicate(true)
	policies_changed.emit(get_available_policies())
	policy_upload_completed.emit(ok_res.duplicate(true))
	state_changed.emit(get_state())
	return ok_res


func record_policy_load_error(
	policy_id: String,
	reason: String,
	error_msg: String = "",
	source_override: String = "hub_repo"
) -> Dictionary:
	ensure_data_loaded()
	var clean_id := policy_id.strip_edges()
	var clean_reason := reason.strip_edges() if not reason.strip_edges().is_empty() else "policy_load_failed"
	var clean_err := error_msg.strip_edges() if not error_msg.strip_edges().is_empty() else clean_reason
	var err_res := {
		"ok": false,
		"policy_id": clean_id,
		"source": "hub_repo" if source_override == "hub_repo" else "client_upload",
		"reason": clean_reason,
		"error": clean_err,
	}
	last_policy_upload_result = err_res.duplicate(true)
	policy_upload_completed.emit(err_res.duplicate(true))
	state_changed.emit(get_state())
	return err_res


func open_web_policy_file_picker() -> bool:
	if not OS.has_feature("web"):
		return false
	_refresh_web_capability()
	var a_obj: Variant = _get_web_anthro_interface()
	if a_obj == null:
		return false
	return _js_call_succeeded(a_obj.openPolicyFilePicker())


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
		step_showcase_playback(delta)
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
	hub_discovered_policies.clear()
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
		showcase_playing = false
		showcase_active = false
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
	showcase_playing = false
	showcase_active = false
	showcase_time_s = 0.0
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


func _get_policy_raw_json(policy_id: String) -> String:
	if policy_id == "smoke_untrained":
		return _smoke_policy_raw_json
	if _uploaded_policy_raw_json.has(policy_id):
		return str(_uploaded_policy_raw_json[policy_id])
	return ""


func _find_available_policy(policy_id: String) -> Dictionary:
	for entry in available_policies:
		if str(entry.get("id", "")) == policy_id:
			return entry
	return {}


func select_policy(policy_id: String, skip_worker_load: bool = false) -> Dictionary:
	ensure_data_loaded()
	var raw_clean := policy_id.strip_edges()
	var low_clean := raw_clean.to_lower()
	var resolved_id := ""
	var matched_entry: Dictionary = {}

	if low_clean == "manual":
		resolved_id = "manual"
	elif low_clean == "smoke_untrained":
		resolved_id = "smoke_untrained"
		matched_entry = _find_available_policy("smoke_untrained")
	else:
		matched_entry = _find_available_policy(raw_clean)
		if matched_entry.is_empty():
			matched_entry = _find_available_policy(low_clean)
		if not matched_entry.is_empty():
			resolved_id = str(matched_entry.get("id", ""))

	if resolved_id.is_empty():
		return {
			"ok": false,
			"reason": "unknown_policy",
			"anthro_policy": anthro_policy,
		}

	anthro_policy = resolved_id
	if anthro_policy == "manual":
		policy_is_untrained = false
		policy_warning_text = ""
	elif anthro_policy == "smoke_untrained":
		policy_is_untrained = true
		policy_warning_text = SMOKE_POLICY_WARNING
	else:
		var qual := str(matched_entry.get("quality", "custom_uploaded"))
		var steps := int(matched_entry.get("training_steps", 0))
		policy_is_untrained = bool(matched_entry.get("is_untrained", _compute_policy_is_untrained(qual, steps)))
		if policy_is_untrained:
			policy_warning_text = "WARNING: %s (%s, %s steps) is untrained/short-run and simulation_only: true." % [
				anthro_policy,
				qual,
				format_steps_commas(steps),
			]
		else:
			policy_warning_text = ""

	if anthro_policy != "manual":
		policy_loaded_in_worker = (_loaded_worker_policy_id == anthro_policy)
		if not skip_worker_load and (anthro_loaded or anthro_loading) and OS.has_feature("web") and not _web_worker_failed and not policy_loaded_in_worker:
			_refresh_web_capability()
			var a_obj: Variant = _get_web_anthro_interface()
			var raw_json := _get_policy_raw_json(anthro_policy)
			if a_obj != null and not raw_json.is_empty():
				a_obj.requestLoadPolicy(raw_json, anthro_policy, _active_expected_physics_sha256())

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
	if showcase_active or showcase_playing:
		stop_showcase_clip(false)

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

			if anthro_policy != "manual" and _loaded_worker_policy_id != anthro_policy:
				var pol_raw := _get_policy_raw_json(anthro_policy)
				if not pol_raw.is_empty():
					a_obj.requestLoadPolicy(pol_raw, anthro_policy, _active_expected_physics_sha256())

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
	showcase_playing = false
	showcase_active = false
	showcase_time_s = 0.0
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
			showcase_player.clear_props(rig)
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
		"available_policies": get_available_policies(),
		"hub_discovered_policies": get_hub_discovered_policies(),
		"active_policy_info": get_active_policy_info(),
		"last_policy_upload_result": last_policy_upload_result.duplicate(true),
		"showcase": get_showcase_state(),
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
	if anthro_policy != "manual":
		# Deterministic policy pipeline preview across all 416 muscles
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
		selected_muscle_group if anthro_policy == "manual" else anthro_policy,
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
	var use_pol := (anthro_policy != "manual")
	var grp_exc: Dictionary = {}
	if not use_pol:
		grp_exc[selected_muscle_group] = excitation
	var opts := {
		"steps": chunk,
		"groupExcitations": grp_exc,
		"usePolicy": use_pol,
		"policyId": anthro_policy if use_pol else "",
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
		showcase_player.clear_props(rig)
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
	var cb_pol_reg := JavaScriptBridge.create_callback(_on_js_policy_registered)
	var cb_pol_rej := JavaScriptBridge.create_callback(_on_js_policy_rejected)
	var cb_pol_up := JavaScriptBridge.create_callback(_on_js_policy_upload_result)
	var cb_err := JavaScriptBridge.create_callback(_on_js_anthro_error)

	# Retain all callback references on self so GDScript GC never frees them.
	_js_callbacks.append(cb_loaded)
	_js_callbacks.append(cb_kin)
	_js_callbacks.append(cb_phys)
	_js_callbacks.append(cb_pol)
	_js_callbacks.append(cb_pol_reg)
	_js_callbacks.append(cb_pol_rej)
	_js_callbacks.append(cb_pol_up)
	_js_callbacks.append(cb_err)

	a_obj._onAnthroLoaded = cb_loaded
	a_obj._onAnthroKinematics = cb_kin
	a_obj._onAnthroPhysics = cb_phys
	a_obj._onPolicyLoaded = cb_pol
	a_obj._onPolicyRegistered = cb_pol_reg
	a_obj._onPolicyRejected = cb_pol_rej
	a_obj._onPolicyUploadResult = cb_pol_up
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
	var prev_loaded_sha := loaded_physics_sha256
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
		var xml_sha_changed := bool(d.get("xmlShaChanged", false)) or (
			not prev_loaded_sha.is_empty()
			and not loaded_physics_sha256.is_empty()
			and prev_loaded_sha != loaded_physics_sha256
		)
		if xml_sha_changed:
			policy_loaded_in_worker = false
			_loaded_worker_policy_id = ""

		if motor_lab_open:
			anthro_mode = "motor_lab_wasm"
			anthro_wrap_points = int(d.get("totalWrapPoints", 0))
			status_message = "Motor Lab Active (MuJoCo %s WASM)" % mujoco_version
		else:
			anthro_mode = "kinematic_preview"
			anthro_wrap_points = 0
			status_message = "Anthro-01 Kinematic Preview"

		# Always synchronize cached client-uploaded policies and any selected non-manual policy
		# into the newly loaded worker (even when not triggered by a pending twitch).
		var a_obj: Variant = _get_web_anthro_interface()
		if a_obj != null:
			var active_sha := _active_expected_physics_sha256()
			var uploaded_synced_active := false
			for pid_var in _uploaded_policy_raw_json.keys():
				var pid := str(pid_var)
				var raw_up := str(_uploaded_policy_raw_json[pid])
				if raw_up.is_empty():
					continue
				var entry := _find_available_policy(pid)
				var entry_sha := str(entry.get("physics_xml_sha256", "")).strip_edges().to_lower()
				if not active_sha.is_empty() and not entry_sha.is_empty() and entry_sha != active_sha:
					continue
				var activate_now := (pid == anthro_policy)
				a_obj.requestRegisterUploadedPolicy(pid, raw_up, active_sha, activate_now)
				if activate_now:
					uploaded_synced_active = true
			if not uploaded_synced_active and anthro_policy != "manual" and _loaded_worker_policy_id != anthro_policy:
				var pol_raw := _get_policy_raw_json(anthro_policy)
				if not pol_raw.is_empty():
					a_obj.requestLoadPolicy(pol_raw, anthro_policy, active_sha)

		if _pending_twitch_after_load and motor_lab_open:
			_pending_twitch_after_load = false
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
		var d := parsed as Dictionary
		policy_loaded_in_worker = true
		var pid := str(d.get("policyId", "")).strip_edges()
		if not pid.is_empty():
			_loaded_worker_policy_id = pid
		state_changed.emit(get_state())


func _on_js_policy_registered(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	var ok_flag := bool(d.get("ok", false))
	var pid := str(d.get("policyId", d.get("policy_id", ""))).strip_edges()
	if not ok_flag:
		var rej := {
			"ok": false,
			"policy_id": pid,
			"reason": str(d.get("reason", "policy_registration_failed")),
			"error": str(d.get("error", "Worker rejected uploaded policy registration")),
		}
		last_policy_upload_result = rej.duplicate(true)
		policy_upload_completed.emit(rej.duplicate(true))
		state_changed.emit(get_state())
		return
	if bool(d.get("activated", true)):
		policy_loaded_in_worker = true
		if not pid.is_empty():
			_loaded_worker_policy_id = pid
	state_changed.emit(get_state())


func _on_js_policy_rejected(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	var rej := {
		"ok": false,
		"policy_id": str(d.get("policyId", "")).strip_edges(),
		"reason": str(d.get("reason", "invalid_policy")),
		"error": str(d.get("error", "Worker rejected policy")),
	}
	# Non-destructive: preserve active worker / Motor Lab state without falling back.
	last_policy_upload_result = rej.duplicate(true)
	policy_upload_completed.emit(rej.duplicate(true))
	state_changed.emit(get_state())


func _on_js_policy_upload_result(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	last_policy_upload_result = d.duplicate(true)
	policy_upload_completed.emit(d.duplicate(true))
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
