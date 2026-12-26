extends RefCounted
## What a point or a line of a 3D sketch can be held to of the part, by hand. As DIDSA-CAD's client/lib/sketch3d/part_offers.dart.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const Kept := preload("res://scripts/design_table/sketch3d/kept.gd")


static func words(to: Targets.Caught) -> String:
	## "a corner of the part": what was pulled on there.
	if to.part_point != null:
		return {"corner": "a corner of the part", "centre": "the centre of a round edge", "middle": "the middle of an edge"}[to.part_point["kind"]]
	return "a flat face" if to.face != null else "an edge of the part"


static func to_replace(state: State, selection: Array) -> Dictionary:
	## The relation or size to the part that is selected by itself, as {id, points, lines, value}: a pull on something of the part offers to put it on that instead.
	## {} when it is something else.
	if selection.size() != 1:
		return {}
	for one in [state.relation(selection[0]), state.size(selection[0])]:
		if one != null and one.get("part") is Dictionary:
			return {"id": one["id"], "points": one["points"], "lines": one["lines"], "value": one.get("value", NAN)}
	return {}


static func distance(state: State, point: String, to: Targets.Caught) -> float:
	## From a point to the flat face that was pulled on.
	return absf(G.dot(G.sub(state.place_of(point), to.face["at"]), to.face["normal"]))


static func _same_set(a: Array, b: Array) -> bool:
	return a.size() == b.size() and a.all(b.has)


static func offered(state: State, points: Array, lines: Array, to: Targets.Caught, is_free := Callable(), value := NAN) -> Dictionary:
	## {relations, sizes}: what `points` and `lines` (ids) can be given to `to`. Those that are there already are left out, and all where nothing can move any more
	## (`is_free`, point id -> bool). `value`: for a size that takes the place of another.
	var out := {"relations": [], "sizes": []}
	var relate := func(kind: String, part: Dictionary, of_points: Array, of_lines: Array) -> void:
		for r in state.relations:
			if r["kind"] == kind and r.get("part") == part and _same_set(r["points"], of_points) and _same_set(r["lines"], of_lines):
				return
		out["relations"].append(Steps.relation(kind, of_points, of_lines, "", part))
	var all := {}
	for id in points:
		all[id] = true
	for id in lines:
		var l: Variant = state.line(id)
		if l != null:
			all[l["a"]] = true
			all[l["b"]] = true
	if all.is_empty() or is_free.is_valid() and not all.keys().any(func(id: String) -> bool: return id != State.ORIGIN and is_free.call(id)):
		return out
	var one_point: bool = lines.is_empty() and points.size() == 1 and points[0] != State.ORIGIN
	if to.part_point != null:
		if one_point:
			relate.call("follow", Kept.part_of_point(to.part_point), points, [])
	elif to.face == null:
		if one_point:
			relate.call("on_edge", {"edge": to.piece.edge["ref"]}, points, [])
	else:
		var part := {"plane": {"face_ref": to.face["ref"]}}
		if not all.has(State.ORIGIN): # that can not be brought there
			relate.call("in_plane", part, all.keys(), [])
		if points.is_empty() and lines.size() == 1:
			relate.call("beside", part, [], lines)
			relate.call("square_to", part, [], lines)
		if one_point and not state.sizes.any(func(z: Dictionary) -> bool: return z["kind"] == "to_plane" and z.get("part") == part and z["points"] == points):
			var now := value if not is_nan(value) else distance(state, points[0], to)
			if now > G.SAME_PLACE:
				out["sizes"].append(Steps.size("to_plane", now, points, [], "", "", part))
	return out
