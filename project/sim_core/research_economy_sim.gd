class_name ResearchEconomySim
extends RefCounted

const CATALOG_PATH := "res://data/catalog.json"

const DEFAULT_CONSUMABLE_STOCKS := {
	"vitamins_doses": 30.0,
	"supplements_doses": 30.0,
	"peptides_vials": 3.0,
	"reagents_kits": 4.0,
	"filament_pla_spools": 1000.0,
	"filament_petg_spools": 1000.0,
	"salt_a_bags": 20.0,
	"salt_b_bags": 20.0,
	"fuel_drums": 200.0,
}

# Financial & comms state
var cash_usd: float = 2400.0
var total_capex_usd: float = 0.0
var total_opex_usd: float = 0.0
var total_revenue_usd: float = 0.0

var satellite_internet_online: bool = true
var satellite_bill_usd_per_30d: float = 150.0
var billing_period_hours: float = 720.0
var hours_since_last_bill: float = 0.0
var sat_bill_unpaid: bool = false
var sat_suspended_hours: float = 0.0

var surface_stealth_risk_pct: float = 0.0
var stealth_decay_pct_per_hour: float = 0.5

var consumable_stocks: Dictionary = {}
var pending_deliveries: Array[Dictionary] = []
var completed_milestones: Array[String] = []
var research_points: float = 0.0
var research_rate_per_hour: float = 2.0

var completed_freelance_count: int = 0
var total_freelance_hours: float = 0.0
var completed_gig_count: int = 0
var total_gig_hours: float = 0.0

# Property aliases for external callers using short names
var sat_internet_online: bool:
	get:
		return satellite_internet_online
	set(v):
		satellite_internet_online = v

var sat_internet_bill_usd_per_month: float:
	get:
		return satellite_bill_usd_per_30d
	set(v):
		satellite_bill_usd_per_30d = v

var stealth_risk_pct: float:
	get:
		return surface_stealth_risk_pct
	set(v):
		surface_stealth_risk_pct = v

var consumables: Dictionary:
	get:
		return consumable_stocks
	set(v):
		consumable_stocks = v

var pending_orders: Array[Dictionary]:
	get:
		return pending_deliveries
	set(v):
		pending_deliveries = v

var _consumables_catalog: Dictionary = {}
var _milestones_catalog: Dictionary = {}
var _freelance_catalog: Dictionary = {}
var _gig_catalog: Dictionary = {}


func _init() -> void:
	for k in DEFAULT_CONSUMABLE_STOCKS.keys():
		consumable_stocks[k] = float(DEFAULT_CONSUMABLE_STOCKS[k])
	_load_catalog()


func _load_catalog() -> void:
	if not FileAccess.file_exists(CATALOG_PATH):
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var cat: Dictionary = parsed

	for entry in cat.get("consumables", []):
		if entry is Dictionary:
			var id := str(entry.get("id", ""))
			if not id.is_empty():
				_consumables_catalog[id] = entry.duplicate(true)
				if not consumable_stocks.has(id):
					consumable_stocks[id] = 0.0

	for entry in cat.get("research_milestones", []):
		if entry is Dictionary:
			var id := str(entry.get("id", ""))
			if not id.is_empty():
				_milestones_catalog[id] = entry.duplicate(true)

	for entry in cat.get("freelance_contracts", []):
		if entry is Dictionary:
			var id := str(entry.get("id", ""))
			if not id.is_empty():
				_freelance_catalog[id] = entry.duplicate(true)

	for entry in cat.get("gig_outings", []):
		if entry is Dictionary:
			var id := str(entry.get("id", ""))
			if not id.is_empty():
				_gig_catalog[id] = entry.duplicate(true)


func _sanitize_nonneg(v: Variant, fallback: float = 0.0) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return fallback
	return maxf(0.0, f)


func _is_finite_nonneg(v: float) -> bool:
	return not is_nan(v) and not is_inf(v) and v >= 0.0


