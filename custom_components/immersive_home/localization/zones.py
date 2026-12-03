"""Who is in the custom zones drawn on the floor plan (a couch, a desk, the play area).

Zones are polygons on the floor, [{id, name, polygon: [[x, z], ...]}] in the floor
plan's house frame, stored by the integration (zones.py there).

A tracked device's position is only known to a meter or two, so it isn't in a zone
because its dot is: the share of its particles in the zone has to reach ENTER, and it
stays in until the share drops below LEAVE. People an mmWave sensor sees are points
known to some 10 cm: they are in the zones their point is in.
"""

from __future__ import annotations

import math
from typing import Any

from .geometry import point_in_polygon
from .presence import SOMEONE

ENTER = 0.6
LEAVE = 0.4


def zone_share(positions: list[tuple[float, float]], log_weights: list[float], polygon: list) -> float:
    """The share of a particle filter's weight inside `polygon`, weights normalized."""
    return sum(math.exp(w) for p, w in zip(positions, log_weights) if point_in_polygon(p, polygon))


class ZonePresence:
    """Keeps who is in which zone from step to step, for the hysteresis and to tell
    who entered and who left."""

    def __init__(self) -> None:
        # (target, zone id) pairs
        self.inside: set[tuple[str, str]] = set()

    def zones_of(self, target: str) -> list[str]:
        """The ids of the zones `target` is in."""
        return sorted(zone for t, zone in self.inside if t == target)

    def update(
        self,
        zones: list[dict],
        shares: dict[str, dict[str, float]],
        points: dict[str, tuple[float, float]] | None = None,
        names: dict[str, str] | None = None,
        owners: dict[str, str] | None = None,
    ) -> tuple[dict[str, dict[str, Any]], list[tuple[str, str]], list[tuple[str, str]]]:
        """Takes the newest step: `shares` {tracked device: {zone id: share}}, `points`
        {anonymous target: (x, z)}, `names` the tracked devices' names, `owners` as in
        presence.room_presence.

        Returns (presence {zone id: {people, names, occupied}}, entered, left), entered
        and left being the (target, zone id) pairs that changed, for every target.
        """
        names = names or {}
        owners = owners or {}
        polygons = {zone["id"]: [tuple(p) for p in zone["polygon"]] for zone in zones}

        inside: set[tuple[str, str]] = set()
        for target, by_zone in shares.items():
            for zone_id in polygons:
                share = by_zone.get(zone_id, 0.0)
                was = (target, zone_id) in self.inside
                if share >= ENTER or (was and share >= LEAVE):
                    inside.add((target, zone_id))
        for target, point in (points or {}).items():
            for zone_id, polygon in polygons.items():
                if point_in_polygon(tuple(point), polygon):
                    inside.add((target, zone_id))

        entered = sorted(inside - self.inside)
        left = sorted(self.inside - inside)
        self.inside = inside

        people: dict[str, dict[str, str]] = {zone_id: {} for zone_id in polygons}
        for target, zone_id in sorted(inside):
            if target in (points or {}):
                people[zone_id][f"someone:{target}"] = SOMEONE
            elif owners.get(target):
                people[zone_id][f"person:{owners[target]}"] = owners[target]
            else:
                people[zone_id][target] = names.get(target, target)

        presence = {}
        for zone_id, keys in people.items():
            listed = sorted(keys.values(), key=lambda name: (name == SOMEONE, name))
            presence[zone_id] = {"people": len(listed), "names": listed, "occupied": bool(listed)}
        return presence, entered, left
