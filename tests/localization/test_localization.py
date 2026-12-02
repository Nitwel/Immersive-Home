"""The BLE localization on a simulated house: a living room and a kitchen sharing a
wall with a door in it, two Bermuda scanners per room. Readings are made the way
Bermuda makes them, with walls and noise, and the walls a bit stronger than the
model assumes. Run: pytest tests/localization
"""

import math
import random

import pytest

from localization.discovery import discover, rotate_yxz, scanner_slug_of, slug
from localization.geometry import FloorGeometry
from localization.localizer import Localizer
from localization.particle_filter import ParticleFilter
from localization.sensors import BleSensorModel

TRUE_WALL_LOSS = 7.0
NOISE_DB = 4.0
STEP = 1.0

PLAN = {
    "rooms": [
        {"name": "Living", "height": 2.5, "polygon": [[0, 0], [5, 0], [5, 4], [0, 4]]},
        {"name": "Kitchen", "height": 2.5, "polygon": [[5, 0], [9, 0], [9, 4], [5, 4]]},
    ],
    "doors": [
        {"id": 1, "rooms": ["Living", "Kitchen"], "room1": [[5, 0, 1.5], [5, 2, 2.5]], "room2": [[5, 0, 1.5], [5, 2, 2.5]]},
    ],
}

SCANNERS = {
    "living_a": (0.5, 2.0, 0.5),
    "living_b": (4.5, 2.0, 3.5),
    "kitchen_a": (8.5, 2.0, 0.5),
    "kitchen_b": (5.5, 2.0, 3.5),
}


@pytest.fixture
def geometry():
    return FloorGeometry(PLAN)


@pytest.fixture
def sensors(geometry):
    result = []
    for scanner_id, position in SCANNERS.items():
        sensor = BleSensorModel(scanner_id, position, {"phone": f"sensor.phone_distance_to_{scanner_id}"})
        sensor.prepare(geometry)
        result.append(sensor)
    return result


def bermuda_distance(sensor, geometry, point, rng):
    """What Bermuda would report for a phone at `point`: a distance, or None if lost."""
    height = sensor.position[1] - sensor.carry_height
    distance = math.sqrt((point[0] - sensor.position[0]) ** 2 + (point[1] - sensor.position[2]) ** 2 + height**2)
    walls = geometry.count_walls((sensor.position[0], sensor.position[2]), point)
    db = -10 * sensor.attenuation * math.log10(distance) - walls * TRUE_WALL_LOSS + rng.gauss(0, NOISE_DB)
    reported = 10 ** (-db / (10 * sensor.attenuation))
    return reported if reported <= sensor.max_distance else None


def track(sensors, geometry, path, seed=7):
    rng = random.Random(42)
    particle_filter = ParticleFilter(geometry, rng=random.Random(seed))
    for point in path:
        particle_filter.predict(STEP)
        readings = [(sensor, bermuda_distance(sensor, geometry, point, rng)) for sensor in sensors]
        particle_filter.update(readings, STEP / 2)
    return particle_filter.estimate()


def test_walls(geometry):
    assert geometry.count_walls((2, 0.5), (8, 0.5)) == 1, "the shared wall counts once"
    assert geometry.count_walls((2, 2), (8, 2)) == 0, "the door opening is no wall"
    assert geometry.count_walls((-1, 0.5), (8, 0.5)) == 2, "outer wall and shared wall"


def test_moving(geometry):
    assert not geometry.can_move((4.9, 0.5), (5.1, 0.5)), "can't step through the wall"
    assert geometry.can_move((4.9, 2), (5.1, 2)), "can step through the door"
    assert not geometry.can_move((8.9, 2), (9.1, 2)), "can't step outside"


def test_not_heard_points_away(sensors):
    near = sensors[0].log_likelihood((1, 1), None)
    far = sensors[0].log_likelihood((30, 30), None)
    assert far > near


def test_resting_in_the_kitchen(sensors, geometry):
    estimate = track(sensors, geometry, [(7, 2.5)] * 20)
    assert estimate["room"] == "Kitchen"
    assert estimate["rooms"]["Kitchen"] > 0.8
    assert math.dist(estimate["position"], (7, 2.5)) < 1.5


