extends RefCounted
class_name AeroSweeps
##The questions more than one test asks of an aircraft, as static functions with explicit arguments: the static
##analysis sweeps, the level flight solvers, one Mach of the turn sweep as a column, the metrics read from a
##column, and the arithmetic they share. Nothing here touches a graph, a label or the editor; the aircraft comes
##in as a TestAirframe and the air it is flown in comes in as numbers.
##
##What a function answers is a typed class, so a call reads as what it does and nothing has to be found under a
##string key.

#how the static sweeps are flown
const ALPHA_SWEEP_LIMIT := 180.0
const BETA_SWEEP_LIMIT := 45.0
const ROLL_SWEEP_LIMIT := 180.0
const GRAVITY := 9.81

#how the turn sweep is flown: the angle of attack is swept up to this to find the lift limit, and from this
#floor, because the wing carries the aircraft's weight at a negative angle at speed and a grid starting at zero
#cannot bracket that crossing
const TURN_ALPHA_LIMIT := 30.0
const TURN_ALPHA_FLOOR := -10.0
#how many times an angle or a speed is walked in, and how close it has to come before it is taken
const TRIM_STEPS := 4
const TRIM_LOAD_TOLERANCE := 0.002
const POWER_STEPS := 4
const POWER_TOLERANCE := 0.02
const CARRYING_SPEED_TOLERANCE := 0.5
#how far above the slowest flying speed the first column of a sweep is laid, so a rounding on the boundary
#cannot hand the chart a column it cannot fly
const CARRYING_SPEED_MARGIN := 1.002
#how many times the top of the lift curve is walked in between the samples either side of it
const LIFT_PEAK_STEPS := 2
#how many times the best sustained turn is walked in around the best sampled one, and how far either side of it
#the top of its curve is read, in Mach
const SUSTAINED_SEARCH_STEPS := 4
const SUSTAINED_PEAK_REACH := 0.02
#the turn sweep is stepped through this many Mach, from this start to this limit
const TURN_MACH_START := 0.2
const TURN_MACH_LIMIT := 1.6
const TURN_ALPHA_SAMPLES := 25
#the envelope is searched by speed from below anything that flies to well past the speed of sound: a slow
#airframe runs out of speed below the first Mach step, and a fast one keeps going above the last
const ENVELOPE_SPEED_FLOOR := 20.0
const ENVELOPE_SPEED_STEPS := 24
const ENVELOPE_MACH_LIMIT := 3.0


#the static analysis: every curve its graphs draw, the numbers the metrics are read from, and the reference
#dimensions the coefficients were taken against
class StaticAnalysis:
	var alpha : AlphaSweep
	var beta : BetaSweep
	var roll : RollSweep
	var metrics : StaticMetrics
	var reference : TestAirframe.ReferenceDimensions

#the lift, drag and moments across the angle of attack sweep
class AlphaSweep:
	var lift := PackedVector2Array()
	var drag := PackedVector2Array()
	var pitch := PackedVector2Array()
	var yaw := PackedVector2Array()
	var roll := PackedVector2Array()
	var polar := PackedVector2Array()
	var polar_alphas := PackedFloat32Array()
	#the samples the trim and the metrics are read from
	var alpha_samples := PackedFloat64Array()
	var lift_samples := PackedFloat64Array()
	var drag_samples := PackedFloat64Array()
	var pitch_samples := PackedFloat64Array()
	var ratio := PackedVector2Array()

class BetaSweep:
	var pitch := PackedVector2Array()
	var yaw := PackedVector2Array()
	var roll := PackedVector2Array()

class RollSweep:
	var moment := PackedVector2Array()

#the numbers the metrics panel is read off, NAN wherever the sweep did not reach far enough to give one
class StaticMetrics:
	var dynamic_pressure := 0.0
	var lift_max := NAN
	var lift_max_alpha := NAN
	var ratio := NAN
	var ratio_alpha := NAN
	var glide_speed := NAN
	var sink_rate := NAN
	var stiffness := NAN
	var margin := NAN

#one Mach of the turn sweep: the load factor and turn rate at every angle of attack it can hold, the excess
#power at each of them, and the load factor the wing and the declared limit together allow there
class TurnColumn:
	var mach := 0.0
	var speed := 0.0
	var loads := PackedFloat64Array()
	var turn_rates := PackedFloat64Array()
	var powers := PackedFloat64Array()
	var held_load := 0.0
	var limit_load := 0.0
	var level_power := NAN
	var sustained := 0.0

#one point the turn charts and their metrics are read at: the corner, the sustained turn, the tightest circle,
#the top speed. a field the point was not measured for stays NAN
class TurnPoint:
	var mach := NAN
	var speed := NAN
	var load := NAN
	var rate := NAN
	var meters := NAN

#the metrics read from the columns of one sweep
class TurnMetrics:
	var corner := TurnPoint.new()
	var sustained := TurnPoint.new()
	var tightest := TurnPoint.new()
	var top := TurnPoint.new()
	var thrust_to_weight := NAN


