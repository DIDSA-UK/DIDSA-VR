extends SceneTree
## A 3D sketch on the design table, with the fake backend (tests/helpers/fake_cad.gd): from "New 3D sketch" to "Exit sketch" and back in, the tip and the laser, the
## deck's pad, B and the stick at each step, Select, a drag, Undo and Redo, a refusal, a server that fails, and a part that goes in the middle.
## godot --headless --path . --script res://tests/design_table_sketch3d.gd

const Rig := preload("res://tests/helpers/table_rig.gd")
const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Hand := preload("res://scripts/design_table/sketch3d/hand.gd")
const Feel := preload("res://scripts/design_table/sketch3d/feel.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Portal := preload("res://tests/helpers/sketch3d_hand.gd")
const FakeSketch := preload("res://tests/helpers/fake_sketch3d.gd")

var rig: Rig
var ts ## table_sketch.gd


func say(label: String, ok: bool) -> void:
	print("SMOKE %s: %s" % [label, ok])


func world(mm: Variant) -> Vector3:
	return rig.table.table_copy.global_transform * G.vec(G.from(mm))


func tip_to(mm: Variant) -> void:
	## Puts the tip of the controller on a place of the sketch, looking the way the user looks.
	var at := world(mm)
	var camera: Vector3 = rig.table._camera.global_position
	var dir := (at - camera).normalized()
	rig.r.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP), at - dir * Feel.TIP_AHEAD)
	await rig.frames(2)


func laser_to(mm: Variant, off := 0.55) -> void:
	var at := world(mm)
	var camera: Vector3 = rig.table._camera.global_position
	await rig.aim(at + (camera - at).normalized() * off, at)


func pull(times := 1) -> void:
	for i in times:
		await rig.pull()
	await settled()


func settled() -> void:
	if ts.is_open():
		await ts.session.settled()
	await rig.frames(1)


func pad(id: String) -> void:
	ts.pad.button(id).pressed.emit()
	await settled()


func type(digits: String) -> void:
	for k in digits:
		await pad("key:" + k)


func b() -> void:
	rig.r.button_pressed.emit("by_button")
	rig.r.button_released.emit("by_button")
	await rig.frames(2)


func state():
	return ts.session.drawing.state


func server(): # the only sketch there is
	return rig.fake.sketches_3d.values()[-1]


func rows() -> Array:
	return rig.fake.feature_rows["PART_BOX"].map(func(row): return row["type"])


func open_portal() -> void:
	## A portal of 40 by 60 mm is there already, and is opened.
	rig.fake.sketches_3d["old"] = FakeSketch.new(small_portal())
	rig.fake.feature_rows["PART_BOX"].append({"id": "old", "type": "sketch_3d"})
	await rig.table.build.reload()
	await ts.reopen("old")
	await rig.frames(2)


static func small_portal():
	var json: Dictionary = JSON.parse_string(JSON.stringify(Portal.portal().to_json()))
	for p in json["points"]:
		for k in ["x", "y", "z"]:
			p[k] /= 10.0
	for z in json["sizes"]:
		z["value"] /= 10.0
	return Portal.State.from_json(json)


func _init() -> void:
	rig = Rig.new()
	await rig.boot(self)
	rig.fake.track_rows = true
	ts = rig.ed.sketch3d
	var table = rig.table
	var ui = table.ui
	ui.select_category("sketch")

	# --- A server without 3D sketches
	say("a server without 3D sketches: no button", not ui.new_sketch_3d_button().visible)
	say("...and a call says so", not await ts.start() and table.status().contains("does not have 3D sketches"))
	rig.fake.api_features = ["sketch_3d"]
	await rig.ed.load_server_features()
	say("one that has them: the button is beside New sketch", ui.new_sketch_3d_button().visible and ui.new_sketch_button().visible and not ui.new_sketch_3d_button().disabled)

	# --- In, with nothing drawn, and out
	ui.new_sketch_3d_button().pressed.emit()
	await rig.settle(func() -> bool: return ts.is_open())
	say("New 3D sketch opens at once, with no plane to pick", ts.is_open() and rig.ed.state == "sketch_3d" and rig.ed.session == null)
	say("the pad is on the deck and the tools are not", ts.pad.visible and not ui._tool_line.visible and not ui._new_sketch_row.visible)
	say("the BUILD tree has its row", rows() == ["sketch_3d"])
	rig.ed.new_sketch()
	say("one sketch at a time: New sketch says so", rig.ed.state == "sketch_3d" and table.status().contains("Exit sketch first"))
	say("...and so does a 2D one that is opened", not await rig.ed.begin_sketch({"fixed": "XY"}) and rig.ed.session == null)
	table.manager.activate("extrude")
	await rig.frames(3)
	say("...and a tool", table.active_tool == "" and rig.ed.state == "sketch_3d" and ts.is_open())
	await pad("exit")
	await rig.frames(3)
	say("left with nothing drawn: no sketch stays behind", not ts.is_open() and rows().is_empty() and rig.fake.sketches_3d.is_empty() and rig.ed.state == "pick_plane")
	say("...the tools are back, and Undo has nothing", ui._tool_line.visible and ui.new_sketch_button().visible and not rig.ed.can_undo())

	await hand_tests()
	await draw_tests()
	await select_tests()
	await out_tests()
	await together_tests()
	quit()


