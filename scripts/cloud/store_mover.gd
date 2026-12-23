extends RefCounted
## H4: is the store at one address the one at another? The rules of DIDSA-CAD's client/lib/storage/server/store_mover.dart (docs/one-server-scope.md there, section 5), for the
## headset. It decides and says; it changes nothing but what is learnt about a store (StoreNames.remember). scripts/landing/store_settings.gd acts on it.
##
##   * Proved: both addresses answer now with the same `store_id` and the same `instance` (random at each start of a store, never saved).
##   * Another store: another `store_id`, or the same one with another `instance`: a copy of its folder, running beside it.
##   * Not known: one of them does not answer. The ID it had is then evidence, not proof, and only the user can say.
##
## Unlike DIDSA CAD, nothing here refuses because of unsent work filed under the other address's own name: it is always listed on the Servers page and can be sent from there
## (unsent_elsewhere.gd), so a change of name hides nothing.

const StoreNames := preload("res://scripts/cloud/store_names.gd")

enum Same { YES, COPY, ANOTHER, UNKNOWN }

const ONLY_YES := "Only say yes if you know: your unsent changes will be sent there."

var names: StoreNames
var ask := Callable() ## (url, key) -> {ok, code, health: {store_id, instance}}: asks that store's /health (a coroutine)
var key_for := Callable() ## (address) -> the key that may be sent there, "" for none
var holds_unsent := Callable() ## (name) -> bool: this headset has unsent work filed under that name


func _init(p_names: StoreNames = null) -> void:
	names = p_names


func ask_one(url: String, key: String) -> Dictionary:
	## {answered, refused, asked, id, instance}. With no key that may be sent there, it is not asked at all. `id` and `instance` are "" for a store too old to say.
	var out := {"answered": false, "refused": false, "asked": false, "id": "", "instance": ""}
	if url == "" or key == "":
		return out
	out["asked"] = true
	var said: Dictionary = await ask.call(url, key)
	out["answered"] = bool(said.get("ok", false))
	out["refused"] = int(said.get("code", 0)) in [401, 403]
	var health: Dictionary = said.get("health", {})
	if out["answered"] and str(health.get("store_id", "")) != "" and str(health.get("instance", "")) != "":
		out["id"] = str(health["store_id"])
		out["instance"] = str(health["instance"])
	return out


func _ask_both(a: String, a_key: String, b: String, b_key: String) -> Array:
	## Both at the same time.
	var out := [null, null]
	var one := func(i: int, url: String, key: String) -> void:
		out[i] = await ask_one(url, key)
	one.call(0, a, a_key)
	one.call(1, b, b_key)
	while out.has(null):
		await Engine.get_main_loop().process_frame
	return out


static func _decide(one: Dictionary, two: Dictionary) -> int:
	if one["id"] == "" or two["id"] == "":
		return Same.UNKNOWN
	if one["id"] != two["id"]:
		return Same.ANOTHER
	return Same.YES if one["instance"] == two["instance"] else Same.COPY


func compare(a: String, a_key: String, first: Dictionary, b: String, b_key: String, second: Dictionary) -> int:
	var once := _decide(first, second)
	if once != Same.COPY:
		return once
	# The same ID and another run: a copy, or the store was started again between the two answers. Both are asked once more.
	var again: Array = await _ask_both(a, a_key, b, b_key)
	return _decide(again[0], again[1])


# --- the button --------------------------------------------------------------------------------------------------------------------------

func check_move(from: String, from_key: String, to: String, to_key: String) -> Dictionary:
	## Whether the store in use, reached at `from`, may be reached at `to` from now on. {ok, message (why not), id, question ("" = proved)}.
	var said: Array = await _ask_both(to, to_key, from, from_key)
	var there: Dictionary = said[0]
	var here: Dictionary = said[1]
	var no := func(why: String) -> Dictionary: return {"ok": false, "message": why, "id": "", "question": ""}
	if not there["answered"]:
		if there["refused"]:
			return no.call("Storage at %s refused the key saved for it, so nothing was changed." % to)
		return no.call("Storage at %s did not answer, so nothing was changed. Try again when it does." % to)
	if there["id"] == "":
		return no.call("Storage at %s is too old to say which one it is, so nothing was changed. Update the server first." % to)
	if here["answered"] and here["id"] == "":
		return no.call("Storage at %s is too old to say which one it is, so nothing was changed. Update the server first." % from)
	if here["id"] != "" and not names.remember(from, here["id"]):
		return no.call("Another storage answers at %s than the one your projects here were made for, so nothing was changed. Press \"Check this storage\" first." % from)
	var same: int = await compare(to, to_key, there, from, from_key, here)
	var had := names.id_of(names.name_of(from))
	if same == Same.COPY:
		return no.call("Storage at %s is a copy of the one at %s, not the same one, so nothing was changed." % [to, from])
	if same == Same.UNKNOWN and had == "":
		return no.call("%s did not answer, and this headset never learnt which storage it was, so nothing was changed." % from)
	if same == Same.ANOTHER or had != there["id"]:
		return no.call("Storage at %s is another one, not the one at %s, so nothing was changed." % [to, from])
	return {"ok": true, "message": "", "id": there["id"], "question": _same_id(to, from) if same == Same.UNKNOWN else ""}


