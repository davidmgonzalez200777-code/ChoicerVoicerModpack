extends Node

signal config_changed
signal theme_changed
signal stats_changed

const CONFIG_PATH := "user://cv_plus_config.cfg"
const FX := preload("res://mods/cv_plus/audio/VoiceFxProcessor.gd")
const VISUAL_STYLES := ["Classic Countdown", "Hollywood ADR Streamer", "Both"]
const HUD_LAYOUTS := ["Default Left", "Facecam Top-Left Safe", "Start Collapsed"]
const SLOW_MO_SPEEDS := [0.60, 0.75, 0.85]
const FACE_CAM_SAFE_HEIGHT := 220.0

var config_path := CONFIG_PATH
var theme_name := "Aero Cyan":
	set(value):
		var selected := value if value in AeroTheme.NAMES else "Aero Cyan"
		if theme_name == selected:
			return
		theme_name = selected
		AeroTheme.set_palette(theme_name)
		theme_changed.emit()
var hud_layout_preset := "Default Left"
var preroll_visual_style := "Classic Countdown"
var ghost_guide_enabled := false
var ghost_guide_db := -14.0
var auto_level_enabled := true
var voice_safety_limiter := true
var voice_safety_ceiling_db := -2.0
var fx_preset := "Clean"
var use_advanced_scoring := true
var slow_mo_speed := 0.75
var input_device: String = ""
var _stats: Dictionary = {}
var _save_pending: bool = false
var _save_wait: float = 0.0

var enabled := true
var preroll_seconds := 1.5
var postroll_seconds := 0.25
var latency_offset_ms := 0.0
var fade_in_ms := 6.0
var metronome_audio_enabled := false
var clamp_to_clip_length_dub := true

var use_aero_scroller := true
var favorite_packs: Array[String] = []
var recent_packs: Array[String] = []
var hover_sfx_enabled := true

var show_assist_hud := true
var show_waveform_timeline := true
var show_countdown_ring := true
var show_mic_meter := true
var show_hotkey_bar := true
var dead_mic_threshold_db := -50.0


func _ready() -> void:
	load_config()
	AeroTheme.set_palette(theme_name)
	apply_input_device()


## Applies the saved input device when the OS still exposes it. Returns false
## when the name is stale so the UI can fall back to the current default.
func apply_input_device() -> bool:
	if input_device.is_empty():
		return false
	if not AudioServer.get_input_device_list().has(input_device):
		return false
	AudioServer.input_device = input_device
	return true


