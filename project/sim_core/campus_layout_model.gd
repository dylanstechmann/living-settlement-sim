class_name CampusLayoutModel
extends RefCounted

signal layout_changed(dirty_chunks: Array)

const CATALOG_PATH := "res://data/catalog.json"
const CHUNK_SIZE_M := 16.0
const UNDERGROUND_FLOOR_Y := -8.0
const SURFACE_FLOOR_Y := 0.0

const PLAYER_CAPSULE_RADIUS_M := 0.45
const PLAYER_CAPSULE_HEIGHT_M := 1.8
const PLAYER_NUDGE_MARGIN_M := 0.15

const OBSTACLE_MIN_HEIGHT_M := 0.25
const CORRIDOR_MIN_PASSAGE_M := 0.90
const CORRIDOR_WARN_PASSAGE_M := 1.35
const CORRIDOR_WALK_HEIGHT_M := 2.0
const SLICE_STEP_M := 0.10

const SCALE_MIN := 0.25
const SCALE_MAX := 4.0

const VALID_LEVELS: Array[String] = ["underground", "surface"]

## Authoritative room doorway / corridor graph matching RobotFleetSim.ZONE_WAYPOINTS
## and project/data/assets-manifest.json room shells.
## Exposed for Task 7 WorldBuilder so visual doorways and sim corridor checks share one source of truth.
const DOORWAYS: Array[Dictionary] = [
	{
		"id": "atrium_grow_room",
		"a": "central_atrium",
		"b": "grow_room",
		"level": "underground",
		"position": Vector3(-9.0, -8.0, 0.0),
		"axis": "x",
		"width_m": 3.2,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "atrium_robot_workshop",
		"a": "central_atrium",
		"b": "robot_workshop",
		"level": "underground",
		"position": Vector3(9.0, -8.0, 0.0),
		"axis": "x",
		"width_m": 3.2,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "workshop_drone_lab",
		"a": "robot_workshop",
		"b": "drone_lab",
		"level": "underground",
		"position": Vector3(16.0, -8.0, -6.5),
		"axis": "z",
		"width_m": 3.0,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "atrium_bio_wing",
		"a": "central_atrium",
		"b": "bio_wing",
		"level": "underground",
		"position": Vector3(0.0, -8.0, -8.5),
		"axis": "z",
		"width_m": 3.2,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "bio_bioprinting",
		"a": "bio_wing",
		"b": "bioprinting_lab",
		"level": "underground",
		"position": Vector3(-2.0, -8.0, -15.0),
		"axis": "x",
		"width_m": 3.6,
		"depth_m": 1.4,
		"height_m": 3.2,
	},
	{
		"id": "bio_regen",
		"a": "bio_wing",
		"b": "regen_lab",
		"level": "underground",
		"position": Vector3(2.0, -8.0, -15.0),
		"axis": "x",
		"width_m": 3.6,
		"depth_m": 1.4,
		"height_m": 3.2,
	},
	{
		"id": "atrium_kitchen",
		"a": "central_atrium",
		"b": "kitchen",
		"level": "underground",
		"position": Vector3(-9.0, -8.0, 9.5),
		"axis": "x",
		"width_m": 3.0,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "atrium_satellite_desk",
		"a": "central_atrium",
		"b": "satellite_desk",
		"level": "underground",
		"position": Vector3(0.0, -8.0, 9.5),
		"axis": "z",
		"width_m": 3.0,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "atrium_utility_core",
		"a": "central_atrium",
		"b": "utility_core",
		"level": "underground",
		"position": Vector3(9.0, -8.0, 9.5),
		"axis": "x",
		"width_m": 3.0,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "atrium_surface_shaft",
		"a": "central_atrium",
		"b": "surface_shaft",
		"level": "underground",
		"position": Vector3(0.0, -8.0, 7.0),
		"axis": "z",
		"width_m": 2.4,
		"depth_m": 1.4,
		"height_m": 3.2,
	},
	{
		"id": "shaft_surface_hatch",
		"a": "surface_shaft",
		"b": "surface_yard",
		"level": "shaft",
		"position": Vector3(0.0, -8.0, 8.0),
		"surface_position": Vector3(0.0, 0.0, 8.0),
		"axis": "vertical",
		"width_m": 2.4,
		"depth_m": 2.4,
		"height_m": 3.2,
	},
	{
		"id": "surface_animal_pen",
		"a": "surface_yard",
		"b": "animal_pen",
		"level": "surface",
		"position": Vector3(-14.0, 0.0, -6.0),
		"axis": "x",
		"width_m": 3.2,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "surface_sports_court",
		"a": "surface_yard",
		"b": "sports_court",
		"level": "surface",
		"position": Vector3(14.0, 0.0, -8.0),
		"axis": "x",
		"width_m": 3.2,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "surface_gym_rack",
		"a": "surface_yard",
		"b": "gym_rack",
		"level": "surface",
		"position": Vector3(10.0, 0.0, 9.0),
		"axis": "x",
		"width_m": 3.2,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "surface_drone_pad",
		"a": "surface_yard",
		"b": "drone_pad",
		"level": "surface",
		"position": Vector3(-10.0, 0.0, 10.5),
		"axis": "x",
		"width_m": 3.2,
		"depth_m": 1.6,
		"height_m": 3.2,
	},
	{
		"id": "surface_gig_gate",
		"a": "surface_yard",
		"b": "gig_gate",
		"level": "surface",
		"position": Vector3(0.0, 0.0, 28.0),
		"axis": "z",
		"width_m": 3.6,
		"depth_m": 1.8,
		"height_m": 3.2,
	},
]

