extends RefCounted
class_name TestAirframe
##The copied aircraft as the tests fly it: the nodes a sweep reaches into, the force and coefficients of one
##attitude, and the state a run borrows and puts back — the throttle, the controls, the propeller phases.
##
##It lives on the worker thread, so nothing here may search the scene or ask a node for its script: the nodes are
##gathered by the caller on the main thread, and the air the tests are declared to fly in comes in as fields set
##once, before the run starts. of() is the gathering done for a caller, which is why it may run on the main
##thread only.

const AIR_DIRECTION := Vector3(0, 0, 1)
const THROTTLE_AXIS := "throttle"
#how long a control is given to reach the state its command holds it in before anything is measured. longer than
#any ramp a control config carries, so a sweep starts with the engine spooled and the surfaces where they belong
const CONTROL_SETTLE_TIME := 1000.0
#a turning part is read at rest and a quarter turn from rest — the 90 degrees that stands in for every other angle
#it could have been caught at — and the two readings averaged. the rest pose is the authored one, so a sweep reads
#the same however long the aircraft has been running
const PROPELLER_PHASE := 0.25

#the dimensions coefficients are taken against; a value set by hand is kept, a zero is measured out of the aircraft
class ReferenceDimensions:
	var area := 0.0
	var span := 0.0
	var chord := 0.0

#the coefficients of one attitude: lift and drag coefficients, the pitching moment coefficient, and the raw
#moments about the body axes, which is how a pilot reads pitch, yaw and roll
class Coefficients:
	var lift := 0.0
	var drag := 0.0
	var pitch := 0.0
	var moment_x := 0.0
	var moment_y := 0.0
	var moment_z := 0.0

var body : AeroBody3D
var influencers : Array[AeroInfluencer3D] = []
var thrusters : Array[AeroThruster3D] = []
var control : AeroControlComponent
#the inertia, read by the caller on the main thread: asking the body for it on the worker waits about a second a
#call on the physics server
var inertia := Vector3.ONE
#the air the tests are declared to fly in, from the dock's condition fields
var altitude := 0.0
var density := 0.0
var pressure := 0.0
#the parts that turn, and the pose each was authored with. untyped because typing them by the mover's class makes
#the sweep ask a node for its script, which a worker thread may not do
var movers := []
var mover_rests := {}
var movers_gathered := false

#the control component of a body, which is the only one the flight assist and the controls are read from
static func control_component(body : AeroBody3D) -> AeroControlComponent:
	for child : Node in body.get_children():
		if child is AeroControlComponent: return child

	return null

#the aircraft as a test flies it, read off the aircraft itself: for a tool that runs on the main thread and needs one
#answer now rather than a whole sweep. the scenes are searched here, so a worker thread may never call this
static func of(body : AeroBody3D, altitude : float, density : float, pressure : float) -> TestAirframe:
	var airframe := TestAirframe.new()
	if body == null: return airframe

	airframe.body = body
	for node : Node in body.find_children("*", "AeroInfluencer3D", true, false):
		var influencer := node as AeroInfluencer3D
		if influencer == null: continue

		airframe.influencers.append(influencer)
		var thruster := influencer as AeroThruster3D
		if thruster: airframe.thrusters.append(thruster)

	airframe.control = control_component(body)
	airframe.inertia = body.get_moment_of_inertia()
	airframe.altitude = altitude
	airframe.density = density
	airframe.pressure = pressure
	return airframe

#the force and torque on the aircraft flying one attitude at one speed through one air. the arguments are the
#whole simulation state: nothing is read from the body's own transform or position
func force_and_torque_at(attitude : Transform3D, speed : float, density : float, pressure : float) -> PackedVector3Array:
	if not movers_gathered: gather_movers()

	var velocity := Vector3(0, 0, -speed)
	place_movers(0.0)
	var reading := body.calculate_forces_manual(attitude, velocity, Vector3.ZERO, altitude, density, pressure)
	if not movers_are_turning(): return reading

	place_movers(PROPELLER_PHASE)
	var quarter_turn := body.calculate_forces_manual(attitude, velocity, Vector3.ZERO, altitude, density, pressure)

	return PackedVector3Array([
		(reading[0] + quarter_turn[0]) * 0.5,
		(reading[1] + quarter_turn[1]) * 0.5,
	])

