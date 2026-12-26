extends RefCounted
## 3D sketch: the steps of `/edit`, each as it is sent, the relations and sizes in them, and what a sketch becomes with them as far as that can be told here.
## As DIDSA-CAD's client/lib/sketch3d/sketch_3d_steps.dart.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")


static func relation(kind: String, points: Array = [], lines: Array = [], axes := "", part: Variant = null, inferred := false) -> Dictionary:
	## Without an id until it is sent (`named`).
	return {"id": "", "kind": kind, "points": points, "lines": lines, "axes": axes, "part": part, "inferred": inferred}


static func size(kind: String, value: float, points: Array = [], lines: Array = [], axis := "", plane := "", part: Variant = null) -> Dictionary:
	return {"id": "", "kind": kind, "points": points, "lines": lines, "axis": axis, "plane": plane, "part": part, "value": value, "label": null}


static func named(one: Dictionary, id: String, names: Dictionary) -> Dictionary:
	## The same relation or size with `id`, and every point and line in it by its name in `names`, if it has one there.
	var out := one.duplicate()
	out["id"] = id
	for key in ["points", "lines"]:
		out[key] = (one[key] as Array).map(func(n: String) -> String: return names.get(n, n))
	return out


static func add_point(id: String, at: PackedFloat64Array) -> Dictionary:
	return {"op": "add_point", "id": id, "x": at[0], "y": at[1], "z": at[2]}


static func add_line(id: String, a: String, b: String, construction := false) -> Dictionary:
	return {"op": "add_line", "id": id, "a": a, "b": b, "construction": construction}


static func add_relation(one: Dictionary) -> Dictionary:
	return {"op": "add_relation"}.merged(one)


static func add_size(one: Dictionary) -> Dictionary:
	return {"op": "add_size"}.merged(one)


static func set_size(id: String, value: float) -> Dictionary:
	return {"op": "set_size", "id": id, "value": value}


static func set_line(id: String, construction: bool) -> Dictionary:
	return {"op": "set_line", "id": id, "construction": construction}


static func move(places: Dictionary) -> Dictionary:
	## The server solves with `places` (id -> place) as what is asked for: a point goes there as far as the sketch lets it.
	var to := {}
	for id in places:
		to[id] = Array(places[id])
	return {"op": "move", "points": to}


static func delete(ids: Array) -> Dictionary:
	return {"op": "delete", "ids": ids.duplicate()}


static func pull(line_ids: Array, axis: String, distance: float, copies := 1, join := true) -> Dictionary:
	## `distance` is negative the other way along `axis`.
	return {"op": "pull", "line_ids": line_ids.duplicate(), "axis": axis, "distance": distance, "copies": copies, "join": join}


static func mirror(line_ids: Array, axis: String, point_id: String, line_id := "") -> Dictionary:
	## About a point, or about the middle of a line.
	return {"op": "mirror", "line_ids": line_ids.duplicate(), "axis": axis}.merged({"point_id": point_id} if point_id != "" else {"line_id": line_id})


static func box(at: String, reach: PackedFloat64Array, feet := true) -> Dictionary:
	## A box frame from one of its bottom corners, `at`, as far as `reach` along X, Y and Z, negative the other way. `feet`: with the four lines at the bottom.
	return {"op": "box", "at": at, "width": reach[0], "depth": reach[2], "height": reach[1], "feet": feet}


static func split(line_id: String, parts: int) -> Dictionary:
	return {"op": "split", "line_id": line_id, "parts": parts}


static func set_bend(point_id: String, radius: Variant) -> Dictionary:
	## Rounds the corner at a point. null takes the bend off.
	return {"op": "set_bend", "point_id": point_id, "radius": radius}


static func _without_op(step: Dictionary) -> Dictionary:
	var out := step.duplicate()
	out.erase("op")
	return out


static func with_drawn(state: State, steps: Array) -> State:
	## `state` after `steps`, as long as they only add things that already fit, as a line that was just drawn does, or change or delete things. null when a step
	## needs the server, or something that is not there.
	var points := state.points.duplicate()
	var lines := state.lines.duplicate()
	var bends := state.bends.duplicate()
	var relations := state.relations.duplicate()
	var sizes := state.sizes.duplicate()
	var point_ids := {State.ORIGIN: true}
	for p in points:
		point_ids[p["id"]] = true
	var line_ids := {}
	for l in lines:
		line_ids[l["id"]] = true
	for s in steps:
		match s["op"]:
			"add_point":
				points.append(_without_op(s))
				point_ids[s["id"]] = true
			"add_line":
				if not point_ids.has_all([s["a"], s["b"]]):
					return null
				lines.append(_without_op(s))
				line_ids[s["id"]] = true
				# Three lines meet there now.
				bends = bends.filter(func(b: Dictionary) -> bool: return b["point_id"] != s["a"] and b["point_id"] != s["b"])
			"add_relation", "add_size":
				if not point_ids.has_all(s["points"]) or not line_ids.has_all(s["lines"]):
					return null
				(relations if s["op"] == "add_relation" else sizes).append(_without_op(s))
			"set_line":
				var i := lines.find_custom(func(l: Dictionary) -> bool: return l["id"] == s["id"])
				if i < 0:
					return null
				lines[i] = (lines[i] as Dictionary).merged({"construction": s["construction"]}, true)
			"set_bend":
				if not point_ids.has(s["point_id"]):
					return null
				# In its place, as the server keeps it.
				var i := bends.find_custom(func(b: Dictionary) -> bool: return b["point_id"] == s["point_id"])
				if s["radius"] == null:
					if i >= 0:
						bends.remove_at(i)
				elif i >= 0:
					bends[i] = (bends[i] as Dictionary).merged({"radius": s["radius"]}, true)
				else:
					bends.append({"point_id": s["point_id"], "radius": s["radius"]})
			"delete":
				var gone := {}
				for id in s["ids"]:
					gone[id] = true
				points = points.filter(func(p: Dictionary) -> bool: return not gone.has(p["id"]))
				for l in lines:
					if gone.has(l["id"]) or gone.has(l["a"]) or gone.has(l["b"]):
						gone[l["id"]] = true
						bends = bends.filter(func(b: Dictionary) -> bool: return b["point_id"] != l["a"] and b["point_id"] != l["b"])
				lines = lines.filter(func(l: Dictionary) -> bool: return not gone.has(l["id"]))
				var stays := func(one: Dictionary) -> bool:
					return not ([one["id"]] + one.get("points", []) + one.get("lines", [])).any(func(id: String) -> bool: return gone.has(id))
				relations = relations.filter(stays)
				sizes = sizes.filter(stays)
				for id in gone:
					point_ids.erase(id)
					line_ids.erase(id)
			_:
				return null
	return state.with({"points": points, "lines": lines, "bends": bends, "relations": relations, "sizes": sizes})
