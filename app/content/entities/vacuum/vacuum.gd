extends Entity
## vacuum: the robot seen from above, ringed in the colour of what it does, with its
## state and battery below; beside it keys to start or pause, send it to the dock,
## locate it, stop it and clean a spot, and the suction levels as chips. Only supported
## controls are shown.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const PAD = 0.016
const ROBOT = 0.1
const LEFT_WIDTH = 0.11
const GAP = 0.022
const COLUMN_WIDTH = 0.17
const WIDTH = PAD * 2 + LEFT_WIDTH + GAP + COLUMN_WIDTH
const KEY_HEIGHT = 0.032
const KEY_GAP = 0.006

const CLEANING = Color(0.35, 0.82, 0.91)
const RETURNING = Color(1.0, 0.78, 0.3)
const ERROR = Color(1.0, 0.45, 0.3)

## VacuumEntityFeature flags
const FEATURE_PAUSE = 4
const FEATURE_STOP = 8
const FEATURE_RETURN_HOME = 16
const FEATURE_FAN_SPEED = 32
const FEATURE_BATTERY = 64
const FEATURE_LOCATE = 512
const FEATURE_CLEAN_SPOT = 1024
const FEATURE_START = 8192

const STATE_NAMES = {
	"cleaning": "Cleaning", "docked": "Docked", "idle": "Idle", "paused": "Paused",
	"returning": "Returning", "error": "Error",
}

var panel: Panel3D
var robot: Panel3D
var robot_icon: Label3D
var name_label: Label3D
var state_label: Label3D
var battery_icon: Label3D
var detail_label: Label3D
var start_button: Button3D
var stop_button: Button3D
var home_button: Button3D
var locate_button: Button3D
var spot_button: Button3D
var suction_caption: Label3D
var suction_chips: Array = []

var state := "unknown"
var features := 0
var _speeds: Array = []
var _speed := ""

