extends SceneTree
## O5b (DIDSA-CAD docs/origin-scope.md 5.3 and 10): a dimension to an axis Line in the design table's sketch. The backend takes a point-line Distance and an Angle against an axis Line
## (infinite in meaning); it refuses Equal Length and Midpoint and lists no distance between two lines for it. So:
##   * a Point and an axis Line offer the perpendicular distance (named Distance), measured to the INFINITE line (a point past the tip, which is no point of the sketch, reads right);
##   * a Line that is not parallel to it offers the Angle; one lying along it offers nothing;
##   * the origin Point or a second axis Line with it, or an axis Line alone, offers nothing new (the pinned rule applies as for any pinned pair);
##   * typing it sends point_line_distance / angle naming the axis Line's id, and the dimension keeps drawing (its spec is found again) afterwards.
## Fake backend (tests/helpers/fake_cad.gd), headless. NOT covered: how the dimension reads on a headset; a live backend (tests/e2e_sketch_axes.gd checks the backend takes the constraints).
## Run: "$GODOT" --headless --path . --script res://tests/sketch_axis_dimensions.gd  (see tests/README.md)

const Session := preload("res://scripts/design_table/sketch_session.gd")
const Fake := preload("res://tests/helpers/fake_cad.gd")


func _initialize() -> void:
	var fake := Fake.new()
	fake.origin = true
	fake.axes = ["x", "y"]
	fake.origin_at = Vector2(30, 0)
	fake.points["u1"] = Vector2(35, 0) # a user Line along the X axis
	fake.points["u2"] = Vector2(45, 0)
	fake.points["u3"] = Vector2(60, 7) # a free point past the X axis's tip (x = 40) and 7 mm off it
	fake.points["u4"] = Vector2(35, 10) # a slanted Line: (35, 10) to (50, 20)
	fake.points["u5"] = Vector2(50, 20)
	fake.entities.append({"id": "L1", "type": "line", "start_point_id": "u1", "end_point_id": "u2", "construction": false})
	fake.entities.append({"id": "L2", "type": "line", "start_point_id": "u4", "end_point_id": "u5", "construction": false})
	var s = Session.new(Callable(fake, "handle"))
	s.owner_part_id = "P"
	var ok: bool = await s.open_sketch({"fixed": "XY"})
	var x_line: String = fake.axis_lines["x"]
	var y_line: String = fake.axis_lines["y"]
	print("SMOKE setup: the sketch opened with its two axis Lines kept apart: ", ok and s.axis_lines.size() == 2 and not s.lines.has(x_line))

	var point_axis: Array = s._ghosts_for([{"kind": "point", "id": "u3"}, {"kind": "line", "id": x_line}])
	print("SMOKE a Point and an axis Line offer the perpendicular distance, named Distance, and nothing that measures to the Line's end: ", point_axis.map(func(g): return g["key"]) == ["perpendicular"] and point_axis[0]["label"] == "Distance")
	print("SMOKE ...measured to the infinite line: 7 mm for a point 20 mm past the tip (30 + 10), the foot on the axis itself, not the tip: ", absf(float(point_axis[0]["value"]) - 7.0) < 0.001 and (point_axis[0]["spec"]["b"] as Vector2).is_equal_approx(Vector2(60, 0)), " ", point_axis[0]["value"], " ", point_axis[0]["spec"])
	print("SMOKE ...the order of the two picks does not matter: ", s._ghosts_for([{"kind": "line", "id": x_line}, {"kind": "point", "id": "u3"}]).map(func(g): return g["key"]) == ["perpendicular"])
	var y_ghost: Array = s._ghosts_for([{"kind": "point", "id": "u3"}, {"kind": "line", "id": y_line}])
	print("SMOKE ...to the Y axis the distance is the point's x from it (60 - 30 = 30): ", y_ghost.size() == 1 and absf(float(y_ghost[0]["value"]) - 30.0) < 0.001)

	var slanted: Array = s._ghosts_for([{"kind": "line", "id": "L2"}, {"kind": "line", "id": x_line}])
	print("SMOKE a Line not parallel to the axis offers the Angle between them (atan 10/15 = 33.69 deg): ", slanted.size() == 1 and slanted[0]["key"] == "angle" and absf(float(slanted[0]["value"]) - 33.690068) < 0.001, " ", slanted.map(func(g): return [g["key"], g["value"]]))
	print("SMOKE ...a Line lying along it offers nothing (an angle of 0 says nothing, and no line-to-line distance is listed for an axis Line): ", s._ghosts_for([{"kind": "line", "id": "L1"}, {"kind": "line", "id": x_line}]).is_empty())
	print("SMOKE an axis Line alone, with the origin Point, or with another axis Line offers nothing: ", s._ghosts_for([{"kind": "line", "id": x_line}]).is_empty() and s._ghosts_for([{"kind": "point", "id": s.origin_id}, {"kind": "line", "id": x_line}]).is_empty() and s._ghosts_for([{"kind": "line", "id": y_line}, {"kind": "line", "id": x_line}]).is_empty())
	print("SMOKE a circle with an axis Line offers nothing new (not built here): ", s._ghosts_for([{"kind": "circle", "id": "c"}, {"kind": "line", "id": x_line}]).is_empty())
	print("SMOKE ordinary dimensions are unchanged: two user points still offer Aligned / Horizontal / Vertical, a user Line and a point still offer Perpendicular + the rest: ",
		s._ghosts_for([{"kind": "point", "id": "u3"}, {"kind": "point", "id": "u4"}]).map(func(g): return g["key"]) == ["linear", "h", "v"]
		and s._ghosts_for([{"kind": "point", "id": "u3"}, {"kind": "line", "id": "L2"}]).map(func(g): return g["key"]).has("perpendicular"))

	# typed: the constraint names the axis Line's id
	s.set_tool("dimension")
	s.clear_selection()
	await s.select({"kind": "point", "id": "u3"})
	await s.select({"kind": "line", "id": x_line})
	print("SMOKE with the dimension tool the two picks show the ghost: ", s.ghosts.map(func(g): return g["key"]) == ["perpendicular"], " ", s.selection.size())
	fake.calls.clear()
	var made: Dictionary = await s.confirm_ghost("perpendicular", 9.0)
	var posts: Array = fake.calls.filter(func(c): return str(c[0]).begins_with("POST") and str(c[0]).ends_with("/constraints"))
	print("SMOKE typing 9 sends point_line_distance naming the point and the axis Line, 9 mm: ", bool(made.get("ok")) and posts.size() == 1 and posts[0][1].get("type") == "point_line_distance" and posts[0][1].get("point_id") == "u3" and posts[0][1].get("line_id") == x_line and absf(float(posts[0][1].get("distance", 0.0)) - 9.0) < 0.001, " ", posts)
	print("SMOKE ...and the dimension can be drawn afterwards (its spec is found against the axis Line again): ", not s.perp_spec("u3", x_line).is_empty() and (s.perp_spec("u3", x_line)["b"] as Vector2).is_equal_approx(Vector2(60, 0)))
	s.clear_selection()
	await s.select({"kind": "line", "id": "L2"})
	await s.select({"kind": "line", "id": x_line})
	fake.calls.clear()
	var turned: Dictionary = await s.confirm_ghost("angle", 40.0)
	var apost: Array = fake.calls.filter(func(c): return str(c[0]).begins_with("POST") and str(c[0]).ends_with("/constraints"))
	print("SMOKE typing 40 for the Angle sends an angle constraint naming L2 and the axis Line: ", bool(turned.get("ok")) and apost.size() == 1 and apost[0][1].get("type") == "angle" and [apost[0][1].get("line1_id"), apost[0][1].get("line2_id")].has(x_line) and [apost[0][1].get("line1_id"), apost[0][1].get("line2_id")].has("L2"), " ", apost)
	quit()
