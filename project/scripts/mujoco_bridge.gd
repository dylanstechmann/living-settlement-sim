class_name MuJoCoBridge
extends Node

signal snapshot_updated(state: Dictionary)
signal backend_changed(backend_mode: String)

const DEFAULT_IDLE_STATUS := "Analytical Soft-Contact Ready (Worker Idle)"
const FALLBACK_STATUS := "Analytical Soft-Contact Fallback Active"

var sim: SettlementSim = null
var adapter: SoftContactSolverAdapter = null
var hazards: HazardEngine = null
var worker_started: bool = false
var try_local_sidecar: bool = false
var status_message: String = DEFAULT_IDLE_STATUS

var _js_callbacks: Array = []
var _js_wired: bool = false
var _web_available: bool = false
var _web_worker_failed: bool = false
var _last_backend: String = "analytical_soft_contact"
var _sidecar_http: HTTPRequest = null
var _sidecar_busy: bool = false
var _sidecar_failed: bool = false
var _sidecar_epoch: int = 0
var _inflight_sidecar_epoch: int = 0
var _web_load_inflight: bool = false
var _web_step_inflight_count: int = 0
var _web_step_dispatched_ms: int = 0


func _ready() -> void:
	_refresh_web_capability()


func is_web_step_inflight() -> bool:
	if not _web_load_inflight and _web_step_inflight_count <= 0:
		return false
	if Time.get_ticks_msec() - _web_step_dispatched_ms > 3000:
		_web_load_inflight = false
		_web_step_inflight_count = 0
		return false
	return true


func _clear_web_inflight() -> void:
	_web_load_inflight = false
	_web_step_inflight_count = 0
	_web_step_dispatched_ms = 0


func _exit_tree() -> void:
	if _js_wired and OS.has_feature("web"):
		var mj_obj: Variant = _get_web_mujoco_interface()
		if mj_obj != null:
			mj_obj._onSnapshot = null
			mj_obj._onBackendState = null
			mj_obj._onError = null
	_js_callbacks.clear()
	_js_wired = false
	if _sidecar_http != null and is_instance_valid(_sidecar_http):
		_sidecar_http.cancel_request()
		_sidecar_http.queue_free()
	_sidecar_http = null
	_sidecar_busy = false
	_inflight_sidecar_epoch = 0


func _ensure_adapter() -> void:
	if adapter == null:
		if sim != null and sim.soft_contact != null:
			adapter = sim.soft_contact
		else:
			adapter = SoftContactSolverAdapter.new()


## Wires MuJoCoBridge to SettlementSim WITHOUT starting the browser WASM Web Worker
## (Review Focus #3: strict lazy worker initialization on bench activation/stepping only).
func setup(p_sim: SettlementSim) -> void:
	bind_sim(p_sim)


func bind_sim(p_sim: SettlementSim) -> void:
	_bump_sidecar_epoch()
	sim = p_sim
	if sim != null:
		if sim.soft_contact == null:
			sim.soft_contact = SoftContactSolverAdapter.new()
		adapter = sim.soft_contact
		hazards = sim.hazards
	else:
		adapter = SoftContactSolverAdapter.new()
		hazards = null

	worker_started = false
	_web_worker_failed = false
	_sidecar_failed = false
	_clear_web_inflight()
	adapter.worker_started = false
	_last_backend = adapter.backend_mode
	status_message = DEFAULT_IDLE_STATUS
	_refresh_web_capability()


## Synchronizes bridge references & signals after save/3 load without launching the Web Worker.
func sync_from_sim() -> void:
	if sim == null:
		return
	_bump_sidecar_epoch()
	_sidecar_failed = false
	_clear_web_inflight()
	if sim.soft_contact == null:
		sim.soft_contact = SoftContactSolverAdapter.new()
	adapter = sim.soft_contact
	hazards = sim.hazards
	worker_started = adapter.worker_started
	_emit_backend_if_changed()
	snapshot_updated.emit(get_state())


func _load_bench_in_web_worker(mj_obj: Variant, target_id: String) -> bool:
	var xml := adapter.get_bench_mjcf_xml(target_id)
	var spec_json := build_bench_worker_spec_json(target_id)
	var policy_json := adapter.get_bench_policy_json(target_id)
	var loaded: Variant = mj_obj.loadBench(
		target_id,
		xml,
		spec_json,
		policy_json,
		adapter.control_mode
	)
	if _js_call_succeeded(loaded):
		_web_load_inflight = true
		_web_step_dispatched_ms = Time.get_ticks_msec()
		return true
	return false


