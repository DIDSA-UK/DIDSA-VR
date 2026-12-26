extends RefCounted
## 3D sketch: which coordinates of which points the sketch already holds to each other. Used to keep only what fixes something new; the server has the last word
## (it drops an inferred relation that turns out to be implied), so this may miss a case but must never claim one that is not so. As DIDSA-CAD's
## client/lib/sketch3d/fixed_coordinates.dart.
##
## Two points are `shared` on an axis when relations make that coordinate one and the same, and `known` when the distance between them along that axis is fixed,
## by the same or by sizes. A point that follows the part, or is pinned, is known from the origin. `measures` asks less: whether one more size of that distance
## would say what is said already, where the points are now. The length of a line that lies along an axis is one, whether or not anything keeps the line there.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const ORIGIN := "origin"

var _shared_up: Array = [{}, {}, {}]
var _known_up: Array = [{}, {}, {}]
var _measured_up: Array = [{}, {}, {}]
var _changed := false


func _init(state: RefCounted) -> void: # (a state.gd; the type would make the two files need each other)
	var mirrored := [] # [axis, [one, its copy, the middle]]
	for r in state.relations:
		var points: Array = r.get("points", [])
		match r["kind"]:
			"same" when points.size() == 2:
				for k in G.axes_in(r.get("axes", "")):
					_share(k, points[0], points[1])
			"mirror" when points.size() == 3:
				var along := G.axes_in(r.get("axes", ""))
				for k in 3:
					if along.has(k):
						mirrored.append([k, points])
					else:
						_share(k, points[0], points[1])
			"pinned", "follow" when points.size() == 1:
				for k in 3:
					_know(k, points[0], ORIGIN)
	var lengths := {}
	var slopes := {} # line id -> the axis square to the plane it is measured in
	for s in state.sizes:
		var points: Array = s.get("points", [])
		var lines: Array = s.get("lines", [])
		match s["kind"]:
			"along" when points.size() == 2:
				for k in G.axes_in(s.get("axis", "")):
					_know(k, points[0], points[1])
			"length" when lines.size() == 1:
				lengths[lines[0]] = true
			"slope" when lines.size() == 1:
				var n := G.PLANE_NAMES.find(s.get("plane", ""))
				if n >= 0:
					slopes[lines[0]] = n
	var on_lines := [] # [point id, line, is its middle]
	for r in state.relations:
		if (r["kind"] == "on_line" or r["kind"] == "middle") and r.get("points", []).size() == 1 and r.get("lines", []).size() == 1:
			var l: Variant = state.line(r["lines"][0])
			if l != null:
				on_lines.append([r["points"][0], l, r["kind"] == "middle"])
	_changed = true
	while _changed: # one thing being held can make another held, so again until nothing changes
		_changed = false
		for id in lengths.keys() + slopes.keys():
			var l: Variant = state.line(id)
			if l != null:
				_from_sizes(l["a"], l["b"], lengths.has(id), slopes.get(id, -1))
		for one in on_lines:
			var a: String = one[1]["a"]
			var b: String = one[1]["b"]
			for k in 3:
				if shared(k, a, b):
					_share(k, one[0], a)
				if one[2] and known(k, a, b):
					_know(k, one[0], a)
		for one in mirrored:
			var k: int = one[0]
			var p: Array = one[1]
			if known(k, p[0], p[1]) or known(k, p[0], p[2]) or known(k, p[1], p[2]):
				_know(k, p[0], p[1])
				_know(k, p[0], p[2])
	for k in 3:
		_measured_up[k].merge(_known_up[k])
	for id in lengths:
		var l: Variant = state.line(id)
		var ends: Array = [] if l == null else state.ends_of(l)
		if ends.is_empty():
			continue
		var k := G.axis_of(G.sub(ends[1], ends[0]))
		if k >= 0:
			_join(_measured_up[k], l["a"], l["b"])


func _from_sizes(a: String, b: String, has_length: bool, slope: int) -> void:
	## What the length and the slope of a line fix between its ends.
	if slope >= 0:
		var flat := range(3).filter(func(k: int) -> bool: return k != slope)
		if flat.any(func(k: int) -> bool: return known(k, a, b)) or has_length and known(slope, a, b):
			for k in flat:
				_know(k, a, b)
	if has_length and range(3).filter(func(k: int) -> bool: return known(k, a, b)).size() == 2:
		for k in 3:
			_know(k, a, b)


func shared(axis: int, a: String, b: String) -> bool:
	return _top(_shared_up[axis], a) == _top(_shared_up[axis], b)


func known(axis: int, a: String, b: String) -> bool:
	return _top(_known_up[axis], a) == _top(_known_up[axis], b)


func measures(a: String, b: String, apart: PackedFloat64Array) -> bool:
	## Whether the distance between `a` and `b`, which lie `apart`, is fixed as they are now.
	for k in 3:
		if absf(apart[k]) > G.SAME_PLACE and _top(_measured_up[k], a) != _top(_measured_up[k], b):
			return false
	return true


static func _top(up: Dictionary, id: String) -> String:
	var top := id
	while up.has(top):
		top = up[top]
	while id != top: # shorten the way for the next time
		var next: String = up[id]
		up[id] = top
		id = next
	return top


func _join(up: Dictionary, a: String, b: String) -> void:
	var x := _top(up, a)
	var y := _top(up, b)
	if x == y:
		return
	up[x] = y
	_changed = true


func _share(k: int, a: String, b: String) -> void:
	_join(_shared_up[k], a, b)
	_know(k, a, b)


func _know(k: int, a: String, b: String) -> void:
	_join(_known_up[k], a, b)
