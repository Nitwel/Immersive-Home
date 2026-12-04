extends Entity
## person / device_tracker: the portrait ringed in the colour of where they are
## (green home, blue at a named zone, grey away), the zone as a chip, and a map like
## Home Assistant's map card with the home zone and the GPS accuracy around the
## position. Below: the room a Bermuda BLE tracker places them in, since when they
## are where they are, and their phone's battery. The settings switch the map to a
## 3D diorama with terrain, buildings and trees (map_3d.gd).

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const MapView = preload ("./map_view.gd")
const Map3D = preload ("./map_3d.gd")
const Tiles = preload ("./map_tiles.gd")
const MarkerShader = preload ("./marker.gdshader")
const MapPan = preload ("./map_pan.gd")

const WIDTH = 0.30
const PAD = 0.012
const MAP_SIZE = Vector2(0.276, 0.19)
## Top of the map, below the portrait, name and zone
const MAP_TOP = -0.074
const ROW_HEIGHT = 0.02
## Footprint of the 3D map (width x depth); tilted it fits the 2D map's area.
## Narrower than the card: its front edge comes towards the viewer and looks wider.
const MAP_3D_SIZE = Vector2(0.24, 0.19)
const AVATAR_SIZE = 0.052
const SETTINGS_SIZE = Vector2(0.18, 0.085)
## Zoom used when only the position is shown (home is too far away to fit).
const DEFAULT_ZOOM = 14
const DEFAULT_ZOOM_3D = 16
## Zoom out no further than this to fit home and the position together.
const MIN_FIT_ZOOM = 11

const ACCENT = Color(0.949, 0.353, 0.22)
const HOME_COLOR = Color(0.45, 0.85, 0.55)
const ZONE_COLOR = Color(0.42, 0.71, 1.0)
const AWAY_COLOR = Color(0.62, 0.64, 0.68)
const HOME_ZONE_COLOR = Color(0.45, 0.85, 0.55, 0.2)
const ACCURACY_COLOR = Color(0.35, 0.65, 1.0, 0.18)

var avatar: MeshInstance3D
var avatar_label: Label3D
var name_label: Label3D
var state_label: Label3D
var zone_chip: Panel3D
var panel: Panel3D
## Rows under the map: [icon, text] per row, for the room, since when and the battery
var rows: Array = []
var map: MapView
var map_3d: Map3D
var no_location_label: Label3D
var zoom_in: Button3D
var zoom_out: Button3D
## Back to following the position after the map was dragged
var recenter: Button3D
var settings: Node3D
var pan := MapPan.new()
## Map centre the user dragged to; null while the map follows the position.
var _pan_center = null
var picture_request := HTTPRequest.new()

## Option: show the 3D map instead of the flat one.
var use_3d_map = R.state(false)

var picture: Texture2D = null
var _picture_url := ""
var _state_info = null
var _home_zone = null
## Zoom steps the user added with the +/- buttons on top of the automatic zoom.
var _zoom_offset := 0.0
var _auto_zoom := DEFAULT_ZOOM
## Entities next to the person: Bermuda's area sensor and where the battery is read
var _area_id := ""
var _battery_id := ""
var _battery_name := ""
var _companions_found := false

func _ready():
	super()
	icon.value = "person" if entity_id.begins_with("person.") else "location_on"
	_build()
	_build_settings()

	R.effect(func(_arg):
		if show_settings.value:
			if settings.get_parent() == null:
				add_child(settings)
		elif settings.get_parent() == self:
			remove_child(settings)
			camera_follower.reset()
			if App.house != null:
				App.house.save_all_entities()
	)

	R.effect(func(_arg):
		use_3d_map.value
		_update_map()
	)

	_home_zone = await HomeApi.get_state("zone.home")
	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)
	await HomeApi.watch_state("zone.home", func(new_state):
		_home_zone = new_state
		_update_map()
	)

