"""Changes to the floor plan made on the Home Assistant page.
Run: pytest tests/localization
"""

import pytest

import math

from localization.discovery import discover_mmwave, placements, rotate_yxz, scanner_list, unplaced_mmwave, unrotate_yxz
from localization.plan_edits import (
    PlanEditError,
    delete_door,
    edit_room,
    place_device,
    remove_device_card,
    save_door,
)

PLAN = {
    "version": 2,
    "rooms": [
        {"name": "Living Room", "height": 2.5, "polygon": [[0, 0], [5, 0], [5, 4], [0, 4]]},
        {"name": "Kitchen", "height": 2.5, "polygon": [[5.05, 0], [9, 0], [9, 4], [5.05, 4]]},
        {"name": "Hall", "height": 2.5, "polygon": [[0, 6], [9, 6], [9, 8], [0, 8]]},
    ],
    "doors": [{
        "id": 3, "rooms": ["Living Room", "Kitchen"],
        "room1": [[5, 2.1, 1.5], [5, 2.1, 2.5]],
        "room2": [[5.05, 2.1, 1.5], [5.05, 2.1, 2.5]],
    }],
    "entities": [{"id": "light.lamp", "room": "Living Room", "position": [1, 1, 1]}, {"id": "light.oven", "room": "Kitchen"}],
    "reference": [[0, 0, 0], [1, 0, 0]],
}


def test_rename_updates_doors_and_entities():
    plan = edit_room(PLAN, "Living Room", name=" Lounge ")
    assert [room["name"] for room in plan["rooms"]] == ["Lounge", "Kitchen", "Hall"]
    assert plan["doors"][0]["rooms"] == ["Lounge", "Kitchen"]
    assert [e["room"] for e in plan["entities"]] == ["Lounge", "Kitchen"]
    # Everything else stays, the original isn't touched
    assert plan["reference"] == PLAN["reference"]
    assert PLAN["rooms"][0]["name"] == "Living Room"


@pytest.mark.parametrize("name, message", [
    ("", "1 to 64"),
    ("Kitchen", "already"),
    ("Bed.room", "can't contain ."),
    ("a" * 65, "1 to 64"),
])
def test_bad_names(name, message):
    with pytest.raises(PlanEditError, match=message):
        edit_room(PLAN, "Living Room", name=name)


def test_same_name_is_fine():
    assert edit_room(PLAN, "Living Room", name="Living Room")["rooms"][0]["name"] == "Living Room"


def test_unknown_room():
    with pytest.raises(PlanEditError, match="no room"):
        edit_room(PLAN, "Attic", name="Loft")


def test_reshape_moves_doors_onto_the_wall():
    # The living room's east wall moves 20 cm west
    plan = edit_room(PLAN, "Living Room", polygon=[[0, 0], [4.8, 0], [4.8, 4], [0, 4]])
    door = plan["doors"][0]
    assert door["room1"] == [[4.8, 2.1, 1.5], [4.8, 2.1, 2.5]]
    assert door["room2"] == PLAN["doors"][0]["room2"]


def test_reshape_far_leaves_doors():
    plan = edit_room(PLAN, "Living Room", polygon=[[0, 0], [3, 0], [3, 4], [0, 4]])
    assert plan["doors"][0]["room1"] == PLAN["doors"][0]["room1"]


@pytest.mark.parametrize("polygon, message", [
    ([[0, 0], [1, 0]], "3 to"),
    ([[0, 0], [2, 2], [2, 0], [0, 2]], "cross"),
    ([[0, 0], [0.01, 0], [1, 1]], "on top"),
    ([[0, 0], [0.4, 0], [0.4, 0.4]], "0.25"),
    ([[0, 0], [1, float("nan")], [1, 1]], "finite"),
])
def test_bad_polygons(polygon, message):
    with pytest.raises(PlanEditError, match=message):
        edit_room(PLAN, "Living Room", polygon=polygon)


def test_height():
    assert edit_room(PLAN, "Kitchen", height=2.71)["rooms"][1]["height"] == 2.71
    with pytest.raises(PlanEditError):
        edit_room(PLAN, "Kitchen", height=0.5)


def test_add_door_between_rooms():
    plan, door_id = save_door(PLAN, None, [[5.02, 3.0], [5.02, 3.8]])
    assert door_id == 4
    door = plan["doors"][-1]
    assert sorted(door["rooms"]) == ["Kitchen", "Living Room"]
    sides = {door["rooms"][0]: door["room1"], door["rooms"][1]: door["room2"]}
    assert sides["Living Room"] == [[5, 2.0, 3.0], [5, 2.0, 3.8]]
    assert sides["Kitchen"] == [[5.05, 2.0, 3.0], [5.05, 2.0, 3.8]]


