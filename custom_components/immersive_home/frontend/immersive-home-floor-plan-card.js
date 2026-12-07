/**
 * Immersive Home floor plan cards: the rooms set up in the headset, with the
 * entities placed in them showing their live state.
 *
 * The floor plan is synced by the headsets (format: app/lib/utils/floor_plan.gd)
 * and served by the integration through `immersive_home/floor_plan/subscribe`.
 * Coordinates are meters, +Y up. Seen from above +X is right and +Z is down, so
 * floor coordinates [x, z] map straight onto SVG coordinates.
 *
 * 2D, seen from above:
 *   type: custom:immersive-home-floor-plan-card
 *   title: Home               # optional
 *   north_up: false           # turn the plan so north is up (uses the heading set in the headset)
 *   rotation: 0               # degrees clockwise, when north_up is off
 *   show_compass: true
 *   show_room_names: true
 *   show_headsets: true       # highlight the rooms a headset is in
 *   overlay: none             # map shown at first: none, temperature or humidity
 *   group_devices: true       # one marker per device instead of one per entity
 *   hide_entities: []         # entity ids not to show
 *
 * Grouped by device, a device card placed in the headset is one marker, and so are
 * the entities of one device placed in the same room. Clicking a device runs the
 * main action of its main entity (toggle a light, play/pause media, press a button,
 * ...; others open it). Holding it, right-clicking it or the context menu key lists
 * all entities of the device with their controls. Entities without a device keep
 * their own marker, holding one opens it. Without grouping, clicking opens the entity.
 *
 * The temperature and humidity maps color each room by the temperature or humidity
 * sensors (and climate entities) placed in it, blended by distance between them.
 * Hidden entities still count. Rooms without one stay uncolored. Below the plan are
 * buttons to switch between the maps and the legend of the one shown.
 *
 * 3D, a dollhouse to turn by dragging (or the arrow keys), to zoom by scrolling or
 * pinching (or + and -) and to move by dragging with the right mouse button, shift
 * held or two fingers. All options above plus:
 *   type: custom:immersive-home-floor-plan-3d-card
 *   pitch: 55                 # degrees the view looks down, 15 (side) to 90 (top)
 *   aspect_ratio: 1.333       # width / height of the view
 *   show_lighting: true       # lights that are on light up their room in their color
 *
 * Markers that would overlap are moved apart, with a line to where their entity is.
 *
 * Both cards have a visual editor built on Home Assistant's ha-form. Options set
 * to their default are left out of the configuration.
 *
 * The 3D view is drawn in SVG with the painter's algorithm: floors first, then
 * the walls back to front. Walls facing the viewer are drawn see-through so the
 * rooms stay visible. That is plenty for extruded rooms and needs no WebGL library.
 * Light is drawn as radial gradients over the floor and far walls of a light's room.
 */

const CARD_2D = "immersive-home-floor-plan-card";
const CARD_3D = "immersive-home-floor-plan-3d-card";
// Margin around the plan, in meters.
const PADDING = 0.4;

// States drawn in the domain's active color.
const ACTIVE_STATES = new Set([
  "on", "open", "opening", "closing", "playing", "buffering", "home", "unlocked",
  "unlocking", "heat", "cool", "heat_cool", "auto", "dry", "fan_only", "cleaning",
  "returning", "active", "triggered", "pending", "arming", "armed_away", "armed_home",
  "armed_night", "armed_vacation", "armed_custom_bypass",
]);

// Domains whose value is shown below the marker.
const VALUE_DOMAINS = new Set(["sensor", "number", "input_number"]);

// Domains in order of how well they describe a device: the first one placed is the
// device's main entity. The app uses the same order (app/content/ui/menu/edit/device_utils.gd).
const DOMAIN_PRIORITY = [
  "light", "climate", "water_heater", "humidifier", "media_player", "person", "device_tracker", "vacuum",
  "cover", "fan", "alarm_control_panel", "camera", "lock", "switch", "weather", "air_quality", "calendar",
  "todo", "image", "number", "select", "text", "datetime", "date", "time", "timer", "event",
  "binary_sensor", "sensor", "button", "input_boolean", "input_number", "input_select", "input_text",
  "input_button", "counter", "automation", "scene", "script", "sun", "zone", "update",
];

// The service clicking a device calls on its main entity. Other domains (locks,
// alarms, climate, sensors, ...) open the entity instead: no accidental unlocking.
const MAIN_ACTIONS = {
  light: "toggle", switch: "toggle", input_boolean: "toggle", fan: "toggle", humidifier: "toggle",
  siren: "toggle", automation: "toggle", cover: "toggle", valve: "toggle",
  media_player: "media_play_pause",
  button: "press", input_button: "press", scene: "turn_on", script: "turn_on",
};
const ACTION_ICONS = {
  media_play_pause: "mdi:play-pause",
  press: "mdi:gesture-tap-button",
  turn_on: "mdi:play",
};

// How long a marker is held to list the device's entities, in milliseconds.
const HOLD_MS = 500;
const DEVICE_CARD = "device_card.";

const domainOf = (entityId) => String(entityId).split(".")[0];

const domainPriority = (entityId) => {
  const index = DOMAIN_PRIORITY.indexOf(domainOf(entityId));
  return index < 0 ? DOMAIN_PRIORITY.length : index;
};

/**
 * The entity ids a device card shows, its main entity first: its children, or for
 * floor plans saved without them, the ids in its options (each child is {id, ...}).
 */
const cardChildren = (entity) => {
  if (Array.isArray(entity.children)) return entity.children.map(String);
  const children = entity.options?.children;
  if (!Array.isArray(children)) return [];
  return children.filter((child) => child && child.id != null).map((child) => String(child.id));
};

/**
 * Every entity the plan places, device cards expanded into the entities they show:
 * [{id, position, room, card}], card is the index of the device card in plan.entities.
 */
const planPlacements = (plan) =>
  (plan.entities || []).flatMap((entity, index) => {
    if (!Array.isArray(entity.position)) return [];
    const id = String(entity.id);
    if (!id.startsWith(DEVICE_CARD)) return [{ id, position: entity.position, room: entity.room, card: null }];
    return cardChildren(entity).map((child) => ({ id: child, position: entity.position, room: entity.room, card: index }));
  });

// Colors of the tracked devices, the same as the headset's (tracked_markers.gd).
const TRACKED_COLORS = ["#59bfff", "#ff8c59", "#99e666", "#f273cc", "#ffd94d", "#a68cff"];
// People an mmWave sensor sees that no tracked device matches
const ANONYMOUS_COLOR = "#a6a6a6";

/** A device's color, the same on every card and every reload. */
const trackedColor = (id) => {
  let hash = 0;
  for (const char of String(id)) hash = (hash * 31 + char.codePointAt(0)) | 0;
  return TRACKED_COLORS[Math.abs(hash) % TRACKED_COLORS.length];
};

// Height the tracked devices are drawn at in 3D, meters: carried in a pocket or on a wrist.
const TRACKED_HEIGHT = 1.2;

/**
 * The debug view's panel: what the tracking found, as a checklist, then what each
 * sensor reads and where each device is, live. `data` is Tracking.debug_data.
 */
const debugPanelHtml = (data, where = "On the 2D card") => {
  if (!data) return `<div class="debug-title">Tracking debug</div><div class="debug-note">Loading…</div>`;
  if (data.error) return `<div class="debug-title">Tracking debug</div><div class="debug-note">${escapeHtml(data.error)}</div>`;

  const setup = data.setup || {};
  const item = (state, text) => `<li class="${state}"><span class="mark">${{ ok: "✓", warn: "⚠", bad: "✗" }[state]}</span><span>${text}</span></li>`;
  const count = (n, one, many) => `${n} ${n === 1 ? one : many}`;
  const names = (list) => list.map((name) => `<b>${escapeHtml(name)}</b>`).join(", ");
  const checks = [];

  checks.push(setup.floor_plan
    ? item(setup.rooms ? "ok" : "bad", `Floor plan: ${count(setup.rooms, "room", "rooms")}, ${count(setup.doors, "door", "doors")}`)
    : item("bad", "No floor plan yet: set up the rooms in the headset while it's connected"));
  checks.push(item(setup.scanners ? "ok" : setup.mmwave ? "warn" : "bad",
    `${count(setup.scanners || 0, "Bermuda scanner", "Bermuda scanners")} placed`));
  if (setup.disabled_distance_sensors) {
    checks.push(item("warn", `${count(setup.disabled_distance_sensors, `of Bermuda's "Distance to …" sensors is`, `of Bermuda's "Distance to …" sensors are`)} disabled: enable the ones of the devices to track`));
  }
  for (const scanner of setup.unplaced_scanners || []) {
    checks.push(item("warn", scanner.reason === "no device"
      ? `Bermuda measures to <b>${escapeHtml(scanner.name)}</b>, but no device has that name: renamed after Bermuda created its sensors?`
      : `<b>${escapeHtml(scanner.name)}</b> isn't placed in the house: place it in the headset, or on the Sensors tab of the Immersive Home page`));
  }
  checks.push(item(setup.tracked?.length ? "ok" : "bad",
    setup.tracked?.length ? `Tracked devices: ${names(setup.tracked)}` : "No tracked devices: no placed scanner has Bermuda distance sensors"));
  checks.push(item("ok", `${count(setup.mmwave || 0, "mmWave sensor", "mmWave sensors")} placed`));
  for (const sensor of setup.unplaced_mmwave || []) {
    checks.push(item(sensor.kind === "targets" ? "warn" : "ok", sensor.kind === "targets"
      ? `mmWave sensor <b>${escapeHtml(sensor.name)}</b> isn't placed: place and turn it on the Sensors tab, or in the headset`
      : `<b>${escapeHtml(sensor.name)}</b> senses presence but isn't placed. If it is an mmWave sensor, place it on the Sensors tab`));
  }
  if (setup.attenuation) checks.push(item("ok", `Bermuda attenuation: ${setup.attenuation}`));

  const scanners = data.scanners || [];
  const targets = Object.entries(data.targets || {});
  const targetNames = new Map(targets.map(([id, t]) => [id, t.name]));
  const readingIds = [...new Set(scanners.flatMap((s) => Object.keys(s.readings || {})))];
  for (const id of readingIds) if (!targetNames.has(id)) targetNames.set(id, id);

  const distance = (value) => (value === null || value === undefined ? `<span class="muted">not heard</span>` : `${Number(value).toFixed(1)} m`);
  const scannerTable = scanners.length
    ? `<table><tr><th>Scanner</th>${readingIds.map((id) => `<th>${escapeHtml(targetNames.get(id))}</th>`).join("")}</tr>
        ${scanners.map((s) => `<tr><td>${escapeHtml(s.name)}</td>${readingIds.map((id) => `<td>${id in (s.readings || {}) ? distance(s.readings[id]) : `<span class="muted">–</span>`}</td>`).join("")}</tr>`).join("")}
      </table>`
    : "";

  const states = { empty: "nobody", sensing: "someone", unknown: "no reading" };
  const mmwaveTable = (data.mmwave || []).length
    ? `<table><tr><th>mmWave sensor</th><th>Kind</th><th>Senses</th><th>Mounted</th></tr>
        ${data.mmwave.map((s) => `<tr><td>${escapeHtml(s.name)}</td><td>${s.kind === "targets" ? "tracks people" : "presence"}</td>
          <td>${states[s.state] || s.state}${s.detections?.length ? ` (${s.detections.length})` : ""}</td>
          <td>${s.facing ? "on a wall" : s.kind === "targets" ? `<span class="warn">on the ceiling: can't place its points</span>` : "on the ceiling"}</td></tr>`).join("")}
      </table>`
    : "";

  const estimates = data.estimates || {};
  const published = data.published || {};
  const devices = Object.keys(estimates).filter((id) => estimates[id].kind !== "mmwave");
  const deviceTable = devices.length
    ? `<table><tr><th>Device</th><th>Room</th><th>Unsure by</th><th>mmWave</th><th>Shown</th></tr>
        ${devices.map((id) => {
          const e = estimates[id];
          const shown = published[id];
          const moved = shown ? Math.hypot(shown.position[0] - e.position[0], shown.position[1] - e.position[1]) : null;
          return `<tr><td><span class="swatch" style="background:${trackedColor(id)}"></span>${escapeHtml(e.name || id)}</td>
            <td>${escapeHtml(e.room || "–")} ${Math.round((e.rooms?.[e.room] || 0) * 100)}%</td>
            <td>${Number(e.radius).toFixed(1)} m</td>
            <td>${data.targets?.[id]?.matched ? "seen" : `<span class="muted">–</span>`}</td>
            <td>${moved === null ? `<span class="muted">not yet</span>` : moved < 0.05 ? "here" : `${moved.toFixed(1)} m behind`}</td></tr>`;
        }).join("")}
      </table>`
    : "";
  const someone = Object.values(estimates).filter((e) => e.kind === "mmwave").length;

  const time = data.updated_at ? new Date(data.updated_at).toLocaleTimeString() : null;
  return `
    <div class="debug-title">Tracking debug</div>
    <ul class="debug-checks">${checks.join("")}</ul>
    ${scannerTable}${mmwaveTable}${deviceTable}
    ${someone ? `<div class="debug-note">${someone} ${someone === 1 ? "person" : "people"} seen by mmWave sensors without a tracked device</div>` : ""}
    <div class="debug-note">${time ? `Updated ${escapeHtml(time)}, every second` : "No update yet: nothing to track"}.
      ${data.scanners ? `${where}: squares are scanners with a circle per device at the distance Bermuda reports, small dots each device's guesses, the hollow ring its newest estimate.` : ""}</div>`;
};

const escapeHtml = (text) =>
  String(text).replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

const clamp = (value, min, max) => Math.min(max, Math.max(min, value));
const DEG = Math.PI / 180;

/**
 * Points as an SVG `points` value. Every coordinate goes through Number, so
 * nothing but numbers can end up in the markup.
 */
const svgPoints = (points) =>
  points.map(([x, y]) => `${Number(x).toFixed(4)},${Number(y).toFixed(4)}`).join(" ");

/** Turns a floor point clockwise (as seen on screen) by `degrees`. */
const rotate = ([x, z], degrees) => {
  const c = Math.cos(degrees * DEG);
  const s = Math.sin(degrees * DEG);
  return [x * c - z * s, x * s + z * c];
};

/** Twice the signed area of a polygon, positive for counter-clockwise in a y-up frame. */
const signedArea = (points) =>
  points.reduce((sum, [x0, y0], i) => {
    const [x1, y1] = points[(i + 1) % points.length];
    return sum + x0 * y1 - x1 * y0;
  }, 0);

/** Area centroid of a polygon, the vertex average for degenerate ones. */
const centroid = (points) => {
  let area = 0;
  let cx = 0;
  let cy = 0;
  points.forEach(([x0, y0], i) => {
    const [x1, y1] = points[(i + 1) % points.length];
    const cross = x0 * y1 - x1 * y0;
    area += cross;
    cx += (x0 + x1) * cross;
    cy += (y0 + y1) * cross;
  });
  if (Math.abs(area) < 1e-6) {
    const n = points.length;
    return [points.reduce((s, p) => s + p[0], 0) / n, points.reduce((s, p) => s + p[1], 0) / n];
  }
  return [cx / (3 * area), cy / (3 * area)];
};

const insidePolygon = ([x, y], points) => {
  let inside = false;
  points.forEach(([x0, y0], i) => {
    const [x1, y1] = points[(i + 1) % points.length];
    if (y0 > y !== y1 > y && x < ((x1 - x0) * (y - y0)) / (y1 - y0) + x0) inside = !inside;
  });
  return inside;
};

const distanceToSegment = ([x, y], [x0, y0], [x1, y1]) => {
  const dx = x1 - x0;
  const dy = y1 - y0;
  const length = dx * dx + dy * dy;
  const t = length === 0 ? 0 : Math.max(0, Math.min(1, ((x - x0) * dx + (y - y0) * dy) / length));
  return Math.hypot(x - (x0 + t * dx), y - (y0 + t * dy));
};

/**
 * Where to put a room's name: the point of the room furthest from its walls and the
 * markers in it, so the name is readable. Searched on a grid, near the centroid wins ties.
 */
const labelPosition = (points, obstacles) => {
  const center = centroid(points);
  const xs = points.map((p) => p[0]);
  const ys = points.map((p) => p[1]);
  const minX = Math.min(...xs);
  const minY = Math.min(...ys);
  const step = Math.max(Math.max(...xs) - minX, Math.max(...ys) - minY) / 24;

  let best = center;
  let bestScore = -Infinity;

  for (let x = minX + step / 2; x < minX + step * 24; x += step) {
    for (let y = minY + step / 2; y < minY + step * 24; y += step) {
      if (!insidePolygon([x, y], points)) continue;

      // Labels are wide: walls left and right count less than above and below.
      const walls = Math.min(...points.map((p, i) => distanceToSegment([x, y], p, points[(i + 1) % points.length])));
      const markers = Math.min(Infinity, ...obstacles.map((o) => Math.hypot((x - o[0]) * 0.6, y - o[1])));
      const score = Math.min(walls, markers * 0.8, 1.2) - Math.hypot(x - center[0], y - center[1]) * 0.05;

      if (score > bestScore) {
        bestScore = score;
        best = [x, y];
      }
    }
  }
  return best;
};

/**
 * Zones drawn on the floor plan in the Immersive Home panel (zones.py), as SVG in
 * floor coordinates: [{id, name, polygon: [[x, z], ...]}], `presence` {zone id:
 * {people, names, occupied}}. Names stay upright whatever `angle` the plan is turned
 * by, `size` is their height in meters.
 */
const zonesSvg = (zones, presence, angle, size = 0.22, selected = null) =>
  (zones || [])
    .filter((zone) => Array.isArray(zone.polygon) && zone.polygon.length >= 3)
    .map((zone) => {
      const occupied = presence?.[zone.id]?.occupied ? " occupied" : "";
      const chosen = zone.id === selected ? " selected" : "";
      const [cx, cz] = centroid(zone.polygon);
      return `<g class="zone${occupied}${chosen}" data-zone="${escapeHtml(zone.id)}">
        <polygon points="${svgPoints(zone.polygon)}"></polygon>
        <text transform="translate(${Number(cx).toFixed(3)} ${Number(cz).toFixed(3)}) rotate(${-Number(angle)})"
          style="font-size: ${Number(size).toFixed(3)}px">${escapeHtml(zone.name)}</text>
      </g>`;
    })
    .join("");

const ZONE_STYLES = `
  .zone polygon {
    fill: var(--accent-color, #ff9800);
    fill-opacity: 0.08;
    stroke: var(--accent-color, #ff9800);
    stroke-width: 1.5px;
    stroke-dasharray: 5 3;
    vector-effect: non-scaling-stroke;
    transition: fill-opacity 0.3s;
  }
  .zone.occupied polygon { fill-opacity: 0.3; stroke-dasharray: none; }
  .zone text {
    text-anchor: middle;
    dominant-baseline: middle;
    fill: var(--accent-color, #ff9800);
    font-weight: 500;
    paint-order: stroke;
    stroke: var(--card-background-color, #fff);
    stroke-width: 3px;
    vector-effect: non-scaling-stroke;
    pointer-events: none;
  }
`;

const isUnavailable = (stateObj) =>
  !stateObj || stateObj.state === "unavailable" || stateObj.state === "unknown";

const markerColor = (stateObj) => {
  if (isUnavailable(stateObj)) return "var(--disabled-text-color, #bdbdbd)";

  const domain = stateObj.entity_id.split(".")[0];
  const rgb = stateObj.attributes.rgb_color;

  if (domain === "light" && stateObj.state === "on" && Array.isArray(rgb)) {
    return `rgb(${rgb.join(",")})`;
  }
  if (ACTIVE_STATES.has(stateObj.state)) {
    return `var(--state-${domain}-active-color, var(--state-active-color, var(--amber-color, #ffc107)))`;
  }
  return "var(--state-icon-color, var(--secondary-text-color))";
};

/** Approximate color of black-body light, for lights set by color temperature. */
const kelvinToRgb = (kelvin) => {
  const t = clamp(kelvin, 1000, 40000) / 100;
  const r = t <= 66 ? 255 : 329.698727446 * Math.pow(t - 60, -0.1332047592);
  const g = t <= 66 ? 99.4708025861 * Math.log(t) - 161.1195681661 : 288.1221695283 * Math.pow(t - 60, -0.0755148492);
  const b = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * Math.log(t - 10) - 305.0447927307;
  return [r, g, b].map((v) => Math.round(clamp(v, 0, 255)));
};

/** The light a light entity gives off: {rgb, strength 0..1}, null when it is off. */
const lightGlow = (stateObj) => {
  if (!stateObj || !stateObj.entity_id.startsWith("light.") || stateObj.state !== "on") return null;
  const { rgb_color: rgb, color_temp_kelvin: kelvin, brightness } = stateObj.attributes;

  let color = [255, 190, 110]; // a warm white for lights without a color
  if (Array.isArray(rgb) && rgb.length === 3) color = rgb;
  else if (Number(kelvin) > 0) color = kelvinToRgb(Number(kelvin));

  const strength = typeof brightness === "number" ? 0.3 + 0.7 * clamp(brightness / 255, 0, 1) : 1;
  return { rgb: color, strength };
};

/**
 * Maps colored by the readings of the sensors placed in the rooms. Stops are
 * [value, rgb], temperatures in °C. The headset's Map View uses the same scales
 * (app/content/system/miniature: temp_gradient.tres, humid_gradient.tres and
 * default_scale in miniature.gd), keep them in step.
 */
const OVERLAYS = {
  temperature: {
    label: "Temperature",
    icon: "mdi:thermometer",
    stops: [[16, [49, 110, 206]], [19, [64, 176, 206]], [21.5, [92, 190, 110]], [24, [240, 200, 60]], [27, [240, 120, 50]], [30, [214, 48, 49]]],
  },
  humidity: {
    label: "Humidity",
    icon: "mdi:water-percent",
    stops: [[20, [214, 130, 50]], [35, [236, 200, 100]], [45, [110, 190, 120]], [60, [70, 165, 215]], [80, [40, 80, 200]]],
  },
};

const toCelsius = (value, unit) => (unit === "°F" ? ((value - 32) * 5) / 9 : value);

/** The temperature (°C) or humidity (%) an entity reads, null when it has none. */
const sensorReading = (stateObj, kind, systemUnit) => {
  if (isUnavailable(stateObj)) return null;
  const domain = stateObj.entity_id.split(".")[0];
  const attributes = stateObj.attributes;
  let value = null;

  if (domain === "climate") {
    value = Number(attributes[kind === "temperature" ? "current_temperature" : "current_humidity"]);
    if (kind === "temperature") value = toCelsius(value, systemUnit);
  } else if (domain === "sensor" && attributes.device_class === kind) {
    value = Number(stateObj.state);
    if (kind === "temperature") value = toCelsius(value, attributes.unit_of_measurement);
  }
  return Number.isFinite(value) ? value : null;
};

/** The color of `value` on a scale of OVERLAYS. */
const scaleColor = (stops, value) => {
  if (value <= stops[0][0]) return stops[0][1];
  for (let i = 1; i < stops.length; i++) {
    const [v1, c1] = stops[i];
    if (value > v1) continue;
    const [v0, c0] = stops[i - 1];
    const t = (value - v0) / (v1 - v0);
    return c0.map((c, k) => Math.round(c + (c1[k] - c) * t));
  }
  return stops[stops.length - 1][1];
};

/**
 * The readings blended over a room's floor, by inverse distance weighting, as an
 * image covering the room's bounds in floor coordinates.
 */
