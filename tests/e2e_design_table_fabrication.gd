extends "res://tests/design_table_fabrication.gd"
## Talks to a real backend, LOCAL ONLY (as the other e2e_*.gd tests): a frame through the table, with the controller, the panel and the section window. On a new part with a 3D sketch
## of a portal: a section chosen, members taken, a corner made another way, another size, the cut list, Done; then Edit, Undo and Redo, Cancel; and what the server has after each.
## Run: DIDSA_NO_LANDING=1 "$GODOT" --headless --path . --script res://tests/e2e_design_table_fabrication.gd      (needs secrets.cfg and tools/start_backend.sh)

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")

var sketch := ""


func ask(method: int, path: String, body: Variant = null) -> Variant:
	var r: Dictionary = await rig.table.api.request(method, "/document/parts/%s%s" % [rig.ed.part_id, path], body)
	if not r["ok"]:
		print("  (%s: %s)" % [path, r["error"]])
	return r["json"]


func on_server() -> Dictionary:
	## The last frame of the part as the server has it; {} when there is none.
	var found: Array = (await ask(HTTPClient.METHOD_GET, "/features")).filter(func(row: Dictionary) -> bool: return row["type"] == "fabrication")
	return found[-1] if not found.is_empty() else {}


func id_of(line: String) -> String:
	return FrameState.member_id("%s/%s" % [sketch, line])


func boot_live(portal: Dictionary, lines: Array) -> bool:
	## A new part on the table with these lines in a 3D sketch. False without a backend.
	var cfg := ConfigFile.new()
	if cfg.load("res://secrets.cfg") != OK:
		print("SMOKE SKIPPED: no secrets.cfg, this test needs a running local backend, see tests/README.md")
		return false
	var main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	UiFeedback.reduce_motion = true
	var origin: XROrigin3D = main.get_node("XROrigin3D")
	origin.get_node("XRCamera3D").position = Vector3(0, 1.6, 0)
	main.assembly_root.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), Vector3(0, 1.0, -1.0))
	main.backend_url = str(cfg.get_value("backend", "url"))
	main.api_key = str(cfg.get_value("backend", "api_key"))
	rig = Rig.new()
	rig.tree = self
	rig.main = main
	rig.table = main.design_table
	rig.ed = rig.table.editor
	rig.r = origin.get_node("RightController")
	origin.get_node("LeftController").position = Vector3(-0.5, 1.0, -0.2)
	rig.table.configure_backend(main.backend_url, main.api_key)
	rig.table.surface.settle_seconds = 0.0
	frame = rig.ed.frame
	await main.new_assembly()
	rig.table.open()
	await rig.table.new_part()
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane", 900)
	points = portal
	var made: Dictionary = await ask(HTTPClient.METHOD_POST, "/sketch-3d-features", {"state": Portal.loose(portal, lines).to_json()})
	sketch = made["id"]
	await rig.table.build.reload()
	await rig.settle(func() -> bool: return rig.ed.rest_sketches_3d != null and not rig.ed.rest_sketches_3d.lines.is_empty(), 900)
	rig.table.fit_sketch() # (it is larger than the table)
	await rig.frames(6)
	return true


func choose_section(family: String, size: String) -> void:
	var w = frame.section_window
	var of: Dictionary = frame.catalogue.family(family)
	w.set_page(family)
	w.pick(frame.catalogue.choice(of, of["sizes"].filter(func(one: Dictionary) -> bool: return one["name"] == size)[0]))
	await rig.settle(func() -> bool: return w._drawing.outline.has("loops"), 900)
	w.use()
	await rig.frames(2)


func drawn(n: int) -> bool:
	return await rig.settle(func() -> bool: return frame.view.bodies.size() == n, 1500)


func look_at_joint(line: String) -> void:
	await laser_to(points[line[1]])
	await rig.pull()
	await rig.settle(func() -> bool: return frame.joint != null and not frame.joint.options.is_empty(), 1500)
	await rig.frames(3)


