extends RefCounted
## A whole 3D sketch as the server and the native file hold it (DIDSA-CAD docs/3d-sketch-worker-briefs.md, "Agreed between sessions"). Never changed in place.
##
## The points, lines, bends, relations and sizes ARE the server's own dictionaries, so a field or a kind this app does not know goes back as it came (Undo and
## Cancel send the whole sketch). Read them, never write in them.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const FixedCoordinates := preload("res://scripts/design_table/sketch3d/fixed_coordinates.gd")
const ORIGIN := "origin" ## the point that always exists, at 0, 0, 0, and is never listed
const LISTS := ["points", "lines", "bends", "relations", "sizes"]

var points: Array = [] ## [{id, x, y, z}]
var lines: Array = [] ## [{id, a, b, construction}]
var bends: Array = [] ## [{point_id, radius}]
var relations: Array = [] ## [{id, kind, points, lines, axes, part, inferred}]
var sizes: Array = [] ## [{id, kind, points, lines, axis, plane, part, value, label}]
var more := {} ## whatever else the server says

var pieces: Variant = null ## for targets.gd, which keeps its Piece of each line here
var _places: Variant = null ## id -> PackedFloat64Array, the origin first: the order in which equally near ones are caught
var _by_id: Variant = null
var _fixed: RefCounted = null
var _quick: Variant = null


static func from_json(json: Dictionary) -> RefCounted:
	var s: RefCounted = new()
	for key in json:
		if LISTS.has(key):
			s.set(key, json[key] if json[key] is Array else [])
		else:
			s.more[key] = json[key]
	for key in ["relations", "sizes"]:
		s.set(key, s.get(key).map(_with_whole_part))
	return s


static func _with_whole_part(one: Dictionary) -> Dictionary:
	## Godot reads every number in a JSON as a float. A reference to the part has whole ones in it, which have to stay equal to those the part gives.
	return one if one.get("part") == null else one.merged({"part": _whole(one["part"])}, true)


static func _whole(value: Variant) -> Variant:
	if value is float:
		return int(value) if value == floorf(value) and absf(value) < 1e15 else value
	if value is Array:
		return value.map(_whole)
	if value is Dictionary:
		var out := {}
		for key in value:
			out[key] = _whole(value[key])
		return out
	return value


func to_json() -> Dictionary:
	var out := more.duplicate()
	for key in LISTS:
		out[key] = get(key)
	return out


func with(changes: Dictionary) -> RefCounted:
	## The same sketch with the lists of `changes` in place of its own.
	var s: RefCounted = new()
	for key in LISTS:
		s.set(key, changes.get(key, get(key)))
	s.more = more
	return s


func places() -> Dictionary:
	if _places == null:
		_places = {ORIGIN: G.v(0, 0, 0)}
		for p in points:
			_places[p["id"]] = G.v(p["x"], p["y"], p["z"])
	return _places


func quick_places() -> PackedVector3Array:
	## The same in single precision, in the same order: for a first look (Aim.may_catch).
	if _quick == null:
		_quick = PackedVector3Array(places().values().map(func(p: PackedFloat64Array) -> Vector3: return G.vec(p)))
	return _quick


func drawn_places() -> PackedVector3Array:
	## The same of what is drawn: without the origin (the first), unless a line ends there.
	return quick_places() if uses_point(ORIGIN) else quick_places().slice(1)


func place_of(point_id: String) -> Variant:
	## Where a point is, or null.
	return places().get(point_id)


func _things() -> Dictionary:
	if _by_id == null:
		_by_id = {"lines": {}, "relations": {}, "sizes": {}}
		for list in _by_id:
			for one in get(list):
				_by_id[list][one["id"]] = one
	return _by_id


func line(id: String) -> Variant:
	## {id, a, b, construction}, or null.
	return _things()["lines"].get(id)


func relation(id: String) -> Variant:
	return _things()["relations"].get(id)


func size(id: String) -> Variant:
	return _things()["sizes"].get(id)


func has(id: String) -> bool:
	## Whether there is a point, line, relation or size `id`.
	return places().has(id) or line(id) != null or relation(id) != null or size(id) != null


func fixed() -> FixedCoordinates:
	## Which coordinates the relations and sizes already hold to each other.
	if _fixed == null:
		_fixed = FixedCoordinates.new(self)
	return _fixed


func point_at(at: PackedFloat64Array, tolerance := G.SAME_PLACE) -> String:
	## The point at `at`, or "".
	var all := places()
	for id in all:
		if G.dist(all[id], at) <= tolerance:
			return id
	return ""


func ends_of(a_line: Dictionary) -> Array:
	## [where its `a` is, where its `b` is], or [] when one of them is not there.
	var a: Variant = place_of(a_line["a"])
	var b: Variant = place_of(a_line["b"])
	return [] if a == null or b == null else [a, b]


func line_between(a: String, b: String) -> Variant:
	for l in lines:
		if l["a"] == a and l["b"] == b or l["a"] == b and l["b"] == a:
			return l
	return null


func uses_point(id: String) -> bool:
	return lines.any(func(l: Dictionary) -> bool: return l["a"] == id or l["b"] == id)


func moved(to: Dictionary) -> RefCounted:
	## The same sketch with the points of `to` (id -> place) there.
	if to.is_empty():
		return self
	return with({"points": points.map(func(p: Dictionary) -> Dictionary:
		if not to.has(p["id"]):
			return p
		var q := p.duplicate()
		for k in 3:
			q[G.AXIS_KEYS[k]] = to[p["id"]][k]
		return q)})


func is_empty() -> bool:
	return points.is_empty() and lines.is_empty()
