class_name VoiceScoreAnalyzer
extends RefCounted

## Offline, volume-fair comparison of a reference voice clip and a player take.
## All analysis uses normalized mono float samples at 16 kHz. No external DSP.

const ANALYSIS_RATE := 8000
const PITCH_RATE := 4000
const ENVELOPE_HOP := 160 # 20 ms at 8 kHz
const MAX_LAG_FRAMES := 12 # +/-240 ms
const WEIGHTS := [0.25, 0.25, 0.20, 0.20, 0.10]


static func rank_for(score: float) -> String:
	if score >= 95.0: return "S+"
	if score >= 90.0: return "S"
	if score >= 85.0: return "A+"
	if score >= 80.0: return "A"
	if score >= 75.0: return "B+"
	if score >= 70.0: return "B"
	if score >= 55.0: return "C"
	return "D"


static var _decoded_cache: Dictionary = {}
static var _cache_mutex := Mutex.new()


static func clear_cache() -> void:
	_cache_mutex.lock()
	_decoded_cache.clear()
	_cache_mutex.unlock()


## The reference never changes during a take session; decoding it once removes
## most of the per-nudge cost. The take changes on every re-render, so only the
## reference is cached.
static func decode_cached(wav: AudioStreamWAV, target_rate: int = ANALYSIS_RATE) -> PackedFloat32Array:
	if not is_instance_valid(wav):
		return PackedFloat32Array()
	var key := str(wav.get_instance_id())
	_cache_mutex.lock()
	if _decoded_cache.has(key):
		var cached: PackedFloat32Array = _decoded_cache[key]
		_cache_mutex.unlock()
		return cached
	_cache_mutex.unlock()
	var decoded := decode_mono(wav, target_rate)
	_cache_mutex.lock()
	if _decoded_cache.size() > 24:
		_decoded_cache.clear()
	_decoded_cache[key] = decoded
	_cache_mutex.unlock()
	return decoded


static func analyze(reference_wav: AudioStreamWAV, player_wav: AudioStreamWAV) -> Dictionary:
	var started := Time.get_ticks_usec()
	var reference := decode_cached(reference_wav, ANALYSIS_RATE)
	var player := decode_mono(player_wav, ANALYSIS_RATE)
	var result := analyze_samples(reference, player, started)
	result["ref_samples"] = reference.size()
	result["player_samples"] = player.size()
	return result


## Decodes mono/stereo 8/16-bit PCM and resamples to the requested rate.
static func decode_mono(wav: AudioStreamWAV, target_rate: int = ANALYSIS_RATE) -> PackedFloat32Array:
	var empty := PackedFloat32Array()
	if not is_instance_valid(wav) or wav.data.is_empty() or wav.mix_rate <= 0:
		return empty
	if wav.format != AudioStreamWAV.FORMAT_16_BITS and wav.format != AudioStreamWAV.FORMAT_8_BITS:
		return empty
	var bytes_per_sample := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var channels := 2 if wav.stereo else 1
	var stride := bytes_per_sample * channels
	var frames := wav.data.size() / stride
	if frames < 1:
		return empty
	var mono := PackedFloat32Array()
	mono.resize(frames)
	var scale := 1.0 / (32768.0 if bytes_per_sample == 2 else 128.0)
	for i in frames:
		var sum := 0.0
		for channel in channels:
			var offset := i * stride + channel * bytes_per_sample
			sum += float(wav.data.decode_s16(offset) if bytes_per_sample == 2 else wav.data.decode_s8(offset))
		mono[i] = sum * scale / channels
	if wav.mix_rate == target_rate:
		return mono
	var out_count := maxi(1, roundi(float(frames) * target_rate / wav.mix_rate))
	var out := PackedFloat32Array()
	out.resize(out_count)
	var step := float(wav.mix_rate) / target_rate
	for i in out_count:
		var pos := i * step
		var index := mini(floori(pos), frames - 1)
		var next := mini(index + 1, frames - 1)
		out[i] = lerpf(mono[index], mono[next], pos - index)
	return out


