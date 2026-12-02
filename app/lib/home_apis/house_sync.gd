extends Node
## Keeps the house in sync with the floor plan the Immersive Home integration stores
## in Home Assistant. That floor plan is the source of truth, so every headset
## connected to the same Home Assistant shows the same rooms, doors and entities.
##
## - On connect the headset subscribes to the floor plan. If Home Assistant has none
##   yet, the headset shares its house. Otherwise the house is replaced by the shared
##   one, unless only this headset changed it since they were last in sync (e.g.
##   while offline), then its changes are sent instead.
## - Changes made on the headset are sent a moment later, as a change on top of the
##   revision the headset last saw. Home Assistant refuses it if another headset
##   changed the floor plan meanwhile; the newer floor plan then replaces the house
##   and the refused changes are kept in a backup file (BACKUP_DIR).
## - Changes from other headsets replace the house as they arrive, once the house
##   isn't being edited.
##
## The floor plan is in the house frame, which every headset places in its own
## tracking space (see floor_plan.gd). A headset that loads the house for the first
## time has to line it up once (QR code or Fix in the Room Setup), from then on its
## spatial anchor keeps it in place.
##
## Without the integration nothing is synced and the house only lives on the headset.
## Integrations from before revisions only get a copy of the house, as they used to.

const FloorPlan = preload ("res://lib/utils/floor_plan.gd")

## Seconds to wait after the house changed before sending it, moving things around
## saves the house many times in a row.
const UPLOAD_DELAY = 2.0
## Seconds between checks whether a floor plan from Home Assistant can replace the
## house, while the house is being edited.
const BUSY_RETRY = 1.0
## Where house changes that were replaced by another headset's are kept.
const BACKUP_DIR = "user://house_backups"

## Emitted when the floor plan from Home Assistant replaced the house.
signal on_applied()

## The adapter syncing, null while not syncing.
var _api: Node = null
var _unsubscribe = null
## Revision of the floor plan in Home Assistant this headset knows of, -1 until it
## arrived on this connection.
var _revision := -1
## The integration predates revisions: it only gets a copy of the house.
var _legacy := false
## canonical() of the floor plan last sent to a legacy integration.
var _legacy_sent := ""
## A floor plan waiting for the house edit to finish: {floor_plan, revision}
var _pending = null
var _uploading := false
var _upload_again := false
## canonical() of the floor plan being sent.
var _uploading_plan := ""
## Saving the house for the sync itself, it doesn't need to be sent.
var _saving := false

var _upload_timer := Timer.new()
var _pending_timer := Timer.new()

func _ready():
	_upload_timer.wait_time = UPLOAD_DELAY
	_upload_timer.one_shot = true
	_upload_timer.timeout.connect(_upload)
	add_child(_upload_timer)

	_pending_timer.wait_time = BUSY_RETRY
	_pending_timer.timeout.connect(_apply_pending)
	add_child(_pending_timer)

	Store.house.on_saved.connect(func():
		if not _saving&&is_syncing():
			_upload_timer.start()
	)

## Starts syncing with [param api], an adapter with subscribe_floor_plan and
## update_floor_plan.
func start(api: Node):
	stop()
	_api = api
	_unsubscribe = api.subscribe_floor_plan(_on_floor_plan)

## Stops syncing, e.g. when the connection is lost. Changes made meanwhile are sent
## on the next start.
func stop():
	if _unsubscribe != null&&is_instance_valid(_api)&&_api.has_connected():
		_unsubscribe.call()

	_unsubscribe = null
	_api = null
	_revision = -1
	_legacy = false
	_pending = null
	_pending_timer.stop()
	_upload_timer.stop()

## Whether the house is being synced right now.
func is_syncing() -> bool:
	return _api != null&&is_instance_valid(_api)&&_revision >= 0

## Whether the house has changes that aren't shared yet.
func has_unshared_changes() -> bool:
	return FloorPlan.canonical(FloorPlan.build(Store.house.state)) != str(Store.house.state.synced_plan)

