class_name Sites
extends Node
## The free dig sites, kept in files so they are still there next time. There
## are [constant SLOTS] of them, one file each in [member dir].
##
## A file has two parts. The first is small and says what the level menu
## shows: when it was saved, how long it has been played and a picture. The
## second is everything on the site: for each saved thing in the scene, by
## name, whatever its save_state() returned (see main.gd). Things a file doesn't
## mention start as new, so files from before something was added still open.
##
## Files are packed and written in the background, to a temporary file that
## replaces the old one once it is complete.

## The site in [param slot] couldn't be written.
signal write_failed(slot: int, why: String)

const SLOTS := 5
## Raise this when older versions of the game couldn't read the files any more.
const FORMAT := 1
const MAGIC := "DIGSITE\n"
## Unpacked, a file is never bigger than this. With fine_cells and everything on
## the site dug, flooded and driven over it would be about 400 MB.
const MOST_BYTES := 1 << 30

## Tests use a folder of their own.
var dir := "user://sites":
	set(v):
		finish_writing()
		dir = v
		refresh()
## The site being played, or -1.
var open_slot := -1

var _info: Array[Dictionary] = []  ## first part of each file, {} if there is none
var _problems: Array[String] = []  ## why each file can't be opened, or ""
var _task := -1  ## background write, or -1
var _task_slot := -1
var _task_error := ""
var _before := []  ## what _info and _problems had for that slot, in case it fails


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # saves finish while the menu is up
	refresh()


func _process(_delta: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		finish_writing()


func _exit_tree() -> void:
	finish_writing()


## Looks at the files again.
func refresh() -> void:
	_info.clear()
	_problems.clear()
	for k in SLOTS:
		_info.append({})
		_problems.append("")
		if FileAccess.file_exists(path(k)):
			var f := _open_file(k)
			if f:
				_info[k] = _read_info(f, k)


func path(slot: int) -> String:
	return dir.path_join("site_%d.site" % (slot + 1))


## True if there is a file in [param slot], readable or not.
func used(slot: int) -> bool:
	return not _info[slot].is_empty() or _problems[slot] != ""


## What the menu shows about a site: "saved" (unix time), "played" (s) and
## "picture" (JPEG). Empty if there is nothing to show.
func info(slot: int) -> Dictionary:
	return _info[slot]


## Why the site in [param slot] can't be opened, or "".
func problem(slot: int) -> String:
	return _problems[slot]


## Notes that a site turned out to be unusable. Its file is left alone.
func set_problem(slot: int, why: String) -> void:
	_problems[slot] = why


## The site to carry on with: the one saved last, else the first empty slot.
## -1 if there is neither.
func latest() -> int:
	var best := -1
	for k in SLOTS:
		if _problems[k] == "" and not _info[k].is_empty() \
				and (best < 0 or _info[k].saved > _info[best].saved):
			best = k
	if best < 0:
		for k in SLOTS:
			if not used(k):
				return k
	return best


## Saves [param things] (name -> state) in [param slot] in the background.
## Nothing in it may change afterwards, so it has to hold copies. A state can also
## be a Callable that returns it, for what takes long: that is called in the
## background.
func save_site(slot: int, about: Dictionary, things: Dictionary) -> void:
	finish_writing()
	# The menu shows it as saved at once.
	_before = [_info[slot], _problems[slot]]
	_info[slot] = about
	_problems[slot] = ""
	_task_slot = slot
	_task_error = ""
	_task = WorkerThreadPool.add_task(_write.bind(path(slot), about.duplicate(), things), false, "Save site")


## Waits for the background write, if there is one.
func finish_writing() -> void:
	if _task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if _task_error != "":
		# The file there, if any, is still the one from before.
		_info[_task_slot] = _before[0]
		_problems[_task_slot] = _before[1]
		push_warning("Couldn't save %s: %s" % [path(_task_slot), _task_error])
		write_failed.emit(_task_slot, _task_error)


## Everything on the site in [param slot], as given to [method save_site].
## Empty if it can't be read; [method problem] then says why.
func load_site(slot: int) -> Dictionary:
	finish_writing()
	_problems[slot] = ""
	var f := _open_file(slot)
	if f == null:
		return {}
	var about := _read_info(f, slot)
	if about.is_empty():
		return {}
	var packed := _read_block(f)
	var raw := PackedByteArray()
	# Room for the size it gives is made before anything is unpacked.
	if about.size is int and about.size > 0 and about.size <= MOST_BYTES and not packed.is_empty():
		raw = packed.decompress(about.size, FileAccess.COMPRESSION_ZSTD)
	var things: Variant = bytes_to_var(raw) if not raw.is_empty() and raw.size() == about.size else null
	if not things is Dictionary:
		_problems[slot] = "The file is damaged."
		return {}
	return things


func erase(slot: int) -> void:
	finish_writing()
	if FileAccess.file_exists(path(slot)):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path(slot)))
	refresh()


func _open_file(slot: int) -> FileAccess:
	var f := FileAccess.open(path(slot), FileAccess.READ)
	if f == null:
		_problems[slot] = "The file can't be read (%s)." % error_string(FileAccess.get_open_error())
	return f


func _read_info(f: FileAccess, slot: int) -> Dictionary:
	if f.get_buffer(MAGIC.length()) != MAGIC.to_ascii_buffer():
		_problems[slot] = "The file is damaged."
		return {}
	if f.get_32() > FORMAT:
		_problems[slot] = "It was made with a newer version of the game."
		return {}
	var block := _read_block(f)
	var about: Variant = bytes_to_var(block) if not block.is_empty() else null
	if not about is Dictionary or not about.has_all(["saved", "played", "picture", "size"]):
		_problems[slot] = "The file is damaged."
		return {}
	return about


## A block is its length and then its bytes. Empty if the file ends too soon.
func _read_block(f: FileAccess) -> PackedByteArray:
	var size := f.get_64()
	if size <= 0 or size > f.get_length() - f.get_position():
		return PackedByteArray()
	return f.get_buffer(size)


## Runs on a background thread.
func _write(to: String, about: Dictionary, things: Dictionary) -> void:
	for id: String in things:
		if things[id] is Callable:
			things[id] = things[id].call()
	var raw := var_to_bytes(things)
	about.size = raw.size()
	var head := var_to_bytes(about)
	var body := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(to.get_base_dir()))
	if err != OK:
		_task_error = error_string(err)
		return
	var f := FileAccess.open(to + ".tmp", FileAccess.WRITE)
	if f == null:
		_task_error = error_string(FileAccess.get_open_error())
		return
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_32(FORMAT)
	for block: PackedByteArray in [head, body]:
		f.store_64(block.size())
		f.store_buffer(block)
	f.flush()
	err = f.get_error()
	var written := f.get_length()
	f.close()
	if err == OK and written != MAGIC.length() + 4 + 16 + head.size() + body.size():
		err = ERR_FILE_CANT_WRITE  # the disk is full
	if err == OK:
		err = DirAccess.rename_absolute(ProjectSettings.globalize_path(to + ".tmp"),
				ProjectSettings.globalize_path(to))
	if err != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(to + ".tmp"))
		_task_error = error_string(err)
