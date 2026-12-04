class_name AssetLibrary
extends RefCounted

const DEFAULT_MANIFEST_PATH := "res://data/assets-manifest.json"
const DEFAULT_TEXTURE_MANIFEST_PATH := "res://data/pbr-textures-manifest.json"
const VALID_VISUAL_TIERS: Array[String] = ["tier1", "tier0"]
const VALID_QUALITY_TIERS: Array[String] = ["low", "medium", "high"]

var manifest_path: String = DEFAULT_MANIFEST_PATH
var texture_manifest_path: String = DEFAULT_TEXTURE_MANIFEST_PATH
var visual_asset_tier: String = "tier1"
var pbr_texture_sets_applied: int = 0

var _manifest_assets: Dictionary = {}
var _scene_cache: Dictionary = {}
var _ao_material_cache: Dictionary = {}
var _texture_manifest: Dictionary = {}
var _texture_cache: Dictionary = {}
var _applied_pbr_materials: Dictionary = {}


func _init(
	p_manifest_path: String = DEFAULT_MANIFEST_PATH,
	p_texture_manifest_path: String = DEFAULT_TEXTURE_MANIFEST_PATH
) -> void:
	reload_manifest(p_manifest_path)
	reload_texture_manifest(p_texture_manifest_path)


static func normalize_visual_tier(tier: String) -> String:
	var clean := tier.strip_edges().to_lower()
	if clean == "tier0" or clean == "0" or clean == "blockout":
		return "tier0"
	return "tier1"


static func normalize_quality_tier(quality_tier: String) -> String:
	var clean := quality_tier.strip_edges().to_lower()
	if clean == "med":
		clean = "medium"
	if VALID_QUALITY_TIERS.has(clean):
		return clean
	return "medium"


func reload_manifest(p_manifest_path: String = "") -> int:
	if not p_manifest_path.is_empty():
		if p_manifest_path != manifest_path:
			clear_cache()
		manifest_path = p_manifest_path
	_manifest_assets.clear()
	if not FileAccess.file_exists(manifest_path):
		return 0
	var raw := FileAccess.get_file_as_string(manifest_path)
	if raw.is_empty():
		return 0
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		var d: Dictionary = parsed
		if d.get("assets", null) is Dictionary:
			_manifest_assets = (d["assets"] as Dictionary).duplicate(true)
	return _manifest_assets.size()


func reload_texture_manifest(p_texture_manifest_path: String = "") -> int:
	if not p_texture_manifest_path.is_empty():
		if p_texture_manifest_path != texture_manifest_path:
			_texture_cache.clear()
		texture_manifest_path = p_texture_manifest_path
	_texture_manifest.clear()
	if not FileAccess.file_exists(texture_manifest_path):
		return 0
	var raw := FileAccess.get_file_as_string(texture_manifest_path)
	if raw.is_empty():
		return 0
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		var d: Dictionary = parsed
		if d.get("textures", null) is Dictionary:
			_texture_manifest = (d["textures"] as Dictionary).duplicate(true)
	return _texture_manifest.size()


func clear_cache() -> void:
	_scene_cache.clear()
	_ao_material_cache.clear()
	_texture_cache.clear()
	_applied_pbr_materials.clear()
	pbr_texture_sets_applied = 0


func reset_applied_pbr_tracking() -> void:
	_applied_pbr_materials.clear()
	pbr_texture_sets_applied = 0


func get_pbr_texture_set_ids() -> Array[String]:
	var ids: Array[String] = []
	for k in _texture_manifest.keys():
		ids.append(str(k))
	ids.sort()
	return ids


func get_pbr_texture_set_spec(set_id: String) -> Dictionary:
	if _texture_manifest.has(set_id):
		return (_texture_manifest[set_id] as Dictionary).duplicate(true)
	return {}


func has_pbr_texture_set(set_id: String) -> bool:
	if not _texture_manifest.has(set_id):
		return false
	var spec: Dictionary = _texture_manifest[set_id]
	for kind in ["albedo", "normal", "roughness"]:
		var p := str(spec.get(kind, "")).strip_edges()
		if p.is_empty() or not (ResourceLoader.exists(p) or FileAccess.file_exists(p)):
			return false
	return true


func get_loaded_texture_set_count() -> int:
	return _texture_cache.size()


func get_pbr_texture_sets_applied() -> int:
	return _applied_pbr_materials.size()


