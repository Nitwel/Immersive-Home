# Integration
**Inherits:** [RefCounted](https://docs.godotengine.org/en/stable/classes/class_refcounted.html)

## Properties

| Name                                           | Type                                                                   | Default |
| ---------------------------------------------- | ---------------------------------------------------------------------- | ------- |
| [api](#prop-api)                               | [Hass](/reference/lib--home_apis--hass_ws--hass.html)                  |         |
| [integration_exists](#prop-integration-exists) | [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) | `false` |

## Methods

| Returns                                                                      | Name                                                                            |
| ---------------------------------------------------------------------------- | ------------------------------------------------------------------------------- |
| void                                                                         | [_init](#-init) ( hass: [Hass](/reference/lib--home_apis--hass_ws--hass.html) ) |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [subscribe_notifications](#subscribe-notifications) (  )                        |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [test_integration](#test-integration) (  )                                      |

## Constants

### HASS_API = `<Object>` {#const-HASS-API}

No description provided yet.

## Property Descriptions

### api: [Hass](/reference/lib--home_apis--hass_ws--hass.html) {#prop-api}

No description provided yet.

### integration_exists: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#prop-integration-exists}

No description provided yet.

## Method Descriptions

### _init (hass: [Hass](/reference/lib--home_apis--hass_ws--hass.html)  ) -> void {#-init}

No description provided yet.

### subscribe_notifications ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#subscribe-notifications}

Shows the notifications Home Assistant sends to this headset (its notify entity). Integrations older than the notify entity answer with an error, which is ignored.

### test_integration ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#test-integration}

No description provided yet.
