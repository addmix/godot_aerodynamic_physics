@tool
extends Control
class_name WindTunnelDock
##The wind tunnel dock: the panels, the settings the tests are flown at, and the routing that decides which
##aircraft is being looked at. Each chart of the open tab flies its own test on a worker thread, against a
##copy of the aircraft the worker holds, and draws its own answer back on the main thread; the dock decides
##when to fly, hands the charts over in the order their answers are read, and sizes them. It names no chart
##and holds no test arithmetic of its own.

#the copy of the aircraft and the worker thread the tests are flown by
const SweepWorker = preload("res://addons/godot_aerodynamic_physics/wind_tunnel/sweep_worker.gd")
#the air the sweeps fall back to while the atmosphere tables have nothing to say
const SEA_LEVEL_DENSITY := 1.225
const SEA_LEVEL_PRESSURE := 101325.0

@export_group("Sweep")
##Airspeed every point of a sweep is flown at.
@export var test_speed : float = 250:
	set(value):
		test_speed = value
		static_stale = true
		queue_recalculate()

##Points simulated in each sweep. Drop it for a quick look at the shape of a curve, raise it to smooth the curves out.
@export var sweep_datapoints : int = 96:
	set(value):
		sweep_datapoints = maxi(value, 2)
		static_stale = true
		queue_recalculate()

@export_group("Reference dimensions")
##Reference dimensions for the coefficients. Left at 0 they are estimated from the aircraft the dock has open, and they
##are estimated again when another aircraft is opened. A value set by hand overrides the estimate until then.
@export var reference_area : float = 0.0
@export var reference_span : float = 0.0
@export var reference_chord : float = 0.0

@export_group("Turn performance")
##Altitude the dock flies at, in meters above sea level. Every graph uses the air this declares, so nothing depends on where
##the aircraft sits in the scene.
@export var altitude : float = 5000.0:
	set(value):
		altitude = value
		if is_node_ready():
			%StaticAltitude.value = value
			%TurnAltitude.value = value
		static_stale = true
		turn_performance_stale = true
		queue_recalculate()

##The load factor the airframe is cleared for, which caps the turn rate the wing could otherwise reach. Naming an aircraft
##takes it from that aircraft's flight assist g limiter, to the next whole g above it.
@export var load_limit : float = 9.0:
	set(value):
		load_limit = value
		if is_node_ready(): %LoadLimit.value = value
		turn_performance_stale = true
		queue_recalculate()

##Mach steps the turn performance is sampled at, each of them flown through the whole angle of attack sweep.
@export var turn_datapoints : int = 64:
	set(value):
		turn_datapoints = maxi(value, 2)
		turn_performance_stale = true
		queue_recalculate()

@export_group("Altitude sweep")
##Altitudes the numbers that change with height are worked out at, between sea level and 15 km.
@export var altitude_steps : int = 13:
	set(value):
		altitude_steps = maxi(value, 2)
		altitude_stale = true
		queue_recalculate()

##Speeds each of those altitudes is swept through, which is what smooths the curves against height.
@export var altitude_datapoints : int = 12:
	set(value):
		altitude_datapoints = maxi(value, 6)
		altitude_stale = true
		queue_recalculate()

var aerobody : AeroBody3D = null:
	set(value):
		if aerobody == value: return
		
		if aerobody and aerobody.flight_model_changed.is_connected(queue_flight_model_changed):
			aerobody.flight_model_changed.disconnect(queue_flight_model_changed)
		
		aerobody = value
		
		#another aircraft measures out to different dimensions, so the ones the last one came to are dropped and measured
		#again for this one. naming no aircraft drops them too, so the next one is never given the old ones
		reference_area = 0.0
		reference_span = 0.0
		reference_chord = 0.0
		
		#nothing is redrawn for an aircraft that is not there: the last one's results stay on screen, so they can still be
		#read while another scene is open
		if aerobody:
			pull_load_limit()
			queue_flight_model_changed()
			aerobody.flight_model_changed.connect(queue_flight_model_changed)

#the load the airframe is cleared for is the aircraft's own: the next whole g above what its flight assist limits it to
func pull_load_limit() -> void:
	for child : Node in aerobody.get_children():
		if child is AeroControlComponent and child.flight_assist:
			load_limit = floorf(child.flight_assist.g_limit) + 1.0
			return

