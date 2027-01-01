extends RefCounted
## One run of the Fabrication tool: the frame as the user wants it, and the calls that bring the server's to it. DIDSA-CAD's
## `client/lib/fabrication/fabrication_tool.dart` in GDScript; table_frame.gd owns one for each time the tool is open, draws the members and decides when it ends.
##
## A pull changes `state` at once. One call is on its way at a time; what is chosen meanwhile goes together in the next one, and an answer never undoes a newer choice.
##
## `focus`, what the panel is about: {} for the frame, {"joint": ends} for a corner, {"members": [line ids]} for members (never none).

signal changed ## anything: the state, an answer, the focus, a word
signal made(feature_id: String) ## the feature was made, or found
signal taken ## the server took a change: the members can be drawn again
signal _quiet ## no call is on its way

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const FrameLayout := preload("res://scripts/design_table/fabrication/frame_layout.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")

var api: RefCounted ## frame_api.gd, or a test's fake
var part_id := ""
var feature_id := ""
var before: FrameState = null ## the frame as it was opened; null for a new one
var section := {} ## the choice that lines taken next are made of
var picking_sketch := false ## the next pull on a line takes its whole sketch
var state := FrameState.new() ## the frame as the user has it
var answer := {} ## the newest: what of `state` is built
var error := "" ## why the last change was not taken
var can_retry := false ## and it still can be
var hint := "" ## why the last pull did nothing: until the next one that does
var focus := {}
var closing := false ## Done or Cancel is under way
var ended := false
var steps := 0 ## goes up with every step made, undone, redone or refused
var new_id := Callable(Drawing, "uuid")

var _accepted := FrameState.new()
var _undo: Array = []
var _redo: Array = []
var _cancelling := false
var went: Array = [] ## the features that are gone since the frame was taken away: itself, and what was built on it
var own_ids: Array = [] ## the ids the frame itself had: another one when it had to be made again
var still_here: Variant = null ## the ids of the features the part had when somebody else turned out to have deleted the frame; null: that did not happen, or was not answered
var after: Array = [] ## the features that came after the frame when it was opened
var _insert_before := "" ## the first of them that is left: a frame that is made again goes before it. (Edges go by their number, and what comes after the frame may have changed the numbers.)
var _would_go: Array = [] ## what the server says would go with it
var _gone_elsewhere := false ## the frame was deleted by somebody else while it was open
var _perhaps_gone := false ## taking the frame away got no answer
var _unsure := false ## a call got no answer, so it may have been done all the same
var _sent_ids := []
var _running := false
var _agreed := false ## the user was told what else goes with the frame, and asked again
var _step: Variant = null ## what the last change was a part of


func _init(over: RefCounted, of_part: String, with_section: Dictionary, edit: Dictionary = {}) -> void:
	api = over
	part_id = of_part
	section = with_section
	if not edit.is_empty():
		feature_id = str(edit["id"])
		answer = edit
		state = FrameState.new(edit["state"])
		_accepted = state
		before = state


func end() -> void:
	## Nothing that is answered from now on is anybody's.
	ended = true


# --- What the user does --------------------------------------------------------------------

func can_undo() -> bool:
	return not _undo.is_empty() and not closing


func can_redo() -> bool:
	return not _redo.is_empty() and not closing


func set_focus(to: Dictionary) -> void:
	if closing or ended:
		return
	focus = {} if to.get("members", [0]).is_empty() else to
	_step = null
	hint = ""
	picking_sketch = false
	changed.emit()


func change(next: FrameState, step: Variant = null) -> bool:
	## Makes `next` the frame. False when it is that already. Changes one after the other with the same `step` (a number that is stepped) are undone together.
	if closing or ended or next.same(state):
		return false
	if step == null or step != _step or _undo.is_empty():
		_undo.append(state)
	_step = step
	steps += 1
	_redo.clear()
	_become(next)
	return true


func undo() -> void:
	if can_undo():
		_step = null
		steps += 1
		_redo.append(state)
		_become(_undo.pop_back())


func redo() -> void:
	if can_redo():
		_step = null
		steps += 1
		_undo.append(state)
		_become(_redo.pop_back())


func say(why: String) -> void:
	hint = why
	changed.emit()


func set_section(choice: Dictionary) -> void:
	section = choice
	changed.emit()


func set_picking_sketch(on: bool) -> void:
	picking_sketch = on
	hint = ""
	changed.emit()


func retry() -> void:
	_become(state)


func _become(next: FrameState) -> void:
	state = next
	error = ""
	hint = ""
	can_retry = false
	_start()
	changed.emit()


