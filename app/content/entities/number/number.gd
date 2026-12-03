extends Entity
## number, input_number: a card with the name on top, a knob over the entity's range
## with the ends of the range written on its rim and the value in its face, and what
## it is and its step in small print below.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

## Ranges with more steps than this turn faster with a quick twist; narrow ones
## (say 15-30 °C in halves) stay one to one for precision.
const ACCELERATE_ABOVE_STEPS = 50
const ACCELERATION = 2.5

const WIDTH = 0.17
const PAD = 0.014
const NAME_ROW = 0.032
const KNOB_SIZE = 0.1
const FOOTER = 0.022

@onready var knob: Knob3D = $Knob

var panel: Panel3D
var name_label: Label3D
var footer_label: Label3D

# Called when the node enters the scene tree for the first time.
func _ready():
	super()

	icon.value = "sliders"

	var height = NAME_ROW + KNOB_SIZE + 0.04 + FOOTER
	var top = height / 2
	panel = UI.card(self, Vector2(WIDTH, height))
	name_label = UI.label(self, entity_id, 16, Vector3(0, top - 0.018, 0), HORIZONTAL_ALIGNMENT_CENTER)
	name_label.font = UI.CaptionFont
	knob.size = Vector3(KNOB_SIZE, KNOB_SIZE, 0.022)
	knob.position = Vector3(0, top - NAME_ROW - 0.02 - KNOB_SIZE / 2, 0.002)
	footer_label = UI.label(self, "", 10, Vector3(0, -top + FOOTER / 2 + 0.004, 0), HORIZONTAL_ALIGNMENT_CENTER)
	footer_label.modulate = UI.MUTED_COLOR

	var stateInfo = await HomeApi.get_state(entity_id)
	set_state(stateInfo)

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

	knob.on_value_changed.connect(func(value):
		HomeApi.set_state(entity_id, value)
	)

func set_state(state):
	if state == null:
		return

	var attributes = UI.attributes_of(state)
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - 0.02)

	# The knob clamps its value to the current range, so the range has to be set first.
	if attributes.get("step") != null:
		knob.step = float(attributes["step"])

	if attributes.get("min") != null:
		knob.min = float(attributes["min"])

	if attributes.get("max") != null:
		knob.max = float(attributes["max"])

	if attributes.get("unit_of_measurement") != null:
		knob.label_unit = str(attributes["unit_of_measurement"])

	var steps = absf(knob.max - knob.min) / knob.step if knob.step > 0 else INF
	knob.acceleration = ACCELERATION if steps > ACCELERATE_ABOVE_STEPS else 0.0

	# The ends of the range on the rim
	var ends = PackedStringArray([_format(knob.min), _format(knob.max)])
	if knob.stops != ends or knob.stop_every != knob.max - knob.min:
		knob.stop_every = knob.max - knob.min
		knob.stops = ends

	footer_label.text = "%s · step %s" % [entity_id.split(".")[0], _format(knob.step)]

	var value = str(state["state"])
	knob.disabled = not value.is_valid_float()
	# "unavailable" / "unknown" keep the last known value; a hand still turning it wins
	if value.is_valid_float() and not knob.is_turning():
		knob.value = float(value)

## 100.0 -> "100", 0.5 -> "0.5"
static func _format(number: float) -> String:
	return str(int(number)) if is_equal_approx(number, roundf(number)) else str(snappedf(number, 0.001))
