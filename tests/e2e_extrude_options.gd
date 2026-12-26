extends SceneTree
## Talks to a real backend, same caveat as the other e2e_*.gd tests (LOCAL ONLY, never against a shared backend): Phase 7.1's Extrude options on the
## design table against the real feature schemas. A 60 x 40 rectangle extruded 20 mm is a 48000 mm3 solid; Both sides spans -10 to +10; a thin wall of
## 2 mm is a hollow shell of the expected volume in each direction (outward / inward / symmetric); a draft widens it; a wall and a draft together are
## refused by the backend with its own message; Edit from the Build row turns the wall off (an explicit null) and Undo brings it back.
## Then the extrude plan's options (DIDSA-CAD docs/extrude-worker-briefs.md, brief E): an open line's wall on each side, through all, up to a face (made
## and re-picked in an Edit), a direction, picking one of two profiles, and a thin Sweep of a closed and an open profile.
## Run: "$GODOT" --headless --path . --script res://tests/e2e_extrude_options.gd
## Needs secrets.cfg to point at a running backend (a throwaway CAD_API_KEY, see docs/status.md "How this has been worked on").

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const TopologyPick := preload("res://scripts/topology_pick.gd")
const SketchMath := preload("res://scripts/design_table/sketch_math.gd")

var main
var table
var asked: Array = [] ## what the table said when it kept a part instead of starting a new one


func wait_for(pred: Callable, frames := 900) -> bool:
	for i in frames:
		if pred.call():
			return true
		await process_frame
	return false


func volume(ed) -> float:
	## Total volume of the part's bodies (mm3) from the backend, not the mesh.
	var res: Dictionary = await ed.api.request(HTTPClient.METHOD_GET, "/document/parts/%s/mass-properties" % ed.part_id)
	var total := 0.0
	if bool(res.get("ok", false)):
		for v in (res["json"]["body_volumes"] as Dictionary).values():
			total += float(v)
	return total


func near(a: float, b: float, tolerance := 0.01) -> bool:
	return absf(a - b) <= absf(b) * tolerance


func new_rect_part(ed) -> MeshInstance3D:
	var before = table.seated
	await table.new_part()
	await wait_for(func() -> bool: return ed.state == "pick_plane" and table.seated != null and table.seated != before)
	await ed.begin_sketch({"fixed": "XY"})
	table.manager.activate("rectangle")
	await ed.session.tap({"uv": Vector2(0, 0)})
	await ed.session.tap({"uv": Vector2(60, 40)})
	table.manager.activate("extrude")
	ed.options["boss"] = true
	ed.options["depth"] = 20.0
	for key in ["ext_sym", "ext_thin", "ext_draft"]:
		ed.options[key] = false
	return table.seated


func new_sketch(ed, plane := "XY", fresh := true) -> void:
	if fresh:
		var before = table.seated
		await table.new_part()
		if table.seated == before and before != null:
			asked.append(table.status()) # (a part with sketches and no body: it is discarded the second time)
			await table.new_part()
		await wait_for(func() -> bool: return ed.state == "pick_plane" and table.seated != null and table.seated != before)
	await ed.begin_sketch({"fixed": plane})


func draw(ed, tool_id: String, points: Array) -> void:
	table.manager.activate(tool_id)
	for p in points:
		await ed.session.tap({"uv": p, "id": ""})
	if tool_id == "line":
		ed.session.finish_chain()


func extrude(ed, depth := 20.0, boss := true) -> void:
	table.manager.activate("extrude")
	await ed.load_server_features()
	ed.options["boss"] = boss
	ed.options["depth"] = depth
	ed.options["new_body"] = false
	ed.options["flip"] = false
	for key in ["ext_sym", "ext_thin", "ext_draft"]:
		ed.options[key] = false


