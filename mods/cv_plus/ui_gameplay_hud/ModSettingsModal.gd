extends CanvasLayer

var calibrator: LatencyCalibrator
var _last_nonzero_preroll := 1.5
var _current_tab := 0

@onready var modal_panel: PanelContainer = %ModalPanel
@onready var tabs: HBoxContainer = %Tabs
@onready var pages: VBoxContainer = %Pages
@onready var cal_btn: Button = %CalBtn
@onready var cal_status: Label = %CalStatus
@onready var toggles := {
	%EnableMod: &"enabled",
	%UseAero: &"use_aero_scroller",
	%ShowAssistHUD: &"show_assist_hud",
	%ShowCountdownBar: &"show_countdown_ring",
	%ShowTimeline: &"show_waveform_timeline",
	%ShowMicMeter: &"show_mic_meter",
	%ShowHotkeyHints: &"show_hotkey_bar",
	%Metronome: &"metronome_audio_enabled",
	%ClampDubTail: &"clamp_to_clip_length_dub",
	%AutoLevel: &"auto_level_enabled",
	%SafetyLimiter: &"voice_safety_limiter",
	%GhostGuide: &"ghost_guide_enabled",
	%AdvancedScoring: &"use_advanced_scoring",
	%HoverSfx: &"hover_sfx_enabled",
}
@onready var choices := {
	%ThemeSelector: &"theme_name",
	%HudLayout: &"hud_layout_preset",
	%VisualStyle: &"preroll_visual_style",
	%VoiceFx: &"fx_preset",
}


func _ready() -> void:
	var viewport := get_viewport()
	var view: Vector2 = viewport.get_visible_rect().size if is_instance_valid(viewport) else Vector2(1280, 720)
	modal_panel.custom_minimum_size = Vector2(view.x * 0.84, view.y * 0.82)
	calibrator = LatencyCalibrator.new()
	add_child(calibrator)
	calibrator.beat_progressed.connect(_on_cal_beat)
	calibrator.trial_completed.connect(_on_cal_trial)
	calibrator.calibration_finished.connect(_on_cal_done)
	calibrator.calibration_failed.connect(_on_cal_fail)

	for index in tabs.get_child_count():
		tabs.get_child(index).pressed.connect(_select_tab.bind(index))
	for toggle: CheckBox in toggles:
		toggle.toggled.connect(_set_option.bind(toggles[toggle]))
	%EnablePreRoll.toggled.connect(_toggle_preroll)
	_populate(%ThemeSelector, AeroTheme.NAMES)
	_populate(%HudLayout, ModConfig.HUD_LAYOUTS)
	_populate(%VisualStyle, ModConfig.VISUAL_STYLES)
	_populate(%VoiceFx, ModConfig.FX.PRESETS)
	for speed in ["0.60x", "0.75x", "0.85x"]:
		%SlowMoSelector.add_item(speed)
	if not %SlowMoSelector.item_selected.is_connected(_on_slow_mo_selected):
		%SlowMoSelector.item_selected.connect(_on_slow_mo_selected)
	%PreRollSlider.value_changed.connect(ModConfig.set_preroll)
	%PostRollSlider.value_changed.connect(ModConfig.set_postroll)
	%LatencySlider.value_changed.connect(ModConfig.set_latency_offset)
	%GuideSlider.value_changed.connect(_set_option.bind(&"ghost_guide_db"))
	%SafetyCeiling.value_changed.connect(_set_option.bind(&"voice_safety_ceiling_db"))

	cal_btn.pressed.connect(_on_cal_btn_pressed)
	%ResetBtn.pressed.connect(_on_reset_defaults)
	%CloseTopButton.pressed.connect(_close)
	%CloseBtn.pressed.connect(_close)
	%Backdrop.gui_input.connect(_on_backdrop_input)
	ModConfig.config_changed.connect(_sync_from_config)
	ModConfig.theme_changed.connect(_apply_theme)
	%RefreshDevices.pressed.connect(_refresh_devices)
	%InputDevice.item_selected.connect(_on_device_selected)
	%TestMicBtn.pressed.connect(_on_test_mic)
	%ResetMicBtn.pressed.connect(_on_reset_mic)
	# Tab 1 mirrors of the same controls.
	%RefreshDevicesStudio.pressed.connect(_refresh_devices)
	%InputDeviceStudio.item_selected.connect(_on_device_selected)
	%LatencySliderStudio.value_changed.connect(ModConfig.set_latency_offset)
	%CalBtnStudio.pressed.connect(_on_cal_btn_pressed)
	_sync_from_config()
	_refresh_devices()
	_apply_theme()
	set_process(true)


