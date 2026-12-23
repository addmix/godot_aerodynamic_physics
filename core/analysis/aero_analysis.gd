@tool
class_name AeroAnalysis
##The physics every test and tool asks of an aircraft, as static functions: the load its wing carries at a
##speed, the attitudes and commands it trims at, the power its level flight has left over, and the envelope
##those answers span. Anything that needs one — a wind tunnel chart, the dock, a tool button on a flight
##assist — calls it here instead of owning a copy of the arithmetic. The tests themselves live with their
##charts in the wind tunnel.
##
##The aircraft comes in as a TestAirframe and the air it is flown in comes in as numbers. For an aircraft read
##off the scene, TestAirframe.of() builds the one these take. Nothing here opens the throttle: a caller that
##wants thrust in an answer holds it open first.

#the acceleration of gravity, in meters a second squared
const GRAVITY := 9.81
#the angles of attack a load is looked for between, in degrees
const ALPHA_FLOOR := -10.0
const ALPHA_LIMIT := 30.0
#how many samples the coarse load sweep takes, and how many golden section steps refine the peak it finds
const LOAD_SAMPLES := 12
const LIFT_PEAK_STEPS := 2
#how many steps a trim is walked in, and how far off the load it is aiming at is close enough
const TRIM_STEPS := 4
const TRIM_LOAD_TOLERANCE := 0.002
#how close the speed the wing first holds the load limit at is walked in before it is good enough, in meters a second
const CORNER_TOLERANCE := 0.25
#how many times a power crossing is walked in, and how close to nothing the power has to come before it is taken
const POWER_STEPS := 4
const POWER_TOLERANCE := 0.02
#how close the slowest flying speed is walked in before it is good enough, in meters a second
const CARRYING_SPEED_TOLERANCE := 0.5
#the envelope is searched by speed from below anything that flies to well past the speed of sound: a slow
#airframe runs out of speed below the first Mach step, and a fast one keeps going above the last
const ENVELOPE_SPEED_FLOOR := 20.0
const ENVELOPE_SPEED_STEPS := 24
const ENVELOPE_MACH_LIMIT := 3.0

#the curves a flight assist is fitted from
#the fraction of the wing's own line a written ceiling curve is drawn at, so the limiter asks for nothing the
#airframe cannot hold
const CEILING_MARGIN := 0.9
#the pressures the trim is fitted over, in pascals: from the slowest the trim still carries level flight at
#up to the range an aircraft of this kind flies in
const TRIM_PRESSURE_FLOOR := 100.0
const TRIM_PRESSURE_CEILING := 200000.0
#how many steps the slowest useful trim pressure is walked in, and how many the highest reachable pull is
const TRIM_PRESSURE_STEPS := 12
const TRIM_PEAK_STEPS := 12
const TRIM_COMMAND_STEPS := 16
#the load the trim is fitted up to above level flight, in g, and the command magnitude it stops being useful beyond
const TRIM_LOAD_SPAN := 1.0
const TRIM_COMMAND_LIMIT := 1.0

#what a limit curve is written from: the one coefficient of the wing's own load line and the range it was
#measured over, rather than every sample of it
class LoadFit:
	var k := 0.0
	var slowest := 0.0
	var fastest := 0.0

#the searches

#the attitude an angle of attack of this many degrees flies at, which is all a force reading needs of a transform
static func attitude(degrees : float) -> Transform3D:
	return Transform3D(Basis(Vector3.RIGHT, deg_to_rad(degrees)), Vector3.ZERO)

#the top of a hump bracketed by two positions: golden section on whatever `read` returns, giving the highest
#reading it saw and where the bracket closed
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

#the load the wing carries

#the top of the load curve, walked in between two angles either side of the highest sampled one: the load rises
#to the stall and falls away past it, so the walk finds the top of that hump rather than the highest sample on it
static func load_peak_between(airframe : TestAirframe, speed : float, density : float, pressure : float,
		weight : float, low_alpha : float, high_alpha : float) -> float:
	var read := func(alpha : float) -> float: return airframe.level_reading(alpha, speed, density, pressure, weight).x
	return peak_between(low_alpha, high_alpha, read, LIFT_PEAK_STEPS).x