def test_kitchen_side_of_the_shared_wall(sensors, geometry):
    estimate = track(sensors, geometry, [(5.5, 3.2)] * 20)
    assert estimate["room"] == "Kitchen"


def test_walking_through_the_door(sensors, geometry):
    path = [(1.5, 1.5)] * 10
    path += [(1.5 + (7.5 - 1.5) * i / 12, 1.5 + 0.5 * i / 12) for i in range(13)]
    path += [(7.5, 2)] * 8
    estimate = track(sensors, geometry, path)
    assert estimate["room"] == "Kitchen"
    assert math.dist(estimate["position"], (7.5, 2)) < 1.5


def test_localizer_from_states(geometry):
    scanners = [
        {"device_id": scanner_id, "position": position,
         "targets": {"phone": f"sensor.phone_distance_to_{scanner_id}"}, "target_names": {"phone": "Nils Phone"}}
        for scanner_id, position in SCANNERS.items()
    ]
    localizer = Localizer(PLAN, scanners, seed=3)
    assert sorted(localizer.entities()) == sorted(f"sensor.phone_distance_to_{s}" for s in SCANNERS)

    # Distances without noise for a phone at (7, 2.5)
    phone = (7, 2.5)
    for sensor in localizer.sensors:
        height = sensor.position[1] - sensor.carry_height
        distance = math.sqrt((phone[0] - sensor.position[0]) ** 2 + (phone[1] - sensor.position[2]) ** 2 + height**2)
        walls = geometry.count_walls((sensor.position[0], sensor.position[2]), phone)
        localizer.set_state(sensor.targets["phone"], f"{distance * 10 ** (walls * 5 / 30):.2f}")

    for _ in range(15):
        estimates = localizer.step(1.0)

    assert list(estimates) == ["phone"]
    estimate = estimates["phone"]
    assert estimate["name"] == "Nils Phone"
    assert estimate["room"] == "Kitchen"
    assert math.dist(estimate["position"], phone) < 1.0
    assert all(p >= 0.01 for p in estimate["rooms"].values())

    # Lost: every scanner reports unknown, the device is no longer published.
    for entity_id in localizer.entities():
        localizer.set_state(entity_id, "unknown")
    assert localizer.step(1.0) == {}
    assert "phone" not in localizer.filters

    # Unavailable sensors are left out instead of counting as "not heard".
    for entity_id in localizer.entities():
        localizer.set_state(entity_id, "unavailable")
    assert localizer._readings == {}


def test_localizer_without_rooms():
    localizer = Localizer({"rooms": [], "doors": []}, [{"device_id": "a", "position": (0, 2, 0), "targets": {"p": "sensor.p_distance_to_a"}}])
    assert localizer.entities() == []
    assert localizer.step(1.0) == {}


# Discovery


DEVICES = [
    {"id": "dev_kitchen", "name": "Kitchen Proxy", "entities": [{"id": "sensor.kitchen_proxy_uptime", "name": "Kitchen Proxy Uptime"}]},
    {"id": "dev_tv", "name": "TV Proxy", "entities": [{"id": "sensor.tv_proxy_uptime", "name": "TV Proxy Uptime"}]},
    {"id": "dev_plug", "name": "Hallway Plug", "entities": [{"id": "switch.hallway_plug", "name": "Hallway Plug"}]},
    {"id": "dev_unplaced", "name": "Garage Proxy", "entities": []},
    {"id": "dev_lamp", "name": "Lamp", "entities": [{"id": "light.lamp", "name": "Lamp"}]},
    {"id": "dev_phone", "name": "Nils Phone", "entities": [
        {"id": "sensor.nils_phone_area", "name": "Nils Phone Area"},
        {"id": "sensor.nils_phone_distance_to_kitchen_proxy", "name": "Nils Phone Distance to Kitchen Proxy"},
        {"id": "sensor.nils_phone_unfiltered_distance_to_kitchen_proxy", "name": "Nils Phone Unfiltered Distance to Kitchen Proxy"},
        # Only the entity's own name, as the entity registry has it
        {"id": "sensor.nils_phone_distance_to_tv_proxy", "name": "Distance to TV Proxy"},
        {"id": "sensor.nils_phone_distance_to_hallway_plug", "name": None},
        {"id": "sensor.nils_phone_distance_to_garage_proxy", "name": "Nils Phone Distance to Garage Proxy"},
    ]},
    {"id": "dev_watch", "name": "Watch", "entities": [
        {"id": "sensor.watch_distance_to_kitchen_proxy", "name": "Watch Distance to Kitchen Proxy"},
    ]},
]

