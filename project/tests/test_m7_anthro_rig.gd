extends RefCounted


func run(t: TestHarness) -> void:
	_test_golden_fk_and_51_couplings(t)
	_test_multimesh_lods_webgl2_array_color_and_wrap_hook(t)
	_test_coverings_toggles_leaks_and_isolated_skull_overheat(t)
	_test_six_slot_modular_part_accents(t)
	_test_save_v4_to_v5_migration_and_roundtrip(t)
	_test_motion_clips_view_modes_hud_and_bridge(t)


func _test_golden_fk_and_51_couplings(t: TestHarness) -> void:
	var rig := AnthroRig.new()
	t.tree.root.add_child(rig)
	t.assert_true(rig.setup("high", "all"), "AnthroRig.setup succeeds")

	var manifest := AnthroRig.get_rig_manifest()
	var golden: Array = manifest.get("golden_fk", [])
	var couplings: Array = manifest.get("equality_couplings", [])
	t.assert_eq(golden.size(), 10, "rig-manifest.json has all 10 golden_fk poses")
	t.assert_eq(couplings.size(), 51, "rig-manifest.json has all 51 equality_couplings")

	var max_coup_err := 0.0
	var max_pos_err := 0.0
	var max_ang_err := 0.0
	var max_site_err := 0.0

	for sample_var in golden:
		var sample: Dictionary = sample_var
		var q_ref: Array = sample["qpos"]
		t.assert_eq(q_ref.size(), 129, "golden pose has 129 qpos values: " + str(sample["name"]))

		# Non-circular coupling test: zero out ALL 51 active driven joints before running apply_couplings & FK!
		var q_zeroed := PackedFloat64Array()
		q_zeroed.resize(q_ref.size())
		for i in range(q_ref.size()):
			q_zeroed[i] = float(q_ref[i])
		for eq_var in couplings:
			var eq: Dictionary = eq_var
			if bool(eq.get("active", true)):
				q_zeroed[int(eq["driven_qposadr"])] = 0.0

		var q_solved := AnthroRig.apply_couplings(q_zeroed)
		for eq_var in couplings:
			var eq: Dictionary = eq_var
			if bool(eq.get("active", true)):
				var dadr := int(eq["driven_qposadr"])
				max_coup_err = maxf(max_coup_err, absf(q_solved[dadr] - float(q_ref[dadr])))

		var fk := AnthroRig.compute_fk_mujoco(q_zeroed, true)
		var xpos: Array[Vector3] = fk["xpos"]
		var xquat: Array[Quaternion] = fk["xquat"]
		var ref_xpos: Array = sample["body_xpos"]
		var ref_xquat: Array = sample["body_xquat"]
		t.assert_eq(xpos.size(), 104, "FK returns 104 body positions")
		t.assert_eq(xquat.size(), 104, "FK returns 104 body quaternions")

		for bid in range(104):
			var rp_arr: Array = ref_xpos[bid]
			var rp := Vector3(float(rp_arr[0]), float(rp_arr[1]), float(rp_arr[2]))
			max_pos_err = maxf(max_pos_err, xpos[bid].distance_to(rp))

			var rq_arr: Array = ref_xquat[bid]
			var rq := Quaternion(float(rq_arr[1]), float(rq_arr[2]), float(rq_arr[3]), float(rq_arr[0])).normalized()
			var q1 := xquat[bid]
			var d_same := sqrt(pow(q1.x - rq.x, 2) + pow(q1.y - rq.y, 2) + pow(q1.z - rq.z, 2) + pow(q1.w - rq.w, 2))
			var d_flip := sqrt(pow(q1.x + rq.x, 2) + pow(q1.y + rq.y, 2) + pow(q1.z + rq.z, 2) + pow(q1.w + rq.w, 2))
			var aerr := 2.0 * asin(minf(1.0, 0.5 * minf(d_same, d_flip)))
			max_ang_err = maxf(max_ang_err, aerr)

		var ref_sites: Dictionary = sample["sample_sites"]
		t.assert_true(ref_sites.size() >= 20, "golden pose has >= 20 sample_sites")
		for sname_var in ref_sites.keys():
			var sname := str(sname_var)
			var sid := AnthroRig.get_site_id_by_name(sname)
			t.assert_true(sid >= 0, "sample site exists in rig-manifest: " + sname)
			var sp := AnthroRig.compute_site_world_pos_mujoco(sid, xpos, xquat)
			var rsp_arr: Array = ref_sites[sname_var]
			var rsp := Vector3(float(rsp_arr[0]), float(rsp_arr[1]), float(rsp_arr[2]))
			max_site_err = maxf(max_site_err, sp.distance_to(rsp))

	t.assert_true(max_coup_err < 1e-5, "51 polynomial couplings match golden qpos within 1e-5 (got %.8f)" % max_coup_err)
	t.assert_true(max_pos_err <= 1e-4, "all 104 body_xpos match golden_fk <= 1e-4 m (got %.8f)" % max_pos_err)
	t.assert_true(max_ang_err <= 1e-3, "all 104 body_xquat match golden_fk <= 1e-3 rad (got %.8f)" % max_ang_err)
	t.assert_true(max_site_err <= 1e-4, "all 20 sample_sites match golden_fk <= 1e-4 m (got %.8f)" % max_site_err)

	# Verify compute_fk_mujoco(..., run_couplings=false) also accepts PackedFloat32Array cleanly
	var stand_q64 := AnthroRig.get_standing_qpos()
	var stand_q32 := PackedFloat32Array()
	stand_q32.resize(stand_q64.size())
	for qi in range(stand_q64.size()):
		stand_q32[qi] = stand_q64[qi]
	var fk64 := AnthroRig.compute_fk_mujoco(stand_q64, false)
	var fk32 := AnthroRig.compute_fk_mujoco(stand_q32, false)
	var max_f32_diff := 0.0
	for bid in range(104):
		max_f32_diff = maxf(max_f32_diff, (fk64["xpos"][bid] as Vector3).distance_to(fk32["xpos"][bid] as Vector3))
	t.assert_true(max_f32_diff < 1e-5, "compute_fk_mujoco(PackedFloat32Array, false) matches PackedFloat64Array (diff=%.8f)" % max_f32_diff)

	# Standing AABB grounded cleanly at y = 0.0 and facing Godot -Z forward (anatomical right +X)
	rig.apply_qpos(AnthroRig.get_standing_qpos(), true)
	var bb := rig.compute_local_bones_aabb()
	t.assert_near(bb.position.y, 0.0, 0.015, "standing AnthroRig feet grounded cleanly at y = 0.0")
	t.assert_near(bb.size.y, 1.688, 0.03, "standing AnthroRig height matches ~1.688 m along +Y")
	var axis_root := rig.get_node_or_null("AnthroAxisRoot") as Node3D
	var toes_r := rig.get_body_node("toes_r")
	var calcn_r := rig.get_body_node("calcn_r")
	var toes_l := rig.get_body_node("toes_l")
	t.assert_true(axis_root != null and toes_r != null and calcn_r != null and toes_l != null, "foot body nodes present")
	if axis_root != null and toes_r != null and calcn_r != null and toes_l != null:
		var p_toes_r := axis_root.transform * toes_r.transform.origin
		var p_calcn_r := axis_root.transform * calcn_r.transform.origin
		var p_toes_l := axis_root.transform * toes_l.transform.origin
		t.assert_true(p_toes_r.z < p_calcn_r.z, "AnthroRig faces Godot -Z forward (toes_r.z < calcn_r.z)")
		t.assert_true(p_toes_r.x > p_toes_l.x, "AnthroRig anatomical right is Godot +X (toes_r.x > toes_l.x)")

	_free_node(rig)