# --- an address that is typed, scanned or found -----------------------------------------------------------------------------------------------

func check_address(address: String, key: String, replaced: String = "", replaced_key: String = "") -> Dictionary:
	## Which store `address`, about to be used in place of `replaced` ("" = nothing), reaches, and so which name it gets.
	## {there, id, name ("" = leave it as it is), note (what to tell the user), question ("" = none), name_if_no}. `name` is right only if the user answers the question with yes.
	var url := StoreNames.clean(address)
	var current := "" if StoreNames.same(replaced, url) else StoreNames.clean(replaced)
	var current_name := names.name_of(current)
	var own := names.name_of(url)
	var said: Array = await _ask_both(url, key, current, replaced_key)
	var there: Dictionary = said[0]
	var here: Dictionary = said[1]
	var id: String = there["id"]
	var out := {"there": there, "id": id, "name": "", "note": "", "question": "", "name_if_no": ""}
	if id == "":
		if current != "" and not StoreNames.same(current_name, own):
			out["note"] = "It is not known whether it is the same storage as %s: %s. What was not sent from there is kept, and listed on the Servers page." % [current, "it is too old to say" if there["answered"] else ("it refused the key" if there["refused"] else "it did not answer")]
		if names.folder_taken(own, "", [current_name] if current != "" and not StoreNames.same(current_name, own) else []):
			out["name"] = names.new_name(url, "", [current_name] if current != "" else [])
		return out
	if here["id"] != "":
		names.remember(current, here["id"])
	var not_these: Array = [] # names that are not this store's although their ID fits: a copy of it is running where they are

	# The store in use now.
	if current != "":
		var its_id := names.id_of(current_name)
		match await compare(url, key, there, current, replaced_key, here):
			Same.YES:
				if its_id in ["", id]:
					return _link(out, url, current_name, current, not_these)
			Same.COPY:
				not_these.append(current_name)
			Same.UNKNOWN:
				if not here["answered"] and not StoreNames.same(current_name, own):
					if its_id == id:
						return _link(out, url, current_name, current, not_these, _same_id(url, current))
					if its_id == "" and holds_unsent.is_valid() and holds_unsent.call(current_name):
						return _link(out, url, current_name, current, not_these, _never_learnt(url, current))

	if names.id_of(own) == id and not _has(not_these, own):
		out["name"] = own
		return out

	# Any other name this headset has for the store with this ID.
	var maybe := ""
	for name: String in names.names_with_id(id):
		if StoreNames.same(name, own) or _has(not_these, name):
			continue
		var is_copy := false
		for other: String in names.addresses_of(name):
			if StoreNames.same(other, url) or StoreNames.same(other, current):
				continue
			var other_key := str(key_for.call(other)) if key_for.is_valid() else ""
			var same: int = await compare(url, key, there, other, other_key, await ask_one(other, other_key))
			if same == Same.YES:
				return _link(out, url, name, other, not_these)
			is_copy = is_copy or same == Same.COPY
		if is_copy:
			not_these.append(name)
		elif maybe == "":
			maybe = name
	if maybe != "":
		var others: Array = names.addresses_of(maybe).filter(func(a: String) -> bool: return not StoreNames.same(a, url))
		var seen_at: String = maybe.get_slice("#", 0) if others.is_empty() else others[0]
		if not StoreNames.same(seen_at, url):
			return _link(out, url, maybe, seen_at, not_these, _same_id(url, seen_at))
		return _link(out, url, maybe, seen_at, not_these, _back_again(url) if holds_unsent.is_valid() and holds_unsent.call(maybe) else "")

	# None this headset knows. The address's own name is not for it when that belongs to another store: the versions and copies filed there would be taken for this one's.
	var other_there: bool = names.id_of(own) != "" or _has(not_these, own)
	if not other_there and not names.folder_taken(own, id, not_these):
		out["name"] = own
		return out
	out["name"] = names.new_name(url, id, not_these + [own])
	out["note"] = "It gets a folder of its own on this headset: the one its address would have belongs to another storage." if not other_there else "Another storage answers at this address than the one this headset knew there. What belongs to the other one is kept in its own folder, and is not sent here."
	return out


