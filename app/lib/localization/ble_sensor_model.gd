extends "./sensor_model.gd"
## A Bermuda BLE scanner (ESPHome proxy, Shelly, ...) placed in the house.
##
## Bermuda turns the RSSI a scanner hears into a distance with the log-distance path
## loss model: distance = 10 ^ ((ref_power - rssi) / (10 * attenuation)). We turn
## its "Distance to <scanner>" sensors back into signal strength and compare that to
## what a device at each particle would give, in dB, where RSSI noise is roughly
## Gaussian. Unlike Bermuda we know the walls in between and add their loss.
##
## ref_power cancels out, only differences in dB matter. [member attenuation] must be
## the one Bermuda is configured with, it undoes Bermuda's conversion.

## Bermuda's "attenuation" setting (path loss exponent).
var attenuation := 3.0

## Extra loss per wall in dB. Calibrate it, interior walls are typically 3-10 dB.
var wall_loss := 5.0

## Standard deviation of the RSSI noise in dB, after Bermuda's smoothing.
var sigma := 6.0

## Fixed offset of this scanner in dB (antenna, enclosure). Calibrate it per scanner.
var offset := 0.0

## Bermuda's "max radius": beyond it a scanner reports the device as unknown.
var max_distance := 20.0

## Height at which tracked devices are carried (phone in a pocket, watch).
var carry_height := 1.0

## Tracked device -> its Bermuda "Distance to <this scanner>" entity.
var targets := {}

var _walls: PackedByteArray
var _entity_targets := {}

func _init(scanner_id: String, scanner_position: Vector3, target_entities: Dictionary):
	id = scanner_id
	position = scanner_position
	targets = target_entities

	for target in targets:
		_entity_targets[targets[target]] = target

func prepare(floor_geometry: FloorGeometry) -> void:
	super.prepare(floor_geometry)
	_walls = geometry.get_wall_grid(Vector2(position.x, position.z))

func get_entities() -> Array[String]:
	var entities: Array[String] = []
	entities.assign(targets.values())
	return entities

func read(entity_id: String, state: Dictionary, now: float):
	if !_entity_targets.has(entity_id):
		return null

	var value = str(state.get("state", ""))

	# Bermuda reports unknown / unavailable once the scanner lost the device.
	var distance = float(value) if value.is_valid_float() else null

	return {"target": _entity_targets[entity_id], "time": now, "value": distance}

func log_likelihood(point: Vector2, reading: Dictionary) -> float:
	var predicted = predict_db(point)

	if reading.value == null:
		# Not heard: likely if the predicted signal is below what Bermuda still reports.
		var threshold = _distance_to_db(max_distance)
		return _log_normal_cdf((threshold - predicted) / sigma)

	var residual = _distance_to_db(float(reading.value)) - predicted
	return -0.5 * (residual / sigma) * (residual / sigma)

## Signal strength in dB (relative to ref_power) a device at [param point] would give.
func predict_db(point: Vector2) -> float:
	var height = position.y - carry_height
	var distance = sqrt(point.distance_squared_to(Vector2(position.x, position.z)) + height * height)
	var walls = geometry.grid_value(_walls, point)

	return _distance_to_db(distance) - walls * wall_loss + offset

func _distance_to_db(distance: float) -> float:
	return -10.0 * attenuation * log(maxf(distance, 0.1)) / log(10.0)

## log(Phi(x)) with the logistic approximation of the normal CDF; GDScript has no erf.
static func _log_normal_cdf(x: float) -> float:
	var z = -1.702 * x
	# log(1 / (1 + e^z)) without overflowing for large z.
	return -(z + log(1.0 + exp(-z))) if z > 0.0 else -log(1.0 + exp(z))
