class_name PlayerController
extends CharacterBody3D

signal camera_mode_changed(mode: String)
signal interact_requested(interactable: Dictionary)
signal workbench_open_requested()
signal build_mode_toggle_requested()
signal chat_open_requested()
signal pause_toggle_requested()

const WALK_SPEED := 4.8
const SPRINT_SPEED := 7.6
const CLIMB_SPEED := 3.4
const JUMP_VELOCITY := 5.6
const GRAVITY := 14.5
const ACCEL_GROUND := 28.0
const ACCEL_AIR := 10.0

const COYOTE_TIME_S := 0.12
const JUMP_BUFFER_TIME_S := 0.12
const MANTLE_DURATION_S := 0.26
const INTERACT_RANGE_M := 3.4

const CAPSULE_RADIUS_M := 0.42
const CAPSULE_HEIGHT_M := 1.75

const THIRD_PERSON_SPRING_LENGTH := 3.6
const THIRD_PERSON_SHOULDER_OFFSET := Vector3(0.48, 0.10, 0.0)
const FIRST_PERSON_EYE_OFFSET := Vector3(0.0, 0.05, -0.05)
const MOUSE_SENSITIVITY := 0.0026

const COLLISION_LAYER_WORLD := 1
const COLLISION_LAYER_PLAYER := 2
const COLLISION_LAYER_ROBOT := 4
const COLLISION_LAYER_TRIGGER := 8

var camera_mode: String = "third_person"
var is_climbing: bool = false
var is_mantling: bool = false
var visual_asset_tier: String = "tier1"
var active_quality_tier: String = "medium"

var _gravity_scale: float = 1.0
var gravity_scale: float:
	get:
		return _gravity_scale
	set(value):
		set_gravity_scale(value)
var effective_gravity: float = GRAVITY

var _ui_captures_input: bool = false
var ui_captures_input: bool:
	get:
		return _ui_captures_input
	set(value):
		set_ui_captures_input(value)

var ui_input_captured: bool:
	get:
		return _ui_captures_input
	set(value):
		set_ui_captures_input(value)

var _camera_pivot: Node3D = null
var _spring_arm: SpringArm3D = null
var _camera: Camera3D = null
var _avatar_rig: Node3D = null
var _tier1_avatar: Node3D = null
var _tier0_avatar_parts: Array[Node3D] = []
var _interact_ray: RayCast3D = null
var _chest_ray: RayCast3D = null
var _head_ray: RayCast3D = null
var _down_ledge_ray: RayCast3D = null
var _ladder_detector: Area3D = null

var _pitch_rad: float = -0.14
var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _walk_bob_time: float = 0.0
var _prev_yaw_rad: float = 0.0
var _was_grounded: bool = true
var _land_squash: float = 0.0

var _active_ladder: Area3D = null
var _mantle_start_pos: Vector3 = Vector3.ZERO
var _mantle_target_pos: Vector3 = Vector3.ZERO
var _mantle_elapsed: float = 0.0

var _virtual_move_input: Vector2 = Vector2.ZERO
var _virtual_look_delta: Vector2 = Vector2.ZERO
var _virtual_sprint: bool = false
var _virtual_jump_queued: bool = false

var _grounded_override_enabled: bool = false
var _grounded_override_value: bool = false
var _rig_initialized: bool = false


func _init() -> void:
	collision_layer = COLLISION_LAYER_PLAYER
	collision_mask = COLLISION_LAYER_WORLD | COLLISION_LAYER_ROBOT
	floor_max_angle = deg_to_rad(46.0)
	floor_snap_length = 0.25


func _ready() -> void:
	_ensure_rig()
	_apply_camera_mode(true)


func ensure_initialized() -> void:
	_ensure_rig()
	_apply_camera_mode(true)


