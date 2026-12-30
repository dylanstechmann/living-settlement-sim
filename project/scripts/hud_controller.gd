class_name HudController
extends CanvasLayer

signal panel_changed(panel_name: String)
signal state_mutated()
signal save_experiment_artifact_requested(lab_key: String, payload_json: String)
signal promote_run_direction_requested(lab_key: String, bundle_json: String)
signal export_promotion_bundle_requested(lab_key: String, bundle_json: String)

const DEFAULT_SAVE_SLOT_PATH := "user://living_settlement_save_slot1.json"

const MODAL_PANELS: Array[String] = [
	"grow",
	"chat",
	"workshop",
	"satellite_desk",
	"gig",
	"settings",
	"bio_labs",
	"kitchen",
	"activities",
	"soft_contact",
	"biome",
	"motor_lab",
	"lab_workbench",
]

const PANEL_ALIASES := {
	"grow_console": "grow",
	"hydro": "grow",
	"hydroponics": "grow",
	"robot_chat": "chat",
	"dialogue": "chat",
	"robot_dialogue": "chat",
	"workshop_terminal": "workshop",
	"robot_workshop": "workshop",
	"sat_desk": "satellite_desk",
	"sat": "satellite_desk",
	"satellite": "satellite_desk",
	"comms": "satellite_desk",
	"gig_gate": "gig",
	"gigs": "gig",
	"surface_gig": "gig",
	"save": "settings",
	"options": "settings",
	"labs": "bio_labs",
	"bio": "bio_labs",
	"bioprinting": "bio_labs",
	"bioprint_bench": "bio_labs",
	"regen": "bio_labs",
	"regen_bench": "bio_labs",
	"womb": "bio_labs",
	"womb_bench": "bio_labs",
	"diaper": "bio_labs",
	"diaper_bench": "bio_labs",
	"bio_terminal": "bio_labs",
	"galley": "kitchen",
	"kitchen_counter": "kitchen",
	"food": "kitchen",
	"yard": "activities",
	"recreation": "activities",
	"animals": "activities",
	"animal_pen": "activities",
	"sports": "activities",
	"sports_court": "activities",
	"gym": "activities",
	"gym_rack": "activities",
	"mujoco": "soft_contact",
	"mujoco_bench": "soft_contact",
	"soft_bench": "soft_contact",
	"bench": "soft_contact",
	"focus_bench": "soft_contact",
	"eclss": "biome",
	"offworld": "biome",
	"offworld_biome": "biome",
	"biomes": "biome",
	"motor": "motor_lab",
	"motorlab": "motor_lab",
	"anthro": "motor_lab",
	"anthro_lab": "motor_lab",
	"workbench": "lab_workbench",
	"hub": "lab_workbench",
	"lab_console": "lab_workbench",
}

const WEATHER_OPTION_ITEMS: Array[Dictionary] = [
	{"kind": "regime", "id": "clear", "label": "Clear"},
	{"kind": "regime", "id": "cloudy", "label": "Cloudy"},
	{"kind": "regime", "id": "convective_storm", "label": "Storm"},
	{"kind": "regime", "id": "hurricane_squall", "label": "Squall"},
	{"kind": "sequence", "id": "storm_3d_fl", "label": "3d FL Storm"},
	{"kind": "sequence", "id": "heatwave_3d", "label": "3d Heatwave"},
	{"kind": "sequence", "id": "lunar_eclipse_24h", "label": "1d Eclipse"},
	{"kind": "sequence", "id": "mars_dust_72h", "label": "3d Mars Dust"},
	{"kind": "sequence", "id": "orbital_solar_storm_48h", "label": "2d Solar Storm"},
]

const TTS_RATE_PRESETS: Array[float] = [0.8, 1.0, 1.25, 1.5]
const TTS_RATE_LABELS: Array[String] = ["0.8x", "1.0x", "1.25x", "1.5x"]

# Palette (Bell Labs Dark-Slate Aerospace UI)
const COL_BG_DARK := Color(0.06, 0.09, 0.13, 0.92)
const COL_BG_CARD := Color(0.09, 0.13, 0.19, 0.94)
const COL_BG_INPUT := Color(0.05, 0.08, 0.12, 0.96)
const COL_BORDER := Color(0.24, 0.34, 0.46, 0.85)
const COL_TEXT := Color(0.93, 0.96, 0.99, 1.0)
const COL_MUTED := Color(0.62, 0.70, 0.78, 1.0)
const COL_EMERALD := Color(0.14, 0.78, 0.45, 1.0)
const COL_AMBER := Color(0.96, 0.65, 0.12, 1.0)
const COL_RED := Color(0.92, 0.25, 0.25, 1.0)
const COL_CYAN := Color(0.24, 0.76, 0.96, 1.0)

var sim: SettlementSim = null
var player: PlayerController = null
var build_mode: BuildModeController = null
var quality_manager: QualityManager = null
var main_ref: Node = null
var voice_bridge: VoiceBridge = null
var activity_entities: ActivityEntities3D = null
var mujoco_bridge: MuJoCoBridge = null
var dialogue_bridge: DialogueBridge = null
var anthro_bridge: AnthroBridge = null
var hub_client: HubClient = null

var active_panel: String = ""
var chat_log: Array[Dictionary] = []
var last_status_message: String = ""
var last_error_message: String = ""

var _ui_built: bool = false
var _syncing_ui: bool = false
var _selected_chat_robot: String = "atlas-01"
var _selected_workshop_robot: String = "atlas-01"
var _selected_motor_lab_robot: String = "atlas-01"
var _mobile_auto_enabled: bool = false
var _mobile_override_active: bool = false
var _dpad_state: Dictionary = {"up": false, "down": false, "left": false, "right": false}
var _climb_held: bool = false
var _chat_log_version: int = 0
var _rendered_chat_version: int = -1
var chat_transcript_render_count: int = 0

# Root containers
var _root: Control = null
var _top_stack: VBoxContainer = null
var _top_bar: PanelContainer = null
var _hazard_ticker: PanelContainer = null
var _interact_prompt: PanelContainer = null
var _workbench_prompt: PanelContainer = null
var _btn_workbench_prompt: Button = null
var _workbench_prompt_repo_id: String = ""
var _status_toast: PanelContainer = null
var _status_toast_label: Label = null
var _modal_backdrop: Control = null
var _modal_dim: ColorRect = null
var _build_bar: PanelContainer = null
var _mobile_touch_hud: Control = null
var _mobile_dpad_panel: PanelContainer = null
var _mobile_dpad_grid: GridContainer = null
var _mobile_dpad_cells: Array[Control] = []
var _mobile_dpad_buttons: Array[Button] = []
var _mobile_act_panel: PanelContainer = null
var _mobile_act_grid: GridContainer = null
var _mobile_act_buttons: Array[Button] = []
var _mobile_portrait_layout_active: bool = false
var _mobile_layout_initialized: bool = false

# Top bar controls
var _lbl_time: Label = null
var _speed_buttons: Dictionary = {}
var _weather_option: OptionButton = null
var _lbl_cash: Label = null
var _lbl_autonomy: Label = null
var _lbl_battery: Label = null
var _bar_battery: ProgressBar = null
var _lbl_water: Label = null
var _lbl_crops: Label = null
var _btn_hub_status: Button = null
var _btn_camera: Button = null
var _btn_build: Button = null
var _btn_quality_badge: Button = null
var _panel_nav_buttons: Dictionary = {}

# Hazard ticker controls
var _hazard_list_box: VBoxContainer = null
var _btn_reset_breaker: Button = null

# Interact prompt controls
var _btn_interact_prompt: Button = null

# Modal panel roots
var _modal_panels: Dictionary = {}

# Grow console controls
var _grow_temp_spin: SpinBox = null
var _grow_temp_slider: HSlider = null
var _grow_rh_spin: SpinBox = null
var _grow_rh_slider: HSlider = null
var _grow_ppfd_spin: SpinBox = null
var _grow_ppfd_slider: HSlider = null
var _grow_photo_spin: SpinBox = null
var _grow_ec_spin: SpinBox = null
var _grow_ec_slider: HSlider = null
var _grow_irrig_spin: SpinBox = null
var _grow_irrig_slider: HSlider = null
var _grow_co2_spin: SpinBox = null
var _grow_dehum_check: CheckBox = null
var _grow_breaker_bypass_check: CheckBox = null
var _grow_readout_label: RichTextLabel = null
var _grow_warnings_label: RichTextLabel = null
var _grow_reset_breaker_btn: Button = null

# Chat drawer controls
var _chat_robot_selector_box: HFlowContainer = null
var _chat_robot_buttons: Dictionary = {}
var _chat_provider_buttons: Dictionary = {}
var _chat_provider_pill: PanelContainer = null
var _chat_provider_status_label: Label = null
var _chat_telemetry_label: Label = null
var _chat_transcript: RichTextLabel = null
var _chat_input: LineEdit = null

# Voice / Keyboard controls (primary in RobotChatDrawer + mirrored in SettingsSavePanel)
var _voice_kb_btn: Button = null
var _voice_stt_chk: CheckButton = null
var _voice_mic_btn: Button = null
var _voice_tts_chk: CheckButton = null
var _voice_stop_btn: Button = null
var _voice_rate_opt: OptionButton = null
var _voice_status_label: Label = null

var _settings_voice_kb_btn: Button = null
var _settings_voice_stt_chk: CheckButton = null
var _settings_voice_mic_btn: Button = null
var _settings_voice_tts_chk: CheckButton = null
var _settings_voice_stop_btn: Button = null
var _settings_voice_rate_opt: OptionButton = null
var _settings_voice_status_label: Label = null
var _provider_mode_opt: OptionButton = null
var _provider_url_input: LineEdit = null
var _provider_model_input: LineEdit = null
var _provider_status_label: Label = null

# BioLabsPanel controls
var _bio_tabs: TabContainer = null
var _bio_wb_repo_opt: OptionButton = null
var _bio_wb_repo_ids: Array[String] = []
var _bp_press_slider: HSlider = null
var _bp_press_spin: SpinBox = null
var _bp_temp_slider: HSlider = null
var _bp_temp_spin: SpinBox = null
var _bp_uv_slider: HSlider = null
var _bp_uv_spin: SpinBox = null
var _bp_hood_chk: CheckBox = null
var _bp_readout_label: RichTextLabel = null
var _bp_warnings_label: RichTextLabel = null
var _bp_promote_btn: Button = null
var _bp_export_contrib_btn: Button = null
var _bp_promote_status_label: Label = null

var _regen_adapter_opt: OptionButton = null
var _regen_adapter_ids: Array[String] = []
var _regen_temp_slider: HSlider = null
var _regen_temp_spin: SpinBox = null
var _regen_co2_slider: HSlider = null
var _regen_co2_spin: SpinBox = null
var _regen_readout_label: RichTextLabel = null
var _regen_warnings_label: RichTextLabel = null
var _regen_promote_btn: Button = null
var _regen_export_contrib_btn: Button = null
var _regen_promote_status_label: Label = null

var _womb_red_chk: CheckBox = null
var _womb_thresh_slider: HSlider = null
var _womb_thresh_spin: SpinBox = null
var _womb_hyst_slider: HSlider = null
var _womb_hyst_spin: SpinBox = null
var _womb_temp_slider: HSlider = null
var _womb_temp_spin: SpinBox = null
var _womb_readout_label: RichTextLabel = null
var _womb_warnings_label: RichTextLabel = null

var _diaper_concept_opt: OptionButton = null
var _diaper_concept_ids: Array[String] = []
var _diaper_force_slider: HSlider = null
var _diaper_force_spin: SpinBox = null
var _diaper_dryer_slider: HSlider = null
var _diaper_dryer_spin: SpinBox = null
var _diaper_cal_chk: CheckBox = null
var _diaper_readout_label: RichTextLabel = null
var _diaper_warnings_label: RichTextLabel = null

# KitchenPanel controls
var _kitchen_fridge_chk: CheckButton = null
var _kitchen_readout_label: RichTextLabel = null
var _kitchen_warnings_label: RichTextLabel = null
var _kitchen_nutr_bar: ProgressBar = null
var _kitchen_nutr_lbl: Label = null
var _kitchen_hydr_bar: ProgressBar = null
var _kitchen_hydr_lbl: Label = null
var _kitchen_stam_bar: ProgressBar = null
var _kitchen_stam_lbl: Label = null

# ActivitiesPanel controls
var _act_tabs: TabContainer = null
var _animal_readout_labels: Dictionary = {}
var _animal_shelter_chk: CheckBox = null
var _animal_warnings_label: RichTextLabel = null
var _sport_soccer_btn: Button = null
var _sport_tennis_btn: Button = null
var _sports_readout_label: RichTextLabel = null
var _sports_power_spin: SpinBox = null
var _gym_load_slider: HSlider = null
var _gym_load_spin: SpinBox = null
var _gym_reps_spin: SpinBox = null
var _gym_readout_label: RichTextLabel = null
var _gym_warnings_label: RichTextLabel = null

# Workshop controls
var _ws_robot_selector_box: HFlowContainer = null
var _ws_robot_buttons: Dictionary = {}
var _ws_decommission_btn: Button = null
var _ws_dock_badge: Label = null
var _ws_telemetry_label: Label = null
var _ws_charge_check: CheckBox = null
var _ws_fleet_count_label: Label = null
var _ws_archetype_opt: OptionButton = null
var _ws_role_focus_opt: OptionButton = null
var _ws_custom_name_input: LineEdit = null
var _ws_fabricate_humanoid_btn: Button = null
var _ws_covering_opt: OptionButton = null
var _ws_opacity_slider: HSlider = null
var _ws_opacity_label: Label = null
var _ws_covering_stock_label: Label = null
var _ws_print_polymer_btn: Button = null
var _ws_mill_metal_btn: Button = null
var _ws_grow_skin_btn: Button = null
var _ws_anthro_view_opt: OptionButton = null
var _ws_anthro_mode_label: Label = null
var _ws_task_opt: OptionButton = null
var _ws_auto_assign_check: CheckBox = null
var _ws_covering_spec_label: Label = null
var _ws_iris_pigment_opt: OptionButton = null
var _ws_hair_pigment_opt: OptionButton = null
var _ws_pigment_hint_label: Label = null
var _ws_exp_locomotion_btn: Button = null
var _ws_exp_dexterous_btn: Button = null
var _ws_exp_thermal_btn: Button = null
var _ws_exp_vascular_btn: Button = null
var _ws_exp_copy_json_btn: Button = null
var _ws_exp_copy_csv_btn: Button = null
var _ws_exp_save_repo_btn: Button = null
var _ws_exp_promote_btn: Button = null
var _ws_exp_export_contrib_btn: Button = null
var _ws_promote_direction_opt: OptionButton = null
var _ws_promote_notes_input: LineEdit = null
var _ws_exp_log_label: RichTextLabel = null
var _ws_exp_log_cache_sig: String = ""
var _last_exported_experiments_json: String = ""
var _last_exported_experiments_csv: String = ""
var _last_exported_promotion_bundle_json: String = ""
var _last_promotion_dispatch_result: Dictionary = {}
var _ws_status_label: Label = null
var _ws_slot_current_labels: Dictionary = {}
var _ws_slot_options: Dictionary = {}
var _ws_slot_part_ids: Dictionary = {}
var _last_fleet_selector_sig: String = ""

const WS_COVERING_IDS: Array[String] = [
	"none",
	"legacy_printed_shell",
	"printed_polymer",
	"printed_metal",
	"bioprinted_skin",
]
const WS_COVERING_LABELS: Array[String] = [
	"Uncovered Endoskeleton (Default)",
	"Legacy Printed Shell",
	"3D-Printed Polymer Shell (Fabricate first)",
	"CNC-Milled Metal Armor (Fabricate first)",
	"Bioprinted Vascular Skin + Hair (Fabricate first)",
]
const WS_ARCHETYPE_LABELS := {
	"standard_anthro": "Standard Anthro",
	"compact_lab": "Compact Lab",
	"heavy_utility": "Heavy Utility",
}
const WS_ROLE_FOCUS_LABELS := {
	"general": "General",
	"maintenance": "Maintenance",
	"bioprinting_assist": "Bio Lab (Bioprinting)",
	"grow_room_tending": "Agriculture (Grow Room)",
	"drone_fabrication": "Fabrication (Drone Lab)",
	"motor_lab_subject": "Motor Lab Subject",
}
const WS_ANTHRO_VIEW_IDS: Array[String] = ["all", "bones", "muscles", "tendons"]
const WS_ANTHRO_VIEW_LABELS: Array[String] = ["All", "Bones", "Muscles", "Tendons"]
const WS_TASK_IDS: Array[String] = [
	"idle",
	"tend_crops",
	"maintain_power_water",
	"assist_bioprinting",
	"run_drone_fabrication",
	"patrol_surface_yard",
	"recharge_dock",
	"experiment_motor_lab",
]
const WS_TASK_LABELS: Array[String] = [
	"Idle / Standby",
	"Tend Hydroponic Crops",
	"Maintain Power & Water",
	"Assist Bioprinting",
	"Run Drone Fabrication",
	"Patrol Surface Yard",
	"Recharge at Dock",
	"Motor Lab Experiments",
]
const WS_IRIS_PIGMENT_IDS: Array[String] = [
	"cyan_sensor",
	"amber_hazel",
	"emerald_green",
	"sapphire_blue",
	"warm_brown",
]
const WS_IRIS_PIGMENT_LABELS: Array[String] = [
	"Cyan Optical Sensor",
	"Amber Hazel",
	"Emerald Green",
	"Sapphire Blue",
	"Warm Brown",
]
const WS_HAIR_PIGMENT_IDS: Array[String] = [
	"obsidian_black",
	"chestnut_brown",
	"auburn_copper",
	"golden_blonde",
	"silver_platinum",
]
const WS_HAIR_PIGMENT_LABELS: Array[String] = [
	"Obsidian Black",
	"Chestnut Brown",
	"Auburn Copper",
	"Golden Blonde",
	"Silver Platinum",
]

# Motor Lab controls (Anthro-01 Physics Test Stand)
var _ml_robot_selector_box: HFlowContainer = null
var _ml_robot_buttons: Dictionary = {}
var _ml_backend_pill: PanelContainer = null
var _ml_backend_label: Label = null
var _ml_group_opt: OptionButton = null
var _ml_group_ids: Array[String] = []
var _ml_exc_slider: HSlider = null
var _ml_exc_spin: SpinBox = null
var _ml_policy_opt: OptionButton = null
var _ml_policy_ids: Array[String] = []
var _ml_hub_unloaded_policy_ids: Dictionary = {}
var _last_ml_policy_sig: String = ""
var _ml_load_policy_btn: Button = null
var _ml_refresh_hub_policies_btn: Button = null
var _ml_policy_badge_panel: PanelContainer = null
var _ml_policy_badge_label: Label = null
var _ml_policy_warning_panel: PanelContainer = null
var _ml_policy_warning_label: Label = null
var _ml_policy_upload_status_label: Label = null
var _ml_policy_file_dialog: FileDialog = null
var _ml_weld_check: CheckBox = null
var _ml_twitch_btn: Button = null
var _ml_reset_btn: Button = null
var _ml_telemetry_label: Label = null
var _ml_joints_label: Label = null
var _ml_status_label: Label = null
var _ml_showcase_clip_opt: OptionButton = null
var _ml_showcase_clip_ids: Array[String] = []
var _ml_showcase_play_btn: Button = null
var _ml_showcase_stop_btn: Button = null
var _ml_showcase_scrub_slider: HSlider = null
var _ml_showcase_time_label: Label = null
var _ml_showcase_meta_label: Label = null
var _last_ml_showcase_sig: String = ""

# In-game live repo experiment strips across Bioprinting, Regen, Grow Room, and Motor Lab
var _lab_exp_buttons: Dictionary = {}
var _lab_exp_status_labels: Dictionary = {}
var _lab_artifact_buttons: Dictionary = {}

# Client-side 3-slot + autosave local save controls in SettingsSavePanel
var _local_slot_meta_labels: Dictionary = {}
var _local_slot_load_buttons: Dictionary = {}
var _local_slot_delete_buttons: Dictionary = {}
var _local_slot_download_buttons: Dictionary = {}
var _local_slot_status_label: Label = null
var _last_requested_artifact_filename: String = ""
var _last_artifact_dispatch_result: Dictionary = {}

# Lab Workbench / Hub drawer controls (Offline static hint + Native desktop workbench)
var _selected_workbench_repo_id: String = "humanoid-robotics"
var _wb_repo_opt: OptionButton = null
var _wb_repo_ids: Array[String] = []
var _wb_conn_badge: Label = null
var _wb_offline_card: PanelContainer = null
var _wb_offline_hint_label: Label = null
var _wb_offline_cmd_edit: LineEdit = null
var _wb_offline_facts_label: RichTextLabel = null
var _wb_auth_card: PanelContainer = null
var _wb_token_input: LineEdit = null
var _wb_auth_status_label: Label = null
var _wb_live_box: VBoxContainer = null
var _wb_git_status_label: RichTextLabel = null
var _wb_open_browser_btn: Button = null
var _wb_actions_box: VBoxContainer = null
var _wb_commit_summary_input: LineEdit = null
var _wb_commit_notes_input: LineEdit = null
var _wb_commit_btn: Button = null
var _wb_merge_btn: Button = null
var _wb_live_status_label: Label = null
var _wb_sync_card: PanelContainer = null
var _wb_sync_title_label: Label = null
var _wb_sync_summary_label: RichTextLabel = null
var _wb_sync_refresh_btn: Button = null
var _wb_open_sync_tab_btn: Button = null
var _wb_last_actions_sig: String = ""
var _pinned_card_labels: Dictionary = {}
var _pinned_evidence_cache: Dictionary = {}
var _pinned_evidence_dirty: bool = true

# Satellite Desk controls
var _sat_status_badge: Label = null
var _sat_metrics_label: Label = null
var _sat_pay_bill_btn: Button = null
var _sat_tabs: TabContainer = null
var _sat_ms_scroll: ScrollContainer = null
var _sat_pinned_card: PanelContainer = null
var _sat_storm_banner: Label = null
var _sat_status_label: Label = null
var _sat_consumable_stock_labels: Dictionary = {}
var _sat_consumable_eta_labels: Dictionary = {}
var _sat_pending_box: VBoxContainer = null
var _sat_milestone_buttons: Dictionary = {}
var _sat_milestone_status_labels: Dictionary = {}

# Gig modal controls
var _gig_stealth_bar: ProgressBar = null
var _gig_stealth_label: Label = null
var _gig_status_label: Label = null

# Build bar controls
var _build_item_buttons: Dictionary = {}
var _build_snap_btn: Button = null
var _build_preview_label: RichTextLabel = null

# Settings / Save controls
var _settings_quality_buttons: Dictionary = {}
var _visual_tier1_btn: Button = null
var _visual_tier0_btn: Button = null
var _visual_tier_status_label: Label = null
var _sc_sidecar_url_input: LineEdit = null
var _sc_sidecar_status_label: Label = null
var _save_json_text: TextEdit = null
var _save_status_label: Label = null

# Soft-Contact Focus Bench controls (MuJoCo 4.1.0)
var _sc_backend_pill: PanelContainer = null
var _sc_backend_label: Label = null
var _sc_bench_buttons: Dictionary = {}
var _sc_bench_info_label: Label = null
var _sc_mode_buttons: Dictionary = {}
var _sc_mode_button_group: ButtonGroup = null
var _sc_mode_cache_sig: String = ""
var _sc_last_rendered_mode: String = ""
var _sc_last_rendered_pol_avail: bool = true
var _sc_policy_provenance_label: Label = null
var _sc_force_slider: HSlider = null
var _sc_force_spin: SpinBox = null
var _sc_speed_slider: HSlider = null
var _sc_speed_spin: SpinBox = null
var _sc_compliance_slider: HSlider = null
var _sc_compliance_spin: SpinBox = null
var _sc_play_pause_btn: Button = null
var _sc_hazard_banner: PanelContainer = null
var _sc_hazard_label: Label = null
var _sc_force_readout_label: Label = null
var _sc_force_bar: ProgressBar = null
var _sc_pressure_readout_label: Label = null
var _sc_pressure_bar: ProgressBar = null
var _sc_indent_readout_label: Label = null
var _sc_indent_bar: ProgressBar = null
var _sc_telemetry_label: Label = null
var _sc_qpos_label: Label = null

# Off-World Biome & ECLSS Console controls (M4)
var _biome_buttons: Dictionary = {}
var _biome_badge_label: Label = null
var _biome_weather_buttons: Dictionary = {}
var _biome_weather_status_label: Label = null
var _eclss_arch_buttons: Dictionary = {}
var _eclss_arch_info_label: Label = null
var _eclss_o2_slider: HSlider = null
var _eclss_o2_spin: SpinBox = null
var _eclss_fission_slider: HSlider = null
var _eclss_fission_spin: SpinBox = null
var _eclss_radiator_slider: HSlider = null
var _eclss_radiator_spin: SpinBox = null
var _eclss_scrubber_slider: HSlider = null
var _eclss_scrubber_spin: SpinBox = null
var _eclss_scram_btn: Button = null
var _eclss_vent_btn: Button = null
var _eclss_shelter_btn: Button = null
var _eclss_hazard_banner: PanelContainer = null
var _eclss_hazard_label: Label = null
var _eclss_o2_rec_label: Label = null
var _eclss_o2_rec_bar: ProgressBar = null
var _eclss_o2_tank_label: Label = null
var _eclss_o2_tank_bar: ProgressBar = null
var _eclss_pressure_label: Label = null
var _eclss_pressure_bar: ProgressBar = null
var _eclss_co2_label: Label = null
var _eclss_co2_bar: ProgressBar = null
var _eclss_fission_label: Label = null
var _eclss_fission_bar: ProgressBar = null
var _eclss_radiator_label: Label = null
var _eclss_radiator_bar: ProgressBar = null
var _eclss_details_label: Label = null


func _ready() -> void:
	layer = 10
	_ensure_ui_built()
	_connect_viewport_resize()


func setup(
	p_sim: SettlementSim,
	p_player: PlayerController,
	p_build_mode: BuildModeController,
	p_quality_manager: QualityManager,
	p_main: Node = null,
	p_voice_bridge: VoiceBridge = null,
	p_activity_entities: ActivityEntities3D = null,
	p_mujoco_bridge: MuJoCoBridge = null,
	p_dialogue_bridge: DialogueBridge = null,
	p_hub_client: HubClient = null
) -> void:
	sim = p_sim
	player = p_player
	build_mode = p_build_mode
	quality_manager = p_quality_manager
	main_ref = p_main
	voice_bridge = p_voice_bridge
	if voice_bridge == null and main_ref != null:
		var mv: Variant = main_ref.get("voice_bridge")
		if mv is VoiceBridge:
			voice_bridge = mv as VoiceBridge
	activity_entities = p_activity_entities
	if activity_entities == null and main_ref != null:
		var ma: Variant = main_ref.get("activity_entities")
		if ma is ActivityEntities3D:
			activity_entities = ma as ActivityEntities3D
	mujoco_bridge = p_mujoco_bridge
	if mujoco_bridge == null and main_ref != null:
		var mm: Variant = main_ref.get("mujoco_bridge")
		if mm is MuJoCoBridge:
			mujoco_bridge = mm as MuJoCoBridge
	var resolved_db := p_dialogue_bridge
	if resolved_db == null and main_ref != null:
		var md: Variant = main_ref.get("dialogue_bridge")
		if md is DialogueBridge:
			resolved_db = md as DialogueBridge
	if anthro_bridge == null and main_ref != null:
		var mab: Variant = main_ref.get("anthro_bridge")
		if mab is AnthroBridge:
			anthro_bridge = mab as AnthroBridge
	hub_client = p_hub_client
	if hub_client == null and main_ref != null:
		var mhc: Variant = main_ref.get("hub_client")
		if mhc is HubClient:
			hub_client = mhc as HubClient

	_ensure_ui_built()
	_connect_viewport_resize()
	_connect_voice_bridge_signals()
	bind_dialogue_bridge(resolved_db)
	_populate_catalog_driven_panels()
	_populate_motor_lab_muscle_groups()
	rebuild_fleet_selectors(true)
	sync_controls_from_sim()
	_detect_mobile_controls()
	apply_responsive_mobile_layout()
	refresh_hud()


func bind_dialogue_bridge(p_dialogue_bridge: DialogueBridge) -> void:
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		if dialogue_bridge.response_ready.is_connected(_on_dialogue_response_ready):
			dialogue_bridge.response_ready.disconnect(_on_dialogue_response_ready)
		if dialogue_bridge.provider_state_changed.is_connected(_on_dialogue_provider_state_changed):
			dialogue_bridge.provider_state_changed.disconnect(_on_dialogue_provider_state_changed)
	dialogue_bridge = p_dialogue_bridge
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		dialogue_bridge.set_active_robot(_selected_chat_robot)
		if not dialogue_bridge.response_ready.is_connected(_on_dialogue_response_ready):
			dialogue_bridge.response_ready.connect(_on_dialogue_response_ready)
		if not dialogue_bridge.provider_state_changed.is_connected(_on_dialogue_provider_state_changed):
			dialogue_bridge.provider_state_changed.connect(_on_dialogue_provider_state_changed)


func _connect_voice_bridge_signals() -> void:
	if voice_bridge == null:
		return
	if not voice_bridge.settings_changed.is_connected(_on_voice_settings_changed):
		voice_bridge.settings_changed.connect(_on_voice_settings_changed)
	if not voice_bridge.stt_state_changed.is_connected(_on_voice_stt_state_changed):
		voice_bridge.stt_state_changed.connect(_on_voice_stt_state_changed)
	if not voice_bridge.stt_interim_received.is_connected(_on_voice_stt_interim_received):
		voice_bridge.stt_interim_received.connect(_on_voice_stt_interim_received)
	if not voice_bridge.stt_final_received.is_connected(_on_voice_stt_final_received):
		voice_bridge.stt_final_received.connect(_on_voice_stt_final_received)
	if not voice_bridge.tts_state_changed.is_connected(_on_voice_tts_state_changed):
		voice_bridge.tts_state_changed.connect(_on_voice_tts_state_changed)


func _connect_viewport_resize() -> void:
	if not is_inside_tree():
		return
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_on_viewport_size_changed):
		vp.size_changed.connect(_on_viewport_size_changed)


func _on_viewport_size_changed() -> void:
	apply_responsive_mobile_layout()


func _input(event: InputEvent) -> void:
	if event == null or not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	if ke.physical_keycode == KEY_ESCAPE or ke.keycode == KEY_ESCAPE:
		if active_panel.is_empty() and hub_client != null and hub_client.workbench_open:
			return
		if not active_panel.is_empty():
			close_all_panels()
			_mark_input_handled()
		elif build_mode != null and build_mode.active:
			build_mode.set_active(false)
			refresh_hud()
			_mark_input_handled()
		else:
			open_panel("settings")
			_mark_input_handled()


func _mark_input_handled() -> void:
	if is_inside_tree():
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()


# ==============================================================================
# Public Programmatic API (Tests, Main, and Web JS Bridge)
# ==============================================================================

func get_active_panel() -> String:
	return active_panel


func get_chat_input() -> LineEdit:
	_ensure_ui_built()
	return _chat_input


func get_chat_log() -> Array[Dictionary]:
	return chat_log.duplicate(true)


func get_chat_transcript_text() -> String:
	if _chat_transcript != null:
		return _chat_transcript.get_parsed_text()
	var lines: PackedStringArray = []
	for entry in chat_log:
		lines.append("%s: %s" % [str(entry.get("sender", "")), str(entry.get("text", ""))])
	return "\n".join(lines)


func is_build_bar_visible() -> bool:
	return _build_bar != null and _build_bar.visible


func is_mobile_controls_visible() -> bool:
	return _mobile_touch_hud != null and _mobile_touch_hud.visible


func set_mobile_controls_visible(visible_flag: bool) -> void:
	_ensure_ui_built()
	_mobile_override_active = true
	if _mobile_touch_hud != null:
		_mobile_touch_hud.visible = visible_flag
	apply_responsive_mobile_layout()


func is_mobile_portrait_layout_active() -> bool:
	return _mobile_portrait_layout_active


func apply_responsive_mobile_layout(viewport_size: Vector2 = Vector2.ZERO) -> bool:
	_ensure_ui_built()
	var vp := viewport_size
	if vp.x <= 0.0 or vp.y <= 0.0:
		if is_inside_tree() and get_viewport() != null:
			vp = get_viewport().get_visible_rect().size
		else:
			vp = Vector2(1280.0, 720.0)

	var mobile_vis := _mobile_touch_hud != null and _mobile_touch_hud.visible
	var portrait_or_narrow := (vp.y > vp.x) or (minf(vp.x, vp.y) > 0.0 and minf(vp.x, vp.y) < 700.0)
	var use_portrait := mobile_vis and portrait_or_narrow

	if _mobile_layout_initialized and use_portrait == _mobile_portrait_layout_active:
		return _mobile_portrait_layout_active

	_mobile_layout_initialized = true
	_mobile_portrait_layout_active = use_portrait

	if use_portrait:
		if _mobile_dpad_panel != null:
			_mobile_dpad_panel.offset_left = 24.0
			_mobile_dpad_panel.offset_right = 400.0
			_mobile_dpad_panel.offset_top = -408.0
			_mobile_dpad_panel.offset_bottom = -32.0
			_mobile_dpad_panel.add_theme_stylebox_override("panel", _make_panel_style(Color(0.06, 0.09, 0.13, 0.72), COL_BORDER, 18, 2, 12, 12))
		if _mobile_dpad_grid != null:
			_mobile_dpad_grid.add_theme_constant_override("h_separation", 8)
			_mobile_dpad_grid.add_theme_constant_override("v_separation", 8)
		for cell in _mobile_dpad_cells:
			if cell != null:
				cell.custom_minimum_size = Vector2(112.0, 112.0)
		for dbtn in _mobile_dpad_buttons:
			if dbtn != null:
				dbtn.add_theme_font_size_override("font_size", 38)

		if _mobile_act_panel != null:
			_mobile_act_panel.offset_left = -410.0
			_mobile_act_panel.offset_right = -24.0
			_mobile_act_panel.offset_top = -394.0
			_mobile_act_panel.offset_bottom = -32.0
			_mobile_act_panel.add_theme_stylebox_override("panel", _make_panel_style(Color(0.06, 0.09, 0.13, 0.72), COL_BORDER, 18, 2, 12, 12))
		if _mobile_act_grid != null:
			_mobile_act_grid.add_theme_constant_override("h_separation", 10)
			_mobile_act_grid.add_theme_constant_override("v_separation", 10)
		for abtn in _mobile_act_buttons:
			if abtn != null:
				abtn.custom_minimum_size = Vector2(176.0, 106.0)
				abtn.add_theme_font_size_override("font_size", 26)

		if _interact_prompt != null:
			_interact_prompt.offset_left = -280.0
			_interact_prompt.offset_right = 280.0
			_interact_prompt.offset_top = -492.0
			_interact_prompt.offset_bottom = -428.0
		if _btn_interact_prompt != null:
			_btn_interact_prompt.add_theme_font_size_override("font_size", 26)
		if _workbench_prompt != null:
			_workbench_prompt.offset_left = -280.0
			_workbench_prompt.offset_right = 280.0
			_workbench_prompt.offset_top = -560.0
			_workbench_prompt.offset_bottom = -500.0
		if _btn_workbench_prompt != null:
			_btn_workbench_prompt.add_theme_font_size_override("font_size", 22)
	else:
		if _mobile_dpad_panel != null:
			_mobile_dpad_panel.offset_left = 18.0
			_mobile_dpad_panel.offset_right = 178.0
			_mobile_dpad_panel.offset_top = -178.0
			_mobile_dpad_panel.offset_bottom = -18.0
			_mobile_dpad_panel.add_theme_stylebox_override("panel", _make_panel_style(Color(0.06, 0.09, 0.13, 0.65), COL_BORDER, 14, 1, 8, 8))
		if _mobile_dpad_grid != null:
			_mobile_dpad_grid.add_theme_constant_override("h_separation", 4)
			_mobile_dpad_grid.add_theme_constant_override("v_separation", 4)
		for cell in _mobile_dpad_cells:
			if cell != null:
				cell.custom_minimum_size = Vector2(44.0, 44.0)
		for dbtn in _mobile_dpad_buttons:
			if dbtn != null:
				dbtn.remove_theme_font_size_override("font_size")

		if _mobile_act_panel != null:
			_mobile_act_panel.offset_left = -226.0
			_mobile_act_panel.offset_right = -16.0
			_mobile_act_panel.offset_top = -172.0
			_mobile_act_panel.offset_bottom = -18.0
			_mobile_act_panel.add_theme_stylebox_override("panel", _make_panel_style(Color(0.06, 0.09, 0.13, 0.65), COL_BORDER, 14, 1, 8, 8))
		if _mobile_act_grid != null:
			_mobile_act_grid.add_theme_constant_override("h_separation", 6)
			_mobile_act_grid.add_theme_constant_override("v_separation", 6)
		for abtn in _mobile_act_buttons:
			if abtn != null:
				abtn.custom_minimum_size = Vector2(92.0, 40.0)
				abtn.remove_theme_font_size_override("font_size")

		if _interact_prompt != null:
			_interact_prompt.offset_left = -180.0
			_interact_prompt.offset_right = 180.0
			_interact_prompt.offset_top = -126.0
			_interact_prompt.offset_bottom = -86.0
		if _btn_interact_prompt != null:
			_btn_interact_prompt.remove_theme_font_size_override("font_size")
		if _workbench_prompt != null:
			_workbench_prompt.offset_left = -220.0
			_workbench_prompt.offset_right = 220.0
			_workbench_prompt.offset_top = -172.0
			_workbench_prompt.offset_bottom = -134.0
		if _btn_workbench_prompt != null:
			_btn_workbench_prompt.remove_theme_font_size_override("font_size")

	return _mobile_portrait_layout_active


func sync_controls_from_sim() -> void:
	_ensure_ui_built()
	if sim == null:
		return
	rebuild_fleet_selectors(true)
	_sync_grow_controls_from_sim()
	_rebuild_workshop_slots()
	_sync_bio_labs_controls_from_sim()
	_sync_kitchen_controls_from_sim()
	_sync_activities_controls_from_sim()
	sync_voice_controls_from_bridge()
	sync_provider_controls_from_bridge(true)
	sync_soft_contact_controls_from_sim(true)
	_sync_sidecar_controls_from_sim(true)
	sync_biome_controls_from_sim(true)
	sync_motor_lab_controls_from_bridge()
	refresh_hud()


func _compute_fleet_selector_sig() -> String:
	if sim == null:
		return "atlas-01=Atlas-01;pocketpal-02=PocketPal-02"
	var parts: PackedStringArray = []
	for rid in sim.robots.get_robot_ids():
		var r := sim.robots.get_robot(rid)
		parts.append("%s=%s" % [rid, str(r.get("name", rid))])
	return ";".join(parts)


func _clear_selector_box(box: Container) -> void:
	if box == null:
		return
	for ch in box.get_children():
		box.remove_child(ch)
		ch.free()


func rebuild_fleet_selectors(force: bool = false) -> void:
	_ensure_ui_built()
	var sig := _compute_fleet_selector_sig()
	if not force and sig == _last_fleet_selector_sig:
		return
	_last_fleet_selector_sig = sig

	var entries: Array[Dictionary] = []
	if sim != null:
		for rid in sim.robots.get_robot_ids():
			var r := sim.robots.get_robot(rid)
			entries.append({"id": rid, "name": str(r.get("name", rid))})
	else:
		entries = [
			{"id": "atlas-01", "name": "Atlas-01"},
			{"id": "pocketpal-02", "name": "PocketPal-02"},
		]

	var valid_ids: Array[String] = []
	for item in entries:
		valid_ids.append(str(item["id"]))
	var fallback_id := "atlas-01" if valid_ids.has("atlas-01") else (valid_ids[0] if not valid_ids.is_empty() else "atlas-01")

	var ws_changed := false
	var ml_changed := false
	if not valid_ids.has(_selected_chat_robot):
		_selected_chat_robot = fallback_id
		if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
			dialogue_bridge.set_active_robot(_selected_chat_robot)
	if not valid_ids.has(_selected_workshop_robot):
		_selected_workshop_robot = fallback_id
		ws_changed = true
	if not valid_ids.has(_selected_motor_lab_robot):
		_selected_motor_lab_robot = fallback_id
		ml_changed = true

	_clear_selector_box(_chat_robot_selector_box)
	_chat_robot_buttons.clear()
	if _chat_robot_selector_box != null:
		for item in entries:
			var rid := str(item["id"])
			var rbtn := Button.new()
			rbtn.name = "ChatRobotBtn_%s" % rid
			rbtn.text = str(item["name"])
			rbtn.pressed.connect(select_chat_robot.bind(rid))
			_chat_robot_selector_box.add_child(rbtn)
			_chat_robot_buttons[rid] = rbtn

	_clear_selector_box(_ws_robot_selector_box)
	_ws_robot_buttons.clear()
	if _ws_robot_selector_box != null:
		for item in entries:
			var rid := str(item["id"])
			var rb := Button.new()
			rb.name = "WorkshopRobotBtn_%s" % rid
			rb.text = str(item["name"])
			rb.pressed.connect(select_workshop_robot.bind(rid))
			_ws_robot_selector_box.add_child(rb)
			_ws_robot_buttons[rid] = rb

	_clear_selector_box(_ml_robot_selector_box)
	_ml_robot_buttons.clear()
	if _ml_robot_selector_box != null:
		for item in entries:
			var rid := str(item["id"])
			var mlb := Button.new()
			mlb.name = "MotorLabRobotBtn_%s" % rid
			mlb.text = str(item["name"])
			mlb.pressed.connect(select_motor_lab_robot.bind(rid))
			_ml_robot_selector_box.add_child(mlb)
			_ml_robot_buttons[rid] = mlb

	if ws_changed:
		_rebuild_workshop_slots()
	if active_panel == "motor_lab" and anthro_bridge != null and not anthro_bridge.motor_lab_open:
		close_all_panels()
	elif ml_changed and active_panel == "motor_lab" and anthro_bridge != null and anthro_bridge.motor_lab_open:
		if anthro_bridge.motor_lab_robot_id != _selected_motor_lab_robot:
			anthro_bridge.open_motor_lab(_selected_motor_lab_robot)


func select_chat_robot(robot_id: String) -> void:
	if sim != null:
		if not sim.robots.get_robot(robot_id).is_empty():
			_selected_chat_robot = robot_id
	elif not robot_id.is_empty():
		_selected_chat_robot = robot_id
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		dialogue_bridge.set_active_robot(_selected_chat_robot)
	_refresh_chat_drawer()


func select_workshop_robot(robot_id: String) -> void:
	if sim != null:
		if not sim.robots.get_robot(robot_id).is_empty():
			_selected_workshop_robot = robot_id
	elif not robot_id.is_empty():
		_selected_workshop_robot = robot_id
	_rebuild_workshop_slots()
	_refresh_workshop_panel()


func select_motor_lab_robot(robot_id: String) -> void:
	if sim != null:
		if not sim.robots.get_robot(robot_id).is_empty():
			_selected_motor_lab_robot = robot_id
	elif not robot_id.is_empty():
		_selected_motor_lab_robot = robot_id
	if anthro_bridge != null and anthro_bridge.motor_lab_open and anthro_bridge.motor_lab_robot_id != _selected_motor_lab_robot:
		anthro_bridge.open_motor_lab(_selected_motor_lab_robot)
	_refresh_motor_lab_panel()


func open_panel(panel_name: String, tab_key: String = "") -> bool:
	_ensure_ui_built()
	var key := panel_name.strip_edges().to_lower()
	if key == "build" or key == "build_mode" or key == "build_bar":
		close_all_panels()
		if build_mode != null:
			build_mode.set_active(true)
		refresh_hud()
		return true

	if PANEL_ALIASES.has(key):
		key = str(PANEL_ALIASES[key])
	if not MODAL_PANELS.has(key):
		return false

	# Opening any modal exits Build Mode cleanly so hotkeys/clicks never conflict
	if build_mode != null and build_mode.active:
		build_mode.set_active(false)

	# Leaving SoftContactPanel pauses continuous stepping cleanly
	if active_panel == "soft_contact" and key != "soft_contact":
		_stop_soft_contact_play_if_running()

	# Leaving MotorLabPanel releases Motor Lab override cleanly
	if active_panel == "motor_lab" and key != "motor_lab":
		if anthro_bridge != null and anthro_bridge.motor_lab_open:
			anthro_bridge.close_motor_lab()

	# Leaving LabWorkbenchPanel clears hub workbench_open cleanly
	if active_panel == "lab_workbench" and key != "lab_workbench":
		if hub_client != null and hub_client.workbench_open:
			hub_client.set_workbench_state(false, hub_client.workbench_repo_id)

	# Reset any held mobile touch D-pad / Climb input so movement never sticks across modal open
	_reset_mobile_touch_inputs()

	active_panel = key
	_sync_top_clearance_offsets()
	if _modal_backdrop != null:
		_modal_backdrop.visible = true
	if _modal_dim != null:
		_modal_dim.color = Color(0.02, 0.04, 0.06, 0.08) if key == "motor_lab" else Color(0.02, 0.04, 0.06, 0.45)
	if key == "motor_lab" and _status_toast != null:
		_status_toast.visible = false
	for pname in _modal_panels.keys():
		var panel_node := _modal_panels[pname] as Control
		if panel_node != null:
			panel_node.visible = (str(pname) == key)

	# Review Focus #5: capture player input whenever ANY modal panel is open
	if player != null:
		player.set_ui_captures_input(true)

	if not _mobile_override_active and _mobile_touch_hud != null:
		_mobile_touch_hud.visible = false
	apply_responsive_mobile_layout()

	# Sync panel-specific interactive controls upon open
	if key == "grow":
		_sync_grow_controls_from_sim()
	elif key == "workshop":
		_rebuild_workshop_slots()
	elif key == "bio_labs":
		_sync_bio_labs_controls_from_sim()
		_populate_workbench_repo_selectors()
	elif key == "kitchen":
		_sync_kitchen_controls_from_sim()
	elif key == "activities":
		_sync_activities_controls_from_sim()
	elif key == "soft_contact":
		if main_ref != null and main_ref.has_method("activate_soft_contact_bench"):
			main_ref.call("activate_soft_contact_bench", "")
		elif mujoco_bridge != null:
			mujoco_bridge.activate_bench("")
		sync_soft_contact_controls_from_sim(true)
	elif key == "biome":
		sync_biome_controls_from_sim(true)
	elif key == "motor_lab":
		_populate_motor_lab_muscle_groups()
		if anthro_bridge != null and not anthro_bridge.motor_lab_open:
			anthro_bridge.open_motor_lab(_selected_motor_lab_robot)
		sync_motor_lab_controls_from_bridge()
	elif key == "lab_workbench":
		_populate_workbench_repo_selectors()
		_refresh_lab_workbench_panel()
	elif key == "chat":
		sync_voice_controls_from_bridge()
		_refresh_chat_provider_controls()
	elif key == "settings":
		sync_voice_controls_from_bridge()
		sync_provider_controls_from_bridge(true)
		_sync_sidecar_controls_from_sim()
		refresh_local_save_slots()
		if _save_json_text != null and _save_json_text.text.strip_edges().is_empty() and sim != null:
			_save_json_text.text = sim.serialize_save_json()

	var clean_tab := tab_key.strip_edges()
	if not clean_tab.is_empty():
		if key == "bio_labs":
			_select_bio_labs_tab(clean_tab)
		elif key == "activities":
			_select_activities_tab(clean_tab)
		elif key == "satellite_desk":
			_select_satellite_desk_tab(clean_tab)

	refresh_hud()
	panel_changed.emit(active_panel)
	return true


func get_active_panel_tab() -> int:
	if active_panel == "bio_labs" and _bio_tabs != null:
		return _bio_tabs.current_tab
	if active_panel == "activities" and _act_tabs != null:
		return _act_tabs.current_tab
	if active_panel == "satellite_desk" and _sat_tabs != null:
		return _sat_tabs.current_tab
	return -1


func _scroll_to_sat_desk_pinned_card(retries_left: int = 2) -> void:
	if _sat_ms_scroll == null or _sat_pinned_card == null:
		return
	if not is_instance_valid(_sat_ms_scroll) or not is_instance_valid(_sat_pinned_card):
		return
	if active_panel != "satellite_desk" or _sat_tabs == null or _sat_tabs.current_tab != 2:
		return
	var vbar := _sat_ms_scroll.get_v_scroll_bar()
	var target_y := int(_sat_pinned_card.position.y)
	if vbar != null and vbar.max_value > 0.0:
		_sat_ms_scroll.scroll_vertical = maxi(target_y, int(vbar.max_value))
	elif target_y > 0:
		_sat_ms_scroll.scroll_vertical = target_y
	_sat_ms_scroll.ensure_control_visible(_sat_pinned_card)
	if _sat_pinned_card.is_visible_in_tree():
		_sat_pinned_card.grab_focus()
	if retries_left > 0 and is_inside_tree() and get_tree() != null:
		get_tree().process_frame.connect(
			func() -> void: _scroll_to_sat_desk_pinned_card(retries_left - 1),
			CONNECT_ONE_SHOT
		)


func _select_satellite_desk_tab(tab_key: String) -> void:
	if _sat_tabs == null:
		return
	var clean := tab_key.strip_edges().to_lower()
	var idx := 0
	match clean:
		"contracts", "freelance", "0":
			idx = 0
		"supplies", "supply", "1":
			idx = 1
		"research", "closed_loop", "pinned", "2":
			idx = 2
		_:
			idx = 0
	if idx >= 0 and idx < _sat_tabs.get_tab_count():
		_sat_tabs.current_tab = idx
	if clean == "pinned":
		call_deferred("_scroll_to_sat_desk_pinned_card", 2)
	elif clean in ["research", "closed_loop"] and _sat_ms_scroll != null:
		_sat_ms_scroll.scroll_vertical = 0


func _select_bio_labs_tab(tab_key: String) -> void:
	if _bio_tabs == null:
		return
	var clean := tab_key.strip_edges().to_lower()
	var idx := 0
	match clean:
		"bioprinting", "bioprint", "bioprint_bench", "0":
			idx = 0
		"regen", "virtual_cell", "regen_bench", "1":
			idx = 1
		"womb", "artificial_womb", "womb_bench", "2":
			idx = 2
		"diaper", "diaper_machine", "diaper_bench", "3":
			idx = 3
		_:
			idx = 0
	if idx >= 0 and idx < _bio_tabs.get_tab_count():
		_bio_tabs.current_tab = idx


func _select_activities_tab(tab_key: String) -> void:
	if _act_tabs == null:
		return
	var clean := tab_key.strip_edges().to_lower()
	var idx := 0
	match clean:
		"animals", "animal_pen", "pen", "0":
			idx = 0
		"sports", "sports_court", "court", "1":
			idx = 1
		"gym", "gym_rack", "weightlifting", "2":
			idx = 2
		_:
			idx = 0
	if idx >= 0 and idx < _act_tabs.get_tab_count():
		_act_tabs.current_tab = idx


func open_satellite_research_tab() -> void:
	open_satellite_desk_tab("research")


func open_satellite_desk_tab(tab_key: String) -> bool:
	var clean := tab_key.strip_edges()
	return open_panel("satellite_desk", clean if not clean.is_empty() else "0")


func open_bio_labs_tab(tab_key: String) -> bool:
	var clean := tab_key.strip_edges()
	return open_panel("bio_labs", clean if not clean.is_empty() else "0")


func open_activities_tab(tab_key: String) -> bool:
	var clean := tab_key.strip_edges()
	return open_panel("activities", clean if not clean.is_empty() else "0")


func open_lab_workbench(repo_id: String = "") -> bool:
	var clean := repo_id.strip_edges()
	if not clean.is_empty():
		_selected_workbench_repo_id = clean
	elif hub_client != null:
		var all_r := hub_client.get_all_repos()
		if not all_r.is_empty():
			_selected_workbench_repo_id = str(all_r[0].get("id", "humanoid-robotics"))
	return open_panel("lab_workbench")


func close_all_panels() -> void:
	_ensure_ui_built()
	var prev_panel := active_panel
	var was_open := not prev_panel.is_empty()
	active_panel = ""

	_stop_soft_contact_play_if_running()
	if prev_panel == "motor_lab" and anthro_bridge != null and anthro_bridge.motor_lab_open:
		anthro_bridge.close_motor_lab()
	if prev_panel == "lab_workbench" and hub_client != null and hub_client.workbench_open:
		hub_client.set_workbench_state(false, hub_client.workbench_repo_id)
	if _ml_policy_file_dialog != null and is_instance_valid(_ml_policy_file_dialog):
		_ml_policy_file_dialog.hide()

	if _modal_backdrop != null:
		_modal_backdrop.visible = false
	for pname in _modal_panels.keys():
		var panel_node := _modal_panels[pname] as Control
		if panel_node != null:
			panel_node.visible = false

	# Explicitly drop LineEdit/TextEdit focus so PlayerController.is_ui_input_captured() returns false immediately
	if _chat_input != null and _chat_input.has_focus():
		_chat_input.release_focus()
	if _save_json_text != null and _save_json_text.has_focus():
		_save_json_text.release_focus()
	if _provider_url_input != null and _provider_url_input.has_focus():
		_provider_url_input.release_focus()
	if _provider_model_input != null and _provider_model_input.has_focus():
		_provider_model_input.release_focus()
	if _sc_sidecar_url_input != null and _sc_sidecar_url_input.has_focus():
		_sc_sidecar_url_input.release_focus()
	if _wb_token_input != null and _wb_token_input.has_focus():
		_wb_token_input.release_focus()
	if _wb_commit_summary_input != null and _wb_commit_summary_input.has_focus():
		_wb_commit_summary_input.release_focus()
	if _wb_commit_notes_input != null and _wb_commit_notes_input.has_focus():
		_wb_commit_notes_input.release_focus()
	if _ws_custom_name_input != null and _ws_custom_name_input.has_focus():
		_ws_custom_name_input.release_focus()
	if is_inside_tree():
		var vp := get_viewport()
		if vp != null:
			var fo := vp.gui_get_focus_owner()
			if fo != null:
				fo.release_focus()

	if player != null:
		player.set_ui_captures_input(false)
	_reset_mobile_touch_inputs()

	if not _mobile_override_active and _mobile_touch_hud != null:
		_mobile_touch_hud.visible = _mobile_auto_enabled
	apply_responsive_mobile_layout()

	refresh_hud()
	if was_open:
		panel_changed.emit("")


func show_toast(message: String, is_error: bool = false) -> void:
	if is_error:
		last_error_message = message
	else:
		last_status_message = message
	if _status_toast == null or _status_toast_label == null:
		return
	_sync_top_clearance_offsets()
	_status_toast_label.text = message
	_status_toast.visible = not message.is_empty()
	var accent := COL_RED if is_error else COL_EMERALD
	_status_toast.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.11, 0.16, 0.95), accent, 6, 2))
	_status_toast_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.85) if is_error else Color(0.85, 1.0, 0.90))


func apply_grow_controls(
	temp_c: float,
	rh_pct: float,
	ppfd: float,
	ec_ms: float,
	dehum_on: bool,
	irrigation_l_per_h: float = -1.0,
	photoperiod_h: float = -1.0,
	co2_ppm: float = -1.0
) -> void:
	if sim == null:
		return
	sim.hydro.set_controls(temp_c, rh_pct, ppfd, ec_ms, dehum_on, irrigation_l_per_h, photoperiod_h, co2_ppm)
	_sync_grow_controls_from_sim()
	show_toast("Grow controls applied: %.1f C, %.0f%% RH, %.0f PPFD, EC %.1f" % [
		sim.hydro.target_temp_c,
		sim.hydro.target_rh_pct,
		sim.hydro.ppfd_umol,
		sim.hydro.salt_ec_ms,
	], false)
	state_mutated.emit()
	refresh_hud()


func replant_grow_racks() -> void:
	if sim == null:
		return
	sim.hydro.replant_racks()
	show_toast("Hydroponic racks replanted (crop health reset to 100%).", false)
	state_mutated.emit()
	refresh_hud()


func submit_chat_message(robot_id: String, text: String, source: String = "keyboard") -> Dictionary:
	if sim == null:
		return {"reply": "Simulation not ready.", "tool_called": "get_status", "tool_result": {"ok": false}}
	var rid := robot_id.strip_edges()
	if rid.is_empty():
		rid = _selected_chat_robot
	if sim.robots.get_robot(rid).is_empty():
		rid = _selected_chat_robot
	_selected_chat_robot = rid

	var clean_text := text.strip_edges()
	if clean_text.is_empty():
		clean_text = "status"

	# M4 single-owner DialogueBridge path: DialogueBridge owns tool routing, TTS dispatch,
	# and emits response_ready -> _on_dialogue_response_ready updates chat_log & transcript once!
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		dialogue_bridge.set_active_robot(rid)
		var res: Dictionary
		if main_ref != null and main_ref.has_method("submit_robot_dialogue"):
			res = main_ref.call("submit_robot_dialogue", rid, clean_text, source)
		else:
			res = dialogue_bridge.submit_message(rid, clean_text, source)
		if bool(res.get("async_pending", false)):
			_refresh_chat_provider_controls()
		return res

	# Legacy standalone fallback when HudController is instantiated without DialogueBridge
	var now_h := sim.clock.sim_hours
	var r_name := str(sim.robots.get_robot(rid).get("name", rid))
	chat_log.append({
		"robot_id": rid,
		"sender": "You -> %s" % r_name,
		"text": clean_text,
		"tool_called": "",
		"provider_used": "",
		"timestamp_h": now_h,
	})

	var fallback_res := sim.send_robot_message(rid, clean_text)
	var reply_text := str(fallback_res.get("reply", ""))
	chat_log.append({
		"robot_id": rid,
		"sender": r_name,
		"text": reply_text,
		"tool_called": str(fallback_res.get("tool_called", "")),
		"provider_used": "offline_deterministic",
		"timestamp_h": sim.clock.sim_hours,
	})
	if chat_log.size() > 80:
		chat_log = chat_log.slice(chat_log.size() - 80)
	_chat_log_version += 1

	if voice_bridge != null and voice_bridge.tts_enabled:
		voice_bridge.speak_reply(reply_text)

	_refresh_chat_drawer()
	state_mutated.emit()
	refresh_hud()
	return fallback_res


# ==============================================================================
# M2 Public Actions (Voice Controls, BioLabs, Kitchen, Surface Activities)
# ==============================================================================

func sync_voice_controls_from_bridge() -> void:
	_ensure_ui_built()
	var stt_on := voice_bridge.stt_enabled if voice_bridge != null else false
	var tts_on := voice_bridge.tts_enabled if voice_bridge != null else false
	var is_list := voice_bridge.is_listening if voice_bridge != null else false
	var rate_v := voice_bridge.tts_rate if voice_bridge != null else 1.0
	var status_txt := voice_bridge.status_message if voice_bridge != null else VoiceBridge.KEYBOARD_ONLY_STATUS
	var kb_only := (not stt_on) and (not tts_on)

	var prev_sync := _syncing_ui
	_syncing_ui = true

	var rate_idx := _nearest_tts_rate_index(rate_v)
	for kb_btn in [_voice_kb_btn, _settings_voice_kb_btn]:
		if kb_btn != null:
			_style_chip_button(kb_btn, COL_EMERALD if kb_only else COL_BORDER, kb_only)
	for stt_c in [_voice_stt_chk, _settings_voice_stt_chk]:
		if stt_c != null:
			stt_c.button_pressed = stt_on
	for mic_b in [_voice_mic_btn, _settings_voice_mic_btn]:
		if mic_b != null:
			mic_b.disabled = not stt_on
			mic_b.text = "Stop Mic" if is_list else "Speak [Mic]"
			_style_chip_button(mic_b, COL_AMBER if is_list else (COL_CYAN if stt_on else COL_BORDER), is_list)
	for tts_c in [_voice_tts_chk, _settings_voice_tts_chk]:
		if tts_c != null:
			tts_c.button_pressed = tts_on
	for r_opt in [_voice_rate_opt, _settings_voice_rate_opt]:
		if r_opt != null and rate_idx >= 0 and rate_idx < r_opt.item_count:
			r_opt.select(rate_idx)
	for s_lbl in [_voice_status_label, _settings_voice_status_label]:
		if s_lbl != null:
			s_lbl.text = status_txt
			s_lbl.add_theme_color_override("font_color", COL_EMERALD if kb_only else (COL_AMBER if is_list else COL_CYAN))

	_syncing_ui = prev_sync


func _get_active_provider_mode() -> String:
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		return dialogue_bridge.provider_mode
	if voice_bridge != null:
		return voice_bridge.provider_mode
	if sim != null and sim.voice_settings is Dictionary:
		return str(sim.voice_settings.get("provider_mode", DialogueBridge.DEFAULT_PROVIDER_MODE))
	return DialogueBridge.DEFAULT_PROVIDER_MODE


func _get_active_llm_model() -> String:
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		return dialogue_bridge.llm_model
	if voice_bridge != null:
		return voice_bridge.llm_model
	if sim != null and sim.voice_settings is Dictionary:
		return str(sim.voice_settings.get("llm_model", VoiceBridge.DEFAULT_LLM_MODEL))
	return VoiceBridge.DEFAULT_LLM_MODEL


func _get_active_local_endpoint_url() -> String:
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		return dialogue_bridge.local_endpoint_url
	if voice_bridge != null:
		return voice_bridge.local_endpoint_url
	if sim != null and sim.voice_settings is Dictionary:
		return str(sim.voice_settings.get("local_endpoint_url", VoiceBridge.DEFAULT_LOCAL_ENDPOINT_URL))
	return VoiceBridge.DEFAULT_LOCAL_ENDPOINT_URL


static func _provider_mode_to_option_index(mode_id: String) -> int:
	match mode_id:
		"local_loopback_llm":
			return 1
		"browser_webgpu_llm":
			return 2
		_:
			return 0


static func _option_index_to_provider_mode(idx: int) -> String:
	match idx:
		1:
			return "local_loopback_llm"
		2:
			return "browser_webgpu_llm"
		_:
			return "offline_deterministic"


func _format_provider_pill_text() -> String:
	var mode := _get_active_provider_mode()
	var model := _get_active_llm_model()
	var has_bridge := dialogue_bridge != null and is_instance_valid(dialogue_bridge)
	var thinking := " [Thinking...]" if (has_bridge and dialogue_bridge.request_in_flight) else ""
	if has_bridge:
		var backend_lbl := dialogue_bridge.active_backend_label.strip_edges()
		if not backend_lbl.is_empty():
			return "Backend: %s%s" % [backend_lbl, thinking]
	match mode:
		"browser_webgpu_llm":
			return "Backend: Browser AI Ready (Offline Fallback)%s" % thinking
		"local_loopback_llm":
			return "Backend: Local Loopback LLM (%s)%s" % [model, thinking]
		_:
			return "Backend: Offline Deterministic%s" % thinking


func _format_provider_status_text() -> String:
	var mode := _get_active_provider_mode()
	var model := _get_active_llm_model()
	var url := _get_active_local_endpoint_url()
	var has_bridge := dialogue_bridge != null and is_instance_valid(dialogue_bridge)
	var backend_lbl := dialogue_bridge.active_backend_label.strip_edges() if has_bridge else ""
	match mode:
		"local_loopback_llm":
			return "Local Loopback LLM (%s, model: %s) - desktop loopback HTTP with offline deterministic fallback." % [url, model]
		"browser_webgpu_llm":
			var label := backend_lbl if not backend_lbl.is_empty() else "Browser AI Ready (Offline Fallback)"
			return "%s (model: %s) - lazy local worker with offline deterministic fallback." % [label, model]
		_:
			return "Provider: Offline Deterministic (zero remote calls; loopback-only enforced)."


func _is_browser_ai_fallback_active() -> bool:
	if _get_active_provider_mode() != "browser_webgpu_llm":
		return false
	if dialogue_bridge == null or not is_instance_valid(dialogue_bridge):
		return true
	var lbl := dialogue_bridge.active_backend_label.to_lower()
	return lbl.contains("fallback") or lbl.contains("unavailable")


func _refresh_provider_status_label() -> void:
	if _provider_status_label == null:
		return
	var mode := _get_active_provider_mode()
	_provider_status_label.text = _format_provider_status_text()
	var col := COL_MUTED if mode == "offline_deterministic" else (COL_AMBER if _is_browser_ai_fallback_active() else COL_CYAN)
	_provider_status_label.add_theme_color_override("font_color", col)


func _refresh_chat_provider_controls() -> void:
	var mode := _get_active_provider_mode()
	for pid in _chat_provider_buttons.keys():
		var pbtn := _chat_provider_buttons[pid] as Button
		if pbtn != null:
			var sel := (str(pid) == mode)
			var accent := COL_EMERALD if str(pid) == "offline_deterministic" else (COL_CYAN if str(pid) == "browser_webgpu_llm" else COL_AMBER)
			_style_chip_button(pbtn, accent if sel else COL_BORDER, sel)
	if _chat_provider_status_label != null:
		_chat_provider_status_label.text = _format_provider_pill_text()
		var pcol := COL_EMERALD if mode == "offline_deterministic" else (COL_AMBER if (mode == "local_loopback_llm" or _is_browser_ai_fallback_active()) else COL_CYAN)
		_chat_provider_status_label.add_theme_color_override("font_color", pcol)
		if _chat_provider_pill != null:
			_chat_provider_pill.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.12, 0.17, 0.96), pcol, 6, 1, 8, 3))


func sync_provider_controls_from_bridge(force_overwrite: bool = false) -> void:
	_refresh_chat_provider_controls()
	var mode := _get_active_provider_mode()
	var url := _get_active_local_endpoint_url()
	var model := _get_active_llm_model()
	var prev_sync := _syncing_ui
	_syncing_ui = true
	if _provider_mode_opt != null and force_overwrite:
		var pm_idx := _provider_mode_to_option_index(mode)
		if pm_idx >= 0 and pm_idx < _provider_mode_opt.item_count:
			_provider_mode_opt.select(pm_idx)
	if _provider_url_input != null and (force_overwrite or not _provider_url_input.has_focus()):
		_provider_url_input.text = url
	if _provider_model_input != null and (force_overwrite or not _provider_model_input.has_focus()):
		_provider_model_input.text = model
	_refresh_provider_status_label()
	_syncing_ui = prev_sync


func _sync_provider_controls_from_bridge() -> void:
	sync_provider_controls_from_bridge(true)


static func _nearest_tts_rate_index(rate_val: float) -> int:
	var best_idx := 1
	var best_diff := 999.0
	for i in range(TTS_RATE_PRESETS.size()):
		var diff := absf(TTS_RATE_PRESETS[i] - rate_val)
		if diff < best_diff:
			best_diff = diff
			best_idx = i
	return best_idx


func apply_bioprint_controls(pressure_kpa: float, temp_c: float, uv_mw: float, hood_on: bool) -> void:
	if sim == null:
		return
	sim.bio_labs.set_bioprint_controls(pressure_kpa, temp_c, uv_mw, hood_on)
	_sync_bio_labs_controls_from_sim()
	show_toast("Bioprint set: %.0f kPa, %.1f C, %.0f mW/cm2, Hood %s" % [
		float(sim.bio_labs.bioprinting["nozzle_pressure_kpa"]),
		float(sim.bio_labs.bioprinting["printhead_temp_c"]),
		float(sim.bio_labs.bioprinting["uv_crosslink_mw_cm2"]),
		"ON" if bool(sim.bio_labs.bioprinting["sterile_hood_on"]) else "OFF",
	], false)
	state_mutated.emit()
	refresh_hud()


func start_bioprint_batch(construct_id: String = "vascular_scaffold_01") -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.bio_labs.start_bioprint_batch(construct_id)
	if bool(res.get("ok", false)):
		show_toast("Started bioprint batch: %s." % construct_id, false)
		state_mutated.emit()
	else:
		show_toast("Bioprint batch blocked: %s." % str(res.get("reason", "error")), true)
	refresh_hud()
	return res


func sterilize_bioprinter() -> void:
	if sim == null:
		return
	sim.bio_labs.sterilize_bioprinter(sim.hazards)
	_sync_bio_labs_controls_from_sim()
	show_toast("Bioprinter sterile hood purged (sterility 100%).", false)
	state_mutated.emit()
	refresh_hud()


func apply_regen_controls(adapter_id: String, temp_c: float, co2_pct: float) -> void:
	if sim == null:
		return
	sim.bio_labs.set_regen_controls(adapter_id, temp_c, co2_pct)
	_sync_bio_labs_controls_from_sim()
	show_toast("Regen bench set: %s | %.1f C | %.1f%% CO2" % [
		str(sim.bio_labs.regen["selected_adapter"]),
		float(sim.bio_labs.regen["incubator_temp_c"]),
		float(sim.bio_labs.regen["incubator_co2_pct"]),
	], false)
	state_mutated.emit()
	refresh_hud()


func start_regen_assay() -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.bio_labs.start_regen_assay(sim.economy)
	if bool(res.get("ok", false)):
		show_toast("Started virtual-cell assay (%s)." % str(res.get("adapter_id", "")), false)
		state_mutated.emit()
	else:
		show_toast("Regen assay unavailable: %s." % str(res.get("reason", "error")), true)
	refresh_hud()
	return res


func refresh_regen_media() -> void:
	if sim == null:
		return
	sim.bio_labs.refresh_culture_media(sim.hazards)
	show_toast("Regen culture media refreshed (100% freshness, contamination cleared).", false)
	state_mutated.emit()
	refresh_hud()


func apply_womb_controls(redundancy_on: bool, threshold_v: float, hysteresis: float, perfusate_temp_c: float) -> void:
	if sim == null:
		return
	sim.bio_labs.set_womb_controls(redundancy_on, threshold_v, hysteresis, perfusate_temp_c)
	_sync_bio_labs_controls_from_sim()
	show_toast("Womb bench set: Redundancy %s | Thresh %.2f | Hyst %.2f | %.1f C" % [
		"ON" if bool(sim.bio_labs.womb["redundancy_enabled"]) else "OFF",
		float(sim.bio_labs.womb["failover_threshold_v"]),
		float(sim.bio_labs.womb["hysteresis_band"]),
		float(sim.bio_labs.womb["perfusate_temp_c"]),
	], false)
	state_mutated.emit()
	refresh_hud()


func reset_womb_latch() -> void:
	if sim == null:
		return
	sim.bio_labs.reset_womb_latch(sim.hazards)
	show_toast("Synthetic womb failover fault latch reset.", false)
	state_mutated.emit()
	refresh_hud()


func apply_diaper_controls(concept_id: String, force_n: float, dryer_temp_c: float, sensors_calibrated: bool) -> void:
	if sim == null:
		return
	sim.bio_labs.set_diaper_controls(concept_id, force_n, dryer_temp_c, sensors_calibrated)
	_sync_bio_labs_controls_from_sim()
	show_toast("Diaper bench set: %s | %.0f N | %.1f C | Cal=%s" % [
		str(sim.bio_labs.diaper["selected_concept"]),
		float(sim.bio_labs.diaper["actuator_force_n"]),
		float(sim.bio_labs.diaper["dryer_temp_c"]),
		"ON" if bool(sim.bio_labs.diaper["sensors_calibrated"]) else "OFF",
	], false)
	state_mutated.emit()
	refresh_hud()


func run_diaper_test_cycle() -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.run_diaper_test_cycle()
	if bool(res.get("passed", false)):
		show_toast("Diaper cycle PASSED (%s, +%.0f RP)." % [
			str(res.get("concept_id", "")),
			float(res.get("research_points_gained", 0.0)),
		], false)
	elif bool(res.get("jammed", false)):
		show_toast("Diaper cycle FAULT/JAM (%s): %s." % [
			str(res.get("concept_id", "")),
			str(res.get("reason", "fault")),
		], true)
	else:
		show_toast("Diaper cycle skipped: %s." % str(res.get("reason", "error")), true)
	state_mutated.emit()
	refresh_hud()
	return res


func clear_diaper_jam() -> void:
	if sim == null:
		return
	sim.bio_labs.clear_diaper_jam(sim.hazards)
	show_toast("Diaper prototype bench jam cleared.", false)
	state_mutated.emit()
	refresh_hud()


func restock_diaper_cartridges(count: int = 24) -> void:
	if sim == null:
		return
	sim.bio_labs.restock_diaper_cartridges(count)
	show_toast("Restocked +%d diaper test cartridges (total %d)." % [
		count,
		int(sim.bio_labs.diaper["cartridge_supplies"]),
	], false)
	state_mutated.emit()
	refresh_hud()


func set_kitchen_fridge_enabled(enabled: bool) -> void:
	if sim == null:
		return
	sim.kitchen.fridge_enabled = enabled
	_sync_kitchen_controls_from_sim()
	show_toast("Kitchen cold-chain fridge set %s." % ("ON" if enabled else "OFF (spoilage risk)"), not enabled)
	state_mutated.emit()
	refresh_hud()


func cook_meals(count: int) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.cook_meals(count)
	if bool(res.get("ok", false)):
		show_toast("Cooked %d meal(s) (stock: %.1f)." % [
			int(res.get("meals_cooked", 0)),
			float(res.get("prepared_meals", sim.kitchen.prepared_meals)),
		], false)
		state_mutated.emit()
	else:
		show_toast("Cooking failed: %s." % str(res.get("reason", "error")), true)
	refresh_hud()
	return res


func consume_meal() -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.consume_meal()
	if bool(res.get("ok", false)):
		show_toast("Meal consumed (Nutr %.0f%%, Stam %.0f%%)." % [
			sim.kitchen.crew_nutrition_pct,
			sim.kitchen.crew_stamina_pct,
		], false)
		state_mutated.emit()
	else:
		show_toast("No prepared meals available to eat.", true)
	refresh_hud()
	return res


func discard_spoiled_food() -> float:
	if sim == null:
		return 0.0
	var kg := sim.kitchen.discard_spoiled_food(sim.hazards)
	show_toast("Discarded %.1f kg spoiled food." % kg, false)
	state_mutated.emit()
	refresh_hud()
	return kg


func train_animal(animal_id: String, drill: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.recreation.train_animal(animal_id, drill)
	if bool(res.get("ok", false)):
		show_toast("Trained %s (%s): obedience %.0f%%." % [
			animal_id,
			drill,
			float(res.get("obedience_pct", 0.0)),
		], false)
		state_mutated.emit()
	else:
		show_toast("Animal drill failed: %s." % str(res.get("reason", "error")), true)
	refresh_hud()
	return res


func feed_animals() -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.feed_animals()
	if bool(res.get("ok", false)):
		show_toast("Fed %d companion animal(s) (%.2f kg food used)." % [
			int(res.get("animals_fed", 0)),
			float(res.get("food_kg_used", 0.0)),
		], false)
		state_mutated.emit()
	else:
		show_toast("Unable to feed animals: %s." % str(res.get("reason", "insufficient_food")), true)
	refresh_hud()
	return res


func toggle_animal_shelter(sheltered: bool) -> void:
	if sim == null:
		return
	sim.recreation.toggle_pen_shelter(sheltered)
	_sync_activities_controls_from_sim()
	show_toast("Animal pen shelter set %s." % ("ON (protected)" if sheltered else "OFF (open yard)"), not sheltered)
	state_mutated.emit()
	refresh_hud()


func set_sport_mode(mode: String) -> bool:
	if sim == null:
		return false
	var ok := sim.recreation.set_sport_mode(mode)
	if ok:
		show_toast("Sports court switched to %s." % mode.capitalize(), false)
		state_mutated.emit()
		refresh_hud()
	return ok


func kick_sports_ball(power: float = 10.0) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res: Dictionary
	if activity_entities != null:
		res = activity_entities.kick_ball(Vector3(0.0, 0.28, -1.0), power, false)
	else:
		res = sim.recreation.record_kick(power, false)
	if bool(res.get("ok", false)):
		show_toast("Kicked %s ball (power %.1f, rallies %d)." % [
			str(sim.recreation.sports["mode"]),
			power,
			int(sim.recreation.sports["rallies_completed"]),
		], false)
		state_mutated.emit()
	refresh_hud()
	return res


func set_gym_barbell_load(load_kg: float) -> void:
	if sim == null:
		return
	sim.recreation.set_barbell_load_kg(load_kg)
	if activity_entities != null:
		activity_entities.step_activities(0.0, Vector3(0.0, -999.0, 0.0))
	_sync_activities_controls_from_sim()
	show_toast("Barbell load set to %.0f kg." % float(sim.recreation.gym["barbell_load_kg"]), false)
	state_mutated.emit()
	refresh_hud()


func perform_gym_lift_set(load_kg: float, reps: int) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	sim.recreation.set_barbell_load_kg(load_kg)
	var res := sim.perform_lift_set(reps)
	if activity_entities != null:
		activity_entities.step_activities(0.0, Vector3(0.0, -999.0, 0.0))
		if bool(res.get("ok", false)):
			activity_entities.trigger_lift_animation()
	_sync_activities_controls_from_sim()
	if bool(res.get("overloaded", false)):
		show_toast("OVERLOAD STRAIN at %.0f kg x %d reps (fatigue %.0f%%)!" % [
			float(res.get("barbell_load_kg", load_kg)),
			reps,
			float(res.get("player_fatigue_pct", 0.0)),
		], true)
	elif bool(res.get("ok", false)):
		show_toast("Completed lift set: %.0f kg x %d reps (strength %.1f)." % [
			float(res.get("barbell_load_kg", load_kg)),
			int(res.get("reps_completed_delta", reps)),
			float(res.get("player_strength_index", 100.0)),
		], false)
	else:
		show_toast("Lift set failed: %s." % str(res.get("reason", "invalid_reps")), true)
	state_mutated.emit()
	refresh_hud()
	return res


func swap_robot_part(robot_id: String, slot: String, part_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.robots.swap_part(robot_id, slot, part_id, sim.economy)
	if bool(res.get("ok", false)):
		if main_ref != null and main_ref.has_method("sync_robot_visuals"):
			main_ref.call("sync_robot_visuals")
		var cost := float(res.get("cost_usd", 0.0))
		var msg := "Installed %s on %s (%s, $%.0f)." % [str(res.get("part_name", part_id)), robot_id, slot, cost]
		last_error_message = ""
		show_toast(msg, false)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
		_rebuild_workshop_slots()
		state_mutated.emit()
	else:
		var reason := str(res.get("reason", "swap_failed"))
		var err := "Part swap blocked (%s): dock robot at Workshop and ensure sufficient cash." % reason
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func repair_robot(robot_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.robots.repair_robot(robot_id, 100.0)
	if bool(res.get("ok", false)):
		var msg := "Repaired %s actuators & joints (wear 0%%)." % robot_id
		last_error_message = ""
		show_toast(msg, false)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Repair failed (%s): robot must be docked at Workshop." % str(res.get("reason", "error"))
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func set_workshop_robot_covering(robot_id: String, covering: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	if main_ref != null and main_ref.has_method("set_robot_covering"):
		res = main_ref.call("set_robot_covering", robot_id, covering)
	elif sim != null:
		res = sim.robots.set_robot_covering(robot_id, covering)
	if bool(res.get("ok", false)):
		var cov_out := str(res.get("covering", covering))
		var msg := "Updated %s covering to %s." % [robot_id, cov_out]
		last_error_message = ""
		show_toast(msg, false)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
	else:
		var reason := str(res.get("reason", "invalid_covering"))
		var err := "Covering change blocked (%s)." % reason
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_AMBER)
	refresh_hud()
	return res


func set_workshop_robot_covering_opacity(robot_id: String, opacity: float) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	if main_ref != null and main_ref.has_method("set_robot_covering_opacity"):
		res = main_ref.call("set_robot_covering_opacity", robot_id, opacity)
	elif sim != null:
		res = sim.set_robot_covering_opacity(robot_id, opacity)
	if bool(res.get("ok", false)):
		var pct := int(round(float(res.get("covering_opacity", opacity)) * 100.0))
		if _ws_opacity_label != null:
			_ws_opacity_label.text = "%d%%" % pct
		state_mutated.emit()
	refresh_hud()
	return res


func fabricate_workshop_covering(covering_id: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	if main_ref != null and main_ref.has_method("fabricate_covering"):
		res = main_ref.call("fabricate_covering", covering_id)
	elif sim != null:
		res = sim.fabricate_covering(covering_id)
	if bool(res.get("ok", false)):
		var msg := "Fabricated %s ($%.0f, %.1f kWh | Stock: %d)." % [
			covering_id,
			float(res.get("cost_usd", 0.0)),
			float(res.get("energy_kwh", 0.0)),
			int(res.get("inventory", 0)),
		]
		last_error_message = ""
		show_toast(msg, false)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Covering fabrication blocked (%s)." % str(res.get("reason", "error"))
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func fabricate_workshop_humanoid(
	display_name: String = "",
	archetype: String = "standard_anthro",
	role_focus: String = "general"
) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	var used_main := false
	if main_ref != null and main_ref.has_method("fabricate_humanoid"):
		res = main_ref.call("fabricate_humanoid", display_name, archetype, role_focus)
		used_main = true
	elif sim != null:
		res = sim.fabricate_humanoid(display_name, archetype, role_focus)
	if bool(res.get("ok", false)):
		var new_rid := str(res.get("robot_id", ""))
		if not new_rid.is_empty():
			_selected_workshop_robot = new_rid
		if _ws_custom_name_input != null:
			_ws_custom_name_input.text = ""
		if not used_main:
			rebuild_fleet_selectors(true)
		_rebuild_workshop_slots()
		var msg := "Fabricated %s (%s / %s | Fleet %d/%d)." % [
			new_rid,
			archetype,
			role_focus,
			int(res.get("count", 0)),
			int(res.get("max_fleet", RobotFleetSim.MAX_ROBOT_FLEET)),
		]
		last_error_message = ""
		show_toast(msg, false)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
		refresh_hud()
	else:
		var err := "Humanoid fabrication blocked (%s)." % str(res.get("reason", "error"))
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
		refresh_hud()
	return res


func decommission_workshop_robot(robot_id: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	var used_main := false
	if main_ref != null and main_ref.has_method("decommission_humanoid"):
		res = main_ref.call("decommission_humanoid", robot_id)
		used_main = true
	elif sim != null:
		res = sim.decommission_humanoid(robot_id)
	if bool(res.get("ok", false)):
		if not used_main:
			rebuild_fleet_selectors(true)
			_rebuild_workshop_slots()
		var ret_cov := str(res.get("returned_covering", ""))
		var ret_note := (" (returned %s to stock)" % ret_cov) if not ret_cov.is_empty() else ""
		var msg := "Decommissioned %s%s (Fleet %d/%d)." % [
			robot_id,
			ret_note,
			int(res.get("count", 0)),
			int(res.get("max_fleet", RobotFleetSim.MAX_ROBOT_FLEET)),
		]
		last_error_message = ""
		show_toast(msg, false)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_AMBER)
		state_mutated.emit()
		if not used_main:
			refresh_hud()
	else:
		var err := "Decommission blocked (%s)." % str(res.get("reason", "error"))
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
		refresh_hud()
	return res


func set_workshop_anthro_view_mode(mode: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "main_unavailable"}
	if main_ref != null and main_ref.has_method("set_anthro_view_mode"):
		res = main_ref.call("set_anthro_view_mode", mode)
	else:
		res = {"ok": AnthroRig.VALID_VIEW_MODES.has(mode.strip_edges().to_lower()), "anthro_view_mode": AnthroRig.normalize_view_mode(mode)}
	if bool(res.get("ok", false)):
		var msg := "Anthro view filter: %s." % str(res.get("anthro_view_mode", mode))
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_CYAN)
		state_mutated.emit()
	refresh_hud()
	return res


func set_workshop_robot_task(robot_id: String, task_id: String, disable_auto: bool = true) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	if main_ref != null and main_ref.has_method("set_robot_task"):
		res = main_ref.call("set_robot_task", robot_id, task_id, disable_auto)
	elif sim != null:
		res = sim.set_robot_task(robot_id, task_id, disable_auto)
	if bool(res.get("ok", false)):
		var nice := RobotVisual3D.get_task_badge_label(str(res.get("assigned_task", task_id)))
		var msg := "Assigned %s -> %s (Auto: %s)." % [
			robot_id,
			nice,
			"ON" if bool(res.get("auto_assign", false)) else "OFF",
		]
		last_error_message = ""
		show_toast(msg, false)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Task assignment failed (%s)." % str(res.get("reason", "invalid_task"))
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func set_workshop_robot_auto_assign(robot_id: String, enabled: bool) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	if main_ref != null and main_ref.has_method("set_robot_auto_assign"):
		res = main_ref.call("set_robot_auto_assign", robot_id, enabled)
	elif sim != null:
		res = sim.set_robot_auto_assign(robot_id, enabled)
	if bool(res.get("ok", false)):
		var msg := "Auto-Assign for %s set %s." % [robot_id, "ON" if enabled else "OFF"]
		last_error_message = ""
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_CYAN)
		state_mutated.emit()
	else:
		var err := "Auto-Assign update failed (%s)." % str(res.get("reason", "error"))
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func set_workshop_robot_pigments(robot_id: String, iris_pigment: String, hair_pigment: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	if main_ref != null and main_ref.has_method("set_robot_pigments"):
		res = main_ref.call("set_robot_pigments", robot_id, iris_pigment, hair_pigment)
	elif sim != null:
		res = sim.set_robot_pigments(robot_id, iris_pigment, hair_pigment)
	if bool(res.get("ok", false)):
		var msg := "Updated %s pigments: Iris %s | Hair %s." % [
			robot_id,
			str(res.get("iris_pigment", iris_pigment)),
			str(res.get("hair_pigment", hair_pigment)),
		]
		last_error_message = ""
		show_toast(msg, false)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Pigment update rejected (%s)." % str(res.get("reason", "invalid_pigment"))
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_AMBER)
	refresh_hud()
	return res


func run_workshop_humanoid_experiment(robot_id: String, experiment_id: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "reason": "sim_unavailable"}
	if main_ref != null and main_ref.has_method("run_humanoid_experiment"):
		res = main_ref.call("run_humanoid_experiment", robot_id, experiment_id)
	elif sim != null:
		res = sim.run_humanoid_experiment(robot_id, experiment_id)
	if bool(res.get("ok", false)):
		var run_d: Dictionary = res.get("run", {})
		var throttled := bool(run_d.get("thermal_throttle", false))
		var msg := "%s: %s" % [str(run_d.get("run_id", "exp")), str(run_d.get("summary", experiment_id))]
		last_error_message = ""
		show_toast(msg, throttled)
		if _ws_status_label != null:
			_ws_status_label.text = msg
			_ws_status_label.add_theme_color_override("font_color", COL_AMBER if throttled else COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Experiment failed (%s)." % str(res.get("reason", "error"))
		show_toast(err, true)
		if _ws_status_label != null:
			_ws_status_label.text = err
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func export_workshop_experiments_json(robot_id: String = "") -> String:
	var out := ""
	if main_ref != null and main_ref.has_method("export_experiment_runs_json"):
		out = str(main_ref.call("export_experiment_runs_json", robot_id))
	elif sim != null:
		out = sim.robots.export_experiment_runs_json(robot_id)
	_last_exported_experiments_json = out
	if not out.is_empty() and DisplayServer.get_name() != "headless" and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(out)
	var msg := "Exported experiment runs JSON (%d bytes)." % out.length()
	show_toast(msg, false)
	if _ws_status_label != null:
		_ws_status_label.text = msg
		_ws_status_label.add_theme_color_override("font_color", COL_CYAN)
	return out


func export_workshop_experiments_csv(robot_id: String = "") -> String:
	var out := ""
	if main_ref != null and main_ref.has_method("export_experiment_runs_csv"):
		out = str(main_ref.call("export_experiment_runs_csv", robot_id))
	elif sim != null:
		out = sim.robots.export_experiment_runs_csv(robot_id)
	_last_exported_experiments_csv = out
	if not out.is_empty() and DisplayServer.get_name() != "headless" and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(out)
	var msg := "Exported experiment runs CSV (%d bytes)." % out.length()
	show_toast(msg, false)
	if _ws_status_label != null:
		_ws_status_label.text = msg
		_ws_status_label.add_theme_color_override("font_color", COL_CYAN)
	return out


func build_lab_artifact_payload(lab_key: String = "workshop_experiments") -> Dictionary:
	var clean_key := lab_key.strip_edges().to_lower()
	var day_num := (sim.clock.day_index + 1) if sim != null else 1
	var sim_h := snappedf(sim.clock.sim_hours, 0.01) if sim != null else 0.0
	var biome := sim.biome_id if sim != null else BiomeConfig.DEFAULT_BIOME_ID
	if clean_key == "bioprinting":
		var bp_data: Dictionary = sim.bio_labs.bioprinting.duplicate(true) if (sim != null and sim.bio_labs != null) else {}
		var doc := {
			"schema": "living-settlement-sim/bioprinting-telemetry/1",
			"lab_key": "bioprinting",
			"day": day_num,
			"sim_hours": sim_h,
			"biome_id": biome,
			"simulation_only": true,
			"bioprinting": bp_data,
		}
		return {
			"lab_key": "bioprinting",
			"repo_id": "bioprinting-workbench",
			"filename": "bioprint-day%03d_batch.json" % day_num,
			"content": JSON.stringify(doc, "  "),
		}
	if clean_key == "regen":
		var rg_data: Dictionary = sim.bio_labs.regen.duplicate(true) if (sim != null and sim.bio_labs != null) else {}
		var doc := {
			"schema": "living-settlement-sim/regen-telemetry/1",
			"lab_key": "regen",
			"day": day_num,
			"sim_hours": sim_h,
			"biome_id": biome,
			"simulation_only": true,
			"scientific_review": "not_established_by_this_tool",
			"regen": rg_data,
		}
		return {
			"lab_key": "regen",
			"repo_id": "regen-workbench",
			"filename": "regen-day%03d_assay.json" % day_num,
			"content": JSON.stringify(doc, "  "),
		}
	if clean_key == "grow":
		var hydro_data: Dictionary = {}
		if sim != null and sim.hydro != null:
			hydro_data = {
				"ppfd_umol": snappedf(sim.hydro.ppfd_umol, 0.1),
				"photoperiod_h": snappedf(sim.hydro.photoperiod_h, 0.1),
				"target_temp_c": snappedf(sim.hydro.target_temp_c, 0.1),
				"actual_temp_c": snappedf(sim.hydro.actual_temp_c, 0.1),
				"target_rh_pct": snappedf(sim.hydro.target_rh_pct, 0.1),
				"actual_rh_pct": snappedf(sim.hydro.actual_rh_pct, 0.1),
				"vpd_kpa": snappedf(sim.hydro.vpd_kpa, 0.001),
				"irrigation_l_per_h": snappedf(sim.hydro.irrigation_l_per_h, 0.1),
				"salt_ec_ms": snappedf(sim.hydro.salt_ec_ms, 0.01),
				"co2_ppm": snappedf(sim.hydro.co2_ppm, 1.0),
				"crop_health_pct": snappedf(sim.hydro.crop_health_pct, 0.1),
				"biomass_kg": snappedf(sim.hydro.biomass_kg, 0.01),
				"harvested_food_kg": snappedf(sim.hydro.harvested_food_kg, 0.01),
				"rack_count": sim.hydro.rack_count,
				"visual_tint_state": sim.hydro.visual_tint_state,
			}
		var doc := {
			"schema": "living-settlement-sim/grow-telemetry/1",
			"lab_key": "grow",
			"day": day_num,
			"sim_hours": sim_h,
			"biome_id": biome,
			"simulation_only": true,
			"hydroponics": hydro_data,
		}
		return {
			"lab_key": "grow",
			"repo_id": "rural-florida-agriculture",
			"filename": "grow-day%03d_hydroponics.json" % day_num,
			"content": JSON.stringify(doc, "  "),
		}
	var payload_json := sim.robots.export_experiment_runs_json("") if sim != null else "{\"runs\":[]}"
	var run_count := sim.robots.experiment_runs.size() if (sim != null and sim.robots != null) else 0
	return {
		"lab_key": clean_key,
		"repo_id": "humanoid-robotics",
		"filename": "exp-day%03d_runs%03d.json" % [day_num, run_count],
		"content": payload_json,
	}


func request_save_experiment_artifact(lab_key: String = "workshop_experiments") -> Dictionary:
	var built := build_lab_artifact_payload(lab_key)
	var payload_json := str(built.get("content", ""))
	var filename := str(built.get("filename", "settlement_run.json"))
	var is_owner := (
		hub_client != null
		and hub_client.connection_state == "connected"
		and hub_client.authenticated
		and hub_client.role == "owner"
	)
	if not is_owner:
		var hint := HubClient.OFFLINE_ARTIFACT_HINT if (hub_client == null or hub_client.connection_state != "connected") else HubClient.OWNER_AUTH_ARTIFACT_HINT
		show_toast(hint, false)
		if _ws_status_label != null and (lab_key == "workshop_experiments" or lab_key == "workshop"):
			_ws_status_label.text = hint
			_ws_status_label.add_theme_color_override("font_color", COL_AMBER)
		return {
			"ok": false,
			"reason": "hub_offline",
			"lab_key": lab_key,
			"filename": filename,
			"payload_bytes": payload_json.length(),
		}
	_last_requested_artifact_filename = filename
	_last_artifact_dispatch_result = {}
	save_experiment_artifact_requested.emit(lab_key, payload_json)
	var async_or_unhandled := _last_artifact_dispatch_result.is_empty() or bool(_last_artifact_dispatch_result.get("async_pending", false))
	if async_or_unhandled:
		var ok_msg := "Queued %s (%d bytes) for Local Hub." % [filename, payload_json.length()]
		show_toast(ok_msg, false)
		if _ws_status_label != null and (lab_key == "workshop_experiments" or lab_key == "workshop"):
			_ws_status_label.text = ok_msg
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
	elif _ws_status_label != null and (lab_key == "workshop_experiments" or lab_key == "workshop"):
		if bool(_last_artifact_dispatch_result.get("ok", false)):
			var rel := str(_last_artifact_dispatch_result.get("relpath", filename))
			_ws_status_label.text = "Saved %s to live repo." % rel
			_ws_status_label.add_theme_color_override("font_color", COL_EMERALD)
		else:
			var err_s := str(_last_artifact_dispatch_result.get("error", _last_artifact_dispatch_result.get("reason", "artifact_save_failed")))
			_ws_status_label.text = "Artifact save failed: %s" % err_s
			_ws_status_label.add_theme_color_override("font_color", COL_RED)
	return {
		"ok": true,
		"reason": "queued",
		"lab_key": lab_key,
		"filename": filename,
		"payload_bytes": payload_json.length(),
	}


func _resolve_web_build_sim_sha_fallback() -> String:
	if OS.has_feature("web"):
		var win: Variant = JavaScriptBridge.get_interface("window")
		if win != null:
			var bm: Variant = win.__LIVING_SETTLEMENT_BUILD__
			if bm != null:
				var s := str(bm.simSha if bm.simSha != null else "").strip_edges().to_lower()
				if RobotFleetSim.is_valid_nonzero_hex_sha(s):
					return s
	return ""


func build_promotion_bundle(
	lab_key: String = "workshop_experiments",
	author_handle: String = "",
	notes: String = "",
	direction: String = "",
	sim_sha: String = "",
	repo_sha: String = ""
) -> Dictionary:
	if sim == null or sim.robots == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var clean_lab := lab_key.strip_edges().to_lower()
	if clean_lab.is_empty():
		clean_lab = "workshop_experiments"
	var repo_id := HubClient.map_lab_key_to_repo_id(clean_lab)
	if repo_id.is_empty():
		var raw_target := lab_key.strip_edges()
		if RobotFleetSim.REPO_PROMOTION_DIRECTIONS.has(raw_target):
			repo_id = raw_target
		else:
			repo_id = "humanoid-robotics"

	var allowed_dirs := RobotFleetSim.get_allowed_promotion_directions(repo_id)
	var default_dir := allowed_dirs[0] if not allowed_dirs.is_empty() else "benchmark_run"
	var resolved_dir := direction.strip_edges().to_lower()
	if resolved_dir.is_empty() and repo_id == "humanoid-robotics" and _ws_promote_direction_opt != null and _ws_promote_direction_opt.selected >= 0:
		resolved_dir = str(_ws_promote_direction_opt.get_item_metadata(_ws_promote_direction_opt.selected))
	if not allowed_dirs.has(resolved_dir):
		resolved_dir = default_dir

	var resolved_notes := notes
	if resolved_notes.strip_edges().is_empty() and repo_id == "humanoid-robotics" and _ws_promote_notes_input != null:
		resolved_notes = _ws_promote_notes_input.text

	var sim_res: Dictionary = {"sim_sha": "", "pinned": false, "source": "unpinned_offline"}
	if hub_client != null:
		sim_res = hub_client.resolve_sim_sha(sim_sha)
	else:
		var exp_s := sim_sha.strip_edges().to_lower()
		if RobotFleetSim.is_valid_nonzero_hex_sha(exp_s):
			sim_res = {"sim_sha": exp_s, "pinned": true, "source": "explicit"}
		else:
			var b_s := _resolve_web_build_sim_sha_fallback()
			if RobotFleetSim.is_valid_nonzero_hex_sha(b_s):
				sim_res = {"sim_sha": b_s, "pinned": true, "source": "build_manifest"}

	var resolved_repo_sha := ""
	if hub_client != null:
		resolved_repo_sha = hub_client.resolve_repo_sha(repo_id, repo_sha)
	elif RobotFleetSim.is_valid_nonzero_hex_sha(repo_sha):
		resolved_repo_sha = repo_sha.strip_edges().to_lower()
	else:
		resolved_repo_sha = RobotFleetSim.read_pinned_companion_repo_sha(repo_id)

	var is_hub_conn := (hub_client != null and hub_client.is_hub_connected())
	var author_mode := "single_user" if is_hub_conn else "external_contributor"
	var clean_handle := author_handle.strip_edges()
	if clean_handle.is_empty():
		clean_handle = "local-owner" if is_hub_conn else "external-contributor"

	var day_num := int(sim.clock.day_index) + 1
	var save_seed := "d%03d-h%.2f-c%.2f-f%d" % [day_num, float(sim.clock.sim_hours), float(sim.economy.cash_usd), sim.robots.robots.size()]
	var save_id := "save7-day%03d-%s" % [day_num, save_seed.sha256_text().substr(0, 8)]

	var custom_metrics: Dictionary = {}
	if repo_id == "bioprinting-workbench":
		var bp: Dictionary = sim.bio_labs.bioprinting if sim.bio_labs != null else {}
		custom_metrics = {
			"source_surface": "godot_bio_labs_panel",
			"day_count": day_num,
			"sim_hours": snappedf(float(sim.clock.sim_hours), 0.01),
			"biome_id": str(sim.biome_id),
			"nozzle_pressure_kpa": snappedf(float(bp.get("nozzle_pressure_kpa", 65.0)), 0.1),
			"printhead_temp_c": snappedf(float(bp.get("printhead_temp_c", 37.0)), 0.1),
			"uv_crosslink_mw_cm2": snappedf(float(bp.get("uv_crosslink_mw_cm2", 18.0)), 0.1),
			"sterile_hood_on": bool(bp.get("sterile_hood_on", true)),
			"completed_constructs": int(bp.get("completed_constructs", 0)),
			"claimsTissueViability": false,
			"claimsPrintability": false,
			"biologicalMaterialPresent": false,
			"clinicalOrSurgicalRelease": false,
			"publicationReviewStatus": "not-approved",
		}
	elif repo_id == "regen-workbench":
		var rg: Dictionary = sim.bio_labs.regen if sim.bio_labs != null else {}
		custom_metrics = {
			"source_surface": "godot_bio_labs_panel",
			"day_count": day_num,
			"sim_hours": snappedf(float(sim.clock.sim_hours), 0.01),
			"biome_id": str(sim.biome_id),
			"selected_adapter": str(rg.get("selected_adapter", "cellgemma")),
			"incubator_temp_c": snappedf(float(rg.get("incubator_temp_c", 37.0)), 0.1),
			"incubator_co2_pct": snappedf(float(rg.get("incubator_co2_pct", 5.0)), 0.1),
			"completed_assays": int(rg.get("completed_assays", 0)),
			"scientific_review": "not_established_by_this_tool",
			"confirmatory_claim_allowed": false,
			"physical_or_clinical_authorization": false,
			"clinical_or_cosmetic_intervention_authorized": false,
		}
	elif repo_id == "reversible-iris-color-change":
		custom_metrics = {
			"source_surface": "godot_bio_labs_panel",
			"day_count": day_num,
			"sim_hours": snappedf(float(sim.clock.sim_hours), 0.01),
			"biome_id": str(sim.biome_id),
			"human_intervention_authorized": false,
			"confirmatory_claim_allowed": false,
			"pooled_across_scenarios": false,
			"missing_strata_coerced_to_zero": false,
		}
	elif repo_id == "base-editing-hub":
		custom_metrics = {
			"source_surface": "godot_bio_labs_panel",
			"day_count": day_num,
			"sim_hours": snappedf(float(sim.clock.sim_hours), 0.01),
			"biome_id": str(sim.biome_id),
			"guide_design_or_protocol_provided": false,
			"personal_genome_accepted": false,
			"clinical_or_therapeutic_authorized": false,
			"confirmatory_claim_allowed": false,
		}
	elif repo_id == "anagen":
		custom_metrics = {
			"source_surface": "godot_bio_labs_panel",
			"day_count": day_num,
			"sim_hours": snappedf(float(sim.clock.sim_hours), 0.01),
			"biome_id": str(sim.biome_id),
			"authorizing": false,
			"human_owner_approval_required": true,
		}

	var payload_opts: Dictionary = {
		"repo_id": repo_id,
		"day_count": day_num,
		"sim_hours": float(sim.clock.sim_hours),
		"biome_id": str(sim.biome_id),
		"gravity_g": float(sim.get_biome_config().get("gravity_scale", 1.0)),
		"save_id": save_id,
		"sim_sha": str(sim_res.get("sim_sha", "")),
		"repo_sha": resolved_repo_sha,
		"author_handle": clean_handle,
		"author_mode": author_mode,
		"direction": resolved_dir,
		"notes": resolved_notes,
		"append_unpinned_note": true,
	}
	if not custom_metrics.is_empty():
		payload_opts["custom_metrics"] = custom_metrics

	var bundle := sim.robots.build_promotion_bundle_payload(payload_opts)
	var json_text := JSON.stringify(bundle, "  ", true)
	var cid := str(bundle.get("contribution_id", "contrib-run"))
	var pinned := bool(sim_res.get("pinned", false))
	var sim_sha_source := str(sim_res.get("source", "unpinned_offline"))
	var warn := ""
	if not pinned and str(bundle.get("sim_sha", "")) != "auto":
		warn = "Offline unexported build: fill/pin 40-hex sim_sha before opening a PR."
	return {
		"ok": true,
		"lab_key": clean_lab,
		"repo_id": repo_id,
		"contribution_id": cid,
		"filename": "%s.json" % cid,
		"bundle": bundle,
		"json_text": json_text,
		"sim_sha_pinned": pinned,
		"sim_sha_source": sim_sha_source,
		"sim_sha_warning": warn,
	}


func request_export_promotion_bundle(
	lab_key: String = "workshop_experiments",
	author_handle: String = "",
	notes: String = "",
	direction: String = "",
	sim_sha: String = "",
	repo_sha: String = ""
) -> Dictionary:
	var built := build_promotion_bundle(lab_key, author_handle, notes, direction, sim_sha, repo_sha)
	if not bool(built.get("ok", false)):
		return built
	var json_text := str(built.get("json_text", ""))
	var filename := str(built.get("filename", "settlement-contribution.json"))
	_last_exported_promotion_bundle_json = json_text
	if OS.get_name() != "headless" or DisplayServer.get_name() != "headless":
		DisplayServer.clipboard_set(json_text)
	var downloaded := false
	if OS.has_feature("web"):
		var win: Variant = JavaScriptBridge.get_interface("window")
		if win != null and win.__LIVING_SETTLEMENT_HUB__ != null and win.__LIVING_SETTLEMENT_HUB__.downloadContributionBundle != null:
			win.__LIVING_SETTLEMENT_HUB__.downloadContributionBundle(filename, json_text)
			downloaded = true
	export_promotion_bundle_requested.emit(lab_key, json_text)
	var warn := str(built.get("sim_sha_warning", ""))
	var msg := "Exported %s (%d bytes). Submit via PR or GitHub issue." % [filename, json_text.length()]
	if not warn.is_empty():
		msg = "%s %s" % [msg, warn]
	show_toast(msg, false)
	if _ws_status_label != null and (lab_key == "workshop_experiments" or lab_key == "workshop" or lab_key == "humanoid-robotics"):
		_ws_status_label.text = msg
		_ws_status_label.add_theme_color_override("font_color", COL_AMBER if not warn.is_empty() else COL_EMERALD)
	elif lab_key == "bioprinting" and _bp_promote_status_label != null:
		_bp_promote_status_label.text = msg
		_bp_promote_status_label.add_theme_color_override("font_color", COL_AMBER if not warn.is_empty() else COL_EMERALD)
	elif lab_key == "regen" and _regen_promote_status_label != null:
		_regen_promote_status_label.text = msg
		_regen_promote_status_label.add_theme_color_override("font_color", COL_AMBER if not warn.is_empty() else COL_EMERALD)
	built["downloaded"] = downloaded
	built["message"] = msg
	return built


func request_promote_run_direction(
	lab_key: String = "workshop_experiments",
	notes: String = "",
	direction: String = "",
	author_handle: String = "",
	sim_sha: String = "",
	repo_sha: String = "",
	auto_commit: bool = true
) -> Dictionary:
	var built := build_promotion_bundle(lab_key, author_handle, notes, direction, sim_sha, repo_sha)
	if not bool(built.get("ok", false)):
		return built
	var bundle_json := str(built.get("json_text", ""))
	var cid := str(built.get("contribution_id", "contrib-run"))
	var is_owner := (
		hub_client != null
		and hub_client.connection_state == "connected"
		and hub_client.authenticated
		and hub_client.role == "owner"
	)
	if not is_owner:
		var offline := (hub_client == null or hub_client.connection_state != "connected")
		var reason := "hub_offline" if offline else "owner_auth_required"
		var hint := HubClient.OFFLINE_PROMOTE_HINT if offline else HubClient.OWNER_AUTH_PROMOTE_HINT
		show_toast(hint, false)
		if _ws_status_label != null and (lab_key == "workshop_experiments" or lab_key == "workshop" or lab_key == "humanoid-robotics"):
			_ws_status_label.text = hint
			_ws_status_label.add_theme_color_override("font_color", COL_AMBER)
		elif lab_key == "bioprinting" and _bp_promote_status_label != null:
			_bp_promote_status_label.text = hint
			_bp_promote_status_label.add_theme_color_override("font_color", COL_AMBER)
		elif lab_key == "regen" and _regen_promote_status_label != null:
			_regen_promote_status_label.text = hint
			_regen_promote_status_label.add_theme_color_override("font_color", COL_AMBER)
		return {
			"ok": false,
			"reason": reason,
			"error": reason,
			"lab_key": lab_key,
			"contribution_id": cid,
			"bundle": built.get("bundle", {}),
			"payload_bytes": bundle_json.length(),
		}
	_last_promotion_dispatch_result = {}
	promote_run_direction_requested.emit(lab_key, bundle_json)
	if _last_promotion_dispatch_result.is_empty() and hub_client != null:
		_last_promotion_dispatch_result = hub_client.promote_contribution(lab_key, bundle_json, auto_commit)
	var async_or_unhandled := _last_promotion_dispatch_result.is_empty() or bool(_last_promotion_dispatch_result.get("async_pending", false))
	var target_promo_lbl: Label = null
	if lab_key == "bioprinting":
		target_promo_lbl = _bp_promote_status_label
	elif lab_key == "regen":
		target_promo_lbl = _regen_promote_status_label
	else:
		target_promo_lbl = _ws_status_label
	if async_or_unhandled:
		var ok_msg := "Queued promotion %s (%d bytes) for Local Hub." % [cid, bundle_json.length()]
		show_toast(ok_msg, false)
		if target_promo_lbl != null:
			target_promo_lbl.text = ok_msg
			target_promo_lbl.add_theme_color_override("font_color", COL_EMERALD)
	elif target_promo_lbl != null:
		if bool(_last_promotion_dispatch_result.get("ok", false)):
			var rel := str(_last_promotion_dispatch_result.get("relpath", cid + ".json"))
			target_promo_lbl.text = "Promoted %s onto settlement-sim/live." % rel
			target_promo_lbl.add_theme_color_override("font_color", COL_EMERALD)
		else:
			var err_s := str(_last_promotion_dispatch_result.get("error", _last_promotion_dispatch_result.get("reason", "promotion_failed")))
			target_promo_lbl.text = "Promotion failed: %s" % err_s
			target_promo_lbl.add_theme_color_override("font_color", COL_RED)
	return {
		"ok": true,
		"reason": "queued",
		"lab_key": lab_key,
		"contribution_id": cid,
		"bundle": built.get("bundle", {}),
		"dispatch_result": _last_promotion_dispatch_result,
		"payload_bytes": bundle_json.length(),
	}


func complete_freelance_contract(contract_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.economy.complete_freelance_contract(contract_id, sim.hazards, sim.clock.sim_hours)
	if bool(res.get("ok", false)):
		var hours_spent := float(res.get("hours_spent", 0.0))
		if hours_spent > 0.0:
			if main_ref != null and main_ref.has_method("advance_sim_hours"):
				main_ref.call("advance_sim_hours", hours_spent)
			else:
				sim.step_hours(hours_spent)
		var msg := "Contract complete: +$%.0f (%.1fh elapsed)." % [float(res.get("earned_usd", 0.0)), hours_spent]
		last_error_message = ""
		show_toast(msg, false)
		if _sat_status_label != null:
			_sat_status_label.text = msg
			_sat_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Contract unavailable: %s." % str(res.get("reason", "error"))
		show_toast(err, true)
		if _sat_status_label != null:
			_sat_status_label.text = err
			_sat_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func order_supply(item_id: String, qty: int = 1) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.economy.order_supply(item_id, qty, sim.clock.sim_hours, sim.weather)
	if bool(res.get("ok", false)):
		var delay_note := " [STORM DELAYED]" if bool(res.get("weather_delayed", false)) else ""
		var msg := "Ordered %dx %s ($%.0f, ETA %.0fh)%s." % [
			qty,
			item_id,
			float(res.get("cost_usd", 0.0)),
			float(res.get("lead_time_hours", 0.0)),
			delay_note,
		]
		last_error_message = ""
		show_toast(msg, false)
		if _sat_status_label != null:
			_sat_status_label.text = msg
			_sat_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Order failed for %s: %s (need $%.0f)." % [
			item_id,
			str(res.get("reason", "error")),
			float(res.get("cost_usd", 0.0)),
		]
		show_toast(err, true)
		if _sat_status_label != null:
			_sat_status_label.text = err
			_sat_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func unlock_research_milestone(milestone_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.economy.unlock_research_milestone(milestone_id)
	if bool(res.get("ok", false)):
		var msg := "Unlocked %s (-$%.0f/mo burn, +%.0f%% autonomy)." % [
			milestone_id,
			float(res.get("monthly_burn_reduction_usd", 0.0)),
			float(res.get("autonomy_bonus_pct", 0.0)),
		]
		last_error_message = ""
		show_toast(msg, false)
		if _sat_status_label != null:
			_sat_status_label.text = msg
			_sat_status_label.add_theme_color_override("font_color", COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Cannot unlock %s: %s." % [milestone_id, str(res.get("reason", "error"))]
		show_toast(err, true)
		if _sat_status_label != null:
			_sat_status_label.text = err
			_sat_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func run_surface_gig(gig_id: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_unavailable"}
	var res := sim.economy.run_surface_gig_outing(gig_id, sim.hazards, sim.clock.sim_hours)
	if bool(res.get("ok", false)):
		var hours_spent := float(res.get("hours_spent", 0.0))
		if hours_spent > 0.0:
			if main_ref != null and main_ref.has_method("advance_sim_hours"):
				main_ref.call("advance_sim_hours", hours_spent)
			else:
				sim.step_hours(hours_spent)
		var msg := "Gig complete: +$%.0f | %.1fh elapsed | Stealth Risk %.0f%%." % [
			float(res.get("earned_usd", 0.0)),
			hours_spent,
			float(res.get("stealth_risk_pct", sim.economy.surface_stealth_risk_pct)),
		]
		last_error_message = ""
		show_toast(msg, false)
		if _gig_status_label != null:
			_gig_status_label.text = msg
			_gig_status_label.add_theme_color_override("font_color", COL_AMBER if sim.economy.surface_stealth_risk_pct >= 60.0 else COL_EMERALD)
		state_mutated.emit()
	else:
		var err := "Gig outing failed: %s." % str(res.get("reason", "error"))
		show_toast(err, true)
		if _gig_status_label != null:
			_gig_status_label.text = err
			_gig_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_hud()
	return res


func export_save_json() -> String:
	if sim == null:
		return ""
	var raw := sim.serialize_save_json()
	if _save_json_text != null:
		_save_json_text.text = raw
	if _save_status_label != null:
		_save_status_label.text = "Exported deterministic save JSON (%d bytes)." % raw.length()
		_save_status_label.add_theme_color_override("font_color", COL_EMERALD)
	last_status_message = "Exported save JSON."
	return raw


func import_save_json(raw_json: String) -> Dictionary:
	var res: Dictionary = {"ok": false, "error": "Simulation unavailable"}
	if main_ref != null and main_ref.has_method("load_save_json"):
		res = main_ref.call("load_save_json", raw_json)
	elif sim != null:
		res = sim.load_save_json(raw_json)

	if bool(res.get("ok", false)):
		last_error_message = ""
		var ok_msg := "Save JSON loaded atomically (Day %d, $%.0f)." % [
			(sim.clock.day_index + 1) if sim != null else 1,
			sim.economy.cash_usd if sim != null else 0.0,
		]
		show_toast(ok_msg, false)
		if _save_status_label != null:
			_save_status_label.text = ok_msg
			_save_status_label.add_theme_color_override("font_color", COL_EMERALD)
		sync_controls_from_sim()
	else:
		var err_msg := "Invalid save JSON (live state untouched): %s" % str(res.get("error", "parse_error"))
		show_toast(err_msg, true)
		if _save_status_label != null:
			_save_status_label.text = err_msg
			_save_status_label.add_theme_color_override("font_color", COL_RED)
		refresh_hud()
	return res


func save_to_slot(slot_path: String = DEFAULT_SAVE_SLOT_PATH) -> Dictionary:
	if sim == null:
		return {"ok": false, "error": "sim_unavailable"}
	var raw := sim.serialize_save_json()
	var f := FileAccess.open(slot_path, FileAccess.WRITE)
	if f == null:
		var err := "Unable to write save slot: %s" % slot_path
		show_toast(err, true)
		if _save_status_label != null:
			_save_status_label.text = err
			_save_status_label.add_theme_color_override("font_color", COL_RED)
		return {"ok": false, "error": err}
	f.store_string(raw)
	f.close()
	if _save_json_text != null:
		_save_json_text.text = raw
	var msg := "Saved slot to %s (%d bytes)." % [slot_path, raw.length()]
	last_error_message = ""
	show_toast(msg, false)
	if _save_status_label != null:
		_save_status_label.text = msg
		_save_status_label.add_theme_color_override("font_color", COL_EMERALD)
	var hub_sync: Dictionary = {"local_only": true}
	if hub_client != null and hub_client.connection_state == "connected" and hub_client.authenticated and hub_client.role == "owner":
		var slot_id := "slot1"
		var base := slot_path.get_file().get_basename()
		if base.contains("slot"):
			var idx := base.find("slot")
			var cand := base.substr(idx)
			if HubClient.is_valid_slot_name(cand):
				slot_id = cand
		hub_sync = hub_client.save_slot_to_hub(slot_id, raw)
	return {"ok": true, "path": slot_path, "bytes": raw.length(), "hub_sync": hub_sync}


func load_from_slot(slot_path: String = DEFAULT_SAVE_SLOT_PATH) -> Dictionary:
	if not FileAccess.file_exists(slot_path):
		var err := "Save slot does not exist yet: %s" % slot_path
		show_toast(err, true)
		if _save_status_label != null:
			_save_status_label.text = err
			_save_status_label.add_theme_color_override("font_color", COL_RED)
		return {"ok": false, "error": err}
	var raw := FileAccess.get_file_as_string(slot_path)
	if _save_json_text != null:
		_save_json_text.text = raw
	return import_save_json(raw)


# ==============================================================================
# Live Refresh Loop
# ==============================================================================

func refresh_hud() -> void:
	_ensure_ui_built()
	if sim == null:
		return

	apply_responsive_mobile_layout()
	rebuild_fleet_selectors(false)
	_syncing_ui = true
	_refresh_top_bar()
	_refresh_hazard_ticker()
	_refresh_interact_prompt()
	_refresh_build_bar()

	match active_panel:
		"grow":
			_refresh_grow_console_readouts()
		"chat":
			_refresh_chat_drawer()
		"workshop":
			_refresh_workshop_panel()
		"satellite_desk":
			_refresh_satellite_panel()
		"gig":
			_refresh_gig_modal()
		"settings":
			_refresh_settings_panel()
		"bio_labs":
			_refresh_bio_labs_panel()
		"kitchen":
			_refresh_kitchen_panel()
		"activities":
			_refresh_activities_panel()
		"soft_contact":
			_refresh_soft_contact_panel()
		"biome":
			_refresh_biome_panel()
		"motor_lab":
			_refresh_motor_lab_panel()
		"lab_workbench":
			_refresh_lab_workbench_panel()
	_syncing_ui = false


func _refresh_top_bar() -> void:
	var day_num := sim.clock.day_index + 1
	var hour_int := int(floor(sim.clock.hour_of_day)) % 24
	var min_int := int(floor(fposmod(sim.clock.hour_of_day, 1.0) * 60.0)) % 60
	if _lbl_time != null:
		var pause_tag := " [PAUSED]" if sim.clock.paused else " (%.0fx)" % sim.clock.speed_scale
		_lbl_time.text = "Day %d  %02d:%02d%s" % [day_num, hour_int, min_int, pause_tag]

	for speed_key in _speed_buttons.keys():
		var btn := _speed_buttons[speed_key] as Button
		if btn == null:
			continue
		var is_cur := false
		if str(speed_key) == "pause":
			is_cur = sim.clock.paused or sim.clock.speed_scale <= 0.0
		else:
			is_cur = (not sim.clock.paused) and is_equal_approx(sim.clock.speed_scale, float(speed_key))
		_style_top_chip_button(btn, COL_AMBER if is_cur else COL_BORDER, is_cur)

	if _weather_option != null:
		var target_w_idx := -1
		var regime_w_idx := -1
		var seq_id := sim.weather.active_sequence_id
		for wi in range(WEATHER_OPTION_ITEMS.size()):
			var witem := WEATHER_OPTION_ITEMS[wi]
			var wid := str(witem["id"])
			if witem["kind"] == "sequence":
				var disabled := not sim.is_weather_sequence_allowed(wid)
				if _weather_option.is_item_disabled(wi) != disabled:
					_weather_option.set_item_disabled(wi, disabled)
				var item_tip := ""
				if disabled:
					var req_bid := sim.weather.get_required_biome(wid)
					var req_title := str(BiomeConfig.get_biome(req_bid, sim.get_catalog()).get("title", req_bid))
					item_tip = "Available only in %s." % req_title
				if _weather_option.get_item_tooltip(wi) != item_tip:
					_weather_option.set_item_tooltip(wi, item_tip)
				if not disabled and wid == seq_id:
					target_w_idx = wi
			elif wid == sim.weather.regime:
				regime_w_idx = wi
		if target_w_idx < 0:
			target_w_idx = regime_w_idx
		if target_w_idx >= 0 and _weather_option.selected != target_w_idx:
			_weather_option.select(target_w_idx)

	if _lbl_cash != null:
		_lbl_cash.text = "$%.0f (-$%.0f/mo)" % [sim.economy.cash_usd, sim.economy.monthly_net_burn_usd()]
		_lbl_cash.add_theme_color_override("font_color", COL_RED if sim.economy.cash_usd < 150.0 else COL_EMERALD)

	if _lbl_autonomy != null:
		var auto_pct := sim.get_closed_loop_autonomy_pct()
		_lbl_autonomy.text = "Autonomy %.0f%%" % auto_pct

	var soc := sim.power_water.battery_soc_kwh
	var cap := maxf(1.0, sim.power_water.battery_capacity_kwh)
	var soc_pct := clampf((soc / cap) * 100.0, 0.0, 100.0)
	if _lbl_battery != null:
		_lbl_battery.text = "Batt %.0f/%.0f kWh" % [soc, cap]
		var batt_col := COL_RED if (sim.power_water.breaker_tripped or soc <= 1.0) else (COL_AMBER if soc_pct <= 32.0 else COL_CYAN)
		_lbl_battery.add_theme_color_override("font_color", batt_col)
	if _bar_battery != null:
		_bar_battery.value = soc_pct
		var fill_col := COL_RED if (sim.power_water.breaker_tripped or soc <= 1.0) else (COL_AMBER if soc_pct <= 32.0 else COL_EMERALD)
		_bar_battery.add_theme_stylebox_override("fill", _make_panel_style(fill_col, fill_col, 3, 0))

	if _lbl_water != null:
		_lbl_water.text = "Water %.0f L" % sim.power_water.water_cistern_l
		var w_col := COL_RED if sim.power_water.water_cistern_l <= 1.0 else (COL_AMBER if sim.power_water.water_cistern_l <= sim.power_water.water_reserve_l else COL_CYAN)
		_lbl_water.add_theme_color_override("font_color", w_col)

	if _lbl_crops != null:
		_lbl_crops.text = "Crops %.0f%%" % sim.hydro.crop_health_pct
		var c_col := COL_RED if sim.hydro.crop_health_pct < 45.0 else (COL_AMBER if sim.hydro.crop_health_pct < 82.0 else COL_EMERALD)
		_lbl_crops.add_theme_color_override("font_color", c_col)

	if _btn_hub_status != null:
		var h_state := hub_client.connection_state if hub_client != null else "offline_static"
		var h_text := "Hub: Local Offline"
		var h_col := COL_BORDER
		var h_active := false
		match h_state:
			"connected":
				h_text = "Hub: Connected"
				h_col = COL_EMERALD
				h_active = true
			"unauthenticated":
				h_text = "Hub: Sign In"
				h_col = COL_AMBER
				h_active = true
			"connecting":
				h_text = "Hub: Connecting"
				h_col = COL_CYAN
				h_active = false
			"reconnecting":
				h_text = "Hub: Reconnecting"
				h_col = COL_AMBER
				h_active = false
			_:
				h_text = "Hub: Local Offline"
				h_col = COL_BORDER
				h_active = false
		_btn_hub_status.text = h_text
		_style_top_chip_button(_btn_hub_status, h_col, h_active)

	if _btn_camera != null and player != null:
		var mode_tag := "3rd" if player.camera_mode == "third_person" else "1st"
		_btn_camera.text = "[V] %s" % mode_tag

	if _btn_build != null and build_mode != null:
		_btn_build.text = "[B] Build*" if build_mode.active else "[B] Build"
		_style_top_chip_button(_btn_build, COL_EMERALD if build_mode.active else COL_BORDER, build_mode.active)

	if _btn_quality_badge != null and quality_manager != null:
		_btn_quality_badge.text = "[Esc] %s" % quality_manager.current_tier.to_upper()

	for pname in _panel_nav_buttons.keys():
		var pbtn := _panel_nav_buttons[pname] as Button
		if pbtn != null:
			var is_active := (str(pname) == active_panel)
			_style_top_chip_button(pbtn, COL_CYAN if is_active else COL_BORDER, is_active)

	if not active_panel.is_empty():
		_sync_top_clearance_offsets()


func _refresh_hazard_ticker() -> void:
	if _hazard_ticker == null or _hazard_list_box == null:
		return
	for ch in _hazard_list_box.get_children():
		_hazard_list_box.remove_child(ch)
		ch.queue_free()

	var hazards_list := sim.hazards.list_active()
	var breaker_tripped := sim.power_water.breaker_tripped
	if _btn_reset_breaker != null:
		_btn_reset_breaker.visible = breaker_tripped

	if hazards_list.is_empty() and not breaker_tripped:
		_hazard_ticker.visible = false
		return

	_hazard_ticker.visible = true
	var max_items := mini(hazards_list.size(), 6)
	for i in range(max_items):
		var h: Dictionary = hazards_list[i]
		var sev := str(h.get("severity", "amber")).to_upper()
		var zone := str(h.get("zone", "campus"))
		var msg := str(h.get("message", str(h.get("id", "hazard"))))
		var chip := PanelContainer.new()
		var is_red := (sev == "RED")
		chip.add_theme_stylebox_override(
			"panel",
			_make_panel_style(Color(0.22, 0.06, 0.08, 0.92) if is_red else Color(0.22, 0.15, 0.04, 0.92), COL_RED if is_red else COL_AMBER, 5, 1, 8, 4)
		)
		var lbl := Label.new()
		lbl.text = "[%s] [%s] %s" % [sev, zone, msg]
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.custom_minimum_size = Vector2(336.0, 0.0)
		lbl.add_theme_font_size_override("font_size", 12)
		lbl.add_theme_color_override("font_color", Color(1.0, 0.85, 0.85) if is_red else Color(1.0, 0.92, 0.72))
		chip.add_child(lbl)
		_hazard_list_box.add_child(chip)


func _refresh_interact_prompt() -> void:
	var blocked := (
		player == null
		or not active_panel.is_empty()
		or (build_mode != null and build_mode.active)
		or (hub_client != null and hub_client.workbench_open)
	)
	if _interact_prompt != null and _btn_interact_prompt != null:
		if blocked:
			_interact_prompt.visible = false
		else:
			var focused := player.get_focused_interactable()
			if focused.is_empty():
				_interact_prompt.visible = false
			else:
				var prompt_text := str(focused.get("prompt", ""))
				if prompt_text.is_empty():
					prompt_text = "[E] %s" % str(focused.get("label", "Interact"))
				_btn_interact_prompt.text = prompt_text
				_interact_prompt.visible = true

	if _workbench_prompt != null and _btn_workbench_prompt != null:
		if blocked or hub_client == null:
			_workbench_prompt.visible = false
			_workbench_prompt_repo_id = ""
		else:
			var p_pos := player.global_position if player.is_inside_tree() else player.position
			var nearest := hub_client.get_nearest_lab_zone(p_pos)
			if nearest.is_empty() or not (nearest.get("primary_repo", null) is Dictionary):
				_workbench_prompt.visible = false
				_workbench_prompt_repo_id = ""
			else:
				var prepo := nearest["primary_repo"] as Dictionary
				var rid := str(prepo.get("id", ""))
				var zrepos: Variant = nearest.get("repos", [])
				var extra_cnt := (zrepos as Array).size() - 1 if zrepos is Array else 0
				_workbench_prompt_repo_id = rid
				if extra_cnt > 0:
					_btn_workbench_prompt.text = "[F] Open %s workbench (+%d)" % [rid, extra_cnt]
				else:
					_btn_workbench_prompt.text = "[F] Open %s workbench" % rid
				_workbench_prompt.visible = true


func _refresh_grow_console_readouts() -> void:
	if _grow_readout_label == null:
		return
	var h := sim.hydro
	var est_kw := h.compute_electrical_load_kw(sim.clock.hour_of_day, 0.0)
	var health_hex := "#22c55e" if h.crop_health_pct >= 80.0 else ("#f59e0b" if h.crop_health_pct >= 40.0 else "#ef4444")
	_grow_readout_label.text = (
		"[b]Live Grow House Telemetry[/b]\n"
		+ "Actual Temp: [color=#38bdf8]%.1f C[/color] (Target %.1f C)   |   Actual RH: [color=#38bdf8]%.0f%%[/color] (Target %.0f%%)\n"
		+ "VPD: [color=#e2e8f0]%.2f kPa[/color]   |   Crop Health: [color=%s]%.1f%% (%s)[/color]\n"
		+ "Racks: %d   |   Live Biomass: %.2f kg   |   Harvested Food: %.2f kg\n"
		+ "Salt A: %.2f kg   |   Salt B: %.2f kg   |   Grime: %.1f%%   |   Load: %.2f kW"
	) % [
		h.actual_temp_c, h.target_temp_c, h.actual_rh_pct, h.target_rh_pct,
		h.vpd_kpa, health_hex, h.crop_health_pct, h.visual_tint_state.to_upper(),
		h.rack_count, h.biomass_kg, h.harvested_food_kg,
		h.salt_a_kg, h.salt_b_kg, h.grime_pct, est_kw,
	]

	if _grow_reset_breaker_btn != null:
		_grow_reset_breaker_btn.visible = sim.power_water.breaker_tripped

	if _grow_warnings_label != null:
		var lines: PackedStringArray = []
		for hz in sim.hazards.list_active():
			if str(hz.get("zone", "")) == "grow_room" or str(hz.get("id", "")).begins_with("crop_") or str(hz.get("id", "")) == "breaker_overload":
				var col := "#ef4444" if str(hz.get("severity", "")) == "red" else "#f59e0b"
				var sev_esc := _escape_bbcode(str(hz.get("severity", "amber")).to_upper())
				var msg_esc := _escape_bbcode(str(hz.get("message", "")))
				lines.append("[color=%s][lb]%s] %s[/color]" % [col, sev_esc, msg_esc])
		if lines.is_empty():
			_grow_warnings_label.text = "[color=#22c55e]No active grow-room hazards. All parameters editable without safety lockouts.[/color]"
		else:
			_grow_warnings_label.text = "\n".join(lines)
	_refresh_lab_experiment_strip("grow")


func _refresh_chat_drawer() -> void:
	if sim == null:
		return
	_refresh_chat_provider_controls()
	for rid in _chat_robot_buttons.keys():
		var btn := _chat_robot_buttons[rid] as Button
		if btn != null:
			var selected := (str(rid) == _selected_chat_robot)
			_style_chip_button(btn, COL_CYAN if selected else COL_BORDER, selected)

	var r := sim.robots.get_robot(_selected_chat_robot)
	if _chat_telemetry_label != null and not r.is_empty():
		var blocked_tag := "  [PATH BLOCKED: %s]" % str(r.get("path_blocked_reason", "")) if bool(r.get("path_blocked", false)) else ""
		_chat_telemetry_label.text = "%s | Zone: %s | Task: %s (%s) | Batt: %.0f/%.0f Wh | Temp: %.1f C | Wear: %.1f%%%s" % [
			str(r.get("name", _selected_chat_robot)),
			str(r.get("zone", "")),
			str(r.get("current_task", "idle")),
			str(r.get("state", "idle")),
			float(r.get("battery_wh", 0.0)),
			float(r.get("max_battery_wh", 1800.0)),
			float(r.get("motor_temp_c", 24.0)),
			float(r.get("wear_pct", 0.0)),
			blocked_tag,
		]

	if _chat_transcript != null and _rendered_chat_version != _chat_log_version:
		var lines: PackedStringArray = []
		if chat_log.is_empty():
			lines.append("[color=#9eb0c4]Type a command or tap a chip below (e.g. 'follow me', 'report your progress on drone fabrication', 'eclss status').[/color]")
		else:
			for entry in chat_log:
				var sender := _escape_bbcode(str(entry.get("sender", "")))
				var body := _escape_bbcode(str(entry.get("text", "")))
				var tool := _escape_bbcode(str(entry.get("tool_called", "")))
				var prov := _escape_bbcode(str(entry.get("provider_used", "")))
				if tool.is_empty():
					lines.append("[color=#38bdf8][b]%s:[/b][/color] %s" % [sender, body])
				elif not prov.is_empty():
					lines.append("[color=#22c55e][b]%s[/b][/color] [color=#9eb0c4](%s | %s)[/color]: %s" % [sender, prov, tool, body])
				else:
					lines.append("[color=#22c55e][b]%s[/b][/color] [color=#9eb0c4](%s)[/color]: %s" % [sender, tool, body])
		_chat_transcript.text = "\n".join(lines)
		_rendered_chat_version = _chat_log_version
		chat_transcript_render_count += 1


func _refresh_workshop_panel() -> void:
	if sim == null:
		return
	for rid in _ws_robot_buttons.keys():
		var btn := _ws_robot_buttons[rid] as Button
		if btn != null:
			var sel := (str(rid) == _selected_workshop_robot)
			_style_chip_button(btn, COL_CYAN if sel else COL_BORDER, sel)

	var fleet_summary := sim.robots.get_fleet_summary()
	var fleet_cnt := int(fleet_summary.get("count", 0))
	var max_fleet := int(fleet_summary.get("max_fleet", RobotFleetSim.MAX_ROBOT_FLEET))
	if _ws_fleet_count_label != null:
		_ws_fleet_count_label.text = "Fleet: %d / %d" % [fleet_cnt, max_fleet]
		_ws_fleet_count_label.add_theme_color_override("font_color", COL_AMBER if fleet_cnt >= max_fleet else COL_CYAN)
	if _ws_fabricate_humanoid_btn != null:
		_ws_fabricate_humanoid_btn.disabled = (fleet_cnt >= max_fleet)

	var r := sim.robots.get_robot(_selected_workshop_robot)
	if r.is_empty():
		return

	var is_fab_unit := bool(r.get("fabricated", false)) and not RobotFleetSim.CORE_ROBOT_IDS.has(_selected_workshop_robot)
	if _ws_decommission_btn != null:
		_ws_decommission_btn.visible = is_fab_unit
		_ws_decommission_btn.disabled = not is_fab_unit

	var docked := sim.robots.is_docked_at_workshop(_selected_workshop_robot)
	if _ws_dock_badge != null:
		if docked:
			_ws_dock_badge.text = "DOCKED AT WORKSHOP (READY FOR PART SWAPS & REPAIR)"
			_ws_dock_badge.add_theme_color_override("font_color", COL_EMERALD)
		else:
			_ws_dock_badge.text = "IN %s - CALL TO WORKSHOP TO SWAP PARTS OR REPAIR" % str(r.get("zone", "")).to_upper()
			_ws_dock_badge.add_theme_color_override("font_color", COL_AMBER)

	if _ws_telemetry_label != null:
		var skills_arr: Array = r.get("unlocked_skills", [])
		var skills_str := ", ".join(PackedStringArray(skills_arr)) if not skills_arr.is_empty() else "none"
		_ws_telemetry_label.text = "Unit: %s (%s / %s) | Mass: %.1f kg | Speed: %.2f m/s | Battery: %.0f/%.0f Wh | Motor Temp: %.1f C | Wear: %.1f%% | Cash: $%.0f\nSkills: %s" % [
			str(r.get("name", _selected_workshop_robot)),
			str(r.get("archetype", "standard_anthro")),
			str(r.get("role_focus", "general")),
			float(r.get("mass_kg", 0.0)),
			float(r.get("speed_mps", 1.6)),
			float(r.get("battery_wh", 0.0)),
			float(r.get("max_battery_wh", 1800.0)),
			float(r.get("motor_temp_c", 24.0)),
			float(r.get("wear_pct", 0.0)),
			sim.economy.cash_usd,
			skills_str,
		]

	var prev_sync := _syncing_ui
	_syncing_ui = true
	if _ws_charge_check != null:
		_ws_charge_check.button_pressed = bool(r.get("charging_enabled", true))

	var inv: Dictionary = sim.robots.covering_inventory
	var poly_stock := int(inv.get("printed_polymer", 0))
	var metal_stock := int(inv.get("printed_metal", 0))
	var skin_stock := int(inv.get("bioprinted_skin", 0))
	if _ws_covering_stock_label != null:
		_ws_covering_stock_label.text = "Covering Stock - Polymer: %d | Metal: %d | Bioprinted Skin: %d" % [
			poly_stock,
			metal_stock,
			skin_stock,
		]

	var cur_cov := sim.robots.get_robot_covering(_selected_workshop_robot)
	var cur_op := sim.robots.get_robot_covering_opacity(_selected_workshop_robot)
	if _ws_covering_opt != null:
		var fab_labels := {
			"printed_polymer": "3D-Printed Polymer Shell",
			"printed_metal": "CNC-Milled Metal Armor",
			"bioprinted_skin": "Bioprinted Vascular Skin + Hair",
		}
		for ci in range(WS_COVERING_IDS.size()):
			var cid := WS_COVERING_IDS[ci]
			if cid == "none":
				_ws_covering_opt.set_item_text(ci, "Uncovered Endoskeleton (Default)")
				_ws_covering_opt.set_item_disabled(ci, false)
			elif cid == "legacy_printed_shell":
				_ws_covering_opt.set_item_text(ci, "Legacy Printed Shell")
				_ws_covering_opt.set_item_disabled(ci, false)
			else:
				var avail := sim.robots.is_covering_available_for_robot(_selected_workshop_robot, cid)
				var base_lbl := str(fab_labels.get(cid, cid))
				var stk := int(inv.get(cid, 0))
				if avail:
					var worn_tag := " [Equipped]" if cur_cov == cid else ""
					_ws_covering_opt.set_item_text(ci, "%s (Stock: %d)%s" % [base_lbl, stk, worn_tag])
				else:
					_ws_covering_opt.set_item_text(ci, "%s (Fabricate first)" % base_lbl)
				_ws_covering_opt.set_item_disabled(ci, not avail)
		var cov_idx := WS_COVERING_IDS.find(cur_cov)
		if cov_idx >= 0 and cov_idx < _ws_covering_opt.item_count and _ws_covering_opt.selected != cov_idx:
			_ws_covering_opt.select(cov_idx)

	if _ws_opacity_slider != null:
		if absf(_ws_opacity_slider.value - cur_op) > 0.005:
			_ws_opacity_slider.value = cur_op
	if _ws_opacity_label != null:
		_ws_opacity_label.text = "%d%%" % int(round(cur_op * 100.0))

	if _ws_anthro_view_opt != null:
		var cur_view := "all"
		if main_ref != null and "anthro_view_mode" in main_ref:
			cur_view = str(main_ref.get("anthro_view_mode"))
		var view_idx := WS_ANTHRO_VIEW_IDS.find(cur_view)
		if view_idx >= 0 and view_idx < _ws_anthro_view_opt.item_count and _ws_anthro_view_opt.selected != view_idx:
			_ws_anthro_view_opt.select(view_idx)

	if _ws_task_opt != null:
		var cur_atask := str(r.get("assigned_task", "idle")).strip_edges().to_lower()
		var t_idx := WS_TASK_IDS.find(cur_atask)
		if t_idx < 0:
			t_idx = 0
		if _ws_task_opt.selected != t_idx:
			_ws_task_opt.select(t_idx)
	if _ws_auto_assign_check != null:
		_ws_auto_assign_check.button_pressed = bool(r.get("auto_assign", true))

	if _ws_iris_pigment_opt != null:
		var cur_iris := str(r.get("iris_pigment", RobotFleetSim.DEFAULT_IRIS_PIGMENT)).strip_edges().to_lower()
		var iris_idx := WS_IRIS_PIGMENT_IDS.find(cur_iris)
		if iris_idx < 0:
			iris_idx = 0
		if _ws_iris_pigment_opt.selected != iris_idx:
			_ws_iris_pigment_opt.select(iris_idx)
	if _ws_hair_pigment_opt != null:
		var cur_hair := str(r.get("hair_pigment", RobotFleetSim.DEFAULT_HAIR_PIGMENT)).strip_edges().to_lower()
		var hair_idx := WS_HAIR_PIGMENT_IDS.find(cur_hair)
		if hair_idx < 0:
			hair_idx = 0
		if _ws_hair_pigment_opt.selected != hair_idx:
			_ws_hair_pigment_opt.select(hair_idx)
	_syncing_ui = prev_sync

	if _ws_pigment_hint_label != null:
		var next_hint := (
			"Living iris & Anagen hair pigments active on Bioprinted Skin."
			if cur_cov == "bioprinted_skin"
			else "(applies when Bioprinted Skin is equipped; uncovered sensors stay glowing cyan)"
		)
		if _ws_pigment_hint_label.text != next_hint:
			_ws_pigment_hint_label.text = next_hint
		_ws_pigment_hint_label.add_theme_color_override("font_color", COL_EMERALD if cur_cov == "bioprinted_skin" else COL_MUTED)

	if _ws_covering_spec_label != null:
		_ws_covering_spec_label.text = _format_workshop_covering_spec(_selected_workshop_robot)
		_ws_covering_spec_label.add_theme_color_override("font_color", COL_EMERALD if cur_cov == "bioprinted_skin" else COL_CYAN)

	if _ws_exp_log_label != null:
		var runs_now: Array = sim.robots.get_experiment_runs("") if sim != null else []
		var last_rid := str((runs_now[runs_now.size() - 1] as Dictionary).get("run_id", "")) if not runs_now.is_empty() else ""
		var log_sig := "%d:%s" % [runs_now.size(), last_rid]
		if log_sig != _ws_exp_log_cache_sig:
			_ws_exp_log_cache_sig = log_sig
			var next_log := _format_workshop_experiment_log()
			if _ws_exp_log_label.text != next_log:
				_ws_exp_log_label.text = next_log

	if _ws_exp_save_repo_btn != null:
		var conn_state := hub_client.connection_state if hub_client != null else "offline_static"
		var is_hub_owner := (
			hub_client != null
			and hub_client.connection_state == "connected"
			and hub_client.authenticated
			and hub_client.role == "owner"
		)
		_ws_exp_save_repo_btn.disabled = not is_hub_owner
		if is_hub_owner:
			_ws_exp_save_repo_btn.tooltip_text = "Save experiment runs JSON to humanoid-robotics/experiments/settlement_artifacts/ on settlement-sim/live"
		elif conn_state == "offline_static" or conn_state == "connecting" or conn_state == "reconnecting":
			_ws_exp_save_repo_btn.tooltip_text = HubClient.OFFLINE_ARTIFACT_HINT
		else:
			_ws_exp_save_repo_btn.tooltip_text = HubClient.OWNER_AUTH_ARTIFACT_HINT
		if _ws_exp_promote_btn != null:
			_ws_exp_promote_btn.disabled = not is_hub_owner
			if is_hub_owner:
				_ws_exp_promote_btn.tooltip_text = "Promote verified settlement-sim/contribution/1 bundle onto settlement-sim/live"
			elif conn_state == "offline_static" or conn_state == "connecting" or conn_state == "reconnecting":
				_ws_exp_promote_btn.tooltip_text = HubClient.OFFLINE_PROMOTE_HINT
			else:
				_ws_exp_promote_btn.tooltip_text = HubClient.OWNER_AUTH_PROMOTE_HINT

	if _ws_anthro_mode_label != null:
		if anthro_bridge != null and anthro_bridge.is_exact_wrap_active():
			_ws_anthro_mode_label.text = "Anthro Mode: MuJoCo Exact Tendons"
			_ws_anthro_mode_label.add_theme_color_override("font_color", COL_EMERALD)
		else:
			_ws_anthro_mode_label.text = "Anthro Mode: Kinematic Preview"
			_ws_anthro_mode_label.add_theme_color_override("font_color", COL_CYAN)

	var installed: Dictionary = r.get("installed_parts", {})
	var part_cat := sim.robots.get_part_catalog()
	for slot in RobotFleetSim.PART_SLOTS:
		var cur_id := str(installed.get(slot, ""))
		var cur_name := str((part_cat.get(cur_id, {}) as Dictionary).get("name", cur_id))
		var lbl := _ws_slot_current_labels.get(slot, null) as Label
		if lbl != null:
			lbl.text = "%s: %s" % [slot.replace("_", " ").capitalize(), cur_name]


func _format_workshop_covering_spec(robot_id: String) -> String:
	if sim == null:
		return "Uncovered: +10% Telemetry | +12% Cooling"
	var spec := sim.robots.get_covering_specialization(robot_id)
	var cov := str(spec.get("covering", "none"))
	match cov:
		"printed_metal":
			return "Printed Metal: -45% Wear | +25% Maint | +15% Fab"
		"printed_polymer":
			return "Printed Polymer: -25% Wear | +15% Crops | +12% Fab"
		"bioprinted_skin":
			var heal := float(spec.get("passive_heal_pct_per_h", 0.0))
			if heal > 0.0:
				return "Bioprinted Skin: +18%% Bio Care | Passive Healing (%.1f%%/h)" % heal
			return "Bioprinted Skin: +18% Bio Care | Passive Healing (perfusion <60%)"
		"legacy_printed_shell":
			return "Legacy Printed Shell: Baseline Specs (1.0x)"
		_:
			return "Uncovered: +10% Telemetry | +12% Cooling"


func _format_workshop_experiment_log() -> String:
	if sim == null:
		return "No experiment runs yet."
	var runs := sim.robots.get_experiment_runs("")
	if runs.is_empty():
		return "No experiment runs yet. Run any benchmark above to record quantitative metrics."
	var lines: PackedStringArray = []
	var start_idx := runs.size() - 1
	var stop_idx := maxi(0, runs.size() - 12)
	for i in range(start_idx, stop_idx - 1, -1):
		var d: Dictionary = runs[i]
		var run_id := str(d.get("run_id", ""))
		var rname := str(d.get("robot_name", str(d.get("robot_id", ""))))
		var exp_id := str(d.get("experiment_id", ""))
		var grav := float(d.get("gravity_g", 1.0))
		var summ := str(d.get("summary", ""))
		var thr := bool(d.get("thermal_throttle", false))
		var thr_tag := " [THROTTLED]" if (thr and not summ.contains("THROTTLED")) else ""
		lines.append("%s | %s | %s (%.2fg) | %s%s" % [run_id, rname, exp_id, grav, summ, thr_tag])
	return "\n".join(lines)


func _refresh_satellite_panel() -> void:
	if sim == null:
		return
	var econ := sim.economy
	if _sat_status_badge != null:
		if econ.satellite_internet_online:
			_sat_status_badge.text = "SATELLITE UPLINK: ONLINE ($%.0f / 30d)" % econ.satellite_bill_usd_per_30d
			_sat_status_badge.add_theme_color_override("font_color", COL_EMERALD)
		else:
			_sat_status_badge.text = "SATELLITE UPLINK: SUSPENDED - PAY BILL TO RESTORE REMOTE CONTRACTS"
			_sat_status_badge.add_theme_color_override("font_color", COL_RED)

	if _sat_pay_bill_btn != null:
		_sat_pay_bill_btn.visible = (not econ.satellite_internet_online) or econ.sat_bill_unpaid
		_sat_pay_bill_btn.text = "Pay Sat Bill ($%.0f)" % econ.satellite_bill_usd_per_30d

	if _sat_metrics_label != null:
		_sat_metrics_label.text = "Cash: $%.0f   |   Monthly Net Burn: $%.0f/mo   |   Research: %.1f RP   |   Reagent Kits: %.1f   |   Autonomy: %.0f%%" % [
			econ.cash_usd,
			econ.monthly_net_burn_usd(),
			econ.research_points,
			float(econ.consumable_stocks.get("reagents_kits", 0.0)),
			sim.get_closed_loop_autonomy_pct(),
		]

	var cons_cat := econ.get_consumable_catalog()
	var delayed := sim.weather.is_delivery_delayed()
	var delay_mult := (1.75 if sim.weather.regime == "hurricane_squall" else 1.5) if delayed else 1.0
	if _sat_storm_banner != null:
		_sat_storm_banner.visible = delayed
		if delayed:
			var mult_label := "1.75x" if delay_mult > 1.6 else "1.5x"
			_sat_storm_banner.text = "WEATHER DELAY (%s): Supply shipments delayed %s!" % [
				sim.weather.get_delivery_delay_label(),
				mult_label,
			]
	for cid in cons_cat.keys():
		var cid_str := str(cid)
		var stock_lbl := _sat_consumable_stock_labels.get(cid_str, null) as Label
		if stock_lbl != null:
			stock_lbl.text = "Stock: %.1f" % float(econ.consumable_stocks.get(cid_str, 0.0))
		var eta_lbl := _sat_consumable_eta_labels.get(cid_str, null) as Label
		if eta_lbl != null:
			var base_lead := float((cons_cat[cid] as Dictionary).get("lead_time_hours", 72.0))
			eta_lbl.text = "ETA %.0fh" % (base_lead * delay_mult)

	if _sat_pending_box != null:
		for ch in _sat_pending_box.get_children():
			_sat_pending_box.remove_child(ch)
			ch.queue_free()
		if econ.pending_deliveries.is_empty():
			var empty_lbl := Label.new()
			empty_lbl.text = "No pending shipments in transit."
			empty_lbl.add_theme_color_override("font_color", COL_MUTED)
			empty_lbl.add_theme_font_size_override("font_size", 12)
			_sat_pending_box.add_child(empty_lbl)
		else:
			for order in econ.pending_deliveries:
				var ol := Label.new()
				var d_tag := " [STORM DELAYED]" if bool(order.get("weather_delayed", false)) else ""
				ol.text = "- %dx %s (%.0f units) - %.1fh remaining%s" % [
					int(order.get("qty", 1)),
					str(order.get("item_id", "")),
					float(order.get("units_total", 0.0)),
					float(order.get("remaining_h", 0.0)),
					d_tag,
				]
				ol.add_theme_font_size_override("font_size", 12)
				ol.add_theme_color_override("font_color", COL_AMBER if bool(order.get("weather_delayed", false)) else COL_CYAN)
				_sat_pending_box.add_child(ol)

	for mid in _sat_milestone_buttons.keys():
		var mid_str := str(mid)
		var unlocked := econ.completed_milestones.has(mid_str)
		var mbtn := _sat_milestone_buttons[mid_str] as Button
		var mlbl := _sat_milestone_status_labels.get(mid_str, null) as Label
		if mbtn != null:
			mbtn.text = "UNLOCKED" if unlocked else "Unlock Milestone"
			mbtn.disabled = unlocked
		if mlbl != null:
			mlbl.text = "ACTIVE" if unlocked else "LOCKED"
			mlbl.add_theme_color_override("font_color", COL_EMERALD if unlocked else COL_MUTED)


func _refresh_gig_modal() -> void:
	if sim == null:
		return
	var stealth := sim.economy.surface_stealth_risk_pct
	if _gig_stealth_bar != null:
		_gig_stealth_bar.value = stealth
		var col := COL_RED if stealth >= 85.0 else (COL_AMBER if stealth >= 60.0 else COL_EMERALD)
		_gig_stealth_bar.add_theme_stylebox_override("fill", _make_panel_style(col, col, 4, 0))
	if _gig_stealth_label != null:
		var warn := ""
		if stealth >= 85.0:
			warn = " - CRITICAL SCRUTINY (1.5x evasion time; still allowed, no lockout)"
		elif stealth >= 60.0:
			warn = " - ELEVATED SCRUTINY (1.25x evasion time)"
		else:
			warn = " - Concealment low profile"
		_gig_stealth_label.text = "Surface Stealth Exposure: %.0f%%%s" % [stealth, warn]
		_gig_stealth_label.add_theme_color_override("font_color", COL_RED if stealth >= 85.0 else (COL_AMBER if stealth >= 60.0 else COL_EMERALD))


func _refresh_build_bar() -> void:
	if _build_bar == null or build_mode == null:
		return
	_build_bar.visible = build_mode.active and active_panel.is_empty()
	if not _build_bar.visible:
		return

	if _build_snap_btn != null:
		_build_snap_btn.text = "[G] Snap: %s" % ("ON" if build_mode.grid_snap_enabled else "OFF")
		_style_chip_button(_build_snap_btn, COL_EMERALD if build_mode.grid_snap_enabled else COL_BORDER, build_mode.grid_snap_enabled)

	for bid in _build_item_buttons.keys():
		var btn := _build_item_buttons[bid] as Button
		if btn != null:
			var sel := (str(bid) == build_mode.selected_type_id)
			_style_chip_button(btn, COL_CYAN if sel else COL_BORDER, sel)

	if _build_preview_label != null:
		var info := build_mode.get_preview_info()
		var cost := float(info.get("cost_usd", 0.0))
		var afford := bool(info.get("affordable", true))
		var lvl_ok := bool(info.get("level_valid", true))
		var p_delta := float(info.get("power_kw_delta", 0.0))
		var dirty_n := int(info.get("dirty_chunk_count", 0))
		var warns: Array = info.get("warnings", [])
		var warn_txt := ", ".join(PackedStringArray(warns)) if not warns.is_empty() else "none"
		var cost_col := "#22c55e" if afford else "#ef4444"
		var lvl_col := "#38bdf8" if lvl_ok else "#ef4444"
		var warn_col := "#f59e0b" if not warns.is_empty() else "#9eb0c4"
		_build_preview_label.text = (
			"[b]%s[/b]  |  Level: [color=%s]%s[/color]  |  Cost: [color=%s]$%.0f (%s)[/color]  |  Power: %+.2f kW  |  Dirty Chunks: %d  |  Warnings: [color=%s]%s[/color]"
		) % [
			_escape_bbcode(str(info.get("name", build_mode.selected_type_id))),
			lvl_col,
			_escape_bbcode(str(info.get("level", build_mode.ghost_level))),
			cost_col,
			cost,
			"OK" if afford else "INSUFFICIENT CASH",
			p_delta,
			dirty_n,
			warn_col,
			_escape_bbcode(warn_txt),
		]


func _refresh_settings_panel() -> void:
	if quality_manager != null:
		for tier in _settings_quality_buttons.keys():
			var btn := _settings_quality_buttons[tier] as Button
			if btn != null:
				var is_cur := (str(tier) == quality_manager.current_tier)
				_style_chip_button(btn, COL_EMERALD if is_cur else COL_BORDER, is_cur)

	var vtier := sim.visual_asset_tier if sim != null else "tier1"
	var t1_count := _get_tier1_loaded_count()
	var is_tier1 := (vtier == "tier1")
	if _visual_tier1_btn != null:
		_style_chip_button(_visual_tier1_btn, COL_EMERALD if is_tier1 else COL_BORDER, is_tier1)
	if _visual_tier0_btn != null:
		_style_chip_button(_visual_tier0_btn, COL_AMBER if not is_tier1 else COL_BORDER, not is_tier1)
	if _visual_tier_status_label != null:
		if is_tier1:
			_visual_tier_status_label.text = "Active: Tier-1 PBR GLB (%d instances)" % t1_count
			_visual_tier_status_label.add_theme_color_override("font_color", COL_EMERALD)
		else:
			_visual_tier_status_label.text = "Active: Tier-0 Blockout (%d PBR instances)" % t1_count
			_visual_tier_status_label.add_theme_color_override("font_color", COL_AMBER)


func _get_tier1_loaded_count() -> int:
	if main_ref != null:
		if main_ref.has_method("get_total_tier1_loaded_count"):
			return int(main_ref.call("get_total_tier1_loaded_count"))
		var wb_raw: Variant = main_ref.get("world_builder")
		if wb_raw is WorldBuilder:
			return (wb_raw as WorldBuilder).tier1_visual_instance_count
	return 0


func _get_soft_contact_state_dict() -> Dictionary:
	if main_ref != null and main_ref.has_method("get_soft_contact_state"):
		var st: Variant = main_ref.call("get_soft_contact_state")
		if st is Dictionary:
			return st as Dictionary
	if mujoco_bridge != null:
		return mujoco_bridge.get_state()
	if sim != null and sim.soft_contact != null:
		return sim.soft_contact.get_state_summary()
	return {}


func _format_soft_contact_backend_label(backend_mode: String, version_str: String) -> String:
	var ver := version_str if not version_str.is_empty() else "4.1.0"
	match backend_mode:
		"mujoco_wasm_worker":
			return "Backend: MuJoCo %s WASM Worker" % ver
		"local_mujoco_sidecar":
			return "Backend: Local MuJoCo Sidecar"
		_:
			return "Backend: Analytical Soft-Contact Fallback"


func _refresh_soft_contact_panel() -> void:
	if sim == null or sim.soft_contact == null:
		return
	var st := _get_soft_contact_state_dict()
	var active_bid := str(st.get("active_bench_id", sim.soft_contact.active_bench_id))
	var backend_mode := str(st.get("backend_mode", sim.soft_contact.backend_mode))
	var mj_ver := str(st.get("mujoco_version", sim.soft_contact.mujoco_version))
	var bench_title := str(st.get("bench_title", active_bid))
	var anchor_zone := str(st.get("anchor_zone", "bioprinting_lab"))
	var threshold_n := maxf(0.1, float(st.get("hazard_threshold_n", 12.0)))
	var hazard_label := str(st.get("hazard_label", "Soft-Contact Overload"))
	var contact_f := float(st.get("contact_force_n", 0.0))
	var peak_f := float(st.get("peak_force_n", 0.0))
	var pressure_kpa := float(st.get("contact_pressure_kpa", 0.0))
	var indent_mm := float(st.get("indentation_mm", 0.0))
	var ncon_val := int(st.get("ncon", 0))
	var steps_val := int(st.get("step_count", 0))
	var sim_t := float(st.get("sim_time_s", 0.0))
	var slip_val := bool(st.get("slip_detected", false))
	var fault_val := bool(st.get("fault_active", false))
	var fault_reason := str(st.get("fault_reason", ""))
	var passed_val := int(st.get("passed_trials", 0))
	var faulted_val := int(st.get("faulted_trials", 0))
	var is_running := bool(st.get("running", sim.soft_contact.running))
	var status_msg := str(st.get("status_message", ""))

	# Backend status pill
	if _sc_backend_label != null:
		_sc_backend_label.text = _format_soft_contact_backend_label(backend_mode, mj_ver)
		var pill_col := COL_EMERALD if backend_mode == "mujoco_wasm_worker" else (COL_CYAN if backend_mode == "local_mujoco_sidecar" else COL_AMBER)
		_sc_backend_label.add_theme_color_override("font_color", pill_col)
		if _sc_backend_pill != null:
			_sc_backend_pill.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.12, 0.17, 0.96), pill_col, 6, 1, 8, 4))

	# Bench selector buttons highlight
	for bid in _sc_bench_buttons.keys():
		var bbtn := _sc_bench_buttons[bid] as Button
		if bbtn != null:
			var sel := (str(bid) == active_bid)
			_style_chip_button(bbtn, COL_CYAN if sel else COL_BORDER, sel)

	if _sc_bench_info_label != null:
		_sc_bench_info_label.text = "%s | Zone: %s | Limit: %.1f N (%s)" % [
			bench_title,
			anchor_zone,
			threshold_n,
			hazard_label,
		]

	# Control mode selector buttons & Colab neural policy provenance (cached by dirty signature)
	var ctrl_mode := str(st.get("control_mode", sim.soft_contact.control_mode))
	var pol_loaded := bool(st.get("policy_loaded", sim.soft_contact.is_active_policy_available()))
	var pol_err := str(st.get("policy_error", sim.soft_contact.get_active_policy_error()))
	var mode_sig := "%s|%s|%s|%s|%s|%s" % [active_bid, ctrl_mode, "1" if pol_loaded else "0", pol_err, backend_mode, mj_ver]
	if mode_sig != _sc_mode_cache_sig:
		var was_forced_demote := (
			_sc_last_rendered_mode == "neural_policy"
			and _sc_last_rendered_pol_avail
			and not pol_loaded
			and ctrl_mode == "manual_baseline"
		)
		_sc_mode_cache_sig = mode_sig
		_sc_last_rendered_mode = ctrl_mode
		_sc_last_rendered_pol_avail = pol_loaded
		var err_copy := _humanize_policy_error(pol_err)
		if was_forced_demote:
			show_toast(str(err_copy.get("toast", "Neural policy unavailable - Manual active.")), true)
		for mid in _sc_mode_buttons.keys():
			var mbtn := _sc_mode_buttons[mid] as Button
			if mbtn != null:
				var mstr := str(mid)
				var msel := (mstr == ctrl_mode)
				var mcol := COL_EMERALD if (mstr == "neural_policy" and msel) else (COL_CYAN if msel else COL_BORDER)
				_style_chip_button(mbtn, mcol, msel)
				mbtn.set_pressed_no_signal(msel)
				if mstr == "neural_policy":
					if not pol_loaded and mbtn.has_focus() and _sc_mode_buttons.has("manual_baseline"):
						var man_focus_btn := _sc_mode_buttons["manual_baseline"] as Button
						if man_focus_btn != null and man_focus_btn.is_inside_tree():
							man_focus_btn.grab_focus()
					mbtn.disabled = not pol_loaded
					if not pol_loaded:
						var unavail_msg := "Trained Neural Policy unavailable: %s" % str(err_copy.get("detail", "No validated policy bundle is loaded for this bench."))
						mbtn.tooltip_text = unavail_msg
						mbtn.accessibility_description = unavail_msg
					else:
						var neur_msg := "Closed-loop Colab MuJoCo 4.1.0 MLP policy. Force/Speed/Compliance sliders act as target setpoints and physical perturbations."
						mbtn.tooltip_text = neur_msg
						mbtn.accessibility_description = neur_msg
				else:
					var man_msg := "Open-loop manual actuation. Force/Speed/Compliance sliders drive unclamped bench actuators directly (0..200 N)."
					mbtn.tooltip_text = man_msg
					mbtn.accessibility_description = man_msg
		if _sc_policy_provenance_label != null:
			var prov_d: Dictionary = st.get("policy_provenance", {}) as Dictionary if st.get("policy_provenance", null) is Dictionary else sim.soft_contact.get_bench_policy_summary(active_bid)
			var engine_note := "MuJoCo %s WASM" % mj_ver if backend_mode == "mujoco_wasm_worker" else ("MuJoCo %s Sidecar" % mj_ver if backend_mode == "local_mujoco_sidecar" else "Analytical Fallback")
			var active_prefix := ""
			if ctrl_mode == "neural_policy" and pol_loaded:
				active_prefix = "Active: Trained Neural Policy (%s)" % engine_note
			elif pol_loaded:
				active_prefix = "Active: Manual (Baseline) (%s) | Available" % engine_note
			else:
				active_prefix = "Active: Manual (Baseline) (%s) | Policy Unavailable" % engine_note
			var prov_body := str(prov_d.get("text", "No validated neural policy loaded.")) if pol_loaded else str(err_copy.get("detail", "No validated policy bundle is loaded for this bench."))
			_sc_policy_provenance_label.text = "%s: %s" % [active_prefix, prov_body]
			var prov_col := COL_EMERALD if (ctrl_mode == "neural_policy" and pol_loaded) else (COL_AMBER if not pol_loaded else COL_MUTED)
			_sc_policy_provenance_label.add_theme_color_override("font_color", prov_col)

	# Play / Pause button
	if _sc_play_pause_btn != null:
		_sc_play_pause_btn.text = "Pause" if is_running else "Play"
		_style_chip_button(_sc_play_pause_btn, COL_AMBER if is_running else COL_EMERALD, true)

	# Contact force progress bar (green -> amber -> red as force approaches/exceeds threshold)
	var max_f := maxf(contact_f, peak_f)
	var force_ratio := max_f / threshold_n
	var near_limit := force_ratio >= (0.8 - 1e-6)
	var force_pct := clampf(force_ratio * 100.0, 0.0, 100.0)
	var force_col := COL_RED if (fault_val or force_ratio >= 1.0) else (COL_AMBER if near_limit else COL_EMERALD)
	if _sc_force_readout_label != null:
		_sc_force_readout_label.text = "Contact Force: %.2f N (Peak %.2f N / Limit %.1f N)" % [contact_f, peak_f, threshold_n]
		_sc_force_readout_label.add_theme_color_override("font_color", force_col)
	if _sc_force_bar != null:
		_sc_force_bar.value = force_pct
		_sc_force_bar.add_theme_stylebox_override("fill", _make_panel_style(force_col, force_col, 3, 0))

	# Contact pressure bar
	var pres_col := COL_RED if fault_val else (COL_AMBER if near_limit else COL_CYAN)
	if _sc_pressure_readout_label != null:
		_sc_pressure_readout_label.text = "Contact Pressure: %.2f kPa" % pressure_kpa
		_sc_pressure_readout_label.add_theme_color_override("font_color", pres_col)
	if _sc_pressure_bar != null:
		_sc_pressure_bar.value = clampf(pressure_kpa, 0.0, _sc_pressure_bar.max_value)
		_sc_pressure_bar.add_theme_stylebox_override("fill", _make_panel_style(pres_col, pres_col, 3, 0))

	# Indentation bar
	var ind_col := COL_RED if fault_val else (COL_AMBER if indent_mm >= 6.0 else COL_CYAN)
	if _sc_indent_readout_label != null:
		_sc_indent_readout_label.text = "Indentation: %.2f mm" % indent_mm
		_sc_indent_readout_label.add_theme_color_override("font_color", ind_col)
	if _sc_indent_bar != null:
		_sc_indent_bar.value = clampf(indent_mm, 0.0, _sc_indent_bar.max_value)
		_sc_indent_bar.add_theme_stylebox_override("fill", _make_panel_style(ind_col, ind_col, 3, 0))

	# Hazard warning banner (amber when >= 80% limit, red when fault_active)
	if _sc_hazard_banner != null and _sc_hazard_label != null:
		if fault_val:
			_sc_hazard_banner.visible = true
			_sc_hazard_banner.add_theme_stylebox_override("panel", _make_panel_style(Color(0.24, 0.06, 0.08, 0.96), COL_RED, 6, 2, 10, 6))
			_sc_hazard_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.84))
			var reason_txt := fault_reason if not fault_reason.is_empty() else ("%s: overload exceeded %.1f N limit" % [hazard_label, threshold_n])
			_sc_hazard_label.text = "RED HAZARD: %s" % reason_txt
		elif near_limit:
			_sc_hazard_banner.visible = true
			_sc_hazard_banner.add_theme_stylebox_override("panel", _make_panel_style(Color(0.22, 0.15, 0.04, 0.95), COL_AMBER, 6, 2, 10, 6))
			_sc_hazard_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.72))
			_sc_hazard_label.text = "AMBER WARNING: Force %.1f N approaching %.1f N limit (%s)" % [max_f, threshold_n, hazard_label]
		else:
			_sc_hazard_banner.visible = false
			_sc_hazard_label.text = ""

	# Telemetry summary & qpos preview
	if _sc_telemetry_label != null:
		var slip_str := "SLIP DETECTED" if slip_val else "NO"
		var mode_tag := "Neural" if (ctrl_mode == "neural_policy" and pol_loaded) else "Manual"
		var state_note := status_msg if not status_msg.is_empty() else ("RUNNING" if is_running else "READY")
		_sc_telemetry_label.text = (
			"Mode: %s  |  Active Contacts (ncon): %d  |  Steps: %d  |  Sim Time: %.3f s  |  Slip: %s\n"
			+ "Trials: %d passed / %d faulted  |  State: %s"
		) % [mode_tag, ncon_val, steps_val, sim_t, slip_str, passed_val, faulted_val, state_note]

	if _sc_qpos_label != null:
		var q_arr: Variant = st.get("qpos", sim.soft_contact.qpos)
		var q_parts: PackedStringArray = []
		if q_arr is Array:
			var limit_q := mini((q_arr as Array).size(), 8)
			for qi in range(limit_q):
				q_parts.append("%.3f" % float((q_arr as Array)[qi]))
		_sc_qpos_label.text = "qpos: [%s]" % ", ".join(q_parts)


func _refresh_biome_panel() -> void:
	if sim == null or sim.offworld_eclss == null:
		return
	var biome := sim.get_biome_config()
	var bid := sim.biome_id
	var ec := sim.offworld_eclss
	var is_offworld := ec.pressurized_habitat

	# Scenario switcher button highlight
	for key in _biome_buttons.keys():
		var bbtn := _biome_buttons[key] as Button
		if bbtn != null:
			var sel := (str(key) == bid)
			_style_chip_button(bbtn, COL_CYAN if sel else COL_BORDER, sel)

	# Live biome badge
	if _biome_badge_label != null:
		var press_tag := "PRESSURIZED HABITAT" if is_offworld else "OPEN EARTH ATMOSPHERE"
		_biome_badge_label.text = (
			"%s [%s] | Gravity: %.2f m/s2 (%.2fg) | Exterior: %.2f kPa | Sink: %.0f K (%.1f W/m2) | Nom Fission: %.0f kWe | Batt Buffer: %.0f kWh\n"
			+ "Note: Personal hobby simulation anchored to settlement-007 references (not flight-ready; no habitability certification)."
		) % [
			str(biome.get("title", bid)),
			press_tag,
			float(biome.get("gravity_m_s2", 9.81)),
			float(biome.get("gravity_scale", 1.0)),
			float(biome.get("exterior_pressure_kpa", 101.3)),
			float(biome.get("sink_temp_k", 295.0)),
			float(biome.get("radiator_flux_w_per_m2", 0.0)),
			float(biome.get("fission_nominal_kwe", 0.0)),
			float(biome.get("battery_buffer_kwh", 140.0)),
		]
		_biome_badge_label.add_theme_color_override("font_color", COL_CYAN if is_offworld else COL_EMERALD)

	# Off-world weather status & buttons
	var cur_seq := sim.weather.active_sequence_id
	for wkey in _biome_weather_buttons.keys():
		var wbtn := _biome_weather_buttons[wkey] as Button
		if wbtn != null:
			var wkey_s := str(wkey)
			var active_w := (wkey_s == "clear" and cur_seq.is_empty() and sim.weather.regime == "clear") or (wkey_s == cur_seq)
			_style_chip_button(wbtn, COL_AMBER if (active_w and wkey_s != "clear") else (COL_EMERALD if active_w else COL_BORDER), active_w)
			var w_disabled := (wkey_s != "clear") and not sim.is_weather_sequence_allowed(wkey_s)
			wbtn.disabled = w_disabled
			if w_disabled:
				var req_bid := sim.weather.get_required_biome(wkey_s)
				var req_title := str(BiomeConfig.get_biome(req_bid, sim.get_catalog()).get("title", req_bid))
				wbtn.tooltip_text = "Available only in %s." % req_title
			else:
				wbtn.tooltip_text = ""
	if _biome_weather_status_label != null:
		var w_label := cur_seq if not cur_seq.is_empty() else sim.weather.regime
		_biome_weather_status_label.text = "Weather: %s (solar %.0f%%, wind %.0f kph)" % [
			w_label,
			sim.weather.regime_solar_factor() * 100.0,
			sim.weather.wind_kph(),
		]

	# O2 Closure Architecture buttons & info
	for aid in _eclss_arch_buttons.keys():
		var abtn := _eclss_arch_buttons[aid] as Button
		if abtn != null:
			var sel_a := (str(aid) == ec.architecture_id)
			_style_chip_button(abtn, COL_EMERALD if sel_a else COL_BORDER, sel_a)
	if _eclss_arch_info_label != null:
		var max_rec := OffWorldEclssSim.get_architecture_max_recovery_pct(ec.architecture_id)
		_eclss_arch_info_label.text = "Architecture: %s | Max O2 Recovery Ceiling: %.1f%% (CO2 stoichiometric RQ ceiling 83.1%%)" % [
			ec.architecture_id,
			max_rec,
		]

	# Engineering toggle buttons
	if _eclss_scram_btn != null:
		_eclss_scram_btn.text = "Reactor SCRAM: ACTIVE (Clear)" if ec.scram_test_active else "Toggle Reactor SCRAM"
		_style_chip_button(_eclss_scram_btn, COL_RED if ec.scram_test_active else COL_BORDER, ec.scram_test_active)
	if _eclss_vent_btn != null:
		_eclss_vent_btn.text = "Manual Vent Valve: OPEN (Close)" if ec.vent_valve_open else "Toggle Manual Vent Valve"
		_style_chip_button(_eclss_vent_btn, COL_RED if ec.vent_valve_open else COL_BORDER, ec.vent_valve_open)
	if _eclss_shelter_btn != null:
		_eclss_shelter_btn.text = "Storm Shelter: CREW INSIDE (Exit)" if ec.storm_shelter_active else "Move Crew to Storm Shelter"
		_style_chip_button(_eclss_shelter_btn, COL_AMBER if ec.storm_shelter_active else COL_BORDER, ec.storm_shelter_active)
		_eclss_shelter_btn.disabled = not is_offworld
		_eclss_shelter_btn.tooltip_text = _shelter_tooltip_text(is_offworld)

	# Progress bars & live readouts
	var o2_rec_col := COL_EMERALD if ec.effective_o2_recovery_pct >= 75.0 else COL_CYAN
	if _eclss_o2_rec_label != null:
		_eclss_o2_rec_label.text = "O2 Recovery: %.1f%% (alpha %.3f)" % [ec.effective_o2_recovery_pct, ec.alpha_ch4_h2_recovery]
		_eclss_o2_rec_label.add_theme_color_override("font_color", o2_rec_col)
	if _eclss_o2_rec_bar != null:
		_eclss_o2_rec_bar.value = clampf(ec.effective_o2_recovery_pct, 0.0, _eclss_o2_rec_bar.max_value)
		_eclss_o2_rec_bar.add_theme_stylebox_override("fill", _make_panel_style(o2_rec_col, o2_rec_col, 3, 0))

	var tank_pct := clampf((ec.o2_tank_kg / maxf(1.0, ec.o2_tank_capacity_kg)) * 100.0, 0.0, 100.0)
	var tank_col := COL_RED if tank_pct < 10.0 else (COL_AMBER if tank_pct < 25.0 else COL_EMERALD)
	if _eclss_o2_tank_label != null:
		var days_str := "inf" if not is_offworld else ("%.1f d" % minf(ec.o2_endurance_days, 9999.0))
		_eclss_o2_tank_label.text = "O2 Reserve: %.1f / %.0f kg (%s)" % [ec.o2_tank_kg, ec.o2_tank_capacity_kg, days_str]
		_eclss_o2_tank_label.add_theme_color_override("font_color", tank_col)
	if _eclss_o2_tank_bar != null:
		_eclss_o2_tank_bar.value = tank_pct
		_eclss_o2_tank_bar.add_theme_stylebox_override("fill", _make_panel_style(tank_col, tank_col, 3, 0))

	var pres_col := COL_RED if ec.cabin_pressure_kpa < 72.0 else (COL_AMBER if ec.cabin_pressure_kpa < 88.0 else COL_EMERALD)
	if _eclss_pressure_label != null:
		_eclss_pressure_label.text = "Cabin Pressure: %.1f kPa (O2 %.1f%%)" % [ec.cabin_pressure_kpa, ec.cabin_o2_pct]
		_eclss_pressure_label.add_theme_color_override("font_color", pres_col)
	if _eclss_pressure_bar != null:
		_eclss_pressure_bar.value = clampf(ec.cabin_pressure_kpa, 0.0, _eclss_pressure_bar.max_value)
		_eclss_pressure_bar.add_theme_stylebox_override("fill", _make_panel_style(pres_col, pres_col, 3, 0))

	var co2_col := COL_RED if ec.cabin_co2_ppm > 5000.0 else (COL_AMBER if ec.cabin_co2_ppm > 2000.0 else COL_EMERALD)
	if _eclss_co2_label != null:
		_eclss_co2_label.text = "Cabin CO2: %.0f ppm (Scrubber %.1f kW)" % [ec.cabin_co2_ppm, ec.co2_scrubber_power_kw]
		_eclss_co2_label.add_theme_color_override("font_color", co2_col)
	if _eclss_co2_bar != null:
		_eclss_co2_bar.value = clampf(ec.cabin_co2_ppm, 0.0, _eclss_co2_bar.max_value)
		_eclss_co2_bar.add_theme_stylebox_override("fill", _make_panel_style(co2_col, co2_col, 3, 0))

	var fiss_col := COL_RED if (is_offworld and ec.scram_test_active) else (COL_CYAN if ec.fission_output_kwe > 0.0 else COL_MUTED)
	if _eclss_fission_label != null:
		var scram_tag := " [SCRAM]" if ec.scram_test_active else ""
		_eclss_fission_label.text = "Fission Output: %.1f / %.1f kWe%s" % [ec.fission_output_kwe, ec.fission_target_kwe, scram_tag]
		_eclss_fission_label.add_theme_color_override("font_color", fiss_col)
	if _eclss_fission_bar != null:
		_eclss_fission_bar.value = clampf(ec.fission_output_kwe, 0.0, _eclss_fission_bar.max_value)
		_eclss_fission_bar.add_theme_stylebox_override("fill", _make_panel_style(fiss_col, fiss_col, 3, 0))

	var rad_ratio := 1.0 if (not is_offworld or ec.radiator_required_m2 <= 1e-4) else (ec.radiator_area_m2 / ec.radiator_required_m2)
	var rad_col := COL_RED if (is_offworld and rad_ratio < 0.90) else (COL_AMBER if (is_offworld and rad_ratio < 1.0) else COL_EMERALD)
	if _eclss_radiator_label != null:
		_eclss_radiator_label.text = "Radiator: %.1f / %.1f m2 at %.0f K (%+.1f%%)" % [
			ec.radiator_area_m2,
			ec.radiator_required_m2,
			ec.sink_temp_k,
			ec.radiator_margin_pct,
		]
		_eclss_radiator_label.add_theme_color_override("font_color", rad_col)
	if _eclss_radiator_bar != null:
		_eclss_radiator_bar.value = clampf(rad_ratio * 100.0, 0.0, 100.0)
		_eclss_radiator_bar.add_theme_stylebox_override("fill", _make_panel_style(rad_col, rad_col, 3, 0))

	if _eclss_details_label != null:
		var crew_rad_rate := ec.radiation_rate_msv_h * (OffWorldEclssSim.SHELTER_DOSE_FACTOR if ec.storm_shelter_active else 1.0)
		_eclss_details_label.text = (
			"Solid Carbon: %.3f kg (%.3f kg/d) | Carbon Cartridge Mass: %.3f kg | O2 Drawdown: %.3f kg/d\n"
			+ "Thermal Load: %.2f kW | ECLSS Power: %.2f kW | Vent: %s | SCRAM: %s\n"
			+ "Storm Shelter: %s | Radiation: %.1f mSv/h outside (%.1f mSv/h crew) | Crew Storm Dose: %.1f / %.0f mSv"
		) % [
			ec.solid_carbon_kg,
			ec.solid_carbon_rate_kg_day,
			ec.carbon_cartridge_mass_kg,
			ec.o2_net_drawdown_kg_day,
			ec.thermal_load_kw,
			ec.eclss_power_kw,
			"OPEN" if ec.vent_valve_open else "CLOSED",
			"ACTIVE" if ec.scram_test_active else "OFF",
			"OCCUPIED" if ec.storm_shelter_active else "EMPTY",
			ec.radiation_rate_msv_h,
			crew_rad_rate,
			ec.radiation_event_dose_msv,
			OffWorldEclssSim.EVENT_DOSE_RED_MSV,
		]

	# Amber / Red ECLSS Hazard Warning Banner
	if _eclss_hazard_banner != null and _eclss_hazard_label != null:
		var red_msgs: PackedStringArray = []
		var amber_msgs: PackedStringArray = []
		for hz in sim.hazards.list_active():
			var hid := str(hz.get("id", ""))
			if hid.begins_with("eclss_") or hid == "mars_dust_storm":
				var msg := str(hz.get("message", hid))
				if str(hz.get("severity", "amber")) == "red":
					red_msgs.append(msg)
				else:
					amber_msgs.append(msg)
		if not red_msgs.is_empty():
			_eclss_hazard_banner.visible = true
			_eclss_hazard_banner.add_theme_stylebox_override("panel", _make_panel_style(Color(0.24, 0.06, 0.08, 0.96), COL_RED, 6, 2, 10, 6))
			_eclss_hazard_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.84))
			var all_red := red_msgs.duplicate()
			all_red.append_array(amber_msgs)
			_eclss_hazard_label.text = "RED HAZARD: %s" % " | ".join(all_red)
		elif not amber_msgs.is_empty():
			_eclss_hazard_banner.visible = true
			_eclss_hazard_banner.add_theme_stylebox_override("panel", _make_panel_style(Color(0.22, 0.15, 0.04, 0.95), COL_AMBER, 6, 2, 10, 6))
			_eclss_hazard_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.72))
			_eclss_hazard_label.text = "AMBER WARNING: %s" % " | ".join(amber_msgs)
		else:
			_eclss_hazard_banner.visible = false
			_eclss_hazard_label.text = ""


func _refresh_bio_labs_panel() -> void:
	if sim == null:
		return
	var bl := sim.bio_labs
	var bp: Dictionary = bl.bioprinting
	if _bp_readout_label != null:
		var viab := float(bp.get("cell_viability_pct", 0.0))
		var ster := float(bp.get("sterility_pct", 0.0))
		var v_col := "#22c55e" if viab >= 75.0 else ("#f59e0b" if viab >= 50.0 else "#ef4444")
		var s_col := "#22c55e" if ster >= 75.0 else ("#f59e0b" if ster >= 65.0 else "#ef4444")
		var batch := str(bp.get("active_batch", ""))
		var media_fresh := clampf(float(bl.regen.get("media_freshness_pct", 100.0)), 0.0, 100.0)
		var est_perf := clampf(viab * 0.96 + (ster - 80.0) * 0.15, 0.0, 99.0)
		var est_hair := clampf(95.0 + (media_fresh - 50.0) * 0.65, 50.0, 150.0)
		var skin_stock := int(sim.robots.covering_inventory.get("bioprinted_skin", 0))
		var skin_batches := sim.robots.bioprinted_skin_batches.size()
		if skin_batches > 0 and batch != BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN:
			var latest_b: Dictionary = sim.robots.bioprinted_skin_batches[skin_batches - 1]
			est_perf = float(latest_b.get("vascular_perfusion_pct", est_perf))
			est_hair = float(latest_b.get("hair_follicle_density_per_cm2", est_hair))
		var perf_col := "#22c55e" if est_perf >= 75.0 else ("#f59e0b" if est_perf >= 55.0 else "#ef4444")
		_bp_readout_label.text = (
			"[b]Bioprinting Telemetry[/b]\n"
			+ "Active Batch: [color=#38bdf8]%s[/color] (%.1f%%)   |   Completed: %d   |   Failed: %d\n"
			+ "Cell Viability: [color=%s]%.1f%%[/color]   |   Hood Sterility: [color=%s]%.1f%%[/color] (Hood: %s)\n"
			+ "Nozzle: %.0f kPa   |   Printhead: %.1f C   |   UV Crosslink: %.0f mW/cm2\n"
			+ "Anthro Skin Perfusion: [color=%s]%.1f%%[/color]   |   Anagen Hair Follicles: [color=#38bdf8]%.0f /cm2[/color]   |   Bioprinted Skin Stock: [color=#22c55e]%d[/color] (Batches: %d)"
		) % [
			_escape_bbcode(batch if not batch.is_empty() else "idle"),
			float(bp.get("progress_pct", 0.0)),
			int(bp.get("completed_constructs", 0)),
			int(bp.get("failed_constructs", 0)),
			v_col, viab,
			s_col, ster,
			"ON" if bool(bp.get("sterile_hood_on", true)) else "OFF",
			float(bp.get("nozzle_pressure_kpa", 65.0)),
			float(bp.get("printhead_temp_c", 37.0)),
			float(bp.get("uv_crosslink_mw_cm2", 18.0)),
			perf_col, est_perf,
			est_hair,
			skin_stock,
			skin_batches,
		]
	if _bp_warnings_label != null:
		_bp_warnings_label.text = _format_zone_hazard_bbcode(
			["bioprinting_lab"],
			["bioprint_"],
			"No active bioprinting hazards. Parameters editable without safety lockouts."
		)

	var rg: Dictionary = bl.regen
	if _regen_readout_label != null:
		var contam := bool(rg.get("contaminated", false))
		var fresh := float(rg.get("media_freshness_pct", 100.0))
		var c_col := "#ef4444" if contam else "#22c55e"
		_regen_readout_label.text = (
			"[b]Regen / Virtual-Cell Telemetry[/b]\n"
			+ "Adapter: [color=#38bdf8]%s[/color]   |   Assay: %s (%.1f%%)   |   Completed Assays: %d\n"
			+ "Incubator: %.1f C   |   CO2: %.1f%%   |   Media Freshness: %.0f%%   |   Culture: [color=%s]%s[/color]"
		) % [
			_escape_bbcode(str(rg.get("selected_adapter", "cellgemma"))),
			"ACTIVE" if bool(rg.get("assay_active", false)) else "IDLE",
			float(rg.get("assay_progress_pct", 0.0)),
			int(rg.get("completed_assays", 0)),
			float(rg.get("incubator_temp_c", 37.0)),
			float(rg.get("incubator_co2_pct", 5.0)),
			fresh,
			c_col,
			"CONTAMINATED" if contam else "CLEAN",
		]
	if _regen_warnings_label != null:
		_regen_warnings_label.text = _format_zone_hazard_bbcode(
			["regen_lab"],
			["regen_"],
			"No active regen incubator hazards. Offline dry-run metadata only."
		)

	var is_bio_hub_owner := (
		hub_client != null
		and hub_client.connection_state == "connected"
		and hub_client.authenticated
		and hub_client.role == "owner"
	)
	var bio_conn_state := hub_client.connection_state if hub_client != null else "offline_static"
	if _bp_promote_btn != null:
		_bp_promote_btn.disabled = not is_bio_hub_owner
		if is_bio_hub_owner:
			_bp_promote_btn.tooltip_text = "Promote curated settlement-sim/contribution/1 bundle to bioprinting-workbench/experiments/settlement_runs/ on settlement-sim/live"
		elif bio_conn_state == "offline_static" or bio_conn_state == "connecting" or bio_conn_state == "reconnecting":
			_bp_promote_btn.tooltip_text = HubClient.OFFLINE_PROMOTE_HINT
		else:
			_bp_promote_btn.tooltip_text = HubClient.OWNER_AUTH_PROMOTE_HINT
	if _regen_promote_btn != null:
		_regen_promote_btn.disabled = not is_bio_hub_owner
		if is_bio_hub_owner:
			_regen_promote_btn.tooltip_text = "Promote curated settlement-sim/contribution/1 bundle to regen-workbench/experiments/settlement_runs/ on settlement-sim/live"
		elif bio_conn_state == "offline_static" or bio_conn_state == "connecting" or bio_conn_state == "reconnecting":
			_regen_promote_btn.tooltip_text = HubClient.OFFLINE_PROMOTE_HINT
		else:
			_regen_promote_btn.tooltip_text = HubClient.OWNER_AUTH_PROMOTE_HINT

	var wb: Dictionary = bl.womb
	if _womb_readout_label != null:
		var latched := bool(wb.get("fault_latched", false))
		var svc := float(wb.get("service_fraction", 1.0))
		var s_col := "#ef4444" if latched else ("#f59e0b" if svc < 0.85 else "#22c55e")
		_womb_readout_label.text = (
			"[b]Synthetic Power-Bus Failover Telemetry[/b]\n"
			+ "Service Fraction: [color=%s]%.3f[/color]   |   Fault Latched: [color=%s]%s[/color]\n"
			+ "Redundancy: %s   |   Threshold: %.2f pu   |   Hysteresis: %.2f   |   Perfusate: %.1f C"
		) % [
			s_col, svc,
			"#ef4444" if latched else "#22c55e",
			"YES (RESET REQUIRED)" if latched else "NO",
			"ON" if bool(wb.get("redundancy_enabled", true)) else "OFF",
			float(wb.get("failover_threshold_v", 0.85)),
			float(wb.get("hysteresis_band", 0.05)),
			float(wb.get("perfusate_temp_c", 37.0)),
		]
	if _womb_warnings_label != null:
		_womb_warnings_label.text = _format_zone_hazard_bbcode(
			[],
			["womb_"],
			"No active synthetic failover bus faults. Dimensionless power-bus model only."
		)

	var dp: Dictionary = bl.diaper
	if _diaper_readout_label != null:
		var jammed := bool(dp.get("jammed", false))
		var j_col := "#ef4444" if jammed else "#22c55e"
		_diaper_readout_label.text = (
			"[b]Diaper Machine Prototype Telemetry[/b]\n"
			+ "Concept: [color=#38bdf8]%s[/color]   |   Status: [color=%s]%s[/color]   |   Cartridges: %d\n"
			+ "Force: %.1f N   |   Dryer: %.1f C   |   Sensors Calibrated: %s   |   Cycles: %d passed / %d faulted"
		) % [
			_escape_bbcode(str(dp.get("selected_concept", "M01_gantry"))),
			j_col,
			"JAMMED (CLEAR REQUIRED)" if jammed else "READY",
			int(dp.get("cartridge_supplies", 0)),
			float(dp.get("actuator_force_n", 18.0)),
			float(dp.get("dryer_temp_c", 38.0)),
			"YES" if bool(dp.get("sensors_calibrated", true)) else "NO",
			int(dp.get("cycles_passed", 0)),
			int(dp.get("cycles_faulted", 0)),
		]
	if _diaper_warnings_label != null:
		_diaper_warnings_label.text = _format_zone_hazard_bbcode(
			[],
			["diaper_"],
			"No active mechanical bench faults. Zero artificial safety lockouts."
		)
	_refresh_lab_experiment_strip("bioprinting")
	_refresh_lab_experiment_strip("regen")


func _refresh_kitchen_panel() -> void:
	if sim == null:
		return
	var k := sim.kitchen
	if _kitchen_fridge_chk != null:
		_kitchen_fridge_chk.button_pressed = k.fridge_enabled
		_kitchen_fridge_chk.text = "Fridge ON" if k.fridge_enabled else "Fridge OFF"

	if _kitchen_readout_label != null:
		var f_col := "#22c55e" if (k.fridge_enabled and k.fridge_temp_c <= 8.0) else ("#f59e0b" if k.fridge_temp_c < 14.0 else "#ef4444")
		var sp_col := "#ef4444" if k.spoiled_food_kg > 0.1 else "#22c55e"
		_kitchen_readout_label.text = (
			"[b]Galley Inventory & Cold-Chain Telemetry[/b]\n"
			+ "Raw Pantry Food: [color=#38bdf8]%.2f kg[/color]   |   Hydroponic Harvest: [color=#22c55e]%.2f kg[/color]\n"
			+ "Prepared Meals: [color=#38bdf8]%.1f[/color] (Cooked: %d / Eaten: %d)   |   Spoiled Food: [color=%s]%.2f kg[/color]\n"
			+ "Fridge Temp: [color=%s]%.1f C (%s)[/color]   |   Galley Draw: %.2f kW"
		) % [
			k.raw_food_kg,
			sim.hydro.harvested_food_kg,
			k.prepared_meals,
			k.meals_cooked_total,
			k.meals_consumed_total,
			sp_col, k.spoiled_food_kg,
			f_col, k.fridge_temp_c,
			"COOLING ON" if k.fridge_enabled else "COOLING OFF",
			k.compute_electrical_load_kw(),
		]

	_update_vital_bar(_kitchen_nutr_bar, _kitchen_nutr_lbl, "Crew Nutrition", k.crew_nutrition_pct)
	_update_vital_bar(_kitchen_hydr_bar, _kitchen_hydr_lbl, "Crew Hydration", k.crew_hydration_pct)
	_update_vital_bar(_kitchen_stam_bar, _kitchen_stam_lbl, "Crew Stamina", k.crew_stamina_pct)

	if _kitchen_warnings_label != null:
		_kitchen_warnings_label.text = _format_zone_hazard_bbcode(
			["kitchen"],
			["kitchen_", "crew_"],
			"Cold-chain nominal and crew vitals stable. Fridge toggle has zero lockouts."
		)


func _update_vital_bar(bar: ProgressBar, lbl: Label, title: String, pct: float) -> void:
	var val := clampf(pct, 0.0, 100.0)
	var col := COL_RED if val < 25.0 else (COL_AMBER if val < 55.0 else COL_EMERALD)
	if lbl != null:
		lbl.text = "%s: %.0f%%" % [title, val]
		lbl.add_theme_color_override("font_color", col)
	if bar != null:
		bar.value = val
		bar.add_theme_stylebox_override("fill", _make_panel_style(col, col, 3, 0))


func _refresh_activities_panel() -> void:
	if sim == null:
		return
	var rec := sim.recreation
	for a in rec.animals:
		var aid := str(a.get("id", ""))
		var lbl := _animal_readout_labels.get(aid, null) as Label
		if lbl != null:
			lbl.text = "%s (%s) | Obedience: %.0f%% | Hunger: %.0f%% | Hydration: %.0f%% | Health: %.0f%% | Mood: %.0f%% | %s | Last: %s" % [
				str(a.get("name", aid)),
				str(a.get("species", "")).replace("_", " "),
				float(a.get("obedience_pct", 0.0)),
				float(a.get("hunger_pct", 0.0)),
				float(a.get("hydration_pct", 0.0)),
				float(a.get("health_pct", 0.0)),
				float(a.get("mood_pct", 0.0)),
				"SHELTERED" if bool(a.get("sheltered", true)) else "OPEN YARD",
				str(a.get("last_command", "idle")),
			]
	if _animal_shelter_chk != null:
		_animal_shelter_chk.button_pressed = rec.is_pen_sheltered()
	if _animal_warnings_label != null:
		_animal_warnings_label.text = _format_zone_hazard_bbcode(
			["animal_pen"],
			["animal_"],
			"Companions healthy. Open-yard exposure during storms or heatwaves triggers live hazards."
		)

	var sp: Dictionary = rec.sports
	var cur_mode := str(sp.get("mode", "soccer"))
	if _sport_soccer_btn != null:
		_style_chip_button(_sport_soccer_btn, COL_EMERALD if cur_mode == "soccer" else COL_BORDER, cur_mode == "soccer")
	if _sport_tennis_btn != null:
		_style_chip_button(_sport_tennis_btn, COL_EMERALD if cur_mode == "tennis" else COL_BORDER, cur_mode == "tennis")
	if _sports_readout_label != null:
		_sports_readout_label.text = (
			"[b]Surface Sports Court Telemetry[/b]\n"
			+ "Active Sport: [color=#38bdf8]%s[/color]   |   Score: Player [color=#22c55e]%d[/color] - [color=#f59e0b]%d[/color] Robot\n"
			+ "Rallies Completed: %d   |   Total Kicks: %d   |   Last Kick Power: %.1f"
		) % [
			cur_mode.to_upper(),
			int(sp.get("player_score", 0)),
			int(sp.get("robot_score", 0)),
			int(sp.get("rallies_completed", 0)),
			int(sp.get("total_kicks", 0)),
			float(sp.get("last_kick_power", 0.0)),
		]

	var gm: Dictionary = rec.gym
	if _gym_readout_label != null:
		var strain := bool(gm.get("strain_warning_active", false))
		var fat := float(gm.get("player_fatigue_pct", 0.0))
		var f_col := "#ef4444" if (strain or fat >= 75.0) else ("#f59e0b" if fat >= 45.0 else "#22c55e")
		var pairs := ActivityEntities3D.compute_plate_pairs(float(gm.get("barbell_load_kg", 60.0)))
		_gym_readout_label.text = (
			"[b]Weightlifting Rack Telemetry[/b]\n"
			+ "Barbell Load: [color=#38bdf8]%.0f kg[/color] (%d plate pairs)   |   Total Reps: %d\n"
			+ "Strength Index: %.1f   |   Fatigue: [color=%s]%.0f%%[/color]   |   Crew Stamina: %.0f%%   |   Strain: [color=%s]%s[/color]"
		) % [
			float(gm.get("barbell_load_kg", 60.0)),
			pairs,
			int(gm.get("reps_completed", 0)),
			float(gm.get("player_strength_index", 100.0)),
			f_col, fat,
			sim.kitchen.crew_stamina_pct,
			"#ef4444" if strain else "#22c55e",
			"OVERLOAD WARNING" if strain else "NOMINAL",
		]
	if _gym_warnings_label != null:
		_gym_warnings_label.text = _format_zone_hazard_bbcode(
			["gym_rack"],
			["gym_"],
			"No active weightlifting strain warnings. Excessive loads execute without lockouts."
		)


func _format_zone_hazard_bbcode(zones: Array, id_prefixes: Array, clear_msg: String) -> String:
	var lines: PackedStringArray = []
	for hz in sim.hazards.list_active():
		var h_zone := str(hz.get("zone", ""))
		var h_id := str(hz.get("id", ""))
		var matched := zones.has(h_zone)
		if not matched:
			for pref in id_prefixes:
				if h_id.begins_with(str(pref)):
					matched = true
					break
		if matched:
			var sev := str(hz.get("severity", "amber")).to_upper()
			var col := "#ef4444" if sev == "RED" else "#f59e0b"
			lines.append("[color=%s][lb]%s] %s[/color]" % [col, _escape_bbcode(sev), _escape_bbcode(str(hz.get("message", h_id)))])
	if lines.is_empty():
		return "[color=#22c55e]%s[/color]" % _escape_bbcode(clear_msg)
	return "\n".join(lines)


# ==============================================================================
# UI Construction (Styled Dark-Slate Theme + All Panels)
# ==============================================================================

func _ensure_ui_built() -> void:
	if _ui_built:
		return
	_ui_built = true

	_root = Control.new()
	_root.name = "HudRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = _build_hud_theme()
	add_child(_root)

	var top_margin := MarginContainer.new()
	top_margin.name = "TopHudMargin"
	top_margin.anchor_left = 0.0
	top_margin.anchor_right = 1.0
	top_margin.anchor_top = 0.0
	top_margin.anchor_bottom = 0.0
	top_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_margin.add_theme_constant_override("margin_left", 8)
	top_margin.add_theme_constant_override("margin_right", 8)
	top_margin.add_theme_constant_override("margin_top", 6)
	_root.add_child(top_margin)

	_top_stack = VBoxContainer.new()
	_top_stack.name = "TopHudStack"
	_top_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_stack.add_theme_constant_override("separation", 6)
	top_margin.add_child(_top_stack)

	_build_top_telemetry_bar()

	var sub_row := HBoxContainer.new()
	sub_row.name = "TopAlertRow"
	sub_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sub_row.add_theme_constant_override("separation", 10)
	_top_stack.add_child(sub_row)

	_build_hazard_ticker(sub_row)
	_build_interact_prompt()
	_build_build_mode_bar()
	_build_mobile_touch_hud()
	_build_modal_layer()
	# Status toast is added AFTER ModalBackdrop so toasts render above modal dimming/panels!
	_build_status_toast()
	rebuild_fleet_selectors(true)


static func _escape_bbcode(raw: String) -> String:
	return raw.replace("[", "[lb]")


func _configure_non_modal_button(btn: BaseButton) -> void:
	if btn != null:
		btn.focus_mode = Control.FOCUS_NONE


func _sync_top_clearance_offsets() -> void:
	var top_clear_y := 84.0
	if _top_bar != null:
		var bar_h := maxf(_top_bar.size.y, _top_bar.get_combined_minimum_size().y)
		if bar_h > 1.0:
			top_clear_y = maxf(84.0, bar_h + 12.0)
	if _modal_backdrop != null:
		_modal_backdrop.offset_top = top_clear_y
	if _status_toast != null:
		_status_toast.offset_top = top_clear_y + 4.0


func _reset_mobile_touch_inputs() -> void:
	_dpad_state["up"] = false
	_dpad_state["down"] = false
	_dpad_state["left"] = false
	_dpad_state["right"] = false
	_climb_held = false
	if player != null:
		player.set_virtual_move_input(Vector2.ZERO)


func _build_hud_theme() -> Theme:
	var th := Theme.new()
	th.default_font_size = 13

	var btn_normal := _make_panel_style(Color(0.12, 0.17, 0.24, 0.94), COL_BORDER, 6, 1, 10, 5)
	var btn_hover := _make_panel_style(Color(0.17, 0.24, 0.34, 0.98), COL_CYAN, 6, 1, 10, 5)
	var btn_pressed := _make_panel_style(Color(0.08, 0.13, 0.20, 0.98), COL_EMERALD, 6, 1, 10, 5)
	var btn_disabled := _make_panel_style(Color(0.09, 0.11, 0.15, 0.72), Color(0.20, 0.24, 0.30, 0.55), 6, 1, 10, 5)

	th.set_stylebox("normal", "Button", btn_normal)
	th.set_stylebox("hover", "Button", btn_hover)
	th.set_stylebox("pressed", "Button", btn_pressed)
	th.set_stylebox("disabled", "Button", btn_disabled)
	th.set_color("font_color", "Button", COL_TEXT)
	th.set_color("font_hover_color", "Button", Color.WHITE)
	th.set_color("font_pressed_color", "Button", Color.WHITE)
	th.set_color("font_disabled_color", "Button", COL_MUTED)

	th.set_stylebox("normal", "OptionButton", btn_normal)
	th.set_stylebox("hover", "OptionButton", btn_hover)
	th.set_stylebox("pressed", "OptionButton", btn_pressed)
	th.set_color("font_color", "OptionButton", COL_TEXT)

	var edit_style := _make_panel_style(COL_BG_INPUT, COL_BORDER, 5, 1, 8, 5)
	var edit_focus := _make_panel_style(COL_BG_INPUT, COL_CYAN, 5, 2, 8, 5)
	th.set_stylebox("normal", "LineEdit", edit_style)
	th.set_stylebox("focus", "LineEdit", edit_focus)
	th.set_color("font_color", "LineEdit", COL_TEXT)
	th.set_color("font_placeholder_color", "LineEdit", COL_MUTED)

	th.set_stylebox("normal", "TextEdit", edit_style)
	th.set_stylebox("focus", "TextEdit", edit_focus)
	th.set_color("font_color", "TextEdit", COL_TEXT)

	th.set_stylebox("panel", "PanelContainer", _make_panel_style(COL_BG_DARK, COL_BORDER, 8, 1, 10, 8))
	th.set_color("font_color", "Label", COL_TEXT)
	th.set_color("default_color", "RichTextLabel", COL_TEXT)

	var prog_bg := _make_panel_style(Color(0.05, 0.08, 0.11, 0.95), COL_BORDER, 4, 1, 0, 0)
	var prog_fill := _make_panel_style(COL_EMERALD, COL_EMERALD, 3, 0, 0, 0)
	th.set_stylebox("background", "ProgressBar", prog_bg)
	th.set_stylebox("fill", "ProgressBar", prog_fill)
	return th


func _make_panel_style(
	bg_col: Color,
	border_col: Color,
	radius: int = 8,
	border_w: int = 1,
	pad_x: int = 10,
	pad_y: int = 8
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_col
	sb.border_color = border_col
	sb.border_width_left = border_w
	sb.border_width_right = border_w
	sb.border_width_top = border_w
	sb.border_width_bottom = border_w
	sb.corner_radius_top_left = radius
	sb.corner_radius_top_right = radius
	sb.corner_radius_bottom_left = radius
	sb.corner_radius_bottom_right = radius
	sb.content_margin_left = float(pad_x)
	sb.content_margin_right = float(pad_x)
	sb.content_margin_top = float(pad_y)
	sb.content_margin_bottom = float(pad_y)
	return sb


func _style_chip_button(btn: Button, accent: Color, active_state: bool) -> void:
	var bg := Color(accent.r * 0.25, accent.g * 0.25, accent.b * 0.25, 0.95) if active_state else Color(0.11, 0.16, 0.22, 0.92)
	var style := _make_panel_style(bg, accent, 6, 2 if active_state else 1, 9, 4)
	btn.add_theme_stylebox_override("normal", style)
	if btn.toggle_mode:
		btn.add_theme_stylebox_override("pressed", style)
		var hover_bg := Color(
			minf(1.0, bg.r + 0.06),
			minf(1.0, bg.g + 0.06),
			minf(1.0, bg.b + 0.06),
			0.98
		)
		btn.add_theme_stylebox_override("hover_pressed", _make_panel_style(hover_bg, accent, 6, 2 if active_state else 1, 9, 4))


func _style_top_chip_button(btn: Button, accent: Color, active_state: bool) -> void:
	var bg := Color(accent.r * 0.25, accent.g * 0.25, accent.b * 0.25, 0.95) if active_state else Color(0.11, 0.16, 0.22, 0.92)
	btn.add_theme_stylebox_override("normal", _make_panel_style(bg, accent, 5, 2 if active_state else 1, 4, 2))
	btn.add_theme_stylebox_override("hover", _make_panel_style(Color(0.17, 0.24, 0.34, 0.98), COL_CYAN, 5, 1, 4, 2))
	btn.add_theme_stylebox_override("pressed", _make_panel_style(Color(0.08, 0.13, 0.20, 0.98), COL_EMERALD, 5, 1, 4, 2))


func _build_top_telemetry_bar() -> void:
	_top_bar = PanelContainer.new()
	_top_bar.name = "TopTelemetryBar"
	_top_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_top_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_top_bar.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_DARK, COL_BORDER, 8, 1, 8, 5))
	_top_stack.add_child(_top_bar)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	_top_bar.add_child(vbox)

	# Row 1: Clock & Core Resource Telemetry (fits cleanly well within 1280px, wraps on narrow viewports)
	var row1 := HFlowContainer.new()
	row1.name = "TelemetryRow"
	row1.add_theme_constant_override("h_separation", 12)
	row1.add_theme_constant_override("v_separation", 3)
	vbox.add_child(row1)

	_lbl_time = Label.new()
	_lbl_time.name = "TimeLabel"
	_lbl_time.text = "Day 1  00:00 (1x)"
	_lbl_time.add_theme_font_size_override("font_size", 13)
	_lbl_time.add_theme_color_override("font_color", COL_CYAN)
	row1.add_child(_lbl_time)

	_lbl_cash = Label.new()
	_lbl_cash.name = "CashLabel"
	_lbl_cash.text = "$2400 (-$520/mo)"
	_lbl_cash.add_theme_font_size_override("font_size", 13)
	row1.add_child(_lbl_cash)

	_lbl_autonomy = Label.new()
	_lbl_autonomy.name = "AutonomyLabel"
	_lbl_autonomy.text = "Autonomy 44%"
	_lbl_autonomy.add_theme_font_size_override("font_size", 13)
	_lbl_autonomy.add_theme_color_override("font_color", COL_CYAN)
	row1.add_child(_lbl_autonomy)

	var batt_box := HBoxContainer.new()
	batt_box.add_theme_constant_override("separation", 6)
	row1.add_child(batt_box)

	_lbl_battery = Label.new()
	_lbl_battery.name = "BatteryLabel"
	_lbl_battery.text = "Batt 105/140 kWh"
	_lbl_battery.add_theme_font_size_override("font_size", 13)
	batt_box.add_child(_lbl_battery)

	_bar_battery = ProgressBar.new()
	_bar_battery.name = "BatteryBar"
	_bar_battery.custom_minimum_size = Vector2(68.0, 14.0)
	_bar_battery.max_value = 100.0
	_bar_battery.show_percentage = false
	_bar_battery.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	batt_box.add_child(_bar_battery)

	_lbl_water = Label.new()
	_lbl_water.name = "WaterLabel"
	_lbl_water.text = "Water 600 L"
	_lbl_water.add_theme_font_size_override("font_size", 13)
	row1.add_child(_lbl_water)

	_lbl_crops = Label.new()
	_lbl_crops.name = "CropsLabel"
	_lbl_crops.text = "Crops 100%"
	_lbl_crops.add_theme_font_size_override("font_size", 13)
	row1.add_child(_lbl_crops)

	_btn_hub_status = Button.new()
	_btn_hub_status.name = "HubStatusButton"
	_btn_hub_status.text = "Hub: Local Offline"
	_btn_hub_status.tooltip_text = "Local Settlement Hub status & Lab Workbench launcher [F]"
	_btn_hub_status.add_theme_font_size_override("font_size", 11)
	_configure_non_modal_button(_btn_hub_status)
	_style_top_chip_button(_btn_hub_status, COL_BORDER, false)
	_btn_hub_status.pressed.connect(func() -> void:
		if main_ref != null and main_ref.has_method("open_lab_workbench"):
			main_ref.call("open_lab_workbench", "")
		else:
			open_lab_workbench("")
	)
	row1.add_child(_btn_hub_status)

	# Row 2: Compact Time Speed, Weather, Mode Badges & Quick Console Launchers (fits single row at 1280px)
	var row2 := HFlowContainer.new()
	row2.name = "ControlsRow"
	row2.add_theme_constant_override("h_separation", 3)
	row2.add_theme_constant_override("v_separation", 3)
	vbox.add_child(row2)

	for spec in [
		{"key": "pause", "label": "Pause"},
		{"key": "1.0", "label": "1x"},
		{"key": "10.0", "label": "10x"},
		{"key": "60.0", "label": "60x"},
		{"key": "300.0", "label": "300x"},
	]:
		var skey := str(spec["key"])
		var b := Button.new()
		b.text = str(spec["label"])
		b.add_theme_font_size_override("font_size", 10)
		_configure_non_modal_button(b)
		_style_top_chip_button(b, COL_BORDER, false)
		b.pressed.connect(_on_speed_button_pressed.bind(skey))
		row2.add_child(b)
		_speed_buttons[skey] = b

	var btn_ff6 := Button.new()
	btn_ff6.text = "+6h"
	btn_ff6.add_theme_font_size_override("font_size", 10)
	_configure_non_modal_button(btn_ff6)
	_style_top_chip_button(btn_ff6, COL_BORDER, false)
	btn_ff6.pressed.connect(_on_fast_forward_pressed.bind(6.0, true))
	row2.add_child(btn_ff6)

	var btn_ff24 := Button.new()
	btn_ff24.text = "+24h"
	btn_ff24.add_theme_font_size_override("font_size", 10)
	_configure_non_modal_button(btn_ff24)
	_style_top_chip_button(btn_ff24, COL_BORDER, false)
	btn_ff24.pressed.connect(_on_fast_forward_pressed.bind(24.0, true))
	row2.add_child(btn_ff24)

	var btn_skip := Button.new()
	btn_skip.text = "Skip"
	btn_skip.tooltip_text = "Skip forward until next critical red hazard (up to 72h)"
	btn_skip.add_theme_font_size_override("font_size", 10)
	_configure_non_modal_button(btn_skip)
	_style_top_chip_button(btn_skip, COL_BORDER, false)
	btn_skip.pressed.connect(_on_fast_forward_pressed.bind(72.0, true))
	row2.add_child(btn_skip)

	_weather_option = OptionButton.new()
	_weather_option.name = "WeatherSelector"
	_weather_option.add_theme_font_size_override("font_size", 10)
	_weather_option.fit_to_longest_item = false
	_weather_option.custom_minimum_size = Vector2(108.0, 0.0)
	_weather_option.clip_text = true
	_weather_option.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_configure_non_modal_button(_weather_option)
	_weather_option.add_theme_stylebox_override("normal", _make_panel_style(Color(0.11, 0.16, 0.22, 0.92), COL_BORDER, 5, 1, 4, 2))
	for witem in WEATHER_OPTION_ITEMS:
		_weather_option.add_item(str(witem["label"]))
	_weather_option.item_selected.connect(_on_weather_selected)
	row2.add_child(_weather_option)

	_btn_camera = Button.new()
	_btn_camera.name = "CameraModeButton"
	_btn_camera.text = "[V] 3rd"
	_btn_camera.tooltip_text = "Toggle 3rd-person / 1st-person camera [V]"
	_btn_camera.add_theme_font_size_override("font_size", 10)
	_configure_non_modal_button(_btn_camera)
	_style_top_chip_button(_btn_camera, COL_BORDER, false)
	_btn_camera.pressed.connect(func() -> void:
		if player != null:
			player.toggle_camera_mode()
			state_mutated.emit()
			refresh_hud()
	)
	row2.add_child(_btn_camera)

	_btn_build = Button.new()
	_btn_build.name = "BuildModeButton"
	_btn_build.text = "[B] Build"
	_btn_build.add_theme_font_size_override("font_size", 10)
	_configure_non_modal_button(_btn_build)
	_style_top_chip_button(_btn_build, COL_BORDER, false)
	_btn_build.pressed.connect(func() -> void:
		if not active_panel.is_empty():
			close_all_panels()
		if build_mode != null:
			build_mode.toggle_active()
		state_mutated.emit()
		refresh_hud()
	)
	row2.add_child(_btn_build)

	for pspec in [
		{"id": "grow", "label": "Grow"},
		{"id": "chat", "label": "Chat"},
		{"id": "workshop", "label": "Shop"},
		{"id": "satellite_desk", "label": "Sat"},
		{"id": "gig", "label": "Gigs"},
		{"id": "bio_labs", "label": "Labs"},
		{"id": "kitchen", "label": "Kitchen"},
		{"id": "activities", "label": "Yard"},
		{"id": "soft_contact", "label": "Bench"},
		{"id": "biome", "label": "Biome"},
		{"id": "motor_lab", "label": "Motor Lab"},
	]:
		var pid := str(pspec["id"])
		var pb := Button.new()
		pb.name = "QuickBtn_%s" % pid
		pb.text = str(pspec["label"])
		if pid == "soft_contact":
			pb.tooltip_text = "Soft-Contact Focus Bench (MuJoCo 4.1.0)"
		elif pid == "biome":
			pb.tooltip_text = "Off-World Biomes, Gravity & ECLSS Console"
		elif pid == "motor_lab":
			pb.tooltip_text = "Anthro-01 Motor Lab Physics Test Stand (MuJoCo 4.1.0)"
		pb.add_theme_font_size_override("font_size", 10)
		_configure_non_modal_button(pb)
		_style_top_chip_button(pb, COL_BORDER, false)
		pb.pressed.connect(func() -> void:
			if active_panel == pid:
				close_all_panels()
			else:
				open_panel(pid)
		)
		row2.add_child(pb)
		_panel_nav_buttons[pid] = pb

	_btn_quality_badge = Button.new()
	_btn_quality_badge.name = "SettingsSaveButton"
	_btn_quality_badge.text = "[Esc] MED"
	_btn_quality_badge.tooltip_text = "Quality Settings, Voice, JSON Save/Load & Controls [Esc]"
	_btn_quality_badge.add_theme_font_size_override("font_size", 10)
	_configure_non_modal_button(_btn_quality_badge)
	_style_top_chip_button(_btn_quality_badge, COL_BORDER, false)
	_btn_quality_badge.pressed.connect(func() -> void:
		if active_panel == "settings":
			close_all_panels()
		else:
			open_panel("settings")
	)
	row2.add_child(_btn_quality_badge)
	_panel_nav_buttons["settings"] = _btn_quality_badge


func _build_hazard_ticker(parent_row: Container) -> void:
	_hazard_ticker = PanelContainer.new()
	_hazard_ticker.name = "HazardTicker"
	_hazard_ticker.custom_minimum_size = Vector2(360.0, 0.0)
	_hazard_ticker.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_hazard_ticker.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_hazard_ticker.visible = false
	_hazard_ticker.mouse_filter = Control.MOUSE_FILTER_STOP
	_hazard_ticker.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.06, 0.08, 0.90), COL_AMBER, 8, 1, 8, 6))
	parent_row.add_child(_hazard_ticker)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	_hazard_ticker.add_child(vb)

	var hdr := HBoxContainer.new()
	vb.add_child(hdr)

	var title := Label.new()
	title.text = "ACTIVE HAZARD ALERTS"
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", COL_AMBER)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	_btn_reset_breaker = Button.new()
	_btn_reset_breaker.name = "ResetBreakerButton"
	_btn_reset_breaker.text = "Reset Breaker"
	_btn_reset_breaker.visible = false
	_configure_non_modal_button(_btn_reset_breaker)
	_style_chip_button(_btn_reset_breaker, COL_RED, true)
	_btn_reset_breaker.pressed.connect(_on_reset_breaker_pressed)
	hdr.add_child(_btn_reset_breaker)

	_hazard_list_box = VBoxContainer.new()
	_hazard_list_box.add_theme_constant_override("separation", 3)
	vb.add_child(_hazard_list_box)


func _build_status_toast() -> void:
	_status_toast = PanelContainer.new()
	_status_toast.name = "StatusToast"
	_status_toast.anchor_left = 1.0
	_status_toast.anchor_right = 1.0
	_status_toast.anchor_top = 0.0
	_status_toast.anchor_bottom = 0.0
	_status_toast.offset_left = -390.0
	_status_toast.offset_right = -10.0
	_status_toast.offset_top = 88.0
	_status_toast.visible = false
	_status_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_toast.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_DARK, COL_EMERALD, 6, 1, 10, 6))
	_root.add_child(_status_toast)

	_status_toast_label = Label.new()
	_status_toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_toast_label.add_theme_font_size_override("font_size", 12)
	_status_toast.add_child(_status_toast_label)


func _build_interact_prompt() -> void:
	_interact_prompt = PanelContainer.new()
	_interact_prompt.name = "InteractPrompt"
	_interact_prompt.anchor_left = 0.5
	_interact_prompt.anchor_right = 0.5
	_interact_prompt.anchor_top = 1.0
	_interact_prompt.anchor_bottom = 1.0
	_interact_prompt.offset_left = -180.0
	_interact_prompt.offset_right = 180.0
	_interact_prompt.offset_top = -126.0
	_interact_prompt.offset_bottom = -86.0
	_interact_prompt.visible = false
	_interact_prompt.mouse_filter = Control.MOUSE_FILTER_STOP
	_interact_prompt.add_theme_stylebox_override("panel", _make_panel_style(Color(0.06, 0.11, 0.16, 0.92), COL_CYAN, 18, 2, 14, 6))
	_root.add_child(_interact_prompt)

	_btn_interact_prompt = Button.new()
	_btn_interact_prompt.name = "InteractPromptButton"
	_btn_interact_prompt.flat = true
	_btn_interact_prompt.text = "[E] Interact"
	_configure_non_modal_button(_btn_interact_prompt)
	_btn_interact_prompt.pressed.connect(func() -> void:
		if player != null:
			player.trigger_virtual_interact()
	)
	_interact_prompt.add_child(_btn_interact_prompt)

	_workbench_prompt = PanelContainer.new()
	_workbench_prompt.name = "WorkbenchPrompt"
	_workbench_prompt.anchor_left = 0.5
	_workbench_prompt.anchor_right = 0.5
	_workbench_prompt.anchor_top = 1.0
	_workbench_prompt.anchor_bottom = 1.0
	_workbench_prompt.offset_left = -220.0
	_workbench_prompt.offset_right = 220.0
	_workbench_prompt.offset_top = -172.0
	_workbench_prompt.offset_bottom = -134.0
	_workbench_prompt.visible = false
	_workbench_prompt.mouse_filter = Control.MOUSE_FILTER_STOP
	_workbench_prompt.add_theme_stylebox_override("panel", _make_panel_style(Color(0.06, 0.12, 0.15, 0.92), COL_EMERALD, 18, 2, 14, 5))
	_root.add_child(_workbench_prompt)

	_btn_workbench_prompt = Button.new()
	_btn_workbench_prompt.name = "WorkbenchPromptButton"
	_btn_workbench_prompt.flat = true
	_btn_workbench_prompt.text = "[F] Open workbench"
	_configure_non_modal_button(_btn_workbench_prompt)
	_btn_workbench_prompt.pressed.connect(func() -> void:
		if main_ref != null and main_ref.has_method("open_lab_workbench"):
			main_ref.call("open_lab_workbench", _workbench_prompt_repo_id)
		else:
			open_lab_workbench(_workbench_prompt_repo_id)
	)
	_workbench_prompt.add_child(_btn_workbench_prompt)


func _build_build_mode_bar() -> void:
	_build_bar = PanelContainer.new()
	_build_bar.name = "BuildBar"
	_build_bar.anchor_left = 0.0
	_build_bar.anchor_right = 1.0
	_build_bar.anchor_top = 1.0
	_build_bar.anchor_bottom = 1.0
	_build_bar.offset_left = 10.0
	_build_bar.offset_right = -10.0
	_build_bar.offset_top = -132.0
	_build_bar.offset_bottom = -8.0
	_build_bar.visible = false
	_build_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_build_bar.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_DARK, COL_EMERALD, 8, 2, 10, 8))
	_root.add_child(_build_bar)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	_build_bar.add_child(vb)

	var ctrl_row := HBoxContainer.new()
	ctrl_row.add_theme_constant_override("separation", 6)
	vb.add_child(ctrl_row)

	var btitle := Label.new()
	btitle.text = "BUILD MODE"
	btitle.add_theme_color_override("font_color", COL_EMERALD)
	ctrl_row.add_child(btitle)

	_build_snap_btn = Button.new()
	_build_snap_btn.text = "[G] Snap: ON"
	_configure_non_modal_button(_build_snap_btn)
	_build_snap_btn.pressed.connect(func() -> void:
		if build_mode != null:
			build_mode.toggle_grid_snap()
			refresh_hud()
	)
	ctrl_row.add_child(_build_snap_btn)

	var rot_l := Button.new()
	rot_l.text = "[Q] Rot -45°"
	_configure_non_modal_button(rot_l)
	rot_l.pressed.connect(func() -> void:
		if build_mode != null:
			build_mode.rotate_ghost(-PI * 0.25)
			refresh_hud()
	)
	ctrl_row.add_child(rot_l)

	var rot_r := Button.new()
	rot_r.text = "[R] Rot +45°"
	_configure_non_modal_button(rot_r)
	rot_r.pressed.connect(func() -> void:
		if build_mode != null:
			build_mode.rotate_ghost(PI * 0.25)
			refresh_hud()
	)
	ctrl_row.add_child(rot_r)

	var sc_dn := Button.new()
	sc_dn.text = "[ Scale -"
	_configure_non_modal_button(sc_dn)
	sc_dn.pressed.connect(func() -> void:
		if build_mode != null:
			build_mode.adjust_scale(-0.1)
			refresh_hud()
	)
	ctrl_row.add_child(sc_dn)

	var sc_up := Button.new()
	sc_up.text = "] Scale +"
	_configure_non_modal_button(sc_up)
	sc_up.pressed.connect(func() -> void:
		if build_mode != null:
			build_mode.adjust_scale(0.1)
			refresh_hud()
	)
	ctrl_row.add_child(sc_up)

	var place_btn := Button.new()
	place_btn.name = "BuildPlaceButton"
	place_btn.text = "Place Structure"
	_configure_non_modal_button(place_btn)
	_style_chip_button(place_btn, COL_EMERALD, true)
	place_btn.pressed.connect(func() -> void:
		if build_mode != null:
			var res := build_mode.confirm_place(false)
			if bool(res.get("ok", false)):
				show_toast("Placed %s ($%.0f)." % [build_mode.selected_type_id, float(res.get("cost_usd", 0.0))], false)
				state_mutated.emit()
			else:
				show_toast("Placement failed: %s." % str(res.get("reason", "invalid")), true)
			refresh_hud()
	)
	ctrl_row.add_child(place_btn)

	var exit_btn := Button.new()
	exit_btn.text = "Exit [B]"
	_configure_non_modal_button(exit_btn)
	exit_btn.pressed.connect(func() -> void:
		if build_mode != null:
			build_mode.set_active(false)
			state_mutated.emit()
			refresh_hud()
	)
	ctrl_row.add_child(exit_btn)

	_build_preview_label = RichTextLabel.new()
	_build_preview_label.bbcode_enabled = true
	_build_preview_label.fit_content = true
	_build_preview_label.scroll_active = false
	_build_preview_label.custom_minimum_size = Vector2(0.0, 22.0)
	vb.add_child(_build_preview_label)

	var scroll := ScrollContainer.new()
	scroll.name = "BuildCatalogScroll"
	scroll.custom_minimum_size = Vector2(0.0, 42.0)
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	var items_hbox := HBoxContainer.new()
	items_hbox.name = "BuildCatalogRow"
	items_hbox.add_theme_constant_override("separation", 6)
	scroll.add_child(items_hbox)


func _build_mobile_touch_hud() -> void:
	_mobile_touch_hud = Control.new()
	_mobile_touch_hud.name = "MobileTouchHud"
	_mobile_touch_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_mobile_touch_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mobile_touch_hud.visible = false
	_root.add_child(_mobile_touch_hud)

	# Left virtual D-Pad
	_mobile_dpad_cells.clear()
	_mobile_dpad_buttons.clear()
	_mobile_act_buttons.clear()
	_mobile_layout_initialized = false

	_mobile_dpad_panel = PanelContainer.new()
	_mobile_dpad_panel.name = "MobileDpadPanel"
	_mobile_dpad_panel.anchor_left = 0.0
	_mobile_dpad_panel.anchor_top = 1.0
	_mobile_dpad_panel.anchor_bottom = 1.0
	_mobile_dpad_panel.offset_left = 18.0
	_mobile_dpad_panel.offset_top = -178.0
	_mobile_dpad_panel.offset_right = 178.0
	_mobile_dpad_panel.offset_bottom = -18.0
	_mobile_dpad_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_mobile_dpad_panel.add_theme_stylebox_override("panel", _make_panel_style(Color(0.06, 0.09, 0.13, 0.65), COL_BORDER, 14, 1, 8, 8))
	_mobile_touch_hud.add_child(_mobile_dpad_panel)

	_mobile_dpad_grid = GridContainer.new()
	_mobile_dpad_grid.columns = 3
	_mobile_dpad_grid.add_theme_constant_override("h_separation", 4)
	_mobile_dpad_grid.add_theme_constant_override("v_separation", 4)
	_mobile_dpad_panel.add_child(_mobile_dpad_grid)

	var dirs := [
		"", "up", "",
		"left", "", "right",
		"", "down", "",
	]
	var glyphs := {
		"up": "^",
		"down": "v",
		"left": "<",
		"right": ">",
	}
	for d in dirs:
		if str(d).is_empty():
			var blank := Control.new()
			blank.custom_minimum_size = Vector2(44.0, 44.0)
			_mobile_dpad_grid.add_child(blank)
			_mobile_dpad_cells.append(blank)
		else:
			var dkey := str(d)
			var btn := Button.new()
			btn.name = "MobileDpad_%s" % dkey
			btn.text = str(glyphs[dkey])
			btn.custom_minimum_size = Vector2(44.0, 44.0)
			_configure_non_modal_button(btn)
			btn.button_down.connect(_on_dpad_changed.bind(dkey, true))
			btn.button_up.connect(_on_dpad_changed.bind(dkey, false))
			_mobile_dpad_grid.add_child(btn)
			_mobile_dpad_cells.append(btn)
			_mobile_dpad_buttons.append(btn)

	# Right look-drag zone
	var look_pad := Control.new()
	look_pad.name = "MobileLookPad"
	look_pad.anchor_left = 0.55
	look_pad.anchor_right = 1.0
	look_pad.anchor_top = 0.25
	look_pad.anchor_bottom = 0.72
	look_pad.mouse_filter = Control.MOUSE_FILTER_PASS
	look_pad.gui_input.connect(_on_mobile_look_input)
	_mobile_touch_hud.add_child(look_pad)

	# Right action buttons cluster (2x3 grid: Jump, Climb, Interact, 1st/3rd, Chat, Build)
	_mobile_act_panel = PanelContainer.new()
	_mobile_act_panel.name = "MobileActionsPanel"
	_mobile_act_panel.anchor_left = 1.0
	_mobile_act_panel.anchor_right = 1.0
	_mobile_act_panel.anchor_top = 1.0
	_mobile_act_panel.anchor_bottom = 1.0
	_mobile_act_panel.offset_left = -226.0
	_mobile_act_panel.offset_right = -16.0
	_mobile_act_panel.offset_top = -172.0
	_mobile_act_panel.offset_bottom = -18.0
	_mobile_act_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_mobile_act_panel.add_theme_stylebox_override("panel", _make_panel_style(Color(0.06, 0.09, 0.13, 0.65), COL_BORDER, 14, 1, 8, 8))
	_mobile_touch_hud.add_child(_mobile_act_panel)

	_mobile_act_grid = GridContainer.new()
	_mobile_act_grid.columns = 2
	_mobile_act_grid.add_theme_constant_override("h_separation", 6)
	_mobile_act_grid.add_theme_constant_override("v_separation", 6)
	_mobile_act_panel.add_child(_mobile_act_grid)

	var m_jump := Button.new()
	m_jump.name = "MobileJumpButton"
	m_jump.text = "Jump"
	m_jump.custom_minimum_size = Vector2(92.0, 40.0)
	_configure_non_modal_button(m_jump)
	m_jump.pressed.connect(func() -> void:
		if player != null:
			player.trigger_virtual_jump()
	)
	_mobile_act_grid.add_child(m_jump)
	_mobile_act_buttons.append(m_jump)

	var m_climb := Button.new()
	m_climb.name = "MobileClimbButton"
	m_climb.text = "Climb"
	m_climb.custom_minimum_size = Vector2(92.0, 40.0)
	_configure_non_modal_button(m_climb)
	m_climb.button_down.connect(_on_mobile_climb_changed.bind(true))
	m_climb.button_up.connect(_on_mobile_climb_changed.bind(false))
	_mobile_act_grid.add_child(m_climb)
	_mobile_act_buttons.append(m_climb)

	var m_inter := Button.new()
	m_inter.name = "MobileInteractButton"
	m_inter.text = "Interact"
	m_inter.custom_minimum_size = Vector2(92.0, 40.0)
	_configure_non_modal_button(m_inter)
	m_inter.pressed.connect(func() -> void:
		if player != null:
			player.trigger_virtual_interact()
	)
	_mobile_act_grid.add_child(m_inter)
	_mobile_act_buttons.append(m_inter)

	var m_cam := Button.new()
	m_cam.name = "MobileCameraButton"
	m_cam.text = "1st/3rd"
	m_cam.custom_minimum_size = Vector2(92.0, 40.0)
	_configure_non_modal_button(m_cam)
	m_cam.pressed.connect(func() -> void:
		if player != null:
			player.toggle_camera_mode()
			refresh_hud()
	)
	_mobile_act_grid.add_child(m_cam)
	_mobile_act_buttons.append(m_cam)

	var m_chat := Button.new()
	m_chat.name = "MobileChatButton"
	m_chat.text = "Chat"
	m_chat.custom_minimum_size = Vector2(92.0, 40.0)
	_configure_non_modal_button(m_chat)
	m_chat.pressed.connect(func() -> void:
		open_panel("chat")
	)
	_mobile_act_grid.add_child(m_chat)
	_mobile_act_buttons.append(m_chat)

	var m_build := Button.new()
	m_build.name = "MobileBuildButton"
	m_build.text = "Build"
	m_build.custom_minimum_size = Vector2(92.0, 40.0)
	_configure_non_modal_button(m_build)
	m_build.pressed.connect(func() -> void:
		if build_mode != null:
			build_mode.toggle_active()
			refresh_hud()
	)
	_mobile_act_grid.add_child(m_build)
	_mobile_act_buttons.append(m_build)


func _build_modal_layer() -> void:
	_modal_backdrop = Control.new()
	_modal_backdrop.name = "ModalBackdrop"
	_modal_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_modal_backdrop.offset_top = 88.0
	_modal_backdrop.visible = false
	_modal_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_modal_backdrop)

	_modal_dim = ColorRect.new()
	_modal_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_modal_dim.color = Color(0.02, 0.04, 0.06, 0.45)
	_modal_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_backdrop.add_child(_modal_dim)

	_build_grow_console_modal()
	_build_robot_chat_modal()
	_build_workshop_modal()
	_build_satellite_desk_modal()
	_build_gig_modal()
	_build_settings_save_modal()
	_build_bio_labs_modal()
	_build_kitchen_modal()
	_build_activities_modal()
	_build_soft_contact_modal()
	_build_offworld_biome_modal()
	_build_motor_lab_modal()
	_build_lab_workbench_modal()


func _create_modal_shell(node_name: String, panel_key: String, title_text: String, accent: Color, width_px: float, height_px: float) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.name = node_name
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -width_px * 0.5
	panel.offset_right = width_px * 0.5
	panel.offset_top = -height_px * 0.5
	panel.offset_bottom = height_px * 0.5
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_DARK, accent, 10, 2, 14, 12))
	_modal_backdrop.add_child(panel)
	_modal_panels[panel_key] = panel

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	panel.add_child(outer)

	var hdr := HBoxContainer.new()
	outer.add_child(hdr)

	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", accent)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	var close_btn := Button.new()
	close_btn.name = "ModalCloseButton"
	close_btn.text = "X Close [Esc]"
	close_btn.pressed.connect(close_all_panels)
	hdr.add_child(close_btn)

	var sep := HSeparator.new()
	outer.add_child(sep)
	return outer


func _build_grow_console_modal() -> void:
	var outer := _create_modal_shell("GrowConsole", "grow", "HYDROPONIC GROW HOUSE CONSOLE (NO SAFETY LOCKOUTS)", COL_EMERALD, 760.0, 520.0)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	outer.add_child(scroll)

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	scroll.add_child(content)

	# Controls grid (sliders + spinboxes synced cleanly)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	content.add_child(grid)

	var temp_pair := _add_slider_spin_row(grid, "Target Temp (°C) [5..55]", 5.0, 55.0, 0.5, 22.0)
	_grow_temp_slider = temp_pair["slider"]
	_grow_temp_spin = temp_pair["spin"]
	_grow_temp_spin.name = "GrowTempSpin"

	var rh_pair := _add_slider_spin_row(grid, "Target RH (%) [10..100]", 10.0, 100.0, 1.0, 62.0)
	_grow_rh_slider = rh_pair["slider"]
	_grow_rh_spin = rh_pair["spin"]
	_grow_rh_spin.name = "GrowRhSpin"

	var ppfd_pair := _add_slider_spin_row(grid, "PPFD (µmol/m²/s) [0..2000]", 0.0, 2000.0, 25.0, 350.0)
	_grow_ppfd_slider = ppfd_pair["slider"]
	_grow_ppfd_spin = ppfd_pair["spin"]
	_grow_ppfd_spin.name = "GrowPpfdSpin"

	var ec_pair := _add_slider_spin_row(grid, "Nutrient Salt EC (mS/cm) [0..10]", 0.0, 10.0, 0.1, 1.8)
	_grow_ec_slider = ec_pair["slider"]
	_grow_ec_spin = ec_pair["spin"]
	_grow_ec_spin.name = "GrowEcSpin"

	var irrig_pair := _add_slider_spin_row(grid, "Irrigation (L/h) [0..30]", 0.0, 30.0, 0.5, 6.0)
	_grow_irrig_slider = irrig_pair["slider"]
	_grow_irrig_spin = irrig_pair["spin"]
	_grow_irrig_spin.name = "GrowIrrigSpin"

	var extra_row := HBoxContainer.new()
	extra_row.add_theme_constant_override("separation", 12)
	content.add_child(extra_row)

	var photo_lbl := Label.new()
	photo_lbl.text = "Photoperiod (h/d):"
	extra_row.add_child(photo_lbl)
	_grow_photo_spin = SpinBox.new()
	_grow_photo_spin.name = "GrowPhotoSpin"
	_grow_photo_spin.min_value = 0.0
	_grow_photo_spin.max_value = 24.0
	_grow_photo_spin.step = 0.5
	_grow_photo_spin.value = 16.0
	extra_row.add_child(_grow_photo_spin)

	var co2_lbl := Label.new()
	co2_lbl.text = "CO₂ (ppm):"
	extra_row.add_child(co2_lbl)
	_grow_co2_spin = SpinBox.new()
	_grow_co2_spin.name = "GrowCo2Spin"
	_grow_co2_spin.min_value = 200.0
	_grow_co2_spin.max_value = 3000.0
	_grow_co2_spin.step = 50.0
	_grow_co2_spin.value = 900.0
	extra_row.add_child(_grow_co2_spin)

	_grow_dehum_check = CheckBox.new()
	_grow_dehum_check.text = "Dehumidifier ON"
	_grow_dehum_check.button_pressed = true
	extra_row.add_child(_grow_dehum_check)

	_grow_breaker_bypass_check = CheckBox.new()
	_grow_breaker_bypass_check.text = "Breaker Override"
	_grow_breaker_bypass_check.button_pressed = false
	extra_row.add_child(_grow_breaker_bypass_check)

	# Action buttons
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	content.add_child(actions)

	var apply_btn := Button.new()
	apply_btn.name = "GrowApplyButton"
	apply_btn.text = "Apply Controls"
	_style_chip_button(apply_btn, COL_EMERALD, true)
	apply_btn.pressed.connect(_on_grow_apply_pressed)
	actions.add_child(apply_btn)

	var replant_btn := Button.new()
	replant_btn.name = "GrowReplantButton"
	replant_btn.text = "Replant Racks"
	replant_btn.pressed.connect(replant_grow_racks)
	actions.add_child(replant_btn)

	_grow_reset_breaker_btn = Button.new()
	_grow_reset_breaker_btn.text = "Reset Tripped Breaker"
	_grow_reset_breaker_btn.visible = false
	_style_chip_button(_grow_reset_breaker_btn, COL_RED, true)
	_grow_reset_breaker_btn.pressed.connect(_on_reset_breaker_pressed)
	actions.add_child(_grow_reset_breaker_btn)

	# Live telemetry card
	var read_card := PanelContainer.new()
	read_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	content.add_child(read_card)

	_grow_readout_label = RichTextLabel.new()
	_grow_readout_label.bbcode_enabled = true
	_grow_readout_label.fit_content = true
	_grow_readout_label.scroll_active = false
	read_card.add_child(_grow_readout_label)

	var warn_card := PanelContainer.new()
	warn_card.add_theme_stylebox_override("panel", _make_panel_style(Color(0.11, 0.08, 0.08, 0.92), COL_AMBER, 6, 1, 10, 8))
	content.add_child(warn_card)

	_grow_warnings_label = RichTextLabel.new()
	_grow_warnings_label.bbcode_enabled = true
	_grow_warnings_label.fit_content = true
	_grow_warnings_label.scroll_active = false
	warn_card.add_child(_grow_warnings_label)

	_build_lab_experiment_card(
		content,
		"grow",
		"GrowLabRunExperimentBtn",
		"GrowLabExperimentStatusLabel",
		"GrowLabSaveArtifactBtn"
	)


func _add_slider_spin_row(grid: GridContainer, label_text: String, min_v: float, max_v: float, step_v: float, init_v: float) -> Dictionary:
	var lbl := Label.new()
	lbl.text = label_text
	grid.add_child(lbl)

	var sl := HSlider.new()
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step_v
	sl.value = init_v
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.custom_minimum_size = Vector2(240.0, 20.0)
	grid.add_child(sl)

	var sp := SpinBox.new()
	sp.min_value = min_v
	sp.max_value = max_v
	sp.step = step_v
	sp.value = init_v
	sp.custom_minimum_size = Vector2(96.0, 24.0)
	grid.add_child(sp)

	sl.value_changed.connect(func(v: float) -> void:
		if not _syncing_ui and not is_equal_approx(sp.value, v):
			sp.value = v
	)
	sp.value_changed.connect(func(v: float) -> void:
		if not _syncing_ui and not is_equal_approx(sl.value, v):
			sl.value = v
	)
	return {"slider": sl, "spin": sp}


func _build_voice_control_strip(parent_box: VBoxContainer, is_settings_mirror: bool) -> void:
	var prefix := "Settings" if is_settings_mirror else ""
	var card := PanelContainer.new()
	card.name = "%sVoiceControlStrip" % prefix
	card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 8, 5))
	parent_box.add_child(card)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	card.add_child(vbox)

	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 6)
	row.add_theme_constant_override("v_separation", 4)
	vbox.add_child(row)

	var kb_btn := Button.new()
	kb_btn.name = "%sKeyboardOnlyButton" % prefix
	kb_btn.text = "Keyboard Only"
	kb_btn.tooltip_text = "One-click preset: turn STT and TTS off and type on keyboard"
	_style_chip_button(kb_btn, COL_EMERALD, true)
	kb_btn.pressed.connect(_on_voice_keyboard_only_pressed)
	row.add_child(kb_btn)

	var stt_chk := CheckButton.new()
	stt_chk.name = "%sSttToggleCheck" % prefix
	stt_chk.text = "STT Mic"
	stt_chk.button_pressed = false
	stt_chk.toggled.connect(_on_voice_stt_toggled)
	row.add_child(stt_chk)

	var mic_btn := Button.new()
	mic_btn.name = "%sMicSpeakButton" % prefix
	mic_btn.text = "Speak [Mic]"
	mic_btn.disabled = true
	_style_chip_button(mic_btn, COL_BORDER, false)
	mic_btn.pressed.connect(_on_voice_mic_pressed)
	row.add_child(mic_btn)

	var tts_chk := CheckButton.new()
	tts_chk.name = "%sTtsToggleCheck" % prefix
	tts_chk.text = "TTS Voice"
	tts_chk.button_pressed = false
	tts_chk.toggled.connect(_on_voice_tts_toggled)
	row.add_child(tts_chk)

	var stop_btn := Button.new()
	stop_btn.name = "%sStopAudioButton" % prefix
	stop_btn.text = "Stop Audio"
	_style_chip_button(stop_btn, COL_BORDER, false)
	stop_btn.pressed.connect(_on_voice_stop_audio_pressed)
	row.add_child(stop_btn)

	var rate_lbl := Label.new()
	rate_lbl.text = "Rate:"
	rate_lbl.add_theme_font_size_override("font_size", 12)
	rate_lbl.add_theme_color_override("font_color", COL_MUTED)
	row.add_child(rate_lbl)

	var rate_opt := OptionButton.new()
	rate_opt.name = "%sTtsRateOption" % prefix
	for rlbl in TTS_RATE_LABELS:
		rate_opt.add_item(rlbl)
	rate_opt.select(1)
	rate_opt.item_selected.connect(_on_voice_rate_selected)
	row.add_child(rate_opt)

	var status_lbl := Label.new()
	status_lbl.name = "%sVoiceStatusLabel" % prefix
	status_lbl.text = VoiceBridge.KEYBOARD_ONLY_STATUS
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.add_theme_font_size_override("font_size", 12)
	status_lbl.add_theme_color_override("font_color", COL_EMERALD)
	vbox.add_child(status_lbl)

	if is_settings_mirror:
		_settings_voice_kb_btn = kb_btn
		_settings_voice_stt_chk = stt_chk
		_settings_voice_mic_btn = mic_btn
		_settings_voice_tts_chk = tts_chk
		_settings_voice_stop_btn = stop_btn
		_settings_voice_rate_opt = rate_opt
		_settings_voice_status_label = status_lbl
	else:
		_voice_kb_btn = kb_btn
		_voice_stt_chk = stt_chk
		_voice_mic_btn = mic_btn
		_voice_tts_chk = tts_chk
		_voice_stop_btn = stop_btn
		_voice_rate_opt = rate_opt
		_voice_status_label = status_lbl


func _build_robot_chat_modal() -> void:
	var outer := _create_modal_shell("RobotChatDrawer", "chat", "HUMANOID ROBOT DIALOGUE & TASK ROUTER", COL_CYAN, 780.0, 550.0)

	# Voice / Keyboard Toggle Strip (defaults strictly to Keyboard Only)
	_build_voice_control_strip(outer, false)

	# Pluggable Dialogue AI Provider Strip (Offline Deterministic / Browser WebGPU AI / Local Loopback LLM)
	var prov_strip := PanelContainer.new()
	prov_strip.name = "DialogueProviderStrip"
	prov_strip.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 8, 4))
	outer.add_child(prov_strip)

	var prov_row := HFlowContainer.new()
	prov_row.name = "ChatProviderRow"
	prov_row.add_theme_constant_override("h_separation", 6)
	prov_row.add_theme_constant_override("v_separation", 4)
	prov_strip.add_child(prov_row)

	var prov_lbl := Label.new()
	prov_lbl.text = "AI Provider:"
	prov_lbl.add_theme_font_size_override("font_size", 12)
	prov_lbl.add_theme_color_override("font_color", COL_MUTED)
	prov_row.add_child(prov_lbl)

	for pspec in [
		{"id": "offline_deterministic", "label": "Offline Deterministic"},
		{"id": "browser_webgpu_llm", "label": "Browser WebGPU AI"},
		{"id": "local_loopback_llm", "label": "Local Loopback LLM"},
	]:
		var pid := str(pspec["id"])
		var pbtn := Button.new()
		pbtn.name = "ChatProviderBtn_%s" % pid
		pbtn.text = str(pspec["label"])
		pbtn.add_theme_font_size_override("font_size", 11)
		_style_chip_button(pbtn, COL_EMERALD if pid == "offline_deterministic" else COL_BORDER, pid == "offline_deterministic")
		pbtn.pressed.connect(_on_chat_provider_selected.bind(pid))
		prov_row.add_child(pbtn)
		_chat_provider_buttons[pid] = pbtn

	_chat_provider_pill = PanelContainer.new()
	_chat_provider_pill.name = "DialogueProviderPill"
	_chat_provider_pill.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.12, 0.17, 0.96), COL_EMERALD, 6, 1, 8, 3))
	prov_row.add_child(_chat_provider_pill)

	_chat_provider_status_label = Label.new()
	_chat_provider_status_label.name = "DialogueProviderStatusLabel"
	_chat_provider_status_label.text = "Backend: Offline Deterministic"
	_chat_provider_status_label.add_theme_font_size_override("font_size", 11)
	_chat_provider_status_label.add_theme_color_override("font_color", COL_EMERALD)
	_chat_provider_pill.add_child(_chat_provider_status_label)

	# Dynamic robot selector row
	var sel_row := HBoxContainer.new()
	sel_row.add_theme_constant_override("separation", 8)
	outer.add_child(sel_row)

	var sel_lbl := Label.new()
	sel_lbl.text = "Active Robot:"
	sel_row.add_child(sel_lbl)

	_chat_robot_selector_box = HFlowContainer.new()
	_chat_robot_selector_box.name = "ChatRobotSelectorBox"
	_chat_robot_selector_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_robot_selector_box.add_theme_constant_override("h_separation", 6)
	_chat_robot_selector_box.add_theme_constant_override("v_separation", 4)
	sel_row.add_child(_chat_robot_selector_box)

	_chat_telemetry_label = Label.new()
	_chat_telemetry_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_chat_telemetry_label.add_theme_font_size_override("font_size", 12)
	_chat_telemetry_label.add_theme_color_override("font_color", COL_MUTED)
	outer.add_child(_chat_telemetry_label)

	# Quick command chips (M1 + M2 lab/kitchen/weather queries)
	var chips_grid := HFlowContainer.new()
	chips_grid.add_theme_constant_override("h_separation", 6)
	chips_grid.add_theme_constant_override("v_separation", 4)
	outer.add_child(chips_grid)

	for chip in [
		{"label": "Follow me", "cmd": "follow me"},
		{"label": "Stay here", "cmd": "stay here"},
		{"label": "Dock at workshop", "cmd": "dock at workshop"},
		{"label": "Report drone progress", "cmd": "report your progress on drone fabrication"},
		{"label": "Tend grow room", "cmd": "tend grow room"},
		{"label": "Clean area", "cmd": "clean grow room"},
		{"label": "Maintenance", "cmd": "maintenance"},
		{"label": "Weightlifting", "cmd": "weightlifting"},
		{"label": "Bioprint status", "cmd": "bioprint status"},
		{"label": "Kitchen status", "cmd": "kitchen status"},
		{"label": "Weather status", "cmd": "weather status"},
		{"label": "ECLSS status", "cmd": "eclss status"},
		{"label": "Status", "cmd": "status"},
	]:
		var cmd_text := str(chip["cmd"])
		var cbtn := Button.new()
		cbtn.text = str(chip["label"])
		cbtn.pressed.connect(func() -> void:
			submit_chat_message(_selected_chat_robot, cmd_text)
		)
		chips_grid.add_child(cbtn)

	# Transcript box
	var log_card := PanelContainer.new()
	log_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_INPUT, COL_BORDER, 6, 1, 10, 8))
	outer.add_child(log_card)

	_chat_transcript = RichTextLabel.new()
	_chat_transcript.name = "ChatTranscript"
	_chat_transcript.bbcode_enabled = true
	_chat_transcript.scroll_following = true
	_chat_transcript.selection_enabled = true
	_chat_transcript.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_card.add_child(_chat_transcript)

	# Input bar
	var input_row := HBoxContainer.new()
	input_row.add_theme_constant_override("separation", 8)
	outer.add_child(input_row)

	_chat_input = LineEdit.new()
	_chat_input.name = "ChatInput"
	_chat_input.placeholder_text = "Type a robot command (e.g. 'follow me', 'report drone progress', 'tend grow room')..."
	_chat_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_input.text_submitted.connect(_on_chat_text_submitted)
	input_row.add_child(_chat_input)

	var send_btn := Button.new()
	send_btn.name = "ChatSendButton"
	send_btn.text = "Send"
	_style_chip_button(send_btn, COL_CYAN, true)
	send_btn.pressed.connect(func() -> void:
		_on_chat_text_submitted(_chat_input.text)
	)
	input_row.add_child(send_btn)


func _build_workshop_modal() -> void:
	var outer := _create_modal_shell("WorkshopPanel", "workshop", "ROBOT WORKSHOP, FLEET FABRICATION, COVERINGS & PART SWAPPER", COL_AMBER, 860.0, 560.0)

	# Dynamic fleet selector row
	var fleet_row := HBoxContainer.new()
	fleet_row.add_theme_constant_override("separation", 8)
	outer.add_child(fleet_row)

	_ws_robot_selector_box = HFlowContainer.new()
	_ws_robot_selector_box.name = "WorkshopRobotSelectorBox"
	_ws_robot_selector_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ws_robot_selector_box.add_theme_constant_override("h_separation", 6)
	_ws_robot_selector_box.add_theme_constant_override("v_separation", 4)
	fleet_row.add_child(_ws_robot_selector_box)

	_ws_fleet_count_label = Label.new()
	_ws_fleet_count_label.name = "WorkshopFleetCountLabel"
	_ws_fleet_count_label.text = "Fleet: 2 / %d" % RobotFleetSim.MAX_ROBOT_FLEET
	_ws_fleet_count_label.add_theme_font_size_override("font_size", 12)
	_ws_fleet_count_label.add_theme_color_override("font_color", COL_CYAN)
	fleet_row.add_child(_ws_fleet_count_label)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 8)
	outer.add_child(top_row)

	var call_btn := Button.new()
	call_btn.text = "Call Robot to Workshop"
	call_btn.pressed.connect(func() -> void:
		if sim != null:
			sim.robots.dock_at_workshop(_selected_workshop_robot)
			show_toast("Dispatched %s to Robot Workshop." % _selected_workshop_robot, false)
			state_mutated.emit()
			refresh_hud()
	)
	top_row.add_child(call_btn)

	_ws_charge_check = CheckBox.new()
	_ws_charge_check.text = "Recharge on Pad"
	_ws_charge_check.button_pressed = true
	_ws_charge_check.toggled.connect(func(on: bool) -> void:
		if not _syncing_ui and sim != null:
			sim.robots.set_robot_charging(_selected_workshop_robot, on)
			state_mutated.emit()
			refresh_hud()
	)
	top_row.add_child(_ws_charge_check)

	var rep_btn := Button.new()
	rep_btn.name = "WorkshopRepairButton"
	rep_btn.text = "Repair Wear"
	_style_chip_button(rep_btn, COL_EMERALD, true)
	rep_btn.pressed.connect(func() -> void:
		repair_robot(_selected_workshop_robot)
	)
	top_row.add_child(rep_btn)

	_ws_decommission_btn = Button.new()
	_ws_decommission_btn.name = "WorkshopDecommissionButton"
	_ws_decommission_btn.text = "Decommission Unit"
	_ws_decommission_btn.visible = false
	_ws_decommission_btn.disabled = true
	_style_chip_button(_ws_decommission_btn, COL_RED, false)
	_ws_decommission_btn.pressed.connect(func() -> void:
		decommission_workshop_robot(_selected_workshop_robot)
	)
	top_row.add_child(_ws_decommission_btn)

	_ws_dock_badge = Label.new()
	_ws_dock_badge.add_theme_font_size_override("font_size", 13)
	outer.add_child(_ws_dock_badge)

	_ws_telemetry_label = Label.new()
	_ws_telemetry_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ws_telemetry_label.add_theme_font_size_override("font_size", 12)
	_ws_telemetry_label.add_theme_color_override("font_color", COL_MUTED)
	outer.add_child(_ws_telemetry_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	outer.add_child(scroll)

	var slots_box := VBoxContainer.new()
	slots_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slots_box.add_theme_constant_override("separation", 6)
	scroll.add_child(slots_box)

	# 1. Anthro-01 Coverings, Cutaway Opacity, Fabrication & Endoskeleton View Filter card
	var anthro_card := PanelContainer.new()
	anthro_card.name = "WorkshopAnthroCard"
	anthro_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	slots_box.add_child(anthro_card)

	var anthro_vb := VBoxContainer.new()
	anthro_vb.add_theme_constant_override("separation", 6)
	anthro_card.add_child(anthro_vb)

	var anthro_row := HBoxContainer.new()
	anthro_row.add_theme_constant_override("separation", 8)
	anthro_vb.add_child(anthro_row)

	var cov_lbl := Label.new()
	cov_lbl.text = "Covering:"
	cov_lbl.add_theme_font_size_override("font_size", 12)
	anthro_row.add_child(cov_lbl)

	_ws_covering_opt = OptionButton.new()
	_ws_covering_opt.name = "WorkshopCoveringOption"
	_ws_covering_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ws_covering_opt.fit_to_longest_item = false
	_ws_covering_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_ws_covering_opt.clip_text = true
	for ci in range(WS_COVERING_IDS.size()):
		_ws_covering_opt.add_item(WS_COVERING_LABELS[ci])
		if RobotFleetSim.LOCKED_COVERINGS.has(WS_COVERING_IDS[ci]):
			_ws_covering_opt.set_item_disabled(ci, true)
	_ws_covering_opt.select(0)
	_ws_covering_opt.item_selected.connect(func(idx: int) -> void:
		if _syncing_ui or idx < 0 or idx >= WS_COVERING_IDS.size():
			return
		set_workshop_robot_covering(_selected_workshop_robot, WS_COVERING_IDS[idx])
	)
	anthro_row.add_child(_ws_covering_opt)

	var view_lbl := Label.new()
	view_lbl.text = "Anthro View:"
	view_lbl.add_theme_font_size_override("font_size", 12)
	anthro_row.add_child(view_lbl)

	_ws_anthro_view_opt = OptionButton.new()
	_ws_anthro_view_opt.name = "WorkshopAnthroViewOption"
	_ws_anthro_view_opt.custom_minimum_size = Vector2(105.0, 0.0)
	for vi in range(WS_ANTHRO_VIEW_IDS.size()):
		_ws_anthro_view_opt.add_item(WS_ANTHRO_VIEW_LABELS[vi])
	_ws_anthro_view_opt.select(0)
	_ws_anthro_view_opt.item_selected.connect(func(idx: int) -> void:
		if _syncing_ui or idx < 0 or idx >= WS_ANTHRO_VIEW_IDS.size():
			return
		set_workshop_anthro_view_mode(WS_ANTHRO_VIEW_IDS[idx])
	)
	anthro_row.add_child(_ws_anthro_view_opt)

	_ws_anthro_mode_label = Label.new()
	_ws_anthro_mode_label.name = "WorkshopAnthroModeLabel"
	_ws_anthro_mode_label.text = "Anthro Mode: Kinematic Preview"
	_ws_anthro_mode_label.add_theme_font_size_override("font_size", 11)
	_ws_anthro_mode_label.add_theme_color_override("font_color", COL_CYAN)
	anthro_row.add_child(_ws_anthro_mode_label)

	var ws_ml_btn := Button.new()
	ws_ml_btn.name = "WorkshopMotorLabButton"
	ws_ml_btn.text = "Motor Lab"
	_style_chip_button(ws_ml_btn, COL_EMERALD, false)
	ws_ml_btn.pressed.connect(func() -> void:
		select_motor_lab_robot(_selected_workshop_robot)
		open_panel("motor_lab")
	)
	anthro_row.add_child(ws_ml_btn)

	# Cutaway / Opacity slider row
	var op_row := HBoxContainer.new()
	op_row.add_theme_constant_override("separation", 8)
	anthro_vb.add_child(op_row)

	var op_lbl := Label.new()
	op_lbl.text = "Cutaway / Opacity:"
	op_lbl.add_theme_font_size_override("font_size", 12)
	op_row.add_child(op_lbl)

	_ws_opacity_slider = HSlider.new()
	_ws_opacity_slider.name = "WorkshopCoveringOpacitySlider"
	_ws_opacity_slider.min_value = 0.0
	_ws_opacity_slider.max_value = 1.0
	_ws_opacity_slider.step = 0.05
	_ws_opacity_slider.value = RobotFleetSim.DEFAULT_COVERING_OPACITY
	_ws_opacity_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ws_opacity_slider.value_changed.connect(func(v: float) -> void:
		if _syncing_ui:
			return
		set_workshop_robot_covering_opacity(_selected_workshop_robot, v)
	)
	op_row.add_child(_ws_opacity_slider)

	_ws_opacity_label = Label.new()
	_ws_opacity_label.name = "WorkshopCoveringOpacityLabel"
	_ws_opacity_label.text = "%d%%" % int(round(RobotFleetSim.DEFAULT_COVERING_OPACITY * 100.0))
	_ws_opacity_label.custom_minimum_size = Vector2(44.0, 0.0)
	_ws_opacity_label.add_theme_font_size_override("font_size", 12)
	_ws_opacity_label.add_theme_color_override("font_color", COL_CYAN)
	op_row.add_child(_ws_opacity_label)

	# Covering inventory stock & fabrication buttons
	var cov_fab_row := HFlowContainer.new()
	cov_fab_row.add_theme_constant_override("h_separation", 8)
	cov_fab_row.add_theme_constant_override("v_separation", 4)
	anthro_vb.add_child(cov_fab_row)

	_ws_covering_stock_label = Label.new()
	_ws_covering_stock_label.name = "WorkshopCoveringStockLabel"
	_ws_covering_stock_label.text = "Covering Stock - Polymer: 0 | Metal: 0 | Bioprinted Skin: 0"
	_ws_covering_stock_label.add_theme_font_size_override("font_size", 11)
	_ws_covering_stock_label.add_theme_color_override("font_color", COL_MUTED)
	cov_fab_row.add_child(_ws_covering_stock_label)

	var poly_spec: Dictionary = RobotFleetSim.COVERING_SPECS["printed_polymer"]
	_ws_print_polymer_btn = Button.new()
	_ws_print_polymer_btn.name = "WorkshopPrintPolymerButton"
	_ws_print_polymer_btn.text = "Print Polymer Shell ($%.0f, %.1f kWh)" % [
		float(poly_spec["cost_usd"]),
		float(poly_spec["energy_kwh"]),
	]
	_style_chip_button(_ws_print_polymer_btn, COL_CYAN, false)
	_ws_print_polymer_btn.pressed.connect(func() -> void:
		fabricate_workshop_covering("printed_polymer")
	)
	cov_fab_row.add_child(_ws_print_polymer_btn)

	var metal_spec: Dictionary = RobotFleetSim.COVERING_SPECS["printed_metal"]
	_ws_mill_metal_btn = Button.new()
	_ws_mill_metal_btn.name = "WorkshopMillMetalButton"
	_ws_mill_metal_btn.text = "Mill Metal Armor ($%.0f, %.1f kWh)" % [
		float(metal_spec["cost_usd"]),
		float(metal_spec["energy_kwh"]),
	]
	_style_chip_button(_ws_mill_metal_btn, COL_AMBER, false)
	_ws_mill_metal_btn.pressed.connect(func() -> void:
		fabricate_workshop_covering("printed_metal")
	)
	cov_fab_row.add_child(_ws_mill_metal_btn)

	_ws_grow_skin_btn = Button.new()
	_ws_grow_skin_btn.name = "WorkshopGrowBioSkinButton"
	_ws_grow_skin_btn.text = "Grow Bioprinted Skin -> Bio Lab"
	_style_chip_button(_ws_grow_skin_btn, COL_EMERALD, false)
	_ws_grow_skin_btn.pressed.connect(func() -> void:
		open_bio_labs_tab("bioprinting")
	)
	cov_fab_row.add_child(_ws_grow_skin_btn)

	# Bioprinted Living Iris & Anagen Hair Pigment pickers (stored per robot; visually active on Bioprinted Skin)
	var pigment_row := HBoxContainer.new()
	pigment_row.name = "WorkshopPigmentRow"
	pigment_row.add_theme_constant_override("separation", 8)
	anthro_vb.add_child(pigment_row)

	var iris_lbl := Label.new()
	iris_lbl.text = "Iris Pigment:"
	iris_lbl.add_theme_font_size_override("font_size", 12)
	pigment_row.add_child(iris_lbl)

	_ws_iris_pigment_opt = OptionButton.new()
	_ws_iris_pigment_opt.name = "WorkshopIrisPigmentOption"
	_ws_iris_pigment_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ws_iris_pigment_opt.tooltip_text = "Living bioprinted iris pigment (restores cyan optical sensors when uncovered)."
	for ii in range(WS_IRIS_PIGMENT_IDS.size()):
		_ws_iris_pigment_opt.add_item(WS_IRIS_PIGMENT_LABELS[ii])
	_ws_iris_pigment_opt.select(0)
	_ws_iris_pigment_opt.item_selected.connect(func(idx: int) -> void:
		if _syncing_ui or idx < 0 or idx >= WS_IRIS_PIGMENT_IDS.size():
			return
		var hair_idx := clampi(_ws_hair_pigment_opt.selected if _ws_hair_pigment_opt != null else 0, 0, WS_HAIR_PIGMENT_IDS.size() - 1)
		set_workshop_robot_pigments(_selected_workshop_robot, WS_IRIS_PIGMENT_IDS[idx], WS_HAIR_PIGMENT_IDS[hair_idx])
	)
	pigment_row.add_child(_ws_iris_pigment_opt)

	var hair_lbl := Label.new()
	hair_lbl.text = "Hair Pigment:"
	hair_lbl.add_theme_font_size_override("font_size", 12)
	pigment_row.add_child(hair_lbl)

	_ws_hair_pigment_opt = OptionButton.new()
	_ws_hair_pigment_opt.name = "WorkshopHairPigmentOption"
	_ws_hair_pigment_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ws_hair_pigment_opt.tooltip_text = "Anagen scalp hair crown pigment when Bioprinted Skin is equipped."
	for hi in range(WS_HAIR_PIGMENT_IDS.size()):
		_ws_hair_pigment_opt.add_item(WS_HAIR_PIGMENT_LABELS[hi])
	_ws_hair_pigment_opt.select(0)
	_ws_hair_pigment_opt.item_selected.connect(func(idx: int) -> void:
		if _syncing_ui or idx < 0 or idx >= WS_HAIR_PIGMENT_IDS.size():
			return
		var iris_idx := clampi(_ws_iris_pigment_opt.selected if _ws_iris_pigment_opt != null else 0, 0, WS_IRIS_PIGMENT_IDS.size() - 1)
		set_workshop_robot_pigments(_selected_workshop_robot, WS_IRIS_PIGMENT_IDS[iris_idx], WS_HAIR_PIGMENT_IDS[idx])
	)
	pigment_row.add_child(_ws_hair_pigment_opt)

	_ws_pigment_hint_label = Label.new()
	_ws_pigment_hint_label.name = "WorkshopPigmentHintLabel"
	_ws_pigment_hint_label.text = "(applies when Bioprinted Skin is equipped; uncovered sensors stay glowing cyan)"
	_ws_pigment_hint_label.add_theme_font_size_override("font_size", 11)
	_ws_pigment_hint_label.add_theme_color_override("font_color", COL_MUTED)
	_ws_pigment_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	anthro_vb.add_child(_ws_pigment_hint_label)

	# 1b. Autonomous Fleet Schedule & Covering Specialization card (M9)
	var sched_card := PanelContainer.new()
	sched_card.name = "WorkshopScheduleCard"
	sched_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	slots_box.add_child(sched_card)

	var sched_vb := VBoxContainer.new()
	sched_vb.add_theme_constant_override("separation", 6)
	sched_card.add_child(sched_vb)

	var sched_hdr := Label.new()
	sched_hdr.text = "FLEET SCHEDULE & COVERING SPECIALIZATION"
	sched_hdr.add_theme_font_size_override("font_size", 11)
	sched_hdr.add_theme_color_override("font_color", COL_CYAN)
	sched_vb.add_child(sched_hdr)

	var sched_row := HBoxContainer.new()
	sched_row.add_theme_constant_override("separation", 8)
	sched_vb.add_child(sched_row)

	var task_lbl := Label.new()
	task_lbl.text = "Assigned Task:"
	task_lbl.add_theme_font_size_override("font_size", 12)
	sched_row.add_child(task_lbl)

	_ws_task_opt = OptionButton.new()
	_ws_task_opt.name = "WorkshopTaskOption"
	_ws_task_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ws_task_opt.fit_to_longest_item = false
	_ws_task_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_ws_task_opt.clip_text = true
	for ti in range(WS_TASK_IDS.size()):
		_ws_task_opt.add_item(WS_TASK_LABELS[ti])
	_ws_task_opt.select(0)
	_ws_task_opt.item_selected.connect(func(idx: int) -> void:
		if _syncing_ui or idx < 0 or idx >= WS_TASK_IDS.size():
			return
		set_workshop_robot_task(_selected_workshop_robot, WS_TASK_IDS[idx], true)
	)
	sched_row.add_child(_ws_task_opt)

	_ws_auto_assign_check = CheckBox.new()
	_ws_auto_assign_check.name = "WorkshopAutoAssignCheck"
	_ws_auto_assign_check.text = "Auto-Assign"
	_ws_auto_assign_check.button_pressed = true
	_ws_auto_assign_check.toggled.connect(func(on: bool) -> void:
		if _syncing_ui:
			return
		set_workshop_robot_auto_assign(_selected_workshop_robot, on)
	)
	sched_row.add_child(_ws_auto_assign_check)

	_ws_covering_spec_label = Label.new()
	_ws_covering_spec_label.name = "WorkshopCoveringSpecLabel"
	_ws_covering_spec_label.text = "Uncovered: +10% Telemetry | +12% Cooling"
	_ws_covering_spec_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ws_covering_spec_label.add_theme_font_size_override("font_size", 11)
	_ws_covering_spec_label.add_theme_color_override("font_color", COL_CYAN)
	sched_vb.add_child(_ws_covering_spec_label)

	# 1c. Humanoid Experiments Runner & Live Run Log card (M9)
	var exp_card := PanelContainer.new()
	exp_card.name = "WorkshopExperimentsCard"
	exp_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	slots_box.add_child(exp_card)

	var exp_vb := VBoxContainer.new()
	exp_vb.add_theme_constant_override("separation", 6)
	exp_card.add_child(exp_vb)

	var exp_hdr := Label.new()
	exp_hdr.text = "HUMANOID EXPERIMENTS (QUANTITATIVE BENCHMARKS - NO SAFETY LOCKOUTS)"
	exp_hdr.add_theme_font_size_override("font_size", 11)
	exp_hdr.add_theme_color_override("font_color", COL_AMBER)
	exp_vb.add_child(exp_hdr)

	var exp_btn_row := HFlowContainer.new()
	exp_btn_row.add_theme_constant_override("h_separation", 6)
	exp_btn_row.add_theme_constant_override("v_separation", 4)
	exp_vb.add_child(exp_btn_row)

	_ws_exp_locomotion_btn = Button.new()
	_ws_exp_locomotion_btn.name = "WorkshopExpLocomotionBtn"
	_ws_exp_locomotion_btn.text = "Locomotion Benchmark"
	_style_chip_button(_ws_exp_locomotion_btn, COL_CYAN, false)
	_ws_exp_locomotion_btn.pressed.connect(func() -> void:
		run_workshop_humanoid_experiment(_selected_workshop_robot, "locomotion_benchmark")
	)
	exp_btn_row.add_child(_ws_exp_locomotion_btn)

	_ws_exp_dexterous_btn = Button.new()
	_ws_exp_dexterous_btn.name = "WorkshopExpDexterousBtn"
	_ws_exp_dexterous_btn.text = "Dexterous Manipulation"
	_style_chip_button(_ws_exp_dexterous_btn, COL_EMERALD, false)
	_ws_exp_dexterous_btn.pressed.connect(func() -> void:
		run_workshop_humanoid_experiment(_selected_workshop_robot, "dexterous_manipulation")
	)
	exp_btn_row.add_child(_ws_exp_dexterous_btn)

	_ws_exp_thermal_btn = Button.new()
	_ws_exp_thermal_btn.name = "WorkshopExpThermalBtn"
	_ws_exp_thermal_btn.text = "Thermal & Wear Stress"
	_style_chip_button(_ws_exp_thermal_btn, COL_AMBER, false)
	_ws_exp_thermal_btn.pressed.connect(func() -> void:
		run_workshop_humanoid_experiment(_selected_workshop_robot, "thermal_wear_stress")
	)
	exp_btn_row.add_child(_ws_exp_thermal_btn)

	_ws_exp_vascular_btn = Button.new()
	_ws_exp_vascular_btn.name = "WorkshopExpVascularBtn"
	_ws_exp_vascular_btn.text = "Vascular Skin Flex"
	_style_chip_button(_ws_exp_vascular_btn, COL_EMERALD, false)
	_ws_exp_vascular_btn.pressed.connect(func() -> void:
		run_workshop_humanoid_experiment(_selected_workshop_robot, "vascular_skin_flex")
	)
	exp_btn_row.add_child(_ws_exp_vascular_btn)

	var exp_export_row := HFlowContainer.new()
	exp_export_row.add_theme_constant_override("h_separation", 6)
	exp_export_row.add_theme_constant_override("v_separation", 4)
	exp_vb.add_child(exp_export_row)

	_ws_exp_copy_json_btn = Button.new()
	_ws_exp_copy_json_btn.name = "WorkshopExpCopyJsonBtn"
	_ws_exp_copy_json_btn.text = "Copy JSON"
	_style_chip_button(_ws_exp_copy_json_btn, COL_BORDER, false)
	_ws_exp_copy_json_btn.pressed.connect(func() -> void:
		export_workshop_experiments_json("")
	)
	exp_export_row.add_child(_ws_exp_copy_json_btn)

	_ws_exp_copy_csv_btn = Button.new()
	_ws_exp_copy_csv_btn.name = "WorkshopExpCopyCsvBtn"
	_ws_exp_copy_csv_btn.text = "Copy CSV"
	_style_chip_button(_ws_exp_copy_csv_btn, COL_BORDER, false)
	_ws_exp_copy_csv_btn.pressed.connect(func() -> void:
		export_workshop_experiments_csv("")
	)
	exp_export_row.add_child(_ws_exp_copy_csv_btn)

	_ws_exp_save_repo_btn = Button.new()
	_ws_exp_save_repo_btn.name = "WorkshopExpSaveRepoBtn"
	_ws_exp_save_repo_btn.text = "Save Run to Live Repo"
	_ws_exp_save_repo_btn.disabled = true
	_ws_exp_save_repo_btn.tooltip_text = "Offline on GitHub Pages (owner-only with Local Hub). Use Copy JSON / CSV offline."
	_style_chip_button(_ws_exp_save_repo_btn, COL_CYAN, false)
	_ws_exp_save_repo_btn.pressed.connect(func() -> void:
		request_save_experiment_artifact("workshop_experiments")
	)
	exp_export_row.add_child(_ws_exp_save_repo_btn)

	_ws_exp_promote_btn = Button.new()
	_ws_exp_promote_btn.name = "WorkshopExpPromoteBtn"
	_ws_exp_promote_btn.text = "Promote Run / Direction"
	_ws_exp_promote_btn.disabled = true
	_ws_exp_promote_btn.tooltip_text = HubClient.OFFLINE_PROMOTE_HINT
	_style_chip_button(_ws_exp_promote_btn, COL_EMERALD, false)
	_ws_exp_promote_btn.pressed.connect(func() -> void:
		request_promote_run_direction("workshop_experiments")
	)
	exp_export_row.add_child(_ws_exp_promote_btn)

	_ws_exp_export_contrib_btn = Button.new()
	_ws_exp_export_contrib_btn.name = "WorkshopExpExportContribBtn"
	_ws_exp_export_contrib_btn.text = "Export Contribution Bundle"
	_ws_exp_export_contrib_btn.disabled = false
	_ws_exp_export_contrib_btn.tooltip_text = "Export signed-schema contribution bundle JSON offline for PRs or Hub promotion"
	_style_chip_button(_ws_exp_export_contrib_btn, COL_AMBER, false)
	_ws_exp_export_contrib_btn.pressed.connect(func() -> void:
		request_export_promotion_bundle("workshop_experiments")
	)
	exp_export_row.add_child(_ws_exp_export_contrib_btn)

	var exp_promote_meta_row := HBoxContainer.new()
	exp_promote_meta_row.add_theme_constant_override("separation", 6)
	exp_vb.add_child(exp_promote_meta_row)

	var dir_lbl := Label.new()
	dir_lbl.text = "Direction:"
	dir_lbl.add_theme_font_size_override("font_size", 11)
	dir_lbl.add_theme_color_override("font_color", COL_MUTED)
	exp_promote_meta_row.add_child(dir_lbl)

	_ws_promote_direction_opt = OptionButton.new()
	_ws_promote_direction_opt.name = "WorkshopPromoteDirectionOption"
	_ws_promote_direction_opt.custom_minimum_size = Vector2(150.0, 26.0)
	_ws_promote_direction_opt.add_item("Benchmark Run", 0)
	_ws_promote_direction_opt.set_item_metadata(0, "benchmark_run")
	_ws_promote_direction_opt.add_item("Covering Trade", 1)
	_ws_promote_direction_opt.set_item_metadata(1, "covering_trade")
	_ws_promote_direction_opt.add_item("Policy Direction", 2)
	_ws_promote_direction_opt.set_item_metadata(2, "policy_direction")
	_ws_promote_direction_opt.add_item("Fleet Dispatch", 3)
	_ws_promote_direction_opt.set_item_metadata(3, "fleet_dispatch")
	_ws_promote_direction_opt.select(0)
	exp_promote_meta_row.add_child(_ws_promote_direction_opt)

	_ws_promote_notes_input = LineEdit.new()
	_ws_promote_notes_input.name = "WorkshopPromoteNotesInput"
	_ws_promote_notes_input.placeholder_text = "Optional promotion notes (no host paths)..."
	_ws_promote_notes_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ws_promote_notes_input.custom_minimum_size = Vector2(180.0, 26.0)
	exp_promote_meta_row.add_child(_ws_promote_notes_input)

	_ws_exp_log_label = RichTextLabel.new()
	_ws_exp_log_label.name = "WorkshopExpLogLabel"
	_ws_exp_log_label.bbcode_enabled = false
	_ws_exp_log_label.fit_content = false
	_ws_exp_log_label.scroll_active = true
	_ws_exp_log_label.custom_minimum_size = Vector2(0.0, 92.0)
	_ws_exp_log_label.add_theme_font_size_override("normal_font_size", 11)
	_ws_exp_log_label.add_theme_color_override("default_color", COL_TEXT)
	_ws_exp_log_label.text = "No experiment runs yet. Run any benchmark above to record quantitative metrics."
	exp_vb.add_child(_ws_exp_log_label)

	# 2. Multi-Humanoid Fleet Fabrication card (Anthro-03..06)
	var fab_card := PanelContainer.new()
	fab_card.name = "WorkshopFleetFabCard"
	fab_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	slots_box.add_child(fab_card)

	var fab_vb := VBoxContainer.new()
	fab_vb.add_theme_constant_override("separation", 6)
	fab_card.add_child(fab_vb)

	var fab_hdr := Label.new()
	fab_hdr.text = "FLEET FABRICATION (UP TO %d HUMANOID UNITS - DEFAULT UNCOVERED ENDOSKELETON)" % RobotFleetSim.MAX_ROBOT_FLEET
	fab_hdr.add_theme_font_size_override("font_size", 11)
	fab_hdr.add_theme_color_override("font_color", COL_CYAN)
	fab_vb.add_child(fab_hdr)

	var fab_row := HBoxContainer.new()
	fab_row.add_theme_constant_override("separation", 6)
	fab_vb.add_child(fab_row)

	_ws_archetype_opt = OptionButton.new()
	_ws_archetype_opt.name = "WorkshopArchetypeOption"
	_ws_archetype_opt.custom_minimum_size = Vector2(142.0, 0.0)
	for arch_id in RobotFleetSim.VALID_ARCHETYPES:
		_ws_archetype_opt.add_item(str(WS_ARCHETYPE_LABELS.get(arch_id, arch_id)))
	_ws_archetype_opt.select(0)
	fab_row.add_child(_ws_archetype_opt)

	_ws_role_focus_opt = OptionButton.new()
	_ws_role_focus_opt.name = "WorkshopRoleFocusOption"
	_ws_role_focus_opt.custom_minimum_size = Vector2(170.0, 0.0)
	for role_id in RobotFleetSim.VALID_ROLE_FOCUSES:
		_ws_role_focus_opt.add_item(str(WS_ROLE_FOCUS_LABELS.get(role_id, role_id)))
	_ws_role_focus_opt.select(0)
	fab_row.add_child(_ws_role_focus_opt)

	_ws_custom_name_input = LineEdit.new()
	_ws_custom_name_input.name = "WorkshopCustomNameInput"
	_ws_custom_name_input.placeholder_text = "Optional name (e.g. Anthro-03)"
	_ws_custom_name_input.max_length = 24
	_ws_custom_name_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fab_row.add_child(_ws_custom_name_input)

	_ws_fabricate_humanoid_btn = Button.new()
	_ws_fabricate_humanoid_btn.name = "WorkshopFabricateHumanoidButton"
	_ws_fabricate_humanoid_btn.text = "Fabricate New Anthro-01 Unit ($%.0f, %.0f kWh)" % [
		RobotFleetSim.HUMANOID_FABRICATION_COST_USD,
		RobotFleetSim.HUMANOID_FABRICATION_ENERGY_KWH,
	]
	_style_chip_button(_ws_fabricate_humanoid_btn, COL_EMERALD, true)
	_ws_fabricate_humanoid_btn.pressed.connect(func() -> void:
		var a_idx := clampi(_ws_archetype_opt.selected, 0, RobotFleetSim.VALID_ARCHETYPES.size() - 1)
		var r_idx := clampi(_ws_role_focus_opt.selected, 0, RobotFleetSim.VALID_ROLE_FOCUSES.size() - 1)
		var custom_nm := _ws_custom_name_input.text if _ws_custom_name_input != null else ""
		fabricate_workshop_humanoid(
			custom_nm,
			RobotFleetSim.VALID_ARCHETYPES[a_idx],
			RobotFleetSim.VALID_ROLE_FOCUSES[r_idx]
		)
	)
	fab_vb.add_child(_ws_fabricate_humanoid_btn)

	for slot in RobotFleetSim.PART_SLOTS:
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
		slots_box.add_child(card)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		card.add_child(row)

		var cur_lbl := Label.new()
		cur_lbl.text = slot.capitalize()
		cur_lbl.custom_minimum_size = Vector2(210.0, 0.0)
		cur_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(cur_lbl)
		_ws_slot_current_labels[slot] = cur_lbl

		var opt := OptionButton.new()
		opt.name = "SlotOption_%s" % slot
		opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		opt.fit_to_longest_item = false
		opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		opt.clip_text = true
		row.add_child(opt)
		_ws_slot_options[slot] = opt

		var swap_btn := Button.new()
		swap_btn.name = "SwapBtn_%s" % slot
		swap_btn.text = "Swap Part"
		_style_chip_button(swap_btn, COL_AMBER, false)
		swap_btn.pressed.connect(_on_workshop_swap_pressed.bind(slot))
		row.add_child(swap_btn)

	_ws_status_label = Label.new()
	_ws_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ws_status_label.add_theme_font_size_override("font_size", 12)
	outer.add_child(_ws_status_label)


func _build_satellite_desk_modal() -> void:
	var outer := _create_modal_shell("SatelliteDeskPanel", "satellite_desk", "SATELLITE COMMS, FREELANCE DESK & CLOSED-LOOP R&D", COL_CYAN, 840.0, 530.0)

	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 10)
	outer.add_child(status_row)

	_sat_status_badge = Label.new()
	_sat_status_badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_row.add_child(_sat_status_badge)

	_sat_pay_bill_btn = Button.new()
	_sat_pay_bill_btn.text = "Pay Sat Bill ($150)"
	_sat_pay_bill_btn.visible = false
	_style_chip_button(_sat_pay_bill_btn, COL_EMERALD, true)
	_sat_pay_bill_btn.pressed.connect(func() -> void:
		if sim != null:
			var res := sim.economy.pay_sat_internet_bill(sim.hazards)
			if bool(res.get("ok", false)):
				show_toast("Satellite uplink bill paid ($%.0f)." % float(res.get("paid_usd", 0.0)), false)
				state_mutated.emit()
			else:
				show_toast("Unable to pay bill: %s." % str(res.get("reason", "insufficient_cash")), true)
			refresh_hud()
	)
	status_row.add_child(_sat_pay_bill_btn)

	_sat_metrics_label = Label.new()
	_sat_metrics_label.add_theme_font_size_override("font_size", 12)
	_sat_metrics_label.add_theme_color_override("font_color", COL_MUTED)
	outer.add_child(_sat_metrics_label)

	_sat_tabs = TabContainer.new()
	_sat_tabs.name = "SatelliteTabs"
	_sat_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(_sat_tabs)

	# Tab 1: Freelance Contracts
	var fc_scroll := ScrollContainer.new()
	fc_scroll.name = "Freelance Contracts"
	fc_scroll.follow_focus = true
	_sat_tabs.add_child(fc_scroll)
	var fc_box := VBoxContainer.new()
	fc_box.name = "FreelanceList"
	fc_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fc_box.add_theme_constant_override("separation", 6)
	fc_scroll.add_child(fc_box)

	# Tab 2: Hard-to-Synthesize Supply Orders
	var sup_scroll := ScrollContainer.new()
	sup_scroll.name = "Supply Orders"
	sup_scroll.follow_focus = true
	_sat_tabs.add_child(sup_scroll)
	var sup_box := VBoxContainer.new()
	sup_box.name = "SupplyList"
	sup_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sup_box.add_theme_constant_override("separation", 6)
	sup_scroll.add_child(sup_box)

	_sat_storm_banner = Label.new()
	_sat_storm_banner.name = "SatStormBanner"
	_sat_storm_banner.visible = false
	_sat_storm_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sat_storm_banner.add_theme_color_override("font_color", COL_AMBER)
	sup_box.add_child(_sat_storm_banner)

	var pending_hdr := Label.new()
	pending_hdr.text = "Pending Deliveries:"
	pending_hdr.add_theme_color_override("font_color", COL_CYAN)
	sup_box.add_child(pending_hdr)

	_sat_pending_box = VBoxContainer.new()
	_sat_pending_box.add_theme_constant_override("separation", 2)
	sup_box.add_child(_sat_pending_box)

	# Tab 3: Closed-Loop Research Milestones
	var ms_scroll := ScrollContainer.new()
	_sat_ms_scroll = ms_scroll
	ms_scroll.name = "Closed-Loop Research"
	ms_scroll.follow_focus = true
	_sat_tabs.add_child(ms_scroll)
	_sat_tabs.set_tab_title(2, "Closed-Loop & Pins")
	_sat_tabs.set_tab_tooltip(2, "Closed-Loop Research & Pinned Satellite Desk, Orbital, and Drone Studies")
	# ClosedLoopTabRoot keeps SatDeskPinnedCard outside MilestoneList so
	# _populate_satellite_lists() can clear/rebuild MilestoneList without deleting it.
	# Placing SatDeskPinnedCard below MilestoneList matches BioLabsPanel and
	# ActivitiesPanel so interactive Unlock Milestone buttons stay above the fold;
	# it also consolidates read-only drone_lab companion pins (aerial-workload-study
	# and follow-me-drone-agent) alongside uniStemCourseSimulators here.
	var cl_root := VBoxContainer.new()
	cl_root.name = "ClosedLoopTabRoot"
	cl_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cl_root.add_theme_constant_override("separation", 8)
	ms_scroll.add_child(cl_root)

	var jump_row := HBoxContainer.new()
	jump_row.add_theme_constant_override("separation", 8)
	cl_root.add_child(jump_row)

	var jump_hint := Label.new()
	jump_hint.text = "Closed-loop milestones (pinned orbital, drone & uniStem studies below):"
	jump_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	jump_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	jump_hint.add_theme_font_size_override("font_size", 11)
	jump_hint.add_theme_color_override("font_color", COL_MUTED)
	jump_row.add_child(jump_hint)

	var jump_pins_btn := Button.new()
	jump_pins_btn.name = "SatDeskJumpPinsBtn"
	jump_pins_btn.text = "Jump to Pinned Studies"
	_style_chip_button(jump_pins_btn, COL_CYAN, false)
	jump_pins_btn.pressed.connect(func() -> void: _scroll_to_sat_desk_pinned_card(0))
	jump_row.add_child(jump_pins_btn)

	var ms_box := VBoxContainer.new()
	ms_box.name = "MilestoneList"
	ms_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ms_box.add_theme_constant_override("separation", 6)
	cl_root.add_child(ms_box)

	var sat_pin_card := _create_pinned_evidence_card(
		"SatDeskPinnedCard",
		"SatDeskPinnedLabel",
		_format_sat_desk_pinned_bbcode(),
		"Pinned Satellite Desk, Orbital, and Drone Companion Studies"
	)
	_sat_pinned_card = sat_pin_card
	cl_root.add_child(sat_pin_card)

	_sat_status_label = Label.new()
	_sat_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sat_status_label.add_theme_font_size_override("font_size", 12)
	outer.add_child(_sat_status_label)


func _build_gig_modal() -> void:
	var outer := _create_modal_shell("GigModal", "gig", "CONCEALED SURFACE GIG OUTINGS", COL_AMBER, 700.0, 440.0)

	_gig_stealth_label = Label.new()
	_gig_stealth_label.text = "Surface Stealth Exposure: 0%"
	outer.add_child(_gig_stealth_label)

	_gig_stealth_bar = ProgressBar.new()
	_gig_stealth_bar.max_value = 100.0
	_gig_stealth_bar.custom_minimum_size = Vector2(0.0, 18.0)
	outer.add_child(_gig_stealth_bar)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	outer.add_child(scroll)

	var gig_list := VBoxContainer.new()
	gig_list.name = "GigList"
	gig_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gig_list.add_theme_constant_override("separation", 8)
	scroll.add_child(gig_list)

	_gig_status_label = Label.new()
	_gig_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_gig_status_label.add_theme_font_size_override("font_size", 12)
	outer.add_child(_gig_status_label)


func _build_settings_save_modal() -> void:
	var outer := _create_modal_shell("SettingsSavePanel", "settings", "QUALITY, VOICE, ATOMIC JSON SAVE / LOAD & CONTROLS", COL_CYAN, 800.0, 550.0)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	outer.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 6)
	scroll.add_child(body)

	# Mirrored Voice / Keyboard Toggle Strip
	_build_voice_control_strip(body, true)

	# Settings-only Local AI Provider Strip (strict loopback-only enforcement)
	var prov_card := PanelContainer.new()
	prov_card.name = "LocalProviderCard"
	prov_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 8, 5))
	body.add_child(prov_card)

	var prov_vbox := VBoxContainer.new()
	prov_vbox.add_theme_constant_override("separation", 4)
	prov_card.add_child(prov_vbox)

	var prov_row := HBoxContainer.new()
	prov_row.add_theme_constant_override("separation", 6)
	prov_vbox.add_child(prov_row)

	var prov_lbl := Label.new()
	prov_lbl.text = "Local AI Provider:"
	prov_row.add_child(prov_lbl)

	_provider_mode_opt = OptionButton.new()
	_provider_mode_opt.name = "ProviderModeOption"
	_provider_mode_opt.add_item("Offline Deterministic")
	_provider_mode_opt.add_item("Local Loopback LLM")
	_provider_mode_opt.add_item("Browser WebGPU AI")
	_provider_mode_opt.select(0)
	prov_row.add_child(_provider_mode_opt)

	_provider_url_input = LineEdit.new()
	_provider_url_input.name = "LocalEndpointInput"
	_provider_url_input.text = VoiceBridge.DEFAULT_LOCAL_ENDPOINT_URL
	_provider_url_input.placeholder_text = "http://127.0.0.1:11434 (loopback only)"
	_provider_url_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prov_row.add_child(_provider_url_input)

	var prov_apply := Button.new()
	prov_apply.name = "ApplyProviderButton"
	prov_apply.text = "Apply Provider"
	_style_chip_button(prov_apply, COL_CYAN, false)
	prov_apply.pressed.connect(_on_apply_provider_pressed)
	prov_row.add_child(prov_apply)

	var model_row := HBoxContainer.new()
	model_row.name = "LlmModelRow"
	model_row.add_theme_constant_override("separation", 6)
	prov_vbox.add_child(model_row)

	var model_lbl := Label.new()
	model_lbl.text = "LLM Model:"
	model_row.add_child(model_lbl)

	_provider_model_input = LineEdit.new()
	_provider_model_input.name = "LlmModelInput"
	_provider_model_input.text = VoiceBridge.DEFAULT_LLM_MODEL
	_provider_model_input.placeholder_text = "local-instruct (Ollama / WebGPU model id)"
	_provider_model_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	model_row.add_child(_provider_model_input)

	var model_apply := Button.new()
	model_apply.name = "ApplyLlmModelButton"
	model_apply.text = "Apply Model"
	_style_chip_button(model_apply, COL_CYAN, false)
	model_apply.pressed.connect(_on_apply_llm_model_pressed)
	model_row.add_child(model_apply)

	_provider_status_label = Label.new()
	_provider_status_label.name = "ProviderStatusLabel"
	_provider_status_label.text = "Provider: Offline Deterministic (zero remote calls; loopback-only enforced)."
	_provider_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_provider_status_label.add_theme_font_size_override("font_size", 11)
	_provider_status_label.add_theme_color_override("font_color", COL_MUTED)
	prov_vbox.add_child(_provider_status_label)

	# Quality tiers
	var qrow := HBoxContainer.new()
	qrow.add_theme_constant_override("separation", 8)
	body.add_child(qrow)

	var qlbl := Label.new()
	qlbl.text = "Graphics Quality Tier:"
	qrow.add_child(qlbl)

	for tier in QualityManager.VALID_TIERS:
		var t_str := str(tier)
		var qb := Button.new()
		qb.name = "QualityBtn_%s" % t_str
		qb.text = t_str.capitalize()
		qb.pressed.connect(func() -> void:
			if main_ref != null and main_ref.has_method("set_quality_tier"):
				main_ref.call("set_quality_tier", t_str)
			elif quality_manager != null:
				quality_manager.apply_tier(t_str, null)
			show_toast("Quality tier set to %s." % t_str.to_upper(), false)
			state_mutated.emit()
			refresh_hud()
		)
		qrow.add_child(qb)
		_settings_quality_buttons[t_str] = qb

	# Visual Assets Tier Toggle (Tier-1 PBR GLB vs Tier-0 Blockout)
	var vrow := HBoxContainer.new()
	vrow.name = "VisualAssetsRow"
	vrow.add_theme_constant_override("separation", 8)
	body.add_child(vrow)

	var vlbl := Label.new()
	vlbl.text = "Visual Assets:"
	vrow.add_child(vlbl)

	_visual_tier1_btn = Button.new()
	_visual_tier1_btn.name = "VisualTier1Button"
	_visual_tier1_btn.text = "Tier-1 PBR GLB"
	_style_chip_button(_visual_tier1_btn, COL_EMERALD, true)
	_visual_tier1_btn.pressed.connect(_on_visual_tier_selected.bind("tier1"))
	vrow.add_child(_visual_tier1_btn)

	_visual_tier0_btn = Button.new()
	_visual_tier0_btn.name = "VisualTier0Button"
	_visual_tier0_btn.text = "Tier-0 Blockout"
	_style_chip_button(_visual_tier0_btn, COL_BORDER, false)
	_visual_tier0_btn.pressed.connect(_on_visual_tier_selected.bind("tier0"))
	vrow.add_child(_visual_tier0_btn)

	_visual_tier_status_label = Label.new()
	_visual_tier_status_label.name = "VisualTierStatusLabel"
	_visual_tier_status_label.text = "Active: Tier-1 PBR GLB (0 instances)"
	_visual_tier_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_visual_tier_status_label.add_theme_font_size_override("font_size", 12)
	_visual_tier_status_label.add_theme_color_override("font_color", COL_EMERALD)
	vrow.add_child(_visual_tier_status_label)

	# Optional loopback MuJoCo 4.1.0 desktop sidecar URL (focus-safe at 8 Hz)
	var sc_card := PanelContainer.new()
	sc_card.name = "SoftContactSidecarCard"
	sc_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 8, 5))
	body.add_child(sc_card)

	var sc_vbox := VBoxContainer.new()
	sc_vbox.add_theme_constant_override("separation", 4)
	sc_card.add_child(sc_vbox)

	var sc_row := HBoxContainer.new()
	sc_row.add_theme_constant_override("separation", 6)
	sc_vbox.add_child(sc_row)

	var sc_lbl := Label.new()
	sc_lbl.text = "MuJoCo Sidecar:"
	sc_row.add_child(sc_lbl)

	_sc_sidecar_url_input = LineEdit.new()
	_sc_sidecar_url_input.name = "SoftContactSidecarUrlInput"
	_sc_sidecar_url_input.text = SoftContactSolverAdapter.DEFAULT_SIDECAR_URL
	_sc_sidecar_url_input.placeholder_text = "http://127.0.0.1:8765 (loopback only)"
	_sc_sidecar_url_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc_row.add_child(_sc_sidecar_url_input)

	var sc_apply := Button.new()
	sc_apply.name = "ApplySidecarUrlButton"
	sc_apply.text = "Apply Sidecar"
	_style_chip_button(sc_apply, COL_CYAN, false)
	sc_apply.pressed.connect(_on_apply_sidecar_url_pressed)
	sc_row.add_child(sc_apply)

	_sc_sidecar_status_label = Label.new()
	_sc_sidecar_status_label.name = "SoftContactSidecarStatusLabel"
	_sc_sidecar_status_label.text = "MuJoCo Sidecar: %s (optional desktop loopback; Web uses WASM worker)." % SoftContactSolverAdapter.DEFAULT_SIDECAR_URL
	_sc_sidecar_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sc_sidecar_status_label.add_theme_font_size_override("font_size", 11)
	_sc_sidecar_status_label.add_theme_color_override("font_color", COL_MUTED)
	sc_vbox.add_child(_sc_sidecar_status_label)

	# Client-Side 3-Slot Local Save Manager (browser localStorage / native user://save_slots/)
	var slots_card := PanelContainer.new()
	slots_card.name = "LocalSaveSlotsCard"
	slots_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 8, 6))
	body.add_child(slots_card)

	var slots_vb := VBoxContainer.new()
	slots_vb.add_theme_constant_override("separation", 5)
	slots_card.add_child(slots_vb)

	var slots_hdr := Label.new()
	slots_hdr.text = "LOCAL SAVE SLOTS (BROWSER LOCALSTORAGE / DESKTOP USER DATA)"
	slots_hdr.add_theme_font_size_override("font_size", 11)
	slots_hdr.add_theme_color_override("font_color", COL_CYAN)
	slots_vb.add_child(slots_hdr)

	var slot_defs: Array = [
		["slot_1", "Slot 1"],
		["slot_2", "Slot 2"],
		["slot_3", "Slot 3"],
		["autosave", "Autosave"],
	]
	for sdef in slot_defs:
		var sid := str(sdef[0])
		var stitle := str(sdef[1])
		var row := HBoxContainer.new()
		row.name = "LocalSlotRow_%s" % sid
		row.add_theme_constant_override("separation", 6)
		slots_vb.add_child(row)

		var meta_lbl := Label.new()
		meta_lbl.name = "LocalSlotMetaLabel_%s" % sid
		meta_lbl.text = "%s: Empty" % stitle
		meta_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		meta_lbl.add_theme_font_size_override("font_size", 11)
		meta_lbl.add_theme_color_override("font_color", COL_MUTED)
		row.add_child(meta_lbl)
		_local_slot_meta_labels[sid] = meta_lbl

		var save_b := Button.new()
		save_b.name = "LocalSlotSaveBtn_%s" % sid
		save_b.text = "Save"
		_style_chip_button(save_b, COL_EMERALD, false)
		save_b.pressed.connect(_on_local_slot_save_pressed.bind(sid))
		row.add_child(save_b)

		var load_b := Button.new()
		load_b.name = "LocalSlotLoadBtn_%s" % sid
		load_b.text = "Load"
		load_b.disabled = true
		_style_chip_button(load_b, COL_CYAN, false)
		load_b.pressed.connect(_on_local_slot_load_pressed.bind(sid))
		row.add_child(load_b)
		_local_slot_load_buttons[sid] = load_b

		var del_b := Button.new()
		del_b.name = "LocalSlotDeleteBtn_%s" % sid
		del_b.text = "Del"
		del_b.disabled = true
		_style_chip_button(del_b, COL_AMBER, false)
		del_b.pressed.connect(_on_local_slot_delete_pressed.bind(sid))
		row.add_child(del_b)
		_local_slot_delete_buttons[sid] = del_b

		var dl_b := Button.new()
		dl_b.name = "LocalSlotDownloadBtn_%s" % sid
		dl_b.text = ".json"
		dl_b.disabled = true
		_style_chip_button(dl_b, COL_BORDER, false)
		dl_b.pressed.connect(_on_local_slot_download_pressed.bind(sid))
		row.add_child(dl_b)
		_local_slot_download_buttons[sid] = dl_b

	_local_slot_status_label = Label.new()
	_local_slot_status_label.name = "LocalSaveSlotsStatusLabel"
	_local_slot_status_label.text = "Saves stay on your device (up to 4 MiB per slot) and validate save/7 atomically on load."
	_local_slot_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_local_slot_status_label.add_theme_font_size_override("font_size", 11)
	_local_slot_status_label.add_theme_color_override("font_color", COL_MUTED)
	slots_vb.add_child(_local_slot_status_label)

	# Save / Load action row
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 8)
	body.add_child(srow)

	var btn_save_slot := Button.new()
	btn_save_slot.text = "Save to Slot"
	btn_save_slot.pressed.connect(func() -> void:
		save_to_slot()
	)
	srow.add_child(btn_save_slot)

	var btn_load_slot := Button.new()
	btn_load_slot.text = "Load from Slot"
	btn_load_slot.pressed.connect(func() -> void:
		load_from_slot()
	)
	srow.add_child(btn_load_slot)

	var btn_export := Button.new()
	btn_export.text = "Export JSON"
	btn_export.pressed.connect(func() -> void:
		export_save_json()
	)
	srow.add_child(btn_export)

	var btn_import := Button.new()
	btn_import.name = "ImportJsonButton"
	btn_import.text = "Import JSON"
	_style_chip_button(btn_import, COL_EMERALD, true)
	btn_import.pressed.connect(func() -> void:
		if _save_json_text != null:
			import_save_json(_save_json_text.text)
	)
	srow.add_child(btn_import)

	_save_status_label = Label.new()
	_save_status_label.name = "SaveStatusLabel"
	_save_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_save_status_label.text = "Saves validate schema & bounds atomically before mutating live state."
	_save_status_label.add_theme_font_size_override("font_size", 12)
	_save_status_label.add_theme_color_override("font_color", COL_MUTED)
	body.add_child(_save_status_label)

	_save_json_text = TextEdit.new()
	_save_json_text.name = "SaveJsonText"
	_save_json_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_save_json_text.custom_minimum_size = Vector2(0.0, 140.0)
	_save_json_text.placeholder_text = "Click 'Export JSON' or paste a %s JSON payload here..." % SettlementSim.SAVE_SCHEMA
	body.add_child(_save_json_text)

	# Controls & Disclaimers card
	var info_card := PanelContainer.new()
	info_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	body.add_child(info_card)

	var info_lbl := Label.new()
	info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_lbl.add_theme_font_size_override("font_size", 11)
	info_lbl.add_theme_color_override("font_color", COL_MUTED)
	info_lbl.text = (
		"Controls: WASD Move | Shift Sprint | Space Jump/Mantle | RMB Mouse Look | V 3rd/1st Cam | E Interact | T Robot Chat | B Build Mode (Q/R Rotate, [/] Scale, G Snap) | P Pause | Esc Settings/Close.\n"
		+ "Disclaimer: Personal hobby & learning simulation built with AI-assisted development. Verified anchors come read-only from settlement-007 references; open-reference engineering estimates & illustrative biology models carry no real-world clinical, flight, electrical, or structural certification claims. Zero artificial safety lockouts: unsafe actions yield honest physical consequences."
	)
	info_card.add_child(info_lbl)


func _build_bio_labs_modal() -> void:
	var outer := _create_modal_shell("BioLabsPanel", "bio_labs", "BIO & PROTOTYPE LABS CONSOLE (NO SAFETY LOCKOUTS)", COL_CYAN, 820.0, 572.0)

	var wb_bar := HBoxContainer.new()
	wb_bar.name = "LabsWorkbenchBar"
	wb_bar.add_theme_constant_override("separation", 8)
	outer.add_child(wb_bar)

	var wb_lbl := Label.new()
	wb_lbl.text = "Repo Workbench:"
	wb_lbl.add_theme_font_size_override("font_size", 12)
	wb_lbl.add_theme_color_override("font_color", COL_MUTED)
	wb_bar.add_child(wb_lbl)

	_bio_wb_repo_opt = OptionButton.new()
	_bio_wb_repo_opt.name = "LabsWorkbenchRepoSelector"
	_bio_wb_repo_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wb_bar.add_child(_bio_wb_repo_opt)

	var wb_open_btn := Button.new()
	wb_open_btn.name = "LabsOpenWorkbenchButton"
	wb_open_btn.text = "Workbench [F]"
	_style_chip_button(wb_open_btn, COL_EMERALD, true)
	wb_open_btn.pressed.connect(func() -> void:
		var chosen := _selected_workbench_repo_id
		if _bio_wb_repo_opt != null and _bio_wb_repo_opt.selected >= 0 and _bio_wb_repo_opt.selected < _bio_wb_repo_ids.size():
			chosen = _bio_wb_repo_ids[_bio_wb_repo_opt.selected]
		if main_ref != null and main_ref.has_method("open_lab_workbench"):
			main_ref.call("open_lab_workbench", chosen)
		else:
			open_lab_workbench(chosen)
	)
	wb_bar.add_child(wb_open_btn)

	_bio_tabs = TabContainer.new()
	_bio_tabs.name = "BioLabsTabs"
	_bio_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(_bio_tabs)

	# --- Tab 0: Bioprinting ---
	var bp_scroll := ScrollContainer.new()
	bp_scroll.name = "Bioprinting"
	bp_scroll.follow_focus = true
	_bio_tabs.add_child(bp_scroll)
	_bio_tabs.set_tab_tooltip(0, "Bioprinting Workbench & Pinned Study (In-Silico & Synthetic GPU Studies, Non-Clinical)")
	var bp_box := VBoxContainer.new()
	bp_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bp_box.add_theme_constant_override("separation", 7)
	bp_scroll.add_child(bp_box)

	var bp_disc := Label.new()
	bp_disc.text = "In-silico extrusion bioprinting workbench (non-clinical hobby simulation; zero safety lockouts)."
	bp_disc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bp_disc.add_theme_font_size_override("font_size", 12)
	bp_disc.add_theme_color_override("font_color", COL_MUTED)
	bp_box.add_child(bp_disc)

	var bp_grid := GridContainer.new()
	bp_grid.columns = 3
	bp_grid.add_theme_constant_override("h_separation", 10)
	bp_grid.add_theme_constant_override("v_separation", 6)
	bp_box.add_child(bp_grid)

	var bp_p := _add_slider_spin_row(bp_grid, "Nozzle Pressure (kPa) [10..500]", 10.0, 500.0, 5.0, 65.0)
	_bp_press_slider = bp_p["slider"]
	_bp_press_spin = bp_p["spin"]
	_bp_press_spin.name = "BioprintPressureSpin"

	var bp_t := _add_slider_spin_row(bp_grid, "Printhead Temp (C) [15..120]", 15.0, 120.0, 0.5, 37.0)
	_bp_temp_slider = bp_t["slider"]
	_bp_temp_spin = bp_t["spin"]
	_bp_temp_spin.name = "BioprintTempSpin"

	var bp_u := _add_slider_spin_row(bp_grid, "UV Crosslink (mW/cm2) [0..300]", 0.0, 300.0, 2.0, 18.0)
	_bp_uv_slider = bp_u["slider"]
	_bp_uv_spin = bp_u["spin"]
	_bp_uv_spin.name = "BioprintUvSpin"

	var bp_act := HFlowContainer.new()
	bp_act.add_theme_constant_override("h_separation", 8)
	bp_act.add_theme_constant_override("v_separation", 4)
	bp_box.add_child(bp_act)

	_bp_hood_chk = CheckBox.new()
	_bp_hood_chk.name = "BioprintHoodCheck"
	_bp_hood_chk.text = "Sterile Hood ON"
	_bp_hood_chk.button_pressed = true
	bp_act.add_child(_bp_hood_chk)

	var bp_apply := Button.new()
	bp_apply.name = "BioprintApplyButton"
	bp_apply.text = "Apply Bioprint"
	_style_chip_button(bp_apply, COL_EMERALD, true)
	bp_apply.pressed.connect(_on_bioprint_apply_pressed)
	bp_act.add_child(bp_apply)

	var bp_start := Button.new()
	bp_start.name = "BioprintStartBatchButton"
	bp_start.text = "Start Vascular Scaffold Batch"
	_style_chip_button(bp_start, COL_CYAN, false)
	bp_start.pressed.connect(func() -> void:
		start_bioprint_batch("vascular_scaffold_01")
	)
	bp_act.add_child(bp_start)

	var bp_start_skin := Button.new()
	bp_start_skin.name = "BioprintStartAnthroSkinButton"
	bp_start_skin.text = "Anthro-01 Vascular Skin + Hair"
	_style_chip_button(bp_start_skin, COL_EMERALD, false)
	bp_start_skin.pressed.connect(func() -> void:
		start_bioprint_batch(BioLabsSim.BIOPRINT_CONSTRUCT_ANTHRO_SKIN)
	)
	bp_act.add_child(bp_start_skin)

	var bp_ster := Button.new()
	bp_ster.name = "BioprintSterilizeButton"
	bp_ster.text = "Sterilize Hood"
	bp_ster.pressed.connect(sterilize_bioprinter)
	bp_act.add_child(bp_ster)

	var bp_rc := PanelContainer.new()
	bp_rc.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	bp_box.add_child(bp_rc)
	_bp_readout_label = RichTextLabel.new()
	_bp_readout_label.bbcode_enabled = true
	_bp_readout_label.fit_content = true
	_bp_readout_label.scroll_active = false
	bp_rc.add_child(_bp_readout_label)

	var bp_wc := PanelContainer.new()
	bp_wc.add_theme_stylebox_override("panel", _make_panel_style(Color(0.11, 0.08, 0.08, 0.92), COL_AMBER, 6, 1, 10, 6))
	bp_box.add_child(bp_wc)
	_bp_warnings_label = RichTextLabel.new()
	_bp_warnings_label.bbcode_enabled = true
	_bp_warnings_label.fit_content = true
	_bp_warnings_label.scroll_active = false
	bp_wc.add_child(_bp_warnings_label)

	_build_lab_experiment_card(
		bp_box,
		"bioprinting",
		"BioLabRunExperimentBtn",
		"BioLabExperimentStatusLabel",
		"BioLabSaveArtifactBtn"
	)

	var bp_promo_row := HBoxContainer.new()
	bp_promo_row.add_theme_constant_override("separation", 8)
	bp_box.add_child(bp_promo_row)

	_bp_promote_btn = Button.new()
	_bp_promote_btn.name = "BioprintPromoteContribBtn"
	_bp_promote_btn.text = "Promote Bioprint Direction"
	_bp_promote_btn.disabled = true
	_bp_promote_btn.tooltip_text = HubClient.OFFLINE_PROMOTE_HINT
	_style_chip_button(_bp_promote_btn, COL_EMERALD, false)
	_bp_promote_btn.pressed.connect(func() -> void:
		request_promote_run_direction("bioprinting")
	)
	bp_promo_row.add_child(_bp_promote_btn)

	_bp_export_contrib_btn = Button.new()
	_bp_export_contrib_btn.name = "BioprintExportContribBtn"
	_bp_export_contrib_btn.text = "Export Contribution Bundle"
	_bp_export_contrib_btn.tooltip_text = "Export curated settlement-sim/contribution/1 JSON for bioprinting-workbench (offline-ready)"
	_style_chip_button(_bp_export_contrib_btn, COL_CYAN, false)
	_bp_export_contrib_btn.pressed.connect(func() -> void:
		request_export_promotion_bundle("bioprinting")
	)
	bp_promo_row.add_child(_bp_export_contrib_btn)

	_bp_promote_status_label = Label.new()
	_bp_promote_status_label.name = "BioprintPromoteStatusLabel"
	_bp_promote_status_label.text = "Curated bioprinting promotions write to bioprinting-workbench/experiments/settlement_runs/ (simulation-only)."
	_bp_promote_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bp_promote_status_label.add_theme_font_size_override("font_size", 11)
	_bp_promote_status_label.add_theme_color_override("font_color", COL_MUTED)
	bp_box.add_child(_bp_promote_status_label)

	bp_box.add_child(
		_create_pinned_evidence_card(
			"BioprintPinnedEvidenceCard",
			"BioprintPinnedEvidenceLabel",
			_format_bioprint_pinned_bbcode(),
			"Pinned Companion Study: Bioprinting Workbench"
		)
	)

	# --- Tab 1: Regen / Virtual Cell ---
	var rg_scroll := ScrollContainer.new()
	rg_scroll.name = "RegenTab"
	rg_scroll.follow_focus = true
	_bio_tabs.add_child(rg_scroll)
	_bio_tabs.set_tab_title(1, "Regen / Virtual Cell")
	_bio_tabs.set_tab_tooltip(1, "Regen / Virtual Cell & Anagen Pinned Companion Studies")
	var rg_box := VBoxContainer.new()
	rg_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rg_box.add_theme_constant_override("separation", 7)
	rg_scroll.add_child(rg_box)

	var rg_disc := Label.new()
	rg_disc.text = "Offline dry-run virtual-cell adapter metadata only; weights and remote endpoints are not executed. Zero clinical claims."
	rg_disc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rg_disc.add_theme_font_size_override("font_size", 12)
	rg_disc.add_theme_color_override("font_color", COL_MUTED)
	rg_box.add_child(rg_disc)

	var rg_ad_row := HBoxContainer.new()
	rg_ad_row.add_theme_constant_override("separation", 8)
	rg_box.add_child(rg_ad_row)

	var rg_ad_lbl := Label.new()
	rg_ad_lbl.text = "Virtual-Cell Adapter:"
	rg_ad_row.add_child(rg_ad_lbl)

	_regen_adapter_opt = OptionButton.new()
	_regen_adapter_opt.name = "RegenAdapterOption"
	_regen_adapter_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rg_ad_row.add_child(_regen_adapter_opt)

	var rg_grid := GridContainer.new()
	rg_grid.columns = 3
	rg_grid.add_theme_constant_override("h_separation", 10)
	rg_grid.add_theme_constant_override("v_separation", 6)
	rg_box.add_child(rg_grid)

	var rg_t := _add_slider_spin_row(rg_grid, "Incubator Temp (C) [20..60]", 20.0, 60.0, 0.5, 37.0)
	_regen_temp_slider = rg_t["slider"]
	_regen_temp_spin = rg_t["spin"]
	_regen_temp_spin.name = "RegenTempSpin"

	var rg_c := _add_slider_spin_row(rg_grid, "Incubator CO2 (%) [0..25]", 0.0, 25.0, 0.5, 5.0)
	_regen_co2_slider = rg_c["slider"]
	_regen_co2_spin = rg_c["spin"]
	_regen_co2_spin.name = "RegenCo2Spin"

	var rg_act := HBoxContainer.new()
	rg_act.add_theme_constant_override("separation", 8)
	rg_box.add_child(rg_act)

	var rg_apply := Button.new()
	rg_apply.name = "RegenApplyButton"
	rg_apply.text = "Apply Regen"
	_style_chip_button(rg_apply, COL_EMERALD, true)
	rg_apply.pressed.connect(_on_regen_apply_pressed)
	rg_act.add_child(rg_apply)

	var rg_start := Button.new()
	rg_start.name = "RegenStartAssayButton"
	rg_start.text = "Run Virtual-Cell Assay"
	_style_chip_button(rg_start, COL_CYAN, false)
	rg_start.pressed.connect(func() -> void:
		start_regen_assay()
	)
	rg_act.add_child(rg_start)

	var rg_ref := Button.new()
	rg_ref.name = "RegenRefreshMediaButton"
	rg_ref.text = "Refresh Media"
	rg_ref.pressed.connect(refresh_regen_media)
	rg_act.add_child(rg_ref)

	var rg_rc := PanelContainer.new()
	rg_rc.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	rg_box.add_child(rg_rc)
	_regen_readout_label = RichTextLabel.new()
	_regen_readout_label.bbcode_enabled = true
	_regen_readout_label.fit_content = true
	_regen_readout_label.scroll_active = false
	rg_rc.add_child(_regen_readout_label)

	var rg_wc := PanelContainer.new()
	rg_wc.add_theme_stylebox_override("panel", _make_panel_style(Color(0.11, 0.08, 0.08, 0.92), COL_AMBER, 6, 1, 10, 6))
	rg_box.add_child(rg_wc)
	_regen_warnings_label = RichTextLabel.new()
	_regen_warnings_label.bbcode_enabled = true
	_regen_warnings_label.fit_content = true
	_regen_warnings_label.scroll_active = false
	rg_wc.add_child(_regen_warnings_label)

	_build_lab_experiment_card(
		rg_box,
		"regen",
		"RegenLabRunExperimentBtn",
		"RegenLabExperimentStatusLabel",
		"RegenLabSaveArtifactBtn"
	)

	var rg_promo_row := HBoxContainer.new()
	rg_promo_row.add_theme_constant_override("separation", 8)
	rg_box.add_child(rg_promo_row)

	_regen_promote_btn = Button.new()
	_regen_promote_btn.name = "RegenPromoteContribBtn"
	_regen_promote_btn.text = "Promote Regen Direction"
	_regen_promote_btn.disabled = true
	_regen_promote_btn.tooltip_text = HubClient.OFFLINE_PROMOTE_HINT
	_style_chip_button(_regen_promote_btn, COL_EMERALD, false)
	_regen_promote_btn.pressed.connect(func() -> void:
		request_promote_run_direction("regen")
	)
	rg_promo_row.add_child(_regen_promote_btn)

	_regen_export_contrib_btn = Button.new()
	_regen_export_contrib_btn.name = "RegenExportContribBtn"
	_regen_export_contrib_btn.text = "Export Contribution Bundle"
	_regen_export_contrib_btn.tooltip_text = "Export curated settlement-sim/contribution/1 JSON for regen-workbench (offline-ready)"
	_style_chip_button(_regen_export_contrib_btn, COL_CYAN, false)
	_regen_export_contrib_btn.pressed.connect(func() -> void:
		request_export_promotion_bundle("regen")
	)
	rg_promo_row.add_child(_regen_export_contrib_btn)

	_regen_promote_status_label = Label.new()
	_regen_promote_status_label.name = "RegenPromoteStatusLabel"
	_regen_promote_status_label.text = "Curated regen promotions write to regen-workbench/experiments/settlement_runs/ (scientific_review: not_established_by_this_tool)."
	_regen_promote_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_regen_promote_status_label.add_theme_font_size_override("font_size", 11)
	_regen_promote_status_label.add_theme_color_override("font_color", COL_MUTED)
	rg_box.add_child(_regen_promote_status_label)

	rg_box.add_child(
		_create_pinned_evidence_card(
			"RegenPinnedEvidenceCard",
			"RegenPinnedEvidenceLabel",
			_format_regen_and_anagen_pinned_bbcode(),
			"Pinned Companion Regen Lab Studies: Regen Workbench and Anagen"
		)
	)

	# --- Tab 2: Artificial Womb (Synthetic Failover & Hysteresis Bench) ---
	var wb_scroll := ScrollContainer.new()
	wb_scroll.name = "Artificial Womb"
	wb_scroll.follow_focus = true
	_bio_tabs.add_child(wb_scroll)
	_bio_tabs.set_tab_title(2, "Artificial Womb & Pins")
	_bio_tabs.set_tab_tooltip(2, "Artificial Womb, Reversible Iris, Base Editing & Geroscience Pinned Evidence")
	var wb_box := VBoxContainer.new()
	wb_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wb_box.add_theme_constant_override("separation", 7)
	wb_scroll.add_child(wb_box)

	var wb_disc := Label.new()
	wb_disc.name = "WombDisclaimerLabel"
	wb_disc.text = "Synthetic Failover & Hysteresis Bench - No Clinical Claims (dimensionless power-bus simulation only)."
	wb_disc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	wb_disc.add_theme_font_size_override("font_size", 12)
	wb_disc.add_theme_color_override("font_color", COL_AMBER)
	wb_box.add_child(wb_disc)

	var wb_grid := GridContainer.new()
	wb_grid.columns = 3
	wb_grid.add_theme_constant_override("h_separation", 10)
	wb_grid.add_theme_constant_override("v_separation", 6)
	wb_box.add_child(wb_grid)

	var wb_th := _add_slider_spin_row(wb_grid, "Failover Threshold (pu) [0.1..1.0]", 0.1, 1.0, 0.02, 0.85)
	_womb_thresh_slider = wb_th["slider"]
	_womb_thresh_spin = wb_th["spin"]
	_womb_thresh_spin.name = "WombThresholdSpin"

	var wb_hy := _add_slider_spin_row(wb_grid, "Hysteresis Band [0.0..0.5]", 0.0, 0.5, 0.01, 0.05)
	_womb_hyst_slider = wb_hy["slider"]
	_womb_hyst_spin = wb_hy["spin"]
	_womb_hyst_spin.name = "WombHysteresisSpin"

	var wb_tp := _add_slider_spin_row(wb_grid, "Perfusate Temp (C) [25..50]", 25.0, 50.0, 0.5, 37.0)
	_womb_temp_slider = wb_tp["slider"]
	_womb_temp_spin = wb_tp["spin"]
	_womb_temp_spin.name = "WombTempSpin"

	var wb_act := HBoxContainer.new()
	wb_act.add_theme_constant_override("separation", 8)
	wb_box.add_child(wb_act)

	_womb_red_chk = CheckBox.new()
	_womb_red_chk.name = "WombRedundancyCheck"
	_womb_red_chk.text = "Bus Redundancy ON"
	_womb_red_chk.button_pressed = true
	wb_act.add_child(_womb_red_chk)

	var wb_apply := Button.new()
	wb_apply.name = "WombApplyButton"
	wb_apply.text = "Apply Womb"
	_style_chip_button(wb_apply, COL_EMERALD, true)
	wb_apply.pressed.connect(_on_womb_apply_pressed)
	wb_act.add_child(wb_apply)

	var wb_reset := Button.new()
	wb_reset.name = "WombResetLatchButton"
	wb_reset.text = "Reset Failover Latch"
	_style_chip_button(wb_reset, COL_AMBER, false)
	wb_reset.pressed.connect(reset_womb_latch)
	wb_act.add_child(wb_reset)

	var wb_rc := PanelContainer.new()
	wb_rc.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	wb_box.add_child(wb_rc)
	_womb_readout_label = RichTextLabel.new()
	_womb_readout_label.bbcode_enabled = true
	_womb_readout_label.fit_content = true
	_womb_readout_label.scroll_active = false
	wb_rc.add_child(_womb_readout_label)

	var wb_wc := PanelContainer.new()
	wb_wc.add_theme_stylebox_override("panel", _make_panel_style(Color(0.11, 0.08, 0.08, 0.92), COL_AMBER, 6, 1, 10, 6))
	wb_box.add_child(wb_wc)
	_womb_warnings_label = RichTextLabel.new()
	_womb_warnings_label.bbcode_enabled = true
	_womb_warnings_label.fit_content = true
	_womb_warnings_label.scroll_active = false
	wb_wc.add_child(_womb_warnings_label)

	wb_box.add_child(
		_create_pinned_evidence_card(
			"WombPinnedEvidenceCard",
			"WombPinnedEvidenceLabel",
			_format_bio_wing_pinned_bbcode(),
			"Pinned Companion Bio-Wing Evidence: Artificial Womb, Reversible Iris, Base Editing, and Geroscience"
		)
	)

	# --- Tab 3: Diaper Machine (M01-M14 Open-Reference Concept Bench & Pinned Study) ---
	var dp_scroll := ScrollContainer.new()
	dp_scroll.name = "Diaper Machine"
	dp_scroll.follow_focus = true
	_bio_tabs.add_child(dp_scroll)
	_bio_tabs.set_tab_title(3, "Diaper Machine & Pin")
	_bio_tabs.set_tab_tooltip(3, "Diaper-Changing Machines Concept Bench & Pinned Study (M01-M14, Unmeasured Simulation Only)")
	var dp_box := VBoxContainer.new()
	dp_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dp_box.add_theme_constant_override("separation", 7)
	dp_scroll.add_child(dp_box)

	var dp_disc := Label.new()
	dp_disc.text = "Interactive bench models 4 open-reference concepts (M01-M03, M09); read-only pinned study below covers M01-M14 (hardware unmeasured, simulation only, zero physical safety or pediatric authorization)."
	dp_disc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dp_disc.add_theme_font_size_override("font_size", 12)
	dp_disc.add_theme_color_override("font_color", COL_MUTED)
	dp_box.add_child(dp_disc)

	var dp_con_row := HBoxContainer.new()
	dp_con_row.add_theme_constant_override("separation", 8)
	dp_box.add_child(dp_con_row)

	var dp_con_lbl := Label.new()
	dp_con_lbl.text = "Concept Architecture:"
	dp_con_row.add_child(dp_con_lbl)

	_diaper_concept_opt = OptionButton.new()
	_diaper_concept_opt.name = "DiaperConceptOption"
	_diaper_concept_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dp_con_row.add_child(_diaper_concept_opt)

	var dp_grid := GridContainer.new()
	dp_grid.columns = 3
	dp_grid.add_theme_constant_override("h_separation", 10)
	dp_grid.add_theme_constant_override("v_separation", 6)
	dp_box.add_child(dp_grid)

	var dp_f := _add_slider_spin_row(dp_grid, "Actuator Force (N) [5..250]", 5.0, 250.0, 1.0, 18.0)
	_diaper_force_slider = dp_f["slider"]
	_diaper_force_spin = dp_f["spin"]
	_diaper_force_spin.name = "DiaperForceSpin"

	var dp_d := _add_slider_spin_row(dp_grid, "Dryer Temp (C) [20..90]", 20.0, 90.0, 0.5, 38.0)
	_diaper_dryer_slider = dp_d["slider"]
	_diaper_dryer_spin = dp_d["spin"]
	_diaper_dryer_spin.name = "DiaperDryerSpin"

	var dp_act := HFlowContainer.new()
	dp_act.add_theme_constant_override("h_separation", 8)
	dp_act.add_theme_constant_override("v_separation", 4)
	dp_box.add_child(dp_act)

	_diaper_cal_chk = CheckBox.new()
	_diaper_cal_chk.name = "DiaperCalibratedCheck"
	_diaper_cal_chk.text = "Sensors Calibrated"
	_diaper_cal_chk.button_pressed = true
	dp_act.add_child(_diaper_cal_chk)

	var dp_apply := Button.new()
	dp_apply.name = "DiaperApplyButton"
	dp_apply.text = "Apply Diaper"
	_style_chip_button(dp_apply, COL_EMERALD, true)
	dp_apply.pressed.connect(_on_diaper_apply_pressed)
	dp_act.add_child(dp_apply)

	var dp_run := Button.new()
	dp_run.name = "DiaperRunCycleButton"
	dp_run.text = "Run Test Cycle"
	_style_chip_button(dp_run, COL_CYAN, false)
	dp_run.pressed.connect(_on_diaper_run_cycle_pressed)
	dp_act.add_child(dp_run)

	var dp_clr := Button.new()
	dp_clr.name = "DiaperClearJamButton"
	dp_clr.text = "Clear Jam"
	_style_chip_button(dp_clr, COL_AMBER, false)
	dp_clr.pressed.connect(clear_diaper_jam)
	dp_act.add_child(dp_clr)

	var dp_rst := Button.new()
	dp_rst.name = "DiaperRestockButton"
	dp_rst.text = "Restock Cartridges"
	dp_rst.pressed.connect(restock_diaper_cartridges.bind(24))
	dp_act.add_child(dp_rst)

	var dp_rc := PanelContainer.new()
	dp_rc.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	dp_box.add_child(dp_rc)
	_diaper_readout_label = RichTextLabel.new()
	_diaper_readout_label.bbcode_enabled = true
	_diaper_readout_label.fit_content = true
	_diaper_readout_label.scroll_active = false
	dp_rc.add_child(_diaper_readout_label)

	var dp_wc := PanelContainer.new()
	dp_wc.add_theme_stylebox_override("panel", _make_panel_style(Color(0.11, 0.08, 0.08, 0.92), COL_AMBER, 6, 1, 10, 6))
	dp_box.add_child(dp_wc)
	_diaper_warnings_label = RichTextLabel.new()
	_diaper_warnings_label.bbcode_enabled = true
	_diaper_warnings_label.fit_content = true
	_diaper_warnings_label.scroll_active = false
	dp_wc.add_child(_diaper_warnings_label)

	dp_box.add_child(
		_create_pinned_evidence_card(
			"DiaperPinnedEvidenceCard",
			"DiaperPinnedEvidenceLabel",
			_format_diaper_pinned_bbcode(),
			"Pinned Companion Study: Diaper-Changing Machines"
		)
	)


func _build_kitchen_modal() -> void:
	var outer := _create_modal_shell("KitchenPanel", "kitchen", "COLONY KITCHEN & COLD-CHAIN GALLEY (NO SAFETY LOCKOUTS)", COL_EMERALD, 740.0, 500.0)

	var read_card := PanelContainer.new()
	read_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	outer.add_child(read_card)

	_kitchen_readout_label = RichTextLabel.new()
	_kitchen_readout_label.bbcode_enabled = true
	_kitchen_readout_label.fit_content = true
	_kitchen_readout_label.scroll_active = false
	read_card.add_child(_kitchen_readout_label)

	var act_row := HFlowContainer.new()
	act_row.add_theme_constant_override("h_separation", 8)
	act_row.add_theme_constant_override("v_separation", 6)
	outer.add_child(act_row)

	_kitchen_fridge_chk = CheckButton.new()
	_kitchen_fridge_chk.name = "KitchenFridgeCheck"
	_kitchen_fridge_chk.text = "Fridge ON"
	_kitchen_fridge_chk.button_pressed = true
	_kitchen_fridge_chk.toggled.connect(_on_kitchen_fridge_toggled)
	act_row.add_child(_kitchen_fridge_chk)

	var cook2_btn := Button.new()
	cook2_btn.name = "KitchenCook2Button"
	cook2_btn.text = "Cook 2 Meals"
	_style_chip_button(cook2_btn, COL_EMERALD, true)
	cook2_btn.pressed.connect(func() -> void:
		cook_meals(2)
	)
	act_row.add_child(cook2_btn)

	var cook4_btn := Button.new()
	cook4_btn.name = "KitchenCook4Button"
	cook4_btn.text = "Cook 4 Meals"
	_style_chip_button(cook4_btn, COL_EMERALD, false)
	cook4_btn.pressed.connect(func() -> void:
		cook_meals(4)
	)
	act_row.add_child(cook4_btn)

	var eat_btn := Button.new()
	eat_btn.name = "KitchenEatMealButton"
	eat_btn.text = "Eat Meal"
	_style_chip_button(eat_btn, COL_CYAN, true)
	eat_btn.pressed.connect(func() -> void:
		consume_meal()
	)
	act_row.add_child(eat_btn)

	var disc_btn := Button.new()
	disc_btn.name = "KitchenDiscardSpoiledButton"
	disc_btn.text = "Discard Spoiled"
	disc_btn.pressed.connect(func() -> void:
		discard_spoiled_food()
	)
	act_row.add_child(disc_btn)

	var vitals_card := PanelContainer.new()
	vitals_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	outer.add_child(vitals_card)

	var v_grid := GridContainer.new()
	v_grid.columns = 2
	v_grid.add_theme_constant_override("h_separation", 12)
	v_grid.add_theme_constant_override("v_separation", 6)
	vitals_card.add_child(v_grid)

	_kitchen_nutr_lbl = Label.new()
	_kitchen_nutr_lbl.name = "CrewNutritionLabel"
	_kitchen_nutr_lbl.text = "Crew Nutrition: 95%"
	_kitchen_nutr_lbl.custom_minimum_size = Vector2(170.0, 0.0)
	v_grid.add_child(_kitchen_nutr_lbl)
	_kitchen_nutr_bar = ProgressBar.new()
	_kitchen_nutr_bar.name = "CrewNutritionBar"
	_kitchen_nutr_bar.max_value = 100.0
	_kitchen_nutr_bar.value = 95.0
	_kitchen_nutr_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kitchen_nutr_bar.custom_minimum_size = Vector2(0.0, 18.0)
	v_grid.add_child(_kitchen_nutr_bar)

	_kitchen_hydr_lbl = Label.new()
	_kitchen_hydr_lbl.name = "CrewHydrationLabel"
	_kitchen_hydr_lbl.text = "Crew Hydration: 95%"
	_kitchen_hydr_lbl.custom_minimum_size = Vector2(170.0, 0.0)
	v_grid.add_child(_kitchen_hydr_lbl)
	_kitchen_hydr_bar = ProgressBar.new()
	_kitchen_hydr_bar.name = "CrewHydrationBar"
	_kitchen_hydr_bar.max_value = 100.0
	_kitchen_hydr_bar.value = 95.0
	_kitchen_hydr_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kitchen_hydr_bar.custom_minimum_size = Vector2(0.0, 18.0)
	v_grid.add_child(_kitchen_hydr_bar)

	_kitchen_stam_lbl = Label.new()
	_kitchen_stam_lbl.name = "CrewStaminaLabel"
	_kitchen_stam_lbl.text = "Crew Stamina: 95%"
	_kitchen_stam_lbl.custom_minimum_size = Vector2(170.0, 0.0)
	v_grid.add_child(_kitchen_stam_lbl)
	_kitchen_stam_bar = ProgressBar.new()
	_kitchen_stam_bar.name = "CrewStaminaBar"
	_kitchen_stam_bar.max_value = 100.0
	_kitchen_stam_bar.value = 95.0
	_kitchen_stam_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kitchen_stam_bar.custom_minimum_size = Vector2(0.0, 18.0)
	v_grid.add_child(_kitchen_stam_bar)

	var warn_card := PanelContainer.new()
	warn_card.add_theme_stylebox_override("panel", _make_panel_style(Color(0.11, 0.08, 0.08, 0.92), COL_AMBER, 6, 1, 10, 8))
	outer.add_child(warn_card)

	_kitchen_warnings_label = RichTextLabel.new()
	_kitchen_warnings_label.bbcode_enabled = true
	_kitchen_warnings_label.fit_content = true
	_kitchen_warnings_label.scroll_active = false
	warn_card.add_child(_kitchen_warnings_label)


func _build_activities_modal() -> void:
	var outer := _create_modal_shell("ActivitiesPanel", "activities", "SURFACE YARD ACTIVITIES: ANIMALS, SPORTS COURT & GYM", COL_AMBER, 800.0, 540.0)

	_act_tabs = TabContainer.new()
	_act_tabs.name = "ActivitiesTabs"
	_act_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(_act_tabs)

	# --- Tab 0: Animal Training Pen ---
	var an_scroll := ScrollContainer.new()
	an_scroll.name = "Animal Training Pen"
	an_scroll.follow_focus = true
	_act_tabs.add_child(an_scroll)
	var an_box := VBoxContainer.new()
	an_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	an_box.add_theme_constant_override("separation", 8)
	an_scroll.add_child(an_box)

	var pen_bar := HBoxContainer.new()
	pen_bar.add_theme_constant_override("separation", 10)
	an_box.add_child(pen_bar)

	var feed_btn := Button.new()
	feed_btn.name = "FeedAnimalsButton"
	feed_btn.text = "Feed Animals"
	_style_chip_button(feed_btn, COL_EMERALD, true)
	feed_btn.pressed.connect(func() -> void:
		feed_animals()
	)
	pen_bar.add_child(feed_btn)

	_animal_shelter_chk = CheckBox.new()
	_animal_shelter_chk.name = "AnimalShelterCheck"
	_animal_shelter_chk.text = "Shelter ON"
	_animal_shelter_chk.button_pressed = true
	_animal_shelter_chk.toggled.connect(_on_animal_shelter_toggled)
	pen_bar.add_child(_animal_shelter_chk)

	for aspec in [
		{"id": "rover-01", "name": "Rover-01 (Border Collie)"},
		{"id": "clover-02", "name": "Clover-02 (Dwarf Dairy Goat)"},
	]:
		var aid := str(aspec["id"])
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
		an_box.add_child(card)
		var cvb := VBoxContainer.new()
		cvb.add_theme_constant_override("separation", 5)
		card.add_child(cvb)

		var albl := Label.new()
		albl.name = "AnimalStatus_%s" % aid
		albl.text = str(aspec["name"])
		albl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		albl.add_theme_font_size_override("font_size", 12)
		cvb.add_child(albl)
		_animal_readout_labels[aid] = albl

		var drow := HBoxContainer.new()
		drow.add_theme_constant_override("separation", 6)
		cvb.add_child(drow)
		for drill in RecreationAndAnimalsSim.VALID_DRILLS:
			var d_str := str(drill)
			var dbtn := Button.new()
			dbtn.name = "TrainBtn_%s_%s" % [aid, d_str]
			dbtn.text = d_str.capitalize()
			_style_chip_button(dbtn, COL_CYAN, false)
			dbtn.pressed.connect(func() -> void:
				train_animal(aid, d_str)
			)
			drow.add_child(dbtn)

	var an_wc := PanelContainer.new()
	an_wc.add_theme_stylebox_override("panel", _make_panel_style(Color(0.11, 0.08, 0.08, 0.92), COL_AMBER, 6, 1, 10, 6))
	an_box.add_child(an_wc)
	_animal_warnings_label = RichTextLabel.new()
	_animal_warnings_label.bbcode_enabled = true
	_animal_warnings_label.fit_content = true
	_animal_warnings_label.scroll_active = false
	an_wc.add_child(_animal_warnings_label)

	an_box.add_child(
		_create_pinned_evidence_card(
			"AnimalPenPinnedCard",
			"AnimalPenPinnedLabel",
			_format_animal_pen_pinned_bbcode(),
			"Pinned Companion Study: Dog Walk and Potty Machines"
		)
	)

	# --- Tab 1: Sports Court ---
	var sp_scroll := ScrollContainer.new()
	sp_scroll.name = "Sports Court"
	sp_scroll.follow_focus = true
	_act_tabs.add_child(sp_scroll)
	var sp_box := VBoxContainer.new()
	sp_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp_box.add_theme_constant_override("separation", 8)
	sp_scroll.add_child(sp_box)

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	sp_box.add_child(mode_row)

	var mode_lbl := Label.new()
	mode_lbl.text = "Court Sport Mode:"
	mode_row.add_child(mode_lbl)

	_sport_soccer_btn = Button.new()
	_sport_soccer_btn.name = "SportModeSoccerButton"
	_sport_soccer_btn.text = "Soccer"
	_style_chip_button(_sport_soccer_btn, COL_EMERALD, true)
	_sport_soccer_btn.pressed.connect(func() -> void:
		set_sport_mode("soccer")
	)
	mode_row.add_child(_sport_soccer_btn)

	_sport_tennis_btn = Button.new()
	_sport_tennis_btn.name = "SportModeTennisButton"
	_sport_tennis_btn.text = "Tennis"
	_style_chip_button(_sport_tennis_btn, COL_BORDER, false)
	_sport_tennis_btn.pressed.connect(func() -> void:
		set_sport_mode("tennis")
	)
	mode_row.add_child(_sport_tennis_btn)

	var kick_row := HBoxContainer.new()
	kick_row.add_theme_constant_override("separation", 8)
	sp_box.add_child(kick_row)

	var pwr_lbl := Label.new()
	pwr_lbl.text = "Kick Impulse (N-s) [2..24]:"
	kick_row.add_child(pwr_lbl)

	_sports_power_spin = SpinBox.new()
	_sports_power_spin.name = "SportsKickPowerSpin"
	_sports_power_spin.min_value = 2.0
	_sports_power_spin.max_value = 24.0
	_sports_power_spin.step = 1.0
	_sports_power_spin.value = 10.0
	kick_row.add_child(_sports_power_spin)

	var kick_btn := Button.new()
	kick_btn.name = "SportsKickButton"
	kick_btn.text = "Kick Ball"
	_style_chip_button(kick_btn, COL_CYAN, true)
	kick_btn.pressed.connect(_on_sports_kick_pressed)
	kick_row.add_child(kick_btn)

	var rst_ball_btn := Button.new()
	rst_ball_btn.name = "SportsResetBallButton"
	rst_ball_btn.text = "Reset Ball"
	rst_ball_btn.pressed.connect(func() -> void:
		if activity_entities != null:
			activity_entities.reset_ball_to_center()
			show_toast("Sports ball reset to court center.", false)
	)
	kick_row.add_child(rst_ball_btn)

	var sp_rc := PanelContainer.new()
	sp_rc.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	sp_box.add_child(sp_rc)
	_sports_readout_label = RichTextLabel.new()
	_sports_readout_label.bbcode_enabled = true
	_sports_readout_label.fit_content = true
	_sports_readout_label.scroll_active = false
	sp_rc.add_child(_sports_readout_label)

	# --- Tab 2: Weightlifting Rack ---
	var gm_scroll := ScrollContainer.new()
	gm_scroll.name = "Weightlifting Rack"
	gm_scroll.follow_focus = true
	_act_tabs.add_child(gm_scroll)
	var gm_box := VBoxContainer.new()
	gm_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gm_box.add_theme_constant_override("separation", 8)
	gm_scroll.add_child(gm_box)

	var gm_disc := Label.new()
	gm_disc.text = "Zero artificial safety lockouts: excessive barbell loads trigger fatigue spikes and overload strain warnings."
	gm_disc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gm_disc.add_theme_font_size_override("font_size", 12)
	gm_disc.add_theme_color_override("font_color", COL_MUTED)
	gm_box.add_child(gm_disc)

	var gm_grid := GridContainer.new()
	gm_grid.columns = 3
	gm_grid.add_theme_constant_override("h_separation", 10)
	gm_grid.add_theme_constant_override("v_separation", 6)
	gm_box.add_child(gm_grid)

	var gm_l := _add_slider_spin_row(gm_grid, "Barbell Load (kg) [20..300]", 20.0, 300.0, 5.0, 60.0)
	_gym_load_slider = gm_l["slider"]
	_gym_load_spin = gm_l["spin"]
	_gym_load_spin.name = "GymLoadSpin"

	var gm_row := HBoxContainer.new()
	gm_row.add_theme_constant_override("separation", 10)
	gm_box.add_child(gm_row)

	var reps_lbl := Label.new()
	reps_lbl.text = "Reps [1..15]:"
	gm_row.add_child(reps_lbl)

	_gym_reps_spin = SpinBox.new()
	_gym_reps_spin.name = "GymRepsSpin"
	_gym_reps_spin.min_value = 1.0
	_gym_reps_spin.max_value = 15.0
	_gym_reps_spin.step = 1.0
	_gym_reps_spin.value = 5.0
	gm_row.add_child(_gym_reps_spin)

	var set_load_btn := Button.new()
	set_load_btn.name = "GymApplyLoadButton"
	set_load_btn.text = "Set Load"
	set_load_btn.pressed.connect(_on_gym_set_load_pressed)
	gm_row.add_child(set_load_btn)

	var lift_btn := Button.new()
	lift_btn.name = "GymLiftSetButton"
	lift_btn.text = "Lift Set"
	_style_chip_button(lift_btn, COL_AMBER, true)
	lift_btn.pressed.connect(_on_gym_lift_set_pressed)
	gm_row.add_child(lift_btn)

	var gm_rc := PanelContainer.new()
	gm_rc.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	gm_box.add_child(gm_rc)
	_gym_readout_label = RichTextLabel.new()
	_gym_readout_label.bbcode_enabled = true
	_gym_readout_label.fit_content = true
	_gym_readout_label.scroll_active = false
	gm_rc.add_child(_gym_readout_label)

	var gm_wc := PanelContainer.new()
	gm_wc.add_theme_stylebox_override("panel", _make_panel_style(Color(0.11, 0.08, 0.08, 0.92), COL_AMBER, 6, 1, 10, 6))
	gm_box.add_child(gm_wc)
	_gym_warnings_label = RichTextLabel.new()
	_gym_warnings_label.bbcode_enabled = true
	_gym_warnings_label.fit_content = true
	_gym_warnings_label.scroll_active = false
	gm_wc.add_child(_gym_warnings_label)


func _build_soft_contact_modal() -> void:
	var outer := _create_modal_shell(
		"SoftContactPanel",
		"soft_contact",
		"Soft-Contact Focus Bench (MuJoCo 4.1.0)",
		COL_CYAN,
		840.0,
		560.0
	)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	outer.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 6)
	scroll.add_child(body)

	# Row 1: Backend status pill + educational hobby-sim note
	var hdr_card := PanelContainer.new()
	hdr_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	body.add_child(hdr_card)

	var hdr_vb := VBoxContainer.new()
	hdr_vb.add_theme_constant_override("separation", 4)
	hdr_card.add_child(hdr_vb)

	var pill_row := HBoxContainer.new()
	pill_row.add_theme_constant_override("separation", 8)
	hdr_vb.add_child(pill_row)

	_sc_backend_pill = PanelContainer.new()
	_sc_backend_pill.name = "SoftContactBackendPill"
	_sc_backend_pill.add_theme_stylebox_override("panel", _make_panel_style(Color(0.08, 0.12, 0.17, 0.96), COL_AMBER, 6, 1, 8, 4))
	pill_row.add_child(_sc_backend_pill)

	_sc_backend_label = Label.new()
	_sc_backend_label.name = "SoftContactBackendLabel"
	_sc_backend_label.text = "Backend: Analytical Soft-Contact Fallback"
	_sc_backend_label.add_theme_font_size_override("font_size", 12)
	_sc_backend_label.add_theme_color_override("font_color", COL_AMBER)
	_sc_backend_pill.add_child(_sc_backend_label)

	var disc_lbl := Label.new()
	disc_lbl.name = "SoftContactDisclaimerLabel"
	disc_lbl.text = "Real MuJoCo 4.1.0 MJCF models - zero safety lockouts; overload triggers hazard alerts. Personal hobby simulation; no clinical or certification claims."
	disc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	disc_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	disc_lbl.add_theme_font_size_override("font_size", 11)
	disc_lbl.add_theme_color_override("font_color", COL_MUTED)
	hdr_vb.add_child(disc_lbl)

	# Row 2: Bench selector buttons
	var bench_row := HFlowContainer.new()
	bench_row.name = "SoftContactBenchRow"
	bench_row.add_theme_constant_override("h_separation", 8)
	bench_row.add_theme_constant_override("v_separation", 4)
	body.add_child(bench_row)

	var bench_lbl := Label.new()
	bench_lbl.text = "Bench:"
	bench_row.add_child(bench_lbl)

	for bspec in [
		{"id": "bioprint_gripper_bench", "label": "Bioprint Soft Gripper"},
		{"id": "diaper_soft_actuator_bench", "label": "Diaper M01 Soft Actuator"},
		{"id": "drone_fixture_assembly_bench", "label": "Drone R2 Fixture"},
	]:
		var bid := str(bspec["id"])
		var bbtn := Button.new()
		bbtn.name = "SoftContactBenchBtn_%s" % bid
		bbtn.text = str(bspec["label"])
		_style_chip_button(bbtn, COL_BORDER, false)
		bbtn.pressed.connect(_on_sc_bench_selected.bind(bid))
		bench_row.add_child(bbtn)
		_sc_bench_buttons[bid] = bbtn

	_sc_bench_info_label = Label.new()
	_sc_bench_info_label.name = "SoftContactBenchInfoLabel"
	_sc_bench_info_label.text = "Bioprint Soft-Silicone Gripper Bench | Zone: bioprinting_lab | Limit: 12.0 N (Hydrogel Vascular Rupture)"
	_sc_bench_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sc_bench_info_label.add_theme_font_size_override("font_size", 12)
	_sc_bench_info_label.add_theme_color_override("font_color", COL_CYAN)
	body.add_child(_sc_bench_info_label)

	# Row 2b: Control Mode selector (Manual Baseline vs Colab-trained Neural Policy)
	var mode_row := HFlowContainer.new()
	mode_row.name = "SoftContactModeRow"
	mode_row.add_theme_constant_override("h_separation", 8)
	mode_row.add_theme_constant_override("v_separation", 4)
	body.add_child(mode_row)

	var mode_lbl := Label.new()
	mode_lbl.text = "Control Mode:"
	mode_row.add_child(mode_lbl)

	_sc_mode_button_group = ButtonGroup.new()
	_sc_mode_button_group.allow_unpress = false
	for mspec in [
		{
			"id": "manual_baseline",
			"label": "Manual (Baseline)",
			"a11y_name": "Manual Baseline control mode",
			"a11y_desc": "Open-loop direct actuator force control without neural feedback.",
			"tip": "Open-loop manual actuation. Force/Speed/Compliance sliders drive unclamped bench actuators directly (0..200 N).",
		},
		{
			"id": "neural_policy",
			"label": "Trained Neural Policy",
			"a11y_name": "Trained Neural Policy control mode",
			"a11y_desc": "Closed-loop Colab MuJoCo 4.1.0 MLP controller regulating contact force and overshoot.",
			"tip": "Closed-loop Colab MuJoCo 4.1.0 MLP policy. Force/Speed/Compliance sliders act as target setpoints and physical perturbations.",
		},
	]:
		var mid := str(mspec["id"])
		var mbtn := Button.new()
		mbtn.name = "SoftContactModeBtn_%s" % mid
		mbtn.text = str(mspec["label"])
		mbtn.toggle_mode = true
		mbtn.button_group = _sc_mode_button_group
		mbtn.set_pressed_no_signal(mid == "manual_baseline")
		mbtn.accessibility_name = str(mspec["a11y_name"])
		mbtn.accessibility_description = str(mspec["a11y_desc"])
		mbtn.tooltip_text = str(mspec["tip"])
		_style_chip_button(mbtn, COL_CYAN if mid == "manual_baseline" else COL_BORDER, mid == "manual_baseline")
		mbtn.pressed.connect(_on_sc_control_mode_selected.bind(mid))
		mode_row.add_child(mbtn)
		_sc_mode_buttons[mid] = mbtn

	_sc_policy_provenance_label = Label.new()
	_sc_policy_provenance_label.name = "SoftContactPolicyProvenanceLabel"
	_sc_policy_provenance_label.text = "Active: Manual (Baseline) (Analytical Fallback) | Available: Colab MuJoCo 4.1.0 closed-loop MLP policy (simulation-only)."
	_sc_policy_provenance_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sc_policy_provenance_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sc_policy_provenance_label.add_theme_font_size_override("font_size", 11)
	_sc_policy_provenance_label.add_theme_color_override("font_color", COL_MUTED)
	body.add_child(_sc_policy_provenance_label)

	# Row 3: Unclamped actuator sliders & SpinBoxes
	var ctrl_card := PanelContainer.new()
	ctrl_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	body.add_child(ctrl_card)

	var ctrl_grid := GridContainer.new()
	ctrl_grid.columns = 3
	ctrl_grid.add_theme_constant_override("h_separation", 10)
	ctrl_grid.add_theme_constant_override("v_separation", 6)
	ctrl_card.add_child(ctrl_grid)

	var f_pair := _add_soft_contact_slider_spin_row(
		ctrl_grid,
		"Target Force (N) [0..200]",
		SoftContactSolverAdapter.MIN_TARGET_FORCE_N,
		SoftContactSolverAdapter.MAX_TARGET_FORCE_N,
		0.5,
		6.0,
		"SoftContactForceSlider",
		"SoftContactForceSpin"
	)
	_sc_force_slider = f_pair["slider"]
	_sc_force_spin = f_pair["spin"]

	var s_pair := _add_soft_contact_slider_spin_row(
		ctrl_grid,
		"Actuator Speed [0.1..3.0]",
		SoftContactSolverAdapter.MIN_ACTUATOR_SPEED,
		SoftContactSolverAdapter.MAX_ACTUATOR_SPEED,
		0.05,
		0.5,
		"SoftContactSpeedSlider",
		"SoftContactSpeedSpin"
	)
	_sc_speed_slider = s_pair["slider"]
	_sc_speed_spin = s_pair["spin"]

	var c_pair := _add_soft_contact_slider_spin_row(
		ctrl_grid,
		"Pad Compliance [0.2..2.5]",
		SoftContactSolverAdapter.MIN_PAD_COMPLIANCE,
		SoftContactSolverAdapter.MAX_PAD_COMPLIANCE,
		0.05,
		1.0,
		"SoftContactComplianceSlider",
		"SoftContactComplianceSpin"
	)
	_sc_compliance_slider = c_pair["slider"]
	_sc_compliance_spin = c_pair["spin"]

	# Row 4: Action buttons (Step Bench, Play/Pause, Reset Bench)
	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	body.add_child(act_row)

	var step_btn := Button.new()
	step_btn.name = "SoftContactStepButton"
	step_btn.text = "Step Bench"
	_style_chip_button(step_btn, COL_CYAN, true)
	step_btn.pressed.connect(_on_sc_step_pressed)
	act_row.add_child(step_btn)

	_sc_play_pause_btn = Button.new()
	_sc_play_pause_btn.name = "SoftContactPlayPauseButton"
	_sc_play_pause_btn.text = "Play"
	_style_chip_button(_sc_play_pause_btn, COL_EMERALD, true)
	_sc_play_pause_btn.pressed.connect(_on_sc_play_pause_pressed)
	act_row.add_child(_sc_play_pause_btn)

	var reset_btn := Button.new()
	reset_btn.name = "SoftContactResetButton"
	reset_btn.text = "Reset Bench"
	_style_chip_button(reset_btn, COL_AMBER, false)
	reset_btn.pressed.connect(_on_sc_reset_pressed)
	act_row.add_child(reset_btn)

	# Row 5: Amber / Red Hazard Warning Banner
	_sc_hazard_banner = PanelContainer.new()
	_sc_hazard_banner.name = "SoftContactHazardBanner"
	_sc_hazard_banner.visible = false
	_sc_hazard_banner.add_theme_stylebox_override("panel", _make_panel_style(Color(0.24, 0.06, 0.08, 0.96), COL_RED, 6, 2, 10, 6))
	body.add_child(_sc_hazard_banner)

	_sc_hazard_label = Label.new()
	_sc_hazard_label.name = "SoftContactHazardLabel"
	_sc_hazard_label.text = ""
	_sc_hazard_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sc_hazard_label.add_theme_font_size_override("font_size", 12)
	_sc_hazard_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.84))
	_sc_hazard_banner.add_child(_sc_hazard_label)

	# Row 6: Live Telemetry Progress Bars & Readouts
	var bars_card := PanelContainer.new()
	bars_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	body.add_child(bars_card)

	var b_grid := GridContainer.new()
	b_grid.columns = 2
	b_grid.add_theme_constant_override("h_separation", 12)
	b_grid.add_theme_constant_override("v_separation", 6)
	bars_card.add_child(b_grid)

	_sc_force_readout_label = Label.new()
	_sc_force_readout_label.name = "SoftContactForceReadoutLabel"
	_sc_force_readout_label.text = "Contact Force: 0.00 N (Peak 0.00 N / Limit 12.0 N)"
	_sc_force_readout_label.custom_minimum_size = Vector2(310.0, 0.0)
	b_grid.add_child(_sc_force_readout_label)

	_sc_force_bar = ProgressBar.new()
	_sc_force_bar.name = "SoftContactForceBar"
	_sc_force_bar.max_value = 100.0
	_sc_force_bar.value = 0.0
	_sc_force_bar.show_percentage = false
	_sc_force_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sc_force_bar.custom_minimum_size = Vector2(0.0, 18.0)
	b_grid.add_child(_sc_force_bar)

	_sc_pressure_readout_label = Label.new()
	_sc_pressure_readout_label.name = "SoftContactPressureReadoutLabel"
	_sc_pressure_readout_label.text = "Contact Pressure: 0.00 kPa"
	_sc_pressure_readout_label.custom_minimum_size = Vector2(310.0, 0.0)
	b_grid.add_child(_sc_pressure_readout_label)

	_sc_pressure_bar = ProgressBar.new()
	_sc_pressure_bar.name = "SoftContactPressureBar"
	_sc_pressure_bar.max_value = 100.0
	_sc_pressure_bar.value = 0.0
	_sc_pressure_bar.show_percentage = false
	_sc_pressure_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sc_pressure_bar.custom_minimum_size = Vector2(0.0, 18.0)
	b_grid.add_child(_sc_pressure_bar)

	_sc_indent_readout_label = Label.new()
	_sc_indent_readout_label.name = "SoftContactIndentReadoutLabel"
	_sc_indent_readout_label.text = "Indentation: 0.00 mm"
	_sc_indent_readout_label.custom_minimum_size = Vector2(310.0, 0.0)
	b_grid.add_child(_sc_indent_readout_label)

	_sc_indent_bar = ProgressBar.new()
	_sc_indent_bar.name = "SoftContactIndentBar"
	_sc_indent_bar.max_value = 15.0
	_sc_indent_bar.value = 0.0
	_sc_indent_bar.show_percentage = false
	_sc_indent_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sc_indent_bar.custom_minimum_size = Vector2(0.0, 18.0)
	b_grid.add_child(_sc_indent_bar)

	# Row 7: Detailed telemetry & live qpos preview
	var tele_card := PanelContainer.new()
	tele_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_INPUT, COL_BORDER, 6, 1, 10, 8))
	body.add_child(tele_card)

	var tele_vb := VBoxContainer.new()
	tele_vb.add_theme_constant_override("separation", 4)
	tele_card.add_child(tele_vb)

	_sc_telemetry_label = Label.new()
	_sc_telemetry_label.name = "SoftContactTelemetryLabel"
	_sc_telemetry_label.text = "Active Contacts (ncon): 0  |  Steps: 0  |  Sim Time: 0.000 s  |  Slip: NO\nTrials: 0 passed / 0 faulted  |  State: READY"
	_sc_telemetry_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sc_telemetry_label.add_theme_font_size_override("font_size", 12)
	tele_vb.add_child(_sc_telemetry_label)

	_sc_qpos_label = Label.new()
	_sc_qpos_label.name = "SoftContactQposLabel"
	_sc_qpos_label.text = "qpos: [0.000, 0.000, 0.000]"
	_sc_qpos_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sc_qpos_label.add_theme_font_size_override("font_size", 12)
	_sc_qpos_label.add_theme_color_override("font_color", COL_CYAN)
	tele_vb.add_child(_sc_qpos_label)


func _add_soft_contact_slider_spin_row(
	grid: GridContainer,
	label_text: String,
	min_v: float,
	max_v: float,
	step_v: float,
	init_v: float,
	slider_name: String,
	spin_name: String
) -> Dictionary:
	var lbl := Label.new()
	lbl.text = label_text
	grid.add_child(lbl)

	var sl := HSlider.new()
	sl.name = slider_name
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step_v
	sl.value = init_v
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.custom_minimum_size = Vector2(240.0, 20.0)
	grid.add_child(sl)

	var sp := SpinBox.new()
	sp.name = spin_name
	sp.min_value = min_v
	sp.max_value = max_v
	sp.step = step_v
	sp.value = init_v
	sp.custom_minimum_size = Vector2(96.0, 24.0)
	grid.add_child(sp)

	sl.value_changed.connect(func(v: float) -> void:
		if _syncing_ui:
			return
		var prev_s := _syncing_ui
		_syncing_ui = true
		if not is_equal_approx(sp.value, v):
			_set_spinbox_value_and_text(sp, v)
		_syncing_ui = prev_s
		_commit_soft_contact_command_from_widgets(false)
	)
	sp.value_changed.connect(func(v: float) -> void:
		if _syncing_ui:
			return
		var prev_s := _syncing_ui
		_syncing_ui = true
		if not is_equal_approx(sl.value, v):
			sl.value = v
		_syncing_ui = prev_s
		_commit_soft_contact_command_from_widgets(false)
	)
	return {"slider": sl, "spin": sp}


func _build_offworld_biome_modal() -> void:
	var outer := _create_modal_shell(
		"OffWorldBiomePanel",
		"biome",
		"OFF-WORLD BIOME, GRAVITY & ECLSS CONSOLE (NO SAFETY LOCKOUTS)",
		COL_CYAN,
		860.0,
		560.0
	)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	outer.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	scroll.add_child(body)

	# Row 1: Biome Scenario Switcher
	var scen_row := HFlowContainer.new()
	scen_row.name = "BiomeScenarioRow"
	scen_row.add_theme_constant_override("h_separation", 8)
	scen_row.add_theme_constant_override("v_separation", 4)
	body.add_child(scen_row)

	var scen_lbl := Label.new()
	scen_lbl.text = "Scenario:"
	scen_row.add_child(scen_lbl)

	for bspec in [
		{"id": "earth_underground_fl", "label": "Earth FL (1.0g)"},
		{"id": "lunar_south_pole", "label": "Lunar Pole (0.17g)"},
		{"id": "martian_lava_tube", "label": "Mars Tube (0.38g)"},
		{"id": "orbital_spin_ring", "label": "Orbital Ring (0.65g)"},
	]:
		var bid := str(bspec["id"])
		var bbtn := Button.new()
		bbtn.name = "BiomeBtn_%s" % bid
		bbtn.text = str(bspec["label"])
		_style_chip_button(bbtn, COL_CYAN if bid == BiomeConfig.DEFAULT_BIOME_ID else COL_BORDER, bid == BiomeConfig.DEFAULT_BIOME_ID)
		bbtn.pressed.connect(_on_biome_selected.bind(bid))
		scen_row.add_child(bbtn)
		_biome_buttons[bid] = bbtn

	# Live Biome Summary Card
	var badge_card := PanelContainer.new()
	badge_card.name = "BiomeSummaryCard"
	badge_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	body.add_child(badge_card)

	_biome_badge_label = Label.new()
	_biome_badge_label.name = "BiomeBadgeLabel"
	_biome_badge_label.text = "Earth Underground Bell Labs (FL) [OPEN EARTH ATMOSPHERE] | Gravity: 9.81 m/s2 (1.00g) | Exterior: 101.30 kPa"
	_biome_badge_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_biome_badge_label.add_theme_font_size_override("font_size", 12)
	_biome_badge_label.add_theme_color_override("font_color", COL_EMERALD)
	badge_card.add_child(_biome_badge_label)

	# Off-World Weather Sequence Row
	var w_row := HFlowContainer.new()
	w_row.name = "BiomeWeatherRow"
	w_row.add_theme_constant_override("h_separation", 8)
	w_row.add_theme_constant_override("v_separation", 4)
	body.add_child(w_row)

	var w_lbl := Label.new()
	w_lbl.text = "Off-World Weather:"
	w_row.add_child(w_lbl)

	for wspec in [
		{"id": "clear", "label": "Clear Sky"},
		{"id": "mars_dust_72h", "label": "Mars Dust 72h"},
		{"id": "lunar_eclipse_24h", "label": "Lunar Eclipse 24h"},
		{"id": "orbital_solar_storm_48h", "label": "Orbital Solar Storm 48h"},
	]:
		var wid := str(wspec["id"])
		var wbtn := Button.new()
		wbtn.name = "BiomeWeatherBtn_%s" % wid
		wbtn.text = str(wspec["label"])
		_style_chip_button(wbtn, COL_EMERALD if wid == "clear" else COL_BORDER, wid == "clear")
		wbtn.pressed.connect(_on_biome_weather_pressed.bind(wid))
		w_row.add_child(wbtn)
		_biome_weather_buttons[wid] = wbtn

	_biome_weather_status_label = Label.new()
	_biome_weather_status_label.name = "BiomeWeatherStatusLabel"
	_biome_weather_status_label.text = "Weather: clear (solar 100%, wind 8 kph)"
	_biome_weather_status_label.add_theme_font_size_override("font_size", 12)
	_biome_weather_status_label.add_theme_color_override("font_color", COL_MUTED)
	w_row.add_child(_biome_weather_status_label)

	# Row 2: O2 Closure Architecture Selector
	var arch_row := HFlowContainer.new()
	arch_row.name = "EclssArchRow"
	arch_row.add_theme_constant_override("h_separation", 8)
	arch_row.add_theme_constant_override("v_separation", 4)
	body.add_child(arch_row)

	var arch_lbl := Label.new()
	arch_lbl.text = "O2 Closure:"
	arch_row.add_child(arch_lbl)

	for aspec in [
		{"id": "oga_sabatier_baseline", "label": "Sabatier 50%"},
		{"id": "sabatier_plus_ppa", "label": "Sabatier + PPA"},
		{"id": "sabatier_plus_ch4_pyrolysis_mode_a", "label": "CH4 Pyrolysis A"},
		{"id": "standalone_bosch_mode_b", "label": "Bosch Mode B"},
	]:
		var aid := str(aspec["id"])
		var abtn := Button.new()
		abtn.name = "EclssArchBtn_%s" % aid
		abtn.text = str(aspec["label"])
		_style_chip_button(abtn, COL_EMERALD if aid == "oga_sabatier_baseline" else COL_BORDER, aid == "oga_sabatier_baseline")
		abtn.pressed.connect(_on_eclss_arch_selected.bind(aid))
		arch_row.add_child(abtn)
		_eclss_arch_buttons[aid] = abtn

	_eclss_arch_info_label = Label.new()
	_eclss_arch_info_label.name = "EclssArchInfoLabel"
	_eclss_arch_info_label.text = "Architecture: oga_sabatier_baseline | Max O2 Recovery Ceiling: 50.0% (CO2 stoichiometric RQ ceiling 83.1%)"
	_eclss_arch_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_eclss_arch_info_label.add_theme_font_size_override("font_size", 12)
	_eclss_arch_info_label.add_theme_color_override("font_color", COL_MUTED)
	body.add_child(_eclss_arch_info_label)

	# Row 3: Zero-Lockout Engineering Sliders & SpinBoxes
	var ctrl_card := PanelContainer.new()
	ctrl_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	body.add_child(ctrl_card)

	var ctrl_grid := GridContainer.new()
	ctrl_grid.columns = 3
	ctrl_grid.add_theme_constant_override("h_separation", 10)
	ctrl_grid.add_theme_constant_override("v_separation", 6)
	ctrl_card.add_child(ctrl_grid)

	var o2_pair := _add_eclss_slider_spin_row(
		ctrl_grid,
		"Target O2 Recovery (%) [50..83.1]",
		50.0,
		83.1,
		0.1,
		50.0,
		"EclssO2RecoverySlider",
		"EclssO2RecoverySpin"
	)
	_eclss_o2_slider = o2_pair["slider"]
	_eclss_o2_spin = o2_pair["spin"]

	var fiss_pair := _add_eclss_slider_spin_row(
		ctrl_grid,
		"Fission Target (kWe) [0..60]",
		OffWorldEclssSim.MIN_FISSION_KWE,
		OffWorldEclssSim.MAX_FISSION_KWE,
		1.0,
		0.0,
		"EclssFissionSlider",
		"EclssFissionSpin"
	)
	_eclss_fission_slider = fiss_pair["slider"]
	_eclss_fission_spin = fiss_pair["spin"]

	var rad_pair := _add_eclss_slider_spin_row(
		ctrl_grid,
		"Radiator Area (m2) [10..250]",
		OffWorldEclssSim.MIN_RADIATOR_AREA_M2,
		OffWorldEclssSim.MAX_RADIATOR_AREA_M2,
		5.0,
		95.0,
		"EclssRadiatorSlider",
		"EclssRadiatorSpin"
	)
	_eclss_radiator_slider = rad_pair["slider"]
	_eclss_radiator_spin = rad_pair["spin"]

	var scrub_pair := _add_eclss_slider_spin_row(
		ctrl_grid,
		"CO2 Scrubber Power (kW) [0..4]",
		OffWorldEclssSim.MIN_SCRUBBER_KW,
		OffWorldEclssSim.MAX_SCRUBBER_KW,
		0.1,
		1.6,
		"EclssScrubberSlider",
		"EclssScrubberSpin"
	)
	_eclss_scrubber_slider = scrub_pair["slider"]
	_eclss_scrubber_spin = scrub_pair["spin"]

	# Row 4: Engineering Actions (zero safety lockouts)
	var act_row := HFlowContainer.new()
	act_row.name = "EclssActionRow"
	act_row.add_theme_constant_override("h_separation", 8)
	act_row.add_theme_constant_override("v_separation", 4)
	body.add_child(act_row)

	var apply_btn := Button.new()
	apply_btn.name = "EclssApplyButton"
	apply_btn.text = "Apply ECLSS"
	_style_chip_button(apply_btn, COL_EMERALD, true)
	apply_btn.pressed.connect(_on_eclss_apply_pressed)
	act_row.add_child(apply_btn)

	_eclss_scram_btn = Button.new()
	_eclss_scram_btn.name = "EclssScramButton"
	_eclss_scram_btn.text = "Toggle Reactor SCRAM"
	_style_chip_button(_eclss_scram_btn, COL_BORDER, false)
	_eclss_scram_btn.pressed.connect(_on_eclss_scram_pressed)
	act_row.add_child(_eclss_scram_btn)

	_eclss_vent_btn = Button.new()
	_eclss_vent_btn.name = "EclssVentButton"
	_eclss_vent_btn.text = "Toggle Manual Vent Valve"
	_style_chip_button(_eclss_vent_btn, COL_BORDER, false)
	_eclss_vent_btn.pressed.connect(_on_eclss_vent_pressed)
	act_row.add_child(_eclss_vent_btn)

	_eclss_shelter_btn = Button.new()
	_eclss_shelter_btn.name = "EclssShelterButton"
	_eclss_shelter_btn.text = "Move Crew to Storm Shelter"
	_eclss_shelter_btn.tooltip_text = _shelter_tooltip_text(true)
	_style_chip_button(_eclss_shelter_btn, COL_BORDER, false)
	_eclss_shelter_btn.pressed.connect(_on_eclss_shelter_pressed)
	act_row.add_child(_eclss_shelter_btn)

	var step_btn := Button.new()
	step_btn.name = "EclssStep1hButton"
	step_btn.text = "Step +1h ECLSS"
	_style_chip_button(step_btn, COL_CYAN, false)
	step_btn.pressed.connect(_on_eclss_step_1h_pressed)
	act_row.add_child(step_btn)

	# Row 5: Amber / Red ECLSS Hazard Warning Banner
	_eclss_hazard_banner = PanelContainer.new()
	_eclss_hazard_banner.name = "EclssHazardBanner"
	_eclss_hazard_banner.visible = false
	_eclss_hazard_banner.add_theme_stylebox_override("panel", _make_panel_style(Color(0.24, 0.06, 0.08, 0.96), COL_RED, 6, 2, 10, 6))
	body.add_child(_eclss_hazard_banner)

	_eclss_hazard_label = Label.new()
	_eclss_hazard_label.name = "EclssHazardLabel"
	_eclss_hazard_label.text = ""
	_eclss_hazard_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_eclss_hazard_label.add_theme_font_size_override("font_size", 12)
	_eclss_hazard_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.84))
	_eclss_hazard_banner.add_child(_eclss_hazard_label)

	# Row 6: Live ECLSS Telemetry ProgressBars
	var bars_card := PanelContainer.new()
	bars_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	body.add_child(bars_card)

	var b_grid := GridContainer.new()
	b_grid.columns = 2
	b_grid.add_theme_constant_override("h_separation", 12)
	b_grid.add_theme_constant_override("v_separation", 6)
	bars_card.add_child(b_grid)

	_eclss_o2_rec_label = Label.new()
	_eclss_o2_rec_label.name = "EclssO2RecoveryLabel"
	_eclss_o2_rec_label.text = "O2 Recovery: 50.0% (alpha 0.000)"
	_eclss_o2_rec_label.custom_minimum_size = Vector2(320.0, 0.0)
	b_grid.add_child(_eclss_o2_rec_label)
	_eclss_o2_rec_bar = ProgressBar.new()
	_eclss_o2_rec_bar.name = "EclssO2RecoveryBar"
	_eclss_o2_rec_bar.max_value = 83.1
	_eclss_o2_rec_bar.value = 50.0
	_eclss_o2_rec_bar.show_percentage = false
	_eclss_o2_rec_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_eclss_o2_rec_bar.custom_minimum_size = Vector2(0.0, 16.0)
	b_grid.add_child(_eclss_o2_rec_bar)

	_eclss_o2_tank_label = Label.new()
	_eclss_o2_tank_label.name = "EclssO2TankLabel"
	_eclss_o2_tank_label.text = "O2 Reserve: 200.0 / 200 kg (inf)"
	_eclss_o2_tank_label.custom_minimum_size = Vector2(320.0, 0.0)
	b_grid.add_child(_eclss_o2_tank_label)
	_eclss_o2_tank_bar = ProgressBar.new()
	_eclss_o2_tank_bar.name = "EclssO2TankBar"
	_eclss_o2_tank_bar.max_value = 100.0
	_eclss_o2_tank_bar.value = 100.0
	_eclss_o2_tank_bar.show_percentage = false
	_eclss_o2_tank_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_eclss_o2_tank_bar.custom_minimum_size = Vector2(0.0, 16.0)
	b_grid.add_child(_eclss_o2_tank_bar)

	_eclss_pressure_label = Label.new()
	_eclss_pressure_label.name = "EclssPressureLabel"
	_eclss_pressure_label.text = "Cabin Pressure: 101.3 kPa (O2 20.9%)"
	_eclss_pressure_label.custom_minimum_size = Vector2(320.0, 0.0)
	b_grid.add_child(_eclss_pressure_label)
	_eclss_pressure_bar = ProgressBar.new()
	_eclss_pressure_bar.name = "EclssPressureBar"
	_eclss_pressure_bar.max_value = 101.3
	_eclss_pressure_bar.value = 101.3
	_eclss_pressure_bar.show_percentage = false
	_eclss_pressure_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_eclss_pressure_bar.custom_minimum_size = Vector2(0.0, 16.0)
	b_grid.add_child(_eclss_pressure_bar)

	_eclss_co2_label = Label.new()
	_eclss_co2_label.name = "EclssCo2Label"
	_eclss_co2_label.text = "Cabin CO2: 460 ppm (Scrubber 1.6 kW)"
	_eclss_co2_label.custom_minimum_size = Vector2(320.0, 0.0)
	b_grid.add_child(_eclss_co2_label)
	_eclss_co2_bar = ProgressBar.new()
	_eclss_co2_bar.name = "EclssCo2Bar"
	_eclss_co2_bar.max_value = 6000.0
	_eclss_co2_bar.value = 460.0
	_eclss_co2_bar.show_percentage = false
	_eclss_co2_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_eclss_co2_bar.custom_minimum_size = Vector2(0.0, 16.0)
	b_grid.add_child(_eclss_co2_bar)

	_eclss_fission_label = Label.new()
	_eclss_fission_label.name = "EclssFissionLabel"
	_eclss_fission_label.text = "Fission Output: 0.0 / 0.0 kWe"
	_eclss_fission_label.custom_minimum_size = Vector2(320.0, 0.0)
	b_grid.add_child(_eclss_fission_label)
	_eclss_fission_bar = ProgressBar.new()
	_eclss_fission_bar.name = "EclssFissionBar"
	_eclss_fission_bar.max_value = 60.0
	_eclss_fission_bar.value = 0.0
	_eclss_fission_bar.show_percentage = false
	_eclss_fission_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_eclss_fission_bar.custom_minimum_size = Vector2(0.0, 16.0)
	b_grid.add_child(_eclss_fission_bar)

	_eclss_radiator_label = Label.new()
	_eclss_radiator_label.name = "EclssRadiatorLabel"
	_eclss_radiator_label.text = "Radiator: 95.0 / 0.0 m2 at 295 K (+100.0%)"
	_eclss_radiator_label.custom_minimum_size = Vector2(320.0, 0.0)
	b_grid.add_child(_eclss_radiator_label)
	_eclss_radiator_bar = ProgressBar.new()
	_eclss_radiator_bar.name = "EclssRadiatorBar"
	_eclss_radiator_bar.max_value = 100.0
	_eclss_radiator_bar.value = 100.0
	_eclss_radiator_bar.show_percentage = false
	_eclss_radiator_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_eclss_radiator_bar.custom_minimum_size = Vector2(0.0, 16.0)
	b_grid.add_child(_eclss_radiator_bar)

	# Row 7: Solid Carbon & Thermal Summary
	var det_card := PanelContainer.new()
	det_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_INPUT, COL_BORDER, 6, 1, 10, 6))
	body.add_child(det_card)

	_eclss_details_label = Label.new()
	_eclss_details_label.name = "EclssDetailsLabel"
	_eclss_details_label.text = "Solid Carbon: 0.000 kg (0.000 kg/d) | Carbon Cartridge Mass: 0.000 kg | O2 Drawdown: 0.000 kg/d\nThermal Load: 0.00 kW | ECLSS Power: 0.00 kW | Vent: CLOSED | SCRAM: OFF"
	_eclss_details_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_eclss_details_label.add_theme_font_size_override("font_size", 12)
	_eclss_details_label.add_theme_color_override("font_color", COL_CYAN)
	det_card.add_child(_eclss_details_label)


func _add_eclss_slider_spin_row(
	grid: GridContainer,
	label_text: String,
	min_v: float,
	max_v: float,
	step_v: float,
	init_v: float,
	slider_name: String,
	spin_name: String
) -> Dictionary:
	var lbl := Label.new()
	lbl.text = label_text
	grid.add_child(lbl)

	var sl := HSlider.new()
	sl.name = slider_name
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step_v
	sl.value = init_v
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.custom_minimum_size = Vector2(240.0, 20.0)
	grid.add_child(sl)

	var sp := SpinBox.new()
	sp.name = spin_name
	sp.min_value = min_v
	sp.max_value = max_v
	sp.step = step_v
	sp.value = init_v
	sp.custom_minimum_size = Vector2(96.0, 24.0)
	grid.add_child(sp)

	sl.value_changed.connect(func(v: float) -> void:
		if _syncing_ui:
			return
		var prev_s := _syncing_ui
		_syncing_ui = true
		if not is_equal_approx(sp.value, v):
			_set_spinbox_value_and_text(sp, v)
		_syncing_ui = prev_s
		_commit_eclss_controls_from_widgets(false)
	)
	sp.value_changed.connect(func(v: float) -> void:
		if _syncing_ui:
			return
		var prev_s := _syncing_ui
		_syncing_ui = true
		if not is_equal_approx(sl.value, v):
			sl.value = v
		_syncing_ui = prev_s
		_commit_eclss_controls_from_widgets(false)
	)
	return {"slider": sl, "spin": sp}


# ==============================================================================
# Catalog-Driven Population Helpers
# ==============================================================================

func _populate_catalog_driven_panels() -> void:
	if sim == null:
		return
	_populate_build_catalog_bar()
	_populate_satellite_lists()
	_populate_gig_list()
	_rebuild_workshop_slots()
	_populate_bio_labs_catalogs()


func _populate_bio_labs_catalogs() -> void:
	if sim == null:
		return
	if _regen_adapter_opt != null:
		_regen_adapter_opt.clear()
		_regen_adapter_ids = sim.bio_labs.get_regen_adapter_ids()
		var cur_ad := str(sim.bio_labs.regen.get("selected_adapter", "cellgemma"))
		var sel_idx := 0
		for i in range(_regen_adapter_ids.size()):
			var aid := _regen_adapter_ids[i]
			_regen_adapter_opt.add_item("%s [dry-run metadata]" % aid)
			if aid == cur_ad:
				sel_idx = i
		if _regen_adapter_opt.item_count > 0:
			_regen_adapter_opt.select(sel_idx)

	if _diaper_concept_opt != null:
		_diaper_concept_opt.clear()
		_diaper_concept_ids = sim.bio_labs.get_diaper_concept_ids()
		var cur_c := str(sim.bio_labs.diaper.get("selected_concept", "M01_gantry"))
		var c_idx := 0
		for i in range(_diaper_concept_ids.size()):
			var cid := _diaper_concept_ids[i]
			_diaper_concept_opt.add_item(cid)
			if cid == cur_c:
				c_idx = i
		if _diaper_concept_opt.item_count > 0:
			_diaper_concept_opt.select(c_idx)


func _populate_build_catalog_bar() -> void:
	var row := _build_bar.find_child("BuildCatalogRow", true, false) as HBoxContainer
	if row == null or sim == null:
		return
	for ch in row.get_children():
		row.remove_child(ch)
		ch.queue_free()
	_build_item_buttons.clear()

	var cat := sim.layout.get_buildables_catalog()
	var ids: Array[String] = []
	for k in cat.keys():
		ids.append(str(k))
	ids.sort()

	for bid in ids:
		var spec: Dictionary = cat[bid]
		var lvls: Array = spec.get("allowed_levels", [])
		var lvl_tag := "BOTH" if lvls.size() >= 2 else ("SURF" if lvls.has("surface") else "UG")
		var short_name := bid.replace("_", " ").capitalize()
		var btn := Button.new()
		btn.name = "BuildItem_%s" % bid
		btn.text = "%s ($%.0f · %s)" % [short_name, float(spec.get("unit_cost_usd", 0.0)), lvl_tag]
		_configure_non_modal_button(btn)
		btn.pressed.connect(func() -> void:
			if build_mode != null:
				build_mode.select_buildable(bid)
				refresh_hud()
		)
		row.add_child(btn)
		_build_item_buttons[bid] = btn


func _populate_satellite_lists() -> void:
	var sat_panel := _modal_panels.get("satellite_desk", null) as Control
	if sat_panel == null or sim == null:
		return

	# 1. Freelance Contracts
	var fc_box := sat_panel.find_child("FreelanceList", true, false) as VBoxContainer
	if fc_box != null:
		for ch in fc_box.get_children():
			fc_box.remove_child(ch)
			ch.queue_free()
		var fc_cat := sim.economy.get_freelance_catalog()
		var f_ids: Array[String] = []
		for k in fc_cat.keys():
			f_ids.append(str(k))
		f_ids.sort()
		for fid in f_ids:
			var spec: Dictionary = fc_cat[fid]
			var card := PanelContainer.new()
			card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
			fc_box.add_child(card)
			var hb := HBoxContainer.new()
			hb.add_theme_constant_override("separation", 8)
			card.add_child(hb)

			var info := Label.new()
			info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			info.text = "%s\nPayout: +$%.0f  |  Time: %.1fh  |  [%s]" % [
				str(spec.get("title", fid)),
				float(spec.get("reward_usd", 0.0)),
				float(spec.get("hours_required", 1.0)),
				str(spec.get("provenance", "open_reference_estimate")),
			]
			hb.add_child(info)

			var cbtn := Button.new()
			cbtn.name = "CompleteContract_%s" % fid
			cbtn.text = "Complete Contract"
			_style_chip_button(cbtn, COL_EMERALD, false)
			cbtn.pressed.connect(complete_freelance_contract.bind(fid))
			hb.add_child(cbtn)

	# 2. Supply Orders
	var sup_box := sat_panel.find_child("SupplyList", true, false) as VBoxContainer
	if sup_box != null:
		for ch in sup_box.get_children():
			if ch == _sat_storm_banner or ch == _sat_pending_box or (ch is Label and (ch as Label).text == "Pending Deliveries:"):
				continue
			sup_box.remove_child(ch)
			ch.queue_free()
		_sat_consumable_stock_labels.clear()
		_sat_consumable_eta_labels.clear()

		var cons_cat := sim.economy.get_consumable_catalog()
		var c_ids: Array[String] = []
		for k in cons_cat.keys():
			c_ids.append(str(k))
		c_ids.sort()
		for cid in c_ids:
			var spec: Dictionary = cons_cat[cid]
			var card := PanelContainer.new()
			card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
			sup_box.add_child(card)
			var hb := HBoxContainer.new()
			hb.add_theme_constant_override("separation", 8)
			card.add_child(hb)

			var info := Label.new()
			info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			info.text = "%s ($%.0f / %s of %.0f)\n[%s]" % [
				str(spec.get("name", cid)),
				float(spec.get("unit_cost_usd", 0.0)),
				str(spec.get("unit_label", "unit")),
				float(spec.get("pack_units", 1.0)),
				str(spec.get("provenance", "")),
			]
			hb.add_child(info)

			var stock_lbl := Label.new()
			stock_lbl.custom_minimum_size = Vector2(96.0, 0.0)
			stock_lbl.add_theme_color_override("font_color", COL_CYAN)
			hb.add_child(stock_lbl)
			_sat_consumable_stock_labels[cid] = stock_lbl

			var eta_lbl := Label.new()
			eta_lbl.custom_minimum_size = Vector2(72.0, 0.0)
			eta_lbl.add_theme_color_override("font_color", COL_MUTED)
			hb.add_child(eta_lbl)
			_sat_consumable_eta_labels[cid] = eta_lbl

			var obtn := Button.new()
			obtn.name = "OrderSupply_%s" % cid
			obtn.text = "Order x1"
			obtn.pressed.connect(order_supply.bind(cid, 1))
			hb.add_child(obtn)

	# 3. Research Milestones
	var ms_box := sat_panel.find_child("MilestoneList", true, false) as VBoxContainer
	if ms_box != null:
		for ch in ms_box.get_children():
			ms_box.remove_child(ch)
			ch.queue_free()
		_sat_milestone_buttons.clear()
		_sat_milestone_status_labels.clear()

		var ms_cat := sim.economy.get_milestone_catalog()
		var m_ids: Array[String] = []
		for k in ms_cat.keys():
			m_ids.append(str(k))
		m_ids.sort()
		for mid in m_ids:
			var spec: Dictionary = ms_cat[mid]
			var card := PanelContainer.new()
			card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
			ms_box.add_child(card)
			var hb := HBoxContainer.new()
			hb.add_theme_constant_override("separation", 8)
			card.add_child(hb)

			var info := Label.new()
			info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			info.text = "%s\n%s\nCost: %.0f RP, %.0f Reagent Kits  |  -$%.0f/mo burn  |  +%.0f%% autonomy  |  [%s]" % [
				str(spec.get("title", mid)),
				str(spec.get("description", "")),
				float(spec.get("research_points_cost", 0.0)),
				float(spec.get("reagent_kits_cost", 0.0)),
				float(spec.get("monthly_burn_reduction_usd", 0.0)),
				float(spec.get("autonomy_bonus_pct", 0.0)),
				str(spec.get("provenance", "")),
			]
			hb.add_child(info)

			var slbl := Label.new()
			slbl.custom_minimum_size = Vector2(64.0, 0.0)
			hb.add_child(slbl)
			_sat_milestone_status_labels[mid] = slbl

			var mbtn := Button.new()
			mbtn.name = "UnlockMilestone_%s" % mid
			mbtn.text = "Unlock Milestone"
			_style_chip_button(mbtn, COL_CYAN, false)
			mbtn.pressed.connect(unlock_research_milestone.bind(mid))
			hb.add_child(mbtn)
			_sat_milestone_buttons[mid] = mbtn


func _populate_gig_list() -> void:
	var gig_panel := _modal_panels.get("gig", null) as Control
	if gig_panel == null or sim == null:
		return
	var gig_list := gig_panel.find_child("GigList", true, false) as VBoxContainer
	if gig_list == null:
		return
	for ch in gig_list.get_children():
		gig_list.remove_child(ch)
		ch.queue_free()

	var gig_cat := sim.economy.get_gig_catalog()
	var g_ids: Array[String] = []
	for k in gig_cat.keys():
		g_ids.append(str(k))
	g_ids.sort()

	for gid in g_ids:
		var spec: Dictionary = gig_cat[gid]
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
		gig_list.add_child(card)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 8)
		card.add_child(hb)

		var info := Label.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		info.text = "%s\nPayout: +$%.0f  |  Duration: %.1fh  |  Stealth Risk: +%.0f%%  |  [%s]" % [
			str(spec.get("title", gid)),
			float(spec.get("reward_usd", 0.0)),
			float(spec.get("hours_required", 1.0)),
			float(spec.get("stealth_risk_delta_pct", 10.0)),
			str(spec.get("provenance", "")),
		]
		hb.add_child(info)

		var gbtn := Button.new()
		gbtn.name = "RunGig_%s" % gid
		gbtn.text = "Sneak Out for Gig"
		_style_chip_button(gbtn, COL_AMBER, false)
		gbtn.pressed.connect(run_surface_gig.bind(gid))
		hb.add_child(gbtn)


func _rebuild_workshop_slots() -> void:
	if sim == null:
		return
	var r := sim.robots.get_robot(_selected_workshop_robot)
	if r.is_empty():
		return
	var installed: Dictionary = r.get("installed_parts", {})
	var part_cat := sim.robots.get_part_catalog()
	_ws_slot_part_ids.clear()

	for slot in RobotFleetSim.PART_SLOTS:
		var opt := _ws_slot_options.get(slot, null) as OptionButton
		if opt == null:
			continue
		opt.clear()
		var parts := sim.robots.get_parts_for_slot(slot)
		var ids_for_slot: Array[String] = []
		var installed_id := str(installed.get(slot, ""))
		var cur_spec: Dictionary = part_cat.get(installed_id, {})
		var cur_mass := float(cur_spec.get("mass_kg", 0.0))
		var cur_power := float(cur_spec.get("power_kw", 0.0))
		var select_idx := 0

		for i in range(parts.size()):
			var p: Dictionary = parts[i]
			var pid := str(p.get("id", ""))
			ids_for_slot.append(pid)
			var spares := int(sim.robots.spare_parts.get(pid, 0))
			var cost_tag := "INSTALLED ($0)" if pid == installed_id else ("SPARE x%d ($0)" % spares if spares > 0 else "$%.0f" % float(p.get("unit_cost_usd", 0.0)))
			var d_mass := float(p.get("mass_kg", 0.0)) - cur_mass
			var d_pwr := float(p.get("power_kw", 0.0)) - cur_power
			var bat_bonus := float(p.get("battery_wh_bonus", 0.0))
			var bat_str := (" | +%.0fWh" % bat_bonus) if bat_bonus > 0.0 else ""
			var sk_arr: Array = p.get("skills_unlocked", [])
			var sk_str := (" (%s)" % ", ".join(PackedStringArray(sk_arr))) if not sk_arr.is_empty() else ""
			var prov := str(p.get("provenance", "open_reference_estimate"))
			var label := "%s (%s | dMass %+.1f kg | dPwr %+.2f kW%s)%s [%s]" % [
				str(p.get("name", pid)),
				cost_tag,
				d_mass,
				d_pwr,
				bat_str,
				sk_str,
				prov,
			]
			opt.add_item(label)
			if pid == installed_id:
				select_idx = i
		opt.select(select_idx)
		_ws_slot_part_ids[slot] = ids_for_slot


func _sync_grow_controls_from_sim() -> void:
	if sim == null or _grow_temp_spin == null:
		return
	_syncing_ui = true
	var h := sim.hydro
	_grow_temp_spin.value = h.target_temp_c
	_grow_temp_slider.value = h.target_temp_c
	_grow_rh_spin.value = h.target_rh_pct
	_grow_rh_slider.value = h.target_rh_pct
	_grow_ppfd_spin.value = h.ppfd_umol
	_grow_ppfd_slider.value = h.ppfd_umol
	_grow_ec_spin.value = h.salt_ec_ms
	_grow_ec_slider.value = h.salt_ec_ms
	_grow_irrig_spin.value = h.irrigation_l_per_h
	_grow_irrig_slider.value = h.irrigation_l_per_h
	_grow_photo_spin.value = h.photoperiod_h
	_grow_co2_spin.value = h.co2_ppm
	_grow_dehum_check.button_pressed = h.dehumidifier_on
	_grow_breaker_bypass_check.button_pressed = h.breaker_override_bypass
	_syncing_ui = false


func _sync_bio_labs_controls_from_sim() -> void:
	if sim == null or _bp_press_spin == null:
		return
	var prev_sync := _syncing_ui
	_syncing_ui = true
	var bp: Dictionary = sim.bio_labs.bioprinting
	_bp_press_spin.value = float(bp.get("nozzle_pressure_kpa", 65.0))
	_bp_press_slider.value = _bp_press_spin.value
	_bp_temp_spin.value = float(bp.get("printhead_temp_c", 37.0))
	_bp_temp_slider.value = _bp_temp_spin.value
	_bp_uv_spin.value = float(bp.get("uv_crosslink_mw_cm2", 18.0))
	_bp_uv_slider.value = _bp_uv_spin.value
	if _bp_hood_chk != null:
		_bp_hood_chk.button_pressed = bool(bp.get("sterile_hood_on", true))

	var rg: Dictionary = sim.bio_labs.regen
	if _regen_adapter_opt != null and not _regen_adapter_ids.is_empty():
		var ad_idx := _regen_adapter_ids.find(str(rg.get("selected_adapter", "cellgemma")))
		if ad_idx >= 0:
			_regen_adapter_opt.select(ad_idx)
	if _regen_temp_spin != null:
		_regen_temp_spin.value = float(rg.get("incubator_temp_c", 37.0))
		_regen_temp_slider.value = _regen_temp_spin.value
	if _regen_co2_spin != null:
		_regen_co2_spin.value = float(rg.get("incubator_co2_pct", 5.0))
		_regen_co2_slider.value = _regen_co2_spin.value

	var wb: Dictionary = sim.bio_labs.womb
	if _womb_red_chk != null:
		_womb_red_chk.button_pressed = bool(wb.get("redundancy_enabled", true))
	if _womb_thresh_spin != null:
		_womb_thresh_spin.value = float(wb.get("failover_threshold_v", 0.85))
		_womb_thresh_slider.value = _womb_thresh_spin.value
	if _womb_hyst_spin != null:
		_womb_hyst_spin.value = float(wb.get("hysteresis_band", 0.05))
		_womb_hyst_slider.value = _womb_hyst_spin.value
	if _womb_temp_spin != null:
		_womb_temp_spin.value = float(wb.get("perfusate_temp_c", 37.0))
		_womb_temp_slider.value = _womb_temp_spin.value

	var dp: Dictionary = sim.bio_labs.diaper
	if _diaper_concept_opt != null and not _diaper_concept_ids.is_empty():
		var c_idx := _diaper_concept_ids.find(str(dp.get("selected_concept", "M01_gantry")))
		if c_idx >= 0:
			_diaper_concept_opt.select(c_idx)
	if _diaper_force_spin != null:
		_diaper_force_spin.value = float(dp.get("actuator_force_n", 18.0))
		_diaper_force_slider.value = _diaper_force_spin.value
	if _diaper_dryer_spin != null:
		_diaper_dryer_spin.value = float(dp.get("dryer_temp_c", 38.0))
		_diaper_dryer_slider.value = _diaper_dryer_spin.value
	if _diaper_cal_chk != null:
		_diaper_cal_chk.button_pressed = bool(dp.get("sensors_calibrated", true))
	_syncing_ui = prev_sync


func _sync_kitchen_controls_from_sim() -> void:
	if sim == null or _kitchen_fridge_chk == null:
		return
	var prev_sync := _syncing_ui
	_syncing_ui = true
	_kitchen_fridge_chk.button_pressed = sim.kitchen.fridge_enabled
	_kitchen_fridge_chk.text = "Fridge ON" if sim.kitchen.fridge_enabled else "Fridge OFF"
	_syncing_ui = prev_sync


func _sync_activities_controls_from_sim() -> void:
	if sim == null:
		return
	var prev_sync := _syncing_ui
	_syncing_ui = true
	if _animal_shelter_chk != null:
		_animal_shelter_chk.button_pressed = sim.recreation.is_pen_sheltered()
	if _gym_load_spin != null:
		_gym_load_spin.value = float(sim.recreation.gym.get("barbell_load_kg", 60.0))
		if _gym_load_slider != null:
			_gym_load_slider.value = _gym_load_spin.value
	_syncing_ui = prev_sync


static func _is_spinbox_focused(sb: SpinBox) -> bool:
	if sb == null:
		return false
	if sb.has_focus():
		return true
	var le := sb.get_line_edit()
	return le != null and le.has_focus()


static func _set_spinbox_value_and_text(sb: SpinBox, val: float) -> void:
	if sb == null:
		return
	sb.value = val
	var le := sb.get_line_edit()
	if le != null:
		le.text = str(sb.value)


func sync_soft_contact_controls_from_sim(force_overwrite: bool = false) -> void:
	if sim == null or sim.soft_contact == null:
		return
	var sc := sim.soft_contact
	var prev_sync := _syncing_ui
	_syncing_ui = true
	if _sc_force_spin != null and (force_overwrite or not _is_spinbox_focused(_sc_force_spin)):
		_set_spinbox_value_and_text(_sc_force_spin, sc.target_force_n)
		if _sc_force_slider != null:
			_sc_force_slider.value = sc.target_force_n
	if _sc_speed_spin != null and (force_overwrite or not _is_spinbox_focused(_sc_speed_spin)):
		_set_spinbox_value_and_text(_sc_speed_spin, sc.actuator_speed)
		if _sc_speed_slider != null:
			_sc_speed_slider.value = sc.actuator_speed
	if _sc_compliance_spin != null and (force_overwrite or not _is_spinbox_focused(_sc_compliance_spin)):
		_set_spinbox_value_and_text(_sc_compliance_spin, sc.pad_compliance)
		if _sc_compliance_slider != null:
			_sc_compliance_slider.value = sc.pad_compliance
	_syncing_ui = prev_sync


func _sync_sidecar_controls_from_sim(force_overwrite: bool = false) -> void:
	if sim == null or sim.soft_contact == null:
		return
	var url_val := sim.soft_contact.sidecar_url
	if _sc_sidecar_url_input != null and (force_overwrite or not _sc_sidecar_url_input.has_focus()):
		_sc_sidecar_url_input.text = url_val
	if _sc_sidecar_status_label != null:
		_sc_sidecar_status_label.text = "MuJoCo Sidecar: %s (optional desktop loopback; Web uses WASM worker)." % url_val
		_sc_sidecar_status_label.add_theme_color_override("font_color", COL_MUTED)


func _stop_soft_contact_play_if_running() -> void:
	if sim == null or sim.soft_contact == null or not sim.soft_contact.running:
		return
	if main_ref != null and main_ref.has_method("set_soft_contact_running"):
		main_ref.call("set_soft_contact_running", false)
	else:
		sim.soft_contact.running = false


func _commit_soft_contact_command_from_widgets(apply_spinboxes: bool) -> Dictionary:
	if sim == null or sim.soft_contact == null:
		return {"ok": false, "error": "soft_contact_unavailable"}
	if apply_spinboxes:
		var prev_sync := _syncing_ui
		_syncing_ui = true
		for sb in [_sc_force_spin, _sc_speed_spin, _sc_compliance_spin]:
			if sb != null:
				(sb as SpinBox).apply()
		if _sc_force_slider != null and _sc_force_spin != null:
			_sc_force_slider.value = _sc_force_spin.value
		if _sc_speed_slider != null and _sc_speed_spin != null:
			_sc_speed_slider.value = _sc_speed_spin.value
		if _sc_compliance_slider != null and _sc_compliance_spin != null:
			_sc_compliance_slider.value = _sc_compliance_spin.value
		_syncing_ui = prev_sync
	var force_n := _sc_force_spin.value if _sc_force_spin != null else sim.soft_contact.target_force_n
	var speed_v := _sc_speed_spin.value if _sc_speed_spin != null else sim.soft_contact.actuator_speed
	var comp_v := _sc_compliance_spin.value if _sc_compliance_spin != null else sim.soft_contact.pad_compliance
	if main_ref != null and main_ref.has_method("set_soft_contact_command"):
		return main_ref.call("set_soft_contact_command", force_n, speed_v, comp_v)
	if mujoco_bridge != null:
		return mujoco_bridge.set_command(force_n, speed_v, comp_v)
	return sim.soft_contact.set_command(force_n, speed_v, comp_v)


func sync_biome_controls_from_sim(force_overwrite: bool = false) -> void:
	if sim == null or sim.offworld_eclss == null:
		return
	var ec := sim.offworld_eclss
	var prev_sync := _syncing_ui
	_syncing_ui = true
	if _eclss_o2_spin != null and (force_overwrite or not _is_spinbox_focused(_eclss_o2_spin)):
		_set_spinbox_value_and_text(_eclss_o2_spin, ec.target_o2_recovery_pct)
		if _eclss_o2_slider != null:
			_eclss_o2_slider.value = ec.target_o2_recovery_pct
	if _eclss_fission_spin != null and (force_overwrite or not _is_spinbox_focused(_eclss_fission_spin)):
		_set_spinbox_value_and_text(_eclss_fission_spin, ec.fission_target_kwe)
		if _eclss_fission_slider != null:
			_eclss_fission_slider.value = ec.fission_target_kwe
	if _eclss_radiator_spin != null and (force_overwrite or not _is_spinbox_focused(_eclss_radiator_spin)):
		_set_spinbox_value_and_text(_eclss_radiator_spin, ec.radiator_area_m2)
		if _eclss_radiator_slider != null:
			_eclss_radiator_slider.value = ec.radiator_area_m2
	if _eclss_scrubber_spin != null and (force_overwrite or not _is_spinbox_focused(_eclss_scrubber_spin)):
		_set_spinbox_value_and_text(_eclss_scrubber_spin, ec.co2_scrubber_power_kw)
		if _eclss_scrubber_slider != null:
			_eclss_scrubber_slider.value = ec.co2_scrubber_power_kw
	_syncing_ui = prev_sync


func _commit_eclss_controls_from_widgets(apply_spinboxes: bool) -> Dictionary:
	if sim == null or sim.offworld_eclss == null:
		return {"ok": false, "error": "eclss_unavailable"}
	if apply_spinboxes:
		var prev_sync := _syncing_ui
		_syncing_ui = true
		for sb in [_eclss_o2_spin, _eclss_fission_spin, _eclss_radiator_spin, _eclss_scrubber_spin]:
			if sb != null:
				(sb as SpinBox).apply()
		if _eclss_o2_slider != null and _eclss_o2_spin != null:
			_eclss_o2_slider.value = _eclss_o2_spin.value
		if _eclss_fission_slider != null and _eclss_fission_spin != null:
			_eclss_fission_slider.value = _eclss_fission_spin.value
		if _eclss_radiator_slider != null and _eclss_radiator_spin != null:
			_eclss_radiator_slider.value = _eclss_radiator_spin.value
		if _eclss_scrubber_slider != null and _eclss_scrubber_spin != null:
			_eclss_scrubber_slider.value = _eclss_scrubber_spin.value
		_syncing_ui = prev_sync

	var payload := {
		"target_o2_recovery_pct": _eclss_o2_spin.value if _eclss_o2_spin != null else sim.offworld_eclss.target_o2_recovery_pct,
		"fission_target_kwe": _eclss_fission_spin.value if _eclss_fission_spin != null else sim.offworld_eclss.fission_target_kwe,
		"radiator_area_m2": _eclss_radiator_spin.value if _eclss_radiator_spin != null else sim.offworld_eclss.radiator_area_m2,
		"co2_scrubber_power_kw": _eclss_scrubber_spin.value if _eclss_scrubber_spin != null else sim.offworld_eclss.co2_scrubber_power_kw,
	}
	if main_ref != null and main_ref.has_method("set_eclss_controls"):
		return main_ref.call("set_eclss_controls", payload)
	return sim.offworld_eclss.set_controls(payload)


func _detect_mobile_controls() -> void:
	var is_touch := (
		OS.has_feature("mobile")
		or OS.has_feature("ios")
		or OS.has_feature("android")
		or OS.has_feature("web_ios")
		or OS.has_feature("web_android")
		or DisplayServer.is_touchscreen_available()
	)
	_mobile_auto_enabled = is_touch
	if not _mobile_override_active and _mobile_touch_hud != null:
		_mobile_touch_hud.visible = _mobile_auto_enabled and active_panel.is_empty()
	apply_responsive_mobile_layout()


# ==============================================================================
# UI Signal Handlers
# ==============================================================================

func _on_speed_button_pressed(speed_key: String) -> void:
	if sim == null:
		return
	if speed_key == "pause":
		sim.clock.toggle_pause()
	else:
		sim.clock.set_speed(float(speed_key))
	state_mutated.emit()
	refresh_hud()


func _on_fast_forward_pressed(hours: float, stop_on_event: bool) -> void:
	if sim == null:
		return
	var res: Dictionary
	if main_ref != null and main_ref.has_method("fast_forward_hours"):
		res = main_ref.call("fast_forward_hours", hours, stop_on_event)
	else:
		res = sim.fast_forward(hours, stop_on_event)
	if bool(res.get("interrupted", false)):
		show_toast("Fast-forward paused at +%.1fh due to RED hazard: %s" % [
			float(res.get("elapsed_hours", 0.0)),
			str(res.get("interrupt_reason", "critical hazard")),
		], true)
	else:
		show_toast("Fast-forwarded +%.1fh." % float(res.get("elapsed_hours", hours)), false)
	state_mutated.emit()
	refresh_hud()


func _on_weather_selected(index: int) -> void:
	if _weather_option != null:
		_weather_option.release_focus()
	if _syncing_ui or sim == null:
		return
	if index < 0 or index >= WEATHER_OPTION_ITEMS.size():
		return
	var witem: Dictionary = WEATHER_OPTION_ITEMS[index]
	var wkind := str(witem.get("kind", "regime"))
	var wid := str(witem.get("id", "clear"))
	if wkind == "sequence":
		var started := false
		if main_ref != null and main_ref.has_method("start_weather_sequence"):
			started = bool(main_ref.call("start_weather_sequence", wid))
		else:
			started = sim.start_weather_sequence(wid)
		if started:
			show_toast("Started weather sequence: %s." % str(witem.get("label", wid)), false)
	else:
		if main_ref != null and main_ref.has_method("set_weather_regime"):
			main_ref.call("set_weather_regime", wid)
		else:
			sim.set_weather_regime(wid)
	state_mutated.emit()
	refresh_hud()


# --- M2 Voice / Keyboard & Provider Signal Handlers ---

func _on_voice_keyboard_only_pressed() -> void:
	if voice_bridge == null:
		return
	voice_bridge.set_keyboard_only_mode()
	sync_voice_controls_from_bridge()
	state_mutated.emit()


func _on_voice_stt_toggled(pressed: bool) -> void:
	if _syncing_ui or voice_bridge == null:
		return
	voice_bridge.set_stt_enabled(pressed)
	sync_voice_controls_from_bridge()
	state_mutated.emit()


func _on_voice_mic_pressed() -> void:
	if voice_bridge == null or not voice_bridge.stt_enabled:
		return
	if voice_bridge.is_listening:
		voice_bridge.stop_listening()
	else:
		voice_bridge.start_listening()
	sync_voice_controls_from_bridge()


func _on_voice_tts_toggled(pressed: bool) -> void:
	if _syncing_ui or voice_bridge == null:
		return
	voice_bridge.set_tts_enabled(pressed)
	sync_voice_controls_from_bridge()
	state_mutated.emit()


func _on_voice_stop_audio_pressed() -> void:
	if voice_bridge == null:
		return
	voice_bridge.stop_speaking()
	sync_voice_controls_from_bridge()


func _on_voice_rate_selected(index: int) -> void:
	if _syncing_ui or voice_bridge == null:
		return
	if index < 0 or index >= TTS_RATE_PRESETS.size():
		return
	voice_bridge.set_tts_rate(TTS_RATE_PRESETS[index])
	sync_voice_controls_from_bridge()
	state_mutated.emit()


func _on_chat_provider_selected(mode_id: String) -> void:
	var res: Dictionary = {"ok": false, "reason": "dialogue_bridge_unavailable"}
	if main_ref != null and main_ref.has_method("set_dialogue_provider"):
		res = main_ref.call("set_dialogue_provider", mode_id)
	elif dialogue_bridge != null:
		res = dialogue_bridge.set_provider_mode(mode_id)
	elif voice_bridge != null:
		res = voice_bridge.set_provider_mode(mode_id)

	if bool(res.get("ok", false)):
		sync_provider_controls_from_bridge(true)
		show_toast(_format_provider_pill_text(), false)
		state_mutated.emit()
	else:
		show_toast("Provider switch failed: %s." % str(res.get("reason", "error")), true)
	refresh_hud()


func _on_apply_provider_pressed() -> void:
	if _provider_mode_opt == null or _provider_url_input == null:
		return
	var mode_id := _option_index_to_provider_mode(_provider_mode_opt.selected)
	var url_txt := _provider_url_input.text.strip_edges()
	var model_txt := _provider_model_input.text.strip_edges() if _provider_model_input != null else ""
	var res: Dictionary = {"ok": false, "reason": "dialogue_bridge_unavailable"}
	if main_ref != null and main_ref.has_method("set_dialogue_provider"):
		res = main_ref.call("set_dialogue_provider", mode_id, url_txt if mode_id == "local_loopback_llm" else "")
	elif dialogue_bridge != null:
		if mode_id == "local_loopback_llm" and not VoiceBridge.is_loopback_url(url_txt):
			res = {"ok": false, "reason": "loopback_only_enforced"}
		else:
			if mode_id == "local_loopback_llm":
				dialogue_bridge.set_local_endpoint_url(url_txt)
			res = dialogue_bridge.set_provider_mode(mode_id)
	elif voice_bridge != null:
		res = voice_bridge.set_provider_mode(mode_id, url_txt if mode_id == "local_loopback_llm" else "")

	if bool(res.get("ok", false)):
		var model_err := ""
		if not model_txt.is_empty() and model_txt != _get_active_llm_model():
			var model_res: Dictionary = {"ok": false, "reason": "dialogue_bridge_unavailable"}
			if main_ref != null and main_ref.has_method("set_llm_model"):
				model_res = main_ref.call("set_llm_model", model_txt)
			elif dialogue_bridge != null:
				model_res = dialogue_bridge.set_llm_model(model_txt)
			elif voice_bridge != null:
				model_res = voice_bridge.set_llm_model(model_txt)
			if not bool(model_res.get("ok", false)):
				model_err = "Provider applied, but LLM model rejected (%s): LLM model name must contain printable ASCII." % str(model_res.get("reason", "invalid_llm_model"))
		sync_provider_controls_from_bridge(true)
		if not model_err.is_empty():
			if _provider_status_label != null:
				_provider_status_label.text = model_err
				_provider_status_label.add_theme_color_override("font_color", COL_RED)
			show_toast(model_err, true)
			state_mutated.emit()
			return
		var ok_msg := _format_provider_status_text()
		if _provider_status_label != null:
			_provider_status_label.text = ok_msg
			_provider_status_label.add_theme_color_override("font_color", COL_EMERALD)
		show_toast(ok_msg, false)
		state_mutated.emit()
	else:
		var err_msg := "Rejected (%s): loopback-only URL enforced (127.0.0.1, localhost, or [::1])." % str(res.get("reason", "loopback_only_enforced"))
		if _provider_status_label != null:
			_provider_status_label.text = err_msg
			_provider_status_label.add_theme_color_override("font_color", COL_RED)
		show_toast(err_msg, true)


func _on_apply_llm_model_pressed() -> void:
	if _provider_model_input == null:
		return
	var model_txt := _provider_model_input.text.strip_edges()
	var res: Dictionary = {"ok": false, "reason": "dialogue_bridge_unavailable"}
	if main_ref != null and main_ref.has_method("set_llm_model"):
		res = main_ref.call("set_llm_model", model_txt)
	elif dialogue_bridge != null:
		res = dialogue_bridge.set_llm_model(model_txt)
	elif voice_bridge != null:
		res = voice_bridge.set_llm_model(model_txt)

	if bool(res.get("ok", false)):
		sync_provider_controls_from_bridge(true)
		var ok_msg := "LLM model set to %s." % _get_active_llm_model()
		if _provider_status_label != null:
			_provider_status_label.text = _format_provider_status_text()
			_provider_status_label.add_theme_color_override("font_color", COL_EMERALD)
		show_toast(ok_msg, false)
		state_mutated.emit()
	else:
		var err_msg := "Rejected (%s): LLM model name must contain printable ASCII." % str(res.get("reason", "invalid_llm_model"))
		if _provider_status_label != null:
			_provider_status_label.text = err_msg
			_provider_status_label.add_theme_color_override("font_color", COL_RED)
		show_toast(err_msg, true)


func _on_dialogue_response_ready(robot_id: String, result: Dictionary) -> void:
	if sim == null or bool(result.get("ignored", false)):
		return
	var rid := robot_id.strip_edges()
	if rid.is_empty():
		rid = _selected_chat_robot
	var r := sim.robots.get_robot(rid)
	var r_name := str(r.get("name", rid)) if not r.is_empty() else rid
	var user_text := str(result.get("user_text", "")).strip_edges()
	var source := str(result.get("source", "keyboard"))
	var reply_text := str(result.get("reply", ""))
	var tool_called := str(result.get("tool_called", ""))
	var provider_used := str(result.get("provider_used", ""))

	if not user_text.is_empty():
		var sender_prefix := "You (Voice) -> %s" % r_name if source == "stt" else "You -> %s" % r_name
		chat_log.append({
			"robot_id": rid,
			"sender": sender_prefix,
			"text": user_text,
			"tool_called": "",
			"provider_used": "",
			"timestamp_h": sim.clock.sim_hours,
		})

	chat_log.append({
		"robot_id": rid,
		"sender": r_name,
		"text": reply_text,
		"tool_called": tool_called,
		"provider_used": provider_used,
		"timestamp_h": sim.clock.sim_hours,
	})
	if chat_log.size() > 80:
		chat_log = chat_log.slice(chat_log.size() - 80)
	_chat_log_version += 1

	_refresh_chat_drawer()
	sync_voice_controls_from_bridge()
	state_mutated.emit()


func _on_dialogue_provider_state_changed(_state: Dictionary) -> void:
	_refresh_chat_provider_controls()
	_refresh_provider_status_label()


func _on_voice_settings_changed(_settings: Dictionary) -> void:
	sync_voice_controls_from_bridge()


func _on_voice_stt_state_changed(_listening: bool, _status_text: String) -> void:
	sync_voice_controls_from_bridge()


func _on_voice_stt_interim_received(text: String) -> void:
	var preview := "Hearing: %s..." % text.strip_edges()
	for s_lbl in [_voice_status_label, _settings_voice_status_label]:
		if s_lbl != null:
			s_lbl.text = preview
			s_lbl.add_theme_color_override("font_color", COL_AMBER)


func _on_voice_stt_final_received(transcript: String) -> void:
	# Single-owner guard: when DialogueBridge is bound, DialogueBridge owns stt_final_received
	# and emits response_ready -> _on_dialogue_response_ready (preventing double-submission & double-TTS!).
	if dialogue_bridge != null and is_instance_valid(dialogue_bridge):
		sync_voice_controls_from_bridge()
		return
	var clean := transcript.strip_edges()
	if clean.is_empty():
		return
	submit_chat_message(_selected_chat_robot, clean, "stt")
	sync_voice_controls_from_bridge()


func _on_voice_tts_state_changed(_speaking: bool, _text: String) -> void:
	sync_voice_controls_from_bridge()


# --- M2 BioLabs / Kitchen / Activities Signal Handlers ---

func _on_bioprint_apply_pressed() -> void:
	if sim == null:
		return
	for sb in [_bp_press_spin, _bp_temp_spin, _bp_uv_spin]:
		if sb != null:
			(sb as SpinBox).apply()
	apply_bioprint_controls(
		_bp_press_spin.value,
		_bp_temp_spin.value,
		_bp_uv_spin.value,
		_bp_hood_chk.button_pressed
	)


func _on_regen_apply_pressed() -> void:
	if sim == null:
		return
	for sb in [_regen_temp_spin, _regen_co2_spin]:
		if sb != null:
			(sb as SpinBox).apply()
	var adapter_id := str(sim.bio_labs.regen.get("selected_adapter", "cellgemma"))
	if _regen_adapter_opt != null and not _regen_adapter_ids.is_empty():
		var idx := clampi(_regen_adapter_opt.selected, 0, _regen_adapter_ids.size() - 1)
		adapter_id = _regen_adapter_ids[idx]
	apply_regen_controls(adapter_id, _regen_temp_spin.value, _regen_co2_spin.value)


func _on_womb_apply_pressed() -> void:
	if sim == null:
		return
	for sb in [_womb_thresh_spin, _womb_hyst_spin, _womb_temp_spin]:
		if sb != null:
			(sb as SpinBox).apply()
	apply_womb_controls(
		_womb_red_chk.button_pressed,
		_womb_thresh_spin.value,
		_womb_hyst_spin.value,
		_womb_temp_spin.value
	)


func _apply_diaper_inputs_to_sim() -> void:
	if sim == null:
		return
	for sb in [_diaper_force_spin, _diaper_dryer_spin]:
		if sb != null:
			(sb as SpinBox).apply()
	var concept_id := str(sim.bio_labs.diaper.get("selected_concept", "M01_gantry"))
	if _diaper_concept_opt != null and not _diaper_concept_ids.is_empty():
		var idx := clampi(_diaper_concept_opt.selected, 0, _diaper_concept_ids.size() - 1)
		concept_id = _diaper_concept_ids[idx]
	sim.bio_labs.set_diaper_controls(
		concept_id,
		_diaper_force_spin.value,
		_diaper_dryer_spin.value,
		_diaper_cal_chk.button_pressed
	)


func _on_diaper_apply_pressed() -> void:
	if sim == null:
		return
	_apply_diaper_inputs_to_sim()
	_sync_bio_labs_controls_from_sim()
	show_toast("Diaper bench set: %s | %.0f N | %.1f C | Cal=%s" % [
		str(sim.bio_labs.diaper["selected_concept"]),
		float(sim.bio_labs.diaper["actuator_force_n"]),
		float(sim.bio_labs.diaper["dryer_temp_c"]),
		"ON" if bool(sim.bio_labs.diaper["sensors_calibrated"]) else "OFF",
	], false)
	state_mutated.emit()
	refresh_hud()


func _on_diaper_run_cycle_pressed() -> void:
	if sim == null:
		return
	_apply_diaper_inputs_to_sim()
	run_diaper_test_cycle()


func _on_kitchen_fridge_toggled(pressed: bool) -> void:
	if _syncing_ui or sim == null:
		return
	set_kitchen_fridge_enabled(pressed)


func _on_animal_shelter_toggled(pressed: bool) -> void:
	if _syncing_ui or sim == null:
		return
	toggle_animal_shelter(pressed)


func _on_sports_kick_pressed() -> void:
	if _sports_power_spin != null:
		_sports_power_spin.apply()
	var pwr := _sports_power_spin.value if _sports_power_spin != null else 10.0
	kick_sports_ball(pwr)


func _on_gym_set_load_pressed() -> void:
	if _gym_load_spin != null:
		_gym_load_spin.apply()
		set_gym_barbell_load(_gym_load_spin.value)


func _on_gym_lift_set_pressed() -> void:
	if _gym_load_spin != null:
		_gym_load_spin.apply()
	if _gym_reps_spin != null:
		_gym_reps_spin.apply()
	var load_kg := _gym_load_spin.value if _gym_load_spin != null else 60.0
	var reps := int(round(_gym_reps_spin.value)) if _gym_reps_spin != null else 5
	perform_gym_lift_set(load_kg, reps)


# --- M3 Visual Assets Tier, MuJoCo Sidecar & Soft-Contact Bench Handlers ---

func _on_visual_tier_selected(tier: String) -> void:
	var res: Dictionary = {"ok": false, "visual_asset_tier": tier, "tier1_loaded_count": 0}
	if main_ref != null and main_ref.has_method("set_visual_asset_tier"):
		res = main_ref.call("set_visual_asset_tier", tier)
	elif sim != null:
		var norm := sim.set_visual_asset_tier(tier)
		res = {"ok": true, "visual_asset_tier": norm, "tier1_loaded_count": 0}
	var active_tier := str(res.get("visual_asset_tier", tier))
	var cnt := int(res.get("tier1_loaded_count", _get_tier1_loaded_count()))
	if active_tier == "tier1":
		show_toast("Visual assets set to Tier-1 PBR GLB (%d instances)." % cnt, false)
	else:
		show_toast("Visual assets set to Tier-0 Blockout (0 PBR instances).", false)
	state_mutated.emit()
	refresh_hud()


func _on_apply_sidecar_url_pressed() -> void:
	if _sc_sidecar_url_input == null:
		return
	var url_txt := _sc_sidecar_url_input.text.strip_edges()
	var res: Dictionary = {"ok": false, "reason": "soft_contact_unavailable"}
	if main_ref != null and main_ref.has_method("set_soft_contact_sidecar_url"):
		res = main_ref.call("set_soft_contact_sidecar_url", url_txt)
	elif mujoco_bridge != null:
		res = mujoco_bridge.set_sidecar_url(url_txt)
	elif sim != null and sim.soft_contact != null:
		res = sim.soft_contact.set_sidecar_url(url_txt)

	if bool(res.get("ok", false)):
		var saved_url := str(res.get("sidecar_url", url_txt))
		if _sc_sidecar_url_input != null:
			_sc_sidecar_url_input.text = saved_url
		var ok_msg := "MuJoCo Sidecar loopback URL saved: %s" % saved_url
		if _sc_sidecar_status_label != null:
			_sc_sidecar_status_label.text = ok_msg
			_sc_sidecar_status_label.add_theme_color_override("font_color", COL_EMERALD)
		show_toast(ok_msg, false)
		state_mutated.emit()
	else:
		var err_msg := "Rejected (%s): loopback-only URL enforced (127.0.0.1, localhost, or [::1])." % str(res.get("reason", "loopback_only_enforced"))
		if _sc_sidecar_status_label != null:
			_sc_sidecar_status_label.text = err_msg
			_sc_sidecar_status_label.add_theme_color_override("font_color", COL_RED)
		show_toast(err_msg, true)


func _on_sc_bench_selected(bench_id: String) -> void:
	var res: Dictionary = {"ok": false}
	if main_ref != null and main_ref.has_method("select_soft_contact_bench"):
		res = main_ref.call("select_soft_contact_bench", bench_id)
	elif mujoco_bridge != null:
		res = mujoco_bridge.activate_bench(bench_id)
	elif sim != null and sim.soft_contact != null:
		res = {"ok": sim.soft_contact.select_bench(bench_id)}
	if bool(res.get("ok", false)):
		sync_soft_contact_controls_from_sim(true)
		show_toast("Loaded soft-contact bench: %s." % bench_id, false)
		state_mutated.emit()
	else:
		show_toast("Unable to select bench: %s." % bench_id, true)
	refresh_hud()


func _humanize_policy_error(raw_err: String) -> Dictionary:
	var code := raw_err.strip_edges().to_lower()
	if code.is_empty():
		return {
			"toast": "Neural policy unavailable for this bench.",
			"detail": "No validated policy bundle is loaded for this bench. Staying on Manual (Baseline).",
		}
	if code.contains("xml_sha256") or code.contains("sha256"):
		return {
			"toast": "Policy checksum mismatch - Manual active.",
			"detail": "Policy checksum does not match this bench model. Re-verify or retrain the policy bundle.",
		}
	if code == "remote_policy_status_absent":
		return {
			"toast": "Backend missing policy status - Manual active.",
			"detail": "Connected MuJoCo backend did not report policy status. Reload the page or update the local sidecar.",
		}
	if code == "crypto_or_validation_error":
		return {
			"toast": "Policy verification failed - Manual active.",
			"detail": "Browser policy verification failed (Web Crypto requires HTTPS or localhost, or bundle failed validation).",
		}
	if code.contains("policy_file_not_found"):
		return {
			"toast": "Policy file not found - Manual active.",
			"detail": "Policy bundle file was not found on disk. Restore soft-contact-policies.json or use Manual (Baseline).",
		}
	if code == "policy_too_large":
		return {
			"toast": "Policy exceeds 128 KiB limit - Manual active.",
			"detail": "Policy bundle exceeds the 128 KiB safety budget and was rejected fail-closed.",
		}
	if code == "invalid_schema" or code == "invalid_json" or code == "forbidden_or_non_ascii_key" or code == "json_depth_exceeded":
		return {
			"toast": "Policy bundle format invalid - Manual active.",
			"detail": "Policy bundle failed strict schema or JSON validation and was rejected fail-closed.",
		}
	if code.contains("action_dim"):
		return {
			"toast": "Policy actuator mismatch - Manual active.",
			"detail": "Policy output dimensions do not match this bench's actuators. Staying on Manual (Baseline).",
		}
	return {
		"toast": "Neural policy unavailable - Manual active.",
		"detail": "Policy validation failed on the active backend; Manual (Baseline) remains active.",
	}


func _on_sc_control_mode_selected(mode: String) -> void:
	var cur_mode := sim.soft_contact.control_mode if (sim != null and sim.soft_contact != null) else ""
	if mode == cur_mode:
		_sc_mode_cache_sig = ""
		refresh_hud()
		return
	var res: Dictionary = {"ok": false}
	if main_ref != null and main_ref.has_method("set_soft_contact_control_mode"):
		res = main_ref.call("set_soft_contact_control_mode", mode)
	elif mujoco_bridge != null:
		res = mujoco_bridge.set_control_mode(mode)
	elif sim != null and sim.soft_contact != null:
		res = sim.soft_contact.set_control_mode(mode)
	if bool(res.get("ok", false)):
		var lbl := "Trained Neural Policy" if mode == "neural_policy" else "Manual (Baseline)"
		var has_prior := (
			sim != null
			and sim.soft_contact != null
			and (sim.soft_contact.step_count > 0 or sim.soft_contact.fault_active)
		)
		var cue := " (Reset clears peak)" if has_prior else ""
		show_toast("Mode: %s%s." % [lbl, cue], false)
		state_mutated.emit()
	else:
		var err_code := str(res.get("error", ""))
		var err_msg := "Unable to switch control mode."
		if err_code == "policy_unavailable":
			var pol_err := str(res.get("policy_error", ""))
			err_msg = str(_humanize_policy_error(pol_err).get("toast", "Neural policy unavailable - Manual active."))
		elif err_code == "invalid_control_mode":
			err_msg = "Requested control mode is not recognized."
		elif err_code == "soft_contact_unavailable":
			err_msg = "Soft-contact workbench is not initialized."
		show_toast(err_msg, true)
	_sc_mode_cache_sig = ""
	refresh_hud()


func _on_sc_step_pressed() -> void:
	_commit_soft_contact_command_from_widgets(true)
	if main_ref != null and main_ref.has_method("step_soft_contact"):
		main_ref.call("step_soft_contact", 25)
	elif mujoco_bridge != null:
		mujoco_bridge.step_bench(25)
	elif sim != null and sim.soft_contact != null:
		sim.soft_contact.step_analytical(25, sim.hazards, sim.clock.sim_hours)
	state_mutated.emit()
	refresh_hud()


func _on_sc_play_pause_pressed() -> void:
	if sim == null or sim.soft_contact == null:
		return
	var next_running := not sim.soft_contact.running
	if next_running:
		_commit_soft_contact_command_from_widgets(true)
	if main_ref != null and main_ref.has_method("set_soft_contact_running"):
		main_ref.call("set_soft_contact_running", next_running)
	else:
		sim.soft_contact.running = next_running
	state_mutated.emit()
	refresh_hud()


func _on_sc_reset_pressed() -> void:
	if main_ref != null and main_ref.has_method("reset_soft_contact_bench"):
		main_ref.call("reset_soft_contact_bench")
	elif mujoco_bridge != null:
		mujoco_bridge.reset_bench()
	elif sim != null and sim.soft_contact != null:
		sim.soft_contact.reset_bench(sim.hazards)
	show_toast("Soft-contact bench reset (telemetry & bench hazard cleared).", false)
	state_mutated.emit()
	refresh_hud()


# --- M4 Off-World Biome & ECLSS Console Handlers ---

func _on_biome_selected(biome_id: String) -> void:
	var res: Dictionary = {"ok": false}
	if main_ref != null and main_ref.has_method("set_biome_scenario"):
		res = main_ref.call("set_biome_scenario", biome_id)
	elif sim != null:
		res = sim.set_biome_scenario(biome_id)
	if bool(res.get("ok", false)):
		sync_biome_controls_from_sim(true)
		var cfg := sim.get_biome_config() if sim != null else BiomeConfig.get_biome(biome_id)
		show_toast("Biome switched to %s (%.2fg)." % [
			str(cfg.get("short_label", biome_id)),
			float(cfg.get("gravity_scale", 1.0)),
		], false)
		state_mutated.emit()
	else:
		show_toast("Unable to switch biome: %s." % biome_id, true)
	refresh_hud()


func _on_biome_weather_pressed(weather_id: String) -> void:
	if sim == null:
		return
	if weather_id == "clear":
		if main_ref != null and main_ref.has_method("set_weather_regime"):
			main_ref.call("set_weather_regime", "clear")
		else:
			sim.set_weather_regime("clear")
		show_toast("Weather reset to Clear Sky.", false)
	else:
		var ok := false
		if main_ref != null and main_ref.has_method("start_weather_sequence"):
			ok = bool(main_ref.call("start_weather_sequence", weather_id))
		else:
			ok = sim.start_weather_sequence(weather_id)
		if ok:
			show_toast("Started off-world weather sequence: %s." % weather_id, false)
		else:
			show_toast("Weather sequence unavailable: %s." % weather_id, true)
	state_mutated.emit()
	refresh_hud()


func _on_eclss_arch_selected(arch_id: String) -> void:
	var res: Dictionary = {"ok": false}
	if main_ref != null and main_ref.has_method("set_eclss_architecture"):
		res = main_ref.call("set_eclss_architecture", arch_id)
	elif sim != null and sim.offworld_eclss != null:
		res = {"ok": sim.offworld_eclss.set_architecture(arch_id)}
	if bool(res.get("ok", false)):
		sync_biome_controls_from_sim(false)
		show_toast("O2 Closure architecture set to %s." % arch_id, false)
		state_mutated.emit()
	else:
		show_toast("Unable to set O2 architecture: %s." % arch_id, true)
	refresh_hud()


func _on_eclss_apply_pressed() -> void:
	var res := _commit_eclss_controls_from_widgets(true)
	if bool(res.get("ok", false)):
		show_toast("ECLSS controls applied (zero safety lockouts).", false)
		state_mutated.emit()
	else:
		show_toast("ECLSS apply failed: %s." % str(res.get("error", "error")), true)
	refresh_hud()


func _on_eclss_scram_pressed() -> void:
	if sim == null or sim.offworld_eclss == null:
		return
	var next_scram := not sim.offworld_eclss.scram_test_active
	if main_ref != null and main_ref.has_method("set_eclss_controls"):
		main_ref.call("set_eclss_controls", {"scram_test_active": next_scram})
	else:
		sim.offworld_eclss.set_controls({"scram_test_active": next_scram})
	show_toast("Reactor SCRAM %s." % ("ACTIVATED (0.0 kWe)" if next_scram else "CLEARED"), next_scram)
	state_mutated.emit()
	refresh_hud()


func _on_eclss_vent_pressed() -> void:
	if sim == null or sim.offworld_eclss == null:
		return
	var next_vent := not sim.offworld_eclss.vent_valve_open
	if main_ref != null and main_ref.has_method("set_eclss_controls"):
		main_ref.call("set_eclss_controls", {"vent_valve_open": next_vent})
	else:
		sim.offworld_eclss.set_controls({"vent_valve_open": next_vent})
	show_toast("Manual cabin vent valve %s." % ("OPENED (depressurization risk)" if next_vent else "CLOSED"), next_vent)
	state_mutated.emit()
	refresh_hud()


func _shelter_tooltip_text(is_offworld: bool) -> String:
	if not is_offworld:
		return "Available only in pressurized off-world habitats (Moon, Mars, or Orbital Ring)."
	return "Cuts storm dose by %.0f%%. Draws %.1f kW and needs ~%.1f kW of CO2 scrubbing." % [
		(1.0 - OffWorldEclssSim.SHELTER_DOSE_FACTOR) * 100.0,
		OffWorldEclssSim.SHELTER_POWER_KW,
		OffWorldEclssSim.SHELTER_SCRUBBER_TARGET_KW,
	]


func _on_eclss_shelter_pressed() -> void:
	if sim == null or sim.offworld_eclss == null or not sim.offworld_eclss.pressurized_habitat:
		return
	var next_shelter := not sim.offworld_eclss.storm_shelter_active
	if main_ref != null and main_ref.has_method("set_eclss_controls"):
		main_ref.call("set_eclss_controls", {"storm_shelter_active": next_shelter})
	else:
		sim.offworld_eclss.set_controls({"storm_shelter_active": next_shelter})
	var active := sim.offworld_eclss.storm_shelter_active
	var active_msg := "Crew moved to storm shelter (-%.0f%% dose, +%.1f kW); raise CO2 scrubber near %.1f kW." % [
		(1.0 - OffWorldEclssSim.SHELTER_DOSE_FACTOR) * 100.0,
		OffWorldEclssSim.SHELTER_POWER_KW,
		OffWorldEclssSim.SHELTER_SCRUBBER_TARGET_KW,
	]
	show_toast(active_msg if active else "Crew left the storm shelter.", false)
	state_mutated.emit()
	refresh_hud()


func _on_eclss_step_1h_pressed() -> void:
	_commit_eclss_controls_from_widgets(true)
	if main_ref != null and main_ref.has_method("advance_sim_hours"):
		main_ref.call("advance_sim_hours", 1.0)
	elif sim != null:
		sim.step_hours(1.0)
	show_toast("Stepped ECLSS & settlement +1.0h.", false)
	state_mutated.emit()
	refresh_hud()


func _on_reset_breaker_pressed() -> void:
	if sim == null:
		return
	sim.power_water.reset_breaker(sim.hazards)
	show_toast("Main microgrid breaker reset.", false)
	state_mutated.emit()
	refresh_hud()


func _on_grow_apply_pressed() -> void:
	if sim == null:
		return
	for sb in [
		_grow_temp_spin,
		_grow_rh_spin,
		_grow_ppfd_spin,
		_grow_ec_spin,
		_grow_irrig_spin,
		_grow_photo_spin,
		_grow_co2_spin,
	]:
		if sb != null:
			(sb as SpinBox).apply()
	sim.hydro.breaker_override_bypass = _grow_breaker_bypass_check.button_pressed
	apply_grow_controls(
		_grow_temp_spin.value,
		_grow_rh_spin.value,
		_grow_ppfd_spin.value,
		_grow_ec_spin.value,
		_grow_dehum_check.button_pressed,
		_grow_irrig_spin.value,
		_grow_photo_spin.value,
		_grow_co2_spin.value
	)


func _on_chat_text_submitted(submitted_text: String) -> void:
	var txt := submitted_text.strip_edges()
	if txt.is_empty():
		return
	if _chat_input != null:
		_chat_input.text = ""
	submit_chat_message(_selected_chat_robot, txt)


func _on_workshop_swap_pressed(slot: String) -> void:
	var opt := _ws_slot_options.get(slot, null) as OptionButton
	var ids: Array = _ws_slot_part_ids.get(slot, [])
	if opt == null or ids.is_empty():
		return
	var idx := clampi(opt.selected, 0, ids.size() - 1)
	var part_id := str(ids[idx])
	swap_robot_part(_selected_workshop_robot, slot, part_id)


func _on_dpad_changed(dir_key: String, pressed: bool) -> void:
	_dpad_state[dir_key] = pressed
	_sync_virtual_move_input()


func _on_mobile_climb_changed(pressed: bool) -> void:
	_climb_held = pressed
	if pressed and player != null and player.can_mantle():
		player.try_mantle()
	_sync_virtual_move_input()


func _sync_virtual_move_input() -> void:
	if player == null:
		return
	var mx := (1.0 if bool(_dpad_state["right"]) else 0.0) - (1.0 if bool(_dpad_state["left"]) else 0.0)
	var up_active := bool(_dpad_state["up"]) or _climb_held
	var my := (1.0 if up_active else 0.0) - (1.0 if bool(_dpad_state["down"]) else 0.0)
	player.set_virtual_move_input(Vector2(mx, my))


func _on_mobile_look_input(event: InputEvent) -> void:
	if player == null:
		return
	if event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		player.set_virtual_look_delta(Vector2(-sd.relative.x * 0.004, -sd.relative.y * 0.004))


# ==============================================================================
# Milestone 7: Anthro-01 Motor Lab Physics Test Stand Panel
# ==============================================================================

func _build_motor_lab_modal() -> void:
	# Right-docked aerospace telemetry drawer so Anthro-01 remains unobstructed in the 3D scene
	var panel := PanelContainer.new()
	panel.name = "MotorLabPanel"
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -486.0
	panel.offset_right = -14.0
	panel.offset_top = 12.0
	panel.offset_bottom = -14.0
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_DARK, COL_EMERALD, 10, 2, 12, 10))
	_modal_backdrop.add_child(panel)
	_modal_panels["motor_lab"] = panel

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	panel.add_child(outer)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 6)
	outer.add_child(hdr)

	var title := Label.new()
	title.text = "ANTHRO-01 MOTOR LAB"
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", COL_EMERALD)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	var back_shop_btn := Button.new()
	back_shop_btn.name = "MotorLabWorkshopButton"
	back_shop_btn.text = "< Shop"
	_style_chip_button(back_shop_btn, COL_CYAN, false)
	back_shop_btn.pressed.connect(func() -> void:
		open_panel("workshop")
	)
	hdr.add_child(back_shop_btn)

	var close_btn := Button.new()
	close_btn.name = "ModalCloseButton"
	close_btn.text = "X Close [Esc]"
	close_btn.pressed.connect(close_all_panels)
	hdr.add_child(close_btn)

	outer.add_child(HSeparator.new())

	# Dynamic robot selector + backend pill row
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 6)
	outer.add_child(top_row)

	_ml_robot_selector_box = HFlowContainer.new()
	_ml_robot_selector_box.name = "MotorLabRobotSelectorBox"
	_ml_robot_selector_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ml_robot_selector_box.add_theme_constant_override("h_separation", 4)
	_ml_robot_selector_box.add_theme_constant_override("v_separation", 4)
	top_row.add_child(_ml_robot_selector_box)

	_ml_backend_pill = PanelContainer.new()
	_ml_backend_pill.name = "MotorLabBackendPill"
	_ml_backend_pill.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_CYAN, 6, 1, 8, 3))
	top_row.add_child(_ml_backend_pill)

	_ml_backend_label = Label.new()
	_ml_backend_label.name = "MotorLabBackendLabel"
	_ml_backend_label.text = "kinematic_preview"
	_ml_backend_label.add_theme_font_size_override("font_size", 11)
	_ml_backend_label.add_theme_color_override("font_color", COL_CYAN)
	_ml_backend_pill.add_child(_ml_backend_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	outer.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	scroll.add_child(body)

	# 1. Policy Controller card + smoke_untrained warning banner
	var pol_card := PanelContainer.new()
	pol_card.name = "MotorLabPolicyCard"
	pol_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	body.add_child(pol_card)

	var pol_vb := VBoxContainer.new()
	pol_vb.add_theme_constant_override("separation", 6)
	pol_card.add_child(pol_vb)

	var pol_hdr := Label.new()
	pol_hdr.text = "CONTROL MODE / POLICY"
	pol_hdr.add_theme_font_size_override("font_size", 11)
	pol_hdr.add_theme_color_override("font_color", COL_CYAN)
	pol_vb.add_child(pol_hdr)

	_ml_policy_opt = OptionButton.new()
	_ml_policy_opt.name = "MotorLabPolicyOption"
	_ml_policy_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ml_policy_opt.fit_to_longest_item = false
	_ml_policy_opt.clip_text = true
	_ml_policy_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_ml_policy_opt.item_selected.connect(func(idx: int) -> void:
		if _syncing_ui or idx < 0 or idx >= _ml_policy_ids.size():
			return
		var pol_id := _ml_policy_ids[idx]
		if _ml_hub_unloaded_policy_ids.has(pol_id) and hub_client != null:
			var load_res := hub_client.load_hub_anthro_policy(pol_id, true)
			if not bool(load_res.get("ok", false)):
				show_toast("Hub policy load failed: %s" % str(load_res.get("error", "error")), true)
			elif bool(load_res.get("async_pending", false)):
				show_toast("Loading Hub RL policy '%s'..." % pol_id, false)
			else:
				show_toast("Loaded Hub RL policy '%s'." % pol_id, false)
			_refresh_motor_lab_panel()
			return
		if hub_client != null:
			hub_client.cancel_pending_hub_policy_loads()
		if main_ref != null and main_ref.has_method("set_anthro_policy"):
			main_ref.call("set_anthro_policy", pol_id)
		elif anthro_bridge != null:
			anthro_bridge.select_policy(pol_id)
		_refresh_motor_lab_panel()
	)
	pol_vb.add_child(_ml_policy_opt)

	var pol_upload_row := HBoxContainer.new()
	pol_upload_row.add_theme_constant_override("separation", 6)
	pol_vb.add_child(pol_upload_row)

	_ml_load_policy_btn = Button.new()
	_ml_load_policy_btn.name = "MotorLabLoadPolicyBtn"
	_ml_load_policy_btn.text = "Load Policy JSON..."
	_ml_load_policy_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_chip_button(_ml_load_policy_btn, COL_CYAN, false)
	_ml_load_policy_btn.pressed.connect(_on_ml_load_policy_pressed)
	pol_upload_row.add_child(_ml_load_policy_btn)

	_ml_refresh_hub_policies_btn = Button.new()
	_ml_refresh_hub_policies_btn.name = "MotorLabRefreshHubPoliciesBtn"
	_ml_refresh_hub_policies_btn.text = "Refresh Hub Policies"
	_ml_refresh_hub_policies_btn.disabled = true
	_ml_refresh_hub_policies_btn.tooltip_text = HubClient.OFFLINE_ARTIFACT_HINT
	_style_chip_button(_ml_refresh_hub_policies_btn, COL_EMERALD, false)
	_ml_refresh_hub_policies_btn.pressed.connect(_on_ml_refresh_hub_policies_pressed)
	pol_upload_row.add_child(_ml_refresh_hub_policies_btn)

	_ml_policy_upload_status_label = Label.new()
	_ml_policy_upload_status_label.name = "MotorLabPolicyUploadStatusLabel"
	_ml_policy_upload_status_label.text = "Client-side policy JSON drop-in (humanoid-robotics/anthro-policy/1, <= 16 MiB)."
	_ml_policy_upload_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ml_policy_upload_status_label.add_theme_font_size_override("font_size", 11)
	_ml_policy_upload_status_label.add_theme_color_override("font_color", COL_MUTED)
	pol_vb.add_child(_ml_policy_upload_status_label)

	_ml_policy_badge_panel = PanelContainer.new()
	_ml_policy_badge_panel.name = "MotorLabPolicyBadgePanel"
	_ml_policy_badge_panel.visible = false
	_ml_policy_badge_panel.add_theme_stylebox_override(
		"panel",
		_make_panel_style(Color(0.06, 0.18, 0.14, 0.94), COL_EMERALD, 6, 1, 8, 5)
	)
	pol_vb.add_child(_ml_policy_badge_panel)

	_ml_policy_badge_label = Label.new()
	_ml_policy_badge_label.name = "MotorLabPolicyBadgeLabel"
	_ml_policy_badge_label.text = ""
	_ml_policy_badge_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ml_policy_badge_label.add_theme_font_size_override("font_size", 11)
	_ml_policy_badge_label.add_theme_color_override("font_color", COL_EMERALD)
	_ml_policy_badge_panel.add_child(_ml_policy_badge_label)

	_ml_policy_warning_panel = PanelContainer.new()
	_ml_policy_warning_panel.name = "MotorLabPolicyWarningPanel"
	_ml_policy_warning_panel.visible = false
	_ml_policy_warning_panel.add_theme_stylebox_override(
		"panel",
		_make_panel_style(Color(0.24, 0.10, 0.05, 0.96), COL_AMBER, 6, 2, 8, 6)
	)
	pol_vb.add_child(_ml_policy_warning_panel)

	_ml_policy_warning_label = Label.new()
	_ml_policy_warning_label.name = "MotorLabPolicyWarningLabel"
	_ml_policy_warning_label.text = AnthroBridge.SMOKE_POLICY_WARNING
	_ml_policy_warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ml_policy_warning_label.add_theme_font_size_override("font_size", 11)
	_ml_policy_warning_label.add_theme_color_override("font_color", COL_AMBER)
	_ml_policy_warning_panel.add_child(_ml_policy_warning_label)

	# 1b. Showcase Clip Replay card (vendored floating-base humanoid-robotics motion clips)
	var sc_card := PanelContainer.new()
	sc_card.name = "MotorLabShowcaseCard"
	sc_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	body.add_child(sc_card)

	var sc_vb := VBoxContainer.new()
	sc_vb.add_theme_constant_override("separation", 6)
	sc_card.add_child(sc_vb)

	var sc_hdr := Label.new()
	sc_hdr.text = "SHOWCASE CLIP REPLAY (SIMULATION ONLY)"
	sc_hdr.add_theme_font_size_override("font_size", 11)
	sc_hdr.add_theme_color_override("font_color", COL_EMERALD)
	sc_vb.add_child(sc_hdr)

	_ml_showcase_clip_opt = OptionButton.new()
	_ml_showcase_clip_opt.name = "MotorLabShowcaseClipOption"
	_ml_showcase_clip_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ml_showcase_clip_opt.fit_to_longest_item = false
	_ml_showcase_clip_opt.clip_text = true
	_ml_showcase_clip_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_ml_showcase_clip_opt.item_selected.connect(func(idx: int) -> void:
		if _syncing_ui or idx < 0 or idx >= _ml_showcase_clip_ids.size() or anthro_bridge == null:
			return
		var cid := _ml_showcase_clip_ids[idx]
		if anthro_bridge.showcase_playing:
			anthro_bridge.play_showcase_clip(cid, true)
		else:
			anthro_bridge.select_showcase_clip(cid, true)
		_refresh_motor_lab_panel()
	)
	sc_vb.add_child(_ml_showcase_clip_opt)

	var sc_btn_row := HBoxContainer.new()
	sc_btn_row.add_theme_constant_override("separation", 6)
	sc_vb.add_child(sc_btn_row)

	_ml_showcase_play_btn = Button.new()
	_ml_showcase_play_btn.name = "MotorLabShowcasePlayButton"
	_ml_showcase_play_btn.text = "Play Clip"
	_ml_showcase_play_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_chip_button(_ml_showcase_play_btn, COL_EMERALD, true)
	_ml_showcase_play_btn.pressed.connect(func() -> void:
		if anthro_bridge == null:
			return
		if anthro_bridge.showcase_playing:
			anthro_bridge.pause_showcase_clip()
		else:
			var sel_cid := ""
			if _ml_showcase_clip_opt != null and _ml_showcase_clip_opt.selected >= 0 and _ml_showcase_clip_opt.selected < _ml_showcase_clip_ids.size():
				sel_cid = _ml_showcase_clip_ids[_ml_showcase_clip_opt.selected]
			anthro_bridge.play_showcase_clip(sel_cid, true)
		_refresh_motor_lab_panel()
	)
	sc_btn_row.add_child(_ml_showcase_play_btn)

	_ml_showcase_stop_btn = Button.new()
	_ml_showcase_stop_btn.name = "MotorLabShowcaseStopButton"
	_ml_showcase_stop_btn.text = "Stop"
	_style_chip_button(_ml_showcase_stop_btn, COL_AMBER, false)
	_ml_showcase_stop_btn.pressed.connect(func() -> void:
		if anthro_bridge != null:
			anthro_bridge.stop_showcase_clip(true)
		_refresh_motor_lab_panel()
	)
	sc_btn_row.add_child(_ml_showcase_stop_btn)

	var sc_scrub_row := HBoxContainer.new()
	sc_scrub_row.add_theme_constant_override("separation", 8)
	sc_vb.add_child(sc_scrub_row)

	_ml_showcase_scrub_slider = HSlider.new()
	_ml_showcase_scrub_slider.name = "MotorLabShowcaseScrubSlider"
	_ml_showcase_scrub_slider.min_value = 0.0
	_ml_showcase_scrub_slider.max_value = 1.0
	_ml_showcase_scrub_slider.step = 0.005
	_ml_showcase_scrub_slider.value = 0.0
	_ml_showcase_scrub_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ml_showcase_scrub_slider.value_changed.connect(func(v: float) -> void:
		if _syncing_ui or anthro_bridge == null or anthro_bridge.showcase_duration_s <= 0.0:
			return
		anthro_bridge.seek_showcase_clip(v * anthro_bridge.showcase_duration_s)
		_refresh_motor_lab_panel()
	)
	sc_scrub_row.add_child(_ml_showcase_scrub_slider)

	_ml_showcase_time_label = Label.new()
	_ml_showcase_time_label.name = "MotorLabShowcaseTimeLabel"
	_ml_showcase_time_label.text = "0.00s / 0.00s"
	_ml_showcase_time_label.custom_minimum_size = Vector2(92.0, 0.0)
	_ml_showcase_time_label.add_theme_font_size_override("font_size", 11)
	_ml_showcase_time_label.add_theme_color_override("font_color", COL_CYAN)
	sc_scrub_row.add_child(_ml_showcase_time_label)

	_ml_showcase_meta_label = Label.new()
	_ml_showcase_meta_label.name = "MotorLabShowcaseMetaLabel"
	_ml_showcase_meta_label.text = "SIMULATION ONLY (physical_operation_authorized: false)"
	_ml_showcase_meta_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ml_showcase_meta_label.add_theme_font_size_override("font_size", 11)
	_ml_showcase_meta_label.add_theme_color_override("font_color", COL_MUTED)
	sc_vb.add_child(_ml_showcase_meta_label)

	# 2. Muscle Group & Excitation Test Stand card
	var exc_card := PanelContainer.new()
	exc_card.name = "MotorLabExcitationCard"
	exc_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	body.add_child(exc_card)

	var exc_vb := VBoxContainer.new()
	exc_vb.add_theme_constant_override("separation", 6)
	exc_card.add_child(exc_vb)

	var exc_hdr := Label.new()
	exc_hdr.text = "MUSCLE GROUP EXCITATION (24 ANATOMICAL GROUPS / 416 MUSCLES)"
	exc_hdr.add_theme_font_size_override("font_size", 11)
	exc_hdr.add_theme_color_override("font_color", COL_CYAN)
	exc_vb.add_child(exc_hdr)

	var grp_row := HBoxContainer.new()
	grp_row.add_theme_constant_override("separation", 8)
	exc_vb.add_child(grp_row)

	var grp_lbl := Label.new()
	grp_lbl.text = "Group:"
	grp_lbl.custom_minimum_size = Vector2(56.0, 0.0)
	grp_lbl.add_theme_font_size_override("font_size", 12)
	grp_row.add_child(grp_lbl)

	_ml_group_opt = OptionButton.new()
	_ml_group_opt.name = "MotorLabMuscleGroupOption"
	_ml_group_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ml_group_opt.fit_to_longest_item = false
	_ml_group_opt.clip_text = true
	_ml_group_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_ml_group_opt.item_selected.connect(func(idx: int) -> void:
		if _syncing_ui or idx < 0 or idx >= _ml_group_ids.size():
			return
		var gname := _ml_group_ids[idx]
		if main_ref != null and main_ref.has_method("set_anthro_muscle_group"):
			main_ref.call("set_anthro_muscle_group", gname)
		elif anthro_bridge != null:
			anthro_bridge.set_selected_muscle_group(gname)
		_refresh_motor_lab_panel()
	)
	grp_row.add_child(_ml_group_opt)

	var sl_row := HBoxContainer.new()
	sl_row.add_theme_constant_override("separation", 8)
	exc_vb.add_child(sl_row)

	var sl_lbl := Label.new()
	sl_lbl.text = "Excite:"
	sl_lbl.custom_minimum_size = Vector2(56.0, 0.0)
	sl_lbl.add_theme_font_size_override("font_size", 12)
	sl_row.add_child(sl_lbl)

	_ml_exc_slider = HSlider.new()
	_ml_exc_slider.name = "MotorLabExcitationSlider"
	_ml_exc_slider.min_value = 0.0
	_ml_exc_slider.max_value = 1.0
	_ml_exc_slider.step = 0.05
	_ml_exc_slider.value = 0.75
	_ml_exc_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ml_exc_slider.value_changed.connect(func(v: float) -> void:
		if _syncing_ui:
			return
		var prev := _syncing_ui
		_syncing_ui = true
		if _ml_exc_spin != null:
			_ml_exc_spin.value = v
		_syncing_ui = prev
		if main_ref != null and main_ref.has_method("set_anthro_excitation"):
			main_ref.call("set_anthro_excitation", v)
		elif anthro_bridge != null:
			anthro_bridge.set_excitation(v)
	)
	sl_row.add_child(_ml_exc_slider)

	_ml_exc_spin = SpinBox.new()
	_ml_exc_spin.name = "MotorLabExcitationSpin"
	_ml_exc_spin.min_value = 0.0
	_ml_exc_spin.max_value = 1.0
	_ml_exc_spin.step = 0.05
	_ml_exc_spin.value = 0.75
	_ml_exc_spin.custom_minimum_size = Vector2(78.0, 0.0)
	_ml_exc_spin.value_changed.connect(func(v: float) -> void:
		if _syncing_ui:
			return
		var prev := _syncing_ui
		_syncing_ui = true
		if _ml_exc_slider != null:
			_ml_exc_slider.value = v
		_syncing_ui = prev
		if main_ref != null and main_ref.has_method("set_anthro_excitation"):
			main_ref.call("set_anthro_excitation", v)
		elif anthro_bridge != null:
			anthro_bridge.set_excitation(v)
	)
	sl_row.add_child(_ml_exc_spin)

	_ml_weld_check = CheckBox.new()
	_ml_weld_check.name = "MotorLabPelvisWeldCheck"
	_ml_weld_check.text = "Pelvis Weld Stand (pin root pose while testing muscles)"
	_ml_weld_check.button_pressed = true
	_ml_weld_check.add_theme_font_size_override("font_size", 11)
	_ml_weld_check.toggled.connect(func(on: bool) -> void:
		if not _syncing_ui and anthro_bridge != null:
			anthro_bridge.set_pelvis_weld(on)
	)
	exc_vb.add_child(_ml_weld_check)

	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	exc_vb.add_child(act_row)

	_ml_twitch_btn = Button.new()
	_ml_twitch_btn.name = "MotorLabTwitchButton"
	_ml_twitch_btn.text = "Twitch Test (2.0s)"
	_ml_twitch_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_chip_button(_ml_twitch_btn, COL_EMERALD, true)
	_ml_twitch_btn.pressed.connect(func() -> void:
		if main_ref != null and main_ref.has_method("run_motor_lab_twitch"):
			main_ref.call("run_motor_lab_twitch", "", -1.0, 2.0)
		elif anthro_bridge != null:
			anthro_bridge.run_twitch_test(2.0)
		_refresh_motor_lab_panel()
	)
	act_row.add_child(_ml_twitch_btn)

	_ml_reset_btn = Button.new()
	_ml_reset_btn.name = "MotorLabResetButton"
	_ml_reset_btn.text = "Reset Stand"
	_style_chip_button(_ml_reset_btn, COL_AMBER, false)
	_ml_reset_btn.pressed.connect(func() -> void:
		if main_ref != null and main_ref.has_method("reset_motor_lab_stand"):
			main_ref.call("reset_motor_lab_stand")
		elif anthro_bridge != null:
			anthro_bridge.reset_stand()
		_refresh_motor_lab_panel()
	)
	act_row.add_child(_ml_reset_btn)

	# 3. Live Physics Telemetry card
	var tel_card := PanelContainer.new()
	tel_card.name = "MotorLabTelemetryCard"
	tel_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	body.add_child(tel_card)

	var tel_vb := VBoxContainer.new()
	tel_vb.add_theme_constant_override("separation", 6)
	tel_card.add_child(tel_vb)

	var tel_hdr := Label.new()
	tel_hdr.text = "LIVE MUSCULOSKELETAL TELEMETRY"
	tel_hdr.add_theme_font_size_override("font_size", 11)
	tel_hdr.add_theme_color_override("font_color", COL_CYAN)
	tel_vb.add_child(tel_hdr)

	_ml_telemetry_label = Label.new()
	_ml_telemetry_label.name = "MotorLabTelemetryLabel"
	_ml_telemetry_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ml_telemetry_label.add_theme_font_size_override("font_size", 12)
	_ml_telemetry_label.add_theme_color_override("font_color", COL_TEXT)
	tel_vb.add_child(_ml_telemetry_label)

	tel_vb.add_child(HSeparator.new())

	var jnt_hdr := Label.new()
	jnt_hdr.text = "KEY JOINT ANGLES (DEG)"
	jnt_hdr.add_theme_font_size_override("font_size", 11)
	jnt_hdr.add_theme_color_override("font_color", COL_CYAN)
	tel_vb.add_child(jnt_hdr)

	_ml_joints_label = Label.new()
	_ml_joints_label.name = "MotorLabJointsLabel"
	_ml_joints_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ml_joints_label.add_theme_font_size_override("font_size", 12)
	_ml_joints_label.add_theme_color_override("font_color", COL_MUTED)
	tel_vb.add_child(_ml_joints_label)

	_build_lab_experiment_card(body, "motor_lab", "MotorLabRunExperimentBtn", "MotorLabExperimentStatusLabel")

	_ml_status_label = Label.new()
	_ml_status_label.name = "MotorLabStatusLabel"
	_ml_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ml_status_label.add_theme_font_size_override("font_size", 11)
	_ml_status_label.add_theme_color_override("font_color", COL_MUTED)
	outer.add_child(_ml_status_label)

	_populate_motor_lab_muscle_groups()
	_populate_motor_lab_policies()
	_populate_motor_lab_showcase_clips()
	_refresh_all_lab_experiment_strips()


func _build_lab_experiment_card(
	parent_box: VBoxContainer,
	lab_key: String,
	btn_name: String,
	status_name: String,
	save_artifact_btn_name: String = ""
) -> void:
	var card := PanelContainer.new()
	card.name = "%sCard" % btn_name
	card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 6))
	parent_box.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	card.add_child(vb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	vb.add_child(row)

	var hdr := Label.new()
	hdr.text = "LIVE REPO EXPERIMENT (LOCAL HUB)"
	hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_theme_font_size_override("font_size", 11)
	hdr.add_theme_color_override("font_color", COL_CYAN)
	row.add_child(hdr)

	var btn := Button.new()
	btn.name = btn_name
	btn.text = "Run Live Repo Experiment"
	btn.tooltip_text = HubClient.OFFLINE_EXPERIMENT_HINT
	btn.disabled = true
	_style_chip_button(btn, COL_EMERALD, false)
	btn.pressed.connect(func() -> void:
		_on_run_lab_experiment_pressed(lab_key)
	)
	row.add_child(btn)

	if not save_artifact_btn_name.is_empty():
		var art_btn := Button.new()
		art_btn.name = save_artifact_btn_name
		art_btn.text = "Save Run to Live Repo"
		art_btn.tooltip_text = HubClient.OFFLINE_ARTIFACT_HINT
		art_btn.disabled = true
		_style_chip_button(art_btn, COL_CYAN, false)
		art_btn.pressed.connect(func() -> void:
			request_save_experiment_artifact(lab_key)
		)
		row.add_child(art_btn)
		_lab_artifact_buttons[lab_key] = art_btn

	var status_lbl := Label.new()
	status_lbl.name = status_name
	status_lbl.text = HubClient.OFFLINE_EXPERIMENT_HINT
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.add_theme_font_size_override("font_size", 11)
	status_lbl.add_theme_color_override("font_color", COL_MUTED)
	vb.add_child(status_lbl)

	_lab_exp_buttons[lab_key] = btn
	_lab_exp_status_labels[lab_key] = status_lbl


func _on_run_lab_experiment_pressed(lab_key: String) -> void:
	var res: Dictionary = {"ok": false, "reason": "hub_offline", "message": HubClient.OFFLINE_EXPERIMENT_HINT}
	if main_ref != null and main_ref.has_method("dispatch_lab_experiment"):
		var raw_ret: Variant = main_ref.call("dispatch_lab_experiment", lab_key)
		if raw_ret is Dictionary:
			res = raw_ret as Dictionary
	elif hub_client != null:
		res = hub_client.dispatch_lab_experiment(lab_key)
	_refresh_lab_experiment_strip(lab_key)
	if not bool(res.get("ok", false)):
		show_toast(str(res.get("message", res.get("error", "Experiment unavailable"))), true)
	else:
		show_toast("Dispatched live repo experiment for %s." % lab_key, false)


func refresh_lab_experiment_strips() -> void:
	_refresh_all_lab_experiment_strips()


func _refresh_all_lab_experiment_strips() -> void:
	for lk in _lab_exp_buttons.keys():
		_refresh_lab_experiment_strip(str(lk))


func _refresh_lab_experiment_strip(lab_key: String) -> void:
	var clean_key := lab_key.strip_edges().to_lower()
	var btn := _lab_exp_buttons.get(clean_key, null) as Button
	var lbl := _lab_exp_status_labels.get(clean_key, null) as Label
	if btn == null and lbl == null:
		return

	var exp: Dictionary = {}
	if hub_client != null:
		exp = hub_client.get_lab_experiment_state(clean_key)
	else:
		var spec: Dictionary = HubClient.LAB_EXPERIMENT_SPECS.get(clean_key, {}) as Dictionary
		exp = {
			"ok": true,
			"lab_key": clean_key,
			"repo_id": str(spec.get("repo_id", "")),
			"action_id": str(spec.get("action_id", "")),
			"status": "idle",
			"running": false,
			"commit_sha": "",
			"exit_code": -1,
			"output_excerpt": "",
			"error": "",
			"connection_state": "offline_static",
			"connected": false,
			"owner_authenticated": false,
			"can_dispatch": false,
		}

	var conn_state := str(exp.get("connection_state", "offline_static"))
	var owner_ok := bool(exp.get("owner_authenticated", false))
	var running := bool(exp.get("running", false))
	var status_str := str(exp.get("status", "idle"))
	var repo_id := str(exp.get("repo_id", ""))
	var action_id := str(exp.get("action_id", ""))

	if btn != null:
		btn.disabled = (not owner_ok) or running
		btn.text = "Running Experiment..." if running else "Run Live Repo Experiment"
		if running:
			btn.tooltip_text = "Running %s / %s in isolated worktree..." % [repo_id, action_id]
		elif conn_state == "offline_static" or conn_state == "connecting" or conn_state == "reconnecting":
			btn.tooltip_text = HubClient.OFFLINE_EXPERIMENT_HINT
		elif not owner_ok:
			btn.tooltip_text = HubClient.OWNER_AUTH_EXPERIMENT_HINT
		else:
			btn.tooltip_text = "Run %s / %s in isolated settlement-sim/live worktree" % [repo_id, action_id]

	var art_btn := _lab_artifact_buttons.get(clean_key, null) as Button
	if art_btn != null:
		art_btn.disabled = not owner_ok
		if conn_state == "offline_static" or conn_state == "connecting" or conn_state == "reconnecting":
			art_btn.tooltip_text = HubClient.OFFLINE_ARTIFACT_HINT
		elif not owner_ok:
			art_btn.tooltip_text = HubClient.OWNER_AUTH_ARTIFACT_HINT
		else:
			var art_repo := HubClient.map_lab_key_to_repo_id(clean_key)
			art_btn.tooltip_text = "Save telemetry JSON to %s/experiments/settlement_artifacts/ on settlement-sim/live" % art_repo

	if lbl != null:
		if status_str != "idle":
			if status_str == "running":
				lbl.text = "Running %s / %s in isolated worktree..." % [repo_id, action_id]
				lbl.add_theme_color_override("font_color", COL_CYAN)
			else:
				var exit_code := int(exp.get("exit_code", -1))
				var sha := str(exp.get("commit_sha", "")).strip_edges()
				var short_sha := sha.left(8) if not sha.is_empty() else "-"
				var excerpt := str(exp.get("output_excerpt", "")).strip_edges()
				var err_txt := str(exp.get("error", "")).strip_edges()
				var tail := excerpt if not excerpt.is_empty() else err_txt
				var tail_suffix := (" | " + tail) if not tail.is_empty() else ""
				var status_low := status_str.strip_edges().to_lower()
				var passed := (
					status_low == "ok"
					or status_low == "succeeded"
					or (
						exit_code == 0
						and err_txt.is_empty()
						and status_low != "error"
						and status_low != "failed"
					)
				)
				lbl.text = "[%s] %s/%s | exit %d | commit %s%s" % [
					"OK" if passed else status_low.to_upper(),
					repo_id,
					action_id,
					exit_code,
					short_sha,
					tail_suffix,
				]
				lbl.add_theme_color_override("font_color", COL_EMERALD if passed else COL_RED)
		elif conn_state == "offline_static" or conn_state == "connecting" or conn_state == "reconnecting":
			lbl.text = HubClient.OFFLINE_EXPERIMENT_HINT
			lbl.add_theme_color_override("font_color", COL_MUTED)
		elif not owner_ok:
			lbl.text = HubClient.OWNER_AUTH_EXPERIMENT_HINT
			lbl.add_theme_color_override("font_color", COL_AMBER)
		else:
			lbl.text = "Ready: %s / %s (isolated settlement-sim/live worktree)" % [repo_id, action_id]
			lbl.add_theme_color_override("font_color", COL_CYAN)


func _derive_policy_id_from_path(file_path: String) -> String:
	var base := file_path.get_file().get_basename()
	var clean := ""
	for i in range(base.length()):
		var c := base.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 45
			or c == 46
			or c == 95
		)
		clean += char(c) if ok else "_"
	clean = clean.strip_edges().left(56)
	if clean.is_empty():
		clean = "uploaded_policy"
	if AnthroBridge.RESERVED_POLICY_IDS.has(clean.to_lower()):
		clean = ("uploaded_" + clean).left(64)
	return clean


func _on_ml_load_policy_pressed() -> void:
	if OS.has_feature("web"):
		if anthro_bridge != null and anthro_bridge.open_web_policy_file_picker():
			return
		show_toast("Browser policy file picker unavailable.", true)
		return
	if DisplayServer.get_name() == "headless":
		return
	if _ml_policy_file_dialog == null or not is_instance_valid(_ml_policy_file_dialog):
		_ml_policy_file_dialog = FileDialog.new()
		_ml_policy_file_dialog.name = "MotorLabPolicyFileDialog"
		_ml_policy_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_ml_policy_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_ml_policy_file_dialog.title = "Load Anthro-01 Policy JSON (<= 16 MiB)"
		_ml_policy_file_dialog.filters = PackedStringArray(["*.json ; Anthro-01 Policy JSON"])
		_ml_policy_file_dialog.file_selected.connect(load_policy_json_from_file)
		add_child(_ml_policy_file_dialog)
	_ml_policy_file_dialog.popup_centered_ratio(0.6)


func load_policy_json_from_file(file_path: String) -> Dictionary:
	var derived_id := _derive_policy_id_from_path(file_path)
	if not FileAccess.file_exists(file_path):
		var nf := {"ok": false, "policy_id": derived_id, "reason": "file_not_found", "error": "Policy file not found"}
		if anthro_bridge != null:
			anthro_bridge.last_policy_upload_result = nf.duplicate(true)
			anthro_bridge.policy_upload_completed.emit(nf.duplicate(true))
			anthro_bridge.state_changed.emit(anthro_bridge.get_state())
		_refresh_motor_lab_panel()
		return nf
	var fh := FileAccess.open(file_path, FileAccess.READ)
	if fh == null:
		var rd_err := {"ok": false, "policy_id": derived_id, "reason": "file_read_error", "error": "Failed to open policy file"}
		if anthro_bridge != null:
			anthro_bridge.last_policy_upload_result = rd_err.duplicate(true)
			anthro_bridge.policy_upload_completed.emit(rd_err.duplicate(true))
			anthro_bridge.state_changed.emit(anthro_bridge.get_state())
		_refresh_motor_lab_panel()
		return rd_err
	if fh.get_length() > AnthroBridge.MAX_POLICY_JSON_BYTES:
		fh.close()
		var big := {
			"ok": false,
			"policy_id": derived_id,
			"reason": "policy_too_large",
			"error": "Policy file exceeds 16 MiB limit",
		}
		if anthro_bridge != null:
			anthro_bridge.last_policy_upload_result = big.duplicate(true)
			anthro_bridge.policy_upload_completed.emit(big.duplicate(true))
			anthro_bridge.state_changed.emit(anthro_bridge.get_state())
		_refresh_motor_lab_panel()
		return big
	var raw_text := fh.get_as_text()
	fh.close()
	var res: Dictionary = {"ok": false, "reason": "anthro_bridge_unavailable", "error": "AnthroBridge unavailable"}
	if main_ref != null and main_ref.has_method("load_uploaded_policy_json"):
		var ret: Variant = main_ref.call("load_uploaded_policy_json", derived_id, raw_text)
		if ret is Dictionary:
			res = ret as Dictionary
	elif anthro_bridge != null:
		res = anthro_bridge.register_uploaded_policy_json(derived_id, raw_text, true)
	sync_motor_lab_controls_from_bridge()
	_refresh_motor_lab_panel()
	return res


func _on_ml_refresh_hub_policies_pressed() -> void:
	if hub_client == null or not hub_client.is_hub_connected():
		show_toast(HubClient.OFFLINE_ARTIFACT_HINT, false)
		return
	var res := hub_client.fetch_hub_anthro_policies()
	if bool(res.get("ok", false)):
		if bool(res.get("async_pending", false)):
			show_toast("Refreshing Anthro-01 RL policies from Local Hub...", false)
		else:
			var count := (res.get("policies", []) as Array).size()
			show_toast("Discovered %d Anthro-01 RL policies from Local Hub." % count, false)
	else:
		show_toast("Hub policy refresh failed: %s" % str(res.get("error", "error")), true)
	_populate_motor_lab_policies()
	_refresh_motor_lab_panel()


func refresh_local_save_slots() -> void:
	if _local_slot_meta_labels.is_empty():
		return
	var slots: Array = []
	if main_ref != null and main_ref.has_method("list_local_slots"):
		var raw: Variant = main_ref.call("list_local_slots")
		if raw is Array:
			slots = raw as Array
	var by_id: Dictionary = {}
	for item in slots:
		if item is Dictionary:
			by_id[str((item as Dictionary).get("slot_id", ""))] = item as Dictionary

	var title_map := {"slot_1": "Slot 1", "slot_2": "Slot 2", "slot_3": "Slot 3", "autosave": "Autosave"}
	for sid in ["slot_1", "slot_2", "slot_3", "autosave"]:
		var lbl := _local_slot_meta_labels.get(sid, null) as Label
		var load_b := _local_slot_load_buttons.get(sid, null) as Button
		var del_b := _local_slot_delete_buttons.get(sid, null) as Button
		var dl_b := _local_slot_download_buttons.get(sid, null) as Button
		var rec: Dictionary = by_id.get(sid, {}) as Dictionary
		var occupied := bool(rec.get("occupied", false))
		if lbl != null:
			if occupied:
				var meta: Dictionary = rec.get("meta", {}) as Dictionary if rec.get("meta", null) is Dictionary else {}
				var day_n := int(meta.get("day", 1))
				var cash_n := int(meta.get("cash_usd", 0))
				var fleet_n := int(meta.get("fleet_count", 0))
				var biome_s := str(meta.get("biome_id", BiomeConfig.DEFAULT_BIOME_ID))
				lbl.text = "%s: Day %d | $%d | %d robots | %s" % [title_map[sid], day_n, cash_n, fleet_n, biome_s]
				lbl.add_theme_color_override("font_color", COL_TEXT)
			else:
				lbl.text = "%s: Empty" % title_map[sid]
				lbl.add_theme_color_override("font_color", COL_MUTED)
		if load_b != null:
			load_b.disabled = not occupied
		if del_b != null:
			del_b.disabled = not occupied
		if dl_b != null:
			dl_b.disabled = not occupied


func _on_local_slot_save_pressed(slot_id: String) -> void:
	var res: Dictionary = {"ok": false, "error": "unavailable"}
	if main_ref != null and main_ref.has_method("save_local_slot"):
		var raw: Variant = main_ref.call("save_local_slot", slot_id)
		if raw is Dictionary:
			res = raw as Dictionary
	if bool(res.get("ok", false)):
		var msg := "Saved %s locally (%d bytes)." % [slot_id, int(res.get("bytes", 0))]
		show_toast(msg, false)
		if _local_slot_status_label != null:
			_local_slot_status_label.text = msg
			_local_slot_status_label.add_theme_color_override("font_color", COL_EMERALD)
	else:
		var err := "Local save failed (%s): %s" % [slot_id, str(res.get("error", res.get("reason", "error")))]
		show_toast(err, true)
		if _local_slot_status_label != null:
			_local_slot_status_label.text = err
			_local_slot_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_local_save_slots()


func _on_local_slot_load_pressed(slot_id: String) -> void:
	var res: Dictionary = {"ok": false, "error": "unavailable"}
	if main_ref != null and main_ref.has_method("load_local_slot"):
		var raw: Variant = main_ref.call("load_local_slot", slot_id)
		if raw is Dictionary:
			res = raw as Dictionary
	if bool(res.get("ok", false)):
		var msg := "Loaded %s atomically (Day %d, $%.0f)." % [
			slot_id,
			(sim.clock.day_index + 1) if sim != null else 1,
			sim.economy.cash_usd if sim != null else 0.0,
		]
		show_toast(msg, false)
		if _local_slot_status_label != null:
			_local_slot_status_label.text = msg
			_local_slot_status_label.add_theme_color_override("font_color", COL_EMERALD)
		sync_controls_from_sim()
	else:
		var err := "Local load failed (%s): %s" % [slot_id, str(res.get("error", res.get("reason", "error")))]
		show_toast(err, true)
		if _local_slot_status_label != null:
			_local_slot_status_label.text = err
			_local_slot_status_label.add_theme_color_override("font_color", COL_RED)
	refresh_local_save_slots()


func _on_local_slot_delete_pressed(slot_id: String) -> void:
	var res: Dictionary = {"ok": false, "error": "unavailable"}
	if main_ref != null and main_ref.has_method("delete_local_slot"):
		var raw: Variant = main_ref.call("delete_local_slot", slot_id)
		if raw is Dictionary:
			res = raw as Dictionary
	if bool(res.get("ok", false)):
		var msg := "Cleared local save %s." % slot_id
		show_toast(msg, false)
		if _local_slot_status_label != null:
			_local_slot_status_label.text = msg
			_local_slot_status_label.add_theme_color_override("font_color", COL_AMBER)
	else:
		show_toast("Delete failed (%s): %s" % [slot_id, str(res.get("error", "error"))], true)
	refresh_local_save_slots()


func _on_local_slot_download_pressed(slot_id: String) -> void:
	if OS.has_feature("web"):
		var win := JavaScriptBridge.get_interface("window")
		if win != null and win.__LIVING_SETTLEMENT_SAVES__ != null:
			var ret_raw := str(win.__LIVING_SETTLEMENT_SAVES__.downloadSlotJsonStr(slot_id))
			var parsed: Variant = JSON.parse_string(ret_raw)
			if parsed is Dictionary and bool((parsed as Dictionary).get("ok", false)):
				var msg := "Downloaded %s JSON (%d bytes)." % [slot_id, int((parsed as Dictionary).get("bytes", 0))]
				show_toast(msg, false)
				if _local_slot_status_label != null:
					_local_slot_status_label.text = msg
					_local_slot_status_label.add_theme_color_override("font_color", COL_EMERALD)
			else:
				var err_s := str((parsed as Dictionary).get("error", "download_failed")) if parsed is Dictionary else "download_failed"
				var err_msg := "Download failed (%s): %s" % [slot_id, err_s]
				show_toast(err_msg, true)
				if _local_slot_status_label != null:
					_local_slot_status_label.text = err_msg
					_local_slot_status_label.add_theme_color_override("font_color", COL_RED)
			return
	if main_ref != null and main_ref.has_method("get_local_slot_json"):
		var raw_ret: Variant = main_ref.call("get_local_slot_json", slot_id)
		if raw_ret is Dictionary and bool((raw_ret as Dictionary).get("ok", false)):
			var slot_json := str((raw_ret as Dictionary).get("json_text", ""))
			if _save_json_text != null:
				_save_json_text.text = slot_json
			if DisplayServer.get_name() != "headless" and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
				DisplayServer.clipboard_set(slot_json)
			var ok_msg := "Exported stored %s JSON (%d bytes) without changing live state." % [slot_id, slot_json.length()]
			show_toast(ok_msg, false)
			if _local_slot_status_label != null:
				_local_slot_status_label.text = ok_msg
				_local_slot_status_label.add_theme_color_override("font_color", COL_EMERALD)
			return
		var err_s := str((raw_ret as Dictionary).get("error", "slot_empty")) if raw_ret is Dictionary else "slot_empty"
		var err_msg := "Export failed (%s): %s" % [slot_id, err_s]
		show_toast(err_msg, true)
		if _local_slot_status_label != null:
			_local_slot_status_label.text = err_msg
			_local_slot_status_label.add_theme_color_override("font_color", COL_RED)
		return
	show_toast("Local slot export unavailable for %s." % slot_id, true)


func _populate_motor_lab_policies() -> void:
	if _ml_policy_opt == null:
		return
	var entries: Array[Dictionary] = []
	if anthro_bridge != null:
		entries = anthro_bridge.get_available_policies()
	else:
		entries.append({
			"id": "smoke_untrained",
			"label": AnthroBridge.SMOKE_POLICY_LABEL,
			"quality": "smoke_untrained",
			"training_steps": 2000,
			"is_untrained": true,
		})

	var ids: Array[String] = ["manual"]
	var labels: Array[String] = ["Manual Muscle Excitation"]
	var sig_parts: PackedStringArray = ["manual"]
	var loaded_set: Dictionary = {"manual": true}
	for entry in entries:
		var pid := str(entry.get("id", "")).strip_edges()
		if pid.is_empty() or pid == "manual" or loaded_set.has(pid):
			continue
		var lbl := str(entry.get("label", AnthroBridge.format_policy_label(entry)))
		ids.append(pid)
		labels.append(lbl)
		loaded_set[pid] = true
		sig_parts.append("%s=%s" % [pid, lbl])

	var next_unloaded: Dictionary = {}
	if anthro_bridge != null:
		var hub_disc := anthro_bridge.get_hub_discovered_policies()
		for h_entry in hub_disc:
			var hpid := str(h_entry.get("id", h_entry.get("policy_id", ""))).strip_edges()
			if hpid.is_empty() or loaded_set.has(hpid):
				continue
			var hlbl := str(h_entry.get("label", AnthroBridge.format_policy_label(h_entry)))
			ids.append(hpid)
			labels.append(hlbl)
			loaded_set[hpid] = true
			next_unloaded[hpid] = true
			sig_parts.append("hub:%s=%s" % [hpid, hlbl])

	_ml_hub_unloaded_policy_ids = next_unloaded

	var sig := "|".join(sig_parts)
	if sig == _last_ml_policy_sig and _ml_policy_opt.item_count == ids.size():
		return

	var prev_sync := _syncing_ui
	_syncing_ui = true
	_ml_policy_opt.clear()
	_ml_policy_ids = ids
	for lbl in labels:
		_ml_policy_opt.add_item(lbl)
	_last_ml_policy_sig = sig
	var cur_pol := anthro_bridge.anthro_policy if anthro_bridge != null else "manual"
	var sel_idx := _ml_policy_ids.find(cur_pol)
	if sel_idx < 0:
		sel_idx = 0
	if sel_idx < _ml_policy_opt.item_count:
		_ml_policy_opt.select(sel_idx)
	_syncing_ui = prev_sync


func _populate_motor_lab_muscle_groups() -> void:
	if _ml_group_opt == null:
		return
	var groups: Array[String] = []
	if anthro_bridge != null:
		groups = anthro_bridge.get_muscle_groups()
	else:
		var manifest := AnthroRig.get_rig_manifest()
		var mg: Variant = manifest.get("muscle_groups", {})
		if mg is Dictionary:
			for k in (mg as Dictionary).keys():
				groups.append(str(k))
			groups.sort()
	if groups.is_empty():
		return
	if _ml_group_ids == groups and _ml_group_opt.item_count == groups.size():
		return
	var prev_sync := _syncing_ui
	_syncing_ui = true
	_ml_group_opt.clear()
	_ml_group_ids = groups.duplicate()
	for gname in _ml_group_ids:
		_ml_group_opt.add_item(gname)
	var default_grp := anthro_bridge.selected_muscle_group if anthro_bridge != null else "Elbow-Flexor"
	var idx := _ml_group_ids.find(default_grp)
	if idx < 0:
		idx = 0
	if idx < _ml_group_opt.item_count:
		_ml_group_opt.select(idx)
	_syncing_ui = prev_sync


static func _format_showcase_controller_label(ctype: String) -> String:
	var clean := ctype.strip_edges()
	match clean:
		"neural_hierarchical_gru":
			return "Neural Hier GRU"
		"neural_decoupled_gru":
			return "Neural GRU"
		"neural_mlp":
			return "Neural MLP"
		"qp_reference":
			return "QP Ref"
		"":
			return "-"
		_:
			return clean


func _populate_motor_lab_showcase_clips() -> void:
	if _ml_showcase_clip_opt == null:
		return
	var clips: Array[Dictionary] = []
	if anthro_bridge != null:
		clips = anthro_bridge.get_showcase_clips()
	var ids: Array[String] = []
	var labels: Array[String] = []
	var sig_parts: PackedStringArray = []
	for item in clips:
		var cid := str(item.get("clip_id", "")).strip_edges()
		if cid.is_empty():
			continue
		var title := str(item.get("title", cid))
		var venue := str(item.get("venue_tag", ""))
		var ctype_lbl := _format_showcase_controller_label(str(item.get("controller_type", "")))
		var lbl := "%s [%s | %s]" % [title, venue, ctype_lbl]
		ids.append(cid)
		labels.append(lbl)
		sig_parts.append(cid)
	var sig := "|".join(sig_parts)
	if sig == _last_ml_showcase_sig and _ml_showcase_clip_opt.item_count == ids.size():
		return
	var prev_sync := _syncing_ui
	_syncing_ui = true
	_ml_showcase_clip_opt.clear()
	_ml_showcase_clip_ids = ids
	for lbl in labels:
		_ml_showcase_clip_opt.add_item(lbl)
	_last_ml_showcase_sig = sig
	var cur_cid := anthro_bridge.showcase_clip_id if anthro_bridge != null else ""
	var sel_idx := _ml_showcase_clip_ids.find(cur_cid)
	if sel_idx < 0 and not _ml_showcase_clip_ids.is_empty():
		sel_idx = 0
	if sel_idx >= 0 and sel_idx < _ml_showcase_clip_opt.item_count:
		_ml_showcase_clip_opt.select(sel_idx)
	_syncing_ui = prev_sync


func sync_motor_lab_controls_from_bridge() -> void:
	_ensure_ui_built()
	_populate_motor_lab_muscle_groups()
	_populate_motor_lab_policies()
	_populate_motor_lab_showcase_clips()
	if anthro_bridge == null:
		return
	var prev_sync := _syncing_ui
	_syncing_ui = true
	_selected_motor_lab_robot = anthro_bridge.motor_lab_robot_id
	if _ml_group_opt != null and not _ml_group_ids.is_empty():
		var g_idx := _ml_group_ids.find(anthro_bridge.selected_muscle_group)
		if g_idx >= 0 and g_idx < _ml_group_opt.item_count:
			_ml_group_opt.select(g_idx)
	if _ml_exc_slider != null:
		_ml_exc_slider.value = anthro_bridge.excitation
	if _ml_exc_spin != null:
		_ml_exc_spin.value = anthro_bridge.excitation
	if _ml_policy_opt != null and not _ml_policy_ids.is_empty():
		var p_idx := _ml_policy_ids.find(anthro_bridge.anthro_policy)
		if p_idx >= 0 and p_idx < _ml_policy_opt.item_count:
			_ml_policy_opt.select(p_idx)
	if _ml_weld_check != null:
		_ml_weld_check.button_pressed = anthro_bridge.pelvis_weld
	_syncing_ui = prev_sync


func _refresh_motor_lab_panel() -> void:
	_populate_motor_lab_muscle_groups()
	_populate_motor_lab_policies()
	_populate_motor_lab_showcase_clips()
	var st: Dictionary = anthro_bridge.get_state() if anthro_bridge != null else {
		"backend_label": "kinematic_preview",
		"anthro_mode": "kinematic_preview",
		"anthro_loaded": false,
		"anthro_wrap_points": 0,
		"anthro_policy": "manual",
		"policy_is_untrained": false,
		"policy_warning_text": "",
		"active_policy_info": {},
		"last_policy_upload_result": {},
		"anthro_realtime_ratio": 0.0,
		"anthro_peak_force_n": 0.0,
		"anthro_mean_activation": 0.0,
		"anthro_all_finite": true,
		"twitch_running": false,
		"twitch_steps_done": 0,
		"twitch_steps_target": 0,
		"joint_angles": {"elbow_r": 0.0, "shoulder_r": 0.0, "knee_r": 0.0, "ankle_r": 0.0, "index_mcp_r": 0.0},
		"status_message": "Anthro-01 Kinematic Preview",
	}

	for rid in _ml_robot_buttons.keys():
		var btn := _ml_robot_buttons[rid] as Button
		if btn != null:
			var sel := (str(rid) == _selected_motor_lab_robot)
			_style_chip_button(btn, COL_CYAN if sel else COL_BORDER, sel)

	if _ml_policy_opt != null and not _ml_policy_ids.is_empty():
		var cur_pol := str(st.get("anthro_policy", "manual"))
		var p_idx := _ml_policy_ids.find(cur_pol)
		if p_idx >= 0 and p_idx < _ml_policy_opt.item_count and _ml_policy_opt.selected != p_idx:
			var prev_s := _syncing_ui
			_syncing_ui = true
			_ml_policy_opt.select(p_idx)
			_syncing_ui = prev_s

	var backend_lbl := str(st.get("backend_label", "kinematic_preview"))
	var is_wasm := backend_lbl.begins_with("mujoco_wasm")
	if _ml_backend_label != null:
		_ml_backend_label.text = backend_lbl
		_ml_backend_label.add_theme_color_override("font_color", COL_EMERALD if is_wasm else COL_CYAN)
	if _ml_backend_pill != null:
		_ml_backend_pill.add_theme_stylebox_override(
			"panel",
			_make_panel_style(COL_BG_CARD, COL_EMERALD if is_wasm else COL_CYAN, 6, 1, 8, 3)
		)

	var is_untrained := bool(st.get("policy_is_untrained", false))
	var active_pol_id := str(st.get("anthro_policy", "manual"))
	if _ml_policy_warning_panel != null:
		_ml_policy_warning_panel.visible = is_untrained
	if _ml_policy_warning_label != null and is_untrained:
		_ml_policy_warning_label.text = str(st.get("policy_warning_text", AnthroBridge.SMOKE_POLICY_WARNING))

	var show_trained_badge := (active_pol_id != "manual" and not is_untrained)
	if _ml_policy_badge_panel != null:
		_ml_policy_badge_panel.visible = show_trained_badge
	if _ml_policy_badge_label != null and show_trained_badge:
		var pinfo: Dictionary = st.get("active_policy_info", {}) as Dictionary
		_ml_policy_badge_label.text = "Policy: %s | Quality: %s | %s steps | simulation_only: true" % [
			str(pinfo.get("id", active_pol_id)),
			str(pinfo.get("quality", "custom_uploaded")),
			AnthroBridge.format_steps_commas(int(pinfo.get("training_steps", 0))),
		]

	if _ml_policy_upload_status_label != null:
		var up_res: Variant = st.get("last_policy_upload_result", {})
		if up_res is Dictionary and not (up_res as Dictionary).is_empty():
			var ud := up_res as Dictionary
			if bool(ud.get("ok", false)):
				_ml_policy_upload_status_label.text = "Loaded '%s' (%s | %s steps | simulation_only: true)" % [
					str(ud.get("policy_id", "")),
					str(ud.get("quality", "custom_uploaded")),
					AnthroBridge.format_steps_commas(int(ud.get("training_steps", 0))),
				]
				_ml_policy_upload_status_label.add_theme_color_override("font_color", COL_EMERALD)
			else:
				_ml_policy_upload_status_label.text = "Rejected policy (%s): %s" % [
					str(ud.get("reason", "invalid_policy")),
					str(ud.get("error", "Validation failed")),
				]
				_ml_policy_upload_status_label.add_theme_color_override("font_color", COL_RED)
		else:
			_ml_policy_upload_status_label.text = "Client-side policy JSON drop-in (humanoid-robotics/anthro-policy/1, <= 16 MiB)."
			_ml_policy_upload_status_label.add_theme_color_override("font_color", COL_MUTED)

	if _ml_twitch_btn != null:
		var running := bool(st.get("twitch_running", false))
		_ml_twitch_btn.disabled = running
		_ml_twitch_btn.text = "Stepping (%d/%d)..." % [
			int(st.get("twitch_steps_done", 0)),
			int(st.get("twitch_steps_target", 1000)),
		] if running else "Twitch Test (2.0s)"

	var sc_st: Dictionary = st.get("showcase", {}) as Dictionary if st.get("showcase", null) is Dictionary else {}
	var sc_loaded := bool(sc_st.get("loaded", false))
	var sc_playing := bool(sc_st.get("playing", false))
	var sc_active := bool(sc_st.get("active", false))
	var sc_cid := str(sc_st.get("clip_id", ""))
	var sc_t := float(sc_st.get("time_s", 0.0))
	var sc_dur := float(sc_st.get("duration_s", 0.0))
	var sc_prog := float(sc_st.get("progress", 0.0))
	if _ml_showcase_clip_opt != null:
		_ml_showcase_clip_opt.disabled = not sc_loaded
		var sc_idx := _ml_showcase_clip_ids.find(sc_cid)
		if sc_idx >= 0 and sc_idx < _ml_showcase_clip_opt.item_count and _ml_showcase_clip_opt.selected != sc_idx:
			var prev_s := _syncing_ui
			_syncing_ui = true
			_ml_showcase_clip_opt.select(sc_idx)
			_syncing_ui = prev_s
	if _ml_showcase_play_btn != null:
		_ml_showcase_play_btn.disabled = not sc_loaded
		_ml_showcase_play_btn.text = "Pause Clip" if sc_playing else "Play Clip"
	if _ml_showcase_stop_btn != null:
		_ml_showcase_stop_btn.disabled = not (sc_loaded and (sc_active or sc_playing))
	if _ml_showcase_scrub_slider != null:
		_ml_showcase_scrub_slider.editable = sc_loaded and sc_dur > 0.0
		var prev_s := _syncing_ui
		_syncing_ui = true
		_ml_showcase_scrub_slider.value = clampf(sc_prog, 0.0, 1.0)
		_syncing_ui = prev_s
	if _ml_showcase_time_label != null:
		_ml_showcase_time_label.text = "%.2fs / %.2fs" % [sc_t, sc_dur]
	if _ml_showcase_meta_label != null:
		if sc_loaded:
			var cmeta: Dictionary = sc_st.get("active_clip_meta", {}) as Dictionary if sc_st.get("active_clip_meta", null) is Dictionary else {}
			var pnames: Array = cmeta.get("prop_names", []) as Array if cmeta.get("prop_names", null) is Array else []
			_ml_showcase_meta_label.text = (
				"Venue: %s | Controller: %s | Gravity: %.2fg | Covering: %s | Props: %d\n"
				+ "SIMULATION ONLY (physical_operation_authorized: false, wood_used: false)"
			) % [
				str(cmeta.get("venue_tag", "-")),
				_format_showcase_controller_label(str(cmeta.get("controller_type", ""))),
				float(cmeta.get("gravity_g", 1.0)),
				str(cmeta.get("covering", "none")),
				pnames.size(),
			]
			_ml_showcase_meta_label.add_theme_color_override("font_color", COL_EMERALD if sc_active else COL_MUTED)
		else:
			_ml_showcase_meta_label.text = "No vendored showcase-clips.json found (run tools/sync_anthro_showcase.py --remote)."
			_ml_showcase_meta_label.add_theme_color_override("font_color", COL_MUTED)

	if _ml_telemetry_label != null:
		var mode_str := str(st.get("anthro_mode", "kinematic_preview"))
		var rt_val := float(st.get("anthro_realtime_ratio", 0.0))
		var wraps := int(st.get("anthro_wrap_points", 0))
		var peak_f := float(st.get("anthro_peak_force_n", 0.0))
		var mean_act_pct := float(st.get("anthro_mean_activation", 0.0)) * 100.0
		var finite_txt := "OK" if bool(st.get("anthro_all_finite", true)) else "NON-FINITE"
		_ml_telemetry_label.text = (
			"Backend: %s   |   Mode: %s\n"
			+ "Sim Speed: %.2fx RT   |   Wrap Points: %d\n"
			+ "Peak Muscle Force: %.1f N   |   Mean Activation: %.1f%%\n"
			+ "Numerical State: %s   |   Policy: %s"
		) % [
			backend_lbl,
			mode_str,
			rt_val,
			wraps,
			peak_f,
			mean_act_pct,
			finite_txt,
			str(st.get("anthro_policy", "manual")),
		]

	if _ml_joints_label != null:
		var ja: Dictionary = st.get("joint_angles", {}) as Dictionary
		_ml_joints_label.text = (
			"elbow_r: %6.1f deg   |   shoulder_r: %6.1f deg\n"
			+ "knee_r:  %6.1f deg   |   ankle_r:    %6.1f deg\n"
			+ "index_mcp_r: %6.1f deg"
		) % [
			float(ja.get("elbow_r", 0.0)),
			float(ja.get("shoulder_r", 0.0)),
			float(ja.get("knee_r", 0.0)),
			float(ja.get("ankle_r", 0.0)),
			float(ja.get("index_mcp_r", 0.0)),
		]

	if _ml_status_label != null:
		_ml_status_label.text = str(st.get("status_message", ""))
	if _ml_refresh_hub_policies_btn != null:
		var hub_ready := hub_client != null and hub_client.is_hub_connected()
		_ml_refresh_hub_policies_btn.disabled = not hub_ready
		_ml_refresh_hub_policies_btn.tooltip_text = (
			"Refresh auto-discovered RTX 3080 RL policies from Local Settlement Hub"
			if hub_ready
			else HubClient.OFFLINE_ARTIFACT_HINT
		)
	_refresh_lab_experiment_strip("motor_lab")


# ==============================================================================
# Milestone 7 Task 8: Lab Workbench Drawer (Offline Hint + Native Desktop Hub)
# ==============================================================================

func _build_lab_workbench_modal() -> void:
	var outer := _create_modal_shell(
		"LabWorkbenchPanel",
		"lab_workbench",
		"LOCAL SETTLEMENT HUB - LAB WORKBENCH",
		COL_EMERALD,
		820.0,
		560.0
	)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 8)
	outer.add_child(top_row)

	var r_lbl := Label.new()
	r_lbl.text = "Repository:"
	r_lbl.add_theme_font_size_override("font_size", 12)
	r_lbl.add_theme_color_override("font_color", COL_MUTED)
	top_row.add_child(r_lbl)

	_wb_repo_opt = OptionButton.new()
	_wb_repo_opt.name = "WorkbenchRepoOption"
	_wb_repo_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wb_repo_opt.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < _wb_repo_ids.size():
			_selected_workbench_repo_id = _wb_repo_ids[idx]
			_wb_last_actions_sig = ""
			if hub_client != null:
				hub_client.set_workbench_state(true, _selected_workbench_repo_id)
			_refresh_lab_workbench_panel()
	)
	top_row.add_child(_wb_repo_opt)

	_wb_conn_badge = Label.new()
	_wb_conn_badge.name = "WorkbenchConnectionBadge"
	_wb_conn_badge.text = "offline_static"
	_wb_conn_badge.add_theme_font_size_override("font_size", 12)
	_wb_conn_badge.add_theme_color_override("font_color", COL_MUTED)
	top_row.add_child(_wb_conn_badge)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	outer.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	scroll.add_child(body)

	# 1. Offline / Static GitHub Pages Hint Card
	_wb_offline_card = PanelContainer.new()
	_wb_offline_card.name = "WorkbenchOfflineCard"
	_wb_offline_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_AMBER, 8, 1, 12, 10))
	body.add_child(_wb_offline_card)

	var off_vb := VBoxContainer.new()
	off_vb.add_theme_constant_override("separation", 6)
	_wb_offline_card.add_child(off_vb)

	_wb_offline_hint_label = Label.new()
	_wb_offline_hint_label.name = "WorkbenchOfflineHintLabel"
	_wb_offline_hint_label.text = HubClient.OFFLINE_WORKBENCH_HINT
	_wb_offline_hint_label.add_theme_font_size_override("font_size", 14)
	_wb_offline_hint_label.add_theme_color_override("font_color", COL_AMBER)
	_wb_offline_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	off_vb.add_child(_wb_offline_hint_label)

	var cmd_lbl := Label.new()
	cmd_lbl.text = "Quickstart command (runs locally with isolated git worktrees, zero changes to GitHub Pages):"
	cmd_lbl.add_theme_font_size_override("font_size", 12)
	cmd_lbl.add_theme_color_override("font_color", COL_MUTED)
	cmd_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	off_vb.add_child(cmd_lbl)

	_wb_offline_cmd_edit = LineEdit.new()
	_wb_offline_cmd_edit.name = "WorkbenchQuickstartCommand"
	_wb_offline_cmd_edit.text = HubClient.LOCAL_HUB_QUICKSTART_CMD
	_wb_offline_cmd_edit.editable = false
	off_vb.add_child(_wb_offline_cmd_edit)

	_wb_offline_facts_label = RichTextLabel.new()
	_wb_offline_facts_label.name = "WorkbenchOfflineFacts"
	_wb_offline_facts_label.bbcode_enabled = true
	_wb_offline_facts_label.fit_content = true
	_wb_offline_facts_label.scroll_active = false
	off_vb.add_child(_wb_offline_facts_label)

	# 2. Unauthenticated Sign-In Card (Native Desktop)
	_wb_auth_card = PanelContainer.new()
	_wb_auth_card.name = "WorkbenchAuthCard"
	_wb_auth_card.visible = false
	_wb_auth_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_CYAN, 8, 1, 12, 10))
	body.add_child(_wb_auth_card)

	var auth_vb := VBoxContainer.new()
	auth_vb.add_theme_constant_override("separation", 6)
	_wb_auth_card.add_child(auth_vb)

	var auth_title := Label.new()
	auth_title.text = "Sign In to Local Settlement Hub"
	auth_title.add_theme_font_size_override("font_size", 14)
	auth_title.add_theme_color_override("font_color", COL_CYAN)
	auth_vb.add_child(auth_title)

	var auth_row := HBoxContainer.new()
	auth_row.add_theme_constant_override("separation", 8)
	auth_vb.add_child(auth_row)

	_wb_token_input = LineEdit.new()
	_wb_token_input.name = "WorkbenchTokenInput"
	_wb_token_input.secret = true
	_wb_token_input.placeholder_text = "Paste owner.token from ~/.local/share/living-settlement-hub/owner.token"
	_wb_token_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	auth_row.add_child(_wb_token_input)

	var auth_btn := Button.new()
	auth_btn.name = "WorkbenchSignInButton"
	auth_btn.text = "Sign In"
	_style_chip_button(auth_btn, COL_EMERALD, true)
	auth_btn.pressed.connect(func() -> void:
		if hub_client != null and _wb_token_input != null:
			var raw_tok := _wb_token_input.text.strip_edges()
			_wb_token_input.text = ""
			var res := hub_client.login_with_token(raw_tok)
			if _wb_auth_status_label != null:
				_wb_auth_status_label.text = "Authenticating..." if bool(res.get("ok", false)) else str(res.get("error", "auth_failed"))
			_refresh_lab_workbench_panel()
	)
	auth_row.add_child(auth_btn)

	_wb_auth_status_label = Label.new()
	_wb_auth_status_label.add_theme_font_size_override("font_size", 11)
	_wb_auth_status_label.add_theme_color_override("font_color", COL_MUTED)
	auth_vb.add_child(_wb_auth_status_label)

	# 3. Live Connected Native Desktop Box
	_wb_live_box = VBoxContainer.new()
	_wb_live_box.name = "WorkbenchLiveBox"
	_wb_live_box.visible = false
	_wb_live_box.add_theme_constant_override("separation", 8)
	body.add_child(_wb_live_box)

	var git_card := PanelContainer.new()
	git_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	_wb_live_box.add_child(git_card)

	var git_vb := VBoxContainer.new()
	git_vb.add_theme_constant_override("separation", 6)
	git_card.add_child(git_vb)

	_wb_git_status_label = RichTextLabel.new()
	_wb_git_status_label.name = "WorkbenchGitStatus"
	_wb_git_status_label.bbcode_enabled = true
	_wb_git_status_label.fit_content = true
	_wb_git_status_label.scroll_active = false
	git_vb.add_child(_wb_git_status_label)

	var live_btn_row := HBoxContainer.new()
	live_btn_row.add_theme_constant_override("separation", 8)
	git_vb.add_child(live_btn_row)

	_wb_open_browser_btn = Button.new()
	_wb_open_browser_btn.name = "WorkbenchOpenInBrowserButton"
	_wb_open_browser_btn.text = "Open in Browser"
	_style_chip_button(_wb_open_browser_btn, COL_CYAN, true)
	_wb_open_browser_btn.pressed.connect(_on_workbench_open_in_browser_pressed)
	live_btn_row.add_child(_wb_open_browser_btn)

	var btn_refresh := Button.new()
	btn_refresh.text = "Refresh Hub"
	btn_refresh.pressed.connect(func() -> void:
		if hub_client != null:
			hub_client.refresh_all()
	)
	live_btn_row.add_child(btn_refresh)

	_wb_merge_btn = Button.new()
	_wb_merge_btn.name = "WorkbenchMergeButton"
	_wb_merge_btn.text = "Merge to Checkout"
	_style_chip_button(_wb_merge_btn, COL_AMBER, false)
	_wb_merge_btn.pressed.connect(func() -> void:
		if hub_client != null:
			var mres := hub_client.merge_repo(_selected_workbench_repo_id, false)
			if _wb_live_status_label != null:
				_wb_live_status_label.text = "Merge requested..." if bool(mres.get("ok", false)) else ("Merge refused: %s" % str(mres.get("detail", mres.get("error", "error"))))
	)
	live_btn_row.add_child(_wb_merge_btn)

	_wb_actions_box = VBoxContainer.new()
	_wb_actions_box.name = "WorkbenchActionsBox"
	_wb_actions_box.add_theme_constant_override("separation", 4)
	_wb_live_box.add_child(_wb_actions_box)

	var commit_card := PanelContainer.new()
	commit_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	_wb_live_box.add_child(commit_card)

	var c_vb := VBoxContainer.new()
	c_vb.add_theme_constant_override("separation", 6)
	commit_card.add_child(c_vb)

	var c_title := Label.new()
	c_title.text = "Commit Session to Worktree (settlement-sim/live)"
	c_title.add_theme_font_size_override("font_size", 12)
	c_title.add_theme_color_override("font_color", COL_CYAN)
	c_vb.add_child(c_title)

	_wb_commit_summary_input = LineEdit.new()
	_wb_commit_summary_input.name = "WorkbenchCommitSummary"
	_wb_commit_summary_input.placeholder_text = "Session summary (required)..."
	c_vb.add_child(_wb_commit_summary_input)

	_wb_commit_notes_input = LineEdit.new()
	_wb_commit_notes_input.name = "WorkbenchCommitNotes"
	_wb_commit_notes_input.placeholder_text = "Optional notes..."
	c_vb.add_child(_wb_commit_notes_input)

	_wb_commit_btn = Button.new()
	_wb_commit_btn.name = "WorkbenchCommitSessionButton"
	_wb_commit_btn.text = "Commit Session"
	_style_chip_button(_wb_commit_btn, COL_EMERALD, true)
	_wb_commit_btn.pressed.connect(func() -> void:
		if hub_client != null and _wb_commit_summary_input != null:
			var sum_txt := _wb_commit_summary_input.text.strip_edges()
			var notes_txt := _wb_commit_notes_input.text.strip_edges() if _wb_commit_notes_input != null else ""
			var cres := hub_client.commit_session(_selected_workbench_repo_id, sum_txt, notes_txt)
			if bool(cres.get("ok", false)):
				_wb_commit_summary_input.text = ""
				if _wb_commit_notes_input != null:
					_wb_commit_notes_input.text = ""
			if _wb_live_status_label != null:
				_wb_live_status_label.text = "Session committed." if bool(cres.get("ok", false)) else str(cres.get("error", "commit_failed"))
	)
	c_vb.add_child(_wb_commit_btn)

	_wb_live_status_label = Label.new()
	_wb_live_status_label.name = "WorkbenchLiveStatus"
	_wb_live_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_wb_live_status_label.add_theme_font_size_override("font_size", 11)
	_wb_live_status_label.add_theme_color_override("font_color", COL_MUTED)
	_wb_live_box.add_child(_wb_live_status_label)

	# 4. Multi-Repo Sync & Promotion Status Summary Card (works offline via pins & live via Hub)
	var sync_card := PanelContainer.new()
	_wb_sync_card = sync_card
	sync_card.name = "WorkbenchSyncCard"
	sync_card.focus_mode = Control.FOCUS_ALL
	sync_card.accessibility_name = "Multi-Repo Sync and Promotion Status"
	var sync_style_normal := _make_panel_style(COL_BG_CARD, COL_CYAN, 8, 1, 12, 8)
	var sync_style_focused := _make_panel_style(COL_BG_CARD, COL_CYAN, 8, 2, 12, 8)
	sync_card.add_theme_stylebox_override("panel", sync_style_normal)
	sync_card.focus_entered.connect(func() -> void: sync_card.add_theme_stylebox_override("panel", sync_style_focused))
	sync_card.focus_exited.connect(func() -> void: sync_card.add_theme_stylebox_override("panel", sync_style_normal))
	body.add_child(sync_card)

	var sync_vb := VBoxContainer.new()
	sync_vb.add_theme_constant_override("separation", 6)
	sync_card.add_child(sync_vb)

	var sync_hdr_row := HBoxContainer.new()
	sync_hdr_row.add_theme_constant_override("separation", 8)
	sync_vb.add_child(sync_hdr_row)

	var sync_title := Label.new()
	sync_title.name = "WorkbenchSyncTitle"
	sync_title.text = "MULTI-REPO SYNC & PROMOTION STATUS (%d PINNED LABS)" % RobotFleetSim.get_pinned_companion_repo_ids().size()
	sync_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sync_title.add_theme_font_size_override("font_size", 12)
	sync_title.add_theme_color_override("font_color", COL_CYAN)
	sync_hdr_row.add_child(sync_title)
	_wb_sync_title_label = sync_title

	_wb_sync_refresh_btn = Button.new()
	_wb_sync_refresh_btn.name = "WorkbenchRefreshSyncBtn"
	_wb_sync_refresh_btn.text = "Refresh Sync"
	_style_chip_button(_wb_sync_refresh_btn, COL_CYAN, false)
	_wb_sync_refresh_btn.pressed.connect(func() -> void:
		if hub_client != null and hub_client.is_hub_connected():
			hub_client.fetch_sync_status()
			hub_client.fetch_promotions()
		_refresh_lab_workbench_panel()
	)
	sync_hdr_row.add_child(_wb_sync_refresh_btn)

	_wb_open_sync_tab_btn = Button.new()
	_wb_open_sync_tab_btn.name = "WorkbenchOpenSyncTabBtn"
	_wb_open_sync_tab_btn.text = "Open Sync & Promotion Tab"
	_style_chip_button(_wb_open_sync_tab_btn, COL_EMERALD, false)
	_wb_open_sync_tab_btn.pressed.connect(func() -> void:
		if hub_client != null:
			hub_client.open_web_workbench(_selected_workbench_repo_id, "sync")
	)
	sync_hdr_row.add_child(_wb_open_sync_tab_btn)

	_wb_sync_summary_label = RichTextLabel.new()
	_wb_sync_summary_label.name = "WorkbenchSyncSummaryLabel"
	_wb_sync_summary_label.bbcode_enabled = true
	_wb_sync_summary_label.fit_content = true
	_wb_sync_summary_label.scroll_active = false
	_wb_sync_summary_label.mouse_filter = Control.MOUSE_FILTER_PASS
	sync_vb.add_child(_wb_sync_summary_label)

	_populate_workbench_repo_selectors()
	_refresh_workbench_sync_summary(false)


func _populate_workbench_repo_selectors() -> void:
	var repos: Array[Dictionary] = []
	if hub_client != null:
		repos = hub_client.get_all_repos()
	if repos.is_empty():
		for item in HubClient.STATIC_REPO_CATALOG:
			repos.append(item)

	var new_ids: Array[String] = []
	for r in repos:
		new_ids.append(str(r.get("id", "")))

	if _wb_repo_opt != null and new_ids != _wb_repo_ids:
		_wb_repo_ids = new_ids.duplicate()
		_wb_repo_opt.clear()
		for r in repos:
			_wb_repo_opt.add_item("%s [%s]" % [str(r.get("title", r.get("id", ""))), str(r.get("zone_id", ""))])
	if _bio_wb_repo_opt != null and new_ids != _bio_wb_repo_ids:
		_bio_wb_repo_ids = new_ids.duplicate()
		_bio_wb_repo_opt.clear()
		for r in repos:
			_bio_wb_repo_opt.add_item("%s (%s)" % [str(r.get("id", "")), str(r.get("zone_id", ""))])

	var sel_idx := _wb_repo_ids.find(_selected_workbench_repo_id)
	if sel_idx < 0 and not _wb_repo_ids.is_empty():
		sel_idx = 0
		_selected_workbench_repo_id = _wb_repo_ids[0]
	if _wb_repo_opt != null and sel_idx >= 0 and _wb_repo_opt.selected != sel_idx:
		_wb_repo_opt.select(sel_idx)
	if _bio_wb_repo_opt != null and sel_idx >= 0 and _bio_wb_repo_opt.selected != sel_idx:
		_bio_wb_repo_opt.select(sel_idx)


func _on_workbench_open_in_browser_pressed() -> void:
	if hub_client == null:
		return
	var repo := hub_client.get_repo(_selected_workbench_repo_id)
	var url := str(repo.get("lab_url", "")).strip_edges()
	if not HubClient.validate_shell_open_url(url, hub_client.hub_base_url, hub_client.allow_lan):
		show_toast("Refused non-loopback or invalid lab URL.", true)
		return
	OS.shell_open(url)
	show_toast("Opened %s in browser." % _selected_workbench_repo_id, false)


func _refresh_lab_workbench_panel() -> void:
	_populate_workbench_repo_selectors()
	var h_state := hub_client.connection_state if hub_client != null else "offline_static"
	if _wb_conn_badge != null:
		_wb_conn_badge.text = h_state
		var col := COL_EMERALD if h_state == "connected" else (COL_AMBER if h_state == "unauthenticated" or h_state == "reconnecting" else COL_MUTED)
		_wb_conn_badge.add_theme_color_override("font_color", col)

	var repo: Dictionary = hub_client.get_repo(_selected_workbench_repo_id) if hub_client != null else {}
	var is_offline := (h_state == "offline_static")
	var is_unauth := (h_state == "unauthenticated")
	var is_live := (not is_offline and not is_unauth)

	if _wb_offline_card != null:
		_wb_offline_card.visible = is_offline
	if _wb_auth_card != null:
		_wb_auth_card.visible = is_unauth
	if _wb_live_box != null:
		_wb_live_box.visible = is_live

	if is_offline and _wb_offline_facts_label != null:
		var title := _escape_bbcode(str(repo.get("title", _selected_workbench_repo_id)))
		var zone := _escape_bbcode(str(repo.get("zone_id", "")))
		var desc := _escape_bbcode(str(repo.get("description", "")))
		var ui_kind := _escape_bbcode(str(repo.get("ui_kind", "cli")))
		var lines: Array[String] = [
			"[b]%s[/b] ([color=#38bdf8]%s[/color] | UI: %s)" % [title, zone, ui_kind],
			desc,
		]
		var akeys: Variant = repo.get("anchor_keys", [])
		if akeys is Array and not (akeys as Array).is_empty() and hub_client != null and hub_client.live_overlay != null:
			lines.append("[b]Pinned Catalog Anchors:[/b]")
			for ak_var in (akeys as Array):
				var ak := str(ak_var)
				var aval: Variant = hub_client.live_overlay.get_anchor(ak, null)
				if aval != null:
					lines.append("  - %s = %s" % [_escape_bbcode(ak), _escape_bbcode(str(aval))])
		var rendered_facts := "\n".join(lines)
		if _wb_offline_facts_label.text != rendered_facts:
			_wb_offline_facts_label.text = rendered_facts
		_refresh_workbench_sync_summary(false)
		return

	if is_unauth and _wb_auth_status_label != null:
		if hub_client != null and not hub_client.last_error.is_empty():
			_wb_auth_status_label.text = "Sign-in failed: %s" % hub_client.last_error
		elif _wb_auth_status_label.text.begins_with("Sign-in failed:"):
			_wb_auth_status_label.text = ""
		_refresh_workbench_sync_summary(false)

	if is_live and _wb_git_status_label != null:
		var is_owner := (hub_client != null and hub_client.authenticated and hub_client.role == "owner")
		var u_branch := str(repo.get("user_branch", "-")) if repo.get("user_branch", null) != null else "-"
		var u_head := str(repo.get("user_head", "-")).left(8) if repo.get("user_head", null) != null else "-"
		var s_head := str(repo.get("sim_head", "-")).left(8) if repo.get("sim_head", null) != null else "-"
		var sync_st := str(repo.get("sync_state", "unknown"))
		var dirty_txt := "dirty" if bool(repo.get("user_dirty", false)) else "clean"
		var ahead_n := int(repo.get("ahead", 0))
		var behind_n := int(repo.get("behind", 0))
		var err_str := str(repo.get("last_error", "")) if repo.get("last_error", null) != null else ""
		var lines_live: Array[String] = [
			"[b]%s[/b]  |  Sync: [color=#22c55e]%s[/color]" % [_escape_bbcode(str(repo.get("title", _selected_workbench_repo_id))), _escape_bbcode(sync_st)],
			"Branch: %s (%s)  |  User HEAD: %s  |  Sim HEAD: %s  |  +%d / -%d" % [_escape_bbcode(u_branch), dirty_txt, _escape_bbcode(u_head), _escape_bbcode(s_head), ahead_n, behind_n],
		]
		if not err_str.is_empty():
			lines_live.append("[color=#ef4444]Error: %s[/color]" % _escape_bbcode(err_str))
		var rendered_git := "\n".join(lines_live)
		if _wb_git_status_label.text != rendered_git:
			_wb_git_status_label.text = rendered_git

		if _wb_open_browser_btn != null:
			var lurl := str(repo.get("lab_url", ""))
			_wb_open_browser_btn.disabled = lurl.is_empty()
		if _wb_merge_btn != null:
			_wb_merge_btn.disabled = not is_owner
		if _wb_commit_btn != null:
			_wb_commit_btn.disabled = not is_owner
		if _wb_commit_summary_input != null:
			_wb_commit_summary_input.editable = is_owner
		if _wb_commit_notes_input != null:
			_wb_commit_notes_input.editable = is_owner

		if _wb_actions_box != null:
			var actions: Variant = repo.get("actions", [])
			var act_ids: Array[String] = []
			if actions is Array:
				for a_var in (actions as Array):
					if a_var is Dictionary:
						act_ids.append(str((a_var as Dictionary).get("id", "")))
			var role_sig := hub_client.role if hub_client != null else ""
			var sig := "%s:%s:%s:%s" % [_selected_workbench_repo_id, role_sig, str(is_owner), ",".join(act_ids)]
			if sig != _wb_last_actions_sig:
				_wb_last_actions_sig = sig
				for ch in _wb_actions_box.get_children():
					_wb_actions_box.remove_child(ch)
					ch.queue_free()
				if actions is Array and not (actions as Array).is_empty():
					var ahdr := Label.new()
					ahdr.text = "Allowlisted Actions:"
					ahdr.add_theme_font_size_override("font_size", 12)
					ahdr.add_theme_color_override("font_color", COL_CYAN)
					_wb_actions_box.add_child(ahdr)
					var arow := HFlowContainer.new()
					arow.add_theme_constant_override("h_separation", 6)
					arow.add_theme_constant_override("v_separation", 6)
					_wb_actions_box.add_child(arow)
					for a_var in (actions as Array):
						if not (a_var is Dictionary):
							continue
						var ad := a_var as Dictionary
						var aid := str(ad.get("id", ""))
						var albl := str(ad.get("label", aid))
						var abtn := Button.new()
						abtn.text = albl
						abtn.disabled = not is_owner
						_style_chip_button(abtn, COL_CYAN, false)
						abtn.pressed.connect(func() -> void:
							if hub_client != null:
								var ares := hub_client.trigger_action(_selected_workbench_repo_id, aid, {})
								if _wb_live_status_label != null:
									_wb_live_status_label.text = "Running %s..." % aid if bool(ares.get("ok", false)) else str(ares.get("error", "action_failed"))
						)
						arow.add_child(abtn)
		_refresh_workbench_sync_summary(true)


func _refresh_workbench_sync_summary(is_live: bool) -> void:
	if _wb_sync_refresh_btn != null:
		_wb_sync_refresh_btn.disabled = not (is_live and hub_client != null and hub_client.is_hub_connected())
	if _wb_open_sync_tab_btn != null:
		_wb_open_sync_tab_btn.visible = OS.has_feature("web")
		_wb_open_sync_tab_btn.disabled = not (is_live and hub_client != null and hub_client.is_hub_connected())
	if _wb_sync_summary_label == null:
		return

	var lines: Array[String] = []
	var live_payload: Dictionary = hub_client.get_sync_status() if (is_live and hub_client != null) else {}
	var live_rows: Variant = live_payload.get("repos", [])
	if is_live and live_rows is Array and not (live_rows as Array).is_empty():
		var summary_d: Dictionary = live_payload.get("summary", {}) if live_payload.get("summary", null) is Dictionary else {}
		lines.append(
			"[b]Live Hub Sync:[/b] %d pinned labs | %d intake-ready | %d promoted contributions" % [
				int(summary_d.get("pinned_repos", 0)),
				int(summary_d.get("intake_ready", 0)),
				int(summary_d.get("total_promotions", 0)),
			]
		)
		for row_var in (live_rows as Array):
			if not (row_var is Dictionary):
				continue
			var row := row_var as Dictionary
			if not bool(row.get("pinned", false)):
				continue
			var rid := str(row.get("repo_id", ""))
			var pin_s := str(row.get("pinned_sha", "")).left(8)
			var drift := str(row.get("drift_state", "unknown"))
			var intake := "ready" if bool(row.get("intake_ready", false)) else "pending"
			var prom_n := maxi(int(row.get("promoted_count", 0)), int(row.get("ledger_promotion_count", 0)))
			var col := "#22c55e" if drift == "pinned" else ("#f59e0b" if drift != "missing" else "#ef4444")
			lines.append(
				"  - [b]%s[/b]: pin %s | drift [color=%s]%s[/color] | intake %s | promoted %d" % [
					_escape_bbcode(rid),
					_escape_bbcode(pin_s if not pin_s.is_empty() else "-"),
					col,
					_escape_bbcode(drift),
					intake,
					prom_n,
				]
			)
	else:
		var synced_ids: Array[String] = RobotFleetSim.get_pinned_companion_repo_ids()
		for off_line in _format_offline_wb_sync_lines(synced_ids):
			lines.append(off_line)
	var rendered := "\n".join(lines)
	if _wb_sync_summary_label.text != rendered:
		_wb_sync_summary_label.text = rendered
		_pinned_evidence_dirty = true
	if _wb_sync_card != null:
		_wb_sync_card.accessibility_description = _wb_sync_summary_label.get_parsed_text()


static func _format_offline_wb_sync_lines(synced_ids: Array[String]) -> PackedStringArray:
	var out := PackedStringArray()
	out.append("[b]Offline Pinned Companion Labs (Outside->Inside manifests):[/b]")
	if synced_ids.is_empty():
		out.append("  - (no offline companion pin manifests available)")
		return out
	for rid in synced_ids:
		var sha := RobotFleetSim.read_pinned_companion_repo_sha(rid)
		var short_s := sha.left(8) if not sha.is_empty() else "unpinned"
		var dirs: Array[String] = (
			RobotFleetSim.get_allowed_promotion_directions(rid)
			if RobotFleetSim.REPO_PROMOTION_DIRECTIONS.has(rid)
			else ([] as Array[String])
		)
		var dir_txt := ", ".join(dirs) if not dirs.is_empty() else "read-only pin"
		out.append(
			"  - [b]%s[/b]: pin [color=#38bdf8]%s[/color] | directions: %s" % [
				_escape_bbcode(rid),
				_escape_bbcode(short_s),
				_escape_bbcode(dir_txt),
			]
		)
	return out


static func _is_printable_ascii(s: String) -> bool:
	for i in range(s.length()):
		var code := s.unicode_at(i)
		if code < 32 or code > 126:
			return false
	return true


static func _safe_int_str(d: Dictionary, key: String, unavailable: String = "n/a") -> String:
	var v: Variant = d.get(key, null)
	if typeof(v) == TYPE_INT:
		return str(int(v))
	if typeof(v) == TYPE_FLOAT:
		var fv := float(v)
		if is_finite(fv) and absf(fv) <= 9.0e15 and fv == floor(fv):
			return str(int(fv))
	return unavailable


static func _safe_float_str(d: Dictionary, key: String, fmt: String = "%.4f", unavailable: String = "n/a") -> String:
	var v: Variant = d.get(key, null)
	if typeof(v) == TYPE_INT:
		return fmt % float(v)
	if typeof(v) == TYPE_FLOAT:
		var fv := float(v)
		if is_finite(fv):
			return fmt % fv
	return unavailable


static func _safe_bool_str(d: Dictionary, key: String, unavailable: String = "unknown") -> String:
	var v: Variant = d.get(key, null)
	if typeof(v) == TYPE_BOOL:
		return "true" if bool(v) else "false"
	return unavailable


static func _safe_str(d: Dictionary, key: String, fallback: String = "") -> String:
	var v: Variant = d.get(key, null)
	if typeof(v) == TYPE_STRING:
		var s := str(v).strip_edges()
		if not s.is_empty() and _is_printable_ascii(s):
			return s
	return fallback


static func _short_pin_sha(summary: Dictionary) -> String:
	var raw := _safe_str(summary, "source_commit_sha", "")
	return raw.left(8) if not raw.is_empty() else "unpinned"


static func _safety_boundaries_dict(domain_summary: Dictionary) -> Dictionary:
	var sb_var: Variant = domain_summary.get("safety_boundaries", null)
	return sb_var as Dictionary if sb_var is Dictionary else {}


func _create_pinned_evidence_card(
	card_name: String, label_name: String, bbcode_text: String, accessible_name: String = ""
) -> PanelContainer:
	var card := PanelContainer.new()
	card.name = card_name
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.focus_mode = Control.FOCUS_ALL
	card.accessibility_name = accessible_name if not accessible_name.is_empty() else card_name
	var style_normal := _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 5)
	var style_focused := _make_panel_style(COL_BG_CARD, COL_CYAN, 6, 2, 10, 5)
	card.add_theme_stylebox_override("panel", style_normal)
	card.focus_entered.connect(func() -> void: card.add_theme_stylebox_override("panel", style_focused))
	card.focus_exited.connect(func() -> void: card.add_theme_stylebox_override("panel", style_normal))
	var lbl := RichTextLabel.new()
	lbl.name = label_name
	lbl.bbcode_enabled = true
	lbl.fit_content = true
	lbl.scroll_active = false
	lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	lbl.add_theme_font_size_override("normal_font_size", 11)
	lbl.add_theme_font_size_override("bold_font_size", 11)
	lbl.text = bbcode_text
	card.accessibility_description = lbl.get_parsed_text()
	card.add_child(lbl)
	_pinned_card_labels[label_name] = lbl
	_pinned_evidence_dirty = true
	return card


func get_pinned_evidence_summary() -> Dictionary:
	_ensure_ui_built()
	if not _pinned_evidence_dirty and not _pinned_evidence_cache.is_empty():
		return _pinned_evidence_cache.duplicate(true)

	var pinned_ids: Array[String] = RobotFleetSim.get_pinned_companion_repo_ids()
	var label_names: Array[String] = []
	for k in _pinned_card_labels.keys():
		label_names.append(str(k))
	label_names.sort()

	var cards: Dictionary = {}
	var all_cards_populated := not label_names.is_empty()
	var all_cards_pure_ascii := not label_names.is_empty()
	var all_cards_resolved := not label_names.is_empty()
	for lbl_name in label_names:
		var lbl_var: Variant = _pinned_card_labels.get(lbl_name, null)
		var lbl: RichTextLabel = lbl_var as RichTextLabel if lbl_var is RichTextLabel else null
		var raw_txt := lbl.text if lbl != null else ""
		var plain_txt := lbl.get_parsed_text() if lbl != null else ""
		var non_empty := not plain_txt.strip_edges().is_empty()
		var pure_ascii := non_empty and _is_printable_ascii(raw_txt.replace("\n", " "))
		var has_unavail := plain_txt.to_lower().contains("offline pin unavailable")
		if not non_empty:
			all_cards_populated = false
		if not pure_ascii:
			all_cards_pure_ascii = false
		if not non_empty or has_unavail:
			all_cards_resolved = false
		cards[lbl_name] = {
			"nonEmpty": non_empty,
			"pureAscii": pure_ascii,
			"hasUnavailableFallback": has_unavail,
			"charLength": plain_txt.length(),
			"text": plain_txt,
		}

	var wb_title_text := _wb_sync_title_label.text if _wb_sync_title_label != null else ""
	var wb_raw := _wb_sync_summary_label.text if _wb_sync_summary_label != null else ""
	var wb_plain := _wb_sync_summary_label.get_parsed_text() if _wb_sync_summary_label != null else ""
	var wb_non_empty := not wb_plain.strip_edges().is_empty()
	var wb_pure_ascii := wb_non_empty and _is_printable_ascii(wb_raw.replace("\n", " "))
	var wb_lower := wb_plain.to_lower()
	var wb_has_unpinned := (
		wb_lower.contains("unpinned")
		or wb_lower.contains("no offline companion pin manifests available")
	)
	_pinned_evidence_cache = {
		"pinnedLabCount": pinned_ids.size(),
		"cardCount": cards.size(),
		"allCardsPopulated": all_cards_populated,
		"allCardsPureAscii": all_cards_pure_ascii,
		"allCardsResolved": all_cards_resolved,
		"cards": cards,
		"workbenchHeader": wb_title_text,
		"workbenchHeaderMatchesPinnedCount": (
			pinned_ids.size() > 0 and wb_title_text.contains("%d PINNED LABS" % pinned_ids.size())
		),
		"workbenchSummaryNonEmpty": wb_non_empty,
		"workbenchSummaryPureAscii": wb_pure_ascii,
		"workbenchSummaryHasUnpinnedFallback": wb_has_unpinned,
		"workbenchSummaryText": wb_plain,
	}
	_pinned_evidence_dirty = false
	return _pinned_evidence_cache.duplicate(true)


static func _format_bioprint_pinned_bbcode_from(bp: Dictionary) -> String:
	var lines: Array[String] = ["[b]Pinned Companion Study: Bioprinting Workbench (Read-Only Offline Pin)[/b]"]
	if not bp.is_empty():
		var va: Dictionary = bp.get("verified_anchors", {}) if bp.get("verified_anchors", null) is Dictionary else {}
		var ds: Dictionary = bp.get("domain_summary", {}) if bp.get("domain_summary", null) is Dictionary else {}
		var sb := _safety_boundaries_dict(ds)
		var sha := _short_pin_sha(bp)
		var gpu_suffix := ""
		if va.has("bioprint_gpu_study_count"):
			gpu_suffix = " | %s synthetic GPU studies (not_wet_lab_validated: %s)" % [
				_safe_int_str(va, "bioprint_gpu_study_count"),
				_safe_bool_str(sb, "not_wet_lab_validated"),
			]
		lines.append(
			"  - [b]bioprinting-workbench[/b] (%s): %s hypotheses, %s exchange artifacts, %s queries%s | review: %s | claimsPrintability: %s, biologicalMaterialPresent: %s, simulation-only" % [
				_escape_bbcode(sha),
				_safe_int_str(va, "bioprint_hypothesis_count"),
				_safe_int_str(va, "bioprint_exchange_artifact_count"),
				_safe_int_str(va, "bioprint_exchange_query_count"),
				gpu_suffix,
				_escape_bbcode(_safe_str(ds, "publication_review_status", "unknown")),
				_safe_bool_str(sb, "claimsPrintability"),
				_safe_bool_str(sb, "biologicalMaterialPresent"),
			]
		)
	else:
		lines.append("  - [b]bioprinting-workbench[/b]: (offline pin unavailable)")
	return "\n".join(lines)


func _format_bioprint_pinned_bbcode() -> String:
	return _format_bioprint_pinned_bbcode_from(
		RobotFleetSim.read_pinned_companion_summary("bioprinting-workbench")
	)


static func _format_diaper_pinned_bbcode_from(dcm: Dictionary) -> String:
	var lines: Array[String] = ["[b]Pinned Companion Study: Diaper-Changing Machines (Read-Only Offline Pin)[/b]"]
	if not dcm.is_empty():
		var va: Dictionary = dcm.get("verified_anchors", {}) if dcm.get("verified_anchors", null) is Dictionary else {}
		var ds: Dictionary = dcm.get("domain_summary", {}) if dcm.get("domain_summary", null) is Dictionary else {}
		var sb := _safety_boundaries_dict(ds)
		var sha := _short_pin_sha(dcm)
		var codes_suffix := ""
		var codes_raw: Variant = ds.get("machine_codes", [])
		if codes_raw is Array and (codes_raw as Array).size() >= 2:
			var first_code := _safe_str({"c": (codes_raw as Array)[0]}, "c", "")
			var last_code := _safe_str({"c": (codes_raw as Array)[(codes_raw as Array).size() - 1]}, "c", "")
			if not first_code.is_empty() and not last_code.is_empty():
				codes_suffix = " (%s-%s)" % [_escape_bbcode(first_code), _escape_bbcode(last_code)]
		lines.append(
			"  - [b]diaper-changing-machines[/b] (%s): %s concepts%s | Tier A %s auto / %s zero-elec, B %s, C %s | %s/%s MuJoCo %s BTP test-rig rehearsals, %s fault scenarios (%s)" % [
				_escape_bbcode(sha),
				_safe_int_str(va, "dcm_machine_count"),
				codes_suffix,
				_safe_int_str(va, "dcm_tier_a_automated_count"),
				_safe_int_str(va, "dcm_tier_a_zero_elec_count"),
				_safe_int_str(va, "dcm_tier_b_count"),
				_safe_int_str(va, "dcm_tier_c_count"),
				_safe_int_str(va, "dcm_btp_rehearsal_passed"),
				_safe_int_str(va, "dcm_btp_rehearsal_total"),
				_escape_bbcode(_safe_str(ds, "mujoco_version", "unknown")),
				_safe_int_str(va, "dcm_closed_loop_fault_scenario_count"),
				_escape_bbcode(_safe_str(ds, "overall_closed_loop_status", "unknown")),
			]
		)
		lines.append(
			"  - Safety boundary: hardware_status: %s | simulation_only: %s | physical_operation_authorized: %s" % [
				_escape_bbcode(_safe_str(sb, "hardware_status", "unknown")),
				_safe_bool_str(sb, "simulation_only"),
				_safe_bool_str(sb, "physical_operation_authorized"),
			]
		)
	else:
		lines.append("  - [b]diaper-changing-machines[/b]: (offline pin unavailable)")
	return "\n".join(lines)


func _format_diaper_pinned_bbcode() -> String:
	return _format_diaper_pinned_bbcode_from(
		RobotFleetSim.read_pinned_companion_summary("diaper-changing-machines")
	)


static func _format_regen_and_anagen_pinned_bbcode_from(regen: Dictionary, anagen: Dictionary) -> String:
	var lines: Array[String] = ["[b]Pinned Companion Regen Lab Studies (Read-Only Offline Pins)[/b]"]
	if not regen.is_empty():
		var r_va: Dictionary = regen.get("verified_anchors", {}) if regen.get("verified_anchors", null) is Dictionary else {}
		var r_ds: Dictionary = regen.get("domain_summary", {}) if regen.get("domain_summary", null) is Dictionary else {}
		var r_sb := _safety_boundaries_dict(r_ds)
		var r_sha := _short_pin_sha(regen)
		lines.append(
			"  - [b]regen-workbench[/b] (%s): %s virtual-cell adapters (%s unique IDs) | tier ceiling: %s | confirmatory: %s, non-clinical, remote_exec: %s" % [
				_escape_bbcode(r_sha),
				_safe_int_str(r_va, "regen_virtual_cell_adapter_count"),
				_safe_int_str(r_va, "regen_unique_adapter_ids"),
				_escape_bbcode(_safe_str(r_ds, "evidence_tier_ceiling", "unknown")),
				_safe_bool_str(r_sb, "confirmatory_claim_allowed"),
				_safe_bool_str(r_sb, "remote_execution_via_desk_allowed"),
			]
		)
	else:
		lines.append("  - [b]regen-workbench[/b]: (offline pin unavailable)")
	if not anagen.is_empty():
		var a_va: Dictionary = anagen.get("verified_anchors", {}) if anagen.get("verified_anchors", null) is Dictionary else {}
		var a_ds: Dictionary = anagen.get("domain_summary", {}) if anagen.get("domain_summary", null) is Dictionary else {}
		var a_sb := _safety_boundaries_dict(a_ds)
		var a_sha := _short_pin_sha(anagen)
		var as_of := _safe_str(a_ds, "as_of_date", "")
		var as_of_suffix := (" (as of %s)" % _escape_bbcode(as_of)) if not as_of.is_empty() else ""
		lines.append(
			"  - [b]anagen[/b] (%s): %s (%s; %s trials, %s sources) | atlas 2026-09-28: %s, 2026-11-12: %s | imminent <=30d: %s deadlines%s | authorizing: %s, non-clinical, owner approval required" % [
				_escape_bbcode(a_sha),
				_escape_bbcode(_safe_str(a_ds, "vdphl01_id", "unknown")),
				_escape_bbcode(_safe_str(a_ds, "vdphl01_status", "unknown")),
				_safe_int_str(a_va, "anagen_vdphl01_registry_study_count"),
				_safe_int_str(a_va, "anagen_vdphl01_source_count"),
				_safe_int_str(a_va, "anagen_atlas_2026_09_28_entries"),
				_safe_int_str(a_va, "anagen_atlas_2026_11_12_entries"),
				_safe_int_str(a_va, "anagen_imminent_deadlines_30d"),
				as_of_suffix,
				_safe_bool_str(a_sb, "authorizing"),
			]
		)
	else:
		lines.append("  - [b]anagen[/b]: (offline pin unavailable)")
	return "\n".join(lines)


func _format_regen_and_anagen_pinned_bbcode() -> String:
	return _format_regen_and_anagen_pinned_bbcode_from(
		RobotFleetSim.read_pinned_companion_summary("regen-workbench"),
		RobotFleetSim.read_pinned_companion_summary("anagen")
	)


static func _format_bio_wing_pinned_bbcode_from(
	awm: Dictionary,
	iris: Dictionary,
	beh: Dictionary = {},
	gca: Dictionary = {}
) -> String:
	var lines: Array[String] = ["[b]Pinned Companion Bio-Wing Evidence (Read-Only Offline Pins)[/b]"]
	if not awm.is_empty():
		var a_va: Dictionary = awm.get("verified_anchors", {}) if awm.get("verified_anchors", null) is Dictionary else {}
		var a_sha := _short_pin_sha(awm)
		lines.append(
			"  - [b]artificial-womb-models[/b] (%s): D29 Atlas %s sources, %s stages, %s transitions, %s claims, %s reqs | mean svc %s | simulation-only, non-clinical" % [
				_escape_bbcode(a_sha),
				_safe_int_str(a_va, "awm_source_count"),
				_safe_int_str(a_va, "awm_stage_count"),
				_safe_int_str(a_va, "awm_transition_count"),
				_safe_int_str(a_va, "awm_claim_count"),
				_safe_int_str(a_va, "awm_requirement_count"),
				_safe_float_str(a_va, "womb_mean_service_fraction", "%.4f"),
			]
		)
	else:
		lines.append("  - [b]artificial-womb-models[/b]: (offline pin unavailable)")
	if not iris.is_empty():
		var i_va: Dictionary = iris.get("verified_anchors", {}) if iris.get("verified_anchors", null) is Dictionary else {}
		var i_ds: Dictionary = iris.get("domain_summary", {}) if iris.get("domain_summary", null) is Dictionary else {}
		var i_sb := _safety_boundaries_dict(i_ds)
		var i_sha := _short_pin_sha(iris)
		var w29_suffix := ""
		if i_va.has("iris_bace_wave29_output_count"):
			w29_suffix = " | Wave 29: %s audit outputs, native_gate_cleared: %s" % [
				_safe_int_str(i_va, "iris_bace_wave29_output_count"),
				_safe_bool_str(i_sb, "native_gate_cleared"),
			]
		lines.append(
			"  - [b]reversible-iris-color-change[/b] (%s): MST %s probes | BACE triage %s rows (%s eligible / %s excluded) | assay: %s%s | non-clinical, candidate_promotion_allowed: %s" % [
				_escape_bbcode(i_sha),
				_safe_int_str(i_va, "iris_mst_probe_count"),
				_safe_int_str(i_va, "iris_bace_triage_library_rows"),
				_safe_int_str(i_va, "iris_bace_triage_docking_eligible"),
				_safe_int_str(i_va, "iris_bace_triage_docking_excluded"),
				_escape_bbcode(_safe_str(i_ds, "iris_bace_assay_status", "unknown")),
				w29_suffix,
				_safe_bool_str(i_sb, "candidate_promotion_allowed"),
			]
		)
	else:
		lines.append("  - [b]reversible-iris-color-change[/b]: (offline pin unavailable)")
	if not beh.is_empty():
		var b_va: Dictionary = beh.get("verified_anchors", {}) if beh.get("verified_anchors", null) is Dictionary else {}
		var b_ds: Dictionary = beh.get("domain_summary", {}) if beh.get("domain_summary", null) is Dictionary else {}
		var b_sb := _safety_boundaries_dict(b_ds)
		var b_sha := _short_pin_sha(beh)
		lines.append(
			"  - [b]base-editing-hub[/b] (%s): %s loci (%s, Ensembl %s), %s studies, %s observations, %s fixtures | guide_design: %s, non-clinical" % [
				_escape_bbcode(b_sha),
				_safe_int_str(b_va, "beh_loci_count"),
				_escape_bbcode(_safe_str(b_ds, "assembly", "unknown")),
				_safe_int_str(b_va, "beh_ensembl_release"),
				_safe_int_str(b_va, "beh_study_count"),
				_safe_int_str(b_va, "beh_observation_count"),
				_safe_int_str(b_va, "beh_perturbation_fixture_count"),
				_safe_bool_str(b_sb, "guide_design_or_protocol_provided"),
			]
		)
	else:
		lines.append("  - [b]base-editing-hub[/b]: (offline pin unavailable)")
	if not gca.is_empty():
		var g_va: Dictionary = gca.get("verified_anchors", {}) if gca.get("verified_anchors", null) is Dictionary else {}
		var g_ds: Dictionary = gca.get("domain_summary", {}) if gca.get("domain_summary", null) is Dictionary else {}
		var g_sb := _safety_boundaries_dict(g_ds)
		var g_sha := _short_pin_sha(gca)
		lines.append(
			"  - [b]geroscience-compound-atlas[/b] (%s): %s programs, %s records (%s datasets, %s roles, %s limits; snapshot %s) | human_admin: %s, not drug ranking, simulation-only" % [
				_escape_bbcode(g_sha),
				_safe_int_str(g_va, "gca_program_count"),
				_safe_int_str(g_va, "gca_record_count"),
				_safe_int_str(g_va, "gca_dataset_count"),
				_safe_int_str(g_va, "gca_role_category_count"),
				_safe_int_str(g_va, "gca_limit_count"),
				_escape_bbcode(_safe_str(g_ds, "snapshot_date", "unknown")),
				_safe_bool_str(g_sb, "human_administration_selected"),
			]
		)
	else:
		lines.append("  - [b]geroscience-compound-atlas[/b]: (offline pin unavailable)")
	return "\n".join(lines)


func _format_bio_wing_pinned_bbcode() -> String:
	return _format_bio_wing_pinned_bbcode_from(
		RobotFleetSim.read_pinned_companion_summary("artificial-womb-models"),
		RobotFleetSim.read_pinned_companion_summary("reversible-iris-color-change"),
		RobotFleetSim.read_pinned_companion_summary("base-editing-hub"),
		RobotFleetSim.read_pinned_companion_summary("geroscience-compound-atlas")
	)


static func _format_animal_pen_pinned_bbcode_from(dwpm: Dictionary) -> String:
	var lines: Array[String] = ["[b]Pinned Companion Study: Dog Walk & Potty Machines (Read-Only Offline Pin)[/b]"]
	if not dwpm.is_empty():
		var va: Dictionary = dwpm.get("verified_anchors", {}) if dwpm.get("verified_anchors", null) is Dictionary else {}
		var ds: Dictionary = dwpm.get("domain_summary", {}) if dwpm.get("domain_summary", null) is Dictionary else {}
		var sb := _safety_boundaries_dict(ds)
		var sha := _short_pin_sha(dwpm)
		lines.append(
			"  - [b]dog-walk-potty-machines[/b] (%s): %s concepts (D01-D06; Tier A %s / B %s / C %s) | HIL %s/%s (%s) | %s CTP fixtures | %s bench measurements" % [
				_escape_bbcode(sha),
				_safe_int_str(va, "dwpm_machine_count"),
				_safe_int_str(va, "dwpm_tier_a_count"),
				_safe_int_str(va, "dwpm_tier_b_count"),
				_safe_int_str(va, "dwpm_tier_c_count"),
				_safe_int_str(va, "dwpm_hil_passed_count"),
				_safe_int_str(va, "dwpm_hil_scenario_count"),
				_escape_bbcode(_safe_str(ds, "overall_simulation_verdict", "unknown")),
				_safe_int_str(va, "dwpm_ctp_fixture_count"),
				_safe_int_str(va, "dwpm_bench_measurement_count"),
			]
		)
		lines.append(
			"  - Safety boundary: hardware_status: %s | veterinary/animal tested: %s | simulation-only concept study" % [
				_escape_bbcode(_safe_str(sb, "hardware_status", "unknown")),
				_safe_bool_str(sb, "veterinary_or_animal_tested"),
			]
		)
	else:
		lines.append("  - [b]dog-walk-potty-machines[/b]: (offline pin unavailable)")
	return "\n".join(lines)


func _format_animal_pen_pinned_bbcode() -> String:
	return _format_animal_pen_pinned_bbcode_from(
		RobotFleetSim.read_pinned_companion_summary("dog-walk-potty-machines")
	)


static func _format_sat_desk_pinned_bbcode_from(uni: Dictionary, aws: Dictionary, fmd: Dictionary) -> String:
	var lines: Array[String] = ["[b]Pinned Satellite Desk, Orbital & Drone Companion Studies (Read-Only Offline Pins)[/b]"]
	if not uni.is_empty():
		var u_va: Dictionary = uni.get("verified_anchors", {}) if uni.get("verified_anchors", null) is Dictionary else {}
		var u_ds: Dictionary = uni.get("domain_summary", {}) if uni.get("domain_summary", null) is Dictionary else {}
		var u_sha := _short_pin_sha(uni)
		var tg_suffix := ""
		var tgc_var: Variant = u_ds.get("track_group_counts", null)
		if tgc_var is Dictionary:
			var tgc := tgc_var as Dictionary
			var m_str := _safe_int_str(tgc, "mission", "")
			var d_str := _safe_int_str(tgc, "discipline", "")
			if not m_str.is_empty() and not d_str.is_empty() and int(m_str) >= 0 and int(d_str) >= 0:
				tg_suffix = " (%s mission, %s discipline)" % [m_str, d_str]
		lines.append(
			"  - [b]uniStemCourseSimulators[/b] (%s): %s degree tracks%s, %s pathways, %s mapped courses | non-credential self-study planning only" % [
				_escape_bbcode(u_sha),
				_safe_int_str(u_va, "unistem_degree_track_count"),
				tg_suffix,
				_safe_int_str(u_va, "unistem_pathway_count"),
				_safe_int_str(u_va, "unistem_mapped_course_count"),
			]
		)
	else:
		lines.append("  - [b]uniStemCourseSimulators[/b]: (offline pin unavailable)")
	if not aws.is_empty():
		var w_va: Dictionary = aws.get("verified_anchors", {}) if aws.get("verified_anchors", null) is Dictionary else {}
		var w_ds: Dictionary = aws.get("domain_summary", {}) if aws.get("domain_summary", null) is Dictionary else {}
		var w_sb := _safety_boundaries_dict(w_ds)
		var w_sha := _short_pin_sha(aws)
		lines.append(
			"  - [b]aerial-workload-study[/b] (%s): LEO 16-orbit %s eclipse collisions, %s downlinks/day, %s preflight checks (%s pins) | controls_flight: %s, simulation-only" % [
				_escape_bbcode(w_sha),
				_safe_int_str(w_va, "aws_leo_16orbit_eclipse_collisions"),
				_safe_int_str(w_va, "aws_leo_16orbit_downlinks_per_day"),
				_safe_int_str(w_va, "aws_preflight_check_count"),
				_safe_int_str(w_va, "aws_preflight_pin_count"),
				_safe_bool_str(w_sb, "controls_flight"),
			]
		)
	else:
		lines.append("  - [b]aerial-workload-study[/b]: (offline pin unavailable)")
	if not fmd.is_empty():
		var f_va: Dictionary = fmd.get("verified_anchors", {}) if fmd.get("verified_anchors", null) is Dictionary else {}
		var f_ds: Dictionary = fmd.get("domain_summary", {}) if fmd.get("domain_summary", null) is Dictionary else {}
		var f_sb := _safety_boundaries_dict(f_ds)
		var f_sha := _short_pin_sha(fmd)
		lines.append(
			"  - [b]follow-me-drone-agent[/b] (%s): R3 SPC %s batches (%s adversarial accepted) | lip trade %s/%s clearing | hardware_readiness: %s | nothing_has_flown: %s, simulation-only" % [
				_escape_bbcode(f_sha),
				_safe_int_str(f_va, "fmd_spc_total_batches"),
				_safe_int_str(f_va, "fmd_spc_adversarial_accepted"),
				_safe_int_str(f_va, "fmd_lip_clearing_rows"),
				_safe_int_str(f_va, "fmd_lip_trade_rows"),
				_escape_bbcode(_safe_str(f_ds, "hardware_readiness", "unknown")),
				_safe_bool_str(f_sb, "nothing_has_flown"),
			]
		)
	else:
		lines.append("  - [b]follow-me-drone-agent[/b]: (offline pin unavailable)")
	return "\n".join(lines)


func _format_sat_desk_pinned_bbcode() -> String:
	return _format_sat_desk_pinned_bbcode_from(
		RobotFleetSim.read_pinned_companion_summary("uniStemCourseSimulators"),
		RobotFleetSim.read_pinned_companion_summary("aerial-workload-study"),
		RobotFleetSim.read_pinned_companion_summary("follow-me-drone-agent")
	)