const fieldImage = (polygon, readings, stops) => {
  const xs = polygon.map((p) => p[0]);
  const zs = polygon.map((p) => p[1]);
  const minX = Math.min(...xs);
  const minZ = Math.min(...zs);
  const width = Math.max(Math.max(...xs) - minX, 0.01);
  const height = Math.max(Math.max(...zs) - minZ, 0.01);

  // About 10 cm a pixel, the browser smooths it when scaling up.
  const scale = Math.min(10, 96 / Math.max(width, height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(2, Math.ceil(width * scale));
  canvas.height = Math.max(2, Math.ceil(height * scale));
  const context = canvas.getContext("2d");
  const image = context.createImageData(canvas.width, canvas.height);

  for (let py = 0; py < canvas.height; py++) {
    const z = minZ + ((py + 0.5) / canvas.height) * height;
    for (let px = 0; px < canvas.width; px++) {
      const x = minX + ((px + 0.5) / canvas.width) * width;
      let sum = 0;
      let weights = 0;
      for (const r of readings) {
        const weight = 1 / ((x - r.x) ** 2 + (z - r.z) ** 2 + 0.04);
        sum += r.value * weight;
        weights += weight;
      }
      const [red, green, blue] = scaleColor(stops, sum / weights);
      const i = (py * canvas.width + px) * 4;
      image.data[i] = red;
      image.data[i + 1] = green;
      image.data[i + 2] = blue;
      image.data[i + 3] = 255;
    }
  }
  context.putImageData(image, 0, 0);
  return { href: canvas.toDataURL(), x: minX, y: minZ, width, height };
};

/**
 * Pushes overlapping markers apart. Nodes are {x, y, r, ax, ay} in pixels, (ax, ay)
 * the true position. Markers whose true position is in the view are kept in it.
 */
const spreadOut = (nodes, width, height) => {
  for (let iteration = 0; iteration < 60; iteration++) {
    let overlap = false;

    for (let i = 0; i < nodes.length; i++) {
      for (let j = i + 1; j < nodes.length; j++) {
        const a = nodes[i];
        const b = nodes[j];
        const dx = b.x - a.x;
        const dy = b.y - a.y;
        const min = a.r + b.r + 2;
        if (Math.abs(dx) >= min || Math.abs(dy) >= min) continue;
        const distance = Math.hypot(dx, dy);
        if (distance >= min) continue;
        overlap = true;

        let ux = dx / distance;
        let uy = dy / distance;
        if (distance < 0.01) {
          // Same spot: fan them out, the golden angle keeps the directions apart.
          const angle = (i + j) * 2.39996;
          ux = Math.cos(angle);
          uy = Math.sin(angle);
        }
        const push = (min - distance) / 2;
        a.x -= ux * push;
        a.y -= uy * push;
        b.x += ux * push;
        b.y += uy * push;
      }
    }

    for (const n of nodes) {
      if (n.ax < 0 || n.ax > width || n.ay < 0 || n.ay > height) continue;
      n.x = clamp(n.x, Math.min(n.r, n.ax), Math.max(width - n.r, n.ax));
      n.y = clamp(n.y, Math.min(n.r, n.ay), Math.max(height - n.r, n.ay));
    }
    if (!overlap) break;
  }
};

/** Subscription, messages, entity markers and headsets, shared by the 2D and 3D card. */
/**
 * The debug view on the plan as SVG, in floor coordinates, for a layer turned by
 * `angle`: mmWave coverage and what the sensors see, each scanner with a circle per
 * device at the distance Bermuda reports, each device's particles and newest
 * estimate. `data` is Tracking.debug_data, `rooms` the floor plan's rooms.
 */
const debugSvg = (data, rooms, angle) => {
  const f = (n) => Number(n).toFixed(3);
  const corners = rooms.flatMap((room) => room.polygon);
  const margin = 0.6;
  const [minX, maxX] = [Math.min(...corners.map((p) => p[0])) - margin, Math.max(...corners.map((p) => p[0])) + margin];
  const [minZ, maxZ] = [Math.min(...corners.map((p) => p[1])) - margin, Math.max(...corners.map((p) => p[1])) + margin];

  // The sensors don't see through walls: their areas are cut to the rooms. Nothing
  // is drawn beyond the plan, the distance circles would reach over the card.
  const id = Math.random().toString(36).slice(2, 8);
  const clip = `debug-rooms-${id}`;
  const parts = [
    `<clipPath id="${clip}">${rooms.map((room) => `<polygon points="${svgPoints(room.polygon)}"></polygon>`).join("")}</clipPath>`,
    `<clipPath id="debug-bounds-${id}"><rect x="${f(minX)}" y="${f(minZ)}" width="${f(maxX - minX)}" height="${f(maxZ - minZ)}"></rect></clipPath>`,
    `<g clip-path="url(#debug-bounds-${id})">`,
  ];

  for (const sensor of data.mmwave || []) {
    const [x, , z] = sensor.position;
    const state = `debug-area ${sensor.state}" clip-path="url(#${clip})`;
    if (sensor.facing) {
      // The cone, its arc drawn as a polyline
      const start = Math.atan2(sensor.facing[1], sensor.facing[0]) - sensor.half_angle * DEG;
      const points = [[x, z]];
      for (let i = 0; i <= 16; i++) {
        const a = start + (2 * sensor.half_angle * DEG * i) / 16;
        points.push([x + Math.cos(a) * sensor.reach, z + Math.sin(a) * sensor.reach]);
      }
      parts.push(`<polygon class="${state}" points="${svgPoints(points)}"></polygon>`);
    } else {
      parts.push(`<circle class="${state}" cx="${f(x)}" cy="${f(z)}" r="${f(sensor.reach)}"></circle>`);
    }
    parts.push(`<circle class="debug-mmwave" cx="${f(x)}" cy="${f(z)}" r="0.12"></circle>`);
    for (const [dx, dz] of sensor.detections || []) {
      parts.push(`<path class="debug-seen" d="M${f(dx - 0.15)} ${f(dz - 0.15)}L${f(dx + 0.15)} ${f(dz + 0.15)}M${f(dx - 0.15)} ${f(dz + 0.15)}L${f(dx + 0.15)} ${f(dz - 0.15)}"></path>`);
    }
  }

  const estimates = data.estimates || {};
  for (const scanner of data.scanners || []) {
    const [x, y, z] = scanner.position;
    // Bermuda's distance is in 3D, the device is carried at about 1 m.
    const height = y - 1.0;
    for (const [target, distance] of Object.entries(scanner.readings || {})) {
      if (distance === null || distance === undefined) continue;
      const radius = Math.sqrt(Math.max(distance * distance - height * height, 0.01));
      parts.push(`<circle class="debug-distance" style="--tracked-color:${trackedColor(target)}" cx="${f(x)}" cy="${f(z)}" r="${f(radius)}"></circle>`);
    }
    parts.push(`<rect class="debug-scanner" x="${f(x - 0.13)}" y="${f(z - 0.13)}" width="0.26" height="0.26"></rect>`);
  }

  for (const [target, debug] of Object.entries(data.targets || {})) {
    const color = trackedColor(target);
    for (const [px, pz] of debug.particles || []) {
      parts.push(`<circle class="debug-particle" style="--tracked-color:${color}" cx="${f(px)}" cy="${f(pz)}" r="0.05"></circle>`);
    }
    const estimate = estimates[target];
    if (estimate) {
      const [ex, ez] = estimate.position;
      parts.push(`<circle class="debug-estimate" style="--tracked-color:${color}" cx="${f(ex)}" cy="${f(ez)}" r="0.22"></circle>`);
      if (debug.matched) {
        parts.push(`<line class="debug-match" style="--tracked-color:${color}" x1="${f(debug.matched[0])}" y1="${f(debug.matched[1])}" x2="${f(ex)}" y2="${f(ez)}"></line>`);
      }
    }
  }

  parts.push("</g>");

  // Names upright, whatever the plan's rotation, and not cut off at the plan's edge
  for (const sensor of [...(data.scanners || []), ...(data.mmwave || [])]) {
    const [x, , z] = sensor.position;
    parts.push(`<text class="debug-name" transform="translate(${f(x)} ${f(z)}) rotate(${-angle}) translate(0 -0.22)">${escapeHtml(sensor.name)}</text>`);
  }

  return parts.join("");
};

class FloorPlanCardBase extends HTMLElement {
  constructor() {
    super();
    this.attachShadow({ mode: "open" });
    this._config = {};
    this._hass = null;
    this._data = null; // {floor_plan, device_id, updated_at}
    this._error = null;
    this._unsub = null;
    this._markers = []; // {entityId, element, icon, value, stateObj}
    this._roomLabels = new Map(); // room name -> label element
    this._container = null;
    // Where the tracked phones and watches are, located by the integration (tracking.py):
    // device id -> {name, position: [x, z], radius, room, rooms}
    this._tracked = {};
    this._trackingUnsub = null;
    this._trackedLabels = new Map(); // device id -> label element
    // The debug view of the tracking (config debug: true), see Tracking.debug_data
    this._debugData = null;
    this._debugUnsub = null;
    // Zones drawn in the Immersive Home panel and who is in them, see zones.py
    this._zones = [];
    this._zonePresence = {};
    this._zonesUnsub = null;
  }

  static getStubConfig() {
    return {};
  }

  setConfig(config) {
    if (config.hide_entities && !Array.isArray(config.hide_entities)) {
      throw new Error("hide_entities must be a list of entity ids");
    }
    if (config.overlay && config.overlay !== "none" && !OVERLAYS[config.overlay]) {
      throw new Error(`overlay must be one of none, ${Object.keys(OVERLAYS).join(", ")}`);
    }
    this._config = { ...config };
    this._overlay = OVERLAYS[config.overlay] ? config.overlay : null;
    this._render();
    this._syncDebug();
  }

  set hass(hass) {
    const first = !this._hass;
    this._hass = hass;
    if (first) {
      this._subscribe();
      this._syncDebug();
    }
    this._updateStates();
  }

  connectedCallback() {
    this._subscribe();
    this._syncDebug();
  }

  disconnectedCallback() {
    this._unsubscribe();
    this._syncDebug();
  }

  /** Subscribes to the tracking's debug data while the debug view is on and shown. */
  _syncDebug() {
    const wanted = Boolean(this._config.debug) && Boolean(this._hass) && this.isConnected;
    if (wanted && !this._debugUnsub) {
      this._debugUnsub = this._hass.connection.subscribeMessage(
        (data) => {
          this._debugData = data;
          this._debugChanged();
        },
        { type: "immersive_home/tracking/debug" },
      );
      this._debugUnsub.catch(() => {
        this._debugUnsub = null;
        this._debugData = { error: "The Immersive Home integration needs to be updated for the debug view." };
        this._debugChanged();
      });
    } else if (!wanted && this._debugUnsub) {
      this._debugUnsub.then((unsub) => unsub()).catch(() => {});
      this._debugUnsub = null;
      this._debugData = null;
    }
  }

  /** The debug data changed: the panel below the plan, and what the card draws. */
  _debugChanged() {
    const panel = this.shadowRoot.querySelector(".debug-panel");
    if (panel) panel.innerHTML = debugPanelHtml(this._debugData);
    this._drawDebug();
  }

  /** Draws the debug data on the plan, implemented by the cards. */
  _drawDebug() {}

  getCardSize() {
    return 6;
  }

  getGridOptions() {
    return { columns: 12, min_columns: 6, min_rows: 4 };
  }

  _subscribe() {
    if (this._unsub || !this._hass || !this.isConnected) return;

    this._unsub = this._hass.connection.subscribeMessage(
      (data) => {
        this._data = data;
        this._error = null;
        this._render();
      },
      { type: "immersive_home/floor_plan/subscribe" },
    );

    this._unsub.catch((err) => {
      this._unsub = null;
      this._error =
        err && err.code === "unknown_command"
          ? "The Immersive Home integration is not installed or needs to be updated."
          : `Could not load the floor plan: ${(err && (err.message || err.code)) || err}`;
      this._render();
    });

    this._trackingUnsub = this._hass.connection.subscribeMessage(
      (data) => {
        this._tracked = (data && data.targets) || {};
        this._trackedChanged();
      },
      { type: "immersive_home/tracking/subscribe" },
    );
    // Older integrations don't locate devices: there is just nothing to show.
    this._trackingUnsub.catch(() => {
      this._trackingUnsub = null;
    });

    this._zonesUnsub = this._hass.connection.subscribeMessage(
      (data) => {
        this._zones = Array.isArray(data?.zones) ? data.zones : [];
        this._zonePresence = data?.presence || {};
        this._zonesChanged();
      },
      { type: "immersive_home/zones/subscribe" },
    );
    // Older integrations have no zones.
    this._zonesUnsub.catch(() => {
      this._zonesUnsub = null;
    });
  }

  /** The zones to draw, none when the card hides them. */
  _shownZones() {
    return this._config.show_zones === false ? [] : this._zones;
  }

  /** The zones or who is in them changed, implemented by the cards. */
  _zonesChanged() {}

  _unsubscribe() {
    if (this._zonesUnsub) {
      this._zonesUnsub.then((unsub) => unsub()).catch(() => {});
      this._zonesUnsub = null;
    }
    if (this._trackingUnsub) {
      this._trackingUnsub.then((unsub) => unsub()).catch(() => {});
      this._trackingUnsub = null;
    }
    if (!this._unsub) return;
    this._unsub.then((unsub) => unsub()).catch(() => {});
    this._unsub = null;
  }

  /**
   * The tracked devices to draw: [{id, name, x, z, radius, room, share, color}], in the
   * floor plan's coordinates; share null for people an mmWave sensor sees, who are
   * shown without a tracked device. None when the card hides them.
   */
  _trackedTargets() {
    if (this._config.show_tracked === false) return [];
    return Object.entries(this._tracked || {}).flatMap(([id, target]) => {
      const position = target?.position;
      if (!Array.isArray(position) || position.length !== 2) return [];
      const [x, z] = position.map(Number);
      if (!Number.isFinite(x) || !Number.isFinite(z)) return [];
      const anonymous = target.kind === "mmwave";
      const room = String(target.room || "");
      return [{
        id,
        name: String(target.name || (anonymous ? "Someone" : id)),
        x,
        z,
        radius: clamp(Number(target.radius) || 0.5, anonymous ? 0.2 : 0.3, 3),
        room,
        share: anonymous ? null : Number(target.rooms?.[room]) || 0,
        color: anonymous ? ANONYMOUS_COLOR : trackedColor(id),
      }];
    });
  }

  /**
   * The labels of `targets` (from _trackedTargets), kept between updates so they can
   * glide; the labels of devices that are gone are removed. The cards place them.
   */
  _syncTrackedLabels(targets) {
    if (!this._container) return;
    const shown = new Set();
    for (const target of targets) {
      shown.add(target.id);
      let label = this._trackedLabels.get(target.id);
      if (!label) {
        label = document.createElement("div");
        label.className = "tracked-label";
        this._container.appendChild(label);
        this._trackedLabels.set(target.id, label);
      }
      label.style.setProperty("--tracked-color", target.color);
      const share = target.share === null ? "" : ` ${Math.round(target.share * 100)}%`;
      const room = target.room ? `<span class="room">${escapeHtml(target.room)}${share}</span>` : "";
      label.innerHTML = `<span class="name">${escapeHtml(target.name)}</span>${room}`;
    }
    for (const [id, label] of this._trackedLabels) {
      if (shown.has(id)) continue;
      label.remove();
      this._trackedLabels.delete(id);
    }
  }

  /** Where the tracked devices are changed, implemented by the cards. */
  _trackedChanged() {}

  /** Room names a headset is in, from the room sensors of the integration. */
  _headsetRooms() {
    const rooms = new Set();
    if (!this._hass || this._config.show_headsets === false) return rooms;

    for (const entry of Object.values(this._hass.entities || {})) {
      if (entry.platform !== "immersive_home" || !entry.entity_id.startsWith("sensor.")) continue;
      const stateObj = this._hass.states[entry.entity_id];
      if (!isUnavailable(stateObj)) rooms.add(stateObj.state);
    }
    return rooms;
  }

  _render() {
    const root = this.shadowRoot;
    const plan = this._data?.floor_plan;
    const title = this._config.title;

    this._markers = [];
    this._roomLabels = new Map();
    this._trackedLabels = new Map();
    this._container = null;
    this._leaders = null;
    this._headsetKey = null;
    this._plan = plan;
    this._placements = plan ? planPlacements(plan) : [];
    this._deviceEntityIndex = null;
    this._details = null;
    this._held = null;
    this._readings = null; // {temperature: [{room, x, z, value}], humidity: [...]}
    this._readingsKey = null;
    this._overlayLayers = new Map(); // overlay -> SVG in floor coordinates
    this._overlayBar = null;
    this._resizeObserver?.disconnect();
    this._resizeObserver = null;
    this._teardown();

    let body;
    if (this._error) {
      body = `<div class="message">${escapeHtml(this._error)}</div>`;
    } else if (!this._data) {
      body = `<div class="message">Loading floor plan…</div>`;
    } else if (!plan || !plan.rooms || plan.rooms.length === 0) {
      body = `<div class="message">No floor plan yet. Set up your rooms in Immersive Home while it is connected to Home Assistant.</div>`;
    } else {
      body = `<div class="plan"></div><div class="overlay-bar" hidden></div>`;
    }

    const debug = this._config.debug ? `<div class="debug-panel">${debugPanelHtml(this._debugData)}</div>` : "";
    root.innerHTML = `
      <style>${BASE_STYLES}${ZONE_STYLES}${this.constructor.styles || ""}</style>
      <ha-card ${title ? `header="${escapeHtml(title)}"` : ""}>
        <div class="content">${body}${debug}</div>
      </ha-card>`;

    if (plan && plan.rooms && plan.rooms.length > 0 && !this._error) {
      this._container = root.querySelector(".plan");
      this._overlayBar = root.querySelector(".overlay-bar");
      this._renderPlan(this._container, plan);
      this._updateStates(true);
      this._trackedChanged();
      this._zonesChanged();
      this._drawDebug();

      // Marker spacing is in pixels, it is redone when the card changes size.
      if (window.ResizeObserver) {
        this._resizeObserver = new ResizeObserver(() => this._resized());
        this._resizeObserver.observe(this._container);
      }
    }
  }

  /** Draws the plan into `container`, implemented by the cards. */
  _renderPlan(_container, _plan) {}

  /** The card changed size, implemented by the cards. */
  _resized() {}

  /**
   * States changed: `changed` when a marker changed, `layout` when one changed size.
   * Called on every update, as entities without a marker of their own (on a device's
   * marker) change too. Implemented by the cards.
   */
  _markersChanged(_layout, _changed) {}

  /**
   * Places the markers at their points (in the units of `box`, the viewBox), moving
   * apart the ones that would overlap and linking those to their true position.
   * Returns where each marker ended up, in the units of `box`.
   */
  _spreadMarkers(placed, box) {
    const container = this._container;
    const width = container.clientWidth;
    const height = container.clientHeight;
    const sx = width / box.width;
    const sy = height / box.height;

    const nodes = placed.map(({ marker, point }) => {
      const x = (point[0] - box.minX) * sx;
      const y = (point[1] - box.minY) * sy;
      // Markers with a value below are taller.
      return { marker, point, ax: x, ay: y, x, y, r: marker.value.textContent ? 23 : 17 };
    });
    if (width > 0 && height > 0) spreadOut(nodes, width, height);

    const lines = [];
    for (const n of nodes) {
      const element = n.marker.element;
      element.style.left = `${(((n.point[0] - box.minX) / box.width) * 100).toFixed(3)}%`;
      element.style.top = `${(((n.point[1] - box.minY) / box.height) * 100).toFixed(3)}%`;
      const dx = n.x - n.ax;
      const dy = n.y - n.ay;
      element.style.setProperty("--dx", `${dx.toFixed(1)}px`);
      element.style.setProperty("--dy", `${dy.toFixed(1)}px`);

      if (Math.hypot(dx, dy) > 4) {
        lines.push(
          `<line class="leader" x1="${n.ax.toFixed(1)}" y1="${n.ay.toFixed(1)}" x2="${n.x.toFixed(1)}" y2="${n.y.toFixed(1)}"></line>`,
          `<circle class="anchor" cx="${n.ax.toFixed(1)}" cy="${n.ay.toFixed(1)}" r="2.5"></circle>`,
        );
      }
    }
    if (this._leaders) this._leaders.innerHTML = lines.join("");

    return nodes.map((n) => (width > 0 && height > 0 ? [box.minX + n.x / sx, box.minY + n.y / sy] : n.point));
  }

  /** Highlights the rooms headsets are in, implemented by the cards. */
  _applyHeadsets(_rooms) {}

  /** Releases what _renderPlan set up outside of the shadow DOM. */
  _teardown() {}

  _hiddenEntities() {
    return new Set(this._config.hide_entities || []);
  }

  _grouped() {
    return this._config.group_devices !== false;
  }

  /** The placed entities that are shown, as planPlacements(). */
  _visiblePlacements() {
    const hidden = this._hiddenEntities();
    return this._placements.filter((p) => !hidden.has(p.id));
  }

  /**
   * What gets a marker: [{entityId, entityIds, deviceId, position, room, grouped}].
   * entityId is the main entity, entityIds the placed ones, deviceId the Home
   * Assistant device or null. Grouped, a device card is one marker and the entities
   * of a device placed in one room are another, or join the device's card there.
   */
  _markerGroups() {
    const visible = this._visiblePlacements();
    if (!this._grouped()) {
      return visible.map((p) => ({
        entityId: p.id, entityIds: [p.id], deviceId: null, position: p.position, room: p.room, grouped: false,
      }));
    }

    const registry = this._hass?.entities || {};
    const devices = this._hass?.devices || {};
    const groups = [];
    const cards = new Map(); // card index -> group
    const deviceRooms = new Map(); // "device id|room" -> group

    const add = (group, placement) => {
      if (!group.placements.some((p) => p.id === placement.id)) group.placements.push(placement);
    };

    for (const p of visible) {
      if (p.card === null) continue;
      let group = cards.get(p.card);
      if (!group) {
        const device = String(this._plan.entities[p.card].id).slice(DEVICE_CARD.length);
        // Entities without a device are put on a card per domain, "other.<domain>".
        group = { deviceId: devices[device] ? device : null, card: true, room: p.room, placements: [] };
        cards.set(p.card, group);
        groups.push(group);
        const key = `${group.deviceId}|${p.room}`;
        if (group.deviceId && !deviceRooms.has(key)) deviceRooms.set(key, group);
      }
      add(group, p);
    }

    for (const p of visible) {
      if (p.card !== null) continue;
      const deviceId = registry[p.id]?.device_id || null;
      const key = `${deviceId}|${p.room}`;
      let group = deviceId ? deviceRooms.get(key) : null;
      if (!group) {
        group = { deviceId, card: false, room: p.room, placements: [] };
        groups.push(group);
        if (deviceId) deviceRooms.set(key, group);
      }
      add(group, p);
    }

    return groups.map((group) => {
      // A card lists the device's main entity first, else the best domain wins.
      const main = group.card
        ? group.placements[0]
        : group.placements.reduce((best, p) => (domainPriority(p.id) < domainPriority(best.id) ? p : best));
      return {
        entityId: main.id,
        entityIds: [main.id, ...group.placements.filter((p) => p !== main).map((p) => p.id)],
        deviceId: group.deviceId,
        position: main.position,
        room: group.room,
        grouped: true,
      };
    });
  }

  /** Entity ids per device, from the entity registry, hidden ones left out. */
  _deviceEntities(deviceId) {
    if (!this._deviceEntityIndex) {
      this._deviceEntityIndex = new Map();
      for (const entry of Object.values(this._hass?.entities || {})) {
        if (!entry.device_id || entry.hidden) continue;
        if (!this._deviceEntityIndex.has(entry.device_id)) this._deviceEntityIndex.set(entry.device_id, []);
        this._deviceEntityIndex.get(entry.device_id).push(entry.entity_id);
      }
    }
    return this._deviceEntityIndex.get(deviceId) || [];
  }

  /** Everything holding `marker` lists: its placed entities, then the rest of its device. */
  _detailEntities(marker) {
    if (!marker.grouped) return [marker.entityId];
    const hidden = this._hiddenEntities();
    const ids = [...marker.entityIds];
    if (marker.deviceId) {
      for (const id of this._deviceEntities(marker.deviceId)) {
        if (!hidden.has(id) && !ids.includes(id)) ids.push(id);
      }
    }
    return ids;
  }

  _deviceName(marker) {
    const device = marker.deviceId ? this._hass?.devices?.[marker.deviceId] : null;
    return device ? device.name_by_user || device.name || "" : "";
  }

  /** The entity's name without the device's name in front, as Home Assistant shows it on the device page. */
  _entityName(entityId, deviceName = "") {
    const name = String(this._hass?.states[entityId]?.attributes.friendly_name || entityId);
    if (deviceName && name.length > deviceName.length + 1 && name.startsWith(`${deviceName} `)) {
      return name.slice(deviceName.length + 1);
    }
    return name;
  }

  _addRoomLabel(container, name) {
    const label = document.createElement("div");
    label.className = "room-label";
    label.innerHTML = `<ha-icon class="headset" icon="mdi:virtual-reality"></ha-icon><span>${escapeHtml(name)}</span>`;
    container.appendChild(label);
    this._roomLabels.set(name, label);
    return label;
  }

  /** Adds the marker of `group`, one of _markerGroups(). */
  _addMarker(container, group) {
    const element = document.createElement("button");
    element.className = "marker";

    const icon = document.createElement("ha-state-icon");
    const value = document.createElement("span");
    value.className = "value";
    // How many entities holding lists, so it's visible there is more than the main one.
    const count = document.createElement("span");
    count.className = "count";

    const bubble = document.createElement("div");
    bubble.className = "bubble";
    bubble.append(icon, count);
    element.append(bubble, value);
    container.appendChild(element);

    const marker = { ...group, element, icon, value, stateObj: undefined };
    marker.detailCount = this._detailEntities(marker).length;
    count.textContent = marker.detailCount > 1 ? String(marker.detailCount) : "";
    this._bindPress(marker);

    this._markers.push(marker);
    return marker;
  }

  /**
   * Click runs the main action, holding (or right click, or the context menu key)
   * lists the device's entities. Ungrouped markers only open their entity.
   */
  _bindPress(marker) {
    const element = marker.element;

    element.addEventListener("click", () => {
      // The click after a hold that opened the list
      if (this._held === marker) {
        this._held = null;
        return;
      }
      if (this._suppressClick) return;
      if (marker.grouped) this._runMainAction(marker);
      else this._moreInfo(marker.entityId);
    });

    if (!marker.grouped) return;

    let timer = null;
    let start = null;
    const cancel = () => {
      clearTimeout(timer);
      timer = null;
    };

    element.addEventListener("pointerdown", (event) => {
      // A touch hold may end without a click, don't let it swallow the next one.
      this._held = null;
      cancel();
      if (event.button !== 0) return;
      start = [event.clientX, event.clientY];
      timer = setTimeout(() => {
        timer = null;
        // Turning the 3D view started from the marker
        if (this._container?.classList.contains("dragging")) return;
        this._held = marker;
        this._openDetails(marker);
      }, HOLD_MS);
    });
    element.addEventListener("pointermove", (event) => {
      if (timer && Math.hypot(event.clientX - start[0], event.clientY - start[1]) > 8) cancel();
    });
    for (const type of ["pointerup", "pointercancel", "pointerleave"]) element.addEventListener(type, cancel);

    element.addEventListener("contextmenu", (event) => {
      event.preventDefault();
      event.stopPropagation();
      // A touch hold fires this as well, after the timer opened the list. A right
      // drag in the 3D view moves it.
      if (this._held === marker || this._suppressClick) return;
      this._openDetails(marker);
    });
  }

  /** Toggles, presses or plays the marker's main entity, opens it if it has no such action. */
  _runMainAction(marker) {
    const entityId = marker.entityId;
    const domain = domainOf(entityId);
    const service = MAIN_ACTIONS[domain];
    const stateObj = this._hass?.states[entityId];

    if (!service || isUnavailable(stateObj)) {
      this._moreInfo(entityId);
      return;
    }
    this._callAction(entityId, service);
  }

  _callAction(entityId, service) {
    this._hass.callService(domainOf(entityId), service, { entity_id: entityId });
    this.dispatchEvent(new CustomEvent("haptic", { bubbles: true, composed: true, detail: "light" }));
  }

  /**
   * Lists every entity of the marker's device over the plan, each with its control.
   * A marker with just one entity opens it instead.
   */
  _openDetails(marker) {
    const ids = this._detailEntities(marker);
    if (ids.length <= 1) {
      this._moreInfo(marker.entityId);
      return;
    }
    this._closeDetails(false);

    const content = this.shadowRoot.querySelector(".content");
    if (!content) return;

    const deviceName = this._deviceName(marker);
    const title = deviceName || this._entityName(marker.entityId);

    const backdrop = document.createElement("div");
    backdrop.className = "details-backdrop";
    backdrop.addEventListener("click", () => this._closeDetails());

    const panel = document.createElement("div");
    panel.className = "details";
    panel.setAttribute("role", "dialog");
    panel.setAttribute("aria-label", title);
    panel.innerHTML = `
      <div class="details-header">
        <ha-state-icon></ha-state-icon>
        <div class="details-title">
          <span class="name">${escapeHtml(title)}</span>
          ${marker.room ? `<span class="room">${escapeHtml(marker.room)}</span>` : ""}
        </div>
        <button class="close" title="Close" aria-label="Close"><ha-icon icon="mdi:close"></ha-icon></button>
      </div>
      <div class="details-list"></div>`;
    panel.querySelector(".close").addEventListener("click", () => this._closeDetails());
    panel.addEventListener("keydown", (event) => {
      if (event.key !== "Escape") return;
      event.stopPropagation();
      this._closeDetails();
    });

    // Controls first like on the device page, then settings and diagnostics.
    const registry = this._hass?.entities || {};
    const sections = [
      ["", ids.filter((id) => !registry[id]?.entity_category)],
      ["Configuration", ids.filter((id) => registry[id]?.entity_category === "config")],
      ["Diagnostic", ids.filter((id) => registry[id]?.entity_category === "diagnostic")],
    ];

    const list = panel.querySelector(".details-list");
    const rows = [];
    for (const [label, sectionIds] of sections) {
      if (sectionIds.length === 0) continue;
      if (label) {
        const heading = document.createElement("div");
        heading.className = "section";
        heading.textContent = label;
        list.appendChild(heading);
      }
      for (const id of sectionIds) rows.push(this._detailRow(list, id, deviceName));
    }

    content.append(backdrop, panel);
    this._details = { marker, panel, backdrop, rows, headerIcon: panel.querySelector(".details-header ha-state-icon") };
    this._updateDetails(true);
    (rows[0]?.main || panel.querySelector(".close")).focus();
  }

  /** One entity in the list: opens the entity, with a switch or button for its action. */
  _detailRow(list, entityId, deviceName) {
    const row = document.createElement("div");
    row.className = "row";

    const main = document.createElement("button");
    main.className = "row-main";
    main.innerHTML = `<ha-state-icon></ha-state-icon><span class="row-name"></span><span class="row-state"></span>`;
    main.querySelector(".row-name").textContent = this._entityName(entityId, deviceName);
    main.addEventListener("click", () => this._moreInfo(entityId));
    row.appendChild(main);

    const service = MAIN_ACTIONS[domainOf(entityId)];
    let action = null;
    if (service === "toggle") {
      action = document.createElement("button");
      action.className = "switch";
      action.setAttribute("role", "switch");
    } else if (service) {
      action = document.createElement("button");
      action.className = "action";
      action.innerHTML = `<ha-icon icon="${ACTION_ICONS[service]}"></ha-icon>`;
    }
    if (action) {
      action.addEventListener("click", () => this._callAction(entityId, service));
      row.appendChild(action);
    }

    list.appendChild(row);
    return { entityId, row, main, action, service, icon: main.querySelector("ha-state-icon"), state: main.querySelector(".row-state"), stateObj: undefined };
  }

  /** Applies the current states to the open list. */
  _updateDetails(force = false) {
    const details = this._details;
    const hass = this._hass;
    if (!details || !hass) return;

    const main = hass.states[details.marker.entityId];
    details.headerIcon.hass = hass;
    details.headerIcon.stateObj = main;

    for (const row of details.rows) {
      const stateObj = hass.states[row.entityId];
      if (!force && stateObj === row.stateObj) continue;
      row.stateObj = stateObj;

      const unavailable = isUnavailable(stateObj);
      const state = stateObj ? (hass.formatEntityState ? hass.formatEntityState(stateObj) : stateObj.state) : "not found";
      const name = this._entityName(row.entityId, this._deviceName(details.marker));
      row.icon.hass = hass;
      row.icon.stateObj = stateObj;
      if (!stateObj) row.icon.icon = "mdi:help-circle-outline";
      row.icon.style.color = markerColor(stateObj);
      row.state.textContent = state;
      row.row.classList.toggle("unavailable", unavailable);
      row.main.setAttribute("aria-label", `${name}: ${state}`);

      if (row.action) {
        row.action.disabled = unavailable;
        const label = row.service === "toggle" ? `Toggle ${name}` : `${name}: ${row.service.replace(/_/g, " ")}`;
        row.action.title = label;
        row.action.setAttribute("aria-label", label);
      }
      if (row.service === "toggle") {
        const on = !unavailable && ACTIVE_STATES.has(stateObj.state);
        row.action.setAttribute("aria-checked", String(on));
        row.action.style.setProperty("--switch-color", markerColor(stateObj));
      }
    }
  }

  _closeDetails(restoreFocus = true) {
    const details = this._details;
    if (!details) return;
    this._details = null;
    details.panel.remove();
    details.backdrop.remove();
    if (restoreFocus && details.marker.element.isConnected) details.marker.element.focus();
  }

  /** Applies the current states to the markers and room highlights, only where they changed. */
  _updateStates(force = false) {
    if (!this._hass || !this._container) return;
    const hass = this._hass;
    let changed = false;
    let layout = false;

    for (const marker of this._markers) {
      const stateObj = hass.states[marker.entityId];
      if (!force && stateObj === marker.stateObj) continue;
      marker.stateObj = stateObj;

      const color = markerColor(stateObj);
      const name = this._deviceName(marker) || stateObj?.attributes.friendly_name || marker.entityId;
      const state = stateObj
        ? hass.formatEntityState ? hass.formatEntityState(stateObj) : stateObj.state
        : "not found";
      const domain = marker.entityId.split(".")[0];
      const more = marker.grouped && marker.detailCount > 1 ? `\nHold for all ${marker.detailCount} entities` : "";

      marker.element.style.setProperty("--marker-color", color);
      marker.element.classList.toggle("active", !isUnavailable(stateObj) && ACTIVE_STATES.has(stateObj.state));
      marker.element.classList.toggle("unavailable", isUnavailable(stateObj));
      marker.element.title = `${name}: ${state}${more}`;
      marker.element.setAttribute("aria-label", `${name}: ${state}${more.replace("\n", ". ")}`);

      marker.icon.hass = hass;
      marker.icon.stateObj = stateObj;
      if (!stateObj) marker.icon.icon = "mdi:help-circle-outline";

      const glow = lightGlow(stateObj);
      marker.element.classList.toggle("lit", !!glow);
      if (glow) marker.element.style.setProperty("--glow-rgb", glow.rgb.join(", "));

      const value = stateObj && VALUE_DOMAINS.has(domain) && !isUnavailable(stateObj) ? state : "";
      if (!value !== !marker.value.textContent) layout = true;
      marker.value.textContent = value;
      changed = true;
    }
    this._markersChanged(layout, changed);
    this._updateDetails(force);
    this._updateReadings();

    const headsetRooms = this._headsetRooms();
    const key = JSON.stringify([...headsetRooms]);
    if (!force && key === this._headsetKey) return;
    this._headsetKey = key;

    for (const [room, label] of this._roomLabels) {
      label.classList.toggle("occupied", headsetRooms.has(room));
    }
    this._applyHeadsets(headsetRooms);
  }

  /**
   * Collects the temperatures and humidities of the entities placed in the plan,
   * hidden ones too, and redraws the map when they changed.
   */
  _updateReadings() {
    const plan = this._plan;
    if (!plan || !this._hass) return;
    const systemUnit = this._hass.config?.unit_system?.temperature;

    const readings = Object.fromEntries(Object.keys(OVERLAYS).map((kind) => [kind, []]));
    for (const entity of this._placements) {
      const stateObj = this._hass.states[entity.id];
      if (!stateObj || !Array.isArray(entity.position)) continue;
      const [x, , z] = entity.position;

      let room = plan.rooms.findIndex((r) => insidePolygon([x, z], r.polygon));
      if (room < 0) room = plan.rooms.findIndex((r) => r.name === entity.room);
      if (room < 0) continue;

      for (const kind of Object.keys(OVERLAYS)) {
        const value = sensorReading(stateObj, kind, systemUnit);
        if (value !== null) readings[kind].push({ room, x, z, value: Math.round(value * 10) / 10 });
      }
    }

    const key = JSON.stringify(readings);
    if (key === this._readingsKey) return;
    this._readingsKey = key;
    this._readings = readings;
    this._overlayLayers = new Map();
    this._renderOverlayBar();
    this._overlayChanged();
  }

  /** The map that is shown, null for none. */
  _activeOverlay() {
    return this._overlay && this._readings?.[this._overlay]?.length ? this._overlay : null;
  }

  /**
   * The map shown, as SVG in floor coordinates: rooms with one reading in its
   * color, rooms with more blended between them. Rooms without one are left out.
   */
  _overlaySvg() {
    const kind = this._activeOverlay();
    if (!kind) return "";
    if (this._overlayLayers.has(kind)) return this._overlayLayers.get(kind);

    const { stops } = OVERLAYS[kind];
    const id = `${kind}-${Math.random().toString(36).slice(2, 8)}`;
    const parts = this._plan.rooms.map((room, i) => {
      const readings = this._readings[kind].filter((r) => r.room === i);
      if (readings.length === 0) return "";
      const points = svgPoints(room.polygon);

      if (readings.length === 1) {
        return `<polygon points="${points}" fill="rgb(${scaleColor(stops, readings[0].value).join(",")})"></polygon>`;
      }
      const image = fieldImage(room.polygon, readings, stops);
      return `
        <clipPath id="clip-${id}-${i}"><polygon points="${points}"></polygon></clipPath>
        <image href="${image.href}" x="${image.x}" y="${image.y}" width="${image.width}" height="${image.height}"
          preserveAspectRatio="none" clip-path="url(#clip-${id}-${i})"></image>`;
    });

    const svg = parts.join("");
    this._overlayLayers.set(kind, svg);
    return svg;
  }

  /** The switches between the maps below the plan, with the legend of the shown one. */
  _renderOverlayBar() {
    const bar = this._overlayBar;
    if (!bar) return;

    const kinds = Object.keys(OVERLAYS).filter((kind) => this._readings?.[kind]?.length);
    bar.hidden = kinds.length === 0;
    if (bar.hidden) return;

    const active = this._activeOverlay();
    const fahrenheit = this._hass?.config?.unit_system?.temperature === "°F";
    const format = (kind, value) =>
      kind === "temperature"
        ? `${Math.round(fahrenheit ? (value * 9) / 5 + 32 : value)}${fahrenheit ? "°F" : "°C"}`
        : `${value}%`;

    let legend = "";
    if (active) {
      const { stops } = OVERLAYS[active];
      const min = stops[0][0];
      const max = stops[stops.length - 1][0];
      const gradient = stops
        .map(([value, rgb]) => `rgb(${rgb.join(",")}) ${(((value - min) / (max - min)) * 100).toFixed(1)}%`)
        .join(", ");
      legend = `
        <div class="legend">
          <span>${format(active, min)}</span>
          <div class="scale" style="background: linear-gradient(to right, ${gradient})"></div>
          <span>${format(active, max)}</span>
        </div>`;
    }

    bar.innerHTML = `
      ${kinds
        .map(
          (kind) => `
        <button class="chip${kind === active ? " active" : ""}" data-overlay="${kind}" aria-pressed="${kind === active}">
          <ha-icon icon="${OVERLAYS[kind].icon}"></ha-icon><span>${OVERLAYS[kind].label}</span>
        </button>`,
        )
        .join("")}
      ${legend}`;

    for (const button of bar.querySelectorAll("[data-overlay]")) {
      button.addEventListener("click", () => {
        // A second click on the shown map hides it.
        this._overlay = this._overlay === button.dataset.overlay ? null : button.dataset.overlay;
        this._renderOverlayBar();
        this._overlayChanged();
      });
    }
  }

  /** The map to show changed, implemented by the cards. */
  _overlayChanged() {}

  _moreInfo(entityId) {
    this.dispatchEvent(
      new CustomEvent("hass-more-info", { bubbles: true, composed: true, detail: { entityId } }),
    );
  }
}

/** The floor plan seen from above. */
class FloorPlanCard extends FloorPlanCardBase {
  _renderPlan(container, plan) {
    const heading = Number(plan.heading) || 0;
    const angle = this._config.north_up ? heading : Number(this._config.rotation) || 0;

    const rooms = plan.rooms.map((room) => ({
      name: room.name,
      points: room.polygon.map((p) => rotate(p, angle)),
    }));

    const doors = (plan.doors || []).flatMap((door) =>
      [door.room1, door.room2]
        .filter((side) => Array.isArray(side) && side.length === 2)
        .map((side) => side.map((p) => rotate([p[0], p[2]], angle))),
    );

    const entities = this._markerGroups().map((group) => ({
      group,
      point: rotate([group.position[0], group.position[2]], angle),
    }));

    // Bounds of everything drawn
    const all = [...rooms.flatMap((r) => r.points), ...entities.map((e) => e.point)];
    const minX = Math.min(...all.map((p) => p[0])) - PADDING;
    const minY = Math.min(...all.map((p) => p[1])) - PADDING;
    const width = Math.max(...all.map((p) => p[0])) + PADDING - minX;
    const height = Math.max(...all.map((p) => p[1])) + PADDING - minY;

    const place = (element, p) => {
      element.style.left = `${(((p[0] - minX) / width) * 100).toFixed(3)}%`;
      element.style.top = `${(((p[1] - minY) / height) * 100).toFixed(3)}%`;
    };

    container.style.aspectRatio = `${width} / ${height}`;

    // Bearing of screen-up is heading - angle, so north points angle - heading clockwise from up.
    const north = angle - heading;

    container.innerHTML = `
      <svg viewBox="${minX} ${minY} ${width} ${height}" preserveAspectRatio="xMidYMid meet" aria-hidden="true">
        ${rooms
          .map((room) => `<polygon class="room" data-room="${escapeHtml(room.name)}" points="${svgPoints(room.points)}"></polygon>`)
          .join("")}
        <g class="heat" transform="rotate(${angle})"></g>
        ${rooms.map((room) => `<polygon class="outline" points="${svgPoints(room.points)}"></polygon>`).join("")}
        ${doors
          .map(([a, b]) => `<line class="door" x1="${a[0]}" y1="${a[1]}" x2="${b[0]}" y2="${b[1]}"></line>`)
          .join("")}
        <g class="zones" transform="rotate(${angle})"></g>
        <g class="debug" transform="rotate(${angle})"></g>
        <g class="tracked" transform="rotate(${angle})"></g>
      </svg>
      <svg class="leaders" aria-hidden="true"></svg>
      ${this._config.show_compass !== false ? compassHtml(north) : ""}`;
    this._leaders = container.querySelector(".leaders");
    this._trackedLayer = container.querySelector(".tracked");
    this._zonesLayer = container.querySelector(".zones");
    this._debugLayer = container.querySelector(".debug");
    this._trackedView = { angle, minX, minY, width, height };

    if (this._config.show_room_names !== false) {
      const markerPoints = entities.map((e) => e.point);
      for (const room of rooms) {
        place(this._addRoomLabel(container, room.name), labelPosition(room.points, markerPoints));
      }
    }

    this._layout = {
      box: { minX, minY, width, height },
      placed: entities.map((entity) => ({ marker: this._addMarker(container, entity.group), point: entity.point })),
    };
    this._spreadMarkers(this._layout.placed, this._layout.box);
  }

  _resized() {
    if (this._layout) this._spreadMarkers(this._layout.placed, this._layout.box);
  }

  _markersChanged(layout, _changed) {
    if (layout) this._resized();
  }

  _overlayChanged() {
    const layer = this._container?.querySelector(".heat");
    if (layer) layer.innerHTML = this._overlaySvg();
  }

  _zonesChanged() {
    const layer = this._zonesLayer;
    if (!layer || !this._container?.contains(layer)) return;
    const { angle, width, height } = this._trackedView;
    layer.innerHTML = zonesSvg(this._shownZones(), this._zonePresence, angle, Math.max(width, height) / 45);
  }

  /**
   * A dot per tracked device with a circle as wide as the position is unsure, drawn
   * in floor coordinates in the rotated layer. The elements are kept, so CSS moves
   * them smoothly to each new position.
   */
  _trackedChanged() {
    const layer = this._trackedLayer;
    if (!layer || !this._container?.contains(layer)) return;

    const targets = this._trackedTargets();
    const devices = new Map([...layer.children].map((g) => [g.dataset.target, g]));

    for (const target of targets) {
      let device = devices.get(target.id);
      devices.delete(target.id);
      if (!device) {
        device = document.createElementNS("http://www.w3.org/2000/svg", "g");
        device.classList.add("tracked-device");
        device.dataset.target = target.id;
        device.innerHTML = `<circle class="tracked-area" r="1"></circle><circle class="tracked-dot" r="0.16"></circle>`;
        layer.appendChild(device);
      }
      device.style.setProperty("--tracked-color", target.color);
      // In SVG, CSS lengths in px are user units: meters here.
      device.style.transform = `translate(${target.x.toFixed(3)}px, ${target.z.toFixed(3)}px)`;
      device.querySelector(".tracked-area").style.transform = `scale(${target.radius.toFixed(3)})`;
    }
    for (const device of devices.values()) device.remove();

    this._syncTrackedLabels(targets);
    const { angle, minX, minY, width, height } = this._trackedView;
    for (const target of targets) {
      const [x, y] = rotate([target.x, target.z], angle);
      const label = this._trackedLabels.get(target.id);
      label.style.left = `${(((x - minX) / width) * 100).toFixed(3)}%`;
      label.style.top = `${(((y - minY) / height) * 100).toFixed(3)}%`;
    }
  }

  /** The debug view on the plan, see debugSvg. */
  _drawDebug() {
    const layer = this._debugLayer;
    if (!layer || !this._container?.contains(layer)) return;
    const data = this._config.debug ? this._debugData : null;
    layer.innerHTML = data && !data.error ? debugSvg(data, this._plan?.rooms || [], this._trackedView.angle) : "";
  }

  _applyHeadsets(rooms) {
    for (const polygon of this._container.querySelectorAll("polygon.room")) {
      polygon.classList.toggle("occupied", rooms.has(polygon.dataset.room));
    }
  }
}

const compassHtml = (degrees) =>
  `<div class="compass" title="North" style="transform: rotate(${degrees}deg)"><ha-icon icon="mdi:navigation"></ha-icon><span>N</span></div>`;

/**
 * Splits the wall from `a` to `b` around its door openings into quads
 * [t0, t1, y0, y1]: t along the wall from 0 to 1, y the height.
 */
const wallPieces = (a, b, height, openings) => {
  const pieces = [];
  let cursor = 0;

  for (const o of [...openings].sort((p, q) => p.t0 - q.t0)) {
    if (o.t0 > cursor) pieces.push([cursor, o.t0, 0, height]);
    const t0 = Math.max(o.t0, cursor);
    if (o.t1 > t0) {
      if (o.bottom > 0.02) pieces.push([t0, o.t1, 0, o.bottom]);
      if (o.top < height - 0.02) pieces.push([t0, o.t1, o.top, height]);
    }
    cursor = Math.max(cursor, o.t1);
  }
  if (cursor < 1) pieces.push([cursor, 1, 0, height]);

  return pieces.map(([t0, t1, y0, y1]) => {
    const p0 = [a[0] + (b[0] - a[0]) * t0, a[1] + (b[1] - a[1]) * t0];
    const p1 = [a[0] + (b[0] - a[0]) * t1, a[1] + (b[1] - a[1]) * t1];
    return [[p0[0], y0, p0[1]], [p1[0], y0, p1[1]], [p1[0], y1, p1[1]], [p0[0], y1, p0[1]]];
  });
};

/** Door openings of a room's wall from `a` to `b`, see wallPieces. */
const wallOpenings = (room, a, b, doors) => {
  const length = Math.hypot(b[0] - a[0], b[1] - a[1]);
  if (length < 1e-6) return [];

  const openings = [];
  for (const door of doors) {
    (door.rooms || []).forEach((name, side) => {
      const points = side === 0 ? door.room1 : door.room2;
      if (name !== room.name || !Array.isArray(points) || points.length !== 2) return;

      const floor = points.map((p) => [p[0], p[2]]);
      // The corners are placed on the wall, allow for the hand tracking being off a bit.
      if (floor.some((p) => distanceToSegment(p, a, b) > 0.3)) return;

      const ts = floor.map((p) => clamp(((p[0] - a[0]) * (b[0] - a[0]) + (p[1] - a[1]) * (b[1] - a[1])) / (length * length), 0, 1));
      let bottom = Math.max(0, Math.min(points[0][1], points[1][1]));
      let top = Math.min(room.height, Math.max(points[0][1], points[1][1]));
      // Both corners on the floor: an opening of regular door height.
      if (top - bottom < 0.1) {
        bottom = 0;
        top = Math.min(room.height, 2.0);
      }
      if (Math.abs(ts[1] - ts[0]) * length < 0.05) return;

      openings.push({ t0: Math.min(...ts), t1: Math.max(...ts), bottom, top });
    });
  }
  return openings;
};

/**
 * Orthographic camera around `center`: turned by `yaw` around Y (clockwise on
 * screen, like the 2D card), then tilted to look down by `pitch`. Returns
 * [screen x, screen y, depth], larger depth is nearer.
 */
const makeProjection = ([ox, oy, oz], yaw, pitch) => {
  const cy = Math.cos(yaw * DEG);
  const sy = Math.sin(yaw * DEG);
  const cp = Math.cos(pitch * DEG);
  const sp = Math.sin(pitch * DEG);

  return ([x, y, z]) => {
    const px = x - ox;
    const py = y - oy;
    const pz = z - oz;
    const x1 = px * cy - pz * sy;
    const z1 = px * sy + pz * cy;
    return [x1, z1 * sp - py * cp, z1 * cp + py * sp];
  };
};

// How far the 3D view zooms in.
const MAX_ZOOM = 8;

/** The color stops of a light's glow, [offset, opacity] scaled by `strength`. */
const glowStops = (color, strength, stops) =>
  stops
    .map(([offset, opacity]) => `<stop offset="${offset}" stop-color="${color}" stop-opacity="${(opacity * strength).toFixed(3)}"></stop>`)
    .join("");

/** The floor plan as a dollhouse that can be turned around and zoomed into. */
class FloorPlan3DCard extends FloorPlanCardBase {
  getCardSize() {
    return 7;
  }

  _renderPlan(container, plan) {
    const heading = Number(plan.heading) || 0;
    const doors = plan.doors || [];

    const rooms = plan.rooms.map((room) => ({
      name: room.name,
      height: Math.max(0.1, Number(room.height) || 2.5),
      points: room.polygon,
    }));

    // Wall quads with their outward normal, which decides shading and see-through.
    const walls = [];
    rooms.forEach((room, roomIndex) => {
      const ccw = signedArea(room.points) > 0;
      room.points.forEach((a, i) => {
        const b = room.points[(i + 1) % room.points.length];
        const length = Math.hypot(b[0] - a[0], b[1] - a[1]);
        if (length < 1e-6) return;

        const dx = (b[0] - a[0]) / length;
        const dz = (b[1] - a[1]) / length;
        const normal = ccw ? [dz, -dx] : [-dz, dx];

        for (const corners of wallPieces(a, b, room.height, wallOpenings(room, a, b, doors))) {
          walls.push({ corners, normal, room: roomIndex });
        }
      });
    });

    const entities = this._markerGroups();
    // Every light shown lights up its room, also the ones on a device's marker.
    this._lightPlacements = this._visiblePlacements().filter((p) => domainOf(p.id) === "light");

    // The view turns around the middle of the plan.
    const floor = [...rooms.flatMap((r) => r.points), ...entities.map((e) => [e.position[0], e.position[2]])];
    const xs = floor.map((p) => p[0]);
    const zs = floor.map((p) => p[1]);
    const maxHeight = Math.max(...rooms.map((r) => r.height), ...entities.map((e) => e.position[1]));
    const center = [(Math.min(...xs) + Math.max(...xs)) / 2, maxHeight / 2, (Math.min(...zs) + Math.max(...zs)) / 2];
    // How far the view can move from the middle when zoomed all the way in.
    const reach = [(Math.max(...xs) - Math.min(...xs)) / 2, (Math.max(...zs) - Math.min(...zs)) / 2];
    // What has to fit into the view: the room corners at floor and ceiling, and the entities.
    const fitPoints = [
      ...rooms.flatMap((r) => r.points.flatMap(([x, z]) => [[x, 0, z], [x, r.height, z]])),
      ...entities.map((e) => e.position),
    ];
    const extent = Math.max(...floor.map((p) => Math.hypot(p[0] - center[0], p[1] - center[2])));

    this._geometry = { rooms, walls, entities, center, reach, fitPoints, extent, heading, fits: new Map() };

    const aspect = clamp(Number(this._config.aspect_ratio) || 4 / 3, 0.5, 3);
    this._aspect = aspect;
    this._initialView = {
      // Turned a bit by default: straight on, the walls facing the viewer are just lines.
      yaw: this._config.north_up ? heading : Number(this._config.rotation ?? 30) || 0,
      pitch: clamp(Number(this._config.pitch ?? 55), 15, 90),
      zoom: 1,
      target: [center[0], center[2]],
    };
    this._view = this._view && this._viewKept ? { ...this._initialView, ...this._view } : { ...this._initialView };
    this._viewKept = true;
    this._occupied = new Set();
    this._lightsKey = null;

    container.classList.add("stage");
    container.tabIndex = 0;
    container.setAttribute("role", "application");
    container.setAttribute(
      "aria-label",
      "3D floor plan. Drag or use the arrow keys to turn it, scroll, pinch or use plus and minus to zoom, " +
        "drag with the right mouse button or shift held to move it, Home to reset.",
    );
    container.style.aspectRatio = `${aspect}`;
    container.innerHTML = `
      <svg class="scene" preserveAspectRatio="xMidYMid meet" aria-hidden="true">
        <g class="floors"></g><g class="heat"></g><g class="above"></g>
      </svg>
      <svg class="leaders" aria-hidden="true"></svg>
      ${this._config.show_compass !== false ? compassHtml(0) : ""}
      <button class="reset" title="Reset view" aria-label="Reset view"><ha-icon icon="mdi:restore"></ha-icon></button>`;

    this._svg = container.querySelector(".scene");
    this._floorsLayer = container.querySelector(".floors");
    this._heatLayer = container.querySelector(".heat");
    this._aboveLayer = container.querySelector(".above");
    this._leaders = container.querySelector(".leaders");
    this._compass = container.querySelector(".compass");
    this._reset = container.querySelector(".reset");
    this._reset.addEventListener("click", () => this._setView({ ...this._initialView }));

    if (this._config.show_room_names !== false) {
      for (const room of rooms) this._addRoomLabel(container, room.name);
    }

    for (const entity of entities) this._addMarker(container, entity);

    this._listen(container);
    this._draw();
  }

  _listen(container) {
    const pointers = new Map(); // pointer id -> {x, y}, of the pointers pressed on the card
    let drag = null;

    const capture = (id) => {
      try {
        // Keeps the drag going when the pointer leaves the card
        container.setPointerCapture(id);
      } catch {
        // The pointer is already gone, the drag still works while over the card
      }
    };

    const begin = (id, x, y, mode, moved = false) => {
      drag = {
        mode, // "turn", "pan" or "pinch"
        id,
        x,
        y,
        view: { ...this._view },
        box: this._box(this._view),
        rect: container.getBoundingClientRect(),
        moved,
        turn: mode === "turn" ? this._turnDirection(container, y) : 1,
      };
    };

    container.addEventListener("pointerdown", (event) => {
      if (event.button > 2 || event.target.closest(".reset")) return;
      // The middle button would start the browser's autoscroll.
      if (event.button === 1) event.preventDefault();
      pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });

      if (pointers.size === 2) {
        // Two fingers: pinch to zoom, move both to pan.
        const [a, b] = [...pointers.values()];
        begin(event.pointerId, 0, 0, "pinch", true);
        drag.mid = [(a.x + b.x) / 2, (a.y + b.y) / 2];
        drag.distance = Math.max(1, Math.hypot(a.x - b.x, a.y - b.y));
        for (const id of pointers.keys()) capture(id);
        container.classList.add("dragging");
      } else if (pointers.size === 1) {
        const pan = event.button !== 0 || event.shiftKey || event.ctrlKey;
        begin(event.pointerId, event.clientX, event.clientY, pan ? "pan" : "turn");
        this._suppressClick = false;
      }
    });

    container.addEventListener("pointermove", (event) => {
      const pointer = pointers.get(event.pointerId);
      if (!pointer || !drag) return;
      pointer.x = event.clientX;
      pointer.y = event.clientY;

      if (drag.mode === "pinch") {
        this._pinch(drag, [...pointers.values()]);
        return;
      }
      if (event.pointerId !== drag.id) return;

      const dx = event.clientX - drag.x;
      const dy = event.clientY - drag.y;

      if (!drag.moved && Math.hypot(dx, dy) < 4) return;
      if (!drag.moved) {
        drag.moved = true;
        capture(event.pointerId);
        container.classList.add("dragging");
      }

      if (drag.mode === "pan") {
        // The plan follows the pointer.
        const scale = drag.box.width / drag.rect.width;
        this._setView({ ...drag.view, target: this._moveTarget(drag.view, -dx * scale, -dy * scale) });
      } else {
        this._setView({
          ...drag.view,
          yaw: drag.view.yaw + dx * 0.5 * drag.turn,
          pitch: clamp(drag.view.pitch + dy * 0.4, 15, 90),
        });
      }
    });

    const end = (event) => {
      if (!pointers.delete(event.pointerId) || !drag) return;
      if (drag.mode !== "pinch" && event.pointerId !== drag.id) return;

      // A drag that ends on a marker isn't a click on it. The click follows in the
      // same task, after that keyboard activation works again.
      if (drag.moved) {
        this._suppressClick = true;
        setTimeout(() => (this._suppressClick = false), 0);
      }

      // One finger of a pinch lifted: the other one turns the plan from here on.
      const [rest] = pointers.entries();
      if (drag.mode === "pinch" && rest) {
        begin(rest[0], rest[1].x, rest[1].y, "turn", true);
        return;
      }
      container.classList.remove("dragging");
      drag = null;
    };
    container.addEventListener("pointerup", end);
    container.addEventListener("pointercancel", end);
    container.addEventListener("contextmenu", (event) => event.preventDefault());

    container.addEventListener("dblclick", (event) => {
      if (!event.target.closest(".marker, .reset")) this._setView({ ...this._initialView });
    });

    container.addEventListener(
      "wheel",
      (event) => {
        const pixels = event.deltaY * (event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? 400 : 1);
        // A trackpad pinch arrives as a wheel event with ctrl held and small deltas.
        const factor = Math.exp(-pixels * (event.ctrlKey ? 0.01 : 0.002));
        // Zoomed all the way out, scrolling down scrolls the page.
        if (factor < 1 && this._view.zoom <= 1) return;
        event.preventDefault();
        this._zoomAt(factor, event.clientX, event.clientY);
      },
      { passive: false },
    );

    container.addEventListener("keydown", (event) => {
      const view = this._view;
      const { yaw, pitch } = view;
      const zoom = { "+": 1.25, "=": 1.25, "-": 0.8, _: 0.8 }[event.key];
      if (zoom) {
        event.preventDefault();
        this._zoomAt(zoom);
        return;
      }

      const views = {
        ArrowLeft: { ...view, yaw: yaw - 15 },
        ArrowRight: { ...view, yaw: yaw + 15 },
        ArrowUp: { ...view, pitch: clamp(pitch + 10, 15, 90) },
        ArrowDown: { ...view, pitch: clamp(pitch - 10, 15, 90) },
        Home: { ...this._initialView },
      };
      if (!views[event.key]) return;
      event.preventDefault();
      this._setView(views[event.key]);
    });
  }

  /** Zooms by `factor`, keeping the point under the pointer where it is. */
  _zoomAt(factor, clientX, clientY) {
    const view = this._view;
    const zoom = clamp(view.zoom * factor, 1, MAX_ZOOM);
    if (Math.abs(zoom - view.zoom) < 1e-4) return;

    let offset = [0, 0];
    const rect = this._container?.getBoundingClientRect();
    if (clientX !== undefined && rect && rect.width > 0) {
      const box = this._box(view);
      const k = 1 - view.zoom / zoom;
      offset = [
        (box.minX + ((clientX - rect.left) / rect.width) * box.width) * k,
        (box.minY + ((clientY - rect.top) / rect.height) * box.height) * k,
      ];
    }
    this._setView({ ...view, zoom, target: this._moveTarget({ ...view, zoom }, ...offset) });
  }

  /** Two fingers: zoom by their spread around their midpoint, which also pans. */
  _pinch(drag, [a, b]) {
    if (!b) return;
    const view = drag.view;
    const zoom = clamp((view.zoom * Math.hypot(a.x - b.x, a.y - b.y)) / drag.distance, 1, MAX_ZOOM);
    const k = 1 - view.zoom / zoom;
    const mid = [(a.x + b.x) / 2, (a.y + b.y) / 2];
    const scale = drag.box.width / drag.rect.width;

    // Panned with the midpoint, then zoomed around where the midpoint is now.
    const dx = -(mid[0] - drag.mid[0]) * scale + (drag.box.minX + (mid[0] - drag.rect.left) * scale) * k;
    const dy = -(mid[1] - drag.mid[1]) * scale + (drag.box.minY + (mid[1] - drag.rect.top) * scale) * k;
    this._setView({ ...view, zoom, target: this._moveTarget({ ...view, zoom }, dx, dy) });
  }

  /**
   * The target of `view` moved so the plan moves by (-dx, -dy) on screen, in view
   * units. Kept so the plan doesn't leave the view: the less zoomed, the less it moves.
   */
  _moveTarget(view, dx, dy) {
    const cy = Math.cos(view.yaw * DEG);
    const sy = Math.sin(view.yaw * DEG);
    // Screen x runs along the floor, screen y along the floor shortened by the tilt.
    const depth = dy / Math.max(Math.sin(view.pitch * DEG), 0.2);
    return this._clampTarget([view.target[0] + dx * cy + depth * sy, view.target[1] - dx * sy + depth * cy], view.zoom);
  }

  _clampTarget(target, zoom) {
    const { center, reach } = this._geometry;
    const free = 1 - 1 / zoom;
    return [
      clamp(target[0], center[0] - reach[0] * free, center[0] + reach[0] * free),
      clamp(target[1], center[2] - reach[1] * free, center[2] + reach[1] * free),
    ];
  }

  /**
   * Which way a horizontal drag turns the plan, so the part that was grabbed follows
   * the pointer like on a turntable: increasing the yaw turns the plan clockwise,
   * which moves its far half (above the middle of the floor) right and its near half
   * left. Grabbed below the middle of the floor the turn is reversed.
   */
  _turnDirection(container, clientY) {
    if (!this._geometry) return 1;
    const box = this._box(this._view);

    // The middle of the floor: the view's target on the floor, on screen.
    const floorY = this._geometry.center[1] * Math.cos(this._view.pitch * DEG);
    const rect = container.getBoundingClientRect();
    const screenY = rect.top + ((floorY - box.minY) / box.height) * rect.height;

    return clientY > screenY ? -1 : 1;
  }

  _setView(view) {
    this._view = view;
    this._scheduleDraw();
  }

  _scheduleDraw() {
    if (this._frame) return;
    this._frame = requestAnimationFrame(() => {
      this._frame = null;
      this._draw();
    });
  }

  _teardown() {
    if (this._frame) cancelAnimationFrame(this._frame);
    this._frame = null;
  }

  _resized() {
    this._scheduleDraw();
  }

  /** The map is kept in its own layer, drawing only moves it. */
  _overlayChanged() {
    if (this._heatLayer) this._heatLayer.innerHTML = this._overlaySvg();
  }

  /** Redrawn when a light changes, as it lights up its room. */
  _markersChanged(layout, _changed) {
    const states = this._hass?.states || {};
    const key = JSON.stringify((this._lightPlacements || []).map((p) => lightGlow(states[p.id])));
    if (!layout && key === this._lightsKey) return;
    this._lightsKey = key;
    this._scheduleDraw();
  }

  setConfig(config) {
    // A changed configuration starts from its own view again.
    this._viewKept = false;
    super.setConfig(config);
  }

  _applyHeadsets(rooms) {
    this._occupied = rooms;
    this._draw();
  }

  _zonesChanged() {
    this._scheduleDraw();
  }

  /** The tracked devices are drawn with the rest of the view, see _draw. */
  _trackedChanged() {
    if (!this._svg || !this._container?.contains(this._svg)) return;
    this._syncTrackedLabels(this._trackedTargets());
    this._scheduleDraw();
  }

  /**
   * Half the width and height the plan needs at `pitch`, whichever way it is turned.
   * Sampled every 10 degrees of yaw, the last digit of the pitch is cached.
   */
  _fit(pitch) {
    const g = this._geometry;
    const key = Math.round(pitch);
    if (g.fits.has(key)) return g.fits.get(key);

    let halfWidth = 0;
    let halfHeight = 0;
    for (let yaw = 0; yaw < 360; yaw += 10) {
      const project = makeProjection(g.center, yaw, key);
      for (const point of g.fitPoints) {
        const [x, y] = project(point);
        halfWidth = Math.max(halfWidth, Math.abs(x));
        halfHeight = Math.max(halfHeight, Math.abs(y));
      }
    }
    // Between the samples the plan can reach a little further.
    const fit = [Math.min(halfWidth * 1.02, g.extent), halfHeight * 1.02];
    g.fits.set(key, fit);
    return fit;
  }

  /** The viewBox of `view`, centered on its target. Big enough for the plan at every yaw, so turning doesn't zoom. */
  _box({ pitch, zoom }) {
    const [halfWidth, halfHeight] = this._fit(pitch);
    let width = 2 * (halfWidth + PADDING);
    let height = 2 * (halfHeight + PADDING);
    if (width / height < this._aspect) width = height * this._aspect;
    else height = width / this._aspect;
    width /= zoom;
    height /= zoom;
    return { minX: -width / 2, minY: -height / 2, width, height };
  }

  _draw() {
    const g = this._geometry;
    if (!g || !this._svg) return;

    const { yaw, pitch, zoom } = this._view;
    const target = this._clampTarget(this._view.target, zoom);
    const cy = Math.cos(yaw * DEG);
    const sy = Math.sin(yaw * DEG);
    const sp = Math.sin(pitch * DEG);

    const project = makeProjection([target[0], g.center[1], target[1]], yaw, pitch);
    const box = this._box(this._view);
    const { minX, minY, width, height } = box;

    const f = (n) => n.toFixed(4);
    const parts = [];

    // Lights that are on light up the floor and walls of their room, fading with distance.
    const lights =
      this._config.show_lighting === false
        ? []
        : (this._lightPlacements || []).flatMap((placement) => {
            const glow = lightGlow(this._hass?.states[placement.id]);
            if (!glow) return [];
            const [x, y, z] = placement.position;
            return [{
              glow,
              room: g.rooms.findIndex((room) => insidePolygon([x, z], room.points)),
              top: project([x, y, z]),
              foot: project([x, 0, z]),
              radius: (1.6 + 0.35 * Math.max(0, y)) * (0.55 + 0.45 * glow.strength),
            }];
          });

    const defs = [
      // Walls darken towards the floor.
      `<linearGradient id="occlusion" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0.5" stop-color="#000" stop-opacity="0"></stop>
        <stop offset="1" stop-color="#000" stop-opacity="0.18"></stop>
      </linearGradient>`,
    ];
    lights.forEach(({ glow, top, foot, radius }, i) => {
      const color = `rgb(${glow.rgb.join(",")})`;
      const [fx, fy] = foot;
      // A circle on the floor is an ellipse on screen, flattened by the tilt.
      defs.push(
        `<radialGradient id="glow-floor-${i}" gradientUnits="userSpaceOnUse" cx="${f(fx)}" cy="${f(fy)}" r="${f(radius)}"
          gradientTransform="translate(${f(fx)} ${f(fy)}) scale(1 ${f(sp)}) translate(${f(-fx)} ${f(-fy)})">
          ${glowStops(color, glow.strength, [[0, 0.65], [0.3, 0.35], [0.65, 0.1], [1, 0]])}
        </radialGradient>`,
        `<radialGradient id="glow-wall-${i}" gradientUnits="userSpaceOnUse" cx="${f(top[0])}" cy="${f(top[1])}" r="${f(radius)}">
          ${glowStops(color, glow.strength, [[0, 0.5], [0.45, 0.2], [1, 0]])}
        </radialGradient>`,
      );
    });
    parts.push(`<defs>${defs.join("")}</defs>`);

    const floors = g.rooms.map((room) => room.points.map(([x, z]) => project([x, 0, z])));
    g.rooms.forEach((room, i) => {
      const occupied = this._occupied.has(room.name) ? " occupied" : "";
      parts.push(`<polygon class="floor${occupied}" points="${svgPoints(floors[i])}"></polygon>`);
    });
    // Zones lie on the floor, their names upright on screen.
    for (const zone of this._shownZones()) {
      if (!Array.isArray(zone.polygon) || zone.polygon.length < 3) continue;
      const [cx, cz] = centroid(zone.polygon);
      const [lx, ly] = project([cx, 0, cz]);
      const occupied = this._zonePresence?.[zone.id]?.occupied ? " occupied" : "";
      parts.push(
        `<g class="zone${occupied}"><polygon points="${svgPoints(zone.polygon.map(([x, z]) => project([x, 0.01, z])))}"></polygon>
          <text x="${f(lx)}" y="${f(ly)}" style="font-size: ${f(width / 45)}px">${escapeHtml(zone.name)}</text></g>`,
      );
    }
    this._floorsLayer.innerHTML = parts.join("");
    parts.length = 0;

    // The floor seen through the orthographic camera is an affine map of floor [x, z],
    // see makeProjection: the map is drawn in floor coordinates and transformed.
    const [ox, oy, oz] = [target[0], g.center[1], target[1]];
    const cp = Math.cos(pitch * DEG);
    this._heatLayer.setAttribute(
      "transform",
      `matrix(${[cy, sy * sp, -sy, cy * sp, -ox * cy + oz * sy, (-ox * sy - oz * cy) * sp + oy * cp].map(f).join(" ")})`,
    );

    // On the floor of the light's room, so it doesn't shine through the walls.
    lights.forEach((light, i) => {
      if (light.room >= 0) {
        parts.push(`<polygon class="glow" fill="url(#glow-floor-${i})" points="${svgPoints(floors[light.room])}"></polygon>`);
      } else {
        parts.push(
          `<ellipse class="glow" fill="url(#glow-floor-${i})" cx="${f(light.foot[0])}" cy="${f(light.foot[1])}" rx="${f(light.radius)}" ry="${f(light.radius * sp)}"></ellipse>`,
        );
      }
    });

    const walls = g.walls.map((wall) => {
      const points = wall.corners.map(project);
      const depth = points.reduce((sum, p) => sum + p[2], 0) / points.length;
      // The normal turned into the view: +z faces the viewer, x tells the side it faces.
      const [nx, nz] = wall.normal;
      const facing = nx * sy + nz * cy;
      const side = nx * cy - nz * sy;
      return { points, depth, room: wall.room, near: facing > 0.05, shade: Math.round(16 + 8 * side) };
    });
    walls.sort((a, b) => a.depth - b.depth);

    for (const wall of walls) {
      const points = svgPoints(wall.points);
      parts.push(`<polygon class="wall${wall.near ? " near" : ""}" style="--shade: ${wall.shade}%" points="${points}"></polygon>`);
      // Walls facing the viewer are see-through, only the inside of the far walls is lit.
      if (wall.near) continue;
      parts.push(`<polygon class="glow" fill="url(#occlusion)" points="${points}"></polygon>`);
      lights.forEach((light, i) => {
        if (light.room === wall.room) parts.push(`<polygon class="glow" fill="url(#glow-wall-${i})" points="${points}"></polygon>`);
      });
    }

    // Stems show how high an entity hangs above the floor.
    const placed = this._markers.map((marker) => {
      const [x, y, z] = marker.position;
      const top = project([x, y, z]);
      const foot = project([x, 0, z]);
      parts.push(
        `<line class="stem" x1="${foot[0]}" y1="${foot[1]}" x2="${top[0]}" y2="${top[1]}"></line>`,
        `<circle class="foot" cx="${foot[0]}" cy="${foot[1]}" r="${(width / 200).toFixed(4)}"></circle>`,
      );
      return { marker, point: top };
    });

    // Tracked devices: how unsure the position is on the floor, a dot at carrying height.
    const tracked = this._trackedTargets().map((target) => {
      const foot = project([target.x, 0, target.z]);
      const top = project([target.x, TRACKED_HEIGHT, target.z]);
      const style = `style="--tracked-color: ${target.color}"`;
      parts.push(
        `<ellipse class="tracked-area" ${style} cx="${f(foot[0])}" cy="${f(foot[1])}" rx="${f(target.radius)}" ry="${f(target.radius * sp)}"></ellipse>`,
        `<line class="tracked-stem" ${style} x1="${f(foot[0])}" y1="${f(foot[1])}" x2="${f(top[0])}" y2="${f(top[1])}"></line>`,
        `<circle class="tracked-dot" ${style} cx="${f(top[0])}" cy="${f(top[1])}" r="${f(width / 110)}"></circle>`,
      );
      return { target, top };
    });

    this._svg.setAttribute("viewBox", `${minX} ${minY} ${width} ${height}`);
    this._aboveLayer.innerHTML = parts.join("");

    for (const { target, top } of tracked) {
      const label = this._trackedLabels.get(target.id);
      if (!label) continue;
      label.style.left = `${(((top[0] - minX) / width) * 100).toFixed(3)}%`;
      label.style.top = `${(((top[1] - minY) / height) * 100).toFixed(3)}%`;
    }
    this._container.classList.toggle("zoomed", zoom > 1.001);

    // Nearer markers on top of further ones.
    const depths = placed.map((p) => p.point[2]).sort((a, b) => a - b);
    for (const { marker, point } of placed) {
      marker.element.style.zIndex = String(2 + depths.indexOf(point[2]));
    }
    const spread = this._spreadMarkers(placed, box);

    // On the room's floor where no marker hangs in front of it, in this view.
    if (this._roomLabels.size > 0) {
      g.rooms.forEach((room, i) => {
        const label = this._roomLabels.get(room.name);
        if (!label) return;
        const p = labelPosition(floors[i], spread);
        label.style.left = `${(((p[0] - minX) / width) * 100).toFixed(3)}%`;
        label.style.top = `${(((p[1] - minY) / height) * 100).toFixed(3)}%`;
      });
    }

    if (this._compass) {
      this._compass.style.transform = `rotate(${yaw - g.heading}deg)`;
    }

    const initial = this._initialView;
    const changed = Math.abs(yaw - initial.yaw) > 0.5 || Math.abs(pitch - initial.pitch) > 0.5 || zoom > 1.001;
    this._reset.classList.toggle("shown", changed);
  }
}

