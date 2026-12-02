"""mmWave sensors in the localization: presence sensors (someone / nobody) and target
sensors (LD2450, people as points), in the simulated two-room house of
test_localization.py. Run: pytest tests/localization
"""

import math

import pytest

from localization.discovery import discover_mmwave, facing_of
from localization.geometry import FloorGeometry
from localization.localizer import Localizer
from localization.sensors import PresenceSensor, TargetSensor

from test_localization import PLAN, SCANNERS

# Facing +x (into the living room from its left wall): Ry(90°) * (0, 0, 1) = (1, 0, 0)
FACING_PLUS_X = [0, math.pi / 2, 0]
# Facing -x (into the kitchen from its right wall)
FACING_MINUS_X = [0, -math.pi / 2, 0]


@pytest.fixture
def geometry():
    return FloorGeometry(PLAN)


def scanners():
    return [
        {"device_id": scanner_id, "position": position,
         "targets": {"phone": f"sensor.phone_distance_to_{scanner_id}"}, "target_names": {"phone": "Nils Phone"}}
        for scanner_id, position in SCANNERS.items()
    ]


def ble_states(localizer, geometry, phone):
    """Bermuda's distances without noise for a phone at `phone`."""
    for sensor in localizer.sensors:
        height = sensor.position[1] - sensor.carry_height
        distance = math.sqrt((phone[0] - sensor.position[0]) ** 2 + (phone[1] - sensor.position[2]) ** 2 + height**2)
        walls = geometry.count_walls((sensor.position[0], sensor.position[2]), phone)
        localizer.set_state(sensor.targets["phone"], f"{distance * 10 ** (walls * 5 / 30):.2f}")


def ld2450_states(localizer, entities, sensor_position, facing, points):
    """The LD2450's x/y in mm for people at `points`, 0/0 for the unused targets."""
    fx, fz = facing
    rx, rz = -fz, fx
    for number, (x_entity, y_entity) in entities.items():
        if number <= len(points):
            dx = points[number - 1][0] - sensor_position[0]
            dz = points[number - 1][1] - sensor_position[2]
            x, y = dx * rx + dz * rz, dx * fx + dz * fz
        else:
            x = y = 0.0
        localizer.set_state(x_entity, f"{x * 1000:.0f}", {"unit_of_measurement": "mm"})
        localizer.set_state(y_entity, f"{y * 1000:.0f}", {"unit_of_measurement": "mm"})


LD2450 = {n: (f"sensor.kitchen_radar_target_{n}_x", f"sensor.kitchen_radar_target_{n}_y") for n in (1, 2, 3)}


def test_facing():
    assert facing_of([0, 0, 0]) == pytest.approx((0, 1))
    assert facing_of(FACING_PLUS_X) == pytest.approx((1, 0), abs=1e-9)
    # A card turned to look down from the ceiling
    assert facing_of([-math.pi / 2, 0, 0]) is None


def test_discovery():
    devices = [
        {"id": "radar", "name": "Kitchen Radar", "entities": [
            *[{"id": e, "name": e} for pair in LD2450.values() for e in pair],
            {"id": "binary_sensor.kitchen_radar_presence", "device_class": "occupancy"},
        ]},
        {"id": "fp1", "name": "Living Presence", "entities": [
            {"id": "binary_sensor.living_presence", "device_class": "presence"},
        ]},
        {"id": "pir", "name": "Hall Motion", "entities": [{"id": "binary_sensor.hall_motion", "device_class": "motion"}]},
        {"id": "unplaced", "name": "Garage Presence", "entities": [{"id": "binary_sensor.garage", "device_class": "presence"}]},
    ]
    plan = {**PLAN, "entities": [
        {"id": "device_card.radar", "position": [8.9, 1.2, 2], "rotation": FACING_MINUS_X},
        {"id": "binary_sensor.living_presence", "position": [0.1, 2.2, 2], "rotation": FACING_PLUS_X},
        {"id": "binary_sensor.hall_motion", "position": [3, 2, 3], "rotation": [0, 0, 0]},
    ]}

    sensors = {s["device_id"]: s for s in discover_mmwave(plan, devices)}
    assert set(sensors) == {"radar", "fp1"}, "motion sensors and unplaced ones are left out"
    assert sensors["radar"]["kind"] == "targets", "a radar that tracks people counts as one"
    assert sensors["radar"]["entities"] == LD2450
    assert sensors["radar"]["facing"] == pytest.approx((-1, 0), abs=1e-9)
    assert sensors["fp1"]["kind"] == "presence"
    assert sensors["fp1"]["entities"] == ["binary_sensor.living_presence"]