func _raise(hazards: HazardEngine, id: String, severity: String, zone: String, message: String, now_h: float) -> void:
	if hazards != null:
		hazards.raise_hazard(id, severity, zone, message, now_h)


func _clear(hazards: HazardEngine, id: String) -> void:
	if hazards != null:
		hazards.clear_hazard(id)


func get_consumable_catalog() -> Dictionary:
	return _consumables_catalog.duplicate(true)


func get_milestone_catalog() -> Dictionary:
	return _milestones_catalog.duplicate(true)


func get_freelance_catalog() -> Dictionary:
	return _freelance_catalog.duplicate(true)


func get_gig_catalog() -> Dictionary:
	return _gig_catalog.duplicate(true)


## Payment guard used by all supply orders, buildables, and recurring bills.
## Rejects invalid or unaffordable debits without mutating cash_usd or totals.
func spend_cash(amount_usd: float, is_capex: bool = false) -> Dictionary:
	if not _is_finite_nonneg(amount_usd):
		return {"ok": false, "reason": "invalid_amount", "cost_usd": 0.0}
	if cash_usd < amount_usd:
		return {"ok": false, "reason": "insufficient_cash", "cost_usd": amount_usd}
	cash_usd -= amount_usd
	if is_capex:
		total_capex_usd += amount_usd
	else:
		total_opex_usd += amount_usd
	return {"ok": true, "reason": "", "cost_usd": amount_usd}


func order_supply(item_id: String, qty: int, now_h: float = 0.0, weather: WeatherEngine = null) -> Dictionary:
	if not _consumables_catalog.has(item_id):
		return {"ok": false, "reason": "unknown_item", "cost_usd": 0.0, "eta_h": 0.0}
	if qty <= 0:
		return {"ok": false, "reason": "invalid_quantity", "cost_usd": 0.0, "eta_h": 0.0}

	var spec: Dictionary = _consumables_catalog[item_id]
	var unit_cost := _sanitize_nonneg(spec.get("unit_cost_usd", 0.0), 0.0)
	var total_cost := unit_cost * float(qty)
	var debit := spend_cash(total_cost, false)
	if not bool(debit.get("ok", false)):
		return {
			"ok": false,
			"reason": str(debit.get("reason", "insufficient_cash")),
			"cost_usd": total_cost,
			"eta_h": 0.0,
		}

	var safe_now := _sanitize_nonneg(now_h, 0.0)
	var base_lead_h := maxf(1.0, _sanitize_nonneg(spec.get("lead_time_hours", 72.0), 72.0))
	var delayed := weather != null and weather.is_delivery_delayed()
	var lead_h := base_lead_h
	if delayed:
		var mult := 1.75 if weather.regime == "hurricane_squall" else 1.5
		lead_h = base_lead_h * mult

	var eta_h := safe_now + lead_h
	var pack_units := maxf(1.0, _sanitize_nonneg(spec.get("pack_units", 1.0), 1.0))
	pending_deliveries.append({
		"item_id": item_id,
		"qty": qty,
		"pack_units": pack_units,
		"units_total": pack_units * float(qty),
		"cost_usd": total_cost,
		"ordered_at_h": safe_now,
		"eta_h": eta_h,
		"remaining_h": lead_h,
		"weather_delayed": delayed,
	})

	return {
		"ok": true,
		"reason": "",
		"cost_usd": total_cost,
		"eta_h": eta_h,
		"lead_time_hours": lead_h,
		"weather_delayed": delayed,
	}


func place_supply_order(item_id: String, qty: int, now_h: float = 0.0, weather: WeatherEngine = null) -> Dictionary:
	return order_supply(item_id, qty, now_h, weather)


func pay_sat_internet_bill(hazards: HazardEngine = null) -> Dictionary:
	var bill := _sanitize_nonneg(satellite_bill_usd_per_30d, 150.0)
	if satellite_internet_online and not sat_bill_unpaid:
		return {"ok": true, "paid_usd": 0.0, "reason": "already_online"}

	var debit := spend_cash(bill, false)
	if not bool(debit.get("ok", false)):
		return {
			"ok": false,
			"paid_usd": 0.0,
			"reason": str(debit.get("reason", "insufficient_cash")),
		}

	satellite_internet_online = true
	sat_bill_unpaid = false
	sat_suspended_hours = 0.0
	hours_since_last_bill = 0.0
	_clear(hazards, "sat_internet_suspended")
	return {"ok": true, "paid_usd": bill, "reason": ""}


