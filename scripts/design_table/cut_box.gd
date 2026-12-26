extends RefCounted
## A box that things on the design table are cut off at: the one over the slab, or an open 2D sketch's window. Pure numbers, no scene. It may stand any way in the
## frame it is asked in: `seen_from` gives the same box for places in another frame, such as the part's own millimetres. Its own sizes are world metres.

const META := "cut_box" ## on the table's copy of the part while it is cut: the box, in the world (laser_pick.gd reads it)

var to_box: Transform3D ## from the frame it is asked in to the box's own: the middle at 0, the axes along its edges
var half: Vector3


static func make(frame: Transform3D, half_size: Vector3) -> RefCounted:
	## `frame`: the middle of the box and its axes (unit, square to each other).
	var b: RefCounted = new()
	b.to_box = frame.affine_inverse()
	b.half = half_size
	return b


static func on(part: Node3D) -> RefCounted:
	## The box that a part is cut off at now, for places in its own frame; null while it is whole.
	return part.get_meta(META).seen_from(part.global_transform) if part.has_meta(META) else null


func seen_from(frame: Transform3D) -> RefCounted:
	## The same box for places given in `frame`.
	var b: RefCounted = new()
	b.to_box = to_box * frame
	b.half = half
	return b


func grown(by: float) -> RefCounted:
	var b: RefCounted = new()
	b.to_box = to_box
	b.half = (half + Vector3.ONE * by).maxf(0.0)
	return b


func contains(p: Vector3) -> bool:
	var q := (to_box * p).abs()
	return q.x <= half.x and q.y <= half.y and q.z <= half.z


func middle() -> Vector3:
	return to_box.affine_inverse().origin


func nearest(p: Vector3) -> Vector3:
	## The place in the box that is nearest to `p`.
	var q := to_box * p
	return p if q.abs() == q.abs().min(half) else to_box.affine_inverse() * q.clamp(-half, half)


func span(from: Vector3, way: Vector3) -> Vector2:
	## The part of the ray `from + t * way` (t from 0 on) that is in the box, as its first and last t. When it misses the box the last is before the first.
	var o := to_box * from
	var d := to_box.basis * way
	var first := 0.0
	var last := INF
	for k in 3:
		if absf(d[k]) < 1e-12:
			if absf(o[k]) > half[k]:
				return Vector2(0.0, -1.0)
			continue
		var a := (-half[k] - o[k]) / d[k]
		var b := (half[k] - o[k]) / d[k]
		first = maxf(first, minf(a, b))
		last = minf(last, maxf(a, b))
	return Vector2(first, last)


func meets(a: Vector3, b: Vector3) -> bool:
	## Whether the piece from `a` to `b` is in the box somewhere.
	if contains(a) or contains(b):
		return true
	var t := span(a, b - a)
	return t.x <= t.y and t.x <= 1.0


func around() -> AABB:
	## A box along the axes of the frame it is asked in, round all of it.
	return to_box.affine_inverse() * AABB(-half, half * 2.0)
