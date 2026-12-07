"""Keeps the latest reading of every sensor and steps one particle filter per tracked
device. Knows nothing about Home Assistant: tracking.py feeds it states and
publishes what step() returns.

Bluetooth scanners (Bermuda) say who is where, roughly. mmWave sensors don't know
who they sense, so their readings are applied like this:
- a sensor that senses nobody: nobody stands in its area, for every tracked device
- a sensor that tracks people as points (LD2450): each point is matched to the
  nearest tracked device that can be there, and pulls it to the point. Points no
  device matches are people without a tracked device, published as anonymous.
"""

from __future__ import annotations

import math
import random

from .geometry import FloorGeometry
from .particle_filter import ParticleFilter
from .sensors import BleSensorModel, Detection, EmptyArea, MmwaveSensor, PresenceSensor, TargetSensor
from .zones import zone_share

# Roughly how long a reading stays the same evidence: Bermuda smooths over a few
# seconds, so a held reading is worth step / READING_CORRELATION of a new one.
READING_CORRELATION = 2.0

# Matching a point to a tracked device: the share of the device's particle weight near
# the point (Gaussian, MATCH_SIGMA meters) has to reach MATCH_SHARE, and the device's
# estimate mustn't be spread wider than MATCH_SPREAD meters. Right after a device is
# heard its particles cover the whole house: it is matched once Bluetooth narrowed it
# down, not to whoever the sensor happens to see.
MATCH_SIGMA = 0.8
MATCH_SHARE = 0.15
MATCH_SPREAD = 1.5

ANONYMOUS = "mmwave"