#the static analysis, as every curve its graphs draw and the numbers under them
static func static_analysis(airframe : TestAirframe, speed : float, density : float, pressure : float,
		points : int, reference : TestAirframe.ReferenceDimensions) -> StaticAnalysis:
	var result := StaticAnalysis.new()

	#the dimensions the aircraft measures out to, kept on the result so the panel can show them
	result.reference = airframe.measure_reference_dimensions(reference)

	#the static sweeps leave the throttle closed, so the aircraft is put in the state that command holds it in
	#before it is flown
	airframe.reset_control_axes()
	airframe.settle_controls()

	result.alpha = fly_alpha_sweep(airframe, speed, density, pressure, points, result.reference)
	result.beta = fly_beta_sweep(airframe, speed, density, pressure, points, result.reference)
	result.roll = fly_roll_sweep(airframe, speed, density, pressure, points,
		trim_alpha(airframe, result.alpha, speed, density, result.reference), result.reference)
	result.metrics = measure_metrics(airframe, result.alpha, speed, density, result.reference)
	return result

#the lift, drag and moments across the angle of attack sweep
static func fly_alpha_sweep(airframe : TestAirframe, speed : float, density : float, pressure : float,
		points : int, reference : TestAirframe.ReferenceDimensions) -> AlphaSweep:
	var sweep := AlphaSweep.new()

	for sample : int in points:
		var alpha : float = remap(sample, 0, points - 1, -ALPHA_SWEEP_LIMIT, ALPHA_SWEEP_LIMIT)
		var coefficients := airframe.coefficients(Transform3D(Basis.from_euler(Vector3(deg_to_rad(alpha), 0, 0)), Vector3.ZERO), speed, density, pressure, reference)
		if coefficients == null: break

		sweep.alpha_samples.append(alpha)
		sweep.lift_samples.append(coefficients.lift)
		sweep.drag_samples.append(coefficients.drag)
		sweep.pitch_samples.append(coefficients.pitch)

		sweep.lift.append(Vector2(alpha, coefficients.lift))
		sweep.drag.append(Vector2(alpha, coefficients.drag))
		sweep.polar.append(Vector2(coefficients.drag, coefficients.lift))
		sweep.polar_alphas.append(alpha)
		sweep.pitch.append(Vector2(alpha, coefficients.moment_x))
		sweep.yaw.append(Vector2(alpha, coefficients.moment_y))
		sweep.roll.append(Vector2(alpha, coefficients.moment_z))

	sweep.ratio = ratio_curve(sweep.alpha_samples, sweep.lift_samples, sweep.drag_samples)
	return sweep

#the moments across the sideslip sweep
static func fly_beta_sweep(airframe : TestAirframe, speed : float, density : float, pressure : float,
		points : int, reference : TestAirframe.ReferenceDimensions) -> BetaSweep:
	var sweep := BetaSweep.new()

	for sample : int in points:
		var beta : float = remap(sample, 0, points - 1, -BETA_SWEEP_LIMIT, BETA_SWEEP_LIMIT)
		var coefficients := airframe.coefficients(Transform3D(Basis.from_euler(Vector3(0, deg_to_rad(beta), 0)), Vector3.ZERO), speed, density, pressure, reference)
		if coefficients == null: break

		sweep.pitch.append(Vector2(beta, coefficients.moment_x))
		sweep.yaw.append(Vector2(beta, coefficients.moment_y))
		sweep.roll.append(Vector2(beta, coefficients.moment_z))

	return sweep

#rolling an aircraft that holds a fixed flight path turns the airflow toward its wing tips, so the wings stop
#seeing the same angle of attack and a rolling moment appears. none of that shows up if the air runs straight
#down the fuselage, which is why this sweep is flown at the angle of attack that carries the aircraft's weight.
#only the roll moment comes back: the pitch and yaw moments run several times larger through the same sweep
#and are what the other sweeps are for
static func fly_roll_sweep(airframe : TestAirframe, speed : float, density : float, pressure : float,
		points : int, trim : float, reference : TestAirframe.ReferenceDimensions) -> RollSweep:
	var sweep := RollSweep.new()

	for sample : int in points:
		var roll : float = remap(sample, 0, points - 1, -ROLL_SWEEP_LIMIT, ROLL_SWEEP_LIMIT)
		var placement := Basis(Vector3.RIGHT, deg_to_rad(trim)) * Basis(Vector3.BACK, deg_to_rad(roll))
		var coefficients := airframe.coefficients(Transform3D(placement, Vector3.ZERO), speed, density, pressure, reference)
		if coefficients == null: break

		sweep.moment.append(Vector2(roll, coefficients.moment_z))

	return sweep

#the angle of attack that holds the aircraft up at the test speed, read back off the lift curve the alpha sweep
#built. the reverse flow half of the sweep is not a trim condition
static func trim_alpha(airframe : TestAirframe, alpha : AlphaSweep, speed : float, density : float,
		reference : TestAirframe.ReferenceDimensions) -> float:
	if not airframe.body: return 0.0

	var dynamic_pressure := 0.5 * density * speed * speed
	if dynamic_pressure <= 0.0 or reference.area <= 0.0: return 0.0

	var required_lift : float = airframe.body.mass * GRAVITY / (dynamic_pressure * reference.area)
	var alphas := alpha.alpha_samples
	var lifts := alpha.lift_samples

	var highest_lift := -INF
	var alpha_at_highest_lift := 0.0
	for sample : int in alphas.size() - 1:
		#the reverse flow half of the sweep is not a trim condition
		if alphas[sample] < -15.0 or alphas[sample] > 30.0: continue

		if lifts[sample] > highest_lift:
			highest_lift = lifts[sample]
			alpha_at_highest_lift = alphas[sample]

		#the lift curve climbs through the weight it has to carry somewhere before the stall
		if lifts[sample + 1] <= lifts[sample]: continue
		if lifts[sample] <= required_lift and lifts[sample + 1] > required_lift:
			var along : float = (required_lift - lifts[sample]) / (lifts[sample + 1] - lifts[sample])
			return lerpf(alphas[sample], alphas[sample + 1], along)

	#nothing holds the aircraft up at this speed, so the sweep gets the angle that holds the most it can
	return alpha_at_highest_lift

