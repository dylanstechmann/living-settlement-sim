extends RefCounted


func run(t: TestHarness) -> void:
	_test_quality_manager_tiers(t)
	_test_world_builder_zones_ao_multimesh_ladders_and_dynamic(t)
	_test_chunked_nav_manager_dirty_only_rebake(t)
	_test_player_controller_camera_movement_climb_mantle_and_ui_capture(t)
	_test_fix_round_1_regressions(t)
	_test_main_scene_instantiation(t)


func _test_quality_manager_tiers(t: TestHarness) -> void:
	var qm := QualityManager.new()
	t.tree.root.add_child(qm)

	var default_tier := qm.detect_default_tier()
	t.assert_contains(["low", "medium", "high"], default_tier, "detect_default_tier returns valid tier")

	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	var sun := DirectionalLight3D.new()
	t.tree.root.add_child(env)
	t.tree.root.add_child(sun)

	var low_cfg := qm.apply_preset("low", env, sun)
	t.assert_eq(qm.current_tier, "low", "current_tier becomes low")
	t.assert_false(sun.shadow_enabled, "low tier disables directional shadows")
	t.assert_false(env.environment.glow_enabled, "low tier disables glow")
	t.assert_eq(str(low_cfg.get("tier", "")), "low", "low preset dict reports tier")

	var med_cfg := qm.apply_preset("medium", env, sun)
	t.assert_eq(qm.current_tier, "medium", "current_tier becomes medium")
	t.assert_true(sun.shadow_enabled, "medium tier enables directional shadows")
	t.assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "medium tier uses 2-split shadows")
	t.assert_true(env.environment.glow_enabled, "medium tier enables subtle glow")
	var med_dist := sun.directional_shadow_max_distance
	var med_glow := env.environment.glow_intensity
	t.assert_eq(str(med_cfg.get("tier", "")), "medium", "medium preset dict reports tier")

	var high_cfg := qm.apply_preset("high", env, sun)
	t.assert_eq(qm.current_tier, "high", "current_tier becomes high")
	t.assert_true(sun.shadow_enabled, "high tier enables directional shadows")
	t.assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "high tier uses 4-split shadows")
	t.assert_gt(sun.directional_shadow_max_distance, med_dist, "high tier shadow distance exceeds medium")
	t.assert_gt(env.environment.glow_intensity, med_glow, "high tier glow intensity exceeds medium")
	t.assert_eq(str(high_cfg.get("tier", "")), "high", "high preset dict reports tier")

	# Verify apply_tier(tier, world_root) works cleanly on WorldBuilder hierarchy & LOD detail group
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(null)

	qm.apply_tier("low", wb)
	t.assert_eq(qm.current_tier, "low", "apply_tier sets low")
	t.assert_false(wb.get_sun_light().shadow_enabled, "apply_tier low disables WorldBuilder sun shadow")
	var detail_nodes := wb.get_detail_prop_nodes()
	t.assert_gt(float(detail_nodes.size()), 0.0, "WorldBuilder exposes detail prop nodes for LOD culling")
	if not detail_nodes.is_empty():
		t.assert_false((detail_nodes[0] as Node3D).visible, "low tier hides optional detail props")

	qm.apply_tier("high", wb)
	t.assert_eq(qm.current_tier, "high", "apply_tier sets high")
	t.assert_true(wb.get_sun_light().shadow_enabled, "apply_tier high enables WorldBuilder sun shadow")
	if not detail_nodes.is_empty():
		t.assert_true((detail_nodes[0] as Node3D).visible, "high tier shows optional detail props")

	_free_node(wb)
	_free_node(sun)
	_free_node(env)
	_free_node(qm)


