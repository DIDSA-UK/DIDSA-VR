extends "res://tests/design_table_sketch3d.gd"
## Talks to a real backend, LOCAL ONLY (as the other e2e_*.gd tests): a 3D sketch on a part, through the table, with the controller and the deck's buttons. A box with
## one corner rounded: a frame on its corners, on the centre of the round edge, on its faces and edges, that follows when the box changes.
## Run: DIDSA_NO_LANDING=1 "$GODOT" --headless --path . --script res://tests/e2e_design_table_sketch3d_part.gd      (needs secrets.cfg and tools/start_backend.sh)

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")


func rows_now() -> Array:
	var r: Dictionary = await rig.table.api.request(HTTPClient.METHOD_GET, "/document/parts/%s/features" % rig.ed.part_id, null)
	return r["json"] if r["json"] is Array else []


func row_of(type: String) -> Dictionary:
	## The last feature of this type, as the server has it now. {} when there is none.
	var found: Array = (await rows_now()).filter(func(row: Dictionary) -> bool: return row["type"] == type)
	return {} if found.is_empty() else found[-1]


func post(route: String, body: Dictionary) -> Dictionary:
	return await rig.table.api.request(HTTPClient.METHOD_POST, "/document/parts/%s/%s" % [rig.ed.part_id, route], body)


static func place(row: Dictionary, id: String) -> PackedFloat64Array:
	for p in row["state"]["points"]:
		if p["id"] == id:
			return G.v(p["x"], p["y"], p["z"])
	return G.v(NAN, NAN, NAN)


func boot_real() -> bool:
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
	ts = rig.ed.sketch3d
	await main.new_assembly()
	rig.table.open()
	await rig.table.new_part()
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane", 900)
	await rig.ed.load_server_features()
	return true


func edge_between(a: Vector3, b: Vector3) -> Dictionary:
	var topology: Dictionary = rig.table.table_copy.get_meta("topology")
	for body_id in topology:
		var edges: Dictionary = topology[body_id]["edges"]
		for i in edges:
			var way: PackedVector3Array = edges[i]
			if way[0].distance_to(a) < 0.01 and way[-1].distance_to(b) < 0.01 or way[0].distance_to(b) < 0.01 and way[-1].distance_to(a) < 0.01:
				return {"body_id": body_id, "shape_type": "edge", "index": int(i)}
	return {}


func make_box() -> void:
	## 80 along X, 50 along Y, 40 along Z, with the corner at 80, 50 rounded by 20.
	var ed = rig.ed
	await ed.begin_sketch({"fixed": "XY"})
	rig.table.manager.activate("rectangle")
	await ed.session.tap({"uv": Vector2(0, 0), "id": ""})
	await ed.session.tap({"uv": Vector2(80, 50), "id": ""})
	rig.table.manager.activate("extrude")
	ed.options["boss"] = true
	ed.options["depth"] = 40.0
	await ed.apply_feature()
	await rig.settle(func() -> bool: return ed.state == "pick_plane" and not rig.table.is_blank(), 900)
	var r: Dictionary = await post("fillet-features", {"edge_refs": [edge_between(Vector3(80, 50, 0), Vector3(80, 50, 40))], "radius": 20.0})
	await ed.refresh_geometry()
	await rig.table.build.reload()
	say("a box with one corner rounded", r["ok"] and rig.table.part_box().is_equal_approx(AABB(Vector3.ZERO, Vector3(80, 50, 40))))


func _init() -> void:
	if not await boot_real():
		quit()
		return
	await make_box()
	await frame()
	await copies()
	quit()


