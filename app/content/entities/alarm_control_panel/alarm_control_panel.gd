extends Entity
## alarm_control_panel: the alarm state and, for a panel that wants a number code, a
## keypad like the one by the door: type the code, then Enter. Disarmed, chips above it
## choose how to arm (home, away, ...) and Enter arms; armed, Enter disarms.
## Panels without a code get a key per arm mode, or a Disarm key; text codes get a text
## field above those keys.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const PAD = 0.02
const KEY = 0.046
const KEY_GAP = 0.008
const WIDTH = PAD * 2 + KEY * 3 + KEY_GAP * 2
const INNER = WIDTH - PAD * 2
const ACTION_KEY_HEIGHT = 0.032
const KEYS = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "backspace", "0", "check"]
## Codes longer than this aren't typed on.
const MAX_CODE_LENGTH = 12

## AlarmControlPanelEntityFeature flags
const FEATURE_ARM_HOME = 1
const FEATURE_ARM_AWAY = 2
const FEATURE_ARM_NIGHT = 4
const FEATURE_ARM_CUSTOM_BYPASS = 16
const FEATURE_ARM_VACATION = 32

## Arm actions: [action sent to HomeApi, feature flag, icon, caption]
const ARM_ACTIONS = [
	["arm_home", FEATURE_ARM_HOME, "home", "Home"],
	["arm_away", FEATURE_ARM_AWAY, "directions_walk", "Away"],
	["arm_night", FEATURE_ARM_NIGHT, "bedtime", "Night"],
	["arm_vacation", FEATURE_ARM_VACATION, "flight", "Vacation"],
	["arm_custom_bypass", FEATURE_ARM_CUSTOM_BYPASS, "tune", "Custom"],
]

const ARMED = Color(0.45, 0.85, 0.5)
const WAITING = Color(1.0, 0.8, 0.35)
const ALARM = Color(1.0, 0.45, 0.3)
## state -> [icon, label, color]
const STATES = {
	"disarmed": ["shield", "Disarmed", Color(0.93, 0.94, 0.96)],
	"armed_home": ["gpp_good", "Armed home", ARMED],
	"armed_away": ["gpp_good", "Armed away", ARMED],
	"armed_night": ["gpp_good", "Armed night", ARMED],
	"armed_vacation": ["gpp_good", "Armed vacation", ARMED],
	"armed_custom_bypass": ["gpp_good", "Armed custom", ARMED],
	"arming": ["gpp_maybe", "Arming…", WAITING],
	"disarming": ["gpp_maybe", "Disarming…", WAITING],
	"pending": ["gpp_maybe", "Pending…", WAITING],
	"triggered": ["notifications_active", "Triggered", ALARM],
}

var panel: Panel3D
var name_label: Label3D
var state_icon: Label3D
var state_label: Label3D
var code_field: Input3D
## The keypad for number codes, the dots for the digits typed so far, and the digits.
var keypad: Node3D
var enter_key: Button3D
var code_label: Label3D
var _code := ""
var _use_keypad := false
## A chip per arm action, to choose how Enter arms.
var arm_chips: Array = []
## A key per arm action, for panels that take no code on the keypad.
var arm_buttons: Array = []
var disarm_button: Button3D

var state := "unknown"
var needs_code := false
## Index into ARM_ACTIONS of the chip chosen; -1 for the first one shown.
var _arm_choice := -1
var _features := 0

func _ready():
	super()
	icon.value = "shield"

	panel = UI.card(self, Vector2(WIDTH, 0.15))
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	state_icon = UI.label(self, "shield", 22, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	state_label = UI.label(self, "", 20, Vector3.ZERO)
	state_label.font = UI.CaptionFont
	code_field = UI.input(self, Vector3.ZERO, INNER)
	code_field.text = ""
	code_field.placeholder = "Code"

	code_label = UI.label(self, "", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	keypad = Node3D.new()
	keypad.name = "Keypad"
	add_child(keypad)
	for i in KEYS.size():
		var key_name: String = KEYS[i]
		var key = UI.icon_button(keypad, key_name, Vector3((i % 3 - 1) * (KEY + KEY_GAP), -floori(i / 3.0) * (KEY + KEY_GAP), 0), KEY)
		if key_name.length() == 1:
			key.icon = false
			key.font_size = 20
		key.on_button_down.connect(func(): _type(key_name))
		if key_name == "check":
			enter_key = key

	for action in ARM_ACTIONS:
		var chip = UI.chip(self, action[3], Vector3.ZERO, 12)
		chip.on_button_up.connect(func():
			_arm_choice = ARM_ACTIONS.find(action)
			_light_chips()
		)
		arm_chips.append(chip)
		var button = UI.text_key(self, action[3], Vector3.ZERO, ACTION_KEY_HEIGHT, 13)
		button.on_button_up.connect(func(): _send(action[0]))
		arm_buttons.append(button)
	disarm_button = UI.text_key(self, "Disarm", Vector3.ZERO, ACTION_KEY_HEIGHT, 14)
	disarm_button.size.x = INNER
	disarm_button.on_button_up.connect(func(): _send("disarm"))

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

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), INNER)

	var look = STATES.get(state, ["shield", state.capitalize(), UI.TEXT_COLOR])
	icon.value = look[0]
	state_icon.text = look[0]
	state_label.text = look[1]
	state_icon.modulate = look[2]
	state_label.modulate = look[2]

	_features = UI.features_of(attributes, FEATURE_ARM_HOME | FEATURE_ARM_AWAY | FEATURE_ARM_NIGHT)
	var has_code = attributes.get("code_format") != null
	# Arming only asks for the code when code_arm_required is set (the default).
	needs_code = has_code and (not _disarmed() or attributes.get("code_arm_required", true) != false)
	_use_keypad = str(attributes.get("code_format")) == "number"

	disarm_button.disabled = state == "disarming"
	UI.dim_button(disarm_button, disarm_button.disabled)
	UI.style_key(enter_key, ALARM if state == "triggered" else Color(1.0, 0.78, 0.3))

	_layout(available)

