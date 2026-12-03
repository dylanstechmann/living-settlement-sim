class_name DialogueRouter
extends RefCounted

const VALID_TOOLS: Array[String] = [
	"get_status",
	"follow_player",
	"stay_here",
	"dock_at_workshop",
	"recharge",
	"swap_part",
	"assign_task",
	"clean_area",
	"set_priority",
	"report_lab_metrics",
]


## Base class for pluggable dialogue backends (future WebGPU Whisper/LLM/TTS or local WebSocket bridge).
## Subclasses override route_intent() to return {tool_called: String, tool_args: Dictionary}
## (and optional reply_override: String), executing through the same typed RobotToolRouter contract.
class DialogueProvider extends RefCounted:
	func route_intent(_robot_id: String, _text: String, _context: Dictionary) -> Dictionary:
		return {}


## Optional pluggable DialogueProvider subclass instance (Milestone 2/4 LLM/voice drop-in).
var provider: DialogueProvider = null

## Optional pluggable Callable slot: fn(robot_id: String, text: String, context: Dictionary) -> Dictionary.
## Defaults to empty Callable, falling back cleanly to deterministic offline parse_and_route().
var provider_fn: Callable = Callable()


func _resolve_ctx(context: Dictionary) -> Dictionary:
	var sim: Variant = context.get("sim", null)
	var fleet: RobotFleetSim = null
	var clock: SimClock = null
	var drone_fab: DroneFabSim = null
	var hydro: HydroponicCropSim = null
	var economy: ResearchEconomySim = null
	var hazards: HazardEngine = null
	var power_water: PowerWaterThermalSim = null
	var bio_labs: BioLabsSim = null
	var kitchen: KitchenSim = null
	var recreation: RecreationAndAnimalsSim = null
	var weather: WeatherEngine = null

	if context.get("robots", null) is RobotFleetSim:
		fleet = context["robots"]
	elif context.get("fleet", null) is RobotFleetSim:
		fleet = context["fleet"]
	elif context.get("robot_fleet", null) is RobotFleetSim:
		fleet = context["robot_fleet"]
	elif sim != null and sim is Object and sim.get("robots") is RobotFleetSim:
		fleet = sim.get("robots")

	if context.get("clock", null) is SimClock:
		clock = context["clock"]
	elif sim != null and sim is Object and sim.get("clock") is SimClock:
		clock = sim.get("clock")

	if context.get("drone_fab", null) is DroneFabSim:
		drone_fab = context["drone_fab"]
	elif sim != null and sim is Object and sim.get("drone_fab") is DroneFabSim:
		drone_fab = sim.get("drone_fab")

	if context.get("hydro", null) is HydroponicCropSim:
		hydro = context["hydro"]
	elif sim != null and sim is Object and sim.get("hydro") is HydroponicCropSim:
		hydro = sim.get("hydro")

	if context.get("economy", null) is ResearchEconomySim:
		economy = context["economy"]
	elif context.get("econ", null) is ResearchEconomySim:
		economy = context["econ"]
	elif sim != null and sim is Object and sim.get("economy") is ResearchEconomySim:
		economy = sim.get("economy")

	if context.get("hazards", null) is HazardEngine:
		hazards = context["hazards"]
	elif sim != null and sim is Object and sim.get("hazards") is HazardEngine:
		hazards = sim.get("hazards")

	if context.get("power_water", null) is PowerWaterThermalSim:
		power_water = context["power_water"]
	elif sim != null and sim is Object and sim.get("power_water") is PowerWaterThermalSim:
		power_water = sim.get("power_water")

	if context.get("bio_labs", null) is BioLabsSim:
		bio_labs = context["bio_labs"]
	elif sim != null and sim is Object and sim.get("bio_labs") is BioLabsSim:
		bio_labs = sim.get("bio_labs")

	if context.get("kitchen", null) is KitchenSim:
		kitchen = context["kitchen"]
	elif sim != null and sim is Object and sim.get("kitchen") is KitchenSim:
		kitchen = sim.get("kitchen")

	if context.get("recreation", null) is RecreationAndAnimalsSim:
		recreation = context["recreation"]
	elif context.get("rec", null) is RecreationAndAnimalsSim:
		recreation = context["rec"]
	elif sim != null and sim is Object and sim.get("recreation") is RecreationAndAnimalsSim:
		recreation = sim.get("recreation")

	if context.get("weather", null) is WeatherEngine:
		weather = context["weather"]
	elif sim != null and sim is Object and sim.get("weather") is WeatherEngine:
		weather = sim.get("weather")

	return {
		"fleet": fleet,
		"clock": clock,
		"drone_fab": drone_fab,
		"hydro": hydro,
		"economy": economy,
		"hazards": hazards,
		"power_water": power_water,
		"bio_labs": bio_labs,
		"kitchen": kitchen,
		"recreation": recreation,
		"weather": weather,
	}