func complete_freelance_contract(contract_id: String, _hazards: HazardEngine = null, _now_h: float = 0.0) -> Dictionary:
	if not _freelance_catalog.has(contract_id):
		return {"ok": false, "earned_usd": 0.0, "hours_spent": 0.0, "reason": "unknown_contract"}
	if not satellite_internet_online:
		return {"ok": false, "earned_usd": 0.0, "hours_spent": 0.0, "reason": "satellite_internet_offline"}

	var spec: Dictionary = _freelance_catalog[contract_id]
	var reward := _sanitize_nonneg(spec.get("reward_usd", 0.0), 0.0)
	var hours_req := _sanitize_nonneg(spec.get("hours_required", 1.0), 1.0)
	cash_usd += reward
	total_revenue_usd += reward
	completed_freelance_count += 1
	total_freelance_hours += hours_req

	return {
		"ok": true,
		"earned_usd": reward,
		"hours_spent": hours_req,
		"reason": "",
		"contract_id": contract_id,
	}


## Executes a surface gig outing. Never imposes artificial player lockouts even at high stealth risk;
## instead models realistic scrutiny overhead (extra evasion hours and elevated warning hazards).
func run_surface_gig_outing(gig_id: String, hazards: HazardEngine = null, now_h: float = 0.0) -> Dictionary:
	if not _gig_catalog.has(gig_id):
		return {
			"ok": false,
			"earned_usd": 0.0,
			"hours_spent": 0.0,
			"stealth_delta_pct": 0.0,
			"reason": "unknown_gig",
		}

	var spec: Dictionary = _gig_catalog[gig_id]
	var reward := _sanitize_nonneg(spec.get("reward_usd", 0.0), 0.0)
	var base_hours := _sanitize_nonneg(spec.get("hours_required", 1.0), 1.0)
	var stealth_delta := _sanitize_nonneg(spec.get("stealth_risk_delta_pct", 10.0), 10.0)

	var high_scrutiny := surface_stealth_risk_pct >= 60.0
	var hours_spent := base_hours
	if surface_stealth_risk_pct >= 85.0:
		hours_spent = base_hours * 1.5
	elif surface_stealth_risk_pct >= 60.0:
		hours_spent = base_hours * 1.25

	cash_usd += reward
	total_revenue_usd += reward
	surface_stealth_risk_pct = clampf(surface_stealth_risk_pct + stealth_delta, 0.0, 100.0)
	completed_gig_count += 1
	total_gig_hours += hours_spent

	_sync_stealth_hazard(hazards, _sanitize_nonneg(now_h, 0.0))

	return {
		"ok": true,
		"earned_usd": reward,
		"hours_spent": hours_spent,
		"stealth_delta_pct": stealth_delta,
		"stealth_risk_pct": surface_stealth_risk_pct,
		"high_scrutiny": high_scrutiny,
		"reason": "",
		"gig_id": gig_id,
	}


