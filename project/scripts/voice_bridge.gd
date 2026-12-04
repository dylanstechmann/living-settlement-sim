class_name VoiceBridge
extends Node

signal settings_changed(settings: Dictionary)
signal stt_state_changed(listening: bool, status_text: String)
signal stt_interim_received(text: String)
signal stt_final_received(text: String)
signal tts_state_changed(speaking: bool, text: String)

const VALID_PROVIDER_MODES: Array[String] = [
	"offline_deterministic",
	"browser_webgpu_llm",
	"local_loopback_llm",
]
const DEFAULT_LLM_MODEL := "local-instruct"
const MAX_LLM_MODEL_LEN := 80
const DEFAULT_LOCAL_ENDPOINT_URL := "http://127.0.0.1:11434"
const MIN_TTS_RATE := 0.6
const MAX_TTS_RATE := 1.8
const KEYBOARD_ONLY_STATUS := "Keyboard Only (STT/TTS Off)"
const STT_UNAVAILABLE_STATUS := "Browser STT unavailable - keyboard active"

var sim: SettlementSim = null

# Keyboard-Only defaults (Review Focus #1: never auto-prompt mic or auto-speak on boot)
var stt_enabled: bool = false
var tts_enabled: bool = false
var tts_rate: float = 1.0
var provider_mode: String = "offline_deterministic"
var llm_model: String = DEFAULT_LLM_MODEL
var local_endpoint_url: String = DEFAULT_LOCAL_ENDPOINT_URL

var is_listening: bool = false
var is_speaking: bool = false
var stt_supported: bool = false
var tts_supported: bool = false
var status_message: String = KEYBOARD_ONLY_STATUS
var last_stt_transcript: String = ""
var last_tts_spoken_text: String = ""
var tts_spoken_count: int = 0

var _js_callbacks: Array = []
var _js_voice_wired: bool = false


func _ready() -> void:
	refresh_capabilities()


func _exit_tree() -> void:
	if is_listening:
		stop_listening()
	if is_speaking:
		stop_speaking()
	if _js_voice_wired and OS.has_feature("web"):
		var voice_obj: Variant = _get_web_voice_interface()
		if voice_obj != null:
			voice_obj._onSttInterim = null
			voice_obj._onSttFinal = null
			voice_obj._onSttState = null
			voice_obj._onSttError = null
			voice_obj._onTtsState = null
	_js_callbacks.clear()
	_js_voice_wired = false


## Wires VoiceBridge to SettlementSim and restores saved voice_settings WITHOUT
## requesting microphone permissions or triggering speech.
func setup(p_sim: SettlementSim) -> void:
	sim = p_sim
	refresh_capabilities()
	if sim != null:
		sync_from_sim()
	else:
		status_message = _compute_idle_status_message()


## Synchronizes VoiceBridge state from sim.voice_settings (e.g. after save/2 load).
## Never auto-starts microphone recording or auto-speaks on load.
func sync_from_sim() -> void:
	if sim == null or not (sim.voice_settings is Dictionary):
		return

	var vs: Dictionary = sim.voice_settings
	var next_stt := bool(vs.get("stt_enabled", false))
	var next_tts := bool(vs.get("tts_enabled", false))
	var raw_rate: Variant = vs.get("tts_rate", 1.0)
	var next_rate := 1.0
	if typeof(raw_rate) == TYPE_INT or typeof(raw_rate) == TYPE_FLOAT:
		var rf := float(raw_rate)
		if not is_nan(rf) and not is_inf(rf):
			next_rate = clampf(rf, MIN_TTS_RATE, MAX_TTS_RATE)

	var next_mode := str(vs.get("provider_mode", "offline_deterministic")).strip_edges()
	if not VALID_PROVIDER_MODES.has(next_mode):
		next_mode = "offline_deterministic"

	var next_model := sanitize_llm_model(str(vs.get("llm_model", DEFAULT_LLM_MODEL)))
	if next_model.is_empty():
		next_model = DEFAULT_LLM_MODEL

	var next_url := str(vs.get("local_endpoint_url", DEFAULT_LOCAL_ENDPOINT_URL)).strip_edges()
	if not is_loopback_url(next_url):
		next_url = DEFAULT_LOCAL_ENDPOINT_URL
		if next_mode == "local_loopback_llm":
			next_mode = "offline_deterministic"

	stt_enabled = next_stt
	tts_enabled = next_tts
	tts_rate = next_rate
	provider_mode = next_mode
	llm_model = next_model
	local_endpoint_url = next_url

	if is_listening:
		stop_listening()
	if is_speaking:
		stop_speaking()

	status_message = _compute_idle_status_message()
	_sync_to_sim()
	settings_changed.emit(get_settings())


