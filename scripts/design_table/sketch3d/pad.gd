extends VBoxContainer
## The deck's Sketch tab while a 3D sketch is open: how to leave it, Draw / Select, the axes and planes, and the number pad (as DIDSA-CAD's
## client/lib/sketch3d/sketch_3d_screen.dart has them under the sketch). It shows what it is told and says what was pressed; it knows nothing of the table.

signal pressed(what: String) ## one of the ids below

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Session := preload("res://scripts/design_table/sketch3d/session.gd")
const Choosing := preload("res://scripts/design_table/sketch3d/choosing.gd")
const Rules := preload("res://scripts/design_table/sketch3d/proposal.gd")
const Words := preload("res://scripts/design_table/sketch3d/words.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const View := preload("res://scripts/design_table/sketch3d/view.gd")
const UiIcons := preload("res://scripts/ui/ui_icons.gd")
const DIGITS := [["1", "2", "3", "4", "5", "<"], ["6", "7", "8", "9", "0", "."]]
const HEIGHT := 70.0 ## (four rows, and the line below that says the table is active, just fit on the deck)
const KEY := Vector2(76, HEIGHT)
const TOOL_ICONS := ["", "tool_pattern", "tool_mirror", "cat_sketch_3d", "tool_split", "tool_fillet"]
const TOOL_TIPS := ["", "Copy the selected lines along an axis", "Copy the selected lines to the other side of a point", "A box frame from the start point, before a line is drawn from it",
	"Evenly spaced points on one selected line", "Round the corner at a selected point where two lines meet"]
const BOX_WIDTHS := [0.0, 500.0, 246.0, 161.0] ## with one, two and three of them
const LEFT := 500.0 ## as wide as the two boxes and the switch: the digits stay where they are, and the deck's own buttons on the panel
const PLUS_GUARD_MS := 600 ## the button that takes the plus's place is not for the second pull of a double one

var tokens: Resource
var _buttons := {} ## id -> Button
var _ways: HBoxContainer
var _box: Array = [] ## the three number boxes
var _plus_at := -PLUS_GUARD_MS


func setup(with_tokens: Resource) -> void:
	tokens = with_tokens
	name = "Sketch3DPad"
	add_theme_constant_override("separation", 8)
	var top := _row()
	_add(top, "exit", "Exit sketch", Vector2(218, HEIGHT), "enforce").tooltip_text = "Keep the sketch and close it"
	_add(top, "cancel", "Cancel", Vector2(130, HEIGHT)).tooltip_text = "Put the sketch back as it was"
	top.add_child(VSeparator.new())
	_add(top, "draw", "Draw", Vector2(108, HEIGHT), "", true)
	_add(top, "select", "Select", Vector2(108, HEIGHT), "", true)
	top.add_child(VSeparator.new())
	_ways = HBoxContainer.new()
	top.add_child(_ways)
	for one in ["auto", "x", "y", "z", "plane", "axes", "XY", "YZ", "XZ", "pick", "flip:0", "flip:1", "flip:2"]:
		_add(_ways, one, {"auto": "Auto", "plane": "Plane", "axes": "Axes", "pick": "Pick"}.get(one, one.to_upper()), Vector2(92 if one in ["auto", "plane", "axes", "pick"] else 74, HEIGHT), "", true)
	_buttons["pick"].tooltip_text = "Draw on a flat face of the part, or on a plane"
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	add_child(columns)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 8)
	left.custom_minimum_size.x = LEFT
	columns.add_child(left)
	var boxes := _row(left)
	for i in 3:
		var box := _add(boxes, "box:%d" % i, "", Vector2(210, HEIGHT), "", true)
		box.add_theme_font_size_override("font_size", 20) # (room for "Length  1234.5 mm")
		_box.append(box)
	_add(boxes, "swap", "", Vector2(64, HEIGHT), "swap")
	_add(boxes, "plus", "", Vector2(64, HEIGHT), "plus").tooltip_text = "Add another distance before drawing"
	var ends := _row(left)
	var leave := _add(ends, "tool_cancel", "", Vector2(176, HEIGHT))
	leave.tooltip_text = "Leave the tool without making anything"
	leave.add_theme_font_size_override("font_size", 18) # (room for "Leave Box frame")
	_add(ends, "tool_do", "", Vector2(140, HEIGHT)).theme_type_variation = &"ButtonAccent"
	for one in [["tool_join", "Join corners", "Lines between the corners and their copies"], ["tool_feet", "Bottom lines", "With the four lines at the bottom"]]:
		_add(ends, one[0], one[1], Vector2(168, HEIGHT), "", true).tooltip_text = one[2]
	_add(ends, "tool_unbend", "Remove bend", Vector2(168, HEIGHT)).tooltip_text = "Take the bend off"
	for id in ["tool_join", "tool_feet", "tool_unbend"]:
		_buttons[id].add_theme_font_size_override("font_size", 20)
	_add(ends, "finish", "", Vector2(110, HEIGHT), "check").tooltip_text = "Complete this profile and start a new one"
	_add(ends, "line", "Line", Vector2(150, HEIGHT))
	_add(ends, "other", "", Vector2(224, HEIGHT))
	_add(ends, "start_here", "Start here", Vector2(224, HEIGHT))
	_add(ends, "set", "Set", Vector2(150, HEIGHT)).theme_type_variation = &"ButtonAccent"
	_add(ends, "unset", "Leave it", Vector2(150, HEIGHT)).tooltip_text = "Do not change this size"
	_add(ends, "delete", "Delete", Vector2(150, HEIGHT))
	var keys := VBoxContainer.new()
	keys.add_theme_constant_override("separation", 8)
	columns.add_child(keys)
	for line in DIGITS:
		var row := _row(keys)
		for k in line:
			_add(row, "key:" + k, "" if k == "<" else k, KEY, "backspace" if k == "<" else "")
	_buttons["key:<"].tooltip_text = "Take the last digit off"
	var tools := _row()
	for i in range(1, Drawing.TOOL_WORDS.size()):
		_add(tools, "tool:%d" % i, Drawing.TOOL_WORDS[i], Vector2(200, HEIGHT), TOOL_ICONS[i], true).tooltip_text = TOOL_TIPS[i]


