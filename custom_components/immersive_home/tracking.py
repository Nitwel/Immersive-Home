"""Locates tracked phones and watches (Bermuda BLE) in the house, helped by mmWave
sensors, see localization/.

Runs in Home Assistant all the time, headsets and the floor plan cards only show
what it publishes (immersive_home/tracking/subscribe):

    {"targets": {id: {name, kind, position: [x, z], radius, room, rooms: {room: p}}},
     "updated_at": ISO time}

kind "ble": a tracked device, id its device id. A device no scanner hears is left out.
kind "mmwave": someone an mmWave sensor sees that no tracked device matches, id
"mmwave:<sensor device id>:<n>", no name.
Positions are in the floor plan's house frame.

Set up again whenever the floor plan, the devices or the entities change: the
scanners are placed devices, matched to Bermuda's "Distance to <scanner>" sensors.
"""

from __future__ import annotations

import logging
import time
from datetime import timedelta
from typing import Any

from homeassistant.const import EVENT_HOMEASSISTANT_STOP
from homeassistant.core import CALLBACK_TYPE, Event, HomeAssistant, callback
from homeassistant.helpers import device_registry as dr
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.debounce import Debouncer
from homeassistant.helpers.dispatcher import async_dispatcher_connect, async_dispatcher_send
from homeassistant.helpers.event import async_track_state_change_event, async_track_time_interval
from homeassistant.helpers.start import async_at_started
from homeassistant.util import dt as dt_util

from .const import SIGNAL_FLOOR_PLAN_UPDATED, SIGNAL_TRACKING_DEBUG, SIGNAL_TRACKING_UPDATED
from .floor_plan import FloorPlan
from .localization import Localizer, discover, discover_mmwave
from .localization.discovery import scanner_name_of, unplaced_scanners
from .localization.stabilizer import Stabilizer

_LOGGER = logging.getLogger(__name__)

STEP = timedelta(seconds=1)
# Seconds to wait for more changes before setting up again: the floor plan is
# synced on every move of a widget, the registries change in bursts.
SETUP_DELAY = 2.0

BERMUDA = "bermuda"
# Bermuda's path loss exponent, needed to turn its distances back into signal strength.
BERMUDA_ATTENUATION = "attenuation"
DEFAULT_ATTENUATION = 3.0