func _on_floor_plan(data: Dictionary):
	var api = _api

	# The house in the store is replaced when it's loaded.
	if Store.house.is_loaded() == false:
		await Store.house.on_loaded
		if api != _api:
			return

	var first = _revision < 0

	if first&&not data.has("revision"):
		# An integration from before revisions keeps a copy of whatever headset
		# sent last, the headset's house stays the truth.
		_legacy = true
		_revision = 0
		_upload_now()
		return

	if _legacy:
		return

	var revision = int(data.get("revision", 0))
	var plan = data.get("floor_plan")

	if not first&&revision == _revision:
		return

	if !(plan is Dictionary):
		# Nothing shared yet, the first headset with a house shares it.
		_revision = 0
		_upload_now()
		return

	var remote = FloorPlan.canonical(plan)

	# This headset's own change, the event can arrive before the answer to the update.
	if remote == _uploading_plan&&data.get("device_id") == OS.get_unique_id():
		_mark_synced(revision, remote)
		return

	if first:
		var state = Store.house.state
		var local = FloorPlan.canonical(FloorPlan.build(state))

		if local == remote:
			_mark_synced(revision, remote)
			return

		if local != str(state.synced_plan)&&state.rooms.size() > 0:
			# Older app versions only sent a copy of their house, this one is as good.
			# Or only this headset changed the house since they were last in sync.
			if int(plan.get("version", 1)) < FloorPlan.VERSION||int(state.sync_revision) == revision:
				_revision = revision
				_upload_now()
				return

	_apply(plan, revision)

## Replaces the house with [param plan], once it isn't being edited.
func _apply(plan: Dictionary, revision: int):
	if _is_house_busy():
		_pending = {"floor_plan": plan, "revision": revision}
		_pending_timer.start()
		return

	_pending = null
	_pending_timer.stop()
	_upload_timer.stop()

	var state = Store.house.state
	var had_house = state.rooms.size() > 0

	if had_house&&has_unshared_changes():
		var path = _backup()
		EventSystem.notify("Your home was changed on another headset meanwhile and replaced the changes made here. They were saved to %s." % path, EventNotify.Type.WARNING)

	FloorPlan.apply(state, plan)
	_mark_synced(revision, FloorPlan.canonical(FloorPlan.build(state)))

	if App.house != null&&App.house.is_node_ready():
		App.house.update_house()

	if not had_house&&state.rooms.size() > 0:
		EventSystem.notify("Loaded your home from Home Assistant. Line it up once: scan the linked QR code, or use Fix in the Room Setup.")

	on_applied.emit()

func _apply_pending():
	if _pending == null:
		_pending_timer.stop()
		return

	if _is_house_busy():
		return

	var pending = _pending
	_apply(pending.floor_plan, pending.revision)

func _is_house_busy() -> bool:
	var house = App.house

	if house == null||not is_instance_valid(house)||not house.is_node_ready():
		return false

	return house.editing_room != null||house.align_reference.visible||house.doors.is_editing()||house.qr.mode != 0

## The house is in sync with the floor plan at [param revision], [param plan] is its
## canonical().
func _mark_synced(revision: int, plan: String):
	_revision = revision

	var state = Store.house.state
	FloorPlan.fix_house_frame(state)
	state.sync_revision = revision
	state.synced_plan = plan

	_saving = true
	Store.house.save_local()
	_saving = false

func _upload_now():
	_upload_timer.stop()
	_upload()

func _upload():
	if not is_syncing()||_pending != null||Store.house.is_loaded() == false:
		return

	if _uploading:
		_upload_again = true
		return

	var state = Store.house.state

	# From now on the house frame stays where it is, the floor plan is shared in it.
	if not _legacy:
		FloorPlan.fix_house_frame(state)

	var plan = FloorPlan.build(state)
	var json = FloorPlan.canonical(plan)

	if json == (_legacy_sent if _legacy else str(state.synced_plan)):
		return

	# A headset without a room setup has nothing to share yet. A legacy integration
	# can't tell it apart from a headset that deleted its rooms, never wipe it there.
	if plan.rooms.is_empty()&&(_legacy||_revision == 0):
		return

	var api = _api
	_uploading = true
	_uploading_plan = json

	var result = await api.update_floor_plan(plan, -1 if _legacy else _revision)

	_uploading = false
	_uploading_plan = ""

	if api != _api:
		return

	if result.ok:
		if _legacy:
			_legacy_sent = json
		elif result.revision > _revision:
			_mark_synced(result.revision, json)

	# On a conflict the newer floor plan arrives through the subscription.

	if _upload_again:
		_upload_again = false
		_upload()

## Saves the house as it is to BACKUP_DIR, returns the file.
func _backup() -> String:
	DirAccess.make_dir_recursive_absolute(BACKUP_DIR)
	var path = "%s/house_%s.json" % [BACKUP_DIR, Time.get_datetime_string_from_system().replace(":", "-")]

	_saving = true
	Store.house.save_local(path)
	_saving = false

	return path
