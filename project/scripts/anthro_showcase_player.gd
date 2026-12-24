class_name AnthroShowcasePlayer
extends RefCounted

## Decodes and replays vendored floating-base Anthro-01 showcase motion clips
## (`humanoid-robotics/anthro-showcase-clips/1`) on an `AnthroRig` instance,
## including synchronized lightweight 7D prop proxies under `ShowcasePropsRoot`.
##
## Strictly simulation-only (`simulation_only: true`,
## `physical_operation_authorized: false`, `wood_used: false`,
## `bioprinted_skin_used: false`).

const SHOWCASE_CLIPS_PATH := "res://data/anthro/showcase-clips.json"
const SHOWCASE_PIN_PATH := "res://data/anthro/showcase-clips-pin.json"
const SHOWCASE_SCHEMA := "humanoid-robotics/anthro-showcase-clips/1"
const ANTHRO_NQ := 129
const PROPS_ROOT_NAME := "ShowcasePropsRoot"

var loaded: bool = false
var bundle_schema: String = ""
var simulation_only: bool = false
var last_error: String = ""

var _clips_ordered: Array[Dictionary] = []
var _clip_meta_by_id: Dictionary = {}
var _clip_raw_by_id: Dictionary = {}
var _decoded_cache: Dictionary = {}