func _populate(option: OptionButton, labels: Array) -> void:
	for title in labels:
		option.add_item(title)
	option.item_selected.connect(func(index: int) -> void:
		_set_option(option.get_item_text(index), choices[option])
	)


func _set_option(value: Variant, key: StringName) -> void:
	ModConfig.set(key, value)
	ModConfig.save_config()


func _on_slow_mo_selected(index: int) -> void:
	if index >= 0 and index < ModConfig.SLOW_MO_SPEEDS.size():
		ModConfig.slow_mo_speed = ModConfig.SLOW_MO_SPEEDS[index]
		ModConfig.save_config()


func _refresh_devices() -> void:
	var devices: PackedStringArray = AudioServer.get_input_device_list()
	var current := str(AudioServer.input_device)
	for option: OptionButton in [%InputDevice, %InputDeviceStudio]:
		if not is_instance_valid(option):
			continue
		option.clear()
		var selected := 0
		for device: String in devices:
			option.add_item(device)
			if device == current or device == ModConfig.input_device:
				selected = option.item_count - 1
		if option.item_count > 0:
			option.select(selected)
	UpdateDeviceState()


func UpdateDeviceState() -> void:
	if not is_instance_valid(%Diagnostics):
		return
	var devices: PackedStringArray = AudioServer.get_input_device_list()
	var live := MicLevelText()
	%Diagnostics.text = "Input device: %s\nDevices (%d): %s\nLive peak: %s\n%s" % [
		str(AudioServer.input_device), devices.size(), ", ".join(devices), live, _diagnostics_base(),
	]


func _diagnostics_base() -> String:
	var hooks := "Hooks: ModConfig ✓ / ModInjector ✓"
	if is_instance_valid(ModInjector):
		hooks += " / PreRoll %s" % ("ready" if is_instance_valid(ModInjector.pre_roll) else "missing")
	var bus := AudioServer.get_bus_index("Plmic")
	var mic := "Plmic bus: %s" % ("found" if bus >= 0 else "missing")
	if is_instance_valid(MicrophoneService):
		mic += " / Service: %s" % MicrophoneService.state
	return "%s\n%s\nGodot: %s\nPacks: %s\nConfig: %s\nInput enabled: %s" % [
		hooks, mic, Engine.get_version_info().get("string", "?"), FileManager.MODPACKS_VOICE,
		ModConfig.CONFIG_PATH, str(ProjectSettings.get_setting("audio/driver/enable_input", false)),
	]


func _on_device_selected(index: int) -> void:
	if index < 0 or index >= %InputDevice.item_count:
		return
	var device: String = %InputDevice.get_item_text(index)
	for option: OptionButton in [%InputDevice, %InputDeviceStudio]:
		if is_instance_valid(option) and option.selected != index:
			option.select(index)
	ModConfig.set_input_device(device)
	_on_test_mic()
	%Diagnostics.text = "Selected input: %s\n%s" % [device, _diagnostics_base()]


func _on_test_mic() -> void:
	if not is_instance_valid(MicrophoneService):
		return
	if MicrophoneService.state == MicrophoneService.STATE.OFF:
		MicrophoneService.warmup()
	elif MicrophoneService.state != MicrophoneService.STATE.RECORDING:
		MicrophoneService.warmup()
	ModInjector.print_mic_diagnostics()


func _on_reset_mic() -> void:
	if is_instance_valid(MicrophoneService):
		MicrophoneService.reset()
	AudioServer.input_device = ModConfig.input_device if ModConfig.input_device != "" else AudioServer.input_device
	%Diagnostics.text = "Microphone reset.\n" + _diagnostics_base()


func _process(_delta: float) -> void:
	if not is_inside_tree() or not is_instance_valid(%Diagnostics):
		return
	var level_text := MicLevelText()
	%TestMicDb.text = level_text
	if is_instance_valid(%TestMicDbStudio):
		%TestMicDbStudio.text = level_text
	UpdateDeviceState()


func MicLevelText() -> String:
	var reading: Dictionary = ModInjector.mic_level_reading() if is_instance_valid(ModInjector) else {}
	var peak := float(reading.get("peak_db", -80.0))
	if peak > -1.0:
		return "CLIP! %+.0f dB" % peak
	if peak <= -55.0:
		return "SILENT"
	if peak > -12.0:
		return "GOOD %+.0f dB" % peak
	if peak > -36.0:
		return "OK %+.0f dB" % peak
	return "LOW %+.0f dB" % peak


func _toggle_preroll(enabled: bool) -> void:
	ModConfig.set_preroll(_last_nonzero_preroll if enabled else 0.0)