func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _ensure_rig() -> void:
	if _rig_initialized:
		return
	_rig_initialized = true

	# Collision capsule anchored with feet at local y = 0.0
	var col := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col == null:
		col = CollisionShape3D.new()
		col.name = "CollisionShape3D"
		var cap := CapsuleShape3D.new()
		cap.radius = CAPSULE_RADIUS_M
		cap.height = CAPSULE_HEIGHT_M
		col.shape = cap
		col.position = Vector3(0.0, CAPSULE_HEIGHT_M * 0.5, 0.0)
		add_child(col)

	# Stylized procedural third-person researcher avatar
	_avatar_rig = get_node_or_null("AvatarRig") as Node3D
	if _avatar_rig == null:
		_avatar_rig = _build_procedural_avatar()
		add_child(_avatar_rig)
	else:
		_collect_tier0_avatar_parts()
	_prev_yaw_rad = rotation.y
	set_visual_asset_tier(visual_asset_tier, null, active_quality_tier)

	# Fable-II over-the-shoulder SpringArm3D + 1st/3rd person Camera3D rig
	_camera_pivot = get_node_or_null("CameraPivot") as Node3D
	if _camera_pivot == null:
		_camera_pivot = Node3D.new()
		_camera_pivot.name = "CameraPivot"
		_camera_pivot.position = Vector3(0.0, 1.55, 0.0)
		add_child(_camera_pivot)
	_camera_pivot.rotation.x = _pitch_rad

	_spring_arm = _camera_pivot.get_node_or_null("SpringArm3D") as SpringArm3D
	if _spring_arm == null:
		_spring_arm = SpringArm3D.new()
		_spring_arm.name = "SpringArm3D"
		_spring_arm.position = THIRD_PERSON_SHOULDER_OFFSET
		_spring_arm.spring_length = THIRD_PERSON_SPRING_LENGTH
		_spring_arm.margin = 0.25
		_spring_arm.collision_mask = COLLISION_LAYER_WORLD
		_camera_pivot.add_child(_spring_arm)
	var self_rid := get_rid()
	if self_rid.is_valid():
		_spring_arm.add_excluded_object(self_rid)

	_camera = _spring_arm.get_node_or_null("Camera3D") as Camera3D
	if _camera == null:
		_camera = Camera3D.new()
		_camera.name = "Camera3D"
		_camera.fov = 68.0
		_camera.near = 0.08
		_camera.far = 250.0
		_spring_arm.add_child(_camera)

	# Interact raycast from eye level forward along camera direction
	_interact_ray = _camera_pivot.get_node_or_null("InteractRay") as RayCast3D
	if _interact_ray == null:
		_interact_ray = RayCast3D.new()
		_interact_ray.name = "InteractRay"
		_interact_ray.position = Vector3(0.0, 0.05, 0.0)
		_interact_ray.target_position = Vector3(0.0, 0.0, -INTERACT_RANGE_M)
		_interact_ray.collision_mask = COLLISION_LAYER_WORLD | COLLISION_LAYER_ROBOT | COLLISION_LAYER_TRIGGER
		_interact_ray.collide_with_areas = true
		_interact_ray.collide_with_bodies = true
		_interact_ray.exclude_parent = true
		_camera_pivot.add_child(_interact_ray)

	# Dual chest + head raycasts + downward ledge surface ray for mantling
	_chest_ray = get_node_or_null("ChestRay") as RayCast3D
	if _chest_ray == null:
		_chest_ray = RayCast3D.new()
		_chest_ray.name = "ChestRay"
		_chest_ray.position = Vector3(0.0, 1.05, 0.0)
		_chest_ray.target_position = Vector3(0.0, 0.0, -0.95)
		_chest_ray.collision_mask = COLLISION_LAYER_WORLD
		_chest_ray.exclude_parent = true
		add_child(_chest_ray)

	_head_ray = get_node_or_null("HeadRay") as RayCast3D
	if _head_ray == null:
		_head_ray = RayCast3D.new()
		_head_ray.name = "HeadRay"
		_head_ray.position = Vector3(0.0, 1.95, 0.0)
		_head_ray.target_position = Vector3(0.0, 0.0, -1.05)
		_head_ray.collision_mask = COLLISION_LAYER_WORLD
		_head_ray.exclude_parent = true
		add_child(_head_ray)

	_down_ledge_ray = get_node_or_null("DownLedgeRay") as RayCast3D
	if _down_ledge_ray == null:
		_down_ledge_ray = RayCast3D.new()
		_down_ledge_ray.name = "DownLedgeRay"
		_down_ledge_ray.position = Vector3(0.0, 2.25, -0.85)
		_down_ledge_ray.target_position = Vector3(0.0, -1.75, 0.0)
		_down_ledge_ray.collision_mask = COLLISION_LAYER_WORLD
		_down_ledge_ray.exclude_parent = true
		add_child(_down_ledge_ray)

	# Ladder overlap volume
	_ladder_detector = get_node_or_null("LadderDetector") as Area3D
	if _ladder_detector == null:
		_ladder_detector = Area3D.new()
		_ladder_detector.name = "LadderDetector"
		_ladder_detector.collision_layer = 0
		_ladder_detector.collision_mask = COLLISION_LAYER_TRIGGER
		_ladder_detector.monitoring = true
		_ladder_detector.monitorable = false
		var lad_cs := CollisionShape3D.new()
		var lad_cap := CapsuleShape3D.new()
		lad_cap.radius = 0.52
		lad_cap.height = 1.8
		lad_cs.shape = lad_cap
		lad_cs.position = Vector3(0.0, 0.9, 0.0)
		_ladder_detector.add_child(lad_cs)
		add_child(_ladder_detector)


func _build_procedural_avatar() -> Node3D:
	var rig := Node3D.new()
	rig.name = "AvatarRig"

	var jacket_mat := _make_avatar_mat(Color.html("#2f6e8a"), 0.55)
	var pants_mat := _make_avatar_mat(Color.html("#323a44"), 0.72)
	var skin_mat := _make_avatar_mat(Color.html("#d9b496"), 0.62)
	var visor_mat := _make_avatar_mat(Color.html("#1e2d3b"), 0.22)
	var pack_mat := _make_avatar_mat(Color.html("#d4882a"), 0.50)

	# Legs
	_add_avatar_part(rig, "Leg_L", Vector3(-0.12, 0.42, 0.0), Vector3(0.16, 0.84, 0.18), pants_mat)
	_add_avatar_part(rig, "Leg_R", Vector3(0.12, 0.42, 0.0), Vector3(0.16, 0.84, 0.18), pants_mat)
	# Torso lab jacket
	_add_avatar_part(rig, "Torso", Vector3(0.0, 1.12, 0.0), Vector3(0.42, 0.58, 0.24), jacket_mat)
	# Utility backpack
	_add_avatar_part(rig, "Backpack", Vector3(0.0, 1.14, 0.17), Vector3(0.28, 0.38, 0.14), pack_mat)
	# Arms
	_add_avatar_part(rig, "Arm_L", Vector3(-0.29, 1.08, 0.0), Vector3(0.12, 0.54, 0.13), jacket_mat)
	_add_avatar_part(rig, "Arm_R", Vector3(0.29, 1.08, 0.0), Vector3(0.12, 0.54, 0.13), jacket_mat)
	# Head + sleek AR glasses visor
	_add_avatar_part(rig, "Head", Vector3(0.0, 1.56, 0.0), Vector3(0.24, 0.26, 0.24), skin_mat)
	_add_avatar_part(rig, "Visor", Vector3(0.0, 1.58, -0.12), Vector3(0.22, 0.07, 0.04), visor_mat)

	_tier0_avatar_parts.clear()
	for ch in rig.get_children():
		if ch is MeshInstance3D:
			_tier0_avatar_parts.append(ch as Node3D)

	return rig


