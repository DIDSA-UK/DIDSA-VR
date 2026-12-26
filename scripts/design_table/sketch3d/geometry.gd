extends RefCounted
## 3D sketch: numbers, axes and directions, as DIDSA-CAD's client/lib/sketch3d/geometry.dart. No scene, nothing remembered.
##
## A place or a direction is a PackedFloat64Array [x, y, z] in the part's own mm, not a Vector3: Vector3 is single precision here, which 20 m from the origin
## is only good to 0.002 mm, and the rules compare to 0.01 mm. `from` takes a Vector3 too; `vec` gives one for drawing. A PackedFloat64Array is a value:
## what is handed out is never changed in place.

const AXIS_NAMES := ["X", "Y", "Z"] ## the app is Y up; X is axis 0
const AXIS_KEYS := ["x", "y", "z"] ## as the server writes them
const PLANE_NAMES := ["right", "top", "front"] ## the plane square to each axis, as a `slope` names it
const PLANE_WORDS := ["YZ", "XZ", "XY"] ## the same for the user
const SAME_PLACE := 0.01 ## two places closer than this (mm) are one place


static func v(x: float, y: float, z: float) -> PackedFloat64Array:
	return PackedFloat64Array([x, y, z])


static func from(place: Variant) -> PackedFloat64Array:
	## A Vector3, or three numbers.
	if place is PackedFloat64Array:
		return place
	return PackedFloat64Array([place[0], place[1], place[2]])


static func vec(p: PackedFloat64Array) -> Vector3:
	return Vector3(p[0], p[1], p[2])


static func add(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([a[0] + b[0], a[1] + b[1], a[2] + b[2]])


static func sub(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([a[0] - b[0], a[1] - b[1], a[2] - b[2]])


static func mul(a: PackedFloat64Array, by: float) -> PackedFloat64Array:
	return PackedFloat64Array([a[0] * by, a[1] * by, a[2] * by])


static func along(a: PackedFloat64Array, unit: PackedFloat64Array, by: float) -> PackedFloat64Array:
	## `a`, `by` further along `unit`.
	return PackedFloat64Array([a[0] + unit[0] * by, a[1] + unit[1] * by, a[2] + unit[2] * by])


static func middle(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([(a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5, (a[2] + b[2]) * 0.5])


static func dot(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


static func cross(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]])


static func length(a: PackedFloat64Array) -> float:
	return sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2])


static func dist(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	var x := a[0] - b[0]
	var y := a[1] - b[1]
	var z := a[2] - b[2]
	return sqrt(x * x + y * y + z * z)


static func same(a: PackedFloat64Array, b: PackedFloat64Array) -> bool:
	return dist(a, b) <= SAME_PLACE


static func unit(a: PackedFloat64Array) -> PackedFloat64Array:
	var l := length(a)
	return a if l == 0.0 else mul(a, 1.0 / l)


static func with_axis(a: PackedFloat64Array, axis: int, value: float) -> PackedFloat64Array:
	var out := a.duplicate()
	out[axis] = value
	return out


static func axis_vector(axis: int, sign := 1.0) -> PackedFloat64Array:
	var out := PackedFloat64Array([0.0, 0.0, 0.0])
	out[axis] = sign
	return out


static func axis_of(a: PackedFloat64Array, tolerance := SAME_PLACE) -> int:
	## The axis `a` runs along, or -1.
	var axis := -1
	for k in 3:
		if absf(a[k]) <= tolerance:
			continue
		if axis >= 0:
			return -1
		axis = k
	return axis


static func nice_step(step: float) -> float:
	## `step` rounded up to 1, 2 or 5 times a power of ten.
	if not step > 0.0 or not is_finite(step):
		return 1.0
	var e := pow(10.0, floorf(log(step) / log(10.0)))
	var f := step / e
	var over := 1.0 + 1e-9
	return (1.0 if f <= over else (2.0 if f <= 2.0 * over else (5.0 if f <= 5.0 * over else 10.0))) * e


static func tidy(value: float) -> float:
	## Without the last-digit noise of multiplying: six decimals.
	return roundf(value * 1e6) / 1e6


static func round_to(value: float, step: float) -> float:
	return tidy(roundf(value / step) * step)


static func plain_number(value: float, digits := 1) -> String:
	## 1200 as "1200", 0.5 as "0.5": at most `digits` decimals and no trailing noughts.
	var halves := absf(value) * float(1 << (digits + 1))
	if halves == floorf(halves) and fmod(halves, 2.0) == 1.0:
		value += signf(value) * maxf(1e-9, absf(value) * 1e-12) # (exactly half way: up, as the app does, where "%f" goes to the even one)
	var s := ("%." + str(digits) + "f") % value
	if s.contains("."):
		s = s.rstrip("0").rstrip(".")
	return "0" if s == "-0" else s


static func acute(degrees: float) -> float:
	## The same slope as 0 to 90 degrees.
	var d := fmod(absf(degrees), 180.0)
	return 180.0 - d if d > 90.0 else d


static func place_on_piece(p: PackedFloat64Array, a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	## Where `p` is along a to b (0 to 1) when it lies on that piece, else NAN.
	var d := sub(b, a)
	var l := length(d)
	if l <= SAME_PLACE:
		return NAN
	var t := dot(sub(p, a), d) / (l * l)
	if t * l < -SAME_PLACE or (t - 1.0) * l > SAME_PLACE:
		return NAN
	return t if same(along(a, d, t), p) else NAN


static func square_to(d: PackedFloat64Array) -> Array:
	## Two directions square to `d` and to each other.
	var n := unit(d)
	var k := 0
	for i in [1, 2]:
		if absf(n[i]) < absf(n[k]):
			k = i
	var a := unit(cross(n, axis_vector(k)))
	return [a, cross(n, a)]


static func axes_in(names: String) -> Array:
	## The axes that "xz" names.
	var out := []
	for k in 3:
		if names.contains(AXIS_KEYS[k]):
			out.append(k)
	return out


## The directions a new point can no longer move in: tells whether a relation fixes anything that nothing before it fixed.
class HeldDirections:
	const Geometry := preload("res://scripts/design_table/sketch3d/geometry.gd")
	var _square: Array = []

	func add(direction: PackedFloat64Array) -> bool:
		## Holds `direction` too. False when it was held already.
		if Geometry.length(direction) < 1e-12:
			return false
		var left := Geometry.unit(direction)
		for one: PackedFloat64Array in _square:
			left = Geometry.along(left, one, -Geometry.dot(left, one))
		if Geometry.length(left) < 1e-6:
			return false
		_square.append(Geometry.unit(left))
		return true
