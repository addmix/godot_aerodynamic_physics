@tool
extends RefCounted
class_name ControlResponse
##Measures how an aircraft answers its controls, so a graph can draw it and a tuner can read it.
##
##The step is stepped by hand from the state the body is handed in, so it needs no physics server and no frames: at each
##step the airframe is asked for its forces and the state is integrated from them. it places nothing and trims nothing, it
##drives the stick and records the answer. the airframe's own answer, the moment a command produces and how far the
##surfaces have come toward it, needs no flight at all.

#one run's samples, every array the same length and one entry per step
class Trace:
	var axis := "pitch"
	var speed := 0.0
	var altitude := 0.0
	var g_limit := 0.0
	var commanded_rate := PackedFloat32Array()
	var achieved_rate := PackedFloat32Array()
	var command := PackedFloat32Array()
	var feed_forward := PackedFloat32Array()
	var proportional := PackedFloat32Array()
	var integral := PackedFloat32Array()
	var derivative := PackedFloat32Array()
	var load := PackedFloat32Array()
	var seconds := 0.0

	#the times the samples were taken at, evenly spaced over the run
	func times() -> PackedFloat32Array:
		var stamps := PackedFloat32Array()
		var step := seconds / maxf(commanded_rate.size(), 1.0)
		for index : int in commanded_rate.size():
			stamps.append(step * index)
		return stamps

	#the command the assist asked for before the g and AoA limiters had their say: the parts added up
	func requested() -> PackedFloat32Array:
		var total := PackedFloat32Array()
		for index : int in command.size():
			total.append(feed_forward[index] + proportional[index] + integral[index] + derivative[index])
		return total

#one surface's deflection through a step, so the time it takes over it can be drawn
class Deflection:
	var surface := ""
	var points := PackedVector2Array()

#what a limit curve is written from: the one coefficient of the wing's own load line and the range it was
#measured over, rather than every sample of it
class LoadFit:
	var k := 0.0
	var slowest := 0.0
	var fastest := 0.0

#the whole tab's measurement: the airframe's own answer to its controls, a step of one axis at the chosen speed,
#once at each pressure across the aircraft's own regime, and the wing's own load line against the limit
class ResponseResult:
	var axis := ""
	var index := 0
	var has_control := false
	var effectiveness : Array[PackedVector2Array] = []
	var deflections : Array[Deflection] = []
	var regime := Vector2(NAN, NAN)
	var load_ceiling := PackedVector2Array()
	var load_fit : LoadFit = null
	var corner_index := 0
	var conditions := PackedVector2Array()
	var chosen : Trace = null
	var traces : Array[Trace] = []

#the axes every aircraft names its control axes by, in the order a moment or a rate names its components
const AXES : Array[String] = ["pitch", "yaw", "roll"]

#how many commands each axis is swept through, from one end of its travel to the other
const EFFECTIVENESS_STEPS := 21

#a step long enough that a surface whose movement is speed limited reaches the deflection it is asked for
const SETTLE_STEP := 10.0

#how far a surface has to be deflected by a step before its response is worth drawing
const MIN_MOVED_DEFLECTION := 0.5

#how close the speed the wing first holds the load limit at has to be walked in before it is good enough, in
#meters a second
const CORNER_TOLERANCE := 0.25

#how long a step is flown for: long enough for a quick rate to peak and settle and for what is left over to show,
#short enough to wait for
const STEP_SECONDS := 5.0

#which component of a vector each axis name means
static func axis_index(axis : String) -> int:
	return maxi(AXES.find(axis.to_lower()), 0)

#the surfaces a control command moves, which are the parts carrying a control config that is enabled. taken from
#the parts the caller gathered, because a worker thread may not search the scene for them
static func actuated_surfaces(influencers : Array[AeroInfluencer3D]) -> Array[AeroInfluencer3D]:
	var surfaces : Array[AeroInfluencer3D] = []
	for influencer : AeroInfluencer3D in influencers:
		if influencer.actuation_config and influencer.actuation_config.enable_control: surfaces.append(influencer)

	return surfaces

#every control axis held at nothing, so the command of one is never read on top of another
static func neutral_commands(component : AeroControlComponent) -> void:
	for config : AeroControlConfigAxis in component.control_config.axis_configs:
		config.command = 0.0

