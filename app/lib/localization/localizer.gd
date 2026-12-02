extends Node
## Connects the localization to Home Assistant: watches the entities of every sensor
## model, keeps their latest readings and steps one particle filter per tracked
## target a few times per second.
##
## Usage, with the scanners found among the placed devices (scanner_discovery.gd):
##   var localizer = Localizer.new()
##   add_child(localizer)
##   await localizer.setup_from_house()
##
## or with sensors set up by hand:
##   localizer.setup(FloorPlan.build(Store.house.state), [
##       BleSensorModel.new("kitchen_proxy", Vector3(1.2, 2.1, -3.0), {
##           "nils_phone": "sensor.nils_phone_distance_to_kitchen_proxy",
##       }),
##       ...
##   ])
##   localizer.estimate_updated.connect(func(target, estimate): ...)
##
## Anonymous sensors (mmWave, PIR) need data association first: deciding which
## target a reading belongs to. Until then their readings are ignored here.

const FloorGeometry = preload ("./floor_geometry.gd")
const SensorModel = preload ("./sensor_model.gd")
const ParticleFilter = preload ("./particle_filter.gd")
const ScannerDiscovery = preload ("./scanner_discovery.gd")
const FloorPlan = preload ("res://lib/utils/floor_plan.gd")

## [param estimate] as in ParticleFilter.estimate(), positions in the house frame.
signal estimate_updated(target: String, estimate: Dictionary)

## What setup_from_house() found, see ScannerDiscovery.discover().
var scanners: Array = []

## Tracked device id -> its name, for showing estimates.
var target_names := {}

## Seconds between filter steps.
var step_interval := 0.5

## Roughly how long a reading stays the same evidence: Bermuda smooths over a few
## seconds, so a held reading is worth step_interval / reading_correlation of a new one.
var reading_correlation := 2.0

var geometry: FloorGeometry
var sensors: Array = []
var filters := {}

## Latest reading per sensor and target: {sensor_index: {target: reading}}
var _readings := {}
var _unwatch: Array[Callable] = []
var _elapsed := 0.0
var _generation := 0

## Sets up with the Bermuda scanners placed in the house. Call it again when the house
## or the devices change. Returns the number of scanners found, -1 if a newer setup
## started meanwhile.
func setup_from_house() -> int:
	var plan = FloorPlan.build(Store.house.state)
	var devices = await HomeApi.get_devices()

	var found = ScannerDiscovery.discover(plan, devices)
	if !await setup(plan, ScannerDiscovery.create_sensors(found)):
		return -1

	scanners = found
	target_names = {}
	for scanner in scanners:
		target_names.merge(scanner.target_names)

	return scanners.size()

## Sets up with [param sensor_models] in the house of [param floor_plan]. Returns false
## if a newer setup started meanwhile, that one wins.
func setup(floor_plan: Dictionary, sensor_models: Array) -> bool:
	_generation += 1
	var generation = _generation
	var new_geometry = FloorGeometry.from_floor_plan(floor_plan)

	# The sensors precompute their wall grids, which takes a while on the headset:
	# done on a worker thread so opening the Map View doesn't stall. Nothing else uses
	# the new geometry and sensors until it's done.
	var task = WorkerThreadPool.add_task(func():
		for sensor in sensor_models:
			sensor.prepare(new_geometry)
	)
	while is_inside_tree()&&!WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)

	if generation != _generation:
		return false

	_stop_watching()

	geometry = new_geometry
	sensors = sensor_models
	filters = {}
	_readings = {}

	var watched = []
	for index in range(sensors.size()):
		var sensor: SensorModel = sensors[index]
		_readings[index] = {}

		for entity_id in sensor.get_entities():
			if HomeApi.has_connected():
				watched.append([index, entity_id])
				_unwatch.append(HomeApi.watch_state(entity_id, func(state):
					_on_state(index, entity_id, state)
				))

	# Watches only report changes: start from the current states.
	for entry in watched:
		var state = await HomeApi.get_state(entry[1])
		if generation != _generation:
			return false
		_on_state(entry[0], entry[1], state)

	return true

## Feeds a state by hand, as the HomeApi watches do (tests, recorded history).
func push_state(sensor: SensorModel, entity_id: String, state: Dictionary):
	_on_state(sensors.find(sensor), entity_id, state)

## Runs one filter step for every target, [param delta] seconds after the last.
func step(delta: float):
	var now = _now()
	var targets := {}

	for index in _readings:
		for target in _readings[index]:
			var reading = _readings[index][target]
			if now - reading.time > sensors[index].max_age:
				continue

			if !targets.has(target):
				targets[target] = []
			targets[target].append({"sensor": sensors[index], "reading": reading})

	for target in targets:
		if !filters.has(target):
			filters[target] = ParticleFilter.new(geometry)

		var particle_filter: ParticleFilter = filters[target]
		particle_filter.predict(delta)
		particle_filter.update(targets[target], clampf(delta / reading_correlation, 0.0, 1.0))
		estimate_updated.emit(target, particle_filter.estimate())

func _process(delta):
	if geometry == null:
		return

	_elapsed += delta
	if _elapsed >= step_interval:
		step(_elapsed)
		_elapsed = 0.0

func _on_state(index: int, entity_id: String, state):
	if index == -1||!(state is Dictionary):
		return

	var sensor: SensorModel = sensors[index]
	if sensor.is_anonymous():
		return

	var reading = sensor.read(entity_id, state, _now())
	if reading != null:
		_readings[index][reading.target] = reading

func _stop_watching():
	for unwatch in _unwatch:
		if unwatch.is_valid():
			unwatch.call()
	_unwatch.clear()

func _exit_tree():
	_stop_watching()

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0
