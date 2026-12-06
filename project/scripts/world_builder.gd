class_name WorldBuilder
extends Node3D

const ASSETS_MANIFEST_PATH := "res://data/assets-manifest.json"
const UNDERGROUND_Y := -8.0
const ROOM_HEIGHT_M := 4.2
const ATRIUM_HEIGHT_M := 6.4
const SURFACE_Y := 0.0
const WALL_THICKNESS := 0.35

const COLLISION_LAYER_WORLD := 1
const COLLISION_LAYER_TRIGGER := 8
const NAV_SOURCE_GROUP := &"nav_source"

const BIOME_PBR_TEXTURE_MAP := {
	"earth_underground_fl": "florida_grass_soil",
	"lunar_south_pole": "lunar_regolith",
	"martian_lava_tube": "mars_regolith",
	"orbital_spin_ring": "orbital_hull_deck",
}

const ZONE_BOUNDS_UNDERGROUND := {
	"central_atrium": {"min": Vector2(-9.0, -8.5), "max": Vector2(9.0, 9.5)},
	"grow_room": {"min": Vector2(-23.0, -6.5), "max": Vector2(-9.0, 6.5)},
	"robot_workshop": {"min": Vector2(9.0, -6.5), "max": Vector2(23.0, 6.5)},
	"drone_lab": {"min": Vector2(10.0, -17.5), "max": Vector2(22.0, -6.5)},
	"bio_wing": {"min": Vector2(-9.0, -21.5), "max": Vector2(9.0, -8.5)},
	"kitchen": {"min": Vector2(-21.0, 7.0), "max": Vector2(-9.0, 17.0)},
	"satellite_desk": {"min": Vector2(-7.2, 9.5), "max": Vector2(7.2, 17.5)},
	"utility_core": {"min": Vector2(9.0, 7.0), "max": Vector2(21.0, 17.0)},
}

@export var auto_build_on_ready: bool = true

var world_environment: WorldEnvironment = null
var sun_light: DirectionalLight3D = null
var grow_led_material: StandardMaterial3D = null
var plant_canopy_material: StandardMaterial3D = null
var hazard_beacon_materials: Dictionary = {}
var bio_bench_materials: Dictionary = {}
var kitchen_fridge_material: StandardMaterial3D = null

var active_biome_id: String = BiomeConfig.DEFAULT_BIOME_ID
var fission_status_material: StandardMaterial3D = null
var radiator_panel_material: StandardMaterial3D = null
var offworld_surface_rig: Node3D = null
var radiator_wings_node: Node3D = null

var asset_library: AssetLibrary = AssetLibrary.new()
var visual_asset_tier: String = "tier1"
var tier1_visual_instance_count: int = 0
var active_quality_tier: String = "medium"

var _is_built: bool = false
var _manifest_assets: Dictionary = {}
var _material_cache: Dictionary = {}
var _mesh_cache: Dictionary = {}
var _tier1_slots: Array[Dictionary] = []

var _underground_root: Node3D = null
var _surface_root: Node3D = null
var _grow_room_root: Node3D = null
var _dynamic_buildables_root: Node3D = null
var _external_dynamic_root: Node3D = null

var _ug_floor_material: StandardMaterial3D = null
var _ug_wall_material: StandardMaterial3D = null
var _ug_ceiling_material: StandardMaterial3D = null
var _surface_ground_material: StandardMaterial3D = null
var _surface_title_label: Label3D = null
var _hatch_house_sign_label: Label3D = null
var _earth_foliage_nodes: Array[Node3D] = []
var _offworld_beacon_material: StandardMaterial3D = null
var _active_biome_cfg: Dictionary = {}

var _zone_anchors: Dictionary = {}
var _interactables: Array[Dictionary] = []
var _ladders: Array[Area3D] = []
var _mantle_ledges: Array[Node3D] = []
var _multimeshes: Array[MultiMeshInstance3D] = []
var _detail_prop_nodes: Array[Node3D] = []
var _hazard_beacon_nodes: Array[MeshInstance3D] = []
var _dynamic_nodes: Dictionary = {}


func _ready() -> void:
	if auto_build_on_ready and not _is_built:
		build_initial_campus(null)


func set_dynamic_buildables_root(root_node: Node3D) -> void:
	_external_dynamic_root = root_node
	if _external_dynamic_root != null:
		_dynamic_buildables_root = _external_dynamic_root


func get_underground_root() -> Node3D:
	return _underground_root


func get_surface_root() -> Node3D:
	return _surface_root


func get_grow_room_root() -> Node3D:
	return _grow_room_root


func get_dynamic_buildables_root() -> Node3D:
	return _dynamic_buildables_root


func get_world_environment() -> WorldEnvironment:
	return world_environment


func get_sun_light() -> DirectionalLight3D:
	return sun_light


func get_surface_ground_material() -> StandardMaterial3D:
	return _surface_ground_material


func get_ug_floor_material() -> StandardMaterial3D:
	return _ug_floor_material


func get_ug_wall_material() -> StandardMaterial3D:
	return _ug_wall_material


func get_ug_ceiling_material() -> StandardMaterial3D:
	return _ug_ceiling_material


func get_pbr_texture_sets_applied() -> int:
	if asset_library == null:
		return 0
	return asset_library.get_pbr_texture_sets_applied()


func get_surface_title_label() -> Label3D:
	return _surface_title_label


func get_earth_foliage_nodes() -> Array[Node3D]:
	return _earth_foliage_nodes.duplicate()


func get_spawn_position() -> Vector3:
	return Vector3(0.0, -7.9, 2.0)


static func get_node_world_transform(node: Node3D) -> Transform3D:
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


func get_zone_anchor(zone_id: String) -> Node3D:
	if _zone_anchors.has(zone_id):
		return _zone_anchors[zone_id] as Node3D
	return null


func get_zone_anchors() -> Dictionary:
	return _zone_anchors.duplicate()


func get_interactables() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry in _interactables:
		out.append(entry.duplicate(true))
	return out


func get_ladders() -> Array[Area3D]:
	return _ladders.duplicate()


func get_mantle_ledges() -> Array[Node3D]:
	return _mantle_ledges.duplicate()


func get_multimeshes() -> Array[MultiMeshInstance3D]:
	return _multimeshes.duplicate()


func get_detail_prop_nodes() -> Array[Node3D]:
	return _detail_prop_nodes.duplicate()


func get_hazard_beacon_nodes() -> Array[MeshInstance3D]:
	return _hazard_beacon_nodes.duplicate()


func get_dynamic_buildable_node(instance_id: String) -> Node3D:
	if _dynamic_nodes.has(instance_id):
		return _dynamic_nodes[instance_id] as Node3D
	return null


func get_zone_for_position(pos: Vector3) -> String:
	var best_zone := "central_atrium" if pos.y < -3.0 else "surface_yard"
	var best_dist := INF
	for zid in RobotFleetSim.ZONE_WAYPOINTS.keys():
		var wp: Vector3 = RobotFleetSim.ZONE_WAYPOINTS[zid]
		var same_level := (pos.y < -3.0 and wp.y < -3.0) or (pos.y >= -3.0 and wp.y >= -3.0)
		if not same_level:
			continue
		var d := pos.distance_to(wp)
		if d < best_dist:
			best_dist = d
			best_zone = str(zid)
	return best_zone


func build_initial_campus(layout: CampusLayoutModel = null) -> void:
	_clear_built_world()
	visual_asset_tier = AssetLibrary.normalize_visual_tier(visual_asset_tier)
	active_quality_tier = AssetLibrary.normalize_quality_tier(active_quality_tier)
	if asset_library == null:
		asset_library = AssetLibrary.new()
	asset_library.set_visual_asset_tier(visual_asset_tier)
	_load_assets_manifest()
	_init_shared_vfx_materials()

	_setup_lighting_and_environment()

	_underground_root = Node3D.new()
	_underground_root.name = "UndergroundCampus"
	add_child(_underground_root)

	_surface_root = Node3D.new()
	_surface_root.name = "SurfaceParcel"
	add_child(_surface_root)

	if _external_dynamic_root != null and is_instance_valid(_external_dynamic_root):
		_dynamic_buildables_root = _external_dynamic_root
	else:
		_dynamic_buildables_root = Node3D.new()
		_dynamic_buildables_root.name = "DynamicBuildables"
		add_child(_dynamic_buildables_root)

	_build_zone_anchors()
	_build_underground_campus()
	_build_surface_parcel()
	_build_vertical_access_shaft()
	_build_hazard_beacons()
	_recount_tier1_visuals()
	apply_biome_visuals(active_biome_id)

	_is_built = true

	if layout != null:
		sync_dynamic_buildables(layout)


func apply_lod_quality_tier(quality_tier: String) -> int:
	active_quality_tier = AssetLibrary.normalize_quality_tier(quality_tier)
	var updated := AssetLibrary.apply_lod_tier_to_subtree(self, active_quality_tier)
	if (
		_dynamic_buildables_root != null
		and is_instance_valid(_dynamic_buildables_root)
		and _dynamic_buildables_root != self
		and not is_ancestor_of(_dynamic_buildables_root)
	):
		updated += AssetLibrary.apply_lod_tier_to_subtree(_dynamic_buildables_root, active_quality_tier)
	var biome_cfg := _active_biome_cfg if not _active_biome_cfg.is_empty() else BiomeConfig.get_biome(active_biome_id)
	if bool(biome_cfg.get("pressurized_habitat", false)):
		for foliage in _earth_foliage_nodes:
			if _is_live_node3d(foliage):
				foliage.visible = false
	_apply_active_biome_fog(biome_cfg)
	return updated


func set_visual_asset_tier(tier: String, layout: CampusLayoutModel = null) -> int:
	var norm_tier := AssetLibrary.normalize_visual_tier(tier)
	visual_asset_tier = norm_tier
	if asset_library == null:
		asset_library = AssetLibrary.new()
	asset_library.set_visual_asset_tier(norm_tier)

	var valid_slots: Array[Dictionary] = []
	for slot in _tier1_slots:
		var parent_node: Variant = slot.get("parent", null)
		if _is_live_node3d(parent_node):
			valid_slots.append(slot)
	_tier1_slots = valid_slots

	if norm_tier == "tier0":
		for slot in _tier1_slots:
			_detach_tier1_visual_from_slot(slot)
			_set_tier0_nodes_visible(slot, true)
	else:
		for slot in _tier1_slots:
			var existing_vis: Variant = slot.get("visual_node", null)
			var parent_node := slot["parent"] as Node3D
			if _is_live_node3d(existing_vis) and (existing_vis as Node3D).get_parent() == parent_node:
				AssetLibrary.apply_lod_tier_to_subtree(existing_vis as Node3D, active_quality_tier)
				_set_tier0_nodes_visible(slot, false)
			else:
				_attach_tier1_visual_to_slot(slot)

	if layout != null:
		sync_dynamic_buildables(layout)

	_apply_architectural_pbr_textures()
	_sync_surface_hatch_visibility()
	return _recount_tier1_visuals()


static func _is_live_node3d(v: Variant) -> bool:
	return v is Node3D and is_instance_valid(v) and not (v as Node).is_queued_for_deletion()


func _mesh_of(node: Node) -> MeshInstance3D:
	if node == null:
		return null
	return node.get_node_or_null("Mesh") as MeshInstance3D


func _register_tier1_slot(
	parent: Node3D,
	asset_id: String,
	local_pos: Vector3,
	target_size_m: Vector3,
	tier0_nodes: Array = [],
	local_rot_y: float = 0.0,
	dynamic_id: String = ""
) -> Dictionary:
	var clean_t0: Array[Node3D] = []
	for item in tier0_nodes:
		if _is_live_node3d(item):
			clean_t0.append(item as Node3D)

	var slot := {
		"parent": parent,
		"asset_id": asset_id,
		"local_position": local_pos,
		"local_rotation_y": local_rot_y,
		"target_size_m": target_size_m,
		"tier0_nodes": clean_t0,
		"visual_node": null,
		"dynamic_id": dynamic_id,
	}
	_tier1_slots.append(slot)
	if AssetLibrary.normalize_visual_tier(visual_asset_tier) == "tier1":
		_attach_tier1_visual_to_slot(slot)
	else:
		_set_tier0_nodes_visible(slot, true)
	_recount_tier1_visuals()
	return slot


func _attach_tier1_visual_to_slot(slot: Dictionary) -> Node3D:
	var parent_node: Variant = slot.get("parent", null)
	if not _is_live_node3d(parent_node):
		return null
	var parent_3d := parent_node as Node3D
	_detach_tier1_visual_from_slot(slot)

	if AssetLibrary.normalize_visual_tier(visual_asset_tier) != "tier1" or asset_library == null:
		_set_tier0_nodes_visible(slot, true)
		return null

	var asset_id := str(slot.get("asset_id", ""))
	if not asset_library.has_tier1_asset(asset_id):
		_set_tier0_nodes_visible(slot, true)
		return null

	var target_size: Vector3 = slot.get("target_size_m", Vector3.ZERO)
	var vis := asset_library.instantiate_visual(asset_id, target_size, active_quality_tier)
	if vis == null:
		_set_tier0_nodes_visible(slot, true)
		return null

	_bind_tier1_consequence_vfx_materials(asset_id, vis)
	vis.position = slot.get("local_position", Vector3.ZERO)
	vis.rotation = Vector3(0.0, float(slot.get("local_rotation_y", 0.0)), 0.0)
	parent_3d.add_child(vis)
	slot["visual_node"] = vis
	_set_tier0_nodes_visible(slot, false)
	return vis


func _bind_tier1_consequence_vfx_materials(asset_id: String, vis: Node3D) -> void:
	if vis == null:
		return
	if asset_id != "hydro_rack_4tier" and asset_id != "grow_led_bar" and asset_id != "offworld_fission_pod":
		return
	if asset_id == "hydro_rack_4tier" or asset_id == "grow_led_bar":
		if plant_canopy_material != null:
			plant_canopy_material.vertex_color_use_as_albedo = true
		if grow_led_material != null:
			grow_led_material.vertex_color_use_as_albedo = true

	var stack: Array[Node] = [vis]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				for s_idx in range(mi.mesh.get_surface_count()):
					var arrays := mi.mesh.surface_get_arrays(s_idx)
					if arrays.size() <= Mesh.ARRAY_COLOR or arrays[Mesh.ARRAY_COLOR] == null:
						continue
					var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
					if cols.is_empty():
						continue
					var base_mat := mi.mesh.surface_get_material(s_idx)
					if base_mat == null:
						continue
					var mat_name := str(base_mat.resource_name).strip_edges()
					if (mat_name == "PBR_foliage_green" or mat_name == "PBR_foliage_dark") and plant_canopy_material != null:
						mi.set_surface_override_material(s_idx, plant_canopy_material)
					elif mat_name == "PBR_led_grow_emissive" and grow_led_material != null:
						mi.set_surface_override_material(s_idx, grow_led_material)
					elif mat_name == "PBR_fission_beacon_emissive" and fission_status_material != null:
						mi.set_surface_override_material(s_idx, fission_status_material)
		for ch in cur.get_children():
			stack.append(ch)


func _detach_tier1_visual_from_slot(slot: Dictionary) -> void:
	var existing: Variant = slot.get("visual_node", null)
	slot["visual_node"] = null
	if existing is Node and is_instance_valid(existing):
		var n := existing as Node
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()


func _set_tier0_nodes_visible(slot: Dictionary, is_visible: bool) -> void:
	var t0_nodes: Variant = slot.get("tier0_nodes", [])
	if t0_nodes is Array:
		for item in t0_nodes:
			if _is_live_node3d(item):
				(item as Node3D).visible = is_visible


func _find_dynamic_tier1_slot(dynamic_id: String) -> Dictionary:
	if dynamic_id.is_empty():
		return {}
	for slot in _tier1_slots:
		if str(slot.get("dynamic_id", "")) == dynamic_id:
			return slot
	return {}


func _remove_dynamic_tier1_slot(dynamic_id: String) -> void:
	if dynamic_id.is_empty():
		return
	for i in range(_tier1_slots.size() - 1, -1, -1):
		if str(_tier1_slots[i].get("dynamic_id", "")) == dynamic_id:
			_detach_tier1_visual_from_slot(_tier1_slots[i])
			_tier1_slots.remove_at(i)
	_recount_tier1_visuals()


func _recount_tier1_visuals() -> int:
	var count := 0
	for slot in _tier1_slots:
		var vis: Variant = slot.get("visual_node", null)
		var parent_node: Variant = slot.get("parent", null)
		if _is_live_node3d(vis) and _is_live_node3d(parent_node):
			if (vis as Node3D).get_parent() == parent_node:
				count += 1
	tier1_visual_instance_count = count
	return count


func _clear_built_world() -> void:
	_tier1_slots.clear()
	tier1_visual_instance_count = 0
	for ch in get_children():
		remove_child(ch)
		ch.queue_free()
	if _external_dynamic_root != null and is_instance_valid(_external_dynamic_root):
		for ch in _external_dynamic_root.get_children():
			_external_dynamic_root.remove_child(ch)
			ch.queue_free()
	_zone_anchors.clear()
	_interactables.clear()
	_ladders.clear()
	_mantle_ledges.clear()
	_multimeshes.clear()
	_detail_prop_nodes.clear()
	_hazard_beacon_nodes.clear()
	hazard_beacon_materials.clear()
	bio_bench_materials.clear()
	kitchen_fridge_material = null
	fission_status_material = null
	radiator_panel_material = null
	_offworld_beacon_material = null
	offworld_surface_rig = null
	radiator_wings_node = null
	_ug_floor_material = null
	_ug_wall_material = null
	_ug_ceiling_material = null
	_surface_ground_material = null
	_surface_title_label = null
	_hatch_house_sign_label = null
	_earth_foliage_nodes.clear()
	_active_biome_cfg.clear()
	_dynamic_nodes.clear()
	_material_cache.clear()
	_mesh_cache.clear()
	if asset_library != null:
		asset_library.reset_applied_pbr_tracking()
	world_environment = null
	sun_light = null
	_underground_root = null
	_surface_root = null
	_grow_room_root = null
	_dynamic_buildables_root = null
	_is_built = false


func _load_assets_manifest() -> void:
	_manifest_assets.clear()
	if not FileAccess.file_exists(ASSETS_MANIFEST_PATH):
		return
	var raw := FileAccess.get_file_as_string(ASSETS_MANIFEST_PATH)
	if raw.is_empty():
		return
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		var d: Dictionary = parsed
		if d.get("assets", null) is Dictionary:
			_manifest_assets = (d["assets"] as Dictionary).duplicate(true)