func _link(out: Dictionary, url: String, name: String, seen_at: String, not_these: Array, question: String = "") -> Dictionary:
	## `url` reaches the store called `name`, also seen at `seen_at` (proved now, unless there is a question).
	out["name"] = name
	out["question"] = question
	out["note"] = "It is the same storage as %s: your projects, their folders and your unsent changes are as they were." % seen_at if not StoreNames.same(seen_at, url) else ""
	if question != "":
		var own := names.name_of(url)
		var own_is_free: bool = not StoreNames.same(own, name) and not _has(not_these, own) and names.id_of(own) in ["", out["id"]] and not names.folder_taken(own, out["id"], not_these + [name])
		out["name_if_no"] = own if own_is_free else names.new_name(url, out["id"], not_these + [own, name])
	return out


static func _has(list: Array, name: String) -> bool:
	return list.any(func(other: String) -> bool: return StoreNames.same(other, name))


# --- unsent changes under another name ------------------------------------------------------------------------------------------------------

func check_hand_over(name: String, url: String, key: String) -> Dictionary:
	## Whether the unsent changes filed under `name` may be sent to the store in use, at `url`. {ok, message (why not), proved, question}: unless it is proved now that they are
	## one store there is a question, and only the user can answer it.
	var no := func(why: String) -> Dictionary: return {"ok": false, "message": why, "proved": false, "question": ""}
	var there: Dictionary = await ask_one(url, key)
	if there["id"] == "":
		return no.call("Storage at %s %s, so nothing was changed." % [url, "is too old to say which one it is" if there["answered"] else "did not answer"])
	if not names.remember(url, there["id"]):
		return no.call("Nothing was changed. Press \"Check this storage\" first: another storage answers here than before.")
	var its_id := names.id_of(name)
	var proved := false
	var lines: PackedStringArray = []
	for other: String in names.addresses_of(name):
		if StoreNames.same(other, url):
			continue
		var other_key := str(key_for.call(other)) if key_for.is_valid() else ""
		var answer: Dictionary = await ask_one(other, other_key)
		var same: int = await compare(url, key, there, other, other_key, answer)
		if same == Same.COPY or (same == Same.ANOTHER and answer["id"] == its_id):
			return no.call("Those changes are for the storage at %s, which is another one and answers. Nothing was changed. Use that address to send them." % other)
		match same:
			Same.YES:
				if its_id == there["id"]:
					proved = true
				else: # that it is reached there now does not say that the changes were made for it: it may have been set up anew since
					lines.append("%s reaches this storage now." % other)
			Same.ANOTHER:
				lines.append("%s answers just now, as another storage than this one." % other)
			_:
				lines.append("%s gives no answer that tells just now." % other if answer["asked"] else "%s was not asked, because this headset has no key for it any more: it may still be running, and then going back to it is the way to send them." % other)
	if its_id == "":
		lines.append("This headset never learnt which storage that was.")
	elif its_id == there["id"]:
		lines.append("It had the same ID as this one, so it is this storage or a copy of it.")
	else:
		lines.append("It had another ID than this one, so it was another storage, or this one was set up anew.")
	return {"ok": true, "message": "", "proved": proved, "question": "" if proved else "\n".join(lines)}


# --- the questions ----------------------------------------------------------------------------------------------------------------------

static func _same_id(address: String, from: String) -> String:
	return "%s cannot be asked just now. Storage at %s has the ID that %s had the last time it answered, so it is either the same storage or a copy of its folder.\n\nIs it the same one? %s" % [from, address, from, ONLY_YES]


static func _back_again(address: String) -> String:
	return "Storage at %s has the ID of the storage this headset has unsent changes for, which was first used here. So it is either that storage, back again, or an older copy of its folder.\n\nIs it the same one? %s" % [address, ONLY_YES]


static func _never_learnt(address: String, from: String) -> String:
	return "%s cannot be asked just now, and this headset never learnt which storage it was. There are unsent changes from there.\n\nIs storage at %s the same one? %s" % [from, address, ONLY_YES]
