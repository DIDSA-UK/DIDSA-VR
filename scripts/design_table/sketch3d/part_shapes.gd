extends RefCounted
## What a 3D sketch can follow of the bodies on the table: their corners, straight edges, the centres of round edges and the flat faces, from the topology that came
## with their mesh (mesh_identity.gd: its numbers are the server's own). As DIDSA-CAD's client/lib/sketch3d/part_shapes.dart. Read once for a mesh; `near` then
## gives the drawing rules the few things that are near the hand and can be seen from it.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const RUN := 32 ## things that follow each other lie near each other: a box round every few of them saves most of the work
const MOST := 40 ## more than this near one place can not be told apart by a user anyway
const ENOUGH := 12
const EXACT := 2e-5 ## mm: the topology is rounded to 5 decimals
const SINGLE := 1.2e-7 ## and kept in single precision

var points: Array = [] ## as in Targets.Part
var edges: Array = []
var faces: Array = [] ## and with {borders: pairs of ends to draw it with, corners: places to measure from}
var _point_boxes: Array[AABB] = []
var _edge_boxes: Array[AABB] = []
var _face_boxes: Array[AABB] = []
var _face_run_boxes: Array[AABB] = []
var _rays: TriangleMesh = null
var _face_of := PackedInt32Array() ## for each triangle its place in `faces`, or -1 for a round one
var _far := 0.0


static func of(mesh: Mesh, face_ids: Array, body_ids: Array, topology: Dictionary) -> RefCounted:
	return read(PackedVector3Array() if mesh == null else mesh.get_faces(), face_ids, body_ids, topology)


static func read(triangles: PackedVector3Array, face_ids: Array, body_ids: Array, topology: Dictionary) -> RefCounted:
	## The same from the mesh's `get_faces`. May run on another thread.
	var s: RefCounted = new()
	s._read(triangles, face_ids, body_ids, topology)
	return s


func is_empty() -> bool:
	return points.is_empty() and _rays == null


# Reading.

func _read(triangles: PackedVector3Array, face_ids: Array, body_ids: Array, topology: Dictionary) -> void:
	var count := mini(mini(face_ids.size(), body_ids.size()), triangles.size() / 3)
	if topology.is_empty():
		return
	var box := AABB()
	var meshed := {} # the bodies that have triangles
	var last := ""
	# The largest triangle of a flat face says best which way it faces.
	var largest := {} # body id -> [for each face its largest triangle, or -1]
	var size_of := {}
	for body_id in topology:
		var kinds: Array = topology[body_id].get("face_kinds", [])
		largest[body_id] = kinds.map(func(_kind: Variant) -> int: return -1)
		size_of[body_id] = kinds.map(func(kind: Variant) -> float: return 0.0 if str(kind) == "plane" else INF)
	_face_of.resize(count)
	_face_of.fill(-1)
	for t in count:
		if body_ids[t] != last:
			last = body_ids[t]
			meshed[last] = true
		var a := triangles[3 * t]
		var b := triangles[3 * t + 1]
		var c := triangles[3 * t + 2]
		box = box.expand(a).expand(b).expand(c)
		var sizes: Variant = size_of.get(body_ids[t])
		var f: int = face_ids[t]
		if sizes == null or f < 0 or f >= sizes.size() or sizes[f] == INF:
			continue
		var twice := (b - a).cross(c - a).length_squared()
		if twice > sizes[f]:
			sizes[f] = twice
			largest[body_ids[t]][f] = t
	_far = maxf(box.position.abs()[box.position.abs().max_axis_index()], box.end.abs()[box.end.abs().max_axis_index()])
	var place_of := {} # body id -> [face -> its place in `faces`]
	for body_id in topology:
		place_of[body_id] = _read_body(str(body_id), topology[body_id], triangles, largest[body_id], size_of[body_id], meshed.has(body_id))
	for t in count:
		var places: Variant = place_of.get(body_ids[t])
		if places != null and face_ids[t] >= 0 and face_ids[t] < places.size():
			_face_of[t] = places[face_ids[t]]
			if _face_of[t] >= 0:
				var at := _face_of[t]
				_face_boxes[at] = _face_boxes[at].expand(triangles[3 * t]).expand(triangles[3 * t + 1]).expand(triangles[3 * t + 2])
	if count > 0:
		_rays = TriangleMesh.new()
		_rays.create_from_faces(triangles.slice(0, 3 * count))
	_point_boxes = _runs(points.map(func(p: Dictionary) -> AABB: return AABB(G.vec(p["at"]), Vector3.ZERO)))
	_edge_boxes = _runs(edges.map(func(e: Dictionary) -> AABB: return AABB(G.vec(e["a"]), Vector3.ZERO).expand(G.vec(e["b"]))))
	_face_run_boxes = _runs(_face_boxes)