FloorPlanCard.styles = `
  .room {
    fill: var(--secondary-background-color, #f5f5f5);
    transition: fill 0.3s;
  }
  /* The walls, over the temperature or humidity map */
  .outline {
    fill: none;
    stroke: var(--primary-text-color);
    stroke-width: 2.5px;
    stroke-linejoin: round;
    vector-effect: non-scaling-stroke;
  }
  .room.occupied {
    fill: color-mix(in srgb, var(--primary-color) 18%, var(--secondary-background-color, #f5f5f5));
  }
  /* Cuts the doorway out of the wall */
  .door {
    stroke: var(--secondary-background-color, #f5f5f5);
    stroke-width: 5px;
    vector-effect: non-scaling-stroke;
  }
  .zones { pointer-events: none; }
`;

FloorPlan3DCard.styles = `
  .stage {
    cursor: grab;
    touch-action: pan-y;
    user-select: none;
    -webkit-user-select: none;
    outline: none;
    border-radius: 8px;
  }
  .stage:focus-visible { box-shadow: 0 0 0 2px var(--primary-color); }
  .stage.dragging { cursor: grabbing; }
  /* Zoomed in, what is outside the view is cut off and one finger pans no page */
  .stage.zoomed { overflow: hidden; touch-action: none; }
  .glow, .zone { pointer-events: none; }
  .stage.dragging .marker { pointer-events: none; }
  .floor {
    fill: var(--secondary-background-color, #f5f5f5);
    stroke: var(--divider-color, rgba(0, 0, 0, 0.12));
    stroke-width: 1px;
    vector-effect: non-scaling-stroke;
  }
  .floor.occupied {
    fill: color-mix(in srgb, var(--primary-color) 18%, var(--secondary-background-color, #f5f5f5));
  }
  .wall {
    fill: color-mix(in srgb, var(--primary-text-color) var(--shade), var(--card-background-color, #fff));
    fill-opacity: 0.92;
    stroke: var(--primary-text-color);
    stroke-opacity: 0.55;
    stroke-width: 1.2px;
    stroke-linejoin: round;
    vector-effect: non-scaling-stroke;
  }
  /* Walls facing the viewer: just their outline, so the rooms stay visible */
  .wall.near {
    fill-opacity: 0.06;
    stroke-opacity: 0.22;
  }
  .stem {
    stroke: var(--secondary-text-color);
    stroke-opacity: 0.6;
    stroke-width: 1px;
    stroke-dasharray: 3 2;
    vector-effect: non-scaling-stroke;
  }
  .foot { fill: var(--secondary-text-color); fill-opacity: 0.5; }
  .room-label { z-index: 1; }
  .tracked-stem {
    stroke: var(--tracked-color);
    stroke-width: 1.5px;
    vector-effect: non-scaling-stroke;
  }
  /* Redrawn with the view: gliding would trail behind when it turns */
  .tracked-label { transition: none; }
  .reset {
    position: absolute;
    right: 0;
    bottom: 0;
    z-index: 1000;
    display: none;
    align-items: center;
    justify-content: center;
    width: 32px;
    height: 32px;
    border-radius: 50%;
    border: none;
    cursor: pointer;
    color: var(--primary-text-color);
    background: var(--secondary-background-color, #f5f5f5);
    --mdc-icon-size: 18px;
  }
  .reset.shown { display: flex; }
`;

