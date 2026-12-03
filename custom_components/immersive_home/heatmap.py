"""Records where people spend their time, for the heatmap of the Immersive Home page
(see localization/heatmap.py).

The tracking hands over every step's estimates. Stored in .storage, saved every few
minutes and when Home Assistant stops, the last 14 days only. Recording can be
turned off on the page, which keeps what was recorded until it is cleared.
"""

from __future__ import annotations

from typing import Any

from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.storage import Store
from homeassistant.util import dt as dt_util

from .const import DOMAIN
from .localization import heatmap

STORAGE_VERSION = 1
STORAGE_KEY = f"{DOMAIN}.heatmap"
# Seconds between saves: a step adds to it every second.
SAVE_DELAY = 300


class Heatmap:
    def __init__(self, hass: HomeAssistant) -> None:
        self._hass = hass
        self._store: Store[dict[str, Any]] = Store(hass, STORAGE_VERSION, STORAGE_KEY)
        self._heatmap = heatmap.Heatmap()
        self._recording = True
        self._save_pending = False

    async def async_load(self) -> None:
        data = await self._store.async_load() or {}
        self._heatmap = heatmap.Heatmap(data)
        self._recording = bool(data.get("recording", True))

    @property
    def recording(self) -> bool:
        return self._recording

    @callback
    def async_record(self, estimates: dict[str, dict], owners: dict[str, str], seconds: float) -> None:
        """Counts a step of the tracking."""
        if not self._recording:
            return
        located = heatmap.samples(estimates, owners)
        if not located:
            return
        today = dt_util.now().date()
        self._heatmap.prune(today)
        self._heatmap.add(today, located, seconds)
        self._save(SAVE_DELAY)

    @callback
    def async_set_recording(self, recording: bool) -> None:
        self._recording = recording
        self._save(0)

    @callback
    def async_clear(self) -> None:
        self._heatmap = heatmap.Heatmap()
        self._save(0)

    @callback
    def summary(self) -> dict[str, Any]:
        """{recording, days, cells}: how much is recorded, for the diagnostics."""
        days = self._heatmap.days
        return {
            "recording": self._recording,
            "days": len(days),
            "cells": sum(len(cells) for people in days.values() for cells in people.values()),
        }

    @callback
    def query(self, days: int, person: str | None = None) -> dict[str, Any]:
        return {**self._heatmap.query(dt_util.now().date(), days, person), "recording": self._recording}

    @callback
    def _save(self, delay: float) -> None:
        # Every call restarts the store's timer: one a second would never let it save.
        if self._save_pending and delay:
            return
        self._save_pending = True
        self._store.async_delay_save(self._data, delay)

    @callback
    def _data(self) -> dict[str, Any]:
        self._save_pending = False
        return {"recording": self._recording, **self._heatmap.as_dict()}