## Compressed clips (Ogg/MP3) have no exposed PCM decoder in GDScript. The
## game already stores their live spectrum envelope (0..255 per 20ms frame),
## so synthesize a pitched carrier with the captured dynamics as a fallback.
static func wav_from_envelope(max_bytes: PackedByteArray, hop: int = ENVELOPE_HOP) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = ANALYSIS_RATE
	wav.stereo = false
	if max_bytes.is_empty():
		wav.data = PackedByteArray([0, 0])
		return wav
	var data := PackedByteArray()
	data.resize(maxi(1, max_bytes.size() * hop) * 2)
	for i in max_bytes.size():
		var amplitude := float(max_bytes[i]) / 255.0 * 28000.0
		for j in hop:
			var frame := i * hop + j
			var carrier := sin(TAU * 180.0 * float(frame) / ANALYSIS_RATE)
			data.encode_s16(frame * 2, clampi(roundi(amplitude * carrier), -32768, 32767))
	wav.data = data
	return wav


static func analyze_samples(reference: PackedFloat32Array, player: PackedFloat32Array, started_usec: int = 0) -> Dictionary:
	if started_usec == 0:
		started_usec = Time.get_ticks_usec()
	if reference.size() < ENVELOPE_HOP or player.size() < ENVELOPE_HOP:
		return _empty_result("Record a complete take to receive a score.", started_usec)

	var ref_env := _envelope(reference)
	var player_env := _envelope(player)
	var ref_active := _activity_mask(ref_env)
	var player_active := _activity_mask(player_env)
	if ref_active.is_empty() or player_active.is_empty():
		return _empty_result("No clear voice detected in this take.", started_usec)

	var timing := _timing_score(ref_env, player_env, ref_active, player_active)
	var offset_frames := int(timing.lag)
	var offset_ms := offset_frames * 20.0
	var pitch := _pitch_score(reference, player, ref_active, player_active, offset_frames)
	var energy := _energy_score(ref_env, player_env, offset_frames)
	var timbre := _timbre_score(reference, player)
	var cleanliness := _cleanliness(player)

	var raw := (
		float(timing.score) * WEIGHTS[0]
		+ float(pitch.score) * WEIGHTS[1]
		+ energy * WEIGHTS[2]
		+ timbre * WEIGHTS[3]
		+ float(cleanliness.score) * WEIGHTS[4]
	)
	var total := clampf(raw, 0.0, 100.0)
	if cleanliness.silent:
		total = minf(total, 4.0)
	var result := {
		"score_percent": snappedf(total, 0.1),
		"rank": rank_for(total),
		"timing": snappedf(float(timing.score), 0.1),
		"pitch": snappedf(float(pitch.score), 0.1),
		"energy": snappedf(energy, 0.1),
		"timbre": snappedf(timbre, 0.1),
		"cleanliness": snappedf(float(cleanliness.score), 0.1),
		"timing_offset_ms": offset_ms,
		"clipped": cleanliness.clipped,
		"silent": cleanliness.silent,
		"duration_ms": float(Time.get_ticks_usec() - started_usec) / 1000.0,
		"coach_tips": [],
	}
	result.coach_tips = _coach_tips(result, timing, pitch, cleanliness)
	return result


static func _empty_result(message: String, started_usec: int) -> Dictionary:
	return {
		"score_percent": 0.0, "rank": "D", "timing": 0.0, "pitch": 0.0,
		"energy": 0.0, "timbre": 0.0, "cleanliness": 0.0,
		"timing_offset_ms": 0.0, "clipped": false, "silent": true,
		"duration_ms": float(Time.get_ticks_usec() - started_usec) / 1000.0,
		"coach_tips": [message],
	}


static func _envelope(samples: PackedFloat32Array) -> PackedFloat32Array:
	var count := samples.size() / ENVELOPE_HOP
	var env := PackedFloat32Array()
	env.resize(count)
	for i in count:
		var sum := 0.0
		var start := i * ENVELOPE_HOP
		for j in ENVELOPE_HOP:
			var value := samples[start + j]
			sum += value * value
		env[i] = sqrt(sum / ENVELOPE_HOP)
	return env


static func _activity_mask(env: PackedFloat32Array) -> PackedByteArray:
	var sorted := Array(env)
	sorted.sort()
	var noise := float(sorted[int(sorted.size() * 0.20)])
	var loud := float(sorted[mini(sorted.size() - 1, int(sorted.size() * 0.95))])
	var threshold := maxf(0.0025, maxf(noise * 3.5, loud * 0.075))
	var mask := PackedByteArray()
	mask.resize(env.size())
	var active := 0
	for i in env.size():
		mask[i] = 1 if env[i] >= threshold else 0
		active += mask[i]
	if active < 2 or loud < 0.003:
		return PackedByteArray()
	return mask


