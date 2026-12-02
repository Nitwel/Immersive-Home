extends Object
## The floor plan is the house as it is shared through the home automation system:
## the source of truth every headset loads and keeps in sync, see house_sync.gd.
## Other apps (the Home Assistant cards) read it to draw the rooms and the entities
## inside them in 2D or 3D.
##
## The house store keeps everything in the headset's tracking space, which differs
## between headsets and moves whenever tracking is recentered. The floor plan is
## instead expressed in the house frame, which is the same for every headset:
##   +Y:     up, the floor is at y = 0
##   origin, +X, +Z: fixed when the house was first set up (the first corner of the
##           align reference back then, +X towards its second corner, +Z = X cross Y)
## Each headset keeps where the house frame is in its own tracking space
## (house_frame in the house store). It moves along with the house when the house
## is lined up again (House.shift_house), so the floor plan doesn't change then.
## A 2D view uses the [x, z] floor coordinates. Units are meters, angles radians.
##
## Format (version 2):
##   version: int
##   units: "m"
##   heading: float, compass bearing in degrees (clockwise from north) the -Z axis points to
##   rooms: [{name, height, polygon: [[x, z], ...]}]
##   doors: [{id, rooms: [room1, room2], room1: [[x, y, z], [x, y, z]], room2: [[x, y, z], [x, y, z]]}]
##   entities: [{id, room, interface, position: [x, y, z], rotation: [x, y, z], scale, options?, children?}]
##     rotation is an Euler rotation in YXZ order, so rotation[1] is the yaw.
##     options are the widget's settings (VariantSerializer format).
##     Device cards (id "device_card.<device id>") show several entities of one device
##     at their position: children lists their entity ids, the device's main entity
##     first. Only for readers (the Home Assistant cards), apply() ignores it: the
##     card's options hold the children.
##   reference: [[x, y, z], [x, y, z]], the two corners of the align reference
##   qr?: {text, position: [x, y, z], rotation: [x, y, z]}, the linked QR code, see house_qr.gd
## Version 1 had no options, reference and qr, and its frame followed the align
## reference.

const VariantSerializer = preload ("res://lib/utils/variant_serializer.gd")

const VERSION = 2

## Coordinates are rounded to millimeters, finer is noise from the hand tracking.
const PRECISION = 0.001

## The house frame in tracking space: transforms house coordinates to tracking space.
## Until the headset fixed one (see [method fix_house_frame]), it follows the align
## reference.
static func get_house_frame(state) -> Transform3D:
	if state.house_frame_fixed:
		return state.house_frame

	return frame_from_reference(state.align_position1, state.align_position2)

## Fixes the house frame where it is now, so moving the align reference no longer
## moves it. Called once the floor plan is shared.
static func fix_house_frame(state):
	if state.house_frame_fixed:
		return

	state.house_frame = get_house_frame(state)
	state.house_frame_fixed = true

## A frame on the floor at [param p1], its +X axis towards [param p2].
static func frame_from_reference(p1: Vector3, p2: Vector3) -> Transform3D:
	var x_axis := Vector3(p2.x - p1.x, 0, p2.z - p1.z)

	# The align reference was never placed, see align_reference.gd
	if x_axis.length_squared() < 0.000001:
		x_axis = Vector3.RIGHT

	x_axis = x_axis.normalized()

	var basis := Basis(x_axis, Vector3.UP, x_axis.cross(Vector3.UP))

	# Rooms stand on y = 0 in tracking space, keep the floor there.
	return Transform3D(basis, Vector3(p1.x, 0, p1.z))

## Builds the floor plan from the state of the house store.
static func build(state) -> Dictionary:
	var frame := get_house_frame(state)
	var to_house := frame.affine_inverse()

	var rooms = []
	for room in state.rooms:
		if room.corners.size() < 3:
			continue

		var polygon = []
		for corner in room.corners:
			var point: Vector3 = to_house * Vector3(corner.x, 0, corner.y)
			polygon.append([_round(point.x), _round(point.z)])

		rooms.append({
			"name": str(room.name),
			"height": _round(float(room.height)),
			"polygon": polygon,
		})

	var doors = []
	for door in state.doors:
		doors.append({
			"id": door.id,
			"rooms": [str(door.room1), str(door.room2)],
			"room1": [_point(to_house * door.room1_position1), _point(to_house * door.room1_position2)],
			"room2": [_point(to_house * door.room2_position1), _point(to_house * door.room2_position2)],
		})

	var entities = []
	for entity in state.entities:
		var rotation: Vector3 = (to_house.basis * Basis.from_euler(entity.rotation)).get_euler()

		var data = {
			"id": str(entity.id),
			"room": str(entity.room),
			"interface": entity.get("interface"),
			"position": _point(to_house * entity.position),
			"rotation": _point(rotation),
			"scale": _round(float(entity.get("scale", 1.0))),
		}

		if entity.get("options") is Dictionary&&not entity.options.is_empty():
			data["options"] = VariantSerializer.stringify_value(entity.options)

			if entity.options.has("children"):
				data["children"] = _child_ids(entity.options["children"])

		entities.append(data)

	var plan = {
		"version": VERSION,
		"units": "m",
		"heading": _round(_get_heading(state, frame)),
		"rooms": rooms,
		"doors": doors,
		"entities": entities,
		"reference": [_point(to_house * state.align_position1), _point(to_house * state.align_position2)],
	}

	if str(state.qr_text) != "":
		var qr: Transform3D = to_house * state.qr_transform
		plan["qr"] = {
			"text": str(state.qr_text),
			"position": _point(qr.origin),
			"rotation": _point(qr.basis.get_euler()),
		}

	return plan