#the lift and the forward force at one angle of attack, flying level. both are forces, so a load factor is the
#lift over the weight and an excess power is the forward force times the speed over it
func force_on_level_attitude(alpha : float, speed : float, density : float, pressure : float) -> Vector2:
	var attitude := Transform3D(Basis.from_euler(Vector3(deg_to_rad(alpha), 0, 0)), Vector3.ZERO)
	var force : Vector3 = force_and_torque_at(attitude, speed, density, pressure)[0]

	return Vector2(force.dot(lift_direction(attitude.basis)), -force.dot(AIR_DIRECTION))

#the load factor and the power left over at one angle, in level flight at this speed
func level_reading(alpha : float, speed : float, density : float, pressure : float, weight : float) -> Vector2:
	var force := force_on_level_attitude(alpha, speed, density, pressure)
	return Vector2(force.x / weight, speed * force.y / weight)

#the coefficients of one attitude, which is what every graph of the static analysis is drawn from. nothing comes
#back while the air, the speed or the reference dimensions are missing
func coefficients(attitude : Transform3D, speed : float, density : float, pressure : float,
		reference : ReferenceDimensions) -> Coefficients:
	if not body: return null
	if speed <= 0.0: return null
	if reference.area <= 0.0 or reference.span <= 0.0 or reference.chord <= 0.0: return null

	var dynamic_pressure := 0.5 * density * speed * speed
	if dynamic_pressure <= 0.0: return null

	var force_and_torque := force_and_torque_at(attitude, speed, density, pressure)
	var basis := attitude.basis.orthonormalized()
	var force : Vector3 = force_and_torque[0]
	var torque : Vector3 = force_and_torque[1]
	var reference_force := dynamic_pressure * reference.area

	var result := Coefficients.new()
	result.lift = force.dot(lift_direction(basis)) / reference_force
	result.drag = force.dot(AIR_DIRECTION) / reference_force
	result.pitch = torque.dot(basis.x) / (reference_force * reference.chord)
	result.moment_x = torque.dot(basis.x)
	result.moment_y = torque.dot(basis.y)
	result.moment_z = torque.dot(basis.z)
	return result

#the direction lift is measured along for an attitude: the body's up axis less the part of it running with the
#airflow, kept on the side the chord says once the projection alone would flip over past 90 degrees
static func lift_direction(basis : Basis) -> Vector3:
	var planar_lift := (basis.y * AIR_DIRECTION.dot(basis.z) - basis.z * basis.y.dot(AIR_DIRECTION)).normalized()
	var projected_lift := basis.y - AIR_DIRECTION * basis.y.dot(AIR_DIRECTION)
	if projected_lift.length_squared() <= 0.0001: return planar_lift

	projected_lift = projected_lift.normalized()
	return -projected_lift if projected_lift.dot(planar_lift) < 0.0 else projected_lift

#the dimensions the aircraft measures out to, with the ones set by hand kept and the ones left at 0 filled in
func measure_reference_dimensions(reference : ReferenceDimensions) -> ReferenceDimensions:
	var measured := ReferenceDimensions.new()
	measured.area = reference.area
	measured.span = reference.span
	measured.chord = reference.chord
	if measured.area > 0.0 and measured.span > 0.0 and measured.chord > 0.0: return measured

	#a surface can hang off another influencer, like a wing on a swing pivot, so where its tips actually land is
	#measured in the body's own space rather than from the position it holds under its parent
	var to_body := body.global_transform.affine_inverse()
	var total_area := 0.0
	var chord_area := 0.0
	var lowest_tip := INF
	var highest_tip := -INF

	for node : AeroInfluencer3D in influencers:
		var surface := node as AeroSurface3D
		if not surface: continue

		var wing_config : AeroSurfaceConfig = surface.get_wing_config()
		if not wing_config: continue

		total_area += wing_config.get_area()
		chord_area += wing_config.get_area() * wing_config.get_chord()

		#the span runs along the surface's own x axis, which points up on a vertical fin and adds no width
		var placement := to_body * surface.global_transform
		for side : float in [-0.5, 0.5]:
			var tip := placement * Vector3(wing_config.get_span() * side, 0, 0)
			lowest_tip = minf(lowest_tip, tip.x)
			highest_tip = maxf(highest_tip, tip.x)

	if total_area <= 0.0 or is_inf(lowest_tip): return measured

	#the span is what the tips measure out to. a body with nothing sticking out sideways, like one made of fins
	#only, takes the span its mean chord implies instead
	var span := highest_tip - lowest_tip
	var mean_chord := chord_area / total_area
	if is_zero_approx(span) and mean_chord > 0.0: span = total_area / mean_chord

	if measured.area <= 0.0: measured.area = total_area
	if measured.span <= 0.0: measured.span = span
	#a body with no width to it at all is left without a chord rather than given an endless one
	if measured.chord <= 0.0 and not is_zero_approx(measured.span): measured.chord = measured.area / measured.span
	return measured

