"""Constants for the Immersive Home integration."""

DOMAIN = "immersive_home"
MANUFACTURER = "Immersive Home"

# Unique id of the integration's own config entry. It has no device, it only makes
# Home Assistant load the integration at startup, so headsets can register.
HUB_UNIQUE_ID = "hub"

# Where the integration serves its Lovelace cards.
FRONTEND_URL = f"/{DOMAIN}/frontend"
FLOOR_PLAN_CARD = "immersive-home-floor-plan-card.js"
# The sidebar page to draw zones on, its element is defined in FLOOR_PLAN_CARD.
PANEL_URL_PATH = "immersive-home"
PANEL_ELEMENT = "immersive-home-panel"

# Fired on the event bus when a headset synced a new floor plan.
EVENT_FLOOR_PLAN_UPDATED = f"{DOMAIN}_floor_plan_updated"
# Dispatcher signal for the websocket subscriptions to the floor plan.
SIGNAL_FLOOR_PLAN_UPDATED = f"{DOMAIN}_floor_plan_updated"
# Dispatcher signal for the subscriptions to the tracked devices' positions, tracking.py.
SIGNAL_TRACKING_UPDATED = f"{DOMAIN}_tracking_updated"
# Dispatcher signal when the set of tracked devices changed, for their room sensors.
SIGNAL_TRACKED_DEVICES_UPDATED = f"{DOMAIN}_tracked_devices_updated"
# Dispatcher signal when who is in which room changed, for the rooms' sensors.
SIGNAL_ROOM_PRESENCE_UPDATED = f"{DOMAIN}_room_presence_updated"
# Dispatcher signal when the floor plan's rooms or the areas they are in changed.
SIGNAL_ROOMS_UPDATED = f"{DOMAIN}_rooms_updated"

# Dispatcher signal when zones were added, changed or deleted, zones.py.
SIGNAL_ZONES_UPDATED = f"{DOMAIN}_zones_updated"
# Dispatcher signal when who is in which zone changed.
SIGNAL_ZONE_PRESENCE_UPDATED = f"{DOMAIN}_zone_presence_updated"
# Fired on the event bus when a tracked device enters or leaves a zone.
EVENT_ZONE_ENTERED = f"{DOMAIN}_zone_entered"
EVENT_ZONE_LEFT = f"{DOMAIN}_zone_left"

# Option of the hub entry: give placed devices without an area the area of their room.
CONF_ASSIGN_AREAS = "assign_areas"

# Dispatcher signal for the debug view of the tracking, after every step.
SIGNAL_TRACKING_DEBUG = f"{DOMAIN}_tracking_debug"

# Dispatcher signal when the calibration's spots or its use changed (calibration.py).
SIGNAL_CALIBRATION_UPDATED = f"{DOMAIN}_calibration_updated"
