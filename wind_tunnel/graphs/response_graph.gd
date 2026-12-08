@tool
extends AeroGraphTest
##The control response measurement: the airframe's own answer to its controls, a step of one axis at the
##chosen speed and once at each pressure across the aircraft's own regime, and the wing's own load line
##against the limit. This chart flies the whole measurement and holds its result, which every other chart of
##the tab reads, and it owns the tab's result line and the button that writes the measured ceiling into the
##aircraft's flight assist as its limit curve.

#how far under the wing's own load line the limit curve is written. load_at is the peak of an angle of attack
#sweep, a momentary figure, so a demand set exactly on it is still out of reach and the integral keeps winding
#on the difference
const LIMIT_CURVE_MARGIN := 0.9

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

#writes the ceiling the tests measured into the aircraft's flight assist as its limit curve, a tenth under the
#wing's own line, so the limiter never asks for a pull the airframe cannot hold and the integral has nothing
#to wind up on
func _on_response_curve_pressed() -> void:
	var fit : ControlResponse.LoadFit = result.load_fit if result else null
	var dock := wind_tunnel()
	var component : AeroControlComponent = TestAirframe.control_component(dock.aerobody) if dock.aerobody else null
	if fit == null or not component or not component.flight_assist:
		%ResponseResult.text = "The curve is written from the ceiling the response tests measure, so fly them first."
		return

	#the wing's load against speed is a parabola through the origin, so the line is two points with its slope
	#as the tangent
	var k : float = fit.k
	var slope : float = 2.0 * k * LIMIT_CURVE_MARGIN
	var first : float = fit.slowest
	var last : float = fit.fastest
	#nothing past the limit is worth carrying: the curve ends where the wing's line reaches the next whole g
	#above the declared limit, far enough over it that rounding cannot leave the last point under the limit,
	#and above that speed the declared limit is the lower of the two anyway
	var whole : float = floorf(component.flight_assist.g_limit) + 1.0
	var cut : float = sqrt(whole / (LIMIT_CURVE_MARGIN * k))
	if cut > first and cut < last: last = cut
	var curve := Curve.new()
	#the far ends first: a domain or value set while the other end is still the default is clamped against it
	curve.max_domain = last
	curve.min_domain = first
	curve.max_value = k * last * last
	curve.min_value = 0.0
	#a tenth under the measured ceiling, and never below level flight, so the slow end still carries the aircraft
	curve.add_point(Vector2(first, maxf(k * first * first * LIMIT_CURVE_MARGIN, 1.0)), 0.0, slope * first,
		Curve.TANGENT_FREE, Curve.TANGENT_FREE)
	curve.add_point(Vector2(last, maxf(k * last * last * LIMIT_CURVE_MARGIN, 1.0)), slope * last, 0.0,
		Curve.TANGENT_FREE, Curve.TANGENT_FREE)
	curve.bake()

	#one undoable edit, so a curve that is not wanted is one undo away from gone
	var assist : FlightAssist = component.flight_assist
	if Engine.is_editor_hint():
		var undo := EditorInterface.get_editor_undo_redo()
		undo.create_action("Write the load ceiling curve")
		undo.add_do_property(assist, "g_limit_curve", curve)
		undo.add_undo_property(assist, "g_limit_curve", assist.g_limit_curve)
		undo.commit_action()
	else:
		assist.g_limit_curve = curve

	#the limit every chart is read against has moved, so everything measured against it is flown again
	dock.queue_flight_model_changed()
	%ResponseResult.text = "Wrote the limit curve from %.0f to %.0f m/s, %.0f%% under the wing's own line, ending at %.1f g." % [
		curve.min_domain, curve.max_domain, LIMIT_CURVE_MARGIN * 100.0, k * last * last * LIMIT_CURVE_MARGIN]
