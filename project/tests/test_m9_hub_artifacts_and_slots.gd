extends RefCounted

const Main = preload("res://scripts/main.gd")


func _free_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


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
	_test_hub_client_save_experiment_artifact(t)
	_test_hub_client_anthro_policies_sync_and_validation(t)
	_test_hud_artifact_buttons_motor_lab_hub_policies_and_slots(t)
	_test_local_multi_slot_saves_and_js_bridge_hooks(t)


func _clone_smoke_policy_dict(bridge: AnthroBridge) -> Dictionary:
	var raw := bridge.get_smoke_policy_raw_json()
	var parser := JSON.new()
	if parser.parse(raw) == OK and parser.data is Dictionary:
		return (parser.data as Dictionary).duplicate(true)
	return {}


func _cleanup_all_local_slots(main: Main) -> void:
	for sid in Main.VALID_LOCAL_SAVE_SLOTS:
		main.delete_local_slot(sid)


func _test_hub_client_save_experiment_artifact(t: TestHarness) -> void:
	# 1. Lab-key to repo mapping & strict filename validation
	t.assert_eq(HubClient.map_lab_key_to_repo_id("workshop"), "humanoid-robotics", "workshop maps to humanoid-robotics")
	t.assert_eq(HubClient.map_lab_key_to_repo_id("workshop_experiments"), "humanoid-robotics", "workshop_experiments maps to humanoid-robotics")
	t.assert_eq(HubClient.map_lab_key_to_repo_id("motor_lab"), "humanoid-robotics", "motor_lab maps to humanoid-robotics")
	t.assert_eq(HubClient.map_lab_key_to_repo_id("bioprinting"), "bioprinting-workbench", "bioprinting maps to bioprinting-workbench")
	t.assert_eq(HubClient.map_lab_key_to_repo_id("regen"), "regen-workbench", "regen maps to regen-workbench")
	t.assert_eq(HubClient.map_lab_key_to_repo_id("grow"), "rural-florida-agriculture", "grow maps to rural-florida-agriculture")
	t.assert_eq(HubClient.map_lab_key_to_repo_id("unknown_lab"), "", "unknown lab maps to empty string")

	t.assert_true(HubClient.is_valid_artifact_filename("exp-0001_atlas.json"), "valid json artifact filename accepted")
	t.assert_true(HubClient.is_valid_artifact_filename("summary_day01.md"), "valid md artifact filename accepted")
	for bad_name in ["../x.json", "a/b.json", "a\\b.json", ".hidden.json", "bad.py", "a..b.json", "-lead.json", ""]:
		t.assert_false(HubClient.is_valid_artifact_filename(bad_name), "invalid filename rejected: %s" % bad_name)

	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()
	var spy := SpyHubTransport.new()
	hub.set_transport(spy)

	# 2. Offline -> hub_offline with ZERO outbound calls
	var off_res := hub.save_experiment_artifact("workshop", "exp-0001.json", "{\"ok\":true}", true)
	t.assert_false(bool(off_res.get("ok", true)), "offline artifact save returns ok=false")
	t.assert_eq(str(off_res.get("reason", "")), "hub_offline", "offline artifact save reason is hub_offline")
	t.assert_eq(spy.calls.size(), 0, "offline artifact save makes ZERO transport calls")

	# 3. Connected as spectator -> owner_auth_required with ZERO outbound POSTs
	spy.set_response("GET", "/api/auth/status", {"ok": true, "status": 200, "data": {"authenticated": true, "role": "spectator"}})
	spy.set_response("GET", "/api/repos", {"ok": true, "status": 200, "data": {"repos": []}})
	spy.set_response("GET", "/api/feeds", {"ok": true, "status": 200, "data": {"repos": {}, "verified_anchors": {}}})
	hub.detect_and_connect()
	var calls_before_spec := spy.calls.size()
	var spec_res := hub.save_experiment_artifact("workshop", "exp-0001.json", "{\"ok\":true}", true)
	t.assert_false(bool(spec_res.get("ok", true)), "spectator artifact save returns ok=false")
	t.assert_eq(str(spec_res.get("reason", "")), "owner_auth_required", "spectator artifact save reason is owner_auth_required")
	t.assert_eq(spy.calls.size(), calls_before_spec, "spectator artifact save makes ZERO outbound POSTs")

	# 4. Connected as owner -> local validation rejects bad filename, empty content, invalid JSON, > 1 MiB with ZERO POSTs
	spy.set_response("GET", "/api/auth/status", {"ok": true, "status": 200, "data": {"authenticated": true, "role": "owner"}})
	hub.detect_and_connect()
	var calls_before_val := spy.calls.size()

	var r_bad_name := hub.save_experiment_artifact("workshop", "../escape.json", "{\"ok\":true}", true)
	t.assert_false(bool(r_bad_name.get("ok", true)), "owner rejects traversal filename locally")
	t.assert_eq(str(r_bad_name.get("reason", "")), "invalid_filename", "bad filename reason")

	var r_empty := hub.save_experiment_artifact("workshop", "empty.json", "", true)
	t.assert_eq(str(r_empty.get("reason", "")), "empty_content", "empty content rejected locally")

	var r_bad_json := hub.save_experiment_artifact("workshop", "broken.json", "{bad json", true)
	t.assert_eq(str(r_bad_json.get("reason", "")), "invalid_artifact_json", "invalid JSON rejected locally")

	var huge_str := "x".repeat(HubClient.MAX_ARTIFACT_BYTES + 1)
	var r_big := hub.save_experiment_artifact("workshop", "huge.md", huge_str, true)
	t.assert_eq(str(r_big.get("reason", "")), "payload_too_large", ">1 MiB artifact rejected locally")
	t.assert_eq(spy.calls.size(), calls_before_val, "all local artifact validation failures make ZERO transport calls")

	# 5. Valid owner save -> POST /api/repos/humanoid-robotics/artifacts + emits artifact_saved signal
	var emitted: Array[Dictionary] = []
	hub.artifact_saved.connect(func(lk: String, res: Dictionary) -> void:
		emitted.append({"lab_key": lk, "result": res.duplicate(true)})
	)
	spy.set_response("POST", "/api/repos/humanoid-robotics/artifacts", {
		"ok": true,
		"status": 200,
		"data": {
			"ok": true,
			"repo_id": "humanoid-robotics",
			"filename": "exp-0001_atlas.json",
			"relpath": "experiments/settlement_runs/exp-0001_atlas.json",
			"sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
			"bytes": 18,
			"committed": true,
			"commit_sha": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		},
	})
	var ok_res := hub.save_experiment_artifact("workshop", "exp-0001_atlas.json", "{\"score\": 94.2}", true)
	t.assert_true(bool(ok_res.get("ok", false)), "valid owner artifact save succeeds")
	t.assert_eq(str(ok_res.get("relpath", "")), "experiments/settlement_runs/exp-0001_atlas.json", "relpath preserved")
	t.assert_true(bool(ok_res.get("committed", false)), "committed flag preserved")
	t.assert_eq(emitted.size(), 1, "artifact_saved signal emitted once")
	t.assert_eq(str(hub.get_last_artifact_save("workshop").get("commit_sha", "")), "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "last_artifact_saves cached")

	# 6. WS repo.artifact_saved event updates cache and emits signal
	hub.inject_ws_event({
		"type": "repo.artifact_saved",
		"repo_id": "bioprinting-workbench",
		"filename": "bp_01.json",
		"relpath": "experiments/settlement_runs/bp_01.json",
		"committed": true,
		"commit_sha": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
	})
	t.assert_eq(emitted.size(), 2, "WS repo.artifact_saved emits artifact_saved")
	t.assert_eq(str(hub.get_last_artifact_save("bioprinting").get("filename", "")), "bp_01.json", "WS event updates bioprinting last artifact save")

	_free_node(hub)


func _test_hub_client_anthro_policies_sync_and_validation(t: TestHarness) -> void:
	var bridge := AnthroBridge.new()
	t.tree.root.add_child(bridge)
	bridge.ensure_data_loaded()

	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup(null, bridge)
	var spy := SpyHubTransport.new()
	hub.set_transport(spy)

	# 1. Offline -> ZERO requests
	var r_off_list := hub.fetch_hub_anthro_policies()
	t.assert_false(bool(r_off_list.get("ok", true)), "offline fetch_hub_anthro_policies returns ok=false")
	t.assert_eq(str(r_off_list.get("reason", "")), "hub_offline", "offline fetch reason is hub_offline")

	var r_off_load := hub.load_hub_anthro_policy("rtx3080_v1")
	t.assert_false(bool(r_off_load.get("ok", true)), "offline load_hub_anthro_policy returns ok=false")
	t.assert_eq(str(r_off_load.get("reason", "")), "hub_offline", "offline load reason is hub_offline")
	t.assert_eq(spy.calls.size(), 0, "offline policy discovery/load makes ZERO transport calls")

	# 2. Invalid / prototype-polluting / reserved policy IDs fail closed locally
	for bad_pid in ["__proto__", "constructor", "prototype", "../escape", "manual", "smoke_untrained", ""]:
		var r_bad := hub.load_hub_anthro_policy(bad_pid)
		t.assert_false(bool(r_bad.get("ok", true)), "rejects invalid policy_id: %s" % bad_pid)
		t.assert_eq(str(r_bad.get("reason", "")), "invalid_policy_id", "invalid_policy_id reason for: %s" % bad_pid)
	t.assert_eq(spy.calls.size(), 0, "invalid policy_ids make ZERO transport calls")

	# 3. Connect as read-only spectator -> fetch_hub_anthro_policies discovers RTX 3080 policy
	spy.set_response("GET", "/api/auth/status", {"ok": true, "status": 200, "data": {"authenticated": true, "role": "spectator"}})
	spy.set_response("GET", "/api/repos", {"ok": true, "status": 200, "data": {"repos": []}})
	spy.set_response("GET", "/api/feeds", {"ok": true, "status": 200, "data": {"repos": {}, "verified_anchors": {}}})
	hub.detect_and_connect()

	spy.set_response("GET", "/api/anthro/policies", {
		"ok": true,
		"status": 200,
		"data": {
			"ok": true,
			"policies": [
				{
					"policy_id": "rtx3080_stand_v2",
					"filename": "rtx3080_stand_v2.json",
					"quality": "rtx3080_ppo",
					"training_steps": 450000,
					"task": "stand_balance",
					"is_untrained": false,
					"physics_xml_sha256": bridge.expected_physics_sha256,
					"source_relpath": "rl/runs/run42/rtx3080_stand_v2.json",
					"bytes": 65536,
					"mtime_utc": "2026-12-06T00:00:00Z",
				},
			],
		},
	})
	var pol_events: Array = []
	hub.hub_anthro_policies_updated.connect(func(pols: Array) -> void:
		pol_events.append(pols)
	)
	var list_res := hub.fetch_hub_anthro_policies()
	t.assert_true(bool(list_res.get("ok", false)), "spectator can list Hub Anthro policies")
	t.assert_eq((list_res.get("policies", []) as Array).size(), 1, "1 Hub policy discovered")
	t.assert_eq(pol_events.size(), 1, "hub_anthro_policies_updated signal emitted")
	var disc := bridge.get_hub_discovered_policies()
	t.assert_eq(disc.size(), 1, "AnthroBridge synced hub_discovered_policies")
	t.assert_true(str(disc[0].get("label", "")).begins_with("[Hub] "), "Hub policy label carries [Hub] tag")

	# 4. Load valid Hub policy JSON -> passes through AnthroBridge.register_uploaded_policy_json
	var valid_dict := _clone_smoke_policy_dict(bridge)
	valid_dict["quality"] = "rtx3080_ppo"
	valid_dict["training_steps"] = 450000
	var valid_json := JSON.stringify(valid_dict)
	spy.set_response("GET", "/api/anthro/policies/rtx3080_stand_v2", {
		"ok": true,
		"status": 200,
		"raw_text": valid_json,
	})
	var load_res := hub.load_hub_anthro_policy("rtx3080_stand_v2", true)
	t.assert_true(bool(load_res.get("ok", false)), "load_hub_anthro_policy validates and registers policy")
	t.assert_eq(str(load_res.get("source", "")), "hub_repo", "loaded Hub policy source is hub_repo")
	t.assert_eq(bridge.anthro_policy, "rtx3080_stand_v2", "loaded Hub policy auto-selected")
	t.assert_false(bridge.policy_is_untrained, "450k-step Hub policy clears untrained warning")

	# 5. Loading corrupt Hub policy fails closed without changing active policy
	spy.set_response("GET", "/api/anthro/policies/corrupt_hub_pol", {
		"ok": true,
		"status": 200,
		"raw_text": "{\"schema\":\"wrong/1\"}",
	})
	var bad_load := hub.load_hub_anthro_policy("corrupt_hub_pol", true)
	t.assert_false(bool(bad_load.get("ok", true)), "corrupt Hub policy rejected fail-closed")
	t.assert_eq(bridge.anthro_policy, "rtx3080_stand_v2", "active policy untouched after corrupt Hub policy")

	# 6. Disconnecting clears discovered Hub policies
	hub.logout()
	t.assert_eq(hub.get_hub_anthro_policies().size(), 0, "logout clears hub_anthro_policies")
	t.assert_eq(bridge.get_hub_discovered_policies().size(), 0, "logout clears AnthroBridge hub_discovered_policies")

	_free_node(hub)
	_free_node(bridge)


func _test_hud_artifact_buttons_motor_lab_hub_policies_and_slots(t: TestHarness) -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Main = scene.instantiate() as Main
	t.tree.root.add_child(main)
	t.assert_true(main.is_ready, "Main initialized cleanly")

	# 1. Offline UI checks: Save Run to Live Repo buttons & Refresh Hub Policies button exist and are disabled offline
	var bio_save_btn := main.hud.find_child("BioLabSaveArtifactBtn", true, false) as Button
	var grow_save_btn := main.hud.find_child("GrowLabSaveArtifactBtn", true, false) as Button
	var ws_save_btn := main.hud.find_child("WorkshopExpSaveRepoBtn", true, false) as Button
	var refresh_pol_btn := main.hud.find_child("MotorLabRefreshHubPoliciesBtn", true, false) as Button
	var pol_opt := main.hud.find_child("MotorLabPolicyOption", true, false) as OptionButton
	var slots_card := main.hud.find_child("LocalSaveSlotsCard", true, false) as PanelContainer

	t.assert_true(bio_save_btn != null, "BioLabSaveArtifactBtn exists in Bioprinting drawer")
	t.assert_true(grow_save_btn != null, "GrowLabSaveArtifactBtn exists in Grow Room drawer")
	t.assert_true(ws_save_btn != null, "WorkshopExpSaveRepoBtn exists in Workshop drawer")
	t.assert_true(refresh_pol_btn != null, "MotorLabRefreshHubPoliciesBtn exists in Motor Lab drawer")
	t.assert_true(pol_opt != null, "MotorLabPolicyOption exists in Motor Lab drawer")
	t.assert_true(slots_card != null, "LocalSaveSlotsCard exists in Settings/Save panel")

	t.assert_true(bio_save_btn.disabled, "BioLabSaveArtifactBtn disabled offline")
	t.assert_true(grow_save_btn.disabled, "GrowLabSaveArtifactBtn disabled offline")
	t.assert_true(refresh_pol_btn.disabled, "MotorLabRefreshHubPoliciesBtn disabled offline")
	t.assert_eq(pol_opt.item_count, 2, "Offline MotorLabPolicyOption has exactly 2 items (manual + smoke_untrained)")

	# 2. Wire mock owner Hub transport -> buttons enable, artifact saves post to matching repos, Hub policies show [Hub] tag
	var spy := SpyHubTransport.new()
	spy.set_response("GET", "/api/auth/status", {"ok": true, "status": 200, "data": {"authenticated": true, "role": "owner"}})
	spy.set_response("GET", "/api/repos", {"ok": true, "status": 200, "data": {"repos": []}})
	spy.set_response("GET", "/api/feeds", {"ok": true, "status": 200, "data": {"repos": {}, "verified_anchors": {}}})
	spy.set_response("POST", "/api/repos/humanoid-robotics/artifacts", {
		"ok": true,
		"status": 200,
		"data": {"ok": true, "repo_id": "humanoid-robotics", "relpath": "experiments/settlement_runs/exp.json", "committed": true, "commit_sha": "1111111111111111111111111111111111111111"},
	})
	spy.set_response("POST", "/api/repos/bioprinting-workbench/artifacts", {
		"ok": true,
		"status": 200,
		"data": {"ok": true, "repo_id": "bioprinting-workbench", "relpath": "experiments/settlement_runs/bp.json", "committed": true, "commit_sha": "2222222222222222222222222222222222222222"},
	})
	spy.set_response("POST", "/api/repos/rural-florida-agriculture/artifacts", {
		"ok": true,
		"status": 200,
		"data": {"ok": true, "repo_id": "rural-florida-agriculture", "relpath": "experiments/settlement_runs/grow.json", "committed": true, "commit_sha": "3333333333333333333333333333333333333333"},
	})

	main.hub_client.set_transport(spy)
	main.hub_client.detect_and_connect()
	main.hud.refresh_lab_experiment_strips()
	main.hud.open_panel("motor_lab")

	t.assert_false(bio_save_btn.disabled, "BioLabSaveArtifactBtn enabled for owner")
	t.assert_false(grow_save_btn.disabled, "GrowLabSaveArtifactBtn enabled for owner")
	t.assert_false(refresh_pol_btn.disabled, "MotorLabRefreshHubPoliciesBtn enabled when Hub connected")

	# Trigger all three lab artifact saves through HUD signal -> Main -> HubClient
	main.hud.request_save_experiment_artifact("workshop_experiments")
	main.hud.request_save_experiment_artifact("bioprinting")
	main.hud.request_save_experiment_artifact("grow")

	var posted_paths: Array[String] = []
	for c in spy.calls:
		if str(c.get("method", "")) == "POST":
			posted_paths.append(str(c.get("path", "")))
	t.assert_true(posted_paths.has("/api/repos/humanoid-robotics/artifacts"), "Workshop save posted to humanoid-robotics")
	t.assert_true(posted_paths.has("/api/repos/bioprinting-workbench/artifacts"), "Bioprinting save posted to bioprinting-workbench")
	t.assert_true(posted_paths.has("/api/repos/rural-florida-agriculture/artifacts"), "Grow Room save posted to rural-florida-agriculture")

	# Discover a Hub RL policy and verify MotorLabPolicyOption lists it with [Hub] tag
	var pol_dict := _clone_smoke_policy_dict(main.anthro_bridge)
	pol_dict["quality"] = "rtx3080_walk"
	pol_dict["training_steps"] = 600000
	spy.set_response("GET", "/api/anthro/policies", {
		"ok": true,
		"status": 200,
		"data": {
			"ok": true,
			"policies": [
				{
					"policy_id": "rtx3080_walk_v1",
					"filename": "rtx3080_walk_v1.json",
					"quality": "rtx3080_walk",
					"training_steps": 600000,
					"task": "stand_and_step",
					"is_untrained": false,
					"physics_xml_sha256": main.anthro_bridge.expected_physics_sha256,
					"source_relpath": "rl/runs/r1/rtx3080_walk_v1.json",
					"bytes": 65536,
					"mtime_utc": "2026-12-06T00:00:00Z",
				},
			],
		},
	})
	spy.set_response("GET", "/api/anthro/policies/rtx3080_walk_v1", {
		"ok": true,
		"status": 200,
		"raw_text": JSON.stringify(pol_dict),
	})

	var ref_res := main.refresh_hub_anthro_policies()
	t.assert_true(bool(ref_res.get("ok", false)), "refresh_hub_anthro_policies succeeds")
	t.assert_eq(pol_opt.item_count, 3, "MotorLabPolicyOption now lists manual + smoke_untrained + [Hub] rtx3080_walk_v1")
	t.assert_true(pol_opt.get_item_text(2).begins_with("[Hub] "), "Discovered Hub policy carries [Hub] tag in dropdown")

	var loaded := main.load_hub_anthro_policy("rtx3080_walk_v1", true)
	t.assert_true(bool(loaded.get("ok", false)), "load_hub_anthro_policy succeeds via Main")
	t.assert_eq(main.anthro_bridge.anthro_policy, "rtx3080_walk_v1", "AnthroBridge selected Hub policy")

	_free_node(main)


func _test_local_multi_slot_saves_and_js_bridge_hooks(t: TestHarness) -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Main = scene.instantiate() as Main
	t.tree.root.add_child(main)
	_cleanup_all_local_slots(main)

	# 1. Invalid slot IDs rejected fail-closed
	for bad_slot in ["slot_4", "slot_0", "../escape", "slot 1", "", "__proto__"]:
		t.assert_false(Main.is_valid_local_slot_id(bad_slot), "is_valid_local_slot_id rejects %s" % bad_slot)
		var rs := main.save_local_slot(bad_slot)
		t.assert_false(bool(rs.get("ok", true)), "save_local_slot rejects %s" % bad_slot)
		t.assert_eq(str(rs.get("reason", "")), "invalid_slot", "save invalid_slot reason")
		var rl := main.load_local_slot(bad_slot)
		t.assert_false(bool(rl.get("ok", true)), "load_local_slot rejects %s" % bad_slot)
		var rd := main.delete_local_slot(bad_slot)
		t.assert_false(bool(rd.get("ok", true)), "delete_local_slot rejects %s" % bad_slot)

	# 2. Save baseline state into slot_1
	var base_day := main.sim.clock.day_index + 1
	var base_cash := main.sim.economy.cash_usd
	var s1 := main.save_local_slot("slot_1")
	t.assert_true(bool(s1.get("ok", false)), "save_local_slot(slot_1) succeeds")
	t.assert_gt(int(s1.get("bytes", 0)), 100, "slot_1 wrote non-empty save/7 bytes")

	# 3. Mutate state (advance 48h, change cash, run an experiment) and save into slot_2
	main.advance_sim_hours(48.0)
	main.sim.economy.cash_usd = 42420.0
	main.run_humanoid_experiment("atlas-01", "locomotion_benchmark")
	var mutated_day := main.sim.clock.day_index + 1
	t.assert_gt(mutated_day, base_day, "day advanced after 48h")
	var s2 := main.save_local_slot("slot_2")
	t.assert_true(bool(s2.get("ok", false)), "save_local_slot(slot_2) succeeds")

	# 4. List slots verifies metadata and HUD labels
	var slots := main.list_local_slots()
	t.assert_eq(slots.size(), 4, "list_local_slots returns all 4 allowlisted slots")
	var by_id: Dictionary = {}
	for item in slots:
		by_id[str(item.get("slot_id", ""))] = item
	t.assert_true(bool((by_id["slot_1"] as Dictionary).get("occupied", false)), "slot_1 occupied")
	t.assert_true(bool((by_id["slot_2"] as Dictionary).get("occupied", false)), "slot_2 occupied")
	t.assert_false(bool((by_id["slot_3"] as Dictionary).get("occupied", true)), "slot_3 empty")
	t.assert_eq(int(((by_id["slot_2"] as Dictionary)["meta"] as Dictionary).get("cash_usd", 0)), 42420, "slot_2 meta tracks cash")
	t.assert_eq(int(((by_id["slot_2"] as Dictionary)["meta"] as Dictionary).get("experiment_count", 0)), 1, "slot_2 meta tracks experiment_count")

	main.hud.open_panel("settings")
	var meta_lbl_2 := main.hud.find_child("LocalSlotMetaLabel_slot_2", true, false) as Label
	t.assert_true(meta_lbl_2 != null, "LocalSlotMetaLabel_slot_2 exists")
	t.assert_true(meta_lbl_2.text.contains("$42420"), "Settings HUD displays slot_2 cash metadata")

	# 5. Atomic load of slot_1 restores baseline day, cash, and 0 experiments
	var l1 := main.load_local_slot("slot_1")
	t.assert_true(bool(l1.get("ok", false)), "load_local_slot(slot_1) succeeds")
	t.assert_eq(main.sim.clock.day_index + 1, base_day, "slot_1 restored baseline day")
	t.assert_near(main.sim.economy.cash_usd, base_cash, 0.5, "slot_1 restored baseline cash")
	t.assert_eq(main.sim.robots.experiment_runs.size(), 0, "slot_1 restored 0 experiments")

	# 6. Atomic load of slot_2 restores mutated day, cash, and 1 experiment
	var l2 := main.load_local_slot("slot_2")
	t.assert_true(bool(l2.get("ok", false)), "load_local_slot(slot_2) succeeds")
	t.assert_eq(main.sim.clock.day_index + 1, mutated_day, "slot_2 restored mutated day")
	t.assert_near(main.sim.economy.cash_usd, 42420.0, 0.5, "slot_2 restored mutated cash")
	t.assert_eq(main.sim.robots.experiment_runs.size(), 1, "slot_2 restored 1 experiment")

	# 7. Corrupt JSON in slot_3 fails closed atomically leaving live state 100% untouched
	var f_bad := FileAccess.open("user://save_slots/slot_3.json", FileAccess.WRITE)
	t.assert_true(f_bad != null, "wrote corrupt test file to slot_3")
	f_bad.store_string("{corrupt_not_save7")
	f_bad.close()
	var l3 := main.load_local_slot("slot_3")
	t.assert_false(bool(l3.get("ok", true)), "corrupt slot_3 fails closed")
	t.assert_eq(str(l3.get("reason", "")), "invalid_save", "corrupt slot_3 returns invalid_save")
	t.assert_eq(main.sim.clock.day_index + 1, mutated_day, "live day untouched after corrupt slot load")
	t.assert_near(main.sim.economy.cash_usd, 42420.0, 0.5, "live cash untouched after corrupt slot load")

	# 8. Delete slot_1 clears it cleanly + autosave works
	var d1 := main.delete_local_slot("slot_1")
	t.assert_true(bool(d1.get("ok", false)), "delete_local_slot(slot_1) succeeds")
	var l1_after := main.load_local_slot("slot_1")
	t.assert_eq(str(l1_after.get("reason", "")), "slot_empty", "deleted slot_1 reports slot_empty")
	var sa := main.save_local_slot("autosave")
	t.assert_true(bool(sa.get("ok", false)), "autosave slot saves cleanly")

	# 9. JS bridge hooks (valid + fail-closed invalid types/values)
	var b_save: Dictionary = main.invoke_bridge_method("saveBrowserSlot", ["slot_1"]) as Dictionary
	t.assert_true(bool(b_save.get("ok", false)), "JS hook saveBrowserSlot(slot_1) succeeds")
	var b_list: Array = main.invoke_bridge_method("listBrowserSlots", []) as Array
	t.assert_eq(b_list.size(), 4, "JS hook listBrowserSlots returns 4 slots")
	var b_load: Dictionary = main.invoke_bridge_method("loadBrowserSlot", ["slot_1"]) as Dictionary
	t.assert_true(bool(b_load.get("ok", false)), "JS hook loadBrowserSlot(slot_1) succeeds")
	var b_del: Dictionary = main.invoke_bridge_method("deleteBrowserSlot", ["slot_1"]) as Dictionary
	t.assert_true(bool(b_del.get("ok", false)), "JS hook deleteBrowserSlot(slot_1) succeeds")

	var b_bad_slot: Dictionary = main.invoke_bridge_method("saveBrowserSlot", ["../hack"]) as Dictionary
	t.assert_false(bool(b_bad_slot.get("ok", true)), "JS hook saveBrowserSlot rejects traversal")
	var b_bad_type: Dictionary = main.invoke_bridge_method("loadBrowserSlot", [12345]) as Dictionary
	t.assert_false(bool(b_bad_type.get("ok", true)), "JS hook loadBrowserSlot rejects non-string")

	var b_art_off: Dictionary = main.invoke_bridge_method("saveExperimentArtifact", ["workshop"]) as Dictionary
	t.assert_false(bool(b_art_off.get("ok", true)), "JS hook saveExperimentArtifact fails closed offline")
	t.assert_eq(str(b_art_off.get("reason", "")), "hub_offline", "JS hook offline reason is hub_offline")
	var b_art_bad: Dictionary = main.invoke_bridge_method("saveExperimentArtifact", [999]) as Dictionary
	t.assert_false(bool(b_art_bad.get("ok", true)), "JS hook saveExperimentArtifact rejects non-string labKey")

	var b_pols: Array = main.invoke_bridge_method("getHubAnthroPolicies", []) as Array
	t.assert_eq(b_pols.size(), 0, "JS hook getHubAnthroPolicies returns empty offline")
	var b_pol_load: Dictionary = main.invoke_bridge_method("loadHubAnthroPolicy", [null]) as Dictionary
	t.assert_false(bool(b_pol_load.get("ok", true)), "JS hook loadHubAnthroPolicy rejects null policyId")

	_cleanup_all_local_slots(main)
	_free_node(main)