#the angular acceleration a command of this axis asks of the airframe about every axis, held level in this air: the component of
#the axis asked for is its effectiveness, and the other two are what the control drags along with it. the command is set straight
#on the surfaces, so the flight assist is not in the way of what the airframe itself answers with
static func effectiveness(body : AeroBody3D, component : AeroControlComponent, surfaces : Array[AeroInfluencer3D], axis : String, speed : float, altitude : float, inertia : Vector3) -> Array[PackedVector2Array]:
	var curves : Array[PackedVector2Array] = [PackedVector2Array(), PackedVector2Array(), PackedVector2Array()]
	if component == null: return curves

	axis = axis.to_lower()
	var attitude := Transform3D(Basis.IDENTITY, Vector3(0, altitude, 0))
	var velocity := Vector3(0, 0, -speed)

	#a surface reads where it sits on the aircraft, which is worked out as the forces are: without one evaluation first, the very
	#first command would find every surface at the middle of the aircraft and move none of them
	body.calculate_forces_manual(attitude, velocity, Vector3.ZERO, altitude)

	for step : int in EFFECTIVENESS_STEPS:
		var command : float = lerpf(-1.0, 1.0, step / float(EFFECTIVENESS_STEPS - 1))
		neutral_commands(component)
		component.set_control_command(axis, command)

		#the surfaces are driven to the deflection the command holds them at before the forces are read, so a surface whose
		#movement is speed limited does not read as a weak one
		for influencer : AeroInfluencer3D in surfaces: influencer.actuation_config.update(influencer, SETTLE_STEP)

		var reading := body.calculate_forces_manual(attitude, velocity, Vector3.ZERO, altitude)
		for component_index : int in 3:
			curves[component_index].append(Vector2(command, reading[1][component_index] / inertia[component_index]))

	neutral_commands(component)
	return curves

#the PID the assist steers one axis with
static func axis_pid(assist : FlightAssist, index : int) -> aero_PID:
	match index:
		1: return assist.yaw_assist_pid
		2: return assist.roll_assist_pid
	return assist.pitch_assist_pid

