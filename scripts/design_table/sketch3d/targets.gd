extends RefCounted
## 3D sketch: what an aim can catch, of the sketch and of the part. As DIDSA-CAD's client/lib/sketch3d/targets.dart.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")


## What of the part can be caught, in the part's own mm. Whoever fills it decides what is in: what is visible, or near the hand. `ref` is a SubShapeRef as the
## server takes it ({"body_id", "shape_type", "index"}).
class Part:
	var points: Array = [] ## [{at, ref, kind}], kind "corner", "middle" (of a straight edge) or "centre" (of a round one)
	var _pieces: Array = [] ## of the edges, once they were asked for
	var edges: Array = [] ## [{a, b, ref}], straight ones
	var faces: Array = [] ## [{at, normal, ref, outline}], flat ones; outline: the outer edge, corner by corner, empty when it has no end; or
	## with `covers`, (place on its plane) -> whether it is on the face

	func add_point(kind: String, at: Variant, ref: Dictionary) -> void:
		points.append({"at": G.from(at), "ref": ref, "kind": kind})

	func add_edge(a: Variant, b: Variant, ref: Dictionary) -> void:
		edges.append({"a": G.from(a), "b": G.from(b), "ref": ref})

	func add_face(at: Variant, normal: Variant, ref: Dictionary, outline: Array = []) -> void:
		faces.append({"at": G.from(at), "normal": G.unit(G.from(normal)), "ref": ref, "outline": outline.map(func(p: Variant) -> PackedFloat64Array: return G.from(p))})


## A straight piece that can be drawn to: a line of the sketch or an edge of the part.
class Piece:
	var a: PackedFloat64Array
	var b: PackedFloat64Array
	var line: Variant = null
	var edge: Variant = null
	var way: PackedFloat64Array
	var _a: Vector3
	var _b: Vector3

	func _init(from: PackedFloat64Array, to: PackedFloat64Array, of_line: Variant, of_edge: Variant) -> void:
		a = from
		b = to
		line = of_line
		edge = of_edge
		way = G.sub(b, a)
		_a = G.vec(a)
		_b = G.vec(b)


## What an aim caught: exactly one of point_id, middle_of, part_point, piece and face is set.
class Caught:
	var at: PackedFloat64Array
	var point_id := ""
	var middle_of: Variant = null ## a line
	var part_point: Variant = null
	var piece: Piece = null
	var face: Variant = null
	var from_a := true ## for a place on a piece by eye: how far from which end
	var distance := 0.0

	func _init(place: PackedFloat64Array) -> void:
		at = place

	static func of(place: PackedFloat64Array, what: String, thing: Variant) -> Caught:
		var c := Caught.new(place)
		c.set(what, thing)
		return c

	func line_id() -> String:
		## The line of the sketch it is on, or "".
		if middle_of != null:
			return middle_of["id"]
		return piece.line["id"] if piece != null and piece.line != null else ""

	func name() -> String:
		## "an existing point": what it is, for the user.
		if point_id != "":
			return "the origin" if point_id == State.ORIGIN else "an existing point"
		if middle_of != null:
			return "the middle of a line"
		if part_point != null:
			return {"corner": "a corner of the part", "centre": "the centre of a hole", "middle": "the middle of an edge"}[part_point["kind"]]
		if face != null:
			return "a flat face"
		return "a line" if piece.line != null else "an edge"


var state: State
var part: Part
var aim: Aim ## null when only the pieces are asked for
var pieces: Array[Piece] = []


func _init(of: State, of_part: Part, with_aim: Aim) -> void:
	state = of
	part = of_part
	aim = with_aim
	# Neither changes while the hand moves: worked out once for each.
	if state.pieces == null:
		state.pieces = []
		for l in state.lines:
			var ends := state.ends_of(l)
			if not ends.is_empty():
				state.pieces.append(Piece.new(ends[0], ends[1], l, null))
	for i in range(part._pieces.size(), part.edges.size()):
		var e: Dictionary = part.edges[i]
		part._pieces.append(Piece.new(e["a"], e["b"], null, e))
	pieces.assign(state.pieces + part._pieces)


func point(allowed := Callable(), point_reach := Aim.POINT) -> Caught:
	## The nearest point within reach, else the nearest middle, corner or centre. The first of equally near things wins: the origin, then the order of the sketch,
	## then the part. `allowed` (place -> bool) leaves some places out.
	var best := -1
	var gap := INF
	var quick := state.quick_places()
	var ids := state.places().keys()
	var places := state.places().values()
	for i in quick.size():
		if not aim.may_catch(quick[i], point_reach) or allowed.is_valid() and not allowed.call(places[i]):
			continue
		var g := aim.gap(places[i])
		if g < point_reach and g <= gap - 1e-9 and aim.sees(places[i]):
			gap = g
			best = i
	if best >= 0:
		return Caught.of(places[best], "point_id", ids[best])
	var found: Caught = null
	for p in pieces:
		if p.line == null or not aim.may_catch((p._a + p._b) * 0.5, Aim.MIDDLE):
			continue
		var at := G.middle(p.a, p.b)
		var g := aim.gap(at)
		if g < Aim.MIDDLE and g <= gap - 1e-9 and aim.sees(at) and (not allowed.is_valid() or allowed.call(at)):
			gap = g
			found = Caught.of(at, "middle_of", p.line)
	for p in part.points:
		var at: PackedFloat64Array = p["at"]
		if not aim.may_catch(G.vec(at), Aim.MIDDLE):
			continue
		var g := aim.gap(at)
		if g < Aim.MIDDLE and g <= gap - 1e-9 and aim.sees(at) and (not allowed.is_valid() or allowed.call(at)):
			gap = g
			found = Caught.of(at, "part_point", p)
	return found


