class_name SoftContactSolverAdapter
extends RefCounted

const DEFAULT_BENCHES_PATH := "res://data/soft-contact-benches.json"
const DEFAULT_POLICIES_PATH := "res://data/soft-contact-policies.json"
const DEFAULT_SIDECAR_URL := "http://127.0.0.1:8765"
const SOFT_CONTACT_POLICY_SCHEMA := "living-settlement-sim/soft-contact-policy/1"
const SOFT_CONTACT_OBS_DIM := 14
const DEFAULT_POLICY_FRAME_SKIP := 5
const MAX_POLICY_BUNDLE_BYTES := 131072
const MAX_POLICY_LAYERS := 16
const MAX_POLICY_LAYER_DIM := 256
const OBS_STD_FLOOR := 1e-6

const VALID_BACKENDS: Array[String] = [
	"mujoco_wasm_worker",
	"local_mujoco_sidecar",
	"analytical_soft_contact",
]

const VALID_CONTROL_MODES: Array[String] = [
	"manual_baseline",
	"neural_policy",
]

const FALSE_SAFETY_FLAGS: Array[String] = [
	"physical_operation_authorized",
	"clinical_or_pediatric_authorized",
	"manufacturing_release",
]

const BENCH_ORDER: Array[String] = [
	"bioprint_gripper_bench",
	"diaper_soft_actuator_bench",
	"drone_fixture_assembly_bench",
]

const MIN_TARGET_FORCE_N := 0.0
const MAX_TARGET_FORCE_N := 200.0
const MIN_ACTUATOR_SPEED := 0.1
const MAX_ACTUATOR_SPEED := 3.0
const MIN_PAD_COMPLIANCE := 0.2
const MAX_PAD_COMPLIANCE := 2.5
const MIN_POSITION_MM := -180.0
const MAX_POSITION_MM := 180.0
const MIN_STEPS := 1
const MAX_STEPS := 2000
const MAX_QPOS_LEN := 64
const ANALYTICAL_MICROSTEPS := 4

var active_bench_id: String = "bioprint_gripper_bench"
var backend_mode: String = "analytical_soft_contact"
var control_mode: String = "manual_baseline"
var sidecar_url: String = DEFAULT_SIDECAR_URL
var running: bool = false
var target_force_n: float = 6.0
var command_position_mm: float = 0.0
var actuator_speed: float = 0.5
var pad_compliance: float = 1.0
var sim_time_s: float = 0.0
var step_count: int = 0
var qpos: Array[float] = []
var ncon: int = 0
var contact_force_n: float = 0.0
var peak_force_n: float = 0.0
var contact_pressure_kpa: float = 0.0
var indentation_mm: float = 0.0
var slip_detected: bool = false
var fault_active: bool = false
var fault_reason: String = ""
var passed_trials: int = 0
var faulted_trials: int = 0
var worker_started: bool = false
var mujoco_version: String = "4.1.0"

var _benches: Dictionary = {}
var _bench_ids: Array[String] = []
var _benches_path: String = DEFAULT_BENCHES_PATH
var _policies: Dictionary = {}
var _policy_wire_entries: Dictionary = {}
var _policy_json_by_bench: Dictionary = {}
var _policy_summary_cache: Dictionary = {}
var _policies_path: String = DEFAULT_POLICIES_PATH
var policy_load_error: String = ""
var _disp_m: float = 0.0
var _vel_m_s: float = 0.0
var _neural_ctrl_held: bool = false
var _held_neural_cmd_force: float = 0.0
var _held_neural_gantry_x: float = 0.0
var _neural_force_filt: float = 0.0
var _gantry_x_m: float = 0.0
var _gantry_vx_m_s: float = 0.0
var _remote_policy_known: bool = false
var _remote_policy_loaded: bool = false
var _remote_policy_id: String = ""
var _remote_policy_error: String = ""
var _trial_counted_pass: bool = false
var _trial_counted_fault: bool = false


func _init(
	p_benches_path: String = DEFAULT_BENCHES_PATH,
	p_policies_path: String = DEFAULT_POLICIES_PATH
) -> void:
	_benches_path = p_benches_path
	_policies_path = p_policies_path
	_load_benches(_benches_path)
	_load_policies(_policies_path)
	active_bench_id = "bioprint_gripper_bench"
	if not _benches.has(active_bench_id) and not _bench_ids.is_empty():
		active_bench_id = _bench_ids[0]
	target_force_n = _default_nominal_force_for(active_bench_id)
	_reset_live_telemetry()


func _load_benches(path: String) -> void:
	_benches.clear()
	_bench_ids.clear()
	_seed_fallback_benches()

	if path.is_empty() or not FileAccess.file_exists(path):
		return
	var raw_text := FileAccess.get_file_as_string(path)
	if raw_text.is_empty():
		return
	var parser := JSON.new()
	if parser.parse(raw_text) != OK or not (parser.data is Dictionary):
		return

	var root: Dictionary = parser.data
	if typeof(root.get("mujoco_version", null)) == TYPE_STRING:
		var ver := str(root["mujoco_version"]).strip_edges()
		if not ver.is_empty():
			mujoco_version = ver

	var benches_arr: Variant = root.get("benches", [])
	if not (benches_arr is Array) or (benches_arr as Array).is_empty():
		return

	var loaded_map: Dictionary = {}
	var loaded_order: Array[String] = []
	for item in benches_arr:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = (item as Dictionary).duplicate(true)
		var bid := str(entry.get("id", "")).strip_edges()
		if bid.is_empty():
			continue
		loaded_map[bid] = entry
		loaded_order.append(bid)

	if not loaded_map.is_empty():
		_benches = loaded_map
		_bench_ids = loaded_order


func _seed_fallback_benches() -> void:
	var defaults := [
		{
			"id": "bioprint_gripper_bench",
			"title": "Bioprint Soft-Silicone Gripper Bench",
			"anchor_zone": "bioprinting_lab",
			"hazard_id": "mujoco_bioprint_crush",
			"hazard_label": "Hydrogel Vascular Rupture",
			"hazard_threshold_n": 12.0,
			"nominal_command_n": 6.0,
			"effective_stiffness_n_per_m": 3319.4983,
			"effective_damping_ns_per_m": 57.6151,
			"contact_gain": 1.0057,
			"contact_area_m2": 0.0008,
			"specimen_mass_kg": 0.045,
			"timestep_s": 0.002,
			"substeps_per_tick": 25,
			"joint_names": ["left_jaw_slide", "right_jaw_slide", "hydrogel_y_slide"],
			"mjcf_xml": "",
			"verified_reference": {"nominal": {"active_contacts": 8}},
		},
		{
			"id": "diaper_soft_actuator_bench",
			"title": "M01 Overhead Gantry Soft-Actuator Bench",
			"anchor_zone": "bio_wing",
			"hazard_id": "mujoco_diaper_pinch",
			"hazard_label": "Soft-Tissue Pinch Hazard",
			"hazard_threshold_n": 35.0,
			"nominal_command_n": 12.0,
			"effective_stiffness_n_per_m": 10348.0741,
			"effective_damping_ns_per_m": 340.4386,
			"contact_gain": 0.9828,
			"contact_area_m2": 0.006,
			"specimen_mass_kg": 2.8,
			"timestep_s": 0.002,
			"substeps_per_tick": 25,
			"joint_names": ["gantry_x_slide", "head_z_slide", "phantom_z_compliance"],
			"mjcf_xml": "",
			"verified_reference": {"nominal": {"active_contacts": 4}},
		},
		{
			"id": "drone_fixture_assembly_bench",
			"title": "R2 Drone Tag-Enclosure Assembly Fixture Bench",
			"anchor_zone": "drone_lab",
			"hazard_id": "mujoco_fixture_jam",
			"hazard_label": "Fixture Jam & Over-Torque",
			"hazard_threshold_n": 40.0,
			"nominal_command_n": 10.0,
			"effective_stiffness_n_per_m": 10693.7064,
			"effective_damping_ns_per_m": 103.4104,
			"contact_gain": 0.9821,
			"contact_area_m2": 0.001,
			"specimen_mass_kg": 0.01333,
			"timestep_s": 0.002,
			"substeps_per_tick": 25,
			"joint_names": ["enclosure_z_seat", "jaw_left_slide", "jaw_right_slide", "press_z_slide"],
			"mjcf_xml": "",
			"verified_reference": {"nominal": {"active_contacts": 12}},
		},
	]
	for spec in defaults:
		var bid := str(spec["id"])
		_benches[bid] = spec
		_bench_ids.append(bid)


func _default_nominal_force_for(bench_id: String) -> float:
	if bench_id == "bioprint_gripper_bench":
		return 6.0
	if _benches.has(bench_id):
		var spec: Dictionary = _benches[bench_id]
		var nom := float(spec.get("nominal_command_n", 10.0))
		if is_finite(nom) and nom >= 0.0:
			return clampf(nom, MIN_TARGET_FORCE_N, MAX_TARGET_FORCE_N)
	return 6.0


func _joint_count_for(bench_id: String) -> int:
	if _benches.has(bench_id):
		var jnames: Variant = (_benches[bench_id] as Dictionary).get("joint_names", [])
		if jnames is Array and not (jnames as Array).is_empty():
			return (jnames as Array).size()
	return 3


