class_name BuildModeController
extends Node3D

signal build_mode_changed(active: bool)
signal placement_committed(result: Dictionary)
signal selection_changed(type_id: String, instance_id: String)

const GHOST_COLOR_EMERALD := Color(0.18, 0.88, 0.48, 0.42)
const GHOST_COLOR_AMBER := Color(1.0, 0.72, 0.16, 0.48)
const GHOST_COLOR_RED := Color(0.95, 0.22, 0.22, 0.48)

var active: bool = false
var selected_type_id: String = "hydro_rack_4tier"
var selected_instance_id: String = ""
var grid_snap_enabled: bool = true
var grid_step_m: float = 0.5
var ghost_position: Vector3 = Vector3(0.0, CampusLayoutModel.UNDERGROUND_FLOOR_Y, 0.0)
var ghost_rotation_y: float = 0.0
var ghost_scale: Vector3 = Vector3.ONE
var ghost_level: String = "underground"

var sim: SettlementSim = null
var world_builder: WorldBuilder = null
var nav_manager: ChunkedNavManager = null
var player: PlayerController = null

var _ghost_root: Node3D = null
var _ghost_mesh: MeshInstance3D = null
var _ghost_footprint: MeshInstance3D = null
var _ghost_material: StandardMaterial3D = null
var _footprint_material: StandardMaterial3D = null
var _ghost_built: bool = false
var _has_custom_pose: bool = false


func _ready() -> void:
	_ensure_ghost()


func setup(
	p_sim: SettlementSim,
	p_world_builder: WorldBuilder,
	p_nav_manager: ChunkedNavManager,
	p_player: PlayerController
) -> void:
	sim = p_sim
	world_builder = p_world_builder
	nav_manager = p_nav_manager
	player = p_player
	_ensure_ghost()

	if player != null:
		var p_pos := _get_player_pos()
		ghost_level = "underground" if p_pos.y < -3.0 else "surface"
		var floor_y := CampusLayoutModel.UNDERGROUND_FLOOR_Y if ghost_level == "underground" else CampusLayoutModel.SURFACE_FLOOR_Y
		ghost_position = _apply_snap(Vector3(p_pos.x, floor_y, p_pos.z - 2.5))

	_refresh_ghost_visual()


func _ensure_ghost() -> void:
	if _ghost_built:
		return
	_ghost_built = true

	_ghost_root = get_node_or_null("GhostRoot") as Node3D
	if _ghost_root == null:
		_ghost_root = Node3D.new()
		_ghost_root.name = "GhostRoot"
		_ghost_root.visible = active
		add_child(_ghost_root)

	_ghost_material = StandardMaterial3D.new()
	# BoxMesh does not emit ARRAY_COLOR; keep vertex_color_use_as_albedo = false for WebGL 2 & WebGPU safety.
	_ghost_material.vertex_color_use_as_albedo = false
	_ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_material.albedo_color = GHOST_COLOR_EMERALD

	_ghost_mesh = _ghost_root.get_node_or_null("GhostMesh") as MeshInstance3D
	if _ghost_mesh == null:
		_ghost_mesh = MeshInstance3D.new()
		_ghost_mesh.name = "GhostMesh"
		var bm := BoxMesh.new()
		bm.size = Vector3(2.4, 2.3, 0.9)
		_ghost_mesh.mesh = bm
		_ghost_mesh.material_override = _ghost_material
		_ghost_mesh.position = Vector3(0.0, 1.15, 0.0)
		_ghost_root.add_child(_ghost_mesh)

	_footprint_material = StandardMaterial3D.new()
	_footprint_material.vertex_color_use_as_albedo = false
	_footprint_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_footprint_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_footprint_material.albedo_color = Color(0.18, 0.88, 0.48, 0.72)

	_ghost_footprint = _ghost_root.get_node_or_null("GhostFootprint") as MeshInstance3D
	if _ghost_footprint == null:
		_ghost_footprint = MeshInstance3D.new()
		_ghost_footprint.name = "GhostFootprint"
		var fbm := BoxMesh.new()
		fbm.size = Vector3(2.46, 0.03, 0.96)
		_ghost_footprint.mesh = fbm
		_ghost_footprint.material_override = _footprint_material
		_ghost_footprint.position = Vector3(0.0, 0.015, 0.0)
		_ghost_root.add_child(_ghost_footprint)


