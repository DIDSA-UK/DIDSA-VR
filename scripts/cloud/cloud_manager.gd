extends Node
## S3: the server projects of this headset, as the rest of the app sees them (main.gd owns one). It holds the store's address and key (from the current server entry:
## servers.cfg, or secrets.cfg's [project_store]), this device's name, the real HTTP transport and one CloudProject per project opened; says where the mirror is (one
## setting, with the fallback and the reason); lists the store's projects; opens a project or a file of it (a sync, then the downloads native_compose.gd needs); syncs the active
## project on a timer while it is open and on "Sync now"; and tells the landing and the Files page what is waiting, from the saved sync states, with no network.
## Nothing here draws anything: tablet_pages.gd, launcher_window.gd and main.gd call it.

const StoreNames := preload("res://scripts/cloud/store_names.gd")
const UnsentElsewhere := preload("res://scripts/cloud/unsent_elsewhere.gd")
const CloudPaths := preload("res://scripts/cloud/cloud_paths.gd")
const CloudState := preload("res://scripts/cloud/cloud_state.gd")
const CloudProject := preload("res://scripts/cloud/cloud_project.gd")
const CloudStoreClient := preload("res://scripts/cloud/cloud_store_client.gd")
const CloudHttpTransport := preload("res://scripts/cloud/cloud_http_transport.gd")

const SYNC_SECONDS := 20.0 ## while a server project is open (the flat app's interval)

signal changed ## what the screens show may have changed (a list, a sync, a choice)
signal message(text: String) ## a line for the status bar

var settings: RefCounted ## AppSettings (cloud_folder, device_name)
var transport: Object ## cloud_http_transport.gd, or a fake in tests
var names: StoreNames ## which store each address is (H4); null (tests): every store goes by its address
var store_url := "" ## where the store is reached: only the store client uses it
var store_name := "" ## what the store is called here: the address it was first known by. The local copies, the sync state and the queue are filed under it
var store_key := ""
var on_android := func() -> bool: return OS.has_feature("android")
var all_files_granted := func() -> bool: return false
var held_provider := Callable() ## () -> Array of ABSOLUTE paths the open session was composed from
var which_store := Callable() ## store_settings.gd which_store(): (name, url, health) -> why nothing may go to the store that answers there, "" when it is the one called so
var state_root := "" ## tests: another private folder ("" = CloudPaths.state_root())
var remote_projects: Array = [] ## the store's last answer: [{name, file_count, total_size, last_change, last_device}]
var remote_error := ""
var remote_listed := false
var active: CloudProject
var elsewhere: Array = [] ## unsent work that is not filed for the store in use (unsent_elsewhere.gd find()), as of the last look_elsewhere()
var _looked := false
var _projects := {}
var _left: Array = [] ## CloudProjects of a store that was left while they were syncing
var _timer: Timer


func _ready() -> void:
	if transport == null:
		var real := CloudHttpTransport.new()
		add_child(real)
		transport = real
	_timer = Timer.new()
	_timer.wait_time = SYNC_SECONDS
	_timer.one_shot = false
	_timer.timeout.connect(_on_timer)
	add_child(_timer)


# --- configuration ------------------------------------------------------------------------------------------------------------------------

func configure(url: String, key: String) -> void:
	## The store this headset uses now ("" = none). A different store drops the open projects (their sync states stay on disk). The same store at another address (it has the
	## same name) keeps them: nothing they hold depends on the address, so only where their next request goes changes, also in the middle of a sync.
	url = url.strip_edges().trim_suffix("/")
	key = key.strip_edges()
	var name := url if names == null else names.name_of(url)
	if url == store_url and key == store_key and name == store_name:
		if not _looked: # a start with no store in use: what is unsent is still counted
			_look_elsewhere_soon()
		return
	var other_store := name != store_name
	store_url = url
	store_name = name
	store_key = key
	if other_store:
		_left = _left.filter(func(p: CloudProject) -> bool: return p.syncing) + _projects.values().filter(func(p: CloudProject) -> bool: return p.syncing)
		_projects.clear()
		active = null
		remote_projects = []
		remote_listed = false
		remote_error = ""
		if _timer != null:
			_timer.stop()
		_look_elsewhere_soon()
	else:
		for project_name in _projects:
			var p: CloudProject = _projects[project_name]
			p.client.base_url = url
			p.client.api_key = key
			p.auth_failed = false # a new key is worth another try
	changed.emit()


