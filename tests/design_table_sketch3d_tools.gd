extends "res://tests/design_table_sketch3d.gd"
## Pull, Mirror, Box frame, Split and Bend of a 3D sketch on the design table, fake backend: when the deck's buttons are on, the number boxes, what is seen and said
## before, what is made and selected after, B at each step, the stick, the Properties panel, and what is too much.
## godot --headless --path . --script res://tests/design_table_sketch3d_tools.gd

const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const Rules := preload("res://scripts/design_table/sketch3d/proposal.gd")


func on(i: int) -> bool:
	return not ts.pad.button("tool:%d" % i).disabled


func all_on() -> Array:
	return range(1, 6).filter(on)


func text(id: String) -> String:
	return ts.pad.button(id).text if ts.pad.button(id).visible else ""


func said() -> String:
	return rig.table.status()


func tool() -> int:
	return ts.session.drawing.tool


func shown() -> int:
	return ts.session.look().preview.lines.size()


func deck_hand() -> void:
	## The hand is on the deck, as it is when its buttons are pressed.
	await rig.frames(1)


func select_only(ids: Array) -> void:
	await pad("select")
	ts.choosing.clear()
	for id in ids:
		ts.choosing.choose(id)
	ts._after_choice()
	await rig.frames(2)


func _init() -> void:
	rig = Rig.new()
	await rig.boot(self)
	rig.fake.track_rows = true
	rig.fake.api_features = ["sketch_3d"]
	ts = rig.ed.sketch3d
	rig.table.ui.select_category("sketch")
	await rig.ed.load_server_features()
	await box_tests()
	await pull_tests()
	await mirror_tests()
	await split_tests()
	await bend_tests()
	quit()


func box_tests() -> void:
	await ts.start()
	say("nothing drawn: no tool fits", all_on().is_empty())
	await tip_to([0, 0, 0])
	await pull()
	say("a start: a box frame can stand on it", all_on() == [Drawing.Tool.BOX])
	var start: Array = state().points.duplicate()
	await pad("tool:3")
	say("Box frame: three numbers and which way it goes", tool() == Drawing.Tool.BOX and text("box:0").begins_with("Width") and text("box:1").begins_with("Depth") and text("box:2").begins_with("Height")
			and text("flip:0") == "X" and text("flip:2") == "−Z" and text("auto") == "" and text("tool_do") == "Next")
	say("...it asks for the first", said() == "Type the width of the frame")
	await type("40")
	say("...then for the next", said() == "Next: the depth")
	await pad("tool_do")
	await type("30")
	await pad("tool_do")
	await type("5")
	say("all three typed: twelve lines are seen, and said", shown() == 12 and said().ends_with("box frame, 40 by 30 by 5. Will make 12 lines") and text("tool_do") == "Box frame")
	await b()
	say("B takes the last number", ts.session.drawing.digits() == ["40", "30", ""] and tool() == Drawing.Tool.BOX)
	await b()
	say("...then the one before", ts.session.drawing.digits() == ["40", "", ""] and ts.session.drawing.field() == 1)
	await type("30")
	await pad("box:2")
	await type("50")
	await pad("flip:2")
	await pad("tool_feet")
	say("the other way along Z, and without the lines at the bottom", text("flip:2") == "Z" and shown() == 8)
	await pad("tool_do")
	var places: Array = state().points.map(func(p: Dictionary) -> PackedFloat64Array: return state().place_of(p["id"]))
	say("made, and it stands on the start", state().lines.size() == 8 and places.any(func(p: PackedFloat64Array) -> bool: return G.same(p, G.v(40, 50, 30))) and tool() == Drawing.Tool.DRAW)
	say("...and its lines are selected, for the next tool", ts.session.drawing.selected_lines().size() == 8 and all_on() == [Drawing.Tool.PULL, Drawing.Tool.MIRROR])
	ts.undo()
	await settled()
	say("one Undo takes it away", state().lines.is_empty() and state().points.size() == start.size())
	await b()
	await pad("exit")
	await rig.frames(3)


