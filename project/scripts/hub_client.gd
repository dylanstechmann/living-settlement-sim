class_name HubClient
extends Node

signal connection_changed(state: String, role: String)
signal repos_updated(repos_by_id: Dictionary)
signal repo_updated(repo_id: String, repo_dict: Dictionary)
signal repo_needs_attention(repo_id: String, repo_dict: Dictionary)
signal action_completed(repo_id: String, result: Dictionary)
signal repo_merged(repo_id: String, result: Dictionary)
signal feeds_updated(feeds_by_id: Dictionary)
signal anthro_model_updated(payload: Dictionary)
signal save_sync_completed(slot: String, ok: bool, info: Dictionary)
signal workbench_overlay_changed(is_open: bool, repo_id: String)
signal lab_experiment_updated(lab_key: String, state: Dictionary)
signal artifact_saved(lab_key: String, result: Dictionary)
signal contribution_promoted(lab_key: String, result: Dictionary)
signal sync_status_updated(status: Dictionary)
signal promotions_updated(promotions: Array)
signal hub_anthro_policies_updated(policies: Array)
signal hub_policy_load_failed(policy_id: String, result: Dictionary)

const DEFAULT_CFG_PATH := "user://hub.cfg"
const DEFAULT_HUB_URL := "http://127.0.0.1:8700"
const LOCAL_HUB_QUICKSTART_CMD := "uv run hub/settlement_hub.py --workspace .. --open"
const OFFLINE_WORKBENCH_HINT := "Run the local hub to open live workbenches"
const OFFLINE_EXPERIMENT_HINT := "Local Settlement Hub offline -- run hub/start-hub.ps1 or uv run hub/settlement_hub.py"
const OWNER_AUTH_EXPERIMENT_HINT := "Owner sign-in required for repo experiments"
const OFFLINE_ARTIFACT_HINT := "Local Settlement Hub offline -- run hub/start-hub.ps1 or uv run hub/settlement_hub.py"
const OWNER_AUTH_ARTIFACT_HINT := "Owner sign-in required to save live repo artifacts"
const OFFLINE_PROMOTE_HINT := "Local Settlement Hub offline -- use Export Contribution Bundle offline or run local Hub"
const OWNER_AUTH_PROMOTE_HINT := "Owner sign-in required to promote contributions to live repo"
const MAX_ARTIFACT_BYTES := 1048576
const MAX_HUB_POLICY_BYTES := 16 * 1024 * 1024
const LAB_PROXIMITY_RADIUS_M := 9.0

const LAB_ARTIFACT_REPOS: Dictionary = {
	"workshop": "humanoid-robotics",
	"workshop_experiments": "humanoid-robotics",
	"motor_lab": "humanoid-robotics",
	"bioprinting": "bioprinting-workbench",
	"regen": "regen-workbench",
	"grow": "rural-florida-agriculture",
	"iris": "reversible-iris-color-change",
	"base_editing": "base-editing-hub",
	"anagen": "anagen",
}

const REPO_CANONICAL_LAB_KEY: Dictionary = {
	"humanoid-robotics": "workshop_experiments",
	"bioprinting-workbench": "bioprinting",
	"regen-workbench": "regen",
	"rural-florida-agriculture": "grow",
	"reversible-iris-color-change": "iris",
	"base-editing-hub": "base_editing",
	"anagen": "anagen",
}

## Explicit allowlisted lab-to-hub experiment specs mirroring hub/registry.default.json.
const LAB_EXPERIMENT_SPECS: Dictionary = {
	"bioprinting": {
		"lab_key": "bioprinting",
		"repo_id": "bioprinting-workbench",
		"action_id": "check_readiness",
		"label": "Check Fabrication Readiness",
		"zone_id": "bioprinting_lab",
	},
	"regen": {
		"lab_key": "regen",
		"repo_id": "regen-workbench",
		"action_id": "compare_progress",
		"label": "Compare Research Progress",
		"zone_id": "regen_lab",
	},
	"grow": {
		"lab_key": "grow",
		"repo_id": "rural-florida-agriculture",
		"action_id": "run_tests",
		"label": "Run Pytest Suite",
		"zone_id": "grow_room",
	},
	"motor_lab": {
		"lab_key": "motor_lab",
		"repo_id": "humanoid-robotics",
		"action_id": "run_anthro_tests",
		"label": "Run Anthro-01 Unit Tests",
		"zone_id": "robot_workshop",
	},
}

const VALID_STATES: Array[String] = [
	"offline_static",
	"unauthenticated",
	"connecting",
	"connected",
	"reconnecting",
]

const BACKOFF_SCHEDULE_SEC: Array[float] = [1.0, 2.0, 4.0, 8.0, 15.0]
const MAX_BACKOFF_SEC := 15.0

## Static fallback catalog mirroring hub/registry.default.json (all 17 repos -> ZONE_WAYPOINTS).
const STATIC_REPO_CATALOG: Array[Dictionary] = [
	{
		"id": "humanoid-robotics",
		"title": "Humanoid Robotics (Anthro-01)",
		"zone_id": "robot_workshop",
		"description": "Anthro-01 anatomical humanoid endoskeleton model, MuJoCo physics XML, RL policies, and cross-project task contracts.",
		"feed_adapter": "humanoid_robotics",
		"ui_kind": "cli",
		"hub_port": 8701,
		"anchor_keys": [],
	},
	{
		"id": "anagen",
		"title": "ANAGEN Follicle & Tooth Atlas",
		"zone_id": "regen_lab",
		"description": "Research atlas of hair follicle and tooth mini-organ reconstitution and trial records.",
		"feed_adapter": "anagen",
		"ui_kind": "static",
		"hub_port": 8702,
		"anchor_keys": [],
	},
	{
		"id": "bioprinting-workbench",
		"title": "Bioprinting Workbench",
		"zone_id": "bioprinting_lab",
		"description": "Browser-based 3D extrusion bioprinting workbench and virtual-cell research exchange bundles.",
		"feed_adapter": "bioprinting_workbench",
		"ui_kind": "static",
		"hub_port": 8703,
		"anchor_keys": ["bioprint_hypothesis_count"],
	},
	{
		"id": "machine-cad-agent",
		"title": "Machine CAD Agent (Pocket Pal)",
		"zone_id": "robot_workshop",
		"description": "Rebuildable mechanical CAD with geometry checks, Pocket Pal viewer, and kinematic rehearsal.",
		"feed_adapter": "generic",
		"ui_kind": "static",
		"hub_port": 8704,
		"anchor_keys": [],
	},
	{
		"id": "uniStemCourseSimulators",
		"title": "uniStem Course Simulators",
		"zone_id": "satellite_desk",
		"description": "Personal hobby AI-assisted interactive STEM course plans, goal-driven self-study degree tracks, pathways, mapped courses, study tools, and bench labs (non-credential self-study planning only).",
		"feed_adapter": "unistem_course_simulators",
		"ui_kind": "cli",
		"hub_port": 8705,
		"anchor_keys": [],
	},
	{
		"id": "geroscience-compound-atlas",
		"title": "Geroscience Compound Atlas",
		"zone_id": "bio_wing",
		"description": "Personal hobby AI-assisted geroscience research catalog and decision-branch navigator (non-clinical, not drug or evidence ranking, no human administration).",
		"feed_adapter": "geroscience_compound_atlas",
		"ui_kind": "static",
		"hub_port": 8706,
		"anchor_keys": [],
	},
	{
		"id": "follow-me-drone-agent",
		"title": "Follow-Me Drone Agent",
		"zone_id": "drone_lab",
		"description": "Simulation-first follow-me drone planner, R2/R3 3D-printed parts BOM, and SPC tolerance trades.",
		"feed_adapter": "follow_me_drone_agent",
		"ui_kind": "static",
		"hub_port": 8707,
		"anchor_keys": ["drone_tag_enclosure_pla_g", "drone_thrust_stand_petg_g"],
	},
	{
		"id": "regen-workbench",
		"title": "Regen Workbench (Research Desk)",
		"zone_id": "regen_lab",
		"description": "Regenerative biology research desk and offline dry-run virtual-cell adapter registry.",
		"feed_adapter": "regen_workbench",
		"ui_kind": "command",
		"hub_port": 8708,
		"anchor_keys": ["regen_virtual_cell_adapter_count"],
	},
	{
		"id": "artificial-womb-models",
		"title": "Artificial Womb Models",
		"zone_id": "bio_wing",
		"description": "Evidence mapping, D29 54-source Gestation Coverage Atlas, primary-source forensic audits, ovine partial-support twins, Benchmark 2A placental transport, Module 1B niche mechanics, and pure-stdlib verification fixtures.",
		"feed_adapter": "artificial_womb_models",
		"ui_kind": "cli",
		"hub_port": 8709,
		"anchor_keys": ["womb_mean_service_fraction", "womb_min_service_fraction"],
	},
	{
		"id": "diaper-changing-machines",
		"title": "Diaper-Changing Machines (M01-M14)",
		"zone_id": "bio_wing",
		"description": "Personal hobby AI-assisted non-humanoid diaper-changing machine concept studies (M01-M14), Home-Fit scorecards, MuJoCo 4.1.0 BTP test-rig virtual rehearsals, and closed-loop fault simulations (hardware unmeasured, simulation only, no physical or pediatric authorization).",
		"feed_adapter": "diaper_changing_machines",
		"ui_kind": "cli",
		"hub_port": 8710,
		"anchor_keys": [],
	},
	{
		"id": "rural-florida-agriculture",
		"title": "Rural Florida Agriculture",
		"zone_id": "grow_room",
		"description": "Rural Florida microgrid storm resilience, battery sizing, and 30-day hydroponic nutrient ledger.",
		"feed_adapter": "rural_florida_agriculture",
		"ui_kind": "cli",
		"hub_port": 8711,
		"anchor_keys": ["fl_day2_c_min_kwh", "fl_recommended_battery_kwh", "fl_water_prefill_reserve_protected_l"],
	},
	{
		"id": "habitat-resource-sandbox",
		"title": "Habitat Resource Sandbox",
		"zone_id": "utility_core",
		"description": "Closed-loop habitat power/water/O2 disruption models, transient bus studies, and off-world ECLSS trades.",
		"feed_adapter": "habitat_resource_sandbox",
		"ui_kind": "cli",
		"hub_port": 8712,
		"anchor_keys": ["o2_co2_ceiling_pct", "moon_subsurface_fission_kwe", "mars_subsurface_24h_battery_kwh"],
	},
	{
		"id": "open-construction-equipment",
		"title": "Open Construction Equipment (OCE-CTL-01)",
		"zone_id": "surface_yard",
		"description": "OCE-CTL-01 battery-electric track loader concept, workshop campaign energy, and fabrication BOM rollup.",
		"feed_adapter": "open_construction_equipment",
		"ui_kind": "cli",
		"hub_port": 8713,
		"anchor_keys": ["oce_fab_hours_per_week"],
	},
	{
		"id": "reversible-iris-color-change",
		"title": "Reversible Iris Color Change",
		"zone_id": "bio_wing",
		"description": "Personal hobby AI-assisted theoretical modeling of reversible iris melanin modulation (coupled PK-optics, LHS/PRCC uncertainty, structural stress, MST cross-source, washout identifiability, BACE2/PMEL compound triage, assay readiness & native-recognition audit receipts, and live GitHub Pages / offline HTML explorer).",
		"feed_adapter": "reversible_iris_color_change",
		"ui_kind": "static",
		"hub_port": 8714,
		"anchor_keys": [],
	},
	{
		"id": "base-editing-hub",
		"title": "Base Editing Hub",
		"zone_id": "bio_wing",
		"description": "CRISPR, DNA/RNA base and prime editing workbench, GRCh38 locus analyzer, diploid mosaicism simulator, and primary-literature evidence catalog.",
		"feed_adapter": "base_editing_hub",
		"ui_kind": "static",
		"hub_port": 8715,
		"anchor_keys": [],
	},
	{
		"id": "dog-walk-potty-machines",
		"title": "Dog Walk & Potty Machines (D01-D06)",
		"zone_id": "animal_pen",
		"description": "Personal hobby AI-assisted parametric OpenSCAD CAD, Home-Fit/odor scorecards, 17-scenario safety HIL, and Godot 4.7 concept study for 6 indoor dog walk-and-potty machines (hardware unmeasured, simulation only).",
		"feed_adapter": "dog_walk_potty_machines",
		"ui_kind": "cli",
		"hub_port": 8716,
		"anchor_keys": [],
	},
	{
		"id": "aerial-workload-study",
		"title": "Aerial Workload & LEO Schedule Study",
		"zone_id": "drone_lab",
		"description": "Personal hobby AI-assisted synthetic aerial construction/drone-handoff workload, 3-day storm recovery, 16-orbit LEO schedule audit, and settlement-007 preflight verifier (simulation-only, does not control flight).",
		"feed_adapter": "aerial_workload_study",
		"ui_kind": "cli",
		"hub_port": 8717,
		"anchor_keys": [],
	},
]

var sim: SettlementSim = null
var anthro_bridge: AnthroBridge = null
var live_overlay: LiveDataOverlay = null

var connection_state: String = "offline_static"
var authenticated: bool = false
var role: String = ""
var repos_by_id: Dictionary = {}
var repos_by_zone_id: Dictionary = {}
var feeds_by_id: Dictionary = {}
var last_event_type: String = ""
var last_error: String = ""
var hub_base_url: String = ""
var allow_lan: bool = false
var push_enabled: bool = false
var spectators_enabled: bool = false
var reconnect_attempt: int = 0
var next_reconnect_delay_sec: float = 0.0
var workbench_open: bool = false
var workbench_repo_id: String = ""
var last_action_result: Dictionary = {}
var last_merge_result: Dictionary = {}
var last_save_sync_info: Dictionary = {}
var lab_experiments: Dictionary = {}
var last_artifact_saves: Dictionary = {}
var last_promotion_results: Dictionary = {}
var sync_status_payload: Dictionary = {}
var promotions_history: Array[Dictionary] = []
var sim_sha: String = ""
var hub_anthro_policies: Array[Dictionary] = []

