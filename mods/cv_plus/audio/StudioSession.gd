extends Node
## Lives with the gameplay HUD, even when the user hides the assist panel.
## A new scene gets a fresh vault. Never store WAV resources in ModConfig.

const Vault := preload("res://mods/cv_plus/audio/TakeVault.gd")
const Analyzer := preload("res://mods/cv_plus/audio/VoiceScoreAnalyzer.gd")
const Trimmer := preload("res://mods/cv_plus/audio/WavTrimmer.gd")
const Fx := preload("res://mods/cv_plus/audio/VoiceFxProcessor.gd")
const Limiter := preload("res://mods/cv_plus/audio/VoiceSafetyLimiter.gd")
const SCORE_DEBOUNCE := 0.22

signal changed
signal score_updated(clip_key: String)

var vault := Vault.new()
var _audio_worker: Node
var game: Node
var dub := false
var clip_id := ""
var _record_id := ""
var _match_wave: Control
var _last_fx := ""
var _last_level := false
var _last_progress := -1
var _played := {}
var _scores_seen := {}
var _preview := AudioStreamPlayer.new()
var _compare_next: AudioStreamWAV
var _context_time := -1.0
var _context_end := 0.0
var _context_cues: Array[Dictionary] = []
var _context_players: Array[AudioStreamPlayer] = []
var _previous_image: Texture2D
var _score_pending: Dictionary = {}
var _score_wait: float = 0.0
var _score_versions: Dictionary = {}
var _fx_request_id: int = 0
var _fx_request_tokens: Dictionary = {}
var _pending_fx_requests: Dictionary = {}
var _last_scored_clip_id := ""


func _ready() -> void:
	_audio_worker = ModInjector.audio_worker
	_preview.name = "Audition"
	_preview.bus = &"Pecho"
	add_child(_preview)


func setup(root: Node, mode: String) -> void:
	if not is_instance_valid(root):
		return
	game = root
	dub = mode == "dub"
	if not dub:
		_match_wave = game.find_child("WaveformPlayControl", true, false)
	_preview.finished.connect(_next_preview)
	_last_fx = ModConfig.fx_preset
	_last_level = ModConfig.auto_level_enabled
	ModInjector.pre_roll.studio = self
	if not ModInjector.pre_roll.preroll_cancelled.is_connected(_restore_cancelled):
		ModInjector.pre_roll.preroll_cancelled.connect(_restore_cancelled)
	if dub and is_instance_valid(game.get("audio_interface_manager")):
		if not ModInjector.pre_roll.preroll_started.is_connected(_bind_guide):
			ModInjector.pre_roll.preroll_started.connect(_bind_guide)
	ModConfig.config_changed.connect(_sync_config)
	_sync_clip()


func _bind_guide(_seconds: float) -> void:
	if is_instance_valid(game) and is_instance_valid(game.get("audio_interface_manager")):
		ModInjector.pre_roll.prepare_reference(game.audio_interface_manager.audio_player_vclip)


func _exit_tree() -> void:
	stop_preview()
	if is_instance_valid(ModInjector) and is_instance_valid(ModInjector.pre_roll):
		if ModInjector.pre_roll.studio == self:
			ModInjector.pre_roll.studio = null
			ModInjector.pre_roll.last_recording = null
		if ModInjector.pre_roll.preroll_cancelled.is_connected(_restore_cancelled):
			ModInjector.pre_roll.preroll_cancelled.disconnect(_restore_cancelled)
		if ModInjector.pre_roll.preroll_started.is_connected(_bind_guide):
			ModInjector.pre_roll.preroll_started.disconnect(_bind_guide)
	if ModConfig.config_changed.is_connected(_sync_config):
		ModConfig.config_changed.disconnect(_sync_config)
	if _preview.finished.is_connected(_next_preview):
		_preview.finished.disconnect(_next_preview)
	vault.clear()


func _clip_key() -> String:
	if dub:
		if game.performing_finished or game.clip_index >= game.performance_array.size():
			return ""
		return str(game.performance_array[game.clip_index].get_instance_id())
	if game is MatchMasterBase:
		return "%s/%s" % [game.dynasteen.round, game.dynasteen.on_contestant]
	# Standalone RecordMaster scenes also use the match waveform.
	if is_instance_valid(_match_wave) and _match_wave.vclip_stream.stream:
		return str(_match_wave.vclip_stream.stream.get_instance_id())
	return ""


