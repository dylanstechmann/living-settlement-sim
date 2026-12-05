class_name RecreationAndAnimalsSim
extends RefCounted

const VALID_DRILLS: Array[String] = ["sit", "heel", "fetch", "agility"]
const VALID_SPORTS_MODES: Array[String] = ["soccer", "tennis"]
const FEED_KG_PER_ANIMAL := 0.25
const ANIMAL_WATER_L_PER_H := 0.12

const DRILL_PROFILES := {
	"sit": {"obedience": 5.0, "mood": 3.0, "hunger": 3.0, "hydration": -1.5},
	"heel": {"obedience": 6.5, "mood": 4.0, "hunger": 4.5, "hydration": -2.0},
	"fetch": {"obedience": 7.5, "mood": 7.0, "hunger": 6.5, "hydration": -3.5},
	"agility": {"obedience": 9.0, "mood": 6.0, "hunger": 8.0, "hydration": -4.5},
}

var animals: Array[Dictionary] = []
var sports: Dictionary = {}
var gym: Dictionary = {}


func _init() -> void:
	_reset_defaults()


func _reset_defaults() -> void:
	animals = [
		{
			"id": "rover-01",
			"name": "Rover-01",
			"species": "border_collie",
			"obedience_pct": 55.0,
			"hunger_pct": 20.0,
			"hydration_pct": 95.0,
			"health_pct": 100.0,
			"mood_pct": 85.0,
			"sheltered": true,
			"last_command": "idle",
		},
		{
			"id": "clover-02",
			"name": "Clover-02",
			"species": "dwarf_dairy_goat",
			"obedience_pct": 45.0,
			"hunger_pct": 20.0,
			"hydration_pct": 95.0,
			"health_pct": 100.0,
			"mood_pct": 85.0,
			"sheltered": true,
			"last_command": "idle",
		},
	]
	sports = {
		"mode": "soccer",
		"player_score": 0,
		"robot_score": 0,
		"rallies_completed": 0,
		"total_kicks": 0,
		"last_kick_power": 0.0,
		"rally_accum_h": 0.0,
	}
	gym = {
		"barbell_load_kg": 60.0,
		"player_strength_index": 100.0,
		"player_fatigue_pct": 0.0,
		"reps_completed": 0,
		"strain_warning_active": false,
		"robot_gym_accum_h": 0.0,
	}


func _sanitize_finite(v: Variant, fallback: float) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return f


func _sanitize_nonneg(v: Variant, fallback: float = 0.0) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return maxf(0.0, f)


func _raise(hazards: HazardEngine, id: String, severity: String, zone: String, message: String, now_h: float) -> void:
	if hazards != null:
		hazards.raise_hazard(id, severity, zone, message, now_h)


func _clear(hazards: HazardEngine, id: String) -> void:
	if hazards != null:
		hazards.clear_hazard(id)


# ==============================================================================
# 1. Surface Animal Pen (Rover-01 Border Collie & Clover-02 Dwarf Dairy Goat)
# ==============================================================================

func get_animal(animal_id: String) -> Dictionary:
	var clean_id := animal_id.strip_edges()
	for entry in animals:
		if str(entry.get("id", "")) == clean_id:
			return entry
	return {}


func get_animal_ids() -> Array[String]:
	var ids: Array[String] = []
	for entry in animals:
		ids.append(str(entry.get("id", "")))
	return ids


func is_pen_sheltered() -> bool:
	if animals.is_empty():
		return true
	for entry in animals:
		if not bool(entry.get("sheltered", true)):
			return false
	return true


func toggle_pen_shelter(sheltered: bool) -> void:
	for entry in animals:
		entry["sheltered"] = sheltered