## Lazily initializes the browser @mujoco/mujoco 4.1.0 WASM Web Worker (on Web) or optional
## loopback sidecar when a bench is explicitly opened/activated.
func activate_bench(bench_id: String = "") -> Dictionary:
	_ensure_adapter()
	var clean_id := bench_id.strip_edges()
	if not clean_id.is_empty():
		if not adapter.select_bench(clean_id):
			return {
				"ok": false,
				"error": "unknown_bench_id",
				"bench_id": adapter.active_bench_id,
			}

	_bump_sidecar_epoch()
	_clear_web_inflight()
	var target_id := adapter.active_bench_id
	if OS.has_feature("web"):
		if _web_worker_failed:
			_fallback_to_analytical(FALLBACK_STATUS)
		else:
			_refresh_web_capability()
			var mj_obj: Variant = _get_web_mujoco_interface()
			if mj_obj != null:
				if _load_bench_in_web_worker(mj_obj, target_id):
					worker_started = true
					adapter.worker_started = true
					status_message = "MuJoCo %s WASM Worker Starting" % adapter.mujoco_version
				else:
					_web_worker_failed = true
					_fallback_to_analytical("Browser WASM unavailable - analytical fallback active")
			else:
				_web_worker_failed = true
				_fallback_to_analytical(FALLBACK_STATUS)
	else:
		if _can_use_local_sidecar():
			if not _request_sidecar_post("/reset", {"bench_id": target_id, "control_mode": adapter.control_mode}):
				_set_analytical_ready()
		else:
			_set_analytical_ready()

	var state := get_state()
	state["ok"] = true
	state["error"] = ""
	snapshot_updated.emit(state)
	return state


func select_bench(bench_id: String) -> Dictionary:
	_ensure_adapter()
	if not adapter.select_bench(bench_id):
		return {
			"ok": false,
			"error": "unknown_bench_id",
			"bench_id": adapter.active_bench_id,
		}

	_bump_sidecar_epoch()
	_clear_web_inflight()
	var target_id := adapter.active_bench_id
	if OS.has_feature("web"):
		if worker_started and not _web_worker_failed:
			var mj_obj: Variant = _get_web_mujoco_interface()
			if mj_obj != null:
				if not _load_bench_in_web_worker(mj_obj, target_id):
					_web_worker_failed = true
					_fallback_to_analytical(FALLBACK_STATUS)
	elif _can_use_local_sidecar():
		_request_sidecar_post("/reset", {"bench_id": target_id, "control_mode": adapter.control_mode})

	var state := get_state()
	state["ok"] = true
	state["error"] = ""
	snapshot_updated.emit(state)
	return state


func set_command(
	target_force_n: float,
	speed: float = -1.0,
	compliance: float = -1.0,
	position_mm: float = NAN
) -> Dictionary:
	_ensure_adapter()
	var cmd_res := adapter.set_command(target_force_n, speed, compliance, position_mm)
	var state := get_state()
	state["ok"] = bool(cmd_res.get("ok", false))
	state["error"] = str(cmd_res.get("error", ""))
	return state


func set_control_mode(mode: String) -> Dictionary:
	_ensure_adapter()
	var mode_res := adapter.set_control_mode(mode)
	if bool(mode_res.get("ok", false)):
		if OS.has_feature("web") and worker_started and not _web_worker_failed:
			var mj_obj: Variant = _get_web_mujoco_interface()
			if mj_obj != null:
				mj_obj.setCommand(
					adapter.active_bench_id,
					adapter.target_force_n,
					adapter.command_position_mm,
					adapter.actuator_speed,
					adapter.pad_compliance,
					adapter.control_mode
				)
		elif _sidecar_busy:
			_bump_sidecar_epoch()
	var state := get_state()
	state["ok"] = bool(mode_res.get("ok", false))
	state["error"] = str(mode_res.get("error", ""))
	if bool(state["ok"]):
		snapshot_updated.emit(state)
	return state


func set_sidecar_url(url: String) -> Dictionary:
	_ensure_adapter()
	var res := adapter.set_sidecar_url(url)
	if bool(res.get("ok", false)):
		_sidecar_failed = false
	return res