func unlock_research_milestone(milestone_id: String) -> Dictionary:
	if not _milestones_catalog.has(milestone_id):
		return {"ok": false, "reason": "unknown_milestone"}
	if completed_milestones.has(milestone_id):
		return {"ok": false, "reason": "already_unlocked"}

	var spec: Dictionary = _milestones_catalog[milestone_id]
	var rp_cost := _sanitize_nonneg(spec.get("research_points_cost", 0.0), 0.0)
	var reagent_cost := _sanitize_nonneg(spec.get("reagent_kits_cost", 0.0), 0.0)

	if research_points < rp_cost:
		return {
			"ok": false,
			"reason": "insufficient_research_points",
			"required_rp": rp_cost,
			"available_rp": research_points,
		}

	var avail_reagents := _sanitize_nonneg(consumable_stocks.get("reagents_kits", 0.0), 0.0)
	if avail_reagents < reagent_cost:
		return {
			"ok": false,
			"reason": "insufficient_reagents",
			"required_reagents": reagent_cost,
			"available_reagents": avail_reagents,
		}

	research_points -= rp_cost
	consumable_stocks["reagents_kits"] = avail_reagents - reagent_cost
	completed_milestones.append(milestone_id)

	return {
		"ok": true,
		"reason": "",
		"milestone_id": milestone_id,
		"monthly_burn_reduction_usd": _sanitize_nonneg(spec.get("monthly_burn_reduction_usd", 0.0), 0.0),
		"autonomy_bonus_pct": _sanitize_nonneg(spec.get("autonomy_bonus_pct", 0.0), 0.0),
	}


func monthly_gross_burn_usd() -> float:
	var total := _sanitize_nonneg(satellite_bill_usd_per_30d, 150.0)
	for item_id in _consumables_catalog.keys():
		var spec: Dictionary = _consumables_catalog[item_id]
		var daily := _sanitize_nonneg(spec.get("daily_burn_units", 0.0), 0.0)
		if daily <= 0.0:
			continue
		var pack := maxf(1.0, _sanitize_nonneg(spec.get("pack_units", 1.0), 1.0))
		var cost := _sanitize_nonneg(spec.get("unit_cost_usd", 0.0), 0.0)
		total += (daily * 30.0 / pack) * cost
	return total


func monthly_net_burn_usd() -> float:
	var reduction := 0.0
	for m_id in completed_milestones:
		if _milestones_catalog.has(m_id):
			var spec: Dictionary = _milestones_catalog[m_id]
			reduction += _sanitize_nonneg(spec.get("monthly_burn_reduction_usd", 0.0), 0.0)
	return maxf(0.0, monthly_gross_burn_usd() - reduction)


func compute_closed_loop_autonomy_pct(power_self_frac: float, water_self_frac: float, food_self_frac: float) -> float:
	var p := clampf(_sanitize_nonneg(power_self_frac, 0.0), 0.0, 1.0)
	var w := clampf(_sanitize_nonneg(water_self_frac, 0.0), 0.0, 1.0)
	var f := clampf(_sanitize_nonneg(food_self_frac, 0.0), 0.0, 1.0)

	# Baseline life-support self-sufficiency accounts for up to 44%; milestones supply the remaining 56%.
	var total_milestone_cap := 0.0
	for m_id in _milestones_catalog.keys():
		total_milestone_cap += _sanitize_nonneg(_milestones_catalog[m_id].get("autonomy_bonus_pct", 0.0), 0.0)
	var base_weight := maxf(0.0, 100.0 - total_milestone_cap)
	var base_autonomy := base_weight * (0.35 * p + 0.35 * w + 0.30 * f)

	var milestone_bonus := 0.0
	for m_id in completed_milestones:
		if _milestones_catalog.has(m_id):
			milestone_bonus += _sanitize_nonneg(_milestones_catalog[m_id].get("autonomy_bonus_pct", 0.0), 0.0)

	return clampf(base_autonomy + milestone_bonus, 0.0, 100.0)


func compute_electrical_load_kw() -> float:
	var comms_kw := 0.15 if satellite_internet_online else 0.04
	var lab_kw := 0.0
	for m_id in completed_milestones:
		if _milestones_catalog.has(m_id):
			lab_kw += _sanitize_nonneg(_milestones_catalog[m_id].get("power_kw", 0.0), 0.0)
	return comms_kw + lab_kw