func _init() -> void:
	if not await boot_live({"a": [0, 0, 0], "b": [0, 400, 0], "c": [600, 400, 0], "d": [600, 0, 0]}, [["a", "b"], ["b", "c"], ["c", "d"]]):
		quit()
		return
	rig.table.manager.activate("fabrication")
	await rig.settle(opened_now, 1500)
	say("Fabrication opens on a part with only a sketch", frame.is_open() and frame.catalogue.families.size() > 5)
	if frame.section_window == null or not frame.section_window.is_open():
		frame.ask_section()
	await choose_section("shs_cold", "SHS 50x50x3")
	for line in ["ab", "bc", "cd"]:
		await pull_line(line)
	var row := await on_server()
	say("three pulls are three members there", row["members"].size() == 3 and row["joints"].size() == 2 and frame.run.error == "")
	say("...and here, drawn from their own shapes", await drawn(3) and frame.view.box.size.x > 600.0)
	say("...named as the server names them", members().has(id_of("ab")) and members().has(id_of("bc")))

	await look_at_joint("ab")
	say("the corner is looked at, with the ways to make it", frame.joint != null and frame.models.plates.size() == frame.joint.options.size() and frame.models.plates.size() >= 3)
	var other: int = frame.joint.options.find_custom(func(o: Dictionary) -> bool: return o["kind"] == "through")
	await option("joint:%d" % other)
	row = await on_server()
	say("another way is made there", row["joints"].any(func(j: Dictionary) -> bool: return j["kind"] == "through" and j["chosen"]))
	await option("joint_like")
	row = await on_server()
	say("...and at the other corner like it", row["joints"].all(func(j: Dictionary) -> bool: return j["kind"] == "through"))
	await b()

	await pull_line("bc", 0.5)
	await option("size:1")
	row = await on_server()
	var beam: Array = row["members"].filter(func(m: Dictionary) -> bool: return m["id"] == id_of("bc"))
	say("the beam gets the next size", frame.member != null and FrameState.new(row["state"]).section_by_key(beam[0]["section"])["section"]["name"] != "SHS 50x50x3")
	await option("turn:90")
	row = await on_server()
	say("...and is turned", FrameState.new(row["state"]).choice_of(id_of("bc"))["turn"] == 90.0)
	rig.ed.undo()
	await settled()
	row = await on_server()
	say("Undo turns it back there, too", FrameState.turn_of(FrameState.new(row["state"]).choice_of(id_of("bc"))) == 0.0)
	await option("member_place")
	await rig.settle(func() -> bool: return frame.section_window._drawing.places.size() > 9, 900)
	frame.section_window.place_chosen.emit(frame.section_window._drawing.places[1])
	await settled()
	say("its line runs through another point", FrameState.anchor_of(FrameState.new((await on_server())["state"]).choice_of(id_of("bc"))) == frame.section_window._drawing.places[1]["anchor"])
	await b()
	await b()

	await option("frame_cut_list")
	await rig.settle(func() -> bool: return frame.cut_list.list != null, 900)
	var its = frame.cut_list.list
	say("the cut list has every piece", its != null and its.piece_count() == 3 and its.bars().size() >= 1)
	frame.cut_list.choose(int(its.items()[0]["item"]))
	say("...a row lights its members", frame.view.lit.size() > 0)

	await option("apply")
	await rig.settle(func() -> bool: return not frame.is_open() and not rig.table.is_blank(), 2400)
	await rig.frames(6)
	say("Done: the part has a body of it", not frame.is_open() and not rig.table.is_blank() and rig.table.table_copy.get_meta("body_ids", []).size() > 0)
	var feature: String = (await on_server())["id"]
	say("...with its row", rig.table.build.name_of_feature(feature) == "Fabrication 1" and rig.ed.feature_stack.back() == feature)
	say("the cut list stays up", frame.cut_list.is_open() and frame.cut_list.list.piece_count() == 3)
	frame.cut_list.close()

	rig.table.build.select(feature)
	rig.table.build.edit_selected()
	await rig.settle(opened_now, 1500)
	say("Edit opens it again", frame.is_open() and frame.editing() and await drawn(3))
	await pull_line("cd", 0.6)
	await option("member_out")
	row = await on_server()
	say("a member is taken out", row["members"].size() == 2)
	await option("apply")
	await rig.settle(func() -> bool: return not frame.is_open(), 2400)
	await rig.settle(func() -> bool: return rig.ed.feature_stack.size() == 2, 900)
	await rig.ed.undo()
	say("Undo on the deck: three again", (await on_server())["members"].size() == 3)
	await rig.ed.redo()
	say("...Redo: two", (await on_server())["members"].size() == 2)
	await rig.ed.undo()
	await rig.ed.undo()
	say("...and back to no frame", (await on_server()).is_empty())
	await rig.ed.redo()
	row = await on_server()
	say("...Redo makes it again", row["members"].size() == 3 and row["warnings"].is_empty())


	# The sketch made again too, as one that was drawn on the table is: the corners and the beam are as they were, though every member has another id.
	var kinds := func(of: Dictionary) -> Array: return of["joints"].map(func(j: Dictionary) -> Array: return [j["kind"], j["chosen"]])
	var beams := func(of: Dictionary) -> Array: return of["members"].map(func(m: Dictionary) -> Array: return [m["section"], m["up"], snappedf(m["length_mm"], 0.01)])
	var drawn_as: Dictionary = (await ask(HTTPClient.METHOD_GET, "/features")).filter(func(f: Dictionary) -> bool: return f["id"] == sketch)[0]
	rig.ed.created_requests[sketch] = {"type": "sketch_3d", "route": "sketch-3d-features", "body": {"state": drawn_as["state"]}}
	rig.ed.feature_stack.push_front(sketch)
	await rig.ed.undo()
	await rig.ed.undo()
	say("Undo of the frame and of its sketch", (await ask(HTTPClient.METHOD_GET, "/features")).all(func(f: Dictionary) -> bool: return not f["type"] in ["sketch_3d", "fabrication"]))
	await rig.ed.redo()
	await rig.ed.redo()
	var new_row := await on_server()
	sketch = rig.ed.feature_stack[0]
	say("...Redo of both has every choice again", sketch != drawn_as["id"] and new_row["members"].map(func(m: Dictionary) -> String: return m["id"]).has(id_of("bc")) and kinds.call(new_row) == kinds.call(row) and beams.call(new_row) == beams.call(row)
			and kinds.call(row).has(["through", true]))
	row = new_row
	await rig.settle(func() -> bool: return rig.ed.rest_sketches_3d != null and not rig.ed.rest_sketches_3d.lines.is_empty(), 900)

	await rig.table.build.reload()
	frame.reopen(row["id"])
	await rig.settle(opened_now, 1500)
	await option("frame_whole")
	say("Whole sketch takes the place of its lines", FrameState.new((await on_server())["state"]).sources().size() == 1)
	await option("frame_cancel")
	await option("frame_cancel")
	await rig.settle(func() -> bool: return not frame.is_open(), 900)
	say("Cancel puts it back as it was", FrameState.new((await on_server())["state"]).same(FrameState.new(row["state"])))
	quit()


func opened_now() -> bool:
	return frame.is_open()
