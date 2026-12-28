class_name ConsequenceVfx
extends Node3D

const BASE_FOG_DENSITY := 0.0035
const BASE_SUN_ENERGY := 1.35
const HEATWAVE_SUN_COLOR := Color(1.0, 0.82, 0.58)
const HEATWAVE_ENERGY_BOOST := 1.18
const RAIN_DROP_COUNT := 180
const RAIN_MIN_Y := 0.3
const RAIN_MAX_Y := 14.5
const RAIN_FALL_SPEED_MPS := 14.0

const CANOPY_COLORS := {
	"healthy": Color("#3d8f4a"),
	"stressed": Color("#9ca63e"),
	"wilted": Color("#827c58"),
	"burned": Color("#8f431f"),
}

const HAZARD_ZONE_BEACON_MAP := {
	"central_atrium": "central_atrium",
	"grow_room": "grow_room",
	"robot_workshop": "robot_workshop",
	"drone_lab": "drone_lab",
	"bio_wing": "bio_wing",
	"bio_lab": "bio_wing",
	"bioprinting_lab": "bioprinting_lab",
	"regen_lab": "regen_lab",
	"utility_core": "utility_core",
	"eclss_core": "utility_core",
	"surface_yard": "surface_yard",
	"surface": "surface_yard",
	"animal_pen": "animal_pen",
	"sports_court": "surface_yard",
	"gym_rack": "gym_rack",
	"drone_pad": "surface_yard",
	"gig_gate": "surface_yard",
	"kitchen": "kitchen",
	"satellite_desk": "central_atrium",
	"comms_lab": "central_atrium",
	"surface_shaft": "central_atrium",
}

var sim: SettlementSim = null
var world_builder: WorldBuilder = null

var _humidity_haze_mesh: MeshInstance3D = null
var _humidity_haze_mat: StandardMaterial3D = null
var _rain_multimesh: MultiMeshInstance3D = null
var _rain_mat: StandardMaterial3D = null
var _rain_positions: PackedVector3Array = PackedVector3Array()
var _pulse_time: float = 0.0
var _vfx_built: bool = false
var rain_anim_step_count: int = 0


func setup(p_sim: SettlementSim, p_world_builder: WorldBuilder) -> void:
	sim = p_sim
	world_builder = p_world_builder
	_ensure_vfx_nodes()


func _exit_tree() -> void:
	if _humidity_haze_mesh != null and is_instance_valid(_humidity_haze_mesh) and _humidity_haze_mesh.get_parent() != self:
		if _humidity_haze_mesh.get_parent() != null:
			_humidity_haze_mesh.get_parent().remove_child(_humidity_haze_mesh)
		_humidity_haze_mesh.queue_free()
		_humidity_haze_mesh = null
	if _rain_multimesh != null and is_instance_valid(_rain_multimesh) and _rain_multimesh.get_parent() != self:
		if _rain_multimesh.get_parent() != null:
			_rain_multimesh.get_parent().remove_child(_rain_multimesh)
		_rain_multimesh.queue_free()
		_rain_multimesh = null
	_vfx_built = false


func get_humidity_haze_node() -> MeshInstance3D:
	if _humidity_haze_mesh != null and is_instance_valid(_humidity_haze_mesh) and not _humidity_haze_mesh.is_queued_for_deletion():
		return _humidity_haze_mesh
	return null


func get_rain_multimesh_node() -> MultiMeshInstance3D:
	if _rain_multimesh != null and is_instance_valid(_rain_multimesh) and not _rain_multimesh.is_queued_for_deletion():
		return _rain_multimesh
	return null


func get_rain_drop_position(idx: int) -> Vector3:
	if idx < 0 or idx >= _rain_positions.size():
		return Vector3.ZERO
	return _rain_positions[idx]


func _is_vfx_node_healthy(node: Node, expected_parent: Node) -> bool:
	if node == null or not is_instance_valid(node) or node.is_queued_for_deletion():
		return false
	if expected_parent == null or not is_instance_valid(expected_parent) or expected_parent.is_queued_for_deletion():
		return false
	return node.get_parent() == expected_parent


func _dispose_vfx_node(node: Node) -> void:
	if node != null and is_instance_valid(node) and not node.is_queued_for_deletion():
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()


