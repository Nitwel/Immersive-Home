extends Entity
## camera: the feed in a frame, with a red dot while it streams live, and keys to go
## live, save a snapshot and make the picture bigger. The settings set the frame rate.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CameraFrame = preload ("./camera_frame.gd")

const PAD = 0.012
const FEED_WIDTH = 0.236
const BIG_FEED_WIDTH = 0.46
const KEY_HEIGHT = 0.03
const KEY_GAP = 0.006
const NAME_ROW = 0.024
## How long "Saved 17:42" shows after a snapshot, in seconds.
const SAVED_TIME = 4.0

const STATE_NAMES = {"idle": "Idle", "recording": "Recording", "streaming": "Streaming"}

@onready var settings = $Settings

var cam_active = R.state(false)
var cam_fps = R.state(10)
## Option: the picture at twice the size
var big = R.state(false)

var panel: Panel3D
var name_label: Label3D
var state_label: Label3D
var feed: CameraFrame
var live_key: Button3D
var snapshot_key: Button3D
var size_key: Button3D

var state := "unknown"
var _saved_until := 0.0

func _ready():
	super()
	icon.value = "photo_camera"

	panel = UI.card(self, Vector2(FEED_WIDTH + PAD * 2, 0.2))
	name_label = UI.label(self, entity_id, 14, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	state_label = UI.label(self, "", 11, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	state_label.modulate = UI.MUTED_COLOR

	feed = CameraFrame.new()
	feed.entity_id = entity_id
	add_child(feed)
	feed.resized.connect(_layout)

	live_key = UI.text_key(self, "Live", Vector3.ZERO, KEY_HEIGHT, 13)
	snapshot_key = UI.text_key(self, "Snapshot", Vector3.ZERO, KEY_HEIGHT, 13)
	size_key = UI.text_key(self, "Smaller", Vector3.ZERO, KEY_HEIGHT, 13)
	size_key.label = "Bigger"

	live_key.on_button_up.connect(func(): cam_active.value = not cam_active.value)
	snapshot_key.on_button_up.connect(_snapshot)
	size_key.on_button_up.connect(func():
		big.value = not big.value
		if App.house != null:
			App.house.save_all_entities()
	)

	remove_child(settings)
	R.effect(func(_arg):
		if show_settings.value:
			add_child(settings)
		elif settings.is_inside_tree():
			remove_child(settings)
			camera_follower.reset()
			App.house.save_all_entities()
	)

	R.effect(func(_arg):
		feed.live = cam_active.value
		UI.style_key(live_key, CameraFrame.LIVE_COLOR if cam_active.value else Color(0, 0, 0, 0))
	)
	R.effect(func(_arg):
		feed.fps = cam_fps.value
	)
	R.effect(func(_arg):
		feed.width = BIG_FEED_WIDTH if big.value else FEED_WIDTH
		size_key.label = "Smaller" if big.value else "Bigger"
		_layout()
	)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var available = state != "unavailable"
	feed.set_state(state_info)
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), feed.width - 0.07)
	for key in [live_key, snapshot_key]:
		key.disabled = not available
		UI.dim_button(key, not available)
	_show_state()
	_layout()

func _show_state():
	if Time.get_unix_time_from_system() < _saved_until:
		return
	state_label.text = STATE_NAMES.get(state, state.capitalize())

## Saves the current picture in Home Assistant's www folder, where it can be opened
## as /local/snapshots/<camera>_<time>.jpg.
func _snapshot():
	if state == "unavailable":
		return
	var now = Time.get_datetime_dict_from_system()
	var stamp = "%04d%02d%02d_%02d%02d%02d" % [now.year, now.month, now.day, now.hour, now.minute, now.second]
	HomeApi.set_state(entity_id, "snapshot", {"filename": "/config/www/snapshots/%s_%s.jpg" % [entity_id.split(".")[1], stamp]})
	state_label.text = "Saved %02d:%02d" % [now.hour, now.minute]
	_saved_until = Time.get_unix_time_from_system() + SAVED_TIME
	get_tree().create_timer(SAVED_TIME + 0.1).timeout.connect(_show_state)

func _layout():
	if feed == null or not feed.is_inside_tree():
		return
	var width = feed.width + PAD * 2
	var height = PAD * 2 + NAME_ROW + feed.height + 0.012 + KEY_HEIGHT
	var top = height / 2
	var left = -width / 2 + PAD
	var right = width / 2 - PAD

	name_label.position = Vector3(left, top - PAD - 0.008, 0)
	state_label.position = Vector3(right, top - PAD - 0.008, 0)
	feed.position = Vector3(0, top - PAD - NAME_ROW - feed.height / 2, 0.001)

	var y = top - PAD - NAME_ROW - feed.height - 0.012 - KEY_HEIGHT / 2
	var x = left
	for key in [live_key, snapshot_key]:
		key.position = Vector3(x + key.size.x / 2, y, 0)
		x += key.size.x + KEY_GAP
	# Bigger is about the frame, so it sits on the other side
	size_key.size.x = UI.text_width("Smaller", 13) + KEY_HEIGHT * 0.9
	size_key.position = Vector3(right - size_key.size.x / 2, y, 0)

	UI.resize_card(self, panel, Vector2(width, height))
	settings.position = Vector3(width / 2 + 0.17, 0, 0)

func get_options():
	return {
		"cam_active": cam_active.value,
		"cam_fps": cam_fps.value,
		"big": big.value,
	}

func set_options(options):
	if options.has("cam_active"): cam_active.value = options["cam_active"]
	if options.has("cam_fps"): cam_fps.value = options["cam_fps"]
	if options.has("big"): big.value = options["big"]
