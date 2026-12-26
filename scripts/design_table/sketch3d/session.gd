extends RefCounted
## One open 3D sketch: the `drawing`, the hand on it, and the server. Everything the user does shows at once and is sent in order, one call at a time; what the
## server refuses is taken back. As DIDSA-CAD's client/lib/sketch3d/sketch_3d_session.dart, without the view and without choosing what to select.
##
## How a table uses it:
##   var got: Dictionary = await Session.create(api, part_id, has_bodies)     # or open(api, part_id, feature_id, has_bodies)
##   var s: Session = got["session"]                                          # null when it failed: then got["words"] says why
##   each frame:   s.aim_at(aim); var look := s.look()                        # what to draw and to say
##   the trigger:  s.trigger()      the keypad:  s.key("7")      a switch:  s.adjust(func(d: Drawing) -> void: d.toggle_snap())
##   leaving:      await s.save()  or  await s.cancel(), then s.close() when it gave true
## `changed` tells of everything that did not come from `aim_at`. Hold on to the session as long as it is open.

signal changed ## something else than the aim: an answer, an action, a refusal
signal _quiet ## nothing is on its way any more

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Preview := preload("res://scripts/design_table/sketch3d/preview.gd")
const Words := preload("res://scripts/design_table/sketch3d/words.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const PartShapes := preload("res://scripts/design_table/sketch3d/part_shapes.gd")
const UNREACHABLE := "The server can not be reached"


## What to show for where the hand points now.
class Look:
	var proposal: RefCounted = null ## what the trigger does: a Proposal, a Mirror, a Cannot (it says why), or null
	var says := "" ## "Pull the trigger: line along X"
	var keeps := "" ## "Will keep: along X, the length", or "Will make 7 lines"
	var preview := Preview.new() ## the lines and points a tool would make
	var notice := "" ## what went wrong last, for a while


## One thing the user did, for Undo.
class _Did:
	var before: Drawing.Snapshot
	var edit: Drawing.Edit ## null for a start or a walk, which the server does not know of
	var after: Drawing.Snapshot ## how things were when it was undone, for Redo


## A call to the server: `edit`, or null to put the whole sketch there.
class _Call:
	var edit: Drawing.Edit
	var sent := false

	func _init(of: Drawing.Edit) -> void:
		edit = of


var api: Object ## cad_api.gd, or a test's fake
var part_id := ""
var feature_id := ""
var is_new := false ## made for this session: Cancel deletes it, and so does saving it with nothing drawn
var drawing: Drawing
var answer := {} ## the last one that still holds, as the server sent it: `free_point_ids`, `freedoms`, `shared`, `warnings`
var aim: Aim = null
var shapes: PartShapes = null: ## the bodies that can be drawn on and to. Then `drawing.part` is filled from it for each look; without it that is the caller's
	set(to):
		shapes = to
		drawing.part = Drawing.Targets.Part.new()
		_looked = null
var selecting := false ## what is selected is the user's own choice and not the last run. Set it with `set_selecting`
var refusal := {} ## the last thing the server refused, until the user goes on: its `detail`; with `instead` (a relation) when that means the same: see `relate`
var notice_ms := 8000

var _opened: State
var _tool_from_selecting := false
var _rest: Variant = null ## [a place, how the aim was seen from it] when something was done: until the hand moves from there it has not pointed anywhere yet
var _still := false ## and what was done ended at a new place, so a trigger now means finish
var _looked: Look = null
var _notice := ""
var _notice_ends := 0 ## in ticks; 0 when it stays
var _done: Array = []
var _undone: Array = []
var _redo_when_settled := 0 ## Redo asked for while the server was still busy: the state it puts back must not be overtaken by an older answer
var _sent_anything := false
var _calls: Array = [] ## what is still to be sent, and first the one that is on its way
var _busy := false
var _out_of_step := false ## a call failed and nobody knows whether the server did it: the whole sketch is sent before anything else is
var _failures := 0
var _errors_in_a_row := 0 ## how often the server was there but could not take the whole sketch, since it last took anything
var _closed := false


# Opening.

static func path(of_part: String, feature := "", rest := "") -> String:
	return "/document/parts/%s/sketch-3d-features%s%s" % [of_part.uri_encode(), "" if feature == "" else "/" + feature.uri_encode(), rest]


static func create(with_api: Object, of_part: String, on_part: bool, new_id := Callable()) -> Dictionary:
	## A new, empty sketch: {session, words}. `on_part`: there are bodies beside it, so a run does not start at the origin by itself. `new_id`: only for tests.
	var r: Dictionary = await with_api.request(HTTPClient.METHOD_POST, path(of_part), {})
	return _of(with_api, of_part, on_part, new_id, r, true)


static func open(with_api: Object, of_part: String, feature: String, on_part: bool, new_id := Callable()) -> Dictionary:
	## One that is there: {session, words}.
	var r: Dictionary = await with_api.request(HTTPClient.METHOD_GET, path(of_part, feature), null)
	return _of(with_api, of_part, on_part, new_id, r, false)


static func _of(with_api: Object, of_part: String, on_part: bool, new_id: Callable, r: Dictionary, made: bool) -> Dictionary:
	if not _is_answer(r):
		return {"session": null, "words": _words_of(r)}
	var s: RefCounted = new()
	s.api = with_api
	s.part_id = of_part
	s.feature_id = str(r["json"]["id"])
	s.is_new = made
	s.answer = r["json"]
	s._opened = State.from_json(r["json"]["state"])
	s.drawing = Drawing.new(s._opened, new_id, not on_part)
	return {"session": s, "words": ""}


static func _is_answer(r: Dictionary) -> bool:
	return r["ok"] and r["json"] is Dictionary and r["json"].get("state") is Dictionary and r["json"].has("id")


static func _words_of(r: Dictionary) -> String:
	if int(r.get("code", 0)) == 0:
		return UNREACHABLE
	var refused := _refusal_in(r)
	if not refused.is_empty():
		return Words.refusal(refused)
	var said := str(r.get("error", ""))
	return "The server answered something that can not be read" if said == "" else said


static func _refusal_in(r: Dictionary) -> Dictionary:
	## The `detail` of a 422 about the steps, else {}.
	var detail: Variant = r["json"].get("detail") if r["json"] is Dictionary else null
	return detail if int(r.get("code", 0)) == 422 and detail is Dictionary and Words.REFUSALS.has(detail.get("type")) else {}


# The hand.

func aim_at(to: Aim, part_moved := false) -> void:
	## Where the hand points, each frame while it points at the sketch. Not while it points at the deck: a button there works with the last aim. `part_moved`: it is
	## the part that was moved, turned or scaled under the hand, so nothing typed changes direction.
	var first := aim == null
	aim = to
	_looked = null
	if part_moved and not first:
		drawing.view_changed(aim)
		if _rest != null:
			_rest[1] = aim.seen_from(_rest[0])
		return
	if _rest != null and G.dist(aim.seen_from(_rest[0]), _rest[1]) < Aim.STILL:
		return # a hand is never quite still
	_rest = null
	_still = false
	drawing.moved(aim)


func look() -> Look:
	## What the trigger does now, and the words for it. Worked out once for every change.
	if _looked == null:
		_looked = _look()
	_looked.notice = notice()
	return _looked


func _look() -> Look:
	var l := Look.new()
	if selecting or aim == null:
		l.says = drawing.note
		return l
	l.proposal = _proposal()
	l.says = drawing.say(l.proposal, aim)
	l.keeps = drawing.keeps(l.proposal) if drawing.is_drawing() else drawing.makes(l.proposal)
	l.preview = drawing.preview_of(l.proposal)
	return l


func _proposal() -> RefCounted:
	if shapes == null:
		return drawing.proposal(aim, _still)
	# Asked twice: what is near where the line would end without the part can be some way from the hand.
	drawing.part = Drawing.Targets.Part.new()
	var first := drawing.proposal(aim, _still)
	if shapes.is_empty():
		return first
	drawing.part = shapes.near(drawing.aim_meant(aim), drawing.base(), first.end if first is Drawing.Rules.Proposal else null)
	return drawing.proposal(aim, _still)


func trigger() -> void:
	## The trigger, or OK on the deck: does what `look` says.
	if not selecting and aim != null:
		look() # (with what of the part is near the hand now)
		_do(func() -> Drawing.Edit: return drawing.trigger(aim, _still))


func walk() -> void:
	## Goes where the trigger would draw to, without a line.
	if not selecting and aim != null:
		look()
		_do(func() -> Drawing.Edit:
			drawing.walk(aim, _still)
			return null)


func start_here() -> void:
	## After a walk (`drawing.has_walked()`): a new run from there.
	_do(drawing.start_here)


func finish_run() -> void:
	## Done: the run ends. With a tool on, only that.
	_do(drawing.finish)


func key(k: String) -> void:
	## "0" to "9", ".", or "<" to take the last one off.
	if not selecting and aim != null:
		look()
		drawing.key(k, aim, _still)
		_rest_here()
		_changed()


func adjust(how: Callable) -> void:
	## A change of how the next line is drawn: a lock, a box, a switch. `how(drawing)` calls one of `toggle_snap`, `toggle_infer`, `toggle_other`, `set_lock`,
	## `set_field`, `swap_fields`, `set_copies`, `toggle_join`, `flip_box`, `toggle_feet` of drawing.gd.
	how.call(drawing)
	_rest_here()
	_changed()


func set_plane(plane: SketchPlane) -> void:
	## One of `SketchPlane.main()`, one the user picked (`SketchPlane.picked`), or null for along the axes.
	# A plane goes through where a run is. The run that an empty sketch starts with is not the user's.
	if plane != null and plane.at != null and drawing.starts_at_origin and drawing.state.points.is_empty() and drawing.walked().is_empty():
		drawing.finish()
	adjust(func(d: Drawing) -> void: d.set_plane(plane))


func next_plane() -> void:
	## The plane that faces the user most, the other two, then along the axes again.
	if aim != null:
		adjust(func(d: Drawing) -> void: d.next_plane(aim))


func can_start(tool: Drawing.Tool) -> bool:
	return aim != null and drawing.can_start(tool) and not (tool == Drawing.Tool.BOX and (selecting or _tool_from_selecting))


func start_tool(tool: Drawing.Tool) -> void:
	## Pull, Mirror, Box frame, Split or Bend, for one step. Nothing when it does not fit (`can_start`).
	if tool == Drawing.Tool.DRAW:
		_close_tool()
		_changed()
		return
	if tool == drawing.tool or not can_start(tool):
		return
	_forget_refusal()
	_tool_from_selecting = selecting or _tool_from_selecting
	selecting = false
	_do(func() -> Drawing.Edit:
		if tool == Drawing.Tool.PULL:
			return drawing.start_pull(aim)
		if tool == Drawing.Tool.MIRROR:
			return drawing.start_mirror()
		drawing.start_numbers(tool)
		return null)


func unbend() -> void:
	## Takes the bend off that the Bend tool is open for.
	_do(drawing.unbend)


func _close_tool() -> void:
	if drawing.tool != Drawing.Tool.DRAW:
		drawing.cancel_tool()
	_back_from_tool()


func _back_from_tool() -> void:
	selecting = selecting or _tool_from_selecting
	_tool_from_selecting = false


# What is selected.

func set_selecting(on: bool) -> void:
	## Whether the hand selects or draws. While it selects, the trigger is the caller's.
	_close_tool()
	if on and not selecting:
		drawing.selection = [] # drawing leaves its run selected, for Pull and Mirror
	selecting = on
	_forget_refusal()
	_changed()


func select(ids: Array) -> void:
	_close_tool() # it works on what is selected
	drawing.selection = ids
	_forget_refusal()
	_changed()


func change(steps: Array, moved_to := {}) -> void:
	## Steps that no hand drew (steps.gd): a deletion, a size, a relation, or `move` with the places a drag left the points at. An id for a new one: `drawing.new_id()`.
	if not steps.is_empty():
		_do(func() -> Drawing.Edit: return drawing.change(steps, moved_to))


func delete(ids: Array) -> void:
	## Lines, points, relations or sizes.
	if not ids.is_empty():
		change([Steps.delete(ids)])


func set_size(id: String, value: float) -> void:
	change([Steps.set_size(id, value)])


func relate(relation: Dictionary) -> void:
	## Puts a relation on: one from `Steps.relation`, or `refusal["instead"]`, which takes the place of the size that could not be.
	var steps := [Steps.add_relation(Steps.named(relation, drawing.new_id(), {}))]
	if is_same(relation, refusal.get("instead")) and refusal["instead_of"] != "":
		steps.append(Steps.delete([refusal["instead_of"]]))
	change(steps)


# What the server says.

func notice() -> String:
	## What went wrong last, for a while: unlike `drawing.note` it does not go with the next move.
	if _notice_ends > 0 and Time.get_ticks_msec() >= _notice_ends:
		_notice = ""
		_notice_ends = 0
		refusal = {}
	return _notice


func warnings() -> Array:
	## What the server says about the sketch it has, in words.
	return Words.list(answer, "warnings").map(Words.warning)


func blamed() -> Array:
	## The relations and sizes that do not go together, or whose thing of the part is gone.
	var ids := Words.list(refusal, "blamed").duplicate()
	for w in Words.list(answer, "warnings"):
		ids.append_array(Words.list(w, "blamed"))
		if w.get("type") == "lost_reference" and w.get("id") != null:
			ids.append(w["id"])
	return ids.filter(drawing.state.has)


func lost() -> Array:
	## The relations and sizes whose thing of the part is gone.
	return Words.list(answer, "warnings").filter(func(w: Dictionary) -> bool: return w.get("type") == "lost_reference" and w.get("id") != null) \
			.map(func(w: Dictionary) -> String: return w["id"]).filter(drawing.state.has)


func _tell(words: String, stays := false) -> void:
	_notice = words
	_notice_ends = 0 if stays else Time.get_ticks_msec() + notice_ms


func _forget_refusal() -> void:
	if not refusal.is_empty():
		refusal = {}
		_notice = ""


func _changed() -> void:
	if _tool_from_selecting and drawing.tool == Drawing.Tool.DRAW:
		_back_from_tool()
	_looked = null
	if not _closed:
		changed.emit()


func _rest_here() -> void:
	if aim != null:
		var at := drawing.about()
		_rest = [at, aim.seen_from(at)]


func _do(action: Callable) -> void:
	## Does `action`, remembers it for Undo and sends what it gives.
	var before := drawing.snapshot()
	var was: Variant = drawing.base()
	var edit: Drawing.Edit = action.call()
	if selecting:
		_forget_refusal()
	if edit != null or drawing.moved_on_since(before):
		var did := _Did.new()
		did.before = before
		did.edit = edit
		_done.append(did)
		_undone.clear()
		_redo_when_settled = 0
	if edit != null or was != drawing.base():
		_still = drawing.is_drawing()
	_rest_here()
	if edit != null:
		_send(edit)
	_changed()


# Undo and Redo.

func can_undo() -> bool:
	return not _done.is_empty()


func can_redo() -> bool:
	return _undone.size() > _redo_when_settled


func is_changed() -> bool:
	## Whether `cancel` would lose anything. Undo alone does not say: its history goes when the server's sketch had to be taken over.
	return can_undo() or _sent_anything and not _same_state(drawing.state, _opened)


static func _same_state(a: State, b: State) -> bool:
	return JSON.stringify(a.to_json()) == JSON.stringify(b.to_json())


func undo() -> void:
	_redo_when_settled = 0
	if _done.is_empty():
		return
	var did: _Did = _done.pop_back()
	_forget_refusal()
	# Only what is known to be the server's sketch too can be put back.
	if did.edit == null or not drawing.is_guessed():
		_undone.append(did)
	else:
		_undone.clear()
	did.after = drawing.snapshot()
	if did.edit == null:
		drawing.put_run_back(did.before)
		_moved_by_itself()
	else:
		var was_sent := not _calls.any(func(c: _Call) -> bool: return c.edit == did.edit and not c.sent)
		drawing.undo(did.edit)
		_forget_taken_back()
		_moved_by_itself()
		if was_sent:
			_put_state()
	_changed()


func redo() -> void:
	if not can_redo():
		return
	if not is_settled():
		_redo_when_settled += 1
		return
	var did: _Did = _undone.pop_back()
	_forget_refusal()
	_done.append(did)
	if did.edit == null:
		drawing.put_run_back(did.after)
		_moved_by_itself()
	else:
		drawing.put_back(did.after)
		_moved_by_itself()
		_put_state()
	_changed()


func _moved_by_itself() -> void:
	## The end of the run is somewhere else, and not because the hand drew: the hand points from there at once.
	_rest = null
	_still = false


# The server.

func is_settled() -> bool:
	## Everything the user did is on the server, or was taken back.
	return _calls.is_empty()


func is_in_step() -> bool:
	return not _out_of_step


func settled() -> void:
	## Awaits `is_settled`.
	while _busy:
		await _quiet


func close() -> void:
	## Nothing more is sent, and no `changed` comes any more.
	_closed = true


func _send(edit: Drawing.Edit) -> void:
	if _out_of_step:
		_calls.append(_Call.new(null))
	_out_of_step = false
	_calls.append(_Call.new(edit))
	_sent_anything = true
	_run()


func _put_state() -> void:
	_out_of_step = false
	# One that has not gone yet will take what the sketch is by then.
	if _calls.is_empty() or _calls.back().edit != null or _calls.back().sent:
		_calls.append(_Call.new(null))
	_sent_anything = true
	_run()


func _forget_taken_back() -> void:
	_calls = _calls.filter(func(c: _Call) -> bool: return c.edit == null or c.sent or drawing.is_waiting(c.edit))


func _run() -> void:
	if _busy:
		return
	_busy = true
	var _keep := self # the answer may come after everyone else has let go
	while not _calls.is_empty() and not _closed:
		var call: _Call = _calls[0]
		call.sent = true
		var r: Dictionary
		if call.edit == null:
			r = await api.request(HTTPClient.METHOD_PUT, path(part_id, feature_id, "/state"), {"state": drawing.settled().to_json()})
		else:
			r = await api.request(HTTPClient.METHOD_POST, path(part_id, feature_id, "/edit"), {"steps": call.edit.steps, "dry_run": false})
		_calls.erase(call)
		if not _is_answer(r):
			await _failed(call.edit, r)
		else:
			_errors_in_a_row = 0
			if call.edit == null:
				# Not when another Undo waits to be sent: what is shown is newer than this, and goes next.
				if not _calls.any(func(c: _Call) -> bool: return c.edit == null):
					answer = r["json"]
					drawing.replaced(State.from_json(answer["state"]))
			elif drawing.is_waiting(call.edit):
				answer = r["json"]
				drawing.accepted(call.edit, State.from_json(answer["state"]), _made_in(answer))
		while _redo_when_settled > 0 and is_settled():
			_redo_when_settled -= 1
			redo()
		_changed()
	_busy = false
	_quiet.emit()


static func _made_in(from: Dictionary) -> Array:
	## The ids of everything the steps made.
	var made: Variant = from.get("made")
	var ids := []
	if made is Dictionary:
		for step in made:
			ids.append_array(made[step])
	return ids


func _is_final(r: Dictionary) -> bool:
	## The server will not take it, however often it is sent. Another error may pass, but not when it comes twice.
	var code := int(r.get("code", 0))
	if code == 0:
		return false
	_errors_in_a_row += 1
	return _errors_in_a_row > 1 or code >= 400 and code < 500 and code != 408 and code != 429


func _failed(edit: Drawing.Edit, r: Dictionary) -> void:
	_failures += 1
	if edit != null:
		var waited := _take_back(edit)
		var refused := _refusal_in(r)
		if not refused.is_empty():
			if waited:
				_tell_refused(refused, edit)
			return
	else:
		if _is_final(r):
			# The server does not want the sketch as it is here, so here it becomes as it is there.
			var got: Dictionary = await api.request(HTTPClient.METHOD_GET, path(part_id, feature_id), null)
			if _is_answer(got):
				_take_back_all()
				_calls.clear()
				answer = got["json"]
				drawing.replaced(State.from_json(answer["state"]))
				_done.clear()
				_undone.clear()
				_tell("That could not be put back: " + _words_of(r))
				return
			# Else it is as if the server was not there.
		# They were drawn on a sketch the server does not have.
		_take_back_all()
	_out_of_step = not _calls.any(func(c: _Call) -> bool: return c.edit == null)
	_tell(UNREACHABLE + ". What you did last is not saved" if int(r.get("code", 0)) == 0 else "That was not saved: " + _words_of(r))


func _tell_refused(detail: Dictionary, edit: Drawing.Edit) -> void:
	## Why, with the names of what is to blame. For what was chosen it stays until the user goes on, for there is something to look at or to do instead.
	_forget_refusal()
	refusal = detail.duplicate()
	var state := drawing.state
	var at := int(detail["index"]) if detail.get("index") != null else -1
	var step: Dictionary = edit.steps[at] if at >= 0 and at < edit.steps.size() else {}
	var words := Words.refusal(detail)
	# What was to be replaced is back, and is selected as before.
	var old := ""
	if edit.steps.size() > 1:
		for s in edit.steps:
			if s["op"] == "delete" and old == "" and not s["ids"].is_empty():
				old = s["ids"][0]
	if selecting and drawing.selection.is_empty() and state.has(old):
		drawing.selection = [old]
	var size: Variant = step if step.get("op") == "add_size" else (state.size(step["id"]) if step.get("op") == "set_size" else null)
	if size != null and detail.get("reason") == "use_relation":
		var instead := Words.relation_instead(state, size, step["value"])
		if not instead.is_empty():
			refusal["instead"] = instead
			refusal["instead_of"] = size["id"] if step["op"] == "set_size" else old
		if Words.is_angle(size):
			words = "A size can not say that. " + ("The line is held already" if instead.is_empty() else "Use a relation instead")
		elif instead.is_empty():
			words = "That would make a line vanish"
	elif size != null and detail.get("measured") != null:
		words = "The sketch already fixes that: " + Words.size((size as Dictionary).merged({"value": detail["measured"]}, true))
	else:
		var names := []
		for id in Words.list(detail, "blamed"):
			if state.relation(id) != null:
				names.append(Words.relation(state, state.relation(id)))
			elif state.size(id) != null:
				names.append(Words.size(state.size(id)))
		if not names.is_empty():
			words += ": " + "; ".join(names.slice(0, 4)) + (" and %d more" % (names.size() - 4) if names.size() > 4 else "")
	_tell(words, selecting)


func _take_back(edit: Drawing.Edit) -> bool:
	## Whether `edit` was still there to take back, with all that came after it.
	if not drawing.is_waiting(edit):
		return false
	var chosen := drawing.selection
	drawing.refused(edit, "")
	_back_from_tool() # that is closed now
	# What the user picked while it was on its way stays picked.
	if selecting:
		drawing.selection = chosen.filter(drawing.state.has)
	_forget_taken_back()
	var at := _done.find_custom(func(d: _Did) -> bool: return d.edit == edit)
	if at >= 0:
		_done = _done.slice(0, at)
	_undone.clear()
	_redo_when_settled = 0
	_moved_by_itself()
	return true


func _take_back_all() -> void:
	## Every edit that has not gone to the server.
	for c in _calls.duplicate():
		if c.edit != null and not c.sent:
			_take_back(c.edit)


# Leaving.

func save() -> bool:
	## The user is done with the sketch: ends the run and waits for the server. False when the server does not have it all: `notice` says why. A new sketch with nothing
	## in it is deleted (`feature_id` is "" then).
	var failures := _failures
	_close_tool()
	finish_run()
	await settled()
	if _out_of_step:
		_put_state()
		await settled()
	# Something that was taken back just now is for the user to see first.
	if _out_of_step or failures != _failures:
		return false
	return await _delete_feature() if is_new and drawing.state.is_empty() else true


func cancel() -> bool:
	## Puts the sketch back as it was when it was opened, or deletes a new one. False when the server did not: then what had not gone to it yet is no longer shown.
	_take_back_all()
	_calls = _calls.filter(func(c: _Call) -> bool: return c.sent)
	await settled()
	if is_new:
		return await _delete_feature()
	if not _sent_anything:
		return true
	return _was_done(await api.request(HTTPClient.METHOD_PUT, path(part_id, feature_id, "/state"), {"state": _opened.to_json()}))


func _delete_feature() -> bool:
	if feature_id == "":
		return true
	var r: Dictionary = await api.request(HTTPClient.METHOD_DELETE, "/document/parts/%s/features/%s" % [part_id.uri_encode(), feature_id.uri_encode()], null)
	if not r["ok"] and int(r.get("code", 0)) != 404 and not _was_done(r):
		return false
	feature_id = ""
	return true


func _was_done(r: Dictionary) -> bool:
	if not r["ok"]:
		_out_of_step = true
		_tell(UNREACHABLE + ", so nothing was put back" if int(r.get("code", 0)) == 0 else _words_of(r))
		_changed()
	return r["ok"]