#the lift/drag ratio across the sweep, remapped to 0..1 so it can use the whole height of a coefficient graph
#instead of the coefficient scale
static func ratio_curve(alpha_samples : PackedFloat64Array, lift_samples : PackedFloat64Array, drag_samples : PackedFloat64Array) -> PackedVector2Array:
	var ratios := PackedFloat64Array()
	var highest_ratio := -INF
	var lowest_ratio := INF
	for sample : int in lift_samples.size():
		var ratio := 0.0
		if not is_zero_approx(drag_samples[sample]):
			ratio = lift_samples[sample] / drag_samples[sample]

		ratios.append(ratio)
		highest_ratio = maxf(highest_ratio, ratio)
		lowest_ratio = minf(lowest_ratio, ratio)

	var ratio_span : float = highest_ratio - lowest_ratio
	if is_zero_approx(ratio_span): return PackedVector2Array()

	var curve := PackedVector2Array()
	for sample : int in ratios.size():
		curve.append(Vector2(alpha_samples[sample], (ratios[sample] - lowest_ratio) / ratio_span))
	return curve

#the numbers the metrics panel is read off
static func measure_metrics(airframe : TestAirframe, alpha : AlphaSweep, speed : float, density : float,
		reference : TestAirframe.ReferenceDimensions) -> StaticMetrics:
	var metrics := StaticMetrics.new()
	metrics.dynamic_pressure = 0.5 * density * speed * speed

	var alpha_samples := alpha.alpha_samples
	if alpha_samples.is_empty(): return metrics
	var lift_samples := alpha.lift_samples
	var drag_samples := alpha.drag_samples
	var pitch_samples := alpha.pitch_samples

	var highest_lift := -INF
	var alpha_at_highest_lift := 0.0
	var highest_ratio := -INF
	var alpha_at_highest_ratio := 0.0
	var lift_at_highest_ratio := 0.0
	for sample : int in alpha_samples.size():
		#stall only makes sense in forward flight, the reverse flow part of the sweep would win otherwise
		if alpha_samples[sample] > -30.0 and alpha_samples[sample] < 45.0 and lift_samples[sample] > highest_lift:
			highest_lift = lift_samples[sample]
			alpha_at_highest_lift = alpha_samples[sample]

		if drag_samples[sample] > 0.0:
			var ratio : float = lift_samples[sample] / drag_samples[sample]
			if ratio > highest_ratio:
				highest_ratio = ratio
				alpha_at_highest_ratio = alpha_samples[sample]
				lift_at_highest_ratio = lift_samples[sample]

	#a coarse sweep can miss both windows entirely, which leaves the fields they would have filled without a number
	if not is_inf(highest_lift):
		metrics.lift_max = highest_lift
		metrics.lift_max_alpha = alpha_at_highest_lift
	if not is_inf(highest_ratio):
		metrics.ratio = highest_ratio
		metrics.ratio_alpha = alpha_at_highest_ratio

	if highest_ratio > 0.0 and lift_at_highest_ratio > 0.0:
		var aircraft_weight : float = airframe.body.mass * GRAVITY
		metrics.glide_speed = sqrt(2.0 * aircraft_weight / (density * reference.area * lift_at_highest_ratio))
		metrics.sink_rate = metrics.glide_speed / highest_ratio

	#static margin from the slope of Cm against CL over the linear part of the lift curve
	var sum_lift := 0.0
	var sum_pitch := 0.0
	var sum_lift_pitch := 0.0
	var sum_lift_squared := 0.0
	var sample_count := 0
	for sample : int in alpha_samples.size():
		if alpha_samples[sample] < -4.0 or alpha_samples[sample] > 12.0: continue
		if lift_samples[sample] < 0.0 or lift_samples[sample] > 0.8: continue

		sum_lift += lift_samples[sample]
		sum_pitch += pitch_samples[sample]
		sum_lift_pitch += lift_samples[sample] * pitch_samples[sample]
		sum_lift_squared += lift_samples[sample] * lift_samples[sample]
		sample_count += 1

	if sample_count > 2:
		var denominator : float = sample_count * sum_lift_squared - sum_lift * sum_lift
		if not is_zero_approx(denominator):
			metrics.stiffness = (sample_count * sum_lift_pitch - sum_lift * sum_pitch) / denominator
			metrics.margin = -metrics.stiffness * 100.0

	return metrics


#level flight

