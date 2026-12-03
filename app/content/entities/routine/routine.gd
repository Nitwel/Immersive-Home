extends Entity
## scene, script: a card with the name, what it does and one key. A scene says what it
## sets ("4 lights · TV · blinds") and its key activates it; a script says whether it is
## running or when it last ran, and its key runs or stops it.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const WIDTH = 0.2
const PAD = 0.016
const KEY_HEIGHT = 0.034
const ACCENT = Color(1.0, 0.78, 0.3)
const SCENE_ACCENT = Color(0.71, 0.61, 1.0)

## Domains a scene sets, with what to call one and several of them.
const MEMBER_NAMES = {
	"light": ["light", "lights"],
	"switch": ["switch", "switches"],
	"media_player": ["player", "players"],
	"cover": ["blind", "blinds"],
	"climate": ["thermostat", "thermostats"],
	"fan": ["fan", "fans"],
}

@onready var click_sound = $ClickSound

var panel: Panel3D
var type_icon: Label3D
var name_label: Label3D
var detail_label: Label3D
var action_key: Button3D

var state := "unknown"
var _is_script := false

func _ready():
	super()
	_is_script = entity_id.begins_with("script.")
	icon.value = "code" if _is_script else "palette"

	var height = PAD * 2 + 0.022 + 0.022 + 0.01 + KEY_HEIGHT
	var top = height / 2
	var left = -WIDTH / 2 + PAD
	panel = UI.card(self, Vector2(WIDTH, height))
	type_icon = UI.label(self, icon.value, 18, Vector3(left + 0.008, top - PAD - 0.009, 0), HORIZONTAL_ALIGNMENT_CENTER, true)
	type_icon.modulate = ACCENT if _is_script else SCENE_ACCENT
	name_label = UI.label(self, entity_id, 15, Vector3(left + 0.022, top - PAD - 0.009, 0))
	name_label.font = UI.CaptionFont
	detail_label = UI.label(self, "", 11, Vector3(left, top - PAD - 0.031, 0))
	detail_label.modulate = UI.MUTED_COLOR
	action_key = UI.text_key(self, "Activate", Vector3(0, -top + PAD + KEY_HEIGHT / 2, 0), KEY_HEIGHT, 14)
	action_key.size = Vector3(WIDTH - PAD * 2, KEY_HEIGHT, 0.01)
	action_key.on_button_up.connect(quick_action)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return

	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var available = not UI.is_unavailable(state) or not _is_script and state == "unknown"

	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2 - 0.022)

	var running = _is_script and state == "on"
	if _is_script:
		action_key.label = "Stop" if running else "Run"
		detail_label.text = "Running…" if running else _last_run(attributes)
		detail_label.modulate = ACCENT if running else UI.MUTED_COLOR
	else:
		action_key.label = "Activate"
		detail_label.text = _members(attributes.get("entity_id"))
	UI.fit_label(detail_label, detail_label.text, WIDTH - PAD * 2)

	# The key is lit for what it starts; Stop is a plain key
	UI.style_key(action_key, Color(0, 0, 0, 0) if running else (ACCENT if _is_script else SCENE_ACCENT))
	action_key.disabled = not available
	UI.dim_button(action_key, not available)

## "4 lights · TV · blinds" for the entities a scene sets.
static func _members(ids) -> String:
	if not ids is Array or ids.is_empty():
		return "scene"
	var counts = {}
	for id in ids:
		var domain = str(id).split(".")[0]
		counts[domain] = counts.get(domain, 0) + 1
	var parts = []
	for domain in counts:
		var names = MEMBER_NAMES.get(domain, [domain.replace("_", " "), domain.replace("_", " ") + "s"])
		parts.append(("%d %s" % [counts[domain], names[1]]) if counts[domain] > 1 else names[0])
	return " · ".join(parts)

## "ran 21:04", "ran Yesterday", or "never run".
static func _last_run(attributes: Dictionary) -> String:
	var ran = UI.parse_timestamp(attributes.get("last_triggered"))
	if ran <= 0:
		return "never run"
	var day = UI.format_day(ran)
	return "ran " + (UI.format_clock(ran) if day == "Today" else day)

## Activates the scene, or runs the script, or stops it while it runs.
func quick_action():
	if UI.is_unavailable(state) and (_is_script or state != "unknown"):
		return
	click_sound.play()
	if _is_script and state == "on":
		HomeApi.set_state(entity_id, "off")
	else:
		HomeApi.set_state(entity_id, "pressed")
