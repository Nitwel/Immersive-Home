extends Entity
## text / input_text: its name, an input field and how many characters of the
## allowed ones are used. The value is sent when the user presses Enter or leaves the
## field, not on every keystroke.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const WIDTH = 0.26
const PAD = 0.014
const HEIGHT = PAD * 2 + 0.026 + 0.03 + 0.02
const LIMIT_COLOR = Color(1.0, 0.78, 0.3)

var name_label: Label3D
var count_label: Label3D
var field: Input3D

## Last value Home Assistant reported; only changed text is sent.
var value := ""
var max_length := 255
var min_length := 0

func _ready():
	super()
	icon.value = "text_fields"

	UI.card(self, Vector2(WIDTH, HEIGHT))
	var top = HEIGHT / 2
	name_label = UI.label(self, entity_id, 14, Vector3(-WIDTH / 2 + PAD, top - PAD - 0.009, 0))
	name_label.font = UI.CaptionFont
	field = UI.input(self, Vector3(0, top - PAD - 0.026 - 0.015, 0), WIDTH - PAD * 2)
	count_label = UI.label(self, "", 11, Vector3(WIDTH / 2 - PAD, top - PAD - 0.026 - 0.03 - 0.009, 0), HORIZONTAL_ALIGNMENT_RIGHT)
	count_label.modulate = UI.MUTED_COLOR
	field.on_text_changed.connect(func(_text): _count())

	EventSystem.on_focus_out.connect(func(event: EventFocus):
		if event.previous_target == field:
			_commit()
	)
	field.on_submit.connect(func(_text): _commit())

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return

	var state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2)
	if attributes.get("max") != null: max_length = int(attributes["max"])
	if attributes.get("min") != null: min_length = int(attributes["min"])

	# "unknown" means no value yet, which the user can still set.
	field.disabled = state == "unavailable"
	value = "" if UI.is_unavailable(state) else state

	# Don't replace what the user is typing.
	if not EventSystem.is_focused(field):
		field.text = value
		field.placeholder = state.capitalize() if UI.is_unavailable(state) else "Type here"
	_count()

## "25 / 100", amber when the text is too short or close to the limit.
func _count():
	var used = field.text.length()
	count_label.text = "%d / %d" % [used, max_length]
	count_label.modulate = LIMIT_COLOR if used > max_length * 0.9 or used < min_length else UI.MUTED_COLOR

func _commit():
	var text = field.text.substr(0, max_length)
	if text == value or text.length() < min_length:
		# Too short for Home Assistant (it would reject it): show the stored value again.
		field.text = value
		return

	value = text
	HomeApi.set_state(entity_id, text)
