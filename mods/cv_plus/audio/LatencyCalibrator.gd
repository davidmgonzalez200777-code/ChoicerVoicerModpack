class_name LatencyCalibrator
extends Node

signal beat_progressed(trial: int, beat: int, total_trials: int)
signal trial_completed(trial: int, total_trials: int, offset_ms: float)
signal calibration_finished(milliseconds: float)
signal calibration_failed(message: String)

const TRIALS := 3
const BEAT_INTERVAL_SEC := 0.55
const POST_BEAT_WAIT_SEC := 0.45
const RESPONSE_WINDOW_BEFORE_MS := 250.0
const RESPONSE_WINDOW_AFTER_MS := 350.0

var record_effect: AudioEffectRecord
var tick_player: AudioStreamPlayer
var _pip_normal: AudioStreamWAV
var _pip_target: AudioStreamWAV
var _session_id := 0
var _started_temp_mic := false
var _running := false


func is_running() -> bool:
	return _running


## Runs a 3-trial 4-beat clap/tap latency calibration and persists the measured offset.
func calibrate() -> void:
	if _running:
		return
	if !is_inside_tree():
		calibration_failed.emit("Calibrator is not in the scene tree.")
		return
	record_effect = _find_plmic_record_effect()
	if !is_instance_valid(record_effect):
		calibration_failed.emit("Microphone recording effect is unavailable on bus 'Plmic'.")
		return
	if record_effect.is_recording_active():
		calibration_failed.emit("Stop the active recording before calibrating.")
		return

	_session_id += 1
	var my_session := _session_id
	_running = true

	_started_temp_mic = false
	if is_instance_valid(MicrophoneService) and is_instance_valid(MicrophoneService.player):
		if !MicrophoneService.player.playing:
			MicrophoneService.player.play()
			_started_temp_mic = true

	_pip_normal = _make_tick(880.0, 0.03)
	_pip_target = _make_tick(1320.0, 0.045)
	tick_player = AudioStreamPlayer.new()
	tick_player.volume_db = -10.0
	if AudioServer.get_bus_index("SfxMain") >= 0:
		tick_player.bus = "SfxMain"
	add_child(tick_player)

	await get_tree().create_timer(0.25).timeout
	if my_session != _session_id or !is_inside_tree():
		return

	var offsets: Array[float] = []
	for trial in TRIALS:
		if my_session != _session_id or !is_inside_tree() or !is_instance_valid(record_effect):
			return
		if record_effect.is_recording_active():
			record_effect.set_recording_active(false)
		var trial_start_usec := Time.get_ticks_usec()
		record_effect.set_recording_active(true)
		var beat4_time_sec := 0.0

		for beat in 4:
			if my_session != _session_id or !is_inside_tree() or !is_instance_valid(tick_player):
				return
			var now_sec := float(Time.get_ticks_usec() - trial_start_usec) / 1000000.0
			if beat == 3:
				beat4_time_sec = now_sec
			tick_player.stream = _pip_target if beat == 3 else _pip_normal
			tick_player.play()
			beat_progressed.emit(trial + 1, beat + 1, TRIALS)
			await get_tree().create_timer(BEAT_INTERVAL_SEC).timeout

		await get_tree().create_timer(POST_BEAT_WAIT_SEC).timeout
		if my_session != _session_id or !is_inside_tree() or !is_instance_valid(record_effect):
			return

		if record_effect.is_recording_active():
			record_effect.set_recording_active(false)
		var wav: AudioStreamWAV = record_effect.get_recording()
		var peak_time := _find_peak_time(wav, beat4_time_sec)
		if peak_time < 0.0:
			_cleanup()
			calibration_failed.emit("No clap or voice peak detected near Beat 4 (Trial %d/%d)." % [trial + 1, TRIALS])
			return

		var offset_ms := clampf((peak_time - beat4_time_sec) * 1000.0, -250.0, 250.0)
		offsets.append(offset_ms)
		trial_completed.emit(trial + 1, TRIALS, offset_ms)

		if trial < TRIALS - 1:
			await get_tree().create_timer(0.35).timeout

	if my_session != _session_id:
		return

	offsets.sort()
	var final_ms := offsets[1] if offsets.size() == 3 else offsets[0]
	final_ms = clampf(snappedf(final_ms, 1.0), -250.0, 250.0)
	_cleanup()
	ModConfig.set_latency_offset(final_ms)
	calibration_finished.emit(final_ms)


