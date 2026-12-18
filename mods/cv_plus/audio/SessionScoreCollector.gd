class_name SessionScoreCollector
extends RefCounted

## Gathers a per-clip breakdown for both gameplay modes and feeds the results UI.
## SessionScoreStore is the source of truth: every finished take / take switch /
## nudge writes there, so results work even mid-session and after UI rebuilds.

const Analyzer := preload("res://mods/cv_plus/audio/VoiceScoreAnalyzer.gd")


static func collect(game: Node, mode: String) -> Dictionary:
	var results: Array[Dictionary] = []
	var title := "Voice Pack"
	var pack_id := ""
	var total := 0
	var done := 0
	var completed := false

	if is_instance_valid(game):
		var meta := _game_meta(game, mode)
		title = str(meta.get("title", title))
		pack_id = str(meta.get("pack_id", ""))
		total = int(meta.get("total", 0))
		completed = bool(meta.get("completed", false))

	# Dub results are merged by clip index with the base game's final native
	# scores so async CV+ analysis can never hide recorded clips or the total.
	var stored := SessionScoreStore.all()
	if is_instance_valid(game) and mode == "dub":
		var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
		var stored_by_index: Dictionary = {}
		for entry in stored:
			stored_by_index[int(entry.get("clip_index", entry.get("index", -1)))] = entry
		for i in clips.size():
			var member = clips[i]
			if not is_instance_valid(member):
				continue
			var omniclip: OmniClip = member.get("shared_omniclip") as OmniClip
			var player_wav := member.get("member_audio") as AudioStreamWAV
			var native := clampf(float(member.get("score")), 0.0, 5.0)
			var entry: Dictionary
			if stored_by_index.has(i):
				entry = (stored_by_index[i] as Dictionary).duplicate(true)
				entry["native_score"] = native
			else:
				entry = _score_one(i, player_wav, native, _character(omniclip))
			if is_instance_valid(player_wav) or native > 0.0:
				results.append(entry)
				done += 1
		total = maxi(total, int(game.get("total_clips")))
		total = maxi(total, clips.size())
		total = maxi(total, SessionScoreStore.total_clips)
		return _bundle(results, title, mode, pack_id, total, done, completed)

	# Live scored takes remain the source of truth in Voice Match mode.
	if not stored.is_empty():
		results = stored
		done = results.size()
		total = maxi(total, SessionScoreStore.total_clips)
		return _bundle(results, title, mode, pack_id, total, done, completed)

	if not is_instance_valid(game):
		return _bundle(results, title, mode, pack_id, total, done, completed)

	var rounds: Array = game.get("statsteen").vamba if game.get("statsteen") is Dictionary else []
	var contestants: Array = game.get("conte_slots") if game.get("conte_slots") is Array else []
	var first = contestants[0] if not contestants.is_empty() else null
	for i in rounds.size():
		var clip: OmniClip = rounds[i] if rounds[i] is OmniClip else null
		var player_wav: AudioStreamWAV = first.stream_player.stream as AudioStreamWAV if is_instance_valid(first) and is_instance_valid(first.stream_player) else null
		var native := 0.0
		var scores: Array = first.round_scores if is_instance_valid(first) and first.get("round_scores") is Array else []
		if i < scores.size():
			native = clampf(float(scores[i]), 0.0, 6.0)
		results.append(_score_one(i, player_wav, native, _character(clip)))
		if is_instance_valid(player_wav):
			done += 1

	return _bundle(results, title, mode, pack_id, total, done, completed)


static func _game_meta(game: Node, mode: String) -> Dictionary:
	var title := "Voice Pack"
	var pack_id := ""
	var total := 0
	var completed := false
	if is_instance_valid(game.resource) and is_instance_valid(game.resource.pack_info):
		title = str(game.resource.pack_info.display_name)
		if mode == "dub":
			pack_id = _pack_id(str(game.resource.pack_info.path_from_pack))
	if mode == "dub":
		var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
		total = clips.size()
		completed = bool(game.get("performing_finished"))
	else:
		var rounds: Array = game.get("statsteen").vamba if game.get("statsteen") is Dictionary else []
		total = rounds.size()
		if total > 0 and rounds[0] is OmniClip:
			pack_id = _pack_id((rounds[0] as OmniClip).self_global_path.get_base_dir())
		completed = total > 0
	return {"title": title, "pack_id": pack_id, "total": total, "completed": completed}


static func _score_one(index: int, player_wav: AudioStreamWAV, native: float, character: String) -> Dictionary:
	var entry := {
		"index": index,
		"character": character,
		"score_percent": clampf(native * 20.0, 0.0, 100.0),
		"rank": Analyzer.rank_for(clampf(native * 20.0, 0.0, 100.0)),
		"timing": 0.0, "pitch": 0.0, "energy": 0.0, "timbre": 0.0, "cleanliness": 0.0,
		"timing_offset_ms": 0.0,
		"coach_tips": [] as Array[String],
		"native_score": native,
		"advanced": false,
	}
	if ModConfig.use_advanced_scoring and is_instance_valid(player_wav):
		entry.coach_tips = ["Detailed 5-pillar scoring is available once the take finishes processing."]
	return entry


static func _pack_id(path: String) -> String:
	var key := path.replace("\\", "/").trim_prefix(ProjectSettings.globalize_path(FileManager.MODPACKS_VOICE))
	key = key.trim_prefix(FileManager.MODPACKS_VOICE).trim_prefix("packs_voice/")
	return key.trim_suffix("/") + "/" if not key.is_empty() else ""


static func _character(clip: OmniClip) -> String:
	if not is_instance_valid(clip) or clip.dub_characters.is_empty():
		return ""
	return ", ".join(clip.dub_characters)


static func _bundle(results: Array[Dictionary], title: String, mode: String, pack_id: String,
		total: int, done: int, completed: bool) -> Dictionary:
	var sum := 0.0
	for entry in results:
		sum += float(entry.get("score_percent", 0.0))
	var overall := clampf(sum / float(maxi(1, results.size())), 0.0, 100.0) if not results.is_empty() else 0.0
	var rank := Analyzer.rank_for(overall)
	var old := ModConfig.get_pack_stats(pack_id) if not pack_id.is_empty() else {}
	var new_best := not old.is_empty() and overall > float(old.get("best_score", -1.0)) + 0.05
	if not pack_id.is_empty():
		ModConfig.update_progress(pack_id, false, done, total, completed, overall, rank)
	return {
		"results": results,
		"title": title,
		"mode": "Voice Match" if mode == "match" else "Dub",
		"advanced": ModConfig.use_advanced_scoring,
		"new_best": new_best,
		"can_retake": mode == "dub",
		"overall": overall,
		"rank": rank,
		"pack_id": pack_id,
		"total": total,
		"done": done,
	}
