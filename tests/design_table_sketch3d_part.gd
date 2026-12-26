extends "res://tests/design_table_sketch3d.gd"
## A 3D sketch and the part it stands on, on the design table with the fake backend: what of the bodies is caught (corners, middles, edges, round centres, flat faces),
## what is kept to it, what is put on it by hand in Select, a face or a plane picked to draw on, and when the bodies are read again.
## godot --headless --path . --script res://tests/design_table_sketch3d_part.gd

const PartShapes := preload("res://scripts/design_table/sketch3d/part_shapes.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")


func know_all() -> void:
	## The fake server knows the part as the table's copy has it.
	for sketch in rig.fake.sketches_3d.values():
		for p in ts.session.shapes.points:
			sketch._part[FakeSketch._key(p["ref"])] = [p["at"]]
		for e in ts.session.shapes.edges:
			sketch._part[FakeSketch._key(e["ref"])] = [e["a"], e["b"]]
		for f in ts.session.shapes.faces:
			sketch.know_plane({"face_ref": f["ref"]}, f["at"], f["normal"])


func relation(kind: String) -> Array:
	return state().relations.filter(func(r: Dictionary) -> bool: return r["kind"] == kind)


func said() -> String:
	return ts.view.said().replace("\n", " ")


func fresh_sketch() -> void:
	if ts.is_open():
		await ts.session.cancel()
		ts._close()
		await rig.frames(2)
	await ts.start()
	know_all()


func option(text: String) -> bool:
	## Presses the one that adds this.
	for o in ts.options():
		if o["text"] == text and o["id"].begins_with("s3_"):
			ts.on_option(o["id"])
			await settled()
			return true
	return false


func _init() -> void:
	shapes_tests()
	rig = Rig.new()
	await rig.boot(self)
	rig.fake.track_rows = true
	rig.fake.api_features = ["sketch_3d"]
	ts = rig.ed.sketch3d
	await draw_on_part()
	await select_on_part()
	await plane_on_part()
	await bodies_change()
	quit()


# --- Without a table.

static func ring(centre: Vector3, r: float, n: int, share := 1.0) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in n:
		for j in [i, i + 1]:
			var a: float = TAU * share * j / n
			out.append((centre + Vector3(cos(a), sin(a), 0) * r).snappedf(0.00001))
	return out


static func fine_plate(n: int) -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in n:
		for j in n:
			for p in [Vector3(i, j, 0), Vector3(i + 1, j + 1, 0), Vector3(i + 1, j, 0), Vector3(i, j, 0), Vector3(i, j + 1, 0), Vector3(i + 1, j + 1, 0)]:
				st.add_vertex(p)
	return st.commit()


