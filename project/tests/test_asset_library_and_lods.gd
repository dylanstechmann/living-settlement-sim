extends RefCounted


func run(t: TestHarness) -> void:
	_test_asset_library_manifest_caching_and_fallback(t)
	_test_asset_library_lod_tier_ranges(t)
	_test_world_builder_tier1_campus_and_dynamic_buildables(t)
	_test_quality_manager_lod_switching_and_external_dynamic_root(t)
	_test_tier1_tier0_toggle_zero_node_leaks(t)


func _test_asset_library_manifest_caching_and_fallback(t: TestHarness) -> void:
	var lib := AssetLibrary.new()
	t.assert_eq(lib.visual_asset_tier, "tier1", "AssetLibrary defaults to tier1")
	t.assert_eq(lib.get_loaded_scene_count(), 0, "PackedScene cache starts empty")

	var tier1_ids := lib.get_tier1_asset_ids()
	t.assert_true(tier1_ids.size() >= 20, "manifest exposes >= 20 Tier-1 asset ids")

	var sample_ids := [
		"bioprinting_bench",
		"diaper_machine_m01_gantry",
		"hydro_rack_4tier",
		"solar_panel_row_5kw",
		"drone_printer_r2",
	]
	for aid in sample_ids:
		t.assert_true(lib.has_tier1_asset(aid), "has_tier1_asset true for " + aid)
		var entry := lib.get_manifest_entry(aid)
		t.assert_true(not entry.is_empty(), "get_manifest_entry populated for " + aid)
		t.assert_true(str(entry.get("tier1_glb", "")).ends_with(".glb"), "manifest entry has .glb path for " + aid)

	# Tier-0-only and unknown entries return false / null cleanly
	for missing_id in ["room_central_atrium", "chassis_humanoid_std", "sports_court_ball", "does_not_exist_xyz"]:
		t.assert_false(lib.has_tier1_asset(missing_id), "has_tier1_asset false for " + missing_id)
		t.assert_true(lib.instantiate_visual(missing_id, Vector3.ONE, "medium") == null, "instantiate_visual returns null for " + missing_id)
	t.assert_true(lib.get_manifest_entry("does_not_exist_xyz").is_empty(), "unknown manifest entry returns empty Dictionary")

	# Instantiate all 5 core sample assets, verify caching, AABB fit, vertex AO opt-in, and zero physics colliders
	var expected_cache := 0
	for aid in sample_ids:
		var entry := lib.get_manifest_entry(aid)
		var sz_arr: Array = (entry.get("tier0_procedural", {}) as Dictionary).get("size_m", [1.0, 1.0, 1.0])
		var target_sz := Vector3(float(sz_arr[0]), float(sz_arr[1]), float(sz_arr[2]))

		var vis := lib.instantiate_visual(aid, target_sz, "high")
		expected_cache += 1
		t.assert_true(vis != null, "instantiate_visual returns Node3D for " + aid)
		t.assert_eq(lib.get_loaded_scene_count(), expected_cache, "PackedScene cache count increments once per unique asset: " + aid)
		if vis != null:
			t.assert_eq(str(vis.get_meta("tier1_asset_id", "")), aid, "tier1_asset_id meta matches " + aid)
			t.assert_true(bool(vis.get_meta("tier1_visual_root", false)), "tier1_visual_root meta true on " + aid)
			t.assert_eq(_count_physics_nodes(vis), 0, "Tier-1 visual contains zero physics/collider nodes: " + aid)

			var lod0 := _find_lod_mesh(vis, "LOD0_High")
			var lod1 := _find_lod_mesh(vis, "LOD1_Medium")
			var lod2 := _find_lod_mesh(vis, "LOD2_Low")
			t.assert_true(lod0 != null and lod1 != null and lod2 != null, "all 3 LOD meshes present on " + aid)

			# Bottom-center AABB fit check against target_sz
			if lod0 != null and lod0.mesh != null:
				var aabb := _transformed_aabb(vis, lod0)
				t.assert_near(aabb.position.y, 0.0, 0.02, "bottom flush at y=0 for " + aid)
				var center := aabb.position + aabb.size * 0.5
				t.assert_near(center.x, 0.0, 0.02, "centered on X for " + aid)
				t.assert_near(center.z, 0.0, 0.02, "centered on Z for " + aid)
				t.assert_near(aabb.size.x, target_sz.x, 0.02, "AABB width matches target_size_m.x for " + aid)
				t.assert_near(aabb.size.y, target_sz.y, 0.02, "AABB height matches target_size_m.y for " + aid)
				t.assert_near(aabb.size.z, target_sz.z, 0.02, "AABB depth matches target_size_m.z for " + aid)

			# Vertex AO opt-in check across every surface of every MeshInstance3D
			var ao_checked := _assert_vertex_ao_surface_opt_in(t, vis, aid)
			t.assert_true(ao_checked >= 3, "verified ARRAY_COLOR vertex AO opt-in on >= 3 surfaces for " + aid)
			vis.free()

	# Second instantiate of already-cached asset reuses PackedScene cache & supports custom target_size_m fit
	var custom_sz := Vector3(3.0, 2.5, 1.2)
	var vis_cached := lib.instantiate_visual("hydro_rack_4tier", custom_sz, "high")
	t.assert_eq(lib.get_loaded_scene_count(), expected_cache, "second instantiate reuses cached PackedScene without increasing cache count")
	t.assert_true(vis_cached != null, "cached instantiate succeeds")
	if vis_cached != null:
		var lod0_c := _find_lod_mesh(vis_cached, "LOD0_High")
		if lod0_c != null and lod0_c.mesh != null:
			var aabb_c := _transformed_aabb(vis_cached, lod0_c)
			t.assert_near(aabb_c.position.y, 0.0, 0.02, "custom-fit visual stays bottom flush at y=0")
			t.assert_near(aabb_c.size.x, custom_sz.x, 0.03, "custom-fit visual scales width to target_size_m.x")
			t.assert_near(aabb_c.size.y, custom_sz.y, 0.03, "custom-fit visual scales height to target_size_m.y")
			t.assert_near(aabb_c.size.z, custom_sz.z, 0.03, "custom-fit visual scales depth to target_size_m.z")
		vis_cached.free()

	# visual_asset_tier == "tier0" returns null cleanly
	t.assert_eq(lib.set_visual_asset_tier("tier0"), "tier0", "set_visual_asset_tier switches to tier0")
	t.assert_eq(lib.visual_asset_tier, "tier0", "visual_asset_tier property updated to tier0")
	t.assert_true(lib.instantiate_visual("bioprinting_bench", Vector3(2.4, 1.35, 1.1), "medium") == null, "tier0 mode returns null cleanly")
	t.assert_eq(lib.set_visual_asset_tier("tier1"), "tier1", "set_visual_asset_tier restores tier1")
	var vis_restored := lib.instantiate_visual("bioprinting_bench", Vector3(2.4, 1.35, 1.1), "medium")
	t.assert_true(vis_restored != null, "tier1 mode instantiates again after restore")
	if vis_restored != null:
		vis_restored.free()