func _sync_from_config() -> void:
	# Programmatic updates must never trigger a second config save.
	if ModConfig.preroll_seconds > 0.0:
		_last_nonzero_preroll = ModConfig.preroll_seconds
	%EnablePreRoll.set_pressed_no_signal(ModConfig.preroll_seconds > 0.0)
	for toggle: CheckBox in toggles:
		toggle.set_pressed_no_signal(ModConfig.get(toggles[toggle]))
	for option: OptionButton in choices:
		var selected := str(ModConfig.get(choices[option]))
		for index in option.item_count:
			if option.get_item_text(index) == selected:
				option.select(index)
				break
	for index in ModConfig.SLOW_MO_SPEEDS.size():
		if is_equal_approx(ModConfig.SLOW_MO_SPEEDS[index], ModConfig.slow_mo_speed):
			%SlowMoSelector.select(index)
			break
	UpdateDeviceState()

	%PreRollSlider.set_value_no_signal(ModConfig.preroll_seconds)
	%PostRollSlider.set_value_no_signal(ModConfig.postroll_seconds)
	%LatencySlider.set_value_no_signal(ModConfig.latency_offset_ms)
	%LatencySliderStudio.set_value_no_signal(ModConfig.latency_offset_ms)
	%GuideSlider.set_value_no_signal(ModConfig.ghost_guide_db)
	%PreRollVal.text = "%.2f s" % ModConfig.preroll_seconds
	%PostRollVal.text = "%.2f s" % ModConfig.postroll_seconds
	%LatencyVal.text = "%+d ms" % roundi(ModConfig.latency_offset_ms)
	%LatencyValStudio.text = "%+d ms" % roundi(ModConfig.latency_offset_ms)
	%GuideVal.text = "%d dB" % roundi(ModConfig.ghost_guide_db)
	%SafetyCeiling.set_value_no_signal(ModConfig.voice_safety_ceiling_db)
	%SafetyCeilingVal.text = "%.1f dB" % ModConfig.voice_safety_ceiling_db
	match ModConfig.hud_layout_preset:
		"Facecam Top-Left Safe":
			%LayoutHint.text = "Keeps the top-left 220 pixels free for your webcam."
		"Start Collapsed":
			%LayoutHint.text = "The assist panel starts collapsed."
		_:
			%LayoutHint.text = "The assist panel sits below the CV+ button."


func _select_tab(index: int) -> void:
	if index != _current_tab and calibrator.is_running():
		_cancel_calibration()
	_current_tab = index
	for i in tabs.get_child_count():
		pages.get_child(i).visible = i == index
		AeroTheme.apply_gloss_button(tabs.get_child(i), i == index)


func _apply_theme() -> void:
	AeroTheme.apply_text(modal_panel)
	var outer := AeroTheme.glass(AeroTheme.GLASS_PANEL, AeroTheme.CYAN, 16, 2)
	outer.set_content_margin_all(24)
	modal_panel.add_theme_stylebox_override("panel", outer)
	AeroTheme.apply_sheen(modal_panel)
	var inner := AeroTheme.glass(AeroTheme.GLASS_SUB, AeroTheme.CYAN_SOFT, 12, 1)
	inner.set_content_margin_all(16)
	for page in pages.get_children():
		for card in page.get_children():
			card.add_theme_stylebox_override("panel", inner)
	var status := AeroTheme.glass(AeroTheme.CARD_BASE, AeroTheme.CYAN_SOFT, 10, 1)
	status.set_content_margin_all(8)
	%StatusBox.add_theme_stylebox_override("panel", status)
	%Title.add_theme_color_override("font_color", AeroTheme.TEXT)
	for label in [%TimingTitle, %VoiceTitle, %AppearanceTitle, %OverlayTitle, %MicTitle, %CalTitle,
			%PreRollVal, %PostRollVal, %LatencyVal, %GuideVal, %DiagnosticsTitle, %SlowMoLabel,
			%InputDeviceLabel, %MicLatencyLabel, %MicDeviceStudioLabel, %SafetyCeilingLabel]:
		label.add_theme_color_override("font_color", AeroTheme.ACCENT)
	for label in [%BeepHint, %GuideHint, %LayoutHint, %AdrHint, %MicHint, %LatencyHint, %CalDesc, %SaveHint, %Diagnostics]:
		label.add_theme_color_override("font_color", AeroTheme.MUTED)
	AeroTheme.apply_gloss_button(%CloseTopButton)
	AeroTheme.apply_gloss_button(%ResetBtn)
	AeroTheme.apply_gloss_button(%CloseBtn, true)
	AeroTheme.apply_gloss_button(cal_btn, not calibrator.is_running())
	AeroTheme.apply_gloss_button(%RefreshDevices)
	AeroTheme.apply_gloss_button(%TestMicBtn, true)
	AeroTheme.apply_gloss_button(%ResetMicBtn)
	AeroTheme.apply_gloss_button(%InputDevice)
	AeroTheme.apply_gloss_button(%InputDeviceStudio)
	AeroTheme.apply_gloss_button(%RefreshDevicesStudio)
	AeroTheme.apply_gloss_button(%CalBtnStudio, true)
	for label: Label in [%TestMicDb, %TestMicDbStudio]:
		if is_instance_valid(label):
			label.add_theme_color_override("font_color", AeroTheme.GREEN_OK)
	_select_tab(_current_tab)
	_light_beat(0)