func _test_world_builder_zones_ao_multimesh_ladders_and_dynamic(t: TestHarness) -> void:
	var layout := CampusLayoutModel.new()
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(layout)

	# Structural root helpers & spawn position
	t.assert_true(wb.get_underground_root() != null, "underground root exists")
	t.assert_true(wb.get_surface_root() != null, "surface root exists")
	t.assert_true(wb.get_grow_room_root() != null, "grow room root exists")
	var spawn := wb.get_spawn_position()
	t.assert_near(spawn.x, 0.0, 0.01, "spawn x == 0.0")
	t.assert_near(spawn.y, -7.9, 0.05, "spawn y == -7.9")
	t.assert_near(spawn.z, 2.0, 0.01, "spawn z == 2.0")

	# Authoritative zone anchors match RobotFleetSim.ZONE_WAYPOINTS
	var required_zones := [
		"central_atrium",
		"grow_room",
		"robot_workshop",
		"drone_lab",
		"bio_wing",
		"bioprinting_lab",
		"regen_lab",
		"kitchen",
		"satellite_desk",
		"utility_core",
		"surface_shaft",
		"surface_yard",
		"animal_pen",
		"sports_court",
		"gym_rack",
		"drone_pad",
		"gig_gate",
	]
	for zid in required_zones:
		var anchor := wb.get_zone_anchor(zid)
		t.assert_true(anchor != null, "zone anchor exists for " + zid)
		if anchor != null:
			var expected: Vector3 = RobotFleetSim.ZONE_WAYPOINTS[zid]
			var anchor_pos := WorldBuilder.get_node_world_transform(anchor).origin
			t.assert_near(anchor_pos.distance_to(expected), 0.0, 0.05, "zone anchor position matches waypoint: " + zid)
		t.assert_eq(wb.get_zone_for_position(RobotFleetSim.ZONE_WAYPOINTS[zid]), zid, "get_zone_for_position resolves " + zid)

	# Static collision bodies present across subsurface & surface zones
	var core_zones := [
		"central_atrium",
		"grow_room",
		"robot_workshop",
		"drone_lab",
		"bio_wing",
		"kitchen",
		"satellite_desk",
		"utility_core",
		"surface_yard",
		"gig_gate",
	]
	for zid in core_zones:
		var anchor := wb.get_zone_anchor(zid)
		t.assert_true(anchor != null, "core zone anchor present: " + zid)
		if anchor != null:
			var collider_count := _count_nonzero_static_colliders(anchor)
			t.assert_gt(float(collider_count), 0.0, "zone has non-zero static collision boxes: " + zid)

	# MultiMeshInstance3D instancing for repeated props (grow racks, solar panels, fixtures, trees/posts)
	var mms := wb.get_multimeshes()
	t.assert_true(mms.size() >= 4, "at least 4 MultiMeshInstance3D batches created")
	var total_instances := 0
	for mm in mms:
		if mm.multimesh != null:
			total_instances += mm.multimesh.instance_count
	t.assert_true(total_instances >= 20, "MultiMesh batches instance >= 20 repeated props")

	# Per-module baked vertex AO verification (vertex_color_use_as_albedo + ARRAY_COLOR)
	var ao_meshes_checked := 0
	var ao_mats_valid := 0
	var mesh_nodes: Array[MeshInstance3D] = []
	_collect_mesh_instances(wb, mesh_nodes)
	t.assert_true(mesh_nodes.size() >= 25, "world contains procedural architectural meshes")
	for mi in mesh_nodes:
		if mi.mesh is ArrayMesh:
			var am: ArrayMesh = mi.mesh
			if am.get_surface_count() > 0:
				var arrays := am.surface_get_arrays(0)
				if arrays.size() > Mesh.ARRAY_COLOR and arrays[Mesh.ARRAY_COLOR] != null:
					var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
					if cols.size() > 0:
						ao_meshes_checked += 1
						var mat := mi.get_active_material(0)
						if mat is StandardMaterial3D and (mat as StandardMaterial3D).vertex_color_use_as_albedo:
							ao_mats_valid += 1
	t.assert_true(ao_meshes_checked >= 15, "procedural meshes bake vertex AO into ARRAY_COLOR")
	t.assert_eq(ao_mats_valid, ao_meshes_checked, "every baked-AO mesh uses StandardMaterial3D vertex_color_use_as_albedo=true")

	# Climbable ladders (at least 2: underground<->surface shaft + surface shed roof ladder)
	var ladders := wb.get_ladders()
	t.assert_true(ladders.size() >= 2, "at least 2 climbable ladder volumes exist")
	var found_shaft_ladder := false
	var found_roof_ladder := false
	for lad in ladders:
		t.assert_true(lad.is_in_group("ladder"), "ladder Area3D is in group 'ladder'")
		var bot_y := float(lad.get_meta("ladder_bottom_y", 999.0))
		var top_y := float(lad.get_meta("ladder_top_y", -999.0))
		if bot_y <= -7.5 and top_y >= -0.2:
			found_shaft_ladder = true
		if bot_y >= -0.5 and top_y >= 2.8:
			found_roof_ladder = true
	t.assert_true(found_shaft_ladder, "underground-to-surface shaft ladder spans y = -8.0..0.0")
	t.assert_true(found_roof_ladder, "surface utility shed roof ladder spans y = 0.0..3.2")

	# Climbable mantle ledges
	var ledges := wb.get_mantle_ledges()
	t.assert_true(ledges.size() >= 2, "at least 2 mantle_ledge volumes exist")
	for lg in ledges:
		t.assert_true(lg.is_in_group("mantle_ledge"), "mantle ledge is in group 'mantle_ledge'")

	# Doorway clearance sanity check: no static wall collider box contains the exact walking center of any underground doorway
	for dw in CampusLayoutModel.DOORWAYS:
		if str(dw.get("level", "")) != "underground":
			continue
		var dw_pos: Vector3 = dw["position"]
		var sample_pt := Vector3(dw_pos.x, dw_pos.y + 1.0, dw_pos.z)
		t.assert_false(
			_point_inside_any_static_box(wb.get_underground_root(), sample_pt),
			"underground doorway center must be unobstructed: " + str(dw["id"])
		)

	# Surface hatch cutout at (0, 0, 8) must NOT be blocked by surface ground slab
	t.assert_false(
		_point_inside_any_static_box(wb.get_surface_root(), Vector3(0.0, -0.1, 8.0)),
		"surface floor slab leaves open 2.4m x 2.4m hatch cutout at (0, 0, 8)"
	)

	# Interactables catalog
	var interactables := wb.get_interactables()
	var inter_ids: Array[String] = []
	for item in interactables:
		inter_ids.append(str(item.get("id", "")))
	for req_inter in ["grow_console", "workshop_terminal", "drone_bench", "satellite_desk", "gig_gate", "surface_shaft_ladder"]:
		t.assert_contains(inter_ids, req_inter, "interactable registered: " + req_inter)

	# Task 8 ConsequenceVfx material hooks
	t.assert_true(wb.grow_led_material is StandardMaterial3D, "grow_led_material exposed for ConsequenceVfx")
	t.assert_true(wb.plant_canopy_material is StandardMaterial3D, "plant_canopy_material exposed for ConsequenceVfx")
	t.assert_true(wb.hazard_beacon_materials.size() >= 4, "hazard_beacon_materials exposed for ConsequenceVfx")

	# Dynamic buildables sync with CampusLayoutModel
	t.assert_eq(wb.sync_dynamic_buildables(layout), 0, "0 dynamic buildables initially")
	var place_res := layout.place_item("hydro_rack_4tier", "underground", Vector3(3.5, -8.0, -2.0), 0.0, Vector3.ONE, null)
	t.assert_true(bool(place_res.get("ok", false)), "layout.place_item succeeds")
	var iid := str(place_res["instance_id"])
	t.assert_eq(wb.sync_dynamic_buildables(layout), 1, "sync_dynamic_buildables spawns 1 node")
	var dyn_node := wb.get_dynamic_buildable_node(iid)
	t.assert_true(dyn_node != null, "dynamic buildable 3D node exists")
	if dyn_node != null:
		t.assert_near(dyn_node.position.x, 3.5, 0.01, "dynamic node x synced")
		t.assert_near(dyn_node.position.y, -8.0, 0.01, "dynamic node y synced")
		t.assert_true(dyn_node.is_in_group("nav_source"), "dynamic buildable tagged in nav_source group")

	layout.move_or_resize_item(iid, Vector3(4.5, -8.0, -3.0), deg_to_rad(90.0), Vector3(1.5, 1.0, 1.0))
	wb.sync_dynamic_buildables(layout)
	dyn_node = wb.get_dynamic_buildable_node(iid)
	if dyn_node != null:
		t.assert_near(dyn_node.position.x, 4.5, 0.01, "dynamic node moved x synced")
		t.assert_near(dyn_node.rotation.y, deg_to_rad(90.0), 0.01, "dynamic node rotation_y synced")

	layout.remove_item(iid)
	t.assert_eq(wb.sync_dynamic_buildables(layout), 0, "removing item removes dynamic 3D node")

	_free_node(wb)