func _collect_tier0_avatar_parts() -> void:
	_tier0_avatar_parts.clear()
	if _avatar_rig == null:
		return
	for ch in _avatar_rig.get_children():
		if ch is MeshInstance3D and not bool(ch.get_meta("tier1_visual_root", false)):
			_tier0_avatar_parts.append(ch as Node3D)


func has_tier1_visual() -> bool:
	return (
		_tier1_avatar != null
		and is_instance_valid(_tier1_avatar)
		and not _tier1_avatar.is_queued_for_deletion()
		and _avatar_rig != null
		and _tier1_avatar.get_parent() == _avatar_rig
	)


func get_tier1_visual() -> Node3D:
	return _tier1_avatar if has_tier1_visual() else null


func apply_lod_quality_tier(quality_tier: String) -> int:
	active_quality_tier = AssetLibrary.normalize_quality_tier(quality_tier)
	if has_tier1_visual():
		return AssetLibrary.apply_lod_tier_to_subtree(_tier1_avatar, active_quality_tier)
	return 0


func set_visual_asset_tier(tier: String, lib: AssetLibrary = null, quality_tier: String = "") -> bool:
	_ensure_rig()
	visual_asset_tier = AssetLibrary.normalize_visual_tier(tier)
	if not quality_tier.is_empty():
		active_quality_tier = AssetLibrary.normalize_quality_tier(quality_tier)

	if visual_asset_tier == "tier0":
		_detach_tier1_avatar()
		_set_tier0_avatar_visible(true)
		return false

	if has_tier1_visual():
		AssetLibrary.apply_lod_tier_to_subtree(_tier1_avatar, active_quality_tier)
		_set_tier0_avatar_visible(false)
		return true

	_detach_tier1_avatar()
	var use_lib := lib if lib != null else AssetLibrary.new()
	var prev_lib_tier := use_lib.visual_asset_tier
	if AssetLibrary.normalize_visual_tier(prev_lib_tier) != "tier1":
		use_lib.set_visual_asset_tier("tier1")
	var vis := use_lib.instantiate_visual("researcher_avatar", Vector3(0.58, 1.75, 0.34), active_quality_tier)
	if lib != null and prev_lib_tier != use_lib.visual_asset_tier:
		use_lib.set_visual_asset_tier(prev_lib_tier)

	if vis != null and _avatar_rig != null:
		_avatar_rig.add_child(vis)
		_tier1_avatar = vis
		_set_tier0_avatar_visible(false)
		return true

	_set_tier0_avatar_visible(true)
	return false


func _detach_tier1_avatar() -> void:
	if _tier1_avatar != null and is_instance_valid(_tier1_avatar):
		if _tier1_avatar.get_parent() != null:
			_tier1_avatar.get_parent().remove_child(_tier1_avatar)
		_tier1_avatar.free()
	_tier1_avatar = null


func _set_tier0_avatar_visible(is_vis: bool) -> void:
	for part in _tier0_avatar_parts:
		if part != null and is_instance_valid(part):
			part.visible = is_vis