func _light_beat(beat: int) -> void:
	for panel in %BeatRow.get_children():
		var active: bool = panel.get_index() + 1 == beat
		var box := AeroTheme.pill(active)
		var label_color := AeroTheme.SILVER
		if active:
			label_color = AeroTheme.GREEN_OK if beat == 4 else AeroTheme.ACCENT
			box.border_color = label_color
			box.bg_color = AeroTheme.CARD_FOCUS.lerp(label_color, 0.1)
		panel.add_theme_stylebox_override("panel", box)
		panel.get_node("Lbl").add_theme_color_override("font_color", label_color)


func _on_cal_btn_pressed() -> void:
	if calibrator.is_running():
		_cancel_calibration()
		return
	var effect := MicrophoneService.audio_effect_record
	if is_instance_valid(effect) and effect.is_recording_active():
		_on_cal_fail("Stop recording before calibrating.")
		return
	_light_beat(0)
	cal_btn.text = "Cancel Calibration"
	AeroTheme.apply_gloss_button(cal_btn, false)
	cal_status.text = "Listening… Clap on beat 4."
	cal_status.add_theme_color_override("font_color", AeroTheme.ACCENT)
	calibrator.calibrate()


func _cancel_calibration() -> void:
	calibrator.cancel()
	_finish_calibration("Calibration cancelled.", AeroTheme.SILVER)


func _on_cal_beat(trial: int, beat: int, total_trials: int) -> void:
	_light_beat(beat)
	cal_status.text = "Trial %d of %d  •  Beat %d%s" % [trial, total_trials, beat, "  •  CLAP!" if beat == 4 else ""]
	cal_status.add_theme_color_override("font_color", AeroTheme.GREEN_OK if beat == 4 else AeroTheme.ACCENT)


func _on_cal_trial(trial: int, total_trials: int, offset_ms: float) -> void:
	cal_status.text = "Trial %d of %d  •  %+.0f ms" % [trial, total_trials, offset_ms]
	cal_status.add_theme_color_override("font_color", AeroTheme.ACCENT)


func _finish_calibration(message: String, color: Color) -> void:
	_light_beat(0)
	cal_btn.text = "Run 4-Beat Calibration"
	AeroTheme.apply_gloss_button(cal_btn, true)
	cal_status.text = message
	cal_status.add_theme_color_override("font_color", color)


func _on_cal_done(ms: float) -> void:
	_finish_calibration("Saved a median offset of %+.0f ms." % ms, AeroTheme.GREEN_OK)


func _on_cal_fail(message: String) -> void:
	_finish_calibration(message, AeroTheme.RED_WARN)


func _on_reset_defaults() -> void:
	if calibrator.is_running():
		_cancel_calibration()
	ModConfig.enabled = true
	ModConfig.preroll_seconds = 1.5
	ModConfig.postroll_seconds = 0.25
	ModConfig.latency_offset_ms = 0.0
	ModConfig.metronome_audio_enabled = false
	ModConfig.clamp_to_clip_length_dub = true
	ModConfig.use_aero_scroller = true
	ModConfig.show_assist_hud = true
	ModConfig.show_countdown_ring = true
	ModConfig.show_waveform_timeline = true
	ModConfig.show_mic_meter = true
	ModConfig.show_hotkey_bar = true
	ModConfig.auto_level_enabled = true
	ModConfig.voice_safety_limiter = true
	ModConfig.voice_safety_ceiling_db = -2.0
	ModConfig.use_advanced_scoring = true
	ModConfig.slow_mo_speed = 0.75
	ModConfig.hover_sfx_enabled = true
	ModConfig.ghost_guide_enabled = false
	ModConfig.ghost_guide_db = -14.0
	ModConfig.fx_preset = "Clean"
	ModConfig.hud_layout_preset = ModConfig.HUD_LAYOUTS[0]
	ModConfig.preroll_visual_style = ModConfig.VISUAL_STYLES[0]
	ModConfig.theme_name = AeroTheme.NAMES[0]
	ModConfig.save_config()


func focus_modal() -> void:
	show()


func _on_backdrop_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		get_viewport().set_input_as_handled()
		_close()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.is_echo() and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_close()


func _close() -> void:
	if calibrator.is_running():
		calibrator.cancel()
	queue_free()
