"""Which setup problems become repairs in Home Assistant.
Run: pytest tests/localization
"""

from localization.issues import (
    DISTANCE_SENSORS_DISABLED,
    DISTANCE_SENSORS_PARTLY_DISABLED,
    MMWAVE_NOT_PLACED,
    NO_DOORS,
    SCANNERS_NOT_PLACED,
    SCANNERS_WITHOUT_DEVICE,
    setup_issues,
)

GOOD = {"bermuda": True, "rooms": 3, "doors": 2, "tracked": ["Nils Phone"], "disabled_distance_sensors": 4,
        "unplaced_scanners": [], "partly_disabled": {}}


def test_a_good_setup_has_none():
    assert setup_issues(GOOD) == {}, "disabled sensors of untracked devices are fine"


def test_nothing_without_bermuda_or_rooms():
    broken = {**GOOD, "tracked": [], "unplaced_scanners": [{"name": "A", "reason": "not placed"}]}
    assert setup_issues({**broken, "bermuda": False}) == {}
    assert setup_issues({**broken, "rooms": 0}) == {}


def test_all_distance_sensors_disabled():
    assert setup_issues({**GOOD, "tracked": []}) == {DISTANCE_SENSORS_DISABLED: {"count": "4"}}


def test_partly_disabled():
    issues = setup_issues({**GOOD, "partly_disabled": {"Watch": ["TV Proxy", "Kitchen Proxy"], "Keys": ["Hall"]}})
    assert issues == {DISTANCE_SENSORS_PARTLY_DISABLED: {"devices": "Keys (Hall), Watch (Kitchen Proxy, TV Proxy)"}}


def test_unplaced_scanners():
    issues = setup_issues({**GOOD, "unplaced_scanners": [
        {"name": "Office Proxy", "reason": "not placed"},
        {"name": "Garage Proxy", "reason": "not placed"},
        {"name": "Old Name", "reason": "no device"},
    ]})
    assert issues == {
        SCANNERS_NOT_PLACED: {"scanners": "Garage Proxy, Office Proxy"},
        SCANNERS_WITHOUT_DEVICE: {"scanners": "Old Name"},
    }


def test_unplaced_mmwave_sensors_even_without_bermuda():
    setup = {**GOOD, "bermuda": False, "unplaced_mmwave": [
        {"name": "Presence Bedroom", "kind": "targets"},
        {"name": "Hallway Occupancy", "kind": "presence"},
    ]}
    # Presence sensors may be anything with an occupancy sensor: only the debug view lists them
    assert setup_issues(setup) == {MMWAVE_NOT_PLACED: {"sensors": "Presence Bedroom"}}
    assert setup_issues({**setup, "rooms": 0}) == {}


def test_no_doors():
    assert setup_issues({**GOOD, "doors": 0}) == {NO_DOORS: {}}
    assert setup_issues({**GOOD, "doors": 0, "rooms": 1}) == {}, "one room needs no doors"
    assert setup_issues({**GOOD, "doors": 0, "tracked": [], "disabled_distance_sensors": 0}) == {}, "not tracking"