#the most load factor the wing can hold at one speed in this air: the peak normal force of an angle of attack
#sweep over the aircraft's weight, walked in between samples so the answer does not step with their spacing
static func load_at(airframe : TestAirframe, speed : float, density : float, pressure : float) -> float:
	if not airframe.body or speed <= 0.0: return 0.0

	var weight : float = airframe.body.mass * GRAVITY
	if weight <= 0.0: return 0.0

	var gap : float = (ALPHA_LIMIT - ALPHA_FLOOR) / float(LOAD_SAMPLES - 1)
	var best := 0.0
	var best_alpha : float = ALPHA_FLOOR
	for sample : int in LOAD_SAMPLES:
		var alpha : float = lerpf(ALPHA_FLOOR, ALPHA_LIMIT, sample / float(LOAD_SAMPLES - 1))
		var load : float = airframe.force_on_level_attitude(alpha, speed, density, pressure).x / weight
		if load > best:
			best = load
			best_alpha = alpha

	return maxf(best, load_peak_between(airframe, speed, density, pressure, weight,
		maxf(best_alpha - gap, ALPHA_FLOOR), minf(best_alpha + gap, ALPHA_LIMIT)))

#the speed the wing first holds the limit at in this air, walked in on: below it the airframe is what stops the
#pull, so nothing above it needs another sample of the same flat line
static func load_corner(airframe : TestAirframe, fastest : float, limit : float, density : float, pressure : float) -> float:
	if not airframe.body or fastest <= 0.0 or limit <= 0.0: return NAN

	var slowest : float = fastest * 0.15
	if load_at(airframe, slowest, density, pressure) >= limit: return slowest
	if load_at(airframe, fastest, density, pressure) < limit: return NAN

	var low := slowest
	var high := fastest
	while high - low > CORNER_TOLERANCE:
		var middle := (low + high) * 0.5
		if load_at(airframe, middle, density, pressure) >= limit: high = middle
		else: low = middle

	return high

#the wing's load against speed in this air, from the bottom of the range up to the corner
static func load_ceiling_samples(airframe : TestAirframe, fastest : float, limit : float, density : float,
		pressure : float, steps : int = 24) -> PackedVector2Array:
	var curve := PackedVector2Array()
	if not airframe.body or fastest <= 0.0: return curve

	var slowest : float = fastest * 0.15
	var corner := load_corner(airframe, fastest, limit, density, pressure)
	var top : float = corner if not is_nan(corner) else fastest
	for index : int in steps:
		var speed : float = lerpf(slowest, top, index / float(steps - 1))
		curve.append(Vector2(speed, load_at(airframe, speed, density, pressure)))

	return curve

#the wing's own load line is a parabola through the origin, n = k V^2, one lift coefficient on one wing at every
#speed. what a limit curve needs from it is that coefficient and the range it was measured over, not every sample
#of it, so a whole line comes down to two points with that slope as their tangent. least squares through the
#origin, so one sample reading a little high or low does not move the whole line
static func load_fit(ceiling : PackedVector2Array, fastest : float) -> LoadFit:
	if ceiling.size() < 2 or is_nan(fastest) or fastest <= 0.0: return null

	var top := 0.0
	var bottom := 0.0
	for point : Vector2 in ceiling:
		top += point.y * point.x * point.x
		bottom += point.x * point.x * point.x * point.x
	if bottom <= 0.0: return null

	var fit := LoadFit.new()
	fit.k = top / bottom
	fit.slowest = ceiling[0].x
	fit.fastest = fastest
	return fit

#the same coefficient of that line, measured at three speeds rather than swept for: three points on the
#parabola say all of it, which is what a curve written from the line alone needs
static func load_line(airframe : TestAirframe) -> float:
	var top := 0.0
	var bottom := 0.0
	for speed : float in [80.0, 140.0, 200.0]:
		var load := load_at(airframe, speed, airframe.density, airframe.pressure)
		if load <= 0.0: continue
		top += load * speed * speed
		bottom += speed * speed * speed * speed

	return top / bottom if bottom > 0.0 else NAN

#the trims

#the angle of attack that carries the aircraft at this speed, in degrees: the attitude a pull starts from, since
#a real one begins trimmed rather than at a level attitude with no angle at all
static func trim_angle(airframe : TestAirframe, speed : float, density : float, pressure : float) -> float:
	var weight : float = airframe.body.mass * GRAVITY
	if weight <= 0.0 or speed <= 0.0: return 0.0

	var low := ALPHA_FLOOR
	var high := ALPHA_LIMIT
	var low_load : float = airframe.level_reading(low, speed, density, pressure, weight).x
	var high_load : float = airframe.level_reading(high, speed, density, pressure, weight).x
	if is_nan(low_load) or is_nan(high_load): return 0.0
	if low_load >= 1.0: return low
	if high_load < 1.0: return high

	for step : int in TRIM_STEPS:
		if is_zero_approx(high_load - low_load): break

		var alpha : float = lerpf(low, high, clampf((1.0 - low_load) / (high_load - low_load), 0.0, 1.0))
		var load : float = airframe.level_reading(alpha, speed, density, pressure, weight).x
		if is_nan(load): return alpha
		if absf(load - 1.0) <= TRIM_LOAD_TOLERANCE: return alpha

		if load < 1.0:
			low = alpha
			low_load = load
		else:
			high = alpha
			high_load = load

	return (low + high) * 0.5