// The debug view: debugSvg on the plan, debugPanelHtml beside it. Used by the 2D card
// and the Setup check of the Immersive Home page.
const DEBUG_STYLES = `
  .debug { pointer-events: none; }
  .debug-area { stroke-width: 1px; vector-effect: non-scaling-stroke; stroke-dasharray: 4 3; }
  .debug-area.empty { fill: #4caf50; fill-opacity: 0.1; stroke: #4caf50; }
  .debug-area.sensing { fill: #ff9800; fill-opacity: 0.16; stroke: #ff9800; }
  .debug-area.unknown { fill: var(--secondary-text-color); fill-opacity: 0.06; stroke: var(--secondary-text-color); }
  .debug-mmwave { fill: #ff9800; stroke: var(--card-background-color, #fff); stroke-width: 1px; vector-effect: non-scaling-stroke; }
  .debug-seen { stroke: #e65100; stroke-width: 2px; vector-effect: non-scaling-stroke; }
  .debug-scanner { fill: var(--primary-text-color); stroke: var(--card-background-color, #fff); stroke-width: 1px; vector-effect: non-scaling-stroke; }
  .debug-distance {
    fill: none;
    stroke: var(--tracked-color);
    stroke-opacity: 0.7;
    stroke-width: 1px;
    stroke-dasharray: 5 4;
    vector-effect: non-scaling-stroke;
  }
  .debug-particle { fill: var(--tracked-color); fill-opacity: 0.45; }
  .debug-estimate { fill: none; stroke: var(--tracked-color); stroke-width: 2px; vector-effect: non-scaling-stroke; }
  .debug-match { stroke: #e65100; stroke-width: 1.5px; stroke-dasharray: 3 2; vector-effect: non-scaling-stroke; }
  .debug-name {
    font-size: 0.22px;
    text-anchor: middle;
    fill: var(--primary-text-color);
    paint-order: stroke;
    stroke: var(--card-background-color, #fff);
    stroke-width: 3px;
    vector-effect: non-scaling-stroke;
  }
  .debug-panel {
    margin-top: 12px;
    padding-top: 8px;
    border-top: 1px solid var(--divider-color, rgba(0, 0, 0, 0.12));
    font-size: 12px;
    color: var(--primary-text-color);
  }
  .debug-title { font-weight: 500; margin-bottom: 4px; }
  .debug-checks { list-style: none; margin: 0 0 8px; padding: 0; }
  .debug-checks li { display: flex; gap: 6px; padding: 1px 0; }
  .debug-checks .mark { width: 14px; flex: none; text-align: center; }
  .debug-checks .ok .mark { color: #4caf50; }
  .debug-checks .warn .mark, .debug-panel .warn { color: #ff9800; }
  .debug-checks .bad .mark { color: var(--error-color, #db4437); }
  .debug-panel table { border-collapse: collapse; margin: 6px 0; width: 100%; }
  .debug-panel th, .debug-panel td { text-align: left; padding: 2px 8px 2px 0; white-space: nowrap; }
  .debug-panel th { color: var(--secondary-text-color); font-weight: 500; }
  .debug-panel .muted, .debug-note { color: var(--secondary-text-color); }
  .debug-note { margin-top: 4px; }
  .debug-panel .swatch { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 4px; }
`;

const BASE_STYLES = `
  :host { display: block; }
  /* The device list opens over it */
  .content { position: relative; padding: 12px 16px 16px; }
  ha-card:not([header]) .content { padding-top: 16px; }
  .message {
    color: var(--secondary-text-color);
    text-align: center;
    padding: 24px 8px;
  }
  .plan { position: relative; width: 100%; }
  /* Temperature or humidity map, see-through so the floor still reads as floor */
  .heat { opacity: 0.55; pointer-events: none; }
  .overlay-bar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px;
    margin-top: 12px;
  }
  .overlay-bar[hidden] { display: none; }
  .chip {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    height: 28px;
    padding: 0 10px 0 8px;
    border-radius: 14px;
    border: 1px solid var(--divider-color, rgba(0, 0, 0, 0.12));
    background: none;
    color: var(--primary-text-color);
    font: inherit;
    font-size: 12px;
    cursor: pointer;
    --mdc-icon-size: 16px;
  }
  .chip.active {
    border-color: var(--primary-color);
    background: color-mix(in srgb, var(--primary-color) 15%, transparent);
    color: var(--primary-color);
  }
  .chip:focus-visible { outline: 2px solid var(--primary-color); outline-offset: 1px; }
  .legend {
    display: flex;
    align-items: center;
    gap: 6px;
    flex: 1 1 140px;
    min-width: 140px;
    font-size: 11px;
    color: var(--secondary-text-color);
  }
  .legend .scale { flex: 1; height: 8px; border-radius: 4px; opacity: 0.8; }
  svg { position: absolute; inset: 0; width: 100%; height: 100%; overflow: visible; }
  .room-label {
    position: absolute;
    transform: translate(-50%, -50%);
    display: flex;
    align-items: center;
    gap: 2px;
    font-size: 12px;
    font-weight: 500;
    color: var(--secondary-text-color);
    white-space: nowrap;
    pointer-events: none;
  }
  .room-label.occupied { color: var(--primary-color); }
  /* Tracked phones and watches, located by the integration. A position comes when
     it changed enough: the dot eases over to it. */
  .tracked-device { transition: transform 0.8s ease-out; }
  .tracked-area {
    fill: var(--tracked-color);
    fill-opacity: 0.18;
    stroke: var(--tracked-color);
    stroke-opacity: 0.6;
    stroke-width: 1px;
    vector-effect: non-scaling-stroke;
    transition: transform 0.8s ease-out;
    pointer-events: none;
  }
  .tracked-dot {
    fill: var(--tracked-color);
    stroke: var(--card-background-color, #fff);
    stroke-width: 1.5px;
    vector-effect: non-scaling-stroke;
    pointer-events: none;
  }
  .tracked-label {
    position: absolute;
    z-index: 900;
    transform: translate(-50%, calc(-100% - 10px));
    display: flex;
    flex-direction: column;
    align-items: center;
    padding: 2px 6px;
    border: 1.5px solid var(--tracked-color);
    border-radius: 8px;
    background: var(--card-background-color, #fff);
    color: var(--primary-text-color);
    font-size: 11px;
    line-height: 1.25;
    white-space: nowrap;
    pointer-events: none;
    transition: left 0.8s ease-out, top 0.8s ease-out;
  }
  .tracked-label .room { color: var(--secondary-text-color); font-size: 10px; }
  /* Debug view of the tracking (debug: true) */
  ${DEBUG_STYLES}
  .room-label .headset { --mdc-icon-size: 16px; display: none; }
  .room-label.occupied .headset { display: inline-flex; }
  /* Lines from markers moved apart to where their entity is */
  .leaders { z-index: 1; pointer-events: none; }
  .leader {
    stroke: var(--secondary-text-color);
    stroke-opacity: 0.7;
    stroke-width: 1px;
  }
  .anchor { fill: var(--secondary-text-color); fill-opacity: 0.8; }
  .marker {
    position: absolute;
    /* --dx/--dy move markers apart that would overlap */
    transform: translate(calc(-50% + var(--dx, 0px)), calc(-50% + var(--dy, 0px)));
    display: flex;
    flex-direction: column;
    align-items: center;
    background: none;
    border: none;
    padding: 0;
    cursor: pointer;
    font: inherit;
    color: inherit;
    z-index: 2;
    /* Holding a marker lists its device's entities, not the browser's menu */
    -webkit-touch-callout: none;
    -webkit-user-select: none;
    user-select: none;
  }
  .bubble { position: relative; }
  .count {
    position: absolute;
    top: -5px;
    right: -7px;
    min-width: 14px;
    height: 14px;
    padding: 0 3px;
    box-sizing: border-box;
    border-radius: 7px;
    font-size: 9px;
    font-weight: 600;
    line-height: 14px;
    text-align: center;
    color: var(--primary-text-color);
    background: var(--card-background-color, #fff);
    box-shadow: 0 0 0 1px var(--divider-color, rgba(0, 0, 0, 0.2));
  }
  .count:empty { display: none; }
  .details-backdrop {
    position: absolute;
    inset: 0;
    z-index: 2000;
    border-radius: var(--ha-card-border-radius, 12px);
    background: color-mix(in srgb, var(--card-background-color, #fff) 45%, transparent);
  }
  .details {
    position: absolute;
    left: 50%;
    top: 50%;
    transform: translate(-50%, -50%);
    z-index: 2001;
    display: flex;
    flex-direction: column;
    width: min(340px, calc(100% - 16px));
    max-height: calc(100% - 16px);
    box-sizing: border-box;
    border-radius: 12px;
    background: var(--card-background-color, #fff);
    box-shadow: 0 4px 18px rgba(0, 0, 0, 0.28);
    overflow: hidden;
  }
  .details-header {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 10px 6px 8px 14px;
    border-bottom: 1px solid var(--divider-color, rgba(0, 0, 0, 0.12));
  }
  .details-title { flex: 1; display: flex; flex-direction: column; min-width: 0; }
  .details-title .name {
    font-weight: 500;
    color: var(--primary-text-color);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .details-title .room { font-size: 12px; color: var(--secondary-text-color); }
  .close, .action {
    display: flex;
    align-items: center;
    justify-content: center;
    flex: none;
    width: 36px;
    height: 36px;
    border: none;
    border-radius: 50%;
    background: none;
    color: var(--secondary-text-color);
    cursor: pointer;
    --mdc-icon-size: 20px;
  }
  .close:hover, .action:hover { background: var(--secondary-background-color, #f5f5f5); }
  .details-list { overflow-y: auto; padding: 4px 0 6px; }
  .section {
    padding: 10px 14px 2px;
    font-size: 12px;
    font-weight: 500;
    color: var(--secondary-text-color);
  }
  .row { display: flex; align-items: center; gap: 4px; padding-right: 10px; }
  .row-main {
    flex: 1;
    display: flex;
    align-items: center;
    gap: 12px;
    min-width: 0;
    padding: 8px 6px 8px 14px;
    border: none;
    background: none;
    font: inherit;
    font-size: 14px;
    color: var(--primary-text-color);
    text-align: left;
    cursor: pointer;
  }
  .row-main:hover { background: var(--secondary-background-color, #f5f5f5); }
  .row-name { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .row-state {
    flex: none;
    max-width: 45%;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-size: 13px;
    color: var(--secondary-text-color);
  }
  .row.unavailable .row-name { color: var(--secondary-text-color); }
  .switch {
    position: relative;
    flex: none;
    width: 36px;
    height: 20px;
    margin: 0 4px;
    border: none;
    border-radius: 10px;
    background: var(--divider-color, rgba(0, 0, 0, 0.2));
    cursor: pointer;
    transition: background 0.2s;
  }
  .switch::after {
    content: "";
    position: absolute;
    top: 3px;
    left: 3px;
    width: 14px;
    height: 14px;
    border-radius: 50%;
    background: var(--card-background-color, #fff);
    box-shadow: 0 1px 2px rgba(0, 0, 0, 0.3);
    transition: transform 0.2s;
  }
  .switch[aria-checked="true"] {
    background: var(--switch-color, var(--primary-color));
  }
  .switch[aria-checked="true"]::after { transform: translateX(16px); }
  .switch:disabled, .action:disabled { opacity: 0.4; cursor: default; }
  .row-main:focus-visible, .close:focus-visible, .action:focus-visible, .switch:focus-visible {
    outline: 2px solid var(--primary-color);
    outline-offset: -2px;
  }
  .marker:focus-visible { outline: none; }
  .marker:focus-visible .bubble { box-shadow: 0 0 0 3px var(--primary-color); }
  .bubble {
    width: 30px;
    height: 30px;
    border-radius: 50%;
    display: flex;
    align-items: center;
    justify-content: center;
    background: var(--card-background-color, #fff);
    border: 2px solid var(--marker-color);
    color: var(--marker-color);
    box-shadow: 0 1px 3px rgba(0, 0, 0, 0.25);
    transition: transform 0.15s, background 0.3s;
    --mdc-icon-size: 18px;
  }
  .marker.active .bubble {
    background: color-mix(in srgb, var(--marker-color) 22%, var(--card-background-color, #fff));
  }
  /* Lights that are on glow in their color */
  .marker.lit .bubble {
    box-shadow: 0 0 10px 3px rgba(var(--glow-rgb), 0.55), 0 1px 3px rgba(0, 0, 0, 0.25);
  }
  .marker.unavailable .bubble { border-style: dashed; }
  .marker:hover .bubble { transform: scale(1.12); }
  .value {
    margin-top: 2px;
    font-size: 11px;
    line-height: 1.2;
    padding: 0 4px;
    border-radius: 4px;
    color: var(--primary-text-color);
    background: color-mix(in srgb, var(--card-background-color, #fff) 85%, transparent);
    white-space: nowrap;
  }
  .value:empty { display: none; }
  .compass {
    position: absolute;
    top: 0;
    right: 0;
    z-index: 1000;
    display: flex;
    flex-direction: column;
    align-items: center;
    color: var(--secondary-text-color);
    font-size: 10px;
    font-weight: 600;
    --mdc-icon-size: 20px;
    pointer-events: none;
  }
`;

/**
 * Home Assistant loads ha-form only once something needs it. Opening the editor of
 * a built-in card loads it, that is the documented way for custom cards to get it.
 */
const loadHaForm = async () => {
  if (customElements.get("ha-form")) return true;

  try {
    const helpers = await window.loadCardHelpers?.();
    const card = await helpers?.createCardElement({ type: "entities", entities: [] });
    await card?.constructor?.getConfigElement?.();
  } catch {
    // Waited for below, it may still arrive another way
  }

  const timeout = new Promise((resolve) => setTimeout(() => resolve(false), 5000));
  return Promise.race([customElements.whenDefined("ha-form").then(() => true), timeout]);
};

// Option defaults, an option set to its default is left out of the configuration.
const DEFAULTS_2D = {
  north_up: false,
  rotation: 0,
  show_compass: true,
  show_room_names: true,
  show_headsets: true,
  show_tracked: true,
  show_zones: true,
  debug: false,
  overlay: "none",
  group_devices: true,
};
const DEFAULTS_3D = { ...DEFAULTS_2D, rotation: 30, pitch: 55, aspect_ratio: 1.333, show_lighting: true };

const EDITOR_LABELS = {
  title: "Title",
  north_up: "North up",
  rotation: "Rotation",
  pitch: "Tilt",
  aspect_ratio: "Aspect ratio",
  show_compass: "Compass",
  show_room_names: "Room names",
  show_headsets: "Headsets",
  show_tracked: "Tracked devices",
  show_zones: "Zones",
  debug: "Debug tracking",
  show_lighting: "Lighting",
  overlay: "Map",
  group_devices: "Group by device",
  hide_entities: "Hide entities",
};

const EDITOR_HELPERS = {
  north_up: "Turn the plan so north is up, using the heading set in the headset.",
  rotation: "Turns the plan clockwise.",
  rotation_3d: "Starting turn of the view, drag the card to turn it further.",
  pitch: "How steeply the view looks down, 90° is straight from above.",
  aspect_ratio: "Width divided by height of the view.",
  show_headsets: "Highlight the rooms a headset is in.",
  show_tracked: "Phones and watches located with Bermuda BLE and the scanners placed in the rooms, and people mmWave sensors see.",
  show_zones: "The zones drawn in the Immersive Home page of the sidebar, filled while someone is in them.",
  debug: "Shows what the tracking found and what each sensor reads, to check the setup. The 2D card also draws it on the plan.",
  show_lighting: "Lights that are on light up their room in their color.",
  overlay: "Map shown at first, from the temperature and humidity sensors placed in the rooms. It can be switched below the plan.",
  group_devices: "One marker per device: click runs its main action, hold or right-click lists all its entities.",
  hide_entities: "Entities placed in the headset not to show on the plan.",
};

/** Visual editor of both cards, built on Home Assistant's ha-form. */
class FloorPlanCardEditorBase extends HTMLElement {
  constructor() {
    super();
    this._config = null;
    this._hass = null;
    this._form = null;
    this._planEntities = null; // entity ids placed in the floor plan, null until known
    this._planRequested = false;
  }

  get _is3d() {
    return false;
  }

  get _defaults() {
    return this._is3d ? DEFAULTS_3D : DEFAULTS_2D;
  }

  setConfig(config) {
    this._config = config;
    this._update();
  }

  set hass(hass) {
    this._hass = hass;
    this._loadPlanEntities();
    this._update();
  }

  connectedCallback() {
    this._init();
  }

  async _init() {
    if (this._form || this._loading) return;
    this._loading = true;

    if (!(await loadHaForm())) {
      this.innerHTML = `<p>The visual editor could not be loaded, use the code editor instead.</p>`;
      return;
    }

    this._form = document.createElement("ha-form");
    this._form.computeLabel = (schema) => EDITOR_LABELS[schema.name] ?? schema.name;
    this._form.computeHelper = (schema) =>
      EDITOR_HELPERS[this._is3d && schema.name === "rotation" ? "rotation_3d" : schema.name];
    this._form.addEventListener("value-changed", (event) => this._changed(event));
    this.appendChild(this._form);
    this._update();
  }

  /** The hide picker offers only the entities placed in the floor plan. */
  async _loadPlanEntities() {
    if (this._planRequested || !this._hass) return;
    this._planRequested = true;

    try {
      const data = await this._hass.callWS({ type: "immersive_home/floor_plan/get" });
      const ids = data?.floor_plan ? planPlacements(data.floor_plan).map((placement) => placement.id) : [];
      this._planEntities = [...new Set(ids)];
    } catch {
      // No integration or no floor plan yet: any entity can be picked
      this._planEntities = null;
    }
    this._update();
  }

  _schema(data) {
    const view = [{ name: "north_up", selector: { boolean: {} } }];

    if (!data.north_up) {
      view.push({
        name: "rotation",
        selector: { number: { min: 0, max: 359, step: 1, mode: "slider", unit_of_measurement: "°" } },
      });
    }
    if (this._is3d) {
      view.push(
        { name: "pitch", selector: { number: { min: 15, max: 90, step: 1, mode: "slider", unit_of_measurement: "°" } } },
        { name: "aspect_ratio", selector: { number: { min: 0.5, max: 3, step: 0.05, mode: "box" } } },
      );
    }

    const entities = this._planEntities?.length
      ? { multiple: true, include_entities: [...new Set([...this._planEntities, ...(data.hide_entities || [])])] }
      : { multiple: true };

    return [
      { name: "title", selector: { text: {} } },
      ...view,
      {
        name: "overlay",
        selector: {
          select: {
            mode: "dropdown",
            options: [
              { value: "none", label: "None" },
              ...Object.entries(OVERLAYS).map(([value, { label }]) => ({ value, label })),
            ],
          },
        },
      },
      { name: "group_devices", selector: { boolean: {} } },
      {
        type: "grid",
        name: "",
        schema: [
          { name: "show_compass", selector: { boolean: {} } },
          { name: "show_room_names", selector: { boolean: {} } },
          { name: "show_headsets", selector: { boolean: {} } },
          { name: "show_tracked", selector: { boolean: {} } },
          { name: "show_zones", selector: { boolean: {} } },
          ...(this._is3d ? [{ name: "show_lighting", selector: { boolean: {} } }] : []),
        ],
      },
      { name: "hide_entities", selector: { entity: entities } },
      { name: "debug", selector: { boolean: {} } },
    ];
  }

  _update() {
    if (!this._form || !this._config) return;

    const data = { ...this._defaults, ...this._config };
    this._form.hass = this._hass;
    this._form.data = data;
    this._form.schema = this._schema(data);
  }

  _changed(event) {
    event.stopPropagation();
    if (!this._config) return;

    const merged = { ...this._config, ...event.detail.value };
    const config = { type: this._config.type };

    for (const [key, value] of Object.entries(merged)) {
      if (key === "type") continue;
      if (value === undefined || value === null || value === "") continue;
      if (Array.isArray(value) && value.length === 0) continue;
      if (key in this._defaults && value === this._defaults[key]) continue;
      config[key] = value;
    }

    this._config = config;
    this._update();
    this.dispatchEvent(new CustomEvent("config-changed", { detail: { config }, bubbles: true, composed: true }));
  }
}

class FloorPlanCardEditor extends FloorPlanCardEditorBase {}

class FloorPlan3DCardEditor extends FloorPlanCardEditorBase {
  get _is3d() {
    return true;
  }
}

/*
 * The Immersive Home page of the sidebar, for admins (registered in __init__.py):
 * the floor plan on the whole page, to draw zones on (zones.py).
 *
 * Draw a zone: press "Draw zone", then drag a rectangle on the plan. Select a zone
 * by clicking it or its row in the list; drag it to move it, drag a corner to move
 * the corner, drag the dot in the middle of a side to add a corner there,
 * right-click a corner to remove it. Changes are saved when the mouse is released.
 * Escape stops drawing or deselects, Delete deletes the selected zone.
 *
 * The plan pans by dragging its floor (or with the middle button) and zooms with the
 * wheel, a pinch or the buttons in its corner; handles and text keep their size.
 *
 * Its other tabs:
 * - Rooms: the area of each room and who is in it, and the integration's option to
 *   give placed devices the area of their room (immersive_home/rooms/*). A selected
 *   room can be renamed, given another height, reshaped (its corners as for zones,
 *   snapped to the other rooms' corners and walls) and given doors, dragged along its
 *   walls. Each change goes to the integration on top of the floor plan's revision
 *   (immersive_home/floor_plan/edit_room, save_door, delete_door; plan_edits.py) and
 *   from there to the headsets.
 * - Sensors: the Bluetooth scanners Bermuda measures to and the mmWave sensors,
 *   placed by clicking and dragging, mmWave sensors turned by the handle at the tip of
 *   their wedge (immersive_home/scanners/list, floor_plan/place_device; discovery.py).
 * - Calibration: spots recorded while someone stood still with a tracked device or
 *   alone in front of mmWave sensors, the calibration fitted from them and how well it
 *   locates them (immersive_home/calibration/*; localization/calibration.py and
 *   mmwave_calibration.py).
 * The tabs to place things on show a meter grid in the house frame (_gridSvg).
 * - Heatmap: where people spent their time, recorded by the integration (heatmap.py).
 * - Setup check: the tracking's debug view (debugSvg, debugPanelHtml), subscribed to
 *   only while it is shown: gathering it costs.
 */

const PANEL_ELEMENT = "immersive-home-panel";
const PANEL_ANGLE_KEY = "immersive-home-panel-angle";
const PANEL_TAB_KEY = "immersive-home-panel-tab";
const PANEL_TABS = [
  ["zones", "Zones", "mdi:vector-square"],
  ["rooms", "Rooms", "mdi:floor-plan"],
  ["scanners", "Sensors", "mdi:access-point"],
  ["calibration", "Calibration", "mdi:target"],
  ["heatmap", "Heatmap", "mdi:fire"],
  ["setup", "Setup check", "mdi:clipboard-check-outline"],
];
// Seconds between reloads of the heatmap while it is shown
const HEAT_RELOAD = 60;
// Seconds between reloads of what the scanners hear while they are shown
const SCANNERS_RELOAD = 30;
// How high a scanner is placed, meters, until its height is changed
const SCANNER_HEIGHT = 1;
// How high an mmWave sensor is placed, meters: Hi-Link recommends 1.5 to 2 m
const MMWAVE_HEIGHT = 1.6;
// Steps a sensor is turned in, degrees
const FACING_STEP = 5;
// What an mmWave sensor covers, as the tracking takes it (localization/sensors.py):
// degrees to either side, meters out of its front (sensors that track people reach
// further), meters around it on the ceiling
const MMWAVE_HALF_ANGLE = 60;
const MMWAVE_REACH = 5;
const MMWAVE_TARGET_REACH = 6;
const MMWAVE_CEILING_REACH = 3;
// The meter grid shows every meter while meters are at least this many pixels apart
const GRID_MIN_PIXELS = 12;
// Tabs the meter grid is drawn on: the ones to place and draw things on
const GRID_TABS = ["zones", "rooms", "scanners", "calibration"];
// How far in the page zooms, times the whole plan
const PANEL_MAX_ZOOM = 12;
// A new door's width, meters; doors are at least MIN_DOOR_WIDTH (plan_edits.py)
const NEW_DOOR_WIDTH = 0.9;
const MIN_DOOR_WIDTH = 0.3;
// Room names the app can't use for its Godot nodes (plan_edits.py)
const INVALID_ROOM_CHARS = '.:@/"%';