func _arm() -> void:
	if _timer != null:
		_timer.start()


func is_configured() -> bool:
	return store_url != "" and store_key != ""


func device_name() -> String:
	var chosen: String = "" if settings == null else str(settings.device_name).strip_edges()
	return chosen if chosen != "" else default_device_name()


static func default_device_name() -> String:
	## The platform's name for this device ("Quest 3" when Android says so), never anything that identifies a person.
	var model := OS.get_model_name()
	if model != "" and model != "GenericDevice":
		return model.substr(0, 40)
	return OS.get_name()


func root_info() -> Dictionary:
	## {path, fallback, note}: where the mirrors live (CloudPaths.resolve_root).
	return CloudPaths.resolve_root("" if settings == null else str(settings.cloud_folder), bool(on_android.call()), bool(all_files_granted.call()))


func root_changed() -> void:
	## The folder setting changed: the open projects are re-made over the new folder at their next use (their private sync states stay). Files already in the old folder
	## are NOT moved (they stay there, and the next sync downloads what the new folder lacks).
	_projects.clear()
	active = null
	changed.emit()


# --- the size of the local copies (S4) ----------------------------------------------------------------------------------------------------

func cache_limit_bytes() -> int:
	## 0 = no limit. AppSettings.cloud_cache_mb (default 2048).
	return 0 if settings == null else maxi(0, int(settings.cloud_cache_mb)) * 1048576


func cache_used_bytes() -> int:
	var total := 0
	for name in known_projects():
		total += project(str(name)).local_bytes()
	return total


func cleanup_cache(limit_bytes: int = -1) -> Dictionary:
	## Removes the least recently used CLEAN local copies (all projects together) until the total fits the limit. {used, limit, freed, removed: [[project, path]], over: bool}
	## `over` is true when the limit is still exceeded because what is left is not allowed to go (a save waiting, a clash, an open file, a file only here). `limit_bytes` -1:
	## the setting; 0: no limit, nothing removed. A synced file removed here is fetched again the next time it is opened.
	var limit := cache_limit_bytes() if limit_bytes < 0 else limit_bytes
	var used := cache_used_bytes()
	var out := {"used": used, "limit": limit, "freed": 0, "removed": [], "over": false}
	if limit <= 0 or used <= limit:
		return out
	var all: Array = []
	for name in known_projects():
		all.append_array(project(str(name)).eviction_candidates())
	all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["used_ms"]) < int(b["used_ms"]))
	var touched := {}
	for item in all:
		if used <= limit:
			break
		var p: CloudProject = project(str(item["project"]))
		if p.evict(str(item["path"])):
			used -= int(item["bytes"])
			out["freed"] += int(item["bytes"])
			(out["removed"] as Array).append([item["project"], item["path"]])
			touched[item["project"]] = true
	for name in touched:
		project(str(name)).state.save()
	out["used"] = used
	out["over"] = used > limit
	if not (out["removed"] as Array).is_empty():
		changed.emit()
	return out


func mirror_path(project_name: String) -> String:
	var state: CloudState = _projects[project_name].state if _projects.has(project_name) else CloudState.open(_state_dir(project_name))
	return CloudPaths.mirror_dir(str(root_info()["path"]), _filed_name(state), project_name)


func _filed_name(state: CloudState) -> String:
	## The store's name as this project was filed under it: letter case makes no other store, but on some disks it makes another folder.
	return state.store_url if StoreNames.same(state.store_url, store_name) else store_name


func _state_dir(project_name: String) -> String:
	return CloudPaths.state_dir(store_name, project_name, state_root)


# --- projects -----------------------------------------------------------------------------------------------------------------------------

