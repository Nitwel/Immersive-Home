"""What gets published (the stabilizer) and what the debug view gets.
Run: pytest tests/localization
"""

import pytest

from localization.discovery import scanner_name_of, unplaced_scanners
from localization.localizer import Localizer
from localization.room_sensor import room_sensor_values
from localization.stabilizer import MAX_AGE, Stabilizer

from test_localization import PLAN
from test_mmwave import LD2450, scanners


def estimate(x, z, radius=0.5, room="Kitchen", share=0.9, kind="ble"):
    return {"name": "Phone", "kind": kind, "position": [x, z], "radius": radius, "room": room, "rooms": {room: share}}


def test_new_devices_are_published_right_away():
    stabilizer = Stabilizer()
    assert stabilizer.update({"phone": estimate(1, 1)}, 0) == {"phone": estimate(1, 1)}
    assert stabilizer.update({"phone": estimate(1, 1)}, 1) is None, "nothing changed"


def test_wobbling_is_not_published():
    stabilizer = Stabilizer()
    stabilizer.update({"phone": estimate(1, 1)}, 0)
    for t, (x, z) in enumerate([(1.1, 1.05), (0.95, 1.1), (1.12, 0.9)], start=1):
        assert stabilizer.update({"phone": estimate(x, z, share=0.85)}, t) is None


def test_moving_is_published():
    stabilizer = Stabilizer()
    stabilizer.update({"phone": estimate(1, 1)}, 0)
    published = stabilizer.update({"phone": estimate(1.6, 1)}, 1)
    assert published["phone"]["position"] == [1.6, 1]


def test_an_unsure_estimate_needs_a_bigger_move():
    stabilizer = Stabilizer()
    stabilizer.update({"phone": estimate(1, 1, radius=2.0)}, 0)
    assert stabilizer.update({"phone": estimate(1.7, 1, radius=2.0)}, 1) is None
    assert stabilizer.update({"phone": estimate(2.2, 1, radius=2.0)}, 2) is not None


def test_room_and_certainty_changes_are_published():
    stabilizer = Stabilizer()
    stabilizer.update({"phone": estimate(5.1, 1)}, 0)
    assert stabilizer.update({"phone": estimate(5.0, 1, room="Living")}, 1)["phone"]["room"] == "Living"
    assert stabilizer.update({"phone": estimate(5.0, 1, room="Living", share=0.6)}, 2) is not None
    assert stabilizer.update({"phone": estimate(5.0, 1, room="Living", share=0.6, radius=1.2)}, 3) is not None


def test_others_keep_what_was_published():
    stabilizer = Stabilizer()
    stabilizer.update({"phone": estimate(1, 1), "watch": estimate(5, 3)}, 0)
    published = stabilizer.update({"phone": estimate(1.05, 1), "watch": estimate(7, 3)}, 1)
    assert published["phone"]["position"] == [1, 1], "the phone stays where it was published"
    assert published["watch"]["position"] == [7, 3]


def test_lost_devices_and_old_ones():
    stabilizer = Stabilizer()
    stabilizer.update({"phone": estimate(1, 1), "watch": estimate(5, 3)}, 0)
    assert stabilizer.update({"phone": estimate(1, 1)}, 1) == {"phone": estimate(1, 1)}, "the watch is lost"
    assert stabilizer.update({"phone": estimate(1.05, 1)}, MAX_AGE + 1) is not None, "sent again after a while"
    assert stabilizer.update({}, MAX_AGE + 2) == {}


def test_room_sensor():
    state, attributes = room_sensor_values({**estimate(1, 2, radius=0.8), "rooms": {"Kitchen": 0.82, "Living": 0.18}})
    assert state == "Kitchen"
    assert attributes == {"probability": 82, "rooms": {"Kitchen": 82, "Living": 18}, "x": 1, "z": 2, "radius": 0.8}


def test_room_sensor_without_a_room():
    assert room_sensor_values(None) == (None, {}), "no scanner hears it"
    state, attributes = room_sensor_values({**estimate(1, 2), "room": None, "rooms": {}})
    assert state is None, "outside every room"
    assert attributes["probability"] is None
    assert attributes["x"] == 1


def test_scanner_names():
    assert scanner_name_of("sensor.x", "Nils Phone Distance to Kitchen Proxy") == "Kitchen Proxy"
    assert scanner_name_of("sensor.nils_phone_distance_to_kitchen_proxy") == "kitchen_proxy"


def test_unplaced_scanners():
    devices = [
        {"id": "a", "name": "Kitchen Proxy", "entities": []},
        {"id": "b", "name": "Office Proxy", "entities": []},
        {"id": "phone", "name": "Phone", "entities": [
            {"id": "sensor.phone_distance_to_kitchen_proxy", "name": "Phone Distance to Kitchen Proxy"},
            {"id": "sensor.phone_distance_to_office_proxy", "name": "Phone Distance to Office Proxy"},
            {"id": "sensor.phone_distance_to_old_name", "name": "Phone Distance to Old Name"},
        ]},
    ]
    plan = {**PLAN, "entities": [{"id": "device_card.a", "position": [1, 2, 1], "rotation": [0, 0, 0]}]}
    assert unplaced_scanners(plan, devices) == [
        {"name": "Office Proxy", "reason": "not placed"},
        {"name": "Old Name", "reason": "no device"},
    ]


def test_debug():
    radar = {"kind": "targets", "device_id": "radar", "name": "Kitchen Radar", "position": (8.9, 1.2, 2.0),
             "facing": (-1.0, 0.0), "entities": LD2450}
    found = scanners()
    found[0]["name"] = "Living A"
    localizer = Localizer(PLAN, found, [radar], seed=1)
    localizer.set_state("sensor.phone_distance_to_living_a", "2.5")
    localizer.set_state("sensor.phone_distance_to_kitchen_a", "unknown")
    for x_entity, y_entity in LD2450.values():
        localizer.set_state(x_entity, "0")
        localizer.set_state(y_entity, "0")
    localizer.step(1.0)

    debug = localizer.debug(particles=30)
    living = next(s for s in debug["scanners"] if s["id"] == "living_a")
    assert living["name"] == "Living A"
    assert living["readings"] == {"phone": 2.5}
    kitchen = next(s for s in debug["scanners"] if s["id"] == "kitchen_a")
    assert kitchen["readings"] == {"phone": None}, "not heard"

    assert debug["mmwave"] == [{
        "id": "radar", "name": "Kitchen Radar", "kind": "targets", "position": [8.9, 1.2, 2.0],
        "facing": [-1.0, 0.0], "reach": 6.0, "half_angle": 60.0, "state": "empty", "detections": [],
    }]
    assert debug["targets"]["phone"]["name"] == "Nils Phone"
    assert 25 <= len(debug["targets"]["phone"]["particles"]) <= 35
    assert debug["targets"]["phone"]["matched"] is None