#the power a level flight at one speed has left over: the angle of attack is the one carrying the weight, and
#what the engine gives above the drag of flying there is what is left
static func level_power(airframe : TestAirframe, speed : float, density : float, pressure : float, weight : float) -> float:
	var lowest := airframe.level_reading(TURN_ALPHA_FLOOR, speed, density, pressure, weight)
	var highest := airframe.level_reading(TURN_ALPHA_LIMIT, speed, density, pressure, weight)
	if is_nan(lowest.x) or is_nan(highest.x): return NAN

	#an aircraft that cannot carry its weight at the limit cannot fly here at all, and one that carries it even
	#at the floor is already past the crossing, so neither has one to walk in
	if highest.x < 1.0: return NAN
	if lowest.x >= 1.0: return lowest.y

	return level_power_between(airframe, speed, density, pressure, weight, TURN_ALPHA_FLOOR, lowest.x, TURN_ALPHA_LIMIT, highest.x)

#the power left over at the angle that carries the aircraft's weight, walked in between two angles whose loads
#bracket one g. the guess is interpolated from the two loads, and the next one from the result of that, so the
#answer is the crossing itself rather than the sample or the chord nearest to it, and it does not move when the
#grid of samples does
static func level_power_between(airframe : TestAirframe, speed : float, density : float, pressure : float,
		weight : float, low : float, low_load : float, high : float, high_load : float) -> float:
	for step : int in TRIM_STEPS:
		if is_zero_approx(high_load - low_load): break

		var alpha : float = lerpf(low, high, clampf((1.0 - low_load) / (high_load - low_load), 0.0, 1.0))
		var reading := airframe.level_reading(alpha, speed, density, pressure, weight)
		if is_nan(reading.x): return NAN
		if absf(reading.x - 1.0) <= TRIM_LOAD_TOLERANCE: return reading.y

		if reading.x < 1.0:
			low = alpha
			low_load = reading.x
		else:
			high = alpha
			high_load = reading.x

	return airframe.level_reading((low + high) * 0.5, speed, density, pressure, weight).y

#where the power left over runs out, between a speed that still has some and one that has none. the guess is
#interpolated from the two powers and the next one from the result, so the crossing is walked in rather than
#halved: a few flights instead of eight, and the answer is the crossing rather than somewhere inside the last
#bracket
static func power_crossing_speed(airframe : TestAirframe, holding : float, holding_power : float, spent : float,
		spent_power : float, density : float, pressure : float, weight : float) -> float:
	for step : int in POWER_STEPS:
		if is_equal_approx(holding_power, spent_power): break

		var speed : float = lerpf(holding, spent, clampf(holding_power / (holding_power - spent_power), 0.0, 1.0))
		var power : float = level_power(airframe, speed, density, pressure, weight)
		if is_nan(power): return speed
		if absf(power) <= POWER_TOLERANCE: return speed

		if power > 0.0:
			holding = speed
			holding_power = power
		else:
			spent = speed
			spent_power = power

	return (holding + spent) * 0.5

#the fastest level flight one altitude allows: the speed where the power left over in level flight runs out
static func level_speed(airframe : TestAirframe, density : float, pressure : float, sound_speed : float, weight : float) -> float:
	#an aircraft still gaining energy at the top of the sweep is faster than the sweep can tell, so no number is
	#reported rather than one the sweep chose. it is asked first, because those altitudes would otherwise pay
	#for the whole scan to find nothing
	if level_power(airframe, ENVELOPE_MACH_LIMIT * sound_speed, density, pressure, weight) >= 0.0: return NAN

	var holding := NAN
	var holding_power := NAN
	var spent := NAN
	var spent_power := NAN
	var fastest : float = ENVELOPE_MACH_LIMIT * sound_speed

	for index : int in ENVELOPE_SPEED_STEPS:
		var speed : float = remap(index, 0, ENVELOPE_SPEED_STEPS - 1, ENVELOPE_SPEED_FLOOR, fastest)
		var power : float = level_power(airframe, speed, density, pressure, weight)
		if is_nan(power): continue

		if power >= 0.0:
			holding = speed
			holding_power = power
			continue

		#too slow to hold level flight yet, so this is not the crossing the envelope is read at: the one higher up is
		if is_nan(holding): continue
		spent = speed
		spent_power = power
		break

	if is_nan(holding): return NAN
	#still gaining energy at the top of the sweep: the aircraft is faster than the sweep can tell
	if is_nan(spent): return NAN

	return power_crossing_speed(airframe, holding, holding_power, spent, spent_power, density, pressure, weight)

#the slowest speed the wing still carries the aircraft at, walked in on because there is no lift curve to read
#it off. the walk keeps the lowest speed it has flown as one end of it, so the answer is always a speed the
#aircraft holds level flight at rather than a guess at the boundary
static func carrying_speed(airframe : TestAirframe, density : float, pressure : float, weight : float, ceiling_speed : float) -> float:
	var slow : float = ENVELOPE_SPEED_FLOOR
	var fast : float = maxf(ceiling_speed, ENVELOPE_SPEED_FLOOR * 2.0)
	if is_nan(level_power(airframe, fast, density, pressure, weight)): return NAN
	if is_finite(level_power(airframe, slow, density, pressure, weight)): return slow

	while fast - slow > CARRYING_SPEED_TOLERANCE:
		var middle : float = (slow + fast) * 0.5
		if is_finite(level_power(airframe, middle, density, pressure, weight)): fast = middle
		else: slow = middle

	return fast

