class_name BiomeConfig
extends RefCounted

const DEFAULT_BIOME_ID := "earth_underground_fl"

const BIOME_IDS: Array[String] = [
	"earth_underground_fl",
	"lunar_south_pole",
	"martian_lava_tube",
	"orbital_spin_ring",
]


static func get_biome_ids() -> Array[String]:
	var out: Array[String] = []
	for bid in BIOME_IDS:
		out.append(bid)
	return out


static func is_valid_biome(biome_id: String) -> bool:
	return BIOME_IDS.has(biome_id)


static func normalize_biome_id(biome_id: String) -> String:
	var trimmed := biome_id.strip_edges()
	if is_valid_biome(trimmed):
		return trimmed
	return DEFAULT_BIOME_ID


static func get_biome(biome_id: String, catalog: Dictionary = {}) -> Dictionary:
	var norm_id := normalize_biome_id(biome_id)
	var data := _default_biome(norm_id)

	if not catalog.is_empty():
		var anchors_var: Variant = catalog.get("verified_anchors", {})
		if anchors_var is Dictionary:
			var anchors: Dictionary = anchors_var
			_apply_catalog_anchors(norm_id, data, anchors)
		var biomes_var: Variant = catalog.get("offworld_biomes", [])
		if biomes_var is Array:
			for entry in (biomes_var as Array):
				if entry is Dictionary and str((entry as Dictionary).get("id", "")) == norm_id:
					_overlay_catalog_entry(data, entry as Dictionary)
					break

	return data


static func _default_biome(norm_id: String) -> Dictionary:
	match norm_id:
		"lunar_south_pole":
			return {
				"id": "lunar_south_pole",
				"title": "Lunar South Pole Subsurface Crater",
				"short_label": "Lunar Pole (0.17g)",
				"gravity_m_s2": 1.62,
				"gravity_scale": 0.165,
				"exterior_pressure_kpa": 0.0,
				"pressurized_habitat": true,
				"sink_temp_k": 200.0,
				"radiator_flux_w_per_m2": 263.779496,
				"fission_nominal_kwe": 43.0,
				"battery_buffer_kwh": 1422.59,
				"solar_multiplier": 0.45,
				"dust_storm_possible": false,
				"default_weather": "clear",
				"sky_top_hex": "#04060b",
				"sky_horizon_hex": "#0b101a",
				"ground_hex": "#696d73",
				"fog_enabled": false,
				"fog_color_hex": "#10141c",
				"fog_density": 0.0,
				"sun_color_hex": "#f5f8ff",
				"sun_energy": 1.85,
				"surface_title": "LUNAR SOUTH POLE PRESSURIZED AIRLOCK",
				"physical_flight_ready": false,
				"habitability_assessed": false,
				"provenance": "verified_settlement_007",
			}
		"martian_lava_tube":
			return {
				"id": "martian_lava_tube",
				"title": "Martian Subsurface Lava Tube",
				"short_label": "Mars Tube (0.38g)",
				"gravity_m_s2": 3.72,
				"gravity_scale": 0.379,
				"exterior_pressure_kpa": 0.65,
				"pressurized_habitat": true,
				"sink_temp_k": 240.0,
				"radiator_flux_w_per_m2": 180.986585,
				"fission_nominal_kwe": 43.0,
				"battery_buffer_kwh": 1422.33,
				"solar_multiplier": 0.43,
				"dust_storm_possible": true,
				"default_weather": "clear",
				"sky_top_hex": "#73422c",
				"sky_horizon_hex": "#c4845a",
				"ground_hex": "#8c4a30",
				"fog_enabled": true,
				"fog_color_hex": "#b87a52",
				"fog_density": 0.008,
				"sun_color_hex": "#ffd8b8",
				"sun_energy": 1.15,
				"surface_title": "MARTIAN LAVA TUBE PRESSURIZED AIRLOCK",
				"physical_flight_ready": false,
				"habitability_assessed": false,
				"provenance": "verified_settlement_007",
			}
		"orbital_spin_ring":
			return {
				"id": "orbital_spin_ring",
				"title": "Deep-Space Orbital Spin-Ring Habitat",
				"short_label": "Orbital Ring (0.65g)",
				"gravity_m_s2": 6.38,
				"gravity_scale": 0.65,
				"exterior_pressure_kpa": 0.0,
				"pressurized_habitat": true,
				"sink_temp_k": 50.0,
				"radiator_flux_w_per_m2": 340.595349,
				"fission_nominal_kwe": 43.0,
				"battery_buffer_kwh": 1422.59,
				"solar_multiplier": 1.25,
				"dust_storm_possible": false,
				"default_weather": "clear",
				"sky_top_hex": "#02040a",
				"sky_horizon_hex": "#0a1628",
				"ground_hex": "#3b434d",
				"fog_enabled": false,
				"fog_color_hex": "#08101c",
				"fog_density": 0.0,
				"sun_color_hex": "#eef6ff",
				"sun_energy": 1.65,
				"surface_title": "ORBITAL SPIN-RING PRESSURIZED DECK",
				"physical_flight_ready": false,
				"habitability_assessed": false,
				"provenance": "verified_settlement_007",
			}
		_:
			return {
				"id": "earth_underground_fl",
				"title": "Earth Underground Bell Labs (FL)",
				"short_label": "Earth FL (1.0g)",
				"gravity_m_s2": 9.81,
				"gravity_scale": 1.0,
				"exterior_pressure_kpa": 101.3,
				"pressurized_habitat": false,
				"sink_temp_k": 295.0,
				"radiator_flux_w_per_m2": 0.0,
				"fission_nominal_kwe": 0.0,
				"battery_buffer_kwh": 140.0,
				"solar_multiplier": 1.0,
				"dust_storm_possible": false,
				"default_weather": "clear",
				"sky_top_hex": "#3d73b8",
				"sky_horizon_hex": "#adc4db",
				"ground_hex": "#3f5938",
				"fog_enabled": true,
				"fog_color_hex": "#a6b8c7",
				"fog_density": 0.0035,
				"sun_color_hex": "#fff5e0",
				"sun_energy": 1.35,
				"surface_title": "CONCEALED FLORIDA SURFACE PARCEL",
				"physical_flight_ready": false,
				"habitability_assessed": false,
				"provenance": "verified_settlement_007",
			}


