extends Entity
## cover: blinds, curtains, garage doors... Covers that can go to a position show a
## little window with the blind in it: pull its bar up or down (0 = closed, 100 = open),
## by hand or from afar. Beside it the name, how far it is closed, keys to open, stop
## and close, and a small knob for the slats' tilt when the cover has them.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const PullHandleScene = preload ("res://content/ui/components/pull_handle/pull_handle.tscn")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")

const PAD = 0.016
const HANDLE_SIZE = Vector2(0.09, 0.14)
const COLUMN_WIDTH = 0.17
const KEY = 0.036
const TILT_KNOB = 0.056
## After letting go of the bar, it stays where it was pulled to for this long even
## before the cover reports moving.
const TARGET_HOLD_MS = 2000

## CoverEntityFeature flags
const FEATURE_OPEN = 1
const FEATURE_CLOSE = 2
const FEATURE_SET_POSITION = 4
const FEATURE_STOP = 8
const FEATURE_SET_TILT_POSITION = 128

## device_class -> [icon when open, icon when closed]
const ICONS = {
	"curtain": ["curtains", "curtains_closed"],
	"shade": ["roller_shades", "roller_shades_closed"],
	"garage": ["garage_door", "garage"],
	"gate": ["door_sliding", "door_sliding"],
	"door": ["door_front", "door_front"],
	"window": ["window", "window"],
}
const DEFAULT_ICONS = ["blinds", "blinds_closed"]
## Colour of what closes: fabric for blinds and curtains, metal for doors and gates.
const FABRIC = Color(0.95, 0.86, 0.66)
const METAL = Color(0.72, 0.74, 0.78)
const METAL_CLASSES = ["garage", "gate", "door", "shutter", "damper"]

const STATE_NAMES = {"open": "Open", "closed": "Closed", "opening": "Opening…", "closing": "Closing…"}

var panel: Panel3D
var type_icon: Label3D
var name_label: Label3D
var state_label: Label3D
var open_button: Button3D
var stop_button: Button3D
var close_button: Button3D
var handle: PullHandle3D
var tilt_caption: Label3D
var tilt_knob: Knob3D

var state := "unknown"
## current_position, or null for covers that only know open/closed.
var cover_position = null
## Where the bar was last pulled to, while the cover gets there.
var _target = null
var _target_ms := 0
var _available := false

