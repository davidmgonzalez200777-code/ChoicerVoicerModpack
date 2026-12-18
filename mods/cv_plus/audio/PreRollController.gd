class_name PreRollController
extends Node

signal preroll_started(seconds: float)
signal preroll_finished
signal trimming_started
signal take_finished(recording: AudioStreamWAV)
signal dead_mic_detected(db: float)
signal preroll_cancelled
signal state_changed(new_state: State)

enum State { IDLE, PREROLL, RECORDING, TRIMMING }

var state: int = State.IDLE
var record_start_usec := 0
var go_start_usec := 0
var preroll_captured_bytes := 0
var preroll_captured_sec := 0.0
var _capture_held: bool = false
var actual_preroll_sec := 0.0
var configured_preroll_sec := 0.0
var extra_lead_in_sec := 0.0
var target_clip_duration := 0.0
var record_effect: AudioEffectRecord
var last_recording: AudioStreamWAV
# One scene-owned studio. Non-gameplay recorders never enter the vault.
var studio: Node
var _guide: AudioStreamPlayer
var _guide_db := 0.0

var _session_id := 0
var _metronome_player: AudioStreamPlayer
var _pip_normal: AudioStreamWAV
var _pip_go: AudioStreamWAV
var _last_beat_played := -1


func _ready() -> void:
	_pip_normal = _build_pip_wav(880.0, 0.045, 0.35)
	_pip_go = _build_pip_wav(1320.0, 0.065, 0.45)
	_metronome_player = AudioStreamPlayer.new()
	_metronome_player.volume_db = -14.0
	if AudioServer.get_bus_index("SfxMain") >= 0:
		_metronome_player.bus = "SfxMain"
	add_child(_metronome_player)


## Starts a pre-roll and recording capture session against the provided AudioEffectRecord.
func start(record_effect_instance: AudioEffectRecord, clip_duration: float = 0.0, extra_lead_in: float = 0.0) -> bool:
	if state != State.IDLE:
		cancel()
	_session_id += 1
	if !is_instance_valid(record_effect_instance) or !(record_effect_instance is AudioEffectRecord):
		push_error("CV+ PreRoll: AudioEffectRecord is unavailable")
		return false
	record_effect = record_effect_instance
	if record_effect.is_recording_active():
		record_effect.set_recording_active(false)
	target_clip_duration = maxf(clip_duration, 0.0)
	if is_instance_valid(studio):
		studio.begin_capture()
	extra_lead_in_sec = maxf(extra_lead_in, 0.0)
	actual_preroll_sec = 0.0
	go_start_usec = 0
	last_recording = null
	configured_preroll_sec = ModConfig.preroll_seconds if ModConfig.is_preroll_active() else 0.0

	if configured_preroll_sec <= 0.0:
		return _begin_recording_immediately()

	record_start_usec = Time.get_ticks_usec()
	record_effect.set_recording_active(true)
	if not _capture_held:
		_capture_held = LiveMicCapture.start()
	LiveMicCapture.reset_capture_count()
	preroll_captured_bytes = 0
	preroll_captured_sec = 0.0
	_last_beat_played = ceili(configured_preroll_sec) + 1
	state = State.PREROLL
	state_changed.emit(state)
	preroll_started.emit(configured_preroll_sec)
	if ModConfig.metronome_audio_enabled:
		var first_beat := ceili(configured_preroll_sec)
		_last_beat_played = first_beat
		_play_pip(false)
	return true


func _begin_recording_immediately() -> bool:
	if !is_instance_valid(record_effect):
		return false
	record_start_usec = Time.get_ticks_usec()
	go_start_usec = record_start_usec
	record_effect.set_recording_active(true)
	actual_preroll_sec = 0.0
	state = State.RECORDING
	state_changed.emit(state)
	return true


## Immediately aborts any active pre-roll, recording, or pending post-roll trim.
func _release_capture() -> void:
	if _capture_held:
		LiveMicCapture.stop()
		_capture_held = false


