"""Calibrates the localization: spots recorded on the Immersive Home page, where
someone stood still, with a tracked device or alone in front of mmWave sensors.

Recording a spot reads, once a second for a while:
- the device's Bermuda distances to every placed scanner, keeping one per scanner
  (localization/calibration.py fits the scanners, devices and walls from them);
- the points every placed mmWave sensor that tracks people (LD2450) sees, keeping
  one per sensor from the seconds it saw exactly one person
  (localization/mmwave_calibration.py fits where each sensor really is from them).

The spots are stored in .storage with where the scanners and sensors were then, so
moving a scanner later doesn't spoil them, and a sensor moved since is fitted from
the spots recorded after. The tracking uses the calibration while it is turned on.
"""

from __future__ import annotations

import asyncio
import math
import uuid
from typing import Any

from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.dispatcher import async_dispatcher_send
from homeassistant.helpers.storage import Store
from homeassistant.util import dt as dt_util

from .const import DOMAIN, SIGNAL_CALIBRATION_UPDATED
from .localization import calibration, mmwave_calibration
from .localization.geometry import FloorGeometry

STORAGE_VERSION = 1
STORAGE_KEY = f"{DOMAIN}.calibration"
MAX_SPOTS = 50


class CalibrationError(ValueError):
    """A spot that can't be recorded, its message says why."""


