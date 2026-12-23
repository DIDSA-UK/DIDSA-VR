extends RefCounted
## H4: every way the project store's address can change on this headset goes through here, so that none of them hides unsent work: the "Use the server's address" button, an
## address typed or removed under Advanced, a pairing code with another `p`, a store the server offers by itself, and a store that turns out to be another one. The rules are
## scripts/cloud/store_mover.gd; what may be read there is not repeated here. docs/server-projects.md, "Moving to one address".
##
## Each `plan_*` looks (asking the stores, changing nothing) and returns a plan:
##   {ok, message, question, no, apply}   ok false: nothing can be done, `message` says why. `question` not "": only the user can say; `no` is the label of the answer
##                                        that keeps the two apart ("" = there is only yes or cancel). `apply.call(yes)` -> {ok, message, entry} does it.
## The order when it is applied is always: the store's name first (one atomic write), the address last. Stopped in between, the old address is still in use and the
## new one already has its name.

const StoreNames := preload("res://scripts/cloud/store_names.gd")
const StoreMover := preload("res://scripts/cloud/store_mover.gd")
const CloudPaths := preload("res://scripts/cloud/cloud_paths.gd")
const UnsentElsewhere := preload("res://scripts/cloud/unsent_elsewhere.gd")
const ServerExtras := preload("res://scripts/landing/server_extras.gd")
const ServerAddress := preload("res://scripts/landing/server_address.gd")

const KEEP_APART := "No, keep them apart"
const SAME := "Yes, the same storage"
const ANOTHER := "Another storage answers at %s than the one your projects on this headset were made for. Nothing is sent to it or fetched from it until you press Check this storage (Launcher > Servers). Your changes are kept."

var main: Node
var names := StoreNames.new()
var mover: StoreMover
var found_question: Dictionary = {} ## a plan: the server offers a store, and whether it is one this headset knows only the user can say. It is not used until then
var found_silent := false ## the server offers a store that does not answer, and this headset knows others: it is not used until it has answered
var _another_at := "" ## the address at which another store answered than the one its name belongs to


func _init(p_main: Node) -> void:
	main = p_main
	mover = StoreMover.new(names)
	mover.ask = _ask
	mover.key_for = key_for_address
	mover.holds_unsent = _holds_unsent


func _ask(url: String, key: String) -> Dictionary:
	var said: Dictionary = await main._ask_health(url, key)
	if said.get("ok", false) and StoreNames.same(url, main.store_url): # (another store may answer there since the last look)
		heard(url, said.get("health", {}))
	return said


func _holds_unsent(name: String) -> bool:
	return main.cloud.holds_unsent(name)


# --- keys ---------------------------------------------------------------------------------------------------------------------------------

func _key(server: Dictionary, address: String, own_key: String) -> String:
	## What may be sent to a store at `address` for this server: its own key, else the server's at the server's own address; "" when the address rules refuse it.
	var key := ServerExtras.key_for(str(server.get("url", "")), str(server.get("api_key", "")), address, own_key)
	return key if key != "" and main.may_send_key_from(str(server.get("url", "")), "store", address) else ""


func key_for_address(address: String) -> String:
	## The key of a store seen before, from the servers this headset has: the one kept with that address, else the server's own at the server's own address.
	var servers: Array = main.server_entries()
	for server in servers:
		if StoreNames.same(str(server.get("store_url", "")), address):
			var key := _key(server, address, str(server.get("store_key", "")))
			if key != "":
				return key
	for server in servers:
		var key := _key(server, address, "")
		if key != "":
			return key
	return ""


# --- what is known of the store in use ----------------------------------------------------------------------------------------------------------

func heard(address: String, health: Dictionary) -> void:
	## The store at `address` answered its /health.
	if str(health.get("store_id", "")) == "" or str(health.get("instance", "")) == "":
		return
	var name := names.name_of(address)
	if names.bad_file and names.knows_address(address) and names.id_of(name) == str(health["store_id"]):
		names.name_store(address, name, str(health["store_id"])) # the last good tables have it right: written again
	if names.remember(address, str(health["store_id"])):
		if StoreNames.same(_another_at, address):
			_another_at = ""
	else:
		_another_at = StoreNames.clean(address)


