extends RefCounted
##The aircraft copy and the worker thread. The dock hands over the aircraft being edited, the air one run is
##declared to fly in, and the charts of the open tab in the order their answers are read; the worker
##deep-copies the aircraft into a viewport of its own, gathers the nodes the sweeps reach into on the main
##thread, and flies each chart's test against the copy on the worker thread. The dock touches none of the copy,
##and the thread touches nothing of the dock: each chart reads the conditions it needs itself.
##
##The answers stay on the charts that flew them, so nothing is handed back across the boundary at all.

#where the copy's viewport is parented, which is the dock: the copy has to enter a tree to initialize like any
#aircraft, but it never draws and its world is its own
var viewport_parent : Node
var viewport : SubViewport
var copy : AeroBody3D
var airframe : TestAirframe
var charts : Array = []
var task := -1

func _init(parent : Node) -> void:
	viewport_parent = parent

#whether a run is in flight
func is_running() -> bool:
	return task != -1

#copies the aircraft for the run to fly against, gathers what the sweeps reach into, and starts the thread
func begin(aircraft : AeroBody3D, altitude : float, density : float, pressure : float, tab_charts : Array) -> void:
	charts = tab_charts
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
	airframe.altitude = altitude
	airframe.density = density
	airframe.pressure = pressure

	task = WorkerThreadPool.add_task(_run, false, "wind tunnel sweeps")

#the worker thread: flies each chart's test against the copy, in the order the dock settled their dependencies
func _run() -> void:
	for chart in charts:
		chart.run_tests(airframe)

#whether the run has landed, which it reports exactly once
func poll() -> bool:
	if task == -1: return false
	if not WorkerThreadPool.is_task_completed(task): return false

	WorkerThreadPool.wait_for_task_completion(task)
	task = -1
	return true

#the run is over: the copy goes away and the charts keep their answers
func finish() -> void:
	free_copy()
	charts = []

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