func set_active(enabled: bool) -> void:
	_ensure_ghost()
	var changed := (active != enabled)
	active = enabled
	if _ghost_root != null:
		_ghost_root.visible = active
	if active:
		if not _has_custom_pose and player != null:
			var p_pos := _get_player_pos()
			var lvl := "underground" if p_pos.y < -3.0 else "surface"
			var floor_y := CampusLayoutModel.UNDERGROUND_FLOOR_Y if lvl == "underground" else CampusLayoutModel.SURFACE_FLOOR_Y
			var fwd := -player.global_transform.basis.z if player.is_inside_tree() else Vector3.FORWARD
			fwd.y = 0.0
			if fwd.length_squared() > 1e-6:
				fwd = fwd.normalized()
			else:
				fwd = Vector3.FORWARD
			ghost_level = lvl
			ghost_position = _apply_snap(Vector3(p_pos.x + fwd.x * 3.0, floor_y, p_pos.z + fwd.z * 3.0))
		_refresh_ghost_visual()
	else:
		_has_custom_pose = false
		if not selected_instance_id.is_empty():
			selected_instance_id = ""
			selection_changed.emit(selected_type_id, selected_instance_id)
	if changed:
		build_mode_changed.emit(active)


func toggle_active() -> bool:
	set_active(not active)
	return active


## Compatibility alias matching task-8-brief.md.
func toggle() -> bool:
	return toggle_active()


func select_buildable(type_id: String) -> bool:
	_ensure_ghost()
	if sim != null:
		var spec := sim.layout.get_buildable_spec(type_id)
		if spec.is_empty():
			return false
	selected_type_id = type_id
	selected_instance_id = ""
	ghost_scale = Vector3.ONE
	_refresh_ghost_visual()
	selection_changed.emit(selected_type_id, selected_instance_id)
	return true


func select_existing_item(instance_id: String) -> bool:
	_ensure_ghost()
	if sim == null or not sim.layout.items.has(instance_id):
		return false
	var item: Dictionary = sim.layout.items[instance_id]
	selected_instance_id = instance_id
	selected_type_id = str(item.get("type_id", selected_type_id))
	ghost_level = str(item.get("level", ghost_level))
	ghost_position = item.get("position", ghost_position)
	ghost_rotation_y = float(item.get("rotation_y", 0.0))
	ghost_scale = item.get("scale", Vector3.ONE)
	_has_custom_pose = true
	_refresh_ghost_visual()
	selection_changed.emit(selected_type_id, selected_instance_id)
	return true


func rotate_ghost(delta_rad: float) -> void:
	if is_nan(delta_rad) or is_inf(delta_rad):
		return
	ghost_rotation_y = wrapf(ghost_rotation_y + delta_rad, -PI, PI)
	_refresh_ghost_visual()


func rotate_ghost_deg(delta_deg: float) -> void:
	rotate_ghost(deg_to_rad(delta_deg))


func scale_ghost(delta: Vector3) -> void:
	if not _is_finite_vec3(delta):
		return
	ghost_scale = _clamp_scale(ghost_scale + delta)
	_refresh_ghost_visual()


## Compatibility alias matching task-8-brief.md uniform scale adjustment.
func adjust_scale(delta: float) -> void:
	if is_nan(delta) or is_inf(delta):
		return
	scale_ghost(Vector3(delta, delta, delta))


func set_ghost_scale(scale: Vector3) -> void:
	if not _is_finite_vec3(scale):
		return
	ghost_scale = _clamp_scale(scale)
	_refresh_ghost_visual()


func toggle_grid_snap() -> bool:
	grid_snap_enabled = not grid_snap_enabled
	if grid_snap_enabled:
		ghost_position = _apply_snap(ghost_position)
	_refresh_ghost_visual()
	return grid_snap_enabled


