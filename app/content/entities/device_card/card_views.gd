extends RefCounted
## The three looks of a device card (device_card.gd), one per distance:
##   Orb        far away: icon, glow while on, one value.
##   Shortcuts  pointed at from afar: a ring of bubbles, one press each.
##   Touch      within reach: a panel of physical buttons, sliders and readings.
##
## Each view builds itself from the card's saved children when it enters the tree and
## updates its texts and colors in refresh(), from card.states. A view is centred on
## the card's origin; bounds (x right, y up) and back (z of its surface) tell the card
## where its collision goes.

const UI = preload ("../entity_ui.gd")
const CardEntities = preload ("./card_entities.gd")
const DeviceUtils = preload ("res://content/ui/menu/edit/device_utils.gd")
const ButtonScene = preload ("res://content/ui/components/button/button.tscn")
const RingShader = preload ("./orb_ring.gdshader")
const KnobScene = preload ("res://content/ui/components/knob/knob.tscn")
const SensorScript = preload ("../sensor/sensor.gd")
const WeatherScript = preload ("../weather/weather.gd")
const PersonScript = preload ("../person/person.gd")
const CameraFrame = preload ("../camera/camera_frame.gd")
const CalendarScript = preload ("../calendar/calendar.gd")

## Holding the orb at least this long brings the touch panel to the user.
const HOLD_TIME = 0.5
const ORB_SIZE = 0.07
const DIM = Color(1, 1, 1, 0.65)
## Labels floating over the room need an outline to stay readable on any background.
const OUTLINE_COLOR = Color(0.08, 0.06, 0.14, 0.85)

