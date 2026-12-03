"""What a tracked device's room sensor shows, from its published estimate."""

from __future__ import annotations

from typing import Any


def room_sensor_values(estimate: dict | None) -> tuple[str | None, dict[str, Any]]:
    """(state, attributes) of the room sensor of a device with `estimate`, see
    tracking.py for its form. No estimate (no scanner hears the device) or no room
    (outside every room) gives no state.

    Attributes: probability of the room and of every room, in percent; x and z, the
    position in the floor plan's house frame, and radius, how unsure it is, in meters.
    """
    if not estimate:
        return None, {}

    rooms = {room: round(share * 100) for room, share in (estimate.get("rooms") or {}).items()}
    room = estimate.get("room")
    x, z = estimate.get("position") or (None, None)
    return room or None, {
        "probability": rooms.get(room) if room else None,
        "rooms": rooms,
        "x": x,
        "z": z,
        "radius": estimate.get("radius"),
    }
