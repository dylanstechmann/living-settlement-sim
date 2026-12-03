extends RefCounted


func run(t: TestHarness) -> void:
	_test_world_builder_m2_benches_interactables_and_materials(t)
	_test_activity_entities_3d_animals_ball_and_weightlifting(t)
	_test_consequence_vfx_m2_heatwave_bio_and_kitchen(t)


func _test_world_builder_m2_benches_interactables_and_materials(t: TestHarness) -> void:
	var layout := CampusLayoutModel.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(layout)

	# 1) All 7 new M2 interactables registered alongside M1 interactables
	var interactables := wb.get_interactables()
	var by_id: Dictionary = {}
	for entry in interactables:
		by_id[str(entry.get("id", ""))] = entry

	var expected_m2 := {
		"bioprint_bench": {"type": "bio_labs", "tab": "bioprinting", "prompt": "[E] Bioprinting Workbench"},
		"regen_bench": {"type": "bio_labs", "tab": "regen", "prompt": "[E] Regen & Virtual-Cell Bench"},
		"womb_bench": {"type": "bio_labs", "tab": "womb", "prompt": "[E] Artificial Womb Failover Bench"},
		"diaper_bench": {"type": "bio_labs", "tab": "diaper", "prompt": "[E] Diaper Machine Prototype Bench"},
		"animal_pen": {"type": "activities", "tab": "animals", "prompt": "[E] Animal Training Pen"},
		"sports_court": {"type": "activities", "tab": "sports", "prompt": "[E] Sports Court (Soccer / Tennis)"},
		"gym_rack": {"type": "activities", "tab": "gym", "prompt": "[E] Weightlifting Rack"},
	}
	for iid in expected_m2.keys():
		t.assert_true(by_id.has(iid), "WorldBuilder registers M2 interactable: " + iid)
		if by_id.has(iid):
			var info: Dictionary = by_id[iid]
			var exp: Dictionary = expected_m2[iid]
			t.assert_eq(str(info.get("type", info.get("kind", ""))), str(exp["type"]), iid + " has expected type")
			t.assert_eq(str(info.get("kind", "")), str(exp["type"]), iid + " has expected kind")
			t.assert_eq(str(info.get("prompt", "")), str(exp["prompt"]), iid + " has expected ASCII prompt")
			if not str(exp["tab"]).is_empty():
				t.assert_eq(str(info.get("tab", "")), str(exp["tab"]), iid + " exposes expected tab")
			var node: Variant = info.get("node", null)
			t.assert_true(node is Node3D and (node as Node3D).is_in_group("interactable"), iid + " node is in interactable group")
			if node is Node:
				t.assert_eq(str((node as Node).get_meta("interactable_type", "")), str(exp["type"]), iid + " meta interactable_type matches")
				t.assert_eq(str((node as Node).get_meta("interactable_tab", "")), str(exp["tab"]), iid + " meta interactable_tab matches")

	# M1 interactables preserved intact
	for m1_id in ["grow_console", "workshop_terminal", "drone_bench", "bio_terminal", "kitchen_counter", "satellite_desk", "utility_panel", "gig_gate", "surface_shaft_ladder", "surface_hatch_ladder"]:
		t.assert_true(by_id.has(m1_id), "M1 interactable preserved: " + m1_id)

	# 2) Distinct M2 procedural bench, galley, shelter & goalpost nodes exist
	for node_name in [
		"BioprintingBench",
		"RegenIncubatorBench",
		"ArtificialWombBench",
		"DiaperMachineBench",
		"KitchenGalley",
		"AnimalPen_Shelter",
		"SportsCourt_Net",
		"SportsCourt_GoalN",
		"SportsCourt_GoalS",
	]:
		t.assert_true(wb.find_child(node_name, true, false) != null, "WorldBuilder spawns node: " + node_name)

	# 3) Exposed M2 VFX material hooks & dedicated hazard beacons
	t.assert_true(wb.bio_bench_materials is Dictionary, "bio_bench_materials dictionary exposed")
	for bkey in ["bioprinting_lab", "regen_lab", "womb_bench", "diaper_bench"]:
		t.assert_true(wb.bio_bench_materials.has(bkey), "bio_bench_materials exposes key: " + bkey)
		t.assert_true(wb.bio_bench_materials.get(bkey, null) is StandardMaterial3D, "bio_bench_materials[" + bkey + "] is StandardMaterial3D")
	t.assert_true(wb.kitchen_fridge_material is StandardMaterial3D, "kitchen_fridge_material exposed as StandardMaterial3D")
	for hkey in ["central_atrium", "grow_room", "robot_workshop", "drone_lab", "bio_wing", "bioprinting_lab", "regen_lab", "kitchen", "utility_core", "surface_yard", "animal_pen", "gym_rack"]:
		t.assert_true(wb.hazard_beacon_materials.has(hkey), "hazard_beacon_materials exposes zone: " + hkey)

	# 4) M1 spatial invariants: doorways, underground waypoints & SportsCourt_Net clearance preserved
	for dw in CampusLayoutModel.DOORWAYS:
		if str(dw.get("level", "")) != "underground":
			continue
		var dw_pos: Vector3 = dw["position"]
		t.assert_false(
			_point_inside_any_static_box(wb.get_underground_root(), Vector3(dw_pos.x, dw_pos.y + 1.0, dw_pos.z)),
			"underground doorway unobstructed: " + str(dw["id"])
		)
	for zid in ["bio_wing", "bioprinting_lab", "regen_lab", "kitchen"]:
		var wp: Vector3 = RobotFleetSim.ZONE_WAYPOINTS[zid]
		t.assert_false(
			_point_inside_any_static_box(wb.get_underground_root(), Vector3(wp.x, wp.y + 1.0, wp.z)),
			"underground waypoint unobstructed: " + zid
		)
	# AnimalPen_Shelter interior at (-20.2, 0.8, -12.0) must be open for sheltering animals
	t.assert_false(
		_point_inside_any_static_box(wb.get_surface_root(), Vector3(-20.2, 0.8, -12.0)),
		"AnimalPen_Shelter interior is open for animals"
	)
	var sc_net := wb.find_child("SportsCourt_Net", true, false) as StaticBody3D
	t.assert_true(sc_net != null and sc_net.is_in_group("nav_source"), "SportsCourt_Net preserved in nav_source group")
	if sc_net != null:
		var wp_sc: Vector3 = RobotFleetSim.ZONE_WAYPOINTS["sports_court"]
		var net_pos := WorldBuilder.get_node_world_transform(sc_net).origin
		t.assert_true(Vector2(net_pos.x - wp_sc.x, net_pos.z - wp_sc.z).length() >= 1.5, "SportsCourt_Net clears sports_court waypoint by >= 1.5 m")

	# 5) WebGL 2 material safety + clean ASCII on all Label3D and prompts
	_assert_webgl2_and_ao_safety(t, wb, "WorldBuilder_M2")
	_assert_clean_ascii_labels(t, wb, "WorldBuilder_M2")
	for entry in interactables:
		_assert_ascii_string(t, str(entry.get("prompt", "")), "interactable prompt " + str(entry.get("id", "")))

	# 6) PlayerController.get_focused_interactable() resolves all 7 new M2 interactables cleanly
	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()
	var focus_checks := [
		{"id": "bioprint_bench", "stand": Vector3(-6.4, -8.0, -17.9), "look": Vector3(-6.4, -8.0, -19.4)},
		{"id": "regen_bench", "stand": Vector3(6.4, -8.0, -17.9), "look": Vector3(6.4, -8.0, -19.4)},
		{"id": "womb_bench", "stand": Vector3(-6.4, -8.0, -12.3), "look": Vector3(-6.4, -8.0, -10.8)},
		{"id": "diaper_bench", "stand": Vector3(6.4, -8.0, -12.3), "look": Vector3(6.4, -8.0, -10.8)},
		{"id": "animal_pen", "stand": Vector3(-12.2, 0.0, -8.6), "look": Vector3(-13.6, 0.0, -8.6)},
		{"id": "sports_court", "stand": Vector3(14.2, 0.0, -11.2), "look": Vector3(12.8, 0.0, -11.2)},
		{"id": "gym_rack", "stand": Vector3(13.2, 0.0, 11.4), "look": Vector3(11.8, 0.0, 11.4)},
	]
	for fc in focus_checks:
		player.position = fc["stand"]
		player.look_at_horizontal(fc["look"])
		var focused := player.get_focused_interactable()
		t.assert_eq(str(focused.get("id", "")), str(fc["id"]), "PlayerController focuses M2 interactable: " + str(fc["id"]))
	_free_node(player)

	_free_node(wb)


