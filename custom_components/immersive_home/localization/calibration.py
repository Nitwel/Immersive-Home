"""Calibrating the Bluetooth localization from spots where someone stood still with a
tracked device while its distances to the scanners were recorded.

The scanner model (sensors.BleSensorModel) predicts the signal in dB a device at a
point gives each scanner: the log-distance path loss, minus a loss per wall in
between. Real scanners differ by a few dB (antenna, enclosure, placement), and so do
devices (Bermuda's reference power is one number for all of them). Each recorded
reading gives one equation:

    measured dB - path loss dB = scanner offset + device offset - walls * wall loss

solved by least squares for the offsets of every scanner and recorded device, and the
wall loss. Only differences between scanners and devices can be told apart, so the
scanner offsets average to 0. Weak priors keep them near their defaults when a spot
says little.

How well it works is told by locating every spot from its readings, with the default
parameters and with calibrated ones: each spot with a calibration made without it
when there are enough spots, so the improvement isn't measured on the data it was
fitted to.

Knows nothing about Home Assistant: calibration.py there records the spots.
"""

from __future__ import annotations

import math
from typing import Any

from .geometry import FloorGeometry
from .sensors import BleSensorModel

# A calibration needs readings from this many spots.
MIN_SPOTS = 3
DEFAULT_WALL_LOSS = 5.0
WALL_LOSS_RANGE = (0.0, 15.0)
OFFSET_RANGE = (-20.0, 20.0)
# Spread of a spot's reading (the median of many, steadier than one), and of the
# priors, in dB
NOISE = 3.0
OFFSET_PRIOR = 8.0
WALL_PRIOR = 4.0
# Spots are located on a grid this fine, meters
LOCATE_CELL = 0.25
CARRY_HEIGHT = 1.0


def _db(distance: float, attenuation: float) -> float:
    return -10.0 * attenuation * math.log10(max(distance, 0.1))


def _rows(spots: list[dict], geometry: FloorGeometry, attenuation: float) -> list[dict]:
    """One equation per reading: {scanner, device, y, walls}."""
    rows = []
    for spot in spots:
        x, z = (float(v) for v in spot["position"])
        spot_attenuation = float(spot.get("attenuation") or attenuation)
        for scanner_id, reading in (spot.get("readings") or {}).items():
            distance = reading.get("distance")
            position = reading.get("position")
            if distance is None or not position:
                continue
            sx, sy, sz = (float(v) for v in position)
            straight = math.sqrt((x - sx) ** 2 + (z - sz) ** 2 + (sy - CARRY_HEIGHT) ** 2)
            rows.append({
                "scanner": scanner_id,
                "device": spot["device"],
                "y": _db(float(distance), spot_attenuation) - _db(straight, attenuation),
                "walls": geometry.count_walls((sx, sz), (x, z)),
            })
    return rows


def _solve(matrix: list[list[float]], vector: list[float]) -> list[float]:
    """Solves matrix · x = vector by Gaussian elimination with partial pivoting."""
    n = len(vector)
    a = [row[:] + [vector[i]] for i, row in enumerate(matrix)]
    for col in range(n):
        pivot = max(range(col, n), key=lambda r: abs(a[r][col]))
        if abs(a[pivot][col]) < 1e-12:
            continue
        a[col], a[pivot] = a[pivot], a[col]
        for r in range(n):
            if r != col and a[r][col]:
                factor = a[r][col] / a[col][col]
                for c in range(col, n + 1):
                    a[r][c] -= factor * a[col][c]
    return [a[i][n] / a[i][i] if abs(a[i][i]) > 1e-12 else 0.0 for i in range(n)]


