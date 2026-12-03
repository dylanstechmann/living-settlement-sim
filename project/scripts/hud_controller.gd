class_name HudController
extends CanvasLayer

signal panel_changed(panel_name: String)
signal state_mutated()

const DEFAULT_SAVE_SLOT_PATH := "user://living_settlement_save_slot1.json"

const MODAL_PANELS: Array[String] = [
	"grow",
	"chat",
	"workshop",
	"satellite_desk",
	"gig",
	"settings",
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
}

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

var active_panel: String = ""
var chat_log: Array[Dictionary] = []
var last_status_message: String = ""
var last_error_message: String = ""

var _ui_built: bool = false
var _syncing_ui: bool = false
var _selected_chat_robot: String = "atlas-01"
var _selected_workshop_robot: String = "atlas-01"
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
var _status_toast: PanelContainer = null
var _status_toast_label: Label = null
var _modal_backdrop: Control = null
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
var _chat_robot_buttons: Dictionary = {}
var _chat_telemetry_label: Label = null
var _chat_transcript: RichTextLabel = null
var _chat_input: LineEdit = null

# Workshop controls
var _ws_robot_buttons: Dictionary = {}
var _ws_dock_badge: Label = null
var _ws_telemetry_label: Label = null
var _ws_charge_check: CheckBox = null
var _ws_status_label: Label = null
var _ws_slot_current_labels: Dictionary = {}
var _ws_slot_options: Dictionary = {}
var _ws_slot_part_ids: Dictionary = {}

# Satellite Desk controls
var _sat_status_badge: Label = null
var _sat_metrics_label: Label = null
var _sat_pay_bill_btn: Button = null
var _sat_tabs: TabContainer = null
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
var _save_json_text: TextEdit = null
var _save_status_label: Label = null


func _ready() -> void:
	layer = 10
	_ensure_ui_built()
	_connect_viewport_resize()


func setup(
	p_sim: SettlementSim,
	p_player: PlayerController,
	p_build_mode: BuildModeController,
	p_quality_manager: QualityManager,
	p_main: Node = null
) -> void:
	sim = p_sim
	player = p_player
	build_mode = p_build_mode
	quality_manager = p_quality_manager
	main_ref = p_main

	_ensure_ui_built()
	_connect_viewport_resize()
	_populate_catalog_driven_panels()
	_sync_grow_controls_from_sim()
	_detect_mobile_controls()
	apply_responsive_mobile_layout()
	refresh_hud()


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

	return _mobile_portrait_layout_active


func sync_controls_from_sim() -> void:
	_ensure_ui_built()
	if sim == null:
		return
	_sync_grow_controls_from_sim()
	_rebuild_workshop_slots()
	refresh_hud()


func select_chat_robot(robot_id: String) -> void:
	if sim != null and not sim.robots.get_robot(robot_id).is_empty():
		_selected_chat_robot = robot_id
	elif not robot_id.is_empty():
		_selected_chat_robot = robot_id
	_refresh_chat_drawer()


func select_workshop_robot(robot_id: String) -> void:
	if sim != null and not sim.robots.get_robot(robot_id).is_empty():
		_selected_workshop_robot = robot_id
	elif not robot_id.is_empty():
		_selected_workshop_robot = robot_id
	_rebuild_workshop_slots()
	_refresh_workshop_panel()


func open_panel(panel_name: String) -> bool:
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

	# Reset any held mobile touch D-pad / Climb input so movement never sticks across modal open
	_reset_mobile_touch_inputs()

	active_panel = key
	_sync_top_clearance_offsets()
	if _modal_backdrop != null:
		_modal_backdrop.visible = true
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
	elif key == "settings" and _save_json_text != null and _save_json_text.text.strip_edges().is_empty() and sim != null:
		_save_json_text.text = sim.serialize_save_json()

	refresh_hud()
	panel_changed.emit(active_panel)
	return true