func _test_activity_entities_3d_animals_ball_and_weightlifting(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var act := ActivityEntities3D.new()
	t.tree.root.add_child(act)
	act.setup(sim, wb)

	# Re-calling setup() must not leak duplicate entities
	var child_count_1 := act.get_child_count()
	act.setup(sim, wb)
	t.assert_eq(act.get_child_count(), child_count_1, "re-calling ActivityEntities3D.setup() does not leak duplicate children")

	# WebGL 2 safety & clean ASCII on all ActivityEntities3D meshes and Label3D
	var prim_count := _assert_webgl2_and_ao_safety(t, act, "ActivityEntities3D")
	t.assert_true(prim_count >= 16, "ActivityEntities3D uses WebGL 2 safe procedural primitive meshes (checked %d)" % prim_count)
	_assert_clean_ascii_labels(t, act, "ActivityEntities3D")

	# --- 1. Animated Animal Companions (Animal_rover-01, Animal_clover-02) ---
	var rover := act.find_child("Animal_rover-01", true, false) as Node3D
	var clover := act.find_child("Animal_clover-02", true, false) as Node3D
	t.assert_true(rover != null, "Animal_rover-01 spawned")
	t.assert_true(clover != null, "Animal_clover-02 spawned")

	# Open pen roaming keeps both animals inside pen bounds [-21.5, -14.5] x [-13.5, -6.5]
	sim.recreation.toggle_pen_shelter(false)
	var open_snap := {}
	for _i in range(25):
		open_snap = act.step_activities(0.1, Vector3(0.0, -8.0, 2.0))
	var open_animals: Dictionary = open_snap.get("animal_positions", {})
	t.assert_true(open_animals.has("rover-01") and open_animals.has("clover-02"), "step_activities returns both animal positions")
	for aid in ["rover-01", "clover-02"]:
		var ap: Vector3 = open_animals[aid]
		t.assert_true(ap.x >= -21.5 and ap.x <= -14.5 and ap.z >= -13.5 and ap.z <= -6.5, aid + " stays inside animal_pen bounds while open")

	var shelter_pt := Vector3(-20.2, 0.0, -12.0)
	var rover_open_dist := (open_animals["rover-01"] as Vector3).distance_to(shelter_pt)
	var clover_open_dist := (open_animals["clover-02"] as Vector3).distance_to(shelter_pt)

	# Sheltering moves both animals underneath AnimalPen_Shelter (-20.2, 0.0, -12.0)
	sim.recreation.toggle_pen_shelter(true)
	var shelter_snap := {}
	for _i in range(45):
		shelter_snap = act.step_activities(0.1, Vector3(0.0, -8.0, 2.0))
	var shel_animals: Dictionary = shelter_snap.get("animal_positions", {})
	var rover_shel_pos: Vector3 = shel_animals["rover-01"]
	var clover_shel_pos: Vector3 = shel_animals["clover-02"]
	t.assert_true(rover_shel_pos.distance_to(shelter_pt) < rover_open_dist, "rover-01 moves closer to shelter when sheltered")
	t.assert_true(clover_shel_pos.distance_to(shelter_pt) < clover_open_dist, "clover-02 moves closer to shelter when sheltered")
	t.assert_true(rover_shel_pos.distance_to(shelter_pt) <= 1.25, "rover-01 settles under AnimalPen_Shelter")
	t.assert_true(clover_shel_pos.distance_to(shelter_pt) <= 1.25, "clover-02 settles under AnimalPen_Shelter")

	# Training drill reflects in floating Label3D
	sim.recreation.toggle_pen_shelter(false)
	sim.recreation.train_animal("rover-01", "agility")
	act.step_activities(0.1, Vector3(-16.0, 0.0, -8.0))
	var rover_lbl := rover.find_child("StatusLabel", true, false) as Label3D if rover != null else null
	t.assert_true(rover_lbl != null, "Animal_rover-01 has floating StatusLabel")
	if rover_lbl != null:
		t.assert_contains(rover_lbl.text.to_lower(), "agility", "Animal_rover-01 Label3D displays active drill")

	# --- 2. Interactive Jolt Ball (SportsBall3D) ---
	var ball := act.find_child("SportsBall3D", true, false) as RigidBody3D
	t.assert_true(ball != null, "SportsBall3D RigidBody3D spawned")
	if ball != null:
		t.assert_eq(ball.collision_layer, 1, "SportsBall3D uses collision_layer = 1")
		t.assert_eq(ball.collision_mask, 1 | 2 | 4, "SportsBall3D uses collision_mask = 1 | 2 | 4")
		t.assert_near(ball.position.distance_to(Vector3(18.0, 0.35, -10.0)), 0.0, 0.15, "SportsBall3D starts at (18, 0.35, -10)")

	var kicks_before := int(sim.recreation.sports["total_kicks"])
	var kick_res := act.kick_ball(Vector3(0.0, 0.2, -1.0), 6.0, false)
	t.assert_true(bool(kick_res.get("ok", false)), "kick_ball succeeds")
	t.assert_eq(int(sim.recreation.sports["total_kicks"]), kicks_before + 1, "kick_ball records kick in RecreationAndAnimalsSim")

	var ball_pos_before := ball.position
	var step_after_kick := {}
	for _i in range(5):
		step_after_kick = act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	var moved_ball_pos: Vector3 = step_after_kick.get("ball_position", Vector3.ZERO)
	t.assert_true(_is_finite_vec3(moved_ball_pos), "kicked ball position is finite")
	t.assert_true(moved_ball_pos.z < ball_pos_before.z - 0.5, "northward kick moves SportsBall3D north along -Z")
	t.assert_true(
		moved_ball_pos.x >= 10.0 and moved_ball_pos.x <= 26.0
		and moved_ball_pos.y >= 0.08 and moved_ball_pos.y <= 12.0
		and moved_ball_pos.z >= -20.0 and moved_ball_pos.z <= -4.0,
		"kicked ball stays within court/parcel bounds"
	)

	# Sport mode toggle soccer <-> tennis updates radius and visual scale
	var soccer_r := act.get_ball_radius()
	t.assert_near(soccer_r, 0.22, 0.01, "soccer ball radius == 0.22 m")
	sim.recreation.set_sport_mode("tennis")
	var tennis_step := act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	t.assert_eq(str(tennis_step.get("sport_mode", "")), "tennis", "step_activities reports tennis sport_mode")
	t.assert_near(act.get_ball_radius(), 0.09, 0.01, "tennis ball radius == 0.09 m")
	sim.recreation.set_sport_mode("soccer")
	act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	t.assert_near(act.get_ball_radius(), 0.22, 0.01, "switching back to soccer restores 0.22 m radius")

	# Goal crossing detection (z <= -19.2) records goal and resets ball cleanly to center
	var score_before := int(sim.recreation.sports["player_score"])
	act.kick_ball(Vector3(0.0, 0.1, -1.0), 12.0, false)
	ball.position = Vector3(18.0, 0.35, -19.4)
	var goal_step := act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	t.assert_eq(int(sim.recreation.sports["player_score"]), score_before + 1, "crossing north goal line increments player_score")
	var reset_pos: Vector3 = goal_step.get("ball_position", Vector3.ZERO)
	t.assert_near(reset_pos.distance_to(Vector3(18.0, 0.35, -10.0)), 0.0, 0.15, "goal crossing resets SportsBall3D to center")

	# Robot kick & south goal crossing (z >= -4.8) increments robot_score
	var rscore_before := int(sim.recreation.sports["robot_score"])
	act.kick_ball(Vector3(0.0, 0.1, 1.0), 10.0, true)
	ball.position = Vector3(18.0, 0.35, -4.6)
	act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	t.assert_eq(int(sim.recreation.sports["robot_score"]), rscore_before + 1, "robot crossing south goal line increments robot_score")

	# Player proximity within 1.2 m gently kicks the ball after cooldown clears
	act.step_activities(1.0, Vector3(0.0, -8.0, 2.0))
	var prox_kicks_before := int(sim.recreation.sports["total_kicks"])
	var prox_step := act.step_activities(0.05, Vector3(18.0, 0.0, -9.3))
	t.assert_eq(int(sim.recreation.sports["total_kicks"]), prox_kicks_before + 1, "player walking within 1.2 m of ball gently kicks it")
	t.assert_gt(float(prox_step.get("ball_speed", 0.0)), 0.5, "proximity kick imparts motion to SportsBall3D")

	# Robot assigned to sports_soccer_tennis within 1.2 m passes the ball
	act.reset_ball_to_center()
	act.step_activities(1.0, Vector3(0.0, -8.0, 2.0))
	sim.robots.set_robot_zone("atlas-01", "sports_court")
	sim.robots.assign_task("atlas-01", "sports_soccer_tennis", "sports_court")
	var mock_robot := Node3D.new()
	mock_robot.position = Vector3(18.0, 0.0, -9.4)
	t.tree.root.add_child(mock_robot)
	var r_kicks_before := int(sim.recreation.sports["total_kicks"])
	act.step_activities(0.05, Vector3(0.0, -8.0, 2.0), {"atlas-01": mock_robot})
	t.assert_eq(int(sim.recreation.sports["total_kicks"]), r_kicks_before + 1, "robot performing sports_soccer_tennis within 1.2 m kicks ball")
	_free_node(mock_robot)
	sim.robots.command_stay("atlas-01")

	# Review Focus #5: Finite bounds guarantee under extreme impulse & NaN/Inf injection
	act.kick_ball(Vector3(NAN, INF, 0.0), 9999.0, false)
	for _i in range(10):
		var s_ext := act.step_activities(0.1, Vector3(0.0, -8.0, 2.0))
		var bp: Vector3 = s_ext.get("ball_position", Vector3.ZERO)
		t.assert_true(_is_finite_vec3(bp), "ball remains finite after extreme/NaN kick")
		t.assert_true(
			bp.x >= 10.0 and bp.x <= 26.0 and bp.y >= 0.08 and bp.y <= 12.0 and bp.z >= -20.0 and bp.z <= -4.0,
			"ball clamped inside court/parcel bounds after extreme kick"
		)
	ball.position = Vector3(NAN, -50.0, INF)
	var recover_step := act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	var rec_pos: Vector3 = recover_step.get("ball_position", Vector3.ZERO)
	t.assert_true(_is_finite_vec3(rec_pos), "ball recovers finite position from NaN/Inf state")
	t.assert_near(rec_pos.distance_to(Vector3(18.0, 0.35, -10.0)), 0.0, 0.2, "corrupted ball position resets cleanly to center")

	# Fix Round 1 regressions:
	# (a) Runaway OOB ball (1000, 50, -30) resets to court center WITHOUT incrementing player_score or robot_score
	var pscore_oob := int(sim.recreation.sports["player_score"])
	var rscore_oob := int(sim.recreation.sports["robot_score"])
	act.kick_ball(Vector3(0.0, 0.2, -1.0), 8.0, false)
	ball.position = Vector3(1000.0, 50.0, -30.0)
	var oob_step := act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	t.assert_eq(int(sim.recreation.sports["player_score"]), pscore_oob, "runaway OOB ball does not award phantom player goal")
	t.assert_eq(int(sim.recreation.sports["robot_score"]), rscore_oob, "runaway OOB ball does not award phantom robot goal")
	t.assert_near((oob_step.get("ball_position", Vector3.ZERO) as Vector3).distance_to(Vector3(18.0, 0.35, -10.0)), 0.0, 0.15, "runaway OOB ball resets to court center")

	# (b) Wide shot (x = 12.0, z = -19.8) bounces back inside BALL_MIN_Z without awarding a phantom goal,
	#     sky-high shot (x = 18.0, y = 3.5, z = -19.8) does not award a phantom goal,
	#     while on-target shot (x = 18.0, y = 0.8, z = -19.4) DOES award a goal!
	var pscore_wide := int(sim.recreation.sports["player_score"])
	act.kick_ball(Vector3(0.0, 0.1, -1.0), 10.0, false)
	ball.position = Vector3(12.0, 0.35, -19.8)
	var wide_step := act.step_activities(0.1, Vector3(0.0, -8.0, 2.0))
	var wide_pos: Vector3 = wide_step.get("ball_position", Vector3.ZERO)
	t.assert_eq(int(sim.recreation.sports["player_score"]), pscore_wide, "wide shot outside goalposts does not award phantom goal")
	t.assert_true(wide_pos.z >= -20.0 and wide_pos.z <= -4.0, "wide shot clamps cleanly inside BALL_MIN_Z..BALL_MAX_Z")
	t.assert_true(ball.linear_velocity.z > 0.0, "wide shot hitting north wall rebounds southward (+Z)")
	var wide_rebound := act.step_activities(0.1, Vector3(0.0, -8.0, 2.0))
	t.assert_gt((wide_rebound.get("ball_position", Vector3.ZERO) as Vector3).z, -20.0, "wide shot bounces back onto court inside BALL_MIN_Z")

	act.kick_ball(Vector3(0.0, 0.2, -1.0), 10.0, false)
	ball.position = Vector3(18.0, 3.5, -19.8)
	act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	t.assert_eq(int(sim.recreation.sports["player_score"]), pscore_wide, "sky-high shot over crossbar (y > 2.1) does not award phantom goal")

	act.kick_ball(Vector3(0.0, 0.1, -1.0), 10.0, false)
	ball.position = Vector3(18.0, 0.8, -19.4)
	var on_target := act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	t.assert_eq(int(sim.recreation.sports["player_score"]), pscore_wide + 1, "on-target shot inside goal mouth (x=18, y=0.8, z=-19.4) awards player goal")
	t.assert_near((on_target.get("ball_position", Vector3.ZERO) as Vector3).distance_to(Vector3(18.0, 0.35, -10.0)), 0.0, 0.15, "on-target goal resets ball to center")

	# (c) Tennis mode (0.18 kg) max kick (impulse = 28.0) stays strictly <= 22.0 m/s and impulse = 0.0 yields 0.0 m/s
	sim.recreation.set_sport_mode("tennis")
	act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	t.assert_near(ball.mass, 0.18, 0.01, "tennis mode uses 0.18 kg mass")
	var tennis_max := act.kick_ball(Vector3(0.0, 0.2, -1.0), 28.0, false)
	t.assert_true(float(tennis_max.get("ball_speed", 999.0)) <= 22.0 + 1e-4, "tennis max kick returned ball_speed <= 22.0 m/s")
	t.assert_true(ball.linear_velocity.length() <= 22.0 + 1e-4, "tennis max kick live linear_velocity <= 22.0 m/s")
	t.assert_gt(float(tennis_max.get("ball_speed", 0.0)), 1.0, "tennis max kick imparts positive speed")

	var tennis_zero := act.kick_ball(Vector3(0.0, 0.2, -1.0), 0.0, false)
	t.assert_near(float(tennis_zero.get("ball_speed", 99.0)), 0.0, 1e-4, "zero-impulse kick returns ball_speed == 0.0")
	t.assert_near(ball.linear_velocity.length(), 0.0, 1e-4, "zero-impulse kick keeps live linear_velocity == 0.0")

	sim.recreation.set_sport_mode("soccer")
	act.reset_ball_to_center()
	act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))

	# --- 3. Interactive Weightlifting Rig (WeightliftingRig3D) ---
	var rig := act.find_child("WeightliftingRig3D", true, false) as Node3D
	t.assert_true(rig != null, "WeightliftingRig3D spawned")
	if rig != null:
		t.assert_near(rig.position.distance_to(Vector3(14.0, 0.0, 12.0)), 0.0, 0.2, "WeightliftingRig3D placed at gym_rack (14, 0, 12)")

	sim.recreation.set_barbell_load_kg(30.0)
	var light_snap := act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	var light_pairs := int(light_snap.get("barbell_plate_pairs", 0))
	t.assert_eq(light_pairs, 1, "30 kg load renders 1 pair of barbell plates")

	sim.recreation.set_barbell_load_kg(200.0)
	var heavy_snap := act.step_activities(0.05, Vector3(0.0, -8.0, 2.0))
	var heavy_pairs := int(heavy_snap.get("barbell_plate_pairs", 0))
	t.assert_eq(heavy_pairs, 6, "200 kg load scales barbell_plate_pairs up to 6 pairs")
	t.assert_gt(float(heavy_pairs), float(light_pairs), "heavy load adds visible plate pairs")

	# Trigger vertical lift animation
	var rest_h := float(heavy_snap.get("barbell_height_m", 0.0))
	act.trigger_lift_animation(1.6)
	var mid_lift := act.step_activities(0.8, Vector3(0.0, -8.0, 2.0))
	t.assert_true(bool(mid_lift.get("lift_anim_active", false)), "lift_anim_active is true mid-rep")
	t.assert_gt(float(mid_lift.get("barbell_height_m", 0.0)), rest_h + 0.3, "barbell elevates vertically during lift rep")
	var end_lift := act.step_activities(1.0, Vector3(0.0, -8.0, 2.0))
	t.assert_false(bool(end_lift.get("lift_anim_active", true)), "lift_anim_active finishes after duration")
	t.assert_near(float(end_lift.get("barbell_height_m", 0.0)), rest_h, 0.05, "barbell returns to rack rest height")

	# Performing a lift set via sim automatically triggers lift animation
	sim.recreation.set_barbell_load_kg(60.0)
	sim.perform_lift_set(5)
	var auto_lift := act.step_activities(0.2, Vector3(0.0, -8.0, 2.0))
	t.assert_true(bool(auto_lift.get("lift_anim_active", false)), "reps_completed increment auto-triggers barbell lift animation")

	_free_node(act)
	_free_node(wb)


