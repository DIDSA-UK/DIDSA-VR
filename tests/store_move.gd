extends SceneTree
## H4, the whole app (main.tscn, the Servers page's own buttons, no backend): a headset set up with the store at port 8200 goes over to the server's one address, with everything a
## headset can hold (a queued save, changes made by hand in the folder, a "mine" copy, a clash, a half-finished large upload, an open project), stopped between the two writes, the old
## address silent, a copy, another store with the same project, an older store; the ways round the button (a pairing code with another `p`, an address typed, Remove store); a store set
## up anew; and unsent work kept for another store, listed and sent. The stores are tests/fake_project_store.gd behind tests/store_net.gd.
## NOT covered: a headset, a real press; the real stack is tests/e2e_one_server.gd.
## Run: "$GODOT" --headless --path . --script res://tests/store_move.gd  (see tests/README.md)

const Rig := preload("res://tests/cloud_rig.gd")
const FakeStore := preload("res://tests/fake_project_store.gd")
const StoreNet := preload("res://tests/store_net.gd")
const Client := preload("res://scripts/cloud/cloud_store_client.gd")
const CloudPaths := preload("res://scripts/cloud/cloud_paths.gd")
const Project := preload("res://scripts/cloud/cloud_project.gd")
const Payload := preload("res://scripts/landing/pairing_payload.gd")
const StoreNames := preload("res://scripts/cloud/store_names.gd")
const ServerStore := preload("res://scripts/landing/server_store.gd")

const PI := "http://192.168.1.5:8000"
const OLD := "http://192.168.1.5:8200"
const NEW := PI + "/store"
const ONE := "store-one-aaaa"
const TWO := "store-two-bbbb"
const SERVERS := "user://servers_move_test.cfg"
const SETTINGS := "user://settings_move_test.cfg"

var base := ProjectSettings.globalize_path("user://cloud_test/move")
var main
var net: StoreNet
var one: FakeStore
var retry: Array = [] ## the app's extras_retry_seconds at the next start


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func frames(count: int = 3) -> void:
	for i in count:
		await process_frame


func store(id: String, instance: String) -> FakeStore:
	var fake := FakeStore.new()
	fake.store_id = id
	fake.instance = instance
	return fake


func start() -> void:
	## The app is started (again), on what is on the disk.
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	main.landing_enabled = true
	main._settings.folder_asked = true
	main.health_override = net.health
	main.test_server_override = func(url: String, key: String) -> Dictionary:
		return ({"message": ""} as Dictionary).merged(await net.health(url, key), true)
	if not retry.is_empty():
		main.extras_retry_seconds = retry
	root.add_child(main)
	while main.cloud == null:
		await process_frame
	main.cloud.transport = net
	main._settings.device_name = "Quest 3"
	await settle()


func stop() -> void:
	main.queue_free()
	await frames(2)


func wait_until(condition: Callable) -> void:
	for i in 600:
		if condition.call():
			return
		await process_frame


func settle() -> void:
	await frames(3)
	for i in 200:
		if main._looks_under_way == 0 and main._store_looks == 0 and not page()._store_busy:
			break
		await process_frame
	await frames(3)


func page() -> Node:
	return main.landing.launcher


func node(name: String) -> Node:
	return page()._body.find_child(name, true, false)


func press(name: String) -> void:
	node(name).pressed.emit()
	await settle()


func servers_page() -> void:
	page().show_page("home")
	page().show_page("servers")
	await settle()


func fresh(with_store: String = OLD) -> void:
	## A headset set up with the server and, typed, the store at its old port; storage is also on at the server's one address.
	for path in [SERVERS, SETTINGS, StoreNames.path(), StoreNames.last_good_path()]:
		DirAccess.remove_absolute(path)
	Rig.wipe(base)
	var settings := ConfigFile.new()
	settings.set_value("cloud", "folder", base + "/DIDSA-Cloud")
	settings.save(SETTINGS)
	net = StoreNet.new()
	one = store(ONE, "instance-1")
	one.key = "CAD"
	net.stores = {OLD: one, NEW: one}
	net.servers = {PI: {"key": "CAD", "services": {"store": "/store"}}}
	var list := ServerStore.new()
	list.add({"name": "Pi", "url": PI, "api_key": "CAD", "store_url": with_store, "store_key": "CAD" if with_store != "" else ""}, true)
	await start()


func write(path: String, text: String, project: String = "Gearbox") -> void:
	Rig.CloudFiles.write_bytes_atomic(main.cloud.mirror_path(project).path_join(path), text.to_utf8_buffer())


func with_project(files: Dictionary = {"A.didsa": "a v1", "B.didsa": "b v1"}) -> Project:
	## The project "Gearbox" on the store, opened and downloaded.
	for path in files:
		one.put_direct("Gearbox", path, files[path])
	await main.cloud.open_project("Gearbox")
	for path in files:
		await main.cloud.active.ensure_file(path)
	await main.cloud.sync_active() # (which saves what was downloaded, as the timer does)
	return main.cloud.active


func entry() -> Dictionary:
	var list := ServerStore.new()
	list.load_from_disk()
	return list.current()


func on_store(path: String, fake: FakeStore = one, project: String = "Gearbox") -> String:
	return fake.file_bytes(project, path).get_string_from_utf8() if fake.has_file(project, path) else ""


func tree_of(folder: String) -> Dictionary:
	## Every file under a folder with its hash: "nothing was moved, copied or renamed".
	var out := {}
	for path in Rig.CloudFiles.list_files(folder):
		out[path] = Rig.CloudFiles.hash_file(folder.path_join(path))
	return out


func _initialize() -> void:
	OS.set_environment("DIDSA_SERVERS_PATH", SERVERS)
	OS.set_environment("DIDSA_SETTINGS_PATH", SETTINGS)
	OS.set_environment("DIDSA_RECENT_PATH", "user://recent_move_test.cfg")
	OS.set_environment("DIDSA_CLOUD_STATE", base + "/state")
	OS.set_environment("DIDSA_SESSION_ALLOW_LOOPBACK", "")
	for part in [everything_held, stopped_between, not_the_same, old_address_silent, used_before, by_code, typed_and_back, removed, set_up_anew, another_server, open_file, found_silent, one_folder, damaged_table, meanwhile, never_out_of_sight, former_folders, never_moved]:
		await part.call()
	for path in [SERVERS, SETTINGS, StoreNames.path(), StoreNames.last_good_path()]:
		DirAccess.remove_absolute(path)
	Rig.wipe(base)
	quit()


