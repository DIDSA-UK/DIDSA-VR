extends RefCounted
## The servers this headset knows: user://servers.cfg, a list of {id, name, url, api_key, document_session, relay_url, relay_api_key, store_url, store_key, hub_url, hub_key} and which one
## is current. `user://` is writable on the Quest and survives reinstalling over the top. res://secrets.cfg stays a developer override: main.gd reads it
## first and lists it as "From secrets.cfg"; it is never written here. docs/landing-scope.md, "Where servers are kept".
##
## The file is plain text with the API key in it, in the app's private storage. To pre-load a headset without typing, write this file (see
## docs/servers.md, "Pre-loading a headset").

const CloudFiles := preload("res://scripts/cloud/cloud_files.gd")
const ServerExtras := preload("res://scripts/landing/server_extras.gd")
const PATH := "user://servers.cfg"
const PATH_ENV := "DIDSA_SERVERS_PATH" ## set to read and write a different file (tests/run_all.sh does, so a test run never touches the real one)
const MAX_SERVERS := 12
const FIELDS: Array[String] = ["name", "url", "api_key", "document_session", "relay_url", "relay_api_key", "store_url", "store_key", "hub_url", "hub_key"] ## store_*: the project store (DIDSA-CAD project-store/, S3): its address and its own key, not the backend's. hub_*: the session hub (session-hub/, P2): ws:// or wss://, and its own key

var servers: Array[Dictionary] = []
var current_id := ""


static func path() -> String:
	var override := OS.get_environment(PATH_ENV)
	return override if override != "" else PATH


func load_from_disk() -> void:
	servers.clear()
	current_id = ""
	var config := ConfigFile.new()
	if config.load(path()) != OK:
		return
	current_id = str(config.get_value("servers", "current", ""))
	for section in config.get_sections():
		if not section.begins_with("server."):
			continue
		var entry := {"id": section.trim_prefix("server.")}
		for field in FIELDS:
			entry[field] = str(config.get_value(section, field, ""))
		if str(entry["url"]) != "" and str(entry["api_key"]) != "" and servers.size() < MAX_SERVERS:
			entry["url"] = normalise_url(str(entry["url"]))
			entry["store_url"] = normalise_url(str(entry["store_url"]))
			servers.append(entry)
	if find(current_id).is_empty():
		current_id = ""


func save_to_disk() -> bool:
	var config := ConfigFile.new()
	config.set_value("servers", "current", current_id)
	for entry in servers:
		var section := "server." + str(entry["id"])
		for field in FIELDS:
			config.set_value(section, field, str(entry.get(field, "")))
	var error := CloudFiles.write_bytes_atomic(path(), config.encode_to_text().to_utf8_buffer()) # (never a half-written list: stopped in between, the old one is still whole)
	if error != "":
		push_warning("DIDSA VR: couldn't save %s: %s" % [path(), error])
	return error == ""


func find(id: String) -> Dictionary:
	for entry in servers:
		if entry["id"] == id:
			return entry
	return {}


func find_by_url(url: String) -> Dictionary:
	var wanted := normalise_url(url)
	for entry in servers:
		if entry["url"] == wanted:
			return entry
	return {}


func current() -> Dictionary:
	return find(current_id)


func add(fields: Dictionary, make_current: bool = false) -> Dictionary:
	## Adds a server, or updates the one with the same address (so scanning the same code twice does not list it twice). Returns the stored entry,
	## or {} when the url or key is empty or the list is full. Saves.
	var url := normalise_url(str(fields.get("url", "")))
	var key := str(fields.get("api_key", "")).strip_edges()
	if url == "" or key == "":
		return {}
	var entry := find_by_url(url)
	if entry.is_empty():
		if servers.size() >= MAX_SERVERS:
			return {}
		entry = {"id": _new_id()}
		servers.append(entry)
	if entry.has("api_key") and str(entry["api_key"]) != key: # an extra saved with the server's old key (an older app did) was opened by it, and follows the new one
		for kind in ServerExtras.KINDS:
			var saved_url := str(entry.get(ServerExtras.URL_FIELDS[kind], ""))
			entry[ServerExtras.KEY_FIELDS[kind]] = ServerExtras.own_key_to_save(url, str(entry["api_key"]), saved_url, str(entry.get(ServerExtras.KEY_FIELDS[kind], "")))
	var extra_fields: Array = ServerExtras.URL_FIELDS.values() + ServerExtras.KEY_FIELDS.values()
	for field in FIELDS:
		if field in extra_fields:
			if not entry.has(field):
				entry[field] = ""
		elif fields.has(field) or not entry.has(field):
			entry[field] = str(fields.get(field, "")).strip_edges()
	entry["url"] = url
	for kind in ServerExtras.KINDS:
		_merge_extra(entry, fields, ServerExtras.URL_FIELDS[kind], ServerExtras.KEY_FIELDS[kind])
	entry["store_url"] = normalise_url(str(entry.get("store_url", "")))
	if str(entry["name"]) == "":
		entry["name"] = url.get_slice("://", 1).get_slice("/", 0)
	if make_current or current_id == "":
		current_id = str(entry["id"])
	save_to_disk()
	return entry


