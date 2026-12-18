class_name AeroPackScroller
extends PanelContainer

signal pack_activated(entry: Dictionary)

const CARD_SCENE := preload("res://mods/cv_plus/ui_pack_scroller/AeroPackCard.tscn")
const CARD_SPACING_Y := 90.0
const CARD_HEIGHT := 82.0
const DRAG_CLICK_THRESHOLD_PX := 8.0
const TREE_SYNC_DEBOUNCE_SEC := 0.09

var base_tree: VoicePackTree = null
var owner_menu: Control = null

var entries: Array[Dictionary] = []
var filtered_entries: Array[Dictionary] = []
var cards: Array[AeroPackCard] = []

var scroll_pos: float = 0.0
var target_scroll: float = 0.0
var fling_velocity: float = 0.0

var _dragging: bool = false
var _did_drag: bool = false
var _drag_start_pos: Vector2 = Vector2.ZERO
var _drag_start_scroll: float = 0.0

var filter_mode: String = "all"
var last_focused_pack_id: String = ""
var last_focused_index: int = -1

var _random_spinning: bool = false
var _random_elapsed: float = 0.0
var _random_duration: float = 0.85
var _random_start_scroll: float = 0.0
var _random_end_scroll: float = 0.0
var _random_target_idx: int = 0

var _pending_sync_idx: int = -1
var _sync_timer: float = -1.0
var _layout_accum: float = 0.0
var _preview_pack_id: String = ""
var _preview_clip_cursor: int = 0

@onready var search_box: LineEdit = $Margin/MainVBox/TopBar/SearchRow/SearchBox
@onready var preview_button: Button = $Margin/MainVBox/TopBar/SearchRow/PreviewButton
@onready var settings_button: Button = $Margin/MainVBox/TopBar/SearchRow/SettingsButton
@onready var all_button: Button = $Margin/MainVBox/TopBar/FilterRow/AllButton
@onready var fav_button: Button = $Margin/MainVBox/TopBar/FilterRow/FavButton
@onready var recent_button: Button = $Margin/MainVBox/TopBar/FilterRow/RecentButton
@onready var random_button: Button = $Margin/MainVBox/TopBar/FilterRow/RandomButton
@onready var preroll_pill: PanelContainer = $Margin/MainVBox/TopBar/QuickRow/PreRollPill
@onready var preroll_minus: Button = $Margin/MainVBox/TopBar/QuickRow/PreRollPill/PreRollHBox/PreRollMinus
@onready var preroll_value: Label = $Margin/MainVBox/TopBar/QuickRow/PreRollPill/PreRollHBox/PreRollValue
@onready var preroll_plus: Button = $Margin/MainVBox/TopBar/QuickRow/PreRollPill/PreRollHBox/PreRollPlus
@onready var count_label: Label = $Margin/MainVBox/TopBar/QuickRow/CountLabel
@onready var carousel: Control = $Margin/MainVBox/Carousel
@onready var empty_label: Label = $Margin/MainVBox/Carousel/EmptyLabel
@onready var preview_player: AudioStreamPlayer = $PreviewPlayer


## Live restyle of the carousel chrome; cards restyle themselves.
func _apply_theme() -> void:
	if not is_inside_tree():
		return
	add_theme_stylebox_override("panel", AeroTheme.glass(AeroTheme.GLASS_PANEL, AeroTheme.CYAN_SOFT, 14, 2))
	if is_instance_valid(preroll_pill):
		preroll_pill.add_theme_stylebox_override("panel", AeroTheme.pill(false))
	if is_instance_valid(search_box):
		search_box.add_theme_stylebox_override("normal", AeroTheme.pill(false))
		search_box.add_theme_stylebox_override("focus", AeroTheme.pill(true))
		search_box.add_theme_color_override("font_color", AeroTheme.TEXT)
		search_box.add_theme_color_override("font_placeholder_color", Color(AeroTheme.MUTED, 0.72))
	AeroTheme.apply_gloss_button(preview_button, false)
	AeroTheme.apply_gloss_button(settings_button, false)
	AeroTheme.apply_gloss_button(random_button, false)
	AeroTheme.apply_gloss_button(preroll_minus, false)
	AeroTheme.apply_gloss_button(preroll_plus, false)
	_refresh_filter_buttons()