func load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(config_path) != OK:
		save_config()
		return
	theme_name = str(cfg.get_value("ui_hud", "theme_name", "Aero Cyan"))
	hud_layout_preset = str(cfg.get_value("ui_hud", "hud_layout_preset", "Default Left"))
	if hud_layout_preset not in HUD_LAYOUTS:
		hud_layout_preset = HUD_LAYOUTS[0]
	preroll_visual_style = str(cfg.get_value("preroll", "visual_style", "Classic Countdown"))
	if preroll_visual_style not in VISUAL_STYLES:
		preroll_visual_style = VISUAL_STYLES[0]
	ghost_guide_enabled = bool(cfg.get_value("studio", "ghost_guide_enabled", false))
	ghost_guide_db = clampf(float(cfg.get_value("studio", "ghost_guide_db", -14.0)), -36.0, -6.0)
	auto_level_enabled = bool(cfg.get_value("studio", "auto_level_enabled", true))
	voice_safety_limiter = bool(cfg.get_value("studio", "voice_safety_limiter", true))
	voice_safety_ceiling_db = clampf(float(cfg.get_value("studio", "voice_safety_ceiling_db", -2.0)), -6.0, -0.5)
	fx_preset = str(cfg.get_value("studio", "fx_preset", "Clean"))
	if fx_preset not in FX.PRESETS:
		fx_preset = "Clean"
	use_advanced_scoring = bool(cfg.get_value("studio", "use_advanced_scoring", true))
	slow_mo_speed = float(cfg.get_value("studio", "slow_mo_speed", 0.75))
	if slow_mo_speed not in SLOW_MO_SPEEDS:
		slow_mo_speed = 0.75
	var saved: Variant = cfg.get_value("progress", "packs", {})
	_stats = saved if saved is Dictionary else {}
	enabled = bool(cfg.get_value("preroll", "enabled", true))
	preroll_seconds = clampf(float(cfg.get_value("preroll", "preroll_seconds", 1.5)), 0.0, 3.0)
	postroll_seconds = clampf(float(cfg.get_value("preroll", "postroll_seconds", 0.25)), 0.0, 0.75)
	latency_offset_ms = clampf(float(cfg.get_value("preroll", "latency_offset_ms", 0.0)), -250.0, 250.0)
	fade_in_ms = clampf(float(cfg.get_value("preroll", "fade_in_ms", 6.0)), 0.0, 50.0)
	metronome_audio_enabled = bool(cfg.get_value("preroll", "metronome_audio_enabled", false))
	clamp_to_clip_length_dub = bool(cfg.get_value("preroll", "clamp_to_clip_length_dub", true))
	use_aero_scroller = bool(cfg.get_value("ui_scroller", "use_aero_scroller", true))
	favorite_packs = _array_string(cfg.get_value("ui_scroller", "favorite_packs", []))
	recent_packs = _array_string(cfg.get_value("ui_scroller", "recent_packs", []))
	hover_sfx_enabled = bool(cfg.get_value("ui_scroller", "hover_sfx_enabled", true))
	show_assist_hud = bool(cfg.get_value("ui_hud", "show_assist_hud", true))
	show_waveform_timeline = bool(cfg.get_value("ui_hud", "show_waveform_timeline", true))
	show_countdown_ring = bool(cfg.get_value("ui_hud", "show_countdown_ring", true))
	show_mic_meter = bool(cfg.get_value("ui_hud", "show_mic_meter", true))
	show_hotkey_bar = bool(cfg.get_value("ui_hud", "show_hotkey_bar", true))
	dead_mic_threshold_db = float(cfg.get_value("ui_hud", "dead_mic_threshold_db", -50.0))
	input_device = str(cfg.get_value("studio", "input_device", ""))


## Coalesce progress writes so Stop Recording / scene exit never block on disk.
func request_save() -> void:
	_save_pending = true
	_save_wait = 0.5
	set_process(true)


func _process(delta: float) -> void:
	if not _save_pending:
		return
	_save_wait -= delta
	if _save_wait <= 0.0:
		_save_pending = false
		save_config(false)
		set_process(false)


