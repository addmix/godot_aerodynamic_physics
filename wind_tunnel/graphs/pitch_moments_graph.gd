@tool
extends AeroGraphTest
##The pitch, yaw and roll moments against angle of attack, as the angular acceleration each one would produce,
##so the same reading means the same thing on every aircraft. The alpha sweep is flown by the lift/drag chart.

##The range the aircraft is meant to fly in, which is the range the pitch slope is read over.
@export var linear_from := -4.0
@export var linear_to := 12.0
##A well is a dip in |Mx| that stays inside this share of the curve's peak, around zero, and is at least
##`well_min_depth` of the peak deep.
@export var well_band := 0.05
@export var well_min_depth := 0.02
##The dip has to be a region of alpha rather than the one crossing the curve makes near trim, so it has to be
##wider than this share of the curve's whole run.
@export var well_min_width := 0.01

var alpha : AeroGraphTest

func get_dependencies() -> Array:
	alpha = %LiftDragGraph
	return [alpha]

func apply_results() -> void:
	clear_curves()
	if alpha == null or alpha.sweep == null: return

	var inertia := wind_tunnel().get_body_inertia()
	add_curve(AeroSweeps.angular_acceleration(alpha.sweep.pitch, inertia.x), CURVE_COLORS[0], "Mx (pitch)")
	add_curve(AeroSweeps.angular_acceleration(alpha.sweep.yaw, inertia.y), CURVE_COLORS[1], "My (yaw)")
	add_curve(AeroSweeps.angular_acceleration(alpha.sweep.roll, inertia.z), CURVE_COLORS[2], "Mz (roll)")

func check_curves() -> void:
	#the curve that matters is Mx, drawn as angular acceleration. the check only cares about shape, and it
	#reads the curve's points rather than anything the test returned
	if curves.is_empty(): return
	var points := curves[0].points
	if points.size() < 3: return

	#unstable pitch: for positive alpha a nose-down moment has to grow with alpha, so the slope of Mx against
	#alpha is negative through the usable range. negative is stable, zero is neutral, positive is unstable
	var from := point_at(points, linear_from)
	var to := point_at(points, linear_to)
	if to.y >= from.y:
		add_span(AeroGraph.Axis.X, linear_from, linear_to, WARNING_COLOR, WARNING_FILL)
		add_label("unstable pitch here", Vector2(linear_from, 0.0), Vector2(1.0, 0.0), HORIZONTAL_ALIGNMENT_LEFT)

	#a well: a local minimum of |Mx| that comes inside a band around zero while the curve is inside the band on
	#a stretch of alpha wide enough to be a region, and leaves the band on both sides of it. a nose-down moment
	#that collapses in a region of alpha is what lets an aircraft hold a flat spin
	var peak := 0.0
	for point : Vector2 in points:
		peak = maxf(peak, absf(point.y))
	if peak <= 0.0: return

	var band := peak * well_band
	var width := (points[points.size() - 1].x - points[0].x) * well_min_width
	for index : int in range(1, points.size() - 1):
		var depth := absf(points[index].y)
		if depth > band: continue
		if absf(points[index - 1].y) < depth or absf(points[index + 1].y) < depth: continue
		if peak - depth < peak * well_min_depth: continue

		#the stretch of the curve inside the band around this dip, and whether it leaves the band at both ends
		var first := index
		while first > 0 and absf(points[first - 1].y) <= band: first -= 1
		var last := index
		while last < points.size() - 1 and absf(points[last + 1].y) <= band: last += 1
		#the curve has to come out of the band on both sides of the dip
		if first == 0 or last == points.size() - 1: continue
		if points[last].x - points[first].x < width: continue

		add_span(AeroGraph.Axis.X, points[first].x, points[last].x, WARNING_COLOR, WARNING_FILL)
		add_label("a moment that collapses here can hold a flat spin",
			Vector2(points[index].x, 0.0), Vector2(1.0, 0.0), HORIZONTAL_ALIGNMENT_LEFT)
