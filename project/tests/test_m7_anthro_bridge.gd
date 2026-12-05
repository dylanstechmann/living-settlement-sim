extends RefCounted


func run(t: TestHarness) -> void:
	_test_bridge_data_pins_groups_and_policy(t)
	_test_exact_tendon_wrapping_gating(t)
	_test_snapshot_ingestion_updates_anthro_rig(t)
	_test_motor_lab_lifecycle_and_sidecar_guard(t)
	_test_main_scene_hud_and_js_bridge_keys(t)


func _assert_pure_ascii(t: TestHarness, text: String, label: String) -> void:
	var bytes := text.to_utf8_buffer()
	var ok := true
	for b in bytes:
		if b > 127:
			ok = false
			break
	t.assert_true(ok, "%s must be pure ASCII: %s" % [label, text])


func _test_bridge_data_pins_groups_and_policy(t: TestHarness) -> void:
	var bridge := AnthroBridge.new()
	t.tree.root.add_child(bridge)
	t.assert_true(bridge.ensure_data_loaded(), "AnthroBridge.ensure_data_loaded succeeds")

	t.assert_eq(bridge.expected_physics_sha256.length(), 64, "expected_physics_sha256 is 64-char hex digest")
	t.assert_eq(
		bridge.expected_physics_sha256,
		"ee020a295d4e8046a3173a2e2f12200437309c7b7fd0540876f457b6613cee05",
		"expected_physics_sha256 matches anthro-model-pin.json"
	)

	var groups := bridge.get_muscle_groups()
	t.assert_eq(groups.size(), 24, "AnthroBridge loads all 24 anatomical muscle groups")
	t.assert_true(groups.has("Elbow-Flexor"), "Elbow-Flexor group present")
	t.assert_true(groups.has("Hand-Lumbricals"), "Hand-Lumbricals group present")
	t.assert_true(groups.has("Knee-Extensor"), "Knee-Extensor group present")

	var elbow_ids := bridge.get_muscle_group_indices("Elbow-Flexor")
	t.assert_true(elbow_ids.size() >= 4, "Elbow-Flexor resolves >= 4 actuator indices")

	var tnames := bridge.get_tendon_names()
	t.assert_eq(tnames.size(), 424, "AnthroBridge loads all 424 tendon names in ID order")

	var pol_meta := bridge.get_smoke_policy_meta()
	t.assert_eq(str(pol_meta.get("schema", "")), "humanoid-robotics/anthro-policy/1", "smoke policy schema matches")
	t.assert_eq(str(pol_meta.get("quality", "")), "smoke_untrained", "smoke policy quality labeled smoke_untrained")
	t.assert_eq(int(pol_meta.get("obs_dim", 0)), 1515, "smoke policy obs_dim == 1515")
	t.assert_eq(int(pol_meta.get("action_dim", 0)), 416, "smoke policy action_dim == 416")
	t.assert_eq(int(pol_meta.get("training_steps", 0)), 2000, "smoke policy training_steps == 2000")
	t.assert_eq(
		str(pol_meta.get("physics_xml_sha256", "")),
		bridge.expected_physics_sha256,
		"smoke policy physics_xml_sha256 matches pinned XML SHA-256"
	)
	t.assert_true(bridge.get_smoke_policy_raw_json().length() > 100000, "smoke policy raw JSON loaded for worker transfer")

	# Policy selection & untrained warning banner
	t.assert_eq(bridge.anthro_policy, "manual", "default policy is manual")
	t.assert_false(bridge.policy_is_untrained, "manual policy is not flagged untrained")

	var sel_smoke := bridge.select_policy("smoke_untrained")
	t.assert_true(bool(sel_smoke.get("ok", false)), "select_policy('smoke_untrained') succeeds")
	t.assert_eq(bridge.anthro_policy, "smoke_untrained", "anthro_policy switches to smoke_untrained")
	t.assert_true(bridge.policy_is_untrained, "policy_is_untrained == true for smoke_untrained")
	t.assert_eq(bridge.policy_warning_text, AnthroBridge.SMOKE_POLICY_WARNING, "exact warning text set for smoke_untrained")
	_assert_pure_ascii(t, bridge.policy_warning_text, "SMOKE_POLICY_WARNING")

	var bad_pol := bridge.select_policy("super_walker_v99")
	t.assert_false(bool(bad_pol.get("ok", true)), "unknown policy rejected")
	t.assert_eq(bridge.anthro_policy, "smoke_untrained", "unknown policy preserves current policy")

	var back_manual := bridge.select_policy("manual")
	t.assert_true(bool(back_manual.get("ok", false)), "select_policy('manual') restores manual mode")
	t.assert_false(bridge.policy_is_untrained, "policy_is_untrained resets to false on manual")
	t.assert_eq(bridge.policy_warning_text, "", "policy_warning_text clears on manual")

	bridge.free()


