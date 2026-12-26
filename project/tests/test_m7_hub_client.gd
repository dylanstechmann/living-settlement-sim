extends RefCounted


class MockHubTransport:
	extends RefCounted

	var requests: Array[Dictionary] = []
	var responses: Dictionary = {}
	var ws_connected: bool = false
	var ws_connect_count: int = 0
	var ws_disconnect_count: int = 0

	func set_response(method: String, path: String, resp: Dictionary) -> void:
		responses["%s %s" % [method.to_upper(), path]] = resp.duplicate(true)

	func request(method: String, path: String, body: Variant, headers: Dictionary) -> Dictionary:
		var m := method.to_upper()
		requests.append({
			"method": m,
			"path": path,
			"body": body,
			"has_auth": headers.has("Authorization"),
		})
		var key := "%s %s" % [m, path]
		if responses.has(key):
			return (responses[key] as Dictionary).duplicate(true)
		return {"ok": false, "status": 404, "data": {"error": "not_found"}, "error": "not_found"}

	func connect_ws(_ws_path: String, _headers: Dictionary) -> bool:
		ws_connected = true
		ws_connect_count += 1
		return true

	func disconnect_ws() -> void:
		ws_connected = false
		ws_disconnect_count += 1


func run(t: TestHarness) -> void:
	_test_offline_static_detection_and_hints(t)
	_test_native_hub_cfg_loopback_validation(t)
	_test_mock_rest_ws_lifecycle_and_backoff(t)
	_test_live_data_overlay_and_anthro_hot_reload(t)
	_test_versioned_hub_save_sync_and_offline_fallback(t)
	_test_zone_lookup_all_17_repos_and_main_scene_integration(t)


func _assert_pure_ascii(t: TestHarness, text: String, label: String) -> void:
	var bytes := text.to_utf8_buffer()
	var ok := true
	for b in bytes:
		if b > 127:
			ok = false
			break
	t.assert_true(ok, "%s must be pure ASCII: %s" % [label, text])


func _test_offline_static_detection_and_hints(t: TestHarness) -> void:
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()

	var missing_cfg := "user://test_nonexistent_hub_m7.cfg"
	if FileAccess.file_exists(missing_cfg):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(missing_cfg))

	var state := hub.detect_and_connect(missing_cfg)
	t.assert_eq(state, "offline_static", "absent hub.cfg stays offline_static")
	t.assert_eq(hub.connection_state, "offline_static", "connection_state == offline_static")
	t.assert_false(hub.authenticated, "authenticated == false when offline_static")
	t.assert_eq(hub.role, "", "role is empty when offline_static")
	t.assert_eq(hub.last_error, "", "zero error on clean offline_static boot")
	t.assert_eq(
		HubClient.OFFLINE_WORKBENCH_HINT,
		"Run the local hub to open live workbenches",
		"offline workbench hint matches expected text"
	)
	t.assert_eq(
		HubClient.LOCAL_HUB_QUICKSTART_CMD,
		"uv run hub/settlement_hub.py --workspace .. --open",
		"quickstart command matches expected text"
	)
	_assert_pure_ascii(t, HubClient.OFFLINE_WORKBENCH_HINT, "OFFLINE_WORKBENCH_HINT")
	_assert_pure_ascii(t, HubClient.LOCAL_HUB_QUICKSTART_CMD, "LOCAL_HUB_QUICKSTART_CMD")

	var snap := hub.get_hub_snapshot()
	t.assert_eq(str(snap.get("connection_state", "")), "offline_static", "snapshot reports offline_static")
	t.assert_eq(int(snap.get("repo_count", -1)), 0, "offline_static reports 0 live repos")
	t.assert_eq(int(snap.get("catalog_repo_count", 0)), 17, "offline_static retains all 17 static catalog repos")

	hub.free()