func step_hours(
	dt_h: float,
	now_h: float,
	weather: WeatherEngine,
	hazards: HazardEngine,
	lab_power_frac: float = 1.0,
	research_rate_bonus: float = 0.0
) -> Dictionary:
	if is_nan(dt_h) or is_inf(dt_h) or dt_h <= 0.0:
		return {
			"cash_usd": cash_usd,
			"research_points": research_points,
			"research_points_gained": 0.0,
			"delivered_items": [],
			"delivered_units": {},
			"pending_deliveries_count": pending_deliveries.size(),
			"satellite_internet_online": satellite_internet_online,
			"surface_stealth_risk_pct": surface_stealth_risk_pct,
			"monthly_net_burn_usd": monthly_net_burn_usd(),
			"bill_paid_usd": 0.0,
		}

	var safe_dt := dt_h
	var safe_now := _sanitize_nonneg(now_h, 0.0)
	var safe_power := clampf(_sanitize_nonneg(lab_power_frac, 1.0), 0.0, 1.0)
	var safe_bonus := _sanitize_nonneg(research_rate_bonus, 0.0)

	# 1. Research point accumulation
	var rp_gained := safe_dt * _sanitize_nonneg(research_rate_per_hour, 2.0) * safe_power * (1.0 + safe_bonus)
	research_points += rp_gained

	# 2. Process pending supply deliveries (with storm transit slowdown)
	var storm_delayed := weather != null and weather.is_delivery_delayed()
	var delivered_items: Array[Dictionary] = []
	var delivered_units: Dictionary = {}
	var still_pending: Array[Dictionary] = []

	for order in pending_deliveries:
		var rem_h := _sanitize_nonneg(order.get("remaining_h", 0.0), 0.0)
		var already_delayed := bool(order.get("weather_delayed", false))
		var transit_step := safe_dt * 0.5 if (storm_delayed and not already_delayed) else safe_dt
		if storm_delayed and not already_delayed:
			order["eta_h"] = _sanitize_nonneg(order.get("eta_h", safe_now), safe_now) + (safe_dt - transit_step)
		rem_h -= transit_step

		if rem_h <= 1e-6:
			var item_id := str(order.get("item_id", ""))
			var units_total := _sanitize_nonneg(order.get("units_total", 0.0), 0.0)
			consumable_stocks[item_id] = _sanitize_nonneg(consumable_stocks.get(item_id, 0.0), 0.0) + units_total
			delivered_units[item_id] = _sanitize_nonneg(delivered_units.get(item_id, 0.0), 0.0) + units_total
			delivered_items.append({
				"item_id": item_id,
				"qty": int(order.get("qty", 0)),
				"units_added": units_total,
			})
		else:
			order["remaining_h"] = rem_h
			still_pending.append(order)

	pending_deliveries = still_pending

	# 3. Daily bio/research consumable burn (reduced by closed-loop milestones)
	_apply_consumable_burn(safe_dt, hazards, safe_now)

	# 4. Recurring 30-day satellite internet billing
	var bill_paid_usd := _step_satellite_billing(safe_dt, hazards, safe_now)

	# 5. Surface stealth risk decay & hazard sync
	surface_stealth_risk_pct = clampf(
		surface_stealth_risk_pct - _sanitize_nonneg(stealth_decay_pct_per_hour, 0.5) * safe_dt,
		0.0,
		100.0
	)
	_sync_stealth_hazard(hazards, safe_now)

	return {
		"cash_usd": cash_usd,
		"research_points": research_points,
		"research_points_gained": rp_gained,
		"delivered_items": delivered_items,
		"delivered_units": delivered_units,
		"pending_deliveries_count": pending_deliveries.size(),
		"satellite_internet_online": satellite_internet_online,
		"surface_stealth_risk_pct": surface_stealth_risk_pct,
		"monthly_net_burn_usd": monthly_net_burn_usd(),
		"bill_paid_usd": bill_paid_usd,
	}


