extends RefCounted
## What this headset knows about one server project, kept in PRIVATE storage (user://didsa-cloud-state/<key>/state.json, see cloud_paths.gd), never in the visible mirror
## folder: deleting the mirror cannot delete the queue.
##
##   files    path -> {version, sha256, size, modified_at, modified_by, part_id}   each file AS LAST SYNCED: the version a save is sent as replacing (its base) and
##                                                                                  the hash the mirror file is compared with to tell a local change
##   tree     path -> the same                                                       the store's file list at the last contact (what is "not downloaded", and the
##                                                                                  offline answer of the moved-files part index)
##   queue    path -> {base (int or null = create), queued_at_ms, sha (of the mirror file when last seen), clash (null or {reason, current_version, deleted, moved_to,
##                     modified_by, modified_at}), reconciled (the store's version this save was last weighed against, or null)}
##   mine     path -> {at_ms, fresh}   bytes kept in mine/ after Take theirs, until the next sync after the one that finishes the resolution (`fresh` is true until
##                                     one sync has gone by; the following successful sync with nothing queued drops it)
##   ignored  path -> sha         a file the user chose to keep local only (a save the store will not take); a later change to the file queues it again
##   behind   path -> version     a file this session holds that the store has a newer version of (it is NOT refreshed under the open session)
##   uploads  path -> {id, sha, size, at_ms}   a chunked upload that has begun (S4): kept so a closed app resumes it instead of starting a 150 MB file again
##   stat     path -> {size, mtime, sha, seen}  the last hash of each mirror file and when it was taken (S4): a restart does not re-hash a file whose size and modified time
##                                              are unchanged (and which was not modified within a second of being hashed)
##   used     path -> ms          when a file was last opened or downloaded here (S4: the clean-up of the local copy removes the least recently used first)
##   cursor   String              where the store's change feed was last read ("" = never)
##
## Writes are atomic (temp file, then rename), so a kill mid-save leaves the last good file. A state file that can't be read starts clean (the mirror still has the
## files; the next sync recognises every file whose bytes equal the store's, and queues the rest as new files).

const CloudFiles := preload("res://scripts/cloud/cloud_files.gd")

var dir := ""
var files: Dictionary = {}
var tree: Dictionary = {}
var queue: Dictionary = {}
var mine: Dictionary = {}
var ignored: Dictionary = {}
var behind: Dictionary = {}
var uploads: Dictionary = {}
var stat: Dictionary = {}
var used: Dictionary = {}
var cursor := ""
var last_synced_ms := 0
var load_error := ""
var store_url := "" ## which store and project this state belongs to (so the landing can list what is waiting without asking the network)
var project := ""
var mirror := "" ## the folder of its local copies: `files`, `queue`, `ignored` and `stat` are about the files in THIS folder
var adopted := false ## (memory only) known_from_elsewhere() took a copy for a version of the store: the cursor of a sync that was already going does not cover it
var former: Dictionary = {} ## the folders before it -> {files, queue, ignored, stat}, each about its own (the folder setting can be changed, and the files stay where they were;
	## access to Documents can be lost for a run). One record for them all would take an old copy in one for a change of the newest version, and replace that unseen


static func open(state_dir: String) -> RefCounted:
	var state = load("res://scripts/cloud/cloud_state.gd").new()
	state.dir = state_dir
	state.load_from_disk()
	return state


func _file() -> String:
	return dir.path_join("state.json")


func load_from_disk() -> void:
	files.clear()
	tree.clear()
	queue.clear()
	mine.clear()
	ignored.clear()
	behind.clear()
	uploads.clear()
	stat.clear()
	used.clear()
	former.clear()
	cursor = ""
	last_synced_ms = 0
	load_error = ""
	if not FileAccess.file_exists(_file()):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(_file()))
	if not (parsed is Dictionary):
		load_error = "the sync state couldn't be read; starting clean (the files in the local copy are kept)"
		return
	_take_record(_record_from(parsed))
	for entry in parsed.get("tree", []):
		if entry is Dictionary and entry.has("path"):
			tree[str(entry["path"])] = _info(entry)
	var kept = parsed.get("mine", {})
	if kept is Dictionary:
		for path in kept:
			var value = kept[path]
			mine[str(path)] = {"at_ms": int(value.get("at_ms", 0)), "fresh": bool(value.get("fresh", false))} if value is Dictionary else {"at_ms": int(value), "fresh": false}
	var newer = parsed.get("behind", {})
	if newer is Dictionary:
		for path in newer:
			behind[str(path)] = int(newer[path])
	var started = parsed.get("uploads", {})
	if started is Dictionary:
		for path in started:
			var u = started[path]
			if u is Dictionary and str(u.get("id", "")) != "":
				uploads[str(path)] = {"id": str(u["id"]), "sha": str(u.get("sha", "")), "size": int(u.get("size", 0)), "at_ms": int(u.get("at_ms", 0))}
	var touched = parsed.get("used", {})
	if touched is Dictionary:
		for path in touched:
			used[str(path)] = int(touched[path])
	cursor = str(parsed.get("cursor", ""))
	last_synced_ms = int(parsed.get("last_synced_ms", 0))
	store_url = str(parsed.get("store_url", ""))
	project = str(parsed.get("project", ""))
	mirror = str(parsed.get("mirror", ""))
	var others = parsed.get("former")
	if others is Dictionary:
		for folder in others:
			if others[folder] is Dictionary:
				former[str(folder)] = _record_from(others[folder])