def test_door_needs_two_rooms():
    # The living room's west wall has no room behind it
    with pytest.raises(PlanEditError, match="between two rooms"):
        save_door(PLAN, None, [[0, 1], [0, 2]])
    with pytest.raises(PlanEditError, match="at least"):
        save_door(PLAN, None, [[5, 1], [5, 1.1]])


def test_move_door_keeps_its_height():
    plan, door_id = save_door(PLAN, 3, [[5.02, 0.5], [5.02, 1.4]])
    assert door_id == 3 and len(plan["doors"]) == 1
    assert plan["doors"][0]["room1"][0][1] == 2.1
    with pytest.raises(PlanEditError, match="no such door"):
        save_door(PLAN, 99, [[5, 0.5], [5, 1.4]])


def test_delete_door():
    assert delete_door(PLAN, 3)["doors"] == []
    with pytest.raises(PlanEditError):
        delete_door(PLAN, 4)


# Placing scanners

PROXY = {"id": "dev_proxy", "name": "Kitchen Proxy", "entities": [{"id": "sensor.proxy_uptime", "name": "Kitchen Proxy Uptime"}]}
PHONE = {"id": "dev_phone", "name": "Nils Phone", "entities": [
    {"id": "sensor.nils_phone_distance_to_kitchen_proxy", "name": "Nils Phone Distance to Kitchen Proxy"},
    {"id": "sensor.nils_phone_distance_to_hall_proxy", "name": "Nils Phone Distance to Hall Proxy"},
]}
DEVICES = [PROXY, PHONE]


def test_unrotate_undoes_rotate():
    rotation = [0.3, -1.2, 0.7]
    vector = (0.4, -0.2, 1.5)
    back = unrotate_yxz(rotation, rotate_yxz(rotation, vector))
    assert all(math.isclose(a, b, abs_tol=1e-9) for a, b in zip(back, vector))


def test_place_device_without_card_adds_one():
    plan, how = place_device(PLAN, "dev_proxy", [7, 1.2, 1], "Kitchen Proxy")
    assert how == "card"
    card = plan["entities"][-1]
    assert card["id"] == "device_card.dev_proxy" and card["room"] == "Kitchen"
    assert card["position"] == [7, 1.2, 1] and card["rotation"] == [0, 0, 0]
    assert card["options"]["title"] == "Kitchen Proxy" and card["options"]["children"] == []
    assert placements(plan, DEVICES)["dev_proxy"]["position"] == (7, 1.2, 1)
    assert len(PLAN["entities"]) == 2


def test_place_device_with_card_moves_its_marker():
    card = {"id": "device_card.dev_proxy", "room": "Kitchen", "position": [8, 1.5, 3], "rotation": [0, math.pi / 2, 0], "scale": 2.0,
            "options": {"title": "Proxy", "children": [{"id": "sensor.proxy_uptime"}]}}
    base = {**PLAN, "entities": [*PLAN["entities"], card]}
    plan, how = place_device(base, "dev_proxy", [6, 0.5, 1], "Kitchen Proxy")
    assert how == "marker"
    moved = plan["entities"][-1]
    # The card stays, the localization finds the device at the marker
    assert moved["position"] == [8, 1.5, 3] and moved["options"]["children"] == [{"id": "sensor.proxy_uptime"}]
    position = placements(plan, DEVICES)["dev_proxy"]["position"]
    assert all(math.isclose(a, b, abs_tol=0.002) for a, b in zip(position, (6, 0.5, 1)))

    # Back at the card, the marker goes
    plan, how = place_device(plan, "dev_proxy", [8, 1.5, 3])
    assert how == "card" and "device_offset" not in plan["entities"][-1]["options"]


@pytest.mark.parametrize("position, message", [
    ([5.02, 1, 5], "inside a room"),
    ([1, -1, 1], "0 to 10 m"),
    ([1, 1], "x, y, z"),
])
def test_place_device_refused(position, message):
    with pytest.raises(PlanEditError, match=message):
        place_device(PLAN, "dev_proxy", position)


def test_remove_device_card():
    plan, _ = place_device(PLAN, "dev_proxy", [7, 1.2, 1], "Kitchen Proxy")
    assert remove_device_card(plan, "dev_proxy")["entities"] == PLAN["entities"]
    with pytest.raises(PlanEditError, match="no card"):
        remove_device_card(PLAN, "dev_proxy")


