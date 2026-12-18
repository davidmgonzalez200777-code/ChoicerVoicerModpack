extends CanvasLayer

## Non-blocking Frutiger Aero session breakdown for Dub and Voice Match.

const Analyzer := preload("res://mods/cv_plus/audio/VoiceScoreAnalyzer.gd")
const CATEGORY_KEYS := ["timing", "pitch", "energy", "timbre", "cleanliness"]
const CATEGORY_LABELS := ["Timing & Cadence", "Pitch & Intonation", "Energy & Emotion", "Vocal Tone", "Clean Delivery"]

signal jump_to_clip(index: int)
signal retake_requested
signal watch_requested
signal save_requested

var pack_title := ""
var mode_name := "Dub"
var results: Array[Dictionary] = []
var overall_score := 0.0
var overall_rank := "D"
var is_new_best := false
var total_clips := 0
var _retake_mode := false
var _reveal_tweens: Array[Tween] = []
var _highlight_cards: Array[Control] = []
var _backdrop: ColorRect
var _results_panel: PanelContainer
var _rank_emblem: Label
var _rank_glow: TextureRect
var _best_badge: Label
var _reveal_complete := false
var _reveal_started := false
var _chime_player: AudioStreamPlayer


func setup(session_results: Array[Dictionary], title: String, mode: String, advanced: bool, new_best: bool, can_retake: bool, total_count: int = 0) -> void:
	results = session_results.duplicate(true)
	pack_title = title
	mode_name = mode
	is_new_best = new_best
	_retake_mode = can_retake
	total_clips = maxi(total_count, results.size())
	if not advanced:
		for result in results:
			if result.has("native_score"):
				result.score_percent = clampf(float(result.native_score) * 20.0, 0.0, 100.0)
				result.rank = Analyzer.rank_for(result.score_percent)
	var total := 0.0
	for result in results:
		total += float(result.get("score_percent", 0.0))
	overall_score = clampf(total / maxi(1, results.size()), 0.0, 100.0) if not results.is_empty() else 0.0
	overall_rank = Analyzer.rank_for(overall_score)
	if is_node_ready():
		_build()


func _ready() -> void:
	layer = 120
	_build()
	if not ModConfig.theme_changed.is_connected(_rebuild):
		ModConfig.theme_changed.connect(_rebuild)


func _exit_tree() -> void:
	_stop_reveal_tweens()
	if ModConfig.theme_changed.is_connected(_rebuild):
		ModConfig.theme_changed.disconnect(_rebuild)


func _rebuild() -> void:
	if is_inside_tree():
		_build()


