extends Entity
## lock: a thumb-turn, like on the inside of a door. Turn its bar a quarter clockwise
## and let go to lock. Unlocking is harder on purpose: turn it all the way back and hold
## it there a moment. From afar only locking is a shortcut; a click on a locked door
## says to walk up to it.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")

const WIDTH = 0.18
const HEIGHT = 0.215
const TOP = HEIGHT / 2
const KNOB_SIZE = 0.07

const LOCKED_COLOR = Color(0.45, 0.85, 0.55)
const UNLOCKED_COLOR = Color(1.0, 0.72, 0.3)
## How long the bar has to be held upright before the door unlocks.
const UNLOCK_HOLD_MS = 1000
## How long a hint replaces the state.
const HINT_MS = 2500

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
var state_icon: Label3D
var state_label: Label3D
var hint_label: Label3D
## Thumb-turn: 0 unlocked (bar upright), 1 locked (bar across).
var knob: Knob3D
var unlocked_mark: Label3D
var locked_mark: Label3D
var state := "unknown"
## When the bar reached upright on a locked door, while still held; -1 when it isn't.
var _hold_since := -1
var _unlock_sent := false
var _hint_until := 0

func _ready():
	super()
	icon.value = "lock"

	UI.card(self, Vector2(WIDTH, HEIGHT))
	name_label = UI.label(self, entity_id, 15, Vector3(0, TOP - 0.022, 0), HORIZONTAL_ALIGNMENT_CENTER)
	name_label.font = UI.CaptionFont
	state_icon = UI.label(self, "lock", 18, Vector3(0, TOP - 0.046, 0), HORIZONTAL_ALIGNMENT_CENTER, true)
	state_label = UI.label(self, "", 15, Vector3(0, TOP - 0.046, 0), HORIZONTAL_ALIGNMENT_LEFT)
	state_label.font = UI.CaptionFont
	hint_label = UI.label(self, "Turn it like a key. To unlock, turn it back and hold.", 10, Vector3(0, -TOP + 0.024, 0), HORIZONTAL_ALIGNMENT_CENTER)
	UI.wrap(hint_label, WIDTH - 0.03)
	hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hint_label.modulate = UI.MUTED_COLOR

	knob = KnobScene.instantiate()
	knob.size = Vector3(KNOB_SIZE, KNOB_SIZE, 0.022)
	knob.grip = Knob3D.Grip.BAR
	knob.sweep_degrees = 90
	knob.min = 0
	knob.max = 1
	knob.step = 1
	knob.show_arc = false
	knob.show_label = false
	# Its quarter turn runs from upright (unlocked) to across (locked)
	knob.rotation.z = -PI / 4
	knob.position = Vector3(-0.022, -0.016, 0.002)
	add_child(knob)
	knob.on_released.connect(_on_turned)
	knob.on_pressed.connect(func(from_afar):
		if from_afar:
			_click_from_afar()
	)

	# Where each end of the turn is: Unlock above the bar, Lock beside it
	unlocked_mark = UI.label(self, "Unlock", 12, knob.position + Vector3(0, KNOB_SIZE / 2 + 0.014, 0), HORIZONTAL_ALIGNMENT_CENTER)
	locked_mark = UI.label(self, "Lock", 12, knob.position + Vector3(KNOB_SIZE / 2 + 0.01, 0, 0), HORIZONTAL_ALIGNMENT_LEFT)
	for mark in [unlocked_mark, locked_mark]:
		mark.font = UI.CaptionFont

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return

	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - 0.03)

	icon.value = "lock" if state == "locked" else "lock_open"

	var locked = state == "locked" or state == "locking"
	# Turning during a transition or while unavailable would send a conflicting command.
	knob.disabled = _is_busy()
	knob.accent = LOCKED_COLOR if locked else UNLOCKED_COLOR
	if not knob.is_turning():
		knob.value = 1 if locked else 0

	_show_state()

## The state, or a hint while one is up, and which end of the turn is lit.
func _show_state():
	var look = STATES.get(state, ["question_mark", state.capitalize()])
	if Time.get_ticks_msec() >= _hint_until:
		_set_state_text(look[1])
	state_icon.text = look[0]
	var known = state in ["locked", "unlocked", "open"]
	locked_mark.modulate = LOCKED_COLOR if state == "locked" else Color(1, 1, 1, 0.4)
	unlocked_mark.modulate = UNLOCKED_COLOR if known and state != "locked" else Color(1, 1, 1, 0.4)
	var color = UI.TEXT_COLOR
	if state == "jammed":
		color = Color(1.0, 0.45, 0.3)
	elif state == "locked":
		color = LOCKED_COLOR
	elif known:
		color = UNLOCKED_COLOR
	state_label.modulate = color
	state_icon.modulate = color

## The state line: its icon and [param text], centred together.
func _set_state_text(text: String):
	state_label.text = text
	var width = UI.text_width(text, state_label.font_size, UI.CaptionFont) + 0.022
	state_icon.position.x = -width / 2 + 0.008
	state_label.position.x = -width / 2 + 0.022

func _is_busy() -> bool:
	return state.ends_with("ing")||UI.is_unavailable(state)

## Holding the bar upright on a locked door counts down to unlocking it.
func _process(_delta):
	if state != "locked" or _unlock_sent or not knob.is_turning() or knob.value > 0:
		if _hold_since >= 0:
			_hold_since = -1
			_show_hold(0.0)
		return
	var now = Time.get_ticks_msec()
	if _hold_since < 0:
		_hold_since = now
	var progress = clampf(float(now - _hold_since) / UNLOCK_HOLD_MS, 0.0, 1.0)
	_show_hold(progress)
	if progress >= 1.0:
		_unlock_sent = true
		_hold_since = -1
		HomeApi.set_state(entity_id, "unlock")

## The open mark fills in while the bar is held upright.
func _show_hold(progress: float):
	if progress <= 0.0:
		_hint_until = 0
		_show_state()
		return
	unlocked_mark.modulate = Color(1, 1, 1, 0.4).lerp(UNLOCKED_COLOR, progress)
	_set_state_text("Hold to unlock…")
	_hint_until = Time.get_ticks_msec() + 100

## The hand let go: a quarter turn locks; released before the hold, it springs back.
func _on_turned(value: float):
	var sent = _unlock_sent
	_unlock_sent = false
	if _hold_since >= 0:
		_hold_since = -1
		_show_hold(0.0)
	if _is_busy() or sent:
		return
	if value >= 0.5 and state != "locked":
		HomeApi.set_state(entity_id, "lock")
	elif value < 0.5 and state == "locked":
		knob.value = 1

func _click_from_afar():
	if _is_busy():
		return
	if state == "locked":
		_hint("Unlock up close")
		return
	HomeApi.set_state(entity_id, "lock")

## Shows [param text] in place of the state for a moment.
func _hint(text: String):
	_set_state_text(text)
	_hint_until = Time.get_ticks_msec() + HINT_MS
	get_tree().create_timer(HINT_MS / 1000.0).timeout.connect(func():
		if is_instance_valid(self):
			_show_state()
	)

## Locking is the only shortcut: a door is never unlocked from across the room.
func quick_action():
	if not _is_busy() and state != "locked":
		HomeApi.set_state(entity_id, "lock")
