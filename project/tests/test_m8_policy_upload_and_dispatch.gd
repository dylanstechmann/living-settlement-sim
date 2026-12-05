extends RefCounted


class SpyHubTransport:
	extends RefCounted
	var calls: Array[Dictionary] = []
	var responses: Dictionary = {}

	func set_response(method: String, path: String, resp: Dictionary) -> void:
		responses["%s %s" % [method.to_upper(), path]] = resp

	func request(method: String, path: String, body: Variant, headers: Dictionary) -> Dictionary:
		calls.append({
			"method": method.to_upper(),
			"path": path,
			"body": body,
			"headers": headers.duplicate(true),
		})
		var key := "%s %s" % [method.to_upper(), path]
		if responses.has(key):
			return (responses[key] as Dictionary).duplicate(true)
		return {"ok": false, "status": 404, "error": "not_found"}

	func connect_ws(_path: String, _headers: Dictionary) -> void:
		pass

	func disconnect_ws() -> void:
		pass


func run(t: TestHarness) -> void:
	_test_policy_validator_accepts_and_fails_closed(t)
	_test_hub_client_lab_experiment_specs_and_dispatch(t)
	_test_hud_and_main_policy_upload_and_lab_experiment_ui(t)


func _assert_pure_ascii(t: TestHarness, text: String, label: String) -> void:
	var bytes := text.to_utf8_buffer()
	var ok := true
	for b in bytes:
		if b > 127:
			ok = false
			break
	t.assert_true(ok, "%s must be pure ASCII: %s" % [label, text])


func _clone_smoke_policy_dict(bridge: AnthroBridge) -> Dictionary:
	var raw := bridge.get_smoke_policy_raw_json()
	var parser := JSON.new()
	var err := parser.parse(raw)
	if err == OK and parser.data is Dictionary:
		return (parser.data as Dictionary).duplicate(true)
	return {}


func _encode_f32_array_b64(vals: PackedFloat32Array) -> String:
	return Marshalls.raw_to_base64(vals.to_byte_array())


