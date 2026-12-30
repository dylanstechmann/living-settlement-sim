extends RefCounted


func run(t: TestHarness) -> void:
	_test_bench_catalog_and_mjcf_loading(t)
	_test_bioprint_nominal_and_overload_hazards(t)
	_test_diaper_and_drone_benches_nominal_and_overload(t)
	_test_loopback_sidecar_security(t)
	_test_apply_external_snapshot_and_mujoco_bridge_lazy_init(t)
	_test_extreme_analytical_parameter_sweeps(t)
	_test_save_v1_and_v2_migration_to_v3_and_atomic_rollback(t)
	_test_m20_soft_contact_neural_policies_parity_and_save(t)


func _assert_ascii_only(t: TestHarness, text: String, label: String) -> void:
	for i in range(text.length()):
		var code := text.unicode_at(i)
		if code < 32 or code > 126:
			t.fail("non-ASCII character (code %d) in %s: %s" % [code, label, text])
			return
	t.assert_true(not text.is_empty(), "%s is non-empty ASCII" % label)


func _test_bench_catalog_and_mjcf_loading(t: TestHarness) -> void:
	var adapter := SoftContactSolverAdapter.new()
	var ids := adapter.get_bench_ids()
	t.assert_eq(ids.size(), 3, "soft-contact-benches.json provides 3 benches")
	t.assert_contains(ids, "bioprint_gripper_bench", "bioprint_gripper_bench present")
	t.assert_contains(ids, "diaper_soft_actuator_bench", "diaper_soft_actuator_bench present")
	t.assert_contains(ids, "drone_fixture_assembly_bench", "drone_fixture_assembly_bench present")

	t.assert_eq(adapter.active_bench_id, "bioprint_gripper_bench", "default bench is bioprint_gripper_bench")
	t.assert_eq(adapter.backend_mode, "analytical_soft_contact", "default backend is analytical_soft_contact")
	t.assert_eq(adapter.sidecar_url, "http://127.0.0.1:8765", "default sidecar_url is loopback")
	t.assert_false(adapter.running, "default running == false")
	t.assert_near(adapter.target_force_n, 6.0, 1e-4, "default target_force_n == 6.0 N")
	t.assert_near(adapter.actuator_speed, 0.5, 1e-4, "default actuator_speed == 0.5")
	t.assert_near(adapter.pad_compliance, 1.0, 1e-4, "default pad_compliance == 1.0")
	t.assert_false(adapter.worker_started, "default worker_started == false")
	t.assert_eq(adapter.mujoco_version, "4.1.0", "mujoco_version == 4.1.0")

	for bid in ids:
		var spec := adapter.get_bench_spec(bid)
		t.assert_eq(str(spec.get("id", "")), bid, "%s spec id matches" % bid)
		t.assert_gt(float(spec.get("effective_stiffness_n_per_m", 0.0)), 100.0, "%s has positive stiffness" % bid)
		t.assert_gt(float(spec.get("effective_damping_ns_per_m", 0.0)), 1.0, "%s has positive damping" % bid)
		t.assert_gt(float(spec.get("contact_area_m2", 0.0)), 0.0, "%s has positive contact_area_m2" % bid)
		t.assert_gt(float(spec.get("hazard_threshold_n", 0.0)), 0.0, "%s has positive hazard_threshold_n" % bid)
		var xml := adapter.get_bench_mjcf_xml(bid)
		t.assert_true(xml.begins_with("<mujoco "), "%s MJCF XML starts with <mujoco" % bid)
		t.assert_contains(xml, "</mujoco>", "%s MJCF XML has closing </mujoco>" % bid)
		t.assert_contains(xml, "<worldbody>", "%s MJCF XML contains <worldbody>" % bid)
		t.assert_contains(xml, "<actuator>", "%s MJCF XML contains <actuator>" % bid)
		t.assert_contains(xml, "<sensor>", "%s MJCF XML contains <sensor>" % bid)

	t.assert_false(adapter.select_bench("unknown_bench_xyz"), "unknown bench id rejected")
	t.assert_eq(adapter.active_bench_id, "bioprint_gripper_bench", "failed select_bench preserves active_bench_id")
	t.assert_eq(adapter.get_bench_mjcf_xml("unknown_bench_xyz"), "", "unknown bench XML returns empty string")


func _test_bioprint_nominal_and_overload_hazards(t: TestHarness) -> void:
	var adapter := SoftContactSolverAdapter.new()
	var hazards := HazardEngine.new()

	# Nominal 6.0 N grasp: positive contacts, peak force under 12.0 N threshold, zero fault
	var cmd_nom := adapter.set_command(6.0, 0.5, 1.0)
	t.assert_true(bool(cmd_nom.get("ok", false)), "nominal 6.0 N command accepted")
	t.assert_near(adapter.target_force_n, 6.0, 1e-4, "target_force_n == 6.0 N")

	var nom_res := adapter.step_analytical(10, hazards, 1.0)
	t.assert_true(adapter.ncon >= 1, "nominal bioprint grasp produces ncon >= 1")
	t.assert_gt(adapter.contact_force_n, 0.5, "nominal bioprint contact_force_n > 0.5 N")
	t.assert_gt(adapter.peak_force_n, 0.5, "nominal bioprint peak_force_n > 0.5 N")
	t.assert_true(adapter.peak_force_n < 12.0, "nominal bioprint peak_force_n stays below 12.0 N rupture threshold")
	t.assert_gt(adapter.indentation_mm, 0.0, "nominal bioprint indentation_mm > 0")
	t.assert_gt(adapter.contact_pressure_kpa, 0.0, "nominal bioprint contact_pressure_kpa > 0")
	t.assert_eq(adapter.qpos.size(), 3, "bioprint bench qpos has 3 joints")
	for qv in adapter.qpos:
		t.assert_true(is_finite(qv), "bioprint qpos value is finite")
	t.assert_false(adapter.fault_active, "nominal bioprint grasp triggers zero fault")
	t.assert_eq(adapter.passed_trials, 1, "nominal bioprint grasp increments passed_trials once")
	t.assert_eq(adapter.faulted_trials, 0, "nominal bioprint grasp has 0 faulted_trials")
	t.assert_false(hazards.has_hazard("mujoco_bioprint_crush"), "nominal grasp does not raise mujoco_bioprint_crush")
	t.assert_eq(int(nom_res.get("ncon", 0)), adapter.ncon, "returned summary ncon matches adapter")

	# Review Focus #2: extreme 90.0 N force MUST NOT be clamped away -> rupture & red HazardEngine alert
	var cmd_over := adapter.set_command(90.0, 0.8, 1.0)
	t.assert_true(bool(cmd_over.get("ok", false)), "extreme 90.0 N command accepted without lockout")
	t.assert_near(adapter.target_force_n, 90.0, 1e-4, "90.0 N stored verbatim without safety clamping")

	adapter.step_analytical(10, hazards, 1.5)
	t.assert_gt(adapter.peak_force_n, 12.0, "90.0 N bioprint peak_force_n exceeds 12.0 N rupture threshold")
	t.assert_true(adapter.fault_active, "90.0 N bioprint sets fault_active == true")
	_assert_ascii_only(t, adapter.fault_reason, "bioprint fault_reason")
	t.assert_eq(adapter.faulted_trials, 1, "fresh overload increments faulted_trials to 1")
	t.assert_true(hazards.has_hazard("mujoco_bioprint_crush"), "90.0 N overload raises mujoco_bioprint_crush")
	if hazards.has_hazard("mujoco_bioprint_crush"):
		var h: Dictionary = hazards.active_hazards["mujoco_bioprint_crush"]
		t.assert_eq(str(h.get("severity", "")), "red", "mujoco_bioprint_crush severity is red")
		t.assert_eq(str(h.get("zone", "")), "bioprinting_lab", "mujoco_bioprint_crush zone is bioprinting_lab")

	# Repeated step while already faulted must not double-count faulted_trials
	adapter.step_analytical(10, hazards, 1.6)
	t.assert_eq(adapter.faulted_trials, 1, "repeated step in same faulted trial does not double-count faulted_trials")

	# Unclamped 200 N ceiling + NaN/Inf sanitization
	adapter.set_command(200.0, 2.5, 0.25)
	t.assert_near(adapter.target_force_n, 200.0, 1e-4, "200.0 N unclamped upper ceiling accepted")
	adapter.step_analytical(15, hazards, 1.7)
	t.assert_true(is_finite(adapter.peak_force_n) and is_finite(adapter.indentation_mm), "200 N stiff slam stays finite")

	var bad_nan := adapter.set_command(NAN, INF, -INF)
	t.assert_false(bool(bad_nan.get("ok", true)), "NaN/Inf command rejected")
	t.assert_near(adapter.target_force_n, 200.0, 1e-4, "NaN command leaves target_force_n untouched")

	# Reset clears live telemetry and active bench hazard
	adapter.reset_bench(hazards)
	t.assert_false(adapter.fault_active, "reset_bench clears fault_active")
	t.assert_eq(adapter.ncon, 0, "reset_bench clears ncon")
	t.assert_near(adapter.peak_force_n, 0.0, 1e-6, "reset_bench clears peak_force_n")
	t.assert_near(adapter.sim_time_s, 0.0, 1e-6, "reset_bench clears sim_time_s")
	t.assert_eq(adapter.step_count, 0, "reset_bench clears step_count")
	t.assert_false(hazards.has_hazard("mujoco_bioprint_crush"), "reset_bench clears mujoco_bioprint_crush in HazardEngine")

	# Zero force stays cleanly at rest
	adapter.set_command(0.0)
	adapter.step_analytical(10, hazards, 2.0)
	t.assert_eq(adapter.ncon, 0, "0 N command keeps ncon == 0")
	t.assert_near(adapter.contact_force_n, 0.0, 1e-6, "0 N command keeps contact_force_n == 0")
	t.assert_near(adapter.indentation_mm, 0.0, 1e-6, "0 N command keeps indentation_mm == 0")