# Private token stored in memory only; never logged or serialized.
var _auth_token: String = ""
var _transport: Object = null
var _using_live_repos: bool = false
var _js_callbacks: Array = []
var _js_wired: bool = false
var _reconnect_countdown_sec: float = -1.0
var _ws_peer: WebSocketPeer = null
var _ws_connected_prev: bool = false
var _hub_policy_load_epoch: int = 0
var _last_artifact_emit_sig: String = ""
var _last_promotion_emit_sig: String = ""


func _ready() -> void:
	_ensure_initialized()


func _exit_tree() -> void:
	if _js_wired and OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null:
			hub_js._onState = null
			hub_js._onRepos = null
			hub_js._onFeeds = null
			hub_js._onEvent = null
			hub_js._onWorkbench = null
			hub_js._onSaveSync = null
			hub_js._onActionResult = null
			hub_js._onArtifactResult = null
			hub_js._onPromotionResult = null
			hub_js._onSyncStatus = null
			hub_js._onAnthroPolicies = null
			hub_js._onAnthroPolicyPayload = null
	_js_callbacks.clear()
	_js_wired = false
	_close_native_ws()


func _ensure_initialized() -> void:
	if live_overlay == null:
		live_overlay = LiveDataOverlay.new()
	if repos_by_id.is_empty():
		_seed_static_repos()


func setup(p_sim: SettlementSim = null, p_anthro_bridge: AnthroBridge = null) -> void:
	sim = p_sim
	anthro_bridge = p_anthro_bridge
	if live_overlay == null:
		if sim != null:
			var cat := sim.get_catalog()
			var anchors: Variant = cat.get("verified_anchors", {})
			if anchors is Dictionary and not (anchors as Dictionary).is_empty():
				live_overlay = LiveDataOverlay.new(anchors as Dictionary)
			else:
				live_overlay = LiveDataOverlay.new()
		else:
			live_overlay = LiveDataOverlay.new()
	if repos_by_id.is_empty():
		_seed_static_repos()


func set_transport(transport_obj: Object) -> void:
	_transport = transport_obj


func get_transport() -> Object:
	return _transport


func _seed_static_repos() -> void:
	repos_by_id.clear()
	repos_by_zone_id.clear()
	_using_live_repos = false
	for item in STATIC_REPO_CATALOG:
		var d: Dictionary = {
			"id": str(item["id"]),
			"title": str(item["title"]),
			"zone_id": str(item["zone_id"]),
			"description": str(item["description"]),
			"feed_adapter": str(item["feed_adapter"]),
			"ui_kind": str(item["ui_kind"]),
			"effective_ui_kind": str(item["ui_kind"]),
			"hub_port": int(item["hub_port"]),
			"lab_port": int(item["hub_port"]),
			"lab_url": "",
			"terminal_url": "",
			"files_url": "",
			"user_head": null,
			"user_branch": null,
			"user_dirty": false,
			"sim_head": null,
			"ahead": 0,
			"behind": 0,
			"sync_state": "offline_static",
			"last_error": null,
			"last_run": null,
			"worktree_ready": false,
			"actions": [],
			"anchor_keys": (item["anchor_keys"] as Array).duplicate(true),
		}
		repos_by_id[str(d["id"])] = d
		_index_repo_zone(d)


func _index_repo_zone(repo_dict: Dictionary) -> void:
	var zid := str(repo_dict.get("zone_id", "")).strip_edges()
	if zid.is_empty():
		return
	if not repos_by_zone_id.has(zid):
		repos_by_zone_id[zid] = []
	var arr: Array = repos_by_zone_id[zid]
	var rid := str(repo_dict.get("id", ""))
	for i in range(arr.size()):
		if str((arr[i] as Dictionary).get("id", "")) == rid:
			arr[i] = repo_dict
			return
	arr.append(repo_dict)


func _rebuild_zone_index() -> void:
	repos_by_zone_id.clear()
	var ids: Array[String] = []
	for k in repos_by_id.keys():
		ids.append(str(k))
	ids.sort()
	for rid in ids:
		var rd: Variant = repos_by_id[rid]
		if rd is Dictionary:
			_index_repo_zone(rd as Dictionary)


# ==============================================================================
# Strict Loopback / URL & Slot Validation
# ==============================================================================

static func is_valid_slot_name(slot: String) -> bool:
	var clean := slot.strip_edges()
	if clean.is_empty() or clean.length() > 64:
		return false
	for i in range(clean.length()):
		var c := clean.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 45
			or c == 95
		)
		if not ok:
			return false
	return true


static func is_valid_artifact_filename(filename: String) -> bool:
	if filename.is_empty():
		return false
	if filename.contains("/") or filename.contains("\\") or filename.contains(".."):
		return false
	var stem := ""
	if filename.ends_with(".json"):
		stem = filename.substr(0, filename.length() - 5)
	elif filename.ends_with(".md"):
		stem = filename.substr(0, filename.length() - 3)
	else:
		return false
	if stem.is_empty() or stem.length() > 96:
		return false
	var c0 := stem.unicode_at(0)
	var first_ok := (c0 >= 48 and c0 <= 57) or (c0 >= 65 and c0 <= 90) or (c0 >= 97 and c0 <= 122)
	if not first_ok:
		return false
	for i in range(1, stem.length()):
		var c := stem.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 45
			or c == 46
			or c == 95
		)
		if not ok:
			return false
	return true


static func is_valid_anthro_policy_id(policy_id: String) -> bool:
	var clean := policy_id.strip_edges()
	if clean.is_empty() or clean.length() > 64:
		return false
	if clean.contains("..") or clean.contains("/") or clean.contains("\\"):
		return false
	var low := clean.to_lower()
	if low == "__proto__" or low == "constructor" or low == "prototype":
		return false
	var c0 := clean.unicode_at(0)
	var first_ok := (c0 >= 48 and c0 <= 57) or (c0 >= 65 and c0 <= 90) or (c0 >= 97 and c0 <= 122)
	if not first_ok:
		return false
	for i in range(1, clean.length()):
		var c := clean.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 45
			or c == 46
			or c == 95
		)
		if not ok:
			return false
	return true


static func map_lab_key_to_repo_id(lab_key: String) -> String:
	var clean := lab_key.strip_edges().to_lower()
	if LAB_ARTIFACT_REPOS.has(clean):
		return str(LAB_ARTIFACT_REPOS[clean])
	return ""


static func _is_ascii_digits(s: String) -> bool:
	if s.is_empty():
		return false
	for i in range(s.length()):
		var c := s.unicode_at(i)
		if c < 48 or c > 57:
			return false
	return true


static func _is_valid_ipv6_literal(host: String) -> bool:
	if host.is_empty() or not host.contains(":"):
		return false
	for i in range(host.length()):
		var c := host.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 97 and c <= 102)
			or c == 58
		)
		if not ok:
			return false
	return true


static func _is_valid_hostname_chars(host: String) -> bool:
	if host.is_empty() or host.begins_with(".") or host.ends_with(".") or host.begins_with("-") or host.ends_with("-") or host.contains(".."):
		return false
	for i in range(host.length()):
		var c := host.unicode_at(i)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 97 and c <= 122)
			or c == 46
			or c == 45
		)
		if not ok:
			return false
	return true


static func _extract_url_host(raw_url: String) -> Dictionary:
	var clean := raw_url.strip_edges()
	if clean.is_empty():
		return {"ok": false, "reason": "empty_url"}
	for i in range(clean.length()):
		var c := clean.unicode_at(i)
		if c < 33 or c > 126 or c == 92:
			return {"ok": false, "reason": "invalid_url_characters"}
	var scheme := ""
	var rest := ""
	if clean.begins_with("http://"):
		scheme = "http"
		rest = clean.substr(7)
	elif clean.begins_with("https://"):
		scheme = "https"
		rest = clean.substr(8)
	else:
		return {"ok": false, "reason": "unsupported_scheme"}

	var auth_end := rest.length()
	for delim in ["/", "?", "#"]:
		var d_idx := rest.find(delim)
		if d_idx >= 0 and d_idx < auth_end:
			auth_end = d_idx
	var authority := rest.substr(0, auth_end)
	if authority.is_empty() or authority.contains("@"):
		return {"ok": false, "reason": "invalid_authority"}

	var host := ""
	var port := 80 if scheme == "http" else 443
	if authority.begins_with("["):
		var close_idx := authority.find("]")
		if close_idx < 2:
			return {"ok": false, "reason": "invalid_ipv6_host"}
		host = authority.substr(1, close_idx - 1).to_lower()
		if not _is_valid_ipv6_literal(host):
			return {"ok": false, "reason": "invalid_ipv6_host"}
		var tail := authority.substr(close_idx + 1)
		if tail.begins_with(":"):
			var pstr := tail.substr(1)
			if not _is_ascii_digits(pstr):
				return {"ok": false, "reason": "invalid_port"}
			port = int(pstr)
		elif not tail.is_empty():
			return {"ok": false, "reason": "invalid_authority"}
	else:
		var first_colon := authority.find(":")
		var last_colon := authority.rfind(":")
		if first_colon != last_colon:
			return {"ok": false, "reason": "invalid_authority"}
		if first_colon >= 0:
			host = authority.substr(0, first_colon).to_lower()
			var pstr := authority.substr(first_colon + 1)
			if not _is_ascii_digits(pstr):
				return {"ok": false, "reason": "invalid_port"}
			port = int(pstr)
		else:
			host = authority.to_lower()
		if not _is_valid_hostname_chars(host):
			return {"ok": false, "reason": "invalid_host"}

	if host.is_empty() or port < 1 or port > 65535:
		return {"ok": false, "reason": "invalid_host_or_port"}

	var norm_host := "[%s]" % host if host.contains(":") else host
	var base := "%s://%s:%d" % [scheme, norm_host, port]
	return {
		"ok": true,
		"scheme": scheme,
		"host": host,
		"port": port,
		"base_url": base,
	}


static func is_loopback_host(host: String) -> bool:
	var h := host.strip_edges().to_lower()
	if h.begins_with("[") and h.ends_with("]"):
		h = h.substr(1, h.length() - 2)
	return h == "127.0.0.1" or h == "localhost" or h == "::1"


static func is_loopback_url(raw_url: String) -> bool:
	var parsed := _extract_url_host(raw_url)
	if not bool(parsed.get("ok", false)):
		return false
	return is_loopback_host(str(parsed.get("host", "")))


static func validate_hub_url(raw_url: String, p_allow_lan: bool = false) -> Dictionary:
	var parsed := _extract_url_host(raw_url)
	if not bool(parsed.get("ok", false)):
		return {
			"ok": false,
			"reason": str(parsed.get("reason", "invalid_url")),
			"base_url": "",
		}
	var host := str(parsed.get("host", ""))
	if not p_allow_lan and not is_loopback_host(host):
		return {
			"ok": false,
			"reason": "loopback_only_enforced",
			"base_url": "",
		}
	return {
		"ok": true,
		"reason": "",
		"base_url": str(parsed.get("base_url", "")),
		"host": host,
		"port": int(parsed.get("port", 8700)),
		"scheme": str(parsed.get("scheme", "http")),
	}


static func validate_shell_open_url(raw_url: String, configured_hub_url: String = "", p_allow_lan: bool = false) -> bool:
	var parsed := _extract_url_host(raw_url)
	if not bool(parsed.get("ok", false)):
		return false
	var target_host := str(parsed.get("host", ""))
	if is_loopback_host(target_host):
		return true
	if p_allow_lan and not configured_hub_url.strip_edges().is_empty():
		var hub_parsed := _extract_url_host(configured_hub_url)
		if bool(hub_parsed.get("ok", false)):
			return str(hub_parsed.get("host", "")) == target_host
	return false


# ==============================================================================
# Reconnect Backoff
# ==============================================================================

func compute_backoff_sec(attempt: int) -> float:
	if attempt <= 0:
		return BACKOFF_SCHEDULE_SEC[0]
	if attempt >= BACKOFF_SCHEDULE_SEC.size():
		return MAX_BACKOFF_SEC
	return BACKOFF_SCHEDULE_SEC[attempt]


func _set_connection_state(next_state: String, next_role: String = "") -> void:
	var clean_state := next_state if VALID_STATES.has(next_state) else "offline_static"
	var clean_role := next_role if (next_role == "owner" or next_role == "spectator") else ""
	if clean_state != "connected":
		authenticated = false
		clean_role = ""
	else:
		authenticated = true
	var changed := (clean_state != connection_state) or (clean_role != role)
	connection_state = clean_state
	role = clean_role
	if clean_state == "offline_static" or clean_state == "unauthenticated":
		_hub_policy_load_epoch += 1
		if live_overlay != null:
			live_overlay.clear_overlays()
		if anthro_bridge != null:
			anthro_bridge.clear_live_anthro_metadata()
		feeds_by_id.clear()
		sync_status_payload.clear()
		promotions_history.clear()
		hub_anthro_policies.clear()
		for lk in lab_experiments.keys():
			if lab_experiments[lk] is Dictionary:
				var entry := lab_experiments[lk] as Dictionary
				if bool(entry.get("running", false)):
					entry["running"] = false
					entry["status"] = "idle"
		if clean_state == "offline_static" and _using_live_repos:
			_seed_static_repos()
	if changed:
		connection_changed.emit(connection_state, role)


# ==============================================================================
# Native Config Loading & Detection
# ==============================================================================

func load_native_config(cfg_path: String = DEFAULT_CFG_PATH) -> Dictionary:
	if not FileAccess.file_exists(cfg_path):
		return {
			"found": false,
			"enabled": false,
			"ok": true,
			"reason": "config_absent",
		}
	var cfg := ConfigFile.new()
	var err := cfg.load(cfg_path)
	if err != OK:
		return {
			"found": true,
			"enabled": false,
			"ok": false,
			"reason": "config_parse_error",
		}
	var enabled := bool(cfg.get_value("hub", "enabled", false))
	var raw_url := str(cfg.get_value("hub", "url", DEFAULT_HUB_URL)).strip_edges()
	var token := str(cfg.get_value("hub", "token", "")).strip_edges()
	var lan_flag := bool(cfg.get_value("hub", "allow_lan", false))
	if not enabled:
		return {
			"found": true,
			"enabled": false,
			"ok": true,
			"reason": "hub_disabled",
		}
	var url_check := validate_hub_url(raw_url, lan_flag)
	if not bool(url_check.get("ok", false)):
		return {
			"found": true,
			"enabled": true,
			"ok": false,
			"reason": str(url_check.get("reason", "loopback_only_enforced")),
			"allow_lan": lan_flag,
		}
	return {
		"found": true,
		"enabled": true,
		"ok": true,
		"reason": "",
		"base_url": str(url_check["base_url"]),
		"allow_lan": lan_flag,
		"has_token": not token.is_empty(),
		"token": token,
	}


