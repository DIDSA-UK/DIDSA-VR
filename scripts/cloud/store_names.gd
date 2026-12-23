extends RefCounted
## H4: which project store is which. Two tables, kept in one file beside servers.cfg (`servers_stores.json`):
##
##   at    address -> name   what this headset calls the store reached at that address. The name is the address it was FIRST known by; an address that is not in the
##                           table is its own name, so a headset that never moves needs none of this.
##   ids   name -> store id  the store (`store_id` of its /health) that the work filed under the name was made for. Learnt at the first answer; it never changes.
##
## The local copies (Documents/DIDSA-Cloud), the sync state and the queue are all filed under the NAME (cloud_paths.gd). Only the store client gets the address. So using
## another address for the same store moves, copies and renames nothing: DIDSA-CAD docs/one-server-scope.md, section 5.
##
## Every change is one atomic write, done before anything uses it: names that are only in memory would be gone after a restart, with the new address saved and the
## work under the old name hidden. A change that cannot be written is not made.

const CloudFiles := preload("res://scripts/cloud/cloud_files.gd")
const CloudPaths := preload("res://scripts/cloud/cloud_paths.gd")
const ServerStore := preload("res://scripts/landing/server_store.gd")

var at := {}
var ids := {}
var _unreadable := false ## the file is there but could not be read: it is not written over


static func path() -> String:
	return ServerStore.path().get_basename() + "_stores.json"


func load_from_disk() -> void:
	at = {}
	ids = {}
	_unreadable = false
	if not FileAccess.file_exists(path()):
		return
	var file := FileAccess.open(path(), FileAccess.READ)
	if file == null:
		_unreadable = true
		return
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or not json.data is Dictionary:
		push_warning("DIDSA VR: %s is damaged; every project store goes by its address again" % path())
		return
	at = _texts((json.data as Dictionary).get("at"))
	ids = _texts((json.data as Dictionary).get("ids"))


static func _texts(value: Variant) -> Dictionary:
	var out := {}
	if value is Dictionary:
		for key in value:
			if value[key] is String and str(key) != "" and value[key] != "":
				out[str(key)] = value[key]
	return out


static func clean(address: String) -> String:
	return ServerStore.normalise_url(address)


static func same(a: String, b: String) -> bool:
	## Letter case is set aside, as it is for the folder of the sync state (CloudPaths.state_dir).
	return clean(a).to_lower() == clean(b).to_lower()


static func _key_in(table: Dictionary, text: String) -> String:
	for key in table:
		if same(key, text):
			return key
	return ""


func name_of(address: String) -> String:
	## What the store reached at `address` is called ("" for no address).
	var url := clean(address)
	var known := _key_in(at, url)
	return url if known == "" else str(at[known])


func knows_address(address: String) -> bool:
	return _key_in(at, address) != ""


func knows_any() -> bool:
	return not ids.is_empty()


func id_of(name: String) -> String:
	## The store the name belongs to, "" when never learnt.
	var known := _key_in(ids, name)
	return "" if known == "" else str(ids[known])


func names_with_id(id: String) -> Array:
	## More than one when this headset used two addresses of a store before they could be compared.
	return ids.keys().filter(func(name: String) -> bool: return ids[name] == id)


func addresses_of(name: String) -> Array:
	## Where the store called `name` is reached, as far as this headset knows.
	var out: Array = at.keys().filter(func(address: String) -> bool: return same(at[address], name))
	if out.is_empty() and "://" in name and not "#" in name and not knows_address(name):
		out.append(name)
	return out


func new_name(address: String, id: String, not_these: Array = []) -> String:
	## A name for the store with this ID at `address` when it is none of those there is work for: the address itself while no other store has it, else the address with
	## the ID after a # (which CloudPaths.host_folder gives a folder of its own).
	var url := clean(address)
	var n := 0
	while true:
		var candidate := url if n == 0 else ("%s#%s" % [url, id] if n == 1 else "%s#%s#%d" % [url, id, n])
		var owner := id_of(candidate)
		var taken := not_these.any(func(other: String) -> bool: return same(other, candidate)) or (owner != "" and owner != id)
		for other in at:
			if not same(other, url) and same(at[other], candidate):
				taken = true
		if not taken:
			return candidate
		n += 1
	return url


func remember(address: String, id: String) -> bool:
	## The store at `address` answered with this ID. False: it is another store than the one its name belongs to, and nothing is changed (store_mover.gd finds out what to do).
	var url := clean(address)
	if url == "" or id == "":
		return true
	var name := name_of(url)
	var known := id_of(name)
	if known != "":
		return known == id
	name_store(url, name, id)
	return true


func name_store(address: String, name: String, id: String) -> String:
	## From now on the store reached at `address` is the one called `name`, which has this ID. "" when saved, else why not (and then nothing has changed).
	var url := clean(address)
	var owner := id_of(name)
	if owner != "" and owner != id:
		return "that name belongs to another storage" # (never: an ID does not change. The callers give another name.)
	var next_at := at.duplicate()
	var next_ids := ids.duplicate()
	next_at.erase(_key_in(at, url))
	next_at[url] = name
	if owner == "":
		next_ids[name] = id
	if next_at == at and next_ids == ids:
		return ""
	if _unreadable:
		return "%s can't be read, so it is not written over" % path()
	var error := CloudFiles.write_bytes_atomic(path(), JSON.stringify({"at": next_at, "ids": next_ids}, "\t").to_utf8_buffer())
	if error == "":
		at = next_at
		ids = next_ids
	return error
