extends RefCounted
## A small stand-in for one 3D sketch on the server (`/document/parts/{part_id}/sketch-3d-features`), after the one of the flat app's tests. It checks that
## everything the drawing rules send is already true where the points are and that each relation or size fixes something new, does Pull, Mirror, Box frame, Split
## and bends, clears up after a deletion (only the end of a line that nothing uses any more), and moves the points for a size that is set, by a few steps of least
## change. Its rules are written from DIDSA-CAD's docs/3d-sketch-worker-briefs.md, "Agreed between sessions". The real thing is tests/e2e_sketch3d.gd.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const Words := preload("res://scripts/design_table/sketch3d/words.gd")
const Bends := preload("res://scripts/design_table/sketch3d/bends.gd")

var state: State
var dropped: Array = [] ## inferred relations the sketch already implied, in every edit so far
var warnings: Array = [] ## of every answer
var _part := {} ## what refers to it, as text -> places on it: a point; the two ends of an edge; a place on a plane and its normal
var _made := 0
var _basis_known: Array = [] ## `_fixed` of `_basis_of`
var _basis_of: State = null
var _refused := {} ## why the step that is being done can not be: the server's `detail`


func _init(of: State = null) -> void:
	state = State.new() if of == null else of


static func _key(ref: Variant) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(ref)), "", true) # (3 and 3.0 are one number on the wire)


func know_plane(ref: Dictionary, at: Variant, normal: Variant) -> void:
	_part[_key(ref)] = [G.from(at), G.from(normal)]


func know_part(part: Variant, plane: Variant) -> void:
	## `part` and `plane` as in 3d_sketch_cases.json.
	if plane is Dictionary:
		know_plane(plane["ref"], plane["at"], plane["normal"])
	if part == null:
		return
	for list in ["corners", "middles", "centres"]:
		for p in part[list]:
			_part[_key(p["ref"])] = [G.from(p["at"])]
	for e in part["edges"]:
		_part[_key(e["ref"])] = [G.from(e["a"]), G.from(e["b"])]
	for f in part["faces"]:
		know_plane({"face_ref": f["ref"]}, f["at"], f["normal"])


func answer(id: String, made := {}) -> Dictionary:
	## What the server answers to every call.
	var free := _fixed()
	var free_ids := []
	var shared := {} # what a drag goes by: 0 for a coordinate that nothing can move, else one number for each that is the same as another
	var numbers := 0
	for i in state.points.size():
		var its := [0, 0, 0]
		for k in 3:
			var left := 1.0
			for b in free:
				left -= b[3 * i + k] * b[3 * i + k]
			if left <= 1e-6:
				continue
			if not free_ids.has(state.points[i]["id"]):
				free_ids.append(state.points[i]["id"])
			for other in shared:
				if shared[other][k] != 0 and state.fixed().shared(k, other, state.points[i]["id"]):
					its[k] = shared[other][k]
			if its[k] == 0:
				numbers += 1
				its[k] = numbers
		shared[state.points[i]["id"]] = its
	return JSON.parse_string(JSON.stringify({"type": "sketch_3d", "id": id, "state": state.to_json(), "solved": true, "freedoms": state.points.size() * 3 - free.size(),
			"free_point_ids": free_ids, "shared": shared, "dropped": [], "made": made, "warnings": warnings, "locked": false, "produces": "sketch"}, "", false, true))


func edit(steps: Array) -> Dictionary:
	## {step index: [ids of what it made]}, or the `detail` of the 422 (it has a `type`) with nothing changed.
	steps = JSON.parse_string(JSON.stringify(steps, "", false, true)) # as it goes over the wire
	var before := state
	var made := {}
	_refused = {}
	# One solve comes at the end, so what a later step takes away does not stand in the way of a new relation.
	for s in steps:
		if s["op"] == "delete" and s["ids"].all(func(id: String) -> bool: return state.relation(id) != null or state.size(id) != null):
			_draw([s])
	for i in steps.size():
		var ids := []
		_step(steps[i], ids)
		if not _refused.is_empty():
			state = before
			return {"index": i}.merged(_refused)
		if not ids.is_empty():
			made[str(i)] = ids
	state = State.from_json(state.to_json())
	return made


func _refuse(type: String, more := {}) -> void:
	if _refused.is_empty():
		_refused = {"type": type}.merged(more)


