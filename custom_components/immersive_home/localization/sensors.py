"""Sensors the localization can fuse.

A sensor model tells how likely it is that a person stands at a given spot, given
what the sensor reads. The particle filter knows nothing about sensor types: it adds
up the log likelihoods of all sensors for each particle. To add a sensor type
(mmWave, PIR, door contact, ...) subclass SensorModel.

Positions are in the floor plan's house frame: (x, y, z), y up, floor at 0.
"""

from __future__ import annotations

import math

from .geometry import FloorGeometry, Point


class SensorModel:
    """A sensor placed in the house."""

    def __init__(self, sensor_id: str, position: tuple[float, float, float]) -> None:
        self.id = sensor_id
        self.position = position
        self.geometry: FloorGeometry | None = None

    def prepare(self, geometry: FloorGeometry) -> None:
        """Called once the floor geometry is known, precompute what the likelihood needs."""
        self.geometry = geometry

    def entities(self) -> list[str]:
        """The Home Assistant entities this sensor reads."""
        return []

    def is_anonymous(self) -> bool:
        """Whether readings say nothing about who was sensed (mmWave, PIR): those need
        data association before they can be applied to one person."""
        return False

    def read(self, entity_id: str, state: str) -> tuple[str, float | None] | None:
        """Turns a state of one of entities() into (target, value), or None if it
        carries no reading. A value of None means "does not sense the target"."""
        return None

    def log_likelihood(self, point: Point, value: float | None) -> float:
        """Log of how likely `value` is if the target stands at `point`. Only relative
        values between points matter."""
        return 0.0


class BleSensorModel(SensorModel):
    """A Bermuda BLE scanner (ESPHome proxy, Shelly, ...) placed in the house.

    Bermuda turns the RSSI a scanner hears into a distance with the log-distance path
    loss model: distance = 10 ^ ((ref_power - rssi) / (10 * attenuation)). Its
    "Distance to <scanner>" sensors are turned back into signal strength and compared
    with what a device at each particle would give, in dB, where RSSI noise is roughly
    Gaussian. Unlike Bermuda, the walls in between are known and add their loss.

    ref_power cancels out, only differences in dB matter. `attenuation` must be the
    one Bermuda is configured with, it undoes Bermuda's conversion.
    """

    def __init__(
        self,
        scanner_id: str,
        position: tuple[float, float, float],
        targets: dict[str, str],
        *,
        attenuation: float = 3.0,
        wall_loss: float = 5.0,
        sigma: float = 6.0,
        offset: float = 0.0,
        max_distance: float = 20.0,
        carry_height: float = 1.0,
        device_offsets: dict[str, float] | None = None,
    ) -> None:
        super().__init__(scanner_id, position)
        # Tracked device -> how many dB louder it is than the model expects (its
        # reference power is off), from the calibration (calibration.py)
        self.device_offsets = dict(device_offsets or {})
        # Tracked device -> its Bermuda "Distance to <this scanner>" entity
        self.targets = dict(targets)
        self.attenuation = attenuation
        # Extra loss per wall in dB, interior walls are typically 3-10 dB
        self.wall_loss = wall_loss
        # Standard deviation of the RSSI noise in dB, after Bermuda's smoothing
        self.sigma = sigma
        # Fixed offset of this scanner in dB (antenna, enclosure)
        self.offset = offset
        # Bermuda's max radius: beyond it a scanner reports the device as unknown
        self.max_distance = max_distance
        # Height at which tracked devices are carried (phone in a pocket, watch)
        self.carry_height = carry_height
        self._entity_targets = {entity: target for target, entity in self.targets.items()}
        self._walls: list[int] = []

    def prepare(self, geometry: FloorGeometry) -> None:
        super().prepare(geometry)
        self._walls = geometry.wall_grid((self.position[0], self.position[2]))

    def entities(self) -> list[str]:
        return list(self.targets.values())

    def read(self, entity_id: str, state: str) -> tuple[str, float | None] | None:
        target = self._entity_targets.get(entity_id)
        if target is None or state == "unavailable":
            return None
        try:
            distance = float(state)
        except (TypeError, ValueError):
            # Bermuda reports unknown once the scanner lost the device.
            distance = None
        if distance is not None and not math.isfinite(distance):
            distance = None
        offset = self.device_offsets.get(target)
        if distance is not None and offset:
            # As a device without the offset would be heard
            distance *= 10 ** (offset / (10.0 * self.attenuation))
        return (target, distance)

    def log_likelihood(self, point: Point, value: float | None) -> float:
        predicted = self.predict_db(point)

        if value is None:
            # Not heard: likely if the predicted signal is below what Bermuda still reports.
            threshold = self._distance_to_db(self.max_distance)
            return _log_normal_cdf((threshold - predicted) / self.sigma)

        residual = (self._distance_to_db(value) - predicted) / self.sigma
        return -0.5 * residual * residual

    def predict_db(self, point: Point) -> float:
        """Signal strength in dB (relative to ref_power) a device at `point` would give."""
        height = self.position[1] - self.carry_height
        dx = point[0] - self.position[0]
        dz = point[1] - self.position[2]
        distance = math.sqrt(dx * dx + dz * dz + height * height)
        walls = self.geometry.grid_value(self._walls, point)
        return self._distance_to_db(distance) - walls * self.wall_loss + self.offset

    def _distance_to_db(self, distance: float) -> float:
        return -10.0 * self.attenuation * math.log10(max(distance, 0.1))