func top_face() -> Dictionary:
	## The highest face of the part on the table that looks up: {body_id, index, centre}.
	var copy: MeshInstance3D = table.table_copy
	var ids: Array = copy.get_meta("body_ids")
	var faces: Array = copy.get_meta("face_ids")
	var best := {}
	for i in ids.size():
		var pl := SketchMath.plane_from_face_triangles(TopologyPick.face_triangles(copy, str(ids[i]), int(faces[i])))
		if not pl.is_empty() and pl["n"].dot(Vector3(0, 0, 1)) > 0.99 and (best.is_empty() or pl["origin"].z > best["centre"].z):
			best = {"body_id": str(ids[i]), "index": int(faces[i]), "centre": pl["origin"]}
	return best


func slanted_edge() -> Dictionary:
	## A straight edge of the part on the table that climbs the 3-4-5 slope, as a picked entity.
	var topology: Dictionary = table.table_copy.get_meta("topology")
	for body_id in topology:
		var edges: Dictionary = topology[body_id]["edges"]
		for i in edges:
			var pts: PackedVector3Array = edges[i]
			if pts.size() >= 2 and absf(absf((pts[pts.size() - 1] - pts[0]).normalized().z) - 0.6) < 0.01:
				return {"kind": "edge", "body_id": str(body_id), "index": int(i)}
	return {}


func pick_end_face(ed) -> void:
	await wait_for(func() -> bool: return ed.state == "pick_extrude" and ed.picks.ready())
	for i in 10:
		await process_frame
	var top := top_face()
	ed._hover_plane = ""
	ed._hover_face = {"kind": "face", "body_id": top["body_id"], "index": top["index"]}
	ed.picks._hover_point = top["centre"]
	await ed.picks.pick()