#the Mach range the aircraft itself lives in at this altitude: from under the speed its wing first carries it,
#to just over the fastest level flight it has. an airframe whose top speed and excess power are limited is not
#handed the room a fast one is, so its samples land where its curves actually are instead of in air it cannot
#fly in
static func turn_mach_range(airframe : TestAirframe, density : float, pressure : float, sound_speed : float,
		weight : float, fastest := NAN) -> Vector2:
	if is_nan(fastest): fastest = level_speed(airframe, density, pressure, sound_speed, weight)
	var top : float = TURN_MACH_LIMIT
	if not is_nan(fastest):
		top = clampf(fastest * 1.05 / sound_speed, TURN_MACH_START, TURN_MACH_LIMIT)

	#the bottom is the aircraft's own slowest flying speed, which is the speed its wheels leave the ground at:
	#a chart that started at a Mach step of its own choosing would start above the wing for a fast airframe and
	#below it for a slow one
	var slowest := carrying_speed(airframe, density, pressure, weight, 300.0 if is_nan(fastest) else fastest)
	var bottom : float = TURN_MACH_START
	if not is_nan(slowest): bottom = slowest * CARRYING_SPEED_MARGIN / maxf(sound_speed, 0.000001)

	#an aircraft with no level flight left anywhere is still given a chart its size rather than the full width of
	#one. one that can fly but is faster than the sweep goes keeps the full width: the two used to share this
	#fallback, which shrank the whole envelope by a third at the height where the top speed stopped being found
	if is_nan(fastest) and is_nan(slowest):
		top = clampf(TURN_MACH_START * 3.0, TURN_MACH_START, TURN_MACH_LIMIT)

	return Vector2(clampf(bottom, 0.02, top), top)


#the turn sweep

#one Mach of the turn sweep: the load factor and turn rate at every angle of attack it can hold, the excess
#power at each of them, and the crossings the chart reads off them
static func turn_performance_column(airframe : TestAirframe, mach : float, density : float, pressure : float,
		sound_speed : float, weight : float, load_limit : float, alpha_samples : int = TURN_ALPHA_SAMPLES) -> TurnColumn:
	var column := TurnColumn.new()
	column.mach = mach
	column.speed = mach * sound_speed

	var loads := PackedFloat64Array()
	var turn_rates := PackedFloat64Array()
	var powers := PackedFloat64Array()
	var alphas := PackedFloat64Array()
	var level := NAN
	var crossing_load := NAN
	var previous_alpha := NAN
	var previous_load := NAN
	var previous_power := NAN

	for sample : int in alpha_samples:
		var alpha : float = remap(sample, 0, alpha_samples - 1, TURN_ALPHA_FLOOR, TURN_ALPHA_LIMIT)
		var force := airframe.force_on_level_attitude(alpha, column.speed, density, pressure)
		var load : float = force.x / weight
		var power : float = column.speed * force.y / weight

		#the straight and level sample comes first in every column: it is the bottom of the chart, a turn of no
		#load factor, and the excess power left over there is what lets an excess power contour run down to the
		#axis and read the top speed off it
		if is_nan(level) and is_finite(load) and load >= 1.0:
			#the samples either side of the crossing bracket it, and the angle that carries the weight is walked
			#in from them. a crossing below the first sample, which is where a fast column's is, is walked in
			#from the floor instead
			if is_nan(previous_alpha) or is_nan(previous_load):
				var floor_load : float = airframe.level_reading(TURN_ALPHA_FLOOR, column.speed, density, pressure, weight).x
				level = level_power_between(airframe, column.speed, density, pressure, weight, TURN_ALPHA_FLOOR, floor_load, alpha, load)
			else:
				level = level_power_between(airframe, column.speed, density, pressure, weight, previous_alpha, previous_load, alpha, load)

			loads.append(1.0)
			turn_rates.append(0.0)
			powers.append(level)
			alphas.append(alpha)

		#the angle the excess power runs out at is walked in from the samples either side of it, once for the
		#column. reading it off the samples alone stepped with their spacing, which showed as a wave along the
		#altitude charts because every column stepped at a different point of it
		if is_nan(crossing_load) and is_finite(power) and power < 0.0 and is_finite(previous_power) and previous_power >= 0.0:
			crossing_load = power_crossing_load(airframe, column.speed, density, pressure, weight, previous_alpha, previous_power, alpha, power)

		previous_alpha = alpha
		previous_load = load
		previous_power = power

		#a turn needs the wing to carry more than the aircraft weighs, so a sample under that is no turn at all,
		#and a sample the model could not work out is left out rather than carried into the chart
		if load < 1.0 or not is_finite(load): continue

		loads.append(load)
		turn_rates.append(turn_rate(load, column.speed))
		powers.append(power)
		alphas.append(alpha)

	#the column is stopped at the angle of attack that holds the most load factor. past the stall the wing holds
	#less and less, so a contour read off that falling side sits at a lower load factor than one read off the
	#rising side, which is how the contours for two different excess powers came to cross each other
	if not loads.is_empty():
		var peak := 0
		for index : int in loads.size():
			if loads[index] > loads[peak]: peak = index

		column.held_load = loads[peak]

		#the top of the load curve is walked in between the angles either side of the highest sample rather than
		#read off a curve through the three samples: that fit sits below the true peak by an amount that depends
		#on where the angle grid happened to fall
		if peak > 0 and peak + 1 < alphas.size():
			column.held_load = maxf(column.held_load, load_peak_between(airframe, column.speed, density, pressure, weight, alphas[peak - 1], alphas[peak + 1]))

		loads.resize(peak + 1)
		turn_rates.resize(peak + 1)
		powers.resize(peak + 1)
		alphas.resize(peak + 1)

	column.loads = loads
	column.turn_rates = turn_rates
	column.powers = powers
	column.limit_load = minf(column.held_load, load_limit)
	column.level_power = level
	#the load factor the excess power runs out at, capped by what the wing and the limit allow
	column.sustained = minf(crossing_load, minf(column.held_load, load_limit)) if not is_nan(crossing_load) else minf(column.held_load, load_limit)
	return column

