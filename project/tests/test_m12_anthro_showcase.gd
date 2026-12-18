extends RefCounted

const SHOWCASE_CLIPS_PATH := "res://data/anthro/showcase-clips.json"
const SHOWCASE_PIN_PATH := "res://data/anthro/showcase-clips-pin.json"
const MODEL_PIN_PATH := "res://data/anthro/anthro-model-pin.json"
const PROCEDURAL_CLIPS_PATH := "res://data/anthro/motion-clips.json"

const MAX_BUNDLE_BYTES := 256000


func run(t: TestHarness) -> void:
	var forbidden_ws := "/" + "workspace/"
	var forbidden_home := "/" + "home/" + "vscode/"
	var forbidden_users := "/" + "Users/"

	# 1. Verify additive pin + bundle exist, stay within 256,000 B, zero host paths, SHA-256 matches
	t.assert_true(FileAccess.file_exists(SHOWCASE_PIN_PATH), "showcase-clips-pin.json must exist")
	t.assert_true(FileAccess.file_exists(SHOWCASE_CLIPS_PATH), "showcase-clips.json must exist")
	if not FileAccess.file_exists(SHOWCASE_PIN_PATH) or not FileAccess.file_exists(SHOWCASE_CLIPS_PATH):
		return

	var pin_raw := FileAccess.get_file_as_bytes(SHOWCASE_PIN_PATH)
	var pin_text := pin_raw.get_string_from_ascii()
	t.assert_true(
		not pin_text.contains(forbidden_ws)
		and not pin_text.contains(forbidden_home)
		and not pin_text.contains(forbidden_users),
		"zero host path leaks in showcase-clips-pin.json"
	)

	var pin_parsed: Variant = JSON.parse_string(pin_text)
	t.assert_true(pin_parsed is Dictionary, "showcase-clips-pin.json parses as Dictionary")
	if not (pin_parsed is Dictionary):
		return
	var pin: Dictionary = pin_parsed as Dictionary
	t.assert_eq(str(pin.get("schema", "")), "living-settlement-sim/anthro-showcase-pin/1", "showcase pin schema matches")
	t.assert_eq(str(pin.get("source_repo", "")), "humanoid-robotics", "showcase pin source_repo matches")
	t.assert_true(bool(pin.get("simulation_only", false)), "showcase pin simulation_only must be true")
	t.assert_false(bool(pin.get("physical_operation_authorized", true)), "showcase pin physical_operation_authorized must be false")
	t.assert_false(bool(pin.get("wood_used", true)), "showcase pin wood_used must be false")
	t.assert_false(bool(pin.get("bioprinted_skin_used", true)), "showcase pin bioprinted_skin_used must be false")

	var bundle_raw := FileAccess.get_file_as_bytes(SHOWCASE_CLIPS_PATH)
	t.assert_gt(float(bundle_raw.size()), 0.0, "showcase-clips.json non-empty")
	t.assert_true(bundle_raw.size() <= MAX_BUNDLE_BYTES, "showcase-clips.json <= 256,000 B budget")
	var bundle_text := bundle_raw.get_string_from_ascii()
	t.assert_true(
		not bundle_text.contains(forbidden_ws)
		and not bundle_text.contains(forbidden_home)
		and not bundle_text.contains(forbidden_users),
		"zero host path leaks in showcase-clips.json"
	)

	var files_map: Dictionary = pin.get("files", {}) as Dictionary
	var meta: Dictionary = files_map.get("project/data/anthro/showcase-clips.json", {}) as Dictionary
	t.assert_eq(bundle_raw.size(), int(meta.get("bytes", -1)), "showcase-clips.json byte length matches pin")
	t.assert_eq(_sha256_bytes(bundle_raw), str(meta.get("sha256", "")), "showcase-clips.json SHA-256 matches pin")

	# 2. Verify existing anthro-model-pin.json (6 files) and procedural motion-clips.json remain untouched
	var mpin_parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MODEL_PIN_PATH))
	t.assert_true(mpin_parsed is Dictionary, "anthro-model-pin.json still valid")
	if mpin_parsed is Dictionary:
		var mfiles: Dictionary = (mpin_parsed as Dictionary).get("files", {}) as Dictionary
		t.assert_eq(mfiles.size(), 6, "anthro-model-pin.json still pins exactly 6 files")
	var proc_parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PROCEDURAL_CLIPS_PATH))
	t.assert_true(proc_parsed is Dictionary, "procedural motion-clips.json still valid")
	if proc_parsed is Dictionary:
		t.assert_eq(
			str((proc_parsed as Dictionary).get("schema", "")),
			"living-settlement-sim/anthro-motion-clips/1",
			"procedural motion-clips.json schema untouched"
		)

	# 3. Load and decode every clip in AnthroShowcasePlayer
	var player := AnthroShowcasePlayer.new()
	var load_res := player.load_from_file(SHOWCASE_CLIPS_PATH)
	t.assert_true(bool(load_res.get("ok", false)), "AnthroShowcasePlayer loads vendored showcase-clips.json")
	var clip_list := player.get_clip_list()
	t.assert_true(clip_list.size() >= 13, "showcase bundle has at least 13 clips (including tennis_rally_gru)")
	t.assert_eq(clip_list.size(), int(pin.get("clip_count", -1)), "clip_count matches pin")

	var prop_clip_id := ""
	var zero_prop_clip_id := ""
	for cmeta in clip_list:
		var cid := str(cmeta.get("clip_id", ""))
		var dec := player.decode_clip(cid)
		t.assert_true(bool(dec.get("ok", false)), "decoded clip cleanly: " + cid)
		var sample0 := player.sample_frame(cid, 0.0)
		var sample_mid := player.sample_frame(cid, 0.5 * float(cmeta.get("duration_s", 1.0)))
		t.assert_true(bool(sample0.get("ok", false)), "sampled t=0 for " + cid)
		t.assert_true(bool(sample_mid.get("ok", false)), "sampled t=mid for " + cid)
		var qmid: PackedFloat64Array = sample_mid.get("qpos", PackedFloat64Array()) as PackedFloat64Array
		t.assert_eq(qmid.size(), 129, "decoded qpos has 129 DOFs for " + cid)
		var all_fin := true
		for v in qmid:
			if not is_finite(v):
				all_fin = false
				break
		t.assert_true(all_fin, "all 129 qpos values finite for " + cid)
		var pq_norm := sqrt(qmid[3] * qmid[3] + qmid[4] * qmid[4] + qmid[5] * qmid[5] + qmid[6] * qmid[6])
		t.assert_true(pq_norm >= 0.99 and pq_norm <= 1.01, "interpolated pelvis quat unit-norm for " + cid)
		var pnames: Array = cmeta.get("prop_names", []) as Array
		if prop_clip_id.is_empty() and pnames.size() > 0:
			prop_clip_id = cid
		if zero_prop_clip_id.is_empty() and pnames.is_empty():
			zero_prop_clip_id = cid

	t.assert_true(not prop_clip_id.is_empty(), "found at least one multi-prop showcase clip")
	t.assert_true(not zero_prop_clip_id.is_empty(), "found at least one zero-prop locomotion showcase clip")

	# 4. Fail-closed safety gate test: reject simulation_only=false payload
	var bad_player := AnthroShowcasePlayer.new()
	var bad_res := bad_player.load_from_json_string(
		"{\"schema\":\"humanoid-robotics/anthro-showcase-clips/1\",\"simulation_only\":false,\"qpos_dim\":129,\"clips\":[]}"
	)
	t.assert_false(bool(bad_res.get("ok", true)), "AnthroShowcasePlayer rejects simulation_only=false")

	# 5. Live headless AnthroRig replay + prop proxy spawn/update/clear verification
	var rig := AnthroRig.new()
	rig.setup("low", "all")
	var prop_meta := player.get_clip_meta(prop_clip_id)
	var prop_names: Array = prop_meta.get("prop_names", []) as Array
	var apply_res := player.apply_to_rig(rig, prop_clip_id, 0.5 * float(prop_meta.get("duration_s", 1.0)), 0.033)
	t.assert_true(bool(apply_res.get("ok", false)), "applied multi-prop showcase clip to AnthroRig")
	var axis_root := rig.get_node_or_null("AnthroAxisRoot")
	var props_root := axis_root.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME) if axis_root != null else rig.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME)
	t.assert_true(props_root != null, "ShowcasePropsRoot spawned on AnthroRig")
	if props_root != null:
		t.assert_eq(props_root.get_child_count(), prop_names.size(), "ShowcasePropsRoot has exact prop proxy count")

	# Switching to a zero-prop clip removes ShowcasePropsRoot cleanly
	var apply_zero := player.apply_to_rig(rig, zero_prop_clip_id, 0.25, 0.033)
	t.assert_true(bool(apply_zero.get("ok", false)), "applied zero-prop showcase clip to AnthroRig")
	var props_after_zero := axis_root.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME) if axis_root != null else rig.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME)
	t.assert_true(props_after_zero == null, "ShowcasePropsRoot cleared on zero-prop clip")
	player.clear_props(rig)
	rig.free()

	# 6. AnthroBridge showcase lifecycle (select -> play -> step -> seek -> pause -> stop -> close)
	var bridge := AnthroBridge.new()
	bridge.ensure_data_loaded()
	t.assert_true(bridge.showcase_loaded, "AnthroBridge loaded bundled showcase clips")
	bridge.open_motor_lab("atlas-01")
	var play_res := bridge.play_showcase_clip(prop_clip_id, true)
	t.assert_true(bool(play_res.get("ok", false)), "AnthroBridge.play_showcase_clip succeeded")
	t.assert_eq(bridge.anthro_mode, "showcase_clip_replay", "anthro_mode switched to showcase_clip_replay")
	bridge.step_showcase_playback(0.10)
	t.assert_gt(bridge.showcase_time_s, 0.05, "step_showcase_playback advanced time")
	var seek_res := bridge.seek_showcase_clip(0.5)
	t.assert_true(bool(seek_res.get("ok", false)), "seek_showcase_clip succeeded")
	t.assert_true(absf(bridge.showcase_time_s - 0.5) < 0.01, "seek_showcase_clip moved time to 0.5s")
	bridge.pause_showcase_clip()
	t.assert_false(bridge.showcase_playing, "pause_showcase_clip paused playback")
	bridge.stop_showcase_clip(true)
	t.assert_false(bridge.showcase_active, "stop_showcase_clip deactivated showcase mode")
	bridge.close_motor_lab()
	bridge.free()


func _sha256_bytes(raw: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(raw)
	return ctx.finish().hex_encode().to_lower()
