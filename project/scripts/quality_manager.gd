class_name QualityManager
extends Node

signal tier_changed(tier: String)

const VALID_TIERS: Array[String] = ["low", "medium", "high"]

const PRESETS := {
	"low": {
		"tier": "low",
		"shadow_enabled": false,
		"shadow_mode": DirectionalLight3D.SHADOW_ORTHOGONAL,
		"shadow_max_distance": 24.0,
		"shadow_atlas_size": 1024,
		"glow_enabled": false,
		"glow_intensity": 0.0,
		"fog_enabled": false,
		"fog_density": 0.0,
		"tonemap_mode": Environment.TONE_MAPPER_ACES,
		"tonemap_exposure": 1.05,
		"detail_props_visible": false,
		"interior_shadows_enabled": false,
		"msaa_3d": Viewport.MSAA_DISABLED,
		"scaling_3d_scale": 0.85,
	},
	"medium": {
		"tier": "medium",
		"shadow_enabled": true,
		"shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
		"shadow_max_distance": 55.0,
		"shadow_atlas_size": 2048,
		"glow_enabled": true,
		"glow_intensity": 0.35,
		"fog_enabled": true,
		"fog_density": 0.0035,
		"tonemap_mode": Environment.TONE_MAPPER_ACES,
		"tonemap_exposure": 1.05,
		"detail_props_visible": true,
		"interior_shadows_enabled": false,
		"msaa_3d": Viewport.MSAA_2X,
		"scaling_3d_scale": 1.0,
	},
	"high": {
		"tier": "high",
		"shadow_enabled": true,
		"shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS,
		"shadow_max_distance": 90.0,
		"shadow_atlas_size": 4096,
		"glow_enabled": true,
		"glow_intensity": 0.55,
		"fog_enabled": true,
		"fog_density": 0.0045,
		"tonemap_mode": Environment.TONE_MAPPER_ACES,
		"tonemap_exposure": 1.08,
		"detail_props_visible": true,
		"interior_shadows_enabled": true,
		"msaa_3d": Viewport.MSAA_4X,
		"scaling_3d_scale": 1.0,
	},
}

var current_tier: String = "medium"
var last_lod_nodes_updated: int = 0


func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


func normalize_tier(tier: String) -> String:
	var clean := tier.strip_edges().to_lower()
	if clean == "med":
		clean = "medium"
	if VALID_TIERS.has(clean):
		return clean
	return "medium"


func get_preset_spec(tier: String) -> Dictionary:
	var key := normalize_tier(tier)
	return (PRESETS[key] as Dictionary).duplicate(true)


func detect_default_tier() -> String:
	if _is_headless():
		return "medium"
	var is_web := OS.has_feature("web")
	var is_mobile := OS.has_feature("mobile") or OS.has_feature("ios") or OS.has_feature("android") or OS.has_feature("web_ios") or OS.has_feature("web_android")
	if is_mobile:
		if is_web:
			# Favor crisp 60 fps on mobile WebGL2/Safari while preserving shadows on high-DPI phones
			var screen_size := DisplayServer.screen_get_size()
			if maxi(screen_size.x, screen_size.y) >= 1200:
				return "medium"
			return "low"
		return "medium"
	if is_web:
		return "medium"
	return "high"


