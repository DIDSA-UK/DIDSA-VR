extends "res://scripts/diegetic_panel.gd"
## Which section: the ones used last, or a metal, a family and a size of it, with a drawing of what is chosen. Nothing is taken before "Use it". Typed sizes, the
## user's own sections and a search are the flat app's; a frame that has one of those shows it here as any other.
## In PLACE mode it is only the drawing of a member's section, and a pull on a point or a corner of it puts the member's line there.

signal chosen(choice: Dictionary)
signal place_chosen(place: Dictionary)

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const FrameApi := preload("res://scripts/design_table/fabrication/frame_api.gd")
const Sections := preload("res://scripts/design_table/fabrication/sections.gd")
const Store := preload("res://scripts/design_table/fabrication/section_store.gd")
const SectionDrawing := preload("res://scripts/design_table/fabrication/section_drawing.gd")
const RECENT := "Recent"
const ROW := 44.0

var dock := Transform3D() ## in the table's frame
var api: FrameApi
var catalogue: Sections
var store: Store
var choice := {} ## what "Use it" takes
var page := RECENT ## RECENT, a metal, or the id of a family
var in_frame: Array = [] ## the sections the frame has
var placing := false

var _outline_of := {}
var _asks := 0
var _tabs: HFlowContainer
var _list: VBoxContainer
var _pages: Control
var _drawing: SectionDrawing
var _name: Label
var _facts: Label
var _materials: HFlowContainer
var _star: Button
var _use: Button


func setup_for_table(left: XRController3D, right: XRController3D, camera: XRCamera3D) -> void:
	panel_title = "Section"
	panel_size = Vector2(0.50, 0.42)
	viewport_size = Vector2i(860, 722)
	setup(left, right, camera)
	set_title("Section")


func _place_in_front_of_camera() -> void:
	transform = dock


func _build_content() -> Control:
	var both := HBoxContainer.new()
	both.add_theme_constant_override("separation", 14)
	var pages := VBoxContainer.new()
	pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pages.size_flags_stretch_ratio = 1.15
	_tabs = HFlowContainer.new()
	pages.add_child(_tabs)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 4)
	scroll.add_child(_list)
	pages.add_child(scroll)
	scroll_target = scroll
	_pages = pages
	both.add_child(pages)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.add_theme_constant_override("separation", 6)
	_name = Label.new()
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	side.add_child(_name)
	_drawing = SectionDrawing.new()
	_drawing.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_drawing.custom_minimum_size = Vector2(200, 200)
	_drawing.placed.connect(func(place: Dictionary) -> void:
		UiFeedback.haptic(_right, "tick")
		place_chosen.emit(place))
	side.add_child(_drawing)
	_facts = Label.new()
	_facts.theme_type_variation = &"LabelDim"
	_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	side.add_child(_facts)
	_materials = HFlowContainer.new()
	side.add_child(_materials)
	var last := HBoxContainer.new()
	_star = _button("Favourite", func() -> void:
		store.set_favourite(choice, not store.is_favourite(choice))
		_refresh())
	_star.toggle_mode = true
	last.add_child(_star)
	_use = _button("Use it", func() -> void: use())
	_use.theme_type_variation = &"ButtonAccent"
	_use.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	last.add_child(_use)
	side.add_child(last)
	both.add_child(side)
	return both


func _button(text: String, pressed: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, ROW)
	b.add_theme_font_size_override("font_size", tokens.font_tiny)
	b.pressed.connect(func() -> void:
		UiFeedback.haptic(_right, "tick")
		pressed.call())
	return b


# --- Choosing a section ---------------------------------------------------------------------------

func ask(with: FrameApi, of: Sections, kept: Store, current: Dictionary, used: Array) -> void:
	## `current`: what is chosen now ({} for nothing). `used`: the sections the frame has.
	api = with
	catalogue = of
	store = kept
	placing = false
	in_frame = used
	choice = current
	page = RECENT if not (store.recent.is_empty() and store.favourites.is_empty() and in_frame.is_empty()) else Sections.METALS[0]
	set_title("Section")
	if not is_open():
		open()
	_refresh()


func use() -> void:
	if not placing and not choice.is_empty():
		var taken := choice
		store.used(taken)
		close()
		chosen.emit(taken)


func set_page(to: String) -> void:
	page = to
	_refresh()
	scroll_target.scroll_vertical = 0


func pick(to: Dictionary) -> void:
	choice = to
	_refresh()