func _ready() -> void:
	_apply_theme()
	if not ModConfig.theme_changed.is_connected(_apply_theme):
		ModConfig.theme_changed.connect(_apply_theme)
	if is_instance_valid(search_box):
		search_box.text_changed.connect(_on_search_changed)

	if is_instance_valid(preview_button):
		preview_button.pressed.connect(_on_preview_pressed)
	if is_instance_valid(settings_button) and is_instance_valid(ModInjector):
		settings_button.pressed.connect(ModInjector.open_settings)
	if is_instance_valid(all_button):
		all_button.pressed.connect(_set_filter.bind("all"))
	if is_instance_valid(fav_button):
		fav_button.pressed.connect(_set_filter.bind("fav"))
	if is_instance_valid(recent_button):
		recent_button.pressed.connect(_set_filter.bind("recent"))
	if is_instance_valid(random_button):
		random_button.pressed.connect(_start_random_spin)
	if is_instance_valid(preroll_minus):
		preroll_minus.pressed.connect(_step_preroll.bind(-0.25))
	if is_instance_valid(preroll_plus):
		preroll_plus.pressed.connect(_step_preroll.bind(0.25))
	if is_instance_valid(preview_player):
		preview_player.finished.connect(_on_preview_finished)

	_refresh_filter_buttons()
	refresh_config()
	if is_instance_valid(base_tree) and base_tree.has_finished_loading:
		rebuild_from_tree()


func _exit_tree() -> void:
	_stop_preview()
	if ModConfig.theme_changed.is_connected(_apply_theme):
		ModConfig.theme_changed.disconnect(_apply_theme)
	if is_instance_valid(base_tree):
		if base_tree.loading_finished.is_connected(rebuild_from_tree):
			base_tree.loading_finished.disconnect(rebuild_from_tree)


func bind_tree(tree_node: VoicePackTree, menu_root: Control) -> void:
	if is_instance_valid(base_tree) and base_tree != tree_node:
		if base_tree.loading_finished.is_connected(rebuild_from_tree):
			base_tree.loading_finished.disconnect(rebuild_from_tree)

	base_tree = tree_node
	owner_menu = menu_root
	_hook_recent_start_signals(menu_root)

	if is_instance_valid(base_tree):
		if not base_tree.loading_finished.is_connected(rebuild_from_tree):
			base_tree.loading_finished.connect(rebuild_from_tree)

	if is_node_ready():
		rebuild_from_tree()


func _hook_recent_start_signals(menu_root: Control) -> void:
	if not is_instance_valid(menu_root):
		return
	var book := menu_root.find_child("ClipSelectionBook", true, false)
	if is_instance_valid(book) and book.has_signal("start"):
		if not book.start.is_connected(_on_game_starting):
			book.start.connect(_on_game_starting)

	var dub_controls := menu_root.find_child("ClipControlsDub", true, false)
	if is_instance_valid(dub_controls) and dub_controls.has_signal("attempt_session"):
		if not dub_controls.attempt_session.is_connected(_on_game_starting):
			dub_controls.attempt_session.connect(_on_game_starting)


func _on_game_starting(_package: Variant = null) -> void:
	_stop_preview()
	if last_focused_index >= 0 and last_focused_index < filtered_entries.size():
		var pid := str(filtered_entries[last_focused_index].get("id", ""))
		if not pid.is_empty() and pid != "__all_voice_packs__":
			ModConfig.add_recent_pack(pid)


func refresh_config() -> void:
	if is_instance_valid(preroll_value):
		preroll_value.text = "%.2fs" % ModConfig.preroll_seconds if ModConfig.enabled else "OFF"


func _step_preroll(delta_sec: float) -> void:
	ModConfig.set_preroll(ModConfig.preroll_seconds + delta_sec)
	refresh_config()


