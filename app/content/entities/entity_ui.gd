extends RefCounted
## Builders for the glass-card look shared by the code-built entities
## (select, climate, lock, text, date/time). Matches the timer entity's styling.

const PanelScene = preload ("res://content/ui/components/panel/panel.tscn")
const ButtonScene = preload ("res://content/ui/components/button/button.tscn")
const SelectScene = preload ("res://content/ui/components/select/select.tscn")
const InputScene = preload ("res://content/ui/components/input/input.tscn")
const SliderScene = preload ("res://content/ui/components/slider/slider.tscn")
const IconFont = preload ("res://assets/icons/icons.tres")
## Label3D's font when none is set (the project's theme font).
const DefaultFont = preload ("res://assets/fonts/Montserrat-Medium.ttf")
const DeviceUtils = preload ("res://content/ui/menu/edit/device_utils.gd")
const CaptionFont = preload ("res://assets/fonts/Montserrat-SemiBold.ttf")

## The look shared by the widgets: a dark card, keys a shade lighter, light text and
## muted grey captions.
## The colours come from Panel3D, so the menu and the rest of the app look the same.
const CARD_COLOR = Panel3D.CARD_COLOR
const CARD_BORDER = Panel3D.CARD_BORDER
const KEY_COLOR = Panel3D.KEY_COLOR
const KEY_BORDER = Panel3D.KEY_BORDER
## A recessed tile for a value: a field, a drum, the counter's digits, a picture.
const WELL_COLOR = Panel3D.WELL_COLOR
const WELL_BORDER = Panel3D.WELL_BORDER
const TEXT_COLOR = Color(0.93, 0.94, 0.96)
const MUTED_COLOR = Color(0.66, 0.68, 0.72)
## Text on an accent-coloured key or chip.
const ON_ACCENT = Color(0.09, 0.075, 0.04)

## Glass card of [param size] centred on the parent; also sizes the entity's collision
## shape so the whole card can be grabbed and moved.
static func card(entity: Node3D, size: Vector2) -> Panel3D:
	var panel = glass(entity, size)
	panel.corner_radius = 0.016
	panel.fill = CARD_COLOR
	panel.fill_border = CARD_BORDER
	# Drawn before everything on it: both are see-through, and sorted by distance the card
	# would cover the keys on its far side when seen at an angle. It also hides what is
	# behind it, like another widget's labels.
	panel.background = true

	var collision: CollisionShape3D = entity.get_node("CollisionShape3D")
	collision.shape = BoxShape3D.new()
	resize_card(entity, panel, size)
	return panel

## Panel of [param size] centred on [param parent], in the card's colours, e.g. for a
## settings panel; set its fill for anything else.
static func glass(parent: Node3D, size: Vector2) -> Panel3D:
	var panel: Panel3D = PanelScene.instantiate()
	panel.size = size
	panel.corner_radius = 0.012
	parent.add_child(panel)
	panel.fill = CARD_COLOR
	panel.fill_border = CARD_BORDER
	return panel

## A panel behind other controls, like a settings panel: drawn before them so it
## can't cover them.
static func backdrop(parent: Node3D, size: Vector2) -> Panel3D:
	var panel = glass(parent, size)
	panel.background = true
	return panel

## A well: a dark recessed tile of [param size] for a value, like a drum's or the
## counter's digits.
static func well(parent: Node3D, size: Vector2) -> Panel3D:
	var panel = glass(parent, size)
	panel.corner_radius = 0.006
	panel.fill = WELL_COLOR
	panel.fill_border = WELL_BORDER
	panel.material_override.render_priority = 2
	return panel
## Changes the card (and grab shape) to [param size], centred at [param center_y].
## Used by widgets that drop rows for features a device doesn't support.
static func resize_card(entity: Node3D, panel: Panel3D, size: Vector2, center_y := 0.0):
	panel.size = size
	panel.position.y = center_y
	var collision: CollisionShape3D = entity.get_node("CollisionShape3D")
	collision.shape.size = Vector3(size.x, size.y, 0.02)
	collision.position = Vector3(0, center_y, -0.01)

static func label(parent: Node3D, text: String, font_size: int, position: Vector3, alignment := HORIZONTAL_ALIGNMENT_LEFT, icon := false) -> Label3D:
	var node = Label3D.new()
	node.text = text
	node.pixel_size = 0.001
	node.font_size = font_size
	node.outline_size = 0
	node.render_priority = 15
	node.outline_render_priority = 14
	node.horizontal_alignment = alignment
	node.position = position
	if icon:
		node.font = IconFont
	parent.add_child(node)
	return node

