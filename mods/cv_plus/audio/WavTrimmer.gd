class_name WavTrimmer
extends RefCounted

const AUTO_LEVEL_TARGET_DB := -2.0
const AUTO_LEVEL_MAX_GAIN_DB := 12.0
const SOFT_LIMIT_KNEE_DB := -4.0
const SOFT_LIMIT_CEILING := 27500.0


static func measure_end_anchor(wav: AudioStreamWAV, go_usec: int, stop_usec: int,
		wall_preroll_sec: float, latency_offset_sec: float, output_latency_sec: float) -> Dictionary:
	if not is_instance_valid(wav) or wav.mix_rate <= 0 or wav.format not in [
		AudioStreamWAV.FORMAT_16_BITS, AudioStreamWAV.FORMAT_8_BITS,
	]:
		return {"raw_duration_sec": 0.0, "active_duration_sec": 0.0,
			"measured_preroll_sec": maxf(0.0, wall_preroll_sec), "trim_sec": 0.0}
	var bytes_per_sample := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var frame_size := (2 if wav.stereo else 1) * bytes_per_sample
	var complete_bytes := wav.data.size() - wav.data.size() % frame_size
	var raw_duration := float(complete_bytes) / float(frame_size * wav.mix_rate)
	var active_duration := maxf(0.0, float(stop_usec - go_usec) / 1000000.0)
	var measured_preroll := maxf(0.0, raw_duration - active_duration)
	if raw_duration <= active_duration + 0.02:
		measured_preroll = maxf(0.0, wall_preroll_sec)
	var trim_sec := maxf(0.0, measured_preroll + latency_offset_sec + output_latency_sec)
	return {
		"raw_duration_sec": raw_duration,
		"active_duration_sec": active_duration,
		"measured_preroll_sec": measured_preroll,
		"trim_sec": trim_sec,
		"frame_size": frame_size,
	}


static func trim_end_anchored(wav: AudioStreamWAV, go_usec: int, stop_usec: int,
		wall_preroll_sec: float, latency_offset_sec: float, output_latency_sec: float,
		target_clip_duration: float, fade_in_ms: float = 6.0,
		nudge_ms: float = 0.0) -> Dictionary:
	var timing := measure_end_anchor(wav, go_usec, stop_usec, wall_preroll_sec,
		latency_offset_sec, output_latency_sec)
	var output := trim_preroll(wav, float(timing.trim_sec), 0.0,
		target_clip_duration, fade_in_ms, nudge_ms, target_clip_duration > 0.0)
	timing["wav"] = output
	timing["output_duration_sec"] = (
		target_clip_duration if target_clip_duration > 0.0
		else maxf(0.0, float(timing.raw_duration_sec) - float(timing.trim_sec))
	)
	return timing


## A positive nudge advances the source read head. The vault requests a fixed
## length window so nudging beyond an available margin pads only that edge.
static func trim_preroll(wav: AudioStreamWAV, actual_preroll_sec: float, latency_offset_sec: float,
		target_clip_duration: float = 0.0, fade_in_ms: float = 6.0,
		nudge_ms: float = 0.0, pad_to_duration: bool = false) -> AudioStreamWAV:
	if !is_instance_valid(wav):
		push_warning("WavTrimmer: cannot trim a null recording")
		return wav
	var raw_data: PackedByteArray = wav.data
	if raw_data.is_empty():
		push_warning("WavTrimmer: recording is empty; returning it unchanged")
		return wav
	if wav.format != AudioStreamWAV.FORMAT_16_BITS and wav.format != AudioStreamWAV.FORMAT_8_BITS:
		push_warning("WavTrimmer: unsupported PCM format (%s); returning recording unchanged" % wav.format)
		return wav
	if wav.mix_rate <= 0:
		push_warning("WavTrimmer: invalid sample rate (%s); returning recording unchanged" % wav.mix_rate)
		return wav

	var channels := 2 if wav.stereo else 1
	var bytes_per_sample := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var frame_size := channels * bytes_per_sample
	var usable_size := raw_data.size() - (raw_data.size() % frame_size)
	if usable_size < frame_size:
		push_warning("WavTrimmer: data shorter than one PCM frame; returning recording unchanged")
		return wav

	var start_frame := roundi((actual_preroll_sec + latency_offset_sec + nudge_ms * 0.001) * wav.mix_rate)
	var start := start_frame * frame_size
	var sliced := PackedByteArray()
	if pad_to_duration and target_clip_duration > 0.0:
		var length := maxi(1, roundi(target_clip_duration * wav.mix_rate)) * frame_size
		if start < 0:
			sliced.resize(mini(-start, length))
		var end := mini(start + length, usable_size)
		if end > maxi(start, 0):
			sliced.append_array(raw_data.slice(maxi(start, 0), end))
		sliced.resize(length)
	else:
		start = maxi(start, 0)
		if start >= usable_size:
			return wav
		var end := usable_size
		if target_clip_duration > 0.0:
			end = mini(end, start + maxi(1, roundi(target_clip_duration * wav.mix_rate)) * frame_size)
		sliced = raw_data.slice(start, end)
	return _copy_pcm(wav, _fade_in(sliced, wav, fade_in_ms), frame_size)


