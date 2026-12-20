extends RefCounted
class_name AeroTurnSweeps
##The turn performance chart: the families of lines the chart is drawn from — the lift limit, the constant load
##factor lines, the excess power contours and the turn radius lines — the acceleration and take-off curves under
##it, and the numbers the strip under it is read off. The columns it is all read from are AeroSweeps.TurnColumn.

#the load factor a turn pulling 1 g sideways comes to, which is the flattest turn the chart reads a radius off
#and the line every turn radius line starts on
const ONE_G_TURN_LOAD := sqrt(2.0)

#the Mach steps the chart is flown at, then split again wherever the column between two steps comes out
#somewhere those two would not have put it
const TURN_BEND_RATE := 0.06
const TURN_BEND_POWER := 0.6
const TURN_SPLITS := 2

#the turn radii a chart draws lines for, graduated every step of this many meters from the tightest circle worth
#drawing out to the widest, so the family reads the same however finely it is flown
const TURN_RADIUS_STEP := 300.0
const TURN_RADIUS_TIGHTEST := 300.0
const TURN_RADIUS_WIDEST := 10000.0
#how close together two of those lines may come, in degrees a second at the widest end of the chart, before the
#one after is left out
const TURN_RADIUS_MINIMUM_GAP := 0.8

#the excess power a sample has to stay inside to be a reading rather than a broken force: nothing that flies
#changes its energy that fast, and one such sample would flatten every contour the chart draws
const POWER_SANITY_LIMIT := 10000.0

#the friction of a runway under the wheels while the aircraft is still on it, and how many speeds the run is
#read at between a crawl and the speed the aircraft lifts off at
const TAKEOFF_ROLLING_FRICTION := 0.02
const TAKEOFF_RUN_STEPS := 10


#the turn performance chart: every family of lines it draws, the curves under it, and its metrics
class TurnChart:
	var limit := PackedVector2Array()
	var one_g := PackedVector2Array()
	var loads : Array[LoadLine] = []
	var powers : Array[PowerContours] = []
	var radii : Array[RadiusLine] = []
	var acceleration := PackedVector2Array()
	var takeoff := PackedVector2Array()
	var takeoff_distance := NAN
	var metrics : AeroSweeps.TurnMetrics

#a line of constant load factor
class LoadLine:
	var load := 0.0
	var points := PackedVector2Array()

#the stretches of one excess power contour that lie inside the envelope
class PowerContours:
	var level := 0.0
	var runs : Array[PackedVector2Array] = []

#a line of constant turn radius
class RadiusLine:
	var radius := 0.0
	var points := PackedVector2Array()


