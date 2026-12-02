extends Node3D
## Shows where the tracked phones and watches (Bermuda BLE) are, and people mmWave
## sensors see who carry none. Home Assistant locates them (the integration's
## tracking.py), the headset only shows what it sends.
## A child of the house (house.gd), so it works in Store.house's coordinates.
##
## Two views show the positions:
## - the Map View's dollhouse (miniature.gd), through [signal estimate_updated]
## - life size in the room around you, when the "Tracked Devices" setting is on: a dot
##   at chest height, seen through the walls, with a disc on the floor and the name
##
## Subscribed the first time one of them needs it, and again after reconnecting.

const FloorPlan = preload ("res://lib/utils/floor_plan.gd")
const TrackedMarkers = preload ("./tracked_markers.gd")

## [param estimate] is {position: Vector2, radius, room, rooms}, in the floor plan's
## house frame.
signal estimate_updated(target: String, target_name: String, estimate: Dictionary)
## A device is no longer heard by any scanner.
signal estimate_removed(target: String)
## The connection is gone: forget the shown devices.
signal reset()

## The life-size markers in the room
var markers := TrackedMarkers.new()

var _started := false
var _unsubscribe = null
## Devices currently shown
var _targets := {}

func _ready():
	markers.dot_size = 0.12
	markers.dot_height = 1.3
	markers.min_radius = 0.3
	markers.xray = true
	markers.label_offset = 40
	add_child(markers)

	HomeApi.on_integration_ready.connect(_subscribe)
	HomeApi.on_disconnect.connect(_disconnected)

	R.effect(func(_arg):
		var on = Store.settings.state.show_tracked_devices
		markers.set_visibility(on)
		if on:
			start.call_deferred()
	)

## Starts showing the tracked devices unless it does already. Called by the Map View
## and the setting.
func start():
	if _started:
		return
	_started = true
	_subscribe()

func _subscribe():
	if not _started or _unsubscribe != null or not HomeApi.has_integration():
		return
	_unsubscribe = HomeApi.subscribe_tracking(_on_tracking)

func _disconnected():
	_unsubscribe = null
	for target in _targets:
		estimate_removed.emit(target)
	_targets = {}
	markers.clear()
	reset.emit()

func _exit_tree():
	if _unsubscribe is Callable and _unsubscribe.is_valid():
		_unsubscribe.call()
	_unsubscribe = null

## {targets: {device id: {name, position: [x, z], radius, room, rooms}}, updated_at}
func _on_tracking(data: Dictionary):
	var targets = data.get("targets")
	if not (targets is Dictionary):
		targets = {}

	var frame = FloorPlan.get_house_frame(Store.house.state)
	var shown := {}
	for target in targets:
		var entry = targets[target]
		var estimate = _estimate(entry)
		if estimate == null:
			continue
		var target_name = str(entry.get("name", ""))
		if target_name == "":
			target_name = "Someone" if estimate.kind == TrackedMarkers.ANONYMOUS else target
		markers.update_estimate(target, target_name, estimate, frame)
		estimate_updated.emit(target, target_name, estimate)
		shown[target] = true

	for target in _targets:
		if not shown.has(target):
			markers.remove(target)
			estimate_removed.emit(target)

	_targets = shown

## One device's entry as TrackedMarkers takes it, null if it is malformed.
static func _estimate(entry) -> Variant:
	if not (entry is Dictionary):
		return null
	var position = entry.get("position")
	if not (position is Array) or position.size() != 2:
		return null
	var rooms = entry.get("rooms")
	return {
		"position": Vector2(float(position[0]), float(position[1])),
		"radius": float(entry.get("radius", 1.0)),
		"room": str(entry.get("room", "")),
		"rooms": rooms if rooms is Dictionary else {},
		# "ble": a tracked device, "mmwave": someone an mmWave sensor sees, see TrackedMarkers
		"kind": str(entry.get("kind", "ble")),
	}
