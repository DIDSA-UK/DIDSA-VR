extends RefCounted
## The round corners of a 3D sketch, as the server makes them. As DIDSA-CAD's client/lib/sketch3d/bends.dart.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")


static func corner_lines(state: State, point_id: String) -> Array:
	## The two lines that meet at a point, or [] when there are more, or fewer, or when they run straight on: only such a corner can be bent.
	var at := state.lines.filter(func(l: Dictionary) -> bool: return l["a"] == point_id or l["b"] == point_id)
	return at if at.size() == 2 and not is_nan(_half_angle(state, point_id, at)) else []


static func _way(state: State, corner: String, l: Dictionary) -> PackedFloat64Array:
	return G.sub(state.place_of(l["b"] if l["a"] == corner else l["a"]), state.place_of(corner))


static func _half_angle(state: State, corner: String, two: Array) -> float:
	## Half the angle between two lines at `corner`. NAN when there is none to bend.
	var u := _way(state, corner, two[0])
	var v := _way(state, corner, two[1])
	var half := atan2(G.length(G.cross(u, v)), G.dot(u, v)) / 2.0
	return NAN if half < 1e-6 or half > PI / 2.0 - 1e-6 else half


static func bend_radius(state: State, point_id: String) -> float:
	## NAN when there is no bend.
	for b in state.bends:
		if b["point_id"] == point_id:
			return b["radius"]
	return NAN


static func largest_bend(state: State, point_id: String) -> float:
	## The largest radius there is room for, beside the bends at the other ends of its lines. NAN when it is not a corner to bend.
	var lines := corner_lines(state, point_id)
	if lines.is_empty():
		return NAN
	var room := INF
	for l in lines:
		room = minf(room, G.length(_way(state, point_id, l)) - _tangent(state, l["b"] if l["a"] == point_id else l["a"]))
	return maxf(room, 0.0) * tan(_half_angle(state, point_id, lines))


static func _tangent(state: State, point_id: String) -> float:
	## How far from the corner its bend begins, on both lines. 0 without a bend.
	var r := bend_radius(state, point_id)
	var lines := [] if is_nan(r) else corner_lines(state, point_id)
	return 0.0 if lines.is_empty() else r / tan(_half_angle(state, point_id, lines))


static func round_corner(state: State, point_id: String, radius: float) -> Dictionary:
	## The arc of `radius` at a corner: {point_id, radius, lines, centre, arc}, or {} when it can not be there. arc: from the first line to the second, an odd
	## number of places, so one is its middle.
	var lines := corner_lines(state, point_id)
	if lines.is_empty() or not radius > 0.0:
		return {}
	var corner: PackedFloat64Array = state.place_of(point_id)
	var half := _half_angle(state, point_id, lines)
	var back := radius / tan(half)
	var u := G.unit(_way(state, point_id, lines[0]))
	var v := G.unit(_way(state, point_id, lines[1]))
	var centre := G.along(corner, G.unit(G.add(u, v)), radius / sin(half))
	var from := G.sub(G.along(corner, u, back), centre)
	var to := G.sub(G.along(corner, v, back), centre)
	var turn := PI - 2.0 * half
	var steps := 2 * maxi(2, ceili(turn / (PI / 16.0)))
	var arc := []
	for i in steps + 1:
		var share := float(i) / steps
		arc.append(G.along(G.along(centre, from, sin(turn * (1.0 - share)) / sin(turn)), to, sin(turn * share) / sin(turn)))
	return {"point_id": point_id, "radius": radius, "lines": lines, "centre": centre, "arc": arc}


static func round_corners(state: State) -> Array:
	## The bends that are made. One that has no room, or whose corner is no longer one, is left out, as the server does. So is one between a line and a construction
	## line: nothing that uses the sketch gets that arc. It still takes its room.
	var used := {}
	var made := []
	for b in state.bends:
		var round := round_corner(state, b["point_id"], b["radius"])
		if round.is_empty():
			continue
		var back := _tangent(state, b["point_id"])
		if round["lines"].any(func(l: Dictionary) -> bool: return used.get(l["id"], 0.0) + back > G.length(_way(state, b["point_id"], l)) + G.SAME_PLACE):
			continue
		for l in round["lines"]:
			used[l["id"]] = used.get(l["id"], 0.0) + back
		if not round["lines"].any(func(l: Dictionary) -> bool: return l.get("construction", false)):
			made.append(round)
	return made


static func bent_lines(state: State, corners: Array) -> Dictionary:
	## The lines that end in one of `corners` (round_corners), by id, as they are drawn from their `a` to their `b`: each with half of the arc.
	var ends := {} # line id -> {point id -> the places from the middle of the arc out to the line}
	for c in corners:
		var arc: Array = c["arc"]
		@warning_ignore("integer_division")
		var n := arc.size() / 2
		var first := arc.slice(0, n + 1)
		first.reverse()
		ends.get_or_add(c["lines"][0]["id"], {})[c["point_id"]] = first
		ends.get_or_add(c["lines"][1]["id"], {})[c["point_id"]] = arc.slice(n)
	var out := {}
	for id in ends:
		var l: Dictionary = state.line(id)
		var at_b: Array = ends[id].get(l["b"], [state.place_of(l["b"])]).duplicate()
		at_b.reverse()
		out[id] = ends[id].get(l["a"], [state.place_of(l["a"])]) + at_b
	return out
