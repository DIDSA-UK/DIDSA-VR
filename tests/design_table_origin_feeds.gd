extends SceneTree
## O5b (DIDSA-CAD docs/origin-scope.md section 10): the part's Origin axes picked in 3D feed the design table's features, and what other clients made with the new reference kinds reads
## back. Fake backend (tests/helpers/fake_cad.gd), the real editor.
##   * Revolve: with the profile picked, an Origin axis in the sketch's plane is the axis (`axis {fixed_axis}`; Z about an XZ sketch), the same axis again lets it go, an axis the plane
##     does not hold is refused in words and sets nothing; Apply posts the fixed axis;
##   * Pattern: an Origin axis picked with the line picker is the rectangular direction or the circular axis (`fixed_axis`); a circular pattern about a fixed axis opens (Edit) with the axis set,
##     and one about an edge or a round face's axis, and a rectangular direction along an edge or face, keep what they were and are sent back unchanged;
##   * Move Face: "Pick axis" takes an Origin axis for the direction; a direction along an edge or a face's axis reads back, is kept and is summarised by its kind, not "a line";
##   * Move Body: a turn about an Origin axis (button or picked in 3D) with an angle; a turn about another axis kind reads back and is kept.
## NOT covered: the laser's hit on the drawn axes (tests/origin_picks.gd), a live backend (tests/e2e_origin_features.gd), how it feels.
## Run: "$GODOT" --headless --path . --script res://tests/design_table_origin_feeds.gd  (see tests/README.md)

const Rig := preload("res://tests/helpers/table_rig.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")


func body(id: String) -> Dictionary:
	return {"kind": "body", "body_id": id, "index": -1, "key": "solid:" + id}


func origin_hover(item: String) -> Dictionary:
	return {"kind": "origin", "origin_axis": item, "key": "origin:" + item}


