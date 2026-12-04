extends Entity
## select / input_select: a selector knob with a click per option, its names written
## around it. Lists too long to fit around a knob get a dropdown instead.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")

const WIDTH = 0.22
const HEIGHT = 0.08
## With a knob: the name row and the knob with its options around it.
const KNOB_HEIGHT = 0.15
## More options than this don't fit around the knob.
const MAX_KNOB_OPTIONS = 6
## Longer option names are shortened on the knob.
const MAX_STOP_LENGTH = 12

var panel: Panel3D
var name_label: Label3D
var dropdown: Select3D
var knob: Knob3D
## The options in Home Assistant's order.
var option_list: Array = []

## Set while the dropdown is updated from Home Assistant; Select3D emits on_select
## for programmatic changes too, which must not be sent back as a service call.
var _applying_state = false

func _ready():
	super()
	icon.value = "list"

	panel = UI.card(self, Vector2(WIDTH, HEIGHT))
	name_label = UI.label(self, entity_id, 22, Vector3(-WIDTH / 2 + 0.012, HEIGHT / 2 - 0.018, 0))
	dropdown = UI.select(self, Vector3(0, -0.012, 0), WIDTH - 0.024)
	dropdown.sort_options = false # keep Home Assistant's order (low, medium, high)
	dropdown.on_select.connect(_on_select)

	knob = KnobScene.instantiate()
	knob.size = Vector3(0.055, 0.055, 0.018)
	knob.show_label = false
	knob.show_arc = false
	knob.step = 1
	knob.on_value_changed.connect(func(value):
		var index = roundi(value)
		if index >= 0 and index < option_list.size():
			_on_select(option_list[index])
	)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return

	var state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)

	name_label.text = UI.entity_name(entity_id, attributes)

	_applying_state = true
	var options = {}
	var list = attributes.get("options")
	option_list = []
	if list is Array:
		for option in list:
			options[str(option)] = str(option)
			option_list.append(str(option))
	if dropdown.options != options:
		dropdown.options = options
	if options.has(state):
		dropdown.selected = state
	else:
		dropdown.selected = null

	var use_knob = option_list.size() >= 2 and option_list.size() <= MAX_KNOB_OPTIONS
	if use_knob:
		var names = PackedStringArray(option_list.map(_short))
		if knob.stops != names:
			knob.min = 0
			knob.max = option_list.size() - 1
			knob.stops = names
		knob.disabled = UI.is_unavailable(state)
		if not knob.is_turning() and options.has(state):
			knob.value = option_list.find(state)
	_applying_state = false

	_layout(use_knob)

func _layout(use_knob: bool):
	# Detached rather than hidden, so its body doesn't catch rays and fingers
	if use_knob and knob.get_parent() != self:
		add_child(knob)
	elif not use_knob and knob.get_parent() == self:
		remove_child(knob)
	UI.set_shown(dropdown, not use_knob)
	var height: float = KNOB_HEIGHT if use_knob else HEIGHT
	# The card grows downwards from its top edge, which stays where it was
	UI.resize_card(self, panel, Vector2(WIDTH, height), HEIGHT / 2 - height / 2)
	name_label.position.y = HEIGHT / 2 - 0.018
	knob.position = Vector3(0, HEIGHT / 2 - 0.04 - 0.05, 0.002)

func _short(option: String) -> String:
	if option.length() <= MAX_STOP_LENGTH:
		return option
	return option.left(MAX_STOP_LENGTH - 1) + "…"

func _on_select(option):
	if _applying_state||option == null:
		return
	HomeApi.set_state(entity_id, option)

## A control taken out of the card isn't freed with it.
func _notification(what):
	if what == NOTIFICATION_PREDELETE and is_instance_valid(knob) and knob.get_parent() == null:
		knob.queue_free()
