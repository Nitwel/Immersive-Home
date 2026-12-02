extends RefCounted
## The house as the localization sees it: room polygons, walls and door openings on
## the floor, built from a floor plan (see floor_plan.gd). Everything is in the house
## frame and 2D: Vector2(x, z) on the floor, heights separately. Single floor only.
##
## Sensor models ask it how many walls lie between two points. Doing that for every
## particle on every update would be too slow in GDScript, so it is precomputed per
## sensor position on a grid, see [method get_wall_grid].

## Walls of neighbouring rooms closer than this along a line count as one wall: each
## room draws its own polygon, so a shared wall shows up twice.
const WALL_MERGE_DISTANCE = 0.5

## Cell size of the wall grids in meters.
const GRID_CELL = 0.25

## [{name: String, polygon: PackedVector2Array, height: float, area: float}]
var rooms: Array = []

## Wall segments: [[Vector2, Vector2], ...]
var walls: Array = []

## Door openings, polygons spanning both rooms' sides of the door:
## [{rooms: [String, String], polygon: PackedVector2Array}]
var doors: Array = []

## Bounding rectangle of all rooms, grown by one cell.
var bounds := Rect2()

var _wall_grids := {}

static func from_floor_plan(plan: Dictionary):
	var geometry = new()

	for room in plan.get("rooms", []):
		var polygon := PackedVector2Array()
		for point in room.polygon:
			polygon.append(Vector2(float(point[0]), float(point[1])))

		if polygon.size() < 3:
			continue

		geometry.rooms.append({
			"name": str(room.name),
			"polygon": polygon,
			"height": float(room.get("height", 2.5)),
			"area": absf(_signed_area(polygon)),
		})

		for i in range(polygon.size()):
			geometry.walls.append([polygon[i], polygon[(i + 1) % polygon.size()]])

	for door in plan.get("doors", []):
		var points := PackedVector2Array()
		for side in [door.room1, door.room2]:
			for point in side:
				points.append(Vector2(float(point[0]), float(point[2])))

		# convex_hull returns the first point again at the end.
		var hull := Geometry2D.convex_hull(points)
		if hull.size() > 1:
			hull.remove_at(hull.size() - 1)

		# Door corners sit on the walls, grow the opening a little so it overlaps both rooms.
		var grown = Geometry2D.offset_polygon(hull, 0.1)
		geometry.doors.append({
			"rooms": [str(door.rooms[0]), str(door.rooms[1])],
			"polygon": grown[0] if grown.size() > 0 else hull,
		})

	if geometry.rooms.size() > 0:
		var rect := Rect2(geometry.rooms[0].polygon[0], Vector2())
		for room in geometry.rooms:
			for point in room.polygon:
				rect = rect.expand(point)
		geometry.bounds = rect.grow(GRID_CELL)

	return geometry

## Index into [member rooms] of the room containing [param point], -1 if none.
func room_at(point: Vector2) -> int:
	for i in range(rooms.size()):
		if Geometry2D.is_point_in_polygon(point, rooms[i].polygon):
			return i
	return -1

## Index into [member doors] of the door opening containing [param point], -1 if none.
func door_at(point: Vector2) -> int:
	for i in range(doors.size()):
		if Geometry2D.is_point_in_polygon(point, doors[i].polygon):
			return i
	return -1

## Whether a person can stand at [param point]: inside a room or a door opening.
func is_walkable(point: Vector2) -> bool:
	return room_at(point) != -1 || door_at(point) != -1

## Whether a person can walk from [param from] to [param to] in one small step:
## walls can only be passed through door openings.
func can_move(from: Vector2, to: Vector2) -> bool:
	var to_room = room_at(to)
	var to_door = door_at(to)

	if to_room == -1&&to_door == -1:
		return false

	var from_room = room_at(from)

	if from_room == to_room||from_room == -1||to_room == -1:
		# Same room, or stepping into or out of a door opening.
		return true

	# Changing rooms directly (their polygons touch) needs a door between them.
	return to_door != -1||door_at(from) != -1||_segment_crosses_door(from, to)

## A random walkable point, rooms picked by their area.
func random_point(rng: RandomNumberGenerator) -> Vector2:
	var total := 0.0
	for room in rooms:
		total += room.area

	var pick := rng.randf() * total
	var room = rooms[-1]
	for candidate in rooms:
		pick -= candidate.area
		if pick <= 0.0:
			room = candidate
			break

	var rect := Rect2(room.polygon[0], Vector2())
	for point in room.polygon:
		rect = rect.expand(point)

	for _attempt in range(50):
		var point := rect.position + Vector2(rng.randf(), rng.randf()) * rect.size
		if Geometry2D.is_point_in_polygon(point, room.polygon):
			return point

	return rect.get_center()

## Number of walls between [param from] and [param to], open door openings don't count.
func count_walls(from: Vector2, to: Vector2) -> int:
	var hits: Array[float] = []

	for wall in walls:
		var hit = Geometry2D.segment_intersects_segment(from, to, wall[0], wall[1])
		if hit == null||door_at(hit) != -1:
			continue
		hits.append(from.distance_to(hit))

	hits.sort()

	var count := 0
	var last := -INF
	for hit in hits:
		if hit - last > WALL_MERGE_DISTANCE:
			count += 1
		last = hit

	return count

## Number of walls between [param origin] and every cell of the floor, cached per
## origin. Sensor models look their particles up in it with [method grid_value].
func get_wall_grid(origin: Vector2) -> PackedByteArray:
	var key = origin.snapped(Vector2(0.01, 0.01))
	if _wall_grids.has(key):
		return _wall_grids[key]

	var size = _grid_size()
	var grid := PackedByteArray()
	grid.resize(size.x * size.y)

	for y in range(size.y):
		for x in range(size.x):
			var center = bounds.position + (Vector2(x, y) + Vector2(0.5, 0.5)) * GRID_CELL
			grid[y * size.x + x] = mini(count_walls(origin, center), 255)

	_wall_grids[key] = grid
	return grid

func grid_value(grid: PackedByteArray, point: Vector2) -> int:
	var size = _grid_size()
	var cell = ((point - bounds.position) / GRID_CELL).floor()
	var x = clampi(int(cell.x), 0, size.x - 1)
	var y = clampi(int(cell.y), 0, size.y - 1)
	return grid[y * size.x + x]

func _grid_size() -> Vector2i:
	return Vector2i(ceili(bounds.size.x / GRID_CELL), ceili(bounds.size.y / GRID_CELL)).max(Vector2i.ONE)

func _segment_crosses_door(from: Vector2, to: Vector2) -> bool:
	for door in doors:
		var polygon: PackedVector2Array = door.polygon
		for i in range(polygon.size()):
			if Geometry2D.segment_intersects_segment(from, to, polygon[i], polygon[(i + 1) % polygon.size()]) != null:
				return true
	return false

static func _signed_area(polygon: PackedVector2Array) -> float:
	var area := 0.0
	for i in range(polygon.size()):
		var a = polygon[i]
		var b = polygon[(i + 1) % polygon.size()]
		area += a.x * b.y - b.x * a.y
	return area / 2.0