func open_satellite_research_tab() -> void:
	open_panel("satellite_desk")
	if _sat_tabs != null and _sat_tabs.get_tab_count() >= 3:
		_sat_tabs.current_tab = 2


func close_all_panels() -> void:
	_ensure_ui_built()
	var was_open := not active_panel.is_empty()
	active_panel = ""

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


func submit_chat_message(robot_id: String, text: String) -> Dictionary:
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

	var now_h := sim.clock.sim_hours
	var r_name := str(sim.robots.get_robot(rid).get("name", rid))
	chat_log.append({
		"robot_id": rid,
		"sender": "You -> %s" % r_name,
		"text": clean_text,
		"tool_called": "",
		"timestamp_h": now_h,
	})

	var res := sim.send_robot_message(rid, clean_text)
	chat_log.append({
		"robot_id": rid,
		"sender": r_name,
		"text": str(res.get("reply", "")),
		"tool_called": str(res.get("tool_called", "")),
		"timestamp_h": sim.clock.sim_hours,
	})
	if chat_log.size() > 80:
		chat_log = chat_log.slice(chat_log.size() - 80)
	_chat_log_version += 1

	_refresh_chat_drawer()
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
	return {"ok": true, "path": slot_path, "bytes": raw.length()}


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
		var w_idx := WeatherEngine.VALID_REGIMES.find(sim.weather.regime)
		if w_idx >= 0 and _weather_option.selected != w_idx:
			_weather_option.select(w_idx)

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
		lbl.add_theme_font_size_override("font_size", 12)
		lbl.add_theme_color_override("font_color", Color(1.0, 0.85, 0.85) if is_red else Color(1.0, 0.92, 0.72))
		chip.add_child(lbl)
		_hazard_list_box.add_child(chip)


func _refresh_interact_prompt() -> void:
	if _interact_prompt == null or _btn_interact_prompt == null:
		return
	if player == null or not active_panel.is_empty() or (build_mode != null and build_mode.active):
		_interact_prompt.visible = false
		return
	var focused := player.get_focused_interactable()
	if focused.is_empty():
		_interact_prompt.visible = false
		return
	var prompt_text := str(focused.get("prompt", ""))
	if prompt_text.is_empty():
		prompt_text = "[E] %s" % str(focused.get("label", "Interact"))
	_btn_interact_prompt.text = prompt_text
	_interact_prompt.visible = true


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


func _refresh_chat_drawer() -> void:
	if sim == null:
		return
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
			lines.append("[color=#9eb0c4]Type a command or tap a chip below (e.g. 'follow me', 'report your progress on drone fabrication', 'tend grow room').[/color]")
		else:
			for entry in chat_log:
				var sender := _escape_bbcode(str(entry.get("sender", "")))
				var body := _escape_bbcode(str(entry.get("text", "")))
				var tool := _escape_bbcode(str(entry.get("tool_called", "")))
				if tool.is_empty():
					lines.append("[color=#38bdf8][b]%s:[/b][/color] %s" % [sender, body])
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

	var r := sim.robots.get_robot(_selected_workshop_robot)
	if r.is_empty():
		return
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
		_ws_telemetry_label.text = "Mass: %.1f kg | Speed: %.2f m/s | Battery: %.0f/%.0f Wh | Motor Temp: %.1f C | Wear: %.1f%% | Cash: $%.0f\nSkills: %s" % [
			float(r.get("mass_kg", 0.0)),
			float(r.get("speed_mps", 1.6)),
			float(r.get("battery_wh", 0.0)),
			float(r.get("max_battery_wh", 1800.0)),
			float(r.get("motor_temp_c", 24.0)),
			float(r.get("wear_pct", 0.0)),
			sim.economy.cash_usd,
			skills_str,
		]

	if _ws_charge_check != null:
		_ws_charge_check.button_pressed = bool(r.get("charging_enabled", true))

	var installed: Dictionary = r.get("installed_parts", {})
	var part_cat := sim.robots.get_part_catalog()
	for slot in RobotFleetSim.PART_SLOTS:
		var cur_id := str(installed.get(slot, ""))
		var cur_name := str((part_cat.get(cur_id, {}) as Dictionary).get("name", cur_id))
		var lbl := _ws_slot_current_labels.get(slot, null) as Label
		if lbl != null:
			lbl.text = "%s: %s" % [slot.replace("_", " ").capitalize(), cur_name]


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

	if _sat_storm_banner != null:
		var delayed := sim.weather.is_delivery_delayed()
		_sat_storm_banner.visible = delayed
		if delayed:
			_sat_storm_banner.text = "WEATHER DELAY (%s): Supply shipments delayed 1.5x-1.75x!" % sim.weather.regime.to_upper()

	var cons_cat := econ.get_consumable_catalog()
	var delay_mult := (1.75 if sim.weather.regime == "hurricane_squall" else 1.5) if sim.weather.is_delivery_delayed() else 1.0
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
	if quality_manager == null:
		return
	for tier in _settings_quality_buttons.keys():
		var btn := _settings_quality_buttons[tier] as Button
		if btn != null:
			var is_cur := (str(tier) == quality_manager.current_tier)
			_style_chip_button(btn, COL_EMERALD if is_cur else COL_BORDER, is_cur)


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
	btn.add_theme_stylebox_override("normal", _make_panel_style(bg, accent, 6, 2 if active_state else 1, 9, 4))