func cancel() -> void:
	_end_guide()
	_release_capture()
	_session_id += 1
	if is_instance_valid(record_effect) and record_effect.is_recording_active():
		record_effect.set_recording_active(false)
	if is_instance_valid(_metronome_player) and _metronome_player.playing:
		_metronome_player.stop()
	var was_idle := state == State.IDLE
	state = State.IDLE
	record_start_usec = 0
	go_start_usec = 0
	preroll_captured_bytes = 0
	preroll_captured_sec = 0.0
	actual_preroll_sec = 0.0
	configured_preroll_sec = 0.0
	extra_lead_in_sec = 0.0
	target_clip_duration = 0.0
	_last_beat_played = -1
	last_recording = null
	record_effect = null
	if !was_idle:
		state_changed.emit(state)
		preroll_cancelled.emit()


## Reuse the game's sample-synchronized playback. A second player would
## double the reference for users who already have playback enabled.
func prepare_reference(player: AudioStreamPlayer) -> void:
	if state != State.RECORDING or not is_instance_valid(player):
		return
	_guide = player
	_guide_db = player.volume_db
	refresh_guide()


func refresh_guide() -> void:
	if not is_instance_valid(_guide):
		return
	var on := ModConfig.enabled and ModConfig.ghost_guide_enabled and not AudioServer.is_bus_mute(VolumeService.BUS_PLAYBACK)
	_guide.bus = &"Voice" if on else &"VclipPlayback"
	_guide.volume_db = ModConfig.ghost_guide_db if on else _guide_db


func _end_guide() -> void:
	if is_instance_valid(_guide):
		if _guide.bus == &"Voice":
			_guide.stop()
			_guide.bus = &"VclipPlayback"
		_guide.volume_db = _guide_db
	_guide = null


## Records an exact elapsed trim duration (for modes like Voice Match with a post-GO lead-in margin).
func mark_clip_playback_started() -> void:
	if record_start_usec > 0:
		extra_lead_in_sec = maxf(0.0, float(Time.get_ticks_usec() - record_start_usec) / 1000000.0 - actual_preroll_sec)
		go_start_usec = Time.get_ticks_usec()


## Stops capture after optional post-roll and returns the frame-aligned trimmed AudioStreamWAV.
func finish() -> AudioStreamWAV:
	if state == State.IDLE:
		return last_recording
	if state == State.PREROLL:
		cancel()
		return null
	if state == State.TRIMMING:
		var trimmed_result: AudioStreamWAV = await take_finished
		return trimmed_result

	var my_session := _session_id
	var effect := record_effect
	var preroll_used := configured_preroll_sec
	var wall_preroll := maxf(0.0, extra_lead_in_sec + actual_preroll_sec)
	var clip_dur := target_clip_duration
	# Godot's output pipeline adds latency on top of the user's calibration.
	# Shifting the trim read-head by this amount lands the voice on 0:00.
	var pipeline_latency := maxf(0.0, AudioServer.get_output_latency())

	_end_guide()
	_release_capture()
	state = State.TRIMMING
	state_changed.emit(state)
	trimming_started.emit()

	if !is_instance_valid(effect):
		cancel()
		return null

	if preroll_used > 0.0 and ModConfig.postroll_seconds > 0.0 and is_inside_tree():
		await get_tree().create_timer(ModConfig.postroll_seconds).timeout
		if my_session != _session_id or state != State.TRIMMING:
			return null

	if !is_instance_valid(effect):
		cancel()
		return null

	if effect.is_recording_active():
		effect.set_recording_active(false)
	var stop_usec := Time.get_ticks_usec()

	var raw_recording: AudioStreamWAV = effect.get_recording()
	var final_recording: AudioStreamWAV = raw_recording

	if is_instance_valid(raw_recording) and not raw_recording.data.is_empty():
		var capture_mix_rate := AudioServer.get_mix_rate()
		if capture_mix_rate > 0 and raw_recording.mix_rate != capture_mix_rate:
			push_warning("CV+ capture rate %d differs from AudioServer mix rate %d; using the mixer rate" % [
				raw_recording.mix_rate, capture_mix_rate,
			])
			raw_recording.mix_rate = capture_mix_rate
		var sync := WavTrimmer.measure_end_anchor(raw_recording, go_start_usec, stop_usec,
			wall_preroll, ModConfig.latency_offset_ms / 1000.0, pipeline_latency)
		print("[CV+ SYNC] raw=%.3fs active=%.3fs cut=%.3fs out=%.3fs rate=%d stereo=%s fx=%s" % [
			float(sync.get("raw_duration_sec", 0.0)),
			float(sync.get("active_duration_sec", 0.0)),
			float(sync.get("trim_sec", 0.0)),
			clip_dur if clip_dur > 0.0 else maxf(0.0,
				float(sync.get("raw_duration_sec", 0.0)) - float(sync.get("trim_sec", 0.0))),
			raw_recording.mix_rate, str(raw_recording.stereo), ModConfig.fx_preset,
		])
		var peak_db := -80.0
		var check_dead_mic_inline := true
		if is_instance_valid(studio) and studio.can_commit():
			sync["go_usec"] = go_start_usec
			sync["stop_usec"] = stop_usec
			sync["wall_preroll_sec"] = wall_preroll
			sync["latency_offset_sec"] = ModConfig.latency_offset_ms / 1000.0
			sync["output_latency_sec"] = pipeline_latency
			final_recording = studio.commit(raw_recording, wall_preroll, clip_dur, pipeline_latency, sync)
			check_dead_mic_inline = false
		else:
			var trimmed := WavTrimmer.trim_end_anchored(raw_recording, go_start_usec, stop_usec,
				wall_preroll, ModConfig.latency_offset_ms / 1000.0, pipeline_latency,
				clip_dur, ModConfig.fade_in_ms)
			final_recording = trimmed.get("wav") as AudioStreamWAV
			peak_db = WavTrimmer.get_peak_db(final_recording)
		if check_dead_mic_inline and peak_db < ModConfig.dead_mic_threshold_db:
			dead_mic_detected.emit(peak_db)

	if my_session != _session_id:
		return null

	last_recording = final_recording
	state = State.IDLE
	record_start_usec = 0
	go_start_usec = 0
	preroll_captured_bytes = 0
	preroll_captured_sec = 0.0
	actual_preroll_sec = 0.0
	configured_preroll_sec = 0.0
	extra_lead_in_sec = 0.0
	target_clip_duration = 0.0
	_last_beat_played = -1
	record_effect = null
	state_changed.emit(state)
	take_finished.emit(final_recording)
	return final_recording


