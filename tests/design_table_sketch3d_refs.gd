extends "res://tests/design_table_sketch3d.gd"
## The lines and points of a closed 3D sketch in the design table's other tools, picked with the laser, with the fake backend: the path of Sweep, a guide of Loft, the
## axis of Revolve, Pattern and Move Body, the direction of Extrude, Pattern and Move Face, and the points of Plane. What each sends, what an edit shows and keeps, what is
## refused in words, the used sketch that hides, and what is said when it is deleted or changed. godot --headless --path . --script res://tests/design_table_sketch3d_refs.gd

const Visibility := preload("res://scripts/design_table/visibility.gd")
const AsPicks := preload("res://scripts/design_table/sketch3d/as_picks.gd")
const PartFeatures := preload("res://scripts/design_table/part_features.gd")
const CadApi := preload("res://scripts/design_table/cad_api.gd")
const TUBE := "tube"
const LAST := "/document/parts/PART_BOX/"

var sketch := "" ## the 2D one: a closed shape on XY
var side := 0.0 ## the x of the tube, beside the part


static func with_nulls(ref: Dictionary, keys: Array) -> Dictionary:
	## A reference as the server answers it: every kind is there.
	var out := {}
	for k in keys:
		out[k] = null
	out.merge(ref, true)
	return out


static func as_path(line: String) -> Dictionary:
	return with_nulls({"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": line}, ["sketch_id", "entity_type", "entity_id", "edge_ref", "curve_feature_id"])


static func ref(entity: String, type := "line") -> Dictionary:
	return {"sketch_3d_ref": {"feature_id": TUBE, "entity_type": type, "entity_id": entity}}


static func as_axis(line: String) -> Dictionary:
	return with_nulls(ref(line), ["edge_ref", "face_ref", "sketch_line_ref", "fixed_axis"])


func tube() -> Portal.State:
	## Up and over, with a bend between them, one on the ground beside it (in XY) and one going on from there, out of it.
	var state := Portal.loose({"a": [side, 0, 20], "b": [side, 0, 90], "c": [side, 60, 90], "d": [side, 80, 0], "e": [side + 40, 80, 0], "f": [side + 60, 80, 50]},
		[["a", "b"], ["b", "c"], ["d", "e"], ["e", "f"]])
	return state.with({"bends": [{"point_id": "b", "radius": 15.0}]})


func rows() -> Array:
	return rig.fake.feature_rows["PART_BOX"]


func row_of(id: String) -> Dictionary:
	return rows().filter(func(r: Dictionary) -> bool: return r["id"] == id)[0]


func show_all() -> void:
	## Only the two sketches, both shown.
	rig.table.manager.deactivate()
	await rig.frames(2)
	rig.ed.feature_stack.clear()
	rig.fake.feature_rows["PART_BOX"] = rows().filter(func(r: Dictionary) -> bool: return r["id"] in [sketch, TUBE])
	await rig.table.build.reload()
	for id in [sketch, TUBE]:
		if rig.table.build.is_hidden(id):
			await rig.table.build.toggle_hidden(id)
	await rig.frames(4)


func pull_on(mm: Array, on := "line") -> void:
	## Beside its middle there may be something else: a third along is as good.
	await laser_to(mm, 0.4)
	if rig.ed._hover_face.get("in_3d", false) != true:
		print("  (the laser is on no %s at %s: %s)" % [on, mm, rig.ed._hover_face.get("key", "")])
	await rig.pull()
	await rig.frames(2)


func pull_line(id: String) -> void:
	var at := {"ab": [side, 0, 45], "bc": [side, 40, 90], "de": [side + 20, 80, 0], "ef": [side + 50, 80, 25]}
	await pull_on(at[id])


func pick_profile() -> void:
	rig.ed._hover_face = rig.ed.rest_sketches.candidates().filter(func(c: Dictionary) -> bool: return c["sketch_feature_id"] == sketch)[0].duplicate()
	rig.ed._pick_sketch()
	await rig.frames(4)


func last_sent(route: String) -> Dictionary:
	var sent: Array = rig.fake.calls.filter(func(c: Array) -> bool: return c[0].contains(LAST + route) and not c[0].begins_with("DELETE"))
	return sent.back()[1] if not sent.is_empty() else {}


