extends RefCounted
## 3D sketch: the relations and sizes of one new end, each only if it fixes something nothing before it does, and the words for them ("Will keep: along X, level with
## the point"). As DIDSA-CAD's client/lib/sketch3d/kept.dart.
##
## The rule: what caught the cursor is kept, what was typed becomes a size, what merely happens to match is not kept.
##
## A hold says how one coordinate of a place is fixed: {point, offset, typed}, `offset` mm (0: the very same) from that of `point`; typed: the user typed it, so it
## is kept with Infer off too. Holds are three of them, for x, y and z; null where nothing fixes it.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")

const NEW_POINT := "*point" ## stand for the point and the line a trigger will make, until they have ids. A real id never holds a star
const NEW_LINE := "*line"
const NO_HOLDS := [null, null, null]
const ON_PART := {"corner": "on the corner", "centre": "on the centre", "middle": "on the middle of the edge"}

var sizes: Array = []

var _state: State
var _at: PackedFloat64Array
var _start_id := "" ## the point the line starts at, or "" for a first point
var _end_id := "" ## the point `_at` is, when it is there already
var _over := "" ## the existing line that the way there lies on
var _infer := true
var _drawn_on: SketchPlane = null ## the plane that is on, for the words
var _held := G.HeldDirections.new()
var _first: Array = []
var _after: Array = []
var _same := {} ## point id -> the axes on which the end is the same as it
var _held_already := {} ## coordinates that are held to the start without anything more being kept
var _first_words: Array = []
var _plane_words: Array = []
var _after_words: Array = []
var _size_words: Array = []
var _through := ["", "", ""] ## for each axis, a point whose coordinate the thing that was caught gives the end, if there is one


static func hold(point: String, offset := 0.0, typed := false) -> Dictionary:
	return {"point": point, "offset": offset, "typed": typed}


static func plus(one: Variant, distance: float) -> Variant:
	return null if one == null else hold(one["point"], one["offset"] + distance, true)


func _init(state: State, at: PackedFloat64Array, start_id: String, end_id: String, over: String, infer: bool, drawn_on: SketchPlane) -> void:
	_state = state
	_at = at
	_start_id = start_id
	_end_id = end_id
	_over = over
	_infer = infer
	_drawn_on = drawn_on


func _end() -> String:
	return _end_id if _end_id != "" else NEW_POINT


func _full(kind: String, said: String, lines: Array = [], part: Variant = null) -> void:
	_first.append(Steps.relation(kind, [NEW_POINT], lines, "", part, true))
	for k in 3:
		_held.add(G.axis_vector(k))
	_first_words.append(said)


static func part_of_point(p: Dictionary) -> Dictionary:
	## The `part` of a "follow", for one of Targets.Part's points.
	return {{"corner": "vertex", "centre": "circle_centre", "middle": "edge_middle"}[p["kind"]]: p["ref"]}


func _on_line(l: Dictionary) -> void:
	_first.append(Steps.relation("on_line", [NEW_POINT], [l["id"]], "", null, true))
	var ends := _state.ends_of(l)
	for d in G.square_to(G.sub(ends[1], ends[0])):
		_held.add(d)
	for k in 3:
		if absf(ends[0][k] - ends[1][k]) <= G.SAME_PLACE:
			_through[k] = l["a"]
	_first_words.append("on that line")


func caught(c: Targets.Caught) -> void:
	if _end_id != "":
		_first_words.append("joined")
		return
	if not _infer:
		return
	if c != null and c.middle_of != null:
		var l: Dictionary = c.middle_of
		_full("middle", "on the middle", [l["id"]])
		var ends := _state.ends_of(l)
		for k in 3:
			if absf(ends[0][k] - ends[1][k]) <= G.SAME_PLACE or _state.fixed().known(k, l["a"], l["b"]):
				_through[k] = l["a"]
	elif c != null and c.part_point != null:
		_full("follow", ON_PART[c.part_point["kind"]], [], part_of_point(c.part_point))
		_through.fill(State.ORIGIN)
	elif c != null and c.piece != null and c.piece.line != null:
		_on_line(c.piece.line)
	elif c != null and c.piece != null:
		_first.append(Steps.relation("on_edge", [NEW_POINT], [], "", {"edge": c.piece.edge["ref"]}, true))
		for d in G.square_to(c.piece.way):
			_held.add(d)
		for k in 3:
			if absf(c.piece.way[k]) <= G.SAME_PLACE:
				_through[k] = State.ORIGIN
		_first_words.append("on that edge")
	elif c != null and c.face != null:
		_first.append(Steps.relation("in_plane", [NEW_POINT], [], "", {"plane": {"face_ref": c.face["ref"]}}, true))
		_held.add(c.face["normal"])
		var k := G.axis_of(c.face["normal"], 1e-6)
		if k >= 0:
			_through[k] = State.ORIGIN
		_first_words.append("on that face")
	elif _over != "":
		_on_line(_state.line(_over))
		_through.fill("")


