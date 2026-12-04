extends Entity
## zone: who is there, a round badge with their initials in the zone's colour (green
## for home, blue for any other zone) and their name beneath, or "Nobody here"; its
## radius in small print. The people come from the zone's "persons" attribute; older
## Home Assistant versions only give the count.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")
const PersonScript = preload ("../person/person.gd")

const WIDTH = 0.24
const PAD = 0.014
const BADGE = 0.038
const COLUMN = 0.052
const MAX_PEOPLE = 4

var panel: Panel3D
var header_icon: Label3D
var name_label: Label3D
var count_label: Label3D
var empty_label: Label3D
var detail_label: Label3D
## Per person: {badge, initials, name}
var people: Array = []

var state := "unknown"
var _persons: Array = []
var _names := {}

func _ready():
	super()
	icon.value = "location_on"

	panel = UI.card(self, Vector2(WIDTH, 0.12))
	header_icon = UI.label(self, "location_on", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	count_label = UI.label(self, "", 12, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	count_label.modulate = UI.MUTED_COLOR
	empty_label = UI.label(self, "", 20, Vector3.ZERO)
	empty_label.font = UI.CaptionFont
	detail_label = UI.label(self, "", 11, Vector3.ZERO)
	detail_label.modulate = UI.MUTED_COLOR
	for i in MAX_PEOPLE:
		var badge = UI.glass(self, Vector2(BADGE, BADGE))
		badge.corner_radius = BADGE / 2
		badge.border = 3.0
		badge.material_override.render_priority = 2
		var initials = UI.label(badge, "", 15, Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER)
		initials.font = UI.CaptionFont
		var person_name = UI.label(self, "", 11, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
		people.append({"badge": badge, "initials": initials, "name": person_name})

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

## Green for home, blue for the other zones.
func _color() -> Color:
	return PersonScript.HOME_COLOR if entity_id == "zone.home" else PersonScript.ZONE_COLOR

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2 - 0.09)
	var color = _color()
	header_icon.text = "home" if entity_id == "zone.home" else "location_on"
	header_icon.modulate = color

	var details = []
	if attributes.get("radius") != null:
		details.append("Radius %d m" % int(attributes["radius"]))
	if attributes.get("passive") == true:
		details.append("passive")
	detail_label.text = " · ".join(details)

	_persons = []
	for person in attributes.get("persons", []):
		_persons.append(str(person))
	for id in _persons:
		if not _names.has(id):
			var info = await HomeApi.get_state(id)
			_names[id] = UI.entity_name(id, UI.attributes_of(info)) if info != null else id.split(".")[-1].capitalize()
	_layout()

func _layout():
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var color = _color()
	var y = -PAD
	header_icon.position = Vector3(left + 0.009, y - 0.009, 0)
	name_label.position = Vector3(left + 0.024, y - 0.009, 0)
	var count = int(state) if state.is_valid_int() else -1
	count_label.text = ("%d %s" % [count, "person" if count == 1 else "people"]) if count >= 0 else state.capitalize()
	count_label.position = Vector3(right, y - 0.009, 0)
	y -= 0.03

	var shown = _persons.slice(0, MAX_PEOPLE)
	for i in MAX_PEOPLE:
		var entry = people[i]
		var visible_now = i < shown.size()
		for node in entry.values():
			node.visible = visible_now
		if not visible_now:
			continue
		var person_name: String = _names.get(shown[i], shown[i])
		var x = left + COLUMN / 2 + i * COLUMN
		entry.badge.position = Vector3(x, y - BADGE / 2, 0.0005)
		entry.badge.fill = Color(color.darkened(0.6), 0.95)
		entry.badge.fill_border = color
		entry.initials.text = PersonScript._initials(person_name)
		entry.initials.modulate = color.lightened(0.3)
		UI.fit_label(entry.name, person_name.split(" ")[0], COLUMN - 0.004)
		entry.name.position = Vector3(x, y - BADGE - 0.009, 0)
	empty_label.visible = shown.is_empty()
	if shown.is_empty():
		empty_label.text = "Nobody here" if count <= 0 else count_label.text
		empty_label.modulate = UI.MUTED_COLOR if count <= 0 else color
		empty_label.position = Vector3(left, y - 0.014, 0)
		y -= 0.032
	else:
		y -= BADGE + 0.022

	detail_label.visible = detail_label.text != ""
	if detail_label.visible:
		detail_label.position = Vector3(left, y - 0.006, 0)
		y -= 0.016

	var height = -y + PAD - 0.004
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)
