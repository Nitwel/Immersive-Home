extends Node
## Checks finding Bermuda scanners among the placed devices, including a device card
## whose device is marked elsewhere, through FloorPlan.build with a house frame that
## differs from tracking space. Run headless:
##   godot --headless res://test/lib/localization/scanner_discovery_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const ScannerDiscovery = preload ("res://lib/localization/scanner_discovery.gd")
const FloorPlan = preload ("res://lib/utils/floor_plan.gd")
const DeviceCardScene = preload ("res://content/entities/device_card/device_card.tscn")

var _failures := 0

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

const DEVICES = [
	{"id": "dev_kitchen", "name": "Kitchen Proxy", "entities": [{"id": "sensor.kitchen_proxy_uptime", "name": "Kitchen Proxy Uptime"}]},
	{"id": "dev_tv", "name": "TV Proxy", "entities": [{"id": "sensor.tv_proxy_uptime", "name": "TV Proxy Uptime"}]},
	{"id": "dev_plug", "name": "Hallway Plug", "entities": [{"id": "switch.hallway_plug", "name": "Hallway Plug"}]},
	{"id": "dev_unplaced", "name": "Garage Proxy", "entities": []},
	{"id": "dev_lamp", "name": "Lamp", "entities": [{"id": "light.lamp", "name": "Lamp"}]},
	{"id": "dev_phone", "name": "Nils Phone", "entities": [
		{"id": "sensor.nils_phone_area", "name": "Nils Phone Area"},
		{"id": "sensor.nils_phone_distance_to_kitchen_proxy", "name": "Nils Phone Distance to Kitchen Proxy"},
		{"id": "sensor.nils_phone_unfiltered_distance_to_kitchen_proxy", "name": "Nils Phone Unfiltered Distance to Kitchen Proxy"},
		{"id": "sensor.nils_phone_distance_to_tv_proxy", "name": "Nils Phone Distance to TV Proxy"},
		{"id": "sensor.nils_phone_distance_to_hallway_plug", "name": null},
		{"id": "sensor.nils_phone_distance_to_garage_proxy", "name": "Nils Phone Distance to Garage Proxy"},
	]},
	{"id": "dev_watch", "name": "Watch", "entities": [
		{"id": "sensor.watch_distance_to_kitchen_proxy", "name": "Watch Distance to Kitchen Proxy"},
	]},
]