func save_config(notify: bool = true) -> void:
	_save_pending = false
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(config_path):
		cfg.load(config_path)
	cfg.set_value("ui_hud", "theme_name", theme_name)
	cfg.set_value("ui_hud", "hud_layout_preset", hud_layout_preset)
	cfg.set_value("preroll", "visual_style", preroll_visual_style)
	cfg.set_value("studio", "ghost_guide_enabled", ghost_guide_enabled)
	cfg.set_value("studio", "ghost_guide_db", ghost_guide_db)
	cfg.set_value("studio", "auto_level_enabled", auto_level_enabled)
	cfg.set_value("studio", "voice_safety_limiter", voice_safety_limiter)
	cfg.set_value("studio", "voice_safety_ceiling_db", voice_safety_ceiling_db)
	cfg.set_value("studio", "fx_preset", fx_preset)
	cfg.set_value("studio", "use_advanced_scoring", use_advanced_scoring)
	cfg.set_value("studio", "slow_mo_speed", slow_mo_speed)
	cfg.set_value("progress", "packs", _stats)
	cfg.set_value("preroll", "enabled", enabled)
	cfg.set_value("preroll", "preroll_seconds", preroll_seconds)
	cfg.set_value("preroll", "postroll_seconds", postroll_seconds)
	cfg.set_value("preroll", "latency_offset_ms", latency_offset_ms)
	cfg.set_value("preroll", "fade_in_ms", fade_in_ms)
	cfg.set_value("preroll", "metronome_audio_enabled", metronome_audio_enabled)
	cfg.set_value("preroll", "clamp_to_clip_length_dub", clamp_to_clip_length_dub)
	cfg.set_value("ui_scroller", "use_aero_scroller", use_aero_scroller)
	cfg.set_value("ui_scroller", "favorite_packs", favorite_packs)
	cfg.set_value("ui_scroller", "recent_packs", recent_packs)
	cfg.set_value("ui_scroller", "hover_sfx_enabled", hover_sfx_enabled)
	cfg.set_value("ui_hud", "show_assist_hud", show_assist_hud)
	cfg.set_value("ui_hud", "show_waveform_timeline", show_waveform_timeline)
	cfg.set_value("ui_hud", "show_countdown_ring", show_countdown_ring)
	cfg.set_value("ui_hud", "show_mic_meter", show_mic_meter)
	cfg.set_value("ui_hud", "show_hotkey_bar", show_hotkey_bar)
	cfg.set_value("ui_hud", "dead_mic_threshold_db", dead_mic_threshold_db)
	cfg.set_value("studio", "input_device", input_device)
	var error := cfg.save(config_path)
	if error != OK:
		push_error("CV+: failed to save configuration (%s)" % error)
	if notify:
		config_changed.emit()


func get_pack_stats(pack_id: String) -> Dictionary:
	var data: Variant = _stats.get(pack_id)
	return data.duplicate(true) if data is Dictionary else {}


func update_progress(pack_id: String, started: bool = false, dubbed: int = 0, total: int = 0, completed: bool = false, best: float = -1.0, best_rank: String = "") -> void:
	if pack_id.is_empty():
		return
	var old := get_pack_stats(pack_id)
	var best_score := maxf(float(old.get("best_score", -1.0)), clampf(best, -1.0, 100.0))
	var old_rank := str(old.get("best_rank", ""))
	var stats := {
		"times_played": int(old.get("times_played", 0)) + int(started),
		"clips_dubbed": maxi(int(old.get("clips_dubbed", 0)), dubbed),
		"total_clips": maxi(int(old.get("total_clips", 0)), total),
		"dub_completed": completed or bool(old.get("dub_completed", false)),
		"best_score": best_score,
		"best_rank": best_rank if best >= 0.0 and not best_rank.is_empty() else old_rank,
	}
	if stats != old:
		_stats[pack_id] = stats
		request_save()
		stats_changed.emit()


func set_preroll(value: float) -> void:
	preroll_seconds = clampf(snappedf(value, 0.25), 0.0, 3.0)
	save_config()


func set_postroll(value: float) -> void:
	postroll_seconds = clampf(snappedf(value, 0.05), 0.0, 0.75)
	save_config()


func set_latency_offset(value: float) -> void:
	latency_offset_ms = clampf(value, -250.0, 250.0)
	save_config()


func set_input_device(device: String) -> void:
	input_device = device
	if not device.is_empty() and AudioServer.get_input_device_list().has(device):
		AudioServer.input_device = device
	save_config()


func is_preroll_active() -> bool:
	return enabled and preroll_seconds > 0.0


func add_recent_pack(pack_id: String) -> void:
	if pack_id.is_empty():
		return
	recent_packs.erase(pack_id)
	recent_packs.insert(0, pack_id)
	if recent_packs.size() > 15:
		recent_packs.resize(15)
	save_config()


func toggle_favorite(pack_id: String) -> void:
	if pack_id.is_empty():
		return
	if favorite_packs.has(pack_id):
		favorite_packs.erase(pack_id)
	else:
		favorite_packs.append(pack_id)
	save_config()


func _array_string(value: Variant) -> Array[String]:
	var result: Array[String] = []
	if !(value is Array or value is PackedStringArray):
		return result
	for item in value:
		result.append(str(item))
	return result