func _sync_clip() -> void:
	var next := _clip_key()
	if next == clip_id:
		return
	stop_preview()
	clip_id = next
	changed.emit()


func _process(delta: float) -> void:
	_process_score(delta)
	if not is_instance_valid(game) or not game.is_inside_tree():
		return
	_sync_clip()
	if dub:
		_update_dub_progress()
		if previewing() and not can_edit():
			stop_preview()
		elif _context_time >= 0.0:
			_step_context(delta)
	elif game is MatchMasterBase:
		_update_scores()


func can_edit() -> bool:
	if clip_id.is_empty() or ModInjector.pre_roll.state != PreRollController.State.IDLE:
		return false
	if dub:
		return not game._cv_plus_advancing and not game._cv_plus_enacting and game.audio_interface_manager.state == AudioInterfaceManagerBufferless.INTERFACE_STATE.IDLE and game.waveform_container.modulate.a > 0.05 and not game.btn_begin.visible
	return is_instance_valid(_match_wave) and _match_wave.is_visible_in_tree()


func begin_capture() -> void:
	stop_preview()
	_sync_clip()
	_record_id = clip_id


func can_commit() -> bool:
	return is_instance_valid(game) and is_inside_tree() and not _record_id.is_empty() and _clip_key() == _record_id


func commit(raw: AudioStreamWAV, before: float, target: float, pipeline_latency: float = 0.0,
		sync: Dictionary = {}) -> AudioStreamWAV:
	var duration := target
	if duration <= 0.0 and not sync.is_empty():
		duration = maxf(0.0, float(sync.get("raw_duration_sec", 0.0)) - float(sync.get("trim_sec", 0.0)))
	var output := vault.add_take(_record_id, raw, before, duration, ModConfig.fx_preset,
		ModConfig.latency_offset_ms + pipeline_latency * 1000.0,
		ModConfig.fade_in_ms, ModConfig.auto_level_enabled,
		ModConfig.voice_safety_ceiling_db, ModConfig.voice_safety_limiter, true)
	# Keep the game's analyzer data alongside the raw samples. Selecting a
	# take restores its own waveform and score input, never another take's.
	var take := vault.active_take(_record_id)
	if take.is_empty():
		return output
	take["needs_dead_mic_check"] = true
	if not sync.is_empty():
		take["sync"] = sync.duplicate()
	# Capture the reference AT TAKE TIME. By the time the background scorer
	# runs, clip_index may have advanced (or the session may be finished), so
	# reading live game state here was scoring the wrong clip or none at all.
	take["ref_wav"] = _reference_wav()
	take["ref_envelope"] = _reference_envelope().duplicate()
	if not is_instance_valid(take["ref_wav"]) and (take["ref_envelope"] as PackedByteArray).is_empty():
		push_warning("StudioSession: no reference PCM or waveform was available for clip %s" % _record_id)
	take["ref_index"] = _clip_index()
	take["ref_character"] = _clip_character()
	take["ref_total"] = _total_clips()
	take["native_score"] = _native_score(_clip_index())
	if dub:
		var aggregate: SpectrumAggregate = game.audio_interface_manager.spectrum_aggregate_plmic
		take["spectrum"] = aggregate.all_arrays().duplicate(true)
	else:
		take["spectrum"] = _match_wave.get_plmic_data().duplicate(true)
	_apply(output, true)
	_schedule_take_processing(_record_id)
	changed.emit()
	return output


func submit_dub_clip_score(index: int) -> void:
	if not dub or not is_instance_valid(game):
		return
	var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
	if index < 0 or index >= clips.size() or not is_instance_valid(_audio_worker):
		return
	var member: Variant = clips[index]
	if not is_instance_valid(member):
		return
	var player_wav := member.get("member_audio") as AudioStreamWAV
	var clip: OmniClip = member.get("shared_omniclip") as OmniClip
	var reference := clip.clip_audio as AudioStreamWAV if is_instance_valid(clip) else null
	var has_reference := is_instance_valid(reference) and not reference.data.is_empty()
	var envelope := _reference_envelope()
	if not has_reference and not envelope.is_empty():
		reference = Analyzer.wav_from_envelope(envelope)
		has_reference = true
	var total := clips.size()
	SessionScoreStore.begin(_session_key(), total)
	print("[CV+ SESSION] recorded clip=%d has_ref=%s has_player=%s" % [
		index + 1, str(has_reference), str(is_instance_valid(player_wav)),
	])
	if not is_instance_valid(player_wav):
		return

	var key := str(member.get_instance_id())
	var version := int(_score_versions.get(key, 0)) + 1
	_score_versions[key] = version
	var native := _native_score(index)
	var character := ", ".join(clip.dub_characters) if is_instance_valid(clip) and not clip.dub_characters.is_empty() else ""
	var payload := {
		"sk": _session_key(), "key": key, "index": index,
		"character": character, "total": total, "native": native,
	}
	if not has_reference:
		if native > 0.0:
			_store_native_score(payload, native)
		return
	_audio_worker.call("submit_score_task",
		{"key": key, "version": version}, reference, player_wav, Callable(Analyzer, "analyze"),
		Callable(self, "_on_score_complete").bind(payload)
	)


