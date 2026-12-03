class_name SettlementMain
extends Node3D

const HUD_REFRESH_INTERVAL_S := 0.125

const WEB_BRIDGE_BOOTSTRAP_JS := """
(function() {
  var existing = window.__LIVING_SETTLEMENT__;
  if (existing && existing._initialized) {
    return;
  }
  window.__LIVING_SETTLEMENT__ = {
    _initialized: true,
    _dispatch: null,
    _lastResult: null,
    ready: false,
    cameraMode: "third_person",
    cashUsd: 0,
    batterySocKwh: 0,
    cropHealthPct: 100,
    activeHazards: [],
    robotStates: {},
    buildModeActive: false,
    activePanel: "",
    qualityTier: "medium",
    simHours: 0,
    autonomyPct: 0,
    weatherRegime: "clear",
    playerPosition: [0, -7.9, 2],
    mobileHudVisible: false,
    voiceSettings: {
      stt_enabled: false,
      tts_enabled: false,
      tts_rate: 1.0,
      provider_mode: "offline_deterministic",
      local_endpoint_url: "http://127.0.0.1:11434"
    },
    lastTtsText: "",
    ttsSpokenCount: 0,
    weatherSequence: "",
    bioLabsSummary: {},
    kitchenSummary: {},
    activitiesSummary: {},
    _applyState: function(state) {
      if (!state || typeof state !== "object") return;
      for (var k in state) {
        if (Object.prototype.hasOwnProperty.call(state, k)) {
          this[k] = state[k];
        }
      }
    },
    _call: function(name, args) {
      this._lastResult = null;
      if (this._dispatch) {
        this._dispatch(name, JSON.stringify(args || []));
      }
      return this._lastResult;
    },
    getState: function() {
      return {
        ready: this.ready,
        cameraMode: this.cameraMode,
        cashUsd: this.cashUsd,
        batterySocKwh: this.batterySocKwh,
        cropHealthPct: this.cropHealthPct,
        activeHazards: this.activeHazards,
        robotStates: this.robotStates,
        buildModeActive: this.buildModeActive,
        activePanel: this.activePanel,
        qualityTier: this.qualityTier,
        simHours: this.simHours,
        autonomyPct: this.autonomyPct,
        weatherRegime: this.weatherRegime,
        playerPosition: this.playerPosition,
        mobileHudVisible: this.mobileHudVisible,
        voiceSettings: this.voiceSettings,
        lastTtsText: this.lastTtsText,
        ttsSpokenCount: this.ttsSpokenCount,
        weatherSequence: this.weatherSequence,
        bioLabsSummary: this.bioLabsSummary,
        kitchenSummary: this.kitchenSummary,
        activitiesSummary: this.activitiesSummary
      };
    },
    openPanel: function(name) { return this._call("openPanel", [name]); },
    closePanels: function() { return this._call("closePanels", []); },
    sendRobotCommand: function(robotId, text) { return this._call("sendRobotCommand", [robotId, text]); },
    setGrowTemp: function(tempC) { return this._call("setGrowTemp", [tempC]); },
    setGrowControls: function(tempC, rhPct, ppfd, ecMs, dehumOn) {
      return this._call("setGrowControls", [tempC, rhPct, ppfd, ecMs, dehumOn]);
    },
    toggleCamera: function() { return this._call("toggleCamera", []); },
    toggleBuildMode: function() { return this._call("toggleBuildMode", []); },
    placeBuildItem: function(typeId, level, x, y, z) {
      return this._call("placeBuildItem", [typeId, level, x, y, z]);
    },
    fastForward: function(hours, stopOnEvent) {
      return arguments.length >= 2
        ? this._call("fastForward", [hours, stopOnEvent])
        : this._call("fastForward", [hours]);
    },
    setWeather: function(regime) { return this._call("setWeather", [regime]); },
    setQuality: function(tier) { return this._call("setQuality", [tier]); },
    exportSaveJson: function() { return this._call("exportSaveJson", []); },
    loadSaveJson: function(rawJson) { return this._call("loadSaveJson", [rawJson]); },
    setVoiceSettings: function(sttEnabled, ttsEnabled, ttsRate) {
      return arguments.length >= 3
        ? this._call("setVoiceSettings", [sttEnabled, ttsEnabled, ttsRate])
        : this._call("setVoiceSettings", [sttEnabled, ttsEnabled]);
    },
    setKeyboardOnlyMode: function() { return this._call("setKeyboardOnlyMode", []); },
    simulateVoiceInput: function(text) { return this._call("simulateVoiceInput", [text]); },
    startWeatherSequence: function(seqId) { return this._call("startWeatherSequence", [seqId]); },
    setBioprintControls: function(pressureKpa, tempC, uvMw, hoodOn) {
      return this._call("setBioprintControls", [pressureKpa, tempC, uvMw, hoodOn]);
    },
    runDiaperCycle: function(forceN, calibrated) {
      return this._call("runDiaperCycle", [forceN, calibrated]);
    },
    cookMeals: function(count) { return this._call("cookMeals", [count]); },
    trainAnimal: function(animalId, drill) { return this._call("trainAnimal", [animalId, drill]); },
    kickBall: function(power) { return this._call("kickBall", [power]); },
    performLift: function(loadKg, reps) { return this._call("performLift", [loadKg, reps]); }
  };
})();
"""