#the reference dimensions as the sweeps take them: the values set by hand, zeros included, so the copy measures the
#missing ones
func reference_dimensions() -> TestAirframe.ReferenceDimensions:
	var reference := TestAirframe.ReferenceDimensions.new()
	reference.area = reference_area
	reference.span = reference_span
	reference.chord = reference_chord
	return reference

#the inertia each axis turns against, which the body works out for itself: the engine's own numbers once it has
#stepped physics, and the same sum over its collision shapes when it has not, which is the case in the editor
func get_body_inertia() -> Vector3:
	return aerobody.get_moment_of_inertia() if is_instance_valid(aerobody) else Vector3.ONE


#virtuals

func _ready() -> void:
	#the copy of the aircraft the tests fly lives in a viewport of the worker's own: it is in a tree, so it
	#initializes exactly as it does in a scene, but it never draws and its world is its own
	worker = SweepWorker.new(self)

	resized.connect(fit_graph_columns)
	fit_graph_columns()
	
	#the settings the dock was handed before it was built go on display now the fields are there
	%TestingSpeed.value = test_speed
	%StaticAltitude.value = altitude
	%SweepDatapoints.value = sweep_datapoints
	%TurnAltitude.value = altitude
	%LoadLimit.value = load_limit
	%TurnPoints.value = turn_datapoints
	%AltitudeSteps.value = altitude_steps
	%AltitudeSamples.value = altitude_datapoints
	response_axis_name = %ResponseAxis.get_item_text(%ResponseAxis.selected)
	response_test_speed = %ResponseSpeed.value
	response_pressure_count = roundi(%ResponsePressures.value)
	response_skip_lowest = roundi(%ResponseSkipLowest.value)
	
	#a tab that was not being looked at is flown when it is opened, and a dock that was closed catches up when it reopens
	%Tabs.tab_changed.connect(queue_recalculate.unbind(1))
	%Tabs.tab_changed.connect(_on_tab_changed)
	visibility_changed.connect(queue_recalculate)
	
	#anything the response tests are flown from asks for them again when it changes, once the change has settled
	%ResponseAxis.item_selected.connect(_on_response_axis_selected)
	%ResponseSpeed.value_changed.connect(_on_response_speed_changed)
	%ResponsePressures.value_changed.connect(_on_response_pressures_changed)
	%ResponseSkipLowest.value_changed.connect(_on_response_skip_lowest_changed)
	
	if not Engine.is_editor_hint(): return
	
	#the dock can be built, or reopened, after a scene is already open, so scene_changed never fires for it
	visibility_changed.connect(func() -> void: _on_editor_scene_changed(EditorInterface.get_edited_scene_root()))
	EditorInterface.get_selection().selection_changed.connect(_on_editor_selection_changed)
	#an undo or a redo can put a value back without running the setter that reports it, so the aircraft is read back after one
	EditorInterface.get_editor_undo_redo().version_changed.connect(_on_undo_redo)
	
	#the editor restores the scene it had open a few frames after the dock is built, so wait for it instead of missing it
	var frames_left := 120
	while frames_left > 0 and EditorInterface.get_edited_scene_root() == null:
		await get_tree().process_frame
		frames_left -= 1
	
	_on_editor_scene_changed(EditorInterface.get_edited_scene_root())

func _process(_delta : float) -> void:
	#a finished sweep is taken the moment it lands
	if worker.is_running():
		if worker.poll():
			finish_sweeps()
			set_busy(false)
		elif not busy_sheet.visible:
			#a sweep that is still flying after a moment is worth showing: the sheet comes up late so a quick one never flashes it
			if Time.get_ticks_msec() - busy_since_msec >= BUSY_SHEET_DELAY: set_busy(true)
	
	#the response tab keeps itself current: a recalculation asked for by an edit is dropped while that edit's tests are still
	#settling, so one is asked for again once they have
	if response_stale and not worker.is_running() and aerobody and is_visible_in_tree() and %Tabs.current_tab == RESPONSE_TAB:
		if Time.get_ticks_msec() - response_asked_msec >= RESPONSE_SETTLE_MSEC: queue_recalculate()

#the worker is holding the copy while the dock is going away, so it is waited for rather than left reading freed nodes
func _exit_tree() -> void:
	worker.wait_and_free()

