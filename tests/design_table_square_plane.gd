extends "res://tests/design_table_fabrication.gd"
## Create Plane, "Square to line", on the table with the fake backend: the chip only on a server that has it, a line of a 3D sketch or an edge picked with the laser, the slider (dragged
## and typed, % and mm, from the other end), a point to go through, what is sent, where the plane is shown, and a plane that was made opened again.
## godot --headless --path . --script res://tests/design_table_square_plane.gd

const SquarePlane := preload("res://scripts/design_table/features/square_plane.gd")
const TopologyPick := preload("res://scripts/topology_pick.gd")

var tool


func ids() -> Array:
	return rig.table.props.option_ids()


func body() -> Dictionary:
	return tool.request(rig.ed)["body"]


func new_at() -> Vector3:
	var n = rig.ed.markers._new
	return n.position if n != null and n.visible else Vector3(INF, INF, INF)


func along_ab() -> Dictionary:
	return {"sketch_3d_feature_id": SKETCH, "sketch_3d_line_id": "ab"}


func option(id: String) -> void:
	await rig.ed.on_option(id)
	await rig.frames(3)


func _init() -> void:
	pure()
	await boot_fake()
	tool = rig.ed.tools["create_plane"]
	rig.table.manager.activate("create_plane")
	await rig.frames(3)
	say("a server without it: no such way to make a plane", not ids().has("pl_m_line") and ids().has("pl_m_points"))
	rig.fake.api_features = ["sketch_3d", "plane.square_to_line"]
	await rig.ed.load_server_features()
	rig.ed._update_options()
	await option("pl_m_line")
	say("one that has it: picked lines are asked for", rig.ed.state == "pick_curves" and ids().has("pl_slide") and rig.table.props.option_button("apply").disabled and not rig.table.props._sliders["pl_slide"].editable)

	await laser_to(on_line("ab"))
	await rig.pull()
	await rig.frames(3)
	var a := Vector3(side, 0, 0)
	say("a line of a 3D sketch is picked", body() == {"plane_type": "square_to_line", "along": along_ab(), "from_end": false, "at_fraction": 0.5})
	say("...and the plane is shown in its middle, square to it", new_at().is_equal_approx(a + Vector3(0, 45, 0)) and absf(rig.ed.markers._new.basis.z.normalized().y) > 0.999)
	var slider: HSlider = rig.table.props._sliders["pl_slide"]
	slider.value = 0.2
	say("the slider moves it, and is not made again meanwhile", new_at().is_equal_approx(a + Vector3(0, 18, 0)) and rig.table.props._sliders["pl_slide"] == slider and is_equal_approx(slider.value, 0.2))
	say("...the panel says how far", rig.table.props.option_button("pl_place").text == "At 20 %")
	await option("pl_unit")
	say("...or in mm", rig.table.props.option_button("pl_place").text == "At 18 mm" and is_equal_approx(body()["at_distance"], 18.0) and not body().has("at_fraction"))
	await option("pl_from_end")
	say("from the other end", new_at().is_equal_approx(a + Vector3(0, 72, 0)) and body()["from_end"])
	await option("pl_place")
	rig.main._keyboard._text = "30"
	rig.main._keyboard._key_pressed("OK")
	await rig.frames(2)
	say("a place that is typed", is_equal_approx(body()["at_distance"], 30.0) and new_at().is_equal_approx(a + Vector3(0, 60, 0)))
	await option("pl_place")
	rig.main._keyboard._text = "300"
	rig.main._keyboard._key_pressed("OK")
	await rig.frames(2)
	say("...one beyond the line is not taken, and it says how long that is", is_equal_approx(body()["at_distance"], 30.0) and said("from 0 to 90 mm"))
	await option("pl_at:1")
	say("Start, Middle and End are one press", is_equal_approx(body()["at_distance"], 90.0))

	await option("pl_pick_vertex")
	await laser_to(points["e"])
	await rig.pull()
	await rig.frames(3)
	say("a point for it to go through", body() == {"plane_type": "square_to_line", "along": along_ab(), "from_end": false, "through": {"sketch_3d_ref": {"feature_id": SKETCH, "entity_type": "point", "entity_id": "e"}}})
	say("...the plane is shown where that is square to the line, and the slider is gone", new_at().is_equal_approx(a + Vector3(0, 90, 0)) and not ids().has("pl_slide") and ids().has("pl_let_go"))
	await option("pl_let_go")
	say("...let go of again", ids().has("pl_slide") and rig.ed.state == "pick_curves")

	await edge_pick()
	await made()
	await again()
	quit()