func train_animal(animal_id: String, drill: String) -> Dictionary:
	var a := get_animal(animal_id)
	if a.is_empty():
		return {"ok": false, "reason": "unknown_animal", "animal_id": animal_id, "drill": drill}
	var canonical_drill := drill.strip_edges().to_lower()
	if not VALID_DRILLS.has(canonical_drill):
		return {"ok": false, "reason": "unknown_drill", "animal_id": animal_id, "drill": drill}

	var prof: Dictionary = DRILL_PROFILES[canonical_drill]
	var hunger_cur := clampf(_sanitize_nonneg(a.get("hunger_pct", 20.0), 20.0), 0.0, 100.0)
	var health_cur := clampf(_sanitize_nonneg(a.get("health_pct", 100.0), 100.0), 0.0, 100.0)
	var energy_mult := 0.5 if (hunger_cur >= 80.0 or health_cur < 40.0) else 1.0

	var next_ob := clampf(_sanitize_nonneg(a.get("obedience_pct", 50.0), 50.0) + float(prof["obedience"]) * energy_mult, 0.0, 100.0)
	var next_mood := clampf(_sanitize_nonneg(a.get("mood_pct", 85.0), 85.0) + float(prof["mood"]) * energy_mult, 0.0, 100.0)
	var next_hunger := clampf(hunger_cur + float(prof["hunger"]), 0.0, 100.0)
	var next_hydr := clampf(_sanitize_nonneg(a.get("hydration_pct", 95.0), 95.0) + float(prof["hydration"]), 0.0, 100.0)

	a["obedience_pct"] = next_ob
	a["mood_pct"] = next_mood
	a["hunger_pct"] = next_hunger
	a["hydration_pct"] = next_hydr
	a["last_command"] = canonical_drill

	return {
		"ok": true,
		"reason": "",
		"animal_id": str(a["id"]),
		"drill": canonical_drill,
		"obedience_pct": next_ob,
		"mood_pct": next_mood,
		"hunger_pct": next_hunger,
		"hydration_pct": next_hydr,
	}


func feed_animals(kitchen: KitchenSim) -> Dictionary:
	if kitchen == null:
		return {"ok": false, "reason": "kitchen_required", "animals_fed": 0, "food_kg_used": 0.0}
	if animals.is_empty():
		return {"ok": true, "reason": "", "animals_fed": 0, "food_kg_used": 0.0}

	var raw_avail := _sanitize_nonneg(kitchen.raw_food_kg, 0.0)
	var meals_avail := _sanitize_nonneg(kitchen.prepared_meals, 0.0)
	var meals_kg_equiv := meals_avail * KitchenSim.KG_PER_MEAL
	var total_avail_kg := raw_avail + meals_kg_equiv

	if total_avail_kg < FEED_KG_PER_ANIMAL - 1e-6:
		return {
			"ok": false,
			"reason": "insufficient_food",
			"animals_fed": 0,
			"food_kg_used": 0.0,
		}

	var max_fed := mini(animals.size(), int(floor((total_avail_kg + 1e-6) / FEED_KG_PER_ANIMAL)))
	var needed_kg := float(max_fed) * FEED_KG_PER_ANIMAL
	var from_raw := minf(needed_kg, raw_avail)
	kitchen.raw_food_kg = maxf(0.0, raw_avail - from_raw)

	var rem_kg := maxf(0.0, needed_kg - from_raw)
	var meals_used := 0.0
	if rem_kg > 1e-6:
		meals_used = minf(meals_avail, rem_kg / KitchenSim.KG_PER_MEAL)
		kitchen.prepared_meals = maxf(0.0, meals_avail - meals_used)

	for i in range(max_fed):
		var a: Dictionary = animals[i]
		a["hunger_pct"] = clampf(_sanitize_nonneg(a.get("hunger_pct", 0.0), 0.0) - 55.0, 0.0, 100.0)
		a["mood_pct"] = clampf(_sanitize_nonneg(a.get("mood_pct", 85.0), 85.0) + 10.0, 0.0, 100.0)
		a["hydration_pct"] = clampf(_sanitize_nonneg(a.get("hydration_pct", 95.0), 95.0) + 15.0, 0.0, 100.0)
		a["health_pct"] = clampf(_sanitize_nonneg(a.get("health_pct", 100.0), 100.0) + 5.0, 0.0, 100.0)

	return {
		"ok": true,
		"reason": "",
		"animals_fed": max_fed,
		"food_kg_used": from_raw + meals_used * KitchenSim.KG_PER_MEAL,
		"raw_kg_used": from_raw,
		"meals_used": meals_used,
	}


