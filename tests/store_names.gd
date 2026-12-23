extends SceneTree
## H4, the rules without the app: scripts/cloud/store_names.gd (address -> name, name -> store ID; one atomic write; a damaged file), store_mover.gd (the same store, a copy, another
## one, one that does not answer, an older one), and unsent_elsewhere.gd (what is listed, and handing it over, stopped after every write). The whole app is tests/store_move.gd.
## Run: "$GODOT" --headless --path . --script res://tests/store_names.gd  (see tests/README.md)

const Rig := preload("res://tests/cloud_rig.gd")
const FakeStore := preload("res://tests/fake_project_store.gd")
const StoreNet := preload("res://tests/store_net.gd")
const StoreNames := preload("res://scripts/cloud/store_names.gd")
const StoreMover := preload("res://scripts/cloud/store_mover.gd")
const Paths := preload("res://scripts/cloud/cloud_paths.gd")
const Files := preload("res://scripts/cloud/cloud_files.gd")
const State := preload("res://scripts/cloud/cloud_state.gd")
const Project := preload("res://scripts/cloud/cloud_project.gd")
const Client := preload("res://scripts/cloud/cloud_store_client.gd")
const Elsewhere := preload("res://scripts/cloud/unsent_elsewhere.gd")

const OLD := "http://192.168.1.5:8200"
const NEW := "http://192.168.1.5:8000/store"
const ONE := "store-one-aaaa"
const TWO := "store-two-bbbb"

var base := ProjectSettings.globalize_path("user://cloud_test/names")
var net: StoreNet


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func store(id: String, instance: String) -> FakeStore:
	var fake := FakeStore.new()
	fake.store_id = id
	fake.instance = instance
	return fake


func fresh_names() -> StoreNames:
	for path in [StoreNames.path(), StoreNames.last_good_path()]:
		DirAccess.remove_absolute(path)
	var names := StoreNames.new()
	names.load_from_disk()
	return names


func _initialize() -> void:
	OS.set_environment("DIDSA_SERVERS_PATH", "user://servers_names_test.cfg")
	Rig.wipe(base)
	tables()
	folders()
	await rules()
	await handing_over_rules()
	await listing()
	await handing_over()
	DirAccess.remove_absolute(StoreNames.path())
	Rig.wipe(base)
	quit()


