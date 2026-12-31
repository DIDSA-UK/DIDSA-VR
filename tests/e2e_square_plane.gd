extends "res://tests/e2e_design_table_fabrication.gd"
## Talks to a real backend, LOCAL ONLY (as the other e2e_*.gd tests): Create Plane, "Square to line", on a line of a 3D sketch, an edge of a body and an arc of a 2D sketch. The place that
## the table shows before a plane is made is the place the server gives it, counted from either end; then a change of one in mm, a point to go through, and Undo.
## Run: DIDSA_NO_LANDING=1 "$GODOT" --headless --path . --script res://tests/e2e_square_plane.gd      (needs secrets.cfg and tools/start_backend.sh)

const SquarePlane := preload("res://scripts/design_table/features/square_plane.gd")
const TopologyPick := preload("res://scripts/topology_pick.gd")

var tool


func last_plane() -> Dictionary:
	var found: Array = (await ask(HTTPClient.METHOD_GET, "/features")).filter(func(row: Dictionary) -> bool: return row["type"] == "create_plane")
	return found[-1] if not found.is_empty() else {}


func agrees(at: Dictionary, row: Dictionary, within := 0.01) -> bool:
	## The same place, and the same way along the line.
	var origin := Vector3(row["origin"][0], row["origin"][1], row["origin"][2])
	var normal := Vector3(row["normal"][0], row["normal"][1], row["normal"][2])
	var ok: bool = origin.distance_to(at["at"]) < within and absf(normal.dot(at["way"])) > 0.99
	if not ok:
		print("  (shown at %s along %s, made at %s along %s)" % [at["at"], at["way"], origin, normal])
	return ok


func make(what: String, fraction: float, within := 0.01) -> void:
	## Both from the start and from the other end, with the line that is picked.
	for from_end in [false, true]:
		rig.ed.options["pl_from_end"] = from_end
		SquarePlane.slide(rig.ed, fraction)
		var picks: Array = [rig.ed.curve_picks.duplicate(true), rig.ed.edges.duplicate(true)]
		var at := SquarePlane.shown(rig.ed)
		var n: int = rig.ed.feature_stack.size()
		await rig.ed.on_option("apply")
		await rig.settle(func() -> bool: return rig.ed.feature_stack.size() > n, 900)
		await rig.frames(4)
		var row := await last_plane()
		say("%s: made where it was shown%s" % [what, ", from the other end" if from_end else ""], row.get("plane_type") == "square_to_line" and row["from_end"] == from_end and agrees(at, row, within))
		if rig.table.active_tool != "create_plane":
			rig.table.manager.activate("create_plane")
			await rig.frames(4)
		if str(rig.ed.options["pl_method"]) != "line" or rig.ed.state != "pick_curves":
			await rig.ed.on_option("pl_m_line")
		rig.ed.curve_picks = picks[0]
		rig.ed.edges = picks[1]


func start() -> void:
	rig.table.manager.activate("create_plane")
	await rig.frames(4)
	await rig.ed.on_option("pl_m_line")
	await rig.settle(func() -> bool: return rig.ed.sketch_picks != null and not rig.ed._sketch_picks_loading, 900)
	await rig.frames(4)


func _init() -> void:
	if not await boot_live({"a": [0, 0, 0], "b": [0, 400, 0], "c": [600, 400, 200]}, [["a", "b"], ["b", "c"]]):
		quit()
		return
	await rig.ed.load_server_features()
	tool = rig.ed.tools["create_plane"]
	await start()
	say("the server has it", rig.table.props.option_ids().has("pl_slide"))
	await laser_to(on_line("bc"))
	await rig.pull()
	await rig.frames(3)
	say("a sloping line is picked", SquarePlane.along(rig.ed) == {"sketch_3d_feature_id": sketch, "sketch_3d_line_id": "bc"})
	await make("a 3D line", 0.25)

	# --- Opened again: mm, then through a point, then Undo
	var row := await last_plane()
	rig.table.manager.deactivate()
	await rig.table.build.reload()
	await rig.table.build.select(row["id"])
	await rig.table.build.edit_selected()
	await rig.frames(6)
	await rig.ed.on_option("pl_unit")
	SquarePlane.slide(rig.ed, 0.5)
	await rig.ed.on_option("apply")
	await rig.frames(6)
	row = await last_plane()
	say("a change to mm lets go of the percentage", row["at_fraction"] == null and absf(float(row["at_distance"]) - float(row["line_length"]) * 0.5) < 1e-3)
	await rig.table.build.reload()
	await rig.table.build.select(row["id"])
	await rig.table.build.edit_selected()
	await rig.frames(6)
	await rig.ed.on_option("pl_pick_vertex")
	await laser_to(points["a"])
	await rig.pull()
	await rig.frames(3)
	var at := SquarePlane.shown(rig.ed)
	await rig.ed.on_option("apply")
	await rig.frames(6)
	row = await last_plane()
	say("then through a point, beyond the line's end", row["through"] != null and row["at_distance"] == null and agrees(at, row))
	await rig.ed.undo()
	row = await last_plane()
	say("Undo: at its place again", row["through"] == null and absf(float(row["fraction_in_use"]) - 0.5) < 1e-6)

	# --- An edge of a body
	var section: Dictionary = await rig.table.api.request(HTTPClient.METHOD_GET, "/document/sections", null)
	for family in section["json"]["families"]:
		if family["id"] == "shs_cold":
			var Section := preload("res://scripts/design_table/fabrication/sections.gd").new(section["json"])
			var state := FrameState.new().with_lines(frame.FrameLines.new(rig.ed.rest_sketches_3d.lines).lines.slice(0, 1), Section.choice(Section.family("shs_cold"), Section.family("shs_cold")["sizes"][5]), func() -> String: return "one")
			await ask(HTTPClient.METHOD_POST, "/fabrication-features", {"state": state.json})
	await rig.ed.refresh_geometry()
	await rig.table.build.reload()
	await rig.frames(6)
	var copy: Node3D = rig.table.table_copy
	var body: String = copy.get_meta("topology").keys()[0]
	var n := 0
	for i in copy.get_meta("topology")[body]["edges"]: # (some run against the way their body goes round them)
		var pairs := TopologyPick.edge_points(copy, body, i)
		if pairs.size() == 2 and n < 6 and pairs[0].distance_to(pairs[1]) > 10.0:
			n += 1
			rig.table.manager.deactivate()
			await start()
			rig.ed.edges = [{"kind": "edge", "body_id": body, "index": i, "key": "edge:%s:%d" % [body, i]}]
			await make("edge %d" % i, 0.2)
	say("edges were tried", n > 2)

	# --- An arc of a 2D sketch
	rig.table.manager.deactivate()
	await rig.ed.begin_sketch({"fixed": "XY"})
	rig.table.manager.activate("arc")
	for uv in [Vector2(-200, 0), Vector2(-100, 0), Vector2(-200, 100)]:
		await rig.ed.session.tap({"uv": uv, "id": ""})
	rig.table.manager.deactivate()
	await rig.ed.finish_sketch()
	await rig.table.build.reload()
	await rig.frames(6)
	await start()
	var arcs: Array = rig.ed.sketch_picks.candidates().filter(func(c: Dictionary) -> bool: return c["entity_type"] == "arc")
	say("the arc can be picked", arcs.size() == 1)
	if arcs.size() == 1:
		rig.ed.curve_picks = [arcs[0].duplicate()]
		await make("an arc", 0.3, 0.5) # (it is drawn in short pieces)
	quit()
