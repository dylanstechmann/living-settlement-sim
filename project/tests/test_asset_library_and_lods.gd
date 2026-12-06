extends RefCounted


func run(t: TestHarness) -> void:
	_test_asset_library_manifest_caching_and_fallback(t)
	_test_asset_library_lod_tier_ranges(t)
	_test_world_builder_tier1_campus_and_dynamic_buildables(t)
	_test_quality_manager_lod_switching_and_external_dynamic_root(t)
	_test_tier1_tier0_toggle_zero_node_leaks(t)
	_test_fix_round_1_consequence_vfx_and_polish_regressions(t)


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
		"partition_wall_4m",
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
				t.assert_near(aabb.size.y, target_sz.y, 0.02, "AABB height matches target_size_m.y for " + aid)
				if bool(vis.get_meta("tier1_uniform_fit", false)):
					# AI-ingested sculpted assets preserve natural aspect ratio via uniform height scaling
					t.assert_gt(aabb.size.x, 0.02, "AI-ingested AABB width > 0.02 for " + aid)
					t.assert_gt(aabb.size.z, 0.02, "AI-ingested AABB depth > 0.02 for " + aid)
					t.assert_true(
						aabb.size.x <= target_sz.x * 2.20 + 0.03,
						"AI-ingested AABB width (%.3f) within uniform footprint cap for %s" % [aabb.size.x, aid]
					)
					t.assert_true(
						aabb.size.z <= target_sz.z * 2.20 + 0.03,
						"AI-ingested AABB depth (%.3f) within uniform footprint cap for %s" % [aabb.size.z, aid]
					)
				else:
					t.assert_near(aabb.size.x, target_sz.x, 0.02, "AABB width matches target_size_m.x for " + aid)
					t.assert_near(aabb.size.z, target_sz.z, 0.02, "AABB depth matches target_size_m.z for " + aid)

			# Vertex AO opt-in check across every surface of every MeshInstance3D
			var ao_checked := _assert_vertex_ao_surface_opt_in(t, vis, aid)
			t.assert_true(ao_checked >= 3, "verified ARRAY_COLOR vertex AO opt-in on >= 3 surfaces for " + aid)
			vis.free()

	# Second instantiate of already-cached assets reuses PackedScene cache & tests both uniform + non-uniform custom fit
	var custom_sz := Vector3(3.0, 2.5, 1.2)
	var vis_cached := lib.instantiate_visual("hydro_rack_4tier", custom_sz, "high")
	t.assert_eq(lib.get_loaded_scene_count(), expected_cache, "second instantiate reuses cached PackedScene without increasing cache count")
	t.assert_true(vis_cached != null, "cached instantiate succeeds")
	if vis_cached != null:
		var lod0_c := _find_lod_mesh(vis_cached, "LOD0_High")
		if lod0_c != null and lod0_c.mesh != null:
			var aabb_c := _transformed_aabb(vis_cached, lod0_c)
			t.assert_near(aabb_c.position.y, 0.0, 0.02, "custom-fit visual stays bottom flush at y=0")
			t.assert_near(aabb_c.size.y, custom_sz.y, 0.03, "custom-fit visual scales height to target_size_m.y")
			if bool(vis_cached.get_meta("tier1_uniform_fit", false)):
				t.assert_gt(aabb_c.size.x, 0.02, "custom-fit uniform AI visual keeps positive width")
				t.assert_gt(aabb_c.size.z, 0.02, "custom-fit uniform AI visual keeps positive depth")
			else:
				t.assert_near(aabb_c.size.x, custom_sz.x, 0.03, "custom-fit visual scales width to target_size_m.x")
				t.assert_near(aabb_c.size.z, custom_sz.z, 0.03, "custom-fit visual scales depth to target_size_m.z")
		vis_cached.free()

	var custom_solar := Vector3(5.4, 1.5, 2.5)
	var vis_solar := lib.instantiate_visual("solar_panel_row_5kw", custom_solar, "high")
	t.assert_eq(lib.get_loaded_scene_count(), expected_cache, "cached solar_panel_row_5kw reuses PackedScene")
	if vis_solar != null:
		var lod0_s := _find_lod_mesh(vis_solar, "LOD0_High")
		if lod0_s != null and lod0_s.mesh != null:
			var aabb_s := _transformed_aabb(vis_solar, lod0_s)
			t.assert_near(aabb_s.position.y, 0.0, 0.02, "cached solar_panel_row_5kw stays bottom flush at y=0")
			t.assert_near(aabb_s.size.y, custom_solar.y, 0.03, "cached solar_panel_row_5kw scales height to target_size_m.y")
			t.assert_true(bool(vis_solar.get_meta("tier1_uniform_fit", false)), "Wave-3 solar_panel_row_5kw uses uniform AI-ingested fit")
		vis_solar.free()

	var custom_wall := Vector3(4.5, 3.1, 0.25)
	var vis_wall := lib.instantiate_visual("partition_wall_4m", custom_wall, "high")
	t.assert_eq(lib.get_loaded_scene_count(), expected_cache, "cached partition_wall_4m reuses PackedScene")
	if vis_wall != null:
		var lod0_w := _find_lod_mesh(vis_wall, "LOD0_High")
		if lod0_w != null and lod0_w.mesh != null:
			var aabb_w := _transformed_aabb(vis_wall, lod0_w)
			t.assert_near(aabb_w.position.y, 0.0, 0.02, "non-uniform custom-fit visual stays bottom flush at y=0")
			t.assert_near(aabb_w.size.x, custom_wall.x, 0.03, "non-uniform custom-fit visual scales width to target_size_m.x")
			t.assert_near(aabb_w.size.y, custom_wall.y, 0.03, "non-uniform custom-fit visual scales height to target_size_m.y")
			t.assert_near(aabb_w.size.z, custom_wall.z, 0.03, "non-uniform custom-fit visual scales depth to target_size_m.z")
		vis_wall.free()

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