## Icon button; [param size] is the square edge length.
static func icon_button(parent: Node3D, icon_name: String, position: Vector3, size := 0.03, echo := false) -> Button3D:
	var button: Button3D = ButtonScene.instantiate()
	button.size = Vector3(size, size, 0.01)
	button.label = icon_name
	button.icon = true
	button.echo = echo
	button.position = position
	parent.add_child(button)
	style_key(button)
	return button

## A key: a dark rounded square that sinks when pressed. [param accent] fills it, for the
## active one of a group (a mode, play while paused); Color(0, 0, 0, 0) for a plain key.
static func style_key(button: Button3D, accent := Color(0, 0, 0, 0)):
	var panel: Panel3D = button.get_node("Body/Panel3D")
	panel.corner_radius = minf(button.size.x, button.size.y) * 0.28
	panel.fill = accent if accent.a > 0 else KEY_COLOR
	panel.fill_border = Color(accent, 0.6) if accent.a > 0 else KEY_BORDER
	button.get_node("Body/Label").modulate = ON_ACCENT if accent.a > 0 else TEXT_COLOR

## A key with a word on it, sized to fit; [param icon_name] goes in front when given.
static func text_key(parent: Node3D, text: String, position: Vector3, height := 0.03, font_size := 14) -> Button3D:
	var button: Button3D = ButtonScene.instantiate()
	var width = text_width(text, font_size) + height * 0.9
	button.size = Vector3(width, height, 0.01)
	button.font_size = font_size
	button.label = text
	button.position = position
	parent.add_child(button)
	style_key(button)
	return button

## A chip: a small pill for one choice of a few (an effect, a preset, a fan level).
## [method set_chip] fills the selected one.
static func chip(parent: Node3D, text: String, position: Vector3, font_size := 13) -> Button3D:
	var height = 0.024
	var button: Button3D = ButtonScene.instantiate()
	button.size = Vector3(text_width(text, font_size) + 0.016, height, 0.006)
	button.font_size = font_size
	button.label = text
	button.position = position
	parent.add_child(button)
	button.get_node("Body/Label").width = 1000
	button.get_node("Body/Label").autowrap_mode = TextServer.AUTOWRAP_OFF
	set_chip(button, false)
	return button

static func set_chip(button: Button3D, selected: bool, accent := Color(1.0, 0.78, 0.3)):
	var panel: Panel3D = button.get_node("Body/Panel3D")
	panel.corner_radius = button.size.y / 2
	panel.fill = accent if selected else Color(0.2, 0.21, 0.25, 1)
	panel.fill_border = Color(0, 0, 0, 0) if selected else Color(1, 1, 1, 0.1)
	button.get_node("Body/Label").modulate = ON_ACCENT if selected else Color(0.87, 0.88, 0.91)

## Lays [param chips] out in rows from [param origin] (the first chip's left edge),
## wrapping at [param width]. Returns the height used.
static func flow(chips: Array, origin: Vector3, width: float, gap := 0.006) -> float:
	var x = 0.0
	var y = 0.0
	for chip_node in chips:
		var w = chip_node.size.x
		if x > 0 and x + w > width:
			x = 0.0
			y -= chip_node.size.y + gap
		chip_node.position = origin + Vector3(x + w / 2, y, 0)
		x += w + gap
	return -y + (chips[0].size.y if not chips.is_empty() else 0.0)

## A round colour swatch to tap; [method set_swatch] rings the selected one in white.
static func swatch(parent: Node3D, color: Color, position: Vector3, diameter := 0.026) -> Button3D:
	var button: Button3D = ButtonScene.instantiate()
	button.size = Vector3(diameter, diameter, 0.006)
	button.label = ""
	button.position = position
	parent.add_child(button)
	var panel: Panel3D = button.get_node("Body/Panel3D")
	panel.corner_radius = diameter / 2
	panel.fill = color
	set_swatch(button, false)
	return button

static func set_swatch(button: Button3D, selected: bool):
	var panel: Panel3D = button.get_node("Body/Panel3D")
	panel.fill_border = Color.WHITE if selected else Color(1, 1, 1, 0.15)
	panel.border = 3.0 if selected else 0.6