func _test_chunked_nav_manager_dirty_only_rebake(t: TestHarness) -> void:
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(null)

	var nav := ChunkedNavManager.new()
	nav.auto_bake_deferred = false
	t.tree.root.add_child(nav)
	nav.setup_chunks(wb, Vector3(-40.0, -10.0, -40.0), Vector3(40.0, 6.0, 40.0))

	t.assert_true(nav.get_chunk_count() >= 25, "6x6 (or >=25) 16m x 16m nav chunks created")
	t.assert_true(nav.get_chunk_region("0_0") is NavigationRegion3D, "chunk 0_0 is NavigationRegion3D")
	t.assert_true(nav.get_chunk_region("-1_0") is NavigationRegion3D, "chunk -1_0 is NavigationRegion3D")
	t.assert_true(nav.get_chunk_region("1_0") is NavigationRegion3D, "chunk 1_0 is NavigationRegion3D")
	t.assert_eq(nav.get_dirty_chunk_keys().size(), 0, "no chunks dirty before mutation")
	t.assert_eq(nav.rebaked_chunk_count, 0, "rebaked_chunk_count starts at 0")

	# Mark ONLY "0_0" dirty
	nav.mark_chunks_dirty(["0_0"])
	t.assert_true(nav.is_chunk_dirty("0_0"), "chunk 0_0 marked dirty")
	t.assert_false(nav.is_chunk_dirty("1_0"), "untouched chunk 1_0 remains clean")
	t.assert_false(nav.is_chunk_dirty("-1_0"), "untouched chunk -1_0 remains clean")
	t.assert_eq(nav.get_dirty_chunk_keys(), ["0_0"], "only chunk 0_0 is queued")

	var baked := nav.rebake_dirty_chunks(true)
	t.assert_eq(baked, 1, "rebake_dirty_chunks rebakes exactly 1 chunk")
	t.assert_eq(nav.rebaked_chunk_count, 1, "rebaked_chunk_count == 1")
	t.assert_eq(nav.last_rebaked_chunks, ["0_0"], "last_rebaked_chunks contains only 0_0")
	t.assert_eq(nav.get_dirty_chunk_keys().size(), 0, "dirty queue cleared after rebake")
	t.assert_eq(nav.rebake_dirty_chunks(true), 0, "second rebake with no dirty chunks is a no-op")

	# Wire CampusLayoutModel.layout_changed -> ChunkedNavManager.mark_chunks_dirty
	var layout := CampusLayoutModel.new()
	nav.connect_layout(layout)
	layout.place_item("storage_shelf", "underground", Vector3(-12.0, -8.0, 2.0), 0.0, Vector3.ONE, null)
	t.assert_eq(nav.get_dirty_chunk_keys(), ["-1_0"], "layout placement marks only intersecting chunk -1_0")
	var baked2 := nav.rebake_dirty_chunks(true)
	t.assert_eq(baked2, 1, "only chunk -1_0 rebaked after layout placement")
	t.assert_eq(nav.last_rebaked_chunks, ["-1_0"], "last_rebaked_chunks == ['-1_0']")
	t.assert_eq(nav.rebaked_chunk_count, 2, "cumulative rebaked_chunk_count == 2")

	_free_node(nav)
	_free_node(wb)


