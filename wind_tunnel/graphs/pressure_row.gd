@tool
extends HBoxContainer
##The row of rate breakdowns at different dynamic pressures, one graph per condition, named with the pressure
##and the speed it came to, so a run of them can be read side by side and the response compared across the
##regime. The row spans the regime in dynamic pressure rather than in speed, because one pressure is the same
##trim and the same response whatever height it is flown at. The error chart that compares every condition is
##the row's too.
##
##This is the one chart script that owns other charts: the cells are built from the template at the end of
##the row, and each cell's graph is drawn by this script.

var response : AeroGraphTest

#the dock this chart family reports through, found by walking up to it
func wind_tunnel() -> WindTunnelDock:
	var node : Node = self
	while node:
		if node is WindTunnelDock: return node
		node = node.get_parent()

	return null

func get_dependencies() -> Array:
	response = %ResponseEffectivenessGraph
	return [response]

#the row flies nothing of its own: it is drawn from the response measurement
func run_tests(_airframe : TestAirframe) -> void:
	pass

func apply_results() -> void:
	#the row comes down to its own template and the error chart back to nothing, which is how every run starts
	for cell : Node in get_children():
		if cell == %PressureCell: continue
		remove_child(cell)
		cell.queue_free()

	%ResponseErrorGraph.clear_curves()

	var result : ControlResponse.ResponseResult = response.result
	#no control, no assist or no traces means there is no row to draw
	if result == null or not result.has_control or result.chosen == null or result.traces.is_empty(): return

	#the color a condition is known by in both charts: red through yellow under the speed the wing first
	#holds the limit at, that speed in white, and green through blue above it
	var below : int = result.corner_index
	var above : int = result.conditions.size() - below - 1
	for index : int in result.traces.size():
		var condition : Vector2 = result.conditions[index]
		var trace : ControlResponse.Trace = result.traces[index]
		var color : Color = ControlResponse.condition_color(index, below, above)
		var stats := ControlResponse.response_stats(trace)
		#at and below the corner the airframe is what stops the pull, so the shape of the response is not the
		#gains' doing
		if index <= below: stats.damping = "wing-limited"
		add_pressure_graph(condition, trace, color, stats)
		draw_pressure_error(condition, trace, color)

#one graph of the row: the breakdown at one dynamic pressure, named with the pressure and the speed it came to
func add_pressure_graph(condition : Vector2, trace : ControlResponse.Trace, color : Color, stats : Dictionary) -> void:
	var dock := wind_tunnel()
	var cell := %PressureCell.duplicate() as VBoxContainer
	cell.unique_name_in_owner = false
	cell.visible = true
	add_child(cell)

	#the label carries the color of this pressure's curve in the error chart, so a curve and the graph under it
	#are read as a pair
	var name_label : Label = cell.get_node("PressureLabel")
	name_label.text = "%.2f kPa · %.0f m/s" % [condition.x / 1000.0, condition.y]
	name_label.add_theme_color_override("font_color", color)

	#the response itself, said in words: when it converges, how far over the limit it goes, and how far off an
	#ideal one it is
	var stats_label : Label = cell.get_node("PressureStats")
	var settle := "never" if is_nan(stats.settle) else "%.1f s" % stats.settle
	stats_label.text = "%s\nconverges %s, peak %+.1f g" % [stats.damping, settle, stats.peak]
	stats_label.tooltip_text = "%s: reached 90%% of the limit at %s, settled at %s, peak %+.2f g, off target %+.0f%%·s (%.0f%% %s the limit)" % [
		stats.damping,
		"never" if is_nan(stats.rise) else "%.2f s" % stats.rise,
		settle, stats.peak, stats.off, absf(stats.off), "over" if stats.off > 0.0 else "under"]

	var graph : AeroGraph = cell.get_node("PressureGraph")
	graph.custom_minimum_size = Vector2(dock.response_chart_width(), dock.response_chart_height())
	draw_breakdown(graph, trace)

#one pressure's rate error through the step, on the same log time axis as the breakdowns, so every condition in
#the row can be read against the others in one chart. the error is what the aircraft reached less what the
#assist asked for: under the zero line it is short of the request, above it it overshot, and a curve that
#settles on zero is the response the tuning is after
func draw_pressure_error(condition : Vector2, trace : ControlResponse.Trace, color : Color) -> void:
	var log_times := response_log_times(trace)
	var error := PackedVector2Array()
	for index : int in mini(log_times.size(), trace.achieved_rate.size()):
		error.append(Vector2(log_times[index], rad_to_deg(trace.achieved_rate[index] - trace.commanded_rate[index])))

	%ResponseErrorGraph.add_curve(error, color, "%.2f kPa" % (condition.x / 1000.0))