func _row(into: Node = self) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	into.add_child(row)
	return row


func _add(into: Node, id: String, text: String, size_px: Vector2, icon := "", toggles := false) -> Button:
	var b := Button.new()
	b.name = id.validate_node_name()
	b.text = text
	b.clip_text = true
	b.custom_minimum_size = size_px
	b.toggle_mode = toggles
	if icon != "":
		b.icon = UiIcons.texture(icon, 34)
		b.expand_icon = false
		b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if text != "" else HORIZONTAL_ALIGNMENT_CENTER
	b.add_theme_font_size_override("font_size", tokens.font_body)
	var axis := G.AXIS_KEYS.find(id)
	if id.begins_with("flip:"):
		axis = id.get_slice(":", 1).to_int()
	if SketchPlane.named(id) != null:
		axis = SketchPlane.named(id).axis
	if axis >= 0:
		var colour := View.axis_colour(axis).lightened(0.25)
		for key in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			b.add_theme_color_override(key, colour)
	b.pressed.connect(func() -> void: _on_pressed(id))
	into.add_child(b)
	_buttons[id] = b
	return b


func _on_pressed(id: String) -> void:
	if id == "swap" and Time.get_ticks_msec() - _plus_at < PLUS_GUARD_MS:
		return
	if id == "plus":
		_plus_at = Time.get_ticks_msec()
	pressed.emit(id)


func button(id: String) -> Button:
	return _buttons[id]


# What it shows.

