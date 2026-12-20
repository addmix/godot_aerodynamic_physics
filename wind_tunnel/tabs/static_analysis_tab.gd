@tool
extends ScrollContainer
##The static analysis tab: its conditions, its charts and its metrics panel. The widgets say what the dock is
##flown at, the dock is flown at what the widgets say, and the charts take the room the dock leaves them.
##What each chart draws is its own script's business.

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
	%TestingSpeed.value = dock.test_speed
	%StaticAltitude.value = dock.altitude
	%SweepDatapoints.value = dock.sweep_datapoints

#the charts of the tab take the room the dock leaves them
func fit() -> void:
	var dock := wind_tunnel()
	%GraphGrid.columns = dock.graph_columns()
	var chart_size := dock.grid_chart_size()
	for child : Node in %GraphGrid.get_children():
		if child is AeroGraph: child.custom_minimum_size = chart_size

func _on_testing_speed_value_changed(value : float) -> void:
	wind_tunnel().test_speed = value

func _on_altitude_value_changed(value : float) -> void:
	wind_tunnel().altitude = value

func _on_sweep_datapoints_value_changed(value : float) -> void:
	wind_tunnel().sweep_datapoints = int(value)

func _on_recalculate_button_pressed() -> void:
	wind_tunnel().recalculate_current_tab()
