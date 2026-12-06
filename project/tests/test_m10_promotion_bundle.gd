extends RefCounted

const Main = preload("res://scripts/main.gd")
const SettlementSim = preload("res://sim_core/settlement_sim.gd")


func _free_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


class SpyPromoteTransport:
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
	_test_save7_purity_and_bundle_validation(t)
	_test_sha_resolution_and_offline_export(t)
	_test_hud_workshop_promotion_buttons_and_preserved_seams(t)
	_test_hub_promote_flow_and_ws_event(t)


func _is_pure_ascii(s: String) -> bool:
	for i in range(s.length()):
		if s.unicode_at(i) > 127:
			return false
	return true


func _test_save7_purity_and_bundle_validation(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.robots.run_humanoid_experiment("atlas-01", "locomotion_benchmark", "lunar_baseline", 0.165, 2.0)
	var save_dict := sim.to_save_dict()
	t.assert_eq(str(save_dict.get("schema", "")), SettlementSim.SAVE_SCHEMA, "save schema stays living-settlement-sim/save/7")
	t.assert_false(save_dict.has("contribution_id"), "save/7 does not embed contribution_id")
	t.assert_false(save_dict.has("sim_sha"), "save/7 does not embed sim_sha")
	t.assert_false(save_dict.has("repo_sha"), "save/7 does not embed repo_sha")

	var bundle := sim.robots.build_promotion_bundle_payload({
		"day_count": 3,
		"sim_hours": 14.5,
		"biome_id": "lunar_baseline",
		"gravity_g": 0.165,
		"direction": "covering_trade",
		"author_handle": "tester",
		"author_mode": "external_contributor",
		"notes": "Test covering trade run",
	})
	t.assert_eq(str(bundle.get("schema", "")), "settlement-sim/contribution/1", "bundle schema exact")
	t.assert_true(bool(bundle.get("simulation_only", false)), "simulation_only must be true")
	t.assert_false(bool(bundle.get("physical_operation_authorized", true)), "physical_operation_authorized must be false")
	t.assert_false(bool(bundle.get("manufacturing_release", true)), "manufacturing_release must be false")
	t.assert_true(bool(bundle.get("human_review_required", false)), "human_review_required must be true")
	t.assert_true(str(bundle.get("sim_sha", "")) != "0".repeat(40), "sim_sha never uses 40-zero sentinel")
	t.assert_true(str(bundle.get("repo_sha", "")) != "0".repeat(40), "repo_sha never uses 40-zero sentinel")
	t.assert_true(RobotFleetSim.is_valid_nonzero_hex_sha(str(bundle.get("repo_sha", ""))), "repo_sha falls back to pinned anthro SHA")

	var val := RobotFleetSim.validate_promotion_bundle_dict(bundle)
	t.assert_true(bool(val.get("ok", false)), "generated bundle passes schema validator")

	# Reject zero-SHA sentinel, safety flip, host paths, NaN
	var bad_zero := bundle.duplicate(true)
	bad_zero["sim_sha"] = "0".repeat(40)
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(bad_zero).get("ok", true)), "validator rejects 40-zero sim_sha")

	var bad_phys := bundle.duplicate(true)
	bad_phys["physical_operation_authorized"] = true
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(bad_phys).get("ok", true)), "validator rejects physical_operation_authorized=true")

	var bad_notes := bundle.duplicate(true)
	bad_notes["notes"] = "Leaked /workspace/living-settlement-sim/secret"
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(bad_notes).get("ok", true)), "validator rejects host path in notes")

	var bad_nan := bundle.duplicate(true)
	var bad_m: Dictionary = (bad_nan["metrics"] as Dictionary).duplicate(true)
	bad_m["bad_val"] = NAN
	bad_nan["metrics"] = bad_m
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(bad_nan).get("ok", true)), "validator rejects NaN metrics")

	# Passing 40-zero explicit SHA into builder never emits 40-zero
	var safe_fallback := sim.robots.build_promotion_bundle_payload({"sim_sha": "0".repeat(40), "repo_sha": "0".repeat(40)})
	t.assert_eq(str(safe_fallback.get("sim_sha", "")), "", "builder ignores 40-zero explicit sim_sha")
	t.assert_true(str(safe_fallback.get("repo_sha", "")) != "0".repeat(40), "builder ignores 40-zero explicit repo_sha")


