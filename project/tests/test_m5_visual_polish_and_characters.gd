extends RefCounted


func run(t: TestHarness) -> void:
	_test_asset_library_pbr_texture_sets_and_material_apply_clear(t)
	_test_world_builder_pbr_surfaces_biomes_and_hero_glbs(t)
	_test_player_controller_sculpted_avatar_and_toggle(t)
	_test_robot_visual_3d_sculpted_atlas_pocketpal_and_slots(t)
	_test_activity_entities_3d_sculpted_animals_and_toggle(t)
	_test_main_scene_full_tier_toggle_lod_propagation_and_zero_leaks(t)


func _test_asset_library_pbr_texture_sets_and_material_apply_clear(t: TestHarness) -> void:
	var lib := AssetLibrary.new()
	var set_ids := lib.get_pbr_texture_set_ids()
	t.assert_eq(set_ids.size(), 7, "AssetLibrary exposes all 7 PBR texture set IDs")
	for req_id in [
		"lab_concrete_floor",
		"lab_wall_panel",
		"atrium_ceiling_acoustic",
		"florida_grass_soil",
		"lunar_regolith",
		"mars_regolith",
		"orbital_hull_deck",
	]:
		t.assert_contains(set_ids, req_id, "PBR texture manifest includes " + req_id)
		var spec := lib.get_pbr_texture_set_spec(req_id)
		t.assert_true(not spec.is_empty(), "get_pbr_texture_set_spec populated for " + req_id)
		var loaded := lib.load_pbr_texture_set(req_id)
		t.assert_true(not loaded.is_empty(), "load_pbr_texture_set loads " + req_id)
		var alb: Variant = loaded.get("albedo", null)
		var nrm: Variant = loaded.get("normal", null)
		var rgh: Variant = loaded.get("roughness", null)
		t.assert_true(alb is Texture2D and (alb as Texture2D).get_width() == 1024, req_id + " albedo is 1024px Texture2D")
		t.assert_true(nrm is Texture2D and (nrm as Texture2D).get_width() == 1024, req_id + " normal is 1024px Texture2D")
		t.assert_true(rgh is Texture2D and (rgh as Texture2D).get_width() == 1024, req_id + " roughness is 1024px Texture2D")

	t.assert_eq(lib.get_loaded_texture_set_count(), 7, "all 7 texture sets cached in AssetLibrary")
	var cached_again := lib.load_pbr_texture_set("lab_concrete_floor")
	t.assert_eq(lib.get_loaded_texture_set_count(), 7, "re-loading cached set does not grow cache")
	t.assert_true(cached_again.get("albedo", null) is Texture2D, "re-loaded cached albedo valid")

	# Unknown texture set fails safely
	t.assert_true(lib.load_pbr_texture_set("unknown_pbr_set_xyz").is_empty(), "unknown PBR set returns empty dict")

	# Apply & clear on StandardMaterial3D
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color.html("#7c8791")
	t.assert_eq(lib.pbr_texture_sets_applied, 0, "pbr_texture_sets_applied starts at 0")

	var ok_apply := lib.apply_pbr_textures_to_material(mat, "lab_wall_panel", true, Color.WHITE)
	t.assert_true(ok_apply, "apply_pbr_textures_to_material succeeds for lab_wall_panel")
	t.assert_eq(lib.pbr_texture_sets_applied, 1, "pbr_texture_sets_applied increments to 1")
	t.assert_true(mat.albedo_texture is Texture2D, "albedo_texture assigned")
	t.assert_true(mat.normal_enabled and mat.normal_texture is Texture2D, "normal_enabled and normal_texture assigned")
	t.assert_near(mat.normal_scale, 0.60, 0.01, "normal_scale matches manifest (0.60)")
	t.assert_true(mat.roughness_texture is Texture2D, "roughness_texture assigned")
	t.assert_near(mat.roughness, 1.0, 0.001, "roughness == 1.0 so roughness_texture drives exact per-pixel roughness")
	t.assert_near(mat.metallic, 0.28, 0.01, "metallic matches manifest metallic_base (0.28)")
	t.assert_true(mat.uv1_triplanar and mat.uv1_world_triplanar, "world-space triplanar enabled")
	t.assert_near(mat.uv1_scale.x, 0.25, 0.001, "uv1_scale matches manifest uv1_triplanar_scale (0.25)")
	t.assert_eq(mat.texture_filter, BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC, "anisotropic mipmapped texture filter set")
	t.assert_eq(mat.albedo_color, Color.WHITE, "albedo_color preserves requested tint")

	# Re-applying same material stays idempotent
	lib.apply_pbr_textures_to_material(mat, "lab_concrete_floor", true, Color.WHITE)
	t.assert_eq(lib.pbr_texture_sets_applied, 1, "re-applying PBR set on same material stays idempotent")

	# Disabling (Tier-0 blockout) clears all texture channels cleanly
	var ok_clear := lib.apply_pbr_textures_to_material(mat, "lab_concrete_floor", false, Color.html("#7c8791"))
	t.assert_true(ok_clear, "apply_pbr_textures_to_material(enabled=false) succeeds")
	t.assert_eq(lib.pbr_texture_sets_applied, 0, "pbr_texture_sets_applied decrements back to 0")
	t.assert_true(mat.albedo_texture == null, "Tier-0 clears albedo_texture")
	t.assert_false(mat.normal_enabled, "Tier-0 disables normal_enabled")
	t.assert_true(mat.normal_texture == null, "Tier-0 clears normal_texture")
	t.assert_true(mat.roughness_texture == null, "Tier-0 clears roughness_texture")
	t.assert_false(mat.uv1_triplanar, "Tier-0 disables uv1_triplanar")