func _test_diaper_and_drone_benches_nominal_and_overload(t: TestHarness) -> void:
	var adapter := SoftContactSolverAdapter.new()
	var hazards := HazardEngine.new()

	# 1. Diaper M01 Soft-Actuator Bench (threshold 35.0 N -> mujoco_diaper_pinch)
	t.assert_true(adapter.select_bench("diaper_soft_actuator_bench"), "select diaper_soft_actuator_bench succeeds")
	t.assert_near(adapter.target_force_n, 12.0, 1e-4, "diaper bench nominal default == 12.0 N")
	adapter.set_command(12.0, 0.5, 1.0, 45.0)
	adapter.step_analytical(10, hazards, 3.0)
	t.assert_true(adapter.ncon >= 1, "nominal diaper press has ncon >= 1")
	t.assert_gt(adapter.peak_force_n, 1.0, "nominal diaper peak_force_n > 1.0 N")
	t.assert_true(adapter.peak_force_n < 35.0, "nominal diaper peak_force_n < 35.0 N threshold")
	t.assert_eq(adapter.qpos.size(), 3, "diaper bench qpos has 3 joints")
	t.assert_near(adapter.qpos[0], 0.045, 1e-3, "diaper gantry_x_slide tracks 45 mm command_position_mm")
	t.assert_false(adapter.fault_active, "nominal diaper press has no fault")
	t.assert_false(hazards.has_hazard("mujoco_diaper_pinch"), "nominal diaper press raises no pinch hazard")

	# Compliance sensitivity: softer pad yields larger indentation at same force
	var indent_base := adapter.indentation_mm
	adapter.reset_bench(hazards)
	adapter.set_command(12.0, 0.5, 2.0, 0.0)
	adapter.step_analytical(20, hazards, 3.1)
	t.assert_gt(adapter.indentation_mm, indent_base * 1.25, "higher pad_compliance increases soft-contact indentation")

	# Overload 120.0 N -> red mujoco_diaper_pinch
	adapter.reset_bench(hazards)
	adapter.set_command(120.0, 0.8, 1.0)
	t.assert_near(adapter.target_force_n, 120.0, 1e-4, "diaper 120.0 N stored unclamped")
	adapter.step_analytical(10, hazards, 3.5)
	t.assert_gt(adapter.peak_force_n, 35.0, "diaper 120.0 N exceeds 35.0 N pinch threshold")
	t.assert_true(adapter.fault_active, "diaper 120.0 N sets fault_active == true")
	t.assert_true(hazards.has_hazard("mujoco_diaper_pinch"), "diaper 120.0 N raises mujoco_diaper_pinch")
	if hazards.has_hazard("mujoco_diaper_pinch"):
		var dh: Dictionary = hazards.active_hazards["mujoco_diaper_pinch"]
		t.assert_eq(str(dh.get("severity", "")), "red", "mujoco_diaper_pinch severity is red")
		t.assert_eq(str(dh.get("zone", "")), "bio_wing", "mujoco_diaper_pinch zone is bio_wing")
	adapter.reset_bench(hazards)
	t.assert_false(hazards.has_hazard("mujoco_diaper_pinch"), "reset_bench clears mujoco_diaper_pinch")

	# 2. Drone R2 Fixture Assembly Bench (threshold 40.0 N -> mujoco_fixture_jam)
	t.assert_true(adapter.select_bench("drone_fixture_assembly_bench"), "select drone_fixture_assembly_bench succeeds")
	t.assert_near(adapter.target_force_n, 10.0, 1e-4, "drone bench nominal default == 10.0 N")
	adapter.step_analytical(10, hazards, 4.0)
	t.assert_true(adapter.ncon >= 1, "nominal drone seating has ncon >= 1")
	t.assert_gt(adapter.peak_force_n, 1.0, "nominal drone peak_force_n > 1.0 N")
	t.assert_true(adapter.peak_force_n < 40.0, "nominal drone peak_force_n < 40.0 N threshold")
	t.assert_eq(adapter.qpos.size(), 4, "drone bench qpos has 4 joints")
	t.assert_false(adapter.fault_active, "nominal drone seating has no fault")
	t.assert_false(hazards.has_hazard("mujoco_fixture_jam"), "nominal drone seating raises no jam hazard")

	# Overload 100.0 N -> red mujoco_fixture_jam
	adapter.set_command(100.0, 0.8, 1.0)
	t.assert_near(adapter.target_force_n, 100.0, 1e-4, "drone 100.0 N stored unclamped")
	adapter.step_analytical(10, hazards, 4.5)
	t.assert_gt(adapter.peak_force_n, 40.0, "drone 100.0 N exceeds 40.0 N jam threshold")
	t.assert_true(adapter.fault_active, "drone 100.0 N sets fault_active == true")
	t.assert_true(hazards.has_hazard("mujoco_fixture_jam"), "drone 100.0 N raises mujoco_fixture_jam")
	if hazards.has_hazard("mujoco_fixture_jam"):
		var fh: Dictionary = hazards.active_hazards["mujoco_fixture_jam"]
		t.assert_eq(str(fh.get("severity", "")), "red", "mujoco_fixture_jam severity is red")
		t.assert_eq(str(fh.get("zone", "")), "drone_lab", "mujoco_fixture_jam zone is drone_lab")
	adapter.reset_bench(hazards)
	t.assert_false(hazards.has_hazard("mujoco_fixture_jam"), "reset_bench clears mujoco_fixture_jam")


func _test_loopback_sidecar_security(t: TestHarness) -> void:
	var adapter := SoftContactSolverAdapter.new()

	for bad_url in [
		"",
		"https://evil.example.com",
		"https://evil.example.com:8765/step",
		"http://127.0.0.1@evil.com:8765",
		"http://localhost.evil.com:8765",
		"http://127.0.0.1\\@evil.com:8765",
		"http://0.0.0.0:8765",
		"http://192.168.1.25:8765",
		"ftp://127.0.0.1:8765",
		"javascript:alert(1)",
		"http://127.0.0.1:99999",
		"http://[::1]evil.com",
		"http://localhost.:8765",
		"http://127.0.0.1:",
		"http://[::1]:",
		"http://[::1]:0",
		"http://127.0.0.1:8765?q=1",
		"http://127.0.0.1:8765#frag",
	]:
		var res := adapter.set_sidecar_url(bad_url)
		t.assert_false(bool(res.get("ok", true)), "rejects non-loopback sidecar URL: %s" % bad_url)
		t.assert_eq(str(res.get("error", "")), "loopback_only_enforced", "error is loopback_only_enforced for: %s" % bad_url)
		t.assert_eq(adapter.sidecar_url, "http://127.0.0.1:8765", "sidecar_url unchanged after rejecting: %s" % bad_url)

	for good_url in [
		"http://127.0.0.1:8765",
		"http://localhost:8765",
		"http://[::1]:8765",
		"https://127.0.0.1:8765/api",
	]:
		var res := adapter.set_sidecar_url(good_url)
		t.assert_true(bool(res.get("ok", false)), "accepts valid loopback sidecar URL: %s" % good_url)
		t.assert_eq(adapter.sidecar_url, good_url, "sidecar_url updated to: %s" % good_url)


