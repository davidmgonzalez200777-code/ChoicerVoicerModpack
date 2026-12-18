class_name CountdownRing
extends Control

var progress: float = 0.0
var text_value: String = ""
var is_go_flash: bool = false
var is_recording_pulse: bool = false


func set_countdown(remaining: float, total: float) -> void:
	is_go_flash = false
	is_recording_pulse = false
	if total <= 0.001:
		progress = 0.0
		text_value = ""
	else:
		progress = clampf(1.0 - (remaining / total), 0.0, 1.0)
		text_value = str(maxi(1, int(ceil(remaining))))
	queue_redraw()


func set_go_flash() -> void:
	is_go_flash = true
	is_recording_pulse = false
	progress = 1.0
	text_value = "GO!"
	queue_redraw()


func set_armed(preroll_sec: float) -> void:
	is_go_flash = false
	is_recording_pulse = false
	progress = 0.0
	text_value = "%.1fs" % preroll_sec if preroll_sec > 0.0 else "0s"
	queue_redraw()


func set_recording() -> void:
	is_go_flash = false
	is_recording_pulse = true
	progress = 1.0
	# Single compact dot: the readable "● REC" lives once in CV+ ASSIST.
	text_value = "●"
	queue_redraw()


func _draw() -> void:
	var c := size * 0.5
	var r := maxf(10.0, minf(size.x, size.y) * 0.42)
	var track_col := Color(0.15, 0.30, 0.45, 0.42)
	var arc_col := Color(0.22, 0.82, 0.98, 0.98)
	if is_go_flash:
		arc_col = Color(0.25, 0.95, 0.55, 1.0)
	elif is_recording_pulse:
		arc_col = Color(0.98, 0.34, 0.34, 0.95)

	draw_circle(c, r - 2.0, Color(0.04, 0.10, 0.17, 0.72))
	draw_arc(c, r, 0.0, TAU, 40, track_col, 4.0)
	if progress > 0.005:
		draw_arc(c, r, -PI * 0.5, -PI * 0.5 + TAU * progress, 40, arc_col, 4.5)

	if not text_value.is_empty():
		var font := ThemeDB.fallback_font
		var font_size := 13 if text_value.length() >= 3 else 17
		var str_size := font.get_string_size(text_value, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
		var text_col := Color(0.45, 1.0, 0.68, 1.0) if is_go_flash else Color.WHITE
		draw_string(font, c + Vector2(-str_size.x * 0.5, str_size.y * 0.30), text_value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_col)