const VOLUME_SCALED_EFFECTS: Array[String] = [
	"extra_battery_kwh",
	"extra_cistern_l",
	"hvac_cooling_kw",
	"dehumidify_bonus",
	"storage_slots",
	"grow_rack_count",
]

const FOOTPRINT_SCALED_EFFECTS: Array[String] = [
	"extra_solar_kw",
	"surface_shelter_m2",
	"research_rate_bonus",
	"ppfd_efficiency_bonus",
	"printer_count",
	"charger_bay_count",
]

const INT_EFFECT_KEYS: Array[String] = [
	"grow_rack_count",
	"printer_count",
	"storage_slots",
	"charger_bay_count",
]

## Buildables whose primary power_kw is already modeled by a dedicated subsystem
## (HydroponicCropSim, DroneFabSim, PowerWaterThermalSim solar, RobotFleetSim chargers).
const SUBSYSTEM_BILLED_POWER_TYPES: Array[String] = [
	"hydro_rack_4tier",
	"drone_printer_r2",
	"solar_panel_row_5kw",
	"robot_charger_pad",
]

var items: Dictionary = {}
var _buildables_catalog: Dictionary = {}
var _next_instance_num: int = 1
var _zone_graph: Dictionary = {}


func _init() -> void:
	_load_buildables_catalog()
	_build_zone_graph()


func _load_buildables_catalog() -> void:
	_buildables_catalog.clear()
	if not FileAccess.file_exists(CATALOG_PATH):
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var cat: Dictionary = parsed
	for entry in cat.get("buildables", []):
		if entry is Dictionary:
			var bid := str(entry.get("id", ""))
			if not bid.is_empty():
				_buildables_catalog[bid] = entry.duplicate(true)


func _build_zone_graph() -> void:
	_zone_graph.clear()
	for i in range(DOORWAYS.size()):
		var dw: Dictionary = DOORWAYS[i]
		var za := str(dw["a"])
		var zb := str(dw["b"])
		if not _zone_graph.has(za):
			_zone_graph[za] = []
		if not _zone_graph.has(zb):
			_zone_graph[zb] = []
		(_zone_graph[za] as Array).append({"to": zb, "doorway_idx": i})
		(_zone_graph[zb] as Array).append({"to": za, "doorway_idx": i})


func get_buildables_catalog() -> Dictionary:
	return _buildables_catalog.duplicate(true)


func get_buildable_spec(type_id: String) -> Dictionary:
	if not _buildables_catalog.has(type_id):
		return {}
	return (_buildables_catalog[type_id] as Dictionary).duplicate(true)


func get_doorways() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for dw in DOORWAYS:
		out.append(dw.duplicate(true))
	return out


func get_doorway(doorway_id: String) -> Dictionary:
	for dw in DOORWAYS:
		if str(dw.get("id", "")) == doorway_id:
			return dw.duplicate(true)
	return {}


func resolve_zone(zone_name: String) -> String:
	var clean := zone_name.strip_edges().to_lower().replace(" ", "_").replace("-", "_")
	if RobotFleetSim.ZONE_WAYPOINTS.has(clean):
		return clean
	if RobotFleetSim.ZONE_ALIASES.has(clean):
		return str(RobotFleetSim.ZONE_ALIASES[clean])
	return ""


static func chunk_coords_to_key(cx: int, cz: int) -> String:
	return "%d_%d" % [cx, cz]


static func get_chunk_key_for_pos(pos: Vector3) -> String:
	return chunk_coords_to_key(int(floor(pos.x / CHUNK_SIZE_M)), int(floor(pos.z / CHUNK_SIZE_M)))


func _is_finite_vec3(v: Vector3) -> bool:
	return not (is_nan(v.x) or is_nan(v.y) or is_nan(v.z) or is_inf(v.x) or is_inf(v.y) or is_inf(v.z))


func _is_finite_float(f: float) -> bool:
	return not is_nan(f) and not is_inf(f)


func _base_size_for_type(type_id: String) -> Vector3:
	var spec: Dictionary = _buildables_catalog.get(type_id, {})
	var arr: Array = spec.get("size_m", [1.0, 1.0, 1.0])
	if arr.size() == 3:
		return Vector3(maxf(0.05, float(arr[0])), maxf(0.05, float(arr[1])), maxf(0.05, float(arr[2])))
	return Vector3.ONE


func _clamp_scale(scale: Vector3) -> Vector3:
	return Vector3(
		clampf(scale.x, SCALE_MIN, SCALE_MAX),
		clampf(scale.y, SCALE_MIN, SCALE_MAX),
		clampf(scale.z, SCALE_MIN, SCALE_MAX)
	)


func _obb_axes_xz(rot_y: float) -> Array[Vector2]:
	var c := cos(rot_y)
	var s := sin(rot_y)
	# Godot Y-up Basis(Vector3.UP, rot_y): +X -> (cos, 0, -sin), +Z -> (sin, 0, cos)
	return [Vector2(c, -s), Vector2(s, c)]