func _disarmed() -> bool:
	return state == "disarmed"

## The arm actions this panel has, as indexes into ARM_ACTIONS.
func _arm_actions() -> Array:
	return range(ARM_ACTIONS.size()).filter(func(i): return (_features & ARM_ACTIONS[i][1]) != 0)

## Name, state, then either the keypad (with the arm chips while disarmed) or the code
## field and the action keys.
func _layout(available: bool):
	var top_y = 0.0
	var x0 = -WIDTH / 2 + PAD
	var y = -PAD
	name_label.position = Vector3(x0, y - 0.008, 0)
	y -= 0.026
	state_icon.position = Vector3(x0 + 0.011, y - 0.013, 0)
	state_label.position = Vector3(x0 + 0.028, y - 0.013, 0)
	y -= 0.034

	var keypad_shown = available and needs_code and _use_keypad
	var actions = _arm_actions() if available and _disarmed() else []

	# Arm chips go with the keypad, arm keys without it
	var chips = []
	for i in ARM_ACTIONS.size():
		var shown = keypad_shown and i in actions
		UI.set_shown(arm_chips[i], shown)
		if shown:
			chips.append(arm_chips[i])
	if not chips.is_empty():
		y -= 0.006
		y -= UI.flow(chips, Vector3(x0, y - 0.012, 0), INNER) + 0.008
	_light_chips()

	UI.set_shown(code_field, available and needs_code and not _use_keypad)
	UI.set_shown(keypad, keypad_shown)
	code_label.visible = keypad_shown
	if keypad_shown:
		_show_code()
		code_label.position = Vector3(0, y - 0.012, 0)
		y -= 0.028
		keypad.position = Vector3(0, y - KEY / 2, 0)
		y -= 4 * KEY + 3 * KEY_GAP
	elif code_field.visible:
		code_field.position = Vector3(0, y - 0.018, 0)
		y -= 0.038

	# Keys to arm or disarm when the keypad doesn't do it
	var keys_shown = not keypad_shown
	var key_width = (INNER - KEY_GAP) / 2
	var shown_keys = []
	for i in ARM_ACTIONS.size():
		var shown = keys_shown and i in actions
		UI.set_shown(arm_buttons[i], shown)
		if shown:
			shown_keys.append(arm_buttons[i])
	for i in shown_keys.size():
		shown_keys[i].size = Vector3(key_width, ACTION_KEY_HEIGHT, 0.01)
		shown_keys[i].position = Vector3(x0 + key_width / 2 + (i % 2) * (key_width + KEY_GAP), y - 0.006 - ACTION_KEY_HEIGHT / 2 - floori(i / 2.0) * (ACTION_KEY_HEIGHT + KEY_GAP), 0)
	if not shown_keys.is_empty():
		y -= 0.006 + ceili(shown_keys.size() / 2.0) * (ACTION_KEY_HEIGHT + KEY_GAP)
	var show_disarm = keys_shown and available and not _disarmed()
	UI.set_shown(disarm_button, show_disarm)
	if show_disarm:
		disarm_button.position = Vector3(0, y - 0.006 - ACTION_KEY_HEIGHT / 2, 0)
		y -= 0.006 + ACTION_KEY_HEIGHT + KEY_GAP

	var height = top_y - y + PAD - KEY_GAP
	var shift = height / 2
	for node in [name_label, state_icon, state_label, code_field, code_label, keypad, disarm_button] + arm_chips + arm_buttons:
		node.position.y += shift
	UI.resize_card(self, panel, Vector2(WIDTH, height))

## The chosen arm mode's chip is lit; until one is chosen, the first.
func _light_chips():
	var actions = _arm_actions()
	var chosen = _arm_choice if _arm_choice in actions else (actions[0] if not actions.is_empty() else -1)
	for i in arm_chips.size():
		UI.set_chip(arm_chips[i], i == chosen)

func _send(action: String):
	if UI.is_unavailable(state):
		return
	var data = {}
	var code = _code if _use_keypad else code_field.text
	if needs_code and code != "":
		data["code"] = code
	HomeApi.set_state(entity_id, action, data)
	code_field.text = ""
	_code = ""
	_show_code()

## Enter: disarm when armed, otherwise arm the way the chips say.
func _enter():
	if not _disarmed():
		_send("disarm")
		return
	var actions = _arm_actions()
	if actions.is_empty():
		return
	var chosen = _arm_choice if _arm_choice in actions else actions[0]
	_send(ARM_ACTIONS[chosen][0])

## A keypad key: a digit, backspace, or Enter.
func _type(key: String):
	match key:
		"backspace":
			_code = _code.left(-1)
		"check":
			_enter()
			return
		_:
			if _code.length() < MAX_CODE_LENGTH:
				_code += key
	_show_code()

## A dot per digit typed, never the digits.
func _show_code():
	code_label.text = "enter code" if _code == "" else " ".join(PackedStringArray(range(_code.length()).map(func(_i): return "●")))
	code_label.modulate = UI.MUTED_COLOR if _code == "" else UI.TEXT_COLOR
	code_label.font_size = 13 if _code == "" else 18