func load_pbr_texture_set(set_id: String) -> Dictionary:
	if _texture_cache.has(set_id):
		return _texture_cache[set_id] as Dictionary
	if not _texture_manifest.has(set_id):
		return {}
	var spec: Dictionary = _texture_manifest[set_id]
	var albedo_path := str(spec.get("albedo", "")).strip_edges()
	var normal_path := str(spec.get("normal", "")).strip_edges()
	var rough_path := str(spec.get("roughness", "")).strip_edges()
	if albedo_path.is_empty() or normal_path.is_empty() or rough_path.is_empty():
		return {}
	if not (ResourceLoader.exists(albedo_path) or FileAccess.file_exists(albedo_path)):
		return {}
	if not (ResourceLoader.exists(normal_path) or FileAccess.file_exists(normal_path)):
		return {}
	if not (ResourceLoader.exists(rough_path) or FileAccess.file_exists(rough_path)):
		return {}

	var albedo_tex := ResourceLoader.load(albedo_path) as Texture2D
	var normal_tex := ResourceLoader.load(normal_path) as Texture2D
	var rough_tex := ResourceLoader.load(rough_path) as Texture2D
	if albedo_tex == null or normal_tex == null or rough_tex == null:
		return {}

	var bundle := {
		"albedo": albedo_tex,
		"normal": normal_tex,
		"roughness": rough_tex,
		"spec": spec.duplicate(true),
	}
	_texture_cache[set_id] = bundle
	return bundle


func apply_pbr_textures_to_material(
	mat: StandardMaterial3D,
	set_id: String,
	enabled: bool = true,
	tint_color: Color = Color.WHITE,
	roughness_override: float = -1.0
) -> bool:
	if mat == null:
		return false
	var mat_key := mat.get_instance_id()
	if not enabled:
		mat.albedo_texture = null
		mat.albedo_color = tint_color
		mat.normal_enabled = false
		mat.normal_texture = null
		mat.normal_scale = 1.0
		mat.roughness_texture = null
		if roughness_override >= 0.0:
			mat.roughness = clampf(roughness_override, 0.05, 1.0)
		mat.uv1_triplanar = false
		mat.uv1_world_triplanar = false
		mat.uv1_scale = Vector3.ONE
		mat.detail_enabled = false
		mat.detail_albedo = null
		mat.detail_normal = null
		_applied_pbr_materials.erase(mat_key)
		pbr_texture_sets_applied = _applied_pbr_materials.size()
		return true

	var tex_set := load_pbr_texture_set(set_id)
	if tex_set.is_empty():
		_applied_pbr_materials.erase(mat_key)
		pbr_texture_sets_applied = _applied_pbr_materials.size()
		return false

	var spec: Dictionary = tex_set["spec"]
	var albedo_tex := tex_set["albedo"] as Texture2D
	var normal_tex := tex_set["normal"] as Texture2D
	var rough_tex := tex_set["roughness"] as Texture2D

	mat.albedo_texture = albedo_tex
	mat.albedo_color = tint_color
	mat.normal_enabled = true
	mat.normal_texture = normal_tex
	mat.normal_scale = float(spec.get("normal_scale", 0.75))
	mat.roughness_texture = rough_tex
	if roughness_override >= 0.0:
		mat.roughness = clampf(roughness_override, 0.05, 1.0)
	else:
		mat.roughness = clampf(float(spec.get("roughness_base", 1.0)), 0.05, 1.0)
	mat.metallic = clampf(float(spec.get("metallic_base", 0.0)), 0.0, 1.0)
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * maxf(0.01, float(spec.get("uv1_triplanar_scale", 0.25)))
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.detail_enabled = false
	mat.detail_albedo = null
	mat.detail_normal = null

	_applied_pbr_materials[mat_key] = set_id
	pbr_texture_sets_applied = _applied_pbr_materials.size()
	return true


func set_visual_asset_tier(tier: String) -> String:
	visual_asset_tier = normalize_visual_tier(tier)
	return visual_asset_tier


func get_manifest_entry(asset_id: String) -> Dictionary:
	if _manifest_assets.has(asset_id):
		return (_manifest_assets[asset_id] as Dictionary).duplicate(true)
	return {}


func has_tier1_asset(asset_id: String) -> bool:
	if not _manifest_assets.has(asset_id):
		return false
	var entry: Dictionary = _manifest_assets[asset_id]
	var glb_val: Variant = entry.get("tier1_glb", null)
	if not (glb_val is String):
		return false
	var glb_path := str(glb_val).strip_edges()
	if glb_path.is_empty():
		return false
	return ResourceLoader.exists(glb_path) or FileAccess.file_exists(glb_path)


func get_tier1_asset_ids() -> Array[String]:
	var ids: Array[String] = []
	for k in _manifest_assets.keys():
		var aid := str(k)
		if has_tier1_asset(aid):
			ids.append(aid)
	ids.sort()
	return ids


func get_loaded_scene_count() -> int:
	return _scene_cache.size()