func _new_id(ids: Array) -> String:
	_made += 1
	ids.append("server%d" % _made)
	return ids.back()


func _draw(steps: Array) -> void:
	var now := Steps.with_drawn(state, steps)
	if now == null:
		return _refuse("invalid_step", {"reason": "not_there"})
	if _basis_of == state and steps.all(func(s: Dictionary) -> bool: return s["op"] in ["add_point", "add_line", "set_line", "set_bend"]):
		_basis_of = now # the same equations
	state = now


func _fixed() -> Array:
	## The directions that everything in the sketch fixes: worked out again only when something else than a point or a line has changed.
	if _basis_of != state:
		_basis_known = _basis(_all(state))
		_basis_of = state
	return _basis_known


func _step(s: Dictionary, ids: Array) -> void:
	if s["op"].begins_with("add_"):
		var bad: bool = RegEx.create_from_string("^[A-Za-z0-9_-]{1,64}$").search(s["id"]) == null or s["id"] == State.ORIGIN or state.has(s["id"])
		if bad:
			return _refuse("invalid_step", {"reason": "bad id %s" % s["id"]})
	match s["op"]:
		"add_point", "set_line":
			_draw([s])
		"add_line":
			_draw([s])
			if _refused.is_empty() and G.same(state.place_of(s["a"]), state.place_of(s["b"])):
				_refuse("collapses_line", {"line_id": s["id"]})
		"add_relation", "add_size":
			_add(s)
		"set_size":
			var old: Variant = state.size(s["id"])
			if old == null:
				return _refuse("invalid_step", {"reason": "no size"})
			if _can_be(old["kind"], s["value"]):
				state = state.with({"sizes": state.sizes.map(func(z: Dictionary) -> Dictionary: return z.merged({"value": s["value"]}, true) if z["id"] == s["id"] else z)})
				_solve()
		"move":
			# What shares a coordinate with a point goes with it.
			for id in s["points"]:
				var to := {}
				for p in state.points:
					var at: PackedFloat64Array = state.place_of(p["id"]).duplicate()
					for k in 3:
						if p["id"] == id or state.fixed().shared(k, p["id"], id):
							at[k] = s["points"][id][k]
					to[p["id"]] = at
				state = state.moved(to)
			_solve()
		"set_bend":
			var most := Bends.largest_bend(state, s["point_id"])
			if s["radius"] != null and is_nan(most):
				return _refuse("invalid_step", {"reason": "bend_corner"})
			if s["radius"] != null and s["radius"] > most * (1.0 + 1e-9):
				return _refuse("invalid_step", {"reason": "bend_too_short"})
			_draw([s])
		"delete":
			var ends := {}
			for l in state.lines:
				if s["ids"].has(l["id"]):
					ends[l["a"]] = true
					ends[l["b"]] = true
			_draw([s])
			_draw([Steps.delete(ends.keys().filter(func(id: String) -> bool: return id != State.ORIGIN and not state.uses_point(id)))])
		"pull":
			_pull(s, ids)
		"mirror":
			_mirror(s, ids)
		"box":
			_box(s, ids)
		"split":
			_split(s, ids)
		_:
			_refuse("invalid_step", {"reason": "op %s" % s["op"]})


func _can_be(kind: String, value: float) -> bool:
	if value > 0.0 and not (kind == "slope" and value >= 90.0) and not (kind == "angle" and value >= 180.0):
		return true
	_refuse("invalid_step", {"reason": "out_of_range" if kind == "length" else "use_relation"})
	return false


func _add(s: Dictionary) -> void:
	var is_size: bool = s["op"] == "add_size"
	if is_size and not _can_be(s["kind"], s["value"]):
		return
	var before := _fixed()
	var had := state
	_draw([s])
	if not _refused.is_empty():
		return
	var rows := _size(s) if is_size else _relation(s)
	if not _refused.is_empty():
		return
	var solves: bool = is_size or not s["inferred"]
	for f in rows:
		var off: float = f["is"].call(state.places())
		if absf(off) > 0.02 and not solves:
			return _refuse("moves_something", {"what": s, "off": off})
	var after := _basis(rows, null, before)
	if after.size() == before.size():
		if is_size or not s["inferred"]:
			return _refuse("already_implied", {"measured": Words.measured(state, s)} if is_size else {})
		state = had
		dropped.append(s)
		return
	_basis_known = after
	_basis_of = state
	if solves:
		_solve()


