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

	return {
		"fleet": fleet,
		"clock": clock,
		"drone_fab": drone_fab,
		"hydro": hydro,
		"economy": economy,
		"hazards": hazards,
		"power_water": power_water,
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
		or q.contains("what is")
		or q.contains("what's")
		or q.contains("status")
		or q.contains("health")
	)

	# 1. Live lab metrics / telemetry queries (must take precedence over task assignment)
	if is_query and (q.contains("drone") or q.contains("print") or q.contains("fab") or q.contains("spc")):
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
	if q.contains("bio"):
		return "bio_wing"
	if q.contains("utility"):
		return "utility_core"
	if q.contains("atrium"):
		return "central_atrium"
	if q.contains("satellite") or q.contains("comms"):
		return "satellite_desk"
	if q.contains("surface") or q.contains("yard"):
		return "surface_yard"
	return fallback_zone


## Strictly typed RobotToolRouter executor shared across offline and future LLM/voice providers.
func execute_tool(robot_id: String, tool_name: String, tool_args: Dictionary, context: Dictionary) -> Dictionary:
	var resolved := _resolve_ctx(context)
	var fleet: RobotFleetSim = resolved["fleet"]
	var clock: SimClock = resolved["clock"]
	var drone_fab: DroneFabSim = resolved["drone_fab"]
	var hydro: HydroponicCropSim = resolved["hydro"]
	var economy: ResearchEconomySim = resolved["economy"]
	var power_water: PowerWaterThermalSim = resolved["power_water"]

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
			return _exec_report_lab_metrics(robot_name, lab, drone_fab, hydro, power_water, economy)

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
	drone_fab: DroneFabSim,
	hydro: HydroponicCropSim,
	power_water: PowerWaterThermalSim,
	economy: ResearchEconomySim
) -> Dictionary:
	match lab:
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