func project(project_name: String) -> CloudProject:
	if _projects.has(project_name):
		return _projects[project_name]
	for left in _left: # back at a store that was left while this project was syncing: the same one goes on, never a second one over the same files
		if left.syncing and left.state.dir == _state_dir(project_name) and left.mirror_dir == mirror_path(project_name):
			_left.erase(left)
			left.client.base_url = store_url
			left.client.api_key = store_key
			_projects[project_name] = left
			return left
	var client := CloudStoreClient.new(transport, store_url, store_key, device_name())
	var state := CloudState.open(_state_dir(project_name))
	state.store_url = _filed_name(state)
	state.project = project_name
	var folder := mirror_path(project_name)
	var p := CloudProject.new(client, project_name, folder, state)
	p.held_provider = func() -> Array:
		var out: Array = []
		if held_provider.is_valid():
			for full in held_provider.call():
				var rel := CloudPaths.relative(p.mirror_dir, str(full))
				if rel != "":
					out.append(rel)
		return out
	p.store_known = func() -> bool: return names != null and names.id_of(state.store_url) != ""
	p.which_store = func(health: Dictionary) -> String: return str(which_store.call(state.store_url, client.base_url, health)) if which_store.is_valid() else ""
	p.changed.connect(func() -> void: changed.emit())
	_projects[project_name] = p
	return p


func refresh_projects() -> Dictionary:
	## Asks the store for its projects. {ok, error}. Offline: the projects this headset already knows (known_projects()) stay listed.
	if not is_configured():
		remote_error = "No project store is set up for this server (Servers page)."
		changed.emit()
		return {"ok": false, "error": remote_error}
	var client := CloudStoreClient.new(transport, store_url, store_key, device_name())
	var answer: Dictionary = await client.list_projects()
	remote_listed = true
	if answer["ok"]:
		remote_projects = answer["json"].get("projects", [])
		remote_error = ""
	elif answer["kind"] == "unreachable":
		remote_error = "The project store can't be reached; showing the projects saved on this headset."
	elif answer["kind"] == "auth":
		remote_error = "The project store refused the key: it may have a key of its own (PROJECT_STORE_API_KEY). Type it under Servers > Advanced > Store."
	else:
		remote_error = str(answer["message"])
	if answer["ok"] and not elsewhere.is_empty():
		look_elsewhere() # a folder with no record may be one of these
	changed.emit()
	return {"ok": answer["ok"], "error": remote_error}


func known_projects() -> Array:
	## Names of the projects this headset has a saved sync state for, on the current store (no network), sorted.
	var names: Array = []
	var base := state_root if state_root != "" else CloudPaths.state_root()
	var dir := DirAccess.open(base)
	if dir != null:
		for sub in dir.get_directories():
			var state := CloudState.open(base.path_join(sub))
			if state.project != "" and StoreNames.same(state.store_url, store_name) and not names.has(state.project):
				names.append(state.project)
	for name in _projects:
		if not names.has(name):
			names.append(name)
	names.sort()
	return names


func all_project_names() -> Array:
	## The store's projects (when listed) and the ones saved here, without duplicates, sorted.
	var names: Array = []
	for p in remote_projects:
		names.append(str(p["name"]))
	for name in known_projects():
		if not names.has(name):
			names.append(name)
	names.sort()
	return names


func create_project(project_name: String) -> Dictionary:
	if not is_configured():
		return {"ok": false, "error": "No project store is set up for this server (Servers page)."}
	var answer: Dictionary = await _create(project_name)
	if not answer["ok"]:
		return {"ok": false, "error": "The project store: %s" % answer["message"]}
	await refresh_projects()
	return {"ok": true, "error": ""}


func _create(project_name: String) -> Dictionary:
	## Makes the project on the store in use, unless another one answers there now (or none does). {ok, message}.
	var client := CloudStoreClient.new(transport, store_url, store_key, device_name())
	if which_store.is_valid():
		var name := store_name
		var health: Dictionary = await client.health()
		if not health["ok"] and (health["kind"] == "unreachable" or names.id_of(name) != ""): # (as CloudProject._ask_which())
			return health
		var other := str(which_store.call(name, client.base_url, health["json"])) if health["ok"] else ""
		if other != "":
			return {"ok": false, "message": other}
	return await client.create_project(project_name)


