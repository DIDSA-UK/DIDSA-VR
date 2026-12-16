extends SceneTree
## The origin's world axis Lines in the design table's sketch (DIDSA-CAD docs/origin-scope.md 5.4, O5a). Since O2 the backend gives every Part sketch its origin Point at the part
## origin's projection and, for each world axis parallel to the plane, a locked construction Line from it to a pinned tip. The session keeps those apart from the user's own geometry:
##   * `lines` and `points` hold only the user's (a count or an index of them is not thrown off); `axis_lines` / `axis_tips` hold the rest;
##   * a tip is never drawn, picked, snapped to or dragged; an axis Line is hit and snapped to along its WHOLE length, but a user Line drawn on it wins a tie;
##   * nothing is offered that the backend refuses (move, delete, construction, Fix, Equal, Midpoint), and nothing of the kind is sent;
##   * the view draws each axis Line across the window in its axis colour, the sheet's (0, 0) a grey frame mark.
## Fake backend (tests/helpers/fake_cad.gd `axes`), headless. NOT covered: how the lines read on a headset or against the grid, a real laser pick, a live backend (tests/e2e_sketch_axes.gd).
## Run: "$GODOT" --headless --path . --script res://tests/sketch_world_axes.gd  (see tests/README.md)

const Session := preload("res://scripts/design_table/sketch_session.gd")
const Fake := preload("res://tests/helpers/fake_cad.gd")
const Snap := preload("res://scripts/design_table/snap_resolver.gd")
const PointDrag := preload("res://scripts/design_table/point_drag.gd")
const SketchView := preload("res://scripts/design_table/sketch_view.gd")
const SketchSelection := preload("res://scripts/design_table/sketch_selection.gd")