func _test_native_hub_cfg_loopback_validation(t: TestHarness) -> void:
	# Direct URL validation
	t.assert_true(HubClient.is_loopback_url("http://127.0.0.1:8700"), "127.0.0.1 is loopback")
	t.assert_true(HubClient.is_loopback_url("http://localhost:8700"), "localhost is loopback")
	t.assert_true(HubClient.is_loopback_url("http://[::1]:8700"), "[::1] is loopback")
	t.assert_false(HubClient.is_loopback_url("http://192.168.1.50:8700"), "LAN IP rejected as loopback")
	t.assert_false(HubClient.is_loopback_url("https://evil.example:8700"), "external domain rejected as loopback")
	t.assert_false(HubClient.is_loopback_url("http://user:pass@127.0.0.1:8700"), "embedded credentials rejected")
	t.assert_false(HubClient.is_loopback_url("ftp://127.0.0.1:8700"), "non-http scheme rejected")
	t.assert_false(HubClient.is_loopback_url("http://192.168.1.50?evil=1"), "LAN URL with query delimiter rejected as loopback")
	t.assert_false(HubClient.is_loopback_url("http://192.168.1.50#frag"), "LAN URL with fragment delimiter rejected as loopback")
	t.assert_false(HubClient.is_loopback_url("http://127.0.0.1:+8700"), "signed port +8700 rejected")
	t.assert_false(HubClient.is_loopback_url("http://[127.0.0.1]:8700"), "bracketed IPv4 rejected as invalid IPv6")
	t.assert_false(HubClient.is_loopback_url("http://127.0.0.1\\evil.example:8700"), "backslash in URL rejected")
	t.assert_false(HubClient.is_loopback_url("http://127.0.0.1:8700:99"), "multiple colons outside brackets rejected")
	t.assert_true(HubClient.is_loopback_url("http://127.0.0.1?ok=1"), "loopback URL with query delimiter accepted")
	t.assert_true(HubClient.is_loopback_url("http://127.0.0.1#frag"), "loopback URL with fragment delimiter accepted")

	var v_lan_query := HubClient.validate_hub_url("http://192.168.1.50?evil=1", false)
	t.assert_false(bool(v_lan_query.get("ok", true)), "LAN URL with ? query denied when allow_lan=false")
	t.assert_eq(str(v_lan_query.get("reason", "")), "loopback_only_enforced", "LAN ? query hits loopback_only_enforced")

	var v_bad_port := HubClient.validate_hub_url("http://127.0.0.1:+8700", true)
	t.assert_false(bool(v_bad_port.get("ok", true)), "signed port +8700 rejected even with allow_lan=true")
	t.assert_eq(str(v_bad_port.get("reason", "")), "invalid_port", "signed port reports invalid_port")

	var v_bad_v6 := HubClient.validate_hub_url("http://[127.0.0.1]:8700", true)
	t.assert_false(bool(v_bad_v6.get("ok", true)), "bracketed IPv4 rejected even with allow_lan=true")
	t.assert_eq(str(v_bad_v6.get("reason", "")), "invalid_ipv6_host", "bracketed IPv4 reports invalid_ipv6_host")

	var v_lan_denied := HubClient.validate_hub_url("http://192.168.1.50:8700", false)
	t.assert_false(bool(v_lan_denied.get("ok", true)), "LAN URL denied when allow_lan=false")
	t.assert_eq(str(v_lan_denied.get("reason", "")), "loopback_only_enforced", "exact loopback refusal reason")

	var v_lan_ok := HubClient.validate_hub_url("http://192.168.1.50:8700", true)
	t.assert_true(bool(v_lan_ok.get("ok", false)), "LAN URL allowed when allow_lan=true")

	t.assert_true(HubClient.validate_shell_open_url("http://127.0.0.1:8703/", "", false), "shell_open allows loopback lab URL")
	t.assert_false(HubClient.validate_shell_open_url("https://evil.example/", "", false), "shell_open blocks external URL")
	t.assert_true(
		HubClient.validate_shell_open_url("http://192.168.1.50:8703/", "http://192.168.1.50:8700", true),
		"shell_open allows matching LAN host when allow_lan=true"
	)
	t.assert_false(
		HubClient.validate_shell_open_url("http://192.168.1.99:8703/", "http://192.168.1.50:8700", true),
		"shell_open rejects mismatched LAN host even when allow_lan=true"
	)

	# ConfigFile round-trip: non-loopback rejected unless allow_lan=true
	var bad_cfg_path := "user://test_m7_bad_hub.cfg"
	var bad_cfg := ConfigFile.new()
	bad_cfg.set_value("hub", "enabled", true)
	bad_cfg.set_value("hub", "url", "http://10.0.0.25:8700")
	bad_cfg.set_value("hub", "token", "dummy-local-test-token")
	bad_cfg.set_value("hub", "allow_lan", false)
	t.assert_eq(bad_cfg.save(bad_cfg_path), OK, "saved temporary bad hub.cfg")

	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()
	var parsed_bad := hub.load_native_config(bad_cfg_path)
	t.assert_false(bool(parsed_bad.get("ok", true)), "load_native_config rejects non-loopback without allow_lan")
	t.assert_eq(str(parsed_bad.get("reason", "")), "loopback_only_enforced", "load_native_config reports loopback_only_enforced")

	var st_bad := hub.detect_and_connect(bad_cfg_path)
	t.assert_eq(st_bad, "offline_static", "detect_and_connect stays offline_static on rejected LAN URL")
	t.assert_eq(hub.last_error, "loopback_only_enforced", "last_error records loopback_only_enforced")

	# ConfigFile with allow_lan=true & valid loopback
	bad_cfg.set_value("hub", "allow_lan", true)
	t.assert_eq(bad_cfg.save(bad_cfg_path), OK, "updated temporary hub.cfg with allow_lan=true")
	var parsed_lan := hub.load_native_config(bad_cfg_path)
	t.assert_true(bool(parsed_lan.get("ok", false)), "load_native_config accepts LAN URL when allow_lan=true")
	t.assert_eq(str(parsed_lan.get("base_url", "")), "http://10.0.0.25:8700", "normalized LAN base_url")

	# Clean up temporary cfg file
	DirAccess.remove_absolute(ProjectSettings.globalize_path(bad_cfg_path))
	hub.free()