func _compute_aabb_xz(pos: Vector3, rot_y: float, size_m: Vector3) -> Dictionary:
	var axes := _obb_axes_xz(rot_y)
	var ux: Vector2 = axes[0]
	var uz: Vector2 = axes[1]
	var hx := size_m.x * 0.5
	var hz := size_m.z * 0.5
	var aabb_hx := absf(ux.x) * hx + absf(uz.x) * hz
	var aabb_hz := absf(ux.y) * hx + absf(uz.y) * hz
	return {
		"min_x": pos.x - aabb_hx,
		"max_x": pos.x + aabb_hx,
		"min_z": pos.z - aabb_hz,
		"max_z": pos.z + aabb_hz,
	}


func get_dirty_chunks_for_item(item: Dictionary) -> Array[String]:
	var pos: Vector3 = item.get("position", Vector3.ZERO)
	var rot_y := float(item.get("rotation_y", 0.0))
	var size_m: Vector3 = item.get("size_m", Vector3.ONE)
	var bounds := _compute_aabb_xz(pos, rot_y, size_m)
	return _chunks_for_xz_bounds(
		float(bounds["min_x"]),
		float(bounds["max_x"]),
		float(bounds["min_z"]),
		float(bounds["max_z"])
	)


func _chunks_for_xz_bounds(min_x: float, max_x: float, min_z: float, max_z: float) -> Array[String]:
	var cx_min := int(floor(min_x / CHUNK_SIZE_M))
	var cx_max := int(floor(maxf(min_x, max_x - 1e-6) / CHUNK_SIZE_M))
	var cz_min := int(floor(min_z / CHUNK_SIZE_M))
	var cz_max := int(floor(maxf(min_z, max_z - 1e-6) / CHUNK_SIZE_M))
	var chunks: Array[String] = []
	for cx in range(cx_min, cx_max + 1):
		for cz in range(cz_min, cz_max + 1):
			chunks.append(chunk_coords_to_key(cx, cz))
	chunks.sort()
	return chunks


func _merge_chunk_lists(a: Array[String], b: Array[String]) -> Array[String]:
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


## Computes a horizontal push-out vector if an item's 3D OBB overlaps the player's capsule.
func compute_player_nudge(pos: Vector3, rot_y: float, size_m: Vector3, player_pos: Vector3) -> Vector3:
	if not _is_finite_vec3(player_pos):
		return Vector3.ZERO
	if size_m.y < OBSTACLE_MIN_HEIGHT_M:
		return Vector3.ZERO

	# Vertical interval overlap test: item [pos.y, pos.y + size_m.y] vs player [player_pos.y, player_pos.y + 1.8]
	var item_y_min := pos.y
	var item_y_max := pos.y + size_m.y
	var player_y_min := player_pos.y
	var player_y_max := player_pos.y + PLAYER_CAPSULE_HEIGHT_M
	if item_y_max <= player_y_min or item_y_min >= player_y_max:
		return Vector3.ZERO

	var axes := _obb_axes_xz(rot_y)
	var ux: Vector2 = axes[0]
	var uz: Vector2 = axes[1]
	var hx := size_m.x * 0.5
	var hz := size_m.z * 0.5

	var delta := Vector2(player_pos.x - pos.x, player_pos.z - pos.z)
	var lx := delta.dot(ux)
	var lz := delta.dot(uz)

	var clamped_x := clampf(lx, -hx, hx)
	var clamped_z := clampf(lz, -hz, hz)
	var dx := lx - clamped_x
	var dz := lz - clamped_z
	var dist_sq := dx * dx + dz * dz

	var nudge_2d := Vector2.ZERO
	if dist_sq > 1e-10:
		if dist_sq >= PLAYER_CAPSULE_RADIUS_M * PLAYER_CAPSULE_RADIUS_M:
			return Vector3.ZERO
		var dist := sqrt(dist_sq)
		var push_dist := (PLAYER_CAPSULE_RADIUS_M - dist) + PLAYER_NUDGE_MARGIN_M
		var dir_local := Vector2(dx / dist, dz / dist)
		nudge_2d = (ux * dir_local.x + uz * dir_local.y) * push_dist
	else:
		# Player center is inside the OBB footprint; push out through nearest face
		var pen_x := (hx - absf(lx)) + PLAYER_CAPSULE_RADIUS_M + PLAYER_NUDGE_MARGIN_M
		var pen_z := (hz - absf(lz)) + PLAYER_CAPSULE_RADIUS_M + PLAYER_NUDGE_MARGIN_M
		if pen_x <= pen_z:
			var sign_x := 1.0 if lx >= 0.0 else -1.0
			nudge_2d = ux * (sign_x * pen_x)
		else:
			var sign_z := 1.0 if lz >= 0.0 else -1.0
			nudge_2d = uz * (sign_z * pen_z)

	return Vector3(nudge_2d.x, 0.0, nudge_2d.y)


func _segment_intersects_obb_2d(
	p0: Vector2,
	p1: Vector2,
	obb_pos: Vector2,
	ux: Vector2,
	uz: Vector2,
	hx: float,
	hz: float
) -> bool:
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