static func _copy_pcm(wav: AudioStreamWAV, data: PackedByteArray, frame_size: int) -> AudioStreamWAV:
	var trimmed := AudioStreamWAV.new()
	trimmed.format = wav.format
	trimmed.stereo = wav.stereo
	trimmed.mix_rate = wav.mix_rate
	trimmed.loop_mode = wav.loop_mode
	var new_frame_count := floori(float(data.size()) / frame_size)
	trimmed.loop_begin = clampi(wav.loop_begin, 0, new_frame_count)
	trimmed.loop_end = clampi(wav.loop_end, 0, new_frame_count)
	trimmed.set_data(data)
	return trimmed


## Peak-level the take, then apply a smooth saturation knee and tail fade.
static func auto_level(wav: AudioStreamWAV, peak_db: float = INF, fade_out_ms: float = 8.0) -> AudioStreamWAV:
	if not is_instance_valid(wav) or wav.format != AudioStreamWAV.FORMAT_16_BITS:
		return wav
	var levels := measure_levels(wav)
	if float(levels.get("rms_linear", 0.0)) <= 0.00001:
		return wav
	if not is_finite(peak_db):
		peak_db = float(levels.get("peak_db", -80.0))
	var gain := db_to_linear(minf(AUTO_LEVEL_MAX_GAIN_DB, AUTO_LEVEL_TARGET_DB - peak_db))
	return _soft_limit_and_fade(wav, gain, fade_out_ms)


static func soft_limit(wav: AudioStreamWAV, fade_out_ms: float = 8.0) -> AudioStreamWAV:
	if not is_instance_valid(wav) or wav.format != AudioStreamWAV.FORMAT_16_BITS:
		return wav
	return _soft_limit_and_fade(wav, 1.0, fade_out_ms)


## Exact peak scan plus a strided RMS estimate, suitable for background DSP.
static func measure_levels(wav: AudioStreamWAV, rms_step_frames: int = 32) -> Dictionary:
	if not is_instance_valid(wav) or wav.data.is_empty() or wav.mix_rate <= 0:
		return {"peak_db": -80.0, "rms_db": -80.0, "peak_linear": 0.0, "rms_linear": 0.0}
	if wav.format != AudioStreamWAV.FORMAT_16_BITS and wav.format != AudioStreamWAV.FORMAT_8_BITS:
		return {"peak_db": -80.0, "rms_db": -80.0, "peak_linear": 0.0, "rms_linear": 0.0}
	var bytes_per_sample := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var channels := 2 if wav.stereo else 1
	var frame_size := bytes_per_sample * channels
	var frames := wav.data.size() / frame_size
	var scale := 32768.0 if bytes_per_sample == 2 else 128.0
	var step := maxi(1, rms_step_frames)
	var peak_sample := 0
	var rms_sum := 0.0
	var rms_count := 0
	for frame in frames:
		var include_rms := frame % step == 0
		for channel in channels:
			var offset := frame * frame_size + channel * bytes_per_sample
			var sample := wav.data.decode_s16(offset) if bytes_per_sample == 2 else wav.data.decode_s8(offset)
			peak_sample = maxi(peak_sample, absi(sample))
			if include_rms:
				var normalized := float(sample) / scale
				rms_sum += normalized * normalized
				rms_count += 1
	var peak_linear := float(peak_sample) / scale
	var rms_linear := sqrt(rms_sum / float(maxi(1, rms_count)))
	return {
		"peak_db": linear_to_db(maxf(peak_linear, 0.00001)),
		"rms_db": linear_to_db(maxf(rms_linear, 0.00001)),
		"peak_linear": peak_linear,
		"rms_linear": rms_linear,
	}