func _test_player_controller_camera_movement_climb_mantle_and_ui_capture(t: TestHarness) -> void:
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(null)

	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()
	player.position = wb.get_spawn_position()

	# Core node composition
	var col := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
	t.assert_true(col != null and col.shape is CapsuleShape3D, "PlayerController has CapsuleShape3D collider")
	if col != null and col.shape is CapsuleShape3D:
		var cap := col.shape as CapsuleShape3D
		t.assert_near(cap.radius, 0.42, 0.01, "player capsule radius == 0.42 m")
		t.assert_near(cap.height, 1.75, 0.01, "player capsule height == 1.75 m")
	t.assert_true(player.get_node_or_null("CameraPivot/SpringArm3D") is SpringArm3D, "Fable-II SpringArm3D exists")
	t.assert_true(player.get_camera() is Camera3D, "Camera3D exists")

	# Camera toggle (3rd <-> 1st person) + avatar visibility
	t.assert_eq(player.camera_mode, "third_person", "default camera_mode is third_person")
	t.assert_true(player.is_avatar_visible(), "avatar visible in third_person")
	player.toggle_camera_mode()
	t.assert_eq(player.camera_mode, "first_person", "toggle_camera_mode flips to first_person")
	t.assert_false(player.is_avatar_visible(), "avatar hidden in first_person")
	player.toggle_camera_mode()
	t.assert_eq(player.camera_mode, "third_person", "toggle_camera_mode flips back to third_person")
	t.assert_true(player.is_avatar_visible(), "avatar visible again in third_person")

	# WASD movement & sprint
	var start_pos := player.position
	player.set_grounded_override(true)
	player.step_controller(0.1, {"move": Vector2(0.0, 1.0), "sprint": false})
	var walk_speed := Vector2(player.velocity.x, player.velocity.z).length()
	t.assert_gt(walk_speed, 1.0, "forward movement produces horizontal speed")
	t.assert_true(player.position.z < start_pos.z - 0.05, "forward movement advances along -Z")

	player.step_controller(0.1, {"move": Vector2(0.0, 1.0), "sprint": true})
	var sprint_speed := Vector2(player.velocity.x, player.velocity.z).length()
	t.assert_gt(sprint_speed, walk_speed + 0.5, "sprint moves faster than walk")

	# Coyote time (0.12 s) & jump buffer (0.12 s)
	player.velocity = Vector3.ZERO
	player.set_grounded_override(true)
	player.step_controller(0.02, {})
	# Leave ground for 0.08 s (< 0.12 s coyote window) -> jump succeeds
	player.set_grounded_override(false)
	player.step_controller(0.08, {})
	player.step_controller(0.02, {"jump_just_pressed": true})
	t.assert_gt(player.velocity.y, 2.0, "coyote jump succeeds within 0.12 s of leaving ground")

	# Exhaust coyote time (> 0.15 s airborne) -> jump ignored, then landing within buffer triggers buffered jump
	player.velocity = Vector3.ZERO
	player.set_grounded_override(false)
	player.step_controller(0.20, {})
	player.step_controller(0.02, {"jump_just_pressed": true})
	t.assert_true(player.velocity.y <= 0.0, "mid-air jump outside coyote window does not immediately launch")
	player.set_grounded_override(true)
	player.step_controller(0.04, {})
	t.assert_gt(player.velocity.y, 2.0, "buffered jump triggers automatically upon landing within 0.12 s")
	player.set_grounded_override(false)

	# Review Focus #5: UI hotkey capture blocks WASD, V, B, E, T, Space completely
	var signal_hits := {"build": 0, "chat": 0, "interact": 0, "cam": 0}
	player.build_mode_toggle_requested.connect(func(): signal_hits["build"] += 1)
	player.chat_open_requested.connect(func(): signal_hits["chat"] += 1)
	player.interact_requested.connect(func(_d: Dictionary): signal_hits["interact"] += 1)
	player.camera_mode_changed.connect(func(_m: String): signal_hits["cam"] += 1)

	player.set_ui_captures_input(true)
	t.assert_true(player.ui_captures_input, "ui_captures_input == true")
	t.assert_true(player.ui_input_captured, "ui_input_captured alias == true")

	var frozen_pos := player.position
	var frozen_cam := player.camera_mode
	player.set_grounded_override(true)
	player.step_controller(0.1, {"move": Vector2(0.5, 1.0), "sprint": true, "jump_just_pressed": true})
	t.assert_near(player.velocity.x, 0.0, 1e-4, "ui_captures_input blocks X velocity")
	t.assert_near(player.velocity.z, 0.0, 1e-4, "ui_captures_input blocks Z velocity")
	t.assert_true(player.velocity.y <= 0.0, "ui_captures_input blocks jump velocity")
	t.assert_near(player.position.x, frozen_pos.x, 1e-4, "ui_captures_input freezes X position")
	t.assert_near(player.position.z, frozen_pos.z, 1e-4, "ui_captures_input freezes Z position")

	for action_name in ["toggle_camera", "toggle_build", "interact", "open_chat", "jump"]:
		var ev := InputEventAction.new()
		ev.action = action_name
		ev.pressed = true
		t.assert_false(player.handle_hotkey_event(ev), "ui_captures_input ignores action " + action_name)
	t.assert_eq(player.camera_mode, frozen_cam, "V hotkey blocked while UI captures input")
	t.assert_eq(signal_hits["build"], 0, "B hotkey blocked while UI captures input")
	t.assert_eq(signal_hits["chat"], 0, "T hotkey blocked while UI captures input")
	t.assert_eq(signal_hits["interact"], 0, "E hotkey blocked while UI captures input")
	t.assert_eq(signal_hits["cam"], 0, "camera_mode_changed not emitted while UI captures input")

	# Release UI capture -> hotkeys & movement work again
	player.set_ui_input_captured(false)
	t.assert_false(player.ui_captures_input, "set_ui_input_captured(false) clears capture")
	var cam_ev := InputEventAction.new()
	cam_ev.action = "toggle_camera"
	cam_ev.pressed = true
	t.assert_true(player.handle_hotkey_event(cam_ev), "V hotkey works after UI capture released")
	t.assert_eq(player.camera_mode, "first_person", "V hotkey toggled camera to first_person")
	var build_ev := InputEventAction.new()
	build_ev.action = "toggle_build"
	build_ev.pressed = true
	t.assert_true(player.handle_hotkey_event(build_ev), "B hotkey works after UI capture released")
	t.assert_eq(signal_hits["build"], 1, "B hotkey emitted build_mode_toggle_requested")
	player.toggle_camera_mode()  # return to third_person

	# Ladder climbing: climb underground -> surface shaft at (0.7, -7.8, 8.0) facing rungs (+X)
	player.set_grounded_override(true)
	player.position = Vector3(0.7, -7.8, 8.0)
	player.look_at_horizontal(Vector3(1.12, -7.8, 8.0))
	player.velocity = Vector3.ZERO
	var y_before_climb := player.position.y
	for _i in range(10):
		player.step_controller(0.1, {"move": Vector2(0.0, 1.0)})
	t.assert_true(player.is_climbing, "ladder climbing stays active mid-shaft")
	t.assert_gt(player.position.y, y_before_climb + 1.5, "climbing ascends shaft vertically")
	# Continue climbing until automatic dismount onto surface landing
	for _i in range(40):
		player.step_controller(0.1, {"move": Vector2(0.0, 1.0)})
		if not player.is_climbing:
			break
	t.assert_true(player.position.y >= -0.25, "climbing shaft reaches surface level y = 0.0")
	t.assert_false(player.is_climbing, "player dismounts cleanly at top of shaft")

	# Also verify climbing the exterior surface utility shed ladder onto flat roof (y = 0.0 -> 3.2 m)
	player.position = Vector3(-7.5, 0.1, -0.45)
	player.look_at_horizontal(Vector3(-7.5, 0.1, -0.90))
	player.velocity = Vector3.ZERO
	for _i in range(25):
		player.step_controller(0.1, {"move": Vector2(0.0, 1.0)})
		if not player.is_climbing and player.position.y > 2.5:
			break
	t.assert_true(player.position.y >= 3.0, "shed ladder climbs onto flat climbable roof y = 3.2 m")
	t.assert_false(player.is_climbing, "player dismounts cleanly onto shed roof")

	# Ledge mantling onto climbable crate/shed ledge
	var ledges := wb.get_mantle_ledges()
	t.assert_true(ledges.size() > 0, "world provides mantle_ledge for mantle test")
	if not ledges.is_empty():
		var ledge: Node3D = ledges[0]
		var ledge_world := WorldBuilder.get_node_world_transform(ledge).origin
		var approach_pos: Vector3 = ledge.get_meta("mantle_approach_pos", ledge_world + Vector3(0.0, 0.0, 1.0))
		var target_top_y: float = float(ledge.get_meta("ledge_top_y", ledge_world.y + 1.1))
		player.position = approach_pos
		player.velocity = Vector3.ZERO
		player.look_at_horizontal(ledge_world)
		t.assert_true(player.can_mantle(), "can_mantle() detects climbable ledge in front of player")
		var started := player.try_mantle()
		t.assert_true(started, "try_mantle() initiates ledge mantle")
		for _i in range(8):
			player.step_controller(0.05, {})
		t.assert_near(player.position.y, target_top_y, 0.2, "mantling elevates player onto ledge top")

	# Interactable focus near grow_console
	player.position = Vector3(-10.5, -8.0, -2.5)
	player.look_at_horizontal(Vector3(-9.6, -8.0, -2.5))
	var focused := player.get_focused_interactable()
	t.assert_eq(str(focused.get("id", "")), "grow_console", "get_focused_interactable detects grow_console")
	t.assert_true(not str(focused.get("prompt", "")).is_empty(), "focused interactable has display prompt")

	# Apply nudge helper (Build Mode overlap push-out)
	var pre_nudge := player.position
	player.apply_nudge(Vector3(1.25, 0.0, -0.5))
	t.assert_near(player.position.x, pre_nudge.x + 1.25, 0.05, "apply_nudge displaces X")
	t.assert_near(player.position.z, pre_nudge.z - 0.5, 0.05, "apply_nudge displaces Z")

	# Mobile touch virtual input hooks
	player.set_virtual_move_input(Vector2(0.0, 0.8))
	player.set_virtual_look_delta(Vector2(0.15, -0.05))
	var vstate := player.get_virtual_input_state()
	t.assert_near((vstate["move"] as Vector2).y, 0.8, 1e-4, "virtual move state stored")
	player.set_grounded_override(true)
	var yaw_before := player.rotation.y
	player.step_controller(0.1, {})
	t.assert_true(not is_equal_approx(player.rotation.y, yaw_before), "virtual look delta rotates player yaw")
	player.set_virtual_move_input(Vector2.ZERO)

	_free_node(player)
	_free_node(wb)