func _ensure_vfx_nodes() -> void:
	var grow_parent: Node3D = null
	if world_builder != null and is_instance_valid(world_builder):
		var gr := world_builder.get_grow_room_root()
		if gr != null and is_instance_valid(gr) and not gr.is_queued_for_deletion():
			grow_parent = gr
	var expected_grow_parent: Node = grow_parent if grow_parent != null else self

	var surf_parent: Node3D = null
	if world_builder != null and is_instance_valid(world_builder):
		var sr := world_builder.get_surface_root()
		if sr != null and is_instance_valid(sr) and not sr.is_queued_for_deletion():
			surf_parent = sr
	var expected_surf_parent: Node = surf_parent if surf_parent != null else self

	var haze_ok := _is_vfx_node_healthy(_humidity_haze_mesh, expected_grow_parent)
	var rain_ok := _is_vfx_node_healthy(_rain_multimesh, expected_surf_parent)
	if _vfx_built and haze_ok and rain_ok:
		return

	# 1) Indoor Grow-Room Humidity Haze (lightweight translucent box volume; WebGL 2 / WebGPU portable)
	if not haze_ok:
		_dispose_vfx_node(_humidity_haze_mesh)
		_humidity_haze_mat = StandardMaterial3D.new()
		_humidity_haze_mat.vertex_color_use_as_albedo = false
		_humidity_haze_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_humidity_haze_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_humidity_haze_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_humidity_haze_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_humidity_haze_mat.albedo_color = Color(0.76, 0.90, 0.86, 0.0)

		_humidity_haze_mesh = MeshInstance3D.new()
		_humidity_haze_mesh.name = "GrowHumidityHaze"
		var haze_box := BoxMesh.new()
		haze_box.size = Vector3(13.2, 3.6, 12.2)
		_humidity_haze_mesh.mesh = haze_box
		_humidity_haze_mesh.material_override = _humidity_haze_mat
		_humidity_haze_mesh.visible = false

		if grow_parent != null:
			_humidity_haze_mesh.position = Vector3(0.0, 2.0, 0.0)
			grow_parent.add_child(_humidity_haze_mesh)
		else:
			_humidity_haze_mesh.position = RobotFleetSim.ZONE_WAYPOINTS["grow_room"] + Vector3(0.0, 2.0, 0.0)
			add_child(_humidity_haze_mesh)

	# 2) Surface Storm Rain MultiMeshInstance3D (single draw call, zero GPUParticles3D shader quirks)
	if not rain_ok:
		_dispose_vfx_node(_rain_multimesh)
		_rain_mat = StandardMaterial3D.new()
		_rain_mat.vertex_color_use_as_albedo = false
		_rain_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_rain_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_rain_mat.albedo_color = Color(0.72, 0.85, 0.98, 0.45)

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		var drop_box := BoxMesh.new()
		drop_box.size = Vector3(0.025, 0.95, 0.025)
		mm.mesh = drop_box
		mm.instance_count = RAIN_DROP_COUNT

		_rain_positions.resize(RAIN_DROP_COUNT)
		var slant := Basis(Vector3.FORWARD, deg_to_rad(8.0))
		for i in range(RAIN_DROP_COUNT):
			# Deterministic Halton-like spread over the concealed surface yard
			var rx := fposmod(float(i) * 19.73, 52.0) - 26.0
			var ry := RAIN_MIN_Y + fposmod(float(i) * 3.17, RAIN_MAX_Y - RAIN_MIN_Y)
			var rz := fposmod(float(i) * 23.41, 56.0) - 20.0
			var p := Vector3(rx, ry, rz)
			_rain_positions[i] = p
			mm.set_instance_transform(i, Transform3D(slant, p))

		_rain_multimesh = MultiMeshInstance3D.new()
		_rain_multimesh.name = "RainMultiMesh"
		_rain_multimesh.multimesh = mm
		_rain_multimesh.material_override = _rain_mat
		_rain_multimesh.visible = false

		if surf_parent != null:
			surf_parent.add_child(_rain_multimesh)
		else:
			add_child(_rain_multimesh)

	_vfx_built = true


## Convenience entry point when passing sim & world_builder explicitly.
func apply_from_sim(p_sim: SettlementSim, p_world_builder: WorldBuilder, dt: float = 0.016) -> Dictionary:
	if sim != p_sim or world_builder != p_world_builder:
		setup(p_sim, p_world_builder)
	return update_from_sim(dt)