func _make_avatar_mat(col: Color, rough: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	# BoxMesh primitives do not emit ARRAY_COLOR; keep vertex_color_use_as_albedo = false for WebGL 2 safety.
	mat.vertex_color_use_as_albedo = false
	mat.albedo_color = col
	mat.roughness = rough
	return mat


func _add_avatar_part(parent: Node3D, part_name: String, pos: Vector3, size: Vector3, mat: StandardMaterial3D) -> void:
	var mi := MeshInstance3D.new()
	mi.name = part_name
	mi.position = pos
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	parent.add_child(mi)


func _safe_world_transform(node: Node3D) -> Transform3D:
	if node == null:
		return Transform3D.IDENTITY
	if node.is_inside_tree():
		return node.global_transform
	var chain: Array[Transform3D] = []
	var cur: Node = node
	while cur != null:
		if cur is Node3D:
			chain.append((cur as Node3D).transform)
		cur = cur.get_parent()
	var xf := Transform3D.IDENTITY
	for i in range(chain.size() - 1, -1, -1):
		xf = xf * chain[i]
	return xf


func _get_world_pos() -> Vector3:
	return _safe_world_transform(self).origin


func _set_world_pos(world_pos: Vector3) -> void:
	if is_inside_tree():
		global_position = world_pos
	else:
		var parent_n3 := get_parent() as Node3D
		if parent_n3 != null:
			position = _safe_world_transform(parent_n3).affine_inverse() * world_pos
		else:
			position = world_pos


func _get_group_nodes(group_name: StringName) -> Array[Node]:
	if is_inside_tree():
		var st := get_tree()
		if st != null:
			return st.get_nodes_in_group(group_name)
	# Fallback when running synchronously inside SceneTree._initialize() before root enters tree
	var top: Node = self
	while top.get_parent() != null:
		top = top.get_parent()
	var out: Array[Node] = []
	var stack: Array[Node] = [top]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur.is_in_group(group_name):
			out.append(cur)
		for ch in cur.get_children():
			stack.append(ch)
	return out


func get_camera() -> Camera3D:
	_ensure_rig()
	return _camera


func set_camera_pitch_deg(pitch_deg: float) -> float:
	_ensure_rig()
	var safe_deg := clampf(pitch_deg, -72.0, 75.0) if is_finite(pitch_deg) else -8.0
	_pitch_rad = deg_to_rad(safe_deg)
	if _camera_pivot != null:
		_camera_pivot.rotation.x = _pitch_rad
	return safe_deg


func is_avatar_visible() -> bool:
	_ensure_rig()
	return _avatar_rig != null and _avatar_rig.visible


func _get_active_viewport() -> Viewport:
	if is_inside_tree():
		return get_viewport()
	var cur: Node = get_parent()
	while cur != null:
		if cur is Viewport:
			return cur as Viewport
		cur = cur.get_parent()
	return null


func _release_mouse_capture_if_needed() -> void:
	if not _is_headless() and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _get_horizontal_forward() -> Vector3:
	var fwd := -_safe_world_transform(self).basis.z
	fwd.y = 0.0
	if fwd.length_squared() > 1e-6:
		return fwd.normalized()
	return Vector3.FORWARD


## Review Focus #5: UI hotkey isolation.
## When captured, PlayerController releases mouse capture, zeroes velocity,
## and completely ignores WASD, Space, V, B, E, T, P hotkeys.
func set_ui_captures_input(captured: bool) -> void:
	_ui_captures_input = captured
	if captured:
		velocity.x = 0.0
		velocity.z = 0.0
		if velocity.y > 0.0:
			velocity.y = 0.0
		_virtual_move_input = Vector2.ZERO
		_virtual_look_delta = Vector2.ZERO
		_virtual_sprint = false
		_virtual_jump_queued = false
		_jump_buffer_timer = 0.0
		_release_mouse_capture_if_needed()


func set_ui_input_captured(captured: bool) -> void:
	set_ui_captures_input(captured)


func is_ui_input_captured() -> bool:
	if _ui_captures_input:
		return true
	var vp := _get_active_viewport()
	if vp != null:
		var focus_owner := vp.gui_get_focus_owner()
		if focus_owner is LineEdit or focus_owner is TextEdit or focus_owner is CodeEdit:
			return true
	return false


func toggle_camera_mode() -> String:
	_ensure_rig()
	camera_mode = "first_person" if camera_mode == "third_person" else "third_person"
	_apply_camera_mode(false)
	camera_mode_changed.emit(camera_mode)
	return camera_mode


func set_gravity_scale(scale: float) -> float:
	if is_nan(scale) or is_inf(scale):
		return _gravity_scale
	_gravity_scale = clampf(scale, 0.15, 2.0)
	effective_gravity = GRAVITY * _gravity_scale
	return _gravity_scale


func set_camera_mode(mode: String, instant: bool = true) -> String:
	_ensure_rig()
	var target := "first_person" if mode == "first_person" else "third_person"
	if target != camera_mode:
		camera_mode = target
		_apply_camera_mode(instant)
		camera_mode_changed.emit(camera_mode)
	elif instant:
		_apply_camera_mode(true)
	return camera_mode


func _apply_camera_mode(instant: bool) -> void:
	if _avatar_rig != null:
		_avatar_rig.visible = (camera_mode == "third_person")
	if _camera != null:
		_camera.fov = 68.0 if camera_mode == "third_person" else 75.0
	if instant and _spring_arm != null:
		if camera_mode == "third_person":
			_spring_arm.spring_length = THIRD_PERSON_SPRING_LENGTH
			_spring_arm.position = THIRD_PERSON_SHOULDER_OFFSET
		else:
			_spring_arm.spring_length = 0.0
			_spring_arm.position = FIRST_PERSON_EYE_OFFSET


func apply_nudge(delta: Vector3) -> void:
	if is_nan(delta.x) or is_nan(delta.y) or is_nan(delta.z) or is_inf(delta.x) or is_inf(delta.y) or is_inf(delta.z):
		return
	if delta.length_squared() <= 1e-10:
		return
	if is_inside_tree() and Engine.is_in_physics_frame():
		move_and_collide(delta)
	else:
		_set_world_pos(_get_world_pos() + delta)


func set_virtual_move_input(vec: Vector2) -> void:
	if is_nan(vec.x) or is_nan(vec.y):
		_virtual_move_input = Vector2.ZERO
		return
	_virtual_move_input = vec.limit_length(1.0)


func set_virtual_look_delta(delta: Vector2) -> void:
	if is_nan(delta.x) or is_nan(delta.y):
		return
	_virtual_look_delta += delta


func set_virtual_sprint(active: bool) -> void:
	_virtual_sprint = active


func trigger_virtual_jump() -> void:
	if is_ui_input_captured():
		return
	_virtual_jump_queued = true


func trigger_virtual_interact() -> bool:
	if is_ui_input_captured():
		return false
	var focused := get_focused_interactable()
	if not focused.is_empty():
		interact_requested.emit(focused)
		return true
	return false


func trigger_virtual_workbench() -> bool:
	if is_ui_input_captured():
		return false
	workbench_open_requested.emit()
	return true


func get_virtual_input_state() -> Dictionary:
	return {
		"move": _virtual_move_input,
		"look_delta": _virtual_look_delta,
		"sprint": _virtual_sprint,
		"jump_queued": _virtual_jump_queued,
	}


func set_grounded_override(grounded: bool) -> void:
	_grounded_override_enabled = true
	_grounded_override_value = grounded


func clear_grounded_override() -> void:
	_grounded_override_enabled = false


func is_grounded() -> bool:
	if _grounded_override_enabled:
		return _grounded_override_value
	return is_on_floor()


func look_at_horizontal(world_target: Vector3) -> void:
	var diff := world_target - _get_world_pos()
	diff.y = 0.0
	if diff.length_squared() > 1e-6:
		rotation.y = atan2(-diff.x, -diff.z)


func _unhandled_input(event: InputEvent) -> void:
	if handle_hotkey_event(event):
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()


func handle_hotkey_event(event: InputEvent) -> bool:
	if event == null:
		return false
	if is_ui_input_captured():
		_release_mouse_capture_if_needed()
		return false

	if event is InputEventMouseMotion and not _is_headless():
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			var mm := event as InputEventMouseMotion
			_apply_look_delta(Vector2(-mm.relative.x * MOUSE_SENSITIVITY, -mm.relative.y * MOUSE_SENSITIVITY))
			return true
		return false

	if event is InputEventMouseButton and not _is_headless():
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
				Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
			else:
				Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
			return true
		return false

	if event.is_action_pressed("toggle_camera"):
		toggle_camera_mode()
		return true
	if event.is_action_pressed("toggle_build"):
		build_mode_toggle_requested.emit()
		return true
	if event.is_action_pressed("open_chat"):
		chat_open_requested.emit()
		return true
	if event.is_action_pressed("toggle_pause"):
		pause_toggle_requested.emit()
		return true
	if event.is_action_pressed("interact"):
		var focused := get_focused_interactable()
		if not focused.is_empty():
			interact_requested.emit(focused)
		return true
	if event is InputEventKey:
		var ke := event as InputEventKey
		if (
			ke.pressed
			and not ke.echo
			and not ke.ctrl_pressed
			and not ke.alt_pressed
			and not ke.meta_pressed
			and (ke.physical_keycode == KEY_F or ke.keycode == KEY_F)
		):
			workbench_open_requested.emit()
			return true
	if event.is_action_pressed("jump"):
		_jump_buffer_timer = JUMP_BUFFER_TIME_S
		return true

	return false


func _apply_look_delta(delta: Vector2) -> void:
	rotation.y += delta.x
	_pitch_rad = clampf(_pitch_rad + delta.y, deg_to_rad(-72.0), deg_to_rad(75.0))
	if _camera_pivot != null:
		_camera_pivot.rotation.x = _pitch_rad


func _process(delta: float) -> void:
	_ensure_rig()
	if _spring_arm != null:
		var target_len := THIRD_PERSON_SPRING_LENGTH if camera_mode == "third_person" else 0.0
		var target_off := THIRD_PERSON_SHOULDER_OFFSET if camera_mode == "third_person" else FIRST_PERSON_EYE_OFFSET
		var alpha := clampf(delta * 12.0, 0.0, 1.0)
		_spring_arm.spring_length = lerpf(_spring_arm.spring_length, target_len, alpha)
		_spring_arm.position = _spring_arm.position.lerp(target_off, alpha)

	# Subtle procedural motion on 3rd-person avatar (stride bob, sprint lean, turn bank, jump/land, climb sway)
	if _avatar_rig != null and _avatar_rig.visible:
		var horiz_speed := Vector2(velocity.x, velocity.z).length()
		var grounded := is_grounded()
		if grounded and not _was_grounded and not is_climbing and not is_mantling:
			_land_squash = 0.08
		_was_grounded = grounded
		_land_squash = lerpf(_land_squash, 0.0, clampf(delta * 12.0, 0.0, 1.0))

		var yaw_delta := wrapf(rotation.y - _prev_yaw_rad, -PI, PI)
		var turn_rate := yaw_delta / maxf(delta, 0.008)
		_prev_yaw_rad = rotation.y

		var target_bob_y := 0.0
		var target_pitch := 0.0
		var target_roll := 0.0
		if is_climbing:
			_walk_bob_time += delta * (2.2 + absf(velocity.y) * 2.4)
			target_bob_y = absf(sin(_walk_bob_time)) * 0.025
			target_pitch = -0.06
			target_roll = sin(_walk_bob_time) * 0.055
		elif not grounded and not is_mantling:
			target_bob_y = 0.03
			target_pitch = clampf(-velocity.y * 0.015, -0.09, 0.09)
			target_roll = clampf(turn_rate * 0.03, -0.06, 0.06)
		elif horiz_speed > 0.35 and not is_mantling:
			_walk_bob_time += delta * horiz_speed * 2.2
			target_bob_y = absf(sin(_walk_bob_time)) * (0.052 if horiz_speed > 5.8 else 0.040)
			target_pitch = -clampf((horiz_speed - 1.5) * 0.022, 0.0, 0.14)
			target_roll = clampf(turn_rate * 0.05, -0.10, 0.10) + sin(_walk_bob_time) * 0.028

		var anim_alpha := clampf(delta * 10.0, 0.0, 1.0)
		_avatar_rig.position.y = lerpf(_avatar_rig.position.y, target_bob_y, anim_alpha)
		if has_tier1_visual():
			_tier1_avatar.rotation.x = lerpf(_tier1_avatar.rotation.x, target_pitch, anim_alpha)
			_tier1_avatar.rotation.z = lerpf(_tier1_avatar.rotation.z, target_roll, anim_alpha)
			var sq_xz := 1.0 + _land_squash * 0.5
			var sq_y := 1.0 - _land_squash
			_tier1_avatar.scale = Vector3(sq_xz, sq_y, sq_xz)
	else:
		_prev_yaw_rad = rotation.y


func _physics_process(delta: float) -> void:
	step_controller(delta, {})


func _read_live_input() -> Dictionary:
	var move_x := 0.0
	var move_y := 0.0
	if InputMap.has_action("move_right") and Input.is_action_pressed("move_right"):
		move_x += 1.0
	if InputMap.has_action("move_left") and Input.is_action_pressed("move_left"):
		move_x -= 1.0
	if InputMap.has_action("move_forward") and Input.is_action_pressed("move_forward"):
		move_y += 1.0
	if InputMap.has_action("move_back") and Input.is_action_pressed("move_back"):
		move_y -= 1.0

	var move := Vector2(move_x, move_y) + _virtual_move_input
	if move.length() > 1.0:
		move = move.normalized()

	var sprint_held := _virtual_sprint or (InputMap.has_action("sprint") and Input.is_action_pressed("sprint"))
	var jump_just := _virtual_jump_queued or (InputMap.has_action("jump") and Input.is_action_just_pressed("jump"))
	_virtual_jump_queued = false

	return {
		"move": move,
		"sprint": sprint_held,
		"jump_just_pressed": jump_just,
	}


func step_controller(dt: float, manual_input: Dictionary = {}) -> void:
	_ensure_rig()
	if dt <= 0.0 or is_nan(dt) or is_inf(dt):
		return

	if is_ui_input_captured():
		_release_mouse_capture_if_needed()
		velocity.x = 0.0
		velocity.z = 0.0
		if velocity.y > 0.0:
			velocity.y = 0.0
		_jump_buffer_timer = 0.0
		_virtual_look_delta = Vector2.ZERO
		_virtual_jump_queued = false
		return

	# Consume virtual look delta (mobile touch drag)
	if _virtual_look_delta.length_squared() > 1e-10:
		_apply_look_delta(_virtual_look_delta)
		_virtual_look_delta = Vector2.ZERO

	var inp: Dictionary = manual_input if not manual_input.is_empty() else _read_live_input()
	var move: Vector2 = inp.get("move", Vector2.ZERO)
	var sprint_held: bool = bool(inp.get("sprint", false))
	var jump_just: bool = bool(inp.get("jump_just_pressed", false))

	if jump_just:
		_jump_buffer_timer = JUMP_BUFFER_TIME_S
	else:
		_jump_buffer_timer = maxf(0.0, _jump_buffer_timer - dt)

	# 1) Active ledge mantle animation
	if is_mantling:
		_step_mantle(dt)
		return

	# 2) Ladder engagement & climbing
	if is_climbing:
		_step_climbing(dt, move, jump_just)
		return

	var grounded := is_grounded()
	var nearby_ladder := _find_overlapping_ladder(move.y < -0.15)
	if nearby_ladder != null:
		var my_pos := _get_world_pos()
		var lad_normal: Vector3 = nearby_ladder.get_meta("ladder_normal", Vector3.BACK)
		var top_y := float(nearby_ladder.get_meta("ladder_top_y", 0.0))
		var near_top := absf(my_pos.y - top_y) <= 0.65
		var facing_ladder := _get_horizontal_forward().dot(-lad_normal) > 0.30
		var wants_climb_up := (move.y > 0.15) and ((not grounded) or facing_ladder)
		var wants_climb_down := (move.y < -0.15) and ((not grounded) or near_top)
		if wants_climb_up or wants_climb_down:
			is_climbing = true
			_active_ladder = nearby_ladder
			velocity = Vector3.ZERO
			# When stepping onto a ladder from its top landing to descend, immediately align into
			# the clear vertical climb column just below the lip so the capsule never snags the rim.
			if wants_climb_down and near_top:
				var col_xz: Vector2 = nearby_ladder.get_meta("ladder_climb_column", Vector2(my_pos.x, my_pos.z))
				_set_world_pos(Vector3(col_xz.x, minf(my_pos.y, top_y - 0.22), col_xz.y))
			_step_climbing(dt, move, false)
			return

	# 3) Coyote time & jump / mantle trigger
	if grounded:
		_coyote_timer = COYOTE_TIME_S
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - dt)

	if _jump_buffer_timer > 0.0:
		if not grounded and can_mantle():
			_jump_buffer_timer = 0.0
			try_mantle()
			return
		if _coyote_timer > 0.0:
			velocity.y = JUMP_VELOCITY
			_coyote_timer = 0.0
			_jump_buffer_timer = 0.0
			grounded = false
		elif can_mantle():
			_jump_buffer_timer = 0.0
			try_mantle()
			return

	# 4) Horizontal movement relative to player yaw (-Z forward, +X right)
	var world_xf := _safe_world_transform(self)
	var forward := -world_xf.basis.z
	forward.y = 0.0
	if forward.length_squared() > 1e-6:
		forward = forward.normalized()
	else:
		forward = Vector3.FORWARD
	var right := world_xf.basis.x
	right.y = 0.0
	if right.length_squared() > 1e-6:
		right = right.normalized()
	else:
		right = Vector3.RIGHT

	var wish_dir := (right * move.x + forward * move.y)
	if wish_dir.length() > 1.0:
		wish_dir = wish_dir.normalized()

	var target_speed := SPRINT_SPEED if sprint_held else WALK_SPEED
	var target_vel := wish_dir * target_speed
	var accel := ACCEL_GROUND if grounded else ACCEL_AIR
	var blend := clampf(accel * dt, 0.0, 1.0)
	velocity.x = lerpf(velocity.x, target_vel.x, blend)
	velocity.z = lerpf(velocity.z, target_vel.z, blend)

	if not grounded:
		velocity.y -= effective_gravity * dt
	elif velocity.y < 0.0:
		velocity.y = 0.0

	if is_inside_tree() and Engine.is_in_physics_frame():
		move_and_slide()
	else:
		_set_world_pos(_get_world_pos() + velocity * dt)