#editor

#the dock reports on the aircraft the open scene is built around
func _on_editor_scene_changed(scene_root : Node) -> void:
	if not is_visible_in_tree(): return
	
	if scene_root is AeroBody3D:
		aerobody = scene_root

#picking a node moves the dock onto the aircraft that node is part of, so clicking a wing reports on the body it belongs to
func _on_editor_selection_changed() -> void:
	if not is_visible_in_tree(): return
	
	var selected := EditorInterface.get_selection().get_selected_nodes()
	if selected.is_empty(): return
	
	var body := find_aerobody(selected[0])
	if body: aerobody = body

#the body a node belongs to, which is the node itself when it is one. only the selection and what it hangs off decide
#which aircraft is being looked at, so nothing else in the scene is searched for one
func find_aerobody(node : Node) -> AeroBody3D:
	var scene_root := EditorInterface.get_edited_scene_root()
	while node:
		if node is AeroBody3D: return node
		if node == scene_root: return null
		node = node.get_parent()
	
	return null

#layout

#two graph columns need roughly this much width to stay readable, so a narrow dock stacks them instead
var two_column_width := 860.0
#the numbers under the turn chart stand four to a row where there is this much width, and pair up below it. the switch has
#to sit clear of the width four of them need, or the dock could never be dragged narrow enough to ask for two
var turn_metrics_row_width := 640.0
#the share of the dock's height the turn chart keeps for itself, with the grid under it taking the rest
var turn_chart_height_share := 0.6
#the height the graphs in the grids take, as a share of the dock's own and within bounds, so they fit the screen the editor is on
#rather than being one size everywhere, and stay readable on a short one
var graph_height_share := 0.30
var graph_height_floor := 240.0
var graph_height_ceiling := 520.0
#the error chart and the breakdowns in the row are the densest charts in the tab, so they take a share of the dock of their own
#rather than a grid cell's
var response_chart_height_share := 0.45
var response_chart_height_floor := 340.0
var response_chart_height_ceiling := 760.0
#how wide a graph of the pressure row is drawn, in line heights of the dock's own text: a fixed width rather than a share of the
#dock, so a wider dock shows more of them side by side instead of the same number at a higher resolution
var response_chart_width_lines := 15
#how wide a graph has to be before the numbers along its axes stop reading, in line heights of the dock's own text, so it
#follows the editor's font size instead of growing with the height of the screen the dock happens to be on
var graph_minimum_width_lines := 13

func fit_graph_columns() -> void:
	var columns : int = 2 if size.x >= two_column_width else 1
	%GraphGrid.columns = columns
	%AltitudeGrid.columns = columns
	%PerformanceGrid.columns = columns
	%ResponseGrid.columns = columns
	%TurnMetrics.columns = 4 if size.x >= turn_metrics_row_width else 2
	
	#the turn chart takes its share of the dock's height, so the grid under it is what scrolls rather than the chart shrinking with it
	%TurnPerformanceGraph.custom_minimum_size.y = size.y * turn_chart_height_share
	
	#every chart in the grids is the same height as every other, that height following the dock, and the same width as every
	#other, which is what the dock is never dragged below
	var graph_height : float = clampf(size.y * graph_height_share, graph_height_floor, graph_height_ceiling)
	var graph_width : float = minimum_graph_width()
	for grid : GridContainer in [%GraphGrid, %AltitudeGrid, %PerformanceGrid, %ResponseGrid]:
		for child : Node in grid.get_children():
			if child is AeroGraph: child.custom_minimum_size = Vector2(graph_width, graph_height)
	
	#the error chart stands taller than a grid chart, because the space between its curves is what it is read for
	%ResponseErrorGraph.custom_minimum_size = Vector2(graph_width, response_chart_height())
	%ResponseLoadTimeGraph.custom_minimum_size = Vector2(graph_width, response_chart_height())
	
	#the row of breakdowns at different pressures stands the same height, and each keeps its share of the dock's width
	for cell : Node in %PressureCharts.get_children():
		var graph := cell.get_node_or_null("PressureGraph") as AeroGraph
		if graph: graph.custom_minimum_size = Vector2(response_chart_width(), response_chart_height())

#the width a graph is squeezed to before there is nothing left to read on it
func minimum_graph_width() -> float:
	return get_theme_default_font_size() * graph_minimum_width_lines

