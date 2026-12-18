class_name AsyncAudioWorker
extends Node

## Offloads heavy VoiceScoreAnalyzer and VoiceFxProcessor PCM work onto
## Godot's WorkerThreadPool so Stop Recording and scene transitions NEVER
## block the main thread. Uses a generation counter for instant, non-blocking
## cancellation on scene change / exit.

var _mutex := Mutex.new()
var _generation: int = 0


func _exit_tree() -> void:
	# Instant non-blocking cancel — NEVER wait/join worker threads on exit!
	cancel_all()


func cancel_all() -> void:
	_mutex.lock()
	_generation += 1
	_mutex.unlock()


func get_generation() -> int:
	_mutex.lock()
	var g := _generation
	_mutex.unlock()
	return g


func submit_score_task(
	clip_key: Variant,
	ref_audio: Variant,
	player_wav: AudioStreamWAV,
	analyzer_callable: Callable,
	on_complete: Callable
) -> void:
	if not is_instance_valid(player_wav) or not analyzer_callable.is_valid() or not on_complete.is_valid():
		return
	var gen := get_generation()
	var pcm_snapshot := player_wav.data
	var format := player_wav.format
	var stereo := player_wav.stereo
	var mix_rate := player_wav.mix_rate

	WorkerThreadPool.add_task(func() -> void:
		var t0 := Time.get_ticks_usec()
		if gen != get_generation():
			return
		var wav_copy := AudioStreamWAV.new()
		wav_copy.format = format
		wav_copy.stereo = stereo
		wav_copy.mix_rate = mix_rate
		wav_copy.data = pcm_snapshot.duplicate()
		var result: Variant = analyzer_callable.call(ref_audio, wav_copy)
		if gen != get_generation():
			return
		var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		call_deferred("_deliver_result", gen, clip_key, result, elapsed_ms, on_complete)
	)


func submit_fx_task(
	clip_key: Variant,
	dry_wav: AudioStreamWAV,
	fx_preset: String,
	fx_callable: Callable,
	on_complete: Callable
) -> void:
	if not is_instance_valid(dry_wav) or not on_complete.is_valid():
		return
	# Strict zero-overhead bypass for Clean preset (0.0 ms)
	if fx_preset.is_empty() or fx_preset == "Clean":
		on_complete.call(clip_key, dry_wav, 0.0)
		return
	if not fx_callable.is_valid():
		on_complete.call(clip_key, dry_wav, 0.0)
		return

	var gen := get_generation()
	var pcm_snapshot := dry_wav.data
	var format := dry_wav.format
	var stereo := dry_wav.stereo
	var mix_rate := dry_wav.mix_rate
	var delivery_key: Variant = clip_key.duplicate() if clip_key is Dictionary else clip_key

	WorkerThreadPool.add_task(func() -> void:
		var t0 := Time.get_ticks_usec()
		if gen != get_generation():
			return
		var wav_copy := AudioStreamWAV.new()
		wav_copy.format = format
		wav_copy.stereo = stereo
		wav_copy.mix_rate = mix_rate
		wav_copy.data = pcm_snapshot.duplicate()
		var processed: Variant = fx_callable.call(wav_copy, fx_preset)
		if gen != get_generation():
			return
		var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		var out_wav: AudioStreamWAV = processed if processed is AudioStreamWAV else wav_copy
		if delivery_key is Dictionary:
			delivery_key["changed_bytes"] = _count_changed_bytes(pcm_snapshot, out_wav.data)
			delivery_key["peak_db"] = _measure_peak_db(out_wav)
		call_deferred("_deliver_result", gen, delivery_key, out_wav, elapsed_ms, on_complete)
	)


func _count_changed_bytes(before: PackedByteArray, after: PackedByteArray) -> int:
	var changed := absi(before.size() - after.size())
	var common_size := mini(before.size(), after.size())
	for i in common_size:
		if before[i] != after[i]:
			changed += 1
	return changed


func _measure_peak_db(wav: AudioStreamWAV) -> float:
	var peak := 0.0
	if wav.format == AudioStreamWAV.FORMAT_16_BITS:
		for offset in range(0, wav.data.size() - 1, 2):
			peak = maxf(peak, absf(float(wav.data.decode_s16(offset)) / 32768.0))
	elif wav.format == AudioStreamWAV.FORMAT_8_BITS:
		for offset in wav.data.size():
			peak = maxf(peak, absf(float(wav.data.decode_s8(offset)) / 128.0))
	return linear_to_db(maxf(peak, 0.00001))


func _deliver_result(
	gen: int,
	clip_key: Variant,
	payload: Variant,
	elapsed_ms: float,
	on_complete: Callable
) -> void:
	if not is_inside_tree() or gen != get_generation():
		return
	if on_complete.is_valid():
		on_complete.call(clip_key, payload, elapsed_ms)