func set_ghost_pose(pos: Vector3, level: String = "") -> void:
	if not _is_finite_vec3(pos):
		return
	if CampusLayoutModel.VALID_LEVELS.has(level):
		ghost_level = level
	else:
		ghost_level = "underground" if pos.y < -3.0 else "surface"
	ghost_position = _apply_snap(pos)
	_has_custom_pose = true
	_refresh_ghost_visual()


func update_ghost_from_camera(max_dist: float = 12.0) -> void:
	if not active or player == null:
		return
	var cam := player.get_camera()
	var p_pos := _get_player_pos()
	var lvl := "underground" if p_pos.y < -3.0 else "surface"
	var floor_y := CampusLayoutModel.UNDERGROUND_FLOOR_Y if lvl == "underground" else CampusLayoutModel.SURFACE_FLOOR_Y
	if cam == null or not cam.is_inside_tree():
		set_ghost_pose(Vector3(p_pos.x, floor_y, p_pos.z - 3.0), lvl)
		return

	var ray_origin := cam.global_position
	var ray_dir := -cam.global_transform.basis.z
	var target_pos := Vector3(p_pos.x, floor_y, p_pos.z) + Vector3(ray_dir.x, 0.0, ray_dir.z).normalized() * 3.5
	if absf(ray_dir.y) > 0.02:
		var t := (floor_y - ray_origin.y) / ray_dir.y
		if t > 0.5 and t <= max_dist:
			target_pos = ray_origin + ray_dir * t
			target_pos.y = floor_y
	set_ghost_pose(target_pos, lvl)


func handle_build_input(event: InputEvent) -> bool:
	if not active or event == null:
		return false
	if player != null and player.is_ui_input_captured():
		return false

	if event is InputEventKey:
		var ke := event as InputEventKey
		if not ke.pressed or ke.echo:
			return false
		match ke.physical_keycode:
			KEY_R:
				rotate_ghost(PI * 0.25)
				return true
			KEY_Q:
				rotate_ghost(-PI * 0.25)
				return true
			KEY_BRACKETLEFT:
				scale_ghost(Vector3(-0.1, -0.1, -0.1))
				return true
			KEY_BRACKETRIGHT:
				scale_ghost(Vector3(0.1, 0.1, 0.1))
				return true
			KEY_G:
				toggle_grid_snap()
				return true
			KEY_ESCAPE:
				set_active(false)
				return true

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			if selected_instance_id.is_empty():
				confirm_place(false)
			else:
				confirm_move_or_resize(selected_instance_id, ghost_position, ghost_rotation_y, ghost_scale, false)
			return true

	return false