func rebuild_from_tree() -> void:
	# Selecting "All Voice Packs" starts a worker that needs the complete tree.
	# loading_finished will rebuild the cards once the last pack is available.
	if is_instance_valid(base_tree) and not base_tree.has_finished_loading:
		return
	entries.clear()
	if not is_instance_valid(base_tree) or not base_tree.is_inside_tree():
		_filtered_refresh()
		return

	var seen_items: Dictionary = {}
	if is_instance_valid(base_tree.section_all_voice_packs) and base_tree.use_case == VoicePackTree.USE_CASE.STANDARD:
		var all_item := base_tree.section_all_voice_packs
		seen_items[all_item.get_instance_id()] = true
		entries.append({
			"id": "__all_voice_packs__",
			"title": "All Voice Packs",
			"subtitle": "Shuffle every voice pack together",
			"authors": PackedStringArray(),
			"meta_line": "Shuffle across all installed packs",
			"icon": null,
			"tree_item": all_item,
			"is_all_packs": true,
			"audio_files": PackedStringArray(),
		})

	var root_item := base_tree.get_root()
	if is_instance_valid(root_item):
		_collect_tree_entries(root_item, seen_items)

	_filtered_refresh()

	# Align initial focus to whichever item is currently selected in the underlying Tree
	var selected_item := base_tree.get_selected()
	if is_instance_valid(selected_item):
		for i in range(filtered_entries.size()):
			if filtered_entries[i].get("tree_item", null) == selected_item:
				scroll_pos = float(i)
				target_scroll = float(i)
				last_focused_index = i
				last_focused_pack_id = str(filtered_entries[i].get("id", ""))
				_update_preview_button_state()
				_update_count_label()
				break


func _collect_tree_entries(parent_item: TreeItem, seen_items: Dictionary) -> void:
	if not is_instance_valid(parent_item):
		return
	for item in parent_item.get_children():
		if not is_instance_valid(item):
			continue
		var item_uid := item.get_instance_id()
		if seen_items.has(item_uid):
			continue
		seen_items[item_uid] = true

		if item is VoicePackTreeItem:
			var vpti := item as VoicePackTreeItem
			if is_instance_valid(vpti.pack_info):
				var pack := vpti.pack_info
				var has_media := pack.found_audio_count > 0 or pack.has_dub_video_file or pack.audio_files.size() > 0
				if has_media or item.get_child_count() == 0:
					var pid := pack.path_from_pack
					if pid.is_empty():
						pid = pack.display_name
					var author_str := ", ".join(pack.authors) if not pack.authors.is_empty() else ""
					var clip_label := "%d clips" % pack.found_audio_count if pack.found_audio_count > 0 else ("Dub Video" if pack.has_dub_video_file else "Pack")
					var meta_line := clip_label if author_str.is_empty() else "%s  •  %s" % [clip_label, author_str]
					entries.append({
						"id": pid,
						"title": pack.display_name if not pack.display_name.is_empty() else pid,
						"subtitle": pack.subtitle,
						"authors": pack.authors,
						"meta_line": meta_line,
						"icon": pack.icon,
						"tree_item": item,
						"is_all_packs": false,
						"audio_files": pack.audio_files,
					})
		_collect_tree_entries(item, seen_items)