func which_store(name: String, address: String, health: Dictionary) -> String:
	## Asked before a sync, right before anything is sent, and before a download (cloud_project.gd): why nothing may go to or come from the store that answered this /health at
	## `address`, "" when it is the one the work filed under `name` is for, or cannot say which it is. Versions are plain numbers: "replace version 3" from one store can match
	## another file's version 3 in another store, and replace it. Goes on when the right store answers again, or the user has pressed "Check this storage".
	var id := str(health.get("store_id", ""))
	if id == "" or str(health.get("instance", "")) == "":
		return ""
	if StoreNames.same(address, main.store_url):
		heard(address, health)
	var known := names.id_of(name)
	return "" if known in ["", id] else ANOTHER % address


func is_another_store() -> bool:
	## The store in use is not the one its projects here were made for ("Check this storage" settles it).
	return _another_at != "" and StoreNames.same(_another_at, main.store_url)


func to_check() -> String:
	## What there is to say beside "Check this storage", "" when the store in use is the one its projects here were made for.
	if is_another_store():
		return ANOTHER % main.store_url
	if main.store_url != "" and names.in_doubt(main.store_url):
		return "This headset's list of which storage is which was damaged. Projects that seem to be gone are still here."
	return ""


func _own_key_for(server: Dictionary, to: String) -> String:
	## The store's own key, for the server's own address: only when the store is on that machine already. A key made for another machine is not sent to this one to find out.
	var there: Dictionary = ServerAddress.split(str(server.get("store_url", "")))
	var here: Dictionary = ServerAddress.split(to)
	return str(server.get("store_key", "")) if not there.is_empty() and not here.is_empty() and str(there["host"]).to_lower() == str(here["host"]).to_lower() else ""


func offer() -> String:
	## The address "Use the server's address" would move to, "" when there is nothing to offer: the store in use is at the server's own address already or was never able to say
	## which one it is, or the server lists none.
	var server: Dictionary = main.server_store.find(main.active_server_id)
	if server.is_empty() or main.store_url == "" or to_check() != "" or names.id_of(names.name_of(main.store_url)) == "":
		return ""
	var own := ServerExtras.own_address("store", main.backend_url, main.server_health)
	return "" if own == "" or StoreNames.same(own, main.store_url) or _key(server, own, _own_key_for(server, own)) == "" else own


# --- plans --------------------------------------------------------------------------------------------------------------------------------

static func _refused(message: String) -> Dictionary:
	return {"ok": false, "message": message, "question": "", "no": "", "apply": Callable()}


static func _plan(apply: Callable, question: String = "", no: String = "") -> Dictionary:
	return {"ok": true, "message": "", "question": question, "no": no, "apply": apply}


static func _done(ok: bool, message: String, entry: Dictionary = {}) -> Dictionary:
	return {"ok": ok, "message": message, "entry": entry}


func _open_project_in_the_way(server_id: String, name_after: String) -> String:
	## A file of a server project is open and its folder would no longer be the one in use, so what is saved in it would not be sent: ask to close it first. "" = go on.
	## (The same name: the folder, the queue and the sync state stay as they are, and nothing is in the way.)
	if server_id != main.active_server_id or main.cloud.store_name == "" or StoreNames.same(main.cloud.store_name, name_after):
		return ""
	var folder: String = str(main.cloud.root_info()["path"]).path_join(CloudPaths.host_folder(main.cloud.store_name))
	if not main.cloud.held_provider.call().any(func(full: String) -> bool: return CloudPaths.relative(folder, full) != "" or main.cloud.project_for_path(full) != null):
		return ""
	return "A file of a server project is open. Open something else (or start a new assembly) first, so that what you save in it still goes to its own storage. Nothing was changed."


func _name_and_save(server_id: String, address: String, checked: Dictionary, yes: bool, save: Callable) -> Dictionary:
	## The name first, then `save` (which writes the address, and returns {ok, message, entry}).
	var name := str(checked.get("name", "")) if yes else str(checked.get("name_if_no", ""))
	var in_the_way := _open_project_in_the_way(server_id, name if name != "" else names.name_of(address))
	if in_the_way != "":
		return _done(false, in_the_way)
	if name != "":
		var error := names.name_store(address, name, str(checked["id"]))
		if error != "":
			return _done(false, "Nothing was changed: %s." % error)
	if StoreNames.same(_another_at, address):
		_another_at = ""
	var result: Dictionary = save.call()
	main.store_renamed() # (also when that could not be saved: the name is written, and must not wait for a restart)
	if result["ok"] and yes and str(checked.get("note", "")) != "":
		result["message"] = ("%s %s" % [result["message"], checked["note"]]).strip_edges()
	main.cloud.look_elsewhere()
	return result