class View extends Node3D:
	var card
	var bounds := Rect2()
	var back := -0.004

	var _content: Node3D
	var _refreshers: Array = []
	## Called every frame, for what moves between state updates.
	var _tickers: Array = []

	func _init(card_node):
		card = card_node
		_content = Node3D.new()
		add_child(_content)

	func _ready():
		build()
		refresh()

	func build():
		pass

	func refresh():
		for refresher in _refreshers:
			refresher.call()

	func _process(_delta):
		for ticker in _tickers:
			ticker.call()

	## A short grow when the view appears, so a stage change reads as one object changing.
	func pop_in():
		_content.scale = Vector3.ONE * 0.9
		var tween = create_tween()
		tween.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tween.tween_property(_content, "scale", Vector3.ONE, 0.18)

	func state(id: String):
		return card.states.get(id)

	func entity_name(id: String) -> String:
		var friendly = CardEntities.attributes_of(state(id)).get("friendly_name")
		return DeviceUtils.strip_prefix(str(friendly) if friendly != null else id, card.title)

	# --- builders ---------------------------------------------------------

	func label(parent: Node3D, text: String, font_size: int, at: Vector3, alignment := HORIZONTAL_ALIGNMENT_LEFT, icon := false) -> Label3D:
		return UI.label(parent, text, font_size, at, alignment, icon)

	## A label floating in the room, without a panel behind it.
	func floating_label(parent: Node3D, font_size: int, at: Vector3, icon := false) -> Label3D:
		var node = label(parent, "", font_size, at, HORIZONTAL_ALIGNMENT_CENTER, icon)
		node.outline_size = 10
		node.outline_modulate = OUTLINE_COLOR
		return node

	## A pressable box with nothing written on it; the caller lays labels over it.
	func flat_button(parent: Node3D, size: Vector2, at: Vector3, depth := 0.006) -> Button3D:
		var button: Button3D = ButtonScene.instantiate()
		button.size = Vector3(size.x, size.y, depth)
		button.label = ""
		button.position = at
		parent.add_child(button)
		button.get_node("Body/Panel3D").corner_radius = minf(0.01, size.y / 2)
		return button

	## A round button showing [param icon_name].
	func round_button(parent: Node3D, diameter: float, icon_name: String, at: Vector3) -> Button3D:
		var button = UI.icon_button(parent, icon_name, at, diameter)
		button.size = Vector3(diameter, diameter, diameter * 0.3)
		button.get_node("Body/Panel3D").corner_radius = diameter / 2
		return button

	func icon_label(button: Button3D) -> Label3D:
		return button.get_node("Body/Label")

	## A camera's picture (camera_frame.gd), [param width] wide; pressing it brings the
	## card over.
	func camera_frame(parent: Node3D, id: String, width: float, at: Vector3) -> CameraFrame:
		var button = flat_button(parent, Vector2(width, width * 0.5625), at, 0.004)
		button.on_button_up.connect(card.summon)
		var frame = CameraFrame.new()
		frame.entity_id = id
		frame.width = width
		frame.position = at + Vector3(0, 0, 0.004)
		parent.add_child(frame)
		var fit = func(): button.size = Vector3(width + 0.006, frame.height + 0.006, 0.004)
		frame.resized.connect(fit)
		fit.call()
		_refreshers.append(func(): frame.set_state(state(id)))
		return frame

	## Soft light behind an orb that is on.
	func glow(parent: Node3D, diameter: float, at: Vector3) -> MeshInstance3D:
		var gradient = Gradient.new()
		# White, tinted by the material's albedo to the device's colour
		gradient.set_color(0, Color(1, 1, 1, 0.55))
		gradient.set_color(1, Color(1, 1, 1, 0.0))
		var texture = GradientTexture2D.new()
		texture.gradient = gradient
		texture.fill = GradientTexture2D.FILL_RADIAL
		texture.fill_from = Vector2(0.5, 0.5)
		texture.fill_to = Vector2(0.5, 0.0)

		var material = StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		material.no_depth_test = false
		material.albedo_texture = texture
		material.render_priority = -1

		var quad = QuadMesh.new()
		quad.size = Vector2(diameter, diameter)
		var mesh = MeshInstance3D.new()
		mesh.mesh = quad
		mesh.material_override = material
		mesh.position = at
		parent.add_child(mesh)
		return mesh

	## The device's orb: icon of the main entity, lit while it is on. A press runs the
	## main entity's shortcut, holding it (or a press when there is none) brings the
	## touch panel to the user.
	func orb(parent: Node3D, at: Vector3) -> Button3D:
		var main = CardEntities.split(card.get_children_data()).main
		var light = glow(parent, ORB_SIZE * 2.6, at + Vector3(0, 0, -0.003))
		var button = round_button(parent, ORB_SIZE, card.device_icon, at)
		var icon = icon_label(button)

		var pressed_at = [0.0]
		button.on_button_down.connect(func(): pressed_at[0] = Time.get_ticks_msec() / 1000.0)
		button.on_button_up.connect(func():
			var held = Time.get_ticks_msec() / 1000.0 - pressed_at[0]
			# An update is installed from its bubble only, never by pressing the orb
			if main != null && held < HOLD_TIME && CardEntities.has_shortcut(main.id) && CardEntities.domain_of(main.id) != "update":
				card.run_shortcut(main.id)
			else:
				card.summon()
		)

		var ring = orb_ring(parent, ORB_SIZE * 1.3, at + Vector3(0, 0, ORB_SIZE * 0.3 + 0.001))
		var panel: Panel3D = button.get_node("Body/Panel3D")
		var animations = {"pulse": null, "spin": null}

		# An update waiting is a small badge on the device it belongs to
		var badge = UI.glass(parent, Vector2(0.022, 0.022))
		badge.corner_radius = 0.011
		badge.fill = CardEntities.SAFE_COLOR
		badge.fill_border = Color(0.08, 0.09, 0.1, 0.9)
		badge.border = 2.0
		badge.material_override.render_priority = 13
		badge.position = at + Vector3(ORB_SIZE * 0.4, ORB_SIZE * 0.4, ORB_SIZE * 0.3 + 0.004)
		var badge_icon = label(badge, "arrow_upward", 13, Vector3(0, 0, 0.001), HORIZONTAL_ALIGNMENT_CENTER, true)
		badge_icon.modulate = UI.ON_ACCENT
		badge_icon.render_priority = 16
		_refreshers.append(func(): badge.visible = !pending_updates().is_empty())

		# A fired event sends ripples out of the orb
		var last_fired = [null]
		if main != null && CardEntities.domain_of(main.id) == "event":
			_refreshers.append(func():
				var fired = CardEntities.state_of(state(main.id))
				var unix = UI.parse_timestamp(fired)
				if last_fired[0] != null and fired != last_fired[0] and unix >= 0 and Time.get_unix_time_from_system() - unix < 10:
					ripple(parent, at)
				last_fired[0] = fired
			)

		var update = func():
			var main_state = state(main.id) if main != null else null
			var look = CardEntities.orb_look(main.id, main_state) if main != null \
				else {"look": CardEntities.Look.OFF, "color": CardEntities.OFF_COLOR, "progress": -1.0, "spin": 0.0}
			icon.text = CardEntities.icon(main.id, main_state) if main != null else card.device_icon
			_show_look(look, icon, panel, ring, light, animations)
		_refreshers.append(update)
		# A timer's ring runs down between state updates
		if main != null && CardEntities.domain_of(main.id) == "timer":
			_tickers.append(func(): ring.material_override.set_shader_parameter("progress", CardEntities.orb_look(main.id, state(main.id)).progress))
		return button

	## The device's updates waiting to be installed.
	func pending_updates() -> Array:
		return card.get_children_data().filter(func(child): return CardEntities.domain_of(child.id) == "update" \
			and CardEntities.state_of(state(child.id)) == "on")

	## Three rings growing out of the orb and fading, for an event that just fired.
	func ripple(parent: Node3D, at: Vector3):
		for i in 3:
			var ring = orb_ring(parent, ORB_SIZE * 1.3, at + Vector3(0, 0, -0.001))
			var material: ShaderMaterial = ring.material_override
			material.set_shader_parameter("ring_color", Color(CardEntities.ON_COLOR, 0.0))
			material.set_shader_parameter("inner", 0.9)
			var tween = ring.create_tween()
			tween.tween_interval(i * 0.45)
			tween.tween_callback(func(): material.set_shader_parameter("ring_color", CardEntities.ON_COLOR))
			tween.tween_property(ring, "scale", Vector3.ONE * 2.4, 1.4).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
			tween.parallel().tween_method(func(alpha): material.set_shader_parameter("ring_color", Color(CardEntities.ON_COLOR, alpha)), 0.9, 0.0, 1.4)
			tween.tween_callback(ring.queue_free)

	## A ring of [param diameter] drawn by orb_ring.gdshader.
	func orb_ring(parent: Node3D, diameter: float, at: Vector3) -> MeshInstance3D:
		var quad = QuadMesh.new()
		quad.size = Vector2(diameter, diameter)
		var mesh = MeshInstance3D.new()
		mesh.mesh = quad
		var material = ShaderMaterial.new()
		material.shader = RingShader
		material.render_priority = 12
		mesh.material_override = material
		mesh.position = at
		parent.add_child(mesh)
		return mesh

	## Lit in its colour, hollow, dashed or pulsing red: see CardEntities.orb_look.
	func _show_look(look: Dictionary, icon: Label3D, panel: Panel3D, ring: MeshInstance3D, light: MeshInstance3D, animations: Dictionary):
		var material: ShaderMaterial = ring.material_override
		var color: Color = look.color
		var kind = look.look
		material.set_shader_parameter("progress", look.progress)
		material.set_shader_parameter("dashes", 14.0 if kind == CardEntities.Look.UNAVAILABLE else 0.0)
		match kind:
			CardEntities.Look.ON, CardEntities.Look.ALERT:
				material.set_shader_parameter("ring_color", color)
				material.set_shader_parameter("track_color", Color(color, 0.2))
				panel.fill = Color(color.darkened(0.55), 0.92)
				panel.fill_border = Color(color, 0.0)
				icon.modulate = color.lightened(0.25)
			CardEntities.Look.OFF:
				# Hollow: a thin pale ring round a see-through middle
				material.set_shader_parameter("ring_color", Color(1, 1, 1, 0.75))
				material.set_shader_parameter("track_color", Color(1, 1, 1, 0.18))
				panel.fill = Color(0.1, 0.11, 0.13, 0.35)
				panel.fill_border = Color(1, 1, 1, 0.0)
				icon.modulate = Color(1, 1, 1, 0.85)
			CardEntities.Look.UNAVAILABLE:
				material.set_shader_parameter("ring_color", Color(1, 1, 1, 0.45))
				panel.fill = Color(0.1, 0.11, 0.13, 0.25)
				panel.fill_border = Color(1, 1, 1, 0.0)
				icon.modulate = Color(1, 1, 1, 0.4)
		light.visible = kind == CardEntities.Look.ON or kind == CardEntities.Look.ALERT
		light.material_override.albedo_color = Color(color, 1.0)

		# Something needs attention: the ring and glow breathe
		var pulsing = kind == CardEntities.Look.ALERT
		if pulsing and animations.pulse == null:
			var tween = create_tween().set_loops()
			tween.tween_property(ring, "scale", Vector3.ONE * 1.12, 0.5).set_trans(Tween.TRANS_SINE)
			tween.parallel().tween_property(light, "scale", Vector3.ONE * 1.25, 0.5).set_trans(Tween.TRANS_SINE)
			tween.tween_property(ring, "scale", Vector3.ONE, 0.5).set_trans(Tween.TRANS_SINE)
			tween.parallel().tween_property(light, "scale", Vector3.ONE, 0.5).set_trans(Tween.TRANS_SINE)
			animations.pulse = tween
		elif not pulsing and animations.pulse != null:
			animations.pulse.kill()
			animations.pulse = null
			ring.scale = Vector3.ONE
			light.scale = Vector3.ONE

		# A running fan turns, faster with each speed
		var spin: float = look.spin
		if animations.spin != null:
			animations.spin.kill()
			animations.spin = null
		if spin > 0:
			icon.rotation.z = 0
			var tween = create_tween().set_loops()
			tween.tween_property(icon, "rotation:z", -TAU, 1.0 / spin).from(0.0)
			animations.spin = tween
		else:
			icon.rotation.z = 0