func _initialize() -> void:
	var rig = Rig.new()
	await rig.boot(self)
	var ed = rig.ed
	var table = rig.table
	var fake = rig.fake
	var b = table.build
	fake.track_rows = true
	fake.filtered_mesh_bytes = fake.mesh_bytes
	ed.preview_enabled = false

	# --- Revolve about an Origin axis
	await rig.draw_rectangle()
	var sk: String = ed.session.feature_id
	var sketch_id: String = ed.session.sketch_id
	fake.sketch_plane = "XZ" # a sketch on the XZ plane: its plane holds the X and Z axes, not Y
	fake.feature_rows["PART_BOX"] = [{"id": sk, "type": "sketch", "sketch_id": sketch_id, "plane_feature_id": null}]
	rig.main.visibility_ruled_parts.append("PART_BOX")
	await b.reload()
	table.manager.deactivate()
	ed.end_sketch()
	await rig.frames(6)
	table.manager.activate("revolve")
	await rig.frames(6)
	var lines: Array = ed.rest_sketches.candidates()
	ed._hover_face = lines[0].duplicate()
	ed._pick_sketch()
	print("SMOKE Revolve with the profile picked wants the Origin axes in 3D (they show while it asks for its axis): ", ed.seed_sketch == sk and ed.origin_pick_wanted())
	ed._hover_face = origin_hover("y")
	ed._pick_sketch()
	print("SMOKE the Y axis is not in an XZ sketch's plane: refused in words, nothing set: ", ed.revolve_axis == "" and table.status().contains("not in that sketch's plane"), " ", table.status())
	ed._hover_face = origin_hover("z")
	ed._pick_sketch()
	print("SMOKE the Z axis is: it becomes the revolve axis, lit, and Apply comes on: ", ed.revolve_axis == "origin:z" and ed.origin_axes.chosen == ["z"] and not table.props.option_button("apply").disabled and table.props.option_button("axis").text == "Axis: set")
	var req: Dictionary = ed.tools["revolve"].request(ed)
	print("SMOKE ...the request is `axis {fixed_axis: z}` with the sketch's feature id, no sketch line: ", req["ok"] and req["body"]["axis"] == {"fixed_axis": "z"} and req["body"]["sketch_feature_id"] == sk and not req["body"].has("axis_ref"), " ", req["body"])
	print("SMOKE ...and Selected says which axis: ", table.props.selection_text().contains("Z axis of the Origin"), " ", table.props.selection_text())
	ed._hover_face = origin_hover("z")
	ed._pick_sketch()
	print("SMOKE the same axis again lets it go: ", ed.revolve_axis == "" and ed.origin_axes.chosen.is_empty() and table.props.option_button("apply").disabled)
	ed.revolve_axis = "origin:x"
	var lit_x: bool = ed.origin_axes.chosen == ["x"]
	ed.revolve_axis = "" # (a new profile resets it): the axis does not stay lit as if it were still the axis
	print("SMOKE the lit Origin axis follows revolve_axis, also when it is cleared another way (a different profile): ", lit_x and ed.origin_axes.chosen.is_empty())
	ed._hover_face = origin_hover("z")
	ed._pick_sketch()
	fake.calls.clear()
	await ed.apply_feature()
	await rig.frames(4)
	var posted: Array = fake.calls.filter(func(c): return String(c[0]).begins_with("POST") and String(c[0]).ends_with("revolve-features"))
	print("SMOKE Apply revolves the profile about the Z axis: ", posted.size() == 1 and posted[0][1]["axis"] == {"fixed_axis": "z"} and posted[0][1]["sketch_feature_id"] == sk, " ", posted)
	table.manager.deactivate()
	await rig.frames(3)

	# --- Pattern
	var pat = ed.tools["pattern"]
	table.manager.activate("pattern")
	await rig.frames(3)
	ed.bodies = [body("body_box")]
	await ed.on_option("pick_lines")
	await rig.frames(3)
	print("SMOKE Pattern's line picker wants the Origin axes (its Pick line state): ", ed.state == "pick_curves" and ed.origin_pick_wanted())
	ed.curve_picks = [ed._origin_entity("y")]
	await ed.on_option("pat_dir1_line")
	var r1: Dictionary = pat.request(ed)
	print("SMOKE an Origin axis picked as the line is the rectangular direction: direction_1 {fixed_axis y}: ", r1["ok"] and r1["body"]["direction_1"] == {"fixed_axis": "y"}, " ", r1)
	await ed.on_option("pat_circ")
	ed.curve_picks = [ed._origin_entity("z")]
	var r2: Dictionary = pat.request(ed)
	print("SMOKE the Selected list names an Origin axis pick as one, not as a 'sketch' line: ", ed.selection_summary().has("Origin axes: Z") and not ed.selection_summary().any(func(l): return str(l).begins_with("Sketch lines")), " ", ed.selection_summary())
	print("SMOKE ...and the circular axis: axis {fixed_axis z}, applied with no sketch line picked: ", r2["ok"] and r2["body"]["axis"] == {"fixed_axis": "z"} and r2["body"]["pattern_type"] == "circular" and pat.can_apply(ed), " ", r2)
	print("SMOKE ...an Origin axis and a sketch line stay told apart (axis_refs): ", ed.axis_refs() == [{"fixed_axis": "z"}] and ed.axis_refs() != [{"sketch_line_ref": {}}])
	ed.curve_picks = [{"kind": "curve", "sketch_feature_id": "s1", "sketch_id": "sk1", "entity_type": "line", "entity_id": "L7", "key": "curve:sk1:L7"}]
	print("SMOKE ...a sketch line still gives sketch_line_ref (nothing changed for it): ", pat.request(ed)["body"]["axis"] == {"sketch_line_ref": {"sketch_id": "sk1", "entity_type": "line", "entity_id": "L7"}})
	table.manager.deactivate()
	await rig.frames(3)

	# readback of a pattern made elsewhere
	var edge := {"edge_ref": {"body_id": "body_box", "index": 3}}
	var face := {"face_ref": {"body_id": "body_box", "index": 2}}
	var circ_fixed := {"id": "p1", "type": "pattern", "pattern_type": "circular", "source_body_ids": ["body_box"], "axis": {"fixed_axis": "x"}, "count_angular": 6, "angle_total": 360.0, "merge": "keep_separate", "skip_indices": []}
	pat.load_from_row(ed, circ_fixed)
	print("SMOKE Edit on a circular pattern about a fixed axis opens with the axis set (it used to open with none): ", ed.axis_refs() == [{"fixed_axis": "x"}] and ed.curve_picks.size() == 1 and pat.request(ed)["body"]["axis"] == {"fixed_axis": "x"} and pat.can_apply(ed))
	var circ_edge := circ_fixed.duplicate(true)
	circ_edge["axis"] = edge
	pat.load_from_row(ed, circ_edge)
	var kept: Dictionary = pat.request(ed)
	print("SMOKE ...one about an edge keeps the edge, shown as made elsewhere, and is sent back as it was: ", ed.curve_picks.is_empty() and kept["ok"] and kept["body"]["axis"] == edge and pat.can_apply(ed), " ", kept)
	print("SMOKE ...listing it as kept (a disabled option) and Clear lets it go: ", ed.tools["pattern"].options(ed).any(func(o): return o["id"] == "pat_kept_axis" and o.get("disabled", false)))
	var nulls := {"fixed_axis": null, "edge_ref": {"body_id": "body_box", "index": 3}, "face_ref": null, "sketch_line_ref": null} # (the backend answers every kind as a key, the unused ones null)
	var circ_nulls := circ_fixed.duplicate(true)
	circ_nulls["axis"] = nulls
	pat.load_from_row(ed, circ_nulls)
	print("SMOKE ...the unused kinds the backend answers as null are not sent back (an edge axis stays {edge_ref} alone): ", pat.request(ed)["body"]["axis"] == edge)
	var circ_face := circ_fixed.duplicate(true)
	circ_face["axis"] = face
	pat.load_from_row(ed, circ_face)
	print("SMOKE ...and about a round face's axis the same: ", pat.request(ed)["body"]["axis"] == face)
	var rect := {"id": "p2", "type": "pattern", "pattern_type": "rectangular", "source_body_ids": ["body_box"], "direction_1": edge, "count_1": 4, "spacing_1": 15.0, "direction_2": face, "count_2": 2, "spacing_2": 9.0, "merge": "keep_separate", "skip_indices": []}
	pat.load_from_row(ed, rect)
	var rr: Dictionary = pat.request(ed)
	print("SMOKE a rectangular pattern along an edge (and a second along a face) loads and is sent back unchanged: ", rr["ok"] and rr["body"]["direction_1"] == edge and rr["body"]["direction_2"] == face and ed.options["pat_dir1"] == "kept" and pat.can_apply(ed), " ", rr)
	print("SMOKE ...the Build rows name them: ", pat.summary(rect, []) == "Rectangular, 4 x 15 mm along an edge by 2" and pat.summary(circ_edge, []) == "Circular, 6 over 360 deg about an edge" and pat.summary(circ_fixed, []) == "Circular, 6 over 360 deg about the X axis" and pat.summary({"pattern_type": "circular", "count_angular": 4, "angle_total": 360.0, "axis": {"sketch_line_ref": {}}}, []) == "Circular, 4 over 360 deg", " ", pat.summary(rect, []), " | ", pat.summary(circ_edge, []))

	# --- Move Face
	var mf = ed.tools["move_face"]
	ed.faces = [{"kind": "face", "body_id": "body_box", "index": 0, "key": "body_box:0"}]
	ed.options["mf_dir"] = "normal"
	ed.options["mf_ref"] = {}
	ed.options["mf_offset"] = 4.0
	ed.options["mf_flip"] = false
	print("SMOKE Move Face offers Pick axis: ", mf.options(ed).any(func(o): return o["id"] == "mf_pick_axis"))
	mf.on_origin_pick(ed, "y")
	var mreq: Dictionary = mf.request(ed)
	print("SMOKE an Origin axis from Pick axis is the direction: direction_ref {fixed_axis y}, 4 mm: ", mreq["ok"] and mreq["body"]["direction_ref"] == {"fixed_axis": "y"} and mreq["body"]["direction_distance"] == 4.0, " ", mreq)
	var along_edge := {"id": "mf1", "type": "move_face", "face_refs": [{"body_id": "body_box", "index": 0}], "direction_ref": edge, "direction_distance": -3.0}
	mf.load_from_row(ed, along_edge)
	var kreq: Dictionary = mf.request(ed)
	print("SMOKE a Move Face along an edge reads back (kept, shown as made elsewhere) and is sent back as it was, the distance's sign too: ", ed.options["mf_dir"] == "edge" and kreq["ok"] and kreq["body"]["direction_ref"] == edge and kreq["body"]["direction_distance"] == -3.0, " ", kreq)
	var along_face := along_edge.duplicate(true)
	along_face["direction_ref"] = face
	mf.load_from_row(ed, along_face)
	print("SMOKE ...along a round face's axis too: ", mf.request(ed)["body"]["direction_ref"] == face and ed.options["mf_dir"] == "face_axis")
	print("SMOKE ...summarised by its kind, not 'along a line': ", mf.summary(along_edge, []) == "1 face(s) by -3 mm along an edge" and mf.summary(along_face, []) == "1 face(s) by -3 mm along a round face's axis" and mf.summary({"face_refs": [1], "direction_ref": {"sketch_line_ref": {}}, "direction_distance": 2.0}, []) == "1 face(s) by 2 mm along a line" and mf.summary({"face_refs": [1], "direction_ref": {"fixed_axis": "x"}, "direction_distance": 4.0}, []) == "1 face(s) by 4 mm along X")
	var edge_nulls := along_edge.duplicate(true)
	edge_nulls["direction_ref"] = nulls
	mf.load_from_row(ed, edge_nulls)
	print("SMOKE ...the null kinds of the backend's answer are left out when it is sent back: ", mf.request(ed)["body"]["direction_ref"] == edge)
	var as_line := along_edge.duplicate(true)
	as_line["direction_ref"] = {"sketch_line_ref": {"sketch_id": "sk", "entity_type": "line", "entity_id": "L"}}
	mf.load_from_row(ed, as_line)
	print("SMOKE ...a sketch-line direction is kept too (it used to be refused as 'can't be set here yet'): ", mf.request(ed)["ok"] and mf.request(ed)["body"]["direction_ref"] == as_line["direction_ref"])

	# --- Move Body
	var mb = ed.tools["move_body"]
	ed.bodies = [body("body_box")]
	ed.options["mb_dx"] = 0.0
	ed.options["mb_dy"] = 0.0
	ed.options["mb_dz"] = 0.0
	ed.options["mb_rot_axis"] = ""
	ed.options["mb_rot_kept"] = {}
	ed.options["mb_rot_angle"] = 90.0
	ed.options["mb_copy"] = false
	print("SMOKE Move Body with nothing to do still says so: ", not mb.request(ed)["ok"])
	await mb.handle_option(ed, "mb_rot_z")
	var turn: Dictionary = mb.request(ed)
	print("SMOKE a turn about the Z axis (no move) is rotation_axis {fixed_axis z} and rotation_angle_degrees 90: ", turn["ok"] and turn["body"]["rotation_axis"] == {"fixed_axis": "z"} and turn["body"]["rotation_angle_degrees"] == 90.0 and turn["body"]["delta"] == [0.0, 0.0, 0.0], " ", turn)
	ed.options["mb_rot_angle"] = 0.0
	print("SMOKE ...an angle of zero is refused in words: ", not mb.request(ed)["ok"] and str(mb.request(ed)["error"]).contains("angle"))
	ed.options["mb_rot_angle"] = -30.0
	ed.options["mb_dx"] = 5.0
	var both: Dictionary = mb.request(ed)
	print("SMOKE a move and a turn together, the angle negative: ", both["ok"] and both["body"]["delta"] == [5.0, 0.0, 0.0] and both["body"]["rotation_angle_degrees"] == -30.0)
	await mb.handle_option(ed, "mb_rot_none")
	print("SMOKE No turn sends the plain move again, with neither field: ", not mb.request(ed)["body"].has("rotation_axis") and not mb.request(ed)["body"].has("rotation_angle_degrees"))
	# the editor's own state machine: Pick axis leaves body picking for the axes and returns
	ed.start_body_picks(1)
	await rig.frames(2)
	table.manager.activate("move_body")
	await rig.frames(3)
	ed.bodies = [body("body_box")]
	ed.options["mb_rot_axis"] = ""
	await mb.handle_option(ed, "mb_rot_pick")
	print("SMOKE Pick axis puts the laser on the Origin axes (state pick_origin, the axes shown) and keeps the body pick: ", ed.state == "pick_origin" and ed.origin_pick_wanted() and ed.bodies.size() == 1)
	await mb.handle_option(ed, "mb_rot_pick")
	print("SMOKE Pick axis again calls it off: the laser is back on the bodies, nothing was picked: ", ed.state == "pick_bodies" and ed.options["mb_rot_axis"] == "" and ed.bodies.size() == 1, " ", ed.state)
	await mb.handle_option(ed, "mb_rot_pick")
	ed._hover_face = origin_hover("x")
	ed._pick_origin()
	print("SMOKE ...a pull takes the X axis for the turn and returns to body picking: ", ed.options["mb_rot_axis"] == "x" and ed.state == "pick_bodies" and ed.bodies.size() == 1, " ", ed.state, " ", ed.options["mb_rot_axis"])
	table.manager.deactivate()
	await rig.frames(3)
	var turned_row := {"id": "mb1", "type": "move_body", "body_id": "body_box", "delta": [0, 0, 0], "make_copy": false, "rotation_axis": edge, "rotation_angle_degrees": 45.0}
	mb.load_from_row(ed, turned_row)
	var back: Dictionary = mb.request(ed)
	print("SMOKE a Move Body turned about an edge (made elsewhere) reads back, kept, and is sent back as it was: ", back["ok"] and back["body"]["rotation_axis"] == edge and back["body"]["rotation_angle_degrees"] == 45.0, " ", back)
	var turned_nulls := turned_row.duplicate(true)
	turned_nulls["rotation_axis"] = nulls
	mb.load_from_row(ed, turned_nulls)
	print("SMOKE ...and Move Body's likewise (nulls left out): ", mb.request(ed)["body"]["rotation_axis"] == edge)
	var fixed_row := turned_row.duplicate(true)
	fixed_row["rotation_axis"] = {"fixed_axis": "y"}
	mb.load_from_row(ed, fixed_row)
	print("SMOKE ...about a fixed axis it loads onto the Y button with its angle: ", ed.options["mb_rot_axis"] == "y" and ed.options["mb_rot_angle"] == 45.0 and ed.options["mb_rot_kept"].is_empty())
	print("SMOKE the Build rows say the turn: ", mb.summary(fixed_row, []) == "by (0, 0, 0), turned 45 deg about the Y axis" and mb.summary(turned_row, []) == "by (0, 0, 0), turned 45 deg about an edge" and mb.summary({"delta": [-12.5, 0, 0], "make_copy": true}, []) == "by (-12.5, 0, 0), copy", " ", mb.summary(fixed_row, []))
	var no_turn := {"body_id": "body_box", "delta": [5.0, 0.0, 0.0], "make_copy": false}
	var pb: Dictionary = mb.patch_body({"ok": true, "body": no_turn})
	print("SMOKE an edit that says No turn on a row that had one sends an angle of 0 (the backend reads null as keep, and ignores what is not sent), no axis null: ", pb.get("rotation_angle_degrees") == 0.0 and not pb.has("rotation_axis") and pb["delta"] == [5.0, 0.0, 0.0], " ", pb)
	var with_turn := no_turn.duplicate()
	with_turn["rotation_axis"] = {"fixed_axis": "z"}
	with_turn["rotation_angle_degrees"] = 30.0
	print("SMOKE ...and one that has a turn sends it as it is: ", mb.patch_body({"ok": true, "body": with_turn}) == with_turn)
	print("SMOKE ...an Undo back to a row without a turn (as the backend answers it: axis null, angle 0) puts both back: ", mb.row_payload({"body_id": "body_box", "delta": [0, 0, 0], "make_copy": false, "rotation_axis": null, "rotation_angle_degrees": 0.0}).get("rotation_angle_degrees") == 0.0)
	print("SMOKE ...and an edit patches the rotation fields too: ", mb.patch_keys().has("rotation_axis") and mb.patch_keys().has("rotation_angle_degrees"))
	table.close()
	await rig.frames(2)
	quit()
