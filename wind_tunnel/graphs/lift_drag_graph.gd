@tool
extends AeroGraphTest
##The lift, drag and lift/drag ratio against angle of attack, and the numbers the static analysis is read off.
##This chart flies the alpha sweep that the pitch moments, roll moments and drag polar charts read, so it runs
##first among them.

var sweep : AeroSweeps.AlphaSweep
var metrics : AeroSweeps.StaticMetrics
var reference : TestAirframe.ReferenceDimensions

func run_tests(airframe : TestAirframe) -> void:
	var dock := wind_tunnel()
	var density := dock.density_at(dock.altitude)
	var pressure := dock.pressure_at(dock.altitude)

	#the dimensions the coefficients are taken against: the ones set by hand are kept, the zeros measured
	reference = airframe.measure_reference_dimensions(dock.reference_dimensions())

	#the static sweeps leave the throttle closed, so the aircraft is put in the state that command holds it in
	#before it is flown
	airframe.reset_control_axes()
	airframe.settle_controls()

	sweep = AeroSweeps.fly_alpha_sweep(airframe, dock.test_speed, density, pressure, dock.sweep_datapoints, reference)
	metrics = AeroSweeps.measure_metrics(airframe, sweep, dock.test_speed, density, reference)

func apply_results() -> void:
	var dock := wind_tunnel()

	#the copy measured the dimensions if they were not set by hand, and the panel reports the ones it came to
	dock.reference_area = reference.area
	dock.reference_span = reference.span
	dock.reference_chord = reference.chord

	clear_curves()
	if sweep == null: return

	add_curve(sweep.lift, CURVE_COLORS[0], "CL")
	add_curve(sweep.drag, CURVE_COLORS[1], "CD")
	#the lift to drag ratio is drawn against the full height of the graph rather than the coefficient scale, so
	#it is added on its own and says so
	var ratio_curve := add_curve(sweep.ratio, CURVE_COLORS[2], "L/D")
	ratio_curve.normalize_y = true

	update_metrics(dock)

#the numbers the metrics panel is read off, blank until the sweep says otherwise
func update_metrics(dock : WindTunnelDock) -> void:
	blank_labels([%SpeedValue, %PressureValue, %AreaValue, %SpanValue, %ChordValue, %LiftMaxValue, %RatioValue, %GlideValue, %SinkValue, %StiffnessValue, %MarginValue])

	%SpeedValue.text = "%.0f m/s" % dock.test_speed
	%PressureValue.text = "%.1f kPa" % (metrics.dynamic_pressure / 1000.0)
	%AreaValue.text = "%.2f m²" % dock.reference_area
	%SpanValue.text = "%.2f m" % dock.reference_span
	%ChordValue.text = "%.2f m" % dock.reference_chord

	if not is_nan(metrics.lift_max):
		%LiftMaxValue.text = "%.3f (at %.1f°)" % [metrics.lift_max, metrics.lift_max_alpha]
	if not is_nan(metrics.ratio):
		%RatioValue.text = "%.2f (at %.1f°)" % [metrics.ratio, metrics.ratio_alpha]
	if not is_nan(metrics.glide_speed):
		%GlideValue.text = "%.1f m/s" % metrics.glide_speed
	if not is_nan(metrics.sink_rate):
		%SinkValue.text = "%.1f m/s" % metrics.sink_rate
	if not is_nan(metrics.stiffness):
		%StiffnessValue.text = "%.3f" % metrics.stiffness
	if not is_nan(metrics.margin):
		%MarginValue.text = "%.1f %% chord" % metrics.margin
