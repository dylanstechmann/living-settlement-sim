class_name ChunkedNavManager
extends Node3D

signal chunks_marked_dirty(chunk_keys: Array)
signal chunks_rebaked(chunk_keys: Array)

const CHUNK_SIZE_M := CampusLayoutModel.CHUNK_SIZE_M
const NAV_BORDER_SIZE_M := 1.0
const NAV_SOURCE_GROUP := &"nav_source"

@export var auto_bake_deferred: bool = true

var chunks: Dictionary = {}
var dirty_chunks: Dictionary = {}
var rebaked_chunk_count: int = 0
var last_rebaked_chunks: Array[String] = []
var world_root: Node3D = null

var _bounds_min: Vector3 = Vector3(-40.0, -10.0, -40.0)
var _bounds_max: Vector3 = Vector3(40.0, 6.0, 40.0)
var _deferred_bake_scheduled: bool = false
var _bound_layout: CampusLayoutModel = null


func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


func setup_chunks(
	p_world_root: Node3D,
	bounds_min: Vector3 = Vector3(-40.0, -10.0, -40.0),
	bounds_max: Vector3 = Vector3(40.0, 6.0, 40.0)
) -> int:
	world_root = p_world_root
	_bounds_min = bounds_min
	_bounds_max = bounds_max
	clear_chunks()

	var cx_min := int(floor(bounds_min.x / CHUNK_SIZE_M))
	var cx_max := int(floor(maxf(bounds_min.x, bounds_max.x - 1e-4) / CHUNK_SIZE_M))
	var cz_min := int(floor(bounds_min.z / CHUNK_SIZE_M))
	var cz_max := int(floor(maxf(bounds_min.z, bounds_max.z - 1e-4) / CHUNK_SIZE_M))
	var y_min := minf(bounds_min.y, bounds_max.y)
	var y_size := maxf(2.0, absf(bounds_max.y - bounds_min.y))

	for cx in range(cx_min, cx_max + 1):
		for cz in range(cz_min, cz_max + 1):
			var key := CampusLayoutModel.chunk_coords_to_key(cx, cz)
			var region := _create_chunk_region(key, cx, cz, y_min, y_size)
			add_child(region)
			chunks[key] = region

	if is_inside_tree() and OS.has_feature("web") and not OS.has_feature("threads"):
		var world_3d := get_world_3d()
		if world_3d != null:
			NavigationServer3D.map_set_use_async_iterations(world_3d.navigation_map, false)

	return chunks.size()


func clear_chunks() -> void:
	for key in chunks.keys():
		var region: Node = chunks[key]
		if is_instance_valid(region):
			if region.get_parent() == self:
				remove_child(region)
			region.queue_free()
	chunks.clear()
	dirty_chunks.clear()
	last_rebaked_chunks.clear()
	_deferred_bake_scheduled = false


func _create_chunk_region(key: String, cx: int, cz: int, y_min: float, y_size: float) -> NavigationRegion3D:
	var region := NavigationRegion3D.new()
	region.name = "NavChunk_%s" % key
	region.position = Vector3.ZERO

	var nav_mesh := NavigationMesh.new()
	nav_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav_mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_EXPLICIT
	nav_mesh.geometry_source_group_name = NAV_SOURCE_GROUP
	nav_mesh.cell_size = 0.25
	nav_mesh.cell_height = 0.25
	nav_mesh.agent_radius = 0.50
	nav_mesh.agent_height = 1.75
	nav_mesh.agent_max_climb = 0.50
	nav_mesh.agent_max_slope = 45.0
	nav_mesh.border_size = NAV_BORDER_SIZE_M
	nav_mesh.filter_baking_aabb = AABB(
		Vector3(float(cx) * CHUNK_SIZE_M - NAV_BORDER_SIZE_M, y_min, float(cz) * CHUNK_SIZE_M - NAV_BORDER_SIZE_M),
		Vector3(CHUNK_SIZE_M + 2.0 * NAV_BORDER_SIZE_M, y_size, CHUNK_SIZE_M + 2.0 * NAV_BORDER_SIZE_M)
	)
	region.navigation_mesh = nav_mesh
	region.set_meta("chunk_key", key)
	region.bake_finished.connect(_on_chunk_bake_finished.bind(key))
	return region


