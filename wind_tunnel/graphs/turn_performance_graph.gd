@tool
extends AeroGraphTest
##The turn performance chart: the lift limit, the constant load factor lines, the constant excess power
##contours and the constant turn radius lines, each family named along itself, with the numbers under the
##chart marked where they sit. One chart, one test.

#where a turn radius line carries its name: at its end, where the lines stand furthest apart
var radius_label_fraction := 1.0
#where an excess power contour carries its name: up along it where the contours stand apart, rather than at
#its foot, where the whole family converges with the radius lines and their names
var power_label_fraction := 0.3
#the run a load factor number is written along: a short one, which only says that the number reads straight
#across the chart rather than turned along the line it belongs to
var load_label_span := 0.03
#how far the held turn's name is lifted off the fastest turn's, for the times the two sit on the same point
var turn_label_lift := 18.0
#how far left of the lift limit the load factor name stands, which is clear of the numbers written against
#that limit
var load_name_clearance := 46.0
#the contour through nothing is the edge of a turn the aircraft can hold rather than fall out of, so it is
#drawn this much heavier than the others, while a contour of energy lost is a turn it cannot hold at all and
#is drawn this much fainter and thinner
var zero_power_width := 2.0
var negative_power_width := 0.8
var negative_power_fade := 0.35

var chart : AeroTurnSweeps.TurnChart

func run_tests(airframe : TestAirframe) -> void:
	var dock := wind_tunnel()
	chart = AeroTurnSweeps.turn_performance(airframe, dock.density_at(dock.altitude),
		dock.pressure_at(dock.altitude), dock.sound_speed_at(dock.altitude), dock.load_limit, dock.turn_datapoints)

func apply_results() -> void:
	clear_curves()
	clear_labels()
	if chart == null: return

	var families : Array[Dictionary] = []

	#the turn radius lines go down first, so the families the chart is read for sit over them
	for family : AeroTurnSweeps.RadiusLine in chart.radii:
		var points : PackedVector2Array = family.points
		var radius_line := add_curve(points, Color(CURVE_COLORS[3], 0.7), "radius %d m" % roundi(family.radius))
		add_curve_label(radius_line, "%d m" % roundi(family.radius), label_position(points, radius_label_fraction))
	if not chart.radii.is_empty():
		families.append({"text": "TURN RADIUS (M)", "points": chart.radii[chart.radii.size() / 2].points, "start": 0.55, "end": 0.85})

	#the lift limit, which is where the wing stalls. it runs up to the last load factor line, which is what
	#closes the top of the chart and stands for the g limit
	if chart.limit.size() > 1:
		var limit_line := add_curve(chart.limit, CURVE_COLORS[0], "lift limit")
		limit_line.width = 2.0

	#the 1 g line, which is where every turn radius line starts at its lower end: the turn rate of a turn
	#pulling 1 g sideways. it carries the load factor color because that is what it is, and its number is the
	#bottom of the same staircase of numbers
	if chart.one_g.size() > 1:
		add_curve(chart.one_g, CURVE_COLORS[2], "1 g pull")
		add_label("1 g", chart.one_g[0], Vector2(load_label_span, 0.0), HORIZONTAL_ALIGNMENT_RIGHT)

	#the constant load factor lines, which are turns the aircraft can pull while it still has the lift for
	#them. each one is named just to the left of where it starts on the lift limit, so the numbers step up the
	#side of the chart. they are written before anything else, because that is the room nothing else is
	#allowed to take
	for family : AeroTurnSweeps.LoadLine in chart.loads:
		if family.points.is_empty(): continue

		add_curve(family.points, CURVE_COLORS[2], "load factor %s" % format_load(family.load))
		var start : Vector2 = family.points[0]
		add_label(format_load(family.load), start, Vector2(load_label_span, 0.0), HORIZONTAL_ALIGNMENT_RIGHT)
	#the load factor name runs up the chart beside the numbers, above where the numbers start and clear of them
	if not chart.loads.is_empty() and chart.limit.size() > 2:
		families.append({"text": "LOAD FACTOR (G)", "points": chart.limit, "start": 0.28, "end": 0.42, "clear": load_name_clearance})

	#the constant excess power contours, which are the turns it can hold rather than fall out of. a contour
	#that leaves the envelope and comes back is drawn as more than one line, and only the longest of its
	#stretches carries the name
	for family : AeroTurnSweeps.PowerContours in chart.powers:
		var longest : int = longest_run(family.runs)
		var level : float = family.level
		for index : int in family.runs.size():
			var run : PackedVector2Array = family.runs[index]
			if run.size() < 2: continue

			var color : Color = CURVE_COLORS[1]
			var width := 0.0
			if is_zero_approx(level):
				width = zero_power_width
			elif level < 0.0:
				color = Color(CURVE_COLORS[1], negative_power_fade)
				width = negative_power_width

			#a contour of energy lost carries no name of its own: the family name says what the faint lines
			#are, and the numbers are kept for the turns the aircraft can actually hold
			var labeled : bool = index == longest and level >= 0.0
			var contour := add_curve(run, color, "excess power %d m/s" % roundi(level))
			if width > 0.0: contour.width = width
			if labeled:
				add_curve_label(contour, "%d m/s" % roundi(level), label_position(run, power_label_fraction))

	#the name of that family goes along the longest stretch of the contour through the middle of the chart
	if not chart.powers.is_empty():
		var middle : Array = chart.powers[chart.powers.size() / 2].runs
		families.append({"text": "EXCESS POWER (M/S)", "points": middle[longest_run(middle)], "start": 0.45, "end": 0.7})

	add_family_labels(families)

	#the numbers the strip reports are marked where they sit, so a reading is never far from its place on the
	#chart. the held turn can sit on the fastest one, so its name is lifted clear of the first
	clear_markers()
	mark_turn_point(chart.metrics.corner, "Max turn rate", CURVE_COLORS[0], 0.0)
	mark_turn_point(chart.metrics.sustained, "Sustained turn", CURVE_COLORS[1], turn_label_lift)
	mark_turn_point(chart.metrics.tightest, "Min turn radius", CURVE_COLORS[2], 0.0)

	update_turn_metrics()

