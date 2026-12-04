"""Who is in which room, from the published estimates: for the rooms' occupancy and
people sensors."""

from __future__ import annotations

from typing import Any

# Shown for a person an mmWave sensor sees without a tracked device
SOMEONE = "Someone"


def room_presence(
    rooms: list[str],
    targets: dict[str, dict],
    sensing: set[str] | None = None,
    owners: dict[str, str] | None = None,
) -> dict[str, dict[str, Any]]:
    """{room: {people: count, names: [name], occupied: bool}} for every room in `rooms`.

    `targets` as published by tracking.py. `owners` maps tracked device ids to the
    name of the Home Assistant person they belong to: a person's devices count once,
    in the room their most certain device is in. Devices without an owner count on
    their own. `sensing` are the rooms an mmWave presence sensor senses someone in:
    they are occupied even with nobody else in them.
    """
    owners = owners or {}

    # owner -> (room, how sure)
    best: dict[str, tuple[str, float]] = {}
    names: dict[str, str] = {}
    someone = 0
    for target, estimate in sorted(targets.items()):
        room = estimate.get("room")
        if not room:
            continue
        if estimate.get("kind") == "ble":
            owner = owners.get(target)
            key = f"person:{owner}" if owner else target
            names[key] = owner or str(estimate.get("name") or target)
        else:
            someone += 1
            key = f"someone:{someone}"
            names[key] = SOMEONE
        share = float((estimate.get("rooms") or {}).get(room, 0.0))
        if key not in best or share > best[key][1]:
            best[key] = (room, share)

    presence = {room: {"people": 0, "names": [], "occupied": room in (sensing or set())} for room in rooms}
    for key, (room, _) in best.items():
        if room not in presence:
            continue
        presence[room]["people"] += 1
        presence[room]["names"].append(names[key])
        presence[room]["occupied"] = True

    for entry in presence.values():
        entry["names"].sort(key=lambda name: (name == SOMEONE, name))
    return presence