func update_from_sim(dt: float = 0.016) -> Dictionary:
	if sim == null or world_builder == null:
		return {
			"led_energy": 0.0,
			"canopy_color": CANOPY_COLORS["healthy"],
			"humidity_fog_density": BASE_FOG_DENSITY,
			"storm_rain_active": false,
			"rain_intensity": 0.0,
			"active_beacon_zones": {},
			"blackout_active": false,
			"heatwave_active": false,
			"bio_hazard_active": false,
			"kitchen_spoilage_active": false,
			"offworld_fission_state": "standby",
			"offworld_radiator_state": "standby",
			"radiator_scale_x": 1.0,
			"dust_storm_active": false,
			"lunar_eclipse_active": false,
			"solar_storm_active": false,
		}

	_ensure_vfx_nodes()
	var safe_dt := maxf(0.0, dt) if (not is_nan(dt) and not is_inf(dt)) else 0.0
	_pulse_time += safe_dt

	var biome_cfg := _resolve_active_biome_config()
	var is_offworld := bool(biome_cfg.get("pressurized_habitat", false))

	# 1) Power availability & blackout state
	var power_frac := _resolve_power_frac()
	var blackout_active := sim.power_water.breaker_tripped or power_frac <= 0.05

	# 2) Grow-room LED bars (scales with PPFD, dims on dark hours & blackouts)
	var led_energy := _update_grow_leds(power_frac, blackout_active)

	# 3) Plant canopy material albedo tint (healthy -> stressed -> wilted -> burned)
	var canopy_color := _update_plant_canopy()

	# 4) Surface storm rain / off-world weather & SunLight / sky modulation
	var rain_intensity := 0.0 if is_offworld else clampf(sim.weather.rain_intensity(), 0.0, 1.0)
	var storm_rain_active := rain_intensity > 0.0
	var hod := fposmod(sim.clock.hour_of_day, 24.0)
	var ambient_c := sim.weather.ambient_temp_c(hod)
	var heatwave_active := (not is_offworld) and ((sim.weather.active_sequence_id == "heatwave_3d") or (ambient_c >= 38.0))
	var dust_storm_active := is_offworld and (sim.weather.is_dust_alert() or sim.weather.active_sequence_id == "mars_dust_72h")
	var lunar_eclipse_active := is_offworld and (sim.weather.active_sequence_id == "lunar_eclipse_24h")
	var solar_storm_active := is_offworld and sim.weather.radiation_msv_h() > 0.0
	_update_storm_rain_and_sun(safe_dt, rain_intensity, heatwave_active, biome_cfg, dust_storm_active, lunar_eclipse_active, solar_storm_active)

	# 5) Grow-room humidity haze & environment fog density (biome-aware)
	var humidity_fog_density := _update_humidity_and_fog(rain_intensity, heatwave_active, biome_cfg, dust_storm_active)

	# 6) Per-zone hazard warning beacons, M2 bio-lab & kitchen LEDs, and M4 off-world fission/radiator visuals
	var active_beacon_zones := _update_hazard_beacons()
	var bio_hazard_active := _update_bio_bench_lights()
	var kitchen_spoilage_active := _update_kitchen_fridge_light()
	var offworld_res := _update_offworld_fission_and_radiator()

	return {
		"led_energy": led_energy,
		"canopy_color": canopy_color,
		"humidity_fog_density": humidity_fog_density,
		"storm_rain_active": storm_rain_active,
		"rain_intensity": rain_intensity,
		"active_beacon_zones": active_beacon_zones,
		"blackout_active": blackout_active,
		"heatwave_active": heatwave_active,
		"bio_hazard_active": bio_hazard_active,
		"kitchen_spoilage_active": kitchen_spoilage_active,
		"offworld_fission_state": str(offworld_res.get("fission_state", "standby")),
		"offworld_radiator_state": str(offworld_res.get("radiator_state", "standby")),
		"radiator_scale_x": float(offworld_res.get("radiator_scale_x", 1.0)),
		"dust_storm_active": dust_storm_active,
		"lunar_eclipse_active": lunar_eclipse_active,
		"solar_storm_active": solar_storm_active,
	}


func _resolve_active_biome_config() -> Dictionary:
	var bid := BiomeConfig.DEFAULT_BIOME_ID
	if sim != null:
		bid = BiomeConfig.normalize_biome_id(sim.biome_id)
	elif world_builder != null:
		bid = BiomeConfig.normalize_biome_id(world_builder.active_biome_id)
	var catalog := sim.get_catalog() if sim != null else {}
	return BiomeConfig.get_biome(bid, catalog)


