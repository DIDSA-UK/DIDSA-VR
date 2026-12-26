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
const HEIGHT := 78.0
const KEY := Vector2(76, HEIGHT)
const LEFT := 500.0 ## as wide as the two boxes and the switch: the digits stay where they are, and the deck's own buttons on the panel
const PLUS_GUARD_MS := 600 ## the button that takes the plus's place is not for the second pull of a double one

var tokens: Resource
var _buttons := {} ## id -> Button
var _ways: HBoxContainer
var _box: Array = [] ## the two number boxes
var _plus_at := -PLUS_GUARD_MS


func setup(with_tokens: Resource) -> void:
	tokens = with_tokens
	name = "Sketch3DPad"
	add_theme_constant_override("separation", 10)
	var top := _row()
	_add(top, "exit", "Exit sketch", Vector2(218, HEIGHT), "enforce").tooltip_text = "Keep the sketch and close it"
	_add(top, "cancel", "Cancel", Vector2(130, HEIGHT)).tooltip_text = "Put the sketch back as it was"
	top.add_child(VSeparator.new())
	_add(top, "draw", "Draw", Vector2(108, HEIGHT), "", true)
	_add(top, "select", "Select", Vector2(108, HEIGHT), "", true)
	top.add_child(VSeparator.new())
	_ways = HBoxContainer.new()
	top.add_child(_ways)
	for one in ["auto", "x", "y", "z", "plane", "axes", "XY", "YZ", "XZ", "pick"]:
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
	for i in 2:
		var box := _add(boxes, "box:%d" % i, "", Vector2(210, HEIGHT), "", true)
		box.add_theme_font_size_override("font_size", 20) # (room for "Length  1234.5 mm")
		_box.append(box)
	_add(boxes, "swap", "", Vector2(64, HEIGHT), "swap")
	_add(boxes, "plus", "", Vector2(64, HEIGHT), "plus").tooltip_text = "Add another distance before drawing"
	var ends := _row(left)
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
	_show("exit", true, not busy)
	_show("cancel", true, not busy)
	_show("draw", true, not busy, draw)
	_show("select", true, not busy, not draw)
	var on_plane := d.plane != null
	for id in ["auto", "x", "y", "z", "plane"]:
		_show(id, draw and not on_plane, not busy and (id != "plane" or aimed), id == "auto" and d.lock < 0 or d.lock >= 0 and id == G.AXIS_KEYS[d.lock])
	_show("axes", draw and on_plane, not busy)
	for p in SketchPlane.main():
		_show(p.name, draw and on_plane, not busy, d.plane == p and not picking)
	var picked: Variant = d.plane.ref if on_plane else null
	_show("pick", draw and on_plane, not busy, picking or picked != null)
	_buttons["pick"].text = "Pick" if picking or picked == null else ("Face" if picked.has("face_ref") else "Plane")
	if draw:
		_refresh_draw(session, busy, aimed and not picking)
	else:
		_refresh_select(choosing, busy)


func _refresh_draw(session: Session, busy: bool, aimed: bool) -> void:
	var d := session.drawing
	var two := d.has_two_fields()
	var across_up := d.across_up()
	var next: Variant = session.look().proposal if aimed else null
	var values := ["", ""]
	if next is Rules.Proposal and d.base() != null:
		values = [_seen(next.across), _seen(next.up)] if across_up else [_seen(next.length), _seen(next.angle)]
	_show("box:0", true, not busy)
	_show("box:1", two, not busy)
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
	_show("box:0", not z.is_empty(), not busy)
	if not z.is_empty():
		_set_box(0, Words.size_name(z), choosing.sizing["digits"] if open else "", G.plain_number(z["value"], 2), "°" if Words.is_angle(z) else " mm", open)
	for id in ["box:1", "plus", "swap", "finish", "line", "other", "start_here"]:
		_show(id, false)
	_show("set", open, not busy)
	_show("unset", open, not busy)
	_show("delete", true, not busy and not choosing.to_delete().is_empty())
	for row in DIGITS:
		for k in row:
			_show("key:" + k, true, not busy and not z.is_empty())


static func _seen(value: float) -> String:
	return "" if is_nan(value) else G.plain_number(absf(value), 1)
