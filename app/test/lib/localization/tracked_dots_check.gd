extends Node
## Checks the Localizer end to end without Home Assistant (states pushed by hand) and
## the tracked devices' dots in the dollhouse. Run headless:
##   godot --headless res://test/lib/localization/tracked_dots_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const Localizer = preload ("res://lib/localization/localizer.gd")
const BleSensorModel = preload ("res://lib/localization/ble_sensor_model.gd")
const Dollhouse = preload ("res://content/system/miniature/dollhouse.gd")
const TrackedMarkers = preload ("res://content/system/tracking/tracked_markers.gd")
const Tracking = preload ("res://content/system/tracking/tracking.gd")

var _failures := 0

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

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

func _sensors() -> Array:
	var sensors = []
	for scanner in [["living_a", Vector3(0.5, 2, 0.5)], ["living_b", Vector3(4.5, 2, 3.5)], ["kitchen_a", Vector3(8.5, 2, 0.5)], ["kitchen_b", Vector3(5.5, 2, 3.5)]]:
		sensors.append(BleSensorModel.new(scanner[0], scanner[1], {"phone": "sensor.phone_distance_to_" + scanner[0]}))
	return sensors

func _ready():
	var localizer = Localizer.new()
	add_child(localizer)

	# A second setup started before the first finished wins.
	localizer.setup(PLAN, _sensors())
	var sensors = _sensors()
	var second = await localizer.setup(PLAN, sensors)
	_check(second == true, "the newer setup wins")
	_check(localizer.sensors == sensors, "the newer setup's sensors are used")
	_check(sensors.all(func(sensor): return sensor._walls.size() > 0), "wall grids prepared on the worker thread")

	# Phone in the kitchen at (7, 2.5): distances as Bermuda would report them, no noise.
	var phone = Vector2(7, 2.5)
	for sensor in sensors:
		var height = sensor.position.y - sensor.carry_height
		var distance = sqrt(phone.distance_squared_to(Vector2(sensor.position.x, sensor.position.z)) + height * height)
		var walls = localizer.geometry.count_walls(Vector2(sensor.position.x, sensor.position.z), phone)
		var reported = distance * pow(10.0, walls * 5.0 / (10.0 * sensor.attenuation))
		localizer.push_state(sensor, sensor.targets.phone, {"state": "%.2f" % reported})

	var estimates = []
	localizer.estimate_updated.connect(func(target, estimate): estimates.append([target, estimate]))
	for i in range(20):
		localizer.step(0.5)

	_check(estimates.size() == 20&&estimates[-1][0] == "phone", "one estimate per step for the phone")
	var estimate = estimates[-1][1]
	_check(estimate.room == "Kitchen", "phone in the kitchen: %s" % estimate.room)

	# The dots: the house frame is turned 90° and moved against the dollhouse.
	var dollhouse = Dollhouse.new()
	add_child(dollhouse)
	var tracked: TrackedMarkers = dollhouse.tracked
	var house_frame = Transform3D(Basis(Vector3.UP, PI / 2), Vector3(10, 0, 5))

	tracked.update_estimate("phone", "Nils Phone", {"position": Vector2(7, 2.5), "radius": 0.8, "rooms": {"Kitchen": 0.82, "Living": 0.18}, "room": "Kitchen"}, house_frame)
	dollhouse.set_view(1.0, 0.02, null)
	await get_tree().process_frame

	var marker = tracked._markers["phone"]
	var expected = house_frame * Vector3(7, 0, 2.5)
	_check(Vector2(marker.node.position.x, marker.node.position.z).distance_to(Vector2(expected.x, expected.z)) < 0.001,
		"dot at the estimate in dollhouse coordinates: %s" % marker.node.position)
	_check(is_equal_approx(marker.node.position.y, tracked.dot_height)&&tracked.dot_height < Dollhouse.WALL_HEIGHT, "dot below the cut-away walls")
	_check(marker.label.text == "Nils Phone\nKitchen 82%", "label: %s" % marker.label.text.replace("\n", " / "))
	_check(marker.node.visible&&marker.label.visible, "shown when zoomed in")

	dollhouse.set_view(1.0, 0.005, null)
	_check(marker.node.visible&&!marker.label.visible, "label hidden when zoomed out")

	dollhouse.set_view(0.2, 0.02, null)
	_check(!marker.node.visible, "hidden while the walls grow")

	dollhouse.set_view(1.0, 0.02, [Vector3(100, 0, 100), Vector3.UP, 1.0])
	_check(!marker.node.visible, "hidden off the map's disc")

	dollhouse.set_view(1.0, 0.02, null)
	marker.updated -= TrackedMarkers.STALE_AFTER + 1
	await get_tree().process_frame
	_check(!marker.node.visible, "hidden once the device is lost")

	tracked.update_estimate("phone", "Nils Phone", {"position": Vector2(1, 1), "radius": 0.5, "rooms": {"Living": 1.0}, "room": "Living"}, house_frame)
	await get_tree().process_frame
	var target = house_frame * Vector3(1, 0, 1)
	_check(marker.node.visible, "shown again with a new estimate")
	_check(Vector2(marker.node.position.x, marker.node.position.z).distance_to(Vector2(target.x, target.z)) > 0.5, "glides to the new estimate instead of jumping")

	tracked.clear()
	_check(tracked._markers.is_empty(), "cleared")

	# Life size in the room, behind the "Tracked Devices" setting.
	var settings = Store.settings.state
	var was_shown = settings.show_tracked_devices
	settings.show_tracked_devices = false

	var tracking = Tracking.new()
	add_child(tracking)
	var room_markers: TrackedMarkers = tracking.markers
	_check(room_markers.xray&&room_markers.dot_height > Dollhouse.WALL_HEIGHT, "life-size dots at chest height, seen through walls")

	var received = []
	tracking.estimate_updated.connect(func(target, target_name, estimate): received.append([target, target_name]))
	tracking.localizer = localizer
	localizer.target_names = {"phone": "Nils Phone"}
	tracking._on_estimate("phone", {"position": Vector2(7, 2.5), "radius": 0.8, "rooms": {"Kitchen": 1.0}, "room": "Kitchen"})
	_check(received == [["phone", "Nils Phone"]], "estimates passed on to the Map View with the name")

	var life = room_markers._markers["phone"]
	_check(!life.node.visible, "hidden while the setting is off")
	settings.show_tracked_devices = true
	await get_tree().process_frame
	_check(life.node.visible, "shown when the setting is turned on")
	_check(is_equal_approx(life.node.position.y, 1.3), "at chest height")
	settings.show_tracked_devices = false
	await get_tree().process_frame
	_check(!life.node.visible, "hidden again when it is turned off")

	settings.show_tracked_devices = was_shown

	print("%d failures" % _failures)
	get_tree().quit(_failures)
