extends SceneTree
## Headless, no network: whole frames of the 3D sketch drawn by its rules alone (scripts/design_table/sketch3d/drawing.gd), the ones of the flat app's
## client/test/sketch3d/frames_test.dart: a trestle, a table, a portal frame and a support platform. Each with the laser and with the tip of a controller, and with
## a server (tests/helpers/fake_sketch3d.gd) that answers at once and one that is two edits behind. The server refuses anything that is not true where the points are.
## Run: "$GODOT" --headless --path . --script res://tests/sketch3d_frames.gd

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Hand := preload("res://tests/helpers/sketch3d_hand.gd")
const X := [1, 0, 0]
const Y := [0, 1, 0]
const Z := [0, 0, 1]
const AWAY := [0, 0, -1]

var _wrong: Array = []


func _is(got: Variant, want: Variant, what: String) -> void:
	if got is PackedFloat64Array and G.dist(got, G.from(want)) <= 0.01 or not got is PackedFloat64Array and got == want:
		return
	_wrong.append("%s: %s, not %s" % [what, got, want])


func _initialize() -> void:
	for frame in ["_trestle", "_table", "_portal", "_platform"]:
		for tip in [false, true]:
			for late in [0, 2]:
				_wrong = []
				var h := Hand.new(null, tip, late)
				call(frame, h)
				h.answer()
				_is(h.refused, [], "refused")
				_is(h.server.dropped, [], "already so")
				_is(Hand.lines_of(h.server.state), Hand.lines_of(h.drawing.state), "what the server has")
				for w in _wrong:
					print("  | ", w)
				print("SMOKE the %s, by %s, %s: " % [frame.trim_prefix("_"), "tip" if tip else "laser", "answers late" if late else "answers at once"], _wrong.is_empty())
	quit()


func _trestle(h: Hand) -> void:
	var d := h.drawing
	d.toggle_plane(h.aim)
	_is(d.plane.name, "XY", "the plane that faces the user")
	h.towards([1, 2, 0])
	h.type("900")
	d.tab(h.aim)
	h.type("75")
	h.pull_trigger()
	var foot := 900.0 * cos(deg_to_rad(75))
	var high := 900.0 * sin(deg_to_rad(75))
	_is(d.base(), [foot, high, 0], "the top")
	# Down the other side: only the angle is typed, and it stops level with the first foot.
	h.at([2 * foot + 4, 5, 0])
	d.set_field(1)
	h.type("75")
	_is(h.says(), "line at 75°, level with a point", "the second leg")
	_is(h.keeps(), "Will keep: on the XY plane, level with the point, the angle", "the second leg keeps")
	h.pull_trigger()
	_is(d.base(), [2 * foot, 0, 0], "the other foot")
	h.pull_trigger()
	_is(d.is_drawing(), false, "a trigger on the spot finishes")
	_is(d.selection.size(), 2, "the run is selected")
	# The stretcher.
	var leg := G.unit(G.v(foot, high, 0))
	h.at(G.mul(leg, 310))
	h.type("300")
	_is(h.says(), "start 300 mm from the end of a line", "the stretcher")
	h.pull_trigger()
	_is(d.base(), G.mul(leg, 300), "the start of the stretcher")
	h.at([2 * foot - leg[0] * 300, leg[1] * 300, 0])
	_is(h.says(), "line along X, meets a line", "the stretcher ends")
	h.pull_trigger()
	h.finish()
	h.select_all()
	h.start_pull()
	h.towards(AWAY)
	h.type("1200")
	_is(h.says(), "pull 3 lines along Z", "the pull")
	h.pull_trigger()
	h.answer()
	var a := G.mul(leg, 300)
	var end := func(z: float) -> Array:
		return [[[0, 0, z], [foot, high, z]], [[foot, high, z], [2 * foot, 0, z]], [[a[0], a[1], z], [2 * foot - a[0], a[1], z]]]
	_is(Hand.lines_of(d.state), Hand.pieces(end.call(0.0) + end.call(-1200.0) + [[[foot, high, 0], [foot, high, -1200]]]), "the lines")
	_is(d.selection.size(), 7, "the copies are selected too")


