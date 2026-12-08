@tool
extends AeroGraphTest
##The roll moment against roll angle, flown at the angle of attack that carries the aircraft's weight. Rolling
##an aircraft that holds a fixed flight path turns the airflow toward its wing tips, so the wings stop seeing
##the same angle of attack and a rolling moment appears; none of that shows up if the air runs straight down
##the fuselage. The trim angle is read off the lift/drag chart's alpha sweep, which is why this one reads it.
##Only the roll moment comes back: the pitch and yaw moments run several times larger through the same sweep
##and are what the other charts are for.

var alpha : AeroGraphTest
var sweep : AeroSweeps.RollSweep

func get_dependencies() -> Array:
	alpha = %LiftDragGraph
	return [alpha]

func run_tests(airframe : TestAirframe) -> void:
	var dock := wind_tunnel()
	var density := dock.density_at(dock.altitude)
	var pressure := dock.pressure_at(dock.altitude)

	var trim := AeroSweeps.trim_alpha(airframe, alpha.sweep, dock.test_speed, density, alpha.reference)
	sweep = AeroSweeps.fly_roll_sweep(airframe, dock.test_speed, density, pressure, dock.sweep_datapoints, trim, alpha.reference)

func apply_results() -> void:
	clear_curves()
	if sweep == null: return

	var inertia := wind_tunnel().get_body_inertia()
	add_curve(AeroSweeps.angular_acceleration(sweep.moment, inertia.z), CURVE_COLORS[2], "Mz (roll)")