func handle_message(robot_id: String, text: String, context: Dictionary) -> Dictionary:
	var intent: Dictionary = {}

	if provider_fn.is_valid():
		var fn_out: Variant = provider_fn.call(robot_id, text, context)
		if fn_out is Dictionary and not (fn_out as Dictionary).is_empty():
			var d: Dictionary = fn_out
			if d.has("reply") and d.has("tool_called") and d.has("tool_result"):
				return d
			intent = d
	elif provider != null:
		var prov_out := provider.route_intent(robot_id, text, context)
		if not prov_out.is_empty():
			intent = prov_out

	if intent.is_empty() or not intent.has("tool_called"):
		intent = parse_and_route(robot_id, text, context)

	var tool_called := str(intent.get("tool_called", "get_status"))
	if not VALID_TOOLS.has(tool_called):
		tool_called = "get_status"
	var tool_args: Dictionary = {}
	if intent.get("tool_args", null) is Dictionary:
		tool_args = (intent["tool_args"] as Dictionary).duplicate(true)

	var exec_out := execute_tool(robot_id, tool_called, tool_args, context)
	var reply := str(exec_out.get("reply", ""))
	if intent.has("reply_override") and not str(intent["reply_override"]).is_empty():
		reply = str(intent["reply_override"])

	return {
		"reply": reply,
		"tool_called": tool_called,
		"tool_args": tool_args,
		"tool_result": exec_out.get("tool_result", {}),
	}


## Deterministic offline natural-text intent parser returning typed tool + arguments.
func parse_and_route(_robot_id: String, text: String, context: Dictionary = {}) -> Dictionary:
	var q := text.strip_edges().to_lower()
	if q.is_empty():
		return {"tool_called": "get_status", "tool_args": {}}

	var resolved := _resolve_ctx(context)
	var fleet: RobotFleetSim = resolved["fleet"]
	var drone_fab: DroneFabSim = resolved["drone_fab"]

	var is_query := (
		q.contains("progress")
		or q.contains("report")
		or q.contains("metric")
		or q.contains("how is")
		or q.contains("how's")
		or q.contains("how many")
		or q.contains("what is")
		or q.contains("what's")
		or q.contains("status")
		or q.contains("health")
		or q.contains("forecast")
		or q.contains("check")
		or q.contains("summary")
		or q.contains("telemetry")
	)

	# 1. Live lab metrics / telemetry queries (must take precedence over task assignment)
	# M2 labs & activities checked before drone_fab ("print") so "bioprint" never routes to drone_fab
	if is_query and (q.contains("bioprint") or q.contains("construct") or q.contains("viability") or q.contains("steril")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "bioprinting"}}
	if is_query and (q.contains("regen") or q.contains("virtual cell") or q.contains("virtual-cell") or q.contains("incubator") or q.contains("assay") or q.contains("longevity") or q.contains("adapter")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "regen"}}
	var is_lab_action := (
		q.contains("clean")
		or q.contains("scrub")
		or q.contains("sanitize")
		or q.contains("wash")
		or q.contains("repair")
		or q.contains("fix")
		or q.contains("maint")
		or q.contains("calibrat")
	)
	if (is_query and (q.contains("womb") or q.contains("failover") or q.contains("perfusate"))) or (q.contains("artificial womb") and not is_lab_action):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "womb"}}
	if (is_query and (q.contains("diaper") or q.contains("care bench"))) or (q.contains("diaper machine") and not is_lab_action):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "diaper"}}
	if is_query and (q.contains("kitchen") or q.contains("galley") or q.contains("meal") or q.contains("fridge") or q.contains("food") or q.contains("spoil") or q.contains("nutrition") or q.contains("stamina")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "kitchen"}}
	if is_query and (q.contains("animal") or q.contains("rover") or q.contains("clover") or q.contains("goat") or q.contains("collie") or q.contains("dog") or q.contains("animal pen") or q.contains("animal_pen")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "animals"}}
	if is_query and (q.contains("sports") or q.contains("soccer") or q.contains("tennis") or q.contains("court") or q.contains("score")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "sports"}}
	if is_query and (q.contains("gym") or q.contains("barbell") or q.contains("weight") or q.contains("lift") or q.contains("fatigue") or q.contains("strength") or q.contains("strain")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "gym"}}
	if is_query and q.contains("recreation"):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "recreation"}}
	if q.contains("weather") or q.contains("forecast") or (is_query and (q.contains("storm") or q.contains("heatwave") or q.contains("squall") or q.contains("rainfall") or q.contains("raining") or q.contains(" rain"))):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "weather"}}

	if is_query and not q.contains("bioprint") and (q.contains("drone") or q.contains("print") or q.contains("fab") or q.contains("spc")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "drone_fab"}}
	if is_query and (q.contains("grow") or q.contains("crop") or q.contains("hydro") or q.contains("plant") or q.contains("grime")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "hydro"}}
	if is_query and (q.contains("power") or q.contains("solar") or q.contains("water") or q.contains("cistern") or q.contains("grid")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "power_water"}}
	if is_query and (q.contains("budget") or q.contains("cash") or q.contains("money") or q.contains("economy") or q.contains("research") or q.contains("autonomy")):
		return {"tool_called": "report_lab_metrics", "tool_args": {"lab": "economy"}}
	if is_query and (q.contains("battery") or q.contains("charge") or q.contains("temp") or q.contains("wear") or q.contains("status")):
		return {"tool_called": "get_status", "tool_args": {}}

	# 2. Movement & follow/stay/dock/recharge commands
	if q.contains("follow") or q.contains("come with"):
		return {"tool_called": "follow_player", "tool_args": {}}

	if q.contains("stay") or q == "stop" or q.begins_with("stop ") or q.contains("hold position") or q.contains("wait here") or q == "idle":
		return {"tool_called": "stay_here", "tool_args": {}}

	if q.contains("recharge") or q.contains("charge"):
		return {"tool_called": "recharge", "tool_args": {"target_zone": "robot_workshop"}}

	if q.contains("dock") or q.contains("workshop"):
		return {"tool_called": "dock_at_workshop", "tool_args": {"target_zone": "robot_workshop"}}

	# 3. Modular part swap command via text
	if (q.contains("swap") or q.contains("equip") or q.contains("install")) and fleet != null:
		var cat := fleet.get_part_catalog()
		for pid in cat.keys():
			var pid_str := str(pid)
			if q.contains(pid_str):
				var spec: Dictionary = cat[pid_str]
				return {
					"tool_called": "swap_part",
					"tool_args": {"slot": str(spec.get("slot", "")), "part_id": pid_str},
				}

	# 4. Cleaning area command
	if q.contains("clean") or q.contains("scrub") or q.contains("sanitize") or q.contains("wash"):
		var clean_zone := _extract_zone_from_text(q, "grow_room")
		return {"tool_called": "clean_area", "tool_args": {"target_zone": clean_zone}}

	# 5. Maintenance (checked before room-specific keywords so "repair drone printer" routes to maintenance)
	if q.contains("maint") or q.contains("repair") or q.contains("fix") or q.contains("calibrat"):
		var default_maint_zone := "drone_lab" if (drone_fab != null and drone_fab.maintenance_needed) else "utility_core"
		var maint_zone := _extract_zone_from_text(q, default_maint_zone)
		return {"tool_called": "assign_task", "tool_args": {"task_type": "maintenance", "target_zone": maint_zone}}

	# 6. Settlement job assignments
	if q.contains("tend") or q.contains("grow room") or q.contains("grow_room") or q.contains("crop") or q.contains("hydro"):
		return {"tool_called": "assign_task", "tool_args": {"task_type": "grow_room_tending", "target_zone": "grow_room"}}

	if q.contains("drone") or q.contains("fabricat") or q.contains("3d print"):
		return {"tool_called": "assign_task", "tool_args": {"task_type": "drone_fabrication", "target_zone": "drone_lab"}}

	if q.contains("bioprint"):
		return {"tool_called": "assign_task", "tool_args": {"task_type": "bioprinting_assist", "target_zone": "bioprinting_lab"}}

	if q.contains("regen") or q.contains("longevity") or q.contains("bio lab") or q.contains("bio_wing"):
		return {"tool_called": "assign_task", "tool_args": {"task_type": "regen_lab_assist", "target_zone": "regen_lab"}}

	if q.contains("kitchen") or q.contains("cook") or q.contains("meal") or q.contains("food"):
		return {"tool_called": "assign_task", "tool_args": {"task_type": "kitchen_prep", "target_zone": "kitchen"}}

	if q.contains("animal") or q.contains("dog") or q.contains("pen"):
		return {"tool_called": "assign_task", "tool_args": {"task_type": "animal_training", "target_zone": "animal_pen"}}

	if q.contains("soccer") or q.contains("tennis") or q.contains("sport"):
		return {"tool_called": "assign_task", "tool_args": {"task_type": "sports_soccer_tennis", "target_zone": "sports_court"}}

	if q.contains("weight") or q.contains("lift") or q.contains("gym") or q.contains("barbell"):
		return {"tool_called": "assign_task", "tool_args": {"task_type": "weightlifting", "target_zone": "gym_rack"}}

	if q.contains("priority"):
		var prio := "high" if q.contains("high") else ("low" if q.contains("low") else "normal")
		return {"tool_called": "set_priority", "tool_args": {"priority": prio}}

	return {"tool_called": "get_status", "tool_args": {}}


