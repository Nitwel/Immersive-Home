extends RefCounted
## Snaps an entity into line while it is moved with one hand and draws guides for
## what it lined up with, see Movable.snapping.
##
## Each frame it adjusts the transform the hand asks for, so it holds while close
## and lets go once moved further away. In order:
##   upright: tilted less than UPRIGHT_ANGLE, the entity stands straight.
##   facing:  turned less than FACING_ANGLE from a nearby entity, or from a wall it
##            is close to, it faces the same way.
##   wall:    its back closer than WALL_DISTANCE to a wall it faces away from, it
##            sits on the wall.
##   align:   its top, middle or bottom less than ALIGN_DISTANCE from those of a
##            nearby entity, it moves to the same height. Facing the same way and
##            side by side it also lines up its left, middle or right edge and its
##            back with the other entity.
## Entities are measured by what they draw (BoundingBoxTools.get_visible_bounds),
## the others once when the move starts as they don't move meanwhile.

const BoundingBoxTools = preload ("res://lib/utils/mesh/bounding_box_tools.gd")

const UPRIGHT_ANGLE = 12.0 * PI / 180.0
const FACING_ANGLE = 10.0 * PI / 180.0
## Entities facing within this the same way count as facing the same way.
const SAME_FACING = 0.5 * PI / 180.0
## How far away other entities count, in meters.
const NEIGHBOR_RANGE = 2.5
## How close to a wall the entity turns to face away from it.
const WALL_RANGE = 0.6
const WALL_DISTANCE = 0.08
## The gap left between the entity and the wall.
const WALL_GAP = 0.004
const ALIGN_DISTANCE = 0.03
const PLANE_DISTANCE = 0.05
## How far in front of or behind each other entities still count as side by side.
const SIDE_BY_SIDE = 0.3
## Size of an entity that draws nothing.
const FALLBACK_SIZE = Vector3(0.05, 0.05, 0.01)

const GUIDE_COLOR = Color(1.0, 0.62, 0.25)
## How far guides reach past the entities they connect.
const GUIDE_OVERHANG = 0.03

var _node: Node3D = null
var _bounds: AABB
## Other entities: {center, half, yaw, upright, right, forward}
var _neighbors: Array = []
## Room walls: {a, dir, length, normal (into the room), yaw}
var _walls: Array = []
var _guides: MeshInstance3D = null
var _mesh: ImmediateMesh = null
var _lines: PackedVector3Array = PackedVector3Array()

## Starts snapping [param node], an entity in a room of the house, to the other
## entities and the walls of the house.
func begin(node: Node3D):
	end()
	if App.house == null || !Store.settings.state.snapping:
		return

	var others = []
	for room in App.house.get_rooms():
		others.append_array(room.get_node("Entities").get_children())
	begin_with(node, others, _house_walls(), App.house)

## Starts snapping [param node] to [param others] (entities) and [param walls]
## (see make_wall), drawing the guides into [param guide_parent].
func begin_with(node: Node3D, others: Array, walls: Array, guide_parent: Node):
	end()
	_node = node
	_bounds = _measure(node)
	_walls = walls

	var origin = node.global_position
	for other in others:
		if other == node || !(other is Node3D) || other.global_position.distance_to(origin) > NEIGHBOR_RANGE * 2:
			continue
		var t: Transform3D = other.global_transform
		var bounds = _measure(other)
		var basis = t.basis.orthonormalized()
		_neighbors.append({
			"center": t * bounds.get_center(),
			"half": bounds.size * t.basis.get_scale() / 2.0,
			"yaw": _yaw(t.basis),
			"upright": basis.y.angle_to(Vector3.UP) < SAME_FACING * 4,
			"right": basis.x,
		})

	_mesh = ImmediateMesh.new()
	_guides = MeshInstance3D.new()
	_guides.name = "SnapGuides"
	_guides.mesh = _mesh
	_guides.top_level = true
	_guides.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	guide_parent.add_child(_guides)

## A wall from [param a] to [param b] on the floor, [param normal] pointing into the room.
static func make_wall(a: Vector3, b: Vector3, normal: Vector3) -> Dictionary:
	var flat = Vector3(b.x - a.x, 0, b.z - a.z)
	normal = Vector3(normal.x, 0, normal.z).normalized()
	return {"a": a, "dir": flat.normalized(), "length": flat.length(), "normal": normal, "yaw": atan2(normal.x, normal.z)}

## The guide lines of the last snap, pairs of points. For tests.
func get_guide_lines() -> PackedVector3Array:
	return _lines

## Stops snapping and removes the guides.
func end():
	_node = null
	_neighbors = []
	_walls = []
	if is_instance_valid(_guides):
		_guides.queue_free()
	_guides = null
	_mesh = null

