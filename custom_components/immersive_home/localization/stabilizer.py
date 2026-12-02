"""Decides which estimates are worth publishing.

The filter steps every second and its estimate always wobbles a little, even for a
phone lying on a table. Published as is, the dots on the floor plan cards and in the
headset never sit still. A device's position is published again only when it
changed in a way that matters: it moved further than the estimate is unsure about,
changed room, got clearly more or less certain, or nothing was sent for a while.
New devices and lost ones are published right away.
"""

from __future__ import annotations

import math

# Moved at least this far, meters, or half the estimate's uncertainty if that's more
MIN_MOVE = 0.3
# The radius changed by this share of the published one (and at least MIN_RADIUS_CHANGE)
RADIUS_CHANGE = 0.3
MIN_RADIUS_CHANGE = 0.2
# The probability of the published room changed this much
ROOM_SHARE_CHANGE = 0.15
# Published again after this many seconds anyway
MAX_AGE = 30.0


class Stabilizer:
    def __init__(self) -> None:
        # target -> (estimate as published, when)
        self._published: dict[str, tuple[dict, float]] = {}

    @property
    def published(self) -> dict[str, dict]:
        """The estimates as last published."""
        return {target: estimate for target, (estimate, _) in self._published.items()}

    def update(self, estimates: dict[str, dict], now: float) -> dict[str, dict] | None:
        """Takes the newest estimates at `now` (seconds). Returns what to publish, the
        estimates that changed enough and the last published ones of the others, or
        None when nothing needs publishing."""
        changed = set(self._published) != set(estimates)

        published: dict[str, tuple[dict, float]] = {}
        for target, estimate in estimates.items():
            last = self._published.get(target)
            if last is None or now - last[1] >= MAX_AGE or _differs(last[0], estimate):
                published[target] = (estimate, now)
                changed = True
            else:
                published[target] = last

        self._published = published
        return self.published if changed else None

    def reset(self) -> None:
        self._published = {}


def _differs(old: dict, new: dict) -> bool:
    if old.get("room") != new.get("room") or old.get("kind") != new.get("kind"):
        return True

    radius = float(old.get("radius") or 0)
    if math.dist(old["position"], new["position"]) > max(MIN_MOVE, radius / 2):
        return True

    if abs(float(new.get("radius") or 0) - radius) > max(MIN_RADIUS_CHANGE, radius * RADIUS_CHANGE):
        return True

    room = old.get("room")
    old_share = (old.get("rooms") or {}).get(room, 0.0)
    new_share = (new.get("rooms") or {}).get(room, 0.0)
    return abs(new_share - old_share) > ROOM_SHARE_CHANGE
