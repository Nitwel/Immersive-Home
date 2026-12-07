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
from homeassistant.helpers import issue_registry as ir
from homeassistant.helpers.debounce import Debouncer
from homeassistant.helpers.dispatcher import async_dispatcher_connect, async_dispatcher_send
from homeassistant.helpers.event import async_track_state_change_event, async_track_time_interval
from homeassistant.helpers.start import async_at_started
from homeassistant.util import dt as dt_util

from .const import (
    DOMAIN,
    EVENT_ZONE_ENTERED,
    EVENT_ZONE_LEFT,
    SIGNAL_ZONE_PRESENCE_UPDATED,
    SIGNAL_FLOOR_PLAN_UPDATED,
    SIGNAL_ROOM_PRESENCE_UPDATED,
    SIGNAL_TRACKED_DEVICES_UPDATED,
    SIGNAL_CALIBRATION_UPDATED,
    SIGNAL_TRACKING_DEBUG,
    SIGNAL_TRACKING_UPDATED,
)
from .calibration import Calibration
from .floor_plan import FloorPlan
from .heatmap import Heatmap
from .localization import Localizer, discover, discover_mmwave
from .localization import issues
from .localization.areas import room_names
from .localization.discovery import scanner_list, scanner_name_of, slug, unplaced_mmwave, unplaced_scanners
from .localization.issues import setup_issues
from .localization.localizer import ANONYMOUS
from .localization.presence import room_presence
from .localization.zones import ZonePresence
from .zones import Zones
from .localization.stabilizer import Stabilizer

_LOGGER = logging.getLogger(__name__)

STEP = timedelta(seconds=1)
# Seconds to wait for more changes before setting up again: the floor plan is
# synced on every move of a widget, the registries change in bursts.
SETUP_DELAY = 2.0

# Linked from the repairs about the setup
DOCS_URL = "https://docs.immersive-home.org/getting-started/locating-devices#checking-the-setup"

BERMUDA = "bermuda"
# Bermuda's path loss exponent, needed to turn its distances back into signal strength.
BERMUDA_ATTENUATION = "attenuation"
DEFAULT_ATTENUATION = 3.0


@callback
def async_devices(hass: HomeAssistant) -> list[dict]:
    """[{id, name, entities: [{id, name, device_class}]}] of every device, enabled
    entities only, as the localization package takes them."""
    device_registry = dr.async_get(hass)
    entity_registry = er.async_get(hass)

    entities: dict[str, list[dict]] = {}
    for entry in entity_registry.entities.values():
        if not entry.device_id or entry.disabled_by is not None:
            continue
        state = hass.states.get(entry.entity_id)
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


