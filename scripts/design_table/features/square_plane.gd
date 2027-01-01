extends RefCounted
## Create Plane, "Square to line": a plane square to a line of a sketch or to an edge, at a place along it (a slider, a percentage or mm, from either end) or through a point. What
## create_plane_tool.gd needs of it: the picks, the panel's rows, the body for the server, where the plane is going to be, and a plane that was made, read back.
## The server's side is DIDSA-CAD `backend/app/document/square_to_line.py`; `along` is a reference as a sweep's path has it.

const PartFeatures := preload("res://scripts/design_table/part_features.gd")
const AsPicks3D := preload("res://scripts/design_table/sketch3d/as_picks.gd")
const TopologyPick := preload("res://scripts/topology_pick.gd")
const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const NEEDS := "plane.square_to_line" ## what the server must list
const TYPE := "square_to_line"
const PLACES := ["through", "at_fraction", "at_distance"] ## a plane has one of them


static func mm_text(x: float) -> String:
	return ("%.2f" % x).rstrip("0").rstrip(".")


static func forget(ed) -> void:
	ed.options["pl_at"] = 0.5
	ed.options["pl_from_end"] = false


static func line(ed) -> Dictionary:
	## What it is to be square to, as it was picked; {} when nothing is yet.
	return ed.curve_picks[0] if not ed.curve_picks.is_empty() else ed.edges[0] if not ed.edges.is_empty() else {}


static func along(ed) -> Dictionary:
	var its := line(ed)
	if its.is_empty():
		return {}
	return {"edge_ref": PartFeatures.edge_ref(str(its["body_id"]), int(its["index"]))} if its["kind"] == "edge" else ed.curve_refs()[0]


static func way(ed) -> PackedVector3Array:
	## The line in the part's mm, from its start; empty when it is not on the table (its sketch is gone, it is a curve that is no sketch's, or an edge of a part that has gone on since).
	var its := line(ed)
	if its.is_empty():
		return PackedVector3Array()
	if its["kind"] == "edge":
		if ed.part_went_on():
			return PackedVector3Array()
		var out := PackedVector3Array()
		var pairs := TopologyPick.edge_points(ed.table.table_copy, str(its["body_id"]), int(its["index"]))
		for i in pairs.size():
			if i == 0 or i % 2 == 1:
				out.append(pairs[i])
		return out
	if its.has("points"):
		return its["points"]
	if ed.sketch_picks != null and is_instance_valid(ed.sketch_picks): # (a line of a plane that is edited: its sketch is read by now)
		for c in ed.sketch_picks.candidates():
			if c["entity_id"] == its["entity_id"] and str(c.get("sketch_id", "")) == its["sketch_id"]:
				return c["points"]
	return PackedVector3Array()


static func length_of(points: PackedVector3Array) -> float:
	var sum := 0.0
	for i in range(1, points.size()):
		sum += points[i - 1].distance_to(points[i])
	return sum


static func length(ed) -> float:
	## Of the line, in mm; 0 when it is not known. A round one is drawn in short pieces, so what the server said of a plane that was made on it is better.
	var made: Dictionary = ed.editing.get("original", {})
	if made.get("line_length") != null and FrameState.same_json(PartFeatures.compact_ref(made["along"]), along(ed)): # (read, the number of an edge is a float)
		return float(made["line_length"])
	return length_of(way(ed))


static func place(points: PackedVector3Array, fraction: float, from_end: bool) -> Dictionary:
	## {at, way (a unit)} at this fraction of its length, or {}.
	var left := length_of(points) * clampf(1.0 - fraction if from_end else fraction, 0.0, 1.0)
	for i in range(1, points.size()):
		var step := points[i] - points[i - 1]
		if step.length() > 1e-6:
			if left <= step.length() + 1e-6:
				return {"at": points[i - 1] + step.normalized() * left, "way": step.normalized()}
			left -= step.length()
	return {}


static func nearest(points: PackedVector3Array, to: Vector3) -> Dictionary:
	## The place on the line that is nearest to a point; of a straight one also beyond its ends.
	var best := {}
	var gap := INF
	for i in range(1, points.size()):
		var step := points[i] - points[i - 1]
		if step.length() > 1e-6:
			var t := (to - points[i - 1]).dot(step) / step.length_squared()
			var at := points[i - 1] + step * (t if points.size() == 2 else clampf(t, 0.0, 1.0))
			if at.distance_to(to) < gap:
				gap = at.distance_to(to)
				best = {"at": at, "way": step.normalized()}
	return best


