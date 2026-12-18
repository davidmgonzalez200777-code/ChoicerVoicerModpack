class_name ScoreWorker
extends RefCounted

## RefCounted WorkerThreadPool job. Holds only data, never a live scene node,
## so it can finish harmlessly after a scene change. A generation counter lets
## stale jobs bail out instantly without blocking teardown.

const Trimmer := preload("res://mods/cv_plus/audio/WavTrimmer.gd")
const Fx := preload("res://mods/cv_plus/audio/VoiceFxProcessor.gd")
const Limiter := preload("res://mods/cv_plus/audio/VoiceSafetyLimiter.gd")
const Analyzer := preload("res://mods/cv_plus/audio/VoiceScoreAnalyzer.gd")

static var current_generation: int = 0

var generation: int = 0
var payload: Dictionary = {}
var result: Dictionary = {}
var processed_wav: AudioStreamWAV = null
var done: bool = false


static func invalidate() -> void:
	current_generation += 1


func _init(job_payload: Dictionary, job_generation: int) -> void:
	payload = job_payload.duplicate(true)
	generation = job_generation


## Runs on a WorkerThreadPool worker thread. No scene tree access at all.
func run() -> void:
	if generation != current_generation:
		done = true
		return
	var raw: AudioStreamWAV = payload.get("raw") as AudioStreamWAV
	if not is_instance_valid(raw) or raw.data.is_empty():
		done = true
		return
	# Native C++ slice + tiny fades only; peak is strided 64 frames.
	var dry := Trimmer.trim_preroll(raw, float(payload.get("before", 0.0)),
		float(payload.get("latency_ms", 0.0)) / 1000.0,
		float(payload.get("target", 0.0)), float(payload.get("fade_ms", 6.0)), 0.0, true)
	var peak := Trimmer.measure_peak_db(dry)
	var processed: AudioStreamWAV = dry
	if bool(payload.get("auto_level", false)):
		processed = Trimmer.auto_level(processed, peak)
	processed = Fx.process(processed, str(payload.get("fx_preset", "Clean")))
	processed = Limiter.limit(processed, float(payload.get("ceiling_db", -2.0)),
		bool(payload.get("safety", true)))
	var scoring_input: AudioStreamWAV = processed if is_instance_valid(processed) else dry
	var reference: AudioStreamWAV = payload.get("reference") as AudioStreamWAV
	if not is_instance_valid(reference):
		reference = Analyzer.wav_from_envelope(payload.get("envelope", PackedByteArray()))
	var analysis := Analyzer.analyze(reference, scoring_input)
	result = analysis.duplicate(true)
	result.native_score = float(payload.get("native", 0.0))
	processed_wav = processed
	done = true