#steps one axis through `seconds` at a speed and an altitude and records the answer. the state is stepped by hand from the one
#the body is handed in: no physics server and no frames, so the run costs its calculation time rather than its flight time. the body
#is held at its trim attitude for that speed, and the rotation a step would take is turned into the airflow instead, so the wings
#meet the air at the angle they would have while the g limiter sees one attitude. the inertia comes in with the call, because
#asking the body for it off the main thread waits on the physics server for about a second a call
static func simulate_step_response(body : AeroBody3D, component : AeroControlComponent, axis : String, seconds : float, speed : float, altitude : float, inertia : Vector3, pitch : float = 0.0, release : float = -1.0) -> Trace:
	#the axes are named in lower case on every aircraft, while a menu is free to capitalize what it shows
	axis = axis.to_lower()

	#the aircraft is placed at the angle that carries its weight at this speed, which is where a real pull begins: from trim, not
	#from a level attitude with no angle of attack and negative lift
	var basis := Basis(Vector3.RIGHT, deg_to_rad(pitch))
	var transform := Transform3D(basis, Vector3(0, altitude, 0))
	var inverse_basis := basis.inverse()
	var velocity := Vector3(0, 0, -speed)
	var rate := Vector3.ZERO
	var mass := body.mass

	var gravity : Vector3 = ProjectSettings.get_setting("physics/3d/default_gravity_vector", Vector3(0, -1, 0))
	gravity *= float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)) * body.gravity_scale

	var delta : float = 1.0 / float(Engine.physics_ticks_per_second)
	var steps : int = maxi(roundi(seconds / delta), 1)

	var trace := Trace.new()
	trace.axis = axis
	trace.seconds = seconds
	trace.speed = speed
	trace.altitude = altitude
	trace.g_limit = component.flight_assist.g_limit_at(speed)

	#only the step drives the aircraft: a held key must not join in, and an axis whose actions are not in the project would report
	#a missing action every step
	for config : AeroControlConfigAxis in component.control_config.axis_configs:
		config.use_bindings = false
		config.input = 1.0 if config.axis_name == axis else 0.0
	var assist : FlightAssist = component.flight_assist
	var index := axis_index(axis)
	var pid := axis_pid(assist, index)

	#one evaluation at the condition says what the air is before the first control tick reads it, and leaves the body the transform
	#and the load that tick reads
	body.calculate_forces_manual(transform, velocity, Vector3.ZERO, altitude)

	for step : int in steps:
		#a run that lets go part way through holds the step until the given moment and then releases it, which is how what the
		#airframe does when the stick comes back is measured
		if release >= 0.0:
			var held : float = 1.0 if step * delta < release else 0.0
			for config : AeroControlConfigAxis in component.control_config.axis_configs:
				config.input = held if config.axis_name == axis else 0.0

		#the component's own tick: the axes smooth their inputs, then the assist asks for the surfaces
		component.control_config.update(delta)
		component.update_flight_assist(delta)

		#the airframe's answer to those surfaces
		var reading := body.calculate_forces_manual(transform, velocity, basis * rate, altitude, NAN, NAN, gravity, delta)

		#the assist keeps the error between the rate it asked for and the rate the aircraft had, so the setpoint is the two added
		#back together, which is the demand after the g and AoA limiters had their say
		trace.commanded_rate.append(assist.angular_rate_error[index] + assist.local_angular_velocity[index])
		trace.achieved_rate.append(rate[index])
		trace.command.append(assist.control_command[index])
		#the load the airframe feels, in g, as the body works it out: the force it was handed over its mass, along its own up
		trace.load.append(body.g_force.dot(basis.y) / 9.81)

		#the parts the command was built from, each scaled the way the assist scales the whole of it, so a graph can say which of
		#them asked for what. the g and AoA limiters come after this, so a command they clip sits below the sum of the parts
		var scale := 1.0
		if assist.enable_control_adjustment:
			scale = FlightAssist.get_control_adjustment_factor(assist.air_speed, assist.air_density, assist.tuned_airspeed,
				assist.tuned_density, assist.min_accounted_airspeed, assist.min_accounted_air_density)
		trace.feed_forward.append(assist.control_input[index] * assist.feed_forward[index] * scale)
		trace.proportional.append((pid.proportional_output if pid else 0.0) * scale)
		trace.integral.append((pid.integral_output if pid else 0.0) * scale)
		trace.derivative.append((pid.derivative_output if pid else 0.0) * scale)

		#step the state: the turn the body would take is not taken, it is turned into the airflow instead, so the attitude stays where
		#it was placed and the wings still meet the air at the angle they would have. the speed is put back as well, so the condition
		#does not drift away from the one being measured
		var turn := Basis(rate.normalized(), rate.length() * delta) if rate.length() > 0.0001 else Basis()
		var turned := basis * turn * inverse_basis
		velocity = turned.inverse() * (velocity + (reading[0] / mass + gravity) * delta)
		if velocity.length() > 0.001: velocity = velocity.normalized() * speed
		rate += (inverse_basis * reading[1] / inertia) * delta

	return trace

#how far every surface that answers this axis is deflected through a step of it. a surface whose movement is speed limited takes
#longer to reach the deflection the command asks for, which is what this shows. only the surfaces that move come back
static func deflection_step(body : AeroBody3D, component : AeroControlComponent, surfaces : Array[AeroInfluencer3D], axis : String, seconds : float, altitude : float) -> Array[Deflection]:
	axis = axis.to_lower()
	var responses : Array[Deflection] = []
	if component == null: return responses

	#a surface reads where it sits on the aircraft, which is worked out as the forces are
	body.calculate_forces_manual(Transform3D(Basis.IDENTITY, Vector3(0, altitude, 0)), Vector3.ZERO, Vector3.ZERO, altitude)
	var delta := 1.0 / float(Engine.physics_ticks_per_second)

	#every surface starts at neutral, wherever a run before this one left it
	neutral_commands(component)
	for influencer : AeroInfluencer3D in surfaces: influencer.actuation_config.update(influencer, SETTLE_STEP)

	for influencer : AeroInfluencer3D in surfaces:
		var response := Deflection.new()
		response.surface = influencer.name
		responses.append(response)

	component.set_control_command(axis, 1.0)

	var elapsed := 0.0
	while elapsed < seconds:
		for influencer : AeroInfluencer3D in surfaces: influencer.actuation_config.update(influencer, delta)
		for index : int in surfaces.size():
			responses[index].points.append(Vector2(elapsed, rad_to_deg(surfaces[index].actuation_config.current_value.length())))
		elapsed += delta

	#a surface that ends the step deflected is one the axis answers, whether it took its time getting there or went at once
	var moving : Array[Deflection] = []
	for response : Deflection in responses:
		if absf(response.points[response.points.size() - 1].y) >= MIN_MOVED_DEFLECTION:
			moving.append(response)

	return moving