static func _apply_catalog_anchors(norm_id: String, data: Dictionary, anchors: Dictionary) -> void:
	match norm_id:
		"earth_underground_fl":
			if _is_finite_num(anchors.get("fl_recommended_battery_kwh", null)):
				data["battery_buffer_kwh"] = snappedf(float(anchors["fl_recommended_battery_kwh"]), 0.01)
		"lunar_south_pole":
			if _is_finite_num(anchors.get("moon_subsurface_fission_kwe", null)):
				data["fission_nominal_kwe"] = float(anchors["moon_subsurface_fission_kwe"])
			if _is_finite_num(anchors.get("moon_subsurface_24h_battery_kwh", null)):
				data["battery_buffer_kwh"] = snappedf(float(anchors["moon_subsurface_24h_battery_kwh"]), 0.01)
			if _is_finite_num(anchors.get("deep_space_radiator_flux_200k_w_m2", null)):
				data["radiator_flux_w_per_m2"] = float(anchors["deep_space_radiator_flux_200k_w_m2"])
		"martian_lava_tube":
			if _is_finite_num(anchors.get("mars_subsurface_fission_kwe", null)):
				data["fission_nominal_kwe"] = float(anchors["mars_subsurface_fission_kwe"])
			if _is_finite_num(anchors.get("mars_subsurface_24h_battery_kwh", null)):
				data["battery_buffer_kwh"] = snappedf(float(anchors["mars_subsurface_24h_battery_kwh"]), 0.01)
			if _is_finite_num(anchors.get("deep_space_radiator_flux_240k_w_m2", null)):
				data["radiator_flux_w_per_m2"] = float(anchors["deep_space_radiator_flux_240k_w_m2"])
		"orbital_spin_ring":
			if _is_finite_num(anchors.get("moon_subsurface_fission_kwe", null)):
				data["fission_nominal_kwe"] = float(anchors["moon_subsurface_fission_kwe"])
			if _is_finite_num(anchors.get("moon_subsurface_24h_battery_kwh", null)):
				data["battery_buffer_kwh"] = snappedf(float(anchors["moon_subsurface_24h_battery_kwh"]), 0.01)
			if _is_finite_num(anchors.get("deep_space_radiator_flux_50k_w_m2", null)):
				data["radiator_flux_w_per_m2"] = float(anchors["deep_space_radiator_flux_50k_w_m2"])


static func _overlay_catalog_entry(data: Dictionary, entry: Dictionary) -> void:
	for str_key in [
		"title",
		"short_label",
		"default_weather",
		"sky_top_hex",
		"sky_horizon_hex",
		"ground_hex",
		"fog_color_hex",
		"sun_color_hex",
		"surface_title",
		"provenance",
		"disclaimer",
	]:
		if typeof(entry.get(str_key, null)) == TYPE_STRING and not str(entry[str_key]).is_empty():
			data[str_key] = str(entry[str_key])
	for num_key in [
		"gravity_m_s2",
		"gravity_scale",
		"exterior_pressure_kpa",
		"sink_temp_k",
		"radiator_flux_w_per_m2",
		"fission_nominal_kwe",
		"battery_buffer_kwh",
		"solar_multiplier",
		"fog_density",
		"sun_energy",
	]:
		if _is_finite_num(entry.get(num_key, null)):
			data[num_key] = float(entry[num_key])
	for bool_key in ["pressurized_habitat", "dust_storm_possible", "fog_enabled"]:
		if typeof(entry.get(bool_key, null)) == TYPE_BOOL:
			data[bool_key] = bool(entry[bool_key])
	data["physical_flight_ready"] = false
	data["habitability_assessed"] = false


static func _is_finite_num(v: Variant) -> bool:
	var vt := typeof(v)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return false
	return is_finite(float(v))