func _has_red_hazard(hazard_id: String) -> bool:
	if sim == null or sim.hazards == null or not sim.hazards.has_hazard(hazard_id):
		return false
	var entry: Dictionary = sim.hazards.active_hazards[hazard_id]
	return str(entry.get("severity", "")) == "red"


func _resolve_power_frac() -> float:
	if sim.power_water.breaker_tripped:
		return 0.0
	if sim.last_step_summary.has("power_water") and sim.last_step_summary["power_water"] is Dictionary:
		var pw_step: Dictionary = sim.last_step_summary["power_water"]
		if pw_step.has("power_available_frac"):
			return clampf(float(pw_step["power_available_frac"]), 0.0, 1.0)
	var has_solar := sim.weather.solar_multiplier(sim.clock.hour_of_day) > 1e-4 and sim.power_water.solar_peak_kw > 0.0
	var has_batt := sim.power_water.battery_soc_kwh > 1e-4
	var has_gen := sim.power_water.generator_enabled and sim.power_water.generator_fuel_l > 1e-4
	var has_fission := sim.offworld_eclss != null and sim.offworld_eclss.fission_output_kwe > 1e-4
	if not has_solar and not has_batt and not has_gen and not has_fission:
		return 0.0
	return 1.0


func _update_grow_leds(power_frac: float, blackout_active: bool) -> float:
	var hod := fposmod(sim.clock.hour_of_day, 24.0)
	var photo := clampf(sim.hydro.photoperiod_h, 0.0, 24.0)
	var t_since_on := fposmod(hod - HydroponicCropSim.LIGHTS_START_H, 24.0)
	var lights_on := (photo >= 24.0) or (photo > 0.0 and t_since_on < photo)

	var led_energy := 0.0
	var led_color := Color(0.95, 0.85, 1.0)
	if blackout_active or sim.hydro.rack_count <= 0:
		led_energy = 0.0
	elif not lights_on:
		led_energy = 0.06
		led_color = Color(0.32, 0.28, 0.48)
	else:
		var ppfd := maxf(0.0, sim.hydro.ppfd_umol)
		led_energy = clampf((ppfd / 350.0) * 2.2 * power_frac, 0.0, 5.2)
		if ppfd >= 900.0:
			led_color = Color(1.0, 0.82, 0.95)

	if world_builder.grow_led_material != null:
		world_builder.grow_led_material.emission_enabled = true
		world_builder.grow_led_material.emission = led_color
		world_builder.grow_led_material.emission_energy_multiplier = led_energy

	return led_energy


func _update_plant_canopy() -> Color:
	var state_key := str(sim.hydro.visual_tint_state)
	var col: Color = CANOPY_COLORS.get(state_key, CANOPY_COLORS["healthy"])
	if world_builder.plant_canopy_material != null:
		world_builder.plant_canopy_material.albedo_color = col
	return col


func _update_humidity_and_fog(
	rain_intensity: float,
	heatwave_active: bool = false,
	biome_cfg: Dictionary = {},
	dust_storm_active: bool = false
) -> float:
	var rh := clampf(sim.hydro.actual_rh_pct, 0.0, 100.0)
	var humidity_excess := clampf((rh - 78.0) / 20.0, 0.0, 1.0)

	if _humidity_haze_mesh != null and is_instance_valid(_humidity_haze_mesh):
		_humidity_haze_mesh.visible = (humidity_excess > 0.001)
		if _humidity_haze_mat != null:
			_humidity_haze_mat.albedo_color = Color(0.76, 0.90, 0.86, humidity_excess * 0.28)

	var is_offworld := bool(biome_cfg.get("pressurized_habitat", false))
	var w_env := world_builder.get_world_environment()
	var low_quality := (world_builder != null and world_builder.active_quality_tier == "low")

	if low_quality:
		if w_env != null and w_env.environment != null:
			var env_low := w_env.environment
			env_low.fog_enabled = false
			env_low.fog_density = 0.0
		return 0.0

	if is_offworld:
		var base_fog_enabled := bool(biome_cfg.get("fog_enabled", false))
		var base_fog_density := float(biome_cfg.get("fog_density", 0.0))
		var base_fog_col := Color.html(str(biome_cfg.get("fog_color_hex", "#10141c")))
		var off_density := base_fog_density
		var off_enabled := base_fog_enabled
		var off_col := base_fog_col
		if dust_storm_active:
			var regime_fac := clampf(sim.weather.regime_solar_factor(), 0.15, 1.0)
			off_enabled = true
			off_density = base_fog_density + 0.022 * (1.0 - regime_fac)
			off_col = base_fog_col.lerp(Color.html("#9c5a34"), 0.50)
		if w_env != null and w_env.environment != null:
			var env := w_env.environment
			env.fog_enabled = off_enabled
			env.fog_density = off_density
			env.fog_light_color = off_col
		return off_density

	var fog_density := BASE_FOG_DENSITY + humidity_excess * 0.022 + rain_intensity * 0.012
	if w_env != null and w_env.environment != null:
		var env := w_env.environment
		env.fog_enabled = true
		env.fog_density = fog_density
		var base_fog_col := Color(0.65, 0.72, 0.78)
		if rain_intensity > 0.0:
			base_fog_col = base_fog_col.lerp(Color(0.38, 0.44, 0.52), rain_intensity * 0.75)
		elif heatwave_active:
			base_fog_col = base_fog_col.lerp(Color(0.92, 0.78, 0.58), 0.55)
		elif humidity_excess > 0.0:
			base_fog_col = base_fog_col.lerp(Color(0.72, 0.84, 0.80), humidity_excess * 0.5)
		env.fog_light_color = base_fog_col

	return fog_density