func get_preroll_remaining() -> float:
	if state != State.PREROLL or configured_preroll_sec <= 0.0:
		return 0.0
	var elapsed := float(Time.get_ticks_usec() - record_start_usec) / 1000000.0
	return maxf(configured_preroll_sec - elapsed, 0.0)


func _process(_delta: float) -> void:
	if state != State.PREROLL:
		return
	if !is_instance_valid(record_effect):
		cancel()
		return
	var elapsed := float(Time.get_ticks_usec() - record_start_usec) / 1000000.0
	if ModConfig.metronome_audio_enabled:
		var remaining := maxf(configured_preroll_sec - elapsed, 0.0)
		var beat_num := ceili(remaining)
		if beat_num < _last_beat_played and beat_num >= 1:
			_last_beat_played = beat_num
			_play_pip(false)
	if elapsed >= configured_preroll_sec:
		actual_preroll_sec = elapsed
		# Exact PCM captured up to GO (not just wall-clock) so frame drift is
		# visible and can be used for the trim alignment.
		var frames := LiveMicCapture.get_captured_frames()
		preroll_captured_bytes = frames * 4
		if frames > 0:
			preroll_captured_sec = float(frames) / float(maxi(1, AudioServer.get_mix_rate()))
		go_start_usec = Time.get_ticks_usec()
		if ModConfig.metronome_audio_enabled:
			_play_pip(true)
		state = State.RECORDING
		state_changed.emit(state)
		preroll_finished.emit()


func _play_pip(is_go: bool) -> void:
	if !is_instance_valid(_metronome_player) or !is_inside_tree():
		return
	_metronome_player.stream = _pip_go if is_go else _pip_normal
	_metronome_player.play()


func _build_pip_wav(freq_hz: float, duration_sec: float, amplitude: float) -> AudioStreamWAV:
	var sample_rate := 44100
	var sample_count := maxi(1, int(roundi(duration_sec * float(sample_rate))))
	var data := PackedByteArray()
	data.resize(sample_count * 2)
	for i in sample_count:
		var env := 1.0 - float(i) / float(sample_count)
		var sample := int(roundi(32767.0 * amplitude * env * sin(TAU * freq_hz * float(i) / float(sample_rate))))
		data.encode_s16(i * 2, clampi(sample, -32768, 32767))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.stereo = false
	stream.set_data(data)
	return stream


func _exit_tree() -> void:
	cancel()