static func shown(ed) -> Dictionary:
	## Where the plane is going to be: {at, way}, or {}.
	var points := way(ed)
	if points.size() < 2:
		return {}
	if ed.vertices.is_empty():
		return place(points, float(ed.options["pl_at"]), bool(ed.options["pl_from_end"]))
	var through: Variant = ed.vertices[0].get("at")
	if not ed.vertices[0].has("ref") and not ed.part_went_on():
		through = TopologyPick.vertex_point(ed.table.table_copy, str(ed.vertices[0]["body_id"]), int(ed.vertices[0]["index"]))
	return nearest(points, through) if through is Vector3 else {}


static func rows(ed) -> Array:
	var its := line(ed)
	var on_point: bool = not ed.vertices.is_empty()
	var out := [
		{"id": "pl_pick_line", "text": "Line (%d)" % (0 if its.is_empty() else 1), "toggle": true, "held": true, "pressed": ed.state == "pick_curves", "group": "Pick"},
		{"id": "pl_pick_vertex", "text": "Point (%d)" % ed.vertices.size(), "toggle": true, "held": true, "pressed": ed.state == "pick_vertices", "group": "Pick"},
	]
	if not its.is_empty() and shown(ed).is_empty():
		out.append({"id": "pl_info", "text": "Seen after Apply", "disabled": true})
	if on_point:
		out.append({"id": "pl_let_go", "text": "Let go of the point", "group": "Pick"})
		return out
	var none := its.is_empty()
	var at := float(ed.options["pl_at"])
	for one in [["0", "Start"], ["0.5", "Middle"], ["1", "End"]]:
		out.append({"id": "pl_at:" + one[0], "text": one[1], "toggle": true, "held": true, "per_row": 3, "pressed": is_equal_approx(at, one[0].to_float()), "disabled": none, "group": "Where on it"})
	out.append({"id": "pl_slide", "slider": at, "disabled": none, "group": "Where on it"})
	var mm := bool(ed.options["pl_in_mm"]) and length(ed) > 0.0
	out.append({"id": "pl_place", "text": "At %s mm" % mm_text(at * length(ed)) if mm else "At %s %%" % mm_text(at * 100.0), "disabled": none, "group": "Where on it"})
	out.append({"id": "pl_unit", "text": "In %" if mm else "In mm", "disabled": none or length(ed) <= 0.0, "group": "Where on it"})
	out.append({"id": "pl_from_end", "text": "From the other end", "toggle": true, "held": true, "per_row": 1, "pressed": bool(ed.options["pl_from_end"]), "disabled": none, "group": "Where on it"})
	return out


static func pressed(ed, id: String) -> bool:
	## A press on one of its rows. False when it is none of them.
	match id:
		"pl_pick_line":
			ed.set_pick_mode("curves")
		"pl_let_go":
			ed.vertices.clear()
			ed.set_pick_mode("curves")
		"pl_unit":
			ed.options["pl_in_mm"] = not bool(ed.options["pl_in_mm"])
		"pl_from_end":
			ed.options["pl_from_end"] = not bool(ed.options["pl_from_end"])
		"pl_place":
			var mm := bool(ed.options["pl_in_mm"]) and length(ed) > 0.0
			var full: float = length(ed) if mm else 100.0
			var of := along(ed)
			ed.table.open_keyboard(mm_text(float(ed.options["pl_at"]) * full), func(text: String) -> void:
				var typed := text.strip_edges().replace(",", ".")
				if ed.table.active_tool != "create_plane" or along(ed) != of:
					return
				if not typed.is_valid_float() or typed.to_float() < 0.0 or typed.to_float() > full * (1.0 + 1e-6):
					ed.table.set_status("Enter a number from 0 to %s%s." % [mm_text(full), " mm, the length of the line" if mm else ""])
					ed.UiFeedback.haptic(ed.table._right, "error")
					return
				slide(ed, typed.to_float() / full)
				ed._update_options(), {"title": "How far along (%s)" % ("mm" if mm else "%")})
		_:
			if not id.begins_with("pl_at:"):
				return false
			slide(ed, id.get_slice(":", 1).to_float())
	return true