func tables() -> void:
	var names := fresh_names()
	check("the names are kept beside servers.cfg", StoreNames.path() == "user://servers_names_test_stores.json")
	check("an address nobody named is its own name, and nothing is written for it", names.name_of(OLD + "/") == OLD and names.name_of("") == "" and not names.knows_any() and not FileAccess.file_exists(StoreNames.path()))
	check("the ID is learnt at the first answer", names.remember(OLD, ONE) and names.id_of(OLD) == ONE and names.knows_address(OLD))
	check("...another ID later is another store, and changes nothing", not names.remember(OLD, TWO) and names.id_of(OLD) == ONE)
	check("a second address gets the same name", names.name_store(NEW, OLD, ONE) == "" and names.name_of(NEW) == OLD and names.name_of(NEW.to_upper()) == OLD and names.addresses_of(OLD) == [OLD, NEW])
	check("a name never changes its ID", names.name_store(NEW, OLD, TWO) != "" and names.id_of(OLD) == ONE)
	var again := StoreNames.new()
	again.load_from_disk()
	check("both tables come back from the disk", again.at == names.at and again.ids == names.ids)
	check("a new name for another store at a known address is not the address", names.new_name(OLD, TWO) == OLD + "#" + TWO and names.new_name("http://pi:1", TWO) == "http://pi:1" and names.new_name("http://pi:1", TWO, ["http://pi:1"]) == "http://pi:1#" + TWO)
	names.name_store(OLD, OLD + "#" + TWO, TWO)
	check("the first store's name is kept with its ID when its address is given to another", names.id_of(OLD) == ONE and names.names_with_id(ONE) == [OLD] and names.addresses_of(OLD) == [NEW] and names.name_of(OLD) == OLD + "#" + TWO)
	# a write that fails changes nothing
	DirAccess.remove_absolute(StoreNames.path())
	DirAccess.make_dir_recursive_absolute(StoreNames.path()) # a folder is in the way
	var before := names.at.duplicate()
	var failed := names.name_store("http://pi:9", "http://pi:9", ONE)
	check("a name that cannot be saved is not used either", failed != "" and names.at == before and not names.knows_address("http://pi:9"))
	DirAccess.remove_absolute(StoreNames.path())
	var file := FileAccess.open(StoreNames.path(), FileAccess.WRITE)
	file.store_string("{\"at\": {\"x\"")
	file.close()
	again.load_from_disk()
	check("a damaged file: the last good one is used, and nothing is learnt until it is settled", again.bad_file and again.name_of(NEW) == names.name_of(NEW) and again.remember("http://pi:7", TWO) and not again.knows_address("http://pi:7") and FileAccess.get_file_as_string(StoreNames.path()) == "{\"at\": {\"x\"")
	DirAccess.remove_absolute(StoreNames.last_good_path())
	again.load_from_disk()
	check("...with none: every store goes by its address", again.bad_file and again.at.is_empty() and again.ids.is_empty() and again.name_of(NEW) == NEW)
	check("...the next change replaces it", again.name_store(OLD, OLD, ONE) == "" and not again.bad_file)
	FileAccess.open(StoreNames.path(), FileAccess.WRITE).close()
	again.load_from_disk()
	again.saved = func() -> Array: return ["", "http://pi:6", "http://pi:7"]
	again.name_store("http://pi:7", "http://pi:7", TWO)
	var later := StoreNames.new()
	later.load_from_disk()
	check("...a server's address it did not know stays in doubt, and nothing is learnt for it", not later.bad_file and later.in_doubt("http://pi:6") and not later.in_doubt("http://pi:7") and later.remember("http://pi:6", ONE) and not later.knows_address("http://pi:6"))
	check("...while others are learnt as ever", later.remember("http://pi:8", ONE) and later.knows_address("http://pi:8"))
	later.name_store("http://pi:6", "http://pi:6", "")
	check("...until it is named", not later.lost_any())
	DirAccess.remove_absolute(StoreNames.last_good_path())
	again = fresh_names()
	again.name_store(OLD, OLD, ONE)
	again.filed = func() -> Array: return ["http://nas.local", OLD]
	check("addresses that give one folder: taken by another store, or by one that is not known to be the same", again.folder_taken("https://nas.local", ONE) and again.folder_taken("https://nas.local/store", "") and again.folder_taken("http://192.168.1.5:8200/x", TWO))
	check("...not by the same store, nor for a name already in use", not again.folder_taken("http://192.168.1.5:8200/x", ONE) and not again.folder_taken("http://nas.local", TWO) and not again.folder_taken(NEW, TWO))
	check("...and then a name with a folder of its own is given", again.new_name("https://nas.local", ONE) == "https://nas.local#" + ONE)


func folders() -> void:
	check("a name with a # has a folder of its own", Paths.host_folder(OLD) == "192.168.1.5_8200" and Paths.host_folder(OLD + "#" + TWO) != Paths.host_folder(OLD) and Paths.host_folder(OLD + "#" + TWO).begins_with("192.168.1.5_8200_") and Paths.host_folder(NEW + "#" + ONE) != Paths.host_folder(NEW + "#" + TWO))
	check("a store known by its folder goes back to that folder", Paths.host_folder("folder:192.168.1.5_8200") == "192.168.1.5_8200")


func mover_for(names: StoreNames) -> StoreMover:
	var mover := StoreMover.new(names)
	mover.ask = net.health
	mover.key_for = func(_address: String) -> String: return "test-key"
	mover.holds_unsent = func(name: String) -> bool: return name == OLD
	return mover