func detect_and_connect(cfg_path: String = DEFAULT_CFG_PATH) -> String:
	_ensure_initialized()

	# 1. Mock transport (unit tests - zero sockets)
	if _transport != null:
		hub_base_url = DEFAULT_HUB_URL if hub_base_url.is_empty() else hub_base_url
		_set_connection_state("connecting", "")
		var st_res := _transport_request("GET", "/api/auth/status", null)
		if bool(st_res.get("ok", false)) and st_res.get("data", null) is Dictionary:
			var st := st_res["data"] as Dictionary
			spectators_enabled = bool(st.get("spectators_enabled", false))
			push_enabled = bool(st.get("push_enabled", false))
			var st_sim_sha := str(st.get("sim_sha", st.get("simSha", ""))).strip_edges().to_lower()
			if RobotFleetSim.is_valid_nonzero_hex_sha(st_sim_sha):
				sim_sha = st_sim_sha
			if bool(st.get("authenticated", false)):
				var auth_role := str(st.get("role", "owner"))
				_set_connection_state("connected", auth_role)
				refresh_all()
				_connect_transport_ws()
				return connection_state
			_set_connection_state("unauthenticated", "")
			return connection_state
		_set_connection_state("offline_static", "")
		return connection_state

	# 2. Web runtime: inspect window.__SETTLEMENT_HUB__ injected ONLY by hub/settlement_hub.py
	if OS.has_feature("web"):
		if not _is_web_hub_present():
			last_error = ""
			_set_connection_state("offline_static", "")
			return connection_state
		_wire_web_hub_callbacks()
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null:
			hub_js.syncToGodot()
			return connection_state
		_set_connection_state("connecting", "")
		return connection_state

	# 3. Native desktop: optional user://hub.cfg with strict loopback guard
	var native_cfg := load_native_config(cfg_path)
	if not bool(native_cfg.get("enabled", false)):
		last_error = ""
		_set_connection_state("offline_static", "")
		return connection_state
	if not bool(native_cfg.get("ok", false)):
		last_error = str(native_cfg.get("reason", "loopback_only_enforced"))
		_set_connection_state("offline_static", "")
		return connection_state

	hub_base_url = str(native_cfg.get("base_url", DEFAULT_HUB_URL))
	allow_lan = bool(native_cfg.get("allow_lan", false))
	_auth_token = str(native_cfg.get("token", ""))
	if _auth_token.is_empty():
		_set_connection_state("unauthenticated", "")
		return connection_state

	_set_connection_state("connecting", "")
	_start_native_auth_probe()
	return connection_state


# ==============================================================================
# REST & Session Operations
# ==============================================================================

func login_with_token(token: String) -> Dictionary:
	_ensure_initialized()
	var clean_token := token.strip_edges()
	if clean_token.is_empty():
		last_error = "token_required"
		return {"ok": false, "error": "token_required"}

	if _transport != null:
		var res := _transport_request("POST", "/api/auth/login", {"token": clean_token})
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var body := res["data"] as Dictionary
			if bool(body.get("authenticated", false)):
				_auth_token = clean_token
				last_error = ""
				reconnect_attempt = 0
				next_reconnect_delay_sec = 0.0
				_set_connection_state("connected", str(body.get("role", "owner")))
				refresh_all()
				_connect_transport_ws()
				return {"ok": true, "authenticated": true, "role": role}
		last_error = str(res.get("error", "invalid_token"))
		_set_connection_state("unauthenticated", "")
		return {"ok": false, "error": last_error}

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js == null or not _is_web_hub_present():
			return {"ok": false, "error": "offline_static"}
		hub_js.loginWithToken(clean_token)
		return {"ok": true, "async_pending": true}

	if hub_base_url.is_empty():
		return {"ok": false, "error": "offline_static"}
	_auth_token = clean_token
	last_error = ""
	_set_connection_state("connecting", "")
	_start_native_auth_probe()
	return {"ok": true, "async_pending": true}


func logout() -> Dictionary:
	_auth_token = ""
	if _transport != null:
		_transport_request("POST", "/api/auth/logout", {})
		if _transport.has_method("disconnect_ws"):
			_transport.call("disconnect_ws")
		_set_connection_state("unauthenticated", "")
		return {"ok": true}
	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null:
			hub_js.logout()
		_set_connection_state("unauthenticated", "")
		return {"ok": true}
	_close_native_ws()
	if connection_state != "offline_static":
		_set_connection_state("unauthenticated", "")
	return {"ok": true}


func refresh_all() -> Dictionary:
	_ensure_initialized()
	if _transport != null:
		var r_repos := _transport_request("GET", "/api/repos", null)
		var r_feeds := _transport_request("GET", "/api/feeds", null)
		var ok := bool(r_repos.get("ok", false))
		if ok and r_repos.get("data", null) is Dictionary:
			var rdata := r_repos["data"] as Dictionary
			if rdata.get("repos", null) is Array:
				_apply_repos_list(rdata["repos"] as Array)
		if bool(r_feeds.get("ok", false)) and r_feeds.get("data", null) is Dictionary:
			_apply_feeds_payload(r_feeds["data"] as Dictionary)
		return {
			"ok": ok,
			"repo_count": repos_by_id.size(),
			"live_anchor_count": live_overlay.get_live_anchor_count() if live_overlay != null else 0,
		}

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.refreshAll()
			return {"ok": true, "async_pending": true}
		return {"ok": false, "error": "offline_static"}

	if connection_state == "connected" and not hub_base_url.is_empty():
		_native_fetch_json("GET", "/api/repos", null, _on_native_repos_response)
		_native_fetch_json("GET", "/api/feeds", null, _on_native_feeds_response)
		_native_fetch_json("GET", "/api/anthro/policies", null, _on_native_anthro_policies_response)
		_native_fetch_json("GET", "/api/sync-status", null, _on_native_sync_status_response)
		_native_fetch_json("GET", "/api/promotions?limit=50", null, _on_native_promotions_response)
		return {"ok": true, "async_pending": true}

	return {"ok": false, "error": "not_connected"}


func is_hub_connected() -> bool:
	return connection_state == "connected" and authenticated


func is_owner_authenticated() -> bool:
	return connection_state == "connected" and authenticated and role == "owner"


func get_lab_experiment_spec(lab_key: String) -> Dictionary:
	var clean_key := lab_key.strip_edges().to_lower()
	if LAB_EXPERIMENT_SPECS.has(clean_key):
		return (LAB_EXPERIMENT_SPECS[clean_key] as Dictionary).duplicate(true)
	return {}


func _ensure_lab_experiment_entry(lab_key: String) -> Dictionary:
	var clean_key := lab_key.strip_edges().to_lower()
	if not LAB_EXPERIMENT_SPECS.has(clean_key):
		return {}
	if not lab_experiments.has(clean_key) or not (lab_experiments[clean_key] is Dictionary):
		var spec := LAB_EXPERIMENT_SPECS[clean_key] as Dictionary
		lab_experiments[clean_key] = {
			"lab_key": clean_key,
			"repo_id": str(spec["repo_id"]),
			"action_id": str(spec["action_id"]),
			"label": str(spec["label"]),
			"zone_id": str(spec["zone_id"]),
			"status": "idle",
			"http_status": 0,
			"running": false,
			"commit_sha": "",
			"exit_code": -1,
			"output_excerpt": "",
			"timestamp": "",
			"error": "",
		}
	return lab_experiments[clean_key] as Dictionary


func _find_lab_keys_for_action(repo_id: String, action_id: String) -> Array[String]:
	var clean_repo := repo_id.strip_edges()
	var clean_act := action_id.strip_edges()
	var out: Array[String] = []
	for lk in LAB_EXPERIMENT_SPECS.keys():
		var spec := LAB_EXPERIMENT_SPECS[lk] as Dictionary
		if str(spec["repo_id"]) == clean_repo:
			if clean_act.is_empty() or str(spec["action_id"]) == clean_act:
				out.append(str(lk))
	return out


static func _trim_output_excerpt(raw_text: String, max_chars: int = 180) -> String:
	var collapsed := raw_text.replace("\r\n", "\n").replace("\r", "\n").strip_edges()
	if collapsed.is_empty():
		return ""
	var lines := collapsed.split("\n", false)
	var clean_parts: PackedStringArray = []
	for ln in lines:
		var t := ln.strip_edges()
		if not t.is_empty():
			clean_parts.append(t)
		if clean_parts.size() >= 3:
			break
	var joined := " | ".join(clean_parts)
	if joined.length() > max_chars:
		return joined.left(max_chars - 3) + "..."
	return joined


func get_lab_experiment_state(lab_key: String) -> Dictionary:
	var clean_key := lab_key.strip_edges().to_lower()
	if not LAB_EXPERIMENT_SPECS.has(clean_key):
		return {
			"ok": false,
			"reason": "unknown_lab",
			"error": "unknown_lab",
			"lab_key": clean_key,
		}
	var entry := _ensure_lab_experiment_entry(clean_key).duplicate(true)
	entry["ok"] = true
	entry["connected"] = is_hub_connected()
	entry["owner_authenticated"] = is_owner_authenticated()
	entry["connection_state"] = connection_state
	entry["role"] = role
	entry["can_dispatch"] = is_owner_authenticated() and not bool(entry.get("running", false))
	return entry


func record_lab_experiment_result(lab_key: String, payload: Dictionary) -> Dictionary:
	var clean_key := lab_key.strip_edges().to_lower()
	if not LAB_EXPERIMENT_SPECS.has(clean_key):
		return {"ok": false, "reason": "unknown_lab", "lab_key": clean_key}
	var entry := _ensure_lab_experiment_entry(clean_key)
	var run_d: Dictionary = {}
	if payload.get("run", null) is Dictionary:
		run_d = payload["run"] as Dictionary

	var err_text := str(payload.get("error", "")).strip_edges()
	var exit_code := -1
	if run_d.has("exit_code") and run_d["exit_code"] != null:
		exit_code = int(run_d["exit_code"])
	elif payload.has("exit_code") and payload["exit_code"] != null:
		exit_code = int(payload["exit_code"])
	elif bool(payload.get("ok", false)) and err_text.is_empty():
		exit_code = 0

	var status_str := ""
	if run_d.has("status") and typeof(run_d["status"]) == TYPE_STRING:
		status_str = str(run_d["status"]).strip_edges().to_lower()
	elif payload.has("status") and typeof(payload["status"]) == TYPE_STRING:
		status_str = str(payload["status"]).strip_edges().to_lower()
	if status_str.is_empty():
		if not err_text.is_empty():
			status_str = "error"
		elif exit_code == 0:
			status_str = "ok"
		else:
			status_str = "failed"

	var http_status := 0
	if payload.has("http_status") and (typeof(payload["http_status"]) == TYPE_INT or typeof(payload["http_status"]) == TYPE_FLOAT):
		http_status = int(payload["http_status"])
	elif payload.has("status") and (typeof(payload["status"]) == TYPE_INT or typeof(payload["status"]) == TYPE_FLOAT):
		http_status = int(payload["status"])

	var commit_sha := str(run_d.get("commit_sha", payload.get("commit_sha", ""))).strip_edges()
	var ts_str := str(
		run_d.get("finished_at", run_d.get("started_at", payload.get("timestamp", payload.get("ts", ""))))
	).strip_edges()

	var raw_out := str(payload.get("output_excerpt", ""))
	if raw_out.strip_edges().is_empty():
		raw_out = str(payload.get("stdout", ""))
	if raw_out.strip_edges().is_empty():
		raw_out = str(payload.get("stderr", ""))
	if raw_out.strip_edges().is_empty() and run_d.get("summary", null) is Dictionary:
		var sum_d := run_d["summary"] as Dictionary
		raw_out = str(sum_d.get("stdout_preview", ""))
		if raw_out.strip_edges().is_empty():
			raw_out = str(sum_d.get("stderr_preview", ""))

	entry["status"] = status_str
	entry["http_status"] = http_status
	entry["running"] = false
	entry["commit_sha"] = commit_sha
	entry["exit_code"] = exit_code
	entry["output_excerpt"] = _trim_output_excerpt(raw_out)
	entry["timestamp"] = ts_str
	entry["error"] = err_text

	var snapshot := get_lab_experiment_state(clean_key)
	lab_experiment_updated.emit(clean_key, snapshot)
	return snapshot


func _sync_lab_experiments_from_action(repo_id: String, action_id: String, payload: Dictionary) -> void:
	var keys := _find_lab_keys_for_action(repo_id, action_id)
	for lk in keys:
		record_lab_experiment_result(lk, payload)