func _store_native_score(payload: Dictionary, native: float) -> void:
	var percent := clampf(native * 20.0, 0.0, 100.0)
	var analysis := {
		"score_percent": percent, "rank": Analyzer.rank_for(percent),
		"timing": 0.0, "pitch": 0.0, "energy": 0.0, "timbre": 0.0, "cleanliness": 0.0,
		"timing_offset_ms": 0.0, "native_score": native, "coach_tips": [],
	}
	SessionScoreStore.begin(str(payload.get("sk", "")), int(payload.get("total", 0)))
	SessionScoreStore.record(str(payload.get("key", "")), int(payload.get("index", 0)),
		str(payload.get("character", "")), analysis)
	print("[CV+ SESSION] scored clip=%d pct=%.1f%% stored=%d/%d" % [
		int(payload.get("index", 0)) + 1, percent, SessionScoreStore.count(),
		int(payload.get("total", 0)),
	])
	score_updated.emit(str(payload.get("key", "")))


## Debounced request: rapid nudges collapse into one background analysis so
## the game never freezes for the ~1s a full 5-pillar pass takes in GDScript.
func rescore(key: String = "") -> Dictionary:
	var target_key := key if not key.is_empty() else (_record_id if not _record_id.is_empty() else clip_id)
	if target_key.is_empty():
		return {}
	var version := int(_score_versions.get(target_key, 0)) + 1
	_score_versions[target_key] = version
	_score_pending[target_key] = version
	_score_wait = SCORE_DEBOUNCE
	return {}


func _process_score(delta: float) -> void:
	if _score_pending.is_empty():
		return
	_score_wait -= delta
	if _score_wait > 0.0:
		return
	var pending := _score_pending.duplicate()
	_score_pending.clear()
	for key in pending:
		_start_score_task(str(key), int(pending[key]))


func _start_score_task(key: String, version: int) -> void:
	if key.is_empty() or not is_instance_valid(game) or not vault.count(key):
		return
	var take := vault.active_take(key)
	var player_wav: AudioStreamWAV = vault.render(key) as AudioStreamWAV
	if not is_instance_valid(player_wav):
		return
	var reference: AudioStreamWAV = take.get("ref_wav") as AudioStreamWAV
	if not is_instance_valid(reference):
		var envelope: PackedByteArray = take.get("ref_envelope", PackedByteArray())
		reference = Analyzer.wav_from_envelope(envelope)
	var payload := {
		"sk": _session_key(), "key": key,
		"index": int(take.get("ref_index", 0)),
		"character": str(take.get("ref_character", "")),
		"total": int(take.get("ref_total", 0)),
		"native": float(take.get("native_score", 0.0)),
		"reference": reference, "player": player_wav,
	}
	_audio_worker.call("submit_score_task",
		{"key": key, "version": version}, reference, player_wav, Callable(Analyzer, "analyze"),
		Callable(self, "_on_score_complete").bind(payload)
	)