## Mean-subtracted normalized cross-correlation over the overlapping speech
## region. Positive lag means the player's voice arrives later than reference.
static func _timing_score(ref_env: PackedFloat32Array, player_env: PackedFloat32Array,
		ref_mask: PackedByteArray, player_mask: PackedByteArray) -> Dictionary:
	var best_lag := 0
	var best_correlation := -1.0
	for lag in range(-MAX_LAG_FRAMES, MAX_LAG_FRAMES + 1):
		var ref_values := PackedFloat32Array()
		var player_values := PackedFloat32Array()
		for i in ref_env.size():
			var j := i + lag
			if j < 0 or j >= player_env.size():
				continue
			if ref_mask[i] == 0 and player_mask[j] == 0:
				continue
			ref_values.append(ref_env[i])
			player_values.append(player_env[j])
		var correlation := _correlation(ref_values, player_values)
		if correlation > best_correlation:
			best_correlation = correlation
			best_lag = lag
	var coverage := _mask_coverage(ref_mask, player_mask, best_lag)
	var score := clampf((best_correlation * 0.78 + coverage * 0.22) * 100.0, 0.0, 100.0)
	return {"score": score, "lag": best_lag, "correlation": best_correlation, "coverage": coverage}


static func _mask_coverage(ref_mask: PackedByteArray, player_mask: PackedByteArray, lag: int) -> float:
	var both := 0
	var total := 0
	for i in ref_mask.size():
		var j := i + lag
		if j < 0 or j >= player_mask.size():
			continue
		if ref_mask[i] == 1 or player_mask[j] == 1:
			total += 1
			if ref_mask[i] == 1 and player_mask[j] == 1:
				both += 1
	return float(both) / float(maxi(1, total))