func _step_climbing(dt: float, move: Vector2, jump_just: bool) -> void:
	if _active_ladder == null or not is_instance_valid(_active_ladder):
		is_climbing = false
		_active_ladder = null
		return

	if jump_just:
		var normal: Vector3 = _active_ladder.get_meta("ladder_normal", Vector3.BACK)
		velocity = normal * 2.5 + Vector3(0.0, JUMP_VELOCITY * 0.65, 0.0)
		is_climbing = false
		_active_ladder = null
		return

	var climb_input := move.y
	var start_pos := _get_world_pos()
	var col_xz: Vector2 = _active_ladder.get_meta("ladder_climb_column", Vector2(start_pos.x, start_pos.z))
	var pull_rate := minf(14.0, 1.0 / maxf(dt, 0.001))
	var vx := (col_xz.x - start_pos.x) * pull_rate
	var vz := (col_xz.y - start_pos.z) * pull_rate
	velocity = Vector3(vx, climb_input * CLIMB_SPEED, vz)
	if is_inside_tree() and Engine.is_in_physics_frame():
		move_and_slide()
	else:
		var blend := clampf(dt * 14.0, 0.0, 1.0)
		_set_world_pos(Vector3(
			lerpf(start_pos.x, col_xz.x, blend),
			start_pos.y + climb_input * CLIMB_SPEED * dt,
			lerpf(start_pos.z, col_xz.y, blend)
		))

	var cur_pos := _get_world_pos()
	var top_y := float(_active_ladder.get_meta("ladder_top_y", 0.0))
	var bot_y := float(_active_ladder.get_meta("ladder_bottom_y", -8.0))
	if climb_input > 0.0 and cur_pos.y >= top_y - 0.15:
		var top_exit: Vector3 = _active_ladder.get_meta(
			"ladder_top_exit",
			Vector3(cur_pos.x, top_y + 0.05, cur_pos.z)
		)
		_set_world_pos(top_exit)
		velocity = Vector3.ZERO
		is_climbing = false
		_active_ladder = null
	elif climb_input < 0.0 and cur_pos.y <= bot_y + 0.08:
		var bot_exit: Vector3 = _active_ladder.get_meta(
			"ladder_bottom_exit",
			Vector3(cur_pos.x, bot_y, cur_pos.z)
		)
		_set_world_pos(bot_exit)
		velocity = Vector3.ZERO
		is_climbing = false
		_active_ladder = null