func _filtered_refresh() -> void:
	filtered_entries.clear()
	var query := search_box.text.strip_edges().to_lower() if is_instance_valid(search_box) else ""

	for entry in entries:
		var pid := str(entry.get("id", ""))
		var title := str(entry.get("title", "")).to_lower()
		var subtitle := str(entry.get("subtitle", "")).to_lower()
		var authors_str := ", ".join(entry.get("authors", PackedStringArray())).to_lower()
		var is_all := bool(entry.get("is_all_packs", false))

		if not query.is_empty():
			if not title.contains(query) and not subtitle.contains(query) and not authors_str.contains(query):
				continue

		if filter_mode == "fav":
			if is_all or not ModConfig.favorite_packs.has(pid):
				continue
		elif filter_mode == "recent":
			if is_all or not ModConfig.recent_packs.has(pid):
				continue

		filtered_entries.append(entry)

	if filter_mode == "recent" and not filtered_entries.is_empty():
		filtered_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return ModConfig.recent_packs.find(str(a.get("id", ""))) < ModConfig.recent_packs.find(str(b.get("id", "")))
		)

	_rebuild_cards()

	var prev_idx := -1
	if not last_focused_pack_id.is_empty():
		for i in range(filtered_entries.size()):
			if str(filtered_entries[i].get("id", "")) == last_focused_pack_id:
				prev_idx = i
				break

	var clamped_idx := prev_idx if prev_idx >= 0 else 0
	clamped_idx = clampi(clamped_idx, 0, maxi(0, filtered_entries.size() - 1))
	scroll_pos = float(clamped_idx)
	target_scroll = float(clamped_idx)
	last_focused_index = clamped_idx if not filtered_entries.is_empty() else -1
	if last_focused_index >= 0:
		last_focused_pack_id = str(filtered_entries[last_focused_index].get("id", ""))
		_sync_tree_to_index(last_focused_index, false)
	else:
		last_focused_pack_id = ""

	if is_instance_valid(empty_label):
		empty_label.visible = filtered_entries.is_empty()

	_update_count_label()
	_update_preview_button_state()
	_layout_cards()


func _rebuild_cards() -> void:
	for card in cards:
		if is_instance_valid(card):
			card.queue_free()
	cards.clear()

	if not is_instance_valid(carousel):
		return

	for i in range(filtered_entries.size()):
		var card := CARD_SCENE.instantiate() as AeroPackCard
		carousel.add_child(card)
		card.configure(i, filtered_entries[i])
		card.favorite_clicked.connect(_on_favorite_clicked)
		card.card_clicked.connect(_on_card_clicked)
		cards.append(card)


func _on_favorite_clicked(pack_id: String) -> void:
	ModConfig.toggle_favorite(pack_id)
	_filtered_refresh()


func _on_card_clicked(index: int, is_double_click: bool) -> void:
	if index < 0 or index >= filtered_entries.size():
		return
	_random_spinning = false
	fling_velocity = 0.0
	target_scroll = float(index)
	_focus_index(index, true, true)
	if is_double_click:
		_activate_focused()


func _on_search_changed(_text: String) -> void:
	_random_spinning = false
	_filtered_refresh()


func _set_filter(mode: String) -> void:
	_random_spinning = false
	filter_mode = mode
	_refresh_filter_buttons()
	_filtered_refresh()


func _refresh_filter_buttons() -> void:
	AeroTheme.apply_gloss_button(all_button, filter_mode == "all")
	AeroTheme.apply_gloss_button(fav_button, filter_mode == "fav")
	AeroTheme.apply_gloss_button(recent_button, filter_mode == "recent")


func _start_random_spin() -> void:
	if filtered_entries.is_empty():
		return
	_random_target_idx = randi() % filtered_entries.size()
	if filtered_entries.size() > 1 and _random_target_idx == last_focused_index:
		_random_target_idx = (_random_target_idx + 1 + (randi() % (filtered_entries.size() - 1))) % filtered_entries.size()

	_random_start_scroll = scroll_pos
	var travel := maxf(float(filtered_entries.size()) * 1.4, 7.0)
	_random_end_scroll = _random_start_scroll + travel
	_random_duration = 0.85
	_random_elapsed = 0.0
	_random_spinning = true
	fling_velocity = 0.0