static func _record_from(parsed: Dictionary) -> Dictionary:
	## What is about the files in one folder: {files, queue, ignored, stat}.
	var out := {"files": {}, "queue": {}, "ignored": {}, "stat": {}}
	for entry in parsed.get("files", []):
		if entry is Dictionary and entry.has("path"):
			out["files"][str(entry["path"])] = _info(entry)
	for entry in parsed.get("queue", []):
		if entry is Dictionary and entry.has("path"):
			out["queue"][str(entry["path"])] = {
				"base": null if entry.get("base") == null else int(entry["base"]),
				"queued_at_ms": int(entry.get("queued_at_ms", 0)),
				"sha": str(entry.get("sha", "")),
				"clash": _clash(entry.get("clash")),
				"reconciled": null if entry.get("reconciled") == null else int(entry["reconciled"]),
			}
			if entry.get("uncounted", false):
				out["queue"][str(entry["path"])]["uncounted"] = true
	var skipped = parsed.get("ignored", {})
	if skipped is Dictionary:
		for path in skipped:
			out["ignored"][str(path)] = str(skipped[path])
	var seen_hashes = parsed.get("stat", {})
	if seen_hashes is Dictionary:
		for path in seen_hashes:
			var h = seen_hashes[path]
			if h is Dictionary and str(h.get("sha", "")) != "":
				out["stat"][str(path)] = {"size": int(h.get("size", -1)), "mtime": int(h.get("mtime", -1)), "sha": str(h["sha"]), "seen": int(h.get("seen", 0))}
	return out


static func _record_to(record: Dictionary) -> Dictionary:
	var out := {"files": (record["files"] as Dictionary).values(), "queue": [], "ignored": record["ignored"], "stat": record["stat"]}
	for path in record["queue"]:
		var entry: Dictionary = (record["queue"][path] as Dictionary).duplicate()
		entry["path"] = path
		out["queue"].append(entry)
	return out


func _record() -> Dictionary:
	return {"files": files, "queue": queue, "ignored": ignored, "stat": stat}


func _take_record(record: Dictionary) -> void:
	files = record["files"]
	queue = record["queue"]
	ignored = record["ignored"]
	stat = record["stat"]


func filed_in(folder: String) -> void:
	## The project is looked at over this folder of local copies from now on, with what is known of the files in it: nothing, for one it was never in. (A record from before
	## folders were kept is about the first one it is opened over.) The whole list of the store is asked for at the next contact, so that old copies are refreshed.
	if folder == mirror:
		return
	if mirror != "":
		if not files.is_empty() or not queue.is_empty() or not ignored.is_empty():
			former[mirror] = _record()
		_take_record(former[folder] if former.has(folder) else _record_from({}))
		former.erase(folder)
		for path in queue: # in use again: counted again
			queue[path].erase("uncounted")
		cursor = ""
		behind = {}
	mirror = folder


func file_old_record(folder: String, wanted: String) -> void:
	## A record from before folders were kept is about one folder, and does not say which: `folder`, the one in use, unless none of its files are there and it only stands in
	## for `wanted` (Documents, without access to it just now). Written at once, for the folder may change before anything else is.
	if mirror != "" or (files.is_empty() and queue.is_empty() and ignored.is_empty()):
		return
	mirror = folder if folder == wanted or (files.keys() + queue.keys() + ignored.keys()).any(func(path: String) -> bool: return FileAccess.file_exists(folder.path_join(path))) else wanted
	save()


