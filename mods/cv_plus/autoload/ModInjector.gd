extends Node

const SCROLLER_SCENE := preload("res://mods/cv_plus/ui_pack_scroller/AeroPackScroller.tscn")
const HUD_SCENE := preload("res://mods/cv_plus/ui_gameplay_hud/RecordingHUD.tscn")
const SETTINGS_SCENE := preload("res://mods/cv_plus/ui_gameplay_hud/ModSettingsModal.tscn")
const RESULTS_SCENE := preload("res://mods/cv_plus/ui_gameplay_hud/SessionResultsModal.tscn")
const RESULTS_CONTROLLER := preload("res://mods/cv_plus/ui_gameplay_hud/SessionResultsController.gd")
const PACK_DROP := preload("res://mods/cv_plus/packs/PackDrop.gd")
const AUDIO_WORKER := preload("res://mods/cv_plus/audio/AsyncAudioWorker.gd")

const ASSIST_BADGE_POS := Vector2(12, 8)
const ASSIST_BADGE_SIZE := Vector2(128, 32)
const AERO_SIDEBAR_WIDTH := 416.0
const RIGHT_PANEL_MAX_MIN_WIDTH := 640.0
const RIGHT_TEXT_MAX_MIN_WIDTH := 460.0

var pre_roll: PreRollController
var audio_worker: Node
var slow_mo_enabled: bool = false

var _active_scroller: Control = null
var _active_scroller_tree: VoicePackTree = null
var _active_hud: Node = null
var _active_gameplay_root: Node = null
var _settings_modal: Node = null
var _badge_layer: CanvasLayer = null
var _badge_btn: Button = null
var _results_controller: Node = null
var _active_drop: Node = null
var _diag_mic_held: bool = false
var _voice_bus_compressor: AudioEffectCompressor = null
var _voice_bus_limiter: AudioEffectLimiter = null

var _pitch_shift_effect: AudioEffectPitchShift = null
var _scan_queued: bool = false
## One pointer comparison every 0.1s; no recursive scans on node_added.
var _scene_poll_accum: float = 0.0
var _last_scene: Node = null


func _ready() -> void:
	audio_worker = AUDIO_WORKER.new()
	audio_worker.name = "AsyncAudioWorker"
	add_child(audio_worker)

	pre_roll = PreRollController.new()
	pre_roll.name = "PreRollController"
	add_child(pre_roll)

	if not ModConfig.config_changed.is_connected(_on_config_changed):
		ModConfig.config_changed.connect(_on_config_changed)
	if not ModConfig.theme_changed.is_connected(_apply_hud_layout):
		ModConfig.theme_changed.connect(_apply_hud_layout)

	_create_proof_badge()
	_ensure_voice_bus_limiter()

	# NO node_added/node_removed listeners: scene loads emit 1000+ signals.
	# A single cheap current_scene pointer poll replaces them (see _process).
	set_process(true)
	call_deferred("_scan_current_scene")
	print("CV+ Loaded: ModConfig and ModInjector active")
	print_mic_diagnostics()


## Startup / one-click console verification of the real live input path.
func print_mic_diagnostics() -> void:
	var devices: PackedStringArray = AudioServer.get_input_device_list()
	var current := str(AudioServer.input_device)
	print("CV+ MIC | audio input enabled: %s" % str(ProjectSettings.get_setting("audio/driver/enable_input", false)))
	print("CV+ MIC | active device: %s" % current)
	print("CV+ MIC | available devices (%d): %s" % [devices.size(), ", ".join(devices)])
	if not _diag_mic_held:
		_diag_mic_held = LiveMicCapture.start()
	var initial := LiveMicCapture.sample()
	print("CV+ MIC | live level (startup): peak %+.1f dB / rms %+.1f dB (source: %s)" % [
		float(initial.get("peak_db", -80.0)), float(initial.get("db", -80.0)), str(initial.get("source", "none")),
	])
	if not is_instance_valid(get_tree()):
		return
	await get_tree().create_timer(0.35).timeout
	var reading := LiveMicCapture.sample()
	print("CV+ MIC | live level (warmed): peak %+.1f dB / rms %+.1f dB (source: %s)" % [
		float(reading.get("peak_db", -80.0)), float(reading.get("db", -80.0)), str(reading.get("source", "none")),
	])