func rules() -> void:
	net = StoreNet.new()
	net.slow = 1
	var one := store(ONE, "instance-1")
	net.stores = {OLD: one, NEW: one}
	var names := fresh_names()
	var mover := mover_for(names)
	var said: Dictionary = await mover.check_move(OLD, "test-key", NEW, "test-key")
	check("one running store at both addresses: proved, no question", said["ok"] and said["question"] == "" and said["id"] == ONE and names.id_of(OLD) == ONE)
	said = await mover.check_move(OLD, "test-key", NEW, "")
	check("an address with no key is not asked", not said["ok"] and net.asked_at(NEW).size() == 1)
	said = await mover.check_move(OLD, "test-key", NEW, "wrong")
	check("a refused key is said", not said["ok"] and "refused the key" in said["message"])
	net.down[OLD] = true
	said = await mover.check_move(OLD, "test-key", NEW, "test-key")
	check("the old address does not answer and the ID is the same: the user is asked", said["ok"] and "Is it the same one?" in said["question"])
	said = await mover_for(fresh_names()).check_move(OLD, "test-key", NEW, "test-key")
	check("...its ID was never learnt: nothing is done", not said["ok"] and "never learnt" in said["message"])
	net.down = {NEW: true}
	said = await mover.check_move(OLD, "test-key", NEW, "test-key")
	check("the new address does not answer: nothing is done", not said["ok"] and "did not answer" in said["message"])
	net.down = {}
	net.stores[NEW] = store(ONE, "instance-2")
	names = fresh_names()
	mover = mover_for(names)
	said = await mover.check_move(OLD, "test-key", NEW, "test-key")
	check("the same ID and another run: a copy, after asking both once more", not said["ok"] and "is a copy" in said["message"])
	net.stores[NEW] = store(TWO, "instance-2")
	said = await mover.check_move(OLD, "test-key", NEW, "test-key")
	check("another ID: another store", not said["ok"] and "another one" in said["message"])
	net.stores[NEW] = store("", "")
	said = await mover.check_move(OLD, "test-key", NEW, "test-key")
	check("an older store: nothing is offered", not said["ok"] and "too old" in said["message"])

	# an address that is typed
	net.stores = {OLD: one, NEW: one}
	names = fresh_names()
	mover = mover_for(names)
	var typed: Dictionary = await mover.check_address(NEW, "test-key", OLD, "test-key")
	check("typed: the same store gets the name it has", typed["name"] == OLD and typed["question"] == "" and "the same storage" in typed["note"])
	net.down[OLD] = true
	typed = await mover_for(fresh_names()).check_address(NEW, "test-key", OLD, "test-key")
	check("...the old one never learnt and silent, with unsent work: asked; no keeps them apart", typed["name"] == OLD and "never learnt" in typed["question"] and typed["name_if_no"] == NEW)
	names = fresh_names()
	names.remember(OLD, ONE)
	typed = await mover_for(names).check_address(NEW, "test-key")
	check("...the old one no longer saved, but known by its ID: asked", typed["name"] == OLD and "Is it the same one?" in typed["question"] and typed["name_if_no"] == NEW)
	net.down = {}
	typed = await mover_for(names).check_address(NEW, "test-key")
	check("...and proved when it answers", typed["name"] == OLD and typed["question"] == "")
	net.stores[NEW] = store(ONE, "instance-9")
	typed = await mover_for(names).check_address(NEW, "test-key", OLD, "test-key")
	check("...a copy gets a name of its own", typed["name"] == NEW and typed["question"] == "")
	net.stores[OLD] = store(TWO, "instance-3")
	typed = await mover_for(names).check_address(OLD, "test-key")
	check("another store at the address in use gets another name; the first keeps its own", typed["name"] == OLD + "#" + TWO and typed["question"] == "")
	names.name_store(OLD, typed["name"], TWO)
	net.stores[OLD] = one
	typed = await mover_for(names).check_address(OLD, "test-key")
	check("...and the first one back at it is asked about, having unsent work", typed["name"] == OLD and "back again" in typed["question"])
	net.stores[NEW] = store("", "")
	typed = await mover_for(names).check_address(NEW, "test-key", OLD, "test-key")
	check("an older store: used as before, and said", typed["name"] == "" and "too old" in typed["note"])


# --- unsent work that is not for the store in use ---------------------------------------------------------------------------------------------------

func project(fake: FakeStore, name: String, project_name: String) -> Project:
	var state := State.open(Paths.state_dir(name, project_name, base + "/state"))
	state.store_url = name
	state.project = project_name
	return Project.new(Client.new(fake, "http://fake", fake.key, "Quest 3"), project_name, Paths.mirror_dir(base + "/mirror", name, project_name), state)


func write(p: Project, path: String, text: String) -> void:
	Files.write_bytes_atomic(p.abs_path(path), text.to_utf8_buffer())


func find(in_use: String, knows: bool = true) -> Array:
	return Elsewhere.find(base + "/state", base + "/mirror", in_use, func(_p: String) -> bool: return knows, base + "/mirror")