func _test_asset_library_lod_tier_ranges(t: TestHarness) -> void:
	var lib := AssetLibrary.new()
	var vis := lib.instantiate_visual("bioprinting_bench", Vector3(2.4, 1.35, 1.1), "high")
	t.assert_true(vis != null, "instantiate bioprinting_bench for LOD tier test")
	if vis == null:
		return

	var lod0 := _find_lod_mesh(vis, "LOD0_High")
	var lod1 := _find_lod_mesh(vis, "LOD1_Medium")
	var lod2 := _find_lod_mesh(vis, "LOD2_Low")
	t.assert_true(lod0 != null and lod1 != null and lod2 != null, "LOD0/LOD1/LOD2 present")

	# High tier
	t.assert_eq(AssetLibrary.apply_lod_tier_to_subtree(vis, "high"), 3, "high tier updates 3 LOD meshes")
	_assert_lod_triplet(t, lod0, lod1, lod2, "high", "AssetLibrary(high)")

	# Medium tier
	t.assert_eq(AssetLibrary.apply_lod_tier_to_subtree(vis, "medium"), 3, "medium tier updates 3 LOD meshes")
	_assert_lod_triplet(t, lod0, lod1, lod2, "medium", "AssetLibrary(medium)")

	# Low tier
	t.assert_eq(AssetLibrary.apply_lod_tier_to_subtree(vis, "low"), 3, "low tier updates 3 LOD meshes")
	_assert_lod_triplet(t, lod0, lod1, lod2, "low", "AssetLibrary(low)")

	vis.free()


