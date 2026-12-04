extends RefCounted

const VALID_PROVENANCE := [
	"verified_settlement_007",
	"open_reference_estimate",
	"illustrative_biology_model",
]

const REQUIRED_INPUT_ACTIONS := [
	"move_forward",
	"move_back",
	"move_left",
	"move_right",
	"jump",
	"sprint",
	"interact",
	"toggle_camera",
	"toggle_build",
	"toggle_pause",
	"open_chat",
]

const REQUIRED_CONSUMABLE_IDS := [
	"vitamins_doses",
	"supplements_doses",
	"peptides_vials",
	"reagents_kits",
	"filament_pla_spools",
	"filament_petg_spools",
	"salt_a_bags",
	"salt_b_bags",
	"fuel_drums",
]

const REQUIRED_ROBOT_SLOTS := [
	"chassis",
	"arm",
	"gripper",
	"battery_pack",
	"sensor_head",
	"tool_mount",
]

const REQUIRED_BUILDABLE_IDS := [
	"hydro_rack_4tier",
	"battery_cabinet_20kwh",
	"solar_panel_row_5kw",
	"water_cistern_200l",
	"drone_printer_r2",
	"lab_workbench",
	"partition_wall_4m",
	"storage_shelf",
	"robot_charger_pad",
	"air_scrubber_unit",
	"grow_led_bar",
	"surface_shed_module",
]

const REQUIRED_MILESTONE_IDS := [
	"on_site_vitamin_fermentation",
	"closed_loop_peptide_synthesis",
	"automated_filament_recycling",
	"longevity_biomarker_pipeline",
]

const REQUIRED_LAB_BENCH_IDS := [
	"bioprinting_bench",
	"regen_incubator_bench",
	"artificial_womb_bench",
	"diaper_machine_m01_gantry",
	"kitchen_galley",
]

const REQUIRED_REGEN_ADAPTER_IDS := [
	"cellgemma",
	"arc-state-st",
	"arc-state-se",
	"arc-stack",
	"tahoe-x1",
	"luna",
	"c2s-scale",
	"omtx",
	"bionemo-nim",
	"fold-japanfold",
]

const REQUIRED_DIAPER_CONCEPT_IDS := [
	"M01_gantry",
	"M02_changepod",
	"M03_robonanny",
	"M09_neopod",
]

const REQUIRED_WEATHER_SEQUENCE_IDS := [
	"storm_3d_fl",
	"heatwave_3d",
]

const REQUIRED_OFFWORLD_BIOME_IDS := [
	"earth_underground_fl",
	"lunar_south_pole",
	"martian_lava_tube",
	"orbital_spin_ring",
]

const REQUIRED_ECLSS_ARCHITECTURE_IDS := [
	"oga_sabatier_baseline",
	"sabatier_plus_ppa",
	"sabatier_plus_ch4_pyrolysis_mode_a",
	"standalone_bosch_mode_b",
]


