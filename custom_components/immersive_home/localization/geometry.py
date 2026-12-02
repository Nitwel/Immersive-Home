"""The house as the localization sees it: room polygons, walls and door openings on
the floor, built from the floor plan (see app/lib/utils/floor_plan.gd).

Everything is 2D on the floor, (x, z) in the floor plan's house frame, meters.
Single floor only.

Sensor models ask how many walls lie between two points. Doing that for every
particle on every step would be too slow, so it is precomputed per sensor position
on a grid, see FloorGeometry.wall_grid.
"""

from __future__ import annotations

import math
import random
from collections.abc import Sequence

Point = tuple[float, float]

# Walls of neighbouring rooms closer than this along a line count as one wall: each
# room draws its own polygon, so a shared wall shows up twice.
WALL_MERGE_DISTANCE = 0.5

# Cell size of the wall grids in meters.
GRID_CELL = 0.25

# Door corners sit on the walls, openings are grown so they overlap both rooms.
DOOR_GROW = 0.1


def point_in_polygon(point: Point, polygon: Sequence[Point]) -> bool:
    """Even-odd rule, points on the edge may go either way."""
    x, y = point
    inside = False
    j = len(polygon) - 1
    for i in range(len(polygon)):
        xi, yi = polygon[i]
        xj, yj = polygon[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
            inside = not inside
        j = i
    return inside


def segment_intersection(a: Point, b: Point, c: Point, d: Point) -> Point | None:
    """Where segment a-b crosses segment c-d, None if they don't."""
    rx, ry = b[0] - a[0], b[1] - a[1]
    sx, sy = d[0] - c[0], d[1] - c[1]
    denominator = rx * sy - ry * sx
    if abs(denominator) < 1e-12:
        return None

    qx, qy = c[0] - a[0], c[1] - a[1]
    t = (qx * sy - qy * sx) / denominator
    u = (qx * ry - qy * rx) / denominator
    if 0.0 <= t <= 1.0 and 0.0 <= u <= 1.0:
        return (a[0] + t * rx, a[1] + t * ry)
    return None


def convex_hull(points: Sequence[Point]) -> list[Point]:
    """Counter-clockwise hull (monotone chain), no repeated first point."""
    unique = sorted(set(points))
    if len(unique) < 3:
        return list(unique)

    def cross(o: Point, a: Point, b: Point) -> float:
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])

    lower: list[Point] = []
    for p in unique:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], p) <= 0:
            lower.pop()
        lower.append(p)

    upper: list[Point] = []
    for p in reversed(unique):
        while len(upper) >= 2 and cross(upper[-2], upper[-1], p) <= 0:
            upper.pop()
        upper.append(p)

    return lower[:-1] + upper[:-1]


def grow_convex(polygon: Sequence[Point], amount: float) -> list[Point]:
    """Moves every corner of a convex polygon `amount` away from its middle."""
    if not polygon:
        return []
    cx = sum(p[0] for p in polygon) / len(polygon)
    cy = sum(p[1] for p in polygon) / len(polygon)
    grown = []
    for x, y in polygon:
        dx, dy = x - cx, y - cy
        length = math.hypot(dx, dy)
        if length < 1e-9:
            grown.append((x, y))
        else:
            grown.append((x + dx / length * amount, y + dy / length * amount))
    return grown


def _signed_area(polygon: Sequence[Point]) -> float:
    area = 0.0
    for i, a in enumerate(polygon):
        b = polygon[(i + 1) % len(polygon)]
        area += a[0] * b[1] - b[0] * a[1]
    return area / 2.0


