@tool
extends AeroGraphTest
##The control response measurement: the airframe's own answer to its controls, a step of one axis at the
##chosen speed and once at each pressure across the aircraft's own regime, and the wing's own load line
##against the limit. This chart flies the whole measurement and holds its result, which every other chart of
##the tab reads, and it owns the tab's result line.

var result : ControlResponse.ResponseResult

func run_tests(airframe : TestAirframe) -> void:
	var dock := wind_tunnel()
	result = ControlResponse.response(airframe, dock.response_axis_name, dock.response_test_speed,
		dock.density_at(dock.altitude), dock.pressure_at(dock.altitude), dock.sound_speed_at(dock.altitude),
		dock.response_pressure_count, dock.response_skip_lowest, ControlResponse.STEP_SECONDS)

func apply_results() -> void:
	clear_curves()

	#an aircraft with no control component has nothing to measure at all
	if result == null or not result.has_control:
		%ResponseResult.text = "This aircraft has no control component to measure."
		return

	var names : Array[String] = ["Mx (pitch)", "My (yaw)", "Mz (roll)"]
	add_curve(result.effectiveness[result.index], CURVE_COLORS[result.index], names[result.index])

	#no assist means no step was flown: the airframe's answer is all there is, and the tab says why
	if result.chosen == null:
		%ResponseResult.text = "No flight assist on this aircraft: only the airframe's answer is measured."
		return

	var trace := result.chosen

	var peak := 0.0
	for value : float in trace.achieved_rate: peak = maxf(peak, value)

	#the worst share of its own request the limiters took, said beside the numbers so a chart with no band on
	#it is not a puzzle: when they take nothing the request and the command are the same line and there is
	#nothing to fill
	var asked_values := trace.requested()
	var lost_share := 0
	for index : int in asked_values.size():
		var asked : float = absf(asked_values[index])
		if asked < 0.001: continue
		lost_share = maxi(lost_share, roundi((asked - absf(trace.command[index])) / asked * 100.0))

	%ResponseResult.text = "%s step at %.0f m/s, %.0f m: demand %.1f deg/s, peak %.1f deg/s, load %.1f g, limiters took up to %d%%" % [
		trace.axis.capitalize(), trace.speed, trace.altitude, rad_to_deg(trace.commanded_rate[trace.commanded_rate.size() - 1]),
		rad_to_deg(peak), trace.load[trace.load.size() - 1], lost_share]

	#the condition furthest from an ideal response is the one worth tuning against, and its sign says on which
	#side of the limit
	var below : int = result.corner_index
	var worst := 0.0
	var worst_pressure := NAN
	for stats_index : int in result.traces.size():
		var stats := ControlResponse.response_stats(result.traces[stats_index])
		#at and below the corner the airframe is what stops the pull, so the shape of the response is not the
		#gains' doing
		if stats_index <= below: continue
		if absf(stats.off) <= absf(worst): continue
		worst = stats.off
		worst_pressure = result.conditions[stats_index].x / 1000.0
	if not is_nan(worst_pressure):
		%ResponseResult.text += " · furthest off: %.1f kPa at %+.0f%%·s" % [worst_pressure, worst]

	if is_nan(result.regime.x):
		%ResponseResult.text += " The flight regime could not be worked out, so the row shows the chosen speed only."
