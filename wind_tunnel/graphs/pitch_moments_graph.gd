@tool
extends AeroGraphTest
##The pitch, yaw and roll moments against angle of attack, as the angular acceleration each one would produce,
##so the same reading means the same thing on every aircraft. The alpha sweep is flown by the lift/drag chart.

##The range the aircraft is meant to fly in, which is the range the pitch slope is read over.
@export var linear_from := -4.0
@export var linear_to := 12.0
##The stretch the moment runs with alpha over has to be wider than this share of the curve's whole run: narrower
##is a sliver the curve makes as it passes the trim point rather than a dip wide enough to hold a spin.
@export var well_min_width := 0.01

#a well's moment has to spend more than this share of its excursion running with alpha. the rest of the excursion
#is the stable side it came up from, and a dip whose moment is barely on the running side is the trim sliver, not
#a dip
const WELL_SHARE_WITH_ALPHA := 0.5

#the pitches a moment against alpha says anything about: past a right angle the wing is flying backwards, and a
#moment there belongs to a tumble rather than a spin, so the wells are read inside this range only
const WELL_ALPHA_LIMIT := 90.0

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
	#each run starts from a clean chart: the marks a check draws are the report, so the last run's are taken off
	clear_regions()
	clear_markers()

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
		add_span(AeroGraph.Axis.X, linear_from, linear_to, WARNING_COLOR, WARNING_FILL, 1.0, "Pitch stability",
			"unstable from %.0f° to %.0f°: the moment does not grow nose-down" % [linear_from, linear_to])

	#a well: the moment dips to the side of the axis where it runs with alpha rather than against it, and comes
	#back. nose-down at positive alpha and nose-up at negative alpha hold the aircraft back, so a moment that
	#goes with alpha there pushes it further and further, which is what can hold a flat spin. the stretches
	#between the curve's crossings are its excursions, and a well is one whose moment spends most of its length
	#on the running side: the crossing every aircraft makes at trim is a sliver at the end of an otherwise
	#stable excursion, and is not one
	var crossings : Array[float] = []
	for index : int in range(0, points.size() - 1):
		var before := points[index].y
		var after := points[index + 1].y
		if (before > 0.0) == (after > 0.0): continue

		var along : float = 0.5 if is_zero_approx(before - after) else before / (before - after)
		crossings.append(points[index].x + (points[index + 1].x - points[index].x) * clampf(along, 0.0, 1.0))

	#a curve that never crosses the axis has no dip to read
	if crossings.is_empty(): return

	var width := (points[points.size() - 1].x - points[0].x) * well_min_width
	var edges : Array[float] = [points[0].x]
	edges.append_array(crossings)
	edges.append(points[points.size() - 1].x)

	for excursion : int in edges.size() - 1:
		var left : float = edges[excursion]
		var right : float = edges[excursion + 1]
		var moment_sign := signf(point_at(points, (left + right) * 0.5).y)
		if is_zero_approx(moment_sign): continue

		#the stretch of the excursion the moment runs with alpha for, which is the half of it on alpha's side
		var well_from := left
		var well_to := right
		if moment_sign > 0.0: well_from = maxf(left, 0.0)
		else: well_to = minf(right, 0.0)

		var running := well_to - well_from
		if running <= (right - left) * WELL_SHARE_WITH_ALPHA: continue

		#the reverse flow past a right angle is a tumble, not a spin, so the well is read inside that range
		well_from = maxf(well_from, -WELL_ALPHA_LIMIT)
		well_to = minf(well_to, WELL_ALPHA_LIMIT)
		if well_to - well_from < width: continue

		add_span(AeroGraph.Axis.X, well_from, well_to, WARNING_COLOR, WARNING_FILL, 1.0, "Moment well",
			"the moment runs with alpha from %.1f° to %.1f°: a flat spin can hold" % [well_from, well_to])