func instantiate_visual(
	asset_id: String,
	target_size_m: Vector3 = Vector3.ZERO,
	quality_tier: String = "medium"
) -> Node3D:
	if normalize_visual_tier(visual_asset_tier) != "tier1":
		return null
	if not has_tier1_asset(asset_id):
		return null

	var entry: Dictionary = _manifest_assets[asset_id]
	var glb_path := str(entry.get("tier1_glb", "")).strip_edges()
	if glb_path.is_empty():
		return null

	var packed := _scene_cache.get(asset_id, null) as PackedScene
	if packed == null:
		var loaded := ResourceLoader.load(glb_path)
		if not (loaded is PackedScene):
			return null
		packed = loaded as PackedScene
		_scene_cache[asset_id] = packed

	var inst := packed.instantiate()
	if not (inst is Node3D):
		if inst != null:
			inst.free()
		return null
	var model_root := inst as Node3D

	_strip_physics_nodes(model_root)
	_apply_baked_vertex_ao(asset_id, model_root)

	var wrapper := Node3D.new()
	wrapper.name = "Tier1Visual_%s" % asset_id
	wrapper.set_meta("tier1_asset_id", asset_id)
	wrapper.set_meta("tier1_visual_root", true)
	wrapper.set_meta("tier1_uniform_fit", str(entry.get("source_provenance", "")) == "ai_ingested")

	var fit_pivot := Node3D.new()
	fit_pivot.name = "FitPivot"
	wrapper.add_child(fit_pivot)
	fit_pivot.add_child(model_root)

	refit_visual(wrapper, target_size_m)
	apply_lod_tier_to_subtree(wrapper, quality_tier)
	return wrapper


static func refit_visual(wrapper: Node3D, target_size_m: Vector3) -> void:
	if wrapper == null:
		return
	var fit_pivot := wrapper.get_node_or_null("FitPivot") as Node3D
	if fit_pivot == null:
		return

	fit_pivot.position = Vector3.ZERO
	fit_pivot.rotation = Vector3.ZERO
	fit_pivot.scale = Vector3.ONE

	var aabb := _compute_reference_aabb(fit_pivot)
	if aabb.size.x <= 1e-4 or aabb.size.y <= 1e-4 or aabb.size.z <= 1e-4:
		return

	var fit_scale := Vector3.ONE
	var has_valid_target := (
		is_finite(target_size_m.x)
		and is_finite(target_size_m.y)
		and is_finite(target_size_m.z)
		and target_size_m.x > 0.001
		and target_size_m.y > 0.001
		and target_size_m.z > 0.001
	)
	if has_valid_target:
		if bool(wrapper.get_meta("tier1_uniform_fit", false)):
			var uniform_s := target_size_m.y / aabb.size.y
			fit_scale = Vector3(uniform_s, uniform_s, uniform_s)
		else:
			fit_scale = Vector3(
				target_size_m.x / aabb.size.x,
				target_size_m.y / aabb.size.y,
				target_size_m.z / aabb.size.z
			)

	var center_x := aabb.position.x + aabb.size.x * 0.5
	var center_z := aabb.position.z + aabb.size.z * 0.5
	var min_y := aabb.position.y

	fit_pivot.scale = fit_scale
	fit_pivot.position = Vector3(
		-center_x * fit_scale.x,
		-min_y * fit_scale.y,
		-center_z * fit_scale.z
	)


static func apply_lod_tier_to_subtree(root: Node, quality_tier: String) -> int:
	if root == null:
		return 0
	var norm_tier := normalize_quality_tier(quality_tier)
	var updated := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var lod_slot := _resolve_lod_slot(str(cur.name))
			if lod_slot >= 0:
				var mi := cur as MeshInstance3D
				mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
				mi.visibility_range_begin_margin = 0.0
				mi.visibility_range_end_margin = 0.0
				if norm_tier == "high":
					if lod_slot == 0:
						mi.visible = true
						mi.visibility_range_begin = 0.0
						mi.visibility_range_end = 14.0
					elif lod_slot == 1:
						mi.visible = true
						mi.visibility_range_begin = 14.0
						mi.visibility_range_end = 28.0
					else:
						mi.visible = true
						mi.visibility_range_begin = 28.0
						mi.visibility_range_end = 120.0
				elif norm_tier == "medium":
					if lod_slot == 0:
						mi.visible = false
						mi.visibility_range_begin = 0.0
						mi.visibility_range_end = 0.0
					elif lod_slot == 1:
						mi.visible = true
						mi.visibility_range_begin = 0.0
						mi.visibility_range_end = 22.0
					else:
						mi.visible = true
						mi.visibility_range_begin = 22.0
						mi.visibility_range_end = 100.0
				else:
					if lod_slot == 0 or lod_slot == 1:
						mi.visible = false
						mi.visibility_range_begin = 0.0
						mi.visibility_range_end = 0.0
					else:
						mi.visible = true
						mi.visibility_range_begin = 0.0
						mi.visibility_range_end = 85.0
				updated += 1
		for ch in cur.get_children():
			stack.append(ch)
	return updated