func _test_fix_round_1_consequence_vfx_and_polish_regressions(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.clock.sim_hours = 12.0

	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var vfx := ConsequenceVfx.new()
	t.tree.root.add_child(vfx)
	vfx.setup(sim, wb)

	# 1) Live ConsequenceVfx material binding on campus hydro_rack_4tier & grow_led_bar (all 3 LODs)
	var grow_root := wb.get_grow_room_root()
	t.assert_true(grow_root != null, "grow_room root exists")
	var campus_hydro_vis: Node3D = null
	var campus_led_visuals: Array[Node3D] = []
	for ch in grow_root.get_children():
		if ch is Node3D and bool(ch.get_meta("tier1_visual_root", false)):
			var aid := str(ch.get_meta("tier1_asset_id", ""))
			if aid == "hydro_rack_4tier" and campus_hydro_vis == null:
				campus_hydro_vis = ch as Node3D
			elif aid == "grow_led_bar":
				campus_led_visuals.append(ch as Node3D)

	t.assert_true(campus_hydro_vis != null, "campus Tier-1 hydro_rack_4tier visual attached in grow_room")
	t.assert_eq(campus_led_visuals.size(), 2, "2 overhead Tier-1 grow_led_bar visuals attached in grow_room")

	# Overhead grow_led_bar fixtures seated flush against Ceil_GrowRoom (4.05 + 0.15 = 4.20 m)
	for led_vis in campus_led_visuals:
		t.assert_near(led_vis.position.y, 4.05, 0.005, "overhead grow_led_bar bottom at local y=4.05 (flush with 4.20 m ceiling)")

	# ClimbableUtilityShed Tier-1 visual rotated PI so framed doorway faces north (-Z), clear of south ladder (+Z)
	var shed_vis := wb.find_child("ClimbableUtilityShed", true, false).get_node_or_null("Tier1Visual_surface_shed_module") as Node3D
	t.assert_true(shed_vis != null, "ClimbableUtilityShed Tier-1 visual exists")
	if shed_vis != null:
		t.assert_near(absf(shed_vis.rotation.y), PI, 0.01, "ClimbableUtilityShed Tier-1 doorway faces north (rot_y == PI) clear of south ladder")

	# Dynamic hydro_rack_4tier and grow_led_bar buildables also bind ConsequenceVfx materials
	var p_hydro := sim.layout.place_item("hydro_rack_4tier", "underground", Vector3(3.5, -8.0, -1.5), 0.0, Vector3.ONE, null)
	var p_led := sim.layout.place_item("grow_led_bar", "underground", Vector3(3.5, -5.0, 1.5), 0.0, Vector3.ONE, null)
	t.assert_true(bool(p_hydro.get("ok", false)), "dynamic hydro_rack_4tier placed")
	t.assert_true(bool(p_led.get("ok", false)), "dynamic grow_led_bar placed")
	wb.sync_dynamic_buildables(sim.layout)

	var dyn_hydro_vis := wb.get_dynamic_buildable_node(str(p_hydro["instance_id"])).get_node_or_null("Tier1Visual_hydro_rack_4tier") as Node3D
	var dyn_led_vis := wb.get_dynamic_buildable_node(str(p_led["instance_id"])).get_node_or_null("Tier1Visual_grow_led_bar") as Node3D
	t.assert_true(dyn_hydro_vis != null, "dynamic hydro_rack_4tier Tier-1 visual attached")
	t.assert_true(dyn_led_vis != null, "dynamic grow_led_bar Tier-1 visual attached")

	# Verify material identity & live ConsequenceVfx mutation reflection across ALL LODs
	var hydro_checks := [
		["campus_hydro", campus_hydro_vis],
		["dynamic_hydro", dyn_hydro_vis],
	]
	for pair in hydro_checks:
		var lbl := str(pair[0])
		var root_vis := pair[1] as Node3D
		if root_vis == null:
			continue
		for lod_name in ["LOD0_High", "LOD1_Medium", "LOD2_Low"]:
			var mi := _find_lod_mesh(root_vis, lod_name)
			t.assert_true(mi != null, "%s has %s" % [lbl, lod_name])
			if mi == null or mi.mesh == null:
				continue
			var foliage_bound := 0
			var led_bound := 0
			for s_idx in range(mi.mesh.get_surface_count()):
				var base_mat := mi.mesh.surface_get_material(s_idx)
				var mname := str(base_mat.resource_name) if base_mat != null else ""
				if mname == "PBR_foliage_green" or mname == "PBR_foliage_dark":
					t.assert_true(mi.get_active_material(s_idx) == wb.plant_canopy_material, "%s %s surface %d (%s) uses plant_canopy_material" % [lbl, lod_name, s_idx, mname])
					foliage_bound += 1
				elif mname == "PBR_led_grow_emissive":
					t.assert_true(mi.get_active_material(s_idx) == wb.grow_led_material, "%s %s surface %d (%s) uses grow_led_material" % [lbl, lod_name, s_idx, mname])
					led_bound += 1
			t.assert_true(foliage_bound >= 1, "%s %s binds >= 1 foliage surface to plant_canopy_material" % [lbl, lod_name])
			t.assert_true(led_bound >= 1, "%s %s binds >= 1 LED surface to grow_led_material" % [lbl, lod_name])

	var led_checks := [
		["campus_led", campus_led_visuals[0] if not campus_led_visuals.is_empty() else null],
		["dynamic_led", dyn_led_vis],
	]
	for pair in led_checks:
		var lbl := str(pair[0])
		var root_vis := pair[1] as Node3D
		if root_vis == null:
			continue
		for lod_name in ["LOD0_High", "LOD1_Medium", "LOD2_Low"]:
			var mi := _find_lod_mesh(root_vis, lod_name)
			t.assert_true(mi != null, "%s has %s" % [lbl, lod_name])
			if mi == null or mi.mesh == null:
				continue
			var led_bound := 0
			for s_idx in range(mi.mesh.get_surface_count()):
				var base_mat := mi.mesh.surface_get_material(s_idx)
				var mname := str(base_mat.resource_name) if base_mat != null else ""
				if mname == "PBR_led_grow_emissive":
					t.assert_true(mi.get_active_material(s_idx) == wb.grow_led_material, "%s %s surface %d uses grow_led_material" % [lbl, lod_name, s_idx])
					led_bound += 1
			t.assert_true(led_bound >= 1, "%s %s binds >= 1 LED surface to grow_led_material" % [lbl, lod_name])

	# Drive real ConsequenceVfx crop-burn + breaker blackout and verify visible Tier-1 surfaces reflect changes live!
	sim.hydro.visual_tint_state = "burned"
	sim.power_water.breaker_tripped = true
	vfx.update_from_sim(0.016)
	var sample_hydro_lod1 := _find_lod_mesh(campus_hydro_vis, "LOD1_Medium")
	var sample_led_lod1 := _find_lod_mesh(campus_led_visuals[0], "LOD1_Medium")
	t.assert_true(sample_hydro_lod1 != null and sample_led_lod1 != null, "visible medium-tier LOD1 meshes exist for live VFX check")
	if sample_hydro_lod1 != null:
		var saw_burned := false
		var saw_dimmed := false
		for s_idx in range(sample_hydro_lod1.mesh.get_surface_count()):
			var act_mat := sample_hydro_lod1.get_active_material(s_idx) as StandardMaterial3D
			if act_mat == wb.plant_canopy_material:
				t.assert_true(act_mat.vertex_color_use_as_albedo, "live Tier-1 foliage keeps vertex_color_use_as_albedo=true")
				t.assert_gt(act_mat.albedo_color.r, act_mat.albedo_color.g, "Tier-1 hydro foliage visibly tints scorched brown-orange on burned state")
				saw_burned = true
			elif act_mat == wb.grow_led_material:
				t.assert_true(act_mat.vertex_color_use_as_albedo, "live Tier-1 grow LED keeps vertex_color_use_as_albedo=true")
				t.assert_near(act_mat.emission_energy_multiplier, 0.0, 0.01, "Tier-1 hydro LED visibly dims to 0.0 on blackout")
				saw_dimmed = true
		t.assert_true(saw_burned and saw_dimmed, "both live burned foliage and dimmed LED surfaces verified on Tier-1 hydro rack")

	sim.power_water.reset_breaker(sim.hazards)
	sim.hydro.ppfd_umol = 950.0
	vfx.update_from_sim(0.016)
	if sample_led_lod1 != null:
		var saw_bright := false
		for s_idx in range(sample_led_lod1.mesh.get_surface_count()):
			var act_mat := sample_led_lod1.get_active_material(s_idx) as StandardMaterial3D
			if act_mat == wb.grow_led_material:
				t.assert_gt(act_mat.emission_energy_multiplier, 3.0, "Tier-1 overhead grow_led_bar visibly brightens at high PPFD")
				saw_bright = true
		t.assert_true(saw_bright, "live brightened LED surface verified on Tier-1 grow_led_bar")

	# Live VFX material binding survives tier0 <-> tier1 toggle cleanly
	wb.set_visual_asset_tier("tier0", sim.layout)
	wb.set_visual_asset_tier("tier1", sim.layout)
	var restored_hydro := wb.get_dynamic_buildable_node(str(p_hydro["instance_id"])).get_node_or_null("Tier1Visual_hydro_rack_4tier") as Node3D
	t.assert_true(restored_hydro != null, "dynamic hydro rack Tier-1 restored after toggle")
	if restored_hydro != null:
		var r_lod1 := _find_lod_mesh(restored_hydro, "LOD1_Medium")
		var bound_after_toggle := false
		if r_lod1 != null and r_lod1.mesh != null:
			for s_idx in range(r_lod1.mesh.get_surface_count()):
				if r_lod1.get_active_material(s_idx) == wb.plant_canopy_material:
					bound_after_toggle = true
		t.assert_true(bound_after_toggle, "ConsequenceVfx plant_canopy_material remains bound after tier0 -> tier1 toggle")

	# 2) Defensive: sync_dynamic_buildables recreates body & Tier-1 visual cleanly if type_id changes under same instance_id
	var reused_id := str(p_hydro["instance_id"])
	var swapped_item: Dictionary = (sim.layout.items[reused_id] as Dictionary).duplicate(true)
	swapped_item["type_id"] = "battery_cabinet_20kwh"
	swapped_item["size_m"] = Vector3(1.0, 2.0, 0.8)
	sim.layout.items[reused_id] = swapped_item
	wb.sync_dynamic_buildables(sim.layout)
	var swapped_body := wb.get_dynamic_buildable_node(reused_id)
	t.assert_true(swapped_body != null, "swapped dynamic buildable body exists")
	if swapped_body != null:
		t.assert_eq(str(swapped_body.get_meta("type_id", "")), "battery_cabinet_20kwh", "recreated body tracks new type_id")
		t.assert_true(swapped_body.get_node_or_null("Tier1Visual_battery_cabinet_20kwh") != null, "recreated body attaches new Tier1Visual_battery_cabinet_20kwh")
		t.assert_true(swapped_body.get_node_or_null("Tier1Visual_hydro_rack_4tier") == null, "old Tier1Visual_hydro_rack_4tier removed on type swap")

	# 3) Defensive: direct unnormalized visual_asset_tier write on AssetLibrary is normalized safely
	var lib := AssetLibrary.new()
	lib.visual_asset_tier = "  TIER0  "
	t.assert_true(lib.instantiate_visual("bioprinting_bench", Vector3(2.4, 1.35, 1.1), "medium") == null, "direct unnormalized '  TIER0  ' cleanly falls back to null")

	_free_node(vfx)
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
