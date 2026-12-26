extends RefCounted
## 3D sketch: what the next trigger does, for a sketch, an aim and a mode: the rules of DIDSA-CAD's docs/fabrications-investigation.md, 4.1, as its
## client/lib/sketch3d/proposal.dart. Nothing is remembered between calls (drawing.gd remembers). tests/fixtures/3d_sketch_cases.json holds worked cases for the
## app and for this.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const Kept := preload("res://scripts/design_table/sketch3d/kept.gd")

const TYPE_MORE := "Type a length more than 0"
const TYPE_LESS_ANGLE := "Type an angle less than 360"
const MOVE_FIRST := "Move in a direction first"
const PARTLY_THERE := "A line is already there part of the way. Go to its end first"
const POINT_AT_PLANE := "Point at the plane"


## Where the next line is drawn from: the point it starts at, and `base`, which is somewhere else after a walk.
class From:
	var start_id := ""
	var base: PackedFloat64Array
	var holds: Array = Kept.NO_HOLDS
	var walked := false
	var caught: Targets.Caught = null ## what the walk came to, and the picked plane it was made on: a point put here is kept on them
	var on_plane: SketchPlane = null

	static func point(id: String, at: PackedFloat64Array) -> From:
		## Straight from a point.
		return From.walk(id, at, [Kept.hold(id), Kept.hold(id), Kept.hold(id)], false)

	static func walk(id: String, at: PackedFloat64Array, held: Array, is_walked := true) -> From:
		var f := From.new()
		f.start_id = id
		f.base = at
		f.holds = held
		f.walked = is_walked
		return f


## What is on: how the next line is drawn, and what the user has typed.
class Mode:
	var plane: SketchPlane = null ## null: along the axes
	var lock := -1 ## the axis locked by hand, for this one line
	var snap := true ## what catches the cursor
	var infer := true ## what is kept
	var other := false ## for a point off the plane, stay on the plane; for one off the locked axis, go to it
	## Typed; NAN when not. `length` and `angle` go together, or `across` and `up`.
	var length := NAN
	var angle := NAN ## degrees from "across" towards "up". Up to 90 the quarter follows the cursor; over 90 it is the whole direction
	var across := NAN
	var up := NAN

	func is_typed() -> bool:
		return not (is_nan(length) and is_nan(angle) and is_nan(across) and is_nan(up))


## Why nothing can be done where the aim is.
class Cannot:
	var words := ""

	static func because(why: String) -> Cannot:
		var c := Cannot.new()
		c.words = why
		return c


## What a trigger does.
class Proposal:
	var words := ""
	var end: PackedFloat64Array
	var end_id := "" ## the point that is already there, or "" for a new one (Kept.NEW_POINT)
	var relations: Array = [] ## without ids; about Kept.NEW_POINT and Kept.NEW_LINE
	var sizes: Array = []
	var keeps: Array = [] ## what will be kept, in words
	var off_point: Variant = null ## the point off the plane or the locked axis that was aimed at. When set, `other` chooses between it and staying
	var over_line := "" ## a line that already covers the way there: no second one is laid over it
	var axis := -1 ## the axis the piece from the base runs along
	var line_like := "" ## the sloping line this one is parallel or square to
	var across := NAN ## from the base: along the plane's two directions, straight, and in degrees from "across" (0 to 90)
	var up := NAN
	var length := 0.0
	var angle := NAN
	var holds: Array = Kept.NO_HOLDS ## how each coordinate of `end` is fixed, for a walk to carry on from
	var from_end := NAN ## for a place on a line or an edge: how far from its nearer end. A typed length is this distance
	var caught: Targets.Caught = null ## what it came to, and the picked plane it is on, for a walk to remember
	var on_plane: SketchPlane = null
	var free := false ## just a place on the plane, for a first point: nothing caught it

	func keeps_words() -> String:
		return "" if keeps.is_empty() else "Will keep: " + ", ".join(keeps)

	func steps(start_id: String, new_id: Callable) -> Array:
		## The steps for `/edit`: the point if it is new, the line unless `start_id` is "" or one is there already, then what is kept.
		var point_id: String = end_id if end_id != "" else new_id.call()
		var line_id: String = "" if start_id == "" or over_line != "" else new_id.call()
		var names := {Kept.NEW_POINT: point_id, Kept.NEW_LINE: line_id}
		var out := []
		if end_id == "":
			out.append(Steps.add_point(point_id, end))
		if line_id != "":
			out.append(Steps.add_line(line_id, start_id, point_id))
		for r in relations:
			out.append(Steps.add_relation(Steps.named(r, new_id.call(), names)))
		for s in sizes:
			out.append(Steps.add_size(Steps.named(s, new_id.call(), names)))
		return out


