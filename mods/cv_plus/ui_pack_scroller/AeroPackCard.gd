class_name AeroPackCard
extends PanelContainer

signal favorite_clicked(pack_id: String)
signal card_clicked(index: int, is_double_click: bool)

const TITLE_FADE := preload("res://mods/cv_plus/ui_pack_scroller/TitleFade.gdshader")
const Analyzer := preload("res://mods/cv_plus/audio/VoiceScoreAnalyzer.gd")

var pack_index: int = 0
var pack_id: String = ""
var title: String = ""
var focused: bool = false
var previewing: bool = false
var _dub := false
var _meta_text := ""
var _eq_t := 0.0

var _style_normal: StyleBoxFlat
var _style_focus: StyleBoxFlat
var _thumb_style: StyleBoxFlat
var _marquee: Tween

@onready var sheen: ColorRect = $Sheen
@onready var thumb_frame: PanelContainer = $Margin/HBox/ThumbFrame
@onready var icon_rect: TextureRect = $Margin/HBox/ThumbFrame/Icon
@onready var fallback_badge: Label = $Margin/HBox/ThumbFrame/FallbackBadge
@onready var title_clip: Control = $Margin/HBox/InfoVBox/TitleClip
@onready var title_label: Label = $Margin/HBox/InfoVBox/TitleClip/Title
@onready var meta_label: Label = $Margin/HBox/InfoVBox/MetaRow/Meta
@onready var progress: Label = $Margin/HBox/InfoVBox/MetaRow/Progress
@onready var favorite_btn: Button = $Margin/HBox/Favorite


func _ready() -> void:
	ModConfig.theme_changed.connect(_apply_theme)
	ModConfig.stats_changed.connect(_refresh_progress)
	_apply_theme()
	if is_instance_valid(favorite_btn) and not favorite_btn.pressed.is_connected(_on_favorite_pressed):
		favorite_btn.pressed.connect(_on_favorite_pressed)
	if is_instance_valid(title_clip) and not title_clip.resized.is_connected(_refresh_title_mode):
		title_clip.resized.connect(_refresh_title_mode)


func _apply_theme() -> void:
	_style_normal = AeroTheme.glass(AeroTheme.CARD_BASE, AeroTheme.CYAN_SOFT, 13, 1)
	_style_focus = AeroTheme.glow_focus(13)
	_thumb_style = AeroTheme.glass(AeroTheme.GLASS_SUB, AeroTheme.CYAN_SOFT, 8, 1)
	thumb_frame.add_theme_stylebox_override("panel", _thumb_style)
	fallback_badge.add_theme_color_override("font_color", AeroTheme.ACCENT)
	meta_label.add_theme_color_override("font_color", AeroTheme.MUTED)
	_refresh_star()
	_refresh_progress()
	set_focus(focused)


func _refresh_star() -> void:
	var is_fav := ModConfig.favorite_packs.has(pack_id)
	favorite_btn.text = "★" if is_fav else "☆"
	favorite_btn.add_theme_color_override("font_color", AeroTheme.GOLD if is_fav else AeroTheme.MUTED)
	favorite_btn.add_theme_color_override("font_hover_color", AeroTheme.GOLD)
	favorite_btn.add_theme_color_override("font_pressed_color", AeroTheme.GOLD)


func _refresh_progress() -> void:
	progress.hide()
	if pack_id.is_empty() or not favorite_btn.visible:
		return
	var stats := ModConfig.get_pack_stats(pack_id)
	var complete := _dub and bool(stats.get("dub_completed", false))
	var dubbed := int(stats.get("clips_dubbed", 0))
	var total := int(stats.get("total_clips", 0))
	var best := float(stats.get("best_score", -1.0))
	if complete:
		progress.text = "✓ DUBBED"
	elif _dub and dubbed > 0 and total > 0:
		progress.text = "%d/%d" % [dubbed, total]
	elif not _dub and best >= 0.0:
		var rank := str(stats.get("best_rank", ""))
		if rank.is_empty():
			rank = Analyzer.rank_for(best)
		progress.text = "Best: %s (%d%%)" % [rank, roundi(best)]
	else:
		return
	var color := AeroTheme.GOLD if complete or not _dub else AeroTheme.ACCENT
	var pill := AeroTheme.glass(AeroTheme.GLASS_SUB, Color(color, 0.62), 7, 1)
	pill.shadow_size = 0
	pill.content_margin_left = 6
	pill.content_margin_right = 6
	progress.add_theme_stylebox_override("normal", pill)
	progress.add_theme_color_override("font_color", color)
	progress.show()