func _process(delta: float) -> void:
	var max_idx := maxi(0, filtered_entries.size() - 1)
	if filtered_entries.is_empty():
		return

	if _random_spinning:
		_random_elapsed += delta
		var t := clampf(_random_elapsed / _random_duration, 0.0, 1.0)
		var ease_t := 1.0 - pow(1.0 - t, 3.0)
		var virtual_pos := lerpf(_random_start_scroll, _random_end_scroll, ease_t)
		scroll_pos = fposmod(virtual_pos, float(filtered_entries.size()))
		if t >= 1.0:
			_random_spinning = false
			scroll_pos = float(_random_target_idx)
			target_scroll = float(_random_target_idx)
			_focus_index(_random_target_idx, true, true)
	elif not _dragging:
		if absf(fling_velocity) > 0.04:
			target_scroll += fling_velocity * delta
			fling_velocity *= exp(-7.5 * delta)
		else:
			fling_velocity = 0.0
			target_scroll = lerpf(target_scroll, clampf(round(target_scroll), 0.0, float(max_idx)), minf(1.0, delta * 14.0))

		target_scroll = clampf(target_scroll, 0.0, float(max_idx))
		scroll_pos = lerpf(scroll_pos, target_scroll, minf(1.0, delta * 15.0))
		if absf(scroll_pos - target_scroll) < 0.002 and absf(fling_velocity) < 0.05:
			scroll_pos = target_scroll

	var center_idx := clampi(int(round(scroll_pos)), 0, max_idx)
	if not _random_spinning and center_idx != last_focused_index:
		_focus_index(center_idx, false, false)

	if _pending_sync_idx >= 0 and _sync_timer >= 0.0:
		_sync_timer -= delta
		if _sync_timer <= 0.0:
			var idx_to_sync := _pending_sync_idx
			_pending_sync_idx = -1
			_sync_timer = -1.0
			_sync_tree_to_index(idx_to_sync, false)

	# Physics runs every frame; the card layout creates vectors/colors, so
	# refresh it at 30 Hz instead.
	_layout_accum += delta
	if _layout_accum >= 0.033:
		_layout_accum = 0.0
		_layout_cards()


func _layout_cards() -> void:
	if not is_instance_valid(carousel) or cards.is_empty():
		return

	var view_w := carousel.size.x
	var view_h := carousel.size.y
	if view_w <= 10.0 or view_h <= 10.0:
		return

	var center_y := view_h * 0.38
	var center_idx := clampi(int(round(scroll_pos)), 0, cards.size() - 1)
	var base_card_w := clampf(view_w - 28.0, 220.0, 368.0)

	for i in range(cards.size()):
		var card := cards[i]
		if not is_instance_valid(card):
			continue
		var offset := float(i) - scroll_pos
		var dist := absf(offset)

		if dist > 4.2:
			card.visible = false
			continue

		card.visible = true
		var scale_val := clampf(1.0 - dist * 0.075, 0.78, 1.0)
		var arc_indent := pow(minf(dist, 3.0), 1.45) * 11.0
		var card_w := base_card_w * scale_val
		var card_h := CARD_HEIGHT * scale_val
		var x_pos := clampf(8.0 + arc_indent, 6.0, maxf(6.0, view_w - card_w - 6.0))
		var y_pos := center_y + offset * CARD_SPACING_Y - card_h * 0.5

		card.size = Vector2(base_card_w, CARD_HEIGHT)
		card.scale = Vector2(scale_val, scale_val)
		card.position = Vector2(x_pos, y_pos)
		card.z_index = 20 - int(round(dist * 4.0))
		card.modulate = Color(1, 1, 1, clampf(1.0 - maxf(0.0, dist - 0.55) * 0.28, 0.22, 1.0))
		if card.focused != (i == center_idx):
			card.set_focus(i == center_idx)


func _focus_index(index: int, immediate_sync: bool, add_recent: bool) -> void:
	if index < 0 or index >= filtered_entries.size():
		return
	var changed := (index != last_focused_index)
	last_focused_index = index
	var entry := filtered_entries[index]
	var new_id := str(entry.get("id", ""))
	if changed and not _preview_pack_id.is_empty() and _preview_pack_id != new_id:
		_stop_preview()
	last_focused_pack_id = new_id

	for i in range(cards.size()):
		if is_instance_valid(cards[i]):
			cards[i].set_focus(i == index)

	_update_count_label()
	_update_preview_button_state()

	if immediate_sync:
		_pending_sync_idx = -1
		_sync_timer = -1.0
		_sync_tree_to_index(index, add_recent)
	else:
		_pending_sync_idx = index
		_sync_timer = TREE_SYNC_DEBOUNCE_SEC


