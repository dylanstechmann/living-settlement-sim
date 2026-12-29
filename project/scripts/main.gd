class_name SettlementMain
extends Node3D

const HUD_REFRESH_INTERVAL_S := 0.125
const SOFT_CONTACT_PLAY_INTERVAL_S := 0.10
const SOFT_CONTACT_PLAY_SUBSTEPS := 25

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
    robotCoverings: {},
    robotCoveringOpacities: {},
    robotTasks: {},
    robotAutoAssign: {},
    robotPigments: {},
    experimentRunCount: 0,
    coveringInventory: {},
    fleetSummary: {},
    anthroViewMode: "all",
    anthroLoaded: false,
    anthroMode: "kinematic_preview",
    anthroWrapPoints: 0,
    anthroPolicy: "manual",
    anthroRealtimeRatio: 0,
    anthroPeakForceN: 0,
    anthroAllFinite: true,
    motorLabOpen: false,
    motorLabPolicies: [],
    anthroState: {},
    hubState: "offline_static",
    hubRepoCount: 0,
    hubLiveAnchors: 0,
    workbenchOpen: false,
    workbenchRepoId: "",
    buildModeActive: false,
    activePanel: "",
    activePanelTab: -1,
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
      llm_model: "local-instruct",
      local_endpoint_url: "http://127.0.0.1:11434"
    },
    lastTtsText: "",
    ttsSpokenCount: 0,
    weatherSequence: "",
    bioLabsSummary: {},
    kitchenSummary: {},
    activitiesSummary: {},
    visualAssetTier: "tier1",
    tier1LoadedCount: 0,
    pbrTextureSetsApplied: 0,
    biomeId: "earth_underground_fl",
    biomeState: {
      id: "earth_underground_fl",
      title: "Earth Underground Bell Labs (FL)",
      shortLabel: "Earth FL (1.0g)",
      gravityMS2: 9.81,
      gravityScale: 1.0,
      exteriorPressureKpa: 101.3,
      pressurizedHabitat: false,
      sinkTempK: 295.0,
      radiatorFluxWPerM2: 0.0,
      fissionNominalKwe: 0.0,
      batteryBufferKwh: 140.0,
      solarMultiplier: 1.0,
      offworldRigVisible: false
    },
    eclssState: {
      biomeId: "earth_underground_fl",
      pressurizedHabitat: false,
      architectureId: "oga_sabatier_baseline",
      targetO2RecoveryPct: 50.0,
      effectiveO2RecoveryPct: 50.0,
      alphaCh4H2Recovery: 0.0,
      o2TankKg: 200.0,
      o2EnduranceDays: 999.0,
      solidCarbonKg: 0.0,
      carbonCartridgeMassKg: 0.0,
      cabinPressureKpa: 101.3,
      cabinO2Pct: 20.9,
      cabinCo2Ppm: 460.0,
      co2ScrubberPowerKw: 1.6,
      ventValveOpen: false,
      fissionEnabled: false,
      fissionTargetKwe: 0.0,
      fissionOutputKwe: 0.0,
      scramTestActive: false,
      radiatorAreaM2: 95.0,
      radiatorRequiredM2: 0.0,
      radiatorMarginPct: 100.0
    },
    dialogueProviderState: {
      providerMode: "offline_deterministic",
      llmModel: "local-instruct",
      localEndpointUrl: "http://127.0.0.1:11434",
      workerStarted: false,
      webgpuSupported: false,
      browserAiSupported: false,
      activeBackendLabel: "Offline Deterministic",
      lastProviderUsed: "offline_deterministic",
      requestInFlight: false,
      totalRequests: 0,
      fallbackCount: 0,
      lastDialogueResult: null,
      sttEnabled: false,
      ttsEnabled: false
    },
    softContactState: {
      workerStarted: false,
      backend: "analytical_soft_contact",
      backendMode: "analytical_soft_contact",
      controlMode: "manual_baseline",
      policyLoaded: false,
      policyId: "",
      policyError: "",
      policyProvenance: {},
      benchId: "bioprint_gripper_bench",
      activeBenchId: "bioprint_gripper_bench",
      ncon: 0,
      activeContacts: 0,
      contactForceN: 0,
      peakForceN: 0,
      indentationMm: 0,
      compressionMm: 0,
      contactPressureKpa: 0,
      slipDetected: false,
      faultActive: false,
      faultReason: "",
      hazardTriggered: false,
      hazardLabel: "Hydrogel Vascular Rupture",
      hazardThresholdN: 12.0,
      targetForceN: 6.0,
      actuatorSpeed: 0.5,
      padCompliance: 1.0,
      simTimeS: 0,
      stepCount: 0,
      passedTrials: 0,
      faultedTrials: 0,
      running: false,
      qpos: [0, 0, 0],
      mujocoVersion: "4.1.0"
    },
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
        robotCoverings: this.robotCoverings,
        robotCoveringOpacities: this.robotCoveringOpacities,
        robotTasks: this.robotTasks,
        robotAutoAssign: this.robotAutoAssign,
        robotPigments: this.robotPigments,
        experimentRunCount: this.experimentRunCount,
        coveringInventory: this.coveringInventory,
        fleetSummary: this.fleetSummary,
        anthroViewMode: this.anthroViewMode,
        anthroLoaded: this.anthroLoaded,
        anthroMode: this.anthroMode,
        anthroWrapPoints: this.anthroWrapPoints,
        anthroPolicy: this.anthroPolicy,
        anthroRealtimeRatio: this.anthroRealtimeRatio,
        anthroPeakForceN: this.anthroPeakForceN,
        anthroAllFinite: this.anthroAllFinite,
        motorLabOpen: this.motorLabOpen,
        motorLabPolicies: this.motorLabPolicies,
        anthroState: this.anthroState,
        hubState: this.hubState,
        hubRepoCount: this.hubRepoCount,
        hubLiveAnchors: this.hubLiveAnchors,
        workbenchOpen: this.workbenchOpen,
        workbenchRepoId: this.workbenchRepoId,
        buildModeActive: this.buildModeActive,
        activePanel: this.activePanel,
        activePanelTab: this.activePanelTab,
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
        activitiesSummary: this.activitiesSummary,
        visualAssetTier: this.visualAssetTier,
        tier1LoadedCount: this.tier1LoadedCount,
        pbrTextureSetsApplied: this.pbrTextureSetsApplied,
        softContactState: this.softContactState,
        biomeId: this.biomeId,
        biomeState: this.biomeState,
        eclssState: this.eclssState,
        dialogueProviderState: this.dialogueProviderState
      };
    },
    openPanel: function(name, tab) {
      return arguments.length >= 2
        ? this._call("openPanel", [name, tab])
        : this._call("openPanel", [name]);
    },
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
    performLift: function(loadKg, reps) { return this._call("performLift", [loadKg, reps]); },
    setVisualAssetTier: function(tier) { return this._call("setVisualAssetTier", [tier]); },
    setRobotCovering: function(robotId, covering) { return this._call("setRobotCovering", [robotId, covering]); },
    equipRobotCovering: function(robotId, coveringId) { return this._call("equipRobotCovering", [robotId, coveringId]); },
    setCoveringOpacity: function(robotId, opacity) { return this._call("setCoveringOpacity", [robotId, opacity]); },
    fabricateCovering: function(coveringId) { return this._call("fabricateCovering", [coveringId]); },
    fabricateHumanoid: function(name, archetype, roleFocus) {
      return this._call("fabricateHumanoid", [name, archetype, roleFocus]);
    },
    decommissionHumanoid: function(robotId) { return this._call("decommissionHumanoid", [robotId]); },
    getFleetSummary: function() { return this._call("getFleetSummary", []); },
    startAnthroSkinPrint: function() { return this._call("startAnthroSkinPrint", []); },
    setRobotTask: function(robotId, taskId, disableAuto) {
      return arguments.length >= 3
        ? this._call("setRobotTask", [robotId, taskId, disableAuto])
        : this._call("setRobotTask", [robotId, taskId]);
    },
    setRobotAutoAssign: function(robotId, enabled) {
      return this._call("setRobotAutoAssign", [robotId, enabled]);
    },
    setRobotPigments: function(robotId, irisPigment, hairPigment) {
      return this._call("setRobotPigments", [robotId, irisPigment, hairPigment]);
    },
    runHumanoidExperiment: function(robotId, experimentId) {
      return this._call("runHumanoidExperiment", [robotId, experimentId]);
    },
    getExperimentRuns: function(robotId) {
      return arguments.length >= 1
        ? this._call("getExperimentRuns", [robotId])
        : this._call("getExperimentRuns", []);
    },
    exportExperimentRunsJson: function(robotId) {
      return arguments.length >= 1
        ? this._call("exportExperimentRunsJson", [robotId])
        : this._call("exportExperimentRunsJson", []);
    },
    exportExperimentRunsCsv: function(robotId) {
      return arguments.length >= 1
        ? this._call("exportExperimentRunsCsv", [robotId])
        : this._call("exportExperimentRunsCsv", []);
    },
    setAnthroViewMode: function(mode) { return this._call("setAnthroViewMode", [mode]); },
    openMotorLab: function(robotId) {
      return arguments.length >= 1
        ? this._call("openMotorLab", [robotId])
        : this._call("openMotorLab", []);
    },
    closeMotorLab: function() { return this._call("closeMotorLab", []); },
    runMotorLabTwitch: function(group, excitation, durationSec) {
      return this._call("runMotorLabTwitch", [group, excitation, durationSec]);
    },
    resetMotorLabStand: function() { return this._call("resetMotorLabStand", []); },
    setAnthroPolicy: function(policyId) { return this._call("setAnthroPolicy", [policyId]); },
    loadUploadedPolicyJson: function(policyId, jsonText) {
      var raw = typeof jsonText === "string" ? jsonText : "";
      var maxBytes = 16 * 1024 * 1024;
      if (raw.length > maxBytes) {
        return {
          ok: false,
          policy_id: String(policyId == null ? "" : policyId),
          reason: "policy_too_large",
          error: "Policy JSON exceeds 16 MiB limit"
        };
      }
      if (typeof TextEncoder === "function" && new TextEncoder().encode(raw).byteLength > maxBytes) {
        return {
          ok: false,
          policy_id: String(policyId == null ? "" : policyId),
          reason: "policy_too_large",
          error: "Policy JSON exceeds 16 MiB limit"
        };
      }
      return this._call("loadUploadedPolicyJson", [policyId, raw]);
    },
    getMotorLabPolicies: function() { return this._call("getMotorLabPolicies", []); },
    setAnthroMuscleGroup: function(groupName) { return this._call("setAnthroMuscleGroup", [groupName]); },
    setAnthroExcitation: function(val) { return this._call("setAnthroExcitation", [val]); },
    getAnthroState: function() { return this._call("getAnthroState", []); },
    loadAnthroPhysics: function() { return this._call("loadAnthroPhysics", []); },
    focusAnthroCamera: function(robotId, preset) {
      return arguments.length >= 2
        ? this._call("focusAnthroCamera", [robotId, preset])
        : this._call("focusAnthroCamera", [robotId]);
    },
    getShowcaseClips: function() { return this._call("getShowcaseClips", []); },
    playShowcaseClip: function(clipId, loop) {
      if (arguments.length >= 2) return this._call("playShowcaseClip", [clipId, loop]);
      if (arguments.length >= 1) return this._call("playShowcaseClip", [clipId]);
      return this._call("playShowcaseClip", []);
    },
    seekShowcaseClip: function(timeSec) { return this._call("seekShowcaseClip", [timeSec]); },
    stopShowcaseClip: function(restoreStand) {
      return arguments.length >= 1
        ? this._call("stopShowcaseClip", [restoreStand])
        : this._call("stopShowcaseClip", []);
    },
    selectSoftContactBench: function(benchId) { return this._call("selectSoftContactBench", [benchId]); },
    setSoftContactControlMode: function(mode) { return this._call("setSoftContactControlMode", [mode]); },
    setSoftContactCommand: function(targetForceN, speed, compliance, positionMm) {
      return this._call("setSoftContactCommand", [targetForceN, speed, compliance, positionMm]);
    },
    stepSoftContact: function(steps) {
      return arguments.length >= 1
        ? this._call("stepSoftContact", [steps])
        : this._call("stepSoftContact", []);
    },
    resetSoftContactBench: function() { return this._call("resetSoftContactBench", []); },
    setBiomeScenario: function(biomeId) { return this._call("setBiomeScenario", [biomeId]); },
    setEclssArchitecture: function(archId) { return this._call("setEclssArchitecture", [archId]); },
    setEclssControls: function(controlsObj) { return this._call("setEclssControls", [controlsObj]); },
    setDialogueProvider: function(mode, endpointUrl) {
      return arguments.length >= 2
        ? this._call("setDialogueProvider", [mode, endpointUrl])
        : this._call("setDialogueProvider", [mode]);
    },
    setLlmModel: function(modelName) { return this._call("setLlmModel", [modelName]); },
    sendRobotDialogueAsync: function(robotId, text) { return this._call("sendRobotDialogueAsync", [robotId, text]); },
    sendRobotChat: function(robotId, text) { return this._call("sendRobotChat", [robotId, text]); },
    openLabWorkbench: function(repoId) {
      return arguments.length >= 1
        ? this._call("openLabWorkbench", [repoId])
        : this._call("openLabWorkbench", []);
    },
    closeLabWorkbench: function() { return this._call("closeLabWorkbench", []); },
    getHubSnapshot: function() { return this._call("getHubSnapshot", []); },
    dispatchLabExperiment: function(labKey) { return this._call("dispatchLabExperiment", [labKey]); },
    getLabExperimentState: function(labKey) { return this._call("getLabExperimentState", [labKey]); },
    saveExperimentArtifact: function(labKey, filename, contentText, autoCommit) {
      var args = [labKey];
      if (arguments.length >= 2) args.push(filename);
      if (arguments.length >= 3) args.push(contentText);
      if (arguments.length >= 4) args.push(autoCommit);
      return this._call("saveExperimentArtifact", args);
    },
    buildPromotionBundle: function(labKey, authorHandle, notes, direction, simSha, repoSha) {
      var args = [];
      if (arguments.length >= 1) args.push(labKey);
      if (arguments.length >= 2) args.push(authorHandle);
      if (arguments.length >= 3) args.push(notes);
      if (arguments.length >= 4) args.push(direction);
      if (arguments.length >= 5) args.push(simSha);
      if (arguments.length >= 6) args.push(repoSha);
      return this._call("buildPromotionBundle", args);
    },
    promoteRunDirection: function(labKey, notes, direction, authorHandle, simSha, repoSha, autoCommit) {
      var args = [];
      if (arguments.length >= 1) args.push(labKey);
      if (arguments.length >= 2) args.push(notes);
      if (arguments.length >= 3) args.push(direction);
      if (arguments.length >= 4) args.push(authorHandle);
      if (arguments.length >= 5) args.push(simSha);
      if (arguments.length >= 6) args.push(repoSha);
      if (arguments.length >= 7) args.push(autoCommit);
      return this._call("promoteRunDirection", args);
    },
    exportPromotionBundle: function(labKey, notes, direction, authorHandle, simSha, repoSha) {
      var args = [];
      if (arguments.length >= 1) args.push(labKey);
      if (arguments.length >= 2) args.push(notes);
      if (arguments.length >= 3) args.push(direction);
      if (arguments.length >= 4) args.push(authorHandle);
      if (arguments.length >= 5) args.push(simSha);
      if (arguments.length >= 6) args.push(repoSha);
      return this._call("exportPromotionBundle", args);
    },
    getHubAnthroPolicies: function() { return this._call("getHubAnthroPolicies", []); },
    getPinnedEvidenceSummary: function() { return this._call("getPinnedEvidenceSummary", []); },
    refreshHubAnthroPolicies: function() { return this._call("refreshHubAnthroPolicies", []); },
    loadHubAnthroPolicy: function(policyId) { return this._call("loadHubAnthroPolicy", [policyId]); },
    saveBrowserSlot: function(slotId) { return this._call("saveBrowserSlot", [slotId]); },
    loadBrowserSlot: function(slotId) { return this._call("loadBrowserSlot", [slotId]); },
    listBrowserSlots: function() { return this._call("listBrowserSlots", []); },
    deleteBrowserSlot: function(slotId) { return this._call("deleteBrowserSlot", [slotId]); },
    setWorkbenchOverlayOpen: function(isOpen, repoId) {
      return arguments.length >= 2
        ? this._call("setWorkbenchOverlayOpen", [isOpen, repoId])
        : this._call("setWorkbenchOverlayOpen", [isOpen]);
    },
    setPlayerPose: function(x, y, z, yawDeg, pitchDeg) {
      if (arguments.length >= 5) return this._call("setPlayerPose", [x, y, z, yawDeg, pitchDeg]);
      return arguments.length >= 4
        ? this._call("setPlayerPose", [x, y, z, yawDeg])
        : this._call("setPlayerPose", [x, y, z]);
    }
  };
})();
"""

const VALID_LOCAL_SAVE_SLOTS: Array[String] = ["slot_1", "slot_2", "slot_3", "autosave"]
const LOCAL_SAVE_SLOTS_DIR := "user://save_slots"
const MAX_LOCAL_SAVE_SLOT_BYTES := 4 * 1024 * 1024

var sim: SettlementSim = null
var quality_manager: QualityManager = null
var world_builder: WorldBuilder = null
var nav_manager: ChunkedNavManager = null
var player: PlayerController = null
var dynamic_items_root: Node3D = null
var robots_root: Node3D = null
var activity_entities: ActivityEntities3D = null
var voice_bridge: VoiceBridge = null
var dialogue_bridge: DialogueBridge = null
var mujoco_bridge: MuJoCoBridge = null
var anthro_bridge: AnthroBridge = null
var hub_client: HubClient = null
var consequence_vfx: ConsequenceVfx = null
var build_mode: BuildModeController = null
var hud: HudController = null

var robot_visuals: Dictionary = {}
var anthro_view_mode: String = "all"
var is_ready: bool = false

var _inspect_camera: Camera3D = null
var _inspect_camera_robot_id: String = ""
var _hud_refresh_accum: float = 0.0
var _hud_dirty: bool = false
var _soft_contact_play_accum: float = 0.0
var _last_dialogue_result: Dictionary = {}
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
	dialogue_bridge = get_node_or_null("DialogueBridge") as DialogueBridge
	mujoco_bridge = get_node_or_null("MuJoCoBridge") as MuJoCoBridge
	anthro_bridge = get_node_or_null("AnthroBridge") as AnthroBridge
	hub_client = get_node_or_null("HubClient") as HubClient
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

	if dialogue_bridge == null:
		dialogue_bridge = DialogueBridge.new()
		dialogue_bridge.name = "DialogueBridge"
		add_child(dialogue_bridge)

	if mujoco_bridge == null:
		mujoco_bridge = MuJoCoBridge.new()
		mujoco_bridge.name = "MuJoCoBridge"
		add_child(mujoco_bridge)

	if anthro_bridge == null:
		anthro_bridge = AnthroBridge.new()
		anthro_bridge.name = "AnthroBridge"
		add_child(anthro_bridge)

	if hub_client == null:
		hub_client = HubClient.new()
		hub_client.name = "HubClient"
		add_child(hub_client)

	if build_mode == null:
		build_mode = BuildModeController.new()
		build_mode.name = "BuildModeController"
		add_child(build_mode)

	# 1. Build 2-level world and attach dynamic buildables container
	if world_builder != null:
		world_builder.visual_asset_tier = sim.visual_asset_tier
		if dynamic_items_root != null:
			world_builder.set_dynamic_buildables_root(dynamic_items_root)
		world_builder.build_initial_campus(sim.layout)

	# 2. Apply auto-detected quality tier & initial biome visuals
	if quality_manager != null:
		var default_tier := quality_manager.detect_default_tier()
		quality_manager.apply_tier(default_tier, world_builder)
	if world_builder != null:
		world_builder.apply_biome_visuals(sim.biome_id, sim.get_catalog())
		world_builder.update_offworld_radiator_visual(sim.offworld_eclss.radiator_area_m2)

	# 3. Initialize chunked Recast NavMesh
	if nav_manager != null and world_builder != null:
		nav_manager.setup_chunks(world_builder)
		nav_manager.connect_layout(sim.layout)
		var sync_bake := not nav_manager.should_use_async_bake(false)
		nav_manager.bake_all_chunks(sync_bake)

	# 4. Initialize PlayerController & initial biome gravity scaling
	var boot_q_tier := quality_manager.current_tier if quality_manager != null else "medium"
	var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
	if player != null:
		player.ensure_initialized()
		var boot_biome := sim.get_biome_config()
		player.set_gravity_scale(float(boot_biome.get("gravity_scale", 1.0)))
		player.set_visual_asset_tier(sim.visual_asset_tier, shared_lib, boot_q_tier)

	# 5. Spawn 3D articulated RobotVisual3D fleet & M2/M3/M4 bridges (MuJoCoBridge & DialogueBridge stay strictly lazy at boot!)
	_ensure_robot_visuals()
	if activity_entities != null:
		activity_entities.setup(sim, world_builder)
		activity_entities.set_visual_asset_tier(sim.visual_asset_tier, shared_lib, boot_q_tier)
	if voice_bridge != null:
		voice_bridge.setup(sim)
	if dialogue_bridge != null:
		dialogue_bridge.setup(sim, voice_bridge)
	if mujoco_bridge != null:
		mujoco_bridge.setup(sim)
	if anthro_bridge != null:
		anthro_bridge.setup(sim, robot_visuals)
	if hub_client != null:
		hub_client.setup(sim, anthro_bridge)

	# 6. Wire BuildModeController & ConsequenceVfx
	if build_mode != null:
		build_mode.setup(sim, world_builder, nav_manager, player)

	if consequence_vfx != null:
		consequence_vfx.setup(sim, world_builder)
		consequence_vfx.update_from_sim(0.016)

	# 7. Wire HudController
	if hud != null:
		hud.setup(sim, player, build_mode, quality_manager, self, voice_bridge, activity_entities, mujoco_bridge, dialogue_bridge, hub_client)

	# 8. Connect inter-subsystem signals & start hub detection
	_connect_signals()
	if hub_client != null:
		hub_client.detect_and_connect()

	# 9. Register Web JS test bridge on Web exports and publish initial ready state
	is_ready = true
	if OS.has_feature("web"):
		_register_web_js_bridge()
		_push_js_bridge_state()


func _connect_signals() -> void:
	if player != null:
		if not player.interact_requested.is_connected(_on_player_interact_requested):
			player.interact_requested.connect(_on_player_interact_requested)
		if not player.workbench_open_requested.is_connected(_on_player_workbench_open_requested):
			player.workbench_open_requested.connect(_on_player_workbench_open_requested)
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
		if not hud.save_experiment_artifact_requested.is_connected(_on_hud_save_experiment_artifact_requested):
			hud.save_experiment_artifact_requested.connect(_on_hud_save_experiment_artifact_requested)
		if not hud.promote_run_direction_requested.is_connected(_on_hud_promote_run_direction_requested):
			hud.promote_run_direction_requested.connect(_on_hud_promote_run_direction_requested)

	if voice_bridge != null:
		if not voice_bridge.settings_changed.is_connected(_on_voice_settings_changed):
			voice_bridge.settings_changed.connect(_on_voice_settings_changed)
		if not voice_bridge.tts_state_changed.is_connected(_on_voice_tts_state_changed):
			voice_bridge.tts_state_changed.connect(_on_voice_tts_state_changed)

	if dialogue_bridge != null:
		if not dialogue_bridge.response_ready.is_connected(_on_dialogue_response_ready):
			dialogue_bridge.response_ready.connect(_on_dialogue_response_ready)
		if not dialogue_bridge.provider_state_changed.is_connected(_on_dialogue_provider_state_changed):
			dialogue_bridge.provider_state_changed.connect(_on_dialogue_provider_state_changed)

	if mujoco_bridge != null:
		if not mujoco_bridge.snapshot_updated.is_connected(_on_mujoco_snapshot_updated):
			mujoco_bridge.snapshot_updated.connect(_on_mujoco_snapshot_updated)
		if not mujoco_bridge.backend_changed.is_connected(_on_mujoco_backend_changed):
			mujoco_bridge.backend_changed.connect(_on_mujoco_backend_changed)

	if anthro_bridge != null:
		if not anthro_bridge.state_changed.is_connected(_on_anthro_state_changed):
			anthro_bridge.state_changed.connect(_on_anthro_state_changed)
		if not anthro_bridge.twitch_completed.is_connected(_on_anthro_state_changed):
			anthro_bridge.twitch_completed.connect(_on_anthro_state_changed)
		if not anthro_bridge.policies_changed.is_connected(_on_anthro_policies_changed):
			anthro_bridge.policies_changed.connect(_on_anthro_policies_changed)
		if not anthro_bridge.policy_upload_completed.is_connected(_on_anthro_policy_upload_completed):
			anthro_bridge.policy_upload_completed.connect(_on_anthro_policy_upload_completed)

	if hub_client != null:
		if not hub_client.connection_changed.is_connected(_on_hub_connection_changed):
			hub_client.connection_changed.connect(_on_hub_connection_changed)
		if not hub_client.repos_updated.is_connected(_on_hub_repos_updated):
			hub_client.repos_updated.connect(_on_hub_repos_updated)
		if not hub_client.repo_updated.is_connected(_on_hub_repo_updated):
			hub_client.repo_updated.connect(_on_hub_repo_updated)
		if not hub_client.repo_needs_attention.is_connected(_on_hub_repo_needs_attention):
			hub_client.repo_needs_attention.connect(_on_hub_repo_needs_attention)
		if not hub_client.feeds_updated.is_connected(_on_hub_feeds_updated):
			hub_client.feeds_updated.connect(_on_hub_feeds_updated)
		if not hub_client.anthro_model_updated.is_connected(_on_hub_anthro_model_updated):
			hub_client.anthro_model_updated.connect(_on_hub_anthro_model_updated)
		if not hub_client.workbench_overlay_changed.is_connected(_on_hub_workbench_overlay_changed):
			hub_client.workbench_overlay_changed.connect(_on_hub_workbench_overlay_changed)
		if not hub_client.save_sync_completed.is_connected(_on_hub_save_sync_completed):
			hub_client.save_sync_completed.connect(_on_hub_save_sync_completed)
		if not hub_client.lab_experiment_updated.is_connected(_on_hub_lab_experiment_updated):
			hub_client.lab_experiment_updated.connect(_on_hub_lab_experiment_updated)
		if not hub_client.artifact_saved.is_connected(_on_hub_artifact_saved):
			hub_client.artifact_saved.connect(_on_hub_artifact_saved)
		if not hub_client.contribution_promoted.is_connected(_on_hub_contribution_promoted):
			hub_client.contribution_promoted.connect(_on_hub_contribution_promoted)
		if not hub_client.sync_status_updated.is_connected(_on_hub_sync_status_updated):
			hub_client.sync_status_updated.connect(_on_hub_sync_status_updated)
		if not hub_client.hub_anthro_policies_updated.is_connected(_on_hub_anthro_policies_updated):
			hub_client.hub_anthro_policies_updated.connect(_on_hub_anthro_policies_updated)
		if not hub_client.hub_policy_load_failed.is_connected(_on_hub_policy_load_failed):
			hub_client.hub_policy_load_failed.connect(_on_hub_policy_load_failed)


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
	var inspect_cam_active := _inspect_camera != null and is_instance_valid(_inspect_camera) and _inspect_camera.current
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		if rv != null and is_instance_valid(rv):
			rv.station_walk_paused = inspect_cam_active and (_inspect_camera_robot_id == str(rid))
			rv.step_visual(safe_dt, p_pos, world_builder)

	if activity_entities != null and is_instance_valid(activity_entities):
		activity_entities.step_activities(safe_dt, p_pos, robot_visuals)


func _process(delta: float) -> void:
	if not is_ready or sim == null:
		return

	var safe_dt := clampf(delta, 0.0, 0.25)
	sim.step_real_dt(safe_dt)

	if sim.soft_contact != null and sim.soft_contact.running:
		_soft_contact_play_accum += safe_dt
		if _soft_contact_play_accum >= SOFT_CONTACT_PLAY_INTERVAL_S:
			_soft_contact_play_accum = fmod(_soft_contact_play_accum, SOFT_CONTACT_PLAY_INTERVAL_S)
			if mujoco_bridge == null or not mujoco_bridge.is_web_step_inflight():
				step_soft_contact(SOFT_CONTACT_PLAY_SUBSTEPS)
	else:
		_soft_contact_play_accum = 0.0

	if build_mode != null and build_mode.active:
		build_mode.update_ghost_from_camera()

	if consequence_vfx != null:
		consequence_vfx.update_from_sim(safe_dt)

	if anthro_bridge != null:
		var q_tier := quality_manager.current_tier if quality_manager != null else "medium"
		var p_pos := player.global_position if (player != null and player.is_inside_tree()) else Vector3(0.0, -8.0, 2.0)
		anthro_bridge.step_exact_tendon_sync(safe_dt, q_tier, p_pos, robot_visuals)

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
	var changed := false
	# Remove visuals for robots no longer in sim (e.g. after decommission or save load)
	var stale_ids: Array[String] = []
	for existing_id in robot_visuals.keys():
		if not valid_ids.has(str(existing_id)):
			stale_ids.append(str(existing_id))
	for sid in stale_ids:
		var old_rv := robot_visuals[sid] as RobotVisual3D
		if old_rv != null and is_instance_valid(old_rv):
			if old_rv.get_parent() != null:
				old_rv.get_parent().remove_child(old_rv)
			old_rv.free()
		robot_visuals.erase(sid)
		changed = true

	# Spawn missing robot visuals
	var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
	var cur_q_tier := quality_manager.current_tier if quality_manager != null else "medium"
	var cur_v_tier := sim.visual_asset_tier if sim != null else "tier1"
	for rid in valid_ids:
		if not robot_visuals.has(rid) or not is_instance_valid(robot_visuals[rid]):
			var rv := RobotVisual3D.new()
			robots_root.add_child(rv)
			rv.setup(rid, sim)
			rv.set_anthro_view_mode(anthro_view_mode)
			rv.set_visual_asset_tier(cur_v_tier, shared_lib, cur_q_tier)
			rv.apply_robot_state(sim.robots.get_robot(rid), shared_lib)
			robot_visuals[rid] = rv
			changed = true

	if changed and anthro_bridge != null:
		anthro_bridge.bind_robot_visuals(robot_visuals)
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		if not valid_ids.has(dialogue_bridge.active_robot_id):
			var next_rid := "atlas-01" if valid_ids.has("atlas-01") else (valid_ids[0] if not valid_ids.is_empty() else "atlas-01")
			dialogue_bridge.set_active_robot(next_rid)


func get_robot_visual(robot_id: String) -> RobotVisual3D:
	if robot_visuals.has(robot_id) and is_instance_valid(robot_visuals[robot_id]):
		return robot_visuals[robot_id] as RobotVisual3D
	return null


func sync_robot_visuals() -> void:
	if sim == null:
		return
	_ensure_robot_visuals()
	var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		var r := sim.robots.get_robot(str(rid))
		if rv != null and is_instance_valid(rv) and not r.is_empty():
			rv.apply_robot_state(r, shared_lib)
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
	sim.set_weather_regime(regime)
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func start_weather_sequence(seq_id: String) -> bool:
	if sim == null:
		return false
	var ok := sim.start_weather_sequence(seq_id)
	if ok:
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return ok


func get_world_environment() -> WorldEnvironment:
	return world_builder.get_world_environment() if world_builder != null else null


func get_sun_light() -> DirectionalLight3D:
	return world_builder.get_sun_light() if world_builder != null else null


func apply_lod_quality_tier(quality_tier: String) -> int:
	var norm_tier := AssetLibrary.normalize_quality_tier(quality_tier)
	var updated := 0
	if world_builder != null:
		updated += world_builder.apply_lod_quality_tier(norm_tier)
	if player != null and is_instance_valid(player):
		updated += player.apply_lod_quality_tier(norm_tier)
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		if rv != null and is_instance_valid(rv):
			updated += rv.apply_lod_quality_tier(norm_tier)
	if activity_entities != null and is_instance_valid(activity_entities):
		updated += activity_entities.apply_lod_quality_tier(norm_tier)
	return updated


func get_total_tier1_loaded_count() -> int:
	var count := 0
	if world_builder != null:
		count += world_builder.tier1_visual_instance_count
	if player != null and is_instance_valid(player) and player.has_tier1_visual():
		count += 1
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		if rv != null and is_instance_valid(rv) and rv.has_tier1_visual():
			count += 1
	if activity_entities != null and is_instance_valid(activity_entities):
		count += activity_entities.get_tier1_visual_count()
	return count


func set_quality_tier(tier: String) -> Dictionary:
	if quality_manager == null:
		return {}
	var cfg := quality_manager.apply_tier(tier, self)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return cfg


func set_visual_asset_tier(tier: String) -> Dictionary:
	var norm_tier := AssetLibrary.normalize_visual_tier(tier)
	if sim != null:
		norm_tier = sim.set_visual_asset_tier(norm_tier)
	var cur_q_tier := quality_manager.current_tier if quality_manager != null else "medium"
	var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
	if world_builder != null:
		var layout_ref := sim.layout if sim != null else null
		world_builder.set_visual_asset_tier(norm_tier, layout_ref)
	if player != null and is_instance_valid(player):
		player.set_visual_asset_tier(norm_tier, shared_lib, cur_q_tier)
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		if rv != null and is_instance_valid(rv):
			rv.set_visual_asset_tier(norm_tier, shared_lib, cur_q_tier)
	if activity_entities != null and is_instance_valid(activity_entities):
		activity_entities.set_visual_asset_tier(norm_tier, shared_lib, cur_q_tier)
	if norm_tier == "tier1" and quality_manager != null:
		apply_lod_quality_tier(cur_q_tier)
	var loaded_count := get_total_tier1_loaded_count()
	var pbr_applied := world_builder.get_pbr_texture_sets_applied() if world_builder != null else 0
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return {
		"ok": true,
		"visual_asset_tier": norm_tier,
		"tier1_loaded_count": loaded_count,
		"pbr_texture_sets_applied": pbr_applied,
	}


func set_robot_covering(robot_id: String, covering: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable", "covering": ""}
	var res := sim.robots.set_robot_covering(robot_id, covering)
	if bool(res.get("ok", false)):
		var rv := get_robot_visual(robot_id)
		var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
		if rv != null:
			rv.apply_robot_state(sim.robots.get_robot(robot_id), shared_lib)
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func set_robot_covering_opacity(robot_id: String, opacity: float) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable", "covering_opacity": RobotFleetSim.DEFAULT_COVERING_OPACITY}
	var res := sim.set_robot_covering_opacity(robot_id, opacity)
	if bool(res.get("ok", false)):
		var rv := get_robot_visual(robot_id)
		if rv != null:
			rv.set_covering_opacity(float(res.get("covering_opacity", opacity)))
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func fabricate_covering(covering_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable"}
	var res := sim.fabricate_covering(covering_id)
	if bool(res.get("ok", false)):
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


static func _normalize_role_focus_alias(role_focus: String) -> String:
	var clean := role_focus.strip_edges().to_lower()
	match clean:
		"bio_lab", "bio", "bioprinting":
			return "bioprinting_assist"
		"agriculture", "grow", "grow_room", "hydroponics":
			return "grow_room_tending"
		"fabrication", "drone", "drone_lab":
			return "drone_fabrication"
		_:
			return clean


func fabricate_humanoid(
	display_name: String = "",
	archetype: String = "standard_anthro",
	role_focus: String = "general"
) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable", "robot_id": ""}
	var resolved_role := _normalize_role_focus_alias(role_focus)
	var res := sim.fabricate_humanoid(display_name, archetype, resolved_role)
	if bool(res.get("ok", false)):
		_ensure_robot_visuals()
		var new_rid := str(res.get("robot_id", ""))
		var new_rv := get_robot_visual(new_rid)
		if new_rv != null:
			new_rv.reconcile_to_sim()
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.rebuild_fleet_selectors(true)
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func decommission_humanoid(robot_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable", "robot_id": robot_id}
	var was_ml_open := anthro_bridge != null and anthro_bridge.motor_lab_open
	var res := sim.decommission_humanoid(robot_id)
	if bool(res.get("ok", false)):
		var was_inspecting_removed := (_inspect_camera_robot_id == robot_id)
		if was_inspecting_removed:
			_inspect_camera_robot_id = ""
		_ensure_robot_visuals()
		if was_inspecting_removed or (was_ml_open and anthro_bridge != null and not anthro_bridge.motor_lab_open):
			if _inspect_camera != null and is_instance_valid(_inspect_camera) and _inspect_camera.current:
				focus_anthro_camera("", "reset")
		if dialogue_bridge != null and is_instance_valid(dialogue_bridge) and dialogue_bridge.active_robot_id == robot_id:
			var rem_ids := sim.robots.get_robot_ids()
			var next_rid := "atlas-01" if rem_ids.has("atlas-01") else (rem_ids[0] if not rem_ids.is_empty() else "atlas-01")
			dialogue_bridge.set_active_robot(next_rid)
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.rebuild_fleet_selectors(true)
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func get_fleet_summary() -> Dictionary:
	if sim == null:
		return {
			"count": 0,
			"max_fleet": RobotFleetSim.MAX_ROBOT_FLEET,
			"robot_ids": [],
			"robot_visual_ids": [],
			"covering_inventory": {},
			"fabricated_coverings_total": {},
			"bioprinted_skin_batches_count": 0,
			"robots": {},
		}
	var out := sim.robots.get_fleet_summary()
	var vis_ids: Array[String] = []
	for k in robot_visuals.keys():
		if is_instance_valid(robot_visuals[k]):
			vis_ids.append(str(k))
	vis_ids.sort()
	out["robot_visual_ids"] = vis_ids
	var per_robot: Dictionary = {}
	for rid in sim.robots.get_robot_ids():
		var r := sim.robots.get_robot(rid)
		var sm: Variant = r.get("skin_metrics", {})
		per_robot[rid] = {
			"id": rid,
			"name": str(r.get("name", rid)),
			"archetype": str(r.get("archetype", "standard_anthro")),
			"role_focus": str(r.get("role_focus", "general")),
			"fabricated": bool(r.get("fabricated", false)),
			"zone": str(r.get("zone", "")),
			"covering": sim.robots.get_robot_covering(rid),
			"covering_opacity": sim.robots.get_robot_covering_opacity(rid),
			"assigned_task": str(r.get("assigned_task", "idle")),
			"auto_assign": bool(r.get("auto_assign", true)),
			"task_progress": float(r.get("task_progress", 0.0)),
			"iris_pigment": str(r.get("iris_pigment", RobotFleetSim.DEFAULT_IRIS_PIGMENT)),
			"hair_pigment": str(r.get("hair_pigment", RobotFleetSim.DEFAULT_HAIR_PIGMENT)),
			"thermal_throttle": bool(r.get("thermal_throttle", false)),
			"skin_metrics": (sm as Dictionary).duplicate(true) if sm is Dictionary else {},
		}
	out["robots"] = per_robot
	return out


func start_anthro_skin_print() -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable"}
	var res := sim.bio_labs.start_bioprint_batch(BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN)
	if bool(res.get("ok", false)):
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func set_robot_task(robot_id: String, task_id: String, disable_auto: bool = false) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable"}
	var res := sim.set_robot_task(robot_id, task_id, disable_auto)
	if bool(res.get("ok", false)):
		var rv := get_robot_visual(robot_id)
		var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
		if rv != null:
			rv.apply_robot_state(sim.robots.get_robot(robot_id), shared_lib)
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func set_robot_auto_assign(robot_id: String, enabled: bool) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable"}
	var res := sim.set_robot_auto_assign(robot_id, enabled)
	if bool(res.get("ok", false)):
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func set_robot_pigments(robot_id: String, iris_pigment: String, hair_pigment: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable"}
	var res := sim.set_robot_pigments(robot_id, iris_pigment, hair_pigment)
	if bool(res.get("ok", false)):
		var rv := get_robot_visual(robot_id)
		var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
		if rv != null:
			rv.apply_robot_state(sim.robots.get_robot(robot_id), shared_lib)
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func run_humanoid_experiment(robot_id: String, experiment_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable", "error": "sim_unavailable"}
	var res := sim.run_humanoid_experiment(robot_id, experiment_id)
	if bool(res.get("ok", false)):
		var rv := get_robot_visual(robot_id)
		var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
		if rv != null:
			rv.apply_robot_state(sim.robots.get_robot(robot_id), shared_lib)
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.refresh_hud()
		_push_js_bridge_state()
	return res


func get_experiment_runs(robot_id: String = "") -> Array:
	if sim == null:
		return []
	return sim.robots.get_experiment_runs(robot_id)


func export_experiment_runs_json(robot_id: String = "") -> String:
	if sim == null:
		return ""
	return sim.robots.export_experiment_runs_json(robot_id)


func export_experiment_runs_csv(robot_id: String = "") -> String:
	if sim == null:
		return ""
	return sim.robots.export_experiment_runs_csv(robot_id)


func set_anthro_view_mode(mode: String) -> Dictionary:
	var clean := mode.strip_edges().to_lower()
	if not AnthroRig.VALID_VIEW_MODES.has(clean):
		return {
			"ok": false,
			"reason": "invalid_anthro_view_mode",
			"anthro_view_mode": anthro_view_mode,
		}
	anthro_view_mode = clean
	for rid in robot_visuals.keys():
		var rv := robot_visuals[rid] as RobotVisual3D
		if rv != null and is_instance_valid(rv):
			rv.set_anthro_view_mode(anthro_view_mode)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return {
		"ok": true,
		"reason": "",
		"anthro_view_mode": anthro_view_mode,
	}


func open_motor_lab(robot_id: String = "atlas-01") -> Dictionary:
	var target_rid := robot_id.strip_edges()
	if target_rid.is_empty():
		target_rid = "atlas-01"
	var res: Dictionary = {"ok": false, "reason": "anthro_bridge_unavailable"}
	if anthro_bridge != null:
		anthro_bridge.bind_robot_visuals(robot_visuals)
		res = anthro_bridge.open_motor_lab(target_rid)
	if hud != null:
		var resolved_ml_rid := anthro_bridge.motor_lab_robot_id if anthro_bridge != null else target_rid
		hud.select_motor_lab_robot(resolved_ml_rid)
		if hud.get_active_panel() != "motor_lab":
			hud.open_panel("motor_lab")
		else:
			hud.refresh_hud()
	_push_js_bridge_state()
	return res


func close_motor_lab() -> Dictionary:
	var res: Dictionary = {"ok": true}
	if anthro_bridge != null:
		res = anthro_bridge.close_motor_lab()
	if _inspect_camera != null and is_instance_valid(_inspect_camera) and _inspect_camera.current:
		focus_anthro_camera("", "reset")
	if hud != null and hud.get_active_panel() == "motor_lab":
		hud.close_all_panels()
	elif hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func run_motor_lab_twitch(group_name: String = "", excitation_val: float = -1.0, duration_s: float = 2.0) -> Dictionary:
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	anthro_bridge.bind_robot_visuals(robot_visuals)
	var res := anthro_bridge.run_twitch_test(duration_s, group_name, excitation_val)
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func reset_motor_lab_stand() -> Dictionary:
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	anthro_bridge.bind_robot_visuals(robot_visuals)
	var res := anthro_bridge.reset_stand()
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func get_showcase_clips() -> Array:
	if anthro_bridge == null:
		return []
	anthro_bridge.ensure_data_loaded()
	return anthro_bridge.get_showcase_clips()


func play_showcase_clip(clip_id: String = "", loop: bool = true) -> Dictionary:
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	anthro_bridge.bind_robot_visuals(robot_visuals)
	var res := anthro_bridge.play_showcase_clip(clip_id, loop)
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func seek_showcase_clip(time_s: float) -> Dictionary:
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	anthro_bridge.bind_robot_visuals(robot_visuals)
	var res := anthro_bridge.seek_showcase_clip(time_s)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func stop_showcase_clip(restore_stand: bool = true) -> Dictionary:
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	anthro_bridge.bind_robot_visuals(robot_visuals)
	var res := anthro_bridge.stop_showcase_clip(restore_stand)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func set_anthro_policy(policy_id: String) -> Dictionary:
	if hub_client != null:
		hub_client.cancel_pending_hub_policy_loads()
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	var res := anthro_bridge.select_policy(policy_id)
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func load_uploaded_policy_json(policy_id: String, json_text: String) -> Dictionary:
	if hub_client != null:
		hub_client.cancel_pending_hub_policy_loads()
	if anthro_bridge == null:
		return {
			"ok": false,
			"policy_id": policy_id,
			"reason": "anthro_bridge_unavailable",
			"error": "AnthroBridge unavailable",
		}
	var res := anthro_bridge.register_uploaded_policy_json(policy_id, json_text, true)
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func get_motor_lab_policies() -> Array[Dictionary]:
	if anthro_bridge == null:
		return []
	return anthro_bridge.get_available_policies()


func set_anthro_muscle_group(group_name: String) -> Dictionary:
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	var res := anthro_bridge.set_selected_muscle_group(group_name)
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func set_anthro_excitation(val: float) -> Dictionary:
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	var clamped := anthro_bridge.set_excitation(val)
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()
	return {"ok": true, "excitation": clamped}


func get_anthro_state() -> Dictionary:
	if anthro_bridge != null:
		return anthro_bridge.get_state()
	return {
		"anthroLoaded": false,
		"anthroMode": "kinematic_preview",
		"anthroWrapPoints": 0,
		"anthroPolicy": "manual",
		"anthroRealtimeRatio": 0.0,
		"anthroPeakForceN": 0.0,
		"anthroAllFinite": true,
		"motorLabOpen": false,
	}


func load_anthro_physics() -> Dictionary:
	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable"}
	anthro_bridge.bind_robot_visuals(robot_visuals)
	var res := anthro_bridge.load_anthro_in_worker()
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func focus_anthro_camera(robot_id: String = "atlas-01", preset: String = "full") -> Dictionary:
	var clean_preset := preset.strip_edges().to_lower()
	if clean_preset == "reset" or clean_preset == "off" or clean_preset == "player":
		_inspect_camera_robot_id = ""
		if _inspect_camera != null and is_instance_valid(_inspect_camera):
			_inspect_camera.current = false
		if player != null:
			player.visible = true
			var pcam := player.get_camera()
			if pcam != null:
				pcam.current = true
		return {"ok": true, "preset": "reset"}

	var rv := get_robot_visual(robot_id if not robot_id.strip_edges().is_empty() else "atlas-01")
	if rv == null:
		return {"ok": false, "reason": "unknown_robot"}
	_inspect_camera_robot_id = rv.robot_id

	if _inspect_camera == null or not is_instance_valid(_inspect_camera):
		_inspect_camera = Camera3D.new()
		_inspect_camera.name = "AnthroInspectCamera"
		_inspect_camera.near = 0.03
		_inspect_camera.far = 120.0
		add_child(_inspect_camera)

	# Hide player avatar mesh while inspection camera is active so it never occludes Anthro-01
	if player != null:
		player.visible = false

	var r_xf := rv.global_transform if rv.is_inside_tree() else rv.transform
	var r_origin := r_xf.origin
	# RobotVisual3D forward is -basis.z, right is +basis.x, up is +basis.y
	var r_fwd := (-r_xf.basis.z).normalized()
	var r_right := r_xf.basis.x.normalized()
	var r_up := Vector3.UP

	var eye := r_origin + r_fwd * 2.25 + r_right * 0.25 + r_up * 1.05
	var target := r_origin + r_up * 0.94
	var fov_deg := 50.0

	if clean_preset == "motor_lab":
		# Frame Anthro-01 cleanly in the left half of the viewport beside the right-docked MotorLabPanel
		eye = r_origin + r_fwd * 2.30 - r_right * 0.25 + r_up * 1.04
		target = r_origin - r_right * 0.48 + r_up * 0.95
		fov_deg = 50.0
	elif clean_preset == "hand_r":
		var rig := rv.get_anthro_rig()
		var hand_world := r_origin + r_right * 0.30 + r_up * 0.78 + r_fwd * 0.05
		if rig != null:
			var knuckle := rig.get_body_node("3proxph_r")
			if knuckle == null:
				knuckle = rig.get_body_node("thirdmc_r")
			if knuckle != null and knuckle.is_inside_tree():
				hand_world = knuckle.global_position
		# Frame all 5 articulated titanium fingers + palmar/forearm tendons cleanly in center
		target = hand_world + r_up * 0.01
		eye = target + r_fwd * 0.30 + r_right * 0.24 + r_up * 0.015
		fov_deg = 38.0

	_inspect_camera.fov = fov_deg
	_inspect_camera.global_position = eye
	_inspect_camera.look_at(target, Vector3.UP)
	_inspect_camera.current = true
	return {
		"ok": true,
		"preset": clean_preset,
		"eye": [eye.x, eye.y, eye.z],
		"target": [target.x, target.y, target.z],
	}


func activate_soft_contact_bench(bench_id: String = "") -> Dictionary:
	var clean_id := bench_id.strip_edges()
	if mujoco_bridge != null:
		var already_active := mujoco_bridge.worker_started or (
			sim != null
			and sim.soft_contact != null
			and sim.soft_contact.backend_mode == "local_mujoco_sidecar"
		)
		if clean_id.is_empty() and already_active:
			if hud != null:
				hud.sync_soft_contact_controls_from_sim(true)
				hud.refresh_hud()
			_push_js_bridge_state()
			var cur_state := get_soft_contact_state()
			cur_state["ok"] = true
			cur_state["error"] = ""
			return cur_state
		var res := mujoco_bridge.activate_bench(clean_id)
		if bool(res.get("ok", false)) and hud != null:
			hud.sync_soft_contact_controls_from_sim(true)
			hud.refresh_hud()
		_push_js_bridge_state()
		return res
	if sim != null and sim.soft_contact != null:
		if not clean_id.is_empty() and not sim.soft_contact.select_bench(clean_id):
			return {"ok": false, "error": "unknown_bench_id", "bench_id": sim.soft_contact.active_bench_id}
		var state := sim.soft_contact.get_state_summary()
		state["ok"] = true
		state["error"] = ""
		if hud != null:
			hud.sync_soft_contact_controls_from_sim(true)
			hud.refresh_hud()
		_push_js_bridge_state()
		return state
	return {"ok": false, "error": "soft_contact_unavailable"}


func select_soft_contact_bench(bench_id: String) -> Dictionary:
	var clean_id := bench_id.strip_edges()
	if clean_id.is_empty():
		return {"ok": false, "error": "unknown_bench_id"}
	_soft_contact_play_accum = 0.0
	if mujoco_bridge != null:
		var res := mujoco_bridge.activate_bench(clean_id)
		if bool(res.get("ok", false)):
			if consequence_vfx != null:
				consequence_vfx.update_from_sim(0.016)
			if hud != null:
				hud.sync_soft_contact_controls_from_sim(true)
				hud.refresh_hud()
		_push_js_bridge_state()
		return res
	if sim != null and sim.soft_contact != null:
		if not sim.soft_contact.select_bench(clean_id):
			return {"ok": false, "error": "unknown_bench_id", "bench_id": sim.soft_contact.active_bench_id}
		if hud != null:
			hud.sync_soft_contact_controls_from_sim(true)
			hud.refresh_hud()
		_push_js_bridge_state()
		var out := sim.soft_contact.get_state_summary()
		out["ok"] = true
		out["error"] = ""
		return out
	return {"ok": false, "error": "soft_contact_unavailable"}


func set_soft_contact_control_mode(mode: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "error": "soft_contact_unavailable"}
	if mujoco_bridge != null:
		res = mujoco_bridge.set_control_mode(mode)
	elif sim != null and sim.soft_contact != null:
		res = sim.soft_contact.set_control_mode(mode)
	if bool(res.get("ok", false)) and hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func set_soft_contact_command(
	target_force_n: float,
	speed: float = -1.0,
	compliance: float = -1.0,
	position_mm: float = NAN
) -> Dictionary:
	var res: Dictionary = {"ok": false, "error": "soft_contact_unavailable"}
	if mujoco_bridge != null:
		res = mujoco_bridge.set_command(target_force_n, speed, compliance, position_mm)
	elif sim != null and sim.soft_contact != null:
		res = sim.soft_contact.set_command(target_force_n, speed, compliance, position_mm)
	if bool(res.get("ok", false)) and hud != null:
		hud.sync_soft_contact_controls_from_sim(false)
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func step_soft_contact(steps: int = SOFT_CONTACT_PLAY_SUBSTEPS) -> Dictionary:
	var res: Dictionary = {"ok": false, "error": "soft_contact_unavailable"}
	if mujoco_bridge != null:
		res = mujoco_bridge.step_bench(steps)
	elif sim != null and sim.soft_contact != null:
		res = sim.soft_contact.step_analytical(steps, sim.hazards, sim.clock.sim_hours)
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func reset_soft_contact_bench() -> Dictionary:
	_soft_contact_play_accum = 0.0
	var res: Dictionary = {"ok": false, "error": "soft_contact_unavailable"}
	if mujoco_bridge != null:
		res = mujoco_bridge.reset_bench()
	elif sim != null and sim.soft_contact != null:
		sim.soft_contact.reset_bench(sim.hazards)
		res = sim.soft_contact.get_state_summary()
		res["ok"] = true
		res["error"] = ""
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func set_soft_contact_running(running_flag: bool) -> Dictionary:
	if sim == null or sim.soft_contact == null:
		return {"ok": false, "error": "soft_contact_unavailable"}
	sim.soft_contact.running = running_flag
	if running_flag:
		if OS.has_feature("web") and mujoco_bridge != null and not mujoco_bridge.worker_started:
			mujoco_bridge.activate_bench("")
	else:
		_soft_contact_play_accum = 0.0
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	var out := get_soft_contact_state()
	out["ok"] = true
	out["error"] = ""
	return out


func set_soft_contact_sidecar_url(url: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "error": "soft_contact_unavailable", "reason": "soft_contact_unavailable"}
	if mujoco_bridge != null:
		res = mujoco_bridge.set_sidecar_url(url)
		if bool(res.get("ok", false)):
			mujoco_bridge.try_local_sidecar = true
	elif sim != null and sim.soft_contact != null:
		res = sim.soft_contact.set_sidecar_url(url)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func get_soft_contact_state() -> Dictionary:
	if mujoco_bridge != null:
		return mujoco_bridge.get_state()
	if sim != null and sim.soft_contact != null:
		return sim.soft_contact.get_state_summary()
	return {}


# ==============================================================================
# Milestone 4: Off-World Biomes, ECLSS & Pluggable Voice / LLM Controls
# ==============================================================================

func _estimate_current_external_heat_kw() -> float:
	if sim == null:
		return 0.0
	var hour_of_day := fposmod(sim.clock.sim_hours, 24.0)
	var hydro_kw := sim.hydro.compute_electrical_load_kw(hour_of_day, 0.0)
	var drone_kw := sim.drone_fab.compute_electrical_load_kw()
	var econ_kw := sim.economy.compute_electrical_load_kw()
	var bio_kw := sim.bio_labs.compute_electrical_load_kw()
	var kitchen_kw := sim.kitchen.compute_electrical_load_kw()
	var bonuses := sim.layout.compute_capacity_bonuses()
	var aux_kw := float(bonuses.get("aux_power_kw", 0.0))
	return SettlementSim.BASE_FACILITY_LOAD_KW + aux_kw + kitchen_kw + hydro_kw + drone_kw + econ_kw + bio_kw


func _sync_biome_and_gravity_visuals() -> void:
	if sim == null:
		return
	var biome_cfg := sim.get_biome_config()
	if world_builder != null:
		world_builder.apply_biome_visuals(sim.biome_id, sim.get_catalog())
		if sim.offworld_eclss != null:
			world_builder.update_offworld_radiator_visual(sim.offworld_eclss.radiator_area_m2)
	if player != null:
		player.set_gravity_scale(float(biome_cfg.get("gravity_scale", 1.0)))


func set_biome_scenario(biome_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "error": "sim_unavailable"}
	var res := sim.set_biome_scenario(biome_id)
	if bool(res.get("ok", false)):
		if sim.offworld_eclss != null and sim.offworld_eclss.pressurized_habitat:
			sim.offworld_eclss.step_hours(
				0.0,
				_estimate_current_external_heat_kw(),
				not sim.power_water.blackout_active,
				sim.hazards,
				sim.clock.sim_hours
			)
			sim.power_water.last_fission_kw = sim.offworld_eclss.fission_output_kwe
		_sync_biome_and_gravity_visuals()
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.sync_biome_controls_from_sim(true)
			hud.refresh_hud()
		_push_js_bridge_state()
		res["eclss"] = sim.offworld_eclss.get_state_summary() if sim.offworld_eclss != null else {}
	return res


func set_eclss_architecture(arch_id: String) -> Dictionary:
	if sim == null or sim.offworld_eclss == null:
		return {"ok": false, "error": "eclss_unavailable"}
	if not sim.offworld_eclss.set_architecture(arch_id):
		return {
			"ok": false,
			"error": "unknown_eclss_architecture",
			"architecture_id": sim.offworld_eclss.architecture_id,
		}
	sim.offworld_eclss.step_hours(
		0.0,
		_estimate_current_external_heat_kw(),
		not sim.power_water.blackout_active,
		sim.hazards,
		sim.clock.sim_hours
	)
	sim.power_water.last_fission_kw = sim.offworld_eclss.fission_output_kwe
	if world_builder != null:
		world_builder.update_offworld_radiator_visual(sim.offworld_eclss.radiator_area_m2)
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	if hud != null:
		hud.sync_biome_controls_from_sim(false)
		hud.refresh_hud()
	_push_js_bridge_state()
	return {
		"ok": true,
		"architecture_id": sim.offworld_eclss.architecture_id,
		"state": sim.offworld_eclss.get_state_summary(),
	}


func set_eclss_controls(controls: Dictionary) -> Dictionary:
	if sim == null or sim.offworld_eclss == null:
		return {"ok": false, "error": "eclss_unavailable"}
	var res := sim.offworld_eclss.set_controls(controls)
	if bool(res.get("ok", false)):
		sim.offworld_eclss.step_hours(
			0.0,
			_estimate_current_external_heat_kw(),
			not sim.power_water.blackout_active,
			sim.hazards,
			sim.clock.sim_hours
		)
		sim.power_water.last_fission_kw = sim.offworld_eclss.fission_output_kwe
		if world_builder != null:
			world_builder.update_offworld_radiator_visual(sim.offworld_eclss.radiator_area_m2)
		if consequence_vfx != null:
			consequence_vfx.update_from_sim(0.016)
		if hud != null:
			hud.sync_biome_controls_from_sim(false)
			hud.refresh_hud()
		_push_js_bridge_state()
		res["state"] = sim.offworld_eclss.get_state_summary()
	return res


func set_dialogue_provider(mode: String, endpoint_url: String = "") -> Dictionary:
	var clean_mode := mode.strip_edges()
	var clean_url := endpoint_url.strip_edges()
	if dialogue_bridge != null:
		if not VoiceBridge.VALID_PROVIDER_MODES.has(clean_mode):
			return {
				"ok": false,
				"reason": "invalid_provider_mode",
				"provider_mode": dialogue_bridge.provider_mode,
				"local_endpoint_url": dialogue_bridge.local_endpoint_url,
				"state": dialogue_bridge.get_state(),
			}
		if not clean_url.is_empty():
			if not VoiceBridge.is_loopback_url(clean_url):
				return {
					"ok": false,
					"reason": "loopback_only_enforced",
					"provider_mode": dialogue_bridge.provider_mode,
					"local_endpoint_url": dialogue_bridge.local_endpoint_url,
					"state": dialogue_bridge.get_state(),
				}
			var url_res := dialogue_bridge.set_local_endpoint_url(clean_url)
			if not bool(url_res.get("ok", false)):
				return url_res
		var res := dialogue_bridge.set_provider_mode(clean_mode)
		if bool(res.get("ok", false)) and hud != null:
			hud.sync_provider_controls_from_bridge(true)
			hud.refresh_hud()
		_push_js_bridge_state()
		return res
	if voice_bridge != null:
		var vres := voice_bridge.set_provider_mode(clean_mode, clean_url)
		if bool(vres.get("ok", false)) and hud != null:
			hud.sync_provider_controls_from_bridge(true)
			hud.refresh_hud()
		_push_js_bridge_state()
		return vres
	return {"ok": false, "reason": "dialogue_bridge_unavailable"}


func set_llm_model(model_name: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "dialogue_bridge_unavailable"}
	if dialogue_bridge != null:
		res = dialogue_bridge.set_llm_model(model_name)
	elif voice_bridge != null:
		res = voice_bridge.set_llm_model(model_name)
	if bool(res.get("ok", false)) and hud != null:
		hud.sync_provider_controls_from_bridge(true)
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func submit_robot_dialogue(robot_id: String, text: String, source: String = "keyboard") -> Dictionary:
	var res: Dictionary = {"ok": false, "error": "sim_unavailable"}
	if dialogue_bridge != null:
		dialogue_bridge.set_active_robot(robot_id)
		res = dialogue_bridge.submit_message(robot_id, text, source)
	elif sim != null:
		res = sim.send_robot_message(robot_id, text)
		res["ok"] = true
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	_push_js_bridge_state()
	return res


func get_biome_state() -> Dictionary:
	return _build_bridge_biome_state()


func get_eclss_state() -> Dictionary:
	return _build_bridge_eclss_state()


func get_dialogue_provider_state() -> Dictionary:
	return _build_bridge_dialogue_provider_state()


func load_save_json(raw_json: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "error": "Simulation not initialized"}
	var res := sim.load_save_json(raw_json)
	if bool(res.get("ok", false)):
		if sim.soft_contact != null:
			sim.soft_contact.running = false
		_soft_contact_play_accum = 0.0
		if sim.offworld_eclss != null:
			sim.offworld_eclss.step_hours(
				0.0,
				_estimate_current_external_heat_kw(),
				not sim.power_water.blackout_active,
				null,
				sim.clock.sim_hours
			)
			sim.power_water.last_fission_kw = sim.offworld_eclss.fission_output_kwe
		var cur_q_tier := quality_manager.current_tier if quality_manager != null else "medium"
		var shared_lib: AssetLibrary = world_builder.asset_library if world_builder != null else null
		if world_builder != null:
			world_builder.set_visual_asset_tier(sim.visual_asset_tier, sim.layout)
		if player != null and is_instance_valid(player):
			player.set_visual_asset_tier(sim.visual_asset_tier, shared_lib, cur_q_tier)
		_sync_biome_and_gravity_visuals()
		if nav_manager != null:
			var sync_bake := not nav_manager.should_use_async_bake(false)
			nav_manager.bake_all_chunks(sync_bake)
		_ensure_robot_visuals()
		if not _inspect_camera_robot_id.is_empty() and not robot_visuals.has(_inspect_camera_robot_id):
			_inspect_camera_robot_id = ""
			if _inspect_camera != null and is_instance_valid(_inspect_camera) and _inspect_camera.current:
				focus_anthro_camera("", "reset")
		for rid in robot_visuals.keys():
			var rv := robot_visuals[rid] as RobotVisual3D
			if rv != null and is_instance_valid(rv):
				rv.set_anthro_view_mode(anthro_view_mode)
				rv.apply_robot_state(sim.robots.get_robot(str(rid)), shared_lib)
				rv.set_visual_asset_tier(sim.visual_asset_tier, shared_lib, cur_q_tier)
		reconcile_all_robots()
		if voice_bridge != null:
			voice_bridge.sync_from_sim()
		if dialogue_bridge != null:
			dialogue_bridge.sync_from_sim()
		if mujoco_bridge != null:
			mujoco_bridge.sync_from_sim()
		if anthro_bridge != null:
			anthro_bridge.bind_robot_visuals(robot_visuals)
			if anthro_bridge.motor_lab_open:
				anthro_bridge.close_motor_lab()
		if activity_entities != null:
			activity_entities.setup(sim, world_builder)
			activity_entities.set_visual_asset_tier(sim.visual_asset_tier, shared_lib, cur_q_tier)
		if sim.visual_asset_tier == "tier1" and quality_manager != null:
			apply_lod_quality_tier(cur_q_tier)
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


func _on_player_workbench_open_requested() -> void:
	if build_mode != null and build_mode.active:
		return
	if hud != null and not hud.get_active_panel().is_empty():
		return
	if hub_client != null and hub_client.workbench_open:
		return
	var p_pos := player.global_position if (player != null and player.is_inside_tree()) else Vector3(0.0, -7.9, 2.0)
	var nearest := hub_client.get_nearest_lab_zone(p_pos) if hub_client != null else {}
	if nearest.is_empty():
		return
	var primary: Variant = nearest.get("primary_repo", {})
	var target_id := str((primary as Dictionary).get("id", "")) if primary is Dictionary else ""
	if not target_id.is_empty():
		open_lab_workbench(target_id)


func open_lab_workbench(repo_id: String = "") -> Dictionary:
	var target_id := repo_id.strip_edges()
	if target_id.is_empty() and hub_client != null:
		var p_pos := player.global_position if (player != null and player.is_inside_tree()) else Vector3(0.0, -7.9, 2.0)
		var nearest := hub_client.get_nearest_lab_zone(p_pos)
		if not nearest.is_empty() and nearest.get("primary_repo", null) is Dictionary:
			target_id = str((nearest["primary_repo"] as Dictionary).get("id", ""))
		if target_id.is_empty():
			var all_repos := hub_client.get_all_repos()
			if not all_repos.is_empty():
				target_id = str(all_repos[0].get("id", "humanoid-robotics"))
	if target_id.is_empty():
		target_id = "humanoid-robotics"

	var use_web_overlay := (
		OS.has_feature("web")
		and hub_client != null
		and hub_client.connection_state != "offline_static"
	)
	if use_web_overlay:
		if hud != null and not hud.get_active_panel().is_empty():
			hud.close_all_panels()
		if build_mode != null and build_mode.active:
			build_mode.set_active(false)
		hub_client.open_web_workbench(target_id)
		if player != null:
			player.set_ui_captures_input(true)
		_hud_dirty = true
		_push_js_bridge_state()
		return {
			"ok": true,
			"mode": "web_overlay",
			"repo_id": target_id,
			"connection_state": hub_client.connection_state,
		}

	if hud != null:
		hud.open_lab_workbench(target_id)
	if hub_client != null:
		hub_client.set_workbench_state(true, target_id)
	_hud_dirty = true
	_push_js_bridge_state()
	return {
		"ok": true,
		"mode": "godot_drawer",
		"repo_id": target_id,
		"connection_state": hub_client.connection_state if hub_client != null else "offline_static",
	}


func close_lab_workbench() -> Dictionary:
	if hub_client != null:
		hub_client.close_web_workbench()
		hub_client.set_workbench_state(false, hub_client.workbench_repo_id)
	if hud != null and hud.get_active_panel() == "lab_workbench":
		hud.close_all_panels()
	elif player != null and (hud == null or hud.get_active_panel().is_empty()):
		player.set_ui_captures_input(false)
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return {"ok": true, "workbench_open": false}


func set_workbench_overlay_open(is_open: bool, repo_id: String = "") -> Dictionary:
	if hub_client != null:
		hub_client.set_workbench_state(is_open, repo_id)
	if player != null:
		if is_open:
			player.set_ui_captures_input(true)
		elif hud == null or hud.get_active_panel().is_empty():
			player.set_ui_captures_input(false)
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return {
		"ok": true,
		"workbench_open": is_open,
		"repo_id": hub_client.workbench_repo_id if hub_client != null else repo_id,
	}


func get_hub_snapshot() -> Dictionary:
	if hub_client != null:
		return hub_client.get_hub_snapshot()
	return {
		"connection_state": "offline_static",
		"authenticated": false,
		"role": "",
		"repo_count": 0,
		"live_anchor_count": 0,
		"workbench_open": false,
		"workbench_repo_id": "",
	}


func dispatch_lab_experiment(lab_key: String, params: Dictionary = {}) -> Dictionary:
	if hub_client == null:
		return {
			"ok": false,
			"reason": "hub_offline",
			"error": "hub_offline",
			"lab_key": lab_key,
			"message": HubClient.OFFLINE_EXPERIMENT_HINT,
		}
	var res := hub_client.dispatch_lab_experiment(lab_key, params)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func get_lab_experiment_state(lab_key: String) -> Dictionary:
	if hub_client == null:
		return {
			"ok": false,
			"reason": "hub_offline",
			"lab_key": lab_key,
			"status": "idle",
			"connected": false,
			"owner_authenticated": false,
		}
	return hub_client.get_lab_experiment_state(lab_key)


func sync_save_slot_to_hub(slot: String = "slot1", raw_json: String = "") -> Dictionary:
	if hub_client == null:
		return {"ok": false, "local_only": true, "reason": "hub_unavailable"}
	if hub_client.connection_state != "connected" or not hub_client.authenticated or hub_client.role != "owner":
		return {"ok": false, "local_only": true, "reason": "hub_not_connected_as_owner"}
	var payload_str := raw_json
	if payload_str.is_empty() and sim != null:
		payload_str = sim.serialize_save_json()
	return hub_client.save_slot_to_hub(slot, payload_str)


func save_experiment_artifact(
	lab_key: String,
	filename: String = "",
	content_text: String = "",
	auto_commit: bool = true
) -> Dictionary:
	var clean_lab := lab_key.strip_edges().to_lower()
	if hub_client == null:
		return {
			"ok": false,
			"reason": "hub_offline",
			"error": "hub_offline",
			"lab_key": clean_lab,
		}
	var use_filename := filename.strip_edges()
	var use_content := content_text
	if use_filename.is_empty() or use_content.is_empty():
		var built: Dictionary = hud.build_lab_artifact_payload(clean_lab) if hud != null else {}
		if use_filename.is_empty():
			use_filename = str(built.get("filename", "settlement_run.json"))
		if use_content.is_empty():
			use_content = str(built.get("content", sim.robots.export_experiment_runs_json("") if sim != null else "{}"))
	var res := hub_client.save_experiment_artifact(clean_lab, use_filename, use_content, auto_commit)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func build_promotion_bundle(
	lab_key: String = "workshop_experiments",
	author_handle: String = "",
	notes: String = "",
	direction: String = "",
	sim_sha: String = "",
	repo_sha: String = ""
) -> Dictionary:
	if hud != null:
		return hud.build_promotion_bundle(lab_key, author_handle, notes, direction, sim_sha, repo_sha)
	if sim == null or sim.robots == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var clean_lab := lab_key.strip_edges().to_lower()
	var repo_id := HubClient.map_lab_key_to_repo_id(clean_lab)
	if repo_id.is_empty():
		var raw_target := lab_key.strip_edges()
		repo_id = raw_target if RobotFleetSim.REPO_PROMOTION_DIRECTIONS.has(raw_target) else "humanoid-robotics"
	var allowed_dirs := RobotFleetSim.get_allowed_promotion_directions(repo_id)
	var default_dir := allowed_dirs[0] if not allowed_dirs.is_empty() else "benchmark_run"
	var chosen_dir := direction.strip_edges().to_lower()
	if not allowed_dirs.has(chosen_dir):
		chosen_dir = default_dir
	var sim_res := hub_client.resolve_sim_sha(sim_sha) if hub_client != null else {"sim_sha": sim_sha, "pinned": RobotFleetSim.is_valid_nonzero_hex_sha(sim_sha), "source": "explicit"}
	var r_sha := hub_client.resolve_repo_sha(repo_id, repo_sha) if hub_client != null else RobotFleetSim.read_pinned_companion_repo_sha(repo_id)
	var is_conn := (hub_client != null and hub_client.is_hub_connected())
	var bundle := sim.robots.build_promotion_bundle_payload({
		"repo_id": repo_id,
		"day_count": int(sim.clock.day_index) + 1,
		"sim_hours": float(sim.clock.sim_hours),
		"biome_id": str(sim.biome_id),
		"gravity_g": float(sim.get_biome_config().get("gravity_scale", 1.0)),
		"sim_sha": str(sim_res.get("sim_sha", "")),
		"repo_sha": r_sha,
		"author_handle": author_handle if not author_handle.strip_edges().is_empty() else ("local-owner" if is_conn else "external-contributor"),
		"author_mode": "single_user" if is_conn else "external_contributor",
		"direction": chosen_dir,
		"notes": notes,
	})
	var json_text := JSON.stringify(bundle, "  ", true)
	return {
		"ok": true,
		"lab_key": clean_lab,
		"repo_id": repo_id,
		"contribution_id": str(bundle.get("contribution_id", "")),
		"filename": "%s.json" % str(bundle.get("contribution_id", "contrib-run")),
		"bundle": bundle,
		"json_text": json_text,
		"sim_sha_pinned": bool(sim_res.get("pinned", false)),
		"sim_sha_source": str(sim_res.get("source", "")),
	}


func export_promotion_bundle(
	lab_key: String = "workshop_experiments",
	notes: String = "",
	direction: String = "",
	author_handle: String = "",
	sim_sha: String = "",
	repo_sha: String = ""
) -> Dictionary:
	var res := hud.request_export_promotion_bundle(lab_key, author_handle, notes, direction, sim_sha, repo_sha) if hud != null else build_promotion_bundle(lab_key, author_handle, notes, direction, sim_sha, repo_sha)
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func promote_run_direction(
	lab_key: String = "workshop_experiments",
	notes: String = "",
	direction: String = "",
	author_handle: String = "local-owner",
	sim_sha: String = "",
	repo_sha: String = "",
	auto_commit: bool = true
) -> Dictionary:
	var clean_lab := lab_key.strip_edges().to_lower()
	if clean_lab.is_empty():
		clean_lab = "workshop_experiments"
	var built := build_promotion_bundle(clean_lab, author_handle, notes, direction, sim_sha, repo_sha)
	if not bool(built.get("ok", false)):
		return built
	if hub_client == null:
		return {
			"ok": false,
			"reason": "hub_offline",
			"error": "hub_offline",
			"lab_key": clean_lab,
			"contribution_id": str(built.get("contribution_id", "")),
			"bundle": built.get("bundle", {}),
		}
	var res := hub_client.promote_contribution(clean_lab, str(built.get("json_text", "")), auto_commit)
	if hud != null:
		hud._last_promotion_dispatch_result = res.duplicate(true)
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func get_hub_anthro_policies() -> Array[Dictionary]:
	if hub_client == null:
		return []
	return hub_client.get_hub_anthro_policies()


func refresh_hub_anthro_policies() -> Dictionary:
	if hub_client == null:
		return {"ok": false, "reason": "hub_offline", "error": "hub_offline", "policies": []}
	var res := hub_client.fetch_hub_anthro_policies()
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


func load_hub_anthro_policy(policy_id: String, auto_select: bool = true) -> Dictionary:
	if hub_client == null:
		return {"ok": false, "reason": "hub_offline", "error": "hub_offline", "policy_id": policy_id}
	var res := hub_client.load_hub_anthro_policy(policy_id, auto_select)
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()
	return res


static func is_valid_local_slot_id(slot_id: String) -> bool:
	return VALID_LOCAL_SAVE_SLOTS.has(slot_id.strip_edges())


func _local_slot_file_path(slot_id: String) -> String:
	return "%s/%s.json" % [LOCAL_SAVE_SLOTS_DIR, slot_id]


static func _extract_local_save_meta(parsed: Dictionary) -> Dictionary:
	var sim_h := 0.0
	if parsed.get("clock", null) is Dictionary and (parsed["clock"] as Dictionary).has("sim_hours"):
		sim_h = float((parsed["clock"] as Dictionary).get("sim_hours", 0.0))
	else:
		sim_h = float(parsed.get("sim_hours", 0.0))
	var day_n := int(floor(maxf(0.0, sim_h) / 24.0)) + 1
	var cash_v := 0
	if parsed.get("economy", null) is Dictionary and (parsed["economy"] as Dictionary).has("cash_usd"):
		cash_v = int(round(float((parsed["economy"] as Dictionary).get("cash_usd", 0.0))))
	else:
		cash_v = int(round(float(parsed.get("cash_usd", 0.0))))
	var biome_s := str(parsed.get("biome_id", BiomeConfig.DEFAULT_BIOME_ID))
	var fleet_n := 0
	var exp_n := 0
	var rob_var: Variant = parsed.get("robots", null)
	if rob_var is Dictionary:
		var rob_d := rob_var as Dictionary
		if rob_d.get("robots", null) is Dictionary:
			fleet_n = (rob_d["robots"] as Dictionary).size()
		if rob_d.get("experiment_runs", null) is Array:
			exp_n = (rob_d["experiment_runs"] as Array).size()
	return {
		"schema": str(parsed.get("schema", "")),
		"day": day_n,
		"biome_id": biome_s,
		"cash_usd": cash_v,
		"fleet_count": fleet_n,
		"experiment_count": exp_n,
	}


func save_local_slot(slot_id: String) -> Dictionary:
	var clean_slot := slot_id.strip_edges()
	if not is_valid_local_slot_id(clean_slot):
		return {"ok": false, "slot_id": clean_slot, "reason": "invalid_slot", "error": "invalid_slot"}
	if sim == null:
		return {"ok": false, "slot_id": clean_slot, "reason": "sim_unavailable", "error": "sim_unavailable"}
	var raw_json := sim.serialize_save_json()
	var byte_len := raw_json.to_utf8_buffer().size()
	if byte_len <= 0 or byte_len > MAX_LOCAL_SAVE_SLOT_BYTES:
		return {
			"ok": false,
			"slot_id": clean_slot,
			"reason": "payload_too_large",
			"error": "Save payload exceeds 4 MiB local slot cap",
		}
	if OS.has_feature("web"):
		var win := JavaScriptBridge.get_interface("window")
		if win == null or win.__LIVING_SETTLEMENT_SAVES__ == null:
			return {"ok": false, "slot_id": clean_slot, "reason": "storage_unavailable", "error": "storage_unavailable"}
		var ret_str := str(win.__LIVING_SETTLEMENT_SAVES__.saveSlotJson(clean_slot, raw_json))
		var parsed_ret: Variant = JSON.parse_string(ret_str)
		if parsed_ret is Dictionary:
			if hud != null:
				hud.refresh_local_save_slots()
			return parsed_ret as Dictionary
		return {"ok": false, "slot_id": clean_slot, "reason": "storage_error", "error": "storage_error"}

	var abs_dir := ProjectSettings.globalize_path(LOCAL_SAVE_SLOTS_DIR)
	var mk_err := DirAccess.make_dir_recursive_absolute(abs_dir)
	if mk_err != OK and not DirAccess.dir_exists_absolute(abs_dir):
		return {"ok": false, "slot_id": clean_slot, "reason": "storage_unavailable", "error": "Unable to create save_slots dir"}
	var slot_path := _local_slot_file_path(clean_slot)
	var fh := FileAccess.open(slot_path, FileAccess.WRITE)
	if fh == null:
		return {"ok": false, "slot_id": clean_slot, "reason": "storage_write_failed", "error": "Unable to write local slot"}
	fh.store_string(raw_json)
	fh.close()
	var parsed_save: Variant = JSON.parse_string(raw_json)
	var meta: Dictionary = _extract_local_save_meta(parsed_save as Dictionary) if parsed_save is Dictionary else {}
	if hud != null:
		hud.refresh_local_save_slots()
	return {
		"ok": true,
		"slot_id": clean_slot,
		"saved_at": Time.get_datetime_string_from_system(true) + "Z",
		"bytes": byte_len,
		"meta": meta,
		"reason": "",
		"error": "",
	}


func _read_native_local_slot_bounded(slot_id: String) -> Dictionary:
	var slot_path := _local_slot_file_path(slot_id)
	if not FileAccess.file_exists(slot_path):
		return {"ok": false, "slot_id": slot_id, "reason": "slot_empty", "error": "slot_empty", "json_text": "", "bytes": 0}
	var fh := FileAccess.open(slot_path, FileAccess.READ)
	if fh == null:
		return {"ok": false, "slot_id": slot_id, "reason": "storage_unavailable", "error": "Unable to read local slot", "json_text": "", "bytes": 0}
	var file_len := fh.get_length()
	if file_len <= 0:
		fh.close()
		return {"ok": false, "slot_id": slot_id, "reason": "slot_empty", "error": "slot_empty", "json_text": "", "bytes": 0}
	if file_len > MAX_LOCAL_SAVE_SLOT_BYTES:
		fh.close()
		return {"ok": false, "slot_id": slot_id, "reason": "payload_too_large", "error": "payload_too_large", "json_text": "", "bytes": int(file_len)}
	var text := fh.get_as_text()
	fh.close()
	return {"ok": true, "slot_id": slot_id, "reason": "", "error": "", "json_text": text, "bytes": int(file_len)}


func get_local_slot_json(slot_id: String) -> Dictionary:
	var clean_slot := slot_id.strip_edges()
	if not is_valid_local_slot_id(clean_slot):
		return {"ok": false, "slot_id": clean_slot, "reason": "invalid_slot", "error": "invalid_slot", "json_text": ""}
	if OS.has_feature("web"):
		var win := JavaScriptBridge.get_interface("window")
		if win == null or win.__LIVING_SETTLEMENT_SAVES__ == null:
			return {"ok": false, "slot_id": clean_slot, "reason": "storage_unavailable", "error": "storage_unavailable", "json_text": ""}
		var ret_str := str(win.__LIVING_SETTLEMENT_SAVES__.loadSlotJson(clean_slot))
		var parsed_ret: Variant = JSON.parse_string(ret_str)
		if parsed_ret is Dictionary:
			return parsed_ret as Dictionary
		return {"ok": false, "slot_id": clean_slot, "reason": "storage_error", "error": "storage_error", "json_text": ""}
	var read_res := _read_native_local_slot_bounded(clean_slot)
	if not bool(read_res.get("ok", false)):
		return read_res
	var raw_text := str(read_res.get("json_text", ""))
	var parser := JSON.new()
	if parser.parse(raw_text) != OK or not (parser.data is Dictionary):
		return {"ok": false, "slot_id": clean_slot, "reason": "corrupt_slot", "error": "corrupt_slot", "json_text": ""}
	return {
		"ok": true,
		"slot_id": clean_slot,
		"bytes": int(read_res.get("bytes", raw_text.to_utf8_buffer().size())),
		"meta": _extract_local_save_meta(parser.data as Dictionary),
		"json_text": raw_text,
		"reason": "",
		"error": "",
	}


func load_local_slot(slot_id: String) -> Dictionary:
	var clean_slot := slot_id.strip_edges()
	if not is_valid_local_slot_id(clean_slot):
		return {"ok": false, "slot_id": clean_slot, "reason": "invalid_slot", "error": "invalid_slot"}
	var raw_json := ""
	if OS.has_feature("web"):
		var win := JavaScriptBridge.get_interface("window")
		if win == null or win.__LIVING_SETTLEMENT_SAVES__ == null:
			return {"ok": false, "slot_id": clean_slot, "reason": "storage_unavailable", "error": "storage_unavailable"}
		var ret_str := str(win.__LIVING_SETTLEMENT_SAVES__.loadSlotJson(clean_slot))
		var parsed_ret: Variant = JSON.parse_string(ret_str)
		if not (parsed_ret is Dictionary):
			return {"ok": false, "slot_id": clean_slot, "reason": "storage_error", "error": "storage_error"}
		var rd := parsed_ret as Dictionary
		if not bool(rd.get("ok", false)):
			return rd
		raw_json = str(rd.get("json_text", ""))
	else:
		var read_res := _read_native_local_slot_bounded(clean_slot)
		if not bool(read_res.get("ok", false)):
			return {
				"ok": false,
				"slot_id": clean_slot,
				"reason": str(read_res.get("reason", "slot_empty")),
				"error": str(read_res.get("error", "slot_empty")),
			}
		raw_json = str(read_res.get("json_text", ""))

	if raw_json.is_empty():
		return {"ok": false, "slot_id": clean_slot, "reason": "slot_empty", "error": "slot_empty"}
	if raw_json.to_utf8_buffer().size() > MAX_LOCAL_SAVE_SLOT_BYTES:
		return {"ok": false, "slot_id": clean_slot, "reason": "payload_too_large", "error": "payload_too_large"}

	var res := load_save_json(raw_json)
	if not bool(res.get("ok", false)):
		return {
			"ok": false,
			"slot_id": clean_slot,
			"reason": "invalid_save",
			"error": str(res.get("error", "invalid_save")),
		}
	if hud != null:
		hud.refresh_local_save_slots()
	return {
		"ok": true,
		"slot_id": clean_slot,
		"day": (sim.clock.day_index + 1) if sim != null else 1,
		"cash_usd": sim.economy.cash_usd if sim != null else 0.0,
		"fleet_count": sim.robots.robots.size() if (sim != null and sim.robots != null) else 0,
		"reason": "",
		"error": "",
	}


func list_local_slots() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if OS.has_feature("web"):
		var win := JavaScriptBridge.get_interface("window")
		if win != null and win.__LIVING_SETTLEMENT_SAVES__ != null:
			var ret_str := str(win.__LIVING_SETTLEMENT_SAVES__.listSlotsJson())
			var parsed_ret: Variant = JSON.parse_string(ret_str)
			if parsed_ret is Dictionary and (parsed_ret as Dictionary).get("slots", null) is Array:
				for item in ((parsed_ret as Dictionary)["slots"] as Array):
					if item is Dictionary:
						out.append((item as Dictionary).duplicate(true))
				return out
		return out

	for sid in VALID_LOCAL_SAVE_SLOTS:
		var slot_path := _local_slot_file_path(sid)
		var read_res := _read_native_local_slot_bounded(sid)
		if not bool(read_res.get("ok", false)):
			var err_code := str(read_res.get("reason", ""))
			out.append({
				"slot_id": sid,
				"occupied": false,
				"saved_at": "",
				"bytes": int(read_res.get("bytes", 0)),
				"meta": null,
				"error": "" if err_code == "slot_empty" else err_code,
			})
			continue
		var raw_text := str(read_res.get("json_text", ""))
		var parser := JSON.new()
		if parser.parse(raw_text) != OK or not (parser.data is Dictionary):
			out.append({
				"slot_id": sid,
				"occupied": false,
				"saved_at": "",
				"bytes": int(read_res.get("bytes", 0)),
				"meta": null,
				"error": "corrupt_slot",
			})
			continue
		var mtime := FileAccess.get_modified_time(slot_path)
		var saved_at := Time.get_datetime_string_from_unix_time(mtime) + "Z" if mtime > 0 else ""
		out.append({
			"slot_id": sid,
			"occupied": true,
			"saved_at": saved_at,
			"bytes": int(read_res.get("bytes", 0)),
			"meta": _extract_local_save_meta(parser.data as Dictionary),
			"error": "",
		})
	return out


func delete_local_slot(slot_id: String) -> Dictionary:
	var clean_slot := slot_id.strip_edges()
	if not is_valid_local_slot_id(clean_slot):
		return {"ok": false, "slot_id": clean_slot, "reason": "invalid_slot", "error": "invalid_slot"}
	if OS.has_feature("web"):
		var win := JavaScriptBridge.get_interface("window")
		if win == null or win.__LIVING_SETTLEMENT_SAVES__ == null:
			return {"ok": false, "slot_id": clean_slot, "reason": "storage_unavailable", "error": "storage_unavailable"}
		var ret_str := str(win.__LIVING_SETTLEMENT_SAVES__.deleteSlotJson(clean_slot))
		var parsed_ret: Variant = JSON.parse_string(ret_str)
		if hud != null:
			hud.refresh_local_save_slots()
		if parsed_ret is Dictionary:
			return parsed_ret as Dictionary
		return {"ok": false, "slot_id": clean_slot, "reason": "storage_error", "error": "storage_error"}

	var slot_path := _local_slot_file_path(clean_slot)
	if FileAccess.file_exists(slot_path):
		var abs_path := ProjectSettings.globalize_path(slot_path)
		var rm_err := DirAccess.remove_absolute(abs_path)
		if rm_err != OK:
			return {"ok": false, "slot_id": clean_slot, "reason": "delete_failed", "error": "Unable to delete slot"}
	if hud != null:
		hud.refresh_local_save_slots()
	return {"ok": true, "slot_id": clean_slot, "reason": "", "error": ""}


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


func _on_dialogue_response_ready(_robot_id: String, result: Dictionary) -> void:
	_last_dialogue_result = result.duplicate(true)
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_dialogue_provider_state_changed(_state: Dictionary) -> void:
	_hud_dirty = true
	_push_js_bridge_state()


func _on_mujoco_snapshot_updated(_state: Dictionary) -> void:
	if consequence_vfx != null:
		consequence_vfx.update_from_sim(0.016)
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_mujoco_backend_changed(_backend_mode: String) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_anthro_state_changed(_state: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_anthro_policies_changed(_policies: Array) -> void:
	_hud_dirty = true
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_anthro_policy_upload_completed(_result: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_connection_changed(_state: String, _role: String) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_lab_experiment_strips()
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_repos_updated(_repos: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_repo_updated(_repo_id: String, _repo_dict: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_repo_needs_attention(repo_id: String, repo_dict: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		var reason := str(repo_dict.get("reason", "needs_attention"))
		hud.show_toast("Hub Attention [%s]: %s" % [repo_id, reason], true)
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_feeds_updated(_feeds: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_anthro_model_updated(payload: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		var digest := str(payload.get("anthro_digest", "")).left(10)
		hud.show_toast("Anthro-01 live model updated (%s)" % digest, false)
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_workbench_overlay_changed(is_open: bool, _repo_id: String) -> void:
	if player != null:
		if is_open:
			player.set_ui_captures_input(true)
		elif hud == null or hud.get_active_panel().is_empty():
			player.set_ui_captures_input(false)
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_save_sync_completed(slot: String, ok: bool, info: Dictionary) -> void:
	if ok and hud != null:
		var ver := int(info.get("version", 0))
		hud.show_toast("Synced save '%s' to Local Hub (v%d)." % [slot, ver], false)
	_hud_dirty = true
	_push_js_bridge_state()


func _on_hub_lab_experiment_updated(_lab_key: String, _exp_state: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_lab_experiment_strips()
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hud_save_experiment_artifact_requested(lab_key: String, payload_json: String) -> void:
	var fname := ""
	if hud != null:
		fname = str(hud._last_requested_artifact_filename).strip_edges()
		if fname.is_empty():
			var built: Dictionary = hud.build_lab_artifact_payload(lab_key)
			fname = str(built.get("filename", "settlement_run.json"))
	else:
		fname = "settlement_run.json"
	var res := save_experiment_artifact(lab_key, fname, payload_json, true)
	if hud != null:
		hud._last_artifact_dispatch_result = res.duplicate(true)


func _on_hud_promote_run_direction_requested(lab_key: String, bundle_json: String) -> void:
	var clean_lab := lab_key.strip_edges().to_lower()
	if clean_lab.is_empty():
		clean_lab = "workshop_experiments"
	var res: Dictionary = {}
	if hub_client == null:
		res = {"ok": false, "reason": "hub_offline", "error": "hub_offline", "lab_key": clean_lab}
	else:
		res = hub_client.promote_contribution(clean_lab, bundle_json, true)
	if hud != null:
		hud._last_promotion_dispatch_result = res.duplicate(true)
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_sync_status_updated(_status: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_contribution_promoted(lab_key: String, result: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		if bool(result.get("ok", false)):
			var rel := str(result.get("relpath", result.get("contribution_id", "contribution")))
			var sha := str(result.get("commit_sha", "")).left(8)
			var sha_note := (" [%s]" % sha) if not sha.is_empty() else ""
			hud.show_toast("Promoted %s onto settlement-sim/live%s." % [rel, sha_note], false)
		else:
			var err_txt := str(result.get("error", result.get("reason", "promotion_failed")))
			hud.show_toast("Promotion failed (%s): %s" % [lab_key, err_txt], true)
		hud.refresh_lab_experiment_strips()
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_artifact_saved(lab_key: String, result: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		if bool(result.get("ok", false)):
			var rel := str(result.get("relpath", result.get("filename", "artifact")))
			var sha := str(result.get("commit_sha", "")).left(8)
			var sha_note := (" [%s]" % sha) if not sha.is_empty() else ""
			hud.show_toast("Saved live artifact to %s%s." % [rel, sha_note], false)
		else:
			var err_txt := str(result.get("error", result.get("reason", "artifact_save_failed")))
			hud.show_toast("Live artifact save failed (%s): %s" % [lab_key, err_txt], true)
		hud.refresh_lab_experiment_strips()
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_anthro_policies_updated(_policies: Array) -> void:
	_hud_dirty = true
	if hud != null:
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()


func _on_hub_policy_load_failed(policy_id: String, result: Dictionary) -> void:
	_hud_dirty = true
	if hud != null:
		var err_txt := str(result.get("error", result.get("reason", "policy_load_failed")))
		hud.show_toast("Hub RL policy '%s' failed: %s" % [policy_id, err_txt], true)
		hud.sync_motor_lab_controls_from_bridge()
		hud.refresh_hud()
	_push_js_bridge_state()


func _build_bridge_soft_contact_state() -> Dictionary:
	var raw := get_soft_contact_state()
	var out := raw.duplicate(true)
	out["workerStarted"] = bool(raw.get("worker_started", false))
	out["backend"] = str(raw.get("backend", "analytical_soft_contact"))
	out["backendMode"] = str(raw.get("backend_mode", "analytical_soft_contact"))
	out["controlMode"] = str(raw.get("control_mode", "manual_baseline"))
	out["policyLoaded"] = bool(raw.get("policy_loaded", false))
	out["policyId"] = str(raw.get("policy_id", ""))
	out["policyError"] = str(raw.get("policy_error", ""))
	out["policyProvenance"] = raw.get("policy_provenance", {})
	out.erase("policy_provenance")
	out["benchId"] = str(raw.get("bench_id", "bioprint_gripper_bench"))
	out["activeBenchId"] = str(raw.get("active_bench_id", "bioprint_gripper_bench"))
	out["benchTitle"] = str(raw.get("bench_title", ""))
	out["anchorZone"] = str(raw.get("anchor_zone", "bioprinting_lab"))
	out["ncon"] = int(raw.get("ncon", 0))
	out["activeContacts"] = int(raw.get("active_contacts", 0))
	out["contactForceN"] = float(raw.get("contact_force_n", 0.0))
	out["peakForceN"] = float(raw.get("peak_force_n", 0.0))
	out["indentationMm"] = float(raw.get("indentation_mm", 0.0))
	out["compressionMm"] = float(raw.get("compression_mm", 0.0))
	out["contactPressureKpa"] = float(raw.get("contact_pressure_kpa", 0.0))
	out["slipDetected"] = bool(raw.get("slip_detected", false))
	out["faultActive"] = bool(raw.get("fault_active", false))
	out["faultReason"] = str(raw.get("fault_reason", ""))
	out["hazardTriggered"] = bool(raw.get("hazard_triggered", false))
	out["hazardId"] = str(raw.get("hazard_id", ""))
	out["hazardLabel"] = str(raw.get("hazard_label", ""))
	out["hazardThresholdN"] = float(raw.get("hazard_threshold_n", 12.0))
	out["targetForceN"] = float(raw.get("target_force_n", 6.0))
	out["commandPositionMm"] = float(raw.get("command_position_mm", 0.0))
	out["actuatorSpeed"] = float(raw.get("actuator_speed", 0.5))
	out["padCompliance"] = float(raw.get("pad_compliance", 1.0))
	out["simTimeS"] = float(raw.get("sim_time_s", 0.0))
	out["stepCount"] = int(raw.get("step_count", 0))
	out["passedTrials"] = int(raw.get("passed_trials", 0))
	out["faultedTrials"] = int(raw.get("faulted_trials", 0))
	out["running"] = bool(raw.get("running", false))
	out["qpos"] = raw.get("qpos", [])
	out["mujocoVersion"] = str(raw.get("mujoco_version", "4.1.0"))
	out["sidecarUrl"] = str(raw.get("sidecar_url", SoftContactSolverAdapter.DEFAULT_SIDECAR_URL))
	out["statusMessage"] = str(raw.get("status_message", ""))
	return out


func _build_bridge_biome_state() -> Dictionary:
	var cfg := sim.get_biome_config() if sim != null else BiomeConfig.get_biome(BiomeConfig.DEFAULT_BIOME_ID)
	var out := cfg.duplicate(true)
	out["id"] = str(cfg.get("id", BiomeConfig.DEFAULT_BIOME_ID))
	out["title"] = str(cfg.get("title", ""))
	out["shortLabel"] = str(cfg.get("short_label", ""))
	out["gravityMS2"] = float(cfg.get("gravity_m_s2", 9.81))
	out["gravityScale"] = float(cfg.get("gravity_scale", 1.0))
	out["exteriorPressureKpa"] = float(cfg.get("exterior_pressure_kpa", 101.3))
	out["pressurizedHabitat"] = bool(cfg.get("pressurized_habitat", false))
	out["sinkTempK"] = float(cfg.get("sink_temp_k", 295.0))
	out["radiatorFluxWPerM2"] = float(cfg.get("radiator_flux_w_per_m2", 0.0))
	out["fissionNominalKwe"] = float(cfg.get("fission_nominal_kwe", 0.0))
	out["batteryBufferKwh"] = float(cfg.get("battery_buffer_kwh", 140.0))
	out["solarMultiplier"] = float(cfg.get("solar_multiplier", 1.0))
	out["surfaceTitle"] = str(cfg.get("surface_title", ""))
	out["offworldRigVisible"] = (
		world_builder != null
		and world_builder.offworld_surface_rig != null
		and world_builder.offworld_surface_rig.visible
	)
	return out


func _build_bridge_eclss_state() -> Dictionary:
	var raw := sim.offworld_eclss.get_state_summary() if (sim != null and sim.offworld_eclss != null) else {}
	var out := raw.duplicate(true)
	out["biomeId"] = str(raw.get("biome_id", BiomeConfig.DEFAULT_BIOME_ID))
	out["pressurizedHabitat"] = bool(raw.get("pressurized_habitat", false))
	out["exteriorPressureKpa"] = float(raw.get("exterior_pressure_kpa", 101.3))
	out["sinkTempK"] = float(raw.get("sink_temp_k", 295.0))
	out["radiatorFluxWPerM2"] = float(raw.get("radiator_flux_w_per_m2", 0.0))
	out["architectureId"] = str(raw.get("architecture_id", "oga_sabatier_baseline"))
	out["architectureMaxO2RecoveryPct"] = float(raw.get("architecture_max_o2_recovery_pct", 50.0))
	out["crewCount"] = int(raw.get("crew_count", 2))
	out["targetO2RecoveryPct"] = float(raw.get("target_o2_recovery_pct", 50.0))
	out["alphaCh4H2Recovery"] = float(raw.get("alpha_ch4_h2_recovery", 0.0))
	out["effectiveO2RecoveryPct"] = float(raw.get("effective_o2_recovery_pct", 50.0))
	out["o2TankKg"] = float(raw.get("o2_tank_kg", 200.0))
	out["o2TankCapacityKg"] = float(raw.get("o2_tank_capacity_kg", 200.0))
	out["o2NetDrawdownKgDay"] = float(raw.get("o2_net_drawdown_kg_day", 0.0))
	out["o2EnduranceDays"] = float(raw.get("o2_endurance_days", 999.0))
	out["solidCarbonKg"] = float(raw.get("solid_carbon_kg", 0.0))
	out["solidCarbonRateKgDay"] = float(raw.get("solid_carbon_rate_kg_day", 0.0))
	out["carbonCartridgeMassKg"] = float(raw.get("carbon_cartridge_mass_kg", 0.0))
	out["cabinPressureKpa"] = float(raw.get("cabin_pressure_kpa", 101.3))
	out["cabinO2Pct"] = float(raw.get("cabin_o2_pct", 20.9))
	out["cabinCo2Ppm"] = float(raw.get("cabin_co2_ppm", 460.0))
	out["co2ScrubberPowerKw"] = float(raw.get("co2_scrubber_power_kw", 1.6))
	out["ventValveOpen"] = bool(raw.get("vent_valve_open", false))
	out["fissionEnabled"] = bool(raw.get("fission_enabled", false))
	out["fissionTargetKwe"] = float(raw.get("fission_target_kwe", 0.0))
	out["fissionOutputKwe"] = float(raw.get("fission_output_kwe", 0.0))
	out["scramTestActive"] = bool(raw.get("scram_test_active", false))
	out["radiatorAreaM2"] = float(raw.get("radiator_area_m2", 95.0))
	out["radiatorRequiredM2"] = float(raw.get("radiator_required_m2", 0.0))
	out["thermalLoadKw"] = float(raw.get("thermal_load_kw", 0.0))
	out["radiatorMarginPct"] = float(raw.get("radiator_margin_pct", 100.0))
	out["eclssPowerKw"] = float(raw.get("eclss_power_kw", 0.0))
	out["stormShelterActive"] = bool(raw.get("storm_shelter_active", false))
	out["radiationRateMsvH"] = float(raw.get("radiation_rate_msv_h", 0.0))
	out["radiationEventDoseMsv"] = float(raw.get("radiation_event_dose_msv", 0.0))
	return out


func _build_bridge_dialogue_provider_state() -> Dictionary:
	var raw: Dictionary = {}
	if dialogue_bridge != null:
		raw = dialogue_bridge.get_state()
	elif voice_bridge != null:
		raw = voice_bridge.get_settings()
	var out := raw.duplicate(true)
	out["providerMode"] = str(raw.get("provider_mode", DialogueBridge.DEFAULT_PROVIDER_MODE))
	out["llmModel"] = str(raw.get("llm_model", DialogueBridge.DEFAULT_LLM_MODEL))
	out["localEndpointUrl"] = str(raw.get("local_endpoint_url", VoiceBridge.DEFAULT_LOCAL_ENDPOINT_URL))
	out["workerStarted"] = bool(raw.get("worker_started", false))
	out["webgpuSupported"] = bool(raw.get("webgpu_supported", false))
	out["browserAiSupported"] = bool(raw.get("browser_ai_supported", false))
	out["webWorkerFailed"] = bool(raw.get("web_worker_failed", false))
	out["activeBackendLabel"] = str(raw.get("active_backend_label", "Offline Deterministic"))
	out["lastProviderUsed"] = str(raw.get("last_provider_used", DialogueBridge.DEFAULT_PROVIDER_MODE))
	out["lastLatencyMs"] = float(raw.get("last_latency_ms", 0.0))
	out["requestInFlight"] = bool(raw.get("request_in_flight", false))
	out["totalRequests"] = int(raw.get("total_requests", 0))
	out["fallbackCount"] = int(raw.get("fallback_count", 0))
	out["activeRobotId"] = str(raw.get("active_robot_id", DialogueBridge.DEFAULT_ROBOT_ID))
	out["autoSubmitStt"] = bool(raw.get("auto_submit_stt", true))
	out["lastDialogueResult"] = _last_dialogue_result.duplicate(true) if not _last_dialogue_result.is_empty() else null
	out["sttEnabled"] = bool(raw.get("stt_enabled", voice_bridge.stt_enabled if voice_bridge != null else false))
	out["ttsEnabled"] = bool(raw.get("tts_enabled", voice_bridge.tts_enabled if voice_bridge != null else false))
	return out


func _normalize_eclss_controls_payload(raw: Variant) -> Dictionary:
	var src: Dictionary = {}
	if raw is Dictionary:
		src = raw as Dictionary
	elif typeof(raw) == TYPE_STRING:
		var txt := str(raw).strip_edges()
		if not txt.is_empty():
			var parsed: Variant = JSON.parse_string(txt)
			if parsed is Dictionary:
				src = parsed as Dictionary
			else:
				return {"ok": false, "error": "invalid_controls_json"}
		else:
			return {"ok": false, "error": "empty_controls_payload"}
	else:
		return {"ok": false, "error": "controls payload must be a Dictionary or JSON String"}

	var key_map := {
		"architectureId": "architecture_id",
		"targetO2RecoveryPct": "target_o2_recovery_pct",
		"fissionTargetKwe": "fission_target_kwe",
		"fissionEnabled": "fission_enabled",
		"radiatorAreaM2": "radiator_area_m2",
		"co2ScrubberPowerKw": "co2_scrubber_power_kw",
		"scramTestActive": "scram_test_active",
		"ventValveOpen": "vent_valve_open",
		"stormShelterActive": "storm_shelter_active",
		"crewCount": "crew_count",
	}
	var out: Dictionary = {}
	for k in src.keys():
		var ks := str(k)
		var canonical := str(key_map.get(ks, ks))
		out[canonical] = src[k]
	return {"ok": true, "controls": out}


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
	var robot_coverings_out: Dictionary = {}
	var robot_opacities_out: Dictionary = {}
	var robot_tasks_out: Dictionary = {}
	var robot_auto_assign_out: Dictionary = {}
	var robot_pigments_out: Dictionary = {}
	if sim != null:
		for rid in sim.robots.get_robot_ids():
			var r := sim.robots.get_robot(rid)
			var parts: Dictionary = {}
			if r.get("installed_parts", null) is Dictionary:
				parts = (r["installed_parts"] as Dictionary).duplicate(true)
			var cov := sim.robots.get_robot_covering(rid)
			var cov_op := sim.robots.get_robot_covering_opacity(rid)
			var atask := str(r.get("assigned_task", "idle"))
			var auto_a := bool(r.get("auto_assign", true))
			var iris_p := str(r.get("iris_pigment", RobotFleetSim.DEFAULT_IRIS_PIGMENT))
			var hair_p := str(r.get("hair_pigment", RobotFleetSim.DEFAULT_HAIR_PIGMENT))
			var sm: Variant = r.get("skin_metrics", {})
			robot_coverings_out[rid] = cov
			robot_opacities_out[rid] = cov_op
			robot_tasks_out[rid] = atask
			robot_auto_assign_out[rid] = auto_a
			robot_pigments_out[rid] = {
				"iris_pigment": iris_p,
				"hair_pigment": hair_p,
			}
			robot_states_out[rid] = {
				"name": str(r.get("name", rid)),
				"zone": str(r.get("zone", "")),
				"current_task": str(r.get("current_task", "idle")),
				"assigned_task": atask,
				"auto_assign": auto_a,
				"task_progress": float(r.get("task_progress", 0.0)),
				"iris_pigment": iris_p,
				"hair_pigment": hair_p,
				"thermal_throttle": bool(r.get("thermal_throttle", false)),
				"state": str(r.get("state", "idle")),
				"battery_wh": float(r.get("battery_wh", 0.0)),
				"path_blocked": bool(r.get("path_blocked", false)),
				"installed_parts": parts,
				"covering": cov,
				"covering_opacity": cov_op,
				"archetype": str(r.get("archetype", "standard_anthro")),
				"role_focus": str(r.get("role_focus", "general")),
				"fabricated": bool(r.get("fabricated", false)),
				"skin_metrics": (sm as Dictionary).duplicate(true) if sm is Dictionary else {},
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

	var anthro_st := get_anthro_state()
	var hub_snap := get_hub_snapshot()

	return {
		"ready": is_ready,
		"cameraMode": player.camera_mode if player != null else "third_person",
		"cashUsd": sim.economy.cash_usd if sim != null else 0.0,
		"batterySocKwh": sim.power_water.battery_soc_kwh if sim != null else 0.0,
		"cropHealthPct": sim.hydro.crop_health_pct if sim != null else 100.0,
		"activeHazards": active_hazards_out,
		"robotStates": robot_states_out,
		"robotCoverings": robot_coverings_out,
		"robotCoveringOpacities": robot_opacities_out,
		"robotTasks": robot_tasks_out,
		"robotAutoAssign": robot_auto_assign_out,
		"robotPigments": robot_pigments_out,
		"experimentRunCount": sim.robots.experiment_runs.size() if sim != null else 0,
		"coveringInventory": sim.robots.covering_inventory.duplicate(true) if sim != null else {},
		"fleetSummary": get_fleet_summary(),
		"anthroViewMode": anthro_view_mode,
		"anthroLoaded": bool(anthro_st.get("anthroLoaded", false)),
		"anthroMode": str(anthro_st.get("anthroMode", "kinematic_preview")),
		"anthroWrapPoints": int(anthro_st.get("anthroWrapPoints", 0)),
		"anthroPolicy": str(anthro_st.get("anthroPolicy", "manual")),
		"anthroRealtimeRatio": float(anthro_st.get("anthroRealtimeRatio", 0.0)),
		"anthroPeakForceN": float(anthro_st.get("anthroPeakForceN", 0.0)),
		"anthroAllFinite": bool(anthro_st.get("anthroAllFinite", true)),
		"motorLabOpen": bool(anthro_st.get("motorLabOpen", false)),
		"motorLabPolicies": get_motor_lab_policies(),
		"anthroState": anthro_st,
		"hubState": str(hub_snap.get("connection_state", "offline_static")),
		"hubRepoCount": int(hub_snap.get("repo_count", 0)),
		"hubLiveAnchors": int(hub_snap.get("live_anchor_count", 0)),
		"workbenchOpen": bool(hub_snap.get("workbench_open", false)) or (hud != null and hud.get_active_panel() == "lab_workbench"),
		"workbenchRepoId": str(hub_snap.get("workbench_repo_id", "")),
		"buildModeActive": build_mode.active if build_mode != null else false,
		"activePanel": hud.get_active_panel() if hud != null else "",
		"activePanelTab": hud.get_active_panel_tab() if hud != null else -1,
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
		"visualAssetTier": sim.visual_asset_tier if sim != null else "tier1",
		"tier1LoadedCount": get_total_tier1_loaded_count(),
		"pbrTextureSetsApplied": world_builder.get_pbr_texture_sets_applied() if world_builder != null else 0,
		"softContactState": _build_bridge_soft_contact_state(),
		"biomeId": sim.biome_id if sim != null else BiomeConfig.DEFAULT_BIOME_ID,
		"biomeState": _build_bridge_biome_state(),
		"eclssState": _build_bridge_eclss_state(),
		"dialogueProviderState": _build_bridge_dialogue_provider_state(),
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
			var parsed := float(str(v))
			if not is_nan(parsed) and not is_inf(parsed):
				return parsed
	return fallback


func _arg_float_preserving_nonfinite(args: Array, idx: int, fallback: float) -> float:
	if idx < args.size() and args[idx] != null:
		var v: Variant = args[idx]
		var tv := typeof(v)
		if tv == TYPE_INT or tv == TYPE_FLOAT:
			return float(v)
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
		# Optional 2nd arg `tab` is honored for bio_labs, activities, and satellite_desk:
		# - PANEL_ALIASES resolve the parent panel only (e.g. "sat_desk" -> "satellite_desk"); supply `tab` to switch tabs.
		# - Omitted or whitespace-only `tab` preserves the active tab; unrecognized non-empty `tab` resets to tab 0.
		# - On satellite_desk, `"pinned"` uniquely scrolls/focuses SatDeskPinnedCard; `"research"`/`"closed_loop"` scroll to top.
		# - getState().activePanelTab reports the 0-based active tab index, or -1 for non-tabbed/closed panels.
		"openPanel":
			var pname := _arg_str(args, 0, "")
			var ptab := _arg_str(args, 1, "").strip_edges()
			result = hud.open_panel(pname, ptab) if hud != null else false

		# On-demand cached snapshot of the 5 offline pinned-lab evidence cards & workbench sync summary
		# (omitted from 8 Hz getState() pushes to avoid steady-state bridge serialization overhead).
		"getPinnedEvidenceSummary":
			result = hud.get_pinned_evidence_summary() if hud != null else {}

		"closePanels":
			if hud != null:
				hud.close_all_panels()
			result = true

		"sendRobotCommand", "sendRobotChat":
			var rid := _arg_str(args, 0, "atlas-01")
			var cmd := _arg_str(args, 1, "status")
			if hud != null:
				result = hud.submit_chat_message(rid, cmd, "bridge")
			else:
				result = submit_robot_dialogue(rid, cmd, "bridge")

		"sendRobotDialogueAsync":
			var rid_a := _arg_str(args, 0, "atlas-01")
			var cmd_a := _arg_str(args, 1, "status")
			if hud != null:
				result = hud.submit_chat_message(rid_a, cmd_a, "bridge")
			else:
				result = submit_robot_dialogue(rid_a, cmd_a, "bridge")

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
			var seq_id := _arg_str(args, 0, "storm_3d_fl").strip_edges()
			var seq_ok := start_weather_sequence(seq_id)
			var seq_res: Dictionary = {
				"ok": seq_ok,
				"active_sequence_id": sim.weather.active_sequence_id if sim != null else "",
				"regime": sim.weather.regime if sim != null else "clear",
			}
			if not seq_ok and sim != null:
				if not sim.weather.get_available_sequences().has(seq_id):
					seq_res["error"] = "unknown_sequence"
				elif not sim.is_weather_sequence_allowed(seq_id):
					seq_res["error"] = "incompatible_biome"
					seq_res["biome_id"] = sim.biome_id
					seq_res["required_biome"] = sim.weather.get_required_biome(seq_id)
				else:
					seq_res["error"] = "sequence_start_failed"
			result = seq_res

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

		"setVisualAssetTier":
			var vtier := _arg_str(args, 0, "tier1")
			result = set_visual_asset_tier(vtier)

		"setRobotCovering", "equipRobotCovering":
			var cov_rid := _arg_str(args, 0, "atlas-01")
			var cov_val := _arg_str(args, 1, "none")
			result = set_robot_covering(cov_rid, cov_val)

		"setCoveringOpacity":
			var op_rid := _arg_str(args, 0, "atlas-01")
			var op_val := _arg_float_preserving_nonfinite(args, 1, NAN)
			result = set_robot_covering_opacity(op_rid, op_val)

		"fabricateCovering":
			var fab_cov_id := _arg_str(args, 0, "")
			result = fabricate_covering(fab_cov_id)

		"fabricateHumanoid":
			var fh_name := _arg_str(args, 0, "")
			var fh_arch := _arg_str(args, 1, "standard_anthro")
			var fh_role := _arg_str(args, 2, "general")
			result = fabricate_humanoid(fh_name, fh_arch, fh_role)

		"decommissionHumanoid":
			var dec_rid := _arg_str(args, 0, "")
			result = decommission_humanoid(dec_rid)

		"getFleetSummary":
			result = get_fleet_summary()

		"startAnthroSkinPrint":
			result = start_anthro_skin_print()

		"setRobotTask":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or str(args[0]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_robot_id"}
			elif args.size() < 2 or args[1] == null or typeof(args[1]) != TYPE_STRING or str(args[1]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_task"}
			elif args.size() >= 3 and (args[2] == null or typeof(args[2]) != TYPE_BOOL):
				result = {"ok": false, "reason": "invalid_disable_auto"}
			else:
				var task_disable_auto := bool(args[2]) if args.size() >= 3 else false
				result = set_robot_task(str(args[0]).strip_edges(), str(args[1]).strip_edges(), task_disable_auto)

		"setRobotAutoAssign":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or str(args[0]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_robot_id"}
			elif args.size() < 2 or args[1] == null or typeof(args[1]) != TYPE_BOOL:
				result = {"ok": false, "reason": "invalid_auto_assign"}
			else:
				result = set_robot_auto_assign(str(args[0]).strip_edges(), bool(args[1]))

		"setRobotPigments":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or str(args[0]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_robot_id"}
			elif args.size() < 2 or args[1] == null or typeof(args[1]) != TYPE_STRING or str(args[1]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_iris_pigment"}
			elif args.size() < 3 or args[2] == null or typeof(args[2]) != TYPE_STRING or str(args[2]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_hair_pigment"}
			else:
				result = set_robot_pigments(str(args[0]).strip_edges(), str(args[1]).strip_edges(), str(args[2]).strip_edges())

		"runHumanoidExperiment":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or str(args[0]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_robot_id"}
			elif args.size() < 2 or args[1] == null or typeof(args[1]) != TYPE_STRING or str(args[1]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_experiment"}
			else:
				result = run_humanoid_experiment(str(args[0]).strip_edges(), str(args[1]).strip_edges())

		"getExperimentRuns":
			if args.size() >= 1 and args[0] != null and typeof(args[0]) != TYPE_STRING:
				result = []
			else:
				var exp_filter_rid := str(args[0]).strip_edges() if (args.size() >= 1 and args[0] != null) else ""
				result = get_experiment_runs(exp_filter_rid)

		"exportExperimentRunsJson":
			if args.size() >= 1 and args[0] != null and typeof(args[0]) != TYPE_STRING:
				result = ""
			else:
				var exp_json_rid := str(args[0]).strip_edges() if (args.size() >= 1 and args[0] != null) else ""
				result = export_experiment_runs_json(exp_json_rid)

		"exportExperimentRunsCsv":
			if args.size() >= 1 and args[0] != null and typeof(args[0]) != TYPE_STRING:
				result = ""
			else:
				var exp_csv_rid := str(args[0]).strip_edges() if (args.size() >= 1 and args[0] != null) else ""
				result = export_experiment_runs_csv(exp_csv_rid)

		"setAnthroViewMode":
			var view_val := _arg_str(args, 0, "all")
			result = set_anthro_view_mode(view_val)

		"openMotorLab":
			var ml_rid := _arg_str(args, 0, "atlas-01")
			result = open_motor_lab(ml_rid)

		"closeMotorLab":
			result = close_motor_lab()

		"runMotorLabTwitch":
			var tw_grp := _arg_str(args, 0, "")
			var tw_exc := _arg_float(args, 1, -1.0)
			var tw_dur := _arg_float(args, 2, 2.0)
			result = run_motor_lab_twitch(tw_grp, tw_exc, tw_dur)

		"resetMotorLabStand":
			result = reset_motor_lab_stand()

		"setAnthroPolicy":
			var pol_id := _arg_str(args, 0, "manual")
			result = set_anthro_policy(pol_id)

		"loadUploadedPolicyJson":
			var up_pol_id := _arg_str(args, 0, "")
			var up_pol_json := _arg_str(args, 1, "")
			result = load_uploaded_policy_json(up_pol_id, up_pol_json)

		"getMotorLabPolicies":
			result = get_motor_lab_policies()

		"setAnthroMuscleGroup":
			var mg_name := _arg_str(args, 0, "")
			result = set_anthro_muscle_group(mg_name)

		"setAnthroExcitation":
			var exc_v := _arg_float(args, 0, 0.75)
			result = set_anthro_excitation(exc_v)

		"getAnthroState":
			result = get_anthro_state()

		"loadAnthroPhysics":
			result = load_anthro_physics()

		"focusAnthroCamera":
			var fc_rid := _arg_str(args, 0, "atlas-01")
			var fc_preset := _arg_str(args, 1, "full")
			result = focus_anthro_camera(fc_rid, fc_preset)

		"getShowcaseClips":
			result = get_showcase_clips()

		"playShowcaseClip":
			var sc_cid := _arg_str(args, 0, "")
			var sc_loop := _arg_bool(args, 1, true)
			result = play_showcase_clip(sc_cid, sc_loop)

		"seekShowcaseClip":
			var sc_t := _arg_float(args, 0, 0.0)
			result = seek_showcase_clip(sc_t)

		"stopShowcaseClip":
			var sc_restore := _arg_bool(args, 0, true)
			result = stop_showcase_clip(sc_restore)

		"selectSoftContactBench":
			var bid := _arg_str(args, 0, "")
			result = select_soft_contact_bench(bid)

		"setSoftContactControlMode":
			var cm := _arg_str(args, 0, "")
			result = set_soft_contact_control_mode(cm)

		"setSoftContactCommand":
			if sim != null and sim.soft_contact != null:
				var force_n := _arg_float_preserving_nonfinite(args, 0, sim.soft_contact.target_force_n)
				var speed := _arg_float_preserving_nonfinite(args, 1, -1.0)
				var comp := _arg_float_preserving_nonfinite(args, 2, -1.0)
				var pos_mm := _arg_float_preserving_nonfinite(args, 3, NAN)
				result = set_soft_contact_command(force_n, speed, comp, pos_mm)
			else:
				result = {"ok": false, "error": "soft_contact_unavailable"}

		"stepSoftContact":
			var sc_steps := _arg_int(args, 0, SOFT_CONTACT_PLAY_SUBSTEPS)
			result = step_soft_contact(sc_steps)

		"resetSoftContactBench":
			result = reset_soft_contact_bench()

		"setBiomeScenario":
			var b_id := _arg_str(args, 0, "")
			result = set_biome_scenario(b_id)

		"setEclssArchitecture":
			var a_id := _arg_str(args, 0, "")
			result = set_eclss_architecture(a_id)

		"setEclssControls":
			var raw_ctrl: Variant = args[0] if args.size() > 0 else {}
			var norm_ctrl := _normalize_eclss_controls_payload(raw_ctrl)
			if bool(norm_ctrl.get("ok", false)):
				result = set_eclss_controls(norm_ctrl["controls"] as Dictionary)
			else:
				result = norm_ctrl

		"setDialogueProvider":
			var p_mode := _arg_str(args, 0, "")
			var p_url := _arg_str(args, 1, "")
			result = set_dialogue_provider(p_mode, p_url)

		"setLlmModel":
			var m_name := _arg_str(args, 0, "")
			result = set_llm_model(m_name)

		"openLabWorkbench":
			var wb_rid := _arg_str(args, 0, "")
			result = open_lab_workbench(wb_rid)

		"closeLabWorkbench":
			result = close_lab_workbench()

		"getHubSnapshot":
			result = get_hub_snapshot()

		"dispatchLabExperiment":
			var exp_lab_key := _arg_str(args, 0, "")
			result = dispatch_lab_experiment(exp_lab_key)

		"getLabExperimentState":
			var st_lab_key := _arg_str(args, 0, "")
			result = get_lab_experiment_state(st_lab_key)

		"saveExperimentArtifact":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or str(args[0]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_lab_key", "error": "invalid_lab_key"}
			elif args.size() >= 2 and args[1] != null and typeof(args[1]) != TYPE_STRING:
				result = {"ok": false, "reason": "invalid_filename", "error": "invalid_filename"}
			elif args.size() >= 3 and args[2] != null and typeof(args[2]) != TYPE_STRING:
				result = {"ok": false, "reason": "invalid_content", "error": "invalid_content"}
			elif args.size() >= 4 and args[3] != null and typeof(args[3]) != TYPE_BOOL:
				result = {"ok": false, "reason": "invalid_auto_commit", "error": "invalid_auto_commit"}
			else:
				var art_lab := str(args[0]).strip_edges()
				var art_fname := str(args[1]).strip_edges() if (args.size() >= 2 and args[1] != null) else ""
				var art_content := str(args[2]) if (args.size() >= 3 and args[2] != null) else ""
				var art_commit := bool(args[3]) if (args.size() >= 4 and args[3] != null) else true
				result = save_experiment_artifact(art_lab, art_fname, art_content, art_commit)

		"getHubAnthroPolicies":
			result = get_hub_anthro_policies()

		"refreshHubAnthroPolicies":
			result = refresh_hub_anthro_policies()

		"loadHubAnthroPolicy":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or str(args[0]).strip_edges().is_empty():
				result = {"ok": false, "reason": "invalid_policy_id", "error": "invalid_policy_id"}
			else:
				result = load_hub_anthro_policy(str(args[0]).strip_edges(), true)

		"saveBrowserSlot":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or not is_valid_local_slot_id(str(args[0])):
				result = {"ok": false, "reason": "invalid_slot", "error": "invalid_slot"}
			else:
				result = save_local_slot(str(args[0]).strip_edges())

		"loadBrowserSlot":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or not is_valid_local_slot_id(str(args[0])):
				result = {"ok": false, "reason": "invalid_slot", "error": "invalid_slot"}
			else:
				result = load_local_slot(str(args[0]).strip_edges())

		"listBrowserSlots":
			result = list_local_slots()

		"deleteBrowserSlot":
			if args.size() < 1 or args[0] == null or typeof(args[0]) != TYPE_STRING or not is_valid_local_slot_id(str(args[0])):
				result = {"ok": false, "reason": "invalid_slot", "error": "invalid_slot"}
			else:
				result = delete_local_slot(str(args[0]).strip_edges())

		"buildPromotionBundle":
			result = build_promotion_bundle(
				_arg_str(args, 0, "workshop_experiments"),
				_arg_str(args, 1, ""),
				_arg_str(args, 2, ""),
				_arg_str(args, 3, ""),
				_arg_str(args, 4, ""),
				_arg_str(args, 5, "")
			)

		"promoteRunDirection":
			result = promote_run_direction(
				_arg_str(args, 0, "workshop_experiments"),
				_arg_str(args, 1, ""),
				_arg_str(args, 2, ""),
				_arg_str(args, 3, "local-owner"),
				_arg_str(args, 4, ""),
				_arg_str(args, 5, ""),
				_arg_bool(args, 6, true)
			)

		"exportPromotionBundle":
			result = export_promotion_bundle(
				_arg_str(args, 0, "workshop_experiments"),
				_arg_str(args, 1, ""),
				_arg_str(args, 2, ""),
				_arg_str(args, 3, ""),
				_arg_str(args, 4, ""),
				_arg_str(args, 5, "")
			)

		"setWorkbenchOverlayOpen":
			var wb_open := _arg_bool(args, 0, false)
			var wb_id := _arg_str(args, 1, "")
			result = set_workbench_overlay_open(wb_open, wb_id)

		"setPlayerPose":
			if player != null:
				var px := clampf(_arg_float(args, 0, 0.0), -36.0, 36.0)
				var py := clampf(_arg_float(args, 1, -7.9), -8.2, 12.0)
				var pz := clampf(_arg_float(args, 2, 2.0), -36.0, 36.0)
				var yaw_deg := wrapf(_arg_float(args, 3, rad_to_deg(player.rotation.y)), -180.0, 180.0)
				player.is_climbing = false
				player.is_mantling = false
				player.velocity = Vector3.ZERO
				if player.is_inside_tree():
					player.global_position = Vector3(px, py, pz)
				else:
					player.position = Vector3(px, py, pz)
				player.rotation.y = deg_to_rad(yaw_deg)
				if args.size() >= 5 and args[4] != null:
					player.set_camera_pitch_deg(_arg_float(args, 4, -8.0))
				if hud != null:
					hud.refresh_hud()
				result = {"ok": true, "position": [px, py, pz], "yaw_deg": yaw_deg}
			else:
				result = {"ok": false, "error": "player_unavailable"}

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
