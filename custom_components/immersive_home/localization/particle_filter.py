"""Tracks where one person (one tracked device) is, as a cloud of particles: guesses
of their position on the floor, weighted by how well they explain the readings.

Each step:
  predict: every particle walks a bit at random; walls stop it, doors don't
  update:  every sensor model weights every particle by how likely its readings are
  resample when few particles carry most of the weight, and drop a few random ones
           in, so the filter recovers when the person shows up somewhere else

The estimate is the weighted mean, the spread around it and the weight per room.
"""

from __future__ import annotations

import math
import random

from .geometry import FloorGeometry, Point
from .sensors import SensorModel


class ParticleFilter:
    def __init__(
        self,
        geometry: FloorGeometry,
        *,
        particle_count: int = 300,
        walking_speed: float = 0.8,
        random_share: float = 0.02,
        rng: random.Random | None = None,
    ) -> None:
        self.geometry = geometry
        self.particle_count = particle_count
        # How fast people walk around, in m/s. Larger follows faster but jitters more.
        self.walking_speed = walking_speed
        # Share of particles replaced by random ones on each resample
        self.random_share = random_share
        self.rng = rng or random.Random()
        self.positions: list[Point] = []
        self.log_weights: list[float] = []
        self.reset()

    def reset(self) -> None:
        """Spreads the particles over the whole house."""
        self.positions = [self.geometry.random_point(self.rng) for _ in range(self.particle_count)]
        self.log_weights = [-math.log(self.particle_count)] * self.particle_count

    def predict(self, delta: float) -> None:
        """Moves the particles for `delta` seconds."""
        step = self.walking_speed * math.sqrt(max(delta, 0.0))
        gauss = self.rng.gauss
        can_move = self.geometry.can_move
        for i, (x, z) in enumerate(self.positions):
            moved = (x + gauss(0.0, step), z + gauss(0.0, step))
            if can_move((x, z), moved):
                self.positions[i] = moved

    def update(self, readings: list[tuple[SensorModel, float | None]], scale: float = 1.0) -> None:
        """Weights the particles with `readings`: [(sensor, value)].

        `scale` (0..1) weakens readings that were already applied in earlier steps:
        Home Assistant only reports changes, so the latest reading of each sensor is
        applied on every step, and at full strength the same evidence would pile up.
        """
        if not readings:
            return

        for i, point in enumerate(self.positions):
            likelihood = 0.0
            for sensor, value in readings:
                likelihood += sensor.log_likelihood(point, value)
            self.log_weights[i] += likelihood * scale

        self._normalize()
        if self.effective_sample_size() < self.particle_count / 2:
            self._resample()

    def effective_sample_size(self) -> float:
        """How many particles really count, from 1 (one carries everything) to particle_count."""
        total = sum(math.exp(w) ** 2 for w in self.log_weights)
        return 1.0 / max(total, 1e-300)

    def mean(self) -> tuple[Point, float]:
        """The weighted mean position and the spread around it, without the rooms."""
        weights = [math.exp(w) for w in self.log_weights]
        mean_x = sum(w * p[0] for w, p in zip(weights, self.positions))
        mean_z = sum(w * p[1] for w, p in zip(weights, self.positions))
        variance = sum(
            w * ((p[0] - mean_x) ** 2 + (p[1] - mean_z) ** 2) for w, p in zip(weights, self.positions)
        )
        return (mean_x, mean_z), math.sqrt(variance)

    def estimate(self) -> dict:
        """{position: (x, z), radius, rooms: {name: probability}, room}.

        radius is the weighted standard deviation of the particles in meters, room the
        most likely one ("" if most weight is outside all rooms, e.g. in a door opening).
        """
        weights = [math.exp(w) for w in self.log_weights]
        mean_x = sum(w * p[0] for w, p in zip(weights, self.positions))
        mean_z = sum(w * p[1] for w, p in zip(weights, self.positions))

        variance = sum(
            w * ((p[0] - mean_x) ** 2 + (p[1] - mean_z) ** 2) for w, p in zip(weights, self.positions)
        )

        rooms: dict[str, float] = {}
        for w, p in zip(weights, self.positions):
            index = self.geometry.room_at(p)
            name = self.geometry.rooms[index]["name"] if index != -1 else ""
            rooms[name] = rooms.get(name, 0.0) + w

        room = max(rooms, key=rooms.get) if rooms else ""
        return {"position": (mean_x, mean_z), "radius": math.sqrt(variance), "rooms": rooms, "room": room}

    def _normalize(self) -> None:
        """Shifts the log weights so the weights sum to 1."""
        top = max(self.log_weights)
        shift = top + math.log(sum(math.exp(w - top) for w in self.log_weights))
        self.log_weights = [w - shift for w in self.log_weights]

    def _resample(self) -> None:
        """Systematic resampling: draws particles in proportion to their weight."""
        count = self.particle_count
        step = 1.0 / count
        target = self.rng.random() * step
        cumulative = math.exp(self.log_weights[0])
        source = 0
        resampled = []
        for _ in range(count):
            while target > cumulative and source < count - 1:
                source += 1
                cumulative += math.exp(self.log_weights[source])
            resampled.append(self.positions[source])
            target += step

        self.positions = [
            self.geometry.random_point(self.rng) if self.rng.random() < self.random_share else p
            for p in resampled
        ]
        self.log_weights = [-math.log(count)] * count
