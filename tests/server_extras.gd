extends SceneTree
## One address, one key (scripts/landing/server_extras.gd; the rules in DIDSA-CAD docs/slicer-worker-briefs.md "How an app finds the extras"), no network:
## the pure rules (the key rule hardest), main.gd taking up what /health offers (`main.health_override` stands in for the server), an existing
## servers.cfg with a store on port 8200 keeping its folder and unsent changes, an older server, an extra switched off, a refused key, pairing again,
## and the Servers page. The real stack is tests/e2e_one_server.gd.
## Run: "$GODOT" --headless --path . --script res://tests/server_extras.gd

const Extras := preload("res://scripts/landing/server_extras.gd")
const ServerStore := preload("res://scripts/landing/server_store.gd")
const PairingPayload := preload("res://scripts/landing/pairing_payload.gd")
const CloudPaths := preload("res://scripts/cloud/cloud_paths.gd")
const CloudProject := preload("res://scripts/cloud/cloud_project.gd")

const SERVERS := "user://servers_extras_test.cfg"
const SECRETS := "user://secrets_extras_test.cfg"
const SETTINGS := "user://settings_extras_test.cfg"
const RECENT := "user://recent_extras_test.cfg"
const BASE := "user://server_extras_test"

const PI := "http://192.168.1.5:8000"

var main
var asked: Array = [] ## [url, key] of every /health asked for
var answers := {} ## url -> the answer; a url not listed does not answer


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func frames(count: int = 3) -> void:
	for i in count:
		await process_frame


func ok_health(body: Dictionary) -> Dictionary:
	return {"ok": true, "code": 200, "health": Extras.health_of(body)}


func all_on() -> Dictionary:
	return ok_health({"status": "ok", "services": {"store": "/store", "sessions": "/sessions", "browser": "/browser"}})


func make_main(secrets: String = "res://__nonexistent__.cfg") -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	main = packed.instantiate()
	main.secrets_file_path = secrets
	main.landing_enabled = true
	main._settings.folder_asked = true
	main.health_override = func(url: String, key: String) -> Dictionary:
		asked.append([url, key])
		return answers.get(url, {"ok": false, "code": 0})
	root.add_child(main)
	await frames(2)
	main._settings.folder_asked = true
	main._settings.cloud_folder = BASE + "/mirror"
	await frames(2)


func close_main() -> void:
	main.queue_free()
	await frames(2)


func fresh() -> void:
	asked = []
	answers = {}
	DirAccess.remove_absolute(SERVERS)


func keys_sent_outside(server_url: String, server_key: String) -> Array:
	var out := []
	for pair in asked:
		if pair[1] == server_key and not Extras.same_origin(server_url, pair[0]):
			out.append(pair[0])
	return out


func saved_entry() -> Dictionary:
	var store := ServerStore.new()
	store.load_from_disk()
	return store.current()