class Tracking:
    """Feeds Bermuda's distance sensors to the localizer and publishes its estimates."""

    def __init__(
        self,
        hass: HomeAssistant,
        floor_plan: FloorPlan,
        zones: Zones,
        heatmap: Heatmap | None = None,
        calibration: Calibration | None = None,
    ) -> None:
        self._hass = hass
        self._floor_plan = floor_plan
        self._zones = zones
        # Where people spend their time, gets every step
        self._heatmap = heatmap
        # Fitted from spots recorded on the page, used while turned on
        self._calibration = calibration
        # The placed scanners, mmWave sensors and Bermuda's attenuation, as the last
        # setup found them
        self._scanners: list[dict] = []
        self._mmwave: list[dict] = []
        self._attenuation_used = DEFAULT_ATTENUATION
        # Who is in which zone, see localization.zones
        self._zone_tracker = ZonePresence()
        self._zone_presence: dict[str, dict] = {}
        self._localizer: Localizer | None = None
        self._unsub_states: CALLBACK_TYPE | None = None
        self._unsubs: list[CALLBACK_TYPE] = []
        self._unsub_stop: CALLBACK_TYPE | None = None
        self._stepping = False
        self._generation = 0
        self._data: dict[str, Any] = {"targets": {}, "updated_at": None}
        # {device id: name} of every device Bermuda measures distances to
        self._tracked: dict[str, str] = {}
        # Who is in which room, see room_presence
        self._presence: dict[str, dict] = {}
        self._sensing: set[str] = set()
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
    def tracked_devices(self) -> dict[str, str]:
        """{device id: name} of the tracked devices, heard by a scanner right now or not."""
        return self._tracked

    @property
    def zone_presence(self) -> dict[str, dict]:
        """{zone id: {people, names, occupied}} of every zone, see localization.zones."""
        return self._zone_presence

    def zones_of(self, target: str) -> list[str]:
        """The names of the zones a tracked device is in."""
        return [zone["name"] for zone_id in self._zone_tracker.zones_of(target) if (zone := self._zones.get(zone_id))]

    @property
    def room_presence(self) -> dict[str, dict]:
        """{room: {people, names, occupied}} of every room of the floor plan, see
        localization.presence.room_presence."""
        return self._presence

    @property
    def debug_data(self) -> dict[str, Any]:
        """What the localization works with, for the debug view
        (immersive_home/tracking/debug):

        {setup: {floor_plan, rooms, doors, attenuation, scanners, mmwave, tracked,
                 unplaced_scanners: [{name, reason}], unplaced_mmwave: [{name, kind}],
                 disabled_distance_sensors},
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
            async_dispatcher_connect(self._hass, SIGNAL_CALIBRATION_UPDATED, self._calibration_changed),
            self._hass.bus.async_listen(dr.EVENT_DEVICE_REGISTRY_UPDATED, self._changed),
            self._hass.bus.async_listen(er.EVENT_ENTITY_REGISTRY_UPDATED, self._changed),
            async_track_time_interval(self._hass, self._async_step, STEP),
            # Bermuda's entities only exist once it is set up.
            async_at_started(self._hass, self._changed),
        ]
        self._unsub_stop = self._hass.bus.async_listen_once(EVENT_HOMEASSISTANT_STOP, self._stopping)

    @property
    def scanners(self) -> list[dict]:
        """The placed scanners the last setup found, see discovery.discover."""
        return self._scanners

    @property
    def mmwave_sensors(self) -> list[dict]:
        """The placed mmWave sensors the last setup found, see discovery.discover_mmwave."""
        return self._mmwave

    @property
    def attenuation(self) -> float:
        """Bermuda's attenuation the last setup found."""
        return self._attenuation_used

    @callback
    def _calibration_changed(self) -> None:
        # Recording a spot doesn't change it, only its spots and its use do.
        if self._calibration is None or self._calibration.recording is None:
            self._changed()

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
        devices = async_devices(self._hass) if plan else []
        scanners = discover(plan, devices) if plan else []
        mmwave = discover_mmwave(plan, devices) if plan else []
        attenuation = self._attenuation()
        self._scanners = scanners
        self._mmwave = mmwave
        self._attenuation_used = attenuation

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
            "unplaced_mmwave": unplaced_mmwave(plan, devices) if plan else [],
            "disabled_distance_sensors": self._disabled_distance_sensors(),
            "partly_disabled": self._partly_disabled(tracked, scanners),
            "bermuda": bool(self._hass.config_entries.async_entries(BERMUDA)),
        }
        if tracked != self._tracked:
            self._tracked = tracked
            async_dispatcher_send(self._hass, SIGNAL_TRACKED_DEVICES_UPDATED)
        self._update_issues()
        self._debug = {}
        # Without sensors no steps run: the debug view learns what was found here.
        async_dispatcher_send(self._hass, SIGNAL_TRACKING_DEBUG, self.debug_data)

        if not scanners and not mmwave:
            self._stop_states()
            self._localizer = None
            self._sensing = set()
            self._publish({})
            self._update_presence()
            self._update_zone_presence(self._zones.zones, {}, {})
            return

        # Precomputing the wall grids takes a while.
        localizer = await self._hass.async_add_executor_job(
            lambda: Localizer(plan, scanners, mmwave, attenuation=attenuation,
                              calibration=self._calibration.applied(plan, attenuation, mmwave) if self._calibration else None)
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

        zones = list(self._zones.zones)

        def step():
            estimates = localizer.step(STEP.total_seconds())
            shares = localizer.zone_shares(zones) if zones else {}
            return estimates, shares, localizer.sensing_rooms(), localizer.debug() if debug else None

        self._stepping = True
        try:
            estimates, shares, sensing, debug_data = await self._hass.async_add_executor_job(step)
        finally:
            self._stepping = False

        if localizer is not self._localizer:
            return

        self._sensing = sensing
        self._publish(estimates)
        self._update_presence()
        self._update_zone_presence(zones, shares, estimates)
        if self._heatmap is not None:
            self._heatmap.async_record(estimates, self._owners(), STEP.total_seconds())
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
    def _update_presence(self) -> None:
        """Works out who is in which room, announces it when it changed."""
        data = self._floor_plan.data
        rooms = room_names(data.get("floor_plan") if data else None)
        presence = room_presence(rooms, self._data["targets"], self._sensing, self._owners())
        if presence != self._presence:
            self._presence = presence
            async_dispatcher_send(self._hass, SIGNAL_ROOM_PRESENCE_UPDATED)

    @callback
    def _update_zone_presence(self, zones: list[dict], shares: dict, estimates: dict[str, dict]) -> None:
        """Works out who is in which zone from the newest step, fires the enter and
        leave events of the tracked devices and announces what changed."""
        points = {
            target: tuple(estimate["position"])
            for target, estimate in estimates.items()
            if estimate.get("kind") == ANONYMOUS
        }
        names = {target: str(estimate.get("name") or target) for target, estimate in estimates.items()}
        names = {**self._tracked, **names}
        owners = self._owners()
        presence, entered, left = self._zone_tracker.update(zones, shares, points, names, owners)

        zone_names = {zone["id"]: zone["name"] for zone in zones}
        for event_type, pairs in ((EVENT_ZONE_LEFT, left), (EVENT_ZONE_ENTERED, entered)):
            for target, zone_id in pairs:
                # People mmWave sensors see have no lasting id; deleted zones are left silently.
                if target in points or target.startswith(f"{ANONYMOUS}:") or zone_id not in zone_names:
                    continue
                self._hass.bus.async_fire(event_type, {
                    "zone_id": zone_id,
                    "zone": zone_names[zone_id],
                    "device_id": target,
                    "name": names.get(target, target),
                    "person": owners.get(target),
                })

        if presence != self._zone_presence or entered or left:
            self._zone_presence = presence
            async_dispatcher_send(self._hass, SIGNAL_ZONE_PRESENCE_UPDATED)

    @callback
    def _owners(self) -> dict[str, str]:
        """{device id: person name} of the devices whose device tracker belongs to a
        Home Assistant person."""
        entity_registry = er.async_get(self._hass)
        owners = {}
        for person in self._hass.states.async_all("person"):
            name = person.attributes.get("friendly_name") or person.entity_id
            for tracker in person.attributes.get("device_trackers") or []:
                entry = entity_registry.async_get(tracker)
                if entry and entry.device_id:
                    owners.setdefault(entry.device_id, name)
        return owners

    @callback
    def _update_issues(self) -> None:
        """Shows the setup's problems in Home Assistant's repairs, removes the solved ones."""
        found = setup_issues(self._setup_info)
        for issue_id in issues.ALL:
            if issue_id in found:
                ir.async_create_issue(
                    self._hass,
                    DOMAIN,
                    issue_id,
                    is_fixable=False,
                    severity=ir.IssueSeverity.WARNING,
                    translation_key=issue_id,
                    translation_placeholders=found[issue_id],
                    learn_more_url=DOCS_URL,
                )
            else:
                ir.async_delete_issue(self._hass, DOMAIN, issue_id)

    @callback
    def _partly_disabled(self, tracked: dict[str, str], scanners: list[dict]) -> dict[str, list[str]]:
        """{tracked device name: [scanner name]} of the distance sensors to placed
        scanners that are disabled for the tracked devices."""
        placed = {slug(scanner["name"]): scanner["name"] for scanner in scanners}
        partly: dict[str, list[str]] = {}
        for entry in er.async_get(self._hass).entities.values():
            if entry.platform != BERMUDA or entry.disabled_by is None or entry.device_id not in tracked:
                continue
            scanner = placed.get(slug(scanner_name_of(entry.entity_id, entry.name or entry.original_name)))
            if scanner:
                partly.setdefault(tracked[entry.device_id], []).append(scanner)
        return partly

    @callback
    def scanner_list(self) -> list[dict]:
        """Every scanner Bermuda measures to and where it is, see discovery.scanner_list."""
        data = self._floor_plan.data
        plan = data.get("floor_plan") if data else None
        return scanner_list(plan, async_devices(self._hass))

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