func _test_fix_round_1_regressions(t: TestHarness) -> void:
	var wb := WorldBuilder.new()
	wb.auto_build_on_ready = false
	t.tree.root.add_child(wb)
	wb.build_initial_campus(null)

	# 1) Critical #1 + Important #2: NavMesh border_size >= agent_radius, expanded AABB, real boundary stitch at x = 0.0
	var nav := ChunkedNavManager.new()
	nav.auto_bake_deferred = false
	t.tree.root.add_child(nav)
	nav.setup_chunks(wb, Vector3(-40.0, -10.0, -40.0), Vector3(40.0, 6.0, 40.0))

	var reg0 := nav.get_chunk_region("0_0")
	var reg_m1 := nav.get_chunk_region("-1_0")
	t.assert_true(reg0 != null and reg_m1 != null, "chunks 0_0 and -1_0 exist")
	if reg0 != null and reg_m1 != null:
		var nm0 := reg0.navigation_mesh
		var nmm1 := reg_m1.navigation_mesh
		t.assert_true(nm0.border_size >= nm0.agent_radius, "chunk 0_0 border_size >= agent_radius")
		t.assert_near(nm0.filter_baking_aabb.position.x, -nm0.border_size, 1e-4, "chunk 0_0 AABB expanded west by border_size")
		t.assert_near(nm0.filter_baking_aabb.size.x, ChunkedNavManager.CHUNK_SIZE_M + 2.0 * nm0.border_size, 1e-4, "chunk 0_0 AABB width includes 2 * border_size")
		t.assert_false(nav.should_use_async_bake(true), "sync_for_test forces synchronous bake")
		t.assert_false(nav.should_use_async_bake(false), "headless forces synchronous bake")

		# Bake real Recast chunks via ChunkedNavManager.rebake_dirty_chunks(true) and verify x = 0.0 stitch + cross-chunk path!
		nav.mark_chunks_dirty(["-1_0", "0_0", "-1_-1", "0_-1", "-2_0", "1_0"])
		t.assert_eq(nav.rebake_dirty_chunks(true), 6, "rebakes 6 cross-campus corridor chunks")
		t.assert_gt(float(nm0.get_polygon_count()), 0.0, "chunk 0_0 bakes walkable polygons")
		t.assert_gt(float(nmm1.get_polygon_count()), 0.0, "chunk -1_0 bakes walkable polygons")
		var min_x_0 := INF
		for v in nm0.get_vertices():
			min_x_0 = minf(min_x_0, v.x)
		var max_x_m1 := -INF
		for v in nmm1.get_vertices():
			max_x_m1 = maxf(max_x_m1, v.x)
		t.assert_near(min_x_0, 0.0, 0.25, "chunk 0_0 baked vertices reach shared x = 0.0 boundary")
		t.assert_near(max_x_m1, 0.0, 0.25, "chunk -1_0 baked vertices reach shared x = 0.0 boundary")
		t.assert_true((min_x_0 - max_x_m1) <= 0.25, "chunk boundary gap at x = 0.0 is within edge_connection_margin")

		var map_rid := reg0.get_navigation_map()
		var prev_async := NavigationServer3D.map_get_use_async_iterations(map_rid)
		NavigationServer3D.map_set_use_async_iterations(map_rid, false)
		NavigationServer3D.map_force_update(map_rid)
		var atrium_path := NavigationServer3D.map_get_path(map_rid, Vector3(-4.0, -8.0, 2.0), Vector3(4.0, -8.0, 2.0), true)
		t.assert_true(atrium_path.size() >= 2, "NavigationServer3D stitches path across x = 0.0 inside Central Atrium")
		if not atrium_path.is_empty():
			t.assert_true(atrium_path[atrium_path.size() - 1].distance_to(Vector3(4.0, -8.0, 2.0)) <= 1.0, "atrium cross-chunk path reaches (4, -8, 2)")
		var cross_path := NavigationServer3D.map_get_path(map_rid, Vector3(-15.0, -8.0, 0.0), Vector3(15.0, -8.0, 0.0), true)
		t.assert_true(cross_path.size() >= 2, "NavigationServer3D finds cross-chunk path from Grow Room to Robot Workshop")
		if not cross_path.is_empty():
			t.assert_true(cross_path[cross_path.size() - 1].distance_to(Vector3(15.0, -8.0, 0.0)) <= 1.2, "cross-chunk path reaches Robot Workshop")
		NavigationServer3D.map_set_use_async_iterations(map_rid, prev_async)

	# 2) Critical #2 + Important #4: Ladder climb-column capsule clearance, x = 0 non-abduction, & grounded downward descent
	for lad in wb.get_ladders():
		var lid := str(lad.get_meta("ladder_id", ""))
		t.assert_true(lad.has_meta("ladder_climb_column"), "ladder exposes ladder_climb_column: " + lid)
		var col_xz: Vector2 = lad.get_meta("ladder_climb_column", Vector2.ZERO)
		var bot_y := float(lad.get_meta("ladder_bottom_y", 0.0))
		var top_y := float(lad.get_meta("ladder_top_y", 0.0))
		var clearance_root := wb.get_underground_root() if bot_y < -3.0 else wb.get_surface_root()
		var sample_y := bot_y + 0.15
		var blocked_sample := false
		while sample_y <= top_y - 0.10:
			if _capsule_intersects_any_static_box(clearance_root, Vector3(col_xz.x, sample_y, col_xz.y), PlayerController.CAPSULE_RADIUS_M, PlayerController.CAPSULE_HEIGHT_M):
				blocked_sample = true
				break
			sample_y += 0.35
		t.assert_false(blocked_sample, "ladder climb column clear for 0.42 m capsule along full height: " + lid)

	var player := PlayerController.new()
	t.tree.root.add_child(player)
	player.ensure_initialized()

	# Walking straight south down x = 0.0 through the shaft bay toward satellite_desk MUST NOT hijack onto shaft ladder
	player.set_grounded_override(true)
	player.position = Vector3(0.0, -8.0, 5.5)
	player.rotation.y = PI  # face +Z south
	player.velocity = Vector3.ZERO
	var abducted := false
	for _i in range(45):
		player.step_controller(0.05, {"move": Vector2(0.0, 1.0)})
		if player.is_climbing:
			abducted = true
			break
	t.assert_false(abducted, "walking south along x = 0.0 does not accidentally grab SurfaceAccessShaftLadder")
	t.assert_gt(player.position.z, 10.5, "walking south along x = 0.0 smoothly reaches satellite_desk")

	# Grounded downward descent from top of SurfaceAccessShaftLadder (world (0.0, 0.05, 6.25)) using S
	player.position = Vector3(0.0, 0.05, 6.25)
	player.rotation.y = 0.0
	player.velocity = Vector3.ZERO
	player.set_grounded_override(true)
	player.step_controller(0.05, {"move": Vector2(0.0, -1.0)})
	t.assert_true(player.is_climbing, "pressing S while grounded at top of surface hatch engages ladder descent")
	for _i in range(40):
		player.step_controller(0.1, {"move": Vector2(0.0, -1.0)})
		if not player.is_climbing:
			break
	t.assert_true(player.position.y <= -7.7, "descending surface shaft ladder reaches underground atrium floor")
	t.assert_false(player.is_climbing, "dismounts cleanly at bottom of surface shaft ladder")

	# Grounded downward descent from top of UtilityShedRoofLadder (world (-7.5, 3.22, -1.35)) using S
	player.position = Vector3(-7.5, 3.22, -1.35)
	player.velocity = Vector3.ZERO
	player.set_grounded_override(true)
	player.step_controller(0.05, {"move": Vector2(0.0, -1.0)})
	t.assert_true(player.is_climbing, "pressing S while grounded on shed roof engages ladder descent")
	for _i in range(25):
		player.step_controller(0.1, {"move": Vector2(0.0, -1.0)})
		if not player.is_climbing:
			break
	t.assert_true(player.position.y <= 0.25, "descending shed roof ladder reaches ground level")
	t.assert_false(player.is_climbing, "dismounts cleanly at bottom of shed ladder")

	# 3) Critical #3: Mezzanine stair railing clearance & walkable ramp slope <= 40 deg
	var atrium := wb.get_zone_anchor("central_atrium")
	var ramp := atrium.get_node_or_null("Mezzanine_StairRamp") as StaticBody3D
	t.assert_true(ramp != null, "Mezzanine_StairRamp StaticBody3D exists")
	if ramp != null:
		t.assert_true(ramp.is_in_group("nav_source"), "Mezzanine_StairRamp is in nav_source group")
		var slope_deg := float(ramp.get_meta("slope_deg", 90.0))
		t.assert_true(slope_deg > 10.0 and slope_deg <= 40.0, "Mezzanine_StairRamp slope <= 40 deg (walkable)")
		t.assert_true(slope_deg < rad_to_deg(player.floor_max_angle), "Mezzanine_StairRamp slope < player.floor_max_angle")
	var step0 := atrium.get_node_or_null("Mezzanine_Step_0")
	t.assert_true(step0 is MeshInstance3D, "visual stair steps are MeshInstance3D without jarring riser colliders")
	# Top of stair landing at x = -6.55, z = -7.3, y = -3.7 (local y = +4.3) must NOT be blocked by Mezzanine_Railing
	t.assert_false(
		_point_inside_any_static_box(atrium, Vector3(-6.55, -3.7, -7.3)),
		"Mezzanine_Railing leaves stair landing at z = -7.3 unobstructed"
	)

	# 4) Critical #4: Dynamic buildable mantle metadata on create, move, resize & group membership toggle
	var layout := CampusLayoutModel.new()
	var bench_res := layout.place_item("lab_workbench", "underground", Vector3(3.0, -8.0, 2.0), 0.0, Vector3.ONE, null)
	t.assert_true(bool(bench_res.get("ok", false)), "place lab_workbench succeeds")
	var bid := str(bench_res["instance_id"])
	wb.sync_dynamic_buildables(layout)
	var bnode := wb.get_dynamic_buildable_node(bid)
	t.assert_true(bnode != null and bnode.is_in_group("mantle_ledge"), "0.95 m lab_workbench joins mantle_ledge group")
	if bnode != null:
		t.assert_near(float(bnode.get_meta("ledge_top_y", 0.0)), -7.05, 0.01, "dynamic buildable ledge_top_y == pos.y + size_m.y (-7.05)")
		var stand_pos: Vector3 = bnode.get_meta("ledge_stand_pos", Vector3.ZERO)
		t.assert_near(stand_pos.y, -7.02, 0.01, "dynamic buildable ledge_stand_pos.y == top_y + 0.03")

		# Player mantling onto dynamic buildable lands at TRUE top (-7.02), not half-height (-7.52)
		player.position = Vector3(3.0, -8.0, 3.1)
		player.look_at_horizontal(Vector3(3.0, -8.0, 2.0))
		player.velocity = Vector3.ZERO
		t.assert_true(player.can_mantle(), "player can_mantle onto dynamic lab_workbench")
		t.assert_true(player.try_mantle(), "player try_mantle onto dynamic lab_workbench succeeds")
		for _i in range(8):
			player.step_controller(0.05, {})
		t.assert_near(player.position.y, -7.02, 0.05, "mantling dynamic buildable elevates player to true top_y")

		# Move & resize within [0.7, 2.3] -> metadata updates
		layout.move_or_resize_item(bid, Vector3(4.0, -8.0, 2.5), 0.0, Vector3(1.0, 1.6, 1.0))
		wb.sync_dynamic_buildables(layout)
		t.assert_true(bnode.is_in_group("mantle_ledge"), "resized 1.52 m workbench remains in mantle_ledge")
		t.assert_near(float(bnode.get_meta("ledge_top_y", 0.0)), -6.48, 0.01, "resized dynamic buildable updates ledge_top_y")
		var stand2: Vector3 = bnode.get_meta("ledge_stand_pos", Vector3.ZERO)
		t.assert_near(stand2.x, 4.0, 0.01, "moved dynamic buildable updates ledge_stand_pos.x")
		t.assert_near(stand2.y, -6.45, 0.01, "resized dynamic buildable updates ledge_stand_pos.y")

		# Resize taller than 2.3 m -> removed from mantle_ledge group
		layout.move_or_resize_item(bid, Vector3(4.0, -8.0, 2.5), 0.0, Vector3(1.0, 3.0, 1.0))
		wb.sync_dynamic_buildables(layout)
		t.assert_false(bnode.is_in_group("mantle_ledge"), "tall resized buildable (>2.3 m) removed from mantle_ledge")
		t.assert_false(bnode.has_meta("ledge_top_y"), "tall resized buildable clears stale ledge_top_y")

		# Resize back into [0.7, 2.3] -> re-added with fresh metadata
		layout.move_or_resize_item(bid, Vector3(4.0, -8.0, 2.5), 0.0, Vector3(1.0, 1.2, 1.0))
		wb.sync_dynamic_buildables(layout)
		t.assert_true(bnode.is_in_group("mantle_ledge"), "re-shortened buildable re-joins mantle_ledge")
		t.assert_near(float(bnode.get_meta("ledge_top_y", 0.0)), -6.86, 0.01, "re-shortened buildable sets accurate ledge_top_y")

	# 5) Important #1: LineEdit.grab_focus() blocks WASD/Space/V/B/E/T even when ui_captures_input == false
	player.set_ui_captures_input(false)
	var le := LineEdit.new()
	t.tree.root.add_child(le)
	le.grab_focus()
	t.assert_true(player.is_ui_input_captured(), "LineEdit.grab_focus() makes is_ui_input_captured() == true")
	var cam_before := player.camera_mode
	var pos_before := player.position
	player.velocity = Vector3.ZERO
	player.set_grounded_override(true)
	player.step_controller(0.1, {"move": Vector2(0.0, 1.0), "jump_just_pressed": true})
	t.assert_near(player.velocity.length(), 0.0, 1e-4, "LineEdit focus freezes player movement and jump velocity")
	t.assert_near(player.position.distance_to(pos_before), 0.0, 1e-4, "LineEdit focus freezes player position")
	for act in ["toggle_camera", "toggle_build", "interact", "open_chat", "jump"]:
		var ev := InputEventAction.new()
		ev.action = act
		ev.pressed = true
		t.assert_false(player.handle_hotkey_event(ev), "LineEdit focus blocks hotkey action " + act)
	t.assert_eq(player.camera_mode, cam_before, "LineEdit focus prevents camera mode toggle")
	le.release_focus()
	t.assert_false(player.is_ui_input_captured(), "releasing LineEdit focus restores player controls")
	_free_node(le)

	# 6) Important #5: AvatarRig BoxMesh materials are WebGL 2 safe (vertex_color_use_as_albedo == false)
	var avatar_rig := player.get_node_or_null("AvatarRig")
	t.assert_true(avatar_rig != null, "AvatarRig exists")
	if avatar_rig != null:
		var checked_parts := 0
		for ch in avatar_rig.get_children():
			if ch is MeshInstance3D:
				var mi := ch as MeshInstance3D
				var mat := mi.get_active_material(0)
				if mi.mesh is BoxMesh and mat is StandardMaterial3D:
					t.assert_false((mat as StandardMaterial3D).vertex_color_use_as_albedo, "AvatarRig BoxMesh does not enable vertex_color_use_as_albedo: " + mi.name)
					checked_parts += 1
		t.assert_true(checked_parts >= 6, "checked all AvatarRig BoxMesh materials for WebGL 2 safety")

	# 7) Important #3: Underground zero z-fighting & closed SW/SE vestibule ceilings
	var floor_atrium := atrium.get_node_or_null("Floor_Atrium/CollisionShape3D") as CollisionShape3D
	var sat_anchor := wb.get_zone_anchor("satellite_desk")
	var floor_sat := sat_anchor.get_node_or_null("Floor_SatDesk/CollisionShape3D") as CollisionShape3D
	t.assert_true(floor_atrium != null and floor_sat != null, "Floor_Atrium and Floor_SatDesk exist")
	if floor_atrium != null and floor_sat != null:
		var a_max_z := WorldBuilder.get_node_world_transform(floor_atrium).origin.z + (floor_atrium.shape as BoxShape3D).size.z * 0.5
		var s_min_z := WorldBuilder.get_node_world_transform(floor_sat).origin.z - (floor_sat.shape as BoxShape3D).size.z * 0.5
		t.assert_true(a_max_z <= s_min_z + 1e-4, "Floor_Atrium and Floor_SatDesk do not overlap in Z")
	t.assert_true(atrium.get_node_or_null("Ceil_Vestibule_SW") != null, "Ceil_Vestibule_SW closes SW vestibule")
	t.assert_true(atrium.get_node_or_null("Ceil_Vestibule_SE") != null, "Ceil_Vestibule_SE closes SE vestibule")
	t.assert_true(atrium.get_node_or_null("Bulkhead_Vestibule_SW") != null, "Bulkhead_Vestibule_SW closes upper atrium drop")
	t.assert_true(atrium.get_node_or_null("Bulkhead_Vestibule_SE") != null, "Bulkhead_Vestibule_SE closes upper atrium drop")
	t.assert_true(wb.get_zone_anchor("kitchen").get_node_or_null("Wall_Kitchen_E_North") == null, "coplanar Wall_Kitchen_E_North removed")
	t.assert_true(wb.get_zone_anchor("utility_core").get_node_or_null("Wall_Utility_W_North") == null, "coplanar Wall_Utility_W_North removed")

	player.queue_free()
	_free_node(nav)
	_free_node(wb)


