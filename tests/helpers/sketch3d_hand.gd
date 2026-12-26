extends RefCounted
## A user of the 3D sketch without a scene, for the sketch3d tests: a hand that points at places with a laser, or with the tip of a controller, a sketch shown so
## large that it is about 24 reaches wide, and a server (fake_sketch3d.gd) that may answer late. After an action the hand goes to where it ended.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const Preview := preload("res://scripts/design_table/sketch3d/preview.gd")
const FakeSketch := preload("res://tests/helpers/fake_sketch3d.gd")
const LOOKING := [-0.34, -0.38, -0.86] ## from above and a little to the right

var drawing: Drawing
var server: FakeSketch
var with_tip := false
var late := 0 ## how many edits may be on their way before the first is answered
var edits: Array = [] ## every edit there was
var refused: Array = [] ## what the server refused: nothing, in these tests
var aim: Aim
var _sent: Array = []


func _init(state: State = null, tip := false, answers_late := 0) -> void:
	with_tip = tip
	late = answers_late
	server = FakeSketch.new(state)
	drawing = Drawing.new(state, ids())
	aim = aim_to(drawing.about())


static func ids() -> Callable:
	## Ids to count on: n0, n1 and so on.
	var n := [-1]
	return func() -> String:
		n[0] += 1
		return "n%d" % n[0]


static func loose(points: Dictionary, lines: Array = []) -> State:
	## Points that nothing holds, and lines between them, named after their ends.
	return State.from_json({
		"points": points.keys().map(func(id: String) -> Dictionary: return {"id": id, "x": points[id][0], "y": points[id][1], "z": points[id][2]}),
		"lines": lines.map(func(l: Array) -> Dictionary: return {"id": l[0] + l[1], "a": l[0], "b": l[1], "construction": false}),
	})


static func portal() -> State:
	## Two legs of 400 and a beam of 600, on the ground at the origin: `left`, `beam`, `right`. The feet are the origin and `d`.
	var same := func(id: String, a: String, b: String, axes: String) -> Dictionary:
		return {"id": id, "kind": "same", "points": [a, b], "lines": [], "axes": axes, "part": null, "inferred": true}
	var long := func(id: String, line: String, value: float) -> Dictionary:
		return {"id": id, "kind": "length", "points": [], "lines": [line], "axis": "", "plane": "", "part": null, "value": value, "label": null}
	var line := func(id: String, a: String, b: String) -> Dictionary: return {"id": id, "a": a, "b": b, "construction": false}
	return State.from_json({
		"points": [{"id": "b", "x": 0.0, "y": 400.0, "z": 0.0}, {"id": "c", "x": 600.0, "y": 400.0, "z": 0.0}, {"id": "d", "x": 600.0, "y": 0.0, "z": 0.0}],
		"lines": [line.call("left", "origin", "b"), line.call("beam", "b", "c"), line.call("right", "c", "d")],
		"bends": [],
		"relations": [same.call("up1", "origin", "b", "xz"), same.call("level", "b", "c", "yz"), same.call("up2", "c", "d", "xz")],
		"sizes": [long.call("high", "left", 400.0), long.call("span", "beam", 600.0)],
	})


func aim_to(p: Variant) -> Aim:
	## The aim at `p`, for how large the sketch is shown.
	var low := Vector3.ZERO
	var high := Vector3.ZERO
	for at in drawing.state.places().values() + [drawing.about()]:
		low = low.min(G.vec(at))
		high = high.max(G.vec(at))
	var wide := maxf((high - low).length(), 1000.0)
	var reach := wide / 24.0
	if with_tip:
		return Aim.tip(p, reach, LOOKING, [1, 0, 0], [0, 1, 0])
	var hand := G.along(G.from(((low + high) / 2.0)), G.unit(G.from(LOOKING)), -4.0 * wide)
	return Aim.ray(hand, G.sub(G.from(p), hand), [1, 0, 0], [0, 1, 0], 0.0, reach / (4.0 * wide))


func at(p: Variant) -> void:
	## Points at a place.
	aim = aim_to(p)
	drawing.moved(aim)


func towards(way: Variant, reaches := 3.75) -> void:
	## Points from where the drawing is the way `way` looks.
	var from := drawing.about()
	var there := aim_to(from)
	var unit := G.unit(G.from(way))
	at(G.along(from, unit, reaches * there.reach_at(from) / G.length(there.seen(unit))))


func type(digits: String) -> void:
	for k in digits:
		drawing.key(k, aim)


func says() -> String:
	return drawing.say(drawing.proposal(aim), aim).trim_prefix("Pull the trigger: ")


func keeps() -> String:
	var next := drawing.proposal(aim)
	return drawing.keeps(next) if drawing.is_drawing() else drawing.makes(next)


func pull_trigger() -> void:
	send(drawing.trigger(aim))


func draw(way: Variant, digits := "") -> void:
	towards(way)
	type(digits)
	pull_trigger()


func walk() -> void:
	drawing.walk(aim)
	aim = aim_to(drawing.about())


func finish() -> void:
	send(drawing.finish())


func start_pull() -> void:
	send(drawing.start_pull(aim))


func send(edit: Drawing.Edit) -> void:
	if edit != null:
		edits.append(edit)
		_sent.append(edit)
	answer(late)
	aim = aim_to(drawing.about())


func answer(left := 0) -> void:
	while _sent.size() > left:
		var edit: Drawing.Edit = _sent.pop_front()
		var made := server.edit(edit.steps)
		if made.has("type"):
			refused.append(made)
			drawing.refused(edit, str(made))
			return
		var ids := []
		for step in made:
			ids.append_array(made[step])
		drawing.accepted(edit, server.state, ids)


func undo() -> void:
	var edit: Drawing.Edit = edits.pop_back()
	_sent.erase(edit)
	drawing.undo(edit)
	if drawing.waiting() == 0:
		server.state = drawing.state
	aim = aim_to(drawing.about())


func select_all() -> void:
	drawing.selection = drawing.state.lines.map(func(l: Dictionary) -> String: return l["id"])


static func piece(a: Variant, b: Variant) -> String:
	var one := func(p: Variant) -> String: return " ".join(Array(G.from(p)).map(func(v: float) -> String: return "%.1f" % (0.0 if absf(v) < 0.05 else v)))
	var ends := [one.call(a), one.call(b)]
	ends.sort()
	return " to ".join(ends)


static func pieces(all: Array) -> Array:
	## [[from, to]] as texts, to compare.
	var out := all.map(func(p: Array) -> String: return piece(p[0], p[1]))
	out.sort()
	return out


static func lines_of(state: State) -> Array:
	return pieces(state.lines.map(state.ends_of))
