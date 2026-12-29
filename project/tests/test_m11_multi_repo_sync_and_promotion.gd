extends RefCounted

const Main = preload("res://scripts/main.gd")
const SettlementSim = preload("res://sim_core/settlement_sim.gd")


func _free_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


func _assert_pinned_card_focus_parity(
	t: TestHarness, card: PanelContainer, lbl: RichTextLabel, label_name: String
) -> void:
	var scroll := card.get_parent().get_parent() as ScrollContainer
	t.assert_true(scroll != null and scroll.follow_focus, "%s parent ScrollContainer enables follow_focus" % label_name)
	t.assert_eq(card.focus_mode, Control.FOCUS_ALL, "%s sets FOCUS_ALL" % label_name)
	t.assert_eq(lbl.mouse_filter, Control.MOUSE_FILTER_PASS, "%s label sets MOUSE_FILTER_PASS" % label_name)
	t.assert_false(card.accessibility_name.strip_edges().is_empty(), "%s sets non-empty accessibility_name" % label_name)
	t.assert_false(card.accessibility_description.strip_edges().is_empty(), "%s sets non-empty accessibility_description" % label_name)
	t.assert_false(card.accessibility_description.contains("[b]"), "%s accessibility_description strips BBCode tags" % label_name)
	card.grab_focus()
	t.assert_true(card.has_focus(), "%s accepts keyboard focus" % label_name)
	var fsb := card.get_theme_stylebox("panel") as StyleBoxFlat
	t.assert_true(fsb != null and fsb.border_color == HudController.COL_CYAN and fsb.border_width_top == 2, "%s shows cyan 2px focus border" % label_name)
	card.release_focus()
	var nsb := card.get_theme_stylebox("panel") as StyleBoxFlat
	t.assert_true(nsb != null and nsb.border_color == HudController.COL_BORDER and nsb.border_width_top == 1, "%s restores normal 1px border" % label_name)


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
		"uniStemCourseSimulators",
		"aerial-workload-study",
		"follow-me-drone-agent",
		"geroscience-compound-atlas",
		"diaper-changing-machines",
	]
	var pinned_ids := RobotFleetSim.get_pinned_companion_repo_ids()
	t.assert_eq(pinned_ids.size(), 13, "get_pinned_companion_repo_ids returns all 13 pinned repos from manifests")
	t.assert_eq(pinned_ids[0], "humanoid-robotics", "humanoid-robotics is listed first in pinned companion IDs")
	for rid in companion_ids:
		t.assert_true(pinned_ids.has(rid), "get_pinned_companion_repo_ids includes %s" % rid)
		var sha := RobotFleetSim.read_pinned_companion_repo_sha(rid)
		t.assert_true(RobotFleetSim.is_valid_nonzero_hex_sha(sha), "%s has valid 40-hex pinned SHA" % rid)
		t.assert_eq(RobotFleetSim.read_pinned_companion_repo_sha(rid), sha, "%s cached pinned SHA matches repeated read" % rid)
		t.assert_true(sha != anthro_sha, "%s pinned SHA does not match humanoid-robotics Anthro SHA" % rid)

	# read_pinned_companion_summary loads pinned summary JSON safely and rejects traversal/unknown IDs
	var awm_sum := RobotFleetSim.read_pinned_companion_summary("artificial-womb-models")
	t.assert_eq(int((awm_sum.get("verified_anchors", {}) as Dictionary).get("awm_source_count", 0)), 54, "AWM summary reports 54 D29 sources")
	var dwpm_sum := RobotFleetSim.read_pinned_companion_summary("dog-walk-potty-machines")
	t.assert_eq(int((dwpm_sum.get("verified_anchors", {}) as Dictionary).get("dwpm_hil_passed_count", 0)), 17, "DWPM summary reports 17 HIL passes")
	var iris_sum := RobotFleetSim.read_pinned_companion_summary("reversible-iris-color-change")
	t.assert_eq(int((iris_sum.get("verified_anchors", {}) as Dictionary).get("iris_bace_triage_library_rows", 0)), 93, "Iris summary reports 93 BACE triage rows")
	t.assert_eq(int((iris_sum.get("verified_anchors", {}) as Dictionary).get("iris_bace_wave29_output_count", 0)), 8, "Iris summary reports 8 Wave 29 audit outputs")
	var bp_sum := RobotFleetSim.read_pinned_companion_summary("bioprinting-workbench")
	t.assert_eq(int((bp_sum.get("verified_anchors", {}) as Dictionary).get("bioprint_gpu_study_count", 0)), 4, "bioprinting summary reports 4 synthetic GPU studies")
	var uni_sum := RobotFleetSim.read_pinned_companion_summary("uniStemCourseSimulators")
	t.assert_eq(int((uni_sum.get("verified_anchors", {}) as Dictionary).get("unistem_degree_track_count", 0)), 24, "uniStem summary reports 24 degree tracks")
	t.assert_eq(int((uni_sum.get("verified_anchors", {}) as Dictionary).get("unistem_pathway_count", 0)), 11, "uniStem summary reports 11 pathways")
	t.assert_eq(int((uni_sum.get("verified_anchors", {}) as Dictionary).get("unistem_mapped_course_count", 0)), 102, "uniStem summary reports 102 mapped courses")
	var uni_tgc: Dictionary = (uni_sum.get("domain_summary", {}) as Dictionary).get("track_group_counts", {}) as Dictionary
	t.assert_eq(int(uni_tgc.get("mission", -1)), 4, "uniStem summary reports 4 mission tracks")
	t.assert_eq(int(uni_tgc.get("discipline", -1)), 20, "uniStem summary reports 20 discipline tracks")
	var gca_sum := RobotFleetSim.read_pinned_companion_summary("geroscience-compound-atlas")
	var gca_va: Dictionary = gca_sum.get("verified_anchors", {}) as Dictionary
	var gca_ds: Dictionary = gca_sum.get("domain_summary", {}) as Dictionary
	var gca_sb: Dictionary = gca_ds.get("safety_boundaries", {}) as Dictionary
	t.assert_eq(int(gca_va.get("gca_program_count", 0)), 10, "GCA summary reports 10 programs")
	t.assert_eq(int(gca_va.get("gca_record_count", 0)), 28, "GCA summary reports 28 records")
	t.assert_eq(int(gca_va.get("gca_dataset_count", 0)), 3, "GCA summary reports 3 datasets")
	t.assert_eq(int(gca_va.get("gca_role_category_count", 0)), 4, "GCA summary reports 4 role categories")
	t.assert_eq(int(gca_va.get("gca_input_provenance_count", 0)), 3, "GCA summary reports 3 input_provenance entries")
	t.assert_eq(int(gca_va.get("gca_limit_count", 0)), 5, "GCA summary reports 5 explicit limits")
	t.assert_eq(str(gca_ds.get("snapshot_date", "")), "2026-10-09", "GCA summary reports snapshot_date 2026-10-09")
	t.assert_false(bool(gca_sb.get("human_administration_selected", true)), "GCA boundary human_administration_selected is false")
	t.assert_false(bool(gca_sb.get("drug_or_evidence_ranking", true)), "GCA boundary drug_or_evidence_ranking is false")
	t.assert_false(bool(gca_sb.get("clinical_or_therapeutic_authorized", true)), "GCA boundary clinical_or_therapeutic_authorized is false")
	t.assert_true(bool(gca_sb.get("simulation_only", false)), "GCA boundary simulation_only is true")
	var aws_sum := RobotFleetSim.read_pinned_companion_summary("aerial-workload-study")
	t.assert_eq(int((aws_sum.get("verified_anchors", {}) as Dictionary).get("aws_preflight_check_count", 0)), 12, "AWS summary reports 12 preflight checks")
	t.assert_eq(int((aws_sum.get("verified_anchors", {}) as Dictionary).get("aws_leo_16orbit_eclipse_collisions", -1)), 0, "AWS summary reports 0 LEO eclipse collisions")
	var fmd_sum := RobotFleetSim.read_pinned_companion_summary("follow-me-drone-agent")
	t.assert_eq(int((fmd_sum.get("verified_anchors", {}) as Dictionary).get("fmd_spc_total_batches", 0)), 48, "FMD summary reports 48 R3 SPC batches")
	t.assert_eq(int((fmd_sum.get("verified_anchors", {}) as Dictionary).get("fmd_lip_clearing_rows", 0)), 10, "FMD summary reports 10 clearing lip-trade rows")
	t.assert_eq(int((fmd_sum.get("verified_anchors", {}) as Dictionary).get("fmd_spc_adversarial_accepted", -1)), 0, "FMD summary reports 0 adversarial accepted")
	t.assert_near(float((fmd_sum.get("verified_anchors", {}) as Dictionary).get("drone_tag_enclosure_pla_g", -1.0)), 13.33, 1e-4, "FMD summary reports 13.33 g baseline tag enclosure PLA")
	t.assert_eq(str((fmd_sum.get("domain_summary", {}) as Dictionary).get("hardware_readiness", "")), "R0", "FMD summary reports hardware_readiness R0")
	var dcm_sum := RobotFleetSim.read_pinned_companion_summary("diaper-changing-machines")
	var dcm_va: Dictionary = dcm_sum.get("verified_anchors", {}) as Dictionary
	var dcm_ds: Dictionary = dcm_sum.get("domain_summary", {}) as Dictionary
	var dcm_sb: Dictionary = dcm_ds.get("safety_boundaries", {}) as Dictionary
	t.assert_eq(int(dcm_va.get("dcm_machine_count", 0)), 14, "DCM summary reports 14 machine concepts")
	t.assert_eq(int(dcm_va.get("dcm_tier_a_automated_count", 0)), 5, "DCM summary reports 5 Tier A automated concepts")
	t.assert_eq(int(dcm_va.get("dcm_tier_a_zero_elec_count", 0)), 2, "DCM summary reports 2 Tier A zero-elec concepts")
	t.assert_eq(int(dcm_va.get("dcm_tier_b_count", 0)), 3, "DCM summary reports 3 Tier B concepts")
	t.assert_eq(int(dcm_va.get("dcm_tier_c_count", 0)), 4, "DCM summary reports 4 Tier C concepts")
	t.assert_eq(int(dcm_va.get("dcm_btp_rehearsal_passed", 0)), 30, "DCM summary reports 30 BTP rehearsal passes")
	t.assert_eq(int(dcm_va.get("dcm_btp_rehearsal_total", 0)), 30, "DCM summary reports 30 BTP rehearsal total")
	t.assert_eq(int(dcm_va.get("dcm_closed_loop_fault_scenario_count", 0)), 9, "DCM summary reports 9 closed-loop fault scenarios")
	t.assert_eq(str(dcm_ds.get("mujoco_version", "")), "4.1.0", "DCM summary reports MuJoCo 4.1.0")
	t.assert_eq(str(dcm_sb.get("hardware_status", "")), "unmeasured", "DCM boundary hardware_status is unmeasured")
	t.assert_true(bool(dcm_sb.get("simulation_only", false)), "DCM boundary simulation_only is true")
	t.assert_false(bool(dcm_sb.get("physical_operation_authorized", true)), "DCM boundary physical_operation_authorized is false")
	for bad_rid in ["", "../catalog", "a/b", "a\\b", "nonexistent-repo"]:
		t.assert_true(RobotFleetSim.read_pinned_companion_summary(bad_rid).is_empty(), "read_pinned_companion_summary rejects %s" % bad_rid)

	# Cache isolation: mutating a returned summary dictionary must not corrupt subsequent reads
	var awm_mut := RobotFleetSim.read_pinned_companion_summary("artificial-womb-models")
	awm_mut["source_commit_sha"] = "mutated"
	var awm_fresh := RobotFleetSim.read_pinned_companion_summary("artificial-womb-models")
	t.assert_true(str(awm_fresh.get("source_commit_sha", "")) != "mutated", "read_pinned_companion_summary returns isolated copy")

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
	var uni_repo_desc := str(hub.get_repo("uniStemCourseSimulators").get("description", ""))
	t.assert_true(uni_repo_desc.to_lower().contains("self-study degree tracks") and uni_repo_desc.to_lower().contains("non-credential"), "HubClient static catalog uniStem description is evergreen and states non-credential self-study planning")
	var gca_repo := hub.get_repo("geroscience-compound-atlas")
	t.assert_eq(str(gca_repo.get("feed_adapter", "")), "geroscience_compound_atlas", "HubClient static catalog wires geroscience_compound_atlas adapter")
	t.assert_true(str(gca_repo.get("description", "")).to_lower().contains("no human administration"), "HubClient static catalog GCA description states no human administration")
	var dcm_repo := hub.get_repo("diaper-changing-machines")
	t.assert_eq(str(dcm_repo.get("feed_adapter", "")), "diaper_changing_machines", "HubClient static catalog wires diaper_changing_machines adapter")
	t.assert_eq(str(dcm_repo.get("zone_id", "")), "bio_wing", "HubClient static catalog places diaper-changing-machines in bio_wing")
	t.assert_true(str(dcm_repo.get("description", "")).to_lower().contains("unmeasured"), "HubClient static catalog DCM description states unmeasured hardware")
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

	# LabWorkbenchPanel offline sync summary lists all 13 pinned labs
	hud.open_panel("lab_workbench")
	t.assert_true(hud._wb_sync_summary_label != null, "WorkbenchSyncSummaryLabel exists")
	var wb_title := hud.find_child("WorkbenchSyncTitle", true, false) as Label
	t.assert_true(wb_title != null and wb_title.text.contains("(13 PINNED LABS)"), "LabWorkbenchPanel sync header reflects 13 PINNED LABS")
	var txt := hud._wb_sync_summary_label.text
	for rid in [
		"humanoid-robotics",
		"aerial-workload-study",
		"anagen",
		"artificial-womb-models",
		"base-editing-hub",
		"bioprinting-workbench",
		"diaper-changing-machines",
		"dog-walk-potty-machines",
		"follow-me-drone-agent",
		"geroscience-compound-atlas",
		"regen-workbench",
		"reversible-iris-color-change",
		"uniStemCourseSimulators",
	]:
		t.assert_true(txt.contains(rid), "WorkbenchSyncSummaryLabel mentions %s offline" % rid)

	# Read-only pinned labs without upstream intake directions must display "read-only pin"
	# and never leak all 24 unrelated promotion directions from other repos.
	var rendered_lines := txt.split("\n")
	for ro_rid in [
		"artificial-womb-models",
		"diaper-changing-machines",
		"dog-walk-potty-machines",
		"uniStemCourseSimulators",
		"aerial-workload-study",
		"follow-me-drone-agent",
		"geroscience-compound-atlas",
	]:
		var matched_line := ""
		for line in rendered_lines:
			if line.contains(ro_rid):
				matched_line = line
				break
		t.assert_true(not matched_line.is_empty(), "Rendered line found for %s" % ro_rid)
		t.assert_true(matched_line.contains("directions: read-only pin"), "%s shows read-only pin" % ro_rid)
		t.assert_false(matched_line.contains("benchmark_run"), "%s must not show benchmark_run" % ro_rid)
		t.assert_false(matched_line.contains("pk_optics_scenario"), "%s must not show pk_optics_scenario" % ro_rid)

	# Milestone 14-16 offline-ready in-game pinned-lab evidence cards (100% coverage + keyboard focus & AccessKit parity)
	hud.open_panel("bio_labs")

	# BioLabsPanel tab tooltips surface multi-repo Bio-Wing / Regen / Bioprinting pinned coverage
	t.assert_true(hud._bio_tabs.get_tab_tooltip(0).to_lower().contains("bioprinting"), "BioLabsPanel Tab 0 tooltip mentions Bioprinting")
	t.assert_true(hud._bio_tabs.get_tab_tooltip(1).to_lower().contains("anagen"), "BioLabsPanel Tab 1 tooltip mentions Anagen")
	var tab2_tip := hud._bio_tabs.get_tab_tooltip(2).to_lower()
	t.assert_true(tab2_tip.contains("iris") and tab2_tip.contains("base editing") and tab2_tip.contains("geroscience"), "BioLabsPanel Tab 2 tooltip surfaces Iris, Base Editing, and Geroscience pins")

	# Tab 0: Bioprinting pinned card
	hud._bio_tabs.current_tab = 0
	var bp_pin_card := hud.find_child("BioprintPinnedEvidenceCard", true, false) as PanelContainer
	var bp_pin_lbl := hud.find_child("BioprintPinnedEvidenceLabel", true, false) as RichTextLabel
	var bp_promo_lbl := hud.find_child("BioprintPromoteStatusLabel", true, false) as Label
	t.assert_true(bp_pin_card != null and bp_pin_lbl != null, "BioLabsPanel Tab 0 includes BioprintPinnedEvidenceCard and label")
	t.assert_true(bp_promo_lbl != null, "BioLabsPanel Tab 0 includes BioprintPromoteStatusLabel")
	if bp_pin_card != null and bp_pin_lbl != null:
		_assert_pinned_card_focus_parity(t, bp_pin_card, bp_pin_lbl, "BioprintPinnedEvidenceCard")
		if bp_promo_lbl != null:
			t.assert_eq(bp_promo_lbl.get_parent(), bp_pin_card.get_parent(), "BioprintPromoteStatusLabel and BioprintPinnedEvidenceCard share parent container")
			t.assert_true(bp_promo_lbl.get_index() < bp_pin_card.get_index(), "BioprintPinnedEvidenceCard renders below interactive promotion controls")
		var bptxt := bp_pin_lbl.text
		t.assert_true(_is_pure_ascii(bptxt), "BioprintPinnedEvidenceLabel is pure ASCII")
		t.assert_true(bptxt.contains("bioprinting-workbench") and bptxt.contains("2 hypotheses") and bptxt.contains("4 exchange artifacts") and bptxt.contains("2 queries") and bptxt.contains("4 synthetic GPU studies (not_wet_lab_validated: true)"), "BioprintPinnedEvidenceLabel shows bioprinting & GPU-study counts")
		t.assert_true(bptxt.contains("not-approved") and bptxt.contains("claimsPrintability: false") and bptxt.contains("biologicalMaterialPresent: false"), "BioprintPinnedEvidenceLabel states safety boundaries")

	# Tab 1: Regen / Virtual Cell + Anagen pinned card (strictly isolated from geroscience-compound-atlas)
	hud._bio_tabs.current_tab = 1
	var rg_pin_card := hud.find_child("RegenPinnedEvidenceCard", true, false) as PanelContainer
	var rg_pin_lbl := hud.find_child("RegenPinnedEvidenceLabel", true, false) as RichTextLabel
	var rg_promo_lbl := hud.find_child("RegenPromoteStatusLabel", true, false) as Label
	t.assert_true(rg_pin_card != null and rg_pin_lbl != null, "BioLabsPanel Tab 1 includes RegenPinnedEvidenceCard and label")
	t.assert_true(rg_promo_lbl != null, "BioLabsPanel Tab 1 includes RegenPromoteStatusLabel")
	if rg_pin_card != null and rg_pin_lbl != null:
		_assert_pinned_card_focus_parity(t, rg_pin_card, rg_pin_lbl, "RegenPinnedEvidenceCard")
		if rg_promo_lbl != null:
			t.assert_eq(rg_promo_lbl.get_parent(), rg_pin_card.get_parent(), "RegenPromoteStatusLabel and RegenPinnedEvidenceCard share parent container")
			t.assert_true(rg_promo_lbl.get_index() < rg_pin_card.get_index(), "RegenPinnedEvidenceCard renders below interactive promotion controls")
		var rgtxt := rg_pin_lbl.text
		t.assert_true(_is_pure_ascii(rgtxt), "RegenPinnedEvidenceLabel is pure ASCII")
		t.assert_true(rgtxt.contains("regen-workbench") and rgtxt.contains("11 virtual-cell adapters") and rgtxt.contains("10 unique IDs"), "RegenPinnedEvidenceLabel shows regen-workbench counts")
		t.assert_true(rgtxt.contains("anagen") and rgtxt.contains("vdphl01") and rgtxt.contains("results-reported") and rgtxt.contains("atlas 2026-09-28: 21, 2026-11-12: 18") and rgtxt.contains("imminent <=30d: 2 deadlines"), "RegenPinnedEvidenceLabel shows clear dated anagen counts")
		t.assert_true(rgtxt.contains("authorizing: false") and rgtxt.contains("non-clinical"), "RegenPinnedEvidenceLabel states safety boundaries")
		t.assert_false(rgtxt.to_lower().contains("geroscience" + "-compound-atlas"), "RegenPinnedEvidenceLabel keeps anagen isolated from geroscience-compound-atlas")

	# Tab 2: Bio-Wing pinned card (AWM + Iris + base-editing-hub + geroscience-compound-atlas)
	hud._bio_tabs.current_tab = 2
	var womb_pin_card := hud.find_child("WombPinnedEvidenceCard", true, false) as PanelContainer
	var womb_pin_lbl := hud.find_child("WombPinnedEvidenceLabel", true, false) as RichTextLabel
	t.assert_true(womb_pin_card != null and womb_pin_lbl != null, "BioLabsPanel Tab 2 includes WombPinnedEvidenceCard and WombPinnedEvidenceLabel")
	if womb_pin_card != null and womb_pin_lbl != null:
		_assert_pinned_card_focus_parity(t, womb_pin_card, womb_pin_lbl, "WombPinnedEvidenceCard")
		var wtxt := womb_pin_lbl.text
		t.assert_true(_is_pure_ascii(wtxt), "WombPinnedEvidenceLabel is pure ASCII")
		t.assert_true(wtxt.contains("54 sources") and wtxt.contains("7 stages"), "WombPinnedEvidenceLabel shows AWM D29 counts")
		t.assert_true(wtxt.contains("93") and wtxt.contains("designed_not_executed") and wtxt.contains("Wave 29: 8 audit outputs, native_gate_cleared: false"), "WombPinnedEvidenceLabel shows Iris Waves 7-29 counts")
		t.assert_true(wtxt.contains("base-editing-hub") and wtxt.contains("26 loci") and wtxt.contains("Ensembl 116") and wtxt.contains("23 studies") and wtxt.contains("54 observations") and wtxt.contains("guide_design: false"), "WombPinnedEvidenceLabel shows base-editing-hub counts and boundary")
		t.assert_true(wtxt.contains("geroscience-compound-atlas") and wtxt.contains("10 programs") and wtxt.contains("28 records") and wtxt.contains("3 datasets") and wtxt.contains("4 roles") and wtxt.contains("5 limits") and wtxt.contains("2026-10-09") and wtxt.contains("human_admin: false") and wtxt.contains("not drug ranking"), "WombPinnedEvidenceLabel shows geroscience-compound-atlas counts and boundaries")
		t.assert_true(wtxt.contains("non-clinical"), "WombPinnedEvidenceLabel states non-clinical boundary")

	# Tab 3: Diaper Machine pinned card (100% BioLabsPanel Tab 0-3 coverage)
	hud._bio_tabs.current_tab = 3
	t.assert_eq(hud._bio_tabs.get_tab_title(3), "Diaper Machine & Pin", "Bio-Wing Tab 3 title gives a non-hover cue for pinned study")
	t.assert_true(hud._bio_tabs.get_tab_tooltip(3).to_lower().contains("diaper-changing machines"), "BioLabsPanel Tab 3 tooltip surfaces diaper-changing-machines pin")
	var dp_pin_card := hud.find_child("DiaperPinnedEvidenceCard", true, false) as PanelContainer
	var dp_pin_lbl := hud.find_child("DiaperPinnedEvidenceLabel", true, false) as RichTextLabel
	t.assert_true(dp_pin_card != null and dp_pin_lbl != null, "BioLabsPanel Tab 3 includes DiaperPinnedEvidenceCard and DiaperPinnedEvidenceLabel")
	if dp_pin_card != null and dp_pin_lbl != null:
		_assert_pinned_card_focus_parity(t, dp_pin_card, dp_pin_lbl, "DiaperPinnedEvidenceCard")
		var dptxt := dp_pin_lbl.text
		t.assert_true(_is_pure_ascii(dptxt), "DiaperPinnedEvidenceLabel is pure ASCII")
		t.assert_true(dptxt.contains("diaper-changing-machines") and dptxt.contains("14 concepts (M01-M14)") and dptxt.contains("Tier A 5 auto / 2 zero-elec, B 3, C 4"), "DiaperPinnedEvidenceLabel shows M01-M14 concept and tier counts")
		t.assert_true(dptxt.contains("30/30 MuJoCo 4.1.0 BTP test-rig rehearsals") and dptxt.contains("9 fault scenarios (pass)"), "DiaperPinnedEvidenceLabel shows MuJoCo BTP test-rig rehearsal and closed-loop fault counts")
		t.assert_true(dptxt.contains("\n  - Safety boundary: hardware_status: unmeasured | simulation_only: true | physical_operation_authorized: false"), "DiaperPinnedEvidenceLabel isolates safety boundary on dedicated bullet")

	hud.open_panel("activities")
	hud._act_tabs.current_tab = 0
	var pen_pin_card := hud.find_child("AnimalPenPinnedCard", true, false) as PanelContainer
	var pen_pin_lbl := hud.find_child("AnimalPenPinnedLabel", true, false) as RichTextLabel
	t.assert_true(pen_pin_card != null and pen_pin_lbl != null, "ActivitiesPanel includes AnimalPenPinnedCard and AnimalPenPinnedLabel")
	if pen_pin_card != null and pen_pin_lbl != null:
		_assert_pinned_card_focus_parity(t, pen_pin_card, pen_pin_lbl, "AnimalPenPinnedCard")
		var ptxt := pen_pin_lbl.text
		t.assert_true(_is_pure_ascii(ptxt), "AnimalPenPinnedLabel is pure ASCII")
		t.assert_true(ptxt.contains("D01-D06") and ptxt.contains("17/17"), "AnimalPenPinnedLabel shows DWPM concepts and HIL count")
		t.assert_true(ptxt.contains("ALL_17_SIMULATED_PASS") and ptxt.contains("unmeasured"), "AnimalPenPinnedLabel shows verdict and unmeasured boundary")
		t.assert_true(ptxt.contains("veterinary/animal tested: false"), "AnimalPenPinnedLabel states veterinary_or_animal_tested=false")

	# LabWorkbenchPanel offline keyboard focus & follow_focus parity
	hud.open_panel("lab_workbench")
	var wb_sync_card := hud.find_child("WorkbenchSyncCard", true, false) as PanelContainer
	var wb_sync_lbl := hud.find_child("WorkbenchSyncSummaryLabel", true, false) as RichTextLabel
	t.assert_true(wb_sync_card != null and wb_sync_lbl != null, "LabWorkbenchPanel includes WorkbenchSyncCard and WorkbenchSyncSummaryLabel")
	if wb_sync_card != null and wb_sync_lbl != null:
		var wb_scroll2 := wb_sync_card.get_parent().get_parent() as ScrollContainer
		t.assert_true(wb_scroll2 != null and wb_scroll2.follow_focus, "LabWorkbenchPanel ScrollContainer enables follow_focus")
		t.assert_eq(wb_sync_card.focus_mode, Control.FOCUS_ALL, "WorkbenchSyncCard sets FOCUS_ALL for offline keyboard scroll")
		t.assert_false(wb_sync_card.accessibility_name.strip_edges().is_empty(), "WorkbenchSyncCard sets accessibility_name")
		t.assert_false(wb_sync_card.accessibility_description.strip_edges().is_empty(), "WorkbenchSyncCard populates accessibility_description")
		t.assert_false(wb_sync_card.accessibility_description.contains("[b]"), "WorkbenchSyncCard accessibility_description strips BBCode tags")
		wb_sync_card.grab_focus()
		t.assert_true(wb_sync_card.has_focus(), "WorkbenchSyncCard accepts keyboard focus")
		var wbs_fsb := wb_sync_card.get_theme_stylebox("panel") as StyleBoxFlat
		t.assert_true(wbs_fsb != null and wbs_fsb.border_color == HudController.COL_CYAN and wbs_fsb.border_width_top == 2, "WorkbenchSyncCard shows cyan 2px focus border")
		wb_sync_card.release_focus()

	hud.open_panel("satellite_desk")
	t.assert_true(hud._sat_tabs.get_tab_tooltip(2).to_lower().contains("drone"), "SatelliteDeskPanel Tab 2 tooltip surfaces co-located drone and orbital companion pins")
	var sat_pin_card := hud.find_child("SatDeskPinnedCard", true, false) as PanelContainer
	var closed_loop_root := hud.find_child("ClosedLoopTabRoot", true, false) as VBoxContainer
	var ms_list := hud.find_child("MilestoneList", true, false) as VBoxContainer
	t.assert_true(sat_pin_card != null and closed_loop_root != null and ms_list != null, "SatelliteDeskPanel Tab 3 wraps SatDeskPinnedCard and MilestoneList inside ClosedLoopTabRoot")
	if sat_pin_card != null and closed_loop_root != null and ms_list != null:
		t.assert_eq(sat_pin_card.get_parent(), closed_loop_root, "SatDeskPinnedCard is inside ClosedLoopTabRoot (not shared outer VBox)")
		t.assert_eq(ms_list.get_parent(), closed_loop_root, "MilestoneList is sibling inside ClosedLoopTabRoot")
		var ms_scroll := closed_loop_root.get_parent() as ScrollContainer
		t.assert_true(ms_scroll != null and str(ms_scroll.name) == "Closed-Loop Research", "ClosedLoopTabRoot lives inside Tab 3 Closed-Loop Research ScrollContainer")
		if ms_scroll != null:
			t.assert_true(ms_scroll.follow_focus, "Tab 3 Closed-Loop Research ScrollContainer enables follow_focus for keyboard navigation")
		t.assert_eq(sat_pin_card.focus_mode, Control.FOCUS_ALL, "SatDeskPinnedCard sets FOCUS_ALL so keyboard users can scroll Tab 3 via follow_focus")
		t.assert_false(sat_pin_card.accessibility_name.strip_edges().is_empty(), "SatDeskPinnedCard sets accessibility_name")
		t.assert_true(ms_list.get_index() < sat_pin_card.get_index(), "MilestoneList renders above SatDeskPinnedCard inside Tab 3 so interactive controls stay above the fold")
		# Calling _populate_satellite_lists() must rebuild MilestoneList without deleting SatDeskPinnedCard
		hud._populate_satellite_lists()
		t.assert_true(is_instance_valid(sat_pin_card) and sat_pin_card.get_parent() == closed_loop_root, "SatDeskPinnedCard survives _populate_satellite_lists()")
		# Unlock all 4 research milestones so every Unlock Milestone button is disabled,
		# switch to Tab 3, and verify SatDeskPinnedCard still grabs keyboard focus with visible cyan highlight.
		sim.economy.research_points = 10000.0
		sim.economy.consumable_stocks["reagents_kits"] = 500.0
		for mid in sim.economy.get_milestone_catalog().keys():
			hud.unlock_research_milestone(str(mid))
		hud._refresh_satellite_panel()
		t.assert_eq(hud._sat_milestone_buttons.size(), 4, "SatelliteDeskPanel tracks all 4 research milestone buttons")
		for mbtn in hud._sat_milestone_buttons.values():
			t.assert_true((mbtn as Button).disabled, "Unlocked milestone button is disabled")
		hud._sat_tabs.current_tab = 2
		sat_pin_card.grab_focus()
		t.assert_true(sat_pin_card.has_focus(), "SatDeskPinnedCard accepts keyboard focus in Tab 3 even after all milestones are unlocked")
		var focused_sb := sat_pin_card.get_theme_stylebox("panel") as StyleBoxFlat
		t.assert_true(focused_sb != null and focused_sb.border_color == HudController.COL_CYAN and focused_sb.border_width_top == 2, "SatDeskPinnedCard displays cyan 2px focus border on focus_entered")
		sat_pin_card.release_focus()
		var normal_sb := sat_pin_card.get_theme_stylebox("panel") as StyleBoxFlat
		t.assert_true(normal_sb != null and normal_sb.border_color == HudController.COL_BORDER and normal_sb.border_width_top == 1, "SatDeskPinnedCard restores normal 1px border on focus_exited")

	var sat_pin_lbl := hud.find_child("SatDeskPinnedLabel", true, false) as RichTextLabel
	t.assert_true(sat_pin_lbl != null, "SatelliteDeskPanel includes SatDeskPinnedLabel")
	if sat_pin_lbl != null:
		t.assert_eq(sat_pin_lbl.mouse_filter, Control.MOUSE_FILTER_PASS, "SatDeskPinnedLabel passes mouse clicks to focusable SatDeskPinnedCard")
		var stxt := sat_pin_lbl.text
		t.assert_true(_is_pure_ascii(stxt), "SatDeskPinnedLabel is pure ASCII")
		t.assert_true(stxt.contains("24 degree tracks (4 mission, 20 discipline)") and stxt.contains("102 mapped courses"), "SatDeskPinnedLabel shows uniStem Wave 19 counts and track groups")
		t.assert_true(stxt.contains("non-credential"), "SatDeskPinnedLabel states non-credential boundary")
		t.assert_true(stxt.contains("0 eclipse collisions") and stxt.contains("18 downlinks/day") and stxt.contains("12 preflight checks"), "SatDeskPinnedLabel shows aerial-workload-study counts")
		t.assert_true(stxt.contains("controls_flight: false"), "SatDeskPinnedLabel states controls_flight=false")
		t.assert_true(stxt.contains("follow-me-drone-agent") and stxt.contains("48 batches") and stxt.contains("10/15"), "SatDeskPinnedLabel shows follow-me-drone-agent R3 SPC and lip-trade counts")
		t.assert_true(stxt.contains("hardware_readiness: R0") and stxt.contains("nothing_has_flown: true"), "SatDeskPinnedLabel states follow-me-drone-agent R0 and nothing_has_flown boundary")

	# Defensive numeric, bool, string & SHA fallback helpers handle malformed JSON dicts without throwing
	var malformed := {
		"n": null,
		"d": {"nested": 1},
		"a": [1, 2],
		"s": "42",
		"s_pad": "  R0  ",
		"s_blank": "   \t  ",
		"s_del": "bad" + String.chr(0x7f),
		"s_nl": "line1\nline2",
		"b": true,
		"bf": false,
		"nan": NAN,
		"inf": INF,
		"ninf": -INF,
		"neg_huge": -1.0e30,
		"bound_ok": 9.0e15,
		"bound_over": 9.01e15,
		"zero_i": 0,
		"ok_i": 48,
		"ok_whole_f": 48.0,
		"ok_f": 0.9615,
	}
	for bad_k in ["n", "d", "a", "s", "b", "nan", "inf", "ninf", "missing"]:
		t.assert_eq(HudController._safe_int_str(malformed, bad_k), "n/a", "_safe_int_str returns n/a on malformed %s" % bad_k)
		t.assert_eq(HudController._safe_float_str(malformed, bad_k), "n/a", "_safe_float_str returns n/a on malformed %s" % bad_k)
	t.assert_eq(HudController._safe_int_str(malformed, "zero_i"), "0", "_safe_int_str formats explicit zero as 0")
	t.assert_eq(HudController._safe_int_str(malformed, "ok_i"), "48", "_safe_int_str formats valid int")
	t.assert_eq(HudController._safe_int_str(malformed, "ok_whole_f"), "48", "_safe_int_str formats integer-valued float")
	t.assert_eq(HudController._safe_int_str(malformed, "ok_f"), "n/a", "_safe_int_str rejects fractional float")
	t.assert_eq(HudController._safe_int_str(malformed, "neg_huge"), "n/a", "_safe_int_str rejects negative overflow float")
	t.assert_eq(HudController._safe_int_str(malformed, "bound_ok"), "9000000000000000", "_safe_int_str accepts 9.0e15 boundary")
	t.assert_eq(HudController._safe_int_str(malformed, "bound_over"), "n/a", "_safe_int_str rejects > 9.0e15 boundary")
	t.assert_eq(HudController._safe_float_str(malformed, "ok_i", "%.2f"), "48.00", "_safe_float_str formats TYPE_INT")
	t.assert_eq(HudController._safe_float_str(malformed, "ok_f", "%.4f"), "0.9615", "_safe_float_str formats valid float")
	t.assert_eq(HudController._safe_bool_str(malformed, "b"), "true", "_safe_bool_str formats true")
	t.assert_eq(HudController._safe_bool_str(malformed, "bf"), "false", "_safe_bool_str formats false")
	for bad_bk in ["n", "d", "a", "s", "ok_i", "ok_f", "missing"]:
		t.assert_eq(HudController._safe_bool_str(malformed, bad_bk), "unknown", "_safe_bool_str falls back to unknown on %s" % bad_bk)
	t.assert_eq(HudController._safe_str(malformed, "s_pad", "fallback"), "R0", "_safe_str strips valid string")
	for bad_sk in ["s_blank", "s_del", "s_nl", "n", "d", "a", "b", "ok_i", "missing"]:
		t.assert_eq(HudController._safe_str(malformed, bad_sk, "fallback"), "fallback", "_safe_str falls back on %s" % bad_sk)
	t.assert_eq(HudController._short_pin_sha({}), "unpinned", "_short_pin_sha falls back to unpinned on missing SHA")
	t.assert_eq(HudController._short_pin_sha({"source_commit_sha": null}), "unpinned", "_short_pin_sha falls back to unpinned on null SHA")
	t.assert_eq(HudController._short_pin_sha({"source_commit_sha": "02d0fca285ff"}), "02d0fca2", "_short_pin_sha slices 8 chars")

	# Offline LabWorkbenchPanel sync summary renders explicit fallback instead of a dangling header when empty
	var empty_wb_lines := HudController._format_offline_wb_sync_lines([] as Array[String])
	t.assert_eq(empty_wb_lines.size(), 2, "empty offline workbench sync lines includes header and fallback")
	t.assert_true(empty_wb_lines[1].contains("no offline companion pin manifests available"), "empty offline workbench sync lines renders explicit fallback")

	# Missing/corrupt safety counters & boundaries MUST render "n/a"/"unknown" (never fabricate reassuring 0/false/true)
	var corrupt_aws := {"source_commit_sha": "1111111111111111111111111111111111111111", "verified_anchors": {"aws_leo_16orbit_eclipse_collisions": null}}
	var corrupt_fmd := {"source_commit_sha": "2222222222222222222222222222222222222222", "verified_anchors": {"fmd_spc_adversarial_accepted": NAN}, "domain_summary": {}}
	var sat_corrupt := HudController._format_sat_desk_pinned_bbcode_from({}, corrupt_aws, corrupt_fmd)
	t.assert_true(sat_corrupt.contains("n/a eclipse collisions"), "missing/null eclipse collisions renders n/a")
	t.assert_false(sat_corrupt.contains("0 eclipse collisions"), "missing/null eclipse collisions must never render 0")
	t.assert_true(sat_corrupt.contains("controls_flight: unknown"), "missing AWS safety_boundaries degrades controls_flight to unknown")
	t.assert_true(sat_corrupt.contains("(n/a adversarial accepted)"), "NaN adversarial_accepted renders n/a")
	t.assert_false(sat_corrupt.contains("(0 adversarial accepted)"), "NaN adversarial_accepted must never render 0")
	t.assert_true(sat_corrupt.contains("nothing_has_flown: unknown"), "missing FMD safety_boundaries degrades nothing_has_flown to unknown")
	t.assert_true(sat_corrupt.contains("[b]uniStemCourseSimulators[/b]: (offline pin unavailable)"), "partial SatDesk pin failure surfaces per-repo unavailable line")

	# Per-repo partial and full "(offline pin unavailable)" formatting across all pinned cards
	var bp_empty := HudController._format_bioprint_pinned_bbcode_from({})
	t.assert_true(bp_empty.contains("[b]bioprinting-workbench[/b]: (offline pin unavailable)"), "empty Bioprint card reports unavailable")
	var bp_corrupt := HudController._format_bioprint_pinned_bbcode_from({"verified_anchors": {"bioprint_hypothesis_count": null, "bioprint_exchange_query_count": 1.0e30}, "domain_summary": {"publication_review_status": "bad" + String.chr(7) + "x"}})
	t.assert_true(bp_corrupt.contains("(unpinned)") and bp_corrupt.contains("n/a hypotheses") and bp_corrupt.contains("n/a queries") and bp_corrupt.contains("review: unknown"), "corrupt Bioprint card renders unpinned, n/a on overflow floats, and unknown on control chars")
	t.assert_true(bp_corrupt.contains("claimsPrintability: unknown") and bp_corrupt.contains("biologicalMaterialPresent: unknown"), "corrupt Bioprint card degrades missing safety booleans to unknown")
	t.assert_false(bp_corrupt.contains("synthetic GPU studies"), "Bioprint card without GPU anchor omits GPU suffix cleanly")
	var bp_corrupt_gpu := HudController._format_bioprint_pinned_bbcode_from({"verified_anchors": {"bioprint_gpu_study_count": null}, "domain_summary": {}})
	t.assert_true(bp_corrupt_gpu.contains("n/a synthetic GPU studies (not_wet_lab_validated: unknown)"), "corrupt Bioprint GPU anchor degrades to n/a and unknown")
	t.assert_true(_is_pure_ascii(bp_corrupt) and _is_pure_ascii(bp_corrupt_gpu), "corrupt Bioprint card stays pure ASCII")

	var rg_empty := HudController._format_regen_and_anagen_pinned_bbcode_from({}, {})
	t.assert_true(rg_empty.contains("[b]regen-workbench[/b]: (offline pin unavailable)"), "empty Regen card reports regen unavailable")
	t.assert_true(rg_empty.contains("[b]anagen[/b]: (offline pin unavailable)"), "empty Regen card reports anagen unavailable")
	var rg_corrupt := HudController._format_regen_and_anagen_pinned_bbcode_from(
		{"verified_anchors": {"regen_virtual_cell_adapter_count": NAN}, "domain_summary": {"evidence_tier_ceiling": "bad" + String.chr(0x2014)}},
		{"source_commit_sha": null, "verified_anchors": {"anagen_imminent_deadlines_30d": null}, "domain_summary": {}}
	)
	t.assert_true(rg_corrupt.contains("n/a virtual-cell adapters") and rg_corrupt.contains("tier ceiling: unknown") and rg_corrupt.contains("imminent <=30d: n/a deadlines") and rg_corrupt.contains("(unpinned)"), "corrupt Regen/Anagen card renders n/a, unknown on non-ASCII/missing fields, and unpinned")
	t.assert_true(rg_corrupt.contains("confirmatory: unknown") and rg_corrupt.contains("remote_exec: unknown") and rg_corrupt.contains("authorizing: unknown"), "corrupt Regen/Anagen card degrades missing safety booleans to unknown")
	t.assert_true(_is_pure_ascii(rg_corrupt), "corrupt Regen/Anagen card stays pure ASCII")

	var bio_partial := HudController._format_bio_wing_pinned_bbcode_from(
		RobotFleetSim.read_pinned_companion_summary("artificial-womb-models"),
		{},
		RobotFleetSim.read_pinned_companion_summary("base-editing-hub"),
		{}
	)
	t.assert_true(bio_partial.contains("54 sources") and bio_partial.contains("26 loci"), "partial BioWing card keeps available AWM and base-editing-hub pins")
	t.assert_true(bio_partial.contains("[b]reversible-iris-color-change[/b]: (offline pin unavailable)"), "partial BioWing card reports missing Iris pin")
	t.assert_true(bio_partial.contains("[b]geroscience-compound-atlas[/b]: (offline pin unavailable)"), "partial BioWing card reports missing GCA pin")
	var bio_empty := HudController._format_bio_wing_pinned_bbcode_from({}, {}, {}, {})
	t.assert_true(bio_empty.contains("[b]artificial-womb-models[/b]: (offline pin unavailable)"), "empty BioWing card reports AWM unavailable")
	t.assert_true(bio_empty.contains("[b]reversible-iris-color-change[/b]: (offline pin unavailable)"), "empty BioWing card reports Iris unavailable")
	t.assert_true(bio_empty.contains("[b]base-editing-hub[/b]: (offline pin unavailable)"), "empty BioWing card reports base-editing-hub unavailable")
	t.assert_true(bio_empty.contains("[b]geroscience-compound-atlas[/b]: (offline pin unavailable)"), "empty BioWing card reports GCA unavailable")
	var bio_corrupt := HudController._format_bio_wing_pinned_bbcode_from(
		{},
		{"verified_anchors": {}, "domain_summary": {}},
		{"verified_anchors": {"beh_loci_count": null}, "domain_summary": {}},
		{"verified_anchors": {"gca_program_count": NAN, "gca_record_count": null, "gca_dataset_count": 1.0e30}, "domain_summary": {}}
	)
	t.assert_true(bio_corrupt.contains("n/a loci (unknown,") and bio_corrupt.contains("n/a programs") and bio_corrupt.contains("n/a records") and bio_corrupt.contains("n/a datasets"), "corrupt BioWing BEH/GCA card renders n/a and unknown assembly")
	t.assert_true(bio_corrupt.contains("candidate_promotion_allowed: unknown") and bio_corrupt.contains("guide_design: unknown") and bio_corrupt.contains("human_admin: unknown"), "corrupt BioWing card degrades missing safety booleans to unknown")
	t.assert_false(bio_corrupt.contains("GRCh38"), "corrupt BioWing BEH card never fabricates GRCh38 assembly when missing")

	var pen_empty := HudController._format_animal_pen_pinned_bbcode_from({})
	t.assert_true(pen_empty.contains("[b]dog-walk-potty-machines[/b]: (offline pin unavailable)"), "empty AnimalPen card reports DWPM unavailable")
	var pen_corrupt := HudController._format_animal_pen_pinned_bbcode_from({"verified_anchors": {}, "domain_summary": {}})
	t.assert_true(pen_corrupt.contains("hardware_status: unknown") and pen_corrupt.contains("veterinary/animal tested: unknown"), "corrupt AnimalPen card degrades missing safety boundaries to unknown")
	var dp_empty := HudController._format_diaper_pinned_bbcode_from({})
	t.assert_true(dp_empty.contains("[b]diaper-changing-machines[/b]: (offline pin unavailable)"), "empty Diaper card reports DCM unavailable")
	var dp_corrupt := HudController._format_diaper_pinned_bbcode_from({"verified_anchors": {"dcm_machine_count": null, "dcm_btp_rehearsal_passed": NAN}, "domain_summary": {"mujoco_version": "bad\nver", "machine_codes": ["M01\n", null]}})
	t.assert_true(dp_corrupt.contains("(unpinned)") and dp_corrupt.contains("n/a concepts |") and dp_corrupt.contains("n/a/n/a MuJoCo unknown BTP test-rig rehearsals") and dp_corrupt.contains("hardware_status: unknown") and dp_corrupt.contains("simulation_only: unknown") and dp_corrupt.contains("physical_operation_authorized: unknown"), "corrupt Diaper card degrades missing/corrupt fields to n/a and unknown and omits malformed machine_codes")
	t.assert_true(_is_pure_ascii(dp_corrupt), "corrupt Diaper card stays pure ASCII")
	var sat_empty := HudController._format_sat_desk_pinned_bbcode_from({}, {}, {})
	t.assert_true(sat_empty.contains("[b]aerial-workload-study[/b]: (offline pin unavailable)"), "empty SatDesk card reports AWS unavailable")
	t.assert_true(sat_empty.contains("[b]follow-me-drone-agent[/b]: (offline pin unavailable)"), "empty SatDesk card reports FMD unavailable")
	var sat_bad_tg := HudController._format_sat_desk_pinned_bbcode_from(
		{
			"source_commit_sha": "3333333333333333333333333333333333333333",
			"verified_anchors": {"unistem_degree_track_count": 22, "unistem_pathway_count": 10, "unistem_mapped_course_count": 98},
			"domain_summary": {"track_group_counts": {"mission": -1, "discipline": null}},
		},
		{},
		{}
	)
	t.assert_true(sat_bad_tg.contains("22 degree tracks, 10 pathways, 98 mapped courses"), "malformed track_group_counts omitted cleanly without negative numbers")
	t.assert_false(sat_bad_tg.contains("-1 mission"), "malformed negative mission track count never rendered")

	# Milestone 17 on-demand pinnedEvidenceSummary snapshot, SatDesk/BioLabs UX cues, and bridge openPanel(name, tab) routing
	t.assert_eq(hud._sat_tabs.get_tab_title(2), "Closed-Loop & Pins", "Satellite Desk Tab 3 title gives a non-hover cue for pinned studies")
	t.assert_eq(hud._bio_tabs.get_tab_title(2), "Artificial Womb & Pins", "Bio-Wing Tab 2 title gives a non-hover cue for pinned studies")
	var sat_jump_btn := hud.find_child("SatDeskJumpPinsBtn", true, false) as Button
	t.assert_true(sat_jump_btn != null, "Satellite Desk Tab 3 provides an above-the-fold Jump to Pinned Studies button")

	# Verify SatDeskJumpPinsBtn grabs focus on SatDeskPinnedCard, stale-tab abort guard prevents focus theft, and "research" resets scroll to top
	hud.open_satellite_desk_tab("research")
	if sat_pin_card != null and sat_jump_btn != null:
		sat_pin_card.release_focus()
		sat_jump_btn.pressed.emit()
		t.assert_true(sat_pin_card.has_focus(), "SatDeskJumpPinsBtn focuses SatDeskPinnedCard in Tab 3")
		hud._sat_ms_scroll.scroll_vertical = 120
		hud.open_satellite_desk_tab("research")
		t.assert_eq(hud._sat_ms_scroll.scroll_vertical, 0, "open_satellite_desk_tab(research) resets scroll_vertical to top")
		hud.open_satellite_desk_tab("contracts")
		sat_pin_card.release_focus()
		hud._scroll_to_sat_desk_pinned_card(0)
		t.assert_false(sat_pin_card.has_focus(), "_scroll_to_sat_desk_pinned_card aborts without stealing focus when not on Tab 3")

	var pes := hud.get_pinned_evidence_summary()
	t.assert_eq(int(pes.get("pinnedLabCount", 0)), 13, "pinnedEvidenceSummary reports 13 pinned labs")
	t.assert_eq(int(pes.get("cardCount", 0)), 6, "pinnedEvidenceSummary tracks all 6 pinned evidence cards")
	t.assert_true(bool(pes.get("allCardsPopulated", false)), "pinnedEvidenceSummary confirms all 6 cards populated")
	t.assert_true(bool(pes.get("allCardsPureAscii", false)), "pinnedEvidenceSummary confirms all 6 cards pure ASCII")
	t.assert_true(bool(pes.get("allCardsResolved", false)), "pinnedEvidenceSummary confirms zero offline-pin-unavailable fallbacks")
	t.assert_true(bool(pes.get("workbenchHeaderMatchesPinnedCount", false)), "pinnedEvidenceSummary confirms dynamic PINNED LABS workbench header")
	t.assert_true(str(pes.get("workbenchHeader", "")).contains("13 PINNED LABS"), "pinnedEvidenceSummary workbench header shows 13 PINNED LABS")
	t.assert_true(bool(pes.get("workbenchSummaryNonEmpty", false)), "pinnedEvidenceSummary confirms workbench offline summary non-empty")
	t.assert_true(bool(pes.get("workbenchSummaryPureAscii", false)), "pinnedEvidenceSummary confirms workbench offline summary pure ASCII")
	t.assert_false(bool(pes.get("workbenchSummaryHasUnpinnedFallback", true)), "pinnedEvidenceSummary confirms workbench summary has no unpinned fallback")
	var pes_cards: Dictionary = pes.get("cards", {})
	var sat_card_txt := str((pes_cards.get("SatDeskPinnedLabel", {}) as Dictionary).get("text", ""))
	var womb_card_txt := str((pes_cards.get("WombPinnedEvidenceLabel", {}) as Dictionary).get("text", ""))
	var regen_card_txt := str((pes_cards.get("RegenPinnedEvidenceLabel", {}) as Dictionary).get("text", ""))
	var dp_card_txt := str((pes_cards.get("DiaperPinnedEvidenceLabel", {}) as Dictionary).get("text", ""))
	t.assert_true(sat_card_txt.contains("24 degree tracks (4 mission, 20 discipline)") and sat_card_txt.contains("102 mapped courses"), "SatDesk card text shows Wave 19 counts and track groups")
	t.assert_true(womb_card_txt.contains("geroscience-compound-atlas") and womb_card_txt.contains("28 records") and womb_card_txt.contains("human_admin: false"), "Womb card text shows GCA counts and boundary")
	t.assert_true(regen_card_txt.contains("anagen") and not regen_card_txt.to_lower().contains("geroscience" + "-compound-atlas"), "Regen card text shows anagen and stays isolated")
	t.assert_true(dp_card_txt.contains("diaper-changing-machines") and dp_card_txt.contains("14 concepts (M01-M14)") and dp_card_txt.contains("hardware_status: unmeasured"), "Diaper card text shows DCM counts and unmeasured boundary")
	t.assert_true(hud.open_satellite_desk_tab("pinned") and hud._sat_tabs.current_tab == 2, "open_satellite_desk_tab(pinned) selects Tab 3 (index 2)")
	t.assert_true(hud.open_bio_labs_tab("2") and hud._bio_tabs.current_tab == 2, "open_bio_labs_tab(2) selects Bio-Wing Tab 2")
	t.assert_true(hud.open_bio_labs_tab("diaper") and hud._bio_tabs.current_tab == 3, "open_bio_labs_tab(diaper) selects Bio-Wing Tab 3")
	t.assert_true(hud.open_bio_labs_tab("3") and hud._bio_tabs.current_tab == 3, "open_bio_labs_tab(3) selects Bio-Wing Tab 3")

	# Verify cache deep-copy immutability and cache invalidation on offline -> live Hub sync transition
	pes["pinnedLabCount"] = -999
	(pes["cards"] as Dictionary)["SatDeskPinnedLabel"]["text"] = "MUTATED"
	var pes_cached_again := hud.get_pinned_evidence_summary()
	t.assert_eq(int(pes_cached_again.get("pinnedLabCount", 0)), 13, "mutating returned summary does not corrupt internal cache")
	t.assert_true(str((pes_cached_again["cards"]["SatDeskPinnedLabel"] as Dictionary).get("text", "")).contains("24 degree tracks"), "mutating nested card dict does not corrupt internal cache")

	var live_spy := SpyM11Transport.new()
	hub.set_transport(live_spy)
	live_spy.set_response("GET", "/api/auth/status", {"ok": true, "status": 200, "data": {"authenticated": true, "role": "owner", "sim_sha": "a".repeat(40)}})
	live_spy.set_response("GET", "/api/repos", {"ok": true, "status": 200, "data": {"repos": []}})
	live_spy.set_response("GET", "/api/feeds", {"ok": true, "status": 200, "data": {"repos": {}, "verified_anchors": {}}})
	live_spy.set_response("GET", "/api/sync-status", {
		"ok": true,
		"status": 200,
		"data": {
			"ok": true,
			"summary": {"pinned_repos": 12, "intake_ready": 6, "total_promotions": 3},
			"repos": [{"repo_id": "uniStemCourseSimulators", "pinned": true, "pinned_sha": "12942c05".rpad(40, "0"), "drift_state": "pinned", "intake_ready": true, "promoted_count": 0, "ledger_promotion_count": 0}],
		},
	})
	hub.detect_and_connect()
	hub.fetch_sync_status()
	hud._refresh_workbench_sync_summary(true)
	var pes_live := hud.get_pinned_evidence_summary()
	t.assert_true(str(pes_live.get("workbenchSummaryText", "")).contains("Live Hub Sync:"), "cache invalidates when workbench transitions from offline to live Hub sync")
	hub.logout()
	hud._refresh_workbench_sync_summary(false)

	# Verify negative fallback detection predicates on a scratch HudController
	var hud_degraded := HudController.new()
	hud_degraded.get_pinned_evidence_summary()
	var deg_card := hud_degraded._create_pinned_evidence_card(
		"TestDegradedCard",
		"BioprintPinnedEvidenceLabel",
		HudController._format_bioprint_pinned_bbcode_from({})
	)
	hud_degraded._wb_sync_summary_label.text = "\n".join(HudController._format_offline_wb_sync_lines([] as Array[String]))
	hud_degraded._pinned_evidence_dirty = true
	var pes_deg := hud_degraded.get_pinned_evidence_summary()
	t.assert_false(bool(pes_deg.get("allCardsResolved", true)), "degraded card flips allCardsResolved to false")
	t.assert_true(bool((pes_deg["cards"]["BioprintPinnedEvidenceLabel"] as Dictionary).get("hasUnavailableFallback", false)), "degraded card sets hasUnavailableFallback to true")
	t.assert_true(bool(pes_deg.get("workbenchSummaryHasUnpinnedFallback", false)), "empty offline workbench summary sets workbenchSummaryHasUnpinnedFallback to true")
	_free_node(deg_card)
	_free_node(hud_degraded)

	# Verify SettlementMain bridge routing: openPanel(name, tab) honors PANEL_ALIASES, trims whitespace, exposes activePanelTab, and getPinnedEvidenceSummary RPC works
	var bridge_main := Main.new()
	bridge_main.hud = hud
	t.assert_true(bool(bridge_main.invoke_bridge_method("openPanel", ["bio_labs", "regen"])), "bridge openPanel(bio_labs, regen) succeeds")
	var st_bio_regen: Dictionary = bridge_main.get_bridge_state()
	t.assert_eq(str(st_bio_regen.get("activePanel", "")), "bio_labs", "bridge activePanel is bio_labs")
	t.assert_eq(int(st_bio_regen.get("activePanelTab", -1)), 1, "bridge activePanelTab is 1 for bio_labs/regen")
	t.assert_true(bool(bridge_main.invoke_bridge_method("openPanel", ["labs", "womb"])), "bridge openPanel alias(labs, womb) resolves PANEL_ALIASES")
	t.assert_eq(int(bridge_main.get_bridge_state().get("activePanelTab", -1)), 2, "bridge activePanelTab is 2 for alias labs/womb")
	t.assert_true(bool(bridge_main.invoke_bridge_method("openPanel", ["bio_labs", "diaper"])), "bridge openPanel(bio_labs, diaper) selects Tab 3")
	t.assert_eq(int(bridge_main.get_bridge_state().get("activePanelTab", -1)), 3, "bridge activePanelTab is 3 for bio_labs/diaper")
	t.assert_true(bool(bridge_main.invoke_bridge_method("openPanel", ["yard", "gym"])), "bridge openPanel alias(yard, gym) resolves PANEL_ALIASES")
	t.assert_eq(str(bridge_main.get_bridge_state().get("activePanel", "")), "activities", "bridge activePanel is activities for alias yard")
	t.assert_eq(int(bridge_main.get_bridge_state().get("activePanelTab", -1)), 2, "bridge activePanelTab is 2 for alias yard/gym")
	t.assert_true(bool(bridge_main.invoke_bridge_method("openPanel", ["sat_desk", "pinned"])), "bridge openPanel alias(sat_desk, pinned) resolves PANEL_ALIASES")
	t.assert_eq(str(bridge_main.get_bridge_state().get("activePanel", "")), "satellite_desk", "bridge activePanel is satellite_desk for alias sat_desk")
	t.assert_eq(int(bridge_main.get_bridge_state().get("activePanelTab", -1)), 2, "bridge activePanelTab is 2 for alias sat_desk/pinned")
	t.assert_true(bool(bridge_main.invoke_bridge_method("openPanel", ["satellite_desk", "   "])), "bridge openPanel with whitespace-only tab preserves current tab")
	t.assert_eq(int(bridge_main.get_bridge_state().get("activePanelTab", -1)), 2, "whitespace-only tab preserves satellite_desk tab 2 instead of resetting to 0")
	t.assert_true(bool(bridge_main.invoke_bridge_method("openPanel", ["lab_workbench"])), "bridge openPanel(lab_workbench) opens non-tabbed panel")
	t.assert_eq(int(bridge_main.get_bridge_state().get("activePanelTab", -99)), -1, "non-tabbed panel reports activePanelTab == -1")
	t.assert_false(bridge_main.get_bridge_state().has("pinnedEvidenceSummary"), "8 Hz get_bridge_state() omits static pinnedEvidenceSummary payload")
	var rpc_pes: Dictionary = bridge_main.invoke_bridge_method("getPinnedEvidenceSummary", [])
	t.assert_eq(int(rpc_pes.get("pinnedLabCount", 0)), 13, "on-demand getPinnedEvidenceSummary RPC returns 13 pinned labs")
	t.assert_eq(int(rpc_pes.get("cardCount", 0)), 6, "on-demand getPinnedEvidenceSummary RPC returns 6 cards")
	t.assert_true(bool(rpc_pes.get("allCardsResolved", false)), "on-demand getPinnedEvidenceSummary RPC confirms all cards resolved")
	bridge_main.hud = null
	_free_node(bridge_main)

	# get_pinned_evidence_summary() calls _ensure_ui_built() even on a freshly instantiated HudController before _ready()
	var hud_unready := HudController.new()
	var pes_unready := hud_unready.get_pinned_evidence_summary()
	t.assert_true(bool(pes_unready.get("allCardsPopulated", false)) and bool(pes_unready.get("allCardsResolved", false)), "get_pinned_evidence_summary() auto-builds UI on unready HudController")
	_free_node(hud_unready)

	# Offline pinned-lab evidence cards must be populated once at modal build time, even when sim == null
	var hud_no_sim := HudController.new()
	t.tree.root.add_child(hud_no_sim)
	var bp_lbl0 := hud_no_sim.find_child("BioprintPinnedEvidenceLabel", true, false) as RichTextLabel
	var rg_lbl0 := hud_no_sim.find_child("RegenPinnedEvidenceLabel", true, false) as RichTextLabel
	var wb_lbl0 := hud_no_sim.find_child("WombPinnedEvidenceLabel", true, false) as RichTextLabel
	var dp_lbl0 := hud_no_sim.find_child("DiaperPinnedEvidenceLabel", true, false) as RichTextLabel
	var pen_lbl0 := hud_no_sim.find_child("AnimalPenPinnedLabel", true, false) as RichTextLabel
	var sat_lbl0 := hud_no_sim.find_child("SatDeskPinnedLabel", true, false) as RichTextLabel
	t.assert_true(bp_lbl0 != null and bp_lbl0.text.contains("2 hypotheses"), "BioprintPinnedEvidenceLabel populated at build time with sim == null")
	t.assert_true(rg_lbl0 != null and rg_lbl0.text.contains("11 virtual-cell adapters") and rg_lbl0.text.contains("vdphl01"), "RegenPinnedEvidenceLabel populated at build time with sim == null")
	t.assert_true(wb_lbl0 != null and wb_lbl0.text.contains("54 sources") and wb_lbl0.text.contains("26 loci") and wb_lbl0.text.contains("10 programs"), "WombPinnedEvidenceLabel populated at build time with sim == null")
	t.assert_true(dp_lbl0 != null and dp_lbl0.text.contains("14 concepts (M01-M14)") and dp_lbl0.text.contains("30/30"), "DiaperPinnedEvidenceLabel populated at build time with sim == null")
	t.assert_true(pen_lbl0 != null and pen_lbl0.text.contains("D01-D06"), "AnimalPenPinnedLabel populated at build time with sim == null")
	t.assert_true(sat_lbl0 != null and sat_lbl0.text.contains("24 degree tracks"), "SatDeskPinnedLabel populated at build time with sim == null")
	_free_node(hud_no_sim)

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