func _test_main_scene_instantiation(t: TestHarness) -> void:
	var packed := ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(packed is PackedScene, "res://scenes/main.tscn loads as PackedScene")
	if not (packed is PackedScene):
		return
	var main := (packed as PackedScene).instantiate()
	t.assert_true(main is Node3D, "main.tscn root is Node3D")
	t.tree.root.add_child(main)

	for child_name in [
		"QualityManager",
		"WorldBuilder",
		"ChunkedNavManager",
		"Player",
		"DynamicItems",
		"Robots",
		"ConsequenceVfx",
		"HudLayer",
	]:
		t.assert_true(main.get_node_or_null(child_name) != null, "main.tscn has child node: " + child_name)

	var qm := main.get_node_or_null("QualityManager")
	var wb := main.get_node_or_null("WorldBuilder")
	var nav := main.get_node_or_null("ChunkedNavManager")
	var player := main.get_node_or_null("Player")
	var hud := main.get_node_or_null("HudLayer")

	t.assert_true(qm is QualityManager, "QualityManager uses QualityManager script")
	t.assert_true(wb is WorldBuilder, "WorldBuilder uses WorldBuilder script")
	t.assert_true(nav is ChunkedNavManager, "ChunkedNavManager uses ChunkedNavManager script")
	t.assert_true(player is PlayerController, "Player uses PlayerController script")
	t.assert_true(hud is CanvasLayer, "HudLayer is CanvasLayer")

	if player is PlayerController:
		var p := player as PlayerController
		t.assert_near(p.position.y, -7.9, 0.15, "Player spawns at underground atrium floor height")

	_free_node(main)