func _build() -> void:
	_stop_reveal_tweens()
	_highlight_cards.clear()
	_reveal_complete = false
	_reveal_started = false
	for child in get_children():
		child.free()
	_backdrop = ColorRect.new()
	_backdrop.name = "ResultsBackdrop"
	_backdrop.color = Color(0.008, 0.031, 0.071, 0.0)
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_backdrop)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_results_panel = PanelContainer.new()
	_results_panel.name = "ResultsPanel"
	_results_panel.modulate.a = 0.0
	_results_panel.scale = Vector2(0.90, 0.90)
	var viewport := get_viewport()
	var view: Vector2 = viewport.get_visible_rect().size if is_instance_valid(viewport) else Vector2(1280, 720)
	_results_panel.custom_minimum_size = Vector2(view.x * 0.84, view.y * 0.82)
	_results_panel.pivot_offset = _results_panel.custom_minimum_size * 0.5
	center.add_child(_results_panel)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	_results_panel.add_child(root)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	root.add_child(header)
	var emblem_box := PanelContainer.new()
	emblem_box.name = "RankEmblemBox"
	emblem_box.custom_minimum_size = Vector2(118, 118)
	header.add_child(emblem_box)
	_rank_glow = _create_rank_glow()
	emblem_box.add_child(_rank_glow)
	emblem_box.move_child(_rank_glow, 0)
	_rank_emblem = Label.new()
	_rank_emblem.name = "RankEmblem"
	_rank_emblem.text = overall_rank
	_rank_emblem.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_rank_emblem.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_rank_emblem.add_theme_font_size_override("font_size", 52 if overall_rank.length() < 3 else 44)
	_rank_emblem.modulate.a = 0.0
	_rank_emblem.scale = Vector2(1.55, 1.55)
	_rank_emblem.pivot_offset = Vector2(59, 59)
	emblem_box.add_child(_rank_emblem)
	_chime_player = AudioStreamPlayer.new()
	_chime_player.name = "RankRevealChime"
	_chime_player.stream = _make_reveal_chime()
	_chime_player.bus = &"SfxButton"
	emblem_box.add_child(_chime_player)

	var title_box := VBoxContainer.new()
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_box.add_theme_constant_override("separation", 4)
	header.add_child(title_box)
	var title := Label.new()
	title.text = pack_title
	title.add_theme_font_size_override("font_size", 24)
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_box.add_child(title)
	var subtitle := Label.new()
	subtitle.text = "%s Session  •  %d / %d clips" % [mode_name, results.size(), maxi(total_clips, results.size())]
	subtitle.add_theme_font_size_override("font_size", 13)
	title_box.add_child(subtitle)
	var score_label := Label.new()
	score_label.name = "OverallScore"
	score_label.text = "0.0%"
	score_label.add_theme_font_size_override("font_size", 34)
	title_box.add_child(score_label)
	if is_new_best:
		_best_badge = Label.new()
		_best_badge.text = "★ NEW PERSONAL BEST!"
		_best_badge.add_theme_font_size_override("font_size", 13)
		_best_badge.set_meta("gold", true)
		_best_badge.modulate.a = 0.0
		_best_badge.scale = Vector2(0.9, 0.9)
		title_box.add_child(_best_badge)
	else:
		_best_badge = null

	var categories := VBoxContainer.new()
	categories.add_theme_constant_override("separation", 5)
	root.add_child(categories)
	for i in CATEGORY_KEYS.size():
		_add_category_row(categories, CATEGORY_LABELS[i], _category_average(CATEGORY_KEYS[i]))

	var insights := HBoxContainer.new()
	insights.add_theme_constant_override("separation", 8)
	root.add_child(insights)
	var worst_idx := _worst_clip()
	var best_card := _insight_card("★ Best Line", _clip_summary(_best_clip()), false)
	best_card.name = "BestLineCard"
	var improve_card := _insight_card("⚡ Room to Improve", _clip_summary(worst_idx), _retake_mode)
	improve_card.name = "ImproveCard"
	insights.add_child(best_card)
	insights.add_child(improve_card)
	var coach := _insight_card("Coach Insight", _coach_insight(), false)
	coach.name = "CoachCard"
	coach.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insights.add_child(coach)
	_highlight_cards = [best_card, improve_card, coach]
	for card in _highlight_cards:
		card.modulate.a = 0.0

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 168)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	var table := VBoxContainer.new()
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table.add_theme_constant_override("separation", 3)
	scroll.add_child(table)
	for i in results.size():
		table.add_child(_result_row(i, results[i]))

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 8)
	root.add_child(footer)
	_add_footer_buttons(footer, worst_idx)
	_apply_theme()
	call_deferred("_start_reveal")


func _add_category_row(parent: VBoxContainer, text: String, target: float) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size.x = 150
	label.clip_text = false
	label.add_theme_font_size_override("font_size", 12)
	row.add_child(label)
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.value = 0.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(240, 14)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.set_meta("target", target)
	row.add_child(bar)
	var value_label := Label.new()
	value_label.text = "0.0%"
	value_label.custom_minimum_size.x = 76
	value_label.clip_text = false
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_font_size_override("font_size", 12)
	row.add_child(value_label)


func _add_footer_buttons(footer: HBoxContainer, worst_idx: int) -> void:
	var watch_btn := Button.new()
	watch_btn.text = "▶ Watch Full Dub"
	watch_btn.visible = mode_name == "Dub"
	watch_btn.pressed.connect(func() -> void:
		watch_requested.emit()
		queue_free()
	)
	footer.add_child(watch_btn)
	var save_btn := Button.new()
	save_btn.text = "💾 Save Dub"
	save_btn.visible = mode_name == "Dub"
	save_btn.pressed.connect(func() -> void:
		save_requested.emit()
		queue_free()
	)
	footer.add_child(save_btn)
	var retake_lowest := Button.new()
	retake_lowest.text = "↺ Retake Lowest"
	retake_lowest.visible = _retake_mode and not results.is_empty()
	retake_lowest.pressed.connect(func() -> void:
		if worst_idx >= 0:
			jump_to_clip.emit(worst_idx)
		retake_requested.emit()
		queue_free()
	)
	footer.add_child(retake_lowest)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(spacer)
	var close := Button.new()
	close.text = "✓ Close"
	close.pressed.connect(queue_free)
	footer.add_child(close)


