extends RefCounted
## H4: the work on this headset that the store has not had and that is NOT filed for the store in use. Read from the disk, so whatever way it came to be there (an address
## that was replaced, a server that was forgotten, a store set up anew) it is never out of sight. And handing it over: the unsent files are COPIED into the project in use,
## where the ordinary sync sends them or asks about a clash; the other folder keeps every file it has. Static functions: cloud_manager.gd is the caller.
##
## "Unsent" is what a scan of the folder finds (cloud_project.gd): a queued save, and any file changed or dropped in by hand since. A "mine" copy kept after Take theirs is
## not: it stays where it is. A folder this headset has no record of (the app was installed again) is listed too: which of its files were sent is then not known.

const CloudFiles := preload("res://scripts/cloud/cloud_files.gd")
const CloudPaths := preload("res://scripts/cloud/cloud_paths.gd")
const CloudState := preload("res://scripts/cloud/cloud_state.gd")
const CloudProject := preload("res://scripts/cloud/cloud_project.gd")

const FOLDER := CloudPaths.FOLDER_NAME ## the name of a store known only by a folder of its projects


static func find(state_base: String, root: String, name_in_use: String, in_use_knows: Callable) -> Array:
	## [{name, project, state_dir, mirror, recorded, files: [paths that can be sent], gone: [paths whose file is not in the folder any more],
	## away: the project's folder is not there, former: a folder the project was in before, of which only saves that were recorded can be known}], in a steady order.
	## `in_use_knows` (project) -> bool: the store in use has a project of that name here or on the server, so a folder the two share is looked at by its own sync.
	var out: Array = []
	var seen := {} # mirror folder -> true
	var states: Array = []
	var accounted := {} # a folder a project was in before -> {hash: true} of what its record says about it
	var dir := DirAccess.open(state_base)
	if dir != null:
		for sub in dir.get_directories():
			var state := CloudState.open(state_base.path_join(sub))
			if state.project != "" and state.store_url != "":
				states.append(state)
	states.sort_custom(func(a, b) -> bool: # (a folder's own record last: a store's record of the same folder says more)
		return [int(a.store_url.begins_with(FOLDER)), a.store_url, a.project] < [int(b.store_url.begins_with(FOLDER)), b.store_url, b.project])
	for state in states:
		# The record is about the folder the project was last opened over. In one it was in before, a file that differs from the record may just be old: scanned against it, it
		# would look like a change of the newest version, and replace it. So there only a file that IS a queued save (its hash) is taken.
		var named := CloudPaths.mirror_dir(root, state.store_url, state.project)
		var mirror := named
		if state.mirror not in ["", named] and (state.former.has(named) or not CloudFiles.list_files(state.mirror).is_empty()):
			mirror = state.mirror
		var before: Array = state.former.filter(func(folder: String) -> bool: return folder != mirror)
		if named != mirror and not before.has(named):
			before.append(named)
		for folder: String in before:
			var hashes: Dictionary = accounted.get_or_add(folder, {})
			for table: Dictionary in [state.files, state.tree]:
				for path in table:
					hashes[str(table[path]["sha256"])] = true
			for path in state.queue:
				hashes[str(state.queue[path]["sha"])] = true
			for path in state.ignored:
				hashes[str(state.ignored[path])] = true
		var ours: bool = name_in_use != "" and state.dir.get_file() == CloudPaths.state_dir(name_in_use, state.project, state_base).get_file()
		var shared: bool = name_in_use != "" and mirror == CloudPaths.mirror_dir(root, name_in_use, state.project)
		if ours or (shared and bool(in_use_knows.call(state.project))) or (state.store_url.begins_with(FOLDER) and seen.has(mirror)):
			seen[mirror] = true
			continue
		seen[mirror] = true
		var project := CloudProject.new(null, state.project, mirror, state)
		project.scan()
		var gone: Array = project.unsent_missing.duplicate()
		var files: Array = state.queue.keys().filter(func(path: String) -> bool: return not gone.has(path))
		if state.store_url.begins_with(FOLDER) and accounted.has(mirror): # (these come last, so every record of the folder has been read)
			files = files.filter(func(path: String) -> bool: return not accounted[mirror].has(str(state.queue[path]["sha"])))
		for folder: String in before:
			var there: Array = gone.filter(func(path: String) -> bool:
				return str(state.queue[path]["sha"]) != "" and FileAccess.file_exists(folder.path_join(path)) and CloudFiles.hash_file(folder.path_join(path)) == str(state.queue[path]["sha"]))
			if not there.is_empty():
				gone = gone.filter(func(path: String) -> bool: return not there.has(path))
				there.sort()
				out.append({"name": state.store_url, "project": state.project, "state_dir": state.dir, "mirror": folder, "recorded": not state.store_url.begins_with(FOLDER), "files": there, "gone": [], "away": false, "former": true})
		if files.is_empty() and gone.is_empty():
			continue
		files.sort()
		gone.sort()
		out.append({"name": state.store_url, "project": state.project, "state_dir": state.dir, "mirror": mirror, "recorded": not state.store_url.begins_with(FOLDER), "files": files, "gone": gone, "away": not DirAccess.dir_exists_absolute(mirror), "former": false})
	# Folders with no record at all. Those of projects of the store in use are left out: they are looked at when the project is opened.
	var hosts := DirAccess.open(root)
	if hosts == null:
		return out
	for host in hosts.get_directories():
		if host.begins_with("."):
			continue
		var in_use: bool = name_in_use != "" and host.to_lower() == CloudPaths.host_folder(name_in_use).to_lower()
		for project_name in DirAccess.get_directories_at(root.path_join(host)):
			var mirror := root.path_join(host).path_join(project_name)
			if project_name.begins_with(".") or seen.has(mirror) or (in_use and bool(in_use_knows.call(project_name))):
				continue
			var listed: Dictionary = CloudFiles.list_files(mirror)
			var found: Array = listed.keys()
			if accounted.has(mirror):
				found = found.filter(func(path: String) -> bool: return not accounted[mirror].has(CloudFiles.hash_file(listed[path])))
			if found.is_empty():
				continue
			found.sort()
			out.append({"name": FOLDER + host, "project": project_name, "state_dir": CloudPaths.state_dir(FOLDER + host, project_name, state_base), "mirror": mirror, "recorded": false, "files": found, "gone": [], "away": false, "former": false})
	return out


