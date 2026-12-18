class_name AeroTheme
extends RefCounted

const NAMES: Array[String] = [
	"Aero Cyan", "Wii Classic White", "PS3 XMB Smoked Glass", "Frutiger Eco",
]

# Keep the old CV+ color names available to the HUD, meter and carousel.
# Border and accent text are distinct: ice blue is too pale for text on snow.
const PALETTES := {
	"Aero Cyan": {
		"panel": Color("0a1729db"), "sub": Color("0f243be0"),
		"card": Color("0d1c30d6"), "focus": Color("143659f0"),
		"border": Color("38bdf8"), "glow": Color("8ae6ff"),
		"strong": Color.WHITE, "body": Color("d6e8f7"), "muted": Color("abc9de"),
		"accent": Color("8ae6ff"), "sheen": Color("dcf9ff"),
	},
	"Wii Classic White": {
		"panel": Color("f8fafceb"), "sub": Color("f1f8ffed"),
		"card": Color("ffffffea"), "focus": Color("daf1fffa"),
		"border": Color("38bdf8"), "glow": Color("0895d2"),
		"strong": Color("0f172a"), "body": Color("172b42"), "muted": Color("405976"),
		"accent": Color("075985"), "sheen": Color.WHITE,
	},
	"PS3 XMB Smoked Glass": {
		"panel": Color("090d16e0"), "sub": Color("151c28e8"),
		"card": Color("101723da"), "focus": Color("1c304bf5"),
		"border": Color("cbd5e1"), "glow": Color("60a5fa"),
		"strong": Color("f8fafc"), "body": Color("dce4f0"), "muted": Color("b3bfce"),
		"accent": Color("9acfff"), "sheen": Color("edf4ff"),
	},
	"Frutiger Eco": {
		"panel": Color("042827e8"), "sub": Color("083d38ed"),
		"card": Color("08322fe0"), "focus": Color("095044f5"),
		"border": Color("10b981"), "glow": Color("84cc16"),
		"strong": Color("f3fffa"), "body": Color("d3f9e7"), "muted": Color("a2d8c9"),
		"accent": Color("bdff62"), "sheen": Color("c0ffda"),
	},
}

static var current_name: String
static var GLASS_PANEL: Color
static var GLASS_SUB: Color
static var CARD_BASE: Color
static var CARD_FOCUS: Color
static var CYAN: Color
static var CYAN_BRIGHT: Color
static var CYAN_SOFT: Color
static var TEXT: Color
static var SILVER: Color
static var MUTED: Color
static var ACCENT: Color
static var FOCUS: Color
static var SHEEN: Color
static var GOLD: Color
static var RED_WARN: Color
static var GREEN_OK: Color
const TRACK := Color("071824")


static func _static_init() -> void:
	set_palette(NAMES[0])


static func set_palette(requested: String) -> void:
	current_name = requested if PALETTES.has(requested) else NAMES[0]
	var colors: Dictionary = PALETTES[current_name]
	GLASS_PANEL = colors.panel
	GLASS_SUB = colors.sub
	CARD_BASE = colors.card
	CARD_FOCUS = colors.focus
	CYAN = colors.border
	CYAN_SOFT = Color(CYAN, 0.54)
	FOCUS = colors.glow
	TEXT = colors.strong
	SILVER = colors.body
	MUTED = colors.muted
	ACCENT = colors.accent
	CYAN_BRIGHT = ACCENT
	SHEEN = colors.sheen
	var light := TEXT.get_luminance() < 0.5
	GOLD = Color("915100") if light else Color("ffda55")
	RED_WARN = Color("aa1536") if light else Color("ff8585")
	GREEN_OK = Color("076446") if light else Color("5bedac")


static func glass(bg: Color = GLASS_PANEL, border: Color = CYAN_SOFT, radius: int = 12, border_width: int = 2) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.set_border_width_all(border_width)
	box.set_corner_radius_all(radius)
	box.shadow_color = Color(0.0, 0.0, 0.0, 0.22)
	box.shadow_size = 5
	box.shadow_offset = Vector2(0, 2)
	return box


static func glow_focus(radius: int = 14) -> StyleBoxFlat:
	var box := glass(CARD_FOCUS, FOCUS, radius, 2)
	box.shadow_color = Color(FOCUS, 0.40)
	box.shadow_size = 11
	return box


static func pill(active: bool = false, pad_h: int = 0, pad_v: int = 0) -> StyleBoxFlat:
	var box := glass(CARD_FOCUS if active else GLASS_SUB, FOCUS if active else CYAN_SOFT, 10, 2 if active else 1)
	if pad_h > 0:
		box.content_margin_left = pad_h
		box.content_margin_right = pad_h
	if pad_v > 0:
		box.content_margin_top = pad_v
		box.content_margin_bottom = pad_v
	return box


static func _button_text(btn: Button, active: bool) -> void:
	btn.add_theme_color_override("font_color", TEXT if active else SILVER)
	btn.add_theme_color_override("font_hover_color", TEXT)
	btn.add_theme_color_override("font_pressed_color", ACCENT)
	btn.add_theme_color_override("font_hover_pressed_color", ACCENT)
	btn.add_theme_color_override("font_focus_color", TEXT)
	btn.add_theme_color_override("font_disabled_color", Color(MUTED, 0.68))