func _unchanged(server_id: String, store_url: String) -> bool:
	## Whether the server's store is still what it was when the plan was made.
	if server_id == main.active_server_id and StoreNames.same(main.store_url, store_url):
		return true
	return StoreNames.same(str(main.server_store.find(server_id).get("store_url", "")), store_url)


const CHANGED_MEANWHILE := "The server's storage address was changed meanwhile, so nothing was done. Try again."


func plan_move() -> Dictionary:
	## "Use the server's address": the store in use, at the server's own address from now on.
	var to := offer()
	if to == "":
		return _refused("The server does not offer its storage at its own address just now.")
	var server: Dictionary = main.server_store.find(main.active_server_id)
	var id := str(server["id"])
	var from := str(server["store_url"])
	var own_key := _own_key_for(server, to)
	var to_key := _key(server, to, own_key)
	var check: Dictionary = await mover.check_move(from, _key(server, from, str(server["store_key"])), to, to_key)
	if not check["ok"]:
		return _refused(str(check["message"]))
	var question := str(check["question"])
	var old_name := names.name_of(to)
	if not StoreNames.same(old_name, names.name_of(from)) and main.cloud.holds_unsent(old_name): # looked for in every folder, not only those of projects the store lists
		question += ("\n\n" if question != "" else "") + "This headset also has unsent changes from when it used %s before. They stay in their own folder, and are listed on this page, where you can send them. Go on?" % to
	return _plan(func(yes: bool) -> Dictionary:
		if not yes:
			return _done(false, "Nothing was changed.")
		if not _unchanged(id, from):
			return _done(false, CHANGED_MEANWHILE)
		return _name_and_save(id, to, {"name": names.name_of(from), "id": check["id"]}, true, func() -> Dictionary:
			var saved: Dictionary = main.set_server_store(id, to, own_key)
			return _done(saved["ok"], "Storage is now reached at %s. Your projects, their folders and your unsent changes are as they were." % to if saved["ok"] else str(saved["message"]))), question)


func plan_store(id: String, url: String, key: String) -> Dictionary:
	## A store typed under Advanced for a saved server; "" removes it. The same address again is "Check this storage".
	var server: Dictionary = main.server_store.find(id)
	var checked_url: Dictionary = main.check_server_store(id, url, key)
	if not checked_url["ok"]:
		return _refused(str(checked_url["message"]))
	var clean := str(checked_url["url"])
	if _used_by_another(id, clean):
		return _plan(func(_yes: bool) -> Dictionary:
			var kept: Dictionary = main.set_server_store(id, clean, key)
			return _done(kept["ok"], str(kept["message"])))
	var replaced := str(server["store_url"])
	var replaced_key := _key(server, replaced, str(server["store_key"]))
	var save := func() -> Dictionary:
		var saved: Dictionary = main.set_server_store(id, clean, key)
		return _done(saved["ok"], str(saved["message"]))
	var address := clean
	var new_key := _key(server, clean, key)
	if clean == "": # the server's own store is taken up at once in its place: whether that is the same one can be asked now, while the old one's key is still here
		if id == main.active_server_id:
			address = ServerExtras.offered("store", main.backend_url, main.server_health, main.session.allow_loopback)
			new_key = _key(server, address, "")
		if address == "" or new_key == "":
			return _plan(func(_yes: bool) -> Dictionary: return _name_and_save(id, "", {}, true, save))
		var instead := func() -> Dictionary: # in one step, so an open project of the same store is not dropped in between
			var saved: Dictionary = main.set_server_store(id, address, "")
			return _done(saved["ok"], "Separate address and key removed: the server's own storage is used, at %s." % address if saved["ok"] else str(saved["message"]))
		if StoreNames.same(address, replaced):
			return _plan(func(_yes: bool) -> Dictionary: return instead.call())
		save = instead
	elif replaced == "" and _nothing_to_compare(clean):
		return _plan(func(_yes: bool) -> Dictionary: return save.call()) # no store before this one: nothing to compare
	var checked: Dictionary = await mover.check_address(address, new_key, replaced, replaced_key)
	return _checked_plan(id, address, replaced, checked, save)