func on_piece(allowed: Callable, typed := NAN) -> Caught:
	## The nearest line or edge within reach and the place on it, by eye: a round distance from its nearer end. With `typed` that distance is the typed one.
	var best: Piece = null
	var gap := INF
	var place := 0.0
	for p in pieces:
		if not aim.may_catch_piece(p._a, p._b, Aim.LINE) or allowed.is_valid() and not allowed.call(p):
			continue
		var l := G.length(p.way)
		if l <= G.SAME_PLACE:
			continue
		var q := clampf(aim.along(p.a, G.mul(p.way, 1.0 / l)), 0.0, l)
		var on := G.along(p.a, p.way, q / l)
		var g := aim.gap(on)
		if g >= Aim.LINE or g > gap - 1e-9 or not aim.sees(on):
			continue
		best = p
		gap = g
		place = q
	if best == null:
		return null
	var l := G.length(best.way)
	var from_a := place <= l / 2.0
	var near := best.a if from_a else best.b
	var unit := G.mul(best.way, (1.0 if from_a else -1.0) / l)
	var q := place if from_a else l - place
	if is_nan(typed):
		var seen := maxf(G.length(aim.seen(unit)), 0.05)
		q = minf(G.round_to(q, G.nice_step(Aim.STEP_ON_LINE * aim.reach_at(G.along(best.a, best.way, place / l)) / seen)), l)
	else:
		q = typed
	var c := Caught.of(G.along(near, unit, q), "piece", best)
	c.from_a = from_a
	c.distance = q
	return c


static func covers(face: Dictionary, p: PackedFloat64Array) -> bool:
	## Whether `p`, which is on the plane of the face, is inside its outline.
	if face.has("covers"):
		return face["covers"].call(p)
	var outline: Array = face["outline"]
	if outline.size() < 3:
		return true
	var axes := G.square_to(face["normal"])
	var px := G.dot(p, axes[0])
	var py := G.dot(p, axes[1])
	var inside := false
	var j := outline.size() - 1
	for i in outline.size():
		var ax := G.dot(outline[i], axes[0])
		var ay := G.dot(outline[i], axes[1])
		var bx := G.dot(outline[j], axes[0])
		var by := G.dot(outline[j], axes[1])
		if (ay > py) != (by > py) and px < (bx - ax) * (py - ay) / (by - ay) + ax:
			inside = not inside
		j = i
	return inside


func face() -> Caught:
	## The flat face the aim is on: the first one a ray hits, or the one nearest to a tip, within reach.
	var best: Caught = null
	var near := Aim.FACE * aim.at0 if aim.is_tip else INF
	for f in part.faces:
		if not aim.is_tip and absf(G.dot(aim.direction, f["normal"])) < 1e-6:
			continue
		var at: Variant = aim.on_plane(f["at"], f["normal"])
		if at == null or G.dist(at, aim.origin) >= near or not aim.sees(at) or not covers(f, at):
			continue
		near = G.dist(at, aim.origin)
		best = Caught.of(at, "face", f)
	return best


func meets(from: PackedFloat64Array, unit: PackedFloat64Array) -> Array:
	## Where a ray from `from` along `unit` meets lines, edges and faces: [[how far, Caught]]. Plain numbers for the lines: every line is asked, every frame.
	var out := []
	var ux := unit[0]
	var uy := unit[1]
	var uz := unit[2]
	for p in pieces:
		var d := p.way
		var dx := d[0]
		var dy := d[1]
		var dz := d[2]
		var ed := ux * dx + uy * dy + uz * dz
		var dd := dx * dx + dy * dy + dz * dz
		var den := dd - ed * ed
		if den < 1e-6 * dd or dd == 0.0:
			continue
		var wx := p.a[0] - from[0]
		var wy := p.a[1] - from[1]
		var wz := p.a[2] - from[2]
		var we := wx * ux + wy * uy + wz * uz
		var wd := wx * dx + wy * dy + wz * dz
		var q := (we * dd - wd * ed) / den
		var t := (we * ed - wd) / den
		var l := sqrt(dd)
		if q <= G.SAME_PLACE or t * l < -G.SAME_PLACE or (t - 1.0) * l > G.SAME_PLACE:
			continue
		var at := G.along(from, unit, q)
		if G.same(at, G.along(p.a, d, t)) and (aim == null or aim.sees(at)):
			out.append([q, Caught.of(at, "piece", p)])
	for f in part.faces:
		var towards := G.dot(unit, f["normal"])
		if absf(towards) < 0.05:
			continue
		var q := G.dot(G.sub(f["at"], from), f["normal"]) / towards
		if q <= G.SAME_PLACE:
			continue
		var at := G.along(from, unit, q)
		if (aim == null or aim.sees(at)) and covers(f, at):
			out.append([q, Caught.of(at, "face", f)])
	return out


func through(plane: SketchPlane, at: PackedFloat64Array) -> Caught:
	## Where a line or edge that is not in `plane` (moved to go through `at`) passes through it, if the aim is on that place.
	var best: Caught = null
	var gap := Aim.MEETS
	for p in pieces:
		var a := plane.height_of(p.a, at)
		var b := plane.height_of(p.b, at)
		if absf(a - b) <= G.SAME_PLACE or a * b >= 0.0:
			continue
		var q := G.along(p.a, p.way, a / (a - b))
		var g := aim.gap(q)
		if g >= gap - 1e-9 or not aim.sees(q):
			continue
		gap = g
		best = Caught.of(q, "piece", p)
	return best
