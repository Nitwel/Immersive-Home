"""Calibrating mmWave sensors that track people as points (HLK-LD2450) from spots where
someone stood still alone in front of them.

Such a sensor reports a person as (x, y) in its own frame: y straight out of its
front, x sideways. Where that is in the house depends on where the sensor really is
and where it really faces, which the device card placed for it only tells roughly,
and on the sign of x, which differs between firmwares (sensors.TargetSensor). Each
spot pairs a point in the sensor's frame with the point on the plan where the person
stood. The pose is the rigid motion of the floor that maps the one onto the other:

    house point = position + R(heading) · (y, ±x)

found in closed form by least squares (2D Procrustes). Two spots fix position and
heading. Whether x is mirrored only shows with three spots or more that aren't in a
line: then both are fitted and the closer one wins. With fewer, x keeps the default
sign.

Every spot keeps where the sensor's card was placed when it was recorded: a sensor
moved since (with its card) has a new pose, spots made before don't count for it.

Knows nothing about Home Assistant: calibration.py there records the spots.
"""

from __future__ import annotations

import math
from typing import Any

# A pose needs this many spots the sensor saw, and this many more to tell the sign of x
MIN_SPOTS = 2
MIRROR_MIN_SPOTS = 3
# The spots have to spread this far across their line, meters (standard deviation),
# to tell the sign of x
MIRROR_SPREAD = 0.3
# A fit whose spots are this far off it on average, meters (root mean square), isn't
# used: one of the spots is probably wrong
MAX_RMS = 0.5
# A spot was recorded with the sensor elsewhere if its card was this far away or
# turned this far, meters and degrees
MOVED = 0.75
TURNED = 30.0
# A target at 0/0 is no target, meters
NO_TARGET = 1e-3
UNITS = {"mm": 0.001, "cm": 0.01, "m": 1.0}


def to_meters(state: Any, unit: str | None) -> float | None:
    """A target's x or y state in meters, None if it isn't a number."""
    try:
        value = float(state)
    except (TypeError, ValueError):
        return None
    if not math.isfinite(value):
        return None
    return value * UNITS.get(str(unit or "mm"), 0.001)


def tracked_points(values: dict[int, tuple[float | None, float | None]]) -> list[tuple[float, float]] | None:
    """The points a sensor tracks from its targets' {number: (x, y)} in meters, None
    while it reports nothing (unavailable)."""
    known = [(x, y) for x, y in values.values() if x is not None and y is not None]
    if not known:
        return None
    return [(x, y) for x, y in known if abs(x) > NO_TARGET or abs(y) > NO_TARGET]


def summarize(samples: list[list[tuple[float, float]] | None]) -> dict[str, Any]:
    """One reading from the points a sensor tracked each second of a recording:
    {point: [x, y] median of the seconds it tracked exactly one person, or None if
    those were less than half; seen: those seconds; crowded: seconds it tracked more}."""
    single = [points[0] for points in samples if points is not None and len(points) == 1]
    crowded = sum(1 for points in samples if points is not None and len(points) > 1)
    point = None
    if single and len(single) * 2 >= len(samples):
        point = [round(_median([p[0] for p in single]), 3), round(_median([p[1] for p in single]), 3)]
    return {"point": point, "seen": len(single), "crowded": crowded}


def placed_pose(sensor: dict) -> dict[str, Any]:
    """The pose of a sensor as its card places it, sensor as discovery.discover_mmwave
    finds it: {position: [x, z], facing: [x, z] or None, mirrored: False}."""
    x, _, z = (float(v) for v in sensor["position"])
    facing = sensor.get("facing")
    return {
        "position": [round(x, 3), round(z, 3)],
        "facing": [round(float(facing[0]), 4), round(float(facing[1]), 4)] if facing else None,
        "mirrored": False,
    }


def project(pose: dict, point) -> tuple[float, float] | None:
    """Where a point (x, y) of the sensor's frame is in the house, None if the pose has
    no facing (a card on the ceiling, not calibrated)."""
    facing = pose.get("facing")
    if not facing:
        return None
    fx, fz = facing
    x, y = float(point[0]), float(point[1])
    if pose.get("mirrored"):
        x = -x
    px, pz = pose["position"]
    # Looking along the facing with y up, the right is (-fz, fx), see TargetSensor
    return (px + fx * y - fz * x, pz + fz * y + fx * x)


