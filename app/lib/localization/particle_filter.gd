extends RefCounted
## Tracks where one person (one tracked device) is, as a cloud of particles: guesses
## of their position on the floor, weighted by how well they explain the readings.
##
## Each step:
##   predict: every particle walks a bit at random; walls stop it, doors don't
##   update:  every sensor model weights every particle by how likely its readings are
##   resample when few particles carry most of the weight, and drop a few random
##            ones in, so the filter recovers when the person shows up somewhere else
##
## The estimate is the weighted mean, the spread around it and the weight per room.

const FloorGeometry = preload ("./floor_geometry.gd")
const SensorModel = preload ("./sensor_model.gd")

var particle_count := 400

## How fast people walk around, in m/s. Larger follows faster but jitters more.
var walking_speed := 0.8

## Share of particles replaced by random ones on each resample.
var random_share := 0.02

var geometry: FloorGeometry
var positions := PackedVector2Array()
var log_weights := PackedFloat64Array()

var rng := RandomNumberGenerator.new()

func _init(floor_geometry: FloorGeometry, seed_value := -1):
	geometry = floor_geometry

	if seed_value >= 0:
		rng.seed = seed_value

	reset()

## Spreads the particles over the whole house.
func reset():
	positions.resize(particle_count)
	log_weights.resize(particle_count)

	for i in range(particle_count):
		positions[i] = geometry.random_point(rng)
		log_weights[i] = 0.0

## Moves the particles for [param delta] seconds.
func predict(delta: float):
	var step = walking_speed * sqrt(maxf(delta, 0.0))

	for i in range(particle_count):
		var from = positions[i]
		var to = from + Vector2(rng.randfn(0.0, step), rng.randfn(0.0, step))

		if geometry.can_move(from, to):
			positions[i] = to

## Weights the particles with [param readings]: [{sensor: SensorModel, reading: Dictionary}].
## [param scale] (0..1) weakens readings that were already applied in earlier steps:
## Home Assistant only reports changes, so the latest reading of each sensor is
## applied on every step, and at full strength the same evidence would pile up.
func update(readings: Array, scale := 1.0):
	if readings.is_empty():
		return

	for i in range(particle_count):
		var point = positions[i]
		var log_likelihood := 0.0

		for entry in readings:
			log_likelihood += entry.sensor.log_likelihood(point, entry.reading)

		log_weights[i] += log_likelihood * scale

	_normalize()

	if effective_sample_size() < particle_count / 2.0:
		_resample()

## How many particles really count, from 1 (one carries everything) to particle_count.
func effective_sample_size() -> float:
	var sum_squares := 0.0
	for log_weight in log_weights:
		var weight = exp(log_weight)
		sum_squares += weight * weight
	return 1.0 / maxf(sum_squares, 1e-300)

## {position: Vector2, radius: float, rooms: {name: probability}, room: String}
## radius is the weighted standard deviation of the particles in meters; room the most
## likely one ("" if most weight is outside all rooms, e.g. in a door opening).
func estimate() -> Dictionary:
	var mean := Vector2()
	var room_weights := {}

	for i in range(particle_count):
		var weight = exp(log_weights[i])
		mean += positions[i] * weight

		var room = geometry.room_at(positions[i])
		var room_name = geometry.rooms[room].name if room != -1 else ""
		room_weights[room_name] = room_weights.get(room_name, 0.0) + weight

	var variance := 0.0
	for i in range(particle_count):
		variance += exp(log_weights[i]) * positions[i].distance_squared_to(mean)

	var best := ""
	var best_weight := -1.0
	for room_name in room_weights:
		if room_weights[room_name] > best_weight:
			best = room_name
			best_weight = room_weights[room_name]

	return {
		"position": mean,
		"radius": sqrt(variance),
		"rooms": room_weights,
		"room": best,
	}

## Shifts the log weights so the weights sum to 1.
func _normalize():
	var max_log := -INF
	for log_weight in log_weights:
		max_log = maxf(max_log, log_weight)

	var sum := 0.0
	for log_weight in log_weights:
		sum += exp(log_weight - max_log)

	var shift = max_log + log(sum)
	for i in range(particle_count):
		log_weights[i] -= shift

## Systematic resampling: draws particles in proportion to their weight.
func _resample():
	var resampled := PackedVector2Array()
	resampled.resize(particle_count)

	var step = 1.0 / particle_count
	var target = rng.randf() * step
	var cumulative = exp(log_weights[0])
	var source := 0

	for i in range(particle_count):
		while target > cumulative&&source < particle_count - 1:
			source += 1
			cumulative += exp(log_weights[source])

		resampled[i] = positions[source]
		target += step

	for i in range(particle_count):
		positions[i] = geometry.random_point(rng) if rng.randf() < random_share else resampled[i]
		log_weights[i] = -log(float(particle_count))