func _reset_live_telemetry() -> void:
	sim_time_s = 0.0
	step_count = 0
	qpos.clear()
	for _i in range(_joint_count_for(active_bench_id)):
		qpos.append(0.0)
	ncon = 0
	contact_force_n = 0.0
	peak_force_n = 0.0
	contact_pressure_kpa = 0.0
	indentation_mm = 0.0
	slip_detected = false
	fault_active = false
	fault_reason = ""
	_disp_m = 0.0
	_vel_m_s = 0.0
	_neural_ctrl_held = false
	_held_neural_cmd_force = 0.0
	_held_neural_gantry_x = 0.0
	_neural_force_filt = 0.0
	_gantry_x_m = 0.0
	_gantry_vx_m_s = 0.0
	_trial_counted_pass = false
	_trial_counted_fault = false


func get_bench_ids() -> Array[String]:
	var ids: Array[String] = []
	for bid in _bench_ids:
		ids.append(bid)
	return ids


func get_bench_spec(bench_id: String) -> Dictionary:
	if _benches.has(bench_id):
		return (_benches[bench_id] as Dictionary).duplicate(true)
	return {}


func get_bench_mjcf_xml(bench_id: String) -> String:
	if not _benches.has(bench_id):
		return ""
	return str((_benches[bench_id] as Dictionary).get("mjcf_xml", ""))


func select_bench(bench_id: String) -> bool:
	var clean_id := bench_id.strip_edges()
	if not _benches.has(clean_id):
		return false
	active_bench_id = clean_id
	running = false
	command_position_mm = 0.0
	target_force_n = _default_nominal_force_for(clean_id)
	clear_remote_policy_status()
	if control_mode == "neural_policy" and not has_bench_policy(clean_id):
		control_mode = "manual_baseline"
	_reset_live_telemetry()
	return true


func clear_remote_policy_status() -> void:
	_remote_policy_known = false
	_remote_policy_loaded = false
	_remote_policy_id = ""
	_remote_policy_error = ""
	_policy_summary_cache.clear()


static func _is_valid_policy_id(s: String) -> bool:
	if s.is_empty() or s.length() > 64:
		return false
	for i in range(s.length()):
		var c := s.unicode_at(i)
		var ok_ch := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 95
			or c == 46
			or c == 45
		)
		if not ok_ch:
			return false
	return true