func _test_exact_tendon_wrapping_gating(t: TestHarness) -> void:
	var bridge := AnthroBridge.new()
	t.tree.root.add_child(bridge)
	bridge.ensure_data_loaded()

	# Headless default (web_ready = false) -> always disabled
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("high", "none", 2.0),
		"exact wrapping disabled in headless/native without web worker"
	)
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("high", "none", 2.0, false),
		"exact wrapping disabled when web_ready_override == false"
	)

	# Low quality -> strictly disabled even when close and uncovered
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("low", "none", 1.5, true),
		"exact wrapping disabled on low quality tier"
	)

	# Medium & High quality within <= 8.0 m & covering == 'none' -> enabled
	t.assert_true(
		bridge.should_use_exact_tendon_wrapping("medium", "none", 2.0, true),
		"exact wrapping enabled on medium quality within 8.0 m"
	)
	t.assert_true(
		bridge.should_use_exact_tendon_wrapping("high", "none", 8.0, true),
		"exact wrapping enabled on high quality at exact 8.0 m boundary"
	)

	# Distance > 8.0 m or negative -> disabled
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("high", "none", 8.01, true),
		"exact wrapping disabled beyond 8.0 m"
	)
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("high", "none", -0.5, true),
		"exact wrapping disabled for negative distance"
	)

	# Covered robot -> disabled
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("high", "legacy_printed_shell", 1.5, true),
		"exact wrapping disabled when covering != 'none'"
	)

	bridge.free()


