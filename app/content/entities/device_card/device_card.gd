extends Entity
## A whole device placed as one object: its entities are laid out in a grid on a
## shared card and are moved, scaled and deleted together.
##
## Saved as a single house entity "device_card.<device id>". Everything inside lives
## in its options, see get_options(). The children keep no position of their own,
## the grid decides where they go.
##
## The card counts as being where the device is (Home Assistant's localization places Bluetooth
## scanners there). If the device is somewhere else, the settings put a marker at its
## real location instead, saved as device_offset.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const BoundingBoxTools = preload ("res://lib/utils/mesh/bounding_box_tools.gd")
const DeviceMarker = preload ("./device_marker.gd")

const PADDING = 0.012
const HEADER_HEIGHT = 0.04
const GAP = 0.012
const MIN_WIDTH = 0.16
const BUTTON_SIZE = 0.022
## The card always sits at least this far behind the children's origin, further
## if a child reaches back (e.g. the light bulb), so the pointer hits the children first.
const MIN_BACK = 0.025
const BACK_MARGIN = 0.005
const CARD_DEPTH = 0.004
## Size of a child that doesn't draw anything yet.
const FALLBACK_SIZE = Vector3(0.05, 0.05, 0.01)
## Children size their cards once their state arrives, so the layout is checked regularly.
const LAYOUT_INTERVAL = 0.25
const SETTINGS_SIZE = Vector2(0.2, 0.1)
## Where a new marker appears, from the card: a bit below it.
const NEW_MARKER_OFFSET = Vector3(0, -0.12, 0.03)

var title := ""
var device_icon := "widgets"
var columns := 2
var collapsed := false

## Where the device really is, if not at the card: offset from the card's position in
## its unscaled frame, so scaling the card doesn't move it. null: at the card.
var device_offset = null

var _settings: Node3D
var _elsewhere_button: Button3D
var _marker_hint: Label3D
var _marker: DeviceMarker
var _marker_line: MeshInstance3D

## One entry per child as saved: {id, interface?, options?}
var _children_data: Array = []
## Child entities currently shown. Each one knows its entry by the "card_index" meta.
var _children: Array = []

var _content: Node3D
var _panel: Panel3D
var _collision: CollisionShape3D
var _header_icon: Label3D
var _title_label: Label3D
var _collapse_button: Button3D
var _card_size := Vector3.ZERO
var _layout_timer := 0.0