func _test_apply_external_snapshot_and_mujoco_bridge_lazy_init(t: TestHarness) -> void:
	var sim := SettlementSim.new()
	var bridge := MuJoCoBridge.new()
	if t.tree != null:
		t.tree.root.add_child(bridge)
	bridge.setup(sim)

	# Review Focus #3: Worker MUST remain lazy/unstarted at initial boot!
	t.assert_false(bridge.worker_started, "MuJoCoBridge.worker_started == false at initial boot")
	t.assert_false(sim.soft_contact.worker_started, "adapter.worker_started == false at initial boot")
	t.assert_eq(sim.soft_contact.backend_mode, "analytical_soft_contact", "initial backend is analytical_soft_contact")

	var sig_counts := {
		"snapshots": 0,
		"backends": [],
		"last_state": {},
	}
	bridge.snapshot_updated.connect(func(st: Dictionary) -> void:
		sig_counts["snapshots"] = int(sig_counts["snapshots"]) + 1
		sig_counts["last_state"] = st
	)
	bridge.backend_changed.connect(func(mode: String) -> void:
		(sig_counts["backends"] as Array).append(mode)
	)

	# Headless activate & step falls back cleanly to analytical_soft_contact
	var act_res := bridge.activate_bench("bioprint_gripper_bench")
	t.assert_true(bool(act_res.get("ok", false)), "activate_bench succeeds headless")
	t.assert_false(bridge.worker_started, "headless activate_bench does not falsely claim WASM worker started")

	bridge.set_command(6.0, 0.5, 1.0)
	var step_nom := bridge.step_bench(25)
	t.assert_true(bool(step_nom.get("ok", false)), "bridge.step_bench succeeds nominally")
	t.assert_true(int(step_nom.get("ncon", 0)) >= 1, "bridge nominal step produces ncon >= 1")
	t.assert_true(float(step_nom.get("peak_force_n", 99.0)) < 12.0, "bridge nominal peak_force_n < 12.0 N")
	t.assert_gt(int(sig_counts["snapshots"]), 0, "snapshot_updated signal emitted")

	# External MuJoCo 4.1.0 WASM snapshot ingestion (nominal + overload)
	var wasm_nom := {
		"backend": "mujoco_wasm_worker",
		"mujoco_version": "4.1.0",
		"bench_id": "bioprint_gripper_bench",
		"sim_time_s": 0.15,
		"steps_run": 25,
		"ncon": 8,
		"contact_force_n": 4.02,
		"peak_force_n": 6.07,
		"compression_mm": 1.21,
		"contact_pressure_kpa": 5.03,
		"qpos": [0.00146, 0.00146, 0.0],
		"all_finite": true,
	}
	var ing_nom := bridge.ingest_external_snapshot(wasm_nom)
	t.assert_true(bool(ing_nom.get("ok", false)), "valid external WASM snapshot ingested")
	t.assert_eq(sim.soft_contact.backend_mode, "mujoco_wasm_worker", "backend_mode upgraded to mujoco_wasm_worker")
	t.assert_true(bridge.worker_started, "worker_started becomes true after WASM snapshot")
	t.assert_contains(sig_counts["backends"], "mujoco_wasm_worker", "backend_changed emitted mujoco_wasm_worker")
	t.assert_eq(sim.soft_contact.ncon, 8, "WASM ncon == 8 ingested")
	t.assert_near(sim.soft_contact.peak_force_n, 6.07, 1e-3, "WASM peak_force_n ingested")
	t.assert_near(sim.soft_contact.indentation_mm, 1.21, 1e-3, "WASM compression_mm alias mapped to indentation_mm")
	t.assert_false(sim.soft_contact.fault_active, "nominal WASM snapshot has no fault")

	# External overload snapshot raises red hazard
	var wasm_over := {
		"backend": "mujoco_wasm_worker",
		"mujoco_version": "4.1.0",
		"bench_id": "bioprint_gripper_bench",
		"sim_time_s": 0.25,
		"steps_run": 50,
		"ncon": 8,
		"contact_force_n": 63.3,
		"peak_force_n": 94.75,
		"indentation_mm": 11.01,
		"contact_pressure_kpa": 79.14,
		"qpos": [0.01125, 0.01125, 0.0],
		"hazard_triggered": true,
		"all_finite": true,
	}
	var ing_over := bridge.ingest_external_snapshot(wasm_over)
	t.assert_true(bool(ing_over.get("ok", false)), "overload external WASM snapshot ingested")
	t.assert_true(sim.soft_contact.fault_active, "overload WASM snapshot triggers fault_active")
	t.assert_true(sim.hazards.has_hazard("mujoco_bioprint_crush"), "overload WASM snapshot raises mujoco_bioprint_crush")

	# Non-finite external snapshot rejected atomically without corrupting live state
	var bad_snap := {
		"backend": "mujoco_wasm_worker",
		"bench_id": "bioprint_gripper_bench",
		"peak_force_n": NAN,
		"ncon": 4,
		"all_finite": false,
	}
	var ing_bad := bridge.ingest_external_snapshot(bad_snap)
	t.assert_false(bool(ing_bad.get("ok", true)), "non-finite external snapshot rejected")
	t.assert_near(sim.soft_contact.peak_force_n, 94.75, 1e-3, "failed snapshot preserves previous peak_force_n")

	# External reset snapshot clears fault and HazardEngine alert cleanly
	var wasm_reset := {
		"backend": "mujoco_wasm_worker",
		"mujoco_version": "4.1.0",
		"bench_id": "bioprint_gripper_bench",
		"sim_time_s": 0.0,
		"ncon": 0,
		"contact_force_n": 0.0,
		"peak_force_n": 0.0,
		"compression_mm": 0.0,
		"contact_pressure_kpa": 0.0,
		"qpos": [0.0, 0.0, 0.0],
		"hazard_triggered": false,
		"all_finite": true,
	}
	var ing_reset := bridge.ingest_external_snapshot(wasm_reset)
	t.assert_true(bool(ing_reset.get("ok", false)), "external reset snapshot ingested cleanly")
	t.assert_false(sim.soft_contact.fault_active, "external reset snapshot clears fault_active")
	t.assert_eq(sim.soft_contact.step_count, 0, "external reset snapshot resets step_count to 0")
	t.assert_false(sim.hazards.has_hazard("mujoco_bioprint_crush"), "external reset snapshot clears mujoco_bioprint_crush")

	# Re-trigger and verify bridge.reset_bench() clears hazard too
	bridge.ingest_external_snapshot(wasm_over)
	t.assert_true(sim.hazards.has_hazard("mujoco_bioprint_crush"), "re-ingested overload raises mujoco_bioprint_crush")
	bridge.reset_bench()
	t.assert_false(sim.soft_contact.fault_active, "bridge.reset_bench clears fault_active")
	t.assert_false(sim.hazards.has_hazard("mujoco_bioprint_crush"), "bridge.reset_bench clears mujoco_bioprint_crush")

	# Fix Round 1 Important #1: stale mismatched bench_id snapshot rejected without mutating state or raising hazard
	bridge.select_bench("diaper_soft_actuator_bench")
	var pre_steps := sim.soft_contact.step_count
	var pre_faults := sim.soft_contact.faulted_trials
	var stale_res := bridge.ingest_external_snapshot(wasm_over)
	t.assert_false(bool(stale_res.get("ok", true)), "stale mismatched bench_id snapshot rejected")
	t.assert_eq(str(stale_res.get("error", "")), "stale_bench_snapshot", "stale bench error == stale_bench_snapshot")
	t.assert_true(bool(stale_res.get("ignored", false)), "stale bench snapshot sets ignored == true")
	t.assert_eq(sim.soft_contact.active_bench_id, "diaper_soft_actuator_bench", "active_bench_id preserved after stale snapshot")
	t.assert_eq(sim.soft_contact.step_count, pre_steps, "step_count unchanged after stale snapshot")
	t.assert_eq(sim.soft_contact.faulted_trials, pre_faults, "faulted_trials unchanged after stale snapshot")
	t.assert_false(sim.soft_contact.fault_active, "fault_active unchanged after stale snapshot")
	t.assert_false(sim.hazards.has_hazard("mujoco_bioprint_crush"), "stale bioprint overload raises zero bioprint hazard")
	var stale_alias_res := sim.soft_contact.apply_external_snapshot({
		"active_bench_id": "drone_fixture_assembly_bench",
		"peak_force_n": 110.0,
		"ncon": 12,
	}, sim.hazards, 5.0)
	t.assert_eq(str(stale_alias_res.get("error", "")), "stale_bench_snapshot", "active_bench_id mismatch rejected as stale_bench_snapshot")
	t.assert_false(sim.hazards.has_hazard("mujoco_fixture_jam"), "stale active_bench_id raises zero hazard")

	# Fix Round 1 Important #2: error payloads, non-bool all_finite, and empty-telemetry dicts rejected cleanly
	var step_before_rej := sim.soft_contact.step_count
	var err_snap := sim.soft_contact.apply_external_snapshot({
		"ok": false,
		"error": "worker_crash",
		"bench_id": "diaper_soft_actuator_bench",
		"peak_force_n": 95.0,
	}, sim.hazards, 5.1)
	t.assert_false(bool(err_snap.get("ok", true)), "ok=false snapshot rejected")
	t.assert_eq(str(err_snap.get("error", "")), "snapshot_error", "ok=false returns snapshot_error")
	t.assert_eq(sim.soft_contact.step_count, step_before_rej, "ok=false does not increment step_count")

	var non_bool_ok := sim.soft_contact.apply_external_snapshot({
		"ok": "true",
		"bench_id": "diaper_soft_actuator_bench",
		"peak_force_n": 10.0,
	}, sim.hazards, 5.1)
	t.assert_eq(str(non_bool_ok.get("error", "")), "snapshot_error", "non-bool ok field rejected")

	var non_bool_finite := sim.soft_contact.apply_external_snapshot({
		"bench_id": "diaper_soft_actuator_bench",
		"all_finite": "false",
		"peak_force_n": 10.0,
	}, sim.hazards, 5.1)
	t.assert_false(bool(non_bool_finite.get("ok", true)), "non-bool all_finite rejected")
	t.assert_eq(str(non_bool_finite.get("error", "")), "non_finite_snapshot", "non-bool all_finite returns non_finite_snapshot")
	t.assert_eq(sim.soft_contact.step_count, step_before_rej, "non-bool all_finite does not increment step_count")

	var empty_telem := sim.soft_contact.apply_external_snapshot({"unrelated": 1}, sim.hazards, 5.1)
	t.assert_false(bool(empty_telem.get("ok", true)), "empty-telemetry dict rejected")
	t.assert_eq(str(empty_telem.get("error", "")), "missing_telemetry", "empty-telemetry returns missing_telemetry")
	t.assert_eq(sim.soft_contact.step_count, step_before_rej, "empty-telemetry does not increment step_count")

	var big_qpos: Array = []
	for qi in range(65):
		big_qpos.append(float(qi) * 0.001)
	var big_q_snap := sim.soft_contact.apply_external_snapshot({
		"bench_id": "diaper_soft_actuator_bench",
		"qpos": big_qpos,
	}, sim.hazards, 5.1)
	t.assert_false(bool(big_q_snap.get("ok", true)), "oversized qpos (>64) snapshot rejected")
	t.assert_eq(str(big_q_snap.get("error", "")), "invalid_qpos", "oversized qpos returns invalid_qpos")

	# Fix Round 1 Important #4: _on_js_error latches _web_worker_failed and falls back cleanly; bind_sim resets latch
	bridge._on_js_error(["wasm_instantiate_failed"])
	t.assert_true(bridge._web_worker_failed, "_on_js_error latches _web_worker_failed == true")
	t.assert_eq(sim.soft_contact.backend_mode, "analytical_soft_contact", "_on_js_error falls back to analytical_soft_contact")
	t.assert_false(bridge.worker_started, "_on_js_error clears worker_started")
	var latched_step := bridge.step_bench(10)
	t.assert_true(bool(latched_step.get("ok", false)), "step_bench degrades seamlessly while web worker failure latched")
	t.assert_eq(str(latched_step.get("backend_mode", "")), "analytical_soft_contact", "latched fallback executes analytical_soft_contact")

	# Fix Round 1 Important #3: stale sidecar HTTP epoch response ignored after reset_bench(), invalid JSON falls back
	bridge.select_bench("bioprint_gripper_bench")
	bridge._inflight_sidecar_epoch = bridge._sidecar_epoch
	bridge._sidecar_busy = true
	bridge.reset_bench()
	var overload_body := JSON.stringify(wasm_over).to_utf8_buffer()
	bridge._on_sidecar_http_completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), overload_body)
	t.assert_false(sim.soft_contact.fault_active, "stale sidecar HTTP response after reset_bench does not clobber reset state")
	t.assert_false(sim.hazards.has_hazard("mujoco_bioprint_crush"), "stale sidecar HTTP response raises zero hazard")

	sim.soft_contact.backend_mode = "local_mujoco_sidecar"
	bridge._inflight_sidecar_epoch = bridge._sidecar_epoch
	bridge._sidecar_busy = true
	bridge._on_sidecar_http_completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), "{not-json".to_utf8_buffer())
	t.assert_eq(sim.soft_contact.backend_mode, "analytical_soft_contact", "invalid sidecar JSON triggers analytical fallback")

	sim.soft_contact.backend_mode = "local_mujoco_sidecar"
	bridge._inflight_sidecar_epoch = bridge._sidecar_epoch
	bridge._sidecar_busy = true
	bridge._on_sidecar_http_completed(
		HTTPRequest.RESULT_SUCCESS,
		200,
		PackedStringArray(),
		JSON.stringify({"ok": false, "error": "sidecar_bad"}).to_utf8_buffer()
	)
	t.assert_eq(sim.soft_contact.backend_mode, "analytical_soft_contact", "sidecar error payload triggers analytical fallback")

	# Re-binding sim resets _web_worker_failed latch cleanly
	bridge.bind_sim(sim)
	t.assert_false(bridge._web_worker_failed, "bind_sim resets _web_worker_failed latch")

	if bridge.get_parent() != null:
		bridge.get_parent().remove_child(bridge)
	bridge.free()


