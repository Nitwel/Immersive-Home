"""Changes to the floor plan made on the Home Assistant page.
Run: pytest tests/localization
"""

import pytest

from localization.plan_edits import PlanEditError, delete_door, edit_room, save_door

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