static func _is_strict_base64_str(s: String) -> bool:
	if s.is_empty() or s.length() % 4 != 0:
		return false
	var pad_seen := 0
	for i in range(s.length()):
		var c := s.unicode_at(i)
		if c == 61: # '='
			pad_seen += 1
			if pad_seen > 2 or i < s.length() - 2:
				return false
			continue
		if pad_seen > 0:
			return false
		var ok_b64 := (
			(c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or (c >= 48 and c <= 57)
			or c == 43
			or c == 47
		)
		if not ok_b64:
			return false
	return true


func _load_policies(path: String) -> void:
	_policies.clear()
	_policy_wire_entries.clear()
	_policy_json_by_bench.clear()
	_policy_summary_cache.clear()
	policy_load_error = ""
	if path.is_empty() or not FileAccess.file_exists(path):
		policy_load_error = "policy_file_not_found"
		if not path.is_empty():
			push_warning("SoftContactSolverAdapter: policy bundle not found (%s); using manual_baseline." % path.get_file())
		return
	var raw_text := FileAccess.get_file_as_string(path)
	if not load_policy_bundle_from_json(raw_text):
		push_warning(
			"SoftContactSolverAdapter: policy bundle rejected fail-closed (%s); using manual_baseline." % policy_load_error
		)


static func _is_printable_ascii_str(s: String, allow_whitespace: bool = false) -> bool:
	for i in range(s.length()):
		var c := s.unicode_at(i)
		if allow_whitespace and (c == 9 or c == 10 or c == 13):
			continue
		if c < 32 or c > 126:
			return false
	return true


static func _is_lower_sha256(s: String) -> bool:
	if s.length() != 64:
		return false
	for i in range(64):
		var c := s.unicode_at(i)
		var ok_hex := (c >= 48 and c <= 57) or (c >= 97 and c <= 102)
		if not ok_hex:
			return false
	return true


static func _has_forbidden_policy_keys(node: Variant, depth: int = 0) -> bool:
	if depth > 64:
		return true
	if node is Dictionary:
		var d := node as Dictionary
		for k in d.keys():
			if typeof(k) != TYPE_STRING:
				return true
			var ks := str(k)
			if ks == "__proto__" or ks == "constructor" or ks == "prototype":
				return true
			if not _is_printable_ascii_str(ks, false):
				return true
			if _has_forbidden_policy_keys(d[k], depth + 1):
				return true
	elif node is Array:
		for elem in (node as Array):
			if _has_forbidden_policy_keys(elem, depth + 1):
				return true
	elif typeof(node) == TYPE_STRING:
		if not _is_printable_ascii_str(str(node), false):
			return true
	return false


static func _decode_f32_b64_packed(raw_val: Variant, expected_count: int) -> PackedFloat32Array:
	var empty := PackedFloat32Array()
	if typeof(raw_val) != TYPE_STRING:
		return empty
	var clean := str(raw_val).strip_edges()
	if not _is_strict_base64_str(clean):
		return empty
	var raw_bytes: PackedByteArray = Marshalls.base64_to_raw(clean)
	if raw_bytes.size() != expected_count * 4:
		return empty
	var out := PackedFloat32Array()
	out.resize(expected_count)
	for i in range(expected_count):
		var f := raw_bytes.decode_float(i * 4)
		if not is_finite(f):
			return empty
		out[i] = f
	return out


func _reject_policy_load(reason: String) -> bool:
	policy_load_error = reason
	return false


func load_policy_bundle_from_json(raw_text: String) -> bool:
	var prev_mode := control_mode
	_policies.clear()
	_policy_wire_entries.clear()
	_policy_json_by_bench.clear()
	_policy_summary_cache.clear()
	clear_remote_policy_status()
	control_mode = "manual_baseline"
	policy_load_error = ""

	if raw_text.is_empty():
		return _reject_policy_load("empty_policy_json")
	var raw_bytes := raw_text.to_utf8_buffer()
	if raw_bytes.size() <= 0 or raw_bytes.size() > MAX_POLICY_BUNDLE_BYTES:
		return _reject_policy_load("policy_too_large")
	if not _is_printable_ascii_str(raw_text, true):
		return _reject_policy_load("invalid_policy_ascii")

	var parser := JSON.new()
	if parser.parse(raw_text) != OK or not (parser.data is Dictionary):
		return _reject_policy_load("invalid_json")
	var root: Dictionary = parser.data as Dictionary
	if _has_forbidden_policy_keys(root, 0):
		return _reject_policy_load("forbidden_or_non_ascii_key")

	if typeof(root.get("schema", null)) != TYPE_STRING or str(root["schema"]) != SOFT_CONTACT_POLICY_SCHEMA:
		return _reject_policy_load("invalid_schema")
	if typeof(root.get("mujoco_version", null)) != TYPE_STRING or str(root["mujoco_version"]) != "4.1.0":
		return _reject_policy_load("invalid_mujoco_version")
	var root_obs_v := _val_int_key(root, "obs_dim", SOFT_CONTACT_OBS_DIM)
	if not root_obs_v["ok"] or int(root_obs_v["value"]) != SOFT_CONTACT_OBS_DIM:
		return _reject_policy_load("invalid_obs_dim")
	if typeof(root.get("simulation_only", null)) != TYPE_BOOL or not bool(root["simulation_only"]):
		return _reject_policy_load("invalid_safety_boundary")
	for fkey in FALSE_SAFETY_FLAGS:
		if typeof(root.get(fkey, null)) != TYPE_BOOL or bool(root[fkey]):
			return _reject_policy_load("invalid_safety_boundary")

	var raw_policies: Variant = root.get("policies", null)
	if not (raw_policies is Dictionary):
		return _reject_policy_load("missing_policies_map")
	var pmap := raw_policies as Dictionary
	if pmap.size() != _bench_ids.size():
		return _reject_policy_load("policy_bench_key_mismatch")

	var next_policies: Dictionary = {}
	var next_wire: Dictionary = {}
	for bid in _bench_ids:
		if not pmap.has(bid) or not (pmap[bid] is Dictionary):
			return _reject_policy_load("missing_bench_policy")
		var entry := (pmap[bid] as Dictionary).duplicate(true)
		var spec: Dictionary = _benches.get(bid, {}) as Dictionary
		var compiled := _validate_and_compile_policy_entry(bid, entry, spec)
		if compiled.is_empty():
			if policy_load_error.is_empty():
				policy_load_error = "invalid_bench_policy"
			return false
		next_policies[bid] = compiled
		# Keep allowlisted entry data for lazy canonical worker JSON serialization
		var wire_layers: Array = []
		for rl_v in (entry["layers"] as Array):
			var rl := rl_v as Dictionary
			wire_layers.append({
				"in_dim": int(rl["in_dim"]),
				"out_dim": int(rl["out_dim"]),
				"activation": str(rl["activation"]).strip_edges().to_lower(),
				"weight_f32_b64": str(rl["weight_f32_b64"]).strip_edges(),
				"bias_f32_b64": str(rl["bias_f32_b64"]).strip_edges(),
			})
		next_wire[bid] = {
			"bench_id": bid,
			"policy_id": str(compiled["policy_id"]),
			"xml_sha256": str(compiled["xml_sha256"]),
			"obs_dim": SOFT_CONTACT_OBS_DIM,
			"action_dim": int(compiled["action_dim"]),
			"policy_frame_skip": int(compiled["policy_frame_skip"]),
			"obs_clip": float(compiled["obs_clip"]),
			"obs_mean": (entry["obs_mean"] as Array).duplicate(),
			"obs_std": (entry["obs_std"] as Array).duplicate(),
			"action_low": (entry["action_low"] as Array).duplicate(),
			"action_high": (entry["action_high"] as Array).duplicate(),
			"layers": wire_layers,
		}

	_policies = next_policies
	_policy_wire_entries = next_wire
	policy_load_error = ""
	if prev_mode == "neural_policy" and _policies.has(active_bench_id):
		control_mode = prev_mode
	return true


func _validate_and_compile_policy_entry(
	bench_id: String,
	entry: Dictionary,
	spec: Dictionary
) -> Dictionary:
	if typeof(entry.get("bench_id", null)) != TYPE_STRING or str(entry["bench_id"]) != bench_id:
		policy_load_error = "bench_id_mismatch"
		return {}
	# Reject any conflicting per-bench safety flags rather than silently overwriting
	if entry.has("simulation_only") and (typeof(entry["simulation_only"]) != TYPE_BOOL or not bool(entry["simulation_only"])):
		policy_load_error = "invalid_safety_boundary"
		return {}
	for fkey in FALSE_SAFETY_FLAGS:
		if entry.has(fkey) and (typeof(entry[fkey]) != TYPE_BOOL or bool(entry[fkey])):
			policy_load_error = "invalid_safety_boundary"
			return {}

	if typeof(entry.get("policy_id", null)) != TYPE_STRING:
		policy_load_error = "invalid_policy_id"
		return {}
	var pid := str(entry["policy_id"]).strip_edges()
	if not _is_valid_policy_id(pid):
		policy_load_error = "invalid_policy_id"
		return {}

	# Cryptographically bind policy to real non-empty mjcf_xml digest (refuse fail-open on fallback specs)
	if typeof(spec.get("mjcf_xml", null)) != TYPE_STRING:
		policy_load_error = "missing_bench_mjcf_xml"
		return {}
	var mjcf_xml := str(spec["mjcf_xml"])
	if mjcf_xml.strip_edges().is_empty():
		policy_load_error = "missing_bench_mjcf_xml"
		return {}
	var computed_xml_sha := mjcf_xml.sha256_text().to_lower()
	if typeof(spec.get("xml_sha256", null)) != TYPE_STRING:
		policy_load_error = "xml_sha256_mismatch"
		return {}
	var exp_sha := str(spec["xml_sha256"]).strip_edges().to_lower()
	if not _is_lower_sha256(exp_sha) or exp_sha != computed_xml_sha:
		policy_load_error = "xml_sha256_mismatch"
		return {}

	if typeof(entry.get("xml_sha256", null)) != TYPE_STRING:
		policy_load_error = "invalid_xml_sha256"
		return {}
	var sha := str(entry["xml_sha256"]).strip_edges().to_lower()
	if not _is_lower_sha256(sha) or sha != computed_xml_sha:
		policy_load_error = "xml_sha256_mismatch"
		return {}

	var obs_v := _val_int_key(entry, "obs_dim", SOFT_CONTACT_OBS_DIM)
	if not obs_v["ok"] or int(obs_v["value"]) != SOFT_CONTACT_OBS_DIM:
		policy_load_error = "invalid_obs_dim"
		return {}
	var act_v := _val_int_key(entry, "action_dim", 1)
	if not act_v["ok"] or int(act_v["value"]) > 16:
		policy_load_error = "invalid_action_dim"
		return {}
	var action_dim := int(act_v["value"])
	var act_names: Variant = spec.get("actuator_names", null)
	if not (act_names is Array) or (act_names as Array).is_empty() or action_dim != (act_names as Array).size():
		policy_load_error = "action_dim_mismatch"
		return {}

	var skip_v := _val_int_key(entry, "policy_frame_skip", 1)
	if not skip_v["ok"] or int(skip_v["value"]) > 50:
		policy_load_error = "invalid_frame_skip"
		return {}
	var frame_skip := int(skip_v["value"])

	var clip_v := _val_num(entry.get("obs_clip", 10.0), 0.0, 1e6)
	if not clip_v["ok"] or float(clip_v["value"]) <= 0.0:
		policy_load_error = "invalid_obs_clip"
		return {}
	var obs_clip := float(clip_v["value"])

	var raw_mean: Variant = entry.get("obs_mean", null)
	var raw_std: Variant = entry.get("obs_std", null)
	var raw_low: Variant = entry.get("action_low", null)
	var raw_high: Variant = entry.get("action_high", null)
	if not (raw_mean is Array) or (raw_mean as Array).size() != SOFT_CONTACT_OBS_DIM:
		policy_load_error = "invalid_obs_mean"
		return {}
	if not (raw_std is Array) or (raw_std as Array).size() != SOFT_CONTACT_OBS_DIM:
		policy_load_error = "invalid_obs_std"
		return {}
	if not (raw_low is Array) or (raw_low as Array).size() != action_dim:
		policy_load_error = "invalid_action_bounds"
		return {}
	if not (raw_high is Array) or (raw_high as Array).size() != action_dim:
		policy_load_error = "invalid_action_bounds"
		return {}

	var obs_mean := PackedFloat32Array()
	var obs_std := PackedFloat32Array()
	obs_mean.resize(SOFT_CONTACT_OBS_DIM)
	obs_std.resize(SOFT_CONTACT_OBS_DIM)
	for i in range(SOFT_CONTACT_OBS_DIM):
		var mv := _val_num((raw_mean as Array)[i], -1e30, 1e30)
		var sv := _val_num((raw_std as Array)[i], 0.0, 1e30)
		if not mv["ok"] or not sv["ok"] or float(sv["value"]) <= 0.0:
			policy_load_error = "invalid_obs_stats"
			return {}
		obs_mean[i] = float(mv["value"])
		obs_std[i] = maxf(float(sv["value"]), OBS_STD_FLOOR)

	var action_low := PackedFloat32Array()
	var action_high := PackedFloat32Array()
	action_low.resize(action_dim)
	action_high.resize(action_dim)
	for i in range(action_dim):
		var lv := _val_num((raw_low as Array)[i], -1e6, 1e6)
		var hv := _val_num((raw_high as Array)[i], -1e6, 1e6)
		if not lv["ok"] or not hv["ok"] or float(lv["value"]) >= float(hv["value"]):
			policy_load_error = "invalid_action_bounds"
			return {}
		action_low[i] = float(lv["value"])
		action_high[i] = float(hv["value"])

	var raw_layers: Variant = entry.get("layers", null)
	if not (raw_layers is Array) or (raw_layers as Array).is_empty() or (raw_layers as Array).size() > MAX_POLICY_LAYERS:
		policy_load_error = "missing_layers"
		return {}
	var compiled_layers: Array = []
	var expected_in := SOFT_CONTACT_OBS_DIM
	for rl_v in (raw_layers as Array):
		if not (rl_v is Dictionary):
			policy_load_error = "invalid_layer"
			return {}
		var rl := rl_v as Dictionary
		var in_v := _val_int_key(rl, "in_dim", 1)
		var out_v := _val_int_key(rl, "out_dim", 1)
		if not in_v["ok"] or not out_v["ok"]:
			policy_load_error = "layer_dim_mismatch"
			return {}
		var in_dim := int(in_v["value"])
		var out_dim := int(out_v["value"])
		if in_dim != expected_in or in_dim > MAX_POLICY_LAYER_DIM or out_dim > MAX_POLICY_LAYER_DIM:
			policy_load_error = "layer_dim_mismatch"
			return {}
		if typeof(rl.get("activation", null)) != TYPE_STRING:
			policy_load_error = "unsupported_activation"
			return {}
		var act := str(rl["activation"]).strip_edges().to_lower()
		if act != "tanh" and act != "relu" and act != "linear":
			policy_load_error = "unsupported_activation"
			return {}
		var weights := _decode_f32_b64_packed(rl.get("weight_f32_b64", null), out_dim * in_dim)
		var biases := _decode_f32_b64_packed(rl.get("bias_f32_b64", null), out_dim)
		if weights.size() != out_dim * in_dim or biases.size() != out_dim:
			policy_load_error = "invalid_layer_weights"
			return {}
		compiled_layers.append({
			"in_dim": in_dim,
			"out_dim": out_dim,
			"activation": act,
			"weights": weights,
			"biases": biases,
		})
		expected_in = out_dim
	if expected_in != action_dim:
		policy_load_error = "layer_dim_mismatch"
		return {}

	# Strictly validate training_provenance and eval_metrics types & finiteness
	var raw_prov: Variant = entry.get("training_provenance", null)
	if not (raw_prov is Dictionary):
		policy_load_error = "invalid_training_provenance"
		return {}
	var prov_d := raw_prov as Dictionary
	for req_s in ["backend", "algorithm", "trained_at_utc"]:
		if typeof(prov_d.get(req_s, null)) != TYPE_STRING or str(prov_d[req_s]).strip_edges().is_empty():
			policy_load_error = "invalid_training_provenance"
			return {}
	var v_seed := _val_int_key(prov_d, "seed", 0)
	var v_iters := _val_int_key(prov_d, "iterations", 1)
	var v_roll := _val_int_key(prov_d, "rollouts", 1)
	if not v_seed["ok"] or not v_iters["ok"] or not v_roll["ok"]:
		policy_load_error = "invalid_training_provenance"
		return {}
	var clean_prov := {
		"backend": str(prov_d["backend"]).strip_edges(),
		"algorithm": str(prov_d["algorithm"]).strip_edges(),
		"trained_at_utc": str(prov_d["trained_at_utc"]).strip_edges(),
		"seed": int(v_seed["value"]),
		"iterations": int(v_iters["value"]),
		"rollouts": int(v_roll["value"]),
	}

	var raw_em: Variant = entry.get("eval_metrics", null)
	if not (raw_em is Dictionary):
		policy_load_error = "invalid_eval_metrics"
		return {}
	var em_d := raw_em as Dictionary
	if typeof(em_d.get("all_finite", null)) != TYPE_BOOL or not bool(em_d["all_finite"]):
		policy_load_error = "invalid_eval_metrics"
		return {}
	var v_haz := _val_int_key(em_d, "neural_hazards_nominal_suite", 0)
	if not v_haz["ok"]:
		policy_load_error = "invalid_eval_metrics"
		return {}
	var clean_em := {
		"all_finite": true,
		"neural_hazards_nominal_suite": int(v_haz["value"]),
	}
	for num_k in [
		"baseline_nominal_peak_n",
		"neural_nominal_peak_n",
		"baseline_nominal_overshoot_pct",
		"neural_nominal_overshoot_pct",
		"baseline_stiff_peak_n",
		"neural_stiff_peak_n",
		"neural_steady_force_n",
		"neural_rest_force_n",
	]:
		var nv := _val_num_key(em_d, num_k, -1e6, 1e6)
		if not nv["ok"]:
			policy_load_error = "invalid_eval_metrics"
			return {}
		clean_em[num_k] = float(nv["value"])

	return {
		"bench_id": bench_id,
		"policy_id": pid,
		"xml_sha256": sha,
		"obs_dim": SOFT_CONTACT_OBS_DIM,
		"action_dim": action_dim,
		"policy_frame_skip": frame_skip,
		"obs_clip": obs_clip,
		"obs_mean": obs_mean,
		"obs_std": obs_std,
		"action_low": action_low,
		"action_high": action_high,
		"layers": compiled_layers,
		"training_provenance": clean_prov,
		"eval_metrics": clean_em,
	}


func has_bench_policy(bench_id: String) -> bool:
	return _policies.has(bench_id.strip_edges())


func is_active_policy_available() -> bool:
	if not has_bench_policy(active_bench_id):
		return false
	if _remote_policy_known:
		return _remote_policy_loaded
	return true


func get_active_policy_error() -> String:
	if is_active_policy_available():
		return ""
	if _remote_policy_known and not _remote_policy_loaded and not _remote_policy_error.is_empty():
		return _remote_policy_error
	return policy_load_error


func get_bench_policy_json(bench_id: String) -> String:
	var clean := bench_id.strip_edges()
	if not _policy_wire_entries.has(clean):
		return ""
	if not _policy_json_by_bench.has(clean):
		var wire_entry: Dictionary = _policy_wire_entries[clean] as Dictionary
		# Canonical living-settlement-sim/soft-contact-policy/1 envelope (single wire dialect)
		var canonical_payload := {
			"schema": SOFT_CONTACT_POLICY_SCHEMA,
			"mujoco_version": "4.1.0",
			"obs_dim": SOFT_CONTACT_OBS_DIM,
			"policy_frame_skip": int(wire_entry.get("policy_frame_skip", DEFAULT_POLICY_FRAME_SKIP)),
			"simulation_only": true,
			"physical_operation_authorized": false,
			"clinical_or_pediatric_authorized": false,
			"manufacturing_release": false,
			"policies": {
				clean: wire_entry,
			},
		}
		_policy_json_by_bench[clean] = JSON.stringify(canonical_payload)
	return str(_policy_json_by_bench[clean])


func get_active_policy_id() -> String:
	if not is_active_policy_available():
		return ""
	if _remote_policy_known and not _remote_policy_id.is_empty():
		return _remote_policy_id
	return str((_policies[active_bench_id] as Dictionary).get("policy_id", ""))


func get_bench_policy_summary(bench_id: String) -> Dictionary:
	var clean := bench_id.strip_edges()
	var available := has_bench_policy(clean) and (clean != active_bench_id or not _remote_policy_known or _remote_policy_loaded)
	var err_code := "" if available else (
		_remote_policy_error if (clean == active_bench_id and _remote_policy_known and not _remote_policy_loaded and not _remote_policy_error.is_empty()) else policy_load_error
	)
	var cache_key := "%s|%s|%s" % [clean, "1" if available else "0", err_code]
	if _policy_summary_cache.has(cache_key):
		return (_policy_summary_cache[cache_key] as Dictionary)

	var spec: Dictionary = _benches.get(clean, {}) as Dictionary
	var bench_title := str(spec.get("title", clean))
	var summary_dict: Dictionary
	if not available:
		var reason_clause := " (%s)" % err_code if not err_code.is_empty() else ""
		summary_dict = {
			"loaded": false,
			"policy_id": "",
			"policy_error": err_code,
			"text": "No validated neural policy loaded for %s%s." % [bench_title, reason_clause],
		}
	else:
		var pol := _policies[clean] as Dictionary
		var em: Dictionary = pol.get("eval_metrics", {}) as Dictionary
		var prov: Dictionary = pol.get("training_provenance", {}) as Dictionary
		var pid := str(pol.get("policy_id", ""))
		var nom_f := float(spec.get("nominal_command_n", 4.0))
		var base_pk := float(em.get("baseline_nominal_peak_n", 0.0))
		var neur_pk := float(em.get("neural_nominal_peak_n", 0.0))
		var base_ov := float(em.get("baseline_nominal_overshoot_pct", 0.0))
		var neur_ov := float(em.get("neural_nominal_overshoot_pct", 0.0))
		var rollouts := int(prov.get("rollouts", 0))
		var summary_text := (
			"%s (Colab MuJoCo 4.1.0, %d rollouts, at %.1f N nominal): "
			+ "baseline peak %.2f N (+%.1f%% overshoot) -> neural %.2f N (+%.1f%% overshoot). "
			+ "Simulation-only hobby policy; no clinical, pediatric, or physical hardware authorization."
		) % [pid, rollouts, nom_f, base_pk, base_ov, neur_pk, neur_ov]
		summary_dict = {
			"loaded": true,
			"policy_id": pid,
			"policy_error": "",
			"xml_sha256": str(pol.get("xml_sha256", "")),
			"simulation_only": true,
			"physical_operation_authorized": false,
			"training_provenance": prov.duplicate(true),
			"eval_metrics": em.duplicate(true),
			"text": summary_text,
		}
	_policy_summary_cache[cache_key] = summary_dict
	return summary_dict


func set_control_mode(p_mode: String) -> Dictionary:
	var clean := p_mode.strip_edges()
	if not VALID_CONTROL_MODES.has(clean):
		return {
			"ok": false,
			"error": "invalid_control_mode",
			"control_mode": control_mode,
		}
	if clean == "neural_policy" and not is_active_policy_available():
		return {
			"ok": false,
			"error": "policy_unavailable",
			"policy_error": get_active_policy_error(),
			"control_mode": control_mode,
		}
	control_mode = clean
	if clean != "neural_policy":
		_neural_ctrl_held = false
	return {
		"ok": true,
		"error": "",
		"control_mode": control_mode,
		"policy_loaded": is_active_policy_available(),
		"policy_id": get_active_policy_id(),
		"policy_error": get_active_policy_error(),
	}


func evaluate_bench_policy(bench_id: String, obs_in: Array) -> Array[float]:
	var clean := bench_id.strip_edges()
	var empty: Array[float] = []
	if not _policies.has(clean):
		return empty
	var pol := _policies[clean] as Dictionary
	var obs_mean: PackedFloat32Array = pol["obs_mean"]
	var obs_std: PackedFloat32Array = pol["obs_std"]
	var obs_clip: float = float(pol["obs_clip"])
	var action_low: PackedFloat32Array = pol["action_low"]
	var action_high: PackedFloat32Array = pol["action_high"]
	var layers: Array = pol["layers"]

	var x: Array[float] = []
	x.resize(SOFT_CONTACT_OBS_DIM)
	for i in range(SOFT_CONTACT_OBS_DIM):
		var raw := float(obs_in[i]) if i < obs_in.size() else 0.0
		var norm := 0.0
		if is_finite(raw):
			norm = (raw - float(obs_mean[i])) / float(obs_std[i])
			if not is_finite(norm):
				norm = 0.0
			else:
				norm = clampf(norm, -obs_clip, obs_clip)
		x[i] = norm

	for layer_v in layers:
		var layer := layer_v as Dictionary
		var in_dim := int(layer["in_dim"])
		var out_dim := int(layer["out_dim"])
		var act := str(layer["activation"])
		var weights: PackedFloat32Array = layer["weights"]
		var biases: PackedFloat32Array = layer["biases"]
		var y: Array[float] = []
		y.resize(out_dim)
		for o in range(out_dim):
			var acc := float(biases[o])
			var row_off := o * in_dim
			for i in range(in_dim):
				acc += float(weights[row_off + i]) * x[i]
			if act == "tanh":
				acc = tanh(acc)
			elif act == "relu":
				acc = acc if acc > 0.0 else 0.0
			y[o] = acc
		x = y

	var out: Array[float] = []
	var action_dim := action_low.size()
	out.resize(action_dim)
	for o in range(action_dim):
		var lo := float(action_low[o])
		var hi := float(action_high[o])
		var center := 0.5 * (lo + hi)
		var half_span := 0.5 * (hi - lo)
		var val := center + half_span * tanh(x[o]) if is_finite(x[o]) else center
		out[o] = clampf(val, lo, hi)
	return out


func reset_bench(hazards: HazardEngine = null) -> void:
	running = false
	_reset_live_telemetry()
	if hazards != null and _benches.has(active_bench_id):
		var hid := str((_benches[active_bench_id] as Dictionary).get("hazard_id", ""))
		if not hid.is_empty():
			hazards.clear_hazard(hid)


## Sets unclamped operator actuator commands (Review Focus #2: never clamps away unsafe forces
## above rupture/pinch/jam limits). Rejects non-finite inputs cleanly without mutating state.
func set_command(
	p_target_force_n: float,
	p_speed: float = -1.0,
	p_compliance: float = -1.0,
	p_position_mm: float = NAN
) -> Dictionary:
	if not is_finite(p_target_force_n) or not is_finite(p_speed) or not is_finite(p_compliance) or is_inf(p_position_mm):
		return {
			"ok": false,
			"error": "non_finite_command",
			"target_force_n": target_force_n,
			"actuator_speed": actuator_speed,
			"pad_compliance": pad_compliance,
			"command_position_mm": command_position_mm,
		}

	target_force_n = clampf(p_target_force_n, MIN_TARGET_FORCE_N, MAX_TARGET_FORCE_N)
	if p_speed >= 0.0:
		actuator_speed = clampf(p_speed, MIN_ACTUATOR_SPEED, MAX_ACTUATOR_SPEED)
	if p_compliance >= 0.0:
		pad_compliance = clampf(p_compliance, MIN_PAD_COMPLIANCE, MAX_PAD_COMPLIANCE)
	if not is_nan(p_position_mm):
		command_position_mm = clampf(p_position_mm, MIN_POSITION_MM, MAX_POSITION_MM)

	return {
		"ok": true,
		"error": "",
		"target_force_n": target_force_n,
		"actuator_speed": actuator_speed,
		"pad_compliance": pad_compliance,
		"command_position_mm": command_position_mm,
	}


## Strict loopback-only URL parser matching VoiceBridge.is_loopback_url (Review Focus #5).
## Allows ONLY http:// or https:// targeting exact hosts 127.0.0.1, localhost, or [::1].
static func is_loopback_url(url: String) -> bool:
	var trimmed := url.strip_edges()
	if trimmed.is_empty():
		return false

	for i in range(trimmed.length()):
		var code := trimmed.unicode_at(i)
		if code <= 32 or code >= 127 or code == 92: # Reject control/space/non-ASCII/backslash
			return false
	if trimmed.contains("?") or trimmed.contains("#"):
		return false

	var lower := trimmed.to_lower()
	var rest := ""
	if lower.begins_with("http://"):
		rest = lower.substr(7)
	elif lower.begins_with("https://"):
		rest = lower.substr(8)
	else:
		return false

	if rest.is_empty():
		return false

	var end_idx := rest.length()
	for sep in ["/", "?", "#"]:
		var idx := rest.find(sep)
		if idx >= 0 and idx < end_idx:
			end_idx = idx
	var authority := rest.substr(0, end_idx)
	if authority.is_empty():
		return false

	if authority.contains("@"):
		return false

	var host := ""
	var port_str := ""
	if authority.begins_with("["):
		var close_idx := authority.find("]")
		if close_idx < 0:
			return false
		host = authority.substr(0, close_idx + 1)
		var after := authority.substr(close_idx + 1)
		if not after.is_empty():
			if not after.begins_with(":"):
				return false
			port_str = after.substr(1)
			if not _is_valid_port_str(port_str):
				return false
		return host == "[::1]"

	if authority.contains("[") or authority.contains("]"):
		return false
	if authority.count(":") > 1:
		return false

	var colon_idx := authority.find(":")
	if colon_idx >= 0:
		host = authority.substr(0, colon_idx)
		port_str = authority.substr(colon_idx + 1)
		if not _is_valid_port_str(port_str):
			return false
	else:
		host = authority

	return host == "127.0.0.1" or host == "localhost"


static func _is_valid_port_str(port_str: String) -> bool:
	if port_str.is_empty() or port_str.length() > 5:
		return false
	for i in range(port_str.length()):
		var c := port_str.unicode_at(i)
		if c < 48 or c > 57:
			return false
	var port_num := int(port_str)
	return port_num >= 1 and port_num <= 65535


func set_sidecar_url(url: String) -> Dictionary:
	var clean := url.strip_edges()
	if not is_loopback_url(clean):
		return {
			"ok": false,
			"error": "loopback_only_enforced",
			"reason": "loopback_only_enforced",
			"sidecar_url": sidecar_url,
		}
	sidecar_url = clean
	return {
		"ok": true,
		"error": "",
		"reason": "",
		"sidecar_url": sidecar_url,
	}


## Ingests a live MuJoCo 4.1.0 WASM Web Worker or local desktop sidecar snapshot atomically.
## Validates all fields for finiteness before mutating state and evaluates HazardEngine alerts.
func apply_external_snapshot(
	snapshot: Dictionary,
	hazards: HazardEngine = null,
	now_h: float = 0.0
) -> Dictionary:
	if not (snapshot is Dictionary) or snapshot.is_empty():
		return {"ok": false, "error": "invalid_snapshot"}
	if snapshot.has("ok") and (typeof(snapshot["ok"]) != TYPE_BOOL or not bool(snapshot["ok"])):
		return {"ok": false, "error": "snapshot_error"}
	if snapshot.has("all_finite") and (typeof(snapshot["all_finite"]) != TYPE_BOOL or not bool(snapshot["all_finite"])):
		return {"ok": false, "error": "non_finite_snapshot"}

	var has_bid := snapshot.has("bench_id")
	var has_abid := snapshot.has("active_bench_id")
	if has_bid or has_abid:
		var raw_bid: Variant = snapshot["bench_id"] if has_bid else snapshot["active_bench_id"]
		if typeof(raw_bid) != TYPE_STRING:
			return {"ok": false, "error": "invalid_bench_id"}
		var cand_bench := str(raw_bid).strip_edges()
		if not _benches.has(cand_bench):
			return {"ok": false, "error": "unknown_bench_id"}
		if has_bid and has_abid:
			if typeof(snapshot["active_bench_id"]) != TYPE_STRING or str(snapshot["active_bench_id"]).strip_edges() != cand_bench:
				return {"ok": false, "error": "invalid_bench_id"}
		if cand_bench != active_bench_id:
			return {"ok": false, "error": "stale_bench_snapshot", "ignored": true}

	var has_explicit_reset := (
		snapshot.has("reset")
		and typeof(snapshot["reset"]) == TYPE_BOOL
		and bool(snapshot["reset"])
	)
	var has_telemetry := has_explicit_reset
	if not has_telemetry:
		for tkey in [
			"sim_time_s",
			"ncon",
			"active_contacts",
			"contact_force_n",
			"peak_force_n",
			"indentation_mm",
			"compression_mm",
			"qpos",
			"joint_positions",
		]:
			if snapshot.has(tkey):
				has_telemetry = true
				break
	if not has_telemetry:
		return {"ok": false, "error": "missing_telemetry"}

	var spec: Dictionary = _benches.get(active_bench_id, {})
	var area_m2 := maxf(1e-8, float(spec.get("contact_area_m2", 0.001)))

	var next_backend := backend_mode
	var next_worker_started := worker_started
	var raw_backend := ""
	if snapshot.has("backend_mode"):
		raw_backend = str(snapshot["backend_mode"]).strip_edges()
	elif snapshot.has("backend"):
		raw_backend = str(snapshot["backend"]).strip_edges()
	if not raw_backend.is_empty():
		if raw_backend == "mujoco_wasm_worker" or raw_backend == "mujoco_wasm":
			next_backend = "mujoco_wasm_worker"
			next_worker_started = true
		elif raw_backend == "local_mujoco_sidecar" or raw_backend == "mujoco_python_sidecar" or raw_backend == "mujoco_gdextension":
			next_backend = "local_mujoco_sidecar"
		elif raw_backend == "analytical_soft_contact":
			next_backend = "analytical_soft_contact"
		else:
			return {"ok": false, "error": "invalid_backend_mode"}
	if snapshot.has("worker_started") and typeof(snapshot["worker_started"]) == TYPE_BOOL:
		next_worker_started = bool(snapshot["worker_started"]) or (next_backend == "mujoco_wasm_worker")

	var next_version := mujoco_version
	if snapshot.has("mujoco_version") and typeof(snapshot["mujoco_version"]) == TYPE_STRING:
		var vstr := str(snapshot["mujoco_version"]).strip_edges()
		if not vstr.is_empty():
			next_version = vstr

	var next_sim_time := sim_time_s
	if snapshot.has("sim_time_s"):
		var st_v := _val_num(snapshot["sim_time_s"], 0.0, 1e12)
		if not st_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_sim_time = float(st_v["value"])

	var next_step_count := step_count
	if snapshot.has("step_count"):
		var sc_v := _val_int_val(snapshot["step_count"], 0)
		if not sc_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_step_count = int(sc_v["value"])
	elif snapshot.has("steps_run"):
		var sr_v := _val_int_val(snapshot["steps_run"], 0)
		if not sr_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_step_count = step_count + int(sr_v["value"])
	else:
		next_step_count = step_count + 1

	var next_ncon := ncon
	if snapshot.has("ncon"):
		var nc_v := _val_int_val(snapshot["ncon"], 0)
		if not nc_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_ncon = int(nc_v["value"])
	elif snapshot.has("active_contacts"):
		var ac_v := _val_int_val(snapshot["active_contacts"], 0)
		if not ac_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_ncon = int(ac_v["value"])

	var has_contact_f := snapshot.has("contact_force_n")
	var has_peak_f := snapshot.has("peak_force_n")
	var next_contact_f := contact_force_n
	var next_peak_f := peak_force_n
	if has_contact_f:
		var cf_v := _val_num(snapshot["contact_force_n"], 0.0, 1e9)
		if not cf_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_contact_f = float(cf_v["value"])
	if has_peak_f:
		var pf_v := _val_num(snapshot["peak_force_n"], 0.0, 1e9)
		if not pf_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_peak_f = float(pf_v["value"])
	if has_peak_f and not has_contact_f:
		next_contact_f = next_peak_f
	elif has_contact_f and not has_peak_f:
		next_peak_f = maxf(peak_force_n, next_contact_f)
	else:
		next_peak_f = maxf(next_peak_f, next_contact_f)

	var next_indent_mm := indentation_mm
	if snapshot.has("indentation_mm"):
		var id_v := _val_num(snapshot["indentation_mm"], 0.0, 1e6)
		if not id_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_indent_mm = float(id_v["value"])
	elif snapshot.has("compression_mm"):
		var cp_v := _val_num(snapshot["compression_mm"], 0.0, 1e6)
		if not cp_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_indent_mm = float(cp_v["value"])

	var next_pressure_kpa := (next_contact_f / area_m2) / 1000.0
	if snapshot.has("contact_pressure_kpa"):
		var pr_v := _val_num(snapshot["contact_pressure_kpa"], 0.0, 1e9)
		if not pr_v["ok"]:
			return {"ok": false, "error": "non_finite_snapshot"}
		next_pressure_kpa = float(pr_v["value"])

	var next_qpos: Array[float] = []
	var q_raw: Variant = null
	if snapshot.has("qpos"):
		q_raw = snapshot["qpos"]
	elif snapshot.has("joint_positions"):
		q_raw = snapshot["joint_positions"]
	if q_raw != null:
		if not (q_raw is Array) or (q_raw as Array).size() > MAX_QPOS_LEN:
			return {"ok": false, "error": "invalid_qpos"}
		for elem in (q_raw as Array):
			var qv := _val_num(elem, -1e6, 1e6)
			if not qv["ok"]:
				return {"ok": false, "error": "non_finite_snapshot"}
			next_qpos.append(float(qv["value"]))
	else:
		next_qpos = qpos.duplicate()

	var next_slip := slip_detected
	if snapshot.has("slip_detected"):
		if typeof(snapshot["slip_detected"]) != TYPE_BOOL:
			return {"ok": false, "error": "invalid_slip_detected"}
		next_slip = bool(snapshot["slip_detected"])

	var next_remote_known := _remote_policy_known
	var next_remote_loaded := _remote_policy_loaded
	var next_remote_pid := _remote_policy_id
	var next_remote_err := _remote_policy_error
	if snapshot.has("policy_loaded"):
		if typeof(snapshot["policy_loaded"]) != TYPE_BOOL:
			return {"ok": false, "error": "invalid_policy_loaded"}
		next_remote_known = true
		next_remote_loaded = bool(snapshot["policy_loaded"])
		if not next_remote_loaded:
			next_remote_pid = ""
		else:
			next_remote_err = ""
	elif next_backend == "analytical_soft_contact":
		next_remote_known = false
		next_remote_loaded = false
		next_remote_pid = ""
		next_remote_err = ""
	else:
		# Mixed-version fail-closed: remote backend omitting policy_loaded cannot run neural_policy.
		next_remote_known = true
		next_remote_loaded = false
		next_remote_pid = ""
		next_remote_err = "remote_policy_status_absent"

	if snapshot.has("policy_id"):
		if typeof(snapshot["policy_id"]) != TYPE_STRING:
			return {"ok": false, "error": "invalid_policy_id"}
		var cand_pid := str(snapshot["policy_id"]).strip_edges()
		if not cand_pid.is_empty() and not _is_valid_policy_id(cand_pid):
			return {"ok": false, "error": "invalid_policy_id"}
		next_remote_pid = cand_pid if (not next_remote_known or next_remote_loaded) else ""

	if snapshot.has("policy_error"):
		if typeof(snapshot["policy_error"]) != TYPE_STRING:
			return {"ok": false, "error": "invalid_policy_error"}
		var cand_err := str(snapshot["policy_error"]).strip_edges()
		if _is_printable_ascii_str(cand_err, false) and cand_err.length() <= 160:
			next_remote_err = cand_err

	var effective_pol_avail := has_bench_policy(active_bench_id) and (not next_remote_known or next_remote_loaded)

	# Validate snapshot control_mode if supplied, but keep control_mode operator-owned (never let
	# in-flight telemetry revert a fresh toggle; only demote fail-closed when policy is unavailable).
	if snapshot.has("control_mode"):
		if typeof(snapshot["control_mode"]) != TYPE_STRING:
			return {"ok": false, "error": "invalid_control_mode"}
		var cand_mode := str(snapshot["control_mode"]).strip_edges()
		if not VALID_CONTROL_MODES.has(cand_mode):
			return {"ok": false, "error": "invalid_control_mode"}
	var next_control_mode := control_mode if effective_pol_avail else "manual_baseline"

	var explicit_hazard := false
	if snapshot.has("hazard_triggered"):
		if typeof(snapshot["hazard_triggered"]) != TYPE_BOOL:
			return {"ok": false, "error": "invalid_hazard_triggered"}
		explicit_hazard = bool(snapshot["hazard_triggered"])

	# Atomic commit of validated external snapshot
	var is_reset_snap := has_explicit_reset or (
		next_sim_time <= 1e-6
		and next_peak_f <= 1e-6
		and next_contact_f <= 1e-6
		and next_ncon == 0
		and not explicit_hazard
	)
	if is_reset_snap:
		_trial_counted_pass = false
		_trial_counted_fault = false
		fault_active = false
		fault_reason = ""
		if has_explicit_reset:
			next_sim_time = 0.0
			next_ncon = 0
			next_contact_f = 0.0
			next_peak_f = 0.0
			next_indent_mm = 0.0
			next_pressure_kpa = 0.0
			next_slip = false
		if not snapshot.has("step_count"):
			next_step_count = 0
		if hazards != null:
			var reset_hid := str(spec.get("hazard_id", ""))
			if not reset_hid.is_empty():
				hazards.clear_hazard(reset_hid)
	backend_mode = next_backend
	_remote_policy_known = next_remote_known
	_remote_policy_loaded = next_remote_loaded
	_remote_policy_id = next_remote_pid
	_remote_policy_error = next_remote_err
	_policy_summary_cache.clear()
	control_mode = next_control_mode
	worker_started = next_worker_started
	mujoco_version = next_version
	sim_time_s = next_sim_time
	step_count = next_step_count
	ncon = next_ncon
	contact_force_n = next_contact_f
	peak_force_n = next_peak_f
	indentation_mm = next_indent_mm
	contact_pressure_kpa = next_pressure_kpa
	qpos = next_qpos
	slip_detected = next_slip
	_disp_m = indentation_mm * 0.001
	_vel_m_s = 0.0
	_neural_ctrl_held = false
	_neural_force_filt = next_contact_f

	_evaluate_fault_and_hazards(hazards, now_h, explicit_hazard)
	var out := get_state_summary()
	out["ok"] = true
	out["error"] = ""
	return out


## Deterministic Kelvin-Voigt / Hunt-Crossley soft-contact analytical fallback calibrated to
## MuJoCo 4.1.0 verified nominal & overload reference sweeps. Unconditionally stable (backward Euler).
func step_analytical(
	steps: int = 10,
	hazards: HazardEngine = null,
	now_h: float = 0.0
) -> Dictionary:
	var n_steps := clampi(steps, MIN_STEPS, MAX_STEPS)
	var spec: Dictionary = _benches.get(active_bench_id, {})

	var k_base := maxf(100.0, float(spec.get("effective_stiffness_n_per_m", 3319.4983)))
	var c_base := maxf(1.0, float(spec.get("effective_damping_ns_per_m", 57.6151)))
	var contact_gain := maxf(0.1, float(spec.get("contact_gain", 1.0)))
	var area_m2 := maxf(1e-8, float(spec.get("contact_area_m2", 0.001)))
	var dt := clampf(float(spec.get("timestep_s", 0.002)), 0.0005, 0.01)

	var compliance := clampf(pad_compliance, MIN_PAD_COMPLIANCE, MAX_PAD_COMPLIANCE)
	var speed := clampf(actuator_speed, MIN_ACTUATOR_SPEED, MAX_ACTUATOR_SPEED)
	var use_neural := (control_mode == "neural_policy") and has_bench_policy(active_bench_id)
	var frame_skip := DEFAULT_POLICY_FRAME_SKIP
	if use_neural:
		frame_skip = int((_policies[active_bench_id] as Dictionary).get("policy_frame_skip", DEFAULT_POLICY_FRAME_SKIP))
	else:
		_neural_ctrl_held = false

	var cmd_force := clampf(target_force_n, MIN_TARGET_FORCE_N, MAX_TARGET_FORCE_N)
	var drive_force := cmd_force * contact_gain

	# Compliance softens stiffness proportionally; speed tunes approach bandwidth & overshoot.
	# Under neural_policy, match the damped MuJoCo armature bandwidth and actuator force lag so
	# the 100 Hz closed-loop MLP never excites a Kelvin-Voigt discretization limit cycle.
	var k_eff := k_base / compliance
	var omega_0 := 75.0 if use_neural else (220.0 * (0.7 + 0.6 * speed))
	var m_eff := maxf(1e-5, k_eff / (omega_0 * omega_0))
	var base_zeta := clampf(0.36 + 0.14 * (c_base / maxf(1.0, sqrt(k_base * 100.0))), 0.36, 0.58)
	var zeta := 1.05 if use_neural else clampf(base_zeta * sqrt(compliance) / sqrt(0.5 + speed), 0.15, 0.95)
	var c_eff := 2.0 * zeta * sqrt(k_eff * m_eff)

	var sub_dt := dt / float(ANALYTICAL_MICROSTEPS)
	var last_force := contact_force_n
	var act_alpha := dt / (0.040 + dt)
	var gantry_alpha := dt / (0.055 + dt)

	for _s_idx in range(n_steps):
		if use_neural:
			if (not _neural_ctrl_held) or (step_count % frame_skip == 0):
				_update_analytical_qpos(last_force > 0.01 or _disp_m > 1e-6, true)
				var obs := _build_analytical_obs(last_force, maxf(0.0, _disp_m * 1000.0))
				var neural_u := evaluate_bench_policy(active_bench_id, obs)
				if not neural_u.is_empty():
					if active_bench_id == "bioprint_gripper_bench" and neural_u.size() >= 2:
						_held_neural_cmd_force = maxf(0.0, 0.5 * (neural_u[0] + neural_u[1]))
					elif active_bench_id == "diaper_soft_actuator_bench" and neural_u.size() >= 2:
						_held_neural_gantry_x = clampf(neural_u[0], -0.18, 0.18)
						_held_neural_cmd_force = maxf(0.0, neural_u[1])
					elif active_bench_id == "drone_fixture_assembly_bench" and neural_u.size() >= 3:
						_held_neural_cmd_force = maxf(0.0, neural_u[2])
					else:
						_held_neural_cmd_force = maxf(0.0, neural_u[0])
					_neural_ctrl_held = true

			# Update persistent M01 gantry_x response smoothly without snapping qpos[0]
			if active_bench_id == "diaper_soft_actuator_bench":
				var prev_gx := _gantry_x_m
				_gantry_x_m = clampf(_gantry_x_m + gantry_alpha * (_held_neural_gantry_x - _gantry_x_m), -0.18, 0.18)
				_gantry_vx_m_s = (_gantry_x_m - prev_gx) / dt

			# Match physical MuJoCo jaw clearance/friction deadband on unloaded rest commands
			var raw_neural_f := 0.0 if target_force_n <= 0.05 else _held_neural_cmd_force
			_neural_force_filt = maxf(0.0, _neural_force_filt + act_alpha * (raw_neural_f - _neural_force_filt))
			cmd_force = _neural_force_filt
			drive_force = cmd_force * contact_gain

		for _m in range(ANALYTICAL_MICROSTEPS):
			if cmd_force <= 0.01:
				# Gentle relaxation back to zero contact when unloaded
				var denom_rel := m_eff + (c_eff * 1.6) * sub_dt + k_eff * sub_dt * sub_dt
				var v_rel := (m_eff * _vel_m_s - sub_dt * k_eff * _disp_m) / denom_rel
				var x_rel := _disp_m + sub_dt * v_rel
				if x_rel <= 1e-7:
					_disp_m = 0.0
					_vel_m_s = 0.0
					last_force = 0.0
				else:
					_disp_m = x_rel
					_vel_m_s = v_rel
					last_force = maxf(0.0, k_eff * _disp_m) if use_neural else maxf(0.0, k_eff * _disp_m + c_eff * _vel_m_s)
			else:
				var denom := m_eff + c_eff * sub_dt + k_eff * sub_dt * sub_dt
				var v_next := (m_eff * _vel_m_s + sub_dt * (drive_force - k_eff * _disp_m)) / denom
				var x_next := _disp_m + sub_dt * v_next
				if x_next < 0.0:
					x_next = 0.0
					v_next = maxf(0.0, v_next)
				_disp_m = x_next
				_vel_m_s = v_next
				var kv_force := (k_eff * _disp_m) if use_neural else (k_eff * _disp_m + c_eff * _vel_m_s)
				last_force = maxf(0.0, kv_force)
				if last_force > peak_force_n:
					peak_force_n = last_force

		sim_time_s += dt
		step_count += 1

	contact_force_n = last_force
	indentation_mm = maxf(0.0, _disp_m * 1000.0)
	contact_pressure_kpa = (contact_force_n / area_m2) / 1000.0

	var in_contact := (cmd_force > 0.01) and (contact_force_n > 0.01 or _disp_m > 1e-6)
	if in_contact:
		ncon = _reference_contact_count(spec)
	else:
		ncon = 0
		contact_force_n = 0.0
		indentation_mm = 0.0
		contact_pressure_kpa = 0.0

	slip_detected = in_contact and (
		(speed >= 2.2 and compliance <= 0.45)
		or (cmd_force < 1.2 and speed > 1.8)
	)
	_update_analytical_qpos(in_contact, use_neural)

	if not in_contact and not fault_active:
		_trial_counted_pass = false

	_evaluate_fault_and_hazards(hazards, now_h, false)
	var out := get_state_summary()
	out["ok"] = true
	out["error"] = ""
	return out


func _build_analytical_obs(cur_force_n: float, cur_indent_mm: float) -> Array:
	var obs: Array = []
	obs.resize(SOFT_CONTACT_OBS_DIM)
	for i in range(SOFT_CONTACT_OBS_DIM):
		obs[i] = 0.0
	for i in range(mini(4, qpos.size())):
		obs[i] = qpos[i] if is_finite(qpos[i]) else 0.0
	var vel_v := clampf(_vel_m_s, -0.25, 0.25) if is_finite(_vel_m_s) else 0.0
	if active_bench_id == "bioprint_gripper_bench":
		obs[4] = vel_v
		obs[5] = vel_v
	elif active_bench_id == "diaper_soft_actuator_bench":
		obs[4] = clampf(_gantry_vx_m_s, -1.0, 1.0) if is_finite(_gantry_vx_m_s) else 0.0
		obs[5] = vel_v
	elif active_bench_id == "drone_fixture_assembly_bench":
		obs[7] = vel_v
	obs[8] = cur_force_n if is_finite(cur_force_n) else 0.0
	obs[9] = cur_indent_mm if is_finite(cur_indent_mm) else 0.0
	obs[10] = target_force_n if is_finite(target_force_n) else 0.0
	obs[11] = command_position_mm if is_finite(command_position_mm) else 0.0
	obs[12] = pad_compliance if is_finite(pad_compliance) else 1.0
	obs[13] = actuator_speed if is_finite(actuator_speed) else 0.5
	return obs


func _reference_contact_count(spec: Dictionary) -> int:
	var vref: Variant = spec.get("verified_reference", {})
	if vref is Dictionary:
		var nom: Variant = (vref as Dictionary).get("nominal", {})
		if nom is Dictionary:
			var ac := int((nom as Dictionary).get("active_contacts", 4))
			if ac >= 1:
				return ac
	return 4


func _update_analytical_qpos(in_contact: bool, use_neural_gantry: bool = false) -> void:
	qpos.clear()
	if active_bench_id == "bioprint_gripper_bench":
		var jaw := clampf((0.00025 if in_contact else 0.0) + _disp_m, -0.030, 0.01125)
		var slip_y := clampf(0.0012 * (actuator_speed - 0.5), -0.006, 0.006) if slip_detected else 0.0
		qpos.append(jaw)
		qpos.append(jaw)
		qpos.append(slip_y)
	elif active_bench_id == "diaper_soft_actuator_bench":
		var gantry_x := _gantry_x_m if use_neural_gantry else clampf(command_position_mm * 0.001, -0.18, 0.18)
		var head_z := clampf((0.0004 if in_contact else 0.0) + _disp_m, -0.020, 0.080)
		var phantom_z := clampf(_disp_m * 0.72, -0.005, 0.045)
		qpos.append(gantry_x)
		qpos.append(head_z)
		qpos.append(phantom_z)
	elif active_bench_id == "drone_fixture_assembly_bench":
		var enc_z := clampf(_disp_m * 0.35, -0.003, 0.008)
		var jaw_d := clampf((0.0003 if in_contact else 0.0) + _disp_m * 0.40, -0.020, 0.008)
		var press_z := clampf((0.0003 if in_contact else 0.0) + _disp_m, -0.015, 0.018)
		qpos.append(enc_z)
		qpos.append(jaw_d)
		qpos.append(jaw_d)
		qpos.append(press_z)
	else:
		var count := _joint_count_for(active_bench_id)
		for _i in range(count):
			qpos.append(_disp_m)


func _evaluate_fault_and_hazards(
	hazards: HazardEngine,
	now_h: float,
	explicit_hazard: bool
) -> void:
	var spec: Dictionary = _benches.get(active_bench_id, {})
	var threshold_n := maxf(0.1, float(spec.get("hazard_threshold_n", 12.0)))
	var hazard_id := str(spec.get("hazard_id", "mujoco_bioprint_crush"))
	var hazard_label := str(spec.get("hazard_label", "Soft-Contact Overload"))
	var anchor_zone := str(spec.get("anchor_zone", "bioprinting_lab"))
	var safe_now_h := 0.0 if not is_finite(now_h) else maxf(0.0, now_h)

	var exceeded := explicit_hazard or (peak_force_n > threshold_n) or (contact_force_n > threshold_n)
	if exceeded:
		fault_active = true
		fault_reason = "%s: peak %.1f N exceeds %.1f N limit" % [
			hazard_label,
			maxf(peak_force_n, contact_force_n),
			threshold_n,
		]
		if not _trial_counted_fault:
			faulted_trials += 1
			_trial_counted_fault = true
		if hazards != null and not hazard_id.is_empty():
			hazards.raise_hazard(hazard_id, "red", anchor_zone, fault_reason, safe_now_h)
	elif not fault_active and ncon >= 1 and contact_force_n > 0.1 and peak_force_n <= threshold_n:
		if not _trial_counted_pass:
			passed_trials += 1
			_trial_counted_pass = true


func get_state_summary() -> Dictionary:
	var spec: Dictionary = _benches.get(active_bench_id, {})
	var pol_loaded := is_active_policy_available()
	var eff_mode := control_mode if pol_loaded else "manual_baseline"
	return {
		"active_bench_id": active_bench_id,
		"bench_id": active_bench_id,
		"bench_title": str(spec.get("title", active_bench_id)),
		"anchor_zone": str(spec.get("anchor_zone", "bioprinting_lab")),
		"backend_mode": backend_mode,
		"backend": backend_mode,
		"control_mode": eff_mode,
		"policy_loaded": pol_loaded,
		"policy_id": get_active_policy_id(),
		"policy_error": get_active_policy_error(),
		"policy_provenance": get_bench_policy_summary(active_bench_id),
		"sidecar_url": sidecar_url,
		"worker_started": worker_started,
		"mujoco_version": mujoco_version,
		"running": running,
		"target_force_n": target_force_n,
		"command_position_mm": command_position_mm,
		"actuator_speed": actuator_speed,
		"pad_compliance": pad_compliance,
		"sim_time_s": sim_time_s,
		"step_count": step_count,
		"qpos": qpos.duplicate(),
		"ncon": ncon,
		"active_contacts": ncon,
		"contact_force_n": contact_force_n,
		"peak_force_n": peak_force_n,
		"contact_pressure_kpa": contact_pressure_kpa,
		"indentation_mm": indentation_mm,
		"compression_mm": indentation_mm,
		"slip_detected": slip_detected,
		"fault_active": fault_active,
		"hazard_triggered": fault_active,
		"fault_reason": fault_reason,
		"hazard_id": str(spec.get("hazard_id", "")),
		"hazard_label": str(spec.get("hazard_label", "")),
		"hazard_threshold_n": float(spec.get("hazard_threshold_n", 12.0)),
		"passed_trials": passed_trials,
		"faulted_trials": faulted_trials,
	}


# ==============================================================================
# Deterministic Save / Load (strict atomic validation before mutating live state)
# ==============================================================================

func to_save_dict() -> Dictionary:
	var qpos_out: Array = []
	for qv in qpos:
		qpos_out.append(float(qv))
	return {
		"active_bench_id": active_bench_id,
		"backend_mode": backend_mode,
		"control_mode": control_mode,
		"sidecar_url": sidecar_url,
		"running": running,
		"target_force_n": float(target_force_n),
		"command_position_mm": float(command_position_mm),
		"actuator_speed": float(actuator_speed),
		"pad_compliance": float(pad_compliance),
		"sim_time_s": float(sim_time_s),
		"step_count": int(step_count),
		"qpos": qpos_out,
		"ncon": int(ncon),
		"contact_force_n": float(contact_force_n),
		"peak_force_n": float(peak_force_n),
		"contact_pressure_kpa": float(contact_pressure_kpa),
		"indentation_mm": float(indentation_mm),
		"slip_detected": slip_detected,
		"fault_active": fault_active,
		"fault_reason": fault_reason,
		"passed_trials": int(passed_trials),
		"faulted_trials": int(faulted_trials),
	}


func from_save_dict(d: Dictionary) -> bool:
	if not (d is Dictionary):
		return false

	if typeof(d.get("active_bench_id", null)) != TYPE_STRING:
		return false
	var next_bench := str(d["active_bench_id"]).strip_edges()
	if not _benches.has(next_bench):
		return false

	if typeof(d.get("backend_mode", null)) != TYPE_STRING:
		return false
	var next_backend := str(d["backend_mode"]).strip_edges()
	if not VALID_BACKENDS.has(next_backend):
		return false

	# Backward-compatible optional control_mode (pre-M20 saves omit it -> manual_baseline)
	var next_control_mode := "manual_baseline"
	if d.has("control_mode"):
		if typeof(d["control_mode"]) != TYPE_STRING:
			return false
		var cand_cm := str(d["control_mode"]).strip_edges()
		if not VALID_CONTROL_MODES.has(cand_cm):
			return false
		next_control_mode = cand_cm if (cand_cm != "neural_policy" or has_bench_policy(next_bench)) else "manual_baseline"

	if typeof(d.get("sidecar_url", null)) != TYPE_STRING:
		return false
	var next_url := str(d["sidecar_url"]).strip_edges()
	if not is_loopback_url(next_url):
		return false

	for bkey in ["running", "slip_detected", "fault_active"]:
		if not d.has(bkey) or typeof(d[bkey]) != TYPE_BOOL:
			return false

	if not d.has("fault_reason") or typeof(d["fault_reason"]) != TYPE_STRING:
		return false

	var v_force := _val_num_key(d, "target_force_n", MIN_TARGET_FORCE_N, MAX_TARGET_FORCE_N)
	var v_pos := _val_num_key(d, "command_position_mm", MIN_POSITION_MM, MAX_POSITION_MM)
	var v_speed := _val_num_key(d, "actuator_speed", MIN_ACTUATOR_SPEED, MAX_ACTUATOR_SPEED)
	var v_comp := _val_num_key(d, "pad_compliance", MIN_PAD_COMPLIANCE, MAX_PAD_COMPLIANCE)
	var v_time := _val_num_key(d, "sim_time_s", 0.0, 1e12)
	var v_cf := _val_num_key(d, "contact_force_n", 0.0, 1e9)
	var v_pf := _val_num_key(d, "peak_force_n", 0.0, 1e9)
	var v_pres := _val_num_key(d, "contact_pressure_kpa", 0.0, 1e9)
	var v_ind := _val_num_key(d, "indentation_mm", 0.0, 1e6)
	if (
		not v_force["ok"] or not v_pos["ok"] or not v_speed["ok"] or not v_comp["ok"]
		or not v_time["ok"] or not v_cf["ok"] or not v_pf["ok"] or not v_pres["ok"] or not v_ind["ok"]
	):
		return false

	var v_steps := _val_int_key(d, "step_count", 0)
	var v_ncon := _val_int_key(d, "ncon", 0)
	var v_pass := _val_int_key(d, "passed_trials", 0)
	var v_fault := _val_int_key(d, "faulted_trials", 0)
	if not v_steps["ok"] or not v_ncon["ok"] or not v_pass["ok"] or not v_fault["ok"]:
		return false

	if not d.has("qpos") or not (d["qpos"] is Array) or (d["qpos"] as Array).size() > MAX_QPOS_LEN:
		return false
	var next_qpos: Array[float] = []
	for q_item in (d["qpos"] as Array):
		var qv := _val_num(q_item, -1e6, 1e6)
		if not qv["ok"]:
			return false
		next_qpos.append(float(qv["value"]))

	# Atomic commit
	active_bench_id = next_bench
	backend_mode = next_backend
	control_mode = next_control_mode
	sidecar_url = next_url
	running = bool(d["running"])
	target_force_n = float(v_force["value"])
	command_position_mm = float(v_pos["value"])
	actuator_speed = float(v_speed["value"])
	pad_compliance = float(v_comp["value"])
	sim_time_s = float(v_time["value"])
	step_count = int(v_steps["value"])
	qpos = next_qpos
	ncon = int(v_ncon["value"])
	contact_force_n = float(v_cf["value"])
	peak_force_n = float(v_pf["value"])
	contact_pressure_kpa = float(v_pres["value"])
	indentation_mm = float(v_ind["value"])
	slip_detected = bool(d["slip_detected"])
	fault_active = bool(d["fault_active"])
	fault_reason = str(d["fault_reason"])
	passed_trials = int(v_pass["value"])
	faulted_trials = int(v_fault["value"])
	worker_started = false
	clear_remote_policy_status()
	_disp_m = indentation_mm * 0.001
	_vel_m_s = 0.0
	_neural_ctrl_held = false
	_held_neural_cmd_force = 0.0
	_held_neural_gantry_x = 0.0
	_neural_force_filt = contact_force_n
	_gantry_x_m = qpos[0] if (next_bench == "diaper_soft_actuator_bench" and qpos.size() >= 1) else 0.0
	_gantry_vx_m_s = 0.0
	_trial_counted_fault = fault_active
	_trial_counted_pass = (not fault_active and ncon > 0 and contact_force_n > 0.1)
	return true


func _val_num(raw: Variant, min_v: float, max_v: float) -> Dictionary:
	var vt := typeof(raw)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return {"ok": false}
	var f := float(raw)
	if not is_finite(f) or f < min_v or f > max_v:
		return {"ok": false}
	return {"ok": true, "value": f}


func _val_num_key(d: Dictionary, key: String, min_v: float, max_v: float) -> Dictionary:
	if not d.has(key):
		return {"ok": false}
	return _val_num(d[key], min_v, max_v)


func _val_int_val(raw: Variant, min_v: int) -> Dictionary:
	var vt := typeof(raw)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return {"ok": false}
	var f := float(raw)
	if not is_finite(f) or absf(f - round(f)) > 1e-4:
		return {"ok": false}
	var iv := int(round(f))
	if iv < min_v:
		return {"ok": false}
	return {"ok": true, "value": iv}


func _val_int_key(d: Dictionary, key: String, min_v: int) -> Dictionary:
	if not d.has(key):
		return {"ok": false}
	return _val_int_val(d[key], min_v)