## A pill switch with a round thumb that slides to the right when on; see
## [method set_toggle]. It is a button, so it sinks under a finger like a key.
static func toggle(parent: Node3D, position: Vector3, height := 0.026) -> Button3D:
	var button: Button3D = ButtonScene.instantiate()
	button.size = Vector3(height * 1.75, height, 0.008)
	button.label = ""
	button.position = position
	parent.add_child(button)
	button.get_node("Body/Panel3D").corner_radius = height / 2
	var thumb: Panel3D = PanelScene.instantiate()
	thumb.name = "Thumb"
	# Its setters need the material, made when it enters the tree
	button.get_node("Body").add_child(thumb)
	var diameter = height - 0.006
	thumb.size = Vector2(diameter, diameter)
	thumb.corner_radius = diameter / 2
	thumb.fill_border = Color(0, 0, 0, 0)
	# Over the track, which is drawn with the other keys
	thumb.material_override.render_priority = 12
	thumb.position.z = button.size.z / 2 + 0.0005
	set_toggle(button, false)
	return button

static func set_toggle(button: Button3D, on: bool, accent := Color(1.0, 0.78, 0.3)):
	var panel: Panel3D = button.get_node("Body/Panel3D")
	panel.fill = accent if on else Color(0.24, 0.25, 0.29, 1)
	panel.fill_border = Color(0, 0, 0, 0) if on else Color(1, 1, 1, 0.12)
	var thumb: Panel3D = button.get_node("Body/Thumb")
	var travel = (button.size.x - button.size.y) / 2
	thumb.position.x = travel if on else -travel
	thumb.fill = Color(0.96, 0.96, 0.97) if on else Color(0.7, 0.72, 0.76)

## A small uppercase heading over a group of controls ("COLOUR", "EFFECTS").
static func caption(parent: Node3D, text: String, position: Vector3, alignment := HORIZONTAL_ALIGNMENT_LEFT) -> Label3D:
	var node = label(parent, text.to_upper(), 12, position, alignment)
	node.font = CaptionFont
	node.modulate = MUTED_COLOR
	return node

## Width in metres of [param text] at [param font_size] in the default font.
static func text_width(text: String, font_size: int, font: Font = null) -> float:
	var used = font if font != null else DefaultFont
	return used.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x * 0.001

static func select(parent: Node3D, position: Vector3, width: float) -> Select3D:
	var node: Select3D = SelectScene.instantiate()
	node.size = Vector3(width, 0.03, 0.01)
	node.position = position
	parent.add_child(node)
	return node

## Horizontal slider without the value label (the widgets show the value themselves).
static func slider(parent: Node3D, position: Vector3, width: float, min_value := 0.0, max_value := 100.0, step := 1.0) -> Slider3D:
	var node: Slider3D = SliderScene.instantiate()
	node.position = position
	node.show_label = false
	parent.add_child(node)
	node.size = Vector3(width, 0.02, 0.01)
	node.step = step
	node.min = min_value
	node.max = max_value
	return node

static func input(parent: Node3D, position: Vector3, width: float) -> Input3D:
	var node: Input3D = InputScene.instantiate()
	node.size = Vector3(width, 0.03, 0.01)
	node.position = position
	# The menu's size reads too big on a card
	for path in ["Body/Label", "Body/Placeholder"]:
		node.get_node(path).font_size = 14
	parent.add_child(node)
	return node

## friendly_name, or the entity id when Home Assistant doesn't send one.
static func entity_name(entity_id: String, attributes: Dictionary) -> String:
	var name = attributes.get("friendly_name")
	return str(name) if name != null else entity_id

## Shortens [param text] with an ellipsis so [param node] stays within [param max_width] meters.
static func fit_label(node: Label3D, text: String, max_width: float):
	var font = node.font if node.font != null else DefaultFont
	node.text = DeviceUtils.fit_text(text, node.font_size, max_width, font)

## The option to select in a dropdown: [param value] if it is one of [param options], else null.
static func option_or_null(options: Dictionary, value):
	return value if options.has(value) else null

## Attributes of a state dictionary, never null.
static func attributes_of(state_info) -> Dictionary:
	if state_info == null:
		return {}
	var attributes = state_info.get("attributes", {})
	return attributes if attributes is Dictionary else {}

static func is_unavailable(state: String) -> bool:
	return state == "unavailable"||state == "unknown"

## supported_features bitmask, or [param fallback] when Home Assistant doesn't send it.
static func features_of(attributes: Dictionary, fallback: int) -> int:
	var features = attributes.get("supported_features")
	return int(features) if features != null else fallback