func _test_world_builder_tier1_campus_and_dynamic_buildables(t: TestHarness) -> void:
	var layout := CampusLayoutModel.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(layout)

	t.assert_true(wb.asset_library is AssetLibrary, "WorldBuilder exposes asset_library")
	t.assert_eq(wb.visual_asset_tier, "tier1", "WorldBuilder defaults to tier1 visual_asset_tier")
	t.assert_true(wb.tier1_visual_instance_count >= 12, "build_initial_campus attaches >= 12 Tier-1 visuals (got %d)" % wb.tier1_visual_instance_count)

	# Verify underground benches + surface props have attached Tier-1 visuals
	var ug_tier1 := _count_tier1_visual_roots(wb.get_underground_root())
	var surf_tier1 := _count_tier1_visual_roots(wb.get_surface_root())
	t.assert_true(ug_tier1 >= 6, "underground campus has >= 6 Tier-1 visuals (got %d)" % ug_tier1)
	t.assert_true(surf_tier1 >= 6, "surface parcel has >= 6 Tier-1 visuals (got %d)" % surf_tier1)

	for expected_bench in ["BioprintingBench", "RegenIncubatorBench", "ArtificialWombBench", "DiaperMachineBench", "KitchenGalley", "ClimbableUtilityShed", "AnimalPen_Shelter"]:
		var anchor := wb.find_child(expected_bench, true, false)
		t.assert_true(anchor != null, "campus anchor exists: " + expected_bench)
		if anchor != null:
			t.assert_true(_count_tier1_visual_roots(anchor) >= 1, "Tier-1 visual attached under " + expected_bench)

	# Grounding check: verify Tier-1 visuals sit flush at floor/bench heights (zero floating or sinking)
	var bp_vis := wb.find_child("BioprintingBench", true, false).get_node_or_null("Tier1Visual_bioprinting_bench") as Node3D
	var printer0_vis := wb.find_child("DronePrinter_R2_0", true, false).get_node_or_null("Tier1Visual_drone_printer_r2") as Node3D
	var shed_vis := wb.find_child("ClimbableUtilityShed", true, false).get_node_or_null("Tier1Visual_surface_shed_module") as Node3D
	var gym_vis := wb.get_zone_anchor("gym_rack").get_node_or_null("Tier1Visual_weightlifting_rack") as Node3D
	t.assert_true(bp_vis != null, "BioprintingBench Tier-1 visual exists")
	if bp_vis != null:
		t.assert_near(WorldBuilder.get_node_world_transform(bp_vis).origin.y, -8.0, 0.01, "BioprintingBench Tier-1 bottom flush with underground floor y=-8.0")
	t.assert_true(printer0_vis != null, "DronePrinter_R2_0 Tier-1 visual exists")
	if printer0_vis != null:
		t.assert_near(WorldBuilder.get_node_world_transform(printer0_vis).origin.y, -7.04, 0.01, "DronePrinter_R2_0 Tier-1 bottom flush on Drone_FabBench_West top y=-7.04")
	t.assert_true(shed_vis != null, "ClimbableUtilityShed Tier-1 visual exists")
	if shed_vis != null:
		t.assert_near(WorldBuilder.get_node_world_transform(shed_vis).origin.y, 0.0, 0.01, "ClimbableUtilityShed Tier-1 bottom flush with surface ground y=0.0")
	t.assert_true(gym_vis != null, "gym_rack weightlifting_rack Tier-1 visual exists")
	if gym_vis != null:
		t.assert_near(WorldBuilder.get_node_world_transform(gym_vis).origin.y, 0.06, 0.01, "weightlifting_rack Tier-1 bottom flush on Gym_RubberMat top y=0.06")

	# Status LEDs must remain visible in Tier-1 mode
	for led_name in ["Bioprint_StatusLed", "Womb_StatusLed", "Regen_StatusLed", "Diaper_StatusLed", "Kitchen_FridgeStatusLight"]:
		var led := wb.find_child(led_name, true, false) as Node3D
		t.assert_true(led != null and led.visible, "status LED stays visible in Tier-1 mode: " + led_name)

	# Tier-0 fallback blockout meshes hidden when Tier-1 is active
	var bp_base_mesh := wb.find_child("Bioprint_Base", true, false).get_node_or_null("Mesh") as MeshInstance3D
	var shed_body_mesh := wb.find_child("Shed_Body", true, false).get_node_or_null("Mesh") as MeshInstance3D
	var mm_grow := wb.find_child("MM_GrowRackFrames", true, false) as MultiMeshInstance3D
	var mm_solar := wb.find_child("MM_SurfaceSolarPanels", true, false) as MultiMeshInstance3D
	t.assert_true(bp_base_mesh != null and not bp_base_mesh.visible, "Tier-0 Bioprint_Base/Mesh hidden in Tier-1 mode")
	t.assert_true(shed_body_mesh != null and not shed_body_mesh.visible, "Tier-0 Shed_Body/Mesh hidden in Tier-1 mode")
	t.assert_true(mm_grow != null and not mm_grow.visible, "Tier-0 MM_GrowRackFrames hidden in Tier-1 mode")
	t.assert_true(mm_solar != null and not mm_solar.visible, "Tier-0 MM_SurfaceSolarPanels hidden in Tier-1 mode")

	# Dynamic buildables: hydro_rack_4tier and battery_cabinet_20kwh attach Tier-1 visuals while preserving colliders/nav_source/mantle_ledge
	var base_tier1_count := wb.tier1_visual_instance_count
	var place_hydro := layout.place_item("hydro_rack_4tier", "underground", Vector3(3.5, -8.0, -1.5), 0.0, Vector3.ONE, null)
	var place_batt := layout.place_item("battery_cabinet_20kwh", "underground", Vector3(3.5, -8.0, 2.5), 0.0, Vector3.ONE, null)
	t.assert_true(bool(place_hydro.get("ok", false)), "place hydro_rack_4tier succeeds")
	t.assert_true(bool(place_batt.get("ok", false)), "place battery_cabinet_20kwh succeeds")
	var hydro_id := str(place_hydro["instance_id"])
	var batt_id := str(place_batt["instance_id"])

	t.assert_eq(wb.sync_dynamic_buildables(layout), 2, "sync_dynamic_buildables spawns 2 dynamic buildables")
	t.assert_eq(wb.tier1_visual_instance_count, base_tier1_count + 2, "tier1_visual_instance_count increments by 2 for dynamic buildables")

	for pair in [[hydro_id, "hydro_rack_4tier"], [batt_id, "battery_cabinet_20kwh"]]:
		var iid := str(pair[0])
		var tid := str(pair[1])
		var body := wb.get_dynamic_buildable_node(iid) as StaticBody3D
		t.assert_true(body != null, "dynamic StaticBody3D exists for " + tid)
		if body != null:
			var cs := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
			t.assert_true(cs != null and cs.shape is BoxShape3D, "dynamic buildable preserves BoxShape3D CollisionShape3D: " + tid)
			t.assert_true(body.is_in_group("nav_source"), "dynamic buildable preserves nav_source group: " + tid)
			t.assert_true(body.is_in_group("mantle_ledge"), "dynamic buildable preserves mantle_ledge group: " + tid)
			t.assert_true(body.has_meta("ledge_top_y"), "dynamic buildable preserves ledge_top_y meta: " + tid)
			var t0_mesh := body.get_node_or_null("Mesh") as MeshInstance3D
			t.assert_true(t0_mesh != null and not t0_mesh.visible, "dynamic buildable hides Tier-0 Mesh when Tier-1 active: " + tid)
			var t1_vis := body.get_node_or_null("Tier1Visual_%s" % tid) as Node3D
			t.assert_true(t1_vis != null and bool(t1_vis.get_meta("tier1_visual_root", false)), "dynamic buildable attaches Tier1Visual_" + tid)

	# Resize dynamic battery cabinet and confirm visual stays single and synced
	layout.move_or_resize_item(batt_id, Vector3(4.0, -8.0, 2.5), deg_to_rad(90.0), Vector3(1.4, 1.1, 1.2))
	wb.sync_dynamic_buildables(layout)
	var batt_node := wb.get_dynamic_buildable_node(batt_id)
	t.assert_eq(_count_tier1_visual_roots(batt_node), 1, "resizing dynamic buildable does not duplicate Tier-1 visual")
	t.assert_eq(wb.tier1_visual_instance_count, base_tier1_count + 2, "tier1_visual_instance_count stays exact after resize")

	# Remove dynamic buildables and confirm count decrements back cleanly
	layout.remove_item(hydro_id)
	layout.remove_item(batt_id)
	t.assert_eq(wb.sync_dynamic_buildables(layout), 0, "dynamic buildables removed")
	t.assert_eq(wb.tier1_visual_instance_count, base_tier1_count, "tier1_visual_instance_count returns to baseline after removal")

	_free_node(wb)