func _test_policy_validator_accepts_and_fails_closed(t: TestHarness) -> void:
	var bridge := AnthroBridge.new()
	t.tree.root.add_child(bridge)
	t.assert_true(bridge.ensure_data_loaded(), "AnthroBridge loads bundled assets and smoke policy")

	# Initial available_policies starts with bundled smoke_untrained
	var init_pols := bridge.get_available_policies()
	t.assert_eq(init_pols.size(), 1, "available_policies starts with bundled smoke_untrained")
	t.assert_eq(str(init_pols[0].get("id", "")), "smoke_untrained", "initial policy id is smoke_untrained")
	t.assert_eq(
		str(init_pols[0].get("label", "")),
		AnthroBridge.SMOKE_POLICY_LABEL,
		"smoke_untrained carries honest pipeline-check label"
	)
	t.assert_true(bool(init_pols[0].get("is_untrained", false)), "smoke_untrained is flagged untrained")
	_assert_pure_ascii(t, str(init_pols[0].get("label", "")), "smoke_untrained label")

	# 1. Valid trained RTX 3080 copy of smoke_untrained schema
	var trained_dict := _clone_smoke_policy_dict(bridge)
	t.assert_false(trained_dict.is_empty(), "cloned smoke_untrained JSON parses as Dictionary")
	trained_dict["quality"] = "trained_rtx3080"
	trained_dict["training_steps"] = 2000000
	var trained_json := JSON.stringify(trained_dict)

	var val_ok := bridge.validate_policy_json(trained_json)
	t.assert_true(bool(val_ok.get("ok", false)), "validate_policy_json accepts valid trained copy")
	t.assert_eq(str(val_ok.get("quality", "")), "trained_rtx3080", "validator preserves quality string")
	t.assert_eq(int(val_ok.get("training_steps", 0)), 2000000, "validator preserves training_steps")
	t.assert_false(bool(val_ok.get("is_untrained", true)), "2M-step trained_rtx3080 is not flagged untrained")
	t.assert_true(bool(val_ok.get("simulation_only", false)), "validated policy preserves simulation_only == true")

	var reg_ok := bridge.register_uploaded_policy_json("rtx3080_stand_v1", trained_json, true)
	t.assert_true(bool(reg_ok.get("ok", false)), "register_uploaded_policy_json succeeds for valid trained policy")
	t.assert_eq(bridge.anthro_policy, "rtx3080_stand_v1", "register auto-selects uploaded policy")
	t.assert_false(bridge.policy_is_untrained, "trained uploaded policy clears policy_is_untrained")
	t.assert_eq(bridge.policy_warning_text, "", "trained uploaded policy clears warning text")

	var pols_after := bridge.get_available_policies()
	t.assert_eq(pols_after.size(), 2, "get_available_policies now has smoke_untrained + rtx3080_stand_v1")
	t.assert_eq(str(pols_after[1].get("id", "")), "rtx3080_stand_v1", "uploaded policy id registered")
	t.assert_eq(str(pols_after[1].get("source", "")), "client_upload", "uploaded policy source is client_upload")

	# Verify smoke_untrained still retains exact untrained warning flag & disclaimer
	var sel_smoke := bridge.select_policy("smoke_untrained")
	t.assert_true(bool(sel_smoke.get("ok", false)), "switching back to smoke_untrained succeeds")
	t.assert_true(bridge.policy_is_untrained, "smoke_untrained preserves policy_is_untrained == true")
	t.assert_eq(bridge.policy_warning_text, AnthroBridge.SMOKE_POLICY_WARNING, "smoke_untrained preserves exact warning text")

	# Short-run uploaded policy (< 100,000 steps) is accepted honestly as untrained
	var short_dict := _clone_smoke_policy_dict(bridge)
	short_dict["quality"] = "smoke_short_run"
	short_dict["training_steps"] = 5000
	var reg_short := bridge.register_uploaded_policy_json("short_run_check", JSON.stringify(short_dict), true)
	t.assert_true(bool(reg_short.get("ok", false)), "short-run policy registers cleanly")
	t.assert_true(bool(reg_short.get("is_untrained", false)), "short-run policy flagged is_untrained == true")
	t.assert_true(bridge.policy_is_untrained, "selecting short-run policy sets policy_is_untrained == true")
	t.assert_true(bridge.policy_warning_text.contains("WARNING"), "short-run policy shows warning banner")
	_assert_pure_ascii(t, bridge.policy_warning_text, "short-run warning text")

	# Re-select trained policy as baseline before fail-closed rejection gauntlet
	bridge.select_policy("rtx3080_stand_v1")
	var baseline_count := bridge.get_available_policies().size()
	var baseline_active := bridge.anthro_policy

	# 2. Fail-closed rejection gauntlet (NONE of these may mutate available_policies or active policy!)
	# 2a. Empty & malformed JSON & non-object root
	var r_empty := bridge.register_uploaded_policy_json("bad_empty", "   ")
	t.assert_false(bool(r_empty.get("ok", true)), "rejects empty JSON")
	t.assert_eq(str(r_empty.get("reason", "")), "empty_policy_json", "empty JSON reason")

	var r_bad_json := bridge.register_uploaded_policy_json("bad_json", "{not valid json")
	t.assert_false(bool(r_bad_json.get("ok", true)), "rejects invalid JSON")
	t.assert_eq(str(r_bad_json.get("reason", "")), "invalid_json", "invalid JSON reason")

	var r_arr_root := bridge.register_uploaded_policy_json("bad_root", "[1, 2, 3]")
	t.assert_false(bool(r_arr_root.get("ok", true)), "rejects array root")
	t.assert_eq(str(r_arr_root.get("reason", "")), "invalid_policy_root", "array root reason")

	# 2b. Oversized (> 16 MiB)
	var oversized_pad := " ".repeat(AnthroBridge.MAX_POLICY_JSON_BYTES + 16)
	var r_big := bridge.register_uploaded_policy_json("bad_big", "{" + oversized_pad + "}")
	t.assert_false(bool(r_big.get("ok", true)), "rejects > 16 MiB policy JSON")
	t.assert_eq(str(r_big.get("reason", "")), "policy_too_large", "oversized policy reason")

	# 2c. Wrong schema
	var d_schema := _clone_smoke_policy_dict(bridge)
	d_schema["schema"] = "humanoid-robotics/anthro-policy/999"
	var r_schema := bridge.register_uploaded_policy_json("bad_schema", JSON.stringify(d_schema))
	t.assert_false(bool(r_schema.get("ok", true)), "rejects wrong schema")
	t.assert_eq(str(r_schema.get("reason", "")), "invalid_schema", "wrong schema reason")

	# 2d. Wrong obs_dim (1514) and action_dim (415)
	var d_obs := _clone_smoke_policy_dict(bridge)
	d_obs["obs_dim"] = 1514
	var r_obs := bridge.register_uploaded_policy_json("bad_obs_dim", JSON.stringify(d_obs))
	t.assert_false(bool(r_obs.get("ok", true)), "rejects obs_dim == 1514")
	t.assert_eq(str(r_obs.get("reason", "")), "invalid_obs_dim", "wrong obs_dim reason")

	var d_act := _clone_smoke_policy_dict(bridge)
	d_act["action_dim"] = 415
	var r_act := bridge.register_uploaded_policy_json("bad_act_dim", JSON.stringify(d_act))
	t.assert_false(bool(r_act.get("ok", true)), "rejects action_dim == 415")
	t.assert_eq(str(r_act.get("reason", "")), "invalid_action_dim", "wrong action_dim reason")

	# 2e. Missing layers, mismatched hidden dims, unknown activation
	var d_nolay := _clone_smoke_policy_dict(bridge)
	d_nolay["layers"] = []
	var r_nolay := bridge.register_uploaded_policy_json("bad_nolay", JSON.stringify(d_nolay))
	t.assert_false(bool(r_nolay.get("ok", true)), "rejects empty layers")
	t.assert_eq(str(r_nolay.get("reason", "")), "missing_layers", "empty layers reason")

	var d_mismatch := _clone_smoke_policy_dict(bridge)
	(d_mismatch["layers"][1] as Dictionary)["in_dim"] = 32
	var r_mismatch := bridge.register_uploaded_policy_json("bad_mismatch", JSON.stringify(d_mismatch))
	t.assert_false(bool(r_mismatch.get("ok", true)), "rejects mismatched hidden layer in_dim")
	t.assert_eq(str(r_mismatch.get("reason", "")), "layer_dim_mismatch", "layer dim mismatch reason")

	var d_actv := _clone_smoke_policy_dict(bridge)
	(d_actv["layers"][0] as Dictionary)["activation"] = "gelu"
	var r_actv := bridge.register_uploaded_policy_json("bad_actv", JSON.stringify(d_actv))
	t.assert_false(bool(r_actv.get("ok", true)), "rejects unknown activation 'gelu'")
	t.assert_eq(str(r_actv.get("reason", "")), "unsupported_activation", "unsupported activation reason")

	# 2f. Non-finite IEEE-754 NaN in base64 weights and Inf in base64 biases
	var d_nan_w := _clone_smoke_policy_dict(bridge)
	var l0: Dictionary = d_nan_w["layers"][0]
	var bad_w := PackedFloat32Array()
	bad_w.resize(int(l0["out_dim"]) * int(l0["in_dim"]))
	bad_w.fill(0.01)
	bad_w[7] = NAN
	l0["weight_f32_b64"] = _encode_f32_array_b64(bad_w)
	var r_nan_w := bridge.register_uploaded_policy_json("bad_nan_w", JSON.stringify(d_nan_w))
	t.assert_false(bool(r_nan_w.get("ok", true)), "rejects NaN inside base64 layer weights")
	t.assert_eq(str(r_nan_w.get("reason", "")), "non_finite_weights", "NaN weight reason")

	var d_inf_b := _clone_smoke_policy_dict(bridge)
	var l1: Dictionary = d_inf_b["layers"][1]
	var bad_b := PackedFloat32Array()
	bad_b.resize(int(l1["out_dim"]))
	bad_b.fill(0.0)
	bad_b[3] = INF
	l1["bias_f32_b64"] = _encode_f32_array_b64(bad_b)
	var r_inf_b := bridge.register_uploaded_policy_json("bad_inf_b", JSON.stringify(d_inf_b))
	t.assert_false(bool(r_inf_b.get("ok", true)), "rejects Infinity inside base64 layer biases")
	t.assert_eq(str(r_inf_b.get("reason", "")), "non_finite_biases", "Inf bias reason")

	# 2g. Null, boolean, string inside obs_mean / obs_std / obs_var / obs_rms
	var d_null_mean := _clone_smoke_policy_dict(bridge)
	(d_null_mean["obs_mean"] as Array)[10] = null
	var r_null_mean := bridge.register_uploaded_policy_json("bad_null_mean", JSON.stringify(d_null_mean))
	t.assert_false(bool(r_null_mean.get("ok", true)), "rejects null inside obs_mean")
	t.assert_eq(str(r_null_mean.get("reason", "")), "invalid_obs_mean", "null obs_mean reason")

	var d_str_std := _clone_smoke_policy_dict(bridge)
	(d_str_std["obs_std"] as Array)[5] = "NaN"
	var r_str_std := bridge.register_uploaded_policy_json("bad_str_std", JSON.stringify(d_str_std))
	t.assert_false(bool(r_str_std.get("ok", true)), "rejects string inside obs_std")
	t.assert_eq(str(r_str_std.get("reason", "")), "invalid_obs_std", "string obs_std reason")

	var d_bool_std := _clone_smoke_policy_dict(bridge)
	(d_bool_std["obs_std"] as Array)[0] = true
	var r_bool_std := bridge.register_uploaded_policy_json("bad_bool_std", JSON.stringify(d_bool_std))
	t.assert_false(bool(r_bool_std.get("ok", true)), "rejects boolean inside obs_std")
	t.assert_eq(str(r_bool_std.get("reason", "")), "invalid_obs_std", "bool obs_std reason")

	var d_neg_var := _clone_smoke_policy_dict(bridge)
	var var_arr: Array = []
	var_arr.resize(1515)
	var_arr.fill(1.0)
	var_arr[42] = -0.25
	d_neg_var["obs_var"] = var_arr
	var r_neg_var := bridge.register_uploaded_policy_json("bad_neg_var", JSON.stringify(d_neg_var))
	t.assert_false(bool(r_neg_var.get("ok", true)), "rejects negative entry in obs_var")
	t.assert_eq(str(r_neg_var.get("reason", "")), "invalid_obs_var", "negative obs_var reason")

	var d_bad_rms := _clone_smoke_policy_dict(bridge)
	var rms_var: Array = []
	rms_var.resize(1515)
	rms_var.fill(1.0)
	rms_var[100] = -1.0
	d_bad_rms["obs_rms"] = {"var": rms_var}
	var r_bad_rms := bridge.register_uploaded_policy_json("bad_rms", JSON.stringify(d_bad_rms))
	t.assert_false(bool(r_bad_rms.get("ok", true)), "rejects negative obs_rms.var")
	t.assert_eq(str(r_bad_rms.get("reason", "")), "invalid_obs_rms", "negative obs_rms reason")

	# 2h. Mismatched physics_xml_sha256 & invalid SHA-256 format
	var d_wrong_sha := _clone_smoke_policy_dict(bridge)
	d_wrong_sha["physics_xml_sha256"] = "0".repeat(64)
	var r_wrong_sha := bridge.register_uploaded_policy_json("bad_sha_mismatch", JSON.stringify(d_wrong_sha))
	t.assert_false(bool(r_wrong_sha.get("ok", true)), "rejects mismatched physics_xml_sha256")
	t.assert_eq(str(r_wrong_sha.get("reason", "")), "physics_hash_mismatch", "physics_hash_mismatch reason")

	var d_bad_sha := _clone_smoke_policy_dict(bridge)
	d_bad_sha["physics_xml_sha256"] = "not-a-sha"
	var r_bad_sha := bridge.register_uploaded_policy_json("bad_sha_fmt", JSON.stringify(d_bad_sha))
	t.assert_false(bool(r_bad_sha.get("ok", true)), "rejects malformed physics_xml_sha256")
	t.assert_eq(str(r_bad_sha.get("reason", "")), "invalid_physics_sha256", "invalid_physics_sha256 reason")

	# 2i. Reserved, prototype-pollution, and invalid policy IDs
	for bad_resv_id in ["smoke_untrained", "manual", "__proto__", "constructor", "prototype"]:
		var r_resv := bridge.register_uploaded_policy_json(bad_resv_id, trained_json)
		t.assert_false(bool(r_resv.get("ok", true)), "rejects reserved/prototype policy ID '%s'" % bad_resv_id)
		t.assert_eq(str(r_resv.get("reason", "")), "reserved_policy_id", "reserved policy ID reason for '%s'" % bad_resv_id)

	var r_bad_id := bridge.register_uploaded_policy_json("../evil path", trained_json)
	t.assert_false(bool(r_bad_id.get("ok", true)), "rejects unsafe policy ID")
	t.assert_eq(str(r_bad_id.get("reason", "")), "invalid_policy_id", "invalid policy ID reason")

	# 2j. Forbidden prototype-pollution keys inside parsed policy JSON (root, obs_rms, layer)
	for bad_key in ["__proto__", "constructor", "prototype"]:
		var d_key := _clone_smoke_policy_dict(bridge)
		d_key[bad_key] = {"polluted": true}
		var r_key := bridge.register_uploaded_policy_json("bad_key_" + bad_key.replace("_", "x"), JSON.stringify(d_key))
		t.assert_false(bool(r_key.get("ok", true)), "rejects forbidden root key '%s'" % bad_key)
		t.assert_eq(str(r_key.get("reason", "")), "invalid_policy_key", "forbidden root key reason for '%s'" % bad_key)

	var d_layer_key := _clone_smoke_policy_dict(bridge)
	(d_layer_key["layers"][0] as Dictionary)["constructor"] = "evil"
	var r_layer_key := bridge.register_uploaded_policy_json("bad_layer_key", JSON.stringify(d_layer_key))
	t.assert_false(bool(r_layer_key.get("ok", true)), "rejects forbidden key inside layer")
	t.assert_eq(str(r_layer_key.get("reason", "")), "invalid_policy_key", "forbidden layer key reason")

	# 2k. Float32 overflow (1e300 finite in float64, overflows IEEE-754 float32!)
	var d_f32_mean := _clone_smoke_policy_dict(bridge)
	(d_f32_mean["obs_mean"] as Array)[0] = 1.0e300
	var r_f32_mean := bridge.register_uploaded_policy_json("bad_f32_mean", JSON.stringify(d_f32_mean))
	t.assert_false(bool(r_f32_mean.get("ok", true)), "rejects Float32 overflow 1e300 in obs_mean")
	t.assert_eq(str(r_f32_mean.get("reason", "")), "invalid_obs_mean", "Float32 overflow obs_mean reason")

	var d_f32_std := _clone_smoke_policy_dict(bridge)
	(d_f32_std["obs_std"] as Array)[2] = 1.0e300
	var r_f32_std := bridge.register_uploaded_policy_json("bad_f32_std", JSON.stringify(d_f32_std))
	t.assert_false(bool(r_f32_std.get("ok", true)), "rejects Float32 overflow 1e300 in obs_std")
	t.assert_eq(str(r_f32_std.get("reason", "")), "invalid_obs_std", "Float32 overflow obs_std reason")

	var d_f32_raw_w := _clone_smoke_policy_dict(bridge)
	(d_f32_raw_w["layers"][0] as Dictionary)["weight"] = [[1.0e300]]
	var r_f32_raw_w := bridge.register_uploaded_policy_json("bad_f32_raw_w", JSON.stringify(d_f32_raw_w))
	t.assert_false(bool(r_f32_raw_w.get("ok", true)), "rejects Float32 overflow 1e300 in raw layer weight")
	t.assert_eq(str(r_f32_raw_w.get("reason", "")), "invalid_layer_weights", "Float32 overflow raw weight reason")

	# 2l. Whitespace-only physics_xml_sha256, huge out_dim, excessive nested array depth
	var d_ws_sha := _clone_smoke_policy_dict(bridge)
	d_ws_sha["physics_xml_sha256"] = "   "
	var r_ws_sha := bridge.register_uploaded_policy_json("bad_ws_sha", JSON.stringify(d_ws_sha))
	t.assert_false(bool(r_ws_sha.get("ok", true)), "rejects whitespace-only physics_xml_sha256")
	t.assert_eq(str(r_ws_sha.get("reason", "")), "invalid_physics_sha256", "whitespace physics_xml_sha256 reason")

	var d_huge_dim := _clone_smoke_policy_dict(bridge)
	(d_huge_dim["layers"][0] as Dictionary)["out_dim"] = 999999999
	var r_huge_dim := bridge.register_uploaded_policy_json("bad_huge_dim", JSON.stringify(d_huge_dim))
	t.assert_false(bool(r_huge_dim.get("ok", true)), "rejects out_dim > MAX_LAYER_DIM")
	t.assert_eq(str(r_huge_dim.get("reason", "")), "layer_dim_mismatch", "huge out_dim reason")

	var d_deep_arr := _clone_smoke_policy_dict(bridge)
	(d_deep_arr["layers"][0] as Dictionary)["weight"] = [[[[[[1.0]]]]]]
	var r_deep_arr := bridge.register_uploaded_policy_json("bad_deep_arr", JSON.stringify(d_deep_arr))
	t.assert_false(bool(r_deep_arr.get("ok", true)), "rejects raw weight nested deeper than MAX_NESTED_ARRAY_DEPTH")
	t.assert_eq(str(r_deep_arr.get("reason", "")), "invalid_layer_weights", "excessive depth reason")

	# Verify zero state corruption after all rejections
	t.assert_eq(
		bridge.get_available_policies().size(),
		baseline_count,
		"fail-closed rejections never mutate available_policies count"
	)
	t.assert_eq(
		bridge.anthro_policy,
		baseline_active,
		"fail-closed rejections preserve active policy selection"
	)

	# 3. auto_select = false preserves active policy while registering into available_policies
	var r_no_sel := bridge.register_uploaded_policy_json("background_policy_v1", trained_json, false)
	t.assert_true(bool(r_no_sel.get("ok", false)), "auto_select=false registration succeeds")
	t.assert_eq(bridge.anthro_policy, baseline_active, "auto_select=false preserves current active policy")
	t.assert_eq(
		bridge.get_available_policies().size(),
		baseline_count + 1,
		"auto_select=false adds policy to available_policies"
	)

	# 4. MAX_UPLOADED_POLICIES cap (16 uploaded policies max; 17th fails closed)
	# Currently 3 uploaded policies are registered (rtx3080_stand_v1, short_run_check, background_policy_v1).
	for slot_i in range(4, AnthroBridge.MAX_UPLOADED_POLICIES + 1):
		var slot_res := bridge.register_uploaded_policy_json("cap_policy_%02d" % slot_i, trained_json, false)
		t.assert_true(bool(slot_res.get("ok", false)), "cap slot %d/%d registers cleanly" % [slot_i, AnthroBridge.MAX_UPLOADED_POLICIES])
	var r_over_cap := bridge.register_uploaded_policy_json("cap_policy_overflow", trained_json, false)
	t.assert_false(bool(r_over_cap.get("ok", true)), "17th uploaded policy fails closed at MAX_UPLOADED_POLICIES")
	t.assert_eq(
		str(r_over_cap.get("reason", "")),
		"too_many_uploaded_policies",
		"17th uploaded policy reason is too_many_uploaded_policies"
	)
	t.assert_eq(
		bridge.get_available_policies().size(),
		1 + AnthroBridge.MAX_UPLOADED_POLICIES,
		"available_policies stays capped at smoke_untrained + MAX_UPLOADED_POLICIES"
	)

	var tw := bridge.run_twitch_test(1.0)
	t.assert_true(bool(tw.get("ok", false)), "active trained policy still runs twitch test cleanly after rejections")
	t.assert_true(bridge.anthro_all_finite, "anthro_all_finite stays true after twitch test")

	# Worker-side _on_js_policy_registered failure (ok == false) records last_policy_upload_result and emits signals
	var reg_fail_events: Array[Dictionary] = []
	var state_fail_events: Array[Dictionary] = []
	bridge.policy_upload_completed.connect(func(ev: Dictionary) -> void:
		reg_fail_events.append(ev)
	)
	bridge.state_changed.connect(func(st: Dictionary) -> void:
		state_fail_events.append(st)
	)
	bridge._on_js_policy_registered([JSON.stringify({
		"ok": false,
		"policyId": "worker_rejected_demo",
		"reason": "physics_hash_mismatch",
		"error": "Worker SHA-256 mismatch during registration",
	})])
	t.assert_eq(reg_fail_events.size(), 1, "_on_js_policy_registered(ok=false) emits policy_upload_completed")
	t.assert_false(bool(bridge.last_policy_upload_result.get("ok", true)), "last_policy_upload_result records ok=false")
	t.assert_eq(
		str(bridge.last_policy_upload_result.get("policy_id", "")),
		"worker_rejected_demo",
		"last_policy_upload_result preserves policyId"
	)
	t.assert_eq(
		str(bridge.last_policy_upload_result.get("reason", "")),
		"physics_hash_mismatch",
		"last_policy_upload_result preserves worker rejection reason"
	)
	t.assert_true(state_fail_events.size() >= 1, "_on_js_policy_registered(ok=false) emits state_changed")

	bridge.free()