## Shows or hides a control. Hidden controls are also disabled, so their
## collision shapes stop catching rays and touches.
static func set_shown(node: Node3D, shown: bool):
	node.visible = shown
	node.process_mode = Node.PROCESS_MODE_INHERIT if shown else Node.PROCESS_MODE_DISABLED

## Dims a button's icon, e.g. while it can't be used.
static func dim_button(button: Button3D, dimmed: bool):
	# Only the alpha: an accent key keeps its dark text
	button.get_node("Body/Label").modulate.a = 0.4 if dimmed else 1.0

## A flat mesh to draw lines and bars into with [method draw_line] and
## [method draw_rects]; drawn over the card and its tiles, under text.
static func drawing(parent: Node3D, priority := 11) -> MeshInstance3D:
	var node = MeshInstance3D.new()
	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.render_priority = priority
	node.material_override = material
	node.mesh = ArrayMesh.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)
	return node

## Adds a line through [param points] (metres, in the node's plane) as a ribbon
## [param width] wide to [param node]'s mesh. With [param fill_to], a fill fades from
## the line down to that height. Call [method clear_drawing] first to redraw.
static func draw_line(node: MeshInstance3D, points: PackedVector2Array, width: float, color: Color, fill_to := INF):
	if points.size() < 2:
		return
	var vertices = PackedVector3Array()
	var colors = PackedColorArray()
	if fill_to != INF:
		var top = Color(color, color.a * 0.22)
		var bottom = Color(color, 0.0)
		for i in points.size() - 1:
			var a = points[i]
			var b = points[i + 1]
			vertices.append_array([Vector3(a.x, a.y, 0), Vector3(b.x, b.y, 0), Vector3(a.x, fill_to, 0),
				Vector3(b.x, b.y, 0), Vector3(b.x, fill_to, 0), Vector3(a.x, fill_to, 0)])
			colors.append_array([top, top, bottom, top, bottom, bottom])
	var sides = []
	for i in points.size():
		var before = points[maxi(i - 1, 0)]
		var after = points[mini(i + 1, points.size() - 1)]
		var normal = (after - before).orthogonal().normalized()
		sides.append(normal * width / 2)
	for i in points.size() - 1:
		var a = points[i]
		var b = points[i + 1]
		var z = 0.0002
		vertices.append_array([Vector3(a.x + sides[i].x, a.y + sides[i].y, z), Vector3(b.x + sides[i + 1].x, b.y + sides[i + 1].y, z),
			Vector3(a.x - sides[i].x, a.y - sides[i].y, z), Vector3(b.x + sides[i + 1].x, b.y + sides[i + 1].y, z),
			Vector3(b.x - sides[i + 1].x, b.y - sides[i + 1].y, z), Vector3(a.x - sides[i].x, a.y - sides[i].y, z)])
		for j in 6:
			colors.append(color)
	_add_surface(node, vertices, colors)

## Adds filled rectangles (Rect2, metres) to [param node]'s mesh, each in its colour of
## [param colors] or all in one Color.
static func draw_rects(node: MeshInstance3D, rects: Array, colors):
	var vertices = PackedVector3Array()
	var vertex_colors = PackedColorArray()
	for i in rects.size():
		var r: Rect2 = rects[i]
		var color: Color = colors[i] if colors is Array else colors
		vertices.append_array([Vector3(r.position.x, r.end.y, 0), Vector3(r.end.x, r.end.y, 0), Vector3(r.position.x, r.position.y, 0),
			Vector3(r.end.x, r.end.y, 0), Vector3(r.end.x, r.position.y, 0), Vector3(r.position.x, r.position.y, 0)])
		for j in 6:
			vertex_colors.append(color)
	_add_surface(node, vertices, vertex_colors)

static func clear_drawing(node: MeshInstance3D):
	(node.mesh as ArrayMesh).clear_surfaces()

static func _add_surface(node: MeshInstance3D, vertices: PackedVector3Array, colors: PackedColorArray):
	if vertices.is_empty():
		return
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	(node.mesh as ArrayMesh).add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

## Makes [param node] wrap its text at [param width] meters.
static func wrap(node: Label3D, width: float):
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	node.width = width / node.pixel_size

# ---------------------------------------------------------------------------
# Time
# ---------------------------------------------------------------------------

## Seconds to add to a UTC unix time to get the local wall clock.
static func utc_offset() -> int:
	return int(Time.get_time_zone_from_system().bias) * 60