class FloorGeometry:
    """Rooms, walls and door openings of a floor plan."""

    def __init__(self, plan: dict) -> None:
        # [{name, polygon: [(x, z)], height, area}]
        self.rooms: list[dict] = []
        # [((x, z), (x, z))]
        self.walls: list[tuple[Point, Point]] = []
        # [{rooms: [name, name], polygon: [(x, z)]}]
        self.doors: list[dict] = []
        # (min_x, min_z, max_x, max_z), grown by one cell
        self.bounds = (0.0, 0.0, 0.0, 0.0)
        self._wall_grids: dict[Point, list[int]] = {}

        for room in plan.get("rooms") or []:
            polygon = [(float(p[0]), float(p[1])) for p in room.get("polygon") or []]
            if len(polygon) < 3:
                continue
            self.rooms.append({
                "name": str(room.get("name", "")),
                "polygon": polygon,
                "height": float(room.get("height", 2.5)),
                "area": abs(_signed_area(polygon)),
            })
            for i, a in enumerate(polygon):
                self.walls.append((a, polygon[(i + 1) % len(polygon)]))

        for door in plan.get("doors") or []:
            points = [
                (float(p[0]), float(p[2]))
                for side in (door.get("room1") or [], door.get("room2") or [])
                for p in side
                if len(p) >= 3
            ]
            hull = convex_hull(points)
            if len(hull) < 2:
                continue
            if len(hull) == 2:
                # Both sides of the door on one line: give it some thickness.
                (ax, ay), (bx, by) = hull
                length = math.hypot(bx - ax, by - ay) or 1.0
                nx, ny = -(by - ay) / length * 0.05, (bx - ax) / length * 0.05
                hull = [(ax + nx, ay + ny), (bx + nx, by + ny), (bx - nx, by - ny), (ax - nx, ay - ny)]
            self.doors.append({
                "rooms": [str(r) for r in door.get("rooms") or []],
                "polygon": grow_convex(hull, DOOR_GROW),
            })

        if self.rooms:
            xs = [p[0] for room in self.rooms for p in room["polygon"]]
            zs = [p[1] for room in self.rooms for p in room["polygon"]]
            self.bounds = (min(xs) - GRID_CELL, min(zs) - GRID_CELL, max(xs) + GRID_CELL, max(zs) + GRID_CELL)

    def room_at(self, point: Point) -> int:
        """Index into rooms of the room containing `point`, -1 if none."""
        for i, room in enumerate(self.rooms):
            if point_in_polygon(point, room["polygon"]):
                return i
        return -1

    def door_at(self, point: Point) -> int:
        """Index into doors of the door opening containing `point`, -1 if none."""
        for i, door in enumerate(self.doors):
            if point_in_polygon(point, door["polygon"]):
                return i
        return -1

    def can_move(self, start: Point, end: Point) -> bool:
        """Whether a person can walk from `start` to `end` in one small step: walls can
        only be passed through door openings."""
        to_room = self.room_at(end)
        to_door = self.door_at(end)
        if to_room == -1 and to_door == -1:
            return False

        from_room = self.room_at(start)
        if from_room == to_room or from_room == -1 or to_room == -1:
            # Same room, or stepping into or out of a door opening.
            return True

        # Changing rooms directly (their polygons touch) needs a door between them.
        return to_door != -1 or self.door_at(start) != -1 or self._crosses_door(start, end)

    def random_point(self, rng: random.Random) -> Point:
        """A random point in a room, rooms picked by their area."""
        total = sum(room["area"] for room in self.rooms)
        pick = rng.random() * total
        chosen = self.rooms[-1]
        for room in self.rooms:
            pick -= room["area"]
            if pick <= 0:
                chosen = room
                break

        polygon = chosen["polygon"]
        min_x = min(p[0] for p in polygon)
        max_x = max(p[0] for p in polygon)
        min_z = min(p[1] for p in polygon)
        max_z = max(p[1] for p in polygon)
        for _ in range(50):
            point = (min_x + rng.random() * (max_x - min_x), min_z + rng.random() * (max_z - min_z))
            if point_in_polygon(point, polygon):
                return point
        return ((min_x + max_x) / 2, (min_z + max_z) / 2)

    def count_walls(self, start: Point, end: Point) -> int:
        """Number of walls between `start` and `end`, open door openings don't count."""
        hits = []
        for a, b in self.walls:
            hit = segment_intersection(start, end, a, b)
            if hit is None or self.door_at(hit) != -1:
                continue
            hits.append(math.hypot(hit[0] - start[0], hit[1] - start[1]))
        hits.sort()

        count = 0
        last = -math.inf
        for hit in hits:
            if hit - last > WALL_MERGE_DISTANCE:
                count += 1
            last = hit
        return count

    def grid_size(self) -> tuple[int, int]:
        min_x, min_z, max_x, max_z = self.bounds
        return (max(1, math.ceil((max_x - min_x) / GRID_CELL)), max(1, math.ceil((max_z - min_z) / GRID_CELL)))

    def wall_grid(self, origin: Point) -> list[int]:
        """Number of walls between `origin` and every cell of the floor, cached per origin.
        Look points up in it with grid_value."""
        key = (round(origin[0], 2), round(origin[1], 2))
        if key in self._wall_grids:
            return self._wall_grids[key]

        width, height = self.grid_size()
        min_x, min_z = self.bounds[0], self.bounds[1]
        grid = [0] * (width * height)
        for y in range(height):
            for x in range(width):
                center = (min_x + (x + 0.5) * GRID_CELL, min_z + (y + 0.5) * GRID_CELL)
                grid[y * width + x] = self.count_walls(origin, center)

        self._wall_grids[key] = grid
        return grid

    def grid_value(self, grid: list[int], point: Point) -> int:
        width, height = self.grid_size()
        x = min(max(int((point[0] - self.bounds[0]) // GRID_CELL), 0), width - 1)
        y = min(max(int((point[1] - self.bounds[1]) // GRID_CELL), 0), height - 1)
        return grid[y * width + x]

    def _crosses_door(self, start: Point, end: Point) -> bool:
        for door in self.doors:
            polygon = door["polygon"]
            for i, a in enumerate(polygon):
                if segment_intersection(start, end, a, polygon[(i + 1) % len(polygon)]) is not None:
                    return True
        return False
