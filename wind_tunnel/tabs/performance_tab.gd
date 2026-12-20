@tool
extends MarginContainer
##The turn performance tab: its conditions, its chart with the strip of numbers under it, and the
##acceleration chart beside it. The widgets say what the dock is flown at, the dock is flown at what the
##widgets say, and the charts take the room the dock leaves them.

func wind_tunnel() -> WindTunnelDock:
	var node : Node = self
	while node:
		if node is WindTunnelDock: return node
		node = node.get_parent()

	return null

func _ready() -> void:
	sync_conditions()

#the widgets read the dock's condition values back, which is what happens when a value moves without its
#widget being touched: another aircraft is named, an export is edited in the inspector
func sync_conditions() -> void:
	var dock := wind_tunnel()
	%TurnAltitude.value = dock.altitude
	%LoadLimit.value = dock.load_limit
	%TurnPoints.value = dock.turn_datapoints

#the charts of the tab take the room the dock leaves them: the turn chart keeps its share of the dock's
#height, so the grid under it is what scrolls rather than the chart shrinking with it
func fit() -> void:
	var dock := wind_tunnel()
	%TurnMetrics.columns = dock.turn_metrics_columns()
	%TurnPerformanceGraph.custom_minimum_size.y = dock.turn_chart_height()

	%PerformanceGrid.columns = dock.graph_columns()
	var chart_size := dock.grid_chart_size()
	for child : Node in %PerformanceGrid.get_children():
		if child is AeroGraph: child.custom_minimum_size = chart_size

func _on_altitude_value_changed(value : float) -> void:
	wind_tunnel().altitude = value

func _on_load_limit_value_changed(value : float) -> void:
	wind_tunnel().load_limit = value

func _on_turn_datapoints_value_changed(value : float) -> void:
	wind_tunnel().turn_datapoints = int(value)

func _on_recalculate_button_pressed() -> void:
	wind_tunnel().recalculate_current_tab()
