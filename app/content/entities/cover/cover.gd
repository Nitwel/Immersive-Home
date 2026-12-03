extends Entity
## cover: blinds, curtains, garage doors... Open/stop/close buttons and the state.
## Covers that can go to a position show a little window with the blind in it: pull its
## bar up or down (0 = closed, 100 = open), by hand or from afar.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const PullHandleScene = preload ("res://content/ui/components/pull_handle/pull_handle.tscn")

const WIDTH = 0.24
const HEIGHT = 0.17
## Height without the blind, for covers that only open and close.
const HEIGHT_COMPACT = 0.135
## After letting go of the bar, it stays where it was pulled to for this long even
## before the cover reports moving.
const TARGET_HOLD_MS = 2000
const TOP = HEIGHT / 2

## CoverEntityFeature flags
const FEATURE_OPEN = 1
const FEATURE_CLOSE = 2
const FEATURE_SET_POSITION = 4
const FEATURE_STOP = 8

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
var percent_label: Label3D

var state := "unknown"
## current_position, or null for covers that only know open/closed.
var cover_position = null
## Where the bar was last pulled to, while the cover gets there.
var _target = null
var _target_ms := 0

func _ready():
	super()
	icon.value = DEFAULT_ICONS[0]

	panel = UI.card(self, Vector2(WIDTH, HEIGHT))
	type_icon = UI.label(self, DEFAULT_ICONS[0], 22, Vector3(-WIDTH / 2 + 0.02, TOP - 0.02, 0), HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 22, Vector3(-WIDTH / 2 + 0.034, TOP - 0.02, 0))
	state_label = UI.label(self, "", 30, Vector3(0, TOP - 0.058, 0), HORIZONTAL_ALIGNMENT_CENTER)
	open_button = UI.icon_button(self, "keyboard_arrow_up", Vector3(-0.055, TOP - 0.103, 0), 0.04)
	stop_button = UI.icon_button(self, "stop", Vector3(0, TOP - 0.103, 0), 0.04)
	close_button = UI.icon_button(self, "keyboard_arrow_down", Vector3(0.055, TOP - 0.103, 0), 0.04)
	percent_label = UI.label(self, "", 34, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)

	handle = PullHandleScene.instantiate()
	handle.size = Vector3(0.08, 0.11, 0.012)
	handle.on_released.connect(_on_pulled)

	open_button.on_button_up.connect(func(): _send("open"))
	stop_button.on_button_up.connect(func(): _send("stop"))
	close_button.on_button_up.connect(func(): _send("close"))
	handle.on_value_changed.connect(func(value):
		percent_label.text = "%d %%" % value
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

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - 0.046)

	cover_position = attributes.get("current_position")
	if cover_position != null:
		cover_position = clampi(int(cover_position), 0, 100)

	var fallback = FEATURE_OPEN | FEATURE_CLOSE | FEATURE_STOP | (FEATURE_SET_POSITION if cover_position != null else 0)
	var features = UI.features_of(attributes, fallback)

	var icons = ICONS.get(str(attributes.get("device_class", "")), DEFAULT_ICONS)
	icon.value = icons[1] if state == "closed" else icons[0]
	type_icon.text = icon.value

	var text = STATE_NAMES.get(state, state.capitalize())
	var has_handle = (features & FEATURE_SET_POSITION) != 0
	# 0/100 % repeats "Closed"/"Open", so only show positions in between.
	if not has_handle and available and cover_position != null and cover_position > 0 and cover_position < 100:
		text += " · %d %%" % cover_position
	state_label.text = text

	var fully_open = cover_position == 100 if cover_position != null else state == "open"
	var fully_closed = cover_position == 0 if cover_position != null else state == "closed"
	_set_button(open_button, features & FEATURE_OPEN, available and state != "opening" and not fully_open)
	_set_button(close_button, features & FEATURE_CLOSE, available and state != "closing" and not fully_closed)
	_set_button(stop_button, features & FEATURE_STOP, available)

	var moving = state == "opening" or state == "closing"
	if _target != null and not moving and Time.get_ticks_msec() - _target_ms > TARGET_HOLD_MS:
		_target = null
	handle.accent = METAL if str(attributes.get("device_class", "")) in METAL_CLASSES else FABRIC
	handle.disabled = not available
	var shown = cover_position
	if shown == null:
		shown = 100 if state == "open" else 0
	handle.actual = shown
	# A hand still pulling wins; after letting go the bar waits where it was pulled to
	if not handle.is_pulling():
		handle.value = _target if _target != null else shown
		percent_label.text = "%d %%" % handle.value if available else ""

	_layout(has_handle)

## With a blind it sits on the left, the state, position and buttons beside it;
## without, the state and buttons are centred.
func _layout(has_handle: bool):
	# Detached rather than hidden, so its body doesn't catch rays and fingers
	if has_handle and handle.get_parent() != self:
		add_child(handle)
	elif not has_handle and handle.get_parent() == self:
		remove_child(handle)
	percent_label.visible = has_handle

	if has_handle:
		var column = 0.058
		handle.position = Vector3(-0.058, TOP - 0.1, 0.002)
		state_label.font_size = 22
		state_label.position = Vector3(column, TOP - 0.05, 0)
		percent_label.position = Vector3(column, TOP - 0.085, 0)
		for i in 3:
			var button = [open_button, stop_button, close_button][i]
			button.size = Vector3(0.03, 0.03, 0.01)
			button.position = Vector3(column + (i - 1) * 0.036, TOP - 0.135, 0)
		UI.resize_card(self, panel, Vector2(WIDTH, HEIGHT))
	else:
		state_label.font_size = 30
		state_label.position = Vector3(0, TOP - 0.058, 0)
		for i in 3:
			var button = [open_button, stop_button, close_button][i]
			button.size = Vector3(0.04, 0.04, 0.01)
			button.position = Vector3((i - 1) * 0.055, TOP - 0.103, 0)
		UI.resize_card(self, panel, Vector2(WIDTH, HEIGHT_COMPACT), TOP - HEIGHT_COMPACT / 2)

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

## A control taken out of the card isn't freed with it.
func _notification(what):
	if what == NOTIFICATION_PREDELETE and is_instance_valid(handle) and handle.get_parent() == null:
		handle.queue_free()