func _fixes(k: int, point: String) -> bool:
	## Whether holding coordinate `k` to `point` fixes something new: about the end, or about how `point` lies to what caught the end.
	if _end_id != "":
		return not _state.fixed().known(k, point, _end_id)
	if _held.add(G.axis_vector(k)):
		return true
	return _through[k] != "" and not _state.fixed().known(k, point, _through[k])


func holds(all: Array) -> void:
	for k in 3:
		var h: Variant = all[k]
		if h == null or h["point"] == _end_id:
			continue
		var point: String = h["point"]
		if absf(h["offset"]) <= G.SAME_PLACE:
			if not _infer and not h["typed"]:
				continue
			if _fixes(k, point):
				_same.get_or_add(point, {})[k] = true
			elif point == _start_id and (_end_id != "" or _through[k] != ""):
				_held_already[k] = true
		elif not _state.fixed().measures(point, _end_id, G.axis_vector(k)) if _end_id != "" else _fixes(k, point):
			sizes.append(Steps.size("along", G.tidy(absf(h["offset"])), [point, _end()], [], G.AXIS_KEYS[k]))
			if not _size_words.has("the distance"):
				_size_words.append("the distance")


func plane(on: SketchPlane, start: Variant) -> void:
	## `on`: a picked one, or null.
	if on == null or _end_id != "" or not _infer:
		return
	if on.holds(_at, on.at):
		if not _held.add(on.normal):
			return
		_after.append(Steps.relation("in_plane", [NEW_POINT], [], "", {"plane": on.ref}, true))
		_plane_words.append("on that plane")
	elif start != null and _over == "" and on.holds(_at, start) and _held.add(on.normal):
		_after.append(Steps.relation("beside", [], [NEW_LINE], "", {"plane": on.ref}, true))
		_plane_words.append("parallel to that plane")


func _known(k: int) -> bool:
	## Whether coordinate `k` of the point that is there already is held to the start, by the sketch or by what is being kept now.
	return _state.fixed().known(k, _start_id, _end_id) or _same.get(_start_id, {}).has(k)


func length(start: PackedFloat64Array, value: float) -> void:
	var way := G.sub(_at, start)
	if _state.fixed().measures(_start_id, _end_id, way) if _end_id != "" else not _held.add(way):
		return
	sizes.append(Steps.size("length", value, [], [NEW_LINE]))
	_size_words.append("the length")


func slope(start: PackedFloat64Array, normal: int, value: float) -> void:
	## `normal`: the axis square to the plane it is measured in.
	if _end_id != "":
		if range(3).all(func(k: int) -> bool: return k == normal or _known(k)):
			return
	elif not _held.add(G.cross(G.axis_vector(normal), G.sub(_at, start))):
		return
	sizes.append(Steps.size("slope", value, [], [NEW_LINE], "", G.PLANE_NAMES[normal]))
	_size_words.append("the angle")


func like(piece: Targets.Piece, square: bool, direction: PackedFloat64Array) -> void:
	if _end_id != "" or not _infer:
		return
	var fixes := false
	for d in ([piece.way] if square else G.square_to(direction)):
		fixes = _held.add(d) or fixes
	if not fixes:
		return
	var said := "square" if square else "parallel"
	_after.append(Steps.relation(said, [], [NEW_LINE, piece.line["id"]], "", null, true))
	_after_words.append(said)


func _same_as(point: String) -> Dictionary:
	var axes := ""
	for k in 3:
		if _same[point].has(k):
			axes += G.AXIS_KEYS[k]
	return Steps.relation("same", [point, _end()], [], axes, null, true)


func relations() -> Array:
	var out := _first.duplicate()
	if _same.has(_start_id):
		out.append(_same_as(_start_id))
	var of_plane := func(r: Dictionary) -> bool: return r["kind"] == "in_plane" or r["kind"] == "beside"
	out.append_array(_after.filter(of_plane))
	for point in _same:
		if point != _start_id:
			out.append(_same_as(point))
	out.append_array(_after.filter(func(r: Dictionary) -> bool: return not of_plane.call(r)))
	return out


func words(start: Variant) -> Array:
	var from := []
	var level := []
	for point in _same:
		var axes: Array = _same[point].keys()
		if _start_id != "" and point == _start_id:
			# Along an axis only if both the other coordinates are held.
			var held: Dictionary = _same[point].merged(_held_already)
			var along := G.axis_of(G.sub(_at, start)) if held.size() > 1 else -1
			from.append("along " + G.AXIS_NAMES[along] if along >= 0 else _on_the_plane(axes[0]))
		elif _start_id == "" and axes.size() == 1 and _drawn_on != null and _drawn_on.at == null and _drawn_on.axis == axes[0]:
			from.append(_on_the_plane(axes[0]))
		else:
			var said := "level with the point" if axes.size() == 1 else "in line with the point"
			if not level.has(said):
				level.append(said)
	return _first_words + from + _plane_words + level + _after_words + _size_words


static func _on_the_plane(axis: int) -> String:
	return "on the %s plane" % G.PLANE_WORDS[axis]