func shapes_tests() -> void:
	var c: Variant = PartShapes.centre_of(ring(Vector3(120, 40, 7), 25, 32), 5e-5)
	say("the centre of a whole circle", c != null and G.dist(c, G.v(120, 40, 7)) < 0.005)
	c = PartShapes.centre_of(ring(Vector3(120, 40, 7), 25, 8, 0.25), 5e-5)
	say("...and of a quarter of one, as on a rounded corner", c != null and G.dist(c, G.v(120, 40, 7)) < 0.01)
	say("a hair of a circle does not say where its centre is", PartShapes.centre_of(ring(Vector3.ZERO, 5000, 4, 0.0005), 5e-4) == null)
	# A square plate of 100 with a hole of 40 in it, as two triangles for each side of the hole.
	var outer := [Vector3(0, 0, 0), Vector3(100, 0, 0), Vector3(100, 100, 0), Vector3(0, 100, 0)]
	var inner := [Vector3(30, 30, 0), Vector3(70, 30, 0), Vector3(70, 70, 0), Vector3(30, 70, 0)]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := []
	var bodies := []
	for i in 4:
		var j := (i + 1) % 4
		for p in [outer[i], inner[j], outer[j], outer[i], inner[i], inner[j]]:
			st.add_vertex(p)
		faces.append_array([0, 0])
		bodies.append_array(["b", "b"])
	var edges := {}
	var kinds := {}
	for i in 4:
		edges[i] = PackedVector3Array([outer[i], outer[(i + 1) % 4]])
		edges[4 + i] = PackedVector3Array([inner[i], inner[(i + 1) % 4]])
		kinds[i] = "line"
		kinds[4 + i] = "line"
	var topology := {"b": {"edges": edges, "edge_kinds": kinds, "vertices": {0: outer[0], 1: outer[1]}, "face_kinds": ["plane"], "face_edges": [PackedInt32Array(range(8))]}}
	var s := PartShapes.of(st.commit(), faces, bodies, topology)
	var from := func(x: float, y: float, z := 300.0) -> Aim: return Aim.ray(Vector3(x, y, z), Vector3(0, 0, -signf(z)), Vector3.RIGHT, Vector3.UP, 1.0, 0.01)
	say("a face with a hole: caught beside the hole", s.at(from.call(15, 50)) != null and s.at(from.call(15, 50)).face != null and s.at(from.call(15, 50)).face["normal"] == G.v(0, 0, 1))
	say("...and not in it", s.at(from.call(50, 50)) == null)
	say("an edge before the face", s.at(from.call(20, 1)).piece != null and s.at(from.call(20, 1)).piece.edge["ref"]["index"] == 0)
	say("its middle before the edge, a corner too", s.at(from.call(51, 1)).part_point["kind"] == "middle" and s.at(from.call(1, 1)).part_point["kind"] == "corner")
	say("an imported mesh has no edges the server knows", PartShapes.of(st.commit(), faces, bodies, {"b": {"edges": edges, "edge_kinds": kinds, "vertices": {}, "face_kinds": ["other"]}}).edges.is_empty())
	say("nothing on the table: nothing to catch", PartShapes.new().is_empty() and PartShapes.new().at(from.call(1, 1)) == null)


# --- Drawing.

func draw_on_part() -> void:
	await fresh_sketch()
	say("on a part a run does not start at the origin by itself", not ts.session.drawing.is_drawing())
	say("its shapes are read once", ts.session.shapes.points.size() == 20 and ts.session.shapes.faces.size() == 6)
	var shapes = ts.session.shapes
	await laser_to([100, 100, 100])
	say("the laser on a corner says so", said().contains("corner of the part"))
	await pull()
	say("...and the run starts there, held to it", relation("follow").size() == 1 and relation("follow")[0]["part"].has("vertex") and G.dist(state().points[0]["at"] if state().points[0].has("at") else state().place_of(state().points[0]["id"]), G.v(100, 100, 100)) < 0.01)
	await tip_to([100, 160, 100])
	await pull()
	await tip_to([40, 100, 100])
	say("the tip on an edge", ts.session.look().proposal.caught != null and ts.session.look().proposal.caught.piece != null)
	await pull()
	say("a line that ends on an edge is held to it", relation("on_edge").size() == 1)
	await b()
	await tip_to([30, 60, 100])
	say("the tip on a flat face", ts.session.look().says.contains("flat face"))
	await pull()
	await tip_to([30, 60, 150])
	await pull()
	say("a line that starts on a face is held to it", relation("in_plane").size() == 1 and relation("in_plane")[0]["part"]["plane"].has("face_ref"))
	await b()
	say("the server has all of it", server().state.relations.size() == state().relations.size())
	say("nothing was read again meanwhile", ts.session.shapes == shapes)
	await laser_to([50, 50, 0])
	say("what is behind the part is not caught", ts.session.look().proposal == null or ts.session.look().proposal.caught == null or ts.session.look().proposal.caught.part_point == null)


# --- By hand in Select.

