extends RefCounted

const Palette = preload("res://mods/cv_plus/ui_pack_scroller/AeroTheme.gd")


static func run(check: Callable) -> void:
	var original := Palette.current_name
	var button := OptionButton.new()
	var seen: Array[Color] = []
	check.call(Palette.NAMES.size() == 4, "Four console themes")
	for title in Palette.NAMES:
		Palette.set_palette(title)
		var panel := Palette.glass()
		var focused := Palette.glow_focus()
		Palette.apply_gloss_button(button)
		check.call(Palette.current_name == title and not seen.has(panel.bg_color), title + " unique palette")
		seen.append(panel.bg_color)
		check.call(panel.bg_color == Palette.GLASS_PANEL and panel.border_width_top == 2, title + " glass")
		check.call(focused.border_color == Palette.FOCUS and focused.shadow_size > 0, title + " focus")
		check.call(button.get_theme_stylebox("normal").bg_color == Palette.GLASS_SUB, title + " control refresh")
		check.call(button.get_popup().get_theme_color("font_color") == Palette.SILVER, title + " menu refresh")
		var a := panel.bg_color.srgb_to_linear().get_luminance()
		var b := Palette.TEXT.srgb_to_linear().get_luminance()
		check.call((maxf(a, b) + 0.05) / (minf(a, b) + 0.05) >= 4.5, title + " readable text")
		for color: Color in Palette.PALETTES[title].values():
			var valid := true
			for component in [color.r, color.g, color.b, color.a]:
				valid = valid and is_finite(component) and component >= 0.0 and component <= 1.0
			check.call(valid, title + " valid color")
	check.call(button.draw.get_connections().size() == 1, "Changing theme never stacks gloss draws")
	Palette.set_palette("unknown")
	check.call(Palette.current_name == "Aero Cyan", "Unknown theme falls back to Aero Cyan")
	Palette.set_palette(original)
	button.free()