func everything_held() -> void:
	await fresh()
	var p := await with_project({"A.didsa": "a v1", "B.didsa": "b v1", "C.didsa": "c v1", "D.didsa": "d v1"})
	p.chunk_threshold = 1000
	p.chunk_bytes = 400
	# a "mine" copy
	write("D.didsa", "d mine")
	one.put_direct("Gearbox", "D.didsa", "d theirs")
	await p.sync()
	await p.resolve({"D.didsa": Project.TAKE_THEIRS})
	# a clash, a half-finished large upload, a queued save, a change nothing has looked at
	write("C.didsa", "c mine")
	p.scan()
	one.put_direct("Gearbox", "C.didsa", "c theirs", "Phone")
	await p.sync()
	write("Big.step", "x".repeat(3000))
	p.scan()
	one.die_after(4) # health, the session, two chunks; then the connection goes
	var big: Dictionary = await p._upload_chunked("Big.step", 3000, Rig.CloudFiles.hash_file(p.abs_path("Big.step")))
	one.offline = false
	one._die_in = -1
	check("(a large upload is half finished)", not big["ok"] and p.state.uploads.has("Big.step") and one.chunks_received > 0)
	write("A.didsa", "a queued")
	p.scan()
	write("New.didsa", "dropped in by hand")
	p.state.save()

	await servers_page()
	check("the button is offered under Advanced, saying where to", node("StoreMove") != null and main.store_settings.offer() == NEW)
	var folder: String = main.cloud.mirror_path("Gearbox")
	var before := tree_of(base + "/DIDSA-Cloud")
	var states := DirAccess.get_directories_at(base + "/state")
	net.asked.clear()
	var received := one.chunks_received
	await press("StoreMove")
	check("moved: the headset connects to the server's address, in servers.cfg too", main.store_url == NEW and main.cloud.store_url == NEW and entry()["store_url"] == NEW and main.cloud.is_configured())
	check("...the folder, the sync state and the open project are the same ones", main.cloud.store_name == OLD and main.cloud.mirror_path("Gearbox") == folder and main.cloud.active == p and main.cloud.project("Gearbox") == p)
	check("...nothing was moved, copied, renamed or sent", tree_of(base + "/DIDSA-Cloud") == before and DirAccess.get_directories_at(base + "/state") == states and net.writes().is_empty())
	check("...the page says so, and the button is gone", node("StoreSaid") != null and "as they were" in node("StoreSaid").text and node("StoreMove") == null)
	check("...the \"mine\" copy, the clash and the upload are still there", p.kept_copies() == ["D.didsa"] and p.conflicts().size() == 1 and p.state.uploads.has("Big.step"))
	net.asked.clear()
	await main.cloud.sync_active(true)
	check("the clash is still asked about, and nothing is sent until it is settled", p.conflicts().size() == 1 and on_store("A.didsa") == "a v1")
	await p.resolve({"C.didsa": Project.KEEP_MINE})
	var report: Dictionary = await main.cloud.sync_active(true)
	check("then everything unsent goes (%s)" % str(report["sent"]), on_store("A.didsa") == "a queued" and on_store("New.didsa") == "dropped in by hand" and on_store("C.didsa") == "c mine" and on_store("Big.step").length() == 3000 and p.state.queue.is_empty())
	check("...once: one version each", one.version_of("Gearbox", "A.didsa") == 2 and one.version_of("Gearbox", "New.didsa") == 1 and one.version_of("Gearbox", "C.didsa") == 3 and one.version_of("Gearbox", "Big.step") == 1)
	check("...the large upload was carried on, not begun again", one.requests_matching("POST", "/uploads/sessions").size() == 1 and one.chunks_received - received < 8)
	check("...and nothing was asked at the old address any more", net.asked_at(OLD).is_empty() and not net.asked_at(NEW).is_empty())
	await stop()
	await start()
	check("after a restart: the same address, folder and project, and nothing waiting", main.store_url == NEW and main.cloud.mirror_path("Gearbox") == folder and main.cloud.known_projects() == ["Gearbox"] and main.cloud.waiting()["to_send"] == 0 and main.cloud.elsewhere.is_empty())
	await main.cloud.refresh_projects()
	check("...and another project of the store opens in the same place", main.cloud.mirror_path("Second").get_base_dir() == folder.get_base_dir())
	await stop()


func stopped_between() -> void:
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	await servers_page()
	var plan: Dictionary = await main.store_settings.plan_move()
	check("asking changes nothing", plan["ok"] and plan["question"] == "" and main.store_url == OLD and entry()["store_url"] == OLD and not main.store_settings.names.knows_address(NEW))
	# killed after the name was written, before the address
	main.store_settings.names.name_store(NEW, OLD, ONE)
	await stop()
	await start()
	check("stopped after the first write: still at the old address, with its unsent change", main.store_url == OLD and entry()["store_url"] == OLD and main.cloud.holds_unsent(OLD))
	await servers_page()
	await press("StoreMove")
	check("...and the button finishes it", main.store_url == NEW and main.cloud.store_name == OLD)
	await stop()
	# killed after both, before anything else
	await start()
	await main.cloud.open_project("Gearbox")
	check("stopped after the second write: at the new address, and the change is sent once", on_store("A.didsa") == "a unsent" and one.version_of("Gearbox", "A.didsa") == 2)
	await stop()
	# the address cannot be saved
	await fresh()
	await with_project()
	DirAccess.remove_absolute(SERVERS)
	DirAccess.make_dir_recursive_absolute(SERVERS)
	await servers_page()
	await press("StoreMove")
	check("a list of servers that cannot be written: nothing is changed", main.store_url == OLD and main.server_store.current()["store_url"] == OLD and "nothing was changed" in page()._store_said)
	DirAccess.remove_absolute(SERVERS)
	await stop()


func not_the_same() -> void:
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	for what in [["another store with a project of the same name", store(TWO, "instance-2"), "another one"], ["a copy of the store", store(ONE, "instance-2"), "is a copy"], ["an older store", store("", ""), "too old"]]:
		what[1].key = "CAD"
		what[1].put_direct("Gearbox", "A.didsa", "theirs")
		net.stores[NEW] = what[1]
		await servers_page()
		await press("StoreMove")
		check("%s at the server's address: nothing is changed, and it is said" % what[0], main.store_url == OLD and main.cloud.store_name == OLD and what[2] in node("StoreSaid").text and not main.store_settings.names.knows_address(NEW))
	net.down[NEW] = true
	await press("StoreMove")
	check("no answer there: nothing is changed", main.store_url == OLD and "did not answer" in node("StoreSaid").text)
	await main.cloud.sync_active(true)
	check("...and the change still goes to its own store", on_store("A.didsa") == "a unsent")
	await stop()
	# an older store in use: no button
	await fresh()
	await stop()
	one.store_id = ""
	for path in [StoreNames.path(), StoreNames.last_good_path()]:
		DirAccess.remove_absolute(path)
	await start()
	await servers_page()
	check("a store that cannot say which one it is: the button is not offered", node("StoreMove") == null)
	await stop()


func old_address_silent() -> void:
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	net.down[OLD] = true
	await servers_page()
	await press("StoreMove")
	check("the old address does not answer: it asks first, and has changed nothing", node("StoreQuestion") != null and "Is it the same one?" in node("StoreQuestionText").text and main.store_url == OLD)
	await press("StoreCancel")
	check("...Cancel changes nothing", main.store_url == OLD and node("StoreQuestion") == null and entry()["store_url"] == OLD)
	await press("StoreMove")
	await press("StoreYes")
	await main.cloud.sync_active(true)
	check("...Yes moves, and the unsent change goes", main.store_url == NEW and main.cloud.store_name == OLD and on_store("A.didsa") == "a unsent")
	await stop()