func get_preview_info() -> Dictionary:
	var spec: Dictionary = sim.layout.get_buildable_spec(selected_type_id) if sim != null else {}
	var clamped_scale := _clamp_scale(ghost_scale)
	var base_size := _base_size_from_spec(spec)
	var eff_size := Vector3(
		base_size.x * clamped_scale.x,
		base_size.y * clamped_scale.y,
		base_size.z * clamped_scale.z
	)

	var is_reposition := (not selected_instance_id.is_empty()) and (sim != null) and sim.layout.items.has(selected_instance_id)
	var cost_usd := 0.0 if is_reposition else maxf(0.0, float(spec.get("unit_cost_usd", 0.0)))
	var affordable := true
	if not is_reposition and sim != null:
		affordable = (sim.economy.cash_usd + 1e-6 >= cost_usd)

	var allowed_levels: Array = spec.get("allowed_levels", CampusLayoutModel.VALID_LEVELS)
	var level_valid := (not spec.is_empty()) and allowed_levels.has(ghost_level)
	if is_reposition:
		var existing_lvl := str((sim.layout.items[selected_instance_id] as Dictionary).get("level", ghost_level))
		var pose_lvl := "underground" if ghost_position.y < -3.0 else "surface"
		if ghost_level != existing_lvl or pose_lvl != existing_lvl:
			level_valid = false

	var footprint := maxf(0.01, clamped_scale.x * clamped_scale.z)
	var vol := maxf(0.01, clamped_scale.x * clamped_scale.y * clamped_scale.z)
	var wall_area := maxf(0.01, clamped_scale.x * clamped_scale.y)
	var base_power_kw := float(spec.get("power_kw", 0.0))
	var power_kw_delta := base_power_kw * footprint if not is_zero_approx(base_power_kw) else 0.0

	var scaled_effects: Dictionary = {}
	var effect_parts: Array[String] = []
	var raw_effects: Dictionary = spec.get("capacity_effect", {})
	for eff_key in raw_effects.keys():
		var k := str(eff_key)
		var base_val := float(raw_effects[eff_key])
		var mult := 1.0
		if CampusLayoutModel.VOLUME_SCALED_EFFECTS.has(k):
			mult = vol
		elif CampusLayoutModel.FOOTPRINT_SCALED_EFFECTS.has(k):
			mult = footprint
		elif k == "thermal_isolation_bonus":
			mult = wall_area
		var scaled_v := base_val * mult
		if CampusLayoutModel.INT_EFFECT_KEYS.has(k):
			var iv := maxi(1, int(round(scaled_v)))
			scaled_effects[k] = iv
			effect_parts.append("+%d %s" % [iv, k.replace("_", " ")])
		else:
			scaled_effects[k] = scaled_v
			effect_parts.append("+%.2f %s" % [scaled_v, k.replace("_", " ")])

	var candidate := {
		"id": selected_instance_id if is_reposition else "__preview__",
		"type_id": selected_type_id,
		"level": ghost_level,
		"position": ghost_position,
		"rotation_y": ghost_rotation_y,
		"scale": clamped_scale,
		"size_m": eff_size,
	}

	var dirty_chunks: Array[String] = []
	var warnings: Array[String] = []
	var player_nudge := Vector3.ZERO
	if sim != null:
		dirty_chunks = sim.layout.get_dirty_chunks_for_item(candidate)
		if is_reposition:
			var old_chunks := sim.layout.get_dirty_chunks_for_item(sim.layout.items[selected_instance_id])
			dirty_chunks = _merge_string_arrays(dirty_chunks, old_chunks)

		if player != null:
			player_nudge = sim.layout.compute_player_nudge(ghost_position, ghost_rotation_y, eff_size, _get_player_pos())
			if player_nudge.length_squared() > 1e-8:
				warnings.append("player_overlap_nudged")

		if _preview_narrows_or_blocks_corridor(candidate):
			warnings.append("corridor_narrow_or_blocked")

		for other_id in sim.layout.items.keys():
			if is_reposition and str(other_id) == selected_instance_id:
				continue
			if _items_overlap_xz_y(candidate, sim.layout.items[other_id]):
				warnings.append("item_overlap")
				break

	var valid := (not spec.is_empty()) and level_valid and affordable
	var ghost_tint := "red"
	if valid:
		ghost_tint = "amber" if not warnings.is_empty() else "emerald"

	return {
		"type_id": selected_type_id,
		"name": str(spec.get("name", selected_type_id)),
		"instance_id": selected_instance_id,
		"level": ghost_level,
		"position": ghost_position,
		"rotation_y": ghost_rotation_y,
		"scale": clamped_scale,
		"size_m": eff_size,
		"cost_usd": cost_usd,
		"affordable": affordable,
		"level_valid": level_valid,
		"power_kw_delta": power_kw_delta,
		"capacity_effect": scaled_effects,
		"capacity_summary": ", ".join(effect_parts),
		"warnings": warnings,
		"player_nudge": player_nudge,
		"dirty_chunks": dirty_chunks,
		"dirty_chunk_count": dirty_chunks.size(),
		"valid": valid,
		"ghost_tint": ghost_tint,
	}


func confirm_place(sync_nav_for_test: bool = false) -> Dictionary:
	return confirm_placement(null, sync_nav_for_test)


## Compatibility helper supporting both confirm_place(sync_nav_for_test) and
## task-8-brief.md confirm_placement(player_pos).
func confirm_placement(player_pos_override: Variant = null, sync_nav_for_test: bool = false) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_not_bound", "warnings": [], "dirty_chunks": [], "player_nudge": Vector3.ZERO}

	var p_pos := Vector3(0.0, 9999.0, 0.0)
	if player_pos_override is Vector3:
		p_pos = player_pos_override
	elif player != null:
		p_pos = _get_player_pos()

	var res := sim.place_buildable(selected_type_id, ghost_level, ghost_position, ghost_rotation_y, ghost_scale, p_pos)
	if bool(res.get("ok", false)):
		_sync_world_nav_and_nudge(res, sync_nav_for_test)
		_refresh_ghost_visual()
		placement_committed.emit(res)
	return res


