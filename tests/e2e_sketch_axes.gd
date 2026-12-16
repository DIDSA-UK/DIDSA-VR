extends SceneTree
## Real backend (LOCAL ONLY, see tests/README.md): the ORIGIN'S WORLD AXIS LINES in a sketch (DIDSA-CAD docs/origin-scope.md 5, O2; VR O5a). A 60 x 40 x 20 box drawn from (10, 5)
## on XY (so the part origin is NOT at a corner of it); a sketch opened on its top face (the frame sits at the face's bottom-left corner, as the flat app's New Sketch on Face):
##   * the sketch's pinned origin Point lands on the PROJECTED PART ORIGIN, not at sheet (0, 0) (the frame): the part origin's projection on the face's plane, in the sheet's own axes;
##   * the X and Y axis Lines come back (the Z axis is normal to the face, so no line), apart from the user's own lines and points (`lines` stays empty, `points` holds the origin);
##   * the axis directions are the part's world axes in the sheet; a refresh keeps the tips out of `points`;
##   * a point tapped on the X axis far past its 10 mm tip lands on it, held by a point-on-line to the axis Line (the backend takes it); a Line drawn between two such taps is the
##     user's own and is the first in `lines`, whatever the axis Lines are (the 12 tests O2 left red index it so).
## NOT covered: how the lines look (tests/sketch_world_axes.gd has the drawing's data; nothing here is rendered).
## Run: "$GODOT" --headless --path . --script res://tests/e2e_sketch_axes.gd  (needs secrets.cfg and a running backend, DIDSA-CAD with `origin.sketch_axes`)

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const TopologyPick := preload("res://scripts/topology_pick.gd")
const SketchMath := preload("res://scripts/design_table/sketch_math.gd")


func wait_for(pred: Callable, frames := 900) -> bool:
	for i in frames:
		if pred.call():
			return true
		await process_frame
	return false


func top_face(part: MeshInstance3D) -> Dictionary:
	var best := {}
	var best_z := -INF
	var bodies: Array = part.get_meta("body_ids")
	for i in bodies.size():
		var plane := SketchMath.plane_from_face_triangles(TopologyPick.face_triangles(part, str(bodies[i]), int(part.get_meta("face_ids")[i])))
		if not plane.is_empty() and plane["n"].dot(Vector3(0, 0, 1)) > 0.99 and plane["origin"].z > best_z:
			best_z = plane["origin"].z
			best = {"body_id": str(bodies[i]), "index": int(part.get_meta("face_ids")[i])}
	return best


