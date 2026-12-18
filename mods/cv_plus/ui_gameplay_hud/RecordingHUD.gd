extends CanvasLayer

const EDGE_INSET := 16.0
const CARD_GAP := 14.0
const STRIP_HEIGHT := 34
const STRIP_GAP := 6
const STRIP_SPACE := STRIP_HEIGHT + STRIP_GAP

var _gameplay_mode: String = "dub"
var _gameplay_root: Node = null
var _waveform_anchor: Control = null
var _waveform_gate: Control = null
var _strip_reserved := false
var _original_pivot_y := 0.0
var _original_scale_y := 1.0
var _go_cue_timer: float = 0.0
var _toast_auto_hide_timer: float = 0.0
var _layout_applied: bool = false
var _studio_open: bool = false
var _go_faded: bool = false
var _visual_accum: float = 0.0

@onready var assist_panel: PanelContainer = $AssistPanel
@onready var mode_pill: Label = $AssistPanel/Margin/VBox/HeaderRow/ModePill
@onready var mic_db_label: Label = $AssistPanel/Margin/VBox/MicRow/MicDbLabel
@onready var mic_meter: MicHealthMeter = $AssistPanel/Margin/VBox/MicHealthMeter
@onready var warning_toast: PanelContainer = $AssistPanel/Margin/VBox/WarningToast
@onready var toast_label: Label = $AssistPanel/Margin/VBox/WarningToast/ToastHBox/ToastLabel
@onready var toast_dismiss: Button = $AssistPanel/Margin/VBox/WarningToast/ToastHBox/ToastDismiss
@onready var btn_pre_minus: Button = $AssistPanel/Margin/VBox/PreRollRow/BtnPreMinus
@onready var pre_roll_value: Label = $AssistPanel/Margin/VBox/PreRollRow/PreRollValue
@onready var btn_pre_plus: Button = $AssistPanel/Margin/VBox/PreRollRow/BtnPrePlus
@onready var slow_mo_btn: Button = $AssistPanel/Margin/VBox/SlowMoBtn
@onready var calibrate_btn: Button = $AssistPanel/Margin/VBox/CalibrateBtn
@onready var hotkey_hints: Label = $AssistPanel/Margin/VBox/HotkeyHints

@onready var preroll_bar: PanelContainer = $PreRollBar
@onready var bar_box: BoxContainer = $PreRollBar/BarMargin/BarBox
@onready var countdown_ring: CountdownRing = $PreRollBar/BarMargin/BarBox/BarHeader/CountdownRing
@onready var bar_state_title: Label = $PreRollBar/BarMargin/BarBox/BarHeader/BarLabels/StateTitle
@onready var bar_state_sub: Label = $PreRollBar/BarMargin/BarBox/BarHeader/BarLabels/StateSub
@onready var timeline: WaveformTimeline = $PreRollBar/BarMargin/BarBox/WaveformTimeline

@onready var subtitle_cue: PanelContainer = $SubtitleCue
@onready var cue_label: Label = $SubtitleCue/CueLabel

@onready var collapse_btn: Button = $AssistPanel/Margin/VBox/HeaderRow/CollapseBtn
@onready var rec_dot: Label = $AssistPanel/Margin/VBox/StatusRow/RecDot
@onready var status_pill: Label = $AssistPanel/Margin/VBox/StatusRow/StatusPill
@onready var live_score_pill: Label = $AssistPanel/Margin/VBox/StatusRow/LiveScorePill
@onready var take_buttons: Array[Button] = [
	$AssistPanel/Margin/VBox/TakeRow/Take1,
	$AssistPanel/Margin/VBox/TakeRow/Take2,
	$AssistPanel/Margin/VBox/TakeRow/Take3,
]
@onready var nudge_value: Label = $AssistPanel/Margin/VBox/NudgeRow/NudgeValue
@onready var fx_option: OptionButton = $AssistPanel/Margin/VBox/FxRow/FxOption
@onready var context_btn: Button = $AssistPanel/Margin/VBox/StudioRow/ContextBtn
@onready var compare_btn: Button = $AssistPanel/Margin/VBox/StudioRow/CompareBtn
@onready var score_btn: Button = $AssistPanel/Margin/VBox/ActionRow/ScoreBtn
@onready var settings_btn: Button = $AssistPanel/Margin/VBox/ActionRow/SettingsBtn
@onready var studio: Node = $StudioSession
@onready var adr_overlay: AdrStreamerOverlay = $AdrStreamer

var _collapsed: bool = false
var _nudge_ms: float = 0.0
var _adr_target: Control = null
var _score_bounce: Tween


