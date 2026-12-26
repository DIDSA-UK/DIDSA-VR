extends RefCounted
## 3D sketch: what Pull, Mirror, Box frame, Split and a bend will make, to show before it is made. The server makes it. As DIDSA-CAD's
## client/lib/sketch3d/preview.dart.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const MOST_LINES := 1000 ## the server takes no more in one sketch

var lines: Array = [] ## [[from, to]]
var points: Array = [] ## new points on a line that is there


func is_empty() -> bool:
	return lines.is_empty() and points.is_empty()


func places() -> Array:
	## Every place in it.
	var out := points.duplicate()
	for l in lines:
		out.append_array(l)
	return out


static func of_lines(all: Array) -> RefCounted:
	var p: RefCounted = new()
	p.lines = all
	return p


static func pulled(state: State, line_ids: Array, step: PackedFloat64Array, copies := 1, join := true) -> RefCounted:
	## The lines pulled by `step`, `copies` times, and with `join` their corners joined.
	var laid := _Laid.new(state)
	var ends := {}
	var all := []
	for id in line_ids:
		var l: Dictionary = state.line(id)
		all.append(state.ends_of(l))
		for end in [l["a"], l["b"]]:
			ends[end] = ends.get(end, 0) + 1
	for n in range(1, copies + 1):
		if laid.is_full():
			break
		for one in all:
			laid.add(G.along(one[0], step, n), G.along(one[1], step, n))
		for end in ends if join else {}:
			if ends[end] > 1:
				var at: PackedFloat64Array = state.place_of(end)
				laid.add(G.along(at, step, n - 1), G.along(at, step, n))
	return of_lines(laid.made)


static func mirrored(state: State, line_ids: Array, axis: int, about: PackedFloat64Array) -> RefCounted:
	## The lines on the other side of `about`, along `axis`.
	var laid := _Laid.new(state)
	for id in line_ids:
		var ends := state.ends_of(state.line(id)).map(func(p: PackedFloat64Array) -> PackedFloat64Array: return G.with_axis(p, axis, 2.0 * about[axis] - p[axis]))
		laid.add(ends[0], ends[1])
	return of_lines(laid.made)


static func boxed(state: State, at: PackedFloat64Array, reach: PackedFloat64Array, feet := true) -> RefCounted:
	## A box frame from `at`, as far as `reach` says along X, Y and Z. While some of that is still 0 it is flat, or one line.
	var laid := _Laid.new(state)
	for corner in 8:
		var from := at.duplicate()
		for k in 3:
			if corner & (1 << k):
				from[k] += reach[k]
		for k in 3:
			if corner & (1 << k) or not feet and k != 1 and not corner & 2:
				continue
			laid.add(from, G.with_axis(from, k, from[k] + reach[k]))
	return of_lines(laid.made)


static func split_into(a: PackedFloat64Array, b: PackedFloat64Array, bays: int) -> RefCounted:
	## The places that split a to b.
	var p: RefCounted = new()
	for n in range(1, bays):
		p.points.append(G.along(a, G.sub(b, a), float(n) / bays))
	return p


static func bays_for(length: float, widest: float) -> int:
	## How many bays it takes for none to be wider than `widest`.
	return maxi(1, ceili(length / widest - 1e-6))


## The new lines so far, after those that are there: no line is laid over another, not even in part. Most lines of a frame run along an axis, so those are looked
## up by where they lie: a Pull of a large frame asks this hundreds of times for one move of the hand.
class _Laid:
	const CELL := 1.0 ## mm
	const TURNED := 0.02 ## a line this much off an axis can not lie on one along it that is a cell long

	var made: Array = []
	var _most := 0 ## one more than this many says enough
	var _along := [{}, {}, {}] ## for each axis: the cell across it -> the lines there
	var _others: Array = []
	var _straight: Array = []

	func _init(state: State) -> void:
		_most = MOST_LINES - state.lines.size()
		for l in state.lines:
			var ends := state.ends_of(l)
			if not ends.is_empty():
				_put(ends)

	func is_full() -> bool:
		return made.size() > _most

	static func _cells(p: PackedFloat64Array, axis: int) -> Array:
		## Every cell across `axis` that is within a hair of `p`.
		var u := (axis + 1) % 3
		var w := (axis + 2) % 3
		var out := {}
		for i in [-G.SAME_PLACE, G.SAME_PLACE]:
			for j in [-G.SAME_PLACE, G.SAME_PLACE]:
				out[Vector2i(floori((p[u] + 2.0 * i) / CELL), floori((p[w] + 2.0 * j) / CELL))] = true
		return out.keys()

	func _put(ends: Array) -> void:
		var axis := G.axis_of(G.sub(ends[1], ends[0]), 1e-6)
		if axis < 0 or G.dist(ends[0], ends[1]) < CELL:
			_others.append(ends)
			return
		_straight.append(ends)
		for cell in _cells(ends[0], axis):
			_along[axis].get_or_add(cell, []).append(ends)

	func add(a: PackedFloat64Array, b: PackedFloat64Array) -> void:
		if is_full() or G.same(a, b) or _covers(a, b):
			return
		made.append([a, b])
		_put([a, b])

	func _covers(a: PackedFloat64Array, b: PackedFloat64Array) -> bool:
		var length := G.dist(a, b)
		var unit := G.mul(G.sub(b, a), 1.0 / length)
		if _any_on(_others, a, unit, length):
			return true
		var axis := G.axis_of(G.sub(b, a), 1e-6)
		if axis >= 0:
			var u := (axis + 1) % 3
			var w := (axis + 2) % 3
			return _any_on(_along[axis].get(Vector2i(floori(a[u] / CELL), floori(a[w] / CELL)), []), a, unit, length)
		return range(3).any(func(k: int) -> bool: return absf(unit[k]) > 1.0 - TURNED * TURNED) and _any_on(_straight, a, unit, length)

	static func _any_on(there: Array, a: PackedFloat64Array, unit: PackedFloat64Array, length: float) -> bool:
		## Whether one of `there` lies on the way from `a` along `unit`, in part or whole. Plain numbers, for speed.
		var ax := a[0]
		var ay := a[1]
		var az := a[2]
		var ux := unit[0]
		var uy := unit[1]
		var uz := unit[2]
		for l: Array in there:
			var c: PackedFloat64Array = l[0]
			var x := c[0] - ax
			var y := c[1] - ay
			var z := c[2] - az
			var s := x * ux + y * uy + z * uz
			if x * x + y * y + z * z - s * s > G.SAME_PLACE * G.SAME_PLACE:
				continue
			c = l[1]
			x = c[0] - ax
			y = c[1] - ay
			z = c[2] - az
			var t := x * ux + y * uy + z * uz
			if x * x + y * y + z * z - t * t <= G.SAME_PLACE * G.SAME_PLACE and minf(maxf(s, t), length) - maxf(minf(s, t), 0.0) > G.SAME_PLACE:
				return true
		return false