func _ready():
	_check(ScannerDiscovery.slug("Küche  Proxy (2)") == "k_che_proxy_2", "slug")
	_check(ScannerDiscovery.scanner_slug_of("sensor.a_distance_to_b_c", null) == "b_c", "scanner from the entity id")
	_check(ScannerDiscovery.scanner_slug_of("sensor.a_unfiltered_distance_to_b", null) == "", "unfiltered skipped")
	_check(ScannerDiscovery.scanner_slug_of("sensor.x", "Phone Distance to Office") == "office", "scanner from the name")

	# Tracking space differs from the house frame: the house frame is turned 90° and moved.
	var house_frame = Transform3D(Basis(Vector3.UP, PI / 2), Vector3(10, 0, 5))

	# The TV proxy's card hangs on a wall facing +X (yawed 90°), the device sits 1 m
	# behind the card and 0.8 m lower: offset (0, -0.8, -1) in the card's frame.
	var card_rotation = Vector3(0, PI / 2, 0)
	var card_position = Vector3(11, 1.5, 6)
	var tv_offset = Vector3(0, -0.8, -1)
	var tv_world = card_position + Basis.from_euler(card_rotation) * tv_offset

	var state = {
		"house_frame_fixed": true,
		"house_frame": house_frame,
		"align_position1": Vector3(),
		"align_position2": Vector3(1, 0, 0),
		"map_heading": 0.0,
		"qr_text": "",
		"rooms": [],
		"doors": [],
		"entities": [
			{"id": "device_card.dev_kitchen", "room": "Kitchen", "position": Vector3(12, 2, 4), "rotation": Vector3(), "scale": 1.0, "interface": null},
			# Also placed as a single entity: the card wins.
			{"id": "sensor.kitchen_proxy_uptime", "room": "Kitchen", "position": Vector3(0, 0, 0), "rotation": Vector3(), "scale": 1.0, "interface": null},
			{"id": "device_card.dev_tv", "room": "Living", "position": card_position, "rotation": card_rotation, "scale": 2.0, "interface": null,
				"options": {"device_offset": [tv_offset.x, tv_offset.y, tv_offset.z]}},
			{"id": "switch.hallway_plug", "room": "Hallway", "position": Vector3(9, 0.3, 7), "rotation": Vector3(), "scale": 1.0, "interface": null},
			{"id": "light.lamp", "room": "Living", "position": Vector3(9, 1, 9), "rotation": Vector3(), "scale": 1.0, "interface": null},
		],
	}

	state.entities.append({"id": "device_card.dev_lamp", "room": "Living", "position": Vector3(9, 1, 8), "rotation": Vector3(), "scale": 1.0, "interface": null,
		"options": {"title": "Lamp", "children": [{"id": "light.lamp"}, {"id": "sensor.lamp_power", "interface": "sensor"}]}})

	var plan = FloorPlan.build(state)
	var lamp_card = plan.entities.filter(func(entity): return entity.id == "device_card.dev_lamp")[0]
	_check(lamp_card.get("children") == ["light.lamp", "sensor.lamp_power"], "floor plan lists a device card's children for the Home Assistant cards")
	_check(!plan.entities.filter(func(entity): return entity.id == "device_card.dev_kitchen")[0].has("children"), "no children on a card without options")

	var scanners = ScannerDiscovery.discover(plan, DEVICES)
	var by_id = {}
	for scanner in scanners:
		by_id[scanner.device_id] = scanner

	_check(by_id.keys().size() == 3, "three placed scanners found: %s" % [by_id.keys()])
	_check(!by_id.has("dev_unplaced"), "a scanner that isn't placed is left out")
	_check(!by_id.has("dev_lamp"), "a device without distance sensors is no scanner")

	var to_house = house_frame.affine_inverse()

	var kitchen = by_id.get("dev_kitchen", {})
	_check(kitchen.get("position", Vector3.INF).is_equal_approx(to_house * Vector3(12, 2, 4)), "kitchen proxy at its card, not its single entity")
	_check(kitchen.get("targets", {}) == {"dev_phone": "sensor.nils_phone_distance_to_kitchen_proxy", "dev_watch": "sensor.watch_distance_to_kitchen_proxy"},
		"kitchen proxy measures phone and watch, filtered sensors only")
	_check(kitchen.get("target_names", {}).get("dev_phone") == "Nils Phone", "target names")

	var tv = by_id.get("dev_tv", {})
	var tv_expected = to_house * tv_world
	_check(tv.get("position", Vector3.INF).distance_to(tv_expected) < 0.002,
		"tv proxy at its marker: %s, expected %s" % [tv.get("position"), tv_expected])

	var plug = by_id.get("dev_plug", {})
	_check(plug.get("position", Vector3.INF).is_equal_approx(to_house * Vector3(9, 0.3, 7)), "plug found by its entity id alone")

	_check(ScannerDiscovery.create_sensors(scanners).size() == 3, "one sensor model per scanner")

	# The device card keeps the offset in its options.
	var card = DeviceCardScene.instantiate()
	card.entity_id = "device_card.dev_tv"
	add_child(card)
	card.set_options({"title": "TV Proxy", "children": [], "device_offset": [0.5, -0.25, 1.0]})
	var options = card.get_options()
	_check(options.get("device_offset") == [0.5, -0.25, 1.0], "device card keeps the offset")
	card.set_options({"title": "TV Proxy", "children": []})
	_check(!card.get_options().has("device_offset"), "device card without offset saves none")

	print("%d failures" % _failures)
	get_tree().quit(_failures)