def test_scanner_list():
    plan, _ = place_device(PLAN, "dev_proxy", [7, 1.2, 1], "Kitchen Proxy")
    scanners = scanner_list(plan, DEVICES)
    assert [s["name"] for s in scanners] == ["Hall Proxy", "Kitchen Proxy"]
    hall, kitchen = scanners
    assert hall["device_id"] is None and hall["placed"] is None
    assert kitchen["device_id"] == "dev_proxy" and kitchen["targets"] == ["sensor.nils_phone_distance_to_kitchen_proxy"]
    assert kitchen["mmwave"] is None
    assert kitchen["placed"] == {"position": [7, 1.2, 1], "how": "card", "card": [7, 1.2, 1], "facing": [0.0, 1.0], "facing_set": False}
    assert scanner_list(None, DEVICES)[1]["placed"] is None


RADAR = {"id": "dev_radar", "name": "Presence Bedroom", "entities": [
    {"id": "sensor.presence_bedroom_target_1_x", "name": "Target 1 X"},
    {"id": "sensor.presence_bedroom_target_1_y", "name": "Target 1 Y"},
    {"id": "binary_sensor.presence_bedroom_presence", "name": "Presence", "device_class": "presence"},
]}


def test_scanner_list_has_mmwave_sensors_placed_or_not():
    radar = next(s for s in scanner_list(PLAN, [*DEVICES, RADAR]) if s["device_id"] == "dev_radar")
    assert radar["targets"] == [] and radar["placed"] is None
    assert radar["mmwave"] == {"kind": "targets", "entities": {1: ("sensor.presence_bedroom_target_1_x", "sensor.presence_bedroom_target_1_y")}}


def test_place_new_mmwave_sensor_facing():
    plan, how = place_device(PLAN, "dev_radar", [0.1, 1.6, 2], "Presence Bedroom", 90)
    assert how == "card"
    card = plan["entities"][-1]
    assert card["options"]["device_facing"] == 90
    # The new card is turned that way too, so it hangs on the wall in the app
    assert math.isclose(card["rotation"][1], math.pi / 2, abs_tol=0.001)
    sensor = discover_mmwave(plan, [RADAR])[0]
    assert all(math.isclose(a, b, abs_tol=1e-9) for a, b in zip(sensor["facing"], (1, 0)))


def test_turning_a_card_sensor_keeps_the_card():
    card = {"id": "device_card.dev_radar", "room": "Living Room", "position": [2, 1.5, 0.1], "rotation": [-math.pi / 2, 0, 0],
            "options": {"title": "Radar", "children": [{"id": "sensor.presence_bedroom_target_1_x"}]}}
    base = {**PLAN, "entities": [*PLAN["entities"], card]}
    # The card looks down: a ceiling sensor
    assert discover_mmwave(base, [RADAR])[0]["facing"] is None

    plan, how = place_device(base, "dev_radar", [2, 1.5, 0.1], facing=-90)
    turned = plan["entities"][-1]
    assert how == "card" and turned["rotation"] == card["rotation"] and turned["options"]["device_facing"] == 270
    facing = discover_mmwave(plan, [RADAR])[0]["facing"]
    assert all(math.isclose(a, b, abs_tol=1e-9) for a, b in zip(facing, (-1, 0)))
    assert scanner_list(plan, [RADAR])[0]["placed"]["facing_set"] is True

    # Moving it keeps the facing, None goes back to the card's
    plan, _ = place_device(plan, "dev_radar", [3, 1.5, 0.1])
    assert plan["entities"][-1]["options"]["device_facing"] == 270
    plan, _ = place_device(plan, "dev_radar", [3, 1.5, 0.1], facing=None)
    assert "device_facing" not in plan["entities"][-1]["options"]
    assert discover_mmwave(plan, [RADAR])[0]["facing"] is None


def test_unplaced_mmwave():
    assert unplaced_mmwave(PLAN, [*DEVICES, RADAR]) == [{"name": "Presence Bedroom", "kind": "targets"}]
    plan, _ = place_device(PLAN, "dev_radar", [1, 1.6, 0.1])
    assert unplaced_mmwave(plan, [*DEVICES, RADAR]) == []


@pytest.mark.parametrize("facing", ["north", True, float("nan")])
def test_place_device_refuses_bad_facing(facing):
    with pytest.raises(PlanEditError):
        place_device(PLAN, "dev_radar", [1, 1, 1], facing=facing)