func _initialize() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("res://secrets.cfg") != OK:
		print("SMOKE SKIPPED: no secrets.cfg, this test needs a running local backend, see tests/README.md")
		quit()
		return
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	UiFeedback.reduce_motion = true
	var origin: XROrigin3D = main.get_node("XROrigin3D")
	origin.get_node("XRCamera3D").position = Vector3(0, 1.6, 0)
	main.assembly_root.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), Vector3(0, 1.0, -1.0))
	main.backend_url = str(cfg.get_value("backend", "url"))
	main.api_key = str(cfg.get_value("backend", "api_key"))
	table = main.design_table
	table.configure_backend(main.backend_url, main.api_key)
	table.surface.settle_seconds = 0.0
	var ed = table.editor
	await main.new_assembly()

	# --- Both sides: a 20 mm depth spans -10 to +10 about the sketch plane
	var node: MeshInstance3D = await new_rect_part(ed)
	ed.options["ext_sym"] = true
	await ed.apply_feature()
	await wait_for(func() -> bool: return not table.is_blank())
	var box := node.get_aabb()
	print("SMOKE Both sides: a 20 mm depth spans -10 to +10 on the real backend (60 x 40 x 20): ", absf(box.size.z - 20.0) < 0.5 and absf(box.position.z + 10.0) < 0.5, " ", box)
	var solid := await volume(ed)
	print("SMOKE ...and the volume is 48000 mm3: ", near(solid, 48000.0), " ", solid)

	# --- Thin wall, 2 mm, outward: made, then Edit moves it inward and then to the middle (same Edit path, one PATCH each)
	node = await new_rect_part(ed)
	ed.options["ext_thin"] = true
	ed.options["ext_wall"] = 2.0
	ed.options["ext_dir"] = "outward"
	await ed.apply_feature()
	await wait_for(func() -> bool: return not table.is_blank())
	var b = table.build
	await wait_for(func() -> bool: return b.features.size() == 2)
	var extrude_id := str(b.features[1]["id"])
	var outward := await volume(ed)
	print("SMOKE Thin wall 2 mm outward is a hollow shell of (64 x 44 - 60 x 40) x 20 = 8320 mm3: ", near(outward, 8320.0), " ", outward)
	print("SMOKE ...the Build row says so: ", b.features[1].get("thickness") != null and str(b.features[1].get("thickness_direction")) == "outward" and BuildTree.summary(b.features, 1).contains("wall 2"))
	await ed.begin_tool_edit(extrude_id)
	print("SMOKE Edit on the Build row opens the Extrude tool with the wall and its side loaded: ", not ed.editing.is_empty() and bool(ed.options["ext_thin"]) and ed.options["ext_wall"] == 2.0 and str(ed.options["ext_dir"]) == "outward" and float(ed.options["depth"]) == 20.0)
	ed.options["ext_dir"] = "inward"
	await ed.apply_feature()
	await wait_for(func() -> bool: return str(b.features[1].get("thickness_direction", "")) == "inward")
	var inward := await volume(ed)
	print("SMOKE ...changed to inward it is (60 x 40 - 56 x 36) x 20 = 7680 mm3 (the backend's own inward sign is unconfirmed in its docs: this checks it): ", near(inward, 7680.0), " ", inward)
	await ed.begin_tool_edit(extrude_id)
	ed.options["ext_dir"] = "symmetric"
	await ed.apply_feature()
	await wait_for(func() -> bool: return str(b.features[1].get("thickness_direction", "")) == "symmetric")
	var middle := await volume(ed)
	print("SMOKE ...from the middle it is (62 x 42 - 58 x 38) x 20 = 8000 mm3: ", near(middle, 8000.0), " ", middle)

	# --- Edit turns the wall off (an explicit null), Undo puts it back
	await ed.begin_tool_edit(extrude_id)
	ed.options["ext_thin"] = false
	await ed.apply_feature()
	await wait_for(func() -> bool: return b.features[1].get("thickness") == null)
	var solid_again := await volume(ed)
	print("SMOKE Edit with Thin wall off clears the wall on the backend and the part is solid again (48000 mm3): ", b.features[1].get("thickness") == null and near(solid_again, 48000.0), " ", solid_again)
	await ed.undo()
	await wait_for(func() -> bool: return b.features[1].get("thickness") != null)
	var restored := await volume(ed)
	print("SMOKE ...Undo puts the wall back (8000 mm3 again): ", b.features[1].get("thickness") != null and near(restored, 8000.0), " ", restored)

	# --- A wall and a draft together: the tool refuses, and the backend refuses the same thing with its own words
	var sketch_id := str(b.features[0]["id"])
	var both: Dictionary = await ed.api.request(HTTPClient.METHOD_POST, "/document/parts/%s/extrude-features" % ed.part_id,
		{"sketch_feature_id": sketch_id, "extrude_type": "boss", "start_distance": 0.0, "end_distance": 5.0, "target_body_ids": [], "thickness": 1.0, "draft_angle": 5.0})
	print("SMOKE The backend refuses a wall and a draft together (a 4xx with a reason): ", not bool(both.get("ok", true)) and str(both.get("error", "")) != "", " ", both.get("error", ""))

	# --- Draft: a 5 degree outward taper over 20 mm makes the part wider at the top, so more volume than the straight prism
	node = await new_rect_part(ed)
	ed.options["ext_draft"] = true
	ed.options["ext_angle"] = 5.0
	ed.options["ext_draft_out"] = true
	await ed.apply_feature()
	await wait_for(func() -> bool: return not table.is_blank())
	var drafted := await volume(ed)
	var top := node.get_aabb().size
	print("SMOKE Draft 5 degrees outward over 20 mm: wider than the sketch (more than 48000 mm3, and a bounding box wider than 60 x 40) on the real backend: ", drafted > 49000.0 and top.x > 61.0 and top.y > 41.0, " ", drafted, " ", top)
	# --- An open line (an L: 60 along, then 40 up), a 2 mm wall 20 mm high, on each side
	var line := [Vector2(0, 0), Vector2(60, 0), Vector2(60, 40)]
	var sides := {}
	for side in ["outward", "inward", "symmetric"]:
		await new_sketch(ed)
		await draw(ed, "line", line)
		await extrude(ed)
		ed.options["ext_wall"] = 2.0
		ed.options["ext_dir"] = side
		await ed.apply_feature()
		sides[side] = await volume(ed)
	print("SMOKE An open line's wall on Side 1 (inside the L) is (60 + 40 - 2) x 2 x 20 = 3920 mm3: ", near(sides["outward"], 3920.0), " ", sides["outward"], " ", table.status())
	print("SMOKE ...Side 2 (outside) is bigger, and Both sides is 100 x 2 x 20 = 4000 mm3: ", sides["inward"] > sides["outward"] + 100.0 and near(sides["symmetric"], 4000.0), " ", sides)

	# --- Through all, both ways, from a sketch on XY through a 60 x 40 x 20 box
	await new_sketch(ed)
	await draw(ed, "rectangle", [Vector2(0, 0), Vector2(60, 40)])
	await extrude(ed)
	await ed.apply_feature()
	await wait_for(func() -> bool: return not table.is_blank())
	await new_sketch(ed, "XY", false)
	await draw(ed, "rectangle", [Vector2(10, 10), Vector2(20, 20)])
	await extrude(ed, 5.0, false)
	table.manager.activate("extrude")
	ed.tools["extrude"].handle_option(ed, "ext_end_through_all")
	ed.tools["extrude"].handle_option(ed, "ext_both")
	await ed.apply_feature()
	var holed := await volume(ed)
	print("SMOKE A cut through all, both ways, takes 10 x 10 x 20 out of 48000 mm3 (46000): ", near(holed, 46000.0), " ", holed, " ", table.status())

	# --- One way only, from a sketch on the top face: nothing is left uncut at the sketch plane
	for end in ["through_all", "up_to_face"]:
		await new_sketch(ed)
		await draw(ed, "rectangle", [Vector2(0, 0), Vector2(60, 40)])
		await extrude(ed)
		await ed.apply_feature()
		await wait_for(func() -> bool: return not table.is_blank() and not top_face().is_empty())
		var up := top_face()
		await ed.begin_sketch({"face": {"body_id": up["body_id"], "index": up["index"]}})
		var mid: Vector2 = ed.view.sheet_centre
		await draw(ed, "rectangle", [mid + Vector2(-5, -5), mid + Vector2(5, 5)])
		await extrude(ed, 5.0, false)
		ed.tools["extrude"].handle_option(ed, "ext_end_" + end)
		if end == "up_to_face":
			await wait_for(func() -> bool: return ed.state == "pick_extrude" and ed.picks.ready())
			ed._hover_face = {}
			ed._hover_plane = "XY"
			ed.picks._hover_point = Vector3.ZERO
			await ed.picks.pick()
		await ed.apply_feature()
		var cut := await volume(ed)
		print("SMOKE A one-way cut %s from the top face takes the whole 10 x 10 x 20 (46000 mm3): " % end.replace("_", " "), near(cut, 46000.0, 0.001), " ", cut, " ", table.status())

	# --- Up to a face: a cut from XY up to the box's top, picked; then an Edit that re-picks the face on the part as it was before the cut
	await new_sketch(ed)
	await draw(ed, "rectangle", [Vector2(0, 0), Vector2(60, 40)])
	await extrude(ed)
	await ed.apply_feature()
	await wait_for(func() -> bool: return not table.is_blank())
	await new_sketch(ed, "XY", false)
	await draw(ed, "rectangle", [Vector2(10, 10), Vector2(20, 20)])
	await extrude(ed, 5.0, false)
	ed.tools["extrude"].handle_option(ed, "ext_end_up_to_face")
	await pick_end_face(ed)
	await ed.apply_feature()
	var to_face := await volume(ed)
	await wait_for(func() -> bool: return b.features.size() == 4)
	print("SMOKE A cut up to the picked top face takes the whole 20 mm (46000 mm3), whatever the typed 5 mm: ", near(to_face, 46000.0), " ", to_face, " ", table.status())
	print("SMOKE ...the Build row says up to face: ", BuildTree.summary(b.features, 3).contains("up to face"), " ", BuildTree.summary(b.features, 3))
	var cut_id := str(b.features[3]["id"])
	var stored: Dictionary = (b.features[3]["end_ref"] as Dictionary).duplicate(true)
	await ed.begin_tool_edit(cut_id)
	ed.options["ext_end_ref"] = {}
	ed.tools["extrude"].handle_option(ed, "ext_face")
	await wait_for(func() -> bool: return ed.state == "pick_extrude" and ed.picks.ready())
	var rolled_back: bool = table.build.is_rolled_back_any()
	await pick_end_face(ed)
	var forward: bool = not table.build.is_rolled_back_any() and ed.options.get("ext_end_ref", {}).has("face_ref")
	await ed.apply_feature()
	var repicked := await volume(ed)
	print("SMOKE An Edit re-picks the face on the part without the cut, rolls forward again, and Apply is accepted with the same result: ", rolled_back and forward and table.status().begins_with("Changed") and near(repicked, 46000.0), " ", repicked, " ", stored, " ", table.status())

	# --- A direction: Z is the XY sketch's own normal (the same box); X lies in the sketch and is refused in words
	await new_sketch(ed)
	await draw(ed, "rectangle", [Vector2(0, 0), Vector2(60, 40)])
	await extrude(ed)
	ed.options["ext_along"] = {"fixed_axis": "x"}
	var refused: Dictionary = await ed.features.post(ed.part_id, ed.tools["extrude"].request(ed))
	print("SMOKE A direction in the sketch plane is refused in words: ", not refused["ok"] and str(refused["error"]).contains("lies in the sketch plane"), " ", refused["error"])
	ed.options["ext_along"] = {"fixed_axis": "z"}
	await ed.apply_feature()
	await wait_for(func() -> bool: return b.features.size() == 2 and b.features[1].get("direction_ref") is Dictionary)
	var along := await volume(ed)
	print("SMOKE Along Z it is the 48000 mm3 box and the direction is saved: ", near(along, 48000.0) and b.features[1].get("direction_ref") is Dictionary, " ", along)
	var along_id := str(b.features[1]["id"])
	await ed.begin_tool_edit(along_id)
	ed.options["depth"] = 10.0
	await ed.apply_feature()
	await wait_for(func() -> bool: return is_equal_approx(float(b.features[1].get("end_distance", 0.0)), 10.0))
	print("SMOKE ...an Edit of the depth keeps the direction: ", b.features[1].get("direction_ref") is Dictionary and str(b.features[1]["direction_ref"].get("fixed_axis")) == "z")
	await ed.begin_tool_edit(along_id)
	ed.tools["extrude"].handle_option(ed, "ext_along_clear")
	await ed.apply_feature()
	await wait_for(func() -> bool: return b.features[1].get("direction_ref") == null)
	print("SMOKE ...and Use normal clears it: ", b.features[1].get("direction_ref") == null)

	# --- Undo of an Edit after the sketch was opened: a plain PATCH is refused (it builds first), `restore` puts the old depth back and says it is left out
	await ed.begin_tool_edit(along_id)
	ed.options["depth"] = 15.0
	await ed.apply_feature()
	var opened := "/sketch/sketches/%s/lines" % str(b.features[0]["sketch_id"])
	var drawn: Dictionary = await ed.api.request(HTTPClient.METHOD_GET, opened, null)
	var side: Dictionary = (drawn["json"] as Array).filter(func(l): return not bool(l.get("construction", false))).back()
	await ed.api.request(HTTPClient.METHOD_DELETE, "%s/%s" % [opened, str(side["id"])], null)
	var plain: Dictionary = await ed.features.update_feature(ed.part_id, "extrude", along_id, {"end_distance": 10.0})
	await ed.undo()
	var undone: String = table.status()
	await b.reload()
	if not ed.server_has("extrude.restore"): # an older backend: the plain PATCH, refused as before
		print("SMOKE Undo after the sketch was opened, on a backend without extrude.restore, is refused in words and changes nothing: ", not plain["ok"] and is_equal_approx(float(b.features[1].get("end_distance", 0.0)), 15.0) and undone.begins_with("Couldn't take that back: "), " ", undone)
	else:
		print("SMOKE Undo after the sketch was opened puts the old depth back, which a plain PATCH can't, and says the Extrude is left out: ", not plain["ok"] and is_equal_approx(float(b.features[1].get("end_distance", 0.0)), 10.0) and undone.begins_with("Put the old value back. ") and BuildTree.summary(b.features, 1).begins_with("Left out: "), " ", undone, " ", BuildTree.summary(b.features, 1))

	# --- A direction along a body edge: a wedge's 3-4-5 slope (40 along, 30 up), so 20 mm along it rises 12 mm: 10 x 10 x 12 = 1200 mm3
	asked.clear()
	await new_sketch(ed, "XZ")
	if ed.server_has("glb.sketches"):
		print("SMOKE New part puts a part whose only Extrude is left out back without a question: it stands in the world as its sketch: ", asked.is_empty())
	elif ed.server_has("extrude.restore"):
		print("SMOKE New part asks before it discards a part whose only Extrude is left out: ", asked == [table.ONLY_SKETCHES], " ", asked)
	await draw(ed, "line", [Vector2(0, 0), Vector2(40, 0), Vector2(0, 30), Vector2(0, 0)])
	await extrude(ed)
	await ed.apply_feature()
	await wait_for(func() -> bool: return not table.is_blank() and b.features.size() == 2)
	var wedge := await volume(ed)
	await new_sketch(ed, "XY", false)
	await draw(ed, "rectangle", [Vector2(100, 100), Vector2(110, 110)])
	await extrude(ed)
	ed.options["new_body"] = true
	await ed.picks.start("along")
	var slope := slanted_edge()
	ed._hover_face = slope
	await ed.picks.pick()
	var taken: bool = ed.options.get("ext_along", {}).has("edge_ref")
	await ed.apply_feature()
	await wait_for(func() -> bool: return b.features.size() == 4)
	var slanted := await volume(ed)
	print("SMOKE 20 mm along the wedge's slope adds 10 x 10 x 12 = 1200 mm3 to it: ", taken and near(slanted - wedge, 1200.0, 0.001), " ", slanted - wedge, " ", slope, " ", table.status())
	var slanted_id := str(b.features[3]["id"])
	await ed.begin_tool_edit(slanted_id)
	ed.options["ext_along"] = {}
	ed.options["depth"] = 10.0
	await ed.picks.start("along")
	var earlier: bool = table.build.is_rolled_back_any() and ed.picks.edges_offered() and table.table_copy.get_meta("topology").size() == 1 # (the wedge alone: the edited body's own edges are not there)
	ed._hover_face = slanted_edge()
	await ed.picks.pick()
	await ed.apply_feature()
	var again := await volume(ed)
	print("SMOKE ...an Edit picks the edge again on the part as it was before, and 10 mm along it adds 600 mm3: ", earlier and not table.build.is_rolled_back_any() and near(again - wedge, 600.0, 0.001), " ", again - wedge, " ", table.status())

	# --- A plane made after the Extrude is not offered as its end, and the backend refuses it
	await new_rect_part(ed)
	await ed.apply_feature()
	await wait_for(func() -> bool: return b.features.size() == 2)
	var first_id := str(b.features[1]["id"])
	var later: Dictionary = await ed.api.request(HTTPClient.METHOD_POST, "/document/parts/%s/create-plane-features" % ed.part_id, {"plane_type": "offset_face", "face_refs": [{"fixed_plane": "XY"}], "offset": 50.0})
	await b.reload()
	await ed.begin_tool_edit(first_id)
	await ed.picks.start("end")
	var later_key := "plane:%s" % (str(later["json"].get("id", "")) if later["json"] is Dictionary else "")
	var there: bool = ed.markers._custom.has(later_key)
	var offered: bool = ed.markers.shows(later_key)
	table.manager.deactivate()
	var no: Dictionary = await ed.features.update_feature(ed.part_id, "extrude", first_id, {"end_type": "up_to_face", "end_side": "positive", "end_ref": {"plane_feature_id": later_key.trim_prefix("plane:")}})
	var refused_later: bool = not no["ok"] and str(no["error"]).contains("comes after this feature")
	print("SMOKE A plane made after the Extrude is not offered as its end, and a backend with extrude.restore refuses it in words: ", there and not offered and (refused_later or not ed.server_has("extrude.restore")), " (there: %s, offered: %s, answer: %s %s)" % [there, offered, no["error"], later.get("error", "")])

	# --- A negative wall (made in the flat app) survives an Edit
	await new_sketch(ed)
	await draw(ed, "rectangle", [Vector2(0, 0), Vector2(60, 40)])
	table.manager.activate("")
	var sk: String = ed.session.feature_id
	ed.end_sketch()
	var flat: Dictionary = await ed.api.request(HTTPClient.METHOD_POST, "/document/parts/%s/extrude-features" % ed.part_id,
		{"sketch_feature_id": sk, "extrude_type": "boss", "start_distance": 0.0, "end_distance": 20.0, "target_body_ids": [], "thickness": -2.0})
	await ed.refresh_geometry()
	await b.reload()
	await ed.begin_tool_edit(str(flat["json"].get("id", "")))
	ed.options["depth"] = 10.0
	await ed.apply_feature()
	await wait_for(func() -> bool: return is_equal_approx(float(b.features[1].get("end_distance", 0.0)), 10.0))
	print("SMOKE An Edit keeps a negative wall the flat app set: ", is_equal_approx(float(b.features[1].get("thickness", 0.0)), -2.0), " ", b.features[1].get("thickness"), " ", table.status())

	# --- Two profiles: all of them, then one picked
	await new_sketch(ed)
	await draw(ed, "rectangle", [Vector2(0, 0), Vector2(10, 10)])
	await draw(ed, "rectangle", [Vector2(20, 0), Vector2(40, 10)])
	await extrude(ed, 10.0)
	table.manager.activate("extrude")
	await ed.picks.read_profile()
	print("SMOKE Two rectangles are two profiles: ", ed.picks.profile_count() == 2, " ", ed.picks.current())
	await ed.picks.start("profiles")
	await wait_for(func() -> bool: return ed.picks.profile_node != null)
	ed._hover_face = ed.picks.profile_node.curves[0]
	await ed.picks.pick()
	await ed.apply_feature()
	var one := await volume(ed)
	print("SMOKE ...with one picked only that one is extruded (1000 or 2000 mm3, not 3000): ", near(one, 1000.0) or near(one, 2000.0), " ", one, " ", table.status())

	# --- Thin Sweep: a tube and a channel along a 30 mm path
	for case in ["tube", "channel"]:
		await new_sketch(ed, "XZ")
		await draw(ed, "line", [Vector2(0, 0), Vector2(0, 30)])
		ed.end_sketch()
		await new_sketch(ed, "XY", false)
		if case == "tube":
			await draw(ed, "circle", [Vector2(0, 0), Vector2(5, 0)])
		else:
			await draw(ed, "line", [Vector2(-5, 0), Vector2(5, 0)])
		table.manager.activate("sweep")
		await ed.load_server_features()
		await wait_for(func() -> bool: return ed.state == "pick_curves" and ed.sketch_picks != null and not ed.sketch_picks.curves.is_empty())
		ed._hover_face = ed.sketch_picks.candidates()[0].duplicate()
		ed._toggle_curve()
		ed.options["boss"] = true
		ed.options["new_body"] = false
		ed.options["sw_thin"] = true
		ed.options["sw_wall"] = 1.0
		ed.options["sw_dir"] = "inward" if case == "tube" else "symmetric"
		await ed.apply_feature()
		var swept := await volume(ed)
		if case == "tube":
			print("SMOKE A thin Sweep of a circle is a tube: pi x (25 - 16) x 30 = 848 mm3: ", near(swept, 848.2), " ", swept, " ", table.status())
			await wait_for(func() -> bool: return b.features.size() == 3)
			var sweep_id := str(b.features[2]["id"])
			await ed.begin_tool_edit(sweep_id)
			ed.tools["sweep"].handle_option(ed, "sw_thin")
			await ed.apply_feature()
			await wait_for(func() -> bool: return b.features[2].get("thickness") == null)
			var rod := await volume(ed)
			print("SMOKE ...Thin off by Edit makes it a solid rod (pi x 25 x 30 = 2356 mm3): ", near(rod, 2356.2), " ", rod, " ", table.status())
		else:
			print("SMOKE A thin Sweep of an open line, Both sides, is a 10 x 1 x 30 = 300 mm3 strip: ", near(swept, 300.0), " ", swept, " ", table.status())
	quit()