func confirm_move_or_resize(
	instance_id: String,
	pos: Vector3,
	rot_y: float,
	scale: Vector3,
	sync_nav_for_test: bool = false
) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_not_bound", "warnings": [], "dirty_chunks": [], "player_nudge": Vector3.ZERO}

	if sim.layout.items.has(instance_id) and _is_finite_vec3(pos):
		var existing: Dictionary = sim.layout.items[instance_id]
		var existing_level := str(existing.get("level", "underground"))
		var target_level := "underground" if pos.y < -3.0 else "surface"
		var spec := sim.layout.get_buildable_spec(str(existing.get("type_id", "")))
		var allowed_levels: Array = spec.get("allowed_levels", CampusLayoutModel.VALID_LEVELS)
		var ghost_mismatch := (selected_instance_id == instance_id and ghost_level != existing_level)
		if target_level != existing_level or ghost_mismatch or not allowed_levels.has(target_level):
			return {
				"ok": false,
				"reason": "level_not_allowed",
				"instance_id": instance_id,
				"warnings": [],
				"dirty_chunks": [],
				"player_nudge": Vector3.ZERO,
			}

	var p_pos := _get_player_pos() if player != null else Vector3(0.0, 9999.0, 0.0)
	var res := sim.move_or_resize_buildable(instance_id, pos, rot_y, scale, p_pos)
	if bool(res.get("ok", false)):
		if selected_instance_id == instance_id:
			ghost_position = pos
			ghost_rotation_y = rot_y
			ghost_scale = _clamp_scale(scale)
		_sync_world_nav_and_nudge(res, sync_nav_for_test)
		_refresh_ghost_visual()
		placement_committed.emit(res)
	return res


func confirm_remove(instance_id: String, sync_nav_for_test: bool = false) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "sim_not_bound", "dirty_chunks": []}

	var res := sim.remove_buildable(instance_id)
	if bool(res.get("ok", false)):
		if selected_instance_id == instance_id:
			selected_instance_id = ""
			selection_changed.emit(selected_type_id, selected_instance_id)
		_sync_world_nav_and_nudge(res, sync_nav_for_test)
		_refresh_ghost_visual()
		placement_committed.emit(res)
	return res


func _sync_world_nav_and_nudge(res: Dictionary, sync_nav_for_test: bool) -> void:
	# 1) Apply player overlap push-out nudge BEFORE spawning/moving the new solid StaticBody3D collider
	#    so PlayerController.move_and_collide() never snags inside newly materialized geometry in live physics!
	var nudge: Vector3 = res.get("player_nudge", Vector3.ZERO)
	if player != null and nudge.length() > 0.001:
		player.apply_nudge(nudge)

	# 2) Update 3D geometry next so new/removed StaticBody3D ("nav_source") nodes are live before Recast rebake!
	if world_builder != null and sim != null:
		world_builder.sync_dynamic_buildables(sim.layout)

	# 3) Mark ONLY intersecting dirty chunks and rebake ONLY those chunks
	var dirty_chunks: Array = res.get("dirty_chunks", [])
	if nav_manager != null and not dirty_chunks.is_empty():
		nav_manager.mark_chunks_dirty(dirty_chunks)
		nav_manager.rebake_dirty_chunks(sync_nav_for_test)
		if sync_nav_for_test and nav_manager.is_inside_tree():
			var sample_reg := nav_manager.get_chunk_region(str(dirty_chunks[0]))
			if sample_reg != null and sample_reg.is_inside_tree():
				var map_rid := sample_reg.get_navigation_map()
				if map_rid.is_valid():
					var prev_async := NavigationServer3D.map_get_use_async_iterations(map_rid)
					NavigationServer3D.map_set_use_async_iterations(map_rid, false)
					NavigationServer3D.map_force_update(map_rid)
					NavigationServer3D.map_set_use_async_iterations(map_rid, prev_async)


