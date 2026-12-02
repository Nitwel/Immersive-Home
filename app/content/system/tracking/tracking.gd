extends Node3D
## Tracks phones and watches (Bermuda BLE, see lib/localization) for the whole app.
## A child of the house (house.gd), so it works in Store.house's coordinates.
##
## Two views show the estimates:
## - the Map View's dollhouse (miniature.gd), through [signal estimate_updated]
## - life size in the room around you, when the "Tracked Devices" setting is on: a dot
##   at chest height, seen through the walls, with a disc on the floor and the name
##
## Tracking starts the first time one of them needs it and then keeps running, so the
## dots are in place the next time. It is set up anew when the house changes.

const Localizer = preload ("res://lib/localization/localizer.gd")
const FloorPlan = preload ("res://lib/utils/floor_plan.gd")
const TrackedMarkers = preload ("./tracked_markers.gd")

## [param estimate] as in ParticleFilter.estimate(), in the floor plan's house frame.
signal estimate_updated(target: String, target_name: String, estimate: Dictionary)
## The house changed and tracking starts over: forget the shown devices.
signal reset()

## Seconds to wait after the house changed before setting up again: entities are saved
## on every move.
const SETUP_DELAY = 2.0

var localizer: Localizer = null
## The life-size markers in the room
var markers := TrackedMarkers.new()

var _house_key = null
var _setup_pending := false

func _ready():
	markers.dot_size = 0.12
	markers.dot_height = 1.3
	markers.min_radius = 0.3
	markers.xray = true
	markers.label_offset = 40
	add_child(markers)

	R.effect(func(_arg):
		var on = Store.settings.state.show_tracked_devices
		markers.set_visibility(on)
		if on:
			start.call_deferred()
	)

	R.effect(func(_arg):
		var key = hash(str(Store.house.state.rooms) + str(Store.house.state.doors) + str(Store.house.state.entities))
		if key != _house_key:
			_house_key = key
			if localizer != null:
				_schedule_setup.call_deferred()
	)

## Starts tracking unless it runs already. Called by the Map View and the setting.
func start():
	if localizer != null:
		return

	localizer = Localizer.new()
	add_child(localizer)
	localizer.estimate_updated.connect(_on_estimate)
	_setup()

func _schedule_setup():
	if _setup_pending:
		return
	_setup_pending = true
	await get_tree().create_timer(SETUP_DELAY).timeout
	_setup_pending = false
	_setup()

func _setup():
	if not HomeApi.has_connected():
		await HomeApi.on_connect
	if not Store.house.is_loaded():
		await Store.house.on_loaded

	markers.clear()
	reset.emit()

	var count = await localizer.setup_from_house()
	if count == 0:
		print("Tracking: no Bermuda scanners placed, nothing to track")

func _on_estimate(target: String, estimate: Dictionary):
	var target_name = localizer.target_names.get(target, target)
	markers.update_estimate(target, target_name, estimate, FloorPlan.get_house_frame(Store.house.state))
	estimate_updated.emit(target, target_name, estimate)