func _style_top_chip_button(btn: Button, accent: Color, active_state: bool) -> void:
	var bg := Color(accent.r * 0.25, accent.g * 0.25, accent.b * 0.25, 0.95) if active_state else Color(0.11, 0.16, 0.22, 0.92)
	btn.add_theme_stylebox_override("normal", _make_panel_style(bg, accent, 5, 2 if active_state else 1, 6, 3))
	btn.add_theme_stylebox_override("hover", _make_panel_style(Color(0.17, 0.24, 0.34, 0.98), COL_CYAN, 5, 1, 6, 3))
	btn.add_theme_stylebox_override("pressed", _make_panel_style(Color(0.08, 0.13, 0.20, 0.98), COL_EMERALD, 5, 1, 6, 3))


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

	# Row 2: Compact Time Speed, Weather, Mode Badges & Quick Console Launchers (fits single row at 1280px)
	var row2 := HFlowContainer.new()
	row2.name = "ControlsRow"
	row2.add_theme_constant_override("h_separation", 4)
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
		b.add_theme_font_size_override("font_size", 11)
		_configure_non_modal_button(b)
		_style_top_chip_button(b, COL_BORDER, false)
		b.pressed.connect(_on_speed_button_pressed.bind(skey))
		row2.add_child(b)
		_speed_buttons[skey] = b

	var btn_ff6 := Button.new()
	btn_ff6.text = "+6h"
	btn_ff6.add_theme_font_size_override("font_size", 11)
	_configure_non_modal_button(btn_ff6)
	_style_top_chip_button(btn_ff6, COL_BORDER, false)
	btn_ff6.pressed.connect(_on_fast_forward_pressed.bind(6.0, true))
	row2.add_child(btn_ff6)

	var btn_ff24 := Button.new()
	btn_ff24.text = "+24h"
	btn_ff24.add_theme_font_size_override("font_size", 11)
	_configure_non_modal_button(btn_ff24)
	_style_top_chip_button(btn_ff24, COL_BORDER, false)
	btn_ff24.pressed.connect(_on_fast_forward_pressed.bind(24.0, true))
	row2.add_child(btn_ff24)

	var btn_skip := Button.new()
	btn_skip.text = "Skip"
	btn_skip.tooltip_text = "Skip forward until next critical red hazard (up to 72h)"
	btn_skip.add_theme_font_size_override("font_size", 11)
	_configure_non_modal_button(btn_skip)
	_style_top_chip_button(btn_skip, COL_BORDER, false)
	btn_skip.pressed.connect(_on_fast_forward_pressed.bind(72.0, true))
	row2.add_child(btn_skip)

	_weather_option = OptionButton.new()
	_weather_option.name = "WeatherSelector"
	_weather_option.add_theme_font_size_override("font_size", 11)
	_configure_non_modal_button(_weather_option)
	_weather_option.add_theme_stylebox_override("normal", _make_panel_style(Color(0.11, 0.16, 0.22, 0.92), COL_BORDER, 5, 1, 6, 3))
	var weather_labels := {
		"clear": "Clear",
		"cloudy": "Cloudy",
		"convective_storm": "Storm",
		"hurricane_squall": "Squall",
	}
	for reg in WeatherEngine.VALID_REGIMES:
		var rkey := str(reg)
		_weather_option.add_item(str(weather_labels.get(rkey, rkey.replace("_", " ").capitalize())))
	_weather_option.item_selected.connect(_on_weather_selected)
	row2.add_child(_weather_option)

	_btn_camera = Button.new()
	_btn_camera.name = "CameraModeButton"
	_btn_camera.text = "[V] 3rd"
	_btn_camera.tooltip_text = "Toggle 3rd-person / 1st-person camera [V]"
	_btn_camera.add_theme_font_size_override("font_size", 11)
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
	_btn_build.add_theme_font_size_override("font_size", 11)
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
		{"id": "workshop", "label": "Workshop"},
		{"id": "satellite_desk", "label": "Sat Desk"},
		{"id": "gig", "label": "Gigs"},
	]:
		var pid := str(pspec["id"])
		var pb := Button.new()
		pb.name = "QuickBtn_%s" % pid
		pb.text = str(pspec["label"])
		pb.add_theme_font_size_override("font_size", 11)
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
	_btn_quality_badge.tooltip_text = "Quality Settings, JSON Save/Load & Controls [Esc]"
	_btn_quality_badge.add_theme_font_size_override("font_size", 11)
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

	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.02, 0.04, 0.06, 0.45)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_backdrop.add_child(dim)

	_build_grow_console_modal()
	_build_robot_chat_modal()
	_build_workshop_modal()
	_build_satellite_desk_modal()
	_build_gig_modal()
	_build_settings_save_modal()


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