func _show(id: String, on: bool, enabled := true, lit := false) -> void:
	var b: Button = _buttons[id]
	b.visible = on
	b.disabled = not enabled
	if b.toggle_mode:
		b.set_pressed_no_signal(lit)


func _set_box(i: int, title: String, typed: String, seen: String, unit: String, lit: bool) -> void:
	_box[i].text = "%s  %s" % [title, (typed if typed != "" else seen) + ("" if typed == "" and seen == "" else unit)]
	_box[i].add_theme_color_override("font_color", tokens.warn if typed != "" else tokens.text_dim)
	_box[i].set_pressed_no_signal(lit)


func refresh(session: Session, choosing: Choosing, busy: bool, picking := false) -> void:
	## `picking`: the next pull picks a plane or a face to draw on.
	var d := session.drawing
	var draw := not session.selecting
	var aimed := session.aim != null
	var tool := d.tool
	var aims: bool = tool in [Drawing.Tool.PULL, Drawing.Tool.MIRROR]
	_show("exit", true, not busy)
	_show("cancel", true, not busy and d.tool == Drawing.Tool.DRAW) # (a tool has a Leave of its own: this one is for the whole sketch)
	_show("draw", true, not busy, draw)
	_show("select", true, not busy, not draw)
	var in_tool := tool != Drawing.Tool.DRAW
	var on_plane := d.plane != null and not in_tool
	for id in ["auto", "x", "y", "z", "plane"]:
		_show(id, draw and not on_plane and (not in_tool or aims and id != "plane"), not busy and (id != "plane" or aimed), id == "auto" and d.lock < 0 or d.lock >= 0 and id == G.AXIS_KEYS[d.lock])
	_show("axes", draw and on_plane, not busy)
	for p in SketchPlane.main():
		_show(p.name, draw and on_plane, not busy, d.plane == p and not picking)
	var picked: Variant = d.plane.ref if on_plane else null
	_show("pick", draw and on_plane, not busy, picking or picked != null)
	_buttons["pick"].text = "Pick" if picking or picked == null else ("Face" if picked.has("face_ref") else "Plane")
	for k in 3:
		_show("flip:%d" % k, tool == Drawing.Tool.BOX, not busy)
		_buttons["flip:%d" % k].text = ("" if d.box_signs()[k] > 0 else "−") + G.AXIS_NAMES[k]
	for i in range(1, Drawing.TOOL_WORDS.size()):
		_show("tool:%d" % i, true, not busy and not picking and (tool == i or session.can_start(i)), tool == i)
	for id in ["tool_cancel", "tool_do"]:
		_show(id, in_tool, not busy)
	_show("tool_join", tool == Drawing.Tool.PULL, not busy, d.join)
	_show("tool_feet", tool == Drawing.Tool.BOX, not busy, d.feet)
	_show("tool_unbend", tool == Drawing.Tool.BEND and not is_nan(d.bend_there()), not busy)
	if in_tool:
		_refresh_tool(session, busy, aimed)
	elif draw:
		_refresh_draw(session, busy, aimed and not picking)
	else:
		_refresh_select(choosing, busy)


func _size_boxes(n: int) -> void:
	for i in 3:
		_box[i].custom_minimum_size.x = 210.0 if n == 0 else BOX_WIDTHS[n]


