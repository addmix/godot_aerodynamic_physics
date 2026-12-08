@tool
extends AeroGraphTest
##The drag polar: lift coefficient against drag coefficient, colored by the angle of attack each sample was
##taken at. The alpha sweep is flown by the lift/drag chart.

var alpha : AeroGraphTest

func get_dependencies() -> Array:
	alpha = %LiftDragGraph
	return [alpha]

func apply_results() -> void:
	clear_curves()
	if alpha == null or alpha.sweep == null: return

	add_curve(alpha.sweep.polar, CURVE_COLORS[2], "CL vs CD", alpha.sweep.polar_alphas)