func _used_by_another(server_id: String, address: String) -> bool:
	## The store in use, now also given to a saved server that is not in use: its name (and what is open in it) stays as it is.
	return address != "" and server_id != main.active_server_id and StoreNames.same(address, main.store_url)


func _nothing_to_compare(address: String) -> bool:
	return not names.knows_any() and not names.lost_any() and not names.folder_taken(address, "")


func _checked_plan(id: String, address: String, replaced: String, checked: Dictionary, save: Callable) -> Dictionary:
	return _plan(func(yes: bool) -> Dictionary:
		if not _unchanged(id, replaced):
			return _done(false, CHANGED_MEANWHILE)
		return _name_and_save(id, address, checked, yes, save), str(checked["question"]), KEEP_APART if checked["question"] != "" else "")


func plan_check() -> Dictionary:
	## "Check this storage": another store answers at the address in use than the one its projects here were made for.
	var id: String = main.active_server_id # (secrets.cfg's too: only the name is written)
	var url: String = main.store_url
	if id == "" or url == "":
		return _refused("No storage is in use.")
	var checked: Dictionary = await mover.check_address(url, main._key_for_use("store"))
	if checked["id"] == "" and checked["there"]["answered"] and names.in_doubt(url): # an older store: there is no more to find out, so it goes by its address, as before it could be asked
		if checked["name"] == "": # (else its address would give another storage's folder, and it was given a name of its own)
			checked["name"] = names.name_of(url)
		return _checked_plan(id, url, url, checked, func() -> Dictionary: return _done(true, "Storage at %s is too old to say which one it is, so it goes by its address on this headset. Unsent changes made for another name are listed on this page." % url))
	if checked["id"] == "":
		return _refused("Storage at %s gave no answer that tells, so nothing was changed. Try again." % url)
	return _checked_plan(id, url, url, checked, func() -> Dictionary: return _done(true, "Checked.")) # (the address stays: there is nothing to save but the name)


func plan_add_server(fields: Dictionary, scanned: bool) -> Dictionary:
	## A server typed into the form or read from a pairing code (`scanned`). When it is one this headset has and names another store than the saved one, that goes through the
	## same check as a typed address. A scanned one that does not answer does not replace the store there is.
	var address := StoreNames.clean(str(fields.get("store_url", "")))
	var known: Dictionary = main.server_store.find_by_url(str(fields.get("url", "")))
	var id := str(known.get("id", ""))
	var replaced := str(known.get("store_url", ""))
	var wanted := fields.duplicate()
	var save := func() -> Dictionary:
		var entry: Dictionary = main.add_server(wanted, true)
		return _done(not entry.is_empty(), "" if not entry.is_empty() else "Couldn't save that server (is the list full?).", entry)
	if address == "" or StoreNames.same(address, replaced) or _used_by_another(id, address) or (replaced == "" and _nothing_to_compare(address)):
		return _plan(func(_yes: bool) -> Dictionary: return save.call())
	var replaced_key := "" if known.is_empty() else _key(known, replaced, str(known["store_key"]))
	var checked: Dictionary = await mover.check_address(address, _key(fields, address, str(fields.get("store_key", ""))), replaced, replaced_key)
	if scanned and replaced != "" and not checked["there"]["answered"]:
		wanted.erase("store_url")
		wanted.erase("store_key")
		return _plan(func(_yes: bool) -> Dictionary:
			var result: Dictionary = save.call()
			if result["ok"]:
				result["message"] = "The storage in the code (%s) %s, so this headset goes on using %s. Scan the code again when it answers." % [address, "refused the key" if checked["there"]["refused"] else "did not answer", replaced]
			return result)
	return _plan(func(yes: bool) -> Dictionary:
		if id != "" and not _unchanged(id, replaced):
			return _done(false, CHANGED_MEANWHILE)
		return _name_and_save(id if id != "" else "-", address, checked, yes, save), str(checked["question"]), KEEP_APART if checked["question"] != "" else "")