func connect_layout(layout: CampusLayoutModel) -> void:
	if _bound_layout != null and _bound_layout.layout_changed.is_connected(_on_layout_changed):
		_bound_layout.layout_changed.disconnect(_on_layout_changed)
	_bound_layout = layout
	if _bound_layout != null and not _bound_layout.layout_changed.is_connected(_on_layout_changed):
		_bound_layout.layout_changed.connect(_on_layout_changed)


func _on_layout_changed(changed_chunks: Array) -> void:
	mark_chunks_dirty(changed_chunks)


func mark_chunks_dirty(chunk_keys: Array) -> Array[String]:
	var newly_marked: Array[String] = []
	for raw_key in chunk_keys:
		var key := str(raw_key).strip_edges()
		if key.is_empty():
			continue
		if not chunks.has(key):
			continue
		dirty_chunks[key] = true
		if not newly_marked.has(key):
			newly_marked.append(key)

	newly_marked.sort()
	if not newly_marked.is_empty():
		chunks_marked_dirty.emit(newly_marked)
		if auto_bake_deferred and not _deferred_bake_scheduled:
			_deferred_bake_scheduled = true
			call_deferred("_process_deferred_dirty_chunks")
	return newly_marked


func _process_deferred_dirty_chunks() -> void:
	_deferred_bake_scheduled = false
	if not dirty_chunks.is_empty():
		rebake_dirty_chunks(false)


func should_use_async_bake(sync_for_test: bool = false) -> bool:
	if sync_for_test or _is_headless():
		return false
	if OS.has_feature("web") and not OS.has_feature("threads"):
		return false
	return true


func rebake_dirty_chunks(sync_for_test: bool = false) -> int:
	if dirty_chunks.is_empty():
		last_rebaked_chunks = []
		return 0

	var keys_to_bake := get_dirty_chunk_keys()
	var baked_now: Array[String] = []
	var use_async := should_use_async_bake(sync_for_test)

	for key in keys_to_bake:
		var region := get_chunk_region(key)
		if region == null or not is_instance_valid(region):
			dirty_chunks.erase(key)
			continue
		if region.is_inside_tree() and region.is_baking():
			# Leave dirty so _on_chunk_bake_finished re-runs once the in-flight bake finishes.
			continue

		dirty_chunks.erase(key)
		if region.is_inside_tree():
			if not use_async:
				NavigationServer3D.region_set_use_async_iterations(region.get_rid(), false)
			region.bake_navigation_mesh(use_async)
			if not use_async and region.navigation_mesh != null:
				NavigationServer3D.region_set_navigation_mesh(region.get_rid(), region.navigation_mesh)
		rebaked_chunk_count += 1
		baked_now.append(key)

	last_rebaked_chunks = baked_now
	if not baked_now.is_empty():
		chunks_rebaked.emit(baked_now)
	return baked_now.size()


func bake_all_chunks(sync_for_test: bool = false) -> int:
	mark_chunks_dirty(get_chunk_keys())
	return rebake_dirty_chunks(sync_for_test)


func _on_chunk_bake_finished(chunk_key: String) -> void:
	if dirty_chunks.has(chunk_key) and auto_bake_deferred and not _deferred_bake_scheduled:
		_deferred_bake_scheduled = true
		call_deferred("_process_deferred_dirty_chunks")


func get_chunk_count() -> int:
	return chunks.size()


func get_chunk_keys() -> Array[String]:
	var out: Array[String] = []
	for k in chunks.keys():
		out.append(str(k))
	out.sort()
	return out


func get_dirty_chunk_keys() -> Array[String]:
	var out: Array[String] = []
	for k in dirty_chunks.keys():
		out.append(str(k))
	out.sort()
	return out


func is_chunk_dirty(chunk_key: String) -> bool:
	return dirty_chunks.has(chunk_key)


func get_chunk_region(chunk_key: String) -> NavigationRegion3D:
	if not chunks.has(chunk_key):
		return null
	return chunks[chunk_key] as NavigationRegion3D
