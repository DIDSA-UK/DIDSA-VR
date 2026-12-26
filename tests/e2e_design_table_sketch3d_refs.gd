extends "res://tests/e2e_design_table_sketch3d_part.gd"
## Talks to a real backend, LOCAL ONLY (as the other e2e_*.gd tests): a frame drawn on the corners of a part becomes a body, through the table: one Pull, one Mirror, a
## Sweep of a circle along two of its lines, the Sweep edited, and every tool that takes a line or a point of a 3D sketch asked of the server. Then a used line is
## deleted, and all of it is undone to the start. With a renderer and a folder it only goes as far as the sweep and takes a picture of it:
## xvfb-run -a godot --path . --script res://tests/e2e_design_table_sketch3d_refs.gd -- <folder>
## Run: DIDSA_NO_LANDING=1 "$GODOT" --headless --path . --script res://tests/e2e_design_table_sketch3d_refs.gd      (needs secrets.cfg and tools/start_backend.sh)

var tube := "" ## the 3D sketch
var circle := "" ## the profile


func _init() -> void:
	if not await boot_real():
		quit()
		return
	await box()
	await profile()
	await frame()
	await sweep()
	if await picture():
		quit() # (drawing every frame of the rest takes minutes without a graphics card)
		return
	await edited()
	await others()
	await changed()
	await undone()
	quit()


func box() -> void:
	await rig.ed.begin_sketch({"fixed": "XY"})
	rig.table.manager.activate("rectangle")
	await rig.ed.session.tap({"uv": Vector2(0, 0), "id": ""})
	await rig.ed.session.tap({"uv": Vector2(80, 50), "id": ""})
	rig.table.manager.activate("extrude")
	rig.ed.options["boss"] = true
	rig.ed.options["depth"] = 40.0
	await rig.ed.apply_feature()
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane" and not rig.table.is_blank(), 900)
	say("a box", rig.table.part_box().is_equal_approx(AABB(Vector3.ZERO, Vector3(80, 50, 40))))


func line_at(mm: Array) -> String:
	## The line of the closed sketch whose middle is there.
	for one in rig.ed.rest_sketches_3d.lines:
		if ((one["ends"][0] + one["ends"][1]) / 2.0).distance_to(Vector3(mm[0], mm[1], mm[2])) < 0.01:
			return one["entity_id"]
	return ""


func frame() -> void:
	## A leg of 50 up from the corner at 0 0 40, a beam of 60 along X; the beam pulled up by 20; all of it mirrored about the end of the beam.
	await ts.start()
	await laser_to([0, 0, 40])
	await pull()
	await tip_to([0, 0, 90])
	await type("50")
	await pull()
	await tip_to([60, 0, 90])
	await type("60")
	await pull()
	await b()
	say("a frame from a corner of the box", state().lines.size() == 2 and state().relations.any(func(r: Dictionary) -> bool: return r["kind"] == "follow") and ts.session.notice() == "")
	await pad("tool:1")
	await pad("z")
	await tip_to([60, 0, 110])
	await type("20")
	var made: int = ts.session.look().preview.lines.size()
	await pull()
	var pulled: int = state().lines.size()
	say("pulled up", made > 0 and pulled == 2 + made and ts.session.notice() == "")
	await pad("tool:2")
	await tip_to([60, 0, 90])
	made = ts.session.look().preview.lines.size()
	await pad("x")
	await pull()
	say("mirrored", made > 0 and state().lines.size() > pulled and ts.session.notice() == "" and state().points.any(func(p: Dictionary) -> bool: return G.same(state().place_of(p["id"]), G.v(120, 0, 90))))
	await pad("exit")
	await rig.settle(func() -> bool: return not ts.is_open(), 900)
	await rig.settle(func() -> bool: return rig.table.build.features.any(func(f: Dictionary) -> bool: return f["type"] == "sketch_3d"), 900)
	await rig.frames(5)
	tube = (await row_of("sketch_3d"))["id"]


