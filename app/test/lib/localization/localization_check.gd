extends Node
## Checks the BLE localization on a simulated house: a living room and a kitchen
## sharing a wall with a door in it, two Bermuda scanners per room. Readings are
## made the way Bermuda makes them, with walls and noise. Run headless:
##   godot --headless res://test/lib/localization/localization_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const FloorGeometry = preload ("res://lib/localization/floor_geometry.gd")
const BleSensorModel = preload ("res://lib/localization/ble_sensor_model.gd")
const ParticleFilter = preload ("res://lib/localization/particle_filter.gd")

## The simulated world: walls are a bit stronger than the model assumes.
const TRUE_WALL_LOSS = 7.0
const NOISE_DB = 4.0
const STEP = 0.5

var _failures := 0
var _rng := RandomNumberGenerator.new()

const PLAN = {
	"rooms": [
		{"name": "Living", "height": 2.5, "polygon": [[0, 0], [5, 0], [5, 4], [0, 4]]},
		{"name": "Kitchen", "height": 2.5, "polygon": [[5, 0], [9, 0], [9, 4], [5, 4]]},
	],
	"doors": [
		{"id": 1, "rooms": ["Living", "Kitchen"],
			"room1": [[5, 0, 1.5], [5, 2, 2.5]], "room2": [[5, 0, 1.5], [5, 2, 2.5]]},
	],
}

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

func _scanner(scanner_id: String, position: Vector3, geometry: FloorGeometry) -> BleSensorModel:
	var sensor = BleSensorModel.new(scanner_id, position, {"phone": "sensor.phone_distance_to_" + scanner_id})
	sensor.prepare(geometry)
	return sensor

## What Bermuda would report for a phone at [param point]: a distance, or null if lost.
func _bermuda_distance(sensor: BleSensorModel, geometry: FloorGeometry, point: Vector2):
	var height = sensor.position.y - sensor.carry_height
	var distance = sqrt(point.distance_squared_to(Vector2(sensor.position.x, sensor.position.z)) + height * height)
	var walls = geometry.count_walls(Vector2(sensor.position.x, sensor.position.z), point)

	var db = -10.0 * sensor.attenuation * log(distance) / log(10.0) - walls * TRUE_WALL_LOSS + _rng.randfn(0.0, NOISE_DB)
	var reported = pow(10.0, -db / (10.0 * sensor.attenuation))

	return reported if reported <= sensor.max_distance else null

func _readings(sensors: Array, geometry: FloorGeometry, point: Vector2) -> Array:
	var readings = []
	for sensor in sensors:
		readings.append({"sensor": sensor, "reading": {"target": "phone", "time": 0.0, "value": _bermuda_distance(sensor, geometry, point)}})
	return readings

## Runs the filter with the phone following [param path] (one point per step).
func _track(sensors: Array, geometry: FloorGeometry, path: Array) -> Dictionary:
	var particle_filter = ParticleFilter.new(geometry, 7)
	for point in path:
		particle_filter.predict(STEP)
		particle_filter.update(_readings(sensors, geometry, point), STEP / 2.0)
	return particle_filter.estimate()

func _ready():
	_rng.seed = 42
	var geometry = FloorGeometry.from_floor_plan(PLAN)

	_check(geometry.count_walls(Vector2(2, 0.5), Vector2(8, 0.5)) == 1, "the shared wall counts once")
	_check(geometry.count_walls(Vector2(2, 2), Vector2(8, 2)) == 0, "the door opening is no wall")
	_check(geometry.count_walls(Vector2(-1, 0.5), Vector2(8, 0.5)) == 2, "outer wall and shared wall")
	_check(!geometry.can_move(Vector2(4.9, 0.5), Vector2(5.1, 0.5)), "can't step through the wall")
	_check(geometry.can_move(Vector2(4.9, 2), Vector2(5.1, 2)), "can step through the door")
	_check(!geometry.can_move(Vector2(8.9, 2), Vector2(9.1, 2)), "can't step outside")

	var sensors = [
		_scanner("living_a", Vector3(0.5, 2.0, 0.5), geometry),
		_scanner("living_b", Vector3(4.5, 2.0, 3.5), geometry),
		_scanner("kitchen_a", Vector3(8.5, 2.0, 0.5), geometry),
		_scanner("kitchen_b", Vector3(5.5, 2.0, 3.5), geometry),
	]

	var near = sensors[0].log_likelihood(Vector2(1, 1), {"value": null})
	var far = sensors[0].log_likelihood(Vector2(30, 30), {"value": null})
	_check(far > near, "'not heard' points away from the scanner (%.2f > %.2f)" % [far, near])

	var start = Time.get_ticks_msec()
	var resting = []
	for i in range(20):
		resting.append(Vector2(7, 2.5))
	var estimate = _track(sensors, geometry, resting)
	var error = estimate.position.distance_to(Vector2(7, 2.5))
	_check(estimate.room == "Kitchen", "resting in the kitchen: %s, %d%%" % [estimate.room, estimate.rooms.get(estimate.room, 0) * 100])
	_check(error < 1.5, "resting in the kitchen: %.2f m off, spread %.2f m" % [error, estimate.radius])
	print("      20 steps took %d ms" % (Time.get_ticks_msec() - start))

	# Next to the shared wall, right below the living room's scanner on the other side.
	var by_wall = []
	for i in range(20):
		by_wall.append(Vector2(5.5, 3.2))
	estimate = _track(sensors, geometry, by_wall)
	_check(estimate.room == "Kitchen", "kitchen side of the shared wall: %s, %d%%" % [estimate.room, estimate.rooms.get(estimate.room, 0) * 100])

	# Walking from the living room through the door into the kitchen, then staying.
	var walk = []
	for i in range(10):
		walk.append(Vector2(1.5, 1.5))
	for i in range(13):
		walk.append(Vector2(1.5, 1.5).lerp(Vector2(7.5, 2), i / 12.0))
	for i in range(8):
		walk.append(Vector2(7.5, 2))
	estimate = _track(sensors, geometry, walk)
	error = estimate.position.distance_to(Vector2(7.5, 2))
	_check(estimate.room == "Kitchen", "walked into the kitchen: %s, %d%%" % [estimate.room, estimate.rooms.get(estimate.room, 0) * 100])
	_check(error < 1.5, "walked into the kitchen: %.2f m off" % error)

	print("%d failures" % _failures)
	get_tree().quit(_failures)