func _free_node(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()


func _count_nonzero_static_colliders(root_node: Node) -> int:
	var count := 0
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is StaticBody3D:
			for ch in cur.get_children():
				if ch is CollisionShape3D and (ch as CollisionShape3D).shape != null:
					var sh := (ch as CollisionShape3D).shape
					if sh is BoxShape3D:
						var sz := (sh as BoxShape3D).size
						if sz.x > 0.01 and sz.y > 0.01 and sz.z > 0.01:
							count += 1
					else:
						count += 1
		for ch in cur.get_children():
			stack.append(ch)
	return count


func _collect_mesh_instances(root_node: Node, out: Array[MeshInstance3D]) -> void:
	if root_node is MeshInstance3D:
		out.append(root_node as MeshInstance3D)
	for ch in root_node.get_children():
		_collect_mesh_instances(ch, out)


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


func _capsule_intersects_any_static_box(root_node: Node, feet_world: Vector3, radius: float, height: float) -> bool:
	var y_min := feet_world.y + 0.05
	var y_max := feet_world.y + height - 0.05
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is StaticBody3D:
			for ch in cur.get_children():
				if ch is CollisionShape3D and (ch as CollisionShape3D).shape is BoxShape3D:
					var cs := ch as CollisionShape3D
					var box := cs.shape as BoxShape3D
					var xf := WorldBuilder.get_node_world_transform(cs)
					var half := box.size * 0.5
					# Axis-aligned / yawed box AABB test against capsule vertical interval and XZ circle
					var box_y_min := xf.origin.y - half.y
					var box_y_max := xf.origin.y + half.y
					if box_y_max <= y_min or box_y_min >= y_max:
						continue
					var dx := maxf(0.0, absf(feet_world.x - xf.origin.x) - half.x)
					var dz := maxf(0.0, absf(feet_world.z - xf.origin.z) - half.z)
					if dx * dx + dz * dz < (radius - 0.01) * (radius - 0.01):
						return true
		for ch in cur.get_children():
			stack.append(ch)
	return false