#winds the throttle open for a sweep and silences the flight model while it runs, handing back what to put back
func hold_open_throttle() -> Dictionary:
	var held := {"throttle": 0.0, "thrusters": {}, "silenced": [] as Array[AeroInfluencer3D]}
	if not control: return held

	#an axis smooths and accumulates as it is driven, so every one is put back to nothing before the throttle
	#is wound open
	reset_control_axes()

	for influencer : AeroInfluencer3D in influencers:
		if influencer == null or influencer.suppress_flight_model_changed: continue
		influencer.suppress_flight_model_changed = true
		held.silenced.append(influencer)

	#the thrusters are wound open on both of the wires thrust arrives by: the control command, which a thruster's
	#own config reads, and the thruster itself, so the throttle is open whichever one the sweep reaches it by
	for thruster : AeroThruster3D in thrusters:
		if thruster == null: continue

		held.thrusters[thruster] = thruster.throttle
		var throttle_config : AeroInfluencerControlConfig = thruster.throttle_control_config
		thruster.throttle = throttle_config.min_value if throttle_config else Vector3(0, 0, -1)

	held.throttle = control.get_control_command(THROTTLE_AXIS)
	control.set_control_command(THROTTLE_AXIS, 1.0)

	#every control is driven to the state that command holds it in, and one attitude is flown before the sweep
	#starts, so anything turning has taken up its speed before the first sample is read
	settle_controls()
	force_and_torque_at(Transform3D(), 100.0, density, pressure)
	return held

#every control axis put back to nothing, which is what a sweep with the throttle closed flies at
func reset_control_axes() -> void:
	if not control: return

	for axis : AeroControlConfigAxis in control.control_config.axis_configs:
		axis.input = 0.0
		axis.smoothed_input = 0.0
		axis.command = 0.0
		axis.cumulative_input = 0.0
		axis.cumulative_command = 0.0

#every control of the aircraft driven to the state its command holds it in: a config that ramps toward its
#command, or holds the value it was last driven to, would otherwise sweep from wherever the aircraft was left
func settle_controls() -> void:
	for influencer : AeroInfluencer3D in influencers:
		if influencer == null: continue
		if influencer.actuation_config: influencer.actuation_config.update(influencer, CONTROL_SETTLE_TIME)

		var thruster := influencer as AeroThruster3D
		if thruster and thruster.throttle_control_config: thruster.throttle_control_config.update(influencer, CONTROL_SETTLE_TIME)

		var propeller := influencer as AeroPropeller3D
		if propeller and propeller.propeller_speed_control_config: propeller.propeller_speed_control_config.update(influencer, CONTROL_SETTLE_TIME)

		var cyclic := influencer as AeroCyclicPropeller3D
		if cyclic and cyclic.cyclic_control_config: cyclic.cyclic_control_config.update(influencer, CONTROL_SETTLE_TIME)

#puts back what the sweep borrowed
func restore_throttle(held : Dictionary) -> void:
	if control:
		control.set_control_command(THROTTLE_AXIS, held.throttle)
		for thruster : AeroThruster3D in held.thrusters: thruster.throttle = held.thrusters[thruster]

	for influencer : AeroInfluencer3D in held.silenced: influencer.suppress_flight_model_changed = false

#the parts of the aircraft that turn, and where each of them sat before the sweep turned anything. a mover that
#reads its velocity off its own movement is left out, because putting it back would take that velocity away
func gather_movers() -> void:
	movers_gathered = true
	for influencer : AeroInfluencer3D in influencers:
		var mover := influencer as AeroMover3D
		if not mover or mover.use_movement_as_velocity: continue

		movers.append(mover)
		mover_rests[mover] = mover.default_transform

#whether anything on the aircraft is turning, which is only true once the throttle is open: the static sweeps
#leave it closed, so they fly in a single pass
func movers_are_turning() -> bool:
	for mover in movers:
		if mover.angular_motor.length_squared() > 0.0: return true

	return false

#puts every moving part a share of a whole turn round its axis, counted from where it started
func place_movers(turn : float) -> void:
	for mover in movers:
		var rest : Transform3D = mover_rests[mover]
		var axis : Vector3 = mover.angular_motor.normalized()
		if axis.length_squared() <= 0.0: continue

		mover.default_transform = Transform3D(rest.basis * Basis(axis, TAU * turn), rest.origin)
