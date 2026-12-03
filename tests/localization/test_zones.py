"""Who is in the custom zones.
Run: pytest tests/localization
"""

import math

from localization.localizer import Localizer
from localization.presence import SOMEONE
from localization.zones import ENTER, LEAVE, ZonePresence, zone_share

from test_localization import PLAN
from test_mmwave import scanners

COUCH = {"id": "couch", "name": "Couch", "polygon": [[1, 1], [3, 1], [3, 2], [1, 2]]}
DESK = {"id": "desk", "name": "Desk", "polygon": [[6, 1], [8, 1], [8, 2], [6, 2]]}


def test_zone_share():
    positions = [(2, 1.5), (2.5, 1.5), (7, 1.5), (0.5, 3)]
    weights = [math.log(0.25)] * 4
    assert zone_share(positions, weights, COUCH["polygon"]) == 0.5


def test_hysteresis():
    zones = ZonePresence()
    presence, entered, left = zones.update([COUCH], {"phone": {"couch": ENTER - 0.05}})
    assert entered == [] and presence["couch"]["occupied"] is False

    presence, entered, left = zones.update([COUCH], {"phone": {"couch": ENTER}}, names={"phone": "Nils Phone"})
    assert entered == [("phone", "couch")]
    assert presence["couch"] == {"people": 1, "names": ["Nils Phone"], "occupied": True}

    presence, entered, left = zones.update([COUCH], {"phone": {"couch": LEAVE + 0.05}})
    assert (entered, left) == ([], []), "stays in while above LEAVE"
    assert zones.zones_of("phone") == ["couch"]

    presence, entered, left = zones.update([COUCH], {"phone": {"couch": LEAVE - 0.05}})
    assert left == [("phone", "couch")]
    assert presence["couch"]["occupied"] is False


def test_lost_devices_leave():
    zones = ZonePresence()
    zones.update([COUCH], {"phone": {"couch": 0.9}})
    _, entered, left = zones.update([COUCH], {})
    assert left == [("phone", "couch")]


def test_people_seen_by_mmwave_and_persons():
    zones = ZonePresence()
    shares = {"phone": {"couch": 0.9, "desk": 0.0}, "watch": {"couch": 0.8, "desk": 0.0}}
    points = {"mmwave:radar:1": (7.0, 1.5), "mmwave:radar:2": (20.0, 20.0)}
    presence, entered, _ = zones.update([COUCH, DESK], shares, points, owners={"phone": "Nils", "watch": "Nils"})
    assert presence["couch"] == {"people": 1, "names": ["Nils"], "occupied": True}, "a person once"
    assert presence["desk"] == {"people": 1, "names": [SOMEONE], "occupied": True}
    assert ("mmwave:radar:1", "desk") in entered


def test_localizer_zone_shares():
    localizer = Localizer(PLAN, scanners(), seed=1)
    localizer.set_state("sensor.phone_distance_to_kitchen_a", "1.0")
    for _ in range(10):
        localizer.step(1.0)
    shares = localizer.zone_shares([COUCH, DESK])
    assert set(shares) == {"phone"}
    assert 0.0 <= shares["phone"]["couch"] <= 1.0
    assert shares["phone"]["couch"] + shares["phone"]["desk"] <= 1.0 + 1e-9