## Unix time (UTC) of a Home Assistant timestamp, or -1. Accepts
## "2026-11-20T10:00:00.123+01:00", "...Z", local "2026-11-20 10:00:00" and dates.
static func parse_timestamp(value) -> int:
	if value == null:
		return -1
	var text = str(value).strip_edges()
	if text.length() == 10:
		text += "T00:00:00"
	if text.length() < 19:
		return -1

	var unix = Time.get_unix_time_from_datetime_string(text.substr(0, 19).replace(" ", "T"))
	var rest = text.substr(19)
	if rest.begins_with("."):
		var i = 1
		while i < rest.length() and rest[i].is_valid_int():
			i += 1
		rest = rest.substr(i)

	if rest == "":
		return unix - utc_offset()
	if rest == "Z":
		return unix
	var parts = rest.substr(1).split(":")
	var offset = int(parts[0]) * 3600 + (int(parts[1]) * 60 if parts.size() > 1 else 0)
	return unix - offset if rest.begins_with("+") else unix + offset

## Local "18:42" for a unix time.
static func format_clock(unix: int) -> String:
	var d = Time.get_datetime_dict_from_unix_time(unix + utc_offset())
	return "%02d:%02d" % [d.hour, d.minute]

const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

## "Today", "Tomorrow", "Yesterday" or "Fri 21 Nov" for a unix time.
static func format_day(unix: int) -> String:
	var local = unix + utc_offset()
	var today = floori((Time.get_unix_time_from_system() + utc_offset()) / 86400.0)
	var day = floori(local / 86400.0)
	match day - today:
		0: return "Today"
		1: return "Tomorrow"
		-1: return "Yesterday"
	var d = Time.get_datetime_dict_from_unix_time(local)
	return "%s %d %s" % [WEEKDAYS[d.weekday], d.day, MONTHS[d.month - 1]]

## "40 s", "12 min", "3 h 5 min", "2 days" for a length of time in seconds.
static func format_duration(seconds: float) -> String:
	var s = maxi(int(seconds), 0)
	if s < 60:
		return "%d s" % s
	if s < 3600:
		return "%d min" % floori(s / 60.0)
	if s < 86400:
		var minutes = floori(s / 60.0) % 60
		return "%d h" % floori(s / 3600.0) + (" %d min" % minutes if minutes > 0 and s < 36000 else "")
	var days = floori(s / 86400.0)
	return "%d day%s" % [days, "" if days == 1 else "s"]

## When the entity's state last changed (unix), or -1 when Home Assistant didn't say.
static func last_changed(state_info) -> float:
	if not state_info is Dictionary:
		return -1.0
	var value = state_info.get("last_changed")
	if value is float or value is int:
		return float(value)
	return float(parse_timestamp(value)) if value != null else -1.0

## "just now", "5 min ago", "3 h ago", "2 days ago" (or "in ..." for the future).
static func format_relative(unix: int) -> String:
	var delta = int(Time.get_unix_time_from_system()) - unix
	var future = delta < 0
	delta = abs(delta)
	var text: String
	if delta < 60:
		return "just now"
	elif delta < 3600:
		text = "%d min" % floori(delta / 60.0)
	elif delta < 86400:
		text = "%d h" % floori(delta / 3600.0)
	else:
		var days = floori(delta / 86400.0)
		text = "%d day%s" % [days, "" if days == 1 else "s"]
	return "in " + text if future else text + " ago"

# ---------------------------------------------------------------------------
# Images
# ---------------------------------------------------------------------------

## Downloads an image from Home Assistant ([param path] like "/api/image_proxy/...").
## Returns null on failure. "res://" paths load a local texture (used by the gallery).
static func load_image(http_request: HTTPRequest, path: String) -> Texture2D:
	if path.begins_with("res://"):
		return load(path) if ResourceLoader.exists(path) else null

	if http_request.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return null
	var url = path if path.begins_with("http") else HomeApi.get_http_url() + path
	if http_request.request(url) != OK:
		return null

	var result = await http_request.request_completed
	if result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200:
		return null

	var content_type = "image/png"
	for header in result[2]:
		if header.to_lower().begins_with("content-type:"):
			content_type = header.substr(13).strip_edges().split(";")[0]

	var image = Image.new()
	var error = ERR_FILE_UNRECOGNIZED
	match content_type:
		"image/png": error = image.load_png_from_buffer(result[3])
		"image/jpeg", "image/jpg": error = image.load_jpg_from_buffer(result[3])
		"image/webp": error = image.load_webp_from_buffer(result[3])
		"image/bmp": error = image.load_bmp_from_buffer(result[3])
	if error != OK:
		return null
	return ImageTexture.create_from_image(image)