func _test_quality_manager_lod_switching_and_external_dynamic_root(t: TestHarness) -> void:
	var layout := CampusLayoutModel.new()
	var external_dyn := Node3D.new()
	external_dyn.name = "ExternalDynamicItems"
	t.tree.root.add_child(external_dyn)

	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	wb.set_dynamic_buildables_root(external_dyn)
	t.tree.root.add_child(wb)
	wb.build_initial_campus(layout)

	var place_res := layout.place_item("battery_cabinet_20kwh", "underground", Vector3(3.5, -8.0, 2.0), 0.0, Vector3.ONE, null)
	t.assert_true(bool(place_res.get("ok", false)), "placed dynamic battery cabinet under external dynamic root")
	wb.sync_dynamic_buildables(layout)

	var qm := QualityManager.new()
	t.tree.root.add_child(qm)

	var bp_bench := wb.find_child("BioprintingBench", true, false)
	var dyn_batt := wb.get_dynamic_buildable_node(str(place_res["instance_id"]))
	t.assert_true(bp_bench != null and dyn_batt != null, "sample campus bench and external dynamic buildable exist")

	for tier in ["low", "medium", "high"]:
		qm.apply_tier(tier, wb)
		t.assert_eq(qm.current_tier, tier, "QualityManager current_tier == " + tier)
		t.assert_eq(wb.active_quality_tier, tier, "WorldBuilder active_quality_tier synced to " + tier)

		if bp_bench != null:
			_assert_lod_triplet(
				t,
				_find_lod_mesh(bp_bench, "LOD0_High"),
				_find_lod_mesh(bp_bench, "LOD1_Medium"),
				_find_lod_mesh(bp_bench, "LOD2_Low"),
				tier,
				"BioprintingBench(" + tier + ")"
			)
		if dyn_batt != null:
			_assert_lod_triplet(
				t,
				_find_lod_mesh(dyn_batt, "LOD0_High"),
				_find_lod_mesh(dyn_batt, "LOD1_Medium"),
				_find_lod_mesh(dyn_batt, "LOD2_Low"),
				tier,
				"ExternalDynamicBatt(" + tier + ")"
			)

	# Newly placed dynamic buildable inherits active QualityManager tier ("low")
	qm.apply_tier("low", wb)
	var place_new := layout.place_item("hydro_rack_4tier", "underground", Vector3(-3.5, -8.0, 2.0), 0.0, Vector3.ONE, null)
	wb.sync_dynamic_buildables(layout)
	var new_hydro := wb.get_dynamic_buildable_node(str(place_new["instance_id"]))
	t.assert_true(new_hydro != null, "newly placed hydro_rack_4tier spawned")
	if new_hydro != null:
		_assert_lod_triplet(
			t,
			_find_lod_mesh(new_hydro, "LOD0_High"),
			_find_lod_mesh(new_hydro, "LOD1_Medium"),
			_find_lod_mesh(new_hydro, "LOD2_Low"),
			"low",
			"NewlySpawnedHydro(low)"
		)

	_free_node(qm)
	_free_node(wb)
	_free_node(external_dyn)


