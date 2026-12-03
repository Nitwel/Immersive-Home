extends Entity
## timer: a kitchen timer. Wind the knob to the minutes, press its face (or play) to
## start; while it runs the knob winds back down with the time left.

const Entity = preload ("../entity.gd")

## The knob winds up to two hours, a minute per detent; a quick twist goes faster.
const MAX_MINUTES = 120
const ACCELERATION = 2.5
const ACCENT = Color(1.0, 0.62, 0.3)

@onready var time_label: Label3D = $TimerLabel
@onready var name_label: Label3D = $NameLabel
@onready var icon_label: Label3D = $IconLabel
@onready var knob: Knob3D = $Knob

@onready var play_button: Button3D = $PlayButton
@onready var stop_button: Button3D = $StopButton

## The configured duration, as Home Assistant writes it.
var duration = "00:00:00"
var finishes_at = null
var running = false
var timer_state = "idle"
## Minutes wound on the knob while idle; null while it shows the configured duration.
var _wound = null

# Called when the node enters the scene tree for the first time.
func _ready():
	super()
	knob.min = 0
	knob.max = MAX_MINUTES
	knob.step = 1
	knob.acceleration = ACCELERATION
	knob.accent = ACCENT
	knob.show_label = false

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
		_wound = int(minutes)
		time_label.text = format_duration(_wound * 60)
	)

	stop_button.on_button_up.connect(func():
		_wound = null
		HomeApi.set_state(entity_id, "cancel")
	)

	EventSystem.on_slow_tick.connect(_slow_tick)

func _start_or_pause():
	if running:
		HomeApi.set_state(entity_id, "pause")
	elif timer_state == "paused":
		HomeApi.set_state(entity_id, "start")
	elif _wound != null and _wound > 0 and _wound * 60 != parse_duration(duration):
		HomeApi.set_state(entity_id, "start", {"duration": format_duration(_wound * 60)})
	elif parse_duration(duration) > 0:
		HomeApi.set_state(entity_id, "start")

func _slow_tick(_delta: float):
	if running == false:
		return

	if finishes_at != null:
		var time_left = maxi(0, finishes_at - roundi(Time.get_unix_time_from_system()))
		time_label.text = format_duration(time_left)
		_show_on_knob(time_left)

## Winds the knob to [param seconds], rounded up to the minute, like an egg timer.
func _show_on_knob(seconds: int):
	if not knob.is_turning():
		knob.value = ceili(seconds / 60.0)

func set_state(stateInfo):
	if stateInfo == null:
		return

	var state = str(stateInfo["state"])
	var attributes = stateInfo["attributes"]
	timer_state = state

	if attributes.has("friendly_name")&&attributes["friendly_name"] != null:
		name_label.text = attributes["friendly_name"]
	else:
		name_label.text = "Timer"

	if attributes.has("duration")&&attributes["duration"] != null:
		duration = str(attributes["duration"])
	else:
		duration = "00:00:00"

	stop_button.visible = state == "active"||state == "paused"
	stop_button.disabled = state == "idle"
	# Only an idle timer is wound; a running one turns back by itself
	knob.disabled = state != "idle"

	match state:
		"idle":
			running = false
			finishes_at = null
			if _wound == null:
				time_label.text = format_duration(parse_duration(duration))
				_show_on_knob(parse_duration(duration))
			play_button.position.x = 0.05
			play_button.label = "play_arrow"
		"paused":
			running = false
			finishes_at = null
			_wound = null
			# Home Assistant stores the time left in "remaining" while a timer is paused.
			var remaining = parse_duration(str(attributes.get("remaining", duration)))
			time_label.text = format_duration(remaining)
			_show_on_knob(remaining)
			play_button.position.x = 0.02
			play_button.label = "resume"
		"active":
			_wound = null
			if attributes.has("finishes_at")&&attributes["finishes_at"] != null:
				finishes_at = Time.get_unix_time_from_datetime_string(attributes["finishes_at"])
				running = true
				_slow_tick(0)

			play_button.position.x = 0.02
			play_button.label = "pause"

## Seconds of "H:MM:SS" (or "MM:SS"); 0 if it isn't one.
static func parse_duration(text: String) -> int:
	var seconds = 0
	for part in text.split(":"):
		if not part.is_valid_int():
			return 0
		seconds = seconds * 60 + int(part)
	return seconds

@warning_ignore("integer_division")
static func format_duration(seconds: int) -> String:
	return "%d:%02d:%02d" % [seconds / 3600, seconds / 60 % 60, seconds % 60]