var sim: SettlementSim = null
var quality_manager: QualityManager = null
var world_builder: WorldBuilder = null
var nav_manager: ChunkedNavManager = null
var player: PlayerController = null
var dynamic_items_root: Node3D = null
var robots_root: Node3D = null
var activity_entities: ActivityEntities3D = null
var voice_bridge: VoiceBridge = null
var consequence_vfx: ConsequenceVfx = null
var build_mode: BuildModeController = null
var hud: HudController = null

var robot_visuals: Dictionary = {}
var is_ready: bool = false

var _hud_refresh_accum: float = 0.0
var _hud_dirty: bool = false
var _js_callbacks: Array = []
var _js_bridge_registered: bool = false


func _ready() -> void:
	sim = SettlementSim.new()

	quality_manager = get_node_or_null("QualityManager") as QualityManager
	world_builder = get_node_or_null("WorldBuilder") as WorldBuilder
	nav_manager = get_node_or_null("ChunkedNavManager") as ChunkedNavManager
	player = get_node_or_null("Player") as PlayerController
	dynamic_items_root = get_node_or_null("DynamicItems") as Node3D
	robots_root = get_node_or_null("Robots") as Node3D
	activity_entities = get_node_or_null("ActivityEntities3D") as ActivityEntities3D
	voice_bridge = get_node_or_null("VoiceBridge") as VoiceBridge
	consequence_vfx = get_node_or_null("ConsequenceVfx") as ConsequenceVfx
	build_mode = get_node_or_null("BuildModeController") as BuildModeController
	hud = get_node_or_null("HudLayer") as HudController

	if activity_entities == null:
		activity_entities = ActivityEntities3D.new()
		activity_entities.name = "ActivityEntities3D"
		add_child(activity_entities)

	if voice_bridge == null:
		voice_bridge = VoiceBridge.new()
		voice_bridge.name = "VoiceBridge"
		add_child(voice_bridge)

	if build_mode == null:
		build_mode = BuildModeController.new()
		build_mode.name = "BuildModeController"
		add_child(build_mode)

	# 1. Build 2-level world and attach dynamic buildables container
	if world_builder != null:
		if dynamic_items_root != null:
			world_builder.set_dynamic_buildables_root(dynamic_items_root)
		world_builder.build_initial_campus(sim.layout)

	# 2. Apply auto-detected quality tier
	if quality_manager != null:
		var default_tier := quality_manager.detect_default_tier()
		quality_manager.apply_tier(default_tier, world_builder)

	# 3. Initialize chunked Recast NavMesh
	if nav_manager != null and world_builder != null:
		nav_manager.setup_chunks(world_builder)
		nav_manager.connect_layout(sim.layout)
		var sync_bake := not nav_manager.should_use_async_bake(false)
		nav_manager.bake_all_chunks(sync_bake)

	# 4. Initialize PlayerController
	if player != null:
		player.ensure_initialized()

	# 5. Spawn 3D articulated RobotVisual3D fleet & M2 ActivityEntities3D / VoiceBridge
	_ensure_robot_visuals()
	if activity_entities != null:
		activity_entities.setup(sim, world_builder)
	if voice_bridge != null:
		voice_bridge.setup(sim)

	# 6. Wire BuildModeController & ConsequenceVfx
	if build_mode != null:
		build_mode.setup(sim, world_builder, nav_manager, player)

	if consequence_vfx != null:
		consequence_vfx.setup(sim, world_builder)
		consequence_vfx.update_from_sim(0.016)

	# 7. Wire HudController
	if hud != null:
		hud.setup(sim, player, build_mode, quality_manager, self, voice_bridge, activity_entities)

	# 8. Connect inter-subsystem signals
	_connect_signals()

	# 9. Register Web JS test bridge on Web exports and publish initial ready state
	is_ready = true
	if OS.has_feature("web"):
		_register_web_js_bridge()
		_push_js_bridge_state()


