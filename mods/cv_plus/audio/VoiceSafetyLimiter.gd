class_name VoiceSafetyLimiter
extends RefCounted

## Final safety stage for voice takes. Guarantees a hard ceiling so a hot mic,
## auto-level boost or overdriven FX can never clip or blast speakers/headphones.
## Frame-aligned, duration-preserving, and an exact bypass below the ceiling.

static func limit(wav: AudioStreamWAV, ceiling_db: float = -2.0, enabled: bool = true) -> AudioStreamWAV:
	if not enabled or not is_instance_valid(wav) or wav.data.is_empty() or wav.mix_rate <= 0:
		return wav
	if wav.format != AudioStreamWAV.FORMAT_16_BITS and wav.format != AudioStreamWAV.FORMAT_8_BITS:
		return wav
	var stride := (2 if wav.stereo else 1) * (2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1)
	var frames := wav.data.size() / stride
	if frames < 1:
		return wav
	var scale := 32768.0 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 128.0
	var ceiling := clampf(db_to_linear(ceiling_db), 0.01, 0.95)
	var peak := 0.0
	for i in frames:
		for c in range(0, stride, 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1):
			var sample := _decode(wav.data, i * stride + c, wav.format)
			peak = maxf(peak, absf(sample) / scale)
	# Exact bypass: nothing is touched when the take is already safe.
	if peak <= ceiling or not is_finite(peak):
		return wav
	var gain := ceiling / peak
	var knee := ceiling * 0.55
	var knee_range := maxf(0.0001, ceiling - knee)
	var data := wav.data.duplicate()
	for i in frames:
		for c in range(0, stride, 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1):
			var at := i * stride + c
			var value := _decode(data, at, wav.format) / scale * gain
			var magnitude := absf(value)
			if magnitude > knee:
				magnitude = knee + knee_range * tanh((magnitude - knee) / knee_range)
				value = signf(value) * magnitude
			_encode(data, at, clampi(int(round(value * scale)), -32768, 32767), wav.format)
	var out := AudioStreamWAV.new()
	out.format = wav.format
	out.stereo = wav.stereo
	out.mix_rate = wav.mix_rate
	out.loop_mode = wav.loop_mode
	out.loop_begin = clampi(wav.loop_begin, 0, frames)
	out.loop_end = clampi(wav.loop_end, 0, frames)
	out.data = data
	return out


static func peak_db(wav: AudioStreamWAV) -> float:
	if not is_instance_valid(wav) or wav.data.is_empty() or wav.mix_rate <= 0:
		return -80.0
	if wav.format != AudioStreamWAV.FORMAT_16_BITS and wav.format != AudioStreamWAV.FORMAT_8_BITS:
		return -80.0
	var stride := (2 if wav.stereo else 1) * (2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1)
	var scale := 32768.0 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 128.0
	var peak := 0.0
	for i in range(0, wav.data.size() - stride + 1, stride):
		for c in range(0, stride, 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1):
			peak = maxf(peak, absf(_decode(wav.data, i + c, wav.format)) / scale)
	return linear_to_db(maxf(peak, 0.00001)) if peak > 0.0 else -80.0


static func _decode(data: PackedByteArray, at: int, format: int) -> float:
	if format == AudioStreamWAV.FORMAT_16_BITS and at + 1 < data.size():
		return float(data.decode_s16(at))
	if at < data.size():
		return float(data.decode_s8(at))
	return 0.0


static func _encode(data: PackedByteArray, at: int, value: int, format: int) -> void:
	if format == AudioStreamWAV.FORMAT_16_BITS and at + 1 < data.size():
		data.encode_s16(at, value)
	elif at < data.size():
		data.encode_s8(at, clampi(value, -128, 127))
