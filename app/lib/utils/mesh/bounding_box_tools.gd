## Bounds of what [param node] draws (its visible meshes, labels and sprites) in its
## own space, or null if it draws nothing. Collision shapes are often smaller than
## what an entity draws (sliders, labels), so the visuals are measured. Nodes in
## [param skip] are left out with their children.
static func get_visible_bounds(node: Node3D, skip: Array = []):
	var to_node = node.global_transform.affine_inverse()
	var result = null
	var stack: Array = node.get_children()
	while !stack.is_empty():
		var child = stack.pop_back()
		if skip.has(child) || (child is Node3D && !child.visible):
			continue
		if child is VisualInstance3D:
			var box: AABB = child.get_aabb()
			if box.size.length() > 0.0001 && box.size.length() < 5.0:
				box = (to_node * child.global_transform) * box
				result = box if result == null else result.merge(box)
		stack.append_array(child.get_children())
	return result

static func get_bounding_box_2d(points) -> Rect2:
	if points.size() == 0:
		return Rect2()

	var min_x = points[0].x
	var min_y = points[0].y
	var max_x = points[0].x
	var max_y = points[0].y

	for i in range(1, points.size()):
		min_x = min(min_x, points[i].x)
		min_y = min(min_y, points[i].y)
		max_x = max(max_x, points[i].x)
		max_y = max(max_y, points[i].y)

	return Rect2(Vector2(min_x, min_y), Vector2(max_x - min_x, max_y - min_y))

static func resize_bounding_box_2d(bbox: Rect2, target_box: Rect2) -> Transform2D:
	var scale = Vector2(target_box.size.x / bbox.size.x, target_box.size.y / bbox.size.y)
	var offset = target_box.get_center() - bbox.get_center()

	return Transform2D(0, scale, 0, offset)