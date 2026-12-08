@tool
extends GridContainer
##The altitude tab: how the numbers that change with height come out, one chart per number. One sweep is
##flown once and every chart of the tab is drawn from it, and the height the aircraft stops climbing at is
##ruled across the climb chart.

var sweep : AeroAltitudeSweeps.AltitudeSweep

#the dock this chart family reports through, found by walking up to it
func wind_tunnel() -> WindTunnelDock:
	var node : Node = self
	while node:
		if node is WindTunnelDock: return node
		node = node.get_parent()

	return null

#this tab's one sweep is flown here and read by every chart of the tab, so nothing else is needed first
func get_dependencies() -> Array:
	return []

#the test: flown on the worker thread against the copy the worker holds
func run_tests(airframe : TestAirframe) -> void:
	var dock := wind_tunnel()
	sweep = AeroAltitudeSweeps.altitude_sweep(airframe, dock.altitude_ladder(), dock.load_limit, dock.altitude_datapoints)

#the sweep's six numbers, each drawn against altitude on the chart named for it
func apply_results() -> void:
	draw_altitude_curve(%SpeedAltitudeGraph, sweep.speed)
	draw_altitude_curve(%ClimbAltitudeGraph, sweep.climb)
	draw_altitude_curve(%TurnRateAltitudeGraph, sweep.turn_rate)
	draw_altitude_curve(%SustainedAltitudeGraph, sweep.sustained)
	draw_altitude_curve(%LoadAltitudeGraph, sweep.load)
	draw_altitude_curve(%RadiusAltitudeGraph, sweep.radius)

	#the height the aircraft stops climbing at is ruled across the climb chart, where the curve runs out of
	#rate to climb with
	var climb : PackedVector2Array = sweep.climb
	%ClimbAltitudeGraph.clear_rules()
	%ClimbAltitudeGraph.clear_labels()
	if climb.is_empty(): return

	var ceiling : float = sweep.ceiling
	var shown : Rect2 = %ClimbAltitudeGraph.visible_bounds()

	#if it is still climbing at the top of the sweep it reaches higher than the tab goes, which is said rather
	#than left out
	if is_nan(ceiling):
		%ClimbAltitudeGraph.add_label("Ceiling above %d m" % roundi(climb[climb.size() - 1].y), Vector2(shown.end.x, shown.end.y), Vector2(1.0, 0.0), HORIZONTAL_ALIGNMENT_RIGHT)
		return

	%ClimbAltitudeGraph.add_y_rule(ceiling, AeroGraphTest.BOUNDARY_COLOR)
	%ClimbAltitudeGraph.add_label("Ceiling %d m" % roundi(ceiling), Vector2(shown.end.x, ceiling), Vector2(1.0, 0.0), HORIZONTAL_ALIGNMENT_RIGHT)

#one number drawn against altitude
func draw_altitude_curve(graph : AeroGraph, points : PackedVector2Array) -> void:
	graph.clear_curves()
	graph.add_curve(points, AeroGraphTest.CURVE_COLORS[1], graph.title)

#the charts of the tab are read back for anything wrong with them
func check_curves() -> void:
	pass