func open_project(project_name: String) -> Dictionary:
	## Makes it the active project (the timer syncs it) and syncs it now. The sync report, plus `text`.
	var p := project(project_name)
	active = p
	_arm()
	var report: Dictionary = await p.sync()
	changed.emit()
	return _with_text(report, p)


func open_file(project_name: String, path: String) -> Dictionary:
	## Downloads `path` and what it places into the mirror. {ok, error, full_path, downloaded, missing}.
	var p := project(project_name)
	active = p
	_arm()
	if p.state.cursor == "" and is_configured():
		await p.sync() # the first contact: the tree, so the part index and the references know the project
	var result: Dictionary = await p.prepare_open(path)
	result["full_path"] = p.abs_path(path)
	changed.emit()
	return result


func sync_active(force: bool = false) -> Dictionary:
	if active == null:
		return {"busy": false, "reachable": true, "sent": [], "conflicts": [], "refreshed": [], "error": "", "warnings": [], "text": "No server project is open."}
	var report: Dictionary = await active.sync(force)
	changed.emit()
	return _with_text(report, active)


func note_path(full_path: String) -> void:
	## main.gd opened (or is about to open) a file: when it lives in a mirror, that project is the active one; otherwise none is.
	var owner := project_for_path(full_path)
	if owner == null:
		deactivate()
	elif owner != active:
		active = owner
		_arm()
		changed.emit()


func deactivate() -> void:
	if active != null:
		active = null
		if _timer != null:
			_timer.stop()
		changed.emit()


func project_for_path(full_path: String) -> CloudProject:
	if store_url == "" or full_path == "":
		return null
	var root := str(root_info()["path"])
	var prefix := root.trim_suffix("/") + "/"
	var normal := full_path
	if normal.begins_with("user://"):
		normal = ProjectSettings.globalize_path(normal)
	var normal_prefix := ProjectSettings.globalize_path(prefix) if prefix.begins_with("user://") else prefix
	if not normal.begins_with(normal_prefix):
		return null
	var inside := normal.substr(normal_prefix.length())
	if inside.get_slice("/", 0).to_lower() != CloudPaths.host_folder(store_name).to_lower(): # (a project may be filed under another spelling of the address)
		return null
	var name := inside.get_slice("/", 1)
	for known in all_project_names():
		if CloudPaths.safe_segment(str(known)) == name:
			return project(str(known)) if mirror_path(str(known)).trim_prefix(prefix).get_slice("/", 0) == inside.get_slice("/", 0) else null
	return null


func _on_timer() -> void:
	if active != null and is_configured() and not active.syncing and not active.auth_failed: # a refused key is not asked about again by itself
		var p := active
		var said := p.other_store
		var report: Dictionary = await p.sync()
		if p.other_store != said and p.other_store != "":
			message.emit(p.other_store)
		if active == null: # (closed, or another server, meanwhile)
			return
		cleanup_cache() # (cheap when under the limit: it only sums file sizes)
		var text := str(_with_text(report, active)["text"])
		if report["sent"].size() > 0 or not report["conflicts"].is_empty() or not report["refreshed"].is_empty():
			message.emit(text)
		changed.emit()


# --- what is waiting (the landing, the tablet chip) ---------------------------------------------------------------------------------------

func waiting() -> Dictionary:
	## {to_send, clash, offline: bool, projects: [{name, symbol, to_send, clash}]} across the projects saved here: from their sync states, no network.
	var out := {"to_send": 0, "clash": 0, "projects": []}
	if not is_configured():
		return out
	for name in known_projects():
		var s: Dictionary = project(str(name)).summary()
		out["to_send"] += int(s["to_send"])
		out["clash"] += int(s["clash"])
		if int(s["to_send"]) > 0 or int(s["clash"]) > 0 or not (s["missing"] as Array).is_empty():
			out["projects"].append({"name": name, "symbol": s["symbol"], "to_send": s["to_send"], "clash": s["clash"]})
	return out