func hand_tests() -> void:
	# --- Tip and laser
	await ts.start()
	var top := Vector3(0, 0, 100) # a corner of the part, which is a box of 100 with one at the origin
	var mm: float = 1.0 / rig.table.effective_scale()
	await laser_to([top.x, top.y, top.z], 1.0)
	say("from a distance the laser draws", ts.hand.with == Hand.With.LASER and rig.ed.hovering and ts.session.aim != null and not ts.session.aim.is_tip)
	await tip_to([top.x, top.y, top.z])
	say("near it the tip draws", ts.hand.with == Hand.With.TIP and ts.session.aim.is_tip)
	var said: Label3D = ts.view._says
	say("the words stand at the hand and face the user", said.visible and said.billboard == BaseMaterial3D.BILLBOARD_ENABLED and ts.view.said().replace("\n", " ").ends_with("start at a corner of the part"))
	await tip_to([0, 0, 0])
	say("...and say what the trigger does", ts.view.said().begins_with("Pull the trigger"))
	# going out and in again, a little at a time, with a trembling hand
	var changes := 0
	var was: int = ts.hand.with
	var out_at := 0.0
	var in_at := 0.0
	for way in [1, -1]:
		for i in 60:
			var off := (0.02 + 0.004 * (i if way == 1 else 59 - i)) + 0.006 * (i % 2)
			await tip_to([top.x, top.y, top.z + off * mm])
			if ts.hand.with != was:
				changes += 1
				was = ts.hand.with
				if way == 1:
					out_at = off
				else:
					in_at = off
	say("out and in again it changes twice, with a trembling hand too", changes == 2)
	say("...out farther away than in", out_at > Feel.TIP_OUT - 0.001 and in_at < Feel.TIP_IN + 0.001)
	await tip_to([top.x, top.y, top.z])
	rig.r.button_pressed.emit("trigger_click")
	await tip_to([top.x, top.y, top.z + 0.2 * mm])
	var still := Hand.new()
	var near := Transform3D(Basis.IDENTITY, Vector3(0, 0, 0.2))
	var small := AABB(Vector3.ZERO, Vector3.ONE * 0.01)
	still.choose(near, Transform3D.IDENTITY, [small], true, false)
	still.with = Hand.With.TIP
	still.aims(near, Transform3D.IDENTITY, Transform3D.IDENTITY, false)
	still.choose(near, Transform3D.IDENTITY, [small], false, false)
	var again := still.aims(near, Transform3D.IDENTITY, Transform3D.IDENTITY, false)
	say("a still hand that goes from tip to laser is asked again", still.with == Hand.With.LASER and again.size() == 1 and not again[0][0].is_tip)
	say("never while the trigger is down", ts.hand.with == Hand.With.TIP)
	rig.r.button_released.emit("trigger_click")
	await rig.frames(2)
	await settled()
	# nothing is worked out for a still hand
	await laser_to([top.x + 40, top.y, top.z])
	var looked = ts.session._looked
	var live: int = ts.view.built["live"]
	await rig.frames(10)
	say("a still hand costs nothing: nothing is looked up or drawn again", ts.session._looked == looked and ts.view.built["live"] == live)
	# a panel comes first
	var aim = ts.session.aim
	rig.r.set_meta("ui_hover", true)
	ts.hover()
	say("a panel that has the laser keeps it: the sketch is not aimed at", ts.session.aim == aim and not ts._pointing and ts.view.said() == "")
	rig.r.set_meta("ui_hover", false)
	# the part turns under the hand in the middle of a run
	await tip_to([0, 0, 0])
	await pull()
	await laser_to([40, 0, 0])
	await type("25")
	var end = ts.session.look().proposal.end
	await turn_part(12.0)
	say("the part may turn in the middle of a run: what was typed keeps its direction", G.dist(ts.session.look().proposal.end, end) < 0.01 and ts.session.drawing.digits()[0] == "25")
	say("...and the words keep their size when it is scaled", await scaled_words())
	await pad("cancel")
	await pad("cancel")
	say("Cancel asks once when something would be lost, then takes the new sketch away", not ts.is_open() and rows().is_empty() and not rig.ed.can_undo())