func apply_preset(
	tier: String,
	env: WorldEnvironment = null,
	sun: DirectionalLight3D = null,
	world_root: Node = null
) -> Dictionary:
	var norm_tier := normalize_tier(tier)
	var cfg: Dictionary = (PRESETS[norm_tier] as Dictionary).duplicate(true)
	current_tier = norm_tier

	if sun != null:
		sun.shadow_enabled = bool(cfg["shadow_enabled"])
		sun.directional_shadow_mode = int(cfg["shadow_mode"])
		sun.directional_shadow_max_distance = float(cfg["shadow_max_distance"])
		sun.shadow_bias = 0.04
		sun.shadow_normal_bias = 1.2

	if env != null:
		if env.environment == null:
			env.environment = Environment.new()
		var e: Environment = env.environment
		e.tonemap_mode = int(cfg["tonemap_mode"])
		e.tonemap_exposure = float(cfg["tonemap_exposure"])
		e.glow_enabled = bool(cfg["glow_enabled"])
		e.glow_intensity = float(cfg["glow_intensity"])
		e.glow_bloom = 0.08 if e.glow_enabled else 0.0
		e.fog_enabled = bool(cfg["fog_enabled"])
		e.fog_density = float(cfg["fog_density"])
		# Keep SSAO/SDFGI off across all tiers: procedural per-module baked vertex AO
		# handles contact shading deterministically on WebGL 2, WebGPU, mobile, and desktop.
		e.ssao_enabled = false
		e.sdfgi_enabled = false

	last_lod_nodes_updated = 0
	if world_root != null:
		_apply_world_lod_and_lights(world_root, cfg)

	if not _is_headless():
		_apply_viewport_and_renderer_settings(cfg)

	tier_changed.emit(current_tier)
	return cfg


func apply_tier(tier: String, world_root: Node = null) -> Dictionary:
	var env: WorldEnvironment = null
	var sun: DirectionalLight3D = null
	if world_root != null:
		if world_root.has_method("get_world_environment"):
			env = world_root.call("get_world_environment") as WorldEnvironment
		if world_root.has_method("get_sun_light"):
			sun = world_root.call("get_sun_light") as DirectionalLight3D
		if env == null:
			env = _find_first_node_of_type(world_root, "WorldEnvironment") as WorldEnvironment
		if sun == null:
			sun = _find_first_node_of_type(world_root, "DirectionalLight3D") as DirectionalLight3D
	return apply_preset(tier, env, sun, world_root)


func _apply_world_lod_and_lights(world_root: Node, cfg: Dictionary) -> void:
	var show_details := bool(cfg["detail_props_visible"])
	var interior_shadows := bool(cfg["interior_shadows_enabled"])
	var stack: Array[Node] = [world_root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is Node3D and cur.is_in_group("quality_detail_prop"):
			(cur as Node3D).visible = show_details
		elif cur is OmniLight3D and cur.has_meta("high_tier_shadow"):
			(cur as OmniLight3D).shadow_enabled = interior_shadows and bool(cur.get_meta("high_tier_shadow", false))
		for ch in cur.get_children():
			stack.append(ch)
	var norm_tier := normalize_tier(str(cfg.get("tier", current_tier)))
	if world_root.has_method("apply_lod_quality_tier"):
		last_lod_nodes_updated = int(world_root.call("apply_lod_quality_tier", norm_tier))
	else:
		last_lod_nodes_updated = AssetLibrary.apply_lod_tier_to_subtree(world_root, norm_tier)


func apply_lod_to_targets(targets: Array, tier: String = "") -> int:
	var norm_tier := normalize_tier(tier if not tier.is_empty() else current_tier)
	var updated := 0
	for target in targets:
		if target == null or not is_instance_valid(target):
			continue
		if target.has_method("apply_lod_quality_tier"):
			updated += int(target.call("apply_lod_quality_tier", norm_tier))
		elif target is Node:
			updated += AssetLibrary.apply_lod_tier_to_subtree(target as Node, norm_tier)
	last_lod_nodes_updated += updated
	return updated


func _apply_viewport_and_renderer_settings(cfg: Dictionary) -> void:
	var vp := get_viewport()
	if vp != null:
		vp.msaa_3d = int(cfg["msaa_3d"])
		vp.scaling_3d_scale = float(cfg["scaling_3d_scale"])
	var atlas_sz := int(cfg["shadow_atlas_size"])
	RenderingServer.directional_shadow_atlas_set_size(atlas_sz, true)


func _find_first_node_of_type(root_node: Node, type_name: String) -> Node:
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur.is_class(type_name):
			return cur
		for ch in cur.get_children():
			stack.append(ch)
	return null