static func _soft_limit_and_fade(wav: AudioStreamWAV, gain: float, fade_out_ms: float) -> AudioStreamWAV:
	var stride := 4 if wav.stereo else 2
	var data := wav.data
	var length := data.size() - (data.size() % stride)
	var frames := length / stride
	if frames < 1:
		return wav
	var fade_frames := mini(frames, maxi(0, roundi(fade_out_ms * wav.mix_rate * 0.001)))
	var knee := 32768.0 * db_to_linear(SOFT_LIMIT_KNEE_DB)
	var knee_range := maxf(1.0, SOFT_LIMIT_CEILING - knee)
	for frame in frames:
		var level := gain
		if fade_frames > 0 and frame >= frames - fade_frames:
			level *= float(frames - frame - 1) / float(fade_frames)
		for channel_offset in range(0, stride, 2):
			var at := frame * stride + channel_offset
			var sample := float(data.decode_s16(at)) * level
			var magnitude := absf(sample)
			if magnitude > knee:
				magnitude = minf(SOFT_LIMIT_CEILING,
					knee + knee_range * tanh((magnitude - knee) / knee_range))
				sample = signf(sample) * magnitude
			data.encode_s16(at, clampi(roundi(sample), -27500, 27500))
	if data.size() != length:
		data.resize(length)
	return _copy_pcm(wav, data, stride)


## Strided peak estimate: 64-frame steps keep this under 0.5 ms even for a
## long stereo take while remaining effectively identical in dB accuracy.
static func measure_peak_db(wav: AudioStreamWAV, step_frames: int = 64) -> float:
	if not is_instance_valid(wav):
		return -80.0
	if wav.format != AudioStreamWAV.FORMAT_16_BITS and wav.format != AudioStreamWAV.FORMAT_8_BITS:
		return -80.0
	var data: PackedByteArray = wav.data
	if data.is_empty():
		return -80.0
	var bytes := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var channels := 2 if wav.stereo else 1
	var frame_size := bytes * channels
	var frames := data.size() / frame_size
	var step := maxi(1, step_frames)
	var max_sample := 0
	for frame in range(0, frames, step):
		for channel in range(channels):
			var at := frame * frame_size + channel * bytes
			if bytes == 2:
				max_sample = maxi(max_sample, absi(data.decode_s16(at)))
			else:
				max_sample = maxi(max_sample, absi(data.decode_s8(at)))
	if max_sample == 0:
		return -80.0
	var scale := 32768.0 if bytes == 2 else 128.0
	return maxf(-80.0, linear_to_db(float(max_sample) / scale))


static func get_peak_db(wav: AudioStreamWAV) -> float:
	return measure_peak_db(wav, 64)


static func _fade_in(data: PackedByteArray, wav: AudioStreamWAV, fade_in_ms: float) -> PackedByteArray:
	if data.is_empty() or fade_in_ms <= 0.0 or wav.mix_rate <= 0:
		return data
	var bytes_per_sample := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var channels := 2 if wav.stereo else 1
	var frame_size := channels * bytes_per_sample
	var total_frames := data.size() / frame_size
	var fade_frames := mini(total_frames, int(roundi(fade_in_ms * float(wav.mix_rate) / 1000.0)))
	if fade_frames <= 0:
		return data
	if bytes_per_sample == 2:
		for frame in fade_frames:
			var gain := float(frame) / float(fade_frames)
			for channel in channels:
				var byte_index := frame * frame_size + channel * 2
				if byte_index + 1 >= data.size():
					break
				var sample := data.decode_s16(byte_index)
				data.encode_s16(byte_index, clampi(int(roundi(float(sample) * gain)), -32768, 32767))
	else:
		for frame in fade_frames:
			var gain := float(frame) / float(fade_frames)
			for channel in channels:
				var byte_index := frame * frame_size + channel
				if byte_index >= data.size():
					break
				var sample := data.decode_s8(byte_index)
				data.encode_s8(byte_index, clampi(int(roundi(float(sample) * gain)), -128, 127))
	return data
