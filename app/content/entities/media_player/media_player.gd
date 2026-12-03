extends Entity
## media_player: the cover with the title, artist and how far the track has played on
## the left; previous, play/pause and next as keys on the right, with the volume knob
## below them.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const ACCENT = Color(0.71, 0.61, 1.0)
const TILE_COLOR = Color(0.23, 0.185, 0.42)

const PAD = 0.018
const TILE = 0.13
const LEFT_WIDTH = 0.14
const GAP = 0.03
const RIGHT_WIDTH = 0.13
const WIDTH = PAD * 2 + LEFT_WIDTH + GAP + RIGHT_WIDTH
const KEY = 0.032
const PLAY_KEY = 0.042
const KNOB_SIZE = 0.09
## Thickness of the progress bar.
const BAR = 0.006

## Kept for saved layouts; the cover is always TILE wide now.
@export var image_width = 0.15

@onready var previous: Button3D = $Previous
@onready var next: Button3D = $Next
@onready var play: Button3D = $Play
@onready var logo: Sprite3D = $PlayingInfo/Logo
@onready var title: Label3D = $PlayingInfo/Title
@onready var artist: Label3D = $PlayingInfo/Artist
@onready var http_request = $PlayingInfo/HTTPRequest
@onready var volume_knob: Knob3D = $Volume
@onready var settings = $Settings

var playing = false
var volume = 50

var show_volume = R.state(true)
var show_image = R.state(true)

var panel: Panel3D
var tile: Panel3D
var tile_icon: Label3D
var progress_track: Panel3D
var progress_fill: Panel3D
var elapsed_label: Label3D
var duration_label: Label3D

## Seconds into the track when [member _position_at] (unix time) was reported; -1 unknown.
var _position := -1.0
var _position_at := -1.0
var _duration := -1.0

func _ready():
	super()

	remove_child(settings)
	_build()

	R.effect(func(_arg):
		if show_settings.value:
			add_child(settings)
		elif settings.is_inside_tree():
			remove_child(settings)
			camera_follower.reset()
			App.house.save_all_entities()
	)

	R.effect(func(_arg):
		if show_volume.value:
			if volume_knob.get_parent() == null:
				add_child(volume_knob)
		elif volume_knob.get_parent() == self:
			remove_child(volume_knob)
		_layout()
	)

	R.effect(func(_arg):
		_layout()
	)

	icon.value = "pause_circle"

	var stateInfo = await HomeApi.get_state(entity_id)
	set_state(stateInfo)

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

	previous.on_button_down.connect(func():
		HomeApi.set_state(entity_id, "previous")
	)

	play.on_button_down.connect(func():
		if playing:
			HomeApi.set_state(entity_id, "pause")
		else:
			HomeApi.set_state(entity_id, "play")
	)

	next.on_button_down.connect(func():
		HomeApi.set_state(entity_id, "next")
	)

	volume_knob.on_value_changed.connect(set_volume)