func _extract_zone_from_text(q: String, fallback_zone: String) -> String:
	if q.contains("grow") or q.contains("hydro"):
		return "grow_room"
	if q.contains("kitchen"):
		return "kitchen"
	if q.contains("drone") or q.contains("printer"):
		return "drone_lab"
	if q.contains("workshop"):
		return "robot_workshop"
	if q.contains("bioprint"):
		return "bioprinting_lab"
	if q.contains("regen"):
		return "regen_lab"
	if q.contains("bio") or q.contains("womb") or q.contains("diaper"):
		return "bio_wing"
	if q.contains("utility"):
		return "utility_core"
	if q.contains("atrium"):
		return "central_atrium"
	if q.contains("satellite") or q.contains("comms"):
		return "satellite_desk"
	if q.contains("surface") or q.contains("yard"):
		return "surface_yard"
	if q.contains("animal") or q.contains("animal_pen"):
		return "animal_pen"
	if q.contains("sports") or q.contains("court") or q.contains("soccer") or q.contains("tennis"):
		return "sports_court"
	if q.contains("gym") or q.contains("barbell"):
		return "gym_rack"
	return fallback_zone


## Strictly typed RobotToolRouter executor shared across offline and future LLM/voice providers.
func execute_tool(robot_id: String, tool_name: String, tool_args: Dictionary, context: Dictionary) -> Dictionary:
	var resolved := _resolve_ctx(context)
	var fleet: RobotFleetSim = resolved["fleet"]
	var clock: SimClock = resolved["clock"]
	var economy: ResearchEconomySim = resolved["economy"]

	var robot_name := robot_id
	if fleet != null:
		if not fleet.robots.has(robot_id):
			return {
				"reply": "Unknown robot ID '%s'." % robot_id,
				"tool_result": {"ok": false, "reason": "unknown_robot"},
			}
		robot_name = str(fleet.robots[robot_id].get("name", robot_id))

	match tool_name:
		"report_lab_metrics":
			var lab := str(tool_args.get("lab", "drone_fab"))
			return _exec_report_lab_metrics(robot_name, lab, resolved)

		"follow_player":
			if fleet == null:
				return {"reply": "Robot fleet unavailable.", "tool_result": {"ok": false, "reason": "no_fleet"}}
			var res := fleet.command_follow(robot_id, clock)
			if not bool(res.get("ok", false)):
				return {"reply": "Unable to follow: %s." % str(res.get("reason", "error")), "tool_result": res}
			var clamp_note := " (sim speed clamped to 1.0x)" if bool(res.get("speed_clamped", false)) else " at 1.0x speed"
			var reply := "%s following you%s." % [robot_name, clamp_note]
			if bool(res.get("path_blocked", false)):
				var reason := str(res.get("path_blocked_reason", ""))
				var detail := (": " + reason) if not reason.is_empty() else ""
				reply += " Warning: my path is currently blocked%s." % detail
			return {"reply": reply, "tool_result": res}

		"stay_here":
			if fleet == null:
				return {"reply": "Robot fleet unavailable.", "tool_result": {"ok": false, "reason": "no_fleet"}}
			var res := fleet.command_stay(robot_id)
			var reply := "%s holding position in %s." % [robot_name, str(res.get("zone", "current zone"))]
			return {"reply": reply, "tool_result": res}

		"dock_at_workshop":
			if fleet == null:
				return {"reply": "Robot fleet unavailable.", "tool_result": {"ok": false, "reason": "no_fleet"}}
			var res := fleet.assign_task(robot_id, "dock_workshop", "robot_workshop")
			var reply := "%s routing to robot_workshop to dock." % robot_name
			reply = _append_warnings(reply, res.get("warnings", []))
			return {"reply": reply, "tool_result": res}

		"recharge":
			if fleet == null:
				return {"reply": "Robot fleet unavailable.", "tool_result": {"ok": false, "reason": "no_fleet"}}
			var res := fleet.assign_task(robot_id, "recharge", "robot_workshop")
			var reply := "%s heading to robot_workshop charger bay to recharge." % robot_name
			reply = _append_warnings(reply, res.get("warnings", []))
			return {"reply": reply, "tool_result": res}

		"clean_area":
			if fleet == null:
				return {"reply": "Robot fleet unavailable.", "tool_result": {"ok": false, "reason": "no_fleet"}}
			var target_zone := str(tool_args.get("target_zone", "grow_room"))
			var res := fleet.assign_task(robot_id, "cleaning", target_zone)
			if not bool(res.get("ok", false)):
				return {"reply": "%s could not start cleaning: %s." % [robot_name, str(res.get("reason", "error"))], "tool_result": res}
			var reply := "%s assigned to clean %s." % [robot_name, str(res.get("target_zone", target_zone))]
			reply = _append_warnings(reply, res.get("warnings", []))
			return {"reply": reply, "tool_result": res}

		"assign_task":
			if fleet == null:
				return {"reply": "Robot fleet unavailable.", "tool_result": {"ok": false, "reason": "no_fleet"}}
			var task_type := str(tool_args.get("task_type", "idle"))
			var target_zone := str(tool_args.get("target_zone", ""))
			var res := fleet.assign_task(robot_id, task_type, target_zone)
			if not bool(res.get("ok", false)):
				return {"reply": "%s could not accept task '%s': %s." % [robot_name, task_type, str(res.get("reason", "error"))], "tool_result": res}
			var reply := "%s assigned to %s in %s." % [robot_name, task_type, str(res.get("target_zone", ""))]
			reply = _append_warnings(reply, res.get("warnings", []))
			return {"reply": reply, "tool_result": res}

		"swap_part":
			if fleet == null:
				return {"reply": "Robot fleet unavailable.", "tool_result": {"ok": false, "reason": "no_fleet"}}
			var slot := str(tool_args.get("slot", ""))
			var part_id := str(tool_args.get("part_id", ""))
			var res := fleet.swap_part(robot_id, slot, part_id, economy)
			if not bool(res.get("ok", false)):
				return {"reply": "%s part swap failed (%s)." % [robot_name, str(res.get("reason", "error"))], "tool_result": res}
			var reply := "%s installed %s in %s ($%.0f; mass %.1f kg, max battery %.0f Wh)." % [
				robot_name,
				str(res.get("part_name", part_id)),
				slot,
				float(res.get("cost_usd", 0.0)),
				float(res.get("mass_kg", 0.0)),
				float(res.get("max_battery_wh", 0.0)),
			]
			return {"reply": reply, "tool_result": res}

		"set_priority":
			var prio := str(tool_args.get("priority", "normal"))
			if fleet != null:
				fleet.robots[robot_id]["priority"] = prio
			return {
				"reply": "%s task priority set to %s." % [robot_name, prio],
				"tool_result": {"ok": true, "priority": prio},
			}

		_:
			# "get_status"
			if fleet == null:
				return {"reply": "Robot telemetry unavailable.", "tool_result": {"ok": false, "reason": "no_fleet"}}
			var r: Dictionary = fleet.robots[robot_id]
			var summary := fleet.get_robot_status_summary(robot_id)
			return {
				"reply": summary,
				"tool_result": {
					"ok": true,
					"robot_id": robot_id,
					"zone": str(r.get("zone", "")),
					"state": str(r.get("state", "")),
					"current_task": str(r.get("current_task", "")),
					"battery_wh": float(r.get("battery_wh", 0.0)),
					"max_battery_wh": float(r.get("max_battery_wh", 0.0)),
					"motor_temp_c": float(r.get("motor_temp_c", 0.0)),
					"wear_pct": float(r.get("wear_pct", 0.0)),
					"path_blocked": bool(r.get("path_blocked", false)),
					"path_blocked_reason": str(r.get("path_blocked_reason", "")),
				},
			}


