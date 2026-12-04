"""Matches the floor plan's rooms to Home Assistant areas by name, and finds the room
each placed device is in."""

from __future__ import annotations

import re
import unicodedata

from .discovery import placements
from .geometry import FloorGeometry


def normalize(name: str) -> str:
    """Case, accents, spaces, dashes and underscores don't matter."""
    decomposed = unicodedata.normalize("NFKD", str(name).casefold())
    letters = "".join(c for c in decomposed if not unicodedata.combining(c))
    return re.sub(r"[\s_\-]+", " ", letters).strip()


def match_area(room: str, areas: list[dict]) -> str | None:
    """The id of the area named like `room`, by its name or one of its aliases.
    `areas` is [{id, name, aliases: [name]}]. None if no area or more than one matches."""
    wanted = normalize(room)
    if not wanted:
        return None
    by_name = [area["id"] for area in areas if normalize(area["name"]) == wanted]
    if len(by_name) == 1:
        return by_name[0]
    if by_name:
        return None
    by_alias = [area["id"] for area in areas if any(normalize(alias) == wanted for alias in area.get("aliases") or [])]
    return by_alias[0] if len(by_alias) == 1 else None


def room_names(plan: dict | None) -> list[str]:
    """The names of the floor plan's rooms, in order, each once."""
    names: list[str] = []
    for room in (plan or {}).get("rooms") or []:
        name = str(room.get("name") or "").strip()
        if name and name not in names:
            names.append(name)
    return names


def placed_rooms(plan: dict, devices: list[dict]) -> dict[str, str]:
    """{device id: room name} of the devices placed in a room of the floor plan,
    `devices` as for discovery.discover()."""
    geometry = FloorGeometry(plan)
    rooms = {}
    for device_id, placement in placements(plan, devices).items():
        x, _, z = placement["position"]
        index = geometry.room_at((x, z))
        if index != -1 and geometry.rooms[index]["name"]:
            rooms[device_id] = geometry.rooms[index]["name"]
    return rooms