func profile() -> void:
	## A circle of radius 4 round the foot of the leg, on the top of the box.
	await rig.ed.begin_sketch({"face": {"body_id": (await row_of("extrude"))["id"], "index": top_index((await row_of("extrude"))["id"])}})
	rig.table.manager.activate("circle")
	for at in [Vector3(0, 0, 40), Vector3(4, 0, 40)]:
		await rig.ed.session.tap({"uv": rig.SketchMath.to_sheet(at, rig.ed.session.plane), "id": ""})
	circle = rig.ed.session.feature_id
	rig.table.manager.deactivate()
	rig.ed.end_sketch()
	await rig.table.build.reload()
	await rig.settle(func() -> bool: return rig.ed.rest_sketches != null and rig.ed.rest_sketches.sketches.has(circle), 900)
	await rig.frames(5)


func pull_line(mm: Array) -> void:
	await laser_to(mm, 0.4)
	await rig.pull()
	await rig.frames(2)


func pick_profile() -> void:
	rig.ed._hover_face = rig.ed.rest_sketches.candidates().filter(func(c: Dictionary) -> bool: return c["sketch_feature_id"] == circle)[0].duplicate()
	rig.ed._pick_sketch()
	await rig.settle(func() -> bool: return rig.ed.state != "pick_curves" or not rig.ed._sketch_picks_loading, 900)


func box_of(node: Node3D) -> AABB:
	return node.mesh.get_aabb()


func sweep() -> void:
	rig.table.manager.activate("sweep")
	await rig.settle(func() -> bool: return rig.ed.state == "pick_sketch", 900)
	await pick_profile()
	await pull_line([0, 0, 72])
	await pull_line([35, 0, 90])
	say("the leg and the beam are picked for the path", rig.ed.curve_picks.size() == 2 and rig.ed.curve_picks.all(func(c: Dictionary) -> bool: return c.has("in_3d")))
	rig.ed.options["new_body"] = true
	await rig.ed.apply_feature()
	await rig.settle(func() -> bool: return rig.ed.preview_feature_id == "" and rig.table.build.features.any(func(f: Dictionary) -> bool: return f["type"] == "sweep"), 900)
	await rig.frames(5)
	var row := await row_of("sweep")
	var size: AABB = rig.table.part_box()
	say("the sweep of a circle along them is a body: up the leg and along the beam", row.get("warnings") == [] and absf(size.end.z - 94.0) < 0.5 and absf(size.position.x + 4.0) < 0.5 and absf(size.position.z) < 0.01)
	say("...the 3D sketch it used is hidden, as its profile is", rig.table.build.is_hidden(tube) and rig.table.build.is_hidden(circle))


func picture() -> bool:
	## The finished sweep with the sketch it follows. False when none was asked for.
	var given := OS.get_cmdline_user_args()
	if given.is_empty() or DisplayServer.get_name() == "headless":
		return false
	DirAccess.make_dir_recursive_absolute(given[0])
	await rig.table.build.toggle_hidden(tube)
	for light in root.find_children("*", "Light3D", true, false):
		light.light_energy *= 0.25 # (the grey of a body is burnt out to white otherwise)
	rig.ed.markers.set_fixed_hidden(true)
	var port := SubViewport.new()
	port.size = Vector2i(1500, 1000)
	port.msaa_3d = Viewport.MSAA_4X
	port.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(port)
	var camera := Camera3D.new()
	port.add_child(camera)
	port.world_3d = root.world_3d
	camera.current = true
	rig.r.global_transform = Transform3D(Basis.IDENTITY, Vector3(3, 3, 3))
	var to := world([45, 10, 60])
	var from: Vector3 = to + (rig.table._camera.global_position - to).normalized() * 0.42 + Vector3(-0.16, 0.0, 0)
	camera.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)
	camera.fov = 40.0
	await rig.frames(8)
	await RenderingServer.frame_post_draw
	port.get_texture().get_image().save_png(given[0].path_join("sweep.png"))
	return true