func dispatch_lab_experiment(lab_key: String, params: Dictionary = {}) -> Dictionary:
	_ensure_initialized()
	var clean_key := lab_key.strip_edges().to_lower()
	var spec := get_lab_experiment_spec(clean_key)
	if spec.is_empty():
		return {
			"ok": false,
			"reason": "unknown_lab",
			"error": "unknown_lab",
			"lab_key": clean_key,
			"message": "Unknown lab experiment key: %s" % clean_key,
		}

	var repo_id := str(spec["repo_id"])
	var action_id := str(spec["action_id"])

	# Strictly zero network or JS bridge calls when hub is offline.
	if connection_state == "offline_static" or connection_state == "connecting" or connection_state == "reconnecting":
		return {
			"ok": false,
			"reason": "hub_offline",
			"error": "hub_offline",
			"lab_key": clean_key,
			"repo_id": repo_id,
			"action_id": action_id,
			"message": OFFLINE_EXPERIMENT_HINT,
		}

	# Strictly zero outbound POSTs when unauthenticated or spectator role.
	if not is_owner_authenticated():
		return {
			"ok": false,
			"reason": "owner_auth_required",
			"error": "owner_auth_required",
			"lab_key": clean_key,
			"repo_id": repo_id,
			"action_id": action_id,
			"message": OWNER_AUTH_EXPERIMENT_HINT,
		}

	var entry := _ensure_lab_experiment_entry(clean_key)
	if bool(entry.get("running", false)):
		return {
			"ok": false,
			"reason": "experiment_already_running",
			"error": "experiment_already_running",
			"lab_key": clean_key,
			"repo_id": repo_id,
			"action_id": action_id,
			"message": "Experiment already running for %s (%s / %s)" % [clean_key, repo_id, action_id],
			"experiment": get_lab_experiment_state(clean_key),
		}
	entry["status"] = "running"
	entry["http_status"] = 0
	entry["running"] = true
	entry["error"] = ""
	lab_experiment_updated.emit(clean_key, get_lab_experiment_state(clean_key))

	var res := trigger_action(repo_id, action_id, params)
	if not bool(res.get("ok", false)):
		var err_str := str(res.get("error", "action_failed"))
		var http_code := int(res.get("http_status", res.get("status", 0))) if (
			typeof(res.get("http_status", 0)) == TYPE_INT or typeof(res.get("status", 0)) == TYPE_INT
		) else 0
		record_lab_experiment_result(clean_key, {
			"ok": false,
			"http_status": http_code,
			"status": "error",
			"exit_code": -1,
			"error": err_str,
		})
		return {
			"ok": false,
			"reason": err_str,
			"error": err_str,
			"lab_key": clean_key,
			"repo_id": repo_id,
			"action_id": action_id,
			"experiment": get_lab_experiment_state(clean_key),
		}

	var updated := get_lab_experiment_state(clean_key)
	if not bool(updated.get("running", false)) and str(updated.get("status", "")) == "error":
		var sync_err := str(updated.get("error", "action_rejected"))
		if sync_err.is_empty():
			sync_err = "action_rejected"
		return {
			"ok": false,
			"reason": sync_err,
			"error": sync_err,
			"lab_key": clean_key,
			"repo_id": repo_id,
			"action_id": action_id,
			"experiment": updated,
		}

	var out := {
		"ok": true,
		"lab_key": clean_key,
		"repo_id": repo_id,
		"action_id": action_id,
		"async_pending": bool(res.get("async_pending", false)),
		"experiment": updated,
	}
	if res.has("result"):
		out["result"] = res["result"]
	return out


func trigger_action(repo_id: String, action_id: String, params: Dictionary = {}) -> Dictionary:
	var clean_repo := repo_id.strip_edges()
	var clean_act := action_id.strip_edges()
	if clean_repo.is_empty() or clean_act.is_empty():
		return {"ok": false, "error": "invalid_repo_or_action"}

	var path := "/api/repos/%s/actions/%s" % [clean_repo.uri_encode(), clean_act.uri_encode()]
	var body := {"params": params}

	if _transport != null:
		var res := _transport_request("POST", path, body)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var payload := res["data"] as Dictionary
			last_action_result = payload.duplicate(true)
			if payload.get("repo", null) is Dictionary:
				_apply_single_repo(payload["repo"] as Dictionary)
			_sync_lab_experiments_from_action(clean_repo, clean_act, payload)
			action_completed.emit(clean_repo, payload)
			return {"ok": true, "result": payload}
		return {
			"ok": false,
			"http_status": int(res.get("status", 0)),
			"status": "error",
			"error": str(res.get("error", "action_failed")),
		}

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.triggerAction(clean_repo, clean_act, JSON.stringify(params))
			return {"ok": true, "async_pending": true}
		return {"ok": false, "error": "offline_static"}

	if connection_state == "connected" and not hub_base_url.is_empty():
		_native_fetch_json("POST", path, body, func(ok: bool, status: int, data: Variant, err_msg: String) -> void:
			if ok and data is Dictionary:
				var payload := data as Dictionary
				last_action_result = payload.duplicate(true)
				if payload.get("repo", null) is Dictionary:
					_apply_single_repo(payload["repo"] as Dictionary)
				_sync_lab_experiments_from_action(clean_repo, clean_act, payload)
				action_completed.emit(clean_repo, payload)
			else:
				var fail := {"ok": false, "http_status": status, "status": "error", "error": err_msg}
				_sync_lab_experiments_from_action(clean_repo, clean_act, fail)
				action_completed.emit(clean_repo, fail)
		, 125.0)
		return {"ok": true, "async_pending": true}

	return {"ok": false, "error": "not_connected"}


func commit_session(repo_id: String, summary: String, notes: String = "", metrics: Dictionary = {}) -> Dictionary:
	var clean_repo := repo_id.strip_edges()
	var clean_summary := summary.strip_edges()
	if clean_repo.is_empty() or clean_summary.is_empty():
		return {"ok": false, "error": "summary_required"}

	var path := "/api/repos/%s/commit-session" % clean_repo.uri_encode()
	var body := {
		"summary": clean_summary,
		"notes": notes,
		"metrics": metrics,
	}

	if _transport != null:
		var res := _transport_request("POST", path, body)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var payload := res["data"] as Dictionary
			if payload.get("repo", null) is Dictionary:
				_apply_single_repo(payload["repo"] as Dictionary)
			return {"ok": true, "result": payload}
		return {"ok": false, "status": int(res.get("status", 0)), "error": str(res.get("error", "commit_failed"))}

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.commitSession(clean_repo, clean_summary, notes, JSON.stringify(metrics))
			return {"ok": true, "async_pending": true}
		return {"ok": false, "error": "offline_static"}

	if connection_state == "connected" and not hub_base_url.is_empty():
		_native_fetch_json("POST", path, body, func(ok: bool, _status: int, data: Variant, _err: String) -> void:
			if ok and data is Dictionary and (data as Dictionary).get("repo", null) is Dictionary:
				_apply_single_repo((data as Dictionary)["repo"] as Dictionary)
		)
		return {"ok": true, "async_pending": true}

	return {"ok": false, "error": "not_connected"}


func merge_repo(repo_id: String, push: bool = false) -> Dictionary:
	var clean_repo := repo_id.strip_edges()
	if clean_repo.is_empty():
		return {"ok": false, "error": "invalid_repo"}

	var path := "/api/repos/%s/merge" % clean_repo.uri_encode()
	var body := {"push": push}

	if _transport != null:
		var res := _transport_request("POST", path, body)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var payload := res["data"] as Dictionary
			last_merge_result = payload.duplicate(true)
			if payload.get("repo", null) is Dictionary:
				_apply_single_repo(payload["repo"] as Dictionary)
			repo_merged.emit(clean_repo, payload)
			return {"ok": true, "result": payload}
		var err_info: Dictionary = {
			"ok": false,
			"status": int(res.get("status", 0)),
			"error": str(res.get("error", "merge_failed")),
		}
		if res.get("data", null) is Dictionary:
			err_info["detail"] = str((res["data"] as Dictionary).get("detail", err_info["error"]))
			err_info["error"] = str((res["data"] as Dictionary).get("error", err_info["error"]))
		last_merge_result = err_info.duplicate(true)
		return err_info

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.mergeRepo(clean_repo, push)
			return {"ok": true, "async_pending": true}
		return {"ok": false, "error": "offline_static"}

	if connection_state == "connected" and not hub_base_url.is_empty():
		_native_fetch_json("POST", path, body, func(ok: bool, status: int, data: Variant, err_msg: String) -> void:
			if ok and data is Dictionary:
				var payload := data as Dictionary
				last_merge_result = payload.duplicate(true)
				if payload.get("repo", null) is Dictionary:
					_apply_single_repo(payload["repo"] as Dictionary)
				repo_merged.emit(clean_repo, payload)
			else:
				var fail := {"ok": false, "status": status, "error": err_msg}
				last_merge_result = fail
				repo_merged.emit(clean_repo, fail)
		)
		return {"ok": true, "async_pending": true}

	return {"ok": false, "error": "not_connected"}


func start_lab(repo_id: String) -> Dictionary:
	var clean_repo := repo_id.strip_edges()
	if clean_repo.is_empty():
		return {"ok": false, "error": "invalid_repo"}
	var path := "/api/repos/%s/lab/start" % clean_repo.uri_encode()
	if _transport != null:
		var res := _transport_request("POST", path, {})
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			_merge_lab_status_into_repo(clean_repo, res["data"] as Dictionary)
			return {"ok": true, "lab": res["data"]}
		return {"ok": false, "status": int(res.get("status", 0)), "error": str(res.get("error", "start_lab_failed"))}
	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.startLab(clean_repo)
			return {"ok": true, "async_pending": true}
		return {"ok": false, "error": "offline_static"}
	if connection_state == "connected" and not hub_base_url.is_empty():
		_native_fetch_json("POST", path, {}, func(ok: bool, _st: int, data: Variant, _e: String) -> void:
			if ok and data is Dictionary:
				_merge_lab_status_into_repo(clean_repo, data as Dictionary)
		)
		return {"ok": true, "async_pending": true}
	return {"ok": false, "error": "not_connected"}


func stop_lab(repo_id: String) -> Dictionary:
	var clean_repo := repo_id.strip_edges()
	if clean_repo.is_empty():
		return {"ok": false, "error": "invalid_repo"}
	var path := "/api/repos/%s/lab/stop" % clean_repo.uri_encode()
	if _transport != null:
		var res := _transport_request("POST", path, {})
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			_merge_lab_status_into_repo(clean_repo, res["data"] as Dictionary)
			return {"ok": true, "lab": res["data"]}
		return {"ok": false, "status": int(res.get("status", 0)), "error": str(res.get("error", "stop_lab_failed"))}
	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.stopLab(clean_repo)
			return {"ok": true, "async_pending": true}
		return {"ok": false, "error": "offline_static"}
	if connection_state == "connected" and not hub_base_url.is_empty():
		_native_fetch_json("POST", path, {}, func(ok: bool, _st: int, data: Variant, _e: String) -> void:
			if ok and data is Dictionary:
				_merge_lab_status_into_repo(clean_repo, data as Dictionary)
		)
		return {"ok": true, "async_pending": true}
	return {"ok": false, "error": "not_connected"}


func get_last_artifact_save(lab_key: String) -> Dictionary:
	var clean := lab_key.strip_edges().to_lower()
	if last_artifact_saves.has(clean) and last_artifact_saves[clean] is Dictionary:
		return (last_artifact_saves[clean] as Dictionary).duplicate(true)
	return {}


func record_artifact_save_result(lab_key: String, result: Dictionary, from_ws: bool = false) -> Dictionary:
	var clean_lab := lab_key.strip_edges().to_lower()
	var copy := result.duplicate(true)
	copy["lab_key"] = clean_lab
	var repo_s := str(copy.get("repo_id", map_lab_key_to_repo_id(clean_lab)))
	var rel_s := str(copy.get("relpath", copy.get("filename", "")))
	var sha_s := str(copy.get("sha256", copy.get("commit_sha", "")))
	var sig := "%s|%s|%s" % [repo_s, rel_s, sha_s]
	var is_dup_ws := from_ws and not sha_s.is_empty() and sig == _last_artifact_emit_sig
	copy["duplicate_ws"] = is_dup_ws
	if not clean_lab.is_empty():
		last_artifact_saves[clean_lab] = copy.duplicate(true)
	if not is_dup_ws:
		if not sha_s.is_empty():
			_last_artifact_emit_sig = sig
		artifact_saved.emit(clean_lab, copy.duplicate(true))
	return copy


func save_experiment_artifact(
	lab_key: String,
	filename: String,
	content_text: String,
	auto_commit: bool = true,
	commit_message: String = ""
) -> Dictionary:
	_ensure_initialized()
	var clean_lab := lab_key.strip_edges().to_lower()
	var repo_id := map_lab_key_to_repo_id(clean_lab)
	if repo_id.is_empty():
		return {
			"ok": false,
			"reason": "unknown_lab",
			"error": "unknown_lab",
			"lab_key": clean_lab,
		}

	# Strictly zero outbound network or JS calls when offline.
	if connection_state == "offline_static" or connection_state == "connecting" or connection_state == "reconnecting":
		return {
			"ok": false,
			"reason": "hub_offline",
			"error": "hub_offline",
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"message": OFFLINE_ARTIFACT_HINT,
		}

	# Strictly zero outbound POSTs when unauthenticated or spectator role.
	if not is_owner_authenticated():
		return {
			"ok": false,
			"reason": "owner_auth_required",
			"error": "owner_auth_required",
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"message": OWNER_AUTH_ARTIFACT_HINT,
		}

	var clean_file := filename.strip_edges()
	if not is_valid_artifact_filename(clean_file):
		return {
			"ok": false,
			"reason": "invalid_filename",
			"error": "invalid_filename",
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"filename": clean_file,
		}

	var utf8_bytes := content_text.to_utf8_buffer()
	if utf8_bytes.is_empty():
		return {
			"ok": false,
			"reason": "empty_content",
			"error": "empty_content",
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"filename": clean_file,
		}
	if utf8_bytes.size() > MAX_ARTIFACT_BYTES:
		return {
			"ok": false,
			"reason": "payload_too_large",
			"error": "payload_too_large",
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"filename": clean_file,
		}

	if clean_file.ends_with(".json"):
		var parser := JSON.new()
		if parser.parse(content_text) != OK:
			return {
				"ok": false,
				"reason": "invalid_artifact_json",
				"error": "invalid_artifact_json",
				"lab_key": clean_lab,
				"repo_id": repo_id,
				"filename": clean_file,
			}

	var path := "/api/repos/%s/artifacts" % repo_id.uri_encode()
	var body: Dictionary = {
		"filename": clean_file,
		"content": content_text,
		"auto_commit": auto_commit,
	}
	if not commit_message.strip_edges().is_empty():
		body["commit_message"] = commit_message.strip_edges()

	if _transport != null:
		var res := _transport_request("POST", path, body)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var payload := (res["data"] as Dictionary).duplicate(true)
			if payload.get("repo", null) is Dictionary:
				_apply_single_repo(payload["repo"] as Dictionary)
			payload["ok"] = true
			payload["lab_key"] = clean_lab
			payload["repo_id"] = str(payload.get("repo_id", repo_id))
			payload["filename"] = str(payload.get("filename", clean_file))
			return record_artifact_save_result(clean_lab, payload)
		var fail := {
			"ok": false,
			"status": int(res.get("status", 0)),
			"reason": str(res.get("error", "artifact_save_failed")),
			"error": str(res.get("error", "artifact_save_failed")),
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"filename": clean_file,
		}
		return record_artifact_save_result(clean_lab, fail)

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.saveRepoArtifact(clean_lab, repo_id, clean_file, content_text, auto_commit, commit_message)
			return {
				"ok": true,
				"async_pending": true,
				"lab_key": clean_lab,
				"repo_id": repo_id,
				"filename": clean_file,
			}
		return {
			"ok": false,
			"reason": "hub_offline",
			"error": "hub_offline",
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"filename": clean_file,
		}

	if connection_state == "connected" and not hub_base_url.is_empty():
		_native_fetch_json("POST", path, body, func(ok: bool, status: int, data: Variant, err_msg: String) -> void:
			if ok and data is Dictionary:
				var payload := (data as Dictionary).duplicate(true)
				if payload.get("repo", null) is Dictionary:
					_apply_single_repo(payload["repo"] as Dictionary)
				payload["ok"] = true
				payload["lab_key"] = clean_lab
				payload["repo_id"] = str(payload.get("repo_id", repo_id))
				payload["filename"] = str(payload.get("filename", clean_file))
				record_artifact_save_result(clean_lab, payload)
			else:
				record_artifact_save_result(clean_lab, {
					"ok": false,
					"status": status,
					"reason": err_msg,
					"error": err_msg,
					"lab_key": clean_lab,
					"repo_id": repo_id,
					"filename": clean_file,
				})
		)
		return {
			"ok": true,
			"async_pending": true,
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"filename": clean_file,
		}

	return {
		"ok": false,
		"reason": "not_connected",
		"error": "not_connected",
		"lab_key": clean_lab,
		"repo_id": repo_id,
		"filename": clean_file,
	}