func _test_hub_client_lab_experiment_specs_and_dispatch(t: TestHarness) -> void:
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	var spy := SpyHubTransport.new()
	hub.set_transport(spy)

	# 1. Verify all 4 lab specs match hub/registry.default.json exactly
	var expected_specs := {
		"bioprinting": ["bioprinting-workbench", "check_readiness"],
		"regen": ["regen-workbench", "compare_progress"],
		"grow": ["rural-florida-agriculture", "run_tests"],
		"motor_lab": ["humanoid-robotics", "run_anthro_tests"],
	}

	var reg_path := ProjectSettings.globalize_path("res://").path_join("../hub/registry.default.json")
	var reg_actions_by_repo: Dictionary = {}
	if FileAccess.file_exists(reg_path):
		var raw_reg := FileAccess.get_file_as_string(reg_path)
		var rp := JSON.new()
		if rp.parse(raw_reg) == OK and rp.data is Dictionary:
			for repo_var in (rp.data as Dictionary).get("repos", []):
				if repo_var is Dictionary:
					var rd := repo_var as Dictionary
					var act_ids: Array[String] = []
					for act_var in rd.get("actions", []):
						if act_var is Dictionary:
							act_ids.append(str((act_var as Dictionary).get("id", "")))
					reg_actions_by_repo[str(rd.get("id", ""))] = act_ids

	for lab_key in expected_specs.keys():
		var spec := hub.get_lab_experiment_spec(str(lab_key))
		var want_repo := str(expected_specs[lab_key][0])
		var want_act := str(expected_specs[lab_key][1])
		t.assert_eq(str(spec.get("repo_id", "")), want_repo, "%s maps to repo %s" % [lab_key, want_repo])
		t.assert_eq(str(spec.get("action_id", "")), want_act, "%s maps to action %s" % [lab_key, want_act])
		if not reg_actions_by_repo.is_empty():
			t.assert_true(
				reg_actions_by_repo.has(want_repo),
				"registry.default.json registers repo %s" % want_repo
			)
			t.assert_true(
				(reg_actions_by_repo[want_repo] as Array).has(want_act),
				"registry.default.json allowlists action %s on %s" % [want_act, want_repo]
			)

	# 2. Unknown lab_key -> clean rejection, ZERO outbound calls
	var r_unk := hub.dispatch_lab_experiment("lunar_foundry")
	t.assert_false(bool(r_unk.get("ok", true)), "unknown lab_key fails closed")
	t.assert_eq(str(r_unk.get("reason", "")), "unknown_lab", "unknown lab_key returns unknown_lab")
	t.assert_eq(spy.calls.size(), 0, "unknown lab_key makes zero outbound calls")

	# 3. Offline mode (default offline_static) -> hub_offline, ZERO outbound calls
	t.assert_eq(hub.connection_state, "offline_static", "hub starts in offline_static")
	for lab_key in expected_specs.keys():
		var r_off := hub.dispatch_lab_experiment(str(lab_key))
		t.assert_false(bool(r_off.get("ok", true)), "offline dispatch fails closed for %s" % lab_key)
		t.assert_eq(str(r_off.get("reason", "")), "hub_offline", "offline reason is hub_offline for %s" % lab_key)
	t.assert_eq(spy.calls.size(), 0, "offline dispatch makes ZERO outbound calls")

	# 4. Unauthenticated mode -> owner_auth_required, ZERO outbound calls
	hub._set_connection_state("unauthenticated", "")
	var r_unauth := hub.dispatch_lab_experiment("bioprinting")
	t.assert_false(bool(r_unauth.get("ok", true)), "unauthenticated dispatch fails closed")
	t.assert_eq(str(r_unauth.get("reason", "")), "owner_auth_required", "unauthenticated reason is owner_auth_required")
	t.assert_eq(spy.calls.size(), 0, "unauthenticated dispatch makes ZERO outbound calls")

	# 5. Connected spectator mode -> owner_auth_required, ZERO POST calls
	hub._set_connection_state("connected", "spectator")
	var r_spec := hub.dispatch_lab_experiment("motor_lab")
	t.assert_false(bool(r_spec.get("ok", true)), "spectator dispatch fails closed")
	t.assert_eq(str(r_spec.get("reason", "")), "owner_auth_required", "spectator reason is owner_auth_required")
	t.assert_eq(spy.calls.size(), 0, "spectator dispatch makes ZERO outbound POST calls")

	# 6. Connected owner mode -> dispatches exact allowlisted POST & records result
	hub._set_connection_state("connected", "owner")
	var updated_events: Array[Dictionary] = []
	hub.lab_experiment_updated.connect(func(lk: String, st: Dictionary) -> void:
		updated_events.append({"lab_key": lk, "state": st})
	)

	for lab_key in expected_specs.keys():
		var repo_id := str(expected_specs[lab_key][0])
		var act_id := str(expected_specs[lab_key][1])
		var api_path := "/api/repos/%s/actions/%s" % [repo_id, act_id]
		spy.set_response("POST", api_path, {
			"ok": true,
			"status": 200,
			"data": {
				"run": {
					"run_id": "run_%s" % lab_key,
					"repo_id": repo_id,
					"action_id": act_id,
					"status": "succeeded",
					"exit_code": 0,
					"commit_sha": "abcdef1234567890abcdef1234567890abcdef12",
					"finished_at": "2026-12-05T10:00:00Z",
				},
				"stdout": "PASS %s check complete\n" % lab_key,
				"stderr": "",
			},
		})
		var d_res := hub.dispatch_lab_experiment(str(lab_key))
		t.assert_true(bool(d_res.get("ok", false)), "owner dispatch succeeds for %s" % lab_key)
		var est := hub.get_lab_experiment_state(str(lab_key))
		t.assert_eq(str(est.get("status", "")), "succeeded", "%s tracked status is succeeded" % lab_key)
		t.assert_false(bool(est.get("running", true)), "%s running flag cleared after completion" % lab_key)
		t.assert_eq(int(est.get("exit_code", -1)), 0, "%s tracked exit_code is 0" % lab_key)
		t.assert_eq(
			str(est.get("commit_sha", "")),
			"abcdef1234567890abcdef1234567890abcdef12",
			"%s tracked commit_sha matches" % lab_key
		)
		t.assert_true(
			str(est.get("output_excerpt", "")).contains("PASS %s" % lab_key),
			"%s tracked output_excerpt populated" % lab_key
		)

	t.assert_eq(spy.calls.size(), 4, "owner dispatch made exact 4 POST requests")
	t.assert_true(updated_events.size() >= 4, "lab_experiment_updated signal emitted for lab runs")

	# 7. Concurrent dispatch guard while running == true -> returns experiment_already_running, zero extra POSTs
	var bio_entry := hub._ensure_lab_experiment_entry("bioprinting")
	bio_entry["running"] = true
	bio_entry["status"] = "running"
	var r_dup := hub.dispatch_lab_experiment("bioprinting")
	t.assert_false(bool(r_dup.get("ok", true)), "concurrent dispatch fails closed while running")
	t.assert_eq(
		str(r_dup.get("reason", "")),
		"experiment_already_running",
		"concurrent dispatch reason is experiment_already_running"
	)
	t.assert_eq(spy.calls.size(), 4, "concurrent dispatch makes ZERO duplicate POST requests")
	t.assert_true(
		bool(hub.get_lab_experiment_state("bioprinting").get("running", false)),
		"concurrent rejection does not prematurely clear in-flight running flag"
	)

	# 8. Numeric HTTP error status codes (409, 500, 0) normalize to status == "error" and clear running
	for http_code in [409, 500, 0]:
		var err_snap := hub.record_lab_experiment_result("bioprinting", {
			"ok": false,
			"status": http_code,
			"error": "http_err_%d" % http_code,
		})
		t.assert_eq(
			str(err_snap.get("status", "")),
			"error",
			"numeric HTTP status %d normalizes to status == 'error'" % http_code
		)
		t.assert_eq(int(err_snap.get("http_status", -1)), http_code, "http_status preserves %d" % http_code)
		t.assert_false(bool(err_snap.get("running", true)), "HTTP error %d clears running flag" % http_code)

	# Also test _on_js_hub_action_result early-rejection / HTTP error callback path directly
	var motor_entry := hub._ensure_lab_experiment_entry("motor_lab")
	motor_entry["running"] = true
	motor_entry["status"] = "running"
	hub._on_js_hub_action_result([JSON.stringify({
		"ok": false,
		"status": 0,
		"http_status": 0,
		"repo_id": "humanoid-robotics",
		"action_id": "run_anthro_tests",
		"error": "action_in_progress",
	})])
	var motor_after_rej := hub.get_lab_experiment_state("motor_lab")
	t.assert_false(bool(motor_after_rej.get("running", true)), "web early rejection clears running flag")
	t.assert_eq(str(motor_after_rej.get("status", "")), "error", "web early rejection sets status == 'error'")
	t.assert_eq(str(motor_after_rej.get("error", "")), "action_in_progress", "web early rejection preserves error")

	# Synchronous rejection inside trigger_action (e.g. action returns {ok: false, status: "error"} while HTTP ok) must return ok == false
	spy.set_response("POST", "/api/repos/humanoid-robotics/actions/run_anthro_tests", {
		"ok": true,
		"status": 200,
		"data": {
			"ok": false,
			"status": "error",
			"error": "action_in_progress",
		},
	})
	var r_sync_rej := hub.dispatch_lab_experiment("motor_lab")
	t.assert_false(bool(r_sync_rej.get("ok", true)), "synchronous error rejection inside trigger_action returns ok=false")
	t.assert_eq(
		str(r_sync_rej.get("reason", "")),
		"action_in_progress",
		"synchronous error rejection returns exact error reason"
	)
	t.assert_false(
		bool(hub.get_lab_experiment_state("motor_lab").get("running", true)),
		"synchronous error rejection leaves running=false"
	)

	hub.free()


