@tool
extends MarginContainer
##The control response tab: its conditions, its charts and the row of breakdowns across the aircraft's own
##regime. The widgets say what the tests are flown from, the dock keeps what they say as fields so no test
##reads a widget from its own thread, and the charts take the room the dock leaves them.

func wind_tunnel() -> WindTunnelDock:
	var node : Node = self
	while node:
		if node is WindTunnelDock: return node
		node = node.get_parent()

	return null

func _ready() -> void:
	sync_conditions()

	#anything the tests are flown from asks for them again when it changes, once the change has settled
	%ResponseAxis.item_selected.connect(_on_response_axis_selected)
	%ResponseSpeed.value_changed.connect(_on_response_speed_changed)
	%ResponsePressures.value_changed.connect(_on_response_pressures_changed)
	%ResponseSkipLowest.value_changed.connect(_on_response_skip_lowest_changed)

#the dock's response fields read what the widgets say, which is also what happens when a value moves without
#its widget being touched: another aircraft is named, an export is edited in the inspector
func sync_conditions() -> void:
	var dock := wind_tunnel()
	dock.response_axis_name = %ResponseAxis.get_item_text(%ResponseAxis.selected)
	dock.response_test_speed = %ResponseSpeed.value
	dock.response_pressure_count = roundi(%ResponsePressures.value)
	dock.response_skip_lowest = roundi(%ResponseSkipLowest.value)

#the charts of the tab take the room the dock leaves them: the error chart and the breakdowns of the row
#stand taller than a grid chart, because the space between their curves is what they are read for
func fit() -> void:
	var dock := wind_tunnel()
	%ResponseGrid.columns = dock.graph_columns()
	var chart_size := dock.grid_chart_size()
	for child : Node in %ResponseGrid.get_children():
		if child is AeroGraph: child.custom_minimum_size = chart_size

	var tall_size := Vector2(dock.minimum_graph_width(), dock.response_chart_height())
	%ResponseErrorGraph.custom_minimum_size = tall_size
	%ResponseLoadTimeGraph.custom_minimum_size = tall_size

	#the row of breakdowns at different pressures stands the same height, and each keeps its share of the
	#dock's width
	var row_size := Vector2(dock.response_chart_width(), dock.response_chart_height())
	for cell : Node in %PressureCharts.get_children():
		var graph := cell.get_node_or_null("PressureGraph") as AeroGraph
		if graph: graph.custom_minimum_size = row_size

func _on_response_run_pressed() -> void:
	wind_tunnel().queue_response_run()

func _on_response_axis_selected(index : int) -> void:
	var dock := wind_tunnel()
	dock.response_axis_name = %ResponseAxis.get_item_text(index)
	dock.queue_response_tests()

func _on_response_speed_changed(value : float) -> void:
	var dock := wind_tunnel()
	dock.response_test_speed = value
	dock.queue_response_tests()

func _on_response_pressures_changed(value : float) -> void:
	var dock := wind_tunnel()
	dock.response_pressure_count = roundi(value)
	dock.queue_response_tests()

func _on_response_skip_lowest_changed(value : float) -> void:
	var dock := wind_tunnel()
	dock.response_skip_lowest = roundi(value)
	dock.queue_response_tests()