func known_from_elsewhere(path: String, sha: String) -> bool:
	## A file this folder has no record of, with the very bytes of one in a folder before it (the user moved the files by hand): what is known of it goes with it. An unsent
	## save keeps the version it was based on, and is no longer waiting there; one kept local only stays so; a copy of a version of the store is that version here too, and the
	## next contact compares it with the whole store, for the feed may be past its change.
	for folder in former:
		var there: Dictionary = former[folder]
		var save = there["queue"].get(path)
		var is_save: bool = save != null and str(save["sha"]) == sha
		if not is_save and str(there["ignored"].get(path, "")) != sha:
			continue
		if there["files"].has(path):
			files[path] = (there["files"][path] as Dictionary).duplicate()
		if is_save:
			queue[path] = save
			there["queue"].erase(path)
		else:
			ignored[path] = sha
		return true
	for folder in former:
		var synced = former[folder]["files"].get(path)
		if synced != null and str(synced["sha256"]) == sha:
			files[path] = (synced as Dictionary).duplicate()
			cursor = ""
			adopted = true
			return true
	return false


func stop_counting(folder: String) -> void:
	## The user says that what waits in that folder need not be counted (the files are gone, say). Only a mark: the saves keep all that is known of them.
	if former.has(folder):
		for path in former[folder]["queue"]:
			former[folder]["queue"][path]["uncounted"] = true


func waiting_in_other_folders(counted: bool = false) -> Dictionary:
	## {folder: [paths]} with an unsent save, of the folders this project was in before. They wait there, and are sent when the folder is used again. One whose bytes the store
	## has by now is not waiting. `counted`: without those the user said need not be.
	var out := {}
	for folder in former:
		var waiting: Array = former[folder]["queue"].keys().filter(func(path: String) -> bool:
			var entry: Dictionary = former[folder]["queue"][path]
			return not (counted and entry.get("uncounted", false)) and (not tree.has(path) or str(tree[path]["sha256"]) != str(entry["sha"])))
		if not waiting.is_empty():
			out[folder] = waiting
	return out


static func _info(entry: Dictionary) -> Dictionary:
	return {"path": str(entry["path"]), "version": int(entry.get("version", 0)), "sha256": str(entry.get("sha256", "")), "size": int(entry.get("size", 0)),
		"modified_at": str(entry.get("modified_at", "")), "modified_by": str(entry.get("modified_by", "")),
		"part_id": null if entry.get("part_id") == null else str(entry["part_id"])}


static func info_from_store(entry: Dictionary) -> Dictionary:
	## A store file record ({path, size, sha256, version, modified_at, modified_by, part_id}) as this file keeps it.
	return _info(entry)


static func _clash(raw) -> Variant:
	if not (raw is Dictionary):
		return null
	return {
		"reason": str(raw.get("reason", "changed")),
		"current_version": null if raw.get("current_version") == null else int(raw["current_version"]),
		"deleted": bool(raw.get("deleted", false)),
		"moved_to": null if raw.get("moved_to") == null else str(raw["moved_to"]),
		"modified_by": str(raw.get("modified_by", "")),
		"modified_at": str(raw.get("modified_at", "")),
	}


func to_dictionary() -> Dictionary:
	var out := {"store_url": store_url, "project": project, "mirror": mirror, "former": {}, "cursor": cursor, "last_synced_ms": last_synced_ms, "tree": tree.values(), "mine": mine, "behind": behind, "uploads": uploads, "used": used}
	out.merge(_record_to(_record()))
	for folder in former:
		out["former"][folder] = _record_to(former[folder])
	return out


func save() -> String:
	## "" on success, else why not.
	if not DirAccess.dir_exists_absolute(dir):
		var made := DirAccess.make_dir_recursive_absolute(dir)
		if made != OK:
			return "couldn't make the sync state folder (error %d)" % made
	return CloudFiles.write_bytes_atomic(_file(), JSON.stringify(to_dictionary()).to_utf8_buffer())


# --- "mine" copies (bytes kept after Take theirs) -----------------------------------------------------------------------------------------------------

func _mine_file(path: String) -> String:
	return dir.path_join("mine").path_join(path.sha256_text() + ".bin")


func put_mine(path: String, bytes: PackedByteArray, now_ms: int) -> String:
	var error := CloudFiles.write_bytes_atomic(_mine_file(path), bytes)
	if error == "":
		mine[path] = {"at_ms": now_ms, "fresh": true}
	return error


func age_mine() -> void:
	## Called after a successful sync with nothing left to send: a kept copy that has already been through one such sync is dropped; a fresh one is kept for the next.
	## The copies are of all the folders, so nothing may be left to send or settle in another one either.
	if not waiting_in_other_folders().is_empty():
		return
	for path in mine.keys():
		if bool(mine[path].get("fresh", false)):
			mine[path]["fresh"] = false
		else:
			drop_mine(path)


func get_mine(path: String) -> PackedByteArray:
	return CloudFiles.read_bytes(_mine_file(path))


func drop_mine(path: String) -> void:
	mine.erase(path)
	CloudFiles.remove_file(_mine_file(path))
