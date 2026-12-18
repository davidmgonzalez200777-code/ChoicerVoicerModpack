class_name AudioInterfaceManagerBufferless extends Node




signal idled


enum INTERFACE_STATE{IDLE, FIRST, AGAIN, ENACT, WINCE, PAUSE, RENEW}


const FRAMES_PER_SECOND: int = 60
const PIXELS_PER_FRAME: int = 3
const PIXELS_PER_SECOND: int = PIXELS_PER_FRAME * FRAMES_PER_SECOND


@export var waveform_display: WaveformDisplay
@export var waveform_drawers_container: Control
@export var playbar: Control
@export var spectrum_aggregate_vclip: SpectrumAggregateFinite
@export var spectrum_aggregate_plmic: SpectrumAggregateFinite
@export var audio_spectrum_sampler_vclip: AudioSpectrumSampler
@export var audio_spectrum_sampler_plmic: AudioSpectrumSampler
@export var audio_player_vclip: AudioStreamPlayer
@export var audio_player_pecho: AudioStreamPlayer


var state: INTERFACE_STATE: set = _set_interface_state
var _session_token: int = 0
var _cv_plus_aborted_in_preroll: bool = false
var _cv_plus_finishing_take: bool = false


func _is_dub_mode_owner() -> bool:
	if !is_instance_valid(owner):
		return false
	if owner.name == "DubMode" or owner.scene_file_path.ends_with("dub_mode.tscn"):
		return true
	return false


func cv_plus_was_preroll_aborted() -> bool:
	return _cv_plus_aborted_in_preroll


func cv_plus_is_finishing() -> bool:
	return _cv_plus_finishing_take


func load_omniclip(oc: OmniClip) -> void :
	if !is_instance_valid(oc) or !is_instance_valid(oc.clip_audio):
		return
	if (process_mode != Node.PROCESS_MODE_DISABLED): process_mode = Node.PROCESS_MODE_DISABLED
	for spectrum_aggregate: SpectrumAggregateFinite in [spectrum_aggregate_vclip, spectrum_aggregate_plmic]:
		if !spectrum_aggregate: continue
		spectrum_aggregate.clear()
		spectrum_aggregate.sample_index = 0
		spectrum_aggregate.resize_from_stream(oc.clip_audio)
	if is_instance_valid(waveform_drawers_container):
		waveform_drawers_container.custom_minimum_size.x = floori(PIXELS_PER_SECOND * oc.clip_audio.get_length())
		for child: Node in waveform_drawers_container.get_children():
			if child is WaveformDrawer: child.queue_redraw()
	if is_instance_valid(audio_player_vclip):
		audio_player_vclip.stop()
		audio_player_vclip.stream = oc.clip_audio
	reset_playbar()
func idle() -> void : state = INTERFACE_STATE.IDLE
func first() -> void : state = INTERFACE_STATE.FIRST
func again() -> void : state = INTERFACE_STATE.AGAIN
func enact() -> void : state = INTERFACE_STATE.ENACT
func wince() -> void : state = INTERFACE_STATE.WINCE
func pause() -> void : state = INTERFACE_STATE.PAUSE
func renew() -> void : state = INTERFACE_STATE.RENEW
func reset_playbar() -> void :
	if is_instance_valid(playbar):
		playbar.position.x = 0
func reset_plmic_sampling(reset_index: bool = true) -> void :
	if !is_instance_valid(spectrum_aggregate_plmic) or !is_instance_valid(audio_player_vclip) or !is_instance_valid(audio_player_vclip.stream):
		return
	spectrum_aggregate_plmic.clear()
	spectrum_aggregate_plmic.resize_from_stream(audio_player_vclip.stream)
	if reset_index: spectrum_aggregate_plmic.sample_index = 0


func apply_slow_mo_state(enabled: bool) -> void:
	if !is_instance_valid(audio_player_vclip):
		return
	if state == INTERFACE_STATE.AGAIN:
		audio_player_vclip.pitch_scale = 0.75 if enabled else 1.0
	else:
		audio_player_vclip.pitch_scale = 1.0


