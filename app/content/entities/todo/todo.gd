extends Entity
## todo: a checklist with big boxes you tick by touching them (touch a ticked one to
## bring it back), what's left in the corner, and a field to add an item, which opens
## the keyboard. The state is the number of open items; the items come from
## HomeApi.get_todo_items.

const Entity = preload ("../entity.gd")
const UI = preload ("../entity_ui.gd")

const WIDTH = 0.26
const PAD = 0.014
const ROWS = 7
## Ticked items shown under the open ones
const DONE_SHOWN = 2
const ROW_HEIGHT = 0.032
const BOX = 0.024
const FIELD_HEIGHT = 0.03
const DONE_COLOR = Color(0.45, 0.85, 0.55)

var panel: Panel3D
var header_icon: Label3D
var name_label: Label3D
var left_label: Label3D
var more_label: Label3D
## Per row: [box, text]
var rows: Array = []
var field: Input3D
var add_key: Button3D

var state := "unknown"
var items: Array = []
## The items shown, row by row
var _shown: Array = []
## Bumped on every fetch, so a slow older response doesn't overwrite a newer one.
var _fetch_id := 0

func _ready():
	super()
	icon.value = "checklist"

	panel = UI.card(self, Vector2(WIDTH, 0.12))
	header_icon = UI.label(self, "checklist", 18, Vector3.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	name_label = UI.label(self, entity_id, 15, Vector3.ZERO)
	name_label.font = UI.CaptionFont
	left_label = UI.label(self, "", 12, Vector3.ZERO, HORIZONTAL_ALIGNMENT_RIGHT)
	left_label.modulate = UI.MUTED_COLOR
	more_label = UI.label(self, "", 12, Vector3.ZERO)
	more_label.modulate = UI.MUTED_COLOR
	for i in ROWS:
		var box = UI.icon_button(self, "", Vector3.ZERO, BOX)
		box.get_node("Body/Panel3D").corner_radius = 0.006
		var index = i
		box.on_button_up.connect(func(): _tick(index))
		var text = UI.label(self, "", 14, Vector3.ZERO)
		rows.append([box, text])

	field = UI.input(self, Vector3.ZERO, WIDTH - PAD * 2 - 0.06)
	field.text = ""
	field.placeholder = "Add an item"
	field.on_submit.connect(func(_text): _add())
	add_key = UI.text_key(self, "Add", Vector3.ZERO, FIELD_HEIGHT, 13)
	add_key.size.x = 0.052
	add_key.on_button_up.connect(_add)

	set_state(await HomeApi.get_state(entity_id))

	await HomeApi.watch_state(entity_id, func(new_state):
		set_state(new_state)
	)

func set_state(state_info):
	if state_info == null:
		return
	state = str(state_info["state"])
	var attributes = UI.attributes_of(state_info)
	UI.fit_label(name_label, UI.entity_name(entity_id, attributes), WIDTH - PAD * 2 - 0.08)
	if UI.is_unavailable(state):
		left_label.text = state.capitalize()
	elif state.is_valid_int():
		left_label.text = "all done" if int(state) == 0 else "%s left" % state
	field.disabled = UI.is_unavailable(state)
	_layout()
	_fetch_items()

func _fetch_items():
	_fetch_id += 1
	var fetch_id = _fetch_id
	var fetched = await HomeApi.get_todo_items(entity_id)
	if fetch_id != _fetch_id or not is_inside_tree():
		return
	items = fetched if fetched is Array else []
	_layout()

## Ticks the item of row [param index] off, or brings a ticked one back.
func _tick(index: int):
	if index >= _shown.size() or UI.is_unavailable(state):
		return
	var item = _shown[index]
	var done = item.get("status") == "completed"
	item.status = "needs_action" if done else "completed"
	_layout()
	HomeApi.set_state(entity_id, "update", {"item": str(item.get("uid", item.get("summary", ""))),
		"status": item.status})

func _add():
	var text = field.text.strip_edges()
	if text == "" or UI.is_unavailable(state):
		return
	HomeApi.set_state(entity_id, "add", {"item": text})
	items.append({"summary": text, "status": "needs_action"})
	field.text = ""
	_layout()

func _layout():
	var left = -WIDTH / 2 + PAD
	var right = WIDTH / 2 - PAD
	var y = -PAD
	header_icon.position = Vector3(left + 0.009, y - 0.009, 0)
	name_label.position = Vector3(left + 0.024, y - 0.009, 0)
	left_label.position = Vector3(right, y - 0.009, 0)
	y -= 0.03

	# Open items first, then the last few ticked ones
	var open = items.filter(func(item): return item.get("status") != "completed")
	var done = items.filter(func(item): return item.get("status") == "completed")
	_shown = open.slice(0, ROWS) + done.slice(0, mini(DONE_SHOWN, ROWS - mini(open.size(), ROWS)))
	var more = open.size() - ROWS if open.size() > ROWS else 0

	for i in ROWS:
		var box: Button3D = rows[i][0]
		var text: Label3D = rows[i][1]
		var shown = i < _shown.size()
		UI.set_shown(box, shown)
		text.visible = shown
		if not shown:
			continue
		var item = _shown[i]
		var completed = item.get("status") == "completed"
		var summary = str(item.get("summary", ""))
		var due = UI.parse_timestamp(item.get("due"))
		if due >= 0 and not completed:
			summary += " · " + UI.format_day(due)
		box.label = "check" if completed else ""
		UI.style_key(box, DONE_COLOR if completed else Color(0, 0, 0, 0))
		UI.fit_label(text, summary, WIDTH - PAD * 2 - BOX - 0.012)
		text.modulate = UI.MUTED_COLOR if completed else UI.TEXT_COLOR
		var cy = y - ROW_HEIGHT / 2
		box.position = Vector3(left + BOX / 2, cy, 0)
		text.position = Vector3(left + BOX + 0.01, cy, 0)
		y -= ROW_HEIGHT

	more_label.visible = more > 0
	if more > 0:
		more_label.text = "+%d more" % more
		more_label.position = Vector3(left + BOX + 0.01, y - 0.008, 0)
		y -= 0.018

	if _shown.is_empty():
		more_label.visible = true
		more_label.text = "Nothing on the list"
		more_label.position = Vector3(left, y - 0.01, 0)
		y -= 0.024

	y -= 0.006
	var cy_field = y - FIELD_HEIGHT / 2
	field.position = Vector3(left + field.size.x / 2, cy_field, 0)
	add_key.position = Vector3(right - add_key.size.x / 2, cy_field, 0)
	y -= FIELD_HEIGHT

	var height = -y + PAD
	UI.resize_card(self, panel, Vector2(WIDTH, height), -height / 2)