func _test_world_builder_pbr_surfaces_biomes_and_hero_glbs(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.clock.sim_hours = 12.0

	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	# 1) Underground floor, wall, ceiling PBR materials active in tier1
	var ug_floor := wb.get_ug_floor_material()
	var ug_wall := wb.get_ug_wall_material()
	var ug_ceil := wb.get_ug_ceiling_material()
	var surf_gnd := wb.get_surface_ground_material()
	t.assert_true(ug_floor != null and ug_wall != null and ug_ceil != null and surf_gnd != null, "WorldBuilder exposes all 4 dedicated PBR surface materials")

	for pair in [
		["ug_floor", ug_floor, "lab_concrete_floor"],
		["ug_wall", ug_wall, "lab_wall_panel"],
		["ug_ceil", ug_ceil, "atrium_ceiling_acoustic"],
		["surf_gnd", surf_gnd, "florida_grass_soil"],
	]:
		var label := str(pair[0])
		var m := pair[1] as StandardMaterial3D
		var expected_tex := str(pair[2])
		if m != null:
			t.assert_true(m.albedo_texture != null, label + " has 1024px albedo_texture in tier1")
			t.assert_true(m.normal_enabled and m.normal_texture != null, label + " has normal_texture in tier1")
			t.assert_true(m.roughness_texture != null, label + " has roughness_texture in tier1")
			t.assert_eq(m.albedo_color, Color.WHITE, label + " keeps albedo_color == Color.WHITE in tier1")
			t.assert_near(m.roughness, 1.0, 0.001, label + " keeps roughness == 1.0 so roughness_texture drives roughness")
			t.assert_false(m.detail_enabled, label + " keeps detail_enabled == false so normal map & vertex AO are intact")
			t.assert_true(m.detail_albedo == null and m.detail_normal == null, label + " keeps detail_albedo & detail_normal null")
			t.assert_true(m.uv1_triplanar and m.uv1_world_triplanar, label + " enables world-space uv1_triplanar in tier1")
			t.assert_true(m.vertex_color_use_as_albedo, label + " keeps vertex_color_use_as_albedo=true for AO ArrayMesh")
			if m.albedo_texture != null:
				t.assert_contains(m.albedo_texture.resource_path, expected_tex, label + " uses expected PBR set " + expected_tex)

	t.assert_eq(wb.get_pbr_texture_sets_applied(), 4, "WorldBuilder reports 4 active PBR surface materials in tier1")

	# Verify underground room meshes actually bind the shared PBR materials
	var atrium_floor := wb.find_child("Floor_Atrium", true, false).get_node_or_null("Mesh") as MeshInstance3D
	var atrium_wall := wb.find_child("Wall_Atrium_N_Left", true, false).get_node_or_null("Mesh") as MeshInstance3D
	var atrium_ceil := wb.find_child("Ceil_Atrium_North", true, false).get_node_or_null("Mesh") as MeshInstance3D
	t.assert_true(atrium_floor != null and atrium_floor.get_active_material(0) == ug_floor, "Floor_Atrium uses _ug_floor_material")
	t.assert_true(atrium_wall != null and atrium_wall.get_active_material(0) == ug_wall, "Wall_Atrium_N_Left uses _ug_wall_material")
	t.assert_true(atrium_ceil != null and atrium_ceil.get_active_material(0) == ug_ceil, "Ceil_Atrium_North uses _ug_ceiling_material")

	# 2) All 4 biomes swap surface ground PBR texture sets cleanly
	var biome_tex_pairs := {
		"earth_underground_fl": "florida_grass_soil",
		"lunar_south_pole": "lunar_regolith",
		"martian_lava_tube": "mars_regolith",
		"orbital_spin_ring": "orbital_hull_deck",
	}
	for bid in biome_tex_pairs.keys():
		var expected_set := str(biome_tex_pairs[bid])
		wb.apply_biome_visuals(bid, sim.get_catalog())
		t.assert_true(surf_gnd.albedo_texture != null and surf_gnd.albedo_texture.resource_path.contains(expected_set), bid + " swaps surface ground albedo to " + expected_set)
		t.assert_true(surf_gnd.normal_enabled and surf_gnd.normal_texture != null and surf_gnd.normal_texture.resource_path.contains(expected_set), bid + " swaps surface ground normal to " + expected_set)
		t.assert_true(surf_gnd.roughness_texture != null and surf_gnd.roughness_texture.resource_path.contains(expected_set), bid + " swaps surface ground roughness to " + expected_set)
		t.assert_eq(surf_gnd.albedo_color, Color.WHITE, bid + " keeps surf_gnd.albedo_color == Color.WHITE in tier1")
		t.assert_near(surf_gnd.roughness, 1.0, 0.001, bid + " keeps surf_gnd.roughness == 1.0 in tier1")
		t.assert_false(surf_gnd.detail_enabled, bid + " keeps surf_gnd.detail_enabled == false in tier1")
	wb.apply_biome_visuals("earth_underground_fl", sim.get_catalog())

	# 3) 4 new hero surface/off-world GLB slots attached & colliders preserved
	# 3a) FissionReactorPod -> Tier1Visual_offworld_fission_pod + ConsequenceVfx live beacon binding
	var pod := wb.offworld_surface_rig.find_child("FissionReactorPod", true, false) as Node3D
	var pod_vis := pod.get_node_or_null("Tier1Visual_offworld_fission_pod") as Node3D if pod != null else null
	t.assert_true(pod_vis != null, "FissionReactorPod attaches Tier1Visual_offworld_fission_pod")
	var pod_core_t0 := pod.get_node_or_null("Fission_CoreVessel") as Node3D if pod != null else null
	var pod_beacon_t0 := pod.get_node_or_null("Fission_StatusBeacon") as Node3D if pod != null else null
	t.assert_true(pod_core_t0 != null and not pod_core_t0.visible, "Fission_CoreVessel primitive hidden in tier1")
	t.assert_true(pod_beacon_t0 != null and not pod_beacon_t0.visible, "Fission_StatusBeacon primitive hidden in tier1")
	t.assert_true(wb.radiator_wings_node != null and wb.radiator_wings_node.visible, "RadiatorWings stays visible in tier1")

	if pod_vis != null:
		for lod_name in ["LOD0_High", "LOD1_Medium", "LOD2_Low"]:
			var mi := _find_lod_mesh(pod_vis, lod_name)
			t.assert_true(mi != null, "offworld_fission_pod has " + lod_name)
			if mi != null and mi.mesh != null:
				var bound := false
				for s_idx in range(mi.mesh.get_surface_count()):
					var bmat := mi.mesh.surface_get_material(s_idx)
					if bmat != null and str(bmat.resource_name).strip_edges() == "PBR_fission_beacon_emissive":
						t.assert_true(mi.get_active_material(s_idx) == wb.fission_status_material, "offworld_fission_pod %s binds PBR_fission_beacon_emissive to fission_status_material" % lod_name)
						bound = true
				t.assert_true(bound, "offworld_fission_pod %s bound >= 1 emissive beacon surface" % lod_name)

	# Drive ConsequenceVfx on Lunar nominal -> SCRAM -> overheat and verify sculpted fission dome reflects live emission!
	var vfx := ConsequenceVfx.new()
	t.tree.root.add_child(vfx)
	vfx.setup(sim, wb)
	sim.set_biome_scenario("lunar_south_pole")
	wb.apply_biome_visuals("lunar_south_pole", sim.get_catalog())
	sim.step_hours(0.5)
	vfx.update_from_sim(0.05)
	var pod_lod1 := _find_lod_mesh(pod_vis, "LOD1_Medium")
	var live_beacon_mat := _find_surface_mat_by_base_name(pod_lod1, "PBR_fission_beacon_emissive")
	t.assert_true(live_beacon_mat == wb.fission_status_material, "live LOD1 sculpted fission dome shares fission_status_material")
	t.assert_true(live_beacon_mat != null and live_beacon_mat.emission.b > 0.75, "sculpted fission dome emits cyan in Lunar nominal")

	sim.offworld_eclss.set_controls({"scram_test_active": true})
	sim.step_hours(0.25)
	vfx.update_from_sim(0.05)
	t.assert_true(live_beacon_mat != null and live_beacon_mat.emission.r > 0.85 and live_beacon_mat.emission.g > 0.50, "sculpted fission dome emits amber on SCRAM")

	sim.offworld_eclss.set_controls({"scram_test_active": false, "radiator_area_m2": 10.0})
	sim.step_hours(0.25)
	vfx.update_from_sim(0.05)
	t.assert_true(live_beacon_mat != null and live_beacon_mat.emission.r > 0.85 and live_beacon_mat.emission.g < 0.25, "sculpted fission dome emits pulsing red on overheat")
	sim.set_biome_scenario("earth_underground_fl")
	wb.apply_biome_visuals("earth_underground_fl", sim.get_catalog())
	_free_node(vfx)

	# 3b) AirlockCollar -> Tier1Visual_offworld_airlock_collar
	var airlock := wb.offworld_surface_rig.find_child("AirlockCollar", true, false) as Node3D
	var airlock_vis := airlock.get_node_or_null("Tier1Visual_offworld_airlock_collar") as Node3D if airlock != null else null
	t.assert_true(airlock_vis != null, "AirlockCollar attaches Tier1Visual_offworld_airlock_collar")
	var al_west_t0 := airlock.get_node_or_null("AirlockPortal_West") as Node3D if airlock != null else null
	t.assert_true(al_west_t0 != null and not al_west_t0.visible, "AirlockPortal_West primitive hidden in tier1")

	# 3c) HatchHouse -> Tier1Visual_surface_hatch_house (colliders, nav_source & north doorway preserved)
	var yard := wb.get_zone_anchor("surface_yard")
	var hatch_vis := yard.get_node_or_null("Tier1Visual_surface_hatch_house") as Node3D if yard != null else null
	t.assert_true(hatch_vis != null, "surface_yard attaches Tier1Visual_surface_hatch_house")
	var hh_west := yard.get_node_or_null("HatchHouse_West") as StaticBody3D if yard != null else null
	var hh_roof := yard.get_node_or_null("HatchHouse_Roof") as StaticBody3D if yard != null else null
	t.assert_true(hh_west != null and hh_west.is_in_group("nav_source") and hh_west.get_node_or_null("CollisionShape3D") != null, "HatchHouse_West StaticBody3D collider & nav_source preserved")
	t.assert_true(hh_west != null and not (hh_west.get_node_or_null("Mesh") as Node3D).visible, "HatchHouse_West Tier-0 Mesh hidden in tier1")
	t.assert_true(hh_roof != null and not (hh_roof.get_node_or_null("Mesh") as Node3D).visible, "HatchHouse_Roof Tier-0 Mesh hidden in tier1")

	# 3d) Earth perimeter florida_pine_tree GLBs (12-16 pines, hidden off-world & on low quality, zero building overlaps)
	var trees_group := wb.find_child("MM_WoodedBermTrees", true, false) as Node3D
	t.assert_true(trees_group != null and trees_group.visible, "MM_WoodedBermTrees visible on Earth medium quality")
	var pine_visuals := _find_tier1_visuals_by_id(trees_group, "florida_pine_tree")
	t.assert_true(pine_visuals.size() >= 12 and pine_visuals.size() <= 16, "12-16 sculpted florida_pine_tree visuals attached (got %d)" % pine_visuals.size())
	var blockout_trees := trees_group.get_node_or_null("MM_WoodedBermTrees_Blockout") as Node3D if trees_group != null else null
	t.assert_true(blockout_trees != null and not blockout_trees.visible, "Tier-0 MM_WoodedBermTrees_Blockout hidden in tier1")

	# Zero overlap with any surface building, road, animal pen, sports court, gym rack, drone pad, or solar array
	for pine in pine_visuals:
		var wp := WorldBuilder.get_node_world_transform(pine).origin
		t.assert_false(_aabb2_overlaps(wp.x - 1.6, wp.x + 1.6, wp.z - 1.6, wp.z + 1.6, -16.0, 16.0, -29.2, -22.8), "pine clear of SolarArray")
		t.assert_false(_aabb2_overlaps(wp.x - 1.6, wp.x + 1.6, wp.z - 1.6, wp.z + 1.6, -23.5, -12.5, -14.5, -5.5), "pine clear of AnimalPen")
		t.assert_false(_aabb2_overlaps(wp.x - 1.6, wp.x + 1.6, wp.z - 1.6, wp.z + 1.6, 12.0, 24.0, -19.8, -4.2), "pine clear of SportsCourt")
		t.assert_false(_aabb2_overlaps(wp.x - 1.6, wp.x + 1.6, wp.z - 1.6, wp.z + 1.6, -4.5, 4.5, 5.5, 36.0), "pine clear of HatchHouse, GravelDriveway & GigGate")
		t.assert_false(_aabb2_overlaps(wp.x - 1.6, wp.x + 1.6, wp.z - 1.6, wp.z + 1.6, -17.5, -10.5, 8.5, 15.5), "pine clear of DronePad")
		t.assert_false(_aabb2_overlaps(wp.x - 1.6, wp.x + 1.6, wp.z - 1.6, wp.z + 1.6, 11.0, 17.0, 7.5, 14.0), "pine clear of GymRack")

	# Off-world hides pines, low quality hides pines, Earth medium restores pines
	wb.apply_biome_visuals("lunar_south_pole", sim.get_catalog())
	t.assert_false(trees_group.visible, "florida_pine_tree container hidden on lunar_south_pole")
	wb.apply_biome_visuals("earth_underground_fl", sim.get_catalog())
	t.assert_true(trees_group.visible, "florida_pine_tree container restored on Earth")

	var qm := QualityManager.new()
	t.tree.root.add_child(qm)
	qm.apply_tier("low", wb)
	t.assert_false(trees_group.visible, "florida_pine_tree container hidden on low quality")
	qm.apply_tier("medium", wb)
	t.assert_true(trees_group.visible, "florida_pine_tree container restored on medium quality")
	_free_node(qm)

	# 4) Tier-0 toggle clears ALL PBR surface textures & hero GLBs, and Tier-1 restores cleanly with zero leaks
	var pre_nodes := _count_all_nodes(wb)
	var pre_t1 := wb.tier1_visual_instance_count
	wb.set_visual_asset_tier("tier0", sim.layout)
	t.assert_eq(wb.tier1_visual_instance_count, 0, "WorldBuilder tier0 clears all Tier-1 GLBs")
	t.assert_eq(wb.get_pbr_texture_sets_applied(), 0, "WorldBuilder tier0 clears all PBR texture sets")
	t.assert_true(ug_floor.albedo_texture == null and not ug_floor.normal_enabled and not ug_floor.uv1_triplanar, "tier0 clears ug_floor PBR textures")
	t.assert_true(ug_wall.albedo_texture == null and not ug_wall.normal_enabled and not ug_wall.uv1_triplanar, "tier0 clears ug_wall PBR textures")
	t.assert_true(ug_ceil.albedo_texture == null and not ug_ceil.normal_enabled and not ug_ceil.uv1_triplanar, "tier0 clears ug_ceil PBR textures")
	t.assert_true(surf_gnd.albedo_texture == null and not surf_gnd.normal_enabled and not surf_gnd.uv1_triplanar and not surf_gnd.detail_enabled, "tier0 clears surf_gnd PBR textures & detail")
	var earth_gnd_col := Color.html(str(BiomeConfig.get_biome("earth_underground_fl", sim.get_catalog()).get("ground_hex", "#3f5938")))
	t.assert_near(surf_gnd.albedo_color.r, earth_gnd_col.r, 0.02, "tier0 restores Earth ground albedo_color.r")
	t.assert_near(surf_gnd.albedo_color.g, earth_gnd_col.g, 0.02, "tier0 restores Earth ground albedo_color.g")
	t.assert_near(surf_gnd.albedo_color.b, earth_gnd_col.b, 0.02, "tier0 restores Earth ground albedo_color.b")
	t.assert_near(surf_gnd.roughness, 0.85, 0.02, "tier0 restores Earth ground roughness == 0.85")
	t.assert_true(blockout_trees.visible, "tier0 restores MM_WoodedBermTrees_Blockout")
	t.assert_true((hh_west.get_node_or_null("Mesh") as Node3D).visible, "tier0 restores HatchHouse_West Mesh")
	t.assert_true(pod_core_t0.visible and al_west_t0.visible, "tier0 restores Fission & Airlock primitives")

	wb.set_visual_asset_tier("tier1", sim.layout)
	t.assert_eq(wb.tier1_visual_instance_count, pre_t1, "WorldBuilder tier1 restores exact Tier-1 count")
	t.assert_eq(wb.get_pbr_texture_sets_applied(), 4, "WorldBuilder tier1 restores 4 PBR texture sets")
	t.assert_eq(_count_all_nodes(wb), pre_nodes, "WorldBuilder tier0 <-> tier1 has zero leaked nodes")
	var pod_vis_after := pod.get_node_or_null("Tier1Visual_offworld_fission_pod") as Node3D if pod != null else null
	var beacon_after := _find_surface_mat_by_base_name(_find_lod_mesh(pod_vis_after, "LOD1_Medium"), "PBR_fission_beacon_emissive")
	t.assert_true(beacon_after == wb.fission_status_material, "offworld_fission_pod beacon re-binds to fission_status_material after tier0 -> tier1")

	_free_node(wb)


func _test_player_controller_sculpted_avatar_and_toggle(t: TestHarness) -> void:
	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()

	t.assert_true(player.has_tier1_visual(), "PlayerController auto-attaches Tier-1 researcher_avatar on _ensure_rig")
	var vis := player.get_tier1_visual()
	t.assert_true(vis != null and vis.name == "Tier1Visual_researcher_avatar", "attached node named Tier1Visual_researcher_avatar")
	var rig := player.get_node_or_null("AvatarRig") as Node3D
	t.assert_true(rig != null and vis != null and vis.get_parent() == rig, "Tier1Visual_researcher_avatar lives under AvatarRig")

	# All 3 LOD meshes + baked vertex AO opt-in
	if vis != null:
		var lod0 := _find_lod_mesh(vis, "LOD0_High")
		var lod1 := _find_lod_mesh(vis, "LOD1_Medium")
		var lod2 := _find_lod_mesh(vis, "LOD2_Low")
		t.assert_true(lod0 != null and lod1 != null and lod2 != null, "researcher_avatar has LOD0_High/LOD1_Medium/LOD2_Low")
		t.assert_true(_verify_array_color_and_ao(lod0), "researcher_avatar LOD0_High has ARRAY_COLOR & vertex_color_use_as_albedo=true")

	# Tier-0 blockout meshes preserved under AvatarRig and hidden in tier1
	var torso := rig.get_node_or_null("Torso") as Node3D
	var head := rig.get_node_or_null("Head") as Node3D
	t.assert_true(torso != null and not torso.visible, "Tier-0 Torso hidden in tier1")
	t.assert_true(head != null and not head.visible, "Tier-0 Head hidden in tier1")

	# First-person hides AvatarRig (including sculpted GLB), third-person restores
	t.assert_true(vis.is_visible_in_tree(), "sculpted researcher_avatar visible in third_person")
	player.set_camera_mode("first_person", true)
	t.assert_false(player.is_avatar_visible(), "AvatarRig hidden in first_person")
	t.assert_false(vis.is_visible_in_tree(), "sculpted researcher_avatar hidden in first_person")
	player.set_camera_mode("third_person", true)
	t.assert_true(vis.is_visible_in_tree(), "sculpted researcher_avatar visible again in third_person")

	# Repeated tier1 <-> tier0 toggles: zero node leaks
	var initial_nodes := _count_all_nodes(player)
	var lib := AssetLibrary.new()
	for cycle in range(3):
		t.assert_false(player.set_visual_asset_tier("tier0", lib, "medium"), "cycle %d: player tier0 returns false" % cycle)
		t.assert_false(player.has_tier1_visual(), "cycle %d: player has_tier1_visual == false in tier0" % cycle)
		t.assert_true(torso.visible and head.visible, "cycle %d: Tier-0 avatar meshes restored" % cycle)
		t.assert_true(player.set_visual_asset_tier("tier1", lib, "high"), "cycle %d: player tier1 returns true" % cycle)
		t.assert_true(player.has_tier1_visual(), "cycle %d: player has_tier1_visual == true in tier1" % cycle)
		t.assert_false(torso.visible or head.visible, "cycle %d: Tier-0 avatar meshes re-hidden" % cycle)
		t.assert_eq(_count_all_nodes(player), initial_nodes, "cycle %d: zero leaked nodes on PlayerController" % cycle)

	_free_node(player)


func _test_robot_visual_3d_sculpted_atlas_pocketpal_and_slots(t: TestHarness) -> void:
	var sim := SettlementSim.new()

	var atlas := RobotVisual3D.new()
	t.tree.root.add_child(atlas)
	atlas.setup("atlas-01", sim)

	var pp := RobotVisual3D.new()
	t.tree.root.add_child(pp)
	pp.setup("pocketpal-02", sim)

	t.assert_true(atlas.has_tier1_visual(), "Atlas-01 auto-attaches Tier-1 visual")
	t.assert_true(pp.has_tier1_visual(), "PocketPal-02 auto-attaches Tier-1 visual")
	t.assert_eq(atlas.covering, "none", "Atlas-01 defaults to covering == none")
	t.assert_eq(pp.covering, "none", "PocketPal-02 defaults to covering == none")
	t.assert_true(atlas.has_anthro_rig(), "Atlas-01 attaches AnthroRig by default")
	t.assert_true(pp.has_anthro_rig(), "PocketPal-02 attaches AnthroRig by default")

	# Switch both robots to legacy_printed_shell to verify Milestone 6 Tripo H3.1 GLB visor, LED & LODs
	t.assert_true(bool(atlas.set_covering("legacy_printed_shell").get("ok", false)), "Atlas-01 switches to legacy_printed_shell")
	t.assert_true(bool(pp.set_covering("legacy_printed_shell").get("ok", false)), "PocketPal-02 switches to legacy_printed_shell")
	t.assert_false(atlas.has_anthro_rig(), "Atlas-01 detaches AnthroRig under legacy_printed_shell")
	t.assert_false(pp.has_anthro_rig(), "PocketPal-02 detaches AnthroRig under legacy_printed_shell")
	t.assert_eq(str(atlas.get_tier1_visual().name), "Tier1Visual_robot_atlas_01", "Atlas-01 uses Tier1Visual_robot_atlas_01")
	t.assert_eq(str(pp.get_tier1_visual().name), "Tier1Visual_robot_pocketpal_02", "PocketPal-02 uses Tier1Visual_robot_pocketpal_02")

	for pair in [["atlas", atlas], ["pocketpal", pp]]:
		var lbl := str(pair[0])
		var rv := pair[1] as RobotVisual3D
		var vis := rv.get_tier1_visual()
		t.assert_true(_find_lod_mesh(vis, "LOD0_High") != null and _find_lod_mesh(vis, "LOD1_Medium") != null and _find_lod_mesh(vis, "LOD2_Low") != null, lbl + " has all 3 LODs")
		t.assert_true(_verify_array_color_and_ao(_find_lod_mesh(vis, "LOD0_High")), lbl + " LOD0_High has ARRAY_COLOR & vertex_color_use_as_albedo=true")
		var chassis := rv.find_child("ChassisMesh", true, false) as Node3D
		t.assert_true(chassis != null and not chassis.visible, lbl + " Tier-0 ChassisMesh hidden in tier1")
		t.assert_true(rv.status_led_mesh != null and rv.status_led_mesh.visible, lbl + " status_led_mesh remains visible in tier1")
		t.assert_true(rv.status_label != null and rv.status_label.visible, lbl + " status_label remains visible in tier1")
	t.assert_true(
		pp.status_led_mesh.position.y >= 0.95 and pp.status_led_mesh.position.y <= 1.09
		and pp.status_led_mesh.position.z >= -0.175 and pp.status_led_mesh.position.z <= -0.145,
		"PocketPal-02 Tier-1 StatusLedMesh sits flush on sculpted chest (not floating at neck)"
	)
	t.assert_true(
		atlas.status_led_mesh.position.y >= 1.15 and atlas.status_led_mesh.position.y <= 1.28
		and atlas.status_led_mesh.position.z >= -0.155 and atlas.status_led_mesh.position.z <= -0.125,
		"Atlas-01 Tier-1 StatusLedMesh sits flush on sculpted chest cuirass"
	)

	# 6-slot part swapping + thermal glow preserved on sculpted robots
	var lidar_accent := atlas.find_child("Tier1LidarCrown", true, false) as Node3D
	var batt_accent := atlas.find_child("Tier1BatteryCellAccent", true, false) as Node3D
	t.assert_true(lidar_accent != null and not lidar_accent.visible, "Tier1LidarCrown hidden with default RGB/IMU head")
	t.assert_true(batt_accent != null and not batt_accent.visible, "Tier1BatteryCellAccent hidden with default 1200Wh pack")

	atlas.sync_installed_parts({
		"sensor_head": "sensor_head_lidar_bio",
		"battery_pack": "battery_pack_2400wh",
		"tool_mount": "tool_mount_diagnostics",
	})
	t.assert_true(lidar_accent != null and lidar_accent.visible, "Tier1LidarCrown visibly appears with sensor_head_lidar_bio")
	t.assert_true(batt_accent != null and batt_accent.visible, "Tier1BatteryCellAccent visibly appears with battery_pack_2400wh")

	sim.robots.robots["atlas-01"]["motor_temp_c"] = 78.0
	atlas.step_visual(0.05, Vector3.ZERO, null)
	t.assert_true(atlas.thermal_glow_active, "thermal_glow_active turns true at 78 C")
	var visor_lod1 := _find_lod_mesh(atlas.get_tier1_visual(), "LOD1_Medium")
	var visor_mat := _find_surface_mat_by_base_name(visor_lod1, "PBR_robot_visor_emissive")
	t.assert_true(visor_mat != null and visor_mat.emission_enabled and visor_mat.emission.r > 0.85, "sculpted robot visor shifts to hot thermal glow at 78 C")

	# PocketPal-02 visor must stay cool (per-robot duplicated material, no shared leak!)
	pp.step_visual(0.05, Vector3.ZERO, null)
	var pp_visor_mat := _find_surface_mat_by_base_name(_find_lod_mesh(pp.get_tier1_visual(), "LOD1_Medium"), "PBR_robot_visor_emissive")
	t.assert_true(pp_visor_mat != null and pp_visor_mat != visor_mat and pp_visor_mat.emission.b > 0.5, "PocketPal-02 visor material isolated from Atlas-01 overheat")

	# Repeated tier1 <-> tier0 toggles: zero node leaks & exact StatusLedMesh position restoration
	var atlas_nodes := _count_all_nodes(atlas)
	var pp_nodes := _count_all_nodes(pp)
	var lib := AssetLibrary.new()
	var atlas_tier0_led := Vector3(0.0, 1.32, -0.155)
	var atlas_tier1_led := Vector3(0.0, 1.20, -0.138)
	var pp_tier0_led := Vector3(0.0, 1.32 * 0.87, -0.155 * 0.87)
	var pp_tier1_led := Vector3(0.0, 0.99, -0.162)
	for cycle in range(3):
		t.assert_false(atlas.set_visual_asset_tier("tier0", lib, "medium"), "cycle %d: atlas tier0 returns false" % cycle)
		t.assert_false(atlas.has_tier1_visual(), "cycle %d: atlas has_tier1_visual == false" % cycle)
		t.assert_true((atlas.find_child("ChassisMesh", true, false) as Node3D).visible, "cycle %d: Tier-0 ChassisMesh restored" % cycle)
		t.assert_true(
			atlas.status_led_mesh.position.distance_to(atlas_tier0_led) < 0.005,
			"cycle %d: atlas tier0 restores StatusLedMesh to Vector3(0, 1.32, -0.155)" % cycle
		)
		t.assert_true(atlas.set_visual_asset_tier("tier1", lib, "medium"), "cycle %d: atlas tier1 returns true" % cycle)
		t.assert_true(atlas.has_tier1_visual(), "cycle %d: atlas has_tier1_visual == true" % cycle)
		t.assert_true(
			atlas.status_led_mesh.position.distance_to(atlas_tier1_led) < 0.005,
			"cycle %d: atlas tier1 restores flush chest cuirass StatusLedMesh" % cycle
		)
		t.assert_eq(_count_all_nodes(atlas), atlas_nodes, "cycle %d: zero leaked nodes on RobotVisual3D" % cycle)
		var restored_visor := _find_surface_mat_by_base_name(_find_lod_mesh(atlas.get_tier1_visual(), "LOD1_Medium"), "PBR_robot_visor_emissive")
		t.assert_true(restored_visor != null and restored_visor.emission_enabled and restored_visor.emission.r > 0.85, "cycle %d: hot visor glow restores immediately on tier0 -> tier1" % cycle)

		t.assert_false(pp.set_visual_asset_tier("tier0", lib, "medium"), "cycle %d: pp tier0 returns false" % cycle)
		t.assert_false(pp.has_tier1_visual(), "cycle %d: pp has_tier1_visual == false" % cycle)
		t.assert_true(
			pp.status_led_mesh.position.distance_to(pp_tier0_led) < 0.005,
			"cycle %d: pp tier0 restores StatusLedMesh to Vector3(0, 1.32*0.87, -0.155*0.87)" % cycle
		)
		t.assert_true(pp.set_visual_asset_tier("tier1", lib, "medium"), "cycle %d: pp tier1 returns true" % cycle)
		t.assert_true(pp.has_tier1_visual(), "cycle %d: pp has_tier1_visual == true" % cycle)
		t.assert_true(
			pp.status_led_mesh.position.distance_to(pp_tier1_led) < 0.005,
			"cycle %d: pp tier1 restores flush sculpted chest StatusLedMesh" % cycle
		)
		t.assert_eq(_count_all_nodes(pp), pp_nodes, "cycle %d: zero leaked nodes on PocketPal-02 RobotVisual3D" % cycle)

	_free_node(pp)
	_free_node(atlas)


func _test_activity_entities_3d_sculpted_animals_and_toggle(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var act := ActivityEntities3D.new()
	t.tree.root.add_child(act)
	act.setup(sim, wb)

	t.assert_eq(act.get_tier1_visual_count(), 2, "ActivityEntities3D auto-attaches 2 sculpted animal Tier-1 visuals")
	var rover_vis := act.get_animal_tier1_visual("rover-01")
	var clover_vis := act.get_animal_tier1_visual("clover-02")
	t.assert_true(rover_vis != null and rover_vis.name == "Tier1Visual_animal_rover_01", "Rover-01 attaches Tier1Visual_animal_rover_01")
	t.assert_true(clover_vis != null and clover_vis.name == "Tier1Visual_animal_clover_02", "Clover-02 attaches Tier1Visual_animal_clover_02")

	for pair in [["rover", rover_vis], ["clover", clover_vis]]:
		var lbl := str(pair[0])
		var vis := pair[1] as Node3D
		t.assert_true(_find_lod_mesh(vis, "LOD0_High") != null and _find_lod_mesh(vis, "LOD1_Medium") != null and _find_lod_mesh(vis, "LOD2_Low") != null, lbl + " has 3 LODs")
		t.assert_true(_verify_array_color_and_ao(_find_lod_mesh(vis, "LOD0_High")), lbl + " LOD0_High has ARRAY_COLOR & vertex_color_use_as_albedo=true")

	var rover_root := act.get_animal_node("rover-01")
	var rover_body_t0 := rover_root.get_node_or_null("BodyPivot") as Node3D
	var rover_lbl := rover_root.get_node_or_null("StatusLabel") as Label3D
	t.assert_true(rover_body_t0 != null and not rover_body_t0.visible, "Rover Tier-0 BodyPivot hidden in tier1")
	t.assert_true(rover_lbl != null and rover_lbl.visible, "Rover StatusLabel stays visible in tier1")

	# Open pen agility stepping works cleanly on sculpted animals
	sim.recreation.toggle_pen_shelter(false)
	sim.recreation.train_animal("rover-01", "agility")
	var snap := act.step_activities(0.15, Vector3(-16.0, 0.0, -8.0))
	t.assert_true((snap.get("animal_positions", {}) as Dictionary).has("rover-01"), "step_activities updates sculpted animals")

	# Repeated tier1 <-> tier0 toggles: zero node leaks
	var init_nodes := _count_all_nodes(act)
	for cycle in range(3):
		t.assert_false(act.set_visual_asset_tier("tier0", wb.asset_library, "medium"), "cycle %d: activities tier0 returns false" % cycle)
		t.assert_eq(act.get_tier1_visual_count(), 0, "cycle %d: 0 animal Tier-1 visuals in tier0" % cycle)
		t.assert_true(rover_body_t0.visible, "cycle %d: Tier-0 BodyPivot restored" % cycle)
		t.assert_true(act.set_visual_asset_tier("tier1", wb.asset_library, "medium"), "cycle %d: activities tier1 returns true" % cycle)
		t.assert_eq(act.get_tier1_visual_count(), 2, "cycle %d: 2 animal Tier-1 visuals restored" % cycle)
		t.assert_false(rover_body_t0.visible, "cycle %d: Tier-0 BodyPivot re-hidden" % cycle)
		t.assert_eq(_count_all_nodes(act), init_nodes, "cycle %d: zero leaked nodes on ActivityEntities3D" % cycle)

	# Calling set_visual_asset_tier("tier1", null) must NOT mutate world_builder.asset_library.visual_asset_tier
	wb.asset_library.set_visual_asset_tier("tier0")
	act.set_visual_asset_tier("tier0", null, "medium")
	t.assert_true(act.set_visual_asset_tier("tier1", null, "medium"), "activities tier1 with lib=null attaches sculpted animals")
	t.assert_eq(wb.asset_library.visual_asset_tier, "tier0", "activities set_visual_asset_tier(lib=null) restores world_builder.asset_library.visual_asset_tier")
	wb.asset_library.set_visual_asset_tier("tier1")

	_free_node(act)
	_free_node(wb)


func _test_main_scene_full_tier_toggle_lod_propagation_and_zero_leaks(t: TestHarness) -> void:
	var packed := ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(packed is PackedScene, "main.tscn loads cleanly")
	if not (packed is PackedScene):
		return
	var main := (packed as PackedScene).instantiate() as SettlementMain
	t.tree.root.add_child(main)

	var st0 := main.get_bridge_state()
	t.assert_eq(str(st0.get("visualAssetTier", "")), "tier1", "main.tscn boots in tier1")
	t.assert_true(int(st0.get("tier1LoadedCount", 0)) >= 30, "main.tscn boots with >= 30 Tier-1 GLB instances (got %d)" % int(st0.get("tier1LoadedCount", 0)))
	t.assert_eq(int(st0.get("pbrTextureSetsApplied", 0)), 4, "main.tscn boots with 4 applied PBR surface texture sets")
	t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, "pbrTextureSetsApplied", "WEB_BRIDGE_BOOTSTRAP_JS declares pbrTextureSetsApplied")

	# All 4 visual hosts have Tier-1 visuals attached at boot
	t.assert_true(main.player.has_tier1_visual(), "main.player has Tier-1 avatar at boot")
	t.assert_true(main.get_robot_visual("atlas-01").has_tier1_visual(), "Atlas-01 has Tier-1 visual at boot")
	t.assert_true(main.get_robot_visual("pocketpal-02").has_tier1_visual(), "PocketPal-02 has Tier-1 visual at boot")
	t.assert_eq(main.activity_entities.get_tier1_visual_count(), 2, "ActivityEntities3D has 2 animal Tier-1 visuals at boot")

	# QualityManager LOD propagation reaches player, robots (AnthroRig), and animals too!
	for q_tier in ["low", "medium", "high"]:
		main.set_quality_tier(q_tier)
		var p_lod0 := _find_lod_mesh(main.player.get_tier1_visual(), "LOD0_High")
		var p_lod1 := _find_lod_mesh(main.player.get_tier1_visual(), "LOD1_Medium")
		var p_lod2 := _find_lod_mesh(main.player.get_tier1_visual(), "LOD2_Low")
		var r_anthro := main.get_robot_visual("atlas-01").get_anthro_rig()
		var r_head0 := _find_lod_mesh(r_anthro, "head__LOD0")
		var r_head1 := _find_lod_mesh(r_anthro, "head__LOD1")
		var r_head2 := _find_lod_mesh(r_anthro, "head__LOD2")
		var a_lod0 := _find_lod_mesh(main.activity_entities.get_animal_tier1_visual("rover-01"), "LOD0_High")
		if q_tier == "high":
			t.assert_true(p_lod0.visible and r_head0 != null and r_head0.visible and a_lod0.visible, "high quality enables LOD0 on player, AnthroRig & animals")
		elif q_tier == "medium":
			t.assert_true((not p_lod0.visible) and p_lod1.visible and r_head0 != null and (not r_head0.visible) and r_head1.visible and (not a_lod0.visible), "medium quality enables LOD1 on player, AnthroRig & animals")
		else:
			t.assert_true((not p_lod0.visible) and (not p_lod1.visible) and p_lod2.visible and r_head2 != null and r_head2.visible and (not r_head0.visible) and (not a_lod0.visible), "low quality forces LOD2 on player, AnthroRig & animals")
	main.set_quality_tier("medium")

	# HUD visual tier status chip agrees with JS bridge tier1LoadedCount & main.get_total_tier1_loaded_count()
	if main.hud != null:
		t.assert_true(main.hud.open_panel("settings"), "HUD opens settings panel cleanly")
	var hud_tier_label := main.hud.find_child("VisualTierStatusLabel", true, false) as Label if main.hud != null else null
	t.assert_true(hud_tier_label != null, "HUD exposes VisualTierStatusLabel")
	if hud_tier_label != null:
		t.assert_eq(hud_tier_label.text, "Active: Tier-1 PBR GLB (%d instances)" % int(st0.get("tier1LoadedCount", 0)), "HUD VisualTierStatusLabel count matches total tier1LoadedCount at boot")

	# Full tier1 -> tier0 -> tier1 toggle via JS bridge method across ALL 4 hosts with ZERO leaked nodes
	var boot_total_nodes := _count_all_nodes(main)
	var boot_t1_count := int(main.get_bridge_state().get("tier1LoadedCount", 0))
	for cycle in range(3):
		main.invoke_bridge_method("setVisualAssetTier", ["tier0"])
		var s0 := main.get_bridge_state()
		t.assert_eq(int(s0.get("tier1LoadedCount", -1)), 0, "cycle %d: setVisualAssetTier('tier0') yields tier1LoadedCount == 0" % cycle)
		t.assert_eq(int(s0.get("pbrTextureSetsApplied", -1)), 0, "cycle %d: setVisualAssetTier('tier0') yields pbrTextureSetsApplied == 0" % cycle)
		if hud_tier_label != null:
			t.assert_eq(hud_tier_label.text, "Active: Tier-0 Blockout (0 PBR instances)", "cycle %d: HUD VisualTierStatusLabel updates in tier0" % cycle)
		t.assert_false(main.player.has_tier1_visual(), "cycle %d: player detached in tier0" % cycle)
		t.assert_false(main.get_robot_visual("atlas-01").has_tier1_visual(), "cycle %d: atlas detached in tier0" % cycle)
		t.assert_eq(main.activity_entities.get_tier1_visual_count(), 0, "cycle %d: animals detached in tier0" % cycle)

		main.invoke_bridge_method("setVisualAssetTier", ["tier1"])
		var s1 := main.get_bridge_state()
		t.assert_eq(int(s1.get("tier1LoadedCount", -1)), boot_t1_count, "cycle %d: setVisualAssetTier('tier1') restores exact tier1LoadedCount" % cycle)
		t.assert_eq(int(s1.get("pbrTextureSetsApplied", -1)), 4, "cycle %d: setVisualAssetTier('tier1') restores 4 PBR texture sets" % cycle)
		if hud_tier_label != null:
			t.assert_eq(hud_tier_label.text, "Active: Tier-1 PBR GLB (%d instances)" % boot_t1_count, "cycle %d: HUD VisualTierStatusLabel matches total count in tier1" % cycle)
		t.assert_true(main.player.has_tier1_visual(), "cycle %d: player restored in tier1" % cycle)
		t.assert_true(main.get_robot_visual("atlas-01").has_tier1_visual(), "cycle %d: atlas restored in tier1" % cycle)
		t.assert_eq(main.activity_entities.get_tier1_visual_count(), 2, "cycle %d: animals restored in tier1" % cycle)
		t.assert_eq(_count_all_nodes(main), boot_total_nodes, "cycle %d: zero leaked nodes across entire main.tscn" % cycle)
	if main.hud != null:
		main.hud.close_all_panels()

	# Switching quality to "low" while in "tier0" and toggling back to "tier1" forces LOD2_Low across ALL 4 hosts
	main.set_visual_asset_tier("tier0")
	main.set_quality_tier("low")
	main.set_visual_asset_tier("tier1")
	var wb_sample_vis := main.world_builder.find_child("Tier1Visual_surface_hatch_house", true, false) as Node3D
	var low_hosts := [
		["WorldBuilder", wb_sample_vis],
		["PlayerController", main.player.get_tier1_visual()],
		["ActivityEntities3D", main.activity_entities.get_animal_tier1_visual("rover-01")],
	]
	for host_pair in low_hosts:
		var h_lbl := str(host_pair[0])
		var h_vis := host_pair[1] as Node3D
		t.assert_true(h_vis != null, "tier0->low->tier1 attaches visual on " + h_lbl)
		if h_vis != null:
			var h_l0 := _find_lod_mesh(h_vis, "LOD0_High")
			var h_l1 := _find_lod_mesh(h_vis, "LOD1_Medium")
			var h_l2 := _find_lod_mesh(h_vis, "LOD2_Low")
			t.assert_true(h_l0 != null and not h_l0.visible, "tier0->low->tier1 hides LOD0_High on " + h_lbl)
			t.assert_true(h_l1 != null and not h_l1.visible, "tier0->low->tier1 hides LOD1_Medium on " + h_lbl)
			t.assert_true(h_l2 != null and h_l2.visible, "tier0->low->tier1 shows LOD2_Low on " + h_lbl)
	var low_anthro := main.get_robot_visual("atlas-01").get_anthro_rig()
	t.assert_true(low_anthro != null and low_anthro.get_active_bone_lod() == 2 and low_anthro.get_active_muscle_count() == 64, "tier0->low->tier1 forces LOD2 & 64 muscles on AnthroRig")
	main.set_quality_tier("medium")

	# Save/load round-trip (tier0 save & tier1 save) syncs all 4 hosts + PBR surface textures with zero leaked nodes
	var tier1_save_json := main.sim.serialize_save_json()
	main.set_visual_asset_tier("tier0")
	var tier0_save_json := main.sim.serialize_save_json()
	main.set_visual_asset_tier("tier1")
	t.assert_eq(_count_all_nodes(main), boot_total_nodes, "pre-save-load node baseline intact")

	var load0 := main.load_save_json(tier0_save_json)
	t.assert_true(bool(load0.get("ok", false)), "load_save_json(tier0_save_json) succeeds")
	var sl0 := main.get_bridge_state()
	t.assert_eq(str(sl0.get("visualAssetTier", "")), "tier0", "loading tier0 save switches visualAssetTier to tier0")
	t.assert_eq(int(sl0.get("tier1LoadedCount", -1)), 0, "loading tier0 save detaches all Tier-1 GLBs across all 4 hosts")
	t.assert_eq(int(sl0.get("pbrTextureSetsApplied", -1)), 0, "loading tier0 save clears all PBR surface textures")
	t.assert_false(main.player.has_tier1_visual(), "loading tier0 save detaches player Tier-1 visual")
	t.assert_false(main.get_robot_visual("atlas-01").has_tier1_visual(), "loading tier0 save detaches Atlas Tier-1 visual")
	t.assert_eq(main.activity_entities.get_tier1_visual_count(), 0, "loading tier0 save detaches animal Tier-1 visuals")

	var load1 := main.load_save_json(tier1_save_json)
	t.assert_true(bool(load1.get("ok", false)), "load_save_json(tier1_save_json) succeeds")
	var sl1 := main.get_bridge_state()
	t.assert_eq(str(sl1.get("visualAssetTier", "")), "tier1", "loading tier1 save switches visualAssetTier to tier1")
	t.assert_eq(int(sl1.get("tier1LoadedCount", -1)), boot_t1_count, "loading tier1 save restores exact tier1LoadedCount")
	t.assert_eq(int(sl1.get("pbrTextureSetsApplied", -1)), 4, "loading tier1 save restores 4 PBR surface texture sets")
	t.assert_true(main.player.has_tier1_visual(), "loading tier1 save restores player Tier-1 visual")
	t.assert_true(main.get_robot_visual("atlas-01").has_tier1_visual(), "loading tier1 save restores Atlas Tier-1 visual")
	t.assert_eq(main.activity_entities.get_tier1_visual_count(), 2, "loading tier1 save restores animal Tier-1 visuals")
	t.assert_eq(_count_all_nodes(main), boot_total_nodes, "tier0 <-> tier1 load_save_json round-trip leaks zero nodes")

	_free_node(main)


func _find_lod_mesh(root: Node, lod_name: String) -> MeshInstance3D:
	if root == null:
		return null
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D and cur.name == lod_name:
			return cur as MeshInstance3D
		for ch in cur.get_children():
			stack.append(ch)
	return null


func _find_surface_mat_by_base_name(mi: MeshInstance3D, target_mat_name: String) -> StandardMaterial3D:
	if mi == null or mi.mesh == null:
		return null
	for s_idx in range(mi.mesh.get_surface_count()):
		var bmat := mi.mesh.surface_get_material(s_idx)
		if bmat != null and str(bmat.resource_name).strip_edges() == target_mat_name:
			return mi.get_active_material(s_idx) as StandardMaterial3D
	return null


func _find_tier1_visuals_by_id(root: Node, asset_id: String) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if root == null:
		return out
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is Node3D and bool(cur.get_meta("tier1_visual_root", false)) and str(cur.get_meta("tier1_asset_id", "")) == asset_id:
			out.append(cur as Node3D)
		for ch in cur.get_children():
			stack.append(ch)
	return out


func _verify_array_color_and_ao(mi: MeshInstance3D) -> bool:
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return false
	for s_idx in range(mi.mesh.get_surface_count()):
		var arrays := mi.mesh.surface_get_arrays(s_idx)
		if arrays.size() <= Mesh.ARRAY_COLOR or arrays[Mesh.ARRAY_COLOR] == null:
			return false
		var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		if cols.is_empty():
			return false
		var mat := mi.get_active_material(s_idx)
		if not (mat is StandardMaterial3D) or not (mat as StandardMaterial3D).vertex_color_use_as_albedo:
			return false
	return true


func _aabb2_overlaps(
	ax0: float, ax1: float, az0: float, az1: float,
	bx0: float, bx1: float, bz0: float, bz1: float
) -> bool:
	return (ax0 < bx1) and (ax1 > bx0) and (az0 < bz1) and (az1 > bz0)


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


func _free_node(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()