func get_build_sim_sha() -> String:
	if OS.has_feature("web"):
		var win: Variant = JavaScriptBridge.get_interface("window")
		if win != null:
			var build_meta: Variant = win.__LIVING_SETTLEMENT_BUILD__
			if build_meta != null:
				var b_sha := str(build_meta.simSha if build_meta.simSha != null else "").strip_edges().to_lower()
				if RobotFleetSim.is_valid_nonzero_hex_sha(b_sha):
					return b_sha
	return ""


func resolve_sim_sha(explicit_sha: String = "") -> Dictionary:
	var exp_clean := explicit_sha.strip_edges().to_lower()
	if RobotFleetSim.is_valid_nonzero_hex_sha(exp_clean):
		return {"sim_sha": exp_clean, "pinned": true, "source": "explicit"}
	var hub_clean := sim_sha.strip_edges().to_lower()
	if RobotFleetSim.is_valid_nonzero_hex_sha(hub_clean):
		return {"sim_sha": hub_clean, "pinned": true, "source": "hub_client"}
	var build_clean := get_build_sim_sha()
	if RobotFleetSim.is_valid_nonzero_hex_sha(build_clean):
		return {"sim_sha": build_clean, "pinned": true, "source": "build_manifest"}
	if is_hub_connected():
		return {"sim_sha": "auto", "pinned": false, "source": "hub_auto"}
	return {"sim_sha": "", "pinned": false, "source": "unpinned_offline"}


func resolve_repo_sha(lab_key: String = "workshop_experiments", explicit_sha: String = "") -> String:
	var exp_clean := explicit_sha.strip_edges().to_lower()
	if RobotFleetSim.is_valid_nonzero_hex_sha(exp_clean):
		return exp_clean
	var repo_id := map_lab_key_to_repo_id(lab_key)
	if repo_id.is_empty():
		var direct := lab_key.strip_edges()
		if repos_by_id.has(direct) or RobotFleetSim.REPO_PROMOTION_DIRECTIONS.has(direct):
			repo_id = direct
	if not repo_id.is_empty() and repos_by_id.has(repo_id) and repos_by_id[repo_id] is Dictionary:
		var r := repos_by_id[repo_id] as Dictionary
		var uh := str(r.get("user_head", "") if r.get("user_head", null) != null else "").strip_edges().to_lower()
		if RobotFleetSim.is_valid_nonzero_hex_sha(uh):
			return uh
		var sh := str(r.get("sim_head", "") if r.get("sim_head", null) != null else "").strip_edges().to_lower()
		if RobotFleetSim.is_valid_nonzero_hex_sha(sh):
			return sh
	if not repo_id.is_empty():
		var pinned_sha := RobotFleetSim.read_pinned_companion_repo_sha(repo_id)
		if RobotFleetSim.is_valid_nonzero_hex_sha(pinned_sha):
			return pinned_sha
	if is_hub_connected():
		return "auto"
	return ""


func get_last_promotion_result(lab_key: String) -> Dictionary:
	var clean := lab_key.strip_edges().to_lower()
	if last_promotion_results.has(clean) and last_promotion_results[clean] is Dictionary:
		return (last_promotion_results[clean] as Dictionary).duplicate(true)
	return {}


func record_contribution_promoted_result(lab_key: String, result: Dictionary, from_ws: bool = false) -> Dictionary:
	var clean_lab := lab_key.strip_edges().to_lower()
	var copy := result.duplicate(true)
	copy["lab_key"] = clean_lab
	var repo_s := str(copy.get("repo_id", map_lab_key_to_repo_id(clean_lab)))
	var cid_s := str(copy.get("contribution_id", ""))
	var sha_s := str(copy.get("sha256", copy.get("commit_sha", "")))
	var sig := "%s|%s|%s" % [repo_s, cid_s, sha_s]
	var is_dup_ws := from_ws and not sha_s.is_empty() and sig == _last_promotion_emit_sig
	copy["duplicate_ws"] = is_dup_ws
	if not clean_lab.is_empty():
		last_promotion_results[clean_lab] = copy.duplicate(true)
	if not is_dup_ws:
		if not sha_s.is_empty():
			_last_promotion_emit_sig = sig
		contribution_promoted.emit(clean_lab, copy.duplicate(true))
	return copy


func promote_contribution(
	lab_key: String,
	bundle_json_or_dict: Variant,
	auto_commit: bool = true
) -> Dictionary:
	_ensure_initialized()
	var clean_lab := lab_key.strip_edges().to_lower()
	if clean_lab.is_empty():
		clean_lab = "workshop_experiments"
	var repo_id := map_lab_key_to_repo_id(clean_lab)
	if repo_id.is_empty():
		var direct := lab_key.strip_edges()
		if repos_by_id.has(direct):
			repo_id = direct
		else:
			return {
				"ok": false,
				"reason": "unknown_lab",
				"error": "unknown_lab",
				"lab_key": clean_lab,
			}

	if connection_state == "offline_static" or connection_state == "connecting" or connection_state == "reconnecting":
		return {
			"ok": false,
			"reason": "hub_offline",
			"error": "hub_offline",
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"message": OFFLINE_PROMOTE_HINT,
		}

	if not is_owner_authenticated():
		return {
			"ok": false,
			"reason": "owner_auth_required",
			"error": "owner_auth_required",
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"message": OWNER_AUTH_PROMOTE_HINT,
		}

	var bundle_dict: Dictionary = {}
	var bundle_json: String = ""
	if bundle_json_or_dict is Dictionary:
		bundle_dict = (bundle_json_or_dict as Dictionary).duplicate(true)
		bundle_json = JSON.stringify(bundle_dict, "  ", true)
	elif bundle_json_or_dict is String:
		bundle_json = str(bundle_json_or_dict)
		var parser := JSON.new()
		if parser.parse(bundle_json) != OK or not (parser.data is Dictionary):
			return {
				"ok": false,
				"reason": "invalid_bundle_json",
				"error": "invalid_bundle_json",
				"lab_key": clean_lab,
				"repo_id": repo_id,
			}
		bundle_dict = parser.data as Dictionary
	else:
		return {
			"ok": false,
			"reason": "invalid_bundle_type",
			"error": "invalid_bundle_type",
			"lab_key": clean_lab,
			"repo_id": repo_id,
		}

	var utf8_bytes := bundle_json.to_utf8_buffer()
	if utf8_bytes.is_empty():
		return {"ok": false, "reason": "empty_content", "error": "empty_content", "lab_key": clean_lab, "repo_id": repo_id}
	if utf8_bytes.size() > MAX_ARTIFACT_BYTES:
		return {"ok": false, "reason": "payload_too_large", "error": "payload_too_large", "lab_key": clean_lab, "repo_id": repo_id}

	var val := RobotFleetSim.validate_promotion_bundle_dict(bundle_dict, repo_id)
	if not bool(val.get("ok", false)):
		return {
			"ok": false,
			"reason": str(val.get("reason", "invalid_bundle")),
			"error": str(val.get("reason", "invalid_bundle")),
			"lab_key": clean_lab,
			"repo_id": repo_id,
		}

	var cid := str(bundle_dict.get("contribution_id", ""))
	var query := "" if auto_commit else "?auto_commit=0"
	var path := "/api/repos/%s/promote%s" % [repo_id.uri_encode(), query]

	if _transport != null:
		var res := _transport_request("POST", path, bundle_dict)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var payload := (res["data"] as Dictionary).duplicate(true)
			if payload.get("repo", null) is Dictionary:
				_apply_single_repo(payload["repo"] as Dictionary)
			payload["ok"] = true
			payload["lab_key"] = clean_lab
			payload["repo_id"] = str(payload.get("repo_id", repo_id))
			payload["contribution_id"] = str(payload.get("contribution_id", cid))
			return record_contribution_promoted_result(clean_lab, payload)
		var fail := {
			"ok": false,
			"status": int(res.get("status", 0)),
			"reason": str(res.get("error", "promotion_failed")),
			"error": str(res.get("error", "promotion_failed")),
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"contribution_id": cid,
		}
		return record_contribution_promoted_result(clean_lab, fail)

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.promoteContribution(clean_lab, bundle_json, auto_commit)
			return {
				"ok": true,
				"async_pending": true,
				"lab_key": clean_lab,
				"repo_id": repo_id,
				"contribution_id": cid,
			}
		return {
			"ok": false,
			"reason": "hub_offline",
			"error": "hub_offline",
			"lab_key": clean_lab,
			"repo_id": repo_id,
		}

	if connection_state == "connected" and not hub_base_url.is_empty():
		_native_fetch_json("POST", path, bundle_dict, func(ok: bool, status: int, data: Variant, err_msg: String) -> void:
			if ok and data is Dictionary:
				var payload := (data as Dictionary).duplicate(true)
				if payload.get("repo", null) is Dictionary:
					_apply_single_repo(payload["repo"] as Dictionary)
				payload["ok"] = true
				payload["lab_key"] = clean_lab
				payload["repo_id"] = str(payload.get("repo_id", repo_id))
				payload["contribution_id"] = str(payload.get("contribution_id", cid))
				record_contribution_promoted_result(clean_lab, payload)
			else:
				record_contribution_promoted_result(clean_lab, {
					"ok": false,
					"status": status,
					"reason": err_msg,
					"error": err_msg,
					"lab_key": clean_lab,
					"repo_id": repo_id,
					"contribution_id": cid,
				})
		)
		return {
			"ok": true,
			"async_pending": true,
			"lab_key": clean_lab,
			"repo_id": repo_id,
			"contribution_id": cid,
		}

	return {
		"ok": false,
		"reason": "not_connected",
		"error": "not_connected",
		"lab_key": clean_lab,
		"repo_id": repo_id,
	}


func get_sync_status() -> Dictionary:
	return sync_status_payload.duplicate(true)


func get_promotions_history() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item in promotions_history:
		out.append(item.duplicate(true))
	return out


func _apply_sync_status_payload(payload: Dictionary) -> void:
	sync_status_payload = payload.duplicate(true)
	sync_status_updated.emit(get_sync_status())


func _apply_promotions_payload(raw_list: Array) -> void:
	promotions_history.clear()
	for item in raw_list:
		if item is Dictionary:
			promotions_history.append((item as Dictionary).duplicate(true))
	promotions_updated.emit(get_promotions_history())


func fetch_sync_status() -> Dictionary:
	_ensure_initialized()
	if not is_hub_connected():
		var code := "hub_offline" if connection_state == "offline_static" else "not_connected"
		return {"ok": false, "reason": code, "error": code, "sync_status": {}}

	if _transport != null:
		var res := _transport_request("GET", "/api/sync-status", null)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			_apply_sync_status_payload(res["data"] as Dictionary)
			return {"ok": true, "sync_status": get_sync_status()}
		return {
			"ok": false,
			"status": int(res.get("status", 0)),
			"reason": str(res.get("error", "sync_status_fetch_failed")),
			"error": str(res.get("error", "sync_status_fetch_failed")),
			"sync_status": {},
		}

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.fetchSyncStatus()
			return {"ok": true, "async_pending": true, "sync_status": get_sync_status()}
		return {"ok": false, "reason": "hub_offline", "error": "hub_offline", "sync_status": {}}

	if not hub_base_url.is_empty():
		_native_fetch_json("GET", "/api/sync-status", null, _on_native_sync_status_response)
		return {"ok": true, "async_pending": true, "sync_status": get_sync_status()}

	return {"ok": false, "reason": "not_connected", "error": "not_connected", "sync_status": {}}


func fetch_promotions(repo_id: String = "", limit: int = 50) -> Dictionary:
	_ensure_initialized()
	if not is_hub_connected():
		var code := "hub_offline" if connection_state == "offline_static" else "not_connected"
		return {"ok": false, "reason": code, "error": code, "promotions": []}

	var clamped_limit := clampi(limit, 1, 200)
	var clean_repo := repo_id.strip_edges()
	var path := "/api/promotions?limit=%d" % clamped_limit
	if not clean_repo.is_empty():
		path += "&repo_id=%s" % clean_repo.uri_encode()

	if _transport != null:
		var res := _transport_request("GET", path, null)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var arr: Variant = (res["data"] as Dictionary).get("promotions", [])
			if arr is Array:
				if clean_repo.is_empty():
					_apply_promotions_payload(arr as Array)
				return {"ok": true, "promotions": (arr as Array).duplicate(true)}
		return {
			"ok": false,
			"status": int(res.get("status", 0)),
			"reason": str(res.get("error", "promotions_fetch_failed")),
			"error": str(res.get("error", "promotions_fetch_failed")),
			"promotions": [],
		}

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.fetchPromotions(clean_repo)
			return {"ok": true, "async_pending": true, "promotions": get_promotions_history()}
		return {"ok": false, "reason": "hub_offline", "error": "hub_offline", "promotions": []}

	if not hub_base_url.is_empty():
		_native_fetch_json("GET", path, null, _on_native_promotions_response)
		return {"ok": true, "async_pending": true, "promotions": get_promotions_history()}

	return {"ok": false, "reason": "not_connected", "error": "not_connected", "promotions": []}


