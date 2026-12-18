class_name SessionResultsController
extends Node

## Owns the session scoreboard lifecycle. Bound to a gameplay root by ModInjector.

const MODAL_SCENE := preload("res://mods/cv_plus/ui_gameplay_hud/SessionResultsModal.tscn")
const Collector := preload("res://mods/cv_plus/audio/SessionScoreCollector.gd")

var game: Node
var mode: String = "dub"
var _modal: Node


func bind(gameplay_root: Node, gameplay_mode: String) -> void:
	game = gameplay_root
	mode = gameplay_mode
	if not is_instance_valid(game):
		return
	if game.has_signal("cv_plus_session_finished") and not game.cv_plus_session_finished.is_connected(_on_session_finished):
		game.cv_plus_session_finished.connect(_on_session_finished)


func unbind() -> void:
	if is_instance_valid(game) and game.has_signal("cv_plus_session_finished") and game.cv_plus_session_finished.is_connected(_on_session_finished):
		game.cv_plus_session_finished.disconnect(_on_session_finished)
	game = null
	close()


func is_open() -> bool:
	return is_instance_valid(_modal) and _modal.is_inside_tree()


func open() -> void:
	if is_open():
		return
	if not is_instance_valid(game):
		return
	var bundle := _collect_bundle()
	var modal := MODAL_SCENE.instantiate()
	if not is_instance_valid(modal):
		return
	add_child(modal)
	_modal = modal
	if not modal.watch_requested.is_connected(_watch):
		modal.watch_requested.connect(_watch)
	if not modal.save_requested.is_connected(_save):
		modal.save_requested.connect(_save)
	if not modal.jump_to_clip.is_connected(_jump_to_clip):
		modal.jump_to_clip.connect(_jump_to_clip)
	if not modal.retake_requested.is_connected(_retake):
		modal.retake_requested.connect(_retake)
	modal.setup(bundle.get("results", []), bundle.get("title", "Voice Pack"),
		bundle.get("mode", "Dub"), bool(bundle.get("advanced", true)),
		bool(bundle.get("new_best", false)), bool(bundle.get("can_retake", false)),
		int(bundle.get("total", 0)))
	print("[CV+ MODAL] open stored=%d total=%d overall=%.1f%%" % [
		SessionScoreStore.count(), int(bundle.get("total", 0)), float(bundle.get("overall", 0.0)),
	])


func refresh() -> void:
	if not is_open() or not is_instance_valid(game):
		return
	var bundle := _collect_bundle()
	_modal.call("setup", bundle.get("results", []), bundle.get("title", "Voice Pack"),
		bundle.get("mode", "Dub"), bool(bundle.get("advanced", true)),
		bool(bundle.get("new_best", false)), bool(bundle.get("can_retake", false)),
		int(bundle.get("total", 0)))


func _collect_bundle() -> Dictionary:
	var bundle: Dictionary = Collector.collect(game, mode)
	if mode == "dub" and is_instance_valid(game):
		var total := int(game.get("total_clips"))
		if total <= 0:
			var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
			total = clips.size()
		bundle["total"] = maxi(int(bundle.get("total", 0)), total)
	return bundle


func close() -> void:
	if is_instance_valid(_modal):
		_modal.queue_free()
	_modal = null


func _on_session_finished() -> void:
	call_deferred("open")


func _watch() -> void:
	if is_instance_valid(game) and game.has_method("watch"):
		game.call("watch")


func _save() -> void:
	if is_instance_valid(game) and game.has_method("_save_dub"):
		game.call("_save_dub")


func _retake() -> void:
	if is_instance_valid(game) and is_instance_valid(MicrophoneService) and MicrophoneService.state == MicrophoneService.STATE.OFF:
		MicrophoneService.warmup()


func _jump_to_clip(index: int) -> void:
	if mode != "dub" or not is_instance_valid(game):
		return
	var clips: Array = game.get("performance_array") if game.get("performance_array") is Array else []
	if clips.is_empty():
		return
	game.performing_finished = false
	game.clip_index = clampi(index, 0, clips.size() - 1)
	if is_instance_valid(game.lbl_caption):
		game.lbl_caption.show()
	if is_instance_valid(game.vclip_displayer):
		game.vclip_displayer.show()
	if is_instance_valid(game.waveform_container):
		game.waveform_container.show()
	if game.has_method("prep_and_engage_omniclip"):
		game.call("prep_and_engage_omniclip", game.clip_index, true)
	_retake()


func _exit_tree() -> void:
	unbind()