func _test_mock_rest_ws_lifecycle_and_backoff(t: TestHarness) -> void:
	var transport := MockHubTransport.new()
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()
	hub.set_transport(transport)

	# Signal capture counters
	var sig_counts := {
		"conn": 0,
		"repos": 0,
		"repo_upd": 0,
		"attn": 0,
		"act": 0,
		"merge": 0,
		"feeds": 0,
		"anthro": 0,
	}
	var last_conn := {"state": "", "role": ""}
	hub.connection_changed.connect(func(st: String, rl: String) -> void:
		sig_counts["conn"] += 1
		last_conn["state"] = st
		last_conn["role"] = rl
	)
	hub.repos_updated.connect(func(_r: Dictionary) -> void: sig_counts["repos"] += 1)
	hub.repo_updated.connect(func(_id: String, _d: Dictionary) -> void: sig_counts["repo_upd"] += 1)
	hub.repo_needs_attention.connect(func(_id: String, _d: Dictionary) -> void: sig_counts["attn"] += 1)
	hub.action_completed.connect(func(_id: String, _res: Dictionary) -> void: sig_counts["act"] += 1)
	hub.repo_merged.connect(func(_id: String, _res: Dictionary) -> void: sig_counts["merge"] += 1)
	hub.feeds_updated.connect(func(_f: Dictionary) -> void: sig_counts["feeds"] += 1)
	hub.anthro_model_updated.connect(func(_p: Dictionary) -> void: sig_counts["anthro"] += 1)

	# 1. Initial unauthenticated status
	transport.set_response("GET", "/api/auth/status", {
		"ok": true,
		"status": 200,
		"data": {"authenticated": false, "role": null, "spectators_enabled": false, "push_enabled": false},
	})
	var st0 := hub.detect_and_connect()
	t.assert_eq(st0, "unauthenticated", "detect_and_connect transitions to unauthenticated")
	t.assert_false(hub.authenticated, "unauthenticated before login")

	# 2. Login with token -> connects, fetches repos & feeds, opens WS
	var repo_demo := {
		"id": "demo-lab",
		"title": "Demo Lab",
		"zone_id": "robot_workshop",
		"ui_kind": "static",
		"effective_ui_kind": "static",
		"hub_port": 8701,
		"lab_url": "http://127.0.0.1:8701/",
		"terminal_url": "/term/demo-lab",
		"files_url": "/files/demo-lab",
		"user_branch": "main",
		"user_head": "1111111122222222333333334444444455555555",
		"sim_head": "1111111122222222333333334444444455555555",
		"user_dirty": false,
		"ahead": 0,
		"behind": 0,
		"sync_state": "synced",
		"actions": [{"id": "probe", "label": "Run Probe"}],
	}
	transport.set_response("POST", "/api/auth/login", {
		"ok": true,
		"status": 200,
		"data": {"authenticated": true, "role": "owner"},
	})
	transport.set_response("GET", "/api/repos", {
		"ok": true,
		"status": 200,
		"data": {"repos": [repo_demo]},
	})
	transport.set_response("GET", "/api/feeds", {
		"ok": true,
		"status": 200,
		"data": {
			"repos": {
				"demo-lab": {
					"repo_id": "demo-lab",
					"verified_anchors": {"fl_recommended_battery_kwh": 160.0},
				}
			},
			"verified_anchors": {"fl_recommended_battery_kwh": 160.0},
		},
	})

	var login_res := hub.login_with_token("test-owner-token-value")
	t.assert_true(bool(login_res.get("ok", false)), "login_with_token succeeds with mock transport")
	t.assert_eq(hub.connection_state, "connected", "connection_state == connected after login")
	t.assert_eq(hub.role, "owner", "role == owner after login")
	t.assert_true(transport.ws_connected, "WS transport connected after login")
	t.assert_eq(hub.repos_by_id.size(), 1, "live repos populated from /api/repos")
	t.assert_gt(float(sig_counts["repos"]), 0.0, "repos_updated signal emitted")
	t.assert_gt(float(sig_counts["feeds"]), 0.0, "feeds_updated signal emitted")

	# 3. REST actions, commit-session, merge (success + 409 conflict), start/stop lab
	var repo_ahead := repo_demo.duplicate(true)
	repo_ahead["ahead"] = 1
	repo_ahead["sync_state"] = "ahead"
	repo_ahead["sim_head"] = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	transport.set_response("POST", "/api/repos/demo-lab/actions/probe", {
		"ok": true,
		"status": 200,
		"data": {"run": {"status": "succeeded", "exit_code": 0}, "stdout": "PROBE_OK\n", "repo": repo_ahead},
	})
	var act_res := hub.trigger_action("demo-lab", "probe", {})
	t.assert_true(bool(act_res.get("ok", false)), "trigger_action succeeds")
	t.assert_eq(int(hub.get_repo("demo-lab").get("ahead", 0)), 1, "trigger_action updates repo ahead count")
	t.assert_eq(int(sig_counts["act"]), 1, "action_completed signal emitted")

	transport.set_response("POST", "/api/repos/demo-lab/commit-session", {
		"ok": true,
		"status": 201,
		"data": {"session": {"session_id": "s1", "summary": "Checked"}, "repo": repo_ahead},
	})
	var cs_res := hub.commit_session("demo-lab", "Checked", "Notes", {"fps": 60})
	t.assert_true(bool(cs_res.get("ok", false)), "commit_session succeeds")

	transport.set_response("POST", "/api/repos/demo-lab/merge", {
		"ok": false,
		"status": 409,
		"data": {"error": "user_checkout_dirty", "detail": "checkout dirty"},
		"error": "user_checkout_dirty",
	})
	var merge_409 := hub.merge_repo("demo-lab", false)
	t.assert_false(bool(merge_409.get("ok", true)), "409 dirty checkout merge refused cleanly")
	t.assert_eq(int(merge_409.get("status", 0)), 409, "409 status propagated")
	t.assert_eq(str(merge_409.get("error", "")), "user_checkout_dirty", "409 error reason propagated")

	transport.set_response("POST", "/api/repos/demo-lab/merge", {
		"ok": true,
		"status": 200,
		"data": {"merged": true, "pushed": false, "merge_commit": "bbbbbbbb", "repo": repo_demo},
	})
	var merge_ok := hub.merge_repo("demo-lab", false)
	t.assert_true(bool(merge_ok.get("ok", false)), "merge_repo succeeds when clean")
	t.assert_eq(int(sig_counts["merge"]), 1, "repo_merged signal emitted")

	transport.set_response("POST", "/api/repos/demo-lab/lab/start", {
		"ok": true,
		"status": 200,
		"data": {"repo_id": "demo-lab", "running": true, "effective_ui_kind": "static"},
	})
	transport.set_response("POST", "/api/repos/demo-lab/lab/stop", {
		"ok": true,
		"status": 200,
		"data": {"repo_id": "demo-lab", "running": false, "effective_ui_kind": "static"},
	})
	t.assert_true(bool(hub.start_lab("demo-lab").get("ok", false)), "start_lab succeeds")
	t.assert_true(bool(hub.get_repo("demo-lab").get("running", false)), "start_lab updates running=true")
	t.assert_true(bool(hub.stop_lab("demo-lab").get("ok", false)), "stop_lab succeeds")
	t.assert_false(bool(hub.get_repo("demo-lab").get("running", true)), "stop_lab updates running=false")

	# 4. WebSocket events: hub.hello, repo.updated, repo.needs_attention, repo.action_completed, repo.merged, anthro.model_updated
	hub.inject_ws_event({"type": "hub.hello", "role": "owner", "repos": [repo_demo]})
	t.assert_eq(hub.last_event_type, "hub.hello", "hub.hello tracked")

	var repo_u := repo_demo.duplicate(true)
	repo_u["user_head"] = "9999999988888888777777776666666655555555"
	hub.inject_ws_event({"type": "repo.updated", "repo_id": "demo-lab", "repo": repo_u})
	t.assert_eq(str(hub.get_repo("demo-lab").get("user_head", "")).left(8), "99999999", "repo.updated updates user_head")
	t.assert_gt(float(sig_counts["repo_upd"]), 0.0, "repo_updated signal emitted")

	var repo_attn := repo_u.duplicate(true)
	repo_attn["sync_state"] = "needs_attention"
	hub.inject_ws_event({
		"type": "repo.needs_attention",
		"repo_id": "demo-lab",
		"reason": "rebase_conflict",
		"error": "conflict",
		"repo": repo_attn,
	})
	t.assert_eq(str(hub.get_repo("demo-lab").get("sync_state", "")), "needs_attention", "needs_attention updates sync_state")
	t.assert_eq(int(sig_counts["attn"]), 1, "repo_needs_attention signal emitted")

	hub.inject_ws_event({"type": "repo.action_completed", "repo_id": "demo-lab", "action_id": "probe", "run": {"status": "succeeded"}})
	t.assert_eq(int(sig_counts["act"]), 2, "WS repo.action_completed emits action_completed")

	hub.inject_ws_event({"type": "repo.merged", "repo_id": "demo-lab", "merge_commit": "cccccccc"})
	t.assert_eq(int(sig_counts["merge"]), 2, "WS repo.merged emits repo_merged")

	var fake_digest := "a".repeat(64)
	hub.inject_ws_event({"type": "anthro.model_updated", "repo_id": "humanoid-robotics", "anthro_digest": fake_digest, "policies": []})
	t.assert_eq(int(sig_counts["anthro"]), 1, "WS anthro.model_updated emits signal")

	# 5. Exponential reconnect backoff schedule & cap (1.0, 2.0, 4.0, 8.0, 15.0)
	var expected_backoff := [1.0, 2.0, 4.0, 8.0, 15.0, 15.0, 15.0]
	for idx in range(expected_backoff.size()):
		t.assert_near(
			hub.compute_backoff_sec(idx),
			expected_backoff[idx],
			1e-6,
			"compute_backoff_sec(%d) == %.1f" % [idx, expected_backoff[idx]]
		)

	var d0 := hub.simulate_ws_disconnect("drop_1")
	var d1 := hub.simulate_ws_disconnect("drop_2")
	var d2 := hub.simulate_ws_disconnect("drop_3")
	var d3 := hub.simulate_ws_disconnect("drop_4")
	var d4 := hub.simulate_ws_disconnect("drop_5")
	var d5 := hub.simulate_ws_disconnect("drop_6")
	t.assert_near(d0, 1.0, 1e-6, "disconnect 0 backoff == 1.0s")
	t.assert_near(d1, 2.0, 1e-6, "disconnect 1 backoff == 2.0s")
	t.assert_near(d2, 4.0, 1e-6, "disconnect 2 backoff == 4.0s")
	t.assert_near(d3, 8.0, 1e-6, "disconnect 3 backoff == 8.0s")
	t.assert_near(d4, 15.0, 1e-6, "disconnect 4 backoff == 15.0s")
	t.assert_near(d5, 15.0, 1e-6, "disconnect 5 backoff capped at 15.0s")
	t.assert_eq(hub.connection_state, "reconnecting", "connection_state == reconnecting after WS drop")

	# Reconnect resets backoff
	hub.inject_ws_event({"type": "hub.hello", "role": "owner", "repos": [repo_demo]})
	t.assert_eq(hub.connection_state, "connected", "hub.hello restores connected state")
	t.assert_eq(hub.reconnect_attempt, 0, "hub.hello resets reconnect_attempt to 0")

	# 6. Logout clears feeds_by_id, live_overlay, and anthro_bridge live metadata cleanly
	var ab := AnthroBridge.new()
	t.tree.root.add_child(ab)
	ab.ensure_data_loaded()
	hub.anthro_bridge = ab
	hub.refresh_all()
	var live_digest := "e".repeat(64)
	hub.inject_ws_event({
		"type": "anthro.model_updated",
		"repo_id": "humanoid-robotics",
		"anthro_digest": live_digest,
		"policies": [],
	})
	t.assert_gt(float(hub.feeds_by_id.size()), 0.0, "feeds_by_id populated before logout")
	t.assert_gt(float(hub.live_overlay.get_live_anchor_count()), 0.0, "live_overlay active before logout")
	t.assert_near(float(hub.live_overlay.get_anchor("fl_recommended_battery_kwh", 0.0)), 160.0, 1e-4, "live anchor overrides baseline before logout")
	t.assert_eq(ab.live_anthro_digest, live_digest, "anthro_bridge live digest set before logout")

	transport.set_response("POST", "/api/auth/logout", {"ok": true, "status": 200, "data": {"ok": true}})
	hub.logout()
	t.assert_eq(hub.connection_state, "unauthenticated", "logout transitions to unauthenticated")
	t.assert_true(hub.feeds_by_id.is_empty(), "logout clears feeds_by_id")
	t.assert_eq(hub.live_overlay.get_live_anchor_count(), 0, "logout clears live_overlay anchors")
	t.assert_near(float(hub.live_overlay.get_anchor("fl_recommended_battery_kwh", 0.0)), 140.0, 1e-4, "logout restores immutable baseline anchor")
	t.assert_eq(ab.live_anthro_digest, "", "logout clears anthro_bridge live metadata")

	ab.free()
	hub.free()