func edited() -> void:
	var id: String = (await row_of("sweep"))["id"]
	await rig.ed.begin_tool_edit(id)
	await rig.settle(func() -> bool: return rig.ed.sketch_picks != null and not rig.ed._sketch_picks_loading, 900)
	await rig.frames(5)
	say("Edit shows its two lines", rig.ed.curve_picks.size() == 2 and rig.ed.highlight.set_nodes().size() == 2)
	await pull_line([35, 0, 90])
	say("...a pull takes the beam out", rig.ed.curve_picks.size() == 1)
	await rig.ed.apply_feature()
	await rig.settle(func() -> bool: return rig.ed.editing.is_empty(), 900)
	await rig.frames(5)
	var row := await row_of("sweep")
	say("...and the body is only the leg", row["path_refs"].size() == 1 and row["path_refs"][0]["sketch_3d_feature_id"] == tube and row["warnings"] == [] and absf(rig.table.part_box().end.z - 90.0) < 0.5)
	await rig.ed.undo()
	await rig.frames(5)
	row = await row_of("sweep")
	say("Undo brings the beam back", row["path_refs"].size() == 2 and row["warnings"] == [] and absf(rig.table.part_box().end.z - 94.0) < 0.5)


func ref(line: String, type := "line") -> Dictionary:
	return {"sketch_3d_ref": {"feature_id": tube, "entity_type": type, "entity_id": line}}


func takes(what: String, req: Dictionary, check := Callable()) -> void:
	## Whether the server makes the feature that the tool asks for. It is taken away again.
	var r: Dictionary = await rig.ed.features.post(rig.ed.part_id, req)
	if not r["ok"]:
		print("  ", what, ": ", r["error"])
	say("the server takes " + what, req["ok"] and r["ok"] and (not check.is_valid() or check.call()))
	if r["ok"]:
		await rig.ed.features.delete_feature(rig.ed.part_id, r["id"])


func others() -> void:
	## Each of the other tools, picked with the laser in the mirrored half, which has no body round it, and asked of the server.
	var ed = rig.ed
	await rig.table.build.toggle_hidden(tube)
	await rig.table.build.toggle_hidden(circle)
	await rig.frames(8)
	var leg := line_at([120, 0, 65])
	var beam := line_at([90, 0, 90])
	var body: Array = [{"kind": "body", "body_id": (await row_of("sweep"))["id"], "index": -1, "key": ""}]
	ed.preview_enabled = false
	var use := func(tool: String) -> void:
		rig.table.manager.activate(tool)
		await rig.frames(8)

	await use.call("extrude")
	await pick_profile()
	await ed.on_option("ext_along")
	await rig.settle(func() -> bool: return ed.sketch_picks != null and not ed._sketch_picks_loading, 900)
	await pull_line([120, 0, 72])
	say("the leg is Extrude's direction", ed.options.get("ext_along") == ref(leg))
	await takes("a line as the direction of Extrude", ed.tools["extrude"].request(ed))

	await use.call("revolve")
	await pick_profile()
	await pull_line([120, 0, 72])
	say("the leg is not in the plane of the circle, and Revolve says so", rig.table.status() == "The axis must lie in the plane of the sketch. Pick another one." and ed.revolve_axis == "")

	await use.call("pattern")
	ed.bodies = body.duplicate(true)
	await ed.on_option("pat_circ")
	await rig.settle(func() -> bool: return ed.sketch_picks != null and not ed._sketch_picks_loading, 900)
	await rig.frames(5)
	await pull_line([95, 0, 90])
	await takes("a line as the axis of a circular Pattern", ed.tools["pattern"].request(ed), func() -> bool: return ed.axis_refs() == [ref(beam)])
	await ed.on_option("pat_rect")
	await ed.on_option("pat_dir1_line")
	await takes("...and as the direction of a rectangular one", ed.tools["pattern"].request(ed))

	await use.call("move_body")
	ed.bodies = body.duplicate(true)
	await ed.on_option("mb_rot_pick")
	await pull_line([95, 0, 90])
	ed.options["mb_rot_angle"] = 30.0
	await takes("a line as the axis of Move Body", ed.tools["move_body"].request(ed), func() -> bool: return ed.options["mb_rot_kept"] == ref(beam))

	await use.call("move_face")
	var extruded: String = (await row_of("extrude"))["id"]
	ed.faces = [{"kind": "face", "body_id": extruded, "index": top_index(extruded), "key": ""}]
	await ed.on_option("mf_pick_axis")
	await pull_line([120, 0, 72])
	ed.options["mf_offset"] = 3.0
	await takes("a line as the direction of Move Face", ed.tools["move_face"].request(ed), func() -> bool: return ed.options["mf_ref"] == ref(leg))

	await use.call("create_plane")
	await ed.on_option("pl_m_points")
	for at in [[120, 0, 40], [120, 0, 90], [60, 0, 110]]:
		await pull_line(at)
	say("three points of it are picked for a Plane", ed.vertices.size() == 3 and ed.vertices.all(func(v: Dictionary) -> bool: return v.has("in_3d")))
	await takes("three points for a Plane", ed.tools["create_plane"].request(ed))
	rig.table.manager.deactivate()
	await rig.frames(5)
	await in_plane(line_at([30, 0, 110]))
	ed.preview_enabled = true