func fits() -> bool:
	## Whether the words of the row with the tool's own buttons fit in them, for every tool.
	for id in ["tool_cancel", "tool_do", "tool_join", "tool_feet", "tool_unbend"]:
		var button: Button = ts.pad._buttons[id]
		var words: Array = [button.text]
		if id == "tool_cancel":
			words = Drawing.TOOL_WORDS.map(func(w: String) -> String: return "Leave " + w)
		elif id == "tool_do":
			words = Drawing.TOOL_WORDS
		for w in words:
			var wide := button.get_theme_font("font").get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, button.get_theme_font_size("font_size")).x
			if wide > button.custom_minimum_size.x - button.get_theme_stylebox("normal").get_minimum_size().x:
				print("  (", w, " is ", wide, " wide)")
				return false
	return true


func pull_tests() -> void:
	await open_portal()
	await tip_to([20, 60, 0])
	await select_only(state().lines.map(func(l: Dictionary) -> String: return l["id"]))
	say("Select, with lines: Pull and Mirror", all_on() == [Drawing.Tool.PULL, Drawing.Tool.MIRROR])
	say("...also in the panel", ts.options().any(func(o: Dictionary) -> bool: return o["text"] == "Pull"))
	var before: int = state().lines.size()
	await pad("tool:1")
	say("Pull: how far apart, and how many", tool() == Drawing.Tool.PULL and text("box:0").begins_with("Apart") and text("box:1") == "Copies  1" and text("auto") != "" and text("plane") == "")
	say("...its row of buttons has room for the words of every tool", fits())
	say("...the way out of it has a name of its own beside the sketch's Cancel", text("tool_cancel") == "Leave Pull" and text("cancel") == "Cancel" and ts.options().any(func(o: Dictionary) -> bool: return o["text"] == "Leave Pull"))
	var from: PackedFloat64Array = ts.session.drawing.base()
	await tip_to([from[0], from[1], from[2] + 45])
	say("it goes along the axis the hand goes", ts.session.look().proposal.axis == 2 and said().contains("pull 3 lines"))
	say("...with lines between the corners, and says how many it makes", shown() > 3 and ts.view._keeps.visible and ts.view._keeps.text.contains("Will make %d lines" % shown()))
	var with_join := shown()
	await pad("tool_join")
	say("Join corners off: only the copies", shown() == 3 and with_join > 3)
	await pad("tool_join")
	await type("30")
	await pad("box:1")
	await type("2")
	say("typed: 30 apart, 2 copies", text("box:0") == "Apart  30 mm" and text("box:1") == "Copies  2" and shown() == 2 * with_join)
	await b()
	say("B: one copy again", ts.session.drawing.copies == 1 and tool() == Drawing.Tool.PULL)
	await b()
	say("B: no distance", not ts.session.drawing.has_digits() and tool() == Drawing.Tool.PULL)
	await pad("x")
	await tip_to([from[0] + 30, from[1] + 4, from[2] + 45])
	say("a lock counts for the pull", ts.session.look().proposal.axis == 0)
	await b()
	say("B: no lock", ts.session.drawing.lock == -1 and tool() == Drawing.Tool.PULL)
	await b()
	say("B: out of the tool, back in Select with the same lines", tool() == Drawing.Tool.DRAW and ts.session.selecting and ts.choosing.selection().size() == before)
	await pad("tool:1")
	await rig.frames(1)
	rig.ed.hovering = true
	ts.stick(Vector2(1, 0))
	ts.stick(Vector2.ZERO)
	say("the stick steps through its locks", ts.session.drawing.lock == 0)
	await pad("auto")
	from = ts.session.drawing.base() # (its point nearest to the user, who looks another way now)
	await tip_to([from[0], from[1], from[2] + 45])
	await type("30")
	await pull()
	say("the trigger pulls", state().lines.size() == before + with_join and server().state.lines.size() == before + with_join and ts.session.notice() == "")
	say("...back in Select, with what it made selected too", ts.session.selecting and tool() == Drawing.Tool.DRAW and ts.choosing.parts()["lines"].size() == before + with_join)
	ts.undo()
	await settled()
	say("one Undo", state().lines.size() == before)
	await select_only([state().lines[0]["id"]])
	await pad("tool:1")
	await pad("select")
	say("Select while a tool is on ends it", tool() == Drawing.Tool.DRAW and ts.session.selecting)
	await select_only([state().lines[0]["id"]])
	await pad("tool:1")
	await pad("tool:1")
	say("its own button too", tool() == Drawing.Tool.DRAW and ts.session.selecting)