func _manifest_spec(asset_id: String, fallback_hex: String, fallback_rough: float = 0.65, fallback_ao: float = 0.38) -> Dictionary:
	if _manifest_assets.has(asset_id):
		var entry: Dictionary = _manifest_assets[asset_id]
		if entry.get("tier0_procedural", null) is Dictionary:
			return entry["tier0_procedural"]
	return {
		"albedo_hex": fallback_hex,
		"roughness": fallback_rough,
		"ao_strength": fallback_ao,
		"size_m": [1.0, 1.0, 1.0],
	}


func _init_shared_vfx_materials() -> void:
	grow_led_material = StandardMaterial3D.new()
	grow_led_material.vertex_color_use_as_albedo = true
	grow_led_material.albedo_color = Color.html("#f5eaff")
	grow_led_material.roughness = 0.25
	grow_led_material.emission_enabled = true
	grow_led_material.emission = Color(0.95, 0.85, 1.0)
	grow_led_material.emission_energy_multiplier = 2.2

	plant_canopy_material = StandardMaterial3D.new()
	plant_canopy_material.vertex_color_use_as_albedo = true
	plant_canopy_material.albedo_color = Color.html("#3d8f4a")
	plant_canopy_material.roughness = 0.68

	bio_bench_materials.clear()
	for bench_key in ["bioprinting_lab", "regen_lab", "womb_bench", "diaper_bench"]:
		var bmat := StandardMaterial3D.new()
		bmat.vertex_color_use_as_albedo = true
		bmat.albedo_color = Color.html("#2d4e58")
		bmat.roughness = 0.22
		bmat.emission_enabled = true
		bmat.emission = Color(0.16, 0.85, 0.72)
		bmat.emission_energy_multiplier = 0.85
		bio_bench_materials[bench_key] = bmat

	kitchen_fridge_material = StandardMaterial3D.new()
	kitchen_fridge_material.vertex_color_use_as_albedo = true
	kitchen_fridge_material.albedo_color = Color.html("#2a4d5c")
	kitchen_fridge_material.roughness = 0.22
	kitchen_fridge_material.emission_enabled = true
	kitchen_fridge_material.emission = Color(0.18, 0.78, 0.92)
	kitchen_fridge_material.emission_energy_multiplier = 0.85

	# Off-world surface rig PrimitiveMesh materials (WebGL 2 safe: vertex_color_use_as_albedo = false)
	fission_status_material = StandardMaterial3D.new()
	fission_status_material.vertex_color_use_as_albedo = false
	fission_status_material.albedo_color = Color.html("#223a48")
	fission_status_material.roughness = 0.22
	fission_status_material.emission_enabled = true
	fission_status_material.emission = Color(0.12, 0.34, 0.45)
	fission_status_material.emission_energy_multiplier = 0.25

	radiator_panel_material = StandardMaterial3D.new()
	radiator_panel_material.vertex_color_use_as_albedo = false
	radiator_panel_material.albedo_color = Color.html("#cfd9e3")
	radiator_panel_material.roughness = 0.32
	radiator_panel_material.metallic = 0.45
	radiator_panel_material.emission_enabled = true
	radiator_panel_material.emission = Color(0.55, 0.78, 0.95)
	radiator_panel_material.emission_energy_multiplier = 0.18

	# Dedicated architectural underground PBR surface materials (all applied to baked-AO ArrayMeshes)
	_ug_floor_material = StandardMaterial3D.new()
	_ug_floor_material.vertex_color_use_as_albedo = true
	_ug_floor_material.albedo_color = Color.html("#7c8791")
	_ug_floor_material.roughness = 0.62
	_ug_floor_material.metallic = 0.08

	_ug_wall_material = StandardMaterial3D.new()
	_ug_wall_material.vertex_color_use_as_albedo = true
	_ug_wall_material.albedo_color = Color.html("#cfd4d9")
	_ug_wall_material.roughness = 0.72
	_ug_wall_material.metallic = 0.08

	_ug_ceiling_material = StandardMaterial3D.new()
	_ug_ceiling_material.vertex_color_use_as_albedo = true
	_ug_ceiling_material.albedo_color = Color.html("#b5bcc4")
	_ug_ceiling_material.roughness = 0.75
	_ug_ceiling_material.metallic = 0.08


func _setup_lighting_and_environment() -> void:
	world_environment = WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.24, 0.45, 0.72)
	sky_mat.sky_horizon_color = Color(0.68, 0.77, 0.86)
	sky_mat.ground_bottom_color = Color(0.18, 0.22, 0.16)
	sky_mat.ground_horizon_color = Color(0.45, 0.52, 0.44)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.46, 0.50, 0.56)
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.08
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.fog_enabled = true
	env.fog_light_color = Color(0.65, 0.72, 0.78)
	env.fog_density = 0.0035
	world_environment.environment = env
	add_child(world_environment)

	sun_light = DirectionalLight3D.new()
	sun_light.name = "SunLight"
	sun_light.light_color = Color(1.0, 0.96, 0.88)
	sun_light.light_energy = 1.35
	sun_light.rotation_degrees = Vector3(-48.0, 32.0, 0.0)
	sun_light.shadow_enabled = true
	sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun_light.directional_shadow_max_distance = 55.0
	add_child(sun_light)


func _build_zone_anchors() -> void:
	for zid in RobotFleetSim.ZONE_WAYPOINTS.keys():
		var wp: Vector3 = RobotFleetSim.ZONE_WAYPOINTS[zid]
		var anchor := Node3D.new()
		anchor.name = "Zone_%s" % str(zid)
		anchor.position = wp
		anchor.set_meta("zone_id", str(zid))
		if wp.y < -3.0:
			_underground_root.add_child(anchor)
		else:
			_surface_root.add_child(anchor)
		_zone_anchors[str(zid)] = anchor
	_grow_room_root = _zone_anchors.get("grow_room", _underground_root) as Node3D


func _build_underground_campus() -> void:
	_build_central_atrium()
	_build_grow_room()
	_build_robot_workshop()
	_build_drone_lab()
	_build_bio_wing()
	_build_kitchen_quarters()
	_build_satellite_desk()
	_build_utility_core()
	_build_underground_ceiling_lights()