static func apply_gloss_button(btn: Button, active: bool = false, pad_h: int = 8, pad_v: int = 4) -> void:
	if not is_instance_valid(btn):
		return
	if btn.custom_minimum_size.x > 0 and btn.custom_minimum_size.x < 44:
		pad_h = 2
	var normal := pill(active, pad_h, pad_v)
	if active:
		# Luminous aqua background via StyleBox only — never an overlay on text.
		normal.bg_color = Color("0284c7").lerp(CYAN, 0.30)
		normal.border_color = Color("8ae6ff")
	var hover := pill(true, pad_h, pad_v)
	hover.bg_color = CARD_FOCUS.lerp(SHEEN, 0.08)
	var pressed := pill(true, pad_h, pad_v)
	pressed.bg_color = CARD_FOCUS.lerp(CYAN, 0.09)
	var disabled_box := pill(false, pad_h, pad_v)
	disabled_box.bg_color = Color(CARD_BASE, 0.56)
	disabled_box.border_color = Color(CYAN, 0.18)
	disabled_box.shadow_size = 0
	var focus := glass(Color.TRANSPARENT, FOCUS, 10, 2)
	focus.shadow_size = 0
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("disabled", disabled_box)
	btn.add_theme_stylebox_override("focus", focus)
	_button_text(btn, active)
	if btn is OptionButton:
		_style_popup(btn as OptionButton)
	btn.set_meta("cv_aero_active", active)
	var shine := _draw_highlight.bind(btn)
	if not btn.draw.is_connected(shine):
		btn.draw.connect(shine)


static func _draw_highlight(btn: Button) -> void:
	# Deliberately draws NOTHING. The earlier gloss rectangles rendered on top
	# of Button text and cut the labels in half. All button styling now lives
	# exclusively in StyleBoxFlat backgrounds set by apply_gloss_button().
	if not is_instance_valid(btn) or not btn.is_inside_tree():
		return


## Frutiger Aero glass sheen: a soft white-to-transparent top reflection.
static func apply_sheen(control: Control) -> void:
	if not is_instance_valid(control):
		return
	var cb := _draw_sheen.bind(control)
	if not control.draw.is_connected(cb):
		control.draw.connect(cb)


static func _draw_sheen(control: Control) -> void:
	if not is_instance_valid(control) or not control.is_inside_tree():
		return
	if control.size.x < 10.0 or control.size.y < 8.0:
		return
	for i in 2:
		control.draw_rect(Rect2(1.0, 1.0 + float(i) * 2.0, control.size.x - 2.0, 2.0),
			Color(1, 1, 1, 0.09 - float(i) * 0.04))


static func _style_popup(btn: OptionButton) -> void:
	btn.add_theme_constant_override("modulate_arrow", 1)
	btn.add_theme_constant_override("arrow_margin", 8)
	var menu := btn.get_popup()
	var panel := glass(Color(GLASS_PANEL, 1.0), CYAN, 9, 1)
	panel.shadow_size = 0
	panel.set_content_margin_all(5)
	var selected := glass(CARD_FOCUS, CYAN_SOFT, 5, 1)
	selected.shadow_size = 0
	menu.add_theme_stylebox_override("panel", panel)
	menu.add_theme_stylebox_override("hover", selected)
	menu.add_theme_color_override("font_color", SILVER)
	menu.add_theme_color_override("font_hover_color", TEXT)
	menu.add_theme_font_size_override("font_size", btn.get_theme_font_size("font_size"))
	menu.add_theme_constant_override("v_separation", 8)


# Apply only to mod-owned nodes. Dynamic status colors are set by their owner afterwards.
static func apply_text(root: Node) -> void:
	if root is Label:
		root.add_theme_color_override("font_color", SILVER)
	elif root is OptionButton:
		apply_gloss_button(root)
	elif root is CheckBox:
		_button_text(root, false)
		root.add_theme_color_override("checkbox_checked_color", ACCENT)
		root.add_theme_color_override("checkbox_unchecked_color", MUTED)
		# Crisp rounded pill toggle switches instead of square native boxes.
		var on := pill(true, 6, 2)
		on.corner_radius_top_left = 10
		on.corner_radius_bottom_left = 10
		on.corner_radius_top_right = 10
		on.corner_radius_bottom_right = 10
		var off := pill(false, 6, 2)
		off.corner_radius_top_left = 10
		off.corner_radius_bottom_left = 10
		off.corner_radius_top_right = 10
		off.corner_radius_bottom_right = 10
		root.add_theme_stylebox_override("checked", on)
		root.add_theme_stylebox_override("unchecked", off)
	elif root is LineEdit:
		root.add_theme_color_override("font_color", TEXT)
		root.add_theme_color_override("font_placeholder_color", MUTED)
		root.add_theme_color_override("font_selected_color", TEXT)
		root.add_theme_color_override("caret_color", TEXT)
		root.add_theme_color_override("selection_color", Color(CYAN, 0.32))
		root.add_theme_color_override("clear_button_color", MUTED)
		root.add_theme_color_override("clear_button_color_pressed", ACCENT)
	elif root is HSlider:
		var track := glass(Color(MUTED, 0.25), Color.TRANSPARENT, 3, 0)
		track.set_content_margin_all(3)
		track.shadow_size = 0
		var filled := track.duplicate() as StyleBoxFlat
		filled.bg_color = FOCUS
		root.add_theme_stylebox_override("slider", track)
		root.add_theme_stylebox_override("grabber_area", filled)
		root.add_theme_stylebox_override("grabber_area_highlight", filled)
	for child in root.get_children():
		if child is Control:
			apply_text(child)