def fit(spots: list[dict], geometry: FloorGeometry, attenuation: float) -> dict[str, Any] | None:
    """The calibration from `spots` [{device, position: [x, z], attenuation,
    readings: {scanner id: {distance or None, position: [x, y, z]}}}]:
    {scanner_offsets: {id: dB}, device_offsets: {id: dB}, wall_loss, readings},
    None without readings from MIN_SPOTS spots."""
    heard = sum(1 for spot in spots if any(r.get("distance") is not None for r in (spot.get("readings") or {}).values()))
    if heard < MIN_SPOTS:
        return None
    rows = _rows(spots, geometry, attenuation)
    scanners = sorted({row["scanner"] for row in rows})
    devices = sorted({row["device"] for row in rows})
    index = {("s", s): i for i, s in enumerate(scanners)}
    index.update({("d", d): len(scanners) + i for i, d in enumerate(devices)})
    wall = len(scanners) + len(devices)
    n = wall + 1

    # Normal equations of the weighted least squares, priors included
    matrix = [[0.0] * n for _ in range(n)]
    vector = [0.0] * n

    def add(coefficients: dict[int, float], target: float, weight: float) -> None:
        for i, ci in coefficients.items():
            vector[i] += weight * ci * target
            for j, cj in coefficients.items():
                matrix[i][j] += weight * ci * cj

    for row in rows:
        add({index[("s", row["scanner"])]: 1.0, index[("d", row["device"])]: 1.0, wall: -float(row["walls"])}, row["y"], 1 / NOISE**2)
    for i in range(wall):
        add({i: 1.0}, 0.0, 1 / OFFSET_PRIOR**2)
    add({wall: 1.0}, DEFAULT_WALL_LOSS, 1 / WALL_PRIOR**2)
    # Scanner offsets average to 0: the devices' offsets carry the rest
    add({index[("s", s)]: 1.0 for s in scanners}, 0.0, 1e3)

    solution = _solve(matrix, vector)
    clamp = lambda value, low, high: max(low, min(high, value))  # noqa: E731
    return {
        "scanner_offsets": {s: round(clamp(solution[index[("s", s)]], *OFFSET_RANGE), 2) for s in scanners},
        "device_offsets": {d: round(clamp(solution[index[("d", d)]], *OFFSET_RANGE), 2) for d in devices},
        "wall_loss": round(clamp(solution[wall], *WALL_LOSS_RANGE), 2),
        "readings": len(rows),
    }


def residual_rms(spots: list[dict], geometry: FloorGeometry, attenuation: float, calibration: dict | None) -> float | None:
    """How far the readings are from the model, root mean square in dB."""
    rows = _rows(spots, geometry, attenuation)
    if not rows:
        return None
    calibration = calibration or {}
    scanner_offsets = calibration.get("scanner_offsets") or {}
    device_offsets = calibration.get("device_offsets") or {}
    wall_loss = calibration.get("wall_loss", DEFAULT_WALL_LOSS)
    total = 0.0
    for row in rows:
        predicted = scanner_offsets.get(row["scanner"], 0.0) + device_offsets.get(row["device"], 0.0) - row["walls"] * wall_loss
        total += (row["y"] - predicted) ** 2
    return round(math.sqrt(total / len(rows)), 2)


def corrected_distance(distance: float, device_offset: float, attenuation: float) -> float:
    """A device's Bermuda distance as a device with offset 0 would give it."""
    return distance * 10 ** (device_offset / (10.0 * attenuation))


def _grid(geometry: FloorGeometry) -> list[tuple[float, float]]:
    min_x, min_z, max_x, max_z = geometry.bounds
    points = []
    x = math.floor(min_x / LOCATE_CELL) * LOCATE_CELL + LOCATE_CELL / 2
    while x < max_x:
        z = math.floor(min_z / LOCATE_CELL) * LOCATE_CELL + LOCATE_CELL / 2
        while z < max_z:
            if geometry.room_at((x, z)) != -1:
                points.append((x, z))
            z += LOCATE_CELL
        x += LOCATE_CELL
    return points