func handing_over_rules() -> void:
	## Which unsent work may go without a question: only what is known to be made for this very store.
	var one := store(ONE, "instance-1")
	net = StoreNet.new()
	net.stores = {OLD: one, NEW: one}
	var names := fresh_names()
	names.name_store(NEW, NEW, ONE)
	var mover := StoreMover.new(names)
	mover.ask = net.health
	mover.key_for = func(_address: String) -> String: return one.key
	var said: Dictionary = await mover.check_hand_over(OLD, NEW, one.key)
	check("sending on: both addresses reach one store now, but its ID was never learnt for the changes: asked, not proved", said["ok"] and not said["proved"] and "never learnt" in said["question"] and "reaches this storage now" in said["question"])
	names.name_store(OLD, OLD, ONE)
	said = await mover.check_hand_over(OLD, NEW, one.key)
	check("...learnt: proved, and no question", said["ok"] and said["proved"] and said["question"] == "")
	one.store_id = TWO # set up anew
	names.ids[NEW] = TWO
	said = await mover.check_hand_over(OLD, NEW, one.key)
	check("...set up anew since: asked", said["ok"] and not said["proved"] and "another ID" in said["question"])


func listing() -> void:
	Rig.wipe(base)
	var one := store(ONE, "instance-1")
	one.add_project("Gearbox")
	one.put_direct("Gearbox", "A.didsa", Rig.native("a", "v1"))
	one.put_direct("Gearbox", "B.didsa", Rig.native("b", "v1"))
	var p := project(one, OLD, "Gearbox")
	await p.sync()
	for path in ["A.didsa", "B.didsa"]:
		await p.ensure_file(path)
	check("a project that is level with its store is not listed", find(NEW).is_empty())
	write(p, "A.didsa", Rig.native("a", "by hand"))
	write(p, "notes/New.didsa", Rig.native("n", "dropped in"))
	var found := find(NEW)
	check("changes made by hand in the folder are listed, though nothing had looked at them", found.size() == 1 and found[0]["name"] == OLD and found[0]["project"] == "Gearbox" and found[0]["files"] == ["A.didsa", "notes/New.didsa"] and found[0]["recorded"])
	check("...not when that store is the one in use", find(OLD).is_empty())
	p = project(one, OLD, "Gearbox")
	p.state.put_mine("B.didsa", "mine".to_utf8_buffer(), 1)
	p.state.save()
	DirAccess.remove_absolute(p.abs_path("A.didsa"))
	found = find(NEW)
	check("a save whose file is gone is said, and a \"mine\" copy is not unsent work", found[0]["gone"] == ["A.didsa"] and found[0]["files"] == ["notes/New.didsa"])
	# no record: the app was installed again
	Rig.wipe(base + "/state")
	found = find(NEW)
	check("a folder with no record is listed as such", found.size() == 1 and found[0]["name"] == "folder:192.168.1.5_8200" and not found[0]["recorded"] and found[0]["files"] == ["B.didsa", "notes/New.didsa"])
	check("...not the folder in use", find(OLD).is_empty())
	# two names that share a folder
	Rig.wipe(base)
	var q := project(one, "https://pi.example.net", "Gearbox")
	write(q, "C.didsa", Rig.native("c", ""))
	q.scan()
	check("two stores that share a folder: left to the project in use when it has one, listed when it has not", find("http://pi.example.net").is_empty() and find("http://pi.example.net", false).size() == 1)