func _test_hud_and_main_policy_upload_and_lab_experiment_ui(t: TestHarness) -> void:
	var scene: PackedScene = ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(scene != null, "main.tscn loads cleanly")
	var main := scene.instantiate() as SettlementMain
	t.tree.root.add_child(main)

	# 1. Motor Lab policy upload & JS hooks
	var open_res: Dictionary = main.invoke_bridge_method("openMotorLab", ["atlas-01"])
	t.assert_true(bool(open_res.get("ok", false)), "openMotorLab succeeds")

	var pol_opt := main.hud.find_child("MotorLabPolicyOption", true, false) as OptionButton
	var load_btn := main.hud.find_child("MotorLabLoadPolicyBtn", true, false) as Button
	var badge_panel := main.hud.find_child("MotorLabPolicyBadgePanel", true, false) as PanelContainer
	var badge_lbl := main.hud.find_child("MotorLabPolicyBadgeLabel", true, false) as Label
	var warn_panel := main.hud.find_child("MotorLabPolicyWarningPanel", true, false) as PanelContainer
	var warn_lbl := main.hud.find_child("MotorLabPolicyWarningLabel", true, false) as Label
	var status_lbl := main.hud.find_child("MotorLabPolicyUploadStatusLabel", true, false) as Label

	t.assert_true(pol_opt != null, "MotorLabPolicyOption exists")
	t.assert_true(load_btn != null, "MotorLabLoadPolicyBtn exists")
	t.assert_true(badge_panel != null and badge_lbl != null, "MotorLabPolicyBadgePanel & Label exist")
	t.assert_true(warn_panel != null and warn_lbl != null, "MotorLabPolicyWarningPanel & Label exist")
	t.assert_true(status_lbl != null, "MotorLabPolicyUploadStatusLabel exists")
	if load_btn != null:
		_assert_pure_ascii(t, load_btn.text, "MotorLabLoadPolicyBtn text")

	var init_list: Array = main.invoke_bridge_method("getMotorLabPolicies", [])
	t.assert_eq(init_list.size(), 1, "getMotorLabPolicies starts with 1 bundled policy (smoke_untrained)")
	t.assert_eq(pol_opt.item_count, 2, "MotorLabPolicyOption starts with manual + smoke_untrained")

	# Upload a valid trained RTX 3080 policy via JS bridge hook
	var trained_dict := _clone_smoke_policy_dict(main.anthro_bridge)
	trained_dict["quality"] = "trained_rtx3080"
	trained_dict["training_steps"] = 2000000
	var up_res: Dictionary = main.invoke_bridge_method(
		"loadUploadedPolicyJson",
		["rtx3080_stand_v1", JSON.stringify(trained_dict)]
	)
	t.assert_true(bool(up_res.get("ok", false)), "JS hook loadUploadedPolicyJson accepts valid policy")
	t.assert_eq(str(up_res.get("policy_id", "")), "rtx3080_stand_v1", "JS hook returns policy_id")
	t.assert_eq(str(up_res.get("quality", "")), "trained_rtx3080", "JS hook returns quality")
	t.assert_eq(int(up_res.get("training_steps", 0)), 2000000, "JS hook returns training_steps")

	var updated_list: Array = main.invoke_bridge_method("getMotorLabPolicies", [])
	t.assert_eq(updated_list.size(), 2, "getMotorLabPolicies now returns 2 policies")
	t.assert_eq(pol_opt.item_count, 3, "MotorLabPolicyOption dynamically adds uploaded policy (3 items)")
	t.assert_eq(main.anthro_bridge.anthro_policy, "rtx3080_stand_v1", "uploaded policy selected in AnthroBridge")
	t.assert_false(warn_panel.visible, "untrained warning hidden for 2M-step trained_rtx3080 policy")
	t.assert_true(badge_panel.visible, "honest trained policy badge visible")
	t.assert_true(badge_lbl.text.contains("simulation_only: true"), "trained badge notes simulation_only: true")
	t.assert_true(badge_lbl.text.contains("trained_rtx3080"), "trained badge displays honest quality")
	_assert_pure_ascii(t, badge_lbl.text, "MotorLabPolicyBadgeLabel")
	t.assert_true(status_lbl.text.contains("Loaded 'rtx3080_stand_v1'"), "upload status confirms valid load")
	_assert_pure_ascii(t, status_lbl.text, "MotorLabPolicyUploadStatusLabel success")

	# Switch back to smoke_untrained -> warning returns, trained badge hides
	main.invoke_bridge_method("setAnthroPolicy", ["smoke_untrained"])
	t.assert_true(warn_panel.visible, "warning banner reappears for smoke_untrained")
	t.assert_eq(warn_lbl.text, AnthroBridge.SMOKE_POLICY_WARNING, "smoke_untrained warning exact text")
	t.assert_false(badge_panel.visible, "trained badge hidden when smoke_untrained active")

	# Reject malformed JSON via JS hook cleanly without mutating dropdown or active selection
	var bad_res: Dictionary = main.invoke_bridge_method("loadUploadedPolicyJson", ["broken_pol", "{malformed"])
	t.assert_false(bool(bad_res.get("ok", true)), "JS hook rejects malformed JSON")
	t.assert_eq(str(bad_res.get("reason", "")), "invalid_json", "JS hook returns invalid_json reason")
	t.assert_eq(pol_opt.item_count, 3, "MotorLabPolicyOption unchanged after rejected upload")
	t.assert_eq(main.anthro_bridge.anthro_policy, "smoke_untrained", "active policy unchanged after rejected upload")
	t.assert_true(status_lbl.text.contains("Rejected policy"), "upload status displays rejection reason")
	_assert_pure_ascii(t, status_lbl.text, "MotorLabPolicyUploadStatusLabel error")

	# Native missing file path fails closed cleanly and emits policy_upload_completed
	var pre_read_signals: Array[Dictionary] = []
	main.anthro_bridge.policy_upload_completed.connect(func(res: Dictionary) -> void:
		pre_read_signals.append(res)
	)
	var miss_res := main.hud.load_policy_json_from_file("/nonexistent_policy_file_xyz.json")
	t.assert_false(bool(miss_res.get("ok", true)), "load_policy_json_from_file fails closed on missing file")
	t.assert_eq(str(miss_res.get("reason", "")), "file_not_found", "missing file returns file_not_found")
	t.assert_eq(pre_read_signals.size(), 1, "missing file emits policy_upload_completed")

	# Native oversized (> 16 MiB) file fails closed before loading into memory
	var big_path := "user://_test_m8_oversized_policy.json"
	var big_fh := FileAccess.open(big_path, FileAccess.WRITE)
	t.assert_true(big_fh != null, "created temporary oversized policy test file")
	if big_fh != null:
		var chunk := PackedByteArray()
		chunk.resize(1024 * 1024)
		chunk.fill(32)
		for _mb in range(17):
			big_fh.store_buffer(chunk)
		big_fh.close()
		var big_file_res := main.hud.load_policy_json_from_file(big_path)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(big_path))
		t.assert_false(bool(big_file_res.get("ok", true)), "load_policy_json_from_file rejects >16 MiB file")
		t.assert_eq(str(big_file_res.get("reason", "")), "policy_too_large", "oversized file returns policy_too_large")
		t.assert_eq(pre_read_signals.size(), 2, "oversized file emits policy_upload_completed")

	# 2. All 4 Run Live Repo Experiment buttons & status labels (offline-safe + synthetic result display)
	var exp_controls := {
		"bioprinting": ["BioLabRunExperimentBtn", "BioLabExperimentStatusLabel"],
		"regen": ["RegenLabRunExperimentBtn", "RegenLabExperimentStatusLabel"],
		"grow": ["GrowLabRunExperimentBtn", "GrowLabExperimentStatusLabel"],
		"motor_lab": ["MotorLabRunExperimentBtn", "MotorLabExperimentStatusLabel"],
	}

	main.hud.refresh_lab_experiment_strips()
	main.hud.refresh_hud()
	for lab_key in exp_controls.keys():
		var btn_name := str(exp_controls[lab_key][0])
		var lbl_name := str(exp_controls[lab_key][1])
		var btn := main.hud.find_child(btn_name, true, false) as Button
		var lbl := main.hud.find_child(lbl_name, true, false) as Label
		t.assert_true(btn != null, "%s exists in HUD" % btn_name)
		t.assert_true(lbl != null, "%s exists in HUD" % lbl_name)
		if btn != null:
			t.assert_true(btn.disabled, "%s is disabled when Local Hub is offline" % btn_name)
			t.assert_eq(btn.tooltip_text, HubClient.OFFLINE_EXPERIMENT_HINT, "%s offline tooltip set" % btn_name)
			_assert_pure_ascii(t, btn.text, btn_name)
		if lbl != null:
			t.assert_eq(lbl.text, HubClient.OFFLINE_EXPERIMENT_HINT, "%s shows quiet offline hint" % lbl_name)
			_assert_pure_ascii(t, lbl.text, lbl_name)

		var off_dispatch: Dictionary = main.invoke_bridge_method("dispatchLabExperiment", [str(lab_key)])
		t.assert_false(bool(off_dispatch.get("ok", true)), "JS dispatchLabExperiment(%s) inert offline" % lab_key)
		t.assert_eq(str(off_dispatch.get("reason", "")), "hub_offline", "JS dispatchLabExperiment(%s) reports hub_offline" % lab_key)

		# Feed synthetic experiment result with real hub status "succeeded" and verify green [OK] readout
		main.hub_client.record_lab_experiment_result(str(lab_key), {
			"run": {
				"status": "succeeded",
				"exit_code": 0,
				"commit_sha": "1234567890abcdef1234567890abcdef12345678",
				"finished_at": "2026-12-05T10:05:00Z",
			},
			"stdout": "Synthetic %s verification PASS\n" % lab_key,
		})
		if lbl != null:
			t.assert_true(lbl.text.begins_with("[OK]"), "%s renders 'succeeded' as [OK] badge" % lbl_name)
			t.assert_eq(
				lbl.get_theme_color("font_color"),
				HudController.COL_EMERALD,
				"%s renders 'succeeded' with emerald color" % lbl_name
			)
			t.assert_true(lbl.text.contains("12345678"), "%s displays short commit SHA" % lbl_name)
			t.assert_true(lbl.text.contains("exit 0"), "%s displays exit code 0" % lbl_name)
			t.assert_true(lbl.text.contains("Synthetic %s" % lab_key), "%s displays trimmed output excerpt" % lbl_name)
			_assert_pure_ascii(t, lbl.text, "%s synthetic readout" % lbl_name)

		var state_res: Dictionary = main.invoke_bridge_method("getLabExperimentState", [str(lab_key)])
		t.assert_true(bool(state_res.get("ok", false)), "JS getLabExperimentState(%s) succeeds" % lab_key)
		t.assert_eq(str(state_res.get("status", "")), "succeeded", "JS getLabExperimentState(%s) reflects succeeded status" % lab_key)

	# Verify error result renders [ERROR] in red and clears running state
	main.hub_client.record_lab_experiment_result("motor_lab", {
		"ok": false,
		"http_status": 500,
		"status": "error",
		"exit_code": -1,
		"error": "http_500",
	})
	var motor_lbl := main.hud.find_child("MotorLabExperimentStatusLabel", true, false) as Label
	if motor_lbl != null:
		t.assert_true(motor_lbl.text.begins_with("[ERROR]"), "MotorLabExperimentStatusLabel renders [ERROR]")
		t.assert_eq(
			motor_lbl.get_theme_color("font_color"),
			HudController.COL_RED,
			"MotorLabExperimentStatusLabel renders error in red"
		)

	# Verify owner-auth & ready tooltips when connection state changes
	main.hub_client._set_connection_state("unauthenticated", "")
	var motor_btn := main.hud.find_child("MotorLabRunExperimentBtn", true, false) as Button
	if motor_btn != null:
		t.assert_true(motor_btn.disabled, "MotorLabRunExperimentBtn disabled when unauthenticated")
		t.assert_eq(motor_btn.tooltip_text, HubClient.OWNER_AUTH_EXPERIMENT_HINT, "unauthenticated tooltip set")
	main.hub_client._set_connection_state("connected", "owner")
	if motor_btn != null:
		t.assert_false(motor_btn.disabled, "MotorLabRunExperimentBtn enabled when owner connected")
		t.assert_true(motor_btn.tooltip_text.contains("humanoid-robotics"), "owner ready tooltip names repo")

	main.free()
