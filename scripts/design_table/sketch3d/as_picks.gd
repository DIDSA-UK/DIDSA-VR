extends RefCounted
## The lines and points of a closed 3D sketch as the other tools of the table pick them: read from its row in the BUILD tree (which has the whole sketch in it), shaped
## like the curves of sketch_picks.gd and the corners of topology_pick.gd, each with the reference the server wants for it.

const CutBox := preload("res://scripts/design_table/cut_box.gd")
const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Bends := preload("res://scripts/design_table/sketch3d/bends.gd")
const TYPE := "sketch_3d"
const IN_WORDS := "a line of a 3D sketch"


static func lines_of(row: Dictionary) -> Array:
	## Every line of the sketch, helpers too: a picked curve with `points` (pairs, along half of the arc of a bend at its ends), `ends` (where its two points are) and
	## `ref` (how a path names it). [] for a row without a sketch in it.
	if row.get("type") != TYPE or not row.get("state") is Dictionary:
		return []
	var state: State = State.from_json(row["state"])
	var bent := {} if state.bends.is_empty() else Bends.bent_lines(state, Bends.round_corners(state))
	var out := []
	for l in state.lines:
		var ends := state.ends_of(l)
		if ends.is_empty():
			continue
		var way: Array = bent.get(l["id"], ends).map(G.vec)
		var pairs := PackedVector3Array()
		for i in range(1, way.size()):
			pairs.append_array([way[i - 1], way[i]])
		var one := line_of({"sketch_3d_feature_id": str(row["id"]), "sketch_3d_line_id": str(l["id"])})
		one.merge({"points": pairs, "ends": PackedVector3Array(ends.map(G.vec)), "construction": l.get("construction", false)})
		out.append(one)
	return out


static func points_of(row: Dictionary) -> Array:
	## Its points, and the origin when a line ends there: a picked corner with `at` (its place) in place of a body's vertex.
	if row.get("type") != TYPE or not row.get("state") is Dictionary:
		return []
	var state: State = State.from_json(row["state"])
	var out := []
	var places := state.places()
	for id in places:
		if id != State.ORIGIN or state.uses_point(id):
			out.append({"kind": "vertex", "body_id": "", "index": -1, "at": G.vec(places[id]), "in_3d": true, "sketch_feature_id": str(row["id"]), "key": "point3d:%s:%s" % [row["id"], id],
				"ref": {"sketch_3d_ref": {"feature_id": str(row["id"]), "entity_type": "point", "entity_id": str(id)}}})
	return out


static func line_of(ref: Dictionary, rows: Array = []) -> Dictionary:
	## The picked curve that a reference of a feature names, in either way the server writes one, or {}. With the BUILD tree's rows it has its places too, if the line is
	## still there.
	var id := str(ref.get("sketch_3d_feature_id", "")) if ref.get("sketch_3d_feature_id") != null else ""
	var line := str(ref.get("sketch_3d_line_id", ""))
	if ref.get("sketch_3d_ref") is Dictionary:
		id = str(ref["sketch_3d_ref"]["feature_id"])
		line = str(ref["sketch_3d_ref"]["entity_id"])
	if id == "":
		return {}
	for row in rows:
		if str(row.get("id", "")) == id:
			for one in lines_of(row):
				if one["entity_id"] == line:
					return one
	return {"kind": "curve", "sketch_feature_id": id, "sketch_id": "", "entity_type": "line", "entity_id": line, "in_3d": true, "key": "line3d:%s:%s" % [id, line],
		"ref": {"sketch_3d_feature_id": id, "sketch_3d_line_id": line}}


static func axis_ref(line: Dictionary) -> Dictionary:
	## A picked line as an axis or a direction.
	return {"sketch_3d_ref": {"feature_id": line["sketch_feature_id"], "entity_type": "line", "entity_id": line["entity_id"]}}


static func in_plane(line: Dictionary, plane: Dictionary, within := 0.001) -> bool:
	## Whether both ends of a picked line are in a sketch's plane (`within` in mm, and what single precision loses so far from the origin: the server judges what is
	## close). True when that is not known.
	if plane.is_empty() or not line.has("ends"):
		return true
	var origin: Vector3 = plane["origin"]
	return Array(line["ends"]).all(func(p: Vector3) -> bool: return absf((p - origin).dot(plane["n"])) <= within + 1e-6 * (p.length() + origin.length()))


static func nearest_point(points: Array, part: Node3D, world_origin: Vector3, world_dir: Vector3, reach: float) -> Dictionary:
	## The one of `points` (points_of) nearest to the laser, within `reach` (world metres), with its `distance` along it, or {}.
	var best := {}
	var gap := reach
	var cut: CutBox = CutBox.on(part)
	for one in points:
		if cut != null and not cut.contains(one["at"]):
			continue
		var at: Vector3 = part.global_transform * (one["at"] as Vector3)
		var along := (at - world_origin).dot(world_dir)
		var off := at.distance_to(world_origin + world_dir * along)
		if along > 0.0 and off < gap:
			gap = off
			best = one.duplicate()
			best["distance"] = along
	return best