func _initialize() -> void:
	# --- a sketch whose frame is NOT at the part origin (a face sketch: the part origin projects to (30, 0)), with both axes parallel to its plane
	var fake := Fake.new()
	fake.origin = true
	fake.axes = ["x", "y"]
	fake.origin_at = Vector2(30, 0)
	fake.points["u1"] = Vector2(35, 0) # a user Line drawn ON the X axis, past nothing: from (35, 0) to (45, 0) (its end is beyond the axis tip at x = 40)
	fake.points["u2"] = Vector2(45, 0)
	fake.entities.append({"id": "L1", "type": "line", "start_point_id": "u1", "end_point_id": "u2", "construction": false})
	var s = Session.new(Callable(fake, "handle"))
	s.owner_part_id = "P"
	var ok: bool = await s.open_sketch({"fixed": "XY"})
	var x_line: String = fake.axis_lines["x"]
	var y_line: String = fake.axis_lines["y"]
	var x_tip: String = fake.axis_tips["x"]
	var y_tip: String = fake.axis_tips["y"]
	print("SMOKE the session reads `world_axis_lines` (x and y) and the origin Point where the part origin projects, not at (0, 0): ", ok and s.world_axis_lines == {"x": x_line, "y": y_line} and s.origin_id == fake.origin_id and s.points[s.origin_id].is_equal_approx(Vector2(30, 0)))
	print("SMOKE `lines` is the user's Lines only (one, not three): ", s.lines.keys() == ["L1"] and s.user_line_ids() == ["L1"] and s.axis_lines.size() == 2 and s.entity_count() == 1)
	print("SMOKE `points` holds no tip (the origin and the user's two): ", s.points.size() == 3 and not s.points.has(x_tip) and not s.points.has(y_tip) and s.points.has("u1") and s.axis_tips.size() == 2)
	print("SMOKE the tips and axis Lines count as origin geometry: the tip is_origin, the Line is an axis Line, each knows its axis: ", s.is_origin(x_tip) and s.is_origin(s.origin_id) and not s.is_origin("u1") and s.is_axis_line(y_line) and not s.is_axis_line("L1")
		and s.axis_of(x_line) == "x" and s.axis_of(y_tip) == "y" and s.axis_of("L1") == "" and s.is_origin_geometry(x_line) and not s.is_origin_geometry("L1"))
	print("SMOKE an axis direction runs from the origin Point to its tip: ", (s.axis_direction(x_line) as Vector2).is_equal_approx(Vector2(1, 0)) and (s.axis_direction(y_line) as Vector2).is_equal_approx(Vector2(0, 1)) and s.axis_direction("L1") == null)
	print("SMOKE a refresh (a drag's drop, an edit) keeps them apart: the state arrives with the tips among its points, the tips stay out: ", await s.refresh(false) and not s.points.has(x_tip) and s.axis_tips[x_tip]["uv"].is_equal_approx(Vector2(40, 0)) and s.lines.size() == 1)
	print("SMOKE the pinned set holds the origin and both tips (the projector reads them): ", s.pinned_point_ids().has(s.origin_id) and s.pinned_point_ids().has(x_tip) and s.pinned_point_ids().has(y_tip))
	print("SMOKE the drag's projector is told of the axis Lines (all_lines), the user's list is not changed: ", s.all_lines().size() == 3 and s.all_lines().has(x_line) and s.lines.size() == 1)

	# --- picking: the whole length, a tip never, a user Line wins the tie, the origin Point beats both
	var past_end: Dictionary = s.nearest_entity(Vector2(70, 0.6), 2.0)
	print("SMOKE an axis Line is hit far past its tip (the whole length, not the 10 mm the backend keeps): ", past_end.get("kind") == "line" and past_end.get("id") == x_line)
	var behind: Dictionary = s.nearest_entity(Vector2(-40, 0.6), 2.0)
	print("SMOKE ...and behind the origin Point too: ", behind.get("id") == x_line)
	var on_user: Dictionary = s.nearest_entity(Vector2(40, 0.0), 2.0)
	print("SMOKE a user Line drawn on the axis wins the pick where they lie together (Flutter's rule): ", on_user.get("id") == "L1")
	var by_tip: Dictionary = s.nearest_entity(Vector2(30.2, 10.0), 2.0)
	print("SMOKE a pick at the Y axis's tip is the axis Line, never the tip (the tip is no point of the sketch): ", by_tip.get("kind") == "line" and by_tip.get("id") == y_line and by_tip.get("id") != y_tip)
	print("SMOKE the origin Point still beats the axes it sits on: ", s.nearest_entity(Vector2(30.3, 0.4), 2.0).get("id") == s.origin_id)
	print("SMOKE a pick off every axis finds nothing: ", s.nearest_entity(Vector2(60, 25), 2.0).is_empty())

	# --- snapping: onto an axis anywhere along it, never to a tip, a user Line first
	var far: Dictionary = Snap.resolve(Vector2(70, 0.4), s, 2.0, true)
	print("SMOKE a snap far along the X axis lands on it, held by a point-on-line to the axis Line: ", far["kind"] == "curve" and (far["uv"] as Vector2).is_equal_approx(Vector2(70, 0)) and far["target"] == {"kind": "line", "id": x_line} and far["id"] == "")
	var near_tip: Dictionary = Snap.resolve(Vector2(30.3, 10.0), s, 2.0, true)
	print("SMOKE ...at the Y tip it snaps onto the Line (x = 30), and carries no tip id: ", near_tip["kind"] == "curve" and (near_tip["uv"] as Vector2).is_equal_approx(Vector2(30, 10)) and near_tip["id"] == "" and near_tip["target"]["id"] == y_line)
	var on_both: Dictionary = Snap.resolve(Vector2(40, 0.3), s, 2.0, true)
	print("SMOKE ...where a user Line lies on the axis, the user Line is what is snapped to: ", on_both["target"]["id"] == "L1")
	print("SMOKE ...the origin Point is still the origin snap, not an axis: ", Snap.resolve(Vector2(30.2, 0.3), s, 2.0, true)["kind"] == "origin")
	var y_middle: Dictionary = Snap.resolve(Vector2(30.4, 5.0), s, 2.0, true) # (the middle of the Y axis's own 10 mm: a user Line would offer its midpoint there)
	print("SMOKE ...no midpoint is offered on an axis Line, only the spot on it: ", y_middle["kind"] == "curve" and y_middle["target"]["id"] == y_line and Snap.resolve(Vector2(40, 0), s, 2.0, true)["kind"] == "midpoint")
	print("SMOKE ...snapping off (the console's toggle) gives the position untouched: ", Snap.resolve(Vector2(70, 0.4), s, 2.0, false)["kind"] == "free")

	# --- a drag of an axis Line, the origin or a tip is refused, and nothing is sent
	var drag := PointDrag.new()
	fake.calls.clear()
	print("SMOKE a drag of an axis Line is refused with a reason that names the axis: ", not drag.begin_line(s, x_line, Vector2(60, 0)) and drag.refusal.contains("axis") and drag.refusal != "")
	print("SMOKE ...the origin Point is refused (held in place), and a tip is not a point of the sketch at all: ", not drag.begin(s, s.origin_id, Vector2(30, 0)) and drag.refusal.contains("held in place") and not drag.begin(s, x_tip, Vector2(40, 0)))
	print("SMOKE ...a user Line on the axis is NOT refused for lying there (only the point at the origin end is the origin's): ", PointDrag.refusal_for(s, ["u2"]) == "" or PointDrag.refusal_for(s, ["u2"]) != "That point is held in place (the origin, the part, or a Fix): it does not move.")
	print("SMOKE nothing was sent to the backend by any of that: ", fake.calls.is_empty() and fake.locked_attempts.is_empty())

	# --- what is offered for an axis Line: constraints that make sense, never what the backend refuses
	s.selection = [{"kind": "line", "id": x_line}]
	var alone: Array = SketchSelection.options(s.selection, s).map(func(o): return o["id"])
	print("SMOKE an axis Line alone offers no Horizontal / Vertical (it is fixed), no Fix, no Construction and no Delete: ", not alone.has("horizontal") and not alone.has("vertical") and not alone.has("fix") and not alone.has("construction") and not alone.has("delete") and alone.has("clear"))
	s.selection = [{"kind": "point", "id": "u2"}, {"kind": "line", "id": x_line}]
	var with_point: Array = SketchSelection.options(s.selection, s).map(func(o): return o["id"])
	print("SMOKE a point and an axis Line offer On line but not Midpoint: ", with_point.has("point_on_line") and not with_point.has("at_midpoint"))
	s.selection = [{"kind": "line", "id": "L1"}, {"kind": "line", "id": x_line}]
	var two: Array = SketchSelection.options(s.selection, s).map(func(o): return o["id"])
	print("SMOKE a user Line and an axis Line offer Parallel, Perpendicular and Collinear, but not Equal: ", two.has("parallel") and two.has("perpendicular") and two.has("collinear") and not two.has("equal_length"))
	s.selection = [{"kind": "line", "id": x_line}]
	var del_result: Dictionary = await s.delete_selection()
	print("SMOKE Delete on an axis Line deletes nothing and says why (nothing is sent): ", not bool(del_result["ok"]) and str(del_result["message"]).contains("axes") and fake.calls.filter(func(c): return str(c[0]).begins_with("DELETE")).is_empty())
	await s.toggle_construction()
	print("SMOKE ...nor does Construction (nothing sent for the axis): ", fake.calls.filter(func(c): return str(c[0]).begins_with("PATCH")).is_empty())
	print("SMOKE ...and no dimension candidates are offered for it: ", s._ghosts_for([{"kind": "line", "id": x_line}]).is_empty())
	# Fix (review finding): on an axis Line it sends nothing and says so (no empty undo step), on the origin Point it still sends its constraint as it did before O5a
	fake.calls.clear()
	var fix_axis: Dictionary = await s.apply_menu("fix")
	print("SMOKE Fix with only an axis Line selected sends nothing and says so (no silent success): ", not bool(fix_axis["ok"]) and str(fix_axis["message"]) != "" and fake.calls.filter(func(c): return str(c[0]).contains("/constraints")).is_empty())
	s.selection = [{"kind": "point", "id": s.origin_id}]
	var fix_origin: Dictionary = await s.apply_menu("fix")
	var fix_posts: Array = fake.calls.filter(func(c): return str(c[0]).begins_with("POST") and str(c[0]).ends_with("/constraints"))
	print("SMOKE ...Fix on the origin Point still sends its Fixed constraint, and it is taken: ", bool(fix_origin.get("ok")) and fix_posts.size() == 1 and fix_posts[0][1].get("type") == "fixed" and fix_posts[0][1].get("entity_id") == s.origin_id, " ", fix_posts)
	fake.calls.clear()
	s.selection = [{"kind": "line", "id": "L1"}, {"kind": "line", "id": x_line}]
	var fix_mixed: Dictionary = await s.apply_menu("fix")
	print("SMOKE ...Fix on a user Line together with an axis Line fixes neither (refused, nothing sent): ", not bool(fix_mixed["ok"]) and fake.calls.filter(func(c): return str(c[0]).contains("/constraints")).is_empty())
	s.selection.clear()

	# --- the view: each axis Line across the window in its colour, the (0, 0) cross a grey frame mark
	var view := SketchView.new()
	view.setup({"origin": Vector3.ZERO, "x": Vector3(1, 0, 0), "y": Vector3(0, 1, 0), "n": Vector3(0, 0, 1)}, Vector2(0.8, 0.4), Vector2(30, 0), 0.002, load("res://ui/didsa_ui_theme.tres"))
	view.rebuild(s)
	var axes_piece: Array = view._geo_pieces["axes:"]
	var colours: Array = []
	for c in axes_piece[1]:
		if not colours.has(c):
			colours.append(c)
	print("SMOKE the view draws the axis Lines (one piece) in the X red and the Y green: ", axes_piece[0].size() > 0 and colours.has(SketchView.AXIS_COLOURS["x"]) and colours.has(SketchView.AXIS_COLOURS["y"]) and colours.size() == 2)
	var reach_x := -INF
	var lowest_y := INF
	for v in axes_piece[0]:
		reach_x = maxf(reach_x, (v as Vector3).x)
		lowest_y = minf(lowest_y, (v as Vector3).y)
	print("SMOKE ...across the window, past the 10 mm tip the backend keeps (the window is 400 mm wide at this scale; the line runs to its edge, not 40): ", reach_x > 200.0 and lowest_y < -100.0)
	var frame: Array = view._geo_pieces["origin:"]
	print("SMOKE the sheet's (0, 0) cross is the grey frame mark, not red and green: ", frame[1].size() > 0 and _all_colour(frame[1], SketchView.FRAME_MARK_COLOUR))
	var clipped: Array = SketchView.clip_line_to_window(Vector2(30, 0), Vector2(1, 0), Vector2(0, 0), Vector2(100, 50))
	print("SMOKE clip_line_to_window: a horizontal line is cut at the window's sides, a diagonal at the nearer edge, a miss gives nothing: ", clipped.size() == 2 and (clipped[0] as Vector2).is_equal_approx(Vector2(-100, 0)) and (clipped[1] as Vector2).is_equal_approx(Vector2(100, 0))
		and SketchView.clip_line_to_window(Vector2(0, 0), Vector2(1, 1).normalized(), Vector2.ZERO, Vector2(100, 50))[1].is_equal_approx(Vector2(50, 50)) and SketchView.clip_line_to_window(Vector2(0, 80), Vector2(1, 0), Vector2.ZERO, Vector2(100, 50)).is_empty()
		and SketchView.clip_line_to_window(Vector2(120, 0), Vector2(0, 1), Vector2.ZERO, Vector2(100, 50)).is_empty())
	view.set_frame(0.002, Vector2(5000, 0)) # the window slides far away along the sheet: the lines are clipped again (the Y axis misses it)
	var moved_piece: Array = view._geo_pieces["axes:"]
	print("SMOKE the window sliding away re-clips the axis Lines (the Y axis, at x = 30, is no longer in view; the X axis still is): ", moved_piece[0].size() > 0 and moved_piece[0].size() < axes_piece[0].size())
	view.free()

	# --- a plane no world axis is parallel to (a tilted one): the backend sends none, and nothing changes
	var tilted := Fake.new()
	tilted.origin = true
	var plain = Session.new(Callable(tilted, "handle"))
	plain.owner_part_id = "P"
	await plain.open_sketch({"fixed": "XY"})
	print("SMOKE with no axis Lines (a tilted plane, or a backend from before O2) the session is as it was: ", plain.world_axis_lines.is_empty() and plain.axis_lines.is_empty() and plain.axis_tips.is_empty() and plain.nearest_entity(Vector2(70, 0), 2.0).is_empty())
	quit()


func _all_colour(colours: PackedColorArray, wanted: Color) -> bool:
	for c in colours:
		if c != wanted:
			return false
	return true