static func decode_i16_b64(b64: String, expected_count: int, scale: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if expected_count <= 0 or not is_finite(scale) or scale <= 0.0:
		return out
	var raw: PackedByteArray = Marshalls.base64_to_raw(b64)
	if raw.size() != expected_count * 2:
		return out
	out.resize(expected_count)
	for i in range(expected_count):
		out[i] = float(raw.decode_s16(i * 2)) * scale
	return out


func load_from_file(path: String = SHOWCASE_CLIPS_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		last_error = "Showcase clips file not found: %s" % path
		loaded = false
		return {"ok": false, "reason": "file_not_found", "error": last_error}
	var raw_text := FileAccess.get_file_as_string(path)
	return load_from_json_string(raw_text)


func load_from_json_string(raw_text: String) -> Dictionary:
	loaded = false
	bundle_schema = ""
	simulation_only = false
	last_error = ""
	_clips_ordered.clear()
	_clip_meta_by_id.clear()
	_clip_raw_by_id.clear()
	_decoded_cache.clear()

	if raw_text.is_empty():
		last_error = "Showcase clips JSON is empty"
		return {"ok": false, "reason": "empty_json", "error": last_error}

	var parsed: Variant = JSON.parse_string(raw_text)
	if not (parsed is Dictionary):
		last_error = "Showcase clips JSON failed to parse as object"
		return {"ok": false, "reason": "invalid_json", "error": last_error}

	var bundle: Dictionary = parsed as Dictionary
	var schema_str := str(bundle.get("schema", ""))
	if schema_str != SHOWCASE_SCHEMA:
		last_error = "Unexpected showcase schema: %s" % schema_str
		return {"ok": false, "reason": "invalid_schema", "error": last_error}
	if not bool(bundle.get("simulation_only", false)):
		last_error = "Showcase bundle rejected: simulation_only must be true"
		return {"ok": false, "reason": "safety_flag_rejected", "error": last_error}
	for false_flag in [
		"physical_operation_authorized",
		"manufacturing_release",
		"protective_functions_qualified",
		"wood_used",
		"bioprinted_skin_used",
	]:
		if bundle.has(false_flag) and bool(bundle.get(false_flag, true)):
			last_error = "Showcase bundle rejected: %s must be false" % false_flag
			return {"ok": false, "reason": "safety_flag_rejected", "error": last_error}
	if int(bundle.get("qpos_dim", -1)) != ANTHRO_NQ:
		last_error = "Showcase bundle qpos_dim must equal %d" % ANTHRO_NQ
		return {"ok": false, "reason": "invalid_qpos_dim", "error": last_error}

	var clips_var: Variant = bundle.get("clips", null)
	if not (clips_var is Array) or (clips_var as Array).is_empty():
		last_error = "Showcase bundle has no clips"
		return {"ok": false, "reason": "empty_clips", "error": last_error}

	for item_var in (clips_var as Array):
		if not (item_var is Dictionary):
			continue
		var clip: Dictionary = item_var as Dictionary
		var cid := str(clip.get("clip_id", "")).strip_edges()
		if cid.is_empty() or _clip_raw_by_id.has(cid):
			continue
		if bool(clip.get("pelvis_weld_stand", true)):
			continue
		var n_frames := int(clip.get("num_frames", 0))
		var dur_s := float(clip.get("duration_s", 0.0))
		if n_frames < 2 or not is_finite(dur_s) or dur_s <= 0.0:
			continue

		var prop_names: Array[String] = []
		var pnames_raw: Variant = clip.get("prop_names", [])
		if pnames_raw is Array:
			for pn in (pnames_raw as Array):
				prop_names.append(str(pn))

		var meta := {
			"clip_id": cid,
			"title": str(clip.get("title", cid)),
			"milestone": str(clip.get("milestone", "")),
			"task_family": str(clip.get("task_family", "")),
			"venue_tag": str(clip.get("venue_tag", "")),
			"controller_type": str(clip.get("controller_type", "")),
			"policy_relpath": str(clip.get("policy_relpath", "")) if clip.get("policy_relpath", null) != null else "",
			"covering": str(clip.get("covering", "none")),
			"gravity_g": float(clip.get("gravity_g", 1.0)),
			"num_frames": n_frames,
			"duration_s": dur_s,
			"fps": float(clip.get("fps", float(n_frames - 1) / maxf(0.001, dur_s))),
			"prop_names": prop_names,
			"simulation_only": true,
			"metrics": (clip.get("metrics", {}) as Dictionary).duplicate(true) if clip.get("metrics", null) is Dictionary else {},
		}
		_clips_ordered.append(meta)
		_clip_meta_by_id[cid] = meta
		_clip_raw_by_id[cid] = clip

	if _clips_ordered.is_empty():
		last_error = "No valid floating-base clips found in showcase bundle"
		return {"ok": false, "reason": "no_valid_clips", "error": last_error}

	loaded = true
	bundle_schema = schema_str
	simulation_only = true
	return {
		"ok": true,
		"schema": bundle_schema,
		"clip_count": _clips_ordered.size(),
		"simulation_only": true,
	}


func get_clip_list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for meta in _clips_ordered:
		out.append(meta.duplicate(true))
	return out


func has_clip(clip_id: String) -> bool:
	return _clip_raw_by_id.has(clip_id)


func get_clip_meta(clip_id: String) -> Dictionary:
	if _clip_meta_by_id.has(clip_id):
		return (_clip_meta_by_id[clip_id] as Dictionary).duplicate(true)
	return {}


func decode_clip(clip_id: String) -> Dictionary:
	if _decoded_cache.has(clip_id):
		return _decoded_cache[clip_id] as Dictionary
	if not _clip_raw_by_id.has(clip_id):
		return {"ok": false, "reason": "unknown_clip", "error": "Unknown clip_id: %s" % clip_id}

	var clip: Dictionary = _clip_raw_by_id[clip_id] as Dictionary
	var meta: Dictionary = _clip_meta_by_id[clip_id] as Dictionary
	var n_frames: int = int(meta["num_frames"])
	var qscale: float = float(clip.get("qpos_scale", 0.0))
	var flat_q := decode_i16_b64(str(clip.get("qpos_i16_b64", "")), n_frames * ANTHRO_NQ, qscale)
	if flat_q.size() != n_frames * ANTHRO_NQ:
		return {"ok": false, "reason": "qpos_decode_failed", "error": "Failed to decode qpos_i16_b64"}

	var qpos_frames: Array[PackedFloat64Array] = []
	qpos_frames.resize(n_frames)
	for f in range(n_frames):
		var qf := PackedFloat64Array()
		qf.resize(ANTHRO_NQ)
		var base_idx := f * ANTHRO_NQ
		for j in range(ANTHRO_NQ):
			qf[j] = flat_q[base_idx + j]
		qpos_frames[f] = qf

	var prop_names: Array[String] = meta["prop_names"] as Array[String]
	var n_props := prop_names.size()
	var prop_frames: Dictionary = {}
	for pn in prop_names:
		prop_frames[pn] = []

	if n_props > 0:
		var pscale: float = float(clip.get("prop_pos_scale", 0.0))
		var qtscale: float = float(clip.get("prop_quat_scale", 0.0))
		var flat_pos := decode_i16_b64(str(clip.get("prop_pos_i16_b64", "")), n_frames * n_props * 3, pscale)
		var flat_quat := decode_i16_b64(str(clip.get("prop_quat_i16_b64", "")), n_frames * n_props * 4, qtscale)
		if flat_pos.size() != n_frames * n_props * 3 or flat_quat.size() != n_frames * n_props * 4:
			return {"ok": false, "reason": "prop_decode_failed", "error": "Failed to decode prop poses"}
		for f in range(n_frames):
			for p_idx in range(n_props):
				var p0 := (f * n_props + p_idx) * 3
				var q0 := (f * n_props + p_idx) * 4
				var pos_mj := Vector3(flat_pos[p0], flat_pos[p0 + 1], flat_pos[p0 + 2])
				var qw := flat_quat[q0]
				var qx := flat_quat[q0 + 1]
				var qy := flat_quat[q0 + 2]
				var qz := flat_quat[q0 + 3]
				var q_mj := Quaternion(qx, qy, qz, qw)
				if q_mj.length_squared() > 1e-12:
					q_mj = q_mj.normalized()
				else:
					q_mj = Quaternion.IDENTITY
				var seq: Array = prop_frames[prop_names[p_idx]] as Array
				seq.append({
					"pos": AnthroRig.mujoco_pos_to_glb(pos_mj),
					"quat": AnthroRig.mujoco_quat_to_glb(q_mj),
				})

	var decoded := {
		"ok": true,
		"clip_id": clip_id,
		"num_frames": n_frames,
		"duration_s": float(meta["duration_s"]),
		"qpos_frames": qpos_frames,
		"prop_names": prop_names,
		"prop_frames": prop_frames,
	}
	_decoded_cache[clip_id] = decoded
	return decoded


func sample_frame(clip_id: String, time_s: float) -> Dictionary:
	var dec := decode_clip(clip_id)
	if not bool(dec.get("ok", false)):
		return dec

	var n_frames: int = int(dec["num_frames"])
	var dur_s: float = float(dec["duration_s"])
	var t_clamped := clampf(time_s, 0.0, dur_s) if is_finite(time_s) else 0.0
	var norm := clampf(t_clamped / maxf(1e-6, dur_s), 0.0, 1.0)
	var f_pos := norm * float(n_frames - 1)
	var i0 := clampi(int(floor(f_pos)), 0, n_frames - 1)
	var i1 := clampi(i0 + 1, 0, n_frames - 1)
	var alpha := clampf(f_pos - float(i0), 0.0, 1.0)

	var qframes: Array = dec["qpos_frames"] as Array
	var q0: PackedFloat64Array = qframes[i0] as PackedFloat64Array
	var q1: PackedFloat64Array = qframes[i1] as PackedFloat64Array
	var q_out := PackedFloat64Array()
	q_out.resize(ANTHRO_NQ)

	for j in range(ANTHRO_NQ):
		q_out[j] = q0[j] + (q1[j] - q0[j]) * alpha

	# SLERP pelvis freejoint quaternion qpos[3..6] stored in MuJoCo [w, x, y, z] order
	var pq0 := Quaternion(q0[4], q0[5], q0[6], q0[3])
	var pq1 := Quaternion(q1[4], q1[5], q1[6], q1[3])
	if pq0.length_squared() > 1e-12:
		pq0 = pq0.normalized()
	else:
		pq0 = Quaternion.IDENTITY
	if pq1.length_squared() > 1e-12:
		pq1 = pq1.normalized()
	else:
		pq1 = Quaternion.IDENTITY
	if pq0.dot(pq1) < 0.0:
		pq1 = -pq1
	var pqi := pq0.slerp(pq1, alpha).normalized()
	q_out[3] = pqi.w
	q_out[4] = pqi.x
	q_out[5] = pqi.y
	q_out[6] = pqi.z

	var props_out: Dictionary = {}
	var prop_names: Array = dec["prop_names"] as Array
	var prop_frames: Dictionary = dec["prop_frames"] as Dictionary
	for pn_var in prop_names:
		var pn := str(pn_var)
		var seq: Array = prop_frames[pn] as Array
		var s0: Dictionary = seq[i0] as Dictionary
		var s1: Dictionary = seq[i1] as Dictionary
		var p_a: Vector3 = s0["pos"] as Vector3
		var p_b: Vector3 = s1["pos"] as Vector3
		var r_a: Quaternion = s0["quat"] as Quaternion
		var r_b: Quaternion = s1["quat"] as Quaternion
		if r_a.dot(r_b) < 0.0:
			r_b = -r_b
		props_out[pn] = {
			"pos": p_a.lerp(p_b, alpha),
			"quat": r_a.slerp(r_b, alpha).normalized(),
		}

	return {
		"ok": true,
		"clip_id": clip_id,
		"time_s": t_clamped,
		"duration_s": dur_s,
		"progress": norm,
		"frame_index": i0,
		"qpos": q_out,
		"props": props_out,
	}


func apply_to_rig(
	rig: AnthroRig,
	clip_id: String,
	time_s: float,
	dt_for_activation: float = 0.0
) -> Dictionary:
	if rig == null or not is_instance_valid(rig):
		return {"ok": false, "reason": "invalid_rig", "error": "AnthroRig is null"}
	var sample := sample_frame(clip_id, time_s)
	if not bool(sample.get("ok", false)):
		return sample

	var qpos: PackedFloat64Array = sample["qpos"] as PackedFloat64Array
	rig.apply_qpos(qpos, true, dt_for_activation, false)
	_sync_prop_proxies(rig, sample["props"] as Dictionary)
	return sample


func clear_props(rig: AnthroRig) -> void:
	if rig == null or not is_instance_valid(rig):
		return
	var host := _get_props_host(rig)
	if host == null:
		return
	var existing := host.get_node_or_null(PROPS_ROOT_NAME)
	if existing != null:
		host.remove_child(existing)
		existing.queue_free()


func _get_props_host(rig: AnthroRig) -> Node3D:
	var axis_root := rig.get_node_or_null("AnthroAxisRoot") as Node3D
	if axis_root != null:
		return axis_root
	return rig


func _sync_prop_proxies(rig: AnthroRig, props_map: Dictionary) -> void:
	var host := _get_props_host(rig)
	if host == null:
		return
	if props_map.is_empty():
		clear_props(rig)
		return

	var root := host.get_node_or_null(PROPS_ROOT_NAME) as Node3D
	if root == null:
		root = Node3D.new()
		root.name = PROPS_ROOT_NAME
		host.add_child(root)

	# Remove stale prop nodes not present in current clip
	for child in root.get_children():
		if not props_map.has(child.name):
			root.remove_child(child)
			child.queue_free()

	for pn_var in props_map.keys():
		var pn := str(pn_var)
		var pose: Dictionary = props_map[pn_var] as Dictionary
		var p_node := root.get_node_or_null(pn) as MeshInstance3D
		if p_node == null:
			p_node = _create_prop_proxy_mesh(pn)
			root.add_child(p_node)
		var pos_v: Vector3 = pose["pos"] as Vector3
		var quat_v: Quaternion = pose["quat"] as Quaternion
		p_node.transform = Transform3D(Basis(quat_v), pos_v)


static func _create_prop_proxy_mesh(prop_name: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = prop_name
	var low := prop_name.to_lower()
	var mat := StandardMaterial3D.new()
	mat.roughness = 0.55
	mat.metallic = 0.10

	if low.contains("soccer_ball"):
		var s := SphereMesh.new()
		s.radius = 0.11
		s.height = 0.22
		mi.mesh = s
		mat.albedo_color = Color(0.92, 0.94, 0.97, 1.0)
	elif low.contains("tennis_ball"):
		var s := SphereMesh.new()
		s.radius = 0.036
		s.height = 0.072
		mi.mesh = s
		mat.albedo_color = Color(0.84, 0.95, 0.20, 1.0)
	elif low.contains("racket"):
		var b := BoxMesh.new()
		b.size = Vector3(0.24, 0.025, 0.32)
		mi.mesh = b
		mat.albedo_color = Color(0.20, 0.68, 0.90, 1.0)
	elif low.contains("citrus") or low.contains("fruit"):
		var c := CylinderMesh.new()
		c.top_radius = 0.030
		c.bottom_radius = 0.030
		c.height = 0.13
		mi.mesh = c
		mat.albedo_color = Color(0.96, 0.56, 0.12, 1.0)
	elif low.contains("juicer_lever"):
		var b := BoxMesh.new()
		b.size = Vector3(0.030, 0.240, 0.030)
		mi.mesh = b
		mat.albedo_color = Color(0.74, 0.79, 0.85, 1.0)
		mat.metallic = 0.55
	elif low.contains("juicer_plunger"):
		var c := CylinderMesh.new()
		c.top_radius = 0.036
		c.bottom_radius = 0.036
		c.height = 0.100
		mi.mesh = c
		mat.albedo_color = Color(0.66, 0.72, 0.78, 1.0)
		mat.metallic = 0.45
	elif low.contains("juicer"):
		var b := BoxMesh.new()
		b.size = Vector3(0.14, 0.18, 0.14)
		mi.mesh = b
		mat.albedo_color = Color(0.68, 0.74, 0.80, 1.0)
		mat.metallic = 0.45
	elif low.contains("pancake"):
		var c := CylinderMesh.new()
		c.top_radius = 0.055
		c.bottom_radius = 0.055
		c.height = 0.016
		mi.mesh = c
		mat.albedo_color = Color(0.84, 0.60, 0.26, 1.0)
	elif low.contains("ladle") or low.contains("spatula"):
		var b := BoxMesh.new()
		b.size = Vector3(0.05, 0.03, 0.14)
		mi.mesh = b
		mat.albedo_color = Color(0.72, 0.76, 0.82, 1.0)
		mat.metallic = 0.5
	elif low.contains("board") or low.contains("wing"):
		var b := BoxMesh.new()
		b.size = Vector3(0.220, 0.014, 0.340)
		mi.mesh = b
		mat.albedo_color = Color(0.78, 0.81, 0.85, 1.0)
		mat.roughness = 0.65
	elif low.contains("cloth_"):
		var b := BoxMesh.new()
		b.size = Vector3(0.040, 0.010, 0.040)
		mi.mesh = b
		mat.albedo_color = Color(0.36, 0.62, 0.88, 1.0)
		mat.roughness = 0.85
	elif low.contains("garment") or low.contains("laundry"):
		var b := BoxMesh.new()
		b.size = Vector3(0.16, 0.016, 0.14)
		mi.mesh = b
		mat.albedo_color = Color(0.32, 0.56, 0.82, 1.0)
		mat.roughness = 0.85
	elif low.contains("panel") or low.contains("pin") or low.contains("assembly"):
		var b := BoxMesh.new()
		b.size = Vector3(0.14, 0.024, 0.12)
		mi.mesh = b
		mat.albedo_color = Color(0.92, 0.66, 0.18, 1.0)
	elif low.contains("sapling") or low.contains("plant"):
		var c := CylinderMesh.new()
		c.top_radius = 0.034
		c.bottom_radius = 0.030
		c.height = 0.18
		mi.mesh = c
		mat.albedo_color = Color(0.20, 0.74, 0.36, 1.0)
	else:
		var b := BoxMesh.new()
		b.size = Vector3(0.08, 0.08, 0.08)
		mi.mesh = b
		mat.albedo_color = Color(0.24, 0.76, 0.96, 1.0)

	mi.material_override = mat
	return mi