#what the aircraft can turn at across the Mach range: the limit the wing and the declared load limit put on the
#turn, the 1 g line the turns are read from, the constant load factor lines, the constant excess power contours
#and the constant turn radius lines
static func turn_performance(airframe : TestAirframe, density : float, pressure : float, sound_speed : float,
		load_limit : float, points : int) -> TurnChart:
	var chart := TurnChart.new()
	if not airframe.body: return chart

	var weight : float = airframe.body.mass * AeroSweeps.GRAVITY
	if weight <= 0.0 or sound_speed <= 0.0: return chart

	#the chart is about the thrust the aircraft has to hold a turn with, so the throttle is wound open for the
	#columns and let back down after them
	var held := airframe.hold_open_throttle()

	#the top speed is read with the throttle still open, like every other power the chart is read for, and the
	#columns are ranged on that same answer so the chart and its own top line cannot disagree
	var top : float = AeroAnalysis.level_speed(airframe, density, pressure, sound_speed, weight)
	var columns := turn_columns(airframe, density, pressure, sound_speed, weight, top, points, load_limit)

	chart.acceleration = acceleration_curve(columns, top)
	chart.takeoff = takeoff_curve(airframe, chart.acceleration, weight, density, pressure)
	chart.takeoff_distance = takeoff_distance(chart.takeoff)

	#the thrust the aircraft has against its own weight, taken at a standstill with the throttle still open,
	#which is the way the figure is quoted: at that speed nothing is being dragged through the air, so the
	#forward force is the thrust alone
	var static_thrust : float = airframe.force_on_level_attitude(0.0, 0.0, density, pressure).y

	airframe.restore_throttle(held)

	chart.limit = lift_limit_curve(columns, load_limit)
	chart.one_g = load_curve(columns, ONE_G_TURN_LOAD)

	#the load factor lines, every whole g up to the declared limit, and the limit itself where it falls between
	#two of them. the last of them is what closes the top of the chart
	var loads := PackedFloat64Array()
	for load : int in range(2, int(load_limit) + 1): loads.append(float(load))
	if loads.is_empty() or not is_equal_approx(loads[loads.size() - 1], load_limit): loads.append(load_limit)

	for load : float in loads:
		var curve := load_curve(columns, load)
		if curve.size() > 1:
			var line := LoadLine.new()
			line.load = load
			line.points = curve
			chart.loads.append(line)

	for level : float in power_contours(columns):
		var runs := power_curves(columns, level)
		if not runs.is_empty():
			var contours := PowerContours.new()
			contours.level = level
			contours.runs = runs
			chart.powers.append(contours)

	for radius : float in turn_radii(columns):
		var line := RadiusLine.new()
		line.radius = radius
		line.points = radius_curve(columns, radius)
		chart.radii.append(line)

	chart.metrics = AeroSweeps.turn_metrics(airframe, columns, density, pressure, sound_speed, weight, load_limit)
	chart.metrics.thrust_to_weight = static_thrust / weight

	#the fastest level flight at this altitude, worked out the way the speed envelope works it out so the two
	#never disagree
	chart.metrics.top.mach = NAN if is_nan(top) else top / sound_speed
	chart.metrics.top.speed = top
	return chart

#the Mach steps the chart is flown at, split again wherever the column in the middle of two steps comes out
#somewhere those two would not have put it. the sweep ends up dense where the chart bends and coarse where it
#runs straight, rather than paying for the same spacing everywhere
static func turn_columns(airframe : TestAirframe, density : float, pressure : float, sound_speed : float,
		weight : float, fastest : float, points : int, load_limit : float) -> Array[AeroSweeps.TurnColumn]:
	var span := AeroSweeps.turn_mach_range(airframe, density, pressure, sound_speed, weight, fastest)
	var step : float = (span.y - span.x) / float(points - 1)
	var columns : Array[AeroSweeps.TurnColumn] = []
	for index : int in points:
		columns.append(AeroSweeps.turn_performance_column(airframe, span.x + step * index, density, pressure, sound_speed, weight, load_limit))

	for split : int in TURN_SPLITS:
		var denser : Array[AeroSweeps.TurnColumn] = []
		for index : int in columns.size() - 1:
			var middle := AeroSweeps.turn_performance_column(airframe, (columns[index].mach + columns[index + 1].mach) * 0.5, density, pressure, sound_speed, weight, load_limit)
			denser.append(columns[index])
			if column_bends(columns[index], middle, columns[index + 1]): denser.append(middle)
		denser.append(columns[columns.size() - 1])
		columns = denser

	return columns

#whether a column flown between two others holds anything those two would have missed, which is read off the
#turn rate and the excess power at each of its angles of attack against the average of theirs
static func column_bends(previous : AeroSweeps.TurnColumn, middle : AeroSweeps.TurnColumn, next : AeroSweeps.TurnColumn) -> bool:
	if column_departure(previous.turn_rates, middle.turn_rates, next.turn_rates) > TURN_BEND_RATE: return true

	return column_departure(previous.powers, middle.powers, next.powers) > TURN_BEND_POWER

#how far one column's samples come from the average of the columns either side of it, at the worst of them
static func column_departure(previous : PackedFloat64Array, middle : PackedFloat64Array, next : PackedFloat64Array) -> float:
	var departure := 0.0
	for index : int in mini(middle.size(), mini(previous.size(), next.size())):
		departure = maxf(departure, absf(middle[index] - (previous[index] + next[index]) * 0.5))

	return departure


