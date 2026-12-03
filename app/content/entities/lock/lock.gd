extends Entity
## lock: a thumb-turn, like on the inside of a door. Turn its bar a quarter clockwise
## to lock, back to unlock; the lock moves when the hand lets go. From afar a click
## toggles it.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")

const WIDTH = 0.14
const HEIGHT = 0.16
const TOP = HEIGHT / 2

const LOCKED_COLOR = Color(0.45, 0.85, 0.55)
const UNLOCKED_COLOR = Color(1.0, 0.72, 0.3)

const STATES = {
	"locked": ["lock", "Locked"],
	"unlocked": ["lock_open", "Unlocked"],
	"open": ["lock_open", "Open"],
	"locking": ["lock_clock", "Locking…"],
	"unlocking": ["lock_clock", "Unlocking…"],
	"opening": ["lock_clock", "Opening…"],
	"jammed": ["warning", "Jammed"],
}

var name_label: Label3D
var state_label: Label3D
## Thumb-turn: 0 unlocked (bar upright), 1 locked (bar across).
var knob: Knob3D
var unlocked_mark: Label3D
var locked_mark: Label3D
var state := "unknown"

func _ready():
	super()
	icon.value = "lock"

	UI.card(self, Vector2(WIDTH, HEIGHT))
	name_label = UI.label(self, entity_id, 20, Vector3(0, TOP - 0.018, 0), HORIZONTAL_ALIGNMENT_CENTER)
	state_label = UI.label(self, "", 18, Vector3(0, -TOP + 0.017, 0), HORIZONTAL_ALIGNMENT_CENTER)

	knob = KnobScene.instantiate()
	knob.size = Vector3(0.055, 0.055, 0.02)
	knob.grip = Knob3D.Grip.BAR
	knob.sweep_degrees = 90
	knob.min = 0
	knob.max = 1
	knob.step = 1
	knob.show_arc = false
	knob.show_label = false
	# Its quarter turn runs from upright (unlocked) to across (locked)
	knob.rotation.z = -PI / 4
	knob.position = Vector3(-0.008, -0.004, 0.002)
	add_child(knob)
	knob.on_released.connect(_on_turned)
	knob.on_pressed.connect(func(from_afar):
		if from_afar:
			_toggle()
	)

	# Where each end of the turn is: open above the bar, locked beside it
	unlocked_mark = UI.label(self, "lock_open", 16, knob.position + Vector3(0, 0.041, 0), HORIZONTAL_ALIGNMENT_CENTER, true)
	locked_mark = UI.label(self, "lock", 16, knob.position + Vector3(0.043, 0, 0), HORIZONTAL_ALIGNMENT_CENTER, true)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return

	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - 0.02)

	var look = STATES.get(state, ["question_mark", state.capitalize()])
	state_label.text = look[1]
	icon.value = "lock" if state == "locked" else "lock_open"

	var locked = state == "locked" or state == "locking"
	# Turning during a transition or while unavailable would send a conflicting command.
	knob.disabled = _is_busy()
	knob.accent = LOCKED_COLOR if locked else UNLOCKED_COLOR
	if not knob.is_turning():
		knob.value = 1 if locked else 0

	var known = state in ["locked", "unlocked", "open"]
	locked_mark.modulate = LOCKED_COLOR if state == "locked" else Color(1, 1, 1, 0.4)
	unlocked_mark.modulate = UNLOCKED_COLOR if known and state != "locked" else Color(1, 1, 1, 0.4)
	state_label.modulate = Color(1.0, 0.45, 0.3) if state == "jammed" else Color(1, 1, 1, 0.8)

func _is_busy() -> bool:
	return state.ends_with("ing")||UI.is_unavailable(state)

## The hand let go: lock or unlock if it was turned to the other end.
func _on_turned(value: float):
	if _is_busy():
		return
	var lock = value >= 0.5
	if lock == (state == "locked"):
		return
	HomeApi.set_state(entity_id, "lock" if lock else "unlock")

func _toggle():
	if _is_busy():
		return
	HomeApi.set_state(entity_id, "unlock" if state == "locked" else "lock")

func quick_action():
	_toggle()