func _update_storm_rain_and_sun(
	dt: float,
	rain_intensity: float,
	heatwave_active: bool = false,
	biome_cfg: Dictionary = {},
	dust_storm_active: bool = false,
	lunar_eclipse_active: bool = false,
	solar_storm_active: bool = false
) -> void:
	var is_offworld := bool(biome_cfg.get("pressurized_habitat", false))

	if _rain_multimesh != null and is_instance_valid(_rain_multimesh):
		var active := (not is_offworld) and (rain_intensity > 0.0)
		_rain_multimesh.visible = active
		if active and _rain_multimesh.multimesh != null:
			if _rain_mat != null:
				_rain_mat.albedo_color = Color(0.72, 0.85, 0.98, 0.28 + 0.32 * rain_intensity)
			var fall_dy := RAIN_FALL_SPEED_MPS * (0.75 + 0.55 * rain_intensity) * maxf(dt, 0.008)
			var drift_dx := (2.2 + 3.0 * rain_intensity) * maxf(dt, 0.008)
			var slant := Basis(Vector3.FORWARD, deg_to_rad(6.0 + 10.0 * rain_intensity))
			var mm := _rain_multimesh.multimesh
			for i in range(RAIN_DROP_COUNT):
				var p := _rain_positions[i]
				p.y -= fall_dy
				p.x += drift_dx
				if p.y < RAIN_MIN_Y:
					p.y = RAIN_MAX_Y - fposmod(RAIN_MIN_Y - p.y, RAIN_MAX_Y - RAIN_MIN_Y)
				if p.x > 26.0:
					p.x -= 52.0
				_rain_positions[i] = p
				mm.set_instance_transform(i, Transform3D(slant, p))
			rain_anim_step_count += 1

	var sun := world_builder.get_sun_light()
	var w_env := world_builder.get_world_environment()

	if is_offworld:
		var base_sun_col := Color.html(str(biome_cfg.get("sun_color_hex", "#f5f8ff")))
		var base_sun_energy := float(biome_cfg.get("sun_energy", 1.35))
		if sun != null and is_instance_valid(sun):
			if lunar_eclipse_active:
				sun.light_energy = base_sun_energy * 0.08
				sun.light_color = base_sun_col.lerp(Color(0.65, 0.25, 0.20), 0.35)
			elif dust_storm_active:
				var dust_fac := clampf(sim.weather.regime_solar_factor(), 0.15, 1.0)
				sun.light_energy = base_sun_energy * dust_fac
				sun.light_color = base_sun_col.lerp(Color.html("#d48a5c"), 0.45)
			elif solar_storm_active:
				sun.light_energy = base_sun_energy * 1.45
				sun.light_color = base_sun_col.lerp(Color.html("#ffc9a0"), 0.35)
			else:
				sun.light_energy = base_sun_energy
				sun.light_color = base_sun_col

		if w_env != null and w_env.environment != null and w_env.environment.sky != null:
			var sky_mat := w_env.environment.sky.sky_material
			if sky_mat is ProceduralSkyMaterial:
				var psm := sky_mat as ProceduralSkyMaterial
				var base_top := Color.html(str(biome_cfg.get("sky_top_hex", "#04060b")))
				var base_hor := Color.html(str(biome_cfg.get("sky_horizon_hex", "#0b101a")))
				var base_gnd := Color.html(str(biome_cfg.get("ground_hex", "#696d73")))
				if dust_storm_active:
					psm.sky_top_color = base_top.lerp(Color.html("#5c301c"), 0.45)
					psm.sky_horizon_color = base_hor.lerp(Color.html("#a6633c"), 0.55)
				elif solar_storm_active:
					psm.sky_top_color = base_top
					psm.sky_horizon_color = base_hor.lerp(Color.html("#7a2f5c"), 0.45)
				else:
					psm.sky_top_color = base_top
					psm.sky_horizon_color = base_hor
				psm.ground_bottom_color = base_gnd.darkened(0.35)
				psm.ground_horizon_color = base_gnd
		return

	if sun != null and is_instance_valid(sun):
		var hod := fposmod(sim.clock.hour_of_day, 24.0)
		var diurnal := sin(PI * (hod - 6.0) / 12.0) if (hod > 6.0 and hod < 18.0) else 0.0
		var day_factor := lerpf(0.18, 1.0, clampf(diurnal, 0.0, 1.0))
		var regime_fac := clampf(sim.weather.regime_solar_factor(), 0.1, 1.0)
		var base_energy := BASE_SUN_ENERGY * day_factor * regime_fac
		var clear_col := Color(1.0, 0.96, 0.88)
		var storm_col := Color(0.68, 0.76, 0.88)
		if heatwave_active and rain_intensity <= 0.0:
			sun.light_energy = base_energy * HEATWAVE_ENERGY_BOOST
			sun.light_color = HEATWAVE_SUN_COLOR.lerp(storm_col, 1.0 - regime_fac)
		else:
			sun.light_energy = base_energy
			sun.light_color = clear_col.lerp(storm_col, 1.0 - regime_fac)

	if w_env != null and w_env.environment != null and w_env.environment.sky != null:
		var sky_mat := w_env.environment.sky.sky_material
		if sky_mat is ProceduralSkyMaterial:
			var psm := sky_mat as ProceduralSkyMaterial
			var regime_fac := clampf(sim.weather.regime_solar_factor(), 0.1, 1.0)
			if heatwave_active and rain_intensity <= 0.0:
				psm.sky_top_color = Color(0.28, 0.44, 0.66).lerp(Color(0.16, 0.21, 0.28), 1.0 - regime_fac)
				psm.sky_horizon_color = Color(0.94, 0.77, 0.56).lerp(Color(0.36, 0.41, 0.48), 1.0 - regime_fac)
			else:
				psm.sky_top_color = Color(0.24, 0.45, 0.72).lerp(Color(0.16, 0.21, 0.28), 1.0 - regime_fac)
				psm.sky_horizon_color = Color(0.68, 0.77, 0.86).lerp(Color(0.36, 0.41, 0.48), 1.0 - regime_fac)