func _refresh_ghost_visual() -> void:
	_ensure_ghost()
	if _ghost_root == null:
		return

	var info := get_preview_info()
	var sz: Vector3 = info.get("size_m", Vector3.ONE)
	_ghost_root.visible = active
	if _ghost_root.is_inside_tree():
		_ghost_root.global_position = ghost_position
	else:
		_ghost_root.position = ghost_position
	_ghost_root.rotation = Vector3(0.0, ghost_rotation_y, 0.0)

	if _ghost_mesh != null and _ghost_mesh.mesh is BoxMesh:
		(_ghost_mesh.mesh as BoxMesh).size = sz
		_ghost_mesh.position = Vector3(0.0, sz.y * 0.5, 0.0)
	if _ghost_footprint != null and _ghost_footprint.mesh is BoxMesh:
		(_ghost_footprint.mesh as BoxMesh).size = Vector3(sz.x + 0.06, 0.03, sz.z + 0.06)
		_ghost_footprint.position = Vector3(0.0, 0.015, 0.0)

	var tint_key := str(info.get("ghost_tint", "emerald"))
	var col := GHOST_COLOR_EMERALD
	if tint_key == "red":
		col = GHOST_COLOR_RED
	elif tint_key == "amber":
		col = GHOST_COLOR_AMBER

	if _ghost_material != null:
		_ghost_material.albedo_color = col
	if _footprint_material != null:
		_footprint_material.albedo_color = Color(col.r, col.g, col.b, 0.78)


func _preview_narrows_or_blocks_corridor(candidate: Dictionary) -> bool:
	var sz: Vector3 = candidate["size_m"]
	if sz.y < CampusLayoutModel.OBSTACLE_MIN_HEIGHT_M:
		return false
	var p: Vector3 = candidate["position"]
	var rot_y := float(candidate["rotation_y"])
	var it_level := str(candidate["level"])
	var bb := _obb_aabb_xz(p, rot_y, sz)
	var exclude_id := str(candidate.get("id", ""))

	for dw in CampusLayoutModel.DOORWAYS:
		var dw_level := str(dw.get("level", ""))
		var openings: Array[Dictionary] = []
		if dw_level == "shaft":
			if it_level == "underground":
				openings.append({"pos": dw["position"], "axis": "x"})
				openings.append({"pos": dw["position"], "axis": "z"})
			elif it_level == "surface":
				var sp: Vector3 = dw.get("surface_position", Vector3(0.0, 0.0, 8.0))
				openings.append({"pos": sp, "axis": "x"})
				openings.append({"pos": sp, "axis": "z"})
			else:
				continue
		elif dw_level == it_level:
			openings.append({"pos": dw["position"], "axis": str(dw.get("axis", "x"))})
		else:
			continue

		var width_m := float(dw.get("width_m", 3.0))
		var depth_m := float(dw.get("depth_m", 1.6))
		var half_w := width_m * 0.5
		var half_d := depth_m * 0.5

		for op in openings:
			var center: Vector3 = op["pos"]
			var ax := str(op["axis"])
			if p.y >= center.y + CampusLayoutModel.CORRIDOR_WALK_HEIGHT_M or p.y + sz.y <= center.y:
				continue
			var rx := half_d if ax == "x" else half_w
			var rz := half_w if ax == "x" else half_d
			if float(bb["max_x"]) < center.x - rx or float(bb["min_x"]) > center.x + rx or float(bb["max_z"]) < center.z - rz or float(bb["min_z"]) > center.z + rz:
				continue
			var clear_w := _compute_preview_clear_width_m(center, it_level, ax, width_m, depth_m, candidate, exclude_id)
			if clear_w < CampusLayoutModel.CORRIDOR_WARN_PASSAGE_M:
				return true
	return false


