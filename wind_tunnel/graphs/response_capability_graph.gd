@tool
extends AeroGraphTest
##The most load the wing can hold at each speed in this air, against the limit it is asked to pull. The corner
##where the wing first holds the limit is marked in white, which is the color the row puts on it: below it the
##wing cannot reach the limit at all, whatever the gains are. Drawn from the response measurement.

var response : AeroGraphTest

func get_dependencies() -> Array:
	response = %ResponseEffectivenessGraph
	return [response]

func apply_results() -> void:
	clear_curves()
	clear_rules()
	clear_labels()
	clear_markers()

	var result : ControlResponse.ResponseResult = response.result
	#no control or no assist means there is nothing to draw
	if result == null or not result.has_control or result.chosen == null: return

	var limit : float = result.chosen.g_limit

	#the ceiling a pilot actually gets: the wing below the corner, and the declared limit above it, which is
	#what keeps the wing's own figures (eighty-odd g at the top of the speed range) from squashing the limit
	#into the foot of the chart
	var held := PackedVector2Array()
	var corner := Vector2.ZERO
	var reaches := false
	for point : Vector2 in result.load_ceiling:
		if limit > 0.0 and not reaches and point.y >= limit:
			reaches = true
			corner = Vector2(point.x, limit)
		held.append(Vector2(point.x, minf(point.y, limit) if limit > 0.0 else point.y))

	add_curve(held, Color(1, 1, 1, 0.8), "Max load")
	if limit <= 0.0: return

	add_y_rule(limit, BOUNDARY_COLOR)
	var shown := visible_bounds()
	add_label("%.1f g limit" % limit, Vector2(shown.end.x, limit), Vector2(1.0, 0.0), HORIZONTAL_ALIGNMENT_RIGHT)

	if reaches: add_marker(corner, "Holds the limit", "%.1f m/s" % corner.x, Color(1, 1, 1))