func _table(h: Hand) -> void:
	var d := h.drawing
	h.draw(Y, "750")
	h.draw(X, "1200")
	h.at([1200, 6, 0])
	_is(h.says(), "line along Y, level with a point", "the second leg")
	_is(h.keeps(), "Will keep: along Y, level with the point", "the second leg keeps")
	h.pull_trigger()
	h.finish()
	h.start_pull()
	h.draw(AWAY, "600")
	h.answer()
	_is(d.state.lines.size(), 8, "lines after the pull")
	_is(d.selection.size(), 8, "selected after the pull")
	# Low rails, 150 up from the feet, all the way round.
	h.at([0, 160, 0])
	h.type("150")
	h.pull_trigger()
	for to in [[1200, 150, 0], [1200, 150, -600], [0, 150, -600]]:
		h.at(to)
		_is(h.says().ends_with("meets a line"), true, "a rail meets a leg (%s)" % h.says())
		h.pull_trigger()
		_is(d.base(), to, "the end of a rail")
	h.at([0, 150, 0])
	_is(h.says(), "line to an existing point", "the last rail")
	h.pull_trigger()
	_is(d.note, "Closed. The lines you just drew are selected.", "closed")
	_is(d.is_drawing(), false, "closing ends the run")
	_is(d.selection.size(), 4, "the rails are selected")
	h.answer()
	var all := []
	for y in [150, 750]:
		all.append_array([[[0, y, 0], [1200, y, 0]], [[1200, y, 0], [1200, y, -600]], [[1200, y, -600], [0, y, -600]], [[0, y, -600], [0, y, 0]]])
	for foot in [[0, 0], [1200, 0], [1200, -600], [0, -600]]:
		all.append([[foot[0], 0, foot[1]], [foot[0], 750, foot[1]]])
	_is(Hand.lines_of(d.state), Hand.pieces(all), "the lines")


func _portal(h: Hand) -> void:
	var d := h.drawing
	h.draw(Y, "4000")
	# A rafter from two plain numbers.
	h.towards(X)
	h.type("6000")
	h.walk()
	_is(d.walked().size(), 1, "one walk")
	h.towards(Y)
	h.type("1500")
	_is(h.says(), "line sloping to here", "the rafter")
	_is(h.keeps(), "Will keep: on the XY plane, the distance", "the rafter keeps")
	h.pull_trigger()
	_is(d.base(), [6000, 5500, 0], "the ridge")
	h.towards(X)
	h.type("6000")
	h.walk()
	h.at([12000, 4010, 0])
	_is(h.keeps(), "Will keep: on the XY plane, level with the point, the distance", "the second rafter keeps")
	h.pull_trigger()
	h.at([12000, 20, 0])
	h.pull_trigger()
	h.finish()
	_is(d.selection.size(), 4, "the run is selected")
	h.start_pull()
	d.set_copies(4)
	h.draw(AWAY, "5000")
	h.answer()
	var frame := [[0, 0], [0, 4000], [6000, 5500], [12000, 4000], [12000, 0]]
	var all := []
	for n in 5:
		for i in 4:
			all.append([[frame[i][0], frame[i][1], -5000 * n], [frame[i + 1][0], frame[i + 1][1], -5000 * n]])
	for n in 4:
		for p in frame.slice(1, 4):
			all.append([[p[0], p[1], -5000 * n], [p[0], p[1], -5000 * (n + 1)]])
	_is(d.state.lines.size(), 32, "how many lines")
	_is(Hand.lines_of(d.state), Hand.pieces(all), "the lines")


func _platform(h: Hand) -> void:
	h.draw(Y, "2500")
	h.draw(X, "3000")
	h.at([3000, 10, 0])
	h.pull_trigger()
	h.finish()
	h.start_pull()
	h.draw(AWAY, "2000")
	h.answer()
	# Two joists, a third of the way from each end.
	for x in [1000, 2000]:
		h.at([x, 2500, 0])
		h.type("1000")
		h.pull_trigger()
		h.at([x, 2500, -2000])
		h.pull_trigger()
		h.finish()
	# Knee braces, 500 along the leg and 500 along the rail.
	for z in [0, -2000]:
		for leg in [[0, 1], [3000, -1]]:
			h.at([leg[0], 2050, z])
			h.type("500")
			h.pull_trigger()
			_is(h.drawing.base(), [leg[0], 2000, z], "the foot of a brace")
			h.at([leg[0] + leg[1] * 450, 2500, z])
			h.type("500")
			_is(h.says(), "line to 500 mm from the end of a line", "a brace")
			_is(h.keeps(), "Will keep: on that line, the distance", "a brace keeps")
			h.pull_trigger()
			h.finish()
	h.answer()
	var all := []
	for z in [0, -2000]:
		all.append_array([[[0, 0, z], [0, 2500, z]], [[3000, 0, z], [3000, 2500, z]], [[0, 2500, z], [3000, 2500, z]], [[0, 2000, z], [500, 2500, z]], [[3000, 2000, z], [2500, 2500, z]]])
	for x in [0, 1000, 2000, 3000]:
		all.append([[x, 2500, 0], [x, 2500, -2000]])
	_is(Hand.lines_of(h.drawing.state), Hand.pieces(all), "the lines")