func _on_score_complete(request: Variant, analysis_result: Variant, _elapsed_ms: float, payload: Dictionary) -> void:
	if not request is Dictionary or not analysis_result is Dictionary:
		return
	var key := str(request.get("key", ""))
	if int(request.get("version", -1)) != int(_score_versions.get(key, -2)):
		return
	var analysis: Dictionary = analysis_result
	if analysis.is_empty():
		return
	analysis.native_score = float(payload.get("native", 0.0))
	# NEVER discard by current clip_id: advancing to the next clip (or finishing
	# the session) changes it, which was dropping every finished take.
	SessionScoreStore.begin(str(payload.get("sk", "")), int(payload.get("total", 0)))
	SessionScoreStore.record(str(payload.get("key", "")), int(payload.get("index", 0)),
		str(payload.get("character", "")), analysis)
	_last_scored_clip_id = key
	print("[CV+ SESSION] scored clip=%d pct=%.1f%% stored=%d/%d" % [
		int(payload.get("index", 0)) + 1, float(analysis.get("score_percent", 0.0)),
		SessionScoreStore.count(), int(payload.get("total", 0)),
	])
	print("[CV+ SCORE] clip=%s ref_samples=%d player_samples=%d score=%.1f%% rank=%s" % [
		"%d:%s" % [int(payload.get("index", -1)) + 1, key],
		int(analysis.get("ref_samples", 0)), int(analysis.get("player_samples", 0)),
		float(analysis.get("score_percent", 0.0)), str(analysis.get("rank", "D")),
	])
	score_updated.emit(key)
	changed.emit()
	if is_instance_valid(ModInjector):
		ModInjector.call("refresh_results")


func _schedule_take_processing(key: String) -> void:
	if not is_instance_valid(_audio_worker) or not vault.count(key):
		return
	var take := vault.active_take(key)
	if take.is_empty():
		return
	var processed := take.get("processed_wav") as AudioStreamWAV
	if is_instance_valid(processed):
		if key == clip_id:
			_apply(processed)
		rescore(key)
		return
	var raw_wav := take.get("raw_wav") as AudioStreamWAV
	if not is_instance_valid(raw_wav):
		return
	var preset := str(take.get("fx_preset", "Clean"))
	var auto_level := bool(take.get("auto_level", false))
	var safety := bool(take.get("safety_limiter", true))
	var ceiling := float(take.get("safety_ceiling_db", -2.0))
	_fx_request_id += 1
	var request_id := _fx_request_id
	var request_key := "%s:%d" % [key, vault.active_index(key)]
	_fx_request_tokens[request_key] = request_id
	_pending_fx_requests[request_key] = request_id
	var before := float(take.get("actual_preroll_sec", 0.0))
	var latency := float(take.get("latency_ms", 0.0)) * 0.001
	var duration := float(take.get("target_duration_sec", 0.0))
	var sync: Dictionary = take.get("sync", {})
	var fade_ms := maxf(float(take.get("fade_in_ms", 6.0)), 6.0 if auto_level else 0.0)
	var nudge := float(take.get("nudge_ms", 0.0))
	var processing_callable := func(wav: AudioStreamWAV, _worker_preset: String) -> AudioStreamWAV:
		var output: AudioStreamWAV
		if not sync.is_empty():
			var timing := Trimmer.trim_end_anchored(wav,
				int(sync.get("go_usec", 0)), int(sync.get("stop_usec", 0)),
				float(sync.get("wall_preroll_sec", before)),
				float(sync.get("latency_offset_sec", 0.0)),
				float(sync.get("output_latency_sec", 0.0)),
				duration, fade_ms, nudge)
			output = timing.get("wav") as AudioStreamWAV
		else:
			output = Trimmer.trim_preroll(wav, before, latency, duration, fade_ms, nudge, true)
		output = Fx.process(output, preset)
		output = Trimmer.auto_level(output) if auto_level else Trimmer.soft_limit(output)
		return Limiter.limit(output, ceiling, safety)
	# The sentinel avoids the Clean fast path when auto-level or safety limiting
	# still needs to run; the bound callable applies the actual configured FX.
	var worker_preset := preset if preset != "Clean" else "CV+ processing"
	_audio_worker.call("submit_fx_task",
		{
			"id": request_id, "key": key, "index": vault.active_index(key),
			"clip_index": int(take.get("ref_index", _clip_index())),
			"request_key": request_key, "preset": preset,
		},
		raw_wav, worker_preset, processing_callable, Callable(self, "_on_fx_complete")
	)


