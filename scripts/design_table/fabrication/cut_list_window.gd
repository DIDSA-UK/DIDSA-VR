extends "res://scripts/diegetic_panel.gd"
## The cut list of the part on the table, over all its frames, and the bars to buy for it. A pull on a row lights up its pieces, and one on a member its row. Saving it as a
## file is the flat app's.

signal row_chosen(body_ids: Array) ## of the lit row; none when it was let go

const CutList := preload("res://scripts/design_table/fabrication/cut_list.gd")
const FrameApi := preload("res://scripts/design_table/fabrication/frame_api.gd")
const Store := preload("res://scripts/design_table/fabrication/section_store.gd")
const Sections := preload("res://scripts/design_table/fabrication/sections.gd")
const ROW := 58.0

var dock := Transform3D()
var part_id := ""
var api: FrameApi
var store: Store
var list: CutList = null
var error := ""
var buying := false ## the page with the bars
var chosen := 0 ## the number of the lit row

var _type: Callable ## (title, initial, callback, "full" for one with letters): the table's keyboard
var _name_of: Callable
var _loading := false
var _again := false
var _about: Label
var _rows: VBoxContainer
var _tabs: HBoxContainer
var _row_of := {}


func setup_for_table(left: XRController3D, right: XRController3D, camera: XRCamera3D, type: Callable, name_of: Callable) -> void:
	_type = type
	_name_of = name_of
	panel_title = "Cut list"
	panel_size = Vector2(0.42, 0.46)
	viewport_size = Vector2i(722, 791)
	setup(left, right, camera)
	set_title("Cut list")


func _place_in_front_of_camera() -> void:
	transform = dock


func _build_content() -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_about = Label.new()
	_about.theme_type_variation = &"LabelDim"
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_about)
	_tabs = HBoxContainer.new()
	column.add_child(_tabs)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 4)
	scroll.add_child(_rows)
	column.add_child(scroll)
	scroll_target = scroll
	return column


func show_for(with: FrameApi, kept: Store, part: String) -> void:
	api = with
	store = kept
	if part != part_id:
		list = null
		chosen = 0
	part_id = part
	error = ""
	if not is_open():
		open()
	refresh()


func _on_closed() -> void:
	part_id = ""
	list = null
	if chosen != 0:
		chosen = 0
		row_chosen.emit([])


func refresh() -> void:
	## The part or how bars are bought has changed. One call at a time, and once more when something changed meanwhile.
	if part_id == "":
		return
	if _loading:
		_again = true
		return
	_loading = true
	while true:
		_again = false
		var of := part_id
		_fill()
		var r := await api.cut_list(of, store.buying)
		if not is_inside_tree():
			return
		if part_id == of and not _again:
			error = r["words"]
			if r["ok"]:
				# The numbers go by what else there is: the lit row stays with its bodies.
				var lit := _bodies_of(chosen)
				list = CutList.new(r["value"])
				chosen = 0 if lit.is_empty() else int(list.item_of(lit[0]).get("item", 0))
		if not _again or part_id == "":
			break
	_loading = false
	if part_id != "":
		_fill()


func _bodies_of(number: int) -> Array:
	return list.item(number).get("body_ids", []) if list != null and number != 0 else []


func choose(number: int) -> void:
	chosen = 0 if number == chosen else number
	_fill()
	row_chosen.emit(_bodies_of(chosen))


func choose_body(body_id: String) -> bool:
	## The row of a member that was pulled on lights and comes into sight. False when it is no piece of the list.
	var item := list.item_of(body_id) if list != null else {}
	if item.is_empty():
		return false
	chosen = int(item["item"])
	buying = false
	_fill()
	await get_tree().process_frame
	if _row_of.has(chosen) and is_instance_valid(scroll_target):
		scroll_target.ensure_control_visible(_row_of[chosen])
	return true


func _button(text: String, pressed: Callable, high := 44.0) -> Button:
	var b := Button.new()
	b.text = text
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(0, high)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", tokens.font_tiny)
	b.pressed.connect(func() -> void:
		UiFeedback.haptic(_right, "tick")
		pressed.call())
	return b


