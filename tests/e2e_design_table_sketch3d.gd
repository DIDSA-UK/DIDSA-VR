extends "res://tests/design_table_sketch3d.gd"
## Talks to a real backend, LOCAL ONLY (as the other e2e_*.gd tests): a 3D sketch through the table, with the controller and the deck's buttons. On a new, empty part:
## start, draw a portal, change a size, drag, Undo, exit; open it again, change it, exit; Undo and Redo on the feature; Cancel; and what the server has after each.
## Run: DIDSA_NO_LANDING=1 "$GODOT" --headless --path . --script res://tests/e2e_design_table_sketch3d.gd      (needs secrets.cfg and tools/start_backend.sh)

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")


func on_server() -> Dictionary:
	## The one 3D sketch of the part, as the server has it; {} when there is none.
	var r: Dictionary = await rig.table.api.request(HTTPClient.METHOD_GET, "/document/parts/%s/features" % rig.ed.part_id, null)
	var found: Array = r["json"].filter(func(row: Dictionary) -> bool: return row["type"] == "sketch_3d")
	return found[0] if found.size() == 1 else {}


func place(row: Dictionary, id: String) -> Array:
	for p in row["state"]["points"]:
		if p["id"] == id:
			return [p["x"], p["y"], p["z"]]
	return []


func _init() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("res://secrets.cfg") != OK:
		print("SMOKE SKIPPED: no secrets.cfg, this test needs a running local backend, see tests/README.md")
		quit()
		return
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
	ts = rig.ed.sketch3d
	await main.new_assembly()
	rig.table.open()
	await rig.table.new_part()
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane", 900)
	await rig.ed.load_server_features()
	rig.table.ui.select_category("sketch")
	say("the server has 3D sketches: the button is there", rig.table.ui.new_sketch_3d_button().visible)

	# --- A portal: a leg of 40, a beam of 60, a leg down to the ground
	rig.table.ui.new_sketch_3d_button().pressed.emit()
	await rig.settle(func() -> bool: return ts.is_open(), 900)
	say("a 3D sketch is open on an empty part", ts.is_open() and ts.session.is_new and not (await on_server()).is_empty())
	var d = ts.session.drawing
	await tip_to([0, 20, 0])
	await type("40")
	await pull()
	await tip_to([30, 40, 0])
	await type("60")
	await pull()
	await tip_to([60, 20, 0])
	await type("40")
	await pull()
	await b()
	say("three lines are drawn with typed lengths, and nothing was refused", state().lines.size() == 3 and ts.session.notice() == "" and not d.is_drawing())
	var row := await on_server()
	say("the server has them", row["state"]["lines"].size() == 3 and row["state"]["points"].size() == 3 and row["solved"])
	var corner: String = state().point_at(G.v(60, 40, 0), 0.01)
	var foot: String = state().point_at(G.v(60, 0, 0), 0.01)
	var beam: String = state().line_between(state().point_at(G.v(0, 40, 0), 0.01), corner)["id"]
	say("the portal stands where it was drawn", corner != "" and foot != "")

	# --- Change a size
	await pad("select")
	await laser_to([30, 40, 0])
	await pull()
	say("the beam is picked", ts.choosing.selection() == [beam])
	await type("75")
	await pad("set")
	say("75 typed: the beam is 75, and the leg went with it", is_equal_approx(state().place_of(corner)[0], 75.0) and is_equal_approx(state().place_of(foot)[0], 75.0))
	row = await on_server()
	say("...on the server too", is_equal_approx(place(row, corner)[0], 75.0))

	# --- A drag, with the beam's length off
	var span: Array = state().sizes.filter(func(z: Dictionary) -> bool: return z["lines"] == [beam])
	ts.choosing.clear()
	ts.session.delete([span[0]["id"]])
	await settled()
	await laser_to(state().place_of(corner))
	rig.r.button_pressed.emit("trigger_click")
	await rig.frames(1)
	await laser_to([85, 40, 0])
	await laser_to([90, 43, 0])
	rig.r.button_released.emit("trigger_click")
	await settled()
	var x: float = state().place_of(corner)[0]
	say("a corner is dragged along the beam, and the leg with it", x > 80.0 and is_equal_approx(state().place_of(corner)[1], 40.0) and is_equal_approx(state().place_of(foot)[0], x) and ts.session.notice() == "")
	row = await on_server()
	say("...on the server too", absf(place(row, corner)[0] - x) < 1e-6)
	rig.ed.undo()
	await settled()
	row = await on_server()
	say("one Undo takes the drag back, here and there", is_equal_approx(state().place_of(corner)[0], 75.0) and is_equal_approx(place(row, corner)[0], 75.0))
	rig.ed.undo()
	await settled()
	say("another the length", state().size(span[0]["id"]) != null)

	# --- Out and in again
	await pad("exit")
	await rig.settle(func() -> bool: return not ts.is_open() and rig.ed.rest_sketches_3d != null and not rig.ed.rest_sketches_3d.shown.is_empty(), 900)
	say("Exit keeps it, and it is drawn on the part", not ts.is_open() and rig.ed.rest_sketches_3d.shown.size() == 1 and rig.table.build.names == ["3D Sketch 1"])
	var feature: String = rig.table.build.features[0]["id"]
	rig.table.build.select(feature)
	await rig.table.build.edit_selected()
	await rig.frames(2)
	say("Edit in the BUILD tree opens it again", ts.is_open() and state().lines.size() == 3 and ts.session.feature_id == feature)
	await pad("select")
	await laser_to([37, 40, 0])
	await pull()
	await type("50")
	await pad("set")
	await pad("exit")
	await rig.settle(func() -> bool: return not ts.is_open() and rig.ed.feature_stack.size() == 2, 900)
	row = await on_server()
	say("changed and closed again", is_equal_approx(place(row, corner)[0], 50.0) and rig.ed.feature_stack.size() == 2)

	# --- Undo and Redo on the feature
	await rig.ed.undo()
	row = await on_server()
	say("Undo now puts the whole visit back", is_equal_approx(place(row, corner)[0], 75.0))
	await rig.ed.undo()
	say("...and then the sketch goes", (await on_server()).is_empty())
	await rig.ed.redo()
	await rig.ed.redo()
	row = await on_server()
	say("Redo makes it again and changes it again", not row.is_empty() and is_equal_approx(place(row, corner)[0], 50.0))

	# --- Cancel
	await rig.table.build.reload()
	await ts.reopen(rig.table.build.features[0]["id"])
	await pad("select")
	await laser_to([25, 40, 0])
	await pull()
	await pad("delete")
	say("a line is deleted", state().lines.size() == 2)
	await pad("cancel")
	await pad("cancel")
	await rig.settle(func() -> bool: return not ts.is_open(), 900)
	row = await on_server()
	say("Cancel puts it back", not ts.is_open() and row["state"]["lines"].size() == 3)
	rig.table.ui.new_sketch_3d_button().pressed.emit()
	await rig.settle(func() -> bool: return ts.is_open(), 900)
	await pad("exit")
	await rig.settle(func() -> bool: return not ts.is_open(), 900)
	say("a new one with nothing in it leaves nothing", not (await on_server()).is_empty())
	quit()