func _initialize() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("res://secrets.cfg") != OK:
		print("SMOKE SKIPPED: no secrets.cfg, this test needs a running local backend, see tests/README.md")
		quit()
		return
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
	var table = main.design_table
	table.configure_backend(main.backend_url, main.api_key)
	table.surface.settle_seconds = 0.0
	var ed = table.editor
	ed.preview_enabled = false
	await main.new_assembly()
	await table.new_part()
	await wait_for(func() -> bool: return ed.state == "pick_plane")
	var node: MeshInstance3D = table.seated

	await ed.begin_sketch({"fixed": "XY"})
	var xy_axes: Dictionary = ed.session.world_axis_lines.duplicate()
	var xy_ok: bool = ed.session.axis_lines.size() == 2 and xy_axes.has("x") and xy_axes.has("y") and not xy_axes.has("z") and ed.session.lines.is_empty() and ed.session.points.size() == 1
	print("SMOKE a sketch on XY has the X and Y axis Lines (no Z: it is normal to the plane), kept apart from the user's geometry: ", xy_ok, " ", xy_axes)
	print("SMOKE ...its origin Point is at sheet (0, 0), the part origin projected (the frame sits on it on a reference plane): ", ed.session.points[ed.session.origin_id].is_equal_approx(Vector2.ZERO))
	table.manager.activate("rectangle")
	await ed.session.tap({"uv": Vector2(10, 5)})
	await ed.session.tap({"uv": Vector2(70, 45)})
	table.manager.activate("extrude")
	ed.options["boss"] = true
	ed.options["depth"] = 20.0
	await ed.apply_feature()
	await wait_for(func() -> bool: return not table.is_blank())

	var face := top_face(node)
	await ed.begin_sketch({"face": face})
	var s = ed.session
	var plane: Dictionary = s.plane
	var projected: Vector2 = SketchMath.to_sheet(Vector3.ZERO, plane)
	var at_origin: Vector2 = s.points.get(s.origin_id, Vector2(INF, INF))
	print("SMOKE the face sketch's frame is at the face's corner, so the part origin is NOT at sheet (0, 0) (it projects to about (-10, -5) in the plane's own axes: %s): " % str(projected), projected.length() > 5.0, " ", projected)
	print("SMOKE ...and the sketch's origin Point lands on the PROJECTED PART ORIGIN, not on the frame: ", at_origin.distance_to(projected) < 0.001 and at_origin.length() > 5.0, " point ", at_origin)
	var axes: Dictionary = s.world_axis_lines
	print("SMOKE ...the X and Y lines come back, no Z (the face's normal): ", axes.has("x") and axes.has("y") and not axes.has("z") and s.axis_lines.size() == 2, " ", axes)
	print("SMOKE ...the user's own lines and points are untouched by them: `lines` empty, `points` the origin alone (no tip), `entity_count` 0: ", s.lines.is_empty() and s.points.size() == 1 and s.entity_count() == 0 and s.axis_tips.size() == 2)
	var x_dir := Vector2(Vector3(1, 0, 0).dot(plane["x"]), Vector3(1, 0, 0).dot(plane["y"]))
	var y_dir := Vector2(Vector3(0, 1, 0).dot(plane["x"]), Vector3(0, 1, 0).dot(plane["y"]))
	var dir_x: Variant = s.axis_direction(str(axes.get("x", "")))
	var dir_y: Variant = s.axis_direction(str(axes.get("y", "")))
	print("SMOKE ...each runs along the part's world axis, seen in the sheet's axes: ", dir_x != null and dir_y != null and (dir_x as Vector2).distance_to(x_dir) < 0.001 and (dir_y as Vector2).distance_to(y_dir) < 0.001, " ", dir_x, " ", dir_y)
	print("SMOKE ...a refresh brings the tips among the state's points and they stay out: ", await s.refresh(true) and s.points.size() == 1 and s.axis_tips.size() == 2 and s.lines.is_empty())

	# a Line along the X axis, both ends tapped far past the 10 mm tip: each is held on the (infinite) axis by a point-on-line to the axis Line
	table.manager.activate("line")
	var along: Vector2 = x_dir.normalized()
	var across := Vector2(-along.y, along.x)
	var on_x := {"kind": "line", "id": str(axes["x"])} # what the snap resolver gives a tap near the axis (tests/sketch_world_axes.gd checks it does)
	await ed.session.tap({"uv": at_origin + along * 25.0, "target": on_x})
	await ed.session.tap({"uv": at_origin + along * 50.0, "target": on_x})
	var held := 0
	for cid in s.constraints:
		var c: Dictionary = s.constraints[cid]
		if str(c.get("type", "")) == "point_on_line" and str(c.get("line_id", "")) == str(axes["x"]):
			held += 1
	print("SMOKE two taps far along the X axis (25 and 50 mm, the tip is at 10) are held on it by point-on-line constraints the backend took: ", held == 2, " ", held)
	var user_ids: Array = s.user_line_ids()
	print("SMOKE ...the Line drawn is the user's first and only: `lines` has one, the index 0 is it, the axis Lines are elsewhere: ", s.lines.size() == 1 and user_ids.size() == 1 and not s.is_axis_line(str(s.lines.keys()[0])) and s.axis_lines.size() == 2, " ", s.lines.keys())
	var end_a: Vector2 = s.points[s.lines[s.lines.keys()[0]]["a"]]
	print("SMOKE ...its ends lie ON the axis (the backend solved them there: within a micrometre of it): ", absf((end_a - at_origin).dot(across)) < 0.001 and absf((s.points[s.lines[s.lines.keys()[0]]["b"]] - at_origin).dot(across)) < 0.001, " ", end_a)
	print("SMOKE a drag of an axis Line is refused before anything is sent: ", not ed.point_drag.begin_line(s, str(axes["x"]), at_origin + along * 5.0) and ed.point_drag.refusal.contains("axis"))

	# O5b: a dimension to an axis Line. A free Line off the axis; its far end's distance from the X axis (a point-line Distance) and the Line's angle to the axis (an Angle) are taken
	table.manager.deactivate() # (the Line tool chains: a new start, so the two taps make one Line)
	table.manager.activate("line")
	await ed.session.tap({"uv": at_origin + along * 30.0 + across * 15.0})
	await ed.session.tap({"uv": at_origin + along * 45.0 + across * 30.0})
	var free_lines: Array = s.user_line_ids().filter(func(id): return not user_ids.has(id))
	print("SMOKE a second user Line is drawn off the axis for the dimensions: ", free_lines.size() == 1, " ", s.user_line_ids())
	if free_lines.size() == 1:
		var free_line := str(free_lines[0])
		var far_end := str(s.lines[free_line]["b"])
		s.set_tool("dimension")
		s.clear_selection()
		await s.select({"kind": "point", "id": far_end})
		await s.select({"kind": "line", "id": str(axes["x"])})
		var offered: Array = s.ghosts.map(func(g): return g["key"])
		var gap: float = absf((s.points[far_end] - at_origin).dot(across))
		print("SMOKE the far end and the X axis Line offer Distance: the perpendicular from the INFINITE axis (30 mm along, past the 10 mm tip): ", offered == ["perpendicular"] and absf(float(s.ghosts[0]["value"]) - gap) < 0.001 and gap > 29.0, " ", offered, " ", gap)
		var dist: Dictionary = await s.confirm_ghost("perpendicular", 25.0)
		print("SMOKE ...typing 25 is taken by the backend (a point-line Distance to the axis Line), and the sketch moved the point to 25 mm from the axis: ", bool(dist.get("ok")) and absf(absf((s.points[far_end] - at_origin).dot(across)) - 25.0) < 0.01, " ", dist, " ", (s.points[far_end] - at_origin).dot(across))
		s.clear_selection()
		await s.select({"kind": "line", "id": free_line})
		await s.select({"kind": "line", "id": str(axes["x"])})
		var angle_offered: Array = s.ghosts.map(func(g): return g["key"])
		print("SMOKE the free Line and the X axis Line offer the Angle between them: ", angle_offered == ["angle"], " ", angle_offered)
		var ang: Dictionary = await s.confirm_ghost("angle", 40.0)
		var made: Array = s.constraints.values().filter(func(c): return str(c.get("type", "")) == "angle")
		print("SMOKE ...typing 40 is taken by the backend (an Angle to the axis Line): ", bool(ang.get("ok")) and made.size() == 1, " ", ang)
	quit()