func _ready() -> void:
	_gameplay_mode = str(get_meta("gameplay_mode", "dub"))
	_gameplay_root = get_meta("gameplay_root", null) as Node
	visible = true

	_apply_aero_theme()

	if is_instance_valid(mode_pill):
		mode_pill.text = "MATCH" if _gameplay_mode == "match" else "DUB"

	if is_instance_valid(btn_pre_minus):
		btn_pre_minus.pressed.connect(_step_preroll.bind(-0.25))
	if is_instance_valid(btn_pre_plus):
		btn_pre_plus.pressed.connect(_step_preroll.bind(0.25))
	if is_instance_valid(slow_mo_btn):
		slow_mo_btn.toggled.connect(_on_slow_mo_toggled)
	if is_instance_valid(calibrate_btn) and not calibrate_btn.pressed.is_connected(_toggle_studio):
		calibrate_btn.pressed.connect(_toggle_studio)
	if is_instance_valid(toast_dismiss):
		toast_dismiss.pressed.connect(_hide_toast)

	var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
	if is_instance_valid(pre_roll):
		if not pre_roll.preroll_started.is_connected(_on_preroll_started):
			pre_roll.preroll_started.connect(_on_preroll_started)
		if not pre_roll.preroll_finished.is_connected(_on_preroll_finished):
			pre_roll.preroll_finished.connect(_on_preroll_finished)
		if not pre_roll.preroll_cancelled.is_connected(_on_preroll_cancelled):
			pre_roll.preroll_cancelled.connect(_on_preroll_cancelled)
		if not pre_roll.take_finished.is_connected(_on_take_finished):
			pre_roll.take_finished.connect(_on_take_finished)
		if not pre_roll.dead_mic_detected.is_connected(_on_dead_mic):
			pre_roll.dead_mic_detected.connect(_on_dead_mic)

	# Studio session owns the take vault, FX rack, nudge and A/B/context.
	if is_instance_valid(studio) and studio.has_method("setup"):
		studio.call("setup", _gameplay_root, _gameplay_mode)
		if studio.has_signal("changed") and not studio.changed.is_connected(_on_studio_changed):
			studio.changed.connect(_on_studio_changed)
	if is_instance_valid(studio) and studio.has_signal("score_updated") and not studio.score_updated.is_connected(_on_score_updated):
			studio.score_updated.connect(_on_score_updated)

	if is_instance_valid(collapse_btn) and not collapse_btn.pressed.is_connected(_toggle_collapse):
		collapse_btn.pressed.connect(_toggle_collapse)
	for i in take_buttons.size():
		if is_instance_valid(take_buttons[i]) and not take_buttons[i].pressed.is_connected(_choose_take.bind(i)):
			take_buttons[i].pressed.connect(_choose_take.bind(i))
	if is_instance_valid(fx_option):
		for preset in VoiceFxProcessor.PRESETS:
			fx_option.add_item(preset)
		for i in fx_option.item_count:
			if fx_option.get_item_text(i) == ModConfig.fx_preset:
				fx_option.select(i)
				break
		if not fx_option.item_selected.is_connected(_on_fx_selected):
			fx_option.item_selected.connect(_on_fx_selected)
	if is_instance_valid($AssistPanel/Margin/VBox/NudgeRow/BtnNudgeMinus):
		$AssistPanel/Margin/VBox/NudgeRow/BtnNudgeMinus.pressed.connect(_step_nudge.bind(-25.0))
	if is_instance_valid($AssistPanel/Margin/VBox/NudgeRow/BtnNudgePlus):
		$AssistPanel/Margin/VBox/NudgeRow/BtnNudgePlus.pressed.connect(_step_nudge.bind(25.0))
	if is_instance_valid(context_btn) and not context_btn.pressed.is_connected(_on_context):
		context_btn.pressed.connect(_on_context)
	if is_instance_valid(compare_btn) and not compare_btn.pressed.is_connected(_on_compare):
		compare_btn.pressed.connect(_on_compare)
	if is_instance_valid(score_btn) and not score_btn.pressed.is_connected(ModInjector.open_results):
		score_btn.pressed.connect(ModInjector.open_results)
	if is_instance_valid(settings_btn) and not settings_btn.pressed.is_connected(ModInjector.open_settings):
		settings_btn.pressed.connect(ModInjector.open_settings)

	if not ModConfig.theme_changed.is_connected(_apply_aero_theme):
		ModConfig.theme_changed.connect(_apply_aero_theme)

	if is_instance_valid(_gameplay_root):
		if _gameplay_mode == "dub":
			_adr_target = _gameplay_root.find_child("TelevisionScreen", true, false) as Control
			if not is_instance_valid(_adr_target):
				_adr_target = _gameplay_root.find_child("VclipDisplayer", true, false) as Control
		else:
			_adr_target = _gameplay_root.find_child("ContestantViewOverlay", true, false) as Control
	if is_instance_valid(adr_overlay):
		adr_overlay.bind(_adr_target)

	_find_waveform_anchor()
	apply_layout()
	refresh_config()