## Replaces the rooms, doors, entities, align reference, heading and QR code of the
## house store with the ones of [param plan], placed in this headset's tracking space
## using its house frame. The headset's own data (the house frame and the spatial
## anchor) stays.
static func apply(state, plan: Dictionary):
	fix_house_frame(state)
	var frame := get_house_frame(state)

	var rooms = []
	for room in plan.get("rooms", []):
		var corners = []
		for point in room.polygon:
			var tracking: Vector3 = frame * Vector3(float(point[0]), 0, float(point[1]))
			corners.append(Vector2(tracking.x, tracking.z))

		rooms.append({
			"name": str(room.name),
			"height": float(room.get("height", 2.0)),
			"corners": corners,
		})

	var doors = []
	for door in plan.get("doors", []):
		doors.append({
			"id": int(door.id),
			"room1": str(door.rooms[0]),
			"room2": str(door.rooms[1]),
			"room1_position1": frame * _vector(door.room1[0]),
			"room1_position2": frame * _vector(door.room1[1]),
			"room2_position1": frame * _vector(door.room2[0]),
			"room2_position2": frame * _vector(door.room2[1]),
		})

	var entities = []
	for entity in plan.get("entities", []):
		var data = {
			"id": str(entity.id),
			"room": str(entity.room),
			"position": frame * _vector(entity.position),
			"rotation": (frame.basis * Basis.from_euler(_vector(entity.rotation))).get_euler(),
			"scale": float(entity.get("scale", 1.0)),
		}

		if entity.get("interface") != null:
			data["interface"] = str(entity.interface)

		if entity.get("options") is Dictionary:
			data["options"] = VariantSerializer.parse_value(entity.options)

		entities.append(data)

	state.rooms = rooms
	state.doors = doors
	state.entities = entities

	var reference = plan.get("reference")
	if reference is Array&&reference.size() == 2:
		state.align_position1 = frame * _vector(reference[0])
		state.align_position2 = frame * _vector(reference[1])

	if plan.has("heading"):
		state.map_heading = fposmod(float(plan.heading) + _get_turn(frame), 360.0)

	var qr = plan.get("qr")
	if qr is Dictionary:
		state.qr_text = str(qr.text)
		state.qr_transform = frame * Transform3D(Basis.from_euler(_vector(qr.rotation)), _vector(qr.position))
	else:
		state.qr_text = ""
		state.qr_transform = Transform3D()

## The floor plan as a string that only differs if the floor plan does: keys are
## sorted and every number is a float, like after a trip through JSON.
static func canonical(plan) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(plan)))

## The house store's map_heading is the bearing of tracking space's -Z axis,
## turn it into the bearing of the house frame's -Z axis.
static func _get_heading(state, frame: Transform3D) -> float:
	return fposmod(float(state.map_heading) - _get_turn(frame), 360.0)

## Degrees the house frame's -Z axis is turned from tracking space's, counter-clockwise
## seen from above like all angles around +Y. Bearings turn clockwise, so a bearing
## in the house frame is the one in tracking space minus this.
static func _get_turn(frame: Transform3D) -> float:
	var forward := -frame.basis.z
	return rad_to_deg(Vector3.FORWARD.signed_angle_to(forward, Vector3.UP))

## The entity ids of a device card's children (see device_card.gd), in its order.
static func _child_ids(children) -> Array:
	var ids = []
	if typeof(children) != TYPE_ARRAY:
		return ids
	for child in children:
		if typeof(child) == TYPE_DICTIONARY&&child.has("id"):
			ids.append(str(child["id"]))
	return ids

static func _point(value: Vector3) -> Array:
	return [_round(value.x), _round(value.y), _round(value.z)]

static func _vector(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))

static func _round(value: float) -> float:
	return snappedf(value, PRECISION)