#the pitching moment at an attitude, with the controls wherever the airframe was left
static func pitch_moment_at(airframe : TestAirframe, degrees : float, speed : float, density : float,
		pressure : float) -> float:
	return airframe.force_and_torque_at(attitude(degrees), speed, density, pressure)[1].x

#the attitude a pitch command leaves no pitching moment at, and the load carried there, as (degrees, g)
static func trim_for_command(airframe : TestAirframe, command : float, speed : float, density : float,
		pressure : float) -> Vector2:
	if airframe.control == null or airframe.body == null: return Vector2(NAN, NAN)

	#the surfaces read where they sit on the aircraft, which is worked out as the forces are: without one
	#evaluation first, every surface would be moved from wherever the middle of the aircraft happens to be
	airframe.force_and_torque_at(attitude(0.0), speed, density, pressure)
	airframe.control.set_control_command("pitch", command)
	airframe.settle_controls()

	var low := -25.0
	var high := 35.0
	var low_moment := pitch_moment_at(airframe, low, speed, density, pressure)
	if signf(low_moment) == signf(pitch_moment_at(airframe, high, speed, density, pressure)): return Vector2(NAN, NAN)

	for step : int in 18:
		var middle := (low + high) * 0.5
		if signf(pitch_moment_at(airframe, middle, speed, density, pressure)) == signf(low_moment): low = middle
		else: high = middle

	var degrees := (low + high) * 0.5
	var trimmed := attitude(degrees)
	var force : Vector3 = airframe.force_and_torque_at(trimmed, speed, density, pressure)[0]
	return Vector2(degrees, force.dot(trimmed.basis.y) / (airframe.body.mass * GRAVITY))

#the most load a pitch command can trim the aircraft to at one speed, and the command that reaches it
static func trim_reach(airframe : TestAirframe, speed : float, density : float, pressure : float) -> Vector2:
	var read_load := func(command : float) -> float:
		var load : float = trim_for_command(airframe, command, speed, density, pressure).y
		return load if is_finite(load) else 0.0

	return peak_between(-1.0, 1.0, read_load, TRIM_PEAK_STEPS)

#the command that trims the aircraft carrying a load at a speed: the load rises with the command on the way up to
#the reach, so a bisection between the two ends says where the one asked for sits
static func command_for_load(airframe : TestAirframe, target : float, speed : float, density : float,
		pressure : float, upper : float) -> float:
	var low := -1.0
	var high := upper
	if trim_for_command(airframe, low, speed, density, pressure).y > target: return NAN

	for step : int in TRIM_COMMAND_STEPS:
		var middle := (low + high) * 0.5
		if trim_for_command(airframe, middle, speed, density, pressure).y < target: low = middle
		else: high = middle

	return (low + high) * 0.5

#level flight

#the power a level flight at one speed has left over: the angle of attack is the one carrying the weight, and
#what the engine gives above the drag of flying there is what is left
static func level_power(airframe : TestAirframe, speed : float, density : float, pressure : float, weight : float) -> float:
	var lowest := airframe.level_reading(ALPHA_FLOOR, speed, density, pressure, weight)
	var highest := airframe.level_reading(ALPHA_LIMIT, speed, density, pressure, weight)
	if is_nan(lowest.x) or is_nan(highest.x): return NAN

	#an aircraft that cannot carry its weight at the limit cannot fly here at all, and one that carries it even
	#at the floor is already past the crossing, so neither has one to walk in
	if highest.x < 1.0: return NAN
	if lowest.x >= 1.0: return lowest.y

	return level_power_between(airframe, speed, density, pressure, weight, ALPHA_FLOOR, lowest.x, ALPHA_LIMIT, highest.x)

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

#the curves a flight assist is fitted from

