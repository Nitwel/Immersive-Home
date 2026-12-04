signal on_wake_word(wake_word: String)
signal on_stt_message(message: String)
signal on_tts_message(message: String)
signal on_tts_sound(sound: AudioStreamMP3)
signal on_error()

## Starts listening for the wake word. Returns false if a run is already going.
func start_wakeword() -> bool:
	return false

## Starts listening for a command right away, without the wake word (push to talk).
## Returns false if the adapter can't, or is already listening for a command.
func start_listening() -> bool:
	return false

func send_data(data: PackedByteArray) -> void:
	pass