func _ready():
	super()
	icon.value = "widgets"

	_collision = get_node("CollisionShape3D")
	_collision.shape = BoxShape3D.new()

	_panel = UI.glass(self, Vector2(MIN_WIDTH, HEADER_HEIGHT))

	_header_icon = UI.label(self, device_icon, 20, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	_title_label = UI.label(self, title, 16, Vector3.ZERO)

	_collapse_button = UI.ButtonScene.instantiate()
	_collapse_button.icon = true
	_collapse_button.size = Vector3(BUTTON_SIZE, BUTTON_SIZE, 0.01)
	add_child(_collapse_button)
	_collapse_button.on_button_up.connect(_toggle_collapsed)

	_content = Node3D.new()
	_content.name = "Content"
	add_child(_content)

	_build_settings()
	_build_marker()

	R.effect(func(_arg):
		if show_settings.value:
			if _settings.get_parent() == null:
				add_child(_settings)
		elif _settings.get_parent() == self:
			remove_child(_settings)
			camera_follower.reset()
			if App.house != null:
				App.house.save_all_entities()
		_update_marker_shown()
	)

	_rebuild()

func _process(delta):
	_update_marker()

	_layout_timer -= delta
	if _layout_timer > 0:
		return
	_layout_timer = LAYOUT_INTERVAL
	_layout()

## house.gd calls this after the card entered the tree, so it rebuilds right away.
func set_options(options):
	if typeof(options) != TYPE_DICTIONARY:
		return

	title = str(options.get("title", ""))
	device_icon = str(options.get("icon", "widgets"))
	columns = maxi(1, int(options.get("columns", 2)))
	collapsed = bool(options.get("collapsed", false))

	_children_data = []
	for data in options.get("children", []):
		if typeof(data) == TYPE_DICTIONARY && data.has("id"):
			_children_data.append(data.duplicate(true))

	device_offset = null
	var offset = options.get("device_offset")
	if offset is Array && offset.size() == 3:
		device_offset = Vector3(float(offset[0]), float(offset[1]), float(offset[2]))

	if is_node_ready():
		_rebuild()
		_update_marker_shown()

func get_options():
	_sync_children_data()
	var options = {
		"version": 1,
		"title": title,
		"icon": device_icon,
		"columns": columns,
		"collapsed": collapsed,
		"children": _children_data.duplicate(true),
	}

	# A plain array, so the floor plan readers (localization, cards) need no parsing.
	if device_offset != null:
		options["device_offset"] = [snappedf(device_offset.x, 0.001), snappedf(device_offset.y, 0.001), snappedf(device_offset.z, 0.001)]

	return options

## The entities shown inside this card, for code that needs every placed entity.
func get_child_entities() -> Array:
	return _children.filter(func(child): return is_instance_valid(child))

func _toggle_collapsed():
	collapsed = !collapsed
	_rebuild()
	if App.house != null:
		App.house.save_all_entities()

## Copies the current options of the shown children back into their saved entries,
## so nothing is lost when they are rebuilt or hidden by collapsing.
func _sync_children_data():
	for child in get_child_entities():
		var index = child.get_meta("card_index", -1)
		if index < 0 || index >= _children_data.size():
			continue

		var data = {"id": child.entity_id}
		if child.has_method("get_interface"):
			data["interface"] = child.get_interface()
		var options = child.get_options() if child.has_method("get_options") else {}
		if typeof(options) == TYPE_DICTIONARY && !options.is_empty():
			data["options"] = options
		_children_data[index] = data

func _rebuild():
	_sync_children_data()

	for child in _children:
		if is_instance_valid(child):
			_content.remove_child(child)
			child.queue_free()
	_children = []

	for index in range(_children_data.size()):
		var data = _children_data[index]
		var child = EntityFactory.create_entity(str(data["id"]), data.get("interface", null))
		if child == null:
			continue

		child.set_meta("card_index", index)
		_content.add_child(child)

		# Grabbing a child moves the whole card: the event bubbles up to the card's Movable.
		var movable = child.get_node_or_null("Movable")
		if movable != null:
			movable.disabled = true

		if data.has("options") && child.has_method("set_options"):
			child.set_options(data["options"])

		_children.append(child)

		# Collapsed cards show only the first entity, the device's main one.
		if collapsed:
			break

	_header_icon.text = device_icon
	_collapse_button.label = "unfold_more" if collapsed else "unfold_less"
	_card_size = Vector3.ZERO
	_layout()

## Visible bounds of [param child] in its own space.
## While its settings are open the child keeps its last bounds, the panel isn't part of it.
func _measure(child: Node3D) -> AABB:
	if child.show_settings.value && child.has_meta("card_bounds"):
		return child.get_meta("card_bounds")

	var result = BoundingBoxTools.get_visible_bounds(child)
	if result == null:
		result = AABB(-FALLBACK_SIZE / 2, FALLBACK_SIZE)
	child.set_meta("card_bounds", result)
	return result

func _layout():
	var children = get_child_entities()
	var count = children.size()
	var cols = clampi(columns, 1, maxi(count, 1))
	var rows = ceili(count / float(cols))

	var bounds = children.map(_measure)

	var column_widths = []
	column_widths.resize(cols)
	column_widths.fill(0.0)
	var row_heights = []
	row_heights.resize(rows)
	row_heights.fill(0.0)
	var back = MIN_BACK

	for index in range(count):
		var box: AABB = bounds[index]
		var column = index % cols
		var row = floori(index / float(cols))
		column_widths[column] = max(column_widths[column], box.size.x)
		row_heights[row] = max(row_heights[row], box.size.y)
		back = max(back, -box.position.z + BACK_MARGIN)

	var content_width = _sum(column_widths) + GAP * (cols - 1)
	var content_height = _sum(row_heights) + GAP * maxi(rows - 1, 0)
	var width = max(content_width + PADDING * 2, MIN_WIDTH)
	var height = HEADER_HEIGHT + (content_height + PADDING if count > 0 else 0.0)
	var top = height / 2

	# Children, each centred in its cell
	var y = top - HEADER_HEIGHT
	for row in range(rows):
		var x = -content_width / 2
		for column in range(cols):
			var index = row * cols + column
			if index >= count:
				break

			var child: Node3D = children[index]
			var cell_center = Vector2(x + column_widths[column] / 2, y - row_heights[row] / 2)
			var box: AABB = bounds[index]
			var target = Vector3(cell_center.x - box.get_center().x, cell_center.y - box.get_center().y, 0)

			# The camera follower pulls a child out while its settings are open; leave it there.
			if !child.show_settings.value && !child.position.is_equal_approx(target):
				child.position = target

			x += column_widths[column] + GAP
		y -= row_heights[row] + GAP

	var card_size = Vector3(width, height, back)
	if card_size.is_equal_approx(_card_size):
		return
	_card_size = card_size

	# Card and header
	var surface = -back
	_panel.size = Vector2(width, height)
	_panel.position = Vector3(0, 0, surface)
	_collision.shape.size = Vector3(width, height, CARD_DEPTH)
	_collision.position = Vector3(0, 0, surface - CARD_DEPTH / 2)

	var header_y = top - HEADER_HEIGHT / 2
	var left = -width / 2 + PADDING
	_header_icon.position = Vector3(left + 0.01, header_y, surface + 0.001)
	_collapse_button.position = Vector3(width / 2 - PADDING - BUTTON_SIZE / 2, header_y, surface + 0.005)
	_title_label.position = Vector3(left + 0.024, header_y, surface + 0.001)
	UI.fit_label(_title_label, title, width - PADDING * 2 - 0.024 - BUTTON_SIZE - 0.006)

	_settings.position = Vector3(width / 2 + 0.01 + SETTINGS_SIZE.x / 2, top - SETTINGS_SIZE.y / 2, surface)

func _build_settings():
	_settings = Node3D.new()
	UI.glass(_settings, SETTINGS_SIZE)

	var left = -SETTINGS_SIZE.x / 2 + PADDING
	var right = SETTINGS_SIZE.x / 2 - 0.02
	var top = SETTINGS_SIZE.y / 2 - 0.018

	UI.label(_settings, "Device location", 18, Vector3(left, top, 0.001))
	var close = UI.icon_button(_settings, "close", Vector3(right, top, 0), 0.025)
	close.on_button_up.connect(func(): show_settings.value = false)

	UI.label(_settings, "Not at this card:", 16, Vector3(left, -0.004, 0.001))
	_elsewhere_button = UI.icon_button(_settings, "close", Vector3(right, -0.004, 0), 0.025)
	_elsewhere_button.toggleable = true
	_elsewhere_button.on_toggled.connect(_set_elsewhere)

	_marker_hint = UI.label(_settings, "Move the marker to the device.", 12, Vector3(left, -0.03, 0.001))
	_marker_hint.modulate = Color(1, 1, 1, 0.6)

## Where the card rests: while its settings are open, the camera follower holds it in
## front of the user, the marker stays relative to the card's resting place.
func _home_frame() -> Transform3D:
	var home = global_transform
	if camera_follower != null&&camera_follower.enabled&&camera_follower.initial_transform != null:
		home = camera_follower.initial_transform
	return Transform3D(home.basis.orthonormalized(), home.origin)

func _set_elsewhere(elsewhere: bool):
	if elsewhere == (device_offset != null):
		return

	if elsewhere:
		# Next to the card where the user sees it, which is in front of them while
		# the settings are open.
		var start = global_transform * NEW_MARKER_OFFSET
		device_offset = _home_frame().affine_inverse() * start
	else:
		device_offset = null

	_update_marker_shown()

func _build_marker():
	_marker = DeviceMarker.new()
	add_child(_marker)

	_marker_line = MeshInstance3D.new()
	_marker_line.top_level = true
	_marker_line.mesh = ImmediateMesh.new()
	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = DeviceMarker.COLOR
	_marker_line.material_override = material
	add_child(_marker_line)

## The marker is shown while the settings are open and the device is elsewhere.
func _update_marker_shown():
	if _marker == null:
		return

	var shown = show_settings.value&&device_offset != null
	UI.set_shown(_marker, shown)
	_marker_line.visible = shown
	_marker_hint.visible = device_offset != null

	_elsewhere_button.active = device_offset != null
	_elsewhere_button.label = "check" if device_offset != null else "close"

## Keeps the marker at the device: it follows the card when the card is placed by
## code (loading, lining up the house), but not when the user moves the card or the
## marker, then the offset follows the marker.
func _update_marker():
	if device_offset == null||_marker == null||!_marker.visible:
		return

	var home = _home_frame()
	var card_grabbed = get_node("Movable").initiator != null

	if _marker.is_grabbed()||card_grabbed:
		device_offset = home.affine_inverse() * _marker.global_position
	else:
		_marker.global_position = home * device_offset

	var line: ImmediateMesh = _marker_line.mesh
	line.clear_surfaces()
	line.surface_begin(Mesh.PRIMITIVE_LINES)
	line.surface_add_vertex(global_position)
	line.surface_add_vertex(_marker.global_position)
	line.surface_end()

static func _sum(values: Array) -> float:
	var total = 0.0
	for value in values:
		total += value
	return total