#the height the response charts are drawn at, as a share of the dock's own and within bounds
func response_chart_height() -> float:
	return clampf(size.y * response_chart_height_share, response_chart_height_floor, response_chart_height_ceiling)

#the width a graph of the pressure row is drawn at, which is the same on every dock
func response_chart_width() -> float:
	return get_theme_default_font_size() * response_chart_width_lines


#recalculating

#the tabs a sweep is flown for: the static analysis, the turn performance, and the numbers that change with altitude
const STATIC_TAB := 0
const PERFORMANCE_TAB := 2
const ALTITUDE_TAB := 3
#set while a recalculation is waiting for the end of the frame, which is what folds a burst of changes into one sweep
var recalculation_queued := false
#a sweep that lands sooner than this never puts the sheet up, so quick recalculations do not flash it
const BUSY_SHEET_DELAY := 300
#how much of the dock shows through while a sweep flies: what is there fades toward the panel behind it rather than being covered
var busy_fade := 0.2
#when the sweep in flight started, in milliseconds
var busy_since_msec := 0

#set when something the static analysis is flown from changed: the aircraft, the air, the speed or the sample count
var static_stale := true

#set when something the turn performance is flown from changed: the aircraft, its configuration or the air the dock is
#declared to fly in. the settings that only move the other graphs leave it alone, so a change of test speed or datapoint
#count does not fly the turn sweep again
var turn_performance_stale := true

#set when something the altitude sweep is flown from changed: the aircraft and its configuration, but not the air the turn
#chart is declared to fly in, which the altitude sweep works out for itself
var altitude_stale := true

#asks for a recalculation at the end of the frame, so a burst of changes within one frame starts one sweep. the sweeps fly
#on a worker, so the dock keeps up with the aircraft while it is being edited instead of waiting for the edits to settle
func queue_recalculate() -> void:
	#the exported setters also run while the dock is still being built, where there is nothing to report on yet
	if not is_inside_tree(): return
	if recalculation_queued: return
	
	recalculation_queued = true
	recalculate.call_deferred()

#the aircraft changing shape or moving an influencer changes what it can turn at, so the performance sweep is queued too
func queue_flight_model_changed() -> void:
	static_stale = true
	turn_performance_stale = true
	altitude_stale = true
	response_stale = true
	response_asked_msec = Time.get_ticks_msec()
	queue_recalculate()

#the aircraft as the sweeps read it, gathered into one number: its mass properties, and every value stored on the parts it is
#made of. it is taken when a sweep starts and again after an undo or a redo
var swept_model := 0

#the stored properties each kind of part reports, worked out once rather than for every read of the model
var stored_property_names := {}

func part_property_names(influencer : AeroInfluencer3D) -> PackedStringArray:
	#parts of one native class can carry different scripts, and with them different values to read
	var part_script : Script = influencer.get_script()
	var key : Variant = part_script if part_script else influencer.get_class()
	if stored_property_names.has(key): return stored_property_names[key]
	
	var names := PackedStringArray()
	for property : Dictionary in influencer.get_property_list():
		if (property.usage & PROPERTY_USAGE_STORAGE) != 0: names.append(property.name)
	
	stored_property_names[key] = names
	return names

func flight_model_fingerprint() -> int:
	if not aerobody: return 0
	
	var values : Array = [aerobody.mass, aerobody.center_of_mass]
	for node : Node in aerobody.find_children("*", "AeroInfluencer3D", true, false):
		var influencer := node as AeroInfluencer3D
		values.append(influencer.get_class())
		values.append(influencer.transform)
		for name : StringName in part_property_names(influencer):
			var value : Variant = influencer.get(name)
			#the configs are resources, which report their own changes rather than being read here
			if value is Resource: continue
			values.append(value)
	
	return hash(values)

#an undo or a redo is read back rather than trusted to have reported itself, and the sweeps are flown again only when what the
#aircraft is made of has actually moved, so undoing something else costs nothing
func _on_undo_redo() -> void:
	if not aerobody or not is_visible_in_tree(): return
	
	var model := flight_model_fingerprint()
	if model == swept_model: return
	
	swept_model = model
	queue_flight_model_changed()