# ==============================================================================
# 2. Surface Sports Court (Soccer / Tennis)
# ==============================================================================

func set_sport_mode(mode: String) -> bool:
	var clean := mode.strip_edges().to_lower()
	if not VALID_SPORTS_MODES.has(clean):
		return false
	sports["mode"] = clean
	return true


func record_kick(power: float, by_robot: bool = false) -> Dictionary:
	var safe_power := _sanitize_nonneg(power, 5.0)
	sports["total_kicks"] = int(sports.get("total_kicks", 0)) + 1
	sports["last_kick_power"] = safe_power
	sports["rallies_completed"] = int(sports.get("rallies_completed", 0)) + 1
	return {
		"ok": true,
		"mode": str(sports.get("mode", "soccer")),
		"power": safe_power,
		"by_robot": by_robot,
		"rallies_completed": int(sports["rallies_completed"]),
		"total_kicks": int(sports["total_kicks"]),
		"player_score": int(sports.get("player_score", 0)),
		"robot_score": int(sports.get("robot_score", 0)),
	}


func record_goal(scorer: String) -> void:
	var clean := scorer.strip_edges().to_lower()
	if clean == "player" or clean == "human":
		sports["player_score"] = int(sports.get("player_score", 0)) + 1
	elif clean == "robot" or clean.begins_with("robot") or clean == "atlas-01" or clean == "pocketpal-02" or clean.begins_with("anthro-"):
		sports["robot_score"] = int(sports.get("robot_score", 0)) + 1


# ==============================================================================
# 3. Weightlifting Rack (Review Focus #2: Zero Artificial Safety Lockouts)
# ==============================================================================

func set_barbell_load_kg(load_kg: float) -> void:
	var cur := _sanitize_nonneg(gym.get("barbell_load_kg", 60.0), 60.0)
	if is_nan(load_kg) or is_inf(load_kg):
		return
	# Accept 20..300+ kg verbatim with zero artificial upper clamp or refusal
	gym["barbell_load_kg"] = maxf(20.0, load_kg) if load_kg >= 0.0 else maxf(20.0, cur)