func _find_overlapping_ladder(allow_top_entry: bool = false) -> Area3D:
	if _ladder_detector != null and is_inside_tree() and Engine.is_in_physics_frame():
		for area in _ladder_detector.get_overlapping_areas():
			if area is Area3D and area.is_in_group("ladder"):
				return area as Area3D

	var my_pos := _get_world_pos()
	var probe := my_pos + Vector3(0.0, 0.9, 0.0)
	var best: Area3D = null
	var best_d := INF
	for node in _get_group_nodes(&"ladder"):
		if not (node is Area3D):
			continue
		var area := node as Area3D
		var half: Vector3 = area.get_meta("ladder_half_extents", Vector3(0.45, 2.0, 0.45))
		var area_pos := _safe_world_transform(area).origin
		var diff := probe - area_pos
		if absf(diff.x) <= half.x and absf(diff.y) <= half.y and absf(diff.z) <= half.z:
			var d := Vector2(diff.x, diff.z).length()
			if d < best_d:
				best_d = d
				best = area
		elif allow_top_entry:
			var top_y := float(area.get_meta("ladder_top_y", 0.0))
			if absf(my_pos.y - top_y) <= 0.65:
				var top_exit: Vector3 = area.get_meta("ladder_top_exit", Vector3(area_pos.x, top_y, area_pos.z))
				var col_xz: Vector2 = area.get_meta("ladder_climb_column", Vector2(area_pos.x, area_pos.z))
				var d_exit := Vector2(my_pos.x - top_exit.x, my_pos.z - top_exit.z).length()
				var d_col := Vector2(my_pos.x - col_xz.x, my_pos.z - col_xz.y).length()
				var d_top := minf(d_exit, d_col)
				if d_top <= 1.45 and d_top < best_d:
					best_d = d_top
					best = area
	return best