func turn_part(degrees: float) -> void:
	var t = rig.table
	t.apply_pose(t.pivot.position, t.pivot.basis.orthonormalized().rotated(Vector3.UP, deg_to_rad(degrees)), t.user_scale)
	await rig.frames(2)


func scaled_words() -> bool:
	var t = rig.table
	var says: Label3D = ts.view._says
	var before := says.global_transform.basis.get_scale().x
	t.apply_pose(t.pivot.position, t.pivot.basis.orthonormalized(), t.user_scale * 1.8)
	await rig.frames(2)
	var ok := is_equal_approx(before, 1.0) and is_equal_approx(says.global_transform.basis.get_scale().x, 1.0)
	t.apply_pose(t.pivot.position, t.pivot.basis.orthonormalized(), t.user_scale / 1.8)
	await rig.frames(2)
	return ok


func draw_tests() -> void:
	# --- A portal, with typed lengths. B, the stick and the pad.
	await ts.start()
	var d = ts.session.drawing
	await tip_to([0, 0, 0])
	await pull()
	say("a first pull starts a run", d.is_drawing() and state().lines.is_empty() == true)
	var start = d.base()
	await tip_to(G.along(start, G.v(0, 1, 0), 20.0))
	await type("400")
	say("digits go into the length", ts.pad.button("box:0").text.contains("400"))
	await pad("key:<")
	say("...and the last one comes off", d.digits()[0] == "40")
	await pull()
	say("the trigger draws the line as long as typed", state().lines.size() == 1 and state().sizes.size() == 1 and state().sizes[0]["value"] == 40.0)
	await tip_to(G.along(d.base(), G.v(1, 0, 0), 20.0))
	await type("6")
	var plus: Button = ts.pad.button("plus")
	say("the plus comes with the first digit", plus.visible)
	await type("0")
	await pad("plus")
	say("the plus moves on by the number and draws nothing", state().lines.size() == 1 and d.has_walked() and is_equal_approx(d.base()[0], start[0] + 60.0))
	say("...and the word for it is nowhere", not ui_texts().any(func(t: String) -> bool: return t.to_lower().contains("walk")))
	rig.ed.undo()
	await rig.frames(2)
	say("Undo takes that back too", not d.has_walked())
	await tip_to(G.along(d.base(), G.v(1, 0, 0), 20.0))
	await type("60")
	await pull()
	say("a second line", state().lines.size() == 2)
	# the stick
	var locks := []
	for i in 5:
		flick(1.0)
		locks.append(d.lock)
	say("a flick right goes through the locks", locks == [0, 1, 2, -1, 0])
	flick(-1.0)
	say("...a flick left goes back", d.lock == -1)
	ts.stick(Vector2(1, 0))
	ts.stick(Vector2(0.8, 0))
	ts.stick(Vector2(1, 0))
	say("...and a stick that is held steps once", d.lock == 0)
	ts.stick(Vector2.ZERO)
	rig.r.set_meta("ui_hover", true)
	ts.hover()
	rig.ed.hovering = false
	say("the stick is not the sketch's with the laser on a panel", not ts.stick(Vector2(1, 0)) and d.lock == 0)
	rig.r.set_meta("ui_hover", false)
	ts.stick(Vector2.ZERO)
	await rig.frames(2)
	await pad("y")
	say("the pad's locks", d.lock == 1 and ts.pad.button("y").button_pressed)
	await pad("y")
	say("...again takes it off", d.lock == -1)
	await pad("plane")
	say("Plane takes the one that faces the user; the glass sheet shows it", d.plane != null and ts.view._sheet.visible and ts.pad.button("XY").visible and not ts.pad.button("auto").visible)
	await pad("YZ")
	say("...the others are on the pad", d.plane == SketchPlane.named("YZ"))
	flick(1.0)
	say("...and on the stick", d.plane == SketchPlane.named("XZ"))
	await tip_to(G.along(G.along(d.base(), G.v(1, 0, 0), 15.0), G.v(0, 1, 0), 15.0))
	say("a tip off the plane says how far", ts.view._off.visible and ts.view._off.text.contains("off the plane"))
	ts.pad._plus_at = Time.get_ticks_msec()
	await pad("swap")
	var guarded: bool = ts.pad.button("box:0").text.begins_with("Length")
	ts.pad._plus_at = -10000
	await pad("swap")
	say("a second pull where the plus was does nothing at first", guarded)
	say("a plane has two numbers; the switch changes what they are", ts.pad.button("box:1").visible and ts.pad.button("box:0").text.begins_with("Across"))
	await pad("axes")
	say("Axes takes the plane off", d.plane == null)
	rig.table.snap_enabled = false
	await rig.frames(2)
	say("Snap is the deck's switch", not d.snap)
	rig.table.snap_enabled = true
	await rig.frames(2)
	# B
	say("the tick is there while a run is under way", not ts.pad.button("finish").disabled)
	await b()
	say("B ends the run", not d.is_drawing() and ts.is_open() and ts.pad.button("finish").disabled)
	await pad("x")
	await b()
	say("...then takes a lock off", d.lock == -1 and ts.is_open())
	await pad("plane")
	await b()
	say("...then a plane", d.plane == null and ts.is_open())
	await b()
	await b()
	say("...and never leaves the sketch", ts.is_open() and state().lines.size() == 2)
	# out, and Undo on the feature
	await pad("exit")
	await rig.settle(func() -> bool: return rig.ed.rest_sketches_3d != null and not rig.ed.rest_sketches_3d.shown.is_empty())
	say("Exit keeps it", not ts.is_open() and rows() == ["sketch_3d"] and server().state.lines.size() == 2)
	say("closed, it is drawn on the part", rig.ed.rest_sketches_3d.shown.size() == 1)
	say("the BUILD tree calls it 3D Sketch 1, with 2 lines", rig.table.build.names == ["3D Sketch 1"] and load("res://scripts/design_table/build_tree.gd").summary(rig.table.build.features, 0) == "2 lines")
	await rig.ed.undo()
	await rig.frames(3)
	say("Undo after closing takes the whole sketch away", rows().is_empty() and rig.ed.can_redo())
	await rig.ed.redo()
	await rig.frames(3)
	say("...and Redo brings it back", rows() == ["sketch_3d"] and server().state.lines.size() == 2)