#one of the numbers under the chart, marked where it sits and named beside it, `lift` pixels clear of the line
#it sits on
func mark_turn_point(point : AeroSweeps.TurnPoint, name : String, color : Color, lift : float) -> void:
	var rate : float = point.rate
	var mach : float = point.mach
	if is_nan(rate) or is_nan(mach): return

	var value := Vector2(mach, rate)
	add_marker(value, name, "%s: M %.2f, %.1f deg/s" % [name, mach, rate], color)
	add_label(name, value, Vector2(1, 0), HORIZONTAL_ALIGNMENT_LEFT, lift)

#the numbers under the chart, blank until the sweep says otherwise
func update_turn_metrics() -> void:
	blank_labels([%CornerValue, %CornerRateValue, %SustainedValue, %SustainedRateValue, %RadiusValue, %TopSpeedValue, %ThrustWeightValue])
	var metrics := chart.metrics

	var corner := metrics.corner
	if not is_nan(corner.speed):
		%CornerValue.text = "M %.2f, %.0f m/s, %.1f g" % [corner.mach, corner.speed, corner.load]
		%CornerRateValue.text = "%.1f deg/s" % corner.rate

	var sustained := metrics.sustained
	if not is_nan(sustained.speed):
		%SustainedValue.text = "M %.2f, %.0f m/s, %.1f g" % [sustained.mach, sustained.speed, sustained.load]
		%SustainedRateValue.text = "%.1f deg/s" % sustained.rate
	var tightest := metrics.tightest
	if not is_nan(tightest.meters):
		%RadiusValue.text = "%.0f m, M %.2f" % [tightest.meters, tightest.mach]
	if not is_nan(metrics.top.speed):
		%TopSpeedValue.text = "M %.2f, %.0f m/s" % [metrics.top.mach, metrics.top.speed]

	if not is_nan(metrics.thrust_to_weight):
		%ThrustWeightValue.text = "%.2f" % metrics.thrust_to_weight

#the name of each family of lines, written along a run of it and turned to follow that run, so the numbers on
#the lines read as one family without a legend. each family is named where its lines stand furthest apart:
#the radius lines fan out to the right, the load factor name runs up the side the numbers step up, and the
#contours run through the middle
func add_family_labels(families : Array[Dictionary]) -> void:
	for family : Dictionary in families:
		var curve : PackedVector2Array = family.points
		if curve.size() < 3: continue

		var from := point_across(curve, family.start)
		var to := point_across(curve, family.end)
		add_label(family.text, from, to - from, HORIZONTAL_ALIGNMENT_CENTER, family.get("clear", 0.0))

#a load factor written the way it is set: whole g's without a decimal, the rest with one
func format_load(load : float) -> String:
	if is_equal_approx(load, roundf(load)): return "%d g" % roundi(load)
	return "%.1f g" % load

#which of a contour's stretches is the longest, which is the one that carries the family's name
func longest_run(runs : Array) -> int:
	var longest := 0
	for index : int in runs.size():
		if runs[index].size() > runs[longest].size(): longest = index

	return longest

#the point this share of the way across a curve's run on the x axis, which is where a family is named. it is
#found by value rather than by sample, so the name stays where it is however finely the curve is sampled
func point_across(curve : PackedVector2Array, fraction : float) -> Vector2:
	var x := label_position(curve, fraction)
	for index : int in curve.size() - 1:
		var span := curve[index + 1].x - curve[index].x
		if is_zero_approx(span): continue

		var along := (x - curve[index].x) / span
		if along < 0.0 or along > 1.0: continue

		return curve[index].lerp(curve[index + 1], along)

	return curve[curve.size() - 1]

#the x a curve is asked to carry its name at, taken at this share of its run
func label_position(curve : PackedVector2Array, fraction : float) -> float:
	if curve.size() < 2: return 0.0
	return lerpf(curve[0].x, curve[curve.size() - 1].x, fraction)