#the curves under the chart

#the speed the aircraft gains in level flight at each speed of the sweep: a rate of change of speed of a is a
#specific excess power of a times the speed over gravity, so the excess power each column carries is what this
#chart is read from. the line starts at the slowest speed the aircraft flies at, which is where the take-off
#run ends, so the two lines meet at one speed
static func acceleration_curve(columns : Array[AeroSweeps.TurnColumn], top : float) -> PackedVector2Array:
	var curve := PackedVector2Array()
	var gaining := false

	for column : AeroSweeps.TurnColumn in columns:
		if is_nan(column.level_power) or column.speed <= 0.0: continue
		var acceleration : float = column.level_power * AeroSweeps.GRAVITY / column.speed

		#an aircraft that cannot gain speed at the speed it first flies at is read on rather than cut off there:
		#only a line that has been gaining ends where it stops, at the speed the aircraft tops out at
		if acceleration > 0.0:
			gaining = true
		elif gaining:
			var last : Vector2 = curve[curve.size() - 1]
			var span : float = column.speed - last.x
			if span > 0.0: curve.append(Vector2(last.x + span * last.y / (last.y - acceleration), 0.0))
			break

		curve.append(Vector2(column.speed, acceleration))

	#the columns stop where the whole turn chart stops, which is under the speed a fast airframe reaches in a
	#straight line, so the line is carried on to the top speed the sweep worked out
	if not is_nan(top) and not curve.is_empty() and top > curve[curve.size() - 1].x:
		curve.append(Vector2(top, 0.0))

	return curve

#the speed the aircraft gains on the runway, which is the stretch of speed the level flight line has nothing to
#say about: on the ground the wing is not yet carrying the weight, so what pushes the aircraft is the thrust
#left after drag and after the friction under the wheels
static func takeoff_curve(airframe : TestAirframe, acceleration : PackedVector2Array, weight : float,
		density : float, pressure : float) -> PackedVector2Array:
	var curve := PackedVector2Array()
	if acceleration.is_empty(): return curve

	var liftoff : float = acceleration[0].x
	for index : int in TAKEOFF_RUN_STEPS:
		var speed : float = lerpf(maxf(liftoff * 0.06, 1.0), liftoff, index / float(TAKEOFF_RUN_STEPS - 1))
		var force := airframe.force_on_level_attitude(0.0, speed, density, pressure)
		var rolling : float = TAKEOFF_ROLLING_FRICTION * maxf(weight - force.x, 0.0)
		curve.append(Vector2(speed, (force.y - rolling) * AeroSweeps.GRAVITY / weight))

	return curve

#the ground the run covers, in meters: a stretch of speed costs it v/a seconds per unit of speed, so the
#distance is the sum of that along the curve. the curve starts just above a standstill rather than at it, so the
#stretch from nothing is added on by the same measure, and a run the aircraft cannot start at all comes back as
#NAN rather than as a number
static func takeoff_distance(takeoff : PackedVector2Array) -> float:
	if takeoff.is_empty(): return NAN

	var distance := 0.0
	for index : int in takeoff.size() - 1:
		var from : Vector2 = takeoff[index]
		var to : Vector2 = takeoff[index + 1]
		if from.y <= 0.0 or to.y <= 0.0: return NAN
		distance += (to.x - from.x) * (from.x / from.y + to.x / to.y) * 0.5

	return distance + takeoff[0].x * takeoff[0].x / (2.0 * takeoff[0].y)


#the families of lines

