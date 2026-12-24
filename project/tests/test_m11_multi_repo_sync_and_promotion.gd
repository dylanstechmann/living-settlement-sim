extends RefCounted

const Main = preload("res://scripts/main.gd")
const SettlementSim = preload("res://sim_core/settlement_sim.gd")


func _free_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


class SpyM11Transport:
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
	_test_companion_pins_and_no_anthro_sha_leak(t)
	_test_three_layer_parity_and_repo_aware_validation(t)
	_test_hud_bio_labs_promotion_and_workbench_sync_summary(t)
	_test_hub_client_sync_status_and_promotions_history(t)


func _is_pure_ascii(s: String) -> bool:
	for i in range(s.length()):
		if s.unicode_at(i) > 127:
			return false
	return true


func _test_companion_pins_and_no_anthro_sha_leak(t: TestHarness) -> void:
	var anthro_sha := RobotFleetSim.read_pinned_companion_repo_sha("humanoid-robotics")
	t.assert_true(RobotFleetSim.is_valid_nonzero_hex_sha(anthro_sha), "humanoid-robotics pinned SHA valid")

	var companion_ids: Array[String] = [
		"reversible-iris-color-change",
		"base-editing-hub",
		"bioprinting-workbench",
		"anagen",
		"regen-workbench",
		"artificial-womb-models",
		"dog-walk-potty-machines",
	]
	for rid in companion_ids:
		var sha := RobotFleetSim.read_pinned_companion_repo_sha(rid)
		t.assert_true(RobotFleetSim.is_valid_nonzero_hex_sha(sha), "%s has valid 40-hex pinned SHA" % rid)
		t.assert_true(sha != anthro_sha, "%s pinned SHA does not match humanoid-robotics Anthro SHA" % rid)

	t.assert_eq(RobotFleetSim.read_pinned_companion_repo_sha("rural-florida-agriculture"), "", "unpinned repo returns empty SHA")
	t.assert_eq(RobotFleetSim.read_pinned_companion_repo_sha("nonexistent-repo"), "", "unknown repo returns empty SHA")

	# HubClient.resolve_repo_sha offline must NEVER fall back to Anthro SHA for non-humanoid repos
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()
	t.assert_eq(hub.resolve_repo_sha("bioprinting"), RobotFleetSim.read_pinned_companion_repo_sha("bioprinting-workbench"), "bioprinting resolves its own pin")
	t.assert_eq(hub.resolve_repo_sha("regen"), RobotFleetSim.read_pinned_companion_repo_sha("regen-workbench"), "regen resolves its own pin")
	t.assert_eq(hub.resolve_repo_sha("iris"), RobotFleetSim.read_pinned_companion_repo_sha("reversible-iris-color-change"), "iris resolves its own pin")
	t.assert_eq(hub.resolve_repo_sha("base_editing"), RobotFleetSim.read_pinned_companion_repo_sha("base-editing-hub"), "base_editing resolves its own pin")
	t.assert_eq(hub.resolve_repo_sha("anagen"), RobotFleetSim.read_pinned_companion_repo_sha("anagen"), "anagen resolves its own pin")
	t.assert_eq(hub.resolve_repo_sha("grow"), "", "unpinned grow repo offline does not leak Anthro SHA")
	_free_node(hub)


