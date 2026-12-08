@tool
extends AeroGraphTest
##The pitch, yaw and roll moments against sideslip, as the angular acceleration each one would produce. The
##sideslip sweep is this chart's own test; the reference dimensions it needs are measured by the lift/drag
##chart, which is why it reads that one's answer.

var alpha : AeroGraphTest
var sweep : AeroSweeps.BetaSweep

func get_dependencies() -> Array:
	alpha = %LiftDragGraph
	return [alpha]

func run_tests(airframe : TestAirframe) -> void:
	var dock := wind_tunnel()
	sweep = AeroSweeps.fly_beta_sweep(airframe, dock.test_speed, dock.density_at(dock.altitude),
		dock.pressure_at(dock.altitude), dock.sweep_datapoints, alpha.reference)

func apply_results() -> void:
	clear_curves()
	if alpha == null or alpha.reference == null or sweep == null: return

	var inertia := wind_tunnel().get_body_inertia()
	add_curve(AeroSweeps.angular_acceleration(sweep.pitch, inertia.x), CURVE_COLORS[0], "Mx (pitch)")
	add_curve(AeroSweeps.angular_acceleration(sweep.yaw, inertia.y), CURVE_COLORS[1], "My (yaw)")
	add_curve(AeroSweeps.angular_acceleration(sweep.roll, inertia.z), CURVE_COLORS[2], "Mz (roll)")