func _compute_opening_clear_width_m(
	center: Vector3,
	level: String,
	axis: String,
	width_m: float,
	depth_m: float
) -> float:
	var half_w := width_m * 0.5
	var half_d := depth_m * 0.5
	var dw_min_x := center.x - (half_d if axis == "x" else half_w)
	var dw_max_x := center.x + (half_d if axis == "x" else half_w)
	var dw_min_z := center.z - (half_w if axis == "x" else half_d)
	var dw_max_z := center.z + (half_w if axis == "x" else half_d)

	# Collect solid candidate items overlapping doorway AABB and walking height
	var candidates: Array[Dictionary] = []
	for item_id in items.keys():
		var it: Dictionary = items[item_id]
		if str(it.get("level", "")) != level:
			continue
		var sz: Vector3 = it.get("size_m", Vector3.ONE)
		if sz.y < OBSTACLE_MIN_HEIGHT_M:
			continue
		var p: Vector3 = it.get("position", Vector3.ZERO)
		if p.y >= center.y + CORRIDOR_WALK_HEIGHT_M or p.y + sz.y <= center.y:
			continue
		var rot_y := float(it.get("rotation_y", 0.0))
		var bb := _compute_aabb_xz(p, rot_y, sz)
		if float(bb["max_x"]) < dw_min_x or float(bb["min_x"]) > dw_max_x:
			continue
		if float(bb["max_z"]) < dw_min_z or float(bb["min_z"]) > dw_max_z:
			continue
		var axes := _obb_axes_xz(rot_y)
		candidates.append({
			"pos2": Vector2(p.x, p.z),
			"ux": axes[0],
			"uz": axes[1],
			"hx": sz.x * 0.5,
			"hz": sz.z * 0.5,
		})

	if candidates.is_empty():
		return width_m

	var n_slices := maxi(4, int(ceil(width_m / SLICE_STEP_M)))
	var step := width_m / float(n_slices)
	var best_run := 0
	var cur_run := 0

	for i in range(n_slices):
		var u := -half_w + (float(i) + 0.5) * step
		var p0: Vector2
		var p1: Vector2
		if axis == "x":
			p0 = Vector2(center.x - half_d, center.z + u)
			p1 = Vector2(center.x + half_d, center.z + u)
		else:
			p0 = Vector2(center.x + u, center.z - half_d)
			p1 = Vector2(center.x + u, center.z + half_d)

		var slice_blocked := false
		for c in candidates:
			if _segment_intersects_obb_2d(
				p0,
				p1,
				c["pos2"],
				c["ux"],
				c["uz"],
				float(c["hx"]),
				float(c["hz"])
			):
				slice_blocked = true
				break

		if slice_blocked:
			cur_run = 0
		else:
			cur_run += 1
			if cur_run > best_run:
				best_run = cur_run

	return float(best_run) * step


func get_doorway_clear_width_m(dw: Dictionary) -> float:
	var axis := str(dw.get("axis", "x"))
	var width_m := float(dw.get("width_m", 3.0))
	var depth_m := float(dw.get("depth_m", 1.6))
	if axis == "vertical":
		var base_pos: Vector3 = dw["position"]
		var surf_pos: Vector3 = dw.get("surface_position", Vector3(base_pos.x, SURFACE_FLOOR_Y, base_pos.z))
		var ug_clear := minf(
			_compute_opening_clear_width_m(base_pos, "underground", "x", width_m, depth_m),
			_compute_opening_clear_width_m(base_pos, "underground", "z", width_m, depth_m)
		)
		var sf_clear := minf(
			_compute_opening_clear_width_m(surf_pos, "surface", "x", width_m, depth_m),
			_compute_opening_clear_width_m(surf_pos, "surface", "z", width_m, depth_m)
		)
		return minf(ug_clear, sf_clear)
	return _compute_opening_clear_width_m(
		dw["position"],
		str(dw.get("level", "underground")),
		axis,
		width_m,
		depth_m
	)


func _is_doorway_blocked(dw: Dictionary) -> bool:
	return get_doorway_clear_width_m(dw) < CORRIDOR_MIN_PASSAGE_M


func _item_touches_doorway(item: Dictionary, dw: Dictionary) -> bool:
	var it_level := str(item.get("level", ""))
	var dw_level := str(dw.get("level", ""))
	var sz: Vector3 = item.get("size_m", Vector3.ONE)
	if sz.y < OBSTACLE_MIN_HEIGHT_M:
		return false
	var p: Vector3 = item.get("position", Vector3.ZERO)
	var bb := _compute_aabb_xz(p, float(item.get("rotation_y", 0.0)), sz)

	var openings: Array[Dictionary] = []
	if dw_level == "shaft":
		if it_level == "underground":
			openings.append({"pos": dw["position"], "axis": "x"})
		elif it_level == "surface":
			openings.append({"pos": dw.get("surface_position", Vector3(0.0, SURFACE_FLOOR_Y, 8.0)), "axis": "x"})
	elif dw_level == it_level:
		openings.append({"pos": dw["position"], "axis": str(dw.get("axis", "x"))})

	var half_w := float(dw.get("width_m", 3.0)) * 0.5
	var half_d := float(dw.get("depth_m", 1.6)) * 0.5

	for op in openings:
		var c: Vector3 = op["pos"]
		if p.y >= c.y + CORRIDOR_WALK_HEIGHT_M or p.y + sz.y <= c.y:
			continue
		var ax := str(op["axis"])
		var rx := half_d if ax == "x" else half_w
		var rz := half_w if ax == "x" else half_d
		if float(bb["max_x"]) >= c.x - rx and float(bb["min_x"]) <= c.x + rx and float(bb["max_z"]) >= c.z - rz and float(bb["min_z"]) <= c.z + rz:
			return true
	return false