func _update_hazard_beacons() -> Dictionary:
	var zone_severity: Dictionary = {}
	for entry in sim.hazards.active_hazards.values():
		var raw_zone := str(entry.get("zone", "")).strip_edges().to_lower()
		var sev := str(entry.get("severity", "amber"))
		var beacon_zone := str(HAZARD_ZONE_BEACON_MAP.get(raw_zone, raw_zone))
		if not world_builder.hazard_beacon_materials.has(beacon_zone):
			beacon_zone = "central_atrium"
		if not world_builder.hazard_beacon_materials.has(beacon_zone):
			continue
		var prev := str(zone_severity.get(beacon_zone, ""))
		if prev != "red":
			zone_severity[beacon_zone] = "red" if sev == "red" else "amber"

	var amber_pulse := 0.5 + 0.5 * sin(_pulse_time * 4.5)
	var red_pulse := 0.5 + 0.5 * sin(_pulse_time * 10.5)

	for zid in world_builder.hazard_beacon_materials.keys():
		var mat := world_builder.hazard_beacon_materials[zid] as StandardMaterial3D
		if mat == null:
			continue
		var sev := str(zone_severity.get(zid, ""))
		mat.emission_enabled = true
		if sev == "red":
			mat.emission = Color(1.0, 0.12, 0.10)
			mat.emission_energy_multiplier = lerpf(2.2, 5.2, red_pulse)
		elif sev == "amber":
			mat.emission = Color(1.0, 0.65, 0.10)
			mat.emission_energy_multiplier = lerpf(1.2, 3.0, amber_pulse)
		else:
			mat.emission = Color(0.10, 0.35, 0.20)
			mat.emission_energy_multiplier = 0.25

	return zone_severity


