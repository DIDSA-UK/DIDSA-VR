extends SceneTree
## Headless, no network: one open 3D sketch and the server (scripts/design_table/sketch3d/session.gd) against tests/helpers/fake_cad.gd with its 3D routes: edits go
## one after another and show at once, the server's state counts after each answer, a refusal is taken back with its words and what to do instead, Undo and Redo put
## the whole state, Cancel and Save, a hand that is never quite still, a server that fails, and 40 random users with a slow server that refuses, fails and loses
## answers: once it is quiet, what is shown is what the server has. After the flat app's sketch_3d_session_test.dart.
## Run: "$GODOT" --headless --path . --script res://tests/sketch3d_session.gd

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const Session := preload("res://scripts/design_table/sketch3d/session.gd")
const FakeCad := preload("res://tests/helpers/fake_cad.gd")
const FakeSketch := preload("res://tests/helpers/fake_sketch3d.gd")
const Hand := preload("res://tests/helpers/sketch3d_hand.gd")
const GONE := {"ok": false, "code": 0, "json": null, "error": "network error (result 2)"}

var _wrong: Array = []
var _cad: FakeCad
var _s: Session
var _hand: Hand ## only to know where to point


func _is(got: Variant, want: Variant, what: String) -> void:
	if got is PackedFloat64Array and G.dist(got, G.from(want)) <= 0.01 or not got is PackedFloat64Array and got == want:
		return
	_wrong.append("%s: %s, not %s" % [what, got, want])


func _initialize() -> void:
	for t in [_order, _new, _hand_at_rest, _deleting, _refusals, _undo_and_redo, _tools, _cancel_that_fails, _undo_that_fails, _lost_answers, _users]:
		_wrong = []
		await t.call()
		if _s != null:
			_s.close()
		for w in _wrong:
			print("  | ", w)
		print("SMOKE %s: " % t.get_method().trim_prefix("_").replace("_", " "), _wrong.is_empty())
	quit()


func _open(state: State = null, on_part := false) -> void:
	## The sketch "s1" of the Part "p".
	_cad = FakeCad.new()
	_cad.sketches_3d["s1"] = FakeSketch.new(state)
	_s = (await Session.open(_cad, "p", "s1", on_part, Hand.ids()))["session"]
	_hand = Hand.new()
	_hand.drawing = _s.drawing
	_cad.calls.clear()


func _there() -> State:
	return _cad.sketches_3d["s1"].state


func _at(p: Variant) -> void:
	_s.aim_at(_hand.aim_to(p))


func _keys(digits: String) -> void:
	for k in digits:
		_s.key(k)


func _line(axis: int, length: int) -> void:
	_s.adjust(func(d: Drawing) -> void: d.set_lock(axis))
	_at(G.add(_s.drawing.about(), G.mul(G.axis_vector(axis), 300.0)))
	_keys(str(length))
	_s.trigger()


func _calls() -> Array:
	return _cad.calls.map(func(c: Array) -> String: return c[0].get_slice(" ", 0) + " " + c[0].get_file())


func _is_same(what: String) -> void:
	_is(JSON.stringify(_s.drawing.state.to_json()), JSON.stringify(_there().to_json()), what)
	_is([_s.drawing.waiting(), _s.is_settled()], [0, true], what + ", nothing under way")


static func _refuse(detail: Dictionary) -> Dictionary:
	return {"ok": false, "code": 422, "json": {"detail": detail}, "error": str(detail.get("type"))}


static func _error(code: int) -> Dictionary:
	return {"ok": false, "code": code, "json": {"detail": "no"}, "error": "no"}


func _trouble(answers: Dictionary) -> void:
	## In place of the server's answer to each call: null for the usual.
	_cad.trouble_3d = func(call: String) -> Variant: return {"answer": answers[call]} if answers.get(call) != null else null