func waiting_text() -> String:
	## "2 saves waiting to sync, 1 clash" or "" when nothing is.
	var w := waiting()
	var bits: PackedStringArray = []
	if int(w["to_send"]) > 0:
		bits.append("%d save%s waiting to sync" % [w["to_send"], "" if int(w["to_send"]) == 1 else "s"])
	if int(w["clash"]) > 0:
		bits.append("%d clash%s to settle" % [w["clash"], "" if int(w["clash"]) == 1 else "es"])
	return ", ".join(bits)


# --- unsent work that is not for the store in use (H4) --------------------------------------------------------------------------------------------

func _state_base() -> String:
	return state_root if state_root != "" else CloudPaths.state_root()


func filed_names() -> Array:
	## Every store name this headset has a sync state for.
	var out := {}
	for sub in DirAccess.get_directories_at(_state_base()):
		var name: String = CloudState.open(_state_base().path_join(sub)).store_url
		if name != "":
			out[name] = true
	return out.keys()


func _look_elsewhere_soon() -> void:
	## At start and when the store changes: only where there is any record of a server project, since looking makes the folder of local copies.
	_looked = true
	(func() -> void:
		if not DirAccess.get_directories_at(_state_base()).is_empty():
			look_elsewhere()).call_deferred()


func look_elsewhere() -> Array:
	## Looks again on the disk for what is unsent and not filed for the store in use. No network.
	var before := elsewhere
	elsewhere = UnsentElsewhere.find(_state_base(), str(root_info()["path"]), store_name, _in_use_knows)
	if elsewhere != before:
		changed.emit()
	return elsewhere


func _in_use_knows(project_name: String) -> bool:
	## A project of the store in use, here or as listed by it, by its name or by its folder's.
	return all_project_names().any(func(known: String) -> bool: return known == project_name or CloudPaths.safe_segment(known) == project_name)


func elsewhere_count() -> int:
	## How many files are known to be unsent there (not those of a folder with no record, whose files may all have been sent). When a project's whole folder can't be found (it
	## is on storage this app may not read now, or was deleted) its waiting saves count too; a single file taken out by hand does not.
	var n := 0
	for entry in elsewhere:
		if entry["recorded"]:
			n += (entry["files"] as Array).size() + ((entry["gone"] as Array).size() if entry["away"] else 0)
	return n


func elsewhere_text() -> String:
	var n := elsewhere_count()
	return "" if n == 0 else "%d unsent change%s kept for another storage: see Servers" % [n, "" if n == 1 else "s"]


func holds_unsent(name: String) -> bool:
	## Whether this headset has unsent work filed under that name, the one in use or another.
	if name == "":
		return false
	if StoreNames.same(name, store_name):
		return known_projects().any(func(known: String) -> bool:
			project(known).scan()
			return not project(known).state.queue.is_empty())
	return UnsentElsewhere.find(_state_base(), str(root_info()["path"]), "", Callable()).any(func(entry: Dictionary) -> bool: return entry["recorded"] and StoreNames.same(entry["name"], name))


func hand_over(name: String, same_store: bool) -> Dictionary:
	## Sends the unsent files filed under `name` to the store in use: copies them into its projects (made there when missing) and syncs those. Whether it may is decided before
	## (store_mover.gd check_hand_over, and the user). {handed: how many, stayed: [words], projects: [names]}.
	var out := {"handed": 0, "stayed": [], "projects": []}
	var for_store := store_name
	for entry in look_elsewhere().filter(func(e: Dictionary) -> bool: return e["name"] == name):
		var said := await _hand_over_project(entry, same_store, for_store)
		out["handed"] += int(said["handed"])
		(out["stayed"] as Array).append_array(said["stayed"])
		if int(said["handed"]) > 0:
			out["projects"].append(said["project"])
	look_elsewhere()
	changed.emit()
	return out