func _on_fx_complete(request: Variant, output: Variant, _elapsed_ms: float) -> void:
	if not request is Dictionary or not output is AudioStreamWAV:
		return
	var request_key := str(request.get("request_key", ""))
	if int(request.get("id", -1)) != int(_fx_request_tokens.get(request_key, -2)):
		return
	_pending_fx_requests.erase(request_key)
	var key := str(request.get("key", ""))
	var index := int(request.get("index", -1))
	if vault.active_index(key) != index:
		return
	var wav := output as AudioStreamWAV
	vault.set_processed(key, wav)
	var take := vault.active_take(key)
	if bool(take.get("needs_dead_mic_check", false)):
		take.erase("needs_dead_mic_check")
		var peak_db := float(request.get("peak_db", -80.0))
		if peak_db < ModConfig.dead_mic_threshold_db and is_instance_valid(ModInjector.pre_roll):
			ModInjector.pre_roll.dead_mic_detected.emit(peak_db)
	var clip_index := int(request.get("clip_index", -1))
	if dub:
		if not _commit_dub_processed_audio(clip_index, wav):
			push_error("CV+ FX: processed Dub audio could not be committed for clip %d" % (clip_index + 1))
			return
	else:
		if key == clip_id:
			_apply(wav)
	print("[CV+ FX] committed preset=%s clip=%d changed_bytes=%d" % [
		str(request.get("preset", "Clean")), clip_index + 1,
		int(request.get("changed_bytes", 0)),
	])
	rescore(key)
	changed.emit()


func has_pending_dub_processing() -> bool:
	return not _pending_fx_requests.is_empty()


func _commit_dub_processed_audio(index: int, wav: AudioStreamWAV) -> bool:
	if not is_instance_valid(game) or not is_instance_valid(wav):
		return false
	var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
	if index < 0 or index >= clips.size() or not is_instance_valid(clips[index]):
		return false
	clips[index].member_audio = wav
	var clip: OmniClip = clips[index].shared_omniclip as OmniClip
	var resource: Variant = game.get("resource")
	if is_instance_valid(clip) and is_instance_valid(resource) and resource.has_method("get_temp_preserve_path"):
		var preserve_path := str(resource.call("get_temp_preserve_path")).path_join(
			"preserved_%s.wav" % clip.file_name_agnostic)
		var directory := preserve_path.get_base_dir()
		WorkerThreadPool.add_task(func() -> void:
			if not DirAccess.dir_exists_absolute(directory):
				var mkdir_error := DirAccess.make_dir_recursive_absolute(directory)
				if mkdir_error != OK:
					push_error("CV+: failed to create Dub preserve directory (%s)" % mkdir_error)
					return
			var save_error := wav.save_to_wav(preserve_path)
			if save_error != OK:
				push_error("CV+: failed to persist processed Dub audio (%s)" % save_error)
		)
	if int(game.get("clip_index")) == index:
		MicrophoneService.cv_plus_trimmed_recording = wav
		ModInjector.pre_roll.last_recording = wav
		var manager := game.get("audio_interface_manager") as Node
		if is_instance_valid(manager):
			var playback := manager.get("audio_player_pecho") as AudioStreamPlayer
			if is_instance_valid(playback):
				playback.stream = wav
	return true


func last_score() -> Dictionary:
	var active := SessionScoreStore.get_result(clip_id)
	return active if not active.is_empty() else SessionScoreStore.get_result(_last_scored_clip_id)


func score_for_clip(key: String) -> Dictionary:
	return SessionScoreStore.get_result(key)


func _reference_wav() -> AudioStreamWAV:
	if not is_instance_valid(game):
		return null
	var stream := _reference_stream()
	if stream is AudioStreamWAV:
		var wav := stream as AudioStreamWAV
		if not wav.data.is_empty() and wav.format in [AudioStreamWAV.FORMAT_16_BITS, AudioStreamWAV.FORMAT_8_BITS]:
			return wav
	return null


func _reference_stream() -> AudioStream:
	if dub:
		var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
		var idx := int(game.get("clip_index"))
		if idx >= 0 and idx < clips.size() and is_instance_valid(clips[idx]):
			var clip: OmniClip = clips[idx].shared_omniclip if clips[idx].get("shared_omniclip") is OmniClip else null
			if is_instance_valid(clip) and is_instance_valid(clip.clip_audio):
				return clip.clip_audio
		var manager := game.get("audio_interface_manager") as Node
		if is_instance_valid(manager):
			var player := manager.get("audio_player_vclip") as AudioStreamPlayer
			if is_instance_valid(player) and is_instance_valid(player.stream):
				return player.stream
	elif game is MatchMasterBase:
		var rounds: Array = game.statsteen.get("vamba", [])
		var idx := int(game.dynasteen.get("round", 0))
		if idx >= 0 and idx < rounds.size() and rounds[idx] is OmniClip:
			return (rounds[idx] as OmniClip).clip_audio
	elif is_instance_valid(_match_wave):
		var player := _match_wave.get("vclip_stream") as AudioStreamPlayer
		if is_instance_valid(player) and is_instance_valid(player.stream):
			return player.stream
	return null


