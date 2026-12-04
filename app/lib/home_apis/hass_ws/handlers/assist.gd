extends VoiceHandler

const HASS_API = preload ("../hass.gd")
const VoiceHandler = preload ("res://lib/home_apis/voice_handler.gd")

## Max audio kept while waiting for the pipeline to start: 5 s of 16 kHz 16 bit mono.
const MAX_PENDING_BYTES = 16000 * 2 * 5
## How long to wait for run-start before allowing a new pipeline request.
const START_TIMEOUT_MS = 10000

var api: HASS_API
var pipe_running := false
## True between requesting a pipeline run and receiving its run-start event.
var pipe_starting := false
## Audio captured while the pipeline was starting, sent once it is running.
var pending_audio := PackedByteArray()
var pipe_start_time := 0
var handler_id := 0
## The stage the current run started at: "wake_word", or "stt" for push to talk.
var pipe_stage := ""
## Push to talk was pressed while a wake word run was going: that run is ended and
## a run starting at speech to text follows once it has. Audio meanwhile is kept.
var listen_next := false
## The audio ended before the run started: the end is sent after the kept audio.
var end_pending := false
var wake_word = null:
	set(value):
		if value != wake_word&&value != null:
			on_wake_word.emit(value)
		wake_word = value

var stt_message = null:
	set(value):
		if value != stt_message&&value != null:
			on_stt_message.emit(value)
		stt_message = value

var tts_message = null:
	set(value):
		if value != tts_message&&value != null:
			on_tts_message.emit(value)
		tts_message = value

var tts_sound = null:
	set(value):
		if value != tts_sound&&value != null:
			on_tts_sound.emit(value)
		tts_sound = value

func _init(hass: HASS_API):
	self.api = hass

	api.connection.on_packed_received.connect(handle_message)

func start_wakeword() -> bool:
	_drop_stale_start()

	if pipe_running or pipe_starting or listen_next:
		return false

	pending_audio.clear()
	end_pending = false
	_run("wake_word")
	return true

func start_listening() -> bool:
	_drop_stale_start()

	if pipe_stage == "stt" and (pipe_running or pipe_starting):
		return false

	pending_audio.clear()
	end_pending = false

	if pipe_running or pipe_starting:
		# A wake word run is going: end its audio, which ends the run. Before
		# run-start there's no handler id to end it with, that happens on run-start.
		listen_next = true
		if pipe_running:
			_send_audio(PackedByteArray())
		return true

	_run("stt")
	return true

## Gives up on a start request Home Assistant never confirmed.
func _drop_stale_start():
	if pipe_starting and Time.get_ticks_msec() - pipe_start_time > START_TIMEOUT_MS:
		pipe_starting = false
		pipe_stage = ""

func _run(stage: String):
	pipe_starting = true
	pipe_stage = stage
	pipe_start_time = Time.get_ticks_msec()

	var input = {"sample_rate": 16000}
	if stage == "wake_word":
		input["timeout"] = 5

	api.connection.send_packet({
		"type": "assist_pipeline/run",
		"start_stage": stage,
		"end_stage": "tts",
		"input": input,
		"timeout": 60
	}, true)

func send_data(data: PackedByteArray) -> void:
	if listen_next or (pipe_starting and not pipe_running):
		# Keep the first words (the wake word, or the command) instead of dropping them.
		if data.size() > 0:
			pending_audio.append_array(data)
			if pending_audio.size() > MAX_PENDING_BYTES:
				pending_audio = pending_audio.slice(pending_audio.size() - MAX_PENDING_BYTES)
		else:
			end_pending = true
	elif pipe_running:
		_send_audio(data)

## Sends audio to the running pipeline, prefixed with the handler id in 8 bits.
## An empty array tells Home Assistant the audio stream has ended.
func _send_audio(data: PackedByteArray) -> void:
	var stream = PackedByteArray()

	stream.resize(1)
	stream.encode_s8(0, handler_id)
	stream.append_array(data)

	api.connection.send_raw(stream)

func handle_message(message: Dictionary):
	if message["type"] != "event":
		return

	var event = message["event"]

	if event.has("type") == false:
		return

	match event["type"]:
		"run-start":
			pipe_running = true
			pipe_starting = false
			handler_id = event["data"]["runner_data"]["stt_binary_handler_id"]

			if listen_next:
				# Push to talk came in while this wake word run was starting: end it,
				# the audio kept so far goes to the run that follows.
				_send_audio(PackedByteArray())
			elif pending_audio.size() > 0:
				_send_audio(pending_audio)
				pending_audio.clear()

			if end_pending and not listen_next:
				end_pending = false
				_send_audio(PackedByteArray())
		"wake_word-end":
			if pipe_running == false:
				return

			if event["data"]["wake_word_output"].has("wake_word_phrase") == false:
				return
			
			wake_word = event["data"]["wake_word_output"]["wake_word_phrase"]
		"stt-end":
			if pipe_running == false:
				return

			if event["data"]["stt_output"].has("text") == false:
				return

			stt_message = event["data"]["stt_output"]["text"]
		"intent-end":
			if pipe_running == false:
				return

			tts_message = event["data"]["intent_output"]["response"]["speech"]["plain"]["speech"]
		"tts-end":
			if pipe_running == false:
				return

			if event["data"]["tts_output"].has("url") == false:
				return

			var headers = PackedStringArray(["Authorization: Bearer %s" % api.token, "Content-Type: application/json"])
			var url = api.get_http_url() + event["data"]["tts_output"]["url"]

			Request.request(url, headers, HTTPClient.METHOD_GET)

			var response = await Request.request_completed

			if response[0] != HTTPRequest.RESULT_SUCCESS:
				return
			
			var sound = AudioStreamMP3.new()
			sound.data = response[3]

			tts_sound = sound
		"error":
			# The wake word run ended on purpose for push to talk isn't an error.
			if listen_next:
				return
			if event["data"]["code"] == "stt-no-text-recognized" or pipe_stage == "stt":
				on_error.emit()
		"run-end":
			pipe_running = false
			pipe_starting = false
			pipe_stage = ""
			wake_word = null
			handler_id = 0

			if listen_next:
				listen_next = false
				_run("stt")
			else:
				pending_audio.clear()
				end_pending = false
		_:
			pass