func _set_interface_state(value: INTERFACE_STATE) -> void :
	var prev_state := state
	state = value
	_session_token += 1
	var token := _session_token

	match state:
		INTERFACE_STATE.IDLE:
			if (process_mode != Node.PROCESS_MODE_DISABLED): process_mode = Node.PROCESS_MODE_DISABLED
			if is_instance_valid(audio_player_vclip):
				if audio_player_vclip.stream_paused: audio_player_vclip.stream_paused = false
				if audio_player_vclip.playing: audio_player_vclip.stop()
				audio_player_vclip.pitch_scale = 1.0
				if audio_player_vclip.bus != "Vclip": audio_player_vclip.bus = "Vclip"
			if is_instance_valid(audio_player_pecho):
				if audio_player_pecho.stream_paused: audio_player_pecho.stream_paused = false
				if audio_player_pecho.playing: audio_player_pecho.stop()
			if is_instance_valid(audio_spectrum_sampler_vclip) and audio_spectrum_sampler_vclip.playing:
				audio_spectrum_sampler_vclip.stop()
			if is_instance_valid(audio_spectrum_sampler_plmic) and audio_spectrum_sampler_plmic.playing:
				audio_spectrum_sampler_plmic.stop()
			var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
			if prev_state == INTERFACE_STATE.ENACT and is_instance_valid(pre_roll) and pre_roll.state == PreRollController.State.PREROLL:
				_cv_plus_aborted_in_preroll = true
				pre_roll.cancel()
				MicrophoneService.cv_plus_preroll_active = false
				MicrophoneService._cv_plus_suppress_state_finish = true
				if MicrophoneService.state == MicrophoneService.STATE.RECORDING:
					MicrophoneService.state = MicrophoneService.STATE.ENABLED
				MicrophoneService._cv_plus_suppress_state_finish = false
			elif MicrophoneService.state == MicrophoneService.STATE.RECORDING:
				MicrophoneService.recording_off()
			idled.emit()

		INTERFACE_STATE.FIRST:
			if (process_mode != Node.PROCESS_MODE_INHERIT): process_mode = Node.PROCESS_MODE_INHERIT
			if is_instance_valid(audio_player_vclip):
				audio_player_vclip.pitch_scale = 1.0
				if audio_player_vclip.volume_linear < 1.0: audio_player_vclip.volume_linear = 1.0
				audio_player_vclip.play()
			if is_instance_valid(audio_spectrum_sampler_vclip):
				audio_spectrum_sampler_vclip.play()

		INTERFACE_STATE.AGAIN:
			if (process_mode != Node.PROCESS_MODE_INHERIT): process_mode = Node.PROCESS_MODE_INHERIT
			var slow_active: bool = _is_dub_mode_owner() and is_instance_valid(ModInjector) and ModInjector.slow_mo_enabled
			if is_instance_valid(audio_player_vclip):
				audio_player_vclip.pitch_scale = 0.75 if slow_active else 1.0
				if audio_player_vclip.volume_linear < 1.0: audio_player_vclip.volume_linear = 1.0
				audio_player_vclip.play()

		INTERFACE_STATE.ENACT:
			_cv_plus_aborted_in_preroll = false
			_cv_plus_finishing_take = false
			if (process_mode != Node.PROCESS_MODE_INHERIT): process_mode = Node.PROCESS_MODE_INHERIT
			if !is_instance_valid(audio_player_vclip) or !is_instance_valid(audio_spectrum_sampler_plmic) or !is_instance_valid(spectrum_aggregate_plmic):
				push_error("AudioInterfaceManagerBufferless: recording players are unavailable")
				idle()
				return
			if !is_instance_valid(audio_player_vclip.stream):
				push_error("AudioInterfaceManagerBufferless: no reference clip is loaded")
				idle()
				return
			audio_player_vclip.pitch_scale = 1.0
			if audio_player_vclip.volume_linear < 1.0: audio_player_vclip.volume_linear = 1.0
			reset_plmic_sampling()
			audio_player_vclip.bus = "VclipPlayback"
			reset_playbar()
			await get_tree().create_timer(0.125).timeout
			if !is_inside_tree() or token != _session_token or state != INTERFACE_STATE.ENACT or !is_instance_valid(audio_player_vclip):
				return

			# A zero countdown still records a raw take for the studio.
			var use_preroll := _is_dub_mode_owner() and ModConfig.enabled
			if use_preroll:
				var clip_dur := audio_player_vclip.stream.get_length() if ModConfig.clamp_to_clip_length_dub else 0.0
				if !MicrophoneService.cv_plus_start_preroll(clip_dur):
					push_error("AudioInterfaceManagerBufferless: microphone could not start pre-roll recording")
					_cv_plus_aborted_in_preroll = true
					idle()
					return
				var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
				while is_instance_valid(pre_roll) and pre_roll.state == PreRollController.State.PREROLL and token == _session_token and state == INTERFACE_STATE.ENACT:
					await pre_roll.state_changed
				if !is_inside_tree() or token != _session_token or state != INTERFACE_STATE.ENACT:
					return
				if !is_instance_valid(pre_roll) or pre_roll.state != PreRollController.State.RECORDING:
					_cv_plus_aborted_in_preroll = true
					idle()
					return
			else:
				MicrophoneService.recording_on()
				if MicrophoneService.state != MicrophoneService.STATE.RECORDING:
					push_error("AudioInterfaceManagerBufferless: microphone could not enter recording state")
					_cv_plus_aborted_in_preroll = true
					idle()
					return

			if !is_inside_tree() or token != _session_token or state != INTERFACE_STATE.ENACT or !is_instance_valid(audio_player_vclip):
				return
			if use_preroll:
				ModInjector.pre_roll.prepare_reference(audio_player_vclip)
				ModInjector.pre_roll.mark_clip_playback_started()
			audio_player_vclip.play()
			audio_spectrum_sampler_plmic.play()

		INTERFACE_STATE.WINCE:
			if (process_mode != Node.PROCESS_MODE_INHERIT): process_mode = Node.PROCESS_MODE_INHERIT
			if is_instance_valid(audio_player_vclip):
				audio_player_vclip.pitch_scale = 1.0
				if audio_player_vclip.volume_linear > 0.0: audio_player_vclip.volume_linear = 0.0
				audio_player_vclip.play()
			if is_instance_valid(audio_player_pecho):
				audio_player_pecho.play()

		INTERFACE_STATE.PAUSE:
			if (process_mode != Node.PROCESS_MODE_INHERIT): process_mode = Node.PROCESS_MODE_INHERIT
			if is_instance_valid(audio_player_vclip) and audio_player_vclip.playing: audio_player_vclip.stream_paused = true
			if is_instance_valid(audio_player_pecho) and audio_player_pecho.playing: audio_player_pecho.stream_paused = true
			if is_instance_valid(audio_spectrum_sampler_vclip) and audio_spectrum_sampler_vclip.playing: audio_spectrum_sampler_vclip.stop()
			if is_instance_valid(audio_spectrum_sampler_plmic) and audio_spectrum_sampler_plmic.playing: audio_spectrum_sampler_plmic.stop()
			if MicrophoneService.state == MicrophoneService.STATE.RECORDING: MicrophoneService.recording_off()

		INTERFACE_STATE.RENEW:
			if (process_mode != Node.PROCESS_MODE_INHERIT): process_mode = Node.PROCESS_MODE_INHERIT
			if is_instance_valid(audio_player_vclip):
				if audio_player_vclip.volume_linear < 1.0: audio_player_vclip.volume_linear = 1.0
				audio_player_vclip.stream_paused = false
			if is_instance_valid(spectrum_aggregate_vclip) and !spectrum_aggregate_vclip.full and is_instance_valid(audio_spectrum_sampler_vclip):
				audio_spectrum_sampler_vclip.play()



