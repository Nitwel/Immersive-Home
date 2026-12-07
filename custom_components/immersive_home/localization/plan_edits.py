"""Changes to the floor plan made in Home Assistant (the Rooms and Sensors tabs of
its page): rename a room, reshape it, change its height, add, move and delete doors,
place Bluetooth scanners.

The headsets own the floor plan and follow its changes, so every edit returns a new
floor plan in the format of app/lib/utils/floor_plan.gd that keeps everything else
as it was:

- Rooms are known by their name: doors and placed entities refer to it, a rename
  changes them too. The app makes Godot nodes named like the room, which can't hold
  some characters (INVALID_NAME_CHARS).
- A door is two pairs of corners, one pair on the wall of each of its rooms, at the
  height of the door's top: [x, height, z]. The app cuts the opening into a wall only
  when both corners lie on it (within 2 cm), so the corners are put on the walls:
  when a room is reshaped, its doors' corners move onto its nearest wall.
"""

from __future__ import annotations

import copy
import math
from typing import Any

from .discovery import CARD_PREFIX, unrotate_yxz
from .geometry import point_in_polygon, segment_intersection

# The icon of a device card made for a scanner (Material Symbols, as in the app).
DEVICE_CARD_ICON = "bluetooth"

# Godot node names can't hold these, the app would change the name.
INVALID_NAME_CHARS = '.:@/"%'
MAX_NAME = 64
MAX_CORNERS = 64
MIN_HEIGHT, MAX_HEIGHT = 1.0, 10.0
# A door's corners have to be this close to the walls of its two rooms, meters.
MAX_WALL_GAP = 0.5
MIN_DOOR_WIDTH = 0.3
DEFAULT_DOOR_HEIGHT = 2.0


class PlanEditError(ValueError):
    """An edit that can't be made, its message says why."""


def _number(value: Any) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise PlanEditError("Coordinates are finite numbers")
    return float(value)


def _round(value: float) -> float:
    return round(value, 3)


def _rooms(plan: dict) -> list[dict]:
    return [room for room in plan.get("rooms") or [] if isinstance(room, dict)]


def find_room(plan: dict, name: str) -> dict:
    for room in _rooms(plan):
        if room.get("name") == name:
            return room
    raise PlanEditError(f"There is no room {name}")


def check_name(plan: dict, name: Any, current: str | None = None) -> str:
    """The room name stripped, raises PlanEditError if it can't be used."""
    name = str(name or "").strip()
    if not name or len(name) > MAX_NAME:
        raise PlanEditError(f"A room needs a name of 1 to {MAX_NAME} characters")
    bad = sorted({char for char in name if char in INVALID_NAME_CHARS})
    if bad:
        raise PlanEditError(f"A room name can't contain {' '.join(bad)}")
    if name != current and any(room.get("name") == name for room in _rooms(plan)):
        raise PlanEditError(f"There already is a room named {name}")
    return name


def check_polygon(polygon: Any) -> list[list[float]]:
    """The room's corners rounded to millimeters, raises PlanEditError for fewer than 3
    corners, corners on top of each other or walls that cross."""
    if not isinstance(polygon, list) or not 3 <= len(polygon) <= MAX_CORNERS:
        raise PlanEditError(f"A room needs 3 to {MAX_CORNERS} corners")
    points = []
    for point in polygon:
        if not isinstance(point, (list, tuple)) or len(point) != 2:
            raise PlanEditError("Corners are [x, z]")
        points.append([_round(_number(point[0])), _round(_number(point[1]))])

    count = len(points)
    for i in range(count):
        a, b = points[i], points[(i + 1) % count]
        if math.dist(a, b) < 0.05:
            raise PlanEditError("Two corners of the room are on top of each other")
    # Walls that aren't next to each other must not touch.
    for i in range(count):
        a, b = points[i], points[(i + 1) % count]
        for j in range(i + 2, count):
            if i == 0 and j == count - 1:
                continue
            c, d = points[j], points[(j + 1) % count]
            if segment_intersection(tuple(a), tuple(b), tuple(c), tuple(d)) is not None:
                raise PlanEditError("The room's walls cross")

    area = sum(points[i][0] * points[(i + 1) % count][1] - points[(i + 1) % count][0] * points[i][1] for i in range(count)) / 2
    if abs(area) < 0.25:
        raise PlanEditError("A room needs at least 0.25 m² of floor")
    return points