func _test_tier1_tier0_toggle_zero_node_leaks(t: TestHarness) -> void:
	var layout := CampusLayoutModel.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(layout)

	var p1 := layout.place_item("hydro_rack_4tier", "underground", Vector3(3.5, -8.0, -1.5), 0.0, Vector3.ONE, null)
	var p2 := layout.place_item("battery_cabinet_20kwh", "underground", Vector3(3.5, -8.0, 2.5), 0.0, Vector3.ONE, null)
	wb.sync_dynamic_buildables(layout)

	var initial_tier1_count := wb.tier1_visual_instance_count
	var initial_total_nodes := _count_all_nodes(wb)
	var initial_tier1_roots := _count_tier1_visual_roots(wb)
	t.assert_eq(initial_tier1_roots, initial_tier1_count, "initial Tier-1 root node count matches tier1_visual_instance_count")
	t.assert_true(initial_tier1_count >= 14, "campus + 2 dynamic buildables have >= 14 Tier-1 visuals")

	# Repeated tier1 -> tier0 -> tier1 toggle cycles must never leak or duplicate nodes
	for cycle in range(3):
		var c0 := wb.set_visual_asset_tier("tier0", layout)
		t.assert_eq(c0, 0, "cycle %d: set_visual_asset_tier('tier0') returns 0" % cycle)
		t.assert_eq(wb.visual_asset_tier, "tier0", "cycle %d: visual_asset_tier == tier0" % cycle)
		t.assert_eq(wb.tier1_visual_instance_count, 0, "cycle %d: tier1_visual_instance_count == 0" % cycle)
		t.assert_eq(_count_tier1_visual_roots(wb), 0, "cycle %d: zero Tier-1 visual nodes remain in tier0 mode" % cycle)

		var bp_mesh := wb.find_child("Bioprint_Base", true, false).get_node_or_null("Mesh") as MeshInstance3D
		var mm_grow := wb.find_child("MM_GrowRackFrames", true, false) as MultiMeshInstance3D
		var dyn_hydro_mesh := wb.get_dynamic_buildable_node(str(p1["instance_id"])).get_node_or_null("Mesh") as MeshInstance3D
		t.assert_true(bp_mesh != null and bp_mesh.visible, "cycle %d: Tier-0 Bioprint_Base/Mesh restored" % cycle)
		t.assert_true(mm_grow != null and mm_grow.visible, "cycle %d: Tier-0 MM_GrowRackFrames restored" % cycle)
		t.assert_true(dyn_hydro_mesh != null and dyn_hydro_mesh.visible, "cycle %d: Tier-0 dynamic buildable Mesh restored" % cycle)

		var c1 := wb.set_visual_asset_tier("tier1", layout)
		t.assert_eq(c1, initial_tier1_count, "cycle %d: set_visual_asset_tier('tier1') restores exact Tier-1 count" % cycle)
		t.assert_eq(wb.tier1_visual_instance_count, initial_tier1_count, "cycle %d: tier1_visual_instance_count exact" % cycle)
		t.assert_eq(_count_tier1_visual_roots(wb), initial_tier1_count, "cycle %d: Tier-1 visual node count exact" % cycle)
		t.assert_eq(_count_all_nodes(wb), initial_total_nodes, "cycle %d: zero leaked nodes after tier0 <-> tier1 toggle" % cycle)

	# Idempotent double-call on tier1 does not duplicate nodes
	wb.set_visual_asset_tier("tier1", layout)
	t.assert_eq(_count_tier1_visual_roots(wb), initial_tier1_count, "idempotent tier1 call creates zero duplicate visuals")
	t.assert_eq(_count_all_nodes(wb), initial_total_nodes, "idempotent tier1 call preserves exact total node count")

	var dyn_batt := wb.get_dynamic_buildable_node(str(p2["instance_id"]))
	t.assert_true(dyn_batt != null and dyn_batt.get_node_or_null("CollisionShape3D") != null, "dynamic buildable collider preserved after toggles")

	_free_node(wb)