func run(t: TestHarness) -> void:
	t.assert_eq(ProjectSettings.get_setting("physics/3d/physics_engine"), "Jolt Physics", "Jolt physics must be active")
	t.assert_eq(ProjectSettings.get_setting("application/config/name"), "Living Settlement Sim", "project name pin")
	t.assert_eq(ProjectSettings.get_setting("application/run/main_scene"), "res://scenes/main.tscn", "main scene pin")
	t.assert_eq(ProjectSettings.get_setting("rendering/renderer/rendering_method"), "forward_plus", "desktop forward_plus renderer")
	t.assert_eq(ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile"), "gl_compatibility", "mobile gl_compatibility renderer")
	t.assert_eq(ProjectSettings.get_setting("rendering/renderer/rendering_method.web"), "gl_compatibility", "web gl_compatibility renderer")

	for action_name in REQUIRED_INPUT_ACTIONS:
		t.assert_true(InputMap.has_action(action_name), "InputMap must include action " + action_name)

	var cat_text := FileAccess.get_file_as_string("res://data/catalog.json")
	t.assert_true(not cat_text.is_empty(), "catalog.json must exist")
	if cat_text.is_empty():
		return
	var parsed_cat: Variant = JSON.parse_string(cat_text)
	t.assert_true(parsed_cat is Dictionary, "catalog.json must parse as Dictionary")
	if not (parsed_cat is Dictionary):
		return
	var cat: Dictionary = parsed_cat

	t.assert_eq(cat.get("schema", ""), "living-settlement-sim/catalog/1", "catalog schema pin")
	t.assert_true(cat.has("verified_anchors") and cat["verified_anchors"] is Dictionary, "verified_anchors dict present")
	var anchors: Dictionary = cat["verified_anchors"]
	t.assert_near(float(anchors.get("fl_day2_c_min_kwh", -1.0)), 135.421655, 1e-4, "FL C_min anchor")
	t.assert_near(float(anchors.get("fl_generator_kw", -1.0)), 25.0, 1e-4, "FL generator anchor")
	t.assert_near(float(anchors.get("fl_generator_fuel_l_per_kwh", -1.0)), 0.30, 1e-4, "FL generator fuel rate anchor")
	t.assert_near(float(anchors.get("fl_water_prefill_zero_shortfall_l", -1.0)), 54.0, 1e-4, "FL water pre-fill zero shortfall")
	t.assert_near(float(anchors.get("fl_water_prefill_reserve_protected_l", -1.0)), 94.0, 1e-4, "FL water pre-fill reserve protected")
	t.assert_near(float(anchors.get("fl_squall_solar_mult", -1.0)), 0.25, 1e-4, "FL squall solar multiplier")
	t.assert_near(float(anchors.get("drone_tag_enclosure_pla_g", -1.0)), 13.33, 1e-4, "Drone tag enclosure PLA g")
	t.assert_near(float(anchors.get("drone_thrust_stand_petg_g", -1.0)), 36.16, 1e-4, "Drone thrust stand PETG g")
	t.assert_near(float(anchors.get("oce_fab_hours_per_week", -1.0)), 80.652354, 1e-4, "OCE fab hours/week")
	t.assert_near(float(anchors.get("o2_co2_ceiling_pct", -1.0)), 83.095825, 1e-4, "O2 CO2 ceiling pct")
	t.assert_near(float(anchors.get("womb_mean_service_fraction", -1.0)), 0.973843, 1e-5, "Womb mean service fraction anchor")
	t.assert_near(float(anchors.get("womb_min_service_fraction", -1.0)), 0.75, 1e-4, "Womb min service fraction anchor")
	t.assert_near(float(anchors.get("womb_max_shortfall_ratio", -1.0)), 0.25, 1e-4, "Womb max shortfall ratio anchor")
	t.assert_eq(int(anchors.get("fl_storm_day1_outage_hours", -1)), 4, "FL storm day 1 outage hours")
	t.assert_eq(int(anchors.get("fl_storm_day2_outage_hours", -1)), 7, "FL storm day 2 outage hours")
	t.assert_eq(int(anchors.get("regen_virtual_cell_adapter_count", -1)), 11, "Regen virtual cell adapter count")
	t.assert_eq(int(anchors.get("bioprint_hypothesis_count", -1)), 2, "Bioprint hypothesis count")
	t.assert_near(float(anchors.get("moon_subsurface_fission_kwe", -1.0)), 43.0, 1e-4, "Moon subsurface fission kWe anchor")
	t.assert_near(float(anchors.get("moon_subsurface_24h_battery_kwh", -1.0)), 1422.586212, 1e-4, "Moon subsurface 24h battery kWh anchor")
	t.assert_eq(int(anchors.get("moon_subsurface_horizon_hours", -1)), 708, "Moon subsurface horizon hours anchor")
	t.assert_near(float(anchors.get("moon_subsurface_48h_scram_shortfall_ratio", -1.0)), 0.033898, 1e-5, "Moon 48h scram shortfall ratio anchor")
	t.assert_near(float(anchors.get("mars_subsurface_fission_kwe", -1.0)), 43.0, 1e-4, "Mars subsurface fission kWe anchor")
	t.assert_near(float(anchors.get("mars_subsurface_24h_battery_kwh", -1.0)), 1422.326976, 1e-4, "Mars subsurface 24h battery kWh anchor")
	t.assert_eq(int(anchors.get("mars_subsurface_horizon_hours", -1)), 720, "Mars subsurface horizon hours anchor")
	t.assert_near(float(anchors.get("mars_subsurface_48h_scram_shortfall_ratio", -1.0)), 0.033333, 1e-5, "Mars 48h scram shortfall ratio anchor")
	t.assert_near(float(anchors.get("deep_space_stoichiometric_co2_ceiling_pct", -1.0)), 83.095825, 1e-4, "Deep space CO2 stoich ceiling pct anchor")
	t.assert_near(float(anchors.get("deep_space_molar_rq", -1.0)), 0.83095825, 1e-6, "Deep space molar RQ anchor")
	t.assert_near(float(anchors.get("deep_space_radiator_flux_50k_w_m2", -1.0)), 340.595349, 1e-4, "Deep space 50K radiator flux anchor")
	t.assert_near(float(anchors.get("deep_space_radiator_flux_200k_w_m2", -1.0)), 263.779496, 1e-4, "Deep space 200K radiator flux anchor")
	t.assert_near(float(anchors.get("deep_space_radiator_flux_240k_w_m2", -1.0)), 180.986585, 1e-4, "Deep space 240K radiator flux anchor")
	t.assert_near(float(anchors.get("deep_space_carbon_cartridge_tare_kg_per_kg_c", -1.0)), 0.35, 1e-4, "Deep space carbon cartridge tare anchor")

	var source_ids: Array[String] = []
	for src_entry in cat.get("sources", []):
		source_ids.append(str(src_entry.get("id", "")))
	for req_src in ["rural_fl", "drone_r3", "deep_space_o2", "transient_bus", "oce_workshop", "womb_audit", "bioprint_exchange", "regen_adapters"]:
		t.assert_contains(source_ids, req_src, "source present: " + req_src)

	t.assert_true(cat["consumables"].size() >= 8, "vitamins/supplements/peptides/reagents/fuel/salts present")
	t.assert_true(cat["robot_parts"].size() >= 12, "modular robot parts present")
	t.assert_true(cat["buildables"].size() >= 12, "freeform buildable modules present")
	t.assert_true(cat["research_milestones"].size() >= 4, "research milestones present")
	t.assert_true(cat["freelance_contracts"].size() >= 4, "satellite freelance contracts present")
	t.assert_true(cat["gig_outings"].size() >= 3, "surface gig outings present")

	var consumable_ids: Array[String] = []
	for item in cat["consumables"]:
		consumable_ids.append(str(item.get("id", "")))
	for req_id in REQUIRED_CONSUMABLE_IDS:
		t.assert_contains(consumable_ids, req_id, "consumable present: " + req_id)

	var seen_slots: Array[String] = []
	var robot_part_ids: Array[String] = []
	for item in cat["robot_parts"]:
		robot_part_ids.append(str(item.get("id", "")))
		var slot_name := str(item.get("slot", ""))
		if not seen_slots.has(slot_name):
			seen_slots.append(slot_name)
		for req_field in ["mass_kg", "power_kw", "battery_wh_bonus", "speed_mult", "motor_heat_factor", "skills_unlocked"]:
			t.assert_true(item.has(req_field), "robot_part %s missing %s" % [str(item.get("id")), req_field])
	for req_slot in REQUIRED_ROBOT_SLOTS:
		t.assert_contains(seen_slots, req_slot, "robot part slot covered: " + req_slot)

	var buildable_ids: Array[String] = []
	for item in cat["buildables"]:
		buildable_ids.append(str(item.get("id", "")))
		for req_field in ["size_m", "capacity_effect"]:
			t.assert_true(item.has(req_field), "buildable %s missing %s" % [str(item.get("id")), req_field])
	for req_id in REQUIRED_BUILDABLE_IDS:
		t.assert_contains(buildable_ids, req_id, "buildable present: " + req_id)

	var milestone_ids: Array[String] = []
	for item in cat["research_milestones"]:
		milestone_ids.append(str(item.get("id", "")))
		for req_field in ["research_points_cost", "reagent_kits_cost", "monthly_burn_reduction_usd", "autonomy_bonus_pct"]:
			t.assert_true(item.has(req_field), "milestone %s missing %s" % [str(item.get("id")), req_field])
	for req_id in REQUIRED_MILESTONE_IDS:
		t.assert_contains(milestone_ids, req_id, "research milestone present: " + req_id)

	for item in cat["freelance_contracts"]:
		for req_field in ["id", "title", "reward_usd", "hours_required", "category"]:
			t.assert_true(item.has(req_field), "freelance_contract %s missing %s" % [str(item.get("id")), req_field])
		t.assert_gt(float(item["reward_usd"]), 0.0, "freelance reward > 0")
		t.assert_gt(float(item["hours_required"]), 0.0, "freelance hours > 0")

	for item in cat["gig_outings"]:
		for req_field in ["id", "title", "reward_usd", "hours_required", "stealth_risk_delta_pct"]:
			t.assert_true(item.has(req_field), "gig_outing %s missing %s" % [str(item.get("id")), req_field])
		t.assert_gt(float(item["reward_usd"]), 0.0, "gig reward > 0")
		t.assert_gt(float(item["stealth_risk_delta_pct"]), 0.0, "gig stealth delta > 0")

	for group_key in ["consumables", "robot_parts", "buildables", "research_milestones", "freelance_contracts", "gig_outings"]:
		for item in cat[group_key]:
			t.assert_true(not str(item.get("id", "")).is_empty(), "non-empty id in " + group_key)
			t.assert_true(item.get("provenance", "") in VALID_PROVENANCE, "valid provenance tag on " + str(item.get("id")))
			t.assert_true(item.has("unit_cost_usd") and float(item["unit_cost_usd"]) >= 0.0, "non-negative USD price on " + str(item.get("id")))
			t.assert_true(item.has("mass_kg") and float(item["mass_kg"]) >= 0.0, "non-negative mass_kg on " + str(item.get("id")))
			t.assert_true(item.has("power_kw"), "power_kw present on " + str(item.get("id")))
			t.assert_true(not str(item.get("material_class", "")).is_empty(), "material_class present on " + str(item.get("id")))

	# Milestone 2 additive catalog sections
	t.assert_true(cat.has("lab_benches") and cat["lab_benches"] is Array, "lab_benches array present")
	var lab_bench_ids: Array[String] = []
	if cat.get("lab_benches", null) is Array:
		for item in cat["lab_benches"]:
			var bid := str(item.get("id", ""))
			lab_bench_ids.append(bid)
			for req_field in ["id", "name", "zone", "unit_cost_usd", "mass_kg", "power_kw", "provenance", "material_class", "disclaimer"]:
				t.assert_true(item.has(req_field), "lab_bench %s missing %s" % [bid, req_field])
			t.assert_true(item.get("provenance", "") in VALID_PROVENANCE, "valid provenance on lab_bench " + bid)
			t.assert_true(float(item.get("unit_cost_usd", -1.0)) >= 0.0, "non-negative USD on lab_bench " + bid)
			t.assert_true(float(item.get("mass_kg", -1.0)) >= 0.0, "non-negative mass_kg on lab_bench " + bid)
			t.assert_true(not str(item.get("disclaimer", "")).is_empty(), "non-empty disclaimer on lab_bench " + bid)
	for req_id in REQUIRED_LAB_BENCH_IDS:
		t.assert_contains(lab_bench_ids, req_id, "lab_bench present: " + req_id)

	t.assert_true(cat.has("regen_adapters") and cat["regen_adapters"] is Array, "regen_adapters array present")
	var regen_adapter_ids: Array[String] = []
	if cat.get("regen_adapters", null) is Array:
		for item in cat["regen_adapters"]:
			var aid := str(item.get("id", ""))
			regen_adapter_ids.append(aid)
			t.assert_eq(item.get("provenance", ""), "verified_settlement_007", "regen_adapter provenance: " + aid)
			t.assert_false(bool(item.get("confirmatory_claim_allowed", true)), "regen_adapter dry-run boundary: " + aid)
			t.assert_false(bool(item.get("clinical_or_cosmetic_intervention_authorized", true)), "regen_adapter non-clinical: " + aid)
	for req_id in REQUIRED_REGEN_ADAPTER_IDS:
		t.assert_contains(regen_adapter_ids, req_id, "regen_adapter present: " + req_id)

	t.assert_true(cat.has("diaper_machine_concepts") and cat["diaper_machine_concepts"] is Array, "diaper_machine_concepts array present")
	var diaper_ids: Array[String] = []
	if cat.get("diaper_machine_concepts", null) is Array:
		for item in cat["diaper_machine_concepts"]:
			var did := str(item.get("id", ""))
			diaper_ids.append(did)
			t.assert_eq(item.get("provenance", ""), "open_reference_estimate", "diaper_concept provenance: " + did)
			t.assert_true(not str(item.get("disclaimer", "")).is_empty(), "diaper_concept disclaimer: " + did)
	for req_id in REQUIRED_DIAPER_CONCEPT_IDS:
		t.assert_contains(diaper_ids, req_id, "diaper_concept present: " + req_id)

	t.assert_true(cat.has("weather_sequences") and cat["weather_sequences"] is Array, "weather_sequences array present")
	var weather_seq_ids: Array[String] = []
	if cat.get("weather_sequences", null) is Array:
		for item in cat["weather_sequences"]:
			var sid := str(item.get("id", ""))
			weather_seq_ids.append(sid)
			t.assert_true(item.get("provenance", "") in VALID_PROVENANCE, "weather_sequence provenance: " + sid)
			t.assert_near(float(item.get("duration_h", 0.0)), 72.0, 1e-4, "weather_sequence 72h duration: " + sid)
			t.assert_true(item.has("days") and item["days"] is Array and (item["days"] as Array).size() == 3, "weather_sequence 3 days: " + sid)
			if sid == "storm_3d_fl":
				t.assert_eq(item.get("provenance", ""), "verified_settlement_007", "storm_3d_fl verified_settlement_007")
	for req_id in REQUIRED_WEATHER_SEQUENCE_IDS:
		t.assert_contains(weather_seq_ids, req_id, "weather_sequence present: " + req_id)

	# Milestone 4 additive off-world biomes & ECLSS architectures catalog sections
	t.assert_true(cat.has("offworld_biomes") and cat["offworld_biomes"] is Array, "offworld_biomes array present")
	var biome_ids: Array[String] = []
	if cat.get("offworld_biomes", null) is Array:
		for item in cat["offworld_biomes"]:
			var bid := str(item.get("id", ""))
			biome_ids.append(bid)
			t.assert_true(item.get("provenance", "") in VALID_PROVENANCE, "offworld_biome provenance: " + bid)
			t.assert_false(bool(item.get("physical_flight_ready", true)), "offworld_biome non-flight-ready: " + bid)
			t.assert_false(bool(item.get("habitability_assessed", true)), "offworld_biome habitability_assessed=false: " + bid)
			t.assert_true(not str(item.get("disclaimer", "")).is_empty(), "offworld_biome disclaimer: " + bid)
	for req_id in REQUIRED_OFFWORLD_BIOME_IDS:
		t.assert_contains(biome_ids, req_id, "offworld_biome present: " + req_id)

	t.assert_true(cat.has("eclss_architectures") and cat["eclss_architectures"] is Array, "eclss_architectures array present")
	var eclss_arch_ids: Array[String] = []
	if cat.get("eclss_architectures", null) is Array:
		for item in cat["eclss_architectures"]:
			var aid := str(item.get("id", ""))
			eclss_arch_ids.append(aid)
			t.assert_true(item.get("provenance", "") in VALID_PROVENANCE, "eclss_architecture provenance: " + aid)
			t.assert_false(bool(item.get("physical_flight_ready", true)), "eclss_architecture non-flight-ready: " + aid)
			t.assert_false(bool(item.get("habitability_assessed", true)), "eclss_architecture habitability_assessed=false: " + aid)
			t.assert_true(not str(item.get("disclaimer", "")).is_empty(), "eclss_architecture disclaimer: " + aid)
	for req_id in REQUIRED_ECLSS_ARCHITECTURE_IDS:
		t.assert_contains(eclss_arch_ids, req_id, "eclss_architecture present: " + req_id)

	var forbidden_ws := "/" + "workspace/"
	var forbidden_home := "/" + "home/" + "vscode/"
	var forbidden_users := "/" + "Users/"

	t.assert_true(not cat_text.contains(forbidden_ws) and not cat_text.contains(forbidden_home) and not cat_text.contains(forbidden_users), "zero host path leaks in catalog.json")

	var manifest_text := FileAccess.get_file_as_string("res://data/assets-manifest.json")
	t.assert_true(not manifest_text.is_empty(), "assets-manifest.json must exist")
	if manifest_text.is_empty():
		return
	var parsed_manifest: Variant = JSON.parse_string(manifest_text)
	t.assert_true(parsed_manifest is Dictionary, "assets-manifest.json must parse as Dictionary")
	if not (parsed_manifest is Dictionary):
		return
	var manifest: Dictionary = parsed_manifest
	t.assert_eq(manifest.get("schema", ""), "living-settlement-sim/assets-manifest/1", "assets-manifest schema pin")
	t.assert_true(not manifest_text.contains(forbidden_ws) and not manifest_text.contains(forbidden_home) and not manifest_text.contains(forbidden_users), "zero host path leaks in assets-manifest.json")

	var assets: Dictionary = manifest.get("assets", {})
	for req_id in buildable_ids:
		t.assert_true(assets.has(req_id), "assets-manifest covers buildable " + req_id)
	for req_id in robot_part_ids:
		t.assert_true(assets.has(req_id), "assets-manifest covers robot part " + req_id)
	for req_id in lab_bench_ids:
		t.assert_true(assets.has(req_id), "assets-manifest covers lab_bench " + req_id)
	var room_count := 0
	for asset_id in assets.keys():
		var entry: Dictionary = assets[asset_id]
		t.assert_true(entry.has("tier0_procedural") and entry["tier0_procedural"] is Dictionary, "tier0_procedural present on " + str(asset_id))
		var tier1_val: Variant = entry.get("tier1_glb", null)
		t.assert_true(
			entry.has("tier1_glb") and (tier1_val == null or (tier1_val is String and (tier1_val as String).begins_with("res://assets/tier1/") and (tier1_val as String).ends_with(".glb"))),
			"tier1_glb is null or valid res://assets/tier1/*.glb on " + str(asset_id)
		)
		var tier0: Dictionary = entry["tier0_procedural"]
		for t0_key in ["size_m", "albedo_hex", "roughness", "ao_strength", "category"]:
			t.assert_true(tier0.has(t0_key), "tier0_procedural %s missing %s" % [str(asset_id), t0_key])
		if str(tier0.get("category", "")) == "room_shell":
			room_count += 1
	t.assert_true(room_count >= 7, "assets-manifest covers subsurface & surface room shells")

	var lock_text := FileAccess.get_file_as_string("res://tools.lock.json")
	t.assert_true(not lock_text.is_empty(), "tools.lock.json must exist")
	var parsed_lock: Variant = JSON.parse_string(lock_text)
	t.assert_true(parsed_lock is Dictionary, "tools.lock.json must parse as Dictionary")
	if parsed_lock is Dictionary:
		var lock: Dictionary = parsed_lock
		t.assert_eq(lock.get("release_tag", ""), "4.7.2-stable", "tools.lock.json Godot release pin")
		var artifacts: Dictionary = lock.get("artifacts", {})
		t.assert_eq(
			artifacts.get("linux_x86_64", {}).get("sha256", ""),
			"cadd3204e728a35d3f13adb7fd0d7902636b79f6b95c40c265eb73b6c35329e4",
			"linux_x86_64 SHA-256 pin"
		)
		t.assert_eq(
			artifacts.get("export_templates", {}).get("sha256", ""),
			"f298490b8d44d934be425a5a65a51bf15f422428b229a06a6e11d9ffea248011",
			"export_templates SHA-256 pin"
		)

	var main_scene := ResourceLoader.load("res://scenes/main.tscn")
	t.assert_true(main_scene is PackedScene, "main.tscn must load as PackedScene")
	if main_scene is PackedScene:
		var instance := (main_scene as PackedScene).instantiate()
		t.assert_true(instance is Node3D, "main.tscn root must be Node3D")
		if instance != null:
			instance.free()

	var repo_root := ProjectSettings.globalize_path("res://..").simplify_path()
	for doc_rel in [
		"README.md",
		"docs/superpowers/specs/2026-12-03-living-settlement-sim-design.md",
		"docs/superpowers/plans/2026-12-03-milestone-1-vertical-slice.md",
		"docs/superpowers/plans/2026-12-03-milestone-2-voice-labs-and-activities.md",
		"docs/superpowers/plans/2026-12-03-milestone-3-pbr-assets-and-mujoco.md",
		"docs/superpowers/plans/2026-12-04-milestone-4-voice-llm-and-offworld-biomes.md",
		"docs/superpowers/plans/2026-12-04-milestone-5-visual-polish-and-ai-3d-pipeline.md",
	]:
		var doc_path := repo_root.path_join(doc_rel)
		var doc_text := FileAccess.get_file_as_string(doc_path)
		t.assert_true(not doc_text.is_empty(), "committed doc must exist: " + doc_rel)
		t.assert_true(
			not doc_text.contains(forbidden_ws) and not doc_text.contains(forbidden_home) and not doc_text.contains(forbidden_users),
			"zero host path leaks in " + doc_rel
		)