def _nearest_on_segment(wall: list, point: Any) -> tuple[list[float], float]:
    """([x, z], distance) of the point of the wall closest to `point`."""
    (ax, az), (bx, bz) = wall
    px, pz = float(point[0]), float(point[1])
    dx, dz = bx - ax, bz - az
    length = dx * dx + dz * dz
    t = 0.0 if length == 0 else max(0.0, min(1.0, ((px - ax) * dx + (pz - az) * dz) / length))
    x, z = ax + t * dx, az + t * dz
    return [x, z], math.hypot(px - x, pz - z)


def _door_on_wall(polygon: list, points: list, height: float) -> tuple[list[list[float]], float] | None:
    """The door's two floor points put on the room's wall nearest to them both, as
    [[x, height, z], [x, height, z]], with how far they had to move. None when no wall
    is long enough for the door."""
    best = None
    count = len(polygon)
    for i in range(count):
        wall = [polygon[i], polygon[(i + 1) % count]]
        placed = []
        gap = 0.0
        for point in points:
            on_wall, distance = _nearest_on_segment(wall, point)
            placed.append(on_wall)
            gap = max(gap, distance)
        # Both corners pushed to the same end of a short wall: not a door on it.
        if math.dist(placed[0], placed[1]) < MIN_DOOR_WIDTH * 0.5:
            continue
        if best is None or gap < best[1]:
            best = (placed, gap)
    if best is None:
        return None
    placed, gap = best
    return [[_round(x), _round(height), _round(z)] for x, z in placed], gap


def _door_height(door: dict) -> float:
    heights = [float(p[1]) for side in ("room1", "room2") for p in door.get(side) or [] if isinstance(p, list) and len(p) == 3]
    return max(heights) if heights else DEFAULT_DOOR_HEIGHT


def edit_room(plan: dict, room: str, *, name: Any = None, polygon: Any = None, height: Any = None) -> dict:
    """The floor plan with room `room` renamed, reshaped and/or of a new height."""
    plan = copy.deepcopy(plan)
    target = find_room(plan, room)

    if polygon is not None:
        target["polygon"] = check_polygon(polygon)
        # The room's side of its doors moves onto its walls.
        for door in plan.get("doors") or []:
            rooms = door.get("rooms") or []
            for index, side in ((0, "room1"), (1, "room2")):
                if len(rooms) > index and rooms[index] == room and len(door.get(side) or []) == 2:
                    corners = door[side]
                    placed = _door_on_wall(target["polygon"], [[c[0], c[2]] for c in corners], 0.0)
                    if placed is not None and placed[1] <= MAX_WALL_GAP:
                        door[side] = [[p[0], _round(float(c[1])), p[2]] for p, c in zip(placed[0], corners)]

    if height is not None:
        value = _number(height)
        if not MIN_HEIGHT <= value <= MAX_HEIGHT:
            raise PlanEditError(f"A room is {MIN_HEIGHT:g} to {MAX_HEIGHT:g} m high")
        target["height"] = _round(value)

    if name is not None:
        new = check_name(plan, name, current=room)
        if new != room:
            target["name"] = new
            for door in plan.get("doors") or []:
                door["rooms"] = [new if r == room else r for r in door.get("rooms") or []]
            for entity in plan.get("entities") or []:
                if entity.get("room") == room:
                    entity["room"] = new

    return plan


def save_door(plan: dict, door_id: Any, points: Any, height: Any = None) -> tuple[dict, int]:
    """The floor plan with a door between `points` ([[x, z], [x, z]] on the floor),
    added (door_id None) or moved. Its rooms are the two whose walls are closest to
    it. Returns the floor plan and the door's id."""
    if not isinstance(points, list) or len(points) != 2 or not all(isinstance(p, (list, tuple)) and len(p) == 2 for p in points):
        raise PlanEditError("A door is two points [x, z]")
    points = [[_number(p[0]), _number(p[1])] for p in points]
    if math.dist(points[0], points[1]) < MIN_DOOR_WIDTH:
        raise PlanEditError(f"A door is at least {MIN_DOOR_WIDTH * 100:g} cm wide")

    plan = copy.deepcopy(plan)
    doors = plan.setdefault("doors", [])
    existing = None
    if door_id is not None:
        existing = next((door for door in doors if door.get("id") == door_id), None)
        if existing is None:
            raise PlanEditError("There is no such door")

    if height is None:
        height = _door_height(existing) if existing else DEFAULT_DOOR_HEIGHT
    height = _number(height)
    if not 0.5 <= height <= MAX_HEIGHT:
        raise PlanEditError("A door is 0.5 to 10 m high")

    # The two rooms whose walls the door is on
    candidates = []
    for room in _rooms(plan):
        polygon = room.get("polygon") or []
        if len(polygon) < 3:
            continue
        placed = _door_on_wall(polygon, points, height)
        if placed is not None and placed[1] <= MAX_WALL_GAP:
            candidates.append((placed[1], room["name"], placed[0]))
    candidates.sort(key=lambda candidate: candidate[0])
    if len(candidates) < 2:
        raise PlanEditError("A door has to be on the wall between two rooms")
    (_, room1, corners1), (_, room2, corners2) = candidates[:2]

    door = {"id": door_id, "rooms": [room1, room2], "room1": corners1, "room2": corners2}
    if existing is None:
        door["id"] = max((int(d.get("id", 0)) for d in doors if isinstance(d.get("id"), (int, float))), default=0) + 1
        doors.append(door)
    else:
        existing.update(door)
    return plan, door["id"]


