@tool
extends AeroGraphTest
##What the command drags along with it: the two axes the chosen axis was not asked for, so a pitch input that
##rolls the aircraft is visible. Drawn from the response measurement.

var response : AeroGraphTest

func get_dependencies() -> Array:
	response = %ResponseEffectivenessGraph
	return [response]

func apply_results() -> void:
	var result : ControlResponse.ResponseResult = response.result
	if result == null or not result.has_control: return

	clear_curves()
	var names : Array[String] = ["Mx (pitch)", "My (yaw)", "Mz (roll)"]
	for other : int in 3:
		if other == result.index: continue
		add_curve(result.effectiveness[other], CURVE_COLORS[other], names[other])
