class_name LiveDataOverlay
extends RefCounted

const CATALOG_PATH := "res://data/catalog.json"

var _baseline_anchors: Dictionary = {}
var _overlay_anchors: Dictionary = {}
var _overlay_sources: Dictionary = {}
var _repo_feeds: Dictionary = {}
var _anthro_metadata: Dictionary = {}


func _init(p_baseline_anchors: Dictionary = {}) -> void:
	if not p_baseline_anchors.is_empty():
		set_baseline_anchors(p_baseline_anchors)
	else:
		load_baseline_from_catalog(CATALOG_PATH)


func load_baseline_from_catalog(catalog_path: String = CATALOG_PATH) -> bool:
	if not FileAccess.file_exists(catalog_path):
		return false
	var raw := FileAccess.get_file_as_string(catalog_path)
	if raw.is_empty():
		return false
	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return false
	var anchors_var: Variant = (parsed as Dictionary).get("verified_anchors", {})
	if anchors_var is Dictionary:
		set_baseline_anchors(anchors_var as Dictionary)
		return true
	return false


func set_baseline_anchors(anchors: Dictionary) -> void:
	_baseline_anchors = anchors.duplicate(true)


func get_baseline_anchors() -> Dictionary:
	return _baseline_anchors.duplicate(true)


func get_baseline_anchor(key: String, fallback: Variant = null) -> Variant:
	if _baseline_anchors.has(key):
		return _baseline_anchors[key]
	return fallback


func _is_valid_anchor_value(value: Variant) -> bool:
	var tv := typeof(value)
	if tv == TYPE_FLOAT:
		var f := float(value)
		return not is_nan(f) and not is_inf(f)
	if tv == TYPE_INT or tv == TYPE_BOOL or tv == TYPE_STRING:
		return true
	return false


func apply_feeds(feeds_by_id: Dictionary) -> int:
	_overlay_anchors.clear()
	_overlay_sources.clear()
	_repo_feeds.clear()
	_anthro_metadata.clear()

	if feeds_by_id.is_empty():
		return 0

	var repos_map: Dictionary = feeds_by_id
	if feeds_by_id.has("repos") and feeds_by_id["repos"] is Dictionary:
		repos_map = feeds_by_id["repos"] as Dictionary

	var repo_ids: Array[String] = []
	for k in repos_map.keys():
		repo_ids.append(str(k))
	repo_ids.sort()

	for repo_id in repo_ids:
		var feed_var: Variant = repos_map[repo_id]
		if feed_var is Dictionary:
			_apply_single_feed_internal(repo_id, feed_var as Dictionary)

	# Also support top-level verified_anchors if provided without per-repo feed entries.
	if feeds_by_id.has("verified_anchors") and feeds_by_id["verified_anchors"] is Dictionary:
		var top_anchors := feeds_by_id["verified_anchors"] as Dictionary
		for akey_var in top_anchors.keys():
			var akey := str(akey_var)
			if not _overlay_anchors.has(akey):
				var aval: Variant = top_anchors[akey_var]
				if _is_valid_anchor_value(aval):
					_overlay_anchors[akey] = aval
					_overlay_sources[akey] = "hub_feeds"

	return _overlay_anchors.size()


func apply_repo_feed(repo_id: String, feed_dict: Dictionary) -> int:
	var clean_id := repo_id.strip_edges()
	if clean_id.is_empty():
		return _overlay_anchors.size()

	# Remove prior overlay entries attributed exclusively to this repo so cleared anchors revert cleanly.
	var stale_keys: Array[String] = []
	for k_var in _overlay_sources.keys():
		if str(_overlay_sources[k_var]) == clean_id:
			stale_keys.append(str(k_var))
	for sk in stale_keys:
		_overlay_anchors.erase(sk)
		_overlay_sources.erase(sk)

	if feed_dict.is_empty():
		_repo_feeds.erase(clean_id)
		if clean_id == "humanoid-robotics":
			_anthro_metadata.clear()
		return _overlay_anchors.size()

	_apply_single_feed_internal(clean_id, feed_dict)
	return _overlay_anchors.size()


func _apply_single_feed_internal(repo_id: String, feed_dict: Dictionary) -> void:
	_repo_feeds[repo_id] = feed_dict.duplicate(true)

	var anchors_var: Variant = feed_dict.get("verified_anchors", {})
	if anchors_var is Dictionary:
		var anchors := anchors_var as Dictionary
		for akey_var in anchors.keys():
			var akey := str(akey_var).strip_edges()
			if akey.is_empty():
				continue
			var aval: Variant = anchors[akey_var]
			if _is_valid_anchor_value(aval):
				_overlay_anchors[akey] = aval
				_overlay_sources[akey] = repo_id

	var adapter := str(feed_dict.get("adapter", ""))
	if repo_id == "humanoid-robotics" or adapter == "humanoid_robotics":
		var data_var: Variant = feed_dict.get("data", {})
		if data_var is Dictionary:
			var data_d := data_var as Dictionary
			if data_d.has("anthro_digest") or data_d.has("policies") or data_d.has("file_digests"):
				_anthro_metadata = {
					"repo_id": repo_id,
					"anthro_digest": str(data_d.get("anthro_digest", "")),
					"profile": (data_d.get("profile", {}) as Dictionary).duplicate(true) if data_d.get("profile", null) is Dictionary else {},
					"policies": (data_d.get("policies", []) as Array).duplicate(true) if data_d.get("policies", null) is Array else [],
					"file_digests": (data_d.get("file_digests", {}) as Dictionary).duplicate(true) if data_d.get("file_digests", null) is Dictionary else {},
				}


func clear_overlays() -> void:
	_overlay_anchors.clear()
	_overlay_sources.clear()
	_repo_feeds.clear()
	_anthro_metadata.clear()


func get_anchor(key: String, fallback: Variant = null) -> Variant:
	if _overlay_anchors.has(key):
		return _overlay_anchors[key]
	if _baseline_anchors.has(key):
		return _baseline_anchors[key]
	return fallback


func is_anchor_live(key: String) -> bool:
	return _overlay_anchors.has(key)


func get_anchor_source(key: String) -> String:
	if _overlay_sources.has(key):
		return str(_overlay_sources[key])
	if _baseline_anchors.has(key):
		return "catalog_pinned"
	return ""


func get_effective_anchors() -> Dictionary:
	var merged := _baseline_anchors.duplicate(true)
	for k in _overlay_anchors.keys():
		merged[k] = _overlay_anchors[k]
	return merged


func get_live_anchor_count() -> int:
	return _overlay_anchors.size()


func get_repo_feed(repo_id: String) -> Dictionary:
	if _repo_feeds.has(repo_id):
		return (_repo_feeds[repo_id] as Dictionary).duplicate(true)
	return {}


func get_anthro_metadata() -> Dictionary:
	return _anthro_metadata.duplicate(true)


func get_overlay_summary() -> Dictionary:
	var live_keys: Array[String] = []
	for k in _overlay_anchors.keys():
		live_keys.append(str(k))
	live_keys.sort()

	var repos: Array[String] = []
	for r in _repo_feeds.keys():
		repos.append(str(r))
	repos.sort()

	var pol_list: Variant = _anthro_metadata.get("policies", [])
	var pol_count := (pol_list as Array).size() if pol_list is Array else 0

	return {
		"baseline_count": _baseline_anchors.size(),
		"live_anchor_count": _overlay_anchors.size(),
		"live_keys": live_keys,
		"repos_with_feeds": repos,
		"anthro_digest": str(_anthro_metadata.get("anthro_digest", "")),
		"anthro_policy_count": pol_count,
	}