func _hand_over_project(entry: Dictionary, same_store: bool, for_store: String) -> Dictionary:
	var out := {"handed": 0, "stayed": [], "project": str(entry["project"])}
	var stay := func(why: String) -> Dictionary:
		out["stayed"].append("%s: %s" % [entry["project"], why])
		return out
	if _left.any(func(p: CloudProject) -> bool: return p.syncing and p.state.dir.get_file() == str(entry["state_dir"]).get_file()):
		return stay.call("it is still being sent to the other storage")
	if held_provider.is_valid() and held_provider.call().any(func(full: String) -> bool: return CloudPaths.relative(str(entry["mirror"]), full) != ""):
		return stay.call("a file of it is open. Open something else first")
	var listed: Dictionary = await CloudStoreClient.new(transport, store_url, store_key, device_name()).list_projects()
	if store_name != for_store:
		return stay.call("the storage was changed meanwhile")
	if not listed["ok"]:
		return stay.call("the storage could not list its projects")
	var there: Array = listed["json"].get("projects", []).map(func(p: Dictionary) -> String: return str(p["name"]))
	if not entry["recorded"]: # only its folder's name is known
		for project_name in there:
			if CloudPaths.safe_segment(project_name) == entry["project"]:
				out["project"] = project_name
	var folder := CloudPaths.safe_segment(out["project"]).to_lower()
	for project_name: String in there + known_projects():
		if project_name != out["project"] and CloudPaths.safe_segment(project_name).to_lower() == folder: # one folder on a headset, so one would be filled with the other's files
			return stay.call("the storage has a project called %s, which would have the same folder on this headset. Rename one of them" % project_name)
	if not there.has(out["project"]):
		var made: Dictionary = await _create(out["project"])
		if not made["ok"]:
			return stay.call("it could not be made on the storage (%s)" % made["message"])
		if store_name != for_store:
			return stay.call("the storage was changed meanwhile")
	var target := project(out["project"])
	if target.syncing:
		return stay.call("it is syncing just now. Try again in a moment")
	await target.sync() # so what the store has is known: a file that is there already is asked about, never replaced
	if _projects.get(out["project"]) != target: # the server or the folder of local copies was changed, and perhaps changed back: this one is no longer the project in use
		return stay.call("the storage or the folder was changed meanwhile")
	if store_name != for_store or target.online != true or target.other_store != "" or target.state.cursor == "" or target.syncing:
		return stay.call("the storage did not answer")
	var result := UnsentElsewhere.hand_over(UnsentElsewhere.open_source(entry), target, same_store, -1, entry["files"] + entry["gone"]) # (what was listed, and nothing else)
	out["handed"] = (result["handed"] as Array).size()
	for path in result["stayed"]:
		out["stayed"].append("%s: %s" % [path, result["stayed"][path]])
	await target.sync()
	return out


# --- words --------------------------------------------------------------------------------------------------------------------------------

func _with_text(report: Dictionary, p: CloudProject) -> Dictionary:
	var out := report.duplicate()
	out["text"] = report_text(report, p)
	return out


static func report_text(report: Dictionary, p: CloudProject = null) -> String:
	if bool(report.get("busy", false)):
		return "Syncing..."
	var summary: Dictionary = {} if p == null else p.summary()
	if not (report.get("conflicts", []) as Array).is_empty():
		var n: int = report["conflicts"].size()
		return "%d file%s changed on the server: choose Keep mine, Take theirs or Save as a copy on Files > Server projects." % [n, "" if n == 1 else "s"]
	if str(report.get("error", "")) != "":
		return str(report["error"])
	if not bool(report.get("reachable", true)):
		var waiting: int = int(summary.get("to_send", 0))
		return "The project store can't be reached. %s" % ("%d save%s kept on this headset to send later." % [waiting, "" if waiting == 1 else "s"] if waiting > 0 else "Working from the local copy.")
	var bits: PackedStringArray = []
	if not (report.get("sent", []) as Array).is_empty():
		bits.append("sent %d file%s" % [report["sent"].size(), "" if report["sent"].size() == 1 else "s"])
	if not (report.get("refreshed", []) as Array).is_empty():
		bits.append("updated %d from the server" % report["refreshed"].size())
	if not (report.get("warnings", []) as Array).is_empty():
		bits.append(str(report["warnings"][0]))
	return "Synced" + (": " + ", ".join(bits) if not bits.is_empty() else ": up to date") + "."