func top_index(body_id: String) -> int:
	## The number of the face of the box at z 40.
	var copy: MeshInstance3D = rig.table.table_copy
	var ids: Array = copy.get_meta("body_ids")
	var faces: Array = copy.get_meta("face_ids")
	for i in ids.size():
		if str(ids[i]) == body_id and rig.TopologyPick.face_triangles(copy, body_id, int(faces[i])).size() > 0 \
				and Array(rig.TopologyPick.face_triangles(copy, body_id, int(faces[i]))).all(func(p: Vector3) -> bool: return absf(p.z - 40.0) < 0.01):
			return int(faces[i])
	return -1


func in_plane(line: String) -> void:
	## A closed shape on XZ, where the frame is: Revolve goes round a line of it.
	var ed = rig.ed
	await ed.begin_sketch({"fixed": "XZ"})
	rig.table.manager.activate("circle")
	var uv := func(p: Vector3) -> Vector2: return rig.SketchMath.to_sheet(p, ed.session.plane)
	await ed.session.tap({"uv": uv.call(Vector3(30, 0, 130)), "id": ""})
	await ed.session.tap({"uv": uv.call(Vector3(30, 0, 134)), "id": ""})
	var id: String = ed.session.feature_id
	var own: String = ed.session.sketch_id
	rig.table.manager.deactivate()
	ed.end_sketch()
	await rig.table.build.reload()
	await rig.settle(func() -> bool: return ed.rest_sketches.sketches.has(id), 900)
	rig.table.manager.activate("revolve")
	await rig.frames(8)
	ed._hover_face = ed.rest_sketches.candidates().filter(func(c: Dictionary) -> bool: return c["sketch_feature_id"] == id)[0].duplicate()
	ed._pick_sketch()
	ed.revolve_axis = ""
	ed._hover_face = ed.rest_sketches_3d.lines.filter(func(l: Dictionary) -> bool: return l["entity_id"] == line)[0].duplicate()
	ed._pick_sketch()
	await takes("a line in the plane of the sketch as the axis of Revolve", ed.tools["revolve"].request(ed), func() -> bool: return ed.tools["revolve"].request(ed)["body"]["axis"] == ref(line) and own != "")
	rig.table.manager.deactivate()
	await rig.ed.features.delete_feature(rig.ed.part_id, id)
	await rig.table.build.reload()
	ed.feature_stack.erase(id)
	await rig.frames(5)
	await guided()


