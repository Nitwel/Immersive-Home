"""Calibrates the Bluetooth localization: spots recorded on the Immersive Home page,
where someone stood still with a tracked device (see localization/calibration.py).

Recording a spot reads the device's Bermuda distances to every placed scanner once a
second for a while and keeps one per scanner. The spots are stored in .storage with
where the scanners were then, so moving a scanner later doesn't spoil them. The
tracking uses the calibration fitted from them while it is turned on.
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
from .localization import calibration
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

    def applied(self, plan: dict, attenuation: float) -> dict | None:
        """The calibration the tracking uses: fitted from the spots, if turned on.
        Takes a moment for many spots, run it off the event loop."""
        if not self._use or not plan:
            return None
        return calibration.fit(self._spots, FloorGeometry(plan), attenuation)

    async def async_evaluate(self, plan: dict | None, revision: int, attenuation: float) -> dict | None:
        """The fit and how well the spots are located with and without it, see
        localization.calibration.evaluate. Kept until the spots or the plan change."""
        if not plan or not self._spots:
            return None
        key = (revision, attenuation, tuple(spot["id"] for spot in self._spots))
        if self._evaluated and self._evaluated[0] == key:
            return self._evaluated[1]
        spots = list(self._spots)
        result = await self._hass.async_add_executor_job(
            lambda: calibration.evaluate(spots, FloorGeometry(plan), attenuation)
        )
        self._evaluated = (key, result)
        return result

    async def async_record(self, plan: dict, scanners: list[dict], attenuation: float, device_id: str,
                           device_name: str, position: list[float], seconds: int) -> dict:
        """Records a spot: reads the device's distance to every placed scanner once a
        second for `seconds`. `scanners` as the tracking found them (discovery.discover)."""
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
            if device_id in scanner["targets"]
        }
        if not entities:
            raise CalibrationError("No placed scanner measures this device")

        self._recording = {"device": device_id, "position": [x, z], "seconds": seconds,
                           "started": dt_util.utcnow().isoformat()}
        async_dispatcher_send(self._hass, SIGNAL_CALIBRATION_UPDATED)
        readings: dict[str, list[float | None]] = {scanner: [] for scanner in entities}
        try:
            for _ in range(seconds):
                await asyncio.sleep(1)
                for scanner, entity_id in entities.items():
                    readings[scanner].append(_distance(self._hass.states.get(entity_id)))
        finally:
            self._recording = None

        by_id = {scanner["device_id"]: scanner for scanner in scanners}
        spot = {
            "id": uuid.uuid4().hex[:8],
            "device": device_id,
            "device_name": device_name,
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
    def summary(self) -> dict[str, Any]:
        """For the diagnostics."""
        return {"use": self._use, "spots": len(self._spots)}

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