func _test_extreme_analytical_parameter_sweeps(t: TestHarness) -> void:
	var adapter := SoftContactSolverAdapter.new()
	var hazards := HazardEngine.new()
	var all_finite := true
	var sweeps_run := 0

	for bid in adapter.get_bench_ids():
		for comp in [0.2, 2.5]:
			for spd in [0.1, 3.0]:
				for force_n in [0.0, 200.0]:
					for steps in [1, 500]:
						adapter.select_bench(bid)
						adapter.set_command(force_n, spd, comp, -180.0 if steps == 1 else 180.0)
						adapter.step_analytical(steps, hazards, 10.0)
						sweeps_run += 1
						if (
							not is_finite(adapter.contact_force_n)
							or not is_finite(adapter.peak_force_n)
							or not is_finite(adapter.indentation_mm)
							or not is_finite(adapter.contact_pressure_kpa)
							or not is_finite(adapter.sim_time_s)
							or adapter.contact_force_n < 0.0
							or adapter.peak_force_n < 0.0
							or adapter.indentation_mm < 0.0
						):
							all_finite = false
						for qv in adapter.qpos:
							if not is_finite(qv):
								all_finite = false

	t.assert_eq(sweeps_run, 48, "ran all 48 extreme analytical parameter combinations across 3 benches")
	t.assert_true(all_finite, "all 48 extreme compliance/speed/force/step sweeps stay finite and non-negative")


func _test_save_v1_and_v2_migration_to_v3_and_atomic_rollback(t: TestHarness) -> void:
	t.assert_eq(SettlementSim.SAVE_SCHEMA, "living-settlement-sim/save/7", "SettlementSim.SAVE_SCHEMA == living-settlement-sim/save/7")

	var src := SettlementSim.new()
	t.assert_true(src.soft_contact is SoftContactSolverAdapter, "SettlementSim owns SoftContactSolverAdapter")
	t.assert_eq(src.visual_asset_tier, "tier1", "SettlementSim defaults visual_asset_tier == tier1")

	src.clock.sim_hours = 51.5
	src.clock.set_speed(10.0)
	src.weather.set_regime("cloudy")
	src.economy.cash_usd = 8888.25
	src.economy.research_points = 142.5
	src.power_water.battery_soc_kwh = 92.0
	src.bio_labs.bioprinting["completed_constructs"] = 3
	src.kitchen.raw_food_kg = 11.5
	src.recreation.set_barbell_load_kg(175.0)
	src.voice_settings["tts_enabled"] = true
	src.last_power_self_frac = 0.71
	src.last_water_self_frac = 0.82
	src.last_food_self_frac = 0.64

	var full_v3_dict: Dictionary = JSON.parse_string(src.serialize_save_json())
	t.assert_eq(str(full_v3_dict.get("schema", "")), SettlementSim.SAVE_SCHEMA, "serialized schema is " + SettlementSim.SAVE_SCHEMA)
	t.assert_true(full_v3_dict.has("soft_contact"), "save/3 includes soft_contact section")
	t.assert_eq(str(full_v3_dict.get("visual_asset_tier", "")), "tier1", "save/3 includes visual_asset_tier")

	# 1. Genuine M1 save/1 -> save/3 migration
	var v1_dict := {"schema": "living-settlement-sim/save/1"}
	for m1_sec in SettlementSim.REQUIRED_SAVE_SECTIONS:
		v1_dict[m1_sec] = full_v3_dict[m1_sec]
	var v1_json := JSON.stringify(v1_dict, "  ", true)

	var target_v1 := SettlementSim.new()
	var sc_ref_v1 := target_v1.soft_contact
	target_v1.set_visual_asset_tier("tier0")
	target_v1.soft_contact.select_bench("diaper_soft_actuator_bench")
	target_v1.soft_contact.set_command(120.0)
	target_v1.soft_contact.step_analytical(10, target_v1.hazards, 1.0)
	var v1_res := target_v1.load_save_json(v1_json)
	t.assert_true(bool(v1_res.get("ok", false)), "genuine save/1 migrates cleanly into save/3")
	t.assert_true(target_v1.soft_contact == sc_ref_v1, "save/1 load preserves soft_contact object reference")
	t.assert_near(target_v1.economy.cash_usd, 8888.25, 1e-4, "save/1 cash_usd preserved")
	t.assert_eq(target_v1.soft_contact.active_bench_id, "bioprint_gripper_bench", "save/1 resets soft_contact bench to default")
	t.assert_near(target_v1.soft_contact.target_force_n, 6.0, 1e-4, "save/1 resets soft_contact force to 6.0 N default")
	t.assert_eq(target_v1.soft_contact.faulted_trials, 0, "save/1 resets soft_contact faulted_trials to 0")
	t.assert_eq(target_v1.visual_asset_tier, "tier1", "save/1 sets visual_asset_tier to tier1 default")

	# 2. Genuine M2 save/2 -> save/3 migration (all M1 + M2 keys, NO M3 keys!)
	var v2_dict := {"schema": "living-settlement-sim/save/2"}
	for m1_sec in SettlementSim.REQUIRED_SAVE_SECTIONS:
		v2_dict[m1_sec] = full_v3_dict[m1_sec]
	for m2_sec in SettlementSim.REQUIRED_SAVE_V2_SECTIONS:
		v2_dict[m2_sec] = full_v3_dict[m2_sec]
	var v2_json := JSON.stringify(v2_dict, "  ", true)

	var target_v2 := SettlementSim.new()
	var sc_ref_v2 := target_v2.soft_contact
	target_v2.set_visual_asset_tier("tier0")
	target_v2.soft_contact.select_bench("drone_fixture_assembly_bench")
	target_v2.soft_contact.set_command(100.0)
	target_v2.soft_contact.step_analytical(10, target_v2.hazards, 2.0)
	var v2_res := target_v2.load_save_json(v2_json)
	t.assert_true(bool(v2_res.get("ok", false)), "genuine save/2 migrates cleanly into save/3")
	t.assert_true(target_v2.soft_contact == sc_ref_v2, "save/2 load preserves soft_contact object reference")
	t.assert_near(target_v2.economy.cash_usd, 8888.25, 1e-4, "save/2 cash_usd preserved")
	t.assert_eq(int(target_v2.bio_labs.bioprinting["completed_constructs"]), 3, "save/2 bio_labs preserved")
	t.assert_near(target_v2.kitchen.raw_food_kg, 11.5, 1e-4, "save/2 kitchen preserved")
	t.assert_near(float(target_v2.recreation.gym["barbell_load_kg"]), 175.0, 1e-4, "save/2 recreation preserved")
	t.assert_true(bool(target_v2.voice_settings["tts_enabled"]), "save/2 voice_settings preserved")
	t.assert_near(target_v2.last_power_self_frac, 0.71, 1e-4, "save/2 telemetry_cache preserved")
	t.assert_eq(target_v2.soft_contact.active_bench_id, "bioprint_gripper_bench", "save/2 initializes default soft_contact bench")
	t.assert_eq(target_v2.soft_contact.faulted_trials, 0, "save/2 initializes default soft_contact faulted_trials")
	t.assert_eq(target_v2.visual_asset_tier, "tier1", "save/2 initializes visual_asset_tier == tier1")

	# 3. Full save/3 round-trip with mutated soft_contact + visual_asset_tier = "tier0"
	src.set_visual_asset_tier("tier0")
	src.soft_contact.select_bench("drone_fixture_assembly_bench")
	src.soft_contact.set_sidecar_url("http://localhost:8765")
	src.soft_contact.set_command(100.0, 1.4, 0.75, 25.0)
	src.soft_contact.step_analytical(15, src.hazards, 51.5)
	var raw_v3 := src.serialize_save_json()

	var loaded_v3 := SettlementSim.new()
	var sc_ref_v3 := loaded_v3.soft_contact
	var v3_res := loaded_v3.load_save_json(raw_v3)
	t.assert_true(bool(v3_res.get("ok", false)), "valid save/3 loads cleanly")
	t.assert_true(loaded_v3.soft_contact == sc_ref_v3, "save/3 preserves soft_contact object reference")
	t.assert_eq(loaded_v3.visual_asset_tier, "tier0", "save/3 preserves visual_asset_tier == tier0")
	t.assert_eq(loaded_v3.soft_contact.active_bench_id, "drone_fixture_assembly_bench", "save/3 preserves active_bench_id")
	t.assert_eq(loaded_v3.soft_contact.sidecar_url, "http://localhost:8765", "save/3 preserves sidecar_url")
	t.assert_near(loaded_v3.soft_contact.target_force_n, 100.0, 1e-4, "save/3 preserves target_force_n")
	t.assert_near(loaded_v3.soft_contact.actuator_speed, 1.4, 1e-4, "save/3 preserves actuator_speed")
	t.assert_near(loaded_v3.soft_contact.pad_compliance, 0.75, 1e-4, "save/3 preserves pad_compliance")
	t.assert_true(loaded_v3.soft_contact.fault_active, "save/3 preserves fault_active")
	t.assert_eq(loaded_v3.soft_contact.faulted_trials, 1, "save/3 preserves faulted_trials")
	t.assert_eq(loaded_v3.serialize_save_json(), raw_v3, "save/3 round-trip is byte-for-byte deterministic")

	# Direct from_save_dict API works cleanly too
	var loaded_dict_sim := SettlementSim.new()
	t.assert_true(loaded_dict_sim.from_save_dict(v2_dict), "SettlementSim.from_save_dict accepts genuine save/2 dict")
	t.assert_eq(loaded_dict_sim.visual_asset_tier, "tier1", "from_save_dict(save/2) defaults visual_asset_tier == tier1")

	# 4. Review Focus #4: Corrupt save/3 payloads fail atomically leaving live state 100% untouched
	var pre_snapshot := loaded_v3.serialize_save_json()
	var corrupt_cases: Array[Dictionary] = []

	var c_missing_sc: Dictionary = JSON.parse_string(raw_v3)
	(c_missing_sc["economy"] as Dictionary)["cash_usd"] = 1.0
	c_missing_sc.erase("soft_contact")
	corrupt_cases.append({"name": "missing_soft_contact", "payload": c_missing_sc})

	var c_bad_bench: Dictionary = JSON.parse_string(raw_v3)
	(c_bad_bench["economy"] as Dictionary)["cash_usd"] = 2.0
	(c_bad_bench["soft_contact"] as Dictionary)["active_bench_id"] = "bogus_bench"
	corrupt_cases.append({"name": "unknown_soft_contact_bench", "payload": c_bad_bench})

	var c_remote_sidecar: Dictionary = JSON.parse_string(raw_v3)
	(c_remote_sidecar["economy"] as Dictionary)["cash_usd"] = 3.0
	(c_remote_sidecar["soft_contact"] as Dictionary)["sidecar_url"] = "https://evil.example.com"
	corrupt_cases.append({"name": "remote_soft_contact_sidecar_url", "payload": c_remote_sidecar})

	var c_bad_force: Dictionary = JSON.parse_string(raw_v3)
	(c_bad_force["soft_contact"] as Dictionary)["target_force_n"] = -50.0
	corrupt_cases.append({"name": "negative_soft_contact_force", "payload": c_bad_force})

	var c_bad_qpos: Dictionary = JSON.parse_string(raw_v3)
	(c_bad_qpos["soft_contact"] as Dictionary)["qpos"] = ["not_a_number"]
	corrupt_cases.append({"name": "non_numeric_soft_contact_qpos", "payload": c_bad_qpos})

	var c_big_qpos: Dictionary = JSON.parse_string(raw_v3)
	var oversized_q: Array = []
	for qi in range(65):
		oversized_q.append(0.0)
	(c_big_qpos["soft_contact"] as Dictionary)["qpos"] = oversized_q
	corrupt_cases.append({"name": "oversized_soft_contact_qpos", "payload": c_big_qpos})

	var c_missing_tier: Dictionary = JSON.parse_string(raw_v3)
	(c_missing_tier["economy"] as Dictionary)["cash_usd"] = 4.0
	c_missing_tier.erase("visual_asset_tier")
	corrupt_cases.append({"name": "missing_visual_asset_tier", "payload": c_missing_tier})

	var c_bad_tier: Dictionary = JSON.parse_string(raw_v3)
	(c_bad_tier["economy"] as Dictionary)["cash_usd"] = 5.0
	c_bad_tier["visual_asset_tier"] = "tier9_ultra"
	corrupt_cases.append({"name": "invalid_visual_asset_tier", "payload": c_bad_tier})

	for cc in corrupt_cases:
		var cname := str(cc["name"])
		var cres := loaded_v3.load_save_json(JSON.stringify(cc["payload"]))
		t.assert_false(bool(cres.get("ok", true)), "corrupt save/3 rejected: " + cname)
		t.assert_true(not str(cres.get("error", "")).is_empty(), "corrupt save/3 returns error: " + cname)
		t.assert_false(loaded_v3.from_save_dict(cc["payload"]), "from_save_dict rejects corrupt save/3: " + cname)
		t.assert_eq(loaded_v3.serialize_save_json(), pre_snapshot, "atomic rollback leaves live state 100% unchanged after: " + cname)