func frame() -> void:
	await ts.start()
	var shapes = ts.session.shapes
	say("its shapes: 10 corners, a flat face for each of 6, 2 round centres", shapes.faces.size() == 6 and shapes.points.filter(func(p: Dictionary) -> bool: return p["kind"] == "corner").size() == 10
			and shapes.points.filter(func(p: Dictionary) -> bool: return p["kind"] == "centre").size() == 2)
	# A leg up from the corner at 0 50 40, a beam over the box, and a leg down to the centre of the round edge.
	await laser_to([0, 0, 40])
	await pull()
	await tip_to([0, 0, 90])
	await type("50")
	await pull()
	await tip_to([60, 30, 90])
	await pull()
	await tip_to([60, 30, 40])
	say("the centre of the round edge is caught", ts.session.look().says.contains("centre"))
	await pull()
	await b()
	say("a frame from a corner to the centre of the round edge", state().lines.size() == 3 and ts.session.notice() == "")
	var kinds: Array = state().relations.map(func(r: Dictionary) -> String: return r["kind"])
	say("...is held to both", kinds.count("follow") == 2)
	# A strut from a flat face to an edge.
	await tip_to([20, 20, 40])
	await pull()
	await tip_to([20, 0, 70])
	await pull()
	await tip_to([30, 0, 40])
	await pull()
	await b()
	kinds = state().relations.map(func(r: Dictionary) -> String: return r["kind"])
	say("a strut on a face and an edge, held to them", kinds.has("in_plane") and kinds.has("on_edge") and ts.session.notice() == "")
	await pad("select")
	var foot: String = state().lines[3]["a"]
	ts.choosing.choose(foot)
	await tip_to([10, 0, 40])
	say("Select: the edge lights", ts.part_pointed != null)
	await pull()
	for o in ts.options():
		if o["text"] == "On an edge of the part" and o["id"].begins_with("s3_"):
			ts.on_option(o["id"])
	await settled()
	say("the foot is put on the edge by hand", absf(state().place_of(foot)[1]) < 0.01 and ts.session.notice() == "")
	var ids: Array = state().points.map(func(p: Dictionary) -> String: return p["id"])
	await pad("exit")
	await rig.settle(func() -> bool: return not ts.is_open(), 900)
	# The box grows by 10: what follows it goes along.
	var ex: Dictionary = await row_of("extrude")
	var r: Dictionary = await rig.table.api.request(HTTPClient.METHOD_PATCH, "/document/parts/%s/extrude-features/%s" % [rig.ed.part_id, ex["id"]], {"end_distance": 50.0})
	await rig.ed.refresh_geometry()
	await rig.table.build.reload()
	var row: Dictionary = await row_of("sketch_3d")
	say("the box grows, and the frame goes along", r["ok"] and G.dist(place(row, ids[0]), G.v(0, 0, 50)) < 0.01 and G.dist(place(row, ids[3]), G.v(60, 30, 50)) < 0.01 and absf(place(row, ids[4])[2] - 50.0) < 0.01)
	# On a picked face, in a sketch that comes before a later feature.
	await ts.reopen(row["id"])
	await laser_to([20, 40, 50])
	await pad("plane")
	await pad("pick")
	rig.ed.markers.set_fixed_hidden(true)
	await laser_to([20, 41, 50])
	await pull()
	rig.ed.markers.set_fixed_hidden(false)
	say("the top of the box is picked to draw on", ts.session.drawing.plane != null and ts.session.drawing.plane.ref != null and ts.session.drawing.plane.normal == G.v(0, 0, 1))
	await laser_to([20, 40, 50])
	await pull()
	await laser_to([40, 40, 50])
	await pull()
	await b()
	say("...and the server takes a line on it", state().lines.size() == 6 and ts.session.notice() == "" and ts.session.is_settled())
	await pad("exit")
	await rig.settle(func() -> bool: return not ts.is_open(), 900)
	# Another corner is rounded after the sketch: in the sketch the part is still as it was before that.
	r = await post("fillet-features", {"edge_refs": [edge_between(Vector3(0, 0, 0), Vector3(0, 0, 50))], "radius": 8.0})
	await rig.ed.refresh_geometry()
	await rig.table.build.reload()
	await ts.reopen(row["id"])
	await rig.settle(func() -> bool: return not ts.session.shapes.is_empty(), 900)
	var corners: Array = ts.session.shapes.points.filter(func(p: Dictionary) -> bool: return p["kind"] == "corner")
	say("a later rounding is not in the way: the corner is still caught", r["ok"] and corners.size() == 10 and corners.any(func(p: Dictionary) -> bool: return G.dist(p["at"], G.v(0, 0, 50)) < 0.01))
	await pad("exit")
	await rig.settle(func() -> bool: return not ts.is_open(), 900)
	await rig.table.api.request(HTTPClient.METHOD_DELETE, "/document/parts/%s/features/%s" % [rig.ed.part_id, r["json"]["id"]], null)
	await rig.ed.refresh_geometry()
	await rig.table.build.reload()


func copies() -> void:
	## Pull, Mirror, Box frame, Split and Bend, by the deck, on a real server.
	await ts.start()
	await tip_to([0, 0, 50])
	await pull()
	await tip_to([0, 0, 80])
	await type("30")
	await pull()
	await tip_to([30, 0, 80])
	await type("30")
	await pull()
	await b()
	await pad("tool:1")
	say("Pull is on after a run", ts.in_tool())
	await pad("y")
	var from: PackedFloat64Array = ts.session.drawing.base()
	await tip_to([from[0], from[1] + 20, from[2]])
	await type("20")
	var made: int = ts.session.look().preview.lines.size()
	await pull()
	say("pulled: what was seen is what the server made", made == 3 and state().lines.size() == 2 + made and ts.session.notice() == "")
	await pad("tool:2")
	await tip_to([30, 0, 80])
	made = ts.session.look().preview.lines.size()
	await pad("x")
	await pull()
	say("mirrored about a corner", state().lines.size() == 5 + made and ts.session.notice() == "" and state().points.any(func(p: Dictionary) -> bool: return G.same(state().place_of(p["id"]), G.v(60, 0, 50))))
	ts.undo()
	ts.undo()
	await settled()
	say("two Undos take both back", state().lines.size() == 2)
	await pad("select")
	ts.choosing.choose(state().line_between(state().lines[0]["a"], state().lines[0]["b"])["b"])
	await pad("tool:5")
	await type("8")
	await pad("tool_do")
	say("a bend", state().bends.size() == 1 and ts.session.notice() == "")
	ts.choosing.clear()
	ts.choosing.choose(state().lines[1]["id"])
	await pad("tool:4")
	await type("3")
	await pad("tool_do")
	say("split into three bays", ts.session.notice() == "" and state().points.size() == 5)
	await pad("draw")
	await tip_to([80, 0, 50])
	await pull()
	await pad("tool:3")
	for n in ["10", "15", "12"]:
		await type(n)
		await pad("tool_do")
	say("a box frame on a corner of the part", state().lines.size() == 14 and ts.session.notice() == "" and state().points.any(func(p: Dictionary) -> bool: return G.same(state().place_of(p["id"]), G.v(90, 12, 35))))
	await pad("cancel")
	await pad("cancel")
	await rig.settle(func() -> bool: return not ts.is_open(), 900)
	say("Cancel takes the new sketch away", (await rows_now()).filter(func(row: Dictionary) -> bool: return row["type"] == "sketch_3d").size() == 1)