/** {point, t (0..1 along a-b), distance, length} of the point of segment a-b closest to p. */
const projectOnSegment = (p, a, b) => {
  const dx = b[0] - a[0];
  const dz = b[1] - a[1];
  const length2 = dx * dx + dz * dz;
  const t = length2 ? clamp(((p[0] - a[0]) * dx + (p[1] - a[1]) * dz) / length2, 0, 1) : 0;
  const point = [a[0] + t * dx, a[1] + t * dz];
  return { point, t, distance: Math.hypot(p[0] - point[0], p[1] - point[1]), length: Math.sqrt(length2) };
};

const HEAT_STOPS =[[0, [49, 110, 206]], [0.35, [64, 176, 206]], [0.6, [240, 200, 60]], [0.8, [240, 120, 50]], [1, [214, 48, 49]]];
const NEW_AREA = "__new_area__";

/** "2 h 5 min", "12 min", "under a minute" */
const formatDuration = (seconds) => {
  const minutes = Math.round(seconds / 60);
  if (minutes < 1) return "under a minute";
  if (minutes < 60) return `${minutes} min`;
  const hours = Math.floor(minutes / 60);
  return minutes % 60 ? `${hours} h ${minutes % 60} min` : `${hours} h`;
};

/** Opens a page of Home Assistant's frontend, as its own links do. */
const navigate = (path) => {
  history.pushState(null, "", path);
  window.dispatchEvent(new CustomEvent("location-changed", { detail: { replace: false } }));
};
// Zones snap to this grid, meters.
const SNAP = 0.05;
// Smaller zones can't be told apart with Bluetooth alone, square meters.
const SMALL_ZONE = 4;
const MIN_ZONE_SIDE = 0.3;

const snap = (value) => Math.round(value / SNAP) * SNAP;
const polygonArea = (points) => Math.abs(signedArea(points)) / 2;
// A direction on the floor [x, z] and its angle in degrees, as saved as device_facing
// (discovery.facing_option): 0 faces +z, 90 faces +x.
const facingDegrees = ([x, z]) => (((Math.atan2(x, z) * 180) / Math.PI) % 360 + 360) % 360;
const facingVector = (degrees) => [Math.sin((degrees * Math.PI) / 180), Math.cos((degrees * Math.PI) / 180)];

class ImmersiveHomePanel extends HTMLElement {
  constructor() {
    super();
    this.attachShadow({ mode: "open" });
    this._hass = null;
    this._narrow = false;
    this._plan = null;
    this._planError = null;
    this._zones = [];
    this._presence = {};
    this._tracked = {};
    this._subs = [];
    this._selected = null;
    this._drawing = false;
    this._drag = null; // {kind: "draw" | "move" | "corner", ...}
    this._working = null; // {id, polygon} while a zone is dragged, before it is saved
    this._status = "";
    this._angle = Number(localStorage.getItem(PANEL_ANGLE_KEY)) || 0;
    this._built = false;
    const tab = localStorage.getItem(PANEL_TAB_KEY);
    this._tab = PANEL_TABS.some(([id]) => id === tab) ? tab : "zones";
    // Rooms tab: immersive_home/rooms/subscribe
    this._rooms = null;
    this._roomsError = null;
    this._selectedRoom = null;
    // Setup check: Tracking.debug_data while shown
    this._debugData = null;
    this._debugSub = null;
    // Heatmap: immersive_home/heatmap/get
    this._heat = null;
    this._heatError = null;
    this._heatDays = 7;
    this._heatPerson = "";
    this._heatTimer = null;
    // The part of the plan shown, in view coordinates {x, y, w, h}: null shows it all
    // (_fit). Panned by dragging the floor, zoomed with the wheel, pinch or buttons.
    this._view = null;
    this._fit = null;
    this._pointers = new Map();
    this._pinch = null;
    // Room editing: the floor plan's revision the edits are based on, and the one an
    // edit made, until it arrives (the edited shape is shown meanwhile).
    this._revision = 0;
    this._pendingRevision = null;
    this._selectedDoor = null;
    this._addingDoor = false;
    // Sensors tab: immersive_home/scanners/list, reloaded while shown
    this._scanners = null;
    this._scannersError = null;
    this._scannersTimer = null;
    this._selectedScanner = null;
    this._placing = false;
    this._scannerHeight = SCANNER_HEIGHT;
    this._sensorClip = `sensor-rooms-${Math.random().toString(36).slice(2, 8)}`;
    // What the selected sensor sees, as last drawn: the plan is drawn again when it changes
    this._liveKey = "";
    // Calibration tab: immersive_home/calibration/get, the spot to record next
    this._cal = null;
    this._calError = null;
    this._calDevice = null;
    this._calSeconds = 20;
    this._calSpot = null;
    this._calSelected = null;
    this._calRecording = null;
    this._calPoll = null;
    this._gridStep = 1;
  }

  set hass(hass) {
    this._hass = hass;
    if (this._menu) this._menu.hass = hass;
    this._connect();
    this._updateLive();
  }

  /** Draws the plan again when what the selected mmWave sensor sees changed. */
  _updateLive() {
    const scanner = this._tab === "scanners" && this._selectedScanner ? this._scanner(this._selectedScanner) : null;
    const key = scanner?.mmwave?.targets ? JSON.stringify(this._livePoints(scanner).map((p) => p.map((v) => v.toFixed(2)))) : "";
    if (key === this._liveKey) return;
    this._liveKey = key;
    // Not in the middle of a drag: it draws the plan itself
    if (!this._drag) this._renderMap();
  }

  set narrow(narrow) {
    this._narrow = narrow;
    if (this._menu) this._menu.narrow = narrow;
    this.toggleAttribute("narrow", Boolean(narrow));
  }

  connectedCallback() {
    this._build();
    this._connect();
    this._keys = (event) => this._key(event);
    window.addEventListener("keydown", this._keys);
  }

  disconnectedCallback() {
    for (const sub of this._subs) sub.then((unsub) => unsub()).catch(() => {});
    this._subs = [];
    window.removeEventListener("keydown", this._keys);
    this._syncTab();
  }

  _connect() {
    if (!this._hass || !this.isConnected || this._subs.length) return;
    const subscribe = (type, callback, onError) => {
      const sub = this._hass.connection.subscribeMessage(callback, { type });
      sub.catch(onError || (() => {}));
      this._subs.push(sub);
    };
    subscribe("immersive_home/floor_plan/subscribe", (data) => {
      this._plan = data?.floor_plan || null;
      this._revision = Number(data?.revision) || 0;
      // The edit made here arrived: show it instead of the shape being edited.
      if (this._pendingRevision !== null && this._revision >= this._pendingRevision) {
        this._pendingRevision = null;
        // A moved scanner stays where it was dropped until the list is loaded again.
        if (!this._drag && this._working?.scanner === undefined) this._working = null;
      }
      const rooms = (this._plan?.rooms || []).map((room) => room.name);
      if (this._selectedRoom && !rooms.includes(this._selectedRoom)) this._selectedRoom = null;
      if (this._selectedDoor !== null && !(this._plan?.doors || []).some((door) => door.id === this._selectedDoor)) this._selectedDoor = null;
      this._renderMap();
      if (this._tab === "rooms") this._renderSide();
      if (this._tab === "scanners") this._loadScanners();
    }, (err) => {
      this._planError = `Could not load the floor plan: ${err?.message || err?.code || err}`;
      this._renderMap();
    });
    subscribe("immersive_home/zones/subscribe", (data) => {
      this._zones = Array.isArray(data?.zones) ? data.zones : [];
      this._presence = data?.presence || {};
      if (this._selected && !this._zones.some((zone) => zone.id === this._selected) && this._selected !== this._focusName) {
        this._selected = null;
      }
      this._renderMap();
      this._renderSide();
      this._focusNewName();
    });
    subscribe("immersive_home/tracking/subscribe", (data) => {
      this._tracked = data?.targets || {};
      this._renderMap();
    });
    subscribe("immersive_home/rooms/subscribe", (data) => {
      this._rooms = data || null;
      this._roomsError = null;
      if (this._tab === "rooms") {
        this._renderMap();
        this._renderSide();
      }
    }, (err) => {
      this._roomsError = `Could not load the rooms: ${err?.message || err?.code || err}`;
      if (this._tab === "rooms") this._renderSide();
    });
    this._syncTab();
  }

  _setTab(tab) {
    if (tab === this._tab) return;
    this._tab = tab;
    localStorage.setItem(PANEL_TAB_KEY, tab);
    this._syncTab();
  }

  /** Starts what the tab shown needs (the debug data, the heatmap) and stops the rest. */
  _syncTab() {
    const shown = this.isConnected && Boolean(this._hass);
    const tab = this._tab;
    this.setAttribute("tab", tab);
    for (const button of this.shadowRoot.querySelectorAll("[data-tab]")) {
      button.setAttribute("aria-selected", String(button.dataset.tab === tab));
    }
    if (tab !== "zones") {
      this._drawing = false;
      this._drag = null;
      this._working = null;
      this.shadowRoot.querySelector(".draw")?.classList.remove("active");
    }

    if (shown && tab === "setup" && !this._debugSub) {
      this._debugSub = this._hass.connection.subscribeMessage((data) => {
        this._debugData = data;
        if (this._tab === "setup") {
          this._renderMap();
          this._renderSide();
        }
      }, { type: "immersive_home/tracking/debug" });
      this._debugSub.catch((err) => {
        this._debugSub = null;
        this._debugData = { error: `Could not load the setup check: ${err?.message || err?.code || err}` };
        this._renderSide();
      });
    } else if ((!shown || tab !== "setup") && this._debugSub) {
      this._debugSub.then((unsub) => unsub()).catch(() => {});
      this._debugSub = null;
      this._debugData = null;
    }

    if (tab !== "scanners") this._placing = false;
    if (shown && tab === "calibration") this._loadCalibration();
    else clearTimeout(this._calPoll);
    if (shown && tab === "scanners") {
      if (!this._scannersTimer) {
        this._loadScanners();
        this._scannersTimer = setInterval(() => this._loadScanners(), SCANNERS_RELOAD * 1000);
      }
    } else if (this._scannersTimer) {
      clearInterval(this._scannersTimer);
      this._scannersTimer = null;
    }

    if (shown && tab === "heatmap") {
      if (!this._heatTimer) {
        this._loadHeat();
        this._heatTimer = setInterval(() => this._loadHeat(), HEAT_RELOAD * 1000);
      }
    } else if (this._heatTimer) {
      clearInterval(this._heatTimer);
      this._heatTimer = null;
    }

    this._renderMap();
    this._renderSide();
  }

  async _loadHeat() {
    if (!this._hass) return;
    const message = { type: "immersive_home/heatmap/get", days: this._heatDays };
    if (this._heatPerson) message.person = this._heatPerson;
    try {
      this._heat = await this._hass.callWS(message);
      this._heatError = null;
    } catch (err) {
      this._heatError = `Could not load the heatmap: ${err?.message || err?.code || err}`;
    }
    if (this._tab === "heatmap") {
      this._renderMap();
      this._renderSide();
    }
  }

  /** Calls the integration, shows what went wrong. */
  async _call(message, what) {
    try {
      const result = await this._hass.callWS(message);
      this._setStatus("");
      return result;
    } catch (err) {
      this._setStatus(`Could not ${what}: ${err?.message || err?.code || err}`);
      return undefined;
    }
  }

  _build() {
    if (this._built) return;
    this._built = true;
    this.shadowRoot.innerHTML = `
      <style>${PANEL_STYLES}${ZONE_STYLES}</style>
      <div class="toolbar">
        <ha-menu-button></ha-menu-button>
        <div class="title">Immersive Home</div>
        <button class="tool draw" title="Drag a rectangle on the plan"><ha-icon icon="mdi:vector-square-plus"></ha-icon><span>Draw zone</span></button>
        <button class="tool turn" title="Turn the plan"><ha-icon icon="mdi:rotate-right"></ha-icon></button>
      </div>
      <div class="tabs" role="tablist">
        ${PANEL_TABS.map(([id, label, icon]) => `<button role="tab" data-tab="${id}"><ha-icon icon="${icon}"></ha-icon>${label}</button>`).join("")}
      </div>
      <div class="main">
        <div class="map">
          <svg class="plan" aria-label="Floor plan"></svg><div class="message"></div><div class="grid-legend"></div>
          <div class="zoom">
            <button class="zoom-in" title="Zoom in"><ha-icon icon="mdi:plus"></ha-icon></button>
            <button class="zoom-out" title="Zoom out"><ha-icon icon="mdi:minus"></ha-icon></button>
            <button class="zoom-fit" title="Show the whole plan"><ha-icon icon="mdi:fit-to-screen-outline"></ha-icon></button>
          </div>
        </div>
        <aside>
          <div class="zones-side"><div class="list"></div><div class="details"></div></div>
          <div class="tab-side"></div>
          <div class="status"></div>
        </aside>
      </div>`;
    this._menu = this.shadowRoot.querySelector("ha-menu-button");
    this._menu.hass = this._hass;
    this._menu.narrow = this._narrow;
    this._svg = this.shadowRoot.querySelector("svg.plan");
    this._message = this.shadowRoot.querySelector(".message");

    this.shadowRoot.querySelector(".draw").addEventListener("click", () => this._setDrawing(!this._drawing));
    this.shadowRoot.querySelector(".turn").addEventListener("click", () => {
      this._angle = (this._angle + 90) % 360;
      localStorage.setItem(PANEL_ANGLE_KEY, String(this._angle));
      this._view = null;
      this._renderMap();
    });

    this._svg.addEventListener("pointerdown", (event) => this._pointerDown(event));
    this._svg.addEventListener("pointermove", (event) => this._pointerMove(event));
    this._svg.addEventListener("pointerup", (event) => this._pointerUp(event));
    this._svg.addEventListener("pointercancel", (event) => {
      this._pointers.delete(event.pointerId);
      this._pinch = null;
      this._cancelDrag();
    });
    this._svg.addEventListener("contextmenu", (event) => this._removeCorner(event));
    this._svg.addEventListener("wheel", (event) => {
      event.preventDefault();
      const step = event.deltaMode === 1 ? 0.05 : 0.0015; // lines or pixels
      this._zoomAt(event.clientX, event.clientY, Math.exp(-event.deltaY * step));
    }, { passive: false });
    const zoomCenter = (factor) => {
      const rect = this._svg.getBoundingClientRect();
      this._zoomAt(rect.left + rect.width / 2, rect.top + rect.height / 2, factor);
    };
    this.shadowRoot.querySelector(".zoom-in").addEventListener("click", () => zoomCenter(1.5));
    this.shadowRoot.querySelector(".zoom-out").addEventListener("click", () => zoomCenter(1 / 1.5));
    this.shadowRoot.querySelector(".zoom-fit").addEventListener("click", () => {
      this._view = null;
      this._renderMap();
    });
    // Handles keep their size on screen, they are drawn for it.
    if (window.ResizeObserver) new ResizeObserver(() => this._renderMap()).observe(this._svg);

    this.shadowRoot.querySelector(".list").addEventListener("click", (event) => {
      const row = event.target.closest("[data-select]");
      if (row) this._select(row.dataset.select);
    });
    this.shadowRoot.querySelector(".tabs").addEventListener("click", (event) => {
      const button = event.target.closest("[data-tab]");
      if (button) this._setTab(button.dataset.tab);
    });
    const side = this.shadowRoot.querySelector(".tab-side");
    side.addEventListener("change", (event) => this._sideChanged(event));
    side.addEventListener("click", (event) => this._sideClicked(event));
    side.addEventListener("keydown", (event) => {
      if (event.key === "Enter" && event.target.tagName === "INPUT") event.target.blur();
      if (event.key === "Escape" && event.target.tagName === "INPUT") {
        event.target.value = event.target.defaultValue;
        event.target.blur();
      }
    });
    this.setAttribute("tab", this._tab);
    for (const button of this.shadowRoot.querySelectorAll("[data-tab]")) {
      button.setAttribute("aria-selected", String(button.dataset.tab === this._tab));
    }
    this._renderMap();
    this._renderSide();
  }

  // Coordinates: the plan is drawn in floor coordinates [x, z] inside a group turned
  // by the angle; the SVG's own coordinates are the turned ones ("view").

  _viewPoint(event) {
    const matrix = this._svg.getScreenCTM();
    if (!matrix) return [0, 0];
    const point = new DOMPoint(event.clientX, event.clientY).matrixTransform(matrix.inverse());
    return [point.x, point.y];
  }

  _floorPoint(event) {
    return rotate(this._viewPoint(event), -this._angle);
  }

  _zone(id) {
    if (this._working?.id === id) return { ...this._zones.find((zone) => zone.id === id), polygon: this._working.polygon };
    return this._zones.find((zone) => zone.id === id);
  }

  _shownZones() {
    return this._zones.map((zone) => (this._working?.id === zone.id ? { ...zone, polygon: this._working.polygon } : zone));
  }

  _renderMap() {
    if (!this._svg) return;
    const rooms = (this._plan?.rooms || []).filter((room) => Array.isArray(room.polygon) && room.polygon.length >= 3);

    if (!rooms.length) {
      this._svg.innerHTML = "";
      this.shadowRoot.querySelector(".grid-legend").textContent = "";
      this._message.textContent = this._planError ||
        (this._plan === null ? "No floor plan yet. Set up your rooms in Immersive Home while it is connected to Home Assistant." : "Loading floor plan…");
      return;
    }
    this._message.textContent = "";

    const angle = this._angle;
    const corners = [...rooms.flatMap((room) => room.polygon), ...this._zones.flatMap((zone) => zone.polygon || [])]
      .map((p) => rotate(p, angle));
    const minX = Math.min(...corners.map((p) => p[0])) - 0.5;
    const minY = Math.min(...corners.map((p) => p[1])) - 0.5;
    const width = Math.max(...corners.map((p) => p[0])) + 0.5 - minX;
    const height = Math.max(...corners.map((p) => p[1])) + 0.5 - minY;
    this._fit = { x: minX, y: minY, w: width, h: height };
    const view = this._view || this._fit;
    // Handles and text keep their size on screen whatever the zoom: u is about 7 px.
    const rect = this._svg.getBoundingClientRect();
    const scale = rect.width && rect.height ? Math.min(rect.width / view.w, rect.height / view.h) : 0;
    this._unit = scale ? 7 / scale : Math.max(view.w, view.h) / 100;
    const u = this._unit;
    const f = (n) => Number(n).toFixed(3);

    const tab = this._tab;
    const editingDoor = tab === "rooms" && this._working?.door !== undefined ? this._working.door : null;
    const doors = (this._plan.doors || []).filter((door) => door.id !== editingDoor).flatMap((door) =>
      [door.room1, door.room2]
        .filter((side) => Array.isArray(side) && side.length === 2)
        .map(([a, b]) => `<line class="door" x1="${f(a[0])}" y1="${f(a[2])}" x2="${f(b[0])}" y2="${f(b[2])}"></line>`),
    );

    // Rooms tab: the selected room's corners and doors to edit
    let roomHandles = "";
    const editedRoom = tab === "rooms" && this._selectedRoom ? this._roomPolygon(this._selectedRoom) : null;
    if (editedRoom) {
      const points = editedRoom;
      const doorEdits = (this._plan.doors || []).filter((door) => (door.rooms || []).includes(this._selectedRoom)).map((door) => {
        const [a, b] = this._doorPoints(door);
        const line = (cls) => `<line class="${cls}" x1="${f(a[0])}" y1="${f(a[1])}" x2="${f(b[0])}" y2="${f(b[1])}"></line>`;
        return `<g class="door-edit${door.id === this._selectedDoor ? " selected" : ""}" data-door="${door.id}">
          ${line("door-line")}${line("door-hit")}
          <circle class="door-end" data-door-end="${door.id}:0" cx="${f(a[0])}" cy="${f(a[1])}" r="${f(u * 1.1)}"></circle>
          <circle class="door-end" data-door-end="${door.id}:1" cx="${f(b[0])}" cy="${f(b[1])}" r="${f(u * 1.1)}"></circle></g>`;
      }).join("");
      const handles = this._addingDoor ? "" : points.map((p, i) => {
        const next = points[(i + 1) % points.length];
        return `<circle class="mid room-handle" data-room-mid="${i}" cx="${f((p[0] + next[0]) / 2)}" cy="${f((p[1] + next[1]) / 2)}" r="${f(u * 0.9)}"><title>Drag to add a corner</title></circle>`;
      }).join("") + points.map((p, i) =>
        `<circle class="corner room-handle" data-room-corner="${i}" cx="${f(p[0])}" cy="${f(p[1])}" r="${f(u * 1.3)}"><title>Drag to move, right-click to remove</title></circle>`,
      ).join("");
      roomHandles = `<polygon class="outline selected" points="${svgPoints(points)}"></polygon>${doorEdits}${handles}`;
    }

    const tracked = tab === "heatmap" ? [] : Object.entries(this._tracked || {}).flatMap(([id, target]) => {
      if (!Array.isArray(target?.position)) return [];
      const [x, z] = target.position.map(Number);
      const color = target.kind === "mmwave" ? ANONYMOUS_COLOR : trackedColor(id);
      return [`<g class="dot" style="--tracked-color:${color}"><title>${escapeHtml(target.name || "Someone")}</title>
        <circle class="area" cx="${f(x)}" cy="${f(z)}" r="${f(clamp(Number(target.radius) || 0.5, 0.2, 3))}"></circle>
        <circle class="center" cx="${f(x)}" cy="${f(z)}" r="${f(u * 1.2)}"></circle></g>`];
    });

    // The selected zone's handles: corners, and the middle of each side to add one
    let handles = "";
    const selected = this._selected && this._zone(this._selected);
    if (selected && !this._drawing && tab === "zones") {
      const points = selected.polygon;
      handles = points.map((p, i) => {
        const [mx, mz] = [(p[0] + points[(i + 1) % points.length][0]) / 2, (p[1] + points[(i + 1) % points.length][1]) / 2];
        return `<circle class="mid" data-mid="${i}" cx="${f(mx)}" cy="${f(mz)}" r="${f(u * 0.9)}"></circle>`;
      }).join("") + points.map((p, i) =>
        `<circle class="corner" data-corner="${i}" cx="${f(p[0])}" cy="${f(p[1])}" r="${f(u * 1.3)}"><title>Drag to move, right-click to remove</title></circle>`,
      ).join("");
    }

    let draft = "";
    if (this._drag?.kind === "draw") {
      const [[x0, y0], [x1, y1]] = [this._drag.start, this._drag.current];
      draft = `<rect class="draft" x="${f(Math.min(x0, x1))}" y="${f(Math.min(y0, y1))}" width="${f(Math.abs(x1 - x0))}" height="${f(Math.abs(y1 - y0))}"></rect>`;
    }

    this._applyViewBox();
    this._svg.classList.toggle("drawing", this._drawing || (tab === "rooms" && this._addingDoor) || (tab === "scanners" && this._placing) ||
      (tab === "calibration" && !this._calRecording));
    const shape = (room) => (tab === "rooms" && this._working?.room === room.name ? this._working.polygon : room.polygon);
    // Rooms tab: occupied rooms filled, each name with its area below
    const roomInfo = new Map((this._rooms?.rooms || []).map((room) => [room.name, room]));
    const areaNames = new Map((this._rooms?.areas || []).map((area) => [area.area_id, area.name]));
    const roomClass = (room) => {
      if (tab !== "rooms") return "room";
      return `room${roomInfo.get(room.name)?.occupied ? " occupied" : ""}${room.name === this._selectedRoom ? " selected" : ""}`;
    };
    const roomName = (room) => {
      if (tab !== "rooms" || !roomInfo.has(room.name)) return escapeHtml(room.name);
      const area = areaNames.get(roomInfo.get(room.name).area_id);
      return `<tspan x="0" dy="-0.6em">${escapeHtml(room.name)}</tspan><tspan class="area-name${area ? "" : " none"}" x="0" dy="1.3em">${escapeHtml(area || "No area")}</tspan>`;
    };

    let zones = "";
    if (tab === "zones") zones = `<g class="zones">${zonesSvg(this._shownZones(), this._presence, angle, u * 2.4, this._selected)}</g>`;
    // On the heatmap, where the zones are helps reading it
    else if (tab === "heatmap") zones = `<g class="zones faint">${zonesSvg(this._zones, {}, angle, u * 2.2)}</g>`;

    const scanners = tab === "scanners" ? this._scannersSvg(angle, u) : "";
    const calibration = tab === "calibration" ? this._calSvg(angle, u) : "";
    const grid = GRID_TABS.includes(tab) ? this._gridSvg(rooms, u) : "";
    this.shadowRoot.querySelector(".grid-legend").textContent = grid ? `Grid: ${this._gridStep} m` : "";

    const debug = tab === "setup" && this._debugData && !this._debugData.error
      ? `<g class="debug">${debugSvg(this._debugData, rooms, angle)}</g>` : "";

    this._svg.innerHTML = `
      <g transform="rotate(${angle})">
        ${rooms.map((room) => `<polygon class="${roomClass(room)}" data-room="${escapeHtml(room.name)}" points="${svgPoints(shape(room))}"></polygon>`).join("")}
        ${tab === "heatmap" ? this._heatSvg(rooms) : ""}
        ${grid}
        ${rooms.map((room) => `<polygon class="outline" points="${svgPoints(shape(room))}"></polygon>`).join("")}
        ${doors.join("")}
        ${debug}
        ${rooms.map((room) => {
          const [cx, cz] = centroid(shape(room));
          return `<text class="room-name" transform="translate(${f(cx)} ${f(cz)}) rotate(${-angle})" style="font-size:${f(u * 2.6)}px">${roomName(room)}</text>`;
        }).join("")}
        ${zones}
        <g class="tracked">${tracked.join("")}</g>
        ${scanners}
        ${calibration}
        ${roomHandles}
        ${handles}
      </g>
      ${draft}`;
  }

  // The part of the plan shown

  _currentView() {
    return this._view || this._fit;
  }

  _applyViewBox() {
    const view = this._currentView();
    if (view) this._svg.setAttribute("viewBox", [view.x, view.y, view.w, view.h].map((n) => n.toFixed(3)).join(" "));
  }

  /** Screen pixels per meter. */
  _scale() {
    return this._svg.getScreenCTM()?.a || 1;
  }

  /** Zooms in by `factor` (out below 1), keeping the point under the screen point where it is. */
  _zoomAt(clientX, clientY, factor) {
    const view = this._currentView();
    if (!view || !this._fit) return;
    const w = clamp(view.w / factor, this._fit.w / PANEL_MAX_ZOOM, this._fit.w * 1.5);
    const k = view.w / w;
    const [px, py] = this._viewPoint({ clientX, clientY });
    this._view = { x: px - (px - view.x) / k, y: py - (py - view.y) / k, w, h: view.h / k };
    this._renderMap();
  }

  /** Moves the plan by screen pixels. */
  _panBy(dx, dy) {
    const view = this._currentView();
    if (!view) return;
    const scale = this._scale();
    this._view = { ...view, x: view.x - dx / scale, y: view.y - dy / scale };
    this._applyViewBox();
  }

  // Rooms and doors as edited

  /** The room's corners, as being edited if they are. */
  _roomPolygon(name) {
    if (this._working?.room === name) return this._working.polygon;
    return (this._plan?.rooms || []).find((room) => room.name === name)?.polygon || null;
  }

  _door(id) {
    return (this._plan?.doors || []).find((door) => door.id === id);
  }

  /** A door's two floor points [x, z] on the wall of the selected room (or its first room). */
  _doorPoints(door) {
    if (this._working?.door === door.id) return this._working.points;
    const side = (door.rooms || [])[1] === this._selectedRoom ? door.room2 : door.room1;
    return (side || []).map((p) => [Number(p[0]), Number(p[2])]);
  }

  /**
   * The heatmap as SVG in floor coordinates: a square per cell colored by how long
   * people were there (square root, so short stays still show), blurred and cut to
   * the rooms.
   */
  _heatSvg(rooms) {
    const cells = this._heat?.cells || [];
    if (!cells.length) return "";
    const size = Number(this._heat.cell) || 0.25;
    const max = Math.max(...cells.map((cell) => cell[2]));
    const f = (n) => Number(n).toFixed(3);
    const squares = cells.map(([i, j, seconds]) => {
      const value = Math.sqrt(seconds / max);
      const [r, g, b] = scaleColor(HEAT_STOPS, value);
      return `<rect x="${f(i * size)}" y="${f(j * size)}" width="${f(size)}" height="${f(size)}" fill="rgb(${r},${g},${b})" fill-opacity="${(0.3 + 0.6 * value).toFixed(2)}"></rect>`;
    });
    return `
      <defs>
        <filter id="heat-blur" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="${f(size * 0.9)}"></feGaussianBlur></filter>
        <clipPath id="heat-rooms">${rooms.map((room) => `<polygon points="${svgPoints(room.polygon)}"></polygon>`).join("")}</clipPath>
      </defs>
      <g class="heat" clip-path="url(#heat-rooms)"><g filter="url(#heat-blur)">${squares.join("")}</g></g>`;
  }

  _renderSide() {
    if (this._tab === "zones") this._renderZonesSide();
    else this._renderTabSide();
  }

  _renderTabSide() {
    const side = this.shadowRoot?.querySelector(".tab-side");
    if (!side) return;
    // A list being picked from or a field being typed in isn't replaced.
    const active = this.shadowRoot.activeElement;
    if (active && ["SELECT", "INPUT"].includes(active.tagName) && active.type !== "checkbox" && side.contains(active)) {
      if (this._tab === "rooms") this._updateRoomPeople(side);
      return;
    }
    if (this._tab === "rooms") side.innerHTML = this._roomsHtml();
    else if (this._tab === "scanners") side.innerHTML = this._scannersHtml();
    else if (this._tab === "calibration") side.innerHTML = this._calHtml();
    else if (this._tab === "heatmap") side.innerHTML = this._heatHtml();
    else if (this._tab === "setup") {
      side.innerHTML = `<p class="hint">What the tracking of phones, watches and mmWave sensors works with, live.
        Problems it finds also show in <b>Settings → Repairs</b>.</p>
        <div class="debug-panel">${debugPanelHtml(this._debugData, "On the plan")}</div>`;
    }
  }

  _roomPeopleHtml(room) {
    return room.names?.length
      ? room.names.map((name) => `<b>${escapeHtml(name)}</b>`).join(", ")
      : room.occupied ? "Someone, sensed by a presence sensor" : `<span class="muted">Nobody</span>`;
  }

  _roomsHtml() {
    if (this._roomsError) return `<p class="hint">${escapeHtml(this._roomsError)}</p>`;
    const data = this._rooms;
    if (!data) return `<p class="hint">Loading…</p>`;
    if (!data.ready) return `<p class="hint">Add the Immersive Home integration under Settings → Devices &amp; services to see its rooms.</p>`;

    const areaOptions = (selected) => [
      `<option value="">No area</option>`,
      ...data.areas.map((area) => `<option value="${escapeHtml(area.area_id)}"${area.area_id === selected ? " selected" : ""}>${escapeHtml(area.name)}</option>`),
      `<option value="${NEW_AREA}">New area…</option>`,
    ].join("");

    const areaNames = new Map(data.areas.map((area) => [area.area_id, area.name]));
    // The floor plan names the rooms: after a rename it arrives before the presence data
    const presence = new Map(data.rooms.map((room) => [room.name, room]));
    const list = this._plan?.rooms
      ? this._plan.rooms.map((room) => presence.get(room.name) || { name: room.name, people: 0, names: [], area_id: null })
      : data.rooms;
    const rooms = list.length
      ? list.map((room) => {
        const selected = room.name === this._selectedRoom;
        const area = areaNames.get(room.area_id);
        return `
        <div class="room-row${selected ? " selected" : ""}" data-room-row="${escapeHtml(room.name)}">
          <div class="room-head" title="${selected ? "Close" : "Edit the room"}">
            <span class="state${room.occupied ? " occupied" : ""}"></span>
            <span class="name">${escapeHtml(room.name)}</span>
            <span class="area-label${area ? "" : " none"}">${escapeHtml(area || "No area")}</span>
            <span class="count">${Number(room.people) || 0}</span>
          </div>
          ${selected ? this._roomDetailsHtml(room, areaOptions(room.area_id)) : ""}
        </div>`;
      }).join("")
      : `<p class="hint">No rooms yet. Set up your rooms in Immersive Home while it is connected to Home Assistant.</p>`;

    return `
      <div class="heading">Rooms</div>
      ${rooms}
      ${this._selectedRoom ? "" : `<p class="hint">Select a room to rename it, choose its area, or change its walls and doors. New rooms are made in the app.</p>`}
      <div class="option">
        <label class="check"><input type="checkbox" class="assign-areas"${data.assign_areas ? " checked" : ""}> Assign areas to placed devices</label>
        <p class="hint">Devices you place in a room in the app get the room's area, if they have no area yet.</p>
      </div>`;
  }