#the lift limit: the turn rate the wing can hold at every Mach without stalling, run up to where the declared
#load factor takes the limit over. the point where the two meet is worked out between the columns either side
#of it, so the lift limit always ends exactly on the last load factor line rather than a column away from it
static func lift_limit_curve(columns : Array[AeroSweeps.TurnColumn], load_limit : float) -> PackedVector2Array:
	var curve := PackedVector2Array()
	var previous : AeroSweeps.TurnColumn = null
	for column : AeroSweeps.TurnColumn in columns:
		if column.held_load >= 1.0 and curve.is_empty() and previous != null:
			#the bottom corner of the envelope, where the wing can only just carry the aircraft in level flight
			curve.append(meets_lift_limit(previous, column, 1.0))
		if column.held_load < 1.0:
			previous = column
			continue

		if column.held_load >= load_limit:
			if previous != null: curve.append(meets_lift_limit(previous, column, load_limit))
			break

		curve.append(Vector2(column.mach, AeroSweeps.turn_rate(column.held_load, column.speed)))
		previous = column

	return curve

#the turn rate against Mach where the aircraft holds this load factor, running from where the limit curve
#reaches it to where the limit leaves it again
static func load_curve(columns : Array[AeroSweeps.TurnColumn], load : float) -> PackedVector2Array:
	var curve := PackedVector2Array()
	var previous : AeroSweeps.TurnColumn = null
	var was_held := false
	for column : AeroSweeps.TurnColumn in columns:
		var held : bool = column.held_load >= load

		if held:
			if not was_held and previous != null: curve.append(meets_lift_limit(previous, column, load))
			curve.append(Vector2(column.mach, AeroSweeps.turn_rate(load, column.speed)))
		elif was_held:
			curve.append(meets_lift_limit(previous, column, load))
			break

		previous = column
		was_held = held

	return curve

#where a load factor line meets the lift limit between two columns, which is the point it starts or stops at.
#every load factor line ends on the lift limit, including the last of them, which ends on the corner where the
#lift limit reaches the g limit
static func meets_lift_limit(previous : AeroSweeps.TurnColumn, column : AeroSweeps.TurnColumn, load : float) -> Vector2:
	var along := AeroSweeps.straddle_fraction(previous.held_load - load, column.held_load - load)
	var speed : float = lerpf(previous.speed, column.speed, along)

	return Vector2(lerpf(previous.mach, column.mach, along), AeroSweeps.turn_rate(load, speed))

#where a line holding this load factor meets the envelope between two columns, as the point that line passes
#through there
static func meets_limit(previous : AeroSweeps.TurnColumn, column : AeroSweeps.TurnColumn, previous_load : float, load : float) -> Vector2:
	var along := limit_crossing_along(previous, column, previous_load, load)
	var speed : float = lerpf(previous.speed, column.speed, along)

	return Vector2(lerpf(previous.mach, column.mach, along), AeroSweeps.turn_rate(lerpf(previous_load, load, along), speed))

#whether the straight and level power changes sides of this contour's level between two columns, which is what
#says the contour runs out at the bottom of the chart there rather than being above anything the aircraft can
#do at that speed
static func level_straddles(previous : AeroSweeps.TurnColumn, column : AeroSweeps.TurnColumn, power : float) -> bool:
	var before : float = previous.level_power
	var after : float = column.level_power
	if not is_finite(before) or not is_finite(after): return false

	return (before - power) * (after - power) <= 0.0

#where a contour starts or ends on the bottom of the chart rather than on the envelope, which is the speed its
#excess power runs out at. the far end of it is where its top speed is read
static func leaves_bottom(previous : AeroSweeps.TurnColumn, column : AeroSweeps.TurnColumn, power : float) -> Vector2:
	var along := AeroSweeps.straddle_fraction(previous.level_power - power, column.level_power - power)

	return Vector2(lerpf(previous.mach, column.mach, along), 0.0)

#the point on the envelope at one column, which is where a contour enters it or leaves it when the next column
#has nothing the contour can reach at all: the load it takes is more than the wing holds there
static func envelope_point(column : AeroSweeps.TurnColumn) -> Vector2:
	return Vector2(column.mach, AeroSweeps.turn_rate(column.limit_load, column.speed))