func _test_multimesh_lods_webgl2_array_color_and_wrap_hook(t: TestHarness) -> void:
	var rig := AnthroRig.new()
	t.tree.root.add_child(rig)
	rig.setup("low", "all")

	# Verify WebGL 2 safety: both MultiMesh meshes carry explicit white ARRAY_COLOR and Godot CW outward winding
	var mm_inst := rig.get_muscle_multimesh_instance()
	var caps_inst := rig.get_joint_caps_multimesh_instance()
	t.assert_true(mm_inst != null and mm_inst.multimesh != null, "AnthroMuscleTendonMM created")
	t.assert_true(caps_inst != null and caps_inst.multimesh != null, "AnthroJointCapsMM created")
	t.assert_true(_mesh_has_white_array_color(mm_inst.multimesh.mesh), "AnthroMuscleTendonMM mesh has explicit white ARRAY_COLOR")
	t.assert_true(_mesh_has_white_array_color(caps_inst.multimesh.mesh), "AnthroJointCapsMM mesh has explicit white ARRAY_COLOR")
	t.assert_true(_mesh_has_cw_outward_winding(mm_inst.multimesh.mesh), "AnthroMuscleTendonMM cylinder has 100% Godot CW outward triangle winding")
	t.assert_true(_mesh_has_cw_outward_winding(caps_inst.multimesh.mesh), "AnthroJointCapsMM cylinder has 100% Godot CW outward triangle winding")
	t.assert_true((mm_inst.material_override as StandardMaterial3D).vertex_color_use_as_albedo, "muscle material uses vertex_color_use_as_albedo")
	t.assert_true((caps_inst.material_override as StandardMaterial3D).vertex_color_use_as_albedo, "joint caps material uses vertex_color_use_as_albedo")

	# Direct MultiMesh.buffer readback check: positive right-handed determinant, exact endpoints, exact RGBA order
	var probe_mm := MultiMesh.new()
	probe_mm.transform_format = MultiMesh.TRANSFORM_3D
	probe_mm.use_colors = true
	probe_mm.instance_count = 1
	var probe_buf := PackedFloat32Array()
	probe_buf.resize(16)
	var p0 := Vector3(0.12, 0.25, -0.34)
	var p1 := Vector3(0.42, 0.85, 0.16)
	var pcol := Color(0.92, 0.44, 0.18, 1.0)
	t.assert_true(AnthroRig._write_segment_to_buffer(probe_buf, 0, p0, p1, 0.008, pcol), "_write_segment_to_buffer succeeds")
	probe_mm.buffer = probe_buf
	var rb := probe_mm.buffer
	t.assert_eq(rb.size(), 16, "MultiMesh.buffer readback preserves 16 floats")
	var rb_basis := Basis(
		Vector3(rb[0], rb[4], rb[8]),
		Vector3(rb[1], rb[5], rb[9]),
		Vector3(rb[2], rb[6], rb[10])
	)
	var rb_origin := Vector3(rb[3], rb[7], rb[11])
	var rb_xf := Transform3D(rb_basis, rb_origin)
	var rb_col := Color(rb[12], rb[13], rb[14], rb[15])
	t.assert_true(rb_basis.determinant() > 0.0, "MultiMesh segment basis has strictly positive right-handed determinant")
	t.assert_near((rb_xf * Vector3(0.0, -0.5, 0.0)).distance_to(p0), 0.0, 1e-5, "MultiMesh segment bottom cap maps to p0")
	t.assert_near((rb_xf * Vector3(0.0, 0.5, 0.0)).distance_to(p1), 0.0, 1e-5, "MultiMesh segment top cap maps to p1")
	t.assert_near(rb_col.r, pcol.r, 1e-5, "MultiMesh RGBA R channel matches")
	t.assert_near(rb_col.g, pcol.g, 1e-5, "MultiMesh RGBA G channel matches")
	t.assert_near(rb_col.b, pcol.b, 1e-5, "MultiMesh RGBA B channel matches")
	t.assert_near(rb_col.a, pcol.a, 1e-5, "MultiMesh RGBA A channel matches")
	if DisplayServer.get_name() != "headless":
		var api_xf := probe_mm.get_instance_transform(0)
		var api_col := probe_mm.get_instance_color(0)
		t.assert_true(api_xf.basis.determinant() > 0.0, "get_instance_transform(0) basis determinant > 0")
		t.assert_near((api_xf * Vector3(0.0, -0.5, 0.0)).distance_to(p0), 0.0, 1e-5, "get_instance_transform(0) bottom matches p0")
		t.assert_near((api_xf * Vector3(0.0, 0.5, 0.0)).distance_to(p1), 0.0, 1e-5, "get_instance_transform(0) top matches p1")
		t.assert_near(api_col.r, pcol.r, 1e-5, "get_instance_color(0).r matches")
		t.assert_near(api_col.g, pcol.g, 1e-5, "get_instance_color(0).g matches")
		t.assert_near(api_col.b, pcol.b, 1e-5, "get_instance_color(0).b matches")

	# Low tier: LOD2 bones, 64 largest muscles, 0 joint caps
	t.assert_eq(rig.get_active_bone_lod(), 2, "low quality selects LOD2 bones")
	t.assert_eq(rig.get_active_muscle_count(), 64, "low quality draws 64 largest-max_force muscles")
	var low_inst := rig.get_muscle_tendon_instance_count()
	t.assert_true(low_inst > 64 and low_inst < 400, "low quality MultiMesh instance count compact (got %d)" % low_inst)
	t.assert_eq(rig.get_joint_cap_instance_count(), 0, "low quality hides joint bearing caps (0 instances)")
	t.assert_false(caps_inst.visible, "AnthroJointCapsMM hidden on low quality")
	t.assert_true(_verify_multimesh_buffer_finite(mm_inst.multimesh, low_inst), "low quality muscle MultiMesh buffer has 16*N finite floats")

	# Medium tier: LOD1 bones, all 416 muscles, joint caps visible
	rig.apply_quality_tier("medium")
	t.assert_eq(rig.get_active_bone_lod(), 1, "medium quality selects LOD1 bones")
	t.assert_eq(rig.get_active_muscle_count(), 416, "medium quality draws all 416 muscles")
	var med_inst := rig.get_muscle_tendon_instance_count()
	t.assert_true(med_inst > low_inst, "medium quality has more segments than low (%d > %d)" % [med_inst, low_inst])
	t.assert_true(rig.get_joint_cap_instance_count() > 20 and caps_inst.visible, "medium quality displays joint bearing caps")
	t.assert_true(_verify_multimesh_buffer_finite(mm_inst.multimesh, med_inst), "medium quality muscle buffer finite")
	t.assert_true(_verify_multimesh_buffer_finite(caps_inst.multimesh, rig.get_joint_cap_instance_count()), "medium quality caps buffer finite")

	# High tier: LOD0 bones, all 416 muscles + dedicated UHMWPE tendon end cables, joint caps visible
	rig.apply_quality_tier("high")
	t.assert_eq(rig.get_active_bone_lod(), 0, "high quality selects LOD0 bones")
	t.assert_eq(rig.get_active_muscle_count(), 416, "high quality draws all 416 muscles")
	var high_inst := rig.get_muscle_tendon_instance_count()
	t.assert_true(high_inst > med_inst, "high quality splits belly + UHMWPE tendons (%d > %d)" % [high_inst, med_inst])
	t.assert_true(rig.get_belly_instance_count() > 400, "high quality renders dedicated muscle bellies")
	t.assert_true(rig.get_tendon_instance_count() > 400, "high quality renders dedicated UHMWPE tendon cables")
	t.assert_true(rig.get_joint_cap_instance_count() > 20 and caps_inst.visible, "high quality displays joint bearing caps")
	t.assert_true(_verify_multimesh_buffer_finite(mm_inst.multimesh, high_inst), "high quality muscle+tendon buffer finite")

	# Task-5-ready exact tendon wrap polyline hook sets and clears cleanly (for both muscles & ligaments)
	t.assert_false(rig.is_exact_wrap_mode_active(), "exact wrap mode inactive by default")
	rig.set_exact_tendon_wrap_points({
		"Ps_L1_VB_r_tendon": [
			Vector3(-0.02, 0.10, 1.00),
			Vector3(-0.04, 0.14, 1.06),
			Vector3(-0.03, 0.18, 1.12),
			Vector3(-0.02, 0.20, 1.18),
		],
		"s_glenohum_ligament": [
			Vector3(-0.20, 0.20, 1.40),
			Vector3(-0.22, 0.21, 1.41),
			Vector3(-0.24, 0.20, 1.39),
		],
	})
	t.assert_true(rig.is_exact_wrap_mode_active(), "set_exact_tendon_wrap_points activates wrap mode")
	var wrapped_inst := rig.get_muscle_tendon_instance_count()
	t.assert_true(wrapped_inst > high_inst, "extra muscle + ligament wrap vertices produce > segment instances")
	t.assert_true(_verify_multimesh_buffer_finite(mm_inst.multimesh, wrapped_inst), "wrapped MultiMesh buffer finite")
	rig.set_exact_tendon_wrap_points(null)
	t.assert_false(rig.is_exact_wrap_mode_active(), "clearing wrap points restores kinematic site mode")
	t.assert_eq(rig.get_muscle_tendon_instance_count(), high_inst, "clearing wrap points restores exact kinematic instance count")

	# Task-5-ready set_muscle_activations() immediately updates MultiMesh colors & null restores kinematic activations
	rig.apply_qpos(AnthroRig.get_standing_qpos(), true)
	var kin_buf := mm_inst.multimesh.buffer
	var high_act := PackedFloat32Array()
	high_act.resize(416)
	high_act.fill(1.0)
	rig.set_muscle_activations(high_act)
	var hot_buf := mm_inst.multimesh.buffer
	t.assert_true(_buffers_differ(kin_buf, hot_buf), "set_muscle_activations(1.0) immediately updates MultiMesh buffer colors/radii")
	rig.set_muscle_activations(null)
	var restored_buf := mm_inst.multimesh.buffer
	t.assert_false(_buffers_differ(kin_buf, restored_buf), "set_muscle_activations(null) immediately restores kinematic activation buffer")

	# Calling set_muscle_activations before setup() initializes safely without crashing
	var uninit_rig := AnthroRig.new()
	uninit_rig.set_muscle_activations(high_act)
	uninit_rig.set_muscle_activations(null)
	_free_node(uninit_rig)

	_free_node(rig)