func _build_central_atrium() -> void:
	var parent: Node3D = _zone_anchors["central_atrium"]
	var spec := _manifest_spec("room_central_atrium", "#cfd4d9", 0.74, 0.42)
	var wall_col := Color.html(str(spec["albedo_hex"]))
	var floor_col := Color.html("#7c8791")
	var ceil_col := Color.html("#b5bcc4")
	var ao := float(spec["ao_strength"])
	var rough := float(spec["roughness"])

	# Floor covering x in [-9, 9], z in [-8.5, 9.5] plus non-overlapping SW/SE vestibule strips (z in [9.5, 11.2])
	_add_static_box(parent, "Floor_Atrium", Vector3(0.0, -0.2, 0.5), Vector3(18.0, 0.4, 18.0), floor_col, 0.62, 0.28, true, _ug_floor_material)
	_add_static_box(parent, "Floor_Vestibule_SW", Vector3(-8.1, -0.2, 10.35), Vector3(1.8, 0.4, 1.7), floor_col, 0.62, 0.28, true, _ug_floor_material)
	_add_static_box(parent, "Floor_Vestibule_SE", Vector3(8.1, -0.2, 10.35), Vector3(1.8, 0.4, 1.7), floor_col, 0.62, 0.28, true, _ug_floor_material)

	# Vaulted Atrium Ceiling at y = -1.6 (local y = +6.4) with 2.4m x 2.4m cutout at (0, 8.0) for Surface Access Shaft
	_add_static_box(parent, "Ceil_Atrium_North", Vector3(0.0, ATRIUM_HEIGHT_M + 0.18, -0.85), Vector3(18.2, 0.36, 15.3), ceil_col, 0.75, 0.32, false, _ug_ceiling_material)
	_add_static_box(parent, "Ceil_Atrium_South", Vector3(0.0, ATRIUM_HEIGHT_M + 0.18, 9.35), Vector3(18.2, 0.36, 0.30), ceil_col, 0.75, 0.32, false, _ug_ceiling_material)
	_add_static_box(parent, "Ceil_Atrium_ShaftWest", Vector3(-5.15, ATRIUM_HEIGHT_M + 0.18, 8.0), Vector3(7.9, 0.36, 2.4), ceil_col, 0.75, 0.32, false, _ug_ceiling_material)
	_add_static_box(parent, "Ceil_Atrium_ShaftEast", Vector3(5.15, ATRIUM_HEIGHT_M + 0.18, 8.0), Vector3(7.9, 0.36, 2.4), ceil_col, 0.75, 0.32, false, _ug_ceiling_material)

	# SW & SE vestibule ceilings at ROOM_HEIGHT_M (4.2 m) + upper bulkhead drop walls at z = 9.5 (no sky leak!)
	_add_static_box(parent, "Ceil_Vestibule_SW", Vector3(-8.1, ROOM_HEIGHT_M + 0.18, 10.35), Vector3(1.8, 0.36, 1.7), ceil_col, 0.75, 0.32, false, _ug_ceiling_material)
	_add_static_box(parent, "Ceil_Vestibule_SE", Vector3(8.1, ROOM_HEIGHT_M + 0.18, 10.35), Vector3(1.8, 0.36, 1.7), ceil_col, 0.75, 0.32, false, _ug_ceiling_material)
	_add_lintel_x(parent, "Bulkhead_Vestibule_SW", -9.0, -7.2, 9.5, ROOM_HEIGHT_M, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_x(parent, "Bulkhead_Vestibule_SE", 7.2, 9.0, 9.5, ROOM_HEIGHT_M, ATRIUM_HEIGHT_M, wall_col, rough, ao)

	# North wall (z = -8.5) with doorway at x in [-1.7, +1.7] (atrium_bio_wing)
	_add_wall_x(parent, "Wall_Atrium_N_Left", -9.0, -1.7, -8.5, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Atrium_N_Right", 1.7, 9.0, -8.5, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_x(parent, "Lintel_Atrium_Bio", -1.7, 1.7, -8.5, 3.2, ATRIUM_HEIGHT_M, wall_col, rough, ao)

	# West wall (x = -9.0) with openings at z in [-1.7, 1.7] (grow_room) and z in [7.8, 11.2] (kitchen)
	_add_wall_z(parent, "Wall_Atrium_W_North", -8.5, -1.7, -9.0, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_z(parent, "Lintel_Atrium_Grow", -1.7, 1.7, -9.0, 3.2, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_z(parent, "Wall_Atrium_W_Mid", 1.7, 7.8, -9.0, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_z(parent, "Lintel_Atrium_Kitchen_N", 7.8, 9.5, -9.0, 3.2, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_z(parent, "Lintel_Atrium_Kitchen_S", 9.5, 11.2, -9.0, 3.2, ROOM_HEIGHT_M, wall_col, rough, ao)

	# East wall (x = +9.0) with openings at z in [-1.7, 1.7] (robot_workshop) and z in [7.8, 11.2] (utility_core)
	_add_wall_z(parent, "Wall_Atrium_E_North", -8.5, -1.7, 9.0, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_z(parent, "Lintel_Atrium_Workshop", -1.7, 1.7, 9.0, 3.2, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_z(parent, "Wall_Atrium_E_Mid", 1.7, 7.8, 9.0, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_z(parent, "Lintel_Atrium_Utility_N", 7.8, 9.5, 9.0, 3.2, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_z(parent, "Lintel_Atrium_Utility_S", 9.5, 11.2, 9.0, 3.2, ROOM_HEIGHT_M, wall_col, rough, ao)

	# South wall (z = 9.5) for x in [-7.2, 7.2] with doorway at x in [-1.7, 1.7] (satellite_desk)
	_add_wall_x(parent, "Wall_Atrium_S_Left", -7.2, -1.7, 9.5, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Atrium_S_Right", 1.7, 7.2, 9.5, ATRIUM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_x(parent, "Lintel_Atrium_Sat", -1.7, 1.7, 9.5, 3.2, ATRIUM_HEIGHT_M, wall_col, rough, ao)

	# SW and SE vestibule south back walls at z = 11.2 (flush with 4.2 m vestibule ceilings)
	_add_wall_x(parent, "Wall_Vestibule_SW", -9.0, -7.2, 11.2, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Vestibule_SE", 7.2, 9.0, 11.2, ROOM_HEIGHT_M, wall_col, rough, ao)

	# Mezzanine Catwalk at y = -4.2 (local y = 3.8 m above floor) + walkable ramp stairs along NW side
	var catwalk_col := Color.html("#52606e")
	var rail_col := Color.html("#d49b2a")
	_add_static_box(parent, "Mezzanine_WestDeck", Vector3(-7.6, 3.7, -1.2), Vector3(2.2, 0.22, 13.6), catwalk_col, 0.52, 0.4, true)
	# Railing starts south of the stair landing (z in [-6.5, +5.6]) so the top of the stairs at z in [-8.0, -6.6] is fully open!
	_add_static_box(parent, "Mezzanine_Railing", Vector3(-6.55, 4.35, -0.45), Vector3(0.08, 1.05, 12.1), rail_col, 0.45, 0.35, false)

	# Visual steps rising from x = -1.70 (y = 0.0) up to x = -6.48 (y = 3.82) along z = -7.3 (run = 4.78 m, slope = 38.63 deg)
	var stair_x0 := -1.70
	var stair_x1 := -6.48
	var stair_rise := 3.82
	var stair_run := absf(stair_x1 - stair_x0)
	var stair_z := -7.3
	var stair_w := 1.4
	var stair_steps := 20
	for i in range(stair_steps):
		var frac := float(i + 1) / float(stair_steps)
		var step_h := stair_rise * frac
		var sx := lerpf(stair_x0, stair_x1, frac - 0.5 / float(stair_steps))
		var tread_d := (stair_run / float(stair_steps)) + 0.02
		_add_visual_box(parent, "Mezzanine_Step_%d" % i, Vector3(sx, step_h * 0.5, stair_z), Vector3(tread_d, step_h, stair_w), catwalk_col, 0.56, 0.42)

	# Smooth walkable collision ramp matching the stair stringer top surface (slope = 38.66 deg <= 40 deg)
	var ramp_len := sqrt(stair_run * stair_run + stair_rise * stair_rise)
	var ramp_thick := 0.24
	var slope_rad := atan2(stair_rise, stair_run)
	var ramp_mid := Vector3((stair_x0 + stair_x1) * 0.5, stair_rise * 0.5, stair_z)
	var ramp_normal := Vector3(sin(slope_rad), cos(slope_rad), 0.0)
	var ramp_body := StaticBody3D.new()
	ramp_body.name = "Mezzanine_StairRamp"
	ramp_body.position = ramp_mid - ramp_normal * (ramp_thick * 0.5)
	ramp_body.rotation = Vector3(0.0, 0.0, -slope_rad)
	ramp_body.collision_layer = COLLISION_LAYER_WORLD
	ramp_body.collision_mask = 0
	ramp_body.add_to_group(NAV_SOURCE_GROUP)
	ramp_body.add_to_group("mezzanine_stair_ramp")
	ramp_body.set_meta("slope_deg", rad_to_deg(slope_rad))
	var ramp_cs := CollisionShape3D.new()
	ramp_cs.name = "CollisionShape3D"
	var ramp_box := BoxShape3D.new()
	ramp_box.size = Vector3(ramp_len, ramp_thick, stair_w)
	ramp_cs.shape = ramp_box
	ramp_body.add_child(ramp_cs)
	parent.add_child(ramp_body)

	# Central Bell Labs architectural floor ring & Atrium Info Pedestal (offset to z = -3.8 so spawn at z = +2.0 is wide open)
	_add_static_box(parent, "Atrium_HoloTable_Base", Vector3(0.0, 0.48, -3.8), Vector3(2.2, 0.96, 1.2), Color.html("#354759"), 0.44, 0.42, true)
	_add_static_box(parent, "Atrium_HoloTable_Top", Vector3(0.0, 0.98, -3.8), Vector3(2.0, 0.06, 1.0), Color.html("#4ea8de"), 0.22, 0.20, false)

	# Mantleable equipment crate in Atrium SE corner for underground verticality
	_add_mantle_crate(parent, "Atrium_EquipmentCrate", Vector3(5.8, 0.0, 5.2), Vector3(1.4, 1.15, 1.2), Color.html("#6b7a8c"), Vector3(4.5, 0.0, 5.2))

	# Architectural pilasters (MultiMeshInstance3D, detail prop group)
	var pilaster_transforms: Array[Transform3D] = []
	for px in [-8.75, 8.75]:
		for pz in [-6.0, -3.0, 3.0, 6.0]:
			pilaster_transforms.append(Transform3D(Basis.IDENTITY, Vector3(px, 0.0, pz)))
	for px in [-5.5, 5.5]:
		for pz in [-8.25, 9.25]:
			pilaster_transforms.append(Transform3D(Basis.IDENTITY, Vector3(px, 0.0, pz)))
	var mm_pilasters := _add_multimesh_boxes_with_material(
		parent,
		"MM_AtriumPilasters",
		Vector3(0.28, ATRIUM_HEIGHT_M, 0.28),
		0.44,
		pilaster_transforms,
		_ug_wall_material,
		true
	)
	mm_pilasters.add_to_group("quality_detail_prop")
	_detail_prop_nodes.append(mm_pilasters)

	# Directional wayfinding signs above doorways
	_add_sign(parent, "Sign_Atrium", Vector3(0.0, 4.9, -8.2), "BELL LABS SUBSURFACE ATRIUM", 0.34, Color(0.92, 0.96, 1.0))
	_add_sign(parent, "Sign_ToGrow", Vector3(-8.7, 3.55, 0.0), "HYDROPONIC GROW HOUSE ->", 0.22, Color(0.65, 0.95, 0.72), Vector3(0.0, 90.0, 0.0))
	_add_sign(parent, "Sign_ToWorkshop", Vector3(8.7, 3.55, 0.0), "<- ROBOT WORKSHOP", 0.22, Color(0.95, 0.82, 0.55), Vector3(0.0, -90.0, 0.0))
	_add_sign(parent, "Sign_ToBio", Vector3(0.0, 3.55, -8.2), "BIO / REGEN / BIOPRINTING WING", 0.22, Color(0.75, 0.92, 1.0))
	_add_sign(parent, "Sign_ToSat", Vector3(0.0, 3.55, 9.2), "SATELLITE COMMS & FREELANCE", 0.20, Color(0.75, 0.88, 1.0), Vector3(0.0, 180.0, 0.0))

	_add_room_light(parent, "Light_Atrium_Main", Vector3(0.0, 5.5, -0.5), Color(1.0, 0.96, 0.90), 2.6, 24.0, true)
	_add_room_light(parent, "Light_Atrium_South", Vector3(0.0, 4.5, 6.2), Color(0.98, 0.96, 0.92), 1.5, 15.0, false)
	_add_room_light(parent, "Light_Atrium_CyanFill", Vector3(0.0, 2.8, -4.0), Color(0.66, 0.90, 1.0), 0.95, 13.0, false)
	_add_room_light(parent, "Light_Atrium_Mezzanine", Vector3(-6.8, 5.4, -1.5), Color(1.0, 0.93, 0.84), 1.15, 13.0, false)


func _build_grow_room() -> void:
	# Anchor is at (-16, -8, 0); room spans world x in [-23, -9] -> local x in [-7, +7], z in [-6.5, +6.5]
	var parent: Node3D = _zone_anchors["grow_room"]
	var spec := _manifest_spec("room_grow_house", "#c8d6cb", 0.68, 0.38)
	var wall_col := Color.html(str(spec["albedo_hex"]))
	var floor_col := Color.html("#5d7362")
	var ao := float(spec["ao_strength"])
	var rough := float(spec["roughness"])

	_add_static_box(parent, "Floor_GrowRoom", Vector3(0.0, -0.2, 0.0), Vector3(14.0, 0.4, 13.0), floor_col, 0.65, 0.30, true, _ug_floor_material)
	_add_static_box(parent, "Ceil_GrowRoom", Vector3(0.0, ROOM_HEIGHT_M + 0.18, 0.0), Vector3(14.2, 0.36, 13.2), Color.html("#b8c9bc"), 0.72, 0.30, false, _ug_ceiling_material)

	_add_wall_z(parent, "Wall_Grow_West", -6.5, 6.5, -7.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Grow_North", -7.0, 7.0, -6.5, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Grow_South", -7.0, 7.0, 6.5, ROOM_HEIGHT_M, wall_col, rough, ao)

	# 8 vertical hydroponic racks (2 rows x 4 racks, leaving central walking aisle z in [-1.8, 1.8] clear!)
	var rack_positions: Array[Vector3] = []
	for rx in [-4.5, -1.5, 1.5, 4.5]:
		rack_positions.append(Vector3(rx, 0.0, -4.1))
		rack_positions.append(Vector3(rx, 0.0, 4.1))

	var frame_transforms: Array[Transform3D] = []
	var canopy_transforms: Array[Transform3D] = []
	var led_transforms: Array[Transform3D] = []

	for idx in range(rack_positions.size()):
		var rp: Vector3 = rack_positions[idx]
		frame_transforms.append(Transform3D(Basis.IDENTITY, rp))
		# Static collision box per rack so player & navmesh respect aisles
		_add_collision_only_box(parent, "Col_GrowRack_%d" % idx, rp + Vector3(0.0, 1.15, 0.0), Vector3(2.3, 2.3, 0.9))
		# 4 tiers of plant canopies per rack (32 total)
		for tier_i in range(4):
			var cy := 0.38 + float(tier_i) * 0.52
			canopy_transforms.append(Transform3D(Basis.IDENTITY, rp + Vector3(0.0, cy, 0.0)))
		# 2 full-spectrum LED canopy bars per rack (16 total)
		led_transforms.append(Transform3D(Basis.IDENTITY, rp + Vector3(0.0, 1.32, 0.0)))
		led_transforms.append(Transform3D(Basis.IDENTITY, rp + Vector3(0.0, 2.34, 0.0)))

	var mm_grow_frames := _add_multimesh_boxes(parent, "MM_GrowRackFrames", Vector3(2.35, 2.3, 0.88), Color.html("#7c8c84"), 0.50, 0.42, frame_transforms, true)
	var mm_grow_canopies := _add_multimesh_boxes_with_material(parent, "MM_GrowCanopies", Vector3(2.15, 0.24, 0.78), 0.36, canopy_transforms, plant_canopy_material, true)
	var mm_grow_leds := _add_multimesh_boxes_with_material(parent, "MM_GrowLedBars", Vector3(2.18, 0.09, 0.32), 0.18, led_transforms, grow_led_material, true)

	for rp in rack_positions:
		_register_tier1_slot(
			parent,
			"hydro_rack_4tier",
			rp,
			Vector3(2.35, 2.3, 0.88),
			[mm_grow_frames, mm_grow_canopies, mm_grow_leds],
			0.0
		)
	# Overhead full-spectrum grow LED bars seated flush against Ceil_GrowRoom (4.05 + 0.15 = 4.20 m)
	for lx in [-3.0, 3.0]:
		_register_tier1_slot(
			parent,
			"grow_led_bar",
			Vector3(lx, 4.05, 0.0),
			Vector3(2.2, 0.15, 0.4),
			[],
			0.0
		)

	# Hydroponic Wall Console interactable near east entry at world (-9.6, -8.0, -2.5) -> local (6.4, 0.0, -2.5)
	_add_console_kiosk(
		parent,
		"grow_console",
		"grow_console",
		"Hydroponic Grow Console",
		"[E] Open Grow Console",
		"grow_room",
		Vector3(6.4, 0.0, -2.5),
		Color.html("#2f7d4d"),
		Color.html("#7fffa8")
	)

	_add_sign(parent, "Sign_GrowRoom", Vector3(0.0, 3.55, -6.2), "HYDROPONIC GROW HOUSE (4-TIER LED)", 0.24, Color(0.75, 1.0, 0.8))
	_add_room_light(parent, "Light_GrowRoom", Vector3(0.0, 3.6, 0.0), Color(0.95, 0.90, 1.0), 2.1, 16.0, false)


func _build_robot_workshop() -> void:
	# Anchor is at (16, -8, 0); room spans local x in [-7, +7], z in [-6.5, +6.5]
	var parent: Node3D = _zone_anchors["robot_workshop"]
	var spec := _manifest_spec("room_robot_workshop", "#bfc6ce", 0.66, 0.42)
	var wall_col := Color.html(str(spec["albedo_hex"]))
	var floor_col := Color.html("#5c636b")
	var ao := float(spec["ao_strength"])
	var rough := float(spec["roughness"])

	_add_static_box(parent, "Floor_Workshop", Vector3(0.0, -0.2, 0.0), Vector3(14.0, 0.4, 13.0), floor_col, 0.62, 0.32, true, _ug_floor_material)
	_add_static_box(parent, "Ceil_Workshop", Vector3(0.0, ROOM_HEIGHT_M + 0.18, 0.0), Vector3(14.2, 0.36, 13.2), Color.html("#aeb5bd"), 0.72, 0.32, false, _ug_ceiling_material)

	_add_wall_z(parent, "Wall_Workshop_East", -6.5, 6.5, 7.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Workshop_South", -7.0, 7.0, 6.5, ROOM_HEIGHT_M, wall_col, rough, ao)
	# North wall at local z = -6.5 with doorway to drone_lab at local x in [-1.7, +1.7] (world x in [14.3, 17.7])
	_add_wall_x(parent, "Wall_Workshop_N_Left", -7.0, -1.7, -6.5, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Workshop_N_Right", 1.7, 7.0, -6.5, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_lintel_x(parent, "Lintel_Workshop_Drone", -1.7, 1.7, -6.5, 3.2, ROOM_HEIGHT_M, wall_col, rough, ao)

	# 3 Humanoid Robot Charging Pads along east bay
	for i in range(3):
		var pz := -3.2 + float(i) * 3.2
		var pad_body := _add_static_box(parent, "ChargerPad_%d" % i, Vector3(4.2, 0.09, pz), Vector3(1.5, 0.18, 1.5), Color.html("#2c3e50"), 0.42, 0.36, true)
		_register_tier1_slot(
			pad_body,
			"robot_charger_pad",
			Vector3(0.0, -0.09, 0.0),
			Vector3(1.5, 0.18, 1.5),
			[_mesh_of(pad_body)],
			-PI * 0.5
		)
		_add_static_box(parent, "ChargerPillar_%d" % i, Vector3(5.4, 0.95, pz), Vector3(0.45, 1.9, 0.65), Color.html("#d4882a"), 0.46, 0.40, true)

	# Modular Parts Rack along south wall (2 x storage_shelf: 1.82 x 2.10 x 0.56 m each)
	var parts_rack := _add_static_box(parent, "ModularPartsRack", Vector3(-1.5, 1.05, 5.4), Vector3(4.0, 2.1, 0.62), Color.html("#4a5868"), 0.50, 0.44, true)
	for sx in [-1.05, 1.05]:
		_register_tier1_slot(
			parts_rack,
			"storage_shelf",
			Vector3(sx, -1.05, 0.0),
			Vector3(2.05, 2.1, 0.62),
			[_mesh_of(parts_rack)],
			PI
		)

	# Workshop Terminal interactable near west entry at world (10.2, -8.0, -2.5) -> local (-5.8, 0.0, -2.5)
	_add_console_kiosk(
		parent,
		"workshop_terminal",
		"workshop_terminal",
		"Robot Workshop & Recharger Terminal",
		"[E] Open Workshop Terminal",
		"robot_workshop",
		Vector3(-5.8, 0.0, -2.5),
		Color.html("#3c4f65"),
		Color.html("#ffb84d")
	)

	_add_sign(parent, "Sign_Workshop", Vector3(0.0, 3.55, 6.2), "ROBOT WORKSHOP & MODULAR BAY", 0.24, Color(1.0, 0.88, 0.62), Vector3(0.0, 180.0, 0.0))
	_add_room_light(parent, "Light_Workshop", Vector3(0.0, 3.6, 0.0), Color(1.0, 0.95, 0.88), 2.0, 16.0, false)


func _build_drone_lab() -> void:
	# Anchor at (16, -8, -12); room spans world x in [10, 22] -> local [-6, 6], world z in [-17.5, -6.5] -> local [-5.5, 5.5]
	var parent: Node3D = _zone_anchors["drone_lab"]
	var spec := _manifest_spec("room_drone_fab_lab", "#d4cfc4", 0.65, 0.38)
	var wall_col := Color.html(str(spec["albedo_hex"]))
	var floor_col := Color.html("#746e66")
	var ao := float(spec["ao_strength"])
	var rough := float(spec["roughness"])

	_add_static_box(parent, "Floor_DroneLab", Vector3(0.0, -0.2, 0.0), Vector3(12.0, 0.4, 11.0), floor_col, 0.62, 0.30, true, _ug_floor_material)
	_add_static_box(parent, "Ceil_DroneLab", Vector3(0.0, ROOM_HEIGHT_M + 0.18, 0.0), Vector3(12.2, 0.36, 11.2), Color.html("#c4bfb4"), 0.72, 0.30, false, _ug_ceiling_material)

	_add_wall_z(parent, "Wall_Drone_West", -5.5, 5.5, -6.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_z(parent, "Wall_Drone_East", -5.5, 5.5, 6.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Drone_North", -6.0, 6.0, -5.5, ROOM_HEIGHT_M, wall_col, rough, ao)

	# R2 3D Printer Benches (3 enclosed FDM printers on stainless benches)
	var fab_bench := _add_static_box(parent, "Drone_FabBench_West", Vector3(-3.8, 0.48, -2.0), Vector3(1.2, 0.96, 4.6), Color.html("#9aa3ad"), 0.38, 0.36, true)
	for i in range(3):
		var pz := -3.5 + float(i) * 1.5
		var printer_body := _add_static_box(parent, "DronePrinter_R2_%d" % i, Vector3(-3.8, 1.48, pz), Vector3(0.75, 1.0, 0.75), Color.html("#d4882a"), 0.44, 0.40, false)
		_register_tier1_slot(
			printer_body,
			"drone_printer_r2",
			Vector3(0.0, -0.52, 0.0),
			Vector3(0.75, 1.0, 0.75),
			[_mesh_of(printer_body)],
			PI * 0.5
		)
	# Printed R2 follow-me drone tag enclosure specimen resting flush on south end of west fab bench
	_register_tier1_slot(
		fab_bench,
		"drone_part_tag_enclosure",
		Vector3(0.15, 0.48, 2.05),
		Vector3(0.051, 0.016, 0.091),
		[],
		0.0
	)

	var test_rig := _add_static_box(parent, "Drone_TestRig_East", Vector3(3.8, 0.55, -2.0), Vector3(0.76, 1.1, 1.62), Color.html("#52606e"), 0.46, 0.40, true)
	_register_tier1_slot(
		test_rig,
		"lab_workbench",
		Vector3(0.0, -0.55, 0.0),
		Vector3(1.62, 1.1, 0.76),
		[_mesh_of(test_rig)],
		-PI * 0.5
	)

	# Drone bench console at world (16.0, -8.0, -14.5) -> local (0.0, 0.0, -2.5)
	_add_console_kiosk(
		parent,
		"drone_bench",
		"drone_bench",
		"Drone Fabrication Lab Bench",
		"[E] Inspect Drone Fab Lab",
		"drone_lab",
		Vector3(0.0, 0.0, -2.5),
		Color.html("#8c5c26"),
		Color.html("#ffd27d")
	)

	_add_sign(parent, "Sign_DroneLab", Vector3(0.0, 3.55, -5.2), "DRONE FABRICATION LAB (R2/R3 FDM)", 0.22, Color(1.0, 0.85, 0.55))
	_add_room_light(parent, "Light_DroneLab", Vector3(0.0, 3.6, 0.0), Color(1.0, 0.96, 0.90), 1.8, 14.0, false)


func _build_bio_wing() -> void:
	# Anchor at (0, -8, -15); room spans world x in [-9, 9] -> local [-9, 9], world z in [-21.5, -8.5] -> local [-6.5, 6.5]
	var parent: Node3D = _zone_anchors["bio_wing"]
	var spec := _manifest_spec("room_bio_regen_wing", "#dce4ea", 0.55, 0.34)
	var wall_col := Color.html(str(spec["albedo_hex"]))
	var floor_col := Color.html("#9fb0bc")
	var ao := float(spec["ao_strength"])
	var rough := float(spec["roughness"])

	_add_static_box(parent, "Floor_BioWing", Vector3(0.0, -0.2, 0.0), Vector3(18.0, 0.4, 13.0), floor_col, 0.45, 0.24, true, _ug_floor_material)
	_add_static_box(parent, "Ceil_BioWing", Vector3(0.0, ROOM_HEIGHT_M + 0.18, 0.0), Vector3(18.2, 0.36, 13.2), Color.html("#ced8e0"), 0.58, 0.26, false, _ug_ceiling_material)

	_add_wall_z(parent, "Wall_Bio_West", -6.5, 6.5, -9.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_z(parent, "Wall_Bio_East", -6.5, 6.5, 9.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Bio_North", -9.0, 9.0, -6.5, ROOM_HEIGHT_M, wall_col, rough, ao)

	# Internal cleanroom partitions at local x = -2.0 and x = +2.0 with wide 3.8m openings at local z in [-1.9, +1.9]
	# Matches doorways bio_bioprinting (-2, -8, -15) and bio_regen (2, -8, -15)!
	var glass_trim := Color.html("#b7d0df")
	_add_wall_z(parent, "Div_Bio_W_North", -6.5, -1.9, -2.0, ROOM_HEIGHT_M, glass_trim, 0.40, 0.30)
	_add_wall_z(parent, "Div_Bio_W_South", 1.9, 6.5, -2.0, ROOM_HEIGHT_M, glass_trim, 0.40, 0.30)
	_add_wall_z(parent, "Div_Bio_E_North", -6.5, -1.9, 2.0, ROOM_HEIGHT_M, glass_trim, 0.40, 0.30)
	_add_wall_z(parent, "Div_Bio_E_South", 1.9, 6.5, 2.0, ROOM_HEIGHT_M, glass_trim, 0.40, 0.30)

	# 4 Distinct M2 Research Benches with status LEDs, signage & interactables (all tucked near outer walls away from waypoints!)
	var bioprint_anchor: Node3D = _zone_anchors.get("bioprinting_lab", parent)
	var regen_anchor: Node3D = _zone_anchors.get("regen_lab", parent)

	# 1) NW: Bioprinting Workbench (world (-6.4, -8.0, -19.4) -> bioprinting_lab local (-2.4, 0.0, -4.4))
	var bp_spec := _manifest_spec("bioprinting_bench", "#d8e2ec", 0.34, 0.36)
	var bp_col := Color.html(str(bp_spec["albedo_hex"]))
	var bp_bench := Node3D.new()
	bp_bench.name = "BioprintingBench"
	bp_bench.position = Vector3(-2.4, 0.0, -4.4)
	bioprint_anchor.add_child(bp_bench)
	var bp_base := _add_static_box(bp_bench, "Bioprint_Base", Vector3(0.0, 0.46, 0.0), Vector3(1.24, 0.92, 0.66), bp_col, float(bp_spec["roughness"]), float(bp_spec["ao_strength"]), true)
	var bp_hood_back := _add_static_box(bp_bench, "Bioprint_HoodBack", Vector3(0.0, 1.14, -0.26), Vector3(1.18, 0.44, 0.12), Color.html("#b8c8d6"), 0.36, 0.32, false)
	var bp_hood_top := _add_static_box(bp_bench, "Bioprint_HoodTop", Vector3(0.0, 1.34, -0.02), Vector3(1.20, 0.08, 0.58), Color.html("#98b2c7"), 0.32, 0.30, false)
	var bp_gantry := _add_visual_box(bp_bench, "Bioprint_GantryRail", Vector3(0.0, 1.18, 0.02), Vector3(1.0, 0.08, 0.12), Color.html("#4c6478"), 0.30, 0.25)
	var bp_nozzle := _add_visual_box(bp_bench, "Bioprint_NozzleHead", Vector3(0.0, 1.04, 0.02), Vector3(0.22, 0.24, 0.22), Color.html("#2f7e9c"), 0.26, 0.22)
	_register_tier1_slot(
		bp_bench,
		"bioprinting_bench",
		Vector3.ZERO,
		Vector3(1.24, 1.35, 0.66),
		[_mesh_of(bp_base), _mesh_of(bp_hood_back), _mesh_of(bp_hood_top), bp_gantry, bp_nozzle],
		0.0
	)
	_add_status_led_strip(bp_bench, "Bioprint_StatusLed", Vector3(0.0, 1.39, 0.28), Vector3(0.95, 0.08, 0.06), bio_bench_materials["bioprinting_lab"])
	_add_sign(bp_bench, "Sign_BioprintBench", Vector3(0.0, 1.76, 0.0), "BIOPRINTING WORKBENCH", 0.17, Color(0.68, 0.97, 1.0))
	_register_interactable(
		bioprint_anchor,
		"bioprint_bench",
		"bio_labs",
		"Bioprinting Workbench",
		"[E] Bioprinting Workbench",
		"bioprinting_lab",
		Vector3(-2.4, 1.0, -4.4),
		bp_bench,
		"bioprinting"
	)
	_add_sign(parent, "Sign_Bay_Bioprinting", Vector3(-5.6, 2.8, -6.2), "BAY 1: BIOPRINTING LAB", 0.19, Color(0.62, 0.96, 1.0))

	# 2) SW: Artificial Womb Failover Bench (world (-6.4, -8.0, -10.8) -> bio_wing local (-6.4, 0.0, 4.2))
	var womb_spec := _manifest_spec("artificial_womb_bench", "#b8cde0", 0.32, 0.38)
	var womb_col := Color.html(str(womb_spec["albedo_hex"]))
	var womb_bench := Node3D.new()
	womb_bench.name = "ArtificialWombBench"
	womb_bench.position = Vector3(-6.4, 0.0, 4.2)
	parent.add_child(womb_bench)
	var womb_base := _add_static_box(womb_bench, "Womb_Base", Vector3(0.0, 0.46, 0.0), Vector3(1.66, 0.92, 0.84), womb_col, float(womb_spec["roughness"]), float(womb_spec["ao_strength"]), true)
	var womb_chamber := _add_static_box(womb_bench, "Womb_Chamber", Vector3(0.0, 1.20, 0.0), Vector3(1.08, 0.56, 0.68), Color.html("#78aec4"), 0.24, 0.30, false)
	var womb_bus_a := _add_visual_box(womb_bench, "Womb_BusA", Vector3(-0.64, 1.18, 0.0), Vector3(0.28, 0.52, 0.52), Color.html("#3f6078"), 0.40, 0.34)
	var womb_bus_b := _add_visual_box(womb_bench, "Womb_BusB", Vector3(0.64, 1.18, 0.0), Vector3(0.28, 0.52, 0.52), Color.html("#3f6078"), 0.40, 0.34)
	_register_tier1_slot(
		womb_bench,
		"artificial_womb_bench",
		Vector3.ZERO,
		Vector3(1.66, 1.5, 0.84),
		[_mesh_of(womb_base), _mesh_of(womb_chamber), womb_bus_a, womb_bus_b],
		PI
	)
	_add_status_led_strip(womb_bench, "Womb_StatusLed", Vector3(0.0, 1.54, -0.36), Vector3(1.15, 0.08, 0.06), bio_bench_materials["womb_bench"])
	_add_sign(womb_bench, "Sign_WombBench", Vector3(0.0, 1.92, 0.0), "ARTIFICIAL WOMB FAILOVER BENCH", 0.16, Color(0.78, 0.94, 1.0), Vector3(0.0, 180.0, 0.0))
	_register_interactable(
		parent,
		"womb_bench",
		"bio_labs",
		"Artificial Womb Failover Bench",
		"[E] Artificial Womb Failover Bench",
		"bio_wing",
		Vector3(-6.4, 1.0, 4.2),
		womb_bench,
		"womb"
	)
	_add_sign(parent, "Sign_Bay_Womb", Vector3(-5.6, 2.8, 6.2), "BAY 2: ARTIFICIAL WOMB R&D", 0.19, Color(0.75, 0.92, 1.0), Vector3(0.0, 180.0, 0.0))

	# 3) NE: Regenerative / Virtual-Cell Bench (world (6.4, -8.0, -19.4) -> regen_lab local (2.4, 0.0, -4.4))
	var regen_spec := _manifest_spec("regen_incubator_bench", "#c5ddd8", 0.38, 0.35)
	var regen_col := Color.html(str(regen_spec["albedo_hex"]))
	var regen_bench := Node3D.new()
	regen_bench.name = "RegenIncubatorBench"
	regen_bench.position = Vector3(2.4, 0.0, -4.4)
	regen_anchor.add_child(regen_bench)
	var regen_base := _add_static_box(regen_bench, "Regen_Base", Vector3(0.0, 0.46, 0.0), Vector3(1.28, 0.92, 0.62), regen_col, float(regen_spec["roughness"]), float(regen_spec["ao_strength"]), true)
	var regen_inc := _add_static_box(regen_bench, "Regen_Incubator", Vector3(-0.20, 1.18, -0.02), Vector3(0.74, 0.52, 0.52), Color.html("#8ec2b4"), 0.30, 0.32, false)
	var regen_mon := _add_visual_box(regen_bench, "Regen_AssayMonitor", Vector3(0.36, 1.18, -0.06), Vector3(0.42, 0.40, 0.12), Color.html("#264a54"), 0.24, 0.22)
	_register_tier1_slot(
		regen_bench,
		"regen_incubator_bench",
		Vector3.ZERO,
		Vector3(1.28, 1.45, 0.62),
		[_mesh_of(regen_base), _mesh_of(regen_inc), regen_mon],
		0.0
	)
	_add_status_led_strip(regen_bench, "Regen_StatusLed", Vector3(0.0, 1.49, 0.26), Vector3(0.95, 0.08, 0.06), bio_bench_materials["regen_lab"])
	_add_sign(regen_bench, "Sign_RegenBench", Vector3(0.0, 1.86, 0.0), "REGEN & VIRTUAL-CELL BENCH", 0.17, Color(0.72, 1.0, 0.90))
	_register_interactable(
		regen_anchor,
		"regen_bench",
		"bio_labs",
		"Regen & Virtual-Cell Bench",
		"[E] Regen & Virtual-Cell Bench",
		"regen_lab",
		Vector3(2.4, 1.0, -4.4),
		regen_bench,
		"regen"
	)
	_add_sign(parent, "Sign_Bay_Regen", Vector3(5.6, 2.8, -6.2), "BAY 3: REGEN & LONGEVITY LAB", 0.19, Color(0.68, 1.0, 0.88))

	# 4) SE: Diaper Machine Prototype Bench (world (6.4, -8.0, -10.8) -> bio_wing local (6.4, 0.0, 4.2))
	var diaper_spec := _manifest_spec("diaper_machine_m01_gantry", "#d7cfc2", 0.44, 0.40)
	var diaper_col := Color.html(str(diaper_spec["albedo_hex"]))
	var diaper_bench := Node3D.new()
	diaper_bench.name = "DiaperMachineBench"
	diaper_bench.position = Vector3(6.4, 0.0, 4.2)
	parent.add_child(diaper_bench)
	var diaper_base := _add_static_box(diaper_bench, "Diaper_Base", Vector3(0.0, 0.46, 0.0), Vector3(1.38, 0.92, 1.06), diaper_col, float(diaper_spec["roughness"]), float(diaper_spec["ao_strength"]), true)
	var diaper_gl := _add_visual_box(diaper_bench, "Diaper_GantryL", Vector3(-0.58, 1.12, 0.0), Vector3(0.12, 0.40, 0.12), Color.html("#596673"), 0.42, 0.34)
	var diaper_gr := _add_visual_box(diaper_bench, "Diaper_GantryR", Vector3(0.58, 1.12, 0.0), Vector3(0.12, 0.40, 0.12), Color.html("#596673"), 0.42, 0.34)
	var diaper_beam := _add_visual_box(diaper_bench, "Diaper_GantryBeam", Vector3(0.0, 1.28, 0.0), Vector3(1.28, 0.10, 0.16), Color.html("#7c8c99"), 0.36, 0.30)
	var diaper_bin := _add_visual_box(diaper_bench, "Diaper_CartridgeBin", Vector3(0.38, 1.06, 0.20), Vector3(0.42, 0.28, 0.36), Color.html("#a4b8c4"), 0.44, 0.32)
	_register_tier1_slot(
		diaper_bench,
		"diaper_machine_m01_gantry",
		Vector3.ZERO,
		Vector3(1.38, 1.3, 1.06),
		[_mesh_of(diaper_base), diaper_gl, diaper_gr, diaper_beam, diaper_bin],
		PI
	)
	_add_status_led_strip(diaper_bench, "Diaper_StatusLed", Vector3(0.0, 1.34, -0.44), Vector3(1.05, 0.08, 0.06), bio_bench_materials["diaper_bench"])
	_add_sign(diaper_bench, "Sign_DiaperBench", Vector3(0.0, 1.72, 0.0), "DIAPER MACHINE PROTOTYPE BENCH", 0.16, Color(0.88, 0.96, 1.0), Vector3(0.0, 180.0, 0.0))
	_register_interactable(
		parent,
		"diaper_bench",
		"bio_labs",
		"Diaper Machine Prototype Bench",
		"[E] Diaper Machine Prototype Bench",
		"bio_wing",
		Vector3(6.4, 1.0, 4.2),
		diaper_bench,
		"diaper"
	)
	_add_sign(parent, "Sign_Bay_SmartCare", Vector3(5.6, 2.8, 6.2), "BAY 4: BIOMETRIC CARE / DIAPER R&D", 0.18, Color(0.85, 0.95, 1.0), Vector3(0.0, 180.0, 0.0))

	# Bio Wing Telemetry Console at world (0.0, -8.0, -12.5) -> local (0.0, 0.0, 2.5)
	_add_console_kiosk(
		parent,
		"bio_terminal",
		"bio_terminal",
		"Bio & Regen Wing Telemetry",
		"[E] Inspect Bio & Regen Wing",
		"bio_wing",
		Vector3(0.0, 0.0, 2.5),
		Color.html("#3a6e85"),
		Color.html("#7ae5ff")
	)

	_add_room_light(parent, "Light_BioWing", Vector3(0.0, 3.6, 0.0), Color(0.90, 0.97, 1.0), 2.1, 18.0, false)


func _build_kitchen_quarters() -> void:
	# Anchor at (-15, -8, 12); room spans world x in [-21, -9] -> local [-6, 6], world z in [7, 17] -> local [-5, 5]
	var parent: Node3D = _zone_anchors["kitchen"]
	var spec := _manifest_spec("room_kitchen_quarters", "#ddd3c5", 0.72, 0.36)
	var wall_col := Color.html(str(spec["albedo_hex"]))
	var floor_col := Color.html("#8f7e6c")
	var ao := float(spec["ao_strength"])
	var rough := float(spec["roughness"])

	_add_static_box(parent, "Floor_Kitchen", Vector3(0.0, -0.2, 0.0), Vector3(12.0, 0.4, 10.0), floor_col, 0.68, 0.28, true, _ug_floor_material)
	_add_static_box(parent, "Ceil_Kitchen", Vector3(0.0, ROOM_HEIGHT_M + 0.18, 0.0), Vector3(12.2, 0.36, 10.2), Color.html("#cfc5b7"), 0.72, 0.28, false, _ug_ceiling_material)

	_add_wall_z(parent, "Wall_Kitchen_West", -5.0, 5.0, -6.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Kitchen_North", -6.0, 6.0, -5.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Kitchen_South", -6.0, 6.0, 5.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	# East wall at local x = +6.0: world z in [7.0, 7.8] is already covered by Wall_Atrium_W_Mid (no coplanar overlap);
	# doorway spans local z in [-4.2, -0.8] (world z in [7.8, 11.2]), south wing spans local z in [-0.8, 5.0].
	_add_wall_z(parent, "Wall_Kitchen_E_South", -0.8, 5.0, 6.0, ROOM_HEIGHT_M, wall_col, rough, ao)

	# Galley prep counter, cold-chain refrigerator with status LED, dining table & console
	var galley_spec := _manifest_spec("kitchen_galley", "#c9d0d6", 0.36, 0.36)
	var galley := Node3D.new()
	galley.name = "KitchenGalley"
	parent.add_child(galley)
	var kitchen_counter := _add_static_box(galley, "Kitchen_Counter", Vector3(-3.8, 0.46, 3.5), Vector3(2.00, 0.92, 0.66), Color.html("#c9baa5"), 0.48, 0.36, true)
	var kitchen_prep_top := _add_visual_box(galley, "Kitchen_PrepTop", Vector3(-3.8, 0.94, 3.5), Vector3(1.94, 0.05, 0.62), Color.html(str(galley_spec["albedo_hex"])), float(galley_spec["roughness"]), 0.24)
	var kitchen_hob := _add_visual_box(galley, "Kitchen_InductionHob", Vector3(-3.3, 0.98, 3.5), Vector3(0.68, 0.04, 0.48), Color.html("#2d353d"), 0.26, 0.18)
	_register_tier1_slot(
		galley,
		"kitchen_galley",
		Vector3(-3.8, 0.0, 3.5),
		Vector3(2.00, 1.1, 0.66),
		[_mesh_of(kitchen_counter), kitchen_prep_top, kitchen_hob],
		PI
	)
	_add_static_box(galley, "Kitchen_ColdChainFridge", Vector3(-4.8, 1.05, 1.4), Vector3(1.05, 2.1, 0.95), Color.html("#d4dce2"), 0.34, 0.36, true)
	_add_status_led_strip(galley, "Kitchen_FridgeStatusLight", Vector3(-4.24, 1.82, 1.4), Vector3(0.06, 0.14, 0.72), kitchen_fridge_material)
	_add_sign(galley, "Sign_KitchenFridge", Vector3(-4.22, 2.28, 1.4), "COLD-CHAIN FRIDGE", 0.15, Color(0.75, 0.96, 1.0), Vector3(0.0, 90.0, 0.0))

	_add_static_box(parent, "Living_Table", Vector3(-2.5, 0.39, -1.6), Vector3(2.2, 0.78, 1.1), Color.html("#9c7c5c"), 0.56, 0.36, true)

	_add_console_kiosk(
		parent,
		"kitchen_counter",
		"kitchen_counter",
		"Kitchen & Nutrition Console",
		"[E] Kitchen & Nutrition Galley",
		"kitchen",
		Vector3(0.0, 0.0, 2.5),
		Color.html("#7a624a"),
		Color.html("#ffe2a8"),
		"kitchen"
	)
	_add_status_led_strip(parent, "Kitchen_ConsoleFridgeLed", Vector3(0.0, 1.36, 2.5), Vector3(0.78, 0.08, 0.08), kitchen_fridge_material)

	_add_sign(parent, "Sign_Kitchen", Vector3(0.0, 3.55, 4.7), "KITCHEN & LIVING HALL", 0.22, Color(1.0, 0.93, 0.78), Vector3(0.0, 180.0, 0.0))
	_add_room_light(parent, "Light_Kitchen", Vector3(0.0, 3.6, 0.0), Color(1.0, 0.91, 0.78), 1.8, 14.0, false)


func _build_satellite_desk() -> void:
	# Anchor at (0, -8, 13); room spans world x in [-7.2, 7.2] -> local [-7.2, 7.2], world z in [9.5, 17.5] -> local [-3.5, 4.5]
	var parent: Node3D = _zone_anchors["satellite_desk"]
	var spec := _manifest_spec("room_satellite_comms", "#b6c2cc", 0.60, 0.40)
	var wall_col := Color.html(str(spec["albedo_hex"]))
	var floor_col := Color.html("#4c5966")
	var ao := float(spec["ao_strength"])
	var rough := float(spec["roughness"])

	_add_static_box(parent, "Floor_SatDesk", Vector3(0.0, -0.2, 0.5), Vector3(14.4, 0.4, 8.0), floor_col, 0.58, 0.30, true, _ug_floor_material)
	_add_static_box(parent, "Ceil_SatDesk", Vector3(0.0, ROOM_HEIGHT_M + 0.18, 0.5), Vector3(14.6, 0.36, 8.2), Color.html("#a4b0ba"), 0.68, 0.30, false, _ug_ceiling_material)

	_add_wall_z(parent, "Wall_Sat_West", -3.5, 4.5, -7.2, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_z(parent, "Wall_Sat_East", -3.5, 4.5, 7.2, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Sat_South", -7.2, 7.2, 4.5, ROOM_HEIGHT_M, wall_col, rough, ao)

	# Comms server rack & freelance workstation desk
	_add_static_box(parent, "Sat_ServerRack_W", Vector3(-5.2, 1.05, 2.8), Vector3(1.1, 2.1, 0.9), Color.html("#2c3845"), 0.46, 0.44, true)
	_add_static_box(parent, "Sat_ServerRack_E", Vector3(5.2, 1.05, 2.8), Vector3(1.1, 2.1, 0.9), Color.html("#2c3845"), 0.46, 0.44, true)

	_add_console_kiosk(
		parent,
		"satellite_desk",
		"satellite_desk",
		"Satellite Comms & Freelance Desk",
		"[E] Open Satellite Freelance Desk",
		"satellite_desk",
		Vector3(0.0, 0.0, 1.5),
		Color.html("#2b547e"),
		Color.html("#66d9ff")
	)

	_add_sign(parent, "Sign_SatDesk", Vector3(0.0, 3.55, 4.2), "SATELLITE COMMS & FREELANCE DESK", 0.22, Color(0.65, 0.90, 1.0), Vector3(0.0, 180.0, 0.0))
	_add_room_light(parent, "Light_SatDesk", Vector3(0.0, 3.6, 0.5), Color(0.85, 0.94, 1.0), 1.8, 14.0, false)


func _build_utility_core() -> void:
	# Anchor at (15, -8, 12); room spans world x in [9, 21] -> local [-6, 6], world z in [7, 17] -> local [-5, 5]
	var parent: Node3D = _zone_anchors["utility_core"]
	var spec := _manifest_spec("room_utility_core", "#9ca4ac", 0.75, 0.46)
	var wall_col := Color.html(str(spec["albedo_hex"]))
	var floor_col := Color.html("#525860")
	var ao := float(spec["ao_strength"])
	var rough := float(spec["roughness"])

	_add_static_box(parent, "Floor_Utility", Vector3(0.0, -0.2, 0.0), Vector3(12.0, 0.4, 10.0), floor_col, 0.72, 0.34, true, _ug_floor_material)
	_add_static_box(parent, "Ceil_Utility", Vector3(0.0, ROOM_HEIGHT_M + 0.18, 0.0), Vector3(12.2, 0.36, 10.2), Color.html("#8c949c"), 0.76, 0.34, false, _ug_ceiling_material)

	_add_wall_z(parent, "Wall_Utility_East", -5.0, 5.0, 6.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Utility_North", -6.0, 6.0, -5.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	_add_wall_x(parent, "Wall_Utility_South", -6.0, 6.0, 5.0, ROOM_HEIGHT_M, wall_col, rough, ao)
	# West wall at local x = -6.0: world z in [7.0, 7.8] is already covered by Wall_Atrium_E_Mid (no coplanar overlap);
	# doorway spans local z in [-4.2, -0.8] (world z in [7.8, 11.2]), south wing spans local z in [-0.8, 5.0].
	_add_wall_z(parent, "Wall_Utility_W_South", -0.8, 5.0, -6.0, ROOM_HEIGHT_M, wall_col, rough, ao)

	# Subsurface LiFePO4 battery bank & HVAC air scrubber units
	var util_batt := _add_static_box(parent, "Util_BatteryBank", Vector3(3.8, 1.0, -2.2), Vector3(1.2, 2.0, 3.6), Color.html("#3c4f65"), 0.48, 0.42, true)
	for bz in [-1.15, 0.0, 1.15]:
		_register_tier1_slot(
			util_batt,
			"battery_cabinet_20kwh",
			Vector3(0.0, -1.0, bz),
			Vector3(1.1, 2.0, 1.1),
			[_mesh_of(util_batt)],
			-PI * 0.5
		)
	var util_scrubber := _add_static_box(parent, "Util_HvacScrubber", Vector3(3.8, 0.9, 2.6), Vector3(1.4, 1.8, 1.4), Color.html("#7b8994"), 0.52, 0.42, true)
	_register_tier1_slot(
		util_scrubber,
		"air_scrubber_unit",
		Vector3(0.0, -0.9, 0.0),
		Vector3(1.3, 1.8, 1.2),
		[_mesh_of(util_scrubber)],
		-PI * 0.5
	)

	_add_console_kiosk(
		parent,
		"utility_panel",
		"utility_panel",
		"Utility Core Breaker & HVAC Panel",
		"[E] Inspect Utility Core",
		"utility_core",
		Vector3(0.0, 0.0, 2.5),
		Color.html("#5c636b"),
		Color.html("#ffa64d")
	)

	_add_sign(parent, "Sign_Utility", Vector3(0.0, 3.55, 4.7), "SUBSURFACE UTILITY CORE", 0.22, Color(1.0, 0.85, 0.55), Vector3(0.0, 180.0, 0.0))
	_add_room_light(parent, "Light_Utility", Vector3(0.0, 3.6, 0.0), Color(0.95, 0.92, 0.85), 1.7, 14.0, false)


func _build_underground_ceiling_lights() -> void:
	var fixture_positions: Array[Transform3D] = []
	for pos in [
		Vector3(-4.0, UNDERGROUND_Y + ATRIUM_HEIGHT_M - 0.14, -3.0),
		Vector3(4.0, UNDERGROUND_Y + ATRIUM_HEIGHT_M - 0.14, -3.0),
		Vector3(-4.0, UNDERGROUND_Y + ATRIUM_HEIGHT_M - 0.14, 3.5),
		Vector3(4.0, UNDERGROUND_Y + ATRIUM_HEIGHT_M - 0.14, 3.5),
		Vector3(-16.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, -2.5),
		Vector3(-16.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, 2.5),
		Vector3(16.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, -2.5),
		Vector3(16.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, 2.5),
		Vector3(16.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, -12.0),
		Vector3(-4.5, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, -15.0),
		Vector3(4.5, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, -15.0),
		Vector3(0.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, -15.0),
		Vector3(-15.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, 12.0),
		Vector3(0.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, 13.0),
		Vector3(15.0, UNDERGROUND_Y + ROOM_HEIGHT_M - 0.14, 12.0),
		Vector3(0.0, UNDERGROUND_Y + ATRIUM_HEIGHT_M - 0.14, 0.0),
	]:
		fixture_positions.append(Transform3D(Basis.IDENTITY, pos))

	var light_mat := StandardMaterial3D.new()
	light_mat.vertex_color_use_as_albedo = true
	light_mat.albedo_color = Color(0.95, 0.98, 1.0)
	light_mat.roughness = 0.25
	light_mat.emission_enabled = true
	light_mat.emission = Color(0.92, 0.96, 1.0)
	light_mat.emission_energy_multiplier = 1.6
	_add_multimesh_boxes_with_material(
		_underground_root,
		"MM_CeilingLightFixtures",
		Vector3(1.6, 0.10, 0.45),
		0.15,
		fixture_positions,
		light_mat,
		false
	)


func _build_vertical_access_shaft() -> void:
	# Shaft centered at world (0.0, _, 8.0), 2.4m x 2.4m opening (x in [-1.2, 1.2], z in [6.8, 9.2])
	var parent: Node3D = _zone_anchors["surface_shaft"]
	var shaft_col := Color.html("#727d87")

	# Concrete shaft collar walls from y = -3.6 (local y = +4.4) up to y = 0.0 (local y = +8.0)
	var collar_h := 3.6
	var collar_mid_y := 4.4 + collar_h * 0.5
	_add_static_box(parent, "ShaftWall_North", Vector3(0.0, collar_mid_y, -1.35), Vector3(2.9, collar_h, 0.30), shaft_col, 0.72, 0.45, false, _ug_wall_material)
	_add_static_box(parent, "ShaftWall_South", Vector3(0.0, collar_mid_y, 1.35), Vector3(2.9, collar_h, 0.30), shaft_col, 0.72, 0.45, false, _ug_wall_material)
	_add_static_box(parent, "ShaftWall_West", Vector3(-1.35, collar_mid_y, 0.0), Vector3(0.30, collar_h, 2.4), shaft_col, 0.72, 0.45, false, _ug_wall_material)
	_add_static_box(parent, "ShaftWall_East", Vector3(1.35, collar_mid_y, 0.0), Vector3(0.30, collar_h, 2.4), shaft_col, 0.72, 0.45, false, _ug_wall_material)

	# 4 slender steel support columns framing the atrium shaft bay without blocking north-south foot traffic
	for sx in [-1.28, 1.28]:
		for sz in [-1.28, 1.28]:
			_add_static_box(parent, "ShaftColumn_%.0f_%.0f" % [sx * 10.0, sz * 10.0], Vector3(sx, 2.2, sz), Vector3(0.18, 4.4, 0.18), Color.html("#4e5a66"), 0.48, 0.40, false)

	# Climbable steel ladder mounted along inner east face (local x = 1.12, facing -X) spanning y = -8.0 .. 0.0.
	# Climber column at world (0.66, y, 8.0) keeps 0.42 m capsule cleanly clear of all 4 shaft collar walls
	# while the trigger volume (x in [0.60, 1.16]) never abducts players walking south down the x = 0.0 atrium centerline.
	_build_ladder_structure(
		parent,
		"SurfaceAccessShaftLadder",
		"surface_shaft_ladder",
		"Climb to Surface",
		Vector3(1.12, 0.0, 0.0),
		8.0,
		Vector3(-1.0, 0.0, 0.0),
		Vector3(0.0, 0.05, 6.25),
		Vector3(0.0, -8.0, 6.25),
		"surface_shaft",
		0.46,
		0.24,
		Vector2(0.56, 0.86)
	)

	# Register top & bottom ladder interactables for HUD prompts
	_register_interactable(
		parent,
		"surface_shaft_ladder",
		"ladder",
		"Surface Access Shaft",
		"[E] Climb to Surface",
		"surface_shaft",
		Vector3(0.0, 1.0, 0.0)
	)
	_register_interactable(
		_zone_anchors["surface_yard"],
		"surface_hatch_ladder",
		"ladder",
		"Underground Access Hatch",
		"[E] Climb Underground",
		"surface_yard",
		Vector3(0.0, 0.8, 0.0)
	)


func _build_surface_parcel() -> void:
	var yard: Node3D = _zone_anchors["surface_yard"]  # world (0, 0, 8)
	var earth_cfg := BiomeConfig.get_biome(BiomeConfig.DEFAULT_BIOME_ID)
	var grass_col := Color.html(str(earth_cfg.get("ground_hex", "#3f5938")))
	var gravel_col := Color.html("#8c887d")

	# Dedicated biome-swappable surface ground material (keeps vertex_color_use_as_albedo = true for AO ArrayMesh)
	_surface_ground_material = StandardMaterial3D.new()
	_surface_ground_material.vertex_color_use_as_albedo = true
	_surface_ground_material.albedo_color = grass_col
	_surface_ground_material.roughness = 0.85
	_surface_ground_material.metallic = 0.08

	# 80 m x 80 m surface ground slab built as 4 static boxes around the 2.4m x 2.4m hatch cutout at world (0, 0, 8)
	# Cutout occupies world x in [-1.2, 1.2], z in [6.8, 9.2].
	# North panel: world x in [-40, 40], z in [-40, 6.8] (width 80, depth 46.8, center z = -16.6)
	var g_north := _add_static_box(_surface_root, "Ground_North", Vector3(0.0, -0.2, -16.6), Vector3(80.0, 0.4, 46.8), grass_col, 0.85, 0.25, true)
	# South panel: world x in [-40, 40], z in [9.2, 40] (width 80, depth 30.8, center z = 24.6)
	var g_south := _add_static_box(_surface_root, "Ground_South", Vector3(0.0, -0.2, 24.6), Vector3(80.0, 0.4, 30.8), grass_col, 0.85, 0.25, true)
	# West strip beside hatch: world x in [-40, -1.2], z in [6.8, 9.2] (width 38.8, depth 2.4, center x = -20.6)
	var g_west := _add_static_box(_surface_root, "Ground_HatchWest", Vector3(-20.6, -0.2, 8.0), Vector3(38.8, 0.4, 2.4), grass_col, 0.85, 0.25, true)
	# East strip beside hatch: world x in [1.2, 40], z in [6.8, 9.2] (width 38.8, depth 2.4, center x = 20.6)
	var g_east := _add_static_box(_surface_root, "Ground_HatchEast", Vector3(20.6, -0.2, 8.0), Vector3(38.8, 0.4, 2.4), grass_col, 0.85, 0.25, true)
	for g_slab in [g_north, g_south, g_west, g_east]:
		var g_mi := _mesh_of(g_slab)
		if g_mi != null:
			g_mi.material_override = _surface_ground_material

	# Gravel access drive leading south from hatch house to Gig Gate at (0, 0, 32)
	_add_static_box(yard, "GravelDriveway", Vector3(0.0, 0.02, 13.0), Vector3(4.2, 0.04, 22.0), gravel_col, 0.90, 0.20, false)

	# Concealed Hatch House sheltering (0, 0, 8) with carved open north doorway (-Z) & open central shaft floor
	var shed_col := Color.html("#5c6b57")
	var roof_col := Color.html("#465242")
	var hh_west := _add_static_box(yard, "HatchHouse_West", Vector3(-1.82, 1.5, 0.0), Vector3(0.32, 3.0, 3.88), shed_col, 0.78, 0.42, true)
	var hh_east := _add_static_box(yard, "HatchHouse_East", Vector3(1.82, 1.5, 0.0), Vector3(0.32, 3.0, 3.88), shed_col, 0.78, 0.42, true)
	var hh_south := _add_static_box(yard, "HatchHouse_South", Vector3(0.0, 1.5, 1.80), Vector3(3.96, 3.0, 0.32), shed_col, 0.78, 0.42, true)
	var hh_roof := _add_static_box(yard, "HatchHouse_Roof", Vector3(0.0, 3.12, 0.0), Vector3(4.56, 0.24, 4.08), roof_col, 0.74, 0.36, true)
	_register_tier1_slot(
		yard,
		"surface_hatch_house",
		Vector3.ZERO,
		Vector3(4.54, 3.2, 4.07),
		[_mesh_of(hh_west), _mesh_of(hh_east), _mesh_of(hh_south), _mesh_of(hh_roof)],
		0.0
	)
	_hatch_house_sign_label = _add_sign(yard, "Sign_HatchHouse", Vector3(0.0, 2.86, -2.14), "CONCEALED HATCH HOUSE (TO LAB)", 0.20, Color(0.92, 0.96, 0.88), Vector3(0.0, 180.0, 0.0))
	_surface_title_label = _add_sign(yard, "SurfaceTitle", Vector3(0.0, 3.88, -2.72), str(earth_cfg.get("surface_title", "CONCEALED FLORIDA SURFACE PARCEL")), 0.24, Color(0.92, 0.98, 0.94), Vector3(0.0, 180.0, 0.0))

	# Climbable Surface Utility Shed at world (-7.5, 0.0, -3.0) -> yard local (-7.5, 0.0, -11.0)
	var shed_pos := Vector3(-7.5, 0.0, -11.0)
	var shed_node := Node3D.new()
	shed_node.name = "ClimbableUtilityShed"
	shed_node.position = shed_pos
	yard.add_child(shed_node)
	# Shed body (aligned tightly to Tier-1 surface_shed_module 3.18 x 3.20 x 3.70 m) with flat climbable roof at y = 3.2!
	var shed_body := _add_static_box(shed_node, "Shed_Body", Vector3(0.0, 1.55, 0.0), Vector3(3.2, 3.1, 3.7), shed_col, 0.78, 0.45, true)
	var shed_flat_roof := _add_static_box(shed_node, "Shed_FlatRoof", Vector3(0.0, 3.15, 0.0), Vector3(3.4, 0.10, 3.9), Color.html("#525e50"), 0.72, 0.32, true)
	# Rotate PI so framed front doorway faces the clear north (-Z) wall away from UtilityShedRoofLadder at +Z.
	_register_tier1_slot(
		shed_node,
		"surface_shed_module",
		Vector3.ZERO,
		Vector3(3.2, 3.2, 3.7),
		[_mesh_of(shed_body), _mesh_of(shed_flat_roof)],
		PI
	)
	# Exterior Climbable Ladder mounted outside the south roof overhang (eave ends at local z = +1.95;
	# rungs sit on standoffs at local z = +2.12, climber column at local z = +2.58 -> world (-7.5, y, -0.42),
	# leaving 0.21 m clear margin between the 0.42 m capsule and the roof eave across the full climb!).
	_build_ladder_structure(
		shed_node,
		"UtilityShedRoofLadder",
		"shed_roof_ladder",
		"Climb Utility Shed Roof",
		Vector3(0.0, 0.0, 2.12),
		3.2,
		Vector3(0.0, 0.0, 1.0),
		Vector3(-7.5, 3.22, -1.35),
		Vector3(-7.5, 0.0, -0.25),
		"surface_yard",
		0.46,
		0.46,
		Vector2(0.86, 0.60)
	)
	# Mantleable supply crate & step ledge flush against the east wall (x = 1.60) so players can parkour/mantle onto roof!
	_add_mantle_crate(shed_node, "Shed_MantleCrate_Low", Vector3(2.25, 0.0, 0.8), Vector3(1.3, 1.15, 1.3), Color.html("#7c6a52"), Vector3(2.25, 0.0, 2.3))
	_add_mantle_crate(shed_node, "Shed_MantleLedge_Mid", Vector3(2.25, 0.0, -0.7), Vector3(1.3, 2.15, 1.3), Color.html("#6a5e4d"), Vector3(2.25, 1.15, 0.8))

	# Surface Energy & Water Cluster at world (8..12, 0, -2..2) -> yard local (8..12, 0, -10..-6)
	var surf_batt := _add_static_box(yard, "Surface_BatteryShelter", Vector3(8.5, 1.2, -10.0), Vector3(2.9, 2.4, 1.45), Color.html("#3c4f65"), 0.50, 0.40, true)
	for bx in [-0.85, 0.85]:
		_register_tier1_slot(
			surf_batt,
			"battery_cabinet_20kwh",
			Vector3(bx, -1.2, 0.0),
			Vector3(1.5, 2.4, 1.45),
			[_mesh_of(surf_batt)],
			0.0
		)
	_add_static_box(yard, "Surface_Generator25kW", Vector3(12.2, 0.85, -9.8), Vector3(2.4, 1.7, 1.4), Color.html("#b57326"), 0.48, 0.42, true)
	var surf_cistern := _add_static_box(yard, "Surface_WaterCistern", Vector3(8.5, 1.1, -6.5), Vector3(2.2, 2.2, 2.2), Color.html("#2f6f8f"), 0.42, 0.38, true)
	_register_tier1_slot(
		surf_cistern,
		"water_cistern_200l",
		Vector3(0.0, -1.1, 0.0),
		Vector3(2.2, 2.2, 2.2),
		[_mesh_of(surf_cistern)],
		0.0
	)
	_add_static_box(yard, "Surface_WeatherMast", Vector3(12.2, 3.0, -6.5), Vector3(0.18, 6.0, 0.18), Color.html("#c4cbd2"), 0.40, 0.30, false)

	# Concealed Solar Array (MultiMeshInstance3D: 2 rows x 6 tilted panels = 12 instances)
	var solar_transforms: Array[Transform3D] = []
	var solar_positions: Array[Vector3] = []
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(22.0))
	for row_z in [-24.0, -28.0]:
		for i in range(6):
			var sx := -13.5 + float(i) * 5.4
			solar_transforms.append(Transform3D(tilt, Vector3(sx, 0.72, row_z)))
			solar_positions.append(Vector3(sx, 0.0, row_z))
	var mm_solar := _add_multimesh_boxes(_surface_root, "MM_SurfaceSolarPanels", Vector3(4.6, 0.14, 2.1), Color.html("#1f334d"), 0.26, 0.34, solar_transforms, false)
	for idx in range(solar_positions.size()):
		var sp: Vector3 = solar_positions[idx]
		_register_tier1_slot(
			_surface_root,
			"solar_panel_row_5kw",
			sp,
			Vector3(4.8, 1.65, 2.2),
			[mm_solar],
			0.0
		)
		# Per-bay collider matching the uniformly fitted 3.50 x 1.65 x 1.69 m 4-panel bay
		# so the five 1.85 m service walkways between bays remain genuinely walkable.
		_add_collision_only_box(
			_surface_root,
			"Col_SolarBay_%d" % idx,
			sp + Vector3(0.0, 0.825, 0.0),
			Vector3(3.55, 1.65, 1.75)
		)

	# Surface Specialized Zones (all aligned to RobotFleetSim.ZONE_WAYPOINTS)
	_build_surface_animal_pen()
	_build_surface_sports_court()
	_build_surface_gym_rack()
	_build_surface_drone_pad()
	_build_surface_gig_gate()
	_build_surface_perimeter_trees_and_fence()
	_build_offworld_surface_rig()


func _build_surface_animal_pen() -> void:
	# Anchor at (-18, 0, -10); doorway surface_animal_pen at (-14, 0, -6) -> local (4, 0, 4)
	var parent: Node3D = _zone_anchors["animal_pen"]
	var fence_col := Color.html("#7c6244")
	var shelter_spec := _manifest_spec("animal_pen_shelter", "#7c654d", 0.78, 0.42)
	var shelter_col := Color.html(str(shelter_spec["albedo_hex"]))
	_add_static_box(parent, "AnimalPen_Pad", Vector3(0.0, 0.02, 0.0), Vector3(11.0, 0.04, 9.0), Color.html("#6e6b4f"), 0.90, 0.22, true)
	_add_static_box(parent, "AnimalPen_FenceN", Vector3(0.0, 0.6, -4.5), Vector3(11.0, 1.2, 0.18), fence_col, 0.80, 0.36, true)
	_add_static_box(parent, "AnimalPen_FenceW", Vector3(-5.5, 0.6, 0.0), Vector3(0.18, 1.2, 9.0), fence_col, 0.80, 0.36, true)
	_add_static_box(parent, "AnimalPen_FenceS", Vector3(-1.5, 0.6, 4.5), Vector3(8.0, 1.2, 0.18), fence_col, 0.80, 0.36, true)

	# Open-front AnimalPen_Shelter centered at world (-20.2, 0.0, -12.0) -> local (-2.2, 0.0, -2.0);
	# open South (+Z) bay allows Rover-01, Clover-02, and the player to walk cleanly into the ground-level interior.
	var shelter := Node3D.new()
	shelter.name = "AnimalPen_Shelter"
	shelter.position = Vector3(-2.2, 0.0, -2.0)
	parent.add_child(shelter)
	var shelter_tier0: Array[Node3D] = []
	var sh_roof := _add_static_box(shelter, "Shelter_Roof", Vector3(0.0, 2.12, 0.0), Vector3(3.44, 0.16, 2.52), Color.html("#594734"), 0.74, 0.36, false)
	var sh_wbn := _add_static_box(shelter, "Shelter_WindbreakN", Vector3(0.0, 1.05, -1.18), Vector3(3.40, 2.1, 0.16), shelter_col, 0.78, 0.40, true)
	var sh_wbw := _add_static_box(shelter, "Shelter_WindbreakW", Vector3(-1.62, 1.05, 0.0), Vector3(0.18, 2.1, 2.36), shelter_col, 0.78, 0.40, true)
	var sh_wbe := _add_static_box(shelter, "Shelter_WindbreakE", Vector3(1.62, 1.05, 0.0), Vector3(0.18, 2.1, 2.36), shelter_col, 0.78, 0.40, true)
	# Slim South front-jamb wing walls matching the Tier-1 cedar framing while keeping central 2.14 m doorway wide open.
	var sh_jamb_w := _add_static_box(shelter, "Shelter_FrontJambW", Vector3(-1.32, 1.05, 0.90), Vector3(0.60, 2.1, 0.16), shelter_col, 0.78, 0.40, true)
	var sh_jamb_e := _add_static_box(shelter, "Shelter_FrontJambE", Vector3(1.37, 1.05, 0.90), Vector3(0.50, 2.1, 0.16), shelter_col, 0.78, 0.40, true)
	shelter_tier0.append(_mesh_of(sh_roof))
	shelter_tier0.append(_mesh_of(sh_wbn))
	shelter_tier0.append(_mesh_of(sh_wbw))
	shelter_tier0.append(_mesh_of(sh_wbe))
	shelter_tier0.append(_mesh_of(sh_jamb_w))
	shelter_tier0.append(_mesh_of(sh_jamb_e))
	for px in [-1.62, 1.62]:
		for pz in [-1.18, 1.18]:
			var sh_post := _add_static_box(shelter, "Shelter_Post_%.0f_%.0f" % [px * 10.0, pz * 10.0], Vector3(px, 1.05, pz), Vector3(0.18, 2.1, 0.18), fence_col, 0.78, 0.38, true)
			shelter_tier0.append(_mesh_of(sh_post))
	_register_tier1_slot(
		shelter,
		"animal_pen_shelter",
		Vector3.ZERO,
		Vector3(3.44, 2.2, 2.52),
		shelter_tier0,
		0.0
	)

	# Interactable gate console north of doorway (-14, 0, -6) at local (4.4, 0.0, 1.4) -> world (-13.6, 0.0, -8.6)
	_add_console_kiosk(
		parent,
		"animal_pen",
		"activities",
		"Animal Training Pen",
		"[E] Animal Training Pen",
		"animal_pen",
		Vector3(4.4, 0.0, 1.4),
		Color.html("#69543c"),
		Color.html("#a4f5a4"),
		"animals"
	)
	_add_sign(parent, "Sign_AnimalPen", Vector3(0.0, 2.3, -4.3), "ANIMAL TRAINING PEN", 0.22, Color(0.95, 0.92, 0.78))


func _build_surface_sports_court() -> void:
	# Anchor at (18, 0, -12); doorway surface_sports_court at (14, 0, -8) -> local (-4, 0, 4)
	var parent: Node3D = _zone_anchors["sports_court"]
	_add_static_box(parent, "SportsCourt_Slab", Vector3(0.0, 0.03, 0.0), Vector3(12.0, 0.06, 15.6), Color.html("#2f684e"), 0.76, 0.22, true)
	# Offset net to local z = -2.2 with nav_source = true so ZONE_WAYPOINTS["sports_court"] at local (0, 0, 0)
	# stays 2.2 m clear on unobstructed court floor and NavMesh routes cleanly around the net.
	_add_static_box(parent, "SportsCourt_Net", Vector3(0.0, 0.55, -2.2), Vector3(8.4, 0.9, 0.08), Color.html("#e4eaef"), 0.55, 0.25, true)

	# Open U-frame soccer goalposts on north (world z = -19.2) and south (world z = -4.8) ends
	var goal_col := Color.html("#dfe5eb")
	for goal_spec in [
		{"name": "SportsCourt_GoalN", "z": -7.2},
		{"name": "SportsCourt_GoalS", "z": 7.2},
	]:
		var goal := Node3D.new()
		goal.name = str(goal_spec["name"])
		goal.position = Vector3(0.0, 0.0, float(goal_spec["z"]))
		parent.add_child(goal)
		_add_static_box(goal, "Post_L", Vector3(-1.65, 0.98, 0.0), Vector3(0.14, 1.96, 0.14), goal_col, 0.42, 0.28, true)
		_add_static_box(goal, "Post_R", Vector3(1.65, 0.98, 0.0), Vector3(0.14, 1.96, 0.14), goal_col, 0.42, 0.28, true)
		_add_static_box(goal, "Crossbar", Vector3(0.0, 1.95, 0.0), Vector3(3.44, 0.14, 0.14), goal_col, 0.42, 0.26, false)

	# Interactable court scoreboard kiosk clear of waypoint (18, 0, -12), net, and doorway (14, 0, -8)
	_add_console_kiosk(
		parent,
		"sports_court",
		"activities",
		"Sports Court (Soccer / Tennis)",
		"[E] Sports Court (Soccer / Tennis)",
		"sports_court",
		Vector3(-5.2, 0.0, 0.8),
		Color.html("#2d5e48"),
		Color.html("#c8ff7a"),
		"sports"
	)
	_add_sign(parent, "Sign_SportsCourt", Vector3(0.0, 2.5, -7.3), "SOCCER & TENNIS COURT", 0.22, Color(0.88, 1.0, 0.92))


func _build_surface_gym_rack() -> void:
	# Anchor at (14, 0, 10); doorway surface_gym_rack at (10, 0, 9) -> local (-4, 0, -1)
	# Interactive WeightliftingRig3D occupies world (14, 0, 12) -> local (0, 0, 2)
	var parent: Node3D = _zone_anchors["gym_rack"]
	_add_static_box(parent, "Gym_RubberMat", Vector3(0.0, 0.03, 0.8), Vector3(5.6, 0.06, 5.6), Color.html("#2f343a"), 0.82, 0.26, true)
	var gym_l := _add_static_box(parent, "Gym_PowerRack_L", Vector3(-1.02, 1.16, -1.15), Vector3(0.14, 2.2, 1.44), Color.html("#363d45"), 0.46, 0.40, true)
	var gym_r := _add_static_box(parent, "Gym_PowerRack_R", Vector3(1.02, 1.16, -1.15), Vector3(0.14, 2.2, 1.44), Color.html("#363d45"), 0.46, 0.40, true)
	var gym_bar := _add_static_box(parent, "Gym_Barbell", Vector3(0.0, 1.35, -1.15), Vector3(2.14, 0.08, 0.08), Color.html("#c4cbd4"), 0.30, 0.20, false)
	_register_tier1_slot(
		parent,
		"weightlifting_rack",
		Vector3(0.0, 0.06, -1.15),
		Vector3(2.14, 2.2, 1.49),
		[_mesh_of(gym_l), _mesh_of(gym_r), _mesh_of(gym_bar)],
		0.0
	)

	_add_console_kiosk(
		parent,
		"gym_rack",
		"activities",
		"Weightlifting Rack",
		"[E] Weightlifting Rack",
		"gym_rack",
		Vector3(-2.2, 0.0, 1.4),
		Color.html("#464e57"),
		Color.html("#ffbe5c"),
		"gym"
	)
	_add_sign(parent, "Sign_GymRack", Vector3(0.0, 2.6, -2.0), "OUTDOOR WEIGHTLIFTING RACK", 0.20, Color(1.0, 0.85, 0.62))


func _build_surface_drone_pad() -> void:
	# Anchor at (-14, 0, 12); doorway surface_drone_pad at (-10, 0, 10.5) -> local (4, 0, -1.5)
	var parent: Node3D = _zone_anchors["drone_pad"]
	_add_static_box(parent, "DronePad_Concrete", Vector3(0.0, 0.06, 0.0), Vector3(6.4, 0.12, 6.4), Color.html("#6e757d"), 0.72, 0.32, true)
	_add_static_box(parent, "DronePad_Stripe", Vector3(0.0, 0.13, 0.0), Vector3(4.2, 0.02, 0.45), Color.html("#e5b832"), 0.50, 0.18, false)
	_add_sign(parent, "Sign_DronePad", Vector3(0.0, 2.0, 3.4), "FOLLOW-ME DRONE LAUNCH PAD", 0.20, Color(1.0, 0.92, 0.52), Vector3(0.0, 180.0, 0.0))


func _build_surface_gig_gate() -> void:
	# Anchor at (0, 0, 32); doorway surface_gig_gate at (0, 0, 28) -> local (0, 0, -4)
	var parent: Node3D = _zone_anchors["gig_gate"]
	var post_col := Color.html("#4c565e")
	_add_static_box(parent, "GigGate_PostWest", Vector3(-2.6, 1.5, 0.0), Vector3(0.45, 3.0, 0.45), post_col, 0.62, 0.42, true)
	_add_static_box(parent, "GigGate_PostEast", Vector3(2.6, 1.5, 0.0), Vector3(0.45, 3.0, 0.45), post_col, 0.62, 0.42, true)
	_add_static_box(parent, "GigGate_Arch", Vector3(0.0, 3.05, 0.0), Vector3(5.8, 0.35, 0.45), post_col, 0.62, 0.40, false)

	_add_console_kiosk(
		parent,
		"gig_gate",
		"gig_gate",
		"Off-Site Surface Gig Gate",
		"[E] Open Surface Gig Gate",
		"gig_gate",
		Vector3(2.1, 0.0, -0.8),
		Color.html("#3d5a45"),
		Color.html("#98ff98")
	)
	_add_sign(parent, "Sign_GigGate", Vector3(0.0, 3.4, -0.25), "OFF-SITE GIG ACCESS GATE", 0.24, Color(0.95, 0.96, 0.85), Vector3(0.0, 180.0, 0.0))


func _build_surface_perimeter_trees_and_fence() -> void:
	var post_transforms: Array[Transform3D] = []
	var tree_transforms: Array[Transform3D] = []
	var step := 8.0
	var x := -36.0
	while x <= 36.0:
		# North fence & trees
		post_transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, 0.0, -37.5)))
		tree_transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, 0.0, -35.0)))
		# South fence (leave driveway gap near x in [-4, 4] for gig gate)
		if absf(x) > 4.5:
			post_transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, 0.0, 37.5)))
			tree_transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, 0.0, 35.0)))
		x += step

	var z := -28.0
	while z <= 28.0:
		post_transforms.append(Transform3D(Basis.IDENTITY, Vector3(-37.5, 0.0, z)))
		post_transforms.append(Transform3D(Basis.IDENTITY, Vector3(37.5, 0.0, z)))
		tree_transforms.append(Transform3D(Basis.IDENTITY, Vector3(-35.2, 0.0, z)))
		tree_transforms.append(Transform3D(Basis.IDENTITY, Vector3(35.2, 0.0, z)))
		z += step

	_add_multimesh_boxes(_surface_root, "MM_PerimeterFencePosts", Vector3(0.22, 1.6, 0.22), Color.html("#695843"), 0.82, 0.40, post_transforms, true)

	# Perimeter wooded berm container (hidden on pressurized off-world biomes and on "low" quality)
	var trees_group := Node3D.new()
	trees_group.name = "MM_WoodedBermTrees"
	trees_group.add_to_group("quality_detail_prop")
	_surface_root.add_child(trees_group)
	_detail_prop_nodes.append(trees_group)
	_earth_foliage_nodes.append(trees_group)

	var mm_trees_blockout := _add_multimesh_boxes(
		trees_group,
		"MM_WoodedBermTrees_Blockout",
		Vector3(2.8, 5.4, 2.8),
		Color.html("#2f5233"),
		0.84,
		0.45,
		tree_transforms,
		true
	)

	# 16 sculpted Florida slash pines framing the parcel perimeter well clear of all buildings, roads, pens & solar rows
	var hero_pine_specs := [
		{"pos": Vector3(-28.0, 0.0, -35.0), "yaw": 0.25},
		{"pos": Vector3(-16.0, 0.0, -35.0), "yaw": 1.15},
		{"pos": Vector3(-4.0, 0.0, -35.0), "yaw": 2.40},
		{"pos": Vector3(8.0, 0.0, -35.0), "yaw": 0.75},
		{"pos": Vector3(20.0, 0.0, -35.0), "yaw": 1.95},
		{"pos": Vector3(30.0, 0.0, -35.0), "yaw": 3.05},
		{"pos": Vector3(-26.0, 0.0, 35.0), "yaw": 0.60},
		{"pos": Vector3(-12.0, 0.0, 35.0), "yaw": 2.10},
		{"pos": Vector3(12.0, 0.0, 35.0), "yaw": 1.45},
		{"pos": Vector3(26.0, 0.0, 35.0), "yaw": 2.85},
		{"pos": Vector3(-35.2, 0.0, -22.0), "yaw": 0.45},
		{"pos": Vector3(-35.2, 0.0, -6.0), "yaw": 1.80},
		{"pos": Vector3(-35.2, 0.0, 10.0), "yaw": 2.65},
		{"pos": Vector3(35.2, 0.0, -22.0), "yaw": 0.95},
		{"pos": Vector3(35.2, 0.0, -6.0), "yaw": 2.25},
		{"pos": Vector3(35.2, 0.0, 10.0), "yaw": 3.40},
	]
	for pspec in hero_pine_specs:
		_register_tier1_slot(
			trees_group,
			"florida_pine_tree",
			pspec["pos"] as Vector3,
			Vector3(3.2, 6.2, 3.2),
			[mm_trees_blockout],
			float(pspec["yaw"])
		)


func _build_offworld_surface_rig() -> void:
	offworld_surface_rig = Node3D.new()
	offworld_surface_rig.name = "OffWorldSurfaceRig"
	offworld_surface_rig.visible = false
	_surface_root.add_child(offworld_surface_rig)

	var hull_mat := _make_primitive_mat(Color.html("#8a96a3"), 0.42, 0.48)
	var dark_alloy_mat := _make_primitive_mat(Color.html("#3d4752"), 0.48, 0.55)
	var shield_mat := _make_primitive_mat(Color.html("#c99d3b"), 0.36, 0.52)
	var airlock_trim_mat := _make_primitive_mat(Color.html("#3da8d4"), 0.25, 0.20, Color(0.24, 0.78, 1.0), 0.75)

	_offworld_beacon_material = _make_primitive_mat(Color.html("#2c5a70"), 0.22, 0.20, Color(0.22, 0.82, 1.0), 1.35)

	# 1) Pressurized Surface Airlock Collar framing HatchHouse at world (0, 0, 8) without blocking north doorway or ladder
	var airlock := Node3D.new()
	airlock.name = "AirlockCollar"
	airlock.position = Vector3(0.0, 0.0, 8.0)
	offworld_surface_rig.add_child(airlock)

	var al_west := _add_primitive_box(airlock, "AirlockPortal_West", Vector3(-2.38, 1.65, -2.42), Vector3(0.42, 3.30, 0.42), hull_mat)
	var al_east := _add_primitive_box(airlock, "AirlockPortal_East", Vector3(2.38, 1.65, -2.42), Vector3(0.42, 3.30, 0.42), hull_mat)
	var al_header := _add_primitive_box(airlock, "AirlockPortal_Header", Vector3(0.0, 3.42, -2.42), Vector3(5.18, 0.40, 0.48), hull_mat)
	var al_trim := _add_primitive_box(airlock, "AirlockSeal_Trim", Vector3(0.0, 3.16, -2.68), Vector3(4.30, 0.12, 0.08), airlock_trim_mat)
	var al_dome := _add_primitive_cylinder(airlock, "AirlockDome_Collar", Vector3(0.0, 3.52, 0.0), 1.65, 1.85, 0.56, dark_alloy_mat)
	_register_tier1_slot(
		airlock,
		"offworld_airlock_collar",
		Vector3.ZERO,
		Vector3(4.8, 3.6, 4.8),
		[al_west, al_east, al_header, al_trim, al_dome],
		0.0
	)
	_add_sign(airlock, "Label_AirlockCollar", Vector3(0.0, 4.28, -2.72), "PRESSURIZED AIRLOCK COLLAR (101.3 kPa)", 0.18, Color(0.72, 0.94, 1.0), Vector3(0.0, 180.0, 0.0))

	# 2) 43 kWe Surface Fission Reactor Pod in open north-west bay of the surface yard at world (-3.5, 0.0, -17.8)
	#    Clear of ClimbableUtilityShed, Surface_BatteryShelter, WaterCistern, SolarPanel rows, AnimalPen, SportsCourt, and GymRack
	var pod := Node3D.new()
	pod.name = "FissionReactorPod"
	pod.position = Vector3(-3.5, 0.0, -17.8)
	offworld_surface_rig.add_child(pod)

	var fis_plinth := _add_primitive_box(pod, "Fission_BasePlinth", Vector3(0.0, 0.15, 0.0), Vector3(3.0, 0.30, 3.0), dark_alloy_mat)
	var fis_core := _add_primitive_cylinder(pod, "Fission_CoreVessel", Vector3(0.0, 1.60, 0.0), 0.85, 0.95, 2.60, hull_mat)
	var fis_shield := _add_primitive_cylinder(pod, "Fission_ShieldCollar", Vector3(0.0, 0.65, 0.0), 1.15, 1.15, 0.45, shield_mat)
	var fis_cap := _add_primitive_cylinder(pod, "Fission_ConverterCap", Vector3(0.0, 3.22, 0.0), 0.68, 0.82, 0.65, dark_alloy_mat)
	var fis_ring := _add_primitive_cylinder(pod, "Fission_StatusRing", Vector3(0.0, 2.68, 0.0), 0.98, 0.98, 0.18, fission_status_material)
	var fis_beacon := _add_primitive_sphere(pod, "Fission_StatusBeacon", Vector3(0.0, 3.82, 0.0), 0.34, fission_status_material)
	_register_tier1_slot(
		pod,
		"offworld_fission_pod",
		Vector3.ZERO,
		Vector3(2.4, 3.3, 2.4),
		[fis_plinth, fis_core, fis_shield, fis_cap, fis_ring, fis_beacon],
		0.0
	)
	_add_primitive_box(pod, "Radiator_MountStrut", Vector3(0.0, 1.85, 0.575), Vector3(0.32, 0.24, 1.15), dark_alloy_mat)
	_add_sign(pod, "Label_FissionPod", Vector3(0.0, 4.48, 0.0), "43 kWe SURFACE FISSION REACTOR", 0.20, Color(0.78, 0.95, 1.0))
	_add_sign(pod, "Label_RadiatorArray", Vector3(0.0, 3.08, 1.18), "290 K PASSIVE RADIATOR ARRAY", 0.16, Color(0.86, 0.94, 1.0))

	# 3) 290 K Passive Radiator Wing Array (mounted forward at z = +1.15 clear of core vessel even at scale.x = 0.25)
	radiator_wings_node = Node3D.new()
	radiator_wings_node.name = "RadiatorWings"
	radiator_wings_node.position = Vector3(0.0, 1.85, 1.15)
	pod.add_child(radiator_wings_node)

	_add_primitive_box(radiator_wings_node, "Radiator_Boom", Vector3(0.0, 0.0, 0.0), Vector3(7.0, 0.16, 0.18), dark_alloy_mat)
	_add_primitive_box(radiator_wings_node, "Radiator_Wing_W", Vector3(-2.35, 0.0, 0.0), Vector3(2.35, 1.75, 0.08), radiator_panel_material)
	_add_primitive_box(radiator_wings_node, "Radiator_Wing_E", Vector3(2.35, 0.0, 0.0), Vector3(2.35, 1.75, 0.08), radiator_panel_material)

	# 4) Pressurized Habitat Perimeter Beacon Ring (4 corner pylons around surface parcel perimeter)
	var beacon_ring := Node3D.new()
	beacon_ring.name = "PerimeterBeaconRing"
	offworld_surface_rig.add_child(beacon_ring)

	var corner_specs := [
		{"tag": "NW", "pos": Vector3(-32.0, 0.0, -32.0)},
		{"tag": "NE", "pos": Vector3(32.0, 0.0, -32.0)},
		{"tag": "SW", "pos": Vector3(-32.0, 0.0, 32.0)},
		{"tag": "SE", "pos": Vector3(32.0, 0.0, 32.0)},
	]
	for spec in corner_specs:
		var tag := str(spec["tag"])
		var pylon := Node3D.new()
		pylon.name = "PerimeterBeacon_%s" % tag
		pylon.position = spec["pos"]
		beacon_ring.add_child(pylon)
		_add_primitive_cylinder(pylon, "Mast", Vector3(0.0, 1.30, 0.0), 0.14, 0.18, 2.60, dark_alloy_mat)
		_add_primitive_sphere(pylon, "BeaconCap", Vector3(0.0, 2.75, 0.0), 0.24, _offworld_beacon_material)


func apply_biome_visuals(p_biome_id: String, catalog: Dictionary = {}) -> Dictionary:
	var norm_id := BiomeConfig.normalize_biome_id(p_biome_id)
	var cfg := BiomeConfig.get_biome(norm_id, catalog)
	active_biome_id = norm_id
	_active_biome_cfg = cfg.duplicate(true)
	var is_pressurized := bool(cfg.get("pressurized_habitat", false))

	var sky_top := Color.html(str(cfg.get("sky_top_hex", "#3d73b8")))
	var sky_horizon := Color.html(str(cfg.get("sky_horizon_hex", "#adc4db")))
	var ground_col := Color.html(str(cfg.get("ground_hex", "#3f5938")))
	var sun_col := Color.html(str(cfg.get("sun_color_hex", "#fff5e0")))
	var sun_energy := float(cfg.get("sun_energy", 1.35))
	var surface_title := str(cfg.get("surface_title", "CONCEALED FLORIDA SURFACE PARCEL"))

	if world_environment != null and is_instance_valid(world_environment) and world_environment.environment != null:
		var env := world_environment.environment
		if env.sky != null and env.sky.sky_material is ProceduralSkyMaterial:
			var psm := env.sky.sky_material as ProceduralSkyMaterial
			psm.sky_top_color = sky_top
			psm.sky_horizon_color = sky_horizon
			psm.ground_bottom_color = ground_col.darkened(0.35)
			psm.ground_horizon_color = ground_col
	_apply_active_biome_fog(cfg)

	if sun_light != null and is_instance_valid(sun_light):
		sun_light.light_color = sun_col
		sun_light.light_energy = sun_energy

	if _surface_ground_material != null:
		_surface_ground_material.albedo_color = ground_col
		if norm_id == "orbital_spin_ring":
			_surface_ground_material.roughness = 0.45
			_surface_ground_material.metallic = 0.42
		elif norm_id == "lunar_south_pole" or norm_id == "martian_lava_tube":
			_surface_ground_material.roughness = 0.92
			_surface_ground_material.metallic = 0.04
		else:
			_surface_ground_material.roughness = 0.85
			_surface_ground_material.metallic = 0.08
	_apply_architectural_pbr_textures()

	if _surface_title_label != null and is_instance_valid(_surface_title_label):
		_surface_title_label.text = surface_title

	if offworld_surface_rig != null and is_instance_valid(offworld_surface_rig):
		offworld_surface_rig.visible = is_pressurized
	_sync_surface_hatch_visibility()

	var show_foliage := (not is_pressurized) and (active_quality_tier != "low")
	for foliage in _earth_foliage_nodes:
		if _is_live_node3d(foliage):
			foliage.visible = show_foliage

	return {
		"ok": true,
		"biome_id": norm_id,
		"pressurized_habitat": is_pressurized,
		"gravity_scale": float(cfg.get("gravity_scale", 1.0)),
	}


func _sync_surface_hatch_visibility() -> void:
	# On pressurized off-world biomes (Lunar/Mars/Orbital), OffWorldSurfaceRig displays the carved
	# titanium offworld_airlock_collar dome around (0, 0, 8); hide the Earth corrugated shed visual
	# & Earth hatch sign so olive roof corners never clip through the titanium dome while keeping
	# HatchHouse_West/East/South/Roof StaticBody3D colliders active.
	var is_pressurized := bool(_active_biome_cfg.get("pressurized_habitat", false))
	var yard: Node3D = _zone_anchors.get("surface_yard", null)
	if yard != null and is_instance_valid(yard):
		var hatch_vis := yard.get_node_or_null("Tier1Visual_surface_hatch_house") as Node3D
		if hatch_vis != null and is_instance_valid(hatch_vis):
			hatch_vis.visible = not is_pressurized
	if _hatch_house_sign_label != null and is_instance_valid(_hatch_house_sign_label):
		_hatch_house_sign_label.visible = not is_pressurized


func _apply_architectural_pbr_textures() -> void:
	if asset_library == null:
		return
	var use_pbr := (AssetLibrary.normalize_visual_tier(visual_asset_tier) == "tier1")

	if _ug_floor_material != null:
		if use_pbr:
			asset_library.apply_pbr_textures_to_material(_ug_floor_material, "lab_concrete_floor", true, Color.WHITE)
		else:
			asset_library.apply_pbr_textures_to_material(_ug_floor_material, "lab_concrete_floor", false, Color.html("#7c8791"), 0.62)
			_ug_floor_material.metallic = 0.08
		_ug_floor_material.vertex_color_use_as_albedo = true

	if _ug_wall_material != null:
		if use_pbr:
			asset_library.apply_pbr_textures_to_material(_ug_wall_material, "lab_wall_panel", true, Color.WHITE)
		else:
			asset_library.apply_pbr_textures_to_material(_ug_wall_material, "lab_wall_panel", false, Color.html("#cfd4d9"), 0.72)
			_ug_wall_material.metallic = 0.08
		_ug_wall_material.vertex_color_use_as_albedo = true

	if _ug_ceiling_material != null:
		if use_pbr:
			asset_library.apply_pbr_textures_to_material(_ug_ceiling_material, "atrium_ceiling_acoustic", true, Color.WHITE)
		else:
			asset_library.apply_pbr_textures_to_material(_ug_ceiling_material, "atrium_ceiling_acoustic", false, Color.html("#b5bcc4"), 0.75)
			_ug_ceiling_material.metallic = 0.08
		_ug_ceiling_material.vertex_color_use_as_albedo = true

	if _surface_ground_material != null:
		var norm_id := BiomeConfig.normalize_biome_id(active_biome_id)
		var cfg := _active_biome_cfg if not _active_biome_cfg.is_empty() else BiomeConfig.get_biome(norm_id)
		var ground_col := Color.html(str(cfg.get("ground_hex", "#3f5938")))
		var biome_set_id := str(BIOME_PBR_TEXTURE_MAP.get(norm_id, "florida_grass_soil"))
		var biome_rough := 0.85
		var fallback_metal := 0.08
		if norm_id == "orbital_spin_ring":
			biome_rough = 0.45
			fallback_metal = 0.42
		elif norm_id == "lunar_south_pole" or norm_id == "martian_lava_tube":
			biome_rough = 0.92
			fallback_metal = 0.04

		if use_pbr:
			asset_library.apply_pbr_textures_to_material(
				_surface_ground_material,
				biome_set_id,
				true,
				Color.WHITE
			)
		else:
			asset_library.apply_pbr_textures_to_material(
				_surface_ground_material,
				biome_set_id,
				false,
				ground_col,
				biome_rough
			)
			_surface_ground_material.metallic = fallback_metal
		_surface_ground_material.vertex_color_use_as_albedo = true


func _apply_active_biome_fog(cfg: Dictionary) -> void:
	if world_environment == null or not is_instance_valid(world_environment) or world_environment.environment == null:
		return
	var env := world_environment.environment
	var biome_fog_enabled := bool(cfg.get("fog_enabled", true))
	var allow_fog := (active_quality_tier != "low") and biome_fog_enabled
	env.fog_enabled = allow_fog
	env.fog_light_color = Color.html(str(cfg.get("fog_color_hex", "#a6b8c7")))
	env.fog_density = float(cfg.get("fog_density", 0.0035)) if allow_fog else 0.0


func update_offworld_radiator_visual(radiator_area_m2: float) -> void:
	if radiator_wings_node == null or not is_instance_valid(radiator_wings_node):
		return
	var safe_area := 95.0 if (is_nan(radiator_area_m2) or is_inf(radiator_area_m2)) else radiator_area_m2
	var target_scale_x := clampf(safe_area / 95.0, 0.25, 2.2)
	radiator_wings_node.scale = Vector3(target_scale_x, 1.0, 1.0)


func _make_primitive_mat(
	col: Color,
	rough: float,
	metallic_val: float = 0.15,
	emit_col: Color = Color.BLACK,
	emit_energy: float = 0.0
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	# PrimitiveMesh lacks ARRAY_COLOR; keep vertex_color_use_as_albedo = false for WebGL 2 safety.
	mat.vertex_color_use_as_albedo = false
	mat.albedo_color = col
	mat.roughness = clampf(rough, 0.05, 1.0)
	mat.metallic = clampf(metallic_val, 0.0, 1.0)
	if emit_energy > 0.0:
		mat.emission_enabled = true
		mat.emission = emit_col
		mat.emission_energy_multiplier = emit_energy
	return mat


func _add_primitive_box(parent: Node3D, node_name: String, local_pos: Vector3, size: Vector3, mat: StandardMaterial3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.position = local_pos
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_primitive_cylinder(
	parent: Node3D,
	node_name: String,
	local_pos: Vector3,
	top_r: float,
	bot_r: float,
	height_m: float,
	mat: StandardMaterial3D
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.position = local_pos
	var cm := CylinderMesh.new()
	cm.top_radius = top_r
	cm.bottom_radius = bot_r
	cm.height = height_m
	cm.radial_segments = 16
	mi.mesh = cm
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_primitive_sphere(parent: Node3D, node_name: String, local_pos: Vector3, radius: float, mat: StandardMaterial3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.position = local_pos
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 16
	sm.rings = 8
	mi.mesh = sm
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _build_hazard_beacons() -> void:
	var beacon_specs := [
		{"zone": "central_atrium", "pos": Vector3(0.0, 4.1, -8.1)},
		{"zone": "grow_room", "pos": Vector3(6.6, 3.2, -1.8)},
		{"zone": "robot_workshop", "pos": Vector3(-6.6, 3.2, -1.8)},
		{"zone": "drone_lab", "pos": Vector3(0.0, 3.2, -5.1)},
		{"zone": "bio_wing", "pos": Vector3(0.0, 3.2, -6.1)},
		{"zone": "bioprinting_lab", "pos": Vector3(-2.4, 3.2, -6.1)},
		{"zone": "regen_lab", "pos": Vector3(2.4, 3.2, -6.1)},
		{"zone": "kitchen", "pos": Vector3(0.0, 3.2, 4.6)},
		{"zone": "utility_core", "pos": Vector3(0.0, 3.2, 4.6)},
		{"zone": "surface_yard", "pos": Vector3(0.0, 2.58, -2.28)},
		{"zone": "animal_pen", "pos": Vector3(0.0, 2.5, -4.3)},
		{"zone": "gym_rack", "pos": Vector3(0.0, 2.6, -1.8)},
	]
	for spec in beacon_specs:
		var zid := str(spec["zone"])
		var anchor: Node3D = _zone_anchors.get(zid, _underground_root)
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.albedo_color = Color.html("#3f4852")
		mat.roughness = 0.30
		mat.emission_enabled = true
		mat.emission = Color(0.1, 0.35, 0.2)
		mat.emission_energy_multiplier = 0.25

		var mi := MeshInstance3D.new()
		mi.name = "HazardBeacon_%s" % zid
		mi.mesh = create_ao_box_mesh(Vector3(0.32, 0.22, 0.22), 0.25, false)
		mi.material_override = mat
		mi.position = spec["pos"]
		mi.set_meta("zone_id", zid)
		mi.add_to_group("hazard_beacon")
		anchor.add_child(mi)

		hazard_beacon_materials[zid] = mat
		_hazard_beacon_nodes.append(mi)


func _build_ladder_structure(
	parent: Node3D,
	node_name: String,
	ladder_id: String,
	label: String,
	local_base_pos: Vector3,
	height_m: float,
	climb_normal: Vector3,
	world_top_exit: Vector3,
	world_bottom_exit: Vector3,
	zone_id: String,
	climb_column_offset: float = 0.46,
	trigger_offset: float = 0.36,
	trigger_footprint_xz: Vector2 = Vector2(0.75, 0.75)
) -> Area3D:
	var holder := Node3D.new()
	holder.name = node_name
	holder.position = local_base_pos
	parent.add_child(holder)

	var normal_dir := climb_normal.normalized()
	var rail_col := Color.html("#d49b2a")
	var rung_col := Color.html("#8a95a1")
	var side_axis := Vector3(0.0, 0.0, 1.0) if absf(normal_dir.x) > 0.5 else Vector3(1.0, 0.0, 0.0)

	# 2 vertical rails
	_add_visual_box(holder, "Rail_A", side_axis * -0.26 + Vector3(0.0, height_m * 0.5, 0.0), Vector3(0.08, height_m, 0.08), rail_col, 0.45, 0.35)
	_add_visual_box(holder, "Rail_B", side_axis * 0.26 + Vector3(0.0, height_m * 0.5, 0.0), Vector3(0.08, height_m, 0.08), rail_col, 0.45, 0.35)

	# Rungs every 0.40 m
	var rung_count := maxi(3, int(floor(height_m / 0.40)))
	var rung_size := Vector3(0.06, 0.05, 0.52) if absf(normal_dir.x) > 0.5 else Vector3(0.52, 0.05, 0.06)
	for i in range(rung_count):
		var ry := 0.32 + float(i) * (height_m - 0.5) / float(maxi(1, rung_count - 1))
		_add_visual_box(holder, "Rung_%d" % i, Vector3(0.0, ry, 0.0), rung_size, rung_col, 0.42, 0.30)

	# Climbable Area3D volume in group "ladder"
	var area := Area3D.new()
	area.name = "LadderVolume_%s" % ladder_id
	area.collision_layer = COLLISION_LAYER_TRIGGER
	area.collision_mask = 2
	area.monitoring = true
	area.monitorable = true
	area.position = normal_dir * trigger_offset + Vector3(0.0, height_m * 0.5, 0.0)
	area.add_to_group("ladder")

	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(trigger_footprint_xz.x, height_m + 0.45, trigger_footprint_xz.y)
	cs.shape = box
	area.add_child(cs)
	holder.add_child(area)

	var base_world := _to_world_approx(parent, local_base_pos)
	var base_global_y := base_world.y
	var climb_col_world := base_world + normal_dir * climb_column_offset

	area.set_meta("ladder_id", ladder_id)
	area.set_meta("ladder_label", label)
	area.set_meta("ladder_zone", zone_id)
	area.set_meta("ladder_bottom_y", base_global_y)
	area.set_meta("ladder_top_y", base_global_y + height_m)
	area.set_meta("ladder_normal", normal_dir)
	area.set_meta("ladder_climb_column", Vector2(climb_col_world.x, climb_col_world.z))
	area.set_meta("ladder_top_exit", world_top_exit)
	area.set_meta("ladder_bottom_exit", world_bottom_exit)
	area.set_meta("ladder_half_extents", Vector3(trigger_footprint_xz.x * 0.5 + 0.04, height_m * 0.5 + 0.35, trigger_footprint_xz.y * 0.5 + 0.04))

	_ladders.append(area)
	return area


func _add_mantle_crate(
	parent: Node3D,
	node_name: String,
	local_base_pos: Vector3,
	size: Vector3,
	color: Color,
	local_approach_pos: Vector3
) -> StaticBody3D:
	var body := _add_static_box(parent, node_name, local_base_pos + Vector3(0.0, size.y * 0.5, 0.0), size, color, 0.72, 0.42, true)
	body.add_to_group("mantle_ledge")

	var top_world := _to_world_approx(parent, local_base_pos + Vector3(0.0, size.y, 0.0))
	var approach_world := _to_world_approx(parent, local_approach_pos)
	body.set_meta("ledge_top_y", top_world.y)
	body.set_meta("ledge_size", size)
	body.set_meta("ledge_stand_pos", Vector3(top_world.x, top_world.y + 0.02, top_world.z))
	body.set_meta("mantle_approach_pos", approach_world)
	_mantle_ledges.append(body)
	return body


func _to_world_approx(parent: Node3D, local_pos: Vector3) -> Vector3:
	var acc := local_pos
	var cur: Node = parent
	while cur != null and cur != self:
		if cur is Node3D:
			acc += (cur as Node3D).position
		cur = cur.get_parent()
	return acc


func _add_status_led_strip(
	parent: Node3D,
	node_name: String,
	local_pos: Vector3,
	size: Vector3,
	mat: StandardMaterial3D
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.position = local_pos
	mi.mesh = create_ao_box_mesh(size, 0.12, false)
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_console_kiosk(
	parent: Node3D,
	inter_id: String,
	kind: String,
	label: String,
	prompt: String,
	zone_id: String,
	local_base_pos: Vector3,
	body_col: Color,
	screen_col: Color,
	tab: String = ""
) -> void:
	var kiosk := _add_static_box(parent, "Console_%s" % inter_id, local_base_pos + Vector3(0.0, 0.65, 0.0), Vector3(0.95, 1.3, 0.65), body_col, 0.45, 0.40, true)

	var screen_mat := StandardMaterial3D.new()
	screen_mat.vertex_color_use_as_albedo = true
	screen_mat.albedo_color = screen_col
	screen_mat.roughness = 0.18
	screen_mat.emission_enabled = true
	screen_mat.emission = screen_col
	screen_mat.emission_energy_multiplier = 1.4

	var screen_mi := MeshInstance3D.new()
	screen_mi.name = "Screen"
	screen_mi.mesh = create_ao_box_mesh(Vector3(0.76, 0.46, 0.08), 0.15, false)
	screen_mi.material_override = screen_mat
	screen_mi.position = Vector3(0.0, 0.34, 0.32)
	kiosk.add_child(screen_mi)

	_register_interactable(parent, inter_id, kind, label, prompt, zone_id, local_base_pos + Vector3(0.0, 1.0, 0.0), kiosk, tab)


func _register_interactable(
	parent: Node3D,
	inter_id: String,
	kind: String,
	label: String,
	prompt: String,
	zone_id: String,
	local_pos: Vector3,
	target_node: Node3D = null,
	tab: String = ""
) -> void:
	var marker := target_node
	if marker == null:
		marker = Node3D.new()
		marker.name = "Interactable_%s" % inter_id
		marker.position = local_pos
		parent.add_child(marker)

	marker.add_to_group("interactable")
	marker.set_meta("interactable_id", inter_id)
	marker.set_meta("interactable_kind", kind)
	marker.set_meta("interactable_type", kind)
	marker.set_meta("interactable_tab", tab)
	marker.set_meta("interactable_label", label)
	marker.set_meta("interactable_prompt", prompt)
	marker.set_meta("interactable_zone", zone_id)

	var world_pos := _to_world_approx(parent, local_pos)
	_interactables.append({
		"id": inter_id,
		"kind": kind,
		"type": kind,
		"tab": tab,
		"label": label,
		"prompt": prompt,
		"zone": zone_id,
		"position": world_pos,
		"node": marker,
	})


## Synchronizes 3D dynamic buildables (StaticBody3D + baked-AO mesh + CollisionShape3D)
## with CampusLayoutModel.items whenever items are placed, moved, resized, or removed.
func sync_dynamic_buildables(layout: CampusLayoutModel) -> int:
	if layout == null or _dynamic_buildables_root == null:
		return 0

	# Remove nodes no longer present in layout.items
	var stale_ids: Array[String] = []
	for existing_id in _dynamic_nodes.keys():
		if not layout.items.has(existing_id):
			stale_ids.append(str(existing_id))
	for sid in stale_ids:
		_remove_dynamic_tier1_slot(sid)
		var old_node: Node = _dynamic_nodes[sid]
		_dynamic_nodes.erase(sid)
		if is_instance_valid(old_node):
			if old_node.get_parent() != null:
				old_node.get_parent().remove_child(old_node)
			old_node.queue_free()

	# Add or update active items
	for iid in layout.items.keys():
		var key := str(iid)
		var item: Dictionary = layout.items[iid]
		var type_id := str(item.get("type_id", ""))
		var pos: Vector3 = item.get("position", Vector3.ZERO)
		var rot_y := float(item.get("rotation_y", 0.0))
		var size_m: Vector3 = item.get("size_m", Vector3.ONE)

		var body: StaticBody3D = null
		if _dynamic_nodes.has(key) and _is_live_node3d(_dynamic_nodes[key]):
			var existing_body := _dynamic_nodes[key] as StaticBody3D
			if str(existing_body.get_meta("type_id", "")) == type_id:
				body = existing_body
			else:
				_remove_dynamic_tier1_slot(key)
				_dynamic_nodes.erase(key)
				if existing_body.get_parent() != null:
					existing_body.get_parent().remove_child(existing_body)
				existing_body.queue_free()
		if body == null:
			body = _create_dynamic_buildable_body(key, type_id, size_m)
			_dynamic_buildables_root.add_child(body)
			_dynamic_nodes[key] = body

		body.position = pos
		body.rotation = Vector3(0.0, rot_y, 0.0)

		var prev_size: Vector3 = body.get_meta("size_m", Vector3.ZERO)
		if prev_size.distance_to(size_m) > 1e-4:
			_resize_dynamic_buildable_body(body, type_id, size_m)
		_update_dynamic_buildable_mantle_meta(body, get_node_world_transform(body).origin, size_m)

	_recount_tier1_visuals()
	return _dynamic_nodes.size()


func _create_dynamic_buildable_body(instance_id: String, type_id: String, size_m: Vector3) -> StaticBody3D:
	var spec := _manifest_spec(type_id, "#7e8a96", 0.55, 0.40)
	var col := Color.html(str(spec["albedo_hex"]))
	var rough := float(spec["roughness"])
	var ao := float(spec["ao_strength"])

	var body := StaticBody3D.new()
	body.name = "Buildable_%s" % instance_id
	body.collision_layer = COLLISION_LAYER_WORLD
	body.collision_mask = 0
	body.add_to_group(NAV_SOURCE_GROUP)
	body.add_to_group("dynamic_buildable")
	body.set_meta("instance_id", instance_id)
	body.set_meta("type_id", type_id)
	body.set_meta("size_m", size_m)

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = create_ao_box_mesh(size_m, ao, true)
	mi.material_override = _get_ao_material(col, rough)
	body.add_child(mi)

	var cs := CollisionShape3D.new()
	cs.name = "CollisionShape3D"
	var box := BoxShape3D.new()
	box.size = size_m
	cs.shape = box
	cs.position = Vector3(0.0, size_m.y * 0.5, 0.0)
	body.add_child(cs)

	_register_tier1_slot(body, type_id, Vector3.ZERO, size_m, [mi], 0.0, instance_id)
	return body


func _resize_dynamic_buildable_body(body: StaticBody3D, type_id: String, size_m: Vector3) -> void:
	var spec := _manifest_spec(type_id, "#7e8a96", 0.55, 0.40)
	var ao := float(spec["ao_strength"])
	body.set_meta("size_m", size_m)
	var mi := body.get_node_or_null("Mesh") as MeshInstance3D
	if mi != null:
		mi.mesh = create_ao_box_mesh(size_m, ao, true)
	var cs := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if cs != null and cs.shape is BoxShape3D:
		(cs.shape as BoxShape3D).size = size_m
		cs.position = Vector3(0.0, size_m.y * 0.5, 0.0)
	var instance_id := str(body.get_meta("instance_id", ""))
	var dyn_slot := _find_dynamic_tier1_slot(instance_id)
	if not dyn_slot.is_empty():
		dyn_slot["target_size_m"] = size_m
		var vis: Variant = dyn_slot.get("visual_node", null)
		if vis is Node3D and is_instance_valid(vis):
			AssetLibrary.refit_visual(vis as Node3D, size_m)
	_update_dynamic_buildable_mantle_meta(body, get_node_world_transform(body).origin, size_m)


func _update_dynamic_buildable_mantle_meta(body: StaticBody3D, world_base_pos: Vector3, size_m: Vector3) -> void:
	var qualifies := (size_m.y >= 0.7 and size_m.y <= 2.3)
	if qualifies:
		if not body.is_in_group("mantle_ledge"):
			body.add_to_group("mantle_ledge")
		var top_y := world_base_pos.y + size_m.y
		body.set_meta("ledge_size", size_m)
		body.set_meta("ledge_top_y", top_y)
		body.set_meta("ledge_stand_pos", Vector3(world_base_pos.x, top_y + 0.03, world_base_pos.z))
	else:
		if body.is_in_group("mantle_ledge"):
			body.remove_from_group("mantle_ledge")
		if body.has_meta("ledge_size"):
			body.remove_meta("ledge_size")
		if body.has_meta("ledge_top_y"):
			body.remove_meta("ledge_top_y")
		if body.has_meta("ledge_stand_pos"):
			body.remove_meta("ledge_stand_pos")


func _add_wall_x(parent: Node3D, wall_name: String, x0: float, x1: float, z: float, h: float, col: Color, rough: float, ao: float) -> StaticBody3D:
	var w := absf(x1 - x0)
	if w < 0.05:
		return null
	return _add_static_box(parent, wall_name, Vector3((x0 + x1) * 0.5, h * 0.5, z), Vector3(w, h, WALL_THICKNESS), col, rough, ao, true, _ug_wall_material)


func _add_wall_z(parent: Node3D, wall_name: String, z0: float, z1: float, x: float, h: float, col: Color, rough: float, ao: float) -> StaticBody3D:
	var d := absf(z1 - z0)
	if d < 0.05:
		return null
	return _add_static_box(parent, wall_name, Vector3(x, h * 0.5, (z0 + z1) * 0.5), Vector3(WALL_THICKNESS, h, d), col, rough, ao, true, _ug_wall_material)


func _add_lintel_x(parent: Node3D, lintel_name: String, x0: float, x1: float, z: float, y_bot: float, y_top: float, col: Color, rough: float, ao: float) -> StaticBody3D:
	var h := y_top - y_bot
	if h < 0.05:
		return null
	return _add_static_box(parent, lintel_name, Vector3((x0 + x1) * 0.5, y_bot + h * 0.5, z), Vector3(absf(x1 - x0), h, WALL_THICKNESS), col, rough, ao, false, _ug_wall_material)


func _add_lintel_z(parent: Node3D, lintel_name: String, z0: float, z1: float, x: float, y_bot: float, y_top: float, col: Color, rough: float, ao: float) -> StaticBody3D:
	var h := y_top - y_bot
	if h < 0.05:
		return null
	return _add_static_box(parent, lintel_name, Vector3(x, y_bot + h * 0.5, (z0 + z1) * 0.5), Vector3(WALL_THICKNESS, h, absf(z1 - z0)), col, rough, ao, false, _ug_wall_material)


func _add_static_box(
	parent: Node3D,
	node_name: String,
	center_pos: Vector3,
	size: Vector3,
	color: Color,
	roughness: float,
	ao_strength: float,
	nav_source: bool,
	override_mat: StandardMaterial3D = null
) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = center_pos
	body.collision_layer = COLLISION_LAYER_WORLD
	body.collision_mask = 0
	if nav_source:
		body.add_to_group(NAV_SOURCE_GROUP)

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = create_ao_box_mesh(size, ao_strength, false)
	mi.material_override = override_mat if override_mat != null else _get_ao_material(color, roughness)
	body.add_child(mi)

	var cs := CollisionShape3D.new()
	cs.name = "CollisionShape3D"
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	body.add_child(cs)

	parent.add_child(body)
	return body


func _add_collision_only_box(parent: Node3D, node_name: String, center_pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = center_pos
	body.collision_layer = COLLISION_LAYER_WORLD
	body.collision_mask = 0
	body.add_to_group(NAV_SOURCE_GROUP)

	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	body.add_child(cs)
	parent.add_child(body)
	return body


func _add_visual_box(
	parent: Node3D,
	node_name: String,
	center_pos: Vector3,
	size: Vector3,
	color: Color,
	roughness: float,
	ao_strength: float
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.position = center_pos
	mi.mesh = create_ao_box_mesh(size, ao_strength, false)
	mi.material_override = _get_ao_material(color, roughness)
	parent.add_child(mi)
	return mi


func _add_multimesh_boxes(
	parent: Node3D,
	node_name: String,
	box_size: Vector3,
	color: Color,
	roughness: float,
	ao_strength: float,
	transforms: Array[Transform3D],
	anchor_bottom: bool
) -> MultiMeshInstance3D:
	var mat := _get_ao_material(color, roughness)
	return _add_multimesh_boxes_with_material(parent, node_name, box_size, ao_strength, transforms, mat, anchor_bottom)


func _add_multimesh_boxes_with_material(
	parent: Node3D,
	node_name: String,
	box_size: Vector3,
	ao_strength: float,
	transforms: Array[Transform3D],
	material: StandardMaterial3D,
	anchor_bottom: bool
) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = create_ao_box_mesh(box_size, ao_strength, anchor_bottom)
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = material
	parent.add_child(mmi)
	_multimeshes.append(mmi)
	return mmi


func _add_room_light(
	parent: Node3D,
	light_name: String,
	local_pos: Vector3,
	color: Color,
	energy: float,
	omni_range: float,
	high_tier_shadow: bool
) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.name = light_name
	light.position = local_pos
	light.light_color = color
	light.light_energy = energy
	light.omni_range = omni_range
	light.omni_attenuation = 1.25
	light.shadow_enabled = false
	light.set_meta("high_tier_shadow", high_tier_shadow)
	parent.add_child(light)
	return light


func _add_sign(
	parent: Node3D,
	sign_name: String,
	local_pos: Vector3,
	text: String,
	pixel_size_scale: float = 0.22,
	color: Color = Color(0.95, 0.98, 1.0),
	rot_deg: Vector3 = Vector3.ZERO
) -> Label3D:
	var lbl := Label3D.new()
	lbl.name = sign_name
	lbl.position = local_pos
	lbl.rotation_degrees = rot_deg
	lbl.text = text
	lbl.font_size = 42
	lbl.pixel_size = pixel_size_scale * 0.025
	lbl.modulate = color
	lbl.outline_modulate = Color(0.08, 0.11, 0.14)
	lbl.outline_size = 8
	lbl.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	parent.add_child(lbl)
	return lbl


func _get_ao_material(color: Color, roughness: float) -> StandardMaterial3D:
	var key := "%s_%.2f" % [color.to_html(false), roughness]
	if _material_cache.has(key):
		return _material_cache[key] as StandardMaterial3D
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = color
	mat.roughness = clampf(roughness, 0.05, 1.0)
	mat.metallic = 0.08
	_material_cache[key] = mat
	return mat


## Procedural box ArrayMesh generated via SurfaceTool with per-module baked vertex AO.
## Bottom contact vertices are darkened by ao_strength so contact shading automatically
## travels with any module when moved, rotated, or resized (100% WebGL 2 / WebGPU compatible).
func create_ao_box_mesh(size: Vector3, ao_strength: float = 0.38, anchor_bottom: bool = false) -> ArrayMesh:
	var clamped_ao := clampf(ao_strength, 0.0, 0.85)
	var key := "%.3f_%.3f_%.3f_%.2f_%d" % [size.x, size.y, size.z, clamped_ao, 1 if anchor_bottom else 0]
	if _mesh_cache.has(key):
		return _mesh_cache[key] as ArrayMesh

	var hx := maxf(0.01, size.x) * 0.5
	var hy := maxf(0.01, size.y) * 0.5
	var hz := maxf(0.01, size.z) * 0.5
	var y_min := 0.0 if anchor_bottom else -hy
	var y_max := maxf(0.01, size.y) if anchor_bottom else hy

	var ao_bot := 1.0 - clamped_ao
	var ao_mid := 1.0 - clamped_ao * 0.22
	var ao_top := 1.0
	var ao_under := 1.0 - clamped_ao * 0.72

	var c_bot := Color(ao_bot, ao_bot, ao_bot, 1.0)
	var c_mid := Color(ao_mid, ao_mid, ao_mid, 1.0)
	var c_top := Color(ao_top, ao_top, ao_top, 1.0)
	var c_under := Color(ao_under, ao_under, ao_under, 1.0)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# +Z front face (outward normal +Z, CCW looking from +Z)
	_emit_quad(
		st,
		Vector3(-hx, y_min, hz), Vector3(hx, y_min, hz), Vector3(hx, y_max, hz), Vector3(-hx, y_max, hz),
		Vector3(0.0, 0.0, 1.0),
		c_bot, c_bot, c_mid, c_mid
	)
	# -Z back face (outward normal -Z)
	_emit_quad(
		st,
		Vector3(hx, y_min, -hz), Vector3(-hx, y_min, -hz), Vector3(-hx, y_max, -hz), Vector3(hx, y_max, -hz),
		Vector3(0.0, 0.0, -1.0),
		c_bot, c_bot, c_mid, c_mid
	)
	# +X right face
	_emit_quad(
		st,
		Vector3(hx, y_min, hz), Vector3(hx, y_min, -hz), Vector3(hx, y_max, -hz), Vector3(hx, y_max, hz),
		Vector3(1.0, 0.0, 0.0),
		c_bot, c_bot, c_mid, c_mid
	)
	# -X left face
	_emit_quad(
		st,
		Vector3(-hx, y_min, -hz), Vector3(-hx, y_min, hz), Vector3(-hx, y_max, hz), Vector3(-hx, y_max, -hz),
		Vector3(-1.0, 0.0, 0.0),
		c_bot, c_bot, c_mid, c_mid
	)
	# +Y top face
	_emit_quad(
		st,
		Vector3(-hx, y_max, hz), Vector3(hx, y_max, hz), Vector3(hx, y_max, -hz), Vector3(-hx, y_max, -hz),
		Vector3(0.0, 1.0, 0.0),
		c_top, c_top, c_top, c_top
	)
	# -Y bottom face
	_emit_quad(
		st,
		Vector3(-hx, y_min, -hz), Vector3(hx, y_min, -hz), Vector3(hx, y_min, hz), Vector3(-hx, y_min, hz),
		Vector3(0.0, -1.0, 0.0),
		c_under, c_under, c_under, c_under
	)

	var mesh := st.commit()
	_mesh_cache[key] = mesh
	return mesh


func _emit_quad(
	st: SurfaceTool,
	v0: Vector3,
	v1: Vector3,
	v2: Vector3,
	v3: Vector3,
	normal: Vector3,
	c0: Color,
	c1: Color,
	c2: Color,
	c3: Color
) -> void:
	# Godot front-face winding is clockwise when viewed from outside (standard SurfaceTool convention)
	# Triangle 1: v0 -> v2 -> v1 ; Triangle 2: v0 -> v3 -> v2
	st.set_normal(normal)
	st.set_uv(Vector2(0.0, 1.0))
	st.set_color(c0)
	st.add_vertex(v0)

	st.set_normal(normal)
	st.set_uv(Vector2(1.0, 0.0))
	st.set_color(c2)
	st.add_vertex(v2)

	st.set_normal(normal)
	st.set_uv(Vector2(1.0, 1.0))
	st.set_color(c1)
	st.add_vertex(v1)

	st.set_normal(normal)
	st.set_uv(Vector2(0.0, 1.0))
	st.set_color(c0)
	st.add_vertex(v0)

	st.set_normal(normal)
	st.set_uv(Vector2(0.0, 0.0))
	st.set_color(c3)
	st.add_vertex(v3)

	st.set_normal(normal)
	st.set_uv(Vector2(1.0, 0.0))
	st.set_color(c2)
	st.add_vertex(v2)
