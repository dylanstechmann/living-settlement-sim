extends RefCounted


func run(t: TestHarness) -> void:
	_test_anthro_rig_coverings_vascular_hair_and_cutaway(t)
	_test_robot_visual_3d_coverings_archetypes_and_accents(t)
	_test_anthro_bridge_single_closest_live_tendon_cap(t)
	_test_main_dynamic_fleet_ui_bioprint_skin_and_js_hooks(t)
	_test_m8_review_regressions(t)


func _assert_pure_ascii(t: TestHarness, text: String, label: String) -> void:
	var bytes := text.to_utf8_buffer()
	var ok := true
	for b in bytes:
		if b > 127:
			ok = false
			break
	t.assert_true(ok, "%s must be pure ASCII: %s" % [label, text])


func _count_all_nodes(node: Node) -> int:
	if node == null:
		return 0
	var total := 1
	for ch in node.get_children():
		total += _count_all_nodes(ch)
	return total


func _free_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


func _test_anthro_rig_coverings_vascular_hair_and_cutaway(t: TestHarness) -> void:
	var rig := AnthroRig.new()
	t.tree.root.add_child(rig)
	t.assert_true(rig.setup("high", "all"), "AnthroRig.setup succeeds")

	# Default state is uncovered ("none") with zero visible covering meshes and unobstructed hands
	t.assert_eq(rig.get_covering_id(), "none", "AnthroRig defaults to covering == none")
	t.assert_false(rig.has_covering_layer(), "has_covering_layer() false at default none")
	var st_none := rig.get_covering_stats()
	t.assert_eq(int(st_none.get("total_visible_covering_meshes", -1)), 0, "none covering shows 0 covering meshes")
	t.assert_true(bool(st_none.get("hands_unobscured", false)), "5-finger hands unobscured at default")

	# Invalid covering rejected cleanly without mutating state
	var bad_cov := rig.set_covering_layer("carbon_exo_v9", 0.8)
	t.assert_false(bool(bad_cov.get("ok", true)), "invalid covering ID rejected")
	t.assert_eq(str(bad_cov.get("error", "")), "invalid_covering", "invalid covering error == invalid_covering")
	t.assert_eq(rig.get_covering_id(), "none", "invalid covering preserves none")

	# 1. printed_polymer: opaque matte slate shells + cyan accents, zero vascular/hair, hands unobscured
	var res_poly := rig.set_covering_layer("printed_polymer", 1.0)
	t.assert_true(bool(res_poly.get("ok", false)), "set_covering_layer('printed_polymer', 1.0) succeeds")
	t.assert_true(rig.has_covering_layer(), "has_covering_layer() true for printed_polymer")
	var st_poly := rig.get_covering_stats()
	t.assert_gt(int(st_poly.get("visible_shell_count", 0)), 12, "printed_polymer displays conformal limb/torso/head shells")
	t.assert_gt(int(st_poly.get("visible_accent_count", 0)), 4, "printed_polymer displays structural seam accents")
	t.assert_eq(int(st_poly.get("visible_vascular_count", -1)), 0, "printed_polymer hides vascular tubes")
	t.assert_false(bool(st_poly.get("hair_visible", true)), "printed_polymer hides scalp hair")
	t.assert_true(bool(st_poly.get("hands_unobscured", false)), "printed_polymer keeps all 5 articulated fingers unobscured")
	var pmat := rig.get_covering_primary_material()
	t.assert_true(pmat != null, "primary covering material created")
	t.assert_false(pmat.vertex_color_use_as_albedo, "primitive covering material keeps vertex_color_use_as_albedo == false for WebGL 2 safety")
	t.assert_eq(pmat.transparency, BaseMaterial3D.TRANSPARENCY_DISABLED, "opaque printed_polymer uses TRANSPARENCY_DISABLED")
	t.assert_near(pmat.metallic, 0.08, 0.05, "printed_polymer metallic ~ 0.08")
	t.assert_near(pmat.roughness, 0.62, 0.08, "printed_polymer matte roughness ~ 0.62")

	# Cutaway opacity on printed_polymer (< 0.99 switches to alpha blend)
	rig.set_covering_layer("printed_polymer", 0.45)
	t.assert_eq(pmat.transparency, BaseMaterial3D.TRANSPARENCY_ALPHA, "cutaway printed_polymer uses TRANSPARENCY_ALPHA")
	t.assert_near(pmat.albedo_color.a, 0.45, 0.01, "cutaway printed_polymer alpha == 0.45")

	# Node count remains strictly cached across mode switches (zero per-switch allocations/leaks)
	var nodes_after_build := _count_all_nodes(rig)

	# 2. printed_metal: brushed titanium/gunmetal armor plates (metallic >= 0.7)
	var res_metal := rig.set_covering_layer("printed_metal", 1.0)
	t.assert_true(bool(res_metal.get("ok", false)), "set_covering_layer('printed_metal', 1.0) succeeds")
	t.assert_eq(_count_all_nodes(rig), nodes_after_build, "switching polymer -> metal allocates zero new nodes")
	var st_metal := rig.get_covering_stats()
	t.assert_gt(int(st_metal.get("visible_shell_count", 0)), 12, "printed_metal displays armor shells")
	t.assert_gt(int(st_metal.get("visible_accent_count", 0)), 4, "printed_metal displays beveled armor accents")
	t.assert_true(float(st_metal.get("primary_metallic", 0.0)) >= 0.7, "printed_metal metallic >= 0.7")
	t.assert_true(float(st_metal.get("primary_roughness", 1.0)) <= 0.35, "printed_metal brushed roughness <= 0.35")
	t.assert_true(bool(st_metal.get("hands_unobscured", false)), "printed_metal keeps all 5 articulated fingers unobscured")

	# 3. bioprinted_skin: translucent dermis + arterial/venous vascular network + Anagen scalp hair crown
	var res_skin_hi := rig.set_covering_layer("bioprinted_skin", 0.65, {
		"vascular_perfusion_pct": 95.0,
		"cell_viability_pct": 94.0,
		"hair_follicle_density_per_cm2": 135.0,
	})
	t.assert_true(bool(res_skin_hi.get("ok", false)), "set_covering_layer('bioprinted_skin') succeeds")
	t.assert_eq(_count_all_nodes(rig), nodes_after_build, "switching metal -> bioprinted_skin allocates zero new nodes")
	var st_skin_hi := rig.get_covering_stats()
	t.assert_eq(pmat.transparency, BaseMaterial3D.TRANSPARENCY_ALPHA, "bioprinted_skin at 0.65 uses TRANSPARENCY_ALPHA")
	t.assert_near(float(st_skin_hi.get("dermal_alpha", 0.0)), 0.65, 0.01, "bioprinted_skin dermal alpha == 0.65")
	t.assert_eq(int(st_skin_hi.get("visible_accent_count", -1)), 0, "bioprinted_skin hides mechanical armor accents")
	t.assert_true(int(st_skin_hi.get("visible_vascular_count", 0)) >= 16, "bioprinted_skin renders arterial & venous vascular tubes")
	t.assert_true(bool(st_skin_hi.get("hair_visible", false)), "bioprinted_skin at 135 follicles/cm2 displays Anagen scalp hair crown")
	t.assert_true(int(st_skin_hi.get("visible_hair_count", 0)) >= 5, "dense follicle density shows full sculpted hair locks")
	t.assert_true(bool(st_skin_hi.get("hands_unobscured", false)), "bioprinted_skin leaves 5 articulated fingers clearly visible")

	var art_hi := rig.get_covering_vascular_arterial_material().albedo_color
	var art_hi_emit := rig.get_covering_vascular_arterial_material().emission_energy_multiplier
	var vein_hi := rig.get_covering_vascular_venous_material().albedo_color
	var hair_scale_hi := float(st_skin_hi.get("hair_scale", 0.0))

	# Low vascular perfusion & lower hair density -> visibly paler vessels and sparser/smaller hair crown
	rig.set_covering_layer("bioprinted_skin", 0.65, {
		"vascular_perfusion_pct": 12.0,
		"hair_follicle_density_per_cm2": 40.0,
	})
	var st_skin_lo := rig.get_covering_stats()
	var art_lo := rig.get_covering_vascular_arterial_material().albedo_color
	var art_lo_emit := rig.get_covering_vascular_arterial_material().emission_energy_multiplier
	var vein_lo := rig.get_covering_vascular_venous_material().albedo_color
	t.assert_true(art_hi.r > art_lo.r + 0.25, "high perfusion produces richer crimson arterial color than low perfusion")
	t.assert_true(art_hi_emit > art_lo_emit + 0.20, "high perfusion increases subtle arterial vitality glow")
	t.assert_true(vein_hi.b > vein_lo.b + 0.20, "high perfusion produces richer blue-violet venous color than low perfusion")
	t.assert_true(bool(st_skin_lo.get("hair_visible", false)), "40 follicles/cm2 still shows sparse hair crown")
	t.assert_true(hair_scale_hi > float(st_skin_lo.get("hair_scale", 99.0)), "higher follicle density visibly increases hair crown scale")
	t.assert_true(
		int(st_skin_hi.get("visible_hair_count", 0)) > int(st_skin_lo.get("visible_hair_count", 99)),
		"higher follicle density enables fuller layered hair locks"
	)

	# Follicle density <= 5.0 hides hair crown cleanly
	rig.set_covering_layer("bioprinted_skin", 0.65, {
		"vascular_perfusion_pct": 85.0,
		"hair_follicle_density_per_cm2": 0.0,
	})
	t.assert_false(bool(rig.get_covering_stats().get("hair_visible", true)), "hair crown hidden when hair_follicle_density_per_cm2 == 0")

	# Non-finite and out-of-range opacity clamping
	rig.set_covering_layer("bioprinted_skin", -0.5)
	t.assert_near(rig.get_covering_opacity(), 0.0, 1e-4, "negative opacity clamped to 0.0")
	rig.set_covering_layer("bioprinted_skin", 2.5)
	t.assert_near(rig.get_covering_opacity(), 1.0, 1e-4, "excess opacity clamped to 1.0")
	rig.set_covering_layer("bioprinted_skin", NAN)
	t.assert_near(rig.get_covering_opacity(), 0.65, 1e-4, "NaN opacity falls back safely to 0.65")
	rig.set_covering_layer("bioprinted_skin", INF)
	t.assert_near(rig.get_covering_opacity(), 0.65, 1e-4, "INF opacity falls back safely to 0.65")

	# Verify bone grounding remains flush at y = 0.0 with covering active
	var bb := rig.compute_local_bones_aabb()
	t.assert_near(bb.position.y, 0.0, 0.015, "AnthroRig bones stay grounded at y = 0.0 with covering active")

	# Switching back to "none" hides ALL covering meshes with zero ghost geometry
	var res_back := rig.set_covering_layer("none")
	t.assert_true(bool(res_back.get("ok", false)), "set_covering_layer('none') succeeds")
	t.assert_false(rig.has_covering_layer(), "has_covering_layer() false after switching back to none")
	var st_back := rig.get_covering_stats()
	t.assert_eq(int(st_back.get("total_visible_covering_meshes", -1)), 0, "returning to none hides all covering meshes cleanly")
	t.assert_eq(_count_all_nodes(rig), nodes_after_build, "returning to none leaks zero nodes")

	_free_node(rig)