func rules() -> void:
	# --- /health ------------------------------------------------------------------------------------------------------------
	var full := Extras.health_of({"services": {"store": "/store", "sessions": "/sessions", "browser": "/browser"}, "project_store": " https://s.example.net ", "session_hub": "wss://h.example.net"})
	check("/health: the services and the two older whole addresses are read", full["services"] == {"store": "/store", "sessions": "/sessions", "browser": "/browser"} and full["project_store"] == "https://s.example.net" and full["session_hub"] == "wss://h.example.net")
	var bad := []
	for path in ["store", "//evil.example.net", "/a/b", "/..", "/a?b", "/a#b", "/a b", "/", "", "/store\n", "/%2e", "\\store", "@evil", 5, null, ["/store"], {"p": "/store"}]:
		if not Extras.health_of({"services": {"store": path}})["services"].is_empty():
			bad.append(path)
	check("a path that is not /name, or not text, is ignored (%s)" % str(bad), bad.is_empty())
	check("an older server has no services; junk, a number and an empty body say nothing", Extras.health_of({"status": "ok"})["services"] == null and Extras.health_of("junk")["services"] == null and Extras.health_of(5)["services"] == null and Extras.health_of(PackedByteArray())["services"] == null)
	check("services that is not a map is as if absent; a whole address that is not text is ignored", Extras.health_of({"services": "store"})["services"] == null and Extras.health_of({"project_store": 4})["project_store"] == "")

	# --- the key: the server's own key goes only to the server's own scheme, host and port ----------------------------------------
	var same := [[PI, PI + "/store"], [PI, "ws://192.168.1.5:8000/sessions"], ["https://cad.example.net", "https://cad.example.net:443/store"],
		["https://CAD.example.net", "wss://cad.example.net/browser"], ["http://pi", "http://pi:80/store"], ["https://[fd00::1]:8000", "wss://[fd00::1]:8000/sessions"]]
	var other := [[PI, "http://192.168.1.5:8200"], [PI, "http://192.168.1.6:8000/store"], [PI, "https://192.168.1.5:8000/store"], [PI, "wss://192.168.1.5:8000/sessions"],
		["https://cad.example.net", "http://cad.example.net/store"], ["https://cad.example.net", "ws://cad.example.net/sessions"],
		["https://cad.example.net", "https://cad.example.net.evil.org/store"], ["https://cad.example.net", "https://evil.org/cad.example.net"],
		["https://cad.example.net", "https://cad.example.net@evil.org/store"], ["https://cad.example.net", "https://user@cad.example.net/store"],
		["https://cad.example.net", "https://user:pw@cad.example.net/store"], ["https://cad.example.net", "https://evil.org#@cad.example.net"],
		["https://cad.example.net", "https://evil.org?@cad.example.net"], ["https://cad.example.net", "https://evil.org\\@cad.example.net"],
		["https://cad.example.net", "https://cad.example.net:444/store"], ["https://cad.example.net", "ftp://cad.example.net/store"],
		["https://cad.example.net", "cad.example.net/store"], [PI, "http://192.168.1.5:+8000/store"], [PI, ""], ["", ""], ["junk", "junk"]]
	var wrong := []
	for pair in same:
		if Extras.key_for(pair[0], "CAD", pair[1], "") != "CAD":
			wrong.append(pair)
	for pair in other:
		if Extras.key_for(pair[0], "CAD", pair[1], "") != "":
			wrong.append(pair)
	check("the server's key only at its own scheme, host and port (%d right, %d refused; wrong: %s)" % [same.size(), other.size(), str(wrong)], wrong.is_empty())
	check("an extra's own key is used wherever it is", Extras.key_for(PI, "CAD", "http://192.168.1.9:8200", " own ") == "own" and Extras.key_for(PI, "CAD", PI + "/store", "own") == "own")

	# --- where an extra is --------------------------------------------------------------------------------------------------------
	var health := Extras.health_of({"services": {"store": "/store", "sessions": "/sessions", "browser": "/browser"}})
	check("found: the server's address plus the path; ws for the hub and the relay on http", Extras.offered("store", PI + "/", health) == PI + "/store" and Extras.offered("hub", PI, health) == "ws://192.168.1.5:8000/sessions" and Extras.offered("relay", PI, health) == "ws://192.168.1.5:8000/browser")
	check("...wss on https, and under a server address that has a path of its own", Extras.offered("hub", "https://x.example.net/cad", health) == "wss://x.example.net/cad/sessions" and Extras.offered("store", "https://x.example.net/cad", health) == "https://x.example.net/cad/store")
	check("...nothing on an address that is not plainly one", Extras.offered("store", "http://user@192.168.1.5", health) == "" and Extras.offered("store", "junk", health) == "")
	var older := Extras.health_of({"services": {"store": "/store", "sessions": "/sessions"}, "project_store": "http://192.168.1.5:8200/", "session_hub": "wss://hub.example.net/ws"})
	check("the path comes before the older whole address, because the server's key opens it there", Extras.offered("store", PI, older) == PI + "/store" and Extras.offered("hub", PI, older) == "ws://192.168.1.5:8000/sessions")
	var whole := Extras.health_of({"services": {}, "project_store": "http://192.168.1.5:8200/", "session_hub": "wss://hub.example.net/ws"})
	check("...the whole address is used when no path is listed", Extras.offered("store", PI, whole) == "http://192.168.1.5:8200" and Extras.offered("hub", PI, whole) == "wss://hub.example.net")
	check("...and when it is at the server's own address", Extras.offered("store", PI, Extras.health_of({"services": {"store": "/store"}, "project_store": PI + "/files"})) == PI + "/files")
	var refused := Extras.health_of({"services": {"store": "/store"}, "project_store": "http://store.example.net", "session_hub": "http://localhost:8300"})
	check("...but one that could not be typed (plain http on the internet, localhost) is not taken", Extras.offered("store", PI, refused) == PI + "/store" and Extras.offered("hub", PI, refused) == "" and Extras.offered("hub", PI, refused, true) == "ws://localhost:8300")
	check("an older server offers nothing", Extras.offered("store", PI, Extras.health_of({})) == "" and Extras.offered("relay", PI, {}) == "")