static func _runs(boxes: Array) -> Array[AABB]:
	var out: Array[AABB] = []
	for i in boxes.size():
		if i % RUN == 0:
			out.append(boxes[i])
		else:
			out[-1] = out[-1].merge(boxes[i])
	return out


func _read_body(body_id: String, body: Dictionary, triangles: PackedVector3Array, largest: Array, sizes: Array, is_meshed: bool) -> Array:
	## Fills in one body and gives for each of its faces the place in `faces`, or -1.
	var ref := func(type: String, index: int) -> Dictionary: return {"body_id": body_id, "shape_type": type, "index": index}
	var vertices: Dictionary = body.get("vertices", {})
	for i in vertices:
		points.append({"at": G.from(vertices[i]), "ref": ref.call("vertex", i), "kind": "corner"})
	# The edges of an imported mesh are only drawn: the server has no such edges.
	var real := {}
	var face_edges: Array = body.get("face_edges", [])
	for ids in face_edges:
		for id in ids:
			real[id] = true
	var lines: Dictionary = body.get("edges", {})
	var kinds: Dictionary = body.get("edge_kinds", {})
	var centres := {}
	for id in lines:
		var line: PackedVector3Array = lines[id]
		if line.size() < 2 or is_meshed and not real.has(id):
			continue
		if kinds.get(id) == "line":
			var a := G.from(line[0])
			var b := G.from(line[-1])
			if G.same(a, b):
				continue
			edges.append({"a": a, "b": b, "ref": ref.call("edge", id)})
			points.append({"at": G.middle(a, b), "ref": ref.call("edge", id), "kind": "middle"})
		elif kinds.get(id) == "circle":
			var centre: Variant = centre_of(line, EXACT + SINGLE * _far)
			if centre != null:
				centres[id] = centre
				points.append({"at": centre, "ref": ref.call("edge", id), "kind": "centre"})
	var places := []
	for f in largest.size():
		if largest[f] < 0:
			places.append(-1)
			continue
		var t: int = 3 * largest[f]
		var at := G.from(triangles[t])
		var normal := G.unit(G.cross(G.sub(G.from(triangles[t + 2]), at), G.sub(G.from(triangles[t + 1]), at))) # (out of the body: Godot turns the triangles the other way round)
		# In single precision a face square to an axis is a hair off it.
		var k := G.axis_of(normal, maxf(1e-6, 8.0 * (EXACT + SINGLE * _far) / sqrt(sqrt(sizes[f]))))
		if k >= 0:
			normal = G.axis_vector(k, signf(normal[k]))
		var corners := []
		var borders := PackedVector3Array()
		for id in face_edges[f] if f < face_edges.size() else PackedInt32Array():
			var line: PackedVector3Array = lines.get(id, PackedVector3Array())
			borders.append_array(line)
			if kinds.get(id) == "line" and line.size() > 1:
				corners.append_array([G.from(line[0]), G.from(line[-1])])
			elif centres.has(id):
				corners.append(centres[id])
		places.append(faces.size())
		faces.append({"at": at, "normal": normal, "ref": ref.call("face", f), "outline": [], "covers": _covers.bind(faces.size()), "borders": borders, "corners": corners})
		_face_boxes.append(AABB(triangles[t], Vector3.ZERO))
	return places


static func centre_of(line: PackedVector3Array, off: float) -> Variant:
	## The centre of the circle that a round edge (pairs of ends) is on, or null when its points say it no better than SAME_PLACE. `off`: how far a point may be from
	## where it really is.
	var way := [line[0]]
	for i in range(1, line.size(), 2):
		way.append(line[i])
	var last := way.size() - 1
	if last < 2:
		return null
	var closed: bool = way[0].distance_to(way[last]) <= G.SAME_PLACE
	var a := G.from(way[0])
	var b := G.sub(G.from(way[last / 3 if closed else last / 2]), a)
	var c := G.sub(G.from(way[2 * last / 3 if closed else last]), a)
	var n := G.cross(b, c)
	var n2 := G.dot(n, n)
	if n2 <= 1e-12 * G.dot(b, b) * G.dot(c, c):
		return null
	var to := G.mul(G.add(G.mul(G.cross(n, b), G.dot(c, c)), G.mul(G.cross(c, n), G.dot(b, b))), 1.0 / (2.0 * n2))
	var r := G.length(to)
	# How high the three stand on each other: the lower, the more a small fault in one of them moves the centre.
	var height := sqrt(n2) / maxf(maxf(G.length(b), G.length(c)), G.dist(b, c))
	return G.add(a, to) if 4.0 * off * r / height < G.SAME_PLACE else null


# Rays.