func _build():
	panel = UI.card(self, Vector2(WIDTH, 0.3))
	var top = -PAD - AVATAR_SIZE / 2.0
	var left = -WIDTH / 2.0 + PAD

	avatar = MeshInstance3D.new()
	avatar.mesh = QuadMesh.new()
	avatar.mesh.size = Vector2(AVATAR_SIZE, AVATAR_SIZE)
	var material = ShaderMaterial.new()
	material.shader = MarkerShader
	material.render_priority = 13
	material.set_shader_parameter("color", ACCENT)
	material.set_shader_parameter("border", 0.1)
	avatar.material_override = material
	avatar.position = Vector3(left + AVATAR_SIZE / 2.0, top, 0.001)
	add_child(avatar)
	avatar_label = UI.label(self, "", 20, avatar.position + Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER)

	var text_left = left + AVATAR_SIZE + 0.012
	name_label = UI.label(self, entity_id, 18, Vector3(text_left, top + 0.01, 0))
	name_label.font = UI.CaptionFont
	zone_chip = UI.glass(self, Vector2(0.05, 0.02))
	zone_chip.corner_radius = 0.01
	zone_chip.material_override.render_priority = 2
	state_label = UI.label(zone_chip, "", 12, Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER)
	state_label.font = UI.CaptionFont

	for i in 3:
		var row_icon = UI.label(self, "", 13, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
		row_icon.modulate = UI.MUTED_COLOR
		var row_text = UI.label(self, "", 12, Vector3.ZERO)
		row_text.modulate = Color(0.85, 0.86, 0.89)
		rows.append([row_icon, row_text])

	map = MapView.new()
	map.size = MAP_SIZE
	map.position = Vector3(0, MAP_TOP - MAP_SIZE.y / 2.0, 0.001)
	add_child(map)

	# The diorama hangs from the top edge of the map area and tilts towards the viewer.
	map_3d = Map3D.new()
	map_3d.size = MAP_3D_SIZE
	map_3d.position = Vector3(0, map.position.y + MAP_SIZE.y / 2.0, 0.002)
	map_3d.visible = false
	add_child(map_3d)

	no_location_label = UI.label(self, "No location", 18, map.position + Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER)
	no_location_label.modulate = Color(1, 1, 1, 0.6)

	zoom_in = UI.icon_button(self, "add", Vector3.ZERO, 0.022, true)
	zoom_out = UI.icon_button(self, "remove", Vector3.ZERO, 0.022, true)
	zoom_in.on_button_down.connect(func(): _change_zoom(1))
	zoom_out.on_button_down.connect(func(): _change_zoom(-1))
	recenter = UI.icon_button(self, "my_location", Vector3.ZERO, 0.022)
	recenter.on_button_up.connect(func():
		_pan_center = null
		_update_map()
	)

	add_child(pan)
	pan.changed.connect(func(new_center, new_zoom):
		_pan_center = new_center
		_zoom_offset = new_zoom - _auto_zoom
		_update_map()
	)

	add_child(picture_request)

func _build_settings():
	settings = Node3D.new()
	settings.position = Vector3(WIDTH / 2.0 + 0.01 + SETTINGS_SIZE.x / 2.0, -SETTINGS_SIZE.y / 2.0, 0)
	UI.backdrop(settings, SETTINGS_SIZE)
	var left = -SETTINGS_SIZE.x / 2.0 + 0.012
	var right = SETTINGS_SIZE.x / 2.0 - 0.02
	UI.label(settings, "Map Settings", 18, Vector3(left, SETTINGS_SIZE.y / 2.0 - 0.018, 0))
	UI.label(settings, "3D map:", 16, Vector3(left, -0.012, 0))

	var close = UI.icon_button(settings, "close", Vector3(right, SETTINGS_SIZE.y / 2.0 - 0.018, 0), 0.025)
	close.on_button_up.connect(func(): show_settings.value = false)

	var toggle: Button3D = UI.icon_button(settings, "close", Vector3(right, -0.012, 0), 0.025)
	toggle.toggleable = true
	R.bind(toggle, "active", use_3d_map, toggle.on_toggled)
	R.effect(func(_arg):
		toggle.label = "check" if use_3d_map.value else "close"
	)

func get_options():
	return {"map_3d": use_3d_map.value}

func set_options(options):
	if options.has("map_3d"): use_3d_map.value = options["map_3d"]

func set_state(state_info):
	if state_info == null:
		return
	_state_info = state_info

	var state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var person_name = UI.entity_name(entity_id, attributes)

	UI.fit_label(name_label, person_name, WIDTH - PAD * 2 - AVATAR_SIZE - 0.012 - (0.08 if use_3d_map.value else 0.0))
	state_label.text = _state_text(state)
	avatar_label.text = _initials(person_name)
	var color = zone_color(state)
	(avatar.material_override as ShaderMaterial).set_shader_parameter("color", color)
	zone_chip.fill = Color(color, 0.18)
	zone_chip.fill_border = Color(color, 0.5)
	state_label.modulate = color.lightened(0.2)
	var chip_width = UI.text_width(state_label.text, 12, UI.CaptionFont) + 0.018
	zone_chip.size = Vector2(chip_width, 0.02)
	zone_chip.position = Vector3(-WIDTH / 2.0 + PAD + AVATAR_SIZE + 0.012 + chip_width / 2, -PAD - AVATAR_SIZE / 2.0 - 0.012, 0.0005)

	var picture_url = attributes.get("entity_picture")
	_load_picture(str(picture_url) if picture_url != null else "")

	if not _companions_found:
		_companions_found = true
		_find_companions(attributes, person_name)
	_show_rows()
	_update_map()

func _update_map():
	if _state_info == null:
		return

	var state = str(_state_info["state"])
	var attributes = UI.attributes_of(_state_info)
	var location = _location(attributes)
	var accuracy = float(attributes.get("gps_accuracy", 0)) if attributes.get("gps_accuracy") != null else 0.0

	# Trackers without GPS (e.g. router based) only know home / not home.
	# Like Home Assistant, show them at the home zone while they are home.
	var home = _location(UI.attributes_of(_home_zone))
	if location == null and state == "home" and home != null:
		location = home
		accuracy = 0.0

	var has_location = location != null
	var in_3d = use_3d_map.value
	map.visible = has_location and not in_3d
	map_3d.visible = has_location and in_3d
	no_location_label.visible = not has_location
	zoom_in.visible = has_location
	zoom_out.visible = has_location
	zoom_in.disabled = not has_location
	zoom_out.disabled = not has_location
	recenter.visible = has_location and _pan_center != null
	recenter.disabled = not recenter.visible
	_place_zoom_buttons(in_3d)
	if not has_location:
		pan.stop()
		return

	var circles = []
	var markers = []

	var home_attributes = UI.attributes_of(_home_zone)
	if home != null:
		circles.append({"lat": home.x, "lon": home.y, "radius": float(home_attributes.get("radius", 100)), "color": HOME_ZONE_COLOR})
		markers.append({"lat": home.x, "lon": home.y, "text": "home", "icon": true, "color": Color(0.85, 0.5, 0.0), "diameter": 0.018})

	if accuracy > 0:
		circles.append({"lat": location.x, "lon": location.y, "radius": accuracy, "color": ACCURACY_COLOR})

	markers.append({"lat": location.x, "lon": location.y, "texture": picture, "text": avatar_label.text, "color": zone_color(state), "diameter": 0.028})

	# Fit home and the position together when they're close enough, like Home
	# Assistant's map fits its markers; otherwise centre on the position. The 3D
	# map starts closer, so houses are shown (they appear from zoom 15).
	var auto_zoom = DEFAULT_ZOOM_3D if in_3d else DEFAULT_ZOOM
	var center = location
	if home != null:
		var fit = map.fit_zoom([home, location])
		if fit >= MIN_FIT_ZOOM:
			auto_zoom = fit
			# Zoomed in past the fit, the midpoint would push both markers off the
			# map, so then follow the position instead.
			if _zoom_offset <= 0:
				center = (home + location) / 2.0
	_auto_zoom = auto_zoom
	if _pan_center != null:
		center = _pan_center

	var view = map_3d if in_3d else map
	view.circles = circles
	view.markers = markers
	view.center = center
	view.set_fractional_zoom(auto_zoom + _zoom_offset)
	view.refresh()

## On the flat map the zoom buttons sit in its corner; the diorama would cover
## them there, so in 3D they move up next to the name.
func _place_zoom_buttons(in_3d: bool):
	if in_3d:
		var y = -PAD - AVATAR_SIZE / 2.0
		zoom_in.position = Vector3(WIDTH / 2.0 - 0.024, y, 0.004)
		zoom_out.position = Vector3(WIDTH / 2.0 - 0.05, y, 0.004)
		recenter.position = Vector3(WIDTH / 2.0 - 0.076, y, 0.004)
	else:
		var x = MAP_SIZE.x / 2.0 - 0.018
		var y = map.position.y + MAP_SIZE.y / 2.0 - 0.018
		zoom_in.position = Vector3(x, y, 0.004)
		zoom_out.position = Vector3(x, y - 0.026, 0.004)
		recenter.position = Vector3(x, y - 0.052, 0.004)

## Pressing the map (not a button on it) starts dragging it; a second hand zooms.
func _on_press_down(event: EventPointer):
	if event.target in [self, map.body, map_3d.body]:
		pan.start(event, map_3d if use_3d_map.value else map)

func _on_press_up(event: EventPointer):
	pan.stop(event)

func _change_zoom(direction: int):
	# Keep the offset within the zoom limits, so zooming back works right away.
	# Buttons step to the next whole level, also after a pinch left it in between.
	_zoom_offset = clampi(roundi(_auto_zoom + _zoom_offset) + direction, Tiles.MIN_ZOOM, Tiles.MAX_ZOOM) - _auto_zoom
	_update_map()

## "Living room · since 17:42" (the room from Bermuda when there is one, else the
## zone), for pointing at a person from afar.
static func whereabouts(id: String, state_info) -> String:
	var attributes = UI.attributes_of(state_info)
	var place = _state_text(str(state_info.state)) if state_info != null else "Unknown"
	var trackers = [id] if not id.begins_with("person.") else attributes.get("device_trackers", []) + ([attributes.source] if attributes.get("source") != null else [])
	for tracker in trackers:
		var area = await HomeApi.get_state("sensor.%s_area" % str(tracker).split(".")[-1])
		if area != null and not UI.is_unavailable(str(area.state)):
			place = str(area.state)
			break
	var since = UI.last_changed(state_info)
	if since <= 0:
		return place
	return "%s · since %s" % [place, _since_text(since)]

## "17:42", "yesterday 23:10" or "Mon 1 Dec".
static func _since_text(since: float) -> String:
	var day = UI.format_day(int(since))
	match day:
		"Today": return UI.format_clock(int(since))
		"Yesterday": return "yesterday " + UI.format_clock(int(since))
	return day

## Green at home, blue at a named zone, grey away or unknown.
static func zone_color(state: String) -> Color:
	match state:
		"home": return HOME_COLOR
		"not_home", "unknown", "unavailable": return AWAY_COLOR
	return ZONE_COLOR

## Looks for what knows more about the person than their tracker: the area sensor
## Bermuda makes for a BLE tracker (sensor.<tracker>_area) and the battery of their
## phone (an attribute of the tracker, or sensor.<tracker>_battery_level).
func _find_companions(attributes: Dictionary, person_name: String):
	var trackers = []
	if entity_id.begins_with("person."):
		for tracker in attributes.get("device_trackers", []):
			trackers.append(str(tracker))
		if attributes.get("source") != null and str(attributes.source) not in trackers:
			trackers.append(str(attributes.source))
	else:
		trackers = [entity_id]

	for tracker in trackers:
		var object = tracker.split(".")[-1]
		var tracker_state = await HomeApi.get_state(tracker)
		if _area_id == "" and await HomeApi.get_state("sensor.%s_area" % object) != null:
			_area_id = "sensor.%s_area" % object
		if _battery_id == "":
			for candidate in [tracker, "sensor.%s_battery_level" % object, "sensor.%s_battery" % object]:
				var info = tracker_state if candidate == tracker else await HomeApi.get_state(candidate)
				if info != null and (candidate != tracker or UI.attributes_of(info).get("battery_level") != null):
					_battery_id = candidate
					# A tracker's own battery is just the battery; a person's, their phone's
					var tracker_name = UI.entity_name(tracker, UI.attributes_of(tracker_state)) if tracker_state != null else object
					var device = UI.DeviceUtils.strip_prefix(tracker_name, person_name)
					_battery_name = "Battery" if tracker == entity_id else device.substr(0, 1).to_upper() + device.substr(1)
					break

	for id in [_area_id, _battery_id]:
		if id != "" and id != entity_id:
			await HomeApi.watch_state(id, func(_new_state): _show_rows())
	_show_rows()

## The room, since when, and the battery; then sizes the card to the rows shown.
func _show_rows():
	if _state_info == null:
		return
	var texts = []
	if _area_id != "":
		var area = await HomeApi.get_state(_area_id)
		if area != null and not UI.is_unavailable(str(area.state)):
			texts.append(["meeting_room", "%s · via Bermuda" % area.state])
	var since = UI.last_changed(_state_info)
	if since > 0:
		var when = _since_text(since)
		texts.append(["schedule", "%s since %s" % [_state_text(str(_state_info.state)), when]])
	if _battery_id != "":
		var info = await HomeApi.get_state(_battery_id)
		var level = UI.attributes_of(info).get("battery_level") if _battery_id.begins_with("device_tracker.") or _battery_id.begins_with("person.") else (info.state if info != null else null)
		if level != null and str(level).is_valid_float():
			texts.append(["smartphone", "%s %d %%" % [_battery_name if _battery_name != "" else "Phone", roundi(float(level))]])

	var left = -WIDTH / 2.0 + PAD
	var y = MAP_TOP - MAP_SIZE.y - 0.008
	for i in rows.size():
		var shown = i < texts.size()
		rows[i][0].visible = shown
		rows[i][1].visible = shown
		if shown:
			rows[i][0].text = texts[i][0]
			rows[i][1].text = texts[i][1]
			rows[i][0].position = Vector3(left + 0.007, y - ROW_HEIGHT / 2, 0)
			rows[i][1].position = Vector3(left + 0.02, y - ROW_HEIGHT / 2, 0)
			y -= ROW_HEIGHT
	var height = -y + PAD - (0.004 if not texts.is_empty() else 0.008)
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2.0)