func ui_texts() -> Array:
	return ts.pad.find_children("*", "Button", true, false).map(func(one: Button) -> String: return one.text + one.tooltip_text) + [ts.view.said(), ts.view._keeps.text]


func flick(x: float) -> void:
	ts.stick(Vector2(x, 0))
	ts.stick(Vector2.ZERO)


func select_tests() -> void:
	# --- Select, on a portal that is there.
	rig.fake.feature_rows["PART_BOX"] = []
	rig.fake.sketches_3d.clear()
	rig.ed.feature_stack.clear()
	await open_portal()
	say("it opens from the BUILD tree", ts.is_open() and state().lines.size() == 3 and not ts.session.is_new)
	say("the open one is not drawn twice", rig.ed.rest_sketches_3d.shown.is_empty())
	await pad("select")
	await laser_to([30, 40, 0])
	say("the hand lights a line", ts.pointed == "beam")
	await pull()
	say("a pull picks it, and the panel says what it is", ts.choosing.selection() == ["beam"] and ts.choosing.says() == "A line along X, 60 mm")
	say("...with its length open to type", ts.pad.button("box:0").text.contains("60 mm"))
	await laser_to([0, 20, 0])
	await pull()
	say("another pull adds", ts.choosing.selection() == ["beam", "left"])
	say("the panel offers what can be made of two lines", option_texts().any(func(t: String) -> bool: return t.to_lower().contains("equal")))
	await pull()
	say("a pull on it again lets go of it", ts.choosing.selection() == ["beam"])
	await type("90")
	say("digits open the length", ts.choosing.says().contains("90 mm"))
	await b()
	say("B leaves the size as it was, the line stays selected", ts.choosing.sizing.is_empty() and ts.choosing.selection() == ["beam"] and state().size("span")["value"] == 60.0)
	await type("90")
	await pad("set")
	say("Set makes it that long", state().size("span")["value"] == 90.0 and is_equal_approx(state().place_of("c")[0], 90.0) and is_equal_approx(state().place_of("d")[0], 90.0))
	await b()
	say("B lets go of what is selected", ts.choosing.selection().is_empty() and ts.session.selecting)
	await b()
	say("...and then goes back to Draw", not ts.session.selecting and ts.is_open())
	rig.ed.undo()
	await settled()
	say("Undo gives the old length back", state().size("span")["value"] == 60.0 and is_equal_approx(state().place_of("c")[0], 60.0))
	rig.ed.redo()
	await settled()
	say("Redo the new one", state().size("span")["value"] == 90.0)
	rig.ed.undo()
	await settled()

	# --- A drag: first one that can not be, then with the length off
	await pad("select")
	await laser_to([60, 40, 0])
	rig.r.button_pressed.emit("trigger_click")
	await rig.frames(1)
	await laser_to([80, 40, 0])
	say("a point that is held says why it does not move", ts.choosing.said.contains("can not move"))
	rig.r.button_released.emit("trigger_click")
	await rig.frames(2)
	say("...and nothing changed", is_equal_approx(state().place_of("c")[0], 60.0))
	ts.choosing.clear()
	ts.session.delete(["span"])
	await settled()
	var before: int = ts.session._done.size()
	await laser_to([60, 40, 0])
	rig.r.button_pressed.emit("trigger_click")
	await rig.frames(1)
	var drawn: int = ts.view.built["sketch"]
	for x in [65, 70, 75, 80]:
		await laser_to([x, 48, 0])
	say("a drag goes along what is free, and takes the leg with it", ts.dragging["places"].has("d") and ts.dragging["places"]["c"][0] > 70.0 and ts.dragging["places"]["c"][1] == 40.0)
	say("...only what moves is drawn again", ts.view.built["sketch"] <= drawn + 1)
	rig.r.button_released.emit("trigger_click")
	await settled()
	var there: float = state().place_of("c")[0]
	say("let go, it is there, and the server has it", there > 70.0 and is_equal_approx(server().state.place_of("c")[0], there) and is_equal_approx(state().place_of("d")[0], there))
	say("...as one step", ts.session._done.size() == before + 1)
	rig.ed.undo()
	await settled()
	say("Undo across a drag: all of it goes back at once", state().place_of("c")[0] == 60.0 and state().place_of("d")[0] == 60.0)
	await laser_to([60, 40, 0])
	rig.r.button_pressed.emit("trigger_click")
	await rig.frames(1)
	await laser_to([80, 40, 0])
	await b()
	rig.r.button_released.emit("trigger_click")
	await settled()
	say("B in a drag lets the point go back", state().place_of("c")[0] == 60.0 and ts.session._done.size() == before)

	# a pull on a point beside its middle, with a hand that trembles, picks it; a hand that goes on takes it along from where it was
	ts.choosing.clear()
	await tip_to([61.5, 40, 0])
	say("the tip is on the point, a little beside it", ts.hand.with == Hand.With.TIP and ts.pointed == "c")
	rig.r.button_pressed.emit("trigger_click")
	await tip_to([62.5, 40.5, 0])
	rig.r.button_released.emit("trigger_click")
	await settled()
	say("a trembling pull on a point picks it and moves nothing", ts.choosing.selection() == ["c"] and state().place_of("c")[0] == 60.0 and ts.session._done.size() == before)
	ts.choosing.clear()
	rig.table.snap_enabled = false
	await tip_to([61.5, 40, 0])
	rig.r.button_pressed.emit("trigger_click")
	await tip_to([81.5, 40, 0])
	say("a drag moves the point by what the hand moved", absf(ts.dragging["places"]["c"][0] - 80.0) < 0.1)
	await b()
	rig.r.button_released.emit("trigger_click")
	await settled()
	await tip_to([60, 40, 0])
	rig.r.button_pressed.emit("trigger_click")
	await tip_to([60, 45, 0])
	rig.r.button_released.emit("trigger_click")
	await settled()
	say("a hand that goes where the point can not go picks it", ts.choosing.selection() == ["c"] and state().place_of("c")[0] == 60.0)
	ts.choosing.clear()
	await tip_to([60, 40, 0])
	rig.r.button_pressed.emit("trigger_click")
	await tip_to([80, 40, 0])
	# other points move, though as many as before
	drawn = ts.view.built["sketch"]
	ts.dragging["places"] = {"c": ts.dragging["places"]["c"], "b": G.v(0, 40, 0)}
	await tip_to([82.5, 40, 0])
	say("which lines go with the hand is drawn again when it is others, not only when it is more", ts.view.built["sketch"] == drawn + 1)
	await b()
	rig.r.button_released.emit("trigger_click")
	await settled()
	rig.table.snap_enabled = true

	# --- What can not be
	ts.choosing.clear()
	var detail := {"type": "cannot_solve", "index": 0, "blamed": ["high"]}
	rig.fake.trouble_3d = func(call: String) -> Variant: return {"answer": {"ok": false, "code": 422, "json": {"detail": detail}, "error": "cannot_solve"}} if call == "edit" else null
	ts.session.set_size("high", 0.5)
	await settled()
	rig.fake.trouble_3d = Callable()
	await rig.frames(2)
	say("a refusal says why in words, on the panel and at the hand", ts.session.notice() != "" and rig.table.status() == ts.session.notice() and ts.view.said().replace("\n", " ") == ts.session.notice())
	say("...and lights what is to blame", not ts.session.blamed().is_empty() and ts._lit[1] == ["high"] and options()[0]["id"] == "s3:high")
	say("...and the size is as it was", state().size("high")["value"] == 40.0)
	# Delete
	ts.choosing.clear()
	await laser_to([60, 20, 0])
	await pull()
	say("Delete is on the pad and in the panel", ts.choosing.selection() == ["right"] and not ts.pad.button("delete").disabled and options().any(func(o: Dictionary) -> bool: return o["id"] == "s3_delete"))
	rig.ed.on_option("s3_delete")
	await settled()
	say("...and takes the line away", state().line("right") == null and state().lines.size() == 2)

	# --- Relations by the panel
	ts.session.undo()
	await settled()
	ts.choosing.clear()
	await laser_to([0, 20, 0])
	await pull()
	await laser_to([60, 20, 0])
	await pull()
	var o := options().filter(func(one: Dictionary) -> bool: return one["id"].begins_with("s3_rel:") and one["text"].to_lower().contains("equal"))
	say("two lines can be made equal", o.size() == 1)
	if o.size() == 1:
		rig.ed.on_option(o[0]["id"])
		await settled()
	say("...and then are, or the server says why not", state().relations.any(func(r: Dictionary) -> bool: return r["kind"] == "equal") or ts.session.notice() != "")
	await pad("exit")
	await rig.frames(3)
	say("changes are kept as one step of the table's Undo", rig.ed.feature_stack.size() == 1 and rig.ed.feature_stack[0]["kind"] == "edit")
	await rig.ed.undo()
	await rig.frames(3)
	say("...which gives the old sketch back", server().state.size("span") != null and server().state.lines.size() == 3)