def delete_door(plan: dict, door_id: Any) -> dict:
    plan = copy.deepcopy(plan)
    doors = plan.get("doors") or []
    if not any(door.get("id") == door_id for door in doors):
        raise PlanEditError("There is no such door")
    plan["doors"] = [door for door in doors if door.get("id") != door_id]
    return plan


def _room_at(plan: dict, x: float, z: float) -> str | None:
    for room in _rooms(plan):
        polygon = room.get("polygon") or []
        if len(polygon) >= 3 and point_in_polygon((x, z), [(float(p[0]), float(p[1])) for p in polygon]):
            return str(room.get("name"))
    return None


def _card(plan: dict, device_id: str) -> dict | None:
    card_id = CARD_PREFIX + device_id
    return next((entity for entity in plan.get("entities") or [] if entity.get("id") == card_id), None)


KEEP_FACING = object()


def place_device(plan: dict, device_id: str, position: Any, title: str = "", facing: Any = KEEP_FACING) -> tuple[dict, str]:
    """The floor plan with the device (a Bluetooth scanner or an mmWave sensor) at
    `position` [x, y, z], for the localization (discovery.py). A device with a device
    card keeps its card where it is, its marker moves there instead (device_offset,
    see device_card.gd); back at the card, the marker goes. A device without one gets
    a small card titled `title` there, with no entities on it.

    `facing`: the angle on the floor the device faces, in degrees (discovery.
    facing_option), saved as device_facing; None goes back to the card's own
    direction, left out keeps it. A new card is turned that way too. Returns the floor
    plan and "card" or "marker", where the device is now."""
    if not isinstance(position, (list, tuple)) or len(position) != 3:
        raise PlanEditError("A position is [x, y, z]")
    x, y, z = (_round(_number(v)) for v in position)
    if not 0 <= y <= MAX_HEIGHT:
        raise PlanEditError(f"A device is 0 to {MAX_HEIGHT:g} m above the floor")
    room = _room_at(plan, x, z)
    if room is None:
        raise PlanEditError("Place it inside a room")
    if facing is not KEEP_FACING and facing is not None:
        facing = round(_number(facing) % 360, 1)

    plan = copy.deepcopy(plan)
    card = _card(plan, device_id)
    if card is not None:
        position = card.get("position")
        if not isinstance(position, list) or len(position) != 3:
            raise PlanEditError("The device's card has no position")
        offset = unrotate_yxz(card.get("rotation") or [0, 0, 0], (x - float(position[0]), y - float(position[1]), z - float(position[2])))
        options = card.get("options") if isinstance(card.get("options"), dict) else {}
        card["options"] = options
        if facing is None:
            options.pop("device_facing", None)
        elif facing is not KEEP_FACING:
            options["device_facing"] = facing
        if math.hypot(*offset) < 0.01:
            options.pop("device_offset", None)
            return plan, "card"
        options["device_offset"] = [_round(v) for v in offset]
        return plan, "marker"

    options = {
        "version": 1,
        "title": str(title or "Sensor")[:MAX_NAME],
        "icon": DEVICE_CARD_ICON,
        "columns": 1,
        "collapsed": False,
        "children": [],
    }
    turn = 0.0
    if facing is not KEEP_FACING and facing is not None:
        options["device_facing"] = facing
        turn = _round(math.radians(facing))
    plan.setdefault("entities", []).append({
        "id": CARD_PREFIX + device_id,
        "room": room,
        "interface": None,
        "position": [x, y, z],
        "rotation": [0.0, turn, 0.0],
        "scale": 1.0,
        "options": options,
    })
    return plan, "card"


def remove_device_card(plan: dict, device_id: str) -> dict:
    """The floor plan without the device's card, and so without the device."""
    if _card(plan, device_id) is None:
        raise PlanEditError("The device has no card on the floor plan")
    plan = copy.deepcopy(plan)
    card_id = CARD_PREFIX + device_id
    plan["entities"] = [entity for entity in plan.get("entities") or [] if entity.get("id") != card_id]
    return plan