func used_before() -> void:
	## Both addresses used before, with unsent work under each.
	await fresh("")
	check("(set up by the one address first)", main.store_url == NEW and main.cloud.store_name == NEW)
	await with_project()
	write("B.didsa", "b from the new address")
	write("Lost.didsa", "of a project that is not listed", "Gone")
	main.cloud.project("Gone").scan()
	main.server_store.set_store(main.active_server_id, OLD, "CAD")
	await stop()
	await start()
	await with_project()
	write("A.didsa", "a from the old address")
	await servers_page()
	check("(then at the old port, under a name of its own)", main.store_url == OLD and main.cloud.store_name == OLD)
	check("unsent work under the other address is listed, the project the store does not have too", node("Elsewhere_" + NEW.validate_node_name()) != null and "B.didsa" in node("ElsewhereText").text and "Lost.didsa" in node("ElsewhereText").text)
	page().show_page("home")
	check("...and the home view says so", main.cloud.elsewhere_text().begins_with("2 unsent changes"))
	await servers_page()
	await press("StoreMove")
	check("moving looks there first, and says that they stay listed", node("StoreQuestion") != null and "listed on this page" in node("StoreQuestionText").text)
	await press("StoreYes")
	check("...then moves, and they are still listed", main.store_url == NEW and main.cloud.store_name == OLD and main.cloud.elsewhere_count() == 2)
	await press("ElsewhereSend")
	check("sending them asks when it is not proved", node("StoreQuestion") != null and node("StoreNo") == null)
	await press("StoreYes")
	await frames(5)
	check("...the project that was missing is made, with the unsent file in it", on_store("Lost.didsa", one, "Gone") == "of a project that is not listed")
	var p = main.cloud.project("Gearbox")
	check("...a file that is there already is asked about", on_store("B.didsa") == "b v1" and p.conflicts().size() == 1 and p.conflicts()[0]["path"] == "B.didsa")
	await p.resolve({"B.didsa": Project.KEEP_MINE})
	await p.sync()
	check("...and nothing is left behind", on_store("B.didsa") == "b from the new address" and on_store("A.didsa") == "a from the old address" and main.cloud.look_elsewhere().is_empty())
	await stop()


func scan_code(p_store: String, key: String = "CAD") -> void:
	page().show_page("scan")
	await frames(2)
	page()._pending = Payload.parse(Payload.build("Pi", PI, "CAD", p_store, key))
	page()._refresh_card()
	await page()._connect_pending()
	await settle()