func mic_level_reading() -> Dictionary:
	return LiveMicCapture.sample()


func _exit_tree() -> void:
	if is_instance_valid(pre_roll) and pre_roll.state != PreRollController.State.IDLE:
		pre_roll.cancel()
	slow_mo_enabled = false
	sync_slow_mo_bus(false)
	_remove_pitch_shift_effect()
	_remove_voice_bus_limiter()
	if _diag_mic_held:
		LiveMicCapture.stop()
		_diag_mic_held = false
	if is_instance_valid(_results_controller):
		_results_controller.call("unbind")

	if ModConfig.config_changed.is_connected(_on_config_changed):
		ModConfig.config_changed.disconnect(_on_config_changed)
	if ModConfig.theme_changed.is_connected(_apply_hud_layout):
		ModConfig.theme_changed.disconnect(_apply_hud_layout)



func _process(delta: float) -> void:
	_scene_poll_accum += delta
	if _scene_poll_accum < 0.1:
		return
	_scene_poll_accum = 0.0
	var tree := get_tree()
	if not is_instance_valid(tree):
		return
	var current := tree.current_scene
	if current == _last_scene:
		return
	_last_scene = current
	_queue_scan_now()


func _on_tree_changed(_node: Node = null) -> void:
	_queue_scan_now()


func _on_config_changed() -> void:
	refresh_hud_settings()
	_apply_hud_layout()
	_ensure_voice_bus_limiter()
	_queue_scan_now()


## Keeps the top-left CV+ pill out of a 220px facecam safe zone and lets the
## HUD apply its own collapsed / shifted layout without a restart.
func _apply_hud_layout() -> void:
	if is_instance_valid(_badge_btn):
		var pos := ASSIST_BADGE_POS
		if ModConfig.hud_layout_preset == "Facecam Top-Left Safe":
			pos = Vector2(ASSIST_BADGE_POS.x, ModConfig.FACE_CAM_SAFE_HEIGHT + 12.0)
		_badge_btn.position = pos
		_badge_btn.size = ASSIST_BADGE_SIZE
	if is_instance_valid(_active_hud) and _active_hud.has_method("apply_layout"):
		_active_hud.call("apply_layout")
	_shift_menu_hints(get_tree().root if is_instance_valid(get_tree()) else null)


func _queue_scan_now() -> void:
	if not _scan_queued:
		_scan_queued = true
		call_deferred("_scan_current_scene")


func attach_to_scene(gameplay_root: Node, mode: String) -> void:
	if not is_instance_valid(gameplay_root) or not gameplay_root.is_inside_tree():
		return
	_attach_recording_hud(gameplay_root, mode)


func begin_dub_session(gameplay_root: Node) -> void:
	if not is_instance_valid(gameplay_root):
		return
	var clips: Array = gameplay_root.get("performance_array") if gameplay_root.get("performance_array") is Array else []
	SessionScoreStore.begin("dub:%d" % gameplay_root.get_instance_id(), clips.size())
	print("[CV+ SESSION] started total_clips=%d" % clips.size())


func submit_dub_clip_score(gameplay_root: Node, clip_index: int) -> void:
	if not is_instance_valid(gameplay_root) or gameplay_root != _active_gameplay_root:
		return
	if not is_instance_valid(_active_hud):
		return
	var studio := _active_hud.get_node_or_null("StudioSession")
	if is_instance_valid(studio) and studio.has_method("submit_dub_clip_score"):
		studio.call("submit_dub_clip_score", clip_index)


func await_dub_processing(gameplay_root: Node) -> void:
	if not is_instance_valid(gameplay_root) or gameplay_root != _active_gameplay_root:
		return
	if not is_instance_valid(_active_hud):
		return
	var studio := _active_hud.get_node_or_null("StudioSession")
	while is_instance_valid(studio) and studio.has_method("has_pending_dub_processing") \
			and bool(studio.call("has_pending_dub_processing")):
		if not is_inside_tree():
			return
		await get_tree().process_frame