func _connect_signals() -> void:
	if player != null:
		if not player.interact_requested.is_connected(_on_player_interact_requested):
			player.interact_requested.connect(_on_player_interact_requested)
		if not player.build_mode_toggle_requested.is_connected(_on_player_build_mode_toggle_requested):
			player.build_mode_toggle_requested.connect(_on_player_build_mode_toggle_requested)
		if not player.chat_open_requested.is_connected(_on_player_chat_open_requested):
			player.chat_open_requested.connect(_on_player_chat_open_requested)
		if not player.pause_toggle_requested.is_connected(_on_player_pause_toggle_requested):
			player.pause_toggle_requested.connect(_on_player_pause_toggle_requested)
		if not player.camera_mode_changed.is_connected(_on_player_camera_mode_changed):
			player.camera_mode_changed.connect(_on_player_camera_mode_changed)

	if build_mode != null:
		if not build_mode.build_mode_changed.is_connected(_on_build_mode_changed):
			build_mode.build_mode_changed.connect(_on_build_mode_changed)
		if not build_mode.placement_committed.is_connected(_on_placement_committed):
			build_mode.placement_committed.connect(_on_placement_committed)
		if not build_mode.selection_changed.is_connected(_on_build_selection_changed):
			build_mode.selection_changed.connect(_on_build_selection_changed)

	if quality_manager != null:
		if not quality_manager.tier_changed.is_connected(_on_quality_tier_changed):
			quality_manager.tier_changed.connect(_on_quality_tier_changed)

	if hud != null:
		if not hud.panel_changed.is_connected(_on_hud_panel_changed):
			hud.panel_changed.connect(_on_hud_panel_changed)
		if not hud.state_mutated.is_connected(_on_state_mutated):
			hud.state_mutated.connect(_on_state_mutated)

	if voice_bridge != null:
		if not voice_bridge.settings_changed.is_connected(_on_voice_settings_changed):
			voice_bridge.settings_changed.connect(_on_voice_settings_changed)
		if not voice_bridge.tts_state_changed.is_connected(_on_voice_tts_state_changed):
			voice_bridge.tts_state_changed.connect(_on_voice_tts_state_changed)


func _unhandled_input(event: InputEvent) -> void:
	if build_mode != null and build_mode.active and player != null and not player.is_ui_input_captured():
		if build_mode.handle_build_input(event):
			_hud_dirty = true
			if hud != null:
				hud.refresh_hud()
			_push_js_bridge_state()
			var vp := get_viewport()
			if vp != null:
				vp.set_input_as_handled()


func _physics_process(delta: float) -> void:
	if not is_ready or sim == null:
		return

	var safe_dt := clampf(delta, 0.0, 0.25)
	var p_pos := player.global_position if (player != null and player.is_inside_tree()) else Vector3(0.0, -8.0, 2.0)
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		if rv != null and is_instance_valid(rv):
			rv.step_visual(safe_dt, p_pos, world_builder)

	if activity_entities != null and is_instance_valid(activity_entities):
		activity_entities.step_activities(safe_dt, p_pos, robot_visuals)


func _process(delta: float) -> void:
	if not is_ready or sim == null:
		return

	var safe_dt := clampf(delta, 0.0, 0.25)
	sim.step_real_dt(safe_dt)

	if build_mode != null and build_mode.active:
		build_mode.update_ghost_from_camera()

	if consequence_vfx != null:
		consequence_vfx.update_from_sim(safe_dt)

	_hud_refresh_accum += safe_dt
	if _hud_dirty or _hud_refresh_accum >= HUD_REFRESH_INTERVAL_S:
		_hud_refresh_accum = 0.0
		_hud_dirty = false
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()


# ==============================================================================
# Fleet & World Synchronization Helpers
# ==============================================================================

func _ensure_robot_visuals() -> void:
	if sim == null or robots_root == null:
		return
	var valid_ids := sim.robots.get_robot_ids()
	# Remove visuals for robots no longer in sim (e.g. after save load)
	var stale_ids: Array[String] = []
	for existing_id in robot_visuals.keys():
		if not valid_ids.has(str(existing_id)):
			stale_ids.append(str(existing_id))
	for sid in stale_ids:
		var old_rv := robot_visuals[sid] as RobotVisual3D
		if old_rv != null and is_instance_valid(old_rv):
			if old_rv.get_parent() != null:
				old_rv.get_parent().remove_child(old_rv)
			old_rv.queue_free()
		robot_visuals.erase(sid)

	# Spawn missing robot visuals
	for rid in valid_ids:
		if not robot_visuals.has(rid) or not is_instance_valid(robot_visuals[rid]):
			var rv := RobotVisual3D.new()
			robots_root.add_child(rv)
			rv.setup(rid, sim)
			robot_visuals[rid] = rv


func get_robot_visual(robot_id: String) -> RobotVisual3D:
	if robot_visuals.has(robot_id) and is_instance_valid(robot_visuals[robot_id]):
		return robot_visuals[robot_id] as RobotVisual3D
	return null


func sync_robot_visuals() -> void:
	if sim == null:
		return
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		var r := sim.robots.get_robot(str(rid))
		if rv != null and is_instance_valid(rv) and not r.is_empty():
			if r.get("installed_parts", null) is Dictionary:
				rv.sync_installed_parts(r["installed_parts"])
	_push_js_bridge_state()


func reconcile_all_robots() -> void:
	_ensure_robot_visuals()
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		if rv != null and is_instance_valid(rv):
			rv.reconcile_to_sim()


