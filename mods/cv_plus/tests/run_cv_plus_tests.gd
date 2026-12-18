extends SceneTree

## CV+ v2.0 automated verification. Run with:
##   godot --headless --path <project> --script res://mods/cv_plus/tests/run_cv_plus_tests.gd

const Trimmer := preload("res://mods/cv_plus/audio/WavTrimmer.gd")
const Analyzer := preload("res://mods/cv_plus/audio/VoiceScoreAnalyzer.gd")
const Fx := preload("res://mods/cv_plus/audio/VoiceFxProcessor.gd")
const VaultScript := preload("res://mods/cv_plus/audio/TakeVault.gd")
const AsyncAudioWorkerScript := preload("res://mods/cv_plus/audio/AsyncAudioWorker.gd")
const Palette := preload("res://mods/cv_plus/ui_pack_scroller/AeroTheme.gd")
const ZipTests := preload("res://mods/cv_plus/tests/test_zip.gd")
const ThemeTests := preload("res://mods/cv_plus/tests/test_themes.gd")

class TestMatchGame:
	extends Node
	var statsteen: Dictionary = {"total_rounds": 1}
	var dynasteen: Dictionary = {"round": 0}


class TestDubGame:
	extends Node
	var resource: Resource
	var performance_array: Array = []
	var performing_finished := true
	var total_clips: int:
		get:
			return performance_array.size()


class TestDubMember:
	extends RefCounted
	var shared_omniclip: Resource
	var member_audio: AudioStream
	var score := 0.0


class TestPlmicDrawer:
	extends RefCounted
	func receive_plmic_data(_data: Variant) -> void:
		pass


class TestWaveformCore:
	extends RefCounted
	var plmic_drawer := TestPlmicDrawer.new()


class TestMatchWave:
	extends Control
	var vclip_stream := AudioStreamPlayer.new()
	var pecho: AudioStreamWAV
	var waveform_core := TestWaveformCore.new()

	func _ready() -> void:
		add_child(vclip_stream)

	func get_plmic_data() -> Array:
		var spectrum := PackedFloat32Array()
		spectrum.resize(512)
		spectrum.fill(0.1)
		return [spectrum.duplicate(), spectrum.duplicate(), spectrum.duplicate()]

	func get_vclip_data() -> Dictionary:
		var envelope := PackedByteArray()
		envelope.resize(256)
		envelope.fill(120)
		return {"max": envelope}


var _passed := 0
var _failed := 0


func _check(ok: bool, label: String) -> void:
	if ok:
		_passed += 1
		print("PASS | ", label)
	else:
		_failed += 1
		print("FAIL | ", label)


func _make_wav(data: PackedByteArray, rate: int = 16000, stereo: bool = false, bits: int = 16) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS if bits == 16 else AudioStreamWAV.FORMAT_8_BITS
	wav.mix_rate = rate
	wav.stereo = stereo
	wav.data = data
	return wav


func _silence(frames: int, rate: int = 16000, bits: int = 16, stereo: bool = false) -> PackedByteArray:
	var stride := (2 if bits == 16 else 1) * (2 if stereo else 1)
	var data := PackedByteArray()
	data.resize(frames * stride)
	return data


func _tone(frames: int, amplitude: float, freq: float = 220.0, rate: int = 16000,
		bits: int = 16, stereo: bool = false, start_frame: int = 0) -> PackedByteArray:
	var stride := (2 if bits == 16 else 1) * (2 if stereo else 1)
	var data := PackedByteArray()
	data.resize((start_frame + frames) * stride)
	for i in frames:
		var value := amplitude * sin(TAU * freq * float(i) / float(rate))
		for channel in (2 if stereo else 1):
			var offset := (start_frame + i) * stride + channel * (2 if bits == 16 else 1)
			if bits == 16:
				data.encode_s16(offset, clampi(int(round(32767.0 * value)), -32768, 32767))
			else:
				data.encode_s8(offset, clampi(int(round(127.0 * value)), -128, 127))
	return data


## Speech-like envelope: the 5-pillar analyzer's voice-activity detector
## requires real dynamics, so a constant sine is intentionally rejected.
func _speech(frames: int, amplitude: float, rate: int = 16000, start_frame: int = 0,
		freq: float = 180.0) -> PackedByteArray:
	var stride := 2
	var data := PackedByteArray()
	data.resize((start_frame + frames) * stride)
	const BOUNDS := [0.0, 0.17, 0.31, 0.52, 0.63, 0.79, 0.91, 1.0]
	const LEVELS := [0.55, 0.02, 0.32, 0.05, 0.60, 0.03, 0.38, 0.02]
	for i in frames:
		var t := float(i) / float(rate)
		var frac := float(i) / float(frames)
		var seg := 0
		for s in range(1, BOUNDS.size()):
			if frac >= float(BOUNDS[s]):
				seg = s
		var env := amplitude * float(LEVELS[seg]) * (0.75 + 0.25 * absf(sin(TAU * 3.0 * t)))
		var value := env * sin(TAU * freq * t) + 0.25 * env * sin(TAU * freq * 3.0 * t)
		data.encode_s16((start_frame + i) * stride, clampi(int(round(32767.0 * value)), -32768, 32767))
	return data


