extends Entity
## update: what it updates, the installed and the new version, a line of what's new,
## and a big Install key that fills with the progress while installing. Release notes
## shows the whole summary; Skip skips this version. Up to date it shows the version.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const CardEntities = preload ("../device_card/card_entities.gd")

const WIDTH = 0.26
const PAD = 0.014
const INSTALL_HEIGHT = 0.036
const KEY_HEIGHT = 0.028
const NEW_COLOR = Color(0.45, 0.85, 0.55)
## Lines of the summary shown before Release notes opens it
const SHORT_LINES = 2
const LONG_LINES = 10

## UpdateEntityFeature flags
const FEATURE_INSTALL = 1
const FEATURE_PROGRESS = 4

var panel: Panel3D
var header_icon: Label3D
var name_label: Label3D
var installed_label: Label3D
var arrow_label: Label3D
var latest_label: Label3D
var notes_label: Label3D
var install_key: Button3D
var progress_track: Panel3D
var progress_fill: Panel3D
var progress_label: Label3D
var notes_key: Button3D
var skip_key: Button3D

var state := "unknown"
var _summary := ""
var _notes_open := false

func _ready():
	super()
	icon.value = "system_update"

	panel = UI.card(self, Vector2(WIDTH, 0.16))
	header_icon = UI.label(self, "system_update", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	installed_label = UI.label(self, "", 16, Vector3.ZERO)
	installed_label.modulate = UI.MUTED_COLOR
	arrow_label = UI.label(self, "→", 16, Vector3.ZERO)
	arrow_label.modulate = UI.MUTED_COLOR
	latest_label = UI.label(self, "", 16, Vector3.ZERO)
	latest_label.font = UI.CaptionFont
	latest_label.modulate = NEW_COLOR
	notes_label = UI.label(self, "", 12, Vector3.ZERO)
	notes_label.modulate = Color(0.82, 0.83, 0.86)
	UI.wrap(notes_label, WIDTH - PAD * 2)

	install_key = UI.text_key(self, "Install", Vector3.ZERO, INSTALL_HEIGHT, 15)
	install_key.size = Vector3(WIDTH - PAD * 2, INSTALL_HEIGHT, 0.012)
	UI.style_key(install_key, NEW_COLOR)
	install_key.on_button_up.connect(func(): HomeApi.set_state(entity_id, "install"))

	progress_track = UI.glass(self, Vector2(WIDTH - PAD * 2, INSTALL_HEIGHT))
	progress_track.corner_radius = 0.01
	progress_track.fill = UI.KEY_COLOR
	progress_track.fill_border = UI.KEY_BORDER
	progress_track.material_override.render_priority = 2
	progress_fill = UI.glass(self, Vector2(0.01, INSTALL_HEIGHT))
	progress_fill.corner_radius = 0.01
	progress_fill.fill = Color(NEW_COLOR, 0.85)
	progress_fill.fill_border = Color(0, 0, 0, 0)
	progress_fill.material_override.render_priority = 3
	progress_label = UI.label(self, "", 14, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	progress_label.font = UI.CaptionFont

	notes_key = UI.text_key(self, "Release notes", Vector3.ZERO, KEY_HEIGHT, 13)
	notes_key.on_button_up.connect(func():
		_notes_open = not _notes_open
		_layout()
	)
	skip_key = UI.text_key(self, "Skip", Vector3.ZERO, KEY_HEIGHT, 13)
	skip_key.on_button_up.connect(func(): HomeApi.set_state(entity_id, "skip"))

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

## Percent installed, -1 while installing without progress, null when not installing.
static func progress_of(attributes: Dictionary):
	return CardEntities.update_progress({"state": "on", "attributes": attributes})

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	var installed = attributes.get("installed_version")
	var latest = attributes.get("latest_version")
	var available = state == "on"
	var progress = progress_of(attributes)
	var title = attributes.get("title")
	var heading = str(title) if title != null and str(title) != "" else UI.entity_name(entity_id, attributes)

	header_icon.text = "system_update" if available else ("check_circle" if state == "off" else "help")
	header_icon.modulate = NEW_COLOR if available else UI.MUTED_COLOR
	UI.fit_label(name_label, heading, WIDTH - PAD * 2 - 0.026)

	installed_label.text = str(installed) if installed != null else ""
	latest_label.text = str(latest) if available and latest != null else ""
	if not available:
		installed_label.text = ("Up to date · " + str(installed)) if state == "off" and installed != null else state.capitalize()
	arrow_label.visible = latest_label.text != ""

	var summary = attributes.get("release_summary")
	_summary = str(summary).strip_edges() if available and summary != null else ""

	var features = UI.features_of(attributes, FEATURE_INSTALL)
	var can_install = available and (features & FEATURE_INSTALL) != 0
	var installing = progress != null
	UI.set_shown(install_key, can_install and not installing)
	for node in [progress_track, progress_label]:
		node.visible = installing
	progress_fill.visible = installing and progress >= 0
	if installing:
		progress_label.text = "Installing… %d %%" % roundi(progress) if progress >= 0 else "Installing…"
		var width = (WIDTH - PAD * 2) * clampf(progress / 100.0, 0.0, 1.0)
		progress_fill.size = Vector2(maxf(width, 0.02), INSTALL_HEIGHT)
	UI.set_shown(notes_key, _summary != "")
	UI.set_shown(skip_key, can_install and not installing)
	_layout()

func _layout():
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var y = -PAD
	header_icon.position = Vector3(left + 0.009, y - 0.009, 0)
	name_label.position = Vector3(left + 0.024, y - 0.009, 0)
	y -= 0.028

	installed_label.position = Vector3(left, y - 0.01, 0)
	var x = left + UI.text_width(installed_label.text, 16) + 0.008
	arrow_label.position = Vector3(x, y - 0.01, 0)
	latest_label.position = Vector3(x + 0.02, y - 0.01, 0)
	y -= 0.026

	notes_label.visible = _summary != ""
	if notes_label.visible:
		var lines = LONG_LINES if _notes_open else SHORT_LINES
		notes_label.text = _clip(_summary, lines)
		var count = notes_label.text.count("\n") + ceili(UI.text_width(notes_label.text.replace("\n", ""), 12) / (WIDTH - PAD * 2) * 1.08)
		var notes_height = clampi(count, 1, lines) * 0.0175 + 0.004
		notes_label.position = Vector3(left, y - notes_height / 2, 0)
		y -= notes_height + 0.008

	if install_key.visible or progress_track.visible:
		var cy = y - INSTALL_HEIGHT / 2
		install_key.position = Vector3(0, cy, 0)
		progress_track.position = Vector3(0, cy, 0.0005)
		progress_fill.position = Vector3(left + progress_fill.size.x / 2, cy, 0.001)
		progress_label.position = Vector3(0, cy, 0.002)
		y -= INSTALL_HEIGHT + 0.008

	if notes_key.visible or skip_key.visible:
		notes_key.label = "Less" if _notes_open else "Release notes"
		notes_key.position = Vector3(left + notes_key.size.x / 2, y - KEY_HEIGHT / 2, 0)
		skip_key.position = Vector3(right - skip_key.size.x / 2, y - KEY_HEIGHT / 2, 0)
		y -= KEY_HEIGHT + 0.004

	var height = -y + PAD - 0.004
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)

## The summary without Markdown marks, cut to about [param lines] lines.
static func _clip(text: String, lines: int) -> String:
	var plain = text.replace("**", "").replace("## ", "").replace("# ", "").replace("- ", "· ")
	var limit = lines * 42
	return plain.substr(0, limit).strip_edges() + ("…" if plain.length() > limit else "")