func _order() -> void:
	await _open()
	_cad.slow_frames = 3
	_line(1, 750)
	_line(0, 900)
	_line(2, 500)
	_is([_s.drawing.state.lines.size(), _cad.calls.size(), _s.drawing.waiting()], [3, 0, 3], "shown at once")
	for i in 5:
		await process_frame
	_is(_cad.calls.size(), 1, "one call at a time")
	await _s.settled()
	_is(_calls(), ["POST edit", "POST edit", "POST edit"], "the calls")
	_is(_cad.calls[0][1]["dry_run"], false, "the body of an edit")
	_is_same("after three lines")
	_is([_s.drawing.is_guessed(), _s.warnings(), _s.answer["freedoms"]], [false, [], 0.0], "the last answer")
	_cad.sketches_3d["s1"].warnings = [{"type": "bend_removed", "point_id": "n0"}]
	_line(1, 100)
	await _s.settled()
	_is(_s.warnings(), ["A bend was taken off: it is no corner of two lines any more"], "a warning")


func _new() -> void:
	_cad = FakeCad.new()
	for how in ["cancel", "save", "drawn"]:
		var got := await Session.create(_cad, "p 1", false)
		_s = got["session"]
		_hand = Hand.new()
		_hand.drawing = _s.drawing
		_is([got["words"], _s.is_new, _s.drawing.is_drawing(), _cad.sketches_3d.size()], ["", true, true, 1], "a new one")
		_is(_cad.calls[0], ["POST /document/parts/p%201/sketch-3d-features", {}], "how it is made")
		if how != "save":
			_line(1, 750)
		_is((await _s.cancel()) if how == "cancel" else (await _s.save()), true, how)
		_is(_cad.sketches_3d.size(), 1 if how == "drawn" else 0, "what is left after " + how)
	# On a part a run does not start at the origin by itself.
	_s = (await Session.create(_cad, "p", true))["session"]
	_is(_s.drawing.is_drawing(), false, "on a part")
	_trouble({"create": GONE})
	_is(await Session.create(_cad, "p", true), {"session": null, "words": "The server can not be reached"}, "no server")
	_is((await Session.open(_cad, "p", "nope", true))["words"], "Unknown feature", "no such sketch")


func _hand_at_rest() -> void:
	await _open()
	_line(0, 1000)
	var at := _s.drawing.about()
	var pointing := _s.aim.origin
	_is(_s.look().says, "Pull the trigger: finish here", "after a line")
	# A hand is never quite still, wherever it points by then.
	var reach := _s.aim.reach_at(at)
	var near := func(by: float) -> void:
		_s.aim_at(_s.Aim.ray(G.along(pointing, _s.aim.right, by), _s.aim.direction, _s.aim.right, _s.aim.up, 0.0, _s.aim.per_mm))
	near.call(0.3 * reach)
	_is(_s.look().says, "Pull the trigger: finish here", "a small move")
	_s.adjust(func(d: Drawing) -> void: d.toggle_snap())
	near.call(0.0)
	_is(_s.look().says, "Snap off. Lines still follow the axes or the plane", "a note stays")
	near.call(1.5 * reach)
	_is(_s.look().says, "Pull the trigger: carry on along X: a line is already there", "a large move")
	# The part moved under the hand: what was typed keeps its direction.
	_at(G.add(at, G.v(0, 300, 0)))
	_keys("200")
	_is(_s.look().says, "Pull the trigger: line along Y", "typed up")
	_s.aim_at(_hand.aim_to(G.add(at, G.v(0, 0, 900))), true)
	_is(_s.look().says, "Pull the trigger: line along Y", "the part moved")
	_at(G.add(at, G.v(0, 0, -900)))
	_is(_s.look().says, "Pull the trigger: line along Z", "the hand moved")
	_s.trigger()
	_s.trigger()
	_is([_s.drawing.is_drawing(), _s.drawing.state.lines.size()], [false, 2], "a second trigger finishes")


