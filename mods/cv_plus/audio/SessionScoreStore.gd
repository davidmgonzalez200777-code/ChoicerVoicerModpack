class_name SessionScoreStore
extends RefCounted

## Session-scoped scored-clip registry. Every finished take / take switch /
## nudge writes here, so the results modal never depends on transient UI state.

static var session_key: String = ""
static var total_clips: int = 0
static var _scores: Dictionary = {}
static var _order: Array[String] = []


static func begin(key: String, total: int) -> void:
	if key.is_empty():
		return
	if key != session_key:
		clear()
		session_key = key
	total_clips = maxi(total_clips, total)


static func clear() -> void:
	_scores.clear()
	_order.clear()
	total_clips = 0
	session_key = ""


static func record(clip_key: String, index: int, character: String, analysis: Dictionary) -> void:
	if clip_key.is_empty() or analysis.is_empty():
		return
	var entry := analysis.duplicate(true)
	entry["index"] = index
	entry["clip_index"] = index
	entry["clip_id"] = clip_key
	entry["character"] = character
	entry["subscores"] = {
		"timing": float(entry.get("timing", 0.0)),
		"pitch": float(entry.get("pitch", 0.0)),
		"energy": float(entry.get("energy", 0.0)),
		"timbre": float(entry.get("timbre", 0.0)),
		"cleanliness": float(entry.get("cleanliness", 0.0)),
	}
	if not _order.has(clip_key):
		_order.append(clip_key)
	_scores[clip_key] = entry


static func set_score(clip_key: String, field: String, value: Variant) -> void:
	if _scores.has(clip_key):
		_scores[clip_key][field] = value


static func get_result(clip_key: String) -> Dictionary:
	return (_scores.get(clip_key, {}) as Dictionary).duplicate(true)


static func all() -> Array[Dictionary]:
	_order.sort_custom(func(a: String, b: String) -> bool:
		return int((_scores[a] as Dictionary).get("index", 0)) < int((_scores[b] as Dictionary).get("index", 0))
	)
	var output: Array[Dictionary] = []
	for key in _order:
		if _scores.has(key):
			output.append((_scores[key] as Dictionary).duplicate(true))
	return output


static func count() -> int:
	return _scores.size()