func _merge_extra(entry: Dictionary, fields: Dictionary, url_field: String, key_field: String) -> void:
	## A server that is already known keeps the extras it has when what is added does not mention them (a pairing code with only an address and a key).
	## A new address takes the key that came with it, never the old address's one.
	var url := normalise_url(str(fields.get(url_field, "")))
	var key := str(fields.get(key_field, "")).strip_edges()
	if url == "":
		if key != "":
			entry[key_field] = key
	elif url != str(entry[url_field]):
		entry[url_field] = url
		entry[key_field] = key
	elif key != "":
		entry[key_field] = key
	_drop_servers_key(entry, url_field, key_field)


static func _drop_servers_key(entry: Dictionary, url_field: String, key_field: String) -> void:
	## The server's own key is never saved as an extra's at the server's own address: when the server's key changes, the old one would be used there for good.
	entry[key_field] = ServerExtras.own_key_to_save(str(entry["url"]), str(entry["api_key"]), str(entry[url_field]), str(entry[key_field]))


func set_found(id: String, kind: String, url: String) -> void:
	## Keeps where the server said an extra is (the address only: the server's key is never saved as an extra's). Never replaces a saved one. Saves.
	var entry := find(id)
	var field: String = ServerExtras.URL_FIELDS[kind]
	if entry.is_empty() or str(entry.get(field, "")) != "":
		return
	entry[field] = normalise_url(url)
	_drop_servers_key(entry, field, ServerExtras.KEY_FIELDS[kind])
	save_to_disk()


func set_relay(id: String, relay_url: String, relay_api_key: String) -> Dictionary:
	## Sets (or, with "", clears) a saved server's Browser relay. Returns the updated entry, or {} if there is no such server. Saves.
	var entry := find(id)
	if entry.is_empty():
		return {}
	entry["relay_url"] = relay_url.strip_edges()
	entry["relay_api_key"] = relay_api_key.strip_edges()
	_drop_servers_key(entry, "relay_url", "relay_api_key")
	save_to_disk()
	return entry


func set_store(id: String, store_url: String, store_key: String) -> Dictionary:
	## Sets (or, with "", clears) a saved server's project store. Returns the updated entry, or {} if there is no such server or it could not be saved (then
	## it is as it was). Saves.
	var entry := find(id)
	if entry.is_empty():
		return {}
	var before := [entry["store_url"], entry["store_key"]]
	entry["store_url"] = normalise_url(store_url)
	entry["store_key"] = store_key.strip_edges()
	_drop_servers_key(entry, "store_url", "store_key")
	if not save_to_disk():
		entry["store_url"] = before[0]
		entry["store_key"] = before[1]
		return {}
	return entry


func set_hub(id: String, hub_url: String, hub_key: String) -> Dictionary:
	## Sets (or, with "", clears) a saved server's session hub. Returns the updated entry, or {} if there is no such server. Saves.
	var entry := find(id)
	if entry.is_empty():
		return {}
	entry["hub_url"] = normalise_url(hub_url)
	entry["hub_key"] = hub_key.strip_edges()
	_drop_servers_key(entry, "hub_url", "hub_key")
	save_to_disk()
	return entry


func remove(id: String) -> bool:
	## Forget a server. If it was current, nothing is (the app falls back to offline).
	for i in servers.size():
		if servers[i]["id"] == id:
			servers.remove_at(i)
			if current_id == id:
				current_id = ""
			save_to_disk()
			return true
	return false


func set_current(id: String) -> bool:
	if id != "" and find(id).is_empty():
		return false
	current_id = id
	save_to_disk()
	return true


static func normalise_url(url: String) -> String:
	var out := url.strip_edges()
	while out.ends_with("/"):
		out = out.substr(0, out.length() - 1)
	return out


func _new_id() -> String:
	var crypto := Crypto.new()
	var id := crypto.generate_random_bytes(4).hex_encode()
	return _new_id() if not find(id).is_empty() else id
