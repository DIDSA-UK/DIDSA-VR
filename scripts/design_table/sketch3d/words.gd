extends RefCounted
## 3D sketch: the names of relations and sizes for the user, what a size is now, and what the server's refusals and warnings mean. As DIDSA-CAD's
## client/lib/sketch3d/things.dart and client/lib/api/sketch_3d_api.dart.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")

const SLOPE_AXES := {"front": [0, 1], "right": [2, 1], "top": [0, 2]} ## the level direction and the other one of each plane a `slope` can be measured in
const REFUSALS := ["invalid_step", "collapses_line", "already_implied", "cannot_solve", "sketch_too_large", "depends_on_this_feature"]
const REASONS := {
	"line_over_line": "There is a line there already",
	"same_ends": "A line needs two different ends",
	"out_of_range": "That number is too large or too small",
	"not_a_number": "That is not a number",
	"bend_too_short": "The lines are too short for that radius",
	"bend_corner": "Only a corner where exactly two lines meet can be bent",
	"reference_not_upstream": "The sketch can only follow what was there before it",
	"lost_reference": "That is not in the part at this point of its history",
	"not_flat": "That face is not flat",
	"not_round": "That edge is not round",
	"not_straight": "That edge is not straight",
}


static func refusal(detail: Dictionary) -> String:
	## Why the server refused, for the user. `detail`: of its 422.
	match detail.get("type"):
		"invalid_step":
			if detail.get("reason") == "use_relation":
				return "A size can not be 0. Use a relation instead"
			return REASONS.get(detail.get("reason"), "The server can not do that: %s" % (detail["reason"] if detail.get("reason") != null else "the step is not valid"))
		"collapses_line":
			return "That would make a line vanish"
		"already_implied":
			return "The sketch already fixes that"
		"cannot_solve":
			return "No way was found to fit that in. Try it in smaller steps" if list(detail, "blamed").is_empty() else "That does not fit the other sizes and relations"
		"sketch_too_large":
			return "A 3D sketch can have 1,000 lines at most"
		"depends_on_this_feature":
			return "The sketch can not follow something that is built from it"
	return "The server refused it"


static func warning(w: Dictionary) -> String:
	## Something the server says about a sketch it did solve, or could not solve after the part changed.
	match w.get("type"):
		"lost_reference":
			return "Something of the part that this sketch follows is gone. The sketch stays where it was"
		"cannot_solve":
			if w.get("line_id") != null:
				return "The sketch no longer fits the part: a line would vanish"
			return "The sketch can not be solved. It stays as it was" if list(w, "blamed").is_empty() else "Some sizes and relations no longer fit together"
		"bend_corner":
			return "A bend is left out: exactly two lines must meet at its corner"
		"bend_too_short":
			return "A bend is left out: a line at its corner is too short for the radius"
		"bend_removed":
			return "A bend was taken off: it is no corner of two lines any more"
		"relation_narrowed":
			return "A relation now holds less, because a size already gives the rest"
	return "The server has a remark about this sketch (%s)" % w.get("type")


static func list(of: Dictionary, key: String) -> Array:
	## An Array, also when there is null or nothing.
	return of[key] if of.get(key) is Array else []


static func _fixed_plane(one: Dictionary) -> String:
	## "XY", "YZ" or "XZ" when it is about one of the app's own planes, else "".
	var part: Variant = one.get("part")
	var plane: Variant = part.get("plane") if part is Dictionary else null
	return plane["fixed_plane"] if plane is Dictionary and plane.get("fixed_plane") != null else ""


static func relation(state: State, r: Dictionary) -> String:
	## "Along X", "Parallel": what a relation says.
	var points := list(r, "points")
	var on_part: Variant = r.get("part")
	var plane := "the %s plane" % _fixed_plane(r) if _fixed_plane(r) != "" else "a plane of the part"
	match r["kind"]:
		"same":
			return _same(state, points, G.axes_in(r.get("axes", "")))
		"on_line":
			return "On a line"
		"middle":
			return "Halfway between two points" if list(r, "lines").is_empty() else "On the middle of a line"
		"parallel":
			return "Parallel"
		"square":
			return "Square"
		"in_line":
			return "In one line"
		"equal":
			return "Equal length"
		"in_plane":
			return "On " + plane
		"beside":
			return "Parallel to " + plane
		"square_to":
			return "Square to " + plane
		"on_edge":
			return "On an edge of the part"
		"follow":
			if on_part is Dictionary and on_part.get("vertex") != null:
				return "On a corner of the part"
			return "On the centre of a round edge" if on_part is Dictionary and on_part.get("circle_centre") != null else "On the middle of an edge"
		"pinned":
			return "Pinned"
		"mirror":
			return "Mirrored along " + str(r.get("axes", "")).to_upper()
	return str(r["kind"])


static func _same(state: State, points: Array, axes: Array) -> String:
	var with_origin := points.has(State.ORIGIN)
	if axes.size() == 3:
		return "On the origin" if with_origin else "Joined"
	if axes.is_empty() or points.size() != 2:
		return "Same place"
	var is_line: bool = state.line_between(points[0], points[1]) != null
	if axes.size() == 2:
		return ("Along " if is_line else "In line along ") + G.AXIS_NAMES[3 - axes[0] - axes[1]]
	var plane := "the %s plane" % G.PLANE_WORDS[axes[0]]
	if is_line:
		var there := points.all(func(id: String) -> bool: return absf(state.place_of(id)[axes[0]]) <= G.SAME_PLACE)
		return ("On " if there else "Parallel to ") + plane
	return "On " + plane if with_origin else "Same " + G.AXIS_NAMES[axes[0]]