func _assert_lod_triplet(
	t: TestHarness,
	lod0: MeshInstance3D,
	lod1: MeshInstance3D,
	lod2: MeshInstance3D,
	tier: String,
	ctx: String
) -> void:
	t.assert_true(lod0 != null and lod1 != null and lod2 != null, ctx + ": all 3 LOD meshes exist")
	if lod0 == null or lod1 == null or lod2 == null:
		return

	t.assert_eq(lod0.visibility_range_fade_mode, GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED, ctx + ": LOD0 fade disabled")
	t.assert_eq(lod1.visibility_range_fade_mode, GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED, ctx + ": LOD1 fade disabled")
	t.assert_eq(lod2.visibility_range_fade_mode, GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED, ctx + ": LOD2 fade disabled")

	if tier == "high":
		t.assert_true(lod0.visible, ctx + ": high shows LOD0_High")
		t.assert_near(lod0.visibility_range_begin, 0.0, 1e-4, ctx + ": LOD0 begin == 0.0")
		t.assert_near(lod0.visibility_range_end, 14.0, 1e-4, ctx + ": LOD0 end == 14.0")
		t.assert_true(lod1.visible, ctx + ": high shows LOD1_Medium")
		t.assert_near(lod1.visibility_range_begin, 14.0, 1e-4, ctx + ": LOD1 begin == 14.0")
		t.assert_near(lod1.visibility_range_end, 28.0, 1e-4, ctx + ": LOD1 end == 28.0")
		t.assert_true(lod2.visible, ctx + ": high shows LOD2_Low")
		t.assert_near(lod2.visibility_range_begin, 28.0, 1e-4, ctx + ": LOD2 begin == 28.0")
		t.assert_near(lod2.visibility_range_end, 120.0, 1e-4, ctx + ": LOD2 end == 120.0")
	elif tier == "medium":
		t.assert_false(lod0.visible, ctx + ": medium hides LOD0_High")
		t.assert_true(lod1.visible, ctx + ": medium shows LOD1_Medium")
		t.assert_near(lod1.visibility_range_begin, 0.0, 1e-4, ctx + ": LOD1 begin == 0.0")
		t.assert_near(lod1.visibility_range_end, 22.0, 1e-4, ctx + ": LOD1 end == 22.0")
		t.assert_true(lod2.visible, ctx + ": medium shows LOD2_Low")
		t.assert_near(lod2.visibility_range_begin, 22.0, 1e-4, ctx + ": LOD2 begin == 22.0")
		t.assert_near(lod2.visibility_range_end, 100.0, 1e-4, ctx + ": LOD2 end == 100.0")
	else:
		t.assert_false(lod0.visible, ctx + ": low hides LOD0_High")
		t.assert_false(lod1.visible, ctx + ": low hides LOD1_Medium")
		t.assert_true(lod2.visible, ctx + ": low shows LOD2_Low")
		t.assert_near(lod2.visibility_range_begin, 0.0, 1e-4, ctx + ": LOD2 begin == 0.0")
		t.assert_near(lod2.visibility_range_end, 85.0, 1e-4, ctx + ": LOD2 end == 85.0")