func options() -> Array:
	return ts.options()


func option_texts() -> Array:
	return options().map(func(o: Dictionary) -> String: return o["text"])


func out_tests() -> void:
	# --- Out, with a server that fails
	var edited := func(change := true) -> void:
		await ts.reopen("old")
		if change:
			ts.session.set_size("high", 55.0)
			await settled()
	var down := func(call: String) -> Variant: return null if call == "get" else {"answer": {"ok": false, "code": 0, "json": null, "error": "no answer"}, "done": false}
	await edited.call()
	rig.fake.trouble_3d = down
	ts.session.set_size("high", 66.0)
	await pad("exit")
	await rig.frames(2)
	say("Exit with no server: the sketch stays open and says why", ts.is_open() and rig.table.status().contains("could not be saved") and rig.table.status().contains("can not be reached"))
	await pad("cancel")
	await pad("cancel")
	say("Cancel with no server: the same", ts.is_open() and rig.table.status().contains("could not be put back"))
	rig.fake.trouble_3d = Callable()
	await pad("cancel")
	if ts.is_open():
		await pad("cancel")
	await rig.frames(2)
	say("with the server back, Cancel puts it as it was", not ts.is_open() and server().state.size("high")["value"] == 40.0 and rig.ed.feature_stack.is_empty())
	await edited.call(false)
	await pad("exit")
	await rig.frames(2)
	say("opened and closed with nothing changed: no step to undo", not ts.is_open() and rig.ed.feature_stack.is_empty())
	# the server refuses to make one
	rig.fake.trouble_3d = down
	say("a new one with no server: words, and the table is as before", not await ts.start() and rig.ed.state == "pick_plane" and rig.table.status().contains("can not be reached"))
	rig.fake.trouble_3d = Callable()

	# --- The part goes while Exit waits, and the save fails
	await ts.reopen("old")
	rig.fake.trouble_3d = down
	rig.fake.slow_frames = 4
	ts.session.set_size("high", 61.0)
	ts.exit()
	await rig.frames(1)
	var on_table = rig.table.seated
	say("Exit waits for the server", ts.busy)
	rig.table.return_to_arena()
	for i in 60:
		await rig.frames(1)
		if rig.table.status().contains("could not be saved"):
			break
	say("the part goes while Exit saves, and it fails: that is said", not ts.is_open() and rig.table.status().contains("could not be saved whole"))
	rig.fake.trouble_3d = Callable()
	rig.fake.slow_frames = 0
	await swap_to(on_table)
	rig.fake.sketches_3d["old"] = FakeSketch.new(small_portal())
	await rig.table.build.reload()

	# --- The part goes while Exit fetches its shape again
	await edited.call()
	rig.fake.slow_frames = 4
	ts.exit()
	await rig.settle(func() -> bool: return not ts.is_open())
	var part_now = rig.table.seated
	rig.table.return_to_arena()
	var said: String = rig.table.status()
	await rig.frames(40)
	say("the part goes while Exit fetches its shape: what was said of that stands", said.contains("back where it came from") and rig.table.status() == said)
	rig.fake.slow_frames = 0
	await swap_to(part_now)
	rig.ed.feature_stack.clear()
	rig.fake.sketches_3d["old"] = FakeSketch.new(small_portal())
	await rig.table.build.reload()

	# --- The drawer of the BUILD row stands back, and the see-through picture of a hidden one follows an edit
	rig.table.build.select("old")
	rig.ed.select_build_row("old")
	say("a row's drawer is out", rig.table.drawer.shown)
	await rig.table.build.edit_selected()
	await rig.frames(2)
	say("...and goes when its sketch opens", ts.is_open() and not rig.table.drawer.shown)
	rig.ed.select_build_row("old")
	say("...and stays away while it is open", not rig.table.drawer.shown and rig.ed.current_selection().is_empty())
	await pad("exit")
	await rig.frames(2)
	rig.table._main.set_hidden_feature_ids(["old"], false)
	rig.table.build.select("old")
	rig.table.build.selection_lit = true
	rig.table.ghost.sync()
	var was_drawn: Array = rig.table.ghost.nodes().map(func(n: Node) -> int: return n.get_instance_id())
	say("a hidden one that is selected shows through", not was_drawn.is_empty())
	rig.fake.sketches_3d["old"].state = Portal.State.from_json(small_portal().to_json()).with({"lines": small_portal().lines.slice(0, 2)})
	await rig.table.build.reload()
	rig.table.build.selection_lit = true
	rig.table.ghost.sync()
	say("...as it is after an edit", rig.table.ghost.nodes().filter(func(n: Node) -> bool: return not n.is_queued_for_deletion()).all(func(n: Node) -> bool: return not was_drawn.has(n.get_instance_id())))
	rig.table._main.set_hidden_feature_ids([], false)
	rig.fake.sketches_3d["old"] = FakeSketch.new(small_portal())
	await rig.table.build.reload()

	# --- The part goes in the middle
	await edited.call()
	var seated = rig.table.seated
	var other: Node3D = null
	for p in get_nodes_in_group("grabbable_parts"):
		if p.get_meta("occurrence_id", "") == "occ_cyl":
			other = p
	rig.fake.feature_rows["PART_CYL"] = []
	ts.session.set_size("high", 70.0) # on its way when the part goes
	await swap_to(other)
	await rig.frames(5)
	say("another part opened in the middle: the sketch is closed, and kept as it was last", not ts.is_open() and ts.view == null and ts.pad == null and server().state.size("high")["value"] == 70.0)
	say("...with the deck's tools back", rig.table.ui._tool_line.visible and rig.ed.part_id == "PART_CYL")
	await swap_to(seated)
	# a new, empty one that is still on its way when the part goes
	rig.fake.slow_frames = 4
	ts.start()
	await rig.frames(1)
	await swap_to(other)
	rig.fake.slow_frames = 0
	await rig.frames(12)
	say("...and one that was only being made leaves nothing behind", not ts.is_open() and rows().count("sketch_3d") == 1)
	await swap_to(seated)
	await rig.frames(3)
	await ts.start()
	rig.table.return_to_arena()
	await rig.frames(12)
	say("To arena with an empty new one: it goes", not ts.is_open() and rows().count("sketch_3d") == 1 and rig.ed.state == "idle")
	await swap_to(seated)
	await rig.frames(3)
	await edited.call()
	rig.table.close()
	await rig.frames(6)
	say("the table closed: saved and closed too", not ts.is_open() and server().state.size("high")["value"] == 55.0)
	rig.table.open()
	await swap_to(seated)
	await rig.frames(3)

	# --- At rest
	var rest = rig.ed.rest_sketches_3d
	var made: int = rest.built
	say("a closed one is drawn", rest.shown == ["old"])
	await rig.table.build.reload()
	await rig.frames(2)
	say("...and not made again when nothing changed", rest.built == made)
	rig.table._main.set_hidden_feature_ids(["old"], false)
	await rig.ed.sync_rest_sketches()
	say("its eye hides it", rest.shown.is_empty())
	rig.table._main.set_hidden_feature_ids([], false)
	await rig.ed.sync_rest_sketches()
	say("...and shows it", rest.shown == ["old"])
	var odd: Dictionary = JSON.parse_string(JSON.stringify(small_portal().to_json()))
	odd["relations"].append({"id": "odd", "kind": "twisted", "points": ["b"], "lines": [], "axes": "", "part": null, "inferred": false})
	rig.fake.sketches_3d["old"] = FakeSketch.new(Portal.State.from_json(odd))
	await rig.table.build.reload()
	say("a kind this app does not know: the lines show, and the row says so", rest.shown == ["old"] and load("res://scripts/design_table/build_tree.gd").summary(rig.table.build.features, 0).contains("does not know"))
	await ts.reopen("old")
	say("...and so does the table when it is opened", ts.is_open() and rig.table.status().contains("twisted"))
	await pad("exit")
	say("...and it is still in there afterwards", server().state.relation("odd") != null)
	# a server that has gone back
	rig.fake.api_features = []
	say("a server without them: the row is there, Edit says why not", not await ts.reopen("old") and rig.table.status().contains("does not have 3D sketches"))
	rig.fake.api_features = ["sketch_3d"]


