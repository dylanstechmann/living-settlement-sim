extends RefCounted


func run(t: TestHarness) -> void:
	_test_anthro_rig_pigments_and_work_animations(t)
	_test_station_waypoints_bounds_and_obstacle_clearance(t)
	_test_robot_visual_3d_station_walking_badges_and_pigments(t)
	_test_hud_workshop_schedule_pigments_experiments_and_js_hooks(t)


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


func _force_sync_nav_map(nav: ChunkedNavManager) -> void:
	if nav == null or not nav.is_inside_tree():
		return
	var reg := nav.get_chunk_region("0_0")
	if reg == null or not reg.is_inside_tree():
		return
	var map_rid := reg.get_navigation_map()
	if not map_rid.is_valid():
		return
	var prev_async := NavigationServer3D.map_get_use_async_iterations(map_rid)
	NavigationServer3D.map_set_use_async_iterations(map_rid, false)
	NavigationServer3D.map_force_update(map_rid)
	NavigationServer3D.map_set_use_async_iterations(map_rid, prev_async)


func _test_anthro_rig_pigments_and_work_animations(t: TestHarness) -> void:
	var rig := AnthroRig.new()
	t.tree.root.add_child(rig)
	t.assert_true(rig.setup("high", "all"), "AnthroRig.setup succeeds")

	# Default pigment state and getters
	t.assert_eq(rig.get_iris_pigment(), RobotFleetSim.DEFAULT_IRIS_PIGMENT, "default iris pigment is cyan_sensor")
	t.assert_eq(rig.get_hair_pigment(), RobotFleetSim.DEFAULT_HAIR_PIGMENT, "default hair pigment is obsidian_black")
	t.assert_true(rig.get_iris_material() != null, "get_iris_material() returns skull sensor material")
	t.assert_eq(rig.get_iris_material(), rig.get_skull_sensor_material(), "get_iris_material() shares isolated skull sensor material")
	t.assert_false(rig.is_bioprinted_iris_active(), "bioprinted iris inactive when uncovered")

	# Reject invalid pigment strings cleanly without mutating state
	for bad_pair in [
		["laser_red", "obsidian_black"],
		["amber_hazel", "neon_pink"],
		["", "obsidian_black"],
		["emerald_green", ""],
		["invalid_eye", "invalid_hair"],
	]:
		var bad_res := rig.set_bioprinted_pigments(str(bad_pair[0]), str(bad_pair[1]))
		t.assert_false(bool(bad_res.get("ok", true)), "rejects invalid pigment pair %s" % str(bad_pair))
		t.assert_eq(str(bad_res.get("reason", "")), "invalid_pigment", "invalid pigment reason == invalid_pigment")
		t.assert_eq(rig.get_iris_pigment(), RobotFleetSim.DEFAULT_IRIS_PIGMENT, "invalid pigment does not mutate iris")
		t.assert_eq(rig.get_hair_pigment(), RobotFleetSim.DEFAULT_HAIR_PIGMENT, "invalid pigment does not mutate hair")

	# Equip bioprinted_skin with high perfusion & follicle density and test all 5 iris x 5 hair pigments
	var skin_res := rig.set_covering_layer("bioprinted_skin", 0.65, {
		"vascular_perfusion_pct": 94.0,
		"cell_viability_pct": 95.0,
		"hair_follicle_density_per_cm2": 135.0,
	})
	t.assert_true(bool(skin_res.get("ok", false)), "equip bioprinted_skin succeeds")
	t.assert_true(rig.is_bioprinted_iris_active(), "bioprinted iris active when wearing bioprinted_skin")
	var nodes_after_skin := _count_all_nodes(rig)

	var seen_hair_cols: Array[Color] = []
	for hi in range(RobotFleetSim.VALID_HAIR_PIGMENTS.size()):
		var hp := RobotFleetSim.VALID_HAIR_PIGMENTS[hi]
		var ip := RobotFleetSim.VALID_IRIS_PIGMENTS[hi]
		var pres := rig.set_bioprinted_pigments(ip, hp)
		t.assert_true(bool(pres.get("ok", false)), "valid pigment pair accepted: %s / %s" % [ip, hp])
		t.assert_eq(rig.get_iris_pigment(), ip, "iris pigment stored: " + ip)
		t.assert_eq(rig.get_hair_pigment(), hp, "hair pigment stored: " + hp)

		var hair_mat := rig.get_covering_hair_material()
		t.assert_true(hair_mat != null, "hair material exists")
		var expected_hair: Color = AnthroRig.HAIR_PIGMENT_PALETTE[hp]
		t.assert_near(hair_mat.albedo_color.r, expected_hair.r, 0.01, "hair albedo R matches " + hp)
		t.assert_near(hair_mat.albedo_color.g, expected_hair.g, 0.01, "hair albedo G matches " + hp)
		t.assert_near(hair_mat.albedo_color.b, expected_hair.b, 0.01, "hair albedo B matches " + hp)
		for prev_hc in seen_hair_cols:
			var hdiff := absf(hair_mat.albedo_color.r - prev_hc.r) + absf(hair_mat.albedo_color.g - prev_hc.g) + absf(hair_mat.albedo_color.b - prev_hc.b)
			t.assert_true(hdiff > 0.15, "hair pigment %s is visually distinct from previous palettes" % hp)
		seen_hair_cols.append(hair_mat.albedo_color)

		var iris_mat := rig.get_iris_material()
		var expected_iris: Dictionary = AnthroRig.IRIS_PIGMENT_PALETTE[ip]
		var expected_iris_col: Color = expected_iris["albedo"]
		t.assert_near(iris_mat.albedo_color.r, expected_iris_col.r, 0.01, "iris albedo R matches " + ip)
		t.assert_near(iris_mat.albedo_color.g, expected_iris_col.g, 0.01, "iris albedo G matches " + ip)
		t.assert_near(iris_mat.albedo_color.b, expected_iris_col.b, 0.01, "iris albedo B matches " + ip)
		if ip == "cyan_sensor":
			t.assert_gt(iris_mat.emission_energy_multiplier, 1.2, "cyan_sensor keeps bright optical sensor emission")
		else:
			t.assert_true(iris_mat.emission_energy_multiplier < 0.35, "biological iris %s keeps restrained natural emission" % ip)
			t.assert_true(iris_mat.roughness < 0.12, "biological iris %s keeps subtle corneal sheen" % ip)

	t.assert_eq(_count_all_nodes(rig), nodes_after_skin, "cycling all 5 iris & 5 hair pigments allocates zero nodes")

	# Switching back to "none" immediately restores crisp glowing cyan optical skull sensors
	rig.set_bioprinted_pigments("emerald_green", "auburn_copper")
	var em_before := rig.get_iris_material().emission_energy_multiplier
	t.assert_true(em_before < 0.35, "emerald_green iris active prior to uncovering")
	rig.set_covering_layer("none")
	t.assert_false(rig.is_bioprinted_iris_active(), "bioprinted iris inactive after switching back to none")
	var cyan_mat := rig.get_iris_material()
	t.assert_gt(cyan_mat.emission_energy_multiplier, 1.4, "uncovering restores bright cyan optical sensor glow")
	t.assert_true(cyan_mat.emission.b > 0.85 and cyan_mat.emission.g > 0.80, "uncovering restores cyan sensor hue")

	# Re-equipping bioprinted_skin restores emerald_green living iris & auburn_copper hair automatically
	rig.set_covering_layer("bioprinted_skin", 0.65)
	t.assert_true(rig.get_iris_material().emission_energy_multiplier < 0.35, "re-equipping bioprinted_skin restores biological iris")
	var ec_g: Color = AnthroRig.IRIS_PIGMENT_PALETTE["emerald_green"]["albedo"]
	t.assert_near(rig.get_iris_material().albedo_color.g, ec_g.g, 0.01, "re-equipping bioprinted_skin restores emerald_green iris color")
	var ac_h: Color = AnthroRig.HAIR_PIGMENT_PALETTE["auburn_copper"]
	t.assert_near(rig.get_covering_hair_material().albedo_color.r, ac_h.r, 0.01, "re-equipping bioprinted_skin restores auburn_copper hair")

	# Articulated station work motion profiles: work_bench, tend_crops, inspect, recharge_dock
	var q_by_profile: Dictionary = {}
	for prof: String in ["work_bench", "tend_crops", "inspect", "recharge_dock"]:
		var st_name: String = "charging" if prof == "recharge_dock" else "working"
		var wrk: bool = (prof != "recharge_dock")
		for _step in range(10):
			rig.step_kinematic(0.08, st_name, 0.0, wrk, prof)
		rig.refresh_muscles_now()
		t.assert_eq(rig.get_active_station_profile(), prof, "step_kinematic activates station profile: " + prof)
		var q := rig.get_current_qpos()
		var all_finite := true
		for v in q:
			if not is_finite(v):
				all_finite = false
				break
		t.assert_true(all_finite, "station profile '%s' produces 100%% finite 129-DoF qpos" % prof)
		var bb := rig.compute_local_bones_aabb()
		t.assert_true(bb.position.y >= -0.015, "station profile '%s' keeps feet grounded (min_y=%.4f)" % [prof, bb.position.y])
		q_by_profile[prof] = q

	# Verify articulated poses differ meaningfully between work profiles and calm recharge_dock
	var elbow_r_adr := int((AnthroRig._joint_by_name["elbow_flexion_r"] as Dictionary)["qposadr"])
	var idx_r_adr := int((AnthroRig._joint_by_name["mcp2_flexion_r"] as Dictionary)["qposadr"])
	var q_bench: PackedFloat64Array = q_by_profile["work_bench"]
	var q_crops: PackedFloat64Array = q_by_profile["tend_crops"]
	var q_inspect: PackedFloat64Array = q_by_profile["inspect"]
	var q_dock: PackedFloat64Array = q_by_profile["recharge_dock"]
	t.assert_true(q_bench[elbow_r_adr] > q_dock[elbow_r_adr] + 0.25, "work_bench raises/flexes elbow further than calm recharge_dock")
	t.assert_true(q_crops[elbow_r_adr] > q_dock[elbow_r_adr] + 0.20, "tend_crops flexes elbow further than calm recharge_dock")
	t.assert_true(q_inspect[elbow_r_adr] > q_dock[elbow_r_adr] + 0.30, "inspect raises forearm further than calm recharge_dock")
	t.assert_true(q_bench[idx_r_adr] > q_dock[idx_r_adr] + 0.10, "work_bench articulates index finger curl beyond open recharge_dock")
	t.assert_true(q_crops[idx_r_adr] > q_dock[idx_r_adr] + 0.15, "tend_crops articulates 5-finger canopy grip beyond recharge_dock")
	t.assert_eq(_count_all_nodes(rig), nodes_after_skin, "running all 4 station motion profiles allocates zero nodes")

	_free_node(rig)


