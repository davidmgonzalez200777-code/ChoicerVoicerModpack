class_name LiveMicCapture
extends RefCounted

## Taps the same processed Plmic signal that feeds AudioEffectRecord.
##
## IMPORTANT (two bugs fixed here):
##   1. Godot 4 exposes get_buffer()/get_frames_available() on the
##      AudioEffectCapture *resource*, not on AudioEffectCaptureInstance.
##      There is no AudioEffectCaptureInstance type in Godot 4.8.
##   2. The base game uses fixed Plmic effect indices 0..8 (Record=7,
##      SpectrumAnalyzer=8). The capture effect must be APPENDED (index 9),
##      never inserted at 0/1, or the whole waveform/scoring pipeline breaks.
##
## Reference-counted: several meters (HUD + settings) may share one effect.

const BUS := &"Plmic"
const SPECTRUM_INDEX := 8
const PITCH_C2 := 65.41
const PITCH_C9 := 8372.0
const MIN_DB := 60.0

static var _effect: AudioEffectCapture
static var _users: int = 0
static var _bus_index: int = -1
static var captured_frames_total: int = 0


static func reset_capture_count() -> void:
	captured_frames_total = 0


static func get_captured_frames() -> int:
	return captured_frames_total


static func start() -> bool:
	_users += 1
	if is_instance_valid(_effect):
		return true
	var bus := AudioServer.get_bus_index(BUS)
	if bus < 0 or bus >= AudioServer.get_bus_count():
		return false
	_bus_index = bus
	if not is_instance_valid(_effect):
		_effect = AudioEffectCapture.new()
		_effect.resource_name = "CV+ Live Mic Meter"
		_effect.buffer_length = 0.15
	for i in AudioServer.get_bus_effect_count(bus):
		if AudioServer.get_bus_effect(bus, i) == _effect:
			AudioServer.set_bus_effect_enabled(bus, i, true)
			return true
	# Append only. Omitting the position keeps every fixed base-game index intact.
	AudioServer.add_bus_effect(bus, _effect)
	_effect.clear_buffer()
	return true


static func stop() -> void:
	_users = maxi(0, _users - 1)
	if _users > 0:
		return
	if is_instance_valid(_effect) and _bus_index >= 0 and _bus_index < AudioServer.get_bus_count():
		for i in range(AudioServer.get_bus_effect_count(_bus_index) - 1, -1, -1):
			if AudioServer.get_bus_effect(_bus_index, i) == _effect:
				AudioServer.remove_bus_effect(_bus_index, i)
				break
	_effect = null
	_bus_index = -1


static func is_active() -> bool:
	return is_instance_valid(_effect)


static func sample() -> Dictionary:
	if is_instance_valid(_effect):
		var frames: int = _effect.get_frames_available()
		if frames > 0:
			var buffer: PackedVector2Array = _effect.get_buffer(mini(frames, 2048))
			if not buffer.is_empty():
				captured_frames_total += buffer.size()
				var sum_squares := 0.0
				var peak := 0.0
				var clipped := 0
				for frame in buffer:
					var left := absf(frame.x)
					var right := absf(frame.y)
					peak = maxf(peak, maxf(left, right))
					sum_squares += frame.x * frame.x + frame.y * frame.y
					if left >= 0.995 or right >= 0.995:
						clipped += 1
				var rms := sqrt(sum_squares / float(maxi(1, buffer.size() * 2)))
				var peak_db := linear_to_db(maxf(peak, 0.00001))
				var reading := {
					"db": linear_to_db(maxf(rms, 0.00001)),
					"peak_db": peak_db,
					"clipping": clipped > 0,
					"source": "capture",
				}
				# Some drivers report a capture buffer that stays at digital
				# floor while the base game's spectrum analyzer still sees the
				# mic. Cross-check so the VU never contradicts a real take.
				if peak_db <= -90.0:
					var spectrum := _sample_spectrum()
					if float(spectrum.get("peak_db", -80.0)) > -85.0:
						spectrum.source = "spectrum (fallback)"
						return spectrum
				return reading
	return _sample_spectrum()


## The base game's own live analyzer at fixed Plmic index 8. It works on the
## muted bus because Godot applies mute after the effect chain.
static func _sample_spectrum() -> Dictionary:
	var analyzer: AudioEffectSpectrumAnalyzerInstance = AudioServer.get_bus_effect_instance(
		AudioServer.get_bus_index(BUS), SPECTRUM_INDEX) as AudioEffectSpectrumAnalyzerInstance
	if not is_instance_valid(analyzer):
		return {"db": -80.0, "peak_db": -80.0, "clipping": false, "source": "none"}
	var mag: float = analyzer.get_magnitude_for_frequency_range(
		PITCH_C2, PITCH_C9, AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_MAX).length()
	var avg: float = analyzer.get_magnitude_for_frequency_range(
		PITCH_C2, PITCH_C9, AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_AVERAGE).length()
	var db := clampf(MIN_DB + linear_to_db(maxf(mag, 0.00001)), -80.0, 0.0)
	var peak_db := clampf(MIN_DB + linear_to_db(maxf(avg, 0.00001)), -80.0, 0.0)
	return {"db": db, "peak_db": peak_db, "clipping": db > -1.0, "source": "spectrum"}
