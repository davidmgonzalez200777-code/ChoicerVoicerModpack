class_name WaveformTimeline
extends Control

enum Phase { ARMED, PREROLL, GO, RECORDING }

var preroll_sec: float = 1.5
var preroll_elapsed: float = 0.0
var phase: Phase = Phase.ARMED
var _go_flash_timer: float = 0.0
var _redraw_accum: float = 0.0


func set_timings(pre: float, _clip_dur: float = 0.0) -> void:
	preroll_sec = maxf(0.0, pre)
	preroll_elapsed = 0.0
	queue_redraw()


func set_phase_armed(pre: float) -> void:
	preroll_sec = maxf(0.0, pre)
	preroll_elapsed = 0.0
	phase = Phase.ARMED
	_go_flash_timer = 0.0
	queue_redraw()


func set_phase_preroll(remaining: float, total: float) -> void:
	preroll_sec = maxf(0.01, total)
	preroll_elapsed = clampf(total - remaining, 0.0, preroll_sec)
	phase = Phase.PREROLL
	queue_redraw()


func trigger_go() -> void:
	phase = Phase.GO
	_go_flash_timer = 0.45
	preroll_elapsed = preroll_sec
	queue_redraw()


func set_phase_recording() -> void:
	if phase != Phase.GO:
		phase = Phase.RECORDING
	preroll_elapsed = preroll_sec
	queue_redraw()


func _process(delta: float) -> void:
	_redraw_accum += delta
	if _redraw_accum < 0.033:
		return
	_redraw_accum = 0.0
	if _go_flash_timer > 0.0:
		_go_flash_timer -= delta
		if _go_flash_timer <= 0.0 and phase == Phase.GO:
			phase = Phase.RECORDING
		queue_redraw()


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	if rect.size.x < 24.0 or rect.size.y < 18.0:
		return

	var font := ThemeDB.fallback_font
	var pad := 6.0
	var track := Rect2(pad, 2.0, rect.size.x - pad * 2.0, rect.size.y - 4.0)

	# Lead-in zone background
	var fill_col := Color(0.05, 0.14, 0.24, 0.88)
	if phase == Phase.GO:
		fill_col = Color(0.08, 0.30, 0.22, 0.92)
	draw_rect(track, fill_col)

	var frac := 0.0
	if phase == Phase.PREROLL and preroll_sec > 0.001:
		frac = clampf(preroll_elapsed / preroll_sec, 0.0, 1.0)
	elif phase == Phase.GO or phase == Phase.RECORDING:
		frac = 1.0

	if frac > 0.0:
		var swept := Rect2(track.position.x, track.position.y, track.size.x * frac, track.size.y)
		var sweep_col := Color(0.22, 0.74, 0.97, 0.34)
		if phase == Phase.GO:
			sweep_col = Color(0.26, 0.94, 0.56, 0.42)
		elif phase == Phase.RECORDING:
			sweep_col = Color(0.22, 0.74, 0.97, 0.18)
		draw_rect(swept, sweep_col)

	# Beat ticks (3, 2, 1) along lead-in bar proportional to preroll_sec
	var beat_count := maxi(1, int(ceil(preroll_sec)))
	for b in range(beat_count, 0, -1):
		var norm := clampf(1.0 - float(b) / maxf(preroll_sec, 0.001), 0.04, 0.88)
		var bx := track.position.x + norm * track.size.x
		draw_line(Vector2(bx, track.position.y + 3.0), Vector2(bx, track.end.y - 3.0), Color(0.55, 0.88, 1.0, 0.40), 1.0)
		draw_string(font, Vector2(bx + 2.0, track.position.y + 13.0), str(b), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.84, 0.94, 1.0, 0.85))

	# Sweeping lead-in playhead racing to the right edge (0:00 join line)
	if phase == Phase.PREROLL:
		var head_x := track.position.x + frac * track.size.x
		draw_line(Vector2(head_x, track.position.y), Vector2(head_x, track.end.y), Color(0.38, 0.92, 1.0, 1.0), 2.5)

	# Right-edge 0:00 join playhead line (connects right into vanilla red/cyan playhead)
	var zero_col := Color(0.28, 0.98, 0.58, 1.0) if phase == Phase.GO else Color(1.0, 0.32, 0.32, 0.95)
	draw_line(Vector2(track.end.x, track.position.y), Vector2(track.end.x, track.end.y), zero_col, 2.5)
	draw_string(font, Vector2(track.end.x - 28.0, track.end.y - 4.0), "0:00", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.95, 0.98, 1.0, 0.85))

	draw_rect(track, Color(0.22, 0.74, 0.97, 0.55), false, 1.0)