static func _resolve_lod_slot(node_name: String) -> int:
	if node_name == "LOD0_High" or node_name.begins_with("LOD0_High"):
		return 0
	if node_name == "LOD1_Medium" or node_name.begins_with("LOD1_Medium"):
		return 1
	if node_name == "LOD2_Low" or node_name.begins_with("LOD2_Low"):
		return 2
	return -1


func _apply_baked_vertex_ao(asset_id: String, root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				var surface_count := mi.mesh.get_surface_count()
				for s_idx in range(surface_count):
					var arrays := mi.mesh.surface_get_arrays(s_idx)
					var has_color := false
					if arrays.size() > Mesh.ARRAY_COLOR and arrays[Mesh.ARRAY_COLOR] != null:
						var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
						has_color = cols.size() > 0

					var base_mat := mi.get_active_material(s_idx)
					var mat_id_str := str(base_mat.get_instance_id()) if base_mat != null else "null"
					var cache_key := "%s|%s|%d" % [asset_id, mat_id_str, 1 if has_color else 0]
					if has_color:
						if _ao_material_cache.has(cache_key):
							mi.set_surface_override_material(s_idx, _ao_material_cache[cache_key] as Material)
						elif base_mat is StandardMaterial3D:
							var dup := (base_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
							dup.vertex_color_use_as_albedo = true
							_ao_material_cache[cache_key] = dup
							mi.set_surface_override_material(s_idx, dup)
						elif base_mat == null:
							var fallback := StandardMaterial3D.new()
							fallback.vertex_color_use_as_albedo = true
							_ao_material_cache[cache_key] = fallback
							mi.set_surface_override_material(s_idx, fallback)
					else:
						# Never leave vertex_color_use_as_albedo=true on surfaces lacking ARRAY_COLOR (WebGL 2 hazard).
						if base_mat is StandardMaterial3D and (base_mat as StandardMaterial3D).vertex_color_use_as_albedo:
							if _ao_material_cache.has(cache_key):
								mi.set_surface_override_material(s_idx, _ao_material_cache[cache_key] as Material)
							else:
								var safe_dup := (base_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
								safe_dup.vertex_color_use_as_albedo = false
								_ao_material_cache[cache_key] = safe_dup
								mi.set_surface_override_material(s_idx, safe_dup)
		for ch in cur.get_children():
			stack.append(ch)


static func _strip_physics_nodes(root: Node) -> void:
	var to_strip: Array[Node] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		for ch in cur.get_children():
			stack.append(ch)
		if cur != root and (cur is CollisionShape3D or cur is CollisionPolygon3D or cur is PhysicsBody3D or cur is Area3D):
			to_strip.append(cur)

	for node in to_strip:
		if not is_instance_valid(node):
			continue
		var parent := node.get_parent()
		if parent != null and (node is PhysicsBody3D or node is Area3D):
			for ch in node.get_children():
				if ch is CollisionShape3D or ch is CollisionPolygon3D:
					continue
				node.remove_child(ch)
				parent.add_child(ch)
		if parent != null:
			parent.remove_child(node)
		node.free()


static func _compute_reference_aabb(ref_root: Node3D) -> AABB:
	var lod0: MeshInstance3D = null
	var all_meshes: Array[MeshInstance3D] = []
	var stack: Array[Node] = [ref_root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				all_meshes.append(mi)
				if _resolve_lod_slot(str(mi.name)) == 0 and lod0 == null:
					lod0 = mi
		for ch in cur.get_children():
			stack.append(ch)

	if lod0 != null:
		return _transformed_mesh_aabb(ref_root, lod0)
	if all_meshes.is_empty():
		return AABB()

	var combined := _transformed_mesh_aabb(ref_root, all_meshes[0])
	for i in range(1, all_meshes.size()):
		combined = combined.merge(_transformed_mesh_aabb(ref_root, all_meshes[i]))
	return combined


static func _transformed_mesh_aabb(ref_root: Node3D, mi: MeshInstance3D) -> AABB:
	var xf := Transform3D.IDENTITY
	var cur: Node = mi
	while cur != null and cur != ref_root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	var local_aabb := mi.mesh.get_aabb()
	var corners: Array[Vector3] = []
	for ix in [0.0, 1.0]:
		for iy in [0.0, 1.0]:
			for iz in [0.0, 1.0]:
				var c := local_aabb.position + Vector3(
					local_aabb.size.x * ix,
					local_aabb.size.y * iy,
					local_aabb.size.z * iz
				)
				corners.append(xf * c)
	var min_p := corners[0]
	var max_p := corners[0]
	for p in corners:
		min_p = min_p.min(p)
		max_p = max_p.max(p)
	return AABB(min_p, max_p - min_p)