func _items_overlap_3d(a: Dictionary, b: Dictionary) -> bool:
	if str(a.get("level", "")) != str(b.get("level", "")):
		return false
	var pa: Vector3 = a.get("position", Vector3.ZERO)
	var pb: Vector3 = b.get("position", Vector3.ZERO)
	var sa: Vector3 = a.get("size_m", Vector3.ONE)
	var sb: Vector3 = b.get("size_m", Vector3.ONE)
	if pa.y + sa.y <= pb.y + 1e-4 or pb.y + sb.y <= pa.y + 1e-4:
		return false
	# 2D SAT test on XZ OBBs
	var axes_a := _obb_axes_xz(float(a.get("rotation_y", 0.0)))
	var axes_b := _obb_axes_xz(float(b.get("rotation_y", 0.0)))
	var center_delta := Vector2(pb.x - pa.x, pb.z - pa.z)
	var ha := Vector2(sa.x * 0.5, sa.z * 0.5)
	var hb := Vector2(sb.x * 0.5, sb.z * 0.5)
	var test_axes: Array[Vector2] = [axes_a[0], axes_a[1], axes_b[0], axes_b[1]]
	for ax in test_axes:
		var proj_a := absf(axes_a[0].dot(ax)) * ha.x + absf(axes_a[1].dot(ax)) * ha.y
		var proj_b := absf(axes_b[0].dot(ax)) * hb.x + absf(axes_b[1].dot(ax)) * hb.y
		var dist := absf(center_delta.dot(ax))
		if dist >= proj_a + proj_b - 1e-4:
			return false
	return true


func _collect_placement_warnings(item_id: String, item: Dictionary, player_nudge: Vector3) -> Array[String]:
	var warnings: Array[String] = []
	if player_nudge.length_squared() > 1e-8:
		warnings.append("player_overlap_nudged")

	for dw in DOORWAYS:
		if _item_touches_doorway(item, dw):
			if get_doorway_clear_width_m(dw) < CORRIDOR_WARN_PASSAGE_M:
				if not warnings.has("corridor_narrow_or_blocked"):
					warnings.append("corridor_narrow_or_blocked")
				break

	for other_id in items.keys():
		if str(other_id) == item_id:
			continue
		if _items_overlap_3d(item, items[other_id]):
			if not warnings.has("item_overlap"):
				warnings.append("item_overlap")
			break

	return warnings


func place_item(
	type_id: String,
	level: String,
	pos: Vector3,
	rot_y: float,
	scale: Vector3,
	econ: ResearchEconomySim = null,
	player_pos: Vector3 = Vector3(0.0, 9999.0, 0.0)
) -> Dictionary:
	if not _buildables_catalog.has(type_id):
		return {
			"ok": false,
			"reason": "unknown_buildable",
			"instance_id": "",
			"cost_usd": 0.0,
			"warnings": [],
			"dirty_chunks": [],
			"player_nudge": Vector3.ZERO,
		}
	if not VALID_LEVELS.has(level):
		return {
			"ok": false,
			"reason": "invalid_level",
			"instance_id": "",
			"cost_usd": 0.0,
			"warnings": [],
			"dirty_chunks": [],
			"player_nudge": Vector3.ZERO,
		}
	if not _is_finite_vec3(pos) or not _is_finite_float(rot_y) or not _is_finite_vec3(scale):
		return {
			"ok": false,
			"reason": "invalid_transform",
			"instance_id": "",
			"cost_usd": 0.0,
			"warnings": [],
			"dirty_chunks": [],
			"player_nudge": Vector3.ZERO,
		}
	if scale.x <= 0.0 or scale.y <= 0.0 or scale.z <= 0.0:
		return {
			"ok": false,
			"reason": "invalid_scale",
			"instance_id": "",
			"cost_usd": 0.0,
			"warnings": [],
			"dirty_chunks": [],
			"player_nudge": Vector3.ZERO,
		}

	var spec: Dictionary = _buildables_catalog[type_id]
	var allowed_levels: Array = spec.get("allowed_levels", VALID_LEVELS)
	if not allowed_levels.has(level):
		return {
			"ok": false,
			"reason": "level_not_allowed",
			"instance_id": "",
			"cost_usd": 0.0,
			"warnings": [],
			"dirty_chunks": [],
			"player_nudge": Vector3.ZERO,
		}

	var unit_cost := maxf(0.0, float(spec.get("unit_cost_usd", 0.0)))
	var charged_usd := 0.0
	if econ != null and unit_cost > 0.0:
		var debit := econ.spend_cash(unit_cost, true)
		if not bool(debit.get("ok", false)):
			return {
				"ok": false,
				"reason": str(debit.get("reason", "insufficient_cash")),
				"instance_id": "",
				"cost_usd": unit_cost,
				"warnings": [],
				"dirty_chunks": [],
				"player_nudge": Vector3.ZERO,
			}
		charged_usd = unit_cost

	var clamped_scale := _clamp_scale(scale)
	var base_size := _base_size_for_type(type_id)
	var eff_size := Vector3(
		base_size.x * clamped_scale.x,
		base_size.y * clamped_scale.y,
		base_size.z * clamped_scale.z
	)

	var instance_id := "%s_%03d" % [type_id, _next_instance_num]
	while items.has(instance_id):
		_next_instance_num += 1
		instance_id = "%s_%03d" % [type_id, _next_instance_num]
	_next_instance_num += 1

	var item := {
		"id": instance_id,
		"type_id": type_id,
		"level": level,
		"position": pos,
		"rotation_y": rot_y,
		"scale": clamped_scale,
		"size_m": eff_size,
	}
	items[instance_id] = item

	var dirty_chunks := get_dirty_chunks_for_item(item)
	var player_nudge := compute_player_nudge(pos, rot_y, eff_size, player_pos)
	var warnings := _collect_placement_warnings(instance_id, item, player_nudge)

	layout_changed.emit(dirty_chunks)

	return {
		"ok": true,
		"reason": "",
		"instance_id": instance_id,
		"cost_usd": charged_usd,
		"warnings": warnings,
		"dirty_chunks": dirty_chunks,
		"player_nudge": player_nudge,
		"item": item.duplicate(true),
	}