class Localizer:
    """Building it precomputes the wall grids, which takes a while: do it off the
    event loop."""

    def __init__(
        self,
        plan: dict,
        scanners: list[dict],
        mmwave: list[dict] | None = None,
        *,
        attenuation: float = 3.0,
        particle_count: int = 300,
        seed: int | None = None,
        calibration: dict | None = None,
    ) -> None:
        self.geometry = FloorGeometry(plan)
        # Fitted from spots recorded on the Immersive Home page, see calibration.fit
        calibration = calibration or {}
        scanner_offsets = calibration.get("scanner_offsets") or {}
        extra = {"device_offsets": calibration.get("device_offsets") or {}}
        if calibration.get("wall_loss") is not None:
            extra["wall_loss"] = float(calibration["wall_loss"])
        self.sensors: list[BleSensorModel] = [
            BleSensorModel(s["device_id"], tuple(s["position"]), s["targets"], attenuation=attenuation,
                           offset=float(scanner_offsets.get(s["device_id"], 0.0)), **extra)
            for s in scanners
        ]
        # Where target sensors really are, from spots recorded in front of them, see
        # mmwave_calibration.poses: {sensor id: {position: [x, z], facing, mirrored}}
        mmwave_poses = calibration.get("mmwave_poses") or {}
        self.mmwave: list[MmwaveSensor] = []
        for sensor in mmwave or []:
            if sensor["kind"] == "presence":
                self.mmwave.append(PresenceSensor(sensor["device_id"], tuple(sensor["position"]), sensor["facing"], sensor["entities"]))
            elif sensor["kind"] == "targets":
                position, facing, mirrored = tuple(sensor["position"]), sensor["facing"], False
                pose = mmwave_poses.get(sensor["device_id"])
                if pose:
                    # The fit is on the floor, the card still tells the height.
                    position = (float(pose["position"][0]), position[1], float(pose["position"][1]))
                    facing = tuple(float(v) for v in pose["facing"])
                    mirrored = bool(pose.get("mirrored"))
                self.mmwave.append(TargetSensor(sensor["device_id"], position, facing, sensor["entities"], mirrored))

        # Sensor id -> name, for the debug view
        self.sensor_names = {s["device_id"]: s.get("name") or s["device_id"] for s in [*scanners, *(mmwave or [])]}
        # target -> the point an mmWave sensor saw it at, in the last step
        self._matched: dict[str, tuple] = {}

        self.target_names: dict[str, str] = {}
        for scanner in scanners:
            self.target_names.update(scanner.get("target_names") or {})

        self.particle_count = particle_count
        self.rng = random.Random(seed)
        self.filters: dict[str, ParticleFilter] = {}

        # (sensor index, target) -> value, None: the scanner doesn't hear the target
        self._readings: dict[tuple[int, str], float | None] = {}
        self._entity_sensors: dict[str, int] = {}
        self._entity_mmwave: dict[str, MmwaveSensor] = {}
        self._detection = Detection()

        if not self.geometry.rooms:
            self.sensors = []
            self.mmwave = []
        for index, sensor in enumerate(self.sensors):
            sensor.prepare(self.geometry)
            for entity_id in sensor.entities():
                self._entity_sensors[entity_id] = index
        for sensor in self.mmwave:
            sensor.prepare(self.geometry)
            for entity_id in sensor.entities():
                self._entity_mmwave[entity_id] = sensor

    def entities(self) -> list[str]:
        """The entities whose states feed the localization."""
        return list(self._entity_sensors) + list(self._entity_mmwave)

    def set_state(self, entity_id: str, state: str | None, attributes: dict | None = None) -> None:
        """Takes the new state of one of entities(). None (removed) or unavailable
        forgets the reading."""
        mmwave = self._entity_mmwave.get(entity_id)
        if mmwave is not None:
            mmwave.set_state(entity_id, state, attributes)
            return

        index = self._entity_sensors.get(entity_id)
        if index is None:
            return
        sensor = self.sensors[index]
        reading = sensor.read(entity_id, state) if state is not None else None
        if reading is None:
            for key in [key for key in self._readings if key[0] == index and sensor.targets.get(key[1]) == entity_id]:
                del self._readings[key]
            return
        target, value = reading
        self._readings[(index, target)] = value

    def step(self, delta: float) -> dict[str, dict]:
        """Runs one filter step for every target, `delta` seconds after the last.

        Returns {target: {name, kind, position: [x, z], radius, room, rooms: {name: p}}}
        for the tracked devices at least one scanner hears (kind "ble"; one none hears
        is lost and starts over from the whole house when it is heard again), and the
        people mmWave sensors see that no tracked device matches (kind "mmwave", target
        "mmwave:<sensor>:<n>", name "").

        Takes a few tens of milliseconds, run it off the event loop. set_state may run
        meanwhile: the readings are copied first (atomic under the GIL).
        """
        readings_now = list(self._readings.items())

        by_target: dict[str, list] = {}
        for (index, target), value in readings_now:
            by_target.setdefault(target, []).append((self.sensors[index], value))

        # Evidence every tracked device gets: nobody is where an empty sensor looks.
        empty = [(EmptyArea(sensor), None) for sensor in self.mmwave if sensor.is_empty()]
        seen = [(sensor, point) for sensor in self.mmwave for point in sensor.detections()]

        scale = min(max(delta / READING_CORRELATION, 0.0), 1.0)
        tracked: dict[str, ParticleFilter] = {}
        for target, readings in by_target.items():
            if all(value is None for _, value in readings):
                self.filters.pop(target, None)
                continue

            particle_filter = self.filters.get(target)
            if particle_filter is None:
                particle_filter = ParticleFilter(
                    self.geometry, particle_count=self.particle_count, rng=random.Random(self.rng.random())
                )
                self.filters[target] = particle_filter

            particle_filter.predict(delta)
            tracked[target] = particle_filter

        for target in [t for t in self.filters if t not in tracked]:
            del self.filters[target]

        matched = self._match(seen, tracked)
        self._matched = matched

        estimates = {}
        for target, particle_filter in tracked.items():
            evidence = list(by_target[target]) + empty
            if target in matched:
                evidence.append((self._detection, matched[target]))
            particle_filter.update(evidence, scale)
            estimates[target] = _format(particle_filter.estimate(), self.target_names.get(target, target), "ble")

        # People the sensors see that no tracked device matches
        unmatched = [entry for entry in seen if entry[1] not in matched.values()]
        counts: dict[str, int] = {}
        for sensor, point in unmatched:
            counts[sensor.id] = counts.get(sensor.id, 0) + 1
            room = self.geometry.room_at(point)
            name = self.geometry.rooms[room]["name"] if room != -1 else ""
            estimates[f"{ANONYMOUS}:{sensor.id}:{counts[sensor.id]}"] = _format(
                {"position": point, "radius": Detection.SIGMA, "room": name, "rooms": {name: 1.0} if name else {}},
                "",
                ANONYMOUS,
            )

        return estimates

    def zone_shares(self, zones: list[dict]) -> dict[str, dict[str, float]]:
        """{tracked device: {zone id: share of its particles in the zone}} of the devices
        followed right now, `zones` as in zones.ZonePresence. Run it right after step(),
        in the same thread."""
        polygons = [(zone["id"], [tuple(p) for p in zone["polygon"]]) for zone in zones]
        return {
            target: {
                zone_id: zone_share(particle_filter.positions, particle_filter.log_weights, polygon)
                for zone_id, polygon in polygons
            }
            for target, particle_filter in self.filters.items()
        }

    def sensing_rooms(self) -> set[str]:
        """The names of the rooms a presence sensor senses someone in: the room a little
        in front of it (cards on a wall sit on the wall line), below it on the ceiling."""
        rooms = set()
        for sensor in self.mmwave:
            if not isinstance(sensor, PresenceSensor) or not _senses(sensor):
                continue
            fx, fz = sensor.facing or (0.0, 0.0)
            index = self.geometry.room_at((sensor.position[0] + fx * 0.3, sensor.position[2] + fz * 0.3))
            if index != -1:
                rooms.add(self.geometry.rooms[index]["name"])
        return rooms

    def debug(self, particles: int = 60) -> dict:
        """What the localization works with right now, for the debug view. Run it right
        after step(), in the same thread.

        {scanners: [{id, name, position: [x, y, z], readings: {target: meters or None}}],
         mmwave: [{id, name, kind, position, facing: [x, z] or None, reach, half_angle,
                   state: "empty" | "sensing" | "unknown", detections: [[x, z]]}],
         targets: {target: {name, particles: [[x, z]], matched: [x, z] or None}}}
        """
        readings: dict[int, dict[str, float | None]] = {}
        for (index, target), value in list(self._readings.items()):
            readings.setdefault(index, {})[target] = None if value is None else round(value, 2)

        def point(values) -> list[float]:
            return [round(float(v), 2) for v in values]

        mmwave = []
        for sensor in self.mmwave:
            detections = sensor.detections()
            mmwave.append({
                "id": sensor.id,
                "name": self.sensor_names.get(sensor.id, sensor.id),
                "kind": "targets" if isinstance(sensor, TargetSensor) else "presence",
                "position": point(sensor.position),
                "facing": point(sensor.facing) if sensor.facing else None,
                "reach": sensor.CEILING_REACH if sensor.facing is None else sensor.REACH,
                "half_angle": sensor.HALF_ANGLE,
                "state": "empty" if sensor.is_empty() else "sensing" if detections or _senses(sensor) else "unknown",
                "detections": [point(p) for p in detections],
            })

        targets = {}
        for target, particle_filter in list(self.filters.items()):
            step = max(1, len(particle_filter.positions) // particles)
            matched = self._matched.get(target)
            targets[target] = {
                "name": self.target_names.get(target, target),
                "particles": [point(p) for p in particle_filter.positions[::step]],
                "matched": point(matched) if matched else None,
            }

        return {
            "scanners": [
                {
                    "id": sensor.id,
                    "name": self.sensor_names.get(sensor.id, sensor.id),
                    "position": point(sensor.position),
                    "readings": readings.get(index, {}),
                }
                for index, sensor in enumerate(self.sensors)
            ],
            "mmwave": mmwave,
            "targets": targets,
        }

    def _match(self, seen: list, tracked: dict[str, ParticleFilter]) -> dict[str, tuple]:
        """Matches the points the sensors see to tracked devices, best first, each
        device and each point once: {target: point}."""
        if not seen:
            return {}

        pairs = []
        for target, particle_filter in tracked.items():
            if particle_filter.mean()[1] > MATCH_SPREAD:
                continue
            weights = [math.exp(w) for w in particle_filter.log_weights]
            for _, point in seen:
                share = sum(
                    w * math.exp(-0.5 * ((p[0] - point[0]) ** 2 + (p[1] - point[1]) ** 2) / MATCH_SIGMA**2)
                    for w, p in zip(weights, particle_filter.positions)
                )
                if share >= MATCH_SHARE:
                    pairs.append((-share, target, point))
        pairs.sort(key=lambda pair: pair[0])

        matched: dict[str, tuple] = {}
        used = set()
        for _, target, point in pairs:
            if target in matched or point in used:
                continue
            matched[target] = point
            used.add(point)
        return matched


def _senses(sensor: MmwaveSensor) -> bool:
    """Whether a presence sensor reports someone."""
    return isinstance(sensor, PresenceSensor) and any(sensor._states.values())


def _format(estimate: dict, name: str, kind: str) -> dict:
    """JSON friendly and rounded: centimeters are noise anyway."""
    x, z = estimate["position"]
    return {
        "name": name,
        "kind": kind,
        "position": [round(x, 2), round(z, 2)],
        "radius": round(estimate["radius"], 2),
        "room": estimate["room"],
        "rooms": {room: round(p, 2) for room, p in estimate["rooms"].items() if p >= 0.01},
    }