#where a contour starts on the bottom of the chart past the last column that could fly level: walked up from the
#corner of the envelope, which is where the aircraft has no power to spare, to this column, which has at least
#as much as the contour takes
static func bottom_corner_entry(previous : AeroSweeps.TurnColumn, column : AeroSweeps.TurnColumn, power : float) -> Vector2:
	var corner : float = meets_lift_limit(previous, column, 1.0).x
	var along := 0.0
	if is_finite(column.level_power) and column.level_power > 0.0: along = clampf(power / column.level_power, 0.0, 1.0)

	return Vector2(lerpf(corner, column.mach, along), 0.0)

#the turn rate against Mach along one excess power contour, as the stretches of it that lie inside the envelope.
#a contour leaves the envelope where holding it would take more load factor than the aircraft has at that Mach,
#and often comes back in further along where the wing has caught up with it, so the contour is not finished at
#the first crossing
static func power_curves(columns : Array[AeroSweeps.TurnColumn], power : float) -> Array[PackedVector2Array]:
	var runs : Array[PackedVector2Array] = []
	var run := PackedVector2Array()
	var previous : AeroSweeps.TurnColumn = null
	var previous_load := NAN
	var was_held := false
	for column : AeroSweeps.TurnColumn in columns:
		var load : float = AeroSweeps.interpolate_column(column.powers, column.loads, power)
		var held : bool = not is_nan(load) and load >= 1.0 and load <= column.limit_load

		if held:
			#a stretch that starts after a gap is opened on the crossing rather than at the column itself. the
			#contour comes in on the bottom of the chart where the straight and level power has just come up to
			#its level, and on the envelope where the wing has just caught up with the load it takes
			if not was_held and previous != null:
				if level_straddles(previous, column, power):
					run.append(leaves_bottom(previous, column, power))
				elif previous.limit_load >= 1.0:
					run.append(envelope_point(previous))
				else:
					run.append(bottom_corner_entry(previous, column, power))

			run.append(Vector2(column.mach, AeroSweeps.turn_rate(load, column.speed)))
		elif was_held:
			if not is_nan(load):
				run.append(meets_limit(previous, column, previous_load, load))
			elif level_straddles(previous, column, power):
				#nothing in this column has the power left for the contour, and the straight and level powers
				#either side of it straddle the level: it has run out at the bottom of the chart
				run.append(leaves_bottom(previous, column, power))
			else:
				#nothing in this column has the load the contour takes, so it is on the envelope when it goes
				run.append(envelope_point(previous))

			if run.size() > 1: runs.append(run)
			run = PackedVector2Array()

		previous = column
		previous_load = load
		was_held = held

	if run.size() > 1: runs.append(run)
	return runs

#the turn rate against Mach along a circle of this radius, from where the circle is a 1 g turn or the airframe
#can first hold it, to where it cannot
static func radius_curve(columns : Array[AeroSweeps.TurnColumn], radius : float) -> PackedVector2Array:
	var curve := PackedVector2Array()
	var previous : AeroSweeps.TurnColumn = null
	var previous_load := NAN
	var was_held := false
	#the speed the circle is a 1 g turn at, which is where its line starts whenever the airframe can hold it
	#more easily than that
	var one_g_speed := sqrt(radius * AeroSweeps.GRAVITY)

	for column : AeroSweeps.TurnColumn in columns:
		#the load factor a circle of this radius takes at this speed, and the part of it pulled sideways, which
		#is the turn itself
		var sideways : float = column.speed * column.speed / (radius * AeroSweeps.GRAVITY)
		var load : float = sqrt(1.0 + sideways * sideways)
		var held : bool = column.limit_load >= load and sideways >= 1.0

		#a line that has just started sits on the later of the two boundaries the circle crossed on its way up:
		#the 1 g one, and the one the airframe can just hold it on. the crossing sits on the circle itself, so
		#the line starts on the ray rather than a shade off it
		if held and not was_held and previous != null:
			var along := clampf((one_g_speed - previous.speed) / (column.speed - previous.speed), 0.0, 1.0)
			if previous.limit_load < previous_load:
				along = maxf(along, limit_crossing_along(previous, column, previous_load, load))
			curve.append(circle_point(previous, column, along, radius))

		if held:
			curve.append(Vector2(column.mach, rad_to_deg(column.speed / radius)))
		elif was_held:
			curve.append(circle_point(previous, column, limit_crossing_along(previous, column, previous_load, load), radius))
			break

		previous = column
		previous_load = load
		was_held = held

	return curve