## Detects browser or native TTS/STT capabilities without prompting for permissions.
func refresh_capabilities() -> Dictionary:
	if OS.has_feature("web"):
		var voice_obj: Variant = _get_web_voice_interface()
		if voice_obj != null:
			stt_supported = bool(voice_obj.sttSupported)
			tts_supported = bool(voice_obj.ttsSupported)
			_wire_web_callbacks()
		else:
			stt_supported = false
			tts_supported = false
	else:
		stt_supported = false
		if not _is_headless() and DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
			tts_supported = DisplayServer.tts_get_voices().size() > 0
		else:
			tts_supported = false

	return {
		"stt_supported": stt_supported,
		"tts_supported": tts_supported,
	}


func set_stt_enabled(enabled: bool) -> Dictionary:
	stt_enabled = enabled
	if not stt_enabled:
		stop_listening()
	else:
		refresh_capabilities()
	status_message = _compute_idle_status_message()
	_sync_to_sim()
	var settings := get_settings()
	settings_changed.emit(settings)
	return {
		"ok": true,
		"stt_enabled": stt_enabled,
		"stt_supported": stt_supported,
		"status": status_message,
		"settings": settings,
	}


func set_tts_enabled(enabled: bool) -> Dictionary:
	tts_enabled = enabled
	if not tts_enabled:
		stop_speaking()
	else:
		refresh_capabilities()
	status_message = _compute_idle_status_message()
	_sync_to_sim()
	var settings := get_settings()
	settings_changed.emit(settings)
	return {
		"ok": true,
		"tts_enabled": tts_enabled,
		"tts_supported": tts_supported,
		"status": status_message,
		"settings": settings,
	}


## One-click Keyboard-Only preset: disables both STT and TTS, stops active listening
## and speech immediately, syncs sim.voice_settings, and sets clear ASCII status.
func set_keyboard_only_mode() -> Dictionary:
	stt_enabled = false
	tts_enabled = false
	stop_listening()
	stop_speaking()
	status_message = KEYBOARD_ONLY_STATUS
	_sync_to_sim()
	var settings := get_settings()
	settings_changed.emit(settings)
	return {
		"ok": true,
		"stt_enabled": false,
		"tts_enabled": false,
		"status": status_message,
		"settings": settings,
	}


func set_tts_rate(rate: float) -> void:
	if is_nan(rate) or is_inf(rate):
		return
	tts_rate = clampf(rate, MIN_TTS_RATE, MAX_TTS_RATE)
	_sync_to_sim()
	settings_changed.emit(get_settings())


## Sanitizes an LLM model identifier to printable ASCII (<= MAX_LLM_MODEL_LEN chars).
static func sanitize_llm_model(raw: String) -> String:
	var out := ""
	var prev_space := false
	var scan_limit := mini(raw.length(), 256)
	for i in range(scan_limit):
		var code := raw.unicode_at(i)
		if code == 9 or code == 10 or code == 13 or code == 32:
			if not prev_space and not out.is_empty():
				out += " "
				prev_space = true
		elif code > 32 and code <= 126:
			out += char(code)
			prev_space = false
		if out.length() >= MAX_LLM_MODEL_LEN:
			break
	return out.strip_edges()


func set_llm_model(model: String) -> Dictionary:
	var clean_model := sanitize_llm_model(model)
	if clean_model.is_empty():
		return {
			"ok": false,
			"reason": "invalid_llm_model",
			"llm_model": llm_model,
		}
	llm_model = clean_model
	_sync_to_sim()
	settings_changed.emit(get_settings())
	return {
		"ok": true,
		"reason": "",
		"llm_model": llm_model,
	}


