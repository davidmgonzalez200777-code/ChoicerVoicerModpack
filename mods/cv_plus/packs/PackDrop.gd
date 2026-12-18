extends Node

## Attached to the live clip menu, independent of whether Aero replaces its Tree.
const Installer := preload("res://mods/cv_plus/packs/ZipPackInstaller.gd")

var pack_tree: VoicePackTree
var _pending: Array[String] = []
var _worker: Thread
var _refresh_needed := false
var _notices: Array[Dictionary] = []
var _toast: Label
var _remaining := 0.0


func _ready() -> void:
	set_process(false)
	get_window().files_dropped.connect(_files_dropped)
	ModConfig.theme_changed.connect(_style_toast)


func _exit_tree() -> void:
	if get_window() and get_window().files_dropped.is_connected(_files_dropped):
		get_window().files_dropped.disconnect(_files_dropped)
	if _worker and _worker.is_started():
		_worker.wait_to_finish()
	if is_instance_valid(_toast):
		_toast.queue_free()


func _files_dropped(files: PackedStringArray) -> void:
	if not ModConfig.enabled or not is_instance_valid(pack_tree) or not get_parent().is_visible_in_tree():
		return
	for path in files:
		if path.get_extension().to_lower() == "zip":
			_pending.append(path)
	if not _pending.is_empty():
		set_process(true)


func _process(delta: float) -> void:
	# One worker per batch at a time. Only the main thread touches menus,
	# notifications, the Godot scene tree or the game's autoloads.
	if _worker and not _worker.is_alive():
		var result: Dictionary = _worker.wait_to_finish()
		_worker = null
		_notices.append(result)
		_refresh_needed = _refresh_needed or result.ok
	if not _worker and not _pending.is_empty():
		var path: String = _pending.pop_front()
		_worker = Thread.new()
		if _worker.start(Installer.install.bind(path, FileManager.MODPACKS_VOICE)) != OK:
			_worker = null
			_notices.append({"ok": false, "message": "Could not start the pack installer."})
	if _refresh_needed and not _worker and _pending.is_empty() and is_instance_valid(pack_tree):
		if pack_tree.has_finished_loading and not selection_busy(get_parent()):
			_refresh_needed = false
			# loading_finished also refreshes Aero with fresh TreeItem references.
			pack_tree.has_finished_loading = false
			pack_tree.generate_custom_list()

	_remaining -= delta
	if _remaining <= 0.0:
		if not _notices.is_empty():
			_show_toast(_notices.pop_front())
		elif is_instance_valid(_toast):
			_toast.hide()
		if not _worker and not _refresh_needed and _notices.is_empty() and _pending.is_empty() and _remaining <= 0.0:
			set_process(false)


## Switching or rebuilding the native tree while the previous book is scanning
## can free its Thread before wait_to_finish(). Recheck on the next frame.
static func selection_busy(menu: Control) -> bool:
	if not is_instance_valid(menu):
		return false
	var dub := menu.find_child("ClipControlsDub", true, false)
	if is_instance_valid(dub):
		return dub.loading_screen.visible and is_instance_valid(dub.pack)
	if not (menu is ClipSelectionMenuBase):
		return false
	var host := (menu as ClipSelectionMenuBase).clip_book_container
	if not is_instance_valid(host) or host.get_child_count() == 0:
		return false
	var book := host.get_child(-1) as ClipSelectionBook
	if not is_instance_valid(book):
		return false
	if is_instance_valid(book.selector):
		# ClipBookAllVoicePacks clears its sampling label only on selector.finished.
		var sampler := book.find_child("ClipBookAllVoicePacks", true, false)
		return is_instance_valid(sampler) and sampler.label.text.begins_with("Sampling")
	return book.loading_screen.visible


func _show_toast(result: Dictionary) -> void:
	if not is_instance_valid(_toast):
		var sidebar := get_parent().find_child("LeftSidebar", true, false) as VBoxContainer
		if not sidebar:
			return
		_toast = Label.new()
		_toast.name = "CVPlusInstallNotice"
		_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_toast.max_lines_visible = 2
		_toast.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_toast.add_theme_font_size_override("font_size", 12)
		sidebar.add_child(_toast)
	_toast.set_meta("success", result.ok)
	_toast.text = result.message
	_style_toast()
	_toast.show()
	_remaining = 3.2


func _style_toast() -> void:
	if not is_instance_valid(_toast):
		return
	var color := AeroTheme.GREEN_OK if _toast.get_meta("success") else AeroTheme.RED_WARN
	var style := AeroTheme.glass(AeroTheme.GLASS_PANEL, color, 10, 1)
	style.content_margin_top = 5
	style.content_margin_bottom = 5
	_toast.add_theme_stylebox_override("normal", style)
	_toast.add_theme_color_override("font_color", color)