func handing_over() -> void:
	for stop in [-1, 0, 1, 2, 3, 4]:
		await _hand_over_stopped(stop)
	# the same store proved: the versions hold
	Rig.wipe(base)
	var one := store(ONE, "instance-1")
	one.add_project("Gearbox")
	one.put_direct("Gearbox", "A.didsa", "v1")
	var from := project(one, OLD, "Gearbox")
	await from.sync()
	await from.ensure_file("A.didsa")
	write(from, "A.didsa", "mine")
	var to := project(one, NEW, "Gearbox")
	await to.sync()
	var done := Elsewhere.hand_over(from, to, true)
	check("proved to be one store: a change keeps the version it was based on, and is sent without a question", done["handed"] == ["A.didsa"] and to.state.queue["A.didsa"]["base"] == 1 and (await to.sync())["sent"] == ["A.didsa"] and one.version_of("Gearbox", "A.didsa") == 2)
	# what must not be written over
	write(from, "A.didsa", "mine 2")
	write(from, "B.didsa", "b from there")
	write(from, "C.didsa", "c from there")
	write(from, "D.didsa", "d the same")
	write(to, "A.didsa", "an edit here")
	write(to, "B.didsa", "b kept here only")
	to.scan()
	to.keep_local_only("B.didsa")
	one.put_direct("Gearbox", "C.didsa", "c on the store")
	await to._pull({"refreshed": [], "reachable": true, "error": ""})
	await to.ensure_file("C.didsa")
	write(to, "D.didsa", "d the same")
	to.held_provider = func() -> Array: return ["C.didsa"]
	done = Elsewhere.hand_over(from, to, false)
	check("a file with another change waiting, kept here only, or open is not written over, and is still listed", (done["stayed"] as Dictionary).keys() == ["A.didsa", "B.didsa", "C.didsa"] and FileAccess.get_file_as_string(to.abs_path("A.didsa")) == "an edit here" and FileAccess.get_file_as_string(to.abs_path("B.didsa")) == "b kept here only" and FileAccess.get_file_as_string(to.abs_path("C.didsa")) == "c on the store" and find(NEW)[0]["files"] == ["A.didsa", "B.didsa", "C.didsa"])
	check("...one with the same bytes here is done with", done["handed"] == ["D.didsa"] and to.state.queue.has("D.didsa"))
	check("the other folder keeps every file", FileAccess.get_file_as_string(from.abs_path("D.didsa")) == "d the same")
	write(from, "D.didsa", "d changed again")
	check("...and a further change there is unsent again", "D.didsa" in find(NEW)[0]["files"])


func _hand_over_stopped(stop: int) -> void:
	## Another store than the changes were made for, with a file of the same name at the same version: nothing may be replaced unseen, wherever it is stopped.
	Rig.wipe(base)
	var one := store(ONE, "instance-1")
	var two := store(TWO, "instance-2")
	for fake in [one, two]:
		fake.add_project("Gearbox")
	one.put_direct("Gearbox", "A.didsa", "one v1")
	two.put_direct("Gearbox", "A.didsa", "two v1")
	var from := project(one, OLD, "Gearbox")
	await from.sync()
	await from.ensure_file("A.didsa")
	write(from, "A.didsa", "my change")
	write(from, "New.didsa", "my new file")
	var to := project(two, NEW, "Gearbox")
	await to.sync()
	await to.ensure_file("A.didsa") # the same path, the same version number, another file
	Elsewhere.hand_over(from, to, false, stop)
	var label := "in one go" if stop < 0 else "stopped after %d writes" % stop
	if stop >= 0: # the app starts again: a sync of what is there, then the same button
		to = project(two, NEW, "Gearbox")
		await to.sync()
		check("handing over %s: the other store's file is not replaced by the next sync" % label, two.file_bytes("Gearbox", "A.didsa").get_string_from_utf8() == "two v1")
		check("...and nothing is out of sight", (not find(NEW).is_empty() and find(NEW)[0]["files"].size() == 2) or (FileAccess.get_file_as_string(to.abs_path("A.didsa")) == "my change" and to.state.queue["A.didsa"]["base"] == null))
		from = project(one, OLD, "Gearbox")
		Elsewhere.hand_over(from, to, false)
	await to.sync()
	var clashes := to.conflicts()
	check("handed over %s: the file that is there already is asked about" % label, clashes.size() == 1 and clashes[0]["path"] == "A.didsa" and clashes[0]["clash"]["reason"] == "exists" and two.version_of("Gearbox", "A.didsa") == 1)
	await to.resolve({"A.didsa": Project.KEEP_MINE})
	await to.sync()
	check("...then both are sent, once, and nothing is left", two.file_bytes("Gearbox", "A.didsa").get_string_from_utf8() == "my change" and two.version_of("Gearbox", "A.didsa") == 2 and two.version_of("Gearbox", "New.didsa") == 1 and find(NEW).is_empty())
	check("...and the folder it came from is as it was", FileAccess.get_file_as_string(from.abs_path("A.didsa")) == "my change" and one.version_of("Gearbox", "A.didsa") == 1)
