@tool
extends MarginContainer
##The altitude tab: its conditions and its six charts, each drawn against altitude by the one script on the
##grid. The widgets say what the dock is flown at, the dock is flown at what the widgets say, and the charts
##take the room the dock leaves them.

func wind_tunnel() -> WindTunnelDock:
	var node : Node = self
	while node:
		if node is WindTunnelDock: return node
		node = node.get_parent()

	return null

func _ready() -> void:
	sync_conditions()

#the widgets read the dock's condition values back, which is what happens when a value moves without its
#widget being touched: an export is edited in the inspector
func sync_conditions() -> void:
	var dock := wind_tunnel()
	%AltitudeSteps.value = dock.altitude_steps
	%AltitudeSamples.value = dock.altitude_datapoints

#the charts of the tab take the room the dock leaves them
func fit() -> void:
	var dock := wind_tunnel()
	%AltitudeGrid.columns = dock.graph_columns()
	var chart_size := dock.grid_chart_size()
	for child : Node in %AltitudeGrid.get_children():
		if child is AeroGraph: child.custom_minimum_size = chart_size

func _on_altitude_steps_value_changed(value : float) -> void:
	wind_tunnel().altitude_steps = int(value)

func _on_altitude_samples_value_changed(value : float) -> void:
	wind_tunnel().altitude_datapoints = int(value)

func _on_recalculate_button_pressed() -> void:
	wind_tunnel().recalculate_current_tab()