## Hides the guides while the entity isn't snapped, e.g. while it is scaled.
func clear_guides():
	_lines = PackedVector3Array()
	_draw_guides()

## The transform [param target] snapped into line, see the class description.
func snap(target: Transform3D) -> Transform3D:
	_lines = PackedVector3Array()
	if _node == null:
		return target

	if target.basis.y.normalized().angle_to(Vector3.UP) > UPRIGHT_ANGLE:
		_draw_guides()
		return target

	var scale = target.basis.get_scale()
	var yaw = _snap_yaw(target, _yaw(target.basis))
	target.basis = Basis(Vector3.UP, yaw) * Basis.from_scale(scale)

	var half = _bounds.size * scale / 2.0
	var on_wall = _snap_to_wall(target, yaw, half)
	if on_wall != null:
		target.origin = on_wall.origin

	target.origin += _align(target, yaw, half, on_wall != null)

	_draw_guides()
	return target

# ---------------------------------------------------------------------------
# Snapping
# ---------------------------------------------------------------------------

## The yaw of a nearby entity or wall if [param yaw] is close to it.
func _snap_yaw(target: Transform3D, yaw: float) -> float:
	var center = target * _bounds.get_center()
	var best = FACING_ANGLE
	var result = yaw

	for neighbor in _neighbors:
		if !neighbor.upright || _flat_distance(center, neighbor.center) > NEIGHBOR_RANGE:
			continue
		var difference = absf(angle_difference(yaw, neighbor.yaw))
		if difference < best:
			best = difference
			result = neighbor.yaw

	for wall in _walls:
		if _distance_to_wall(center, wall) > WALL_RANGE:
			continue
		var difference = absf(angle_difference(yaw, wall.yaw))
		if difference < best:
			best = difference
			result = wall.yaw

	return result

## The entity moved onto the wall behind it, {origin}, or null if it isn't close to one.
func _snap_to_wall(target: Transform3D, yaw: float, half: Vector3):
	var center = target * _bounds.get_center()
	var forward = target.basis.z.normalized()
	var back = center - forward * half.z
	var best = null
	var best_distance = INF

	for wall in _walls:
		if absf(angle_difference(yaw, wall.yaw)) > SAME_FACING:
			continue
		var distance = (back - wall.a).dot(wall.normal)
		if distance < -PLANE_DISTANCE || distance > WALL_DISTANCE || absf(distance) >= best_distance:
			continue
		# In front of the wall, not just of the line it lies on
		var along = (center - wall.a).dot(wall.dir)
		if along < -half.x || along > wall.length + half.x:
			continue
		best_distance = absf(distance)
		best = {"origin": target.origin - wall.normal * (distance - WALL_GAP), "wall": wall}

	if best != null:
		# The outline of the entity's back on the wall
		var right = target.basis.x.normalized()
		# Just in front of the wall, so it isn't hidden in it
		var face = back + (best.origin - target.origin) - best.wall.normal * (WALL_GAP - 0.002)
		var corners = [
			face - right * half.x - Vector3.UP * half.y, face + right * half.x - Vector3.UP * half.y,
			face + right * half.x + Vector3.UP * half.y, face - right * half.x + Vector3.UP * half.y,
		]
		for i in range(4):
			_line(corners[i], corners[(i + 1) % 4])
	return best

## How far to move the entity to line it up with the nearest entities, and adds guides.
func _align(target: Transform3D, yaw: float, half: Vector3, on_wall: bool) -> Vector3:
	var center = target * _bounds.get_center()
	var right = target.basis.x.normalized()
	var forward = target.basis.z.normalized()

	# Same height: top, middle or bottom
	var height = {"delta": ALIGN_DISTANCE}
	# Same column: left edge, middle or right edge
	var column = {"delta": ALIGN_DISTANCE}
	# Same plane: their backs
	var plane = {"delta": PLANE_DISTANCE}

	for neighbor in _neighbors:
		if !neighbor.upright || _flat_distance(center, neighbor.center) > NEIGHBOR_RANGE:
			continue

		for side in [-1, 0, 1]:
			var delta = (neighbor.center.y + side * neighbor.half.y) - (center.y + side * half.y)
			if absf(delta) < absf(height.delta):
				height = {"delta": delta, "side": side, "neighbor": neighbor}

		var depth = (center - neighbor.center).dot(forward)
		if absf(angle_difference(yaw, neighbor.yaw)) > SAME_FACING || absf(depth) > SIDE_BY_SIDE:
			continue

		for side in [-1, 0, 1]:
			var delta = (neighbor.center.dot(right) + side * neighbor.half.x) - (center.dot(right) + side * half.x)
			if absf(delta) < absf(column.delta):
				column = {"delta": delta, "side": side, "neighbor": neighbor}

		if !on_wall:
			var delta = (neighbor.center.dot(forward) - neighbor.half.z) - (center.dot(forward) - half.z)
			if absf(delta) < absf(plane.delta):
				plane = {"delta": delta, "neighbor": neighbor}

	var offset = Vector3.ZERO
	if height.has("neighbor"):
		offset += Vector3.UP * height.delta
	if column.has("neighbor"):
		offset += right * column.delta
	if plane.has("neighbor"):
		offset += forward * plane.delta

	var moved = center + offset
	if height.has("neighbor"):
		_height_guide(moved, half, right, height.neighbor, height.side)
	if column.has("neighbor"):
		_column_guide(moved, half, right, column.neighbor, column.side)
	return offset