func hit(aim: Aim) -> Dictionary:
	## Where the ray of `aim` comes to the part first: {at, face (null when it is round there)}. {} when it does not.
	if _rays == null or aim.is_tip:
		return {}
	var found := {}
	if aim.cut == null:
		found = _rays.intersect_ray(G.vec(aim.origin), G.vec(aim.direction))
	else: # only what is not cut off
		var t: Vector2 = aim.cut.span(G.vec(aim.origin), G.vec(aim.direction))
		if t.x < t.y:
			found = _rays.intersect_segment(G.vec(G.along(aim.origin, aim.direction, t.x)), G.vec(G.along(aim.origin, aim.direction, t.y)))
	if found.is_empty():
		return {}
	var f := _face_of[found["face_index"]]
	return {"at": G.along(aim.origin, aim.direction, G.dot(G.sub(G.from(found["position"]), aim.origin), aim.direction)), "face": null if f < 0 else faces[f]}


func _is_seen(aim: Aim, p: PackedFloat64Array) -> bool:
	## Whether no body is between the hand and `p`. A tip is where it is.
	if aim.is_tip or _rays == null:
		return true
	var way := G.sub(p, aim.origin)
	var l := G.length(way)
	# What it lies on does not hide it.
	var near := l - 2.0 * G.SAME_PLACE - 4e-6 * (l + _far)
	var first := 0.0 if aim.cut == null else l * aim.cut.span(G.vec(aim.origin), G.vec(way)).x # (nor does what is cut off)
	return near <= first or _rays.intersect_segment(G.vec(G.along(aim.origin, way, first / l)), G.vec(G.along(aim.origin, way, near / l))).is_empty()


func _covers(p: PackedFloat64Array, i: int) -> bool:
	## Whether `p`, which is on the plane of face `i`, is on the face itself: holes and round borders count.
	var off := G.SAME_PLACE + 4e-6 * _far
	if not _face_boxes[i].grow(off).has_point(G.vec(p)):
		return false
	var normal: PackedFloat64Array = faces[i]["normal"]
	var axes := G.square_to(normal)
	# Also a hair beside it: right on an edge a ray may go past.
	for by in [[0, 0], [1, 0], [-1, 0], [0, 1], [0, -1]]:
		var q := G.along(G.along(p, axes[0], by[0] * off), axes[1], by[1] * off)
		for way in [1.0, -1.0]:
			var found := _rays.intersect_segment(G.vec(G.along(q, normal, 4.0 * way * off)), G.vec(G.along(q, normal, -4.0 * way * off)))
			if not found.is_empty() and _face_of[found["face_index"]] == i:
				return true
	return false


# What is near.

func _runs_near(boxes: Array[AABB], aim: Aim, share: float) -> Array:
	## The runs that `aim` may come within `share` of a reach of.
	var out := []
	var o := G.vec(aim.origin)
	var d := G.vec(aim.direction)
	for r in boxes.size():
		var box := boxes[r]
		var by := share * (aim.at0 + aim.per_mm * maxf(0.0, (box.get_center() - o).dot(d) + box.size.length())) * 1.01 + 0.01
		box = box.grow(by)
		if box.has_point(o) or not aim.is_tip and box.intersects_ray(o, d) != null:
			out.append(r)
	return out


func _points_near(aim: Aim, within: float) -> Array:
	var found := []
	for r in _runs_near(_point_boxes, aim, within):
		for i in range(r * RUN, mini((r + 1) * RUN, points.size())):
			var at: PackedFloat64Array = points[i]["at"]
			if aim.may_catch(G.vec(at), within) and _in_front(aim, at):
				var gap := aim.gap(at)
				if gap < within and aim.sees(at):
					found.append([gap, points[i], at])
	return _seen_of(aim, found)


func _edges_near(aim: Aim, within: float) -> Array:
	var found := []
	for r in _runs_near(_edge_boxes, aim, within):
		for i in range(r * RUN, mini((r + 1) * RUN, edges.size())):
			var e: Dictionary = edges[i]
			if not aim.may_catch_piece(G.vec(e["a"]), G.vec(e["b"]), within):
				continue
			var at := place_on(e, aim)
			var gap := aim.gap(at)
			if gap < within and _in_front(aim, at) and aim.sees(at):
				found.append([gap, e, at])
	return _seen_of(aim, found)


static func _in_front(aim: Aim, p: PackedFloat64Array) -> bool:
	return aim.is_tip or G.dot(G.sub(p, aim.origin), aim.direction) > 0.0


