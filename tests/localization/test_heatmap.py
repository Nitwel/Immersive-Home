"""Where people spend their time, for the heatmap.
Run: pytest tests/localization
"""

from datetime import date

from localization.heatmap import CELL, KEEP_DAYS, MAX_RADIUS, Heatmap, cell_key, samples
from localization.presence import SOMEONE

TODAY = date(2026, 12, 3)


def test_cell_key():
    assert cell_key((0.1, 0.1)) == "0,0"
    assert cell_key((CELL * 3 + 0.01, CELL * 2 - 0.01)) == "3,1"
    assert cell_key((-0.1, 0)) == "-1,0"


def test_samples_one_per_person():
    estimates = {
        "phone": {"name": "Nils Phone", "kind": "ble", "position": [1, 1], "radius": 1.5},
        "watch": {"name": "Nils Watch", "kind": "ble", "position": [2, 2], "radius": 0.8},
        "tag": {"name": "Keys", "kind": "ble", "position": [5, 1], "radius": 1.0},
        "far": {"name": "Unsure", "kind": "ble", "position": [5, 5], "radius": MAX_RADIUS + 1},
        "mmwave:s:0": {"name": "", "kind": "mmwave", "position": [3, 3], "radius": 0.1},
        "mmwave:s:1": {"name": "", "kind": "mmwave", "position": [4, 3], "radius": 0.1},
    }
    owners = {"phone": "Nils", "watch": "Nils"}
    assert samples(estimates, owners) == [
        ("Keys", (5.0, 1.0)),
        ("Nils", (2.0, 2.0)),  # the watch is more certain
        (SOMEONE, (3.0, 3.0)),
        (SOMEONE, (4.0, 3.0)),
    ]


def test_samples_skip_broken():
    assert samples({"a": {"position": None}, "b": {"position": [1, float("nan")], "radius": 1}}) == []


def test_add_and_query():
    heatmap = Heatmap()
    heatmap.add(TODAY, [("Nils", (1, 1)), (SOMEONE, (1.05, 1.05))], 1.0)
    heatmap.add(TODAY, [("Nils", (1, 1))], 1.0)
    heatmap.add(date(2026, 12, 1), [("Anna", (2, 2))], 5.0)

    everyone = heatmap.query(TODAY, 7)
    assert everyone["cell"] == CELL
    assert everyone["cells"] == [[4, 4, 3], [8, 8, 5]]
    assert everyone["people"] == ["Anna", "Nils", SOMEONE]
    assert everyone["since"] == "2026-11-27"

    assert heatmap.query(TODAY, 7, "Nils")["cells"] == [[4, 4, 2]]
    # Today only
    assert heatmap.query(TODAY, 1)["cells"] == [[4, 4, 3]]
    assert heatmap.query(TODAY, 1)["people"] == ["Nils", SOMEONE]


def test_prune_keeps_last_days():
    heatmap = Heatmap()
    heatmap.add(date(2026, 11, 19), [("Old", (0, 0))], 1)
    heatmap.add(date(2026, 11, 20), [("Kept", (0, 0))], 1)
    assert heatmap.prune(TODAY)
    assert list(heatmap.days) == ["2026-11-20"]  # 14 days: Nov 20 to Dec 3
    assert len(range(20, 31)) + 3 == KEEP_DAYS
    assert not heatmap.prune(TODAY)


def test_round_trip():
    heatmap = Heatmap()
    heatmap.add(TODAY, [("Nils", (1, 1))], 1.25)
    restored = Heatmap(heatmap.as_dict())
    assert restored.query(TODAY, 1)["cells"] == [[4, 4, 1]]
    assert Heatmap({"days": {"x": "broken", "2026-12-03": {"A": {"0,0": "x", "1,1": 2}}}}).query(TODAY, 1)["cells"] == [[1, 1, 2]]