func _setup_signals() -> void :
	if is_instance_valid(audio_player_vclip) and !audio_player_vclip.finished.is_connected(vclip_timeout_attempt_idle):
		audio_player_vclip.finished.connect(vclip_timeout_attempt_idle)
	if is_instance_valid(spectrum_aggregate_vclip) and !spectrum_aggregate_vclip.samples_filled.is_connected(_on_vclip_samples_filled):
		spectrum_aggregate_vclip.samples_filled.connect(_on_vclip_samples_filled)
	if is_instance_valid(spectrum_aggregate_plmic) and !spectrum_aggregate_plmic.samples_filled.is_connected(_on_plmic_samples_filled):
		spectrum_aggregate_plmic.samples_filled.connect(_on_plmic_samples_filled)
func vclip_timeout_attempt_idle() -> void : if state != INTERFACE_STATE.ENACT: idle()
func _on_vclip_samples_filled() -> void :
	if is_instance_valid(audio_spectrum_sampler_vclip): audio_spectrum_sampler_vclip.stop()
	idle()
func _on_plmic_samples_filled() -> void :
	if state != INTERFACE_STATE.ENACT or _cv_plus_finishing_take:
		return
	_cv_plus_finishing_take = true
	var token := _session_token
	if is_instance_valid(audio_spectrum_sampler_plmic):
		audio_spectrum_sampler_plmic.stop()
	var recording: AudioStreamWAV = await MicrophoneService.cv_plus_finish_recording()
	_cv_plus_finishing_take = false
	if !is_inside_tree() or token != _session_token:
		return
	if is_instance_valid(audio_player_pecho):
		audio_player_pecho.stream = recording
	idle()


func _process(_delta: float) -> void :
	if !is_instance_valid(playbar) or !is_instance_valid(audio_player_vclip) or !is_instance_valid(audio_player_vclip.stream) or !is_instance_valid(waveform_drawers_container):
		return
	var len_sec := audio_player_vclip.stream.get_length()
	if len_sec <= 0.0:
		return
	playbar.position.x = clampf(audio_player_vclip.get_playback_position() / len_sec, 0.0, 1.0) * waveform_drawers_container.custom_minimum_size.x


func _exit_tree() -> void:
	_session_token += 1
	_cv_plus_finishing_take = false
	if is_instance_valid(audio_player_vclip):
		audio_player_vclip.pitch_scale = 1.0


func _init() -> void :
	process_mode = Node.PROCESS_MODE_DISABLED
func _ready() -> void :
	_setup_signals()