## Far away: the orb and the one value worth reading from across the room.
class Orb extends View:
	## A camera is its picture rather than an orb, this wide.
	const CAMERA_WIDTH = 0.11

	func build():
		var parts = CardEntities.split(card.get_children_data())
		if parts.main != null && CardEntities.domain_of(parts.main.id) == "camera":
			_camera(parts.main.id)
			return
		orb(_content, Vector3.ZERO)
		# Below the ring, which reaches out to 0.65 orb sizes
		var value = floating_label(_content, 22, Vector3(0, -ORB_SIZE * 0.65 - 0.016, 0.01))
		_refreshers.append(func(): value.text = CardEntities.key_value(parts, card.states))
		# A running timer's time left floats under it, counting down
		if parts.main != null && CardEntities.domain_of(parts.main.id) == "timer":
			_tickers.append(func():
				var text = CardEntities.timer_text(state(parts.main.id))
				if text != "":
					value.text = text
			)

		bounds = Rect2(-ORB_SIZE * 0.65, -ORB_SIZE * 0.65 - 0.03, ORB_SIZE * 1.3, ORB_SIZE * 1.3 + 0.03)
		back = -0.002

	## A small window with the camera's latest still, framed like a picture; pressing
	## it brings the card over.
	func _camera(id: String):
		var frame = camera_frame(_content, id, CAMERA_WIDTH, Vector3.ZERO)
		frame.still_interval = 5.0
		var name_label = floating_label(_content, 18, Vector3.ZERO)
		name_label.text = card.title
		var place = func():
			name_label.position = Vector3(0, -frame.height / 2 - 0.016, 0.01)
			bounds = Rect2(-CAMERA_WIDTH / 2, -frame.height / 2 - 0.03, CAMERA_WIDTH, frame.height + 0.03)
		frame.resized.connect(place)
		place.call()
		back = -0.004