func _deleting() -> void:
	await _open()
	_line(1, 750)
	_line(0, 900)
	_line(1, 300)
	await _s.settled()
	_s.finish_run()
	_s.set_selecting(true)
	_is([_s.drawing.selection, _s.look().proposal], [[], null], "selecting starts with nothing")
	var last: Dictionary = _s.drawing.state.lines[2]
	_cad.slow_frames = 2
	_s.select([last["id"]])
	_s.delete(_s.drawing.selection)
	_is([_s.drawing.state.lines.size(), _s.drawing.state.points.size(), _s.drawing.is_guessed()], [2, 3, true], "gone at once, and the rest is a guess")
	await _s.settled()
	_is([_s.drawing.state.points.size(), _s.drawing.selection], [2, []], "the server took its end too")
	_is_same("after a deletion")
	_s.undo()
	await _s.settled()
	_is(_there().lines.size(), 3, "undone")
	# Undone before it is answered it is not done again from a guess.
	_s.delete([last["id"]])
	_s.undo()
	_is(_s.can_redo(), false, "no redo of a guess")
	await _s.settled()
	_is(_there().lines.size(), 3, "undone at once")
	_is_same("after both")
	_s.set_size(_s.drawing.state.sizes[0]["id"], 600.0)
	await _s.settled()
	_is(_s.drawing.state.places().values().map(func(p: PackedFloat64Array) -> int: return roundi(p[1])), [0, 600, 600, 900], "a size moved the rest")


func _refusals() -> void:
	await _open(Hand.portal())
	_s.set_selecting(true)
	# A size of 0: the relation that means the same takes its place.
	_cad.sketches_3d["s1"].state = Hand.portal().with({"sizes": [Steps.named(Steps.size("along", 600, ["b", "c"], [], "x"), "span", {})]})
	_s.drawing.replaced(_there())
	_s.select(["span"])
	_s.set_size("span", 0)
	await _s.settled()
	_is([_s.notice(), _s.refusal.has("instead"), _s.drawing.state.size("span")["value"]], ["That would make a line vanish", false, 600.0], "a size of 0 on a line")
	_cad.sketches_3d["s1"].state = Hand.loose({"a": [0, 0, 0], "b": [300, 200, 0]}).with({"sizes": [Steps.named(Steps.size("along", 300, ["a", "b"], [], "x"), "z", {})]})
	_s.drawing.replaced(_there())
	_s.set_size("z", 0)
	await _s.settled()
	_is([_s.notice(), _s.refusal["instead"]["kind"], _s.refusal["instead"]["axes"]], ["A size can not be 0. Use a relation instead", "same", "x"], "a size of 0")
	_s.relate(_s.refusal["instead"])
	await _s.settled()
	_is([_there().sizes, _there().relations.size(), _s.notice()], [[], 1, ""], "the relation instead")
	_is_same("after the relation")

	# What is fixed already, and what does not go together, with its names.
	await _open(Hand.portal())
	_s.set_selecting(true)
	_s.change([Steps.add_size(Steps.named(Steps.size("along", 450, ["b", "c"], [], "x"), _s.drawing.new_id(), {}))])
	await _s.settled()
	_is([_s.notice(), _s.drawing.state.sizes.size()], ["The sketch already fixes that: Distance along X, 600 mm", 2], "already so")
	_trouble({"edit": _refuse({"type": "cannot_solve", "index": null, "blamed": ["high", "level"]})})
	_s.set_size("high", 500)
	await _s.settled()
	_is(_s.notice().begins_with("That does not fit the other sizes and relations: "), true, "blamed, in words: " + _s.notice())
	_is([_s.blamed(), _s.can_undo()], [["high", "level"], false], "blamed")
	_s.select(["left"])
	_is([_s.notice(), _s.blamed()], ["", []], "gone when the user goes on")

	# A line that is refused goes, with all that was drawn after it.
	await _open()
	_line(1, 750)
	await _s.settled()
	_cad.slow_frames = 2
	_trouble({"edit": _refuse({"type": "invalid_step", "reason": "line_over_line", "index": 1})})
	_line(0, 900)
	_line(2, 500)
	await _s.settled()
	_is([_s.drawing.state.lines.size(), _s.notice(), _cad.calls.size()], [1, "There is a line there already", 2], "refused")
	_is(_s.drawing.base(), [0, 750, 0], "the run goes on from before it")
	_is_same("after a refusal")
	_s.notice_ms = 0
	_trouble({})
	_s._tell("soon gone")
	_is(_s.notice(), "", "a notice ends")