func _test_live_data_overlay_and_anthro_hot_reload(t: TestHarness) -> void:
	# 1. Real catalog.json baseline anchors + reversible live overlay merge
	var overlay := LiveDataOverlay.new()
	var base_anchors := overlay.get_baseline_anchors()
	t.assert_gt(float(base_anchors.size()), 20.0, "LiveDataOverlay loads verified_anchors from res://data/catalog.json")
	var base_batt := float(overlay.get_anchor("fl_recommended_battery_kwh", 0.0))
	t.assert_near(base_batt, 140.0, 1e-4, "baseline fl_recommended_battery_kwh == 140.0")
	t.assert_false(overlay.is_anchor_live("fl_recommended_battery_kwh"), "baseline anchor is not live initially")
	t.assert_eq(overlay.get_live_anchor_count(), 0, "zero live anchors initially")

	var live_cnt := overlay.apply_feeds({
		"repos": {
			"rural-florida-agriculture": {
				"repo_id": "rural-florida-agriculture",
				"verified_anchors": {
					"fl_recommended_battery_kwh": 175.5,
					"bad_nan_ignored": NAN,
				},
			},
			"open-construction-equipment": {
				"repo_id": "open-construction-equipment",
				"verified_anchors": {
					"oce_fab_hours_per_week": 92.25,
				},
			},
		}
	})
	t.assert_eq(live_cnt, 2, "apply_feeds applies 2 valid live anchors and ignores NaN")
	t.assert_true(overlay.is_anchor_live("fl_recommended_battery_kwh"), "overridden anchor marked live")
	t.assert_near(float(overlay.get_anchor("fl_recommended_battery_kwh", 0.0)), 175.5, 1e-4, "live anchor overrides value")
	t.assert_near(float(overlay.get_baseline_anchor("fl_recommended_battery_kwh", 0.0)), 140.0, 1e-4, "immutable baseline preserved")
	t.assert_eq(overlay.get_anchor_source("fl_recommended_battery_kwh"), "rural-florida-agriculture", "anchor source tracks repo_id")
	t.assert_false(overlay.is_anchor_live("bad_nan_ignored"), "NaN anchor value rejected")

	# Single-repo feed replacement reverts removed keys from that repo cleanly
	overlay.apply_repo_feed("rural-florida-agriculture", {
		"repo_id": "rural-florida-agriculture",
		"verified_anchors": {"fl_generator_kw": 30.0},
	})
	t.assert_false(overlay.is_anchor_live("fl_recommended_battery_kwh"), "removed key from repo reverts to baseline")
	t.assert_near(float(overlay.get_anchor("fl_recommended_battery_kwh", 0.0)), 140.0, 1e-4, "reverted key equals exact baseline")
	t.assert_true(overlay.is_anchor_live("fl_generator_kw"), "new repo key is live")
	t.assert_true(overlay.is_anchor_live("oce_fab_hours_per_week"), "other repo key stays live")

	# clear_overlays restores 100% exact baseline
	overlay.clear_overlays()
	t.assert_eq(overlay.get_live_anchor_count(), 0, "clear_overlays drops all live anchors")
	var eff_after := overlay.get_effective_anchors()
	t.assert_eq(eff_after.size(), base_anchors.size(), "effective anchor count matches baseline exactly")
	for k in base_anchors.keys():
		t.assert_eq(eff_after[k], base_anchors[k], "baseline anchor %s restored identically" % str(k))

	# 2. AnthroBridge hot-reload hook validation (same-origin relative URL + 64-hex SHA-256)
	var ab := AnthroBridge.new()
	t.tree.root.add_child(ab)
	ab.ensure_data_loaded()

	t.assert_true(
		AnthroBridge.is_valid_live_anthro_url("/files/humanoid-robotics/robots/anthro-01/model/anthro01_physics.xml?raw=1"),
		"same-origin /files/humanoid-robotics/...?raw=1 accepted"
	)
	t.assert_false(
		AnthroBridge.is_valid_live_anthro_url("https://evil.example/files/humanoid-robotics/a.xml?raw=1"),
		"external URL rejected"
	)
	t.assert_false(
		AnthroBridge.is_valid_live_anthro_url("/files/humanoid-robotics/../../etc/passwd?raw=1"),
		"path traversal rejected"
	)
	t.assert_false(
		AnthroBridge.is_valid_live_anthro_url("/files/other-repo/model.xml?raw=1"),
		"other repo prefix rejected"
	)
	t.assert_false(
		AnthroBridge.is_valid_live_anthro_url("/files/humanoid-robotics/model.xml"),
		"missing ?raw=1 rejected"
	)

	var bad_url_res := ab.apply_live_anthro_update({
		"physics_xml_url": "https://evil.example/model.xml?raw=1",
		"physics_xml_sha256": "b".repeat(64),
	})
	t.assert_false(bool(bad_url_res.get("ok", true)), "apply_live_anthro_update rejects external URL")
	t.assert_eq(str(bad_url_res.get("reason", "")), "invalid_live_anthro_url", "exact invalid_live_anthro_url reason")

	var bad_sha_res := ab.apply_live_anthro_update({
		"physics_xml_url": "/files/humanoid-robotics/robots/anthro-01/model/anthro01_physics.xml?raw=1",
		"physics_xml_sha256": "not-a-valid-sha256",
	})
	t.assert_false(bool(bad_sha_res.get("ok", true)), "apply_live_anthro_update rejects malformed SHA-256")
	t.assert_eq(str(bad_sha_res.get("reason", "")), "invalid_physics_sha256", "exact invalid_physics_sha256 reason")

	var valid_sha := "c".repeat(64)
	var valid_digest := "d".repeat(64)
	var ok_upd := ab.apply_live_anthro_update({
		"anthro_digest": valid_digest,
		"policies": [
			{
				"name": "walk_v2",
				"task": "walk",
				"quality": "trained",
				"rel_path": "robots/anthro-01/policies/walk_v2.json",
				"sha256": "e".repeat(64),
			}
		],
		"file_digests": {
			"robots/anthro-01/model/anthro01_physics.xml": valid_sha,
		},
	})
	t.assert_true(bool(ok_upd.get("ok", false)), "valid live Anthro update succeeds")
	t.assert_true(bool(ok_upd.get("digest_changed", false)), "digest_changed == true on new digest")
	t.assert_eq(ab.live_anthro_digest, valid_digest, "live_anthro_digest stored")
	t.assert_eq(ab.live_policies.size(), 1, "live_policies updated")
	t.assert_eq(
		ab.live_physics_xml_url,
		"/files/humanoid-robotics/robots/anthro-01/model/anthro01_physics.xml?raw=1",
		"derived same-origin live physics XML URL"
	)
	t.assert_eq(ab.live_physics_sha256, valid_sha, "derived live physics SHA-256 stored")
	t.assert_false(bool(ok_upd.get("reloaded", true)), "headless/offline gracefully skips worker reload")

	ab.free()