static func size_name(z: Dictionary) -> String:
	## "Length", "Slope on XY": what a size is of.
	match z["kind"]:
		"length":
			return "Length"
		"along":
			var axis := str(z.get("axis", "")).to_upper()
			return axis + " from the origin" if list(z, "points").has(State.ORIGIN) else "Distance along " + axis
		"slope":
			var n := G.PLANE_NAMES.find(z.get("plane", ""))
			return "Slope on " + (G.PLANE_WORDS[n] if n >= 0 else str(z.get("plane", "")))
		"angle":
			return "Angle"
		"to_line":
			return "Distance to a line"
		"to_plane":
			return "Distance to " + ("the %s plane" % _fixed_plane(z) if _fixed_plane(z) != "" else "the part")
	return str(z["kind"])


static func is_angle(z: Dictionary) -> bool:
	return z["kind"] == "slope" or z["kind"] == "angle"


static func size(z: Dictionary) -> String:
	## "Length, 600 mm", "Slope on XY, 30°".
	return "%s, %s%s" % [size_name(z), G.plain_number(z["value"], 2), "°" if is_angle(z) else " mm"]


static func measured(state: State, z: Dictionary) -> float:
	## What `z` would be where the points are now, or NAN when only the server can tell.
	var points: Array = list(z, "points").map(state.place_of)
	var lines: Array = list(z, "lines").map(state.line)
	if points.has(null) or lines.has(null):
		return NAN
	match z["kind"]:
		"length":
			var ends := state.ends_of(lines[0])
			return G.dist(ends[0], ends[1])
		"along":
			var k := G.AXIS_KEYS.find(z["axis"])
			return absf(points[1][k] - points[0][k])
		"slope":
			var ends := state.ends_of(lines[0])
			var d := G.sub(ends[1], ends[0])
			var axes: Array = SLOPE_AXES[z["plane"]]
			return rad_to_deg(atan2(absf(d[axes[1]]), absf(d[axes[0]])))
		"angle":
			var two := outward(lines[0], lines[1])
			var d := G.sub(state.place_of(two[0][1]), state.place_of(two[0][0]))
			var e := G.sub(state.place_of(two[1][1]), state.place_of(two[1][0]))
			return rad_to_deg(atan2(G.length(G.cross(d, e)), G.dot(d, e)))
		"to_line":
			var ends := state.ends_of(lines[0])
			return G.length(G.cross(G.sub(points[0], ends[0]), G.unit(G.sub(ends[1], ends[0]))))
		"to_plane":
			var k := G.PLANE_WORDS.find(_fixed_plane(z))
			return absf(points[0][k]) if k >= 0 else NAN
	return NAN


static func outward(one: Dictionary, two: Dictionary) -> Array:
	## Both lines as [from, to] for the angle between them: away from a corner they share, or each from `a` to `b`. As the server does.
	for corner in [one["a"], one["b"]]:
		if corner == two["a"] or corner == two["b"]:
			return [[corner, one["b"] if corner == one["a"] else one["a"]], [corner, two["b"] if corner == two["a"] else two["a"]]]
	return [[one["a"], one["b"]], [two["a"], two["b"]]]


static func _can_hold(state: State, l: Dictionary, axis: int) -> bool:
	## Whether the ends of `l` can also share `axis`: not when they do already, nor when that would put them together.
	var now := range(3).filter(func(k: int) -> bool: return state.fixed().shared(k, l["a"], l["b"]))
	return not now.has(axis) and now.size() < 2


static func relation_instead(state: State, z: Dictionary, value: float) -> Dictionary:
	## The relation that means the same as a size of 0 (or a slope of 90, or an angle of 180), which the server does not take. {} for a length: a line can not
	## have none.
	match z["kind"]:
		"along":
			var l: Variant = state.line_between(z["points"][0], z["points"][1])
			return {} if l != null and not _can_hold(state, l, G.AXIS_KEYS.find(z["axis"])) else Steps.relation("same", z["points"], [], z["axis"])
		"slope":
			var l: Variant = state.line(z["lines"][0])
			if l == null or not SLOPE_AXES.has(z["plane"]):
				return {}
			var k: int = SLOPE_AXES[z["plane"]][1 if value < 45.0 else 0]
			return Steps.relation("same", [l["a"], l["b"]], [], G.AXIS_KEYS[k]) if _can_hold(state, l, k) else {}
		"angle":
			var one: Variant = state.line(z["lines"][0])
			var two: Variant = state.line(z["lines"][1])
			if one == null or two == null:
				return {}
			var meet: bool = [two["a"], two["b"]].has(one["a"]) or [two["a"], two["b"]].has(one["b"])
			return Steps.relation("in_line" if meet else "parallel", [], z["lines"])
		"to_line":
			return Steps.relation("on_line", z["points"], z["lines"])
		"to_plane":
			return Steps.relation("in_plane", z["points"], [], "", z["part"])
	return {}