func _undo_and_redo() -> void:
	await _open(Hand.portal())
	var before := _there().to_json()
	_at([600, 0, 0])
	_s.trigger()
	_line(0, 500)
	_line(1, 300)
	await _s.settled()
	_is(_there().lines.size(), 5, "drawn")
	_cad.calls.clear()
	_s.undo()
	_s.undo()
	await _s.settled()
	_is(_there().to_json(), before, "undone")
	_is(_calls().has("POST edit"), false, "by the whole state")
	_is(_cad.calls[0][1].keys(), ["state"], "the body of it")
	_is([_s.drawing.start_id(), _s.can_redo()], ["d", true], "the run is back too")
	_s.redo()
	_s.redo()
	await _s.settled()
	_is([_there().lines.size(), _s.can_redo(), _s.drawing.base()], [5, false, G.v(1100, 300, 0)], "done again")
	_is_same("after a redo")
	# Twice while the server is slow: its answer to the first does not bring back what the second took away.
	_cad.slow_frames = 3
	_s.undo()
	for i in 2:
		await process_frame
	_s.undo()
	_is(_s.drawing.state.lines.size(), 3, "undone twice at once")
	await _s.settled()
	_is([_there().to_json(), _s.can_undo()], [before, true], "undone twice on a slow server")
	_is_same("then")
	_s.redo()
	_s.redo()
	_s.redo()
	await _s.settled()
	_is([_there().lines.size(), _s.can_redo()], [5, false], "done twice on a slow server")
	_is_same("then")
	# A line that has not gone yet: nobody has to be told.
	_cad.slow_frames = 2
	_cad.calls.clear()
	_line(0, 100)
	_line(0, 100)
	_s.undo()
	await _s.settled()
	_is([_calls(), _there().lines.size()], [["POST edit"], 6], "undone before it was sent")
	# A walk sends nothing, and is one step of Undo.
	_at(G.add(_s.drawing.about(), G.v(0, 0, -400)))
	_s.walk()
	_is([_s.drawing.has_walked(), _cad.calls.size()], [true, 1], "a walk")
	_s.undo()
	_is([_s.drawing.has_walked(), _s.drawing.base()], [false, G.v(1200, 300, 0)], "a walk undone")
	_s.redo()
	_is(_s.drawing.has_walked(), true, "a walk again")
	_s.start_here()
	await _s.settled()
	_is_same("after start here")
	# Leaving.
	_is([_s.is_changed(), await _s.cancel()], [true, true], "Cancel")
	_is(_there().to_json(), before, "as it was opened")