func select_on_part() -> void:
	await fresh_sketch()
	await pad("plane")
	await pad("XY")
	await tip_to([120, 40, 0])
	await pull()
	await pad("axes")
	await tip_to([120, 40, 90])
	await pull()
	await b()
	await pad("select")
	var end: String = state().lines[0]["b"]
	await tip_to([100, 0, 100])
	say("with nothing selected the part is not lit", ts.part_pointed == null)
	await tip_to(state().place_of(end))
	await pull()
	say("a point is selected", ts.choosing.selection() == [end])
	await tip_to([100, 100, 100])
	say("then a corner of the part lights", ts.part_pointed != null and ts.part_pointed.part_point != null)
	await pull()
	say("...and a pull asks what to do with it", ts.choosing.says() == "With a corner of the part" and ts.choosing.selection() == [end])
	say("offered: on that corner", await option("On a corner of the part"))
	say("...and there it goes", G.dist(state().place_of(end), G.v(100, 100, 100)) < 0.01 and relation("follow").size() == 1 and ts.choosing.to_part == null)
	# Put on another corner.
	ts.choosing.choose(relation("follow")[0]["id"])
	await tip_to([100, 0, 100])
	await pull()
	say("with what holds it selected, another corner takes its place", await option("On a corner of the part"))
	say("...in one step", relation("follow").size() == 1 and G.dist(state().place_of(end), G.v(100, 0, 100)) < 0.01)
	await pad("draw")
	ts.undo()
	await settled()
	say("...that one Undo takes back", relation("follow").size() == 1 and G.dist(state().place_of(end), G.v(100, 100, 100)) < 0.01)
	ts.undo()
	await settled()
	say("...and one more", relation("follow").is_empty())
	# To a face.
	await pad("select")
	ts.choosing.choose(end)
	await tip_to([30, 60, 100])
	await pull()
	var texts: Array = ts.options().map(func(o: Dictionary) -> String: return o["text"])
	say("to a face: on it, or a distance from it", texts.has("On a plane of the part") and texts.any(func(t: String) -> bool: return t.begins_with("Distance to the part")))
	await type("25")
	await pad("set")
	say("a distance typed", state().sizes.any(func(z: Dictionary) -> bool: return z["kind"] == "to_plane" and z["value"] == 25.0) and absf(absf(state().place_of(end)[2] - 100.0) - 25.0) < 0.01)
	ts.choosing.clear()
	ts.choosing.choose(state().lines[0]["id"])
	await tip_to([30, 60, 100])
	await pull()
	texts = ts.options().map(func(o: Dictionary) -> String: return o["text"])
	say("a line to a face: parallel or square to it too", texts.has("Parallel to a plane of the part"))
	await b()
	say("B leaves the part, and what is selected stays", ts.choosing.to_part == null and ts.choosing.has_any())
	# "As it is" is where the point is by then: here it is moved after the size was opened.
	var other: String = state().lines[0]["a"]
	ts.choosing.clear()
	ts.choosing.choose(other)
	await tip_to([30, 60, 100])
	await pull()
	var size: Dictionary = ts.choosing.sizes_to_add().filter(func(z: Dictionary) -> bool: return z["kind"] == "to_plane")[0]
	ts.choosing.start_size(size)
	var held: Array = state().relations.filter(func(q: Dictionary) -> bool: return q["points"].has("origin")).map(func(q: Dictionary) -> String: return q["id"])
	var to := {other: G.add(state().place_of(other), G.v(0, 0, -7))}
	ts.session.change([ts.Steps.delete(held), ts.Steps.move(to)], to)
	await settled()
	var away := absf(state().place_of(other)[2] - 100.0)
	say("an open distance to the part follows the point", absf(size["value"] - away) > 1.0 and absf(ts.choosing.sizing["size"]["value"] - away) < 0.001)
	ts._shapes_seen = null # (as when the bodies are read again)
	await rig.frames(2)
	say("the bodies are read again: the size to them is closed too", ts.choosing.to_part == null and ts.choosing.sizing.is_empty())
	ts.undo()
	await settled()
	ts.choosing.clear()
	ts.choosing.choose(end)
	await tip_to([200, 200, 200])
	await tip_to([30, 60, 100])
	await pull()
	var on_face: bool = ts.choosing.to_part != null
	ts.choosing.choose(state().sizes[0]["id"])
	await type("12")
	ts._shapes_seen = null
	await rig.frames(2)
	say("...but not one that the sketch has already", on_face and ts.choosing.to_part == null and ts.choosing.sizing.get("digits") == "12")
	ts.choosing.clear()
	ts.choosing.choose(state().lines[0]["id"])
	await tip_to([100, 100, 40])
	await pull()
	say("a line has nothing to do with an edge", ts.choosing.says() == "With an edge of the part: nothing to add")


# --- A plane.