func _apply_led_severity(
	mat: StandardMaterial3D,
	severity: String,
	nominal_col: Color,
	nominal_energy: float
) -> void:
	if mat == null:
		return
	var amber_pulse := 0.5 + 0.5 * sin(_pulse_time * 4.5)
	var red_pulse := 0.5 + 0.5 * sin(_pulse_time * 10.5)
	mat.emission_enabled = true
	if severity == "red":
		mat.emission = Color(1.0, 0.14, 0.10)
		mat.emission_energy_multiplier = lerpf(2.2, 4.8, red_pulse)
	elif severity == "amber":
		mat.emission = Color(1.0, 0.66, 0.12)
		mat.emission_energy_multiplier = lerpf(1.4, 3.0, amber_pulse)
	else:
		mat.emission = nominal_col
		mat.emission_energy_multiplier = nominal_energy


func _update_bio_bench_lights() -> bool:
	var bp_sev := ""
	if sim.hazards.has_hazard("bioprint_viability_collapse") or float(sim.bio_labs.bioprinting.get("cell_viability_pct", 100.0)) < 50.0:
		bp_sev = "red"
	elif sim.hazards.has_hazard("bioprint_sterility_breach") or float(sim.bio_labs.bioprinting.get("sterility_pct", 100.0)) < 65.0:
		bp_sev = "amber"

	var regen_sev := ""
	if sim.hazards.has_hazard("regen_culture_contaminated") or bool(sim.bio_labs.regen.get("contaminated", false)):
		regen_sev = "red"
	elif sim.hazards.has_hazard("regen_media_stale") or float(sim.bio_labs.regen.get("media_freshness_pct", 100.0)) < 30.0:
		regen_sev = "amber"

	var womb_sev := ""
	if sim.hazards.has_hazard("womb_bus_failover_fault") or bool(sim.bio_labs.womb.get("fault_latched", false)):
		womb_sev = "red"
	elif sim.hazards.has_hazard("womb_thermal_bus_drift"):
		womb_sev = "amber"

	var diaper_sev := ""
	if (
		sim.hazards.has_hazard("diaper_pinch_force_hazard")
		or sim.hazards.has_hazard("diaper_dryer_overheat")
		or bool(sim.bio_labs.diaper.get("jammed", false))
	):
		diaper_sev = "red"

	var severities := {
		"bioprinting_lab": bp_sev,
		"regen_lab": regen_sev,
		"womb_bench": womb_sev,
		"diaper_bench": diaper_sev,
	}
	var nominal_colors := {
		"bioprinting_lab": Color(0.16, 0.88, 0.92),
		"regen_lab": Color(0.18, 0.88, 0.62),
		"womb_bench": Color(0.24, 0.80, 0.96),
		"diaper_bench": Color(0.22, 0.86, 0.68),
	}

	var any_bio_hazard := (not bp_sev.is_empty()) or (not regen_sev.is_empty()) or (not womb_sev.is_empty()) or (not diaper_sev.is_empty())
	if not any_bio_hazard:
		for entry in sim.hazards.active_hazards.values():
			var rz := str(entry.get("zone", "")).strip_edges().to_lower()
			if rz == "bio_wing" or rz == "bioprinting_lab" or rz == "regen_lab" or rz == "bio_lab":
				any_bio_hazard = true
				break

	for bkey in severities.keys():
		var mat := world_builder.bio_bench_materials.get(bkey, null) as StandardMaterial3D
		if mat == null:
			continue
		var nom_energy := 0.85
		if bkey == "bioprinting_lab" and not str(sim.bio_labs.bioprinting.get("active_batch", "")).is_empty():
			nom_energy = 1.25
		elif bkey == "regen_lab" and bool(sim.bio_labs.regen.get("assay_active", false)):
			nom_energy = 1.25
		_apply_led_severity(mat, str(severities[bkey]), nominal_colors[bkey], nom_energy)

	return any_bio_hazard


