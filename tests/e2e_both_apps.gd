extends SceneTree
## REAL STACK, BOTH APPS: the headset's half. DIDSA-CAD's client/test/live/both_apps_live_test.dart starts this, tells it what to do and checks what it says; the other app
## is DIDSA CAD's own code in that test. Together: a server both apps know at the store's old port, unsent changes in each, one moves to the one address, then the other, in both
## orders, and the headset pairs again with the code DIDSA CAD makes. NOT in CI, which has only one of the two toolchains per job. See the Dart file for how to run it.
## The commands: DIDSA_BOTH_DIR/in-<n>.json {"do": name, ...}, n from 0; each is answered with out-<n>.json, the state of the headset after it.

const PairingPayload := preload("res://scripts/landing/pairing_payload.gd")
const StoreNames := preload("res://scripts/cloud/store_names.gd")

const SERVERS := "user://servers_e2e_both.cfg"
const BASE := "user://e2e_both"

var main
var dir := ""
var project := ""


func wait_for(condition: Callable, timeout_ms: int = 30000) -> bool:
	var until := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < until:
		if condition.call():
			return true
		await process_frame
	return condition.call()


func frames(count: int = 3) -> void:
	for i in count:
		await process_frame


func wipe(path: String) -> void:
	var folder := DirAccess.open(path)
	if folder == null:
		return
	folder.include_hidden = true
	for sub in folder.get_directories():
		wipe(path.path_join(sub))
	for file in folder.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)


func clean() -> void:
	for path in [SERVERS, StoreNames.path(), StoreNames.last_good_path(), "user://recent_e2e_both.cfg", "user://settings_e2e_both.cfg"]:
		DirAccess.remove_absolute(path)
	wipe(ProjectSettings.globalize_path(BASE))


func start_app() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	main.landing_enabled = true
	root.add_child(main)
	await frames(2)
	main._settings.folder_asked = true
	main.set_cloud_folder(ProjectSettings.globalize_path(BASE + "/mirror"))
	await frames()


func stop_app() -> void:
	if main != null:
		main.queue_free()
		main = null
	await frames()


func settled() -> void:
	await wait_for(func() -> bool: return main._looks_under_way == 0 and main._store_looks == 0 and not main.landing.launcher._store_busy and main.server_health.get("services") != null)
	await frames()


func _initialize() -> void:
	dir = OS.get_environment("DIDSA_BOTH_DIR")
	if dir == "":
		print("SMOKE SKIPPED: started by DIDSA-CAD's client/test/live/both_apps_live_test.dart (DIDSA_BOTH_DIR)")
		quit()
		return
	OS.set_environment("DIDSA_SERVERS_PATH", SERVERS)
	OS.set_environment("DIDSA_CLOUD_STATE", BASE + "/state")
	OS.set_environment("DIDSA_RECENT_PATH", "user://recent_e2e_both.cfg")
	OS.set_environment("DIDSA_SETTINGS_PATH", "user://settings_e2e_both.cfg")
	var n := 0
	while true:
		var path := dir.path_join("in-%d.json" % n)
		if not await wait_for(func() -> bool: return FileAccess.file_exists(path), 240000):
			break # the Dart half is gone
		var command: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		var said: Dictionary = await obey(command)
		var out := FileAccess.open(dir.path_join("part-%d" % n), FileAccess.WRITE)
		out.store_string(JSON.stringify(said))
		out.close()
		DirAccess.rename_absolute(dir.path_join("part-%d" % n), dir.path_join("out-%d.json" % n))
		if command["do"] == "quit":
			break
		n += 1
	quit()


func obey(command: Dictionary) -> Dictionary:
	var said := {}
	match str(command["do"]):
		"start":
			await stop_app()
			clean()
			project = str(command["project"])
			await start_app()
			main.add_server({"name": "Both", "url": command["url"], "api_key": command["key"], "store_url": command["store_url"], "store_key": command["store_key"]})
			await settled()
			await main.cloud.open_project(project)
			for path in main.cloud.active.state.tree.keys():
				await main.cloud.active.ensure_file(path)
		"restart":
			await stop_app()
			await start_app()
			await settled()
			await main.cloud.open_project(project)
		"write":
			for path in command["files"]:
				var full: String = main.cloud.active.abs_path(path)
				var file := FileAccess.open(full, FileAccess.WRITE)
				file.store_string(str(command["files"][path]))
				file.close()
			main.cloud.active.scan()
		"move":
			main.landing.launcher.show_page("servers")
			await settled()
			var button: Node = main.landing.launcher._body.find_child("StoreMove", true, false)
			said["button"] = button != null
			if button != null:
				button.pressed.emit()
				await settled()
		"pair":
			main.landing.launcher.show_page("scan")
			main.landing.launcher._pending = PairingPayload.parse(str(command["code"]))
			said["accepted"] = bool(main.landing.launcher._pending.get("ok", false))
			main.landing.launcher._refresh_card()
			await main.landing.launcher._connect_pending()
			await settled()
		"sync":
			var report: Dictionary = await main.cloud.sync_active(true)
			said["sent"] = report["sent"]
			said["error"] = str(report["error"])
		"resolve":
			var settled_as: Dictionary = await main.cloud.active.resolve(command["choices"])
			said["error"] = str(settled_as["error"])
		"read":
			var texts := {}
			for path in main.cloud.active.state.tree.keys():
				await main.cloud.active.ensure_file(path)
				texts[path] = FileAccess.get_file_as_string(main.cloud.active.abs_path(path))
			said["files"] = texts
		"quit":
			await stop_app()
			clean()
			return said
	var question: Node = main.landing.launcher._body.find_child("StoreQuestionText", true, false)
	said["question"] = question.text if question != null else ""
	said["store_url"] = main.store_url
	said["store_said"] = str(main.landing.launcher._store_said)
	said["mirror"] = main.cloud.mirror_path(project)
	said["queue"] = main.cloud.active.state.queue.keys()
	said["conflicts"] = main.cloud.active.conflicts().map(func(c: Dictionary) -> String: return str(c["path"]))
	said["problems"] = main.cloud.active.problems.size()
	said["elsewhere"] = main.cloud.look_elsewhere().size()
	return said