func _ready():
	super()
	# The "vacuum" glyph renders with MSDF artefacts in the icon font.
	icon.value = "cleaning_services"

	panel = UI.card(self, Vector2(WIDTH, 0.15))
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO)
	name_label.font = UI.CaptionFont

	# The robot from above: a dark disc with a coloured rim
	robot = UI.glass(self, Vector2(ROBOT, ROBOT))
	robot.corner_radius = ROBOT / 2
	robot.fill = Color(0.16, 0.17, 0.2)
	robot.border = 4.0
	robot.material_override.render_priority = 2
	robot_icon = UI.label(robot, "cleaning_services", 40, Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER, true)

	state_label = UI.label(self, "", 14, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	state_label.font = UI.CaptionFont
	battery_icon = UI.label(self, "battery_full", 13, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	battery_icon.modulate = UI.MUTED_COLOR
	detail_label = UI.label(self, "", 11, Vector3.ZERO)
	detail_label.modulate = UI.MUTED_COLOR

	start_button = _key("Start")
	home_button = _key("Dock")
	locate_button = _key("Locate")
	stop_button = _key("Stop")
	spot_button = _key("Spot")
	suction_caption = UI.caption(self, "Suction", Vector3.ZERO)

	start_button.on_button_up.connect(_start_or_pause)
	stop_button.on_button_up.connect(func(): _send("stop"))
	home_button.on_button_up.connect(func(): _send("return_to_base"))
	locate_button.on_button_up.connect(func(): _send("locate"))
	spot_button.on_button_up.connect(func(): _send("clean_spot"))

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func _key(text: String) -> Button3D:
	var key = UI.text_key(self, text, Vector3.ZERO, KEY_HEIGHT, 13)
	key.size = Vector3((COLUMN_WIDTH - KEY_GAP) / 2, KEY_HEIGHT, 0.01)
	return key

func set_state(state_info):
	if state_info == null:
		return

	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var available = not UI.is_unavailable(state)

	var speeds = attributes.get("fan_speed_list")
	speeds = speeds.map(func(speed): return str(speed)) if speeds is Array else []
	var battery = attributes.get("battery_level")

	var fallback = FEATURE_START | FEATURE_PAUSE | FEATURE_STOP | FEATURE_RETURN_HOME \
		| (FEATURE_FAN_SPEED if not speeds.is_empty() else 0) | (FEATURE_BATTERY if battery != null else 0)
	features = UI.features_of(attributes, fallback)
	if (features & FEATURE_FAN_SPEED) == 0:
		speeds = []

	var color = _color()
	state_label.text = STATE_NAMES.get(state, state.capitalize())
	state_label.modulate = color if state in ["cleaning", "returning", "error"] else UI.TEXT_COLOR
	robot.fill_border = color if state in ["cleaning", "returning", "error"] else Color(1, 1, 1, 0.14)
	robot_icon.modulate = color if state in ["cleaning", "returning", "error"] else UI.MUTED_COLOR

	var details = []
	var has_battery = battery != null and (features & FEATURE_BATTERY) != 0
	if has_battery:
		details.append("%d %%" % int(battery))
		battery_icon.text = _battery_icon(int(battery), str(attributes.get("status", state)))
	if attributes.get("fan_speed") != null and speeds.is_empty():
		details.append(str(attributes["fan_speed"]).capitalize())
	detail_label.text = " · ".join(details)
	battery_icon.visible = has_battery

	var cleaning = state == "cleaning"
	var can_pause = (features & FEATURE_PAUSE) != 0
	start_button.label = "Pause" if cleaning and can_pause else ("Resume" if state == "paused" else "Start")
	_set_enabled(start_button, available and not (cleaning and not can_pause))
	_set_enabled(stop_button, available and state != "docked" and state != "idle")
	_set_enabled(home_button, available and state != "docked" and state != "returning")
	_set_enabled(locate_button, available)
	_set_enabled(spot_button, available and not cleaning)
	# Start is what a docked robot is waiting for
	UI.style_key(start_button, CLEANING if available and not cleaning else Color(0, 0, 0, 0))
	UI.dim_button(start_button, start_button.disabled)

	if speeds != _speeds:
		_speeds = speeds
		_build_suction_chips()
	_speed = str(attributes.get("fan_speed", ""))
	for i in suction_chips.size():
		UI.set_chip(suction_chips[i], available and _speeds[i] == _speed, CLEANING)
		UI.dim_button(suction_chips[i], not available)

	_layout(UI.entity_name(entity_id, attributes))

func _color() -> Color:
	match state:
		"cleaning": return CLEANING
		"returning": return RETURNING
		"error": return ERROR
	return UI.MUTED_COLOR

## A battery glyph for the level, charging while docked.
static func _battery_icon(level: int, status: String) -> String:
	if status in ["docked", "charging"] and level < 100:
		return "battery_charging_full"
	if level <= 15:
		return "battery_alert"
	return "battery_full"

func _build_suction_chips():
	for chip in suction_chips:
		chip.queue_free()
	suction_chips = []
	for speed in _speeds:
		var chip = UI.chip(self, speed.replace("_", " ").capitalize(), Vector3.ZERO, 12)
		chip.on_button_up.connect(func():
			if not UI.is_unavailable(state):
				HomeApi.set_state(entity_id, "fan_speed", {"fan_speed": speed})
		)
		suction_chips.append(chip)

## The name on top; the robot, state and battery on the left; keys and suction beside.
func _layout(title: String):
	var left = -WIDTH / 2 + PAD
	var column_x = left + LEFT_WIDTH + GAP

	var keys = []
	for entry in [[start_button, FEATURE_START | FEATURE_PAUSE], [home_button, FEATURE_RETURN_HOME],
			[locate_button, FEATURE_LOCATE], [stop_button, FEATURE_STOP], [spot_button, FEATURE_CLEAN_SPOT]]:
		var shown = (features & entry[1]) != 0
		UI.set_shown(entry[0], shown)
		if shown:
			keys.append(entry[0])

	# The column, from 0 down
	var y = 0.0
	var key_width = (COLUMN_WIDTH - KEY_GAP) / 2
	for i in keys.size():
		keys[i].position = Vector3(column_x + key_width / 2 + (i % 2) * (key_width + KEY_GAP), y - KEY_HEIGHT / 2 - floori(i / 2.0) * (KEY_HEIGHT + KEY_GAP), 0)
	y -= ceili(keys.size() / 2.0) * (KEY_HEIGHT + KEY_GAP)
	var has_suction = not suction_chips.is_empty()
	suction_caption.visible = has_suction
	if has_suction:
		suction_caption.position = Vector3(column_x, y - 0.008, 0)
		y -= 0.02
		y -= UI.flow(suction_chips, Vector3(column_x, y - 0.012, 0), COLUMN_WIDTH)

	var left_height = ROBOT + 0.012 + 0.02 + 0.016
	var body = maxf(-y, left_height)
	var name_row = 0.03
	var height = PAD * 2 + name_row + body
	var top = height / 2
	var shift = top - PAD - name_row
	for node in keys + suction_chips + [suction_caption]:
		node.position.y += shift

	name_label.position = Vector3(left, top - PAD - 0.009, 0)
	UI.fit_label(name_label, title, WIDTH - PAD * 2)
	var cx = left + LEFT_WIDTH / 2
	var ry = top - PAD - name_row
	robot.position = Vector3(cx, ry - ROBOT / 2, 0.0005)
	state_label.position = Vector3(cx, ry - ROBOT - 0.014, 0)
	var detail_width = UI.text_width(detail_label.text, 11) + (0.016 if battery_icon.visible else 0.0)
	battery_icon.position = Vector3(cx - detail_width / 2 + 0.006, ry - ROBOT - 0.032, 0)
	detail_label.position = Vector3(cx - detail_width / 2 + (0.016 if battery_icon.visible else 0.0), ry - ROBOT - 0.032, 0)

	UI.resize_card(self, panel, Vector2(WIDTH, height))

func _set_enabled(button: Button3D, enabled: bool):
	button.disabled = not enabled
	UI.dim_button(button, not enabled)

func _start_or_pause():
	if state == "cleaning" and (features & FEATURE_PAUSE) != 0:
		_send("pause")
	else:
		_send("start")

func _send(action: String):
	if UI.is_unavailable(state):
		return
	HomeApi.set_state(entity_id, action)

func quick_action():
	_start_or_pause()