static func _correlation(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	if a.size() < 2 or a.size() != b.size():
		return 0.0
	var mean_a := 0.0
	var mean_b := 0.0
	for i in a.size():
		mean_a += a[i]
		mean_b += b[i]
	mean_a /= a.size()
	mean_b /= b.size()
	var dot := 0.0
	var energy_a := 0.0
	var energy_b := 0.0
	for i in a.size():
		var da := a[i] - mean_a
		var db := b[i] - mean_b
		dot += da * db
		energy_a += da * da
		energy_b += db * db
	if energy_a < 0.0000001 or energy_b < 0.0000001:
		return 0.0
	return clampf(dot / sqrt(energy_a * energy_b), -1.0, 1.0)


static func _pitch_score(reference: PackedFloat32Array, player: PackedFloat32Array,
		ref_mask: PackedByteArray, player_mask: PackedByteArray, lag: int) -> Dictionary:
	var ref_pitch := _pitch_contour(reference, ref_mask, lag, false)
	var player_pitch := _pitch_contour(player, player_mask, lag, true)
	var ref_values := PackedFloat32Array()
	var player_values := PackedFloat32Array()
	var count := mini(ref_pitch.size(), player_pitch.size())
	for i in count:
		if ref_pitch[i] > 0.0 and player_pitch[i] > 0.0:
			ref_values.append(12.0 * log(ref_pitch[i] / 440.0) / log(2.0))
			player_values.append(12.0 * log(player_pitch[i] / 440.0) / log(2.0))
	if ref_values.size() < 3:
		# Too few reliable voiced frames to compare contours. Do not punish a
		# take for an unobservable feature (fair across deep/high voices).
		return {"score": 85.0, "voiced_frames": ref_values.size(), "register_diff": 0.0}
	var inflection := (_correlation(ref_values, player_values) * 0.5 + 0.5) * 100.0
	var register_diff := absf(_median(ref_values) - _median(player_values))
	var register := clampf(100.0 - register_diff * 7.5, 0.0, 100.0)
	return {
		"score": inflection * 0.70 + register * 0.30,
		"voiced_frames": ref_values.size(),
		"register_diff": register_diff,
		"inflection": inflection,
	}


static func _pitch_contour(samples: PackedFloat32Array, mask: PackedByteArray, lag: int, is_player: bool) -> PackedFloat32Array:
	var ratio := ANALYSIS_RATE / PITCH_RATE
	var frame_size := 120 # 30 ms at 4 kHz
	var pitch := PackedFloat32Array()
	var mask_offset := lag * (ENVELOPE_HOP / ratio) if is_player else 0
	var frame_count := samples.size() / ANALYSIS_RATE * PITCH_RATE / frame_size
	pitch.resize(maxi(0, frame_count))
	for frame_index in pitch.size():
		var env_index := frame_index * frame_size / (ENVELOPE_HOP / ratio)
		if is_player:
			env_index -= lag
		if env_index < 0 or env_index >= mask.size() or mask[env_index] == 0:
			continue
		var start := frame_index * frame_size * ratio + mask_offset * ratio
		if start < 0 or start + frame_size * ratio > samples.size():
			continue
		# Box average to 4 kHz before autocorrelation.
		var frame := PackedFloat32Array()
		frame.resize(frame_size)
		var energy := 0.0
		for i in frame_size:
			var sum := 0.0
			for j in ratio:
				sum += samples[start + i * ratio + j]
			frame[i] = sum / ratio
			energy += frame[i] * frame[i]
		if energy / frame_size < 0.00002:
			continue
		pitch[frame_index] = _autocorrelation_f0(frame)
	return pitch


static func _autocorrelation_f0(frame: PackedFloat32Array) -> float:
	var min_lag := 7 # 550 Hz at 4 kHz
	var max_lag := mini(53, frame.size() - 2) # 75 Hz
	if max_lag <= min_lag:
		return 0.0
	var best_lag := 0
	var best_corr := 0.0
	for lag in range(min_lag, max_lag + 1):
		var dot := 0.0
		var left_energy := 0.0
		var right_energy := 0.0
		for i in range(frame.size() - lag):
			var a := frame[i]
			var b := frame[i + lag]
			dot += a * b
			left_energy += a * a
			right_energy += b * b
		var denom := sqrt(left_energy * right_energy)
		if denom < 0.000001:
			continue
		var corr := dot / denom
		if corr > best_corr:
			best_corr = corr
			best_lag = lag
	# Reject noise and unvoiced fricatives.
	if best_lag == 0 or best_corr < 0.34:
		return 0.0
	return PITCH_RATE / float(best_lag)


static func _median(values: PackedFloat32Array) -> float:
	var sorted := Array(values)
	sorted.sort()
	return float(sorted[sorted.size() / 2])


static func _energy_score(ref_env: PackedFloat32Array, player_env: PackedFloat32Array, lag: int) -> float:
	var ref_peak := 0.0
	var player_peak := 0.0
	for value in ref_env:
		ref_peak = maxf(ref_peak, value)
	for value in player_env:
		player_peak = maxf(player_peak, value)
	if ref_peak < 0.0001 or player_peak < 0.0001:
		return 0.0
	var a := PackedFloat32Array()
	var b := PackedFloat32Array()
	for i in ref_env.size():
		var j := i + lag
		if j < 0 or j >= player_env.size():
			continue
		a.append(ref_env[i] / ref_peak)
		b.append(player_env[j] / player_peak)
	if a.size() < 2:
		return 0.0
	var dot := 0.0
	var energy_a := 0.0
	var energy_b := 0.0
	for i in a.size():
		dot += a[i] * b[i]
		energy_a += a[i] * a[i]
		energy_b += b[i] * b[i]
	if energy_a < 0.000001 or energy_b < 0.000001:
		return 0.0
	return clampf(dot / sqrt(energy_a * energy_b) * 100.0, 0.0, 100.0)


static func _timbre_score(reference: PackedFloat32Array, player: PackedFloat32Array) -> float:
	var ref_features := _timbre_features(reference)
	var player_features := _timbre_features(player)
	var dot := 0.0
	var energy_a := 0.0
	var energy_b := 0.0
	for i in ref_features.size():
		dot += ref_features[i] * player_features[i]
		energy_a += ref_features[i] * ref_features[i]
		energy_b += player_features[i] * player_features[i]
	if energy_a < 0.000001 or energy_b < 0.000001:
		return 0.0
	return clampf(dot / sqrt(energy_a * energy_b) * 100.0, 0.0, 100.0)


static func _timbre_features(samples: PackedFloat32Array) -> PackedFloat32Array:
	var low := 0.0
	var mid_low := 0.0
	var mid_high := 0.0
	var low_energy := 0.0
	var band1_energy := 0.0
	var band2_energy := 0.0
	var band3_energy := 0.0
	var high_energy := 0.0
	var zcr := 0.0
	var previous := samples[0] if not samples.is_empty() else 0.0
	# Every second sample is enough for a 0-2.8 kHz band balance and halves cost.
	var step := 2 if samples.size() > 8000 else 1
	var a300 := 1.0 - exp(-TAU * 300.0 / ANALYSIS_RATE)
	var a900 := 1.0 - exp(-TAU * 900.0 / ANALYSIS_RATE)
	var a2800 := 1.0 - exp(-TAU * 2800.0 / ANALYSIS_RATE)
	for i in range(0, samples.size(), step):
		var value := samples[i]
		low += a300 * (value - low)
		mid_low += a900 * (value - mid_low)
		mid_high += a2800 * (value - mid_high)
		var b1 := mid_low - low
		var b2 := mid_high - mid_low
		var b3 := value - mid_high
		low_energy += low * low
		band1_energy += b1 * b1
		band2_energy += b2 * b2
		band3_energy += b3 * b3
		high_energy += b3 * b3
		if (value >= 0.0) != (previous >= 0.0):
			zcr += 1.0
		previous = value
	var total := low_energy + band1_energy + band2_energy + band3_energy + high_energy + 0.000001
	var count := maxi(1, samples.size())
	return PackedFloat32Array([
		sqrt(low_energy / total),
		sqrt(band1_energy / total),
		sqrt(band2_energy / total),
		sqrt(band3_energy / total),
		clampf(zcr * float(step) / float(count) * 8.0, 0.0, 1.0),
	])


static func _cleanliness(samples: PackedFloat32Array) -> Dictionary:
	if samples.is_empty():
		return {"score": 0.0, "silent": true, "clipped": false, "clipped_ratio": 0.0, "rms_db": -80.0}
	var sum := 0.0
	var peak := 0.0
	var clipped := 0
	for value in samples:
		var magnitude := absf(value)
		sum += value * value
		peak = maxf(peak, magnitude)
		if magnitude >= 0.995:
			clipped += 1
	var rms := sqrt(sum / samples.size())
	var rms_db := linear_to_db(maxf(rms, 0.00001))
	var peak_db := linear_to_db(maxf(peak, 0.00001))
	var clipped_ratio := float(clipped) / samples.size()
	var silent := rms_db < -50.0
	var score := 100.0
	if rms_db < -36.0:
		score = clampf((rms_db + 50.0) / 14.0 * 100.0, 0.0, 100.0)
	elif peak_db > -1.0:
		score = clampf(100.0 - (peak_db + 1.0) * 20.0, 45.0, 100.0)
	if clipped_ratio > 0.02:
		score = minf(score, clampf(45.0 - (clipped_ratio - 0.02) * 250.0, 0.0, 45.0))
	return {
		"score": score,
		"silent": silent,
		"clipped": clipped_ratio > 0.02 or peak_db > -0.5,
		"clipped_ratio": clipped_ratio,
		"rms_db": rms_db,
		"peak_db": peak_db,
	}


static func _coach_tips(result: Dictionary, timing: Dictionary, pitch: Dictionary, cleanliness: Dictionary) -> Array[String]:
	var tips: Array[String] = []
	if cleanliness.silent:
		tips.append("No voice was detected. Check the selected input and speak closer to the mic.")
		return tips
	if cleanliness.clipped:
		tips.append("Lower the mic input or move back slightly to remove hard clipping.")
	var scores := {
		"Timing & Cadence": float(result.timing),
		"Pitch & Intonation": float(result.pitch),
		"Energy & Emotion": float(result.energy),
		"Vocal Tone": float(result.timbre),
		"Clean Delivery": float(result.cleanliness),
	}
	var lowest := "Timing & Cadence"
	for key in scores:
		if scores[key] < scores[lowest]:
			lowest = key
	var offset := float(result.timing_offset_ms)
	match lowest:
		"Timing & Cadence":
			if absf(offset) >= 25.0:
				tips.append("You entered about %s. Use Sync Nudge and aim for the 0:00 cue." % (("%+dms" % roundi(offset)) if offset != 0.0 else "0ms"))
			else:
				tips.append("Match the reference pauses and sentence rhythm more closely.")
		"Pitch & Intonation":
			if float(pitch.get("register_diff", 0.0)) > 4.0:
				tips.append("Try a register closer to the original, or focus on copying its rises and falls.")
			else:
				tips.append("Follow the original pitch rises and falls more closely.")
		"Energy & Emotion":
			tips.append("Copy the loud and quiet moments: builds, whispers, and emotional peaks.")
		"Vocal Tone":
			tips.append("Relax your mouth and throat to get closer to the original vocal color.")
		"Clean Delivery":
			tips.append("Aim for a clear, steady voice without background noise or clipping.")
	if absf(offset) >= 20.0 and lowest != "Timing & Cadence":
		tips.append("Average timing offset: %+dms." % roundi(offset))
	if tips.is_empty():
		tips.append("Excellent take. Keep that same energy and placement.")
	return tips.slice(0, 3)