func _test_snapshot_ingestion_updates_anthro_rig(t: TestHarness) -> void:
	var bridge := AnthroBridge.new()
	t.tree.root.add_child(bridge)
	bridge.ensure_data_loaded()

	var rig := AnthroRig.new()
	t.tree.root.add_child(rig)
	t.assert_true(rig.setup("high", "all"), "AnthroRig.setup succeeds for snapshot ingestion test")
	t.assert_false(rig.is_exact_wrap_mode_active(), "AnthroRig starts without exact wraps")

	# 1. Kinematics snapshot using compact flat wrap_points_flat + wrap_counts
	var counts: Array = []
	counts.resize(424)
	for i in range(424):
		counts[i] = 0
	counts[0] = 3
	counts[1] = 2
	var flat_pts: Array = [
		0.01, 0.12, 0.92,
		0.03, 0.14, 1.04,
		0.02, 0.11, 1.15,
		-0.01, 0.12, 0.94,
		-0.02, 0.13, 1.10,
	]
	var kin_res := bridge.ingest_kinematics_snapshot({
		"ok": true,
		"total_wrap_points": 5,
		"wrap_points_flat": flat_pts,
		"wrap_counts": counts,
	}, rig)
	t.assert_true(bool(kin_res.get("ok", false)), "ingest_kinematics_snapshot succeeds")
	t.assert_true(rig.is_exact_wrap_mode_active(), "ingest_kinematics_snapshot activates exact wraps on AnthroRig")
	t.assert_eq(bridge.anthro_wrap_points, 5, "anthro_wrap_points records 5 ingested wrap points")
	t.assert_eq(bridge.anthro_mode, "wasm_exact_tendons", "anthro_mode switches to wasm_exact_tendons")

	# 2. Physics snapshot with updated qpos, activations, peak force, realtime ratio, and wraps
	var q_stand := AnthroRig.get_standing_qpos()
	var q_arr: Array = []
	q_arr.resize(q_stand.size())
	for i in range(q_stand.size()):
		q_arr[i] = float(q_stand[i])
	# Flex right elbow in snapshot qpos
	var manifest := AnthroRig.get_rig_manifest()
	var elbow_adr := -1
	for j_var in manifest.get("joints", []):
		var j: Dictionary = j_var
		if str(j.get("name", "")) == "elbow_flexion_r":
			elbow_adr = int(j.get("qposadr", -1))
			break
	t.assert_true(elbow_adr >= 0, "elbow_flexion_r qposadr located")
	q_arr[elbow_adr] = 1.25

	var acts: Array = []
	acts.resize(416)
	for i in range(416):
		acts[i] = 0.8 if i < 10 else 0.05

	bridge.motor_lab_open = true
	var phys_res := bridge.ingest_physics_snapshot({
		"ok": true,
		"steps_completed": 1000,
		"elapsed_ms": 800.0,
		"realtime_ratio": 2.5,
		"all_finite": true,
		"peak_force_n": 412.5,
		"mean_activation": 0.18,
		"total_wrap_points": 1780,
		"qpos": q_arr,
		"activations": acts,
		"wrap_points_flat": flat_pts,
		"wrap_counts": counts,
		"joint_angles": {
			"elbow_r": 71.62,
			"shoulder_r": 5.73,
			"knee_r": 0.0,
			"ankle_r": 0.69,
			"index_mcp_r": 12.4,
		},
	}, rig)
	t.assert_true(bool(phys_res.get("ok", false)), "ingest_physics_snapshot succeeds")
	t.assert_true(bridge.anthro_loaded, "anthro_loaded becomes true on physics snapshot")
	t.assert_eq(bridge.anthro_mode, "motor_lab_wasm", "anthro_mode switches to motor_lab_wasm")
	t.assert_eq(bridge.anthro_wrap_points, 1780, "anthro_wrap_points updated to 1780")
	t.assert_near(bridge.anthro_peak_force_n, 412.5, 0.05, "anthro_peak_force_n updated")
	t.assert_near(bridge.anthro_realtime_ratio, 2.5, 0.01, "anthro_realtime_ratio updated")
	t.assert_true(bridge.anthro_all_finite, "anthro_all_finite stays true")
	t.assert_near(rig.get_current_qpos()[elbow_adr], 1.25, 1e-4, "AnthroRig qpos updated from physics snapshot")
	t.assert_near(float(bridge.last_joint_angles.get("elbow_r", 0.0)), 71.62, 0.05, "joint_angles['elbow_r'] updated")

	rig.free()
	bridge.free()