func move_or_resize_item(
	instance_id: String,
	pos: Vector3,
	rot_y: float,
	scale: Vector3,
	player_pos: Vector3 = Vector3(0.0, 9999.0, 0.0)
) -> Dictionary:
	if not items.has(instance_id):
		return {
			"ok": false,
			"reason": "unknown_instance",
			"instance_id": instance_id,
			"warnings": [],
			"dirty_chunks": [],
			"player_nudge": Vector3.ZERO,
		}
	if not _is_finite_vec3(pos) or not _is_finite_float(rot_y) or not _is_finite_vec3(scale):
		return {
			"ok": false,
			"reason": "invalid_transform",
			"instance_id": instance_id,
			"warnings": [],
			"dirty_chunks": [],
			"player_nudge": Vector3.ZERO,
		}
	if scale.x <= 0.0 or scale.y <= 0.0 or scale.z <= 0.0:
		return {
			"ok": false,
			"reason": "invalid_scale",
			"instance_id": instance_id,
			"warnings": [],
			"dirty_chunks": [],
			"player_nudge": Vector3.ZERO,
		}

	var item: Dictionary = items[instance_id]
	var old_chunks := get_dirty_chunks_for_item(item)

	var clamped_scale := _clamp_scale(scale)
	var base_size := _base_size_for_type(str(item["type_id"]))
	var eff_size := Vector3(
		base_size.x * clamped_scale.x,
		base_size.y * clamped_scale.y,
		base_size.z * clamped_scale.z
	)

	item["position"] = pos
	item["rotation_y"] = rot_y
	item["scale"] = clamped_scale
	item["size_m"] = eff_size

	var new_chunks := get_dirty_chunks_for_item(item)
	var dirty_chunks := _merge_chunk_lists(old_chunks, new_chunks)
	var player_nudge := compute_player_nudge(pos, rot_y, eff_size, player_pos)
	var warnings := _collect_placement_warnings(instance_id, item, player_nudge)

	layout_changed.emit(dirty_chunks)

	return {
		"ok": true,
		"reason": "",
		"instance_id": instance_id,
		"warnings": warnings,
		"dirty_chunks": dirty_chunks,
		"player_nudge": player_nudge,
		"item": item.duplicate(true),
	}


func remove_item(instance_id: String) -> Dictionary:
	if not items.has(instance_id):
		return {
			"ok": false,
			"reason": "unknown_instance",
			"instance_id": instance_id,
			"dirty_chunks": [],
		}
	var removed: Dictionary = (items[instance_id] as Dictionary).duplicate(true)
	var dirty_chunks := get_dirty_chunks_for_item(removed)
	items.erase(instance_id)

	layout_changed.emit(dirty_chunks)

	return {
		"ok": true,
		"reason": "",
		"instance_id": instance_id,
		"dirty_chunks": dirty_chunks,
		"removed_item": removed,
	}


func check_corridor_blocked(from_zone: String, to_zone: String) -> bool:
	var src := resolve_zone(from_zone)
	var dst := resolve_zone(to_zone)
	if src.is_empty() or dst.is_empty() or src == dst:
		return false
	if not _zone_graph.has(src) or not _zone_graph.has(dst):
		return false

	# BFS across unblocked doorways
	var visited: Dictionary = {src: true}
	var queue: Array[String] = [src]
	var head := 0
	while head < queue.size():
		var cur := queue[head]
		head += 1
		var edges: Array = _zone_graph.get(cur, [])
		for edge in edges:
			var nxt := str(edge["to"])
			if visited.has(nxt):
				continue
			var dw: Dictionary = DOORWAYS[int(edge["doorway_idx"])]
			if _is_doorway_blocked(dw):
				continue
			if nxt == dst:
				return false
			visited[nxt] = true
			queue.append(nxt)
	return true


