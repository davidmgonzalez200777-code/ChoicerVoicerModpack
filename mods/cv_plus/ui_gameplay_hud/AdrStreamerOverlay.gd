class_name AdrStreamerOverlay
extends Control

## Hollywood "ADR Streamer" cue. The light bar is confined to the TV video
## frame rect supplied by the host; it never reaches subtitles or panels.

var target: Control
var progress: float = 0.0
var active: bool = false
var alpha: float = 0.0
var _flash: float = 0.0


func bind(frame: Control) -> void:
	target = frame
	hide()


func begin() -> void:
	active = true
	alpha = 1.0
	progress = 0.0
	_flash = 0.0
	show()


func set_progress(value: float) -> void:
	progress = clampf(value, 0.0, 1.0)
	queue_redraw()


func go() -> void:
	progress = 1.0
	_flash = 0.45
	active = false
	queue_redraw()


func end() -> void:
	active = false
	_flash = maxf(_flash, 0.18)


func _process(delta: float) -> void:
	if not is_instance_valid(target) or not target.is_inside_tree():
		hide()
		return
	if not active and alpha <= 0.0 and _flash <= 0.0:
		hide()
		return
	var layer := get_parent() as CanvasLayer
	var layer_transform := layer.get_final_transform() if is_instance_valid(layer) else Transform2D.IDENTITY
	var to_hud := layer_transform.affine_inverse() * target.get_canvas_transform()
	var frame := to_hud * target.get_global_rect()
	if frame.size.x < 40.0 or frame.size.y < 30.0:
		hide()
		return
	global_position = frame.position
	size = frame.size
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta)
	elif not active:
		alpha = maxf(0.0, alpha - delta / 0.18)
	if alpha <= 0.0 and _flash <= 0.0:
		hide()
		return
	show()
	queue_redraw()


func _draw() -> void:
	if size.x <= 8.0 or size.y <= 8.0:
		return
	var a := alpha if active else maxf(alpha, clampf(_flash / 0.18, 0.0, 1.0))
	if a <= 0.001:
		return
	var x := clampf(progress * size.x, 0.0, size.x)
	var col := Color(0.55, 0.96, 1.0, 0.92 * a)
	# Wide soft glow, then the crisp cyan/white core.
	for i in [18.0, 10.0, 5.0]:
		draw_rect(Rect2(x - i * 0.5, 0.0, i, size.y), Color(col.r, col.g, col.b, 0.12 * a), true)
	draw_rect(Rect2(x - 2.0, 0.0, 4.0, size.y), Color(0.35, 0.86, 1.0, 0.85 * a))
	draw_rect(Rect2(x - 0.75, 0.0, 1.5, size.y), Color(1.0, 1.0, 1.0, 0.95 * a))
	var head_y := size.y * 0.5
	draw_circle(Vector2(x, head_y), 5.0, Color(0.75, 0.98, 1.0, 0.55 * a))
	if _flash > 0.0:
		var edge := clampf(_flash / 0.45, 0.0, 1.0)
		draw_rect(Rect2(size.x - 5.0, 0.0, 5.0, size.y), Color(0.65, 1.0, 0.78, 0.55 * edge))
		draw_rect(Rect2(0.0, 0.0, size.x, size.y), Color(0.55, 1.0, 0.8, 0.14 * edge), false, 2.0)
