@tool
extends AeroGraphTest
##The load each condition of the row pulls against time, with the moment it first reached the limit marked:
##the number this chart is read for is how long that took. Drawn from the steps of the response measurement.

var response : AeroGraphTest

func get_dependencies() -> Array:
	response = %ResponseEffectivenessGraph
	return [response]

func apply_results() -> void:
	clear_curves()
	clear_rules()
	clear_labels()
	clear_markers()

	var result : ControlResponse.ResponseResult = response.result
	#no control, no assist or no traces means there is nothing to draw
	if result == null or not result.has_control or result.chosen == null or result.traces.is_empty(): return

	var conditions : PackedVector2Array = result.conditions
	var below : int = result.corner_index
	var above : int = conditions.size() - below - 1
	var limit : float = result.chosen.g_limit

	for index : int in result.traces.size():
		var trace : ControlResponse.Trace = result.traces[index]
		var color : Color = ControlResponse.condition_color(index, below, above)
		var log_times := response_log_times(trace)
		add_curve(trace_points(log_times, trace.load), color, "%.2f kPa" % (conditions[index].x / 1000.0))

		if limit <= 0.0: continue
		var times := trace.times()
		for sample : int in trace.load.size():
			#the trace carries the limit it was flown against, which is its own whenever a ceiling curve caps it
			#lower
			if trace.load[sample] < trace.g_limit - 0.02: continue
			add_marker(Vector2(log_times[sample], trace.load[sample]), "Reaches the limit", "%.2f kPa: %.2f s" % [conditions[index].x / 1000.0, times[sample]], color)
			break

	if limit <= 0.0: return
	add_y_rule(limit, BOUNDARY_COLOR)
	var shown := visible_bounds()
	add_label("%.1f g limit" % limit, Vector2(shown.end.x, limit), Vector2(1.0, 0.0), HORIZONTAL_ALIGNMENT_RIGHT)