#the whole measurement, flown against the copy the worker holds. the copy is reused between conditions rather than
#copied again for each one: the steps run one after another on this thread, so putting its axes, controls and
#integrators back where the edit left them is all a fresh copy would have bought
static func response(airframe : TestAirframe, axis : String, chosen_speed : float, density : float, pressure : float,
		sound_speed : float, pressure_count : int, skip_lowest : int, seconds : float) -> ResponseResult:
	var result := ResponseResult.new()
	result.axis = axis
	result.index = axis_index(axis)
	result.has_control = airframe.control != null
	if not airframe.body or not airframe.control: return result

	var surfaces := actuated_surfaces(airframe.influencers)

	#the airframe's own answer needs no flight: the moment a command produces, and how far the surfaces come
	#toward one over time
	reset_response(airframe)
	result.effectiveness = effectiveness(airframe.body, airframe.control, surfaces, axis, chosen_speed, airframe.altitude, airframe.inertia)
	reset_response(airframe)
	result.deflections = deflection_step(airframe.body, airframe.control, surfaces, axis, seconds, airframe.altitude)

	#an aircraft with no assist has no step in it: the airframe's answer is all there is to draw
	if not airframe.control.flight_assist: return result

	var weight : float = airframe.body.mass * AeroSweeps.GRAVITY
	var regime := response_regime(airframe, weight, density, pressure, sound_speed)
	var limit : float = airframe.control.flight_assist.g_limit
	var top_speed : float = chosen_speed * 1.5
	if not is_nan(regime.y): top_speed = sqrt(2.0 * regime.y / density)

	#the speed the wing first holds the limit at in this air is the middle of the row, so it gets a graph of its own
	var corner := load_corner(airframe, top_speed, limit, density, pressure)
	var conditions := response_conditions(regime, corner, density, chosen_speed, pressure_count, skip_lowest)

	#the chosen speed first, then one step at each pressure across the regime
	var traces : Array[Trace] = []
	var chosen := response_step(airframe, axis, seconds, chosen_speed)
	for index : int in conditions.size():
		traces.append(response_step(airframe, axis, seconds, conditions[index].y))

	result.regime = regime
	result.conditions = conditions
	result.corner_index = corner_condition(conditions, corner, density)
	result.chosen = chosen
	result.traces = traces

	#the same ceiling, drawn in the air the tests are flown in, so its corner is the same speed the row puts in
	#white. the copy is put back first, because a step leaves the surfaces deflected and the sweep would read the
	#wing with them still down
	reset_response(airframe)
	result.load_ceiling = load_ceiling_curve(airframe, top_speed, limit, density, pressure)
	result.load_fit = load_fit(result.load_ceiling, top_speed)
	return result

#where the corner sits in the row: the condition flown exactly at it, or the side of the row it falls outside of,
#since the colors run from red to yellow under it, white on it, and green to blue over it
static func corner_condition(conditions : PackedVector2Array, corner : float, density : float) -> int:
	if conditions.is_empty(): return 0
	if is_nan(corner): return conditions.size()

	var corner_pressure : float = 0.5 * density * corner * corner
	if corner_pressure < conditions[0].x: return -1
	if corner_pressure > conditions[conditions.size() - 1].x: return conditions.size()

	#the condition flown at it, or the first one above it when that one was left out by the skip
	for index : int in conditions.size():
		if absf(conditions[index].x - corner_pressure) <= corner_pressure * 0.001: return index
		if conditions[index].x > corner_pressure: return index

	return conditions.size()

#the copy put back to where the edit left it: its axes at nothing, every control driven there, and an assist whose
#integrators are empty. one copy is reused between conditions, so this is what a fresh copy used to buy
static func reset_response(airframe : TestAirframe) -> void:
	airframe.reset_control_axes()
	airframe.settle_controls()
	if airframe.control and airframe.control.flight_assist: airframe.control.flight_assist = airframe.control.flight_assist.duplicate(true)