## Where a mirror goes: about a point or the middle of a line, along one axis.
class Mirror:
	var words := ""
	var at: PackedFloat64Array
	var axis := 0
	var point_id := ""
	var line_id := ""


## A place the aim came to, before it is known what of it is kept.
class Pick:
	var at: PackedFloat64Array
	var why := ""
	var caught: Targets.Caught = null
	var holds: Array = Kept.NO_HOLDS ## coordinates held by where the line comes from, or typed
	var levels: Array = Kept.NO_HOLDS ## and by points it is level with
	var plane: SketchPlane = null ## the picked plane it was drawn on
	var axis := -1 ## the axis it runs along from the base, when that is what caught it
	var length := NAN ## typed
	var angle := NAN
	var like: Targets.Piece = null
	var square := false
	var off: Variant = null
	var met := false ## it stopped at something the axis or slope meets
	var free := false
	var measured := false ## it is so far from the end of the line or edge that caught it

	static func to(place: PackedFloat64Array, words: String, more := {}) -> Pick:
		var p := Pick.new()
		p.at = place
		p.why = words
		for key in more:
			p.set(key, more[key])
		return p


static func propose(state: State, aim: Aim, from: From, mode: Mode, part: Targets.Part, through := "", walking := false) -> RefCounted:
	## What a trigger at `aim` does: a Proposal, or a Cannot that says what is in the way. `from` null: it starts a run, on the plane through the point `through`
	## if there is one. null: nothing, because the user has not pointed anywhere yet; a trigger then finishes. `walking`: a walk is asked about, so what is typed
	## is measured between points, not on a line.
	return _Rules.new(state, aim, mode, part, from, through, walking).aimed()


static func place_here(state: State, from: From, infer: bool) -> Proposal:
	## A point at the place a walk has come to ("Start here").
	var mode := Mode.new()
	mode.infer = infer
	var caught := from.caught if _still_there(state, from) else null
	return _Rules.new(state, null, mode, Targets.Part.new(), null, "", false).finish(Pick.to(from.base, "start here", {"holds": from.holds, "caught": caught, "plane": from.on_plane}))


static func _still_there(state: State, from: From) -> bool:
	## Whether what a walk came to is still where the walk ended: the sketch may have changed since.
	var c := from.caught
	if c == null or not G.same(c.at, from.base):
		return false
	if c.line_id() == "":
		return true
	var l: Variant = state.line(c.line_id())
	var ends: Array = [] if l == null else state.ends_of(l)
	if ends.is_empty():
		return false
	return G.same(G.middle(ends[0], ends[1]), from.base) if c.middle_of != null else not is_nan(G.place_on_piece(from.base, ends[0], ends[1]))


static func propose_pull(state: State, aim: Aim, base: PackedFloat64Array, mode: Mode, lines: int, part: Targets.Part) -> RefCounted:
	## How far along which axis a pull of `lines` lines goes, from `base`. Of `mode` the lock, Snap and the length count. null: not pointed anywhere yet.
	if aim.gap(base) < Aim.STILL:
		return null
	if not is_nan(mode.length) and mode.length <= G.SAME_PLACE:
		return Cannot.because(TYPE_MORE)
	var rules := _Rules.new(state, aim, mode, part, From.walk(State.ORIGIN, base, Kept.NO_HOLDS, false), "", false)
	var found: RefCounted = null
	if mode.lock >= 0 and is_nan(mode.length) and mode.snap:
		found = rules.off_axis(base, mode.lock, true, true)
	if found == null:
		found = rules.rail(base)
	if not found is Pick:
		return found
	var way := G.sub(found.at, base)
	var p := Proposal.new()
	p.words = "pull %s %s" % ["1 line" if lines == 1 else "%d lines" % lines, found.why]
	p.end = found.at
	p.axis = G.axis_of(way) if G.axis_of(way) >= 0 else found.axis
	p.length = G.length(way)
	return p


static func propose_mirror(state: State, aim: Aim, line_ids: Array, lock: int) -> Mirror:
	## Mirrors `line_ids`. Along the locked axis, else along the line whose middle was caught, else level, the way the lines are further from it.
	var caught := Targets.new(state, Targets.Part.new(), aim).point()
	if caught == null:
		return null
	var m := Mirror.new()
	m.at = caught.at
	m.point_id = caught.point_id
	m.line_id = caught.line_id()
	m.axis = lock
	if m.axis < 0 and m.line_id != "":
		var ends := state.ends_of(caught.middle_of)
		m.axis = G.axis_of(G.sub(ends[1], ends[0]))
	if m.axis < 0:
		var sum := G.v(0, 0, 0)
		var n := 0
		for id in line_ids:
			if state.line(id) != null:
				for end in state.ends_of(state.line(id)):
					sum = G.add(sum, end)
					n += 1
		var way := G.sub(G.mul(sum, 1.0 / maxi(n, 1)), caught.at)
		m.axis = 0 if absf(way[0]) >= absf(way[2]) - 1e-9 else 2
	m.words = "mirror along %s about %s" % [G.AXIS_NAMES[m.axis], caught.name()]
	return m


