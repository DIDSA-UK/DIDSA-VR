extends RefCounted
## 3D sketch: which relations and sizes fit what is selected, and which it has. As DIDSA-CAD's client/lib/sketch3d/things.dart; the words are in words.gd.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const Words := preload("res://scripts/design_table/sketch3d/words.gd")


static func parts_of(state: State, selection: Array) -> Dictionary:
	## The points (ids) and the lines (as they are in the sketch) of a selection.
	return {
		"points": selection.filter(func(id: String) -> bool: return state.place_of(id) != null),
		"lines": selection.map(state.line).filter(func(l: Variant) -> bool: return l != null),
	}


static func _same_set(a: Array, b: Array) -> bool:
	return a.size() == b.size() and b.all(a.has)


static func _is_end(point: String, l: Dictionary) -> bool:
	return l["a"] == point or l["b"] == point


static func same_size(state: State, z: Dictionary) -> Variant:
	## The size of `state` that measures the same thing as `z`, or null.
	for s in state.sizes:
		if s["kind"] == z["kind"] and _text(s, "axis") == _text(z, "axis") and _text(s, "plane") == _text(z, "plane") and s.get("part") == null \
				and _same_set(Words.list(s, "points"), z["points"]) and _same_set(Words.list(s, "lines"), z["lines"]):
			return s
	return null


static func _text(one: Dictionary, key: String) -> String:
	return one[key] if one.get(key) is String else ""


static func about(state: State, selection: Array) -> Dictionary:
	## The relations and sizes that say something about what is selected, in the order of the sketch: {relations, sizes}.
	var parts := parts_of(state, selection)
	var line_ids: Array = parts["lines"].map(func(l: Dictionary) -> String: return l["id"])
	var is_about := func(one: Dictionary) -> bool:
		var points := Words.list(one, "points")
		if Words.list(one, "lines").any(line_ids.has) or points.any(parts["points"].has):
			return true
		var between: Variant = state.line_between(points[0], points[1]) if points.size() == 2 and not line_ids.is_empty() else null
		return between != null and line_ids.has(between["id"])
	return {"relations": state.relations.filter(is_about), "sizes": state.sizes.filter(is_about)}


static func offered_sizes(state: State, selection: Array) -> Array:
	## The sizes that what is selected can be given and does not have, each with what it is now.
	var parts := parts_of(state, selection)
	var points: Array = parts["points"]
	var lines: Array = parts["lines"]
	var offers := []
	var offer := func(kind: String, of_points: Array, of_lines: Array, axis := "", plane := "") -> void:
		var z := Steps.size(kind, 0.0, of_points, of_lines, axis, plane)
		var now := Words.measured(state, z)
		if not is_nan(now) and same_size(state, z) == null:
			z["value"] = now
			offers.append(z)
	var along := func(a: String, b: String, k: int) -> void:
		if not state.fixed().shared(k, a, b):
			offer.call("along", [a, b], [], G.AXIS_KEYS[k])
	var line := func(l: Dictionary) -> void:
		offer.call("length", [], [l["id"]])
		var ends := state.ends_of(l)
		var d := G.sub(ends[1], ends[0])
		if G.axis_of(d) >= 0:
			return
		for key in ["front", "right", "top"]:
			var axes: Array = Words.SLOPE_AXES[key]
			if absf(d[axes[0]]) > G.SAME_PLACE and absf(d[axes[1]]) > G.SAME_PLACE:
				offer.call("slope", [], [l["id"]], "", key)
		for k in 3:
			if absf(d[k]) > G.SAME_PLACE:
				along.call(l["a"], l["b"], k)
	match [points.size(), lines.size()]:
		[0, 1]:
			line.call(lines[0])
		[1, 0]:
			if points[0] != State.ORIGIN:
				for k in 3:
					along.call(State.ORIGIN, points[0], k)
		[2, 0]:
			var l: Variant = state.line_between(points[0], points[1])
			if l != null:
				line.call(l)
			else:
				for k in 3:
					along.call(points[0], points[1], k)
		[1, 1]:
			if not _is_end(points[0], lines[0]):
				offer.call("to_line", points, [lines[0]["id"]])
		[0, 2]:
			var one: Dictionary = lines[0]
			var two: Dictionary = lines[1]
			var d := _way(state, one)
			var e := _way(state, two)
			if G.length(G.cross(G.unit(d), G.unit(e))) > 1e-6:
				offer.call("angle", [], [one["id"], two["id"]])
			elif not _is_end(one["a"], two):
				var from: String = one["b"] if one["a"] == State.ORIGIN else one["a"]
				if not _is_end(from, two) and Words.measured(state, Steps.size("to_line", 0.0, [from], [two["id"]])) > G.SAME_PLACE:
					offer.call("to_line", [from], [two["id"]])
	return offers


static func _way(state: State, l: Dictionary) -> PackedFloat64Array:
	var ends := state.ends_of(l)
	return G.sub(ends[1], ends[0])


