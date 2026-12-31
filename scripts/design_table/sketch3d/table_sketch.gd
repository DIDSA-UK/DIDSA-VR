extends RefCounted
## A 3D sketch on the design table, from "New 3D sketch" to "Exit sketch": what the hand, the buttons and the deck do to the session (session.gd), and when what is
## drawn is drawn again. The table's editor (table_editor.gd) owns one of these for as long as the table lives and calls it where a 3D sketch is not a 2D one.
##
##   hover()                            each frame while one is open
##   press(), release(), back()         the trigger and B
##   stick(at)                          the right stick
##   options(), on_option(id)           the Properties panel
##   exit(), cancel()                   Exit sketch and Cancel; false when the server did not do it, and then the sketch stays open
##   leave()                            the part goes: the sketch is saved behind the user's back

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const Words := preload("res://scripts/design_table/sketch3d/words.gd")
const Things := preload("res://scripts/design_table/sketch3d/things.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const Notes := preload("res://scripts/design_table/sketch3d/notes.gd")
const Rules := preload("res://scripts/design_table/sketch3d/proposal.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Session := preload("res://scripts/design_table/sketch3d/session.gd")
const Choosing := preload("res://scripts/design_table/sketch3d/choosing.gd")
const PointDrag := preload("res://scripts/design_table/sketch3d/point_drag.gd")
const Hand := preload("res://scripts/design_table/sketch3d/hand.gd")
const OnPart := preload("res://scripts/design_table/sketch3d/on_part.gd")
const View := preload("res://scripts/design_table/sketch3d/view.gd")
const Pad := preload("res://scripts/design_table/sketch3d/pad.gd")
const Feel := preload("res://scripts/design_table/sketch3d/feel.gd")
const Visibility := preload("res://scripts/design_table/visibility.gd")
const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const TYPE := "sketch_3d" ## the feature's type, and what the server lists when it has them
const ROUTE := "sketch-3d-features"
const ARM_MS := 4000 ## how long Cancel stays armed, as the BUILD tree's Delete
const HELD := "That point can not move: its sizes and relations hold it" ## (the app's words)
const NO_SERVER := "This server does not have 3D sketches. Update it to draw one."

var editor: Node
var table: Node3D
var session: Session = null ## null while none is open
var choosing: Choosing = null
var view: View = null
var pad: Pad = null
var hand := Hand.new()
var on_part: OnPart = null ## the bodies under it, and picking a plane or a face to draw on
var busy := false ## Exit or Cancel is waiting for the server
var pointed := "" ## Select: the line, point, size or relation the hand is on
var part_pointed: Targets.Caught = null ## Select, with something selected and no line or point under the hand: what of the part it is on
var dragging := {} ## Select, while the trigger is down on a point: {id, drag (null when it can not move), from (its place), moved}

var _before := "" ## the sketch as it was opened, as JSON: for Undo on the feature
var _seat: Node3D = null ## the arena node of the part it is drawn on
var _opening := 0 ## counts, so that a late answer to an earlier request opens nothing
var _trigger_down := false
var _flicked := false
var _armed_until := 0
var _snap_seen := true
var _infer_seen := true
var _shapes_seen: RefCounted = null
var _tiles := []
var _dirty := {} ## what has to be drawn again: "sketch", "marks", "notes", "live", "words"
var _drawn_state: State = null
var _drawn_held := {}
var _lit := []
var _pointing := false ## the hand points at the sketch
var _notice := ""
var _box := AABB()
var _box_key := []
var _distance := 0.0


func setup(of_editor: Node, of_table: Node3D) -> void:
	editor = of_editor
	table = of_table


func is_open() -> bool:
	return session != null


# In.

func can_start() -> bool:
	return editor.server_has(TYPE)


func start() -> bool:
	## The deck's "New 3D sketch".
	if not await _may_open("New 3D sketch"):
		return false
	return await _open(func() -> Dictionary: return await Session.create(editor.api, editor.part_id, not table.is_blank()), "Starting a 3D sketch...")


func reopen(feature_id: String) -> bool:
	## From its row in the BUILD tree.
	if not await _may_open("Edit"):
		return false
	return await _open(func() -> Dictionary: return await Session.open(editor.api, editor.part_id, feature_id, not table.is_blank()), "Opening the 3D sketch...")


func _may_open(button: String) -> bool:
	if table.table_copy == null or editor.part_id == "":
		table.set_status("Put a part on the table first: carry one over it and let go, or pick one in the tree.")
		return false
	if editor.state == "opening":
		return false
	if editor.session != null or is_open():
		table.set_status("A sketch is open. Press Exit sketch first, then %s." % button)
		return false
	if editor.sketch_3d_blocks(button): # (a frame is)
		return false
	await editor.load_server_features()
	if not can_start():
		table.set_status(NO_SERVER)
		UiFeedback.haptic(table._right, "error")
		return false
	return table.table_copy != null and not is_open() and editor.session == null and editor.state != "opening"


func _open(request: Callable, waiting: String) -> bool:
	if table.active_tool != "":
		table.manager.deactivate()
	var part_id: String = editor.part_id
	_opening += 1
	var mine := _opening
	editor.set_state("opening")
	table.set_status(waiting)
	var answer: Dictionary = await request.call()
	var opened: Session = answer["session"]
	if mine != _opening or table.table_copy == null or editor.part_id != part_id:
		# Another part is on the table by now. A new sketch is not left behind.
		if opened != null:
			if opened.is_new:
				await opened.cancel()
			opened.close()
		return false
	if opened == null:
		editor.set_state("pick_plane")
		table.set_status("Couldn't open a 3D sketch: %s" % answer["words"])
		UiFeedback.haptic(table._right, "error")
		return false
	_enter(opened)
	return true


func _enter(opened: Session) -> void:
	session = opened
	choosing = Choosing.new(session)
	_before = JSON.stringify(session.drawing.state.to_json())
	busy = false
	dragging = {}
	pointed = ""
	part_pointed = null
	hand.forget()
	_armed_until = 0
	_notice = ""
	_box_key = []
	_drawn_state = null
	session.drawing.snap = table.snap_enabled
	session.drawing.infer = table.infer_enabled
	_snap_seen = table.snap_enabled
	_infer_seen = table.infer_enabled
	_seat = table.seated
	view = View.new()
	table.table_copy.add_child(view)
	view.setup(table.ui.tokens)
	pad = Pad.new()
	pad.setup(table.ui.tokens)
	pad.pressed.connect(on_pad)
	table.ui.set_sketching_3d(pad)
	session.changed.connect(_on_changed)
	if editor.markers != null:
		editor.markers.set_markers_visible(false)
	on_part = OnPart.new(editor, table, session)
	_shapes_seen = session.shapes
	editor.set_state(TYPE)
	editor.clear_part_selection() # its drawer would stand before the sketch, and B is the sketch's now
	var unknown := Things.unknown_kinds(session.drawing.state)
	_all_dirty()
	_refresh_panels()
	if not unknown.is_empty():
		table.set_status("This sketch has something this app does not know (%s). It is kept as it is, but not shown." % ", ".join(unknown))
	elif session.is_new:
		table.set_status("Draw: point with the tip or the laser and pull the trigger. B ends the lines. Exit sketch keeps it.")
	else:
		table.set_status("3D sketch open. Draw on, or press Select to change what is there, then Exit sketch.")


# Out.

func exit() -> bool:
	## Saves and closes. False when the server does not have it all: the sketch stays open, and the words say why.
	if session == null or busy:
		return false
	var s := session
	_drop_drag()
	_set_busy(true, "Saving the sketch...")
	var seat: Variant = _seat
	var saved: bool = await s.save()
	if s != session:
		_went_meanwhile(s, seat, saved, "saved whole")
		return false
	_set_busy(false)
	if not saved:
		_stay_open(s, "The sketch could not be saved")
		return false
	var state := s.drawing.state
	var after := JSON.stringify(state.to_json())
	var changed := s.feature_id != "" and (s.is_new or after != _before)
	if changed:
		if s.is_new:
			editor.feature_stack.append(s.feature_id)
			editor.created_requests[s.feature_id] = {"type": TYPE, "route": ROUTE, "body": {"state": state.to_json()}}
		else:
			editor.feature_stack.append({"kind": "edit", "id": s.feature_id, "type": TYPE, "payload": {"state": JSON.parse_string(_before)}, "redo_payload": {"state": state.to_json()}})
		editor.redo_stack.clear() # a new action: what was taken back can't be put back any more
	_close()
	if table.build.index_of(s.feature_id) >= 0:
		table.build.row(s.feature_id)["state"] = state.to_json() # (the list is only read again after the part is rebuilt)
	if s.feature_id == "":
		table.build.reload()
		table.set_status("Nothing was drawn, so there is no new sketch.")
		return true
	UiFeedback.haptic(table._right, "confirm")
	if not changed:
		table.set_status("3D sketch closed. Nothing was changed.")
		return true
	editor.sketch_changed()
	table.set_status("Rebuilding the part...")
	var on_table: Node3D = table.seated
	var rebuilt: bool = await editor.refresh_geometry()
	if not is_instance_valid(table):
		return true
	if not is_instance_valid(on_table) or table.seated != on_table: # it left meanwhile, and what was said of that stands
		table._main.mark_dirty()
		return true
	if rebuilt:
		table.notify_edited(editor.part_id, editor._edited_nodes)
		var kept := "3D sketch kept." if s.is_new else "3D sketch updated."
		table.set_status(kept + (" The part has no body yet, only sketches." if table.is_blank() else ""))
	else:
		table.build.reload()
		table.set_status("The 3D sketch is kept, but the part's shape couldn't be fetched again.")
	return true


func cancel() -> bool:
	## Puts the sketch back as it was opened, or takes a new one away. What was changed is lost, so a second press is asked for. False when the server did not.
	if session == null or busy:
		return false
	var s := session
	_drop_drag()
	if s.is_changed() and Time.get_ticks_msec() > _armed_until:
		_armed_until = Time.get_ticks_msec() + ARM_MS
		table.set_status("Press Cancel again to lose what you changed since this sketch was opened.")
		UiFeedback.haptic(table._right, "press")
		return false
	_armed_until = 0
	_set_busy(true, "Putting the sketch back...")
	var seat: Variant = _seat
	var put_back: bool = await s.cancel()
	if s != session:
		_went_meanwhile(s, seat, put_back, "put back")
		return false
	_set_busy(false)
	if not put_back:
		_stay_open(s, "The sketch could not be put back")
		return false
	_close()
	table.build.reload()
	UiFeedback.haptic(table._right, "close")
	table.set_status("The new sketch is taken away." if s.is_new else "The sketch is as it was.")
	return true


func _stay_open(s: Session, what: String) -> void:
	var why := s.notice()
	_notice = why # said here, with what it is about
	table.set_status("%s, so it stays open.%s" % [what, "" if why == "" else " " + why])
	UiFeedback.haptic(table._right, "error")
	_all_dirty()


func leave() -> void:
	## The part goes from the table, or the table closes: nothing half open stays behind. What was drawn is kept, as with a 2D sketch, and a new sketch with nothing in
	## it goes.
	_opening += 1
	if session == null:
		return
	var s := session
	var waits := busy
	_drop_drag()
	_detach()
	busy = false
	if not waits: # (else Exit or Cancel is at it already, and goes on)
		_save_behind(s, _seat)


func _save_behind(s: Session, seat: Variant) -> void:
	var changed := s.is_changed()
	var saved: bool = await s.save()
	s.close()
	if not is_instance_valid(table):
		return
	if changed:
		table._main.mark_dirty()
		editor.show_part_in_world(s.part_id, seat, not saved) # (the part went back to the world before this was saved)
	if not saved:
		_say_lost(s, "saved whole")


func _went_meanwhile(s: Session, seat: Variant, done: bool, what: String) -> void:
	## The part left the table while Exit or Cancel waited for the server.
	s.close()
	if not is_instance_valid(table):
		return
	table._main.mark_dirty()
	editor.show_part_in_world(s.part_id, seat, not done) # (what the part took to the world with it was read before this was done)
	if not done:
		_say_lost(s, what)


func _say_lost(s: Session, what: String) -> void:
	table.set_status("The 3D sketch that was open could not be %s. %s" % [what, s.notice()])
	UiFeedback.haptic(table._right, "error")


func dropped(feature_ids: Array) -> void:
	## Features were deleted in the BUILD tree: with the open sketch among them there is nothing left to save.
	if session != null and feature_ids.has(session.feature_id):
		_close()


func _set_busy(on: bool, words := "") -> void:
	busy = on
	if words != "":
		table.set_status(words)
	_refresh_panels()


func _detach() -> void:
	if session.changed.is_connected(_on_changed):
		session.changed.disconnect(_on_changed)
	on_part.close()
	on_part = null
	session = null
	choosing = null
	dragging = {}
	pointed = ""
	part_pointed = null
	_trigger_down = false
	_pointing = false
	if view != null and is_instance_valid(view):
		view.queue_free()
	view = null
	table.ui.set_sketching_3d(null)
	if pad != null and is_instance_valid(pad):
		pad.queue_free()
	pad = null


func _close() -> void:
	## The sketch is done with: back to choosing a plane or a tool.
	session.close()
	_detach()
	if editor.markers != null:
		editor.markers.set_markers_visible(true)
	table._show_tool_in_props(table.active_tool)
	editor.sync_undo_redo()
	editor.set_state("pick_plane")


# Each frame.

func hover() -> void:
	## Where the hand points, and what is drawn of it. Costs next to nothing while neither the hand nor the sketch changes.
	if view == null or not is_instance_valid(view):
		return
	var part: Transform3D = table.table_copy.global_transform
	if view.fit(part.basis.x.length()):
		_dirty["notes"] = true
		_dirty["live"] = true
	_read_switches()
	if session.shapes != _shapes_seen: # the bodies changed
		_shapes_seen = session.shapes
		part_pointed = null
		choosing.part_changed()
		_after_choice()
	var right: XRController3D = table._right
	var on_panel: bool = right.get_meta("ui_hover", false) and dragging.is_empty()
	var holds: bool = right.get_meta("table_part_held", false)
	var before := _pointing
	_pointing = false
	hand.cut = editor.clip.box if editor.clip.active else null
	if not on_panel and not busy:
		var at := right.global_transform
		if holds:
			_give(hand.aims(at, table._camera.global_transform, part, true))
		elif hand.choose(at, part, _reach_box(), session.drawing.is_drawing(), _trigger_down, _squares()) != Hand.With.NOTHING:
			_pointing = true
			_give(hand.aims(at, table._camera.global_transform, part, false))
	if on_part.picking and not _pointing and not holds:
		on_part.look_away()
		hand.forget() # (so that a hand that comes back is asked again)
	if _pointing != before:
		_dirty["live"] = true
		_dirty["words"] = true
	if session.notice() != _notice:
		_notice = session.notice()
		_dirty["words"] = true
		if _notice != "":
			table.set_status(_notice)
			UiFeedback.haptic(right, "error")
	_draw()
	if _pointing:
		if not dragging.is_empty():
			right.set_meta("ui_hover", false) # a drag goes on across a panel
		editor.hovering = editor._claim(_distance if hand.with == Hand.With.LASER else Feel.TIP_AHEAD)


func _give(aims: Array) -> void:
	for one in aims:
		session.aim_at(one[0], one[1])
		_dirty["live"] = true
		_dirty["words"] = true
	if aims.is_empty():
		return
	if on_part.picking:
		if on_part.look(session.aim):
			UiFeedback.haptic(table._right, "hover")
		return
	if not session.selecting:
		return
	if not dragging.is_empty():
		_drag()
		return
	var on := _thing_at(session.aim) if _pointing else ""
	var of_part := session.shapes.at(session.aim) if on == "" and _pointing and choosing.has_any() else null
	if on != pointed or not _same_thing(of_part, part_pointed):
		pointed = on
		_dirty["marks"] = true
		if on != "" or of_part != null:
			UiFeedback.haptic(table._right, "hover")
	part_pointed = of_part


static func _same_thing(a: Targets.Caught, b: Targets.Caught) -> bool:
	## Whether two aims are on the same thing of the part.
	if a == null or b == null:
		return a == b
	return is_same(a.part_point, b.part_point) and is_same(a.face, b.face) and is_same(null if a.piece == null else a.piece.edge, null if b.piece == null else b.piece.edge)


func _read_switches() -> void:
	## Snap and Infer are the deck's, the labels' tiles the Visibility drawer's.
	if table.snap_enabled != _snap_seen:
		_snap_seen = table.snap_enabled
		if session.drawing.snap != _snap_seen:
			session.adjust(func(d: Drawing) -> void: d.toggle_snap())
	if table.infer_enabled != _infer_seen:
		_infer_seen = table.infer_enabled
		if session.drawing.infer != _infer_seen:
			session.adjust(func(d: Drawing) -> void: d.toggle_infer())
	var tiles := [table.build.visibility.is_on(Visibility.DIMENSIONS), table.build.visibility.is_on(Visibility.CONSTRAINTS)]
	if tiles != _tiles:
		_tiles = tiles
		_dirty["notes"] = true


func _reach_box() -> AABB:
	## The sketch, the place that is drawn from and the part, in mm: what the hand has to be near.
	var base: Variant = session.drawing.base()
	var key := [session.drawing.state, base, table.table_copy.mesh]
	if key != _box_key:
		_box_key = key
		_box = AABB() if table.is_blank() else table.part_box()
		for at in session.drawing.state.places().values():
			_box = _box.expand(G.vec(at))
		if base != null:
			_box = _box.expand(G.vec(base))
	return _box


func drawn_box() -> Variant:
	## A box round what is drawn, in mm, or null while there is nothing.
	var box: Variant = null
	for at in session.drawing.state.drawn_places():
		box = AABB(at, Vector3.ZERO) if box == null else box.expand(at)
	return box


func _squares() -> Array:
	## The planes that can be picked now, which may stand far from the part.
	return editor.markers.shown_boxes() if is_picking_plane() and editor.markers != null and is_instance_valid(editor.markers) else []


func is_picking_plane() -> bool:
	return is_open() and on_part.picking


func _thing_at(aim: Aim) -> String:
	## A size or a mark that is hit, else the nearest point, else the nearest line, else a size or a mark that is nearly hit.
	var id := view.note_at(aim, 0.0)
	if id != "":
		return id
	var near := Targets.new(session.drawing.state, Targets.Part.new(), aim) # (the part has its turn when nothing of the sketch is there: `part_pointed`)
	var point := near.point()
	if point != null and point.point_id != "":
		return point.point_id
	var line := near.on_piece(Callable())
	return view.note_at(aim, Feel.NOTE_SLACK) if line == null else line.line_id()


# What is drawn.

func _all_dirty() -> void:
	for key in ["sketch", "marks", "notes", "live", "words"]:
		_dirty[key] = true


func _on_changed() -> void:
	choosing.refresh()
	if not dragging.is_empty() and not session.drawing.state.has(dragging["id"]):
		dragging = {}
	_all_dirty()
	_refresh_panels()


func held_points() -> Dictionary:
	## The points that nothing can move any more, by the last answer.
	var free := {}
	for id in Words.list(session.answer, "free_point_ids"):
		free[id] = true
	var out := {}
	var shared: Variant = session.answer.get("shared")
	if shared is Dictionary:
		for id in shared:
			if not free.has(id):
				out[id] = true
	return out


func _draw() -> void:
	if _dirty.is_empty():
		return
	var state := session.drawing.state
	var lit := [choosing.selection() + ([] if choosing.sizing.is_empty() or choosing.sizing["is_new"] else [choosing.sizing["size"]["id"]]) if session.selecting else [], session.blamed()]
	if _dirty.has("sketch"):
		var held := held_points()
		if state != _drawn_state or held != _drawn_held:
			_drawn_state = state
			_drawn_held = held
			view.show_sketch(state, held, {} if dragging.is_empty() else dragging["places"])
			_dirty["marks"] = true
			_dirty["notes"] = true
	if lit != _lit:
		_lit = lit
		_dirty["marks"] = true
		_dirty["notes"] = true
	if _dirty.has("marks"):
		var of_part := []
		if part_pointed != null:
			of_part.append([part_pointed, Color(table.ui.tokens.accent, 0.7)])
		if choosing.to_part != null:
			of_part.append([choosing.to_part, table.ui.tokens.warn])
		view.show_marks(state, lit[0], pointed, lit[1], of_part)
		view.light_notes(lit[0], pointed, lit[1])
	if _dirty.has("notes"):
		var shown := state if _tiles.is_empty() or _tiles[0] else state.with({"sizes": state.sizes.filter(func(z: Dictionary) -> bool: return lit[1].has(z["id"]) or lit[0].has(z["id"]))})
		var added: Dictionary = choosing.sizing["size"] if not choosing.sizing.is_empty() and choosing.sizing["is_new"] else {}
		view.show_notes(Notes.place(shown, session.selecting and (_tiles.is_empty() or _tiles[1]), view.mm, lit[0] + lit[1], added), lit[0], pointed, lit[1])
	if _dirty.has("live"):
		_draw_live()
	if _dirty.has("words"):
		_say()
	_dirty.clear()


func _draw_live() -> void:
	if session.selecting:
		view.clear_live()
		if not dragging.is_empty() and dragging["moved"]:
			view.show_drag(session.drawing.state.moved(dragging["places"]), dragging["places"], _drawn_held)
		_distance = _distance_to(part_pointed.at if part_pointed != null else session.drawing.state.place_of(pointed)) if session.aim != null else 0.0
		return
	if on_part.picking:
		view.show_picked(on_part.under.get("face") if _pointing else null)
		_distance = _distance_to(on_part.under.get("at")) if session.aim != null else 0.0
		return
	var warned := []
	for w in Words.list(session.answer, "warnings"):
		var at: Variant = session.drawing.state.place_of(str(w.get("point_id", "")))
		if at != null:
			warned.append(at)
	# With the hand on the deck the line stays, since that is where its length is typed. With the hand nowhere near, there is none.
	var look: Session.Look = session.look() if session.aim != null and (_pointing or in_tool() or table._right.get_meta("ui_hover", false)) else null
	view.show_live(session.drawing, look, session.aim if _pointing else null, warned)
	pad.refresh(session, choosing, busy, false)
	table.poke_render()
	if look != null:
		_distance = _distance_to(look.proposal.end if look.proposal is Rules.Proposal else null)


func _distance_to(at: Variant) -> float:
	## How long the laser is drawn, in the world: to what it is on, else to the depth of the sketch's middle.
	var aim := session.aim
	var middle := _box.get_center() if aim.cut == null else aim.cut.middle()
	return maxf(aim.depth_of(G.from(middle) if at == null else at), 0.0) * view.mm


func _say() -> void:
	## The words at the hand, and the same in the Properties panel.
	var says := choosing.says() if session.selecting else ""
	var keeps := ""
	if on_part.picking:
		says = session.drawing.note if session.drawing.note != "" else OnPart.PICK
	elif not session.selecting and (_pointing or in_tool()) and session.aim != null: # (a tool's numbers are typed with the hand on the deck)
		says = session.look().says
		keeps = session.look().keeps
	var line := says + ("" if keeps == "" or not in_tool() else ". " + keeps)
	if says != "" and _notice == "" and not busy and line != table.status() and (_pointing or session.selecting or on_part.picking or in_tool()):
		table.set_status(line)
	if _pointing:
		view.show_says(Hand.tip_of(table._right.global_transform), says, keeps, _notice)
	else:
		view.hide_says()


func _refresh_panels() -> void:
	if session == null:
		return
	pad.refresh(session, choosing, busy, on_part.picking)
	table.props.set_tool("3D sketch: %s" % (Drawing.TOOL_WORDS[session.drawing.tool] if in_tool() else ("Select" if session.selecting else "Draw")), "", table.ui.tokens.accent)
	editor._update_options()
	editor.sync_undo_redo()
	table.poke_render()


# The controller.

func press() -> void:
	## The trigger, with the hand on the sketch (`editor.hovering`).
	if session == null or busy or session.aim == null:
		return
	_trigger_down = true
	if on_part.picking:
		var got := on_part.pick(session.aim)
		UiFeedback.haptic(table._right, "confirm" if got else "error")
		if got:
			table.set_status("Drawing on the picked %s." % ("face" if session.drawing.plane.ref != null and session.drawing.plane.ref.has("face_ref") else "plane"))
		return
	if not session.selecting:
		var next: Variant = session.look().proposal
		if next is Rules.Cannot:
			UiFeedback.haptic(table._right, "error")
		session.trigger()
		return
	var on := pointed
	if on == "" and part_pointed != null and not choosing.selection().is_empty():
		choosing.choose_part(part_pointed)
		_after_choice()
		return
	if on == "":
		if choosing.has_any() and choosing.sizing.is_empty():
			choosing.clear() # a pull on nothing lets go, as on the part
		elif not choosing.sizing.is_empty():
			choosing.cancel_size()
		_after_choice()
		return
	if session.drawing.state.place_of(on) == null:
		choosing.choose(on)
		_after_choice()
		return
	var shared: Variant = session.answer.get("shared")
	var may: bool = PointDrag.can_move(shared if shared is Dictionary else {}, on)
	var from: PackedFloat64Array = session.drawing.state.place_of(on)
	dragging = {"id": on, "from": from, "places": {}, "started": false, "moved": false, "off": session.aim.from_point(from), # (what the hand is off the point it caught, and stays off it)
			"drag": PointDrag.new(session.drawing.state, on, shared if shared is Dictionary else {}) if may else null}


func _drag() -> void:
	var drag: PointDrag = dragging["drag"]
	if drag == null:
		if not dragging["moved"] and session.aim.gap(dragging["from"]) > Aim.POINT * 1.5:
			dragging["moved"] = true
			choosing.said = HELD
			UiFeedback.haptic(table._right, "error")
			_dirty["words"] = true
		return
	var aim: Aim = session.aim.moved_by(G.sub(G.v(0, 0, 0), dragging["off"]))
	if not dragging["started"] and aim.gap(dragging["from"]) < Feel.DRAG_START:
		return # a hand that trembles while it picks
	dragging["started"] = true
	drag.move_to(aim, session.drawing.snap)
	var places := drag.places()
	if places == dragging["places"]:
		return
	var others: bool = places.keys() != dragging["places"].keys()
	dragging["places"] = places
	dragging["moved"] = true # (a hand that went where the point can not go only picks it)
	if others:
		_drawn_state = null
		_dirty["sketch"] = true
	choosing.said = "" if places.is_empty() else "To %s" % Choosing.place_words(drag.to)
	_dirty["live"] = true
	_dirty["words"] = true


func release() -> void:
	## The trigger is let go: the end of a drag, which is one Undo, or a pull on a point.
	_trigger_down = false
	if dragging.is_empty():
		return
	var was := dragging
	dragging = {}
	if session == null:
		return
	if not was["moved"]:
		choosing.choose(was["id"])
		_after_choice()
		return
	var places: Dictionary = was["places"]
	_drawn_state = null
	if was["drag"] != null:
		choosing.said = ""
	if not places.is_empty():
		session.change([Steps.move({was["id"]: places[was["id"]]})], places)
		UiFeedback.haptic(table._right, "confirm")
	_after_choice()


func _drop_drag() -> bool:
	## The point goes back where it was.
	if dragging.is_empty():
		return false
	dragging = {}
	_drawn_state = null
	choosing.said = ""
	_all_dirty()
	return true


func owns_b() -> bool:
	## B is the sketch's while the hand is on it: it does not push the part away as well.
	return session != null and (_pointing or not dragging.is_empty())


func back() -> bool:
	## B: ends the run, or else goes one step back. It never leaves the sketch. False when it is not for the sketch: the hand is somewhere else in the room.
	if session == null or not (editor.hovering or table._right.get_meta("ui_hover", false) or not dragging.is_empty()):
		return false
	if busy:
		return true
	UiFeedback.haptic(table._right, "close")
	var d := session.drawing
	if _drop_drag():
		return true
	if on_part.picking:
		on_part.set_picking(false)
	elif session.selecting:
		if not choosing.sizing.is_empty():
			choosing.cancel_size()
		elif choosing.to_part != null:
			choosing.leave_part()
		elif choosing.has_any():
			choosing.clear()
		else:
			session.set_selecting(false)
		_after_choice()
	elif in_tool():
		var stepped := [false]
		session.adjust(func(of: Drawing) -> void: stepped[0] = of.step_back())
		if not stepped[0]:
			session.finish_run() # (that only ends the tool)
	elif d.is_drawing():
		session.finish_run()
	elif d.has_digits():
		var plane := d.plane
		session.set_plane(plane) # what was typed goes, the plane stays
	elif d.plane != null:
		session.set_plane(null)
	elif d.lock >= 0:
		session.adjust(func(of: Drawing) -> void: of.set_lock(-1))
	else:
		table.set_status("Nothing to go back from. Undo takes back what you drew, Exit sketch keeps it.")
	return true


func stick(at: Vector2) -> bool:
	## The right stick, left and right: one flick is one step through the locks, or through the planes while one is on. True when the stick is the sketch's.
	if session == null or not editor.hovering or busy or session.selecting or on_part.picking:
		_flicked = false
		return session != null and editor.hovering
	if absf(at.x) < Feel.FLICK_BACK:
		_flicked = false
	elif absf(at.x) >= Feel.FLICK_AT and not _flicked:
		_flicked = true
		var d := session.drawing
		var step := 1 if at.x > 0.0 else -1
		if in_tool() and d.tool not in [Drawing.Tool.PULL, Drawing.Tool.MIRROR]:
			return true
		if d.plane != null and not in_tool():
			var all := SketchPlane.main()
			session.set_plane(all[posmod(all.find(d.plane) + step, 3)] if all.has(d.plane) else all[0])
		else:
			session.adjust(func(of: Drawing) -> void: of.set_lock(posmod(of.lock + 1 + step, 4) - 1))
		UiFeedback.haptic(table._right, "press")
	return true


# The deck and the panel.

func on_pad(what: String) -> void:
	if session == null or busy:
		return
	UiFeedback.haptic(table._right, "press")
	if what != "cancel":
		_armed_until = 0
	_drop_drag()
	var parts := what.split(":")
	if on_part.picking and what in ["draw", "select", "axes", "XY", "YZ", "XZ"]:
		on_part.set_picking(false)
	elif on_part.picking and what not in ["exit", "cancel", "pick"]:
		return # (nothing is drawn while a plane is picked)
	match parts[0]:
		"exit":
			await exit()
		"cancel":
			await cancel()
		"draw":
			_set_selecting(false)
		"select":
			_set_selecting(true)
		"auto":
			session.adjust(func(d: Drawing) -> void: d.set_lock(-1))
		"x", "y", "z":
			var k := G.AXIS_KEYS.find(what)
			session.adjust(func(d: Drawing) -> void: d.set_lock(-1 if d.lock == k else k))
		"plane":
			if session.aim != null:
				session.set_plane(Drawing.facing(session.aim))
		"axes":
			session.set_plane(null)
		"XY", "YZ", "XZ":
			session.set_plane(SketchPlane.named(what))
		"pick":
			on_part.set_picking(not on_part.picking)
		"box":
			if session.selecting:
				if choosing.sizing.is_empty() and not choosing.size_to_type().is_empty():
					choosing.start_size(choosing.size_to_type())
				_after_choice()
			else:
				session.adjust(func(d: Drawing) -> void: d.set_field(parts[1].to_int()))
		"swap":
			session.adjust(func(d: Drawing) -> void: d.swap_fields())
		"plus":
			session.walk()
		"finish":
			session.finish_run()
		"line":
			session.trigger()
		"other":
			session.adjust(func(d: Drawing) -> void: d.toggle_other())
		"start_here":
			session.start_here()
		"key":
			if session.selecting:
				choosing.key(parts[1])
				_after_choice()
			else:
				session.key(parts[1])
		"tool":
			start_tool(parts[1].to_int())
		"tool_cancel":
			session.finish_run() # (with a tool on that only ends it)
		"tool_do":
			session.trigger()
		"tool_join":
			session.adjust(func(d: Drawing) -> void: d.toggle_join())
		"tool_feet":
			session.adjust(func(d: Drawing) -> void: d.toggle_feet())
		"tool_unbend":
			session.unbend()
		"flip":
			session.adjust(func(d: Drawing) -> void: d.flip_box(parts[1].to_int()))
		"set":
			choosing.set_size()
			_after_choice()
		"unset":
			choosing.cancel_size()
			_after_choice()
		"delete":
			choosing.delete()
			_after_choice()


func in_tool() -> bool:
	return session.drawing.tool != Drawing.Tool.DRAW


func start_tool(tool: int) -> void:
	## Pull, Mirror, Box frame, Split or Bend for what is selected. Once more on the one that is on ends it.
	if session.drawing.tool == tool:
		session.finish_run()
		return
	if not session.can_start(tool):
		return
	choosing.leave_part()
	pointed = ""
	part_pointed = null
	session.start_tool(tool)


func _tool_options() -> Array:
	## The same in the Properties panel.
	var d := session.drawing
	var list := []
	if in_tool():
		if d.tool == Drawing.Tool.PULL:
			list.append({"id": "s3t_join", "text": "Join corners", "toggle": true, "pressed": d.join, "group": "Pull"})
		elif d.tool == Drawing.Tool.BOX:
			list.append({"id": "s3t_feet", "text": "Bottom lines", "toggle": true, "pressed": d.feet, "group": "Box frame"})
		elif not is_nan(d.bend_there()):
			list.append({"id": "s3t_unbend", "text": "Take the bend off", "group": "Bend"})
		list.append({"id": "s3t_cancel", "text": "Leave %s" % Drawing.TOOL_WORDS[d.tool], "group": Drawing.TOOL_WORDS[d.tool]})
		return list
	for i in range(1, Drawing.TOOL_WORDS.size()):
		if session.can_start(i):
			var radius: float = Drawing.Bends.bend_radius(session.drawing.state, session.drawing.selection[0]) if i == Drawing.Tool.BEND else NAN
			list.append({"id": "s3t:%d" % i, "text": Drawing.TOOL_WORDS[i] if is_nan(radius) else "Bend, radius %s mm" % G.plain_number(radius, 2), "group": "Copy and shape"})
	return list


func _set_selecting(on: bool) -> void:
	on_part.set_picking(false)
	choosing.sizing = {}
	choosing.said = ""
	choosing.to_part = null
	pointed = ""
	part_pointed = null
	session.set_selecting(on)


func _after_choice() -> void:
	## What is selected or typed changed, which the session may not know of.
	if session == null:
		return
	_all_dirty()
	_refresh_panels()


func options() -> Array:
	return _tool_options() if in_tool() else choosing.options() + _tool_options()


func on_option(id: String) -> void:
	if session == null or busy:
		return
	_drop_drag()
	if id.begins_with("s3t"):
		on_pad({"s3t_join": "tool_join", "s3t_feet": "tool_feet", "s3t_unbend": "tool_unbend", "s3t_cancel": "tool_cancel"}.get(id, "tool:" + id.get_slice(":", 1)))
		return
	if id.begins_with("s3:") and not session.selecting:
		_set_selecting(true)
	elif id.begins_with("s3_size:") and not session.selecting:
		var chosen := choosing.selection() # the run just drawn: its size is typed in Select, with it still selected
		_set_selecting(true)
		session.select(chosen)
		choosing.options() # (the offers of that selection, in the same order)
	if choosing.on_option(id):
		_after_choice()


func summary() -> Array:
	## For the Properties panel's "Selected": what the server says about the sketch, and what is selected.
	return session.warnings() + ([choosing.selected()] if session.selecting and not choosing.selection().is_empty() else [])


# Undo and Redo: the table's own buttons, inside the sketch while it is open.

func undo() -> void:
	if busy or _drop_drag():
		return
	choosing.sizing = {}
	session.undo()


func redo() -> void:
	if not busy and dragging.is_empty():
		choosing.sizing = {}
		session.redo()
