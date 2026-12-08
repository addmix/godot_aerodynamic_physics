@tool
extends AeroGraph
class_name AeroGraphTest
##One wind tunnel chart: a test flown on the worker thread in run_tests(), its answer drawn as this node's
##curves on the main thread in apply_results(), and the curves as drawn read back for anything wrong with
##them in check_curves(). A chart that reads another chart's answer names it in get_dependencies(), so the
##dock flies that one first.
##
##A test is handed one thing, the airframe, and reads everything else itself from the dock's condition fields:
##nothing is exported on a chart for the dock to fill in, and the dock never pushes a value into one.

#the color each curve is drawn in, in the order the sweeps reach for them
const CURVE_COLORS := [
	Color(1.0, 0.35, 0.35), Color(0.4, 1.0, 0.45), Color(0.45, 0.7, 1.0),
	Color(1.0, 0.83, 0.4), Color(0.8, 0.6, 1.0),
]
#the color a check marks what it finds with, and the wash that goes with it
const WARNING_COLOR := Color(1.0, 0.6, 0.2)
const WARNING_FILL := Color(1.0, 0.6, 0.2, 0.12)
#the color a boundary is drawn in, where one part of a chart gives way to another: the end of the take-off
#run, the height a climb runs out at. it is the color the grid is drawn in, so it reads as a boundary rather
#than as data
const BOUNDARY_COLOR := Color(0.72, 0.72, 0.72, 0.5)
#what a readout says when there is nothing to report
const NO_DATA := "n/a"
#seconds added to the time before a breakdown logs it. a plain log stretches the first frame across half the
#chart; the larger this is the less the first moments are stretched and the more room the rest gets
const RESPONSE_TIME_OFFSET := 0.2

#the dock this chart reports through, found by walking up to it
func wind_tunnel() -> WindTunnelDock:
	var node : Node = self
	while node:
		if node is WindTunnelDock: return node
		node = node.get_parent()

	return null

#the test: flown on the worker thread against the copy the worker holds. it reads the dock's condition fields
#into locals at the top and leaves its answer on this chart, where apply_results() reads it back
func run_tests(airframe : TestAirframe) -> void:
	pass

#the test's answer turned into this chart's curves, on the main thread
func apply_results() -> void:
	pass

#the curves as drawn, read back for anything they should not be doing. the marks a check draws are the report
func check_curves() -> void:
	pass

#the charts this one reads the answer of, so the dock flies them first
func get_dependencies() -> Array:
	return []

#every field of a readout blank, until the numbers it is read off say otherwise
func blank_labels(labels : Array[Label]) -> void:
	for label : Label in labels: label.text = NO_DATA

#one array of samples against the run's times, from `first` on
func trace_points(times : PackedFloat32Array, values : PackedFloat32Array, first := 0) -> PackedVector2Array:
	var points := PackedVector2Array()
	for index : int in range(first, mini(times.size(), values.size())):
		points.append(Vector2(times[index], values[index]))

	return points

#a run of angles in radians, in degrees
func degrees(values : PackedFloat32Array) -> PackedFloat32Array:
	var converted := PackedFloat32Array()
	for value : float in values:
		converted.append(rad_to_deg(value))

	return converted

#the times a step chart is read at: log10 of the seconds plus the offset, so the first moments keep a share of
#the chart while the last seconds keep one of their own
func response_log_times(trace : ControlResponse.Trace) -> PackedFloat32Array:
	var times := PackedFloat32Array()
	for stamp : float in trace.times():
		times.append(log(stamp + RESPONSE_TIME_OFFSET) / log(10.0))

	return times

#the point on a curve at a value on its x axis, interpolated between the two samples either side of it
func point_at(points : PackedVector2Array, x : float) -> Vector2:
	for index : int in points.size() - 1:
		var from := points[index]
		var to := points[index + 1]
		if x < minf(from.x, to.x) or x > maxf(from.x, to.x): continue
		if is_zero_approx(to.x - from.x): return from
		return from.lerp(to, (x - from.x) / (to.x - from.x))

	return points[points.size() - 1]