func guided() -> void:
	## A Loft between two circles that touch the mirrored leg at its ends, with it as the guide.
	var ed = rig.ed
	var made: Array = []
	for z in [40.0, 90.0]:
		var plane: Dictionary = (await post("create-plane-features", {"plane_type": "offset_face", "face_refs": [{"fixed_plane": "XY"}], "offset": z}))["json"]
		await rig.table.build.reload()
		await ed.begin_sketch({"plane_feature_id": plane["id"], "plane": rig.SketchMath.basis_from_plane_response(plane)})
		rig.table.manager.activate("circle")
		for at in [Vector3(126, 0, z), Vector3(120, 0, z)]:
			await ed.session.tap({"uv": rig.SketchMath.to_sheet(at, ed.session.plane), "id": ""})
		made.append_array([plane["id"], ed.session.feature_id])
		rig.table.manager.deactivate()
		ed.end_sketch()
	await rig.table.build.reload()
	await rig.settle(func() -> bool: return ed.rest_sketches.sketches.has(made[3]), 900)
	rig.table.manager.activate("loft")
	await rig.frames(8)
	for id in [made[1], made[3]]:
		ed._hover_face = ed.rest_sketches.candidates().filter(func(c: Dictionary) -> bool: return c["sketch_feature_id"] == id)[0].duplicate()
		ed._pick_sketch()
	ed.start_guide_pick()
	await rig.settle(func() -> bool: return ed.sketch_picks != null and not ed._sketch_picks_loading, 900)
	await rig.frames(5)
	await pull_line([120, 0, 72])
	ed.finish_guide_pick(true)
	await takes("a line as the guide of a Loft", ed.tools["loft"].request(ed), func() -> bool: return ed.guide_refs() == [[{"sketch_3d_feature_id": tube, "sketch_3d_line_id": line_at([120, 0, 65])}]])
	rig.table.manager.deactivate()
	await rig.frames(5)
	made.reverse()
	for id in made:
		await ed.features.delete_feature(ed.part_id, id)
		ed.feature_stack.erase(id)
	await rig.table.build.reload()
	await rig.frames(5)


func changed() -> void:
	## The beam is deleted from the sketch.
	var beam := line_at([30, 0, 90])
	await ts.reopen(tube)
	await rig.settle(func() -> bool: return ts.is_open() and ts.session.is_settled(), 900)
	await pad("select")
	ts.choosing.choose(beam)
	for o in ts.options():
		if o["text"] == "Delete" and beam != "":
			ts.on_option(o["id"])
	await settled()
	await pad("exit")
	await rig.settle(func() -> bool: return not ts.is_open() and rig.table.status().contains("lost"), 900)
	var row := await row_of("sweep")
	say("a used line that is deleted is said at once, with the way out", rig.table.status() == "Build tree: Sweep 1: lost reference. Edit it to re-select." and row["has_lost_reference"])
	rig.table.build.select(tube)
	await rig.table.build.delete_selected()
	say("Delete says what goes with the sketch", rig.table.status() == "Sure? Deleting 3D Sketch 1 also removes Sweep 1. This can't be undone. Press Delete again.")
	rig.table.build.delete_armed_id = ""


func undone() -> void:
	## Down to the box: a 2D sketch has no Undo of its own, so the box cannot go while the circle stands on it.
	await rig.ed.undo()
	await rig.frames(5)
	var row := await row_of("sweep")
	say("Undo brings the beam back, and the sweep with it", not row["has_lost_reference"] and row["warnings"] == [] and absf(rig.table.part_box().end.z - 94.0) < 0.5)
	await rig.ed.undo()
	await rig.frames(5)
	say("...then the sweep goes", (await row_of("sweep")).is_empty() and rig.table.part_box().is_equal_approx(AABB(Vector3.ZERO, Vector3(80, 50, 40))))
	await rig.ed.undo()
	await rig.frames(5)
	say("...and the frame: the box and the circle on its top are left, as at the start", (await rows_now()).map(func(f: Dictionary) -> String: return f["type"]) == ["sketch", "extrude", "create_plane", "sketch"] and rig.ed.feature_stack.size() == 1)
	await rig.ed.redo()
	await rig.frames(5)
	await rig.ed.redo()
	await rig.frames(5)
	row = await row_of("sweep")
	say("Redo makes the frame again, and the sweep along it", row.get("warnings") == [] and absf(rig.table.part_box().end.z - 94.0) < 0.5 and row["path_refs"][0]["sketch_3d_feature_id"] != tube)