func _test_sha_resolution_and_offline_export(t: TestHarness) -> void:
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()
	var spy := SpyPromoteTransport.new()
	hub.set_transport(spy)

	var main := Main.new()
	main.sim = SettlementSim.new()
	main.sim.robots.run_humanoid_experiment("atlas-01", "dexterous_manipulation", "lunar_baseline", 0.165, 1.0)
	main.hub_client = hub

	# Offline unexported build: no explicit sha, no hub sha -> sim_sha="", warning note present
	var off_res := main.export_promotion_bundle("workshop_experiments", "Offline contributor note", "benchmark_run")
	t.assert_true(bool(off_res.get("ok", false)), "offline export_promotion_bundle succeeds")
	t.assert_false(bool(off_res.get("sim_sha_pinned", true)), "offline export marks sim_sha_pinned=false")
	var off_bundle: Dictionary = off_res.get("bundle", {})
	t.assert_eq(str(off_bundle.get("sim_sha", "")), "", "offline unexported bundle leaves sim_sha empty")
	t.assert_true(str(off_bundle.get("notes", "")).contains("SIM_SHA_UNPINNED"), "offline export appends clear SHA pin note")
	t.assert_eq(str(off_bundle.get("author", {}).get("mode", "")), "external_contributor", "offline export defaults to external_contributor")
	t.assert_eq(spy.calls.size(), 0, "offline export makes ZERO network calls")

	# Connected hub provides sim_sha via /api/auth/status
	var hub_sha := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	var repo_live_sha := "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	spy.set_response("GET", "/api/auth/status", {
		"ok": true,
		"status": 200,
		"data": {"authenticated": true, "role": "owner", "sim_sha": hub_sha},
	})
	spy.set_response("GET", "/api/repos", {
		"ok": true,
		"status": 200,
		"data": {"repos": [{"id": "humanoid-robotics", "zone_id": "workshop", "user_head": repo_live_sha}]},
	})
	spy.set_response("GET", "/api/feeds", {"ok": true, "status": 200, "data": {"repos": {}, "verified_anchors": {}}})
	spy.set_response("GET", "/api/anthro/policies", {"ok": true, "status": 200, "data": {"policies": []}})
	hub.detect_and_connect()

	t.assert_eq(hub.sim_sha, hub_sha, "hub_client reads sim_sha from /api/auth/status")
	var online_built := main.build_promotion_bundle("workshop_experiments", "", "Online note", "policy_direction")
	var online_bundle: Dictionary = online_built.get("bundle", {})
	t.assert_true(bool(online_built.get("sim_sha_pinned", false)), "online hub sim_sha is pinned")
	t.assert_eq(str(online_bundle.get("sim_sha", "")), hub_sha, "bundle prefers hub sim_sha when no explicit arg")
	t.assert_eq(str(online_bundle.get("repo_sha", "")), repo_live_sha, "bundle reads live repo user_head")
	t.assert_eq(str(online_bundle.get("author", {}).get("mode", "")), "single_user", "connected owner defaults to single_user")

	# Explicit 40-hex arg overrides hub_client.sim_sha
	var exp_sha := "cccccccccccccccccccccccccccccccccccccccc"
	var exp_built := main.build_promotion_bundle("workshop_experiments", "", "Explicit note", "fleet_dispatch", exp_sha)
	t.assert_eq(str(exp_built.get("bundle", {}).get("sim_sha", "")), exp_sha, "explicit 40-hex sim_sha overrides hub_client.sim_sha")

	_free_node(main)
	_free_node(hub)