func by_code() -> void:
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	await scan_code(NEW)
	check("pairing again with a code that names the new address: the same check, so the same folder and unsent change", main.store_url == NEW and main.cloud.store_name == OLD and main.cloud.holds_unsent(OLD) and page().page == "servers")
	await stop()
	# the new address is silent
	await fresh()
	await with_project()
	net.down[NEW] = true
	await scan_code(NEW)
	check("...a code whose storage does not answer does not replace the one there is", main.store_url == OLD and entry()["store_url"] == OLD and "goes on using" in page()._store_said)
	# only the address and key
	await scan_code("")
	check("...a code without a store keeps it", main.store_url == OLD)
	# the old address is silent: asked
	net.down = {OLD: true}
	await scan_code(NEW)
	check("...the old address silent: asked, and nothing saved yet", node("StoreQuestion") != null and main.store_url == OLD and entry()["store_url"] == OLD)
	await press("StoreNo")
	check("...No keeps the two apart: another folder, the old one kept", main.store_url == NEW and main.cloud.store_name == NEW and DirAccess.dir_exists_absolute(base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox"))
	await stop()
	# another store
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	main.cloud.deactivate()
	main._opened_native_path = ""
	var two := store(TWO, "instance-2")
	two.key = "CAD"
	two.put_direct("Gearbox", "A.didsa", "theirs")
	net.stores[NEW] = two
	await scan_code(NEW)
	await main.cloud.open_project("Gearbox")
	check("...another store: used, in a folder of its own, and is not sent the first one's changes", main.store_url == NEW and main.cloud.store_name == NEW and on_store("A.didsa", two) == "theirs")
	await servers_page()
	check("...which are listed", main.cloud.elsewhere_count() == 1 and "A.didsa" in node("ElsewhereText").text)
	await press("ElsewhereSend")
	check("...with no key left for their own storage, sending them here is asked, and says so", node("StoreQuestion") != null and "has no key for it any more" in node("StoreQuestionText").text and "another storage" in node("StoreQuestionText").text)
	await press("StoreCancel")
	main.server_store.add({"name": "The old one", "url": "http://192.168.1.5:8001", "api_key": "x", "store_url": OLD, "store_key": "CAD"}, true)
	await press("ElsewhereSend")
	check("...and with one, not sent there while their own storage answers", main.cloud.elsewhere_count() == 1 and node("StoreQuestion") == null and "Use that address to send them" in node("StoreSaid").text and on_store("A.didsa", two) == "theirs")
	await stop()


func type_store(url: String, key: String) -> void:
	await servers_page()
	if node("StoreForm") == null:
		if node("Store_" + str(main.active_server_id)) == null:
			await press("Advanced_" + str(main.active_server_id))
		await press("Store_" + str(main.active_server_id))
	page()._store_form = {"store_url": url, "store_key": key}
	await press("StoreSave")


func typed_and_back() -> void:
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	await type_store(NEW, "")
	check("typing the new address by hand: the same check, the same folder", main.store_url == NEW and main.cloud.store_name == OLD and main.store_key == "CAD" and entry()["store_key"] == "")
	await type_store(OLD, "CAD")
	check("typing the old one again goes back, to the same folder", main.store_url == OLD and main.cloud.store_name == OLD)
	await main.cloud.sync_active(true)
	check("...and the change is sent once", on_store("A.didsa") == "a unsent" and one.version_of("Gearbox", "A.didsa") == 2)
	net.down[NEW] = true
	await type_store(NEW, "")
	check("typing one that is known, and silent just now: its own folder still", main.store_url == NEW and main.cloud.store_name == OLD)
	await type_store("http://192.168.1.9:8200", "CAD")
	check("typing one that never answered is saved, as before, and says what it means", main.store_url == "http://192.168.1.9:8200" and main.cloud.store_name == main.store_url and "listed on the Servers page" in page()._store_said)
	await stop()


func removed() -> void:
	await fresh()
	var p := await with_project()
	write("A.didsa", "a unsent")
	await type_store(OLD, "CAD")
	await press("Store_" + str(main.active_server_id)) if node("StoreForm") == null else null
	await press("StoreClear")
	check("Remove store: the server's own storage takes its place, as the same store, with the project open", main.store_url == NEW and main.cloud.store_name == OLD and main.cloud.active == p and entry()["store_url"] == NEW and entry()["store_key"] == "")
	await main.cloud.sync_active(true)
	check("...and the unsent change goes", on_store("A.didsa") == "a unsent")
	await stop()
	# the store is taken away by hand in servers.cfg: found again, but the old address has no key any more
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	main.server_store.set_store(main.active_server_id, "", "")
	await stop()
	await start()
	await servers_page()
	check("a found storage with the ID of a known one is not used until the user has said which it is", main.store_url == "" and node("StoreQuestion") != null and node("StoreCancel") == null and "answer the question" in main.extras_line(main.server_entries()[0]))
	await press("StoreYes")
	check("...Yes: the same folder and unsent change", main.store_url == NEW and main.cloud.store_name == OLD and main.cloud.holds_unsent(OLD) and entry()["store_url"] == NEW and node("StoreQuestion") == null)
	await stop()


func set_up_anew() -> void:
	## Another store answers at the address in use.
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	await stop()
	var two := store(TWO, "instance-2")
	two.key = "CAD"
	two.put_direct("Gearbox", "A.didsa", "another file, also version 1")
	net.stores = {OLD: two, NEW: two}
	await start()
	await servers_page()
	check("a store set up anew at the address in use is noticed, and the move is not offered", node("StoreAnother") != null and node("StoreMove") == null and main.cloud.store_name == OLD)
	await press("StoreCheck")
	check("Check this storage: it gets a folder of its own, and what was unsent is listed", main.store_url == OLD and main.cloud.store_name == OLD + "#" + TWO and main.cloud.mirror_path("Gearbox") != base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox" and node("StoreAnother") == null and main.cloud.elsewhere_count() == 1)
	await main.cloud.open_project("Gearbox")
	check("...its file is not taken for the one the change was based on", on_store("A.didsa", two) == "another file, also version 1")
	await servers_page()
	await press("ElsewhereSend")
	await press("StoreYes")
	check("sent there when the user says so: the file is asked about, not replaced", two.version_of("Gearbox", "A.didsa") == 1 and main.cloud.project("Gearbox").conflicts().size() == 1)
	await stop()
	await start()
	check("...after a restart too", main.cloud.store_name == OLD + "#" + TWO and main.cloud.waiting()["clash"] == 1)
	await servers_page()
	await press("StoreMove")
	check("and it can move to the one address under its own name", main.store_url == NEW and main.cloud.store_name == OLD + "#" + TWO)
	await stop()


func another_server() -> void:
	## The same server at another address (its IP changed), and the old entry forgotten.
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	main.cloud.deactivate()
	var moved := "http://192.168.1.77:8000"
	net.stores = {moved + "/store": one}
	net.servers = {moved: {"key": "CAD", "services": {"store": "/store"}}}
	page().show_page("scan")
	page()._pending = Payload.parse(Payload.build("Pi again", moved, "CAD"))
	page()._refresh_card()
	await page()._connect_pending()
	await settle()
	check("the same storage behind another server address: asked, since the old one cannot be", main.backend_url == moved and main.store_url == "" and node("StoreQuestion") != null)
	await press("StoreYes")
	await main.cloud.open_project("Gearbox")
	check("...Yes: the same folder, and the change goes", main.cloud.store_name == OLD and on_store("A.didsa") == "a unsent")
	await stop()
	# a server that is forgotten leaves nothing out of sight
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	main.forget_server(main.active_server_id)
	await servers_page()
	check("a server that is forgotten: its unsent change is still listed", main.cloud.elsewhere_count() == 1 and node("ElsewhereText") != null and node("ElsewhereSend") == null)
	await stop()


func open_file() -> void:
	## A file of a server project is open in the session.
	await fresh()
	var p := await with_project()
	main._opened_native_path = p.abs_path("A.didsa")
	await servers_page()
	await press("StoreMove")
	check("a file of the project is open: moving to the same store leaves it as it is", main.store_url == NEW and main.cloud.active == p and main.cloud.project_for_path(main._opened_native_path) == p)
	var two := store(TWO, "instance-2")
	two.key = "CAD"
	net.stores["http://192.168.1.9:8200"] = two
	await type_store("http://192.168.1.9:8200", "CAD")
	check("...going to another store asks to close it first", main.store_url == NEW and main.cloud.active == p and "is open" in page()._store_said)
	main._opened_native_path = ""
	await type_store("http://192.168.1.9:8200", "CAD")
	check("...and then goes", main.store_url == "http://192.168.1.9:8200" and main.cloud.active == null)
	await stop()


func never_moved() -> void:
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	await main.cloud.sync_active()
	check("a headset that never moves: address, folder and sync as before", main.store_url == OLD and entry()["store_url"] == OLD and main.cloud.mirror_path("Gearbox") == base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox" and on_store("A.didsa") == "a unsent")
	check("...the server's address was not asked for storage, and no key went there", net.asked_at(NEW).is_empty())
	await stop()


func found_silent() -> void:
	## The server is up before its store: whether it is one this headset knows cannot be told yet.
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	main.server_store.set_store(main.active_server_id, "", "")
	await stop()
	net.down[NEW] = true
	net.down[OLD] = true
	await start()
	await servers_page()
	check("a storage the server offers that does not answer is not used by a headset that knows another", main.store_url == "" and entry()["store_url"] == "" and "does not answer yet" in main.extras_line(main.server_entries()[0]))
	check("...and what is unsent is counted on the first screen, with no storage in use", main.cloud.elsewhere_text().begins_with("1 unsent change"))
	net.down.erase(NEW)
	page().show_page("home")
	await servers_page()
	check("...looked at again when the page is opened: now it asks", main.store_url == "" and node("StoreQuestion") != null)
	await press("StoreYes")
	check("...Yes: the same folder and unsent change", main.store_url == NEW and main.cloud.store_name == OLD and main.cloud.holds_unsent(OLD))
	await stop()
	# by itself, after a while
	await fresh()
	await with_project()
	main.server_store.set_store(main.active_server_id, "", "")
	await stop()
	net.down[NEW] = true
	retry = [0.5, 0.05]
	await start()
	retry = []
	check("(silent at the start)", main.store_settings.found_silent and main.store_url == "")
	net.down.erase(NEW)
	for i in 200:
		if not (main.store_settings.found_question as Dictionary).is_empty() or main.store_url != "":
			break
		await create_timer(0.01).timeout
	check("...and looked at again by itself", main.store_url != "" or not (main.store_settings.found_question as Dictionary).is_empty())
	await stop()
	# the app is started with no server at all
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	main.forget_server(main.active_server_id)
	await stop()
	await start()
	check("a start with no server: what is unsent is counted", main.cloud.elsewhere_text().begins_with("1 unsent change"))
	await stop()


func one_folder() -> void:
	## Addresses that differ only in what a folder's name leaves out.
	const PLAIN := "http://192.168.1.5:8200"
	const OTHER := "http://192.168.1.5:8200/other"
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	var two := store(TWO, "instance-2")
	two.key = "CAD"
	two.put_direct("Gearbox", "Z.didsa", "theirs")
	net.stores[OTHER] = two
	await type_store(OTHER, "CAD")
	check("another store whose address would give the same folder gets one of its own", main.store_url == OTHER and main.cloud.mirror_path("Gearbox").get_base_dir() != base + "/DIDSA-Cloud/192.168.1.5_8200")
	await main.cloud.open_project("Gearbox")
	check("...so nothing of the first store goes to it", not two.has_file("Gearbox", "A.didsa") and not two.has_file("Gearbox", "B.didsa"))
	check("...and the first one's unsent change is listed", main.cloud.look_elsewhere().size() == 1 and main.cloud.elsewhere_count() == 1)
	net.down[PLAIN + "/third"] = true
	await type_store(PLAIN + "/third", "CAD")
	check("one that does not answer, too", main.store_url == PLAIN + "/third" and not main.cloud.mirror_path("Gearbox").begins_with(base + "/DIDSA-Cloud/192.168.1.5_8200/"))
	await stop()
	# the other saved server is given the store in use
	await fresh("")
	var p := await with_project()
	main._opened_native_path = p.abs_path("A.didsa")
	write("A.didsa", "a unsent")
	var other: Dictionary = main.server_store.add({"name": "Second", "url": "http://192.168.1.5:8001", "api_key": "x", "store_url": OLD, "store_key": "CAD"}, false)
	var plan: Dictionary = await main.store_settings.plan_store(str(other["id"]), NEW, "CAD")
	await plan["apply"].call(true)
	check("the store in use, typed for another saved server: what is open here stays as it is", main.server_store.find(str(other["id"]))["store_url"] == NEW and main.store_settings.names.name_of(NEW) == NEW and main.cloud.store_name == NEW and main.cloud.active == p)
	main._opened_native_path = ""
	await stop()
	# a store set up anew while the app runs, and the list of servers cannot be written
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	net.stores = {OLD: two, NEW: two}
	await servers_page()
	await press("StoreMove")
	check("another store found by the button itself: Check this storage is there to press", main.store_url == OLD and node("StoreCheck") != null)
	DirAccess.remove_absolute(SERVERS)
	DirAccess.make_dir_recursive_absolute(SERVERS)
	await press("StoreCheck")
	check("...and works when the list of servers cannot be saved", main.cloud.store_name == OLD + "#" + TWO and node("StoreAnother") == null and main.cloud.elsewhere_count() == 1)
	DirAccess.remove_absolute(SERVERS)
	await stop()


func damaged_table() -> void:
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	await servers_page()
	await press("StoreMove")
	await stop()
	FileAccess.open(StoreNames.path(), FileAccess.WRITE).close() # the battery died just after it was written: nothing is in it
	await start()
	await servers_page()
	check("a damaged table: it is said, and what is unsent is listed", main.store_url == NEW and node("StoreAnother") != null and "damaged" in node("StoreAnother").text and main.cloud.elsewhere_count() == 1 and node("StoreMove") == null)
	check("...nothing is written over it until it is settled", FileAccess.get_file_as_string(StoreNames.path()) == "")
	await press("StoreCheck")
	check("...Check this storage asks, since the old address has no key here any more", node("StoreQuestion") != null and OLD in node("StoreQuestionText").text)
	await press("StoreYes")
	check("...Yes: the same folder and unsent change again", main.cloud.store_name == OLD and main.cloud.holds_unsent(OLD) and node("StoreAnother") == null and main.cloud.elsewhere_count() == 0)
	await stop()
	await start()
	check("...after a restart too", main.cloud.store_name == OLD and not main.store_settings.names.lost_any())
	# another server, whose store the last good copy does not know either
	main.server_store.add({"name": "Second", "url": "http://192.168.1.6:8000", "api_key": "CAD", "store_url": "http://192.168.1.6:8000/store", "store_key": ""}, false)
	await stop()
	FileAccess.open(StoreNames.path(), FileAccess.WRITE).close()
	await start()
	await servers_page()
	check("one the last good copy knows all of is put right by itself", main.cloud.store_name == OLD and node("StoreAnother") == null and FileAccess.get_file_as_string(StoreNames.path()) != "")
	check("...and another server's store it does not know is still in doubt, after a restart too", main.store_settings.names.lost_any())
	await stop()
	await start()
	net.stores["http://192.168.1.6:8000/store"] = store(TWO, "instance-2")
	net.stores["http://192.168.1.6:8000/store"].key = "CAD"
	net.servers["http://192.168.1.6:8000"] = {"key": "CAD", "services": {"store": "/store"}}
	main.switch_server(str(main.server_store.servers[1]["id"]))
	await settle()
	await servers_page()
	check("...so it is asked about when it is used", main.store_settings.names.lost_any() and node("StoreAnother") != null)
	await press("StoreCheck")
	check("...and then every store is known again", not main.store_settings.names.lost_any() and node("StoreAnother") == null)
	await stop()


func meanwhile() -> void:
	## Things that change while something is under way.
	# a hand-over, and the server is changed and changed back during it
	await fresh("")
	await with_project()
	write("A.didsa", "a unsent")
	main.cloud.deactivate()
	var two := store(TWO, "instance-2")
	two.key = "CAD"
	two.put_direct("Gearbox", "A.didsa", "theirs")
	var other_url := "http://192.168.1.9:8200"
	net.stores[other_url] = two
	main.store_settings.names.name_store(other_url, other_url, TWO)
	main.set_server_store(main.active_server_id, other_url, "CAD")
	await main.cloud.open_project("Gearbox") # the store in use has the project, A.didsa at version 1
	await main.cloud.active.ensure_file("A.didsa")
	await main.cloud.sync_active()
	net.slow = 3
	for change in ["the server", "the folder of local copies"]:
		var ended := []
		(func() -> void: ended.append(await main.cloud.hand_over(NEW, false))).call()
		for i in 200: # until the project in use is syncing for it
			if main.cloud.project("Gearbox").syncing:
				break
			await process_frame
		if change == "the server":
			main.cloud.configure("http://192.168.1.77:8200", "CAD")
			main.cloud.configure(other_url, "CAD")
			check("back at a store while its project still syncs: the same project goes on", main.cloud.project("Gearbox").syncing)
			main.cloud._projects.clear() # and as if it had not been taken back
			main.cloud._left.clear()
			main.cloud.project("Gearbox")
		else:
			main.cloud.root_changed()
		for i in 500:
			if not ended.is_empty():
				break
			await process_frame
		check("%s changed and changed back during a hand-over: nothing is handed over" % change, ended.size() == 1 and ended[0]["handed"] == 0 and "changed meanwhile" in str(ended[0]["stayed"]) and main.cloud.elsewhere_count() == 1)
		await main.cloud.project("Gearbox").sync()
		check("...and the store's file is as it was", two.version_of("Gearbox", "A.didsa") == 1 and on_store("A.didsa", two) == "theirs")
	net.slow = 0
	await main.cloud.hand_over(NEW, false)
	check("...done again, it is asked about", main.cloud.project("Gearbox").conflicts().size() == 1 and two.version_of("Gearbox", "A.didsa") == 1)
	await stop()
	# a pairing code, and Back is pressed while the stores are asked
	await fresh()
	page().show_page("scan")
	await frames(2)
	page()._pending = Payload.parse(Payload.build("Wrong", "http://192.168.1.50:8000", "K", "http://192.168.1.50:8200", "K"))
	page()._refresh_card()
	net.servers["http://192.168.1.50:8000"] = {"key": "K", "services": {}}
	net.slow = 20
	page()._connect_pending()
	for i in 200:
		if page()._store_busy:
			break
		await process_frame
	page().show_page("home")
	net.slow = 0
	await settle()
	for i in 60:
		await process_frame
	check("Back while the storage of a pairing code is asked: nothing is saved", main.backend_url == PI and main.server_store.servers.size() == 1 and page().page == "home")
	# Cancel, and the camera reads the same code again at once
	page().show_page("scan")
	var again := func() -> Dictionary: return Payload.parse(Payload.build("Wrong", "http://192.168.1.50:8000", "K", "http://192.168.1.50:8200", "K"))
	page()._pending = again.call()
	page()._refresh_card()
	net.slow = 20
	page()._connect_pending()
	for i in 200:
		if page()._store_busy:
			break
		await process_frame
	page()._cancel_pending()
	page()._pending = again.call()
	net.slow = 0
	for i in 80:
		await process_frame
	await settle()
	check("Cancel while the storage is asked, with the code still in view: nothing is saved", main.backend_url == PI and main.server_store.servers.size() == 1 and page().page == "scan")
	page()._pending = {}
	# Connect while another change is under way
	page()._store_busy = true
	page().show_page("scan")
	page()._pending = Payload.parse(Payload.build("Pi", PI, "CAD"))
	page()._refresh_card()
	await page()._connect_pending()
	var connect: Button = page()._scan_card.find_child("CardConnect", true, false)
	check("Connect while another change of storage is under way: it is said, and can be pressed again", connect != null and not connect.disabled and "Still busy" in (page()._scan_card.find_child("CardResult", true, false) as Label).text)
	page()._store_busy = false
	await stop()


func never_out_of_sight() -> void:
	# an address in other letter case, for a store too old to say which it is
	await fresh("http://Pi.local:8200")
	await stop()
	one.store_id = ""
	net.stores = {"http://Pi.local:8200": one, "http://pi.local:8200": one}
	for path in [StoreNames.path(), StoreNames.last_good_path()]:
		DirAccess.remove_absolute(path)
	await start()
	await with_project()
	write("A.didsa", "a unsent")
	main.cloud.project("Gearbox").scan()
	main.cloud.project("Gearbox").state.save()
	var folder: String = main.cloud.mirror_path("Gearbox")
	main.cloud.deactivate()
	main.set_server_store(main.active_server_id, "http://pi.local:8200", "CAD")
	await settle()
	check("the same address in other letters: the same projects, folder and unsent change", main.cloud.known_projects() == ["Gearbox"] and main.cloud.mirror_path("Gearbox") == folder and main.cloud.waiting()["to_send"] == 1)
	await stop()
	# the folder of local copies is changed
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	main.cloud.deactivate()
	main.server_store.set_store(main.active_server_id, "", "")
	main.forget_server(main.active_server_id)
	main.set_cloud_folder(base + "/Another")
	await servers_page()
	check("unsent work for another storage is still found when the folder of local copies is changed", main.cloud.elsewhere_count() == 1 and "in " + base + "/DIDSA-Cloud" in node("ElsewhereText").text)
	DirAccess.rename_absolute(base + "/DIDSA-Cloud", base + "/taken away")
	var state := Rig.CloudState.open(CloudPaths.state_dir(OLD, "Gearbox", base + "/state"))
	state.queue["A.didsa"] = {"base": 1, "queued_at_ms": 1, "sha": "x", "clash": null, "reconciled": null}
	state.save()
	main.cloud.look_elsewhere()
	check("...and still counted when that folder cannot be read", main.cloud.elsewhere_count() == 1)
	await stop()
	# the app is installed again: folders, and no record of them
	await fresh()
	write("Lost.didsa", "never sent", "Rocket")
	await servers_page()
	check("a folder of the storage in use that neither it nor this headset knows is listed", main.cloud.elsewhere.size() == 1 and "Rocket" in node("ElsewhereText").text)
	await press("ElsewhereSend")
	await press("StoreYes")
	check("...and can be sent: the project is made", on_store("Lost.didsa", one, "Rocket") == "never sent" and main.cloud.elsewhere.is_empty())
	await stop()
	# a store from secrets.cfg
	await fresh()
	await with_project()
	write("A.didsa", "a unsent")
	main.cloud.deactivate()
	main._secrets_server = {"id": "secrets", "name": "From secrets.cfg", "url": PI, "api_key": "CAD", "store_url": OLD, "store_key": "CAD", "readonly": true}
	main.switch_server("secrets")
	await settle()
	one.store_id = TWO
	one.restart_store()
	main.find_extras()
	await settle()
	await servers_page()
	await press("StoreCheck")
	check("Check this storage works for a server from secrets.cfg", main.cloud.store_name == OLD + "#" + TWO and node("StoreAnother") == null and main.cloud.elsewhere_count() == 1)
	await stop()
	# the store has a key of its own, on another machine
	await fresh("https://store.example.com")
	net.stores = {"https://store.example.com": one, NEW: one}
	net.servers = {PI: {"key": "PIKEY", "services": {"store": "/store"}}}
	one.key = "STOREKEY"
	main.server_store.servers[0]["api_key"] = "PIKEY"
	main.server_store.set_store(main.active_server_id, "https://store.example.com", "STOREKEY")
	await stop()
	await start()
	await servers_page()
	net.asked.clear()
	await press("StoreMove")
	check("the key of a store on another machine is not sent to the server to find out", main.store_url == "https://store.example.com" and "refused the key" in node("StoreSaid").text and not net.asked.any(func(a) -> bool: return "STOREKEY" in str(a) and NEW in str(a)))
	await stop()


func former_folders() -> void:
	## The folder of local copies is changed while the store is in use, and the project opened over the new one; then another store is used.
	var other_url := "http://192.168.1.9:8200"
	await fresh()
	var p := await with_project({"A.didsa": "a v1", "B.didsa": "b v1", "C.didsa": "c v1"})
	write("A.didsa", "a unsent")
	net.slow = 5
	main.cloud.sync_active()
	await frames(2)
	check("the folder of local copies is not changed while a project is syncing", not main.set_cloud_folder(base + "/Another") and main.cloud.active == p and "syncing" in main.status_text)
	net.slow = 0
	await wait_until(func() -> bool: return not p.syncing)
	write("A.didsa", "a unsent too")
	check("...and is, after it", main.set_cloud_folder(base + "/Another"))
	await main.cloud.open_project("Gearbox")
	check("a change made by hand in the first folder is counted there, and named", main.cloud.waiting()["to_send"] == 1 and on_store("A.didsa") == "a unsent" and "A.didsa" in str(main.cloud.active.summary()["other_folders"]) and Project.other_folder_text(base + "/DIDSA-Cloud/h/p", ["A.didsa"]).ends_with(" to " + base + "/DIDSA-Cloud"))
	check("...and unsent work is known to be there, when another address is asked about", main.cloud.holds_unsent(OLD))
	main.set_cloud_folder(base + "/DIDSA-Cloud")
	await main.cloud.open_project("Gearbox")
	check("...and sent once, when the folder is used again", on_store("A.didsa") == "a unsent too" and one.version_of("Gearbox", "A.didsa") == 3 and main.cloud.waiting()["to_send"] == 0)
	main.set_cloud_folder(base + "/Another")
	await main.cloud.open_project("Gearbox")
	await main.cloud.active.ensure_file("A.didsa")
	check("one record, whatever the folder", p.state.dir == main.cloud.active.state.dir and FileAccess.file_exists(base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox/A.didsa"))
	one.put_direct("Gearbox", "B.didsa", "b v2", "Phone")
	await main.cloud.active.sync()
	await main.cloud.active.ensure_file("B.didsa")
	await main.cloud.active.sync() # the record says B is at version 2; the first folder still has version 1
	write("A.didsa", "a third")
	Rig.CloudFiles.write_bytes_atomic(base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox/Notes.txt", "dropped in".to_utf8_buffer())
	var two := store(TWO, "instance-2")
	two.key = "CAD"
	net.stores[other_url] = two
	main.cloud.deactivate()
	main.set_server_store(main.active_server_id, other_url, "CAD")
	await settle()
	main.set_cloud_folder(base + "/DIDSA-Cloud") # back to the first folder
	await servers_page()
	var by_folder := {}
	for e in main.cloud.elsewhere:
		by_folder[e["mirror"]] = e["files"]
	check("another store, and the folder changed back: what is unsent is listed for each folder it is in, and no older copy is taken for a change",
		by_folder == {base + "/Another/192.168.1.5_8200/Gearbox": ["A.didsa"], base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox": ["Notes.txt"]} and main.cloud.elsewhere.all(func(e: Dictionary) -> bool: return e["recorded"]))
	await main.cloud.hand_over(OLD, false)
	check("sending them sends what was listed, and nothing else", on_store("A.didsa", two) == "a third" and on_store("Notes.txt", two) == "dropped in" and not two.has_file("Gearbox", "B.didsa") and not two.has_file("Gearbox", "C.didsa") and main.cloud.elsewhere.is_empty())
	await stop()
	# the first of the review's two: an old copy in the folder gone back to must not end the waiting save
	await fresh()
	await with_project({"F.didsa": "f v1"})
	main.set_cloud_folder(base + "/Another")
	await main.cloud.open_project("Gearbox")
	await main.cloud.active.ensure_file("F.didsa")
	await main.cloud.active.sync()
	net.down[OLD] = true
	write("F.didsa", "f saved offline")
	await main.cloud.active.sync()
	main.set_cloud_folder(base + "/DIDSA-Cloud")
	net.down.erase(OLD)
	await main.cloud.open_project("Gearbox")
	check("a save made in another folder, and back in one with an older copy: it still waits, and the older copy stays as it is", main.cloud.waiting()["to_send"] == 1 and FileAccess.get_file_as_string(main.cloud.mirror_path("Gearbox") + "/F.didsa") == "f v1" and one.version_of("Gearbox", "F.didsa") == 1)
	main.set_cloud_folder(base + "/Another")
	await main.cloud.open_project("Gearbox")
	check("...and is sent, once", on_store("F.didsa") == "f saved offline" and one.version_of("Gearbox", "F.didsa") == 2)
	# ...the second: old files there must not replace the newest version
	one.put_direct("Gearbox", "F.didsa", "f v3", "Phone")
	await main.cloud.open_project("Gearbox")
	await main.cloud.active.ensure_file("F.didsa")
	await main.cloud.active.sync()
	main.set_cloud_folder(base + "/DIDSA-Cloud")
	await main.cloud.open_project("Gearbox")
	await main.cloud.sync_active(true)
	check("an old copy in a folder gone back to is not sent over the newest version, but refreshed", one.version_of("Gearbox", "F.didsa") == 3 and on_store("F.didsa") == "f v3" and FileAccess.get_file_as_string(main.cloud.mirror_path("Gearbox") + "/F.didsa") == "f v3" and main.cloud.waiting()["to_send"] == 0)
	# one that was changed in it meanwhile is asked about
	main.set_cloud_folder(base + "/Another")
	await main.cloud.open_project("Gearbox")
	one.put_direct("Gearbox", "F.didsa", "f v4", "Phone")
	await main.cloud.active.sync()
	Rig.CloudFiles.write_bytes_atomic(base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox/F.didsa", "f by hand on v3".to_utf8_buffer())
	main.set_cloud_folder(base + "/DIDSA-Cloud")
	await main.cloud.open_project("Gearbox")
	check("...and a change made there on an older version is a clash", main.cloud.active.conflicts().size() == 1 and on_store("F.didsa") == "f v4")
	await main.cloud.active.resolve({"F.didsa": Project.TAKE_THEIRS})
	await main.cloud.active.sync()
	# the store goes away while the old copies are being refreshed
	main.set_cloud_folder(base + "/Another")
	await main.cloud.open_project("Gearbox")
	for path in ["H.didsa", "I.didsa"]:
		one.put_direct("Gearbox", path, "v1", "Phone")
	await main.cloud.active.sync()
	for path in ["H.didsa", "I.didsa"]:
		await main.cloud.active.ensure_file(path)
	main.set_cloud_folder(base + "/DIDSA-Cloud")
	await main.cloud.open_project("Gearbox")
	for path in ["H.didsa", "I.didsa"]:
		one.put_direct("Gearbox", path, "v2", "Phone")
	await main.cloud.active.sync()
	main.set_cloud_folder(base + "/Another")
	one.fail_next("/files/", 503)
	await main.cloud.open_project("Gearbox")
	await main.cloud.active.sync()
	await main.cloud.active.sync()
	check("old copies that could not be refreshed at once are refreshed at the next sync", ["H.didsa", "I.didsa"].all(func(path: String) -> bool: return FileAccess.get_file_as_string(main.cloud.mirror_path("Gearbox") + "/" + path) == "v2") and main.cloud.active.state.cursor != "" and one.version_of("Gearbox", "H.didsa") == 2)
	# changed in both
	Rig.CloudFiles.write_bytes_atomic(base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox/Notes.txt", "in the first".to_utf8_buffer())
	write("Notes.txt", "in the other")
	await main.cloud.active.sync()
	main.set_cloud_folder(base + "/DIDSA-Cloud")
	await main.cloud.open_project("Gearbox")
	check("changed in both folders: the second is asked about, and nothing is replaced", on_store("Notes.txt") == "in the other" and main.cloud.active.conflicts().size() == 1 and FileAccess.get_file_as_string(main.cloud.mirror_path("Gearbox") + "/Notes.txt") == "in the first" and FileAccess.get_file_as_string(base + "/Another/192.168.1.5_8200/Gearbox/Notes.txt") == "in the other")
	await stop()
	# the user moves the files to the new folder by hand
	await fresh()
	p = await with_project({"A.didsa": "a v1", "B.didsa": "b v1"})
	net.down[OLD] = true
	write("A.didsa", "a unsent")
	p.scan()
	main.set_cloud_folder(base + "/Another")
	check("the store away and the folder changed: it is still known that a save waits", str(main.cloud.project("Gearbox").summary()["symbol"]) == "to_send" and main.cloud.project("Gearbox").state.cursor == "")
	DirAccess.make_dir_recursive_absolute(base + "/Another")
	DirAccess.rename_absolute(base + "/DIDSA-Cloud/192.168.1.5_8200", base + "/Another/192.168.1.5_8200")
	one.put_direct("Gearbox", "B.didsa", "b v2", "Phone")
	net.down.erase(OLD)
	await main.cloud.open_project("Gearbox")
	await main.cloud.active.sync()
	check("files moved to the new folder by hand: the unsent one is sent as the change it is, and none is taken for new", on_store("A.didsa") == "a unsent" and one.version_of("Gearbox", "A.didsa") == 2 and main.cloud.active.conflicts().is_empty() and main.cloud.waiting()["to_send"] == 0)
	check("...and an old copy is refreshed", on_store("B.didsa") == "b v2" and FileAccess.get_file_as_string(main.cloud.mirror_path("Gearbox") + "/B.didsa") == "b v2")
	# ...an old copy put there later is refreshed too, though the feed is past its change; one kept local only stays so
	one.put_direct("Gearbox", "B.didsa", "b v3", "Phone")
	await main.cloud.active.sync()
	write("Private.txt", "private")
	main.cloud.active.scan()
	main.cloud.active.keep_local_only("Private.txt")
	main.set_cloud_folder(base + "/Third")
	await main.cloud.open_project("Gearbox")
	one.put_direct("Gearbox", "B.didsa", "b v4", "Phone")
	await main.cloud.active.sync()
	write("B.didsa", "b v3")
	write("Private.txt", "private")
	await main.cloud.active.sync()
	await main.cloud.active.sync()
	check("an old copy put in the new folder later is refreshed, and does not replace the newest", on_store("B.didsa") == "b v4" and FileAccess.get_file_as_string(main.cloud.mirror_path("Gearbox") + "/B.didsa") == "b v4" and main.cloud.active.conflicts().is_empty() and main.cloud.active.state.cursor != "")
	# ...and one of a file that was deleted meanwhile does not bring it back
	one.put_direct("Gearbox", "D.didsa", "d v1", "Phone")
	await main.cloud.active.sync()
	await main.cloud.active.ensure_file("D.didsa")
	await main.cloud.active.sync()
	main.set_cloud_folder(base + "/Fourth")
	await main.cloud.open_project("Gearbox")
	one.delete_direct("Gearbox", "D.didsa", "Phone")
	await main.cloud.active.sync()
	write("D.didsa", "d v1")
	await main.cloud.active.sync()
	await main.cloud.active.sync()
	check("an old copy of a file deleted meanwhile does not bring it back", not one.has_file("Gearbox", "D.didsa"))
	main.set_cloud_folder(base + "/Third")
	await main.cloud.open_project("Gearbox")
	check("a file kept local only and moved by hand is still not sent", not one.has_file("Gearbox", "Private.txt") and main.cloud.active.file_state("Private.txt") == "local_only")
	# moved and changed before it is looked at: asked about; the count of the folder it left can be ended, and what is still there is found again
	net.down[OLD] = true
	write("A.didsa", "a in the third")
	main.cloud.active.scan()
	main.set_cloud_folder(base + "/Another")
	p = main.cloud.project("Gearbox")
	var third := base + "/Third/192.168.1.5_8200/Gearbox"
	check("what waits in the folder that was left is counted", p.summary()["other_folders"].has(third))
	p.stop_counting(third)
	check("...until the user says it need not be", main.cloud.waiting()["to_send"] == 0 and main.cloud.holds_unsent(OLD))
	p.state.save()
	main.cloud._projects.clear()
	check("...also at the next start", main.cloud.waiting()["to_send"] == 0)
	one.put_direct("Gearbox", "A.didsa", "a newer", "Phone")
	main.set_cloud_folder(base + "/Third")
	main.cloud.project("Gearbox").scan()
	check("...and is found again when the folder is used", main.cloud.waiting()["to_send"] >= 1 and main.cloud.project("Gearbox").state.queue.has("A.didsa"))
	net.down.erase(OLD)
	await main.cloud.open_project("Gearbox")
	await main.cloud.active.sync()
	check("...with the version it was based on: a newer one on the store is a clash, not replaced", on_store("A.didsa") == "a newer" and main.cloud.active.file_state("A.didsa") == "clash")
	await stop()
	# a copy kept after Take theirs, with another clash not settled yet
	await fresh()
	p = await with_project({"A.didsa": "a v1", "B.didsa": "b v1"})
	for path in ["A.didsa", "B.didsa"]:
		write(path, "mine")
		one.put_direct("Gearbox", path, "theirs", "Phone")
	await p.sync()
	await p.resolve({"A.didsa": Project.TAKE_THEIRS})
	main.set_cloud_folder(base + "/Another")
	await main.cloud.open_project("Gearbox")
	for i in 3:
		await main.cloud.active.sync()
	check("a copy kept after Take theirs is kept while a clash waits in another folder", main.cloud.active.kept_copies() == ["A.didsa"] and main.cloud.active.state.get_mine("A.didsa").get_string_from_utf8() == "mine")
	await stop()
	# the first run after an update has no access to Documents
	await fresh()
	p = await with_project()
	write("A.didsa", "a unsent")
	p.scan()
	p.state.mirror = "" # as main wrote it
	p.state.save()
	main.cloud._projects.clear()
	main.cloud.active = null
	main.cloud.on_android = func() -> bool: return true
	main.cloud.all_files_granted = func() -> bool: return false
	check("an old record, without access to its folder: it stays that folder's", main.cloud.waiting()["to_send"] == 1 and main.cloud.root_info()["fallback"] and (main.cloud.project("Gearbox").summary()["other_folders"] as Dictionary).keys() == [base + "/DIDSA-Cloud/192.168.1.5_8200/Gearbox"])
	main.cloud._projects.clear()
	main.cloud.all_files_granted = func() -> bool: return true
	await main.cloud.open_project("Gearbox")
	check("...and with access again its save is sent, with no clash", on_store("A.didsa") == "a unsent" and main.cloud.active.conflicts().is_empty() and main.cloud.waiting()["to_send"] == 0)
	await stop()
	# access to Documents is lost for one run, and another file is downloaded elsewhere meanwhile
	await fresh()
	p = await with_project()
	write("A.didsa", "a unsent")
	p.scan()
	main.cloud._projects.clear()
	var state_dir := CloudPaths.state_dir(OLD, "Gearbox", base + "/state")
	var state := Rig.CloudState.open(state_dir)
	state.filed_in(base + "/fallback/Gearbox")
	state.save()
	Rig.CloudFiles.write_bytes_atomic(base + "/fallback/Gearbox/B.didsa", "b v1".to_utf8_buffer())
	main.forget_server(main.active_server_id)
	await settle()
	main.cloud.look_elsewhere()
	check("opened once over another folder: the unsent change in Documents is still found", main.cloud.elsewhere_count() == 1 and main.cloud.elsewhere[0]["files"] == ["A.didsa"] and (main.cloud.elsewhere[0]["mirror"] as String).begins_with(base + "/DIDSA-Cloud/"))
	await stop()
	# two projects filed under two spellings of one address
	await fresh("http://pi.local:8200")
	net.stores = {"http://pi.local:8200": one, "http://Pi.local:8200": one}
	one.store_id = ""
	await with_project()
	one.put_direct("Second", "S.didsa", "s v1")
	var filed := Rig.CloudState.open(CloudPaths.state_dir("http://Pi.local:8200", "Second", base + "/state"))
	filed.store_url = "http://Pi.local:8200"
	filed.project = "Second"
	filed.queue["S.didsa"] = {"base": null, "queued_at_ms": 1, "sha": "", "clash": null, "reconciled": null}
	filed.save()
	Rig.CloudFiles.write_bytes_atomic(base + "/DIDSA-Cloud/Pi.local_8200/Second/S.didsa", "s v1".to_utf8_buffer())
	check("...a file of it is known for a file of that project", main.cloud.project_for_path(base + "/DIDSA-Cloud/Pi.local_8200/Second/S.didsa") == main.cloud.project("Second") and main.cloud.project_for_path(base + "/DIDSA-Cloud/pi.local_8200/Gearbox/A.didsa") == main.cloud.project("Gearbox"))
	check("two spellings of one address: each project keeps its folder", main.cloud.mirror_path("Second") == base + "/DIDSA-Cloud/Pi.local_8200/Second" and main.cloud.mirror_path("Gearbox") == base + "/DIDSA-Cloud/pi.local_8200/Gearbox" and main.cloud.known_projects() == ["Gearbox", "Second"])
	await stop()
	# a damaged table, and a store too old to say which it is
	await fresh()
	await with_project()
	await stop()
	one.store_id = ""
	FileAccess.open(StoreNames.path(), FileAccess.WRITE).close()
	DirAccess.remove_absolute(StoreNames.last_good_path())
	await start()
	await servers_page()
	await press("StoreCheck")
	check("a damaged table and an older store: checked once, it goes by its address and is not asked about again", node("StoreAnother") == null and "too old to say" in node("StoreSaid").text and main.cloud.store_name == OLD and not main.store_settings.names.lost_any())
	await stop()
	# ...whose address would give the folder of another storage
	await fresh("http://192.168.1.5:8200/other")
	await stop()
	one.store_id = ""
	net.stores = {"http://192.168.1.5:8200/other": one}
	Rig.wipe(base + "/state")
	var theirs := Rig.CloudState.open(CloudPaths.state_dir(OLD, "Gearbox", base + "/state"))
	theirs.store_url = OLD
	theirs.project = "Gearbox"
	theirs.save()
	FileAccess.open(StoreNames.path(), FileAccess.WRITE).close()
	DirAccess.remove_absolute(StoreNames.last_good_path())
	await start()
	await servers_page()
	await press("StoreCheck")
	check("...and one whose folder would be another storage's gets its own", main.cloud.store_name.begins_with("http://192.168.1.5:8200/other#") and not main.cloud.mirror_path("Gearbox").begins_with(base + "/DIDSA-Cloud/192.168.1.5_8200/"))
	await stop()