## Strict loopback-only URL parser (Review Focus #2/#3).
## Allows ONLY http:// or https:// targeting exact hosts 127.0.0.1, localhost, or [::1].
## Rejects remote hosts, userinfo @ tricks, query/fragment (?/#), backslash tricks, and subdomains.
static func is_loopback_url(url: String) -> bool:
	var trimmed := url.strip_edges()
	if trimmed.is_empty():
		return false

	# Reject control chars, spaces, non-ASCII, or backslashes (authority confusion tricks)
	for i in range(trimmed.length()):
		var code := trimmed.unicode_at(i)
		if code <= 32 or code >= 127 or code == 92: # 92 == '\'
			return false
	if trimmed.contains("?") or trimmed.contains("#"):
		return false

	var lower := trimmed.to_lower()
	var rest := ""
	if lower.begins_with("http://"):
		rest = lower.substr(7)
	elif lower.begins_with("https://"):
		rest = lower.substr(8)
	else:
		return false

	if rest.is_empty():
		return false

	# Extract authority up to '/', '?', or '#'
	var end_idx := rest.length()
	for sep in ["/", "?", "#"]:
		var idx := rest.find(sep)
		if idx >= 0 and idx < end_idx:
			end_idx = idx
	var authority := rest.substr(0, end_idx)
	if authority.is_empty():
		return false

	# Reject any userinfo '@' tricks (e.g. http://127.0.0.1@evil.com)
	if authority.contains("@"):
		return false

	var host := ""
	var port_str := ""
	if authority.begins_with("["):
		var close_idx := authority.find("]")
		if close_idx < 0:
			return false
		host = authority.substr(0, close_idx + 1)
		var after := authority.substr(close_idx + 1)
		if not after.is_empty():
			if not after.begins_with(":"):
				return false
			port_str = after.substr(1)
			if not _is_valid_port_str(port_str):
				return false
		return host == "[::1]"

	if authority.contains("[") or authority.contains("]"):
		return false
	if authority.count(":") > 1:
		return false

	var colon_idx := authority.find(":")
	if colon_idx >= 0:
		host = authority.substr(0, colon_idx)
		port_str = authority.substr(colon_idx + 1)
		if not _is_valid_port_str(port_str):
			return false
	else:
		host = authority

	return host == "127.0.0.1" or host == "localhost"


static func _is_valid_port_str(port_str: String) -> bool:
	if port_str.is_empty() or port_str.length() > 5:
		return false
	for i in range(port_str.length()):
		var c := port_str.unicode_at(i)
		if c < 48 or c > 57: # '0'..'9'
			return false
	var port_num := int(port_str)
	return port_num >= 1 and port_num <= 65535


## Configures optional local provider mode while strictly enforcing loopback-only endpoints.
## Rejects any non-loopback endpoint without mutating provider_mode or local_endpoint_url.
func set_provider_mode(mode: String, endpoint_url: String = "") -> Dictionary:
	var clean_mode := mode.strip_edges()
	if not VALID_PROVIDER_MODES.has(clean_mode):
		return {
			"ok": false,
			"reason": "invalid_provider_mode",
			"provider_mode": provider_mode,
			"local_endpoint_url": local_endpoint_url,
		}

	var trimmed_url := endpoint_url.strip_edges()
	var candidate_url := trimmed_url if not trimmed_url.is_empty() else local_endpoint_url

	if clean_mode == "local_loopback_llm" or not trimmed_url.is_empty():
		if not is_loopback_url(candidate_url):
			return {
				"ok": false,
				"reason": "loopback_only_enforced",
				"provider_mode": provider_mode,
				"local_endpoint_url": local_endpoint_url,
			}

	provider_mode = clean_mode
	local_endpoint_url = candidate_url
	_sync_to_sim()
	settings_changed.emit(get_settings())
	return {
		"ok": true,
		"reason": "",
		"provider_mode": provider_mode,
		"local_endpoint_url": local_endpoint_url,
	}


func set_local_endpoint_url(url: String) -> Dictionary:
	var clean_url := url.strip_edges()
	if not is_loopback_url(clean_url):
		return {
			"ok": false,
			"reason": "loopback_only_enforced",
			"provider_mode": provider_mode,
			"local_endpoint_url": local_endpoint_url,
		}
	local_endpoint_url = clean_url
	_sync_to_sim()
	settings_changed.emit(get_settings())
	return {
		"ok": true,
		"reason": "",
		"provider_mode": provider_mode,
		"local_endpoint_url": local_endpoint_url,
	}


## Starts browser push-to-talk STT when stt_enabled == true.
## Gracefully degrades to keyboard-only fallback when STT is unavailable or denied.
func start_listening() -> Dictionary:
	if not stt_enabled:
		is_listening = false
		return {
			"ok": false,
			"reason": "stt_disabled",
			"status": status_message,
		}

	refresh_capabilities()

	if OS.has_feature("web"):
		var voice_obj: Variant = _get_web_voice_interface()
		if voice_obj == null or not stt_supported:
			is_listening = false
			status_message = STT_UNAVAILABLE_STATUS
			stt_state_changed.emit(false, status_message)
			return {
				"ok": false,
				"reason": "stt_unavailable",
				"status": status_message,
			}

		_wire_web_callbacks()
		var started: Variant = voice_obj.startListening("en-US")
		var start_ok := true
		if started == null:
			start_ok = false
		elif started is bool:
			start_ok = started
		elif started is JavaScriptObject:
			var ok_prop: Variant = started.ok
			start_ok = (ok_prop is bool and ok_prop)

		if not start_ok:
			is_listening = false
			status_message = STT_UNAVAILABLE_STATUS
			stt_state_changed.emit(false, status_message)
			return {
				"ok": false,
				"reason": "stt_unavailable",
				"status": status_message,
			}

		is_listening = true
		status_message = "Listening (Web Speech STT)..."
		stt_state_changed.emit(true, status_message)
		return {
			"ok": true,
			"reason": "",
			"status": status_message,
		}

	# Native / headless fallback: browser SpeechRecognition is unavailable; keyboard stays active
	is_listening = false
	status_message = STT_UNAVAILABLE_STATUS
	stt_state_changed.emit(false, status_message)
	return {
		"ok": false,
		"reason": "stt_unavailable",
		"status": status_message,
	}