func _test_three_layer_parity_and_repo_aware_validation(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var base := sim.robots.build_promotion_bundle_payload({
		"repo_id": "humanoid-robotics",
		"sim_sha": "auto",
		"repo_sha": "auto",
		"author_handle": "h".repeat(128),
		"author_mode": "external_contributor",
		"direction": "benchmark_run",
		"notes": "Parity check with auto SHAs and 128-char handle.",
	})
	var val_auto := RobotFleetSim.validate_promotion_bundle_dict(base, "humanoid-robotics")
	t.assert_true(bool(val_auto.get("ok", false)), "validator accepts sim_sha=auto, repo_sha=auto, and 128-char handle")

	var dict_dir := base.duplicate(true)
	dict_dir["direction"] = {"kind": "covering_trade", "target": "bioprinted_skin"}
	t.assert_true(bool(RobotFleetSim.validate_promotion_bundle_dict(dict_dir, "humanoid-robotics").get("ok", false)), "validator accepts dict direction")

	# Over-128 handle rejected
	var bad_handle := base.duplicate(true)
	bad_handle["author"] = {"handle": "h".repeat(129), "mode": "single_user"}
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(bad_handle, "humanoid-robotics").get("ok", true)), "validator rejects 129-char handle")

	# Reserved stems rejected
	for reserved_id in ["schema", "schema.contribution-v1", "example_valid_contribution", "readme", "README"]:
		var r_bad := base.duplicate(true)
		r_bad["contribution_id"] = reserved_id
		t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(r_bad, "humanoid-robotics").get("ok", true)), "validator rejects reserved id %s" % reserved_id)

	# Cross-repo direction enforcement
	var bp_bad_dir := base.duplicate(true)
	bp_bad_dir["direction"] = "pk_optics_scenario"
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(bp_bad_dir, "bioprinting-workbench").get("ok", true)), "bioprinting rejects pk_optics_scenario")

	# Bioprinting boundary enforcement
	var bp_ok := base.duplicate(true)
	bp_ok["direction"] = "extrusion_parameter_sweep"
	bp_ok["metrics"] = {
		"claimsTissueViability": false,
		"claimsPrintability": false,
		"biologicalMaterialPresent": false,
		"clinicalOrSurgicalRelease": false,
		"publicationReviewStatus": "not-approved",
	}
	t.assert_true(bool(RobotFleetSim.validate_promotion_bundle_dict(bp_ok, "bioprinting-workbench").get("ok", false)), "bioprinting accepts domain-safe bundle")

	var bp_bad_pub := bp_ok.duplicate(true)
	bp_bad_pub["metrics"] = (bp_ok["metrics"] as Dictionary).duplicate(true)
	bp_bad_pub["metrics"]["publicationReviewStatus"] = "approved"
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(bp_bad_pub, "bioprinting-workbench").get("ok", true)), "bioprinting rejects publicationReviewStatus=approved")

	# Regen boundary enforcement
	var rg_bad := base.duplicate(true)
	rg_bad["direction"] = "virtual_cell_dry_run"
	rg_bad["metrics"] = {"scientific_review": "peer_reviewed"}
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(rg_bad, "regen-workbench").get("ok", true)), "regen rejects altered scientific_review")

	# Iris boundary enforcement
	var iris_bad := base.duplicate(true)
	iris_bad["direction"] = "pk_optics_scenario"
	iris_bad["metrics"] = {"pooled_across_scenarios": true}
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(iris_bad, "reversible-iris-color-change").get("ok", true)), "iris rejects pooled_across_scenarios=true")

	# Base Editing boundary enforcement
	var beh_bad := base.duplicate(true)
	beh_bad["direction"] = "locus_analysis"
	beh_bad["metrics"] = {"guide_design_or_protocol_provided": true}
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(beh_bad, "base-editing-hub").get("ok", true)), "base-editing rejects guide_design_or_protocol_provided=true")

	# Anagen boundary enforcement
	var an_bad := base.duplicate(true)
	an_bad["direction"] = "follicle_atlas_note"
	an_bad["metrics"] = {"authorizing": false, "human_owner_approval_required": false}
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(an_bad, "anagen").get("ok", true)), "anagen rejects human_owner_approval_required=false")

	var an_bad_ref := base.duplicate(true)
	an_bad_ref["direction"] = "follicle_atlas_note"
	an_bad_ref["notes"] = "Reference to " + "geroscience" + "-compound-atlas"
	t.assert_false(bool(RobotFleetSim.validate_promotion_bundle_dict(an_bad_ref, "anagen").get("ok", true)), "anagen rejects cross-atlas coupling")