func _reference_envelope() -> PackedByteArray:
	if not is_instance_valid(game):
		return PackedByteArray()
	if dub:
		var manager := game.get("audio_interface_manager") as Node
		if is_instance_valid(manager):
			var aggregate := manager.get("spectrum_aggregate_vclip") as SpectrumAggregateFinite
			if is_instance_valid(aggregate) and not aggregate.samples_magnitude_maximum.is_empty():
				return aggregate.samples_magnitude_maximum.duplicate()
		# Compressed streams do not expose PCM. Prefer the game's captured
		# reference waveform; it is sampled from the actual clip playback.
		var drawer := game.find_child("WaveformDrawerVclip", true, false)
		if is_instance_valid(drawer) and drawer.has_method("get_vclip_data"):
			var envelope := _extract_reference_envelope(drawer.call("get_vclip_data"))
			if not envelope.is_empty():
				return envelope
	if is_instance_valid(_match_wave) and _match_wave.has_method("get_vclip_data"):
		var envelope := _extract_reference_envelope(_match_wave.call("get_vclip_data"))
		if not envelope.is_empty():
			return envelope
	var waveform := game.find_child("WaveformPlayControl", true, false)
	if is_instance_valid(waveform) and waveform.has_method("get_vclip_data"):
		var envelope := _extract_reference_envelope(waveform.call("get_vclip_data"))
		if not envelope.is_empty():
			return envelope
	return PackedByteArray()


func _extract_reference_envelope(source: Variant) -> PackedByteArray:
	if not source is Dictionary:
		return PackedByteArray()
	var data: Dictionary = source
	for field in ["max", "envelope", "samples_magnitude_maximum"]:
		var value: Variant = data.get(field, null)
		if value is PackedByteArray and not value.is_empty():
			return value.duplicate()
		if value is PackedFloat32Array and not value.is_empty():
			var envelope := PackedByteArray()
			envelope.resize(value.size())
			for i in value.size():
				var sample := float(value[i])
				envelope[i] = clampi(roundi(sample * 255.0 if sample <= 1.0 else sample), 0, 255)
			return envelope
	return PackedByteArray()


func _session_key() -> String:
	return ("dub:%d" if dub else "match:%d") % game.get_instance_id()


func _total_clips() -> int:
	if not is_instance_valid(game):
		return 0
	if dub:
		var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
		return clips.size()
	return int(game.statsteen.get("total_rounds", 0))


func _clip_index() -> int:
	if not is_instance_valid(game):
		return 0
	return int(game.get("clip_index")) if dub else int(game.dynasteen.get("round", 0))


## Native per-clip score (0..5) generated by the base game's own analyzer.
func _native_score(index: int) -> float:
	if not is_instance_valid(game) or index < 0:
		return 0.0
	if dub:
		var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
		if index < clips.size() and is_instance_valid(clips[index]):
			return clampf(float(clips[index].score), 0.0, 6.0)
	elif game is MatchMasterBase and index < game.conte_slots.size():
		var scores: Array = game.conte_slots[index].round_scores
		if not scores.is_empty():
			return clampf(float(scores[-1]), 0.0, 6.0)
	return 0.0


func _clip_character() -> String:
	var clip: OmniClip = null
	if not is_instance_valid(game):
		return ""
	if dub:
		var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
		var idx := _clip_index()
		if idx >= 0 and idx < clips.size() and is_instance_valid(clips[idx]):
			clip = clips[idx].shared_omniclip if clips[idx].get("shared_omniclip") is OmniClip else null
	return ", ".join(clip.dub_characters) if is_instance_valid(clip) and not clip.dub_characters.is_empty() else ""


func dry_peak_db() -> float:
	var take := vault.active_take(_record_id)
	if take.is_empty():
		return -80.0
	if not take.has("peak_db"):
		take.peak_db = Trimmer.measure_peak_db(take.raw_wav as AudioStreamWAV)
	return float(take.get("peak_db", -80.0))


func _restore_cancelled() -> void:
	if can_commit() and vault.count(clip_id) > 0:
		var output := vault.render(clip_id)
		_apply(output)
		_schedule_take_processing(clip_id)
	else:
		rescore(clip_id)
	changed.emit()


