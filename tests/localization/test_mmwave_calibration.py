"""Calibrating mmWave sensors that track people (LD2450) from recorded spots: where
the sensor really is and faces, and the sign of its x.
Run: pytest tests/localization
"""

import math

import pytest

from localization.geometry import FloorGeometry
from localization.localizer import Localizer
from localization.mmwave_calibration import (
    MAX_RMS,
    evaluate_sensor,
    fit,
    placed_pose,
    poses,
    project,
    summarize,
    to_meters,
    tracked_points,
)

from test_localization import PLAN

# Where the sensor really is: on the living room's left wall, turned 20° from +x,
# its x axis mirrored against the default
TRUTH = {"position": [0.1, 2.3], "facing": [math.cos(math.radians(20)), math.sin(math.radians(20))], "mirrored": True}
# Where its card was placed: 40 cm off, facing +x
SENSOR = {
    "device_id": "radar",
    "name": "Living Radar",
    "kind": "targets",
    "position": (0.1, 1.2, 1.9),
    "facing": (1.0, 0.0),
    "entities": {n: (f"sensor.radar_target_{n}_x", f"sensor.radar_target_{n}_y") for n in (1, 2, 3)},
}
POINTS = [(2.0, 1.5), (3.5, 3.0), (1.5, 3.5), (4.0, 1.0), (2.5, 2.5)]


def seen(pose, point):
    """The (x, y) a sensor at `pose` reports for a person at `point`."""
    fx, fz = pose["facing"]
    dx, dz = point[0] - pose["position"][0], point[1] - pose["position"][1]
    x, y = dx * -fz + dz * fx, dx * fx + dz * fz
    return (-x if pose["mirrored"] else x, y)


def spot(i, point, sensor=SENSOR, truth=TRUTH, noise=(0.0, 0.0)):
    x, y = seen(truth, point)
    return {
        "id": f"s{i}",
        "device": None,
        "position": list(point),
        "readings": {},
        "mmwave": {sensor["device_id"]: {"name": sensor["name"], "placed": placed_pose(sensor),
                                         "point": [x + noise[0], y + noise[1]], "seen": 20, "crowded": 0}},
    }


def test_project_inverts_what_the_sensor_sees():
    for point in POINTS:
        assert project(TRUTH, seen(TRUTH, point)) == pytest.approx(point)


def test_two_spots_fix_position_and_heading():
    result = fit([(seen(TRUTH, p), p) for p in POINTS[:2]])
    # Two spots can't tell the mirror: the default is kept, the fit is still exact
    # for those two spots but not for others
    assert not result["mirror_known"]
    assert result["mirrored"] is False
    assert result["rms"] == pytest.approx(0.0, abs=1e-3)


def test_three_spots_find_the_pose_and_the_mirror():
    result = fit([(seen(TRUTH, p), p) for p in POINTS])
    assert result["mirror_known"]
    assert result["mirrored"] is True
    assert result["position"] == pytest.approx(TRUTH["position"], abs=1e-3)
    assert result["facing"] == pytest.approx(TRUTH["facing"], abs=1e-3)
    assert result["rms"] < 1e-3


def test_unmirrored_sensor_stays_unmirrored():
    truth = {**TRUTH, "mirrored": False}
    result = fit([(seen(truth, p), p) for p in POINTS])
    assert result["mirrored"] is False
    assert result["position"] == pytest.approx(truth["position"], abs=1e-3)


def test_spots_in_a_line_dont_tell_the_mirror():
    line = [(1.0, 2.0), (2.0, 2.0), (3.0, 2.0), (4.0, 2.0)]
    result = fit([(seen(TRUTH, p), p) for p in line])
    assert not result["mirror_known"]
    assert result["mirrored"] is False


def test_one_spot_is_not_enough():
    assert fit([(seen(TRUTH, POINTS[0]), POINTS[0])]) is None


