"""Calibrating the Bluetooth localization from recorded spots.
Run: pytest tests/localization
"""

import math

import pytest

from localization.calibration import (
    CARRY_HEIGHT,
    MIN_SPOTS,
    corrected_distance,
    evaluate,
    fit,
    locate,
    summarize,
)
from localization.geometry import FloorGeometry
from localization.localizer import Localizer

A = 3.0
PLAN = {
    "rooms": [
        {"name": "Living", "polygon": [[0, 0], [6, 0], [6, 5], [0, 5]]},
        {"name": "Kitchen", "polygon": [[6, 0], [11, 0], [11, 5], [6, 5]]},
    ],
    "doors": [],
}
SCANNERS = {"a": [0.5, 1.5, 0.5], "b": [10.5, 1.0, 4.5], "c": [5.5, 2.0, 4.5]}
# The truth the spots are made with
OFFSETS = {"a": 6.0, "b": -3.0, "c": -3.0}
DEVICE = 4.0
WALL = 9.0


def reading(spot, scanner, geometry):
    sx, sy, sz = SCANNERS[scanner]
    x, z = spot
    straight = math.sqrt((x - sx) ** 2 + (z - sz) ** 2 + (sy - CARRY_HEIGHT) ** 2)
    db = -10 * A * math.log10(straight) - geometry.count_walls((sx, sz), (x, z)) * WALL + OFFSETS[scanner] + DEVICE
    return round(10 ** (-db / (10 * A)), 3)


def spots(points, device="phone"):
    geometry = FloorGeometry(PLAN)
    return [{
        "id": f"s{i}",
        "device": device,
        "position": list(point),
        "attenuation": A,
        "readings": {s: {"distance": reading(point, s, geometry), "position": SCANNERS[s]} for s in SCANNERS},
    } for i, point in enumerate(points)]


POINTS = [(1.5, 1.5), (4.5, 3.5), (2.5, 4.0), (8.0, 1.0), (9.5, 3.5), (7.0, 4.0)]


def test_needs_enough_spots():
    assert fit(spots(POINTS[:MIN_SPOTS - 1]), FloorGeometry(PLAN), A) is None


def test_fit_finds_offsets_and_wall_loss():
    result = fit(spots(POINTS), FloorGeometry(PLAN), A)
    # Only differences between scanners are known: they average to 0, the device carries the rest
    assert sum(result["scanner_offsets"].values()) == pytest.approx(0, abs=0.05)
    # The priors pull the offsets a bit towards 0 with only six spots
    assert result["scanner_offsets"]["a"] - result["scanner_offsets"]["b"] == pytest.approx(9, abs=1.0)
    assert result["device_offsets"]["phone"] == pytest.approx(DEVICE, abs=0.5)
    assert result["wall_loss"] == pytest.approx(WALL, abs=0.5)
    assert result["readings"] == len(POINTS) * len(SCANNERS)


def test_calibrated_model_locates_better():
    result = evaluate(spots(POINTS), FloorGeometry(PLAN), A)
    assert result["left_out"] is True
    assert result["rms_after"] < result["rms_before"]
    assert result["error_after"] < result["error_before"]
    assert result["error_after"] < 0.5, result
    assert set(result["spots"]) == {f"s{i}" for i in range(len(POINTS))}
    assert all("before" in entry and "after" in entry for entry in result["spots"].values())


def test_noisy_readings_still_help():
    import random

    rng = random.Random(7)
    noisy = spots(POINTS + [(3.0, 1.0), (10.0, 1.5)])
    for spot in noisy:
        for value in spot["readings"].values():
            # About 3 dB of noise on each spot's reading
            value["distance"] = round(value["distance"] * 10 ** (rng.gauss(0, 3) / (10 * A)), 3)
    result = evaluate(noisy, FloorGeometry(PLAN), A)
    assert result["fit"]["wall_loss"] == pytest.approx(WALL, abs=3)
    assert result["error_after"] < result["error_before"], result


def test_unheard_scanner_and_no_readings():
    geometry = FloorGeometry(PLAN)
    spot = spots([(2, 2)])[0]
    spot["readings"]["b"]["distance"] = None
    assert locate(spot, geometry, A, None) is not None
    for value in spot["readings"].values():
        value["distance"] = None
    assert locate(spot, geometry, A, None) is None


def test_summarize():
    assert summarize([2.0, None, 3.0, 2.5]) == 2.5
    assert summarize([2.0, 4.0]) == 3.0
    assert summarize([None, None, 2.0]) is None
    assert summarize([]) is None


def test_device_offset_makes_it_sound_farther():
    assert corrected_distance(2.0, 0, A) == 2.0
    assert corrected_distance(2.0, 10 * A * math.log10(2), A) == pytest.approx(4.0)


def test_localizer_takes_the_calibration():
    scanners = [{"device_id": s, "position": p, "targets": {"phone": f"sensor.phone_{s}"}, "name": s} for s, p in SCANNERS.items()]
    calibration = {"scanner_offsets": {"a": 4.5}, "device_offsets": {"phone": 3.0}, "wall_loss": 8.0}
    localizer = Localizer(PLAN, scanners, attenuation=A, calibration=calibration)
    by_id = {sensor.id: sensor for sensor in localizer.sensors}
    assert by_id["a"].offset == 4.5 and by_id["b"].offset == 0.0
    assert by_id["a"].wall_loss == 8.0
    target, distance = by_id["a"].read("sensor.phone_a", "2.0")
    assert target == "phone" and distance == pytest.approx(corrected_distance(2.0, 3.0, A))
    # Without a calibration nothing changes
    plain = Localizer(PLAN, scanners, attenuation=A)
    assert plain.sensors[0].read("sensor.phone_a", "2.0") == ("phone", 2.0) and plain.sensors[0].wall_loss == 5.0
