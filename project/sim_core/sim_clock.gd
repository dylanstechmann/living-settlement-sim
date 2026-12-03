class_name SimClock
extends RefCounted

const VALID_SPEEDS: Array[float] = [0.0, 1.0, 10.0, 60.0, 300.0]
const FAST_FORWARD_STEP_H := 0.25

var sim_hours: float = 0.0:
	set(value):
		if is_nan(value) or is_inf(value):
			return
		sim_hours = maxf(0.0, value)
		day_index = int(floor(sim_hours / 24.0))
		hour_of_day = fposmod(sim_hours, 24.0)

var day_index: int = 0
var hour_of_day: float = 0.0
var speed_scale: float = 1.0
var paused: bool = false
var _last_nonzero_speed: float = 1.0


func set_speed(mult: float) -> void:
	if is_nan(mult) or is_inf(mult):
		return
	if mult <= 0.0:
		speed_scale = 0.0
		paused = true
		return
	var best_speed := 1.0
	var best_dist := INF
	for candidate in VALID_SPEEDS:
		if candidate <= 0.0:
			continue
		var dist := absf(mult - candidate)
		if dist < best_dist:
			best_dist = dist
			best_speed = candidate
	speed_scale = best_speed
	_last_nonzero_speed = best_speed
	paused = false


func toggle_pause() -> void:
	if paused or speed_scale <= 0.0:
		paused = false
		speed_scale = _last_nonzero_speed if _last_nonzero_speed > 0.0 else 1.0
	else:
		_last_nonzero_speed = speed_scale
		paused = true
		speed_scale = 0.0


func step_real_dt(dt: float) -> float:
	if paused or speed_scale <= 0.0:
		return 0.0
	if is_nan(dt) or is_inf(dt) or dt <= 0.0:
		return 0.0
	var sim_hours_delta := (dt * speed_scale) / 3600.0
	self.sim_hours += sim_hours_delta
	return sim_hours_delta


func fast_forward(hours: float, step_cb: Callable = Callable()) -> Dictionary:
	var start_h := sim_hours
	if is_nan(hours) or is_inf(hours) or hours <= 0.0:
		return {
			"requested_hours": 0.0,
			"elapsed_hours": 0.0,
			"steps": 0,
			"interrupted": false,
			"start_hours": start_h,
			"end_hours": sim_hours,
		}

	var remaining := hours
	var elapsed := 0.0
	var steps := 0
	var interrupted := false

	while remaining > 1e-9:
		var dt_h := minf(FAST_FORWARD_STEP_H, remaining)
		self.sim_hours += dt_h
		elapsed += dt_h
		steps += 1
		remaining -= dt_h

		if step_cb.is_valid():
			var argc := step_cb.get_argument_count()
			var cb_result: Variant = null
			if argc <= 0:
				cb_result = step_cb.call()
			elif argc == 1:
				cb_result = step_cb.call(dt_h)
			else:
				cb_result = step_cb.call(dt_h, sim_hours)
			if str(cb_result) == "interrupt":
				interrupted = true
				break

	return {
		"requested_hours": hours,
		"elapsed_hours": elapsed,
		"steps": steps,
		"interrupted": interrupted,
		"start_hours": start_h,
		"end_hours": sim_hours,
	}
