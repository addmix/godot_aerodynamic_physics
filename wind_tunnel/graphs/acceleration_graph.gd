@tool
extends AeroGraphTest
##The speed the aircraft gains in level flight at each speed, and the take-off run before it: the line reaches
##nothing where the aircraft has no acceleration left to give, which is its top speed, and the speed axis is
##numbered with round figures past it. Both curves are read from the turn chart's sweep, so this chart flies
##nothing of its own.

var turn : AeroGraphTest

func get_dependencies() -> Array:
	turn = %TurnPerformanceGraph
	return [turn]

func apply_results() -> void:
	var chart : AeroTurnSweeps.TurnChart = turn.chart

	#the speed the aircraft gains in level flight: a rate of change of speed of a is a specific excess power of
	#a times the speed over gravity, so the excess power each column of the turn sweep carries is what this
	#chart is read from. the line only starts where the aircraft first carries its weight
	var acceleration : PackedVector2Array = chart.acceleration
	var fastest := 0.0
	if not acceleration.is_empty(): fastest = acceleration[acceleration.size() - 1].x

	#the speed axis runs from a standstill to a round step past the top speed, so the numbers along it read as
	#round ones
	var reach : float = maxf(fastest * 1.05, 10.0)
	var step : float = nearest_round_step(reach / float(maxi(axis_divisions.x, 1)))
	var top : float = step * ceilf(reach / step)

	auto_bounds_x = false
	axis_divisions.x = maxi(roundi(top / step), 1)
	lower_bound = Vector2(0.0, lower_bound.y)
	upper_bound = Vector2(top, upper_bound.y)

	var takeoff : PackedVector2Array = chart.takeoff
	clear_curves()
	add_curve(acceleration, CURVE_COLORS[1], "In flight")
	add_curve(takeoff, CURVE_COLORS[3], "Take-off run")

	#the speed the aircraft leaves the ground at is a line across the chart, washed back to a standstill so the
	#run reads as the stretch of chart it is, and named with the ground it covers
	clear_labels()
	if takeoff.size() > 1:
		var liftoff : float = takeoff[takeoff.size() - 1].x
		var shown := visible_bounds()
		var liftoff_line := add_curve(
			PackedVector2Array([Vector2(liftoff, shown.position.y), Vector2(liftoff, shown.end.y)]),
			BOUNDARY_COLOR, "", PackedFloat32Array(), 1.0)
		liftoff_line.fill_axis = AeroGraph.Axis.X
		liftoff_line.fill_color = Color(CURVE_COLORS[3], 0.18)

		var distance : float = chart.takeoff_distance
		var run_name := "Take-off run" if is_nan(distance) else "Take-off run %.0f m" % distance
		add_label(run_name, takeoff[takeoff.size() / 2], Vector2(1.0, 0.0))

#a step rounded to the nearest 1, 2 or 5 times a power of ten, so an axis built from it is numbered with round
#figures
func nearest_round_step(raw_step : float) -> float:
	if raw_step <= 0.0: return 1.0

	var magnitude := pow(10.0, floorf(log(raw_step) / log(10.0)))
	var best := magnitude
	for candidate : float in [magnitude, magnitude * 2.0, magnitude * 5.0, magnitude * 10.0]:
		if absf(candidate - raw_step) < absf(best - raw_step): best = candidate

	return best
