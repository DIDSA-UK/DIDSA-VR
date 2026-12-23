extends SceneTree
## REAL STACK: one address, one key, against DIDSA-CAD's `docker compose` (front door on one port, storage and live sessions on). The headset is paired with
## only the server's address and key; then a server project is made and opened, and a session hosted and joined. Also: a headset already set up with the
## store's old port 8200 keeps that address, its folder and its unsent change. NOT in e2e_ci_list.txt (that job runs a backend alone, with no front door):
## tests/ci_one_server.sh runs this one.
## Needs DIDSA_ONE_SERVER_URL (the front door, on a private network address: http://172.17.0.1:8000, not localhost, which a pairing code may not name) and
## DIDSA_ONE_SERVER_KEY. DIDSA_ONE_SERVER_STORE_KEY: set when the store was given a key of its own (PROJECT_STORE_API_KEY); the test then expects to be
## told so and types it. DIDSA_ONE_SERVER_STORE_PORT: the store's old published port (8200).
## Run: DIDSA_ONE_SERVER_URL=... DIDSA_ONE_SERVER_KEY=... "$GODOT" --headless --path . --script res://tests/e2e_one_server.gd

const PairingPayload := preload("res://scripts/landing/pairing_payload.gd")
const ServerAddress := preload("res://scripts/landing/server_address.gd")
const SessionClient := preload("res://scripts/session/session_client.gd")
const Protocol := preload("res://scripts/session/session_protocol.gd")

const SERVERS := "user://servers_e2e_one.cfg"
const BASE := "user://e2e_one_server"
const DEMO := "res://demo/assemblies/table"

var main
var url := ""
var key := ""
var store_own_key := ""
var run := ""


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func frames(count: int = 3) -> void:
	for i in count:
		await process_frame


func wait_for(condition: Callable, timeout_ms: int = 60000) -> bool:
	var until := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < until:
		if condition.call():
			return true
		await process_frame
	return condition.call()


func make_main() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	main = packed.instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	main.landing_enabled = true
	root.add_child(main)
	await frames(2)
	main._settings.folder_asked = true
	main.set_cloud_folder(ProjectSettings.globalize_path(BASE + "/mirror")) # saved, so the next start of the app reads it
	main.get_node("XROrigin3D/XRCamera3D").position = Vector3(0.0, 1.6, 0.0)
	await frames(3)


func close_main() -> void:
	main.queue_free()
	await frames(3)


func wipe(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for sub in dir.get_directories():
		wipe(path.path_join(sub))
	for file in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)


func _initialize() -> void:
	url = OS.get_environment("DIDSA_ONE_SERVER_URL").rstrip("/")
	key = OS.get_environment("DIDSA_ONE_SERVER_KEY")
	store_own_key = OS.get_environment("DIDSA_ONE_SERVER_STORE_KEY")
	if url == "" or key == "":
		print("SMOKE SKIPPED: needs DIDSA_ONE_SERVER_URL and DIDSA_ONE_SERVER_KEY (DIDSA-CAD's docker compose with storage and sessions on; tests/ci_one_server.sh starts it)")
		quit()
		return
	OS.set_environment("DIDSA_SERVERS_PATH", SERVERS)
	OS.set_environment("DIDSA_CLOUD_STATE", BASE + "/state")
	OS.set_environment("DIDSA_RECENT_PATH", "user://recent_e2e_one.cfg")
	OS.set_environment("DIDSA_SETTINGS_PATH", "user://settings_e2e_one.cfg")
	for path in [SERVERS, "user://recent_e2e_one.cfg", "user://settings_e2e_one.cfg"]:
		DirAccess.remove_absolute(path)
	wipe(ProjectSettings.globalize_path(BASE))
	run = "%d" % Time.get_ticks_msec()

	await one_address_one_key()
	await old_port()

	for path in [SERVERS, "user://recent_e2e_one.cfg", "user://settings_e2e_one.cfg"]:
		DirAccess.remove_absolute(path)
	wipe(ProjectSettings.globalize_path(BASE))
	print("SMOKE PASSED")
	quit()