func _tools() -> void:
	await _open(Hand.portal())
	_at([300, 200, 0])
	_is(_s.can_start(Drawing.Tool.PULL), false, "nothing to pull")
	_s.set_selecting(true)
	_s.select(["left", "beam", "right"])
	_s.start_tool(Drawing.Tool.PULL)
	_is([_s.selecting, _s.drawing.tool], [false, Drawing.Tool.PULL], "a tool from selecting")
	_at(G.add(_s.drawing.about(), G.v(0, 0, -300)))
	_keys("500")
	_is([_s.look().says, _s.look().keeps, _s.look().preview.lines.size()], ["Pull the trigger: pull 3 lines along Z", "Will make 5 lines", 5], "a pull")
	_cad.slow_frames = 2
	_s.trigger()
	_is([_s.selecting, _s.drawing.making()[0].lines.size()], [true, 5], "shown until it is there")
	await _s.settled()
	_is([_there().lines.size(), _s.drawing.selection.size(), _s.drawing.making()], [8, 8, []], "pulled")
	_s.undo()
	await _s.settled()
	_is(_s.drawing.selection, ["left", "beam", "right"], "what was selected is again")
	_is(_s.can_start(Drawing.Tool.BOX), false, "no box while selecting")
	_s.start_tool(Drawing.Tool.MIRROR)
	_s.start_tool(Drawing.Tool.DRAW)
	_is([_s.selecting, _s.drawing.selection.size()], [true, 3], "a tool that is left")
	# What the server makes late does not take the place of what was selected meanwhile.
	_s.start_tool(Drawing.Tool.PULL)
	_at(G.add(_s.drawing.about(), G.v(0, 0, -300)))
	_keys("500")
	_s.trigger()
	_s.select(["left"])
	await _s.settled()
	_is(_s.drawing.selection, ["left"], "a late answer")
	# Another selection leaves the tool, which works on what is selected.
	for tool in [Drawing.Tool.SPLIT, Drawing.Tool.BEND, Drawing.Tool.PULL]:
		_s.select(["c" if tool == Drawing.Tool.BEND else "beam"])
		_s.start_tool(tool)
		_keys("3")
		_s.select([])
		_is([_s.look().says, _s.drawing.tool, _s.selecting], ["", Drawing.Tool.DRAW, true], "nothing selected, with a tool on")
	# A tool that starts from another point shows its own copies.
	await _open(Hand.loose({"a": [0, 0, 0], "b": [100, 0, 0]}, [["a", "b"]]))
	_s.set_selecting(true)
	for from in [0.0, 100.0]:
		_s.select(["ab"])
		_s.aim_at(_s.Aim.ray([-9000 if from == 0.0 else 9000, 500, 900], [9000 if from == 0.0 else -9000, -500, -900], [0, 0, 1], [0, 1, 0], 30.0))
		_s.start_tool(Drawing.Tool.PULL)
		_is(_s.drawing.base(), [from, 0, 0], "pulls from the nearest end")
		_at([400, 0, 0])
		_is(_s.look().preview.lines.map(func(l: Array) -> int: return roundi(l[1][0])), [500 - roundi(from)], "the copy")
		_s.start_tool(Drawing.Tool.DRAW)
	# What was refused is forgotten when a tool starts; what was picked since stays, also for the tool.
	await _open(Hand.portal())
	_s.set_selecting(true)
	_s.select(["span"])
	_s.set_size("span", 0)
	_is(_s.refusal.is_empty(), false, "a size of 0")
	_s.select(["beam"])
	_s.set_size("span", 0)
	_at([300, 200, 0])
	_s.start_tool(Drawing.Tool.PULL)
	_is([_s.notice(), _s.refusal], ["", {}], "a tool starts afresh")
	_s.start_tool(Drawing.Tool.DRAW)
	_cad.slow_frames = 2
	_trouble({"edit": _refuse({"type": "cannot_solve", "index": null, "blamed": ["high"]})})
	_s.select(["span"])
	_s.set_size("span", 5000)
	_s.select(["beam"])
	_s.start_tool(Drawing.Tool.PULL)
	await _s.settled()
	_is([_s.drawing.selection, _s.selecting, _s.notice() != ""], [["beam"], true, true], "refused while a tool is on")
	# A plane that was picked before anything is drawn: the run of the empty sketch is not the user's.
	await _open()
	_s.set_plane(SketchPlane.picked([0, 0, 250], [0, 0, 1], {"plane_feature_id": "f"}))
	_is([_s.drawing.is_drawing(), _s.drawing.plane_at()], [false, G.v(0, 0, 250)], "a picked plane")