# Each equation is a function of where the points are, with the points it is about: {is: Callable(places) -> float, of: [point ids]}.

func _three(of: Array, f: Callable) -> Array:
	return range(3).map(func(k: int) -> Dictionary: return {"of": of, "is": func(at: Dictionary) -> float: return f.call(at)[k]})


func _ends(line_id: String) -> Array:
	var l: Dictionary = state.line(line_id)
	return [l["a"], l["b"]]


func _known(ref: Variant) -> Array:
	if not _part.has(_key(ref)):
		_refuse("invalid_step", {"reason": "lost_reference", "ref": ref})
		return [G.v(0, 0, 0), G.v(0, 0, 1)]
	return _part[_key(ref)]


static func _way(at: Dictionary, ends: Array) -> PackedFloat64Array:
	return G.sub(at[ends[1]], at[ends[0]])


func _relation(r: Dictionary) -> Array:
	var p: Array = r["points"]
	var lines: Array = r["lines"].map(_ends)
	match r["kind"]:
		"same":
			return G.axes_in(r["axes"]).map(func(k: int) -> Dictionary: return {"of": p, "is": func(at: Dictionary) -> float: return at[p[0]][k] - at[p[1]][k]})
		"on_line":
			return _three(p + lines[0], func(at: Dictionary) -> PackedFloat64Array: return G.cross(G.sub(at[p[0]], at[lines[0][0]]), G.unit(_way(at, lines[0]))))
		"middle":
			var ends: Array = p.slice(1) if lines.is_empty() else lines[0]
			return _three([p[0]] + ends, func(at: Dictionary) -> PackedFloat64Array: return G.sub(at[p[0]], G.middle(at[ends[0]], at[ends[1]])))
		"parallel":
			return _three(lines[0] + lines[1], func(at: Dictionary) -> PackedFloat64Array: return G.mul(G.cross(G.unit(_way(at, lines[0])), G.unit(_way(at, lines[1]))), 1000.0))
		"square":
			return [{"of": lines[0] + lines[1], "is": func(at: Dictionary) -> float: return G.dot(G.unit(_way(at, lines[0])), G.unit(_way(at, lines[1]))) * 1000.0}]
		"mirror":
			var axis: int = G.axes_in(r["axes"])[0]
			return range(3).map(func(k: int) -> Dictionary: return {"of": p, "is": func(at: Dictionary) -> float: return at[p[0]][k] + at[p[1]][k] - 2.0 * at[p[2]][k] if k == axis else at[p[0]][k] - at[p[1]][k]})
		"in_plane":
			var plane := _known(r["part"]["plane"])
			return p.map(func(id: String) -> Dictionary: return {"of": [id], "is": func(at: Dictionary) -> float: return G.dot(G.sub(at[id], plane[0]), plane[1])})
		"beside":
			var plane := _known(r["part"]["plane"])
			return [{"of": lines[0], "is": func(at: Dictionary) -> float: return G.dot(_way(at, lines[0]), plane[1])}]
		"square_to":
			var plane := _known(r["part"]["plane"])
			return _three(lines[0], func(at: Dictionary) -> PackedFloat64Array: return G.mul(G.cross(G.unit(_way(at, lines[0])), plane[1]), 1000.0))
		"on_edge":
			var e := _known(r["part"]["edge"])
			return _three(p, func(at: Dictionary) -> PackedFloat64Array: return G.cross(G.sub(at[p[0]], e[0]), G.unit(G.sub(e[1], e[0]))))
		"follow":
			var place: Array = _known(r["part"].values()[0])
			return _three(p, func(at: Dictionary) -> PackedFloat64Array: return G.sub(at[p[0]], G.middle(place[0], place[-1])))
	_refuse("invalid_step", {"reason": "kind %s" % r["kind"]})
	return []