func find_mantle_target() -> Dictionary:
	_ensure_rig()
	var my_pos := _get_world_pos()

	# 1) Dual chest + head raycast probe when inside live physics frame
	if is_inside_tree() and Engine.is_in_physics_frame() and _chest_ray != null and _head_ray != null and _down_ledge_ray != null:
		_chest_ray.force_raycast_update()
		_head_ray.force_raycast_update()
		_down_ledge_ray.force_raycast_update()
		if _chest_ray.is_colliding() and not _head_ray.is_colliding() and _down_ledge_ray.is_colliding():
			var hit_pt := _down_ledge_ray.get_collision_point()
			var dy := hit_pt.y - my_pos.y
			if dy >= 0.50 and dy <= 2.30:
				return {
					"ok": true,
					"target_pos": hit_pt + Vector3(0.0, 0.04, 0.0),
				}

	# 2) Tagged "mantle_ledge" geometry check (reliable across both live play & headless stepping)
	var fwd := -_safe_world_transform(self).basis.z
	fwd.y = 0.0
	if fwd.length_squared() > 1e-6:
		fwd = fwd.normalized()
	else:
		fwd = Vector3.FORWARD

	var best_target := Vector3.ZERO
	var best_dist := INF
	var found := false

	for node in _get_group_nodes(&"mantle_ledge"):
		if not (node is Node3D):
			continue
		var n3 := node as Node3D
		var center := _safe_world_transform(n3).origin
		var size: Vector3 = n3.get_meta("ledge_size", Vector3(1.2, 1.1, 1.2))
		var top_y := float(n3.get_meta("ledge_top_y", center.y + size.y * 0.5))
		var dy := top_y - my_pos.y
		if dy < 0.45 or dy > 2.35:
			continue

		var dx := maxf(0.0, absf(my_pos.x - center.x) - size.x * 0.5)
		var dz := maxf(0.0, absf(my_pos.z - center.z) - size.z * 0.5)
		var edge_dist := sqrt(dx * dx + dz * dz)
		if edge_dist > 1.35:
			continue

		var to_ledge := Vector3(center.x - my_pos.x, 0.0, center.z - my_pos.z)
		if to_ledge.length_squared() > 1e-6:
			if to_ledge.normalized().dot(fwd) < 0.25:
				continue

		if edge_dist < best_dist:
			best_dist = edge_dist
			best_target = n3.get_meta("ledge_stand_pos", Vector3(center.x, top_y + 0.03, center.z))
			found = true

	if found:
		return {"ok": true, "target_pos": best_target}
	return {"ok": false}