func _compute_preview_clear_width_m(
	center: Vector3,
	level: String,
	axis: String,
	width_m: float,
	depth_m: float,
	candidate: Dictionary,
	exclude_id: String
) -> float:
	var half_w := width_m * 0.5
	var half_d := depth_m * 0.5
	var dw_min_x := center.x - (half_d if axis == "x" else half_w)
	var dw_max_x := center.x + (half_d if axis == "x" else half_w)
	var dw_min_z := center.z - (half_w if axis == "x" else half_d)
	var dw_max_z := center.z + (half_w if axis == "x" else half_d)

	var boxes: Array[Dictionary] = []
	var all_items: Array[Dictionary] = [candidate]
	if sim != null:
		for iid in sim.layout.items.keys():
			if not exclude_id.is_empty() and str(iid) == exclude_id:
				continue
			all_items.append(sim.layout.items[iid])

	for it in all_items:
		if str(it.get("level", "")) != level:
			continue
		var sz: Vector3 = it.get("size_m", Vector3.ONE)
		if sz.y < CampusLayoutModel.OBSTACLE_MIN_HEIGHT_M:
			continue
		var p: Vector3 = it.get("position", Vector3.ZERO)
		if p.y >= center.y + CampusLayoutModel.CORRIDOR_WALK_HEIGHT_M or p.y + sz.y <= center.y:
			continue
		var rot_y := float(it.get("rotation_y", 0.0))
		var bb := _obb_aabb_xz(p, rot_y, sz)
		if float(bb["max_x"]) < dw_min_x or float(bb["min_x"]) > dw_max_x:
			continue
		if float(bb["max_z"]) < dw_min_z or float(bb["min_z"]) > dw_max_z:
			continue
		var axes := _obb_axes_xz(rot_y)
		boxes.append({
			"pos2": Vector2(p.x, p.z),
			"ux": axes[0],
			"uz": axes[1],
			"hx": sz.x * 0.5,
			"hz": sz.z * 0.5,
		})

	if boxes.is_empty():
		return width_m

	var n_slices := maxi(4, int(ceil(width_m / CampusLayoutModel.SLICE_STEP_M)))
	var step := width_m / float(n_slices)
	var best_run := 0
	var cur_run := 0
	for i in range(n_slices):
		var u := -half_w + (float(i) + 0.5) * step
		var p0 := Vector2(center.x - half_d, center.z + u) if axis == "x" else Vector2(center.x + u, center.z - half_d)
		var p1 := Vector2(center.x + half_d, center.z + u) if axis == "x" else Vector2(center.x + u, center.z + half_d)
		var blocked := false
		for b in boxes:
			if _segment_hits_obb_2d(p0, p1, b["pos2"], b["ux"], b["uz"], float(b["hx"]), float(b["hz"])):
				blocked = true
				break
		if blocked:
			cur_run = 0
		else:
			cur_run += 1
			if cur_run > best_run:
				best_run = cur_run
	return float(best_run) * step


func _segment_hits_obb_2d(p0: Vector2, p1: Vector2, obb_pos: Vector2, ux: Vector2, uz: Vector2, hx: float, hz: float) -> bool:
	var d0 := p0 - obb_pos
	var d1 := p1 - obb_pos
	var l0 := Vector2(d0.dot(ux), d0.dot(uz))
	var l1 := Vector2(d1.dot(ux), d1.dot(uz))
	var dir := l1 - l0
	var t_min := 0.0
	var t_max := 1.0
	if absf(dir.x) < 1e-8:
		if l0.x < -hx or l0.x > hx:
			return false
	else:
		var inv_x := 1.0 / dir.x
		var tx1 := (-hx - l0.x) * inv_x
		var tx2 := (hx - l0.x) * inv_x
		t_min = maxf(t_min, minf(tx1, tx2))
		t_max = minf(t_max, maxf(tx1, tx2))
		if t_min > t_max:
			return false
	if absf(dir.y) < 1e-8:
		if l0.y < -hz or l0.y > hz:
			return false
	else:
		var inv_z := 1.0 / dir.y
		var tz1 := (-hz - l0.y) * inv_z
		var tz2 := (hz - l0.y) * inv_z
		t_min = maxf(t_min, minf(tz1, tz2))
		t_max = minf(t_max, maxf(tz1, tz2))
		if t_min > t_max:
			return false
	return t_max >= 0.0 and t_min <= 1.0


