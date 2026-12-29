extends SceneTree
## Headless, no network: a run of the 3D sketch and its tools, step by step (scripts/design_table/sketch3d/drawing.gd), after the flat app's drawing_test.dart and
## copies_test.dart: walk and start here, closing, going back over lines, planes, the point off the plane, digits, Snap and Infer, what an answer, a refusal and an
## undo do to a run, Pull, Mirror, Box frame, Split and Bend with their previews, and that every sentence it can say is one of the app's with "Pull the trigger"
## for "Tap". Also: fields and kinds nobody knows come back as they were, and a sketch of 1,000 lines is quick enough.
## Run: "$GODOT" --headless --path . --script res://tests/sketch3d_drawing.gd

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const Bends := preload("res://scripts/design_table/sketch3d/bends.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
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
	for t in [_runs, _going_back, _walks, _planes, _off_the_plane, _digits, _switches, _answers, _undoing, _pull_and_mirror, _box, _split, _bend, _unknown, _sentences, _quick]:
		_wrong = []
		t.call()
		for w in _wrong:
			print("  | ", w)
		print("SMOKE %s: " % t.get_method().trim_prefix("_").replace("_", " "), _wrong.is_empty())
	quit()


func _runs() -> void:
	var h := Hand.new(Hand.loose({"a": [800, 200, -500], "b": [1500, 900, 300], "c": [300, 1400, -900], "d": [2000, 300, 700]}))
	h.at([0, 0, 0])
	h.pull_trigger()
	h.drawing.set_plane(SketchPlane.named("XY"))
	for p in ["a", "b", "c", "d"]:
		h.at(h.drawing.state.place_of(p))
		_is(h.says(), "line to a point off the plane", "a chain")
		_is(h.keeps(), "Will keep: joined", "a chain keeps")
		h.pull_trigger()
		_is(h.drawing.plane_at(), h.drawing.state.place_of(p), "the plane goes along")
	h.pull_trigger()
	_is(h.drawing.selection.size(), 4, "the chain is one run")

	h = Hand.new()
	h.draw(X, "1000")
	_is(h.edits[0].steps, [
		{"op": "add_point", "id": "n0", "x": 1000.0, "y": 0.0, "z": 0.0},
		{"op": "add_line", "id": "n1", "a": "origin", "b": "n0", "construction": false},
		{"op": "add_relation", "id": "n2", "kind": "same", "points": ["origin", "n0"], "lines": [], "axes": "yz", "part": null, "inferred": true},
		{"op": "add_size", "id": "n3", "kind": "length", "points": [], "lines": ["n1"], "axis": "", "plane": "", "part": null, "value": 1000.0, "label": null},
	], "the steps of one line")
	h.draw(Y, "800")
	h.at([0, 0, 0])
	h.pull_trigger()
	_is(h.drawing.note, "Closed. The lines you just drew are selected.", "closed")
	_is(h.drawing.selection.size(), 3, "a triangle")
	# A start with no line drawn from it is taken away.
	h.at([400, 0, 0])
	h.pull_trigger()
	_is(h.server.state.points.size(), 3, "a start on a line")
	h.pull_trigger()
	_is([h.server.state.points.size(), h.server.state.relations.size(), h.drawing.is_drawing()], [2, 2, false], "and nothing came of it")
	# An axis lock lasts one line.
	h = Hand.new()
	h.drawing.set_lock(1)
	h.towards([1, 0.5, 0])
	_is(h.says(), "line along Y", "locked")
	h.pull_trigger()
	_is(h.drawing.lock, -1, "the lock after the line")
	_is(h.refused, [], "refused")


func _going_back() -> void:
	var h := Hand.new()
	h.draw(X, "1000")
	h.at([0, 0, 0])
	_is(h.says(), "carry on to the origin: a line is already there", "back")
	h.pull_trigger()
	_is([h.drawing.state.lines.size(), h.drawing.is_drawing(), h.drawing.note], [1, true, ""], "back closes nothing")
	h.towards(X)
	h.type("1500")
	_is(h.says(), "A line is already there part of the way. Go to its end first", "over part of a line")
	h.pull_trigger()
	_is(h.drawing.state.lines.size(), 1, "no line over a line")
	# A distance to a point that is there is kept when nothing fixes it.
	h = Hand.new(Hand.loose({"a": [0, 200, 0], "b": [0, 1200, 0]}, [["a", "b"]]))
	h.at([0, 500, 0])
	h.type("1000")
	h.pull_trigger()
	_is([h.drawing.start_id(), h.drawing.state.sizes[0]["value"]], ["b", 1000.0], "typed to the other end")
	# Two points in one place: no line of no length.
	h = Hand.new(Hand.loose({"a": [500, 0, 0], "b": [500, 0, 0], "c": [500, 800, 0]}, [["b", "c"]]))
	h.at([500, 800, 0])
	h.pull_trigger()
	h.at([500, 0, 0])
	h.pull_trigger()
	h.towards(X)
	h.walk()
	h.at([500, 0, 0])
	h.pull_trigger()
	_is([h.drawing.note, h.drawing.state.lines.size()], ["Move in a direction first", 1], "a line of no length")


func _walks() -> void:
	var h := Hand.new()
	var d := h.drawing
	h.towards(X)
	h.type("1000")
	h.walk()
	h.towards(AWAY)
	h.type("600")
	h.walk()
	_is([d.walked().size(), h.edits.size(), d.has_walked()], [2, 0, true], "walks send nothing")
	h.send(d.start_here())
	_is(d.walked(), [], "after start here")
	h.draw(Y, "700")
	h.finish()
	_is(Hand.lines_of(d.state), Hand.pieces([[[1000, 0, -600], [1000, 700, -600]]]), "a leg away from the origin")
	_is(h.server.answer("s")["freedoms"], 0.0, "nothing of it is free")
	var sizes := d.state.sizes.map(func(z: Dictionary) -> String: return "%s%s %d" % [z["kind"], z["axis"], z["value"]])
	sizes.sort()
	_is(sizes, ["alongx 1000", "alongz 600", "length 700"], "its sizes")

	# A point the next start is measured from stays when the run ends.
	h = Hand.new()
	h.draw(Y, "1000")
	h.finish()
	h.at([0, 400, 0])
	h.pull_trigger()
	h.towards(X)
	h.type("500")
	h.walk()
	h.send(h.drawing.start_here())
	h.draw(X, "300")
	h.finish()
	_is([h.drawing.state.points.size(), h.drawing.state.sizes.filter(func(z: Dictionary) -> bool: return z["kind"] == "along").size()], [4, 1], "measured from a point on a line")

	# To the middle of a line: it stays on the middle, unless that is somewhere else by then.
	for longer in [false, true]:
		h = Hand.new()
		h.draw(X, "1000")
		h.finish()
		h.at([0, 0, 0])
		h.pull_trigger()
		h.at([500, 0, 0])
		h.walk()
		if longer:
			h.drawing.replaced(h.drawing.state.moved({h.drawing.state.points[0]["id"]: G.v(1500, 0, 0)}))
		var edit := h.drawing.start_here()
		_is(edit.steps.any(func(s: Dictionary) -> bool: return s.get("kind") == "middle"), not longer, "on the middle")
		_is(h.drawing.base(), [500, 0, 0], "starts there")

	# Onto a point: what follows is measured from that one.
	h = Hand.new(Hand.loose({"a": [900, 300, -400]}))
	h.at([0, 0, 0])
	h.pull_trigger()
	h.at([900, 300, -400])
	h.walk()
	h.towards(Y)
	h.type("500")
	_is(h.keeps(), "Will keep: in line with the point, the distance", "after a walk to a point")
	h.pull_trigger()
	_is([h.drawing.state.relations[0]["points"][0], h.drawing.state.sizes[0]["points"][0]], ["a", "a"], "from the point")

	# A walk goes with the point it is measured from.
	h = Hand.new()
	h.draw(X, "1000")
	h.towards(X)
	h.type("500")
	h.walk()
	h.drawing.replaced(h.drawing.state.moved({"n0": G.v(1400, 0, 0)}))
	_is(h.drawing.base(), [1900, 0, 0], "the walk went along")
	_is(h.drawing.walked()[0][0], [1400, 0, 0], "from its start")
	h.drawing.replaced(State.new())
	_is([h.drawing.start_id(), h.drawing.walked()], ["origin", []], "from the origin again in an empty sketch")


func _planes() -> void:
	var h := Hand.new()
	var d := h.drawing
	var seen := []
	for i in 5:
		d.tab(h.aim)
		seen.append("" if d.plane == null else d.plane.name)
	_is(seen, ["XY", "YZ", "XZ", "", "XY"], "round the planes")
	h.towards([1, 1, 0])
	h.type("5")
	d.tab(h.aim)
	_is([d.field(), d.plane.name], [1, "XY"], "Tab with digits")

	# After a Pull the plane is still where the user was drawing, so the front of the frame can be drawn on.
	h = Hand.new()
	d = h.drawing
	d.set_plane(SketchPlane.named("XY"))
	h.draw(Y, "1000")
	h.draw(X, "800")
	h.finish()
	h.start_pull()
	d.set_copies(3)
	h.draw(AWAY, "900")
	_is([d.plane.name, d.plane_at()[2]], ["XY", 0.0], "after a pull")
	h.at([330, 250, 0])
	_is(h.says(), "Pull or Mirror these, or pull the trigger to start here", "a free place on the plane")
	h.pull_trigger()
	_is([d.base()[2], d.state.relations.back()["axes"]], [0.0, "z"], "starts on the plane")

	# A flat face is drawn on where it is; between runs it goes with the drawing.
	h = Hand.new()
	d = h.drawing
	var ref := {"face_ref": {"body_id": "b", "shape_type": "face", "index": 3}}
	h.server.know_plane(ref, [0, 0, 250], Z)
	h.draw(X, "1000")
	h.finish()
	d.set_plane(SketchPlane.picked([0, 0, 250], Z, ref))
	_is(d.plane_at(), [0, 0, 250], "the face")
	h.at([300, 400, 250])
	h.pull_trigger()
	_is([d.base()[2], d.state.relations.back()["kind"], d.state.relations.back()["part"]], [250.0, "in_plane", {"plane": ref}], "a start on the face")
	h.pull_trigger()
	_is([d.is_drawing(), d.plane_at()[2]], [false, 250.0], "a start that came to nothing")
	d.set_plane(SketchPlane.named("XY"))
	_is(d.plane_at(), [1000, 0, 0], "XY is where the user was drawing")
	_is(h.refused, [], "refused")


func _off_the_plane() -> void:
	var h := Hand.new(Hand.loose({"a": [900, 500, -400], "b": [200, 1200, -700]}))
	var d := h.drawing
	var other := func() -> String: return d.other_words(d.proposal(h.aim))
	h.at([0, 0, 0])
	h.pull_trigger()
	_is(other.call(), "", "no such choice")
	d.set_plane(SketchPlane.named("XY"))
	h.at([900, 500, -400])
	_is(other.call(), "Stay on the plane", "the choice")
	d.toggle_other()
	_is([h.says(), other.call()], ["line in line with a point off the plane", "Go to the point"], "stays on the plane")
	h.at([500, 800, -500]) # (on the way there)
	h.at([200, 1200, -700])
	_is(h.says(), "line to a point off the plane", "only for that one point")
	d.set_plane(null)
	d.set_lock(0)
	h.at([900, 500, -400])
	_is(other.call(), "Go to the point", "off a locked axis")


func _digits() -> void:
	var h := Hand.new()
	var d := h.drawing
	h.towards(X)
	h.type(".5.")
	_is(d.digits()[0], "0.5", "one point")
	h.type("<<<")
	_is(d.has_digits(), false, "taken off")
	h.type("123456789x")
	_is(d.digits()[0], "1234567", "seven at most")
	h.type("<<<<")
	# A small move keeps the direction that was typed for, a larger one takes a new one.
	h.towards([1, 0.12, 0])
	_is(h.says(), "line along X", "a small move")
	h.towards(Y)
	_is([h.says(), d.digits()[0]], ["line along Y", "123"], "a large one")

	# For a first point on a line they are the distance from its end, with a plane on too; elsewhere across and up from where the last run ended.
	h = Hand.new()
	d = h.drawing
	h.draw(Y, "1000")
	h.finish()
	d.set_plane(SketchPlane.named("XY"))
	h.at([0, 200, 0])
	h.type("150")
	_is(d.has_two_fields(), false, "one box on a line")
	h.pull_trigger()
	_is([d.base()[1], d.has_two_fields()], [150.0, true], "150 from the end")
	h.pull_trigger()
	h.at([500, 300, 0])
	h.type("600")
	d.tab(h.aim)
	h.type("250")
	_is([d.across_up(), d.field()], [true, 1], "across and up")
	h.at([0, 300, 0])
	_is([d.has_two_fields(), d.field()], [false, 0], "digits go into the box that shows")
	h.at([500, 300, 0])
	h.pull_trigger()
	_is(d.base(), [600, 750, 0], "across and up from the end of the last run")
	# Length and angle, or across and up.
	h.at([900, 900, 0])
	d.swap_fields()
	h.type("300")
	d.set_field(1)
	h.type("100")
	h.pull_trigger()
	_is(d.base(), [900, 850, 0], "a line across and up")


func _switches() -> void:
	var h := Hand.new(Hand.loose({"a": [900, 500, 0], "b": [900, 1100, 0]}, [["a", "b"]]))
	var d := h.drawing
	h.at([0, 0, 0])
	h.pull_trigger()
	d.toggle_snap()
	_is(d.note, "Snap off. Lines still follow the axes or the plane", "Snap off")
	d.set_plane(SketchPlane.named("XY"))
	h.at([900, 800, 0])
	_is(h.keeps(), "Will keep: on the XY plane", "nothing catches")
	h.type("700")
	_is(h.keeps(), "Will keep: on the XY plane, the length", "typed sizes hold")
	h.pull_trigger()
	_is(absf(G.length(G.sub(d.base(), G.v(0, 0, 0))) - 700.0) < 0.01, true, "700 long")
	h = Hand.new()
	h.drawing.toggle_infer()
	h.draw(X, "1000")
	h.draw(Y)
	_is([h.drawing.state.relations, h.drawing.state.sizes.size()], [[], 1], "Infer off: only what is typed")


func _answers() -> void:
	var h := Hand.new(null, false, 3)
	var d := h.drawing
	h.draw(X, "1000")
	h.draw(Y, "700")
	h.draw(AWAY, "300")
	_is([h.server.state.lines.size(), d.waiting(), d.is_guessed()], [0, 3, false], "nothing answered")
	h.answer(1)
	_is([h.server.state.lines.size(), d.state.lines.size()], [2, 3], "an answer keeps the lines drawn since")
	h.answer()
	_is(d.state.to_json(), h.server.state.to_json(), "all answered")

	# A refusal goes back to before the line, and says why.
	h = Hand.new()
	d = h.drawing
	h.draw(X, "1000")
	h.towards(Y)
	var edit := d.trigger(h.aim)
	d.replaced(d.settled().moved({"n0": G.v(1200, 0, 0)}))
	_is([d.state.lines.size(), edit.before.state.place_of("n0")[0]], [2, 1200.0], "the sketch changed under a waiting line")
	d.refused(edit, "That does not fit")
	_is([d.state.lines.size(), d.waiting(), h.says()], [1, 0, "That does not fit"], "refused")
	_is(d.base(), [1200, 0, 0], "from where the point is now")

	# A line whose point was taken away meanwhile is not shown.
	h.towards(Y)
	d.trigger(h.aim)
	d.finish()
	d.replaced(State.new())
	_is([d.state.lines, d.selection, d.start_pull(h.aim), d.tool], [[], [], null, Drawing.Tool.DRAW], "the point is gone")


func _undoing() -> void:
	var h := Hand.new()
	var d := h.drawing
	h.draw(X, "1000")
	h.draw(Y, "700")
	h.undo()
	_is(d.base(), [1000, 0, 0], "undone once")
	h.undo()
	_is([d.state.lines, d.start_id()], [[], "origin"], "undone twice")
	# An answer to an edit that was undone changes nothing.
	h = Hand.new()
	d = h.drawing
	h.towards(X)
	h.type("1000")
	var first := d.trigger(h.aim)
	h.server.edit(first.steps)
	d.undo(first)
	h.towards(Y)
	h.type("700")
	var second := d.trigger(h.aim)
	d.accepted(first, h.server.state)
	_is([d.waiting(), d.base()[1]], [1, 700.0], "a late answer")
	d.refused(first, "Too late")
	_is(d.note, "", "a late refusal")
	d.accepted(second, d.state)
	_is(Hand.lines_of(d.state), Hand.pieces([[[0, 0, 0], [0, 700, 0]]]), "the second line")
	# A line drawn before a Pull is answered: undoing it leaves the copies, answered or not.
	for answered in [true, false]:
		h = Hand.new(null, false, 5)
		d = h.drawing
		h.draw(Y, "1000")
		h.draw(X, "400")
		h.finish()
		h.answer()
		h.start_pull()
		h.draw(AWAY, "500")
		_is([d.making().size(), d.making()[0].lines.size(), d.is_guessed()], [1, 3, true], "what the server is making")
		h.at([0, 0, 0])
		h.pull_trigger()
		h.draw(X, "300")
		_is(d.state.lines.size(), 3, "the copies are not there yet")
		if answered:
			h.answer()
			_is(d.state.lines.size(), 6, "the copies under the line")
		h.undo()
		h.answer()
		_is([d.state.lines.size(), d.waiting(), d.making()], [5, 0, []], "only the line is undone")


func _pull_and_mirror() -> void:
	var h := Hand.new()
	var d := h.drawing
	h.draw(Y, "1000")
	h.draw(X, "400")
	h.finish()
	var lines := d.selection.duplicate()
	h.start_pull()
	_is(h.says(), "Point the way to pull", "a pull")
	h.towards(AWAY)
	h.type("500")
	_is([h.says(), h.keeps()], ["pull 2 lines along Z", "Will make 3 lines"], "a pull says")
	d.set_field(1)
	h.type("3")
	_is([d.copies, h.keeps(), d.state.lines.size()], [3, "Will make 9 lines", 2], "copies, only shown")
	h.type("0")
	_is(h.says(), "20 copies at most", "too many copies")
	d.set_copies(2)
	d.toggle_join()
	h.towards(AWAY)
	_is(d.preview_of(d.proposal(h.aim)).lines.size(), 4, "corners not joined")
	h.pull_trigger()
	_is(h.edits.back().steps, [{"op": "pull", "line_ids": lines, "axis": "z", "distance": -500.0, "copies": 2, "join": false}], "the step of a pull")
	_is([d.selection.size(), d.tool, d.note], [6, Drawing.Tool.DRAW, "Pulled"], "after a pull")
	h.send(d.start_mirror())
	h.at([200, 1000, 0])
	_is(h.says(), "mirror along X about the middle of a line", "a mirror")
	h.pull_trigger()
	_is(h.edits.back().steps[0].get("line_id"), lines[1], "the step of a mirror")
	# About its own end.
	h = Hand.new()
	d = h.drawing
	h.draw(Y, "1000")
	h.draw(X, "400")
	h.finish()
	h.send(d.start_mirror())
	h.at([400, 1000, 0])
	_is(h.says(), "mirror along X about an existing point", "about a point")
	h.pull_trigger()
	_is(Hand.lines_of(d.state), Hand.pieces([[[0, 0, 0], [0, 1000, 0]], [[0, 1000, 0], [400, 1000, 0]], [[800, 0, 0], [800, 1000, 0]], [[800, 1000, 0], [400, 1000, 0]]]), "mirrored")
	# Over lines that are there.
	h = Hand.new(Hand.portal())
	h.drawing.selection = ["left"]
	h.start_pull()
	h.towards(X)
	h.type("600")
	h.pull_trigger()
	_is([h.says(), h.edits.size(), h.drawing.tool], ["Nothing new there: the lines are there already", 0, Drawing.Tool.PULL], "nothing to make")
	# In the middle of a run they give the edit that ends it, and work on what was selected.
	for mirror in [false, true]:
		h = Hand.new()
		h.draw(X, "1000")
		h.finish()
		h.at([400, 0, 0])
		h.pull_trigger()
		h.drawing.selection = [h.drawing.state.lines[0]["id"]]
		var edit := h.drawing.start_mirror() if mirror else h.drawing.start_pull(h.aim)
		_is(edit.steps[0]["op"], "delete", "ends the run")
		h.send(edit)
		_is([h.drawing.tool, h.server.state.points.size()], [Drawing.Tool.MIRROR if mirror else Drawing.Tool.PULL, 1], "the tool is on")


func _box() -> void:
	var h := Hand.new()
	var d := h.drawing
	d.start_numbers(Drawing.Tool.BOX)
	_is(h.says(), "Type the width of the frame", "a box")
	h.type("1200")
	_is([h.says(), d.preview_of(null).lines.size()], ["Next: the depth", 1], "the width")
	h.pull_trigger()
	h.type("600")
	h.pull_trigger()
	h.type("750")
	_is([h.says(), h.keeps()], ["box frame, 1200 by 600 by 750", "Will make 12 lines"], "all three")
	d.toggle_feet()
	d.flip_box(2)
	_is([h.keeps(), d.box_signs()], ["Will make 8 lines", [1, 1, 1]], "without feet, the other way")
	h.pull_trigger()
	_is(h.edits.back().steps, [{"op": "box", "at": "origin", "width": 1200.0, "depth": 600.0, "height": 750.0, "feet": false}], "the step of a box")
	_is([d.state.lines.size(), d.state.points.size(), d.selection.size()], [8, 7, 8], "the frame")
	# From a point, and not while a line is under way.
	h = Hand.new(Hand.portal())
	_is(h.drawing.can_start(Drawing.Tool.BOX), false, "no start yet")
	h.at([600, 0, 0])
	h.pull_trigger()
	_is(h.drawing.can_start(Drawing.Tool.BOX), true, "a start")
	h.drawing.start_numbers(Drawing.Tool.BOX)
	for digits in ["100", "200", "300"]:
		h.type(digits)
		h.pull_trigger()
	_is(h.server.state.lines.size(), 14, "the leg is there already")
	h.at([0, 0, 0])
	h.pull_trigger()
	h.draw([-1, 0, 0], "50")
	_is(h.drawing.can_start(Drawing.Tool.BOX), false, "a line under way")


func _split() -> void:
	var h := Hand.new(Hand.portal())
	var d := h.drawing
	d.selection = ["beam"]
	d.start_numbers(Drawing.Tool.SPLIT)
	_is(h.says(), "Type how many bays, or how wide they may be", "a split")
	h.type("4")
	_is([h.says(), d.preview_of(null).points.size()], ["split into 4 bays of 150 mm", 3], "four bays")
	d.set_field(1)
	h.type("250")
	_is([h.says(), d.digits()[0]], ["split into 3 bays of 200 mm", ""], "no wider than 250")
	h.pull_trigger()
	_is(h.server.state.points.slice(3).map(func(p: Dictionary) -> int: return roundi(p["x"])), [200, 400], "the new points")
	_is([d.selection, d.state.lines.size()], [h.server.state.points.slice(3).map(func(p: Dictionary) -> String: return p["id"]), 3], "are selected, and the line stays whole")
	d.selection = ["beam"]
	d.start_numbers(Drawing.Tool.SPLIT)
	h.type("1")
	h.pull_trigger()
	_is([h.says(), d.tool], ["Type 2 bays or more", Drawing.Tool.SPLIT], "one bay")
	h.type("<201")
	_is(h.says(), "That is more than 200 bays", "too many bays")


func _bend() -> void:
	var h := Hand.new(Hand.portal())
	var d := h.drawing
	d.selection = ["d"]
	_is(d.can_start(Drawing.Tool.BEND), false, "one line ends there")
	d.selection = ["c"]
	d.start_numbers(Drawing.Tool.BEND)
	_is(h.says(), "Type the radius of the bend", "a bend")
	h.type("450")
	h.pull_trigger()
	_is([h.says(), h.edits.size()], ["The lines are too short for that: 400 mm at most", 0], "too large")
	h.type("<<<100")
	_is([h.says(), d.preview_of(null).lines.is_empty()], ["bend with a radius of 100 mm", false], "an arc to see")
	h.pull_trigger()
	_is([Bends.bend_radius(h.server.state, "c"), d.selection], [100.0, ["c"]], "bent")
	d.start_numbers(Drawing.Tool.BEND)
	_is(d.bend_there(), 100.0, "the bend that is there")
	h.send(d.unbend())
	_is([h.server.state.bends, d.note], [[], "The corner is sharp again"], "taken off")
	# One whose corner has become straight can still be taken off.
	var straight := Hand.loose({"a": [0, 0, 0], "b": [300, 0, 0], "c": [600, 0, 0]}, [["a", "b"], ["b", "c"]]).with({"bends": [{"point_id": "b", "radius": 50.0}]})
	h = Hand.new(straight)
	h.drawing.selection = ["b"]
	h.drawing.start_numbers(Drawing.Tool.BEND)
	h.type("60")
	_is(h.says(), "No corner of two lines any more: the bend can only be taken off", "straight")
	h.send(h.drawing.unbend())
	_is(h.server.state.bends, [], "taken off a straight corner")
	# As the server makes a path and what the world shows: a corner with a construction line stays sharp, and its bend still takes its room.
	var made := func(radii: Dictionary, helper: int) -> Array:
		var frame: Drawing.State = Hand.loose({"a": [0, 0, 0], "b": [0, 0, 600], "c": [600, 0, 600], "d": [600, 0, 0]}, [["a", "b"], ["b", "c"], ["c", "d"]])
		frame = frame.with({"bends": radii.keys().map(func(id: String) -> Dictionary: return {"point_id": id, "radius": radii[id]}),
			"lines": range(3).map(func(i: int) -> Dictionary: return frame.lines[i].merged({"construction": i == helper}, true))})
		var corners := Bends.round_corners(frame)
		return [corners.map(func(c: Dictionary) -> String: return c["point_id"]), range(3).filter(func(i: int) -> bool: return Bends.bent_lines(frame, corners).has(frame.lines[i]["id"]))]
	_is(made.call({"b": 100.0, "c": 100.0}, -1), [["b", "c"], [0, 1, 2]], "two bends")
	_is(made.call({"b": 100.0, "c": 100.0}, 0), [["c"], [1, 2]], "the corner with a construction line is sharp")
	_is(made.call({"b": 100.0, "c": 100.0}, 1), [[], []], "both, with it between them")
	_is(made.call({"b": 350.0, "c": 251.0}, 0), [[], []], "no room beside the one that is not made")


func _unknown() -> void:
	# What a newer server says goes back to it as it came, also after a line was drawn.
	var json := Hand.portal().to_json()
	json["points"][0]["colour"] = "red"
	json["relations"].append({"id": "new1", "kind": "tangent", "points": [], "lines": ["left"], "axes": "", "part": null, "inferred": false, "how": {"deep": [1.5]}})
	json["later"] = [{"id": "q"}]
	var state := State.from_json(JSON.parse_string(JSON.stringify(json)))
	var drawing := Drawing.new(state, Hand.ids())
	drawing.change([Steps.add_line("n", "origin", "c")])
	var out := drawing.state.to_json()
	_is([out["points"][0].get("colour"), out["relations"].back(), out.get("later"), out["lines"].size()], ["red", json["relations"].back(), [{"id": "q"}], 4], "unknown things")
	# A reference to the part keeps its whole numbers.
	json["relations"] = [{"id": "r", "kind": "follow", "points": ["b"], "lines": [], "axes": "", "part": {"vertex": {"body_id": "b", "index": 3}}, "inferred": true}]
	_is(JSON.stringify(State.from_json(JSON.parse_string(JSON.stringify(json))).relations[0]["part"]), "{\"vertex\":{\"body_id\":\"b\",\"index\":3}}", "a reference")


func _sentences() -> void:
	var part := Targets.Part.new()
	var ref := func(kind: String, index: int) -> Dictionary: return {"body_id": "b", "shape_type": kind, "index": index}
	part.add_point("corner", [3000, 0, 0], ref.call("vertex", 1))
	part.add_point("middle", [3000, 700, 0], ref.call("edge", 2))
	part.add_point("centre", [3000, 1400, 0], ref.call("edge", 2))
	part.add_edge([4000, 0, 0], [4000, 1400, 0], ref.call("edge", 2))
	part.add_face([5000, 0, 0], X, ref.call("face", 3), [[5000, 0, 0], [5000, 900, 0], [5000, 900, -900], [5000, 0, -900]])
	var place := "(the origin|an existing point|the middle of a line|a line|a corner of the part|the middle of an edge|the centre of a hole|an edge|a flat face)"
	var known := [
		"Point in a direction, then type a length", "Pull the trigger: finish here", "Type a length more than 0", "Move onto a point or a line to start",
		"Pull the trigger: start (at %s|on a flat face|at this place on the plane|\\d+ mm from the end of (a line|an edge))" % place,
		"That (line|edge) is only \\d+ mm long",
		"Pull the trigger: line (to %s|to \\d+ mm from the end of (a line|an edge)|along [XYZ](, level with a point|, meets %s)?|sloping to here)" % [place, place],
		"Pull the trigger: line to (a point|the middle of a line) off the plane", "Pull the trigger: line to where a line passes through the plane",
		"Pull the trigger: line at [\\d.]+°(, level with a point)?", "Pull the trigger: line to a point off the axis", "Pull the trigger: line along X, in line with a point off the axis",
		"The YZ plane is edge on\\. Turn the view, or pick another plane\\.", "Z points at you\\. Turn the view to draw along it\\.", "Point along [XYZ], or take the lock off",
	]
	var state := Hand.loose({"a": [900, 500, -400], "b": [900, 1400, -400], "c": [1600, 300, -600], "d": [1600, 300, 3000], "e": [5200, -600, 0]}, [["a", "b"], ["c", "d"]])
	var places := [[0, 0, 0], [900, 500, -400], [900, 950, -400], [900, 700, -400], [3000, 0, 0], [3000, 700, 0], [3000, 1400, 0], [4000, 400, 0], [5000, 450, -450], [300, 2300, 0], [1600, 300, 0]]
	for tip in [false, true]:
		var said := {}
		var h := Hand.new(state, tip)
		var d := h.drawing
		d.part = part
		var hear := func() -> void: said[d.say(d.proposal(h.aim), h.aim)] = true
		var blank := Drawing.new()
		said[blank.say(blank.proposal(h.aim_to([0, 0, 0])), h.aim)] = true
		for started in [false, true]:
			for plane in [null, SketchPlane.named("XY")]:
				d.set_plane(plane)
				for p in places:
					h.at(p)
					hear.call()
			d.set_plane(null)
			h.at([4000, 400, 0])
			h.type("99999")
			hear.call()
			h.type("<<<<<")
			h.at([900, 700, -400])
			h.type("200")
			hear.call()
			h.type("<<<0")
			hear.call()
			h.type("<")
			h.at([0, 0, 0])
			hear.call()
			if not started:
				h.pull_trigger()
				hear.call()
		h.at([5000, 0, 0])
		hear.call()
		h.at([1600, 0, 0])
		hear.call()
		d.set_lock(0)
		h.at([900, 500, -400])
		hear.call()
		d.toggle_other()
		hear.call()
		h.at([0, 700, 0])
		hear.call()
		if not tip:
			h.aim = Aim.ray([0, 700, 9000], [0, 0, -1], X, Y, 200.0)
			hear.call()
		d.set_plane(SketchPlane.named("XY"))
		h.at([300, 1210, 0])
		d.set_field(1)
		h.type("60")
		hear.call()
		# Straight at the YZ plane's edge, and along Z.
		d.set_plane(SketchPlane.named("YZ"))
		h.aim = Aim.ray([300, 200, 9000], [0, 0, -1], X, Y, 200.0) if not tip else h.aim_to([300, 200, 0])
		hear.call()
		d.set_plane(null)
		d.set_lock(2)
		hear.call()
		var used := {}
		for s in said:
			var by := known.filter(func(k: String) -> bool: return RegEx.create_from_string("^%s$" % k).search(s) != null)
			if by.is_empty():
				_wrong.append("nobody expected: " + s)
			for k in by:
				used[k] = true
		var never := known.filter(func(k: String) -> bool: return not used.has(k))
		# Nothing points at a tip, no plane is edge on to it, and it is on both sides of an axis.
		_is(never.filter(func(k: String) -> bool: return not tip or not (k.contains("edge on") or k.contains("points at you") or k.begins_with("Point along ["))), [], "never said by %s" % ("tip" if tip else "laser"))


func _quick() -> void:
	# A frame at 90 Hz has 11 ms, and this machine is no headset: only a bound that a mistake would break.
	var points := {}
	var lines := []
	for i in 334:
		points["a%d" % i] = [i * 100, 0, 0]
		points["b%d" % i] = [i * 100, 1000, 0]
		lines.append(["a%d" % i, "b%d" % i])
		if i > 0:
			lines.append_array([["a%d" % (i - 1), "a%d" % i], ["b%d" % (i - 1), "b%d" % i]])
	for tip in [false, true]:
		var h := Hand.new(Hand.loose(points, lines), tip)
		h.at([0, 0, 0])
		h.pull_trigger()
		h.at([5000, 1000, 0])
		h.says()
		var from := Time.get_ticks_usec()
		for i in 50:
			h.at([5000 + i * 37, 990, 3])
			h.says()
		var ms := (Time.get_ticks_usec() - from) / 50000.0
		print("  | %d lines, by %s: %.2f ms for each look" % [lines.size(), "tip" if tip else "laser", ms])
		_is(ms < 40.0, true, "quick enough")