#the times the breakdowns are read at, on the log axis every breakdown chart shares
func response_log_times(trace : ControlResponse.Trace) -> PackedFloat32Array:
	var times := PackedFloat32Array()
	for stamp : float in trace.times():
		times.append(log(stamp + AeroGraphTest.RESPONSE_TIME_OFFSET) / log(10.0))

	return times

#one array of samples against the run's times, from `first` on
func trace_points(times : PackedFloat32Array, values : PackedFloat32Array, first := 0) -> PackedVector2Array:
	var points := PackedVector2Array()
	for index : int in range(first, mini(times.size(), values.size())):
		points.append(Vector2(times[index], values[index]))

	return points

#the parts the command was built from, on the log time axis the breakdown is read on: the request, what each
#part adds to it, the command they add up to, the command the surfaces were given, and the rate the aircraft
#reached, with the gap between the request and that rate filled. drawn into whichever graph is handed in
func draw_breakdown(graph : AeroGraph, trace : ControlResponse.Trace) -> void:
	#the breakdown runs on a log time axis: the early tenths keep more room than a linear axis gives them,
	#while the last seconds keep a share of their own, so the step and the settle can be read on one chart
	var log_times := response_log_times(trace)

	#the assist's answer to the request, drawn in the units the request is made in. the rate a command stands
	#for is read through the assist's own calibration: the rate the request asks for divided by the
	#feed-forward command meant to produce it, which takes the airspeed and the air density out of the numbers.
	#feed-forward's line is therefore the requested rate, and each part is that rate plus what the part adds to
	#it, so the parts are read side by side rather than piled on each other
	var requested_rates := degrees(trace.commanded_rate)
	var gains := PackedFloat32Array()
	for index : int in requested_rates.size():
		var feed_forward : float = trace.feed_forward[index]
		gains.append(1.0 if absf(feed_forward) < 0.0001 else requested_rates[index] / feed_forward)

	var requested_line : AeroGraph.CurveData = graph.add_curve(trace_points(log_times, requested_rates, 1),
		Color(1, 1, 1, 0.35), "Requested")
	add_command_part(graph, log_times, requested_rates, gains, trace.proportional, AeroGraphTest.CURVE_COLORS[0], "+P")
	add_command_part(graph, log_times, requested_rates, gains, trace.integral, AeroGraphTest.CURVE_COLORS[2], "+I")
	add_command_part(graph, log_times, requested_rates, gains, trace.derivative, AeroGraphTest.CURVE_COLORS[3], "+D")

	#the command every part adds up to and the command the surfaces were given, both read in the same rate:
	#where the two come apart, the limiters are taking something
	var commands := PackedFloat32Array()
	var delivered := PackedFloat32Array()
	for index : int in requested_rates.size():
		commands.append(requested_rates[index] + (trace.proportional[index] + trace.integral[index] + trace.derivative[index]) * gains[index])
		delivered.append(trace.command[index] * gains[index])

	graph.add_curve(trace_points(log_times, commands, 1), Color(AeroGraphTest.CURVE_COLORS[4], 0.8), "Command")
	var given : AeroGraph.CurveData = graph.add_curve(trace_points(log_times, delivered, 1),
		Color(1, 1, 1, 0.85), "Delivered")
	given.width = 2.0

	#the error the chart is read for: the gap between the rate that was asked for and the rate the aircraft
	#reached, red while the aircraft is short of the request and green once it is over it
	var achieved : AeroGraph.CurveData = graph.add_curve(trace_points(log_times, degrees(trace.achieved_rate), 1),
		AeroGraphTest.CURVE_COLORS[1], "Achieved", PackedFloat32Array(), 2.0)
	achieved.fill_to = requested_line
	achieved.fill_color = Color(AeroGraphTest.CURVE_COLORS[0], 0.4)
	achieved.fill_above_color = Color(AeroGraphTest.CURVE_COLORS[1], 0.4)

#one part of the assist's answer, in rate terms: the requested rate plus the rate this part adds to it. drawn
#from the frame after the step, whose derivative kick is over within a tick and would otherwise set the scale
#of the whole chart
func add_command_part(graph : AeroGraph, times : PackedFloat32Array, requested : PackedFloat32Array, gains : PackedFloat32Array,
		part : PackedFloat32Array, color : Color, name : String) -> void:
	var values := PackedFloat32Array()
	for index : int in requested.size():
		values.append(requested[index] + part[index] * gains[index])

	graph.add_curve(trace_points(times, values, 1), color, name)

#a run of angles in radians, in degrees
func degrees(values : PackedFloat32Array) -> PackedFloat32Array:
	var converted := PackedFloat32Array()
	for value : float in values:
		converted.append(rad_to_deg(value))

	return converted

#the charts of the tab are read back for anything wrong with them
func check_curves() -> void:
	pass
