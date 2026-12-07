"""Which setup problems of the tracking to show in Home Assistant's repairs: the
debug view's checklist, for those who never open it."""

from __future__ import annotations

# Issue ids, also their translation keys in strings.json
DISTANCE_SENSORS_DISABLED = "distance_sensors_disabled"
DISTANCE_SENSORS_PARTLY_DISABLED = "distance_sensors_partly_disabled"
SCANNERS_NOT_PLACED = "scanners_not_placed"
SCANNERS_WITHOUT_DEVICE = "scanners_without_device"
NO_DOORS = "no_doors"
MMWAVE_NOT_PLACED = "mmwave_not_placed"

ALL = (
    DISTANCE_SENSORS_DISABLED,
    DISTANCE_SENSORS_PARTLY_DISABLED,
    SCANNERS_NOT_PLACED,
    SCANNERS_WITHOUT_DEVICE,
    NO_DOORS,
    MMWAVE_NOT_PLACED,
)


def setup_issues(setup: dict) -> dict[str, dict[str, str]]:
    """{issue id: translation placeholders} of the problems in `setup`, the tracking's
    setup info (Tracking.debug_data["setup"]) with:

    bermuda: whether Bermuda is set up
    partly_disabled: {tracked device name: [placed scanner name]} of the distance
        sensors still disabled for the devices that are tracked

    Nothing is reported without rooms, then the tracking isn't meant to be used, and
    nothing about Bluetooth without Bermuda.
    """
    if not setup.get("rooms"):
        return {}

    issues: dict[str, dict[str, str]] = {}

    # Only sensors that track people: a presence or occupancy sensor may as well be
    # something else than an mmWave sensor, the debug view lists those.
    unplaced_mmwave = sorted(s["name"] for s in setup.get("unplaced_mmwave") or [] if s.get("kind") == "targets")
    if unplaced_mmwave:
        issues[MMWAVE_NOT_PLACED] = {"sensors": ", ".join(unplaced_mmwave)}

    if not setup.get("bermuda"):
        return issues

    tracked = setup.get("tracked") or []

    disabled = int(setup.get("disabled_distance_sensors") or 0)
    if not tracked and disabled:
        issues[DISTANCE_SENSORS_DISABLED] = {"count": str(disabled)}

    partly = setup.get("partly_disabled") or {}
    if partly:
        issues[DISTANCE_SENSORS_PARTLY_DISABLED] = {
            "devices": ", ".join(f"{device} ({', '.join(sorted(scanners))})" for device, scanners in sorted(partly.items()))
        }

    unplaced = setup.get("unplaced_scanners") or []
    not_placed = sorted(s["name"] for s in unplaced if s.get("reason") == "not placed")
    if not_placed:
        issues[SCANNERS_NOT_PLACED] = {"scanners": ", ".join(not_placed)}
    without_device = sorted(s["name"] for s in unplaced if s.get("reason") == "no device")
    if without_device:
        issues[SCANNERS_WITHOUT_DEVICE] = {"scanners": ", ".join(without_device)}

    if tracked and int(setup.get("rooms") or 0) > 1 and not setup.get("doors"):
        issues[NO_DOORS] = {}

    return issues