static func slide(ed, to: float) -> void:
	ed.options["pl_at"] = clampf(to, 0.0, 1.0)


static func body(ed) -> Dictionary:
	var out := {"plane_type": TYPE, "along": along(ed), "from_end": bool(ed.options["pl_from_end"])}
	if not ed.vertices.is_empty():
		var v: Dictionary = ed.vertices[0]
		out["through"] = (v["ref"] as Dictionary).duplicate(true) if v.has("ref") else {"vertex_ref": PartFeatures.vertex_ref(str(v["body_id"]), int(v["index"]))}
		out["from_end"] = false
	elif bool(ed.options["pl_in_mm"]) and length(ed) > 0.0:
		out["at_distance"] = float(ed.options["pl_at"]) * length(ed)
	else:
		out["at_fraction"] = float(ed.options["pl_at"])
	return out


static func load_row(ed, row: Dictionary) -> void:
	## A plane that was made, for the panel.
	ed.options["pl_method"] = "line"
	ed.options["pl_from_end"] = bool(row.get("from_end", false))
	ed.options["pl_in_mm"] = row.get("at_distance") != null
	var at: Variant = row.get("at_fraction") if row.get("at_fraction") != null else row.get("fraction_in_use")
	ed.options["pl_at"] = clampf(float(at), 0.0, 1.0) if at != null else 0.5
	ed.curve_picks = []
	ed.edges = []
	ed.vertices = []
	var of: Dictionary = PartFeatures.compact_ref(row["along"])
	if of.has("edge_ref"):
		ed.edges = [{"kind": "edge", "body_id": str(of["edge_ref"]["body_id"]), "index": int(of["edge_ref"]["index"]), "key": "edge:%s:%d" % [of["edge_ref"]["body_id"], int(of["edge_ref"]["index"])]}]
	else:
		var in_3d := AsPicks3D.line_of(of, ed.table.build.features)
		ed.curve_picks = [in_3d if not in_3d.is_empty() else {"kind": "curve", "ref": of, "sketch_feature_id": "", "sketch_id": str(of.get("sketch_id", "")), "entity_type": str(of.get("entity_type", "")),
				"entity_id": str(of.get("entity_id", "")), "key": "curve:%s:%s" % [of.get("sketch_id", ""), of.get("entity_id", JSON.stringify(of))]}]
	if row.get("through") is Dictionary:
		ed.vertices = [_point_of(PartFeatures.compact_ref(row["through"]), ed.table.build.features)]


static func _point_of(ref: Dictionary, features: Array) -> Dictionary:
	## The picked point that a plane goes through. One the table does not know the place of (a point of a 2D sketch) is kept, and sent back as it came.
	if ref.get("vertex_ref") is Dictionary:
		var v: Dictionary = ref["vertex_ref"]
		return {"kind": "vertex", "body_id": str(v["body_id"]), "index": int(v["index"]), "key": "vertex:%s:%d" % [v["body_id"], int(v["index"])]}
	for row in features:
		for p in AsPicks3D.points_of(row):
			if p["ref"] == ref:
				return p
	return {"kind": "vertex", "body_id": "", "index": -1, "key": "point:%s" % JSON.stringify(ref), "ref": ref}


static func row_payload(row: Dictionary) -> Dictionary:
	## The PATCH that puts it back: only the place it has (one that is named lets go of the others).
	var out := {"along": PartFeatures.compact_ref(row["along"]), "from_end": bool(row.get("from_end", false))}
	for key in PLACES:
		if row.get(key) != null:
			out[key] = PartFeatures.compact_ref(row[key]) if row[key] is Dictionary else row[key]
	return out


static func summary(f: Dictionary) -> String:
	var text := "square to a line, "
	if f.get("through") != null:
		text += "through a point"
	elif f.get("at_distance") != null:
		text += "at %s mm" % mm_text(float(f["at_distance"]))
	else:
		text += "at %s %%" % mm_text(float(f.get("at_fraction", 0.0)) * 100.0)
	if bool(f.get("from_end", false)) and f.get("through") == null:
		text += " from its end"
	if (f.get("warnings", []) as Array).has("line_too_short"):
		text += ", the line is shorter now: at its end"
	return text