## Pointed at from beyond reach: one bubble per entity around the orb. A press does
## the entity's one action. What has a value to set (brightness, volume, speed,
## position, setpoint, a number) is a small knob instead: hold the trigger on it and
## roll the wrist to turn it, a click per step, the knob gesture from afar. The main
## entity's knob comes first, so a lamp's brightness is right next to its orb.
class Shortcuts extends View:
	## The sensor sparkline reaches back this far, in seconds.
	const TREND_WINDOW = 3 * 3600
	const BUBBLE_SIZE = 0.046
	## A camera's picture grows to this width when pointed at.
	const CAMERA_WIDTH = 0.2
	const KNOB_BUBBLE_SIZE = 0.058
	const MAX_BUBBLES = 8
	## Arc length per bubble, bubble and its label included.
	const BUBBLE_SPACING = 0.085
	const MIN_RADIUS = 0.1
	## Ranges with more steps than this turn faster with a quick roll.
	const ACCELERATE_ABOVE_STEPS = 50

	func build():
		var parts = CardEntities.split(card.get_children_data())
		if parts.main != null && CardEntities.domain_of(parts.main.id) == "camera":
			_build_camera(parts.main.id, parts.primary)
			return
		# Entities that do something on a press first, readings after
		var items = parts.primary.filter(func(child): return CardEntities.has_shortcut(child.id) or _adjustable(child.id)) \
			+ parts.primary.filter(func(child): return !CardEntities.has_shortcut(child.id) and !_adjustable(child.id))
		# The main entity's own value, which the orb's press can't set
		if parts.main != null && _adjustable(parts.main.id):
			items.push_front(parts.main)
		# An update waiting: install is its bubble, wherever the update entity sits
		for pending in pending_updates():
			if !items.has(pending):
				items.push_front(pending)
		var hidden = 0
		if items.size() > MAX_BUBBLES:
			hidden = items.size() - (MAX_BUBBLES - 1)
			items = items.slice(0, MAX_BUBBLES - 1)

		var count = items.size() + (1 if hidden > 0 else 0)
		var radius = maxf(MIN_RADIUS, count * BUBBLE_SPACING / TAU)
		var outer = radius + 0.06 if count > 0 else ORB_SIZE

		var disc = UI.backdrop(_content, Vector2(outer * 2, outer * 2))
		disc.corner_radius = outer
		disc.position = Vector3(0, 0, -0.006)

		orb(_content, Vector3.ZERO)

		var title_label = floating_label(_content, 20, Vector3(0, outer + 0.018, 0))
		title_label.text = card.title

		for index in range(count):
			var angle = TAU * index / count
			var center = Vector3(sin(angle) * radius, cos(angle) * radius, 0)
			if index < items.size():
				if _adjustable(items[index].id):
					_knob_bubble(items[index].id, center)
				else:
					_bubble(items[index].id, center)
			else:
				var more = round_button(_content, BUBBLE_SIZE, "more_horiz", center)
				more.on_button_up.connect(card.summon)
				var caption = floating_label(_content, 15, center + Vector3(0, -BUBBLE_SIZE / 2 - 0.012, 0.01))
				caption.text = "+%d" % hidden

		var below = _outlook(parts.main.id, -outer - 0.006) if parts.main != null else 0.0
		bounds = Rect2(-outer, -outer - below, outer * 2, outer * 2 + 0.04 + below)
		back = -0.006

	## Under the ring, what pointing reveals of a sensor or weather device: the last
	## hours as a sparkline with how much it changed, or today's high, low and when the
	## weather turns. Nothing to press. Returns the height it takes below [param top].
	func _outlook(id: String, top: float) -> float:
		var domain = CardEntities.domain_of(id)
		var info = state(id)
		if domain == "sensor" and CardEntities.state_of(info).is_valid_float():
			var line = UI.drawing(_content)
			var color = CardEntities.sensor_color(CardEntities.attributes_of(info).get("device_class"))
			var caption = floating_label(_content, 14, Vector3(0, top - 0.05, 0.01))
			caption.modulate = color
			_show_trend(id, float(CardEntities.state_of(info)), line, caption, Rect2(-0.07, top - 0.036, 0.14, 0.026), color)
			return 0.062
		if domain == "weather" and !CardEntities.is_unavailable(info):
			var caption = floating_label(_content, 14, Vector3(0, top - 0.012, 0.01))
			_show_forecast(id, info, caption)
			return 0.026
		var updates = pending_updates()
		if !updates.is_empty():
			var attributes = CardEntities.attributes_of(state(updates[0].id))
			var caption = floating_label(_content, 14, Vector3(0, top - 0.012, 0.01))
			var versions = "%s → %s" % [attributes.get("installed_version", "?"), attributes.get("latest_version", "?")]
			caption.text = "Update available · " + versions
			caption.modulate = CardEntities.SAFE_COLOR
			return 0.026
		if domain == "event" and info != null:
			var caption = floating_label(_content, 14, Vector3(0, top - 0.012, 0.01))
			_refreshers.append(func():
				var event_info = state(id)
				var fired = UI.parse_timestamp(CardEntities.state_of(event_info))
				var type = CardEntities.attributes_of(event_info).get("event_type")
				caption.text = "%s · %s" % [CardEntities.event_name(type), CardEntities.when_text(fired)] if fired >= 0 and type != null else "Nothing yet"
			)
			return 0.026
		if domain == "calendar" and !CardEntities.is_unavailable(info):
			var caption = floating_label(_content, 14, Vector3(0, top - 0.012, 0.01))
			_show_agenda(id, caption)
			return 0.026
		if domain == "todo" and !CardEntities.is_unavailable(info):
			var caption = floating_label(_content, 14, Vector3(0, top - 0.012, 0.01))
			_show_next_items(id, caption)
			return 0.026
		if domain in ["person", "device_tracker"] and info != null:
			var caption = floating_label(_content, 14, Vector3(0, top - 0.012, 0.01))
			_show_whereabouts(id, info, caption)
			return 0.026
		return 0.0

	## "Dentist · until 15:30 · next Dinner with Bob at 19:00": the rest of today in a line.
	static func _show_agenda(id: String, caption: Label3D):
		var now = Time.get_unix_time_from_system()
		var range_iso = CalendarScript.agenda_range(now)
		var events = await HomeApi.get_calendar_events(id, range_iso[0], range_iso[1])
		if !is_instance_valid(caption):
			return
		var today = CalendarScript.upcoming(events, now).filter(func(event): return UI.format_day(maxi(event.from, int(now))) == "Today")
		# What runs and what's next first; all-day ones only when nothing else is on
		var timed = today.filter(func(event): return !event.all_day)
		today = timed if !timed.is_empty() else today
		var parts = []
		for event in today.slice(0, 2):
			if event.from <= now and !event.all_day:
				parts.append("%s · until %s" % [event.summary, UI.format_clock(event.to)])
			elif event.all_day:
				parts.append("%s all day" % event.summary)
			else:
				parts.append(("next " if !parts.is_empty() else "") + "%s at %s" % [event.summary, UI.format_clock(event.from)])
		caption.text = " · ".join(parts) if !parts.is_empty() else "Nothing more today"

	## A list's next items in a line; nothing is ticked from afar.
	static func _show_next_items(id: String, caption: Label3D):
		var items = await HomeApi.get_todo_items(id)
		if !is_instance_valid(caption):
			return
		var open = items.filter(func(item): return item.get("status") != "completed").map(func(item): return str(item.get("summary", "")))
		caption.text = DeviceUtils.fit_text(" · ".join(open.slice(0, 3)), 14, 0.3) if !open.is_empty() else "All done"

	static func _show_whereabouts(id: String, info, caption: Label3D):
		var text = await PersonScript.whereabouts(id, info)
		if is_instance_valid(caption):
			caption.text = text

	## Static, so a view freed while the history loads isn't resumed.
	static func _show_trend(id: String, value: float, line: MeshInstance3D, caption: Label3D, area: Rect2, color: Color):
		var now = Time.get_unix_time_from_system()
		var readings = await SensorScript.fetch_readings(id, TREND_WINDOW)
		if !is_instance_valid(line):
			return
		readings.append(Vector2(now, value))
		var low = INF
		var high = -INF
		for p in readings:
			low = minf(low, p.y)
			high = maxf(high, p.y)
		if high - low < 0.001:
			low -= 1.0
			high += 1.0
		var points = PackedVector2Array()
		for p in readings:
			if p.x >= now - TREND_WINDOW:
				points.append(Vector2(remap(p.x, now - TREND_WINDOW, now, area.position.x, area.end.x), remap(p.y, low, high, area.position.y, area.end.y)))
		UI.draw_line(line, points, 0.0024, color, area.position.y)
		caption.text = SensorScript.change_text(readings, value)

	static func _show_forecast(id: String, info, caption: Label3D):
		var hourly = await HomeApi.get_forecast(id, "hourly")
		var daily = await HomeApi.get_forecast(id, "daily")
		if is_instance_valid(caption):
			caption.text = WeatherScript.outlook(CardEntities.state_of(info), CardEntities.attributes_of(info), hourly, daily)

	func _bubble(id: String, center: Vector3, parent: Node3D = null):
		if parent == null:
			parent = _content
		var bubble = round_button(parent, BUBBLE_SIZE, "sensors", center)
		var icon = icon_label(bubble)
		var caption = floating_label(parent, 15, center + Vector3(0, -BUBBLE_SIZE / 2 - 0.012, 0.01))
		var actionable = CardEntities.has_shortcut(id)
		if actionable:
			bubble.on_button_up.connect(func(): card.run_shortcut(id))
		else:
			# A reading: nothing to press, the ray passes on to the card
			bubble.disabled = true

		_refreshers.append(func():
			var info = state(id)
			var active = CardEntities.is_active(id, info)
			icon.text = CardEntities.icon(id, info)
			icon.modulate = CardEntities.ON_COLOR if active else (Color.WHITE if actionable else DIM)
			var value = CardEntities.value_text(id, info)
			# A button has no value to show, its name tells what it does
			caption.text = value if value != "" else DeviceUtils.fit_text(entity_name(id), 15, 0.09)
			caption.modulate = CardEntities.ON_COLOR if active else Color.WHITE
		)

	## Whether the entity has a value to roll the wrist on right now.
	func _adjustable(id: String) -> bool:
		return !CardEntities.slider(id, state(id)).is_empty()

	## Pointed at a camera, its picture grows towards you and goes live, with when
	## motion was last seen under it; the other entities follow in a row below.
	func _build_camera(id: String, items: Array):
		var frame = camera_frame(_content, id, CAMERA_WIDTH, Vector3.ZERO)
		frame.fps = 4.0
		frame.live = true
		var caption = floating_label(_content, 15, Vector3.ZERO)
		var motion = items.filter(func(child): return CardEntities.domain_of(child.id) == "binary_sensor" \
			and CardEntities.attributes_of(state(child.id)).get("device_class") in ["motion", "occupancy", "presence"])
		_refreshers.append(func():
			var parts = [card.title]
			if !motion.is_empty():
				var info = state(motion[0].id)
				var since = UI.last_changed(info)
				if CardEntities.state_of(info) == "on":
					parts.append("motion now")
				elif since > 0:
					parts.append("motion " + UI.format_relative(int(since)))
			caption.text = " · ".join(parts)
		)
		var others = items.filter(func(child): return child.id != id and not motion.has(child))
		var place = func():
			var bottom = -frame.height / 2
			caption.position = Vector3(0, bottom - 0.016, 0.01)
			var row_y = bottom - 0.034 - BUBBLE_SIZE / 2
			var count = mini(others.size(), 5)
			for i in count:
				var bubble = _content.get_node_or_null("Bubble%d" % i)
				if bubble != null:
					bubble.position = Vector3((i - (count - 1) / 2.0) * BUBBLE_SPACING, row_y, 0)
			var low = row_y - BUBBLE_SIZE / 2 - 0.03 if count > 0 else bottom - 0.03
			bounds = Rect2(-CAMERA_WIDTH / 2, low, CAMERA_WIDTH, frame.height / 2 - low)
		for i in mini(others.size(), 5):
			var holder = Node3D.new()
			holder.name = "Bubble%d" % i
			_content.add_child(holder)
			if _adjustable(others[i].id):
				_knob_bubble(others[i].id, Vector3.ZERO, holder)
			else:
				_bubble(others[i].id, Vector3.ZERO, holder)
		frame.resized.connect(place)
		place.call()
		back = -0.004

	## A small knob: hold and roll the wrist to set the value; a click without turning
	## does the entity's shortcut (switch the light, play or pause).
	func _knob_bubble(id: String, center: Vector3, parent: Node3D = null):
		if parent == null:
			parent = _content
		var knob: Knob3D = KnobScene.instantiate()
		knob.size = Vector3(KNOB_BUBBLE_SIZE, KNOB_BUBBLE_SIZE, 0.014)
		knob.position = center
		parent.add_child(knob)
		knob.face_icon = CardEntities.icon(id, state(id))
		var caption = floating_label(parent, 15, center + Vector3(0, -KNOB_BUBBLE_SIZE / 2 - 0.016, 0.01))

		knob.on_value_changed.connect(func(value): card.set_slider(id, value))
		knob.on_pressed.connect(func(_from_afar):
			if CardEntities.has_shortcut(id):
				card.run_shortcut(id)
		)

		_refreshers.append(func():
			var info = state(id)
			var limits = CardEntities.slider(id, info)
			knob.disabled = limits.is_empty()
			if !limits.is_empty() && !knob.is_turning():
				knob.step = limits.step
				knob.min = limits.min
				knob.max = limits.max
				knob.value = limits.value
				var steps = (limits.max - limits.min) / limits.step if limits.step > 0 else INF
				knob.acceleration = 2.0 if steps > ACCELERATE_ABOVE_STEPS else 0.0
			knob.label_unit = ""
			# value_format is a format string: a percent sign is written twice
			var unit = str(limits.get("unit", ""))
			knob.value_format = "%s" + ((" " + unit) if unit == "%" else unit).replace("%", "%%")
			var look = CardEntities.orb_look(id, info)
			knob.accent = look.color if look.look == CardEntities.Look.ON else Color(0.75, 0.76, 0.8)
			knob.face_icon = CardEntities.icon(id, info)
			caption.text = DeviceUtils.fit_text(entity_name(id), 15, 0.09)
		)