func advance_sim_hours(hours: float) -> Dictionary:
	if sim == null:
		return {"elapsed_hours": 0.0}
	var res := sim.step_hours(hours)
	reconcile_all_robots()
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func fast_forward_hours(hours: float, stop_on_event: bool = true) -> Dictionary:
	if sim == null:
		return {"requested_hours": 0.0, "elapsed_hours": 0.0, "interrupted": false}
	var res := sim.fast_forward(hours, stop_on_event)
	reconcile_all_robots()
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func set_weather_regime(regime: String) -> void:
	if sim == null:
		return
	if WeatherEngine.VALID_REGIMES.has(regime):
		sim.weather.clear_sequence()
	sim.weather.set_regime(regime)
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func start_weather_sequence(seq_id: String) -> bool:
	if sim == null:
		return false
	var ok := sim.weather.start_sequence(seq_id, sim.clock.sim_hours)
	if ok:
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return ok


func set_quality_tier(tier: String) -> Dictionary:
	if quality_manager == null:
		return {}
	var cfg := quality_manager.apply_tier(tier, world_builder)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return cfg


func load_save_json(raw_json: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "error": "Simulation not initialized"}
	var res := sim.load_save_json(raw_json)
	if bool(res.get("ok", false)):
		if world_builder != null:
			world_builder.sync_dynamic_buildables(sim.layout)
		if nav_manager != null:
			var sync_bake := not nav_manager.should_use_async_bake(false)
			nav_manager.bake_all_chunks(sync_bake)
		reconcile_all_robots()
		if voice_bridge != null:
			voice_bridge.sync_from_sim()
		if activity_entities != null:
			activity_entities.setup(sim, world_builder)
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.sync_controls_from_sim()
		_push_js_bridge_state()
	return res


# ==============================================================================
# Signal Handlers
# ==============================================================================

func _on_player_interact_requested(interactable: Dictionary) -> void:
	if hud == null:
		return
	var inter_id := str(interactable.get("id", "")).strip_edges().to_lower()
	var inter_kind := str(interactable.get("kind", "")).strip_edges().to_lower()

	if inter_kind == "robot" or inter_id.begins_with("robot_"):
		var rid := ""
		var node: Variant = interactable.get("node", null)
		if node is Node and (node as Node).has_meta("robot_id"):
			rid = str((node as Node).get_meta("robot_id", ""))
		if rid.is_empty() and inter_id.begins_with("robot_"):
			rid = inter_id.substr("robot_".length())
		hud.select_chat_robot(rid if not rid.is_empty() else "atlas-01")
		hud.open_panel("chat")
		return

	match inter_id:
		"grow_console":
			hud.open_panel("grow")
		"workshop_terminal":
			hud.open_panel("workshop")
		"satellite_desk":
			hud.open_panel("satellite_desk")
		"gig_gate":
			hud.open_panel("gig")
		"drone_bench":
			hud.select_chat_robot("atlas-01")
			hud.open_panel("chat")
			hud.submit_chat_message("atlas-01", "report drone fabrication progress")
		"bioprint_bench":
			hud.open_bio_labs_tab("bioprinting")
		"regen_bench":
			hud.open_bio_labs_tab("regen")
		"womb_bench":
			hud.open_bio_labs_tab("womb")
		"diaper_bench":
			hud.open_bio_labs_tab("diaper")
		"bio_terminal":
			hud.open_panel("bio_labs")
		"kitchen_counter":
			hud.open_panel("kitchen")
		"animal_pen":
			hud.open_activities_tab("animals")
		"sports_court":
			hud.open_activities_tab("sports")
		"gym_rack":
			hud.open_activities_tab("gym")
		"utility_panel":
			if sim != null and sim.power_water.breaker_tripped:
				sim.power_water.reset_breaker(sim.hazards)
				hud.show_toast("Utility Core: Main microgrid breaker reset.", false)
				_on_state_mutated()
			else:
				hud.show_toast("Utility Core: Batt %.0f/%.0f kWh | Cistern %.0f L | Temp %.1f C." % [
					sim.power_water.battery_soc_kwh,
					sim.power_water.battery_capacity_kwh,
					sim.power_water.water_cistern_l,
					sim.power_water.subsurface_temp_c,
				], false)
		_:
			if inter_kind == "ladder":
				hud.show_toast("Walk into the ladder rungs and hold W / S to climb.", false)
			else:
				hud.show_toast("Inspected %s." % str(interactable.get("label", inter_id)), false)


func _on_player_build_mode_toggle_requested() -> void:
	if hud != null and not hud.get_active_panel().is_empty():
		return
	if build_mode != null:
		build_mode.toggle_active()


func _on_player_chat_open_requested() -> void:
	if hud == null:
		return
	if hud.get_active_panel().is_empty():
		hud.open_panel("chat")


func _on_player_pause_toggle_requested() -> void:
	if sim == null:
		return
	sim.clock.toggle_pause()
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_player_camera_mode_changed(_mode: String) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_build_mode_changed(_active: bool) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_placement_committed(_result: Dictionary) -> void:
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_build_selection_changed(_type_id: String, _instance_id: String) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()


