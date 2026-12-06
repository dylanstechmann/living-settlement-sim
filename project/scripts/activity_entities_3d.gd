class_name ActivityEntities3D
extends Node3D

const COLLISION_LAYER_WORLD := 1
const COLLISION_LAYER_PLAYER := 2
const COLLISION_LAYER_ROBOT := 4

# Animal pen bounds inside WorldBuilder animal_pen (world x in [-21.5, -14.5], z in [-13.5, -6.5])
const PEN_MIN_X := -21.2
const PEN_MAX_X := -14.8
const PEN_MIN_Z := -13.2
const PEN_MAX_Z := -6.8
const SHELTER_POS := Vector3(-20.2, 0.0, -12.0)

# Sports court bounds & goal lines (Review Focus #5: finite position guaranteed!)
const BALL_CENTER_POS := Vector3(18.0, 0.35, -10.0)
const BALL_MIN_X := 10.0
const BALL_MAX_X := 26.0
const BALL_MIN_Y := 0.08
const BALL_MAX_Y := 12.0
const BALL_MIN_Z := -20.0
const BALL_MAX_Z := -4.0
const GOAL_CENTER_X := 18.0
const GOAL_HALF_WIDTH_X := 1.75
const GOAL_MAX_Y := 2.1
const GOAL_NORTH_Z := -19.2
const GOAL_SOUTH_Z := -4.8
const SOCCER_RADIUS_M := 0.22
const TENNIS_RADIUS_M := 0.09
const BALL_MAX_KICK_SPEED_MPS := 22.0
const BALL_MAX_LIVE_SPEED_MPS := 25.0
const PROXIMITY_KICK_DIST_M := 1.2
const PROXIMITY_KICK_COOLDOWN_S := 0.85

# Interactive Weightlifting Rig at gym_rack
const GYM_RIG_POS := Vector3(14.0, 0.0, 12.0)
const BARBELL_REST_Y := 1.22
const BARBELL_LIFT_AMPLITUDE_M := 0.68

const PLATE_COLORS := [
	"#2d9c52", # Pair 1: 10 kg green bumper
	"#e0b828", # Pair 2: 15 kg yellow bumper
	"#2866b8", # Pair 3: 20 kg blue bumper
	"#c83232", # Pair 4: 25 kg red bumper
	"#b82828", # Pair 5: 25 kg red bumper
	"#323842", # Pair 6: 25 kg competition steel
]

var sim: SettlementSim = null
var world_builder: WorldBuilder = null

var barbell_plate_pairs: int = 0
var barbell_height_m: float = BARBELL_REST_Y
var lift_anim_active: bool = false
var visual_asset_tier: String = "tier1"
var active_quality_tier: String = "medium"

var _shelter_pos: Vector3 = SHELTER_POS
var _animal_entries: Dictionary = {} # animal_id -> Dictionary of rig refs & roaming state

var _sports_ball: RigidBody3D = null
var _ball_collision_shape: CollisionShape3D = null
var _ball_visual_root: Node3D = null
var _ball_main_mesh: MeshInstance3D = null
var _ball_accent_mesh: MeshInstance3D = null
var _ball_main_mat: StandardMaterial3D = null
var _ball_accent_mat: StandardMaterial3D = null
var _current_sport_mode: String = "soccer"
var _kinematic_ball_vel: Vector3 = Vector3.ZERO
var _last_kicker: String = "player"
var _proximity_kick_cooldown_s: float = 0.0
var _last_physics_frame: int = -1

var _gym_rig: Node3D = null
var _barbell_assembly: Node3D = null
var _plates_left: Node3D = null
var _plates_right: Node3D = null
var _gym_load_label: Label3D = null
var _lift_anim_elapsed: float = 0.0
var _lift_anim_duration: float = 1.6
var _last_seen_reps: int = 0


func setup(p_sim: SettlementSim, p_world_builder: WorldBuilder = null) -> void:
	_clear_entities()
	sim = p_sim
	world_builder = p_world_builder
	if world_builder != null:
		visual_asset_tier = AssetLibrary.normalize_visual_tier(world_builder.visual_asset_tier)
		active_quality_tier = AssetLibrary.normalize_quality_tier(world_builder.active_quality_tier)
	elif sim != null:
		visual_asset_tier = AssetLibrary.normalize_visual_tier(sim.visual_asset_tier)
	_shelter_pos = _resolve_shelter_pos()
	_current_sport_mode = "soccer"
	_kinematic_ball_vel = Vector3.ZERO
	_last_kicker = "player"
	_proximity_kick_cooldown_s = 0.0
	_last_physics_frame = -1
	barbell_plate_pairs = 0
	barbell_height_m = BARBELL_REST_Y
	lift_anim_active = false
	_lift_anim_elapsed = 0.0
	_lift_anim_duration = 1.6
	_last_seen_reps = int(sim.recreation.gym.get("reps_completed", 0)) if sim != null else 0

	_build_animals()
	_build_sports_ball()
	_build_weightlifting_rig()

	if sim != null:
		_apply_sport_mode(str(sim.recreation.sports.get("mode", "soccer")), true)
		_sync_barbell_plates(float(sim.recreation.gym.get("barbell_load_kg", 60.0)))
		_update_gym_label()


func _clear_entities() -> void:
	for ch in get_children():
		remove_child(ch)
		ch.queue_free()
	_animal_entries.clear()
	_sports_ball = null
	_ball_collision_shape = null
	_ball_visual_root = null
	_ball_main_mesh = null
	_ball_accent_mesh = null
	_ball_main_mat = null
	_ball_accent_mat = null
	_gym_rig = null
	_barbell_assembly = null
	_plates_left = null
	_plates_right = null
	_gym_load_label = null


func _resolve_shelter_pos() -> Vector3:
	if world_builder != null and is_instance_valid(world_builder):
		var sh := world_builder.find_child("AnimalPen_Shelter", true, false) as Node3D
		if sh != null:
			var wp := WorldBuilder.get_node_world_transform(sh).origin
			if _is_finite_vec3(wp):
				return Vector3(
					clampf(wp.x, PEN_MIN_X, PEN_MAX_X),
					0.0,
					clampf(wp.z, PEN_MIN_Z, PEN_MAX_Z)
				)
	return SHELTER_POS