# --- The calls ------------------------------------------------------------------------------

func working() -> bool:
	return _running


func is_changed() -> bool:
	## The part is not as it was when the frame was opened (a new one: there is something in it).
	return not state.is_empty() if before == null else not state.same(before) or not went.is_empty()


func _behind() -> bool:
	# Unsure whether the last call was done: the frame is sent again even when it is back to what was taken before.
	return not state.is_empty() if feature_id == "" else _unsure or not state.same(_accepted)


func _start() -> void:
	if not _running and _behind():
		_running = true
		_catch_up()


func _catch_up() -> void:
	while not ended and not _cancelling and not can_retry and _behind():
		var sent := state
		var r := await _send(sent)
		if ended:
			break
		if not r["ok"]:
			if r["refused"].is_empty():
				_unsure = true
				error = r["words"]
				can_retry = true
			else:
				_take_refusal(r, sent)
			changed.emit()
			continue
		if state.same(sent): # (else something was chosen meanwhile, and what the server filled in is for an older frame)
			state = _accepted
		changed.emit()
		if not _cancelling:
			taken.emit()
	_running = false
	_quiet.emit()
	changed.emit()


func _send(sent: FrameState) -> Dictionary:
	if feature_id == "" and _unsure:
		var looked := await _look_for_made()
		if not looked["ok"] or ended:
			return looked
	var r: Dictionary
	var is_new := feature_id == ""
	if is_new:
		for s in sent.sources():
			_sent_ids.append(str(s["id"]))
		r = await api.create(part_id, sent.json, _insert_before)
	else:
		r = await api.put_state(part_id, feature_id, sent.json)
		if r["code"] == 404 and not ended: # it did go (or somebody else deleted it), and the user went on with it: it is made again
			var left: Variant = await api.feature_ids(part_id)
			if ended or left == null: # (then it is asked again)
				return r
			_gone_elsewhere = not _perhaps_gone
			_has_gone()
			if _gone_elsewhere:
				still_here = left
			var behind := after.filter(func(id: String) -> bool: return left.has(id))
			_insert_before = "" if behind.is_empty() else behind[0]
			if sent.is_empty() or _gone_elsewhere and _cancelling: # (as was asked; and after Cancel it stays as others left it)
				_accepted = sent
				return {"ok": true}
			return await _send(sent)
	if r["ok"] and not ended:
		_perhaps_gone = false
		_take(r["value"])
		_unsure = false
		if is_new:
			made.emit(feature_id)
	return r


func _has_gone() -> void:
	## The frame is not there any more, nor what was built on it.
	for id in _would_go + [feature_id]:
		if not went.has(id):
			went.append(id)
	_would_go = []
	feature_id = ""
	_unsure = false
	_perhaps_gone = false


func _look_for_made() -> Dictionary:
	var r: Dictionary = await api.find_made(part_id, _sent_ids)
	if r["ok"] and r["value"] != null and not ended:
		_take(r["value"])
		made.emit(feature_id)
	return r


func _take(got: Dictionary) -> void:
	feature_id = str(got["id"])
	if not own_ids.has(feature_id):
		own_ids.append(feature_id)
	answer = got
	_accepted = FrameState.new(got["state"])
	focus = _still_there(focus)


func _still_there(was: Dictionary) -> Dictionary:
	## A member can be gone, and a joint can have lost or gained an end.
	if was.has("members"):
		var here := {}
		for m in answer["members"]:
			for id in m["line_ids"]:
				here[id] = true
		var left: Array = was["members"].filter(func(id: String) -> bool: return here.has(id))
		return {"members": left} if not left.is_empty() else {}
	if was.has("joint"):
		var best := {}
		var most := 1
		for j in answer["joints"]:
			var shared: int = j["ends"].filter(was["joint"].has).size()
			if shared > most:
				best = {"joint": j["ends"]}
				most = shared
		return was if most == was["joint"].size() and best["joint"].size() == most else best
	return was


func focused_joint() -> Dictionary:
	## The joint the panel is about, as it is built, or {}.
	if focus.has("joint") and not answer.is_empty():
		for j in answer["joints"]:
			if FrameLayout.same_ends(j["ends"], focus["joint"]):
				return j
	return {}