func _test_motor_lab_lifecycle_and_sidecar_guard(t: TestHarness) -> void:
	var bridge := AnthroBridge.new()
	t.tree.root.add_child(bridge)
	bridge.ensure_data_loaded()

	# Loopback-only sidecar validation
	var ok_127 := bridge.set_sidecar_url("http://127.0.0.1:8766")
	t.assert_true(bool(ok_127.get("ok", false)), "127.0.0.1 sidecar URL allowed")
	var ok_local := bridge.set_sidecar_url("http://localhost:8777")
	t.assert_true(bool(ok_local.get("ok", false)), "localhost sidecar URL allowed")
	var bad_remote := bridge.set_sidecar_url("https://evil.example.com/anthro")
	t.assert_false(bool(bad_remote.get("ok", true)), "remote host sidecar URL rejected")
	t.assert_eq(str(bad_remote.get("reason", "")), "loopback_only_enforced", "reason is loopback_only_enforced")
	var bad_lan := bridge.set_sidecar_url("http://192.168.1.42:8766")
	t.assert_false(bool(bad_lan.get("ok", true)), "LAN IP sidecar URL rejected")
	t.assert_eq(bridge.sidecar_url, "http://localhost:8777", "rejected URLs preserve prior valid loopback URL")

	# Motor Lab twitch test lifecycle (deterministic headless fallback)
	var opened := bridge.open_motor_lab("atlas-01")
	t.assert_true(bool(opened.get("ok", false)), "open_motor_lab succeeds")
	t.assert_true(bridge.motor_lab_open, "motor_lab_open == true")
	t.assert_eq(bridge.anthro_mode, "motor_lab_kinematic_fallback", "headless Motor Lab uses kinematic fallback")

	var bad_grp := bridge.set_selected_muscle_group("Not-A-Group")
	t.assert_false(bool(bad_grp.get("ok", true)), "unknown muscle group rejected")
	var ok_grp := bridge.set_selected_muscle_group("Elbow-Flexor")
	t.assert_true(bool(ok_grp.get("ok", false)), "valid Elbow-Flexor group accepted")
	t.assert_near(bridge.set_excitation(1.5), 1.0, 1e-6, "excitation clamped to 1.0")
	t.assert_near(bridge.set_excitation(0.85), 0.85, 1e-6, "excitation set to 0.85")

	var twitch := bridge.run_twitch_test(2.0)
	t.assert_true(bool(twitch.get("ok", false)), "run_twitch_test(2.0) succeeds")
	t.assert_true(bool(twitch.get("anthroAllFinite", false)), "fallback twitch stays 100% finite")
	t.assert_true(float(twitch.get("anthroPeakForceN", 0.0)) > 50.0, "fallback twitch computes realistic peak force > 50 N")
	t.assert_true(float((twitch.get("joint_angles", {}) as Dictionary).get("elbow_r", 0.0)) > 20.0, "Elbow-Flexor twitch flexes elbow_r > 20 deg")

	var reset_res := bridge.reset_stand()
	t.assert_true(bool(reset_res.get("ok", false)), "reset_stand succeeds")
	t.assert_near(bridge.anthro_peak_force_n, 0.0, 1e-4, "reset_stand zeroes peak force")

	var closed := bridge.close_motor_lab()
	t.assert_true(bool(closed.get("ok", false)), "close_motor_lab succeeds")
	t.assert_false(bridge.motor_lab_open, "motor_lab_open == false after close")
	t.assert_eq(bridge.anthro_mode, "kinematic_preview", "anthro_mode returns to kinematic_preview")

	bridge.free()