def test_evaluate_shows_the_improvement():
    noise = [(0.03, -0.02), (-0.04, 0.05), (0.02, 0.03), (-0.01, -0.04), (0.05, 0.0)]
    spots = [spot(i, p, noise=n) for i, (p, n) in enumerate(zip(POINTS, noise))]
    result = evaluate_sensor(spots, SENSOR)
    assert result["applied"]
    assert result["left_out"]
    assert result["spots"] == len(POINTS)
    assert result["shift"] == pytest.approx(0.4, abs=0.05)
    assert result["turn"] == pytest.approx(20, abs=2)
    assert result["error_after"] < 0.15
    assert result["error_before"] > 0.5
    assert set(result["results"]) == {s["id"] for s in spots}


def test_spots_that_disagree_are_not_applied():
    spots = [spot(i, p) for i, p in enumerate(POINTS)]
    spots[0]["mmwave"]["radar"]["point"] = [2.5, 0.5]
    result = evaluate_sensor(spots, SENSOR)
    assert result["fit"]["rms"] > MAX_RMS
    assert not result["applied"]
    assert poses(spots, [SENSOR]) == {}


def test_spots_from_before_the_card_was_moved_are_left_out():
    spots = [spot(i, p) for i, p in enumerate(POINTS)]
    moved = {**SENSOR, "position": (5.0, 1.2, 1.0)}
    result = evaluate_sensor(spots, moved)
    assert result["stale"] == len(POINTS)
    assert result["fit"] is None
    # A small nudge of the card keeps them
    nudged = {**SENSOR, "position": (0.3, 1.2, 2.0)}
    assert evaluate_sensor(spots, nudged)["spots"] == len(POINTS)


def test_spots_the_sensor_didnt_see_dont_count():
    spots = [spot(i, p) for i, p in enumerate(POINTS[:3])]
    spots[2]["mmwave"]["radar"]["point"] = None
    result = evaluate_sensor(spots, SENSOR)
    assert result["spots"] == 2
    assert "s2" not in result["results"]


def test_summarize_keeps_the_seconds_with_one_person():
    one = [(0.5, 2.0)]
    samples = [one, one, [(0.6, 2.1)], [(0.4, 1.9)], [(0.5, 2.0), (1.0, 3.0)], None]
    result = summarize(samples)
    assert result["point"] == [0.5, 2.0]
    assert result["seen"] == 4
    assert result["crowded"] == 1


def test_summarize_needs_half_the_seconds():
    samples = [[(0.5, 2.0)], [], [], [(0.5, 2.0), (1.0, 3.0)]]
    assert summarize(samples)["point"] is None


def test_states_to_points():
    assert to_meters("-383", "mm") == pytest.approx(-0.383)
    assert to_meters("unknown", "mm") is None
    assert tracked_points({1: (0.4, 2.0), 2: (0.0, 0.0), 3: (None, None)}) == [(0.4, 2.0)]
    assert tracked_points({1: (None, None)}) is None


def test_tracking_uses_the_calibrated_pose():
    """The localizer puts a person where they stand with the calibrated pose, and off by
    the card's error without it."""
    spots = [spot(i, p) for i, p in enumerate(POINTS)]
    person = (2.5, 3.0)
    x, y = seen(TRUTH, person)

    def detected(calibration):
        localizer = Localizer(PLAN, [], [SENSOR], calibration=calibration, seed=1)
        entities = SENSOR["entities"]
        for number, (x_entity, y_entity) in entities.items():
            value = (x, y) if number == 1 else (0.0, 0.0)
            localizer.set_state(x_entity, f"{value[0] * 1000:.0f}", {"unit_of_measurement": "mm"})
            localizer.set_state(y_entity, f"{value[1] * 1000:.0f}", {"unit_of_measurement": "mm"})
        (point,) = localizer.mmwave[0].detections()
        return point

    assert math.dist(detected(None), person) > 0.5
    calibrated = {"mmwave_poses": poses(spots, [SENSOR])}
    assert detected(calibrated) == pytest.approx(person, abs=0.01)
    # The card's height is kept
    localizer = Localizer(PLAN, [], [SENSOR], calibration=calibrated)
    assert localizer.mmwave[0].position[1] == pytest.approx(1.2)
    assert FloorGeometry(PLAN).room_at(person) != -1