#the top of a hump bracketed by two positions: golden section on whatever `read` returns, giving the highest reading
#it saw and where the bracket closed
static func peak_between(low : float, high : float, read : Callable, steps : int) -> Vector2:
	var left := lerpf(low, high, 0.382)
	var right := lerpf(low, high, 0.618)
	var left_reading : float = read.call(left)
	var right_reading : float = read.call(right)
	var best := maxf(left_reading, right_reading)

	for step : int in steps:
		if left_reading >= right_reading:
			high = right
			right = left
			right_reading = left_reading
			left = lerpf(low, high, 0.382)
			left_reading = read.call(left)
			best = maxf(best, left_reading)
		else:
			low = left
			left = right
			left_reading = right_reading
			right = lerpf(low, high, 0.618)
			right_reading = read.call(right)
			best = maxf(best, right_reading)

	return Vector2(best, (low + high) * 0.5)

#the top of the load curve, walked in between two angles either side of the highest sampled one: the load rises
#to the stall and falls away past it, so the walk finds the top of that hump rather than the highest sample on it
static func load_peak_between(airframe : TestAirframe, speed : float, density : float, pressure : float,
		weight : float, low_alpha : float, high_alpha : float) -> float:
	var read := func(alpha : float) -> float: return airframe.level_reading(alpha, speed, density, pressure, weight).x
	return peak_between(low_alpha, high_alpha, read, LIFT_PEAK_STEPS).x

#the load factor the excess power runs out at, walked in between two angles whose powers bracket nothing
static func power_crossing_load(airframe : TestAirframe, speed : float, density : float, pressure : float,
		weight : float, low_alpha : float, low_power : float, high_alpha : float, high_power : float) -> float:
	var load := NAN

	for step : int in TRIM_STEPS:
		if is_equal_approx(low_power, high_power): break

		var alpha : float = lerpf(low_alpha, high_alpha, clampf(low_power / (low_power - high_power), 0.0, 1.0))
		var reading := airframe.level_reading(alpha, speed, density, pressure, weight)
		if is_nan(reading.x): break
		if absf(reading.y) <= POWER_TOLERANCE:
			return reading.x

		load = reading.x
		if reading.y > 0.0:
			low_alpha = alpha
			low_power = reading.y
		else:
			high_alpha = alpha
			high_power = reading.y

	return load


#the metrics read from the columns of a sweep

#the corner, the sustained turn and the tightest circle the columns describe
static func turn_metrics(airframe : TestAirframe, columns : Array[TurnColumn], density : float, pressure : float,
		sound_speed : float, weight : float, load_limit : float) -> TurnMetrics:
	var metrics := TurnMetrics.new()
	metrics.corner = corner_point(columns, load_limit)
	metrics.sustained = sustained_point(airframe, columns, density, pressure, sound_speed, weight, load_limit)
	metrics.tightest = tightest_point(columns)
	return metrics

#the corner: the turn rate the aircraft peaks at, which is where the wing's lift limit meets the load limit. on
#an airframe the load limit never binds it is the speed the wing holds the most at instead. the crossing is
#solved between the two columns either side of it rather than read off whichever column fell nearest, which is
#what made this number wander by a percent or two with the sample count
static func corner_point(columns : Array[TurnColumn], load_limit : float) -> TurnPoint:
	if columns.is_empty(): return no_turn()

	for index : int in columns.size():
		var column := columns[index]
		if column.held_load < load_limit: continue

		if index == 0:
			var corner := TurnPoint.new()
			corner.mach = column.mach
			corner.speed = column.speed
			corner.load = load_limit
			corner.rate = turn_rate(load_limit, column.speed)
			return corner

		var previous := columns[index - 1]
		var holding : float = column.held_load - previous.held_load
		var along : float = 0.0 if is_zero_approx(holding) else clampf((load_limit - previous.held_load) / holding, 0.0, 1.0)
		var speed : float = lerpf(previous.speed, column.speed, along)

		var corner := TurnPoint.new()
		corner.mach = lerpf(previous.mach, column.mach, along)
		corner.speed = speed
		corner.load = load_limit
		corner.rate = turn_rate(load_limit, speed)
		return corner

	return stall_corner(columns)