func stop_listening() -> void:
	var was_listening := is_listening
	is_listening = false

	if OS.has_feature("web"):
		var voice_obj: Variant = _get_web_voice_interface()
		if voice_obj != null:
			voice_obj.stopListening()

	status_message = _compute_idle_status_message()
	if was_listening:
		stt_state_changed.emit(false, status_message)


## Speaks a robot reply when tts_enabled == true; strict no-op returning false when disabled.
func speak(text: String) -> bool:
	return speak_reply(text)


## Speaks a robot reply when tts_enabled == true; strict no-op returning false when disabled.
func speak_reply(text: String) -> bool:
	if not tts_enabled:
		return false

	var clean_text := text.strip_edges()
	if clean_text.is_empty():
		return false

	last_tts_spoken_text = clean_text
	tts_spoken_count += 1
	is_speaking = true
	tts_state_changed.emit(true, clean_text)

	if OS.has_feature("web"):
		var voice_obj: Variant = _get_web_voice_interface()
		var web_spoken := false
		if voice_obj != null and bool(voice_obj.ttsSupported):
			_wire_web_callbacks()
			var spoken: Variant = voice_obj.speak(clean_text, tts_rate)
			web_spoken = (spoken is bool and spoken)
		if not web_spoken and not _is_headless():
			if is_speaking:
				is_speaking = false
				tts_state_changed.emit(false, clean_text)
	elif not _is_headless():
		var native_spoken := false
		if DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
			var voices := DisplayServer.tts_get_voices()
			if not voices.is_empty():
				var voice_id := _pick_native_voice_id(voices)
				if not voice_id.is_empty():
					DisplayServer.tts_stop()
					DisplayServer.tts_speak(clean_text, voice_id, 50, 1.0, tts_rate)
					native_spoken = true
		if not native_spoken:
			is_speaking = false
			tts_state_changed.emit(false, clean_text)

	return true


func stop_speaking() -> void:
	var was_speaking := is_speaking
	is_speaking = false

	if OS.has_feature("web"):
		var voice_obj: Variant = _get_web_voice_interface()
		if voice_obj != null:
			voice_obj.stopSpeaking()
	elif not _is_headless() and DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
		DisplayServer.tts_stop()

	if was_speaking:
		tts_state_changed.emit(false, "")


## Injects a simulated STT transcript for headless tests and Playwright E2E verification.
## Ignored (returns false) whenever stt_enabled == false.
func simulate_stt_transcript(text: String, is_final: bool = true) -> bool:
	if not stt_enabled:
		return false
	var clean := text.strip_edges()
	if clean.is_empty():
		return false
	if is_final:
		last_stt_transcript = clean
		stt_final_received.emit(clean)
	else:
		stt_interim_received.emit(clean)
	return true


func get_settings() -> Dictionary:
	return {
		"stt_enabled": stt_enabled,
		"tts_enabled": tts_enabled,
		"tts_rate": tts_rate,
		"provider_mode": provider_mode,
		"llm_model": llm_model,
		"local_endpoint_url": local_endpoint_url,
	}


func get_status_snapshot() -> Dictionary:
	return {
		"stt_enabled": stt_enabled,
		"tts_enabled": tts_enabled,
		"tts_rate": tts_rate,
		"provider_mode": provider_mode,
		"llm_model": llm_model,
		"local_endpoint_url": local_endpoint_url,
		"is_listening": is_listening,
		"is_speaking": is_speaking,
		"stt_supported": stt_supported,
		"tts_supported": tts_supported,
		"status_message": status_message,
		"last_stt_transcript": last_stt_transcript,
		"last_tts_spoken_text": last_tts_spoken_text,
		"tts_spoken_count": tts_spoken_count,
		"keyboard_only": (not stt_enabled) and (not tts_enabled),
	}