# --- a store the server offers ----------------------------------------------------------------------------------------------------------------

func needs_check(address: String) -> bool:
	## Whether a store the server offers must be looked at before it is used: this headset knows a store, and not this address.
	return not names.knows_address(address) and not _nothing_to_compare(address)


func check_found(address: String, key: String) -> Dictionary:
	## Before a store the server offers is used, where none is saved: the plan to use it. With a question it becomes `found_question` (main.gd), and the store is not used until
	## the user has answered.
	var id: String = main.active_server_id
	var checked: Dictionary = await mover.check_address(address, key)
	if not checked["there"]["answered"]: # which one it is cannot be told, and used now it would get a name, and a folder, that may not be its own
		if main.active_server_id == id:
			found_silent = not checked["there"]["refused"]
		return _refused("Storage at %s did not answer." % address)
	var take := func() -> Dictionary:
		found_question = {}
		main.take_up_store(address, key)
		return _done(true, "Storage is used at %s." % address)
	return _plan(func(yes: bool) -> Dictionary:
		if main.active_server_id != id or main.store_url != "":
			found_question = {}
			return _done(false, CHANGED_MEANWHILE)
		return _name_and_save(id, address, checked, yes, take), str(checked["question"]), KEEP_APART if checked["question"] != "" else "")


# --- unsent work filed for another store --------------------------------------------------------------------------------------------------------

func elsewhere() -> Array:
	## cloud_manager.gd's list by the name it is filed under: [{name, title, server (one of this headset's servers uses that store), projects: [entries], files, gone}].
	var out: Array = []
	for entry in main.cloud.elsewhere:
		var name := str(entry["name"])
		if out.is_empty() or out[-1]["name"] != name:
			var title := "Folder %s" % name.trim_prefix(UnsentElsewhere.FOLDER) if not entry["recorded"] else name.get_slice("#", 0)
			var server := ""
			for s in main.server_entries():
				if str(s.get("store_url", "")) != "" and StoreNames.same(names.name_of(str(s["store_url"])), name):
					server = str(s["name"])
			out.append({"name": name, "title": title, "server": server, "recorded": entry["recorded"], "projects": [], "files": 0, "gone": 0})
		out[-1]["projects"].append(entry)
		out[-1]["files"] += (entry["files"] as Array).size()
		out[-1]["gone"] += (entry["gone"] as Array).size()
	return out


func plan_hand_over(name: String) -> Dictionary:
	## "Send them to this storage": the unsent changes filed under `name` go to the store in use.
	if not main.cloud.is_configured():
		return _refused("No storage is in use, so there is nowhere to send them.")
	var url: String = main.store_url
	var check: Dictionary = await mover.check_hand_over(name, url, main._key_for_use("store"))
	if not check["ok"]:
		return _refused(str(check["message"]))
	var for_name: String = main.cloud.store_name
	var recorded := not name.begins_with(UnsentElsewhere.FOLDER)
	var question := ""
	if not check["proved"]:
		question = ("The changes were made for the storage first used at %s. %s" % [name.get_slice("#", 0), check["question"]] if recorded
			else "This headset has no record of the folder %s, so it is not known which of its files were sent, or to which storage." % name.trim_prefix(UnsentElsewhere.FOLDER))
		question += "\n\nSend them to %s? Say yes only if this is the same storage, or has taken its place. A file that is there already is not replaced: you are asked which one to keep. A project that is not there is made again, with only these files in it." % url
	return _plan(func(yes: bool) -> Dictionary:
		if not yes:
			return _done(false, "Nothing was sent.")
		if main.cloud.store_name != for_name or main.store_url != url:
			return _done(false, CHANGED_MEANWHILE)
		var result: Dictionary = await main.cloud.hand_over(name, check["proved"])
		var text := "%d file%s filed for this storage (%s). See Files > Server projects." % [result["handed"], "" if int(result["handed"]) == 1 else "s", ", ".join(PackedStringArray(result["projects"]))] if int(result["handed"]) > 0 else "Nothing was sent."
		if not (result["stayed"] as Array).is_empty():
			text += " Not sent, and still listed here: %s." % "; ".join(PackedStringArray(result["stayed"]))
		return _done(int(result["handed"]) > 0, text), question)