#the dynamic pressure the aircraft's own regime spans here: from the slowest level flight, where the wing only
#just carries it, to the fastest, where the throttle runs out
static func response_regime(airframe : TestAirframe, weight : float, density : float, pressure : float, sound_speed : float) -> Vector2:
	var held := airframe.hold_open_throttle()
	var fastest := AeroSweeps.level_speed(airframe, density, pressure, sound_speed, weight)
	var slowest := AeroSweeps.carrying_speed(airframe, density, pressure, weight, 300.0 if is_nan(fastest) else fastest)
	airframe.restore_throttle(held)

	if is_nan(slowest) or is_nan(fastest) or fastest <= slowest: return Vector2(NAN, NAN)
	return Vector2(0.5 * density * slowest * slowest, 0.5 * density * fastest * fastest)

#one condition for every graph the row asks for, spread evenly in the logarithm of the pressure, with the speed
#each pressure comes to in this air. a regime that could not be worked out leaves the chosen speed as the one
#condition there is
static func response_conditions(regime : Vector2, corner_speed : float, density : float, chosen_speed : float,
		pressure_count : int, skip_lowest : int) -> PackedVector2Array:
	var conditions := PackedVector2Array()
	if is_nan(regime.x) or is_nan(regime.y):
		conditions.append(Vector2(0.5 * density * chosen_speed * chosen_speed, chosen_speed))
		return conditions

	var count : int = maxi(pressure_count, 2)
	var corner_pressure : float = 0.5 * density * corner_speed * corner_speed

	#the row is split either side of the corner, in the logarithm of the pressure because the regime spans two
	#orders of magnitude, with the corner itself flown so the two sides are read apart by a graph that sits on
	#the boundary
	if not is_nan(corner_speed) and corner_pressure > regime.x and corner_pressure < regime.y:
		var below : int = (count - 1) / 2
		var above : int = count - 1 - below
		for index : int in below:
			var pressure : float = exp(lerpf(log(regime.x), log(corner_pressure), index / float(below)))
			conditions.append(Vector2(pressure, sqrt(2.0 * pressure / density)))
		conditions.append(Vector2(corner_pressure, corner_speed))
		for index : int in above:
			var pressure : float = exp(lerpf(log(corner_pressure), log(regime.y), (index + 1) / float(above)))
			conditions.append(Vector2(pressure, sqrt(2.0 * pressure / density)))
	else:
		for index : int in count:
			var share : float = index / float(count - 1)
			var pressure : float = exp(lerpf(log(regime.x), log(regime.y), share))
			conditions.append(Vector2(pressure, sqrt(2.0 * pressure / density)))

	#the low end is air where the angle of attack limit holds the aircraft back, and its curves set the scale of
	#the charts for every other one. however many are asked for are left out, and one always stays so something
	#is left to draw
	if skip_lowest > 0 and conditions.size() > 1: conditions = conditions.slice(mini(skip_lowest, conditions.size() - 1))

	return conditions

#the most load factor the wing can hold at one speed in this air: the peak normal force of an angle of attack
#sweep over the aircraft's weight, walked in between samples so the answer does not step with their spacing
static func load_at(airframe : TestAirframe, speed : float, density : float, pressure : float) -> float:
	if not airframe.body or speed <= 0.0: return 0.0

	var weight : float = airframe.body.mass * AeroSweeps.GRAVITY
	if weight <= 0.0: return 0.0

	var samples := 12
	var gap : float = (AeroSweeps.TURN_ALPHA_LIMIT - AeroSweeps.TURN_ALPHA_FLOOR) / float(samples - 1)
	var best := 0.0
	var best_alpha : float = AeroSweeps.TURN_ALPHA_FLOOR
	for sample : int in samples:
		var alpha : float = lerpf(AeroSweeps.TURN_ALPHA_FLOOR, AeroSweeps.TURN_ALPHA_LIMIT, sample / float(samples - 1))
		var load : float = airframe.force_on_level_attitude(alpha, speed, density, pressure).x / weight
		if load > best:
			best = load
			best_alpha = alpha

	return maxf(best, AeroSweeps.load_peak_between(airframe, speed, density, pressure, weight,
		maxf(best_alpha - gap, AeroSweeps.TURN_ALPHA_FLOOR), minf(best_alpha + gap, AeroSweeps.TURN_ALPHA_LIMIT)))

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
static func load_ceiling_curve(airframe : TestAirframe, fastest : float, limit : float, density : float,
		pressure : float, steps := 24) -> PackedVector2Array:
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