# ==============================================================================
# Internal Helpers & Web JavaScriptBridge Callbacks
# ==============================================================================

func _sync_to_sim() -> void:
	if sim == null:
		return
	sim.voice_settings["stt_enabled"] = stt_enabled
	sim.voice_settings["tts_enabled"] = tts_enabled
	sim.voice_settings["tts_rate"] = tts_rate
	sim.voice_settings["provider_mode"] = provider_mode
	sim.voice_settings["llm_model"] = llm_model
	sim.voice_settings["local_endpoint_url"] = local_endpoint_url


func _compute_idle_status_message() -> String:
	if not stt_enabled and not tts_enabled:
		return KEYBOARD_ONLY_STATUS
	if stt_enabled and tts_enabled:
		return "Voice Active (STT + TTS On)"
	if stt_enabled:
		return "STT On (Mic Ready) | TTS Off"
	return "Keyboard Input | TTS Spoken Replies On"


func _is_headless() -> bool:
	return DisplayServer.get_name().to_lower().contains("headless")


func _pick_native_voice_id(voices: Array[Dictionary]) -> String:
	for v in voices:
		var lang := str(v.get("language", "")).to_lower()
		if lang.begins_with("en"):
			var vid := str(v.get("id", ""))
			if not vid.is_empty():
				return vid
	return str(voices[0].get("id", "")) if not voices.is_empty() else ""


func _get_web_voice_interface() -> Variant:
	if not OS.has_feature("web"):
		return null
	var win := JavaScriptBridge.get_interface("window")
	if win == null:
		return null
	return win.__LIVING_SETTLEMENT_VOICE__


func _wire_web_callbacks() -> void:
	if _js_voice_wired or not OS.has_feature("web"):
		return
	var voice_obj: Variant = _get_web_voice_interface()
	if voice_obj == null:
		return

	var cb_interim := JavaScriptBridge.create_callback(_on_js_stt_interim)
	var cb_final := JavaScriptBridge.create_callback(_on_js_stt_final)
	var cb_state := JavaScriptBridge.create_callback(_on_js_stt_state)
	var cb_error := JavaScriptBridge.create_callback(_on_js_stt_error)
	var cb_tts := JavaScriptBridge.create_callback(_on_js_tts_state)

	# Retain all callback references on self so GDScript GC never frees them!
	_js_callbacks.append(cb_interim)
	_js_callbacks.append(cb_final)
	_js_callbacks.append(cb_state)
	_js_callbacks.append(cb_error)
	_js_callbacks.append(cb_tts)

	voice_obj._onSttInterim = cb_interim
	voice_obj._onSttFinal = cb_final
	voice_obj._onSttState = cb_state
	voice_obj._onSttError = cb_error
	voice_obj._onTtsState = cb_tts
	_js_voice_wired = true


func _on_js_stt_interim(js_args: Array) -> void:
	if not stt_enabled or js_args.is_empty():
		return
	var clean := str(js_args[0]).strip_edges()
	if not clean.is_empty():
		stt_interim_received.emit(clean)


func _on_js_stt_final(js_args: Array) -> void:
	if not stt_enabled or js_args.is_empty():
		return
	var clean := str(js_args[0]).strip_edges()
	if not clean.is_empty():
		last_stt_transcript = clean
		stt_final_received.emit(clean)


func _on_js_stt_state(js_args: Array) -> void:
	var listening := bool(js_args[0]) if js_args.size() > 0 else false
	if not stt_enabled:
		listening = false
	is_listening = listening
	if js_args.size() > 1 and not str(js_args[1]).strip_edges().is_empty():
		status_message = str(js_args[1]).strip_edges()
	else:
		status_message = "Listening (Web Speech STT)..." if is_listening else _compute_idle_status_message()
	stt_state_changed.emit(is_listening, status_message)


func _on_js_stt_error(js_args: Array) -> void:
	is_listening = false
	var err_code := str(js_args[0]).strip_edges().to_lower() if js_args.size() > 0 else "error"
	if err_code == "no-speech":
		status_message = "No speech detected - keyboard active"
	else:
		status_message = STT_UNAVAILABLE_STATUS
	stt_state_changed.emit(false, status_message)


func _on_js_tts_state(js_args: Array) -> void:
	var speaking := bool(js_args[0]) if js_args.size() > 0 else false
	var text := str(js_args[1]).strip_edges() if js_args.size() > 1 else ""
	if not tts_enabled:
		speaking = false
	is_speaking = speaking
	tts_state_changed.emit(is_speaking, text)
