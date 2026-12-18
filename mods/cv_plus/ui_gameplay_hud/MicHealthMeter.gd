class_name MicHealthMeter
extends Control

const MIN_DB := -60.0
const MAX_DB := 0.0

var level_norm: float = 0.0
var peak_hold_norm: float = 0.0
var peak_hold_timer: float = 0.0
var current_db: float = -80.0
var peak_db: float = -80.0
var clipping: bool = false
var signal_detected: bool = false
var _retry_cooldown: float = 0.0
var _capture_held: bool = false
var _tick_accum: float = 0.0
var _take_peak_db: float = -80.0
var _use_take_peak: bool = false


## Freeze the VU on the ACTUAL finished take so the meter, peak readout and
## dead-mic alert all describe the same PCM signal.
func set_take_peak(db: float) -> void:
	_take_peak_db = db
	_use_take_peak = true
	current_db = db
	peak_db = db
	clipping = db > -1.0
	signal_detected = db > ModConfig.dead_mic_threshold_db
	level_norm = clampf(inverse_lerp(MIN_DB, MAX_DB, db), 0.0, 1.0)
	peak_hold_norm = level_norm
	peak_hold_timer = 0.0
	queue_redraw()


## Single source of truth for both the VU segments and the dB status label.
func display_db() -> float:
	return current_db


func clear_take_peak() -> void:
	_use_take_peak = false
	_take_peak_db = -80.0
	current_db = -80.0
	peak_db = -80.0
	clipping = false
	queue_redraw()


func _ready() -> void:
	custom_minimum_size = Vector2(0, 14)
	set_process(true)


func _process(delta: float) -> void:
	if _use_take_peak:
		return
	_throttle(delta)


func _throttle(delta: float) -> void:
	# 30 Hz is plenty for a VU meter and avoids a redraw every rendered frame.
	_tick_accum += delta
	if _tick_accum < 0.033:
		return
	_tick_accum = 0.0
	if not _capture_held:
		_retry_cooldown -= delta
		if _retry_cooldown <= 0.0:
			_retry_cooldown = 1.0
			_capture_held = LiveMicCapture.start()
	var reading := LiveMicCapture.sample()
	var raw_db := float(reading.get("db", -80.0))
	peak_db = float(reading.get("peak_db", -80.0))
	# One value for segments, label, peak readout and the dead-mic gate.
	signal_detected = raw_db > -58.0 or peak_db > ModConfig.dead_mic_threshold_db
	current_db = peak_db if signal_detected else -80.0
	clipping = bool(reading.get("clipping", false))
	var target_norm := clampf(inverse_lerp(MIN_DB, MAX_DB, current_db), 0.0, 1.0)
	if target_norm > level_norm:
		level_norm = lerpf(level_norm, target_norm, minf(1.0, delta * 26.0))
	else:
		level_norm = lerpf(level_norm, target_norm, minf(1.0, delta * 9.0))

	if level_norm >= peak_hold_norm:
		peak_hold_norm = level_norm
		peak_hold_timer = 0.65
	elif peak_hold_timer > 0.0:
		peak_hold_timer -= delta
	else:
		peak_hold_norm = maxf(0.0, peak_hold_norm - delta * 0.55)
	queue_redraw()


func _exit_tree() -> void:
	# Capture is reference-counted and shared with the settings meter.
	if _capture_held:
		LiveMicCapture.stop()
		_capture_held = false


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	if rect.size.x <= 4.0 or rect.size.y <= 4.0:
		return

	draw_rect(rect, Color(0.03, 0.07, 0.12, 0.94))

	var inner := rect.grow(-1.0)
	var segments := 18
	var gap := 2.0
	var seg_w := (inner.size.x - gap * float(segments - 1)) / float(segments)
	if seg_w <= 1.0:
		return

	for i in range(segments):
		var t0 := float(i) / float(segments)
		var seg_rect := Rect2(
			inner.position.x + float(i) * (seg_w + gap),
			inner.position.y + 1.0,
			seg_w,
			inner.size.y - 2.0
		)
		var active := level_norm >= t0 + 0.02
		var db_at_segment := lerpf(MIN_DB, MAX_DB, t0)
		var seg_col := Color(0.16, 0.85, 0.54, 1.0)
		if db_at_segment > -3.0:
			seg_col = Color(0.98, 0.28, 0.28, 1.0)
		elif db_at_segment > -12.0:
			seg_col = Color(0.98, 0.82, 0.22, 1.0)
		if not active:
			seg_col.a = 0.14
		draw_rect(seg_rect, seg_col)

	if peak_hold_norm > 0.02:
		var hold_x := clampf(inner.position.x + peak_hold_norm * inner.size.x, inner.position.x, inner.end.x - 2.0)
		var hold_col := Color(1.0, 0.35, 0.35, 0.95) if peak_hold_norm >= 0.95 else Color(0.92, 0.98, 1.0, 0.92)
		draw_rect(Rect2(hold_x, inner.position.y, 2.0, inner.size.y), hold_col)

	draw_rect(rect, Color(0.28, 0.65, 0.88, 0.48), false, 1.0)
