extends Node
## Checks showing the tracked devices that Home Assistant locates: the payload of the
## integration's subscription (tracking.py) fed to the tracking node, the life-size
## dots behind the "Tracked Devices" setting and the dots in the dollhouse. Run headless:
##   godot --headless res://test/lib/tracking/tracked_dots_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const Dollhouse = preload ("res://content/system/miniature/dollhouse.gd")
const TrackedMarkers = preload ("res://content/system/tracking/tracked_markers.gd")
const Tracking = preload ("res://content/system/tracking/tracking.gd")
const FloorPlan = preload ("res://lib/utils/floor_plan.gd")

var _failures := 0

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

static func _payload(targets: Dictionary) -> Dictionary:
	return {"targets": targets, "updated_at": "2026-12-02T10:00:00+00:00"}

const PHONE = {"name": "Nils Phone", "position": [7.0, 2.5], "radius": 0.8, "room": "Kitchen", "rooms": {"Kitchen": 0.82, "Living": 0.18}}
const WATCH = {"name": "Watch", "position": [1.0, 1.0], "radius": 0.5, "room": "Living", "rooms": {"Living": 1.0}}

func _ready():
	var settings = Store.settings.state
	var was_shown = settings.show_tracked_devices
	settings.show_tracked_devices = false

	# The dots: the house frame is where the floor plan's positions are.
	var frame = FloorPlan.get_house_frame(Store.house.state)

	# Life size, fed by Home Assistant
	var tracking = Tracking.new()
	add_child(tracking)
	# Fed by hand: the test's own HomeApi fails to connect and would clear it.
	HomeApi.on_disconnect.disconnect(tracking._disconnected)
	HomeApi.on_integration_ready.disconnect(tracking._subscribe)
	var room_markers: TrackedMarkers = tracking.markers
	_check(room_markers.xray&&room_markers.dot_height > Dollhouse.WALL_HEIGHT, "life-size dots at chest height, seen through walls")

	var updated = []
	var removed = []
	tracking.estimate_updated.connect(func(target, target_name, estimate): updated.append([target, target_name, estimate]))
	tracking.estimate_removed.connect(func(target): removed.append(target))

	tracking._on_tracking(_payload({"dev_phone": PHONE, "dev_watch": WATCH, "broken": {"name": "x", "position": [1]}}))
	_check(updated.size() == 2, "both devices passed on, the malformed one left out")
	var phone_update = updated.filter(func(u): return u[0] == "dev_phone")[0]
	_check(phone_update[1] == "Nils Phone" and phone_update[2].position == Vector2(7, 2.5) and phone_update[2].room == "Kitchen",
		"estimate passed on with the name, as Vector2")

	var life = room_markers._markers["dev_phone"]
	var expected = frame * Vector3(7, 0, 2.5)
	_check(Vector2(life.node.position.x, life.node.position.z).distance_to(Vector2(expected.x, expected.z)) < 0.001, "life-size dot where Home Assistant puts it")
	_check(is_equal_approx(life.node.position.y, 1.3), "at chest height")
	_check(life.label.text == "Nils Phone\nKitchen 82%", "label: %s" % life.label.text.replace("\n", " / "))

	_check(!life.node.visible, "hidden while the setting is off")
	settings.show_tracked_devices = true
	await get_tree().process_frame
	_check(life.node.visible, "shown when the setting is turned on")

	# The watch is lost: no scanner hears it anymore.
	tracking._on_tracking(_payload({"dev_phone": PHONE}))
	await get_tree().process_frame
	_check(removed == ["dev_watch"], "a device no longer sent is removed: %s" % [removed])
	_check(!room_markers._markers.has("dev_watch")&&room_markers._markers.has("dev_phone"), "only its dot goes: %s" % [room_markers._markers.keys()])

	# Someone an mmWave sensor sees, without a tracked device
	var someone = {"name": "", "kind": "mmwave", "position": [6.2, 0.8], "radius": 0.4, "room": "Kitchen", "rooms": {"Kitchen": 1.0}}
	tracking._on_tracking(_payload({"dev_phone": PHONE, "mmwave:radar:1": someone}))
	var anonymous = room_markers._markers.get("mmwave:radar:1")
	_check(anonymous != null and anonymous.label.text == "Someone\nKitchen", "someone without a tracked device: %s" % (anonymous.label.text.replace("\n", " / ") if anonymous else "missing"))
	_check(anonymous != null and anonymous.node.get_child(0).material_override.albedo_color == TrackedMarkers.ANONYMOUS_COLOR, "drawn grey")

	tracking._disconnected()
	await get_tree().process_frame
	_check(room_markers._markers.is_empty(), "disconnecting clears the dots")

	settings.show_tracked_devices = false
	await get_tree().process_frame

	# The dots in the dollhouse
	var dollhouse = Dollhouse.new()
	add_child(dollhouse)
	var tracked: TrackedMarkers = dollhouse.tracked
	var house_frame = Transform3D(Basis(Vector3.UP, PI / 2), Vector3(10, 0, 5))

	tracked.update_estimate("phone", "Nils Phone", {"position": Vector2(7, 2.5), "radius": 0.8, "rooms": {"Kitchen": 0.82, "Living": 0.18}, "room": "Kitchen"}, house_frame)
	dollhouse.set_view(1.0, 0.02, null)
	await get_tree().process_frame

	var marker = tracked._markers["phone"]
	expected = house_frame * Vector3(7, 0, 2.5)
	_check(Vector2(marker.node.position.x, marker.node.position.z).distance_to(Vector2(expected.x, expected.z)) < 0.001,
		"dot at the estimate in dollhouse coordinates: %s" % marker.node.position)
	_check(is_equal_approx(marker.node.position.y, tracked.dot_height)&&tracked.dot_height < Dollhouse.WALL_HEIGHT, "dot below the cut-away walls")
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
	_check(!marker.node.visible, "hidden once no update came for a while")

	tracked.update_estimate("phone", "Nils Phone", {"position": Vector2(1, 1), "radius": 0.5, "rooms": {"Living": 1.0}, "room": "Living"}, house_frame)
	await get_tree().process_frame
	var target = house_frame * Vector3(1, 0, 1)
	_check(marker.node.visible, "shown again with a new estimate")
	_check(Vector2(marker.node.position.x, marker.node.position.z).distance_to(Vector2(target.x, target.z)) > 0.5, "glides to the new estimate instead of jumping")

	tracked.remove("phone")
	_check(tracked._markers.is_empty(), "removed")

	# The same colors as the Home Assistant cards (trackedColor in the card), from Node.
	var card_colors = {"dev_phone": "59bfff", "dev_watch": "f273cc", "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6": "59bfff"}
	for id in card_colors:
		var color = TrackedMarkers.color_of(id).to_html(false)
		_check(color == card_colors[id], "%s has the card's color: %s" % [id, color])

	settings.show_tracked_devices = was_shown

	print("%d failures" % _failures)
	get_tree().quit(_failures)