func _size(z: Dictionary) -> Array:
	var p: Array = z["points"]
	var ends: Array = [] if z["lines"].is_empty() else _ends(z["lines"][0])
	var value: float = z["value"]
	match z["kind"]:
		"length":
			return [{"of": ends, "is": func(at: Dictionary) -> float: return G.length(_way(at, ends)) - value}]
		"along":
			var k: int = G.AXIS_KEYS.find(z["axis"])
			var side := -1.0 if state.place_of(p[1])[k] < state.place_of(p[0])[k] else 1.0
			return [{"of": p, "is": func(at: Dictionary) -> float: return at[p[1]][k] - at[p[0]][k] - side * value}]
		"slope":
			var axes: Array = Words.SLOPE_AXES[z["plane"]]
			return [{"of": ends, "is": func(at: Dictionary) -> float:
				var d := _way(at, ends)
				return (atan2(absf(d[axes[1]]), absf(d[axes[0]])) - deg_to_rad(value)) * 1000.0}]
		"to_plane":
			var plane := _known(z["part"]["plane"])
			var side := signf(G.dot(G.sub(state.place_of(p[0]), plane[0]), plane[1]))
			return [{"of": p, "is": func(at: Dictionary) -> float: return G.dot(G.sub(at[p[0]], plane[0]), plane[1]) - side * value}]
	_refuse("invalid_step", {"reason": "kind %s" % z["kind"]})
	return []


func _all(of: State) -> Array:
	var out := []
	for r in of.relations:
		out.append_array(_relation(r))
	for z in of.sizes:
		out.append_array(_size(z))
	return out


func _basis(rows: Array, solution: Variant = null, known: Array = []) -> Array:
	## `known`, and with it the directions the equations fix, square to each other. `solution` ([] of coordinates) becomes the smallest change that makes all of them true, as far as they
	## are straight.
	var at := state.places().duplicate()
	var column := {}
	for i in state.points.size():
		column[state.points[i]["id"]] = 3 * i
	var wide := state.points.size() * 3
	var basis := []
	for one in known:
		var b: PackedFloat64Array = one
		b.resize(wide) # (there may be more points now, at the end)
		basis.append(b)
	var along := []
	for f in rows:
		var row := PackedFloat64Array()
		row.resize(wide)
		for id in f["of"]:
			if not column.has(id):
				continue
			var here: PackedFloat64Array = at[id]
			for k in 3:
				at[id] = G.with_axis(here, k, here[k] + 0.5)
				var more: float = f["is"].call(at)
				at[id] = G.with_axis(here, k, here[k] - 0.5)
				row[column[id] + k] = more - f["is"].call(at)
			at[id] = here
		var off: float = 0.0 if solution == null else -f["is"].call(at)
		var before := _norm(row)
		if before < 1e-9:
			continue
		for again in 2:
			for n in basis.size():
				var b: PackedFloat64Array = basis[n]
				var d := 0.0
				for i in wide:
					d += row[i] * b[i]
				if d == 0.0:
					continue
				for i in wide:
					row[i] -= d * b[i]
				if solution != null:
					off -= d * along[n]
		var after := _norm(row)
		if after < 1e-4 * before:
			continue
		for i in wide:
			row[i] /= after
		basis.append(row)
		along.append(off / after)
	if solution != null:
		solution.resize(wide)
		solution.fill(0.0)
		for n in basis.size():
			for i in wide:
				solution[i] += along[n] * basis[n][i]
	return basis


static func _norm(row: PackedFloat64Array) -> float:
	var sum := 0.0
	for v in row:
		sum += v * v
	return sqrt(sum)


func _solve() -> void:
	## The points moved by as little as it takes for all to hold.
	var rows := _all(state)
	var holds := func(within: float) -> bool: return rows.all(func(f: Dictionary) -> bool: return absf(f["is"].call(state.places())) < within)
	for again in 60:
		if holds.call(1e-7):
			break
		var by := []
		_basis(rows, by)
		var to := {}
		for i in state.points.size():
			var id: String = state.points[i]["id"]
			to[id] = G.add(state.place_of(id), G.v(by[3 * i], by[3 * i + 1], by[3 * i + 2]))
		state = state.moved(to)
	if not holds.call(1e-4):
		return _refuse("cannot_solve", {"blamed": state.sizes.map(func(z: Dictionary) -> String: return z["id"])})
	for l in state.lines:
		if G.same(state.place_of(l["a"]), state.place_of(l["b"])):
			return _refuse("collapses_line", {"line_id": l["id"]})


# Pull and Mirror. No line is laid over another.

func _point(at: PackedFloat64Array, ids: Array) -> String:
	var id := state.point_at(at)
	if id == "":
		id = _new_id(ids)
		_draw([Steps.add_point(id, at)])
	return id


