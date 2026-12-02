extends Node
## Checks the house sync (lib/home_apis/house_sync.gd) and the floor plan conversion
## (lib/utils/floor_plan.gd) without a headset or Home Assistant. A fake integration
## stands in for Home Assistant, with the same revisions and conflicts. Prints
## "house_sync_check: PASS" or the failures, then quits.
##
## Runs HomeApi with the demo adapter so no real Home Assistant is touched, and only
## writes test files to user://, which it removes again.

const HouseSync = preload ("res://lib/home_apis/house_sync.gd")
const FloorPlan = preload ("res://lib/utils/floor_plan.gd")
const HouseStore = preload ("res://lib/stores/house.gd")

const TEST_PATH = "user://house_sync_check.json"
const FRESH_PATH = "user://house_sync_check_fresh.json"
const OTHER = "other-headset"

## Stands in for the Immersive Home integration, see websocket_api.py.
class FakeIntegration extends Node:
	var data = null
	var revision := 0
	var legacy := false
	## Every update that was sent: {plan, base}
	var updates := []
	var _callbacks := []

	func has_connected():
		return true

	func subscribe_floor_plan(callback: Callable) -> Callable:
		_callbacks.append(callback)
		callback.call_deferred(_event())
		return func(): _callbacks.erase(callback)

	func update_floor_plan(plan: Dictionary, base_revision:=-1) -> Dictionary:
		await get_tree().process_frame
		updates.append({"plan": plan, "base": base_revision})

		if base_revision >= 0&&base_revision != revision:
			return {"ok": false, "revision": 0, "conflict": true}

		set_plan(plan, OS.get_unique_id())
		return {"ok": true, "revision": revision, "conflict": false}

	## Stores a floor plan, as if [param device] sent it. Like Home Assistant, the
	## subscribers hear about it before the sender gets its answer.
	func set_plan(plan: Dictionary, device: String):
		revision += 1
		data = {"floor_plan": JSON.parse_string(JSON.stringify(plan)), "device_id": device, "updated_at": "", "revision": revision}

		for callback in _callbacks.duplicate():
			callback.call(_event())

	func plan() -> Dictionary:
		return JSON.parse_string(JSON.stringify(data.floor_plan))

	func _event() -> Dictionary:
		var event = data if data != null else {"floor_plan": null, "device_id": null, "updated_at": null, "revision": 0}
		event = JSON.parse_string(JSON.stringify(event))

		if legacy:
			event.erase("revision")

		return event

var failures: Array[String] = []
var _backups_before := []

func _ready():
	# Never sync the test house to a real Home Assistant.
	HomeApi.reconnect_timer.stop()
	var had_demo_house = FileAccess.file_exists(HouseStore.DEMO_PATH)
	HomeApi.start_adapter("demo", "", "")
	await HomeApi.on_connect

	_backups_before = _list_backups()

	_check_round_trip()
	_check_reference_keeps_frame()
	await _check_sync()

	for path in [TEST_PATH, FRESH_PATH]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

	for file in _list_backups():
		if not _backups_before.has(file):
			DirAccess.remove_absolute(HouseSync.BACKUP_DIR + "/" + file)

	if not had_demo_house&&FileAccess.file_exists(HouseStore.DEMO_PATH):
		DirAccess.remove_absolute(HouseStore.DEMO_PATH)

	if failures.is_empty():
		print("house_sync_check: PASS")
	else:
		print("house_sync_check: FAIL\n  - " + "\n  - ".join(failures))
	get_tree().quit(0 if failures.is_empty() else 1)

func _expect(condition: bool, what: String):
	if not condition:
		failures.append(what)

## A house with a room, a door, entities with options and a linked QR code, set up
## around a reference that isn't at the tracking origin.
func _fill(state):
	state.align_position1 = Vector3(2, 0, 1)
	state.align_position2 = Vector3(2, 0, 0)
	state.rooms = [
		{"name": "Living Room", "height": 2.5, "corners": [Vector2(0, 0), Vector2(4, 0), Vector2(4, -3), Vector2(0, -3)]},
		{"name": "Kitchen", "height": 2.4, "corners": [Vector2(4, 0), Vector2(7, 0), Vector2(7, -3), Vector2(4, -3)]},
	]
	state.doors = [
		{"id": 1, "room1": "Living Room", "room2": "Kitchen",
			"room1_position1": Vector3(4, 0, -1), "room1_position2": Vector3(4, 2, -2),
			"room2_position1": Vector3(4.1, 0, -1), "room2_position2": Vector3(4.1, 2, -2)},
	]
	state.entities = [
		{"id": "light.living_room", "room": "Living Room", "position": Vector3(1, 1.5, -1), "rotation": Vector3(0, 0.4, 0), "scale": 1.0,
			"options": {"color_wheel": true, "brightness": false}},
		{"id": "sensor.kitchen_temperature", "room": "Kitchen", "interface": "line_chart", "position": Vector3(5, 1.2, -2), "rotation": Vector3(0.1, -1.0, 0), "scale": 0.8,
			"options": {"duration": 3600}},
	]
	state.qr_text = "immersive-home"
	state.qr_transform = Transform3D(Basis(Vector3.RIGHT, PI / 2), Vector3(3, 1.4, 0.2))
	state.map_heading = 30.0