func lit() -> int:
	## How many lines are lit as picked.
	return rig.ed.highlight.set_nodes().filter(func(n: Node) -> bool: return n.get_meta("highlight_kind") == "edge").size()


func said_no(tool: String, what := "line") -> bool:
	return rig.table.status() == "%s does not take a %s of a 3D sketch here." % [tool, what]


func request() -> Dictionary:
	return rig.ed.tools[rig.table.active_tool].request(rig.ed)


func use(tool: String) -> void:
	rig.table.manager.activate(tool)
	await rig.frames(5)


func _init() -> void:
	pure()
	rig = Rig.new()
	await rig.boot(self)
	ts = rig.ed.sketch3d
	rig.fake.track_rows = true
	rig.fake.filtered_mesh_bytes = rig.fake.mesh_bytes
	rig.fake.api_features = ["sketch_3d", "extrude.ends", "extrude.direction"]
	await rig.ed.load_server_features()
	rig.ed.preview_enabled = false
	side = rig.table.table_copy.get_aabb().end.x + 30.0
	await rig.draw_rectangle()
	sketch = rig.ed.session.feature_id
	rig.fake.sketch_plane = "XY"
	rig.fake.feature_rows["PART_BOX"] = [{"id": sketch, "type": "sketch", "sketch_id": rig.ed.session.sketch_id, "plane_feature_id": null}, {"id": TUBE, "type": "sketch_3d", "state": tube().to_json(), "warnings": []}]
	rig.main.visibility_ruled_parts.append("PART_BOX")
	await rig.table.build.reload()
	rig.table.manager.deactivate()
	rig.ed.end_sketch()
	await rig.frames(6)
	say("the lines and the points of a closed 3D sketch are there for the tools", rig.ed.rest_sketches_3d.lines.size() == 4 and rig.ed.rest_sketches_3d.points.size() == 6)
	await sweep()
	await loft()
	await revolve()
	await pattern()
	await move_body()
	await move_face()
	await extrude()
	await plane()
	await not_taken()
	await deleted()
	await changed()
	await in_the_way()
	await lost_elsewhere()
	await redone()
	quit()


# --- Without a table.

