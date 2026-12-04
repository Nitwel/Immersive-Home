"""Rooms in Home Assistant: who is in which room, and which area a room is in.
Run: pytest tests/localization
"""

from localization.areas import match_area, normalize, placed_rooms, room_names
from localization.localizer import Localizer
from localization.presence import SOMEONE, room_presence

from test_localization import PLAN
from test_mmwave import scanners


def ble(name, room, share=0.9):
    return {"name": name, "kind": "ble", "position": [1, 1], "radius": 0.5, "room": room, "rooms": {room: share}}


def someone(room):
    return {"name": "", "kind": "mmwave", "position": [1, 1], "radius": 0.3, "room": room, "rooms": {room: 1.0}}


def test_presence_counts_people_per_room():
    targets = {"phone": ble("Nils Phone", "Kitchen"), "tag": ble("Keys", "Living"), "mmwave:radar:1": someone("Kitchen")}
    presence = room_presence(["Living", "Kitchen", "Hall"], targets)
    assert presence["Kitchen"] == {"people": 2, "names": ["Nils Phone", SOMEONE], "occupied": True}
    assert presence["Living"] == {"people": 1, "names": ["Keys"], "occupied": True}
    assert presence["Hall"] == {"people": 0, "names": [], "occupied": False}


def test_a_persons_devices_count_once():
    targets = {"phone": ble("Nils Phone", "Kitchen", 0.6), "watch": ble("Nils Watch", "Living", 0.9)}
    presence = room_presence(["Living", "Kitchen"], targets, owners={"phone": "Nils", "watch": "Nils"})
    assert presence["Living"]["names"] == ["Nils"], "where the more certain device is"
    assert presence["Kitchen"]["people"] == 0


def test_presence_sensors_and_unknown_rooms():
    targets = {"phone": ble("Nils Phone", "Garage"), "lost": {**ble("Lost", ""), "room": None}}
    presence = room_presence(["Living", "Kitchen"], targets, sensing={"Living"})
    assert presence["Living"] == {"people": 0, "names": [], "occupied": True}, "sensed, but nobody known"
    assert presence["Kitchen"]["occupied"] is False


def test_area_matching():
    areas = [
        {"id": "living_room", "name": "Living Room", "aliases": ["Lounge"]},
        {"id": "kueche", "name": "Küche", "aliases": []},
        {"id": "office_1", "name": "Office", "aliases": []},
        {"id": "office_2", "name": "office", "aliases": []},
    ]
    assert normalize("  Living_room ") == "living room"
    assert match_area("living-room", areas) == "living_room"
    assert match_area("Kuche", areas) == "kueche", "accents don't matter"
    assert match_area("lounge", areas) == "living_room", "by alias"
    assert match_area("Office", areas) is None, "two areas match"
    assert match_area("Garage", areas) is None
    assert match_area("", areas) is None


def test_room_names():
    plan = {"rooms": [{"name": "Living"}, {"name": " Kitchen "}, {"name": "Living"}, {"name": ""}]}
    assert room_names(plan) == ["Living", "Kitchen"]
    assert room_names(None) == []


def test_placed_rooms():
    devices = [
        {"id": "lamp", "name": "Lamp", "entities": [{"id": "light.lamp"}]},
        {"id": "plug", "name": "Plug", "entities": [{"id": "switch.plug"}]},
        {"id": "outside", "name": "Outside", "entities": [{"id": "switch.outside"}]},
        {"id": "unplaced", "name": "Unplaced", "entities": [{"id": "switch.unplaced"}]},
    ]
    plan = {**PLAN, "entities": [
        {"id": "light.lamp", "position": [2, 1, 2], "rotation": [0, 0, 0]},
        {"id": "device_card.plug", "position": [7, 1, 2], "rotation": [0, 0, 0]},
        {"id": "switch.outside", "position": [20, 1, 2], "rotation": [0, 0, 0]},
    ]}
    assert placed_rooms(plan, devices) == {"lamp": "Living", "plug": "Kitchen"}


def test_sensing_rooms():
    # On the wall line between Living and Kitchen (x = 5), looking into the kitchen
    presence = {"kind": "presence", "device_id": "fp1", "position": (5.0, 2.2, 2.0),
                "facing": (1.0, 0.0), "entities": ["binary_sensor.fp1"]}
    localizer = Localizer(PLAN, scanners(), [presence], seed=1)
    assert localizer.sensing_rooms() == set()
    localizer.set_state("binary_sensor.fp1", "on")
    assert localizer.sensing_rooms() == {"Kitchen"}
    localizer.set_state("binary_sensor.fp1", "off")
    assert localizer.sensing_rooms() == set()