func _test_hud_workshop_promotion_buttons_and_preserved_seams(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.robots.run_humanoid_experiment("atlas-01", "thermal_wear_stress", "lunar_baseline", 0.165, 1.0)
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()

	var hud := HudController.new()
	t.tree.root.add_child(hud)
	hud.setup(sim, null, null, null, null, null, null, null, null, hub)
	hud.open_panel("workshop")

	t.assert_true(hud._ws_exp_save_repo_btn != null, "preserved WorkshopExpSaveRepoBtn exists")
	t.assert_true(hud._ws_exp_promote_btn != null, "WorkshopExpPromoteBtn exists")
	t.assert_true(hud._ws_exp_export_contrib_btn != null, "WorkshopExpExportContribBtn exists")
	t.assert_true(hud._ws_promote_direction_opt != null, "WorkshopPromoteDirectionOption exists")
	t.assert_true(hud._ws_promote_notes_input != null, "WorkshopPromoteNotesInput exists")

	t.assert_eq(str(hud._ws_exp_save_repo_btn.name), "WorkshopExpSaveRepoBtn", "WorkshopExpSaveRepoBtn name preserved")
	t.assert_eq(str(hud._ws_exp_promote_btn.name), "WorkshopExpPromoteBtn", "WorkshopExpPromoteBtn name exact")
	t.assert_eq(hud._ws_exp_promote_btn.text, "Promote Run / Direction", "WorkshopExpPromoteBtn text exact")
	t.assert_eq(str(hud._ws_exp_export_contrib_btn.name), "WorkshopExpExportContribBtn", "WorkshopExpExportContribBtn name exact")
	t.assert_eq(hud._ws_exp_export_contrib_btn.text, "Export Contribution Bundle", "WorkshopExpExportContribBtn text exact")

	t.assert_true(_is_pure_ascii(hud._ws_exp_promote_btn.text), "promote button text is pure ASCII")
	t.assert_true(_is_pure_ascii(hud._ws_exp_export_contrib_btn.text), "export contrib button text is pure ASCII")

	# Offline states
	t.assert_true(hud._ws_exp_save_repo_btn.disabled, "Save Run to Live Repo disabled offline")
	t.assert_true(hud._ws_exp_promote_btn.disabled, "Promote Run / Direction disabled offline")
	t.assert_false(hud._ws_exp_export_contrib_btn.disabled, "Export Contribution Bundle enabled offline")

	# Preserved seam: build_lab_artifact_payload & request_save_experiment_artifact
	var legacy_built := hud.build_lab_artifact_payload("workshop_experiments")
	t.assert_eq(str(legacy_built.get("repo_id", "")), "humanoid-robotics", "legacy build_lab_artifact_payload preserved")
	var legacy_off := hud.request_save_experiment_artifact("workshop_experiments")
	t.assert_false(bool(legacy_off.get("ok", true)), "legacy request_save_experiment_artifact fail-closed offline")
	t.assert_eq(str(legacy_off.get("reason", "")), "hub_offline", "legacy reason preserved")

	# HUD offline export + fail-closed promote
	hud._ws_promote_notes_input.text = "Workshop HUD note"
	var exp_res := hud.request_export_promotion_bundle("workshop_experiments")
	t.assert_true(bool(exp_res.get("ok", false)), "HUD request_export_promotion_bundle succeeds offline")
	t.assert_false(hud._last_exported_promotion_bundle_json.is_empty(), "HUD caches exported bundle JSON")
	var prom_off := hud.request_promote_run_direction("workshop_experiments")
	t.assert_false(bool(prom_off.get("ok", true)), "HUD request_promote_run_direction fail-closed offline")
	t.assert_eq(str(prom_off.get("reason", "")), "hub_offline", "HUD promote offline reason is hub_offline")

	_free_node(hud)
	_free_node(hub)


func _test_hub_promote_flow_and_ws_event(t: TestHarness) -> void:
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()
	var spy := SpyPromoteTransport.new()
	hub.set_transport(spy)

	var main := Main.new()
	main.sim = SettlementSim.new()
	main.sim.robots.run_humanoid_experiment("atlas-01", "vascular_skin_flex", "lunar_baseline", 0.165, 1.0)
	main.hub_client = hub
	main.invoke_bridge_method("listBrowserSlots", []) # ensure main stays side-effect free

	# 1. Spectator role -> owner_auth_required with ZERO POSTs
	spy.set_response("GET", "/api/auth/status", {"ok": true, "status": 200, "data": {"authenticated": true, "role": "spectator"}})
	spy.set_response("GET", "/api/repos", {"ok": true, "status": 200, "data": {"repos": []}})
	spy.set_response("GET", "/api/feeds", {"ok": true, "status": 200, "data": {"repos": {}, "verified_anchors": {}}})
	spy.set_response("GET", "/api/anthro/policies", {"ok": true, "status": 200, "data": {"policies": []}})
	hub.detect_and_connect()
	var calls_before_spec := spy.calls.size()
	var spec_res := main.promote_run_direction("workshop_experiments", "Spectator attempt", "benchmark_run")
	t.assert_false(bool(spec_res.get("ok", true)), "spectator promote fails closed")
	t.assert_eq(str(spec_res.get("reason", "")), "owner_auth_required", "spectator promote returns owner_auth_required")
	t.assert_eq(spy.calls.size(), calls_before_spec, "spectator promote makes ZERO POSTs")

	# 2. Owner role -> POST /api/repos/humanoid-robotics/promote
	var hub_sha := "dddddddddddddddddddddddddddddddddddddddd"
	spy.set_response("GET", "/api/auth/status", {
		"ok": true,
		"status": 200,
		"data": {"authenticated": true, "role": "owner", "sim_sha": hub_sha},
	})
	spy.set_response("POST", "/api/repos/humanoid-robotics/promote", {
		"ok": true,
		"status": 200,
		"data": {
			"ok": true,
			"contribution_id": "contrib-benchmark-run-d001-r01-12345678",
			"relpath": "experiments/settlement_runs/contrib-benchmark-run-d001-r01-12345678.json",
			"sha256": "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
			"bytes": 1024,
			"committed": true,
			"commit_sha": "ffffffffffffffffffffffffffffffffffffffff",
			"branch": "settlement-sim/live",
		},
	})
	hub.detect_and_connect()

	var emitted: Array = []
	hub.contribution_promoted.connect(func(lk: String, res: Dictionary) -> void:
		emitted.append({"lab_key": lk, "result": res})
	)

	var prom_res := main.promote_run_direction("workshop_experiments", "Promoted benchmark run", "benchmark_run")
	t.assert_true(bool(prom_res.get("ok", false)), "owner promote_run_direction succeeds")
	t.assert_eq(emitted.size(), 1, "contribution_promoted signal emitted once")

	var promote_call := {}
	for c in spy.calls:
		if str(c.get("method", "")) == "POST" and str(c.get("path", "")).begins_with("/api/repos/humanoid-robotics/promote"):
			promote_call = c
	t.assert_false(promote_call.is_empty(), "POST /api/repos/humanoid-robotics/promote dispatched")
	var sent_body: Dictionary = promote_call.get("body", {})
	t.assert_eq(str(sent_body.get("schema", "")), "settlement-sim/contribution/1", "promoted body carries schema")
	t.assert_eq(str(sent_body.get("sim_sha", "")), hub_sha, "promoted body uses resolved hub sim_sha")
	t.assert_true(bool(sent_body.get("simulation_only", false)), "promoted body enforces simulation_only=true")
	t.assert_false(bool(sent_body.get("physical_operation_authorized", true)), "promoted body enforces physical_operation_authorized=false")

	# 3. WS repo.contribution_promoted event updates last_promotion_results & emits signal (when distinct SHA)
	hub._handle_ws_event({
		"type": "repo.contribution_promoted",
		"repo_id": "humanoid-robotics",
		"contribution_id": "contrib-ws-001",
		"relpath": "experiments/settlement_runs/contrib-ws-001.json",
		"sha256": "1111111111111111111111111111111111111111111111111111111111111111",
		"commit_sha": "2222222222222222222222222222222222222222",
	})
	t.assert_eq(emitted.size(), 2, "WS repo.contribution_promoted emits contribution_promoted")
	var last_p := hub.get_last_promotion_result("workshop_experiments")
	t.assert_eq(str(last_p.get("contribution_id", "")), "contrib-ws-001", "last_promotion_results updated from WS")

	_free_node(main)
	_free_node(hub)