class _Rules:
	var state: State
	var aim: Aim
	var mode: Mode
	var from: From
	var through := ""
	var walking := false
	var targets: Targets

	func _init(of: State, with_aim: Aim, with_mode: Mode, part: Targets.Part, starts: From, plane_through: String, is_walking: bool) -> void:
		state = of
		aim = with_aim
		mode = with_mode
		from = starts
		through = plane_through
		walking = is_walking
		if aim != null:
			targets = Targets.new(state, part, aim)

	func aimed() -> RefCounted:
		if mode.length <= G.SAME_PLACE: # (never with NAN)
			return Cannot.because(TYPE_MORE)
		if mode.angle >= 360.0:
			return Cannot.because(TYPE_LESS_ANGLE)
		if mode.across <= G.SAME_PLACE and mode.up <= G.SAME_PLACE:
			return Cannot.because(TYPE_MORE)
		var found: RefCounted
		if from == null:
			found = _start()
		elif aim.gap(from.base) < Aim.STILL:
			return null
		else:
			found = _on_plane(mode.plane, from.base) if mode.plane != null else _on_axes(from.base)
		return finish(found) if found is Pick else found

	# Where a run starts.

	func _start() -> RefCounted:
		if is_nan(mode.across) and is_nan(mode.up) and mode.snap:
			# A typed distance is along a line, also from its very end or near its middle.
			var on := _on_piece(Callable()) if not is_nan(mode.length) else null
			if on != null:
				return on
			var c := targets.point()
			if c != null:
				return Pick.to(c.at, "start at " + c.name(), {"caught": c})
			on = _on_piece(Callable())
			if on != null:
				return on
			c = targets.face() if mode.plane == null else null
			if c != null:
				return Pick.to(c.at, "start on a flat face", {"caught": c})
		return null if mode.plane == null else _place_on_plane(mode.plane)

	func _place_on_plane(plane: SketchPlane) -> RefCounted:
		## A first point anywhere on the plane.
		var id := through if through != "" else ("" if plane.at != null else State.ORIGIN)
		var b: PackedFloat64Array = plane.at if id == "" else state.places().get(id, G.v(0, 0, 0))
		if aim.is_edge_on(plane.normal):
			return Cannot.because(plane.edge_on_words())
		var hit: Variant = aim.on_plane(b, plane.normal)
		if hit == null:
			return Cannot.because(POINT_AT_PLANE)
		var holds := Kept.NO_HOLDS.duplicate()
		var levels := Kept.NO_HOLDS.duplicate()
		if plane.at == null and id != "":
			holds[plane.axis] = Kept.hold(id)
		var by := [0.0, 0.0]
		for i in 2:
			var unit := plane.across if i == 0 else plane.up
			var eye := G.dot(G.sub(hit, b), unit)
			var typed := mode.across if i == 0 else mode.up
			var k := G.axis_of(unit, 1e-6)
			if not is_nan(typed):
				by[i] = -typed if eye < 0.0 else typed
				if k >= 0 and id != "":
					holds[k] = Kept.hold(id, by[i], true)
			else:
				by[i] = _level(b, unit, eye, hit, levels)
		return Pick.to(plane.place(b, by[0], by[1]), "start at this place on the plane",
				{"holds": holds, "levels": levels, "plane": plane if plane.at != null else null, "free": true})

	# Along the axes.

	func _on_axes(b: PackedFloat64Array) -> RefCounted:
		if mode.lock >= 0:
			var off := off_axis(b, mode.lock, not mode.other) if not mode.is_typed() and mode.snap else null
			return off if off != null else rail(b)
		if mode.snap:
			if not mode.is_typed():
				var c := targets.point(_not_at(b))
				if c != null:
					return _to(c)
			# Asked without the typed length too, so that typing does not change what was caught.
			var on := null if _is_on_point(b) else _on_piece(func(p: Targets.Piece) -> bool: return is_nan(G.place_on_piece(b, p.a, p.b)))
			if on != null:
				var along := rail(b, false)
				if not along is Pick or not along.met or aim.gap(along.at) >= Aim.MEETS:
					return on
		return rail(b)

	static func _not_at(b: PackedFloat64Array) -> Callable:
		return func(p: PackedFloat64Array) -> bool: return not G.same(p, b)

	func _is_on_point(b: PackedFloat64Array) -> bool:
		## Digits typed while the aim is on a point go towards it. They are not a distance along a line that happens to end there.
		return not is_nan(mode.length) and targets.point(_not_at(b)) != null

	func _to(c: Targets.Caught, off: Variant = null, what := "") -> Pick:
		return Pick.to(c.at, "to " + (what if what != "" else c.name()), {"caught": c, "off": off})

	func _on_piece(allowed: Callable) -> RefCounted:
		## A place on a line or an edge; a typed length is the distance from its nearer end.
		if not is_nan(mode.angle):
			return null
		var c := targets.on_piece(allowed)
		if c == null:
			return null
		var p := c.piece
		var holds := Kept.NO_HOLDS.duplicate()
		if not is_nan(mode.length):
			var l := G.length(p.way)
			if mode.length > l + G.SAME_PLACE:
				return Cannot.because("That %s is only %s mm long" % ["line" if p.line != null else "edge", G.plain_number(l)])
			c = targets.on_piece(allowed, mode.length)
			var k := G.axis_of(p.way)
			if p.line != null and k >= 0:
				var near: String = p.line["a"] if c.from_a else p.line["b"]
				holds[k] = Kept.hold(near, c.at[k] - state.place_of(near)[k], true)
		var where := "%s mm from the end of %s" % [G.plain_number(c.distance), c.name()]
		return Pick.to(c.at, ("start " if from == null else "to ") + where, {"caught": c, "holds": holds, "measured": true})

	func off_axis(b: PackedFloat64Array, axis: int, stay: bool, pulling := false) -> Pick:
		## A point off the locked axis: in line with it on the axis, or the point itself.
		var c := targets.point(_not_at(b), Aim.MEETS)
		if c == null:
			return null
		var f := G.with_axis(b, axis, c.at[axis])
		if G.same(f, c.at):
			return _to(c)
		if G.same(f, b):
			return null if pulling else _to(c)
		if not stay:
			return _to(c, c.at, "a point off the axis")
		var levels := Kept.NO_HOLDS.duplicate()
		if c.point_id != "":
			levels[axis] = Kept.hold(c.point_id)
		return Pick.to(f, "along %s, in line with a point off the axis" % G.AXIS_NAMES[axis], {"holds": _rail_holds(axis), "levels": levels, "axis": axis, "off": c.at})

	func rail(b: PackedFloat64Array, typing := true) -> RefCounted:
		## Along the axis that looks nearest to the way the aim lies from `b`, or the locked one.
		var way := aim.from_point(b)
		var axis := -1
		var best := -1.0
		var sign := 1.0
		for k in 3:
			if mode.lock >= 0 and mode.lock != k:
				continue
			var seen := aim.seen(G.axis_vector(k))
			var l := G.length(seen)
			if l < 0.18:
				continue
			var c := G.dot(way, seen) / (G.length(way) * l)
			if absf(c) <= best + 1e-9:
				continue
			best = absf(c)
			axis = k
			sign = -1.0 if c < 0.0 else 1.0
		if axis < 0:
			return Cannot.because("%s points at you. Turn the view to draw along it." % G.AXIS_NAMES[mode.lock])
		if best <= 0.05:
			return Cannot.because("Point along %s, or take the lock off" % G.AXIS_NAMES[axis])
		var unit := G.axis_vector(axis, sign)
		var along: String = "along " + G.AXIS_NAMES[axis]
		if typing and not is_nan(mode.length):
			return Pick.to(G.along(b, unit, mode.length), along, {"holds": _rail_holds(axis), "axis": axis, "length": mode.length})
		var stop := _stop(b, unit, aim.along(b, unit))
		return Pick.to(stop["at"], along + stop["why"], {"caught": stop["caught"], "holds": _rail_holds(axis), "levels": stop["levels"], "axis": axis, "met": stop["caught"] != null})

	func _rail_holds(axis: int) -> Array:
		## Along `axis` the other two coordinates stay what they are at the base.
		var out := from.holds.duplicate()
		out[axis] = null
		return out

	func _stop(b: PackedFloat64Array, unit: PackedFloat64Array, by: float) -> Dictionary:
		## How far to go along `unit`, which is `by` by eye: to what it meets, level with a point, or a round length. {at, caught, levels, why}
		var seen := G.length(aim.seen(unit))
		var levels := Kept.NO_HOLDS.duplicate()
		if mode.snap:
			var met: Targets.Caught = null
			var near := Aim.MEETS
			for one in targets.meets(b, unit):
				var off := absf(one[0] - by) * seen / aim.reach_at(one[1].at)
				if off < near - 1e-9:
					near = off
					met = one[1]
			if met != null:
				return {"at": met.at, "caught": met, "levels": levels, "why": ", meets " + met.name()}
			near = Aim.LEVEL_ON_AXIS
			var to := NAN
			var places := state.places()
			for id in places:
				var p: PackedFloat64Array = places[id]
				for k in 3:
					if absf(unit[k]) < 0.05:
						continue
					var q := (p[k] - b[k]) / unit[k]
					if q <= G.SAME_PLACE:
						continue
					var off := absf(q - by) * seen / aim.reach_at(G.along(b, unit, q))
					if off < near - 1e-9 and aim.sees(p):
						near = off
						to = q
						levels.fill(null)
						levels[k] = Kept.hold(id)
			if not is_nan(to):
				return {"at": G.along(b, unit, to), "caught": null, "levels": levels, "why": ", level with a point"}
		var step := G.nice_step(Aim.STEP * aim.reach_at(G.along(b, unit, by)) / maxf(seen, 0.05))
		return {"at": G.along(b, unit, maxf(step, G.round_to(by, step))), "caught": null, "levels": levels, "why": ""}

	# On a plane.

	func _level(b: PackedFloat64Array, unit: PackedFloat64Array, by: float, hit: PackedFloat64Array, levels: Array) -> float:
		## `by` along `unit` from `b`, stopped level with a point, which goes into `levels`, else rounded.
		var seen := G.length(aim.seen(unit))
		var reach := aim.reach_at(hit)
		var k := G.axis_of(unit, 1e-6)
		if mode.snap and k >= 0:
			var to := NAN
			var near := Aim.LEVEL_ON_PLANE
			var places := state.places()
			for id in places:
				var q: float = (places[id][k] - b[k]) * unit[k]
				var off := absf(q - by) * seen / reach
				if off < near - 1e-9 and aim.sees(places[id]):
					near = off
					to = q
					levels[k] = Kept.hold(id)
			if not is_nan(to):
				return to
		return G.round_to(by, G.nice_step(Aim.STEP * reach / maxf(seen, 0.05)))

	func _on_plane(plane: SketchPlane, b: PackedFloat64Array) -> RefCounted:
		if aim.is_edge_on(plane.normal):
			return Cannot.because(plane.edge_on_words())
		if mode.snap and not mode.is_typed():
			var c := targets.point(func(p: PackedFloat64Array) -> bool: return not G.same(p, b) and plane.holds(p, b))
			if c != null:
				return _to(c)
			var off := _off_plane(plane, b)
			if off != null:
				return off
			c = targets.through(plane, b)
			if c != null and not G.same(c.at, b):
				return _plane_pick(plane, b, c.at, "to where %s passes through the plane" % ("a line" if c.piece.line != null else "an edge"), {"caught": c})
		var hit: Variant = aim.on_plane(b, plane.normal)
		if hit == null:
			return Cannot.because(POINT_AT_PLANE)
		var a := G.dot(G.sub(hit, b), plane.across)
		var u := G.dot(G.sub(hit, b), plane.up)
		if not is_nan(mode.across) or not is_nan(mode.up):
			return _across_up(plane, b, a, u, hit)
		if not is_nan(mode.angle):
			return _at_angle(plane, b, a, u)
		var on: RefCounted = null
		if mode.snap and not _is_on_point(b):
			on = _on_piece(func(p: Targets.Piece) -> bool: return plane.holds(p.a, b) and plane.holds(p.b, b) and is_nan(G.place_on_piece(b, p.a, p.b)))
			if on is Cannot:
				return on
		return _untyped_angle(plane, b, a, u, hit, on)

	func _untyped_angle(plane: SketchPlane, b: PackedFloat64Array, a: float, u: float, hit: PackedFloat64Array, on: RefCounted) -> RefCounted:
		## Along one of the plane's directions, like a sloping line, or every 15 degrees; else to the line that is `on`, or by eye.
		var typed := not is_nan(mode.length)
		var degrees := NAN
		var like: Targets.Piece = null
		var square := false
		if mode.snap:
			var reach := aim.reach_at(hit)
			var off_across := absf(a) * G.length(aim.seen(plane.across)) / reach
			var off_up := absf(u) * G.length(aim.seen(plane.up)) / reach
			if off_up < Aim.LEVEL_ON_PLANE and off_up <= off_across:
				u = 0.0
			elif off_across < Aim.LEVEL_ON_PLANE:
				a = 0.0
			var now := rad_to_deg(atan2(u, a))
			if a == 0.0 or u == 0.0:
				degrees = now
			var fifteen := roundf(now / 15.0) * 15.0
			if typed:
				if is_nan(degrees):
					degrees = fifteen if absf(now - fifteen) < 4.0 else roundf(now)
			else:
				if G.axis_of(G.sub(plane.place(b, a, u), b), 1e-9 * G.dist(hit, b)) < 0:
					var near := 2.6
					for p in targets.pieces:
						if p.line == null or G.axis_of(p.way) >= 0 or not plane.holds(p.a, b) or not plane.holds(p.b, b):
							continue
						var its := rad_to_deg(atan2(G.dot(p.way, plane.up), G.dot(p.way, plane.across)))
						var quarters := roundf((now - its) / 90.0)
						var off := now - its - quarters * 90.0
						if absf(off) >= near - 1e-9:
							continue
						near = absf(off)
						like = p
						square = posmod(int(quarters), 2) == 1
						degrees = now - off
				if is_nan(degrees) and absf(now - fifteen) < 2.2:
					degrees = fifteen
		elif typed:
			degrees = roundf(rad_to_deg(atan2(u, a)))

		if typed:
			if on != null:
				return on
			var unit := _unit(plane, degrees)
			return _plane_pick(plane, b, G.along(b, unit, mode.length), _slope_words(unit, degrees), {"straight": mode.snap and _is_right(degrees), "length": mode.length})
		if not is_nan(degrees):
			var unit := _unit(plane, degrees)
			var stop := _stop(b, unit, maxf(0.0, a * G.dot(unit, plane.across) + u * G.dot(unit, plane.up)))
			if stop["caught"] == null and on != null:
				return on
			var words := ("square to a line" if square else "parallel to a line") if like != null else _slope_words(unit, degrees)
			return _plane_pick(plane, b, stop["at"], words + stop["why"],
					{"caught": stop["caught"], "levels": stop["levels"], "straight": _is_right(degrees) and like == null, "like": like, "square": square})
		return on if on != null else _by_eye(plane, b, a, u, hit)

	static func _is_right(degrees: float) -> bool:
		return absf(degrees / 90.0 - roundf(degrees / 90.0)) < 1e-9

	static func _unit(plane: SketchPlane, degrees: float) -> PackedFloat64Array:
		if _is_right(degrees):
			var quarter := posmod(int(roundf(degrees / 90.0)), 4)
			return G.mul(plane.across if quarter % 2 == 0 else plane.up, 1.0 if quarter < 2 else -1.0)
		var r := deg_to_rad(degrees)
		return G.along(G.mul(plane.across, cos(r)), plane.up, sin(r))

	func _slope_words(unit: PackedFloat64Array, degrees: float) -> String:
		## "along X", or the angle from "across", 0 to 90.
		var k := G.axis_of(unit, 1e-9) if _is_right(degrees) and mode.snap else -1
		return "along " + G.AXIS_NAMES[k] if k >= 0 else "at %s°" % G.plain_number(G.acute(degrees))

	func _off_plane(plane: SketchPlane, b: PackedFloat64Array) -> Pick:
		## Off the plane: to the point itself, or with `other` in line with it on the plane.
		var c := targets.point(func(p: PackedFloat64Array) -> bool: return not G.same(p, b) and not plane.holds(p, b), Aim.MEETS)
		if c == null:
			return null
		var f := G.along(c.at, plane.normal, -plane.height_of(c.at, b))
		if G.same(f, b):
			return _to(c)
		if not mode.other:
			return _to(c, c.at, "the middle of a line off the plane" if c.middle_of != null else "a point off the plane")
		var levels := Kept.NO_HOLDS.duplicate()
		if c.point_id != "" and plane.axis >= 0:
			levels.fill(Kept.hold(c.point_id))
			levels[plane.axis] = null
		return _plane_pick(plane, b, f, "in line with a point off the plane", {"levels": levels, "off": c.at})

	func _by_eye(plane: SketchPlane, b: PackedFloat64Array, a: float, u: float, hit: PackedFloat64Array) -> RefCounted:
		## No angle caught it: across and up each stop level with points, or at round numbers.
		var levels := Kept.NO_HOLDS.duplicate()
		var at := plane.place(b, _level(b, plane.across, a, hit, levels), _level(b, plane.up, u, hit, levels))
		if G.same(at, b):
			return Cannot.because(MOVE_FIRST)
		return _plane_pick(plane, b, at, "at %s°%s" % [_angle_of(plane, G.sub(at, b)), "" if levels == Kept.NO_HOLDS else ", level with a point"], {"levels": levels})

	static func _angle_of(plane: SketchPlane, d: PackedFloat64Array) -> String:
		return G.plain_number(G.acute(rad_to_deg(atan2(G.dot(d, plane.up), G.dot(d, plane.across)))))

	func _across_up(plane: SketchPlane, b: PackedFloat64Array, a: float, u: float, hit: PackedFloat64Array) -> RefCounted:
		## Across, up or both typed; the other one by eye.
		var typed_holds := Kept.NO_HOLDS.duplicate()
		var levels := Kept.NO_HOLDS.duplicate()
		var by := [0.0, 0.0]
		for i in 2:
			var unit := plane.across if i == 0 else plane.up
			var eye := a if i == 0 else u
			var typed := mode.across if i == 0 else mode.up
			var k := G.axis_of(unit, 1e-6)
			if not is_nan(typed):
				by[i] = 0.0 if typed <= G.SAME_PLACE else (-typed if eye < 0.0 else typed)
				if k >= 0:
					typed_holds[k] = Kept.plus(from.holds[k], by[i] * unit[k])
			elif mode.snap and absf(eye) * G.length(aim.seen(unit)) / aim.reach_at(hit) < Aim.LEVEL_ON_PLANE:
				if k >= 0:
					levels[k] = from.holds[k]
			else:
				by[i] = _level(b, unit, eye, hit, levels)
		var at := plane.place(b, by[0], by[1])
		if G.same(at, b):
			return Cannot.because(MOVE_FIRST)
		var k := G.axis_of(G.sub(at, b)) if by[0] == 0.0 or by[1] == 0.0 else -1
		return _plane_pick(plane, b, at, "along " + G.AXIS_NAMES[k] if k >= 0 else "at %s°" % _angle_of(plane, G.sub(at, b)), {"levels": levels, "typed_holds": typed_holds, "axis": k})

	func _at_angle(plane: SketchPlane, b: PackedFloat64Array, a: float, u: float) -> RefCounted:
		## The angle typed, and maybe the length.
		var degrees := mode.angle
		if degrees <= 90.0: # the quarter the cursor is in
			if a < 0.0:
				degrees = 180.0 - degrees
			if u < 0.0:
				degrees = -degrees
		var unit := _unit(plane, degrees)
		var right := _is_right(degrees)
		var axis := G.axis_of(unit, 1e-9) if right else -1
		var typed_holds := Kept.NO_HOLDS.duplicate()
		if axis >= 0:
			# 0 or 90 is no size: the coordinate it leaves alone is the same as where the line comes from.
			var other := G.axis_of(plane.up if absf(G.dot(unit, plane.across)) > 0.5 else plane.across, 1e-6)
			if other >= 0:
				typed_holds[other] = Kept.plus(from.holds[other], 0.0)
		var words: String = "along " + G.AXIS_NAMES[axis] if axis >= 0 else "at %s°" % G.plain_number(G.acute(degrees), 3)
		var more := {"typed_holds": typed_holds, "axis": axis, "angle": NAN if right else G.acute(degrees)}
		if not is_nan(mode.length):
			return _plane_pick(plane, b, G.along(b, unit, mode.length), words, more.merged({"length": mode.length}))
		var stop := _stop(b, unit, maxf(0.0, a * G.dot(unit, plane.across) + u * G.dot(unit, plane.up)))
		return _plane_pick(plane, b, stop["at"], words + stop["why"], more.merged({"caught": stop["caught"], "levels": stop["levels"]}))

	func _plane_pick(plane: SketchPlane, b: PackedFloat64Array, at: PackedFloat64Array, why: String, more: Dictionary) -> Pick:
		## A place on `plane`. `more`: what goes into the Pick, and "straight" (it was caught by one of the plane's own directions) and "typed_holds".
		var along: int = more.get("axis", -1)
		if along < 0 and more.get("straight", false):
			along = G.axis_of(G.sub(at, b))
		var holds := Kept.NO_HOLDS.duplicate()
		if along >= 0:
			holds = _rail_holds(along)
		elif plane.at == null:
			holds[plane.axis] = from.holds[plane.axis]
		var typed_holds: Array = more.get("typed_holds", Kept.NO_HOLDS)
		for k in 3:
			if typed_holds[k] != null:
				holds[k] = typed_holds[k]
		var fields := more.duplicate()
		fields.erase("straight")
		fields.erase("typed_holds")
		return Pick.to(at, why, fields.merged({"holds": holds, "plane": plane if plane.at != null else null, "axis": along}, true))

	# What is kept.

	func finish(pick: Pick) -> RefCounted:
		var start_id := "" if from == null else from.start_id
		var start: Variant = null if start_id == "" else state.place_of(start_id)
		var at := pick.at
		var end_id := pick.caught.point_id if pick.caught != null and pick.caught.point_id != "" else state.point_at(at)
		if start != null and not walking and (end_id == start_id or G.same(at, start)):
			return Cannot.because(MOVE_FIRST)
		var base: PackedFloat64Array = from.base if from != null else at
		var along := G.axis_of(G.sub(at, base))
		# Measured from where the user is now, that is not from the start of a line.
		var indirect := from == null or from.walked or walking

		var over := ""
		if start != null and not walking:
			var covered := _covered(start, at)
			if covered[0] and covered[1] == "":
				return Cannot.because(PARTLY_THERE)
			over = covered[1]

		# A length is a size of the new line. After a walk, or with no new line, it is a distance along the axis from a point.
		var holds := pick.holds.duplicate()
		var typed := not is_nan(pick.length)
		var on_line := typed and not indirect and over == ""
		if typed and not on_line and pick.axis >= 0:
			holds[pick.axis] = Kept.plus(from.holds[pick.axis], at[pick.axis] - base[pick.axis])
		# Going to something that happens to be straight along an axis keeps that too, as closing a loop does in the 2D sketcher.
		if pick.caught != null and not indirect and along >= 0 and pick.holds == Kept.NO_HOLDS:
			holds = _rail_holds(along)

		# Between two points that are both there already, only a line straight along an axis, or a typed number, says anything new.
		if end_id != "" and (start == null or G.axis_of(G.sub(at, start)) < 0):
			for k in 3:
				if holds[k] != null and not holds[k]["typed"]:
					holds[k] = null

		var kept := Kept.new(state, at, start_id, end_id, over, mode.infer, mode.plane)
		if end_id == "" or over == "":
			kept.caught(pick.caught)
			kept.holds(holds)
			kept.plane(pick.plane, start)
			if on_line:
				kept.length(start, pick.length)
			if not is_nan(pick.angle) and not indirect and over == "" and mode.plane.axis >= 0:
				kept.slope(start, mode.plane.axis, pick.angle)
			if end_id == "":
				kept.holds(pick.levels)
			if pick.like != null and not indirect and over == "":
				kept.like(pick.like, pick.square, G.sub(at, base))

		var p := Proposal.new()
		p.words = _words(pick, start, end_id, over)
		p.end = at
		p.end_id = end_id
		p.relations = kept.relations()
		p.sizes = kept.sizes
		p.keeps = kept.words(start)
		p.off_point = pick.off
		p.over_line = over
		p.axis = along
		p.line_like = pick.like.line["id"] if pick.like != null else ""
		p.length = G.dist(at, base)
		if mode.plane != null and from != null:
			p.across = G.dot(G.sub(at, base), mode.plane.across)
			p.up = G.dot(G.sub(at, base), mode.plane.up)
			p.angle = G.acute(rad_to_deg(atan2(p.up, p.across)))
		p.holds = range(3).map(func(k: int) -> Variant: return Kept.hold(end_id) if end_id != "" else (holds[k] if holds[k] != null else pick.levels[k]))
		p.free = pick.free
		p.from_end = pick.caught.distance if pick.measured else NAN
		p.caught = pick.caught
		p.on_plane = pick.plane
		return p

	func _covered(start: PackedFloat64Array, end: PackedFloat64Array) -> Array:
		## Whether lines that are there already cover any of the way from `start` to `end`, and if they cover all of it the one that `end` is on ("" if not).
		var l := G.dist(start, end)
		var unit := G.unit(G.sub(end, start))
		var quick := G.vec(unit)
		var pieces := []
		for p in targets.pieces:
			var its := G.length(p.way)
			if p.line == null or its <= G.SAME_PLACE or quick.cross(p._b - p._a).length() > its * (1e-3 + 0.03 / minf(l, its)):
				continue # (an edge, no line at all, or clearly another way)
			# In one line: the ends of the shorter one are on the longer one.
			var apart := maxf(_off(p.a, start, unit), _off(p.b, start, unit)) if its < l else maxf(_off(start, p.a, G.unit(p.way)), _off(end, p.a, G.unit(p.way)))
			if apart > G.SAME_PLACE:
				continue
			var s := G.dot(G.sub(p.a, start), unit)
			var t := G.dot(G.sub(p.b, start), unit)
			var a := maxf(0.0, minf(s, t))
			var b := minf(l, maxf(s, t))
			if b - a > G.SAME_PLACE:
				pieces.append([a, b, p.line["id"]])
		if pieces.is_empty():
			return [false, ""]
		pieces.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
		var reached := 0.0
		var last := ""
		for one in pieces:
			if one[0] > reached + G.SAME_PLACE:
				return [true, ""]
			if one[1] > reached:
				reached = one[1]
				last = one[2]
		return [true, last if reached >= l - G.SAME_PLACE else ""]

	static func _off(p: PackedFloat64Array, on: PackedFloat64Array, unit: PackedFloat64Array) -> float:
		## How far `p` is from the endless line through `on` along `unit`.
		return G.length(G.cross(G.sub(p, on), unit))

	func _words(pick: Pick, start: Variant, end_id: String, over: String) -> String:
		if from == null:
			return pick.why
		if over != "":
			return "carry on %s: a line is already there" % pick.why
		if from.walked and not pick.why.begins_with("to "):
			var k := G.axis_of(G.sub(pick.at, start))
			return "line sloping to here" if k < 0 else "line along " + G.AXIS_NAMES[k]
		return "line " + pick.why