func configure(index: int, entry: Dictionary) -> void:
	pack_index = index
	pack_id = str(entry.get("id", ""))
	_dub = bool(entry.get("dub", false))
	title = str(entry.get("title", "Pack")).replace("\r", "").replace("\n", " ")

	if is_instance_valid(title_label):
		title_label.text = title

	_meta_text = str(entry.get("meta_line", ""))
	if is_instance_valid(meta_label):
		meta_label.text = _meta_text

	var tex: Texture2D = entry.get("icon", null) as Texture2D
	if is_instance_valid(icon_rect):
		icon_rect.texture = tex
	if is_instance_valid(fallback_badge):
		fallback_badge.visible = not is_instance_valid(tex)
		fallback_badge.text = "ALL" if bool(entry.get("is_all_packs", false)) else "CV+"

	if is_instance_valid(favorite_btn):
		favorite_btn.visible = not bool(entry.get("is_all_packs", false))
		_refresh_star()
		_refresh_progress()

	set_focus(focused)
	call_deferred("_refresh_title_mode")


## A subtle animated equalizer rides the meta line while 🔊 preview plays.
func _process(delta: float) -> void:
	if not previewing or not is_instance_valid(meta_label):
		if is_instance_valid(meta_label) and meta_label.text != _meta_text:
			meta_label.text = _meta_text
		return
	_eq_t += delta
	if _eq_t < 0.12:
		return
	_eq_t = 0.0
	const BARS := ["▁▂▃", "▃▅▇", "▆▄▂", "▂▄▆"]
	var frame := int(Time.get_ticks_msec() / 120) % BARS.size()
	meta_label.text = "♪" + str(BARS[frame]) + "  " + _meta_text


func _refresh_title_mode() -> void:
	if not is_instance_valid(title_label) or not is_instance_valid(title_clip):
		return
	if _marquee:
		_marquee.kill()
		_marquee = null
		title_label.material = null
	title_label.position = Vector2.ZERO
	if title_clip.size.x <= 8.0:
		return

	# TitleClip ends before the star. Wrap at whole words inside that space.
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD if focused else TextServer.AUTOWRAP_WORD_SMART
	title_label.max_lines_visible = 2
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_WORD_ELLIPSIS
	title_label.clip_text = true
	title_label.size = title_clip.size
	if not focused:
		return

	var font := title_label.get_theme_font("font")
	var fsize := title_label.get_theme_font_size("font_size")
	# Check both dimensions: a single unbreakable word may be wider than the clip.
	var wrapped := font.get_multiline_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, title_clip.size.x, fsize)
	if wrapped.x <= title_clip.size.x and wrapped.y <= title_clip.size.y and title_label.get_line_count() <= 2:
		return

	title_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	title_label.max_lines_visible = -1
	title_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	title_label.clip_text = false
	title_label.size.x = ceilf(font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x) + 4.0
	var overflow := title_label.size.x - title_clip.size.x
	if overflow <= 0.0:
		return

	# Fade only the edges with text beyond them, keeping both ends readable.
	var fade := ShaderMaterial.new()
	fade.shader = TITLE_FADE
	title_label.material = fade
	_scroll_title(0.0)
	var duration := overflow / 34.0
	_marquee = create_tween().set_loops()
	_marquee.tween_interval(0.75)
	_marquee.tween_method(_scroll_title, 0.0, overflow, duration)
	_marquee.tween_interval(0.9)
	_marquee.tween_method(_scroll_title, overflow, 0.0, duration)


func _scroll_title(offset: float) -> void:
	title_label.position.x = -offset
	var right := offset + title_clip.size.x
	title_label.material.set_shader_parameter("visible_range", Vector3(offset, right, title_label.size.x))


func set_focus(value: bool) -> void:
	var changed := focused != value
	focused = value
	if is_instance_valid(_style_focus) and is_instance_valid(_style_normal):
		add_theme_stylebox_override("panel", _style_focus if focused else _style_normal)
	if is_instance_valid(sheen):
		sheen.color = Color(AeroTheme.SHEEN, 0.13 if focused else 0.06)
	if is_instance_valid(title_label):
		title_label.add_theme_color_override("font_color", AeroTheme.TEXT if focused else AeroTheme.SILVER)
	if changed:
		_refresh_title_mode()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
		card_clicked.emit(pack_index, true)


func _on_favorite_pressed() -> void:
	if not pack_id.is_empty():
		favorite_clicked.emit(pack_id)