## A house placed into another headset's tracking space describes the same house.
func _check_round_trip():
	var a = HouseStore.new()
	_fill(a.state)
	var plan = FloorPlan.build(a.state)

	_expect(plan.version == FloorPlan.VERSION, "the floor plan has the current version")
	_expect(plan.entities[0].has("options"), "entity options are shared")
	_expect(plan.has("qr")&&plan.qr.text == "immersive-home", "the linked QR code is shared")

	var b = HouseStore.new()
	b.state.house_frame = Transform3D(Basis(Vector3.UP, 1.2), Vector3(-3, 0, 5))
	b.state.house_frame_fixed = true
	FloorPlan.apply(b.state, plan)

	_expect(FloorPlan.canonical(FloorPlan.build(b.state)) == FloorPlan.canonical(plan), "a house applied on another headset gives the same floor plan")

	# Where a point of the first headset ends up on the second.
	var a_to_b: Transform3D = b.state.house_frame * FloorPlan.get_house_frame(a.state).affine_inverse()

	var entity = b.state.entities[1]
	_expect(entity.position.distance_to(a_to_b * a.state.entities[1].position) < 0.002, "entities keep their place in the house")
	_expect(entity.interface == "line_chart"&&entity.options.duration == 3600, "entity interface and options survive")
	_expect(not b.state.entities[0].has("interface"), "entities without an interface get none")
	_expect(b.state.doors[0].id == 1&&b.state.doors[0].room2_position2.distance_to(a_to_b * a.state.doors[0].room2_position2) < 0.002, "doors keep their place")
	_expect(b.state.qr_transform.origin.distance_to(a_to_b * a.state.qr_transform.origin) < 0.002, "the QR code keeps its place")
	_expect(b.state.align_position1.distance_to(a_to_b * a.state.align_position1) < 0.002, "the reference keeps its place")

	var corner: Vector2 = b.state.rooms[0].corners[2]
	var expected = a_to_b * Vector3(4, 0, -3)
	_expect(corner.distance_to(Vector2(expected.x, expected.z)) < 0.002, "room corners keep their place")

	# The compass bearing of the same real direction is the same on both headsets.
	var north_a = Basis(Vector3.UP, deg_to_rad(a.state.map_heading)) * Vector3.FORWARD
	var north_b = Basis(Vector3.UP, deg_to_rad(b.state.map_heading)) * Vector3.FORWARD
	_expect((a_to_b.basis * north_a).distance_to(north_b) < 0.001, "the map heading points the same way (%s, %s)" % [a.state.map_heading, b.state.map_heading])

## Once shared, moving the reference doesn't move the house frame.
func _check_reference_keeps_frame():
	var a = HouseStore.new()
	_fill(a.state)
	FloorPlan.fix_house_frame(a.state)
	var before = FloorPlan.build(a.state)

	a.state.align_position1 += Vector3(1, 0, 0.5)
	var after = FloorPlan.build(a.state)

	_expect(JSON.stringify(before.rooms) == JSON.stringify(after.rooms), "moving the reference keeps the rooms where they are")
	_expect(JSON.stringify(before.reference) != JSON.stringify(after.reference), "the moved reference is shared")