#the angle of attack that carries the aircraft at this speed, in degrees: the attitude a pull starts from, since
#a real one begins trimmed rather than at a level attitude with no angle at all
static func trim_angle(airframe : TestAirframe, speed : float, density : float, pressure : float) -> float:
	var weight : float = airframe.body.mass * AeroSweeps.GRAVITY
	if weight <= 0.0 or speed <= 0.0: return 0.0

	var low := AeroSweeps.TURN_ALPHA_FLOOR
	var high := AeroSweeps.TURN_ALPHA_LIMIT
	var low_load : float = airframe.level_reading(low, speed, density, pressure, weight).x
	var high_load : float = airframe.level_reading(high, speed, density, pressure, weight).x
	if is_nan(low_load) or is_nan(high_load): return 0.0
	if low_load >= 1.0: return low
	if high_load < 1.0: return high

	for step : int in AeroSweeps.TRIM_STEPS:
		if is_zero_approx(high_load - low_load): break

		var alpha : float = lerpf(low, high, clampf((1.0 - low_load) / (high_load - low_load), 0.0, 1.0))
		var load : float = airframe.level_reading(alpha, speed, density, pressure, weight).x
		if is_nan(load): return alpha
		if absf(load - 1.0) <= AeroSweeps.TRIM_LOAD_TOLERANCE: return alpha

		if load < 1.0:
			low = alpha
			low_load = load
		else:
			high = alpha
			high_load = load

	return (low + high) * 0.5

#how a condition's load answers the limit: how long it took to get there, how far over it went, when it last
#left the band around it, and how much of the run was spent on the wrong side. the last one is signed, so a
#negative score is a response that never came up to the limit and a positive one is a response that sat over it
static func response_stats(trace : Trace) -> Dictionary:
	var stats := {"damping": "over-damped", "rise": NAN, "peak": 0.0, "settle": NAN, "off": 0.0}
	var count : int = trace.load.size()
	var limit : float = trace.g_limit
	if count < 2 or limit <= 0.0: return stats

	var times := trace.times()
	var step : float = times[count - 1] / float(count - 1)
	var peak := -INF
	var off := 0.0
	for index : int in count:
		peak = maxf(peak, trace.load[index])
		off += (trace.load[index] - limit) / limit * step
	stats.peak = peak - limit
	stats.off = off * 100.0

	for sample : int in count:
		if trace.load[sample] < 0.9 * limit: continue
		stats.rise = times[sample]
		break

	#the last moment it was outside two percent of the limit: everything after that is settled
	var outside := -1.0
	for moment : int in count:
		if absf(trace.load[moment] - limit) > 0.02 * limit: outside = times[moment]
	if outside < times[count - 1]: stats.settle = outside

	var overshoot : float = stats.peak / limit
	if stats.settle >= 0.0:
		stats.damping = "under-damped" if overshoot > 0.05 else ("lightly damped" if overshoot > 0.01 else "damped")
	else:
		stats.damping = "under-damped" if overshoot > 0.05 else "over-damped"

	return stats

#the color a condition is known by in every chart of the tab: red through yellow under the speed the wing
#first holds the limit at, that speed in white, and green through blue above it, so the row reads as the two
#sides of the corner at a glance
static func condition_color(index : int, below : int, above : int) -> Color:
	if index == below: return Color(1, 1, 1)
	if index < below:
		return Color.from_hsv(remap(index, 0.0, maxf(below - 1.0, 1.0), 0.0, 0.16), 0.65, 1.0)
	return Color.from_hsv(remap(index - below - 1.0, 0.0, maxf(above - 1.0, 1.0), 0.33, 0.6), 0.65, 1.0)

#one step of the chosen axis, flown from the state the edit left behind, starting at the trim attitude for its speed
static func response_step(airframe : TestAirframe, axis : String, seconds : float, speed : float) -> Trace:
	reset_response(airframe)
	return simulate_step_response(airframe.body, airframe.control, axis, seconds, speed, airframe.altitude,
		airframe.inertia, trim_angle(airframe, speed, airframe.density, airframe.pressure))