func _exit_tree() -> void:
	_reserve_strip_space(false)
	if ModConfig.theme_changed.is_connected(_apply_aero_theme):
		ModConfig.theme_changed.disconnect(_apply_aero_theme)
	if is_instance_valid(studio) and studio.has_signal("changed") and studio.changed.is_connected(_on_studio_changed):
		studio.changed.disconnect(_on_studio_changed)
	if is_instance_valid(studio) and studio.has_signal("score_updated") and studio.score_updated.is_connected(_on_score_updated):
		studio.score_updated.disconnect(_on_score_updated)
	if is_instance_valid(adr_overlay):
		adr_overlay.end()
	var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
	if is_instance_valid(pre_roll):
		if pre_roll.preroll_started.is_connected(_on_preroll_started):
			pre_roll.preroll_started.disconnect(_on_preroll_started)
		if pre_roll.preroll_finished.is_connected(_on_preroll_finished):
			pre_roll.preroll_finished.disconnect(_on_preroll_finished)
		if pre_roll.preroll_cancelled.is_connected(_on_preroll_cancelled):
			pre_roll.preroll_cancelled.disconnect(_on_preroll_cancelled)
		if pre_roll.take_finished.is_connected(_on_take_finished):
			pre_roll.take_finished.disconnect(_on_take_finished)
		if pre_roll.dead_mic_detected.is_connected(_on_dead_mic):
			pre_roll.dead_mic_detected.disconnect(_on_dead_mic)


func _apply_aero_theme() -> void:
	if is_instance_valid(assist_panel):
		assist_panel.add_theme_stylebox_override("panel", AeroTheme.glass(AeroTheme.GLASS_PANEL, AeroTheme.CYAN_SOFT, 13, 2))
	if is_instance_valid(preroll_bar):
		preroll_bar.add_theme_stylebox_override("panel", AeroTheme.glass(Color(0.04, 0.11, 0.20, 0.90), AeroTheme.CYAN, 12, 2))
	if is_instance_valid(subtitle_cue):
		subtitle_cue.add_theme_stylebox_override("panel", AeroTheme.glow_focus(14))
	if is_instance_valid(warning_toast):
		warning_toast.add_theme_stylebox_override("panel", AeroTheme.glass(Color(0.32, 0.08, 0.10, 0.92), AeroTheme.RED_WARN, 8, 1))
	AeroTheme.apply_sheen(assist_panel)
	AeroTheme.apply_sheen(preroll_bar)

	AeroTheme.apply_gloss_button(btn_pre_minus, false, 2, 2)
	AeroTheme.apply_gloss_button(btn_pre_plus, false, 2, 2)
	AeroTheme.apply_gloss_button(calibrate_btn, false, 10, 4)
	AeroTheme.apply_gloss_button(slow_mo_btn, is_instance_valid(ModInjector) and ModInjector.slow_mo_enabled, 10, 4)
	AeroTheme.apply_gloss_button(collapse_btn, false, 2, 2)
	AeroTheme.apply_gloss_button(context_btn, false, 4, 2)
	AeroTheme.apply_gloss_button(compare_btn, false, 4, 2)
	AeroTheme.apply_gloss_button(score_btn, true, 4, 2)
	for btn in take_buttons:
		AeroTheme.apply_gloss_button(btn, false, 2, 2)
	if is_instance_valid(fx_option):
		AeroTheme.apply_gloss_button(fx_option, false, 4, 2)


## Collapsible + facecam-safe placement. Keeps the right-side game buttons free.
func apply_layout() -> void:
	if not _layout_applied:
		_layout_applied = true
		_collapsed = false
	_set_collapsed(_collapsed)
	if is_instance_valid(assist_panel):
		var pos := assist_panel.position
		pos.y = 50.0
		if ModConfig.hud_layout_preset == "Facecam Top-Left Safe":
			pos.y = ModConfig.FACE_CAM_SAFE_HEIGHT + 40.0
		assist_panel.position = pos


func _toggle_collapse() -> void:
	_collapsed = not _collapsed
	_set_collapsed(_collapsed)


func _toggle_studio() -> void:
	_studio_open = not _studio_open
	_set_studio_open(_studio_open)