func swap_to(part: Node3D) -> void:
	rig.table.return_part()
	rig.table.seat(part)
	var id := "PART_BOX" if part.get_meta("occurrence_id") == "occ_box" else "PART_CYL"
	await rig.settle(func() -> bool: return rig.ed.part_id == id and rig.ed.state == "pick_plane")


func together_tests() -> void:
	# --- A size for the run just drawn, from the panel in Draw
	await ts.start()
	await tip_to([0, 0, 0])
	await pull()
	await tip_to([33, 47, 21])
	await pull()
	var stood: Vector3 = rig.table.pivot.position
	rig.r.set_meta("ui_hover", false) # (as at the start of a frame, before anything has the laser)
	rig.table.manip.drive_input(Vector2.ZERO, false, true, 0.5)
	say("B with the hand on the sketch does not push the part away", rig.table.pivot.position == stood)
	await b()
	var drawn: Array = ts.choosing.selection()
	var offers := options().filter(func(one: Dictionary) -> bool: return one["id"].begins_with("s3_size:"))
	say("the run just drawn is selected, and sizes are offered", drawn.size() >= 1 and not offers.is_empty() and not ts.session.selecting)
	if not offers.is_empty():
		rig.ed.on_option(offers[0]["id"])
		await rig.frames(1)
	say("...pressing one opens it to type, in Select", ts.session.selecting and not ts.choosing.sizing.is_empty() and ts.choosing.selection() == drawn and ts.pad.button("set").visible)
	await pad("cancel")
	await pad("cancel")
	# --- A 2D sketch before and after
	await rig.draw_rectangle()
	say("a 2D sketch after a 3D one works as before", rig.ed.session != null and rig.ed.session.lines.size() == 4 and rig.ed.state == "sketch")
	say("...with its own tools", rig.table.ui._tool_line.visible and rig.table.ui.done_button().visible)
	say("a 3D one waits for it", not await ts.start() and rig.table.status().contains("Exit sketch first"))
	await rig.ed.finish_sketch()
	await ts.start()
	say("a 3D one after that", ts.is_open() and rig.ed.session == null)
	await pad("exit")
	await rig.draw_rectangle()
	say("and a 2D one again", rig.ed.session != null and rig.ed.session.lines.size() >= 4) # (the fake's sketches share their lines)
	await rig.ed.finish_sketch()