func pure() -> void:
	var way := PackedVector3Array([Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 30, 0)])
	say("a place along a line of pieces is by length", SquarePlane.place(way, 0.5, false)["at"].is_equal_approx(Vector3(10, 10, 0)) and SquarePlane.place(way, 0.0, true)["at"].is_equal_approx(way[2]))
	say("a point beside the end of a straight line is square to it beyond the end", SquarePlane.nearest(way.slice(0, 2), Vector3(15, 4, 0))["at"].is_equal_approx(Vector3(15, 0, 0)))
	say("...on a bent one the nearest place counts", SquarePlane.nearest(way, Vector3(20, 50, 0))["at"].is_equal_approx(way[2]))
	say("the row says where it is", SquarePlane.summary({"at_fraction": 0.25}) == "square to a line, at 25 %" and SquarePlane.summary({"at_distance": 12.5, "from_end": true}) == "square to a line, at 12.5 mm from its end"
			and SquarePlane.summary({"through": {}}) == "square to a line, through a point" and SquarePlane.summary({"at_distance": 9.0, "warnings": ["line_too_short"]}).ends_with("shorter now: at its end"))


func edge_pick() -> void:
	var copy: Node3D = rig.table.table_copy
	var bodies: Dictionary = copy.get_meta("topology", {})
	var got := {}
	for id in bodies:
		for i in bodies[id].get("edges", {}):
			var pairs := TopologyPick.edge_points(copy, id, i)
			if got.is_empty() and pairs.size() == 2:
				var mid := pairs[0].lerp(pairs[1], 0.4)
				await laser_to([mid.x, mid.y, mid.z])
				if rig.ed._hover_face.get("kind", "") == "edge":
					await rig.pull()
					got = {"id": rig.ed.edges[0]["body_id"], "i": rig.ed.edges[0]["index"]}
	say("an edge of the part takes the line's place", rig.ed.edges.size() == 1 and rig.ed.curve_picks.is_empty() and body()["along"] == {"edge_ref": {"body_id": got["id"], "shape_type": "edge", "index": got["i"]}})
	await laser_to(on_line("ab"))
	await rig.pull()
	say("...and a line the edge's", rig.ed.edges.is_empty() and body()["along"] == along_ab())


func made() -> void:
	await option("pl_unit")
	await option("pl_at:0")
	rig.ed.on_option_slid("pl_slide", 0.25)
	await rig.ed.on_option("apply")
	await rig.frames(6)
	var calls: Array = rig.calls_to("create-plane-features")
	say("Make plane sends it once", calls.size() == 1 and calls[0][1]["at_fraction"] == 0.25 and calls[0][1]["plane_type"] == "square_to_line")
	say("...and the one that was shown goes", rig.ed.markers._new.visible == false)