func _test_main_scene_hud_and_js_bridge_keys(t: TestHarness) -> void:
	var scene: PackedScene = ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(scene != null, "main.tscn loads cleanly")
	var main := scene.instantiate() as SettlementMain
	t.tree.root.add_child(main)

	t.assert_true(main.anthro_bridge != null, "Main wires AnthroBridge node")
	t.assert_true(main.hud != null, "Main wires HudController")

	# Check required JS bridge state keys at boot (strictly lazy!)
	var st := main.get_bridge_state()
	for k in [
		"anthroLoaded",
		"anthroMode",
		"anthroWrapPoints",
		"anthroPolicy",
		"anthroRealtimeRatio",
		"anthroPeakForceN",
		"anthroAllFinite",
		"motorLabOpen",
		"anthroState",
	]:
		t.assert_true(st.has(k), "get_bridge_state() exposes key: " + k)

	t.assert_false(bool(st["anthroLoaded"]), "anthroLoaded is false on lazy boot")
	t.assert_eq(str(st["anthroMode"]), "kinematic_preview", "anthroMode starts as kinematic_preview")
	t.assert_eq(str(st["anthroPolicy"]), "manual", "anthroPolicy starts as manual")
	t.assert_false(bool(st["motorLabOpen"]), "motorLabOpen starts false")

	# Top bar Motor Lab quick button
	var ml_btn := main.hud.find_child("QuickBtn_motor_lab", true, false) as Button
	t.assert_true(ml_btn != null, "Top bar has QuickBtn_motor_lab button")
	if ml_btn != null:
		t.assert_eq(ml_btn.text, "Motor Lab", "QuickBtn_motor_lab text is 'Motor Lab'")
		t.assert_eq(ml_btn.focus_mode, Control.FOCUS_NONE, "QuickBtn_motor_lab has FOCUS_NONE")
		_assert_pure_ascii(t, ml_btn.text, "QuickBtn_motor_lab")

	# Open Motor Lab via JS bridge method & verify HUD controls
	var open_res: Dictionary = main.invoke_bridge_method("openMotorLab", ["atlas-01"])
	t.assert_true(bool(open_res.get("ok", false)), "invoke_bridge_method('openMotorLab') succeeds")
	t.assert_eq(main.hud.get_active_panel(), "motor_lab", "openMotorLab activates motor_lab panel")
	var atlas_rv := main.get_robot_visual("atlas-01")
	t.assert_true(atlas_rv != null and atlas_rv.motor_lab_pose_override, "Atlas-01 enables motor_lab_pose_override while Motor Lab is open")

	var grp_opt := main.hud.find_child("MotorLabMuscleGroupOption", true, false) as OptionButton
	var pol_opt := main.hud.find_child("MotorLabPolicyOption", true, false) as OptionButton
	var warn_panel := main.hud.find_child("MotorLabPolicyWarningPanel", true, false) as PanelContainer
	var warn_lbl := main.hud.find_child("MotorLabPolicyWarningLabel", true, false) as Label
	t.assert_true(grp_opt != null, "MotorLabMuscleGroupOption exists")
	t.assert_true(pol_opt != null, "MotorLabPolicyOption exists")
	t.assert_true(warn_panel != null and warn_lbl != null, "MotorLabPolicyWarningPanel & Label exist")
	if grp_opt != null:
		t.assert_eq(grp_opt.item_count, 24, "MotorLabMuscleGroupOption lists all 24 muscle groups")
	if pol_opt != null:
		t.assert_eq(pol_opt.item_count, 2, "MotorLabPolicyOption lists manual + smoke_untrained")
	if warn_panel != null:
		t.assert_false(warn_panel.visible, "warning banner hidden when manual policy selected")

	# Select smoke_untrained policy -> unmistakable pure-ASCII warning banner becomes visible
	var pol_res: Dictionary = main.invoke_bridge_method("setAnthroPolicy", ["smoke_untrained"])
	t.assert_true(bool(pol_res.get("ok", false)), "setAnthroPolicy('smoke_untrained') succeeds")
	if warn_panel != null and warn_lbl != null:
		t.assert_true(warn_panel.visible, "warning banner visible when smoke_untrained selected")
		t.assert_eq(warn_lbl.text, AnthroBridge.SMOKE_POLICY_WARNING, "warning banner matches exact disclaimer")
		_assert_pure_ascii(t, warn_lbl.text, "MotorLabPolicyWarningLabel")

	# Run twitch test via JS bridge
	main.invoke_bridge_method("setAnthroPolicy", ["manual"])
	var tw_res: Dictionary = main.invoke_bridge_method("runMotorLabTwitch", ["Elbow-Flexor", 0.85, 2.0])
	t.assert_true(bool(tw_res.get("ok", false)), "runMotorLabTwitch succeeds")
	var st_after := main.get_bridge_state()
	t.assert_true(bool(st_after["anthroAllFinite"]), "anthroAllFinite true after twitch")
	t.assert_true(float(st_after["anthroPeakForceN"]) > 50.0, "anthroPeakForceN > 50 N after Elbow-Flexor twitch")

	# Camera close-up preset helper hides player while inspecting and restores on reset
	var cam_hand: Dictionary = main.invoke_bridge_method("focusAnthroCamera", ["atlas-01", "hand_r"])
	t.assert_true(bool(cam_hand.get("ok", false)), "focusAnthroCamera('atlas-01', 'hand_r') succeeds")
	t.assert_false(main.player.visible, "focusAnthroCamera hides player mesh during inspection")
	var cam_rst: Dictionary = main.invoke_bridge_method("focusAnthroCamera", ["atlas-01", "reset"])
	t.assert_true(bool(cam_rst.get("ok", false)), "focusAnthroCamera('atlas-01', 'reset') succeeds")
	t.assert_true(main.player.visible, "focusAnthroCamera('reset') restores player mesh visibility")

	# Verify WebGL 2 batched ArrayMesh tube builder produces CW outward winding & exact colors
	var seg_buf := PackedFloat32Array()
	seg_buf.resize(32)
	var col_a := Color(0.95, 0.42, 0.14, 1.0)
	var col_b := Color(0.84, 0.88, 0.93, 1.0)
	AnthroRig._write_segment_to_buffer(seg_buf, 0, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.30, 0.0), 0.008, col_a)
	AnthroRig._write_segment_to_buffer(seg_buf, 16, Vector3(0.1, 0.2, -0.1), Vector3(0.2, 0.5, 0.0), 0.004, col_b)
	var batch_mesh := AnthroRig.build_batched_tubes_mesh_into(null, seg_buf, 2, 4)
	t.assert_eq(batch_mesh.get_surface_count(), 1, "build_batched_tubes_mesh_into produces 1 draw-call surface")
	var arrs := batch_mesh.surface_get_arrays(0)
	var b_verts: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX]
	var b_norms: PackedVector3Array = arrs[Mesh.ARRAY_NORMAL]
	var b_cols: PackedColorArray = arrs[Mesh.ARRAY_COLOR]
	var b_idxs: PackedInt32Array = arrs[Mesh.ARRAY_INDEX]
	t.assert_eq(b_verts.size(), 16, "2 4-sided tubes have 16 vertices")
	t.assert_eq(b_idxs.size(), 48, "2 4-sided tubes have 48 indices (16 tris)")
	t.assert_near(b_cols[0].r, col_a.r, 0.005, "segment 0 vertex color matches activation color (8-bit UNORM)")
	t.assert_near(b_cols[8].b, col_b.b, 0.005, "segment 1 vertex color matches tendon color (8-bit UNORM)")
	var cw_ok := true
	for ti in range(0, b_idxs.size(), 3):
		var v0 := b_verts[b_idxs[ti]]
		var v1 := b_verts[b_idxs[ti + 1]]
		var v2 := b_verts[b_idxs[ti + 2]]
		var avgn := (b_norms[b_idxs[ti]] + b_norms[b_idxs[ti + 1]] + b_norms[b_idxs[ti + 2]]).normalized()
		if Plane(v0, v1, v2).normal.dot(avgn) <= 0.0:
			cw_ok = false
			break
	t.assert_true(cw_ok, "build_batched_tubes_mesh_into has 100% Godot CW outward triangle winding")

	# Close Motor Lab -> override released cleanly
	var close_res: Dictionary = main.invoke_bridge_method("closeMotorLab", [])
	t.assert_true(bool(close_res.get("ok", false)), "closeMotorLab succeeds")
	t.assert_false(bool(main.get_bridge_state()["motorLabOpen"]), "motorLabOpen false after closeMotorLab")
	t.assert_true(atlas_rv != null and not atlas_rv.motor_lab_pose_override, "Atlas-01 releases motor_lab_pose_override on close")

	# Verify Workshop Anthro Mode status label switches when exact wrapping is active
	main.hud.open_panel("workshop")
	var ws_mode_lbl := main.hud.find_child("WorkshopAnthroModeLabel", true, false) as Label
	t.assert_true(ws_mode_lbl != null, "WorkshopAnthroModeLabel exists")
	if ws_mode_lbl != null:
		t.assert_eq(ws_mode_lbl.text, "Anthro Mode: Kinematic Preview", "Workshop label shows Kinematic Preview when inactive")
		main.anthro_bridge.anthro_mode = "wasm_exact_tendons"
		main.hud.refresh_hud()
		t.assert_eq(ws_mode_lbl.text, "Anthro Mode: MuJoCo Exact Tendons", "Workshop label updates to MuJoCo Exact Tendons when active")
		main.anthro_bridge.anthro_mode = "kinematic_preview"
		main.hud.refresh_hud()

	main.free()