class MmwaveSensor(SensorModel):
    """An mmWave sensor placed in the house. It senses people in a cone in front of it
    (or in a circle below it, on the ceiling), up to `reach` meters and not through
    walls. It doesn't know who it senses: it is anonymous.
    """

    # Half the opening of the cone, degrees: the HLK-LD24xx sensors see ±60°.
    HALF_ANGLE = 60.0
    REACH = 5.0
    # Ceiling-mounted: radius of the circle it covers on the floor
    CEILING_REACH = 3.0

    def __init__(self, sensor_id: str, position, facing: tuple[float, float] | None) -> None:
        super().__init__(sensor_id, position)
        self.facing = facing
        self._walls: list[int] = []
        self._cos = math.cos(math.radians(self.HALF_ANGLE))

    def prepare(self, geometry: FloorGeometry) -> None:
        super().prepare(geometry)
        self._walls = geometry.wall_grid((self.position[0], self.position[2]))

    def is_anonymous(self) -> bool:
        return True

    def covers(self, point: Point) -> bool:
        """Whether the sensor would sense a person at `point`."""
        dx = point[0] - self.position[0]
        dz = point[1] - self.position[2]
        distance = math.hypot(dx, dz)

        if self.facing is None:
            if distance > self.CEILING_REACH:
                return False
        else:
            if distance > self.REACH:
                return False
            if distance > 0.2 and (dx * self.facing[0] + dz * self.facing[1]) / distance < self._cos:
                return False

        return self.geometry.grid_value(self._walls, point) == 0

    def is_empty(self) -> bool:
        """Whether the sensor works and senses nobody."""
        return False

    def detections(self) -> list[Point]:
        """Where the sensor sees people, on the floor in the house frame."""
        return []


class PresenceSensor(MmwaveSensor):
    """Only tells whether someone is in its area (HLK-LD2410, Aqara FP1, ...): a
    binary_sensor of device class presence or occupancy."""

    def __init__(self, sensor_id: str, position, facing, entities: list[str]) -> None:
        super().__init__(sensor_id, position, facing)
        self._states: dict[str, bool | None] = {entity: None for entity in entities}

    def entities(self) -> list[str]:
        return list(self._states)

    def set_state(self, entity_id: str, state: str | None, attributes: dict | None = None) -> None:
        if entity_id in self._states:
            self._states[entity_id] = {"on": True, "off": False}.get(state)

    def is_empty(self) -> bool:
        known = [s for s in self._states.values() if s is not None]
        return bool(known) and not any(known)