func _ready():
	super()
	icon.value = DEFAULT_ICONS[0]

	panel = UI.card(self, Vector2(0.2, 0.15))
	type_icon = UI.label(self, DEFAULT_ICONS[0], 16, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	type_icon.modulate = UI.MUTED_COLOR
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	state_label = UI.label(self, "", 22, Vector3.ZERO)
	state_label.font = UI.CaptionFont
	open_button = UI.icon_button(self, "keyboard_arrow_up", Vector3.ZERO, KEY)
	stop_button = UI.icon_button(self, "stop", Vector3.ZERO, KEY)
	close_button = UI.icon_button(self, "keyboard_arrow_down", Vector3.ZERO, KEY)
	tilt_caption = UI.caption(self, "Tilt", Vector3.ZERO)

	handle = PullHandleScene.instantiate()
	handle.size = Vector3(HANDLE_SIZE.x, HANDLE_SIZE.y, 0.012)
	handle.on_released.connect(_on_pulled)

	tilt_knob = KnobScene.instantiate()
	tilt_knob.size = Vector3(TILT_KNOB, TILT_KNOB, 0.016)
	tilt_knob.min = 0
	tilt_knob.max = 100
	tilt_knob.step = 1
	tilt_knob.acceleration = 2.0
	tilt_knob.value_format = "%s %%"
	tilt_knob.label_unit = ""
	tilt_knob.on_value_changed.connect(func(value):
		if _available:
			HomeApi.set_state(entity_id, "tilt_position", {"tilt_position": int(value)})
	)

	open_button.on_button_up.connect(func(): _send("open"))
	stop_button.on_button_up.connect(func(): _send("stop"))
	close_button.on_button_up.connect(func(): _send("close"))
	handle.on_value_changed.connect(func(value):
		state_label.text = _position_text(int(value))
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
	var available = not UI.is_unavailable(state)
	_available = available

	cover_position = attributes.get("current_position")
	if cover_position != null:
		cover_position = clampi(int(cover_position), 0, 100)
	var tilt = attributes.get("current_tilt_position")

	var fallback = FEATURE_OPEN | FEATURE_CLOSE | FEATURE_STOP \
		| (FEATURE_SET_POSITION if cover_position != null else 0) \
		| (FEATURE_SET_TILT_POSITION if tilt != null else 0)
	var features = UI.features_of(attributes, fallback)
	var has_handle = (features & FEATURE_SET_POSITION) != 0
	var has_tilt = (features & FEATURE_SET_TILT_POSITION) != 0

	var icons = ICONS.get(str(attributes.get("device_class", "")), DEFAULT_ICONS)
	icon.value = icons[1] if state == "closed" else icons[0]
	type_icon.text = icon.value

	var fully_open = cover_position == 100 if cover_position != null else state == "open"
	var fully_closed = cover_position == 0 if cover_position != null else state == "closed"
	_set_button(open_button, features & FEATURE_OPEN, available and state != "opening" and not fully_open)
	_set_button(close_button, features & FEATURE_CLOSE, available and state != "closing" and not fully_closed)
	_set_button(stop_button, features & FEATURE_STOP, available)

	var moving = state == "opening" or state == "closing"
	if _target != null and not moving and Time.get_ticks_msec() - _target_ms > TARGET_HOLD_MS:
		_target = null
	var accent = METAL if str(attributes.get("device_class", "")) in METAL_CLASSES else FABRIC
	handle.accent = accent
	handle.disabled = not available
	var shown = cover_position
	if shown == null:
		shown = 100 if state == "open" else 0
	handle.actual = shown
	# A hand still pulling wins; after letting go the bar waits where it was pulled to
	if not handle.is_pulling():
		handle.value = _target if _target != null else shown
		state_label.text = _position_text(int(handle.value)) if available and not moving and cover_position != null \
			else STATE_NAMES.get(state, state.capitalize())

	tilt_knob.accent = accent
	tilt_knob.disabled = not available
	if tilt != null and not tilt_knob.is_turning():
		tilt_knob.value = clampf(float(tilt), 0, 100)

	_layout(has_handle, has_tilt, attributes)

## "Open", "Closed", or how far it is closed: a blind comes down "60 % closed".
static func _position_text(open_percent: int) -> String:
	if open_percent >= 100:
		return "Open"
	if open_percent <= 0:
		return "Closed"
	return "%d %% closed" % (100 - open_percent)

## The window with the blind on the left, the rest in a column beside it; without a
## blind, just the column.
func _layout(has_handle: bool, has_tilt: bool, attributes: Dictionary):
	# Detached rather than hidden, so their bodies don't catch rays and fingers
	_attach(handle, has_handle)
	_attach(tilt_knob, has_tilt)
	tilt_caption.visible = has_tilt

	var buttons = [open_button, stop_button, close_button].filter(func(button): return button.visible)
	var column_height = 0.03 + 0.032 + KEY + (0.024 + TILT_KNOB + 0.012 if has_tilt else 0.0)
	var body = maxf(column_height, HANDLE_SIZE.y + 0.01 if has_handle else 0.0)
	var width = PAD * 2 + COLUMN_WIDTH + (HANDLE_SIZE.x + 0.022 if has_handle else 0.0)
	var height = body + PAD * 2
	var top = height / 2
	var left = -width / 2 + PAD
	var x = left + (HANDLE_SIZE.x + 0.022 if has_handle else 0.0)

	handle.position = Vector3(left + HANDLE_SIZE.x / 2, 0, 0.002)

	var y = top - PAD
	type_icon.position = Vector3(x + 0.007, y - 0.01, 0)
	name_label.position = Vector3(x + 0.018, y - 0.01, 0)
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), COLUMN_WIDTH - 0.018)
	y -= 0.03
	state_label.position = Vector3(x, y - 0.012, 0)
	UI.fit_label(state_label, state_label.text, COLUMN_WIDTH)
	y -= 0.032
	for i in buttons.size():
		buttons[i].position = Vector3(x + KEY / 2 + i * (KEY + 0.008), y - KEY / 2, 0)
	y -= KEY
	if has_tilt:
		# The caption beside the knob, which needs room for its arc
		var knob_y = y - 0.024 - TILT_KNOB / 2
		tilt_caption.position = Vector3(x, knob_y, 0)
		tilt_knob.position = Vector3(x + COLUMN_WIDTH - TILT_KNOB / 2 - 0.014, knob_y, 0.002)

	UI.resize_card(self, panel, Vector2(width, height))

func _attach(node: Node3D, attached: bool):
	if attached and node.get_parent() != self:
		add_child(node)
	elif not attached and node.get_parent() == self:
		remove_child(node)

func _on_pulled(value: float):
	if UI.is_unavailable(state):
		return
	_target = int(value)
	_target_ms = Time.get_ticks_msec()
	HomeApi.set_state(entity_id, "position", {"position": int(value)})

func _set_button(button: Button3D, supported: int, enabled: bool):
	UI.set_shown(button, supported != 0)
	button.disabled = not enabled
	UI.dim_button(button, not enabled)

func _send(action: String):
	if UI.is_unavailable(state):
		return
	HomeApi.set_state(entity_id, action)

func quick_action():
	if state == "opening" or state == "closing":
		_send("stop")
	elif state == "closed":
		_send("open")
	else:
		_send("close")

## Controls taken out of the card aren't freed with it.
func _notification(what):
	if what != NOTIFICATION_PREDELETE:
		return
	for node in [handle, tilt_knob]:
		if is_instance_valid(node) and node.get_parent() == null:
			node.queue_free()