func mirror_tests() -> void:
	var before: int = state().lines.size()
	await select_only([state().lines[0]["id"]])
	await pad("tool:2")
	await tip_to([200, 200, 200])
	say("Mirror wants a point", tool() == Drawing.Tool.MIRROR and text("box:0").begins_with("Mirror along") and said() == "Move onto the point to mirror about" and ts.pad.button("key:1").disabled)
	var top: PackedFloat64Array = state().place_of(state().lines[2]["a"])
	await tip_to([top[0], top[1], top[2]])
	say("on one it shows the line on the other side", shown() == 1 and ts.session.look().proposal is Rules.Mirror)
	await pad("z")
	say("...along the axis that is locked", ts.session.look().proposal.axis == 2 and text("box:0") == "Mirror along  Z")
	await pad("auto")
	await pull()
	say("made", state().lines.size() == before + 1 and server().state.lines.size() == before + 1 and ts.session.selecting)
	ts.undo()
	await settled()


func split_tests() -> void:
	var before: int = state().lines.size()
	var points: int = state().points.size()
	var beam: Dictionary = state().lines[1]
	await select_only([beam["id"]])
	say("one line: Split as well", all_on() == [Drawing.Tool.PULL, Drawing.Tool.MIRROR, Drawing.Tool.SPLIT])
	await pad("tool:4")
	say("it asks", said() == "Type how many bays, or how wide they may be" and text("auto") == "")
	await pad("tool_do")
	say("...and again when nothing is typed", tool() == Drawing.Tool.SPLIT)
	await type("201")
	say("more bays than there may be", said() == "That is more than 200 bays")
	await pad("key:<")
	await pad("key:<")
	say("2 bays: a point is seen", ts.session.look().preview.points.size() == 1 and said().contains("split into 2 bays"))
	await pad("box:1")
	await type("7")
	say("how wide they may be takes the place of how many", ts.session.drawing.digits()[0] == "" and said().contains("bays of"))
	await b()
	say("B takes the number", not ts.session.drawing.has_digits() and tool() == Drawing.Tool.SPLIT)
	await pad("box:0")
	await type("3")
	await pad("tool_do")
	say("made: two points, and the line stays whole", state().lines.size() == before and server().state.points.size() == points + 2 and ts.session.notice() == "")


func bend_tests() -> void:
	var corner: String = state().lines[0]["b"]
	await select_only([corner])
	say("a corner of two lines: Bend", all_on() == [Drawing.Tool.BEND])
	await pad("tool:5")
	await type("9999")
	say("a radius that does not fit: it says the largest that does", said().contains("mm at most") and shown() == 0)
	await b()
	await type("8")
	say("the bend is seen", shown() > 3 and said().contains("radius of 8 mm"))
	await pad("tool_do")
	say("made", state().bends.size() == 1 and server().state.bends.size() == 1)
	await select_only([corner])
	var bend: Array = ts.options().filter(func(o: Dictionary) -> bool: return o["text"] == "Bend, radius 8 mm")
	say("the panel names it", bend.size() == 1)
	ts.on_option(bend[0]["id"])
	await rig.frames(2)
	say("...and opens the tool with it, that can take it off", tool() == Drawing.Tool.BEND and text("box:0") == "Radius  8 mm" and text("tool_unbend") != "")
	await pad("tool_unbend")
	say("the corner is sharp again", state().bends.is_empty() and server().state.bends.is_empty() and tool() == Drawing.Tool.DRAW)
