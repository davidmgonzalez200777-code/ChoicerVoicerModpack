class_name ZipPackInstaller
extends RefCounted

## ZIPReader only exposes complete, inflated buffers. Bound them *before*
## reading any entry. Keep the spelling of the game-recognized extensions
## in sync with VD and the reserved filenames with PackInfo.
const MAX_MEMBERS := 8192
const MAX_FILE_BYTES := 512 * 1024 * 1024
const MAX_PACK_BYTES := 1024 * 1024 * 1024
const AUDIO := ["wav", "mp3", "ogg", "WAV", "MP3", "OGG"]
const RESERVED_AUDIO := ["_backing_track", "_ignore_", "_dubrecord_freestyle"]
const SUPPORT := ["png", "jpg", "jpeg", "ogv", "ini", "cfg", "txt", "md", "json", "csv", "srt"]
const DEVICES := ["con", "conin$", "conout$", "prn", "aux", "nul", "clock$"]


static func _error(message: String) -> Dictionary:
	return {"ok": false, "message": message, "name": ""}


static func _safe_part(part: String) -> bool:
	# Reject Win32 alternate data streams, device aliases, trailing dots/spaces,
	# and path elements that some filesystems would normalize to another name.
	if part.is_empty() or part.length() > 255 or part.ends_with(".") or part.ends_with(" "):
		return false
	for c in part:
		if c.unicode_at(0) < 32 or c in "/\\:*?\"<>|":
			return false
	var stem := part.get_slice(".", 0).strip_edges().to_lower()
	if stem in DEVICES:
		return false
	if stem.length() == 4 and stem.left(3) in ["com", "lpt"] and stem.right(1) in "0123456789¹²³":
		return false
	return true


static func is_safe_path(path: String) -> bool:
	var clean := path.replace("\\", "/").trim_suffix("/")
	var parts := clean.split("/")
	if clean.is_empty() or clean.length() > 1024 or parts.size() > 24:
		return false
	for part in parts:
		if not _safe_part(part):
			return false
	return true


## Verify the classic ZIP central directory. ZIPReader has no size or link API.
## Refuse split, encrypted, ZIP64 and special-file entries, and cross-check
## every name against the reader so the limits apply to the bytes we extract.
static func _scan(file: FileAccess, zip: ZIPReader) -> Dictionary:
	var length := file.get_length()
	if length < 22 or length > MAX_PACK_BYTES:
		return _error("Invalid ZIP or archive larger than 1 GiB.")
	var tail_size := mini(length, 65535 + 22)
	file.seek(length - tail_size)
	var tail := file.get_buffer(tail_size)
	var end := tail.size() - 22
	while end >= 0:
		if tail.decode_u32(end) == 0x06054b50 and end + 22 + tail.decode_u16(end + 20) == tail.size():
			break
		end -= 1
	if end < 0:
		return _error("This file is not a complete ZIP archive.")
	var count := tail.decode_u16(end + 10)
	var start := tail.decode_u32(end + 16)
	var limit := length - tail_size + end
	if count == 0 or count > MAX_MEMBERS or tail.decode_u32(end + 4) != 0 or tail.decode_u16(end + 8) != count:
		return _error("Use a single ZIP with 1–8192 entries.")
	if start + tail.decode_u32(end + 12) != limit or zip.open(file.get_path()) != OK:
		return _error("Unsupported or damaged ZIP directory.")
	var names := zip.get_files()
	if names.size() != count:
		return _error("Ambiguous ZIP directory.")

	var total := 0
	var files: Dictionary = {}
	var seen: Dictionary = {}
	var root := ""
	var playable := false
	file.seek(start)
	for entry in names:
		var head := file.get_buffer(46)
		if head.size() != 46 or head.decode_u32(0) != 0x02014b50:
			return _error("Invalid ZIP entry.")
		var name_size := head.decode_u16(28)
		var extra := head.decode_u16(30) + head.decode_u16(32)
		if file.get_position() + name_size + extra > limit or file.get_buffer(name_size) != entry.to_utf8_buffer():
			return _error("Invalid or ambiguous ZIP filename.")
		file.seek(file.get_position() + extra)
		if not is_safe_path(entry):
			return _error("Unsafe path in ZIP. No files installed.")
		var attrs := head.decode_u32(38)
		var kind := (attrs >> 28) & 15
		if kind not in [0, 4, 8] or attrs & 0x400:
			return _error("Links and special files are not allowed.")
		if head.decode_u16(8) & 1 or head.decode_u16(10) not in [0, 8]:
			return _error("Use an unencrypted ZIP with Store or Deflate.")
		var size := head.decode_u32(24)
		total += size
		if size > MAX_FILE_BYTES or total > MAX_PACK_BYTES:
			return _error("Limit is 512 MiB per file and 1 GiB per pack.")
		var path := entry.replace("\\", "/")
		var key := path.trim_suffix("/").to_lower()
		if seen.has(key):
			return _error("ZIP has conflicting filenames.")
		seen[key] = true
		if path.ends_with("/") or path.begins_with("__MACOSX/") or path.get_file().to_lower() in [".ds_store", "thumbs.db"]:
			continue
		var ext := path.get_extension()
		if ext in AUDIO:
			if path.get_file().get_basename().to_lower() not in RESERVED_AUDIO:
				playable = true
		elif ext.to_lower() not in SUPPORT:
			return _error("Unsupported pack file: " + path.get_file())
		if files.is_empty():
			root = path.get_slice("/", 0) + "/"
		if not path.begins_with(root):
			root = ""
		files[entry] = size
	if file.get_position() != limit:
		return _error("Unexpected ZIP directory data.")
	if not playable:
		return _error("No voice clips found. Include WAV, MP3 or OGG audio.")
	return {"ok": true, "files": files, "prefix": root}


