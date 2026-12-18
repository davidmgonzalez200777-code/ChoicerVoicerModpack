extends Node


signal mic_ready
signal mic_off
signal waiting_mic_warmup
signal recording_started
signal recording_ended(record_result: AudioStream)


enum STATE{OFF, WARMUP, ENABLED, RECORDING}


const PRINTSTR: String = "Microphone Service | "
const PLMIC_EFFECT_RECORD_INDEX: int = 7
const PLMIC_EFFECT_SPECTRUM_INDEX: int = 8
const WARMUP_TIME: float = 1.5


var state: STATE = STATE.OFF: set = _set_state


var player: AudioStreamPlayer
var warmup_timer: Timer

var cv_plus_trimmed_recording: AudioStreamWAV
var cv_plus_preroll_active: bool = false
var _cv_plus_finishing: bool = false
var _cv_plus_suppress_state_finish: bool = false


var plmic_bus_index: int:
	get: return AudioServer.get_bus_index("Plmic")
var audio_effect_record: AudioEffectRecord: get = _get_audio_effect_record
var audio_effect_spectrum_analyzer: AudioEffectSpectrumAnalyzerInstance: get = _get_audio_effect_spectrum_analyzer




func _set_state(value: STATE) -> void :
	if _cv_plus_suppress_state_finish:
		state = value
		return
	var state_pair: Array[STATE] = [state, value]
	match state_pair:
		[STATE.OFF, STATE.WARMUP]:
			if !is_instance_valid(player) or !is_instance_valid(warmup_timer):
				printerr(PRINTSTR + "Cannot warm up: microphone nodes are unavailable.")
				return
			player.play()
			warmup_timer.start()
			state = value
			waiting_mic_warmup.emit()
		[STATE.WARMUP, STATE.OFF]:
			if is_instance_valid(player): player.stop()
			if is_instance_valid(warmup_timer): warmup_timer.stop()
			cv_plus_preroll_active = false
			_cv_plus_finishing = false
			state = value
			mic_off.emit()
		[STATE.WARMUP, STATE.ENABLED]:
			if is_instance_valid(warmup_timer) and warmup_timer.time_left:
				printerr(PRINTSTR + "Tried leaving warmup without waiting sufficiently long.")
				return
			state = value
			mic_ready.emit()
		[STATE.WARMUP, STATE.RECORDING]:
			printerr(PRINTSTR + "Tried recording while still in warmup.")
			waiting_mic_warmup.emit()
		[STATE.ENABLED, STATE.OFF]:
			if is_instance_valid(player): player.stop()
			cv_plus_preroll_active = false
			_cv_plus_finishing = false
			state = value
			mic_off.emit()
		[STATE.ENABLED, STATE.RECORDING]:
			if !is_instance_valid(audio_effect_record):
				printerr(PRINTSTR + "Cannot record: Plmic AudioEffectRecord is unavailable.")
				return
			cv_plus_trimmed_recording = null
			cv_plus_preroll_active = false
			audio_effect_record.set_recording_active(true)
			state = value
			recording_started.emit()
		[STATE.RECORDING, STATE.OFF]:
			var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
			if is_instance_valid(pre_roll) and pre_roll.state != PreRollController.State.IDLE:
				pre_roll.cancel()
			var effect := audio_effect_record
			if is_instance_valid(effect) and effect.is_recording_active():
				effect.set_recording_active(false)
			cv_plus_preroll_active = false
			_cv_plus_finishing = false
			state = value
			if is_instance_valid(player): player.stop()
			mic_off.emit()
			recording_ended.emit(null)
		[STATE.RECORDING, STATE.ENABLED]:
			if cv_plus_preroll_active:
				cv_plus_finish_recording()
				return
			state = value
			var effect := audio_effect_record
			var recording: AudioStreamWAV = null
			if is_instance_valid(effect):
				if effect.is_recording_active():
					effect.set_recording_active(false)
				recording = effect.get_recording()
			cv_plus_trimmed_recording = recording
			recording_ended.emit(recording)
		_:
			printerr(PRINTSTR + "Invalid state change was attmpted, from state `%s` to state `%s`" % [state, value])


func reset() -> void :
	cv_plus_trimmed_recording = null
	cv_plus_preroll_active = false
	_cv_plus_finishing = false
	var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
	if is_instance_valid(pre_roll) and pre_roll.state != PreRollController.State.IDLE:
		pre_roll.cancel()
	state = STATE.OFF
	if is_inside_tree():
		await get_tree().process_frame
	state = STATE.WARMUP


func disable() -> void : state = STATE.OFF
func warmup() -> void : state = STATE.WARMUP
func recording_on() -> void : state = STATE.RECORDING
func recording_off() -> void : state = STATE.ENABLED


func get_recording() -> AudioStreamWAV:
	if is_instance_valid(cv_plus_trimmed_recording):
		return cv_plus_trimmed_recording
	var effect := audio_effect_record
	if is_instance_valid(effect):
		return effect.get_recording()
	return null


