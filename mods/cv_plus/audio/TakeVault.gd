class_name TakeVault
extends RefCounted

## One vault per gameplay session. Clip IDs belong to the caller. The vault
## retains only the original capture, never successive generations of edits.
const Trimmer := preload("res://mods/cv_plus/audio/WavTrimmer.gd")
const Fx := preload("res://mods/cv_plus/audio/VoiceFxProcessor.gd")
const Limiter := preload("res://mods/cv_plus/audio/VoiceSafetyLimiter.gd")
const MAX_TAKES_PER_CLIP := 3
const MAX_NUDGE_MS := 200.0

var _takes: Dictionary[String, Array] = {}
var _selected: Dictionary[String, int] = {}


func add_take(clip_id: String, raw_wav: AudioStreamWAV, actual_preroll_sec: float,
		target_duration_sec: float, fx_preset: String = "Clean", latency_ms: float = 0.0,
		fade_in_ms: float = 6.0, auto_level: bool = false,
		safety_ceiling_db: float = -2.0, safety_limiter: bool = true,
		defer_processing: bool = false) -> AudioStreamWAV:
	if clip_id.is_empty() or not is_instance_valid(raw_wav) or raw_wav.mix_rate <= 0:
		return null
	if raw_wav.format != AudioStreamWAV.FORMAT_16_BITS and raw_wav.format != AudioStreamWAV.FORMAT_8_BITS:
		return null
	var stride := (2 if raw_wav.stereo else 1) * (2 if raw_wav.format == AudioStreamWAV.FORMAT_16_BITS else 1)
	var frames := floori(float(raw_wav.data.size()) / stride)
	if frames < 1:
		return null

	# With no clip clamp, lock the window to its original post-trim length.
	# Recomputing it on each edit would let the nudge change playback duration.
	if target_duration_sec <= 0.0:
		var trim := roundi((actual_preroll_sec + latency_ms * 0.001) * raw_wav.mix_rate)
		target_duration_sec = float(maxi(1, frames - maxi(trim, 0))) / raw_wav.mix_rate
	if not _takes.has(clip_id):
		_takes[clip_id] = []
	var takes := _takes[clip_id]
	if takes.size() == MAX_TAKES_PER_CLIP:
		takes.pop_front()
	takes.append({
		"raw_wav": raw_wav,
		"actual_preroll_sec": actual_preroll_sec,
		"target_duration_sec": target_duration_sec,
		"latency_ms": latency_ms,
		"fade_in_ms": fade_in_ms,
		"nudge_ms": 0.0,
		"fx_preset": fx_preset if fx_preset in Fx.PRESETS else "Clean",
		"auto_level": auto_level,
		"safety_ceiling_db": safety_ceiling_db,
		"safety_limiter": safety_limiter,
		"defer_processing": defer_processing,
	})
	_selected[clip_id] = takes.size() - 1
	if defer_processing:
		return raw_wav
	return render(clip_id)


func count(clip_id: String) -> int:
	return _takes[clip_id].size() if _takes.has(clip_id) else 0


func active_index(clip_id: String) -> int:
	return _selected.get(clip_id, -1)


## Returns the stored dictionary so the host can add its own waveform metadata.
func active_take(clip_id: String) -> Dictionary:
	var index := active_index(clip_id)
	return _takes[clip_id][index] if index >= 0 else {}


func select_take(clip_id: String, index: int) -> AudioStreamWAV:
	if index < 0 or index >= count(clip_id):
		return null
	_selected[clip_id] = index
	return render(clip_id)


func set_fx(clip_id: String, preset: String) -> AudioStreamWAV:
	var take := active_take(clip_id)
	if take.is_empty() or preset not in Fx.PRESETS:
		return null
	take.fx_preset = preset
	take.erase("processed_wav")
	return render(clip_id)


func set_nudge(clip_id: String, nudge_ms: float) -> AudioStreamWAV:
	var take := active_take(clip_id)
	if take.is_empty() or not is_finite(nudge_ms):
		return null
	take.nudge_ms = clampf(nudge_ms, -MAX_NUDGE_MS, MAX_NUDGE_MS)
	take.erase("peak_db")
	take.erase("processed_wav")
	return render(clip_id)


func set_auto_level(clip_id: String, enabled: bool) -> AudioStreamWAV:
	var take := active_take(clip_id)
	if take.is_empty():
		return null
	take.auto_level = enabled
	take.erase("peak_db")
	take.erase("processed_wav")
	return render(clip_id)


func render(clip_id: String) -> AudioStreamWAV:
	var take := active_take(clip_id)
	if take.is_empty():
		return null
	if is_instance_valid(take.get("processed_wav", null)):
		return take["processed_wav"] as AudioStreamWAV
	if bool(take.get("defer_processing", false)):
		return take.raw_wav as AudioStreamWAV
	var fade_ms: float = take.fade_in_ms
	if take.auto_level:
		fade_ms = maxf(fade_ms, 6.0)
	var dry := Trimmer.trim_preroll(take.raw_wav, take.actual_preroll_sec,
		take.latency_ms * 0.001, take.target_duration_sec, fade_ms, take.nudge_ms, true)
	# Strided peak detection is <0.5ms even for a long stereo take.
	if not take.has("peak_db"):
		take.peak_db = Trimmer.get_peak_db(dry)
	# Deferred take: hand back the dry trim instantly; the worker computes the
	# processed WAV and score and stores it via set_processed().
	if take.auto_level:
		dry = Trimmer.auto_level(dry, take.peak_db)
	var processed := Fx.process(dry, take.fx_preset)
	take.output_peak_db = Limiter.peak_db(processed)
	return Limiter.limit(processed, float(take.get("safety_ceiling_db", -2.0)),
		bool(take.get("safety_limiter", true)))


func set_processed(clip_id: String, wav: AudioStreamWAV, output_peak_db: float = INF) -> void:
	if not is_instance_valid(wav):
		return
	var take := active_take(clip_id)
	if take.is_empty():
		return
	take.processed_wav = wav
	take.output_peak_db = output_peak_db if is_finite(output_peak_db) else Trimmer.get_peak_db(wav)


func clear() -> void:
	_takes.clear()
	_selected.clear()