func _start_reveal() -> void:
	if not is_inside_tree() or _reveal_complete or _reveal_started:
		return
	_reveal_started = true
	var entrance := create_tween()
	entrance.set_parallel(true)
	entrance.tween_property(_backdrop, "color:a", 0.62, 0.24)
	entrance.tween_property(_results_panel, "scale", Vector2.ONE, 0.24).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	entrance.tween_property(_results_panel, "modulate:a", 1.0, 0.18)
	_reveal_tweens.append(entrance)

	var score_label := find_child("OverallScore", true, false) as Label
	if is_instance_valid(score_label):
		var score_tween := create_tween()
		score_tween.tween_interval(0.25)
		score_tween.tween_method(func(value: float) -> void:
			score_label.text = "%.1f%%" % value
		, 0.0, overall_score, 0.65).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_reveal_tweens.append(score_tween)

	var bars := find_children("*", "ProgressBar", true, false)
	for i in bars.size():
		var bar := bars[i] as ProgressBar
		var target := float(bar.get_meta("target", 0.0))
		var value_label := bar.get_parent().get_child(2) as Label
		var bar_tween := create_tween()
		bar_tween.tween_interval(0.18 + 0.07 * i)
		bar_tween.tween_method(func(value: float) -> void:
			bar.value = value
			value_label.text = "%.1f%%" % value
		, 0.0, target, 0.29).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_reveal_tweens.append(bar_tween)

	var rank_tween := create_tween()
	rank_tween.tween_interval(0.88)
	rank_tween.tween_callback(func() -> void:
		if is_instance_valid(_chime_player):
			_chime_player.play()
	)
	rank_tween.parallel().tween_property(_rank_emblem, "modulate:a", 1.0, 0.08)
	rank_tween.parallel().tween_property(_rank_emblem, "scale", Vector2.ONE, 0.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	rank_tween.parallel().tween_property(_rank_glow, "scale", Vector2(1.35, 1.35), 0.32).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	rank_tween.parallel().tween_property(_rank_glow, "modulate:a", 0.65, 0.08)
	rank_tween.tween_property(_rank_glow, "modulate:a", 0.0, 0.45)
	_reveal_tweens.append(rank_tween)

	for i in _highlight_cards.size():
		var card := _highlight_cards[i]
		var target_y := card.position.y
		card.set_meta("reveal_target_y", target_y)
		card.position.y += 12.0
		var card_tween := create_tween()
		card_tween.tween_interval(1.05 + 0.07 * i)
		card_tween.set_parallel(true)
		card_tween.tween_property(card, "position:y", target_y, 0.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		card_tween.tween_property(card, "modulate:a", 1.0, 0.25)
		_reveal_tweens.append(card_tween)

	if is_instance_valid(_best_badge):
		var badge_tween := create_tween()
		badge_tween.tween_interval(1.05)
		badge_tween.tween_property(_best_badge, "modulate:a", 1.0, 0.12)
		badge_tween.parallel().tween_property(_best_badge, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		badge_tween.tween_property(_best_badge, "modulate", Color.WHITE, 0.12)
		badge_tween.tween_property(_best_badge, "modulate", AeroTheme.GOLD, 0.2)
		_reveal_tweens.append(badge_tween)


func _skip_reveal() -> void:
	if _reveal_complete:
		return
	_reveal_complete = true
	_stop_reveal_tweens()
	if is_instance_valid(_backdrop):
		_backdrop.color.a = 0.62
	if is_instance_valid(_results_panel):
		_results_panel.scale = Vector2.ONE
		_results_panel.modulate.a = 1.0
	var score_label := find_child("OverallScore", true, false) as Label
	if is_instance_valid(score_label):
		score_label.text = "%.1f%%" % overall_score
	for bar: ProgressBar in find_children("*", "ProgressBar", true, false):
		var target := float(bar.get_meta("target", 0.0))
		bar.value = target
		var value_label := bar.get_parent().get_child(2) as Label
		value_label.text = "%.1f%%" % target
	if is_instance_valid(_rank_emblem):
		_rank_emblem.scale = Vector2.ONE
		_rank_emblem.modulate.a = 1.0
	if is_instance_valid(_rank_glow):
		_rank_glow.scale = Vector2.ONE
		_rank_glow.modulate.a = 0.0
	for card in _highlight_cards:
		card.modulate.a = 1.0
		if card.has_meta("reveal_target_y"):
			card.position.y = float(card.get_meta("reveal_target_y"))
	if is_instance_valid(_best_badge):
		_best_badge.scale = Vector2.ONE
		_best_badge.modulate = AeroTheme.GOLD


func _stop_reveal_tweens() -> void:
	for tween in _reveal_tweens:
		if is_instance_valid(tween):
			tween.kill()
	_reveal_tweens.clear()


func _create_rank_glow() -> TextureRect:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(0.45, 0.9, 1.0, 0.7))
	gradient.add_point(0.45, Color(0.35, 0.8, 1.0, 0.3))
	gradient.set_color(gradient.get_point_count() - 1, Color(0.2, 0.7, 1.0, 0.0))
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.width = 128
	texture.height = 128
	var glow := TextureRect.new()
	glow.name = "RankGlow"
	glow.texture = texture
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glow.modulate.a = 0.0
	glow.scale = Vector2(0.25, 0.25)
	glow.pivot_offset = Vector2(59, 59)
	return glow


func _make_reveal_chime() -> AudioStreamWAV:
	const RATE := 22050
	var frames := int(RATE * 0.12)
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	for i in frames:
		var time := float(i) / RATE
		var envelope := 0.12 * exp(-time * 18.0)
		var sample := envelope * (sin(TAU * 880.0 * time) + 0.5 * sin(TAU * 1320.0 * time))
		pcm.encode_s16(i * 2, clampi(roundi(sample * 32767.0), -32768, 32767))
	var chime := AudioStreamWAV.new()
	chime.format = AudioStreamWAV.FORMAT_16_BITS
	chime.mix_rate = RATE
	chime.data = pcm
	return chime


func _input(event: InputEvent) -> void:
	if _reveal_complete:
		return
	if event is InputEventMouseButton and event.pressed:
		_skip_reveal()
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenTouch and event.pressed:
		_skip_reveal()
		get_viewport().set_input_as_handled()


func _apply_theme() -> void:
	var panel := find_child("ResultsPanel", true, false) as PanelContainer
	if not is_instance_valid(panel):
		return
	var outer := AeroTheme.glass(AeroTheme.GLASS_PANEL, AeroTheme.CYAN, 18, 2)
	outer.set_content_margin_all(24)
	panel.add_theme_stylebox_override("panel", outer)
	AeroTheme.apply_sheen(panel)
	AeroTheme.apply_text(panel)
	var emblem := find_child("RankEmblem", true, false) as Label
	if is_instance_valid(emblem):
		var rank_col := AeroTheme.CYAN
		if overall_rank in ["S+", "S"]:
			rank_col = AeroTheme.GOLD
		elif overall_rank in ["B+", "B"]:
			rank_col = AeroTheme.GREEN_OK
		elif overall_rank == "C":
			rank_col = Color("ffb74d")
		elif overall_rank == "D":
			rank_col = Color("ff8a80")
		emblem.add_theme_color_override("font_color", rank_col)
	for label in find_children("*", "Label", true, false):
		if label.has_meta("gold"):
			label.add_theme_color_override("font_color", AeroTheme.GOLD)
	var aero_fills := [Color("38bdf8"), Color("818cf8"), Color("fbbf24"), Color("22d3ee"), Color("34d399")]
	var bar_index := 0
	for bar: ProgressBar in find_children("*", "ProgressBar", true, false):
		var accent: Color = aero_fills[bar_index % aero_fills.size()]
		bar_index += 1
		var fill := AeroTheme.glass(accent, accent, 4, 0)
		fill.shadow_size = 0
		var back := AeroTheme.glass(Color(AeroTheme.MUTED, 0.22), Color.TRANSPARENT, 4, 0)
		back.shadow_size = 0
		bar.add_theme_stylebox_override("fill", fill)
		bar.add_theme_stylebox_override("background", back)
	for button: Button in find_children("*", "Button", true, false):
		AeroTheme.apply_gloss_button(button, button.text == "✓ Close")
	for card: PanelContainer in find_children("*", "PanelContainer", true, false):
		if card == panel:
			continue
		if card.custom_minimum_size.x >= 110 and card.custom_minimum_size.y >= 110:
			card.add_theme_stylebox_override("panel", AeroTheme.glow_focus(18))
			for label in card.find_children("*", "Label", true, false):
				label.add_theme_color_override("font_color", AeroTheme.GOLD)
		else:
			var style := AeroTheme.glass(AeroTheme.GLASS_SUB, AeroTheme.CYAN_SOFT, 10, 1)
			style.set_content_margin_all(10)
			card.add_theme_stylebox_override("panel", style)


func _category_average(key: String) -> float:
	var total := 0.0
	var count := 0
	for result in results:
		if result.has(key):
			total += float(result[key])
			count += 1
	return total / count if count > 0 else 0.0


func _best_clip() -> int:
	var best := -1
	var value := -1.0
	for i in results.size():
		var score := float(results[i].get("score_percent", 0.0))
		if score > value:
			best = i
			value = score
	return best


func _worst_clip() -> int:
	var worst := -1
	var value := INF
	for i in results.size():
		var score := float(results[i].get("score_percent", 0.0))
		if score < value:
			worst = i
			value = score
	return worst


func _clip_summary(index: int) -> String:
	if index < 0 or index >= results.size():
		return "Complete a session to see your breakdown."
	var result := results[index]
	var rank := str(result.get("rank", "D"))
	var score := float(result.get("score_percent", 0.0))
	var character := str(result.get("character", ""))
	var native := float(result.get("native_score", 0.0))
	var suffix := "  (native %d%%)" % roundi(native * 20.0) if native > 0.0 else ""
	if character.is_empty():
		return "Clip %d  •  %s  %.1f%%%s" % [index + 1, rank, score, suffix]
	return "Clip %d · %s  •  %s  %.1f%%%s" % [index + 1, character, rank, score, suffix]


func _coach_insight() -> String:
	if results.is_empty():
		return "Record a few lines to unlock personalized coaching."
	var offsets: Array[float] = []
	var best_tip := ""
	var lowest := 100.0
	for result in results:
		offsets.append(float(result.get("timing_offset_ms", 0.0)))
		var score := float(result.get("score_percent", 0.0))
		var tips: Array = result.get("coach_tips", [])
		if score < lowest and not tips.is_empty():
			lowest = score
			best_tip = str(tips[0])
	var average := 0.0
	for value in offsets:
		average += value
	average /= maxi(1, offsets.size())
	if best_tip.is_empty():
		best_tip = "Keep matching the reference rhythm and placement."
	return "%s  Average timing offset: %+dms." % [best_tip, roundi(average)]


func _insight_card(heading: String, body: String, allow_jump: bool) -> PanelContainer:
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(200, 78)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	card.add_child(box)
	var title := Label.new()
	title.text = heading
	title.add_theme_font_size_override("font_size", 13)
	box.add_child(title)
	var text := Label.new()
	text.text = body
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_theme_font_size_override("font_size", 11)
	box.add_child(text)
	if allow_jump:
		var button := Button.new()
		button.text = "Jump & Retake"
		button.custom_minimum_size = Vector2(0, 26)
		button.pressed.connect(func() -> void:
			var index := _worst_clip()
			if index >= 0:
				jump_to_clip.emit(index)
			retake_requested.emit()
			queue_free()
		)
		box.add_child(button)
	return card


func _result_row(index: int, result: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var number := Label.new()
	number.text = "%d" % (index + 1)
	number.custom_minimum_size.x = 30
	row.add_child(number)
	var character := Label.new()
	character.text = str(result.get("character", ""))
	character.custom_minimum_size.x = 150
	character.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(character)
	var rank := Label.new()
	var percent_text := "%.1f%%" % float(result.get("score_percent", 0.0))
	var native := float(result.get("native_score", 0.0))
	rank.text = "%s  %s%s" % [str(result.get("rank", "D")), percent_text,
		("  (N %d%%)" % roundi(native * 20.0)) if native > 0.0 else ""]
	rank.custom_minimum_size.x = 168
	rank.clip_text = false
	rank.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	row.add_child(rank)
	var offset := Label.new()
	offset.text = "%+dms" % roundi(float(result.get("timing_offset_ms", 0.0)))
	offset.custom_minimum_size.x = 72
	row.add_child(offset)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	if _retake_mode:
		var retake := Button.new()
		retake.text = "Retake"
		retake.custom_minimum_size = Vector2(82, 24)
		retake.pressed.connect(func() -> void:
			jump_to_clip.emit(index)
			retake_requested.emit()
			queue_free()
		)
		row.add_child(retake)
	return row


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.is_echo() and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		queue_free()