func _collect_underground_obstacle_aabbs(wb: WorldBuilder) -> Array[AABB]:
	var out: Array[AABB] = []
	var ug := wb.get_underground_root()
	if ug == null:
		return out
	var stack: Array[Node] = [ug]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is StaticBody3D:
			var sb := cur as StaticBody3D
			var sname := str(sb.name)
			var skip := (
				sname.begins_with("Floor_")
				or sname.begins_with("Ceil_")
				or sname.begins_with("Lintel_")
				or sname.begins_with("Bulkhead_")
				or sname.begins_with("Mezzanine_WestDeck")
				or sname.begins_with("Mezzanine_Railing")
				or sname.begins_with("ShaftWall_")
			)
			if not skip:
				var sb_xf := WorldBuilder.get_node_world_transform(sb)
				for ch in sb.get_children():
					if ch is CollisionShape3D:
						var cs := ch as CollisionShape3D
						if cs.shape is BoxShape3D:
							var sz := (cs.shape as BoxShape3D).size
							var cxf := sb_xf * cs.transform
							var half := sz * 0.5
							var aabb := AABB(cxf * Vector3(-half.x, -half.y, -half.z), Vector3.ZERO)
							for sx in [-1.0, 1.0]:
								for sy in [-1.0, 1.0]:
									for sz_s in [-1.0, 1.0]:
										aabb = aabb.expand(cxf * Vector3(sx * half.x, sy * half.y, sz_s * half.z))
							# Keep solid torso-level obstacles (above floor -7.95, overlapping robot height [-8.0, -6.3])
							if aabb.end.y > -7.92 and aabb.position.y < -6.35:
								out.append(aabb)
		for ch in cur.get_children():
			stack.append(ch)
	return out