func get_blocking_reason(from_zone: String, to_zone: String) -> String:
	var src := resolve_zone(from_zone)
	var dst := resolve_zone(to_zone)
	if src.is_empty() or dst.is_empty() or src == dst:
		return ""
	if not _zone_graph.has(src) or not _zone_graph.has(dst):
		return ""
	if not check_corridor_blocked(src, dst):
		return ""

	# Find nominal shortest path in unblocked graph and list blocked doorways along it
	var prev: Dictionary = {src: ""}
	var prev_dw: Dictionary = {}
	var queue: Array[String] = [src]
	var head := 0
	while head < queue.size():
		var cur := queue[head]
		head += 1
		if cur == dst:
			break
		for edge in _zone_graph.get(cur, []):
			var nxt := str(edge["to"])
			if not prev.has(nxt):
				prev[nxt] = cur
				prev_dw[nxt] = int(edge["doorway_idx"])
				queue.append(nxt)

	var blocked_ids: Array[String] = []
	if prev.has(dst):
		var node := dst
		while node != src:
			var dw: Dictionary = DOORWAYS[int(prev_dw[node])]
			if _is_doorway_blocked(dw):
				blocked_ids.append(str(dw["id"]))
			node = str(prev[node])
	blocked_ids.reverse()
	if blocked_ids.is_empty():
		return "corridor blocked between %s and %s" % [src, dst]
	return "corridor blocked between %s and %s (%s)" % [src, dst, ", ".join(blocked_ids)]


func compute_capacity_bonuses() -> Dictionary:
	var bonuses := {
		"extra_solar_kw": 0.0,
		"extra_battery_kwh": 0.0,
		"grow_rack_count": 0,
		"extra_cistern_l": 0.0,
		"printer_count": 0,
		"research_rate_bonus": 0.0,
		"thermal_isolation_bonus": 0.0,
		"storage_slots": 0,
		"charger_bay_count": 0,
		"hvac_cooling_kw": 0.0,
		"dehumidify_bonus": 0.0,
		"ppfd_efficiency_bonus": 0.0,
		"surface_shelter_m2": 0.0,
		"aux_power_kw": 0.0,
	}

	for item_id in items.keys():
		var it: Dictionary = items[item_id]
		var type_id := str(it.get("type_id", ""))
		if not _buildables_catalog.has(type_id):
			continue
		var spec: Dictionary = _buildables_catalog[type_id]
		var sc: Vector3 = it.get("scale", Vector3.ONE)
		var vol := maxf(0.01, sc.x * sc.y * sc.z)
		var footprint := maxf(0.01, sc.x * sc.z)
		var wall_area := maxf(0.01, sc.x * sc.y)

		var effects: Dictionary = spec.get("capacity_effect", {})
		for eff_key in effects.keys():
			var key_str := str(eff_key)
			var base_val := float(effects[eff_key])
			var mult := 1.0
			if VOLUME_SCALED_EFFECTS.has(key_str):
				mult = vol
			elif FOOTPRINT_SCALED_EFFECTS.has(key_str):
				mult = footprint
			elif key_str == "thermal_isolation_bonus":
				mult = wall_area

			var scaled := base_val * mult
			if INT_EFFECT_KEYS.has(key_str):
				bonuses[key_str] = int(bonuses.get(key_str, 0)) + maxi(1, int(round(scaled)))
			else:
				bonuses[key_str] = float(bonuses.get(key_str, 0.0)) + scaled

		if not SUBSYSTEM_BILLED_POWER_TYPES.has(type_id):
			var p_kw := float(spec.get("power_kw", 0.0))
			if p_kw > 0.0:
				bonuses["aux_power_kw"] = float(bonuses["aux_power_kw"]) + p_kw * footprint

	return bonuses


func to_save_dict() -> Dictionary:
	var saved_items: Dictionary = {}
	var ids: Array[String] = []
	for k in items.keys():
		ids.append(str(k))
	ids.sort()

	for iid in ids:
		var it: Dictionary = items[iid]
		var pos: Vector3 = it.get("position", Vector3.ZERO)
		var sc: Vector3 = it.get("scale", Vector3.ONE)
		var sz: Vector3 = it.get("size_m", Vector3.ONE)
		saved_items[iid] = {
			"id": str(it.get("id", iid)),
			"type_id": str(it.get("type_id", "")),
			"level": str(it.get("level", "underground")),
			"position": [pos.x, pos.y, pos.z],
			"rotation_y": float(it.get("rotation_y", 0.0)),
			"scale": [sc.x, sc.y, sc.z],
			"size_m": [sz.x, sz.y, sz.z],
		}

	return {
		"next_instance_num": _next_instance_num,
		"items": saved_items,
	}


func _is_json_num(v: Variant) -> bool:
	var tv := typeof(v)
	if tv != TYPE_INT and tv != TYPE_FLOAT:
		return false
	var f := float(v)
	return not is_nan(f) and not is_inf(f)


func _parse_vec3_array(raw: Variant) -> Dictionary:
	if not (raw is Array):
		return {"ok": false}
	var arr: Array = raw
	if arr.size() != 3:
		return {"ok": false}
	if not _is_json_num(arr[0]) or not _is_json_num(arr[1]) or not _is_json_num(arr[2]):
		return {"ok": false}
	return {"ok": true, "value": Vector3(float(arr[0]), float(arr[1]), float(arr[2]))}