func again() -> void:
	## As the server answers a plane: every key is there.
	var row := {"id": "SQ", "type": "create_plane", "plane_type": "square_to_line", "face_refs": [], "offset": null, "along": {"sketch_id": null, "entity_type": null, "entity_id": null, "edge_ref": null, "curve_feature_id": null,
			"sketch_3d_feature_id": SKETCH, "sketch_3d_line_id": "ab"}, "through": null, "at_fraction": null, "at_distance": 18.0, "from_end": true, "line_length": 90.0, "fraction_in_use": 0.2, "distance_in_use": 18.0,
			"warnings": [], "origin": [side, 72, 0], "normal": [0, 1, 0], "x_axis": [1, 0, 0], "y_axis": [0, 0, -1]}
	rig.fake.feature_rows["PART_BOX"].append(row)
	await rig.table.build.reload()
	rig.ed.sync_plane_markers()
	say("a plane made that way is drawn, and its row says what it is", rig.ed.markers._custom.has("plane:SQ") and tool.summary(row, []) == "square to a line, at 18 mm from its end")
	say("...it can be edited, an offset one can not", rig.table.build.can_edit("SQ") and not tool.edits_row({"plane_type": "offset_face"}))
	await rig.table.build.select("SQ")
	await rig.table.build.edit_selected()
	await rig.frames(6)
	say("Edit opens it where it is", not ids().has("pl_m_line") and new_at().is_equal_approx(Vector3(side, 72, 0)) and rig.table.props.option_button("pl_place").text == "At 18 mm")
	rig.ed.on_option_slid("pl_slide", 0.5)
	await rig.ed.on_option("apply")
	await rig.frames(6)
	var calls: Array = rig.calls_to("create-plane-features/SQ")
	say("Apply sends where it goes, not what it is", calls.size() == 1 and calls[0][0].begins_with("PATCH") and calls[0][1] == {"along": along_ab(), "from_end": true, "at_distance": 45.0})
	var step: Variant = rig.ed.feature_stack.back()
	await gone_on(row)
	say("...and Undo has where it was", step is Dictionary and step["payload"] == {"along": along_ab(), "from_end": true, "at_distance": 18.0})


func gone_on(row: Dictionary) -> void:
	## Other features come after the plane: an edge or a corner of the part on the table has another number than in the part the plane is made on.
	var on_edge := row.duplicate(true)
	on_edge["id"] = "SQ2"
	on_edge["along"] = {"edge_ref": {"body_id": rig.table.table_copy.get_meta("topology").keys()[0], "shape_type": "edge", "index": rig.table.table_copy.get_meta("topology").values()[0]["edges"].keys()[0]}}
	rig.fake.feature_rows["PART_BOX"].append(on_edge)
	for last in [true, false]:
		if not last:
			rig.fake.feature_rows["PART_BOX"].append({"id": "F9", "type": "fillet", "edge_refs": []})
		await rig.table.build.reload()
		await rig.table.build.select("SQ2")
		await rig.table.build.edit_selected()
		await rig.frames(6)
		var is_shown := new_at().is_finite()
		await option("pl_pick_vertex")
		var caught := false
		var box: AABB = rig.table.table_copy.get_aabb()
		for i in 8: # (some of its corners are behind it)
			var corner := box.get_endpoint(i)
			corner = corner.move_toward(box.get_center(), 1.0)
			await laser_to([corner.x, corner.y, corner.z])
			caught = caught or rig.ed._hover_face.get("kind", "") == "vertex" and not rig.ed._hover_face.has("in_3d")
		if last:
			say("a plane on an edge, with nothing after it: it is shown, and a corner can be picked", is_shown and caught and not rig.ed.part_went_on())
		else:
			say("...its length is still known, so it stays at its mm", is_equal_approx(SquarePlane.length(rig.ed), 90.0) and is_equal_approx(rig.ed.options["pl_at"], 0.2) and rig.table.props.option_button("pl_place").text == "At 18 mm" and is_equal_approx(body()["at_distance"], 18.0))
			say("...with a feature after it: not shown on a wrong edge, and no corner is taken", not is_shown and not caught and ids().has("pl_info"))
			await laser_to(points["e"])
			say("...a point of a 3D sketch still is", rig.ed._hover_face.get("in_3d", false))
		rig.table.manager.deactivate()
		await rig.frames(4)
