extends RefCounted
## Finds the Bermuda BLE scanners among the devices placed in the house, so scanners
## need no placement of their own: an ESPHome proxy or Shelly placed as a device card
## (or any one of its entities) is a scanner when Bermuda has distance sensors for it.
##
## Bermuda gives every tracked device one "Distance to <scanner>" sensor per scanner
## (disabled by default, they have to be enabled in Home Assistant), named after the
## scanner's device: "Nils Phone Distance to Kitchen Proxy",
## sensor.nils_phone_distance_to_kitchen_proxy. Scanners are matched by that name.
##
## Where a scanner is, best first:
##   a device card whose device is marked elsewhere: at the marker (device_offset)
##   a device card: at the card
##   one of the device's entities placed on its own: at that entity

const BleSensorModel = preload ("./ble_sensor_model.gd")

const NAME_MARKER = " distance to "
const ID_MARKER = "_distance_to_"
const CARD_PREFIX = "device_card."

## The scanners placed in the house that Bermuda has distance sensors for.
## [param plan] is a floor plan (floor_plan.gd), [param devices] what
## HomeApi.get_devices() returns.
## Returns [{device_id, name, position: Vector3, targets: {tracked device id: entity id},
## target_names: {tracked device id: name}}], positions in the house frame.
static func discover(plan: Dictionary, devices: Array) -> Array:
	var distance_sensors := {}
	var device_names := {}

	for device in devices:
		device_names[str(device.id)] = str(device.get("name", device.id))

		for entity in device.get("entities", []):
			var scanner = scanner_slug_of(str(entity.get("id", "")), entity.get("name"))
			if scanner == "":
				continue

			if !distance_sensors.has(scanner):
				distance_sensors[scanner] = {}
			distance_sensors[scanner][str(device.id)] = str(entity.id)

	var placements = _placements(plan, devices)
	var scanners = []

	for device in devices:
		var device_id = str(device.id)
		var targets = distance_sensors.get(slug(str(device.get("name", ""))), {})

		if targets.is_empty()||!placements.has(device_id):
			continue

		var target_names := {}
		for target in targets:
			target_names[target] = device_names.get(target, target)

		scanners.append({
			"device_id": device_id,
			"name": device_names[device_id],
			"position": placements[device_id].position,
			"targets": targets,
			"target_names": target_names,
		})

	return scanners

## One BleSensorModel per scanner found by [method discover].
static func create_sensors(scanners: Array) -> Array:
	var sensors = []
	for scanner in scanners:
		sensors.append(BleSensorModel.new(scanner.device_id, scanner.position, scanner.targets))
	return sensors

## Slug of the scanner a Bermuda "Distance to <scanner>" entity measures to, "" if
## [param entity_id] isn't one. Bermuda's unfiltered variants are skipped, the
## filtered distance is steadier.
static func scanner_slug_of(entity_id: String, friendly_name = null) -> String:
	if !entity_id.begins_with("sensor."):
		return ""

	if friendly_name != null:
		var lower = str(friendly_name).to_lower()
		var index = lower.rfind(NAME_MARKER)
		if index != -1:
			if lower.substr(0, index).ends_with("unfiltered"):
				return ""
			return slug(lower.substr(index + NAME_MARKER.length()))

	var object_id = entity_id.trim_prefix("sensor.")
	var index = object_id.rfind(ID_MARKER)
	if index == -1||object_id.substr(0, index).ends_with("unfiltered"):
		return ""

	return slug(object_id.substr(index + ID_MARKER.length()))

## Lowercase, everything but a-z and 0-9 turned into single underscores, close to how
## Home Assistant builds entity ids from names. Names are compared by their slugs.
## (Home Assistant turns "ü" into "u", this into "_": only the entity id fallback
## suffers, both names go through this.)
static func slug(text: String) -> String:
	var result = ""
	for character in text.to_lower():
		if (character >= "a"&&character <= "z")||(character >= "0"&&character <= "9"):
			result += character
		elif !result.ends_with("_"):
			result += "_"
	return result.trim_prefix("_").trim_suffix("_")

## Where each placed device is: {device id: {position: Vector3, rank: int}}, the
## highest rank wins (see the list at the top).
static func _placements(plan: Dictionary, devices: Array) -> Dictionary:
	var entity_devices := {}
	for device in devices:
		for entity in device.get("entities", []):
			entity_devices[str(entity.get("id", ""))] = str(device.id)

	var placements := {}

	for entity in plan.get("entities", []):
		var id = str(entity.id)
		var position = _vector(entity.position)
		var device_id: String
		var rank := 0

		if id.begins_with(CARD_PREFIX):
			device_id = id.trim_prefix(CARD_PREFIX)
			rank = 1

			var options = entity.get("options", {})
			var offset = options.get("device_offset") if options is Dictionary else null
			if offset is Array&&offset.size() == 3:
				# The offset is in the card's unscaled frame, rotation is Euler YXZ.
				position += Basis.from_euler(_vector(entity.rotation)) * _vector(offset)
				rank = 2
		elif entity_devices.has(id):
			device_id = entity_devices[id]
		else:
			continue

		if !placements.has(device_id)||placements[device_id].rank < rank:
			placements[device_id] = {"position": position, "rank": rank}

	return placements

static func _vector(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))
