extends "res://tests/e2e_design_table_fabrication.gd"
## LOCAL REAL BACKEND AND REAL HUB (as e2e_session_presenter.gd): a frame that is made on the table while a session is hosted, and a guest who looks on. The guest is this app a second
## time (tests/e2e/frame_guest.gd), which has the hub, the code and the view token only. It sees the frame while it is open and each change of it when the presenter rests,
## what Cancel puts back, and a part that was made since it joined; what it may not do, and that nothing on the server changed by its being there.
## Run: DIDSA_NO_LANDING=1 DIDSA_HUB_URL=... DIDSA_HUB_KEY=... "$GODOT" --headless --path . --script res://tests/e2e_session_frame.gd      (tests/ci_e2e.sh starts a hub)

const PORTAL := {"a": [0, 0, 0], "b": [0, 400, 0], "c": [600, 400, 0], "d": [600, 0, 0]}
const LINES := [["a", "b"], ["b", "c"], ["c", "d"]]

var _out := ProjectSettings.globalize_path("user://e2e_session_frame.json")


func guest() -> Dictionary:
	var json := JSON.new()
	return json.data if json.parse(FileAccess.get_file_as_string(_out)) == OK and json.data is Dictionary else {}


func guest_sees(test: Callable, seconds := 8.0) -> bool:
	## `test` of what the guest's parts are: {path: {corners, size}}.
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < end:
		if test.call(guest().get("parts", {})):
			return true
		await process_frame
	print("  (the guest sees %s)" % [guest()])
	return false


func biggest(parts: Dictionary) -> float:
	return parts.values().reduce(func(most: float, p: Dictionary) -> float: return maxf(most, p["size"].max()), 0.0)


func corners(parts: Dictionary) -> int:
	return parts.values().reduce(func(n: int, p: Dictionary) -> int: return n + int(p["corners"]), 0)


func _init() -> void:
	var hub := OS.get_environment("DIDSA_HUB_URL")
	if hub == "":
		print("SMOKE SKIPPED: needs DIDSA_HUB_URL and DIDSA_HUB_KEY (a running hub)")
		quit()
		return
	if not await boot_live(PORTAL, LINES):
		quit()
		return
	var main = rig.main
	main.hub_url = hub
	main.hub_key = OS.get_environment("DIDSA_HUB_KEY")
	main.session.allow_loopback = true
	var hosted: Dictionary = await main.session.host_session()
	say("the document with a new part in it is hosted (%s)" % hosted["error"], hosted["ok"])
	for end in ["", ".stop"]:
		DirAccess.remove_absolute(_out + end)
	OS.set_environment("DIDSA_SETTINGS_PATH", "user://settings_guest.cfg")
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", "res://tests/e2e/frame_guest.gd", "--", hub, main.session.code(), _out])

	rig.table.manager.activate("fabrication")
	await rig.settle(opened_now, 1500)
	if frame.section_window == null or not frame.section_window.is_open():
		frame.ask_section()
	await choose_section("shs_cold", "SHS 50x50x3")
	say("a guest joins, and sees the part without a frame", await guest_sees(func(p: Dictionary) -> bool: return not p.is_empty() and corners(p) == 0, 40.0))
	await pull_line("ab")
	await pull_line("bc")
	say("the frame is seen while it is open", frame.is_open() and await guest_sees(func(p: Dictionary) -> bool: return biggest(p) > 600.0))
	var of_two := corners(guest().get("parts", {}))
	await pull_line("cd")
	say("...a member more, too", await guest_sees(func(p: Dictionary) -> bool: return corners(p) > of_two))
	var of_three := corners(guest().get("parts", {}))
	await look_at_joint("ab")
	await option("joint:%d" % frame.joint.options.find_custom(func(o: Dictionary) -> bool: return o["kind"] == "through"))
	await b()
	say("...and a corner that is made another way", await guest_sees(func(p: Dictionary) -> bool: return corners(p) != of_three))

	say("a guest has no server of its own, and hands that only look", guest().get("backend") == false and guest().get("hands_only_look") == true)
	say("...its token makes no frame (%s)" % guest().get("refused"), int(guest().get("refused", 0)) in [401, 403])
	say("...and the frame on the server is the one on the presenter's table", FrameState.new((await on_server())["state"]).same(frame.run.state))

	await option("apply")
	await rig.settle(func() -> bool: return not frame.is_open() and not rig.table.is_blank(), 2400)
	var feature: String = (await on_server())["id"]
	rig.table.build.select(feature)
	rig.table.build.edit_selected()
	await rig.settle(opened_now, 1500)
	await drawn(3)
	var done := corners(guest().get("parts", {}))
	await pull_line("cd", 0.6)
	await option("member_out")
	say("Edit: a member that is taken out goes there", (await on_server())["members"].size() == 2 and await guest_sees(func(p: Dictionary) -> bool: return corners(p) > 0 and corners(p) < done))
	await option("frame_cancel")
	await option("frame_cancel")
	await rig.settle(func() -> bool: return not frame.is_open(), 1500)
	say("...and Cancel brings it back", await guest_sees(func(p: Dictionary) -> bool: return corners(p) == done))

	var before: int = guest().get("parts", {}).size()
	rig.table.return_part()
	await rig.frames(10)
	await rig.table.new_part()
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane", 900)
	sketch = (await ask(HTTPClient.METHOD_POST, "/sketch-3d-features", {"state": Portal.loose(PORTAL, LINES).to_json()}))["id"]
	await rig.table.build.reload()
	await rig.settle(func() -> bool: return rig.ed.rest_sketches_3d != null and not rig.ed.rest_sketches_3d.lines.is_empty(), 900)
	rig.table.fit_sketch()
	await rig.frames(6)
	rig.table.manager.activate("fabrication")
	await rig.settle(opened_now, 1500)
	await pull_line("bc")
	say("a frame on a part that was made since the guest joined is seen, where it stands", await guest_sees(func(p: Dictionary) -> bool: return p.size() == before + 1 and corners(p) > done and p.values().all(func(one: Dictionary) -> bool: return one["drawn"] and one["corners"] > 0)))

	FileAccess.open(_out + ".stop", FileAccess.WRITE).close()
	main.session.end_session()
	var ended := Time.get_ticks_msec() + 5000
	while OS.is_process_running(pid) and Time.get_ticks_msec() < ended:
		await process_frame
	if OS.is_process_running(pid):
		OS.kill(pid)
	DirAccess.remove_absolute(_out + ".stop")
	quit()