func plane_on_part() -> void:
	await fresh_sketch()
	await laser_to([30, 60, 100])
	await pad("plane")
	say("Pick is among the planes", ts.pad.button("pick").visible and ts.pad.button("pick").text == "Pick")
	await pad("pick")
	say("while picking, the planes show", rig.ed.markers.visible and ts.on_part.picking)
	rig.ed.markers.set_fixed_hidden(true) # (only the faces, for now)
	await laser_to([31, 60, 100])
	await laser_to([30, 60, 100])
	say("a face lights", ts.on_part.under.get("face") != null and said() == ts.OnPart.PICK)
	await pull()
	var plane = ts.session.drawing.plane
	say("a pull takes it", not ts.on_part.picking and plane != null and plane.ref.has("face_ref") and plane.normal == G.v(0, 0, 1) and ts.pad.button("pick").text == "Face")
	say("...its numbers go from the nearest corner", G.same(plane.at, G.v(0, 0, 100)) or G.same(plane.at, G.v(0, 100, 100)))
	say("...and the planes are away again", not rig.ed.markers.visible)
	await laser_to([20, 30, 100])
	await pull()
	await laser_to([70, 30, 100])
	await pull()
	say("what is drawn on it stays on the face", state().lines.size() == 1 and state().relations.any(func(r: Dictionary) -> bool: return r["kind"] == "in_plane" and r["part"]["plane"].has("face_ref")))
	await b()
	await pad("pick")
	await b()
	say("B leaves the pick", not ts.on_part.picking and ts.session.drawing.plane == plane)
	await pad("pick")
	await laser_to([300, 300, 100])
	if rig.ed.hovering:
		await pull()
	say("beside the part there is nothing", ts.session.drawing.plane == plane)
	await pad("XY")
	say("a plane's own button ends the pick", not ts.on_part.picking and ts.session.drawing.plane == SketchPlane.named("XY"))
	rig.ed.markers.set_fixed_hidden(false)
	# A plane feature.
	await fresh_sketch()
	rig.fake.feature_rows["PART_BOX"].push_front({"id": "pl", "type": "create_plane", "plane_type": "offset_plane", "offset": 160.0, "origin": [0, 0, 160], "normal": [0, 0, 1], "x_axis": [1, 0, 0], "y_axis": [0, 1, 0]})
	rig.fake.feature_rows["PART_BOX"].append({"id": "late", "type": "create_plane", "plane_type": "offset_plane", "offset": 190.0, "origin": [0, 0, 190], "normal": [0, 0, 1], "x_axis": [1, 0, 0], "y_axis": [0, 1, 0]})
	await rig.table.build.reload()
	rig.ed.sync_plane_markers()
	await laser_to([30, 60, 100])
	await pad("plane")
	await pad("pick")
	rig.ed.markers.set_fixed_hidden(true)
	say("a plane that comes after the sketch is not offered", rig.ed.markers.shows("plane:pl") and not rig.ed.markers.shows("plane:late"))
	await tip_to([50, 50, 160])
	say("its square lights", rig.ed.markers.hovered == "plane:pl")
	await pull()
	plane = ts.session.drawing.plane
	say("a plane feature is taken with the tip", plane != null and plane.ref == {"plane_feature_id": "pl"} and G.same(plane.at, G.v(0, 0, 160)) and ts.pad.button("pick").text == "Plane")
	# One far from the part, with the laser.
	rig.fake.feature_rows["PART_BOX"].push_front({"id": "far", "type": "create_plane", "plane_type": "offset_plane", "offset": 900.0, "origin": [0, 0, 900], "normal": [0, 0, 1], "x_axis": [1, 0, 0], "y_axis": [0, 1, 0]})
	await rig.table.build.reload()
	rig.ed.sync_plane_markers()
	await pad("pick")
	rig.ed.markers.set_fixed_hidden(true)
	var middle: Vector3 = rig.ed.markers._centres["plane:far"]
	await laser_to([middle.x, middle.y, middle.z])
	say("a plane far from the part can be pointed at", rig.ed.hovering and rig.ed.markers.hovered == "plane:far")
	var there: Transform3D = rig.r.global_transform
	rig.r.global_transform = there.looking_at(there.origin + there.basis.z, Vector3.UP).rotated_local(Vector3.RIGHT, 1.2)
	await rig.frames(2)
	say("the hand turned away: its square is dark again", not rig.ed.hovering and rig.ed.markers.hovered == "" and ts.on_part.under.is_empty())
	rig.r.global_transform = there
	await rig.frames(2)
	say("...and lights when the hand is back, as it was", rig.ed.markers.hovered == "plane:far")
	# The hand is far from the part, but beside a plane: it points with the laser.
	rig.ed.markers.set_fixed_hidden(false)
	await rig.aim(world([50, 60, 180]), world([50, 60, 100]))
	var tip: Vector3 = rig.table.table_copy.global_transform.affine_inverse() * ts.hand.tip_at
	say("with the tip at a plane's square the laser still picks", absf(tip.z - 160.0) < 10.0 and ts.hand.with == ts.Hand.With.LASER)
	# The panel's rows work while picking: that ends it.
	await pad("pick")
	await laser_to([20, 30, 100])
	await pad("XY")
	await tip_to([10, 10, 0])
	await pull()
	await tip_to([50, 10, 0])
	await pull()
	await b()
	await pad("pick")
	var length: Array = ts.options().filter(func(o: Dictionary) -> bool: return o["text"].begins_with("Length"))
	say("while picking the run's size is in the panel", ts.on_part.picking and length.size() == 1)
	ts.on_option(length[0]["id"])
	say("opening it ends the pick", not ts.on_part.picking and ts.session.selecting and not ts.choosing.sizing.is_empty())
	await type("55")
	await pad("set")
	say("...and it can be typed", state().sizes.any(func(z: Dictionary) -> bool: return z["value"] == 55.0))
	rig.ed.markers.set_fixed_hidden(false)
	rig.fake.feature_rows["PART_BOX"].clear()
	await rig.table.build.reload()