func _test_hud_bio_labs_promotion_and_workbench_sync_summary(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()

	var hud := HudController.new()
	t.tree.root.add_child(hud)
	hud.setup(sim, null, null, null, null, null, null, null, null, hub)
	hud.open_panel("bio_labs")

	# Verify Bioprinting & Regen promote/export buttons exist and are pure ASCII
	t.assert_true(hud._bp_promote_btn != null, "BioprintPromoteContribBtn exists")
	t.assert_true(hud._bp_export_contrib_btn != null, "BioprintExportContribBtn exists")
	t.assert_true(hud._regen_promote_btn != null, "RegenPromoteContribBtn exists")
	t.assert_true(hud._regen_export_contrib_btn != null, "RegenExportContribBtn exists")
	t.assert_true(_is_pure_ascii(hud._bp_promote_btn.text), "BioprintPromoteContribBtn ASCII")
	t.assert_true(_is_pure_ascii(hud._regen_promote_btn.text), "RegenPromoteContribBtn ASCII")
	t.assert_true(hud._bp_promote_btn.disabled, "BioprintPromoteContribBtn disabled offline")
	t.assert_false(hud._bp_export_contrib_btn.disabled, "BioprintExportContribBtn enabled offline")
	t.assert_true(hud._regen_promote_btn.disabled, "RegenPromoteContribBtn disabled offline")
	t.assert_false(hud._regen_export_contrib_btn.disabled, "RegenExportContribBtn enabled offline")

	# Verify build_promotion_bundle per lab produces valid domain-compliant bundles
	var bp_built := hud.build_promotion_bundle("bioprinting")
	t.assert_true(bool(bp_built.get("ok", false)), "bioprinting bundle built")
	t.assert_eq(str(bp_built.get("repo_id", "")), "bioprinting-workbench", "bioprinting repo_id exact")
	var bp_bundle: Dictionary = bp_built.get("bundle", {})
	t.assert_eq(str(bp_bundle.get("direction", "")), "extrusion_parameter_sweep", "bioprinting default direction")
	t.assert_eq(str(bp_bundle.get("repo_sha", "")), RobotFleetSim.read_pinned_companion_repo_sha("bioprinting-workbench"), "bioprinting uses pinned bioprinting SHA")
	t.assert_true(bool(RobotFleetSim.validate_promotion_bundle_dict(bp_bundle, "bioprinting-workbench").get("ok", false)), "bioprinting bundle passes repo-aware validator")

	var rg_built := hud.build_promotion_bundle("regen")
	t.assert_true(bool(rg_built.get("ok", false)), "regen bundle built")
	t.assert_eq(str(rg_built.get("repo_id", "")), "regen-workbench", "regen repo_id exact")
	var rg_bundle: Dictionary = rg_built.get("bundle", {})
	t.assert_eq(str(rg_bundle.get("direction", "")), "virtual_cell_dry_run", "regen default direction")
	t.assert_eq(str(rg_bundle.get("repo_sha", "")), RobotFleetSim.read_pinned_companion_repo_sha("regen-workbench"), "regen uses pinned regen SHA")
	t.assert_true(bool(RobotFleetSim.validate_promotion_bundle_dict(rg_bundle, "regen-workbench").get("ok", false)), "regen bundle passes repo-aware validator")

	# Regen telemetry artifact builder targets regen-workbench
	var rg_art := hud.build_lab_artifact_payload("regen")
	t.assert_eq(str(rg_art.get("repo_id", "")), "regen-workbench", "regen artifact targets regen-workbench")
	t.assert_true(str(rg_art.get("filename", "")).ends_with(".json"), "regen artifact filename ends with .json")

	# LabWorkbenchPanel offline sync summary lists all 8 pinned labs
	hud.open_panel("lab_workbench")
	t.assert_true(hud._wb_sync_summary_label != null, "WorkbenchSyncSummaryLabel exists")
	var txt := hud._wb_sync_summary_label.text
	for rid in [
		"humanoid-robotics",
		"anagen",
		"artificial-womb-models",
		"base-editing-hub",
		"bioprinting-workbench",
		"dog-walk-potty-machines",
		"regen-workbench",
		"reversible-iris-color-change",
	]:
		t.assert_true(txt.contains(rid), "WorkbenchSyncSummaryLabel mentions %s offline" % rid)

	# Read-only pinned labs without upstream intake directions must display "read-only pin"
	# and never leak all 24 unrelated promotion directions from other repos.
	var rendered_lines := txt.split("\n")
	for ro_rid in ["artificial-womb-models", "dog-walk-potty-machines"]:
		var matched_line := ""
		for line in rendered_lines:
			if line.contains(ro_rid):
				matched_line = line
				break
		t.assert_true(not matched_line.is_empty(), "Rendered line found for %s" % ro_rid)
		t.assert_true(matched_line.contains("directions: read-only pin"), "%s shows read-only pin" % ro_rid)
		t.assert_false(matched_line.contains("benchmark_run"), "%s must not show benchmark_run" % ro_rid)
		t.assert_false(matched_line.contains("pk_optics_scenario"), "%s must not show pk_optics_scenario" % ro_rid)

	_free_node(hud)
	_free_node(hub)


func _test_hub_client_sync_status_and_promotions_history(t: TestHarness) -> void:
	var hub := HubClient.new()
	t.tree.root.add_child(hub)
	hub.setup()
	var spy := SpyM11Transport.new()
	hub.set_transport(spy)

	var hub_sha := "a".repeat(40)
	spy.set_response("GET", "/api/auth/status", {
		"ok": true,
		"status": 200,
		"data": {"authenticated": true, "role": "owner", "sim_sha": hub_sha},
	})
	spy.set_response("GET", "/api/repos", {"ok": true, "status": 200, "data": {"repos": []}})
	spy.set_response("GET", "/api/feeds", {"ok": true, "status": 200, "data": {"repos": {}, "verified_anchors": {}}})
	spy.set_response("GET", "/api/sync-status", {
		"ok": true,
		"status": 200,
		"data": {
			"ok": true,
			"summary": {"pinned_repos": 6, "intake_ready": 6, "total_promotions": 2},
			"repos": [
				{
					"repo_id": "bioprinting-workbench",
					"pinned": true,
					"pinned_sha": "b".repeat(40),
					"drift_state": "pinned",
					"intake_ready": true,
					"promoted_count": 2,
					"ledger_promotion_count": 2,
				}
			],
		},
	})
	spy.set_response("GET", "/api/promotions?limit=50", {
		"ok": true,
		"status": 200,
		"data": {
			"ok": true,
			"promotions": [
				{
					"contribution_id": "contrib-bp-0001",
					"repo_id": "bioprinting-workbench",
					"direction": "extrusion_parameter_sweep",
				}
			],
		},
	})
	spy.set_response("POST", "/api/auth/logout", {"ok": true, "status": 200, "data": {"ok": true}})

	hub.detect_and_connect()
	var s_res := hub.fetch_sync_status()
	t.assert_true(bool(s_res.get("ok", false)), "fetch_sync_status succeeds")
	t.assert_eq(int(hub.get_sync_status().get("summary", {}).get("pinned_repos", 0)), 6, "sync_status_payload records 6 pinned repos")

	var p_res := hub.fetch_promotions()
	t.assert_true(bool(p_res.get("ok", false)), "fetch_promotions succeeds")
	t.assert_eq(hub.get_promotions_history().size(), 1, "promotions_history populated")

	# Logout clears sync_status_payload and promotions_history
	hub.logout()
	t.assert_true(hub.get_sync_status().is_empty(), "logout clears sync_status_payload")
	t.assert_true(hub.get_promotions_history().is_empty(), "logout clears promotions_history")

	_free_node(hub)