func one_address_one_key() -> void:
	await make_main()
	var launcher = main.landing.launcher

	# --- pair: a code with only the address and the key ----------------------------------------------------------------------------
	launcher.show_page("scan")
	await frames(3)
	var code := PairingPayload.build("One server", url, key)
	check("the pairing code holds the server's address and key and nothing else", not ("&p=" in code) and not ("&h=" in code))
	launcher._pending = PairingPayload.parse(code)
	check("...and the headset accepts it", bool(launcher._pending.get("ok", false)))
	launcher._refresh_card()
	await launcher._connect_pending()
	var found: bool = await wait_for(func() -> bool: return main.store_url != "" and main.hub_url != "" and main.server_health.get("services") != null)
	check("paired: storage and live sessions are found through the one address", found and main.store_url == url + "/store" and main.hub_url == Protocol.ServerAddress.normalise(url.replace("http://", "ws://").replace("https://", "wss://")) + "/sessions")

	if store_own_key != "":
		var told: bool = await wait_for(func() -> bool: return main.extras_refused.has("store"))
		check("the store has a key of its own: the Servers page says so", told and "Storage needs its own key" in main.extras_line(main.server_entries()[0]))
		check("...and it is typed under Advanced against the found address", main.set_server_store(main.active_server_id, main.store_url, store_own_key)["ok"])
	await wait_for(func() -> bool: return main.extras_line(main.server_entries()[0]).begins_with("Storage on"))
	check("the line beside the server: storage and live sessions on", main.extras_line(main.server_entries()[0]).begins_with("Storage on, Live sessions on"))

	# --- a project: made, filled, and opened from the store --------------------------------------------------------------------------
	var project := "OneServer-" + run
	var made: Dictionary = await main.cloud.create_project(project)
	check("a project is created on the store (%s)" % str(made.get("error", "")), bool(made["ok"]))
	var mirror: String = main.cloud.mirror_path(project)
	DirAccess.make_dir_recursive_absolute(mirror)
	var files := DirAccess.open(DEMO).get_files()
	var copied: Array = []
	for file in files:
		if file.ends_with(".didsa"):
			var out := FileAccess.open(mirror.path_join(file), FileAccess.WRITE)
			out.store_buffer(FileAccess.get_file_as_bytes(DEMO + "/" + file))
			out.close()
			copied.append(file)
	var sent: Dictionary = await main.cloud.project(project).sync()
	check("its files are sent (%d of %d, %s)" % [sent["sent"].size(), copied.size(), str(sent["error"])], sent["sent"].size() == copied.size() and str(sent["error"]) == "")
	for file in copied:
		DirAccess.remove_absolute(mirror.path_join(file))
	wipe(ProjectSettings.globalize_path(BASE + "/state")) # as on a headset that has never had this project
	main.cloud._projects.clear()
	var listed: Dictionary = await main.cloud.refresh_projects()
	check("the project is listed", bool(listed["ok"]) and main.cloud.remote_projects.any(func(p) -> bool: return p["name"] == project))
	await main.open_cloud_file(project, "Top_and_frame.didsa")
	var loaded: bool = await wait_for(func() -> bool: return main._part_count >= 3 and not main._load_busy, 120000)
	check("opening it downloads it and what it places, and loads it through the backend (%d parts: %s)" % [main._part_count, main.status_text], loaded and FileAccess.file_exists(mirror.path_join("Frame.didsa")))

	# --- a session: hosted through the found hub, and joined --------------------------------------------------------------------------
	var hosted: Dictionary = await main.session.host_session()
	check("Host Session with nothing typed for the hub (%s)" % str(hosted["error"]), bool(hosted["ok"]) and main.session.is_presenter())
	var join_code: String = main.session.code()
	var shown: String = main.session.join_uri
	if not ("h=" in shown): # the hub was not told its public address: the app adds the one it used (launcher_window.gd)
		shown = Protocol.build_join_uri(main.session.hub_in_use, join_code)
	var read: Dictionary = Protocol.parse_join(shown)
	check("the hub gave a code, and the join QR carries the hub's address under /sessions", Protocol.code_is_valid(join_code) and bool(read["ok"]) and str(read["hub_url"]).ends_with("/sessions"))
	var observer := SessionClient.new()
	root.add_child(observer)
	check("an observer joins with the code alone", observer.join(main.session.hub_in_use, join_code, {"name": "Observer", "device": "desktop", "client": "e2e"}))
	check("...and is on the presenter's roster", await wait_for(func() -> bool: return main.session.client.others().size() == 1, 20000))
	observer.leave()
	observer.queue_free()
	main.session.end_session()
	await wait_for(func() -> bool: return not main.session.is_active(), 10000)
	await close_main()


func old_port() -> void:
	## A headset set up before the front door: the store typed at its own port. Nothing moves it.
	var parts := ServerAddress.split(url)
	var old_url := "%s://%s:%s" % [parts["scheme"], parts["host"], OS.get_environment("DIDSA_ONE_SERVER_STORE_PORT") if OS.get_environment("DIDSA_ONE_SERVER_STORE_PORT") != "" else "8200"]
	var old_key := store_own_key if store_own_key != "" else key
	DirAccess.remove_absolute(SERVERS)
	await make_main()
	main.add_server({"name": "Old set-up", "url": url, "api_key": key, "store_url": old_url, "store_key": old_key})
	var project := "Old-" + run
	var made: Dictionary = await main.cloud.create_project(project)
	check("the old port still answers and takes a project (%s)" % str(made.get("error", "")), bool(made["ok"]))
	var mirror: String = main.cloud.mirror_path(project)
	DirAccess.make_dir_recursive_absolute(mirror)
	var first := FileAccess.open(mirror.path_join("Frame.didsa"), FileAccess.WRITE)
	first.store_buffer(FileAccess.get_file_as_bytes(DEMO + "/Frame.didsa"))
	first.close()
	await main.cloud.project(project).sync()
	var second := FileAccess.open(mirror.path_join("Unsent.didsa"), FileAccess.WRITE)
	second.store_buffer(FileAccess.get_file_as_bytes(DEMO + "/Frame_A.didsa"))
	second.close()
	main.cloud.project(project).scan()
	await close_main()

	await make_main() # the next start, against the server that now offers /store
	await wait_for(func() -> bool: return main.server_health.get("services") != null and main.hub_url != "")
	check("after connecting, the store is still at its old port, in servers.cfg too", main.store_url == old_url and main.server_store.current()["store_url"] == old_url)
	check("...its folder is the same, and the unsent change still waits", main.cloud.mirror_path(project) == mirror and int(main.cloud.waiting()["to_send"]) >= 1)
	var sent: Dictionary = await main.cloud.project(project).sync()
	check("...and syncs there (%s)" % str(sent["error"]), sent["sent"].has("Unsent.didsa") and str(sent["error"]) == "")
	await close_main()