class Tracking:
    """Feeds Bermuda's distance sensors to the localizer and publishes its estimates."""

    def __init__(self, hass: HomeAssistant, floor_plan: FloorPlan) -> None:
        self._hass = hass
        self._floor_plan = floor_plan
        self._localizer: Localizer | None = None
        self._unsub_states: CALLBACK_TYPE | None = None
        self._unsubs: list[CALLBACK_TYPE] = []
        self._unsub_stop: CALLBACK_TYPE | None = None
        self._stepping = False
        self._generation = 0
        self._data: dict[str, Any] = {"targets": {}, "updated_at": None}
        # Publishes a device again only when it changed in a way that matters
        self._stabilizer = Stabilizer()
        # What the last setup found, for the debug view
        self._setup_info: dict[str, Any] = {}
        self._debug: dict[str, Any] = {}
        self._debug_listeners = 0
        self._setup_debouncer = Debouncer(
            hass, _LOGGER, cooldown=SETUP_DELAY, immediate=False, function=self._async_setup
        )

    @property
    def data(self) -> dict[str, Any]:
        """The latest estimates, as published."""
        return self._data

    @property
    def debug_data(self) -> dict[str, Any]:
        """What the localization works with, for the debug view
        (immersive_home/tracking/debug):

        {setup: {floor_plan, rooms, doors, attenuation, scanners, mmwave, tracked,
                 unplaced_scanners: [{name, reason}], disabled_distance_sensors},
         scanners, mmwave, targets (see Localizer.debug), estimates: the newest ones,
         published: as last published, updated_at}
        """
        return {"setup": self._setup_info, "scanners": [], "mmwave": [], "targets": {},
                "estimates": {}, "published": self._data["targets"], "updated_at": None, **self._debug}

    @callback
    def async_listen_debug(self, listener) -> CALLBACK_TYPE:
        """Calls `listener` with debug_data after every step, while listened to: the
        debug data is only gathered then."""
        self._debug_listeners += 1
        unsub = async_dispatcher_connect(self._hass, SIGNAL_TRACKING_DEBUG, listener)

        @callback
        def stop() -> None:
            self._debug_listeners -= 1
            unsub()

        return stop

    @callback
    def async_start(self) -> None:
        self._unsubs += [
            async_dispatcher_connect(self._hass, SIGNAL_FLOOR_PLAN_UPDATED, self._changed),
            self._hass.bus.async_listen(dr.EVENT_DEVICE_REGISTRY_UPDATED, self._changed),
            self._hass.bus.async_listen(er.EVENT_ENTITY_REGISTRY_UPDATED, self._changed),
            async_track_time_interval(self._hass, self._async_step, STEP),
            # Bermuda's entities only exist once it is set up.
            async_at_started(self._hass, self._changed),
        ]
        self._unsub_stop = self._hass.bus.async_listen_once(EVENT_HOMEASSISTANT_STOP, self._stopping)

    @callback
    def _changed(self, *_args: Any) -> None:
        """The floor plan, a device or an entity changed: set up again soon."""
        self._hass.async_create_task(self._setup_debouncer.async_call())

    @callback
    def _stopping(self, _event: Event) -> None:
        # A listener that fired once is gone already, removing it again logs an error.
        self._unsub_stop = None
        self.async_stop()

    @callback
    def async_stop(self) -> None:
        for unsub in self._unsubs:
            unsub()
        self._unsubs = []
        if self._unsub_stop:
            self._unsub_stop()
            self._unsub_stop = None
        self._stop_states()
        self._setup_debouncer.async_cancel()
        self._localizer = None

    async def _async_setup(self) -> None:
        self._generation += 1
        generation = self._generation

        data = self._floor_plan.data
        plan = data.get("floor_plan") if data else None
        devices = self._devices() if plan else []
        scanners = discover(plan, devices) if plan else []
        mmwave = discover_mmwave(plan, devices) if plan else []
        attenuation = self._attenuation()

        tracked = {}
        for scanner in scanners:
            tracked.update(scanner["target_names"])
        self._setup_info = {
            "floor_plan": plan is not None,
            "rooms": len((plan or {}).get("rooms") or []),
            "doors": len((plan or {}).get("doors") or []),
            "attenuation": attenuation,
            "scanners": len(scanners),
            "mmwave": len(mmwave),
            "tracked": sorted(tracked.values()),
            "unplaced_scanners": unplaced_scanners(plan, devices) if plan else [],
            "disabled_distance_sensors": self._disabled_distance_sensors(),
        }
        self._debug = {}
        # Without sensors no steps run: the debug view learns what was found here.
        async_dispatcher_send(self._hass, SIGNAL_TRACKING_DEBUG, self.debug_data)

        if not scanners and not mmwave:
            self._stop_states()
            self._localizer = None
            self._publish({})
            return

        # Precomputing the wall grids takes a while.
        localizer = await self._hass.async_add_executor_job(
            lambda: Localizer(plan, scanners, mmwave, attenuation=attenuation)
        )
        if generation != self._generation:
            return

        self._stop_states()
        self._localizer = localizer
        for entity_id in localizer.entities():
            state = self._hass.states.get(entity_id)
            localizer.set_state(entity_id, state.state if state else None, dict(state.attributes) if state else None)

        self._unsub_states = async_track_state_change_event(self._hass, localizer.entities(), self._state_changed)
        _LOGGER.debug(
            "Tracking %d devices with %d scanners and %d mmWave sensors",
            len(localizer.target_names),
            len(localizer.sensors),
            len(localizer.mmwave),
        )

    @callback
    def _state_changed(self, event: Event) -> None:
        if self._localizer is None:
            return
        new_state = event.data.get("new_state")
        self._localizer.set_state(
            event.data["entity_id"],
            new_state.state if new_state else None,
            dict(new_state.attributes) if new_state else None,
        )

    async def _async_step(self, _now) -> None:
        localizer = self._localizer
        # A slow machine skips a step rather than piling them up.
        if localizer is None or self._stepping:
            return

        debug = self._debug_listeners > 0

        def step():
            estimates = localizer.step(STEP.total_seconds())
            return estimates, localizer.debug() if debug else None

        self._stepping = True
        try:
            estimates, debug_data = await self._hass.async_add_executor_job(step)
        finally:
            self._stepping = False

        if localizer is not self._localizer:
            return

        self._publish(estimates)
        if debug_data is not None:
            self._debug = {
                **debug_data,
                "estimates": estimates,
                "published": self._data["targets"],
                "updated_at": dt_util.utcnow().isoformat(),
            }
            async_dispatcher_send(self._hass, SIGNAL_TRACKING_DEBUG, self.debug_data)

    @callback
    def _publish(self, targets: dict[str, dict]) -> None:
        """Publishes `targets` as far as they changed enough, see Stabilizer."""
        published = self._stabilizer.update(targets, time.monotonic())
        if published is None:
            return
        self._data = {"targets": published, "updated_at": dt_util.utcnow().isoformat()}
        async_dispatcher_send(self._hass, SIGNAL_TRACKING_UPDATED, self._data)

    @callback
    def _disabled_distance_sensors(self) -> int:
        """How many of Bermuda's "Distance to <scanner>" sensors are disabled. They are
        by default, and the localization needs them."""
        entity_registry = er.async_get(self._hass)
        return sum(
            1
            for entry in entity_registry.entities.values()
            if entry.platform == BERMUDA
            and entry.disabled_by is not None
            and scanner_name_of(entry.entity_id, entry.name or entry.original_name)
        )

    @callback
    def _stop_states(self) -> None:
        if self._unsub_states:
            self._unsub_states()
            self._unsub_states = None

    @callback
    def _devices(self) -> list[dict]:
        """[{id, name, entities: [{id, name, device_class}]}] of every device, enabled
        entities only."""
        device_registry = dr.async_get(self._hass)
        entity_registry = er.async_get(self._hass)

        entities: dict[str, list[dict]] = {}
        for entry in entity_registry.entities.values():
            if not entry.device_id or entry.disabled_by is not None:
                continue
            state = self._hass.states.get(entry.entity_id)
            name = state.attributes.get("friendly_name") if state else None
            entities.setdefault(entry.device_id, []).append({
                "id": entry.entity_id,
                "name": name or entry.name or entry.original_name,
                "device_class": entry.device_class
                or entry.original_device_class
                or (state.attributes.get("device_class") if state else None),
            })

        return [
            {"id": device.id, "name": device.name_by_user or device.name or "", "entities": entities.get(device.id, [])}
            for device in device_registry.devices.values()
        ]

    @callback
    def _attenuation(self) -> float:
        """Bermuda's attenuation setting, its default if it can't be read."""
        for entry in self._hass.config_entries.async_entries(BERMUDA):
            value = entry.options.get(BERMUDA_ATTENUATION)
            try:
                if value is not None and float(value) > 0:
                    return float(value)
            except (TypeError, ValueError):
                pass
        return DEFAULT_ATTENUATION