#the sweeps in flight, and the copy of the aircraft the worker flies them against. the dock touches none of the copy until
#the run has landed, and the thread touches nothing of the dock: each chart reads the conditions it needs itself
var worker : SweepWorker
#the charts of the run in flight, in the order their answers are read, which is where their answers stay
var active_charts : Array = []
#set when a change arrived while a sweep was in flight, so the next one is asked for as soon as it lands
var worker_dirty := false

#the sheet drawn over the dock while the sweeps are flying, so it is clear the numbers are being worked out and that the
#settings under it are not to be touched until they land. the root stacks it over the panel, so it fills the dock wherever
#the editor moves the dock to
@onready var busy_sheet : ColorRect = %BusySheet

#raises or drops the sheet, which also swallows the clicks that would change the settings under it, and fades what is under it
#toward the panel behind it: nothing is laid over the page, so its gray is untouched and the charts are what recede into it
func set_busy(busy : bool) -> void:
	busy_sheet.visible = busy
	%Panel.modulate.a = busy_fade if busy else 1.0

#one pass over the aircraft: every chart of the open tab flown, its curves drawn, and the curves read back
func recalculate() -> void:
	recalculation_queued = false
	
	#with no aircraft named the dock keeps what it is showing rather than blanking it, which is what leaves the last
	#aircraft's results there to be read while another scene is open
	if not aerobody or not is_visible_in_tree(): return
	
	%AircraftName.text = aerobody.name
	
	#only the tab being looked at is flown: the other one keeps what it shows and catches up when it is opened, which is
	#what keeps a change to the aircraft from paying for a sweep nobody is reading
	var sweep_static : bool = %Tabs.current_tab == STATIC_TAB and static_stale
	var sweep_turn : bool = %Tabs.current_tab == PERFORMANCE_TAB and turn_performance_stale
	var sweep_altitude : bool = %Tabs.current_tab == ALTITUDE_TAB and altitude_stale
	#the response tests wait for the edits to settle, so dragging a part does not fly a step per frame
	var sweep_response : bool = %Tabs.current_tab == RESPONSE_TAB and response_stale \
		and Time.get_ticks_msec() - response_asked_msec >= RESPONSE_SETTLE_MSEC
	if not sweep_static and not sweep_turn and not sweep_altitude and not sweep_response: return
	
	#a sweep already in flight is left to finish rather than interrupted, and flown again as soon as it lands
	if worker.is_running():
		worker_dirty = true
		return
	
	start_sweeps(sweep_static, sweep_turn, sweep_altitude, sweep_response)

#the charts of the tab being looked at, in the order their answers are read: a chart runs after whatever it names
#in get_dependencies(), so the answer it asks for is already there
func tab_charts() -> Array:
	var found : Array = []
	_collect_charts(%Tabs.get_current_tab_control(), found)

	var ordered : Array = []
	for chart : Node in found:
		_run_first(chart, ordered)
	return ordered

func _collect_charts(node : Node, found : Array) -> void:
	if node.has_method("run_tests"): found.append(node)
	for child : Node in node.get_children():
		_collect_charts(child, found)

func _run_first(chart : Node, ordered : Array) -> void:
	if chart in ordered: return
	for dependency : Node in chart.get_dependencies():
		_run_first(dependency, ordered)
	ordered.append(chart)

#hands the open tab's charts to the worker, in the order their answers are read, and marks the tabs flown
func start_sweeps(runs_static : bool, runs_turn : bool, runs_altitude : bool, runs_response : bool) -> void:
	#what the sweeps are about to fly is kept, so an undo or a redo can be told apart from one that changed nothing
	swept_model = flight_model_fingerprint()
	
	active_charts = tab_charts()
	worker.begin(aerobody, altitude, density_at(altitude), pressure_at(altitude), active_charts)
	busy_since_msec = Time.get_ticks_msec()
	
	#the sweeps are marked fresh as they are handed over, so an edit arriving mid-flight marks them stale again
	if runs_static: static_stale = false
	if runs_turn: turn_performance_stale = false
	if runs_altitude: altitude_stale = false
	if runs_response: response_stale = false

#the run has landed: the copy goes away, every chart draws its answer, and the curves as drawn are read back
func finish_sweeps() -> void:
	worker.finish()

	for chart : Node in active_charts:
		chart.apply_results()
	for chart : Node in active_charts:
		chart.check_curves()
	active_charts = []
	
	if worker_dirty:
		worker_dirty = false
		queue_recalculate()