def test_coverage(geometry):
    sensor = PresenceSensor("p", (0.1, 2.2, 2), (1, 0), ["binary_sensor.p"])
    sensor.prepare(geometry)
    assert sensor.covers((3, 2)), "in front"
    assert sensor.covers((2, 3.5)), "inside the cone"
    assert not sensor.covers((0.5, 3.9)), "outside the cone"
    assert not sensor.covers((8, 0.5)), "behind the wall and out of reach"

    ceiling = PresenceSensor("c", (2.5, 2.4, 2), None, ["binary_sensor.c"])
    ceiling.prepare(geometry)
    assert ceiling.covers((1, 1)) and not ceiling.covers((7, 2)), "a circle, not through the wall"


def test_presence_states():
    sensor = PresenceSensor("p", (0, 2, 0), (1, 0), ["binary_sensor.a", "binary_sensor.b"])
    assert not sensor.is_empty(), "nothing known yet"
    sensor.set_state("binary_sensor.a", "off")
    assert sensor.is_empty()
    sensor.set_state("binary_sensor.b", "on")
    assert not sensor.is_empty()
    sensor.set_state("binary_sensor.b", "unavailable")
    assert sensor.is_empty(), "only what is known counts"


def kitchen_share(localizer, geometry, phone, steps=15):
    ble_states(localizer, geometry, phone)
    for _ in range(steps):
        estimates = localizer.step(1.0)
    return estimates["phone"]["rooms"].get("Kitchen", 0.0), estimates


def test_nobody_in_the_living_room(geometry):
    # Right behind the shared wall, the living room's scanner is close: Bluetooth
    # alone is unsure which room it is.
    phone = (5.4, 3.3)
    without, _ = kitchen_share(Localizer(PLAN, scanners(), seed=5), geometry, phone)

    presence = {"kind": "presence", "device_id": "living_presence", "position": (0.1, 2.2, 2.0),
                "facing": (1.0, 0.0), "entities": ["binary_sensor.living_presence"]}
    localizer = Localizer(PLAN, scanners(), [presence], seed=5)
    localizer.set_state("binary_sensor.living_presence", "off")
    with_presence, estimates = kitchen_share(localizer, geometry, phone)

    assert estimates["phone"]["room"] == "Kitchen"
    assert with_presence >= without
    assert with_presence > 0.95, f"{with_presence} with the living room empty, {without} without"


def test_target_sensor_points():
    sensor = TargetSensor("radar", (8.9, 1.2, 2.0), (-1.0, 0.0), LD2450)
    assert sensor.detections() == [] and not sensor.is_empty(), "nothing reported yet"
    for x_entity, y_entity in LD2450.values():
        sensor.set_state(x_entity, "0", {"unit_of_measurement": "mm"})
        sensor.set_state(y_entity, "0", {"unit_of_measurement": "mm"})
    assert sensor.is_empty(), "0/0 everywhere: nobody there"

    # 2 m straight out, then 1 m to the sensor's right: facing -x, the right is -z
    sensor.set_state(LD2450[1][0], "100", {"unit_of_measurement": "cm"})
    sensor.set_state(LD2450[1][1], "2000", {"unit_of_measurement": "mm"})
    assert sensor.detections() == [pytest.approx((6.9, 1.0))]

    # Hanging on the ceiling it can't place its points
    ceiling = TargetSensor("radar", (8.9, 2.4, 2.0), None, LD2450)
    ceiling.set_state(LD2450[1][0], "100")
    ceiling.set_state(LD2450[1][1], "2000")
    assert ceiling.detections() == []


def test_radar_pulls_the_phone_and_finds_someone_else(geometry):
    radar = {"kind": "targets", "device_id": "kitchen_radar", "position": (8.9, 1.2, 2.0),
             "facing": (-1.0, 0.0), "entities": LD2450}
    localizer = Localizer(PLAN, scanners(), [radar], seed=9)

    phone = (7.0, 3.0)
    someone = (6.2, 0.8)
    ble_states(localizer, geometry, phone)
    for _ in range(12):
        ld2450_states(localizer, LD2450, radar["position"], radar["facing"], [phone, someone])
        estimates = localizer.step(1.0)

    assert math.dist(estimates["phone"]["position"], phone) < 0.5, estimates["phone"]
    assert estimates["phone"]["kind"] == "ble"

    anonymous = [e for target, e in estimates.items() if target.startswith("mmwave:")]
    assert len(anonymous) == 1, "the person without a phone"
    assert anonymous[0]["kind"] == "mmwave" and anonymous[0]["name"] == ""
    assert anonymous[0]["room"] == "Kitchen"
    assert math.dist(anonymous[0]["position"], someone) < 0.05


def test_radar_alone(geometry):
    """Without any Bluetooth scanner, the radar still shows people."""
    radar = {"kind": "targets", "device_id": "kitchen_radar", "position": (8.9, 1.2, 2.0),
             "facing": (-1.0, 0.0), "entities": LD2450}
    localizer = Localizer(PLAN, [], [radar])
    ld2450_states(localizer, LD2450, radar["position"], radar["facing"], [(7.0, 3.0)])
    estimates = localizer.step(1.0)
    assert list(estimates) == ["mmwave:kitchen_radar:1"]
