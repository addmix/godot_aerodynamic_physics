@tool
extends AeroGraphTest
##The load the step put on the aircraft against time, read against the g limit ruled across the chart. Drawn
##from the step at the chosen speed in the response measurement.

var response : AeroGraphTest

func get_dependencies() -> Array:
	response = %ResponseEffectivenessGraph
	return [response]

func apply_results() -> void:
	#no control or no assist means no step was flown
	var result : ControlResponse.ResponseResult = response.result
	if result == null or not result.has_control or result.chosen == null:
		clear_curves()
		clear_rules()
		clear_labels()
		return

	var trace := result.chosen
	clear_curves()
	clear_rules()
	clear_labels()
	add_curve(trace_points(trace.times(), trace.load), CURVE_COLORS[3], "Load factor")

	#the load the airframe is cleared for is ruled across the chart, where the pull is read against it
	if trace.g_limit > 0.0:
		add_y_rule(trace.g_limit, BOUNDARY_COLOR)
		var shown := visible_bounds()
		add_label("%.1f g limit" % trace.g_limit, Vector2(shown.end.x, trace.g_limit), Vector2(1.0, 0.0), HORIZONTAL_ALIGNMENT_RIGHT)
