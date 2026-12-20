extends RefCounted
class_name AeroAltitudeSweeps
##The altitude ladder: what the aircraft does at every altitude the dock handed over, so the numbers that change
##with height are read at once rather than one altitude at a time.

#the ladder of altitudes the speed envelope is flown through, with the air at each of them, handed over by the dock
const ENVELOPE_ALTITUDE_FLOOR := 0.0
const ENVELOPE_ALTITUDE_CEILING := 15000.0
const ENVELOPE_ALTITUDE_STEPS := 13

#the altitudes the sweep is flown at, and the air at each of them
class AltitudeLadder:
	var altitudes := PackedFloat64Array()
	var densities := PackedFloat64Array()
	var pressures := PackedFloat64Array()
	var sound_speeds := PackedFloat64Array()

#what the aircraft does at every altitude: one curve per number, and the height it stops climbing at
class AltitudeSweep:
	var speed := PackedVector2Array()
	var load := PackedVector2Array()
	var turn_rate := PackedVector2Array()
	var radius := PackedVector2Array()
	var sustained := PackedVector2Array()
	var climb := PackedVector2Array()
	var ceiling := NAN


#what the aircraft does at every altitude the ladder names, so the numbers that change with height are read at
#once rather than one altitude at a time
static func altitude_sweep(airframe : TestAirframe, ladder : AltitudeLadder, load_limit : float, points : int) -> AltitudeSweep:
	var sweep := AltitudeSweep.new()
	if not airframe.body: return sweep

	var weight : float = airframe.body.mass * AeroSweeps.GRAVITY
	if weight <= 0.0: return sweep

	var held := airframe.hold_open_throttle()

	for index : int in ladder.altitudes.size():
		var height : float = ladder.altitudes[index]
		var height_density : float = ladder.densities[index]
		var height_pressure : float = ladder.pressures[index]
		var height_sound : float = ladder.sound_speeds[index]

		#the fastest level flight there, which is also the bound the turn numbers are read inside
		var fastest : float = AeroAnalysis.level_speed(airframe, height_density, height_pressure, height_sound, weight)
		var columns := altitude_columns(airframe, height_density, height_pressure, height_sound, weight, fastest, load_limit, points)

		#the best climb there, which is the most power level flight has left over at any speed, read off a curve
		#through the three columns around the best of them rather than off whichever column fell nearest it
		var powers := PackedFloat64Array()
		var best := -1
		for column_index : int in columns.size():
			powers.append(columns[column_index].level_power)
			if is_nan(powers[column_index]): continue
			if best < 0 or powers[column_index] > powers[best]: best = column_index
		var climb := NAN
		if best >= 0: climb = AeroSweeps.refined_extreme(columns, powers, best, false).y

		#a height with no climb left is the last one the sweep flies: the aircraft cannot hold level flight above
		#it, so the numbers up there would describe a flight it cannot make
		if not is_finite(climb) or climb <= 0.0:
			sweep.climb.append(Vector2(0.0 if not is_finite(climb) else climb, height))
			break

		#what the aircraft does there, now that it is known it can fly there at all
		if not is_nan(fastest): sweep.speed.append(Vector2(fastest / height_sound, height))

		var metrics := AeroSweeps.turn_metrics(airframe, columns, height_density, height_pressure, height_sound, weight, load_limit)
		if not is_nan(metrics.corner.rate): sweep.turn_rate.append(Vector2(metrics.corner.rate, height))

		var load := peak_load(columns, load_limit)
		if load > 0.0: sweep.load.append(Vector2(load, height))

		if not is_nan(metrics.tightest.meters): sweep.radius.append(Vector2(metrics.tightest.meters, height))
		if not is_nan(metrics.sustained.rate): sweep.sustained.append(Vector2(metrics.sustained.rate, height))

		sweep.climb.append(Vector2(climb, height))

	airframe.restore_throttle(held)
	sweep.ceiling = climb_ceiling(sweep.climb)
	return sweep

#the height the aircraft can no longer climb at, read where the best climb rate crosses nothing between the two
#altitudes either side of it. an aircraft still climbing at the top of the ladder reaches higher than the ladder
#goes, which is reported as NAN rather than as the ladder's own top
static func climb_ceiling(climb : PackedVector2Array) -> float:
	if climb.is_empty(): return NAN

	#nothing is left to climb with at the lowest altitude either, so the ceiling reported is the ground it was
	#read at
	if climb[0].x <= 0.0: return climb[0].y

	for index : int in climb.size() - 1:
		var here : Vector2 = climb[index]
		var next : Vector2 = climb[index + 1]
		if next.x > 0.0: continue
		return lerpf(here.y, next.y, here.x / (here.x - next.x))

	return NAN

#the coarse turn sweep one altitude is read at, which is what the numbers that change with height are taken from
static func altitude_columns(airframe : TestAirframe, density : float, pressure : float, sound_speed : float,
		weight : float, fastest : float, load_limit : float, points : int) -> Array[AeroSweeps.TurnColumn]:
	var columns : Array[AeroSweeps.TurnColumn] = []
	var span := AeroSweeps.turn_mach_range(airframe, density, pressure, sound_speed, weight, fastest)

	#the height curves are read off the columns, so their angles of attack are what decides how steady the zero
	#power crossing they report is: sixteen samples cost a third of a column each and take the step out of them
	var samples : int = maxi(points, 16)
	for index : int in points:
		var mach : float = lerpf(span.x, span.y, index / float(points - 1))
		columns.append(AeroSweeps.turn_performance_column(airframe, mach, density, pressure, sound_speed, weight, load_limit, samples))

	#the corner is solved between the two columns either side of it rather than flown in on, so the steps above
	#are all this sweep needs. they are handed over in Mach order, which is what lets that crossing be read off them
	columns.sort_custom(sort_by_mach)
	return columns

#one column ahead of another in Mach
static func sort_by_mach(first : AeroSweeps.TurnColumn, second : AeroSweeps.TurnColumn) -> bool:
	return first.mach < second.mach

#the most load factor the wing and the limit allow anywhere in this sweep: the limit itself wherever it binds,
#and otherwise the peak of a curve through the three columns the wing holds the most at
static func peak_load(columns : Array[AeroSweeps.TurnColumn], load_limit : float) -> float:
	var peak := 0.0
	for column : AeroSweeps.TurnColumn in columns:
		peak = maxf(peak, column.limit_load)
		if column.held_load >= load_limit: return load_limit

	return AeroSweeps.stall_corner(columns).load if not columns.is_empty() else peak
