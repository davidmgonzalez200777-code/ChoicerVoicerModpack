extends RefCounted

const Installer := preload("res://mods/cv_plus/packs/ZipPackInstaller.gd")


static func _archive(path: String, entries: Dictionary) -> bool:
	var zip := ZIPPacker.new()
	if zip.open(path) != OK:
		return false
	for key in entries:
		if zip.start_file(key) != OK or zip.write_file(entries[key]) != OK or zip.close_file() != OK:
			zip.close()
			return false
	return zip.close() == OK


static func run(check: Callable) -> void:
	for bad in ["../evil.txt", "a/../b.wav", "..\\evil.txt", "/evil", "\\\\host\\path", "C:/path", "folder/file:stream", "aux.txt", "sub/CON", "sub./audio.wav"]:
		check.call(not Installer.is_safe_path(bad), "Reject " + bad)
	check.call(Installer.is_safe_path("My Pack/Voices/01.wav"), "Accept nested clip path")

	# Automatic cleanup, completely independent from the user's installed packs.
	var temp := DirAccess.create_temp("cv-plus-zip")
	check.call(is_instance_valid(temp), "Create temporary ZIP fixture")
	if not temp:
		return
	var root := temp.get_current_dir().replace("\\", "/")
	var packs := root.path_join("packs")
	var path := root.path_join("Test Pack.zip")
	# Two frames of 16-bit mono PCM at 8 kHz.
	var wav := "524946462800000057415645666d74201000000001000100401f0000803e000002001000646174610400000000000100".hex_decode()
	var text := "test".to_utf8_buffer()
	check.call(_archive(path, {"01.wav": wav, "../evil.txt": text}), "Build traversal ZIP")
	var result := Installer.install(path, packs)
	check.call(not result.ok and "Unsafe" in result.message and not temp.file_exists("evil.txt") and not temp.dir_exists("packs/Test Pack"), "Reject actual ZIP traversal before writing files")
	check.call(_archive(path, {"_backing_track.wav": wav, "README.txt": text}), "Build empty voice pack")
	check.call(not Installer.install(path, packs).ok, "Backing track alone cannot form a voice pack")
	check.call(_archive(path, {"01.wav": wav, "02.wav": text}), "Build corrupt audio ZIP")
	check.call(not Installer.install(path, packs).ok and not temp.dir_exists("packs/Test Pack"), "No partial pack on bad media")
	check.call(_archive(path, {"01.wav": wav, "01.txt": text}), "Build root pack")
	result = Installer.install(path, packs)
	check.call(result.ok and result.name == "Test Pack", "Install loose clips into ZIP-named folder")
	check.call(temp.file_exists("packs/Test Pack/01.wav") and FileAccess.get_file_as_bytes(packs.path_join("Test Pack/01.wav")) == wav, "Preserve clip bytes")
	check.call(not Installer.install(path, packs).ok, "Never replace existing pack")
	check.call(_archive(path, {"Voices/Clip 01.wav": wav, "Voices/Part 2/02.wav": wav}), "Build wrapped pack")
	result = Installer.install(path, packs)
	check.call(result.ok and result.name == "Voices" and temp.file_exists("packs/Voices/Part 2/02.wav"), "Preserve one wrapper and nested subfolders")
	temp.include_hidden = true
	check.call(temp.get_directories().size() == 1, "No abandoned staging directories")