static func offered_relations(state: State, selection: Array, is_free := Callable()) -> Array:
	## The relations that can be put on what is selected. `is_free`: (point id) -> whether anything can still move it. The server says so when the sketch holds one
	## already in some other way.
	var parts := parts_of(state, selection)
	var points: Array = parts["points"]
	var lines: Array = parts["lines"]
	var offers := []
	var offer := func(kind: String, of_points: Array, of_lines: Array, axes := "") -> void:
		var ids := of_lines.map(func(l: Dictionary) -> String: return l["id"])
		var there := state.relations.any(func(r: Dictionary) -> bool:
			return r["kind"] == kind and _text(r, "axes") == axes and _same_set(Words.list(r, "points"), of_points) and _same_set(Words.list(r, "lines"), ids))
		if not there:
			offers.append(Steps.relation(kind, of_points, ids, axes))
	var line := func(l: Dictionary) -> void:
		var d := _way(state, l)
		# Along each axis, then on each plane.
		for axes in [[1, 2], [0, 2], [0, 1], [2], [0], [1]]:
			var left := holds_line(state, l, axes)
			if left.any(func(k: int) -> bool: return absf(d[k]) > G.SAME_PLACE):
				offer.call("same", [l["a"], l["b"]], [], "".join(axes.map(func(k: int) -> String: return G.AXIS_KEYS[k])))
	match [points.size(), lines.size()]:
		[0, 1]:
			line.call(lines[0])
		[1, 0]:
			if points[0] != State.ORIGIN and (not is_free.is_valid() or is_free.call(points[0])):
				offer.call("pinned", points, [])
		[2, 0]:
			var l: Variant = state.line_between(points[0], points[1])
			if l != null:
				line.call(l)
			else:
				var apart := range(3).filter(func(k: int) -> bool: return not state.fixed().shared(k, points[0], points[1]))
				if apart.size() > 1:
					offer.call("same", points, [], "xyz")
				for k in apart:
					offer.call("same", points, [], G.AXIS_KEYS[k])
		[3, 0]:
			var three := _middle_last(state, points)
			offer.call("middle", [three[2], three[0], three[1]], [])
			var d := G.sub(state.place_of(three[1]), state.place_of(three[0]))
			var most := 0
			for k in [1, 2]:
				if absf(d[k]) > absf(d[most]):
					most = k
			offer.call("mirror", three, [], G.AXIS_KEYS[most])
		[1, 1]:
			if not _is_end(points[0], lines[0]):
				offer.call("on_line", points, lines)
				offer.call("middle", points, lines)
		[0, 2]:
			if not _is_end(lines[0]["a"], lines[1]) and not _is_end(lines[0]["b"], lines[1]):
				offer.call("parallel", [], lines)
			offer.call("square", [], lines)
			offer.call("in_line", [], lines)
			offer.call("equal", [], lines)
		_:
			if points.is_empty() and lines.size() > 2:
				offer.call("equal", [], lines)
	return offers


static func holds_line(state: State, l: Dictionary, axes: Array) -> Array:
	## The coordinates that are left free between the ends of `l` when they also share `axes`. [] when they share those already, or when that would put the ends
	## together.
	var now := range(3).filter(func(k: int) -> bool: return state.fixed().shared(k, l["a"], l["b"]))
	if axes.all(now.has):
		return []
	return range(3).filter(func(k: int) -> bool: return not now.has(k) and not axes.has(k))


static func _middle_last(state: State, three: Array) -> Array:
	## Three points with the one nearest the middle of the other two last.
	var off := func(i: int) -> float:
		var others := three.duplicate()
		others.remove_at(i)
		return G.dist(state.place_of(three[i]), G.middle(state.place_of(others[0]), state.place_of(others[1])))
	var m := 0
	for j in [1, 2]:
		if off.call(j) < off.call(m) - 1e-9:
			m = j
	var out := three.duplicate()
	out.remove_at(m)
	return out + [three[m]]


static func foot_on(p: PackedFloat64Array, a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	## The place on the endless line through `a` and `b` that is nearest to `p`.
	var d := G.sub(b, a)
	var l2 := G.dot(d, d)
	return a if l2 == 0.0 else G.along(a, d, G.dot(G.sub(p, a), d) / l2)


static func unknown_kinds(state: State) -> Array:
	## The kinds of relations and sizes that this app has no words for, each once: a newer app or server made them.
	var known := ["same", "on_line", "middle", "parallel", "square", "in_line", "equal", "in_plane", "beside", "square_to", "on_edge", "follow", "pinned", "mirror",
			"length", "along", "slope", "angle", "to_line", "to_plane"]
	var out := []
	for one in state.relations + state.sizes:
		var kind := str(one.get("kind", ""))
		if not known.has(kind) and not out.has(kind):
			out.append(kind)
	return out
