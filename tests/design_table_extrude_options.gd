extends SceneTree
## Extrude's and Sweep's newer options in the design table (DIDSA-CAD docs/extrude-worker-briefs.md, brief E): an open line as a thin wall (Side 1 /
## Side 2 / Both sides), through all and up to a face, a direction, a thin Sweep, picking among a sketch's profiles, what an Edit keeps and turns
## off, warnings on the Build row, and nothing new offered by a backend that does not list it. The real editor on the fake backend.
## Run: "$GODOT" --headless --path . --script res://tests/design_table_extrude_options.gd  (see tests/README.md)

const PartFeatures := preload("res://scripts/design_table/part_features.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const CadApi := preload("res://scripts/design_table/cad_api.gd")
const Rig := preload("res://tests/helpers/table_rig.gd")

const ALL := ["extrude.open_wall", "extrude.direction", "extrude.end_conditions", "sweep.thin"]

var failures := 0


func _check(ok: bool, label: String) -> void:
	print("SMOKE ", label, ": ", ok)
	if not ok:
		failures += 1


func _opt(list: Array, id: String) -> Dictionary:
	for o in list:
		if o["id"] == id:
			return o
	return {}


func _edge(table, body_id: String) -> Array:
	## [index, a point on it, half its direction (mm)] of an edge round the top of `body_id`, in the part's frame.
	var edges: Dictionary = table.table_copy.get_meta("topology")[body_id]["edges"]
	var top := -INF
	for i in edges:
		for p in edges[i]:
			top = maxf(top, p.z)
	for i in edges:
		var pts: PackedVector3Array = edges[i]
		if pts.size() >= 2 and Array(pts).all(func(p): return is_equal_approx(p.z, top)):
			return [int(i), (pts[0] + pts[1]) * 0.5, (pts[1] - pts[0]) * 0.5]
	return []


func _aim_at(rig, point: Vector3) -> void:
	## The laser from straight above the part onto a point (part frame, mm) of its top, nudged just inside the face.
	var copy: Node3D = rig.table.table_copy
	var world: Vector3 = copy.global_transform * point
	var middle: Vector3 = copy.global_transform * _middle(rig.table, point)
	world = world.move_toward(middle, 0.0008)
	var up: Vector3 = (copy.global_transform.basis * Vector3(0, 0, 1)).normalized()
	await rig.aim(world + up * 0.3, world)


func _middle(table, point: Vector3) -> Vector3:
	## The middle of the body edge `point` lies on, at the point's height.
	var topology: Dictionary = table.table_copy.get_meta("topology")
	var best := Vector3.ZERO
	var best_d := INF
	for body_id in topology:
		var sum := Vector3.ZERO
		var n := 0
		var d := INF
		for p in (topology[body_id]["vertices"] as Dictionary).values():
			sum += p
			n += 1
		for pts in (topology[body_id]["edges"] as Dictionary).values():
			for p in pts:
				d = minf(d, p.distance_to(point))
		if d < best_d and n > 0:
			best_d = d
			best = sum / n
	return Vector3(best.x, best.y, point.z)


func _initialize() -> void:
	var rig = Rig.new()
	await rig.boot(self)
	var ed = rig.ed
	var table = rig.table
	var tool = ed.tools["extrude"]
	rig.fake.api_features = ALL.duplicate()
	rig.fake.profile_open_chain = true

	# --- An open line, on the open sketch
	var top: Dictionary = rig.top_face()
	await ed.begin_sketch({"face": {"body_id": top["body_id"], "index": top["index"]}})
	var c: Vector2 = ed.view.sheet_centre
	table.manager.activate("line")
	await ed.session.tap({"uv": c + Vector2(-30, 0), "id": ""})
	await ed.session.tap({"uv": c + Vector2(10, 0), "id": ""})
	await ed.session.tap({"uv": c + Vector2(10, 20), "id": ""})
	ed.session.finish_chain()
	table.manager.deactivate()
	await rig.frames(4)
	table.manager.activate("extrude")
	await rig.frames(4)
	var list: Array = tool.options(ed)
	_check(_opt(list, "ext_thin").get("pressed", false) and _opt(list, "ext_thin")["disabled"], "an open line: Thin wall is on and locked")
	_check(_opt(list, "ext_dir_outward")["text"] == "Side 1" and _opt(list, "ext_dir_inward")["text"] == "Side 2" and _opt(list, "ext_dir_symmetric")["text"] == "Both sides", "...the wall is Side 1 / Side 2 / Both sides")
	_check(_opt(list, "ext_sym")["text"] == "Symmetric depth", "...and the depth's own symmetry is not also called Both sides")
	tool.handle_option(ed, "ext_dir_symmetric")
	var req: Dictionary = tool.request(ed)
	_check(req["ok"] and req["body"]["thickness"] == 2.0 and req["body"]["thickness_direction"] == "symmetric", "...Apply asks for a wall centred on the line (%s)" % str(req.get("body", req)))
	_check(not table.status().contains("needs a closed shape"), "...and is not told the sketch is unusable (%s)" % table.status())

	# A backend without the features: today's panel.
	rig.fake.api_features = []
	list = tool.options(ed)
	_check(_opt(list, "ext_end_up_to_face").is_empty() and _opt(list, "ext_along").is_empty() and not _opt(list, "ext_thin")["pressed"] and not tool.request(ed)["ok"], "a backend that lists nothing: no end choices, no direction, an open line is refused")
	rig.fake.api_features = ALL.duplicate()
	ed.end_sketch()
	await rig.frames(4)

	# --- A closed shape: ends
	table.manager.deactivate()
	rig.fake.profile_open_chain = false
	rig.fake.profile_answer = {}
	await rig.draw_rectangle()
	table.manager.activate("extrude")
	await rig.frames(4)
	ed.options["depth"] = 10.0
	ed.options["ext_thin"] = false
	list = tool.options(ed)
	_check(_opt(list, "ext_end_distance").get("pressed", false) and _opt(list, "ext_end_through_all").is_empty() and not _opt(list, "ext_end_up_to_face").is_empty(), "a boss offers To depth and Up to face, not Through all")
	tool.handle_option(ed, "cut")
	tool.handle_option(ed, "ext_end_through_all")
	list = tool.options(ed)
	req = tool.request(ed)
	_check(_opt(list, "depth").is_empty() and _opt(list, "ext_sym").is_empty() and not _opt(list, "ext_both").is_empty(), "a cut through all has no depth; it has Both ways")
	_check(req["ok"] and req["body"]["end_type"] == "through_all" and req["body"]["end_side"] == "negative", "...it goes the way the cut did (%s)" % str(req.get("body", req)))
	_check(req["body"]["start_distance"] == 0.0, "...starting at the sketch plane, not the typed depth away from it")
	tool.handle_option(ed, "flip")
	_check(tool.request(ed)["body"]["end_side"] == "positive", "...Flip turns it round")
	tool.handle_option(ed, "ext_both")
	_check(tool.request(ed)["body"]["end_side"] == "both" and _opt(tool.options(ed), "flip")["disabled"], "...Both ways sends both, and Flip has nothing to do")
	tool.handle_option(ed, "boss")
	req = tool.request(ed)
	_check(req["ok"] and not req["body"].has("end_type"), "a boss again goes back to the typed depth")

	# Up to face: the laser picks, and Targets does not fight it.
	tool.handle_option(ed, "ext_end_up_to_face")
	await rig.frames(4)
	_check(ed.state == "pick_extrude" and ed.picks.kind == "end", "Up to face with nothing picked starts the face pick")
	_check(not tool.request(ed)["ok"] and str(tool.request(ed)["error"]).contains("face or plane"), "...Apply asks for the face first")
	_check(_opt(tool.options(ed), "ext_face")["text"] == "Face: pick" and _opt(tool.options(ed), "ext_face")["pressed"], "...the Face button is down")
	ed._hover_plane = ""
	ed._hover_face = {"kind": "face", "body_id": top["body_id"], "index": top["index"]}
	ed.picks._hover_point = Vector3(0, 0, 500)
	await ed.picks.pick()
	await rig.frames(4)
	req = tool.request(ed)
	_check(ed.state == "extrude" and req["ok"] and req["body"]["end_type"] == "up_to_face" and req["body"]["end_ref"] == {"face_ref": PartFeatures.face_ref(top["body_id"], int(top["index"]))}, "a pull on a face makes it the end, and the laser goes back (%s)" % str(req.get("body", req)))
	_check(req["body"]["end_side"] == "positive", "...the side is the one the face is on")
	tool.handle_option(ed, "ext_face")
	await rig.frames(2)
	tool.handle_option(ed, "ext_face")
	await rig.frames(2)
	_check(ed.state == "extrude" and ed.picks.kind == "", "the Face button again leaves the pick")
	ed._hover_plane = "XY"

	# A direction.
	tool.handle_option(ed, "ext_along")
	await rig.frames(4)
	_check(ed.state == "pick_extrude" and ed.origin_pick_wanted(), "Direction picks a sketch line or an Origin axis")
	ed._hover_face = ed._origin_entity("z")
	await ed.picks.pick()
	await rig.frames(4)
	req = tool.request(ed)
	_check(req["ok"] and req["body"]["direction_ref"] == {"fixed_axis": "z"} and _opt(tool.options(ed), "ext_along")["text"] == "Direction: Z axis", "...the Z axis is sent as direction_ref")
	_check(_opt(tool.options(ed), "ext_draft")["disabled"], "...and Draft is off with a direction")
	tool.handle_option(ed, "ext_along_clear")
	_check(tool.patch_body(tool.request(ed))["direction_ref"] == null, "Use normal clears it (an explicit null)")

	# Which profiles.
	tool.handle_option(ed, "ext_end_distance")
	var lines: Array = ed.session.lines.keys()
	rig.fake.profile_answer = {"status": "multiple_loops", "open_chain": false, "open_chain_ignored": true,
		"loops": [{"line_ids": [str(lines[0]), str(lines[1])], "inner_loops": [{"line_ids": [str(lines[2])]}]}, {"line_ids": [str(lines[3])]}]}
	await ed.picks.read_profile()
	list = tool.options(ed)
	_check(_opt(list, "ext_profiles").get("text") == "Profiles: all", "a sketch with two profiles offers Profiles: all")
	_check(ed.selection_summary().any(func(line) -> bool: return str(line).contains("open line in this sketch is not used")), "...and says the open line is not used")
	tool.handle_option(ed, "ext_profiles")
	await rig.frames(6)
	_check(ed.picks.profile_node != null and ed.picks.profile_node.curves.size() == lines.size(), "...picking them draws the sketch's lines to aim at")
	var hole_line: Dictionary = ed.picks.profile_node.curves.filter(func(e): return str(e["entity_id"]) == str(lines[2]))[0]
	ed._hover_face = hole_line
	await ed.picks.pick()
	req = tool.request(ed)
	var refs: Array = req["body"].get("profile_refs", [])
	_check(refs.size() == 1 and [str(lines[0]), str(lines[1])].has(str(refs[0]["entity_id"])), "a pull on a hole's edge picks the profile around it, named by its outer loop (%s)" % str(refs))
	_check(_opt(tool.options(ed), "ext_profiles")["text"] == "Profiles: 1 of 2", "...1 of 2")
	ed._hover_face = hole_line
	await ed.picks.pick()
	_check(not tool.request(ed)["body"].has("profile_refs") and tool.patch_body(tool.request(ed))["profile_refs"] == [], "the same pull again is all of them; a preview's PATCH sends the empty list")
	await ed.toggle_target_picking()
	_check(ed.state == "extrude" and ed.picks.kind == "", "Targets ends the pick first (no Targets with a sketch open)")
	ed.end_sketch()
	table.manager.deactivate()
	await rig.frames(4)

	# --- An Edit keeps what the flat app set, and turns off with nulls
	var row := {"type": "extrude", "id": "E1", "sketch_feature_id": "S9", "extrude_type": "cut", "start_distance": 1.0, "end_distance": 12.0,
		"thickness": -1.5, "thickness_direction": "inward", "draft_angle": null, "draft_outward": true, "target_body_ids": ["body_box"],
		"direction_ref": {"fixed_axis": null, "edge_ref": {"body_id": "B", "shape_type": "edge", "index": 3}, "face_ref": null, "sketch_line_ref": null},
		"end_type": "up_to_face", "end_side": "negative", "end_ref": {"face_ref": null, "fixed_plane": "XY", "plane_feature_id": null},
		"profile_refs": [{"sketch_id": "SK9", "entity_type": "circle", "entity_id": "C7"}]}
	ed.options["ext_draft"] = false
	tool.load_from_row(ed, row)
	ed.editing = {"id": "E1", "type": "extrude", "original": row}
	req = tool.request(ed)
	var body: Dictionary = tool.patch_body(req)
	_check(req["ok"] and body["direction_ref"] == {"edge_ref": {"body_id": "B", "shape_type": "edge", "index": 3}} and body["end_ref"] == {"fixed_plane": "XY"} and body["end_type"] == "up_to_face" and body["end_side"] == "negative", "an unchanged Edit keeps the direction edge, the end plane and its side (%s)" % str(body))
	_check(body["thickness"] == -1.5 and body["thickness_direction"] == "inward" and not body.has("profile_refs") and not body.has("start_distance") and not body.has("end_distance"), "...the negative wall, the profiles and the odd start stay as they are")
	tool.handle_option(ed, "ext_end_distance")
	tool.handle_option(ed, "ext_along_clear")
	tool.handle_option(ed, "ext_thin")
	ed.options["ext_profiles"] = []
	body = tool.patch_body(tool.request(ed))
	_check(body["end_type"] == "distance" and body["end_ref"] == null and body["direction_ref"] == null and body["thickness"] == null and body["profile_refs"] == [], "turned off: distance, null end, null direction, null wall, every profile")
	_check(body["start_distance"] == -10.0 and body["end_distance"] == 1.0, "...the depth goes back the way the end went, from the start it had (%s to %s)" % [body.get("start_distance"), body.get("end_distance")])
	var undo: Dictionary = tool.row_payload(row)
	_check(undo["end_type"] == "up_to_face" and undo["end_ref"] == row["end_ref"] and undo["direction_ref"] == row["direction_ref"] and undo["thickness"] == -1.5 and undo["profile_refs"] == row["profile_refs"], "Undo puts every old value back")
	ed.editing = {}
	ed.reset_feature_picks()
	_check(not ed.options.has("ext_end_ref") and not ed.options.has("ext_along") and not ed.options.has("ext_wall_sign"), "the next feature starts with nothing picked")

	# From a depth to an end, and a row whose unused depth is backwards
	var deep := {"type": "extrude", "id": "E2", "sketch_feature_id": "S9", "extrude_type": "cut", "start_distance": -10.0, "end_distance": 0.0, "target_body_ids": ["body_box"]}
	tool.load_from_row(ed, deep)
	ed.editing = {"id": "E2", "type": "extrude", "original": deep}
	tool.handle_option(ed, "ext_end_through_all")
	body = tool.patch_body(tool.request(ed))
	_check(body["start_distance"] == 0.0 and body["end_side"] == "negative", "a cut's depth changed to through all starts at the sketch plane (%s)" % str(body))
	var offset := deep.duplicate()
	offset["start_distance"] = -12.0
	offset["end_distance"] = -2.0
	tool.load_from_row(ed, offset)
	tool.handle_option(ed, "ext_end_through_all")
	body = tool.request(ed)["body"]
	_check(body["start_distance"] == -2.0 and absf(float(body["end_distance"]) - float(body["start_distance"])) == 10.0, "...and keeps a start offset made in the flat app, and the depth (%s)" % str(body))
	ed.reset_feature_picks()
	var backwards := {"type": "extrude", "id": "E3", "sketch_feature_id": "S9", "extrude_type": "cut", "start_distance": 0.0, "end_distance": -5.0, "end_type": "through_all", "end_side": "negative", "target_body_ids": ["body_box"]}
	tool.load_from_row(ed, backwards)
	ed.editing = {"id": "E3", "type": "extrude", "original": backwards}
	_check(float(ed.options["depth"]) == 5.0, "a row with a backwards unused depth loads it as 5 mm")
	tool.handle_option(ed, "ext_end_distance")
	body = tool.patch_body(tool.request(ed))
	_check(body["start_distance"] == -5.0 and body["end_distance"] == 0.0, "...and To depth sends a span the server takes (%s)" % str(body))
	ed.editing = {}
	ed.reset_feature_picks()

	# --- A direction along a body edge (brief G): the laser finds the edge, a curved one is refused, nearer lines and axes still win
	table.manager.deactivate()
	rig.fake.api_features = ALL.duplicate()
	rig.fake.track_rows = true
	rig.fake.profile_answer = {}
	await rig.draw_rectangle()
	table.manager.activate("extrude")
	await rig.frames(8)
	ed.options["ext_thin"] = false
	ed.options["depth"] = 10.0
	await ed.schedule_preview()
	var previewed: String = ed.preview_feature_id
	_check(previewed != "" and ed.preview.is_showing(), "a new Extrude has its preview up")
	tool.handle_option(ed, "ext_along")
	await rig.frames(8)
	_check(ed.state == "pick_extrude" and ed.picks.edges_offered(), "Direction offers the part's edges")
	_check(ed.preview_feature_id == "" and not ed.preview.is_showing() and not rig.fake.calls.filter(func(c): return str(c[0]) == "DELETE /document/parts/%s/features/%s" % [ed.part_id, previewed]).is_empty(), "...with the preview and its feature put away")
	_check(table.status().contains("straight edge") and table.status().contains("line of a finished sketch") and table.status().contains("axis of the Origin"), "...and names the three kinds (%s)" % table.status())
	ed.schedule_preview()
	await rig.frames(4)
	_check(ed.preview_feature_id == "", "...a changed setting does not bring the preview back while the pick runs")
	var straight: Array = _edge(table, "body_box")
	var kinds: Dictionary = table.table_copy.get_meta("topology")["body_box"]["edge_kinds"]
	kinds[straight[0]] = "circle" # (the part on the table is the box: one of its edges stands in for a curved one)
	await _aim_at(rig, straight[1])
	await rig.pull()
	_check(ed.state == "pick_extrude" and not ed.options.has("ext_along") and table.status().contains("curved"), "a curved edge is not taken, and the status line says so (%s)" % table.status())
	kinds[straight[0]] = "line"
	await _aim_at(rig, straight[1])
	_check(str(ed._hover_face.get("kind", "")) == "edge" and int(ed._hover_face.get("index", -1)) == straight[0], "the laser finds the box's straight edge (%s)" % str(ed._hover_face.get("key", "")))

	# a sketch line nearer than the edge wins; one behind it does not
	var out_of_top := Vector3(0, 0, 1)
	for case in [[2.0, "curve"], [-2.0, "edge"]]:
		var at: Vector3 = straight[1] + out_of_top * float(case[0])
		ed.sketch_picks.sketches["S0"] = {"included": true}
		ed.sketch_picks.curves.assign([{"kind": "curve", "sketch_feature_id": "S0", "sketch_id": "SK0", "entity_type": "line", "entity_id": "L1", "key": "S0:L1",
			"points": PackedVector3Array([at - straight[2], at + straight[2]])}])
		await _aim_at(rig, straight[1])
		_check(str(ed._hover_face.get("kind", "")) == case[1], "a sketch line %s the edge: the %s is taken (%s)" % ["in front of" if float(case[0]) > 0.0 else "behind", case[1], str(ed._hover_face.get("key", ""))])
	# a line on the face itself, beside the edge: the one nearer the laser's spot wins, seen from either side
	var copy: Node3D = table.table_copy
	var per_metre: float = 1.0 / copy.global_transform.basis.get_scale().x # mm per world metre
	var inward: Vector3 = (_middle(table, straight[1]) - straight[1]).normalized()
	var on_top: Vector3 = straight[1] + inward * 0.004 * per_metre
	ed.sketch_picks.curves.assign([{"kind": "curve", "sketch_feature_id": "S0", "sketch_id": "SK0", "entity_type": "line", "entity_id": "L1", "key": "S0:L1",
		"points": PackedVector3Array([on_top - straight[2], on_top + straight[2]])}])
	for case in [[0.0026, "curve"], [0.0008, "edge"]]:
		for tilt in [1.0, -1.0]:
			var world: Vector3 = copy.global_transform * (straight[1] + inward * float(case[0]) * per_metre)
			var lean: Vector3 = (copy.global_transform.basis * (Vector3(0, 0, 1) + inward * float(tilt))).normalized()
			await rig.aim(world + lean * 0.3, world)
			_check(str(ed._hover_face.get("kind", "")) == case[1], "%.1f mm in from the edge, a line on the face 4 mm in: the %s is taken, leaning %s (%s)" % [float(case[0]) * 1000.0, case[1], "in" if float(tilt) > 0.0 else "out", str(ed._hover_face.get("key", ""))])
	# one that only meets the face (standing out of it, as the Z axis does on a top face) goes by depth, however far from the laser's spot it pierces
	var edge := {"kind": "edge", "body_id": "body_box", "index": straight[0], "distance": 0.3,
		"point": copy.global_transform * (straight[1] as Vector3), "normal": copy.global_transform.basis.z.normalized()}
	var standing := PackedVector3Array([on_top, on_top + Vector3(0, 0, 50)])
	var lying := PackedVector3Array([on_top - straight[2], on_top + straight[2]])
	_check(not ed._edge_beats(edge, standing, 0.2) and ed._edge_beats(edge, standing, 0.4) and ed._edge_beats(edge, lying, 0.2), "a line standing out of the face loses to the edge only when it is farther; one lying on it is compared on the face")
	ed.sketch_picks.curves.clear()
	await _aim_at(rig, straight[1])
	await rig.pull()
	await rig.frames(8)
	var wanted := {"edge_ref": PartFeatures.edge_ref("body_box", straight[0])}
	req = tool.request(ed)
	_check(ed.state != "pick_extrude" and req["ok"] and req["body"].get("direction_ref") == wanted, "a pull takes it as direction_ref (%s)" % str(req.get("body", req)))
	_check(_opt(tool.options(ed), "ext_along")["text"] == "Direction: edge" and table.status().contains("along the picked edge"), "...the button and the status say edge (%s)" % table.status())
	_check(ed.preview_feature_id != "" and ed.preview.is_showing(), "...and the preview comes back")
	tool.handle_option(ed, "ext_along")
	await rig.frames(8)
	tool.handle_option(ed, "ext_along")
	await rig.frames(8)
	_check(ed.state != "pick_extrude" and ed.options["ext_along"] == wanted and ed.preview.is_showing(), "Direction pressed twice leaves the pick, the edge kept and the preview back")
	rig.fake.slow_frames = 6
	ed.schedule_preview() # (not waited for: it is in flight while the pick is entered and left)
	tool.handle_option(ed, "ext_along")
	await rig.frames(1)
	tool.handle_option(ed, "ext_along")
	await rig.frames(60)
	rig.fake.slow_frames = 0
	_check(ed.state != "pick_extrude" and ed.preview_feature_id != "" and ed.preview.is_showing(), "left again while a preview was in flight, the preview stays")
	table.manager.deactivate()
	await rig.frames(4)
	ed.end_sketch()
	await rig.frames(4)

	# An Edit: the part is shown as it was before the Extrude, and rolled forward after
	var edited := {"type": "extrude", "id": "E9", "sketch_feature_id": "S9", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 5.0, "target_body_ids": []}
	rig.fake.track_rows = false
	rig.fake.feature_rows[ed.part_id] = [{"type": "sketch", "id": "S9", "sketch_id": "SK9"}, edited]
	rig.fake.filtered_mesh_bytes = rig.fake.mesh_bytes
	await table.build.reload()
	await ed.begin_tool_edit("E9")
	await rig.frames(8)
	rig.fake.calls.clear()
	tool.handle_option(ed, "ext_along")
	await rig.frames(12)
	_check(ed.state == "pick_extrude" and table.build.rollback_to == "S9" and not rig.calls_to("rollback_excluded_feature_ids=E9").is_empty(), "an Edit's Direction shows the part as it was before the Extrude")
	straight = _edge(table, "body_box")
	table.build.rollback_to = "" # as Roll forward in the Build tree does during the pick
	_check(not ed.picks.edges_offered(), "...rolled forward again during the pick, no edge is offered")
	table.build.rollback_to = "S9"
	var shown_mesh: Mesh = table.table_copy.mesh
	table.table_copy.mesh = shown_mesh.duplicate() # as when another shape arrives (the bar itself moves before its mesh does)
	_check(not ed.picks.edges_offered(), "...nor on a mesh the pick did not begin with")
	table.table_copy.mesh = shown_mesh
	await _aim_at(rig, straight[1])
	await rig.pull()
	await rig.frames(12)
	_check(table.build.rollback_to == "" and tool.patch_body(tool.request(ed)).get("direction_ref") == {"edge_ref": PartFeatures.edge_ref("body_box", straight[0])}, "...the edge is taken and the part rolled forward")

	# A backend that can't roll back: no edges, lines and axes still
	table.build.view_filters_ok = false
	ed.options["ext_along"] = {}
	tool.handle_option(ed, "ext_along")
	await rig.frames(8)
	_check(ed.state == "pick_extrude" and not ed.picks.edges_offered() and table.status().contains("an edge can't be picked"), "without the rolled-back part no edge is offered, and it says so (%s)" % table.status())
	await _aim_at(rig, straight[1])
	_check(str(ed._hover_face.get("kind", "")) != "edge", "...the laser does not find one")
	ed._hover_face = ed._origin_entity("y")
	await ed.picks.pick()
	await rig.frames(4)
	_check(ed.options["ext_along"] == {"fixed_axis": "y"}, "...an axis is taken as before")
	tool.handle_option(ed, "ext_along")
	await rig.frames(4)
	tool.handle_option(ed, "ext_along")
	await rig.frames(4)
	_check(ed.state != "pick_extrude", "...and Direction pressed again leaves the pick")
	ed._hover_face = {}
	table.build.view_filters_ok = true
	table.manager.deactivate()
	rig.fake.feature_rows[ed.part_id] = []
	await table.build.reload()
	await rig.frames(4)

	# --- Sweep: thin, open, and an Edit that keeps a path made of a body edge
	var sweep = ed.tools["sweep"]
	ed.options["boss"] = true
	var sweep_row := {"type": "sweep", "id": "W1", "sketch_feature_id": "S9", "mode": "boss", "target_body_ids": [], "thickness": 1.5, "thickness_direction": "symmetric", "profile_refs": [],
		"path_refs": [{"sketch_id": null, "entity_type": null, "entity_id": null, "edge_ref": {"body_id": "B", "shape_type": "edge", "index": 2}, "curve_feature_id": null}]}
	sweep.load_from_row(ed, sweep_row)
	ed.editing = {"id": "W1", "type": "sweep", "original": sweep_row}
	req = sweep.request(ed)
	body = sweep.patch_body(req)
	_check(req["ok"] and body["thickness"] == 1.5 and body["thickness_direction"] == "symmetric" and body["path_refs"] == [{"edge_ref": {"body_id": "B", "shape_type": "edge", "index": 2}}], "a Sweep Edit keeps its thin wall and a path edge the flat app picked (%s)" % str(body))
	_check(sweep.summary(sweep_row, []) == "Boss along 1 path line(s), thin 1.5 mm", "...and its Build row says so (%s)" % sweep.summary(sweep_row, []))
	sweep.handle_option(ed, "sw_thin")
	_check(sweep.patch_body(sweep.request(ed))["thickness"] == null, "Thin off sends thickness: null")
	ed.picks.info = {"sketch_id": "SK9", "loops": [], "open_chain": true}
	table.build.features = [{"id": "S9", "type": "sketch", "sketch_id": "SK9"}]
	list = sweep.options(ed)
	_check(_opt(list, "sw_thin")["pressed"] and _opt(list, "sw_thin")["disabled"] and _opt(list, "sw_dir_outward")["text"] == "Side 1" and _opt(list, "sw_dir_symmetric")["text"] == "Both sides", "a Sweep of an open line: thin locked on, Side 1 / Side 2 / Both sides")
	rig.fake.api_features = []
	_check(_opt(sweep.options(ed), "sw_thin").is_empty(), "a backend without sweep.thin shows no wall")
	ed.editing = {}
	ed.curve_picks = []

	# --- Words: warnings and errors
	var warned := BuildTree.summary([{"type": "extrude", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 5.0, "warnings": ["extrude_end_lost: The face it stopped at is gone."]}], 0)
	_check(warned == "Left out: The face it stopped at is gone. (Boss 5 mm)", "an Extrude the server leaves out says so on its Build row (%s)" % warned)
	var through := BuildTree.summary([{"type": "extrude", "extrude_type": "cut", "end_type": "through_all", "end_side": "both"}], 0)
	_check(through == "Cut through all, both ways", "...through all reads so (%s)" % through)
	var api := CadApi.new()
	var said: String = api.error_text({"detail": {"type": "thin_extrude_failed", "reason": "too_thick"}})
	_check(PartFeatures._plain(said).contains("too thick"), "a wall's failure reaches the status line in words (%s)" % said)
	_check(PartFeatures._plain(api.error_text({"detail": {"type": "up_to_face_misses"}})).contains("doesn't cover"), "...and a face that misses")
	api.free()

	print("SMOKE PASSED" if failures == 0 else "SMOKE FAILED (%d)" % failures)
	quit(0 if failures == 0 else 1)