func _make_mat(
	col: Color,
	rough: float = 0.55,
	metal: float = 0.10,
	emit_col: Color = Color.BLACK,
	emit_energy: float = 0.0
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	# Primitive meshes (BoxMesh, SphereMesh, CylinderMesh, CapsuleMesh) do not carry ARRAY_COLOR.
	mat.vertex_color_use_as_albedo = false
	mat.albedo_color = col
	mat.roughness = clampf(rough, 0.05, 1.0)
	mat.metallic = clampf(metal, 0.0, 1.0)
	if emit_energy > 0.001:
		mat.emission_enabled = true
		mat.emission = emit_col
		mat.emission_energy_multiplier = emit_energy
	return mat


func _add_box(parent: Node3D, node_name: String, pos: Vector3, size: Vector3, mat: StandardMaterial3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.position = pos
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_cylinder(
	parent: Node3D,
	node_name: String,
	pos: Vector3,
	radius: float,
	height: float,
	mat: StandardMaterial3D,
	rot_deg: Vector3 = Vector3.ZERO
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.position = pos
	mi.rotation_degrees = rot_deg
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 16
	mi.mesh = cm
	mi.material_override = mat
	parent.add_child(mi)
	return mi


static func _is_finite_vec3(v: Vector3) -> bool:
	return not (is_nan(v.x) or is_nan(v.y) or is_nan(v.z) or is_inf(v.x) or is_inf(v.y) or is_inf(v.z))


func get_animal_node(animal_id: String) -> Node3D:
	if _animal_entries.has(animal_id):
		var n: Variant = (_animal_entries[animal_id] as Dictionary).get("root", null)
		if n is Node3D and is_instance_valid(n):
			return n as Node3D
	return null


func get_animal_positions() -> Dictionary:
	var out: Dictionary = {}
	for aid in _animal_entries.keys():
		var n := get_animal_node(str(aid))
		if n != null:
			out[str(aid)] = n.position
	return out


func get_sports_ball() -> RigidBody3D:
	if _sports_ball != null and is_instance_valid(_sports_ball):
		return _sports_ball
	return null


func get_ball_radius() -> float:
	if _ball_collision_shape != null and _ball_collision_shape.shape is SphereShape3D:
		return (_ball_collision_shape.shape as SphereShape3D).radius
	return TENNIS_RADIUS_M if _current_sport_mode == "tennis" else SOCCER_RADIUS_M


func get_weightlifting_rig() -> Node3D:
	if _gym_rig != null and is_instance_valid(_gym_rig):
		return _gym_rig
	return null


# ==============================================================================
# 1. Procedural Articulated Animal Companions
# ==============================================================================

func _build_animals() -> void:
	var animals_data: Array = []
	if sim != null and not sim.recreation.animals.is_empty():
		animals_data = sim.recreation.animals
	else:
		animals_data = [
			{"id": "rover-01", "name": "Rover-01", "species": "border_collie", "obedience_pct": 55.0, "mood_pct": 85.0, "sheltered": true, "last_command": "idle"},
			{"id": "clover-02", "name": "Clover-02", "species": "dwarf_dairy_goat", "obedience_pct": 45.0, "mood_pct": 85.0, "sheltered": true, "last_command": "idle"},
		]

	var spawn_spots := [
		Vector3(-17.4, 0.0, -9.0),
		Vector3(-16.0, 0.0, -8.4),
	]
	var shelter_offsets := [
		Vector3(-0.55, 0.0, 0.25),
		Vector3(0.55, 0.0, -0.25),
	]
	var roam_loops := [
		[
			Vector3(-16.2, 0.0, -8.2),
			Vector3(-15.4, 0.0, -10.8),
			Vector3(-17.6, 0.0, -10.0),
			Vector3(-17.8, 0.0, -7.6),
		],
		[
			Vector3(-15.6, 0.0, -7.5),
			Vector3(-17.2, 0.0, -7.8),
			Vector3(-17.5, 0.0, -10.4),
			Vector3(-15.4, 0.0, -9.6),
		],
	]

	for idx in range(animals_data.size()):
		var a: Dictionary = animals_data[idx]
		var aid := str(a.get("id", "animal-%d" % idx))
		var disp_name := str(a.get("name", aid))
		var species := str(a.get("species", "border_collie"))
		var is_goat := species.contains("goat")

		var root := Node3D.new()
		root.name = "Animal_%s" % aid
		var start_pos: Vector3 = spawn_spots[idx % spawn_spots.size()]
		root.position = Vector3(
			clampf(start_pos.x, PEN_MIN_X, PEN_MAX_X),
			0.0,
			clampf(start_pos.z, PEN_MIN_Z, PEN_MAX_Z)
		)
		root.set_meta("animal_id", aid)
		root.set_meta("species", species)
		add_child(root)

		var coat_primary := _make_mat(Color.html("#d8ccb6") if is_goat else Color.html("#242930"), 0.78, 0.04)
		var coat_secondary := _make_mat(Color.html("#8f775c") if is_goat else Color.html("#f0f3f7"), 0.74, 0.04)
		var dark_mat := _make_mat(Color.html("#1b1f24"), 0.50, 0.06)

		var body_pivot := Node3D.new()
		body_pivot.name = "BodyPivot"
		body_pivot.position = Vector3(0.0, 0.44, 0.0)
		root.add_child(body_pivot)

		# Torso + chest markings
		_add_box(body_pivot, "BodyMesh", Vector3(0.0, 0.0, 0.0), Vector3(0.32, 0.28, 0.66), coat_primary)
		_add_box(body_pivot, "ChestPatchMesh", Vector3(0.0, -0.02, -0.26), Vector3(0.26, 0.22, 0.18), coat_secondary)

		# Head, snout, ears (+ horns for Clover-02 dwarf dairy goat)
		var head_pivot := Node3D.new()
		head_pivot.name = "HeadPivot"
		head_pivot.position = Vector3(0.0, 0.16, -0.34)
		body_pivot.add_child(head_pivot)
		_add_box(head_pivot, "HeadMesh", Vector3(0.0, 0.05, -0.08), Vector3(0.22, 0.20, 0.24), coat_primary)
		_add_box(head_pivot, "SnoutMesh", Vector3(0.0, 0.01, -0.22), Vector3(0.12, 0.10, 0.12), coat_secondary)
		_add_box(head_pivot, "NoseMesh", Vector3(0.0, 0.03, -0.29), Vector3(0.06, 0.05, 0.04), dark_mat)
		_add_box(head_pivot, "LeftEarMesh", Vector3(-0.09, 0.17, -0.05), Vector3(0.05, 0.11, 0.07), coat_secondary)
		_add_box(head_pivot, "RightEarMesh", Vector3(0.09, 0.17, -0.05), Vector3(0.05, 0.11, 0.07), coat_secondary)
		if is_goat:
			var horn_mat := _make_mat(Color.html("#c7b899"), 0.52, 0.08)
			_add_cylinder(head_pivot, "LeftHornMesh", Vector3(-0.06, 0.20, 0.01), 0.022, 0.13, horn_mat, Vector3(-18.0, 0.0, 14.0))
			_add_cylinder(head_pivot, "RightHornMesh", Vector3(0.06, 0.20, 0.01), 0.022, 0.13, horn_mat, Vector3(-18.0, 0.0, -14.0))

		# 4 Articulated Legs
		var leg_pivots: Array[Node3D] = []
		var leg_offsets := [
			{"name": "LegFL", "pos": Vector3(-0.11, 0.34, -0.22)},
			{"name": "LegFR", "pos": Vector3(0.11, 0.34, -0.22)},
			{"name": "LegBL", "pos": Vector3(-0.11, 0.34, 0.22)},
			{"name": "LegBR", "pos": Vector3(0.11, 0.34, 0.22)},
		]
		for lo in leg_offsets:
			var lp := Node3D.new()
			lp.name = str(lo["name"])
			lp.position = lo["pos"]
			root.add_child(lp)
			_add_box(lp, str(lo["name"]) + "Mesh", Vector3(0.0, -0.17, 0.0), Vector3(0.08, 0.34, 0.09), coat_secondary if not is_goat else coat_primary)
			leg_pivots.append(lp)

		# Articulated Wagging Tail
		var tail_pivot := Node3D.new()
		tail_pivot.name = "TailPivot"
		tail_pivot.position = Vector3(0.0, 0.08, 0.33)
		body_pivot.add_child(tail_pivot)
		var tail_len := 0.16 if is_goat else 0.32
		var tail_mesh := _add_box(tail_pivot, "TailMesh", Vector3(0.0, 0.05, tail_len * 0.5), Vector3(0.06, 0.06, tail_len), coat_secondary)
		tail_mesh.rotation_degrees = Vector3(24.0 if is_goat else 12.0, 0.0, 0.0)

		# Floating ASCII Status Label3D
		var lbl := Label3D.new()
		lbl.name = "StatusLabel"
		lbl.position = Vector3(0.0, 1.18, 0.0)
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.font_size = 32
		lbl.pixel_size = 0.0042
		lbl.modulate = Color(0.96, 0.98, 0.90)
		lbl.outline_modulate = Color(0.08, 0.10, 0.08)
		lbl.outline_size = 6
		lbl.text = "%s | Ob %.0f%% Mood %.0f%%\nCmd: %s [%s]" % [
			disp_name,
			float(a.get("obedience_pct", 50.0)),
			float(a.get("mood_pct", 85.0)),
			str(a.get("last_command", "idle")),
			"SHELTER" if bool(a.get("sheltered", true)) else "OPEN",
		]
		root.add_child(lbl)

		var off: Vector3 = shelter_offsets[idx % shelter_offsets.size()]
		var shelter_slot := Vector3(
			clampf(_shelter_pos.x + off.x, PEN_MIN_X, PEN_MAX_X),
			0.0,
			clampf(_shelter_pos.z + off.z, PEN_MIN_Z, PEN_MAX_Z)
		)
		var tier1_pivot := Node3D.new()
		tier1_pivot.name = "Tier1Pivot"
		root.add_child(tier1_pivot)

		var tier0_nodes: Array[Node3D] = [body_pivot]
		for lp in leg_pivots:
			tier0_nodes.append(lp)

		_animal_entries[aid] = {
			"id": aid,
			"root": root,
			"body_pivot": body_pivot,
			"head_pivot": head_pivot,
			"tail_pivot": tail_pivot,
			"leg_pivots": leg_pivots,
			"tier1_pivot": tier1_pivot,
			"tier1_visual": null,
			"tier0_nodes": tier0_nodes,
			"asset_id": "animal_clover_02" if is_goat else "animal_rover_01",
			"target_size_m": Vector3(0.38, 0.85, 0.88) if is_goat else Vector3(0.36, 0.78, 0.94),
			"label": lbl,
			"shelter_slot": shelter_slot,
			"roam_points": roam_loops[idx % roam_loops.size()],
			"roam_index": 0,
			"walk_phase": float(idx) * 1.4,
			"wag_phase": float(idx) * 0.9,
		}

	var lib_ref: AssetLibrary = world_builder.asset_library if (world_builder != null and is_instance_valid(world_builder)) else null
	set_visual_asset_tier(visual_asset_tier, lib_ref, active_quality_tier)


func get_tier1_visual_count() -> int:
	var count := 0
	for aid in _animal_entries.keys():
		var entry: Dictionary = _animal_entries[aid]
		var vis: Variant = entry.get("tier1_visual", null)
		var piv: Variant = entry.get("tier1_pivot", null)
		if vis is Node3D and is_instance_valid(vis) and not (vis as Node).is_queued_for_deletion():
			if piv is Node3D and is_instance_valid(piv) and (vis as Node3D).get_parent() == piv:
				count += 1
	return count


func get_animal_tier1_visual(animal_id: String) -> Node3D:
	if not _animal_entries.has(animal_id):
		return null
	var entry: Dictionary = _animal_entries[animal_id]
	var vis: Variant = entry.get("tier1_visual", null)
	if vis is Node3D and is_instance_valid(vis) and not (vis as Node).is_queued_for_deletion():
		return vis as Node3D
	return null


func apply_lod_quality_tier(quality_tier: String) -> int:
	active_quality_tier = AssetLibrary.normalize_quality_tier(quality_tier)
	var updated := 0
	for aid in _animal_entries.keys():
		var vis := get_animal_tier1_visual(str(aid))
		if vis != null:
			updated += AssetLibrary.apply_lod_tier_to_subtree(vis, active_quality_tier)
	return updated


func set_visual_asset_tier(tier: String, lib: AssetLibrary = null, quality_tier: String = "") -> bool:
	visual_asset_tier = AssetLibrary.normalize_visual_tier(tier)
	if not quality_tier.is_empty():
		active_quality_tier = AssetLibrary.normalize_quality_tier(quality_tier)

	var use_lib: AssetLibrary = lib
	if use_lib == null and world_builder != null and is_instance_valid(world_builder):
		use_lib = world_builder.asset_library
	if use_lib == null and visual_asset_tier == "tier1":
		use_lib = AssetLibrary.new()

	var prev_lib_tier := use_lib.visual_asset_tier if use_lib != null else "tier1"
	if visual_asset_tier == "tier1" and use_lib != null and AssetLibrary.normalize_visual_tier(prev_lib_tier) != "tier1":
		use_lib.set_visual_asset_tier("tier1")

	for aid in _animal_entries.keys():
		var entry: Dictionary = _animal_entries[aid]
		var tier1_pivot := entry.get("tier1_pivot", null) as Node3D
		var tier0_nodes: Array = entry.get("tier0_nodes", [])
		if visual_asset_tier == "tier0":
			_detach_animal_tier1_visual(entry)
			_set_nodes_visible(tier0_nodes, true)
			continue

		var existing := get_animal_tier1_visual(str(aid))
		if existing != null and tier1_pivot != null and existing.get_parent() == tier1_pivot:
			AssetLibrary.apply_lod_tier_to_subtree(existing, active_quality_tier)
			_set_nodes_visible(tier0_nodes, false)
			continue

		_detach_animal_tier1_visual(entry)
		var asset_id := str(entry.get("asset_id", "animal_rover_01"))
		var target_sz: Vector3 = entry.get("target_size_m", Vector3(0.36, 0.78, 0.94))
		var vis := use_lib.instantiate_visual(asset_id, target_sz, active_quality_tier) if use_lib != null else null
		if vis != null and tier1_pivot != null and is_instance_valid(tier1_pivot):
			tier1_pivot.add_child(vis)
			entry["tier1_visual"] = vis
			_set_nodes_visible(tier0_nodes, false)
		else:
			_set_nodes_visible(tier0_nodes, true)

	if use_lib != null and prev_lib_tier != use_lib.visual_asset_tier:
		use_lib.set_visual_asset_tier(prev_lib_tier)

	return get_tier1_visual_count() > 0


func _detach_animal_tier1_visual(entry: Dictionary) -> void:
	var vis: Variant = entry.get("tier1_visual", null)
	entry["tier1_visual"] = null
	if vis is Node and is_instance_valid(vis):
		var n := vis as Node
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()


func _set_nodes_visible(nodes: Array, is_vis: bool) -> void:
	for item in nodes:
		if item is Node3D and is_instance_valid(item):
			(item as Node3D).visible = is_vis


func _step_animals(dt: float, player_pos: Vector3, robot_visuals: Dictionary) -> Dictionary:
	var positions: Dictionary = {}
	if sim == null:
		return get_animal_positions()

	var is_severe_weather := false
	if sim.weather != null:
		var reg := sim.weather.regime
		var seq := sim.weather.active_sequence_id
		var temp_c := sim.weather.ambient_temp_c(sim.clock.hour_of_day)
		is_severe_weather = (reg == "convective_storm" or reg == "hurricane_squall" or seq == "heatwave_3d" or temp_c >= 38.0)

	# Locate any robot currently training animals inside the pen
	var trainer_pos := Vector3.ZERO
	var has_trainer := false
	if _is_finite_vec3(player_pos) and player_pos.y > -2.0:
		if Vector2(player_pos.x + 18.0, player_pos.z + 10.0).length() <= 7.5:
			trainer_pos = player_pos
			has_trainer = true
	if not has_trainer:
		for rid in robot_visuals.keys():
			var r_dict := sim.robots.get_robot(str(rid))
			if str(r_dict.get("current_task", "")) == "animal_training":
				var rv: Variant = robot_visuals[rid]
				if rv is Node3D and is_instance_valid(rv):
					var rp := (rv as Node3D).position
					if _is_finite_vec3(rp) and rp.y > -2.0:
						trainer_pos = rp
						has_trainer = true
						break

	for a in sim.recreation.animals:
		var aid := str(a.get("id", ""))
		if not _animal_entries.has(aid):
			continue
		var entry: Dictionary = _animal_entries[aid]
		var root := entry["root"] as Node3D
		if root == null or not is_instance_valid(root):
			continue

		var sheltered := bool(a.get("sheltered", true))
		var last_cmd := str(a.get("last_command", "idle")).strip_edges().to_lower()
		var mood := clampf(float(a.get("mood_pct", 85.0)), 0.0, 100.0)
		var ob := clampf(float(a.get("obedience_pct", 50.0)), 0.0, 100.0)
		var disp_name := str(a.get("name", aid))

		var cur_pos := root.position
		if not _is_finite_vec3(cur_pos):
			cur_pos = entry["shelter_slot"]
		var cur_xz := Vector3(cur_pos.x, 0.0, cur_pos.z)

		var target_xz := cur_xz
		var move_speed := 1.45
		var is_drill := last_cmd in ["sit", "heel", "fetch", "agility", "robot_drill"]

		var shelter_apron := Vector3(_shelter_pos.x, 0.0, _shelter_pos.z + 2.15)
		var east_clear_stage := Vector3(_shelter_pos.x + 2.4, 0.0, _shelter_pos.z + 2.15)
		var in_shelter_x := (cur_xz.x >= _shelter_pos.x - 1.65 and cur_xz.x <= _shelter_pos.x + 1.70)
		var inside_shelter := (in_shelter_x and cur_xz.z <= _shelter_pos.z + 1.35)
		var clearing_exit := (in_shelter_x and cur_xz.z <= _shelter_pos.z + 1.85)
		if sheltered:
			# Route cleanly around the East wall (when in NE pen corner) and through the open South (+Z) doorway.
			if not inside_shelter and cur_xz.x > _shelter_pos.x + 1.70 and cur_xz.z < _shelter_pos.z + 1.65:
				target_xz = east_clear_stage
			elif not inside_shelter and (
				cur_xz.x > _shelter_pos.x + 0.95
				or cur_xz.x < _shelter_pos.x - 0.95
				or cur_xz.z > _shelter_pos.z + 2.35
			):
				target_xz = shelter_apron
			else:
				target_xz = entry["shelter_slot"]
			move_speed = 3.2 if is_severe_weather else 2.2
		elif last_cmd == "sit":
			target_xz = cur_xz
			move_speed = 0.0
		elif clearing_exit:
			# Walk straight South past the SE post & front jamb (z > _shelter_pos.z + 1.85) before turning East.
			target_xz = shelter_apron
			move_speed = 2.6 if (last_cmd == "heel" or is_drill) else 1.85
		elif last_cmd == "heel" and has_trainer:
			target_xz = Vector3(
				clampf(trainer_pos.x, PEN_MIN_X + 0.4, PEN_MAX_X - 0.4),
				0.0,
				clampf(trainer_pos.z, PEN_MIN_Z + 0.4, PEN_MAX_Z - 0.4)
			)
			move_speed = 2.6
		else:
			var pts: Array = entry["roam_points"]
			var r_idx: int = int(entry["roam_index"]) % pts.size()
			target_xz = pts[r_idx]
			if cur_xz.distance_to(target_xz) <= 0.35:
				r_idx = (r_idx + 1) % pts.size()
				entry["roam_index"] = r_idx
				target_xz = pts[r_idx]
			move_speed = 2.8 if (last_cmd == "fetch" or last_cmd == "agility" or last_cmd == "robot_drill") else 1.45

		var to_target := target_xz - cur_xz
		to_target.y = 0.0
		var dist := to_target.length()
		var moved_speed := 0.0
		if dist > 0.04 and move_speed > 0.0 and dt > 0.0:
			var step_dist := minf(dist, move_speed * dt)
			var dir := to_target / dist
			cur_xz += dir * step_dist
			moved_speed = step_dist / maxf(dt, 1e-4)
			var desired_yaw := atan2(-dir.x, -dir.z)
			root.rotation.y = lerp_angle(root.rotation.y, desired_yaw, clampf(dt * 8.0, 0.0, 1.0))

		cur_xz.x = clampf(cur_xz.x, PEN_MIN_X, PEN_MAX_X)
		cur_xz.z = clampf(cur_xz.z, PEN_MIN_Z, PEN_MAX_Z)

		# Gait, hop & wag animation
		var walk_phase: float = float(entry["walk_phase"])
		if moved_speed > 0.1:
			walk_phase += dt * (4.5 + moved_speed * 2.4)
		elif is_drill and last_cmd != "sit":
			walk_phase += dt * 7.5
		entry["walk_phase"] = walk_phase

		var wag_rate := 5.5 + (mood / 100.0) * 5.0 + (4.5 if is_drill else 0.0)
		var wag_phase: float = float(entry["wag_phase"]) + dt * wag_rate
		entry["wag_phase"] = wag_phase

		var hop_y := 0.0
		if not sheltered and (last_cmd == "agility" or last_cmd == "fetch") and moved_speed > 0.2:
			hop_y = absf(sin(walk_phase)) * 0.16
		root.position = Vector3(cur_xz.x, hop_y, cur_xz.z)

		var body_pivot := entry["body_pivot"] as Node3D
		if body_pivot != null:
			if last_cmd == "sit" and not sheltered:
				body_pivot.position.y = 0.36
				body_pivot.rotation.x = deg_to_rad(14.0)
			else:
				body_pivot.position.y = 0.44 + (absf(sin(walk_phase * 2.0)) * 0.025 if moved_speed > 0.1 else 0.0)
				body_pivot.rotation.x = 0.0

		var leg_pivots: Array = entry["leg_pivots"]
		var swing := sin(walk_phase) * (0.48 if moved_speed > 0.1 else 0.0)
		if leg_pivots.size() == 4:
			(leg_pivots[0] as Node3D).rotation.x = swing
			(leg_pivots[1] as Node3D).rotation.x = -swing
			(leg_pivots[2] as Node3D).rotation.x = -swing
			(leg_pivots[3] as Node3D).rotation.x = swing

		var tail_pivot := entry["tail_pivot"] as Node3D
		if tail_pivot != null:
			tail_pivot.rotation.y = sin(wag_phase) * (0.65 if is_drill else 0.38)

		var tier1_pivot := entry.get("tier1_pivot", null) as Node3D
		if tier1_pivot != null and is_instance_valid(tier1_pivot):
			var anim_blend := clampf(dt * 10.0, 0.0, 1.0)
			if last_cmd == "sit" and not sheltered:
				tier1_pivot.position.y = lerpf(tier1_pivot.position.y, -0.05, anim_blend)
				tier1_pivot.rotation.x = lerpf(tier1_pivot.rotation.x, deg_to_rad(11.0), anim_blend)
				tier1_pivot.rotation.z = lerpf(tier1_pivot.rotation.z, sin(wag_phase) * 0.04, anim_blend)
				tier1_pivot.scale = tier1_pivot.scale.lerp(Vector3.ONE, anim_blend)
			elif moved_speed > 0.1:
				var trot_y := absf(sin(walk_phase * 2.0)) * 0.045
				tier1_pivot.position.y = lerpf(tier1_pivot.position.y, trot_y, anim_blend)
				tier1_pivot.rotation.x = lerpf(tier1_pivot.rotation.x, sin(walk_phase) * 0.055, anim_blend)
				tier1_pivot.rotation.z = lerpf(tier1_pivot.rotation.z, sin(wag_phase) * 0.045, anim_blend)
				tier1_pivot.scale = tier1_pivot.scale.lerp(Vector3.ONE, anim_blend)
			elif sheltered:
				tier1_pivot.position.y = lerpf(tier1_pivot.position.y, -0.02, anim_blend)
				tier1_pivot.rotation.x = lerpf(tier1_pivot.rotation.x, 0.0, anim_blend)
				tier1_pivot.rotation.z = lerpf(tier1_pivot.rotation.z, 0.0, anim_blend)
				var breathe := 1.0 + sin(wag_phase * 0.35) * 0.015
				tier1_pivot.scale = tier1_pivot.scale.lerp(Vector3(1.0, breathe, 1.0), anim_blend)
			else:
				tier1_pivot.position.y = lerpf(tier1_pivot.position.y, 0.0, anim_blend)
				tier1_pivot.rotation.x = lerpf(tier1_pivot.rotation.x, 0.0, anim_blend)
				tier1_pivot.rotation.z = lerpf(tier1_pivot.rotation.z, sin(wag_phase) * 0.035, anim_blend)
				tier1_pivot.scale = tier1_pivot.scale.lerp(Vector3.ONE, anim_blend)

		var lbl := entry["label"] as Label3D
		if lbl != null:
			lbl.text = "%s | Ob %.0f%% Mood %.0f%%\nCmd: %s [%s]" % [
				disp_name,
				ob,
				mood,
				last_cmd,
				"SHELTER" if sheltered else "OPEN",
			]

		positions[aid] = root.position

	return positions


# ==============================================================================
# 2. Interactive Jolt Sports Ball (Soccer / Tennis)
# ==============================================================================

func _build_sports_ball() -> void:
	_sports_ball = RigidBody3D.new()
	_sports_ball.name = "SportsBall3D"
	_sports_ball.position = BALL_CENTER_POS
	_sports_ball.collision_layer = COLLISION_LAYER_WORLD
	_sports_ball.collision_mask = COLLISION_LAYER_WORLD | COLLISION_LAYER_PLAYER | COLLISION_LAYER_ROBOT
	_sports_ball.mass = 0.55
	_sports_ball.linear_damp = 0.35
	_sports_ball.angular_damp = 0.40
	_sports_ball.continuous_cd = true

	var phys_mat := PhysicsMaterial.new()
	phys_mat.bounce = 0.58
	phys_mat.friction = 0.45
	_sports_ball.physics_material_override = phys_mat

	_ball_collision_shape = CollisionShape3D.new()
	_ball_collision_shape.name = "CollisionShape3D"
	var sphere_shape := SphereShape3D.new()
	sphere_shape.radius = SOCCER_RADIUS_M
	_ball_collision_shape.shape = sphere_shape
	_sports_ball.add_child(_ball_collision_shape)

	_ball_visual_root = Node3D.new()
	_ball_visual_root.name = "VisualRoot"
	_sports_ball.add_child(_ball_visual_root)

	_ball_main_mat = _make_mat(Color.html("#f2f5f8"), 0.42, 0.05)
	_ball_accent_mat = _make_mat(Color.html("#242a32"), 0.50, 0.05)

	_ball_main_mesh = MeshInstance3D.new()
	_ball_main_mesh.name = "BallMesh"
	var sph := SphereMesh.new()
	sph.radius = SOCCER_RADIUS_M
	sph.height = SOCCER_RADIUS_M * 2.0
	sph.radial_segments = 20
	sph.rings = 12
	_ball_main_mesh.mesh = sph
	_ball_main_mesh.material_override = _ball_main_mat
	_ball_visual_root.add_child(_ball_main_mesh)

	# Contrasting soccer panel / tennis seam band (WebGL 2 safe primitive!)
	_ball_accent_mesh = _add_cylinder(
		_ball_visual_root,
		"BallPanelBand",
		Vector3.ZERO,
		SOCCER_RADIUS_M * 1.015,
		SOCCER_RADIUS_M * 0.34,
		_ball_accent_mat,
		Vector3(0.0, 0.0, 28.0)
	)

	add_child(_sports_ball)


func _apply_sport_mode(mode: String, force: bool = false) -> void:
	var clean := mode.strip_edges().to_lower()
	if clean != "soccer" and clean != "tennis":
		clean = "soccer"
	if not force and clean == _current_sport_mode:
		return
	_current_sport_mode = clean
	if _sports_ball == null or not is_instance_valid(_sports_ball):
		return

	var is_tennis := (clean == "tennis")
	var target_r := TENNIS_RADIUS_M if is_tennis else SOCCER_RADIUS_M
	if _ball_collision_shape != null and _ball_collision_shape.shape is SphereShape3D:
		(_ball_collision_shape.shape as SphereShape3D).radius = target_r
	if _ball_visual_root != null:
		var sc := target_r / SOCCER_RADIUS_M
		_ball_visual_root.scale = Vector3.ONE * sc
	_sports_ball.mass = 0.18 if is_tennis else 0.55

	if _ball_main_mat != null:
		_ball_main_mat.albedo_color = Color.html("#ccf524") if is_tennis else Color.html("#f2f5f8")
	if _ball_accent_mat != null:
		_ball_accent_mat.albedo_color = Color.html("#f5f7f0") if is_tennis else Color.html("#242a32")


func reset_ball_to_center() -> void:
	if _sports_ball == null or not is_instance_valid(_sports_ball):
		return
	_sports_ball.position = BALL_CENTER_POS
	_sports_ball.linear_velocity = Vector3.ZERO
	_sports_ball.angular_velocity = Vector3.ZERO
	_kinematic_ball_vel = Vector3.ZERO


func kick_ball(direction: Vector3, impulse: float = 6.0, by_robot: bool = false) -> Dictionary:
	if _sports_ball == null or not is_instance_valid(_sports_ball):
		return {"ok": false, "reason": "ball_not_initialized"}

	var safe_dir := direction
	if not _is_finite_vec3(safe_dir) or safe_dir.length_squared() < 1e-6:
		safe_dir = Vector3(0.0, 0.22, -1.0)
	safe_dir = safe_dir.normalized()
	if safe_dir.y < 0.08:
		safe_dir.y = 0.16
		safe_dir = safe_dir.normalized()

	var safe_impulse := 6.0
	if not is_nan(impulse) and not is_inf(impulse):
		safe_impulse = clampf(impulse, 0.0, 28.0)

	_last_kicker = "robot" if by_robot else "player"
	var rec_res: Dictionary = {}
	if sim != null:
		rec_res = sim.recreation.record_kick(safe_impulse, by_robot)

	var mass := maxf(0.18, _sports_ball.mass)
	var target_speed := 0.0
	if safe_impulse > 0.0:
		# Consistent capped delta-V across soccer (0.55 kg) and tennis (0.18 kg) in both Jolt and kinematic fallback.
		target_speed = clampf(safe_impulse / 0.55, 1.5, BALL_MAX_KICK_SPEED_MPS)
	var kick_vel := safe_dir * target_speed

	_sports_ball.sleeping = false
	if safe_impulse > 0.0:
		if _sports_ball.is_inside_tree() and Engine.is_in_physics_frame():
			var cur_vel := _sports_ball.linear_velocity
			if not _is_finite_vec3(cur_vel):
				cur_vel = Vector3.ZERO
				_sports_ball.linear_velocity = Vector3.ZERO
			var target_total_vel := (cur_vel + kick_vel).limit_length(BALL_MAX_KICK_SPEED_MPS)
			var delta_v := target_total_vel - cur_vel
			_sports_ball.apply_central_impulse(delta_v * mass)
		else:
			_sports_ball.linear_velocity = kick_vel
	else:
		_sports_ball.linear_velocity = Vector3.ZERO
	_kinematic_ball_vel = kick_vel
	_proximity_kick_cooldown_s = maxf(_proximity_kick_cooldown_s, PROXIMITY_KICK_COOLDOWN_S)

	return {
		"ok": true,
		"direction": safe_dir,
		"impulse": safe_impulse,
		"by_robot": by_robot,
		"ball_position": _sports_ball.position,
		"ball_speed": kick_vel.length(),
		"mode": _current_sport_mode,
		"recreation": rec_res,
	}


func _step_sports_ball(dt: float, player_pos: Vector3, robot_visuals: Dictionary) -> Dictionary:
	if _sports_ball == null or not is_instance_valid(_sports_ball):
		return {"position": BALL_CENTER_POS, "speed": 0.0}

	if sim != null:
		_apply_sport_mode(str(sim.recreation.sports.get("mode", "soccer")))

	_proximity_kick_cooldown_s = maxf(0.0, _proximity_kick_cooldown_s - dt)

	# Review Focus #5: Recover immediately if position or velocity is non-finite
	var pos := _sports_ball.position
	var live_vel := _sports_ball.linear_velocity
	if not _is_finite_vec3(pos) or not _is_finite_vec3(live_vel) or not _is_finite_vec3(_kinematic_ball_vel):
		reset_ball_to_center()
		return {"position": _sports_ball.position, "speed": 0.0}

	# Proximity kick reaction when player or sports-assigned robot approaches within 1.2 m
	if _proximity_kick_cooldown_s <= 0.0:
		var kicked_by_prox := false
		if _is_finite_vec3(player_pos) and player_pos.y > -2.0:
			var p_delta := Vector2(pos.x - player_pos.x, pos.z - player_pos.z)
			if p_delta.length() <= PROXIMITY_KICK_DIST_M:
				var away := Vector3(p_delta.x, 0.0, p_delta.y)
				if away.length_squared() < 1e-4:
					away = Vector3(0.0, 0.0, -1.0)
				away = away.normalized()
				kick_ball(Vector3(away.x, 0.22, away.z), 4.5, false)
				_proximity_kick_cooldown_s = PROXIMITY_KICK_COOLDOWN_S
				kicked_by_prox = true
		if not kicked_by_prox and sim != null:
			for rid in robot_visuals.keys():
				var r_dict := sim.robots.get_robot(str(rid))
				if str(r_dict.get("current_task", "")) != "sports_soccer_tennis":
					continue
				var rv: Variant = robot_visuals[rid]
				if rv is Node3D and is_instance_valid(rv):
					var rp := (rv as Node3D).position
					if _is_finite_vec3(rp) and rp.y > -2.0:
						var r_delta := Vector2(pos.x - rp.x, pos.z - rp.z)
						if r_delta.length() <= PROXIMITY_KICK_DIST_M:
							var target_z := -18.5 if pos.z > -12.0 else -5.5
							var pass_dir := Vector3(18.0 - pos.x, 0.35, target_z - pos.z)
							kick_ball(pass_dir, 5.0, true)
							_proximity_kick_cooldown_s = PROXIMITY_KICK_COOLDOWN_S + 0.1
							break

	# Integrate smoothly when stepped outside live physics frames (headless tests & kinematic fallback)
	var cur_phys_frame := Engine.get_physics_frames()
	var jolt_drove_step := _sports_ball.is_inside_tree() and (
		Engine.is_in_physics_frame()
		or (_last_physics_frame >= 0 and cur_phys_frame > _last_physics_frame)
	)
	_last_physics_frame = cur_phys_frame
	if jolt_drove_step:
		pos = _sports_ball.position
		var jolt_vel := _sports_ball.linear_velocity
		if jolt_vel.length() > BALL_MAX_LIVE_SPEED_MPS:
			jolt_vel = jolt_vel.normalized() * BALL_MAX_LIVE_SPEED_MPS
			_sports_ball.linear_velocity = jolt_vel
		_kinematic_ball_vel = jolt_vel
	else:
		var min_floor_y := maxf(BALL_MIN_Y, get_ball_radius() + 0.06)
		var remaining := dt
		while remaining > 1e-6:
			var sub := minf(0.05, remaining)
			_kinematic_ball_vel.y -= 14.5 * sub
			_kinematic_ball_vel = _kinematic_ball_vel.limit_length(BALL_MAX_LIVE_SPEED_MPS)
			pos += _kinematic_ball_vel * sub
			if pos.y <= min_floor_y:
				pos.y = min_floor_y
				if _kinematic_ball_vel.y < -0.35:
					_kinematic_ball_vel.y = -_kinematic_ball_vel.y * 0.52
				else:
					_kinematic_ball_vel.y = 0.0
				var damp := exp(-1.4 * sub)
				_kinematic_ball_vel.x *= damp
				_kinematic_ball_vel.z *= damp
			remaining -= sub
		_sports_ball.position = pos
		_sports_ball.linear_velocity = _kinematic_ball_vel

	# Review Focus #5: Catch runaway / tunneled OOB balls BEFORE goal detection (reset cleanly without scoring!)
	var severely_oob := (
		pos.x < BALL_MIN_X - 8.0 or pos.x > BALL_MAX_X + 8.0
		or pos.z < BALL_MIN_Z - 8.0 or pos.z > BALL_MAX_Z + 8.0
		or pos.y < -1.0 or pos.y > BALL_MAX_Y + 8.0
	)
	if severely_oob:
		reset_ball_to_center()
		return {"position": _sports_ball.position, "speed": 0.0}

	# Goal-mouth crossing detection strictly inside SportsCourt_GoalN/S frame (x in [16.25, 19.75], y <= 2.1)
	var in_goal_mouth := absf(pos.x - GOAL_CENTER_X) <= GOAL_HALF_WIDTH_X and pos.y <= GOAL_MAX_Y
	if in_goal_mouth and (pos.z <= GOAL_NORTH_Z or pos.z >= GOAL_SOUTH_Z):
		if sim != null:
			sim.recreation.record_goal(_last_kicker)
		reset_ball_to_center()
		return {"position": _sports_ball.position, "speed": 0.0}

	var clamped := false
	if pos.x < BALL_MIN_X:
		pos.x = BALL_MIN_X
		_kinematic_ball_vel.x = absf(_kinematic_ball_vel.x) * 0.55
		clamped = true
	elif pos.x > BALL_MAX_X:
		pos.x = BALL_MAX_X
		_kinematic_ball_vel.x = -absf(_kinematic_ball_vel.x) * 0.55
		clamped = true

	var min_y := maxf(BALL_MIN_Y, get_ball_radius())
	if pos.y < min_y:
		pos.y = min_y
		_kinematic_ball_vel.y = maxf(0.0, _kinematic_ball_vel.y)
		clamped = true
	elif pos.y > BALL_MAX_Y:
		pos.y = BALL_MAX_Y
		_kinematic_ball_vel.y = minf(0.0, _kinematic_ball_vel.y)
		clamped = true

	if pos.z < BALL_MIN_Z:
		pos.z = BALL_MIN_Z
		_kinematic_ball_vel.z = absf(_kinematic_ball_vel.z) * 0.55
		clamped = true
	elif pos.z > BALL_MAX_Z:
		pos.z = BALL_MAX_Z
		_kinematic_ball_vel.z = -absf(_kinematic_ball_vel.z) * 0.55
		clamped = true

	if clamped:
		_sports_ball.position = pos
		_sports_ball.linear_velocity = _kinematic_ball_vel

	# Subtle visual spin while rolling
	if _ball_visual_root != null and _kinematic_ball_vel.length() > 0.15 and dt > 0.0:
		_ball_visual_root.rotate_x(-_kinematic_ball_vel.z * dt / maxf(0.08, get_ball_radius()))
		_ball_visual_root.rotate_z(_kinematic_ball_vel.x * dt / maxf(0.08, get_ball_radius()))

	return {
		"position": _sports_ball.position,
		"speed": _kinematic_ball_vel.length(),
	}


# ==============================================================================
# 3. Interactive Weightlifting Rig (Dynamic Plate Scaling & Vertical Rep Anim)
# ==============================================================================

static func compute_plate_pairs(load_kg: float) -> int:
	if is_nan(load_kg) or is_inf(load_kg) or load_kg <= 50.0:
		return 1
	if load_kg <= 85.0:
		return 2
	if load_kg <= 125.0:
		return 3
	if load_kg <= 160.0:
		return 4
	if load_kg < 200.0:
		return 5
	return 6


func _build_weightlifting_rig() -> void:
	_gym_rig = Node3D.new()
	_gym_rig.name = "WeightliftingRig3D"
	_gym_rig.position = GYM_RIG_POS
	add_child(_gym_rig)

	var frame_mat := _make_mat(Color.html("#3a424c"), 0.46, 0.35)
	var accent_mat := _make_mat(Color.html("#d48a28"), 0.42, 0.25)
	var steel_mat := _make_mat(Color.html("#cfd6de"), 0.24, 0.65)

	# Squat rack uprights, base skids, top cross-beam & J-hooks
	_add_box(_gym_rig, "RackUpright_L", Vector3(-0.78, 1.12, 0.0), Vector3(0.10, 2.24, 0.10), frame_mat)
	_add_box(_gym_rig, "RackUpright_R", Vector3(0.78, 1.12, 0.0), Vector3(0.10, 2.24, 0.10), frame_mat)
	_add_box(_gym_rig, "RackBase_L", Vector3(-0.78, 0.05, 0.0), Vector3(0.14, 0.10, 1.25), frame_mat)
	_add_box(_gym_rig, "RackBase_R", Vector3(0.78, 0.05, 0.0), Vector3(0.14, 0.10, 1.25), frame_mat)
	_add_box(_gym_rig, "RackTopBeam", Vector3(0.0, 2.20, 0.0), Vector3(1.66, 0.10, 0.10), frame_mat)
	_add_box(_gym_rig, "JHook_L", Vector3(-0.78, BARBELL_REST_Y - 0.05, 0.10), Vector3(0.14, 0.08, 0.20), accent_mat)
	_add_box(_gym_rig, "JHook_R", Vector3(0.78, BARBELL_REST_Y - 0.05, 0.10), Vector3(0.14, 0.08, 0.20), accent_mat)

	# Movable barbell assembly
	_barbell_assembly = Node3D.new()
	_barbell_assembly.name = "BarbellAssembly"
	_barbell_assembly.position = Vector3(0.0, BARBELL_REST_Y, 0.12)
	_gym_rig.add_child(_barbell_assembly)

	_add_cylinder(_barbell_assembly, "BarbellShaft", Vector3.ZERO, 0.024, 2.25, steel_mat, Vector3(0.0, 0.0, 90.0))
	_add_cylinder(_barbell_assembly, "BarbellSleeve_L", Vector3(-0.92, 0.0, 0.0), 0.036, 0.42, steel_mat, Vector3(0.0, 0.0, 90.0))
	_add_cylinder(_barbell_assembly, "BarbellSleeve_R", Vector3(0.92, 0.0, 0.0), 0.036, 0.42, steel_mat, Vector3(0.0, 0.0, 90.0))

	_plates_left = Node3D.new()
	_plates_left.name = "PlatesLeft"
	_barbell_assembly.add_child(_plates_left)

	_plates_right = Node3D.new()
	_plates_right.name = "PlatesRight"
	_barbell_assembly.add_child(_plates_right)

	_gym_load_label = Label3D.new()
	_gym_load_label.name = "GymLoadLabel"
	_gym_load_label.position = Vector3(0.0, 2.58, 0.0)
	_gym_load_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_gym_load_label.font_size = 34
	_gym_load_label.pixel_size = 0.0044
	_gym_load_label.modulate = Color(1.0, 0.90, 0.68)
	_gym_load_label.outline_modulate = Color(0.08, 0.09, 0.11)
	_gym_load_label.outline_size = 6
	_gym_load_label.text = "BARBELL: 60 kg (2 pairs)\nReps: 0 | Fatigue: 0%"
	_gym_rig.add_child(_gym_load_label)

	_sync_barbell_plates(60.0)


func _sync_barbell_plates(load_kg: float) -> void:
	var target_pairs := compute_plate_pairs(load_kg)
	if target_pairs == barbell_plate_pairs:
		return
	barbell_plate_pairs = target_pairs

	if _plates_left == null or _plates_right == null:
		return
	for ch in _plates_left.get_children():
		_plates_left.remove_child(ch)
		ch.queue_free()
	for ch in _plates_right.get_children():
		_plates_right.remove_child(ch)
		ch.queue_free()

	for i in range(barbell_plate_pairs):
		var hex: String = PLATE_COLORS[i % PLATE_COLORS.size()]
		var p_mat := _make_mat(Color.html(hex), 0.52, 0.14)
		var p_radius := 0.175 + minf(float(i), 3.0) * 0.018
		var p_thick := 0.044
		var x_off := 0.78 + float(i) * (p_thick + 0.012)
		_add_cylinder(_plates_left, "PlateL_%d" % i, Vector3(-x_off, 0.0, 0.0), p_radius, p_thick, p_mat, Vector3(0.0, 0.0, 90.0))
		_add_cylinder(_plates_right, "PlateR_%d" % i, Vector3(x_off, 0.0, 0.0), p_radius, p_thick, p_mat, Vector3(0.0, 0.0, 90.0))


func trigger_lift_animation(duration_s: float = 1.6) -> void:
	var safe_dur := 1.6
	if not is_nan(duration_s) and not is_inf(duration_s):
		safe_dur = clampf(duration_s, 0.3, 6.0)
	lift_anim_active = true
	_lift_anim_elapsed = 0.0
	_lift_anim_duration = safe_dur


func _step_weightlifting_rig(dt: float) -> void:
	if _gym_rig == null or not is_instance_valid(_gym_rig):
		return

	if sim != null:
		var load_kg := float(sim.recreation.gym.get("barbell_load_kg", 60.0))
		_sync_barbell_plates(load_kg)

		var cur_reps := int(sim.recreation.gym.get("reps_completed", 0))
		if cur_reps > _last_seen_reps:
			_last_seen_reps = cur_reps
			trigger_lift_animation(1.6)
		elif cur_reps < _last_seen_reps:
			_last_seen_reps = cur_reps

		if not lift_anim_active:
			for rid in sim.robots.get_robot_ids():
				var r := sim.robots.get_robot(rid)
				if str(r.get("current_task", "")) == "weightlifting" and str(r.get("state", "")) == "working":
					trigger_lift_animation(1.8)
					break

	if lift_anim_active:
		_lift_anim_elapsed += dt
		if _lift_anim_elapsed >= _lift_anim_duration:
			lift_anim_active = false
			_lift_anim_elapsed = 0.0
			barbell_height_m = BARBELL_REST_Y
		else:
			var t := clampf(_lift_anim_elapsed / maxf(0.01, _lift_anim_duration), 0.0, 1.0)
			barbell_height_m = BARBELL_REST_Y + sin(t * PI) * BARBELL_LIFT_AMPLITUDE_M
	else:
		barbell_height_m = BARBELL_REST_Y

	if _barbell_assembly != null:
		_barbell_assembly.position.y = barbell_height_m

	_update_gym_label()


func _update_gym_label() -> void:
	if _gym_load_label == null or not is_instance_valid(_gym_load_label):
		return
	var load_kg := float(sim.recreation.gym.get("barbell_load_kg", 60.0)) if sim != null else 60.0
	var reps := int(sim.recreation.gym.get("reps_completed", 0)) if sim != null else 0
	var fat := float(sim.recreation.gym.get("player_fatigue_pct", 0.0)) if sim != null else 0.0
	var strain := bool(sim.recreation.gym.get("strain_warning_active", false)) if sim != null else false
	_gym_load_label.text = "BARBELL: %.0f kg (%d pairs)\nReps: %d | Fatigue: %.0f%%%s" % [
		load_kg,
		barbell_plate_pairs,
		reps,
		fat,
		" [STRAIN]" if strain else "",
	]


# ==============================================================================
# Unified Frame Step
# ==============================================================================

func step_activities(
	dt: float,
	player_pos: Vector3 = Vector3.ZERO,
	robot_visuals: Dictionary = {}
) -> Dictionary:
	var safe_dt := 0.0
	if not is_nan(dt) and not is_inf(dt) and dt > 0.0:
		safe_dt = minf(dt, 5.0)

	var animal_positions := _step_animals(safe_dt, player_pos, robot_visuals)
	var ball_state := _step_sports_ball(safe_dt, player_pos, robot_visuals)
	_step_weightlifting_rig(safe_dt)

	return {
		"ball_position": ball_state["position"],
		"ball_speed": float(ball_state["speed"]),
		"sport_mode": _current_sport_mode,
		"animal_positions": animal_positions,
		"barbell_plate_pairs": barbell_plate_pairs,
		"lift_anim_active": lift_anim_active,
		"barbell_height_m": barbell_height_m,
	}