  /** The selected room's editor: name, area, height, doors. */
  _roomDetailsHtml(room, areaOptions) {
    const shape = (this._plan?.rooms || []).find((r) => r.name === room.name);
    const doors = (this._plan?.doors || []).filter((door) => (door.rooms || []).includes(room.name));
    const doorRows = doors.map((door) => {
      const other = (door.rooms || []).find((name) => name !== room.name) || "?";
      const [a, b] = this._doorPoints(door);
      const width = a && b ? Math.hypot(b[0] - a[0], b[1] - a[1]) : 0;
      return `<div class="door-row${door.id === this._selectedDoor ? " selected" : ""}" data-door-row="${door.id}">
        <ha-icon icon="mdi:door"></ha-icon><span class="name">To ${escapeHtml(other)}</span>
        <span class="count">${Math.round(width * 100)} cm</span>
        <button class="icon" data-delete-door="${door.id}" title="Delete the door"><ha-icon icon="mdi:delete"></ha-icon></button></div>`;
    }).join("");
    return `
      <div class="room-details">
        <div class="room-people">${this._roomPeopleHtml(room)}</div>
        <label>Name <input type="text" class="room-name-input" maxlength="64" value="${escapeHtml(room.name)}"></label>
        <label>Area <select data-area-room="${escapeHtml(room.name)}">${areaOptions}</select></label>
        <label>Height <span class="with-unit"><input type="number" class="room-height" min="1" max="10" step="0.05" value="${escapeHtml(shape?.height ?? "")}"> m</span></label>
        <div class="subheading">Doors</div>
        ${doorRows || `<p class="hint">No doors yet.</p>`}
        <button class="small-button add-door${this._addingDoor ? " active" : ""}"><ha-icon icon="mdi:door-open"></ha-icon>${this._addingDoor ? "Click on a wall… (Esc to stop)" : "Add door"}</button>
        <p class="hint">On the plan, drag a corner to move it, the dot in the middle of a wall to add a corner, and right-click a corner to remove it. Drag a door's ends to make it wider, or the door to move it along the wall.</p>
        <p class="hint">Changes go to your headsets right away. A renamed room keeps its device, area and history.</p>
        ${room.device_id ? `<button class="small-button" data-device="${escapeHtml(room.device_id)}"><ha-icon icon="mdi:open-in-app"></ha-icon>Open the room's device</button>` : ""}
      </div>`;
  }

  /** Who is in each room, without replacing the lists and fields. */
  _updateRoomPeople(side) {
    for (const room of this._rooms?.rooms || []) {
      const row = [...side.querySelectorAll("[data-room-row]")].find((element) => element.dataset.roomRow === room.name);
      if (!row) continue;
      row.querySelector(".state").classList.toggle("occupied", Boolean(room.occupied));
      row.querySelector(".count").textContent = String(Number(room.people) || 0);
      const people = row.querySelector(".room-people");
      if (people) people.innerHTML = this._roomPeopleHtml(room);
    }
  }

  _heatHtml() {
    const heat = this._heat;
    const days = [[1, "Today"], [7, "Last 7 days"], [14, "Last 14 days"]];
    const people = [...new Set([...(heat?.people || []), ...(this._heatPerson ? [this._heatPerson] : [])])];
    const controls = `
      <div class="heading">Heatmap</div>
      <p class="hint">Where people spent their time, from the located phones and watches and the people mmWave sensors see.</p>
      <label>Time <select class="heat-days">${days.map(([n, label]) => `<option value="${n}"${n === this._heatDays ? " selected" : ""}>${label}</option>`).join("")}</select></label>
      <label>Who <select class="heat-person"><option value="">Everyone</option>${people.map((name) => `<option value="${escapeHtml(name)}"${name === this._heatPerson ? " selected" : ""}>${escapeHtml(name)}</option>`).join("")}</select></label>`;
    if (this._heatError) return `${controls}<p class="hint">${escapeHtml(this._heatError)}</p>`;
    if (!heat) return `${controls}<p class="hint">Loading…</p>`;

    const cells = heat.cells || [];
    let summary = `<p class="hint">Nothing recorded${this._heatDays === 1 ? " today" : " in this time"} yet.</p>`;
    if (cells.length) {
      // The time in each room, by the room each cell's middle is in
      const rooms = (this._plan?.rooms || []).filter((room) => Array.isArray(room.polygon) && room.polygon.length >= 3);
      const size = Number(heat.cell) || 0.25;
      const perRoom = new Map();
      let total = 0;
      for (const [i, j, seconds] of cells) {
        const room = rooms.find((r) => insidePolygon([(i + 0.5) * size, (j + 0.5) * size], r.polygon));
        const name = room ? room.name : "Outside the rooms";
        perRoom.set(name, (perRoom.get(name) || 0) + seconds);
        total += seconds;
      }
      const rows = [...perRoom.entries()].sort((a, b) => b[1] - a[1]).map(([name, seconds]) => `
        <div class="share"><span class="name">${escapeHtml(name)}</span><span class="bar"><span style="width:${((seconds / total) * 100).toFixed(1)}%"></span></span>
          <span class="count">${formatDuration(seconds)}</span></div>`).join("");
      summary = `
        <div class="legend"><span>Less</span><span class="scale" style="background:linear-gradient(to right, ${HEAT_STOPS.map(([, c]) => `rgb(${c.join(",")})`).join(", ")})"></span><span>More</span></div>
        <div class="subheading">Time per room</div>${rows}
        <p class="hint">Each person counts once at a time, with their most certainly located device. Together ${formatDuration(total)}.</p>`;
    }

    return `${controls}${summary}
      <div class="option">
        <label class="check"><input type="checkbox" class="heat-recording"${heat.recording ? " checked" : ""}> Record</label>
        <p class="hint">Recorded in Home Assistant for the last 14 days. Turned off, what was recorded stays until you clear it.</p>
        <button class="delete heat-clear"${cells.length || heat.people?.length ? "" : " disabled"}><ha-icon icon="mdi:delete"></ha-icon>Clear heatmap</button>
      </div>`;
  }

  async _sideChanged(event) {
    const target = event.target;
    if (target.matches("select[data-area-room]")) {
      const room = target.dataset.areaRoom;
      const message = { type: "immersive_home/rooms/set_area", room };
      if (target.value === NEW_AREA) {
        const name = window.prompt(`Name of the new area for ${room}:`, room)?.trim();
        if (!name) {
          target.blur();
          this._renderSide();
          return;
        }
        message.new_area = name;
      } else {
        message.area_id = target.value || null;
      }
      target.blur();
      await this._call(message, "change the area");
      this._renderMap();
      this._renderSide();
    } else if (target.matches(".room-name-input")) {
      const name = target.value.trim();
      if (!name || name === this._selectedRoom) {
        target.value = this._selectedRoom || "";
        return;
      }
      const bad = [...new Set([...name].filter((char) => INVALID_ROOM_CHARS.includes(char)))];
      if (bad.length) {
        this._setStatus(`A room name can't contain ${bad.join(" ")}`);
        target.value = this._selectedRoom || "";
        return;
      }
      await this._editRoom({ name }, "rename the room");
    } else if (target.matches(".room-height")) {
      const height = Number(target.value);
      if (!Number.isFinite(height) || height < 1 || height > 10) {
        this._setStatus("A room is 1 to 10 m high.");
        this._renderSide();
        return;
      }
      await this._editRoom({ height }, "change the height");
    } else if (target.matches(".scanner-height")) {
      const height = Number(target.value);
      if (!Number.isFinite(height) || height < 0 || height > 10) {
        this._setStatus("A scanner is 0 to 10 m above the floor.");
        target.blur();
        this._renderSide();
        return;
      }
      const scanner = this._scanner(this._selectedScanner);
      const position = scanner && this._scannerPosition(scanner);
      if (position) await this._placeScanner(scanner.device_id, [position[0], position[2]], height);
      else this._scannerHeight = height;
    } else if (target.matches(".scanner-facing")) {
      const degrees = Number(target.value);
      const scanner = this._scanner(this._selectedScanner);
      const position = scanner && this._scannerPosition(scanner);
      if (!Number.isFinite(degrees) || !position) {
        this._renderSide();
        return;
      }
      target.blur();
      await this._placeScanner(scanner.device_id, [position[0], position[2]], null, ((degrees % 360) + 360) % 360);
    } else if (target.matches(".cal-device")) {
      this._calDevice = target.value;
      target.blur();
    } else if (target.matches(".cal-seconds")) {
      this._calSeconds = Number(target.value) || 20;
      target.blur();
    } else if (target.matches(".cal-use")) {
      await this._call({ type: "immersive_home/calibration/use", use: target.checked }, "change the calibration");
      await this._loadCalibration();
    } else if (target.matches(".assign-areas")) {
      await this._call({ type: "immersive_home/options/set", assign_areas: target.checked }, "change the option");
    } else if (target.matches(".heat-days")) {
      this._heatDays = Number(target.value) || 7;
      target.blur();
      this._loadHeat();
    } else if (target.matches(".heat-person")) {
      this._heatPerson = target.value;
      target.blur();
      this._loadHeat();
    } else if (target.matches(".heat-recording")) {
      await this._call({ type: "immersive_home/heatmap/recording", recording: target.checked }, "change the recording");
      this._loadHeat();
    }
  }

  async _sideClicked(event) {
    const device = event.target.closest("[data-device]");
    if (device) {
      navigate(`/config/devices/device/${device.dataset.device}`);
      return;
    }
    if (event.target.closest(".cal-record")) {
      this._recordSpot();
      return;
    }
    const deleteSpot = event.target.closest("[data-delete-spot]");
    if (deleteSpot) {
      this._deleteSpot(deleteSpot.dataset.deleteSpot);
      return;
    }
    const spotRow = event.target.closest("[data-spot-row]");
    if (spotRow) {
      this._selectSpot(spotRow.dataset.spotRow === this._calSelected ? null : spotRow.dataset.spotRow);
      return;
    }
    if (event.target.closest(".cal-clear")) {
      if (!window.confirm("Forget every recorded spot, and so the calibration?")) return;
      await this._call({ type: "immersive_home/calibration/clear" }, "clear the calibration");
      await this._loadCalibration();
      return;
    }
    const scannerHead = event.target.closest(".scanner-head");
    if (scannerHead) {
      const id = scannerHead.closest("[data-scanner-row]").dataset.scannerRow;
      this._selectScanner(id === this._selectedScanner ? null : id);
      return;
    }
    if (event.target.closest(".place-scanner")) {
      this._setPlacing(!this._placing);
      return;
    }
    if (event.target.closest(".scanner-to-card")) {
      const scanner = this._scanner(this._selectedScanner);
      const card = scanner?.placed?.card;
      if (card) await this._placeScanner(scanner.device_id, [card[0], card[2]], card[1]);
      return;
    }
    if (event.target.closest(".remove-scanner")) {
      this._removeScanner(this._selectedScanner);
      return;
    }
    const turn = event.target.closest("[data-turn]");
    if (turn) {
      const scanner = this._scanner(this._selectedScanner);
      const position = scanner && this._scannerPosition(scanner);
      const facing = scanner && this._scannerFacing(scanner);
      if (position) {
        // From the ceiling onto a wall: facing +z, to be turned from there
        const degrees = (facing ? facingDegrees(facing) : 0) + Number(turn.dataset.turn);
        await this._placeScanner(scanner.device_id, [position[0], position[2]], null, ((degrees % 360) + 360) % 360);
      }
      return;
    }
    if (event.target.closest(".scanner-facing-card")) {
      const scanner = this._scanner(this._selectedScanner);
      const position = scanner && this._scannerPosition(scanner);
      if (position) await this._placeScanner(scanner.device_id, [position[0], position[2]], null, null);
      return;
    }
    const deleteDoor = event.target.closest("[data-delete-door]");
    if (deleteDoor) {
      this._deleteDoor(Number(deleteDoor.dataset.deleteDoor));
      return;
    }
    const doorRow = event.target.closest("[data-door-row]");
    if (doorRow) {
      const id = Number(doorRow.dataset.doorRow);
      this._selectedDoor = this._selectedDoor === id ? null : id;
      this._renderMap();
      this._renderSide();
      return;
    }
    if (event.target.closest(".add-door")) {
      this._setAddingDoor(!this._addingDoor);
      return;
    }
    const head = event.target.closest(".room-head");
    if (head) {
      const name = head.closest("[data-room-row]").dataset.roomRow;
      this._selectedDoor = null;
      this._addingDoor = false;
      this._selectRoom(name === this._selectedRoom ? null : name);
      return;
    }
    if (event.target.closest(".heat-clear")) {
      if (!window.confirm("Clear everything the heatmap recorded?")) return;
      await this._call({ type: "immersive_home/heatmap/clear" }, "clear the heatmap");
      this._loadHeat();
    }
  }

  _selectRoom(name) {
    if (name !== this._selectedRoom) {
      this._selectedDoor = null;
      this._addingDoor = false;
      this._setStatus("");
    }
    this._selectedRoom = name;
    this._renderMap();
    this._renderSide();
  }

  _renderZonesSide() {
    const list = this.shadowRoot?.querySelector(".list");
    if (!list) return;

    list.innerHTML = `<div class="heading">Zones</div>` + (this._zones.length
      ? this._zones.map((zone) => {
          const presence = this._presence[zone.id] || {};
          return `<button class="row${zone.id === this._selected ? " selected" : ""}" data-select="${escapeHtml(zone.id)}">
            <span class="state${presence.occupied ? " occupied" : ""}"></span>
            <span class="name">${escapeHtml(zone.name)}</span>
            <span class="count">${Number(presence.people) || 0}</span></button>`;
        }).join("")
      : `<p class="hint">No zones yet. Press <b>Draw zone</b> and drag a rectangle on the plan, around the couch or the desk.</p>`);

    const details = this.shadowRoot.querySelector(".details");
    const zone = this._selected && this._zone(this._selected);
    if (!zone) {
      details.innerHTML = this._zones.length ? `<p class="hint">Select a zone to change it.</p>` : "";
      return;
    }
    const input = details.querySelector("input");
    // Typing a name isn't interrupted by who comes and goes.
    if (input && input.dataset.zone === zone.id && this.shadowRoot.activeElement === input) {
      details.querySelector(".people").innerHTML = this._peopleHtml(zone);
      return;
    }

    const area = polygonArea(zone.polygon);
    details.innerHTML = `
      <label>Name <input type="text" maxlength="64" data-zone="${escapeHtml(zone.id)}" value="${escapeHtml(zone.name)}"></label>
      <div class="people">${this._peopleHtml(zone)}</div>
      <p class="hint">${area.toFixed(1)} m², ${zone.polygon.length} corners.
        ${area < SMALL_ZONE ? `<span class="warn">Phones and watches are only located to 1–2 m: a zone this small works best with mmWave sensors that track people (LD2450).</span>` : ""}</p>
      <p class="hint">Drag the zone to move it, a corner to move the corner, the dot in the middle of a side to add a corner. Right-click a corner to remove it.</p>
      <button class="delete"><ha-icon icon="mdi:delete"></ha-icon>Delete zone</button>`;
    const nameInput = details.querySelector("input");
    const rename = () => {
      const name = nameInput.value.trim();
      if (name && name !== zone.name) this._save(zone.id, name, zone.polygon);
    };
    nameInput.addEventListener("change", rename);
    nameInput.addEventListener("keydown", (event) => {
      if (event.key === "Enter") nameInput.blur();
      event.stopPropagation();
    });
    details.querySelector(".delete").addEventListener("click", () => this._delete(zone));
  }

  _peopleHtml(zone) {
    const names = this._presence[zone.id]?.names || [];
    return names.length
      ? `In it: ${names.map((name) => `<b>${escapeHtml(name)}</b>`).join(", ")}`
      : `<span class="muted">Nobody in it</span>`;
  }

  _setStatus(text) {
    this._status = text;
    const status = this.shadowRoot?.querySelector(".status");
    if (status) status.textContent = text;
  }

  _select(id) {
    this._selected = id;
    this._renderMap();
    this._renderSide();
  }

  _setDrawing(drawing) {
    this._drawing = drawing;
    this.shadowRoot.querySelector(".draw").classList.toggle("active", drawing);
    if (drawing) this._selected = null;
    this._renderMap();
    this._renderSide();
  }

  // Pointers: dragging a handle edits, dragging the floor pans (a click without
  // moving selects), two fingers pinch to zoom, the middle button always pans.

  _pointerDown(event) {
    if (!this._plan) return;
    this._pointers.set(event.pointerId, [event.clientX, event.clientY]);
    if (this._pointers.size === 2) {
      // A second finger: pinch, instead of what the first one started
      this._cancelDrag();
      const [a, b] = [...this._pointers.values()];
      this._pinch = { distance: Math.hypot(a[0] - b[0], a[1] - b[1]) || 1, mid: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2] };
      return;
    }
    if (this._pointers.size > 2) return;
    this._svg.setPointerCapture(event.pointerId);

    if (event.button === 1) {
      event.preventDefault();
      this._startPan(event, null);
      return;
    }
    if (event.button !== 0) return;
    event.preventDefault();

    if (this._tab === "zones") this._zonePointerDown(event);
    else if (this._tab === "rooms") this._roomPointerDown(event);
    else if (this._tab === "scanners") this._scannerPointerDown(event);
    else if (this._tab === "calibration") this._calPointerDown(event);
    else this._startPan(event, null);
    this._renderMap();
  }

  /** Pans while dragging; `click` runs instead when the pointer didn't move. */
  _startPan(event, click) {
    this._drag = { kind: "pan", last: [event.clientX, event.clientY], start: [event.clientX, event.clientY], moved: false, click };
    this._svg.classList.add("panning");
  }

  _zonePointerDown(event) {
    const floor = this._floorPoint(event);
    if (this._drawing) {
      const start = this._viewPoint(event).map(snap);
      this._drag = { kind: "draw", start, current: start };
      return;
    }
    const corner = event.target.closest("[data-corner]");
    const mid = event.target.closest("[data-mid]");
    const zoneElement = event.target.closest("[data-zone]");
    const selected = this._selected && this._zone(this._selected);

    if (selected && corner) {
      this._drag = { kind: "corner", index: Number(corner.dataset.corner), moved: false };
      this._working = { id: selected.id, polygon: selected.polygon.map((p) => [...p]) };
    } else if (selected && mid) {
      // A new corner in the middle of the side, dragged right away
      const index = Number(mid.dataset.mid) + 1;
      const polygon = selected.polygon.map((p) => [...p]);
      polygon.splice(index, 0, floor.map(snap));
      this._working = { id: selected.id, polygon };
      this._drag = { kind: "corner", index, moved: true };
    } else if (zoneElement) {
      const zone = this._zone(zoneElement.dataset.zone);
      this._select(zone.id);
      this._working = { id: zone.id, polygon: zone.polygon.map((p) => [...p]) };
      this._drag = { kind: "move", start: floor, original: zone.polygon, moved: false };
    } else {
      this._startPan(event, () => this._select(null));
    }
  }

  _roomPointerDown(event) {
    const floor = this._floorPoint(event);
    if (this._addingDoor) {
      this._startPan(event, () => this._addDoorAt(floor));
      return;
    }
    const polygon = this._selectedRoom ? this._roomPolygon(this._selectedRoom) : null;
    const corner = event.target.closest("[data-room-corner]");
    const mid = event.target.closest("[data-room-mid]");
    const doorEnd = event.target.closest("[data-door-end]");
    const doorElement = event.target.closest("[data-door]");

    if (polygon && corner) {
      this._working = { room: this._selectedRoom, polygon: polygon.map((p) => [...p]) };
      this._drag = { kind: "room-corner", index: Number(corner.dataset.roomCorner), moved: false };
    } else if (polygon && mid) {
      const index = Number(mid.dataset.roomMid) + 1;
      const points = polygon.map((p) => [...p]);
      points.splice(index, 0, this._snapCorner(floor));
      this._working = { room: this._selectedRoom, polygon: points };
      this._drag = { kind: "room-corner", index, moved: true };
    } else if (doorElement) {
      const id = Number(doorElement.dataset.door);
      const door = this._door(id);
      if (!door) return;
      const points = this._doorPoints(door).map((p) => [...p]);
      this._selectedDoor = id;
      this._working = { door: id, points };
      this._drag = doorEnd
        ? { kind: "door-end", id, end: Number(doorEnd.dataset.doorEnd.split(":")[1]), line: points.map((p) => [...p]), moved: false }
        : { kind: "door-move", id, start: floor, original: points.map((p) => [...p]), moved: false };
      this._renderSide();
    } else {
      const room = event.target.closest("[data-room]")?.dataset.room || null;
      this._startPan(event, () => {
        this._selectedDoor = null;
        this._selectRoom(room);
      });
    }
  }

  _pointerMove(event) {
    if (this._pointers.has(event.pointerId)) this._pointers.set(event.pointerId, [event.clientX, event.clientY]);
    if (this._pinch) {
      if (this._pointers.size !== 2) return;
      const [a, b] = [...this._pointers.values()];
      const distance = Math.hypot(a[0] - b[0], a[1] - b[1]) || 1;
      const mid = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
      this._panBy(mid[0] - this._pinch.mid[0], mid[1] - this._pinch.mid[1]);
      this._zoomAt(mid[0], mid[1], distance / this._pinch.distance);
      this._pinch = { distance, mid };
      return;
    }

    const drag = this._drag;
    if (!drag) return;

    if (drag.kind === "pan") {
      const [x, y] = [event.clientX, event.clientY];
      if (!drag.moved && Math.hypot(x - drag.start[0], y - drag.start[1]) < 4) return;
      drag.moved = true;
      this._panBy(x - drag.last[0], y - drag.last[1]);
      drag.last = [x, y];
      return;
    }

    const floor = this._floorPoint(event);
    if (drag.kind === "draw") {
      drag.current = this._viewPoint(event).map(snap);
    } else if (drag.kind === "corner") {
      this._working.polygon[drag.index] = floor.map(snap);
      drag.moved = true;
    } else if (drag.kind === "move") {
      const dx = snap(floor[0] - drag.start[0]);
      const dz = snap(floor[1] - drag.start[1]);
      drag.moved = drag.moved || dx !== 0 || dz !== 0;
      this._working.polygon = drag.original.map(([px, pz]) => [px + dx, pz + dz]);
    } else if (drag.kind === "scanner") {
      const point = floor.map(snap);
      drag.moved = drag.moved || Math.hypot(point[0] - drag.start[0], point[1] - drag.start[1]) > 0.02;
      this._working.point = point;
    } else if (drag.kind === "facing") {
      const dx = floor[0] - drag.center[0];
      const dz = floor[1] - drag.center[1];
      if (Math.hypot(dx, dz) > 0.05) {
        const degrees = (Math.round(facingDegrees([dx, dz]) / FACING_STEP) * FACING_STEP) % 360;
        drag.moved = drag.moved || degrees !== drag.start;
        this._working.facing = degrees;
      }
    } else if (drag.kind === "room-corner") {
      this._working.polygon[drag.index] = this._snapCorner(floor);
      drag.moved = true;
    } else if (drag.kind === "door-end") {
      // Along the wall: on the line through the door
      const [a, b] = drag.line;
      const length = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1;
      const dir = [(b[0] - a[0]) / length, (b[1] - a[1]) / length];
      const t = (floor[0] - a[0]) * dir[0] + (floor[1] - a[1]) * dir[1];
      this._working.points[drag.end] = [a[0] + dir[0] * t, a[1] + dir[1] * t];
      drag.moved = true;
    } else if (drag.kind === "door-move") {
      const [a, b] = drag.original;
      const length = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1;
      const dir = [(b[0] - a[0]) / length, (b[1] - a[1]) / length];
      const t = (floor[0] - drag.start[0]) * dir[0] + (floor[1] - drag.start[1]) * dir[1];
      this._working.points = drag.original.map(([x, z]) => [x + dir[0] * t, z + dir[1] * t]);
      drag.moved = drag.moved || Math.abs(t) > 0.01;
    }
    this._renderMap();
  }

  _pointerUp(event) {
    this._pointers.delete(event.pointerId);
    if (this._pinch) {
      if (this._pointers.size < 2) this._pinch = null;
      return;
    }
    const drag = this._drag;
    if (!drag) return;
    this._drag = null;
    this._svg.classList.remove("panning");
    if (this._svg.hasPointerCapture(event.pointerId)) this._svg.releasePointerCapture(event.pointerId);

    if (drag.kind === "pan") {
      if (!drag.moved && drag.click) drag.click();
      return;
    }

    if (drag.kind === "draw") {
      const [[x0, y0], [x1, y1]] = [drag.start, drag.current];
      this._setDrawing(false);
      if (Math.abs(x1 - x0) < MIN_ZONE_SIDE || Math.abs(y1 - y0) < MIN_ZONE_SIDE) {
        this._setStatus(`Drag a rectangle at least ${MIN_ZONE_SIDE * 100} cm wide.`);
        return;
      }
      const polygon = [[x0, y0], [x1, y0], [x1, y1], [x0, y1]].map((p) => rotate(p, -this._angle).map(snap));
      this._save(null, this._newName(), polygon);
      return;
    }

    if (drag.kind === "scanner") {
      if (drag.moved) this._placeScanner(drag.id, this._working.point);
      else this._stopEditing();
      return;
    }
    if (drag.kind === "facing") {
      if (drag.moved) this._placeScanner(drag.id, drag.center, null, this._working.facing);
      else this._stopEditing();
      return;
    }
    if (drag.kind === "room-corner") {
      if (drag.moved) this._editRoom({ polygon: this._working.polygon }, "change the room");
      else this._stopEditing();
      return;
    }
    if (drag.kind === "door-end" || drag.kind === "door-move") {
      if (drag.moved) this._saveDoor(drag.id, this._working.points);
      else this._stopEditing();
      return;
    }

    const working = this._working;
    const zone = this._zones.find((z) => z.id === working?.id);
    if (zone && drag.moved) {
      this._save(zone.id, zone.name, working.polygon);
    } else {
      this._working = null;
      this._renderMap();
    }
  }

  _stopEditing() {
    this._working = null;
    this._renderMap();
    this._renderSide();
  }

  _cancelDrag() {
    this._drag = null;
    this._working = null;
    this._svg?.classList.remove("panning");
    this._renderMap();
  }

  /**
   * Where a dragged room corner goes: onto a corner of another room close by, else
   * onto one of its walls, so rooms side by side stay side by side. Else on the
   * 5 cm grid.
   */
  _snapCorner(point) {
    const reach = this._unit * 2;
    const others = (this._plan?.rooms || []).filter((room) => room.name !== this._selectedRoom && room.polygon?.length >= 3);
    let best = null;
    for (const room of others) {
      for (const corner of room.polygon) {
        const distance = Math.hypot(point[0] - corner[0], point[1] - corner[1]);
        if (distance <= reach && (!best || distance < best.distance)) best = { point: [corner[0], corner[1]], distance };
      }
    }
    if (best) return best.point;
    for (const room of others) {
      room.polygon.forEach((a, i) => {
        const projected = projectOnSegment(point, a, room.polygon[(i + 1) % room.polygon.length]);
        if (projected.distance <= reach && (!best || projected.distance < best.distance)) best = projected;
      });
    }
    if (best) return best.point.map((v) => Math.round(v * 1000) / 1000);
    return point.map(snap);
  }

  _removeCorner(event) {
    const roomCorner = event.target.closest("[data-room-corner]");
    if (roomCorner && this._tab === "rooms") {
      event.preventDefault();
      const polygon = this._roomPolygon(this._selectedRoom);
      if (!polygon) return;
      if (polygon.length <= 3) {
        this._setStatus("A room needs at least 3 corners.");
        return;
      }
      this._editRoom({ polygon: polygon.filter((_, i) => i !== Number(roomCorner.dataset.roomCorner)) }, "remove the corner");
      return;
    }
    const corner = event.target.closest("[data-corner]");
    if (!corner || this._tab !== "zones") return;
    event.preventDefault();
    const zone = this._zone(this._selected);
    if (!zone) return;
    if (zone.polygon.length <= 3) {
      this._setStatus("A zone needs at least 3 corners.");
      return;
    }
    const polygon = zone.polygon.filter((_, i) => i !== Number(corner.dataset.corner));
    this._save(zone.id, zone.name, polygon);
  }

  _key(event) {
    const typing = event.composedPath().some((element) => ["INPUT", "SELECT", "TEXTAREA"].includes(element.tagName));
    if (typing) return;
    if (this._tab === "calibration") {
      if (event.key !== "Escape") return;
      if (this._calSelected) this._selectSpot(null);
      else if (this._calSpot && !this._calRecording) {
        this._calSpot = null;
        this._renderMap();
        this._renderSide();
      }
      return;
    }
    if (this._tab === "scanners") {
      if (event.key !== "Escape") return;
      if (this._drag) this._cancelDrag();
      else if (this._placing) this._setPlacing(false);
      else this._selectScanner(null);
      return;
    }
    if (this._tab === "rooms") {
      if (event.key === "Escape") {
        if (this._drag) this._cancelDrag();
        else if (this._addingDoor) this._setAddingDoor(false);
        else if (this._selectedDoor !== null) {
          this._selectedDoor = null;
          this._renderMap();
          this._renderSide();
        } else this._selectRoom(null);
      } else if ((event.key === "Delete" || event.key === "Backspace") && this._selectedDoor !== null) {
        this._deleteDoor(this._selectedDoor);
      }
      return;
    }
    if (this._tab !== "zones") return;
    if (event.key === "Escape") {
      if (this._drag) this._cancelDrag();
      else if (this._drawing) this._setDrawing(false);
      else this._select(null);
    } else if ((event.key === "Delete" || event.key === "Backspace") && this._selected) {
      const zone = this._zone(this._selected);
      if (zone) this._delete(zone);
    }
  }

  // Changes to the floor plan, made on top of the revision this page knows

  async _editPlan(message, what) {
    const result = await this._call({ ...message, base_revision: this._revision }, what);
    if (result === undefined || this._revision >= result.revision) {
      this._working = null;
      this._pendingRevision = null;
    } else {
      this._pendingRevision = result.revision;
    }
    return result;
  }

  async _editRoom(changes, what) {
    const room = this._selectedRoom;
    const result = await this._editPlan({ type: "immersive_home/floor_plan/edit_room", room, ...changes }, what);
    if (result?.result?.room && this._selectedRoom === room) this._selectedRoom = result.result.room;
    this._renderMap();
    this._renderSide();
  }

  async _saveDoor(id, points) {
    const message = { type: "immersive_home/floor_plan/save_door", points: points.map(([x, z]) => [Number(x.toFixed(3)), Number(z.toFixed(3))]) };
    if (id !== null && id !== undefined) message.door_id = id;
    const result = await this._editPlan(message, id === null ? "add the door" : "move the door");
    if (result?.result?.door_id !== undefined) this._selectedDoor = result.result.door_id;
    this._renderMap();
    this._renderSide();
  }

  async _deleteDoor(id) {
    const door = this._door(id);
    if (!door || !window.confirm(`Delete the door between ${(door.rooms || []).join(" and ")}?`)) return;
    await this._editPlan({ type: "immersive_home/floor_plan/delete_door", door_id: id }, "delete the door");
    if (this._selectedDoor === id) this._selectedDoor = null;
    this._renderMap();
    this._renderSide();
  }

  _setAddingDoor(adding) {
    this._addingDoor = adding;
    this._setStatus(adding ? `Click on the wall of ${this._selectedRoom} where the door goes.` : "");
    this._renderMap();
    this._renderSide();
  }

  /** A new door on the selected room's wall closest to `floor`, NEW_DOOR_WIDTH wide. */
  _addDoorAt(floor) {
    const polygon = this._roomPolygon(this._selectedRoom);
    if (!polygon) return;
    let best = null;
    polygon.forEach((a, i) => {
      const b = polygon[(i + 1) % polygon.length];
      const projected = projectOnSegment(floor, a, b);
      if (!best || projected.distance < best.distance) best = { ...projected, a, b };
    });
    if (!best || best.distance > Math.max(0.6, this._unit * 4)) {
      this._setStatus(`Click on a wall of ${this._selectedRoom}, where the door goes.`);
      return;
    }
    const width = Math.min(NEW_DOOR_WIDTH, best.length - 0.1);
    if (width < MIN_DOOR_WIDTH) {
      this._setStatus("This wall is too short for a door.");
      return;
    }
    const along = clamp(best.t * best.length, width / 2, best.length - width / 2);
    const dir = [(best.b[0] - best.a[0]) / best.length, (best.b[1] - best.a[1]) / best.length];
    const at = (d) => [best.a[0] + dir[0] * d, best.a[1] + dir[1] * d];
    this._addingDoor = false;
    this._saveDoor(null, [at(along - width / 2), at(along + width / 2)]);
  }

  // Scanners: the Bluetooth scanners Bermuda measures distances to, placed where they
  // are. A scanner is a device placed on the floor plan (discovery.py); placing one
  // here moves its device card's marker, or gives it a small card of its own
  // (plan_edits.place_device).

  async _loadScanners() {
    if (!this._hass) return;
    try {
      const result = await this._hass.callWS({ type: "immersive_home/scanners/list" });
      this._scanners = Array.isArray(result?.scanners) ? result.scanners : [];
      this._scannersError = null;
    } catch (err) {
      this._scannersError = `Could not load the scanners: ${err?.message || err?.code || err}`;
    }
    if (this._working?.scanner !== undefined && !this._drag && this._pendingRevision === null) this._working = null;
    if (this._selectedScanner && !(this._scanners || []).some((scanner) => scanner.device_id === this._selectedScanner)) {
      this._selectedScanner = null;
      this._placing = false;
    }
    if (this._tab === "scanners") {
      this._renderMap();
      this._renderSide();
    }
  }

  _scanner(id) {
    return (this._scanners || []).find((scanner) => scanner.device_id === id) || null;
  }

  /** Where the scanner is drawn [x, y, z], as dragged while it is; null if not placed. */
  _scannerPosition(scanner) {
    if (this._working?.scanner === scanner.device_id) {
      const y = scanner.placed ? scanner.placed.position[1] : this._newSensorHeight(scanner);
      return [this._working.point[0], y, this._working.point[1]];
    }
    return scanner.placed ? scanner.placed.position.map(Number) : null;
  }

  /** The way an mmWave sensor faces [x, z], as turned while it is; null if it looks
   * down from the ceiling, or isn't placed. */
  _scannerFacing(scanner) {
    if (this._working?.scanner === scanner.device_id && this._working.facing != null) return facingVector(this._working.facing);
    return scanner.placed?.facing || null;
  }

  _roomAt(point) {
    return (this._plan?.rooms || []).find((room) => room.polygon?.length >= 3 && insidePolygon(point, room.polygon)) || null;
  }

  _scannersSvg(angle, u) {
    const f = (n) => Number(n).toFixed(3);
    const sensors = (this._scanners || []).flatMap((scanner) => {
      const position = this._scannerPosition(scanner);
      if (!position) return [];
      const [x, , z] = position;
      const selected = scanner.device_id === this._selectedScanner;
      // Marked away from its card: where the card is, joined to the scanner
      let card = "";
      const at = scanner.placed?.card;
      if (at && Math.hypot(at[0] - x, at[2] - z) > 0.05) {
        card = `<line class="scanner-link" x1="${f(at[0])}" y1="${f(at[2])}" x2="${f(x)}" y2="${f(z)}"></line>
          <rect class="scanner-card" x="${f(at[0] - u * 0.8)}" y="${f(at[2] - u * 0.8)}" width="${f(u * 1.6)}" height="${f(u * 1.6)}"><title>Its card in the app</title></rect>`;
      }
      // mmWave sensors: what they cover, as far as they reach and cut to the rooms, as
      // the tracking takes it (sensors.py); turned by the handle in front of them
      let wedge = "";
      let live = "";
      const facing = scanner.mmwave && this._scannerFacing(scanner);
      if (facing) {
        const [fx, fz] = facing;
        const reach = scanner.mmwave.kind === "targets" ? MMWAVE_TARGET_REACH : MMWAVE_REACH;
        const arc = [];
        for (let a = -MMWAVE_HALF_ANGLE; a <= MMWAVE_HALF_ANGLE; a += 7.5) {
          const c = Math.cos((a * Math.PI) / 180);
          const s = Math.sin((a * Math.PI) / 180);
          arc.push(`${f(x + (fx * c - fz * s) * reach)},${f(z + (fz * c + fx * s) * reach)}`);
        }
        // The handle stays as far out on screen at any zoom, but not beyond the reach
        const r = Math.min(u * 9, reach);
        const tip = [x + fx * r, z + fz * r];
        wedge = `<polygon class="scanner-wedge" clip-path="url(#${this._sensorClip})" points="${f(x)},${f(z)} ${arc.join(" ")}"><title>What it covers: ${reach} m, ±${MMWAVE_HALF_ANGLE}°</title></polygon>
          ${selected ? `<line class="scanner-facing-line" x1="${f(x)}" y1="${f(z)}" x2="${f(tip[0])}" y2="${f(tip[1])}"></line>
          <circle class="scanner-facing-handle" data-facing-handle="${escapeHtml(scanner.device_id)}" cx="${f(tip[0])}" cy="${f(tip[1])}" r="${f(u * 1.2)}"><title>Drag to turn it</title></circle>` : ""}`;

        // What a selected sensor that tracks people sees right now, where it would be
        // with the sensor placed and turned as drawn
        if (selected) {
          live = this._livePoints(scanner).map(([px, py]) => {
            const hx = x + fx * py - fz * px;
            const hz = z + fz * py + fx * px;
            return `<circle class="scanner-live" cx="${f(hx)}" cy="${f(hz)}" r="${f(Math.max(u * 1.3, 0.12))}"><title>Someone it sees now</title></circle>`;
          }).join("");
        }
      } else if (scanner.mmwave?.kind === "presence" && scanner.placed) {
        // On the ceiling: a circle below it
        wedge = `<circle class="scanner-wedge" clip-path="url(#${this._sensorClip})" cx="${f(x)}" cy="${f(z)}" r="${MMWAVE_CEILING_REACH}"></circle>`;
      }
      const active = scanner.hears || scanner.mmwave?.sees;
      return [`<g class="scanner${scanner.mmwave ? " mmwave" : ""}${selected ? " selected" : ""}${active ? "" : " silent"}" data-scanner="${escapeHtml(scanner.device_id)}">
        ${card}
        ${wedge}
        <circle class="scanner-reach" cx="${f(x)}" cy="${f(z)}" r="${f(u * 2.6)}"></circle>
        <circle class="scanner-dot" cx="${f(x)}" cy="${f(z)}" r="${f(u * 1.4)}"><title>${escapeHtml(scanner.name)}: drag to move it</title></circle>
        <text class="scanner-name" transform="translate(${f(x)} ${f(z)}) rotate(${-angle})" y="${f(u * 4.4)}" style="font-size:${f(u * 1.9)}px">${escapeHtml(scanner.name)}</text>
        ${live}
      </g>`];
    });
    // The sensors don't see through walls: their areas are cut to the rooms.
    const clip = `<clipPath id="${this._sensorClip}">${(this._plan?.rooms || []).map((room) => `<polygon points="${svgPoints(room.polygon)}"></polygon>`).join("")}</clipPath>`;
    return clip + sensors.join("");
  }

  /** The points a sensor that tracks people sees right now, [x to its right, y out of
   * its front] in meters, from its target entities' states as TargetSensor reads them;
   * its x reversed when its calibration found it mirrored. */
  _livePoints(scanner) {
    const targets = scanner.mmwave?.targets;
    if (!targets || !this._hass) return [];
    const meters = (entityId) => {
      const state = this._hass.states[entityId];
      const value = Number(state?.state);
      if (!state || state.state === "" || !Number.isFinite(value)) return null;
      return value * ({ mm: 0.001, cm: 0.01, m: 1 }[state.attributes?.unit_of_measurement] ?? 0.001);
    };
    const points = [];
    for (const [xEntity, yEntity] of targets) {
      const x = meters(xEntity);
      const y = meters(yEntity);
      // 0, 0 is a target it doesn't track
      if (x === null || y === null || (Math.abs(x) < 1e-3 && Math.abs(y) < 1e-3)) continue;
      points.push([scanner.mmwave.mirrored ? -x : x, y]);
    }
    return points;
  }

  _scannersHtml() {
    const intro = `<div class="heading">Sensors</div>
      <p class="hint">The Bluetooth scanners Bermuda measures distances to, like ESPHome Bluetooth proxies, and the mmWave sensors. Phones and watches are located from their distances to the placed scanners, people from what the mmWave sensors see, so place each where it is and turn mmWave sensors the way they face.</p>`;
    if (this._scannersError) return `${intro}<p class="hint">${escapeHtml(this._scannersError)}</p>`;
    if (!this._scanners) return `${intro}<p class="hint">Loading…</p>`;
    if (!this._scanners.length) {
      return `${intro}<p class="hint">No sensors yet. Install Bermuda and enable its <b>Distance to</b> sensors of your phones and watches, one per scanner. mmWave sensors show up once they have a presence or occupancy sensor, or target x and y sensors (LD2450).</p>`;
    }

    const rows = this._scanners.map((scanner) => {
      if (!scanner.device_id) {
        return `<div class="room-row scanner-row missing">
          <div class="room-head"><span class="state"></span><span class="name">${escapeHtml(scanner.name)}</span><span class="area-label none">No device</span></div>
          <p class="hint">No device is named like this scanner: was it renamed after Bermuda made its sensors? Rename it back, or reload Bermuda.</p></div>`;
      }
      const selected = scanner.device_id === this._selectedScanner;
      const position = this._scannerPosition(scanner);
      const room = position ? this._roomAt([position[0], position[2]]) : null;
      const where = position ? escapeHtml(room?.name || "Outside the rooms") : "Not placed";
      return `<div class="room-row scanner-row${selected ? " selected" : ""}" data-scanner-row="${escapeHtml(scanner.device_id)}">
        <div class="room-head scanner-head" title="${selected ? "Close" : "Place it"}">
          <span class="state${position ? " occupied" : ""}"></span>
          <span class="name">${escapeHtml(scanner.name)}</span>
          <span class="area-label${position ? "" : " none"}">${where}</span>
          ${scanner.bluetooth !== false ? `<span class="count" title="Phones and watches it hears now"><ha-icon icon="mdi:bluetooth"></ha-icon>${Number(scanner.hears) || 0}</span>` : ""}
          ${scanner.mmwave ? `<span class="count" title="${scanner.mmwave.kind === "presence" ? "Whether it sees someone now" : "People it sees now"}"><ha-icon icon="mdi:radar"></ha-icon>${Number(scanner.mmwave.sees) || 0}</span>` : ""}
        </div>
        ${selected ? this._scannerDetailsHtml(scanner, position) : ""}
      </div>`;
    }).join("");

    const unplaced = this._scanners.filter((scanner) => scanner.device_id && !scanner.placed).length;
    return `${intro}${rows}
      <p class="hint">${unplaced ? `${unplaced} not placed yet. ` : ""}The numbers are how many phones and watches each scanner hears now, and how many people each mmWave sensor sees.</p>`;
  }

  _scannerDetailsHtml(scanner, position) {
    const height = position ? position[1] : this._newSensorHeight(scanner);
    const how = scanner.placed?.how;
    const hears = Number(scanner.hears) || 0;
    let where = `<p class="hint">Click on the plan where it is.</p>`;
    if (how === "card") where = `<p class="hint">At its card in the app. Drag it on the plan to move it: its card stays where it hangs, a marker in the app shows where the sensor is.</p>`;
    else if (how === "marker") where = `<p class="hint">Away from its card in the app, at its marker. Drag it on the plan to move it.</p>`;
    else if (how === "entity") where = `<p class="hint">Placed in the app through one of its entities. Drag it on the plan to move it: it then gets a card of its own.</p>`;

    const lines = [];
    if (scanner.bluetooth !== false) {
      lines.push(hears ? `Hears ${hears} phone${hears === 1 ? "" : "s"} or watch${hears === 1 ? "" : "es"} now.` : `Hears no phone or watch now: are its <b>Distance to</b> sensors enabled in Bermuda?`);
    }
    let facing = "";
    if (scanner.mmwave) {
      const sees = Number(scanner.mmwave.sees) || 0;
      lines.push(scanner.mmwave.kind === "presence"
        ? `mmWave presence sensor: ${sees ? "sees someone now" : "sees nobody now"}.`
        : `mmWave sensor that tracks people: sees ${sees ? sees : "nobody"}${sees ? (sees === 1 ? " person" : " people") : ""} now.`);
      const vector = position && this._scannerFacing(scanner);
      if (vector) {
        const degrees = Math.round(facingDegrees(vector));
        facing = `
          <label>Facing <span class="with-unit"><input type="number" class="scanner-facing" step="${FACING_STEP}" value="${degrees}"> °</span></label>
          <div class="scanner-turn">
            <button class="small-button" data-turn="-90" title="A quarter turn"><ha-icon icon="mdi:rotate-left-variant"></ha-icon>90°</button>
            <button class="small-button" data-turn="-15"><ha-icon icon="mdi:rotate-left"></ha-icon>15°</button>
            <button class="small-button" data-turn="15"><ha-icon icon="mdi:rotate-right"></ha-icon>15°</button>
            <button class="small-button" data-turn="90" title="A quarter turn"><ha-icon icon="mdi:rotate-right-variant"></ha-icon>90°</button>
          </div>
          <p class="hint">${scanner.placed?.facing_set ? "Turned here." : "Faces the way its card in the app faces."} Drag the handle in front of it to turn it the way it looks into the room. The Calibration tab can then find out exactly.</p>
          ${scanner.mmwave.targets ? `<p class="hint">The orange dots are the people it sees right now. Stand in front of it alone, then move and turn it until your dot is where you stand.${scanner.mmwave.mirrored ? " Its x is reversed, as its calibration found." : ""}</p>` : ""}
          ${scanner.mmwave.calibrated ? `<p class="hint">The tracking places it by its calibration, not here. Moving it more than 0.75 m or turning it more than 30° here sets the calibration's spots aside; record new ones then.</p>` : ""}
          ${scanner.placed?.facing_set && scanner.placed?.card ? `<button class="small-button scanner-facing-card"><ha-icon icon="mdi:card-outline"></ha-icon>Face like its card</button>` : ""}`;
      } else if (position) {
        facing = `<p class="hint">Its card in the app looks down: it counts as mounted on the ceiling.</p>
          <button class="small-button" data-turn="0"><ha-icon icon="mdi:wall-sconce-flat"></ha-icon>On a wall instead</button>`;
      }
    }
    return `
      <div class="room-details">
        ${lines.map((line) => `<p class="hint">${line}</p>`).join("")}
        ${where}
        ${position ? "" : `<button class="small-button place-scanner${this._placing ? " active" : ""}"><ha-icon icon="mdi:map-marker-plus"></ha-icon>${this._placing ? "Click on the plan… (Esc to stop)" : "Place on the plan"}</button>`}
        <label>Height above the floor <span class="with-unit"><input type="number" class="scanner-height" min="0" max="10" step="0.1" value="${escapeHtml(Number(height).toFixed(2).replace(/\.?0+$/, ""))}"> m</span></label>
        ${facing}
        ${how === "marker" ? `<button class="small-button scanner-to-card"><ha-icon icon="mdi:card-outline"></ha-icon>Back at its card</button>` : ""}
        ${scanner.placed?.card ? `<button class="delete remove-scanner"><ha-icon icon="mdi:delete"></ha-icon>Remove its card</button>` : ""}
        <button class="small-button" data-device="${escapeHtml(scanner.device_id)}"><ha-icon icon="mdi:open-in-app"></ha-icon>Open the device</button>
      </div>`;
  }

  _selectScanner(id) {
    if (id !== this._selectedScanner) {
      this._setStatus("");
      this._working = null;
    }
    this._selectedScanner = id;
    // A scanner not placed yet is placed with the next click on the plan.
    const scanner = id && this._scanner(id);
    this._placing = Boolean(scanner && !scanner.placed);
    if (this._placing) this._setStatus(`Click on the plan where ${scanner.name} is.`);
    this._renderMap();
    this._renderSide();
  }

  _setPlacing(placing) {
    this._placing = placing;
    const scanner = this._scanner(this._selectedScanner);
    this._setStatus(placing && scanner ? `Click on the plan where ${scanner.name} is.` : "");
    this._renderMap();
    this._renderSide();
  }

  _scannerPointerDown(event) {
    const floor = this._floorPoint(event);
    if (this._placing && this._selectedScanner) {
      const id = this._selectedScanner;
      this._startPan(event, () => this._placeScanner(id, floor.map(snap)));
      return;
    }
    const handle = event.target.closest("[data-facing-handle]");
    const turned = handle && this._scanner(handle.dataset.facingHandle);
    if (turned) {
      const position = this._scannerPosition(turned);
      const start = Math.round(facingDegrees(this._scannerFacing(turned)));
      this._working = { scanner: turned.device_id, point: [position[0], position[2]], facing: start };
      this._drag = { kind: "facing", id: turned.device_id, center: [position[0], position[2]], start, moved: false };
      return;
    }
    const element = event.target.closest("[data-scanner]");
    const scanner = element && this._scanner(element.dataset.scanner);
    if (scanner) {
      const position = this._scannerPosition(scanner);
      if (scanner.device_id !== this._selectedScanner) this._selectScanner(scanner.device_id);
      this._working = { scanner: scanner.device_id, point: [position[0], position[2]] };
      this._drag = { kind: "scanner", id: scanner.device_id, start: [position[0], position[2]], moved: false };
      return;
    }
    this._startPan(event, () => this._selectScanner(null));
  }

  /** How high a sensor not placed yet goes. */
  _newSensorHeight(scanner) {
    return scanner?.mmwave && this._scannerHeight === SCANNER_HEIGHT ? MMWAVE_HEIGHT : this._scannerHeight;
  }

  /** Places the sensor at the floor point [x, z], at its height. facing: the angle it
   * faces in degrees, null for the way its card faces, undefined to keep it. */
  async _placeScanner(id, point, height = null, facing = undefined) {
    const scanner = this._scanner(id);
    if (!scanner) return;
    if (!this._roomAt(point)) {
      this._setStatus("Place it inside a room.");
      this._working = null;
      this._renderMap();
      return;
    }
    const y = height ?? (scanner.placed ? Number(scanner.placed.position[1]) : this._newSensorHeight(scanner));
    this._placing = false;
    this._working = { scanner: id, point, ...(facing != null ? { facing } : {}) };
    this._renderMap();
    const position = [point[0], y, point[1]].map((v) => Number(Number(v).toFixed(3)));
    const message = { type: "immersive_home/floor_plan/place_device", device_id: id, position };
    if (facing !== undefined) message.facing = facing === null ? null : Number(Number(facing).toFixed(1));
    const result = await this._editPlan(message, facing === undefined ? `place ${scanner.name}` : `turn ${scanner.name}`);
    if (result === undefined) this._working = null;
    await this._loadScanners();
  }

  async _removeScanner(id) {
    const scanner = this._scanner(id);
    if (!scanner || !window.confirm(`Remove the card of ${scanner.name} from the floor plan, in the headsets too? It is no longer used to locate people then.`)) return;
    await this._editPlan({ type: "immersive_home/floor_plan/remove_device", device_id: id }, `remove ${scanner.name}`);
    await this._loadScanners();
  }

  // The meter grid: in the house frame, a line every meter (every 5 m only when
  // meters would be too close on screen), every 5 m stronger.

  _gridSvg(rooms, u) {
    const points = rooms.flatMap((room) => room.polygon);
    if (!points.length) return "";
    const pixelsPerMeter = 7 / u;
    const step = pixelsPerMeter >= GRID_MIN_PIXELS ? 1 : 5;
    const xs = points.map((p) => Number(p[0]));
    const zs = points.map((p) => Number(p[1]));
    // Reaches past the house, for panning and zooming out
    const pad = Math.max(Math.max(...xs) - Math.min(...xs), Math.max(...zs) - Math.min(...zs), 4);
    const [x0, x1] = [Math.floor((Math.min(...xs) - pad) / 5) * 5, Math.ceil((Math.max(...xs) + pad) / 5) * 5];
    const [z0, z1] = [Math.floor((Math.min(...zs) - pad) / 5) * 5, Math.ceil((Math.max(...zs) + pad) / 5) * 5];
    const lines = [];
    for (let x = x0; x <= x1; x += step) lines.push(`<line class="${x % 5 === 0 ? "major" : "minor"}" x1="${x}" y1="${z0}" x2="${x}" y2="${z1}"></line>`);
    for (let z = z0; z <= z1; z += step) lines.push(`<line class="${z % 5 === 0 ? "major" : "minor"}" x1="${x0}" y1="${z}" x2="${x1}" y2="${z}"></line>`);
    this._gridStep = step;
    return `<g class="grid">${lines.join("")}</g>`;
  }

  // Calibration: spots where someone stood with a tracked device while its distances
  // were recorded (immersive_home/calibration/*, calibration.py)

  async _loadCalibration() {
    if (!this._hass) return;
    try {
      this._cal = await this._hass.callWS({ type: "immersive_home/calibration/get" });
      this._calError = null;
      // "" records for the mmWave sensors only, without a tracked device
      const devices = this._cal.devices || [];
      const mmwaveOnly = this._calDevice === "" && (this._cal.mmwave_sensors || []).length;
      if (!mmwaveOnly && !devices.some((device) => device.id === this._calDevice)) {
        this._calDevice = devices[0]?.id ?? ((this._cal.mmwave_sensors || []).length ? "" : null);
      }
      if (this._calSelected && !this._cal.spots.some((spot) => spot.id === this._calSelected)) this._calSelected = null;
    } catch (err) {
      this._calError = `Could not load the calibration: ${err?.message || err?.code || err}`;
    }
    // Recorded from another page, or this one was reloaded meanwhile: look again soon
    clearTimeout(this._calPoll);
    if (this._cal?.recording && !this._calRecording && this._tab === "calibration") {
      this._calPoll = setTimeout(() => this._loadCalibration(), 2000);
    }
    if (this._tab === "calibration") {
      this._renderMap();
      this._renderSide();
    }
  }

  _calSvg(angle, u) {
    const cal = this._cal;
    if (!cal) return "";
    const f = (n) => Number(n).toFixed(3);
    const label = (x, z, text, dy, cls) =>
      `<text class="${cls}" transform="translate(${f(x)} ${f(z)}) rotate(${-angle})" y="${f(dy)}" style="font-size:${f(u * 1.8)}px">${escapeHtml(text)}</text>`;
    const scanners = (cal.scanners || []).map((scanner) => {
      const [x, , z] = scanner.position;
      return `<g class="cal-scanner"><rect x="${f(x - u)}" y="${f(z - u)}" width="${f(u * 2)}" height="${f(u * 2)}"></rect>${label(x, z, scanner.name, u * 3.6, "cal-scanner-name")}</g>`;
    }).join("");
    // mmWave sensors that track people: where the card places them (grey) and where the
    // spots put them (green), a wedge pointing the way they face
    const wedge = (pose, cls) => {
      if (!pose?.facing) return "";
      const [x, z] = pose.position;
      const [fx, fz] = pose.facing;
      const r = u * 3.2;
      const side = Math.tan((30 * Math.PI) / 180);
      const corner = (s) => `${f(x + (fx - fz * s) * r)},${f(z + (fz + fx * s) * r)}`;
      return `<polygon class="cal-mmwave ${cls}" points="${f(x)},${f(z)} ${corner(side)} ${corner(-side)}"></polygon>
        <circle class="cal-mmwave-dot ${cls}" cx="${f(x)}" cy="${f(z)}" r="${f(u * 0.8)}"></circle>`;
    };
    const mmwaveResults = cal.evaluation?.mmwave || [];
    const mmwave = mmwaveResults.map((sensor) => {
      const placed = sensor.placed;
      const fitted = sensor.fit;
      const [px, pz] = placed.position;
      const moved = fitted ? `<line class="cal-miss after" x1="${f(px)}" y1="${f(pz)}" x2="${f(fitted.position[0])}" y2="${f(fitted.position[1])}"></line>` : "";
      return `<g class="cal-mmwave-sensor${sensor.applied ? "" : " unused"}">${wedge(placed, "before")}${moved}${fitted ? wedge(fitted, "after") : ""}
        ${label(px, pz, sensor.name, -u * 2.6, "cal-scanner-name")}</g>`;
    }).join("");
    const evaluation = cal.evaluation?.spots || {};
    const spots = cal.spots.map((spot, i) => {
      const [x, z] = spot.position;
      const result = evaluation[spot.id] || {};
      const estimate = (point, cls) => point
        ? `<line class="cal-miss ${cls}" x1="${f(x)}" y1="${f(z)}" x2="${f(point[0])}" y2="${f(point[1])}"></line><circle class="cal-estimate ${cls}" cx="${f(point[0])}" cy="${f(point[1])}" r="${f(u * 0.9)}"></circle>`
        : "";
      // Where each mmWave sensor saw the person: squares, as told apart from Bluetooth
      const seen = (point, cls) => point
        ? `<line class="cal-miss ${cls}" x1="${f(x)}" y1="${f(z)}" x2="${f(point[0])}" y2="${f(point[1])}"></line><rect class="cal-estimate ${cls}" x="${f(point[0] - u * 0.8)}" y="${f(point[1] - u * 0.8)}" width="${f(u * 1.6)}" height="${f(u * 1.6)}"></rect>`
        : "";
      const mmwaveSeen = mmwaveResults.map((sensor) => {
        const entry = sensor.results?.[spot.id];
        return entry ? `${seen(entry.before, "before")}${seen(entry.after, "after")}` : "";
      }).join("");
      return `<g class="cal-spot${spot.id === this._calSelected ? " selected" : ""}" data-spot="${escapeHtml(spot.id)}">
        ${estimate(result.before, "before")}${estimate(result.after, "after")}${mmwaveSeen}
        <circle class="cal-spot-dot" cx="${f(x)}" cy="${f(z)}" r="${f(u * 1.6)}"><title>Spot ${i + 1}: ${escapeHtml(spot.device_name || "mmWave sensors only")}</title></circle>
        <text class="cal-spot-number" transform="translate(${f(x)} ${f(z)}) rotate(${-angle})" dy="0.35em" style="font-size:${f(u * 1.8)}px">${i + 1}</text>
      </g>`;
    }).join("");
    let here = "";
    const pending = this._calRecording?.position || cal.recording?.position || this._calSpot;
    if (pending) {
      const [x, z] = pending;
      const r = u * 2.2;
      here = `<g class="cal-here${this._calRecording || cal.recording ? " recording" : ""}">
        <circle cx="${f(x)}" cy="${f(z)}" r="${f(r)}"></circle>
        <line x1="${f(x - r * 1.6)}" y1="${f(z)}" x2="${f(x + r * 1.6)}" y2="${f(z)}"></line>
        <line x1="${f(x)}" y1="${f(z - r * 1.6)}" x2="${f(x)}" y2="${f(z + r * 1.6)}"></line></g>`;
    }
    return `${scanners}${mmwave}${spots}${here}`;
  }

  _calHtml() {
    const intro = `<div class="heading">Calibration</div>
      <p class="hint">Teaches the tracking how your scanners, walls and phones really behave, and where your mmWave sensors really are and face. Stand still with a tracked phone or watch, click on the plan where you stand, and record. Do it at 5 or more spots spread over your rooms.</p>`;
    if (this._calError) return `${intro}<p class="hint">${escapeHtml(this._calError)}</p>`;
    const cal = this._cal;
    if (!cal) return `${intro}<p class="hint">Loading…</p>`;

    const devices = cal.devices || [];
    const mmwaveSensors = cal.mmwave_sensors || [];
    const recording = this._calRecording || (cal.recording ? { seconds: cal.recording.seconds } : null);
    const room = this._calSpot ? this._roomAt(this._calSpot) : null;
    let form;
    if (!devices.length && !mmwaveSensors.length) {
      form = `<p class="hint">No placed scanner measures a phone or watch yet. Place your scanners on the <b>Sensors</b> tab and enable Bermuda's <b>Distance to</b> sensors first. mmWave sensors that track people (LD2450) are calibrated here too once they are placed on a wall, facing into the room, on the <b>Sensors</b> tab or in the app.</p>`;
    } else if (recording) {
      form = `<div class="cal-progress"><span style="width:${this._calProgress()}%"></span></div>
        <p class="hint"><b>Recording…</b> Stand still at the spot${this._calDevice || cal.recording?.device ? ", holding the device as you usually carry it" : ""}.${mmwaveSensors.length ? " Nobody else should be in front of the mmWave sensors." : ""}</p>`;
    } else {
      const options = devices.map((device) => `<option value="${escapeHtml(device.id)}"${device.id === this._calDevice ? " selected" : ""}>${escapeHtml(device.name)}</option>`);
      if (mmwaveSensors.length) options.push(`<option value=""${this._calDevice === "" ? " selected" : ""}>None, mmWave sensors only</option>`);
      form = `
        ${mmwaveSensors.length ? `<p class="hint">${escapeHtml(mmwaveSensors.map((s) => s.name).join(", "))} ${mmwaveSensors.length === 1 ? "is" : "are"} read at every spot too: stand where ${mmwaveSensors.length === 1 ? "it sees" : "they see"} you, alone.</p>` : ""}
        <label>Device <select class="cal-device">${options.join("")}</select></label>
        <label>Record for <select class="cal-seconds">${[20, 40, 60].map((s) => `<option value="${s}"${s === this._calSeconds ? " selected" : ""}>${s} seconds</option>`).join("")}</select></label>
        <p class="hint">${this._calSpot
          ? `Spot: <b>${escapeHtml(room?.name || "?")}</b>, ${this._calSpot.map((v) => v.toFixed(2)).join(", ")} m. Click elsewhere to move it.`
          : "Click on the plan where you stand."}</p>
        <button class="small-button cal-record"${this._calSpot && (this._calDevice || (this._calDevice === "" && mmwaveSensors.length)) ? "" : " disabled"}><ha-icon icon="mdi:record-circle-outline"></ha-icon>Record here</button>`;
    }

    const evaluation = cal.evaluation;
    const spotsResult = evaluation?.spots || {};
    const mmwaveResults = evaluation?.mmwave || [];
    const meters = (value) => (value === null || value === undefined ? "–" : `${Number(value).toFixed(1)} m`);
    const rows = cal.spots.map((spot, i) => {
      const result = spotsResult[spot.id] || {};
      const where = this._roomAt(spot.position)?.name || "?";
      // A spot without a device shows how far off the mmWave sensors put it
      const seen = mmwaveResults.map((sensor) => sensor.results?.[spot.id]).filter((entry) => entry?.error_before !== undefined);
      const mean = (key) => seen.reduce((sum, entry) => sum + entry[key], 0) / seen.length;
      let error;
      if (result.error_before !== undefined) {
        error = `<span class="cal-error" title="How far off the spot is located, without → with the calibration">${meters(result.error_before)}${result.error_after !== undefined ? ` → ${meters(result.error_after)}` : ""}</span>`;
      } else if (!spot.device && seen.length) {
        const after = seen.every((entry) => entry.error_after !== undefined);
        error = `<span class="cal-error" title="How far off the mmWave sensors put the spot, without → with the calibration">${meters(mean("error_before"))}${after ? ` → ${meters(mean("error_after"))}` : ""}</span>`;
      } else {
        error = `<span class="cal-error muted">${spot.device ? "not heard" : "not seen"}</span>`;
      }
      const counts = [];
      if (spot.device) counts.push(`<span class="count" title="Scanners that heard it">${spot.heard}/${spot.scanners}</span>`);
      if (spot.mmwave) {
        const crowded = spot.mmwave_crowded ? `, ${spot.mmwave_crowded} saw more than one person` : "";
        counts.push(`<span class="count" title="mmWave sensors that saw you alone${crowded}"><ha-icon icon="mdi:radar"></ha-icon>${spot.mmwave_seen}/${spot.mmwave}</span>`);
      }
      return `<div class="cal-row${spot.id === this._calSelected ? " selected" : ""}" data-spot-row="${escapeHtml(spot.id)}">
        <span class="spot-number">${i + 1}</span>
        <span class="name">${escapeHtml(where)}<span class="muted"> · ${escapeHtml(spot.device_name || "mmWave only")}</span></span>
        ${counts.join("")}
        ${error}
        <button class="icon" data-delete-spot="${escapeHtml(spot.id)}" title="Delete the spot"><ha-icon icon="mdi:delete"></ha-icon></button></div>`;
    }).join("");

    let results = "";
    const bleSpots = cal.spots.filter((spot) => spot.device).length;
    const needed = (cal.min_spots || 3) - bleSpots;
    if (!devices.length && !bleSpots) {
      results = "";
    } else if (needed > 0) {
      results = `<p class="hint">Record ${needed} more spot${needed === 1 ? "" : "s"} with a phone or watch to calibrate the Bluetooth tracking.</p>`;
    } else if (evaluation && evaluation.wall_loss !== null) {
      const db = (value) => `${value > 0 ? "+" : ""}${Number(value).toFixed(1)} dB`;
      results = `
        <div class="subheading">Result</div>
        ${evaluation.error_before !== null && evaluation.error_after !== null
          ? `<p class="cal-summary">The spots are located <b>${meters(evaluation.error_before)}</b> off on average without the calibration, <b>${meters(evaluation.error_after)}</b> with it.</p>
             <p class="hint">${evaluation.left_out ? "Each spot is located with a calibration made from the other spots, as a new spot would be." : "Measured on the spots the calibration is made from: record more spots for a fair measure."}</p>`
          : ""}
        <div class="cal-table">
          <span>Walls</span><span>${Number(evaluation.wall_loss).toFixed(1)} dB each <span class="muted">(default 5)</span></span>
          ${evaluation.scanner_offsets.map((s) => `<span>${escapeHtml(s.name)}</span><span>${db(s.offset)}</span>`).join("")}
          ${evaluation.device_offsets.map((d) => `<span>${escapeHtml(d.name)}</span><span>${db(d.offset)}</span>`).join("")}
        </div>
        <p class="hint">A scanner with + hears louder than the others, a device with + sends louder than Bermuda expects.</p>`;
    }

    return `${intro}${form}
      <div class="subheading">Spots${cal.spots.length ? ` (${cal.spots.length})` : ""}</div>
      ${rows || `<p class="hint">No spots yet.</p>`}
      ${results}
      ${this._calMmwaveHtml(mmwaveSensors, mmwaveResults, cal.min_mmwave_spots || 2, meters)}
      <div class="option">
        <label class="check"><input type="checkbox" class="cal-use"${cal.use ? " checked" : ""}> Use the calibration for tracking</label>
        <button class="delete cal-clear"${cal.spots.length ? "" : " disabled"}><ha-icon icon="mdi:delete"></ha-icon>Clear calibration</button>
      </div>`;
  }

  /** The mmWave sensors' calibration: where the spots put each sensor (see mmwave_calibration.py). */
  _calMmwaveHtml(sensors, results, minSpots, meters) {
    if (!sensors.length) return "";
    const byId = Object.fromEntries(results.map((result) => [result.id, result]));
    const items = sensors.map((sensor) => {
      const result = byId[sensor.id];
      const lines = [];
      const count = result?.spots || 0;
      if (result?.stale) {
        lines.push(`${result.stale} spot${result.stale === 1 ? " was" : "s were"} recorded before its card was moved and ${result.stale === 1 ? "is" : "are"} left out.`);
      }
      if (!result?.fit) {
        const needed = minSpots - count;
        lines.unshift(`Record ${needed} more spot${needed === 1 ? "" : "s"} where it sees you alone.`);
      } else {
        const fit = result.fit;
        const turn = result.turn !== null && result.turn !== undefined ? `, turned ${Number(result.turn).toFixed(0)}°` : "";
        lines.push(`It is <b>${meters(result.shift)}</b> from its card${turn}${fit.mirrored ? ", and its x axis is mirrored" : ""}.`);
        if (result.error_before !== null && result.error_after !== null) {
          lines.push(`It puts the spots <b>${meters(result.error_before)}</b> off on average where its card is, <b>${meters(result.error_after)}</b> calibrated.${result.left_out ? "" : " Record more spots for a fair measure."}`);
        }
        if (!result.applied) {
          lines.push(`<span class="warn">The spots disagree by ${meters(fit.rms)}, so the calibration isn't used: one is probably wrong, delete it.</span>`);
        } else if (!fit.mirror_known) {
          lines.push(`Record a spot off the line of the others to tell which way its x axis points.`);
        }
      }
      return `<div class="cal-mmwave-item"><div class="name"><ha-icon icon="mdi:radar"></ha-icon>${escapeHtml(sensor.name)}<span class="muted"> · ${count} spot${count === 1 ? "" : "s"}</span></div>
        ${lines.map((line) => `<p class="hint">${line}</p>`).join("")}</div>`;
    }).join("");
    return `<div class="subheading">mmWave sensors</div>${items}
      <p class="hint">On the plan, grey is where the card places a sensor and green where the spots put it; squares are where it saw you.</p>`;
  }

  _calProgress() {
    const recording = this._calRecording;
    if (!recording) return 0;
    return clamp(((Date.now() - recording.started) / (recording.seconds * 1000)) * 100, 0, 100).toFixed(1);
  }

  _calPointerDown(event) {
    const spot = event.target.closest("[data-spot]");
    if (spot) {
      this._startPan(event, () => this._selectSpot(spot.dataset.spot === this._calSelected ? null : spot.dataset.spot));
      return;
    }
    const floor = this._floorPoint(event).map(snap);
    this._startPan(event, () => {
      if (this._calRecording) return;
      if (!this._roomAt(floor)) {
        this._setStatus("Click inside a room, where you stand.");
        return;
      }
      this._setStatus("");
      this._calSpot = floor;
      this._calSelected = null;
      this._renderMap();
      this._renderSide();
    });
  }

  _selectSpot(id) {
    this._calSelected = id;
    this._renderMap();
    this._renderSide();
  }

  async _recordSpot() {
    const mmwaveOnly = this._calDevice === "" && (this._cal?.mmwave_sensors || []).length;
    if (!this._calSpot || !(this._calDevice || mmwaveOnly) || this._calRecording) return;
    const position = this._calSpot.map((v) => Number(v.toFixed(3)));
    this._calRecording = { started: Date.now(), seconds: this._calSeconds, position };
    this._renderMap();
    this._renderSide();
    const bar = () => {
      const span = this.shadowRoot.querySelector(".cal-progress span");
      if (span) span.style.width = `${this._calProgress()}%`;
    };
    const timer = setInterval(bar, 250);
    const message = { type: "immersive_home/calibration/record", position, seconds: this._calSeconds };
    if (this._calDevice) message.device_id = this._calDevice;
    const result = await this._call(message, "record the spot");
    clearInterval(timer);
    this._calRecording = null;
    if (result?.spot) {
      const spot = result.spot;
      this._calSpot = null;
      this._calSelected = spot.id;
      if (spot.device && !spot.heard) this._setStatus("No scanner heard the device at this spot: is it awake, and are its Distance to sensors enabled?");
      else if (spot.mmwave && !spot.mmwave_seen) {
        this._setStatus(spot.mmwave_crowded
          ? "The mmWave sensors saw more than one person at this spot: record it alone in front of them."
          : "No mmWave sensor saw you alone at this spot. Fine for the Bluetooth calibration; for the sensors, stand in front of one.");
      }
    }
    await this._loadCalibration();
  }

  async _deleteSpot(id) {
    const index = (this._cal?.spots || []).findIndex((spot) => spot.id === id);
    if (index === -1 || !window.confirm(`Delete spot ${index + 1}?`)) return;
    await this._call({ type: "immersive_home/calibration/delete_spot", spot_id: id }, "delete the spot");
    await this._loadCalibration();
  }

  _newName() {
    const names = new Set(this._zones.map((zone) => zone.name));
    let n = this._zones.length + 1;
    while (names.has(`Zone ${n}`)) n += 1;
    return `Zone ${n}`;
  }

  async _save(id, name, polygon) {
    const message = { type: "immersive_home/zones/save", name, polygon: polygon.map(([x, z]) => [Number(x.toFixed(3)), Number(z.toFixed(3))]) };
    if (id) message.zone_id = id;
    try {
      const result = await this._hass.callWS(message);
      this._setStatus("");
      if (!id && result?.zone) {
        this._selected = result.zone.id;
        // The new zone arrives through the subscription, then its name can be typed.
        this._focusName = result.zone.id;
      }
    } catch (err) {
      this._setStatus(`Could not save the zone: ${err?.message || err?.code || err}`);
    }
    this._working = null;
    this._renderMap();
    this._renderSide();
    this._focusNewName();
  }

  /** Puts the cursor in the name of a zone just drawn, once it has arrived. */
  _focusNewName() {
    if (!this._focusName || !this._zones.some((zone) => zone.id === this._focusName)) return;
    const input = this.shadowRoot.querySelector(".details input");
    if (input?.dataset.zone !== this._focusName) return;
    input.focus();
    input.select();
    this._focusName = null;
  }

  async _delete(zone) {
    if (!window.confirm(`Delete the zone "${zone.name}" and its sensors?`)) return;
    try {
      await this._hass.callWS({ type: "immersive_home/zones/delete", zone_id: zone.id });
      this._selected = null;
      this._setStatus("");
    } catch (err) {
      this._setStatus(`Could not delete the zone: ${err?.message || err?.code || err}`);
    }
  }
}