func _set_studio_open(value: bool) -> void:
	_studio_open = value
	if is_instance_valid(calibrate_btn):
		calibrate_btn.text = "Studio Tools %s" % ("▴" if value else "▾")
	var box: VBoxContainer = $AssistPanel/Margin/VBox
	for row_name in ["TakeRow", "NudgeRow", "StudioRow"]:
		var row := box.get_node_or_null(row_name) as Control
		if is_instance_valid(row):
			row.visible = value and not _collapsed
	var fx_row := box.get_node_or_null("FxRow") as Control
	if is_instance_valid(fx_row):
		fx_row.visible = not _collapsed
	if not _collapsed and is_instance_valid(assist_panel):
		assist_panel.reset_size()


func _set_collapsed(value: bool) -> void:
	if is_instance_valid(collapse_btn):
		collapse_btn.text = "▴" if value else "▾"
	var box: VBoxContainer = $AssistPanel/Margin/VBox
	for child in box.get_children():
		if child == $AssistPanel/Margin/VBox/HeaderRow:
			continue
		if child is Control:
			var control := child as Control
			if value:
				control.set_meta("cv_visible_before_collapse", control.visible)
				control.visible = false
			elif control.has_meta("cv_visible_before_collapse"):
				control.visible = bool(control.get_meta("cv_visible_before_collapse"))
				control.remove_meta("cv_visible_before_collapse")
	_set_studio_open(_studio_open)
	if is_instance_valid(assist_panel):
		assist_panel.reset_size()


func _on_studio_changed() -> void:
	if not is_instance_valid(studio):
		return
	var vault = studio.get("vault")
	var clip_id := str(studio.get("clip_id"))
	var count := int(vault.call("count", clip_id)) if is_instance_valid(vault) else 0
	var selected := int(vault.call("active_index", clip_id)) if is_instance_valid(vault) else -1
	for i in take_buttons.size():
		if not is_instance_valid(take_buttons[i]):
			continue
		take_buttons[i].disabled = i >= count
		AeroTheme.apply_gloss_button(take_buttons[i], i == selected, 2, 2)
	var take: Dictionary = vault.call("active_take", clip_id) if is_instance_valid(vault) else {}
	if is_instance_valid(nudge_value):
		var ms := float(take.get("nudge_ms", _nudge_ms))
		nudge_value.text = "%+dms" % roundi(ms)
	if is_instance_valid(fx_option):
		var preset := str(take.get("fx_preset", ModConfig.fx_preset))
		for i in fx_option.item_count:
			if fx_option.get_item_text(i) == preset:
				fx_option.select(i)
				break
	_refresh_live_score()


func _refresh_live_score() -> void:
	if not is_instance_valid(studio) or not is_instance_valid(live_score_pill):
		return
	var result: Dictionary = studio.call("last_score")
	if result.is_empty():
		live_score_pill.text = "—"
		return
	live_score_pill.text = "%s  %.1f%% (%+dms)" % [
		str(result.get("rank", "D")), float(result.get("score_percent", 0.0)),
		roundi(float(result.get("timing_offset_ms", 0.0))),
	]