func pure() -> void:
	side = 100.0
	var row := {"id": TUBE, "type": "sketch_3d", "state": tube().to_json()}
	var lines := AsPicks.lines_of(row)
	say("a line with a bend at its end is picked along its half of the arc", lines[0]["points"].size() > 4 and lines[0]["points"][0].is_equal_approx(Vector3(100, 0, 20)) and lines[2]["points"].size() == 2)
	say("...and its ends are where its points are", lines[0]["ends"] == PackedVector3Array([Vector3(100, 0, 20), Vector3(100, 0, 90)]))
	var at_origin := Portal.loose({"p": [0, 0, 50]}, [["origin", "p"]])
	say("the origin is a point of the sketch when a line ends there", AsPicks.points_of({"id": TUBE, "type": "sketch_3d", "state": at_origin.to_json()}).size() == 2)
	say("a row with no sketch in it has neither", AsPicks.lines_of({"id": TUBE, "type": "sketch_3d"}).is_empty() and AsPicks.points_of({"id": "x", "type": "extrude"}).is_empty())
	say("a reference is found again, as a path or an axis names it", AsPicks.line_of(as_path("bc"), [row]).has("points") and AsPicks.line_of(as_axis("bc"), [row]) == AsPicks.line_of(as_path("bc"), [row]))
	var gone := AsPicks.line_of(as_path("zz"), [row])
	say("...one whose line is gone is kept, without its places", gone["ref"] == {"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "zz"} and not gone.has("points"))
	say("...and a 2D one is not of a 3D sketch", AsPicks.line_of(with_nulls({"sketch_id": "s", "entity_type": "line", "entity_id": "l"}, ["edge_ref", "sketch_3d_feature_id", "sketch_3d_line_id"])).is_empty())
	# what the server's own answers hold: every kind of reference as a key, the unused ones null
	var features := [{"id": "s1", "type": "sketch", "sketch_id": "own"}, row,
		{"id": "sw", "type": "sweep", "sketch_feature_id": "s1", "path_refs": [as_path("ab"), with_nulls({"edge_ref": {"body_id": "b"}}, ["sketch_id", "sketch_3d_feature_id"])]},
		{"id": "lo", "type": "loft", "sections": [], "guide_curves": [[as_path("bc")], [with_nulls({"sketch_id": "own"}, ["sketch_3d_feature_id"])]]},
		{"id": "pa", "type": "pattern", "axis": as_axis("ab")}]
	say("a path and a guide in a 3D sketch use it up, as in a 2D one", Visibility.seed_causes(features) == {"s1": ["sw", "lo"], TUBE: ["sw", "lo"]})
	say("...an axis does not", Visibility.seeds_of_feature(features, "pa").is_empty())
	say("a line in a sloping plane many metres from the origin is in it, one a millimetre off is not", sloping(0.0) and not sloping(1.0))
	say("Revolve's axis is told apart from a 2D line's", PartFeatures.axis_of("own", PartFeatures.axis_3d(TUBE, "a:b")) == ref("a:b") and PartFeatures.axis_of("own", "l1").has("sketch_line_ref"))


func sloping(off: float) -> bool:
	var n := Vector3(1, 2, 3).normalized()
	var u := n.cross(Vector3.UP).normalized()
	var origin := Vector3(28123.4, -27012.3, 39034.5)
	var plane := {"origin": origin, "n": n}
	return range(50).all(func(i: int) -> bool: return AsPicks.in_plane({"ends": PackedVector3Array([origin + u * (37.7 * i) + n * off, origin + n.cross(u) * (91.3 * i) + n * off])}, plane))


# --- The tools.

func sweep() -> void:
	await use("sweep")
	await pull_line("ab")
	say("a 3D sketch is no profile, and Sweep says so", said_no("Sweep") and rig.ed.seed_sketch == "")
	await pick_profile()
	await pull_line("ab")
	say("a line of a 3D sketch is picked for the path", rig.ed.curve_picks.size() == 1 and rig.ed.curve_picks[0]["entity_id"] == "ab")
	await pull_line("bc")
	say("...and the next, round a bend; both are lit", rig.ed.curve_picks.size() == 2 and lit() == 2)
	say("...the path names them as the server wants it", request()["body"]["path_refs"] == [{"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "ab"}, {"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "bc"}])
	await pull_line("bc")
	say("a second pull takes it out again", rig.ed.curve_picks.size() == 1)
	await pull_line("bc")
	await rig.ed.apply_feature()
	await rig.frames(6)
	var id: String = rows().back()["id"]
	say("Apply makes the sweep, and the 3D sketch hides as the profile does", rows().back()["type"] == "sweep" and rig.table.build.is_hidden(TUBE) and rig.table.build.is_hidden(sketch))
	say("...the row says why", rig.table.build.auto_note(TUBE) == "seed of Sweep 1")
	# as the server answers it
	row_of(id)["path_refs"] = [as_path("ab"), as_path("bc")]
	rows().append({"id": "later", "type": "sketch_3d", "state": tube().to_json(), "warnings": []})
	await rig.table.build.reload()
	await rig.ed.begin_tool_edit(id)
	await rig.frames(6)
	say("Edit shows the two lines picked", rig.ed.curve_picks.size() == 2 and lit() == 2 and rig.table.props.option_button("apply").text.contains("2 path lines"))
	say("...they can be picked although the sketch is hidden, but not those of a later sketch", rig.ed.sketch_picks.curves.any(func(c: Dictionary) -> bool: return c["sketch_feature_id"] == TUBE)
			and not rig.ed.sketch_picks.curves.any(func(c: Dictionary) -> bool: return c["sketch_feature_id"] == "later"))
	await pull_line("bc")
	say("...a pull on one of them takes it out", rig.ed.curve_picks.size() == 1)
	await pull_line("bc")
	await rig.ed.apply_feature()
	await rig.frames(4)
	say("...and Apply sends both", last_sent("sweep-features/" + id)["path_refs"] == [{"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "ab"}, {"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "bc"}])
	await show_all()


func loft() -> void:
	await use("loft")
	await pull_line("ab")
	say("Loft takes no line of a 3D sketch as a section", said_no("Loft") and rig.ed.seed_sketches.is_empty())
	rig.ed.start_guide_pick()
	await rig.frames(5)
	await pull_line("ab")
	await pull_line("bc")
	rig.ed.finish_guide_pick(true)
	await rig.frames(3)
	var guide := [{"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "ab"}, {"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "bc"}]
	say("...but as a guide", rig.ed.guide_refs() == [guide])
	await show_all()
	rows().append({"id": "lo", "type": "loft", "mode": "boss", "ruled": false, "sections": [{"sketch_feature_id": sketch}, {"sketch_feature_id": "s2"}], "guide_curves": [[as_path("ab"), as_path("bc")]], "target_body_ids": []})
	await rig.table.build.reload()
	await rig.ed.begin_tool_edit("lo")
	await rig.frames(6)
	say("Edit shows the guide and keeps it", rig.ed.guides.size() == 1 and lit() == 2 and request()["body"]["guide_curves"] == [guide])
	await pull_line("ab")
	say("...and still takes no section from it", said_no("Loft") and rig.ed.curve_picks.size() == 2)
	await show_all()


func revolve() -> void:
	await use("revolve")
	await pull_line("de")
	say("Revolve takes no profile from a 3D sketch", said_no("Revolve"))
	await pick_profile()
	await pull_line("ef")
	say("an axis out of the plane of the sketch is refused in words, and nothing is sent", rig.table.status() == "The axis must lie in the plane of the sketch. Pick another one." and rig.ed.revolve_axis == "")
	await pull_line("de")
	say("a line of a 3D sketch in that plane is the axis", request()["body"]["axis"] == ref("de") and lit() == 5)
	say("...the Selected list says so", rig.table.props.selection_text().contains("a line of a 3D sketch, set"))
	await pull_line("de")
	say("...a second pull lets it go", rig.ed.revolve_axis == "")
	await pull_line("de")
	await rig.ed.apply_feature()
	await rig.frames(5)
	say("...and Apply sends it; the sketch stays in view, as a 2D one with an axis does", last_sent("revolve-features")["axis"] == ref("de") and not rig.table.build.is_hidden(TUBE))
	await show_all()


func body_picked() -> void:
	rig.ed.bodies = [{"kind": "body", "body_id": "body_box", "index": -1, "key": "solid:body_box"}]


func pattern() -> void:
	await use("pattern")
	body_picked()
	await rig.ed.on_option("pat_circ")
	await rig.frames(5)
	await pull_line("ab")
	say("a circular pattern goes round a line of a 3D sketch", request()["body"].get("axis") == ref("ab"))
	await rig.ed.on_option("pat_rect")
	await rig.ed.on_option("pat_dir1_line")
	say("...and a rectangular one along it", request()["body"].get("direction_1") == ref("ab"))
	await show_all()
	rows().append_array([{"id": "round", "type": "pattern", "pattern_type": "circular", "source_body_ids": ["body_box"], "axis": as_axis("bc"), "count_angular": 4, "angle_total": 360.0},
		{"id": "along", "type": "pattern", "pattern_type": "rectangular", "source_body_ids": ["body_box"], "direction_1": as_axis("ab"), "count_1": 3, "spacing_1": 20.0, "direction_2": as_axis("bc"), "count_2": 2, "spacing_2": 5.0}])
	await rig.table.build.reload()
	await rig.ed.begin_tool_edit("round")
	await rig.frames(4)
	say("Edit of a pattern round one shows it and keeps it", lit() == 1 and request()["body"]["axis"] == ref("bc"))
	rig.table.manager.deactivate()
	await rig.frames(3)
	await rig.ed.begin_tool_edit("along")
	await rig.frames(4)
	say("...and of one along two", lit() == 1 and request()["body"]["direction_1"] == ref("ab") and request()["body"]["direction_2"] == ref("bc"))
	say("the rows say it in words", rig.ed.tools["pattern"].summary(row_of("round"), []).contains("about a line of a 3D sketch") and rig.ed.tools["pattern"].summary(row_of("along"), []).contains("along a line of a 3D sketch"))
	await show_all()


func move_body() -> void:
	await use("move_body")
	body_picked()
	await rig.ed.on_option("mb_rot_pick")
	say("Pick axis asks for a line of a 3D sketch too", rig.table.status().contains("or a line of a 3D sketch"))
	await pull_line("ab")
	rig.ed.options["mb_rot_angle"] = 30.0
	say("Move Body turns about it", request()["body"].get("rotation_axis") == ref("ab") and rig.ed.state == "pick_bodies" and lit() == 1)
	say("...the panel shows it picked", rig.table.props.option_ids().has("mb_rot_line") and rig.table.props.option_ids().has("mb_rot_none"))
	await rig.ed.on_option("mb_rot_none")
	say("...and No turn lets it go", (rig.ed.options["mb_rot_kept"] as Dictionary).is_empty() and lit() == 0 and not rig.table.props.option_ids().has("mb_rot_line"))
	await show_all()
	rows().append({"id": "mb", "type": "move_body", "body_id": "body_box", "delta": [0, 0, 0], "rotation_axis": as_axis("ab"), "rotation_angle_degrees": 45.0, "make_copy": false})
	await rig.table.build.reload()
	await rig.ed.begin_tool_edit("mb")
	await rig.frames(4)
	say("Edit shows it and keeps it", rig.table.props.option_ids().has("mb_rot_line") and lit() == 1 and request()["body"]["rotation_axis"] == ref("ab"))
	say("...and the row says it", rig.ed.tools["move_body"].summary(row_of("mb"), []).contains("about a line of a 3D sketch"))
	await show_all()


func move_face() -> void:
	await use("move_face")
	var top := rig.top_face()
	rig.ed._hover_face = {"kind": "face", "body_id": top["body_id"], "index": top["index"], "key": "%s:%d" % [top["body_id"], top["index"]]}
	rig.ed._toggle_face()
	await rig.ed.on_option("mf_pick_axis")
	await pull_line("ef")
	say("Move Face goes along it", request()["body"].get("direction_ref") == ref("ef") and rig.ed.faces.size() == 1)
	say("...the line and the face are lit", rig.ed.highlight.set_nodes().size() == 2 and rig.table.props.option_button("mf_odd").text == "Along: 3D sketch line")
	await rig.ed.on_option("mf_dir_normal")
	say("...Use normals lets it go", request()["body"].has("offset_distance") and lit() == 0)
	await show_all()
	rows().append({"id": "mf", "type": "move_face", "face_refs": [{"body_id": top["body_id"], "index": top["index"]}], "direction_ref": as_axis("ef"), "direction_distance": 4.0})
	await rig.table.build.reload()
	await rig.ed.begin_tool_edit("mf")
	await rig.frames(4)
	say("Edit shows it and keeps it", lit() == 1 and request()["body"]["direction_ref"] == ref("ef"))
	say("...and the row says it", rig.ed.tools["move_face"].summary(row_of("mf"), []).contains("along a line of a 3D sketch"))
	await show_all()


func extrude() -> void:
	await use("extrude")
	await pull_line("ab")
	say("Extrude takes no profile from a 3D sketch", said_no("Extrude"))
	await pick_profile()
	await rig.ed.on_option("ext_along")
	await rig.frames(8)
	await pull_line("ef")
	await rig.frames(4)
	say("Extrude runs along it", rig.ed.options.get("ext_along") == ref("ef") and request()["body"].get("direction_ref") == ref("ef"))
	say("...the panel says so, and it is lit with the profile", rig.table.props.option_button("ext_along").text == "Direction: 3D sketch line" and lit() == 5)
	await show_all()
	rows().append({"id": "ex", "type": "extrude", "sketch_feature_id": sketch, "extrude_type": "boss", "start_distance": 0.0, "end_distance": 10.0, "direction_ref": as_axis("ef"), "target_body_ids": []})
	await rig.table.build.reload()
	await rig.ed.begin_tool_edit("ex")
	await rig.frames(5)
	say("Edit shows it and keeps it", rig.table.props.option_button("ext_along").text == "Direction: 3D sketch line" and lit() >= 1 and request()["body"]["direction_ref"] == ref("ef"))
	await show_all()


func plane() -> void:
	await use("create_plane")
	await rig.ed.on_option("pl_m_points")
	for at in [[side, 0, 20], [side, 60, 90], [side + 40, 80, 0]]:
		await pull_on(at, "point")
	say("three points of a 3D sketch are lit and make a plane", rig.ed.vertices.size() == 3 and rig.ed.highlight.set_nodes().size() == 3 and rig.table.status().contains("Make plane"))
	say("...named as the server wants them", request()["body"]["point_refs"] == [ref("a", "point"), ref("c", "point"), ref("e", "point")])
	await rig.ed.on_option("pl_m_vertex")
	rig.ed.set_pick_mode("vertices")
	await pull_on([side, 0, 20], "point")
	say("a plane through one corner takes none, and says so", said_no("Plane", "point") and rig.ed.vertices.is_empty())
	await rig.ed.on_option("pl_m_edge")
	await pull_no()
	say("...nor a line to stand square to", said_no("Plane"))
	await show_all()


func pull_no() -> void:
	## On a line, along Y, so that none of the three planes is behind it: those are taken.
	await rig.aim(world([side + 50, 30, 25]), world([side + 50, 80, 25]))
	await rig.pull()


func not_taken() -> void:
	for one in [["split", "Split"], ["fillet", "Fillet"], ["mirror", "Mirror"]]:
		await use(one[0])
		if one[0] == "split":
			body_picked()
			await rig.ed.on_option("slot_plane")
		await pull_no()
		say("%s says that it takes no line of a 3D sketch" % one[1], said_no(one[1]))
	rig.table.manager.deactivate()
	await rig.frames(3)
	rig.table.set_status("")
	await pull_no()
	say("with no tool nothing is said", not rig.table.status().contains("3D sketch here"))


# --- A sketch that is used, deleted or changed.

func users() -> void:
	## A sweep, a revolve and a pattern that use it.
	await show_all()
	rows().append_array([{"id": "sw", "type": "sweep", "sketch_feature_id": sketch, "mode": "boss", "path_refs": [as_path("ab"), as_path("bc")], "target_body_ids": [], "warnings": []},
		{"id": "re", "type": "revolve", "sketch_feature_id": sketch, "mode": "boss", "angle": 90.0, "axis": as_axis("de"), "target_body_ids": []},
		{"id": "pa", "type": "pattern", "pattern_type": "circular", "source_body_ids": ["body_box"], "axis": as_axis("ab"), "count_angular": 4, "angle_total": 360.0}])
	await rig.table.build.reload()
	await rig.frames(3)


func deleted() -> void:
	await users()
	var b = rig.table.build
	b.select(TUBE)
	await b.delete_selected()
	say("the first Delete of a used sketch names all that would go with it", rig.table.status() == "Sure? Deleting 3D Sketch 1 also removes Sweep 1, Revolve 1, Pattern 1. This can't be undone. Press Delete again.")
	rig.table.manager.activate("extrude")
	rig.table.manager.deactivate()
	b.delete_armed_id = ""
	b.select(sketch)
	rig.fake.also_go = ["pa"]
	await b.delete_selected()
	say("...as the server knows it", rig.table.status().contains("also removes Sweep 1, Revolve 1, Pattern 1."))
	b.delete_armed_id = ""
	rig.fake.also_go = []
	rig.fake.cascade_preview = false
	b.select(TUBE)
	await b.delete_selected()
	say("...and with a server that can not say, as the table knows it", rig.table.status().contains("also removes Sweep 1, Revolve 1, Pattern 1.") and b.armed(TUBE))
	rig.fake.cascade_preview = true
	await b.delete_selected()
	await rig.frames(4)
	say("the second deletes them", rows().map(func(r: Dictionary) -> String: return r["id"]) == [sketch])
	rows().append({"id": TUBE, "type": "sketch_3d", "state": tube().to_json(), "warnings": []})
	await b.reload()


func detail_of(id: String) -> String:
	## What the BUILD tree's bar says of it.
	var tree = rig.table.tree
	var i: int = rig.table.build.index_of(id)
	return tree._build_detail({"kind": "feature", "key": "#feature:" + id, "state": "lost_reference", "hidden": false, "label": rig.table.build.names[i]})


func changed() -> void:
	await users()
	# the line `bc` was deleted from the sketch: what the server says of the two that used it, and of a plane on a point that went
	var state := tube()
	row_of(TUBE)["state"] = state.with({"lines": state.lines.filter(func(l: Dictionary) -> bool: return l["id"] != "bc")}).to_json()
	row_of("sw").merge({"has_lost_reference": true, "lost_references": ["path_refs[1].sketch_3d_ref"], "warnings": ["missing_reference: The face, plane or edge it uses is lost, so this Sweep is left out."]}, true)
	await rig.table.build.reload()
	await rig.frames(3)
	say("a used line that went is said at once, with the way out", rig.table.status() == "Build tree: Sweep 1: lost reference. Edit it to re-select.")
	say("...the row says that the Sweep is left out, and why", detail_of("sw").begins_with("Left out: ") and detail_of("sw").ends_with("lost reference: edit it to re-select"))
	row_of("re").merge({"has_lost_reference": true, "lost_references": ["axis.sketch_3d_ref"]}, true)
	await rig.table.build.reload()
	say("...one whose tool does not open here says where it can be", detail_of("re").ends_with("lost reference: re-select it in the flat app, or delete it"))
	await rig.ed.begin_tool_edit("sw")
	await rig.frames(5)
	say("Edit says that the line is gone and keeps the other", rig.table.status().contains("A line it used is not in the 3D sketch any more. Pick another one in its place") and rig.ed.curve_picks.size() == 2 and lit() == 1)
	await pull_line("de")
	say("...the next one picked takes its place", request()["body"]["path_refs"] == [{"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "ab"}, {"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": "de"}] and lit() == 2)
	var answer := {"detail": {"type": "missing_reference", "feature_id": TUBE, "entity_type": "line", "entity_id": "bc"}}
	say("a server that refuses it is put in words", PartFeatures._plain(CadApi.error_text(answer)) == "A line of a 3D sketch it needs isn't there any more.")
	answer = {"detail": {"type": "missing_reference", "sketch_id": "s", "entity_type": "line", "entity_id": "l"}}
	say("...a line of a 2D sketch is not said to be of a 3D one", not PartFeatures._plain(CadApi.error_text(answer)).contains("3D"))
	answer = {"detail": {"type": "invalid_axis_ref", "reason": "axis_not_in_sketch_plane"}}
	say("...and an axis that is not in the plane", PartFeatures._plain(CadApi.error_text(answer)) == "The axis must lie in the plane of the sketch. Pick another one.")


func in_the_way() -> void:
	## A line of a 3D sketch that lies on a side of the profile, a hair closer to the laser.
	await show_all()
	var one: Dictionary = rig.ed.rest_sketches.candidates().filter(func(c: Dictionary) -> bool: return c["sketch_feature_id"] == sketch)[0]
	var a: Vector3 = one["points"][0]
	var b: Vector3 = one["points"][1]
	var over := {"id": "over", "type": "sketch_3d", "state": Portal.loose({"p": [a.x, a.y, a.z + 0.2], "q": [b.x, b.y, b.z + 0.2]}, [["p", "q"]]).to_json(), "warnings": []}
	rows().append(over)
	await rig.table.build.reload()
	await rig.frames(4)
	var middle := (a + b) / 2.0
	var at := [middle.x, middle.y, middle.z + 0.2]
	await use("sweep")
	await laser_to(at, 0.4)
	say("a line that Sweep can not take as a profile does not stand in the way of one it can", rig.ed._hover_face.get("sketch_feature_id") == sketch)
	await use("revolve")
	await pick_profile()
	await laser_to(at, 0.4)
	say("...but as Revolve's axis the nearer one is taken", rig.ed._hover_face.get("sketch_feature_id") == "over")
	await show_all()
	rows().append_array([over, {"id": "lo", "type": "loft", "mode": "boss", "ruled": false, "sections": [{"sketch_feature_id": sketch}, {"sketch_feature_id": "s2"}], "guide_curves": [], "target_body_ids": []}])
	await rig.table.build.reload()
	await rig.ed.begin_tool_edit("lo")
	await rig.frames(6)
	await laser_to(at, 0.4)
	say("...nor of a section of a Loft", rig.ed.sketch_picks.candidates().any(func(c: Dictionary) -> bool: return c["sketch_feature_id"] == "over") and rig.ed._hover_face.get("sketch_feature_id") == sketch)
	await show_all()


func lost_elsewhere() -> void:
	## Lines that are gone, in the tools that hold them beside their picks.
	await show_all()
	rows().append_array([{"id": "lo", "type": "loft", "mode": "boss", "ruled": false, "sections": [{"sketch_feature_id": sketch}, {"sketch_feature_id": "s2"}], "guide_curves": [[as_path("ab"), as_path("zz"), as_path("yy")]], "target_body_ids": []},
		{"id": "pa", "type": "pattern", "pattern_type": "circular", "source_body_ids": ["body_box"], "axis": as_axis("zz"), "count_angular": 4, "angle_total": 360.0},
		{"id": "mb", "type": "move_body", "body_id": "body_box", "delta": [0, 0, 0], "rotation_axis": {"edge_ref": {"body_id": "body_box", "index": 1}}, "rotation_angle_degrees": 45.0, "make_copy": false}])
	row_of(TUBE)["state"] = tube().to_json()
	await rig.table.build.reload()
	await rig.ed.begin_tool_edit("lo")
	await rig.frames(6)
	say("Edit of a Loft with a guide line that is gone says what to press", rig.table.status().contains("Press Mend guide and pick another one") and rig.table.props.option_button("guide_add").text == "Mend guide")
	rig.ed.start_guide_pick()
	await rig.frames(5)
	await pull_line("bc")
	rig.ed.finish_guide_pick(false)
	say("...Cancel leaves the guide as it was", rig.ed.guide_refs()[0][1]["sketch_3d_line_id"] == "zz" and rig.ed.guides.size() == 1)
	rig.ed.start_guide_pick()
	await rig.frames(5)
	await pull_line("bc")
	var done: Button = rig.table.props.option_button("guide_done")
	rig.ed.finish_guide_pick(true)
	say("...Done waits for every line that is gone", rig.table.status() == "2 curve(s) in the guide. 1 more to replace." and done.disabled and done.text.contains("(2 curves)") and rig.ed.is_picking_guide())
	await pull_line("de")
	rig.ed.finish_guide_pick(true)
	say("...and puts the picked ones in their places", rig.ed.guide_refs() == [["ab", "bc", "de"].map(func(id: String) -> Dictionary: return {"sketch_3d_feature_id": TUBE, "sketch_3d_line_id": id})] and rig.table.props.option_button("guide_add").text == "Add guide")
	rig.table.manager.deactivate()
	await rig.frames(3)
	await rig.ed.begin_tool_edit("pa")
	await rig.frames(4)
	say("Edit of a Pattern whose axis is gone says what to press", rig.table.status().contains("Press Line and pick another one"))
	await pull_no()
	say("...and so does a pull on a line before that", rig.table.status() == "Press Line first, then pull on the line.")
	await rig.ed.on_option("pick_lines")
	await rig.frames(5)
	await pull_line("ab")
	say("...then it is taken", request()["body"]["axis"] == ref("ab"))
	rig.table.manager.deactivate()
	await rig.frames(3)
	await rig.ed.begin_tool_edit("mb")
	await rig.frames(4)
	say("a Move Body turned about an edge keeps it, and another axis can be picked", request()["body"]["rotation_axis"].has("edge_ref") and rig.table.props.option_ids().has("mb_rot_pick"))
	await rig.ed.on_option("mb_rot_pick")
	await pull_line("ab")
	say("...which takes its place", request()["body"]["rotation_axis"] == ref("ab"))
	await show_all()


func redone() -> void:
	## A sketch and the sweep along it, both undone: the sketch comes back under another id.
	await show_all()
	var path := [{"sketch_3d_feature_id": "gone", "sketch_3d_line_id": "ab"}]
	rig.ed.redo_stack = [
		{"kind": "edit", "entry": {"kind": "edit", "id": "gone_too", "type": "sweep", "payload": {"path_refs": path}, "redo_payload": {"path_refs": path + path}}},
		{"kind": "create", "type": "sweep", "route": "sweep-features", "body": {"sketch_feature_id": sketch, "path_refs": path, "mode": "boss"}, "was": "gone_too"},
		{"kind": "create", "type": "sketch_3d", "route": "sketch-3d-features", "body": {"state": tube().to_json()}, "was": "gone"}]
	await rig.ed.redo()
	await rig.frames(4)
	var made: String = rig.ed.feature_stack.back()
	await rig.ed.redo()
	await rig.frames(4)
	say("Redo of a sweep names the sketch by the id it came back with", made != "gone" and last_sent("sweep-features")["path_refs"] == [{"sketch_3d_feature_id": made, "sketch_3d_line_id": "ab"}])
	var swept: String = rig.ed.feature_stack.back()
	await rig.ed.redo()
	await rig.frames(4)
	say("...and so does Redo of its edit", last_sent("sweep-features/" + swept)["path_refs"].all(func(r: Dictionary) -> bool: return r["sketch_3d_feature_id"] == made) and rig.ed.feature_stack.back()["payload"]["path_refs"][0]["sketch_3d_feature_id"] == made)