def moved(placed: dict | None, now: dict) -> bool:
    """Whether the card was moved or turned between a spot's `placed` and `now`."""
    if not placed:
        return True
    if math.dist(placed["position"], now["position"]) > MOVED:
        return True
    if (placed.get("facing") is None) != (now.get("facing") is None):
        return True
    if placed.get("facing") and now.get("facing"):
        return _angle(placed["facing"], now["facing"]) > TURNED
    return False


def _angle(a, b) -> float:
    """Degrees between two directions."""
    return abs(math.degrees(_wrap(math.atan2(b[1], b[0]) - math.atan2(a[1], a[0]))))


def _wrap(angle: float) -> float:
    return (angle + math.pi) % (2 * math.pi) - math.pi


def _median(values: list[float]) -> float:
    values = sorted(values)
    middle = len(values) // 2
    return values[middle] if len(values) % 2 else (values[middle - 1] + values[middle]) / 2


def _solve(pairs: list[tuple[tuple[float, float], tuple[float, float]]], mirrored: bool) -> tuple[dict, float]:
    """The pose that maps the sensor points onto the house points best, and how far off
    the house points are from it, root mean square in meters."""
    # The sensor's frame as (forward, right): house = position + R(heading) · local
    local = [(y, -x if mirrored else x) for (x, y), _ in pairs]
    house = [h for _, h in pairs]
    n = len(pairs)
    la = (sum(p[0] for p in local) / n, sum(p[1] for p in local) / n)
    ha = (sum(p[0] for p in house) / n, sum(p[1] for p in house) / n)
    dot = cross = 0.0
    for (lx, ly), (hx, hz) in zip(local, house):
        ax, ay = lx - la[0], ly - la[1]
        bx, bz = hx - ha[0], hz - ha[1]
        dot += ax * bx + ay * bz
        cross += ax * bz - ay * bx
    heading = math.atan2(cross, dot)
    c, s = math.cos(heading), math.sin(heading)
    position = (ha[0] - (c * la[0] - s * la[1]), ha[1] - (s * la[0] + c * la[1]))
    pose = {"position": [round(position[0], 3), round(position[1], 3)],
            "facing": [round(c, 4), round(s, 4)], "mirrored": mirrored}
    total = sum(math.dist(project(pose, sensor_point), h) ** 2 for (sensor_point, h) in pairs)
    return pose, math.sqrt(total / n)


def _spread(points: list[tuple[float, float]]) -> float:
    """How far points spread across the line they lie closest to: the smaller standard
    deviation of their principal axes, meters."""
    n = len(points)
    mx = sum(p[0] for p in points) / n
    mz = sum(p[1] for p in points) / n
    sxx = sum((p[0] - mx) ** 2 for p in points) / n
    szz = sum((p[1] - mz) ** 2 for p in points) / n
    sxz = sum((p[0] - mx) * (p[1] - mz) for p in points) / n
    half = (sxx + szz) / 2
    smallest = half - math.sqrt(max(half * half - (sxx * szz - sxz * sxz), 0.0))
    return math.sqrt(max(smallest, 0.0))


def fit(pairs: list[tuple[tuple[float, float], tuple[float, float]]]) -> dict[str, Any] | None:
    """The pose from [(sensor point (x, y), house point (x, z))]: {position: [x, z],
    facing: [x, z], mirrored, rms: meters, mirror_known: whether the spots told the
    sign of x}, None with fewer than MIN_SPOTS pairs."""
    if len(pairs) < MIN_SPOTS:
        return None
    pose, rms = _solve(pairs, False)
    mirror_known = len(pairs) >= MIRROR_MIN_SPOTS and _spread([h for _, h in pairs]) >= MIRROR_SPREAD
    if mirror_known:
        flipped, flipped_rms = _solve(pairs, True)
        if flipped_rms < rms:
            pose, rms = flipped, flipped_rms
    return {**pose, "rms": round(rms, 3), "mirror_known": mirror_known}


