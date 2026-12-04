extends Entity
## timer: a kitchen timer. Wind the knob to the minutes, press its face (or Start) to
## start; while it runs the knob winds back down with the time left, and its face says
## how long is left of how long. Beside it: start/pause, a minute more, cancel.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")

## The knob winds up to two hours, a minute per detent; a quick twist goes faster.
const MAX_MINUTES = 120
const ACCELERATION = 2.5
const ACCENT = Color(1.0, 0.78, 0.3)

const WIDTH = 0.29
const PAD = 0.016
const NAME_ROW = 0.038
const KNOB_SIZE = 0.12
const KEY_WIDTH = 0.09
const KEY_HEIGHT = 0.032
const KEY_GAP = 0.01

var panel: Panel3D
var icon_label: Label3D
var name_label: Label3D
var knob: Knob3D
var play_button: Button3D
var more_button: Button3D
var stop_button: Button3D

## The configured duration, as Home Assistant writes it.
var duration = "00:00:00"
var finishes_at = null
var running = false
var timer_state = "idle"
## Minutes wound on the knob while idle; null while it shows the configured duration.
var _wound = null

func _ready():
	super()
	icon.value = "timer"
	_build()

	var stateInfo = await HomeApi.get_state(entity_id)

	set_state(stateInfo)

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

	play_button.on_button_up.connect(_start_or_pause)
	knob.on_pressed.connect(func(_from_afar): _start_or_pause())
	knob.on_value_changed.connect(func(minutes):
		if timer_state != "idle":
			return
		_wind(int(minutes))
	)
	more_button.on_button_up.connect(_one_more_minute)
	stop_button.on_button_up.connect(func():
		if timer_state == "idle":
			return
		_wound = null
		HomeApi.set_state(entity_id, "cancel")
	)

	EventSystem.on_slow_tick.connect(_slow_tick)

func _build():
	var body = KNOB_SIZE + 0.05
	var height = NAME_ROW + body + PAD
	var top = height / 2
	var left = -WIDTH / 2 + PAD
	panel = UI.card(self, Vector2(WIDTH, height))

	icon_label = UI.label(self, "timer", 20, Vector3(left + 0.006, top - 0.02, 0), HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, "Timer", 20, Vector3(left + 0.02, top - 0.02, 0))

	var centre_y = top - NAME_ROW - body / 2
	knob = KnobScene.instantiate()
	knob.size = Vector3(KNOB_SIZE, KNOB_SIZE, 0.024)
	knob.min = 0
	knob.max = MAX_MINUTES
	knob.step = 1
	knob.acceleration = ACCELERATION
	knob.accent = ACCENT
	knob.position = Vector3(left + KNOB_SIZE / 2 + 0.02, centre_y, 0.002)
	add_child(knob)
	knob.stop_every = 30
	knob.stops = PackedStringArray(["0", "30", "60", "90", "2 h"])

	var key_x = WIDTH / 2 - PAD - KEY_WIDTH / 2
	var keys = []
	for text in ["Start", "+1 min", "Cancel"]:
		var key = UI.text_key(self, text, Vector3.ZERO, KEY_HEIGHT, 13)
		key.size = Vector3(KEY_WIDTH, KEY_HEIGHT, 0.01)
		keys.append(key)
	for i in keys.size():
		keys[i].position = Vector3(key_x, centre_y + (1 - i) * (KEY_HEIGHT + KEY_GAP), 0)
	play_button = keys[0]
	more_button = keys[1]
	stop_button = keys[2]

func _start_or_pause():
	if running:
		HomeApi.set_state(entity_id, "pause")
	elif timer_state == "paused":
		HomeApi.set_state(entity_id, "start")
	elif _wound != null and _wound > 0 and _wound * 60 != parse_duration(duration):
		HomeApi.set_state(entity_id, "start", {"duration": format_duration(_wound * 60)})
	elif parse_duration(duration) > 0:
		HomeApi.set_state(entity_id, "start")

## Idle, it winds the knob a minute further; running, it adds a minute to the time left.
func _one_more_minute():
	if timer_state == "idle":
		var minutes = _wound if _wound != null else ceili(parse_duration(duration) / 60.0)
		_wind(mini(minutes + 1, MAX_MINUTES))
		knob.value = _wound
	elif running:
		HomeApi.set_state(entity_id, "change", {"duration": "0:01:00"})

func _wind(minutes: int):
	_wound = minutes
	_show_time(_wound * 60)

func _slow_tick(_delta: float):
	if running == false:
		return

	if finishes_at != null:
		var time_left = maxi(0, finishes_at - roundi(Time.get_unix_time_from_system()))
		_show_time(time_left)
		_show_on_knob(time_left)

## Winds the knob to [param seconds], rounded up to the minute, like an egg timer.
func _show_on_knob(seconds: int):
	if not knob.is_turning():
		knob.value = ceili(seconds / 60.0)

## The face: the time left, and of how long while it runs; a hint while idle.
func _show_time(seconds: int):
	knob.face_text = format_clock(seconds)
	if timer_state == "idle":
		knob.label_unit = "press to start" if seconds > 0 else "turn to set"
	else:
		knob.label_unit = "of " + format_clock(parse_duration(duration))

func set_state(stateInfo):
	if stateInfo == null:
		return

	var state = str(stateInfo["state"])
	var attributes = UI.attributes_of(stateInfo)
	timer_state = state

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - 0.05)

	if attributes.get("duration") != null:
		duration = str(attributes["duration"])
	else:
		duration = "00:00:00"

	# Only an idle timer is wound; a running one turns back by itself
	knob.read_only = state != "idle"
	stop_button.disabled = state == "idle"
	UI.dim_button(stop_button, state == "idle")
	more_button.disabled = state == "paused"
	UI.dim_button(more_button, state == "paused")

	match state:
		"idle":
			running = false
			finishes_at = null
			if _wound == null:
				_show_time(parse_duration(duration))
				_show_on_knob(parse_duration(duration))
			else:
				_show_time(_wound * 60)
			play_button.label = "Start"
		"paused":
			running = false
			finishes_at = null
			_wound = null
			# Home Assistant stores the time left in "remaining" while a timer is paused.
			var remaining = parse_duration(str(attributes.get("remaining", duration)))
			_show_time(remaining)
			_show_on_knob(remaining)
			play_button.label = "Resume"
		"active":
			_wound = null
			if attributes.get("finishes_at") != null:
				finishes_at = Time.get_unix_time_from_datetime_string(attributes["finishes_at"])
				running = true
				_slow_tick(0)
			play_button.label = "Pause"
	# Start and Resume are what the timer is waiting for; Pause is a plain key
	UI.style_key(play_button, ACCENT if state != "active" else Color(0, 0, 0, 0))

## Seconds of "H:MM:SS" (or "MM:SS"); 0 if it isn't one.
static func parse_duration(text: String) -> int:
	var seconds = 0
	for part in text.split(":"):
		if not part.is_valid_int():
			return 0
		seconds = seconds * 60 + int(part)
	return seconds

## As Home Assistant takes it: "0:10:00".
@warning_ignore("integer_division")
static func format_duration(seconds: int) -> String:
	return "%d:%02d:%02d" % [seconds / 3600, seconds / 60 % 60, seconds % 60]

## As the face shows it: "04:12", or "1:02:05" from an hour.
static func format_clock(seconds: int) -> String:
	if seconds >= 3600:
		return format_duration(seconds)
	return "%02d:%02d" % [floori(seconds / 60.0), seconds % 60]
