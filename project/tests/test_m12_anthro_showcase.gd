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
	t.assert_eq(clip_list.size(), 17, "showcase bundle has exactly 17 clips (including M37 modular_plastic_assembly_mars_gru)")
	t.assert_eq(clip_list.size(), int(pin.get("clip_count", -1)), "clip_count matches pin")
	for req_id in [
		"bipedal_step_gru",
		"bipedal_step_mars_gru",
		"bipedal_step_moon_gru",
		"tennis_rally_gru",
		"laundry_handling_gru",
		"modular_plastic_assembly_gru",
		"modular_plastic_assembly_mars_gru",
		"pancake_cooking_gru",
		"fruit_juicing_gru",
		"sapling_planting_tamp",
		"sapling_planting_gru",
	]:
		t.assert_true(player.has_clip(req_id), "showcase bundle includes required clip: " + req_id)
	var mpa_mars_meta := player.get_clip_meta("modular_plastic_assembly_mars_gru")
	t.assert_eq(str(mpa_mars_meta.get("controller_type", "")), "neural_decoupled_gru", "modular_plastic_assembly_mars_gru uses neural_decoupled_gru")
	t.assert_eq(str(mpa_mars_meta.get("venue_tag", "")), "martian_fab_bay", "modular_plastic_assembly_mars_gru venue is martian_fab_bay")
	t.assert_near(float(mpa_mars_meta.get("gravity_g", 0.0)), 0.378, 1e-3, "modular_plastic_assembly_mars_gru runs at 0.378g Mars gravity")
	var fj_meta := player.get_clip_meta("fruit_juicing_gru")
	t.assert_eq(str(fj_meta.get("controller_type", "")), "neural_hierarchical_gru", "fruit_juicing_gru uses neural_hierarchical_gru")
	t.assert_eq(str(fj_meta.get("venue_tag", "")), "habitat_kitchen", "fruit_juicing_gru venue is habitat_kitchen")
	var pc_meta := player.get_clip_meta("pancake_cooking_gru")
	t.assert_eq(str(pc_meta.get("controller_type", "")), "neural_decoupled_gru", "pancake_cooking_gru uses neural_decoupled_gru")
	var sp_meta := player.get_clip_meta("sapling_planting_tamp")
	t.assert_eq(str(sp_meta.get("controller_type", "")), "qp_reference", "sapling_planting_tamp preserved as qp_reference")
	var spg_meta := player.get_clip_meta("sapling_planting_gru")
	t.assert_eq(str(spg_meta.get("controller_type", "")), "neural_hierarchical_gru", "sapling_planting_gru uses neural_hierarchical_gru")
	t.assert_eq(str(spg_meta.get("venue_tag", "")), "habitat_greenhouse", "sapling_planting_gru venue is habitat_greenhouse")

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

	# 5. Live headless AnthroRig replay + distinct prop proxy mesh verification
	var rig := AnthroRig.new()
	rig.setup("low", "all")
	var fj_apply := player.apply_to_rig(rig, "fruit_juicing_gru", 13.0, 0.033)
	t.assert_true(bool(fj_apply.get("ok", false)), "applied hierarchical fruit_juicing_gru clip to AnthroRig")
	var axis_root := rig.get_node_or_null("AnthroAxisRoot")
	var props_root := axis_root.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME) if axis_root != null else rig.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME)
	t.assert_true(props_root != null, "ShowcasePropsRoot spawned on AnthroRig")
	if props_root != null:
		t.assert_eq(props_root.get_child_count(), 3, "fruit_juicing_gru spawns exact 3 prop proxies")
		var lever_node := props_root.get_node_or_null("juicer_lever") as MeshInstance3D
		var plunger_node := props_root.get_node_or_null("juicer_plunger_body") as MeshInstance3D
		t.assert_true(lever_node != null and lever_node.mesh is BoxMesh, "juicer_lever uses distinct BoxMesh lever bar")
		t.assert_true(plunger_node != null and plunger_node.mesh is CylinderMesh, "juicer_plunger_body uses distinct CylinderMesh piston")

	# Verify laundry_handling_gru folding-board wing proxy geometry
	var ld_apply := player.apply_to_rig(rig, "laundry_handling_gru", 5.0, 0.033)
	t.assert_true(bool(ld_apply.get("ok", false)), "applied laundry_handling_gru clip to AnthroRig")
	var ld_props := axis_root.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME) if axis_root != null else rig.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME)
	if ld_props != null:
		var wing_node := ld_props.get_node_or_null("board_left_wing") as MeshInstance3D
		t.assert_true(wing_node != null and wing_node.mesh is BoxMesh, "board_left_wing uses flat BoxMesh panel")
		if wing_node != null and wing_node.mesh is BoxMesh:
			t.assert_true((wing_node.mesh as BoxMesh).size.y < 0.03, "board_left_wing proxy is thin folding-board leaf")

	# Switching to a zero-prop clip removes ShowcasePropsRoot cleanly
	var apply_zero := player.apply_to_rig(rig, zero_prop_clip_id, 0.25, 0.033)
	t.assert_true(bool(apply_zero.get("ok", false)), "applied zero-prop showcase clip to AnthroRig")
	var props_after_zero := axis_root.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME) if axis_root != null else rig.get_node_or_null(AnthroShowcasePlayer.PROPS_ROOT_NAME)
	t.assert_true(props_after_zero == null, "ShowcasePropsRoot cleared on zero-prop clip")
	player.clear_props(rig)
	rig.free()

	# 6. AnthroBridge showcase lifecycle across hierarchical Stage-1 -> Stage-2 handoff
	var bridge := AnthroBridge.new()
	bridge.ensure_data_loaded()
	t.assert_true(bridge.showcase_loaded, "AnthroBridge loaded bundled showcase clips")
	bridge.open_motor_lab("atlas-01")
	var play_res := bridge.play_showcase_clip("fruit_juicing_gru", true)
	t.assert_true(bool(play_res.get("ok", false)), "AnthroBridge.play_showcase_clip(fruit_juicing_gru) succeeded")
	t.assert_eq(bridge.anthro_mode, "showcase_clip_replay", "anthro_mode switched to showcase_clip_replay")
	bridge.step_showcase_playback(0.10)
	t.assert_gt(bridge.showcase_time_s, 0.05, "step_showcase_playback advanced time")
	var seek_res := bridge.seek_showcase_clip(12.5)
	t.assert_true(bool(seek_res.get("ok", false)), "seek_showcase_clip past 10.70s handoff succeeded")
	t.assert_true(absf(bridge.showcase_time_s - 12.5) < 0.01, "seek_showcase_clip moved time to 12.5s")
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