func _on_score_updated(clip_key: String) -> void:
	if not is_instance_valid(studio) or not is_instance_valid(live_score_pill):
		return
	var result: Dictionary = studio.call("score_for_clip", clip_key)
	if result.is_empty():
		_refresh_live_score()
		return
	live_score_pill.text = "%s  %.1f%% (%+dms)" % [
		str(result.get("rank", "D")), float(result.get("score_percent", 0.0)),
		roundi(float(result.get("timing_offset_ms", 0.0))),
	]
	if is_instance_valid(_score_bounce) and _score_bounce.is_running():
		_score_bounce.kill()
	live_score_pill.pivot_offset = live_score_pill.size * 0.5
	live_score_pill.scale = Vector2(0.85, 0.85)
	_score_bounce = create_tween()
	_score_bounce.tween_property(live_score_pill, "scale", Vector2(1.08, 1.08), 0.10).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_score_bounce.tween_property(live_score_pill, "scale", Vector2.ONE, 0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _choose_take(index: int) -> void:
	if is_instance_valid(studio):
		studio.call("choose_take", index)


func _on_fx_selected(index: int) -> void:
	if is_instance_valid(studio) and is_instance_valid(fx_option):
		studio.call("choose_fx", fx_option.get_item_text(index))


func _step_nudge(delta_ms: float) -> void:
	_nudge_ms = clampf(_nudge_ms + delta_ms, -200.0, 200.0)
	if is_instance_valid(nudge_value):
		nudge_value.text = "%+dms" % roundi(_nudge_ms)
	if is_instance_valid(studio):
		studio.call("nudge", _nudge_ms)


func _on_context() -> void:
	if not is_instance_valid(studio):
		return
	if bool(studio.call("previewing")):
		studio.call("stop_preview")
		status_pill.text = "Preview stopped"
		return
	if bool(studio.call("context_available")):
		studio.call("play_context")
		status_pill.text = "⏮ 2s context…"
	else:
		status_pill.text = "Context unavailable"


func _on_compare() -> void:
	if is_instance_valid(studio):
		studio.call("play_take", true)
		status_pill.text = "A/B: original → your take"


func refresh_config() -> void:
	if is_instance_valid(assist_panel):
		assist_panel.visible = ModConfig.show_assist_hud

	if is_instance_valid(mic_meter):
		mic_meter.visible = true
	if is_instance_valid(mic_db_label):
		mic_db_label.get_parent().visible = true

	if is_instance_valid(pre_roll_value):
		pre_roll_value.text = "%.2fs" % ModConfig.preroll_seconds if ModConfig.is_preroll_active() else "0.00s"

	if is_instance_valid(slow_mo_btn):
		var slow := is_instance_valid(ModInjector) and ModInjector.slow_mo_enabled
		slow_mo_btn.set_pressed_no_signal(slow)
		slow_mo_btn.text = "%.2fx Slow-Mo Ref: %s" % [ModConfig.slow_mo_speed, "ON" if slow else "OFF"]
		AeroTheme.apply_gloss_button(slow_mo_btn, slow, 10, 4)

	if is_instance_valid(hotkey_hints):
		hotkey_hints.visible = ModConfig.show_hotkey_bar and _gameplay_mode == "dub"
	if is_instance_valid(assist_panel):
		assist_panel.reset_size()

	if is_instance_valid(timeline):
		timeline.visible = ModConfig.show_waveform_timeline
	if is_instance_valid(countdown_ring):
		countdown_ring.visible = ModConfig.show_countdown_ring

	_sync_bar_armed_state()


func _sync_bar_armed_state() -> void:
	var pre_sec := ModConfig.preroll_seconds if ModConfig.is_preroll_active() else 0.0
	if is_instance_valid(countdown_ring):
		countdown_ring.set_armed(pre_sec)
	if is_instance_valid(timeline):
		timeline.set_phase_armed(pre_sec)
	if is_instance_valid(bar_state_title):
		bar_state_title.text = "PRE-ROLL" if pre_sec > 0.0 else "VANILLA"
		bar_state_title.add_theme_color_override("font_color", AeroTheme.CYAN_BRIGHT if pre_sec > 0.0 else AeroTheme.SILVER)
	if is_instance_valid(bar_state_sub):
		bar_state_sub.text = "%.2fs lead" % pre_sec if pre_sec > 0.0 else "OFF"


func _step_preroll(delta_sec: float) -> void:
	ModConfig.set_preroll(ModConfig.preroll_seconds + delta_sec)
	refresh_config()


func _on_slow_mo_toggled(toggled_on: bool) -> void:
	if is_instance_valid(ModInjector):
		ModInjector.set_slow_mo(toggled_on)
	refresh_config()


func _find_waveform_anchor() -> void:
	_reserve_strip_space(false)
	if is_instance_valid(_waveform_anchor) and _waveform_anchor.item_rect_changed.is_connected(_update_docked_preroll_bar):
		_waveform_anchor.item_rect_changed.disconnect(_update_docked_preroll_bar)
	_waveform_anchor = null
	_waveform_gate = null
	if not is_instance_valid(_gameplay_root) or not _gameplay_root.is_inside_tree():
		return

	if _gameplay_mode == "dub":
		# The transparent container stays narrow. The cyan border extends 10px
		# beyond the display on each side and follows the actual clip width.
		_waveform_gate = _gameplay_root.find_child("WaveformContainer", true, false) as Control
		if is_instance_valid(_waveform_gate):
			_waveform_anchor = _waveform_gate.find_child("WaveformBorder", true, false) as Control
			if not is_instance_valid(_waveform_anchor):
				_waveform_anchor = _waveform_gate
	else:
		_waveform_anchor = _gameplay_root.find_child("WaveformPlayControl", true, false) as Control
		if not is_instance_valid(_waveform_anchor):
			_waveform_anchor = _gameplay_root.find_child("WaveformBackground", true, false) as Control
		_waveform_gate = _waveform_anchor

	if is_instance_valid(_waveform_anchor):
		# Container layout can finish after _process, including on a clip change.
		_waveform_anchor.item_rect_changed.connect(_update_docked_preroll_bar, CONNECT_DEFERRED)


func _reserve_strip_space(reserve: bool) -> void:
	if not is_instance_valid(_waveform_gate):
		_strip_reserved = false
		return
	# The caption ends just 4px above the wave. Scale the whole frame from
	# its bottom edge so Voice Mode's fixed-height textures stay inside it.
	if reserve and _waveform_gate.size.y > STRIP_SPACE + 30.0:
		if not _strip_reserved:
			_original_pivot_y = _waveform_gate.pivot_offset.y
			_original_scale_y = _waveform_gate.scale.y
		# Voice Mode resets scale when stretching a new clip. Leave its X axis alone.
		var height := _waveform_gate.size.y
		_waveform_gate.pivot_offset.y = height
		_waveform_gate.scale.y = _original_scale_y - STRIP_SPACE / height
		_strip_reserved = true
	elif _strip_reserved:
		_waveform_gate.pivot_offset.y = _original_pivot_y
		_waveform_gate.scale.y = _original_scale_y
		_strip_reserved = false


func _update_docked_preroll_bar() -> void:
	if not is_inside_tree() or not is_instance_valid(preroll_bar):
		return
	if not is_instance_valid(_waveform_anchor) or not _waveform_anchor.is_inside_tree() or not is_instance_valid(_waveform_gate):
		_find_waveform_anchor()

	var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
	var in_countdown := is_instance_valid(pre_roll) and (
		pre_roll.state == PreRollController.State.PREROLL or _go_cue_timer > 0.0)
	var show_bar := ModConfig.is_preroll_active() and in_countdown and (
		ModConfig.show_countdown_ring or ModConfig.show_waveform_timeline)
	if not show_bar or not is_instance_valid(_waveform_anchor) or not _waveform_anchor.is_visible_in_tree() or _waveform_gate.modulate.a < 0.05:
		preroll_bar.hide()
		_reserve_strip_space(false)
		return

	# Convert the live frame (including Voice Mode's pivot scale) to HUD coordinates.
	var to_hud := get_final_transform().affine_inverse() * _waveform_anchor.get_canvas_transform()
	var frame := to_hud * _waveform_anchor.get_global_rect()
	if frame.size.x < 40.0 or frame.size.y < 30.0:
		preroll_bar.hide()
		return

	var available := frame.position.x - EDGE_INSET - CARD_GAP
	# Need at least 200px beside the waveform before we dock to its left.
	var side := available >= 200.0
	_reserve_strip_space(false)
	frame = to_hud * _waveform_anchor.get_global_rect()
	bar_box.vertical = side
	bar_state_sub.visible = side
	preroll_bar.show()

	if side:
		var width := minf(available, 148.0)
		var diameter := 32.0 if width < 134.0 else 38.0
		countdown_ring.custom_minimum_size = Vector2.ONE * diameter
		timeline.custom_minimum_size = Vector2(88, 26)
		preroll_bar.size = Vector2(width, frame.size.y)
		preroll_bar.global_position = Vector2(frame.position.x - preroll_bar.size.x - CARD_GAP, frame.position.y)
	else:
		countdown_ring.custom_minimum_size = Vector2(26, 26)
		timeline.custom_minimum_size = Vector2(140, 22)
		var view := get_viewport().get_visible_rect().size
		var width := minf(196.0, view.x - 2.0 * EDGE_INSET)
		preroll_bar.size = Vector2(width, STRIP_HEIGHT)
		# Tight left margin: dock just under CV+ ASSIST, never over subtitles.
		var top := frame.position.y - STRIP_HEIGHT - STRIP_GAP
		if is_instance_valid(assist_panel):
			top = assist_panel.get_global_rect().end.y + CARD_GAP
		preroll_bar.global_position = Vector2(
			clampf(EDGE_INSET, EDGE_INSET, view.x - EDGE_INSET - width),
			clampf(top, 50.0, view.y - 120.0)
		)


func _process(delta: float) -> void:
	_visual_accum += delta
	if _visual_accum < 0.033:
		return
	_visual_accum = 0.0
	if is_instance_valid(mic_db_label) and is_instance_valid(mic_meter) and mic_meter.visible:
		# Same authoritative peak drives both the segments and this label.
		var db := mic_meter.display_db()
		if db > ModConfig.dead_mic_threshold_db and is_instance_valid(warning_toast) and warning_toast.visible:
			_hide_toast()
		if mic_meter.clipping:
			mic_db_label.text = "CLIP!"
			mic_db_label.add_theme_color_override("font_color", AeroTheme.RED_WARN)
		elif db <= -55.0:
			mic_db_label.text = "SILENT"
			mic_db_label.add_theme_color_override("font_color", Color(0.64, 0.76, 0.86, 0.72))
		elif db > -3.0:
			mic_db_label.text = "HOT"
			mic_db_label.add_theme_color_override("font_color", AeroTheme.RED_WARN)
		elif db > -12.0:
			mic_db_label.text = "GOOD"
			mic_db_label.add_theme_color_override("font_color", AeroTheme.GREEN_OK)
		else:
			mic_db_label.text = "LOW"
			mic_db_label.add_theme_color_override("font_color", AeroTheme.CYAN_BRIGHT)

	if _toast_auto_hide_timer > 0.0:
		_toast_auto_hide_timer -= delta
		if _toast_auto_hide_timer <= 0.0:
			_hide_toast()

	_update_docked_preroll_bar()

	var pre_roll: PreRollController = ModInjector.pre_roll if is_instance_valid(ModInjector) else null
	if is_instance_valid(pre_roll):
		if pre_roll.state == PreRollController.State.PREROLL:
			var rem := pre_roll.get_preroll_remaining()
			var tot := maxf(0.01, pre_roll.configured_preroll_sec)
			if is_instance_valid(countdown_ring):
				countdown_ring.set_countdown(rem, tot)
			if is_instance_valid(timeline):
				timeline.set_phase_preroll(rem, tot)
			if is_instance_valid(bar_state_title):
				bar_state_title.text = "READY"
				bar_state_title.add_theme_color_override("font_color", AeroTheme.CYAN_BRIGHT)
			if is_instance_valid(bar_state_sub):
				bar_state_sub.text = "%.2fs" % rem
			if is_instance_valid(subtitle_cue) and is_instance_valid(cue_label) and ModConfig.show_countdown_ring:
				subtitle_cue.visible = true
				subtitle_cue.modulate.a = 1.0
				cue_label.text = "GET READY  —  %d" % maxi(1, int(ceil(rem)))
				cue_label.add_theme_color_override("font_color", Color.WHITE)
			if is_instance_valid(adr_overlay) and adr_overlay.visible:
				adr_overlay.set_progress(1.0 - rem / tot)
		elif _go_cue_timer > 0.0:
			_go_cue_timer -= delta
			if _go_cue_timer <= 0.0 and is_instance_valid(subtitle_cue):
				subtitle_cue.visible = false
		elif pre_roll.state == PreRollController.State.RECORDING:
			if is_instance_valid(warning_toast) and warning_toast.visible:
				_hide_toast()
			if is_instance_valid(rec_dot):
				rec_dot.visible = true
			if is_instance_valid(countdown_ring):
				countdown_ring.set_recording()
			if is_instance_valid(timeline):
				timeline.set_phase_recording()
			if is_instance_valid(bar_state_title):
				bar_state_title.text = "LIVE"
				bar_state_title.add_theme_color_override("font_color", AeroTheme.RED_WARN)
			if is_instance_valid(bar_state_sub):
				bar_state_sub.text = "Auto-trim"
			# Fade the center GO/countdown cue out over 0.2s once recording begins.
			if not _go_faded and is_instance_valid(subtitle_cue) and subtitle_cue.visible:
				_go_faded = true
				var tween := create_tween()
				tween.tween_property(subtitle_cue, "modulate:a", 0.0, 0.2)
				tween.tween_callback(func() -> void:
					if is_instance_valid(subtitle_cue):
						subtitle_cue.visible = false
				)
			if is_instance_valid(status_pill):
				status_pill.text = "Recording — auto-trim armed"


func _on_preroll_started(seconds: float) -> void:
	_go_cue_timer = 0.0
	_go_faded = false
	_hide_toast()
	if is_instance_valid(rec_dot):
		rec_dot.visible = false
	if is_instance_valid(mic_meter):
		mic_meter.clear_take_peak()
	if is_instance_valid(status_pill):
		status_pill.text = "Pre-roll %.2fs" % seconds
	if ModConfig.preroll_visual_style != "Classic Countdown" and is_instance_valid(adr_overlay):
		adr_overlay.begin()
	if is_instance_valid(countdown_ring):
		countdown_ring.set_countdown(seconds, seconds)
	if is_instance_valid(timeline):
		timeline.set_phase_preroll(seconds, seconds)


func _on_preroll_finished() -> void:
	_go_cue_timer = 0.55
	if is_instance_valid(adr_overlay):
		adr_overlay.go()
	if is_instance_valid(countdown_ring):
		countdown_ring.set_go_flash()
	if is_instance_valid(timeline):
		timeline.trigger_go()
	if is_instance_valid(bar_state_title):
		bar_state_title.text = "GO!"
		bar_state_title.add_theme_color_override("font_color", AeroTheme.GREEN_OK)
	if is_instance_valid(bar_state_sub):
		bar_state_sub.text = "Speak now"
	if is_instance_valid(subtitle_cue) and is_instance_valid(cue_label) and ModConfig.show_countdown_ring:
		subtitle_cue.visible = true
		cue_label.text = "GO!"
		cue_label.add_theme_color_override("font_color", AeroTheme.GREEN_OK)


func _on_preroll_cancelled() -> void:
	_go_cue_timer = 0.0
	_go_faded = false
	if is_instance_valid(rec_dot):
		rec_dot.visible = false
	if is_instance_valid(adr_overlay):
		adr_overlay.end()
	if is_instance_valid(subtitle_cue):
		subtitle_cue.visible = false
	if is_instance_valid(status_pill):
		status_pill.text = "Ready"
	_sync_bar_armed_state()


func _on_take_finished(recording: AudioStreamWAV) -> void:
	_go_cue_timer = 0.0
	if is_instance_valid(rec_dot):
		rec_dot.visible = false
	if is_instance_valid(adr_overlay):
		adr_overlay.end()
	if is_instance_valid(subtitle_cue):
		subtitle_cue.visible = false
	if is_instance_valid(recording):
		var peak := WavTrimmer.get_peak_db(recording)
		if is_instance_valid(mic_meter):
			mic_meter.set_take_peak(peak)
		if peak < ModConfig.dead_mic_threshold_db:
			status_pill.text = "⚠ Silent Take"
		elif peak > -1.0:
			status_pill.text = "⚠ Clipped • Peak %d dB" % roundi(peak)
		else:
			status_pill.text = "✓ Trimmed %.2fs • Peak %d dB" % [recording.get_length(), roundi(peak)]
	_refresh_live_score()
	_sync_bar_armed_state()


func _on_dead_mic(peak_db: float) -> void:
	# A finished take with real audio overrides any stale live-meter silence.
	if is_instance_valid(mic_meter) and mic_meter.current_db > ModConfig.dead_mic_threshold_db:
		_hide_toast()
		return
	if is_instance_valid(toast_label):
		toast_label.text = "⚠ No mic audio detected! (%.0f dB)" % peak_db
	if is_instance_valid(warning_toast):
		warning_toast.visible = true
	if is_instance_valid(assist_panel):
		assist_panel.reset_size()
	_toast_auto_hide_timer = 6.0


func _hide_toast() -> void:
	_toast_auto_hide_timer = 0.0
	if is_instance_valid(warning_toast):
		warning_toast.visible = false
	if is_instance_valid(assist_panel):
		assist_panel.reset_size()


func _is_dub_hotkey_blocked() -> bool:
	if _gameplay_mode != "dub" or not is_instance_valid(_gameplay_root) or not _gameplay_root.is_inside_tree():
		return true
	if is_instance_valid(ModInjector) and ModInjector.is_settings_open():
		return true
	var focus_owner := get_viewport().gui_get_focus_owner()
	if focus_owner is LineEdit or focus_owner is TextEdit:
		return true
	for overlay_name in ["Exit", "Settings", "LoadLastSessionPrompt"]:
		var ov := _gameplay_root.find_child(overlay_name, true, false) as CanvasItem
		if is_instance_valid(ov) and ov.visible:
			return true
	return false


func _trigger_cv_button(btn: Node) -> bool:
	if not is_instance_valid(btn):
		return false
	if btn is CanvasItem and not (btn as CanvasItem).is_visible_in_tree():
		return false
	if "enabled" in btn and not bool(btn.get("enabled")):
		return false
	if btn.has_signal("button_clicked"):
		btn.emit_signal("button_clicked")
		return true
	if btn is BaseButton and not (btn as BaseButton).disabled:
		(btn as BaseButton).pressed.emit()
		return true
	return false


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.is_echo():
		return
	if _is_dub_hotkey_blocked():
		return

	if ke.keycode == KEY_SPACE:
		var btn_stop_rec := _gameplay_root.find_child("BtnStopRecord", true, false)
		var btn_rec := _gameplay_root.find_child("BtnRecord", true, false)
		var btn_begin := _gameplay_root.find_child("BtnBegin", true, false)
		if _trigger_cv_button(btn_stop_rec) or _trigger_cv_button(btn_rec) or _trigger_cv_button(btn_begin):
			get_viewport().set_input_as_handled()
	elif ke.keycode == KEY_R:
		var btn_stop_listen := _gameplay_root.find_child("BtnStopListening", true, false)
		var btn_hear_again := _gameplay_root.find_child("BtnHearAgain", true, false)
		if _trigger_cv_button(btn_stop_listen) or _trigger_cv_button(btn_hear_again):
			get_viewport().set_input_as_handled()
	elif ke.keycode == KEY_BACKSPACE:
		var btn_stop_rec := _gameplay_root.find_child("BtnStopRecord", true, false)
		if _trigger_cv_button(btn_stop_rec):
			get_viewport().set_input_as_handled()
		else:
			var btn_rec := _gameplay_root.find_child("BtnRecord", true, false)
			if _trigger_cv_button(btn_rec):
				get_viewport().set_input_as_handled()