func _update_kitchen_fridge_light() -> bool:
	var has_spoil_hazard := sim.hazards.has_hazard("kitchen_spoilage")
	var spoilage_active := has_spoil_hazard or sim.kitchen.fridge_temp_c > 8.0
	var sev := ""
	if has_spoil_hazard:
		var h_entry: Dictionary = sim.hazards.active_hazards["kitchen_spoilage"]
		sev = "red" if str(h_entry.get("severity", "amber")) == "red" else "amber"
	if sim.kitchen.fridge_temp_c >= 14.0:
		sev = "red"
	elif sev.is_empty() and (sim.kitchen.fridge_temp_c > 8.0 or not sim.kitchen.fridge_enabled):
		sev = "amber"

	_apply_led_severity(
		world_builder.kitchen_fridge_material,
		sev,
		Color(0.18, 0.78, 0.92),
		0.85
	)
	return spoilage_active


func _update_offworld_fission_and_radiator() -> Dictionary:
	if sim == null or sim.offworld_eclss == null or world_builder == null:
		return {
			"fission_state": "standby",
			"radiator_state": "standby",
			"radiator_scale_x": 1.0,
		}

	var eclss := sim.offworld_eclss
	world_builder.update_offworld_radiator_visual(eclss.radiator_area_m2)
	var rad_scale := (
		world_builder.radiator_wings_node.scale.x
		if (world_builder.radiator_wings_node != null and is_instance_valid(world_builder.radiator_wings_node))
		else 1.0
	)

	var fission_mat := world_builder.fission_status_material
	var rad_mat := world_builder.radiator_panel_material

	if not eclss.pressurized_habitat:
		if fission_mat != null:
			fission_mat.emission_enabled = true
			fission_mat.emission = Color(0.12, 0.34, 0.45)
			fission_mat.emission_energy_multiplier = 0.25
		if rad_mat != null:
			rad_mat.emission_enabled = true
			rad_mat.emission = Color(0.25, 0.35, 0.45)
			rad_mat.emission_energy_multiplier = 0.10
		return {
			"fission_state": "standby",
			"radiator_state": "standby",
			"radiator_scale_x": rad_scale,
		}

	var amber_pulse := 0.5 + 0.5 * sin(_pulse_time * 4.5)
	var red_pulse := 0.5 + 0.5 * sin(_pulse_time * 10.5)

	var dep_red := _has_red_hazard("eclss_cabin_depressurization") or eclss.cabin_pressure_kpa < 72.0
	var rad_hazard := sim.hazards.has_hazard("eclss_radiator_overheat")
	var rad_red := _has_red_hazard("eclss_radiator_overheat") or (eclss.radiator_required_m2 > 0.0 and eclss.radiator_area_m2 < eclss.radiator_required_m2 * 0.90)
	var scram_or_offline := (
		eclss.scram_test_active
		or sim.hazards.has_hazard("eclss_fission_scram")
		or (not eclss.fission_enabled)
		or (eclss.fission_output_kwe <= 0.1)
	)

	var fission_state := "nominal"
	if dep_red or rad_red:
		fission_state = "critical"
	elif scram_or_offline:
		fission_state = "scram"

	if fission_mat != null:
		fission_mat.emission_enabled = true
		if fission_state == "critical":
			fission_mat.emission = Color(1.0, 0.14, 0.10)
			fission_mat.emission_energy_multiplier = lerpf(2.4, 5.2, red_pulse)
		elif fission_state == "scram":
			fission_mat.emission = Color(1.0, 0.66, 0.12)
			fission_mat.emission_energy_multiplier = lerpf(1.4, 3.0, amber_pulse)
		else:
			fission_mat.emission = Color(0.14, 0.78, 1.0)
			fission_mat.emission_energy_multiplier = 1.65

	var radiator_state := "nominal"
	if rad_hazard or eclss.radiator_margin_pct < 0.0:
		radiator_state = "overheat"
	elif eclss.radiator_margin_pct < 15.0:
		radiator_state = "warm"

	if rad_mat != null:
		rad_mat.emission_enabled = true
		if radiator_state == "overheat":
			rad_mat.emission = Color(1.0, 0.24, 0.08)
			rad_mat.emission_energy_multiplier = lerpf(2.0, 4.4, red_pulse)
		elif radiator_state == "warm":
			rad_mat.emission = Color(1.0, 0.62, 0.14)
			rad_mat.emission_energy_multiplier = lerpf(1.0, 2.2, amber_pulse)
		else:
			rad_mat.emission = Color(0.55, 0.80, 0.98)
			rad_mat.emission_energy_multiplier = 0.45

	return {
		"fission_state": fission_state,
		"radiator_state": radiator_state,
		"radiator_scale_x": rad_scale,
	}