func _on_quality_tier_changed(_tier: String) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hud_panel_changed(_panel_name: String) -> void:
	_push_js_bridge_state()


func _on_state_mutated() -> void:
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	_push_js_bridge_state()


func _on_voice_settings_changed(_settings: Dictionary) -> void:
	_push_js_bridge_state()


func _on_voice_tts_state_changed(_speaking: bool, _text: String) -> void:
	_push_js_bridge_state()


# ==============================================================================
# Pre-Flight Ruling T9 <-> T10: Deterministic Web JS Test Bridge
# ==============================================================================

func get_bridge_state() -> Dictionary:
	var active_hazards_out: Array = []
	if sim != null:
		for h in sim.hazards.list_active():
			active_hazards_out.append({
				"id": str(h.get("id", "")),
				"severity": str(h.get("severity", "amber")),
				"zone": str(h.get("zone", "")),
				"message": str(h.get("message", "")),
			})

	var robot_states_out: Dictionary = {}
	if sim != null:
		for rid in sim.robots.get_robot_ids():
			var r := sim.robots.get_robot(rid)
			var parts: Dictionary = {}
			if r.get("installed_parts", null) is Dictionary:
				parts = (r["installed_parts"] as Dictionary).duplicate(true)
			robot_states_out[rid] = {
				"zone": str(r.get("zone", "")),
				"current_task": str(r.get("current_task", "idle")),
				"state": str(r.get("state", "idle")),
				"battery_wh": float(r.get("battery_wh", 0.0)),
				"path_blocked": bool(r.get("path_blocked", false)),
				"installed_parts": parts,
			}

	var p_pos := Vector3(0.0, -7.9, 2.0)
	if player != null:
		p_pos = player.global_position if player.is_inside_tree() else player.position

	var voice_settings_out: Dictionary = {}
	if voice_bridge != null:
		voice_settings_out = voice_bridge.get_settings()
	elif sim != null and sim.voice_settings is Dictionary:
		voice_settings_out = sim.voice_settings.duplicate(true)

	var bio_labs_summary_out: Dictionary = {}
	var kitchen_summary_out: Dictionary = {}
	var activities_summary_out: Dictionary = {}
	if sim != null:
		bio_labs_summary_out = {
			"bioprinting": sim.bio_labs.bioprinting.duplicate(true),
			"regen": sim.bio_labs.regen.duplicate(true),
			"womb": sim.bio_labs.womb.duplicate(true),
			"diaper": sim.bio_labs.diaper.duplicate(true),
			"summary": sim.bio_labs.get_status_summary(),
		}
		kitchen_summary_out = {
			"raw_food_kg": sim.kitchen.raw_food_kg,
			"hydro_harvest_kg": sim.hydro.harvested_food_kg,
			"prepared_meals": sim.kitchen.prepared_meals,
			"spoiled_food_kg": sim.kitchen.spoiled_food_kg,
			"fridge_temp_c": sim.kitchen.fridge_temp_c,
			"fridge_enabled": sim.kitchen.fridge_enabled,
			"crew_nutrition_pct": sim.kitchen.crew_nutrition_pct,
			"crew_hydration_pct": sim.kitchen.crew_hydration_pct,
			"crew_stamina_pct": sim.kitchen.crew_stamina_pct,
			"meals_cooked_total": sim.kitchen.meals_cooked_total,
			"meals_consumed_total": sim.kitchen.meals_consumed_total,
			"summary": sim.kitchen.get_status_summary(),
		}
		activities_summary_out = {
			"animals": sim.recreation.animals.duplicate(true),
			"pen_sheltered": sim.recreation.is_pen_sheltered(),
			"sports": sim.recreation.sports.duplicate(true),
			"gym": sim.recreation.gym.duplicate(true),
			"barbell_plate_pairs": activity_entities.barbell_plate_pairs if activity_entities != null else 0,
			"summary": sim.recreation.get_status_summary(),
		}

	return {
		"ready": is_ready,
		"cameraMode": player.camera_mode if player != null else "third_person",
		"cashUsd": sim.economy.cash_usd if sim != null else 0.0,
		"batterySocKwh": sim.power_water.battery_soc_kwh if sim != null else 0.0,
		"cropHealthPct": sim.hydro.crop_health_pct if sim != null else 100.0,
		"activeHazards": active_hazards_out,
		"robotStates": robot_states_out,
		"buildModeActive": build_mode.active if build_mode != null else false,
		"activePanel": hud.get_active_panel() if hud != null else "",
		"qualityTier": quality_manager.current_tier if quality_manager != null else "medium",
		"simHours": sim.clock.sim_hours if sim != null else 0.0,
		"autonomyPct": sim.get_closed_loop_autonomy_pct() if sim != null else 0.0,
		"weatherRegime": sim.weather.regime if sim != null else "clear",
		"playerPosition": [p_pos.x, p_pos.y, p_pos.z],
		"mobileHudVisible": hud.is_mobile_controls_visible() if hud != null else false,
		"voiceSettings": voice_settings_out,
		"lastTtsText": voice_bridge.last_tts_spoken_text if voice_bridge != null else "",
		"ttsSpokenCount": voice_bridge.tts_spoken_count if voice_bridge != null else 0,
		"weatherSequence": sim.weather.active_sequence_id if sim != null else "",
		"bioLabsSummary": bio_labs_summary_out,
		"kitchenSummary": kitchen_summary_out,
		"activitiesSummary": activities_summary_out,
	}


