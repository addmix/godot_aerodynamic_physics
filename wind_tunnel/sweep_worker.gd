extends RefCounted
##The aircraft copy and the worker thread. The dock hands over the aircraft being edited and the conditions one
##run is flown at; the worker deep-copies the aircraft into a viewport of its own, gathers the nodes the sweeps
##reach into on the main thread, and flies the asked-for sweeps against the copy on the worker thread, leaving
##the answers in a typed object the dock picks up. The dock touches none of the copy, and the thread touches
##nothing else.
##
##Each run gets its own Conditions built on the main thread, and the thread reads them and nothing of the dock:
##nothing is written back across the boundary except the results themselves.

#the conditions one run is flown at, read from the dock's fields by the dock itself before the run starts. the
#thread reads these and writes nothing
class Conditions:
	var runs_static := false
	var runs_turn := false
	var runs_altitude := false
	var runs_response := false
	var test_speed := 250.0
	var sweep_points := 96
	var reference : TestAirframe.ReferenceDimensions = null
	var altitude := 5000.0
	var density := 1.225
	var pressure := 101325.0
	var sound_speed := 340.0
	var load_limit := 9.0
	var turn_points := 64
	var altitude_points := 12
	var ladder : AeroAltitudeSweeps.AltitudeLadder = null
	var response_axis := "pitch"
	var response_speed := 250.0
	var response_pressures := 8
	var response_skip_lowest := 0
	var response_seconds := 5.0

#the answers of one run, one typed result per test that was flown
class Results:
	var static_analysis : AeroSweeps.StaticAnalysis = null
	var turn_chart : AeroTurnSweeps.TurnChart = null
	var altitude_sweep : AeroAltitudeSweeps.AltitudeSweep = null
	var response : ControlResponse.ResponseResult = null

#where the copy's viewport is parented, which is the dock: the copy has to enter a tree to initialize like any
#aircraft, but it never draws and its world is its own
var viewport_parent : Node
var viewport : SubViewport
var copy : AeroBody3D
var airframe : TestAirframe
var task := -1
var conditions : Conditions
var results : Results

func _init(parent : Node) -> void:
	viewport_parent = parent

#whether a run is in flight
func is_running() -> bool:
	return task != -1

#copies the aircraft for the run to fly against, gathers what the sweeps reach into, and starts the thread
func begin(aircraft : AeroBody3D, request : Conditions) -> void:
	conditions = request
	copy = copy_aircraft(aircraft)

	#a sweep works its forces out for itself rather than flying the copy frame by frame, so the copy is taken out
	#of the frame's way: it does not process, show or collide with anything
	copy.process_mode = Node.PROCESS_MODE_DISABLED

	#the nodes the sweeps reach into are gathered here, on the main thread: a thread may not search the scene
	#itself. the thrusters are the influencers that also carry a throttle, so the one search covers both
	var influencers : Array[AeroInfluencer3D] = []
	var thrusters : Array[AeroThruster3D] = []
	for node : Node in copy.find_children("*", "AeroInfluencer3D", true, false):
		var influencer := node as AeroInfluencer3D
		influencers.append(influencer)
		if influencer is AeroThruster3D: thrusters.append(influencer)

	#the copy is only ever read by the worker, where a signal can neither be inspected nor emitted: its parts are
	#silenced so the sweeps' surface moves and propeller phasing do not announce a flight model change
	for influencer : AeroInfluencer3D in influencers: influencer.suppress_flight_model_changed = true

	airframe = TestAirframe.new()
	airframe.body = copy
	airframe.influencers = influencers
	airframe.thrusters = thrusters
	airframe.control = TestAirframe.control_component(copy)
	#the inertia is read here, on the main thread: a worker asking for it waits about a second a call
	airframe.inertia = copy.get_moment_of_inertia()
	airframe.altitude = request.altitude
	airframe.density = request.density
	airframe.pressure = request.pressure

	results = Results.new()
	task = WorkerThreadPool.add_task(_run, false, "wind tunnel sweeps")

#the worker thread: flies the asked-for sweeps against the copy and leaves the results where the dock picks them up
func _run() -> void:
	if conditions.runs_static:
		results.static_analysis = AeroSweeps.static_analysis(airframe, conditions.test_speed,
			conditions.density, conditions.pressure, conditions.sweep_points, conditions.reference)
	if conditions.runs_turn:
		results.turn_chart = AeroTurnSweeps.turn_performance(airframe, conditions.density,
			conditions.pressure, conditions.sound_speed, conditions.load_limit, conditions.turn_points)
	if conditions.runs_altitude:
		results.altitude_sweep = AeroAltitudeSweeps.altitude_sweep(airframe, conditions.ladder,
			conditions.load_limit, conditions.altitude_points)
	if conditions.runs_response:
		results.response = ControlResponse.response(airframe, conditions.response_axis, conditions.response_speed,
			conditions.density, conditions.pressure, conditions.sound_speed, conditions.response_pressures,
			conditions.response_skip_lowest, conditions.response_seconds)