func perform_lift_set(
	reps: int,
	kitchen: KitchenSim,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	if reps <= 0:
		return {
			"ok": false,
			"reason": "invalid_reps",
			"barbell_load_kg": float(gym.get("barbell_load_kg", 60.0)),
			"attempted_reps": reps,
			"reps_completed_delta": 0,
			"total_reps_completed": int(gym.get("reps_completed", 0)),
			"overloaded": false,
			"strain_severity": "",
			"player_fatigue_pct": float(gym.get("player_fatigue_pct", 0.0)),
			"player_strength_index": float(gym.get("player_strength_index", 100.0)),
			"crew_stamina_pct": kitchen.crew_stamina_pct if kitchen != null else 0.0,
			"strain_warning_active": bool(gym.get("strain_warning_active", false)),
		}

	var safe_now_h := _sanitize_nonneg(now_h, 0.0)
	var load_kg := maxf(20.0, _sanitize_nonneg(gym.get("barbell_load_kg", 60.0), 60.0))
	var strength_idx := clampf(_sanitize_nonneg(gym.get("player_strength_index", 100.0), 100.0), 10.0, 500.0)
	var fatigue_before := clampf(_sanitize_nonneg(gym.get("player_fatigue_pct", 0.0), 0.0), 0.0, 100.0)
	var stamina_before := clampf(_sanitize_nonneg(kitchen.crew_stamina_pct, 95.0), 0.0, 100.0) if kitchen != null else 95.0

	var safe_working_kg := strength_idx * 1.15
	var red_overload_kg := strength_idx * 1.60
	var effective_safe_kg := maxf(
		20.0,
		safe_working_kg * (1.0 - 0.45 * (fatigue_before / 100.0)) * (0.55 + 0.45 * (stamina_before / 100.0))
	)
	var load_ratio := load_kg / effective_safe_kg

	var overloaded := (load_kg > effective_safe_kg) or (fatigue_before >= 75.0) or (stamina_before <= 20.0)
	var strain_severity := ""
	var actual_reps := reps
	var fatigue_delta := 0.0
	var stamina_drain := 0.0
	var strength_gain := 0.0

	if overloaded:
		var is_red := (load_kg >= red_overload_kg) or (load_ratio >= 1.5) or (fatigue_before >= 75.0) or (stamina_before <= 20.0)
		strain_severity = "red" if is_red else "amber"
		gym["strain_warning_active"] = true

		if is_red and (load_ratio >= 1.75 or fatigue_before >= 70.0):
			actual_reps = mini(reps, maxi(0, int(floor(float(reps) * 0.25))))
		else:
			actual_reps = reps

		fatigue_delta = clampf((2.2 * float(reps) * (load_kg / 60.0)) * (1.8 if is_red else 1.3), 10.0, 65.0)
		stamina_drain = clampf((1.8 * float(reps) * (load_kg / 60.0)) * (1.6 if is_red else 1.2), 8.0, 50.0)
		strength_gain = 0.0 if is_red else clampf(0.15 * float(actual_reps), 0.0, 1.5)

		_raise(
			hazards,
			"gym_overload_strain",
			strain_severity,
			"gym_rack",
			"Weightlifting overload strain at %.0f kg (fatigue %.0f%%, stamina %.0f%%)" % [
				load_kg,
				clampf(fatigue_before + fatigue_delta, 0.0, 100.0),
				clampf(stamina_before - stamina_drain, 0.0, 100.0),
			],
			safe_now_h
		)
	else:
		fatigue_delta = clampf(2.0 * float(reps) * (load_kg / 60.0), 1.0, 30.0)
		stamina_drain = clampf(1.5 * float(reps) * (load_kg / 60.0), 1.0, 25.0)
		strength_gain = clampf(0.35 * float(reps) * (load_kg / 60.0), 0.1, 4.0)
		if fatigue_before + fatigue_delta <= 50.0:
			gym["strain_warning_active"] = false
			_clear(hazards, "gym_overload_strain")

	gym["reps_completed"] = int(gym.get("reps_completed", 0)) + actual_reps
	gym["player_fatigue_pct"] = clampf(fatigue_before + fatigue_delta, 0.0, 100.0)
	gym["player_strength_index"] = clampf(strength_idx + strength_gain, 10.0, 500.0)

	if kitchen != null:
		kitchen.crew_stamina_pct = clampf(stamina_before - stamina_drain, 0.0, 100.0)

	return {
		"ok": true,
		"reason": "",
		"barbell_load_kg": load_kg,
		"attempted_reps": reps,
		"reps_completed_delta": actual_reps,
		"total_reps_completed": int(gym["reps_completed"]),
		"overloaded": overloaded,
		"strain_severity": strain_severity,
		"player_fatigue_pct": float(gym["player_fatigue_pct"]),
		"player_strength_index": float(gym["player_strength_index"]),
		"crew_stamina_pct": kitchen.crew_stamina_pct if kitchen != null else 0.0,
		"strain_warning_active": bool(gym["strain_warning_active"]),
	}


# ==============================================================================
# Stepping, Water Demand, Status Summary & Atomic Save / Load
# ==============================================================================

func compute_water_demand_l(dt_h: float) -> float:
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return 0.0
	return ANIMAL_WATER_L_PER_H * float(animals.size()) * dt_h


func step_hours(
	dt_h: float,
	weather: WeatherEngine,
	kitchen: KitchenSim,
	robot_animal_h: float,
	robot_sports_h: float,
	robot_gym_h: float,
	hazards: HazardEngine,
	now_h: float
) -> Dictionary:
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return {
			"water_demand_l": 0.0,
			"exposed_animals": 0,
			"animals_count": animals.size(),
			"sports_mode": str(sports.get("mode", "soccer")),
			"rallies_completed": int(sports.get("rallies_completed", 0)),
			"player_fatigue_pct": float(gym.get("player_fatigue_pct", 0.0)),
			"strain_warning_active": bool(gym.get("strain_warning_active", false)),
		}

	var safe_dt := maxf(0.0, dt_h)
	var safe_now_h := _sanitize_nonneg(now_h, 0.0)
	var safe_animal_h := _sanitize_nonneg(robot_animal_h, 0.0)
	var safe_sports_h := _sanitize_nonneg(robot_sports_h, 0.0)
	var safe_gym_h := _sanitize_nonneg(robot_gym_h, 0.0)

	# --- 1. Animals step & weather exposure check ---
	var regime := weather.regime if weather != null else "clear"
	var seq_id := weather.active_sequence_id if weather != null else ""
	var ambient_c := weather.ambient_temp_c(fposmod(safe_now_h, 24.0)) if weather != null else 26.0
	var is_squall := regime == "hurricane_squall"
	var is_storm := regime == "convective_storm" or is_squall
	var is_heatwave := seq_id == "heatwave_3d" or ambient_c >= 38.0
	var severe_weather := is_storm or is_heatwave

	var exposed_count := 0
	var min_exposed_health := 100.0
	var max_hunger := 0.0

	for a in animals:
		var ob := clampf(_sanitize_nonneg(a.get("obedience_pct", 50.0), 50.0), 0.0, 100.0)
		var hunger := clampf(_sanitize_nonneg(a.get("hunger_pct", 20.0), 20.0), 0.0, 100.0)
		var hydr := clampf(_sanitize_nonneg(a.get("hydration_pct", 95.0), 95.0), 0.0, 100.0)
		var health := clampf(_sanitize_nonneg(a.get("health_pct", 100.0), 100.0), 0.0, 100.0)
		var mood := clampf(_sanitize_nonneg(a.get("mood_pct", 85.0), 85.0), 0.0, 100.0)
		var sheltered := bool(a.get("sheltered", true))

		hunger = clampf(hunger + 1.1 * safe_dt, 0.0, 100.0)

		if safe_animal_h > 0.0:
			ob = clampf(ob + 4.5 * safe_animal_h, 0.0, 100.0)
			mood = clampf(mood + 5.0 * safe_animal_h, 0.0, 100.0)
			a["last_command"] = "robot_drill"

		if severe_weather and not sheltered:
			exposed_count += 1
			var health_drop := 8.0 if is_squall else (6.5 if ambient_c >= 39.5 else 4.5)
			var mood_drop := 12.0 if is_squall else 7.5
			health = clampf(health - health_drop * safe_dt, 0.0, 100.0)
			mood = clampf(mood - mood_drop * safe_dt, 0.0, 100.0)
			if is_heatwave:
				hydr = clampf(hydr - 3.5 * safe_dt, 0.0, 100.0)
			min_exposed_health = minf(min_exposed_health, health)
		else:
			hydr = clampf(hydr + (95.0 - hydr) * (1.0 - exp(-0.4 * safe_dt)), 0.0, 100.0)
			if hunger < 70.0:
				health = clampf(health + 2.0 * safe_dt, 0.0, 100.0)
				mood = clampf(mood + 1.5 * safe_dt, 0.0, 100.0)
			elif hunger >= 80.0:
				mood = clampf(mood - 1.5 * safe_dt, 0.0, 100.0)

		a["obedience_pct"] = ob
		a["hunger_pct"] = hunger
		a["hydration_pct"] = hydr
		a["health_pct"] = health
		a["mood_pct"] = mood
		max_hunger = maxf(max_hunger, hunger)

	if exposed_count > 0:
		var exp_sev := "red" if (is_squall or min_exposed_health < 70.0 or ambient_c >= 40.0) else "amber"
		var cond_label := regime if is_storm else ("heatwave %.1f C" % ambient_c)
		_raise(
			hazards,
			"animal_weather_exposure",
			exp_sev,
			"animal_pen",
			"%d unsheltered animal(s) exposed to %s (min health %.0f%%)" % [exposed_count, cond_label, min_exposed_health],
			safe_now_h
		)
	else:
		_clear(hazards, "animal_weather_exposure")

	if max_hunger >= 80.0:
		_raise(
			hazards,
			"animal_hungry",
			"amber",
			"animal_pen",
			"Companion animals hungry (%.0f%%); feed from kitchen" % max_hunger,
			safe_now_h
		)
	else:
		_clear(hazards, "animal_hungry")

	# --- 2. Robot sports court practice ---
	if safe_sports_h > 0.0:
		var accum := _sanitize_nonneg(sports.get("rally_accum_h", 0.0), 0.0) + safe_sports_h
		var rallies_added := int(floor((accum + 1e-6) / 0.25))
		if rallies_added > 0:
			accum = maxf(0.0, accum - float(rallies_added) * 0.25)
			var prev_rallies := int(sports.get("rallies_completed", 0))
			var next_rallies := prev_rallies + rallies_added
			sports["rallies_completed"] = next_rallies
			sports["total_kicks"] = int(sports.get("total_kicks", 0)) + rallies_added
			var goals_added := int(floor(float(next_rallies) / 3.0)) - int(floor(float(prev_rallies) / 3.0))
			if goals_added > 0:
				sports["robot_score"] = int(sports.get("robot_score", 0)) + goals_added
		sports["rally_accum_h"] = accum

	# --- 3. Weightlifting recovery & robot spotting ---
	var stamina_factor := (clampf(_sanitize_nonneg(kitchen.crew_stamina_pct, 95.0), 0.0, 100.0) / 100.0) if kitchen != null else 0.85
	var fatigue := clampf(_sanitize_nonneg(gym.get("player_fatigue_pct", 0.0), 0.0), 0.0, 100.0)
	var recovery_rate := 8.0 + 7.0 * stamina_factor
	fatigue = clampf(fatigue - recovery_rate * safe_dt, 0.0, 100.0)
	gym["player_fatigue_pct"] = fatigue

	if fatigue <= 25.0:
		gym["strain_warning_active"] = false
		_clear(hazards, "gym_overload_strain")

	if safe_gym_h > 0.0:
		var gym_accum := _sanitize_nonneg(gym.get("robot_gym_accum_h", 0.0), 0.0) + safe_gym_h
		var sets_done := int(floor((gym_accum + 1e-6) / 0.25))
		if sets_done > 0:
			gym_accum = maxf(0.0, gym_accum - float(sets_done) * 0.25)
			gym["reps_completed"] = int(gym.get("reps_completed", 0)) + sets_done * 5
		gym["robot_gym_accum_h"] = gym_accum
		gym["player_strength_index"] = clampf(
			_sanitize_nonneg(gym.get("player_strength_index", 100.0), 100.0) + 0.4 * safe_gym_h,
			10.0,
			500.0
		)

	return {
		"water_demand_l": compute_water_demand_l(safe_dt),
		"exposed_animals": exposed_count,
		"animals_count": animals.size(),
		"sports_mode": str(sports.get("mode", "soccer")),
		"rallies_completed": int(sports.get("rallies_completed", 0)),
		"player_fatigue_pct": float(gym["player_fatigue_pct"]),
		"strain_warning_active": bool(gym["strain_warning_active"]),
	}


func get_status_summary() -> String:
	var a_parts: Array[String] = []
	for a in animals:
		a_parts.append("%s(ob %.0f%%,hp %.0f%%,%s)" % [
			str(a.get("name", a.get("id", "pet"))),
			float(a.get("obedience_pct", 0.0)),
			float(a.get("health_pct", 0.0)),
			"sheltered" if bool(a.get("sheltered", true)) else "open",
		])
	var sports_str := "Court:%s %d-%d (rallies %d)" % [
		str(sports.get("mode", "soccer")),
		int(sports.get("player_score", 0)),
		int(sports.get("robot_score", 0)),
		int(sports.get("rallies_completed", 0)),
	]
	var gym_str := "Gym:%.0fkg (str %.0f, fat %.0f%%, reps %d%s)" % [
		float(gym.get("barbell_load_kg", 60.0)),
		float(gym.get("player_strength_index", 100.0)),
		float(gym.get("player_fatigue_pct", 0.0)),
		int(gym.get("reps_completed", 0)),
		",STRAIN" if bool(gym.get("strain_warning_active", false)) else "",
	]
	return "Animals[%s] | %s | %s" % [", ".join(a_parts), sports_str, gym_str]


func to_save_dict() -> Dictionary:
	var saved_animals: Array[Dictionary] = []
	for a in animals:
		saved_animals.append({
			"id": str(a.get("id", "")),
			"name": str(a.get("name", "")),
			"species": str(a.get("species", "")),
			"obedience_pct": float(a.get("obedience_pct", 50.0)),
			"hunger_pct": float(a.get("hunger_pct", 20.0)),
			"hydration_pct": float(a.get("hydration_pct", 95.0)),
			"health_pct": float(a.get("health_pct", 100.0)),
			"mood_pct": float(a.get("mood_pct", 85.0)),
			"sheltered": bool(a.get("sheltered", true)),
			"last_command": str(a.get("last_command", "idle")),
		})
	return {
		"animals": saved_animals,
		"sports": {
			"mode": str(sports.get("mode", "soccer")),
			"player_score": int(sports.get("player_score", 0)),
			"robot_score": int(sports.get("robot_score", 0)),
			"rallies_completed": int(sports.get("rallies_completed", 0)),
			"total_kicks": int(sports.get("total_kicks", 0)),
			"last_kick_power": float(sports.get("last_kick_power", 0.0)),
			"rally_accum_h": float(sports.get("rally_accum_h", 0.0)),
		},
		"gym": {
			"barbell_load_kg": float(gym.get("barbell_load_kg", 60.0)),
			"player_strength_index": float(gym.get("player_strength_index", 100.0)),
			"player_fatigue_pct": float(gym.get("player_fatigue_pct", 0.0)),
			"reps_completed": int(gym.get("reps_completed", 0)),
			"strain_warning_active": bool(gym.get("strain_warning_active", false)),
			"robot_gym_accum_h": float(gym.get("robot_gym_accum_h", 0.0)),
		},
	}


func from_save_dict(d: Dictionary) -> bool:
	if not (d is Dictionary):
		return false
	if not d.has("animals") or not (d["animals"] is Array):
		return false
	if not d.has("sports") or not (d["sports"] is Dictionary):
		return false
	if not d.has("gym") or not (d["gym"] is Dictionary):
		return false

	# --- Validate animals ---
	var raw_animals: Array = d["animals"]
	if raw_animals.is_empty():
		return false
	var staged_animals: Array[Dictionary] = []
	var seen_ids: Dictionary = {}
	for entry in raw_animals:
		if not (entry is Dictionary):
			return false
		var e: Dictionary = entry
		for skey in ["id", "name", "species", "last_command"]:
			if typeof(e.get(skey, null)) != TYPE_STRING:
				return false
		var aid := str(e["id"]).strip_edges()
		if aid.is_empty() or seen_ids.has(aid):
			return false
		seen_ids[aid] = true
		if typeof(e.get("sheltered", null)) != TYPE_BOOL:
			return false
		var ob := _val_float(e, "obedience_pct", 0.0, 100.0)
		var hu := _val_float(e, "hunger_pct", 0.0, 100.0)
		var hy := _val_float(e, "hydration_pct", 0.0, 100.0)
		var he := _val_float(e, "health_pct", 0.0, 100.0)
		var mo := _val_float(e, "mood_pct", 0.0, 100.0)
		if not ob["ok"] or not hu["ok"] or not hy["ok"] or not he["ok"] or not mo["ok"]:
			return false
		staged_animals.append({
			"id": aid,
			"name": str(e["name"]),
			"species": str(e["species"]),
			"obedience_pct": float(ob["value"]),
			"hunger_pct": float(hu["value"]),
			"hydration_pct": float(hy["value"]),
			"health_pct": float(he["value"]),
			"mood_pct": float(mo["value"]),
			"sheltered": bool(e["sheltered"]),
			"last_command": str(e["last_command"]),
		})

	# --- Validate sports ---
	var ds: Dictionary = d["sports"]
	if typeof(ds.get("mode", null)) != TYPE_STRING:
		return false
	var sp_mode := str(ds["mode"])
	if not VALID_SPORTS_MODES.has(sp_mode):
		return false
	var sp_p := _val_int(ds, "player_score", 0)
	var sp_r := _val_int(ds, "robot_score", 0)
	var sp_ral := _val_int(ds, "rallies_completed", 0)
	if not sp_p["ok"] or not sp_r["ok"] or not sp_ral["ok"]:
		return false
	var sp_kicks := 0
	if ds.has("total_kicks"):
		var sk := _val_int(ds, "total_kicks", 0)
		if not sk["ok"]:
			return false
		sp_kicks = int(sk["value"])
	var sp_pwr := 0.0
	if ds.has("last_kick_power"):
		var pw := _val_float(ds, "last_kick_power", 0.0, 1e6)
		if not pw["ok"]:
			return false
		sp_pwr = float(pw["value"])
	var sp_acc := 0.0
	if ds.has("rally_accum_h"):
		var ac := _val_float(ds, "rally_accum_h", 0.0, 100.0)
		if not ac["ok"]:
			return false
		sp_acc = float(ac["value"])

	# --- Validate gym ---
	var dg: Dictionary = d["gym"]
	if typeof(dg.get("strain_warning_active", null)) != TYPE_BOOL:
		return false
	var g_load := _val_float(dg, "barbell_load_kg", 0.0, 1e6)
	var g_str := _val_float(dg, "player_strength_index", 1.0, 1e6)
	var g_fat := _val_float(dg, "player_fatigue_pct", 0.0, 100.0)
	var g_reps := _val_int(dg, "reps_completed", 0)
	if not g_load["ok"] or not g_str["ok"] or not g_fat["ok"] or not g_reps["ok"]:
		return false
	var g_acc := 0.0
	if dg.has("robot_gym_accum_h"):
		var gac := _val_float(dg, "robot_gym_accum_h", 0.0, 100.0)
		if not gac["ok"]:
			return false
		g_acc = float(gac["value"])

	# --- Atomic commit ---
	animals = staged_animals
	sports = {
		"mode": sp_mode,
		"player_score": int(sp_p["value"]),
		"robot_score": int(sp_r["value"]),
		"rallies_completed": int(sp_ral["value"]),
		"total_kicks": sp_kicks,
		"last_kick_power": sp_pwr,
		"rally_accum_h": sp_acc,
	}
	gym = {
		"barbell_load_kg": float(g_load["value"]),
		"player_strength_index": float(g_str["value"]),
		"player_fatigue_pct": float(g_fat["value"]),
		"reps_completed": int(g_reps["value"]),
		"strain_warning_active": bool(dg["strain_warning_active"]),
		"robot_gym_accum_h": g_acc,
	}
	return true


func _val_float(d: Dictionary, key: String, min_v: float, max_v: float) -> Dictionary:
	if not d.has(key):
		return {"ok": false}
	var raw: Variant = d[key]
	var vt := typeof(raw)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return {"ok": false}
	var f := float(raw)
	if is_nan(f) or is_inf(f) or f < min_v or f > max_v:
		return {"ok": false}
	return {"ok": true, "value": f}


func _val_int(d: Dictionary, key: String, min_v: int) -> Dictionary:
	if not d.has(key):
		return {"ok": false}
	var raw: Variant = d[key]
	var vt := typeof(raw)
	if vt != TYPE_INT and vt != TYPE_FLOAT:
		return {"ok": false}
	var f := float(raw)
	if is_nan(f) or is_inf(f) or not is_equal_approx(f, floor(f)):
		return {"ok": false}
	var iv := int(round(f))
	if iv < min_v:
		return {"ok": false}
	return {"ok": true, "value": iv}