func _arg_str(args: Array, idx: int, fallback: String) -> String:
	if idx < args.size() and args[idx] != null:
		return str(args[idx])
	return fallback


func _arg_float(args: Array, idx: int, fallback: float) -> float:
	if idx < args.size() and args[idx] != null:
		var v: Variant = args[idx]
		var tv := typeof(v)
		if tv == TYPE_INT or tv == TYPE_FLOAT:
			var f := float(v)
			if not is_nan(f) and not is_inf(f):
				return f
		elif tv == TYPE_STRING and str(v).is_valid_float():
			return float(str(v))
	return fallback


func _arg_int(args: Array, idx: int, fallback: int) -> int:
	if idx < args.size() and args[idx] != null:
		var v: Variant = args[idx]
		var tv := typeof(v)
		if tv == TYPE_INT:
			return int(v)
		elif tv == TYPE_FLOAT:
			var f := float(v)
			if not is_nan(f) and not is_inf(f):
				return int(round(f))
		elif tv == TYPE_STRING and str(v).is_valid_float():
			return int(round(float(str(v))))
	return fallback


func _arg_bool(args: Array, idx: int, fallback: bool) -> bool:
	if idx < args.size() and args[idx] != null:
		return bool(args[idx])
	return fallback


func invoke_bridge_method(method_name: String, args: Array = []) -> Variant:
	var result: Variant = null

	match method_name:
		"openPanel":
			var pname := _arg_str(args, 0, "")
			result = hud.open_panel(pname) if hud != null else false

		"closePanels":
			if hud != null:
				hud.close_all_panels()
			result = true

		"sendRobotCommand":
			var rid := _arg_str(args, 0, "atlas-01")
			var cmd := _arg_str(args, 1, "status")
			if hud != null:
				result = hud.submit_chat_message(rid, cmd)
			elif sim != null:
				result = sim.send_robot_message(rid, cmd)
			else:
				result = {"ok": false}

		"setGrowTemp":
			var temp_c := _arg_float(args, 0, 22.0)
			if sim != null:
				if hud != null:
					hud.apply_grow_controls(
						temp_c,
						sim.hydro.target_rh_pct,
						sim.hydro.ppfd_umol,
						sim.hydro.salt_ec_ms,
						sim.hydro.dehumidifier_on
					)
				else:
					sim.hydro.set_controls(
						temp_c,
						sim.hydro.target_rh_pct,
						sim.hydro.ppfd_umol,
						sim.hydro.salt_ec_ms,
						sim.hydro.dehumidifier_on
					)
				if consequence_vfx != null:
					consequence_vfx.update_from_sim(0.016)
				result = sim.hydro.target_temp_c
			else:
				result = temp_c

		"setGrowControls":
			if sim != null:
				var temp_c := _arg_float(args, 0, sim.hydro.target_temp_c)
				var rh_pct := _arg_float(args, 1, sim.hydro.target_rh_pct)
				var ppfd := _arg_float(args, 2, sim.hydro.ppfd_umol)
				var ec_ms := _arg_float(args, 3, sim.hydro.salt_ec_ms)
				var dehum := _arg_bool(args, 4, sim.hydro.dehumidifier_on)
				if hud != null:
					hud.apply_grow_controls(temp_c, rh_pct, ppfd, ec_ms, dehum)
				else:
					sim.hydro.set_controls(temp_c, rh_pct, ppfd, ec_ms, dehum)
				if consequence_vfx != null:
					consequence_vfx.update_from_sim(0.016)
				result = {
					"ok": true,
					"target_temp_c": sim.hydro.target_temp_c,
					"target_rh_pct": sim.hydro.target_rh_pct,
					"ppfd_umol": sim.hydro.ppfd_umol,
					"salt_ec_ms": sim.hydro.salt_ec_ms,
					"dehumidifier_on": sim.hydro.dehumidifier_on,
				}
			else:
				result = {"ok": false}

		"toggleCamera":
			result = player.toggle_camera_mode() if player != null else "third_person"
			if hud != null:
				hud.refresh_hud()

		"toggleBuildMode":
			if hud != null and not hud.get_active_panel().is_empty():
				hud.close_all_panels()
			result = build_mode.toggle_active() if build_mode != null else false
			if hud != null:
				hud.refresh_hud()

		"placeBuildItem":
			var type_id := _arg_str(args, 0, "storage_shelf")
			var lvl := _arg_str(args, 1, "underground")
			var px := _arg_float(args, 2, 0.0)
			var py := _arg_float(args, 3, -8.0 if lvl == "underground" else 0.0)
			var pz := _arg_float(args, 4, 0.0)
			if build_mode != null:
				var sel_ok := build_mode.select_buildable(type_id)
				if not sel_ok:
					result = {"ok": false, "reason": "unknown_type"}
				else:
					build_mode.set_ghost_pose(Vector3(px, py, pz), lvl)
					var sync_nav := DisplayServer.get_name() == "headless"
					result = build_mode.confirm_place(sync_nav)
					if hud != null:
						hud.refresh_hud()
			else:
				result = {"ok": false, "reason": "no_build_mode"}

		"fastForward":
			var hours := _arg_float(args, 0, 6.0)
			var stop_ev := _arg_bool(args, 1, true)
			result = fast_forward_hours(hours, stop_ev)

		"setWeather":
			var reg := _arg_str(args, 0, "clear")
			set_weather_regime(reg)
			result = sim.weather.regime if sim != null else reg

		"setQuality":
			var tier := _arg_str(args, 0, "medium")
			set_quality_tier(tier)
			result = quality_manager.current_tier if quality_manager != null else tier

		"exportSaveJson":
			result = hud.export_save_json() if hud != null else (sim.serialize_save_json() if sim != null else "")

		"loadSaveJson":
			var raw := _arg_str(args, 0, "")
			if hud != null:
				result = hud.import_save_json(raw)
			else:
				result = load_save_json(raw)

		"setVoiceSettings":
			if voice_bridge != null:
				if args.size() > 0 and args[0] != null:
					voice_bridge.set_stt_enabled(bool(args[0]))
				if args.size() > 1 and args[1] != null:
					voice_bridge.set_tts_enabled(bool(args[1]))
				if args.size() > 2 and args[2] != null:
					voice_bridge.set_tts_rate(_arg_float(args, 2, voice_bridge.tts_rate))
				if hud != null:
					hud.sync_voice_controls_from_bridge()
				result = voice_bridge.get_status_snapshot()
			else:
				result = {"ok": false, "reason": "voice_bridge_unavailable"}

		"setKeyboardOnlyMode":
			if voice_bridge != null:
				result = voice_bridge.set_keyboard_only_mode()
				if hud != null:
					hud.sync_voice_controls_from_bridge()
			else:
				result = {"ok": false, "reason": "voice_bridge_unavailable"}

		"simulateVoiceInput":
			var spoken_txt := _arg_str(args, 0, "")
			if voice_bridge != null:
				var accepted := voice_bridge.simulate_stt_transcript(spoken_txt, true)
				result = {
					"ok": accepted,
					"stt_enabled": voice_bridge.stt_enabled,
					"transcript": spoken_txt,
					"last_tts_text": voice_bridge.last_tts_spoken_text,
					"tts_spoken_count": voice_bridge.tts_spoken_count,
				}
			else:
				result = {"ok": false, "reason": "voice_bridge_unavailable"}

		"startWeatherSequence":
			var seq_id := _arg_str(args, 0, "storm_3d_fl")
			var seq_ok := start_weather_sequence(seq_id)
			result = {
				"ok": seq_ok,
				"active_sequence_id": sim.weather.active_sequence_id if sim != null else "",
				"regime": sim.weather.regime if sim != null else "clear",
			}

		"setBioprintControls":
			if sim != null:
				var bp_press := _arg_float(args, 0, float(sim.bio_labs.bioprinting["nozzle_pressure_kpa"]))
				var bp_temp := _arg_float(args, 1, float(sim.bio_labs.bioprinting["printhead_temp_c"]))
				var bp_uv := _arg_float(args, 2, float(sim.bio_labs.bioprinting["uv_crosslink_mw_cm2"]))
				var bp_hood := _arg_bool(args, 3, bool(sim.bio_labs.bioprinting["sterile_hood_on"]))
				if hud != null:
					hud.apply_bioprint_controls(bp_press, bp_temp, bp_uv, bp_hood)
				else:
					sim.bio_labs.set_bioprint_controls(bp_press, bp_temp, bp_uv, bp_hood)
				if consequence_vfx != null:
					consequence_vfx.update_from_sim(0.016)
				var bp_out: Dictionary = sim.bio_labs.bioprinting.duplicate(true)
				bp_out["ok"] = true
				result = bp_out
			else:
				result = {"ok": false}

		"runDiaperCycle":
			if sim != null:
				var dp_concept := str(sim.bio_labs.diaper["selected_concept"])
				var dp_force := _arg_float(args, 0, float(sim.bio_labs.diaper["actuator_force_n"]))
				var dp_dryer := float(sim.bio_labs.diaper["dryer_temp_c"])
				var dp_cal := _arg_bool(args, 1, bool(sim.bio_labs.diaper["sensors_calibrated"]))
				if hud != null:
					hud.apply_diaper_controls(dp_concept, dp_force, dp_dryer, dp_cal)
					result = hud.run_diaper_test_cycle()
				else:
					sim.bio_labs.set_diaper_controls(dp_concept, dp_force, dp_dryer, dp_cal)
					result = sim.run_diaper_test_cycle()
				if consequence_vfx != null:
					consequence_vfx.update_from_sim(0.016)
			else:
				result = {"ok": false}

		"cookMeals":
			var meal_cnt := _arg_int(args, 0, 2)
			if hud != null:
				result = hud.cook_meals(meal_cnt)
			elif sim != null:
				result = sim.cook_meals(meal_cnt)
			else:
				result = {"ok": false}

		"trainAnimal":
			var aid := _arg_str(args, 0, "rover-01")
			var drill := _arg_str(args, 1, "sit")
			if hud != null:
				result = hud.train_animal(aid, drill)
			elif sim != null:
				result = sim.recreation.train_animal(aid, drill)
			else:
				result = {"ok": false}

		"kickBall":
			var power := _arg_float(args, 0, 10.0)
			if hud != null:
				result = hud.kick_sports_ball(power)
			elif activity_entities != null:
				result = activity_entities.kick_ball(Vector3(0.0, 0.28, -1.0), power, false)
			elif sim != null:
				result = sim.recreation.record_kick(power, false)
			else:
				result = {"ok": false}

		"performLift":
			if sim != null:
				var load_kg := _arg_float(args, 0, float(sim.recreation.gym["barbell_load_kg"]))
				var reps := _arg_int(args, 1, 5)
				if hud != null:
					result = hud.perform_gym_lift_set(load_kg, reps)
				else:
					sim.recreation.set_barbell_load_kg(load_kg)
					result = sim.perform_lift_set(reps)
					if activity_entities != null:
						activity_entities.step_activities(0.0, Vector3(0.0, -999.0, 0.0))
						if bool((result as Dictionary).get("ok", false)):
							activity_entities.trigger_lift_animation()
				if consequence_vfx != null:
					consequence_vfx.update_from_sim(0.016)
			else:
				result = {"ok": false}

		_:
			result = {"ok": false, "error": "Unknown bridge method: %s" % method_name}

	# Synchronously push updated state so Playwright page.evaluate() sees changes immediately
	_push_js_bridge_state()
	return result