#whether the run has landed, which it reports exactly once
func poll() -> bool:
	if task == -1: return false
	if not WorkerThreadPool.is_task_completed(task): return false

	WorkerThreadPool.wait_for_task_completion(task)
	task = -1
	return true

#the results of the finished run, with the copy put away
func take_results() -> Results:
	var finished := results
	results = null
	free_copy()
	return finished

#the worker is holding the copy while the dock is going away, so it is waited for rather than left reading freed
#nodes
func wait_and_free() -> void:
	if task != -1:
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
	free_copy()

func free_copy() -> void:
	if copy:
		viewport.remove_child(copy)
		copy.queue_free()
		copy = null
	airframe = null
	conditions = null

#a copy of the aircraft for a run to fly against, so the nodes being edited are never touched. it goes into the
#viewport of its own, so it enters a tree and initializes like any aircraft, and it keeps its script instances:
#a deep duplicate would instantiate them and the copied nodes would come out without their behavior
func copy_aircraft(aircraft : AeroBody3D) -> AeroBody3D:
	if viewport == null:
		viewport = SubViewport.new()
		viewport.own_world_3d = true
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		viewport_parent.add_child(viewport)

	var copy : AeroBody3D = aircraft.duplicate()

	#a run flies the copy at the attitude it is given, so it is put at the origin facing forward before it
	#enters the tree
	copy.transform = Transform3D()
	copy.linear_velocity = Vector3.ZERO
	copy.angular_velocity = Vector3.ZERO
	copy.visible = false
	copy.collision_layer = 0
	copy.collision_mask = 0

	#the pose each part was authored with is the one the aircraft being copied remembers: a part's default pose
	#is settled as it enters the tree, so a copied part would take the pose it was copied at for its own, which
	#for an aircraft that has been flying is a deflected one. the poses are put back once the copy is in the
	#tree, because a part settles its own state as it enters
	var authored_poses := {}
	for node : Node in aircraft.find_children("*", "AeroInfluencer3D", true, false):
		var influencer := node as AeroInfluencer3D
		if influencer.actuation_config == null or is_turned_part(influencer, aircraft): continue
		authored_poses[aircraft.get_path_to(influencer)] = influencer.default_transform

	viewport.add_child(copy)

	for path : NodePath in authored_poses:
		var part := copy.get_node_or_null(path) as AeroInfluencer3D
		if part: part.transform = authored_poses[path]

	#the copy takes its own copy of everything a run drives. the editor leaves these resources shared with the
	#aircraft in the scene, so a run opening the throttle would be flying the aircraft being edited as well, and
	#its preview would hand the change back as an edit of the model, which starts a sweep over again
	for node : Node in copy.find_children("*", "AeroControlComponent", true, false):
		var component := node as AeroControlComponent
		if component.control_config: component.control_config = component.control_config.duplicate(true)
		if component.flight_assist: component.flight_assist = component.flight_assist.duplicate(true)

	for node : Node in copy.find_children("*", "AeroInfluencer3D", true, false):
		var influencer := node as AeroInfluencer3D
		if influencer.actuation_config:
			influencer.actuation_config = influencer.actuation_config.duplicate(true)
		if influencer is AeroThruster3D and influencer.throttle_control_config:
			influencer.throttle_control_config = influencer.throttle_control_config.duplicate(true)
		if influencer is AeroPropeller3D and influencer.propeller_speed_control_config:
			influencer.propeller_speed_control_config = influencer.propeller_speed_control_config.duplicate(true)
		if influencer is AeroCyclicPropeller3D and influencer.cyclic_control_config:
			influencer.cyclic_control_config = influencer.cyclic_control_config.duplicate(true)

	return copy

#whether a part is carried by something that turns, which places it itself, so the copy leaves it where it was put
func is_turned_part(influencer : AeroInfluencer3D, aircraft : AeroBody3D) -> bool:
	var node : Node = influencer.get_parent()
	while node and node != aircraft:
		if node is AeroMover3D: return true
		node = node.get_parent()

	return false