func _take_refusal(r: Dictionary, sent: FrameState) -> void:
	## Leaves out what the server will not have of `sent`, here and in the history. What was chosen since then stays, and is sent next.
	error = r["words"]
	_step = null
	steps += 1
	var had := _accepted.sources().map(func(s: Dictionary) -> String: return str(s["id"]))
	var blamed := str(r["refused"].get("source_id", ""))
	var bad := sent.sources().filter(func(s: Dictionary) -> bool: return blamed != "" and str(s["id"]) == blamed)
	var named := not bad.is_empty()
	if not named:
		bad = sent.sources().filter(func(s: Dictionary) -> bool: return not had.has(str(s["id"])))
	var ids := bad.map(func(s: Dictionary) -> String: return str(s["id"]))
	# A frame that was deleted elsewhere is being made again: the server has none to go back to, and what it took last may be what it refuses now.
	var again := feature_id == "" and not _accepted.is_empty()
	if again and not named and sent.same(_accepted):
		can_retry = true
		return
	if again and named:
		_accepted = ids.reduce(func(left: FrameState, id: String) -> FrameState: return left.without_source(id), _accepted)
	if not bad.is_empty() and (again and named or not bad.any(func(s: Dictionary) -> bool: return FrameState.whole_sketch_of(s) != "")):
		var without := func(of: FrameState) -> FrameState: return ids.reduce(func(left: FrameState, id: String) -> FrameState: return left.without_source(id), of)
		state = without.call(state)
		_undo = _undo.map(without)
		_redo = _redo.map(without)
	else:
		# A whole sketch took the place of its single lines, and a change to one names no source: back to what the server took last.
		var asked := state
		state = _accepted.with_changes(sent, asked, ids)
		# What came after it has it, too.
		var i := _undo.rfind_custom(func(s: FrameState) -> bool: return s.same(sent)) + 1
		while i > 0 and i < _undo.size():
			_undo[i] = _accepted.with_changes(sent, _undo[i], ids)
			i += 1
		var stays := func(s: FrameState) -> bool: return not s.same(sent) and not s.sources().any(func(one: Dictionary) -> bool: return ids.has(str(one["id"])))
		_undo = _undo.filter(stays)
		_redo = _redo.filter(stays)
	# A step that changes nothing any more is no step.
	for history in [_undo, _redo]:
		while not history.is_empty() and history[-1].same(state):
			history.pop_back()


# --- The way out ------------------------------------------------------------------------------

func settled() -> void:
	## All that was asked for has been answered.
	while _running:
		await _quiet


func finish() -> bool:
	## Done. False when the server does not have the frame as it is: it stays open, with `error`. A frame without lines is no feature, and goes.
	if closing or ended:
		return false
	closing = true
	can_retry = false
	error = ""
	_start()
	changed.emit()
	await settled()
	# An error by now is about the last pulls: the user is to see it.
	if error == "" and not _behind() and (not state.is_empty() or await _remove()):
		return true
	closing = false
	changed.emit()
	return false


func cancel() -> bool:
	## A new frame goes, one that was there is put back. False when the server could not be reached: it stays open, with `error`.
	if closing or ended:
		return false
	closing = true
	_cancelling = true
	changed.emit()
	await settled()
	var done := true
	if before != null and feature_id == "" and _unsure: # (making it again got no answer)
		var looked := await _look_for_made()
		done = looked["ok"]
		error = looked["words"]
		_unsure = not done
	if not done:
		pass
	elif before == null:
		done = await _remove()
	elif feature_id == "" and _gone_elsewhere:
		pass
	elif not _accepted.same(before) or _unsure or feature_id == "":
		var r := await _send(before)
		done = r["ok"]
		error = "" if done else r["words"]
		if not done and r["unsure"]:
			_unsure = true # (it may have been put back all the same: then what is here is sent again)
	if not done:
		closing = false
		_cancelling = false
		changed.emit()
	return done


func _remove() -> bool:
	if feature_id == "" and _unsure:
		var looked := await _look_for_made()
		if not looked["ok"]:
			error = looked["words"]
			return false
	if feature_id == "":
		return true
	if not _agreed:
		var going: Dictionary = await api.goes_with(part_id, feature_id)
		if not going["ok"] and going["code"] != 404:
			error = going["words"]
			return false
		_would_go = going["value"].get("feature_ids", []) if going["ok"] else []
		var others := _would_go.size() - 1
		if others > 0:
			_agreed = true
			error = "%d other %s built on this frame and would go too. Press it again to take all of it away." % [others, "feature is" if others == 1 else "features are"]
			return false
	var r: Dictionary = await api.delete(part_id, feature_id)
	if r["ok"] or r["code"] == 404: # (gone already)
		_has_gone()
		return true
	error = r["words"]
	if r["unsure"]:
		_unsure = true
		_perhaps_gone = true
	return false