func _test_station_waypoints_bounds_and_obstacle_clearance(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var obstacles := _collect_underground_obstacle_aabbs(wb)
	t.assert_gt(obstacles.size(), 25, "collected underground obstacle colliders for waypoint clearance check")

	# Robot slot indices 0..5 are distinct across canonical 6-robot fleet
	var slot_set: Dictionary = {}
	for rid in ["atlas-01", "pocketpal-02", "anthro-03", "anthro-04", "anthro-05", "anthro-06"]:
		var sidx := RobotVisual3D.get_robot_slot_index(rid)
		t.assert_true(sidx >= 0 and sidx < 6, "slot index in 0..5 for " + rid)
		t.assert_false(slot_set.has(sidx), "slot index unique for " + rid)
		slot_set[sidx] = rid

	# Verify ALL 8 VALID_ASSIGNED_TASKS x 6 slots = 48 waypoints
	var robot_r := 0.36
	var wall_margin := 0.50
	for task_id in RobotFleetSim.VALID_ASSIGNED_TASKS:
		t.assert_true(RobotVisual3D.TASK_STATION_WAYPOINTS.has(task_id), "TASK_STATION_WAYPOINTS maps task: " + task_id)
		var slot_positions: Array[Vector3] = []
		for slot in range(6):
			var wp := RobotVisual3D.get_station_waypoint(task_id, slot)
			var pos: Vector3 = wp["position"]
			var look_at: Vector3 = wp["look_at"]
			var bzone := str(wp.get("bounds_zone", ""))
			t.assert_true(pos.is_finite(), "%s slot %d position is finite" % [task_id, slot])
			t.assert_true(look_at.is_finite(), "%s slot %d look_at is finite" % [task_id, slot])
			t.assert_near(pos.y, -8.0, 0.05, "%s slot %d seated on underground walkable floor" % [task_id, slot])
			t.assert_true(WorldBuilder.ZONE_BOUNDS_UNDERGROUND.has(bzone), "%s slot %d maps to valid room bounds %s" % [task_id, slot, bzone])

			var bounds: Dictionary = WorldBuilder.ZONE_BOUNDS_UNDERGROUND[bzone]
			var bmin: Vector2 = bounds["min"]
			var bmax: Vector2 = bounds["max"]
			t.assert_true(
				pos.x >= bmin.x + wall_margin and pos.x <= bmax.x - wall_margin and pos.z >= bmin.y + wall_margin and pos.z <= bmax.y - wall_margin,
				"%s slot %d pos %s strictly inside %s bounds [%s..%s]" % [task_id, slot, str(pos), bzone, str(bmin), str(bmax)]
			)

			# Must not clip ANY room collider (benches, racks, consoles, pillars, dividers, stairs, holo-table, crates)
			var clipped := false
			for ob in obstacles:
				var dx_ok := pos.x >= ob.position.x - robot_r and pos.x <= ob.end.x + robot_r
				var dz_ok := pos.z >= ob.position.z - robot_r and pos.z <= ob.end.z + robot_r
				if dx_ok and dz_ok:
					clipped = true
					break
			t.assert_false(clipped, "%s slot %d pos %s clears all 3D room obstacle colliders" % [task_id, slot, str(pos)])

			# Must not overlap any earlier slot in the same task
			for prev_i in range(slot_positions.size()):
				var d := Vector2(pos.x - slot_positions[prev_i].x, pos.z - slot_positions[prev_i].z).length()
				t.assert_true(d >= 1.0, "%s slot %d separated from slot %d (dist=%.2f m >= 1.0 m)" % [task_id, slot, prev_i, d])
			slot_positions.append(pos)

	_free_node(wb)


func _test_robot_visual_3d_station_walking_badges_and_pigments(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.economy.cash_usd = 8000.0
	sim.power_water.battery_soc_kwh = 120.0
	t.assert_true(bool(sim.fabricate_humanoid("Anthro-03", "standard_anthro", "grow_room_tending").get("ok", false)), "fabricate anthro-03")
	t.assert_true(bool(sim.fabricate_humanoid("Anthro-04", "compact_lab", "bioprinting_assist").get("ok", false)), "fabricate anthro-04")
	sim.robots.grant_bioprinted_skin_construct({"vascular_perfusion_pct": 92.0, "hair_follicle_density_per_cm2": 130.0})
	t.assert_true(bool(sim.robots.set_robot_covering("anthro-03", "bioprinted_skin").get("ok", false)), "equip bioprinted_skin on anthro-03")
	t.assert_true(bool(sim.set_robot_pigments("anthro-03", "sapphire_blue", "golden_blonde").get("ok", false)), "set pigments on anthro-03")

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

	var rv3 := RobotVisual3D.new()
	t.tree.root.add_child(rv3)
	rv3.setup("anthro-03", sim)

	# 1. apply_robot_state syncs pigments, floating task badge text, throttled badge & work animation without leaking nodes
	var nodes_before := _count_all_nodes(rv3)
	var r3 := sim.robots.get_robot("anthro-03")
	r3["assigned_task"] = "tend_crops"
	r3["task_progress"] = 0.84
	r3["thermal_throttle"] = false
	rv3.apply_robot_state(r3, wb.asset_library)
	t.assert_eq(rv3.get_anthro_rig().get_iris_pigment(), "sapphire_blue", "apply_robot_state syncs iris_pigment to AnthroRig")
	t.assert_eq(rv3.get_anthro_rig().get_hair_pigment(), "golden_blonde", "apply_robot_state syncs hair_pigment to AnthroRig")
	t.assert_eq(rv3.status_label.text, "Anthro-03\nTending Crops | 84%", "floating StatusLabel shows crisp Name + Task + Progress telemetry")
	_assert_pure_ascii(t, rv3.status_label.text, "StatusLabel(tend_crops)")
	t.assert_eq(rv3.get_active_work_animation(), "tend_crops", "apply_robot_state selects tend_crops work animation")
	t.assert_eq(_count_all_nodes(rv3), nodes_before, "apply_robot_state allocates zero extra nodes")

	# Thermal throttle badge check
	r3["thermal_throttle"] = true
	rv3.apply_robot_state(r3, wb.asset_library)
	t.assert_contains(rv3.status_label.text, "[THROTTLED]", "floating StatusLabel displays [THROTTLED] when overheated")
	r3["thermal_throttle"] = false
	rv3.apply_robot_state(r3, wb.asset_library)

	# 2. Station walking: anthro-03 starts in robot_workshop, walks autonomously to Grow Room slot 2 & faces rack
	var target_wp := RobotVisual3D.get_station_waypoint("tend_crops", RobotVisual3D.get_robot_slot_index("anthro-03"))
	var target_pos: Vector3 = target_wp["position"]
	var start_dist := rv3.global_position.distance_to(target_pos)
	t.assert_gt(start_dist, 15.0, "anthro-03 starts in workshop far from grow_room station")

	var saw_walk := false
	var saw_work := false
	for _step in range(360):
		var sr := rv3.step_visual(0.1, Vector3(0.0, -8.0, 2.0), wb)
		var mode := str(sr.get("mode", ""))
		if mode == "station_walk":
			saw_walk = true
		elif mode == "station_work":
			saw_work = true
			break
	t.assert_true(saw_walk, "anthro-03 walks smoothly in station_walk mode toward grow_room station")
	t.assert_true(saw_work, "anthro-03 arrives at grow_room station and enters station_work mode")
	var end_dist := Vector2(rv3.global_position.x - target_pos.x, rv3.global_position.z - target_pos.z).length()
	t.assert_true(end_dist <= RobotVisual3D.STATION_ARRIVAL_RADIUS_M + 0.08, "anthro-03 stops within ~0.6 m of station waypoint (dist=%.2f)" % end_dist)
	t.assert_eq(rv3.get_active_work_animation(), "tend_crops", "arrived robot plays tend_crops work animation")
	t.assert_eq(rv3.get_anthro_rig().get_active_station_profile(), "tend_crops", "AnthroRig activates tend_crops station profile on arrival")

	# Bioprinted sapphire_blue iris pigment survives step_visual() without getting overwritten to cyan!
	var sap_albedo: Color = AnthroRig.IRIS_PIGMENT_PALETTE["sapphire_blue"]["albedo"]
	t.assert_near(rv3.get_anthro_rig().get_iris_material().albedo_color.b, sap_albedo.b, 0.02, "living sapphire_blue iris preserved across step_visual()")
	t.assert_true(rv3.get_anthro_rig().get_iris_material().emission_energy_multiplier < 0.35, "living iris keeps restrained emission across step_visual()")

	# 3. Non-interference guards: motor_lab_pose_override / station_walk_paused and follow_player
	sim.set_robot_task("anthro-03", "assist_bioprinting", true)
	rv3.set_motor_lab_override(true)
	var frozen_pos := rv3.global_position
	var ov_res := rv3.step_visual(0.1, Vector3(0.0, -8.0, 2.0), wb)
	t.assert_eq(str(ov_res.get("mode", "")), "motor_lab_inspect", "motor_lab_pose_override prevents autonomous station walking")
	t.assert_near(rv3.global_position.distance_to(frozen_pos), 0.0, 1e-4, "robot stays stationary during Motor Lab override")
	rv3.set_motor_lab_override(false)

	rv3.station_walk_paused = true
	var paused_res := rv3.step_visual(0.1, Vector3(0.0, -8.0, 2.0), wb)
	t.assert_eq(str(paused_res.get("mode", "")), "motor_lab_inspect", "station_walk_paused prevents walking during inspect camera")
	t.assert_near(rv3.global_position.distance_to(frozen_pos), 0.0, 1e-4, "robot stays stationary when station_walk_paused")
	rv3.station_walk_paused = false

	# follow_player takes precedence over assigned_task
	sim.robots.command_follow("anthro-03", sim.clock)
	var fol_res := rv3.step_visual(0.1, Vector3(-14.0, -8.0, 0.0), wb)
	var fmode := str(fol_res.get("mode", ""))
	t.assert_true(fmode == "follow_player" or fmode == "follow_standoff", "follow_player overrides autonomous station walking (mode=%s)" % fmode)

	_free_node(rv3)
	_free_node(nav)
	_free_node(wb)


func _test_hud_workshop_schedule_pigments_experiments_and_js_hooks(t: TestHarness) -> void:
	var packed := ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(packed is PackedScene, "main.tscn loads cleanly for M9 UI & JS bridge test")
	if not (packed is PackedScene):
		return
	var main := (packed as PackedScene).instantiate() as SettlementMain
	t.tree.root.add_child(main)

	# 1. Verify WEB_BRIDGE_BOOTSTRAP_JS exposes all M9 JS hooks & snapshot fields
	for js_tok in [
		"setRobotTask",
		"setRobotAutoAssign",
		"setRobotPigments",
		"runHumanoidExperiment",
		"getExperimentRuns",
		"exportExperimentRunsJson",
		"exportExperimentRunsCsv",
		"experimentRunCount",
		"robotTasks",
		"robotAutoAssign",
		"robotPigments",
	]:
		t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, js_tok, "WEB_BRIDGE_BOOTSTRAP_JS exposes " + js_tok)

	# 2. Verify all Workshop M9 UI controls exist with pure ASCII labels
	t.assert_true(main.hud.open_panel("workshop"), "WorkshopPanel opens cleanly")
	var task_opt := main.hud.find_child("WorkshopTaskOption", true, false) as OptionButton
	var auto_chk := main.hud.find_child("WorkshopAutoAssignCheck", true, false) as CheckBox
	var spec_lbl := main.hud.find_child("WorkshopCoveringSpecLabel", true, false) as Label
	var iris_opt := main.hud.find_child("WorkshopIrisPigmentOption", true, false) as OptionButton
	var hair_opt := main.hud.find_child("WorkshopHairPigmentOption", true, false) as OptionButton
	var btn_loco := main.hud.find_child("WorkshopExpLocomotionBtn", true, false) as Button
	var btn_dex := main.hud.find_child("WorkshopExpDexterousBtn", true, false) as Button
	var btn_therm := main.hud.find_child("WorkshopExpThermalBtn", true, false) as Button
	var btn_vasc := main.hud.find_child("WorkshopExpVascularBtn", true, false) as Button
	var btn_json := main.hud.find_child("WorkshopExpCopyJsonBtn", true, false) as Button
	var btn_csv := main.hud.find_child("WorkshopExpCopyCsvBtn", true, false) as Button
	var btn_repo := main.hud.find_child("WorkshopExpSaveRepoBtn", true, false) as Button
	var exp_log := main.hud.find_child("WorkshopExpLogLabel", true, false) as RichTextLabel

	t.assert_true(
		task_opt != null and auto_chk != null and spec_lbl != null and iris_opt != null and hair_opt != null,
		"Workshop exposes schedule, covering specialization & pigment controls"
	)
	t.assert_true(
		btn_loco != null and btn_dex != null and btn_therm != null and btn_vasc != null
		and btn_json != null and btn_csv != null and btn_repo != null and exp_log != null,
		"Workshop exposes all 4 experiment buttons, JSON/CSV/Save buttons & live run log"
	)
	t.assert_eq(task_opt.item_count, RobotFleetSim.VALID_ASSIGNED_TASKS.size(), "WorkshopTaskOption lists all 8 VALID_ASSIGNED_TASKS")
	t.assert_eq(iris_opt.item_count, RobotFleetSim.VALID_IRIS_PIGMENTS.size(), "WorkshopIrisPigmentOption lists all 5 iris pigments")
	t.assert_eq(hair_opt.item_count, RobotFleetSim.VALID_HAIR_PIGMENTS.size(), "WorkshopHairPigmentOption lists all 5 hair pigments")
	t.assert_true(btn_repo.disabled, "Save Run to Live Repo button safely disabled offline")
	_assert_pure_ascii(t, spec_lbl.text, "WorkshopCoveringSpecLabel(default)")
	_assert_pure_ascii(t, exp_log.text, "WorkshopExpLogLabel(empty)")
	t.assert_contains(spec_lbl.text, "+10% Telemetry", "default uncovered spec summary shows +10% Telemetry")

	# 3. _syncing_ui guard: switching Workshop robots with differing auto_assign, task & pigments fires ZERO spurious mutations!
	main.sim.set_robot_task("atlas-01", "tend_crops", false)
	main.sim.set_robot_auto_assign("atlas-01", true)
	main.sim.set_robot_pigments("atlas-01", "amber_hazel", "auburn_copper")

	main.sim.set_robot_task("pocketpal-02", "assist_bioprinting", true)
	main.sim.set_robot_auto_assign("pocketpal-02", false)
	main.sim.set_robot_pigments("pocketpal-02", "emerald_green", "silver_platinum")

	main.hud.select_workshop_robot("atlas-01")
	var mut_cnt := [0]
	var mut_cb := func() -> void:
		mut_cnt[0] = int(mut_cnt[0]) + 1
	main.hud.state_mutated.connect(mut_cb)
	main.hud.select_workshop_robot("pocketpal-02")
	t.assert_false(auto_chk.button_pressed, "Auto-Assign syncs to false for pocketpal-02")
	t.assert_eq(task_opt.selected, HudController.WS_TASK_IDS.find("assist_bioprinting"), "Task dropdown syncs to assist_bioprinting")
	t.assert_eq(iris_opt.selected, HudController.WS_IRIS_PIGMENT_IDS.find("emerald_green"), "Iris dropdown syncs to emerald_green")
	t.assert_eq(hair_opt.selected, HudController.WS_HAIR_PIGMENT_IDS.find("silver_platinum"), "Hair dropdown syncs to silver_platinum")

	main.hud.select_workshop_robot("atlas-01")
	t.assert_true(auto_chk.button_pressed, "Auto-Assign syncs back to true for atlas-01")
	t.assert_eq(task_opt.selected, HudController.WS_TASK_IDS.find("tend_crops"), "Task dropdown syncs back to tend_crops")
	t.assert_eq(iris_opt.selected, HudController.WS_IRIS_PIGMENT_IDS.find("amber_hazel"), "Iris dropdown syncs back to amber_hazel")
	t.assert_eq(hair_opt.selected, HudController.WS_HAIR_PIGMENT_IDS.find("auburn_copper"), "Hair dropdown syncs back to auburn_copper")

	main.hud.select_workshop_robot("pocketpal-02")
	main.hud.select_workshop_robot("atlas-01")
	main.hud.state_mutated.disconnect(mut_cb)
	t.assert_eq(int(mut_cnt[0]), 0, "switching Workshop robots with differing task/auto/pigments fires 0 spurious state_mutated signals")
	t.assert_eq(str(main.sim.robots.get_robot("atlas-01")["assigned_task"]), "tend_crops", "atlas-01 assigned_task preserved across robot switches")
	t.assert_true(bool(main.sim.robots.get_robot("atlas-01")["auto_assign"]), "atlas-01 auto_assign preserved across robot switches")
	t.assert_eq(str(main.sim.robots.get_robot("pocketpal-02")["assigned_task"]), "assist_bioprinting", "pocketpal-02 assigned_task preserved across robot switches")
	t.assert_false(bool(main.sim.robots.get_robot("pocketpal-02")["auto_assign"]), "pocketpal-02 auto_assign preserved across robot switches")

	# Covering spec label reflects bioprinted_skin bonuses cleanly
	main.sim.robots.grant_bioprinted_skin_construct({"vascular_perfusion_pct": 92.0, "hair_follicle_density_per_cm2": 130.0})
	t.assert_true(bool(main.set_robot_covering("atlas-01", "bioprinted_skin").get("ok", false)), "equip bioprinted_skin on atlas-01")
	t.assert_contains(spec_lbl.text, "Bioprinted Skin", "WorkshopCoveringSpecLabel shows Bioprinted Skin summary")
	t.assert_contains(spec_lbl.text, "Passive Healing", "WorkshopCoveringSpecLabel shows Passive Healing bonus")
	_assert_pure_ascii(t, spec_lbl.text, "WorkshopCoveringSpecLabel(bioprinted_skin)")

	# 4. Clicking all 4 Workshop experiment buttons updates WorkshopExpLogLabel & getExperimentRuns()
	btn_loco.pressed.emit()
	btn_dex.pressed.emit()
	btn_therm.pressed.emit()
	btn_vasc.pressed.emit()

	var runs: Array = main.invoke_bridge_method("getExperimentRuns", [])
	t.assert_eq(runs.size(), 4, "all 4 Workshop experiment buttons logged 4 quantitative runs")
	for exp_id in RobotFleetSim.VALID_EXPERIMENTS:
		t.assert_contains(exp_log.text, exp_id, "WorkshopExpLogLabel contains experiment: " + exp_id)
	t.assert_contains(exp_log.text, "exp-0001", "WorkshopExpLogLabel shows exp-0001")
	t.assert_contains(exp_log.text, "exp-0004", "WorkshopExpLogLabel shows exp-0004")
	_assert_pure_ascii(t, exp_log.text, "WorkshopExpLogLabel(4 runs)")

	# Copy JSON / Copy CSV buttons + Save Run to Live Repo signal hook work cleanly in headless mode
	btn_json.pressed.emit()
	btn_csv.pressed.emit()
	t.assert_contains(main.hud._last_exported_experiments_json, "living-settlement-sim/experiment-runs/1", "Copy JSON button exports valid schema")
	t.assert_contains(main.hud._last_exported_experiments_csv, "locomotion_benchmark", "Copy CSV button exports run rows")

	var artifact_signals: Array = []
	main.hud.save_experiment_artifact_requested.connect(func(lk: String, pj: String) -> void:
		artifact_signals.append({"lab_key": lk, "bytes": pj.length()})
	)
	var save_req := main.hud.request_save_experiment_artifact("workshop_experiments")
	t.assert_false(bool(save_req.get("ok", true)), "request_save_experiment_artifact fails closed offline without network requests")
	t.assert_eq(str(save_req.get("reason", "")), "hub_offline", "offline save artifact reason == hub_offline")
	t.assert_eq(artifact_signals.size(), 1, "save_experiment_artifact_requested signal fires for Task 3 integration")

	# 5. Strict fail-closed JS bridge validation on null / missing / wrong-type / invalid args
	var bad_calls := [
		["setRobotTask", []],
		["setRobotTask", [null, "tend_crops"]],
		["setRobotTask", ["atlas-01", null]],
		["setRobotTask", ["atlas-01", "bogus_task"]],
		["setRobotTask", ["atlas-01", "tend_crops", "not_a_bool"]],
		["setRobotTask", ["atlas-01", "tend_crops", null]],
		["setRobotAutoAssign", []],
		["setRobotAutoAssign", [null, true]],
		["setRobotAutoAssign", ["atlas-01", null]],
		["setRobotAutoAssign", ["atlas-01", "true"]],
		["setRobotAutoAssign", ["atlas-01", 1]],
		["setRobotPigments", []],
		["setRobotPigments", [null, "amber_hazel", "obsidian_black"]],
		["setRobotPigments", ["atlas-01", null, "obsidian_black"]],
		["setRobotPigments", ["atlas-01", "amber_hazel", null]],
		["setRobotPigments", ["atlas-01", "", ""]],
		["setRobotPigments", ["atlas-01", "neon_eye", "obsidian_black"]],
		["setRobotPigments", ["atlas-01", "amber_hazel", "rainbow_hair"]],
		["runHumanoidExperiment", []],
		["runHumanoidExperiment", [null, "locomotion_benchmark"]],
		["runHumanoidExperiment", ["atlas-01", null]],
		["runHumanoidExperiment", ["atlas-01", "bogus_exp"]],
		["runHumanoidExperiment", ["ghost-99", "locomotion_benchmark"]],
	]
	for bc in bad_calls:
		var mname := str(bc[0])
		var margs: Array = bc[1]
		var res_bad: Dictionary = main.invoke_bridge_method(mname, margs)
		t.assert_false(bool(res_bad.get("ok", true)), "JS %s(%s) fails closed" % [mname, str(margs)])
	t.assert_eq((main.invoke_bridge_method("getExperimentRuns", []) as Array).size(), 4, "failed experiment JS calls added 0 runs")
	t.assert_eq((main.invoke_bridge_method("getExperimentRuns", [12345]) as Array).size(), 0, "getExperimentRuns(12345) fails closed to empty array")
	t.assert_eq(str(main.invoke_bridge_method("exportExperimentRunsJson", [12345])), "", "exportExperimentRunsJson(12345) fails closed to empty string")
	t.assert_eq(str(main.invoke_bridge_method("exportExperimentRunsCsv", [12345])), "", "exportExperimentRunsCsv(12345) fails closed to empty string")

	# Valid JS bridge round-trips & state snapshot checks
	var ok_task: Dictionary = main.invoke_bridge_method("setRobotTask", ["atlas-01", "run_drone_fabrication", true])
	t.assert_true(bool(ok_task.get("ok", false)), "JS setRobotTask succeeds on valid args")
	t.assert_false(bool(ok_task.get("auto_assign", true)), "JS setRobotTask(..., true) disables auto_assign")

	var ok_auto: Dictionary = main.invoke_bridge_method("setRobotAutoAssign", ["atlas-01", true])
	t.assert_true(bool(ok_auto.get("ok", false)) and bool(ok_auto.get("auto_assign", false)), "JS setRobotAutoAssign succeeds")

	var ok_pig: Dictionary = main.invoke_bridge_method("setRobotPigments", ["atlas-01", "warm_brown", "chestnut_brown"])
	t.assert_true(bool(ok_pig.get("ok", false)), "JS setRobotPigments succeeds")
	t.assert_eq(main.get_robot_visual("atlas-01").get_anthro_rig().get_iris_pigment(), "warm_brown", "JS setRobotPigments updates 3D AnthroRig iris immediately")
	t.assert_eq(main.get_robot_visual("atlas-01").get_anthro_rig().get_hair_pigment(), "chestnut_brown", "JS setRobotPigments updates 3D AnthroRig hair immediately")

	var ok_exp: Dictionary = main.invoke_bridge_method("runHumanoidExperiment", ["pocketpal-02", "locomotion_benchmark"])
	t.assert_true(bool(ok_exp.get("ok", false)), "JS runHumanoidExperiment succeeds for pocketpal-02")
	var pp_runs: Array = main.invoke_bridge_method("getExperimentRuns", ["pocketpal-02"])
	t.assert_eq(pp_runs.size(), 1, "getExperimentRuns('pocketpal-02') filters cleanly to 1 run")
	var json_str := str(main.invoke_bridge_method("exportExperimentRunsJson", ["pocketpal-02"]))
	var csv_str := str(main.invoke_bridge_method("exportExperimentRunsCsv", ["pocketpal-02"]))
	t.assert_contains(json_str, "\"run_count\": 1", "exportExperimentRunsJson filters cleanly")
	t.assert_contains(csv_str, "pocketpal-02", "exportExperimentRunsCsv filters cleanly")

	var snap := main.get_bridge_state()
	t.assert_eq(int(snap.get("experimentRunCount", 0)), 5, "bridge snapshot reports experimentRunCount == 5")
	t.assert_eq(str((snap.get("robotTasks", {}) as Dictionary).get("atlas-01", "")), "run_drone_fabrication", "bridge snapshot includes robotTasks")
	t.assert_true(bool((snap.get("robotAutoAssign", {}) as Dictionary).get("atlas-01", false)), "bridge snapshot includes robotAutoAssign")
	var atlas_pig: Dictionary = (snap.get("robotPigments", {}) as Dictionary).get("atlas-01", {})
	t.assert_eq(str(atlas_pig.get("iris_pigment", "")), "warm_brown", "bridge snapshot includes robotPigments.iris_pigment")
	t.assert_eq(str(atlas_pig.get("hair_pigment", "")), "chestnut_brown", "bridge snapshot includes robotPigments.hair_pigment")

	# Inspect camera pauses station walking ONLY for focused robot
	main.focus_anthro_camera("atlas-01", "full")
	main._physics_process(0.05)
	t.assert_true(main.get_robot_visual("atlas-01").station_walk_paused, "focus_anthro_camera pauses station walk for focused atlas-01")
	t.assert_false(main.get_robot_visual("pocketpal-02").station_walk_paused, "focus_anthro_camera does not pause other robots")
	main.focus_anthro_camera("", "reset")
	main._physics_process(0.05)
	t.assert_false(main.get_robot_visual("atlas-01").station_walk_paused, "resetting inspect camera resumes station walk for atlas-01")

	main.hud.close_all_panels()
	_free_node(main)