func _refresh_tool(session: Session, busy: bool, aimed: bool) -> void:
	## Pull, Mirror, Box frame, Split and Bend: their numbers, how they go, and what makes them.
	var d := session.drawing
	var next: Variant = session.look().proposal if aimed else null
	var rows := [] # [title, typed, seen, unit]
	match d.tool:
		Drawing.Tool.PULL:
			rows = [["Apart", d.digits()[0], G.plain_number(next.length, 1) if next is Rules.Proposal else "", " mm"], ["Copies", str(d.copies), "", ""]]
		Drawing.Tool.MIRROR:
			rows = [["Mirror along", "", G.AXIS_NAMES[next.axis] if next is Rules.Mirror else "", ""]]
		Drawing.Tool.BOX:
			for i in 3:
				rows.append([Drawing.BOX_NAMES[i], d.digits()[i], "", ""])
		Drawing.Tool.SPLIT:
			rows = [["Bays", d.digits()[0], "", ""], ["At most", d.digits()[1], "", " mm"]]
		Drawing.Tool.BEND:
			rows = [["Radius", d.digits()[0], "" if is_nan(d.bend_there()) else G.plain_number(d.bend_there(), 2), " mm"]]
	_size_boxes(rows.size())
	for i in 3:
		_show("box:%d" % i, i < rows.size(), not busy)
		if i < rows.size():
			_set_box(i, rows[i][0], rows[i][1], rows[i][2], rows[i][3], d.fields() > 1 and d.field() == i)
	for id in ["plus", "swap", "finish", "line", "other", "start_here", "set", "unset", "delete"]:
		_show(id, false)
	_buttons["tool_cancel"].text = "Leave %s" % Drawing.TOOL_WORDS[d.tool]
	_buttons["tool_do"].text = "Next" if d.tool == Drawing.Tool.BOX and not d.is_typed() else Drawing.TOOL_WORDS[d.tool]
	for row in DIGITS:
		for k in row:
			_show("key:" + k, true, not busy and aimed and d.tool != Drawing.Tool.MIRROR)


func _refresh_draw(session: Session, busy: bool, aimed: bool) -> void:
	var d := session.drawing
	var two := d.has_two_fields()
	var across_up := d.across_up()
	var next: Variant = session.look().proposal if aimed else null
	var values := ["", ""]
	if next is Rules.Proposal and d.base() != null:
		values = [_seen(next.across), _seen(next.up)] if across_up else [_seen(next.length), _seen(next.angle)]
	_size_boxes(0)
	_show("box:0", true, not busy)
	_show("box:1", two, not busy)
	_show("box:2", false)
	_set_box(0, "Across" if across_up else "Length", d.digits()[0], values[0], " mm", two and d.field() == 0)
	_set_box(1, "Up" if across_up else "Angle", d.digits()[1], values[1], " mm" if across_up else "°", two and d.field() == 1)
	var plus := d.is_drawing() and d.has_digits()
	_show("plus", plus, not busy and aimed)
	_show("swap", two and d.is_drawing() and not plus, not busy)
	_buttons["swap"].tooltip_text = "Type a length and an angle" if across_up else "Type across and up"
	_show("finish", true, not busy and d.is_drawing())
	_show("line", true, not busy and aimed)
	_buttons["line"].text = "Line" if d.is_drawing() else "Start"
	var other := d.other_words(next) if next != null else ""
	_show("other", other != "", not busy)
	_buttons["other"].text = other
	_show("start_here", other == "" and not d.walked().is_empty(), not busy)
	for id in ["set", "unset", "delete"]:
		_show(id, false)
	for row in DIGITS:
		for k in row:
			_show("key:" + k, true, not busy and aimed)


func _refresh_select(choosing: Choosing, busy: bool) -> void:
	var z := choosing.size_to_type()
	var open := not choosing.sizing.is_empty()
	_size_boxes(0)
	_show("box:0", not z.is_empty(), not busy)
	if not z.is_empty():
		_set_box(0, Words.size_name(z), choosing.sizing["digits"] if open else "", G.plain_number(z["value"], 2), "°" if Words.is_angle(z) else " mm", open)
	for id in ["box:1", "box:2", "plus", "swap", "finish", "line", "other", "start_here"]:
		_show(id, false)
	_show("set", open, not busy)
	_show("unset", open, not busy)
	_show("delete", true, not busy and not choosing.to_delete().is_empty())
	for row in DIGITS:
		for k in row:
			_show("key:" + k, true, not busy and not z.is_empty())


static func _seen(value: float) -> String:
	return "" if is_nan(value) else G.plain_number(absf(value), 1)
