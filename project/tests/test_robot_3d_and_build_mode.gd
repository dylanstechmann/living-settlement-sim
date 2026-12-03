extends RefCounted


class SpyNudgePlayer:
	extends PlayerController
	var wb_ref: WorldBuilder = null
	var layout_ref: CampusLayoutModel = null
	var nudge_called: bool = false
	var new_collider_existed_during_nudge: bool = false
	var watched_item_count_before: int = 0

	func apply_nudge(delta: Vector3) -> void:
		nudge_called = true
		if wb_ref != null and layout_ref != null:
			var existing_nodes := 0
			for iid in layout_ref.items.keys():
				if wb_ref.get_dynamic_buildable_node(str(iid)) != null:
					existing_nodes += 1
			new_collider_existed_during_nudge = (existing_nodes > watched_item_count_before)
		super.apply_nudge(delta)


func run(t: TestHarness) -> void:
	_test_robot_visual_3d_rig_interactable_and_part_swaps(t)
	_test_robot_visual_3d_steering_follow_blocked_and_fast_forward(t)
	_test_build_mode_controller_preview_place_move_resize_remove_and_nudge(t)
	_test_consequence_vfx_leds_canopy_humidity_storm_and_beacons(t)
	_test_fix_round_1_regressions(t)


func _test_robot_visual_3d_rig_interactable_and_part_swaps(t: TestHarness) -> void:
	var sim := SettlementSim.new()

	var atlas := RobotVisual3D.new()
	t.tree.root.add_child(atlas)
	atlas.setup("atlas-01", sim)

	var pocketpal := RobotVisual3D.new()
	t.tree.root.add_child(pocketpal)
	pocketpal.setup("pocketpal-02", sim)

	# Collision layers & interactable hooks (Task 7 <-> Task 8 seam)
	t.assert_eq(atlas.robot_id, "atlas-01", "atlas robot_id stored")
	t.assert_eq(pocketpal.robot_id, "pocketpal-02", "pocketpal robot_id stored")
	t.assert_eq(atlas.collision_layer, 4, "RobotVisual3D uses collision_layer = 4 (Robots)")
	t.assert_eq(atlas.collision_mask, 1 | 2 | 4, "RobotVisual3D collides with World | Player | Robots")
	t.assert_true(atlas.is_in_group("interactable"), "atlas added to interactable group")
	t.assert_eq(str(atlas.get_meta("interactable_id", "")), "robot_atlas-01", "atlas interactable_id meta")
	t.assert_eq(str(atlas.get_meta("interactable_type", "")), "robot", "atlas interactable_type meta")
	t.assert_eq(str(atlas.get_meta("interactable_kind", "")), "robot", "atlas interactable_kind meta")
	t.assert_eq(str(atlas.get_meta("robot_id", "")), "atlas-01", "atlas robot_id meta")
	t.assert_contains(str(atlas.get_meta("interactable_label", "")), "Talk to Atlas-01", "atlas interactable_label")
	t.assert_contains(str(pocketpal.get_meta("interactable_label", "")), "Talk to PocketPal-02", "pocketpal interactable_label")

	# Spawn positions match authoritative SettlementSim waypoints
	var atlas_auth_pos: Vector3 = sim.robots.get_robot("atlas-01")["position"]
	var pp_auth_pos: Vector3 = sim.robots.get_robot("pocketpal-02")["position"]
	t.assert_near(atlas.global_position.distance_to(atlas_auth_pos), 0.0, 0.05, "atlas spawns at authoritative position")
	t.assert_near(pocketpal.global_position.distance_to(pp_auth_pos), 0.0, 0.05, "pocketpal spawns at authoritative position")

	# PlayerController.get_focused_interactable() detects RobotVisual3D automatically
	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()
	player.global_position = atlas.global_position + Vector3(0.0, 0.0, 2.0)
	player.look_at_horizontal(atlas.global_position)
	var focused := player.get_focused_interactable()
	t.assert_eq(str(focused.get("id", "")), "robot_atlas-01", "PlayerController detects RobotVisual3D as focused interactable")
	t.assert_eq(str(focused.get("kind", "")), "robot", "focused robot interactable kind == robot")
	t.assert_contains(str(focused.get("prompt", "")), "Talk to Atlas-01", "focused robot prompt invites conversation")

	# Required articulated modular sub-meshes + NavigationAgent3D + floating status label
	t.assert_true(atlas.get_node_or_null("NavigationAgent3D") is NavigationAgent3D, "NavigationAgent3D child exists")
	t.assert_true(atlas.get_node_or_null("StatusLabel") is Label3D, "floating StatusLabel child exists")
	t.assert_true(atlas.get_node_or_null("StatusLedMesh") is MeshInstance3D, "StatusLedMesh child exists")
	for mesh_name in [
		"ChassisMesh",
		"LeftArmMesh",
		"RightArmMesh",
		"LeftGripperMesh",
		"RightGripperMesh",
		"BatteryPackMesh",
		"SensorHeadMesh",
		"ToolMountMesh",
	]:
		var node := atlas.find_child(mesh_name, true, false)
		t.assert_true(node is MeshInstance3D, "atlas has modular sub-mesh: " + mesh_name)

	# WebGL 2 safety: no primitive BoxMesh/CylinderMesh/SphereMesh enables vertex_color_use_as_albedo
	var checked_primitives := _assert_webgl2_material_safety(t, atlas, "RobotVisual3D(atlas)")
	t.assert_true(checked_primitives >= 8, "verified WebGL 2 safety on all RobotVisual3D primitive meshes")

	# Baseline visual part snapshots
	var bat_mesh := atlas.find_child("BatteryPackMesh", true, false) as MeshInstance3D
	var left_arm := atlas.find_child("LeftArmMesh", true, false) as MeshInstance3D
	var left_grip := atlas.find_child("LeftGripperMesh", true, false) as MeshInstance3D
	var sensor_head := atlas.find_child("SensorHeadMesh", true, false) as MeshInstance3D
	var lidar_turret := atlas.find_child("LidarTurretMesh", true, false) as MeshInstance3D
	var tool_mount := atlas.find_child("ToolMountMesh", true, false) as MeshInstance3D
	var chassis := atlas.find_child("ChassisMesh", true, false) as MeshInstance3D

	t.assert_eq(str(atlas.current_visual_parts.get("battery_pack", "")), "battery_pack_1200wh", "initial battery_pack visual")
	t.assert_eq(str(atlas.current_visual_parts.get("arm", "")), "arm_utility_6dof", "initial arm visual")
	t.assert_eq(str(atlas.current_visual_parts.get("gripper", "")), "gripper_parallel_std", "initial gripper visual")
	t.assert_eq(str(atlas.current_visual_parts.get("sensor_head", "")), "sensor_head_rgb_imu", "initial sensor_head visual")
	t.assert_eq(str(atlas.current_visual_parts.get("tool_mount", "")), "tool_mount_sanitation", "initial tool_mount visual")
	t.assert_true(lidar_turret != null and not lidar_turret.visible, "LiDAR turret hidden with RGB/IMU head")

	var bat_size_before := _mesh_box_volume(bat_mesh)
	var arm_width_before := _mesh_box_size(left_arm).x
	var grip_col_before := _mesh_albedo(left_grip)
	var tool_col_before := _mesh_albedo(tool_mount)
	var chassis_col_before := _mesh_albedo(chassis)

	# Dock atlas-01 at workshop and perform real modular part swaps through RobotFleetSim
	sim.economy.cash_usd = 25000.0
	sim.robots.set_robot_zone("atlas-01", "robot_workshop")
	t.assert_true(bool(sim.robots.swap_part("atlas-01", "battery_pack", "battery_pack_2400wh", sim.economy)["ok"]), "swap battery_pack_2400wh")
	t.assert_true(bool(sim.robots.swap_part("atlas-01", "arm", "arm_heavy_actuator", sim.economy)["ok"]), "swap arm_heavy_actuator")
	t.assert_true(bool(sim.robots.swap_part("atlas-01", "gripper", "gripper_heavy_clamp", sim.economy)["ok"]), "swap gripper_heavy_clamp")
	t.assert_true(bool(sim.robots.swap_part("atlas-01", "sensor_head", "sensor_head_lidar_bio", sim.economy)["ok"]), "swap sensor_head_lidar_bio")
	t.assert_true(bool(sim.robots.swap_part("atlas-01", "tool_mount", "tool_mount_diagnostics", sim.economy)["ok"]), "swap tool_mount_diagnostics")
	t.assert_true(bool(sim.robots.swap_part("atlas-01", "chassis", "chassis_carbon_agile", sim.economy)["ok"]), "swap chassis_carbon_agile")

	atlas.sync_installed_parts(sim.robots.get_robot("atlas-01")["installed_parts"])

	t.assert_eq(str(atlas.current_visual_parts.get("battery_pack", "")), "battery_pack_2400wh", "visual tracks 2400Wh pack")
	t.assert_gt(_mesh_box_volume(bat_mesh), bat_size_before * 1.35, "2400Wh battery pack visibly larger than 1200Wh pack")
	t.assert_gt(_mesh_box_size(left_arm).x, arm_width_before * 1.15, "heavy actuator arm visibly wider than utility arm")
	t.assert_true(_mesh_albedo(left_grip) != grip_col_before, "heavy clamp gripper visibly changes color/appearance")
	t.assert_true(lidar_turret != null and lidar_turret.visible, "LiDAR turret visibly appears on sensor_head_lidar_bio")
	t.assert_true(_mesh_albedo(tool_mount) != tool_col_before, "diagnostics tool pod visibly differs from sanitation pod")
	t.assert_true(_mesh_albedo(chassis).get_luminance() < chassis_col_before.get_luminance(), "carbon agile chassis visibly darker than aluminum")
	t.assert_true(sensor_head != null, "SensorHeadMesh remains valid after swap")

	# Distinct gripper visuals on pocketpal-02 (dexterous_5f vs parallel_std)
	var pp_grip := pocketpal.find_child("LeftGripperMesh", true, false) as MeshInstance3D
	var pp_grip_5f_col := _mesh_albedo(pp_grip)
	pocketpal.sync_installed_parts({"gripper": "gripper_parallel_std"})
	t.assert_true(_mesh_albedo(pp_grip) != pp_grip_5f_col, "pocketpal gripper swap visually updates material")

	# Thermal glow when motor_temp_c > 65 C
	sim.robots.robots["atlas-01"]["motor_temp_c"] = 76.0
	var hot_step := atlas.step_visual(0.05, player.global_position, null)
	t.assert_true(bool(hot_step.get("thermal_glow", false)), "thermal glow activates when motor_temp_c > 65 C")
	t.assert_true(atlas.thermal_glow_active, "thermal_glow_active property is true")
	var chassis_mat := chassis.material_override as StandardMaterial3D
	t.assert_true(chassis_mat != null and chassis_mat.emission_enabled and chassis_mat.emission_energy_multiplier > 0.2, "chassis shows thermal emissive glow when hot")

	sim.robots.robots["atlas-01"]["motor_temp_c"] = 30.0
	var cool_step := atlas.step_visual(0.05, player.global_position, null)
	t.assert_false(bool(cool_step.get("thermal_glow", true)), "thermal glow clears when motor cools below 65 C")

	_free_node(player)
	_free_node(pocketpal)
	_free_node(atlas)