#the corner of an airframe the load limit never binds: the speed its wing holds the most at, read off a curve
#through the three columns around the best of them
static func stall_corner(columns : Array[TurnColumn]) -> TurnPoint:
	var held_loads := PackedFloat64Array()
	var best := 0
	for index : int in columns.size():
		held_loads.append(columns[index].held_load)
		if held_loads[index] > held_loads[best]: best = index

	var peak := refined_extreme(columns, held_loads, best, false)
	var speed : float = speed_at_mach(columns[best], peak.x)

	var point := TurnPoint.new()
	point.mach = peak.x
	point.speed = speed
	point.load = peak.y
	point.rate = turn_rate(peak.y, speed)
	return point

#the sustained turn is the best of what the aircraft can hold without losing energy, which is the highest point
#of the zero excess power line
static func sustained_point(airframe : TestAirframe, columns : Array[TurnColumn], density : float, pressure : float,
		sound_speed : float, weight : float, load_limit : float) -> TurnPoint:
	if columns.is_empty(): return no_turn()

	var rates := PackedFloat64Array()
	var best := -1
	for index : int in columns.size():
		var rate : float = turn_rate(columns[index].sustained, columns[index].speed)
		rates.append(rate)
		if is_nan(rate): continue
		if best < 0 or rate > rates[best]: best = index

	if best < 0: return no_turn()

	#the corner is the tightest turn the wing can hold the limit at, and it is solved rather than sampled, so it
	#is the sustained turn whenever the aircraft can power the limit there. that is answered by flying the
	#corner itself: the columns either side of it cannot say, because a column that holds the limit reports the
	#limit however thin its power margin is, so interpolating them made the answer hop between the corner and
	#the sampled peak as the ladder moved
	var corner := corner_point(columns, load_limit)
	if not is_nan(corner.mach):
		var at_corner := turn_performance_column(airframe, corner.mach, density, pressure, sound_speed, weight, load_limit)
		if at_corner.sustained >= load_limit - 0.0001: return corner

	#nothing holds the limit without spending energy here, so the best of what the aircraft can hold is walked
	#in around the best column rather than read off a curve through three samples: the top of this curve is flat
	#enough that which sample the fit lands on decides the answer, and with altitude that reads as a wave
	var low : float = columns[maxi(best - 1, 0)].mach
	var high : float = columns[mini(best + 1, columns.size() - 1)].mach
	var read := func(at : float) -> float: return sustained_reading_at(airframe, at, density, pressure, sound_speed, weight, load_limit).x
	var mach : float = peak_between(low, high, read, SUSTAINED_SEARCH_STEPS).y
	var reading := sustained_reading_at(airframe, mach, density, pressure, sound_speed, weight, load_limit)

	#the top of the curve is read off a parabola through three speeds a fixed distance apart rather than through
	#the samples: a stencil anchored to the samples changes shape as the sampled grid slides with the altitude,
	#and that is what showed as a wave
	var nearer := sustained_reading_at(airframe, mach - SUSTAINED_PEAK_REACH, density, pressure, sound_speed, weight, load_limit)
	var further := sustained_reading_at(airframe, mach + SUSTAINED_PEAK_REACH, density, pressure, sound_speed, weight, load_limit)
	var rate : float = refined_peak_load(nearer.x, reading.x, further.x)

	var point := TurnPoint.new()
	point.mach = mach
	point.speed = mach * sound_speed
	point.load = reading.y
	point.rate = rate
	return point

#the sustained turn rate and the load factor it holds at one Mach, flown where it is asked rather than read off
#the nearest column
static func sustained_reading_at(airframe : TestAirframe, mach : float, density : float, pressure : float,
		sound_speed : float, weight : float, load_limit : float) -> Vector2:
	var column := turn_performance_column(airframe, mach, density, pressure, sound_speed, weight, load_limit)
	return Vector2(turn_rate(column.sustained, column.speed), column.sustained)

#the tightest circle the aircraft can fly, and the speed it can fly it at, read off a curve through the three
#columns around the tightest of them
static func tightest_point(columns : Array[TurnColumn]) -> TurnPoint:
	if columns.is_empty(): return no_turn()

	var radii := PackedFloat64Array()
	var best := -1
	for index : int in columns.size():
		var meters : float = turn_radius(columns[index].limit_load, columns[index].speed)
		radii.append(meters)
		if is_nan(meters): continue
		if best < 0 or meters < radii[best]: best = index

	if best < 0: return no_turn()

	var column := columns[best]
	var valley := refined_extreme(columns, radii, best, true)
	var speed : float = speed_at_mach(column, valley.x)

	var point := TurnPoint.new()
	point.meters = valley.y
	point.mach = valley.x
	point.speed = speed
	point.rate = limit_rate_at(columns, valley.x)
	return point

#the turn rate the aircraft can hold its most at, at a Mach between two columns, interpolated along the segment
#the chart draws between them. a mark placed at a solved speed then sits on the line it belongs on: reading it
#off the nearest sampled column put it a shade below the lift limit it was meant to sit on
static func limit_rate_at(columns : Array[TurnColumn], mach : float) -> float:
	var previous : TurnColumn = null
	for column : TurnColumn in columns:
		if column.mach >= mach:
			if previous == null: return turn_rate(column.limit_load, column.speed)

			var along : float = straddle_fraction(previous.mach - mach, column.mach - mach)
			return lerpf(turn_rate(previous.limit_load, previous.speed), turn_rate(column.limit_load, column.speed), along)
		previous = column

	return turn_rate(previous.limit_load, previous.speed) if previous != null else NAN