func _test_versioned_hub_save_sync_and_offline_fallback(t: TestHarness) -> void:
	var transport := MockHubTransport.new()
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()
	hub.set_transport(transport)

	var sync_events: Array[Dictionary] = []
	hub.save_sync_completed.connect(func(slot: String, ok: bool, info: Dictionary) -> void:
		sync_events.append({"slot": slot, "ok": ok, "info": info})
	)

	# Offline save_slot_to_hub gracefully reports local_only without erroring
	var off_res := hub.save_slot_to_hub("slot1", {"day": 1})
	t.assert_false(bool(off_res.get("ok", true)), "save_slot_to_hub does not sync when disconnected")
	t.assert_true(bool(off_res.get("local_only", false)), "save_slot_to_hub marks local_only when offline")

	# Invalid slot rejected
	var bad_slot := hub.save_slot_to_hub("../escape", {"day": 1})
	t.assert_false(bool(bad_slot.get("ok", true)), "invalid slot name rejected")

	# Connect as owner
	transport.set_response("POST", "/api/auth/login", {
		"ok": true,
		"status": 200,
		"data": {"authenticated": true, "role": "owner"},
	})
	transport.set_response("GET", "/api/repos", {"ok": true, "status": 200, "data": {"repos": []}})
	transport.set_response("GET", "/api/feeds", {"ok": true, "status": 200, "data": {"repos": {}, "verified_anchors": {}}})
	hub.login_with_token("owner-token-mock")

	transport.set_response("PUT", "/api/saves/slot1", {
		"ok": true,
		"status": 200,
		"data": {"slot": "slot1", "version": 3, "sha256": "f".repeat(64), "size_bytes": 42},
	})
	var sim := SettlementSim.new()
	var save_res := hub.save_slot_to_hub("slot1", sim.to_save_dict())
	t.assert_true(bool(save_res.get("ok", false)), "owner save_slot_to_hub succeeds")
	t.assert_eq(int(save_res.get("version", 0)), 3, "versioned save response captured")
	t.assert_true(sync_events.size() >= 2 and bool(sync_events[sync_events.size() - 1]["ok"]), "save_sync_completed emitted ok=true")

	transport.set_response("GET", "/api/saves/slot1?version=3", {
		"ok": true,
		"status": 200,
		"data": {"slot": "slot1", "version": 3, "data": {"schema": SettlementSim.SAVE_SCHEMA}},
	})
	var load_res := hub.load_slot_from_hub("slot1", 3)
	t.assert_true(bool(load_res.get("ok", false)), "load_slot_from_hub(slot1, 3) succeeds")
	t.assert_eq(int(load_res.get("version", 0)), 3, "loaded exact requested version")

	# Spectator role cannot PUT saves -> local_only
	hub.inject_ws_event({"type": "hub.hello", "role": "spectator", "repos": []})
	t.assert_eq(hub.role, "spectator", "role switched to spectator")
	var spec_save := hub.save_slot_to_hub("slot1", {"day": 2})
	t.assert_false(bool(spec_save.get("ok", true)), "spectator cannot sync saves to hub")
	t.assert_true(bool(spec_save.get("local_only", false)), "spectator save falls back to local_only")

	hub.free()