func get_hub_anthro_policies() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry in hub_anthro_policies:
		out.append(entry.duplicate(true))
	return out


func _apply_hub_anthro_policies(raw_policies: Array) -> void:
	hub_anthro_policies.clear()
	var seen: Dictionary = {}
	for item in raw_policies:
		if not (item is Dictionary):
			continue
		var d := item as Dictionary
		var pid := str(d.get("policy_id", d.get("id", ""))).strip_edges()
		if not is_valid_anthro_policy_id(pid) or seen.has(pid):
			continue
		seen[pid] = true
		var clean_entry := {
			"policy_id": pid,
			"id": pid,
			"filename": str(d.get("filename", "%s.json" % pid)),
			"quality": str(d.get("quality", "hub_policy")),
			"training_steps": maxi(0, int(d.get("training_steps", 0))),
			"task": str(d.get("task", "stand_balance")),
			"is_untrained": bool(d.get("is_untrained", false)),
			"physics_xml_sha256": str(d.get("physics_xml_sha256", "")).strip_edges().to_lower(),
			"source_relpath": str(d.get("source_relpath", "")),
			"bytes": maxi(0, int(d.get("bytes", 0))),
			"mtime_utc": str(d.get("mtime_utc", "")),
			"source": "hub_repo",
		}
		hub_anthro_policies.append(clean_entry)
	if anthro_bridge != null:
		anthro_bridge.set_hub_discovered_policies(hub_anthro_policies)
	hub_anthro_policies_updated.emit(get_hub_anthro_policies())


func fetch_hub_anthro_policies() -> Dictionary:
	_ensure_initialized()
	if not is_hub_connected():
		var code := "hub_offline" if connection_state == "offline_static" else "not_connected"
		return {"ok": false, "reason": code, "error": code, "policies": []}

	if _transport != null:
		var res := _transport_request("GET", "/api/anthro/policies", null)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var data_d := res["data"] as Dictionary
			var arr: Variant = data_d.get("policies", [])
			if arr is Array:
				_apply_hub_anthro_policies(arr as Array)
				return {"ok": true, "policies": get_hub_anthro_policies()}
		return {
			"ok": false,
			"status": int(res.get("status", 0)),
			"reason": str(res.get("error", "policies_fetch_failed")),
			"error": str(res.get("error", "policies_fetch_failed")),
			"policies": [],
		}

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.fetchAnthroPolicies()
			return {"ok": true, "async_pending": true, "policies": get_hub_anthro_policies()}
		return {"ok": false, "reason": "hub_offline", "error": "hub_offline", "policies": []}

	if not hub_base_url.is_empty():
		_native_fetch_json("GET", "/api/anthro/policies", null, _on_native_anthro_policies_response)
		return {"ok": true, "async_pending": true, "policies": get_hub_anthro_policies()}

	return {"ok": false, "reason": "not_connected", "error": "not_connected", "policies": []}


func cancel_pending_hub_policy_loads() -> int:
	_hub_policy_load_epoch += 1
	return _hub_policy_load_epoch


func get_hub_policy_load_epoch() -> int:
	return _hub_policy_load_epoch


func handle_async_hub_policy_payload(payload: Dictionary) -> Dictionary:
	var req_epoch := int(payload.get("load_epoch", 0))
	var policy_id := str(payload.get("policy_id", "")).strip_edges()
	if not is_hub_connected():
		return {"ok": false, "ignored": true, "reason": "disconnected", "policy_id": policy_id}
	if req_epoch > 0 and req_epoch != _hub_policy_load_epoch:
		return {"ok": false, "ignored": true, "reason": "stale_policy_load", "policy_id": policy_id}

	var ok := bool(payload.get("ok", false))
	var json_text := str(payload.get("json_text", ""))
	var auto_sel := bool(payload.get("auto_select", true))
	if not ok or json_text.is_empty():
		var err_code := str(payload.get("error", "policy_fetch_failed")).strip_edges()
		if err_code.is_empty():
			err_code = "empty_policy_json" if ok else "policy_fetch_failed"
		var fail_res: Dictionary = {
			"ok": false,
			"policy_id": policy_id,
			"status": int(payload.get("status", 0)),
			"reason": err_code,
			"error": err_code,
			"source": "hub_repo",
		}
		if anthro_bridge != null:
			anthro_bridge.record_policy_load_error(policy_id, err_code, err_code, "hub_repo")
		hub_policy_load_failed.emit(policy_id, fail_res.duplicate(true))
		return fail_res

	if json_text.to_utf8_buffer().size() > MAX_HUB_POLICY_BYTES:
		var big_res := {
			"ok": false,
			"policy_id": policy_id,
			"reason": "policy_too_large",
			"error": "Hub policy exceeds 16 MiB limit",
			"source": "hub_repo",
		}
		if anthro_bridge != null:
			anthro_bridge.record_policy_load_error(policy_id, "policy_too_large", "Hub policy exceeds 16 MiB limit", "hub_repo")
		hub_policy_load_failed.emit(policy_id, big_res.duplicate(true))
		return big_res

	if anthro_bridge == null:
		return {"ok": false, "reason": "anthro_bridge_unavailable", "error": "anthro_bridge_unavailable", "policy_id": policy_id}
	var reg := anthro_bridge.register_uploaded_policy_json(policy_id, json_text, auto_sel, "hub_repo")
	if not bool(reg.get("ok", false)):
		hub_policy_load_failed.emit(policy_id, reg.duplicate(true))
	return reg


func load_hub_anthro_policy(policy_id: String, auto_select: bool = true) -> Dictionary:
	_ensure_initialized()
	var clean_id := policy_id.strip_edges()
	var low_id := clean_id.to_lower()
	if not is_valid_anthro_policy_id(clean_id) or low_id == "manual" or low_id == "smoke_untrained":
		return {
			"ok": false,
			"reason": "invalid_policy_id",
			"error": "invalid_policy_id",
			"policy_id": clean_id,
		}

	if not is_hub_connected():
		var code := "hub_offline" if connection_state == "offline_static" else "not_connected"
		return {"ok": false, "reason": code, "error": code, "policy_id": clean_id}

	_hub_policy_load_epoch += 1
	var req_epoch := _hub_policy_load_epoch
	var path := "/api/anthro/policies/%s" % clean_id.uri_encode()

	if _transport != null:
		var res := _transport_request("GET", path, null)
		if not bool(res.get("ok", false)):
			var err_code := str(res.get("error", "policy_fetch_failed"))
			var fail := {
				"ok": false,
				"status": int(res.get("status", 0)),
				"reason": err_code,
				"error": err_code,
				"policy_id": clean_id,
				"source": "hub_repo",
			}
			if anthro_bridge != null:
				anthro_bridge.record_policy_load_error(clean_id, err_code, err_code, "hub_repo")
			hub_policy_load_failed.emit(clean_id, fail.duplicate(true))
			return fail
		var raw_json := ""
		if res.get("raw_text", null) is String:
			raw_json = str(res["raw_text"])
		elif res.get("data", null) is String:
			raw_json = str(res["data"])
		elif res.get("data", null) is Dictionary:
			raw_json = JSON.stringify(res["data"])
		return handle_async_hub_policy_payload({
			"ok": not raw_json.is_empty(),
			"policy_id": clean_id,
			"auto_select": auto_select,
			"load_epoch": req_epoch,
			"status": int(res.get("status", 200)),
			"error": "" if not raw_json.is_empty() else "empty_policy_json",
			"json_text": raw_json,
		})

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.loadAnthroPolicy(clean_id, auto_select, req_epoch)
			return {"ok": true, "async_pending": true, "policy_id": clean_id, "load_epoch": req_epoch}
		return {"ok": false, "reason": "hub_offline", "error": "hub_offline", "policy_id": clean_id}

	if not hub_base_url.is_empty():
		_native_fetch_text("GET", path, func(ok: bool, status: int, raw_text: String, err_msg: String) -> void:
			handle_async_hub_policy_payload({
				"ok": ok,
				"policy_id": clean_id,
				"auto_select": auto_select,
				"load_epoch": req_epoch,
				"status": status,
				"error": err_msg,
				"json_text": raw_text,
			})
		)
		return {"ok": true, "async_pending": true, "policy_id": clean_id, "load_epoch": req_epoch}

	return {"ok": false, "reason": "not_connected", "error": "not_connected", "policy_id": clean_id}


func save_slot_to_hub(slot: String, payload_dict: Variant) -> Dictionary:
	var clean_slot := slot.strip_edges()
	if not is_valid_slot_name(clean_slot):
		var err_info := {"ok": false, "error": "invalid_slot", "slot": clean_slot}
		save_sync_completed.emit(clean_slot, false, err_info)
		return err_info

	if connection_state != "connected" or not authenticated or role != "owner":
		var off_info := {
			"ok": false,
			"local_only": true,
			"reason": "hub_not_connected_as_owner",
			"connection_state": connection_state,
			"role": role,
		}
		last_save_sync_info = off_info
		save_sync_completed.emit(clean_slot, false, off_info)
		return off_info

	var raw_json := ""
	if payload_dict is Dictionary:
		raw_json = JSON.stringify(payload_dict)
	elif typeof(payload_dict) == TYPE_STRING:
		raw_json = str(payload_dict)
	else:
		var bad_info := {"ok": false, "error": "invalid_payload"}
		save_sync_completed.emit(clean_slot, false, bad_info)
		return bad_info

	var path := "/api/saves/%s" % clean_slot.uri_encode()

	if _transport != null:
		var res := _transport_request("PUT", path, raw_json)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var info := (res["data"] as Dictionary).duplicate(true)
			info["ok"] = true
			last_save_sync_info = info
			save_sync_completed.emit(clean_slot, true, info)
			return info
		var fail := {
			"ok": false,
			"status": int(res.get("status", 0)),
			"error": str(res.get("error", "save_sync_failed")),
		}
		last_save_sync_info = fail
		save_sync_completed.emit(clean_slot, false, fail)
		return fail

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.saveSlot(clean_slot, raw_json)
			return {"ok": true, "async_pending": true, "slot": clean_slot}
		return {"ok": false, "local_only": true, "error": "offline_static"}

	if not hub_base_url.is_empty():
		_native_fetch_json("PUT", path, raw_json, func(ok: bool, status: int, data: Variant, err_msg: String) -> void:
			var info: Dictionary = (data as Dictionary).duplicate(true) if (ok and data is Dictionary) else {"status": status, "error": err_msg}
			info["ok"] = ok
			last_save_sync_info = info
			save_sync_completed.emit(clean_slot, ok, info)
		)
		return {"ok": true, "async_pending": true, "slot": clean_slot}

	return {"ok": false, "local_only": true, "error": "offline_static"}


func load_slot_from_hub(slot: String, version: int = -1) -> Dictionary:
	var clean_slot := slot.strip_edges()
	if not is_valid_slot_name(clean_slot):
		return {"ok": false, "error": "invalid_slot"}
	if connection_state != "connected" or not authenticated:
		return {"ok": false, "error": "not_connected"}

	var path := "/api/saves/%s" % clean_slot.uri_encode()
	if version >= 1:
		path += "?version=%d" % version

	if _transport != null:
		var res := _transport_request("GET", path, null)
		if bool(res.get("ok", false)) and res.get("data", null) is Dictionary:
			var out := (res["data"] as Dictionary).duplicate(true)
			out["ok"] = true
			return out
		return {"ok": false, "status": int(res.get("status", 0)), "error": str(res.get("error", "save_not_found"))}

	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null and _is_web_hub_present():
			hub_js.loadSlot(clean_slot, version)
			return {"ok": true, "async_pending": true}
		return {"ok": false, "error": "offline_static"}

	return {"ok": false, "error": "async_load_only_on_native"}


# ==============================================================================
# Zone / Repo Queries & Proximity Lookup
# ==============================================================================

func get_repos_for_zone(zone_id: String) -> Array[Dictionary]:
	_ensure_initialized()
	var clean := zone_id.strip_edges().to_lower()
	var out: Array[Dictionary] = []
	if repos_by_zone_id.has(clean):
		for entry in (repos_by_zone_id[clean] as Array):
			if entry is Dictionary:
				out.append((entry as Dictionary).duplicate(true))
	return out


func get_repo(repo_id: String) -> Dictionary:
	_ensure_initialized()
	var clean := repo_id.strip_edges()
	if repos_by_id.has(clean) and repos_by_id[clean] is Dictionary:
		return (repos_by_id[clean] as Dictionary).duplicate(true)
	return {}


func get_all_repos() -> Array[Dictionary]:
	_ensure_initialized()
	var ids: Array[String] = []
	for k in repos_by_id.keys():
		ids.append(str(k))
	ids.sort()
	var out: Array[Dictionary] = []
	for rid in ids:
		out.append((repos_by_id[rid] as Dictionary).duplicate(true))
	return out


func get_nearest_lab_zone(player_pos: Vector3, max_distance_m: float = LAB_PROXIMITY_RADIUS_M) -> Dictionary:
	_ensure_initialized()
	var best_zone := ""
	var best_dist := INF
	for zid_var in repos_by_zone_id.keys():
		var zid := str(zid_var)
		if not RobotFleetSim.ZONE_WAYPOINTS.has(zid):
			continue
		var wp: Vector3 = RobotFleetSim.ZONE_WAYPOINTS[zid]
		# Match same campus elevation level (underground y=-8 vs surface y=0)
		if absf(wp.y - player_pos.y) > 3.5:
			continue
		var d := Vector2(player_pos.x - wp.x, player_pos.z - wp.z).length()
		if d <= max_distance_m and d < best_dist:
			best_dist = d
			best_zone = zid
	if best_zone.is_empty():
		return {}
	var zrepos := get_repos_for_zone(best_zone)
	if zrepos.is_empty():
		return {}
	return {
		"zone_id": best_zone,
		"distance_m": snappedf(best_dist, 0.01),
		"repos": zrepos,
		"primary_repo": zrepos[0],
	}


func open_web_workbench(repo_id: String, tab: String = "") -> bool:
	var clean := repo_id.strip_edges()
	var clean_tab := tab.strip_edges().to_lower()
	if OS.has_feature("web") and _is_web_hub_present():
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null:
			if clean_tab.is_empty():
				hub_js.openWorkbench(clean)
			else:
				hub_js.openWorkbench(clean, clean_tab)
			workbench_open = true
			workbench_repo_id = clean
			workbench_overlay_changed.emit(true, clean)
			return true
	return false