class TargetSensor(MmwaveSensor):
    """Tracks people as points in front of it (HLK-LD2450 in ESPHome): per target an
    x (sideways) and a y (straight out) sensor, 0/0 while it tracks nobody there.

    The sign of x isn't settled across firmwares: positive x is taken as to the
    sensor's right, looking out of it. X_TO_RIGHT flips it; `mirrored` flips it for
    one sensor, as its calibration found (mmwave_calibration.py).
    """

    REACH = 6.0
    X_TO_RIGHT = True
    UNITS = {"mm": 0.001, "cm": 0.01, "m": 1.0}

    def __init__(self, sensor_id: str, position, facing, targets: dict[int, tuple[str, str]],
                 mirrored: bool = False) -> None:
        super().__init__(sensor_id, position, facing)
        self.x_to_right = self.X_TO_RIGHT != mirrored
        self._axes: dict[str, tuple[int, str]] = {}
        for number, (x_entity, y_entity) in targets.items():
            self._axes[x_entity] = (number, "x")
            self._axes[y_entity] = (number, "y")
        # target number -> {"x": meters, "y": meters}
        self._values: dict[int, dict[str, float | None]] = {n: {"x": None, "y": None} for n in targets}

    def entities(self) -> list[str]:
        return list(self._axes)

    def set_state(self, entity_id: str, state: str | None, attributes: dict | None = None) -> None:
        axis = self._axes.get(entity_id)
        if axis is None:
            return
        number, name = axis
        try:
            value = float(state)
        except (TypeError, ValueError):
            value = None
        if value is not None and not math.isfinite(value):
            value = None
        if value is not None:
            unit = str((attributes or {}).get("unit_of_measurement") or "mm")
            value *= self.UNITS.get(unit, 0.001)
        self._values[number][name] = value

    def _tracked(self) -> list[tuple[float, float]] | None:
        """(x, y) in meters of the targets it tracks, None while it reports nothing."""
        if self.facing is None:
            # The coordinates are relative to the sensor's front, it has to hang on a wall.
            return None
        known = [v for v in self._values.values() if v["x"] is not None and v["y"] is not None]
        if not known:
            return None
        return [(v["x"], v["y"]) for v in known if abs(v["x"]) > 1e-3 or abs(v["y"]) > 1e-3]

    def is_empty(self) -> bool:
        tracked = self._tracked()
        return tracked is not None and not tracked

    def detections(self) -> list[Point]:
        fx, fz = self.facing or (0.0, 1.0)
        # Looking along the facing with y up, the right is (-fz, fx).
        rx, rz = (-fz, fx) if self.x_to_right else (fz, -fx)
        return [
            (self.position[0] + fx * y + rx * x, self.position[2] + fz * y + rz * x)
            for x, y in self._tracked() or []
        ]


class EmptyArea:
    """Evidence from a sensor that senses nobody: nobody stands where it would sense them."""

    # How likely a sensor misses someone in its area
    MISS = math.log(0.05)

    def __init__(self, sensor: MmwaveSensor) -> None:
        self.sensor = sensor

    def log_likelihood(self, point: Point, _value) -> float:
        return self.MISS if self.sensor.covers(point) else 0.0


class Detection:
    """Evidence from a sensor that sees a person at a point, given to the tracked
    device it was matched to."""

    # How far off the sensor's points are, meters
    SIGMA = 0.4
    # The most a point counts against a particle: matched to the wrong device, it
    # mustn't wipe out a good estimate.
    FLOOR = -8.0

    def log_likelihood(self, point: Point, seen: Point) -> float:
        dx = (point[0] - seen[0]) / self.SIGMA
        dz = (point[1] - seen[1]) / self.SIGMA
        return max(-0.5 * (dx * dx + dz * dz), self.FLOOR)


def _log_normal_cdf(x: float) -> float:
    """log(Phi(x)) with the logistic approximation of the normal CDF."""
    z = -1.702 * x
    # log(1 / (1 + e^z)) without overflowing for large z.
    if z > 0:
        return -(z + math.log1p(math.exp(-z)))
    return -math.log1p(math.exp(z))