func _register_web_js_bridge() -> void:
	if _js_bridge_registered or not OS.has_feature("web"):
		return
	JavaScriptBridge.eval(WEB_BRIDGE_BOOTSTRAP_JS, true)
	var dispatch_cb := JavaScriptBridge.create_callback(_on_js_bridge_dispatch)
	# Retain callback reference on self so Godot GC never frees it!
	_js_callbacks.append(dispatch_cb)

	var win := JavaScriptBridge.get_interface("window")
	if win != null and win.__LIVING_SETTLEMENT__ != null:
		win.__LIVING_SETTLEMENT__._dispatch = dispatch_cb
		_js_bridge_registered = true


func _on_js_bridge_dispatch(js_args: Array) -> void:
	var method_name := str(js_args[0]) if js_args.size() > 0 else ""
	var raw_args_json := str(js_args[1]) if js_args.size() > 1 else "[]"
	var parsed_args: Array = []
	var parsed: Variant = JSON.parse_string(raw_args_json)
	if parsed is Array:
		parsed_args = parsed

	var result: Variant = invoke_bridge_method(method_name, parsed_args)
	var safe_result: Variant = _to_json_safe(result)
	var result_json := JSON.stringify(safe_result)

	var win := JavaScriptBridge.get_interface("window")
	var js_json := JavaScriptBridge.get_interface("JSON")
	if win != null and win.__LIVING_SETTLEMENT__ != null and js_json != null:
		win.__LIVING_SETTLEMENT__._lastResult = js_json.parse(result_json)


func _push_js_bridge_state() -> void:
	if not OS.has_feature("web"):
		return
	if not _js_bridge_registered:
		_register_web_js_bridge()
	var win := JavaScriptBridge.get_interface("window")
	var js_json := JavaScriptBridge.get_interface("JSON")
	if win == null or win.__LIVING_SETTLEMENT__ == null or js_json == null:
		return
	var state_json := JSON.stringify(_to_json_safe(get_bridge_state()))
	win.__LIVING_SETTLEMENT__._applyState(js_json.parse(state_json))


func _to_json_safe(v: Variant) -> Variant:
	if v is Vector3:
		var vec := v as Vector3
		return [vec.x, vec.y, vec.z]
	if v is Vector2:
		var vec2 := v as Vector2
		return [vec2.x, vec2.y]
	if v is Color:
		var col := v as Color
		return col.to_html(true)
	if v is Dictionary:
		var out_d: Dictionary = {}
		for k in (v as Dictionary).keys():
			out_d[str(k)] = _to_json_safe((v as Dictionary)[k])
		return out_d
	if v is Array:
		var out_a: Array = []
		for item in (v as Array):
			out_a.append(_to_json_safe(item))
		return out_a
	return v