func _test_consequence_vfx_m2_heatwave_bio_and_kitchen(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	sim.clock.sim_hours = 12.0

	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(sim.layout)

	var vfx := ConsequenceVfx.new()
	t.tree.root.add_child(vfx)
	vfx.setup(sim, wb)

	# 1) Baseline clear noon: M1 + M2 keys all present and calm
	var base := vfx.update_from_sim(0.016)
	t.assert_false(bool(base.get("heatwave_active", true)), "baseline heatwave_active == false")
	t.assert_false(bool(base.get("bio_hazard_active", true)), "baseline bio_hazard_active == false")
	t.assert_false(bool(base.get("kitchen_spoilage_active", true)), "baseline kitchen_spoilage_active == false")
	t.assert_true(base.has("led_energy") and base.has("canopy_color") and base.has("active_beacon_zones"), "M1 VFX summary keys preserved")
	var base_sun_col := wb.get_sun_light().light_color
	var base_sun_energy := wb.get_sun_light().light_energy

	# 2) Heatwave_3d tints SunLight warmer golden-amber and subtly boosts sun energy
	t.assert_true(sim.weather.start_sequence("heatwave_3d", 12.0), "start heatwave_3d sequence")
	var hw := vfx.update_from_sim(0.05)
	t.assert_true(bool(hw.get("heatwave_active", false)), "heatwave_3d sets heatwave_active == true")
	var hw_sun_col := wb.get_sun_light().light_color
	var hw_sun_energy := wb.get_sun_light().light_energy
	t.assert_true(hw_sun_col.b < base_sun_col.b - 0.15, "heatwave shifts SunLight to warmer golden-amber (lower blue)")
	t.assert_near(hw_sun_col.r, 1.0, 0.05, "heatwave SunLight red channel == 1.0")
	t.assert_near(hw_sun_col.g, 0.82, 0.08, "heatwave SunLight green channel near 0.82")
	t.assert_near(hw_sun_col.b, 0.58, 0.08, "heatwave SunLight blue channel near 0.58")
	t.assert_gt(hw_sun_energy, base_sun_energy + 0.05, "heatwave subtly boosts SunLight energy")

	sim.weather.clear_sequence()
	var after_hw := vfx.update_from_sim(0.05)
	t.assert_false(bool(after_hw.get("heatwave_active", true)), "clearing heatwave restores heatwave_active == false")
	t.assert_near(wb.get_sun_light().light_color.b, base_sun_col.b, 0.05, "clearing heatwave restores clear SunLight color")

	# 3) Bio-lab hazard lights & beacons across all 4 benches
	sim.hazards.raise_hazard("bioprint_viability_collapse", "red", "bioprinting_lab", "Viability collapse", 12.0)
	sim.hazards.raise_hazard("regen_culture_contaminated", "red", "regen_lab", "Culture contaminated", 12.0)
	sim.hazards.raise_hazard("womb_bus_failover_fault", "red", "bio_wing", "Womb bus fault", 12.0)
	sim.hazards.raise_hazard("diaper_pinch_force_hazard", "red", "bio_wing", "Pinch force fault", 12.0)
	var bio_res := vfx.update_from_sim(0.05)
	t.assert_true(bool(bio_res.get("bio_hazard_active", false)), "bio hazards set bio_hazard_active == true")
	var bio_zones: Dictionary = bio_res.get("active_beacon_zones", {})
	t.assert_eq(str(bio_zones.get("bioprinting_lab", "")), "red", "bioprinting_lab beacon lit red")
	t.assert_eq(str(bio_zones.get("regen_lab", "")), "red", "regen_lab beacon lit red")
	t.assert_eq(str(bio_zones.get("bio_wing", "")), "red", "bio_wing beacon lit red")
	for bkey in ["bioprinting_lab", "regen_lab", "womb_bench", "diaper_bench"]:
		var bm := wb.bio_bench_materials[bkey] as StandardMaterial3D
		t.assert_true(bm.emission.r > 0.85 and bm.emission.g < 0.30, "bench LED " + bkey + " turns red on critical fault")
		t.assert_gt(bm.emission_energy_multiplier, 1.5, "bench LED " + bkey + " boosts emission energy on fault")

	# 4) Kitchen spoilage warning lights fridge LED & kitchen beacon
	sim.hazards.raise_hazard("kitchen_spoilage", "red", "kitchen", "Cold-chain warm; food spoiled", 12.0)
	sim.hazards.raise_hazard("animal_weather_exposure", "amber", "animal_pen", "Animals exposed", 12.0)
	sim.hazards.raise_hazard("gym_overload_strain", "amber", "gym_rack", "Overload strain", 12.0)
	var k_res := vfx.update_from_sim(0.05)
	t.assert_true(bool(k_res.get("kitchen_spoilage_active", false)), "kitchen_spoilage sets kitchen_spoilage_active == true")
	var k_zones: Dictionary = k_res.get("active_beacon_zones", {})
	t.assert_eq(str(k_zones.get("kitchen", "")), "red", "kitchen hazard beacon lit red")
	t.assert_eq(str(k_zones.get("animal_pen", "")), "amber", "animal_pen hazard beacon lit amber")
	t.assert_eq(str(k_zones.get("gym_rack", "")), "amber", "gym_rack hazard beacon lit amber")
	t.assert_true(wb.kitchen_fridge_material.emission.r > 0.85 and wb.kitchen_fridge_material.emission.g < 0.35, "kitchen_fridge_material turns red on red spoilage")
	t.assert_gt(wb.kitchen_fridge_material.emission_energy_multiplier, 1.5, "kitchen_fridge_material boosts emission on spoilage")

	# 5) Clearing all hazards returns bio bench LEDs, fridge light, and beacons to calm nominal state
	sim.hazards.clear_all()
	var calm := vfx.update_from_sim(0.05)
	t.assert_false(bool(calm.get("bio_hazard_active", true)), "clearing hazards clears bio_hazard_active")
	t.assert_false(bool(calm.get("kitchen_spoilage_active", true)), "clearing hazards clears kitchen_spoilage_active")
	t.assert_true((calm.get("active_beacon_zones", {}) as Dictionary).is_empty(), "clearing hazards clears all active beacons")
	t.assert_true(wb.kitchen_fridge_material.emission.b > 0.5 and wb.kitchen_fridge_material.emission.r < 0.4, "kitchen_fridge_material returns to calm cool cyan")

	# 6) Amber bio sterility breach & WorldBuilder rebuild recovery
	wb.build_initial_campus(sim.layout)
	sim.hazards.raise_hazard("bioprint_sterility_breach", "amber", "bioprinting_lab", "Hood unsterile", 12.0)
	sim.hazards.raise_hazard("diaper_dryer_overheat", "red", "bio_wing", "Dryer overheat", 12.0)
	var post_rebuild := vfx.update_from_sim(0.05)
	t.assert_true(bool(post_rebuild.get("bio_hazard_active", false)), "ConsequenceVfx drives bio_bench_materials after WorldBuilder rebuild")
	var bp_amber := wb.bio_bench_materials["bioprinting_lab"] as StandardMaterial3D
	var dm_red := wb.bio_bench_materials["diaper_bench"] as StandardMaterial3D
	t.assert_true(bp_amber.emission.r > 0.85 and bp_amber.emission.g > 0.45, "bioprint_sterility_breach turns bioprinting LED amber")
	t.assert_true(dm_red.emission.r > 0.85 and dm_red.emission.g < 0.30, "diaper_dryer_overheat turns diaper bench LED red")

	_free_node(vfx)
	_free_node(wb)


func _is_finite_vec3(v: Vector3) -> bool:
	return not (is_nan(v.x) or is_nan(v.y) or is_nan(v.z) or is_inf(v.x) or is_inf(v.y) or is_inf(v.z))


func _assert_webgl2_and_ao_safety(t: TestHarness, root: Node, label: String) -> int:
	var prim_count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			var mat := mi.get_active_material(0)
			if mi.mesh is PrimitiveMesh:
				if mat is StandardMaterial3D:
					t.assert_false(
						(mat as StandardMaterial3D).vertex_color_use_as_albedo,
						"%s PrimitiveMesh %s must have vertex_color_use_as_albedo == false" % [label, mi.name]
					)
				prim_count += 1
			elif mi.mesh is ArrayMesh:
				var am := mi.mesh as ArrayMesh
				if am.get_surface_count() > 0:
					var arrays := am.surface_get_arrays(0)
					if arrays.size() > Mesh.ARRAY_COLOR and arrays[Mesh.ARRAY_COLOR] != null:
						if mat is StandardMaterial3D:
							t.assert_true(
								(mat as StandardMaterial3D).vertex_color_use_as_albedo,
								"%s AO ArrayMesh %s must keep vertex_color_use_as_albedo == true" % [label, mi.name]
							)
		for ch in cur.get_children():
			stack.append(ch)
	return prim_count


func _assert_clean_ascii_labels(t: TestHarness, root: Node, label: String) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is Label3D:
			_assert_ascii_string(t, (cur as Label3D).text, "%s Label3D %s" % [label, cur.name])
		for ch in cur.get_children():
			stack.append(ch)


func _assert_ascii_string(t: TestHarness, text: String, ctx: String) -> void:
	var non_ascii := false
	for i in range(text.length()):
		var code := text.unicode_at(i)
		if code > 127:
			non_ascii = true
			break
	t.assert_false(non_ascii, "clean ASCII only in %s (got: %s)" % [ctx, text])


func _point_inside_any_static_box(root_node: Node, world_pt: Vector3) -> bool:
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is StaticBody3D:
			for ch in cur.get_children():
				if ch is CollisionShape3D and (ch as CollisionShape3D).shape is BoxShape3D:
					var cs := ch as CollisionShape3D
					var box := cs.shape as BoxShape3D
					var xf := WorldBuilder.get_node_world_transform(cs)
					var local_pt := xf.affine_inverse() * world_pt
					var half := box.size * 0.5
					if absf(local_pt.x) < half.x - 0.02 and absf(local_pt.y) < half.y - 0.02 and absf(local_pt.z) < half.z - 0.02:
						return true
		for ch in cur.get_children():
			stack.append(ch)
	return false


func _free_node(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()