func step_bench(steps: int = 25) -> Dictionary:
	_ensure_adapter()
	var safe_steps := clampi(steps, SoftContactSolverAdapter.MIN_STEPS, SoftContactSolverAdapter.MAX_STEPS)
	var now_h := sim.clock.sim_hours if sim != null else 0.0
	var target_id := adapter.active_bench_id

	if OS.has_feature("web"):
		if not _web_worker_failed:
			_refresh_web_capability()
			var mj_obj: Variant = _get_web_mujoco_interface()
			if mj_obj != null:
				var dispatched := true
				if not worker_started:
					if _load_bench_in_web_worker(mj_obj, target_id):
						worker_started = true
						adapter.worker_started = true
					else:
						dispatched = false
				if dispatched:
					var stepped: Variant = mj_obj.stepBench(
						target_id,
						adapter.target_force_n,
						adapter.command_position_mm,
						adapter.actuator_speed,
						adapter.pad_compliance,
						safe_steps,
						adapter.control_mode
					)
					if _js_call_succeeded(stepped):
						_web_step_inflight_count += 1
						_web_step_dispatched_ms = Time.get_ticks_msec()
						var pending_state := get_state()
						pending_state["ok"] = true
						pending_state["error"] = ""
						pending_state["async_pending"] = true
						return pending_state
			_web_worker_failed = true
			_fallback_to_analytical(FALLBACK_STATUS)
		else:
			_fallback_to_analytical(FALLBACK_STATUS)
	elif _can_use_local_sidecar():
		var posted := _request_sidecar_post("/step", {
			"bench_id": target_id,
			"command_force_n": adapter.target_force_n,
			"command_position_mm": adapter.command_position_mm,
			"substeps": safe_steps,
			"control_mode": adapter.control_mode,
			"pad_compliance": adapter.pad_compliance,
			"actuator_speed": adapter.actuator_speed,
		})
		if posted or _sidecar_busy:
			var sidecar_state := get_state()
			sidecar_state["ok"] = true
			sidecar_state["error"] = ""
			sidecar_state["async_pending"] = true
			return sidecar_state

	adapter.backend_mode = "analytical_soft_contact"
	adapter.clear_remote_policy_status()
	_emit_backend_if_changed()
	var res := adapter.step_analytical(safe_steps, hazards, now_h)
	var state := get_state()
	state["ok"] = bool(res.get("ok", true))
	state["error"] = str(res.get("error", ""))
	snapshot_updated.emit(state)
	return state


func reset_bench() -> Dictionary:
	_ensure_adapter()
	_bump_sidecar_epoch()
	_clear_web_inflight()
	adapter.reset_bench(hazards)

	var target_id := adapter.active_bench_id
	if OS.has_feature("web"):
		if worker_started and not _web_worker_failed:
			var mj_obj: Variant = _get_web_mujoco_interface()
			if mj_obj != null:
				mj_obj.resetBench(target_id)
	elif _can_use_local_sidecar():
		_request_sidecar_post("/reset", {"bench_id": target_id, "control_mode": adapter.control_mode})

	var state := get_state()
	state["ok"] = true
	state["error"] = ""
	snapshot_updated.emit(state)
	return state


## Ingests a live MuJoCo 4.1.0 snapshot from the WASM Worker, local loopback sidecar, or tests.
func ingest_external_snapshot(snapshot: Dictionary) -> Dictionary:
	_ensure_adapter()
	var now_h := sim.clock.sim_hours if sim != null else 0.0
	var res := adapter.apply_external_snapshot(snapshot, hazards, now_h)
	if not bool(res.get("ok", false)):
		return res

	worker_started = adapter.worker_started
	if adapter.backend_mode == "mujoco_wasm_worker":
		status_message = "MuJoCo %s WASM Worker Active" % adapter.mujoco_version
	elif adapter.backend_mode == "local_mujoco_sidecar":
		status_message = "MuJoCo %s Local Loopback Sidecar" % adapter.mujoco_version
	else:
		status_message = FALLBACK_STATUS

	_emit_backend_if_changed()
	var state := get_state()
	state["ok"] = true
	state["error"] = ""
	snapshot_updated.emit(state)
	return state


func get_state() -> Dictionary:
	_ensure_adapter()
	var summary := adapter.get_state_summary()
	summary["worker_started"] = worker_started
	summary["web_available"] = _web_available
	summary["web_worker_failed"] = _web_worker_failed
	summary["status_message"] = status_message
	return summary