func _test_coverings_toggles_leaks_and_isolated_skull_overheat(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var lib := AssetLibrary.new()

	var atlas := RobotVisual3D.new()
	t.tree.root.add_child(atlas)
	atlas.setup("atlas-01", sim)

	var pp := RobotVisual3D.new()
	t.tree.root.add_child(pp)
	pp.setup("pocketpal-02", sim)

	t.assert_eq(atlas.covering, "none", "Atlas-01 boots with covering == none")
	t.assert_eq(pp.covering, "none", "PocketPal-02 boots with covering == none")
	t.assert_true(atlas.has_anthro_rig() and not atlas.has_legacy_shell_visual(), "Atlas-01 attaches AnthroRig and not Tripo shell")
	t.assert_true(pp.has_anthro_rig() and not pp.has_legacy_shell_visual(), "PocketPal-02 attaches AnthroRig and not Tripo shell")

	var atlas_pivot := atlas.get_node_or_null("AnthroPivot") as Node3D
	var pp_pivot := pp.get_node_or_null("AnthroPivot") as Node3D
	t.assert_true(atlas_pivot != null and is_equal_approx(atlas_pivot.scale.y, 1.0), "Atlas-01 AnthroPivot scale == 1.0")
	t.assert_true(pp_pivot != null and absf(pp_pivot.scale.y - (1.44 / 1.68867)) < 1e-4, "PocketPal-02 AnthroPivot uniform scale == 1.44/1.68867")

	# Locked future coverings are rejected cleanly with "requires_fabrication" and keep current covering
	for locked_cov in RobotVisual3D.LOCKED_COVERINGS:
		var rej := atlas.set_covering(locked_cov, lib)
		t.assert_false(bool(rej.get("ok", true)), "locked covering rejected: " + locked_cov)
		t.assert_eq(str(rej.get("reason", "")), "requires_fabrication", "locked covering reason == 'requires_fabrication'")
		t.assert_eq(atlas.covering, "none", "locked covering preserves current covering == none")
		var sim_rej := sim.robots.set_robot_covering("atlas-01", locked_cov)
		t.assert_false(bool(sim_rej.get("ok", true)), "RobotFleetSim rejects locked covering: " + locked_cov)
		t.assert_eq(str(sim_rej.get("reason", "")), "requires_fabrication", "RobotFleetSim reason == 'requires_fabrication'")

	# StatusLedMesh seated on sternum in Anthro mode
	t.assert_true(
		atlas.status_led_mesh.position.y > 1.25 and atlas.status_led_mesh.position.y < 1.45,
		"Atlas-01 StatusLedMesh seated on sternum (y=%.3f)" % atlas.status_led_mesh.position.y
	)
	t.assert_true(
		pp.status_led_mesh.position.y > 1.05 and pp.status_led_mesh.position.y < 1.25,
		"PocketPal-02 StatusLedMesh seated on scaled sternum (y=%.3f)" % pp.status_led_mesh.position.y
	)

	# Isolated skull eye-sensor overheat glow on Atlas-01 vs cool PocketPal-02!
	sim.robots.robots["atlas-01"]["motor_temp_c"] = 80.0
	atlas.step_visual(0.05, Vector3.ZERO, null)
	pp.step_visual(0.05, Vector3.ZERO, null)
	var atlas_eye := atlas.get_anthro_rig().get_skull_sensor_material()
	var pp_eye := pp.get_anthro_rig().get_skull_sensor_material()
	t.assert_true(atlas_eye != null and pp_eye != null and atlas_eye != pp_eye, "Atlas-01 and PocketPal-02 own isolated skull sensor materials")
	t.assert_true(atlas_eye.emission_enabled and atlas_eye.emission.r > 0.85 and atlas_eye.emission.b < 0.25, "Atlas-01 skull eye sensors glow hot orange-red at 80 C")
	t.assert_true(pp_eye.emission_enabled and pp_eye.emission.b > 0.55, "PocketPal-02 skull eye sensors stay cool cyan")

	# Covering toggle none <-> legacy_printed_shell x3: zero leaked nodes!
	var baseline_none_nodes := _count_all_nodes(atlas)
	for cycle in range(3):
		var to_shell := atlas.set_covering("legacy_printed_shell", lib)
		t.assert_true(bool(to_shell.get("ok", false)), "cycle %d: switch to legacy_printed_shell succeeds" % cycle)
		t.assert_true(atlas.has_legacy_shell_visual() and not atlas.has_anthro_rig(), "cycle %d: legacy shell attached, AnthroRig detached" % cycle)
		var to_none := atlas.set_covering("none", lib)
		t.assert_true(bool(to_none.get("ok", false)), "cycle %d: switch back to none succeeds" % cycle)
		t.assert_true(atlas.has_anthro_rig() and not atlas.has_legacy_shell_visual(), "cycle %d: AnthroRig restored, legacy shell detached" % cycle)
		t.assert_eq(_count_all_nodes(atlas), baseline_none_nodes, "cycle %d: zero leaked nodes across none <-> legacy_printed_shell" % cycle)

	# Tier toggle tier1 <-> tier0 x3 under covering == none: zero leaked nodes & hot skull eye glow restores!
	for cycle in range(3):
		t.assert_false(atlas.set_visual_asset_tier("tier0", lib, "medium"), "cycle %d: tier0 returns false" % cycle)
		t.assert_false(atlas.has_tier1_visual() or atlas.has_anthro_rig() or atlas.has_legacy_shell_visual(), "cycle %d: tier0 detaches both AnthroRig and legacy shell" % cycle)
		t.assert_true((atlas.find_child("ChassisMesh", true, false) as Node3D).visible, "cycle %d: tier0 restores blockout ChassisMesh" % cycle)
		t.assert_true(atlas.set_visual_asset_tier("tier1", lib, "medium"), "cycle %d: tier1 returns true" % cycle)
		t.assert_true(atlas.has_anthro_rig() and not atlas.has_legacy_shell_visual(), "cycle %d: tier1 restores AnthroRig" % cycle)
		t.assert_eq(_count_all_nodes(atlas), baseline_none_nodes, "cycle %d: zero leaked nodes across tier1 <-> tier0" % cycle)
		var restored_eye := atlas.get_anthro_rig().get_skull_sensor_material()
		t.assert_true(restored_eye != null and restored_eye.emission.r > 0.85, "cycle %d: hot skull eye glow restored immediately" % cycle)

	_free_node(pp)
	_free_node(atlas)


func _test_six_slot_modular_part_accents(t: TestHarness) -> void:
	var rig := AnthroRig.new()
	t.tree.root.add_child(rig)
	rig.setup("high", "all")

	# 1. chassis: humanoid_std vs carbon_agile
	rig.apply_installed_parts({"chassis": "chassis_humanoid_std"})
	var std_ti_col := rig.get_bone_titanium_material().albedo_color
	rig.apply_installed_parts({"chassis": "chassis_carbon_agile"})
	var agile_ti_col := rig.get_bone_titanium_material().albedo_color
	t.assert_true(agile_ti_col.v < std_ti_col.v - 0.25, "chassis_carbon_agile darkens Ti-6Al-4V bone material")

	# 2. arm: heavy_actuator (1.25x) vs precision_micro (0.82x) modifies MultiMesh buffer
	rig.apply_installed_parts({"arm": "arm_heavy_actuator"})
	var buf_heavy := rig.get_muscle_multimesh_instance().multimesh.buffer
	rig.apply_installed_parts({"arm": "arm_precision_micro"})
	var buf_micro := rig.get_muscle_multimesh_instance().multimesh.buffer
	t.assert_true(_buffers_differ(buf_heavy, buf_micro), "arm_heavy_actuator vs arm_precision_micro updates arm muscle geometry/tint")

	# 3. gripper: dexterous_5f vs heavy_clamp tints hand/forearm muscles & tendons
	rig.apply_installed_parts({"gripper": "gripper_dexterous_5f"})
	var buf_dex := rig.get_muscle_multimesh_instance().multimesh.buffer
	rig.apply_installed_parts({"gripper": "gripper_heavy_clamp"})
	var buf_clamp := rig.get_muscle_multimesh_instance().multimesh.buffer
	t.assert_true(_buffers_differ(buf_dex, buf_clamp), "gripper_dexterous_5f vs gripper_heavy_clamp tints hand flexor muscles/tendons")

	# 4. battery_pack: ribcage energy core inside torso scales & shifts blue for 2400Wh
	var bat_core := rig.find_child("AnthroBatteryCore", true, false) as MeshInstance3D
	t.assert_true(bat_core != null and bat_core.get_parent().name == "torso", "AnthroBatteryCore mounted inside torso ribcage")
	rig.apply_installed_parts({"battery_pack": "battery_pack_1200wh"})
	var b1200_scale := bat_core.scale.x
	var b1200_emit := (bat_core.material_override as StandardMaterial3D).emission
	rig.apply_installed_parts({"battery_pack": "battery_pack_2400wh"})
	var b2400_scale := bat_core.scale.x
	var b2400_emit := (bat_core.material_override as StandardMaterial3D).emission
	t.assert_true(b2400_scale > b1200_scale + 0.15, "battery_pack_2400wh scales up ribcage energy core")
	t.assert_true(b2400_emit.b > b1200_emit.b + 0.25, "battery_pack_2400wh shifts ribcage energy core to electric blue")

	# 5. sensor_head: LiDAR crown ring mounted on head
	var lidar_crown := rig.find_child("AnthroLidarCrown", true, false) as MeshInstance3D
	t.assert_true(lidar_crown != null and lidar_crown.get_parent().name == "head", "AnthroLidarCrown mounted on head body")
	rig.apply_installed_parts({"sensor_head": "sensor_head_rgb_imu"})
	t.assert_false(lidar_crown.visible, "AnthroLidarCrown hidden with RGB/IMU head")
	rig.apply_installed_parts({"sensor_head": "sensor_head_lidar_bio"})
	t.assert_true(lidar_crown.visible, "AnthroLidarCrown visible with sensor_head_lidar_bio")

	# 6. tool_mount: utility pod strapped onto right forearm (ulna_r)
	var tool_pod := rig.find_child("AnthroForearmToolPod", true, false) as MeshInstance3D
	t.assert_true(tool_pod != null and tool_pod.get_parent().name == "ulna_r", "AnthroForearmToolPod mounted on ulna_r forearm")
	rig.apply_installed_parts({"tool_mount": "tool_mount_sanitation"})
	var san_emit := (tool_pod.material_override as StandardMaterial3D).emission
	rig.apply_installed_parts({"tool_mount": "tool_mount_diagnostics"})
	var diag_emit := (tool_pod.material_override as StandardMaterial3D).emission
	t.assert_true(diag_emit.r > san_emit.r + 0.4, "tool_mount_diagnostics shifts forearm pod to amber")

	_free_node(rig)


func _test_save_v4_to_v5_migration_and_roundtrip(t: TestHarness) -> void:
	t.assert_eq(SettlementSim.SAVE_SCHEMA, "living-settlement-sim/save/7", "SettlementSim.SAVE_SCHEMA == living-settlement-sim/save/7")

	# Build a genuine save/4 payload (explicitly stripping covering from every robot!)
	var src := SettlementSim.new()
	src.economy.cash_usd = 7777.5
	src.set_biome_scenario("lunar_south_pole")
	var v5_dict: Dictionary = JSON.parse_string(src.serialize_save_json())
	t.assert_eq(str(v5_dict.get("schema", "")), SettlementSim.SAVE_SCHEMA, "default export schema is " + SettlementSim.SAVE_SCHEMA)

	var v4_dict: Dictionary = v5_dict.duplicate(true)
	v4_dict["schema"] = "living-settlement-sim/save/4"
	var v4_robots: Dictionary = (v4_dict["robots"] as Dictionary)["robots"]
	for rid in v4_robots.keys():
		(v4_robots[rid] as Dictionary).erase("covering")

	# Migrate genuine save/4 into a sim that previously had legacy_printed_shell -> defaults covering to "none"!
	var mig_sim := SettlementSim.new()
	mig_sim.robots.set_robot_covering("atlas-01", "legacy_printed_shell")
	var mig_res := mig_sim.load_save_json(JSON.stringify(v4_dict))
	t.assert_true(bool(mig_res.get("ok", false)), "genuine save/4 migrates cleanly into save/5")
	t.assert_eq(mig_sim.robots.get_robot_covering("atlas-01"), "none", "save/4 migration defaults atlas-01 covering to none")
	t.assert_eq(mig_sim.robots.get_robot_covering("pocketpal-02"), "none", "save/4 migration defaults pocketpal-02 covering to none")
	t.assert_near(mig_sim.economy.cash_usd, 7777.5, 1e-4, "save/4 migration preserves cash_usd")
	t.assert_eq(mig_sim.biome_id, "lunar_south_pole", "save/4 migration preserves biome_id")

	# Full save/5 round-trip with Atlas on legacy_printed_shell and PocketPal on none
	var rt_src := SettlementSim.new()
	t.assert_true(bool(rt_src.robots.set_robot_covering("atlas-01", "legacy_printed_shell").get("ok", false)), "set atlas-01 legacy_printed_shell")
	var raw_v5 := rt_src.serialize_save_json()
	var rt_dst := SettlementSim.new()
	var rt_res := rt_dst.load_save_json(raw_v5)
	t.assert_true(bool(rt_res.get("ok", false)), "save/5 round-trip loads cleanly")
	t.assert_eq(rt_dst.robots.get_robot_covering("atlas-01"), "legacy_printed_shell", "save/5 preserves atlas-01 legacy_printed_shell")
	t.assert_eq(rt_dst.robots.get_robot_covering("pocketpal-02"), "none", "save/5 preserves pocketpal-02 none")
	t.assert_eq(rt_dst.serialize_save_json(), raw_v5, "save/5 round-trip is byte-for-byte deterministic")

	# Corrupt save/5 cases rejected atomically without mutating live state
	var bad_missing_cov: Dictionary = JSON.parse_string(raw_v5)
	((bad_missing_cov["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary).erase("covering")
	var bad_missing_res := rt_dst.load_save_json(JSON.stringify(bad_missing_cov))
	t.assert_false(bool(bad_missing_res.get("ok", true)), "save/5 missing robot.covering rejected atomically")
	t.assert_eq(rt_dst.robots.get_robot_covering("atlas-01"), "legacy_printed_shell", "atomic rollback preserved atlas-01 covering")

	var bad_locked_cov: Dictionary = JSON.parse_string(raw_v5)
	((bad_locked_cov["robots"] as Dictionary)["robots"]["atlas-01"] as Dictionary)["covering"] = "bioprinted_skin"
	var bad_locked_res := rt_dst.load_save_json(JSON.stringify(bad_locked_cov))
	t.assert_false(bool(bad_locked_res.get("ok", true)), "save/5 locked covering bioprinted_skin rejected atomically")
	t.assert_eq(rt_dst.robots.get_robot_covering("atlas-01"), "legacy_printed_shell", "atomic rollback preserved covering after locked injection")


func _test_motion_clips_view_modes_hud_and_bridge(t: TestHarness) -> void:
	var rig := AnthroRig.new()
	t.tree.root.add_child(rig)
	rig.setup("high", "all")

	# Motion clip blending across idle, moving, working, charging -> 100% finite transforms & colors, feet above floor
	var states := [
		["idle", 0.0, false, "idle"],
		["moving", 1.6, false, "grow_room_tending"],
		["working", 0.0, true, "grow_room_tending"],
		["working", 0.0, true, "bioprinting_assist"],
		["charging", 0.0, false, "recharge"],
	]
	for spec in states:
		var st_name := str(spec[0])
		var spd := float(spec[1])
		var wrk := bool(spec[2])
		var tsk := str(spec[3])
		for _step in range(8):
			rig.step_kinematic(0.05, st_name, spd, wrk, tsk)
		rig.refresh_muscles_now()
		var q := rig.get_current_qpos()
		var all_q_finite := true
		for v in q:
			if not is_finite(v):
				all_q_finite = false
				break
		t.assert_true(all_q_finite, "motion state '%s' (%s) keeps all 129 qpos finite" % [st_name, tsk])
		var mm := rig.get_muscle_multimesh_instance().multimesh
		t.assert_true(
			_verify_multimesh_buffer_finite(mm, rig.get_muscle_tendon_instance_count()),
			"motion state '%s' (%s) keeps MultiMesh buffer finite" % [st_name, tsk]
		)
		var bb := rig.compute_local_bones_aabb()
		t.assert_true(bb.position.y >= -0.015, "motion state '%s' (%s) keeps feet grounded (min_y=%.4f)" % [st_name, tsk, bb.position.y])

	# Anthro view modes: all, bones, muscles, tendons
	rig.set_anthro_view_mode("bones")
	t.assert_eq(rig.get_muscle_tendon_instance_count(), 0, "bones view hides all muscle/tendon instances")
	t.assert_false(rig.get_muscle_multimesh_instance().visible, "bones view hides AnthroMuscleTendonMM")
	t.assert_eq(rig.get_bone_titanium_material().transparency, BaseMaterial3D.TRANSPARENCY_DISABLED, "bones view keeps bones opaque")

	rig.set_anthro_view_mode("muscles")
	t.assert_true(rig.get_belly_instance_count() > 400, "muscles view renders muscle bellies")
	t.assert_eq(rig.get_tendon_instance_count(), 0, "muscles view hides UHMWPE tendons")
	t.assert_eq(rig.get_bone_titanium_material().transparency, BaseMaterial3D.TRANSPARENCY_ALPHA, "muscles view makes bones subtly translucent")

	rig.set_anthro_view_mode("tendons")
	t.assert_eq(rig.get_belly_instance_count(), 0, "tendons view hides muscle bellies")
	t.assert_true(rig.get_tendon_instance_count() > 400, "tendons view renders UHMWPE tendon cables")
	t.assert_eq(rig.get_bone_titanium_material().transparency, BaseMaterial3D.TRANSPARENCY_DISABLED, "tendons view restores opaque bones")

	rig.set_anthro_view_mode("all")
	t.assert_true(rig.get_belly_instance_count() > 400 and rig.get_tendon_instance_count() > 400, "all view renders both bellies and UHMWPE tendons")
	t.assert_eq(rig.get_bone_titanium_material().transparency, BaseMaterial3D.TRANSPARENCY_DISABLED, "all view keeps bones opaque")

	# 30 Hz MultiMesh throttle & hidden-tree visibility culling skip in step_kinematic
	rig.refresh_muscles_now()
	var ref_before := rig.get_muscle_refresh_count()
	rig.step_kinematic(0.01, "moving", 1.5, false, "grow_room_tending")
	rig.step_kinematic(0.01, "moving", 1.5, false, "grow_room_tending")
	t.assert_eq(rig.get_muscle_refresh_count(), ref_before, "step_kinematic throttles MultiMesh rebuild below 1/30 s")
	rig.step_kinematic(0.02, "moving", 1.5, false, "grow_room_tending")
	t.assert_eq(rig.get_muscle_refresh_count(), ref_before + 1, "step_kinematic rebuilds MultiMesh once accumulated dt >= 1/30 s")

	var ref_hidden := rig.get_muscle_refresh_count()
	rig.visible = false
	for _h in range(4):
		rig.step_kinematic(0.05, "moving", 1.5, false, "grow_room_tending")
	rig.set_anthro_view_mode("muscles")
	rig.apply_quality_tier("medium")
	t.assert_eq(rig.get_muscle_refresh_count(), ref_hidden, "hidden AnthroRig skips MultiMesh rebuilds completely")
	rig.visible = true
	rig.set_anthro_view_mode("all")
	t.assert_eq(rig.get_muscle_refresh_count(), ref_hidden + 1, "re-showing AnthroRig refreshes dirty MultiMesh cleanly")

	_free_node(rig)

	# Full main.tscn HUD Workshop controls + JS bridge + save/5 covering restore
	var packed := ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(packed is PackedScene, "main.tscn loads cleanly for M7 Anthro integration check")
	if not (packed is PackedScene):
		return
	var main := (packed as PackedScene).instantiate() as SettlementMain
	t.tree.root.add_child(main)

	t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, "setRobotCovering", "WEB_BRIDGE_BOOTSTRAP_JS exposes setRobotCovering")
	t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, "setAnthroViewMode", "WEB_BRIDGE_BOOTSTRAP_JS exposes setAnthroViewMode")
	t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, "robotCoverings", "WEB_BRIDGE_BOOTSTRAP_JS exposes robotCoverings")
	t.assert_contains(SettlementMain.WEB_BRIDGE_BOOTSTRAP_JS, "anthroViewMode", "WEB_BRIDGE_BOOTSTRAP_JS exposes anthroViewMode")

	var st0 := main.get_bridge_state()
	var covs0: Dictionary = st0.get("robotCoverings", {})
	t.assert_eq(str(covs0.get("atlas-01", "")), "none", "main.tscn boots with atlas-01 covering == none")
	t.assert_eq(str(covs0.get("pocketpal-02", "")), "none", "main.tscn boots with pocketpal-02 covering == none")
	t.assert_eq(str(st0.get("anthroViewMode", "")), "all", "main.tscn boots with anthroViewMode == all")

	# Workshop HUD controls exist, locked items disabled, honest Kinematic Preview status pure ASCII
	t.assert_true(main.hud.open_panel("workshop"), "WorkshopPanel opens cleanly")
	var cov_opt := main.hud.find_child("WorkshopCoveringOption", true, false) as OptionButton
	var view_opt := main.hud.find_child("WorkshopAnthroViewOption", true, false) as OptionButton
	var mode_lbl := main.hud.find_child("WorkshopAnthroModeLabel", true, false) as Label
	t.assert_true(cov_opt != null and view_opt != null and mode_lbl != null, "Workshop panel exposes covering, view, and mode controls")
	if cov_opt != null and view_opt != null and mode_lbl != null:
		t.assert_eq(cov_opt.item_count, 5, "WorkshopCoveringOption lists all 5 covering options")
		t.assert_false(cov_opt.is_item_disabled(0), "none covering enabled")
		t.assert_false(cov_opt.is_item_disabled(1), "legacy_printed_shell covering enabled")
		t.assert_true(cov_opt.is_item_disabled(2), "printed_polymer covering disabled")
		t.assert_true(cov_opt.is_item_disabled(3), "printed_metal covering disabled")
		t.assert_true(cov_opt.is_item_disabled(4), "bioprinted_skin covering disabled")
		t.assert_eq(view_opt.item_count, 4, "WorkshopAnthroViewOption lists All/Bones/Muscles/Tendons")
		t.assert_eq(mode_lbl.text, "Anthro Mode: Kinematic Preview", "WorkshopAnthroModeLabel shows honest Kinematic Preview status")

	# Bridge setRobotCovering + setAnthroViewMode + save/5 visual sync round-trip
	var boot_nodes := _count_all_nodes(main)
	var b_locked: Dictionary = main.invoke_bridge_method("setRobotCovering", ["atlas-01", "printed_metal"])
	t.assert_false(bool(b_locked.get("ok", true)), "bridge rejects locked covering")
	t.assert_eq(str(b_locked.get("reason", "")), "requires_fabrication", "bridge locked reason == 'requires_fabrication'")

	var b_view: Dictionary = main.invoke_bridge_method("setAnthroViewMode", ["tendons"])
	t.assert_true(bool(b_view.get("ok", false)), "bridge setAnthroViewMode('tendons') succeeds")
	t.assert_eq(str(main.get_bridge_state().get("anthroViewMode", "")), "tendons", "bridge state reflects anthroViewMode == tendons")
	t.assert_eq(main.get_robot_visual("atlas-01").get_anthro_rig().active_view_mode, "tendons", "AnthroRig updated to tendons view")
	main.invoke_bridge_method("setAnthroViewMode", ["all"])

	var b_shell: Dictionary = main.invoke_bridge_method("setRobotCovering", ["atlas-01", "legacy_printed_shell"])
	t.assert_true(bool(b_shell.get("ok", false)), "bridge setRobotCovering('atlas-01', 'legacy_printed_shell') succeeds")
	t.assert_true(main.get_robot_visual("atlas-01").has_legacy_shell_visual(), "Atlas-01 switched to legacy Tripo shell via bridge")
	var shell_save := main.sim.serialize_save_json()

	main.invoke_bridge_method("setRobotCovering", ["atlas-01", "none"])
	t.assert_true(main.get_robot_visual("atlas-01").has_anthro_rig(), "Atlas-01 restored to AnthroRig")
	t.assert_eq(_count_all_nodes(main), boot_nodes, "main.tscn covering toggle leaks zero nodes")

	var load_shell_res := main.load_save_json(shell_save)
	t.assert_true(bool(load_shell_res.get("ok", false)), "main.load_save_json restores save/5 with legacy_printed_shell")
	t.assert_true(main.get_robot_visual("atlas-01").has_legacy_shell_visual(), "load_save_json swaps Atlas-01 3D visual to legacy_printed_shell")
	t.assert_true(main.get_robot_visual("pocketpal-02").has_anthro_rig(), "load_save_json keeps PocketPal-02 on AnthroRig")

	main.hud.close_all_panels()
	_free_node(main)


func _mesh_has_white_array_color(mesh: Mesh) -> bool:
	if mesh == null or mesh.get_surface_count() == 0:
		return false
	for s_idx in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(s_idx)
		if arrays.size() <= Mesh.ARRAY_COLOR or arrays[Mesh.ARRAY_COLOR] == null:
			return false
		var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		if cols.is_empty():
			return false
		for c in cols:
			if absf(c.r - 1.0) > 1e-4 or absf(c.g - 1.0) > 1e-4 or absf(c.b - 1.0) > 1e-4 or absf(c.a - 1.0) > 1e-4:
				return false
	return true


func _mesh_has_cw_outward_winding(mesh: Mesh) -> bool:
	if mesh == null or mesh.get_surface_count() == 0:
		return false
	var tri_count := 0
	for s_idx in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(s_idx)
		if arrays.size() <= Mesh.ARRAY_NORMAL:
			return false
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices_var: Variant = arrays[Mesh.ARRAY_INDEX] if arrays.size() > Mesh.ARRAY_INDEX else null
		if indices_var is PackedInt32Array and (indices_var as PackedInt32Array).size() > 0:
			var idx := indices_var as PackedInt32Array
			if idx.size() % 3 != 0:
				return false
			for i in range(0, idx.size(), 3):
				var v0 := verts[idx[i]]
				var v1 := verts[idx[i + 1]]
				var v2 := verts[idx[i + 2]]
				var avg_n := (norms[idx[i]] + norms[idx[i + 1]] + norms[idx[i + 2]]).normalized()
				var face_n := Plane(v0, v1, v2).normal
				if face_n.dot(avg_n) <= 0.0:
					return false
				tri_count += 1
		else:
			if verts.size() % 3 != 0:
				return false
			for i in range(0, verts.size(), 3):
				var avg_n := (norms[i] + norms[i + 1] + norms[i + 2]).normalized()
				var face_n := Plane(verts[i], verts[i + 1], verts[i + 2]).normal
				if face_n.dot(avg_n) <= 0.0:
					return false
				tri_count += 1
	return tri_count > 0


func _verify_multimesh_buffer_finite(mm: MultiMesh, expected_instances: int) -> bool:
	if mm == null:
		return false
	var buf := mm.buffer
	if buf.size() != expected_instances * 16:
		return false
	for v in buf:
		if not is_finite(v):
			return false
	for inst in range(expected_instances):
		var o := inst * 16
		var b := Basis(
			Vector3(buf[o + 0], buf[o + 4], buf[o + 8]),
			Vector3(buf[o + 1], buf[o + 5], buf[o + 9]),
			Vector3(buf[o + 2], buf[o + 6], buf[o + 10])
		)
		if b.determinant() <= 0.0:
			return false
	return true


func _buffers_differ(a: PackedFloat32Array, b: PackedFloat32Array) -> bool:
	if a.size() != b.size():
		return true
	for i in range(a.size()):
		if absf(a[i] - b[i]) > 1e-4:
			return true
	return false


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