func _exec_report_lab_metrics(
	robot_name: String,
	lab: String,
	resolved: Dictionary
) -> Dictionary:
	var clock: SimClock = resolved["clock"]
	var drone_fab: DroneFabSim = resolved["drone_fab"]
	var hydro: HydroponicCropSim = resolved["hydro"]
	var power_water: PowerWaterThermalSim = resolved["power_water"]
	var economy: ResearchEconomySim = resolved["economy"]
	var bio_labs: BioLabsSim = resolved["bio_labs"]
	var kitchen: KitchenSim = resolved["kitchen"]
	var recreation: RecreationAndAnimalsSim = resolved["recreation"]
	var weather: WeatherEngine = resolved["weather"]

	match lab:
		"bioprinting":
			if bio_labs == null:
				return {
					"reply": "%s: Bioprinting Lab telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_bio_labs"},
				}
			var bp: Dictionary = bio_labs.bioprinting
			var active_batch := str(bp.get("active_batch", ""))
			var prog := float(bp.get("progress_pct", 0.0))
			var viab := float(bp.get("cell_viability_pct", 0.0))
			var ster := float(bp.get("sterility_pct", 0.0))
			var hood_on := bool(bp.get("sterile_hood_on", true))
			var comp := int(bp.get("completed_constructs", 0))
			var fail_c := int(bp.get("failed_constructs", 0))
			var bp_reply := ""
			if not active_batch.is_empty():
				bp_reply = "%s reporting Bioprinting Lab: printing %s at %.1f%% | Viability %.1f%% | Sterility %.1f%% (hood %s) | Completed: %d, Failed: %d." % [
					robot_name,
					active_batch,
					prog,
					viab,
					ster,
					"ON" if hood_on else "OFF",
					comp,
					fail_c,
				]
			else:
				bp_reply = "%s reporting Bioprinting Lab: idle | Viability %.1f%% | Sterility %.1f%% (hood %s) | Completed: %d, Failed: %d." % [
					robot_name,
					viab,
					ster,
					"ON" if hood_on else "OFF",
					comp,
					fail_c,
				]
			return {
				"reply": bp_reply,
				"tool_result": {
					"ok": true,
					"lab": "bioprinting",
					"active_batch": active_batch,
					"progress_pct": prog,
					"cell_viability_pct": viab,
					"sterility_pct": ster,
					"sterile_hood_on": hood_on,
					"completed_constructs": comp,
					"failed_constructs": fail_c,
				},
			}

		"regen":
			if bio_labs == null:
				return {
					"reply": "%s: Regen Med / Virtual-Cell Lab telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_bio_labs"},
				}
			var rg: Dictionary = bio_labs.regen
			var adapter := str(rg.get("selected_adapter", "cellgemma"))
			var r_temp := float(rg.get("incubator_temp_c", 37.0))
			var r_co2 := float(rg.get("incubator_co2_pct", 5.0))
			var r_fresh := float(rg.get("media_freshness_pct", 100.0))
			var r_active := bool(rg.get("assay_active", false))
			var r_prog := float(rg.get("assay_progress_pct", 0.0))
			var r_comp := int(rg.get("completed_assays", 0))
			var r_contam := bool(rg.get("contaminated", false))
			var assay_state := ("assay %.1f%%" % r_prog) if r_active else "idle"
			var contam_tag := " [CONTAMINATED]" if r_contam else ""
			var rg_reply := "%s reporting Regen Med / Virtual-Cell Lab: adapter %s (%s) | Incubator %.1f C, CO2 %.1f%% | Media %.1f%% | Completed assays: %d%s." % [
				robot_name,
				adapter,
				assay_state,
				r_temp,
				r_co2,
				r_fresh,
				r_comp,
				contam_tag,
			]
			return {
				"reply": rg_reply,
				"tool_result": {
					"ok": true,
					"lab": "regen",
					"selected_adapter": adapter,
					"incubator_temp_c": r_temp,
					"incubator_co2_pct": r_co2,
					"media_freshness_pct": r_fresh,
					"assay_active": r_active,
					"assay_progress_pct": r_prog,
					"completed_assays": r_comp,
					"contaminated": r_contam,
				},
			}

		"womb":
			if bio_labs == null:
				return {
					"reply": "%s: Artificial Womb synthetic bus bench telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_bio_labs"},
				}
			var wb: Dictionary = bio_labs.womb
			var red_on := bool(wb.get("redundancy_enabled", true))
			var svc := float(wb.get("service_fraction", 1.0))
			var perf_c := float(wb.get("perfusate_temp_c", 37.0))
			var latched := bool(wb.get("fault_latched", false))
			var thresh_v := float(wb.get("failover_threshold_v", 0.85))
			var hyst := float(wb.get("hysteresis_band", 0.05))
			var wb_reply := "%s reporting Artificial Womb (synthetic bus bench): redundancy %s | Service fraction %.2f | Perfusate %.1f C | Fault latched: %s." % [
				robot_name,
				"ON" if red_on else "OFF",
				svc,
				perf_c,
				"YES" if latched else "NO",
			]
			return {
				"reply": wb_reply,
				"tool_result": {
					"ok": true,
					"lab": "womb",
					"synthetic_bench": true,
					"redundancy_enabled": red_on,
					"service_fraction": svc,
					"perfusate_temp_c": perf_c,
					"fault_latched": latched,
					"failover_threshold_v": thresh_v,
					"hysteresis_band": hyst,
				},
			}

		"diaper":
			if bio_labs == null:
				return {
					"reply": "%s: Diaper Machine Bench telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_bio_labs"},
				}
			var dp: Dictionary = bio_labs.diaper
			var concept := str(dp.get("selected_concept", "M01_gantry"))
			var force_n := float(dp.get("actuator_force_n", 18.0))
			var dryer_c := float(dp.get("dryer_temp_c", 38.0))
			var calib := bool(dp.get("sensors_calibrated", true))
			var supplies := int(dp.get("cartridge_supplies", 0))
			var passed := int(dp.get("cycles_passed", 0))
			var faulted := int(dp.get("cycles_faulted", 0))
			var jammed := bool(dp.get("jammed", false))
			var jam_tag := " [JAMMED]" if jammed else ""
			var dp_reply := "%s reporting Diaper Machine Bench: concept %s | Force %.1f N | Dryer %.1f C | Sensors %s | Cycles: %d passed / %d faulted | Cartridges: %d%s." % [
				robot_name,
				concept,
				force_n,
				dryer_c,
				"calibrated" if calib else "UNCALIBRATED",
				passed,
				faulted,
				supplies,
				jam_tag,
			]
			return {
				"reply": dp_reply,
				"tool_result": {
					"ok": true,
					"lab": "diaper",
					"selected_concept": concept,
					"actuator_force_n": force_n,
					"dryer_temp_c": dryer_c,
					"sensors_calibrated": calib,
					"cartridge_supplies": supplies,
					"cycles_passed": passed,
					"cycles_faulted": faulted,
					"jammed": jammed,
				},
			}

		"kitchen":
			if kitchen == null:
				return {
					"reply": "%s: Kitchen telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_kitchen"},
				}
			var kit_reply := "%s reporting Kitchen: %.1f prepared meals | Raw food %.1f kg | Fridge %.1f C (%s) | Spoiled %.1f kg | Crew nutrition %.0f%%, stamina %.0f%%." % [
				robot_name,
				kitchen.prepared_meals,
				kitchen.raw_food_kg,
				kitchen.fridge_temp_c,
				"ON" if kitchen.fridge_enabled else "OFF",
				kitchen.spoiled_food_kg,
				kitchen.crew_nutrition_pct,
				kitchen.crew_stamina_pct,
			]
			return {
				"reply": kit_reply,
				"tool_result": {
					"ok": true,
					"lab": "kitchen",
					"prepared_meals": kitchen.prepared_meals,
					"raw_food_kg": kitchen.raw_food_kg,
					"fridge_temp_c": kitchen.fridge_temp_c,
					"fridge_enabled": kitchen.fridge_enabled,
					"spoiled_food_kg": kitchen.spoiled_food_kg,
					"crew_nutrition_pct": kitchen.crew_nutrition_pct,
					"crew_hydration_pct": kitchen.crew_hydration_pct,
					"crew_stamina_pct": kitchen.crew_stamina_pct,
				},
			}

		"animals":
			if recreation == null:
				return {
					"reply": "%s: Animal Pen telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_recreation"},
				}
			var a_parts: Array[String] = []
			var a_data: Array[Dictionary] = []
			for a in recreation.animals:
				var a_name := str(a.get("name", a.get("id", "animal")))
				var a_ob := float(a.get("obedience_pct", 0.0))
				var a_hu := float(a.get("hunger_pct", 0.0))
				var a_sh := bool(a.get("sheltered", true))
				a_parts.append("%s (obedience %.0f%%, hunger %.0f%%, %s)" % [
					a_name,
					a_ob,
					a_hu,
					"sheltered" if a_sh else "unsheltered",
				])
				a_data.append(a.duplicate(true))
			var all_sheltered := recreation.is_pen_sheltered()
			var ani_reply := "%s reporting Animal Pen: %s | Pen shelter: %s." % [
				robot_name,
				", ".join(a_parts) if not a_parts.is_empty() else "none",
				"sheltered" if all_sheltered else "unsheltered",
			]
			return {
				"reply": ani_reply,
				"tool_result": {
					"ok": true,
					"lab": "animals",
					"animals": a_data,
					"all_sheltered": all_sheltered,
				},
			}

		"sports":
			if recreation == null:
				return {
					"reply": "%s: Sports Court telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_recreation"},
				}
			var sp: Dictionary = recreation.sports
			var mode := str(sp.get("mode", "soccer"))
			var p_score := int(sp.get("player_score", 0))
			var r_score := int(sp.get("robot_score", 0))
			var rallies := int(sp.get("rallies_completed", 0))
			var kicks := int(sp.get("total_kicks", 0))
			var sp_reply := "%s reporting Sports Court: mode %s | Score Player %d - Robot %d | Rallies: %d (kicks: %d)." % [
				robot_name,
				mode,
				p_score,
				r_score,
				rallies,
				kicks,
			]
			return {
				"reply": sp_reply,
				"tool_result": {
					"ok": true,
					"lab": "sports",
					"mode": mode,
					"player_score": p_score,
					"robot_score": r_score,
					"rallies_completed": rallies,
					"total_kicks": kicks,
				},
			}

		"gym":
			if recreation == null:
				return {
					"reply": "%s: Gym Rack telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_recreation"},
				}
			var gm: Dictionary = recreation.gym
			var load_kg := float(gm.get("barbell_load_kg", 60.0))
			var strength := float(gm.get("player_strength_index", 100.0))
			var fatigue := float(gm.get("player_fatigue_pct", 0.0))
			var reps := int(gm.get("reps_completed", 0))
			var strain := bool(gm.get("strain_warning_active", false))
			var strain_tag := " [STRAIN WARNING]" if strain else ""
			var gm_reply := "%s reporting Gym Rack: barbell %.0f kg | Strength %.0f | Fatigue %.0f%% | Reps: %d%s." % [
				robot_name,
				load_kg,
				strength,
				fatigue,
				reps,
				strain_tag,
			]
			return {
				"reply": gm_reply,
				"tool_result": {
					"ok": true,
					"lab": "gym",
					"barbell_load_kg": load_kg,
					"player_strength_index": strength,
					"player_fatigue_pct": fatigue,
					"reps_completed": reps,
					"strain_warning_active": strain,
				},
			}

		"recreation":
			if recreation == null:
				return {
					"reply": "%s: Recreation & Animals telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_recreation"},
				}
			var ra_parts: Array[String] = []
			var ra_data: Array[Dictionary] = []
			for a in recreation.animals:
				ra_parts.append("%s(ob %.0f%%,hunger %.0f%%,%s)" % [
					str(a.get("name", a.get("id", "animal"))),
					float(a.get("obedience_pct", 0.0)),
					float(a.get("hunger_pct", 0.0)),
					"sheltered" if bool(a.get("sheltered", true)) else "unsheltered",
				])
				ra_data.append(a.duplicate(true))
			var rsp: Dictionary = recreation.sports
			var rgm: Dictionary = recreation.gym
			var r_strain_tag := ", STRAIN" if bool(rgm.get("strain_warning_active", false)) else ""
			var rec_reply := "%s reporting Recreation & Animals: Animals [%s] | Sports %s %d-%d (rallies %d) | Gym %.0f kg (fatigue %.0f%%, reps %d%s)." % [
				robot_name,
				", ".join(ra_parts),
				str(rsp.get("mode", "soccer")),
				int(rsp.get("player_score", 0)),
				int(rsp.get("robot_score", 0)),
				int(rsp.get("rallies_completed", 0)),
				float(rgm.get("barbell_load_kg", 60.0)),
				float(rgm.get("player_fatigue_pct", 0.0)),
				int(rgm.get("reps_completed", 0)),
				r_strain_tag,
			]
			return {
				"reply": rec_reply,
				"tool_result": {
					"ok": true,
					"lab": "recreation",
					"animals": ra_data,
					"all_sheltered": recreation.is_pen_sheltered(),
					"sports": rsp.duplicate(true),
					"gym": rgm.duplicate(true),
				},
			}

		"weather":
			if weather == null:
				return {
					"reply": "%s: Weather telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_weather"},
				}
			var seq := weather.get_sequence_status()
			var hour_of_day := fposmod(clock.sim_hours, 24.0) if clock != null else 12.0
			var ambient_c := weather.ambient_temp_c(hour_of_day)
			var seq_active := bool(seq.get("active", false))
			var seq_id := str(seq.get("sequence_id", ""))
			var day_lbl := str(seq.get("day_label", ""))
			var rem_h := float(seq.get("remaining_h", 0.0))
			var delivery_delayed := weather.is_delivery_delayed()
			var makeup_outage := bool(seq.get("water_makeup_outage", false)) or (power_water != null and power_water.water_makeup_outage)
			var seq_text := ("%s (%s, %.1fh remaining)" % [seq_id, day_lbl, rem_h]) if seq_active else "none"
			var w_reply := "%s reporting Weather: regime %s (%.1f C) | Sequence: %s | Delivery delay: %s | Water makeup outage: %s." % [
				robot_name,
				weather.regime,
				ambient_c,
				seq_text,
				"YES" if delivery_delayed else "NO",
				"YES" if makeup_outage else "NO",
			]
			return {
				"reply": w_reply,
				"tool_result": {
					"ok": true,
					"lab": "weather",
					"regime": weather.regime,
					"ambient_temp_c": ambient_c,
					"sequence_active": seq_active,
					"sequence_id": seq_id,
					"day_label": day_lbl,
					"remaining_h": rem_h,
					"delivery_delayed": delivery_delayed,
					"water_makeup_outage": makeup_outage,
				},
			}

		"drone_fab":
			if drone_fab == null:
				return {
					"reply": "%s: Drone Fabrication Lab telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_drone_fab"},
				}
			var completed_count := drone_fab.completed_parts.size()
			var maint_tag := " [MAINTENANCE NEEDED]" if drone_fab.maintenance_needed else ""
			var summary := drone_fab.get_status_summary()
			if not drone_fab.active_job.is_empty():
				var pid := str(drone_fab.active_job.get("part_id", "unknown"))
				var mat := str(drone_fab.active_job.get("material", "pla")).to_upper()
				var pct := float(drone_fab.active_job.get("progress_pct", 0.0))
				var reply := "%s reporting Drone Fab: printing %s (%s) at %.1f%% | Completed: %d | SPC: %d pass / %d reject | Spools: PLA %.0fg, PETG %.0fg%s." % [
					robot_name,
					pid,
					mat,
					pct,
					completed_count,
					drone_fab.spc_pass_count,
					drone_fab.spc_reject_count,
					drone_fab.pla_spool_g,
					drone_fab.petg_spool_g,
					maint_tag,
				]
				return {
					"reply": reply,
					"tool_result": {
						"ok": true,
						"lab": "drone_fab",
						"active_part_id": pid,
						"progress_pct": pct,
						"completed_count": completed_count,
						"spc_pass_count": drone_fab.spc_pass_count,
						"spc_reject_count": drone_fab.spc_reject_count,
						"maintenance_needed": drone_fab.maintenance_needed,
						"summary": summary,
					},
				}
			var idle_reply := "%s reporting Drone Fab: idle (%d printers) | Completed: %d | SPC: %d pass / %d reject | Spools: PLA %.0fg, PETG %.0fg%s." % [
				robot_name,
				drone_fab.printer_count,
				completed_count,
				drone_fab.spc_pass_count,
				drone_fab.spc_reject_count,
				drone_fab.pla_spool_g,
				drone_fab.petg_spool_g,
				maint_tag,
			]
			return {
				"reply": idle_reply,
				"tool_result": {
					"ok": true,
					"lab": "drone_fab",
					"active_part_id": "",
					"progress_pct": 0.0,
					"completed_count": completed_count,
					"spc_pass_count": drone_fab.spc_pass_count,
					"spc_reject_count": drone_fab.spc_reject_count,
					"maintenance_needed": drone_fab.maintenance_needed,
					"summary": summary,
				},
			}

		"hydro":
			if hydro == null:
				return {
					"reply": "%s: Hydroponic Grow House telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_hydro"},
				}
			var reply := "%s reporting Grow Room: health %.1f%% (%s) | %.1f C, %.0f%% RH, VPD %.2f kPa | Grime %.1f%% | Biomass %.2f kg (Harvested %.2f kg)." % [
				robot_name,
				hydro.crop_health_pct,
				hydro.visual_tint_state,
				hydro.actual_temp_c,
				hydro.actual_rh_pct,
				hydro.vpd_kpa,
				hydro.grime_pct,
				hydro.biomass_kg,
				hydro.harvested_food_kg,
			]
			return {
				"reply": reply,
				"tool_result": {
					"ok": true,
					"lab": "hydro",
					"crop_health_pct": hydro.crop_health_pct,
					"grime_pct": hydro.grime_pct,
					"actual_temp_c": hydro.actual_temp_c,
					"actual_rh_pct": hydro.actual_rh_pct,
					"vpd_kpa": hydro.vpd_kpa,
					"visual_tint_state": hydro.visual_tint_state,
				},
			}

		"power_water":
			if power_water == null:
				return {
					"reply": "%s: Power/Water utility telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_power_water"},
				}
			var reply := "%s reporting Utilities: Battery %.1f/%.1f kWh | Cistern %.0f L | Generator fuel %.0f L | Subsurface %.1f C%s." % [
				robot_name,
				power_water.battery_soc_kwh,
				power_water.battery_capacity_kwh,
				power_water.water_cistern_l,
				power_water.generator_fuel_l,
				power_water.subsurface_temp_c,
				" [BREAKER TRIPPED]" if power_water.breaker_tripped else "",
			]
			return {
				"reply": reply,
				"tool_result": {
					"ok": true,
					"lab": "power_water",
					"battery_soc_kwh": power_water.battery_soc_kwh,
					"water_cistern_l": power_water.water_cistern_l,
					"breaker_tripped": power_water.breaker_tripped,
				},
			}

		"economy":
			if economy == null:
				return {
					"reply": "%s: Economy/Research telemetry is not connected." % robot_name,
					"tool_result": {"ok": false, "reason": "no_economy"},
				}
			var reply := "%s reporting Economy: Cash $%.2f | Monthly Net Burn $%.2f | Research %.1f RP (%d milestones) | Sat-Net: %s." % [
				robot_name,
				economy.cash_usd,
				economy.monthly_net_burn_usd(),
				economy.research_points,
				economy.completed_milestones.size(),
				"online" if economy.satellite_internet_online else "OFFLINE",
			]
			return {
				"reply": reply,
				"tool_result": {
					"ok": true,
					"lab": "economy",
					"cash_usd": economy.cash_usd,
					"research_points": economy.research_points,
					"satellite_internet_online": economy.satellite_internet_online,
				},
			}

		_:
			return {
				"reply": "%s: Unknown lab telemetry target '%s'." % [robot_name, lab],
				"tool_result": {"ok": false, "reason": "unknown_lab"},
			}


func _append_warnings(base_reply: String, warnings: Array) -> String:
	if warnings.is_empty():
		return base_reply
	var parts: PackedStringArray = []
	for w in warnings:
		parts.append(str(w))
	return "%s WARNING: %s" % [base_reply, " ".join(parts)]