func close_web_workbench() -> void:
	if OS.has_feature("web"):
		var hub_js: Variant = _get_web_hub_bridge()
		if hub_js != null:
			hub_js.closeWorkbench()
	if workbench_open:
		workbench_open = false
		workbench_overlay_changed.emit(false, workbench_repo_id)


func set_workbench_state(is_open: bool, repo_id: String = "") -> void:
	var changed := (workbench_open != is_open) or (not repo_id.is_empty() and workbench_repo_id != repo_id)
	workbench_open = is_open
	if not repo_id.is_empty():
		workbench_repo_id = repo_id
	if changed:
		workbench_overlay_changed.emit(workbench_open, workbench_repo_id)


func get_hub_snapshot() -> Dictionary:
	_ensure_initialized()
	var repo_summaries: Dictionary = {}
	for rid_var in repos_by_id.keys():
		var rid := str(rid_var)
		var r: Dictionary = repos_by_id[rid]
		repo_summaries[rid] = {
			"id": rid,
			"title": str(r.get("title", rid)),
			"zone_id": str(r.get("zone_id", "")),
			"ui_kind": str(r.get("ui_kind", r.get("effective_ui_kind", "cli"))),
			"sync_state": str(r.get("sync_state", "offline_static")),
			"user_branch": r.get("user_branch", null),
			"user_head": r.get("user_head", null),
			"sim_head": r.get("sim_head", null),
			"user_dirty": bool(r.get("user_dirty", false)),
			"ahead": int(r.get("ahead", 0)),
			"behind": int(r.get("behind", 0)),
			"lab_url": str(r.get("lab_url", "")),
			"terminal_url": str(r.get("terminal_url", "")),
			"files_url": str(r.get("files_url", "")),
		}
	return {
		"connection_state": connection_state,
		"authenticated": authenticated,
		"role": role,
		"sim_sha": sim_sha,
		"repo_count": repos_by_id.size() if _using_live_repos else 0,
		"catalog_repo_count": repos_by_id.size(),
		"live_anchor_count": live_overlay.get_live_anchor_count() if live_overlay != null else 0,
		"overlay_summary": live_overlay.get_overlay_summary() if live_overlay != null else {},
		"last_event_type": last_event_type,
		"last_error": last_error,
		"reconnect_attempt": reconnect_attempt,
		"next_reconnect_delay_sec": next_reconnect_delay_sec,
		"workbench_open": workbench_open,
		"workbench_repo_id": workbench_repo_id,
		"repos": repo_summaries,
		"lab_experiments": _build_lab_experiments_snapshot(),
		"last_artifact_saves": last_artifact_saves.duplicate(true),
		"last_promotion_results": last_promotion_results.duplicate(true),
		"sync_status_summary": sync_status_payload.get("summary", {}) if sync_status_payload is Dictionary else {},
		"promotion_history_count": promotions_history.size(),
		"hub_anthro_policies": get_hub_anthro_policies(),
	}


func _build_lab_experiments_snapshot() -> Dictionary:
	var out: Dictionary = {}
	for lk in LAB_EXPERIMENT_SPECS.keys():
		out[str(lk)] = get_lab_experiment_state(str(lk))
	return out


# ==============================================================================
# WebSocket Event Handling & Reconnect State Machine
# ==============================================================================

func inject_ws_event(event_dict: Dictionary) -> void:
	_handle_ws_event(event_dict)


func simulate_ws_disconnect(reason: String = "socket_closed") -> float:
	last_error = reason
	var delay := compute_backoff_sec(reconnect_attempt)
	next_reconnect_delay_sec = delay
	reconnect_attempt += 1
	_reconnect_countdown_sec = delay
	if connection_state != "offline_static":
		_set_connection_state("reconnecting", "")
	return delay


func _handle_ws_event(event_dict: Dictionary) -> void:
	if event_dict.is_empty():
		return
	var ev_type := str(event_dict.get("type", "")).strip_edges()
	if ev_type.is_empty():
		return
	last_event_type = ev_type

	match ev_type:
		"hub.hello":
			reconnect_attempt = 0
			next_reconnect_delay_sec = 0.0
			_reconnect_countdown_sec = -1.0
			var hello_role := str(event_dict.get("role", "owner"))
			_set_connection_state("connected", hello_role)
			var repos_arr: Variant = event_dict.get("repos", null)
			if repos_arr is Array:
				_apply_repos_list(repos_arr as Array)

		"repo.updated":
			var repo_id := str(event_dict.get("repo_id", ""))
			var repo_d: Variant = event_dict.get("repo", null)
			if repo_d is Dictionary:
				var rd := repo_d as Dictionary
				if repo_id.is_empty():
					repo_id = str(rd.get("id", ""))
				_apply_single_repo(rd)
				if not repo_id.is_empty():
					repo_updated.emit(repo_id, (repos_by_id[repo_id] as Dictionary).duplicate(true))

		"repo.needs_attention":
			var repo_id := str(event_dict.get("repo_id", ""))
			var repo_d: Variant = event_dict.get("repo", null)
			var out_d: Dictionary = {}
			if repo_d is Dictionary:
				_apply_single_repo(repo_d as Dictionary)
				if repo_id.is_empty():
					repo_id = str((repo_d as Dictionary).get("id", ""))
				out_d = (repo_d as Dictionary).duplicate(true)
			out_d["reason"] = str(event_dict.get("reason", "needs_attention"))
			if event_dict.has("error"):
				out_d["error"] = event_dict["error"]
			if not repo_id.is_empty():
				repo_needs_attention.emit(repo_id, out_d)

		"repo.action_completed":
			var repo_id := str(event_dict.get("repo_id", ""))
			var action_id := str(event_dict.get("action_id", ""))
			last_action_result = event_dict.duplicate(true)
			if not repo_id.is_empty():
				_sync_lab_experiments_from_action(repo_id, action_id, event_dict)
				action_completed.emit(repo_id, event_dict.duplicate(true))

		"repo.artifact_saved":
			var art_repo_id := str(event_dict.get("repo_id", "")).strip_edges()
			var matched_lab := str(REPO_CANONICAL_LAB_KEY.get(art_repo_id, ""))
			if matched_lab.is_empty():
				for lk in LAB_ARTIFACT_REPOS.keys():
					if str(LAB_ARTIFACT_REPOS[lk]) == art_repo_id:
						matched_lab = str(lk)
						break
			var art_payload := event_dict.duplicate(true)
			art_payload["ok"] = true
			if not matched_lab.is_empty():
				record_artifact_save_result(matched_lab, art_payload, true)
			else:
				artifact_saved.emit(art_repo_id, art_payload)

		"repo.contribution_promoted":
			var prom_repo_id := str(event_dict.get("repo_id", "")).strip_edges()
			var matched_prom_lab := str(REPO_CANONICAL_LAB_KEY.get(prom_repo_id, ""))
			if matched_prom_lab.is_empty():
				for lk in LAB_ARTIFACT_REPOS.keys():
					if str(LAB_ARTIFACT_REPOS[lk]) == prom_repo_id:
						matched_prom_lab = str(lk)
						break
			var prom_payload := event_dict.duplicate(true)
			prom_payload["ok"] = true
			if not matched_prom_lab.is_empty():
				record_contribution_promoted_result(matched_prom_lab, prom_payload, true)
			else:
				contribution_promoted.emit(prom_repo_id, prom_payload)

		"sync.status_updated":
			if event_dict.get("repos", null) is Array or event_dict.get("summary", null) is Dictionary:
				_apply_sync_status_payload(event_dict)
			elif _transport == null and not OS.has_feature("web") and is_hub_connected() and not hub_base_url.is_empty():
				fetch_sync_status()
			else:
				sync_status_updated.emit(get_sync_status())

		"repo.merged":
			var repo_id := str(event_dict.get("repo_id", ""))
			last_merge_result = event_dict.duplicate(true)
			if not repo_id.is_empty():
				repo_merged.emit(repo_id, event_dict.duplicate(true))

		"anthro.model_updated":
			var payload := event_dict.duplicate(true)
			if anthro_bridge != null:
				anthro_bridge.apply_live_anthro_update(payload)
			anthro_model_updated.emit(payload)
			if _transport == null and not OS.has_feature("web") and is_hub_connected() and not hub_base_url.is_empty():
				fetch_hub_anthro_policies()

		"save.updated":
			var slot := str(event_dict.get("slot", ""))
			var info := event_dict.duplicate(true)
			info["ok"] = true
			last_save_sync_info = info
			if not slot.is_empty():
				save_sync_completed.emit(slot, true, info)


func _apply_repos_list(repos_arr: Array) -> void:
	repos_by_id.clear()
	repos_by_zone_id.clear()
	_using_live_repos = true
	for item in repos_arr:
		if item is Dictionary:
			var rd := (item as Dictionary).duplicate(true)
			var rid := str(rd.get("id", "")).strip_edges()
			if not rid.is_empty():
				repos_by_id[rid] = rd
	_rebuild_zone_index()
	repos_updated.emit(repos_by_id.duplicate(true))


func _apply_single_repo(repo_dict: Dictionary) -> void:
	var rid := str(repo_dict.get("id", "")).strip_edges()
	if rid.is_empty():
		return
	var merged: Dictionary = {}
	if repos_by_id.has(rid) and repos_by_id[rid] is Dictionary:
		merged = (repos_by_id[rid] as Dictionary).duplicate(true)
	for k in repo_dict.keys():
		merged[k] = repo_dict[k]
	repos_by_id[rid] = merged
	_using_live_repos = true
	_rebuild_zone_index()


func _merge_lab_status_into_repo(repo_id: String, lab_status: Dictionary) -> void:
	if not repos_by_id.has(repo_id) or not (repos_by_id[repo_id] is Dictionary):
		return
	var rd: Dictionary = (repos_by_id[repo_id] as Dictionary).duplicate(true)
	for k in ["effective_ui_kind", "hub_port", "lab_url", "terminal_url", "files_url", "running", "fallback_reason"]:
		if lab_status.has(k):
			rd[k] = lab_status[k]
	repos_by_id[repo_id] = rd
	_rebuild_zone_index()
	repo_updated.emit(repo_id, rd.duplicate(true))


func _apply_feeds_payload(payload: Dictionary) -> void:
	_ensure_initialized()
	if payload.has("repos") and payload["repos"] is Dictionary:
		feeds_by_id = (payload["repos"] as Dictionary).duplicate(true)
	else:
		feeds_by_id = payload.duplicate(true)

	live_overlay.apply_feeds(payload)
	if feeds_by_id.has("humanoid-robotics") and feeds_by_id["humanoid-robotics"] is Dictionary:
		var hr_feed := feeds_by_id["humanoid-robotics"] as Dictionary
		if hr_feed.get("data", null) is Dictionary and anthro_bridge != null:
			anthro_bridge.apply_live_anthro_update(hr_feed["data"] as Dictionary)

	feeds_updated.emit(feeds_by_id.duplicate(true))


# ==============================================================================
# Injectable Transport Helpers
# ==============================================================================

func _build_auth_headers() -> Dictionary:
	var h: Dictionary = {"Accept": "application/json"}
	if not _auth_token.is_empty():
		h["Authorization"] = "Bearer %s" % _auth_token
	return h


func _transport_request(method: String, path: String, body: Variant) -> Dictionary:
	if _transport == null or not _transport.has_method("request"):
		return {"ok": false, "status": 0, "error": "transport_unavailable"}
	var ret: Variant = _transport.call("request", method, path, body, _build_auth_headers())
	if ret is Dictionary:
		return ret as Dictionary
	return {"ok": false, "status": 0, "error": "invalid_transport_response"}


func _connect_transport_ws() -> void:
	if _transport != null and _transport.has_method("connect_ws"):
		_transport.call("connect_ws", "/api/events", _build_auth_headers())


# ==============================================================================
# Web Bridge Integration (window.__SETTLEMENT_HUB__ / window.__LIVING_SETTLEMENT_HUB__)
# ==============================================================================

func _is_web_hub_present() -> bool:
	if not OS.has_feature("web"):
		return false
	var win := JavaScriptBridge.get_interface("window")
	if win == null:
		return false
	var desc: Variant = win.__SETTLEMENT_HUB__
	if desc == null:
		return false
	return bool(desc.enabled)


func _get_web_hub_bridge() -> Variant:
	if not OS.has_feature("web"):
		return null
	var win := JavaScriptBridge.get_interface("window")
	if win == null:
		return null
	return win.__LIVING_SETTLEMENT_HUB__


func _wire_web_hub_callbacks() -> void:
	if _js_wired or not OS.has_feature("web"):
		return
	var hub_js: Variant = _get_web_hub_bridge()
	if hub_js == null:
		return

	var cb_state := JavaScriptBridge.create_callback(_on_js_hub_state)
	var cb_repos := JavaScriptBridge.create_callback(_on_js_hub_repos)
	var cb_feeds := JavaScriptBridge.create_callback(_on_js_hub_feeds)
	var cb_event := JavaScriptBridge.create_callback(_on_js_hub_event)
	var cb_wb := JavaScriptBridge.create_callback(_on_js_workbench_state)
	var cb_save := JavaScriptBridge.create_callback(_on_js_save_sync)
	var cb_act := JavaScriptBridge.create_callback(_on_js_hub_action_result)
	var cb_art := JavaScriptBridge.create_callback(_on_js_hub_artifact_result)
	var cb_prom := JavaScriptBridge.create_callback(_on_js_hub_promotion_result)
	var cb_sync := JavaScriptBridge.create_callback(_on_js_hub_sync_status)
	var cb_pols := JavaScriptBridge.create_callback(_on_js_hub_anthro_policies)
	var cb_pol_payload := JavaScriptBridge.create_callback(_on_js_hub_anthro_policy_payload)

	_js_callbacks.append(cb_state)
	_js_callbacks.append(cb_repos)
	_js_callbacks.append(cb_feeds)
	_js_callbacks.append(cb_event)
	_js_callbacks.append(cb_wb)
	_js_callbacks.append(cb_save)
	_js_callbacks.append(cb_act)
	_js_callbacks.append(cb_art)
	_js_callbacks.append(cb_prom)
	_js_callbacks.append(cb_sync)
	_js_callbacks.append(cb_pols)
	_js_callbacks.append(cb_pol_payload)

	hub_js._onState = cb_state
	hub_js._onRepos = cb_repos
	hub_js._onFeeds = cb_feeds
	hub_js._onEvent = cb_event
	hub_js._onWorkbench = cb_wb
	hub_js._onSaveSync = cb_save
	hub_js._onActionResult = cb_act
	hub_js._onArtifactResult = cb_art
	hub_js._onPromotionResult = cb_prom
	hub_js._onSyncStatus = cb_sync
	hub_js._onAnthroPolicies = cb_pols
	hub_js._onAnthroPolicyPayload = cb_pol_payload
	_js_wired = true