func _create_proof_badge() -> void:
	if is_instance_valid(_badge_layer):
		return

	_badge_layer = CanvasLayer.new()
	_badge_layer.name = "CVPlusProofLayer"
	_badge_layer.layer = 127
	add_child(_badge_layer)

	_badge_btn = Button.new()
	_badge_btn.name = "CVPlusActiveButton"
	_badge_btn.text = "⚙ CV+ Active"
	_badge_btn.position = ASSIST_BADGE_POS
	_badge_btn.size = ASSIST_BADGE_SIZE
	_badge_btn.focus_mode = Control.FOCUS_NONE
	_badge_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_badge_btn.tooltip_text = "Open Choicer Voicer+ settings & calibration"

	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.05, 0.14, 0.25, 0.88)
	normal.border_color = Color(0.22, 0.74, 0.97, 0.90)
	normal.set_border_width_all(2)
	normal.set_corner_radius_all(12)
	normal.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
	normal.shadow_size = 6

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.09, 0.23, 0.38, 0.95)
	hover.border_color = Color(0.49, 0.88, 1.0, 1.0)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.04, 0.10, 0.19, 0.96)

	_badge_btn.add_theme_stylebox_override("normal", normal)
	_badge_btn.add_theme_stylebox_override("hover", hover)
	_badge_btn.add_theme_stylebox_override("pressed", pressed)
	_badge_btn.add_theme_color_override("font_color", Color(0.92, 0.97, 1.0, 1.0))
	_badge_btn.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 1.0, 1.0))
	_badge_btn.add_theme_font_size_override("font_size", 13)
	if not _badge_btn.pressed.is_connected(open_settings):
		_badge_btn.pressed.connect(open_settings)

	_badge_layer.add_child(_badge_btn)
	_apply_hud_layout()


## Speaker/headphone safety net on the shared Voice bus. Appended (never
## prepended) so the base game's fixed effect indices stay intact.
func _ensure_voice_bus_limiter() -> void:
	var bus := AudioServer.get_bus_index("Voice")
	if bus < 0:
		return
	for i in AudioServer.get_bus_effect_count(bus):
		var effect := AudioServer.get_bus_effect(bus, i)
		if effect is AudioEffectCompressor and effect.resource_name == "CV+ Voice Compressor":
			_voice_bus_compressor = effect as AudioEffectCompressor
		elif effect is AudioEffectLimiter and effect.resource_name == "CV+ Voice Safety Limiter":
			_voice_bus_limiter = effect as AudioEffectLimiter
	if not is_instance_valid(_voice_bus_compressor):
		_voice_bus_compressor = AudioEffectCompressor.new()
		_voice_bus_compressor.resource_name = "CV+ Voice Compressor"
		AudioServer.add_bus_effect(bus, _voice_bus_compressor)
	_voice_bus_compressor.threshold = -12.0
	_voice_bus_compressor.ratio = 4.0
	_voice_bus_compressor.attack_us = 5000.0
	_voice_bus_compressor.release_ms = 80.0
	_voice_bus_compressor.gain = 0.0
	if not is_instance_valid(_voice_bus_limiter):
		_voice_bus_limiter = AudioEffectLimiter.new()
		_voice_bus_limiter.resource_name = "CV+ Voice Safety Limiter"
		AudioServer.add_bus_effect(bus, _voice_bus_limiter)
	_voice_bus_limiter.ceiling_db = -1.5
	_voice_bus_limiter.threshold_db = -3.0
	for i in AudioServer.get_bus_effect_count(bus):
		var effect := AudioServer.get_bus_effect(bus, i)
		if effect == _voice_bus_compressor or effect == _voice_bus_limiter:
			AudioServer.set_bus_effect_enabled(bus, i, true)


func _remove_voice_bus_limiter() -> void:
	var bus := AudioServer.get_bus_index("Voice")
	if bus < 0:
		return
	for i in range(AudioServer.get_bus_effect_count(bus) - 1, -1, -1):
		var effect := AudioServer.get_bus_effect(bus, i)
		if effect == _voice_bus_limiter or effect == _voice_bus_compressor:
			AudioServer.remove_bus_effect(bus, i)
	_voice_bus_compressor = null
	_voice_bus_limiter = null


func open_results() -> void:
	if is_instance_valid(_results_controller):
		_results_controller.call("open")