func cv_plus_start_preroll(clip_duration: float = 0.0) -> bool:
	if state != STATE.ENABLED:
		if state == STATE.WARMUP:
			waiting_mic_warmup.emit()
		return false
	var effect := audio_effect_record
	if !is_instance_valid(effect):
		printerr(PRINTSTR + "Cannot record: Plmic AudioEffectRecord is unavailable.")
		return false
	var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
	if !is_instance_valid(pre_roll):
		recording_on()
		return state == STATE.RECORDING
	cv_plus_trimmed_recording = null
	_cv_plus_finishing = false
	cv_plus_preroll_active = true
	if !pre_roll.start(effect, clip_duration):
		cv_plus_preroll_active = false
		return false
	_cv_plus_suppress_state_finish = true
	state = STATE.RECORDING
	_cv_plus_suppress_state_finish = false
	recording_started.emit()
	return true


func cv_plus_finish_recording() -> AudioStreamWAV:
	if _cv_plus_finishing:
		await recording_ended
		return cv_plus_trimmed_recording
	if state != STATE.RECORDING:
		return get_recording()
	_cv_plus_finishing = true
	cv_plus_trimmed_recording = null
	var result: AudioStreamWAV = null
	var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
	if cv_plus_preroll_active and is_instance_valid(pre_roll) and pre_roll.state != PreRollController.State.IDLE:
		result = await pre_roll.finish()
	else:
		var effect := audio_effect_record
		if is_instance_valid(effect):
			if effect.is_recording_active():
				effect.set_recording_active(false)
			result = effect.get_recording()
	cv_plus_trimmed_recording = result
	cv_plus_preroll_active = false
	_cv_plus_finishing = false
	if state == STATE.RECORDING:
		_cv_plus_suppress_state_finish = true
		state = STATE.ENABLED
		_cv_plus_suppress_state_finish = false
	recording_ended.emit(result)
	return result


func cv_plus_await_pending_finish() -> void:
	if _cv_plus_finishing:
		await recording_ended


func cv_plus_is_finishing() -> bool:
	return _cv_plus_finishing


func _initialize_player() -> void :
	player = AudioStreamPlayer.new()
	player.stream = AudioStreamMicrophone.new()
	if AudioServer.get_bus_index("Plmic") >= 0:
		player.bus = "Plmic"
	else:
		printerr(PRINTSTR + "Plmic audio bus is unavailable.")
	add_child(player)


func _initialize_warmup_timer() -> void :
	warmup_timer = Timer.new()
	warmup_timer.one_shot = true
	warmup_timer.wait_time = WARMUP_TIME
	warmup_timer.timeout.connect(_set_state.bind(STATE.ENABLED))
	add_child(warmup_timer)


func _get_audio_effect_record() -> AudioEffectRecord:
	var bus_idx := plmic_bus_index
	if bus_idx < 0 or bus_idx >= AudioServer.get_bus_count():
		return null
	var effect_count := AudioServer.get_bus_effect_count(bus_idx)
	if PLMIC_EFFECT_RECORD_INDEX >= 0 and PLMIC_EFFECT_RECORD_INDEX < effect_count:
		var direct := AudioServer.get_bus_effect(bus_idx, PLMIC_EFFECT_RECORD_INDEX)
		if direct is AudioEffectRecord:
			return direct
	for i in effect_count:
		var eff := AudioServer.get_bus_effect(bus_idx, i)
		if eff is AudioEffectRecord:
			return eff
	return null


func _get_audio_effect_spectrum_analyzer() -> AudioEffectSpectrumAnalyzerInstance:
	var bus_idx := plmic_bus_index
	if bus_idx < 0 or bus_idx >= AudioServer.get_bus_count():
		return null
	var effect_count := AudioServer.get_bus_effect_count(bus_idx)
	if PLMIC_EFFECT_SPECTRUM_INDEX >= 0 and PLMIC_EFFECT_SPECTRUM_INDEX < effect_count:
		var direct := AudioServer.get_bus_effect_instance(bus_idx, PLMIC_EFFECT_SPECTRUM_INDEX)
		if direct is AudioEffectSpectrumAnalyzerInstance:
			return direct
	for i in effect_count:
		var eff := AudioServer.get_bus_effect_instance(bus_idx, i)
		if eff is AudioEffectSpectrumAnalyzerInstance:
			return eff
	return null


func get_enabled() -> bool: return is_instance_valid(player) and player.playing
func get_is_recording() -> bool:
	var effect := audio_effect_record
	return is_instance_valid(effect) and effect.is_recording_active()


func _exit_tree() -> void:
	var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
	if is_instance_valid(pre_roll) and pre_roll.state != PreRollController.State.IDLE:
		pre_roll.cancel()
	if is_instance_valid(warmup_timer):
		warmup_timer.stop()
	var effect := audio_effect_record
	if is_instance_valid(effect) and effect.is_recording_active():
		effect.set_recording_active(false)
	if is_instance_valid(player):
		player.stop()


func _init() -> void :
	_initialize_player()
	_initialize_warmup_timer()