#the point on a circle of this radius this share of the way between two columns
static func circle_point(previous : AeroSweeps.TurnColumn, column : AeroSweeps.TurnColumn, along : float, radius : float) -> Vector2:
	var speed : float = lerpf(previous.speed, column.speed, along)

	return Vector2(lerpf(previous.mach, column.mach, along), rad_to_deg(speed / radius))

#where a family line and the limit curve cross between two columns, as the fraction of the way from the first
#to the second
static func limit_crossing_along(previous : AeroSweeps.TurnColumn, column : AeroSweeps.TurnColumn, previous_load : float, load : float) -> float:
	return AeroSweeps.straddle_fraction(previous_load - previous.limit_load, load - column.limit_load)


#the levels the contours are drawn at

#the excess power contours to draw: the turns the aircraft can hold, from the line of no spare power up to the
#most it has, in equal steps, and the turns it loses energy in, which step through 1, 2 and 5 of each decade
static func power_contours(columns : Array[AeroSweeps.TurnColumn]) -> PackedFloat64Array:
	var highest := -INF
	var lowest := INF
	for column : AeroSweeps.TurnColumn in columns:
		for power : float in column.powers:
			if not is_finite(power) or absf(power) > POWER_SANITY_LIMIT: continue
			highest = maxf(highest, power)
			lowest = minf(lowest, power)

	var levels := PackedFloat64Array()
	if is_inf(highest): return levels

	#the turns it can hold, from the line of no spare power up to the most it has, in equal steps of a number
	#worth reading
	if highest > 0.0:
		var step := AeroSweeps.nice_step(highest / 4.0)
		if is_finite(step) and step > 0.0:
			var level := 0.0
			while level <= highest and levels.size() < 6:
				levels.append(level)
				level += step

	#the turns it loses energy in: a few meters a second in a gentle turn and thousands at the stall, so those
	#levels step through 1, 2 and 5 of each decade, down from a decade that spans the loss the chart reaches
	if lowest < 0.0:
		var reference : float = -highest if highest < 0.0 else -lowest * 0.1
		var decade := pow(10.0, floorf(log(reference) / log(10.0)))
		var drawn := 0
		while drawn < 6 and -decade >= lowest:
			for tidiness : float in [1.0, 2.0, 5.0]:
				var level := -decade * tidiness
				if drawn >= 6 or level < lowest: continue
				levels.append(level)
				drawn += 1
			decade *= 10.0

	return levels

#the radii of the ladder the envelope leaves room for, which is the ones whose line is more than a sliver across
#the chart
static func turn_radii(columns : Array[AeroSweeps.TurnColumn]) -> PackedFloat64Array:
	var radii := PackedFloat64Array()
	if columns.is_empty(): return radii

	var narrowest : float = (columns[columns.size() - 1].mach - columns[0].mach) * 0.1
	var widest_speed : float = columns[columns.size() - 1].speed
	var previous_rate := INF
	var radius := TURN_RADIUS_TIGHTEST
	while radius <= TURN_RADIUS_WIDEST:
		var curve := radius_curve(columns, radius)
		var rate := rad_to_deg(widest_speed / radius)
		if curve.size() > 1 and curve[curve.size() - 1].x - curve[0].x >= narrowest and previous_rate - rate >= TURN_RADIUS_MINIMUM_GAP:
			radii.append(radius)
			previous_rate = rate
		radius += TURN_RADIUS_STEP

	return radii