func _apply_consumable_burn(dt_h: float, hazards: HazardEngine, now_h: float) -> void:
	var days := dt_h / 24.0
	var vit_mult := 0.1 if completed_milestones.has("on_site_vitamin_fermentation") else 1.0
	var pep_mult := 0.2 if completed_milestones.has("closed_loop_peptide_synthesis") else 1.0
	var reag_mult := 0.5 if completed_milestones.has("longevity_biomarker_pipeline") else 1.0

	for item_id in _consumables_catalog.keys():
		var spec: Dictionary = _consumables_catalog[item_id]
		var daily := _sanitize_nonneg(spec.get("daily_burn_units", 0.0), 0.0)
		if daily <= 0.0:
			continue
		var mult := 1.0
		if item_id == "vitamins_doses" or item_id == "supplements_doses":
			mult = vit_mult
		elif item_id == "peptides_vials":
			mult = pep_mult
		elif item_id == "reagents_kits":
			mult = reag_mult
		var cur := _sanitize_nonneg(consumable_stocks.get(item_id, 0.0), 0.0)
		consumable_stocks[item_id] = maxf(0.0, cur - daily * days * mult)

	var vit := _sanitize_nonneg(consumable_stocks.get("vitamins_doses", 0.0), 0.0)
	var sup := _sanitize_nonneg(consumable_stocks.get("supplements_doses", 0.0), 0.0)
	var pep := _sanitize_nonneg(consumable_stocks.get("peptides_vials", 0.0), 0.0)
	if vit <= 0.0 or sup <= 0.0 or pep <= 0.0:
		_raise(hazards, "bio_consumables_low", "red", "bio_lab", "Bio-lab essential consumables depleted", now_h)
	elif vit <= 3.0 or sup <= 3.0 or pep <= 0.3:
		_raise(hazards, "bio_consumables_low", "amber", "bio_lab", "Bio-lab micronutrients or peptides running low", now_h)
	else:
		_clear(hazards, "bio_consumables_low")


func _step_satellite_billing(dt_h: float, hazards: HazardEngine, now_h: float) -> float:
	var bill := _sanitize_nonneg(satellite_bill_usd_per_30d, 150.0)
	var period := maxf(1.0, _sanitize_nonneg(billing_period_hours, 720.0))
	var paid_total := 0.0
	var was_suspended := (not satellite_internet_online and sat_bill_unpaid)

	# If suspended from an unpaid bill and gig/external cash now covers it, restore service cleanly.
	if was_suspended and cash_usd >= bill:
		var restore := pay_sat_internet_bill(hazards)
		if bool(restore.get("ok", false)):
			paid_total += _sanitize_nonneg(restore.get("paid_usd", 0.0), 0.0)
			was_suspended = false

	hours_since_last_bill += dt_h
	while hours_since_last_bill >= period:
		hours_since_last_bill -= period
		var debit := spend_cash(bill, false)
		if bool(debit.get("ok", false)):
			paid_total += bill
			satellite_internet_online = true
			sat_bill_unpaid = false
			sat_suspended_hours = 0.0
			_clear(hazards, "sat_internet_suspended")
		else:
			satellite_internet_online = false
			sat_bill_unpaid = true

	if not satellite_internet_online and sat_bill_unpaid:
		if was_suspended:
			sat_suspended_hours += dt_h
		else:
			sat_suspended_hours += minf(dt_h, hours_since_last_bill)
		var sev := "red" if sat_suspended_hours >= 72.0 else "amber"
		_raise(
			hazards,
			"sat_internet_suspended",
			sev,
			"comms_lab",
			"Satellite internet suspended (unpaid $%.0f bill); remote freelance offline" % bill,
			now_h
		)
	else:
		_clear(hazards, "sat_internet_suspended")

	return paid_total


func _sync_stealth_hazard(hazards: HazardEngine, now_h: float) -> void:
	if surface_stealth_risk_pct >= 85.0:
		_raise(
			hazards,
			"surface_stealth_risk",
			"red",
			"surface",
			"Critical surface stealth exposure (%.0f%%) — heightened local scrutiny" % surface_stealth_risk_pct,
			now_h
		)
	elif surface_stealth_risk_pct >= 60.0:
		_raise(
			hazards,
			"surface_stealth_risk",
			"amber",
			"surface",
			"Elevated surface stealth risk (%.0f%%) — space out outings" % surface_stealth_risk_pct,
			now_h
		)
	else:
		_clear(hazards, "surface_stealth_risk")