# --- When the bodies change.

func bodies_change() -> void:
	await fresh_sketch()
	var shapes = ts.session.shapes
	rig.ed.geometry_changed.emit()
	say("the same mesh is not read twice", ts.session.shapes == shapes)
	await rig.ed.refresh_geometry()
	await rig.frames(2)
	say("a new mesh is", ts.session.shapes != shapes and ts.session.shapes.points.size() == 20)
	# A part with many triangles is read beside the frames, and one that is gone by then is not kept.
	var many: Mesh = fine_plate(80)
	var ids := []
	ids.resize(many.get_faces().size() / 3)
	ids.fill(0)
	var names := []
	names.resize(ids.size())
	names.fill("fine")
	var metas := {"face_ids": ids, "body_ids": names, "topology": {"fine": {"face_kinds": ["plane"]}}}
	ts.on_part._take(many, metas)
	say("many triangles: not in this frame", ts.session.shapes.is_empty())
	await rig.settle(func() -> bool: return not ts.session.shapes.is_empty(), 600)
	say("...but soon", ts.session.shapes.faces.size() == 1)
	ts.on_part._take(many, metas)
	ts.session.cancel()
	ts._close()
	await rig.frames(30)
	say("left while it was being read: nothing goes wrong", not ts.is_open())
	# A sketch in the middle: an Extrude comes after it.
	rig.fake.sketches_3d["mid"] = FakeSketch.new(small_portal())
	rig.fake.feature_rows["PART_BOX"] = [{"id": "mid", "type": "sketch_3d"}, {"id": "ex", "type": "extrude", "produces": "body"}]
	rig.fake.filtered_mesh_bytes = preload("res://tests/design_table_only_sketches.gd").empty_glb()
	await rig.table.build.reload()
	rig.fake.calls.clear()
	await ts.reopen("mid")
	await rig.frames(5)
	say("a body made after the sketch is not caught: the server can not know it", ts.session.shapes.is_empty() and rig.table.table_copy.mesh != null)
	say("...the part is asked for as it was then", not rig.calls_to("rollback_excluded_feature_ids=ex").is_empty())
	await pad("exit")
	await rig.frames(3)
	say("out, and nothing listens any more", not ts.is_open() and ts.on_part == null and rig.ed.geometry_changed.get_connections().all(func(c: Dictionary) -> bool: return not str(c["callable"]).contains("on_part")))
