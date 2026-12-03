extends Entity
## number, input_number: a knob over the entity's range, its value and unit below.

const Entity = preload ("../entity.gd")

## Ranges with more steps than this turn faster with a quick twist; narrow ones
## (say 15-30 °C in halves) stay one to one for precision.
const ACCELERATE_ABOVE_STEPS = 50
const ACCELERATION = 2.5

@onready var knob: Knob3D = $Knob

# Called when the node enters the scene tree for the first time.
func _ready():
	super()

	icon.value = "sliders"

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

	var attributes = state.get("attributes", {})
	if attributes == null:
		attributes = {}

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

	var value = str(state["state"])
	knob.disabled = not value.is_valid_float()
	# "unavailable" / "unknown" keep the last known value; a hand still turning it wins
	if value.is_valid_float() and not knob.is_turning():
		knob.value = float(value)
