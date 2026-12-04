# HouseSync
**Inherits:** [Node](https://docs.godotengine.org/en/stable/classes/class_node.html)

## Description

Keeps the house in sync with the floor plan the Immersive Home integration stores in Home Assistant. That floor plan is the source of truth, so every headset connected to the same Home Assistant shows the same rooms, doors and entities.

- On connect the headset subscribes to the floor plan. If Home Assistant has none yet, the headset shares its house. Otherwise the house is replaced by the shared one, unless only this headset changed it since they were last in sync (e.g. while offline), then its changes are sent instead. - Changes made on the headset are sent a moment later, as a change on top of the revision the headset last saw. Home Assistant refuses it if another headset changed the floor plan meanwhile; the newer floor plan then replaces the house and the refused changes are kept in a backup file (BACKUP_DIR). - Changes from other headsets replace the house as they arrive, once the house isn't being edited.  The floor plan is in the house frame, which every headset places in its own tracking space (see floor_plan.gd). A headset that loads the house for the first time has to line it up once (QR code or Fix in the Room Setup), from then on its spatial anchor keeps it in place.  Without the integration nothing is synced and the house only lives on the headset. Integrations from before revisions only get a copy of the house, as they used to.

## Properties

| Name                                     | Type                                                                         | Default |
| ---------------------------------------- | ---------------------------------------------------------------------------- | ------- |
| [_api](#prop--api)                       | [Node](https://docs.godotengine.org/en/stable/classes/class_node.html)       | `null`  |
| [_legacy](#prop--legacy)                 | [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)       | `false` |
| [_legacy_sent](#prop--legacy-sent)       | [String](https://docs.godotengine.org/en/stable/classes/class_string.html)   | `""`    |
| [_pending](#prop--pending)               | [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | `null`  |
| [_pending_timer](#prop--pending-timer)   | [Timer](https://docs.godotengine.org/en/stable/classes/class_timer.html)     |         |
| [_revision](#prop--revision)             | [int](https://docs.godotengine.org/en/stable/classes/class_int.html)         | `-1`    |
| [_saving](#prop--saving)                 | [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)       | `false` |
| [_unsubscribe](#prop--unsubscribe)       | [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | `null`  |
| [_upload_again](#prop--upload-again)     | [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)       | `false` |
| [_upload_timer](#prop--upload-timer)     | [Timer](https://docs.godotengine.org/en/stable/classes/class_timer.html)     |         |
| [_uploading](#prop--uploading)           | [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)       | `false` |
| [_uploading_plan](#prop--uploading-plan) | [String](https://docs.godotengine.org/en/stable/classes/class_string.html)   | `""`    |

## Methods

| Returns                                                                      | Name                                                                                                                                                                                               |
| ---------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [_apply](#-apply) ( plan: [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html), revision: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) )     |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [_apply_pending](#-apply-pending) (  )                                                                                                                                                             |
| [String](https://docs.godotengine.org/en/stable/classes/class_string.html)   | [_backup](#-backup) (  )                                                                                                                                                                           |
| [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)       | [_is_house_busy](#-is-house-busy) (  )                                                                                                                                                             |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [_mark_synced](#-mark-synced) ( revision: [int](https://docs.godotengine.org/en/stable/classes/class_int.html), plan: [String](https://docs.godotengine.org/en/stable/classes/class_string.html) ) |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [_on_floor_plan](#-on-floor-plan) ( data: [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html) )                                                                     |
| void                                                                         | [_ready](#-ready) (  )                                                                                                                                                                             |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [_upload](#-upload) (  )                                                                                                                                                                           |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [_upload_now](#-upload-now) (  )                                                                                                                                                                   |
| [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)       | [has_unshared_changes](#has-unshared-changes) (  )                                                                                                                                                 |
| [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html)       | [is_syncing](#is-syncing) (  )                                                                                                                                                                     |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [start](#start) ( api: [Node](https://docs.godotengine.org/en/stable/classes/class_node.html) )                                                                                                    |
| [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) | [stop](#stop) (  )                                                                                                                                                                                 |

## Signals

### on_applied ( ) {#on-applied}

Emitted when the floor plan from Home Assistant replaced the house.

## Constants

### BACKUP_DIR = `"user://house_backups"` {#const-BACKUP-DIR}

Where house changes that were replaced by another headset's are kept.

### BUSY_RETRY = `1.0` {#const-BUSY-RETRY}

Seconds between checks whether a floor plan from Home Assistant can replace the house, while the house is being edited.

### FloorPlan = `<Object>` {#const-FloorPlan}

No description provided yet.

### UPLOAD_DELAY = `2.0` {#const-UPLOAD-DELAY}

Seconds to wait after the house changed before sending it, moving things around saves the house many times in a row.

## Property Descriptions

### _api: [Node](https://docs.godotengine.org/en/stable/classes/class_node.html) {#prop--api}

The adapter syncing, null while not syncing.

### _legacy: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#prop--legacy}

The integration predates revisions: it only gets a copy of the house.

### _legacy_sent: [String](https://docs.godotengine.org/en/stable/classes/class_string.html) {#prop--legacy-sent}

canonical() of the floor plan last sent to a legacy integration.

### _pending: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#prop--pending}

A floor plan waiting for the house edit to finish: {floor_plan, revision}

### _pending_timer: [Timer](https://docs.godotengine.org/en/stable/classes/class_timer.html) {#prop--pending-timer}

No description provided yet.

### _revision: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) {#prop--revision}

Revision of the floor plan in Home Assistant this headset knows of, -1 until it arrived on this connection.

### _saving: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#prop--saving}

Saving the house for the sync itself, it doesn't need to be sent.

### _unsubscribe: [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#prop--unsubscribe}

No description provided yet.

### _upload_again: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#prop--upload-again}

No description provided yet.

### _upload_timer: [Timer](https://docs.godotengine.org/en/stable/classes/class_timer.html) {#prop--upload-timer}

No description provided yet.

### _uploading: [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#prop--uploading}

No description provided yet.

### _uploading_plan: [String](https://docs.godotengine.org/en/stable/classes/class_string.html) {#prop--uploading-plan}

canonical() of the floor plan being sent.

## Method Descriptions

### _apply (plan: [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html) , revision: [int](https://docs.godotengine.org/en/stable/classes/class_int.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-apply}

Replaces the house with `plan`, once it isn't being edited.

### _apply_pending ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-apply-pending}

No description provided yet.

### _backup ( ) -> [String](https://docs.godotengine.org/en/stable/classes/class_string.html) {#-backup}

Saves the house as it is to BACKUP_DIR, returns the file.

### _is_house_busy ( ) -> [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#-is-house-busy}

No description provided yet.

### _mark_synced (revision: [int](https://docs.godotengine.org/en/stable/classes/class_int.html) , plan: [String](https://docs.godotengine.org/en/stable/classes/class_string.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-mark-synced}

The house is in sync with the floor plan at `revision`, `plan` is its canonical().

### _on_floor_plan (data: [Dictionary](https://docs.godotengine.org/en/stable/classes/class_dictionary.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-on-floor-plan}

No description provided yet.

### _ready ( ) -> void {#-ready}

No description provided yet.

### _upload ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-upload}

No description provided yet.

### _upload_now ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#-upload-now}

No description provided yet.

### has_unshared_changes ( ) -> [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#has-unshared-changes}

Whether the house has changes that aren't shared yet.

### is_syncing ( ) -> [bool](https://docs.godotengine.org/en/stable/classes/class_bool.html) {#is-syncing}

Whether the house is being synced right now.

### start (api: [Node](https://docs.godotengine.org/en/stable/classes/class_node.html)  ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#start}

Starts syncing with `api`, an adapter with subscribe_floor_plan and update_floor_plan.

### stop ( ) -> [Variant](https://docs.godotengine.org/en/stable/classes/class_variant.html) {#stop}

Stops syncing, e.g. when the connection is lost. Changes made meanwhile are sent on the next start.