## Within reach: physical controls to press and slide with the finger. The main
## entity is the header with its push button, the other controls are rows, readings
## are tiles, settings and diagnostics come last.
class Touch extends View:
	const WIDTH = 0.28
	const PADDING = 0.014
	const HEADER_HEIGHT = 0.06
	const ROW_HEIGHT = 0.044
	const SLIDER_HEIGHT = 0.03
	const TILE_HEIGHT = 0.058
	const SMALL_ROW_HEIGHT = 0.032
	const PUSH_SIZE = 0.04
	const GAP = 0.008
	## Top edge above the card's origin; a usual panel ends up about centred on it.
	const TOP = 0.09

	var _y := 0.0

	func build():
		var data: Array = card.get_children_data()
		var parts = CardEntities.split(data)
		var inner = WIDTH - PADDING * 2
		var left = -WIDTH / 2 + PADDING
		_y = -PADDING

		_header(parts.main, data.find(parts.main) if parts.main != null else -1, left, inner)

		var rows = parts.primary.filter(_is_control) + parts.config
		var tiles = parts.primary.filter(func(child): return !_is_control(child))

		for child in rows:
			_row(child, data.find(child), left, inner)

		if !tiles.is_empty():
			_y -= GAP
			var tile_width = (inner - GAP) / 2
			for index in range(tiles.size()):
				var column = index % 2
				if column == 0 && index > 0:
					_y -= TILE_HEIGHT + GAP
				_tile(tiles[index], data.find(tiles[index]), Vector3(left + column * (tile_width + GAP) + tile_width / 2, _y - TILE_HEIGHT / 2, 0), tile_width)
			_y -= TILE_HEIGHT + GAP

		if !parts.diagnostic.is_empty():
			_y -= GAP
			_diagnostics(parts.diagnostic, data, left, inner)

		var height = -_y + PADDING
		var panel = UI.backdrop(_content, Vector2(WIDTH, height))
		panel.position = Vector3(0, -height / 2, back)

		# The top edge stays put, so opening the diagnostics grows the panel downwards
		_content.position.y = TOP
		bounds = Rect2(-WIDTH / 2, TOP - height, WIDTH, height)

	## Rows for entities a finger can operate (push button or slider).
	func _is_control(child) -> bool:
		return CardEntities.has_shortcut(child.id) || !CardEntities.slider(child.id, state(child.id)).is_empty() \
			|| CardEntities.domain_of(child.id) in ["number", "input_number", "select", "input_select", "climate", "lock", "cover"]

	func _header(main, index: int, left: float, inner: float):
		var right = WIDTH / 2 - PADDING
		if card.is_summoned():
			var close = UI.icon_button(_content, "close", Vector3(right - 0.015, _y - HEADER_HEIGHT / 2, 0), 0.03)
			close.on_button_up.connect(card.dismiss)
			right -= 0.03 + GAP

		if main != null && CardEntities.has_shortcut(main.id):
			_push_button(main.id, Vector3(right - PUSH_SIZE / 2, _y - HEADER_HEIGHT / 2, 0))
			right -= PUSH_SIZE + GAP

		# The device's name opens the main entity's full widget
		var title_width = right - left
		var title_button = flat_button(_content, Vector2(title_width, HEADER_HEIGHT - 0.01), Vector3(left + title_width / 2, _y - HEADER_HEIGHT / 2, 0))
		if index >= 0:
			title_button.on_button_up.connect(func(): card.toggle_popout(index))
		else:
			title_button.disabled = true

		var z = title_button.size.z + 0.002
		var icon = label(_content, card.device_icon, 26, Vector3(left + 0.02, _y - HEADER_HEIGHT / 2, z), HORIZONTAL_ALIGNMENT_CENTER, true)
		var name_label = label(_content, "", 18, Vector3(left + 0.04, _y - HEADER_HEIGHT / 2 + 0.008, z))
		var sub = label(_content, "", 13, Vector3(left + 0.04, _y - HEADER_HEIGHT / 2 - 0.011, z))
		sub.modulate = DIM
		UI.fit_label(name_label, card.title, title_width - 0.05)

		_refreshers.append(func():
			var info = state(main.id) if main != null else null
			var active = main != null && CardEntities.is_active(main.id, info)
			icon.text = CardEntities.icon(main.id, info) if main != null else card.device_icon
			icon.modulate = CardEntities.ON_COLOR if active else Color.WHITE
			UI.fit_label(sub, CardEntities.value_text(main.id, info) if main != null else "", title_width - 0.05)
		)
		_y -= HEADER_HEIGHT

		if main != null:
			_slider(main.id, left, inner)

	## A push button with depth, for the entity's shortcut: a press with the finger
	## moves it in like a real switch.
	func _push_button(id: String, at: Vector3) -> Button3D:
		var button = UI.icon_button(_content, "power_settings_new", at, PUSH_SIZE)
		button.size = Vector3(PUSH_SIZE, PUSH_SIZE, 0.016)
		button.on_button_up.connect(func(): card.run_shortcut(id))
		var icon = icon_label(button)
		_refreshers.append(func():
			var info = state(id)
			icon.text = _action_icon(id, info)
			icon.modulate = CardEntities.ON_COLOR if CardEntities.is_active(id, info) else Color.WHITE
			UI.dim_button(button, CardEntities.shortcut(id, info).is_empty())
		)
		return button

	func _action_icon(id: String, info) -> String:
		match CardEntities.domain_of(id):
			"cover":
				return "keyboard_arrow_down" if CardEntities.state_of(info) in ["open", "opening"] else "keyboard_arrow_up"
			"media_player":
				return "pause" if CardEntities.state_of(info) == "playing" else "play_arrow"
			"button", "input_button", "scene", "script":
				return "touch_app"
		return "power_settings_new"

	func _slider(id: String, left: float, inner: float):
		var spec = CardEntities.slider(id, state(id))
		if spec.is_empty():
			return
		var slider = UI.slider(_content, Vector3(left + inner / 2, _y - SLIDER_HEIGHT / 2, 0), inner, spec.min, spec.max, spec.step)
		slider.value = spec.value
		slider.on_value_changed.connect(func(value): card.set_slider(id, value))
		_refreshers.append(func():
			var current = CardEntities.slider(id, state(id))
			if !current.is_empty():
				slider.value = current.value
		)
		_y -= SLIDER_HEIGHT + GAP / 2

	## A row: icon, name and value, pressing it opens the full widget; a push button
	## at the end for the shortcut, a slider below if the entity has one.
	func _row(child: Dictionary, index: int, left: float, inner: float):
		var id: String = child.id
		var width = inner
		if CardEntities.has_shortcut(id):
			_push_button(id, Vector3(left + inner - PUSH_SIZE / 2, _y - ROW_HEIGHT / 2, 0))
			width -= PUSH_SIZE + GAP

		_entity_line(id, index, Vector3(left + width / 2, _y - ROW_HEIGHT / 2, 0), Vector2(width, ROW_HEIGHT - 0.006), 15, 13)
		_y -= ROW_HEIGHT
		_slider(id, left, inner)

	## Name left, value right, on a flat button that opens the full widget.
	func _entity_line(id: String, index: int, center: Vector3, size: Vector2, font_size: int, value_size: int, with_icon := true):
		var button = flat_button(_content, size, center)
		button.on_button_up.connect(func(): card.toggle_popout(index))
		var z = button.size.z + 0.002
		var x = center.x - size.x / 2 + 0.012
		var icon: Label3D = null
		if with_icon:
			icon = label(_content, "", font_size + 4, Vector3(x + 0.004, center.y, z), HORIZONTAL_ALIGNMENT_CENTER, true)
			x += 0.02
		var name_label = label(_content, "", font_size, Vector3(x, center.y, z))
		var value = label(_content, "", value_size, Vector3(center.x + size.x / 2 - 0.01, center.y, z), HORIZONTAL_ALIGNMENT_RIGHT)
		value.modulate = DIM

		_refreshers.append(func():
			var info = state(id)
			var value_text = CardEntities.value_text(id, info)
			var value_width = DeviceUtils.text_width(value_text, value_size) + 0.012
			UI.fit_label(value, value_text, size.x * 0.45)
			UI.fit_label(name_label, entity_name(id), size.x - (x - (center.x - size.x / 2)) - minf(value_width, size.x * 0.45) - 0.014)
			if icon != null:
				icon.text = CardEntities.icon(id, info)
				icon.modulate = CardEntities.ON_COLOR if CardEntities.is_active(id, info) else Color.WHITE
			name_label.modulate.a = 0.45 if info != null && CardEntities.is_unavailable(info) else 1.0
		)

	## A reading: big value, small name above it. Pressing it opens the full widget.
	func _tile(child: Dictionary, index: int, center: Vector3, width: float):
		var id: String = child.id
		var button = flat_button(_content, Vector2(width, TILE_HEIGHT), center)
		button.on_button_up.connect(func(): card.toggle_popout(index))
		var z = button.size.z + 0.002
		var x = center.x - width / 2 + 0.01
		var icon = label(_content, "", 14, Vector3(x + 0.004, center.y + 0.014, z), HORIZONTAL_ALIGNMENT_CENTER, true)
		var name_label = label(_content, "", 12, Vector3(x + 0.014, center.y + 0.014, z))
		name_label.modulate = DIM
		var value = label(_content, "", 20, Vector3(x, center.y - 0.009, z))

		_refreshers.append(func():
			var info = state(id)
			icon.text = CardEntities.icon(id, info)
			icon.modulate = CardEntities.ON_COLOR if CardEntities.is_active(id, info) else DIM
			UI.fit_label(name_label, entity_name(id), width - 0.034)
			UI.fit_label(value, CardEntities.value_text(id, info), width - 0.016)
		)

	## One folded line, "Diagnostics · 231 V · Up to date"; opened, a small row each.
	func _diagnostics(children: Array, data: Array, left: float, inner: float):
		var center = Vector3(left + inner / 2, _y - SMALL_ROW_HEIGHT / 2, 0)
		var toggle = flat_button(_content, Vector2(inner, SMALL_ROW_HEIGHT), center)
		toggle.on_button_up.connect(card.toggle_diagnostics)
		var z = toggle.size.z + 0.002
		var chevron = label(_content, "expand_less" if card.diagnostics_open else "expand_more", 16, Vector3(left + 0.014, center.y, z), HORIZONTAL_ALIGNMENT_CENTER, true)
		chevron.modulate = DIM
		var title = label(_content, "Diagnostics", 13, Vector3(left + 0.028, center.y, z))
		title.modulate = DIM
		var summary = label(_content, "", 12, Vector3(left + inner - 0.01, center.y, z), HORIZONTAL_ALIGNMENT_RIGHT)
		summary.modulate = DIM
		_y -= SMALL_ROW_HEIGHT

		if card.diagnostics_open:
			summary.visible = false
			for child in children:
				_y -= GAP / 2
				_entity_line(child.id, data.find(child), Vector3(left + inner / 2, _y - SMALL_ROW_HEIGHT / 2, 0), Vector2(inner, SMALL_ROW_HEIGHT), 12, 12)
				_y -= SMALL_ROW_HEIGHT
			return

		_refreshers.append(func():
			var values = children.slice(0, 2).map(func(child): return CardEntities.value_text(child.id, state(child.id)))
			UI.fit_label(summary, " · ".join(values), inner - 0.1)
		)