static func _location(attributes: Dictionary):
	if attributes.get("latitude") == null or attributes.get("longitude") == null:
		return null
	return Vector2(float(attributes["latitude"]), float(attributes["longitude"]))

static func _state_text(state: String) -> String:
	match state:
		"home": return "Home"
		"not_home": return "Away"
		"unknown", "unavailable": return state.capitalize()
	return state # zone name, e.g. "Work"

static func _initials(text: String) -> String:
	var words = text.split(" ", false)
	var result = ""
	for word in words.slice(0, 2):
		result += word.substr(0, 1).to_upper()
	return result

# ---------------------------------------------------------------------------
# Picture
# ---------------------------------------------------------------------------

func _load_picture(url: String):
	if url.begins_with("/"):
		var base = HomeApi.get_http_url()
		url = base + url if base != "" else ""

	if url == _picture_url:
		return
	_picture_url = url
	picture_request.cancel_request()

	if url == "":
		_set_picture(null)
		return

	picture_request.request(url)
	var result = await picture_request.request_completed
	if url != _picture_url:
		return # a newer picture was requested meanwhile

	var image = Image.new()
	if result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200 \
			or (image.load_jpg_from_buffer(result[3]) != OK and image.load_png_from_buffer(result[3]) != OK and image.load_webp_from_buffer(result[3]) != OK):
		_set_picture(null) # keep the initials
		return

	_set_picture(ImageTexture.create_from_image(_square(image)))

func _set_picture(texture: Texture2D):
	picture = texture
	var material: ShaderMaterial = avatar.material_override
	material.set_shader_parameter("has_picture", texture != null)
	material.set_shader_parameter("picture", texture)
	avatar_label.visible = texture == null
	_update_map()

## Crops to a centred square so the round marker isn't stretched.
static func _square(image: Image) -> Image:
	var side = mini(image.get_width(), image.get_height())
	return image.get_region(Rect2i(floori((image.get_width() - side) / 2.0), floori((image.get_height() - side) / 2.0), side, side))