func _initialize() -> void:
	OS.set_environment("DIDSA_SERVERS_PATH", SERVERS)
	OS.set_environment("DIDSA_SETTINGS_PATH", SETTINGS)
	OS.set_environment("DIDSA_RECENT_PATH", RECENT)
	OS.set_environment("DIDSA_CLOUD_STATE", BASE + "/state")
	for path in [SERVERS, SECRETS, SETTINGS, RECENT]:
		DirAccess.remove_absolute(path)
	_remove_tree(ProjectSettings.globalize_path(BASE))
	rules()

	# --- one address and one key ------------------------------------------------------------------------------------------------
	fresh()
	await make_main()
	answers = {PI: all_on(), PI + "/store": ok_health({}), PI + "/sessions": ok_health({})}
	main.add_server({"name": "Pi", "url": PI, "api_key": "CAD"})
	await frames(4)
	check("adding a server by address and key finds storage, live sessions and the VR browser", main.store_url == PI + "/store" and main.hub_url == "ws://192.168.1.5:8000/sessions" and main.relay_url == "ws://192.168.1.5:8000/browser")
	check("...all on the server's key, and the tools have them at once", main.store_key == "CAD" and main.hub_key == "CAD" and main.relay_api_key == "CAD" and main.cloud.store_url == PI + "/store" and main.cloud.is_configured() and main._browser_window._relay_url == "ws://192.168.1.5:8000/browser")
	var entry := saved_entry()
	check("the found addresses are saved; the server's key is not saved as theirs", entry["store_url"] == PI + "/store" and entry["hub_url"] == "ws://192.168.1.5:8000/sessions" and entry["relay_url"] == "ws://192.168.1.5:8000/browser" and entry["store_key"] == "" and entry["hub_key"] == "" and entry["relay_api_key"] == "")
	check("the line beside the server says so", main.extras_line(main.server_entries()[0]) == "Storage on, Live sessions on, VR browser on")
	var launcher = main.landing.launcher
	launcher.show_page("servers")
	await frames(2)
	var id: String = main.active_server_id
	check("the Servers page shows the line, and no separate forms until Advanced", launcher._body.find_child("Extras_" + id, true, false).text == "Storage on, Live sessions on, VR browser on" and launcher._body.find_child("AdvancedRow_" + id, true, false) == null and launcher._body.find_child("Form_store_url", true, false) == null)
	launcher._body.find_child("Advanced_" + id, true, false).pressed.emit()
	await frames(2)
	check("Advanced has the Relay, Hub and Store forms", launcher._body.find_child("Relay_" + id, true, false) != null and launcher._body.find_child("Hub_" + id, true, false) != null and launcher._body.find_child("Store_" + id, true, false).text == "Store on")
	launcher._body.find_child("FormAdvanced", true, false).pressed.emit()
	await frames(2)
	check("the add form's store address and key are behind Advanced too", launcher._body.find_child("Form_store_url", true, false) != null and launcher._body.find_child("Form_store_key", true, false) != null)

	# the server's key is changed (paired again): the extras follow it, having none of their own
	answers[PI + "/store"] = ok_health({})
	main.add_server({"name": "Pi", "url": PI, "api_key": "CAD2", "store_url": "", "store_key": "", "hub_url": "", "hub_key": "", "relay_url": "", "relay_api_key": ""})
	await frames(4)
	check("pairing again with only an address and a key keeps the extras, which follow the new key", saved_entry()["store_url"] == PI + "/store" and main.store_key == "CAD2" and main.hub_key == "CAD2")

	# --- switched off, and not answering ------------------------------------------------------------------------------------------
	answers = {PI: ok_health({"services": {}})}
	main.find_extras()
	await frames(3)
	check("an extra switched off later keeps its saved address and key", main.store_url == PI + "/store" and saved_entry()["store_url"] == PI + "/store" and saved_entry()["hub_url"] != "")
	check("...and the line says it is off", main.extras_line(main.server_entries()[0]) == "Storage off on this server, Live sessions off on this server, VR browser off on this server")
	answers = {}
	main.find_extras()
	await frames(3)
	check("a server that does not answer deletes nothing", main.store_url == PI + "/store" and saved_entry()["store_url"] == PI + "/store")
	await close_main()

	# --- a server that does not answer at first -------------------------------------------------------------------------------------
	fresh()
	await make_main()
	main.extras_retry_seconds = [0.05, 0.05]
	main.add_server({"name": "Late", "url": PI, "api_key": "CAD"})
	await create_timer(0.5).timeout
	check("a server that does not answer is asked again, a few times only", asked.filter(func(a) -> bool: return a[0] == PI).size() == 3 and main.store_url == "")
	answers = {PI: all_on(), PI + "/store": ok_health({}), PI + "/sessions": ok_health({})}
	await main.ensure_extras()
	await frames(3)
	check("...and again when an extra is about to be used", main.store_url == PI + "/store")
	await close_main()
	fresh()
	await make_main()
	main.extras_retry_seconds = [0.05, 0.05, 0.05, 0.05]
	answers = {PI: {"ok": false, "code": 401}}
	main.add_server({"name": "Wrong key", "url": PI, "api_key": "CAD"})
	await create_timer(0.5).timeout
	check("a server that refuses the key is not asked again by itself", asked.size() == 1)
	answers = {}
	asked = []
	main.find_extras()
	await create_timer(0.1).timeout
	answers = {PI: all_on(), PI + "/store": ok_health({}), PI + "/sessions": ok_health({})}
	await create_timer(0.4).timeout
	check("a server that comes up later is found without anyone asking", main.store_url == PI + "/store")
	await close_main()

	# --- what is opened asks again, and a refused hub is called refused ---------------------------------------------------------------
	fresh()
	await make_main()
	main.extras_retry_seconds = []
	main.add_server({"name": "Late", "url": PI, "api_key": "CAD"})
	await frames(3)
	answers = {PI: all_on(), PI + "/store": ok_health({}), PI + "/sessions": ok_health({})}
	main.health_override = func(url: String, key: String) -> Dictionary: # answers after the window is already open
		await create_timer(0.1).timeout
		return answers.get(url, {"ok": false, "code": 0})
	var window = main.open_window("browser")
	var opened_without: bool = window.is_open() and window._relay_url == ""
	await create_timer(0.5).timeout
	var tried: bool = window._ws != null or "ws://192.168.1.5:8000/browser" in window._status_label.text # nothing answers there, so it may have given up already
	check("opening the Browser looks again, and the open window connects when the relay is found", opened_without and window._relay_url == "ws://192.168.1.5:8000/browser" and tried)
	window.close()
	await close_main()
	fresh()
	await make_main()
	main.extras_retry_seconds = []
	main.add_server({"name": "Late", "url": PI, "api_key": "CAD"})
	await frames(3)
	answers = {PI: all_on(), PI + "/store": ok_health({}), PI + "/sessions": ok_health({})}
	main._tablet.pages._cloud_on_select()
	await frames(6)
	check("opening Server projects looks again", main.store_url == PI + "/store")
	await close_main()
	fresh()
	await make_main()
	answers = {PI: ok_health({"services": {}})}
	main.add_server({"name": "Nothing on", "url": PI, "api_key": "CAD"})
	await frames(3)
	var none_yet: String = await main.session.fetch_advertised_hub()
	answers = {PI: all_on(), PI + "/store": ok_health({}), PI + "/sessions": ok_health({})}
	main._tablet.pages._cloud_on_select()
	await frames(6)
	check("an extra switched on since the server answered is found when it is opened", main.store_url == PI + "/store" and main.hub_url == "ws://192.168.1.5:8000/sessions")
	main.relay_url = ""
	main.store_settings.found_question = {"question": "the same store?"}
	await main.ensure_extras("relay")
	check("...the browser too, while a question about the storage waits", main.relay_url == "ws://192.168.1.5:8000/browser")
	check("...and a hub that was not there is not remembered as missing", none_yet == "" and not main.session.advertised_hub.has(PI))
	await close_main()
	fresh()
	await make_main()
	answers = {PI: ok_health({"session_hub": "ws://hub.example.com"})}
	main.add_server({"name": "Pi", "url": PI, "api_key": "CAD"})
	await frames(4)
	main.session.advertised_hub[PI] = "ws://hub.example.com"
	var hub: Dictionary = await main.session.resolve_hub()
	check("an advertised hub the rules refuse is called not allowed, not short of a key", not hub["ok"] and "not allowed" in hub["error"])
	await close_main()

	# --- a second Browser window follows, and a key is not sent against the address rules --------------------------------------------
	fresh()
	await make_main()
	var extra = main.spawn_window("browser")
	answers = {PI: all_on(), PI + "/store": ok_health({}), PI + "/sessions": ok_health({})}
	main.add_server({"name": "Pi", "url": PI, "api_key": "CAD"})
	await frames(4)
	check("a second Browser window gets the found relay too", extra._relay_url == "ws://192.168.1.5:8000/browser" and extra._relay_api_key == "CAD")
	await close_main()
	fresh()
	var hand := ServerStore.new()
	hand.add({"name": "Hand", "url": PI, "api_key": "CAD", "hub_url": "ws://hub.example.com", "hub_key": "HUB", "store_url": "http://store.example.com", "store_key": "STORE"}, true)
	answers = {PI: ok_health({})}
	await make_main()
	await frames(4)
	check("a hand-written address the rules refuse is not sent its key", asked == [[PI, "CAD"]])
	check("...the store is not given it either, and keeps the address (so the same local folder)", main.cloud.store_url == "http://store.example.com" and main.cloud.store_key == "" and not main.cloud.is_configured())
	var line: String = main.extras_line(main.server_entries()[0])
	check("...the server's line says the address is not allowed", "Storage address not allowed" in line and "Live sessions address not allowed" in line)
	var refused_hub: Dictionary = await main.session.resolve_hub()
	check("...and hosting does not get the hub's key", not refused_hub["ok"] and refused_hub["key"] == "")
	await close_main()
	fresh()
	hand = ServerStore.new()
	hand.add({"name": "Hand", "url": PI, "api_key": "CAD", "relay_url": "ws://relay.example.com", "relay_api_key": "RELAY"}, true)
	answers = {PI: ok_health({})}
	await make_main()
	await frames(4)
	var refused_window = main.open_window("browser")
	var second_window = main.spawn_window("browser")
	await frames(2)
	check("neither Browser window is given a refused relay's key, or connects", refused_window._relay_api_key == "" and second_window._relay_api_key == "" and refused_window._ws == null and second_window._ws == null)
	check("...and the window says why", "not allowed" in refused_window._status_label.text)
	await close_main()
	fresh()
	hand = ServerStore.new()
	hand.add({"name": "Desk", "url": "http://127.0.0.1:8000", "api_key": "CAD", "store_url": "http://127.0.0.1:8200", "store_key": "STORE"}, true)
	answers = {"http://127.0.0.1:8000": ok_health({})}
	await make_main()
	await frames(4)
	check("a desktop preview with server and store on this machine still works", main.cloud.store_key == "STORE" and not main.address_not_allowed("store"))
	await close_main()
	fresh()
	hand = ServerStore.new()
	hand.add({"name": "Pi", "url": PI, "api_key": "CAD", "store_url": "http://127.0.0.1:8200", "store_key": "STORE"}, true)
	answers = {PI: ok_health({})}
	await make_main()
	await frames(4)
	check("a loopback store beside a server elsewhere gets no key", main.cloud.store_key == "" and asked == [[PI, "CAD"]])
	await close_main()
	fresh()
	hand = ServerStore.new()
	hand.add({"name": "Desk", "url": "http://127.0.0.1:8000", "api_key": "CAD", "store_url": "http://127.example.com", "store_key": "STORE", "hub_url": "ws://127.0.0.1:8300", "hub_key": "HUB"}, true)
	answers = {"http://127.0.0.1:8000": ok_health({})}
	await make_main()
	await frames(4)
	check("a name that only starts 127. is not this machine: no key", main.cloud.store_key == "")
	check("...and a loopback hub that hosting would refuse is not asked, or called on", asked == [["http://127.0.0.1:8000", "CAD"]] and main.address_not_allowed("hub"))
	await close_main()
	fresh()
	await make_main()
	main.extras_retry_seconds = []
	main.add_server({"name": "Slow", "url": PI, "api_key": "CAD"})
	await frames(3)
	main.health_override = func(url: String, key: String) -> Dictionary:
		await create_timer(0.3 if url == PI else 0.01).timeout
		return answers.get(url, {"ok": false, "code": 0})
	answers = {PI: all_on(), PI + "/store": ok_health({}), PI + "/sessions": ok_health({})}
	var seen := []
	var waiter := func() -> void:
		await main.ensure_extras()
		seen.append(main.store_url)
	waiter.call()
	await create_timer(0.1).timeout
	main.find_extras() # overtakes the look being waited for
	await create_timer(0.8).timeout
	check("an overtaken look is waited out: the caller comes back to a found store", seen == [PI + "/store"])
	await close_main()
	fresh()
	hand = ServerStore.new()
	hand.add({"name": "Hand", "url": PI, "api_key": "CAD", "hub_url": "ws://192.168.1.5:8300/ws", "hub_key": "HUB"}, true)
	answers = {PI: ok_health({}), "http://192.168.1.5:8300": {"ok": false, "code": 401}}
	await make_main()
	await frames(4)
	check("a hub saved with /ws on it is asked at its /health, not /ws/health", main.extras_refused.has("hub"))
	await close_main()

	# --- an existing headset: a typed store on port 8200, with unsent changes -----------------------------------------------------
	fresh()
	var old := ServerStore.new()
	old.add({"name": "Pi", "url": PI, "api_key": "CAD", "store_url": "http://192.168.1.5:8200", "store_key": "STORE", "hub_url": "ws://192.168.1.5:8300", "hub_key": "HUB"}, true)
	var mirror := CloudPaths.mirror_dir(BASE + "/mirror", "http://192.168.1.5:8200", "Gearbox")
	var state_folder := CloudPaths.state_dir("http://192.168.1.5:8200", "Gearbox", BASE + "/state")
	DirAccess.make_dir_recursive_absolute(mirror)
	DirAccess.make_dir_recursive_absolute(state_folder)
	FileAccess.open(state_folder.path_join("state.json"), FileAccess.WRITE).store_string(JSON.stringify({"store_url": "http://192.168.1.5:8200", "project": "Gearbox", "queue": [{"path": "unsent.didsa", "base": null, "sha": "abc", "queued_at_ms": 1}]}))
	FileAccess.open(mirror.path_join("unsent.didsa"), FileAccess.WRITE).store_string("not sent yet")
	answers = {PI: all_on(), "http://192.168.1.5:8200": ok_health({})}
	await make_main()
	main._settings.cloud_folder = BASE + "/mirror"
	await frames(4)
	var cloud = main.cloud
	check("an existing store on port 8200 is left exactly as it was, whatever the server offers", main.store_url == "http://192.168.1.5:8200" and main.store_key == "STORE" and main.hub_url == "ws://192.168.1.5:8300" and main.hub_key == "HUB" and saved_entry()["store_url"] == "http://192.168.1.5:8200")
	check("...its folder is the same, and the unsent change is still waiting to be sent", cloud.mirror_path("Gearbox") == mirror and int(cloud.waiting()["to_send"]) == 1)
	check("...only the extra that had nothing saved (the VR browser) is taken up", saved_entry()["relay_url"] == "ws://192.168.1.5:8000/browser" and main.relay_api_key == "CAD")
	check("the server's key was never sent anywhere else", keys_sent_outside(PI, "CAD").is_empty())
	check("Advanced is open by itself where something typed is in use", main.landing.launcher._advanced_shown(main.server_entries()[0]))
	await close_main()

	# --- an older server ------------------------------------------------------------------------------------------------------------
	fresh()
	await make_main()
	answers = {PI: ok_health({"status": "ok"})}
	main.add_server({"name": "Old", "url": PI, "api_key": "CAD"})
	await frames(4)
	check("an older server: nothing is found, nothing is said, and only the server was asked", main.store_url == "" and main.hub_url == "" and main.relay_url == "" and not main.cloud.is_configured() and main.extras_line(main.server_entries()[0]) == "" and asked == [[PI, "CAD"]])
	check("...and typing the extras works as before (a key is needed away from the server's address)", not main.set_server_store(main.active_server_id, "http://192.168.1.5:8200", "")["ok"] and main.set_server_store(main.active_server_id, "http://192.168.1.5:8200", "STORE")["ok"] and main.store_key == "STORE")
	check("...and not needed at it", main.set_server_hub(main.active_server_id, "ws://192.168.1.5:8000/sessions", "")["ok"] and main.hub_key == "CAD" and saved_entry()["hub_key"] == "")
	await close_main()

	# --- the old whole address elsewhere: its own key is needed, and the server's is not sent there ---------------------------------
	fresh()
	await make_main()
	answers = {PI: ok_health({"services": {}, "project_store": "http://192.168.1.9:8200"})}
	main.add_server({"name": "Pi", "url": PI, "api_key": "CAD"})
	await frames(4)
	check("a store said to be elsewhere gets no key from the server, is not saved, and is asked nothing", main.store_url == "" and saved_entry()["store_url"] == "" and asked == [[PI, "CAD"]])
	check("...the line says it needs its own key, and Advanced is open", main.extras_line(main.server_entries()[0]).begins_with("Storage needs its own key") and main.landing.launcher._advanced_shown(main.server_entries()[0]))
	check("...and the Store form starts with the address, so only the key is typed", main.landing.launcher._form_address(main.server_entries()[0], "store") == "http://192.168.1.9:8200")
	await close_main()

	# --- an extra with a key of its own ---------------------------------------------------------------------------------------------
	fresh()
	await make_main()
	answers = {PI: all_on(), PI + "/store": {"ok": false, "code": 401}, PI + "/sessions": ok_health({})}
	main.add_server({"name": "Pi", "url": PI, "api_key": "CAD"})
	await frames(4)
	check("an extra that refuses the server's key is said to need its own, once", main.extras_line(main.server_entries()[0]) == "Storage needs its own key, Live sessions on, VR browser on" and asked.filter(func(a) -> bool: return a[0] == PI + "/store").size() == 1)
	answers[PI + "/store"] = ok_health({})
	check("...its key is typed under Advanced against the found address", main.set_server_store(main.active_server_id, PI + "/store", "STORE")["ok"] and main.store_key == "STORE" and saved_entry()["store_key"] == "STORE")
	await frames(4)
	check("...and the line is right again, the key kept through the next look", main.extras_line(main.server_entries()[0]) == "Storage on, Live sessions on, VR browser on" and main.store_key == "STORE" and main.cloud.store_key == "STORE")

	# --- a refused key is not asked about again by itself -----------------------------------------------------------------------------
	var project = main.cloud.project("Gearbox")
	main.cloud.active = project
	project.auth_failed = true
	var before: int = project.last_synced_ms() if project.has_method("last_synced_ms") else project.state.last_synced_ms
	await main.cloud._on_timer()
	check("the sync timer leaves a refused key alone", project.auth_failed and not project.syncing and project.state.last_synced_ms == before)
	main.cloud.configure(PI + "/store", "OTHER")
	check("...until the key changes", not project.auth_failed)
	await close_main()

	# --- pairing codes --------------------------------------------------------------------------------------------------------------
	var bare := PairingPayload.parse("didsa-vr:1?n=Pi&u=http%3A%2F%2F192.168.1.5%3A8000&k=CAD")
	check("a code with only an address and a key is complete", bare["ok"] and bare["store_url"] == "" and bare["hub_url"] == "" and bare["relay_url"] == "")
	fresh()
	var store := ServerStore.new()
	store.add({"name": "Pi", "url": PI, "api_key": "CAD", "store_url": "http://192.168.1.5:8200", "store_key": "STORE", "relay_url": "ws://192.168.1.5:8100", "relay_api_key": "RELAY", "hub_url": "ws://192.168.1.5:8300", "hub_key": "HUB"}, true)
	var again := store.add({"name": "Pi", "url": PI, "api_key": "CAD2", "store_url": "", "store_key": "", "relay_url": "", "relay_api_key": "", "hub_url": "", "hub_key": ""}, true)
	check("a known server keeps its extras and their keys when the code does not mention them", again["api_key"] == "CAD2" and again["store_url"] == "http://192.168.1.5:8200" and again["store_key"] == "STORE" and again["relay_api_key"] == "RELAY" and again["hub_url"] == "ws://192.168.1.5:8300" and again["hub_key"] == "HUB")
	var moved := store.add({"url": PI, "api_key": "CAD2", "store_url": "http://192.168.1.9:8200", "store_key": ""}, true)
	check("a new address in the code replaces the old one, and the old address's key does not go with it", moved["store_url"] == "http://192.168.1.9:8200" and moved["store_key"] == "")
	var rekeyed := store.add({"url": PI, "api_key": "CAD2", "store_url": "http://192.168.1.9:8200", "store_key": "NEW"}, true)
	var unkeyed := store.add({"url": PI, "api_key": "CAD2", "store_url": "http://192.168.1.9:8200", "store_key": ""}, true)
	check("the same address takes a new key, and keeps it when the code has none", rekeyed["store_key"] == "NEW" and unkeyed["store_key"] == "NEW")
	var both := store.add({"name": "Two", "url": "http://192.168.1.7:8000", "api_key": "ONE", "store_url": "http://192.168.1.7:8000/store", "store_key": "ONE", "hub_url": "ws://192.168.1.7:8300", "hub_key": "ONE", "relay_url": "ws://192.168.1.7:8000/browser", "relay_api_key": "RELAY"})
	check("the server's own key is not kept as an extra's at the server's own address (elsewhere it is)", both["store_key"] == "" and both["hub_key"] == "ONE" and both["relay_api_key"] == "RELAY")
	both["store_key"] = "ONE" # as an older version of this app saved it
	both = store.add({"url": "http://192.168.1.7:8000", "api_key": "TWO"})
	check("...one saved so before follows the server's new key; a key of its own, and one for another address, stay", both["store_key"] == "" and both["hub_key"] == "ONE" and both["relay_api_key"] == "RELAY")
	both = store.set_store(str(both["id"]), "http://192.168.1.7:8000/store", " TWO ")
	check("...nor when it is typed under Advanced", both["store_key"] == "")
	var waiting := store.add({"url": "http://192.168.1.8:8000", "api_key": "SAME", "hub_key": "SAME"})
	waiting = store.add({"url": "http://192.168.1.8:8000", "api_key": "SAME"})
	check("a key with no address yet is kept, also when paired again: the extra may be elsewhere", waiting["hub_key"] == "SAME")
	store.set_found(str(waiting["id"]), "hub", "ws://192.168.1.8:8000/sessions")
	check("...and dropped when the extra is found at the server's own address", store.find(str(waiting["id"]))["hub_key"] == "")
	store.set_found(str(rekeyed["id"]), "store", PI + "/store")
	check("a found address never replaces a saved one", store.find(str(rekeyed["id"]))["store_url"] == "http://192.168.1.9:8200")

	# --- secrets.cfg: found extras are used, never written to servers.cfg ----------------------------------------------------------
	fresh()
	FileAccess.open(SECRETS, FileAccess.WRITE).store_string('[backend]\nurl="%s"\napi_key="CAD"\ndocument_session="fixed"\n' % PI)
	answers = {PI: all_on()}
	await make_main(SECRETS)
	await frames(3)
	check("secrets.cfg with an address and a key finds the extras, and writes none of them down", main.store_url == PI + "/store" and main.store_key == "CAD" and main.server_store.servers.is_empty() and not FileAccess.file_exists(SERVERS))
	await close_main()

	for path in [SERVERS, SECRETS, SETTINGS, RECENT]:
		DirAccess.remove_absolute(path)
	_remove_tree(ProjectSettings.globalize_path(BASE))
	print("SMOKE PASSED")
	quit()


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	for file in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)
