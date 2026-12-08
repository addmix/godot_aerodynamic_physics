@tool
extends AeroGraphTest
##The answer to a control step: the rate the assist asked for beside the rate the aircraft reached. Drawn from
##the step at the chosen speed in the response measurement.

var response : AeroGraphTest

func get_dependencies() -> Array:
	response = %ResponseEffectivenessGraph
	return [response]

func apply_results() -> void:
	#no control or no assist means no step was flown
	var result : ControlResponse.ResponseResult = response.result
	if result == null or not result.has_control or result.chosen == null:
		clear_curves()
		return

	var trace := result.chosen
	if trace.commanded_rate.is_empty(): return

	var times := trace.times()
	var demanded := PackedVector2Array()
	var reached := PackedVector2Array()
	for index : int in times.size():
		demanded.append(Vector2(times[index], rad_to_deg(trace.commanded_rate[index])))
		reached.append(Vector2(times[index], rad_to_deg(trace.achieved_rate[index])))

	clear_curves()
	add_curve(demanded, Color(1, 1, 1, 0.45), "Commanded")
	add_curve(reached, CURVE_COLORS[1], "Achieved")
