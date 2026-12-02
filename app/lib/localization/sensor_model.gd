extends RefCounted
## A sensor the localization can fuse: something placed in the house that tells how
## likely it is that a person stands at a given spot. The particle filter knows
## nothing about sensor types; it multiplies (adds, in log space) what every sensor
## model says about each particle.
##
## To add a sensor type (mmWave, PIR, door contact, ...), extend this and implement
## [method get_entities], [method read] and [method log_likelihood].
##
## Positions are in the house frame of the floor plan (see floor_plan.gd): Vector2(x, z)
## on the floor, heights separately.

const FloorGeometry = preload ("./floor_geometry.gd")

## The placed sensor, e.g. the Bermuda scanner name or the mmWave device id.
var id: String

## Where the sensor is mounted, in the house frame.
var position: Vector3

## Rotation of the sensor (Euler YXZ, like placed entities), for sensors with a field of
## view.
var rotation: Vector3

var geometry: FloorGeometry

## Readings older than this many seconds are ignored.
var max_age := 10.0

## Called once the floor geometry is known, precompute what the likelihood needs here.
func prepare(floor_geometry: FloorGeometry) -> void:
	geometry = floor_geometry

## The Home Assistant entities this sensor reads.
func get_entities() -> Array[String]:
	return []

## Whether readings say nothing about who was sensed (mmWave, PIR). Those need
## data association before they can be applied to one person's filter; BLE readings
## belong to one tracked device and are not anonymous.
func is_anonymous() -> bool:
	return false

## Turns a Home Assistant state of one of [method get_entities] into a reading, or
## null if it doesn't carry one. [param now] is the time in seconds the state arrived.
## A reading is {target: String, time: float, value: Variant}; target is "" for
## anonymous readings, value null means "the sensor does not sense the target".
func read(_entity_id: String, _state: Dictionary, _now: float):
	return null

## Log of how likely [param reading] is if the target stands at [param point]
## (house frame, floor). Only relative values between points matter.
func log_likelihood(_point: Vector2, _reading: Dictionary) -> float:
	return 0.0
