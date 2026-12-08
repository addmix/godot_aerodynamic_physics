@tool
extends AeroGraphTest
##How far every surface that answers the chosen axis comes toward the command over time. A surface whose
##movement is speed limited takes longer to reach the deflection the command asks for, which is what this
##shows. Drawn from the response measurement.

var response : AeroGraphTest

func get_dependencies() -> Array:
	response = %ResponseEffectivenessGraph
	return [response]

func apply_results() -> void:
	var result : ControlResponse.ResponseResult = response.result
	if result == null or not result.has_control: return

	clear_curves()
	for surface_index : int in result.deflections.size():
		var deflection : ControlResponse.Deflection = result.deflections[surface_index]
		add_curve(deflection.points, CURVE_COLORS[surface_index % CURVE_COLORS.size()], deflection.surface)