func refresh_results() -> void:
	if is_instance_valid(_results_controller):
		_results_controller.call("refresh")


func _scan_current_scene() -> void:
	_scan_queued = false
	var tree := get_tree()
	if not is_instance_valid(tree) or not is_instance_valid(tree.root):
		return

	var root := tree.root
	_shift_menu_hints(root)

	# Validate existing active hooks first
	if is_instance_valid(_active_scroller) and (not _active_scroller.is_inside_tree() or not is_instance_valid(_active_scroller_tree)):
		_remove_scroller()
	if is_instance_valid(_active_hud) and (not _active_hud.is_inside_tree() or not is_instance_valid(_active_gameplay_root) or not _active_gameplay_root.is_inside_tree()):
		_remove_hud(true)

	# 1. Clip Selection Menus (Standard & Dub only)
	var clip_menu := _find_clip_selection_menu(root)
	if is_instance_valid(clip_menu):
		_ensure_pack_drop(clip_menu)
		var pack_tree := _find_voice_pack_tree(clip_menu)
		if is_instance_valid(pack_tree) and (pack_tree.use_case in [VoicePackTree.USE_CASE.STANDARD, VoicePackTree.USE_CASE.DUB]):
			if ModConfig.enabled and ModConfig.use_aero_scroller:
				if not is_instance_valid(_active_scroller) or _active_scroller_tree != pack_tree:
					_attach_pack_scroller(pack_tree, clip_menu)
			elif is_instance_valid(_active_scroller):
				_remove_scroller()
	elif is_instance_valid(_active_scroller):
		_remove_scroller()
	if not is_instance_valid(clip_menu) and is_instance_valid(_active_drop):
		_active_drop.queue_free()
		_active_drop = null

	# 2. Gameplay Scenes (DubMode & MatchMasterBase only)
	var gameplay_info := _find_gameplay_target(root)
	var gameplay_root: Node = gameplay_info.get("node", null)
	var mode: String = gameplay_info.get("mode", "")
	if is_instance_valid(gameplay_root):
		if not is_instance_valid(_active_hud) or _active_gameplay_root != gameplay_root:
			_attach_recording_hud(gameplay_root, mode)
	elif is_instance_valid(_active_hud):
		_remove_hud(true)