func _sync_config() -> void:
	var fx_changed := _last_fx != ModConfig.fx_preset
	var level_changed := _last_level != ModConfig.auto_level_enabled
	_last_fx = ModConfig.fx_preset
	_last_level = ModConfig.auto_level_enabled
	if not fx_changed and not (ModConfig.enabled and level_changed):
		return
	if vault.count(clip_id) and ModInjector.pre_roll.state == PreRollController.State.IDLE:
		var take := vault.active_take(clip_id)
		if fx_changed:
			take["fx_preset"] = _last_fx
		if level_changed and ModConfig.enabled:
			take["auto_level"] = _last_level
		take.erase("processed_wav")
		if level_changed and ModConfig.enabled:
			take.erase("peak_db")
		var output := vault.render(clip_id)
		_apply(output)
		_schedule_take_processing(clip_id)
		changed.emit()
		return
	rescore()
	changed.emit()


func choose_take(index: int) -> void:
	if not can_edit() or index < 0 or index >= vault.count(clip_id):
		return
	var output := vault.select_take(clip_id, index)
	_apply(output)
	_schedule_take_processing(clip_id)
	changed.emit()


func choose_fx(preset: String) -> void:
	# An older take may have a different effect than the next-take default.
	if preset == ModConfig.fx_preset and can_edit() and vault.count(clip_id):
		var output := vault.set_fx(clip_id, preset)
		_apply(output)
		_schedule_take_processing(clip_id)
		changed.emit()
	elif preset != ModConfig.fx_preset:
		ModConfig.fx_preset = preset
		ModConfig.save_config()


func nudge(ms: float) -> void:
	if can_edit() and vault.count(clip_id):
		var output := vault.set_nudge(clip_id, ms)
		_apply(output)
		_schedule_take_processing(clip_id)
		changed.emit()


func _apply(output: AudioStreamWAV, initial := false) -> void:
	if not is_instance_valid(output) or clip_id != _clip_key():
		return
	stop_preview()
	var take := vault.active_take(clip_id)
	if is_instance_valid(ModInjector) and is_instance_valid(ModInjector.pre_roll):
		ModInjector.pre_roll.last_recording = output
	if dub:
		var manager: AudioInterfaceManagerBufferless = game.audio_interface_manager
		MicrophoneService.cv_plus_trimmed_recording = output
		game.performance_array[game.clip_index].member_audio = output
		manager.audio_player_pecho.stream = output
		var data: Array = take.spectrum
		var agg := manager.spectrum_aggregate_plmic
		agg.samples_magnitude_average = data[0].duplicate()
		agg.samples_magnitude_maximum = data[1].duplicate()
		agg.samples_pitch = data[2].duplicate()
		agg.data_updated.emit()
		_update_dub_progress()
	else:
		if not initial and Profile.mic_crust_sample_rate_on:
			output = GMCrust.reduce_recording_sample_rate(output)
		_match_wave.pecho = output
		_match_wave.waveform_core.plmic_drawer.receive_plmic_data(take.spectrum.duplicate(true))
		if game is MatchMasterBase:
			var index := int(game.dynasteen.on_contestant)
			if index >= 0 and index < game.conte_slots.size():
				var contestant: ContestantResource = game.conte_slots[index]
				contestant.stream_player.stream = output
				contestant.round_plmic_data = take.spectrum.duplicate(true)


func _pack_id(path: String) -> String:
	var key := path.replace("\\", "/").trim_prefix(ProjectSettings.globalize_path(FileManager.MODPACKS_VOICE))
	key = key.trim_prefix(FileManager.MODPACKS_VOICE).trim_prefix("packs_voice/")
	return key.trim_suffix("/") + "/" if not key.is_empty() else ""


func _update_dub_progress() -> void:
	if not game.resource or not game.resource.pack_info:
		return
	var total: int = game.performance_array.size()
	if total == 0:
		return
	var count: int = mini(total, game.clip_index + int(vault.count(clip_id) > 0))
	var stamp := count * 2 + int(game.performing_finished)
	if stamp == _last_progress:
		return
	var pack := _pack_id(game.resource.pack_info.path_from_pack)
	ModConfig.update_progress(pack, _last_progress < 0, count, total, game.performing_finished)
	_last_progress = stamp


