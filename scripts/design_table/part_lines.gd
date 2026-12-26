extends RefCounted
## What of a part or a sketch is near a place, in a box or beside a ray: its edge lines, and its faces by a few rays through the engine's own tree of triangles.
## All in the part's millimetres. Lines come as pairs of ends (a point is a pair of twice the same) with a box round every few of them, so that a large part costs
## little.

const RUN := 32 ## pairs in one box
const LOOKS := 5 ## rays along each edge of a box that is searched for faces
const CutBox := preload("res://scripts/design_table/cut_box.gd")

var ends := PackedVector3Array()
var rays: TriangleMesh = null
var _boxes: Array[AABB] = []


static func of(pairs: PackedVector3Array, triangles: TriangleMesh = null) -> RefCounted:
	var l: RefCounted = new()
	l.ends = pairs
	l.rays = triangles
	for i in range(0, pairs.size() - 1, 2):
		var box := AABB(pairs[i], Vector3.ZERO).expand(pairs[i + 1])
		if i % (2 * RUN) == 0:
			l._boxes.append(box)
		else:
			l._boxes[-1] = l._boxes[-1].merge(box)
	return l


func is_empty() -> bool:
	return ends.is_empty() and rays == null


func _run(r: int) -> Array:
	return range(2 * RUN * r, mini(2 * RUN * (r + 1), ends.size() - 1), 2)


func shows_in(box: CutBox) -> bool:
	## Whether any of it is in the box. Lines are certain. A face without an edge in the box is found where it cuts one of a grid of rays through it.
	var around := box.around()
	for r in _boxes.size():
		if not _boxes[r].grow(0.001).intersects(around):
			continue
		for i in _run(r):
			if box.meets(ends[i], ends[i + 1]):
				return true
	return rays != null and _face_in(box)


func _face_in(box: CutBox) -> bool:
	var from_box := box.to_box.affine_inverse()
	for k in 3:
		var way := Vector3.ZERO
		way[k] = box.half[k]
		for i in LOOKS:
			for j in LOOKS:
				var at := Vector3.ZERO
				at[(k + 1) % 3] = box.half[(k + 1) % 3] * (2.0 * (i + 0.5) / LOOKS - 1.0)
				at[(k + 2) % 3] = box.half[(k + 2) % 3] * (2.0 * (j + 0.5) / LOOKS - 1.0)
				if not rays.intersect_segment(from_box * (at - way), from_box * (at + way)).is_empty():
					return true
	return false


func nearest(to: Vector3) -> Variant:
	## The place on it nearest to `to`, or null when there is nothing. On a face it is the nearest that a ray in one of 26 directions comes to.
	var best: Variant = null
	var gap := INF
	if rays != null:
		for x in [-1, 0, 1]:
			for y in [-1, 0, 1]:
				for z in [-1, 0, 1]:
					if x == 0 and y == 0 and z == 0:
						continue
					var hit := rays.intersect_ray(to, Vector3(x, y, z).normalized())
					if not hit.is_empty() and to.distance_to(hit["position"]) < gap:
						best = hit["position"]
						gap = to.distance_to(best)
	for r in _boxes.size():
		if to.distance_to(to.clamp(_boxes[r].position, _boxes[r].end)) >= gap:
			continue
		for i in _run(r):
			var at := Geometry3D.get_closest_point_to_segment(to, ends[i], ends[i + 1])
			if to.distance_to(at) < gap:
				best = at
				gap = to.distance_to(at)
	return best


func passes(a: Vector3, b: Vector3, within: float) -> bool:
	## Whether the piece from `a` to `b` goes through a face, or within `within` of a line.
	if rays != null and not rays.intersect_segment(a, b).is_empty():
		return true
	for r in _boxes.size():
		if not _boxes[r].grow(within).intersects_segment(a, b):
			continue
		for i in _run(r):
			var pair := Geometry3D.get_closest_points_between_segments(a, b, ends[i], ends[i + 1])
			if pair[0].distance_to(pair[1]) <= within:
				return true
	return false