# ---------------------------------------------------------------------------
# Guides
# ---------------------------------------------------------------------------

## A level line through the entity and the one it has the same height as.
func _height_guide(center: Vector3, half: Vector3, right: Vector3, neighbor, side: int):
	var y = center.y + side * half.y
	var from = Vector3(center.x, y, center.z)
	var to = Vector3(neighbor.center.x, y, neighbor.center.z)
	var direction = (to - from).normalized() if !from.is_equal_approx(to) else right
	var from_reach = absf(direction.dot(right)) * half.x + GUIDE_OVERHANG
	var to_reach = absf(direction.dot(neighbor.right)) * neighbor.half.x + GUIDE_OVERHANG
	_line(from - direction * from_reach, to + direction * to_reach)

## A plumb line along the edge or middle the entity shares with the other one.
func _column_guide(center: Vector3, half: Vector3, right: Vector3, neighbor, side: int):
	var base = center + right * side * half.x
	var bottom = min(center.y - half.y, neighbor.center.y - neighbor.half.y) - GUIDE_OVERHANG
	var top = max(center.y + half.y, neighbor.center.y + neighbor.half.y) + GUIDE_OVERHANG
	_line(Vector3(base.x, bottom, base.z), Vector3(base.x, top, base.z))

func _line(from: Vector3, to: Vector3):
	_lines.append(from)
	_lines.append(to)

func _draw_guides():
	if _mesh == null:
		return
	_mesh.clear_surfaces()
	_guides.visible = !_lines.is_empty()
	if _lines.is_empty():
		return

	_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _guide_material())
	for point in _lines:
		_mesh.surface_add_vertex(point)
	_mesh.surface_end()

static var _material: StandardMaterial3D = null

static func _guide_material() -> StandardMaterial3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.albedo_color = GUIDE_COLOR
		# Seen through the entities they run behind
		_material.no_depth_test = true
		_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_material.render_priority = 100
	return _material

# ---------------------------------------------------------------------------
# What is around
# ---------------------------------------------------------------------------

## The walls of all rooms, see make_wall.
static func _house_walls() -> Array:
	var walls = []
	for room in App.house.get_rooms():
		var store = Store.house.get_room(room.name)
		if store == null || store.corners.size() < 3:
			continue
		var polygon = PackedVector2Array(store.corners)

		for i in range(store.corners.size()):
			var c1: Vector2 = store.corners[i]
			var c2: Vector2 = store.corners[(i + 1) % store.corners.size()]
			var a = room.to_global(Vector3(c1.x, 0, c1.y))
			var b = room.to_global(Vector3(c2.x, 0, c2.y))
			var flat = Vector3(b.x - a.x, 0, b.z - a.z)
			if flat.length() < 0.01:
				continue

			var normal = Vector3.UP.cross(flat.normalized())
			# The normal that points into the room
			var probe = room.to_local((a + b) / 2.0 + normal * 0.05)
			if !Geometry2D.is_point_in_polygon(Vector2(probe.x, probe.z), polygon):
				normal = -normal

			walls.append(make_wall(a, b, normal))
	return walls

static func _measure(node: Node3D) -> AABB:
	var bounds = BoundingBoxTools.get_visible_bounds(node)
	return bounds if bounds != null else AABB(-FALLBACK_SIZE / 2.0, FALLBACK_SIZE)

## Which way the front (+Z) of [param basis] faces around the up axis.
static func _yaw(basis: Basis) -> float:
	var forward = basis.z
	return atan2(forward.x, forward.z)

static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## Distance from [param point] to the wall, along the floor.
static func _distance_to_wall(point: Vector3, wall) -> float:
	var flat = Vector3(point.x - wall.a.x, 0, point.z - wall.a.z)
	var along = clamp(flat.dot(wall.dir), 0.0, wall.length)
	return (flat - wall.dir * along).length()