func _test_robot_visual_3d_coverings_archetypes_and_accents(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 5000.0
	sim.power_water.battery_soc_kwh = 120.0

	# Fabricate units covering all 3 archetypes (standard_anthro, compact_lab, heavy_utility)
	t.assert_true(bool(sim.fabricate_humanoid("Anthro-03", "standard_anthro", "maintenance").get("ok", false)), "fabricate anthro-03")
	t.assert_true(bool(sim.fabricate_humanoid("LabUnit-04", "compact_lab", "bioprinting_assist").get("ok", false)), "fabricate anthro-04")
	t.assert_true(bool(sim.fabricate_humanoid("HeavyUnit-05", "heavy_utility", "drone_fabrication").get("ok", false)), "fabricate anthro-05")
	t.assert_true(bool(sim.fabricate_humanoid("Scout-06", "standard_anthro", "grow_room_tending").get("ok", false)), "fabricate anthro-06")

	var visuals: Dictionary = {}
	var accent_colors: Array[Color] = []
	for rid in sim.robots.get_robot_ids():
		var rv := RobotVisual3D.new()
		t.tree.root.add_child(rv)
		rv.setup(rid, sim)
		visuals[rid] = rv
		t.assert_eq(rv.covering, "none", rid + " starts uncovered at covering == none")
		t.assert_true(rv.has_anthro_rig(), rid + " attaches AnthroRig by default")
		t.assert_true(rv.fleet_collar_accent_mesh != null, rid + " builds FleetCollarAccentMesh")
		var col := rv.get_fleet_accent_color()
		for prev_col in accent_colors:
			var cdiff := absf(col.r - prev_col.r) + absf(col.g - prev_col.g) + absf(col.b - prev_col.b)
			t.assert_true(cdiff > 0.12, rid + " has distinct fleet accent color")
		accent_colors.append(col)

	# Archetype visual scale ordering: compact_lab < standard_anthro < heavy_utility, all grounded at y=0
	var rv_compact := visuals["anthro-04"] as RobotVisual3D
	var rv_std := visuals["anthro-03"] as RobotVisual3D
	var rv_heavy := visuals["anthro-05"] as RobotVisual3D
	t.assert_true(rv_compact.get_anthro_scale() < rv_std.get_anthro_scale(), "compact_lab scale < standard_anthro scale")
	t.assert_true(rv_std.get_anthro_scale() < rv_heavy.get_anthro_scale(), "standard_anthro scale < heavy_utility scale")
	for rv_check in [rv_compact, rv_std, rv_heavy]:
		var pivot := (rv_check as RobotVisual3D).get_node_or_null("AnthroPivot") as Node3D
		t.assert_true(pivot != null and absf(pivot.position.y) < 1e-5, "AnthroPivot stays anchored at local y = 0.0")
		var scaled_min_y := (rv_check as RobotVisual3D).get_anthro_rig().compute_local_bones_aabb().position.y * (rv_check as RobotVisual3D).get_anthro_scale()
		t.assert_near(scaled_min_y, 0.0, 0.015, "archetype feet remain flush at local y = 0.0")

	# Unfabricated coverings rejected with "requires_fabrication" (both 1-arg and explicit fabricated=false)
	for cov in RobotFleetSim.FABRICABLE_COVERINGS:
		var rej1 := rv_std.set_covering(cov)
		t.assert_false(bool(rej1.get("ok", true)), "1-arg unfabricated covering rejected: " + cov)
		t.assert_eq(str(rej1.get("error", "")), "requires_fabrication", "error == requires_fabrication for " + cov)
		t.assert_eq(str(rej1.get("reason", "")), "requires_fabrication", "reason == requires_fabrication for " + cov)
		var rej2 := rv_std.set_covering(cov, false)
		t.assert_false(bool(rej2.get("ok", true)), "explicit fabricated=false rejected: " + cov)
		t.assert_eq(str(rej2.get("error", "")), "requires_fabrication", "explicit fabricated=false error == requires_fabrication")

	# Fabricated coverings accepted with opacity & skin metrics applied cleanly onto AnthroRig
	var ok_poly := rv_std.set_covering("printed_polymer", true, 0.90)
	t.assert_true(bool(ok_poly.get("ok", false)), "fabricated printed_polymer accepted")
	t.assert_true(rv_std.has_anthro_rig(), "printed_polymer keeps AnthroRig attached")
	t.assert_eq(rv_std.get_anthro_rig().get_covering_id(), "printed_polymer", "AnthroRig switched to printed_polymer")
	t.assert_near(rv_std.get_anthro_rig().get_covering_opacity(), 0.90, 1e-4, "AnthroRig opacity == 0.90")

	var ok_skin := rv_std.set_covering("bioprinted_skin", true, 0.65, {
		"vascular_perfusion_pct": 91.0,
		"hair_follicle_density_per_cm2": 120.0,
	})
	t.assert_true(bool(ok_skin.get("ok", false)), "fabricated bioprinted_skin accepted")
	t.assert_true(bool(rv_std.get_anthro_rig().get_covering_stats().get("hair_visible", false)), "bioprinted_skin displays scalp hair crown on RobotVisual3D")
	rv_std.set_covering_opacity(0.32)
	t.assert_near(rv_std.covering_opacity, 0.32, 1e-4, "set_covering_opacity updates RobotVisual3D")
	t.assert_near(rv_std.get_anthro_rig().get_covering_opacity(), 0.32, 1e-4, "set_covering_opacity updates AnthroRig immediately")
	rv_std.set_covering_opacity(NAN)
	t.assert_near(rv_std.covering_opacity, 0.32, 1e-4, "NaN opacity ignored cleanly")

	for rid in visuals.keys():
		_free_node(visuals[rid] as Node)


func _test_anthro_bridge_single_closest_live_tendon_cap(t: TestHarness) -> void:
	var bridge := AnthroBridge.new()
	t.tree.root.add_child(bridge)
	bridge.ensure_data_loaded()

	var cam := Vector3(0.0, -8.0, 0.0)
	var fleet_6 := {
		"atlas-01": {"covering": "none", "covering_opacity": 0.65},
		"pocketpal-02": {"covering": "none", "covering_opacity": 0.65},
		"anthro-03": {"covering": "printed_metal", "covering_opacity": 1.0},
		"anthro-04": {"covering": "bioprinted_skin", "covering_opacity": 0.99},
		"anthro-05": {"covering": "bioprinted_skin", "covering_opacity": 0.65},
		"anthro-06": {"covering": "legacy_printed_shell", "covering_opacity": 0.65},
	}

	# Closest robots are opaque/legacy (anthro-03 @ 1.5m, anthro-04 @ 2.0m, anthro-06 @ 1.0m),
	# so helper MUST skip them and pick closest tendon-visible robot (anthro-05 @ 3.2m vs atlas-01 @ 5.0m)!
	var pos_a := {
		"atlas-01": Vector3(5.0, -8.0, 0.0),
		"pocketpal-02": Vector3(7.5, -8.0, 0.0),
		"anthro-03": Vector3(1.5, -8.0, 0.0),
		"anthro-04": Vector3(2.0, -8.0, 0.0),
		"anthro-05": Vector3(3.2, -8.0, 0.0),
		"anthro-06": Vector3(1.0, -8.0, 0.0),
	}
	var pick_a := AnthroBridge.select_closest_live_tendon_robot(fleet_6, pos_a, cam, 8.0)
	t.assert_eq(pick_a, "anthro-05", "picks single closest eligible cutaway robot (anthro-05 @ 3.2m), skipping closer opaque/legacy robots")

	# Move uncovered pocketpal-02 closer (2.1m) -> becomes the single closest robot
	pos_a["pocketpal-02"] = Vector3(2.1, -8.0, 0.0)
	var pick_b := AnthroBridge.select_closest_live_tendon_robot(fleet_6, pos_a, cam, 8.0)
	t.assert_eq(pick_b, "pocketpal-02", "switches cleanly to single closest uncovered robot (pocketpal-02 @ 2.1m)")

	# All robots beyond 8.0 m -> returns ""
	var pos_far := {
		"atlas-01": Vector3(8.5, -8.0, 0.0),
		"pocketpal-02": Vector3(12.0, -8.0, 0.0),
		"anthro-03": Vector3(9.0, -8.0, 0.0),
		"anthro-04": Vector3(14.0, -8.0, 0.0),
		"anthro-05": Vector3(8.05, -8.0, 0.0),
		"anthro-06": Vector3(10.0, -8.0, 0.0),
	}
	t.assert_eq(
		AnthroBridge.select_closest_live_tendon_robot(fleet_6, pos_far, cam, 8.0),
		"",
		"returns empty string when all 6 robots are > 8.0 m away"
	)

	# Gate checks for cutaway vs opaque coverings
	t.assert_true(
		bridge.should_use_exact_tendon_wrapping("medium", "bioprinted_skin", 4.0, true, 0.65),
		"exact tendons enabled for translucent cutaway bioprinted_skin (opacity 0.65 < 0.95)"
	)
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("high", "bioprinted_skin", 4.0, true, 0.99),
		"exact tendons disabled for fully opaque bioprinted_skin (opacity 0.99)"
	)
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("high", "printed_metal", 4.0, true, 1.0),
		"exact tendons disabled for fully opaque printed_metal"
	)
	t.assert_true(
		bridge.should_use_exact_tendon_wrapping("high", "printed_polymer", 4.0, true, 0.40),
		"exact tendons enabled for cutaway printed_polymer (opacity 0.40)"
	)
	t.assert_false(
		bridge.should_use_exact_tendon_wrapping("low", "bioprinted_skin", 2.0, true, 0.50),
		"exact tendons remain disabled on low quality even with cutaway"
	)

	_free_node(bridge)