func _build():
	panel = UI.card(self, Vector2(WIDTH, 0.2))

	tile = UI.glass(self, Vector2(TILE, TILE))
	tile.corner_radius = 0.016
	tile.fill = TILE_COLOR
	tile.fill_border = Color(1, 1, 1, 0.08)
	tile.material_override.render_priority = 2
	tile_icon = UI.label(tile, "music_note", 64, Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER, true)
	tile_icon.modulate = Color(0.8, 0.72, 1.0)
	# Over the card, which is see-through
	logo.render_priority = 12

	for label in [title, artist]:
		label.outline_size = 0
		label.render_priority = 15
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.font_size = 16
	title.font = UI.CaptionFont
	title.modulate = UI.TEXT_COLOR
	artist.font_size = 12
	artist.modulate = UI.MUTED_COLOR

	progress_track = UI.glass(self, Vector2(LEFT_WIDTH, BAR))
	progress_track.corner_radius = BAR / 2
	progress_track.border = 0.0
	progress_track.fill = Color(0.26, 0.27, 0.31, 1)
	progress_track.fill_border = Color(0, 0, 0, 0)
	progress_track.material_override.render_priority = 10
	progress_fill = UI.glass(self, Vector2(LEFT_WIDTH, BAR))
	progress_fill.corner_radius = BAR / 2
	progress_fill.border = 0.0
	progress_fill.fill = ACCENT
	progress_fill.fill_border = Color(0, 0, 0, 0)
	progress_fill.material_override.render_priority = 11
	elapsed_label = UI.label(self, "", 10, Vector3.ZERO)
	elapsed_label.modulate = UI.MUTED_COLOR
	duration_label = UI.label(self, "", 10, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	duration_label.modulate = UI.MUTED_COLOR

	for key in [previous, next]:
		key.size = Vector3(KEY, KEY, 0.01)
		key.font_size = 18
		UI.style_key(key)
	play.size = Vector3(PLAY_KEY * 1.15, PLAY_KEY, 0.012)
	play.font_size = 24
	UI.style_key(play, ACCENT)

	volume_knob.size = Vector3(KNOB_SIZE, KNOB_SIZE, 0.02)
	volume_knob.accent = ACCENT
	volume_knob.face_icon = "volume_up"
	volume_knob.label_unit = ""
	volume_knob.acceleration = 2.0

## The cover and track on the left, keys over the volume on the right.
func _layout():
	if panel == null:
		return
	var has_tile = show_image.value
	var has_volume = show_volume.value
	var has_progress = _duration > 0

	var left_height = (TILE + 0.012 if has_tile else 0.0) + 0.04 + (0.026 if has_progress else 0.0)
	var right_height = PLAY_KEY + (0.018 + KNOB_SIZE + 0.012 if has_volume else 0.0)
	var height = maxf(left_height, right_height) + PAD * 2
	var top = height / 2
	var x0 = -WIDTH / 2 + PAD

	# Left: cover, title and artist, progress
	var y = top - PAD
	tile.visible = has_tile
	logo.visible = has_tile and logo.texture != null
	if has_tile:
		tile.position = Vector3(x0 + TILE / 2, y - TILE / 2, 0.0005)
		logo.position = tile.position + Vector3(0, 0, 0.001)
		y -= TILE + 0.012
	title.position = Vector3(x0, y - 0.01, 0)
	artist.position = Vector3(x0, y - 0.028, 0)
	y -= 0.04
	for node in [progress_track, progress_fill, elapsed_label, duration_label]:
		node.visible = has_progress
	if has_progress:
		progress_track.position = Vector3(x0 + LEFT_WIDTH / 2, y - 0.006, 0.0005)
		elapsed_label.position = Vector3(x0, y - 0.017, 0)
		duration_label.position = Vector3(x0 + LEFT_WIDTH, y - 0.017, 0)
		_update_progress()

	# Right: the keys, the knob below them
	var xr = x0 + LEFT_WIDTH + GAP + RIGHT_WIDTH / 2
	var ry = top - PAD - (0.0 if has_volume else (height - PAD * 2 - PLAY_KEY) / 2)
	play.position = Vector3(xr, ry - PLAY_KEY / 2, 0)
	previous.position = Vector3(xr - play.size.x / 2 - 0.008 - KEY / 2, ry - PLAY_KEY / 2, 0)
	next.position = Vector3(xr + play.size.x / 2 + 0.008 + KEY / 2, ry - PLAY_KEY / 2, 0)
	volume_knob.position = Vector3(xr, ry - PLAY_KEY - 0.018 - KNOB_SIZE / 2, 0.002)

	UI.resize_card(self, panel, Vector2(WIDTH, height))

func set_volume(value):
	volume = value
	HomeApi.set_state(entity_id, "volume", {"volume_level": value / 100})

func set_state(stateInfo):
	if stateInfo == null:
		return

	var state = stateInfo["state"]
	# Players don't always report every attribute (e.g. no title for a stream)
	var attributes = UI.attributes_of(stateInfo)

	# Update the media info in every state: a paused player still has a track loaded,
	# and an idle/off one has none, which must clear the previous (or placeholder) info.
	# entity_picture_local only exists when entity_picture points to an outside
	# address; otherwise entity_picture already is the Home Assistant proxy path.
	var picture = attributes.get("entity_picture_local")
	if picture == null:
		picture = attributes.get("entity_picture")
	if picture != null:
		load_image(str(picture))
	else:
		_clear_image()

	if attributes.get("media_title") != null:
		UI.fit_label(title, str(attributes["media_title"]), LEFT_WIDTH)
		UI.fit_label(artist, str(attributes["media_artist"]) if attributes.get("media_artist") != null else "", LEFT_WIDTH)
	else:
		UI.fit_label(title, UI.entity_name(entity_id, attributes), LEFT_WIDTH)
		artist.text = str(state).capitalize()
	tile_icon.text = "music_note" if state in ["playing", "paused", "buffering"] else "speaker"

	if attributes.get("volume_level") != null:
		volume = float(attributes["volume_level"]) * 100
		# Don't fight a hand that is still turning it
		if not volume_knob.is_turning():
			volume_knob.value = volume

	playing = state == "playing"
	play.label = "pause" if playing else "play_arrow"
	icon.value = "play_circle" if playing else "pause_circle"

	_duration = float(attributes["media_duration"]) if attributes.get("media_duration") != null else -1.0
	_position = float(attributes["media_position"]) if attributes.get("media_position") != null else -1.0
	var updated = UI.parse_timestamp(attributes.get("media_position_updated_at"))
	_position_at = float(updated) if updated > 0 else -1.0
	if _position < 0:
		_duration = -1.0

	_layout()

## While playing, the bar moves on from the last reported position.
func _process(_delta):
	if playing and _duration > 0:
		_update_progress()

func _update_progress():
	var position_now = _position
	if playing and _position_at > 0:
		position_now += Time.get_unix_time_from_system() - _position_at
	var fraction = clampf(position_now / _duration, 0.0, 1.0)
	var width = maxf(LEFT_WIDTH * fraction, BAR)
	progress_fill.size = Vector2(width, BAR)
	progress_fill.position = progress_track.position + Vector3(-LEFT_WIDTH / 2 + width / 2, 0, 0.0002)
	elapsed_label.text = _clock(minf(position_now, _duration))
	duration_label.text = _clock(_duration)

## 102 -> "1:42", 3725 -> "1:02:05"
static func _clock(seconds: float) -> String:
	var total = int(maxf(seconds, 0))
	if total >= 3600:
		return "%d:%02d:%02d" % [floori(total / 3600.0), floori(total / 60.0) % 60, total % 60]
	return "%d:%02d" % [floori(total / 60.0), total % 60]

var _image_url = ""

func _clear_image():
	if _image_url == "" and logo.texture == null:
		return
	_image_url = ""
	http_request.cancel_request()
	logo.texture = null
	_layout()

func load_image(url: String):
	if url.begins_with("/"):
		url = HomeApi.get_http_url() + url

	# State updates arrive often while playing; only fetch when the cover changes
	if url == _image_url:
		return
	_image_url = url

	http_request.cancel_request()
	http_request.request(url)

	var result = await http_request.request_completed

	if url != _image_url:
		return # a newer cover was requested meanwhile

	if result[0] != HTTPRequest.RESULT_SUCCESS||result[1] != 200:
		print("Error loading image: ", result[0], " ", result[1])
		_image_url = ""
		return

	var image = Image.new()
	var error = image.load_jpg_from_buffer(result[3])
	if error != OK:
		error = image.load_png_from_buffer(result[3])
	if error != OK:
		error = image.load_webp_from_buffer(result[3])

	if error != OK||image.get_size().x == 0:
		print("Error loading image: ", error)
		_image_url = ""
		return

	var texture = ImageTexture.create_from_image(image)
	logo.texture = texture
	# The cover fills the tile
	logo.pixel_size = TILE / maxf(image.get_size().x, image.get_size().y)
	_layout()

func get_options():
	return {
		"show_volume": show_volume.value,
		"show_image": show_image.value
	}

func set_options(options):
	if options.has("show_volume"): show_volume.value = options["show_volume"]
	if options.has("show_image"): show_image.value = options["show_image"]