static func open_source(entry: Dictionary) -> RefCounted:
	## The project an entry of find() is about, for hand_over().
	var state := CloudState.open(str(entry["state_dir"]))
	state.store_url = str(entry["name"])
	state.project = str(entry["project"])
	return CloudProject.new(null, state.project, str(entry["mirror"]), state)


static func hand_over(source: CloudProject, target: CloudProject, same_store: bool, stop_after: int = -1, only: Array = [], scan: bool = true) -> Dictionary:
	## Files `source`'s unsent files for `target` (which must have been in touch with its store, and not be syncing). {handed: [paths], stayed: {path: why}}. No network.
	##
	## `only`: the paths that were listed, and nothing else goes ([] = all that is unsent). `scan` false: the entry's folder is a former one, which is not scanned (see find()).
	##
	## Unless it is proved to be the `same_store`, the version a save was based on means nothing there: 1 in one store and 1 in another are not the same file, and could
	## match by chance and replace it unseen. So it is sent as a new file, and a file that is there already is a clash, for the user to settle.
	##
	## The order matters if the app is stopped in between (`stop_after` writes: tests only): the queue entry first, so the new bytes are never taken for a change of the
	## version that was there; then the file; the source's record last. Whatever is cut off is still listed, and doing it again finds what was done.
	var out := {"handed": [], "stayed": {}}
	var writes := 0
	if scan:
		source.scan()
	target.scan()
	var held := target._held()
	var copies: Array = []
	var paths: Array = source.state.queue.keys().filter(func(path: String) -> bool: return only.is_empty() or only.has(path))
	paths.sort()
	for path in paths:
		var sha := str(source.state.queue[path]["sha"])
		var here := target.abs_path(path)
		var there_already: String = CloudFiles.hash_file(here) if FileAccess.file_exists(here) else ""
		var listed = target.state.tree.get(path)
		var waiting = target.state.queue.get(path)
		if not FileAccess.file_exists(source.abs_path(path)):
			out["stayed"][path] = "its file is not in the folder any more"
		elif listed != null and str(listed["sha256"]) == sha:
			out["handed"].append(path) # the store has these bytes
		elif target.state.ignored.has(path):
			out["stayed"][path] = "a version of it is kept on this headset only"
		elif there_already == sha or here == source.abs_path(path):
			out["handed"].append(path) # the scan above has queued it
		elif waiting != null and str(waiting["sha"]) != sha:
			out["stayed"][path] = "another change of it is waiting already: send that one first"
		elif held.has(path):
			out["stayed"][path] = "it is open"
		else:
			copies.append(path)
	for path in copies:
		var from: Dictionary = source.state.queue[path]
		var base = from["base"] if same_store else null
		var listed = target.state.tree.get(path)
		var clash = null
		if base == null and listed != null:
			clash = {"reason": "exists", "current_version": listed["version"], "deleted": false, "moved_to": null, "modified_by": listed["modified_by"], "modified_at": listed["modified_at"]}
		target.state.queue[path] = {"base": base, "queued_at_ms": from["queued_at_ms"], "sha": from["sha"], "clash": clash, "reconciled": null}
	if not copies.is_empty():
		var error: String = target.state.save()
		writes += 1
		if error != "":
			for path in copies:
				target.state.queue.erase(path)
				out["stayed"][path] = error
			copies.clear()
	for path in copies:
		if writes == stop_after:
			return out
		var error := CloudFiles.copy_file_atomic(source.abs_path(path), target.abs_path(path), str(source.state.queue[path]["sha"]))
		writes += 1
		target.state.stat.erase(path)
		if error == "":
			out["handed"].append(path)
		else:
			target.state.queue.erase(path)
			out["stayed"][path] = error
	if not copies.is_empty():
		target.state.save()
	if writes == stop_after:
		return out
	for path in out["handed"]:
		source.state.ignored[path] = str(source.state.queue[path]["sha"]) # dealt with: it stays in its folder, and only a further change is unsent again
		source.state.queue.erase(path)
		source.state.uploads.erase(path)
	if not (out["handed"] as Array).is_empty():
		source.state.save()
	return out