#the ceiling a g limiter reads, from the speed the wing first carries the aircraft to the speed its line passes
#the next whole g above the declared limit. above that the declared limit is the lower of the two and the curve
#has no more to say, so the line comes down to two points with its own slope as their tangent
static func load_ceiling_curve(airframe : TestAirframe, limit : float) -> Curve:
	if airframe == null or airframe.body == null: return null

	var k := load_line(airframe)
	if is_nan(k) or k <= 0.0: return null

	var first := sqrt(1.0 / (CEILING_MARGIN * k))
	var last := sqrt((floorf(limit) + 1.0) / (CEILING_MARGIN * k))
	var slope := 2.0 * k * CEILING_MARGIN

	var curve := Curve.new()
	#the far ends first: a domain or value set while the other end is still the default is clamped against it
	curve.max_domain = last
	curve.min_domain = first
	curve.max_value = k * last * last
	curve.min_value = 0.0
	curve.add_point(Vector2(first, maxf(k * first * first * CEILING_MARGIN, 1.0)), 0.0, slope * first,
		Curve.TANGENT_FREE, Curve.TANGENT_FREE)
	curve.add_point(Vector2(last, maxf(k * last * last * CEILING_MARGIN, 1.0)), slope * last, 0.0,
		Curve.TANGENT_FREE, Curve.TANGENT_FREE)
	curve.bake()
	return curve

#the deflection each g above level flight takes at one pressure: the command to carry two g minus the command
#to carry one. below the speed two g can be trimmed the pull comes down to the most load the trim can hold
static func pitch_trim_at(airframe : TestAirframe, pressure : float, density : float) -> float:
	var speed := sqrt(2.0 * pressure / density)
	var reach := trim_reach(airframe, speed, density, pressure)
	if reach.x <= 1.0: return NAN

	var level := command_for_load(airframe, 1.0, speed, density, pressure, reach.y)
	if is_nan(level): return NAN

	var pull_load := 1.0 + TRIM_LOAD_SPAN
	if reach.x < pull_load: return (reach.y - level) / (reach.x - 1.0)

	var pull := command_for_load(airframe, pull_load, speed, density, pressure, reach.y)
	if is_nan(pull): return NAN
	return (pull - level) / (pull_load - 1.0)

#whether the trim per g at one pressure is something the assist can command
static func trim_is_usable(airframe : TestAirframe, pressure : float, density : float) -> bool:
	var trim := pitch_trim_at(airframe, pressure, density)
	return not is_nan(trim) and absf(trim) <= TRIM_COMMAND_LIMIT

#the slowest pressure the trim curve is fitted down to: where the trim per g reaches full command, since below
#that the command is clamped and the curve has nothing more to say
static func slowest_trim_pressure(airframe : TestAirframe, density : float, ceiling : float) -> float:
	var slow := TRIM_PRESSURE_FLOOR
	var fast := ceiling
	if not trim_is_usable(airframe, fast, density): return NAN
	if trim_is_usable(airframe, slow, density): return slow

	for step : int in TRIM_PRESSURE_STEPS:
		var middle := sqrt(slow * fast)
		if trim_is_usable(airframe, middle, density): fast = middle
		else: slow = middle

	return fast

#the deflection each g above level flight takes against the pressure it is flown at, sampled over the pressures
#an aircraft of this kind flies in. a trim schedule is a pressure's worth of wing and the moment it carries,
#not a speed's. the samples set the curve's tangents, so it follows the shape between them
static func pitch_trim_curve(airframe : TestAirframe, samples : int = 8, max_pressure : float = TRIM_PRESSURE_CEILING) -> Curve:
	if airframe == null or airframe.body == null: return null

	var density : float = airframe.density
	if density <= 0.0 or max_pressure <= TRIM_PRESSURE_FLOOR: return null

	var slowest := slowest_trim_pressure(airframe, density, max_pressure)
	if is_nan(slowest): return null

	var count := maxi(samples, 2)
	var pressures : Array[float] = []
	var trims : Array[float] = []
	for index : int in count:
		var pressure : float = slowest * pow(max_pressure / slowest, index / float(count - 1))
		var trim := pitch_trim_at(airframe, pressure, density)
		if is_nan(trim): continue
		pressures.append(pressure)
		trims.append(trim)
	if pressures.size() < 2: return null

	var curve := Curve.new()
	curve.min_domain = 0.0
	curve.max_domain = pressures[pressures.size() - 1]
	curve.min_value = -TRIM_COMMAND_LIMIT
	curve.max_value = TRIM_COMMAND_LIMIT
	for index : int in pressures.size():
		var before := maxi(index - 1, 0)
		var after := mini(index + 1, pressures.size() - 1)
		var slope := (trims[after] - trims[before]) / (pressures[after] - pressures[before])
		curve.add_point(Vector2(pressures[index], trims[index]), slope, slope, Curve.TANGENT_FREE, Curve.TANGENT_FREE)
	curve.bake()

	return curve