func _assert_vertex_ao_surface_opt_in(t: TestHarness, root: Node, ctx: String) -> int:
	var checked := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				for s_idx in range(mi.mesh.get_surface_count()):
					var arrays := mi.mesh.surface_get_arrays(s_idx)
					var has_color := false
					if arrays.size() > Mesh.ARRAY_COLOR and arrays[Mesh.ARRAY_COLOR] != null:
						var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
						has_color = cols.size() > 0
					var mat := mi.get_active_material(s_idx)
					if has_color:
						t.assert_true(
							mat is StandardMaterial3D and (mat as StandardMaterial3D).vertex_color_use_as_albedo,
							"%s %s surface %d has ARRAY_COLOR -> vertex_color_use_as_albedo must be true" % [ctx, mi.name, s_idx]
						)
						checked += 1
					elif mat is StandardMaterial3D:
						t.assert_false(
							(mat as StandardMaterial3D).vertex_color_use_as_albedo,
							"%s %s surface %d lacks ARRAY_COLOR -> vertex_color_use_as_albedo must be false" % [ctx, mi.name, s_idx]
						)
		for ch in cur.get_children():
			stack.append(ch)
	return checked


func _find_lod_mesh(root: Node, lod_name: String) -> MeshInstance3D:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D and cur.name == lod_name:
			return cur as MeshInstance3D
		for ch in cur.get_children():
			stack.append(ch)
	return null


func _count_physics_nodes(root: Node) -> int:
	var count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is CollisionShape3D or cur is CollisionPolygon3D or cur is PhysicsBody3D or cur is Area3D:
			count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return count


func _count_tier1_visual_roots(root: Node) -> int:
	if root == null:
		return 0
	var count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if bool(cur.get_meta("tier1_visual_root", false)):
			count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return count


func _count_all_nodes(root: Node) -> int:
	if root == null:
		return 0
	var count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return count


func _transformed_aabb(root_3d: Node3D, mi: MeshInstance3D) -> AABB:
	var xf := Transform3D.IDENTITY
	var cur: Node = mi
	while cur != null and cur != root_3d:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	var local_aabb := mi.mesh.get_aabb()
	var corners: Array[Vector3] = []
	for ix in [0.0, 1.0]:
		for iy in [0.0, 1.0]:
			for iz in [0.0, 1.0]:
				var c := local_aabb.position + Vector3(local_aabb.size.x * ix, local_aabb.size.y * iy, local_aabb.size.z * iz)
				corners.append(xf * c)
	var min_p := corners[0]
	var max_p := corners[0]
	for p in corners:
		min_p = min_p.min(p)
		max_p = max_p.max(p)
	return AABB(min_p, max_p - min_p)


func _free_node(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()