#the air the sweeps are flown in, asked for at the declared altitude or at any height the speed envelope is flown through. it
#comes from the atmosphere tables, and nothing about where the aircraft sits in the scene goes into it
func density_at(height : float) -> float:
	var density : float = AeroUnits.get_density_at_altitude(height)
	return density if density > 0.0 else SEA_LEVEL_DENSITY

func pressure_at(height : float) -> float:
	var pressure : float = AeroUnits.get_pressure_at_altitude(height)
	return pressure if pressure > 0.0 else SEA_LEVEL_PRESSURE

func sound_speed_at(height : float) -> float:
	return AeroUnits.get_speed_of_sound_at_pressure_and_density(pressure_at(height), density_at(height))

#the altitude ladder the speed envelope is flown over, with the air at each of its rungs
func altitude_ladder() -> AeroAltitudeSweeps.AltitudeLadder:
	var ladder := AeroAltitudeSweeps.AltitudeLadder.new()
	for index : int in altitude_steps:
		var height : float = remap(index, 0, altitude_steps - 1,
			AeroAltitudeSweeps.ENVELOPE_ALTITUDE_FLOOR, AeroAltitudeSweeps.ENVELOPE_ALTITUDE_CEILING)
		ladder.altitudes.append(height)
		ladder.densities.append(density_at(height))
		ladder.pressures.append(pressure_at(height))
		ladder.sound_speeds.append(sound_speed_at(height))
	return ladder


#control response

#the tab the response tests belong to, and how long a change to the aircraft has to sit before they are flown again, so dragging
#a part does not fly a step per frame
const RESPONSE_TAB := 1
const RESPONSE_SETTLE_MSEC := 400

#set when the aircraft changed under the tests, and when that change was last seen
var response_stale := true
var response_asked_msec := 0

#what the response tests are flown from, read off the tab's widgets on the main thread so a test never reads a widget from
#its own thread
var response_axis_name := "pitch"
var response_test_speed := 250.0
var response_pressure_count := 8
var response_skip_lowest := 0

#the button flies the tests without waiting for the edits to settle
func _on_response_run_pressed() -> void:
	response_stale = true
	response_asked_msec = 0
	queue_recalculate()

#opening the response tab flies its tests at once rather than waiting for the edits to settle
func _on_tab_changed(index : int) -> void:
	if index == RESPONSE_TAB: response_asked_msec = 0

#a change to what the tests are flown from marks them stale, and they are flown once the change has settled
func queue_response_tests() -> void:
	response_stale = true
	response_asked_msec = Time.get_ticks_msec()
	queue_recalculate()

func _on_response_axis_selected(index : int) -> void:
	response_axis_name = %ResponseAxis.get_item_text(index)
	queue_response_tests()

func _on_response_speed_changed(value : float) -> void:
	response_test_speed = value
	queue_response_tests()

func _on_response_pressures_changed(value : float) -> void:
	response_pressure_count = roundi(value)
	queue_response_tests()
	
func _on_response_skip_lowest_changed(value : float) -> void:
	response_skip_lowest = roundi(value)
	queue_response_tests()
	

#signal handlers

func _on_recalculate_button_pressed() -> void:
	#the button is the way to fly a sweep again once the dock can no longer tell its results are out of date, which is
	#what happens when a script is reloaded under it: the tab being looked at is marked stale and flown as it is
	match %Tabs.current_tab:
		STATIC_TAB: static_stale = true
		PERFORMANCE_TAB: turn_performance_stale = true
		ALTITUDE_TAB: altitude_stale = true
	queue_recalculate()

func _on_testing_speed_value_changed(value : float) -> void:
	test_speed = value

func _on_sweep_datapoints_value_changed(value : float) -> void:
	sweep_datapoints = int(value)

func _on_altitude_value_changed(value : float) -> void:
	altitude = value

func _on_altitude_steps_value_changed(value : float) -> void:
	altitude_steps = int(value)

func _on_altitude_samples_value_changed(value : float) -> void:
	altitude_datapoints = int(value)

func _on_load_limit_value_changed(value : float) -> void:
	load_limit = value

func _on_turn_datapoints_value_changed(value : float) -> void:
	turn_datapoints = int(value)
