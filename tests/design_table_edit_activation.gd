extends SceneTree
## A Build row's Edit, opened the way the user does it (table_editor.gd begin_tool_edit; DIDSA-CAD docs/extrude-worker-briefs.md, "Whole-plan review" R1 to
## R5): every tool that reads `activating_edit` keeps what the row holds and picks what an Edit needs, also when that tool was already the active one; an
## Extrude's profile picks are never erased and its sketch is not picked again; a Sweep's path can be; planes and sketches that come after the feature are
## not offered as its end or direction; Undo of an Extrude / Sweep edit asks for `restore` only where the backend lists it. The real editor on the fake backend.
## Run: "$GODOT" --headless --path . --script res://tests/design_table_edit_activation.gd  (see tests/README.md)

const PartFeatures := preload("res://scripts/design_table/part_features.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const CadApi := preload("res://scripts/design_table/cad_api.gd")
const Rig := preload("res://tests/helpers/table_rig.gd")

var failures := 0
var rig
var ed
var table


func _check(ok: bool, label: String) -> void:
	print("SMOKE ", label, ": ", ok)
	if not ok:
		failures += 1


func _sketch(id: String, z: float) -> Dictionary:
	return {"id": id, "type": "sketch", "sketch_id": "sk_" + id, "plane_feature_id": null, "resolved_frame_origin": [0, 0, z], "resolved_x_axis": [1, 0, 0], "resolved_y_axis": [0, 1, 0], "resolved_normal": [0, 0, 1]}


func _plane(id: String, z: float) -> Dictionary:
	return {"id": id, "type": "create_plane", "plane_type": "offset_plane", "offset": z, "origin": [0, 0, z], "normal": [0, 0, 1], "x_axis": [1, 0, 0], "y_axis": [0, 1, 0]}


func _rows(rows: Array) -> void:
	table.manager.deactivate()
	rig.fake.feature_rows["PART_BOX"] = rows
	await table.build.reload()
	await rig.frames(3)


func _sketches_offered() -> Array:
	var out: Array = []
	for c in ed.sketch_picks.curves:
		if not out.has(str(c["sketch_feature_id"])):
			out.append(str(c["sketch_feature_id"]))
	return out


func _line_of(node, sketch: String) -> Dictionary:
	for c in node.curves:
		if str(c["sketch_feature_id"]) == sketch and str(c["entity_type"]) == "line":
			return c.duplicate()
	return {}


func _last_patch(id: String) -> Dictionary:
	var calls: Array = rig.fake.calls.filter(func(c): return str(c[0]).begins_with("PATCH") and str(c[0]).ends_with("/" + id))
	return calls.back()[1] if not calls.is_empty() else {}


func _initialize() -> void:
	rig = Rig.new()
	await rig.boot(self)
	ed = rig.ed
	table = rig.table
	var fake = rig.fake
	fake.track_rows = true
	fake.filtered_mesh_bytes = fake.mesh_bytes
	fake.api_features = ["extrude.open_wall", "extrude.direction", "extrude.end_conditions", "sweep.thin", "extrude.restore"]
	await rig.draw_rectangle() # the lines every sketch of this fake answers with
	table.manager.deactivate()
	ed.end_sketch()
	await rig.frames(6)

	await _extrude(fake)
	await _sweep(fake)
	await _other_tools()

	# --- Words
	var api := CadApi.new()
	var said: String = PartFeatures._plain(api.error_text({"detail": {"type": "reference_not_upstream", "field": "end_ref"}}))
	_check(said.contains("face or plane comes after this feature"), "an end later in the tree is refused in words (%s)" % said)
	said = PartFeatures._plain(api.error_text({"detail": {"type": "reference_not_upstream", "field": "direction_ref"}}))
	_check(said.contains("direction comes after this feature"), "...and a direction (%s)" % said)
	api.free()
	said = BuildTree.summary([{"type": "sweep", "mode": "boss", "path_refs": [{}], "warnings": ["thin_sweep_failed: The wall couldn't be made."]}], 0)
	_check(said == "Left out: The wall couldn't be made. (Boss along 1 path line(s))", "a Sweep the server leaves out says so on its Build row (%s)" % said)

	print("SMOKE PASSED" if failures == 0 else "SMOKE FAILED (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _extrude(fake) -> void:
	var profiles := [{"sketch_id": "sk_S1", "entity_type": "line", "entity_id": "L1"}]
	var row := {"id": "E1", "type": "extrude", "sketch_feature_id": "S1", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 12.0, "target_body_ids": [],
		"end_type": "distance", "end_side": "positive", "end_ref": null, "direction_ref": null, "profile_refs": profiles}
	await _rows([_sketch("S1", 0.0), _sketch("S0", 5.0), _plane("P0", 30.0), row, _sketch("S2", 10.0), _plane("P2", 40.0)])
	# from another tool, and with Extrude already the active tool (its seed picked, its sketch pick running)
	for from in ["", "sweep", "extrude"]:
		if from != "":
			table.manager.activate(from)
			await rig.frames(4)
			ed.seed_sketch = "S2"
		await ed.begin_tool_edit("E1")
		await rig.frames(4)
		var where := "Edit of an Extrude from %s" % ("no tool" if from == "" else from)
		_check(table.active_tool == "extrude" and str(ed.editing.get("id", "")) == "E1" and ed.state == "extrude" and not ed.activating_edit, "%s opens the tool without the sketch pick (%s)" % [where, ed.state])
		_check(ed.options.get("ext_profiles") == profiles and ed.options["depth"] == 12.0 and ed.seed_sketch == "", "...with its profile picks and depth, and no other sketch as the seed")
	# a pull on a sketch line, wherever it comes from, does not touch the edited feature
	ed._hover_face = _line_of(ed.rest_sketches, "S2") if ed.rest_sketches != null and not _line_of(ed.rest_sketches, "S2").is_empty() else {"kind": "curve", "sketch_feature_id": "S2", "sketch_id": "sk_S2", "entity_type": "line", "entity_id": "L1", "key": "curve:sk_S2:L1"}
	ed._pick_sketch()
	_check(ed.options.get("ext_profiles") == profiles and ed.seed_sketch == "", "a pull on another sketch's line erases no profile and picks no other sketch")
	await rig.aim_at_part()
	await rig.pull()
	_check(ed.session == null and ed.state == "extrude", "a pull on a face starts no sketch")

	# --- later planes and sketches are not offered
	await ed.picks.start("end")
	await rig.frames(3)
	_check(ed.markers.shows("plane:P0") and not ed.markers.shows("plane:P2"), "picking the end offers the plane before the Extrude and not the one after it")
	var hit: Dictionary = ed.markers.intersect(Vector3(0, 0, 100), Vector3(0, 0, -1))
	_check(str(hit.get("plane", "")) == "plane:P0", "...the laser goes through the later one to the one behind it (%s)" % str(hit.get("plane", "")))
	await ed.picks.end()
	_check(ed.state == "extrude" and ed.markers.shows("plane:P2") == bool(ed.markers._rest_custom.get("plane:P2", ed.markers.picking)), "...and afterwards it shows as before")
	await ed.picks.start("along")
	await rig.frames(3)
	_check(_sketches_offered() == ["S0"], "picking the direction offers the earlier sketch, not the later one nor the profile itself (%s)" % str(_sketches_offered()))
	ed._hover_face = _line_of(ed.sketch_picks, "S0")
	await ed.picks.pick()
	_check(ed.state == "extrude" and str(ed.options["ext_along"].get("sketch_line_ref", {}).get("sketch_id", "")) == "sk_S0", "...a pull picks it")

	# --- Apply, then Undo: with a backend that has `restore`, and one that has not
	await ed.apply_feature()
	_check(not _last_patch("E1").has("restore") and _last_patch("E1").get("direction_ref") is Dictionary and not _last_patch("E1").has("profile_refs"), "Apply is a plain PATCH that leaves the profiles alone (%s)" % str(_last_patch("E1")))
	fake.feature_warnings = ["up_to_face_misses: That face doesn't cover it."]
	await ed.undo()
	fake.feature_warnings = []
	_check(_last_patch("E1").get("restore") == true and _last_patch("E1").get("direction_ref", 0) == null, "Undo sends the old values with restore (%s)" % str(_last_patch("E1")))
	_check(table.status().contains("Put the old value back.") and table.status().contains("back. That face doesn't cover it."), "...and says when what came back is left out (%s)" % table.status())
	await ed.redo()
	_check(not _last_patch("E1").has("restore"), "Redo is a plain PATCH")
	fake.api_features.erase("extrude.restore")
	await ed.undo()
	_check(not _last_patch("E1").has("restore") and _last_patch("E1").has("direction_ref"), "a backend without extrude.restore gets the plain PATCH")
	fake.api_features.append("extrude.restore")

	# --- a new Extrude may stop at any plane, and use any sketch's line
	table.manager.activate("extrude")
	await rig.frames(4)
	ed.seed_sketch = "S1"
	await ed.picks.start("end")
	_check(ed.markers.shows("plane:P2"), "a new Extrude (last in the tree) is offered every plane")
	await ed.picks.end()
	await ed.picks.start("along")
	await rig.frames(3)
	_check(_sketches_offered() == ["S0", "S2"], "...and every other sketch (%s)" % str(_sketches_offered()))
	await ed.picks.end()
	table.manager.deactivate()


func _sweep(fake) -> void:
	var profiles := [{"sketch_id": "sk_S1", "entity_type": "line", "entity_id": "L1"}]
	var row := {"id": "W1", "type": "sweep", "sketch_feature_id": "S1", "mode": "boss", "target_body_ids": [], "thickness": null, "profile_refs": profiles,
		"path_refs": [{"sketch_id": "sk_S0", "entity_type": "line", "entity_id": "GONE", "edge_ref": null, "curve_feature_id": null}]}
	await _rows([_sketch("S1", 0.0), _sketch("S0", 5.0), row])
	for from in ["", "sweep"]:
		if from != "":
			table.manager.activate(from)
			await rig.frames(4)
			ed.seed_sketch = "S0"
		await ed.begin_tool_edit("W1")
		await rig.frames(4)
		_check(table.active_tool == "sweep" and ed.state == "pick_curves" and ed.curve_picks.size() == 1 and ed.options.get("sw_profiles") == profiles and ed.seed_sketch == "", "Edit of a Sweep from %s keeps its path and profiles and picks path lines (%s)" % ["no tool" if from == "" else from, ed.state])
		_check(_sketches_offered() == ["S0"], "...of the other sketches, not of its own profile (%s)" % str(_sketches_offered()))
	_check(table.status().contains("Editing"), "...and says what is being edited (%s)" % table.status())
	# left while the sketches are still being read: nothing stays drawn, and coming back reads them all
	var whole: int = ed.sketch_picks.curves.size()
	await _rows([_sketch("S1", 0.0), _sketch("S0", 5.0), _sketch("S2", 6.0), _sketch("S3", 7.0), row])
	fake.slow_frames = 3
	ed.begin_tool_edit("W1")
	await rig.settle(func() -> bool: return ed.sketch_picks != null and is_instance_valid(ed.sketch_picks) and ed.sketch_picks.curves.size() == whole)
	var asked: int = fake.calls.size()
	ed.set_pick_mode("curves")
	_check(ed.sketch_picks.curves.size() == whole, "the button for lines pressed again while they are being read starts nothing over")
	ed.set_state("pick_bodies")
	await rig.frames(60)
	_check(fake.calls.size() <= asked + 1, "...leaving the pick stops the reading (%d more requests)" % (fake.calls.size() - asked))
	ed.set_pick_mode("curves")
	await rig.settle(func() -> bool: return ed.sketch_picks != null and ed.sketch_picks.curves.size() >= 3 * whole)
	_check(_sketches_offered() == ["S0", "S2", "S3"], "...and coming back reads them all (%s)" % str(_sketches_offered()))
	table.manager.deactivate()
	ed.begin_tool_edit("W1")
	await rig.settle(func() -> bool: return ed.sketch_picks != null and ed.sketch_picks.curves.size() == whole)
	table.manager.deactivate()
	fake.slow_frames = 0
	await rig.frames(60)
	_check(table.table_copy.find_children("*", "", false, false).filter(func(n): return n.get_script() == ed.SketchPicks and n != ed.rest_sketches and not n.curves.is_empty()).is_empty(), "...and with the tool put away meanwhile no line stays on the part")
	await _rows([_sketch("S1", 0.0), _sketch("S0", 5.0), row])
	await ed.begin_tool_edit("W1")
	await rig.frames(4)
	# the path can be picked again
	ed.on_option("clear_curves")
	ed._hover_face = _line_of(ed.sketch_picks, "S0")
	var line: String = str(ed._hover_face["entity_id"])
	ed._toggle_curve()
	await ed.apply_feature()
	var sent: Dictionary = _last_patch("W1")
	_check(sent.get("path_refs") == [{"sketch_id": "sk_S0", "entity_type": "line", "entity_id": line}] and not sent.has("sketch_feature_id") and not sent.has("restore") and sent["target_body_ids"] == [], "the path can be picked again and Apply sends it, still a body of its own (%s)" % str(sent))
	await ed.undo()
	sent = _last_patch("W1")
	_check(sent.get("restore") == true and str(sent["path_refs"][0]["entity_id"]) == "GONE", "Undo puts the old path back with restore (%s)" % str(sent))


func _other_tools() -> void:
	## Each of the other tools that read `activating_edit`: opened from no tool and with itself active (its settings changed since), it holds what the row holds.
	var body := "body_box"
	var edge := {"body_id": body, "shape_type": "edge", "index": 2}
	var cases := {
		"chamfer": {"row": {"distance": 1.5, "edge_refs": [edge], "edge_options": {"0": {"angle": 30.0, "flip": false}, "1": {"angle": 40.0, "flip": false}}}, "state": "pick_edges",
			"holds": func() -> bool: return ed.edges.size() == 1 and ed.options["distance"] == 1.5 and ed.options["ch_mixed"] == true},
		"move_face": {"row": {"face_refs": [{"body_id": body, "shape_type": "face", "index": 1}], "direction_ref": {"fixed_axis": null, "edge_ref": edge, "face_ref": null, "sketch_line_ref": null}, "direction_distance": -4.0}, "state": "pick_faces",
			"holds": func() -> bool: return ed.faces.size() == 1 and ed.options["mf_dir"] == "edge" and ed.options["mf_ref"] == {"edge_ref": edge} and ed.options["mf_offset"] == 4.0 and ed.options["mf_flip"]},
		"move_body": {"row": {"body_id": body, "delta": [1.0, 2.0, 3.0], "make_copy": true, "rotation_axis": {"fixed_axis": null, "edge_ref": edge, "face_ref": null, "sketch_line_ref": null}, "rotation_angle_degrees": 25.0}, "state": "pick_bodies",
			"holds": func() -> bool: return ed.bodies.size() == 1 and ed.options["mb_dy"] == 2.0 and ed.options["mb_rot_kept"] == {"edge_ref": edge} and ed.options["mb_rot_angle"] == 25.0},
		"pattern": {"row": {"pattern_type": "rectangular", "source_body_ids": [body], "direction_1": {"edge_ref": edge}, "count_1": 4, "spacing_1": 15.0, "reverse_1": true, "direction_2": null, "count_2": 1, "merge": "keep_separate", "skip_indices": [2], "orientation": "keep_original"}, "state": "pick_bodies",
			"holds": func() -> bool: return ed.bodies.size() == 1 and ed.options["pat_dir1"] == "kept" and ed.options["pat_kept"].get("d1") == {"edge_ref": edge} and ed.options["pat_count1"] == 4.0 and ed.options["pat_skip"] == [2]},
		"loft": {"row": {"sections": [{"sketch_feature_id": "S1"}, {"sketch_feature_id": "S0"}], "mode": "boss", "ruled": true, "target_body_ids": []}, "state": "pick_curves",
			"holds": func() -> bool: return ed.tools["loft"].sections(ed) == ["S1", "S0"] and ed.options["ruled"]},
		"spring": {"row": {"plane_ref": {"fixed_plane": "XZ", "face_ref": null, "plane_feature_id": null}, "mean_diameter": 8.0, "wire_diameter": 0.8, "free_length": 30.0, "active_coils": 9.0, "start_end": "closed", "finish_end": "open", "right_handed": false}, "state": "pick_plane",
			"holds": func() -> bool: return ed.options["s_mean"] == 8.0 and ed.tools["spring"]._plane == {"fixed_plane": "XZ"}},
		"helix": {"type": "curve", "row": {"curve_type": "helix", "axis_ref": {"fixed_plane": "XZ", "face_ref": null, "plane_feature_id": null}, "radius": 10.0, "end_radius": null, "segments": [{"pitch": 4.0, "turns": 2.0}], "pitch_points": [], "right_handed": false}, "state": "pick_plane",
			"holds": func() -> bool: return ed.options["h_diameter"] == 20.0 and ed.options["h_plane"] == {"fixed_plane": "XZ"} and ed.options["h_right"] == false},
	}
	for tool in cases:
		var case: Dictionary = cases[tool]
		var row: Dictionary = case["row"].duplicate(true)
		row["id"] = "F1"
		row["type"] = case.get("type", tool)
		await _rows([_sketch("S1", 0.0), _sketch("S0", 5.0), row])
		for from in ["", tool]:
			if from != "":
				table.manager.activate(from)
				await rig.frames(4)
			await ed.begin_tool_edit("F1")
			await rig.frames(4)
			var opened: bool = table.active_tool == tool and str(ed.editing.get("id", "")) == "F1"
			_check(opened and ed.state == case["state"] and case["holds"].call(), "Edit of a %s from %s holds what the row holds (%s)" % [tool, "no tool" if from == "" else "itself", ed.state])
		if tool == "loft":
			ed._hover_face = _line_of(ed.sketch_picks, "S1")
			ed._toggle_curve()
			_check(ed.tools["loft"].sections(ed) == ["S0"], "...a pull on a line of a loaded section lets that section go")
			ed._toggle_curve()
			_check(ed.tools["loft"].sections(ed) == ["S0", "S1"], "...and again adds it")
		table.manager.deactivate()
		_check(ed.editing.is_empty() and not ed.activating_edit, "...leaving the tool ends the Edit of the %s" % tool)
	# an edited Move Face with no direction does not keep the direction of the one before it
	await _rows([{"id": "F2", "type": "move_face", "face_refs": [{"body_id": body, "shape_type": "face", "index": 1}], "offset_distance": 3.0}])
	ed.options["mf_ref"] = {"edge_ref": edge}
	await ed.begin_tool_edit("F2")
	_check(ed.options["mf_dir"] == "normal" and ed.options["mf_ref"] == {}, "Edit of a Move Face along its normal keeps no older direction")
	table.manager.deactivate()