func _items_overlap_xz_y(a: Dictionary, b: Dictionary) -> bool:
	if str(a.get("level", "")) != str(b.get("level", "")):
		return false
	var pa: Vector3 = a.get("position", Vector3.ZERO)
	var pb: Vector3 = b.get("position", Vector3.ZERO)
	var sa: Vector3 = a.get("size_m", Vector3.ONE)
	var sb: Vector3 = b.get("size_m", Vector3.ONE)
	if pa.y + sa.y <= pb.y + 1e-4 or pb.y + sb.y <= pa.y + 1e-4:
		return false
	var axes_a := _obb_axes_xz(float(a.get("rotation_y", 0.0)))
	var axes_b := _obb_axes_xz(float(b.get("rotation_y", 0.0)))
	var center_delta := Vector2(pb.x - pa.x, pb.z - pa.z)
	var ha := Vector2(sa.x * 0.5, sa.z * 0.5)
	var hb := Vector2(sb.x * 0.5, sb.z * 0.5)
	for ax in [axes_a[0], axes_a[1], axes_b[0], axes_b[1]]:
		var proj_a := absf(axes_a[0].dot(ax)) * ha.x + absf(axes_a[1].dot(ax)) * ha.y
		var proj_b := absf(axes_b[0].dot(ax)) * hb.x + absf(axes_b[1].dot(ax)) * hb.y
		if absf(center_delta.dot(ax)) >= proj_a + proj_b - 1e-4:
			return false
	return true


func _obb_axes_xz(rot_y: float) -> Array[Vector2]:
	var c := cos(rot_y)
	var s := sin(rot_y)
	return [Vector2(c, -s), Vector2(s, c)]


func _obb_aabb_xz(pos: Vector3, rot_y: float, size_m: Vector3) -> Dictionary:
	var axes := _obb_axes_xz(rot_y)
	var hx := size_m.x * 0.5
	var hz := size_m.z * 0.5
	var aabb_hx := absf(axes[0].x) * hx + absf(axes[1].x) * hz
	var aabb_hz := absf(axes[0].y) * hx + absf(axes[1].y) * hz
	return {
		"min_x": pos.x - aabb_hx,
		"max_x": pos.x + aabb_hx,
		"min_z": pos.z - aabb_hz,
		"max_z": pos.z + aabb_hz,
	}


func _apply_snap(pos: Vector3) -> Vector3:
	if not grid_snap_enabled or grid_step_m <= 1e-4:
		return pos
	return Vector3(
		round(pos.x / grid_step_m) * grid_step_m,
		pos.y,
		round(pos.z / grid_step_m) * grid_step_m
	)


func _base_size_from_spec(spec: Dictionary) -> Vector3:
	var arr: Array = spec.get("size_m", [1.0, 1.0, 1.0])
	if arr.size() == 3:
		return Vector3(maxf(0.05, float(arr[0])), maxf(0.05, float(arr[1])), maxf(0.05, float(arr[2])))
	return Vector3.ONE


func _clamp_scale(scale: Vector3) -> Vector3:
	return Vector3(
		clampf(scale.x, CampusLayoutModel.SCALE_MIN, CampusLayoutModel.SCALE_MAX),
		clampf(scale.y, CampusLayoutModel.SCALE_MIN, CampusLayoutModel.SCALE_MAX),
		clampf(scale.z, CampusLayoutModel.SCALE_MIN, CampusLayoutModel.SCALE_MAX)
	)


func _merge_string_arrays(a: Array[String], b: Array[String]) -> Array[String]:
	var seen: Dictionary = {}
	for k in a:
		seen[k] = true
	for k in b:
		seen[k] = true
	var out: Array[String] = []
	for k in seen.keys():
		out.append(str(k))
	out.sort()
	return out


func _get_player_pos() -> Vector3:
	if player == null:
		return Vector3(0.0, 9999.0, 0.0)
	if player.is_inside_tree():
		return player.global_position
	return player.position


func _is_finite_vec3(v: Vector3) -> bool:
	return not (is_nan(v.x) or is_nan(v.y) or is_nan(v.z) or is_inf(v.x) or is_inf(v.y) or is_inf(v.z))