func _is_there(from: PackedFloat64Array, to: PackedFloat64Array) -> bool:
	return state.lines.any(func(l: Dictionary) -> bool:
		var ends := state.ends_of(l)
		return not is_nan(G.place_on_piece(from, ends[0], ends[1])) and not is_nan(G.place_on_piece(to, ends[0], ends[1])))


func _copy(pieces: Array, ids: Array) -> void:
	for p in pieces:
		if _is_there(p[0], p[1]):
			continue
		var a := _point(p[0], ids)
		var b := _point(p[1], ids)
		_draw([Steps.add_line(_new_id(ids), a, b)])


func _pull(s: Dictionary, ids: Array) -> void:
	var by := G.axis_vector(G.AXIS_KEYS.find(s["axis"]), s["distance"])
	var meets := {}
	var pieces := []
	for id in s["line_ids"]:
		for end in _ends(id):
			meets[end] = meets.get(end, 0) + 1
	for n in range(1, int(s["copies"]) + 1):
		for id in s["line_ids"]:
			pieces.append(state.ends_of(state.line(id)).map(func(p: PackedFloat64Array) -> PackedFloat64Array: return G.along(p, by, n)))
		for end in meets:
			if s["join"] and meets[end] > 1:
				pieces.append([G.along(state.place_of(end), by, n - 1), G.along(state.place_of(end), by, n)])
	_copy(pieces, ids)


func _mirror(s: Dictionary, ids: Array) -> void:
	var k := G.AXIS_KEYS.find(s["axis"])
	var ends: Array = state.ends_of(state.line(s["line_id"])) if s.has("line_id") else [state.place_of(s["point_id"]), state.place_of(s["point_id"])]
	var about := G.middle(ends[0], ends[1])
	_copy(s["line_ids"].map(func(id: String) -> Array:
		return state.ends_of(state.line(id)).map(func(p: PackedFloat64Array) -> PackedFloat64Array: return G.with_axis(p, k, 2.0 * about[k] - p[k]))), ids)


func _box(s: Dictionary, ids: Array) -> void:
	## With the relations and the three sizes of the real one, but one relation for each axis.
	var reach := [s["width"], s["height"], s["depth"]]
	var from: PackedFloat64Array = state.place_of(s["at"])
	var corners := []
	for c in 8:
		corners.append(_point(G.v(from[0] + reach[0] * (c & 1), from[1] + reach[1] * (c >> 1 & 1), from[2] + reach[2] * (c >> 2 & 1)), ids))
	for c in 8:
		for k in 3:
			if c & (1 << k) or not s["feet"] and k != 1 and not c & 2:
				continue
			if not _is_there(state.place_of(corners[c]), state.place_of(corners[c | 1 << k])):
				_draw([Steps.add_line(_new_id(ids), corners[c], corners[c | 1 << k])])
	for c in range(1, 8):
		for k in 3:
			var source: String = corners[1 << k] if c & (1 << k) else s["at"]
			if source != corners[c]:
				_draw([Steps.add_relation(Steps.named(Steps.relation("same", [source, corners[c]], [], G.AXIS_KEYS[k]), _new_id(ids), {}))])
	for k in 3:
		_draw([Steps.add_size(Steps.named(Steps.size("along", absf(reach[k]), [s["at"], corners[1 << k]], [], G.AXIS_KEYS[k]), _new_id(ids), {}))])


func _split(s: Dictionary, ids: Array) -> void:
	var l: Dictionary = state.line(s["line_id"])
	var ends := state.ends_of(l)
	var parts := int(s["parts"])
	var row := [l["a"]]
	for n in range(1, parts):
		row.append(_point(G.along(ends[0], G.sub(ends[1], ends[0]), float(n) / parts), ids))
	row.append(l["b"])
	for n in range(1, parts):
		if parts == 2:
			_draw([Steps.add_relation(Steps.named(Steps.relation("middle", [row[n]], [l["id"]]), _new_id(ids), {}))])
		else:
			_draw([Steps.add_relation(Steps.named(Steps.relation("on_line", [row[n]], [l["id"]]), _new_id(ids), {})),
				Steps.add_relation(Steps.named(Steps.relation("middle", [row[n], row[n - 1], row[n + 1]]), _new_id(ids), {}))])