func build_bench_worker_spec_json(bench_id: String) -> String:
	_ensure_adapter()
	var spec := adapter.get_bench_spec(bench_id)
	if spec.is_empty():
		return "{}"
	var slim := {
		"id": str(spec.get("id", bench_id)),
		"workpiece_body_name": str(spec.get("workpiece_body_name", "")),
		"primary_contact_body": spec.get("primary_contact_body", null),
		"compliance_joint_name": spec.get("compliance_joint_name", null),
		"force_aggregation_mode": str(spec.get("force_aggregation_mode", "total_workpiece_normal")),
		"actuator_control_map": spec.get("actuator_control_map", []),
		"contact_area_m2": float(spec.get("contact_area_m2", 0.001)),
		"hazard_threshold_n": float(spec.get("hazard_threshold_n", 12.0)),
		"hazard_id": str(spec.get("hazard_id", "")),
		"hazard_label": str(spec.get("hazard_label", "")),
		"timestep_s": float(spec.get("timestep_s", 0.002)),
		"substeps_per_tick": int(spec.get("substeps_per_tick", 25)),
	}
	return JSON.stringify(slim)


# ==============================================================================
# Internal Helpers, Web JavaScriptBridge & Optional Loopback Sidecar HTTP
# ==============================================================================

func _is_headless() -> bool:
	return DisplayServer.get_name().to_lower().contains("headless")


func _can_use_local_sidecar() -> bool:
	return (
		not OS.has_feature("web")
		and try_local_sidecar
		and not _sidecar_failed
		and adapter != null
		and SoftContactSolverAdapter.is_loopback_url(adapter.sidecar_url)
		and not _is_headless()
		and is_inside_tree()
	)


func _bump_sidecar_epoch() -> void:
	_sidecar_epoch += 1
	_inflight_sidecar_epoch = 0
	_sidecar_busy = false
	if _sidecar_http != null and is_instance_valid(_sidecar_http):
		_sidecar_http.cancel_request()


func _emit_backend_if_changed() -> void:
	if adapter == null:
		return
	if adapter.backend_mode != _last_backend:
		_last_backend = adapter.backend_mode
		backend_changed.emit(_last_backend)


func _set_analytical_ready() -> void:
	if adapter == null:
		return
	if adapter.backend_mode != "analytical_soft_contact":
		adapter.backend_mode = "analytical_soft_contact"
		_emit_backend_if_changed()
	status_message = DEFAULT_IDLE_STATUS if not worker_started else FALLBACK_STATUS


func _fallback_to_analytical(reason_msg: String) -> void:
	if adapter == null:
		return
	worker_started = false
	adapter.worker_started = false
	adapter.backend_mode = "analytical_soft_contact"
	adapter.clear_remote_policy_status()
	status_message = reason_msg
	_emit_backend_if_changed()


func _js_call_succeeded(ret: Variant) -> bool:
	if ret == null:
		return true
	if ret is bool:
		return bool(ret)
	if ret is Dictionary:
		return bool((ret as Dictionary).get("ok", false))
	if ret is JavaScriptObject:
		var ok_prop: Variant = ret.ok
		if ok_prop is bool:
			return bool(ok_prop)
		return true
	return false


func _get_web_mujoco_interface() -> Variant:
	if not OS.has_feature("web"):
		return null
	var win := JavaScriptBridge.get_interface("window")
	if win == null:
		return null
	return win.__LIVING_SETTLEMENT_MUJOCO__


func _refresh_web_capability() -> void:
	if not OS.has_feature("web"):
		_web_available = false
		return
	var mj_obj: Variant = _get_web_mujoco_interface()
	_web_available = (mj_obj != null)
	if _web_available:
		_wire_web_callbacks()


func _wire_web_callbacks() -> void:
	if _js_wired or not OS.has_feature("web"):
		return
	var mj_obj: Variant = _get_web_mujoco_interface()
	if mj_obj == null:
		return

	var cb_snapshot := JavaScriptBridge.create_callback(_on_js_snapshot)
	var cb_backend := JavaScriptBridge.create_callback(_on_js_backend_state)
	var cb_error := JavaScriptBridge.create_callback(_on_js_error)

	# Retain all callback references on self so GDScript GC never frees them.
	_js_callbacks.append(cb_snapshot)
	_js_callbacks.append(cb_backend)
	_js_callbacks.append(cb_error)

	mj_obj._onSnapshot = cb_snapshot
	mj_obj._onBackendState = cb_backend
	mj_obj._onError = cb_error
	_js_wired = true


