extends Entity
## image: a picture Home Assistant provides (a map, a doorbell snapshot, a generated
## image) in a thin frame, and when it last changed. It reloads whenever the image
## changes; the state is the time it did.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CameraFrame = preload ("../camera/camera_frame.gd")

const PAD = 0.012
const IMAGE_WIDTH = 0.22

var panel: Panel3D
var name_label: Label3D
var updated_label: Label3D
var frame: CameraFrame

var state := "unknown"
var _tick := Timer.new()

func _ready():
	super()
	icon.value = "image"

	panel = UI.card(self, Vector2(IMAGE_WIDTH + PAD * 2, 0.16))
	name_label = UI.label(self, entity_id, 14, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	updated_label = UI.label(self, "", 11, Vector3.ZERO)
	updated_label.modulate = UI.MUTED_COLOR

	frame = CameraFrame.new()
	frame.entity_id = entity_id
	frame.width = IMAGE_WIDTH
	# A picture changes with the state, not on a clock; maps can be tall
	frame.still_interval = 0.0
	frame.min_aspect = 0.6
	frame.show_time = false
	frame.placeholder_icon = "image"
	add_child(frame)
	frame.resized.connect(_layout)

	# Keeps "5 min ago" current
	_tick.wait_time = 30.0
	_tick.timeout.connect(_layout)
	add_child(_tick)
	_tick.start()

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	UI.fit_label(name_label, UI.entity_name(entity_id, UI.attributes_of(state_info)), IMAGE_WIDTH)
	# The entity_picture URL carries a rotating token: reload on every change
	frame.set_state(state_info)
	_layout()

func _layout():
	if frame == null or not frame.is_inside_tree():
		return
	var changed = UI.parse_timestamp(state)
	if state == "unavailable":
		updated_label.text = "Unavailable"
	elif changed >= 0:
		updated_label.text = "Updated " + UI.format_relative(changed)
	else:
		updated_label.text = ""

	var width = IMAGE_WIDTH + PAD * 2
	var left = -width / 2 + PAD
	var footer = 0.02 if updated_label.text != "" else 0.0
	var height = PAD * 2 + 0.024 + frame.height + footer
	var top = height / 2
	name_label.position = Vector3(left, top - PAD - 0.008, 0)
	frame.position = Vector3(0, top - PAD - 0.024 - frame.height / 2, 0.001)
	updated_label.position = Vector3(left, top - PAD - 0.024 - frame.height - 0.011, 0)
	UI.resize_card(self, panel, Vector2(width, height))