func _refresh() -> void:
	_pages.visible = not placing
	_star.visible = not placing
	_use.visible = not placing
	for old in [_tabs, _list, _materials]:
		for c in old.get_children():
			old.remove_child(c)
			c.queue_free()
	var section: Dictionary = choice.get("section", {})
	_name.text = str(section.get("name", "Choose a section"))
	if not placing:
		_fill_pages()
		_star.set_pressed_no_signal(not choice.is_empty() and store.is_favourite(choice))
		_star.disabled = choice.is_empty()
		_use.disabled = choice.is_empty()
		for m in catalogue.materials_of(catalogue.family(str(section.get("family", "")))):
			var b := _button(m["name"], func() -> void: pick({"section": section, "material": m}))
			b.toggle_mode = true
			b.set_pressed_no_signal(choice.get("material") is Dictionary and choice["material"].get("material_id") == m["material_id"])
			_materials.add_child(b)
	_draw_section(section)


func _fill_pages() -> void:
	var family := catalogue.family(page)
	var metal := page if family.is_empty() else Sections.metal_of(family)
	for one in [RECENT] + Sections.METALS:
		var b := _button(one, func() -> void: set_page(one))
		b.toggle_mode = true
		b.set_pressed_no_signal(one == metal)
		_tabs.add_child(b)
	if page == RECENT:
		for group in [["In this frame", in_frame], ["Used last", store.recent], ["Favourites", store.favourites]]:
			if not group[1].is_empty():
				_caption(group[0])
				for c in group[1]:
					_choice_row(c)
		if _list.get_child_count() == 0:
			_caption("None yet: choose a metal above")
	elif family.is_empty():
		for f in catalogue.of_metal(page):
			_list.add_child(_button(f["name"], func() -> void: set_page(f["id"])))
	else:
		_list.add_child(_button("‹  " + str(family["name"]), func() -> void: set_page(metal)))
		var grid: GridContainer = null
		var common := true
		for size in Sections.common_first(family):
			var its: bool = size.get("common", false)
			if grid == null or its != common:
				common = its
				_caption("Common sizes" if common else ("Other sizes" if grid != null else "Sizes"))
				grid = GridContainer.new()
				grid.columns = 2
				_list.add_child(grid)
			var made := catalogue.choice(family, size, choice.get("material"))
			var b := _button(str(size["name"]), func() -> void: pick(made))
			b.clip_text = true
			b.toggle_mode = true
			b.set_pressed_no_signal(FrameState.same_json(made["section"], choice.get("section")))
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(b)


func _caption(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"LabelSmall"
	_list.add_child(l)


func _choice_row(c: Dictionary) -> void:
	var material: Variant = c.get("material")
	var b := _button("%s%s" % [c["section"]["name"], ",  %s" % material["name"] if material is Dictionary and material.has("name") else ""], func() -> void: pick(c))
	b.clip_text = true
	b.toggle_mode = true
	b.set_pressed_no_signal(FrameState.same_json(c, choice))
	_list.add_child(b)


# --- Where the line runs ------------------------------------------------------------------------

func ask_place(with: FrameApi, section: Dictionary, member: Dictionary, one_section: bool) -> void:
	## `member`: what is chosen for it. `one_section`: false when several members of different sections are changed, for which a corner of one means nothing.
	api = with
	placing = true
	choice = {"section": section}
	set_title("Pull on a point: the line runs there")
	if not is_open():
		open()
	_drawing.choice = member
	_drawing.set_meta("one", one_section)
	_refresh()


# --- The drawing ----------------------------------------------------------------------------------

func _draw_section(section: Dictionary) -> void:
	_facts.text = ""
	_asks += 1 # (an outline that is still on its way is for another section)
	if section.is_empty():
		_drawing.say("")
		return
	var outline := _outline_of
	if _outline_of.get("section") != section:
		var mine := _asks
		if section["shape"] == "own":
			outline = Sections.outline_of_own(section)
		else:
			_drawing.say("...")
			var r := await api.outline(section["shape"], section["dims"])
			if mine != _asks or not is_inside_tree():
				return
			if not r["ok"]:
				_drawing.say(r["words"])
				return
			outline = r["value"]
		if outline.is_empty():
			_drawing.say("Its outline is not known")
			return
		_outline_of = {"section": section, "outline": outline}
	_show_outline(section, _outline_of["outline"])


func _show_outline(section: Dictionary, outline: Dictionary) -> void:
	var facts := [Sections.walls_text(section["dims"])]
	if outline.has("kg_m_steel"):
		var material: Variant = choice.get("material")
		var share: float = float(material["density_g_cm3"]) / 7.85 if material is Dictionary else 1.0
		facts.append("%.2f kg/m%s" % [float(outline["kg_m_steel"]) * share, "" if material is Dictionary else " in steel"])
	if str(section.get("standard", "")) != "":
		facts.append(section["standard"])
	_facts.text = "   ".join(facts.filter(func(f: String) -> bool: return f != ""))
	_drawing.show_section(outline, _drawing.choice if placing else {}, Sections.places(outline, _drawing.get_meta("one", true)) if placing else [])