class Calibration:
    def __init__(self, hass: HomeAssistant) -> None:
        self._hass = hass
        self._store: Store[dict[str, Any]] = Store(hass, STORAGE_VERSION, STORAGE_KEY)
        self._spots: list[dict] = []
        self._use = True
        # {device, position, seconds, started} while a spot is recorded
        self._recording: dict[str, Any] | None = None
        self._evaluated: tuple[Any, dict] | None = None

    async def async_load(self) -> None:
        data = await self._store.async_load() or {}
        self._spots = [spot for spot in data.get("spots") or [] if isinstance(spot, dict)]
        self._use = bool(data.get("use", True))

    @property
    def spots(self) -> list[dict]:
        return self._spots

    @property
    def use(self) -> bool:
        return self._use

    @property
    def recording(self) -> dict[str, Any] | None:
        return self._recording

    @property
    def ble_spots(self) -> list[dict]:
        """The spots recorded with a tracked device, for the Bluetooth calibration."""
        return [spot for spot in self._spots if spot.get("device") and spot.get("readings")]

    def applied(self, plan: dict, attenuation: float, mmwave: list[dict] | None = None) -> dict | None:
        """The calibration the tracking uses, if turned on: the Bluetooth fit (see
        localization.calibration.fit, its keys left out without enough spots) and
        mmwave_poses, the poses of the mmWave sensors (as discovery.discover_mmwave
        finds them) whose fit holds. Takes a moment for many spots, run it off the
        event loop."""
        if not self._use or not plan:
            return None
        result = calibration.fit(self.ble_spots, FloorGeometry(plan), attenuation) or {}
        return {**result, "mmwave_poses": mmwave_calibration.poses(self._spots, mmwave or [])}

    def mmwave_poses(self, mmwave: list[dict]) -> dict[str, dict]:
        """The poses of the mmWave sensors whose fit the tracking uses, if turned on (see
        mmwave_calibration.poses). Quick, unlike applied()."""
        return mmwave_calibration.poses(self._spots, mmwave) if self._use else {}

    async def async_evaluate(self, plan: dict | None, revision: int, attenuation: float,
                             mmwave: list[dict] | None = None) -> dict | None:
        """{ble: the Bluetooth fit and how well the spots are located with and without
        it (localization.calibration.evaluate) or None without Bluetooth spots, mmwave:
        [the same for each mmWave sensor that tracks people] (mmwave_calibration.
        evaluate_sensor)}. Kept until the spots, the plan or the sensors change."""
        if not plan or not self._spots:
            return None
        targets = [sensor for sensor in mmwave or [] if sensor.get("kind") == "targets"]
        key = (revision, attenuation, tuple(spot["id"] for spot in self._spots),
               tuple((sensor["device_id"], tuple(sensor["position"]), sensor.get("facing")) for sensor in targets))
        if self._evaluated and self._evaluated[0] == key:
            return self._evaluated[1]
        ble_spots, spots = self.ble_spots, list(self._spots)

        def evaluate() -> dict:
            return {
                "ble": calibration.evaluate(ble_spots, FloorGeometry(plan), attenuation) if ble_spots else None,
                "mmwave": [mmwave_calibration.evaluate_sensor(spots, sensor) for sensor in targets],
            }

        result = await self._hass.async_add_executor_job(evaluate)
        self._evaluated = (key, result)
        return result

    async def async_record(self, plan: dict, scanners: list[dict], attenuation: float, device_id: str | None,
                           device_name: str | None, position: list[float], seconds: int,
                           mmwave: list[dict] | None = None) -> dict:
        """Records a spot: reads the device's distance to every placed scanner, and what
        every placed mmWave sensor that tracks people sees, once a second for `seconds`.
        Without a device only the mmWave sensors are read. `scanners` and `mmwave` as the
        tracking found them (discovery.discover, discover_mmwave)."""
        if self._recording is not None:
            raise CalibrationError("A spot is being recorded already")
        if len(self._spots) >= MAX_SPOTS:
            raise CalibrationError(f"At most {MAX_SPOTS} spots, delete some first")
        x, z = (float(v) for v in position)
        if FloorGeometry(plan).room_at((x, z)) == -1:
            raise CalibrationError("Stand inside a room")
        entities = {
            scanner["device_id"]: scanner["targets"][device_id]
            for scanner in scanners
            if device_id and device_id in scanner["targets"]
        }
        targets = [sensor for sensor in mmwave or [] if sensor.get("kind") == "targets"]
        if not entities and not targets:
            raise CalibrationError(
                "No placed scanner measures this device" if device_id
                else "Pick a tracked device, or place an mmWave sensor that tracks people (LD2450)"
            )

        self._recording = {"device": device_id, "position": [x, z], "seconds": seconds,
                           "started": dt_util.utcnow().isoformat()}
        async_dispatcher_send(self._hass, SIGNAL_CALIBRATION_UPDATED)
        readings: dict[str, list[float | None]] = {scanner: [] for scanner in entities}
        seen: dict[str, list] = {sensor["device_id"]: [] for sensor in targets}
        try:
            for _ in range(seconds):
                await asyncio.sleep(1)
                for scanner, entity_id in entities.items():
                    readings[scanner].append(_distance(self._hass.states.get(entity_id)))
                for sensor in targets:
                    seen[sensor["device_id"]].append(self._tracked_points(sensor))
        finally:
            self._recording = None

        by_id = {scanner["device_id"]: scanner for scanner in scanners}
        spot = {
            "id": uuid.uuid4().hex[:8],
            "device": device_id or None,
            "device_name": device_name if device_id else None,
            "position": [round(x, 3), round(z, 3)],
            "at": dt_util.utcnow().isoformat(),
            "attenuation": attenuation,
            "readings": {
                scanner: {
                    "name": by_id[scanner].get("name") or scanner,
                    "position": [round(float(v), 3) for v in by_id[scanner]["position"]],
                    "distance": calibration.summarize(values),
                }
                for scanner, values in readings.items()
            },
            "mmwave": {
                sensor["device_id"]: {
                    "name": sensor.get("name") or sensor["device_id"],
                    "placed": mmwave_calibration.placed_pose(sensor),
                    **mmwave_calibration.summarize(seen[sensor["device_id"]]),
                }
                for sensor in targets
            },
        }
        self._spots.append(spot)
        self._changed()
        return spot

    @callback
    def async_delete(self, spot_id: str) -> bool:
        before = len(self._spots)
        self._spots = [spot for spot in self._spots if spot.get("id") != spot_id]
        if len(self._spots) == before:
            return False
        self._changed()
        return True

    @callback
    def async_clear(self) -> None:
        self._spots = []
        self._changed()

    @callback
    def async_set_use(self, use: bool) -> None:
        self._use = use
        self._changed()

    @callback
    def _tracked_points(self, sensor: dict) -> list[tuple[float, float]] | None:
        """The points an mmWave sensor tracks right now, in meters in its own frame."""
        values = {}
        for number, (x_entity, y_entity) in sensor["entities"].items():
            axes = []
            for entity_id in (x_entity, y_entity):
                state = self._hass.states.get(entity_id)
                axes.append(mmwave_calibration.to_meters(state.state, state.attributes.get("unit_of_measurement"))
                            if state is not None else None)
            values[number] = tuple(axes)
        return mmwave_calibration.tracked_points(values)

    @callback
    def summary(self) -> dict[str, Any]:
        """For the diagnostics."""
        return {
            "use": self._use,
            "spots": len(self._spots),
            "ble_spots": len(self.ble_spots),
            "mmwave_spots": sum(1 for spot in self._spots if any(r.get("point") for r in (spot.get("mmwave") or {}).values())),
        }

    @callback
    def _changed(self) -> None:
        self._store.async_delay_save(lambda: {"use": self._use, "spots": self._spots}, 0)
        async_dispatcher_send(self._hass, SIGNAL_CALIBRATION_UPDATED)


def _distance(state) -> float | None:
    if state is None:
        return None
    try:
        value = float(state.state)
    except (TypeError, ValueError):
        return None
    return value if math.isfinite(value) else None