#what a turn reads as when nothing in the sweep reaches one
static func no_turn() -> TurnPoint:
	return TurnPoint.new()


#arithmetic

#the moments a sweep reports turned into the angular acceleration each one would produce, so the same reading
#means the same thing on every aircraft instead of running to millions of newton meters on the heavy ones
static func angular_acceleration(moments : PackedVector2Array, inertia : float) -> PackedVector2Array:
	var accelerated := PackedVector2Array()
	for moment : Vector2 in moments:
		accelerated.append(Vector2(moment.x, moment.y / inertia))
	return accelerated

#the turn rate a level turn at this load factor comes to at this speed, in degrees per second
static func turn_rate(load : float, speed : float) -> float:
	if load <= 1.0 or speed <= 0.0: return 0.0
	return rad_to_deg(GRAVITY * sqrt(load * load - 1.0) / speed)

#the radius a level turn at this load factor comes to at this speed, in meters
static func turn_radius(load : float, speed : float) -> float:
	if load <= 1.0 or speed <= 0.0: return NAN
	return speed * speed / (GRAVITY * sqrt(load * load - 1.0))

#a speed at another Mach of the same air, which is what a column at this one says the speed there is
static func speed_at_mach(column : TurnColumn, mach : float) -> float:
	return column.speed * mach / maxf(column.mach, 0.000001)

#the value at a target on one of the sweep's columns, interpolated between the two samples either side of it, or
#NAN when the column never reaches the target
static func interpolate_column(samples : PackedFloat64Array, values : PackedFloat64Array, target : float) -> float:
	for index : int in samples.size() - 1:
		var low := samples[index]
		var high := samples[index + 1]
		if target < minf(low, high) or target > maxf(low, high): continue
		if is_equal_approx(low, high): continue
		return lerpf(values[index], values[index + 1], (target - low) / (high - low))

	return NAN

#how far between two samples a value passes from one side of zero to the other, as the share of the way from
#the first to the second
static func straddle_fraction(before : float, after : float) -> float:
	if is_zero_approx(before - after): return 0.0

	return clampf(before / (before - after), 0.0, 1.0)

#the turning point of the curve through three samples, as a position between them and the value there. the
#columns either side of the one being refined are not evenly spaced, so the curve is fitted through the three
#points as they sit
static func parabola_turning_point(before : Vector2, middle : Vector2, after : Vector2) -> Vector2:
	#the fit needs three points in order: anything else is a sweep the caller has not sorted
	if not (before.x < middle.x and middle.x < after.x): return middle

	var span : float = after.x - before.x
	if is_zero_approx(span): return middle

	var first_slope : float = (middle.y - before.y) / maxf(middle.x - before.x, 0.000001)
	var second_slope : float = (after.y - middle.y) / maxf(after.x - middle.x, 0.000001)
	var curvature : float = (second_slope - first_slope) / span
	if is_zero_approx(curvature): return middle

	var mach : float = clampf((before.x + middle.x) * 0.5 - first_slope / (2.0 * curvature), before.x, after.x)
	var along : float = mach - middle.x

	return Vector2(mach, middle.y + first_slope * along + curvature * along * (mach - before.x))

#the peak or the valley of the curve through the samples around one of them, as the position between them and
#the value there. a sample with one beside it the sweep could not work out is left as it is
static func refined_extreme(columns : Array[TurnColumn], values : PackedFloat64Array, best : int, smallest : bool) -> Vector2:
	var value : float = values[best]
	if best == 0 or best + 1 >= columns.size(): return Vector2(columns[best].mach, value)
	if not is_finite(values[best - 1]) or not is_finite(values[best + 1]): return Vector2(columns[best].mach, value)

	var turned := parabola_turning_point(
		Vector2(columns[best - 1].mach, values[best - 1]),
		Vector2(columns[best].mach, value),
		Vector2(columns[best + 1].mach, values[best + 1]))

	return Vector2(turned.x, minf(value, turned.y) if smallest else maxf(value, turned.y))

#the top of a sampled curve, read off the three samples around it: the peak of a curve through them sits above
#the highest sample unless that sample happened to land on top of it
static func refined_peak_load(before : float, at : float, after : float) -> float:
	var curvature := 2.0 * at - before - after
	if curvature <= 0.0: return at

	var rise := (after - before) * (after - before) / (8.0 * curvature)

	#a peak can rise no further above its sample than the drop to the lower of the two beside it
	return at + minf(rise, at - minf(before, after))

#a step rounded up to 1, 2 or 5 times a power of ten, so numbers built from it read as round figures
static func nice_step(raw_step : float) -> float:
	if raw_step <= 0.0: return 1.0

	var magnitude := pow(10.0, floorf(log(raw_step) / log(10.0)))
	for tidiness : float in [1.0, 2.0, 5.0, 10.0]:
		if raw_step / magnitude <= tidiness: return magnitude * tidiness

	return magnitude * 10.0
