const HASS_API = preload ("../hass.gd")

var api: HASS_API
var integration_exists: bool = false

func _init(hass: HASS_API):
	self.api = hass
	test_integration.call_deferred()

func test_integration():
	var response = await api.connection.send_request_packet({
		"type": "immersive_home/register",
		"device_id": OS.get_unique_id(),
		"name": OS.get_model_name(),
		"version": OS.get_version(),
		"platform": OS.get_name(),
	})

	# Home Assistant also answers when the integration isn't installed, with success: false
	integration_exists = response.status == Promise.Status.RESOLVED&&response.payload.get("success") == true

	if integration_exists:
		subscribe_notifications()
		api.on_integration_ready.emit()

## Shows the notifications Home Assistant sends to this headset (its notify entity).
## Integrations older than the notify entity answer with an error, which is ignored.
func subscribe_notifications():
	api.connection.send_subscribe_packet({
		"type": "immersive_home/notifications/subscribe",
		"device_id": OS.get_unique_id(),
	}, func(packet: Dictionary):
		if packet.get("type") != "event" or not (packet.get("event") is Dictionary):
			return

		var message = str(packet.event.get("message", ""))
		var title = packet.event.get("title")
		if title != null and str(title) != "":
			message = "%s\n%s" % [title, message]
		EventSystem.notify(message)
	)
