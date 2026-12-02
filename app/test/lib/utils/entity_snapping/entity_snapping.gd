extends Node3D
## Checks EntitySnapping on boxes standing in for entities. Run headless:
##   godot --headless res://test/lib/utils/entity_snapping/entity_snapping.tscn
## Prints a PASS or FAIL line per check and quits with the number of failures.

const EntitySnapping = preload ("res://lib/utils/entity_snapping.gd")

var _failures := 0

## A box of [param size] standing in for an entity, its origin in its middle.
func _entity(size: Vector3, position: Vector3, yaw_degrees := 0.0) -> Node3D:
	var body = StaticBody3D.new()
	var mesh = MeshInstance3D.new()
	var box = BoxMesh.new()
	box.size = size
	mesh.mesh = box
	body.add_child(mesh)
	add_child(body)
	body.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(yaw_degrees)), position)
	return body

func _check(ok: bool, text: String):
	print("%s  %s" % ["PASS" if ok else "FAIL", text])
	if !ok:
		_failures += 1

func _pose(position: Vector3, yaw_degrees := 0.0, tilt_degrees := 0.0) -> Transform3D:
	var basis = Basis(Vector3.UP, deg_to_rad(yaw_degrees)) * Basis(Vector3.RIGHT, deg_to_rad(tilt_degrees))
	return Transform3D(basis, position)

static func _yaw_degrees(t: Transform3D) -> float:
	return rad_to_deg(atan2(t.basis.z.x, t.basis.z.z))

func _ready():
	# A panel on the left, a wide one below, and a wall at z = -1 facing +Z.
	var panel = _entity(Vector3(0.2, 0.1, 0.02), Vector3(0, 1.0, 0))
	var below = _entity(Vector3(0.4, 0.1, 0.02), Vector3(0.6, 0.5, 0))
	var far = _entity(Vector3(0.2, 0.1, 0.02), Vector3(6, 1.37, 0), 33)
	var wall = EntitySnapping.make_wall(Vector3(-5, 0, -1), Vector3(5, 0, -1), Vector3(0, 0, 1))

	var moved = _entity(Vector3(0.2, 0.1, 0.02), Vector3(0.6, 1.3, 0.5))
	var snapping = EntitySnapping.new()
	snapping.begin_with(moved, [panel, below, far, moved], [wall], self)

	var t: Transform3D

	# Upright and facing
	t = snapping.snap(_pose(Vector3(0.6, 1.3, 0.5), 6, 8))
	_check(t.basis.y.angle_to(Vector3.UP) < 0.001, "tilted 8°: stands upright")
	_check(absf(_yaw_degrees(t)) < 0.01, "turned 6° from the panel: faces the same way (%.2f°)" % _yaw_degrees(t))
	t = snapping.snap(_pose(Vector3(0.6, 1.3, 0.5), 25, 30))
	_check(t.basis.y.angle_to(Vector3.UP) > 0.4, "tilted 30°: left as it is")
	t = snapping.snap(_pose(Vector3(0.6, 1.3, 0.5), 25))
	_check(absf(_yaw_degrees(t) - 25) < 0.01, "turned 25°: not turned (%.2f°)" % _yaw_degrees(t))

	# Height
	t = snapping.snap(_pose(Vector3(0.6, 1.02, 0.1)))
	_check(is_equal_approx(t.origin.y, 1.0), "2 cm above the panel's middle: same height (y %.3f)" % t.origin.y)
	_check(snapping.get_guide_lines().size() >= 2, "a guide is drawn (%d points)" % snapping.get_guide_lines().size())
	t = snapping.snap(_pose(Vector3(0.6, 1.3, 0.1)))
	_check(is_equal_approx(t.origin.y, 1.3), "far above: height kept (y %.3f)" % t.origin.y)

	# Edges: a taller box lines up its top with the panel's top
	var tall = _entity(Vector3(0.2, 0.3, 0.02), Vector3(2, 2, 2))
	var snapping_tall = EntitySnapping.new()
	snapping_tall.begin_with(tall, [panel], [], self)
	t = snapping_tall.snap(_pose(Vector3(0.6, 0.915, 0)))
	_check(is_equal_approx(t.origin.y + 0.15, 1.05), "tall box: top lines up with the panel's top (top %.3f)" % (t.origin.y + 0.15))
	snapping_tall.end()

	# Column and plane: right above the wide box, 2 cm off and 3 cm in front
	t = snapping.snap(_pose(Vector3(0.62, 0.8, 0.03)))
	_check(is_equal_approx(t.origin.x, 0.6), "2 cm beside the box below's middle: lined up (x %.3f)" % t.origin.x)
	_check(is_equal_approx(t.origin.z, 0.0), "3 cm in front of it: same plane (z %.3f)" % t.origin.z)
	t = snapping.snap(_pose(Vector3(0.52, 0.8, 0)))
	_check(is_equal_approx(t.origin.x - 0.1, 0.4), "left edge 2 cm off the box below's left edge: lined up (left %.3f)" % (t.origin.x - 0.1))

	# Wall: back 5 cm off the wall, turned 4°
	t = snapping.snap(_pose(Vector3(3, 1.6, -0.94), 4))
	_check(absf(_yaw_degrees(t)) < 0.01, "near the wall: faces away from it (%.2f°)" % _yaw_degrees(t))
	_check(is_equal_approx(t.origin.z - 0.01, -1 + EntitySnapping.WALL_GAP), "back on the wall (back z %.4f)" % (t.origin.z - 0.01))
	_check(snapping.get_guide_lines().size() == 8, "outline on the wall (%d points)" % snapping.get_guide_lines().size())
	t = snapping.snap(_pose(Vector3(3, 1.6, -0.5), 4))
	_check(is_equal_approx(t.origin.z, -0.5), "50 cm from the wall: stays (z %.3f)" % t.origin.z)

	# Neighbors further away don't count
	t = snapping.snap(_pose(Vector3(6.5, 1.36, 0), 30))
	_check(is_equal_approx(t.origin.y, 1.36) && absf(_yaw_degrees(t) - 30) < 0.01, "entity 6 m away is ignored")

	# Scaled: bounds scale with it
	t = snapping.snap(Transform3D(Basis.from_scale(Vector3.ONE * 2), Vector3(0.6, 1.0 + 0.05 - 0.1 + 0.01, 0.2)))
	_check(is_equal_approx(t.origin.y + 0.1, 1.05) && t.basis.get_scale().is_equal_approx(Vector3.ONE * 2), "scaled 2x: top lines up and the scale is kept (top %.3f)" % (t.origin.y + 0.1))

	snapping.end()
	_check(get_node_or_null("SnapGuides") == null || get_node("SnapGuides").is_queued_for_deletion(), "end() removes the guides")

	print("%d failed" % _failures)
	get_tree().quit(_failures)
