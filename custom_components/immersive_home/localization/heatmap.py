"""Where people spend their time: seconds per cell of a grid over the floor plan, per
day and per person, for the heatmap of the Immersive Home page.

Every step of the tracking, each person counts once where they are: a person's
devices (their device trackers assigned to a Home Assistant person) count once, at
the device that is most certainly located. A tracked device without a person counts
under its own name, people only an mmWave sensor sees as SOMEONE. Estimates unsure
by more than MAX_RADIUS are left out, they would smear the map.

Stored as {"days": {"2026-12-03": {name: {"i,j": seconds}}}}, cell (i, j) covering
x in [i * CELL, (i + 1) * CELL) and z likewise, in the floor plan's house frame. Only
the last KEEP_DAYS days are kept.
"""

from __future__ import annotations

import math
from datetime import date, timedelta
from typing import Any

from .localizer import ANONYMOUS
from .presence import SOMEONE

CELL = 0.25
KEEP_DAYS = 14
MAX_RADIUS = 3.0


def cell_key(position: Any) -> str:
    x, z = position
    return f"{math.floor(x / CELL)},{math.floor(z / CELL)}"


def samples(estimates: dict[str, dict], owners: dict[str, str] | None = None) -> list[tuple[str, tuple[float, float]]]:
    """[(name, (x, z))] of everyone located in a step's `estimates` (as Localizer.step
    gives them), one per person. `owners` {device id: person name}."""
    owners = owners or {}
    best: dict[str, tuple[float, tuple[float, float]]] = {}
    anonymous: list[tuple[str, tuple[float, float]]] = []
    for target, estimate in estimates.items():
        position = estimate.get("position")
        radius = estimate.get("radius")
        if not isinstance(position, (list, tuple)) or len(position) != 2:
            continue
        x, z = position
        if not all(isinstance(v, (int, float)) and math.isfinite(v) for v in (x, z)):
            continue
        radius = float(radius) if isinstance(radius, (int, float)) else MAX_RADIUS
        if radius > MAX_RADIUS:
            continue
        if estimate.get("kind") == ANONYMOUS:
            anonymous.append((SOMEONE, (float(x), float(z))))
            continue
        name = owners.get(target) or str(estimate.get("name") or target)
        if name not in best or radius < best[name][0]:
            best[name] = (radius, (float(x), float(z)))
    return sorted((name, position) for name, (_, position) in best.items()) + anonymous


class Heatmap:
    """The seconds per cell, per day and per person."""

    def __init__(self, data: dict | None = None) -> None:
        days = (data or {}).get("days")
        self.days: dict[str, dict[str, dict[str, float]]] = {}
        if isinstance(days, dict):
            for day, people in days.items():
                if not isinstance(people, dict):
                    continue
                self.days[str(day)] = {
                    str(name): {str(cell): float(seconds) for cell, seconds in cells.items() if isinstance(seconds, (int, float))}
                    for name, cells in people.items()
                    if isinstance(cells, dict)
                }

    def add(self, day: date, located: list[tuple[str, tuple[float, float]]], seconds: float) -> None:
        """Counts `seconds` for each of `located` (see samples) on `day`."""
        if not located:
            return
        people = self.days.setdefault(day.isoformat(), {})
        for name, position in located:
            cells = people.setdefault(name, {})
            key = cell_key(position)
            cells[key] = cells.get(key, 0.0) + seconds

    def prune(self, today: date) -> bool:
        """Forgets the days before the last KEEP_DAYS, True if any were."""
        first = (today - timedelta(days=KEEP_DAYS - 1)).isoformat()
        old = [day for day in self.days if day < first]
        for day in old:
            del self.days[day]
        return bool(old)

    def query(self, today: date, days: int, person: str | None = None) -> dict[str, Any]:
        """The last `days` days up to `today`, of `person` or everyone:
        {cell, cells: [[i, j, seconds]], people: [names seen in those days], since}."""
        days = max(1, min(int(days), KEEP_DAYS))
        first = (today - timedelta(days=days - 1)).isoformat()
        last = today.isoformat()
        totals: dict[str, float] = {}
        people: set[str] = set()
        for day, by_person in self.days.items():
            if not first <= day <= last:
                continue
            for name, cells in by_person.items():
                people.add(name)
                if person is not None and name != person:
                    continue
                for key, seconds in cells.items():
                    totals[key] = totals.get(key, 0.0) + seconds
        cells = []
        for key, seconds in sorted(totals.items()):
            i, j = key.split(",")
            cells.append([int(i), int(j), round(seconds)])
        return {
            "cell": CELL,
            "cells": cells,
            "people": sorted(people, key=lambda name: (name == SOMEONE, name)),
            "since": first,
        }

    def as_dict(self) -> dict[str, Any]:
        return {
            "days": {
                day: {name: {key: round(seconds, 1) for key, seconds in cells.items()} for name, cells in people.items()}
                for day, people in self.days.items()
            }
        }
