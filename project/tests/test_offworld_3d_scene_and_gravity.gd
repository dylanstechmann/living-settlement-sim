extends RefCounted


func run(t: TestHarness) -> void:
	_test_default_earth_boot_and_offworld_rig_hygiene(t)
	_test_player_controller_biome_gravity_scaling_and_arcs(t)
	_test_world_builder_biome_switching_and_zero_leaks(t)
	_test_radiator_wing_scaling_and_spatial_clearance(t)
	_test_consequence_vfx_offworld_fission_radiator_and_skies(t)
	_test_fix_round_1_quality_fog_and_radiator_clearance(t)


func _test_default_earth_boot_and_offworld_rig_hygiene(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()

	# Default boot is earth_underground_fl
	t.assert_eq(wb.active_biome_id, "earth_underground_fl", "WorldBuilder boots on earth_underground_fl")
	t.assert_near(player.gravity_scale, 1.0, 1e-5, "PlayerController boots with gravity_scale == 1.0")
	t.assert_near(player.effective_gravity, PlayerController.GRAVITY, 1e-5, "PlayerController boots with effective_gravity == GRAVITY (14.5)")

	# OffWorldSurfaceRig exists under SurfaceParcel but is hidden on Earth
	t.assert_true(wb.offworld_surface_rig is Node3D, "WorldBuilder exposes offworld_surface_rig Node3D")
	if wb.offworld_surface_rig != null:
		t.assert_eq(str(wb.offworld_surface_rig.name), "OffWorldSurfaceRig", "offworld_surface_rig named OffWorldSurfaceRig")
		t.assert_true(wb.offworld_surface_rig.get_parent() == wb.get_surface_root(), "OffWorldSurfaceRig attached under SurfaceParcel")
		t.assert_false(wb.offworld_surface_rig.visible, "OffWorldSurfaceRig hidden by default on earth_underground_fl")

		# Required off-world sub-assemblies exist
		t.assert_true(wb.offworld_surface_rig.find_child("AirlockCollar", true, false) != null, "AirlockCollar built under OffWorldSurfaceRig")
		t.assert_true(wb.offworld_surface_rig.find_child("FissionReactorPod", true, false) != null, "FissionReactorPod built under OffWorldSurfaceRig")
		t.assert_true(wb.offworld_surface_rig.find_child("RadiatorWings", true, false) != null, "RadiatorWings built under OffWorldSurfaceRig")
		t.assert_true(wb.offworld_surface_rig.find_child("PerimeterBeaconRing", true, false) != null, "PerimeterBeaconRing built under OffWorldSurfaceRig")

		# WebGL 2 safety: every PrimitiveMesh inside OffWorldSurfaceRig must have vertex_color_use_as_albedo == false
		var checked_prim := _assert_webgl2_and_ascii_hygiene(t, wb.offworld_surface_rig, "OffWorldSurfaceRig")
		t.assert_true(checked_prim >= 8, "OffWorldSurfaceRig contains >= 8 WebGL2-safe PrimitiveMesh visuals (got %d)" % checked_prim)

	t.assert_true(wb.radiator_wings_node is Node3D, "WorldBuilder exposes radiator_wings_node")
	t.assert_true(wb.fission_status_material is StandardMaterial3D, "WorldBuilder exposes fission_status_material")
	t.assert_true(wb.radiator_panel_material is StandardMaterial3D, "WorldBuilder exposes radiator_panel_material")
	if wb.fission_status_material != null:
		t.assert_false(wb.fission_status_material.vertex_color_use_as_albedo, "fission_status_material keeps vertex_color_use_as_albedo == false")
	if wb.radiator_panel_material != null:
		t.assert_false(wb.radiator_panel_material.vertex_color_use_as_albedo, "radiator_panel_material keeps vertex_color_use_as_albedo == false")

	# Earth surface trees visible on default boot, Tier-1 visuals intact, SurfaceTitle clean ASCII
	var trees := wb.find_child("MM_WoodedBermTrees", true, false) as Node3D
	t.assert_true(trees != null and trees.visible, "Earth surface trees (MM_WoodedBermTrees) visible on default boot")
	t.assert_true(wb.tier1_visual_instance_count >= 12, "Tier-1 PBR visuals intact on default boot")

	var surf_title := wb.find_child("SurfaceTitle", true, false) as Label3D
	t.assert_true(surf_title != null, "SurfaceTitle Label3D exists on SurfaceParcel")
	if surf_title != null:
		t.assert_eq(surf_title.text, "CONCEALED FLORIDA SURFACE PARCEL", "SurfaceTitle starts with Earth parcel title")
		_assert_ascii_string(t, surf_title.text, "SurfaceTitle(earth)")

	_free_node(player)
	_free_node(wb)


func _test_player_controller_biome_gravity_scaling_and_arcs(t: TestHarness) -> void:
	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()

	# Exact biome gravity scaling
	var s_lunar := player.set_gravity_scale(0.165)
	t.assert_near(s_lunar, 0.165, 1e-5, "set_gravity_scale(0.165) returns 0.165")
	t.assert_near(player.gravity_scale, 0.165, 1e-5, "Lunar gravity_scale == 0.165")
	t.assert_near(player.effective_gravity, PlayerController.GRAVITY * 0.165, 1e-4, "Lunar effective_gravity == 14.5 * 0.165")

	var s_mars := player.set_gravity_scale(0.379)
	t.assert_near(s_mars, 0.379, 1e-5, "Mars gravity_scale == 0.379")
	t.assert_near(player.effective_gravity, PlayerController.GRAVITY * 0.379, 1e-4, "Mars effective_gravity == 14.5 * 0.379")

	var s_orb := player.set_gravity_scale(0.65)
	t.assert_near(s_orb, 0.65, 1e-5, "Orbital gravity_scale == 0.65")
	t.assert_near(player.effective_gravity, PlayerController.GRAVITY * 0.65, 1e-4, "Orbital effective_gravity == 14.5 * 0.65")

	# Direct property write also clamps & syncs effective_gravity
	player.gravity_scale = 0.379
	t.assert_near(player.effective_gravity, PlayerController.GRAVITY * 0.379, 1e-4, "direct gravity_scale assignment updates effective_gravity")

	# Clamping & NaN/Inf guards
	t.assert_near(player.set_gravity_scale(0.02), 0.15, 1e-5, "gravity_scale clamps lower bound to 0.15")
	t.assert_near(player.effective_gravity, PlayerController.GRAVITY * 0.15, 1e-4, "effective_gravity matches lower clamp")
	t.assert_near(player.set_gravity_scale(4.5), 2.0, 1e-5, "gravity_scale clamps upper bound to 2.0")
	t.assert_near(player.effective_gravity, PlayerController.GRAVITY * 2.0, 1e-4, "effective_gravity matches upper clamp")

	player.set_gravity_scale(0.379)
	t.assert_near(player.set_gravity_scale(NAN), 0.379, 1e-5, "NaN gravity_scale ignored")
	t.assert_near(player.set_gravity_scale(INF), 0.379, 1e-5, "+Inf gravity_scale ignored")
	t.assert_near(player.set_gravity_scale(-INF), 0.379, 1e-5, "-Inf gravity_scale ignored")

	# Airborne jump arc comparison: Earth (1.0g) vs Lunar (0.165g)
	player.set_gravity_scale(1.0)
	player.position = Vector3.ZERO
	player.velocity = Vector3.ZERO
	player.set_grounded_override(true)
	player.step_controller(0.05, {"jump_just_pressed": true})
	var earth_v0 := player.velocity.y
	t.assert_near(earth_v0, PlayerController.JUMP_VELOCITY - PlayerController.GRAVITY * 0.05, 1e-3, "Earth 1.0g jump deceleration matches exact M1-M3 GRAVITY")
	player.set_grounded_override(false)
	var earth_peak_y := player.position.y
	for _i in range(20):
		player.step_controller(0.05, {})
		earth_peak_y = maxf(earth_peak_y, player.position.y)

	player.set_gravity_scale(0.165)
	player.position = Vector3.ZERO
	player.velocity = Vector3.ZERO
	player.set_grounded_override(true)
	player.step_controller(0.05, {"jump_just_pressed": true})
	var lunar_v0 := player.velocity.y
	t.assert_gt(lunar_v0, earth_v0 + 0.4, "Lunar 0.165g retains higher upward velocity after first step")
	player.set_grounded_override(false)
	var lunar_peak_y := player.position.y
	for _i in range(60):
		player.step_controller(0.05, {})
		lunar_peak_y = maxf(lunar_peak_y, player.position.y)
	t.assert_gt(lunar_peak_y, earth_peak_y * 3.0, "Lunar 0.165g produces substantially higher floaty jump arc than Earth 1.0g")

	_free_node(player)


func _test_world_builder_biome_switching_and_zero_leaks(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()

	var catalog := sim.get_catalog()
	var initial_node_count := _count_all_nodes(wb)
	var initial_tier1_count := wb.tier1_visual_instance_count
	var initial_collider_count := _count_static_colliders(wb)
	var initial_nav_source_count := _count_nodes_in_group(wb, &"nav_source")
	var initial_mantle_ledge_count := _count_nodes_in_group(wb, &"mantle_ledge")
	t.assert_true(initial_nav_source_count >= 10, "baseline WorldBuilder has >= 10 nav_source nodes")
	t.assert_true(initial_mantle_ledge_count >= 2, "baseline WorldBuilder has >= 2 mantle_ledge nodes")

	var trees := wb.find_child("MM_WoodedBermTrees", true, false) as Node3D
	var surf_title := wb.find_child("SurfaceTitle", true, false) as Label3D
	var ground_mesh := wb.find_child("Ground_North", true, false).get_node_or_null("Mesh") as MeshInstance3D
	t.assert_true(trees != null and surf_title != null and ground_mesh != null, "Surface trees, title, and ground mesh exist")

	var env := wb.get_world_environment().environment
	var sky_mat := env.sky.sky_material as ProceduralSkyMaterial
	var sun := wb.get_sun_light()

	# Switch through all 3 off-world biomes and verify visual, sky, fog, ground, sun, title, rig, and gravity sync
	for bid in ["lunar_south_pole", "martian_lava_tube", "orbital_spin_ring"]:
		var cfg := BiomeConfig.get_biome(bid, catalog)
		var res := wb.apply_biome_visuals(bid, catalog)
		t.assert_true(bool(res.get("ok", false)), "apply_biome_visuals ok for " + bid)
		t.assert_eq(str(res.get("biome_id", "")), bid, "apply_biome_visuals returns biome_id " + bid)
		t.assert_true(bool(res.get("pressurized_habitat", false)), "apply_biome_visuals reports pressurized_habitat=true for " + bid)
		t.assert_near(float(res.get("gravity_scale", 0.0)), float(cfg["gravity_scale"]), 1e-4, "apply_biome_visuals returns expected gravity_scale for " + bid)

		player.set_gravity_scale(float(res["gravity_scale"]))
		t.assert_near(player.gravity_scale, float(cfg["gravity_scale"]), 1e-4, "PlayerController gravity_scale synced for " + bid)

		t.assert_eq(wb.active_biome_id, bid, "WorldBuilder.active_biome_id == " + bid)
		t.assert_true(wb.offworld_surface_rig.visible, "OffWorldSurfaceRig visible on " + bid)
		t.assert_false(trees.visible, "Earth surface trees hidden on " + bid)

		var exp_top := Color.html(str(cfg["sky_top_hex"]))
		var exp_hor := Color.html(str(cfg["sky_horizon_hex"]))
		var exp_gnd := Color.html(str(cfg["ground_hex"]))
		var exp_sun := Color.html(str(cfg["sun_color_hex"]))
		_assert_color_near(t, sky_mat.sky_top_color, exp_top, 0.02, bid + " sky_top_color")
		_assert_color_near(t, sky_mat.sky_horizon_color, exp_hor, 0.02, bid + " sky_horizon_color")
		t.assert_eq(env.fog_enabled, bool(cfg["fog_enabled"]), bid + " fog_enabled matches BiomeConfig")
		t.assert_near(env.fog_density, float(cfg["fog_density"]), 1e-4, bid + " fog_density matches BiomeConfig")
		_assert_color_near(t, sun.light_color, exp_sun, 0.02, bid + " SunLight color")
		t.assert_near(sun.light_energy, float(cfg["sun_energy"]), 0.02, bid + " SunLight energy")

		var gnd_mat := ground_mesh.get_active_material(0) as StandardMaterial3D
		t.assert_true(gnd_mat != null, bid + " Ground_North material exists")
		if gnd_mat != null:
			var exp_pbr_set := "lunar_regolith" if bid == "lunar_south_pole" else ("mars_regolith" if bid == "martian_lava_tube" else "orbital_hull_deck")
			# Tier-1 PBR textures active with pure white albedo tint, roughness=1.0, normal map enabled, and detail_enabled=false
			t.assert_true(gnd_mat.albedo_texture != null and gnd_mat.albedo_texture.resource_path.contains(exp_pbr_set), bid + " tier1 SurfaceGround albedo_texture uses " + exp_pbr_set)
			t.assert_true(gnd_mat.normal_enabled and gnd_mat.normal_texture != null and gnd_mat.normal_texture.resource_path.contains(exp_pbr_set), bid + " tier1 SurfaceGround normal_texture uses " + exp_pbr_set)
			t.assert_true(gnd_mat.roughness_texture != null and gnd_mat.roughness_texture.resource_path.contains(exp_pbr_set), bid + " tier1 SurfaceGround roughness_texture uses " + exp_pbr_set)
			_assert_color_near(t, gnd_mat.albedo_color, Color.WHITE, 0.01, bid + " tier1 SurfaceGround albedo_color == Color.WHITE")
			t.assert_near(gnd_mat.roughness, 1.0, 0.01, bid + " tier1 SurfaceGround roughness == 1.0")
			t.assert_false(gnd_mat.detail_enabled, bid + " tier1 SurfaceGround keeps detail_enabled == false")
			t.assert_true(gnd_mat.uv1_triplanar and gnd_mat.uv1_world_triplanar, bid + " tier1 SurfaceGround enables world triplanar")
			t.assert_true(gnd_mat.vertex_color_use_as_albedo, bid + " SurfaceGround AO ArrayMesh keeps vertex_color_use_as_albedo=true")

			# Tier-0 blockout toggle restores exact biome flat albedo_color and roughness
			wb.set_visual_asset_tier("tier0")
			t.assert_true(gnd_mat.albedo_texture == null and not gnd_mat.normal_enabled and not gnd_mat.detail_enabled, bid + " tier0 clears PBR textures and detail")
			_assert_color_near(t, gnd_mat.albedo_color, exp_gnd, 0.02, bid + " tier0 SurfaceGround albedo")
			if bid == "orbital_spin_ring":
				t.assert_near(gnd_mat.roughness, 0.45, 0.05, "Orbital tier0 metallic deck roughness near 0.45")
			else:
				t.assert_near(gnd_mat.roughness, 0.92, 0.05, bid + " tier0 regolith/dust roughness near 0.92")
			wb.set_visual_asset_tier("tier1")

		t.assert_eq(surf_title.text, str(cfg["surface_title"]), bid + " SurfaceTitle updated")
		_assert_ascii_string(t, surf_title.text, "SurfaceTitle(" + bid + ")")

		# Tier-1 PBR assets, colliders, nav_source, mantle_ledge, and node count preserved with zero leaks
		t.assert_eq(wb.tier1_visual_instance_count, initial_tier1_count, bid + " preserves all Tier-1 visual instances")
		t.assert_eq(_count_static_colliders(wb), initial_collider_count, bid + " preserves exact collider count")
		t.assert_eq(_count_nodes_in_group(wb, &"nav_source"), initial_nav_source_count, bid + " preserves exact nav_source group count")
		t.assert_eq(_count_nodes_in_group(wb, &"mantle_ledge"), initial_mantle_ledge_count, bid + " preserves exact mantle_ledge group count")
		t.assert_eq(_count_all_nodes(wb), initial_node_count, bid + " creates zero leaked nodes")

	# QualityManager tier change while off-world must NOT resurrect Earth trees on Lunar surface
	wb.apply_biome_visuals("lunar_south_pole", catalog)
	var qm := QualityManager.new()
	t.tree.root.add_child(qm)
	qm.apply_tier("high", wb)
	t.assert_false(trees.visible, "QualityManager high tier does not unhide Earth trees while on lunar_south_pole")
	_free_node(qm)

	# Switch back to earth_underground_fl (and repeat cycles) -> restores Earth cleanly with zero leaked nodes
	for _cycle in range(2):
		wb.apply_biome_visuals("martian_lava_tube", catalog)
		var back_res := wb.apply_biome_visuals("earth_underground_fl", catalog)
		t.assert_true(bool(back_res.get("ok", false)), "returning to earth_underground_fl succeeds")
		t.assert_false(bool(back_res.get("pressurized_habitat", true)), "earth_underground_fl pressurized_habitat == false")
		t.assert_near(float(back_res.get("gravity_scale", 0.0)), 1.0, 1e-4, "earth_underground_fl gravity_scale == 1.0")
		t.assert_false(wb.offworld_surface_rig.visible, "OffWorldSurfaceRig hidden again on earth_underground_fl")
		t.assert_true(trees.visible, "Earth surface trees restored on earth_underground_fl")
		var earth_cfg := BiomeConfig.get_biome("earth_underground_fl", catalog)
		_assert_color_near(t, sky_mat.sky_top_color, Color.html(str(earth_cfg["sky_top_hex"])), 0.02, "Earth sky_top_color restored")
		var earth_gnd_mat := ground_mesh.get_active_material(0) as StandardMaterial3D
		t.assert_true(earth_gnd_mat != null and earth_gnd_mat.albedo_texture != null and earth_gnd_mat.albedo_texture.resource_path.contains("florida_grass_soil"), "Earth tier1 ground albedo_texture restored to florida_grass_soil")
		t.assert_true(earth_gnd_mat != null and earth_gnd_mat.normal_enabled and earth_gnd_mat.normal_texture != null and earth_gnd_mat.normal_texture.resource_path.contains("florida_grass_soil"), "Earth tier1 ground normal_texture restored to florida_grass_soil")
		t.assert_true(earth_gnd_mat != null and earth_gnd_mat.roughness_texture != null and earth_gnd_mat.roughness_texture.resource_path.contains("florida_grass_soil"), "Earth tier1 ground roughness_texture restored to florida_grass_soil")
		_assert_color_near(t, earth_gnd_mat.albedo_color, Color.WHITE, 0.01, "Earth tier1 ground albedo_color == Color.WHITE")
		t.assert_near(earth_gnd_mat.roughness, 1.0, 0.01, "Earth tier1 ground roughness == 1.0")
		t.assert_false(earth_gnd_mat.detail_enabled, "Earth tier1 ground keeps detail_enabled == false")
		t.assert_true(earth_gnd_mat.uv1_triplanar and earth_gnd_mat.vertex_color_use_as_albedo, "Earth tier1 ground keeps triplanar & vertex AO")
		wb.set_visual_asset_tier("tier0")
		_assert_color_near(t, earth_gnd_mat.albedo_color, Color.html(str(earth_cfg["ground_hex"])), 0.02, "Earth tier0 ground albedo restored")
		t.assert_near(earth_gnd_mat.roughness, 0.85, 0.05, "Earth tier0 ground roughness near 0.85")
		wb.set_visual_asset_tier("tier1")
		t.assert_eq(surf_title.text, str(earth_cfg["surface_title"]), "Earth SurfaceTitle restored")
		t.assert_eq(_count_nodes_in_group(wb, &"nav_source"), initial_nav_source_count, "Earth return preserves exact nav_source group count")
		t.assert_eq(_count_nodes_in_group(wb, &"mantle_ledge"), initial_mantle_ledge_count, "Earth return preserves exact mantle_ledge group count")
		t.assert_eq(_count_all_nodes(wb), initial_node_count, "zero leaked nodes after repeated off-world <-> Earth switches")

	# Unknown biome id normalizes safely to earth_underground_fl
	var unknown_res := wb.apply_biome_visuals("jupiter_cloud_deck", catalog)
	t.assert_eq(str(unknown_res.get("biome_id", "")), "earth_underground_fl", "unknown biome id normalizes to earth_underground_fl")
	t.assert_false(wb.offworld_surface_rig.visible, "unknown biome keeps OffWorldSurfaceRig hidden")

	_free_node(player)
	_free_node(wb)


func _test_radiator_wing_scaling_and_spatial_clearance(t: TestHarness) -> void:
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(null)

	t.assert_true(wb.radiator_wings_node != null, "radiator_wings_node exists")
	if wb.radiator_wings_node != null:
		wb.update_offworld_radiator_visual(95.0)
		t.assert_near(wb.radiator_wings_node.scale.x, 1.0, 0.01, "95 m2 radiator sets wing scale.x == 1.0")

		wb.update_offworld_radiator_visual(10.0)
		t.assert_near(wb.radiator_wings_node.scale.x, 0.25, 0.01, "10 m2 radiator clamps wing scale.x down to 0.25")

		wb.update_offworld_radiator_visual(180.0)
		t.assert_near(wb.radiator_wings_node.scale.x, 180.0 / 95.0, 0.02, "180 m2 radiator widens wing scale.x to ~1.895")

		wb.update_offworld_radiator_visual(400.0)
		t.assert_near(wb.radiator_wings_node.scale.x, 2.2, 0.01, "oversized radiator clamps wing scale.x at 2.2")

		wb.update_offworld_radiator_visual(NAN)
		t.assert_true(is_finite(wb.radiator_wings_node.scale.x) and wb.radiator_wings_node.scale.x >= 0.25, "NaN radiator area leaves finite scale.x")

	# Spatial clearance: FissionReactorPod + max-scale RadiatorWings stay clear of all surface buildings & hatch cutout
	wb.apply_biome_visuals("lunar_south_pole")
	wb.update_offworld_radiator_visual(250.0)
	var pod := wb.offworld_surface_rig.find_child("FissionReactorPod", true, false) as Node3D
	t.assert_true(pod != null, "FissionReactorPod exists")
	if pod != null:
		var pod_pos := WorldBuilder.get_node_world_transform(pod).origin
		# Must be in open north-west yard region, clear of AnimalPen, SportsCourt, SolarRow_S, UtilityShed, BatteryShelter, WaterCistern, GymRack
		t.assert_true(pod_pos.x < 0.0 and pod_pos.z < -10.0, "FissionReactorPod located in open north-west yard")
		var max_wing_half_x := 3.55 * 2.2
		var min_x := pod_pos.x - max_wing_half_x
		var max_x := pod_pos.x + max_wing_half_x
		var min_z := pod_pos.z - 1.5
		var max_z := pod_pos.z + 1.5
		t.assert_false(_aabb2_overlaps(min_x, max_x, min_z, max_z, -23.5, -12.5, -14.5, -5.5), "Fission+Radiator clear of AnimalPen")
		t.assert_false(_aabb2_overlaps(min_x, max_x, min_z, max_z, 12.0, 24.0, -19.8, -4.2), "Fission+Radiator clear of SportsCourt")
		t.assert_false(_aabb2_overlaps(min_x, max_x, min_z, max_z, -16.0, 16.0, -25.1, -22.9), "Fission+Radiator clear of SolarRow_S")
		t.assert_false(_aabb2_overlaps(min_x, max_x, min_z, max_z, -9.9, -5.1, -5.05, -0.95), "Fission+Radiator clear of ClimbableUtilityShed")
		t.assert_false(_aabb2_overlaps(min_x, max_x, min_z, max_z, 6.7, 13.4, -3.3, 2.6), "Fission+Radiator clear of BatteryShelter/Cistern")
		t.assert_false(_aabb2_overlaps(min_x, max_x, min_z, max_z, 11.2, 16.8, 8.0, 13.6), "Fission+Radiator clear of GymRack")
		t.assert_false(_aabb2_overlaps(min_x, max_x, min_z, max_z, -2.4, 2.4, 5.6, 10.4), "Fission+Radiator clear of HatchHouse")

	# OffWorldSurfaceRig adds zero physics colliders so hatch climbing & Earth navigation stay 100% unaltered
	t.assert_eq(_count_static_colliders(wb.offworld_surface_rig), 0, "OffWorldSurfaceRig adds zero obstructing physics colliders")

	_free_node(wb)


func _test_consequence_vfx_offworld_fission_radiator_and_skies(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.clock.sim_hours = 12.0
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var vfx := ConsequenceVfx.new()
	t.tree.root.add_child(vfx)
	vfx.setup(sim, wb)

	var env := wb.get_world_environment().environment
	var sky_mat := env.sky.sky_material as ProceduralSkyMaterial
	var sun := wb.get_sun_light()

	# 1) Lunar South Pole nominal: Cherenkov cyan fission LED, cool radiator sheen, black vacuum sky preserved
	sim.set_biome_scenario("lunar_south_pole")
	wb.apply_biome_visuals("lunar_south_pole", sim.get_catalog())
	sim.step_hours(1.0)
	var lunar_nom := vfx.update_from_sim(0.05)

	t.assert_eq(str(lunar_nom.get("offworld_fission_state", "")), "nominal", "Lunar nominal reports fission state nominal")
	t.assert_eq(str(lunar_nom.get("offworld_radiator_state", "")), "nominal", "Lunar nominal reports radiator state nominal")
	t.assert_true(wb.fission_status_material.emission.b > 0.75 and wb.fission_status_material.emission.r < 0.35, "nominal 43 kWe fission emits cool Cherenkov cyan/blue")
	t.assert_gt(wb.fission_status_material.emission_energy_multiplier, 1.0, "nominal fission beacon visibly energized")
	t.assert_true(wb.radiator_panel_material.emission.b > 0.65 and wb.radiator_panel_material.emission_energy_multiplier < 1.0, "nominal radiator panels show subtle cool blue-white sheen")
	t.assert_true(sky_mat.sky_top_color.b < 0.12 and sky_mat.sky_top_color.r < 0.10, "ConsequenceVfx preserves Lunar black sky (never resets to Florida blue)")
	t.assert_false(env.fog_enabled, "ConsequenceVfx keeps fog disabled in Lunar vacuum")
	var lunar_clear_sun := sun.light_energy

	# 2) Reactor SCRAM -> amber warning on fission_status_material
	sim.offworld_eclss.set_controls({"scram_test_active": true})
	sim.step_hours(0.5)
	var lunar_scram := vfx.update_from_sim(0.05)
	t.assert_eq(str(lunar_scram.get("offworld_fission_state", "")), "scram", "SCRAM reports fission state scram")
	t.assert_true(wb.fission_status_material.emission.r > 0.85 and wb.fission_status_material.emission.g > 0.50 and wb.fission_status_material.emission.b < 0.30, "reactor SCRAM shifts fission_status_material to amber")

	# 3) Radiator undersized (10 m2) -> shrinks wings, red overheat on BOTH fission beacon & radiator panels
	sim.offworld_eclss.set_controls({"scram_test_active": false, "radiator_area_m2": 10.0})
	sim.step_hours(0.5)
	var lunar_overheat := vfx.update_from_sim(0.05)
	t.assert_eq(str(lunar_overheat.get("offworld_fission_state", "")), "critical", "red radiator overheat sets fission state critical")
	t.assert_eq(str(lunar_overheat.get("offworld_radiator_state", "")), "overheat", "red radiator overheat sets radiator state overheat")
	t.assert_near(wb.radiator_wings_node.scale.x, 0.25, 0.01, "ConsequenceVfx shrinks radiator_wings_node on 10 m2 undersizing")
	t.assert_true(wb.fission_status_material.emission.r > 0.85 and wb.fission_status_material.emission.g < 0.25, "radiator overheat drives fission_status_material red")
	t.assert_gt(wb.fission_status_material.emission_energy_multiplier, 2.0, "critical fission beacon pulses brightly")
	t.assert_true(wb.radiator_panel_material.emission.r > 0.85 and wb.radiator_panel_material.emission.g < 0.40, "radiator overheat drives radiator_panel_material glowing hot orange-red")
	t.assert_gt(wb.radiator_panel_material.emission_energy_multiplier, 1.8, "overheated radiator panels glow strongly")

	# 3b) Warm low-margin radiator (0 <= margin < 15%) -> warm amber glow on radiator_panel_material
	var warm_area := maxf(10.0, sim.offworld_eclss.radiator_required_m2 * 1.06)
	sim.offworld_eclss.set_controls({"radiator_area_m2": warm_area})
	sim.step_hours(0.25)
	var lunar_warm := vfx.update_from_sim(0.05)
	t.assert_eq(str(lunar_warm.get("offworld_radiator_state", "")), "warm", "low-margin radiator reports warm state")
	t.assert_true(wb.radiator_panel_material.emission.r > 0.85 and wb.radiator_panel_material.emission.g > 0.45 and wb.radiator_panel_material.emission.b < 0.30, "low-margin radiator emits warm amber glow")

	# 4) Expand radiator to 180 m2 + open manual vent valve -> cabin depressurization turns fission beacon red while radiator returns nominal
	sim.offworld_eclss.set_controls({"radiator_area_m2": 180.0, "vent_valve_open": true})
	sim.step_hours(2.0)
	var lunar_dep := vfx.update_from_sim(0.05)
	t.assert_near(wb.radiator_wings_node.scale.x, 180.0 / 95.0, 0.02, "ConsequenceVfx widens radiator_wings_node to 180 m2 scale")
	t.assert_eq(str(lunar_dep.get("offworld_fission_state", "")), "critical", "cabin depressurization sets fission beacon critical")
	t.assert_true(wb.fission_status_material.emission.r > 0.85 and wb.fission_status_material.emission.g < 0.25, "cabin depressurization turns fission_status_material red")
	t.assert_eq(str(lunar_dep.get("offworld_radiator_state", "")), "nominal", "180 m2 radiator returns to nominal thermal sheen")

	# 5) Lunar eclipse 24h dims SunLight cleanly while preserving Lunar vacuum black sky
	sim.offworld_eclss.set_controls({"vent_valve_open": false})
	sim.weather.start_sequence("lunar_eclipse_24h", sim.clock.sim_hours)
	vfx.update_from_sim(0.05)
	t.assert_true(sun.light_energy < lunar_clear_sun * 0.25, "lunar_eclipse_24h dims Lunar SunLight cleanly")
	t.assert_true(sky_mat.sky_top_color.b < 0.12, "lunar_eclipse_24h preserves Lunar black sky")

	# 6) Martian Lava Tube clear & dust storm: rust sky preserved, dust thickens fog & dims sun, NO liquid rain
	sim.set_biome_scenario("martian_lava_tube")
	wb.apply_biome_visuals("martian_lava_tube", sim.get_catalog())
	vfx.update_from_sim(0.05)
	t.assert_gt(sky_mat.sky_top_color.r, sky_mat.sky_top_color.b + 0.15, "ConsequenceVfx preserves Martian rust sky (r > b)")
	t.assert_true(env.fog_enabled, "Mars keeps atmospheric dust haze enabled")
	var mars_clear_fog := env.fog_density
	var mars_clear_sun := sun.light_energy

	sim.weather.start_sequence("mars_dust_72h", sim.clock.sim_hours)
	sim.step_hours(0.5)
	var mars_dust := vfx.update_from_sim(0.05)
	t.assert_gt(env.fog_density, mars_clear_fog + 0.008, "mars_dust_72h thickens Martian atmospheric dust fog")
	t.assert_true(sun.light_energy < mars_clear_sun * 0.55, "mars_dust_72h dims Martian SunLight")
	t.assert_gt(sky_mat.sky_top_color.r, sky_mat.sky_top_color.b + 0.10, "mars_dust_72h keeps rust-ochre sky")
	t.assert_false(bool(mars_dust.get("storm_rain_active", true)), "mars_dust_72h never triggers Earth liquid rain")
	var rain_node := vfx.get_rain_multimesh_node()
	t.assert_true(rain_node == null or not rain_node.visible, "RainMultiMesh stays hidden during Martian dust storm")

	# 7) Orbital Spin-Ring preserves deep-space dark sky
	sim.set_biome_scenario("orbital_spin_ring")
	wb.apply_biome_visuals("orbital_spin_ring", sim.get_catalog())
	vfx.update_from_sim(0.05)
	t.assert_true(sky_mat.sky_top_color.b < 0.12 and sky_mat.sky_top_color.r < 0.08, "ConsequenceVfx preserves Orbital deep-space dark sky")
	t.assert_false(env.fog_enabled, "Orbital vacuum keeps fog disabled")

	# 8) Returning to Earth restores Florida blue sky & calm standby fission material
	sim.set_biome_scenario("earth_underground_fl")
	wb.apply_biome_visuals("earth_underground_fl", sim.get_catalog())
	var earth_back := vfx.update_from_sim(0.05)
	t.assert_eq(str(earth_back.get("offworld_fission_state", "")), "standby", "Earth returns fission beacon to standby")
	t.assert_true(wb.fission_status_material.emission_energy_multiplier <= 0.35, "Earth keeps fission_status_material dim standby")
	t.assert_gt(sky_mat.sky_top_color.b, sky_mat.sky_top_color.r + 0.25, "Earth restores Florida blue sky")
	t.assert_true(env.fog_enabled, "Earth restores atmospheric fog")

	_free_node(vfx)
	_free_node(wb)


func _test_fix_round_1_quality_fog_and_radiator_clearance(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.clock.sim_hours = 12.0
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var vfx := ConsequenceVfx.new()
	t.tree.root.add_child(vfx)
	vfx.setup(sim, wb)

	var qm := QualityManager.new()
	t.tree.root.add_child(qm)

	var env := wb.get_world_environment().environment
	var catalog := sim.get_catalog()

	# 1) [Important #1] QualityManager "low" disables fog on Earth & Mars across apply_biome_visuals AND ConsequenceVfx
	qm.apply_tier("low", wb)
	t.assert_false(env.fog_enabled, "low tier disables Earth fog immediately")
	t.assert_near(env.fog_density, 0.0, 1e-6, "low tier zeroes Earth fog_density")

	sim.set_biome_scenario("earth_underground_fl")
	wb.apply_biome_visuals("earth_underground_fl", catalog)
	t.assert_false(env.fog_enabled, "apply_biome_visuals(earth) respects low tier fog_enabled == false")
	t.assert_near(env.fog_density, 0.0, 1e-6, "apply_biome_visuals(earth) keeps fog_density == 0.0 on low tier")
	var low_earth_vfx := vfx.update_from_sim(0.05)
	t.assert_false(env.fog_enabled, "ConsequenceVfx keeps fog_enabled == false on low tier (Earth)")
	t.assert_near(env.fog_density, 0.0, 1e-6, "ConsequenceVfx keeps fog_density == 0.0 on low tier (Earth)")
	t.assert_near(float(low_earth_vfx.get("humidity_fog_density", 1.0)), 0.0, 1e-6, "low tier humidity_fog_density == 0.0")

	sim.set_biome_scenario("martian_lava_tube")
	wb.apply_biome_visuals("martian_lava_tube", catalog)
	t.assert_false(env.fog_enabled, "apply_biome_visuals(mars) respects low tier fog_enabled == false")
	t.assert_near(env.fog_density, 0.0, 1e-6, "apply_biome_visuals(mars) keeps fog_density == 0.0 on low tier")
	sim.weather.start_sequence("mars_dust_72h", sim.clock.sim_hours)
	vfx.update_from_sim(0.05)
	t.assert_false(env.fog_enabled, "ConsequenceVfx keeps fog_enabled == false on low tier even during mars_dust_72h")
	t.assert_near(env.fog_density, 0.0, 1e-6, "ConsequenceVfx keeps fog_density == 0.0 on low tier during mars_dust_72h")
	sim.weather.clear_sequence()

	# 2) [Important #1] QualityManager "high" & "medium" keep Lunar/Orbital vacuum fog disabled and preserve Mars haze
	for vac_bid in ["lunar_south_pole", "orbital_spin_ring"]:
		sim.set_biome_scenario(vac_bid)
		wb.apply_biome_visuals(vac_bid, catalog)
		qm.apply_tier("high", wb)
		t.assert_false(env.fog_enabled, "QualityManager high tier preserves fog_enabled == false in " + vac_bid)
		t.assert_near(env.fog_density, 0.0, 1e-6, "QualityManager high tier preserves fog_density == 0.0 in " + vac_bid)
		qm.apply_tier("medium", wb)
		t.assert_false(env.fog_enabled, "QualityManager medium tier preserves fog_enabled == false in " + vac_bid)
		t.assert_near(env.fog_density, 0.0, 1e-6, "QualityManager medium tier preserves fog_density == 0.0 in " + vac_bid)

	sim.set_biome_scenario("martian_lava_tube")
	wb.apply_biome_visuals("martian_lava_tube", catalog)
	qm.apply_tier("high", wb)
	t.assert_true(env.fog_enabled, "QualityManager high tier preserves Martian dust fog enabled")
	t.assert_near(env.fog_density, 0.008, 1e-4, "QualityManager high tier preserves Martian dust fog_density == 0.008")
	_assert_color_near(t, env.fog_light_color, Color.html("#b87a52"), 0.02, "QualityManager high tier preserves Martian fog_light_color")

	# 3) [Important #2] RadiatorWings mounted forward clear of Fission_CoreVessel radius (> 0.98 m) even at scale.x = 0.25
	wb.apply_biome_visuals("lunar_south_pole", catalog)
	wb.update_offworld_radiator_visual(10.0)
	t.assert_near(wb.radiator_wings_node.scale.x, 0.25, 0.01, "10 m2 sets RadiatorWings scale.x == 0.25")
	var pod := wb.offworld_surface_rig.find_child("FissionReactorPod", true, false) as Node3D
	var strut := pod.get_node_or_null("Radiator_MountStrut") as MeshInstance3D if pod != null else null
	var wing_w := wb.radiator_wings_node.get_node_or_null("Radiator_Wing_W") as MeshInstance3D
	var wing_e := wb.radiator_wings_node.get_node_or_null("Radiator_Wing_E") as MeshInstance3D
	t.assert_true(strut != null and wing_w != null and wing_e != null, "Radiator_MountStrut and both Radiator_Wing meshes exist")
	if pod != null and wing_w != null and wing_e != null:
		var pod_origin := WorldBuilder.get_node_world_transform(pod).origin
		for wing in [wing_w, wing_e]:
			var wing_world := WorldBuilder.get_node_world_transform(wing).origin
			var wing_half_z := (wing.mesh as BoxMesh).size.z * 0.5
			var inner_z_from_core := (wing_world.z - pod_origin.z) - wing_half_z
			t.assert_gt(inner_z_from_core, 0.98, "%s inner Z clears Fission_CoreVessel/StatusRing radius (> 0.98 m) at scale.x = 0.25" % wing.name)
			t.assert_true((wing_world.z - pod_origin.z) + wing_half_z <= 1.5, "%s stays within plinth Z footprint (<= 1.5 m)" % wing.name)

	# 4) [Minor #1] SurfaceTitle sits cleanly ahead/above AirlockPortal_Header (no occlusion from ground eye height)
	var surf_title := wb.get_surface_title_label()
	var header := wb.offworld_surface_rig.find_child("AirlockPortal_Header", true, false) as MeshInstance3D
	var airlock_lbl := wb.offworld_surface_rig.find_child("Label_AirlockCollar", true, false) as Label3D
	t.assert_true(surf_title != null and header != null and airlock_lbl != null, "SurfaceTitle, AirlockPortal_Header, and Label_AirlockCollar exist")
	if surf_title != null and header != null and airlock_lbl != null:
		var title_world := WorldBuilder.get_node_world_transform(surf_title).origin
		var header_world := WorldBuilder.get_node_world_transform(header).origin
		var header_box := header.mesh as BoxMesh
		var header_front_z := header_world.z - header_box.size.z * 0.5
		var header_top_y := header_world.y + header_box.size.y * 0.5
		t.assert_true(title_world.z <= header_front_z + 1e-4, "SurfaceTitle sits flush/ahead of AirlockPortal_Header north face")
		t.assert_gt(title_world.y, header_top_y + 0.15, "SurfaceTitle sits cleanly above AirlockPortal_Header top")
		var airlock_lbl_world := WorldBuilder.get_node_world_transform(airlock_lbl).origin
		t.assert_gt(airlock_lbl_world.y, title_world.y + 0.25, "Label_AirlockCollar stacks cleanly above SurfaceTitle")

	# 5) [Minor #2] ConsequenceVfx follows sim.biome_id authoritatively when sim != null (no split-brain with offworld_eclss)
	qm.apply_tier("medium", wb)
	sim.set_biome_scenario("earth_underground_fl")
	wb.apply_biome_visuals("lunar_south_pole", catalog)  # intentionally desync WB while sim stays on Earth
	vfx.update_from_sim(0.05)
	var sky_mat := env.sky.sky_material as ProceduralSkyMaterial
	t.assert_gt(sky_mat.sky_top_color.b, sky_mat.sky_top_color.r + 0.25, "ConsequenceVfx authoritatively follows sim.biome_id (Earth) over desynced WorldBuilder")
	t.assert_true(env.fog_enabled, "ConsequenceVfx authoritatively restores Earth fog when sim.biome_id is earth_underground_fl")

	_free_node(qm)
	_free_node(vfx)
	_free_node(wb)


func _count_nodes_in_group(root: Node, group_name: StringName) -> int:
	var count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur.is_in_group(group_name):
			count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return count


func _aabb2_overlaps(
	ax0: float, ax1: float, az0: float, az1: float,
	bx0: float, bx1: float, bz0: float, bz1: float
) -> bool:
	return (ax0 < bx1) and (ax1 > bx0) and (az0 < bz1) and (az1 > bz0)


func _assert_color_near(t: TestHarness, actual: Color, expected: Color, tol: float, label: String) -> void:
	t.assert_near(actual.r, expected.r, tol, label + " .r")
	t.assert_near(actual.g, expected.g, tol, label + " .g")
	t.assert_near(actual.b, expected.b, tol, label + " .b")


func _assert_webgl2_and_ascii_hygiene(t: TestHarness, root: Node, label: String) -> int:
	var prim_count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		_assert_ascii_string(t, cur.name, "%s node name %s" % [label, cur.name])
		if cur is Label3D:
			_assert_ascii_string(t, (cur as Label3D).text, "%s Label3D %s" % [label, cur.name])
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh is PrimitiveMesh:
				var mat := mi.get_active_material(0)
				t.assert_true(mat is StandardMaterial3D, "%s PrimitiveMesh %s has StandardMaterial3D" % [label, mi.name])
				if mat is StandardMaterial3D:
					t.assert_false(
						(mat as StandardMaterial3D).vertex_color_use_as_albedo,
						"%s PrimitiveMesh %s must have vertex_color_use_as_albedo == false" % [label, mi.name]
					)
				prim_count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return prim_count


func _assert_ascii_string(t: TestHarness, text: String, ctx: String) -> void:
	var non_ascii := false
	for i in range(text.length()):
		if text.unicode_at(i) > 127:
			non_ascii = true
			break
	t.assert_false(non_ascii, "pure ASCII only in %s (got: %s)" % [ctx, text])


func _count_all_nodes(root: Node) -> int:
	var count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return count


func _count_static_colliders(root: Node) -> int:
	var count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is CollisionShape3D or cur is StaticBody3D:
			count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return count


func _free_node(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()