func _test_m20_soft_contact_neural_policies_parity_and_save(t: TestHarness) -> void:
	var adapter := SoftContactSolverAdapter.new()
	var hazards := HazardEngine.new()

	# 1. Default control_mode is manual_baseline, policies loaded for all 3 benches
	t.assert_eq(adapter.control_mode, "manual_baseline", "M20 default control_mode is manual_baseline")
	t.assert_true(adapter.has_bench_policy("bioprint_gripper_bench"), "M20 bioprint policy loaded")
	t.assert_true(adapter.has_bench_policy("diaper_soft_actuator_bench"), "M20 diaper policy loaded")
	t.assert_true(adapter.has_bench_policy("drone_fixture_assembly_bench"), "M20 drone policy loaded")

	# 2. Cross-runtime Float32 parity (< 1e-5) across all 9 parity_fixtures from res://data/soft-contact-policies.json
	var raw_pol := FileAccess.get_file_as_string(SoftContactSolverAdapter.DEFAULT_POLICIES_PATH)
	var pol_doc: Dictionary = JSON.parse_string(raw_pol) as Dictionary
	var policies_map: Dictionary = pol_doc.get("policies", {}) as Dictionary
	for bid in SoftContactSolverAdapter.BENCH_ORDER:
		var entry: Dictionary = policies_map.get(bid, {}) as Dictionary
		var fixtures: Array = entry.get("parity_fixtures", []) as Array
		t.assert_true(fixtures.size() >= 3, "M20 %s has >= 3 parity fixtures" % bid)
		for fx_v in fixtures:
			var fx: Dictionary = fx_v as Dictionary
			var obs_arr: Array = fx.get("obs", []) as Array
			var exp_arr: Array = fx.get("expected_action", []) as Array
			var got_arr := adapter.evaluate_bench_policy(bid, obs_arr)
			t.assert_eq(got_arr.size(), exp_arr.size(), "M20 %s:%s action dim matches" % [bid, str(fx.get("label", ""))])
			var max_diff := 0.0
			for i in range(mini(got_arr.size(), exp_arr.size())):
				max_diff = maxf(max_diff, absf(got_arr[i] - float(exp_arr[i])))
			t.assert_true(max_diff < 1e-5, "M20 %s:%s GDScript MLP parity max_diff=%.6f < 1e-5" % [bid, str(fx.get("label", "")), max_diff])

	# 3. Switching modes and benches cleanly + extreme sweep finiteness
	var bad_mode := adapter.set_control_mode("auto_override")
	t.assert_false(bool(bad_mode.get("ok", true)), "M20 rejects invalid control_mode")
	t.assert_eq(adapter.control_mode, "manual_baseline", "M20 invalid set_control_mode preserves state")

	var ok_mode := adapter.set_control_mode("neural_policy")
	t.assert_true(bool(ok_mode.get("ok", false)), "M20 switches to neural_policy")
	t.assert_eq(adapter.control_mode, "neural_policy", "M20 control_mode == neural_policy")
	for bid in SoftContactSolverAdapter.BENCH_ORDER:
		t.assert_true(adapter.select_bench(bid), "M20 select_bench(%s) under neural_policy" % bid)
		t.assert_eq(adapter.control_mode, "neural_policy", "M20 bench switch preserves neural_policy when target has policy")
		var spec := adapter.get_bench_spec(bid)
		var nom_f := float(spec.get("nominal_command_n", 6.0))
		adapter.set_command(nom_f, 1.0, 0.45, 45.0 if bid == "diaper_soft_actuator_bench" else 0.0)
		adapter.step_analytical(40, hazards, 10.0)
		t.assert_true(adapter.ncon >= 1, "M20 %s neural_policy establishes contact" % bid)
		t.assert_false(adapter.fault_active, "M20 %s neural_policy nominal/stiff has zero fault" % bid)
		t.assert_true(is_finite(adapter.peak_force_n) and is_finite(adapter.indentation_mm), "M20 %s neural_policy finite" % bid)
		# Extreme operator sweep stays finite
		adapter.set_command(200.0, 3.0, 0.2, 180.0)
		adapter.step_analytical(20, hazards, 10.5)
		t.assert_true(is_finite(adapter.peak_force_n) and is_finite(adapter.contact_force_n), "M20 %s neural_policy extreme sweep finite" % bid)
		adapter.reset_bench(hazards)

	# 4. Fail-closed policy loader rejects mutated xml_sha256, safety flags, and NaN bias
	var scratch := SoftContactSolverAdapter.new()
	var bad_sha_doc: Dictionary = pol_doc.duplicate(true)
	(bad_sha_doc["policies"]["bioprint_gripper_bench"] as Dictionary)["xml_sha256"] = "0".repeat(64)
	t.assert_false(scratch.load_policy_bundle_from_json(JSON.stringify(bad_sha_doc)), "M20 rejects mismatched xml_sha256 bundle")
	t.assert_false(scratch.has_bench_policy("bioprint_gripper_bench"), "M20 failed bundle clears bioprint policy")
	t.assert_eq(scratch.control_mode, "manual_baseline", "M20 failed bundle keeps manual_baseline")
	var refuse_neural := scratch.set_control_mode("neural_policy")
	t.assert_false(bool(refuse_neural.get("ok", true)), "M20 refuses neural_policy when active bench has no valid policy")

	var bad_safety_doc: Dictionary = pol_doc.duplicate(true)
	bad_safety_doc["simulation_only"] = false
	t.assert_false(scratch.load_policy_bundle_from_json(JSON.stringify(bad_safety_doc)), "M20 rejects simulation_only=false")

	var bad_phys_doc: Dictionary = pol_doc.duplicate(true)
	bad_phys_doc["physical_operation_authorized"] = true
	t.assert_false(scratch.load_policy_bundle_from_json(JSON.stringify(bad_phys_doc)), "M20 rejects physical_operation_authorized=true")

	# 5. Backward-compatible save/7 load (omitting control_mode -> manual_baseline) & atomic tampered rejection
	var sim_m20 := SettlementSim.new()
	sim_m20.soft_contact.set_control_mode("neural_policy")
	var saved_neural := sim_m20.serialize_save_json()
	var reloaded_neural := SettlementSim.new()
	var r_ok := reloaded_neural.load_save_json(saved_neural)
	t.assert_true(bool(r_ok.get("ok", false)), "M20 save/7 with control_mode=neural_policy loads cleanly")
	t.assert_eq(reloaded_neural.soft_contact.control_mode, "neural_policy", "M20 save/7 preserves control_mode=neural_policy")
	t.assert_eq(reloaded_neural.serialize_save_json(), saved_neural, "M20 save/7 round-trip deterministic")

	# Pre-M20 save/7 payload without control_mode key defaults to manual_baseline
	var pre_m20_dict: Dictionary = JSON.parse_string(saved_neural) as Dictionary
	(pre_m20_dict["soft_contact"] as Dictionary).erase("control_mode")
	var reloaded_legacy := SettlementSim.new()
	reloaded_legacy.soft_contact.set_control_mode("neural_policy")
	var leg_ok := reloaded_legacy.load_save_json(JSON.stringify(pre_m20_dict))
	t.assert_true(bool(leg_ok.get("ok", false)), "M20 pre-M20 save/7 without control_mode loads cleanly")
	t.assert_eq(reloaded_legacy.soft_contact.control_mode, "manual_baseline", "M20 pre-M20 save/7 defaults control_mode to manual_baseline")

	# Tampered control_mode in save/7 fails closed atomically
	var pre_snap := reloaded_neural.serialize_save_json()
	for bad_cm in ["auto_hack", 42, null]:
		var bad_save: Dictionary = JSON.parse_string(saved_neural) as Dictionary
		(bad_save["soft_contact"] as Dictionary)["control_mode"] = bad_cm
		var bad_res := reloaded_neural.load_save_json(JSON.stringify(bad_save))
		t.assert_false(bool(bad_res.get("ok", true)), "M20 rejects tampered save/7 control_mode=%s" % str(bad_cm))
		t.assert_eq(reloaded_neural.serialize_save_json(), pre_snap, "M20 atomic rollback preserves state on bad control_mode")

	# 6. Review-Team Hardening: Analytical stability across 200-step sweeps (default, bioprint 6N, stiff, soft, rest, diaper gantry, chunk invariance)
	for bid in SoftContactSolverAdapter.BENCH_ORDER:
		var spec := adapter.get_bench_spec(bid)
		var nom_f := float(spec.get("nominal_command_n", 6.0))
		var sweep_cases: Array = [
			{"label": "default_nom", "force": nom_f, "speed": 0.5, "comp": 1.0, "pos": 0.0},
			{"label": "stiff_fast", "force": nom_f, "speed": 1.5, "comp": 0.45, "pos": 0.0},
			{"label": "soft_slow", "force": nom_f, "speed": 0.5, "comp": 1.8, "pos": 0.0},
		]
		if bid == "bioprint_gripper_bench":
			sweep_cases.append({"label": "ui_default_6N", "force": 6.0, "speed": 0.5, "comp": 1.0, "pos": 0.0})
		for sc in sweep_cases:
			var a_base := SoftContactSolverAdapter.new()
			var a_neur := SoftContactSolverAdapter.new()
			var hz := HazardEngine.new()
			a_base.select_bench(bid)
			a_neur.select_bench(bid)
			a_neur.set_control_mode("neural_policy")
			a_base.set_command(float(sc["force"]), float(sc["speed"]), float(sc["comp"]), float(sc["pos"]))
			a_neur.set_command(float(sc["force"]), float(sc["speed"]), float(sc["comp"]), float(sc["pos"]))
			for _k in range(8):
				a_base.step_analytical(25, hz, 1.0)
				a_neur.step_analytical(25, hz, 1.0)
			t.assert_false(
				a_neur.fault_active,
				"M20 hardening %s:%s analytical neural_policy 200-step zero fault (peak=%.2f N)" % [bid, str(sc["label"]), a_neur.peak_force_n]
			)
			t.assert_true(
				a_neur.ncon >= 1 and a_neur.peak_force_n <= a_base.peak_force_n + 0.05 and a_neur.contact_force_n >= 0.4 * float(sc["force"]),
				"M20 hardening %s:%s analytical neural tracks target (steady=%.2f N, peak=%.2f N <= baseline %.2f N)" % [bid, str(sc["label"]), a_neur.contact_force_n, a_neur.peak_force_n, a_base.peak_force_n]
			)

		# Rest (0.0 N) MUST stay unloaded with ncon == 0 and passed_trials == 0
		var a_rest := SoftContactSolverAdapter.new()
		a_rest.select_bench(bid)
		a_rest.set_control_mode("neural_policy")
		a_rest.set_command(0.0, 0.5, 1.0, 0.0)
		a_rest.step_analytical(50, hazards, 2.0)
		t.assert_eq(a_rest.ncon, 0, "M20 hardening %s neural_policy rest 0 N has ncon == 0" % bid)
		t.assert_eq(a_rest.passed_trials, 0, "M20 hardening %s neural_policy rest 0 N does not credit passed_trials" % bid)

	# Diaper gantry_x tracks smoothly under neural_policy & chunk-size invariance holds
	var a_chunk_big := SoftContactSolverAdapter.new()
	var a_chunk_sm := SoftContactSolverAdapter.new()
	a_chunk_big.select_bench("diaper_soft_actuator_bench")
	a_chunk_sm.select_bench("diaper_soft_actuator_bench")
	a_chunk_big.set_control_mode("neural_policy")
	a_chunk_sm.set_control_mode("neural_policy")
	a_chunk_big.set_command(12.0, 0.5, 1.0, 90.0)
	a_chunk_sm.set_command(12.0, 0.5, 1.0, 90.0)
	a_chunk_big.step_analytical(30, hazards, 3.0)
	for _c in range(10):
		a_chunk_sm.step_analytical(3, hazards, 3.0)
	t.assert_near(a_chunk_big.peak_force_n, a_chunk_sm.peak_force_n, 1e-4, "M20 hardening analytical neural_policy chunk-size invariant peak")
	t.assert_near(a_chunk_big.contact_force_n, a_chunk_sm.contact_force_n, 1e-4, "M20 hardening analytical neural_policy chunk-size invariant force")
	t.assert_true(a_chunk_big.qpos.size() >= 1 and a_chunk_big.qpos[0] > 0.005, "M20 hardening diaper neural_policy advances qpos[0] toward 90 mm")

	# 7. Review-Team Hardening: Strict fail-closed loader & fallback bench rejection
	var fb_adapter := SoftContactSolverAdapter.new("res://data/nonexistent_benches_404.json", SoftContactSolverAdapter.DEFAULT_POLICIES_PATH)
	t.assert_false(fb_adapter.has_bench_policy("bioprint_gripper_bench"), "M20 hardening fallback benches without mjcf_xml refuse policy load")

	var hard_scratch := SoftContactSolverAdapter.new()
	hard_scratch.set_control_mode("neural_policy")
	var bad_cases: Array = []
	var c_clin: Dictionary = pol_doc.duplicate(true)
	c_clin["clinical_or_pediatric_authorized"] = true
	bad_cases.append({"name": "clinical_true", "json": JSON.stringify(c_clin)})
	var c_mfg: Dictionary = pol_doc.duplicate(true)
	c_mfg["manufacturing_release"] = true
	bad_cases.append({"name": "mfg_true", "json": JSON.stringify(c_mfg)})
	var c_pid: Dictionary = pol_doc.duplicate(true)
	(c_pid["policies"]["bioprint_gripper_bench"] as Dictionary)["policy_id"] = "bad id!"
	bad_cases.append({"name": "bad_policy_id", "json": JSON.stringify(c_pid)})
	var c_extra: Dictionary = pol_doc.duplicate(true)
	(c_extra["policies"] as Dictionary)["rogue_bench"] = (c_extra["policies"]["bioprint_gripper_bench"] as Dictionary).duplicate(true)
	bad_cases.append({"name": "extra_bench_key", "json": JSON.stringify(c_extra)})
	var c_non_str: Dictionary = pol_doc.duplicate(true)
	((c_non_str["policies"]["bioprint_gripper_bench"] as Dictionary)["layers"][0] as Dictionary)["bias_f32_b64"] = 12345678
	bad_cases.append({"name": "numeric_b64", "json": JSON.stringify(c_non_str)})
	var c_bad_em: Dictionary = pol_doc.duplicate(true)
	((c_bad_em["policies"]["bioprint_gripper_bench"] as Dictionary)["eval_metrics"] as Dictionary)["baseline_nominal_peak_n"] = []
	bad_cases.append({"name": "bad_eval_metrics_type", "json": JSON.stringify(c_bad_em)})
	var c_entry_flag: Dictionary = pol_doc.duplicate(true)
	(c_entry_flag["policies"]["bioprint_gripper_bench"] as Dictionary)["physical_operation_authorized"] = true
	bad_cases.append({"name": "entry_conflicting_safety_flag", "json": JSON.stringify(c_entry_flag)})
	var nan_raw := PackedByteArray()
	nan_raw.resize(32 * 4)
	nan_raw.encode_float(0, NAN)
	var c_nan_b: Dictionary = pol_doc.duplicate(true)
	((c_nan_b["policies"]["bioprint_gripper_bench"] as Dictionary)["layers"][0] as Dictionary)["bias_f32_b64"] = Marshalls.raw_to_base64(nan_raw)
	bad_cases.append({"name": "nan_bias_f32", "json": JSON.stringify(c_nan_b)})
	bad_cases.append({"name": "proto_key", "json": "{\"__proto__\": {\"x\": 1}, " + raw_pol.substr(1)})

	for bc in bad_cases:
		var ok_l := hard_scratch.load_policy_bundle_from_json(str(bc["json"]))
		t.assert_false(ok_l, "M20 hardening GDScript loader rejects %s" % str(bc["name"]))
		t.assert_eq(hard_scratch.control_mode, "manual_baseline", "M20 hardening demotes control_mode on failed load (%s)" % str(bc["name"]))

	# 8. Review-Team Hardening: Operator-owned control_mode, mixed-version fail-closed, policy_error, & bridge race guards
	var snap_adapter := SoftContactSolverAdapter.new()
	snap_adapter.set_control_mode("neural_policy")
	# In-flight snapshot carrying manual_baseline MUST NOT revert operator-owned neural_policy while policy_loaded=true
	var stale_res := snap_adapter.apply_external_snapshot({
		"bench_id": "bioprint_gripper_bench",
		"backend_mode": "mujoco_wasm_worker",
		"control_mode": "manual_baseline",
		"policy_loaded": true,
		"policy_id": "bioprint_gripper_bench_mlp_v1",
		"sim_time_s": 0.05,
		"step_count": 25,
		"ncon": 8,
		"contact_force_n": 3.8,
		"peak_force_n": 3.9,
		"indentation_mm": 1.1,
		"qpos": [0.002, 0.002, 0.0],
		"all_finite": true,
	}, hazards, 4.0)
	t.assert_true(bool(stale_res.get("ok", false)), "M20 hardening accepts valid telemetry snapshot")
	t.assert_eq(snap_adapter.control_mode, "neural_policy", "M20 hardening operator-owned neural_policy preserved across in-flight manual snapshot")

	# Reverse direction: operator switched back to manual_baseline; in-flight neural_policy snapshot MUST NOT revert it
	snap_adapter.set_control_mode("manual_baseline")
	var stale_neur_res := snap_adapter.apply_external_snapshot({
		"bench_id": "bioprint_gripper_bench",
		"backend_mode": "mujoco_wasm_worker",
		"control_mode": "neural_policy",
		"policy_loaded": true,
		"policy_id": "bioprint_gripper_bench_mlp_v1",
		"sim_time_s": 0.06,
		"step_count": 30,
		"ncon": 8,
		"contact_force_n": 3.8,
		"peak_force_n": 3.9,
		"indentation_mm": 1.1,
		"qpos": [0.002, 0.002, 0.0],
		"all_finite": true,
	}, hazards, 4.05)
	t.assert_true(bool(stale_neur_res.get("ok", false)), "M20 hardening accepts valid in-flight neural snapshot")
	t.assert_eq(snap_adapter.control_mode, "manual_baseline", "M20 hardening operator-owned manual_baseline preserved across in-flight neural snapshot")
	snap_adapter.set_control_mode("neural_policy")

	# Backend reporting policy_loaded=false + policy_error MUST demote control_mode and propagate to get_state_summary()
	var fail_closed_res := snap_adapter.apply_external_snapshot({
		"bench_id": "bioprint_gripper_bench",
		"backend_mode": "mujoco_wasm_worker",
		"control_mode": "manual_baseline",
		"policy_loaded": false,
		"policy_id": "",
		"policy_error": "xml_sha256_mismatch",
		"sim_time_s": 0.05,
		"step_count": 25,
		"ncon": 0,
		"contact_force_n": 0.0,
		"peak_force_n": 0.0,
		"indentation_mm": 0.0,
		"qpos": [0.0, 0.0, 0.0],
		"all_finite": true,
	}, hazards, 4.1)
	t.assert_true(bool(fail_closed_res.get("ok", false)), "M20 hardening ingests fail-closed remote snapshot")
	var st_remote := snap_adapter.get_state_summary()
	t.assert_false(bool(st_remote.get("policy_loaded", true)), "M20 hardening summary reflects remote policy_loaded=false")
	t.assert_eq(str(st_remote.get("policy_id", "x")), "", "M20 hardening summary reflects remote policy_id=''")
	t.assert_eq(str(st_remote.get("policy_error", "")), "xml_sha256_mismatch", "M20 hardening summary propagates remote policy_error")
	t.assert_eq(snap_adapter.control_mode, "manual_baseline", "M20 hardening remote policy_loaded=false demotes control_mode")

	# Switching back to analytical_soft_contact clears sticky remote policy_loaded=false
	snap_adapter.apply_external_snapshot({
		"bench_id": "bioprint_gripper_bench",
		"backend_mode": "analytical_soft_contact",
		"sim_time_s": 0.0,
		"step_count": 0,
		"ncon": 0,
		"contact_force_n": 0.0,
		"peak_force_n": 0.0,
		"indentation_mm": 0.0,
		"qpos": [0.0, 0.0, 0.0],
		"all_finite": true,
	}, hazards, 4.12)
	t.assert_true(snap_adapter.is_active_policy_available(), "M20 hardening analytical fallback clears sticky remote policy_loaded=false")

	# Mixed-version remote backend omitting policy_loaded MUST fail closed (never claim neural_policy)
	snap_adapter.set_control_mode("neural_policy")
	snap_adapter.apply_external_snapshot({
		"bench_id": "bioprint_gripper_bench",
		"backend": "mujoco_python_sidecar",
		"sim_time_s": 0.05,
		"step_count": 25,
		"ncon": 4,
		"contact_force_n": 4.0,
		"peak_force_n": 4.0,
		"indentation_mm": 1.0,
		"qpos": [0.001, 0.001, 0.0],
		"all_finite": true,
	}, hazards, 4.15)
	t.assert_false(snap_adapter.is_active_policy_available(), "M20 hardening remote snapshot omitting policy_loaded fails closed")
	t.assert_eq(snap_adapter.control_mode, "manual_baseline", "M20 hardening mixed-version remote backend demotes control_mode")

	# Snapshot claiming neural_policy when local adapter has NO policies MUST stay manual_baseline
	var no_pol_adapter := SoftContactSolverAdapter.new(SoftContactSolverAdapter.DEFAULT_BENCHES_PATH, "res://data/nonexistent_policies_404.json")
	t.assert_eq(no_pol_adapter.policy_load_error, "policy_file_not_found", "M20 hardening missing policy file records policy_load_error")
	no_pol_adapter.apply_external_snapshot({
		"bench_id": "bioprint_gripper_bench",
		"backend_mode": "mujoco_wasm_worker",
		"control_mode": "neural_policy",
		"policy_loaded": true,
		"sim_time_s": 0.05,
		"step_count": 25,
		"ncon": 4,
		"contact_force_n": 3.5,
		"peak_force_n": 3.5,
		"indentation_mm": 1.0,
		"qpos": [0.001, 0.001, 0.0],
		"all_finite": true,
	}, hazards, 4.2)
	t.assert_eq(no_pol_adapter.control_mode, "manual_baseline", "M20 hardening snapshot cannot enable neural_policy when no local policy loaded")

	# from_save_dict downgrades neural_policy -> manual_baseline when policies unavailable
	var save_dict_neural := sim_m20.soft_contact.to_save_dict()
	t.assert_true(no_pol_adapter.from_save_dict(save_dict_neural), "M20 hardening policy-absent adapter loads neural save dict")
	t.assert_eq(no_pol_adapter.control_mode, "manual_baseline", "M20 hardening policy-absent from_save_dict downgrades to manual_baseline")

	# Canonical wire payload check: get_bench_policy_json emits canonical policies[benchId] envelope
	var wire_json := adapter.get_bench_policy_json("bioprint_gripper_bench")
	var wire_doc: Variant = JSON.parse_string(wire_json)
	t.assert_true(
		wire_doc is Dictionary
		and (wire_doc as Dictionary).has("policies")
		and ((wire_doc as Dictionary)["policies"] as Dictionary).has("bioprint_gripper_bench"),
		"M20 hardening get_bench_policy_json emits canonical policies[benchId] wire envelope"
	)

	# Mid-unload consistency: lowering loaded neural OR manual force to 0 N relaxes smoothly without wiping non-zero force while _disp_m > 0
	var a_unload := SoftContactSolverAdapter.new()
	a_unload.select_bench("bioprint_gripper_bench")
	a_unload.set_control_mode("neural_policy")
	a_unload.set_command(4.0, 0.5, 1.0, 0.0)
	a_unload.step_analytical(80, hazards, 5.0)
	var pre_unload_force := a_unload.contact_force_n
	t.assert_true(a_unload.indentation_mm > 0.1 and pre_unload_force > 1.0, "M20 hardening pre-unload neural bench establishes non-zero load")
	a_unload.set_command(0.0, 0.5, 1.0, 0.0)
	a_unload.step_analytical(25, hazards, 5.1)
	t.assert_true(a_unload.indentation_mm > 0.01, "M20 hardening mid-unload neural indentation relaxes gradually rather than snapping to zero")
	t.assert_true(a_unload.contact_force_n > 0.01 and a_unload.contact_force_n < pre_unload_force, "M20 hardening mid-unload neural contact_force_n stays non-zero and decays smoothly")
	t.assert_true(a_unload.ncon >= 1, "M20 hardening mid-unload maintains contact count while compressed")
	a_unload.step_analytical(400, hazards, 5.2)
	t.assert_eq(a_unload.ncon, 0, "M20 hardening full unload relaxes to ncon == 0")
	t.assert_eq(a_unload.contact_force_n, 0.0, "M20 hardening full unload relaxes to 0.0 N")

	# Manual mid-unload relaxation consistency as well (cmd_force == 0 while _disp_m > 0)
	var m_unload := SoftContactSolverAdapter.new()
	m_unload.select_bench("bioprint_gripper_bench")
	m_unload.set_control_mode("manual_baseline")
	m_unload.set_command(6.0, 0.5, 1.0, 0.0)
	m_unload.step_analytical(80, hazards, 5.3)
	m_unload.set_command(0.0, 0.5, 1.0, 0.0)
	m_unload.step_analytical(5, hazards, 5.35)
	t.assert_true(m_unload.indentation_mm > 0.01 and m_unload.contact_force_n > 0.01 and m_unload.ncon >= 1, "M20 hardening manual mid-unload preserves non-zero contact telemetry while compressed")

	# Behavioral MuJoCoBridge race, backpressure, backendState & sidecar failure latch guards
	var race_sim := SettlementSim.new()
	var race_bridge := MuJoCoBridge.new()
	race_bridge.setup(race_sim)
	race_bridge._sidecar_busy = true
	race_bridge._inflight_sidecar_epoch = race_bridge._sidecar_epoch
	race_bridge.set_control_mode("neural_policy")
	var stale_sidecar_body := JSON.stringify({
		"backend": "mujoco_python_sidecar",
		"bench_id": "bioprint_gripper_bench",
		"control_mode": "manual_baseline",
		"policy_loaded": true,
		"sim_time_s": 0.05,
		"step_count": 25,
		"ncon": 8,
		"contact_force_n": 6.0,
		"peak_force_n": 6.0,
		"indentation_mm": 1.2,
		"qpos": [0.002, 0.002, 0.0],
		"all_finite": true,
	}).to_utf8_buffer()
	race_bridge._on_sidecar_http_completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), stale_sidecar_body)
	t.assert_eq(race_sim.soft_contact.control_mode, "neural_policy", "M20 hardening stale sidecar HTTP response dropped after set_control_mode")
	t.assert_eq(race_sim.soft_contact.step_count, 0, "M20 hardening stale sidecar HTTP telemetry dropped after set_control_mode")

	# Sidecar failure latches _sidecar_failed = true so analytical fallback executes instead of infinite retries
	race_bridge.try_local_sidecar = true
	race_bridge._sidecar_busy = true
	race_bridge._inflight_sidecar_epoch = race_bridge._sidecar_epoch
	race_bridge._on_sidecar_http_completed(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())
	t.assert_true(race_bridge._sidecar_failed, "M20 hardening sidecar connection error latches _sidecar_failed = true")
	t.assert_false(race_bridge._can_use_local_sidecar(), "M20 hardening _can_use_local_sidecar returns false while _sidecar_failed latched")
	var bad_url_res := race_bridge.set_sidecar_url("http://evil.example:8765")
	t.assert_false(bool(bad_url_res.get("ok", true)), "M20 hardening set_sidecar_url rejects non-loopback URL")
	t.assert_true(race_bridge._sidecar_failed, "M20 hardening rejected set_sidecar_url keeps _sidecar_failed latched")
	race_bridge.set_sidecar_url("http://127.0.0.1:8765")
	t.assert_false(race_bridge._sidecar_failed, "M20 hardening valid set_sidecar_url clears _sidecar_failed latch")

	# _on_js_backend_state and _on_js_snapshot BOTH drop late pre-load replies when worker_started == false
	race_bridge.worker_started = false
	race_bridge._on_js_backend_state(["mujoco_wasm_worker", "Late backendState", "bioprint_gripper_bench"])
	t.assert_false(race_bridge.worker_started, "M20 hardening _on_js_backend_state ignores late reply when worker_started == false")
	t.assert_eq(race_sim.soft_contact.backend_mode, "analytical_soft_contact", "M20 hardening late _on_js_backend_state does not flip backend_mode")
	race_bridge._on_js_snapshot([JSON.stringify({
		"backend": "mujoco_wasm_worker",
		"bench_id": "bioprint_gripper_bench",
		"control_mode": "manual_baseline",
		"policy_loaded": true,
		"sim_time_s": 0.1,
		"step_count": 50,
		"ncon": 8,
		"contact_force_n": 95.0,
		"peak_force_n": 95.0,
		"indentation_mm": 8.0,
		"qpos": [0.008, 0.008, 0.0],
		"all_finite": true,
	})])
	t.assert_false(race_sim.soft_contact.fault_active, "M20 hardening _on_js_snapshot drops late pre-load worker snapshot when worker_started == false")
	t.assert_eq(race_sim.soft_contact.step_count, 0, "M20 hardening dropped pre-load worker snapshot leaves save state intact")

	# Play-mode Web inflight backpressure: load + step counter, reset snapshot does not clear queued step, watchdog auto-clears after >3000ms
	race_bridge.worker_started = true
	race_bridge._web_load_inflight = true
	race_bridge._web_step_inflight_count = 1
	race_bridge._web_step_dispatched_ms = Time.get_ticks_msec()
	t.assert_true(race_bridge.is_web_step_inflight(), "M20 hardening is_web_step_inflight returns true while load+step inflight")
	# Reset snapshot clears _web_load_inflight only, keeping _web_step_inflight_count == 1
	race_bridge._on_js_snapshot([JSON.stringify({
		"backend_mode": "mujoco_wasm_worker",
		"bench_id": "bioprint_gripper_bench",
		"reset": true,
		"policy_loaded": true,
		"sim_time_s": 0.0,
		"step_count": 0,
		"ncon": 0,
		"contact_force_n": 0.0,
		"peak_force_n": 0.0,
		"indentation_mm": 0.0,
		"qpos": [0.0, 0.0, 0.0],
		"all_finite": true,
	})])
	t.assert_true(race_bridge.is_web_step_inflight(), "M20 hardening reset snapshot does not prematurely clear queued step backpressure")
	# Step snapshot decrements _web_step_inflight_count to 0
	race_bridge._on_js_snapshot([JSON.stringify({
		"backend_mode": "mujoco_wasm_worker",
		"bench_id": "bioprint_gripper_bench",
		"reset": false,
		"policy_loaded": true,
		"sim_time_s": 0.05,
		"step_count": 25,
		"ncon": 4,
		"contact_force_n": 3.5,
		"peak_force_n": 3.5,
		"indentation_mm": 0.9,
		"qpos": [0.002, 0.002, 0.0],
		"all_finite": true,
	})])
	t.assert_false(race_bridge.is_web_step_inflight(), "M20 hardening step snapshot clears backpressure when inflight count hits 0")
	# Watchdog auto-clears stale >3000ms inflight state
	race_bridge._web_step_inflight_count = 1
	race_bridge._web_step_dispatched_ms = Time.get_ticks_msec() - 3500
	t.assert_false(race_bridge.is_web_step_inflight(), "M20 hardening >3000ms stall watchdog auto-clears web inflight backpressure")
	# Rejected non_finite_snapshot halts Play mode cleanly with plain-language recovery cue
	race_sim.soft_contact.running = true
	race_bridge._on_js_snapshot([JSON.stringify({
		"backend_mode": "mujoco_wasm_worker",
		"bench_id": "bioprint_gripper_bench",
		"reset": false,
		"policy_loaded": true,
		"sim_time_s": 0.10,
		"step_count": 50,
		"ncon": 0,
		"contact_force_n": 0.0,
		"peak_force_n": 0.0,
		"indentation_mm": 0.0,
		"qpos": [0.0, 0.0, 0.0],
		"all_finite": false,
	})])
	t.assert_false(race_sim.soft_contact.running, "M20 hardening rejected non_finite_snapshot pauses Play mode")
	t.assert_true(race_bridge.status_message.contains("Reset Bench") and not race_bridge.status_message.contains("non_finite_snapshot"), "M20 hardening rejected non_finite_snapshot shows plain-language recovery cue")
	race_bridge.free()
