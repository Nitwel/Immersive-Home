extends Node
## Checks what the floor plan tells its readers in Home Assistant (the floor plan cards
## and the localization) about device cards. Run headless:
##   godot --headless res://test/lib/utils/floor_plan/floor_plan_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const FloorPlan = preload ("res://lib/utils/floor_plan.gd")
const DeviceCardScene = preload ("res://content/entities/device_card/device_card.tscn")

var _failures := 0

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

func _ready():
	var house_frame = Transform3D(Basis(Vector3.UP, PI / 2), Vector3(10, 0, 5))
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
			{"id": "device_card.dev_lamp", "room": "Living", "position": Vector3(9, 1, 8), "rotation": Vector3(), "scale": 1.0, "interface": null,
				"options": {"title": "Lamp", "children": [{"id": "light.lamp"}, {"id": "sensor.lamp_power", "interface": "sensor"}]}},
			{"id": "device_card.dev_proxy", "room": "Living", "position": Vector3(11, 1.5, 6), "rotation": Vector3(0, PI / 2, 0), "scale": 2.0, "interface": null,
				"options": {"title": "Proxy", "children": [], "device_offset": [0.0, -0.8, -1.0]}},
			{"id": "device_card.dev_bare", "room": "Living", "position": Vector3(9, 1, 9), "rotation": Vector3(), "scale": 1.0, "interface": null},
		],
	}

	var plan = FloorPlan.build(state)
	var by_id = {}
	for entity in plan.entities:
		by_id[entity.id] = entity

	_check(by_id["device_card.dev_lamp"].get("children") == ["light.lamp", "sensor.lamp_power"], "a device card lists its children for the Home Assistant cards")
	_check(!by_id["device_card.dev_bare"].has("children"), "no children on a card without options")

	# The marker for the device's real location: Home Assistant turns the offset with the
	# card's rotation (localization/discovery.py), the rotation has to be in the house frame.
	var proxy = by_id["device_card.dev_proxy"]
	_check(proxy.options.get("device_offset") == [0.0, -0.8, -1.0], "the device offset is passed on as a plain array")
	var position = Vector3(proxy.position[0], proxy.position[1], proxy.position[2])
	var rotation = Vector3(proxy.rotation[0], proxy.rotation[1], proxy.rotation[2])
	var device = position + Basis.from_euler(rotation) * Vector3(0, -0.8, -1)
	var expected = house_frame.affine_inverse() * (Vector3(11, 1.5, 6) + Basis.from_euler(Vector3(0, PI / 2, 0)) * Vector3(0, -0.8, -1))
	_check(device.distance_to(expected) < 0.002, "offset turned with the card's rotation lands on the device: %s, expected %s" % [device, expected])

	# The device card keeps the offset in its options.
	var card = DeviceCardScene.instantiate()
	card.entity_id = "device_card.dev_proxy"
	add_child(card)
	card.set_options({"title": "Proxy", "children": [], "device_offset": [0.5, -0.25, 1.0]})
	_check(card.get_options().get("device_offset") == [0.5, -0.25, 1.0], "device card keeps the offset")
	card.set_options({"title": "Proxy", "children": []})
	_check(!card.get_options().has("device_offset"), "device card without offset saves none")

	# Home Assistant sets the way an mmWave sensor faces; the card keeps it as it is.
	card.set_options({"title": "Radar", "children": [], "device_facing": 270.0})
	_check(card.get_options().get("device_facing") == 270.0, "device card keeps the facing")
	card.set_options({"title": "Radar", "children": []})
	_check(!card.get_options().has("device_facing"), "device card without facing saves none")

	print("%d failures" % _failures)
	get_tree().quit(_failures)