func _on_js_hub_state(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	spectators_enabled = bool(d.get("spectatorsEnabled", spectators_enabled))
	push_enabled = bool(d.get("pushEnabled", push_enabled))
	reconnect_attempt = int(d.get("reconnectAttempt", reconnect_attempt))
	next_reconnect_delay_sec = float(d.get("nextReconnectDelaySec", next_reconnect_delay_sec))
	last_error = str(d.get("lastError", ""))
	var js_sim_sha := str(d.get("simSha", d.get("sim_sha", ""))).strip_edges().to_lower()
	if RobotFleetSim.is_valid_nonzero_hex_sha(js_sim_sha):
		sim_sha = js_sim_sha
	var st := str(d.get("state", "offline_static"))
	var rl := str(d.get("role", ""))
	_set_connection_state(st, rl)


func _on_js_hub_repos(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if parsed is Array:
		_apply_repos_list(parsed as Array)
	elif parsed is Dictionary and (parsed as Dictionary).get("repos", null) is Array:
		_apply_repos_list((parsed as Dictionary)["repos"] as Array)


func _on_js_hub_feeds(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if parsed is Dictionary:
		_apply_feeds_payload(parsed as Dictionary)


func _on_js_hub_event(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if parsed is Dictionary:
		_handle_ws_event(parsed as Dictionary)


func _on_js_workbench_state(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	set_workbench_state(bool(d.get("open", false)), str(d.get("repoId", "")))


func _on_js_save_sync(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	var slot := str(d.get("slot", ""))
	var ok := bool(d.get("ok", false))
	last_save_sync_info = d.duplicate(true)
	save_sync_completed.emit(slot, ok, d)


func _on_js_hub_action_result(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	var repo_id := str(d.get("repo_id", "")).strip_edges()
	var action_id := str(d.get("action_id", "")).strip_edges()
	var ok := bool(d.get("ok", false))
	if ok and d.get("data", null) is Dictionary:
		var payload := (d["data"] as Dictionary).duplicate(true)
		last_action_result = payload.duplicate(true)
		if payload.get("repo", null) is Dictionary:
			_apply_single_repo(payload["repo"] as Dictionary)
		_sync_lab_experiments_from_action(repo_id, action_id, payload)
		if not repo_id.is_empty():
			action_completed.emit(repo_id, payload)
	else:
		var http_code := 0
		if d.has("http_status") and (typeof(d["http_status"]) == TYPE_INT or typeof(d["http_status"]) == TYPE_FLOAT):
			http_code = int(d["http_status"])
		elif d.has("status") and (typeof(d["status"]) == TYPE_INT or typeof(d["status"]) == TYPE_FLOAT):
			http_code = int(d["status"])
		var fail := {
			"ok": false,
			"http_status": http_code,
			"status": "error",
			"error": str(d.get("error", "action_failed")),
		}
		last_action_result = fail.duplicate(true)
		_sync_lab_experiments_from_action(repo_id, action_id, fail)
		if not repo_id.is_empty():
			action_completed.emit(repo_id, fail)


func _on_js_hub_artifact_result(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	var lab_key := str(d.get("lab_key", "")).strip_edges().to_lower()
	var repo_id := str(d.get("repo_id", "")).strip_edges()
	var ok := bool(d.get("ok", false))
	if ok and d.get("data", null) is Dictionary:
		var payload := (d["data"] as Dictionary).duplicate(true)
		if payload.get("repo", null) is Dictionary:
			_apply_single_repo(payload["repo"] as Dictionary)
		payload["ok"] = true
		payload["lab_key"] = lab_key
		payload["repo_id"] = str(payload.get("repo_id", repo_id))
		payload["filename"] = str(payload.get("filename", d.get("filename", "")))
		record_artifact_save_result(lab_key, payload)
	else:
		record_artifact_save_result(lab_key, {
			"ok": false,
			"lab_key": lab_key,
			"repo_id": repo_id,
			"filename": str(d.get("filename", "")),
			"status": int(d.get("status", 0)),
			"reason": str(d.get("error", "artifact_save_failed")),
			"error": str(d.get("error", "artifact_save_failed")),
		})


func _on_js_hub_promotion_result(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	var d := parsed as Dictionary
	var lab_key := str(d.get("lab_key", "")).strip_edges().to_lower()
	var repo_id := str(d.get("repo_id", "")).strip_edges()
	var ok := bool(d.get("ok", false))
	if ok and d.get("data", null) is Dictionary:
		var payload := (d["data"] as Dictionary).duplicate(true)
		if payload.get("repo", null) is Dictionary:
			_apply_single_repo(payload["repo"] as Dictionary)
		payload["ok"] = true
		payload["lab_key"] = lab_key
		payload["repo_id"] = str(payload.get("repo_id", repo_id))
		payload["contribution_id"] = str(payload.get("contribution_id", d.get("contribution_id", "")))
		record_contribution_promoted_result(lab_key, payload)
	else:
		record_contribution_promoted_result(lab_key, {
			"ok": false,
			"lab_key": lab_key,
			"repo_id": repo_id,
			"contribution_id": str(d.get("contribution_id", "")),
			"status": int(d.get("status", 0)),
			"reason": str(d.get("error", "promotion_failed")),
			"error": str(d.get("error", "promotion_failed")),
		})


func _on_js_hub_sync_status(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if parsed is Dictionary:
		_apply_sync_status_payload(parsed as Dictionary)


func _on_js_hub_anthro_policies(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if parsed is Dictionary and (parsed as Dictionary).get("policies", null) is Array:
		_apply_hub_anthro_policies((parsed as Dictionary)["policies"] as Array)
	elif parsed is Array:
		_apply_hub_anthro_policies(parsed as Array)


func _on_js_hub_anthro_policy_payload(js_args: Array) -> void:
	if js_args.is_empty():
		return
	var parsed: Variant = JSON.parse_string(str(js_args[0]))
	if not (parsed is Dictionary):
		return
	handle_async_hub_policy_payload(parsed as Dictionary)


# ==============================================================================
# Native Desktop HTTP / WebSocket Runtime (Lazy; Never Used When Offline Static)
# ==============================================================================

func _process(delta: float) -> void:
	if OS.has_feature("web") or _transport != null:
		return
	if _ws_peer != null:
		_ws_peer.poll()
		var ws_state := _ws_peer.get_ready_state()
		if ws_state == WebSocketPeer.STATE_OPEN:
			_ws_connected_prev = true
			while _ws_peer.get_available_packet_count() > 0:
				var pkt := _ws_peer.get_packet().get_string_from_utf8()
				var parsed: Variant = JSON.parse_string(pkt)
				if parsed is Dictionary:
					_handle_ws_event(parsed as Dictionary)
		elif ws_state == WebSocketPeer.STATE_CLOSED:
			_ws_peer = null
			_ws_connected_prev = false
			if not _auth_token.is_empty() and connection_state != "offline_static":
				simulate_ws_disconnect("ws_closed")
	if _reconnect_countdown_sec >= 0.0 and connection_state == "reconnecting":
		_reconnect_countdown_sec -= maxf(0.0, delta)
		if _reconnect_countdown_sec <= 0.0:
			_reconnect_countdown_sec = -1.0
			if not hub_base_url.is_empty() and not _auth_token.is_empty():
				_start_native_auth_probe()


func _close_native_ws() -> void:
	if _ws_peer != null:
		_ws_peer.close()
		_ws_peer = null
	_ws_connected_prev = false


func _start_native_auth_probe() -> void:
	if hub_base_url.is_empty():
		return
	_native_fetch_json("GET", "/api/auth/status", null, func(ok: bool, _status: int, data: Variant, err_msg: String) -> void:
		if not ok or not (data is Dictionary):
			simulate_ws_disconnect(err_msg if not err_msg.is_empty() else "hub_unreachable")
			return
		var st := data as Dictionary
		spectators_enabled = bool(st.get("spectators_enabled", false))
		push_enabled = bool(st.get("push_enabled", false))
		var st_sim_sha := str(st.get("sim_sha", st.get("simSha", ""))).strip_edges().to_lower()
		if RobotFleetSim.is_valid_nonzero_hex_sha(st_sim_sha):
			sim_sha = st_sim_sha
		if bool(st.get("authenticated", false)):
			last_error = ""
			reconnect_attempt = 0
			next_reconnect_delay_sec = 0.0
			_set_connection_state("connected", str(st.get("role", "owner")))
			refresh_all()
			_open_native_ws()
		else:
			_auth_token = ""
			last_error = "invalid_token"
			_set_connection_state("unauthenticated", "")
	)


func _open_native_ws() -> void:
	if hub_base_url.is_empty() or _auth_token.is_empty():
		return
	_close_native_ws()
	var ws_url := hub_base_url.replace("http://", "ws://").replace("https://", "wss://") + "/api/events"
	var peer := WebSocketPeer.new()
	peer.handshake_headers = PackedStringArray([
		"Authorization: Bearer %s" % _auth_token,
		"Origin: %s" % hub_base_url,
	])
	var err := peer.connect_to_url(ws_url)
	if err == OK:
		_ws_peer = peer
	else:
		simulate_ws_disconnect("ws_connect_failed")


func _on_native_repos_response(ok: bool, _status: int, data: Variant, _err: String) -> void:
	if ok and data is Dictionary and (data as Dictionary).get("repos", null) is Array:
		_apply_repos_list((data as Dictionary)["repos"] as Array)


func _on_native_feeds_response(ok: bool, _status: int, data: Variant, _err: String) -> void:
	if ok and data is Dictionary:
		_apply_feeds_payload(data as Dictionary)


func _on_native_anthro_policies_response(ok: bool, _status: int, data: Variant, _err: String) -> void:
	if ok and data is Dictionary and (data as Dictionary).get("policies", null) is Array:
		_apply_hub_anthro_policies((data as Dictionary)["policies"] as Array)


func _on_native_sync_status_response(ok: bool, _status: int, data: Variant, _err: String) -> void:
	if ok and data is Dictionary:
		_apply_sync_status_payload(data as Dictionary)


func _on_native_promotions_response(ok: bool, _status: int, data: Variant, _err: String) -> void:
	if ok and data is Dictionary and (data as Dictionary).get("promotions", null) is Array:
		_apply_promotions_payload((data as Dictionary)["promotions"] as Array)


func _native_fetch_text(
	method: String,
	path: String,
	callback: Callable,
	timeout_sec: float = 20.0
) -> void:
	if hub_base_url.is_empty() or not is_inside_tree():
		callback.call(false, 0, "", "hub_not_ready")
		return
	var req := HTTPRequest.new()
	req.timeout = maxf(1.0, timeout_sec)
	add_child(req)
	var headers := PackedStringArray(["Accept: application/json", "Origin: %s" % hub_base_url])
	if not _auth_token.is_empty():
		headers.append("Authorization: Bearer %s" % _auth_token)
	var http_method := HTTPClient.METHOD_GET if method.to_upper() == "GET" else HTTPClient.METHOD_POST
	req.request_completed.connect(func(result: int, response_code: int, _resp_headers: PackedStringArray, resp_body: PackedByteArray) -> void:
		req.queue_free()
		if result != HTTPRequest.RESULT_SUCCESS:
			callback.call(false, response_code, "", "http_transport_error_%d" % result)
			return
		var text := resp_body.get_string_from_utf8()
		var is_ok := response_code >= 200 and response_code < 300
		callback.call(is_ok, response_code, text if is_ok else "", "" if is_ok else ("http_%d" % response_code))
	)
	var err := req.request(hub_base_url + path, headers, http_method, "")
	if err != OK:
		req.queue_free()
		callback.call(false, 0, "", "http_request_init_failed")


func _native_fetch_json(
	method: String,
	path: String,
	body: Variant,
	callback: Callable,
	timeout_sec: float = 15.0
) -> void:
	if hub_base_url.is_empty() or not is_inside_tree():
		callback.call(false, 0, null, "hub_not_ready")
		return
	var req := HTTPRequest.new()
	req.timeout = maxf(1.0, timeout_sec)
	add_child(req)

	var headers := PackedStringArray(["Accept: application/json", "Origin: %s" % hub_base_url])
	if not _auth_token.is_empty():
		headers.append("Authorization: Bearer %s" % _auth_token)

	var payload_str := ""
	if body != null:
		headers.append("Content-Type: application/json")
		payload_str = str(body) if typeof(body) == TYPE_STRING else JSON.stringify(body)

	var http_method := HTTPClient.METHOD_GET
	match method.to_upper():
		"POST":
			http_method = HTTPClient.METHOD_POST
		"PUT":
			http_method = HTTPClient.METHOD_PUT
		"DELETE":
			http_method = HTTPClient.METHOD_DELETE

	req.request_completed.connect(func(result: int, response_code: int, _resp_headers: PackedStringArray, resp_body: PackedByteArray) -> void:
		req.queue_free()
		if result != HTTPRequest.RESULT_SUCCESS:
			callback.call(false, response_code, null, "http_transport_error_%d" % result)
			return
		var text := resp_body.get_string_from_utf8()
		var parsed: Variant = JSON.parse_string(text) if not text.is_empty() else {}
		var is_ok := response_code >= 200 and response_code < 300
		var err_msg := ""
		if not is_ok:
			err_msg = str((parsed as Dictionary).get("error", "http_%d" % response_code)) if parsed is Dictionary else ("http_%d" % response_code)
		callback.call(is_ok, response_code, parsed, err_msg)
	)

	var full_url := hub_base_url + path
	var err := req.request(full_url, headers, http_method, payload_str)
	if err != OK:
		req.queue_free()
		callback.call(false, 0, null, "http_request_init_failed")