func _test_main_dynamic_fleet_ui_bioprint_skin_and_js_hooks(t: TestHarness) -> void:
	var packed := ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(packed is PackedScene, "main.tscn loads cleanly for M8 visual & UI integration")
	if not (packed is PackedScene):
		return
	var main := (packed as PackedScene).instantiate() as SettlementMain
	t.tree.root.add_child(main)

	# Verify WEB_BRIDGE_BOOTSTRAP_JS exposes all Milestone 8 JS hooks
	for js_key in [
		"fabricateHumanoid",
		"decommissionHumanoid",
		"fabricateCovering",
		"equipRobotCovering",
		"setCoveringOpacity",
		"getFleetSummary",
		"startAnthroSkinPrint",
		"fleetSummary",
		"robotCoveringOpacities",
		"coveringInventory",
	]:
		t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, js_key, "WEB_BRIDGE_BOOTSTRAP_JS exposes " + js_key)

	# Build a genuine 2-robot save/5 baseline before fabricating 6 units
	var save5_dict: Dictionary = JSON.parse_string(main.sim.serialize_save_json())
	save5_dict["schema"] = "living-settlement-sim/save/5"
	var r5_sec: Dictionary = save5_dict["robots"]
	r5_sec.erase("covering_inventory")
	r5_sec.erase("fabricated_coverings_total")
	r5_sec.erase("bioprinted_skin_batches")
	r5_sec.erase("fabricated_coverings_history")
	for rid in (r5_sec["robots"] as Dictionary).keys():
		var rd: Dictionary = (r5_sec["robots"] as Dictionary)[rid]
		rd.erase("covering_opacity")
		rd.erase("archetype")
		rd.erase("role_focus")
		rd.erase("fabricated")
		rd.erase("skin_metrics")
	var save5_json := JSON.stringify(save5_dict)

	# Seed resources for full fleet + covering fabrication
	main.sim.economy.cash_usd = 6000.0
	main.sim.power_water.battery_soc_kwh = 120.0

	# Open Workshop & check initial controls
	t.assert_true(main.hud.open_panel("workshop"), "Workshop panel opens")
	var fleet_lbl := main.hud.find_child("WorkshopFleetCountLabel", true, false) as Label
	var decomm_btn := main.hud.find_child("WorkshopDecommissionButton", true, false) as Button
	var fab_btn := main.hud.find_child("WorkshopFabricateHumanoidButton", true, false) as Button
	var cov_opt := main.hud.find_child("WorkshopCoveringOption", true, false) as OptionButton
	var op_slider := main.hud.find_child("WorkshopCoveringOpacitySlider", true, false) as HSlider
	var op_lbl := main.hud.find_child("WorkshopCoveringOpacityLabel", true, false) as Label
	var stock_lbl := main.hud.find_child("WorkshopCoveringStockLabel", true, false) as Label
	var ws_box := main.hud.find_child("WorkshopRobotSelectorBox", true, false) as Container
	var chat_box := main.hud.find_child("ChatRobotSelectorBox", true, false) as Container
	var ml_box := main.hud.find_child("MotorLabRobotSelectorBox", true, false) as Container

	t.assert_true(
		fleet_lbl != null and decomm_btn != null and fab_btn != null and cov_opt != null and op_slider != null and op_lbl != null and stock_lbl != null,
		"Workshop exposes all M8 fleet & covering controls"
	)
	t.assert_true(ws_box != null and chat_box != null and ml_box != null, "All 3 dynamic fleet selector containers exist")
	t.assert_eq(fleet_lbl.text, "Fleet: 2 / 6", "WorkshopFleetCountLabel starts at Fleet: 2 / 6")
	t.assert_false(decomm_btn.visible, "Decommission button hidden for core atlas-01")
	t.assert_true(decomm_btn.disabled, "Decommission button disabled for core atlas-01")
	t.assert_false(fab_btn.disabled, "Fabricate humanoid button enabled when fleet < 6")
	t.assert_eq(ws_box.get_child_count(), 2, "Workshop selector starts with 2 robots")
	t.assert_eq(chat_box.get_child_count(), 2, "Chat selector starts with 2 robots")
	t.assert_eq(ml_box.get_child_count(), 2, "Motor Lab selector starts with 2 robots")
	_assert_pure_ascii(t, fleet_lbl.text, "WorkshopFleetCountLabel")
	_assert_pure_ascii(t, fab_btn.text, "WorkshopFabricateHumanoidButton")
	_assert_pure_ascii(t, stock_lbl.text, "WorkshopCoveringStockLabel")

	# Fabricate 4 humanoids (anthro-03..06) via JS bridge (testing both canonical and alias role names)
	var f3: Dictionary = main.invoke_bridge_method("fabricateHumanoid", ["Anthro-03", "standard_anthro", "maintenance"])
	var f4: Dictionary = main.invoke_bridge_method("fabricateHumanoid", ["BioUnit-04", "compact_lab", "bio_lab"])
	var f5: Dictionary = main.invoke_bridge_method("fabricateHumanoid", ["Titan-05", "heavy_utility", "fabrication"])
	var f6: Dictionary = main.invoke_bridge_method("fabricateHumanoid", ["Agri-06", "standard_anthro", "agriculture"])
	t.assert_true(bool(f3.get("ok", false)) and str(f3.get("robot_id", "")) == "anthro-03", "JS fabricateHumanoid spawns anthro-03")
	t.assert_true(bool(f4.get("ok", false)) and str(f4.get("robot_id", "")) == "anthro-04", "JS fabricateHumanoid spawns anthro-04 (bio_lab alias)")
	t.assert_true(bool(f5.get("ok", false)) and str(f5.get("robot_id", "")) == "anthro-05", "JS fabricateHumanoid spawns anthro-05 (fabrication alias)")
	t.assert_true(bool(f6.get("ok", false)) and str(f6.get("robot_id", "")) == "anthro-06", "JS fabricateHumanoid spawns anthro-06 (agriculture alias)")

	t.assert_eq(main.robots_root.get_child_count(), 6, "Robots node holds 6 live RobotVisual3D instances")
	t.assert_eq(ws_box.get_child_count(), 6, "Workshop selector dynamically rebuilt to 6 robots")
	t.assert_eq(chat_box.get_child_count(), 6, "Chat selector dynamically rebuilt to 6 robots")
	t.assert_eq(ml_box.get_child_count(), 6, "Motor Lab selector dynamically rebuilt to 6 robots")
	t.assert_eq(fleet_lbl.text, "Fleet: 6 / 6", "WorkshopFleetCountLabel updates to Fleet: 6 / 6")
	t.assert_true(fab_btn.disabled, "Fabricate humanoid button disabled at fleet cap 6/6")

	var fleet_sum: Dictionary = main.invoke_bridge_method("getFleetSummary", [])
	t.assert_eq(int(fleet_sum.get("count", 0)), 6, "JS getFleetSummary reports count == 6")
	t.assert_eq((fleet_sum.get("robot_visual_ids", []) as Array).size(), 6, "JS getFleetSummary reports 6 robot_visual_ids")

	# Selecting fabricated anthro-03 enables Decommission button; core atlas-01 hides it
	main.hud.select_workshop_robot("anthro-03")
	t.assert_true(decomm_btn.visible and not decomm_btn.disabled, "Decommission button enabled for fabricated anthro-03")
	main.hud.select_workshop_robot("atlas-01")
	t.assert_false(decomm_btn.visible, "Decommission button hidden again for core atlas-01")

	# Decommission anthro-03 -> RobotVisual3D freed immediately (0 orphans) & all 3 selectors drop to 5
	main.hud.select_workshop_robot("anthro-03")
	var dec3: Dictionary = main.invoke_bridge_method("decommissionHumanoid", ["anthro-03"])
	t.assert_true(bool(dec3.get("ok", false)), "JS decommissionHumanoid('anthro-03') succeeds")
	t.assert_true(main.get_robot_visual("anthro-03") == null, "anthro-03 visual removed from robot_visuals")
	t.assert_eq(main.robots_root.get_child_count(), 5, "decommission frees RobotVisual3D synchronously (5 children, 0 orphans)")
	t.assert_eq(ws_box.get_child_count(), 5, "Workshop selector rebuilt to 5 robots after decommission")
	t.assert_eq(chat_box.get_child_count(), 5, "Chat selector rebuilt to 5 robots after decommission")
	t.assert_eq(ml_box.get_child_count(), 5, "Motor Lab selector rebuilt to 5 robots after decommission")
	t.assert_eq(fleet_lbl.text, "Fleet: 5 / 6", "WorkshopFleetCountLabel updates to Fleet: 5 / 6")
	t.assert_false(fab_btn.disabled, "Fabricate button re-enabled after decommission")

	# Fabricate polymer & metal coverings -> dropdown unlocks -> equip & cutaway sync to 3D AnthroRig
	var fab_poly: Dictionary = main.invoke_bridge_method("fabricateCovering", ["printed_polymer"])
	var fab_metal: Dictionary = main.invoke_bridge_method("fabricateCovering", ["printed_metal"])
	t.assert_true(bool(fab_poly.get("ok", false)), "JS fabricateCovering('printed_polymer') succeeds")
	t.assert_true(bool(fab_metal.get("ok", false)), "JS fabricateCovering('printed_metal') succeeds")
	t.assert_false(cov_opt.is_item_disabled(2), "WorkshopCoveringOption enables printed_polymer once fabricated")
	t.assert_false(cov_opt.is_item_disabled(3), "WorkshopCoveringOption enables printed_metal once fabricated")
	t.assert_true(cov_opt.is_item_disabled(4), "WorkshopCoveringOption still disables bioprinted_skin before bio growth")
	t.assert_contains(stock_lbl.text, "Polymer: 1", "Stock label shows Polymer: 1")
	t.assert_contains(stock_lbl.text, "Metal: 1", "Stock label shows Metal: 1")

	var eq_m: Dictionary = main.invoke_bridge_method("equipRobotCovering", ["anthro-04", "printed_metal"])
	t.assert_true(bool(eq_m.get("ok", false)), "JS equipRobotCovering('anthro-04', 'printed_metal') succeeds")
	var rv4 := main.get_robot_visual("anthro-04")
	t.assert_true(rv4 != null and rv4.has_anthro_rig(), "anthro-04 retains AnthroRig with printed_metal")
	t.assert_eq(rv4.get_anthro_rig().get_covering_id(), "printed_metal", "anthro-04 AnthroRig wears printed_metal")
	var op_m: Dictionary = main.invoke_bridge_method("setCoveringOpacity", ["anthro-04", 0.40])
	t.assert_true(bool(op_m.get("ok", false)), "JS setCoveringOpacity('anthro-04', 0.40) succeeds")
	t.assert_near(rv4.get_anthro_rig().get_covering_opacity(), 0.40, 1e-4, "anthro-04 AnthroRig opacity updated to 0.40")

	# Bioprinting anthro_vascular_skin -> stock -> equip -> vascular skin + hair + cutaway end-to-end
	t.assert_true(main.hud.open_bio_labs_tab("bioprinting"), "Bioprinting tab opens")
	var skin_btn := main.hud.find_child("BioprintStartAnthroSkinButton", true, false) as Button
	t.assert_true(skin_btn != null, "BioprintStartAnthroSkinButton preset exists in BioLabsPanel")
	if skin_btn != null:
		_assert_pure_ascii(t, skin_btn.text, "BioprintStartAnthroSkinButton")

	var st_skin: Dictionary = main.invoke_bridge_method("startAnthroSkinPrint", [])
	t.assert_true(bool(st_skin.get("ok", false)), "JS startAnthroSkinPrint() starts anthro_vascular_skin batch")
	t.assert_eq(str(main.sim.bio_labs.bioprinting["active_batch"]), BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN, "active_batch == anthro_vascular_skin")

	main.advance_sim_hours(5.0)
	t.assert_eq(int(main.sim.robots.covering_inventory["bioprinted_skin"]), 1, "completed skin batch credits bioprinted_skin inventory == 1")
	t.assert_true(main.hud._bp_readout_label != null, "Bioprinting telemetry readout exists")
	if main.hud._bp_readout_label != null:
		var bp_txt := main.hud._bp_readout_label.get_parsed_text()
		t.assert_contains(bp_txt, "Anthro Skin Perfusion", "Bioprinting readout shows vascular perfusion %")
		t.assert_contains(bp_txt, "Anagen Hair Follicles", "Bioprinting readout shows Anagen hair follicle density")
		t.assert_contains(bp_txt, "Bioprinted Skin Stock: 1", "Bioprinting readout shows bioprinted skin stock == 1")
		_assert_pure_ascii(t, bp_txt, "BioprintReadout")

	# Equip bioprinted_skin on atlas-01 and test cutaway slider & 3D vascular/hair rendering
	main.hud.open_panel("workshop")
	main.hud.select_workshop_robot("atlas-01")
	t.assert_false(cov_opt.is_item_disabled(4), "WorkshopCoveringOption unlocks bioprinted_skin once grown")
	var eq_skin: Dictionary = main.invoke_bridge_method("equipRobotCovering", ["atlas-01", "bioprinted_skin"])
	t.assert_true(bool(eq_skin.get("ok", false)), "JS equipRobotCovering('atlas-01', 'bioprinted_skin') succeeds")
	var atlas_rig := main.get_robot_visual("atlas-01").get_anthro_rig()
	t.assert_true(atlas_rig != null, "atlas-01 keeps AnthroRig with bioprinted_skin")
	var a_stats := atlas_rig.get_covering_stats()
	t.assert_eq(str(a_stats.get("covering", "")), "bioprinted_skin", "atlas-01 AnthroRig wears bioprinted_skin")
	t.assert_near(float(a_stats.get("dermal_alpha", 0.0)), 0.65, 0.01, "atlas-01 bioprinted_skin defaults to 0.65 cutaway alpha")
	t.assert_true(int(a_stats.get("visible_vascular_count", 0)) >= 16, "atlas-01 renders subdermal vascular vessels")
	t.assert_true(bool(a_stats.get("hair_visible", false)), "atlas-01 renders Anagen scalp hair crown")
	t.assert_true(bool(a_stats.get("hands_unobscured", false)), "atlas-01 5-finger hands remain unobscured")

	# Drive cutaway opacity via HUD slider -> immediately updates sim & AnthroRig
	op_slider.value = 0.30
	t.assert_near(main.sim.robots.get_robot_covering_opacity("atlas-01"), 0.30, 1e-4, "Workshop opacity slider updates sim opacity to 0.30")
	t.assert_near(atlas_rig.get_covering_opacity(), 0.30, 1e-4, "Workshop opacity slider updates AnthroRig immediately")
	t.assert_eq(op_lbl.text, "30%", "Workshop opacity readout updates to 30%")

	# Reloading 2-robot save/5 cleans up fabricated RobotVisual3D nodes with zero orphans & resets all 3 HUD selectors
	var load5 := main.load_save_json(save5_json)
	t.assert_true(bool(load5.get("ok", false)), "reloading 2-robot save/5 succeeds after 5-robot fleet")
	t.assert_eq(main.robots_root.get_child_count(), 2, "save/5 reload frees fabricated RobotVisual3D nodes (2 children, 0 orphans)")
	t.assert_true(main.get_robot_visual("anthro-04") == null and main.get_robot_visual("anthro-05") == null, "fabricated robot visuals cleared on save/5 reload")
	t.assert_eq(ws_box.get_child_count(), 2, "Workshop selector cleanly drops back to 2 robots on save/5 reload")
	t.assert_eq(chat_box.get_child_count(), 2, "Chat selector cleanly drops back to 2 robots on save/5 reload")
	t.assert_eq(ml_box.get_child_count(), 2, "Motor Lab selector cleanly drops back to 2 robots on save/5 reload")
	t.assert_eq(main.get_robot_visual("atlas-01").covering, "none", "atlas-01 restored to none on save/5 reload")
	t.assert_eq(
		int(main.get_robot_visual("atlas-01").get_anthro_rig().get_covering_stats().get("total_visible_covering_meshes", -1)),
		0,
		"atlas-01 hides all covering meshes cleanly on save/5 reload"
	)

	main.hud.close_all_panels()
	_free_node(main)