## Validates a layout save Dictionary strictly without mutating live state.
## Returns {ok: bool, error: String, next_instance_num: int, items: Dictionary}.
func validate_save_dict(data: Variant) -> Dictionary:
	if not (data is Dictionary):
		return {"ok": false, "error": "layout section must be a Dictionary"}
	var d: Dictionary = data
	if not d.has("items") or not (d["items"] is Dictionary):
		return {"ok": false, "error": "layout.items must be a Dictionary"}

	var next_num := 1
	if d.has("next_instance_num"):
		if not _is_json_num(d["next_instance_num"]):
			return {"ok": false, "error": "layout.next_instance_num must be a finite number"}
		var nf := float(d["next_instance_num"])
		if nf < 1.0 or absf(nf - round(nf)) > 1e-4:
			return {"ok": false, "error": "layout.next_instance_num must be a positive integer"}
		next_num = int(round(nf))

	var raw_items: Dictionary = d["items"]
	var staged_items: Dictionary = {}
	var max_suffix := 0

	for key in raw_items.keys():
		if typeof(key) != TYPE_STRING or str(key).is_empty():
			return {"ok": false, "error": "layout item key must be a non-empty String"}
		var iid := str(key)
		var entry: Variant = raw_items[key]
		if not (entry is Dictionary):
			return {"ok": false, "error": "layout item '%s' must be a Dictionary" % iid}
		var e: Dictionary = entry

		if not e.has("type_id") or typeof(e["type_id"]) != TYPE_STRING:
			return {"ok": false, "error": "layout item '%s' missing String type_id" % iid}
		var type_id := str(e["type_id"])
		if not _buildables_catalog.has(type_id):
			return {"ok": false, "error": "layout item '%s' has unknown buildable type_id '%s'" % [iid, type_id]}

		if not e.has("level") or typeof(e["level"]) != TYPE_STRING:
			return {"ok": false, "error": "layout item '%s' missing String level" % iid}
		var level := str(e["level"])
		if not VALID_LEVELS.has(level):
			return {"ok": false, "error": "layout item '%s' has invalid level '%s'" % [iid, level]}
		var allowed_levels: Array = (_buildables_catalog[type_id] as Dictionary).get("allowed_levels", VALID_LEVELS)
		if not allowed_levels.has(level):
			return {"ok": false, "error": "layout item '%s' (%s) is not allowed on level '%s'" % [iid, type_id, level]}

		var pos_parsed := _parse_vec3_array(e.get("position", null))
		if not bool(pos_parsed.get("ok", false)):
			return {"ok": false, "error": "layout item '%s' has invalid position" % iid}
		if not e.has("rotation_y") or not _is_json_num(e["rotation_y"]):
			return {"ok": false, "error": "layout item '%s' has invalid rotation_y" % iid}
		var scale_parsed := _parse_vec3_array(e.get("scale", null))
		if not bool(scale_parsed.get("ok", false)):
			return {"ok": false, "error": "layout item '%s' has invalid scale" % iid}
		var sc: Vector3 = scale_parsed["value"]
		if sc.x <= 0.0 or sc.y <= 0.0 or sc.z <= 0.0:
			return {"ok": false, "error": "layout item '%s' scale components must be positive" % iid}
		sc = _clamp_scale(sc)

		var base_size := _base_size_for_type(type_id)
		var eff_size := Vector3(base_size.x * sc.x, base_size.y * sc.y, base_size.z * sc.z)
		if e.has("size_m"):
			var sz_parsed := _parse_vec3_array(e["size_m"])
			if not bool(sz_parsed.get("ok", false)):
				return {"ok": false, "error": "layout item '%s' has invalid size_m" % iid}
			var sv: Vector3 = sz_parsed["value"]
			if sv.x <= 0.0 or sv.y <= 0.0 or sv.z <= 0.0:
				return {"ok": false, "error": "layout item '%s' size_m components must be positive" % iid}

		var parts := iid.split("_")
		if parts.size() > 0 and parts[parts.size() - 1].is_valid_int():
			max_suffix = maxi(max_suffix, int(parts[parts.size() - 1]))

		staged_items[iid] = {
			"id": iid,
			"type_id": type_id,
			"level": level,
			"position": pos_parsed["value"],
			"rotation_y": float(e["rotation_y"]),
			"scale": sc,
			"size_m": eff_size,
		}

	next_num = maxi(next_num, max_suffix + 1)
	return {
		"ok": true,
		"error": "",
		"next_instance_num": next_num,
		"items": staged_items,
	}


func apply_validated_save(validated: Dictionary, emit_signal: bool = true) -> void:
	var old_chunks: Array[String] = []
	for iid in items.keys():
		old_chunks = _merge_chunk_lists(old_chunks, get_dirty_chunks_for_item(items[iid]))

	items = (validated["items"] as Dictionary).duplicate(true)
	_next_instance_num = int(validated["next_instance_num"])

	if emit_signal:
		var new_chunks: Array[String] = []
		for iid in items.keys():
			new_chunks = _merge_chunk_lists(new_chunks, get_dirty_chunks_for_item(items[iid]))
		layout_changed.emit(_merge_chunk_lists(old_chunks, new_chunks))


func from_save_dict(data: Variant) -> bool:
	var check := validate_save_dict(data)
	if not bool(check.get("ok", false)):
		return false
	apply_validated_save(check, true)
	return true