def locate(spot: dict, geometry: FloorGeometry, attenuation: float, calibration: dict | None,
           grid: list[tuple[float, float]] | None = None) -> tuple[float, float] | None:
    """Where the scanner model puts a device with the spot's readings: the most likely
    point of the grid over the rooms. None if no scanner heard it."""
    calibration = calibration or {}
    scanner_offsets = calibration.get("scanner_offsets") or {}
    device_offset = (calibration.get("device_offsets") or {}).get(spot["device"], 0.0)
    wall_loss = calibration.get("wall_loss", DEFAULT_WALL_LOSS)
    spot_attenuation = float(spot.get("attenuation") or attenuation)

    models = []
    for scanner_id, reading in (spot.get("readings") or {}).items():
        position = reading.get("position")
        if not position:
            continue
        model = BleSensorModel(scanner_id, tuple(float(v) for v in position), {}, attenuation=attenuation,
                               wall_loss=wall_loss, offset=scanner_offsets.get(scanner_id, 0.0), carry_height=CARRY_HEIGHT)
        model.prepare(geometry)
        distance = reading.get("distance")
        if distance is not None:
            # In the model's dB scale: what the spot's attenuation measured
            db = _db(float(distance), spot_attenuation) - device_offset
            distance = 10 ** (-db / (10.0 * attenuation))
        models.append((model, distance))
    if not any(distance is not None for _, distance in models):
        return None

    best, best_score = None, -math.inf
    for point in grid if grid is not None else _grid(geometry):
        score = sum(model.log_likelihood(point, distance) for model, distance in models)
        if score > best_score:
            best, best_score = point, score
    return best


def evaluate(spots: list[dict], geometry: FloorGeometry, attenuation: float) -> dict[str, Any]:
    """The calibration of all spots and how well each spot is located:
    {fit, rms_before, rms_after, spots: {id: {before, after, error_before, error_after}},
    error_before, error_after: mean meters, left_out: whether each spot was located with
    a calibration made without it}."""
    calibration = fit(spots, geometry, attenuation)
    result: dict[str, Any] = {
        "fit": calibration,
        "rms_before": residual_rms(spots, geometry, attenuation, None),
        "rms_after": residual_rms(spots, geometry, attenuation, calibration) if calibration else None,
        "spots": {},
        "error_before": None,
        "error_after": None,
        "left_out": False,
    }
    grid = _grid(geometry)
    left_out = calibration is not None and len(spots) > MIN_SPOTS
    result["left_out"] = left_out
    before_errors, after_errors = [], []
    for spot in spots:
        truth = tuple(float(v) for v in spot["position"])
        entry: dict[str, Any] = {}
        before = locate(spot, geometry, attenuation, None, grid)
        if before is not None:
            entry["before"] = [round(before[0], 2), round(before[1], 2)]
            entry["error_before"] = round(math.dist(before, truth), 2)
            before_errors.append(entry["error_before"])
        if calibration is not None:
            own = fit([s for s in spots if s is not spot], geometry, attenuation) if left_out else calibration
            after = locate(spot, geometry, attenuation, own or calibration, grid)
            if after is not None:
                entry["after"] = [round(after[0], 2), round(after[1], 2)]
                entry["error_after"] = round(math.dist(after, truth), 2)
                after_errors.append(entry["error_after"])
        result["spots"][spot["id"]] = entry
    if before_errors:
        result["error_before"] = round(sum(before_errors) / len(before_errors), 2)
    if after_errors:
        result["error_after"] = round(sum(after_errors) / len(after_errors), 2)
    return result


def summarize(readings: list[float | None]) -> float | None:
    """One distance from the readings of a scanner while recording a spot: their median,
    None (not heard) if it gave a distance less than half of the time."""
    values = sorted(v for v in readings if v is not None)
    if not values or len(values) * 2 < len(readings):
        return None
    middle = len(values) // 2
    return round(values[middle] if len(values) % 2 else (values[middle - 1] + values[middle]) / 2, 2)