func _check_sync():
	Store.house.use_save_path(TEST_PATH)
	if FileAccess.file_exists(TEST_PATH):
		DirAccess.remove_absolute(TEST_PATH)
	Store.house.load_local()

	var state = Store.house.state
	_fill(state)
	Store.house.save_local()

	var sync = HouseSync.new()
	add_child(sync)
	sync._upload_timer.wait_time = 0.1

	var fake = FakeIntegration.new()
	add_child(fake)

	# The first headset shares its house.
	sync.start(fake)
	_expect(await _until(func(): return fake.revision == 1), "the house is shared when Home Assistant has none")
	_expect(fake.updates.size() == 1&&fake.updates[0].base == 0, "it is sent on top of revision 0")
	_expect(state.sync_revision == 1&&state.house_frame_fixed, "the house remembers the revision and fixes its frame")
	_expect(not sync.has_unshared_changes(), "nothing is left to share")

	# Changes made on the headset are sent.
	state.entities[0].position += Vector3(0.5, 0, 0)
	Store.house.save_local()
	_expect(await _until(func(): return fake.revision == 2), "a moved entity is sent")
	_expect(fake.updates[-1].base == 1, "the change is sent on top of the last revision")
	_expect(FloorPlan.canonical(fake.plan()) == FloorPlan.canonical(FloorPlan.build(state)), "Home Assistant has the same floor plan")

	# Changes from another headset replace the house.
	var plan = fake.plan()
	plan.rooms.append({"name": "Office", "height": 2.5, "polygon": [[0, 0], [2, 0], [2, 2], [0, 2]]})
	fake.set_plan(plan, OTHER)
	await _frames(5)
	_expect(Store.house.get_room("Office") != null, "a room added on another headset shows up")
	_expect(state.sync_revision == 3, "the house is at the new revision")
	await _wait(0.3)
	_expect(fake.updates.size() == 2, "a change from Home Assistant isn't sent back")

	# A change made here while another headset changed the house is replaced, and kept in a backup.
	var backups = _list_backups().size()
	state.entities[0].position += Vector3(0, 0, 1)
	Store.house.save_local()
	plan = fake.plan()
	plan.rooms = plan.rooms.filter(func(room): return room.name != "Office")
	fake.set_plan(plan, OTHER)
	await _frames(5)
	await _wait(0.3)
	_expect(Store.house.get_room("Office") == null, "the other headset's change wins")
	_expect(_list_backups().size() == backups + 1, "the replaced change is saved to a backup")
	_expect(state.sync_revision == 4&&fake.revision == 4, "nothing outdated is sent (revision %s)" % fake.revision)

	# Changes made while offline are sent when the headset connects again.
	sync.stop()
	state.entities[1].scale = 2.0
	Store.house.save_local()
	await _wait(0.3)
	_expect(fake.revision == 4, "nothing is sent while not syncing")
	sync.start(fake)
	_expect(await _until(func(): return fake.revision == 5), "offline changes are sent on connect")
	_expect(fake.updates[-1].base == 4, "they are sent on top of the revision they are based on")

	# Changes from other headsets while this one was offline replace the house on connect.
	sync.stop()
	plan = fake.plan()
	plan.entities[1].scale = 0.5
	fake.set_plan(plan, OTHER)
	sync.start(fake)
	_expect(await _until(func(): return state.sync_revision == 6), "the house catches up on connect")
	_expect(is_equal_approx(state.entities[1].scale, 0.5), "with the other headset's change")
	await _wait(0.3)
	_expect(fake.revision == 6, "and doesn't send it back")

	# A new headset loads the shared house.
	sync.stop()
	Store.house.use_save_path(FRESH_PATH)
	if FileAccess.file_exists(FRESH_PATH):
		DirAccess.remove_absolute(FRESH_PATH)
	Store.house.load_local()
	state = Store.house.state
	sync.start(fake)
	_expect(await _until(func(): return state.sync_revision == 6), "a new headset loads the shared house")
	_expect(state.rooms.size() == 2&&state.entities.size() == 2&&state.doors.size() == 1, "with all rooms, doors and entities")
	_expect(state.qr_text == "immersive-home", "and the linked QR code to line it up with")
	await _wait(0.3)
	_expect(fake.revision == 6, "loading it doesn't change it")

	# An integration from before revisions gets a copy, like it used to.
	sync.stop()
	fake.legacy = true
	state.entities[0].scale = 1.5
	Store.house.save_local()
	sync.start(fake)
	_expect(await _until(func(): return fake.revision == 7), "an old integration gets the house")
	_expect(fake.updates[-1].base == -1, "without a revision")

	sync.stop()

func _until(condition: Callable, timeout:=3.0) -> bool:
	var end = Time.get_ticks_msec() + timeout * 1000
	while not condition.call():
		if Time.get_ticks_msec() > end:
			return false
		await get_tree().process_frame
	return true

func _frames(count: int):
	for i in count:
		await get_tree().process_frame

func _wait(seconds: float):
	await get_tree().create_timer(seconds).timeout

func _list_backups() -> Array:
	if not DirAccess.dir_exists_absolute(HouseSync.BACKUP_DIR):
		return []
	return Array(DirAccess.get_files_at(HouseSync.BACKUP_DIR))