func _shift_menu_hints(root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		if not is_instance_valid(current):
			continue
		if current.name == "MenuSlideHint" and current is Control:
			var ctrl := current as Control
			if not ctrl.has_meta("cv_orig_pos_x"):
				ctrl.set_meta("cv_orig_pos_x", ctrl.position.x)
			var orig_x := float(ctrl.get_meta("cv_orig_pos_x", 0.0))
			var target_x := maxf(orig_x, ASSIST_BADGE_POS.x + ASSIST_BADGE_SIZE.x + 10.0)
			if absf(ctrl.position.x - target_x) > 0.5:
				ctrl.position.x = target_x
		for child in current.get_children():
			stack.append(child)


func _find_clip_selection_menu(root: Node) -> Control:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		if not is_instance_valid(current):
			continue
		if current is ClipSelectionMenuBase and current.is_inside_tree():
			return current as Control
		for child in current.get_children():
			stack.append(child)
	return null


func _find_voice_pack_tree(root: Node) -> VoicePackTree:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		if not is_instance_valid(current):
			continue
		if current is VoicePackTree:
			return current as VoicePackTree
		for child in current.get_children():
			stack.append(child)
	return null


func _find_gameplay_target(root: Node) -> Dictionary:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		if not is_instance_valid(current) or not current.is_inside_tree():
			continue
		var script_res: Variant = current.get_script()
		var script_path := ""
		if script_res is Script:
			script_path = (script_res as Script).resource_path
		if current.scene_file_path.ends_with("dub_mode.tscn") or script_path.ends_with("dub_mode.gd"):
			return {"node": current, "mode": "dub"}
		if current is MatchMasterBase:
			var record_master := current.find_child("RecordMaster", true, false)
			if is_instance_valid(record_master):
				return {"node": current, "mode": "match"}
		for child in current.get_children():
			stack.append(child)
	return {}


func register_pack_tree(base_tree: Tree) -> void:
	if not is_instance_valid(base_tree) or not (base_tree is VoicePackTree):
		return
	var vpt := base_tree as VoicePackTree
	if not (vpt.use_case in [VoicePackTree.USE_CASE.STANDARD, VoicePackTree.USE_CASE.DUB]):
		return
	if not ModConfig.enabled or not ModConfig.use_aero_scroller:
		return

	var menu := _find_ancestor_clip_menu(vpt)
	if not is_instance_valid(menu):
		return
	call_deferred("_attach_pack_scroller", vpt, menu)


func _find_ancestor_clip_menu(node: Node) -> Control:
	var cur := node
	while is_instance_valid(cur):
		if cur is ClipSelectionMenuBase:
			return cur as Control
		cur = cur.get_parent()
	return null


## Drag & drop .zip packs on both clip-selection menus, scroller on or off.
func _ensure_pack_drop(menu: Control) -> void:
	if not is_instance_valid(menu) or not menu.is_inside_tree():
		return
	if is_instance_valid(_active_drop) and _active_drop.is_inside_tree() and _active_drop.get_parent() == menu:
		return
	if is_instance_valid(_active_drop):
		_active_drop.queue_free()
		_active_drop = null
	var drop: Node = PACK_DROP.new()
	drop.name = "CVPlusPackDrop"
	menu.add_child(drop)
	var tree := _find_voice_pack_tree(menu)
	drop.set("pack_tree", tree)
	_active_drop = drop


func _attach_pack_scroller(base_tree: VoicePackTree, menu: Control) -> void:
	if not is_instance_valid(base_tree) or not base_tree.is_inside_tree():
		return
	if not is_instance_valid(menu) or not menu.is_inside_tree():
		return
	if not (base_tree.use_case in [VoicePackTree.USE_CASE.STANDARD, VoicePackTree.USE_CASE.DUB]):
		return
	if not ModConfig.enabled or not ModConfig.use_aero_scroller:
		return

	if is_instance_valid(_active_scroller) and _active_scroller_tree == base_tree and _active_scroller.is_inside_tree():
		if _active_scroller.has_method("rebuild_from_tree"):
			_active_scroller.call("rebuild_from_tree")
		return

	_remove_scroller()

	var left_sidebar := menu.find_child("LeftSidebar", true, false) as Control
	var info_chunk := menu.find_child("InfoChunk", true, false) as Control
	var text_search := menu.find_child("TextSearch", true, false) as Control
	var pack_container := menu.find_child("PackContainer", true, false) as Control

	if not is_instance_valid(left_sidebar):
		return

	# Preserve original sidebar and right-panel min sizes so disabling restores vanilla cleanly
	if not left_sidebar.has_meta("cv_orig_min_size"):
		left_sidebar.set_meta("cv_orig_min_size", left_sidebar.custom_minimum_size)
	left_sidebar.custom_minimum_size = Vector2(AERO_SIDEBAR_WIDTH, left_sidebar.custom_minimum_size.y)

	_adjust_right_panel_widths(menu, info_chunk, true)

	if is_instance_valid(text_search):
		text_search.visible = false
	if is_instance_valid(pack_container):
		pack_container.visible = false
	base_tree.visible = false

	var scroller := SCROLLER_SCENE.instantiate() as Control
	if not is_instance_valid(scroller):
		return
	scroller.name = "AeroPackScroller"
	scroller.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroller.clip_contents = true
	scroller.set_meta("cv_left_sidebar", left_sidebar)
	scroller.set_meta("cv_menu_root", menu)
	scroller.set_meta("cv_text_search", text_search)
	scroller.set_meta("cv_pack_container", pack_container)
	if scroller.has_method("bind_tree"):
		scroller.call("bind_tree", base_tree, menu)

	left_sidebar.add_child(scroller)
	left_sidebar.move_child(scroller, 0)

	_active_scroller = scroller
	_active_scroller_tree = base_tree

	if not base_tree.tree_exiting.is_connected(_on_hooked_tree_exiting):
		base_tree.tree_exiting.connect(_on_hooked_tree_exiting, CONNECT_ONE_SHOT)


func _adjust_right_panel_widths(menu: Control, info_chunk: Control, clamp_for_aero: bool) -> void:
	if not is_instance_valid(menu):
		return

	var text_nodes := ["LblPackTitle", "LblReadme"]
	for node_name in text_nodes:
		var ctrl := menu.find_child(node_name, true, false) as Control
		if is_instance_valid(ctrl):
			if clamp_for_aero:
				if not ctrl.has_meta("cv_orig_min_size"):
					ctrl.set_meta("cv_orig_min_size", ctrl.custom_minimum_size)
				var orig: Vector2 = ctrl.get_meta("cv_orig_min_size", ctrl.custom_minimum_size)
				ctrl.custom_minimum_size = Vector2(minf(orig.x, RIGHT_TEXT_MAX_MIN_WIDTH), orig.y)
				ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			elif ctrl.has_meta("cv_orig_min_size"):
				ctrl.custom_minimum_size = ctrl.get_meta("cv_orig_min_size")

	var wide_nodes := [
		"ClipRandomSelectionBlock",
		"ClipSelectionBook",
		"ClipSelectionBooksAllVoicePackAssistant",
		"ClipControlsDub"
	]
	for node_name in wide_nodes:
		var ctrl := menu.find_child(node_name, true, false) as Control
		if is_instance_valid(ctrl):
			if clamp_for_aero:
				if not ctrl.has_meta("cv_orig_min_size"):
					ctrl.set_meta("cv_orig_min_size", ctrl.custom_minimum_size)
				var orig: Vector2 = ctrl.get_meta("cv_orig_min_size", ctrl.custom_minimum_size)
				ctrl.custom_minimum_size = Vector2(minf(orig.x, RIGHT_PANEL_MAX_MIN_WIDTH), orig.y)
			elif ctrl.has_meta("cv_orig_min_size"):
				ctrl.custom_minimum_size = ctrl.get_meta("cv_orig_min_size")

	if is_instance_valid(info_chunk):
		info_chunk.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _on_hooked_tree_exiting() -> void:
	_remove_scroller()


func _remove_scroller() -> void:
	if is_instance_valid(_active_scroller):
		var left_sidebar := _active_scroller.get_meta("cv_left_sidebar", null) as Control
		var menu := _active_scroller.get_meta("cv_menu_root", null) as Control
		var text_search := _active_scroller.get_meta("cv_text_search", null) as Control
		var pack_container := _active_scroller.get_meta("cv_pack_container", null) as Control

		if is_instance_valid(left_sidebar) and left_sidebar.has_meta("cv_orig_min_size"):
			left_sidebar.custom_minimum_size = left_sidebar.get_meta("cv_orig_min_size")
		if is_instance_valid(menu):
			var info_chunk := menu.find_child("InfoChunk", true, false) as Control
			_adjust_right_panel_widths(menu, info_chunk, false)
		if is_instance_valid(text_search):
			text_search.visible = true
		if is_instance_valid(pack_container):
			pack_container.visible = true
		if is_instance_valid(_active_scroller_tree):
			_active_scroller_tree.visible = true

		_active_scroller.queue_free()

	_active_scroller = null
	_active_scroller_tree = null


func _attach_recording_hud(gameplay_root: Node, mode: String) -> void:
	if not is_instance_valid(gameplay_root) or not gameplay_root.is_inside_tree():
		return
	if is_instance_valid(_active_hud) and _active_gameplay_root == gameplay_root and _active_hud.is_inside_tree():
		return

	_remove_hud(is_instance_valid(_active_hud) and _active_gameplay_root != gameplay_root)

	var hud := HUD_SCENE.instantiate()
	if not is_instance_valid(hud):
		return
	hud.name = "CVPlusRecordingHUD"
	hud.set_meta("gameplay_mode", mode)
	hud.set_meta("gameplay_root", gameplay_root)
	gameplay_root.add_child(hud)
	hud.visible = true
	call_deferred("refresh_hud_settings")
	call_deferred("_apply_hud_layout")

	_active_hud = hud
	_active_gameplay_root = gameplay_root

	# Session scoreboard: waits for the mode's session-finished signal and can
	# be reopened at any time from the compact Score button in CV+ ASSIST.
	if not is_instance_valid(_results_controller):
		_results_controller = RESULTS_CONTROLLER.new()
		_results_controller.name = "CVPlusResultsController"
		add_child(_results_controller)
	_results_controller.call("bind", gameplay_root, mode)

	if not gameplay_root.tree_exiting.is_connected(_on_gameplay_exiting):
		gameplay_root.tree_exiting.connect(_on_gameplay_exiting, CONNECT_ONE_SHOT)


func _on_gameplay_exiting() -> void:
	_remove_hud(true)


func _remove_hud(cancel_audio_tasks: bool = false) -> void:
	if is_instance_valid(pre_roll) and pre_roll.state != PreRollController.State.IDLE:
		pre_roll.cancel()
	if cancel_audio_tasks and is_instance_valid(audio_worker):
		audio_worker.call("cancel_all")
	slow_mo_enabled = false
	sync_slow_mo_bus(false)

	if is_instance_valid(_results_controller):
		_results_controller.call("unbind")
	if is_instance_valid(_active_hud):
		_active_hud.queue_free()
	_active_hud = null
	_active_gameplay_root = null


func set_slow_mo(enabled: bool) -> void:
	slow_mo_enabled = enabled
	if not enabled:
		sync_slow_mo_bus(false)

	var tree := get_tree()
	if not is_instance_valid(tree) or not is_instance_valid(tree.root):
		return

	var stack: Array[Node] = [tree.root]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		if not is_instance_valid(current):
			continue
		if current.has_method("apply_slow_mo_state"):
			current.call("apply_slow_mo_state", enabled)
		for child in current.get_children():
			stack.append(child)


func sync_slow_mo_bus(enabled: bool) -> void:
	var bus_idx := AudioServer.get_bus_index("Vclip")
	if bus_idx < 0:
		return

	var found_idx := -1
	if is_instance_valid(_pitch_shift_effect):
		for i in range(AudioServer.get_bus_effect_count(bus_idx)):
			if AudioServer.get_bus_effect(bus_idx, i) == _pitch_shift_effect:
				found_idx = i
				break

	if enabled:
		if not is_instance_valid(_pitch_shift_effect):
			_pitch_shift_effect = AudioEffectPitchShift.new()
		_pitch_shift_effect.pitch_scale = 1.0 / clampf(ModConfig.slow_mo_speed, 0.5, 1.0)
		if found_idx < 0:
			AudioServer.add_bus_effect(bus_idx, _pitch_shift_effect)
			found_idx = AudioServer.get_bus_effect_count(bus_idx) - 1
		if found_idx >= 0:
			AudioServer.set_bus_effect_enabled(bus_idx, found_idx, true)
	else:
		if found_idx >= 0:
			AudioServer.set_bus_effect_enabled(bus_idx, found_idx, false)


func _remove_pitch_shift_effect() -> void:
	var bus_idx := AudioServer.get_bus_index("Vclip")
	if bus_idx < 0 or not is_instance_valid(_pitch_shift_effect):
		return
	for i in range(AudioServer.get_bus_effect_count(bus_idx) - 1, -1, -1):
		if AudioServer.get_bus_effect(bus_idx, i) == _pitch_shift_effect:
			AudioServer.remove_bus_effect(bus_idx, i)
	_pitch_shift_effect = null


func refresh_hud_settings() -> void:
	if is_instance_valid(_active_hud) and _active_hud.has_method("refresh_config"):
		_active_hud.call("refresh_config")
	if is_instance_valid(_active_scroller) and _active_scroller.has_method("refresh_config"):
		_active_scroller.call("refresh_config")


func is_settings_open() -> bool:
	return is_instance_valid(_settings_modal) and _settings_modal.is_inside_tree()


func open_settings() -> void:
	if is_settings_open():
		if _settings_modal.has_method("focus_modal"):
			_settings_modal.call("focus_modal")
		return

	var modal := SETTINGS_SCENE.instantiate()
	if not is_instance_valid(modal):
		return
	modal.name = "CVPlusModSettingsModal"
	add_child(modal)
	_settings_modal = modal
	if not modal.tree_exited.is_connected(_on_settings_closed):
		modal.tree_exited.connect(_on_settings_closed, CONNECT_ONE_SHOT)


func _on_settings_closed() -> void:
	_settings_modal = null
	refresh_hud_settings()