func _test_m8_review_regressions(t: TestHarness) -> void:
	# --- 1. AnthroRig vascular containment, opaque hiding, 0% cutaway hiding, render_priority, metrics reset & carpal check ---
	var rig := AnthroRig.new()
	t.tree.root.add_child(rig)
	t.assert_true(rig.setup("high", "all"), "review regression: AnthroRig.setup succeeds")

	rig.set_covering_layer("bioprinted_skin", 0.65, {
		"vascular_perfusion_pct": 92.0,
		"hair_follicle_density_per_cm2": 130.0,
	})

	# Check deterministic render_priority & explicit DEPTH_DRAW_OPAQUE_ONLY across covering materials
	var pmat := rig.get_covering_primary_material()
	var amat := rig.get_covering_accent_material()
	var vmat := rig.get_covering_visor_material()
	var hmat := rig.get_covering_hair_material()
	t.assert_true(pmat != null and amat != null and vmat != null and hmat != null, "all 4 covering materials exist")
	t.assert_true(pmat.render_priority >= 1, "primary covering material render_priority >= 1")
	t.assert_true(amat.render_priority >= pmat.render_priority, "accent render_priority >= primary")
	t.assert_true(vmat.render_priority >= pmat.render_priority, "visor render_priority >= primary")
	t.assert_true(hmat.render_priority >= pmat.render_priority, "hair render_priority >= primary")
	t.assert_eq(pmat.depth_draw_mode, BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY, "primary uses DEPTH_DRAW_OPAQUE_ONLY")
	t.assert_eq(amat.depth_draw_mode, BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY, "accent uses DEPTH_DRAW_OPAQUE_ONLY")
	t.assert_eq(vmat.depth_draw_mode, BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY, "visor uses DEPTH_DRAW_OPAQUE_ONLY")
	t.assert_eq(hmat.depth_draw_mode, BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY, "hair uses DEPTH_DRAW_OPAQUE_ONLY")

	# Verify EVERY subdermal vascular vessel (all 22) stays strictly inside its parent covering shell envelope
	var vessel_checked := 0

	# Torso: ellipsoid CoverMesh_torso (SphereMesh r=0.5) -> both ends incl. tube radius must satisfy norm_r2 <= 0.88
	var torso_body := rig.get_body_node("torso")
	var torso_shell := torso_body.get_node_or_null("CoverMesh_torso") as MeshInstance3D
	t.assert_true(torso_shell != null, "CoverMesh_torso exists")
	if torso_shell != null:
		var tc := torso_shell.position
		var ta := torso_shell.scale * 0.5
		for ch in torso_body.get_children():
			if ch is MeshInstance3D and str(ch.name).begins_with("CoverVascular"):
				var vmi := ch as MeshInstance3D
				vessel_checked += 1
				var tube_r := 0.5 * maxf(vmi.scale.x, vmi.scale.z)
				var max_r2 := 0.0
				for end_y in [-0.5, 0.5]:
					var end_p: Vector3 = vmi.transform * Vector3(0.0, end_y, 0.0)
					var radial_xy := Vector2(end_p.x - tc.x, end_p.y - tc.y)
					var out_dir := radial_xy.normalized() if radial_xy.length() > 1e-6 else Vector2(1.0, 0.0)
					var p_outer := Vector3(end_p.x + out_dir.x * tube_r, end_p.y + out_dir.y * tube_r, end_p.z)
					var dx := (p_outer.x - tc.x) / ta.x
					var dy := (p_outer.y - tc.y) / ta.y
					var dz := (p_outer.z - tc.z) / ta.z
					max_r2 = maxf(max_r2, dx * dx + dy * dy + dz * dz)
				t.assert_true(
					max_r2 <= 0.88,
					"%s stays inside torso ellipsoid (max_norm_r2=%.4f <= 0.88)" % [str(vmi.name), max_r2]
				)

	# Neck: cylinder CoverMesh_neck (min_r = 0.46 * scale.x) -> both ends incl. tube radius <= 0.036 m
	var neck_body := rig.get_body_node("neck")
	var neck_shell := neck_body.get_node_or_null("CoverMesh_neck") as MeshInstance3D
	t.assert_true(neck_shell != null, "CoverMesh_neck exists")
	if neck_shell != null:
		var nc := neck_shell.position
		var neck_min_r := 0.46 * neck_shell.scale.x
		var neck_half_z := 0.5 * neck_shell.scale.y
		for ch in neck_body.get_children():
			if ch is MeshInstance3D and str(ch.name).begins_with("CoverVascular"):
				var vmi := ch as MeshInstance3D
				vessel_checked += 1
				var tube_r := 0.5 * maxf(vmi.scale.x, vmi.scale.z)
				for end_y in [-0.5, 0.5]:
					var end_p: Vector3 = vmi.transform * Vector3(0.0, end_y, 0.0)
					var r_outer := Vector2(end_p.x - nc.x, end_p.y - nc.y).length() + tube_r
					var dz := absf(end_p.z - nc.z)
					t.assert_true(
						r_outer <= 0.036 and r_outer <= neck_min_r - 0.003,
						"%s endpoint r_outer=%.4f stays inside neck shell (<= 0.036, min_r=%.4f)" % [str(vmi.name), r_outer, neck_min_r]
					)
					t.assert_true(
						dz <= neck_half_z - 0.003,
						"%s endpoint axial dz=%.4f stays inside neck length (half_z=%.4f)" % [str(vmi.name), dz, neck_half_z]
					)

	# Limbs: distally tapered _cover_limb_mesh (distal_r = 0.40 * scale.x) -> both ends incl. tube_r <= distal_r - 0.003
	var limb_pairs := [
		["humerus_r", "CoverMesh_humerus_r"],
		["humerus_l", "CoverMesh_humerus_l"],
		["ulna_r", "CoverMesh_forearm_r"],
		["ulna_l", "CoverMesh_forearm_l"],
		["femur_r", "CoverMesh_femur_r"],
		["femur_l", "CoverMesh_femur_l"],
		["tibia_r", "CoverMesh_tibia_r"],
		["tibia_l", "CoverMesh_tibia_l"],
	]
	for pair in limb_pairs:
		var bnode := rig.get_body_node(str(pair[0]))
		var shell := bnode.get_node_or_null(str(pair[1])) as MeshInstance3D
		t.assert_true(shell != null, str(pair[1]) + " exists")
		if shell == null:
			continue
		var sc := shell.position
		var distal_r := 0.40 * shell.scale.x
		var half_z := 0.5 * shell.scale.y
		for ch in bnode.get_children():
			if ch is MeshInstance3D and str(ch.name).begins_with("CoverVascular"):
				var vmi := ch as MeshInstance3D
				vessel_checked += 1
				var tube_r := 0.5 * maxf(vmi.scale.x, vmi.scale.z)
				for end_y in [-0.5, 0.5]:
					var end_p: Vector3 = vmi.transform * Vector3(0.0, end_y, 0.0)
					var r_outer := Vector2(end_p.x - sc.x, end_p.y - sc.y).length() + tube_r
					var dz := absf(end_p.z - sc.z)
					t.assert_true(
						r_outer <= distal_r - 0.003,
						"%s endpoint r_outer=%.4f <= distal_r-0.003 (%.4f)" % [str(vmi.name), r_outer, distal_r - 0.003]
					)
					t.assert_true(
						dz <= half_z - 0.003,
						"%s endpoint dz=%.4f <= half_z-0.003 (%.4f)" % [str(vmi.name), dz, half_z - 0.003]
					)
	t.assert_eq(vessel_checked, 22, "all 22 subdermal vascular vessels verified against parent covering envelopes")

	# Opaque bioprinted_skin (opacity = 1.0) hides all 22 subdermal vessels cleanly
	rig.set_covering_layer("bioprinted_skin", 1.0)
	t.assert_eq(
		int(rig.get_covering_stats().get("visible_vascular_count", -1)),
		0,
		"opaque bioprinted_skin (opacity 1.0) hides all subdermal vessels"
	)

	# Cutaway opacity = 0.0 hides shells, accents, visor, vessels, and hair cleanly across all 3 coverings
	var visor_node := rig.get_body_node("head").get_node_or_null("CoverAccent_visor") as MeshInstance3D
	t.assert_true(visor_node != null, "CoverAccent_visor node exists on head")
	for cov_zero in ["printed_polymer", "printed_metal", "bioprinted_skin"]:
		rig.set_covering_layer(cov_zero, 0.0)
		var st_z := rig.get_covering_stats()
		t.assert_eq(int(st_z.get("visible_shell_count", -1)), 0, cov_zero + " at opacity 0.0 hides all shells")
		t.assert_eq(int(st_z.get("visible_accent_count", -1)), 0, cov_zero + " at opacity 0.0 hides all accents")
		t.assert_eq(int(st_z.get("visible_vascular_count", -1)), 0, cov_zero + " at opacity 0.0 hides all vessels")
		t.assert_false(bool(st_z.get("hair_visible", true)), cov_zero + " at opacity 0.0 hides hair crown")
		t.assert_eq(int(st_z.get("total_visible_covering_meshes", -1)), 0, cov_zero + " at opacity 0.0 shows 0 covering meshes")
		if visor_node != null:
			t.assert_false(visor_node.visible, cov_zero + " at opacity 0.0 hides CoverAccent_visor")

	# Minor #1: skin_metrics = null preserves existing metrics while explicit {} resets cleanly to defaults
	rig.set_covering_layer("bioprinted_skin", 0.65, {
		"vascular_perfusion_pct": 14.0,
		"hair_follicle_density_per_cm2": 0.0,
	})
	rig.set_covering_layer("bioprinted_skin", 0.50)
	var st_preserved := rig.get_covering_stats()
	t.assert_near(float(st_preserved.get("vascular_perfusion_pct", 0.0)), 14.0, 1e-3, "omitted/null skin_metrics preserves perfusion")
	t.assert_false(bool(st_preserved.get("hair_visible", true)), "omitted/null skin_metrics preserves 0 hair density")
	rig.set_covering_layer("bioprinted_skin", 0.65, {})
	var st_reset := rig.get_covering_stats()
	t.assert_near(
		float(st_reset.get("vascular_perfusion_pct", 0.0)),
		AnthroRig.DEFAULT_VASCULAR_PERFUSION_PCT,
		1e-3,
		"explicit empty {} resets vascular_perfusion_pct to default"
	)
	t.assert_near(
		float(st_reset.get("hair_follicle_density_per_cm2", 0.0)),
		AnthroRig.DEFAULT_HAIR_FOLLICLE_DENSITY,
		1e-3,
		"explicit empty {} resets hair_follicle_density_per_cm2 to default"
	)
	t.assert_true(bool(st_reset.get("hair_visible", false)), "explicit empty {} restores default visible hair crown")

	# Minor #4: remaining 5 carpal bones guarded in _are_hands_unobscured()
	var hamate_node := rig.get_body_node("hamate_r")
	t.assert_true(hamate_node != null, "hamate_r carpal body node exists")
	if hamate_node != null:
		var dummy_cov := MeshInstance3D.new()
		dummy_cov.name = "CoverDummyCarpalTest"
		hamate_node.add_child(dummy_cov)
		t.assert_false(bool(rig.get_covering_stats().get("hands_unobscured", true)), "hands_unobscured detects cover node on hamate_r carpal")
		hamate_node.remove_child(dummy_cov)
		dummy_cov.free()
		t.assert_true(bool(rig.get_covering_stats().get("hands_unobscured", false)), "hands_unobscured returns true once carpal cover node removed")

	_free_node(rig)

	# --- 2. RobotVisual3D Minor #1 (reset skin_metrics via apply_robot_state) & Minor #2 (no double-scaling FleetCollarAccentMesh) ---
	var sim_rv := SettlementSim.new()
	sim_rv.economy.cash_usd = 5000.0
	sim_rv.power_water.battery_soc_kwh = 120.0
	sim_rv.fabricate_humanoid("CompactUnit", "compact_lab", "bioprinting_assist")
	sim_rv.fabricate_humanoid("HeavyUnit", "heavy_utility", "maintenance")
	for check_rid in ["anthro-03", "anthro-04"]:
		var rv_chk := RobotVisual3D.new()
		t.tree.root.add_child(rv_chk)
		rv_chk.setup(check_rid, sim_rv)
		var bm := rv_chk.fleet_collar_accent_mesh.mesh as BoxMesh
		t.assert_true(bm != null, check_rid + " FleetCollarAccentMesh uses BoxMesh")
		if bm != null:
			t.assert_near(bm.size.x, 0.19, 1e-4, check_rid + " FleetCollarAccentMesh BoxMesh keeps unscaled base size (no double-scaling)")
			var eff_w := bm.size.x * rv_chk.fleet_collar_accent_mesh.scale.x
			var exp_w := 0.19 * 0.82 * rv_chk.get_anthro_scale()
			t.assert_near(eff_w, exp_w, 1e-4, check_rid + " FleetCollarAccentMesh effective width scales linearly with archetype")
		rv_chk.set_covering("bioprinted_skin", true, 0.65, {"vascular_perfusion_pct": 16.0, "hair_follicle_density_per_cm2": 0.0})
		t.assert_false(bool(rv_chk.get_anthro_rig().get_covering_stats().get("hair_visible", true)), check_rid + " custom 0 hair density applied")
		rv_chk.apply_robot_state({"covering": "bioprinted_skin", "covering_opacity": 0.65, "skin_metrics": {}})
		t.assert_near(
			float(rv_chk.get_anthro_rig().get_covering_stats().get("vascular_perfusion_pct", 0.0)),
			AnthroRig.DEFAULT_VASCULAR_PERFUSION_PCT,
			1e-3,
			check_rid + " apply_robot_state with empty skin_metrics resets AnthroRig defaults"
		)
		_free_node(rv_chk)

	# --- 3. AnthroBridge Important #6: null & non-numeric covering_opacity handled safely without crashing or treating as 0.0 ---
	var bad_op_robots := {
		"anthro-03": {"covering": "bioprinted_skin", "covering_opacity": null},
		"anthro-04": {"covering": "bioprinted_skin", "covering_opacity": "bogus"},
		"anthro-05": {"covering": "bioprinted_skin", "covering_opacity": "0.65"},
		"atlas-01": {"covering": "none", "covering_opacity": 1.0},
	}
	var bad_op_pos := {
		"anthro-03": Vector3(1.0, -8.0, 0.0),
		"anthro-04": Vector3(1.5, -8.0, 0.0),
		"anthro-05": Vector3(3.0, -8.0, 0.0),
		"atlas-01": Vector3(4.5, -8.0, 0.0),
	}
	var cam_pos := Vector3(0.0, -8.0, 0.0)
	t.assert_eq(
		AnthroBridge.select_closest_live_tendon_robot(bad_op_robots, bad_op_pos, cam_pos, 8.0),
		"anthro-05",
		"select_closest_live_tendon_robot skips null & non-numeric opacity safely and accepts numeric string '0.65'"
	)
	bad_op_pos["anthro-05"] = Vector3(12.0, -8.0, 0.0)
	t.assert_eq(
		AnthroBridge.select_closest_live_tendon_robot(bad_op_robots, bad_op_pos, cam_pos, 8.0),
		"atlas-01",
		"select_closest_live_tendon_robot falls back to uncovered atlas-01 when closer entries have null/'bogus' opacity"
	)

	# --- 4. Full Main + HUD + DialogueBridge + AnthroBridge regressions (Important #3, #4, #5, #7 & Minor #3) ---
	var packed := ResourceLoader.load("res://scenes/main.tscn")
	if not (packed is PackedScene):
		return
	var main := (packed as PackedScene).instantiate() as SettlementMain
	t.tree.root.add_child(main)
	main.sim.economy.cash_usd = 5000.0
	main.sim.power_water.battery_soc_kwh = 120.0

	# Important #5: fail-closed JS bridge defaults for setCoveringOpacity & fabricateCovering
	var bad_op_null: Dictionary = main.invoke_bridge_method("setCoveringOpacity", ["atlas-01", null])
	var bad_op_str: Dictionary = main.invoke_bridge_method("setCoveringOpacity", ["atlas-01", "bogus"])
	var bad_op_missing: Dictionary = main.invoke_bridge_method("setCoveringOpacity", ["atlas-01"])
	t.assert_false(bool(bad_op_null.get("ok", true)), "JS setCoveringOpacity(null) fails closed")
	t.assert_eq(str(bad_op_null.get("reason", "")), "invalid_opacity", "JS setCoveringOpacity(null) reason == invalid_opacity")
	t.assert_false(bool(bad_op_str.get("ok", true)), "JS setCoveringOpacity('bogus') fails closed")
	t.assert_eq(str(bad_op_str.get("reason", "")), "invalid_opacity", "JS setCoveringOpacity('bogus') reason == invalid_opacity")
	t.assert_false(bool(bad_op_missing.get("ok", true)), "JS setCoveringOpacity(missing) fails closed")
	t.assert_eq(str(bad_op_missing.get("reason", "")), "invalid_opacity", "JS setCoveringOpacity(missing) reason == invalid_opacity")

	var cash_before_bad_fab := main.sim.economy.cash_usd
	var poly_before_bad_fab := int(main.sim.robots.covering_inventory.get("printed_polymer", 0))
	var bad_fab_null: Dictionary = main.invoke_bridge_method("fabricateCovering", [null])
	var bad_fab_missing: Dictionary = main.invoke_bridge_method("fabricateCovering", [])
	t.assert_false(bool(bad_fab_null.get("ok", true)), "JS fabricateCovering(null) fails closed")
	t.assert_eq(str(bad_fab_null.get("reason", "")), "unknown_covering", "JS fabricateCovering(null) reason == unknown_covering")
	t.assert_false(bool(bad_fab_missing.get("ok", true)), "JS fabricateCovering() fails closed")
	t.assert_near(main.sim.economy.cash_usd, cash_before_bad_fab, 1e-4, "failed fabricateCovering(null) deducts $0")
	t.assert_eq(
		int(main.sim.robots.covering_inventory.get("printed_polymer", 0)),
		poly_before_bad_fab,
		"failed fabricateCovering(null) adds 0 polymer stock"
	)

	# Important #4: switching Workshop robots with differing charging_enabled fires zero spurious mutations
	main.sim.robots.set_robot_charging("atlas-01", true)
	main.sim.robots.set_robot_charging("pocketpal-02", false)
	main.hud.open_panel("workshop")
	main.hud.select_workshop_robot("atlas-01")
	var mut_count := [0]
	var mut_cb := func() -> void:
		mut_count[0] = int(mut_count[0]) + 1
	main.hud.state_mutated.connect(mut_cb)
	main.hud.select_workshop_robot("pocketpal-02")
	main.hud.select_workshop_robot("atlas-01")
	main.hud.select_workshop_robot("pocketpal-02")
	main.hud.state_mutated.disconnect(mut_cb)
	t.assert_eq(int(mut_count[0]), 0, "switching Workshop robots with different charging_enabled emits 0 spurious state_mutated signals")
	t.assert_true(bool(main.sim.robots.get_robot("atlas-01").get("charging_enabled", false)), "atlas-01 charging_enabled preserved as true")
	t.assert_false(bool(main.sim.robots.get_robot("pocketpal-02").get("charging_enabled", true)), "pocketpal-02 charging_enabled preserved as false")

	# Important #3: HUD selectors reject unknown & decommissioned IDs without mutating selection
	main.hud.select_workshop_robot("atlas-01")
	main.hud.select_chat_robot("atlas-01")
	main.hud.select_motor_lab_robot("atlas-01")
	main.hud.select_workshop_robot("nonexistent-99")
	main.hud.select_chat_robot("nonexistent-99")
	main.hud.select_motor_lab_robot("nonexistent-99")
	t.assert_eq(main.hud._selected_workshop_robot, "atlas-01", "select_workshop_robot ignores unknown robot ID")
	t.assert_eq(main.hud._selected_chat_robot, "atlas-01", "select_chat_robot ignores unknown robot ID")
	t.assert_eq(main.hud._selected_motor_lab_robot, "atlas-01", "select_motor_lab_robot ignores unknown robot ID")
	main.open_motor_lab("nonexistent-99")
	t.assert_eq(
		main.hud._selected_motor_lab_robot,
		main.anthro_bridge.motor_lab_robot_id,
		"main.open_motor_lab syncs HUD to resolved anthro_bridge.motor_lab_robot_id"
	)

	# Important #7: decommissioning the active Motor Lab + Dialogue robot resets motor_lab_robot_id BEFORE close_motor_lab,
	# closes/syncs Motor Lab panel, and resets dialogue_bridge.active_robot_id
	var fab_ml := main.fabricate_humanoid("MotorUnit-03", "standard_anthro", "motor_lab_subject")
	t.assert_true(bool(fab_ml.get("ok", false)), "fabricate anthro-03 for Motor Lab decommission test")
	main.open_motor_lab("anthro-03")
	t.assert_eq(main.anthro_bridge.motor_lab_robot_id, "anthro-03", "Motor Lab opened on anthro-03")
	t.assert_eq(main.hud.get_active_panel(), "motor_lab", "HUD active_panel == motor_lab")
	main.dialogue_bridge.set_active_robot("anthro-03")
	t.assert_eq(main.dialogue_bridge.active_robot_id, "anthro-03", "dialogue_bridge active_robot_id == anthro-03")

	var emitted_states: Array = []
	var sc_cb := func(st: Dictionary) -> void:
		emitted_states.append(st.duplicate(true))
	main.anthro_bridge.state_changed.connect(sc_cb)
	var dec_ml := main.decommission_humanoid("anthro-03")
	main.anthro_bridge.state_changed.disconnect(sc_cb)
	t.assert_true(bool(dec_ml.get("ok", false)), "decommission_humanoid('anthro-03') succeeds while Motor Lab open")
	t.assert_true(emitted_states.size() >= 1, "anthro_bridge emitted state_changed on active Motor Lab robot decommission")
	for st_item in emitted_states:
		var sd := st_item as Dictionary
		t.assert_eq(str(sd.get("motor_lab_robot_id", "")), "atlas-01", "state_changed emits motor_lab_robot_id == atlas-01 (never deleted ID)")
		t.assert_false(bool(sd.get("motor_lab_open", true)), "state_changed emits motor_lab_open == false")
	t.assert_eq(main.anthro_bridge.motor_lab_robot_id, "atlas-01", "anthro_bridge.motor_lab_robot_id reset to atlas-01")
	t.assert_false(main.anthro_bridge.motor_lab_open, "anthro_bridge.motor_lab_open == false after decommission")
	t.assert_eq(main.hud.get_active_panel(), "", "HUD Motor Lab panel closed/synced cleanly on active robot decommission")
	t.assert_eq(main.hud._selected_motor_lab_robot, "atlas-01", "HUD selected Motor Lab robot reset to atlas-01")
	t.assert_eq(main.dialogue_bridge.active_robot_id, "atlas-01", "dialogue_bridge.active_robot_id reset to atlas-01")

	# Selecting the now-decommissioned ID must also be rejected cleanly
	main.hud.select_workshop_robot("anthro-03")
	main.hud.select_chat_robot("anthro-03")
	main.hud.select_motor_lab_robot("anthro-03")
	t.assert_eq(main.hud._selected_workshop_robot, "atlas-01", "select_workshop_robot rejects decommissioned anthro-03")
	t.assert_eq(main.hud._selected_chat_robot, "atlas-01", "select_chat_robot rejects decommissioned anthro-03")
	t.assert_eq(main.hud._selected_motor_lab_robot, "atlas-01", "select_motor_lab_robot rejects decommissioned anthro-03")

	# Minor #3: Bioprinting readout shows live projected perfusion while growing a new anthro_vascular_skin batch even after prior batch
	main.hud.open_bio_labs_tab("bioprinting")
	t.assert_true(bool(main.start_anthro_skin_print().get("ok", false)), "start first anthro_vascular_skin batch")
	main.advance_sim_hours(5.0)
	t.assert_eq(main.sim.robots.bioprinted_skin_batches.size(), 1, "first skin batch completed")
	var b1_perf := float((main.sim.robots.bioprinted_skin_batches[0] as Dictionary).get("vascular_perfusion_pct", 0.0))
	t.assert_true(b1_perf > 75.0, "first completed skin batch has high perfusion (> 75%)")
	main.sim.bio_labs.bioprinting["cell_viability_pct"] = 55.0
	main.sim.bio_labs.bioprinting["sterility_pct"] = 80.0
	t.assert_true(bool(main.start_anthro_skin_print().get("ok", false)), "start second anthro_vascular_skin batch at lowered viability")
	main.hud.refresh_hud()
	var live_bp_txt := main.hud._bp_readout_label.get_parsed_text()
	t.assert_contains(
		live_bp_txt,
		"Anthro Skin Perfusion: 52.8%",
		"Bioprinting readout shows live projected perfusion (52.8%) during active skin growth rather than prior completed batch"
	)

	main.hud.close_all_panels()
	_free_node(main)
