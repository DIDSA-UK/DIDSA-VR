extends RefCounted
## 3D sketch: a plane the user picked to draw on. `across` and `up` are the two directions typed numbers go in.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")

var name := "" ## for the user: "XY", "YZ", "XZ" or what a picked one was called
var normal: PackedFloat64Array
var across: PackedFloat64Array
var up: PackedFloat64Array
var at: Variant = null ## a place on it (PackedFloat64Array). null for XY, YZ and XZ, which go through whatever point is being drawn from
var ref: Variant = null ## what of the part it is, a PlaneRef as the server takes it: {"face_ref": {...}}, {"plane_feature_id": id} or {"fixed_plane": "XY"}
var axis := -1 ## the axis it is square to, or -1 for a sloping one

static var _main: Array = []


static func _make(called: String, n: PackedFloat64Array, a: PackedFloat64Array, u: PackedFloat64Array, place: Variant = null, plane_ref: Variant = null) -> RefCounted:
	var p: RefCounted = new()
	p.name = called
	p.normal = n
	p.across = a
	p.up = u
	p.at = place
	p.ref = plane_ref
	p.axis = G.axis_of(n, 1e-6)
	return p


static func main() -> Array:
	## XY, YZ, XZ: always the same three objects, in the order `Drawing.next_plane` steps through them.
	if _main.is_empty():
		_main = [
			_make("XY", G.v(0, 0, 1), G.v(1, 0, 0), G.v(0, 1, 0)),
			_make("YZ", G.v(1, 0, 0), G.v(0, 0, 1), G.v(0, 1, 0)),
			_make("XZ", G.v(0, 1, 0), G.v(1, 0, 0), G.v(0, 0, 1)),
		]
	return _main


static func named(called: String) -> RefCounted:
	## "XY", "YZ" or "XZ"; else null.
	for p in main():
		if p.name == called:
			return p
	return null


static func picked(place: Variant, facing: Variant, plane_ref: Dictionary, called := "picked") -> RefCounted:
	## A plane or flat face of the part. "Across" is level in it and "up" is the way up it; one that faces as XY, YZ or XZ does has their directions.
	var n := G.unit(G.from(facing))
	var k := G.axis_of(n, 1e-6)
	if k >= 0:
		for p in main():
			if p.axis == k:
				return _make(called, p.normal, p.across, p.up, G.from(place), plane_ref)
	var a := G.unit(G.cross(G.v(0, 1, 0), n))
	if a[0] < -1e-9 or absf(a[0]) <= 1e-9 and a[2] < 0.0:
		a = G.mul(a, -1.0)
	var u := G.unit(G.cross(n, a))
	if u[1] < 0.0:
		u = G.mul(u, -1.0)
	return _make(called, n, a, u, G.from(place), plane_ref)


func height_of(p: PackedFloat64Array, through: PackedFloat64Array) -> float:
	return (p[0] - through[0]) * normal[0] + (p[1] - through[1]) * normal[1] + (p[2] - through[2]) * normal[2]


func holds(p: PackedFloat64Array, through: PackedFloat64Array) -> bool:
	return absf(height_of(p, through)) <= G.SAME_PLACE


func place(through: PackedFloat64Array, a: float, u: float) -> PackedFloat64Array:
	## `a` across and `u` up from `through`.
	return G.along(G.along(through, across, a), up, u)


func edge_on_words() -> String:
	return "The %s plane is edge on. Turn the view, or pick another plane." % name