func _initialize() -> void:
	print("CV+ v2.0 test suite starting")
	_test_wav_trimmer()
	_test_analyzer()
	_test_fx()
	_test_vault()
	_test_limiter()
	ZipTests.run(_check)
	ThemeTests.run(_check)
	_test_config()
	_test_scenes()
	_test_session_scoring()
	_test_dub_results_fallback()
	await _test_session_processing_wait()
	await _test_async_audio_worker()
	_test_stop_commit_latency()
	_test_voice_bus_safety()
	await process_frame
	await process_frame
	print("CV+ TESTS: %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


func _test_async_audio_worker() -> void:
	var worker: Node = AsyncAudioWorkerScript.new()
	root.add_child(worker)
	var wav := _make_wav(_speech(16000, 0.45))
	var fx_results: Array[Variant] = []
	var fx_requests: Array[Variant] = []
	var fx_callback := func(key: Variant, result: Variant, _elapsed_ms: float) -> void:
		fx_requests.append(key)
		fx_results.append(result)
	var started := Time.get_ticks_usec()
	worker.call("submit_fx_task", {"key": "worker-fx"}, wav, "Phone / Radio",
		Callable(Fx, "process"), fx_callback)
	var submit_ms := float(Time.get_ticks_usec() - started) / 1000.0
	print("CV+ AsyncAudioWorker FX submission: %.3f ms" % submit_ms)
	_check(fx_results.is_empty(), "AsyncAudioWorker FX is not processed inline")
	_check(submit_ms < 5.0, "AsyncAudioWorker FX submission is under 5 ms")
	for frame in 300:
		if not fx_results.is_empty():
			break
		await process_frame
	_check(not fx_results.is_empty() and fx_results[0] is AudioStreamWAV,
		"AsyncAudioWorker FX completes on a worker thread")
	_check(not fx_requests.is_empty() and fx_requests[0] is Dictionary
		and int(fx_requests[0].get("changed_bytes", 0)) > 0
		and is_finite(float(fx_requests[0].get("peak_db", -INF))),
		"AsyncAudioWorker computes changed-byte count and peak off the main thread")

	var cancelled_results: Array[Variant] = []
	var score_callback := func(_key: Variant, result: Variant, _elapsed_ms: float) -> void:
		cancelled_results.append(result)
	worker.call("submit_score_task", "cancelled-score", wav, wav,
		Callable(Analyzer, "analyze"), score_callback)
	worker.call("cancel_all")
	for frame in 5:
		await process_frame
	_check(cancelled_results.is_empty(), "AsyncAudioWorker cancellation drops stale results")

	var score_results: Array[Variant] = []
	var live_score_callback := func(_key: Variant, result: Variant, _elapsed_ms: float) -> void:
		score_results.append(result)
	worker.call("submit_score_task", "live-score", wav, wav,
		Callable(Analyzer, "analyze"), live_score_callback)
	for frame in 300:
		if not score_results.is_empty():
			break
		await process_frame
	_check(not score_results.is_empty() and score_results[0] is Dictionary,
		"AsyncAudioWorker scoring completes after cancellation")

	var store := load("res://mods/cv_plus/audio/SessionScoreStore.gd")
	store.call("clear")
	for i in 3:
		worker.call("submit_score_task", {"key": "multi-%d" % i}, wav, wav,
			Callable(Analyzer, "analyze"), Callable(self, "_record_async_score").bind(i, store))
	for frame in 300:
		if int(store.call("count")) == 3:
			break
		await process_frame
	var multi_scores: Array = store.call("all")
	var all_nonzero := multi_scores.size() == 3
	for result in multi_scores:
		all_nonzero = all_nonzero and float(result.get("score_percent", 0.0)) > 0.0
		all_nonzero = all_nonzero and int(result.get("ref_samples", 0)) > 0
		all_nonzero = all_nonzero and int(result.get("player_samples", 0)) > 0
		for field in ["clip_index", "clip_id", "character", "score_percent", "rank", "subscores", "timing_offset_ms"]:
			all_nonzero = all_nonzero and result.has(field)
	_check(all_nonzero, "Three consecutive async clip scores are stored and none are cancelled")
	store.call("clear")
	worker.call("cancel_all")
	worker.free()


func _record_async_score(clip_key: Variant, result: Variant, _elapsed_ms: float,
		index: int, store: Variant) -> void:
	if not clip_key is Dictionary or not result is Dictionary or result.is_empty():
		return
	store.call("begin", "dub:three-clip-test", 3)
	store.call("record", str(clip_key.get("key", "")), index, "Tester", result)


## --script mode does not run the normal autoload shutdown path; free the
## service-owned players explicitly so Godot reports a spotless exit.
## Simulates finishing two Dub Mode clips and verifies the scoreboard data.
func _test_session_scoring() -> void:
	var Store = load("res://mods/cv_plus/audio/SessionScoreStore.gd")
	var Collector = load("res://mods/cv_plus/audio/SessionScoreCollector.gd")
	if not is_instance_valid(Store) or not is_instance_valid(Collector):
		_check(false, "Session score store / collector load")
		return
	Store.clear()
	# Real project audio (not just a synthetic tone) must produce live scores.
	var real_audio: AudioStreamWAV = load("res://audio/sfx/sfx-wham.wav") as AudioStreamWAV
	if is_instance_valid(real_audio):
		for i in 2:
			var real_result := Analyzer.analyze(real_audio, real_audio)
			Store.begin("dub:real", 2)
			Store.record("real-%d" % i, i, "Real", real_result)
		_check(Store.count() == 2, "Real project audio: 2 scored dub clips recorded")
		var real_bundle: Dictionary = Collector.call("collect", null, "dub")
		_check(float(real_bundle.get("overall", 0.0)) > 0.0,
			"Real project audio: overall_score > 0.0%")
		Store.clear()

	var reference := _make_wav(_speech(8000, 0.5), 16000, false, 16)
	for i in 2:
		var take := _make_wav(_speech(8000, 0.45), 16000, false, 16)
		var analysis := Analyzer.analyze(reference, take)
		Store.begin("dub:fixture", 2)
		Store.record("clip-%d" % i, i, "Tester", analysis)
	_check(Store.count() == 2, "SessionScoreStore holds 2 finished dub takes")
	var bundle: Dictionary = Collector.call("collect", null, "dub")
	var results: Array = bundle.get("results", [])
	_check(results.size() == 2, "SessionResults data reports 2 clips")
	var pillars_ok := true
	for result in results:
		if float(result.get("score_percent", 0.0)) <= 0.0:
			pillars_ok = false
		for key in ["timing", "pitch", "energy", "timbre", "cleanliness"]:
			if float(result.get(key, 0.0)) <= 0.0:
				pillars_ok = false
	_check(pillars_ok, "Both clips have non-zero 5-pillar scores")
	_check(float(bundle.get("overall", 0.0)) > 0.0, "Overall score is non-zero")

	var modal: Node = (load("res://mods/cv_plus/ui_gameplay_hud/SessionResultsModal.tscn") as PackedScene).instantiate()
	root.add_child(modal)
	var typed_results: Array[Dictionary] = []
	for entry in results:
		typed_results.append(entry as Dictionary)
	modal.call("setup", typed_results, "Fixture Pack", "Dub", true, false, true, 2)
	# --script mode can defer CanvasLayer._ready; build explicitly for the check.
	modal.call("_build")
	var shows_count := false
	for label in modal.find_children("*", "Label", true, false):
		if "2 / 2 clips" in (label as Label).text:
			shows_count = true
			break
	_check(shows_count, "SessionResultsModal displays '2 / 2 clips'")
	_check(absf(float(modal.get("overall_score")) - float(bundle.get("overall", 0.0))) < 0.01,
		"SessionResultsModal shows real overall score")
	modal.call("_skip_reveal")
	var final_score := modal.find_child("OverallScore", true, false) as Label
	_check(is_instance_valid(final_score) and final_score.text == "%.1f%%" % float(bundle.get("overall", 0.0)),
		"SessionResultsModal click-to-skip reveals the final overall score")
	var bars_final := true
	for bar: ProgressBar in modal.find_children("*", "ProgressBar", true, false):
		bars_final = bars_final and is_equal_approx(bar.value, float(bar.get_meta("target", 0.0)))
	_check(bars_final, "SessionResultsModal click-to-skip completes all pillar bars")
	var percentage_labels_ok := true
	for bar: ProgressBar in modal.find_children("*", "ProgressBar", true, false):
		var value_label := bar.get_parent().get_child(2) as Label
		percentage_labels_ok = percentage_labels_ok and not value_label.clip_text
		percentage_labels_ok = percentage_labels_ok and value_label.text.ends_with("%")
		percentage_labels_ok = percentage_labels_ok and value_label.custom_minimum_size.x >= 76.0
	_check(percentage_labels_ok, "SessionResultsModal pillar percentage labels remain visible and unclipped")
	modal.free()
	Store.clear()


func _test_dub_results_fallback() -> void:
	var store := load("res://mods/cv_plus/audio/SessionScoreStore.gd")
	var collector := load("res://mods/cv_plus/audio/SessionScoreCollector.gd")
	store.call("clear")
	var game := TestDubGame.new()
	var player := _make_wav(_speech(8000, 0.4), 16000, false, 16)
	for i in 6:
		var member := TestDubMember.new()
		member.member_audio = player
		member.score = 1.55
		game.performance_array.append(member)
	root.add_child(game)
	store.call("begin", "dub:%d" % game.get_instance_id(), 6)
	store.call("record", str(game.performance_array[0].get_instance_id()), 0, "Tester", {
		"score_percent": 82.0, "rank": "A", "timing": 80.0, "pitch": 81.0,
		"energy": 83.0, "timbre": 84.0, "cleanliness": 85.0, "timing_offset_ms": 4.0,
	})
	var bundle: Dictionary = collector.call("collect", game, "dub")
	var results: Array = bundle.get("results", [])
	var has_six_nonzero := results.size() == 6 and int(bundle.get("total", 0)) == 6
	for result in results:
		has_six_nonzero = has_six_nonzero and float(result.get("score_percent", 0.0)) > 0.0
	_check(has_six_nonzero and is_equal_approx(float(results[0].get("score_percent", 0.0)), 82.0),
		"Dub results merge async scores with native fallback for all 6 clips")
	_check(float(bundle.get("overall", 0.0)) > 0.0,
		"Dub results modal fallback prevents zero overall after recorded clips")
	game.free()
	store.call("clear")


func _test_voice_bus_safety() -> void:
	var voice_bus := AudioServer.get_bus_index("Voice")
	var compressor: AudioEffectCompressor
	var limiter: AudioEffectLimiter
	if voice_bus >= 0:
		for i in AudioServer.get_bus_effect_count(voice_bus):
			var effect := AudioServer.get_bus_effect(voice_bus, i)
			if effect is AudioEffectCompressor and effect.resource_name == "CV+ Voice Compressor":
				compressor = effect as AudioEffectCompressor
			elif effect is AudioEffectLimiter and effect.resource_name == "CV+ Voice Safety Limiter":
				limiter = effect as AudioEffectLimiter
	_check(is_instance_valid(compressor) and is_equal_approx(compressor.threshold, -12.0)
		and is_equal_approx(compressor.ratio, 4.0) and is_equal_approx(compressor.attack_us, 5000.0)
		and is_equal_approx(compressor.release_ms, 80.0),
		"Voice bus compressor is configured for live capture safety")
	_check(is_instance_valid(limiter) and is_equal_approx(limiter.ceiling_db, -1.5)
		and is_equal_approx(limiter.threshold_db, -3.0),
		"Voice bus limiter ceiling and threshold are configured")


func _test_stop_commit_latency() -> void:
	var studio_script := load("res://mods/cv_plus/audio/StudioSession.gd")
	var studio: Node = studio_script.new()
	var game := TestMatchGame.new()
	var wave := TestMatchWave.new()
	var reference := _make_wav(_speech(16000, 0.4), 16000, false, 16)
	root.add_child(game)
	root.add_child(wave)
	wave.vclip_stream.stream = reference
	root.add_child(studio)
	studio.set("game", game)
	studio.set("dub", false)
	var test_clip_id := str(reference.get_instance_id())
	studio.set("clip_id", test_clip_id)
	studio.set("_record_id", test_clip_id)
	studio.set("_match_wave", wave)
	studio.set("_audio_worker", null)
	var take := _make_wav(_speech(16000, 0.45), 16000, false, 16)
	var timings: Array[float] = []
	var returned_take: AudioStreamWAV
	for i in 5:
		var start := Time.get_ticks_usec()
		returned_take = studio.call("commit", take, 0.2, 0.8, 0.0)
		timings.append(float(Time.get_ticks_usec() - start) / 1000.0)
	timings.sort()
	var median_ms := timings[2]
	print("CV+ StudioSession.commit median: %.3f ms" % median_ms)
	_check(is_instance_valid(returned_take) and median_ms < 5.0,
		"StudioSession Stop Recording commit stays under 5 ms on the main thread")
	studio.free()
	wave.free()
	game.free()


func _test_session_processing_wait() -> void:
	var game := TestMatchGame.new()
	var wave := TestMatchWave.new()
	var reference := _make_wav(_speech(16000, 0.4), 16000, false, 16)
	wave.vclip_stream.stream = reference
	root.add_child(game)
	root.add_child(wave)
	var worker: Node = AsyncAudioWorkerScript.new()
	root.add_child(worker)
	var studio: Node = load("res://mods/cv_plus/audio/StudioSession.gd").new()
	root.add_child(studio)
	var clip_key := str(reference.get_instance_id())
	studio.set("game", game)
	studio.set("dub", false)
	studio.set("clip_id", clip_key)
	studio.set("_record_id", clip_key)
	studio.set("_match_wave", wave)
	studio.set("_audio_worker", worker)
	studio.call("commit", _make_wav(_speech(16000, 0.45), 16000, false, 16), 0.0, 1.0)
	_check(studio.call("has_pending_dub_processing"),
		"StudioSession tracks pending processed audio before final playback")
	for frame in 300:
		if not bool(studio.call("has_pending_dub_processing")):
			break
		await process_frame
	var vault: Object = studio.get("vault")
	var take: Dictionary = vault.call("active_take", clip_key)
	_check(not bool(studio.call("has_pending_dub_processing"))
		and is_instance_valid(take.get("processed_wav")),
		"StudioSession waits until processed audio is ready for final playback")
	studio.free()
	wave.free()
	game.free()


func _test_wav_trimmer() -> void:
	var rate := 16000
	var mono16 := _make_wav(_tone(4000, 0.5), rate, false, 16)
	var trimmed := Trimmer.trim_preroll(mono16, 0.1, 0.0)
	_check(trimmed.data.size() == 2400 * 2 and trimmed.data.size() % 2 == 0, "WavTrimmer mono16 exact byte length & alignment")

	var stereo16 := _make_wav(_tone(4000, 0.5, 220.0, rate, 16, true), rate, true, 16)
	var trimmed_s := Trimmer.trim_preroll(stereo16, 0.1, 0.0)
	_check(trimmed_s.data.size() == 2400 * 4 and trimmed_s.data.size() % 4 == 0, "WavTrimmer stereo16 exact byte length & alignment")

	var mono8 := _make_wav(_tone(4000, 0.5, 220.0, rate, 8, false), rate, false, 8)
	var trimmed8 := Trimmer.trim_preroll(mono8, 0.1, 0.0)
	_check(trimmed8.data.size() == 2400 and trimmed8.data.size() % 1 == 0, "WavTrimmer mono8 exact byte length & alignment")

	_check(trimmed.data.decode_s16(0) == 0, "WavTrimmer smooth fade-in applied")

	var a := Trimmer.trim_preroll(mono16, 0.1, 0.0, 0.15, 6.0, -0.05, true)
	var b := Trimmer.trim_preroll(mono16, 0.1, 0.0, 0.15, 6.0, 0.0, true)
	var c := Trimmer.trim_preroll(mono16, 0.1, 0.0, 0.15, 6.0, 0.05, true)
	_check(a.data.size() == b.data.size() and b.data.size() == c.data.size(), "WavTrimmer nudge -50/0/+50ms preserves length")
	_check(a.data != b.data or b.data != c.data, "WavTrimmer nudge re-slices audio")

	var quiet := _make_wav(_tone(4000, 0.2, 220.0, rate, 16, false), rate, false, 16)
	var leveled := Trimmer.auto_level(quiet)
	var peak := Trimmer.get_peak_db(leveled)
	_check(leveled.data.size() == quiet.data.size(), "WavTrimmer auto-level keeps byte length")
	_check(peak > -4.0 and peak < 0.0, "WavTrimmer auto-level targets -2dB without overflow")

	_check(Trimmer.trim_preroll(null, 0.1, 0.0) == null, "WavTrimmer null input is safe")
	var empty := _make_wav(PackedByteArray(), rate, false, 16)
	_check(Trimmer.trim_preroll(empty, 0.1, 0.0) == empty, "WavTrimmer empty input is safe")
	var huge := Trimmer.trim_preroll(mono16, 99.0, 0.0)
	_check(is_instance_valid(huge) and huge.data.size() == mono16.data.size(), "WavTrimmer out-of-bounds preroll is safe")

	var end_anchored_data := _silence(90880, rate, 16, false)
	end_anchored_data.encode_s16(roundi(1.68 * rate) * 2, 32767)
	var end_anchored_wav := _make_wav(end_anchored_data, rate, false, 16)
	var end_anchored := Trimmer.trim_end_anchored(end_anchored_wav, 1000000, 5000000,
		1.5, 0.0, 0.0, 4.0, 0.0)
	var aligned_wav: AudioStreamWAV = end_anchored.get("wav")
	_check(is_instance_valid(aligned_wav) and aligned_wav.data.size() == 64000 * 2
		and aligned_wav.data.decode_s16(0) == 32767
		and aligned_wav.format == end_anchored_wav.format
		and aligned_wav.stereo == end_anchored_wav.stereo
		and aligned_wav.mix_rate == end_anchored_wav.mix_rate,
		"End-anchored 1.50s preroll + 0.18s warmup trims the 0:00 impulse within 10 ms")

func _test_analyzer() -> void:
	var ref := _make_wav(_speech(8000, 0.5), 16000, false, 16)
	var same := Analyzer.analyze(ref, ref)
	_check(is_finite(same.score_percent) and same.score_percent >= 96.0 and same.rank == "S+", "Analyzer identical audio >=96% S+")
	_check(absf(float(same.timing_offset_ms)) < 20.0, "Analyzer identical audio ~0ms offset")

	var silent := _make_wav(_silence(8000), 16000, false, 16)
	var dead := Analyzer.analyze(ref, silent)
	_check(is_finite(dead.score_percent) and dead.score_percent < 10.0 and dead.rank == "D", "Analyzer pure silence <10% D")

	var quiet_ref := _make_wav(_speech(8000, 0.1), 16000, false, 16)
	var quiet_result := Analyzer.analyze(quiet_ref, quiet_ref)
	_check(quiet_result.score_percent >= 85.0, "Analyzer quiet -18dB identical audio >=85%")

	var shifted := _make_wav(_speech(8000, 0.5, 16000, 1920), 16000, false, 16)
	var shifted_result := Analyzer.analyze(ref, shifted)
	_check(float(shifted_result.timing_offset_ms) > 60.0, "Analyzer detects +120ms timing offset")
	_check(float(shifted_result.timing) < float(same.timing), "Analyzer lowers timing score for shifted audio")

	var null_result := Analyzer.analyze(null, ref)
	_check(is_finite(null_result.score_percent) and not is_nan(null_result.score_percent), "Analyzer null input never NaN")
	var short_result := Analyzer.analyze(ref, _make_wav(_speech(1000, 0.5), 16000, false, 16))
	_check(is_finite(short_result.score_percent) and not is_nan(short_result.score_percent), "Analyzer mismatched length never NaN")

	var envelope := PackedByteArray()
	for value in [140, 8, 90, 12, 160, 5, 110, 10, 130, 6, 70, 8]:
		envelope.append(value)
	var fallback_ref := Analyzer.wav_from_envelope(envelope)
	var fallback_result := Analyzer.analyze(fallback_ref, ref)
	_check(not Analyzer.decode_mono(fallback_ref).is_empty() and fallback_result.score_percent > 0.0,
		"Compressed-reference envelope fallback produces scoreable PCM")


func _test_fx() -> void:
	var mono := _make_wav(_tone(6000, 0.4), 16000, false, 16)
	var stereo := _make_wav(_tone(6000, 0.4, 220.0, 16000, 16, true), 16000, true, 16)
	for preset in Fx.PRESETS:
		var out := Fx.process(mono, preset)
		var ok := is_instance_valid(out) and out.data.size() == mono.data.size() and out.data.size() % 2 == 0
		var changed_samples := 0
		if is_instance_valid(out):
			for offset in range(0, mono.data.size(), 2):
				if out.data.decode_s16(offset) != mono.data.decode_s16(offset):
					changed_samples += 1
		var diff_ratio := float(changed_samples) / float(maxi(1, mono.data.size() / 2))
		if preset != "Clean":
			ok = ok and out.mix_rate == mono.mix_rate and diff_ratio > 0.05
			_check(ok, "VoiceFxProcessor %s alters >5%% PCM samples without changing duration/rate" % preset)
		else:
			_check(ok and out.mix_rate == mono.mix_rate, "VoiceFxProcessor Clean preserves exact duration/rate")
		var finite := true
		if ok:
			for i in range(0, out.data.size(), 2):
				var s := out.data.decode_s16(i)
				if not is_finite(float(s)) or s < -32768 or s > 32767:
					finite = false
					break
		_check(finite, "VoiceFxProcessor " + preset + " mono valid bounded PCM")
		var out_s := Fx.process(stereo, preset)
		_check(is_instance_valid(out_s) and out_s.data.size() == stereo.data.size() and out_s.data.size() % 4 == 0,
			"VoiceFxProcessor " + preset + " stereo exact length / alignment")
	var clean := Fx.process(mono, "Clean")
	_check(clean.data == mono.data, "VoiceFxProcessor Clean is exact bypass")


func _test_vault() -> void:
	var vault := VaultScript.new()
	var clip := "test/one"
	var wav := _make_wav(_tone(4000, 0.4), 16000, false, 16)
	var first := vault.add_take(clip, wav, 0.1, 0.15, "Clean")
	for i in 2:
		vault.add_take(clip, wav, 0.1, 0.15, "Clean")
	_check(vault.count(clip) == 3, "TakeVault holds exactly 3 takes")
	var raw_first: PackedByteArray = (vault.active_take(clip).get("raw_wav") as AudioStreamWAV).data
	vault.add_take(clip, wav, 0.1, 0.15, "Clean")
	_check(vault.count(clip) == 3 and vault.active_index(clip) == 2, "TakeVault FIFO cap keeps newest take")
	var rendered := vault.render(clip)
	vault.set_nudge(clip, 50.0)
	var nudged := vault.render(clip)
	_check(nudged.data.size() == rendered.data.size() and nudged.data != rendered.data, "TakeVault nudge re-renders without losing length")
	_check(vault.active_take(clip).raw_wav.data == raw_first, "TakeVault keeps original raw bytes non-destructively")
	var length_before := vault.render(clip).data.size()
	vault.set_fx(clip, "Phone / Radio")
	_check(vault.render(clip).data.size() == length_before, "TakeVault FX re-render preserves length")
	vault.clear()
	_check(vault.count(clip) == 0, "TakeVault clears memory cleanly")

	var stop_vault := VaultScript.new()
	var stop_wav := _make_wav(_tone(48000, 0.8), 16000, false, 16)
	var stop_times: Array[float] = []
	var stop_output: AudioStreamWAV
	for i in 5:
		var stop_start := Time.get_ticks_usec()
		stop_output = stop_vault.add_take("stop/latency-%d" % i, stop_wav, 0.2, 1.0,
			"Clean", 0.0, 6.0, true, -2.0, true, true)
		stop_times.append(float(Time.get_ticks_usec() - stop_start) / 1000.0)
	stop_times.sort()
	var stop_ms := stop_times[2]
	print("CV+ deferred stop take insertion median: %.3f ms" % stop_ms)
	_check(stop_ms < 5.0 and stop_output == stop_wav,
		"Deferred Stop Recording take insertion stays below 5 ms without trimming inline")
	_check(not stop_vault.active_take("stop/latency-4").has("processed_wav"),
		"Deferred Stop Recording leaves DSP to AsyncAudioWorker")


func _test_limiter() -> void:
	var Limiter = load("res://mods/cv_plus/audio/VoiceSafetyLimiter.gd")
	if not is_instance_valid(Limiter):
		_check(false, "VoiceSafetyLimiter loads")
		return
	var loud := _make_wav(_tone(2000, 1.0), 16000, false, 16)
	var limited: AudioStreamWAV = Limiter.limit(loud, -2.0, true)
	_check(limited.data.size() == loud.data.size() and limited.data.size() % 2 == 0,
		"VoiceSafetyLimiter keeps exact byte length & alignment")
	_check(Limiter.peak_db(limited) <= -1.99, "VoiceSafetyLimiter caps peak below -2 dBFS")
	var quiet := _make_wav(_tone(2000, 0.05), 16000, false, 16)
	var bypass: AudioStreamWAV = Limiter.limit(quiet, -2.0, true)
	_check(bypass.data == quiet.data, "VoiceSafetyLimiter exact bypass below ceiling")
	var stereo := _make_wav(_tone(2000, 1.0, 220.0, 16000, 16, true), 16000, true, 16)
	var limited_s: AudioStreamWAV = Limiter.limit(stereo, -2.0, true)
	_check(limited_s.data.size() == stereo.data.size() and limited_s.data.size() % 4 == 0,
		"VoiceSafetyLimiter stereo alignment")
	_check(Limiter.peak_db(limited_s) <= -1.99, "VoiceSafetyLimiter stereo peak capped")
	var eight := _make_wav(_tone(2000, 1.0, 220.0, 16000, 8, false), 16000, false, 8)
	var limited8: AudioStreamWAV = Limiter.limit(eight, -2.0, true)
	var safe8 := true
	for b in limited8.data:
		if not is_finite(float(b)):
			safe8 = false
	_check(limited8.data.size() == eight.data.size() and safe8, "VoiceSafetyLimiter 8-bit valid output")

	var clipped_data := PackedByteArray()
	clipped_data.resize(8000 * 2)
	for i in 8000:
		var sample := clampi(roundi(32767.0 * 1.5 * sin(TAU * 220.0 * float(i) / 16000.0)), -32768, 32767)
		clipped_data.encode_s16(i * 2, sample)
	var clipped := _make_wav(clipped_data, 16000, false, 16)
	var softened := Trimmer.auto_level(clipped)
	var softened_peak := Trimmer.get_peak_db(softened)
	var rail_count := 0
	var high_sample_levels := {}
	for i in range(0, softened.data.size(), 2):
		var sample := softened.data.decode_s16(i)
		if absi(sample) >= 32000:
			rail_count += 1
		if absi(sample) >= 20600:
			high_sample_levels[absi(sample)] = true
	_check(softened_peak <= -1.4, "WavTrimmer full-scale soft limiter stays at or below -1.4 dBFS")
	_check(rail_count == 0 and high_sample_levels.size() > 8,
		"WavTrimmer soft knee removes hard PCM rails and preserves rounded peak levels")


func _test_config() -> void:
	# Autoload identifiers are unavailable to a --script main loop at compile
	# time, so resolve the live autoload node dynamically.
	var cfg := root.get_node_or_null("ModConfig")
	if not is_instance_valid(cfg):
		_check(false, "ModConfig autoload available")
		return
	var original_path := str(cfg.get("config_path"))
	var temp_path := "user://cv_plus_test_config.cfg"
	cfg.set("config_path", temp_path)
	var original_theme := str(cfg.get("theme_name"))
	var original_preroll := float(cfg.get("preroll_seconds"))
	cfg.set("theme_name", "Frutiger Eco")
	cfg.set("preroll_seconds", 2.25)
	cfg.set("use_advanced_scoring", false)
	cfg.set("slow_mo_speed", 0.85)
	cfg.call("save_config", false)
	cfg.set("theme_name", "Aero Cyan")
	cfg.set("preroll_seconds", 0.0)
	cfg.set("use_advanced_scoring", true)
	cfg.set("slow_mo_speed", 0.75)
	cfg.call("load_config")
	_check(str(cfg.get("theme_name")) == "Frutiger Eco", "ModConfig round-trip theme_name")
	_check(is_equal_approx(float(cfg.get("preroll_seconds")), 2.25), "ModConfig round-trip preroll_seconds")
	_check(not bool(cfg.get("use_advanced_scoring")), "ModConfig round-trip use_advanced_scoring")
	_check(is_equal_approx(float(cfg.get("slow_mo_speed")), 0.85), "ModConfig round-trip slow_mo_speed")
	cfg.set("theme_name", original_theme)
	cfg.set("preroll_seconds", original_preroll)
	cfg.set("use_advanced_scoring", true)
	cfg.set("slow_mo_speed", 0.75)
	cfg.set("config_path", original_path)
	cfg.call("load_config")
	var file := DirAccess.open("user://")
	if is_instance_valid(file) and file.file_exists("cv_plus_test_config.cfg"):
		file.remove("cv_plus_test_config.cfg")


func _test_scenes() -> void:
	var config := root.get_node_or_null("ModConfig")
	var original_fx := str(config.get("fx_preset")) if is_instance_valid(config) else "Clean"
	if is_instance_valid(config):
		config.set("fx_preset", "Clean")
	var hud: Node = (load("res://mods/cv_plus/ui_gameplay_hud/RecordingHUD.tscn") as PackedScene).instantiate()
	hud.set_meta("gameplay_mode", "dub")
	hud.set_meta("gameplay_root", null)
	root.add_child(hud)
	hud.visible = true
	_check(is_instance_valid(hud.get_node_or_null("AssistPanel/Margin/VBox/TakeRow/Take3")), "RecordingHUD take vault row loads")
	_check(is_instance_valid(hud.get_node_or_null("AssistPanel/Margin/VBox/FxRow/FxOption")), "RecordingHUD FX dropdown loads")
	_check(is_instance_valid(hud.get_node_or_null("AdrStreamer")), "RecordingHUD ADR overlay loads")
	_check(is_instance_valid(hud.get_node_or_null("StudioSession")), "RecordingHUD studio session loads")
	_check(hud.visible and hud.get_node("AssistPanel").visible == bool(config.get("show_assist_hud"))
		and hud.get_node("AssistPanel/Margin/VBox/MicHealthMeter").visible,
		"RecordingHUD and configured assist panel are visible on entry with Clean FX")
	_check(hud.get_node("AssistPanel/Margin/VBox/PreRollRow").visible
		and hud.get_node("AssistPanel/Margin/VBox/FxRow").visible,
		"RecordingHUD Pre-Roll and Voice FX are visible before Play or Record")
	_check(not hud.get_node("PreRollBar").visible,
		"RecordingHUD hides only the temporary pre-roll countdown while idle")
	hud.free()
	if is_instance_valid(config):
		config.set("fx_preset", original_fx)

	var settings: Node = (load("res://mods/cv_plus/ui_gameplay_hud/ModSettingsModal.tscn") as PackedScene).instantiate()
	root.add_child(settings)
	_check(settings.get_node("%Tabs").get_child_count() == 3, "ModSettingsModal has 3 tabs")
	_check(is_instance_valid(settings.get_node_or_null("%AdvancedScoring")), "Settings advanced scoring toggle exists")
	_check(is_instance_valid(settings.get_node_or_null("%Diagnostics")), "Settings diagnostics panel exists")
	settings.free()

	var modal: Node = (load("res://mods/cv_plus/ui_gameplay_hud/SessionResultsModal.tscn") as PackedScene).instantiate()
	root.add_child(modal)
	var results: Array[Dictionary] = [{
		"score_percent": 91.4, "rank": "S", "timing_offset_ms": 12.0,
		"timing": 90.0, "pitch": 88.0, "energy": 92.0, "timbre": 89.0,
		"cleanliness": 95.0, "character": "Tester", "coach_tips": ["Great take"],
	}]
	modal.call("setup", results, "Test Pack", "Dub", true, true, true)
	_check(absf(float(modal.get("overall_score")) - 91.4) < 0.01 and str(modal.get("overall_rank")) == "S",
		"SessionResultsModal setup computes score & rank")
	modal.free()