func _sync_tree_to_index(index: int, add_recent: bool) -> void:
	if index < 0 or index >= filtered_entries.size():
		return
	if not is_instance_valid(base_tree) or not base_tree.is_inside_tree():
		return

	var entry := filtered_entries[index]
	var tree_item := entry.get("tree_item", null) as TreeItem
	if not is_instance_valid(tree_item):
		return

	# VoicePackTree already emits the selected pack on cell_selected.
	if base_tree.get_selected() != tree_item:
		base_tree.set_selected(tree_item, 0)

	var pid := str(entry.get("id", ""))
	if add_recent and not pid.is_empty() and pid != "__all_voice_packs__":
		ModConfig.add_recent_pack(pid)


func _update_count_label() -> void:
	if not is_instance_valid(count_label):
		return
	if filtered_entries.is_empty() or last_focused_index < 0:
		count_label.text = "0 / %d" % entries.size()
	else:
		count_label.text = "%d / %d" % [last_focused_index + 1, filtered_entries.size()]


func _update_preview_button_state() -> void:
	if not is_instance_valid(preview_button):
		return
	var has_audio := false
	if last_focused_index >= 0 and last_focused_index < filtered_entries.size():
		var audio_files: PackedStringArray = filtered_entries[last_focused_index].get("audio_files", PackedStringArray())
		has_audio = not audio_files.is_empty()
	preview_button.disabled = not has_audio
	var playing_this := is_instance_valid(preview_player) and preview_player.playing
	preview_button.text = "⏹" if playing_this else "🔊"
	preview_button.tooltip_text = "Stop preview" if playing_this else ("Preview pack audio clip" if has_audio else "No standalone preview clip")
	for card in cards:
		if is_instance_valid(card):
			card.previewing = playing_this and card.pack_id == _preview_pack_id


func _on_preview_pressed() -> void:
	if last_focused_index < 0 or last_focused_index >= filtered_entries.size():
		return
	var entry := filtered_entries[last_focused_index]
	var pid := str(entry.get("id", ""))
	var audio_files: PackedStringArray = entry.get("audio_files", PackedStringArray())
	if audio_files.is_empty():
		return

	if is_instance_valid(preview_player) and preview_player.playing and _preview_pack_id == pid:
		_stop_preview()
		return

	_stop_preview()
	_preview_pack_id = pid
	_preview_clip_cursor = (_preview_clip_cursor + 1) % audio_files.size()
	var audio_path := audio_files[_preview_clip_cursor]
	var stream := VD.get_audio(audio_path) if is_instance_valid(VD) else null
	if is_instance_valid(stream) and is_instance_valid(preview_player):
		preview_player.stream = stream
		preview_player.play()
	_update_preview_button_state()


func _on_preview_finished() -> void:
	_update_preview_button_state()


func _stop_preview() -> void:
	_preview_pack_id = ""
	if is_instance_valid(preview_player) and preview_player.playing:
		preview_player.stop()
	_update_preview_button_state()


func _activate_focused() -> void:
	if filtered_entries.is_empty():
		return
	var idx := clampi(last_focused_index if last_focused_index >= 0 else int(round(scroll_pos)), 0, filtered_entries.size() - 1)
	_focus_index(idx, true, true)
	_stop_preview()

	var entry := filtered_entries[idx]
	pack_activated.emit(entry)

	if is_instance_valid(owner_menu):
		var start_btn := owner_menu.find_child("BtnStart", true, false)
		if is_instance_valid(start_btn) and start_btn is CanvasItem and (start_btn as CanvasItem).is_visible_in_tree():
			if "enabled" in start_btn and not bool(start_btn.get("enabled")):
				return
			if start_btn.has_signal("button_clicked"):
				start_btn.emit_signal("button_clicked")
			elif start_btn is BaseButton and not (start_btn as BaseButton).disabled:
				(start_btn as BaseButton).pressed.emit()