def usable_pairs(spots: list[dict], sensor_id: str, now: dict) -> tuple[list[tuple[dict, tuple, tuple]], int]:
    """([(spot, sensor point, house point)] of the spots the sensor saw someone alone
    at with its card where it is `now`, and how many it saw with the card elsewhere."""
    pairs, stale = [], 0
    for spot in spots:
        reading = (spot.get("mmwave") or {}).get(sensor_id)
        if not reading or not reading.get("point"):
            continue
        if moved(reading.get("placed"), now):
            stale += 1
            continue
        pairs.append((spot, tuple(reading["point"]), tuple(float(v) for v in spot["position"])))
    return pairs, stale


def evaluate_sensor(spots: list[dict], sensor: dict) -> dict[str, Any]:
    """The calibration of one sensor (as discovery.discover_mmwave finds it) from the
    spots, and how well it locates them:

    {id, name, placed: pose, fit: None or {position, facing, mirrored, rms,
     mirror_known}, applied: whether the tracking uses the fit, spots: how many count,
     stale: how many were recorded with the card elsewhere, shift: meters and turn:
     degrees from the card to the fit, error_before, error_after: mean meters,
     left_out, results: {spot id: {before, after, error_before, error_after}}}

    error_before locates each spot with the card's pose, error_after with the fit:
    with more than MIN_SPOTS spots one made without that spot, as a new spot would be.
    """
    now = placed_pose(sensor)
    pairs, stale = usable_pairs(spots, sensor["device_id"], now)
    fitted = fit([(s, h) for _, s, h in pairs])
    result: dict[str, Any] = {
        "id": sensor["device_id"],
        "name": sensor.get("name") or sensor["device_id"],
        "placed": now,
        "fit": fitted,
        "applied": fitted is not None and fitted["rms"] <= MAX_RMS,
        "spots": len(pairs),
        "stale": stale,
        "shift": None,
        "turn": None,
        "error_before": None,
        "error_after": None,
        "left_out": fitted is not None and len(pairs) > MIN_SPOTS,
        "results": {},
    }
    if fitted is not None:
        result["shift"] = round(math.dist(now["position"], fitted["position"]), 2)
        result["turn"] = round(_angle(now["facing"], fitted["facing"]), 1) if now["facing"] else None

    before_errors, after_errors = [], []
    for spot, sensor_point, house_point in pairs:
        entry: dict[str, Any] = {}
        before = project(now, sensor_point)
        if before is not None:
            entry["before"] = [round(before[0], 2), round(before[1], 2)]
            entry["error_before"] = round(math.dist(before, house_point), 2)
            before_errors.append(entry["error_before"])
        if fitted is not None:
            own = fit([(s, h) for other, s, h in pairs if other is not spot]) if result["left_out"] else fitted
            after = project(own or fitted, sensor_point)
            entry["after"] = [round(after[0], 2), round(after[1], 2)]
            entry["error_after"] = round(math.dist(after, house_point), 2)
            after_errors.append(entry["error_after"])
        result["results"][spot["id"]] = entry
    if before_errors:
        result["error_before"] = round(sum(before_errors) / len(before_errors), 2)
    if after_errors:
        result["error_after"] = round(sum(after_errors) / len(after_errors), 2)
    return result


def poses(spots: list[dict], sensors: list[dict]) -> dict[str, dict]:
    """{sensor id: {position: [x, z], facing: [x, z], mirrored}} of the target sensors
    whose fit the tracking uses, sensors as discovery.discover_mmwave finds them."""
    result = {}
    for sensor in sensors:
        if sensor.get("kind") != "targets":
            continue
        pairs, _ = usable_pairs(spots, sensor["device_id"], placed_pose(sensor))
        fitted = fit([(s, h) for _, s, h in pairs])
        if fitted is not None and fitted["rms"] <= MAX_RMS:
            result[sensor["device_id"]] = {key: fitted[key] for key in ("position", "facing", "mirrored")}
    return result
