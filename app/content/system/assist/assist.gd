extends Node3D

const VoiceAssistant = preload ("res://lib/home_apis/voice_handler.gd")
const Downsampler = preload ("res://lib/utils/downsampler.gd")
const VoiceCard = preload ("./voice_card.gd")

## Sample rate Home Assistant expects (see the assist handler's pipeline input).
const target_freq = 16000
## After push to talk, how long the microphone stays open while waiting for the
## first words. Once you speak, it closes after the AudioTimer's pause as usual.
const LISTEN_WAIT_MS = 6000
## Audio kept from just before you start speaking after push to talk: 0.5 s of
## 16 kHz 16 bit mono, so the first syllable isn't cut off.
const PREROLL_BYTES = 16000
## Where the card shows: meters in front of you, and how far its top edge is below your eyes.
const CARD_DISTANCE = 0.6
const CARD_DROP = 0.08
## Seconds the answer stays up once it has been spoken, and a failure message.
const ANSWER_SHOW_TIME = 5.0
const FAILED_SHOW_TIME = 2.5

var effect: AudioEffectCapture
var downsampler: Downsampler
@export var input_threshold: float = 0.05
@onready var audio_recorder: AudioStreamPlayer = $AudioStreamRecord
@onready var audio_timer: Timer = $AudioTimer
@onready var visual_timer: Timer = $VisualTimer
@onready var audio_player_3d: AudioStreamPlayer3D = $AudioStreamPlayer3D
@onready var card: VoiceCard = $Card

var running := false
var voice_assistant: VoiceAssistant
## Until when (ticks in ms) push to talk keeps the microphone open in silence.
var _listen_until := 0
## Push to talk was pressed, but nothing was said yet. Until then the audio is held
## back, as speech to text engines make up sentences from silence and noise.
var _waiting_for_speech := false
var _preroll := PackedByteArray()

func _ready():
	var index = AudioServer.get_bus_index("Record")
	effect = AudioServer.get_bus_effect(index, 0)
	# The capture effect delivers frames at the engine's mix rate, which differs per device.
	downsampler = Downsampler.new(AudioServer.get_mix_rate(), target_freq)

	card.visible = false

	if !HomeApi.has_connected():
		await HomeApi.on_connect

	voice_assistant = HomeApi.get_voice_assistant()

	if voice_assistant == null:
		return

	finish()

	audio_timer.timeout.connect(func():
		# Ends the audio stream. After push to talk without a word, no audio was
		# sent at all, so Home Assistant has nothing to transcribe and reports an error.
		_waiting_for_speech=false
		_preroll.clear()
		voice_assistant.send_data(PackedByteArray())
	)

	voice_assistant.on_wake_word.connect(func(_text):
		_show_listening()
	)

	voice_assistant.on_stt_message.connect(func(text):
		card.heard(text)
	)
	voice_assistant.on_tts_message.connect(func(text):
		card.answer(text)
	)

	voice_assistant.on_tts_sound.connect(func(audio):
		audio_player_3d.stream=audio
		audio_player_3d.play()
		visual_timer.start(ANSWER_SHOW_TIME)
		running=false
	)

	voice_assistant.on_error.connect(func():
		running=false
		_listen_until=0
		_waiting_for_speech=false
		_preroll.clear()
		card.failed()
		visual_timer.start(FAILED_SHOW_TIME)
	)

	visual_timer.timeout.connect(func():
		if audio_player_3d.playing == false:
			finish()
		else:
			await audio_player_3d.finished
			finish()
	)

## Push to talk: listens for a command right away, without the wake word.
func listen():
	if voice_assistant == null:
		EventSystem.notify("The voice assistant needs a connection to Home Assistant.", EventNotify.Type.WARNING)
		return

	if voice_assistant.start_listening() == false:
		return

	_show_listening()
	_listen_until = Time.get_ticks_msec() + LISTEN_WAIT_MS
	_waiting_for_speech = true
	_preroll.clear()
	audio_timer.start()

## Shows the card in front of you, a little below eye level, while the assistant listens.
func _show_listening():
	var forward = -App.camera.global_transform.basis.z
	forward.y = 0
	if forward.length() < 0.01:
		forward = Vector3.FORWARD
	global_position = App.camera.global_position + forward.normalized() * CARD_DISTANCE + Vector3.DOWN * CARD_DROP
	global_transform.basis = Basis.looking_at(global_position - App.camera.global_position)
	card.listen()
	running = true

func finish():
	if running:
		return

	if card.visible:
		card.close()

func _process(_delta):
	if voice_assistant == null:
		return

	var sterioData: PackedVector2Array = effect.get_buffer(effect.get_frames_available())

	if sterioData.size() == 0:
		return

	var result := downsampler.process(sterioData)
	var data: PackedByteArray = result.data
	if card.visible:
		card.set_level(result.peak)

	if result.peak > input_threshold:
		if audio_timer.is_stopped():
			voice_assistant.start_wakeword()

		audio_timer.start()
		# Speaking: from now on the usual pause ends the command.
		_listen_until = 0
		if _waiting_for_speech:
			_waiting_for_speech = false
			if _preroll.size() > 0:
				voice_assistant.send_data(_preroll)
			_preroll.clear()
	elif Time.get_ticks_msec() < _listen_until:
		# Push to talk: keep listening until the first words come.
		audio_timer.start()

	if audio_timer.is_stopped() == false:
		if _waiting_for_speech:
			_preroll.append_array(data)
			if _preroll.size() > PREROLL_BYTES:
				_preroll = _preroll.slice(_preroll.size() - PREROLL_BYTES)
		else:
			voice_assistant.send_data(data)