TV_CARD = {"position": [1.0, 1.5, 1.0], "rotation": [0, math.pi / 2, 0], "offset": [0, -0.8, -1]}

DISCOVERY_PLAN = {
    "rooms": PLAN["rooms"],
    "doors": [],
    "entities": [
        {"id": "device_card.dev_kitchen", "room": "Kitchen", "position": [7, 2, 1], "rotation": [0, 0, 0], "scale": 1},
        # Also placed as a single entity: the card wins.
        {"id": "sensor.kitchen_proxy_uptime", "room": "Kitchen", "position": [0, 0, 0], "rotation": [0, 0, 0], "scale": 1},
        {"id": "device_card.dev_tv", "room": "Living", "position": TV_CARD["position"], "rotation": TV_CARD["rotation"],
         "scale": 2, "options": {"title": "TV Proxy", "children": [], "device_offset": TV_CARD["offset"]}},
        {"id": "switch.hallway_plug", "room": "Living", "position": [3, 0.3, 3], "rotation": [0, 0, 0], "scale": 1},
        {"id": "light.lamp", "room": "Living", "position": [2, 1, 2], "rotation": [0, 0, 0], "scale": 1},
    ],
}


def test_slugs():
    assert slug("Küche  Proxy (2)") == "k_che_proxy_2"
    assert scanner_slug_of("sensor.a_distance_to_b_c") == "b_c"
    assert scanner_slug_of("sensor.a_unfiltered_distance_to_b") == ""
    assert scanner_slug_of("sensor.x", "Phone Distance to Office") == "office"
    assert scanner_slug_of("sensor.x", "Distance to Office") == "office"
    assert scanner_slug_of("sensor.x", "Phone Unfiltered Distance to Office") == ""
    assert scanner_slug_of("light.a_distance_to_b") == ""


def test_rotation_matches_godot():
    # Basis.from_euler(Vector3(0, PI / 2, 0)) * Vector3(0, -0.8, -1) in Godot
    assert rotate_yxz([0, math.pi / 2, 0], [0, -0.8, -1]) == pytest.approx((-1, -0.8, 0))
    # Pitch then yaw: Ry(90°) * Rx(90°) * (0, 0, -1) = Ry * (0, 1, 0)
    assert rotate_yxz([math.pi / 2, math.pi / 2, 0], [0, 0, -1]) == pytest.approx((0, 1, 0), abs=1e-9)
    assert rotate_yxz([0, 0, math.pi / 2], [1, 0, 0]) == pytest.approx((0, 1, 0), abs=1e-9)


def test_discovery():
    scanners = {s["device_id"]: s for s in discover(DISCOVERY_PLAN, DEVICES)}
    assert set(scanners) == {"dev_kitchen", "dev_tv", "dev_plug"}

    kitchen = scanners["dev_kitchen"]
    assert kitchen["position"] == (7, 2, 1), "at its card, not its single entity"
    assert kitchen["targets"] == {
        "dev_phone": "sensor.nils_phone_distance_to_kitchen_proxy",
        "dev_watch": "sensor.watch_distance_to_kitchen_proxy",
    }
    assert kitchen["target_names"]["dev_phone"] == "Nils Phone"

    assert scanners["dev_tv"]["position"] == pytest.approx((0.0, 0.7, 1.0)), "at its marker"
    assert scanners["dev_plug"]["position"] == (3, 0.3, 3), "found by its entity id alone"