func can_mantle() -> bool:
	return bool(find_mantle_target().get("ok", false))


func try_mantle() -> bool:
	if is_ui_input_captured() or is_mantling or is_climbing:
		return false
	var target := find_mantle_target()
	if not bool(target.get("ok", false)):
		return false
	is_mantling = true
	_mantle_start_pos = _get_world_pos()
	_mantle_target_pos = target["target_pos"]
	_mantle_elapsed = 0.0
	velocity = Vector3.ZERO
	return true


func _step_mantle(dt: float) -> void:
	_mantle_elapsed += dt
	var t := clampf(_mantle_elapsed / MANTLE_DURATION_S, 0.0, 1.0)
	var ease_y := 1.0 - pow(1.0 - t, 2.0)
	var ease_xz := t * t
	_set_world_pos(Vector3(
		lerpf(_mantle_start_pos.x, _mantle_target_pos.x, ease_xz),
		lerpf(_mantle_start_pos.y, _mantle_target_pos.y, ease_y),
		lerpf(_mantle_start_pos.z, _mantle_target_pos.z, ease_xz)
	))
	if t >= 1.0:
		_set_world_pos(_mantle_target_pos)
		velocity = Vector3.ZERO
		is_mantling = false


func get_focused_interactable() -> Dictionary:
	_ensure_rig()

	# 1) Direct camera raycast hit when in live physics frame
	if _interact_ray != null and is_inside_tree() and Engine.is_in_physics_frame():
		_interact_ray.force_raycast_update()
		if _interact_ray.is_colliding():
			var collider := _interact_ray.get_collider()
			var resolved := _extract_interactable_dict(collider as Node)
			if not resolved.is_empty():
				return resolved

	# 2) Proximity + forward-cone search across tagged "interactable" nodes
	var eye_pos := _get_world_pos() + Vector3(0.0, 1.2, 0.0)
	var look_fwd := -_safe_world_transform(self).basis.z
	look_fwd.y = 0.0
	if look_fwd.length_squared() > 1e-6:
		look_fwd = look_fwd.normalized()
	else:
		look_fwd = Vector3.FORWARD

	var best_score := -INF
	var best_dict: Dictionary = {}

	for node in _get_group_nodes(&"interactable"):
		if not (node is Node3D):
			continue
		var n3 := node as Node3D
		var target_pos := _safe_world_transform(n3).origin
		var dy := absf(target_pos.y - eye_pos.y)
		if dy > 2.4:
			continue
		var dist := eye_pos.distance_to(target_pos)
		if dist > INTERACT_RANGE_M:
			continue
		var horiz := Vector3(target_pos.x - eye_pos.x, 0.0, target_pos.z - eye_pos.z)
		var align := 1.0
		if horiz.length_squared() > 1e-4:
			align = horiz.normalized().dot(look_fwd)
		if align < -0.25 and dist > 1.5:
			continue
		var score := align * 2.0 - dist
		if score > best_score:
			var info := _extract_interactable_dict(n3)
			if not info.is_empty():
				best_score = score
				best_dict = info

	return best_dict


func _extract_interactable_dict(node: Node) -> Dictionary:
	var cur := node
	while cur != null:
		if cur.is_in_group("interactable") or cur.has_meta("interactable_id"):
			var inter_id := str(cur.get_meta("interactable_id", cur.name))
			var kind := str(cur.get_meta("interactable_kind", "interactable"))
			var label := str(cur.get_meta("interactable_label", inter_id))
			var prompt := str(cur.get_meta("interactable_prompt", "[E] Interact with %s" % label))
			var zone := str(cur.get_meta("interactable_zone", ""))
			var pos := _safe_world_transform(cur as Node3D).origin if cur is Node3D else Vector3.ZERO
			return {
				"id": inter_id,
				"kind": kind,
				"label": label,
				"prompt": prompt,
				"zone": zone,
				"position": pos,
				"node": cur,
			}
		cur = cur.get_parent()
	return {}