func _test_robot_visual_3d_steering_follow_blocked_and_fast_forward(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 20000.0

	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var nav := ChunkedNavManager.new()
	nav.auto_bake_deferred = false
	t.tree.root.add_child(nav)
	nav.setup_chunks(wb, Vector3(-40.0, -10.0, -40.0), Vector3(40.0, 6.0, 40.0))
	nav.mark_chunks_dirty(["-2_0", "-1_0", "0_0", "1_0", "-1_-1", "0_-1"])
	nav.rebake_dirty_chunks(true)
	_force_sync_nav_map(nav)

	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()
	player.global_position = Vector3(5.0, -8.0, 1.5)

	var build_ctrl := BuildModeController.new()
	t.tree.root.add_child(build_ctrl)
	build_ctrl.setup(sim, wb, nav, player)

	var atlas := RobotVisual3D.new()
	t.tree.root.add_child(atlas)
	atlas.setup("atlas-01", sim)

	# 1) Follow-player steering in clear Central Atrium with ~2.0 m standoff
	sim.robots.command_follow("atlas-01", sim.clock)
	# Paused clock must freeze robot visual movement cleanly
	sim.clock.toggle_pause()
	var paused_pos := atlas.global_position
	var paused_res := atlas.step_visual(0.1, player.global_position, wb)
	t.assert_eq(str(paused_res.get("mode", "")), "paused", "paused SimClock freezes RobotVisual3D")
	t.assert_near(atlas.global_position.distance_to(paused_pos), 0.0, 1e-4, "paused robot does not drift")
	sim.clock.toggle_pause()

	var start_dist := atlas.global_position.distance_to(player.global_position)
	for _i in range(35):
		atlas.step_visual(0.1, player.global_position, wb)
	var end_dist := Vector2(atlas.global_position.x - player.global_position.x, atlas.global_position.z - player.global_position.z).length()
	t.assert_true(end_dist < start_dist - 1.5, "follow_player steers atlas toward player")
	t.assert_true(end_dist >= 1.6 and end_dist <= 2.5, "follow_player halts at ~2.0 m standoff radius (got %.2f)" % end_dist)
	var synced_pos: Vector3 = sim.robots.get_robot("atlas-01")["position"]
	t.assert_near(synced_pos.distance_to(atlas.global_position), 0.0, 0.1, "step_visual syncs robot pose back to RobotFleetSim")

	# 1b) Live Recast NavMesh-only mid-room enclosure (no CampusLayoutModel doorway touched!)
	# Seal atlas-01 inside a 4 m x 4 m box centered at (2.0, -8.0, 2.0) inside central_atrium.
	atlas.global_position = Vector3(2.0, -8.0, 2.0)
	sim.robots.sync_robot_pose("atlas-01", Vector3(2.0, -8.0, 2.0), "central_atrium")
	build_ctrl.set_active(true)
	build_ctrl.select_buildable("partition_wall_4m")
	build_ctrl.grid_snap_enabled = false
	var box_wall_ids: Array[String] = []
	for wall_spec in [
		{"pos": Vector3(2.0, -8.0, 0.0), "rot": 0.0},
		{"pos": Vector3(2.0, -8.0, 4.0), "rot": 0.0},
		{"pos": Vector3(0.0, -8.0, 2.0), "rot": PI * 0.5},
		{"pos": Vector3(4.0, -8.0, 2.0), "rot": PI * 0.5},
	]:
		build_ctrl.set_ghost_pose(wall_spec["pos"], "underground")
		build_ctrl.ghost_rotation_y = float(wall_spec["rot"])
		var wres := build_ctrl.confirm_place(true)
		t.assert_true(bool(wres.get("ok", false)), "mid-room enclosure wall placed")
		box_wall_ids.append(str(wres["instance_id"]))
	t.assert_false(sim.layout.check_corridor_blocked("central_atrium", "central_atrium"), "same-zone layout corridor check is false")
	player.global_position = Vector3(6.5, -8.0, 2.0)
	sim.robots.command_follow("atlas-01", sim.clock)
	var nav_only_res := {}
	for _i in range(10):
		nav_only_res = atlas.step_visual(0.1, player.global_position, wb)
	t.assert_true(atlas.last_nav_blocked, "NavigationAgent3D independently detects mid-room NavMesh enclosure")
	t.assert_eq(str(nav_only_res.get("mode", "")), "blocked", "NavMesh-enclosed robot halts in blocked mode")
	t.assert_true(atlas.global_position.x < 3.6, "NavMesh-enclosed robot never teleports through walls (x=%.2f)" % atlas.global_position.x)
	for wid in box_wall_ids:
		build_ctrl.confirm_remove(wid, true)
	sim.robots.set_robot_path_blocked("atlas-01", false, "", sim.hazards, sim.clock.sim_hours)
	player.global_position = Vector3(5.0, -8.0, 1.5)

	# 2) Review Focus #2: Blocking atrium_grow_room doorway halts robot without teleporting
	sim.robots.set_robot_zone("atlas-01", "central_atrium")
	atlas.global_position = Vector3(0.0, -8.0, 0.0)
	build_ctrl.set_active(true)
	build_ctrl.select_buildable("partition_wall_4m")
	build_ctrl.grid_snap_enabled = false
	build_ctrl.set_ghost_pose(Vector3(-9.0, -8.0, 0.0), "underground")
	build_ctrl.ghost_rotation_y = PI * 0.5
	var wall_res := build_ctrl.confirm_place(true)
	t.assert_true(bool(wall_res.get("ok", false)), "partition_wall_4m placed across atrium_grow_room doorway")
	var wall_id := str(wall_res.get("instance_id", ""))
	_force_sync_nav_map(nav)

	# Assign grow_room_tending -> robot must detect blocked path, raise hazard, turn LED amber, and NEVER cross x = -9.0
	sim.robots.assign_task("atlas-01", "grow_room_tending", "grow_room")
	sim.step_hours(0.02)
	var blocked_res := {}
	for _i in range(20):
		blocked_res = atlas.step_visual(0.1, player.global_position, wb)

	t.assert_gt(atlas.global_position.x, -8.2, "blocked robot NEVER teleports across sealed doorway (x=%.2f)" % atlas.global_position.x)
	t.assert_true(bool(sim.robots.get_robot("atlas-01")["path_blocked"]), "RobotFleetSim records path_blocked == true")
	t.assert_true(sim.hazards.has_hazard("robot_path_blocked_atlas-01"), "blocked robot raises amber hazard")
	t.assert_true(atlas.last_nav_blocked, "RobotVisual3D records last_nav_blocked == true")
	var led_col: Color = blocked_res.get("led_color", Color.BLACK)
	t.assert_true(led_col.r > 0.8 and led_col.g > 0.4 and led_col.b < 0.35, "blocked robot status LED turns amber")

	# Blocked follow_player across the same sealed doorway also halts without teleporting
	player.global_position = Vector3(-15.0, -8.0, 0.0)
	sim.robots.command_follow("atlas-01", sim.clock)
	for _i in range(15):
		atlas.step_visual(0.1, player.global_position, wb)
	t.assert_gt(atlas.global_position.x, -8.2, "blocked follow_player robot stays on atrium side of wall")
	t.assert_true(bool(sim.robots.get_robot("atlas-01")["path_blocked"]), "blocked follow_player keeps path_blocked == true")

	# Removing the blocking wall unblocks robot and allows navigation into grow_room
	var rm_res := build_ctrl.confirm_remove(wall_id, true)
	t.assert_true(bool(rm_res.get("ok", false)), "removing blocking partition wall succeeds")
	_force_sync_nav_map(nav)
	sim.robots.assign_task("atlas-01", "grow_room_tending", "grow_room")
	sim.step_hours(0.01)
	var x_before_unblock := atlas.global_position.x
	for _i in range(20):
		atlas.step_visual(0.1, player.global_position, wb)
	t.assert_false(bool(sim.robots.get_robot("atlas-01")["path_blocked"]), "removing wall clears path_blocked")
	t.assert_false(sim.hazards.has_hazard("robot_path_blocked_atlas-01"), "removing wall clears robot_path_blocked hazard")
	t.assert_true(atlas.global_position.x < x_before_unblock - 1.0, "unblocked robot resumes walking west toward grow_room")

	# 3) Fast-forward (+6h) reconciliation to authoritative sim_core position
	sim.robots.dock_at_workshop("atlas-01")
	var ff := sim.fast_forward(6.0, false)
	t.assert_near(float(ff.get("elapsed_hours", 0.0)), 6.0, 0.05, "+6h fast-forward completes")
	var expected_workshop: Vector3 = RobotFleetSim.ZONE_WAYPOINTS["robot_workshop"]
	t.assert_near(
		(sim.robots.get_robot("atlas-01")["position"] as Vector3).distance_to(expected_workshop),
		0.0,
		0.05,
		"sim_core moved atlas-01 to robot_workshop during +6h fast-forward"
	)
	var ff_step := atlas.step_visual(0.016, player.global_position, wb)
	t.assert_eq(str(ff_step.get("mode", "")), "fast_forward_sync", "fast-forward jump triggers authoritative reconciliation")
	t.assert_near(atlas.global_position.distance_to(expected_workshop), 0.0, 0.1, "RobotVisual3D reconciles cleanly to workshop after +6h jump")

	# 4) High-speed (> 10x) smooth interpolation toward authoritative pose without desync
	sim.clock.set_speed(60.0)
	sim.robots.assign_task("atlas-01", "grow_room_tending", "grow_room")
	sim.step_real_dt(0.5)
	var auth_mid: Vector3 = sim.robots.get_robot("atlas-01")["position"]
	var hs_step := {}
	for _i in range(15):
		hs_step = atlas.step_visual(0.1, player.global_position, wb)
	t.assert_eq(str(hs_step.get("mode", "")), "high_speed_sync", "speed_scale > 10x uses high_speed_sync mode")
	t.assert_true(atlas.global_position.distance_to(auth_mid) < 1.0, "high-speed mode smoothly converges to authoritative sim pose")

	_free_node(atlas)
	_free_node(build_ctrl)
	_free_node(player)
	_free_node(nav)
	_free_node(wb)


func _test_build_mode_controller_preview_place_move_resize_remove_and_nudge(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 15000.0

	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var nav := ChunkedNavManager.new()
	nav.auto_bake_deferred = false
	t.tree.root.add_child(nav)
	nav.setup_chunks(wb, Vector3(-40.0, -10.0, -40.0), Vector3(40.0, 6.0, 40.0))

	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()
	player.global_position = Vector3(3.0, -8.0, 2.0)

	var build_ctrl := BuildModeController.new()
	t.tree.root.add_child(build_ctrl)
	build_ctrl.setup(sim, wb, nav, player)

	var mode_events: Array[bool] = []
	var committed_events: Array[Dictionary] = []
	var selection_events: Array[String] = []
	build_ctrl.build_mode_changed.connect(func(is_on: bool) -> void: mode_events.append(is_on))
	build_ctrl.placement_committed.connect(func(res: Dictionary) -> void: committed_events.append(res))
	build_ctrl.selection_changed.connect(func(tid: String, iid: String) -> void: selection_events.append("%s:%s" % [tid, iid]))

	t.assert_false(build_ctrl.active, "BuildModeController starts inactive")
	var ghost_root := build_ctrl.get_node_or_null("GhostRoot") as Node3D
	t.assert_true(ghost_root != null and not ghost_root.visible, "GhostRoot hidden when inactive")
	t.assert_true(_assert_webgl2_material_safety(t, build_ctrl, "BuildModeController") >= 1, "GhostRoot meshes are WebGL 2 safe")

	# Toggle active & select hydro_rack_4tier
	t.assert_true(build_ctrl.toggle_active(), "toggle_active enables Build Mode")
	t.assert_true(build_ctrl.active and ghost_root.visible, "GhostRoot becomes visible when active")
	t.assert_eq(mode_events.size(), 1, "build_mode_changed emitted")
	t.assert_true(build_ctrl.select_buildable("hydro_rack_4tier"), "select_buildable(hydro_rack_4tier) succeeds")
	t.assert_false(build_ctrl.select_buildable("nonexistent_item"), "select_buildable rejects unknown id")

	# Grid snap behavior
	build_ctrl.grid_snap_enabled = true
	build_ctrl.grid_step_m = 0.5
	build_ctrl.set_ghost_pose(Vector3(5.22, -8.0, 3.74), "underground")
	t.assert_near(build_ctrl.ghost_position.x, 5.0, 1e-4, "grid snap rounds x to 0.5 m step")
	t.assert_near(build_ctrl.ghost_position.z, 3.5, 1e-4, "grid snap rounds z to 0.5 m step")
	t.assert_false(build_ctrl.toggle_grid_snap(), "toggle_grid_snap disables snapping")
	build_ctrl.set_ghost_pose(Vector3(5.22, -8.0, 3.74), "underground")
	t.assert_near(build_ctrl.ghost_position.x, 5.22, 1e-4, "freeform pose preserves exact x when snap disabled")

	# Rotate & scale clamping [0.25, 4.0]
	build_ctrl.rotate_ghost(PI * 0.5)
	t.assert_near(build_ctrl.ghost_rotation_y, PI * 0.5, 1e-4, "rotate_ghost updates ghost_rotation_y")
	build_ctrl.scale_ghost(Vector3(10.0, -5.0, 0.5))
	t.assert_near(build_ctrl.ghost_scale.x, 4.0, 1e-4, "scale_ghost clamps upper bound to 4.0")
	t.assert_near(build_ctrl.ghost_scale.y, 0.25, 1e-4, "scale_ghost clamps lower bound to 0.25")
	t.assert_near(build_ctrl.ghost_scale.z, 1.5, 1e-4, "scale_ghost applies in-range delta")
	build_ctrl.select_buildable("hydro_rack_4tier")  # resets scale to 1,1,1
	build_ctrl.ghost_rotation_y = 0.0

	# Preview info: valid emerald vs level invalid red vs unaffordable red
	build_ctrl.set_ghost_pose(Vector3(-4.0, -8.0, 2.0), "underground")
	var valid_preview := build_ctrl.get_preview_info()
	t.assert_near(float(valid_preview.get("cost_usd", 0.0)), 680.0, 0.01, "preview reports $680 cost for hydro_rack_4tier")
	t.assert_true(bool(valid_preview.get("affordable", false)), "preview reports affordable")
	t.assert_true(bool(valid_preview.get("level_valid", false)), "preview reports underground valid for hydro_rack_4tier")
	t.assert_gt(float(valid_preview.get("power_kw_delta", 0.0)), 0.0, "preview reports positive power delta for hydro rack")
	t.assert_true(int(valid_preview.get("dirty_chunk_count", 0)) >= 1, "preview reports dirty chunk count")
	t.assert_eq(str(valid_preview.get("ghost_tint", "")), "emerald", "clear affordable preview tint is emerald")

	# Surface-only solar panel underground -> level_valid == false, red tint
	build_ctrl.select_buildable("solar_panel_row_5kw")
	var wrong_lvl := build_ctrl.get_preview_info()
	t.assert_false(bool(wrong_lvl.get("level_valid", true)), "solar_panel_row_5kw invalid underground")
	t.assert_eq(str(wrong_lvl.get("ghost_tint", "")), "red", "invalid level preview tint is red")
	build_ctrl.set_ghost_pose(Vector3(4.0, 0.0, -16.0), "surface")
	var surf_ok := build_ctrl.get_preview_info()
	t.assert_true(bool(surf_ok.get("level_valid", false)), "solar_panel_row_5kw valid on surface")
	t.assert_true(float(surf_ok.get("power_kw_delta", 0.0)) < 0.0, "solar panel preview reports negative (generation) power delta")

	# Unaffordable -> red tint
	sim.economy.cash_usd = 50.0
	var poor_prev := build_ctrl.get_preview_info()
	t.assert_false(bool(poor_prev.get("affordable", true)), "preview reports unaffordable when cash insufficient")
	t.assert_eq(str(poor_prev.get("ghost_tint", "")), "red", "unaffordable preview tint is red")
	sim.economy.cash_usd = 15000.0

	# Doorway blocking preview warns corridor_narrow_or_blocked with amber tint
	build_ctrl.select_buildable("partition_wall_4m")
	build_ctrl.grid_snap_enabled = false
	build_ctrl.set_ghost_pose(Vector3(-9.0, -8.0, 0.0), "underground")
	build_ctrl.ghost_rotation_y = PI * 0.5
	var corridor_prev := build_ctrl.get_preview_info()
	t.assert_contains(corridor_prev.get("warnings", []), "corridor_narrow_or_blocked", "preview warns when blocking atrium_grow_room doorway")
	t.assert_eq(str(corridor_prev.get("ghost_tint", "")), "amber", "corridor warning shifts preview tint to amber")

	# Build Mode hotkey isolation when UI captures input (Review Focus #5 seam)
	player.set_ui_captures_input(true)
	var rot_before := build_ctrl.ghost_rotation_y
	var r_ev := InputEventKey.new()
	r_ev.physical_keycode = KEY_R
	r_ev.pressed = true
	t.assert_false(build_ctrl.handle_build_input(r_ev), "UI input capture blocks Build Mode R hotkey")
	t.assert_near(build_ctrl.ghost_rotation_y, rot_before, 1e-4, "ghost rotation unchanged while UI focused")
	player.set_ui_captures_input(false)
	t.assert_true(build_ctrl.handle_build_input(r_ev), "Build Mode R hotkey works when UI unfocused")
	t.assert_true(not is_equal_approx(build_ctrl.ghost_rotation_y, rot_before), "Build Mode R hotkey rotates ghost")
	build_ctrl.ghost_rotation_y = 0.0

	# Review Focus #2: Place hydro_rack_4tier directly on player_pos -> warning + player nudge + dirty-chunk-only rebake!
	build_ctrl.select_buildable("hydro_rack_4tier")
	build_ctrl.set_ghost_pose(player.global_position, "underground")
	var overlap_preview := build_ctrl.get_preview_info()
	t.assert_contains(overlap_preview.get("warnings", []), "player_overlap_nudged", "preview warns about player overlap")
	t.assert_eq(str(overlap_preview.get("ghost_tint", "")), "amber", "overlap warning shifts ghost tint to amber")

	var player_pos_before := player.global_position
	nav.rebaked_chunk_count = 0
	var place_res := build_ctrl.confirm_place(true)
	t.assert_true(bool(place_res.get("ok", false)), "confirm_place succeeds")
	var iid := str(place_res.get("instance_id", ""))
	t.assert_eq(sim.layout.items.size(), 1, "layout.items count incremented to 1")
	t.assert_true(wb.get_dynamic_buildable_node(iid) != null, "WorldBuilder spawned dynamic buildable 3D node")
	t.assert_contains(place_res.get("warnings", []), "player_overlap_nudged", "placement emits player_overlap_nudged warning")
	var nudge: Vector3 = place_res.get("player_nudge", Vector3.ZERO)
	t.assert_gt(nudge.length(), 0.2, "placement returns non-zero player_nudge vector")
	t.assert_gt(player.global_position.distance_to(player_pos_before), 0.2, "BuildModeController applies player nudge cleanly")
	var expected_dirty: Array = place_res.get("dirty_chunks", [])
	t.assert_eq(nav.rebaked_chunk_count, expected_dirty.size(), "ChunkedNavManager rebaked ONLY dirty chunks")
	t.assert_true(nav.rebaked_chunk_count < nav.get_chunk_count(), "rebaked count strictly smaller than full 36-chunk map")
	t.assert_eq(nav.last_rebaked_chunks, expected_dirty, "last_rebaked_chunks matches dirty_chunks exactly")
	t.assert_eq(committed_events.size(), 1, "placement_committed signal emitted")

	# Move & resize existing item across chunk boundary -> rebakes ONLY old + new chunks
	t.assert_true(build_ctrl.select_existing_item(iid), "select_existing_item selects placed item")
	t.assert_eq(build_ctrl.selected_instance_id, iid, "selected_instance_id updated")
	nav.rebaked_chunk_count = 0
	var move_res := build_ctrl.confirm_move_or_resize(iid, Vector3(-3.0, -8.0, 2.0), PI * 0.25, Vector3(1.5, 1.0, 1.0), true)
	t.assert_true(bool(move_res.get("ok", false)), "confirm_move_or_resize succeeds")
	var moved_node := wb.get_dynamic_buildable_node(iid)
	t.assert_true(moved_node != null, "moved dynamic node still exists")
	if moved_node != null:
		t.assert_near(moved_node.position.x, -3.0, 0.01, "dynamic node moved to x = -3.0")
		t.assert_near(moved_node.rotation.y, PI * 0.25, 0.01, "dynamic node rotated to PI/4")
	var move_dirty: Array = move_res.get("dirty_chunks", [])
	t.assert_contains(move_dirty, "0_0", "move dirtied source chunk 0_0")
	t.assert_contains(move_dirty, "-1_0", "move dirtied destination chunk -1_0")
	t.assert_eq(nav.rebaked_chunk_count, move_dirty.size(), "move rebaked ONLY union of old and new dirty chunks")

	# Remove existing item -> removes 3D node & rebakes ONLY its chunk
	nav.rebaked_chunk_count = 0
	var remove_res := build_ctrl.confirm_remove(iid, true)
	t.assert_true(bool(remove_res.get("ok", false)), "confirm_remove succeeds")
	t.assert_eq(sim.layout.items.size(), 0, "layout.items empty after remove")
	t.assert_true(wb.get_dynamic_buildable_node(iid) == null, "WorldBuilder removed dynamic 3D node")
	t.assert_eq(build_ctrl.selected_instance_id, "", "removing selected item clears selected_instance_id")
	t.assert_eq(nav.rebaked_chunk_count, (remove_res.get("dirty_chunks", []) as Array).size(), "remove rebaked ONLY vacated chunk")
	t.assert_true(selection_events.size() >= 2, "selection_changed emitted on catalog & item selection")

	_free_node(build_ctrl)
	_free_node(player)
	_free_node(nav)
	_free_node(wb)


func _test_consequence_vfx_leds_canopy_humidity_storm_and_beacons(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.clock.sim_hours = 12.0  # noon so grow lights & sun are active

	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var vfx := ConsequenceVfx.new()
	t.tree.root.add_child(vfx)
	vfx.setup(sim, wb)

	# 1) Baseline healthy noon state
	var base := vfx.update_from_sim(0.016)
	t.assert_gt(float(base.get("led_energy", 0.0)), 1.5, "noon healthy grow LEDs energized")
	t.assert_false(bool(base.get("blackout_active", true)), "baseline blackout_active == false")
	t.assert_false(bool(base.get("storm_rain_active", true)), "clear weather storm_rain_active == false")
	t.assert_near(float(base.get("rain_intensity", 1.0)), 0.0, 1e-4, "clear weather rain_intensity == 0")
	t.assert_true((base.get("active_beacon_zones", {}) as Dictionary).is_empty(), "baseline has no active hazard beacons")
	var healthy_col: Color = wb.plant_canopy_material.albedo_color
	t.assert_gt(healthy_col.g, healthy_col.r, "healthy canopy albedo is predominantly green")
	var base_fog := float(base.get("humidity_fog_density", 0.0))
	var base_sun := wb.get_sun_light().light_energy

	# WebGL 2 safety for ConsequenceVfx nodes (GrowHumidityHaze & RainMultiMesh)
	t.assert_true(_assert_webgl2_material_safety(t, wb, "WorldBuilder+VFX") >= 0, "WorldBuilder+VFX meshes are WebGL 2 safe")
	t.assert_true(_assert_webgl2_material_safety(t, vfx, "ConsequenceVfx") >= 0, "ConsequenceVfx meshes are WebGL 2 safe")

	# 2) Grow LED scaling with PPFD + blackout dimming + dark-hour dimming
	sim.hydro.ppfd_umol = 950.0
	var high_ppfd := vfx.update_from_sim(0.016)
	t.assert_gt(float(high_ppfd.get("led_energy", 0.0)), float(base.get("led_energy", 0.0)) + 0.5, "higher PPFD increases grow LED emission")
	t.assert_near(wb.grow_led_material.emission_energy_multiplier, float(high_ppfd.get("led_energy", 0.0)), 0.05, "grow_led_material reflects led_energy")

	sim.power_water.breaker_tripped = true
	var blackout := vfx.update_from_sim(0.016)
	t.assert_true(bool(blackout.get("blackout_active", false)), "breaker trip triggers blackout_active")
	t.assert_true(float(blackout.get("led_energy", 9.0)) < 0.05, "blackout kills grow LED emission")
	t.assert_true(wb.grow_led_material.emission_energy_multiplier < 0.05, "grow_led_material dimmed on blackout")

	sim.power_water.reset_breaker(sim.hazards)
	sim.hydro.ppfd_umol = 350.0
	sim.clock.sim_hours = 2.0  # 02:00 AM outside 06:00-22:00 photoperiod
	var dark_h := vfx.update_from_sim(0.016)
	t.assert_true(float(dark_h.get("led_energy", 9.0)) < 0.2, "scheduled dark hours dim grow LEDs")
	sim.clock.sim_hours = 12.0

	# 3) Plant canopy material shifts across healthy -> stressed -> wilted -> burned
	sim.hydro.visual_tint_state = "stressed"
	vfx.update_from_sim(0.016)
	var stressed_col: Color = wb.plant_canopy_material.albedo_color
	t.assert_true(stressed_col != healthy_col, "stressed canopy color differs from healthy")

	sim.hydro.visual_tint_state = "wilted"
	vfx.update_from_sim(0.016)
	var wilted_col: Color = wb.plant_canopy_material.albedo_color
	t.assert_true(wilted_col != stressed_col and wilted_col != healthy_col, "wilted canopy color distinct")

	sim.hydro.visual_tint_state = "burned"
	var burned_summary := vfx.update_from_sim(0.016)
	var burned_col: Color = wb.plant_canopy_material.albedo_color
	t.assert_gt(burned_col.r, burned_col.g, "burned canopy shifts from green to scorched brown-orange (r > g)")
	t.assert_eq(burned_summary.get("canopy_color", Color.BLACK), burned_col, "summary reports canopy_color")
	sim.hydro.visual_tint_state = "healthy"

	# 4) Grow-room humidity haze & fog density scaling when actual_rh_pct > 78%
	var haze_node := vfx.get_humidity_haze_node()
	t.assert_true(haze_node != null, "GrowHumidityHaze node exists")
	if haze_node != null:
		t.assert_false(haze_node.visible, "GrowHumidityHaze hidden at normal 62% RH")
	sim.hydro.actual_rh_pct = 92.0
	var humid := vfx.update_from_sim(0.016)
	t.assert_gt(float(humid.get("humidity_fog_density", 0.0)), base_fog + 0.005, "high RH increases fog density")
	if haze_node != null:
		t.assert_true(haze_node.visible, "GrowHumidityHaze visible when actual_rh_pct > 78%")
	sim.hydro.actual_rh_pct = 62.0
	vfx.update_from_sim(0.016)
	if haze_node != null:
		t.assert_false(haze_node.visible, "GrowHumidityHaze hides when RH returns to normal")

	# 5) Surface storm rain MultiMesh + SunLight dimming
	var rain_node := vfx.get_rain_multimesh_node()
	t.assert_true(rain_node != null, "RainMultiMesh node exists")
	if rain_node != null:
		t.assert_false(rain_node.visible, "RainMultiMesh hidden in clear weather")
	sim.weather.set_regime("hurricane_squall")
	var storm1 := vfx.update_from_sim(0.05)
	t.assert_true(bool(storm1.get("storm_rain_active", false)), "hurricane_squall activates storm rain")
	t.assert_near(float(storm1.get("rain_intensity", 0.0)), 1.0, 0.01, "hurricane_squall rain_intensity == 1.0")
	t.assert_true(wb.get_sun_light().light_energy < base_sun * 0.5, "hurricane_squall dims surface SunLight")
	if rain_node != null:
		t.assert_true(rain_node.visible, "RainMultiMesh visible during storm")
		var drop0_y1 := vfx.get_rain_drop_position(0).y
		var anim_steps_before := vfx.rain_anim_step_count
		vfx.update_from_sim(0.1)
		var drop0_y2 := vfx.get_rain_drop_position(0).y
		t.assert_true(not is_equal_approx(drop0_y1, drop0_y2), "storm raindrops animate across updates")
		t.assert_gt(float(vfx.rain_anim_step_count), float(anim_steps_before), "rain_anim_step_count increments during storm")
	sim.weather.set_regime("clear")
	vfx.update_from_sim(0.016)
	if rain_node != null:
		t.assert_false(rain_node.visible, "RainMultiMesh hides when weather clears")

	# 6) Per-zone hazard beacons (calm vs pulsing amber vs fast-pulsing red + zone aliases)
	sim.hazards.raise_hazard("test_red_grow", "red", "grow_room", "Critical crop burn", 12.0)
	sim.hazards.raise_hazard("test_amber_drone", "amber", "drone_lab", "Nozzle wear", 12.0)
	sim.hazards.raise_hazard("test_amber_bio", "amber", "bio_lab", "Low peptides", 12.0)
	var haz_res := vfx.update_from_sim(0.05)
	var active_zones: Dictionary = haz_res.get("active_beacon_zones", {})
	t.assert_eq(str(active_zones.get("grow_room", "")), "red", "grow_room beacon flagged red")
	t.assert_eq(str(active_zones.get("drone_lab", "")), "amber", "drone_lab beacon flagged amber")
	t.assert_eq(str(active_zones.get("bio_wing", "")), "amber", "bio_lab alias maps cleanly to bio_wing beacon")
	t.assert_false(active_zones.has("robot_workshop"), "unaffected robot_workshop beacon remains calm")

	var grow_beacon: StandardMaterial3D = wb.hazard_beacon_materials["grow_room"]
	var drone_beacon: StandardMaterial3D = wb.hazard_beacon_materials["drone_lab"]
	var work_beacon: StandardMaterial3D = wb.hazard_beacon_materials["robot_workshop"]
	t.assert_true(grow_beacon.emission.r > 0.85 and grow_beacon.emission.g < 0.25, "red beacon emits red")
	t.assert_gt(grow_beacon.emission_energy_multiplier, 1.8, "red beacon high emission energy")
	t.assert_true(drone_beacon.emission.r > 0.85 and drone_beacon.emission.g > 0.45, "amber beacon emits amber")
	t.assert_gt(drone_beacon.emission_energy_multiplier, 1.0, "amber beacon elevated emission energy")
	t.assert_true(work_beacon.emission_energy_multiplier <= 0.35, "calm beacon remains dim")

	var red_e1 := grow_beacon.emission_energy_multiplier
	vfx.update_from_sim(0.12)
	var red_e2 := grow_beacon.emission_energy_multiplier
	t.assert_true(not is_equal_approx(red_e1, red_e2), "red hazard beacon pulses over time")

	sim.hazards.clear_all()
	var calm_res := vfx.update_from_sim(0.016)
	t.assert_true((calm_res.get("active_beacon_zones", {}) as Dictionary).is_empty(), "clearing hazards clears active beacons")
	t.assert_true(grow_beacon.emission_energy_multiplier <= 0.35, "grow_room beacon returns to calm dim glow")

	_free_node(vfx)
	_free_node(wb)


func _test_fix_round_1_regressions(t: TestHarness) -> void:
	# ------------------------------------------------------------------
	# 1) Critical #1: Cross-level shaft state machine (ascent, descent,
	#    no y = -1.95 gravity drop, solid hatch exit, NavMesh approach)
	# ------------------------------------------------------------------
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 25000.0

	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var nav := ChunkedNavManager.new()
	nav.auto_bake_deferred = false
	t.tree.root.add_child(nav)
	nav.setup_chunks(wb, Vector3(-40.0, -10.0, -40.0), Vector3(40.0, 6.0, 40.0))
	nav.mark_chunks_dirty(["-2_-1", "-1_-1", "0_-1", "-2_0", "-1_0", "0_0", "1_0"])
	nav.rebake_dirty_chunks(true)
	_force_sync_nav_map(nav)

	var player := SpyNudgePlayer.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()
	player.global_position = Vector3(5.0, -8.0, 2.0)

	var build_ctrl := BuildModeController.new()
	t.tree.root.add_child(build_ctrl)
	build_ctrl.setup(sim, wb, nav, player)

	var atlas := RobotVisual3D.new()
	t.tree.root.add_child(atlas)
	atlas.setup("atlas-01", sim)

	# 1a) Mid-room NavMesh enclosure must block cross-level shaft approach!
	atlas.global_position = Vector3(2.0, -8.0, 2.0)
	sim.robots.sync_robot_pose("atlas-01", Vector3(2.0, -8.0, 2.0), "central_atrium")
	build_ctrl.set_active(true)
	build_ctrl.select_buildable("partition_wall_4m")
	build_ctrl.grid_snap_enabled = false
	var cage_ids: Array[String] = []
	for wspec in [
		{"pos": Vector3(2.0, -8.0, 0.0), "rot": 0.0},
		{"pos": Vector3(2.0, -8.0, 4.0), "rot": 0.0},
		{"pos": Vector3(0.0, -8.0, 2.0), "rot": PI * 0.5},
		{"pos": Vector3(4.0, -8.0, 2.0), "rot": PI * 0.5},
	]:
		build_ctrl.set_ghost_pose(wspec["pos"], "underground")
		build_ctrl.ghost_rotation_y = float(wspec["rot"])
		var wr := build_ctrl.confirm_place(true)
		t.assert_true(bool(wr.get("ok", false)), "cross-level cage wall placed")
		cage_ids.append(str(wr["instance_id"]))

	sim.robots.assign_task("atlas-01", "animal_training", "animal_pen")
	var caged_res := {}
	for _i in range(10):
		caged_res = atlas.step_visual(0.1, player.global_position, wb)
	t.assert_true(atlas.last_nav_blocked, "cross-level shaft approach respects mid-room NavMesh enclosure")
	t.assert_eq(str(caged_res.get("mode", "")), "blocked", "NavMesh-caged robot halts before reaching shaft")
	t.assert_true(atlas.global_position.y < -7.5, "NavMesh-caged robot never climbs shaft while enclosed")
	for cid in cage_ids:
		build_ctrl.confirm_remove(cid, true)

	# 1b) Full underground (grow_room) -> surface (animal_pen) transit past y = -1.95 onto solid ground
	sim.robots.set_robot_zone("atlas-01", "grow_room")
	atlas.reconcile_to_sim()
	sim.robots.assign_task("atlas-01", "animal_training", "animal_pen")
	var saw_approach := false
	var saw_vertical_past_minus_2 := false
	var saw_exit := false
	var exited_onto_solid_north := false
	var prev_vertical_y := -999.0
	var vertical_dropped := false
	for _i in range(420):
		var sr := atlas.step_visual(0.1, player.global_position, wb)
		var m := str(sr.get("mode", ""))
		if m == "shaft_approach":
			saw_approach = true
		elif m == "shaft_vertical":
			if atlas.global_position.y > -2.0 and atlas.global_position.y < -0.2:
				saw_vertical_past_minus_2 = true
				t.assert_eq(atlas.get_shaft_phase(), "vertical", "shaft remains in vertical phase past y = -1.95")
			if prev_vertical_y > -500.0 and atlas.global_position.y < prev_vertical_y - 1e-4:
				vertical_dropped = true
			prev_vertical_y = atlas.global_position.y
		elif m == "shaft_exit":
			saw_exit = true
			if atlas.get_shaft_phase().is_empty():
				exited_onto_solid_north = (atlas.global_position.y >= -0.05 and atlas.global_position.z <= 6.4)
		elif m == "arrived":
			break
	t.assert_true(saw_approach, "cross-level ascent executes shaft_approach phase")
	t.assert_true(saw_vertical_past_minus_2, "cross-level ascent passes through y in (-2.0, -0.2) in vertical phase")
	t.assert_false(vertical_dropped, "ascending robot never drops back down shaft (no yo-yo)")
	t.assert_true(saw_exit and exited_onto_solid_north, "ascending robot exits onto solid north surface floor (z <= 6.4)")
	var pen_wp: Vector3 = RobotFleetSim.ZONE_WAYPOINTS["animal_pen"]
	t.assert_true(atlas.global_position.distance_to(pen_wp) <= 1.2, "ascending robot arrives at surface animal_pen (dist=%.2f)" % atlas.global_position.distance_to(pen_wp))

	# 1c) Surface (animal_pen) -> underground (grow_room) descent via shaft state machine
	sim.robots.assign_task("atlas-01", "grow_room_tending", "grow_room")
	var saw_desc_vertical := false
	for _i in range(420):
		var dr := atlas.step_visual(0.1, player.global_position, wb)
		if str(dr.get("mode", "")) == "shaft_vertical":
			saw_desc_vertical = true
		if str(dr.get("mode", "")) == "arrived":
			break
	t.assert_true(saw_desc_vertical, "surface -> underground descent executes shaft_vertical phase")
	var grow_wp: Vector3 = RobotFleetSim.ZONE_WAYPOINTS["grow_room"]
	t.assert_true(atlas.global_position.distance_to(grow_wp) <= 1.2, "descending robot arrives in underground grow_room (dist=%.2f)" % atlas.global_position.distance_to(grow_wp))

	# 1d) Surface yard safe parking avoids open (0, 0, 8) hatch cutout
	sim.robots.set_robot_zone("atlas-01", "surface_yard")
	atlas.reconcile_to_sim()
	t.assert_true(atlas.global_position.z <= 6.2 and atlas.global_position.y >= -0.05, "surface_yard safe pose lands on solid ground outside hatch hole")

	# ------------------------------------------------------------------
	# 2) Important #1: Clear path_blocked on idle, clear stale saved
	#    visual block on fresh RobotVisual3D, backwards time-jump & reconcile
	# ------------------------------------------------------------------
	sim.robots.set_robot_zone("atlas-01", "central_atrium")
	atlas.reconcile_to_sim()
	build_ctrl.select_buildable("partition_wall_4m")
	build_ctrl.grid_snap_enabled = false
	build_ctrl.set_ghost_pose(Vector3(-9.0, -8.0, 0.0), "underground")
	build_ctrl.ghost_rotation_y = PI * 0.5
	var bw_res := build_ctrl.confirm_place(true)
	var bw_id := str(bw_res["instance_id"])
	sim.robots.assign_task("atlas-01", "grow_room_tending", "grow_room")
	atlas.step_visual(0.1, player.global_position, wb)
	t.assert_true(bool(sim.robots.get_robot("atlas-01")["path_blocked"]), "doorway wall marks path_blocked")
	t.assert_true(sim.hazards.has_hazard("robot_path_blocked_atlas-01"), "doorway wall raises path_blocked hazard")

	# Command stay/idle -> must clear path_blocked and hazard!
	sim.robots.command_stay("atlas-01")
	atlas.step_visual(0.1, player.global_position, wb)
	t.assert_false(bool(sim.robots.get_robot("atlas-01")["path_blocked"]), "idle/stay clears stale path_blocked state")
	t.assert_false(sim.hazards.has_hazard("robot_path_blocked_atlas-01"), "idle/stay clears stale path_blocked hazard")

	# Remove wall, inject stale saved visual block, and instantiate a FRESH RobotVisual3D (Load Save scenario)
	build_ctrl.confirm_remove(bw_id, true)
	sim.robots.assign_task("atlas-01", "grow_room_tending", "grow_room")
	sim.robots.set_robot_path_blocked("atlas-01", true, "navigation mesh path unreachable to grow_room", sim.hazards, sim.clock.sim_hours)
	var fresh_atlas := RobotVisual3D.new()
	t.tree.root.add_child(fresh_atlas)
	fresh_atlas.setup("atlas-01", sim)
	var x_fresh_start := fresh_atlas.global_position.x
	for _i in range(12):
		fresh_atlas.step_visual(0.1, player.global_position, wb)
	t.assert_false(bool(sim.robots.get_robot("atlas-01")["path_blocked"]), "fresh RobotVisual3D clears stale saved visual path_blocked when NavMesh is clear")
	t.assert_false(sim.hazards.has_hazard("robot_path_blocked_atlas-01"), "fresh RobotVisual3D clears stale saved hazard")
	t.assert_true(fresh_atlas.global_position.x < x_fresh_start - 0.5, "fresh RobotVisual3D walks west after clearing stale saved block")

	# Backwards sim_hours jump (loading an earlier save) + explicit reconcile_to_sim()
	sim.clock.sim_hours = 14.0
	fresh_atlas.step_visual(0.016, player.global_position, wb)
	sim.clock.sim_hours = 2.0
	sim.robots.set_robot_zone("atlas-01", "robot_workshop")
	var back_step := fresh_atlas.step_visual(0.016, player.global_position, wb)
	t.assert_eq(str(back_step.get("mode", "")), "fast_forward_sync", "backwards sim_hours jump reconciles robot pose")
	t.assert_near(fresh_atlas.global_position.distance_to(RobotFleetSim.ZONE_WAYPOINTS["robot_workshop"]), 0.0, 0.1, "backwards time jump snaps robot to saved workshop pose")

	sim.robots.set_robot_zone("atlas-01", "bio_wing")
	var rec_step := fresh_atlas.reconcile_to_sim()
	t.assert_eq(str(rec_step.get("mode", "")), "reconciled", "reconcile_to_sim reports reconciled mode")
	t.assert_near(fresh_atlas.global_position.distance_to(RobotFleetSim.ZONE_WAYPOINTS["bio_wing"]), 0.0, 0.1, "reconcile_to_sim snaps robot cleanly to authoritative pose")
	_free_node(fresh_atlas)

	# ------------------------------------------------------------------
	# 3) Important #2: BuildModeController cross-level move rejection,
	#    set_active(false) clears selection, and player nudge BEFORE sync
	# ------------------------------------------------------------------
	player.wb_ref = wb
	player.layout_ref = sim.layout
	player.global_position = Vector3(3.0, -8.0, 2.0)
	player.watched_item_count_before = sim.layout.items.size()
	player.nudge_called = false
	player.new_collider_existed_during_nudge = true

	build_ctrl.set_active(true)
	build_ctrl.select_buildable("hydro_rack_4tier")
	build_ctrl.set_ghost_pose(player.global_position, "underground")
	var np_res := build_ctrl.confirm_place(true)
	t.assert_true(bool(np_res.get("ok", false)), "nudge ordering test placement succeeds")
	var rack_id := str(np_res["instance_id"])
	t.assert_true(player.nudge_called, "player.apply_nudge invoked on overlap placement")
	t.assert_false(player.new_collider_existed_during_nudge, "player.apply_nudge runs BEFORE WorldBuilder spawns new solid collider")

	# Cross-level move must be rejected with level_not_allowed and previewed red
	t.assert_true(build_ctrl.select_existing_item(rack_id), "select placed underground rack")
	build_ctrl.set_ghost_pose(Vector3(3.0, 0.0, 2.0), "surface")
	var bad_move_prev := build_ctrl.get_preview_info()
	t.assert_false(bool(bad_move_prev.get("level_valid", true)), "cross-level reposition preview marks level_valid == false")
	t.assert_eq(str(bad_move_prev.get("ghost_tint", "")), "red", "cross-level reposition preview tint is red")
	var bad_move := build_ctrl.confirm_move_or_resize(rack_id, Vector3(3.0, 0.0, 2.0), 0.0, Vector3.ONE, true)
	t.assert_false(bool(bad_move.get("ok", true)), "confirm_move_or_resize rejects cross-level teleport")
	t.assert_eq(str(bad_move.get("reason", "")), "level_not_allowed", "cross-level rejection reason == level_not_allowed")
	t.assert_near((sim.layout.items[rack_id]["position"] as Vector3).y, -8.0, 0.05, "rejected cross-level move preserves underground position")

	# Closing Build Mode clears stale selected_instance_id
	build_ctrl.set_active(false)
	t.assert_eq(build_ctrl.selected_instance_id, "", "set_active(false) clears stale selected_instance_id")
	build_ctrl.confirm_remove(rack_id, true)

	# ------------------------------------------------------------------
	# 4) Important #3: ConsequenceVfx recovers after WorldBuilder rebuild
	# ------------------------------------------------------------------
	var vfx := ConsequenceVfx.new()
	t.tree.root.add_child(vfx)
	vfx.setup(sim, wb)
	vfx.update_from_sim(0.016)
	var old_haze := vfx.get_humidity_haze_node()
	var old_rain := vfx.get_rain_multimesh_node()
	t.assert_true(old_haze != null and old_rain != null, "ConsequenceVfx initializes haze and rain nodes")

	# Rebuild WorldBuilder (clears old GrowRoom & SurfaceParcel roots!)
	wb.build_initial_campus(sim.layout)
	sim.hydro.actual_rh_pct = 94.0
	sim.weather.set_regime("hurricane_squall")
	var rec_vfx := vfx.update_from_sim(0.05)
	var new_haze := vfx.get_humidity_haze_node()
	var new_rain := vfx.get_rain_multimesh_node()
	t.assert_true(new_haze != null and is_instance_valid(new_haze) and not new_haze.is_queued_for_deletion(), "ConsequenceVfx rebuilds valid GrowHumidityHaze after WorldBuilder rebuild")
	t.assert_true(new_rain != null and is_instance_valid(new_rain) and not new_rain.is_queued_for_deletion(), "ConsequenceVfx rebuilds valid RainMultiMesh after WorldBuilder rebuild")
	t.assert_true(new_haze != old_haze and new_haze.get_parent() == wb.get_grow_room_root(), "rebuilt GrowHumidityHaze attached to new grow_room root")
	t.assert_true(new_rain != old_rain and new_rain.get_parent() == wb.get_surface_root(), "rebuilt RainMultiMesh attached to new surface root")
	t.assert_true(new_haze.visible and new_rain.visible and bool(rec_vfx.get("storm_rain_active", false)), "rebuilt VFX nodes immediately respond to high RH and storm state")

	_free_node(vfx)
	_free_node(atlas)
	_free_node(build_ctrl)
	_free_node(player)
	_free_node(nav)
	_free_node(wb)


func _force_sync_nav_map(nav: ChunkedNavManager) -> void:
	var reg := nav.get_chunk_region("0_0")
	if reg == null or not reg.is_inside_tree():
		return
	var map_rid := reg.get_navigation_map()
	var prev_async := NavigationServer3D.map_get_use_async_iterations(map_rid)
	NavigationServer3D.map_set_use_async_iterations(map_rid, false)
	NavigationServer3D.map_force_update(map_rid)
	NavigationServer3D.map_set_use_async_iterations(map_rid, prev_async)


func _assert_webgl2_material_safety(t: TestHarness, root: Node, label: String) -> int:
	var count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh is PrimitiveMesh:
				var mat := mi.get_active_material(0)
				if mat is StandardMaterial3D:
					t.assert_false(
						(mat as StandardMaterial3D).vertex_color_use_as_albedo,
						"%s primitive mesh %s must not enable vertex_color_use_as_albedo" % [label, mi.name]
					)
					count += 1
		elif cur is MultiMeshInstance3D:
			var mmi := cur as MultiMeshInstance3D
			if mmi.multimesh != null and mmi.multimesh.mesh is PrimitiveMesh:
				var mat := mmi.material_override
				if mat is StandardMaterial3D:
					t.assert_false(
						(mat as StandardMaterial3D).vertex_color_use_as_albedo,
						"%s MultiMesh primitive %s must not enable vertex_color_use_as_albedo" % [label, mmi.name]
					)
					count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return count


func _mesh_box_size(mi: MeshInstance3D) -> Vector3:
	if mi == null:
		return Vector3.ZERO
	if mi.mesh is BoxMesh:
		return (mi.mesh as BoxMesh).size * mi.scale
	if mi.mesh != null:
		return mi.mesh.get_aabb().size * mi.scale
	return Vector3.ZERO


func _mesh_box_volume(mi: MeshInstance3D) -> float:
	var s := _mesh_box_size(mi)
	return s.x * s.y * s.z


func _mesh_albedo(mi: MeshInstance3D) -> Color:
	if mi == null:
		return Color.BLACK
	var mat := mi.material_override
	if mat is StandardMaterial3D:
		return (mat as StandardMaterial3D).albedo_color
	return Color.BLACK


func _free_node(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()
