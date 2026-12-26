extends RefCounted
## 3D sketch: the labels of the sizes and the marks of the relations: what they say and where they stand, in the sketch's mm. As DIDSA-CAD's
## client/lib/sketch3d/notes.dart, but in space: a label stands beside the middle of what it is about and faces the user, so it is not laid out for one view.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Words := preload("res://scripts/design_table/sketch3d/words.gd")
const Things := preload("res://scripts/design_table/sketch3d/things.gd")
const Feel := preload("res://scripts/design_table/sketch3d/feel.gd")
## As the 2D sketch's glyphs, where there is one that says the same.
const MARKS := {"parallel": "//", "beside": "//", "square": "|_", "square_to": "|_", "equal": "=", "in_line": "co", "on_line": "on", "on_edge": "on", "in_plane": "on",
	"middle": "M", "pinned": "F", "mirror": "sym", "follow": "on"}


## One label.
class Note:
	var id := ""
	var is_size := false
	var text := ""
	var at: PackedFloat64Array ## the place on the sketch it is about
	var side := 1.0 ## 1: above what it is about, -1: below it
	var step := 0 ## how many others stand at the same place already
	var guides: Array = [] ## [[from, to]]: lines to draw with a size that is not a line of the sketch


static func mark(r: Dictionary) -> String:
	## "X" for along X, "XY" for on or parallel to the XY plane, "//".
	if r["kind"] == "same":
		var axes := G.axes_in(str(r.get("axes", "")))
		match axes.size():
			1:
				return G.PLANE_WORDS[axes[0]]
			2:
				return G.AXIS_NAMES[3 - axes[0] - axes[1]]
		return "XYZ"
	return MARKS.get(r["kind"], "?")


static func value(z: Dictionary) -> String:
	return G.plain_number(z["value"], 2) + ("°" if Words.is_angle(z) else "")


static func place(state: State, with_relations: bool, scale: float, first: Array, added: Dictionary = {}) -> Array:
	## The notes to show, at most `Feel.MOST_NOTES` and none on a line that is too short for it at `scale` (metres for one mm). Those of `first` (selected, open or
	## to blame) and `added` (a size that is being made) always show.
	var out := []
	var taken := {}
	var put := func(one: Dictionary, is_size: bool, must: bool) -> void:
		if not must and out.size() >= Feel.MOST_NOTES:
			return
		var spots := _size_spots(state, one) if is_size else _relation_spots(state, one)
		for spot in spots:
			var text := value(one) if is_size else mark(one)
			if not must and spot["room"] * scale < Feel.LABEL_PIXEL * 0.6 * Feel.SIZE_FONT * (text.length() + 1):
				continue
			var n := Note.new()
			n.id = one["id"]
			n.is_size = is_size
			n.text = text
			n.at = spot["at"]
			n.side = spot.get("side", 1.0 if is_size else -1.0)
			n.guides = spot.get("guides", [])
			var key := [G.vec(n.at).snapped(Vector3.ONE * 0.1), n.side]
			n.step = taken.get(key, 0)
			taken[key] = n.step + 1
			out.append(n)
	for must in [true, false]:
		if must and not added.is_empty():
			put.call(added, true, true)
		for z in state.sizes:
			if first.has(z["id"]) == must:
				put.call(z, true, must)
		if with_relations:
			for r in state.relations:
				if first.has(r["id"]) == must:
					put.call(r, false, must)
	return out


static func _size_spots(state: State, z: Dictionary) -> Array:
	var points: Array = Words.list(z, "points").map(state.place_of)
	var lines: Array = Words.list(z, "lines").map(state.line)
	if points.has(null) or lines.has(null):
		return []
	var ends := lines.map(state.ends_of)
	match z["kind"]:
		"length":
			return [_between(ends[0])]
		"slope":
			return [_between(ends[0]).merged({"side": -1.0})]
		"along":
			var k := G.AXIS_KEYS.find(z["axis"])
			var corner := G.with_axis(points[0], k, points[1][k])
			var spot := _between([points[0], corner])
			var level := G.same(corner, points[1])
			if not (level and state.line_between(z["points"][0], z["points"][1]) != null):
				spot["guides"] = [[points[0], corner]] + ([] if level else [[corner, points[1]]])
			return [spot]
		"to_line":
			var foot := Things.foot_on(points[0], ends[0][0], ends[0][1])
			var spot := _between([points[0], foot])
			spot["guides"] = [[points[0], foot]]
			# The line may stop short of there.
			if is_nan(G.place_on_piece(foot, ends[0][0], ends[0][1])):
				spot["guides"].append([foot, ends[0][0] if G.dist(foot, ends[0][0]) < G.dist(foot, ends[0][1]) else ends[0][1]])
			return [spot]
		"to_plane":
			var k := G.PLANE_WORDS.find(Words._fixed_plane(z))
			if k < 0:
				return [{"at": points[0], "room": INF}]
			var foot := G.with_axis(points[0], k, 0.0)
			return [_between([points[0], foot]).merged({"guides": [[points[0], foot]]})]
		"angle":
			var two := Words.outward(lines[0], lines[1])
			var corner: PackedFloat64Array = state.place_of(two[0][0])
			var d := G.sub(state.place_of(two[0][1]), corner)
			var from: PackedFloat64Array = state.place_of(two[1][0])
			var e := G.sub(state.place_of(two[1][1]), from)
			if two[0][0] != two[1][0]:
				# Lines that do not meet get a thread between them.
				var m := G.along(corner, d, 0.5)
				var n := G.along(from, e, 0.5)
				return [_between([m, n]).merged({"guides": [[m, n]]})]
			var arc := _arc(corner, d, e, minf(G.length(d), G.length(e)) * 0.3)
			var guides := []
			for i in range(1, arc.size()):
				guides.append([arc[i - 1], arc[i]])
			@warning_ignore("integer_division")
			return [{"at": arc[arc.size() / 2], "room": G.dist(arc[0], arc[-1]), "guides": guides}]
	return []


static func _arc(corner: PackedFloat64Array, d: PackedFloat64Array, e: PackedFloat64Array, radius: float) -> Array:
	## Round `corner` from the way `d` to the way `e`.
	var u := G.unit(d)
	var v := G.along(e, u, -G.dot(u, e))
	# In one line there is no telling which way round.
	v = G.square_to(u)[0] if G.length(v) <= G.SAME_PLACE else G.unit(v)
	var all := atan2(G.length(G.cross(d, e)), G.dot(d, e))
	return range(13).map(func(i: int) -> PackedFloat64Array:
		return G.along(G.along(corner, u, radius * cos(all * i / 12.0)), v, radius * sin(all * i / 12.0)))


static func _between(ends: Array) -> Dictionary:
	return {"at": G.middle(ends[0], ends[1]), "room": G.dist(ends[0], ends[1])}


static func _relation_spots(state: State, r: Dictionary) -> Array:
	var points: Array = Words.list(r, "points")
	var out := []
	if r["kind"] == "same" and points.size() == 2:
		var l: Variant = state.line_between(points[0], points[1])
		if l != null:
			return [_between(state.ends_of(l))]
		points = [points[0] if points[1] == State.ORIGIN else points[1]]
	elif r["kind"] == "mirror":
		points = points.slice(1) # the last of a mirror is the middle, and the second is what is held
	if not points.is_empty():
		var at: Variant = state.place_of(points[0])
		return [] if at == null else [{"at": at, "room": INF}]
	for id in Words.list(r, "lines"):
		var l: Variant = state.line(id)
		if l != null and not state.ends_of(l).is_empty():
			out.append(_between(state.ends_of(l)))
	return out