## Cancels an active calibration session and restores microphone state cleanly.
func cancel() -> void:
	_session_id += 1
	_cleanup()


func _cleanup() -> void:
	_running = false
	if is_instance_valid(tick_player):
		tick_player.stop()
		tick_player.queue_free()
	tick_player = null
	if is_instance_valid(record_effect) and record_effect.is_recording_active():
		record_effect.set_recording_active(false)
	record_effect = null
	if _started_temp_mic:
		_started_temp_mic = false
		if is_instance_valid(MicrophoneService) and is_instance_valid(MicrophoneService.player):
			if MicrophoneService.state == MicrophoneService.STATE.OFF and MicrophoneService.player.playing:
				MicrophoneService.player.stop()


func _find_plmic_record_effect() -> AudioEffectRecord:
	if is_instance_valid(MicrophoneService) and is_instance_valid(MicrophoneService.audio_effect_record):
		return MicrophoneService.audio_effect_record
	var bus_idx := AudioServer.get_bus_index("Plmic")
	if bus_idx < 0 or bus_idx >= AudioServer.get_bus_count():
		return null
	for i in AudioServer.get_bus_effect_count(bus_idx):
		var eff := AudioServer.get_bus_effect(bus_idx, i)
		if eff is AudioEffectRecord:
			return eff
	return null


func _find_peak_time(wav: AudioStreamWAV, beat4_time_sec: float) -> float:
	if !is_instance_valid(wav) or wav.data.is_empty() or wav.mix_rate <= 0:
		return -1.0
	if wav.format != AudioStreamWAV.FORMAT_16_BITS and wav.format != AudioStreamWAV.FORMAT_8_BITS:
		return -1.0
	var channels := 2 if wav.stereo else 1
	var bytes_per_sample := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var frame_size := channels * bytes_per_sample
	var total_frames := wav.data.size() / frame_size
	var first_frame := maxi(0, int((beat4_time_sec - RESPONSE_WINDOW_BEFORE_MS / 1000.0) * float(wav.mix_rate)))
	var last_frame := mini(total_frames, int((beat4_time_sec + RESPONSE_WINDOW_AFTER_MS / 1000.0) * float(wav.mix_rate)))
	if first_frame >= last_frame:
		return -1.0

	var peak_value := 0.0
	var peak_frame := -1
	for frame in range(first_frame, last_frame):
		var frame_peak := 0.0
		for channel in channels:
			var byte_idx := frame * frame_size + channel * bytes_per_sample
			var amp := 0.0
			if bytes_per_sample == 2:
				amp = absf(float(wav.data.decode_s16(byte_idx))) / 32768.0
			else:
				amp = absf(float(wav.data.decode_s8(byte_idx))) / 128.0
			frame_peak = maxf(frame_peak, amp)
		if frame_peak > peak_value:
			peak_value = frame_peak
			peak_frame = frame

	# Require at least ~-36 dB peak so background noise isn't misdetected as a clap.
	if peak_frame < 0 or peak_value < 0.015:
		return -1.0
	return float(peak_frame) / float(wav.mix_rate)


func _make_tick(freq_hz: float, duration_sec: float) -> AudioStreamWAV:
	var sample_rate := 44100
	var sample_count := maxi(1, int(roundi(duration_sec * float(sample_rate))))
	var data := PackedByteArray()
	data.resize(sample_count * 2)
	for i in sample_count:
		var envelope := 1.0 - float(i) / float(sample_count)
		var sample := int(roundi(14000.0 * envelope * sin(TAU * freq_hz * float(i) / float(sample_rate))))
		data.encode_s16(i * 2, clampi(sample, -32768, 32767))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.stereo = false
	stream.set_data(data)
	return stream


func _exit_tree() -> void:
	cancel()