func _seen_of(aim: Aim, found: Array) -> Array:
	## The nearest of `found` ([gap, thing, place]) that can be seen. Of two right behind each other the rules take the first, so the one in front comes first.
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var seen := []
	for one in found.slice(0, MOST):
		if _is_seen(aim, one[2]):
			seen.append([G.dot(one[2], aim.direction), one[1]])
			if seen.size() == ENOUGH:
				break
	seen.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	return seen.map(func(one: Array) -> Dictionary: return one[1])


static func place_on(e: Dictionary, aim: Aim) -> PackedFloat64Array:
	## The place on an edge that is nearest to where `aim` goes.
	var way := G.sub(e["b"], e["a"])
	var l := G.length(way)
	return G.along(e["a"], way, clampf(aim.along(e["a"], G.mul(way, 1.0 / l)) / l, 0.0, 1.0))


func _boxes_with(boxes: Array[AABB], count: int, of_one: Callable, at: Vector3, within: float) -> Array:
	## The things whose own box is within `within` of a place.
	var out := []
	for r in boxes.size():
		if boxes[r].grow(within).has_point(at):
			for i in range(r * RUN, mini((r + 1) * RUN, count)):
				if (of_one.call(i) as AABB).grow(within).has_point(at):
					out.append(i)
	return out


func _face_box(i: int) -> AABB:
	return _face_boxes[i]


func _edge_box(i: int) -> AABB:
	return AABB(G.vec(edges[i]["a"]), Vector3.ZERO).expand(G.vec(edges[i]["b"]))


func near(aim: Aim, from: Variant = null, to: Variant = null) -> Targets.Part:
	## What the drawing rules may catch for `aim`: what is within reach of it, and what is near `to`, where the piece from `from` will end without the part: that can
	## be some way from the hand. Only what can be seen from the hand.
	var out := Targets.Part.new()
	if is_empty():
		return out
	out.points = _points_near(aim, 1.0)
	out.edges = _edges_near(aim, 1.0)
	if aim.is_tip:
		for i in _boxes_with(_face_run_boxes, faces.size(), _face_box, G.vec(aim.origin), aim.at0 * Aim.FACE + 0.01):
			out.faces.append(faces[i])
	else:
		var first := hit(aim)
		if first.get("face") != null:
			out.faces.append(first["face"])
	if from == null or to == null or G.same(from, to):
		return out
	var within := 2.0 * aim.reach_at(to)
	var unit := G.unit(G.sub(to, from))
	var beside := []
	for i in _boxes_with(_edge_boxes, edges.size(), _edge_box, G.vec(to), within + 0.01):
		var e: Dictionary = edges[i]
		var way := G.sub(e["b"], e["a"])
		var at := G.along(e["a"], way, clampf(G.dot(G.sub(to, e["a"]), way) / G.dot(way, way), 0.0, 1.0))
		if G.dist(at, to) <= within and aim.sees(at) and not _has(out.edges, e):
			beside.append([G.dist(at, to), e, at])
	out.edges.append_array(_seen_of(aim, beside))
	for i in _boxes_with(_face_run_boxes, faces.size(), _face_box, G.vec(to), within + 0.01):
		var f: Dictionary = faces[i]
		var towards := G.dot(unit, f["normal"])
		if absf(towards) < 1e-6 or _has(out.faces, f):
			continue
		var at := G.along(from, unit, G.dot(G.sub(f["at"], from), f["normal"]) / towards)
		if G.dist(at, to) <= within and aim.sees(at) and _covers(at, i) and _is_seen(aim, at):
			out.faces.append(f)
	return out


static func _has(all: Array, one: Dictionary) -> bool:
	return all.any(func(other: Dictionary) -> bool: return is_same(other, one))


func at(aim: Aim) -> Targets.Caught:
	## What of the part the hand is on: a corner, middle or centre, then a straight edge, then a flat face. Null for nothing, and for a round face.
	if is_empty():
		return null
	var best: Variant = null
	for p in _points_near(aim, Aim.MIDDLE):
		if best == null or aim.gap(p["at"]) < aim.gap(best["at"]) - 1e-6:
			best = p
	if best != null:
		return Targets.Caught.of(best["at"], "part_point", best)
	for e in _edges_near(aim, Aim.LINE):
		if best == null or aim.gap(place_on(e, aim)) < aim.gap(place_on(best, aim)) - 1e-6:
			best = e
	if best != null:
		return Targets.Caught.of(place_on(best, aim), "piece", Targets.Piece.new(best["a"], best["b"], null, best))
	return Targets.new(Targets.State.new(), near(aim), aim).face()


static func corner_near(face: Dictionary, p: PackedFloat64Array) -> PackedFloat64Array:
	## Where the numbers on a picked face go from: its corner nearest to `p`.
	var best := p
	var gap := INF
	for c in face["corners"]:
		if G.dist(c, p) < gap:
			gap = G.dist(c, p)
			best = c
	return best