func _cancel_that_fails() -> void:
	await _open()
	_cad.slow_frames = 3
	_trouble({"state": _error(503)})
	_line(1, 750)
	_line(0, 900)
	_line(2, 500)
	_is(await _s.cancel(), false, "Cancel")
	_is([_s.drawing.state.lines.size(), _s.is_in_step()], [1, false], "lines nobody will send are not shown")
	_trouble({})
	_is(await _s.save(), true, "saved")
	_is(_there().lines.size(), 1, "saved as shown")
	# It still hears what became of the line on its way.
	await _open()
	_cad.slow_frames = 3
	_trouble({"edit": _refuse({"type": "invalid_step", "reason": "line_over_line", "index": 1}), "state": _error(503)})
	_line(1, 750)
	_line(0, 900)
	await _s.cancel()
	_is([_s.drawing.state.lines, _s.drawing.waiting()], [[], 0], "the server refused it")


func _undo_that_fails() -> void:
	# The server is there but does not take the sketch, however often: its own is taken over, and drawing goes on.
	await _open()
	_line(1, 750)
	_line(0, 900)
	_trouble({"state": _error(500)})
	_s.undo()
	await _s.settled()
	_is([_s.is_in_step(), _s.can_redo(), _s.notice()], [false, true, "That was not saved: no"], "a hiccup")
	_line(2, 500)
	await _s.settled()
	_is([_s.is_in_step(), _s.drawing.state.lines.size(), _s.can_undo(), _s.is_changed()], [true, 2, false, true], "the server's own")
	_is(_s.notice(), "That could not be put back: no", "in words")
	_line(2, 500)
	await _s.settled()
	_is(_there().lines.size(), 3, "drawing goes on")
	_is_same("after that")
	# An undo that does not arrive holds, also for the line drawn after it.
	for answers in [{"state": _error(502), "get": _error(502)}, {"state": _error(422), "get": _error(502)}, {"state": GONE, "get": GONE}]:
		await _open()
		_line(1, 750)
		_line(0, 900)
		_cad.slow_frames = 2
		_trouble(answers)
		_s.undo()
		_line(2, 500)
		await _s.settled()
		_is([_s.drawing.state.lines.size(), _s.is_in_step()], [1, false], "the undo holds")
		_trouble({})
		_line(2, 500)
		await _s.settled()
		_is([_there().lines.size(), _s.is_in_step()], [2, true], "and arrives with the next line")
		_is_same("then")
	# A hiccup leaves the history.
	await _open()
	_line(1, 750)
	_line(0, 900)
	_trouble({"state": _error(502)})
	_s.undo()
	_is([_s.can_undo(), _s.can_redo()], [true, true], "the history")
	_trouble({})
	_s.redo()
	await _s.settled()
	_is(_there().lines.size(), 2, "a redo after a hiccup")


func _lost_answers() -> void:
	# The server did it, but the answer did not come: the line is taken back, and the next one puts the sketch right first.
	await _open()
	_line(1, 750)
	_cad.trouble_3d = func(_call: String) -> Variant: return {"answer": GONE, "done": true}
	_line(0, 900)
	await _s.settled()
	_is([_there().lines.size(), _s.drawing.state.lines.size(), _s.is_in_step()], [2, 1, false], "done but not known")
	_is(_s.notice(), "The server can not be reached. What you did last is not saved", "in words")
	_trouble({})
	_cad.calls.clear()
	_line(2, 500)
	await _s.settled()
	_is(_calls(), ["PUT state", "POST edit"], "the whole sketch first")
	_is_same("then")
	# An answer after everyone else has let go does no harm.
	_cad.slow_frames = 3
	_line(0, 100)
	_s.close()
	_s = null
	_hand = null
	for i in 6:
		await process_frame