func _say(text: String, warning := false) -> void:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", tokens.font_tiny)
	if warning:
		l.modulate = Color(1.0, 0.62, 0.45)
	_rows.add_child(l)


func _fill() -> void:
	for old in [_tabs, _rows]:
		for c in old.get_children():
			old.remove_child(c)
			c.queue_free()
	_row_of = {}
	_about.text = "Working it out..." if list == null and error == "" else (list.totals_words() if list != null else "")
	for page in [["Pieces", false], ["Bars to buy", true]]:
		var b := _button(page[0], func() -> void:
			buying = page[1]
			_fill())
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.toggle_mode = true
		b.set_pressed_no_signal(buying == page[1])
		_tabs.add_child(b)
	if error != "":
		_say(error, true)
		_rows.add_child(_button("Try again", refresh))
	if buying:
		_fill_settings() # (also without a list, so that a number the server refused can be put right)
	if list == null:
		return
	if list.items().is_empty():
		_say("No members yet")
	elif buying:
		_fill_bars()
	else:
		for i in list.items():
			_rows.add_child(_piece_row(i))
	for one in list.not_counted():
		var n := int(one["count"])
		_say("%d %s made by %s %s not counted: joined with something else" % [n, "copy" if n == 1 else "copies", _name_of.call(str(one["feature_id"])), "is" if n == 1 else "are"], true)


func _piece_row(i: Dictionary) -> Button:
	var second := [CutList.ends_words(i)]
	if i.get("handed", false):
		second.append("has a mirror image")
	second.append(str(i["material"]) if str(i.get("material", "")) != "" else "no material")
	var mass: Variant = i.get("mass_total_kg")
	var b := _button("%d.  %d × %s   %.1f mm%s\n      %s" % [int(i["item"]), int(i["quantity"]), i["section"], float(i["length_mm"]),
			"" if mass == null else "   %.2f kg" % mass, "  ·  ".join(second.filter(func(w: String) -> bool: return w != ""))], func() -> void: choose(int(i["item"])), ROW)
	b.toggle_mode = true
	b.set_pressed_no_signal(int(i["item"]) == chosen)
	_row_of[int(i["item"])] = b
	return b


func _fill_settings() -> void:
	var line := HBoxContainer.new()
	for one in [["stock_mm", "Bars of", Store.MOST_STOCK_MM, 1.0], ["kerf_mm", "Saw cut", Store.MOST_KERF_MM, 0.0], ["trim_mm", "End trim", Store.MOST_TRIM_MM, 0.0]]:
		line.add_child(_button("%s %s" % [one[1], Sections.mm_text(float(store.buying[one[0]]))], func() -> void:
			_type.call("%s (mm)" % one[1], Sections.mm_text(float(store.buying[one[0]])), func(text: String) -> void:
				var mm := text.strip_edges().replace(",", ".")
				if mm.is_valid_float() and mm.to_float() >= one[3] and mm.to_float() <= one[2]:
					store.set_buying(one[0], mm.to_float())
					refresh(), "")))
	_rows.add_child(line)


func _fill_bars() -> void:
	_say(list.bars_words())
	for row in list.too_long():
		_say("Item %d (%s mm) is longer than any bar" % [int(row["item"]), Sections.mm_text(float(row.get("length_mm", 0.0)))], true)
	var sections := {}
	for i in list.items() + list.bars():
		sections.get_or_add(str(i.get("section", "")), [])
	for b in list.bars():
		sections[str(b.get("section", ""))].append(b)
	for section in sections:
		var lengths: Array = store.lengths_of(section)
		var text := ", ".join(lengths.map(func(l: float) -> String: return Sections.mm_text(l)))
		_rows.add_child(_button("%s:  bars of %s mm" % [section, text], func() -> void:
			_type.call("Bars of %s (mm, several with a space)" % section, text.replace(",", ""), func(typed: String) -> void:
				var read := Store.read_lengths(typed)
				if typed.strip_edges() == "" or not read.is_empty():
					store.set_lengths(section, read)
					refresh(), "full")))
		for b in sections[section]:
			_say("   " + CutList.bar_words(b))