func _on_js_snapshot(js_args: Array) -> void:
	if not worker_started or _web_worker_failed or js_args.is_empty():
		return
	var raw := str(js_args[0]).strip_edges()
	if raw.is_empty():
		return
	var parser := JSON.new()
	if parser.parse(raw) != OK or not (parser.data is Dictionary):
		return
	var snap_dict := parser.data as Dictionary
	var snap_bid := str(snap_dict.get("bench_id", "")).strip_edges()
	if adapter != null and (snap_bid.is_empty() or snap_bid == adapter.active_bench_id):
		if bool(snap_dict.get("reset", false)):
			_web_load_inflight = false
		else:
			_web_step_inflight_count = maxi(0, _web_step_inflight_count - 1)
	var res := ingest_external_snapshot(snap_dict)
	if not bool(res.get("ok", false)) and not bool(res.get("ignored", false)):
		var err_str := str(res.get("error", "invalid_snapshot"))
		if adapter != null:
			adapter.running = false
		var next_status := (
			"Physics solver diverged - click Reset Bench to recover"
			if err_str == "non_finite_snapshot"
			else "WASM telemetry rejected - click Reset Bench to recover"
		)
		if status_message != next_status:
			push_warning("MuJoCoBridge: rejected browser WASM snapshot (%s)" % err_str)
		status_message = next_status
		snapshot_updated.emit(get_state())


func _on_js_backend_state(js_args: Array) -> void:
	_ensure_adapter()
	if not worker_started or _web_worker_failed or js_args.is_empty():
		return
	if js_args.size() > 2:
		var msg_bid := str(js_args[2]).strip_edges()
		if not msg_bid.is_empty() and msg_bid != adapter.active_bench_id:
			return
	var next_mode := str(js_args[0]).strip_edges()
	if SoftContactSolverAdapter.VALID_BACKENDS.has(next_mode):
		adapter.backend_mode = next_mode
		if next_mode == "mujoco_wasm_worker":
			worker_started = true
			adapter.worker_started = true
		elif next_mode == "analytical_soft_contact":
			worker_started = false
			adapter.worker_started = false
	if js_args.size() > 1:
		var msg := str(js_args[1]).strip_edges()
		if not msg.is_empty():
			status_message = msg
	_emit_backend_if_changed()
	snapshot_updated.emit(get_state())


func _on_js_error(js_args: Array) -> void:
	_clear_web_inflight()
	_web_worker_failed = true
	var err_text := str(js_args[0]).strip_edges() if js_args.size() > 0 else "worker_error"
	_fallback_to_analytical("WASM fallback (%s)" % err_text)
	snapshot_updated.emit(get_state())


func _request_sidecar_post(endpoint: String, body_dict: Dictionary) -> bool:
	_ensure_adapter()
	if OS.has_feature("web") or _sidecar_busy or not is_inside_tree():
		return false
	if not SoftContactSolverAdapter.is_loopback_url(adapter.sidecar_url):
		return false
	if _sidecar_http == null or not is_instance_valid(_sidecar_http):
		_sidecar_http = HTTPRequest.new()
		_sidecar_http.name = "SidecarHTTPRequest"
		_sidecar_http.timeout = 2.0
		_sidecar_http.max_redirects = 0
		_sidecar_http.body_size_limit = 65536
		add_child(_sidecar_http)
		_sidecar_http.request_completed.connect(_on_sidecar_http_completed)

	var base := adapter.sidecar_url.trim_suffix("/")
	var full_url := "%s%s" % [base, endpoint]
	if not SoftContactSolverAdapter.is_loopback_url(full_url):
		return false

	var headers := PackedStringArray(["Content-Type: application/json"])
	var payload := JSON.stringify(body_dict)
	var err := _sidecar_http.request(full_url, headers, HTTPClient.METHOD_POST, payload)
	if err == OK:
		_sidecar_busy = true
		_inflight_sidecar_epoch = _sidecar_epoch
		return true
	return false


func _on_sidecar_http_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray
) -> void:
	var completed_epoch := _inflight_sidecar_epoch
	_sidecar_busy = false
	_inflight_sidecar_epoch = 0
	if completed_epoch != _sidecar_epoch:
		return

	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_sidecar_failed = true
		_fallback_to_analytical("Local sidecar unreachable - analytical fallback active")
		snapshot_updated.emit(get_state())
		return

	var text := body.get_string_from_utf8()
	var parser := JSON.new()
	if parser.parse(text) != OK or not (parser.data is Dictionary):
		_sidecar_failed = true
		_fallback_to_analytical("Local sidecar invalid response - analytical fallback active")
		snapshot_updated.emit(get_state())
		return

	var res := ingest_external_snapshot(parser.data as Dictionary)
	if not bool(res.get("ok", false)):
		if bool(res.get("ignored", false)):
			return
		_sidecar_failed = true
		_fallback_to_analytical("Local sidecar invalid snapshot - analytical fallback active")
		snapshot_updated.emit(get_state())