func _users() -> void:
	# All at once, each with a server of its own: most of the time goes in waiting.
	var users := range(1, 41).map(func(n: int) -> User: return User.new(n))
	for user in users:
		user.run(self)
	while not users.all(func(u: User) -> bool: return u.is_done):
		await process_frame
	for user in users:
		_wrong.append_array(user.wrong.slice(0, 2).map(func(w: String) -> String: return "user %d: %s" % [user.number, w]))
	_is(users.reduce(func(sum: int, u: User) -> int: return sum + u.checks, 0) > 200, true, "enough was compared")


## Anything a user can do, in any order, while the server is slow, refuses, drops out and loses answers.
class User:
	var number := 0
	var is_done := false
	var wrong: Array = []
	var checks := 0
	var _random := RandomNumberGenerator.new()
	var _cad := FakeCad.new()
	var _s: Session
	var _hand := Hand.new()
	var _troubled := true
	var _log: Array = []

	func _init(n: int) -> void:
		number = n
		_random.seed = n

	func run(tree: SceneTree) -> void:
		_cad.sketches_3d["s1"] = FakeSketch.new()
		_s = (await Session.open(_cad, "p", "s1", false, Hand.ids()))["session"]
		_hand.drawing = _s.drawing
		_cad.trouble_3d = _trouble
		for turn in 6:
			for i in 12:
				_act()
				_s.look()
				for wait in _random.randi_range(0, 4):
					await tree.process_frame
			await _s.settled()
			_check(_s.drawing.waiting() == 0, "still waiting")
			if _s.is_in_step():
				_check_same("what is shown is not what the server has")
		_troubled = false
		_act()
		# The first may only tell what went wrong before.
		_check(await _s.save() or await _s.save(), "not saved")
		_check_same("what was saved is not what is shown")
		_check(await _s.cancel() and _there().is_empty(), "Cancel left something")
		_s.close()
		_cad.trouble_3d = Callable()
		is_done = true

	func _there() -> State:
		return _cad.sketches_3d["s1"].state

	func _check(ok: bool, words: String) -> void:
		checks += 1
		if not ok:
			wrong.append("%s, after %s" % [words, " ".join(_log)])

	func _check_same(words: String) -> void:
		_check(JSON.stringify(_s.drawing.state.to_json()) == JSON.stringify(_there().to_json()), words)

	func _trouble(call: String) -> Variant:
		_cad.slow_frames = _random.randi_range(0, 6)
		if not _troubled:
			return null
		var gone := {"answer": GONE}
		match _random.randi_range(0, 13):
			0:
				var detail: Variant = {"type": "cannot_solve", "blamed": []} if call == "edit" else "no"
				return gone if call == "get" else {"answer": {"ok": false, "code": 422, "json": {"detail": detail}, "error": "no"}}
			1:
				return gone
			2:
				return {"answer": {"ok": false, "code": 500, "json": null, "error": "no"}}
			3:
				return gone.merged({"done": true})
		return null

	func _act() -> void:
		var what := _random.randi_range(0, 15)
		_log.append(what)
		var lines := _s.drawing.state.lines
		match what:
			0, 1, 2, 3, 4:
				var by := func() -> float: return _random.randf_range(-600, 600)
				_s.aim_at(_hand.aim_to(G.add(_s.drawing.about(), G.v(by.call(), by.call(), by.call()))))
				if _random.randf() < 0.5:
					for k in str(_random.randi_range(100, 999)):
						_s.key(k)
				_s.trigger()
			5:
				_s.finish_run()
			6:
				_s.walk()
			7:
				_s.start_here()
			8, 9:
				_s.undo()
			10, 11:
				_s.redo()
			12:
				_s.next_plane()
			13:
				_s.set_selecting(true)
				if not lines.is_empty():
					_s.delete([lines[_random.randi() % lines.size()]["id"]])
				_s.set_selecting(false)
			14:
				_s.start_tool(Drawing.Tool.PULL)
			15:
				_s.start_tool(Drawing.Tool.DRAW)
