extends PanelContainer

signal preview_requested(entry: Dictionary)
signal start_requested(entry: Dictionary)
signal preroll_changed(value: float)

var entry: Dictionary


func set_entry(value: Dictionary) -> void:
	entry = value
	var title := get_node_or_null("%SpotlightTitle") as Label
	if title != null:
		title.text = str(value.get("title", ""))


func set_preroll(value: float) -> void:
	ModConfig.set_preroll(value)
	var label := get_node_or_null("%PrerollValue") as Label
	if label != null:
		label.text = "OFF" if ModConfig.preroll_seconds <= 0.0 else "%.2fs" % ModConfig.preroll_seconds