const PANEL_STYLES = `
  /* The page fills the window, only the side and the plan's view move */
  :host {
    display: flex;
    flex-direction: column;
    height: 100vh;
    height: 100dvh;
    overflow: hidden;
    background: var(--primary-background-color);
    color: var(--primary-text-color);
    font-family: var(--paper-font-body1_-_font-family, inherit);
  }
  .toolbar {
    display: flex;
    align-items: center;
    gap: 8px;
    height: var(--header-height, 56px);
    padding: 0 12px;
    box-sizing: border-box;
    background: var(--app-header-background-color, var(--primary-color));
    color: var(--app-header-text-color, #fff);
    border-bottom: var(--app-header-border-bottom, none);
  }
  .title { flex: 1; font-size: 20px; margin-left: 4px; }
  .tool {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 36px;
    padding: 0 12px;
    border: 1px solid currentColor;
    border-radius: 18px;
    background: none;
    color: inherit;
    font: inherit;
    cursor: pointer;
    --mdc-icon-size: 20px;
  }
  .tool.active { background: rgba(255, 255, 255, 0.25); }
  :host(:not([tab="zones"])) .draw { display: none; }
  .tabs {
    display: flex;
    gap: 4px;
    padding: 0 12px;
    overflow-x: auto;
    background: var(--app-header-background-color, var(--primary-color));
    color: var(--app-header-text-color, #fff);
  }
  .tabs button {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 10px 14px;
    border: none;
    border-bottom: 2px solid transparent;
    background: none;
    color: inherit;
    font: inherit;
    font-size: 14px;
    white-space: nowrap;
    opacity: 0.75;
    cursor: pointer;
    --mdc-icon-size: 18px;
  }
  .tabs button[aria-selected="true"] { opacity: 1; border-bottom-color: currentColor; }
  :host(:not([tab="zones"])) .zones-side { display: none; }
  :host([tab="zones"]) .tab-side { display: none; }
  :host([tab="setup"]) aside { width: 460px; }
  .tabs, .toolbar { flex: none; }
  .main { flex: 1; display: flex; min-height: 0; overflow: hidden; }
  :host([narrow]) .main { flex-direction: column; }
  .map { position: relative; flex: 1; min-width: 0; min-height: 0; overflow: hidden; }
  :host([narrow]) .map { flex: 0 0 55%; }
  svg.plan { display: block; width: 100%; height: 100%; touch-action: none; user-select: none; cursor: grab; }
  svg.plan.panning { cursor: grabbing; }
  svg.plan.drawing { cursor: crosshair; }
  .zoom { position: absolute; right: 12px; bottom: 12px; display: flex; flex-direction: column; gap: 6px; }
  .zoom button {
    display: flex;
    align-items: center;
    justify-content: center;
    width: 36px;
    height: 36px;
    padding: 0;
    border: 1px solid var(--divider-color);
    border-radius: 50%;
    background: var(--card-background-color, #fff);
    color: var(--primary-text-color);
    box-shadow: 0 1px 3px rgba(0, 0, 0, 0.2);
    cursor: pointer;
    --mdc-icon-size: 20px;
  }
  .message { position: absolute; inset: 40% 16px auto; text-align: center; color: var(--secondary-text-color); }
  aside {
    width: 300px;
    flex: none;
    overflow-y: auto;
    padding: 16px;
    box-sizing: border-box;
    border-left: 1px solid var(--divider-color);
    background: var(--card-background-color);
  }
  :host([narrow]) aside, :host([narrow][tab="setup"]) aside { flex: 1; width: auto; min-height: 0; border-left: none; border-top: 1px solid var(--divider-color); }
  .heading { font-weight: 500; margin-bottom: 8px; }
  .row {
    display: flex;
    align-items: center;
    gap: 8px;
    width: 100%;
    padding: 8px;
    border: none;
    border-radius: 8px;
    background: none;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
  }
  .row:hover { background: var(--secondary-background-color); }
  .row.selected { background: color-mix(in srgb, var(--accent-color, #ff9800) 18%, transparent); }
  .row .name { flex: 1; }
  .row .count { color: var(--secondary-text-color); font-size: 13px; }
  .state { width: 10px; height: 10px; border-radius: 50%; border: 2px solid var(--accent-color, #ff9800); box-sizing: border-box; }
  .state.occupied { background: var(--accent-color, #ff9800); }
  .details { margin-top: 16px; padding-top: 12px; border-top: 1px solid var(--divider-color); }
  .details:empty { display: none; }
  label { display: flex; flex-direction: column; gap: 4px; font-size: 13px; color: var(--secondary-text-color); }
  input {
    padding: 8px;
    border: 1px solid var(--divider-color);
    border-radius: 6px;
    background: var(--primary-background-color);
    color: var(--primary-text-color);
    font: inherit;
    font-size: 15px;
  }
  .people { margin: 12px 0 4px; font-size: 14px; }
  .hint { font-size: 13px; color: var(--secondary-text-color); margin: 8px 0; }
  .muted { color: var(--secondary-text-color); }
  .warn { display: block; margin-top: 4px; color: var(--warning-color, #ff9800); }
  .delete {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    margin-top: 8px;
    padding: 8px 12px;
    border: 1px solid var(--error-color, #db4437);
    border-radius: 18px;
    background: none;
    color: var(--error-color, #db4437);
    font: inherit;
    cursor: pointer;
    --mdc-icon-size: 18px;
  }
  .status { margin-top: 12px; color: var(--error-color, #db4437); font-size: 13px; }
  .room { fill: var(--card-background-color, #fff); }
  .outline {
    fill: none;
    stroke: var(--primary-text-color);
    stroke-width: 2.5px;
    stroke-linejoin: round;
    vector-effect: non-scaling-stroke;
  }
  .door { stroke: var(--card-background-color, #fff); stroke-width: 5px; vector-effect: non-scaling-stroke; }
  .room-name {
    text-anchor: middle;
    dominant-baseline: middle;
    fill: var(--secondary-text-color);
    opacity: 0.6;
    pointer-events: none;
  }
  .zone { cursor: move; }
  svg.drawing .zone { cursor: crosshair; }
  .zone.selected polygon { fill-opacity: 0.22; stroke-width: 2.5px; stroke-dasharray: none; }
  .corner { fill: var(--card-background-color, #fff); stroke: var(--accent-color, #ff9800); stroke-width: 2px; vector-effect: non-scaling-stroke; cursor: grab; }
  .mid { fill: var(--accent-color, #ff9800); fill-opacity: 0.6; cursor: copy; }
  .draft { fill: var(--accent-color, #ff9800); fill-opacity: 0.15; stroke: var(--accent-color, #ff9800); stroke-width: 1.5px; vector-effect: non-scaling-stroke; }
  .dot { pointer-events: none; }
  .dot .area { fill: var(--tracked-color); fill-opacity: 0.15; stroke: var(--tracked-color); stroke-opacity: 0.5; stroke-width: 1px; vector-effect: non-scaling-stroke; }
  .dot .center { fill: var(--tracked-color); stroke: var(--card-background-color, #fff); stroke-width: 1.5px; vector-effect: non-scaling-stroke; }
  /* Rooms */
  :host([tab="rooms"]) .room { cursor: pointer; transition: fill 0.3s; }
  .room.occupied { fill: color-mix(in srgb, var(--primary-color) 14%, var(--card-background-color, #fff)); }
  .outline.selected { stroke: var(--primary-color); stroke-width: 4px; }
  .area-name { font-size: 0.75em; }
  .area-name.none { font-style: italic; }
  .room-row { padding: 8px; border-radius: 8px; }
  .room-row:not(.selected):hover { background: var(--secondary-background-color); }
  .room-row.selected { background: color-mix(in srgb, var(--primary-color) 10%, transparent); }
  .room-head { display: flex; align-items: center; gap: 8px; cursor: pointer; }
  .room-head .name { flex: 1; }
  .room-head .area-label { color: var(--secondary-text-color); font-size: 12px; }
  .room-head .area-label.none { font-style: italic; }
  .room-details { display: flex; flex-direction: column; gap: 10px; margin: 8px 0 4px 18px; }
  .room-details .room-people { margin: 0; }
  .room-details .hint { margin: 0; }
  .room-details .subheading { margin: 4px 0 -4px; }
  .with-unit { display: flex; align-items: center; gap: 6px; color: var(--primary-text-color); }
  .with-unit input { width: 90px; }
  /* Scanners */
  .scanner { cursor: move; }
  .scanner-dot { fill: var(--primary-color); stroke: var(--card-background-color, #fff); stroke-width: 2px; vector-effect: non-scaling-stroke; }
  .scanner-reach { fill: var(--primary-color); fill-opacity: 0.12; stroke: none; }
  .scanner.silent .scanner-dot { fill: var(--secondary-text-color); }
  .scanner.silent .scanner-reach { fill: var(--secondary-text-color); }
  .scanner.selected .scanner-dot { stroke: var(--primary-text-color); stroke-width: 2.5px; }
  .scanner.selected .scanner-reach { fill-opacity: 0.25; }
  .scanner-name { text-anchor: middle; fill: var(--primary-text-color); paint-order: stroke; stroke: var(--card-background-color, #fff); stroke-width: 3px; vector-effect: non-scaling-stroke; pointer-events: none; }
  .scanner-link { stroke: var(--secondary-text-color); stroke-width: 1.5px; stroke-dasharray: 4 3; vector-effect: non-scaling-stroke; pointer-events: none; }
  .scanner-card { fill: var(--card-background-color, #fff); stroke: var(--secondary-text-color); stroke-width: 1.5px; vector-effect: non-scaling-stroke; pointer-events: none; }
  .scanner-wedge { fill: var(--primary-color); fill-opacity: 0.08; stroke: var(--primary-color); stroke-opacity: 0.4; stroke-width: 1px; vector-effect: non-scaling-stroke; pointer-events: none; }
  .scanner-live { fill: var(--warning-color, #ff9800); stroke: var(--card-background-color, #fff); stroke-width: 2px; vector-effect: non-scaling-stroke; pointer-events: none; }
  .scanner.silent .scanner-wedge { fill: var(--secondary-text-color); stroke: var(--secondary-text-color); }
  .scanner.selected .scanner-wedge { fill-opacity: 0.18; }
  .scanner-facing-line { stroke: var(--primary-text-color); stroke-width: 1.5px; stroke-dasharray: 4 3; vector-effect: non-scaling-stroke; pointer-events: none; }
  .scanner-facing-handle { fill: var(--card-background-color, #fff); stroke: var(--primary-text-color); stroke-width: 2px; vector-effect: non-scaling-stroke; cursor: grab; }
  .scanner-head .count ha-icon { --mdc-icon-size: 14px; margin-right: 2px; vertical-align: -2px; }
  .scanner-turn { display: flex; flex-wrap: wrap; gap: 4px; }
  .scanner-row.missing .room-head { cursor: default; }
  .scanner-row.missing .hint { margin: 4px 0 0 18px; }
  /* Meter grid */
  .grid line { stroke: var(--primary-text-color); vector-effect: non-scaling-stroke; pointer-events: none; }
  .grid .minor { stroke-opacity: 0.07; stroke-width: 1px; }
  .grid .major { stroke-opacity: 0.16; stroke-width: 1px; }
  .grid-legend {
    position: absolute;
    left: 12px;
    bottom: 12px;
    padding: 2px 8px;
    border-radius: 10px;
    font-size: 12px;
    color: var(--secondary-text-color);
    background: color-mix(in srgb, var(--card-background-color, #fff) 85%, transparent);
    pointer-events: none;
  }
  .grid-legend:empty { display: none; }
  /* Calibration */
  .cal-scanner rect { fill: var(--secondary-text-color); stroke: var(--card-background-color, #fff); stroke-width: 1.5px; vector-effect: non-scaling-stroke; }
  .cal-scanner-name { text-anchor: middle; fill: var(--secondary-text-color); paint-order: stroke; stroke: var(--card-background-color, #fff); stroke-width: 3px; vector-effect: non-scaling-stroke; }
  .cal-scanner, .cal-miss, .cal-estimate, .cal-spot-number, .cal-here { pointer-events: none; }
  .cal-spot { cursor: pointer; }
  .cal-spot-dot { fill: var(--primary-color); stroke: var(--card-background-color, #fff); stroke-width: 2px; vector-effect: non-scaling-stroke; }
  .cal-spot.selected .cal-spot-dot { stroke: var(--primary-text-color); stroke-width: 2.5px; }
  .cal-spot-number { text-anchor: middle; fill: var(--text-primary-color, #fff); font-weight: 600; }
  .cal-miss { stroke-width: 1.5px; stroke-dasharray: 3 3; vector-effect: non-scaling-stroke; }
  .cal-miss.before { stroke: var(--secondary-text-color); }
  .cal-miss.after { stroke: var(--success-color, #43a047); }
  .cal-estimate.before { fill: none; stroke: var(--secondary-text-color); stroke-width: 1.5px; vector-effect: non-scaling-stroke; }
  .cal-estimate.after { fill: var(--success-color, #43a047); }
  .cal-spot:not(.selected) .cal-miss, .cal-spot:not(.selected) .cal-estimate { opacity: 0.45; }
  .cal-mmwave-sensor { pointer-events: none; }
  .cal-mmwave { stroke-width: 1.5px; vector-effect: non-scaling-stroke; }
  .cal-mmwave.before { fill: color-mix(in srgb, var(--secondary-text-color) 18%, transparent); stroke: var(--secondary-text-color); stroke-dasharray: 3 3; }
  .cal-mmwave.after { fill: color-mix(in srgb, var(--success-color, #43a047) 25%, transparent); stroke: var(--success-color, #43a047); }
  .cal-mmwave-dot.before { fill: var(--secondary-text-color); }
  .cal-mmwave-dot.after { fill: var(--success-color, #43a047); }
  .cal-mmwave-sensor.unused .after { opacity: 0.4; }
  .cal-row .count { display: inline-flex; align-items: center; gap: 2px; --mdc-icon-size: 14px; }
  .cal-mmwave-item { margin: 4px 0 8px; --mdc-icon-size: 18px; }
  .cal-mmwave-item .name { display: flex; align-items: center; gap: 6px; font-size: 14px; }
  .cal-mmwave-item .hint { margin: 2px 0 0 24px; }
  .cal-here circle { fill: color-mix(in srgb, var(--accent-color, #ff9800) 25%, transparent); stroke: var(--accent-color, #ff9800); stroke-width: 2px; vector-effect: non-scaling-stroke; }
  .cal-here line { stroke: var(--accent-color, #ff9800); stroke-width: 1.5px; vector-effect: non-scaling-stroke; }
  .cal-here.recording circle { animation: cal-pulse 1s ease-in-out infinite alternate; }
  @keyframes cal-pulse { from { fill-opacity: 0.2; } to { fill-opacity: 0.9; } }
  .cal-progress { height: 8px; border-radius: 4px; background: var(--divider-color); overflow: hidden; }
  .cal-progress span { display: block; height: 100%; background: var(--accent-color, #ff9800); transition: width 0.25s linear; }
  .cal-row { display: flex; align-items: center; gap: 8px; padding: 4px; border-radius: 6px; font-size: 13px; cursor: pointer; --mdc-icon-size: 18px; }
  .cal-row:hover { background: var(--secondary-background-color); }
  .cal-row.selected { background: color-mix(in srgb, var(--primary-color) 14%, transparent); }
  .cal-row .name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .cal-row .count { color: var(--secondary-text-color); }
  .spot-number {
    display: inline-flex; align-items: center; justify-content: center;
    width: 20px; height: 20px; border-radius: 50%; flex: none;
    background: var(--primary-color); color: var(--text-primary-color, #fff); font-size: 11px; font-weight: 600;
  }
  .cal-error { white-space: nowrap; }
  .cal-summary { margin: 4px 0; }
  .cal-table { display: grid; grid-template-columns: 1fr auto; gap: 4px 12px; font-size: 13px; }
  .cal-table > span:nth-child(even) { text-align: right; font-variant-numeric: tabular-nums; }
  .door-row { display: flex; align-items: center; gap: 6px; padding: 2px 4px; border-radius: 6px; font-size: 13px; cursor: pointer; --mdc-icon-size: 18px; }
  .door-row .name { flex: 1; }
  .door-row.selected { background: color-mix(in srgb, var(--primary-color) 18%, transparent); }
  .small-button {
    display: inline-flex;
    align-items: center;
    align-self: flex-start;
    gap: 6px;
    padding: 6px 12px;
    border: 1px solid var(--primary-color);
    border-radius: 16px;
    background: none;
    color: var(--primary-color);
    font: inherit;
    font-size: 14px;
    cursor: pointer;
    --mdc-icon-size: 18px;
  }
  .small-button.active { background: color-mix(in srgb, var(--primary-color) 15%, transparent); }
  .corner.room-handle { stroke: var(--primary-color); }
  .mid.room-handle { fill: var(--primary-color); }
  .door-edit .door-line { stroke: #8d6e63; stroke-width: 7px; stroke-linecap: round; vector-effect: non-scaling-stroke; }
  .door-edit.selected .door-line { stroke: var(--primary-color); }
  .door-edit .door-hit { stroke: transparent; stroke-width: 20px; vector-effect: non-scaling-stroke; cursor: move; }
  .door-end { fill: var(--card-background-color, #fff); stroke: #8d6e63; stroke-width: 2px; vector-effect: non-scaling-stroke; cursor: grab; }
  .door-edit.selected .door-end { stroke: var(--primary-color); }
  .room-head .count { color: var(--secondary-text-color); font-size: 13px; }
  .room-head .state { border-color: var(--primary-color); }
  .room-head .state.occupied { background: var(--primary-color); }
  .room-people { margin: 2px 0 6px 18px; font-size: 13px; }
  label.inline { flex-direction: row; align-items: center; gap: 8px; margin-left: 18px; }
  label.inline select { flex: 1; }
  select {
    padding: 6px;
    border: 1px solid var(--divider-color);
    border-radius: 6px;
    background: var(--primary-background-color);
    color: var(--primary-text-color);
    font: inherit;
    font-size: 14px;
  }
  .tab-side > label { margin-bottom: 10px; }
  .icon {
    display: inline-flex;
    padding: 4px;
    border: none;
    border-radius: 50%;
    background: none;
    color: var(--secondary-text-color);
    cursor: pointer;
    --mdc-icon-size: 18px;
  }
  .icon:hover { background: var(--secondary-background-color); color: var(--primary-text-color); }
  .option { margin-top: 16px; padding-top: 12px; border-top: 1px solid var(--divider-color); }
  label.check { flex-direction: row; align-items: center; gap: 8px; font-size: 15px; color: var(--primary-text-color); cursor: pointer; }
  .delete:disabled { opacity: 0.4; cursor: default; }
  /* Heatmap */
  .heat { pointer-events: none; }
  .zones.faint { pointer-events: none; }
  .zones.faint .zone polygon { fill-opacity: 0; stroke-opacity: 0.7; }
  .legend { display: flex; align-items: center; gap: 8px; margin: 12px 0; font-size: 12px; color: var(--secondary-text-color); }
  .legend .scale { flex: 1; height: 8px; border-radius: 4px; }
  .subheading { font-size: 13px; font-weight: 500; margin: 12px 0 4px; }
  .share { display: grid; grid-template-columns: 1fr 70px auto; align-items: center; gap: 8px; padding: 3px 0; font-size: 13px; }
  .share .bar { height: 6px; border-radius: 3px; background: var(--secondary-background-color); overflow: hidden; }
  .share .bar span { display: block; height: 100%; background: var(--accent-color, #ff9800); }
  .share .count { color: var(--secondary-text-color); white-space: nowrap; }
  /* Setup check */
  .debug-panel { overflow-x: auto; font-size: 12px; }
  ${DEBUG_STYLES}
`;

if (!customElements.get(PANEL_ELEMENT)) customElements.define(PANEL_ELEMENT, ImmersiveHomePanel);

FloorPlanCard.getConfigElement = () => document.createElement(`${CARD_2D}-editor`);
FloorPlan3DCard.getConfigElement = () => document.createElement(`${CARD_3D}-editor`);

const register = (type, element, editor, name, description) => {
  if (customElements.get(type)) return;
  customElements.define(type, element);
  customElements.define(`${type}-editor`, editor);
  window.customCards = window.customCards || [];
  window.customCards.push({ type, name, description, preview: false });
};

register(
  CARD_2D,
  FloorPlanCard,
  FloorPlanCardEditor,
  "Immersive Home Floor Plan",
  "The rooms set up in Immersive Home with the live state of the entities placed in them.",
);
register(
  CARD_3D,
  FloorPlan3DCard,
  FloorPlan3DCardEditor,
  "Immersive Home 3D Floor Plan",
  "The rooms set up in Immersive Home as a dollhouse to turn around, with the live state of the entities in them.",
);