static func _valid_media(path: String, bytes: PackedByteArray) -> bool:
	# The base WAV parser reads these fixed offsets and requires a data chunk.
	var n := bytes.size()
	match path.get_extension().to_lower():
		"wav":
			if n < 45 or bytes.decode_u32(0) != 0x46464952 or bytes.decode_u32(8) != 0x45564157:
				return false
			if bytes.decode_u16(22) not in [1, 2] or bytes.decode_u32(24) == 0 or bytes.decode_u16(34) not in [8, 16]:
				return false
			var pos := 12
			while pos + 8 <= n:
				var size := bytes.decode_u32(pos + 4)
				if bytes.decode_u32(pos) == 0x61746164:
					return size > 0 and pos + 8 + size <= n
				pos += 8 + size + (size & 1)
			return false
		"mp3":
			if n < 10:
				return false
			var pos := 0
			if bytes.slice(0, 3) == "ID3".to_ascii_buffer():
				pos = 10 + (bytes[6] << 21) + (bytes[7] << 14) + (bytes[8] << 7) + bytes[9]
			# Tolerate leading padding before the first MPEG audio frame.
			for i in range(pos, mini(pos + 4096, n - 4)):
				if bytes[i] == 0xff and (bytes[i + 1] & 0xe6) == 0xe2:
					return true
			return false
		"ogg", "ogv":
			return n > 32 and bytes.decode_u32(0) == 0x5367674f
		"png":
			return n > 24 and bytes.decode_u32(0) == 0x474e5089
		"jpg", "jpeg":
			return n > 4 and bytes.decode_u16(0) == 0xd8ff
	return true


static func _extract(zip: ZIPReader, plan: Dictionary, stage: String) -> String:
	for entry: String in plan.files:
		var path := entry.replace("\\", "/").trim_prefix(plan.prefix)
		var target := stage.path_join(path)
		if not target.simplify_path().begins_with(stage + "/"):
			return "Unsafe path in ZIP."
		var bytes := zip.read_file(entry)
		if bytes.size() != plan.files[entry] or not _valid_media(path, bytes):
			return "Invalid or damaged media: " + path.get_file()
		if DirAccess.make_dir_recursive_absolute(target.get_base_dir()) != OK or FileAccess.file_exists(target):
			return "Conflicting pack paths or folder unavailable."
		var out := FileAccess.open(target, FileAccess.WRITE)
		if not out:
			return "Cannot create " + path.get_file()
		out.store_buffer(bytes)
		out.flush()
		var failed := out.get_error() != OK or out.get_length() != bytes.size()
		out.close()
		if failed:
			return "Cannot write pack. Check free space."
	return ""


static func _remove_stage(path: String) -> void:
	var dir := DirAccess.open(path)
	if not dir:
		return
	dir.include_hidden = true
	for item in dir.get_files():
		dir.remove(item)
	for item in dir.get_directories():
		if dir.is_link(item):
			dir.remove(item)
		else:
			_remove_stage(path.path_join(item))
	DirAccess.remove_absolute(path)


## Extract to a private sibling first. A failed install never exposes partial
## files to VoicePackTree, and a prior installation is never merged or replaced.
static func install(zip_path: String, packs_dir: String) -> Dictionary:
	if zip_path.get_extension().to_lower() != "zip":
		return _error("Drop a .zip voice or dub pack.")
	var file := FileAccess.open(zip_path, FileAccess.READ)
	if not file:
		return _error("Cannot open this ZIP file.")
	var zip := ZIPReader.new()
	var plan := _scan(file, zip)
	if not plan.ok:
		return plan
	var folder := str(plan.prefix).trim_suffix("/")
	if folder.is_empty():
		folder = zip_path.get_file().get_basename()
	if not _safe_part(folder):
		return _error("Choose a safe filename for the ZIP.")
	var base := ProjectSettings.globalize_path(packs_dir).simplify_path().trim_suffix("/")
	if not base.is_absolute_path() or DirAccess.make_dir_recursive_absolute(base) != OK:
		return _error("Cannot open the voice packs folder.")
	var dest := base.path_join(folder)
	var dir := DirAccess.open(base)
	if not dir or dir.dir_exists(folder) or dir.file_exists(folder) or dir.is_link(folder):
		return _error("Pack already exists: " + folder)
	var stage := base.get_base_dir().path_join(".cvplus-" + Crypto.new().generate_random_bytes(16).hex_encode())
	if DirAccess.make_dir_absolute(stage) != OK:
		return _error("Cannot create a temporary pack folder.")
	var reason := _extract(zip, plan, stage)
	zip.close()
	if reason.is_empty():
		if not dir.dir_exists(folder) and not dir.file_exists(folder) and not dir.is_link(folder) and DirAccess.rename_absolute(stage, dest) == OK:
			return {"ok": true, "name": folder, "message": "✓ Installed pack: %s!" % folder}
		reason = "Cannot move pack to " + folder
	_remove_stage(stage)
	return _error(reason)
