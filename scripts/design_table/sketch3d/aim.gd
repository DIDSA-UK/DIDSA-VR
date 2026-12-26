extends RefCounted
## 3D sketch: where the user points, all the drawing rules know of a hand. As DIDSA-CAD's client/lib/sketch3d/aim.dart, which has only the ray, plus the tip.
##
## * `ray`: the laser, seen from the hand. How near is near enough grows with depth, and only what is seen across the ray counts.
## * `tip`: the tip of a controller that is within the part. The same order of things holds, with the distance in space in place of the distance across the ray:
##   no direction points at the user, no plane is edge on, and a plane or a face is where the tip is square to it.
##
## Everything is in the sketch's own mm, so the caller scales the hand by how large the part is shown.

const CutBox := preload("res://scripts/design_table/cut_box.gd")
const G := preload("res://scripts/design_table/sketch3d/geometry.gd")

## How near is near enough, as shares of a reach (16 pixels in the app).
const POINT := 1.0
const MIDDLE := 14.0 / 16.0
const LINE := 11.0 / 16.0
const MEETS := 14.0 / 16.0 ## a point off the plane or the locked axis, and where a line meets the axis or passes through the plane
const LEVEL_ON_AXIS := 11.0 / 16.0
const LEVEL_ON_PLANE := 9.0 / 16.0
const STILL := 9.0 / 16.0 ## nearer than this to the end of the line the user has not pointed anywhere: a trigger finishes
const STEP := 6.0 / 16.0 ## a length by eye is rounded to the first 1, 2 or 5 that is at least this long
const STEP_ON_LINE := 5.0 / 16.0
const TURNS := 14.0 / 16.0 ## moving this far while digits are typed takes a new direction
const FACE := 1.0 ## a tip this near a flat face is on it (a ray goes on until it hits one)

var is_tip := false
var origin: PackedFloat64Array ## of the ray, or where the tip is. A ray's must be in front of everything that can be caught
var direction: PackedFloat64Array ## of the ray; for a tip the way the user looks: which plane faces them, and what is in front
var right: PackedFloat64Array ## the user's right and up, made square to `direction`
var up: PackedFloat64Array
var at0 := 1.0 ## the reach at the origin, in mm, and how much it grows for each mm of depth
var per_mm := 0.0
var cut: CutBox = null ## what is outside it is cut off, and can not be caught (VR only: the app shows everything). In the sketch's mm; null for no box

var _o: Vector3
var _d: Vector3
var _far := 0.0


static func ray(from: Variant, towards: Variant, to_right: Variant, to_up: Variant, reach_at_0: float, reach_per_mm := 0.0) -> RefCounted:
	return _make(false, from, towards, to_right, to_up, reach_at_0, reach_per_mm)


static func tip(at: Variant, reach: float, looking: Variant, to_right: Variant, to_up: Variant) -> RefCounted:
	return _make(true, at, looking, to_right, to_up, reach, 0.0)


static func _make(tipped: bool, from: Variant, towards: Variant, to_right: Variant, to_up: Variant, reach_at_0: float, reach_per_mm: float) -> RefCounted:
	var a: RefCounted = new()
	a.is_tip = tipped
	a.origin = G.from(from)
	var d := G.unit(G.from(towards))
	a.direction = d
	var r := G.from(to_right)
	r = G.unit(G.along(r, d, -G.dot(d, r)))
	a.right = r
	var u := G.from(to_up)
	a.up = G.unit(G.along(G.along(u, d, -G.dot(d, u)), r, -G.dot(r, u)))
	a.at0 = maxf(reach_at_0, 1e-6)
	a.per_mm = reach_per_mm
	a._o = G.vec(a.origin)
	a._d = G.vec(d)
	a._far = G.length(a.origin)
	return a


func moved_by(by: PackedFloat64Array) -> RefCounted:
	## The same aim from somewhere else.
	var a := _make(is_tip, G.add(origin, by), direction, right, up, at0, per_mm)
	a.cut = cut
	return a


func sees(p: PackedFloat64Array) -> bool:
	return cut == null or cut.contains(G.vec(p))


func depth_of(p: PackedFloat64Array) -> float:
	return 0.0 if is_tip else maxf(0.0, G.dot(G.sub(p, origin), direction))


func reach_at(p: PackedFloat64Array) -> float:
	return at0 if is_tip else at0 + per_mm * depth_of(p)


func from_point(p: PackedFloat64Array) -> PackedFloat64Array:
	## From `p` to the ray, square to the ray, or to the tip. In mm.
	return G.sub(origin, p) if is_tip else G.sub(G.along(origin, direction, depth_of(p)), p)


func gap(p: PackedFloat64Array) -> float:
	## How far the aim passes from `p`, in reaches.
	return G.length(from_point(p)) / reach_at(p)


func seen_from(p: PackedFloat64Array) -> PackedFloat64Array:
	## Where the aim is as seen from `p`, in reaches: to the right and up, and for a tip also away.
	var d := from_point(p)
	var r := reach_at(p)
	return PackedFloat64Array([G.dot(d, right) / r, G.dot(d, up) / r, G.dot(d, direction) / r if is_tip else 0.0])


func seen(way: PackedFloat64Array) -> PackedFloat64Array:
	## `way` without what points along the ray: its length is how much of it can be seen.
	return way if is_tip else G.along(way, direction, -G.dot(direction, way))


func along(from: PackedFloat64Array, unit: PackedFloat64Array) -> float:
	## How far along `unit` from `from` the aim comes nearest.
	if is_tip:
		return G.dot(G.sub(origin, from), unit)
	var s := seen(unit)
	var l2 := G.dot(s, s)
	if l2 < 1e-12:
		return 0.0
	var away := G.sub(origin, from)
	var q := G.dot(away, s) / l2
	return q if G.dot(G.sub(G.along(from, unit, q), origin), direction) >= 0.0 else G.dot(away, unit)


func on_plane(at: PackedFloat64Array, normal: PackedFloat64Array) -> Variant:
	## Where the aim is on the plane through `at`; null when a ray goes away from it.
	var off := G.dot(G.sub(at, origin), normal)
	if is_tip:
		return G.along(origin, normal, off)
	var towards := G.dot(direction, normal)
	if towards == 0.0 or off / towards < 0.0:
		return null
	return G.along(origin, direction, off / towards)


func is_edge_on(normal: PackedFloat64Array) -> bool:
	## Whether a plane is too nearly edge on to draw on.
	return not is_tip and absf(G.dot(normal, direction)) < 0.15


# A quick look in single precision, so that a large sketch does not cost a frame. These say yes to more than they should and never no to something in reach.

func may_catch(p: Vector3, share: float) -> bool:
	var q := p - _o
	var depth := 0.0 if is_tip else maxf(0.0, q.dot(_d))
	return (q - _d * depth).length() <= share * (at0 + per_mm * depth) * 1.01 + 0.01 + 4e-6 * (_far + p.length())


func may_catch_piece(a: Vector3, b: Vector3, share: float) -> bool:
	var way := b - a
	var s := way if is_tip else way - _d * _d.dot(way)
	var l2 := s.length_squared()
	if l2 <= 1e-4 * way.length_squared():
		return true
	var q := a + way * clampf((_o - a).dot(s) / l2, 0.0, 1.0)
	if not is_tip and (q - _o).dot(_d) < 0.0:
		return true
	return may_catch(q, share)
