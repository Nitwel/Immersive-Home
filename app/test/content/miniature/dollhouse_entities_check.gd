extends Node
## Checks that the Map View's dollhouse shows the entities of device cards, not only
## entities placed on their own. Run headless:
##   godot --headless res://test/content/miniature/dollhouse_entities_check.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const DollhouseEntities = preload ("res://content/system/miniature/dollhouse_entities.gd")

var _failures := 0

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

const ENTITIES = [
	{"id": "light.ceiling", "position": Vector3(1, 2.4, 1), "rotation": Vector3()},
	{"id": "device_card.climate", "position": Vector3(3, 1.5, 2), "rotation": Vector3(), "options": {"children": [
		{"id": "sensor.climate_temperature"},
		{"id": "sensor.climate_humidity"},
		{"id": "binary_sensor.climate_window", "interface": "binary_sensor"},
		{"id": "sensor.climate_battery", "category": "diagnostic"},
	]}},
	# The lamp's card hangs by the door, the lamp itself stands 1 m behind it
	{"id": "device_card.lamp", "position": Vector3(5, 1.5, 1), "rotation": Vector3(0, PI / 2, 0), "options": {
		"children": [{"id": "light.lamp"}], "device_offset": [0.0, -0.8, -1.0]}},
	# Entities without a device are on a card per domain
	{"id": "device_card.other.light", "position": Vector3(2, 1, 3), "rotation": Vector3(), "options": {"children": [{"id": "light.strip"}]}},
	# Also on the climate card
	{"id": "sensor.climate_temperature", "position": Vector3(9, 1, 9), "rotation": Vector3()},
	{"id": "device_card.empty", "position": Vector3(0, 0, 0), "rotation": Vector3()},
]

func _ready():
	var placements = DollhouseEntities.placements(ENTITIES)
	var ids = placements.map(func(p): return p.id)
	_check(ids == ["light.ceiling", "sensor.climate_temperature", "sensor.climate_humidity", "binary_sensor.climate_window", "light.lamp", "light.strip", "sensor.climate_temperature"],
		"device cards expanded into their entities: %s" % [ids])

	var lamp = placements.filter(func(p): return p.id == "light.lamp")[0]
	var expected = Vector3(5, 1.5, 1) + Basis.from_euler(Vector3(0, PI / 2, 0)) * Vector3(0, -0.8, -1)
	_check(lamp.position.is_equal_approx(expected), "a card marked elsewhere shows its entities at the device: %s" % lamp.position)
	_check(placements.filter(func(p): return p.id == "sensor.climate_humidity")[0].position == Vector3(3, 1.5, 2), "else at the card")

	var dollhouse_entities = DollhouseEntities.new()
	add_child(dollhouse_entities)
	dollhouse_entities.build(ENTITIES, Transform3D(), 1.1)
	var markers = dollhouse_entities._markers
	_check(markers.has("light.lamp") and markers.has("light.strip") and markers.has("binary_sensor.climate_window"), "markers for the cards' entities")
	_check(markers.size() == 6, "an entity placed twice gets one marker: %d" % markers.size())
	_check(markers["sensor.climate_temperature"].node.position == Vector3(3, 1.1, 2), "the first placement wins, below the cut-away walls")

	# Shown: the temperature and the window, not the humidity (not a temperature)
	markers["sensor.climate_temperature"].shown = true
	markers["sensor.climate_humidity"].shown = false
	markers["binary_sensor.climate_window"].shown = true
	dollhouse_entities.set_view(1.0, 0.02, null, func(_point, _disc): return true)
	var temperature: Label3D = markers["sensor.climate_temperature"].node
	var window: Label3D = markers["binary_sensor.climate_window"].node
	_check(temperature.offset.y != window.offset.y, "the card's labels are stacked")
	_check(absf(temperature.offset.y - window.offset.y) == DollhouseEntities.LABEL_STACK, "without a gap for the hidden one")

	print("%d failures" % _failures)
	get_tree().quit(_failures)