func _update_scores() -> void:
	# The native judges write scores on the 0..5 scale after playback.
	# Aggregate only rounds from the same pack and contestant, including shuffle.
	var rounds: Array = game.statsteen.vamba
	for contestant: ContestantResource in game.conte_slots:
		var scores = contestant.round_scores
		var n := mini(scores.size(), rounds.size())
		if n == 0 or _scores_seen.get(contestant, []) == [n, scores[n-1]]:
			continue
		_scores_seen[contestant] = [n, scores[n-1]]
		var sums := {}
		var totals := {}
		for i in rounds.size():
			var clip: OmniClip = rounds[i]
			var key := _pack_id(clip.self_global_path.get_base_dir())
			if key.is_empty():
				continue
			totals[key] = int(totals.get(key, 0)) + 1
			if i < n:
				sums[key] = float(sums.get(key, 0.0)) + float(scores[i])
		for key in sums:
			# Publish a best only after the final scheduled round for this pack.
			var complete := true
			for i in range(n, rounds.size()):
				if _pack_id(rounds[i].self_global_path.get_base_dir()) == key:
					complete = false
					break
			var score: float = 20.0 * float(sums[key]) / float(totals[key]) if complete else -1.0
			ModConfig.update_progress(key, not _played.has(key), 0, 0, false, score)
			_played[key] = true


func previewing() -> bool:
	return _preview.playing or _context_time >= 0.0


func stop_preview() -> void:
	_compare_next = null
	_preview.stop()
	_preview.stream = null
	for player in _context_players:
		player.stop()
		player.queue_free()
	_context_players.clear()
	_context_cues.clear()
	if _context_time >= 0.0 and is_instance_valid(game) and is_instance_valid(game.vclip_displayer) and clip_id == _clip_key():
		game.vclip_displayer.texture = _previous_image
	_previous_image = null
	_context_time = -1.0


func play_take(compare := false) -> void:
	if previewing():
		stop_preview()
		return
	if not dub or not can_edit() or not vault.count(clip_id):
		return
	var member: OmniClipMemberInstance = game.performance_array[game.clip_index]
	_compare_next = member.member_audio if compare else null
	_preview.bus = &"Vclip" if compare else &"Pecho"
	_preview.stream = member.shared_omniclip.clip_audio if compare else member.member_audio
	_preview.play()


func _next_preview() -> void:
	if _compare_next:
		_preview.bus = &"Pecho"
		_preview.stream = _compare_next
		_compare_next = null
		_preview.play()


func context_available() -> bool:
	if not dub or clip_id.is_empty():
		return false
	var clip: OmniClip = game.performance_array[game.clip_index].shared_omniclip
	return not clip.dub_timestamps.is_empty() and clip.dub_timestamps[0] >= 0.5


func play_context() -> void:
	if previewing():
		stop_preview()
		return
	if not can_edit() or not context_available():
		return
	var current: OmniClip = game.performance_array[game.clip_index].shared_omniclip
	_context_end = current.dub_timestamps[0]
	_context_time = maxf(0.0, _context_end - 2.0)
	_previous_image = game.vclip_displayer.texture
	if game.resource.backing_track:
		_play_context_stream(game.resource.backing_track, _context_time)
	# Reconstruct the lead-in using the pack's indexed audio and stills.
	# The native Ogg movie player does not guarantee frame-accurate seeking.
	for clip: OmniClip in game.resource.omni_clip_array.data:
		if not clip.clip_audio:
			continue
		for stamp in clip.dub_timestamps:
			if stamp < _context_end and stamp + clip.clip_audio.get_length() > _context_time:
				_context_cues.append({"clip": clip, "at": stamp})
	_step_context(0.0)


func _step_context(delta: float) -> void:
	_context_time += delta
	if _context_time >= _context_end:
		stop_preview()
		return
	for cue in _context_cues.duplicate():
		if cue.at <= _context_time:
			_play_context_stream(cue.clip.clip_audio, _context_time - cue.at)
			if cue.clip.clip_texture:
				game.vclip_displayer.texture = cue.clip.clip_texture
			_context_cues.erase(cue)


func _play_context_stream(stream: AudioStream, offset: float) -> void:
	if offset >= stream.get_length():
		return
	var player := AudioStreamPlayer.new()
	player.stream = stream
	player.bus = &"Vclip"
	add_child(player)
	_context_players.append(player)
	player.play(maxf(0.0, offset))