func _hit_test_card_index(global_pos: Vector2) -> int:
	var best_idx := -1
	var best_z := -9999
	for i in range(cards.size()):
		var card := cards[i]
		if not is_instance_valid(card) or not card.visible:
			continue
		if card.get_global_rect().has_point(global_pos) and card.z_index >= best_z:
			best_z = card.z_index
			best_idx = i
	return best_idx


func _gui_input(event: InputEvent) -> void:
	if filtered_entries.is_empty():
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_random_spinning = false
			fling_velocity = 0.0
			target_scroll = clampf(target_scroll - 1.0, 0.0, float(maxi(0, filtered_entries.size() - 1)))
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_random_spinning = false
			fling_velocity = 0.0
			target_scroll = clampf(target_scroll + 1.0, 0.0, float(maxi(0, filtered_entries.size() - 1)))
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_random_spinning = false
				_dragging = true
				_did_drag = false
				_drag_start_pos = mb.global_position
				_drag_start_scroll = scroll_pos
				fling_velocity = 0.0
				accept_event()
			else:
				var was_drag := _did_drag
				_dragging = false
				if not was_drag:
					var hit_idx := _hit_test_card_index(mb.global_position)
					if hit_idx >= 0:
						_focus_index(hit_idx, true, true)
						target_scroll = float(hit_idx)
				else:
					target_scroll = clampf(scroll_pos, 0.0, float(maxi(0, filtered_entries.size() - 1)))
				accept_event()

	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		if mm.global_position.distance_to(_drag_start_pos) >= DRAG_CLICK_THRESHOLD_PX:
			_did_drag = true
		if _did_drag:
			var delta_y := mm.global_position.y - _drag_start_pos.y
			var max_idx := float(maxi(0, filtered_entries.size() - 1))
			scroll_pos = clampf(_drag_start_scroll - delta_y / CARD_SPACING_Y, -0.30, max_idx + 0.30)
			target_scroll = clampf(scroll_pos, 0.0, max_idx)
			fling_velocity = clampf(-mm.relative.y / CARD_SPACING_Y * 14.0, -14.0, 14.0)
			accept_event()


func _is_hotkey_blocked() -> bool:
	if not is_visible_in_tree():
		return true
	if is_instance_valid(ModInjector) and ModInjector.is_settings_open():
		return true
	var focus_owner := get_viewport().gui_get_focus_owner()
	if focus_owner is LineEdit or focus_owner is TextEdit:
		return true
	if is_instance_valid(owner_menu):
		var options := owner_menu.find_child("Options", true, false) as CanvasItem
		if is_instance_valid(options) and options.visible:
			return true
	return false


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		var ke := event as InputEventKey
		if ke.keycode == KEY_ESCAPE and is_instance_valid(search_box) and search_box.has_focus():
			search_box.release_focus()
			get_viewport().set_input_as_handled()
			return

	if _is_hotkey_blocked() or filtered_entries.is_empty():
		return

	if event is InputEventKey and event.pressed:
		var key := (event as InputEventKey).keycode
		var max_idx := float(maxi(0, filtered_entries.size() - 1))
		if key == KEY_DOWN or key == KEY_S:
			_random_spinning = false
			fling_velocity = 0.0
			target_scroll = clampf(round(target_scroll) + 1.0, 0.0, max_idx)
			_focus_index(int(target_scroll), false, false)
			get_viewport().set_input_as_handled()
		elif key == KEY_UP or key == KEY_W:
			_random_spinning = false
			fling_velocity = 0.0
			target_scroll = clampf(round(target_scroll) - 1.0, 0.0, max_idx)
			_focus_index(int(target_scroll), false, false)
			get_viewport().set_input_as_handled()
		elif (key == KEY_ENTER or key == KEY_KP_ENTER) and not event.is_echo():
			_activate_focused()
			get_viewport().set_input_as_handled()