func _build_robot_chat_modal() -> void:
	var outer := _create_modal_shell("RobotChatDrawer", "chat", "HUMANOID ROBOT DIALOGUE & TASK ROUTER", COL_CYAN, 740.0, 520.0)

	# Robot selector row
	var sel_row := HBoxContainer.new()
	sel_row.add_theme_constant_override("separation", 8)
	outer.add_child(sel_row)

	var sel_lbl := Label.new()
	sel_lbl.text = "Active Robot:"
	sel_row.add_child(sel_lbl)

	for rspec in [
		{"id": "atlas-01", "name": "Atlas-01"},
		{"id": "pocketpal-02", "name": "PocketPal-02"},
	]:
		var rid := str(rspec["id"])
		var rbtn := Button.new()
		rbtn.text = str(rspec["name"])
		rbtn.pressed.connect(select_chat_robot.bind(rid))
		sel_row.add_child(rbtn)
		_chat_robot_buttons[rid] = rbtn

	_chat_telemetry_label = Label.new()
	_chat_telemetry_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_chat_telemetry_label.add_theme_font_size_override("font_size", 12)
	_chat_telemetry_label.add_theme_color_override("font_color", COL_MUTED)
	outer.add_child(_chat_telemetry_label)

	# Quick command chips
	var chips_grid := HFlowContainer.new()
	chips_grid.add_theme_constant_override("h_separation", 6)
	chips_grid.add_theme_constant_override("v_separation", 5)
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
	var outer := _create_modal_shell("WorkshopPanel", "workshop", "ROBOT WORKSHOP, CHARGER & MODULAR PART SWAPPER", COL_AMBER, 820.0, 530.0)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 8)
	outer.add_child(top_row)

	for rspec in [
		{"id": "atlas-01", "name": "Atlas-01"},
		{"id": "pocketpal-02", "name": "PocketPal-02"},
	]:
		var rid := str(rspec["id"])
		var rb := Button.new()
		rb.text = str(rspec["name"])
		rb.pressed.connect(select_workshop_robot.bind(rid))
		top_row.add_child(rb)
		_ws_robot_buttons[rid] = rb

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
	outer.add_child(scroll)

	var slots_box := VBoxContainer.new()
	slots_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slots_box.add_theme_constant_override("separation", 6)
	scroll.add_child(slots_box)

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
	_sat_tabs.add_child(fc_scroll)
	var fc_box := VBoxContainer.new()
	fc_box.name = "FreelanceList"
	fc_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fc_box.add_theme_constant_override("separation", 6)
	fc_scroll.add_child(fc_box)

	# Tab 2: Hard-to-Synthesize Supply Orders
	var sup_scroll := ScrollContainer.new()
	sup_scroll.name = "Supply Orders"
	_sat_tabs.add_child(sup_scroll)
	var sup_box := VBoxContainer.new()
	sup_box.name = "SupplyList"
	sup_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sup_box.add_theme_constant_override("separation", 6)
	sup_scroll.add_child(sup_box)

	_sat_storm_banner = Label.new()
	_sat_storm_banner.visible = false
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
	ms_scroll.name = "Closed-Loop Research"
	_sat_tabs.add_child(ms_scroll)
	var ms_box := VBoxContainer.new()
	ms_box.name = "MilestoneList"
	ms_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ms_box.add_theme_constant_override("separation", 6)
	ms_scroll.add_child(ms_box)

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
	var outer := _create_modal_shell("SettingsSavePanel", "settings", "QUALITY, ATOMIC JSON SAVE / LOAD & CONTROLS", COL_CYAN, 780.0, 530.0)

	# Quality tiers
	var qrow := HBoxContainer.new()
	qrow.add_theme_constant_override("separation", 8)
	outer.add_child(qrow)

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

	# Save / Load action row
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 8)
	outer.add_child(srow)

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
	outer.add_child(_save_status_label)

	_save_json_text = TextEdit.new()
	_save_json_text.name = "SaveJsonText"
	_save_json_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_save_json_text.custom_minimum_size = Vector2(0.0, 220.0)
	_save_json_text.placeholder_text = "Click 'Export JSON' or paste a living-settlement-sim/save/1 JSON payload here..."
	outer.add_child(_save_json_text)

	# Controls & Disclaimers card
	var info_card := PanelContainer.new()
	info_card.add_theme_stylebox_override("panel", _make_panel_style(COL_BG_CARD, COL_BORDER, 6, 1, 10, 8))
	outer.add_child(info_card)

	var info_lbl := Label.new()
	info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_lbl.add_theme_font_size_override("font_size", 12)
	info_lbl.add_theme_color_override("font_color", COL_MUTED)
	info_lbl.text = (
		"Controls: WASD Move | Shift Sprint | Space Jump/Mantle | RMB Mouse Look | V 3rd/1st Cam | E Interact | T Robot Chat | B Build Mode (Q/R Rotate, [/] Scale, G Snap) | P Pause | Esc Settings/Close.\n"
		+ "Disclaimer: Personal hobby & learning simulation built with AI-assisted development. Verified anchors come read-only from settlement-007 references; open-reference engineering estimates & illustrative biology models carry no real-world clinical, flight, electrical, or structural certification claims. Zero artificial safety lockouts: unsafe actions yield honest physical consequences."
	)
	info_card.add_child(info_lbl)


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
	if index < 0 or index >= WeatherEngine.VALID_REGIMES.size():
		return
	var regime := str(WeatherEngine.VALID_REGIMES[index])
	if main_ref != null and main_ref.has_method("set_weather_regime"):
		main_ref.call("set_weather_regime", regime)
	else:
		sim.weather.set_regime(regime)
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