func _test_zone_lookup_all_17_repos_and_main_scene_integration(t: TestHarness) -> void:
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()

	var all_repos := hub.get_all_repos()
	t.assert_eq(all_repos.size(), 17, "static catalog covers all 17 portfolio repositories")

	var covered_count := 0
	var seen_zones := {}
	for r in all_repos:
		var rid := str(r.get("id", ""))
		var zid := str(r.get("zone_id", ""))
		t.assert_true(RobotFleetSim.ZONE_WAYPOINTS.has(zid), "repo %s maps to valid ZONE_WAYPOINTS zone '%s'" % [rid, zid])
		t.assert_false(hub.get_repo(rid).is_empty(), "get_repo('%s') succeeds" % rid)
		if not seen_zones.has(zid):
			seen_zones[zid] = true
			var zlist := hub.get_repos_for_zone(zid)
			t.assert_gt(float(zlist.size()), 0.0, "get_repos_for_zone('%s') non-empty" % zid)
			covered_count += zlist.size()
	t.assert_eq(covered_count, 17, "zone-to-repo lookup covers all 17 repos with zero gaps")
	t.assert_eq(hub.get_repos_for_zone("robot_workshop").size(), 2, "robot_workshop has 2 repos (humanoid-robotics + machine-cad-agent)")
	t.assert_eq(hub.get_repos_for_zone("bio_wing").size(), 5, "bio_wing has 5 repos")
	t.assert_eq(hub.get_repos_for_zone("animal_pen").size(), 1, "animal_pen has 1 repo (dog-walk-potty-machines)")
	t.assert_eq(hub.get_repos_for_zone("drone_lab").size(), 2, "drone_lab has 2 repos (follow-me-drone-agent + aerial-workload-study)")
	t.assert_eq(str(hub.get_repo("uniStemCourseSimulators").get("feed_adapter", "")), "unistem_course_simulators", "uniStem uses dedicated adapter")
	t.assert_eq(str(hub.get_repo("geroscience-compound-atlas").get("feed_adapter", "")), "geroscience_compound_atlas", "geroscience-compound-atlas uses dedicated adapter")
	t.assert_eq(int(hub.get_repo("geroscience-compound-atlas").get("hub_port", 0)), 8706, "geroscience-compound-atlas uses port 8706")
	t.assert_eq(int(hub.get_repo("aerial-workload-study").get("hub_port", 0)), 8717, "aerial-workload-study uses port 8717")

	# Proximity lookup inside and outside 9.0 m + elevation filtering
	var near_ws := hub.get_nearest_lab_zone(Vector3(16.0, -7.9, 1.0))
	t.assert_eq(str(near_ws.get("zone_id", "")), "robot_workshop", "near robot_workshop resolves robot_workshop")
	var far_void := hub.get_nearest_lab_zone(Vector3(60.0, -7.9, 60.0))
	t.assert_true(far_void.is_empty(), "far position outside 9.0m returns empty nearest lab zone")
	var wrong_level := hub.get_nearest_lab_zone(Vector3(16.0, 0.0, 0.0))
	t.assert_true(wrong_level.is_empty(), "surface position above underground robot_workshop does not match underground lab")

	hub.free()

	# Full main.tscn integration check
	var packed := ResourceLoader.load("res://scenes/main.tscn") as PackedScene
	t.assert_true(packed != null, "main.tscn loads cleanly")
	if packed == null:
		return
	var main := packed.instantiate() as SettlementMain
	t.tree.root.add_child(main)

	t.assert_true(main.hub_client != null, "main.tscn wires HubClient node")
	t.assert_eq(main.hub_client.connection_state, "offline_static", "main boots in offline_static cleanly")

	var bridge_st := main.get_bridge_state()
	t.assert_eq(str(bridge_st.get("hubState", "")), "offline_static", "bridge state exposes hubState")
	t.assert_eq(int(bridge_st.get("hubRepoCount", -1)), 0, "bridge state exposes hubRepoCount")
	t.assert_eq(int(bridge_st.get("hubLiveAnchors", -1)), 0, "bridge state exposes hubLiveAnchors")
	t.assert_false(bool(bridge_st.get("workbenchOpen", true)), "bridge state exposes workbenchOpen=false at boot")

	# TopTelemetryBar compact bounds & HubStatusButton FOCUS_NONE / pure ASCII
	var top_bar := main.hud.find_child("TopTelemetryBar", true, false) as Control
	var hub_btn := main.hud.find_child("HubStatusButton", true, false) as Button
	t.assert_true(hub_btn != null, "TopTelemetryBar includes HubStatusButton")
	if hub_btn != null:
		t.assert_eq(hub_btn.focus_mode, Control.FOCUS_NONE, "HubStatusButton uses FOCUS_NONE")
		t.assert_eq(hub_btn.text, "Hub: Local Offline", "HubStatusButton shows offline label")
		_assert_pure_ascii(t, hub_btn.text, "HubStatusButton")
	if top_bar != null:
		var controls_row := top_bar.find_child("ControlsRow", true, false) as Control
		var sum_w := 0.0
		if controls_row != null:
			for ch in controls_row.get_children():
				if ch is Control:
					sum_w += (ch as Control).get_combined_minimum_size().x + 4.0
		t.assert_true(sum_w <= 1220.0, "ControlsRow remains <= 1220px (got %.1f)" % sum_w)
		var bar_h := maxf(top_bar.size.y, top_bar.get_combined_minimum_size().y)
		t.assert_true(bar_h <= 92.0, "TopTelemetryBar height remains <= 92px (got %.1f)" % bar_h)

	# Labs drawer includes Workbench launcher
	var labs_wb_btn := main.hud.find_child("LabsOpenWorkbenchButton", true, false) as Button
	t.assert_true(labs_wb_btn != null, "BioLabsPanel (Labs drawer) includes Workbench launcher button")

	# Opening workbench via bridge in offline_static opens Godot drawer with quickstart hint
	var wb_res: Dictionary = main.invoke_bridge_method("openLabWorkbench", ["humanoid-robotics"])
	t.assert_true(bool(wb_res.get("ok", false)), "openLabWorkbench bridge method succeeds")
	t.assert_eq(main.hud.get_active_panel(), "lab_workbench", "offline_static opens lab_workbench Godot drawer")
	t.assert_true(main.player.is_ui_input_captured(), "lab_workbench captures player input")
	var off_hint := main.hud.find_child("WorkbenchOfflineHintLabel", true, false) as Label
	t.assert_true(off_hint != null and off_hint.text == HubClient.OFFLINE_WORKBENCH_HINT, "offline drawer displays exact hint text")

	main.invoke_bridge_method("closeLabWorkbench", [])
	t.assert_eq(main.hud.get_active_panel(), "", "closeLabWorkbench closes drawer")
	t.assert_false(main.player.is_ui_input_captured(), "closeLabWorkbench releases player input")

	# Regression: opening lab_workbench -> switching directly to another panel -> closing clears workbench_open
	main.invoke_bridge_method("openLabWorkbench", ["humanoid-robotics"])
	t.assert_true(main.hub_client.workbench_open, "workbench_open true after openLabWorkbench")
	main.hud.open_panel("grow")
	t.assert_eq(main.hud.get_active_panel(), "grow", "switched directly from lab_workbench to grow")
	t.assert_false(main.hub_client.workbench_open, "switching away from lab_workbench via open_panel clears workbench_open")
	main.hud.close_all_panels()
	t.assert_eq(main.hud.get_active_panel(), "", "close_all_panels closes grow panel")
	t.assert_false(main.hub_client.workbench_open, "workbench_open remains false after closing switched panel")
	t.assert_false(main.player.is_ui_input_captured(), "player input released cleanly after switch+close")

	# Proximity [F] prompt & Build Mode guard
	main.invoke_bridge_method("setPlayerPose", [16.0, -7.9, 1.0])
	main.hud.refresh_hud()
	var wb_prompt := main.hud.find_child("WorkbenchPrompt", true, false) as PanelContainer
	t.assert_true(wb_prompt != null and wb_prompt.visible, "WorkbenchPrompt becomes visible near robot_workshop")

	main.build_mode.set_active(true)
	main._on_player_workbench_open_requested()
	t.assert_eq(main.hud.get_active_panel(), "", "[F] workbench hotkey ignored while Build Mode is active")
	t.assert_false(main.hub_client.workbench_open, "workbench_open stays false while Build Mode blocks [F]")
	main.build_mode.set_active(false)
	main._on_player_workbench_open_requested()
	t.assert_eq(main.hud.get_active_panel(), "lab_workbench", "[F] workbench hotkey works once Build Mode exits")
	main.invoke_bridge_method("closeLabWorkbench", [])

	# Live mock hub integration: bio_labs selector refresh, spectator gating, and auth error display
	var live_transport := MockHubTransport.new()
	var live_repo := {
		"id": "demo-live-lab",
		"title": "Demo Live Lab",
		"zone_id": "robot_workshop",
		"ui_kind": "static",
		"effective_ui_kind": "static",
		"lab_url": "http://127.0.0.1:8701/",
		"terminal_url": "/term/demo-live-lab",
		"files_url": "/files/demo-live-lab",
		"user_branch": "main",
		"user_head": "1111111122222222333333334444444455555555",
		"sim_head": "1111111122222222333333334444444455555555",
		"user_dirty": false,
		"ahead": 0,
		"behind": 0,
		"sync_state": "synced",
		"actions": [{"id": "probe", "label": "Run Probe"}],
	}
	live_transport.set_response("POST", "/api/auth/login", {
		"ok": true,
		"status": 200,
		"data": {"authenticated": true, "role": "owner"},
	})
	live_transport.set_response("GET", "/api/repos", {
		"ok": true,
		"status": 200,
		"data": {"repos": [live_repo]},
	})
	live_transport.set_response("GET", "/api/feeds", {
		"ok": true,
		"status": 200,
		"data": {"repos": {}, "verified_anchors": {}},
	})
	main.hub_client.set_transport(live_transport)
	main.hub_client.login_with_token("owner-mock-token")

	main.hud.open_panel("bio_labs")
	var bio_sel := main.hud.find_child("LabsWorkbenchRepoSelector", true, false) as OptionButton
	t.assert_true(
		bio_sel != null and bio_sel.item_count == 1 and bio_sel.get_item_text(0).contains("demo-live-lab"),
		"opening bio_labs refreshes LabsWorkbenchRepoSelector with live hub repos"
	)

	main.hud.open_lab_workbench("demo-live-lab")
	var merge_btn := main.hud.find_child("WorkbenchMergeButton", true, false) as Button
	var commit_btn := main.hud.find_child("WorkbenchCommitSessionButton", true, false) as Button
	var sum_in := main.hud.find_child("WorkbenchCommitSummary", true, false) as LineEdit
	var notes_in := main.hud.find_child("WorkbenchCommitNotes", true, false) as LineEdit
	var acts_box := main.hud.find_child("WorkbenchActionsBox", true, false) as Control
	t.assert_true(merge_btn != null and not merge_btn.disabled, "owner has merge button enabled")
	t.assert_true(commit_btn != null and not commit_btn.disabled, "owner has commit button enabled")
	t.assert_true(sum_in != null and sum_in.editable, "owner has commit summary editable")
	t.assert_true(notes_in != null and notes_in.editable, "owner has commit notes editable")
	var owner_act_btns := acts_box.find_children("*", "Button", true, false) if acts_box != null else []
	t.assert_eq(owner_act_btns.size(), 1, "owner sees 1 allowlisted action button")
	if owner_act_btns.size() == 1:
		t.assert_false((owner_act_btns[0] as Button).disabled, "owner action button enabled")

	# Switch to spectator role -> all mutating controls & action buttons disabled
	main.hub_client.inject_ws_event({"type": "hub.hello", "role": "spectator", "repos": [live_repo]})
	main.hud.refresh_hud()
	t.assert_true(merge_btn != null and merge_btn.disabled, "spectator has merge button disabled")
	t.assert_true(commit_btn != null and commit_btn.disabled, "spectator has commit button disabled")
	t.assert_true(sum_in != null and not sum_in.editable, "spectator has commit summary read-only")
	t.assert_true(notes_in != null and not notes_in.editable, "spectator has commit notes read-only")
	var spec_act_btns := acts_box.find_children("*", "Button", true, false) if acts_box != null else []
	t.assert_eq(spec_act_btns.size(), 1, "spectator still sees 1 rebuilt action button")
	if spec_act_btns.size() == 1:
		t.assert_true((spec_act_btns[0] as Button).disabled, "spectator action button disabled")

	# Unauthenticated invalid_token feedback surfaces in _wb_auth_status_label
	main.hub_client.last_error = "invalid_token"
	main.hub_client._set_connection_state("unauthenticated", "")
	main.hud.refresh_hud()
	var auth_card := main.hud.find_child("WorkbenchAuthCard", true, false) as Control
	var auth_labels := auth_card.find_children("*", "Label", true, false) if auth_card != null else []
	var saw_err_label := false
	for lbl in auth_labels:
		if (lbl as Label).text.contains("invalid_token"):
			saw_err_label = true
			break
	t.assert_true(saw_err_label, "unauthenticated workbench card displays hub_client.last_error")
	main.invoke_bridge_method("closeLabWorkbench", [])

	# Local save offline fallback
	main.hub_client.set_transport(null)
	main.hub_client._set_connection_state("offline_static", "")
	var tmp_save := "user://test_m7_offline_slot1.json"
	var sv_res := main.hud.save_to_slot(tmp_save)
	t.assert_true(bool(sv_res.get("ok", false)), "local save_to_slot succeeds cleanly while hub offline")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_save))

	main.get_parent().remove_child(main)
	main.free()
