extends "res://scripts/tree/occurrence_tree_view.gd"
## The tree at the design table's left, from John's sketch. Two tabs:
##   BUILD  the part on the table as the LIVE PART of spec section 13 (C8), drawn by the same component as PARTS (one list, one bottom bar): the Bodies, Planes,
##          Surfaces and Curves folders (the Origin folder with the three default planes first, X11), then every feature that made it in build order. What the selected row can do (Edit, Fix, Lines, Hide / Show, Roll
##          back / forward, Delete; a folder's Hide / Show; the part's Rename) is in the bottom bar (Model.build_actions); the logic is table_build.gd, this is only
##          its view. It opens as soon as a part goes on the table.
##   PARTS  the one occurrence tree component (C6, scripts/tree/occurrence_tree_view.gd) with the Table scope (occurrence_tree_scope.gd): the world's
##          assembly, its rows, Find, the bottom bar. Select a row; the bar adds two actions to the World tree's (Fix, Hide, Isolate, Rename, Room, Delete):
##   Table  puts that part on the table to edit it, without carrying it there;
##   Bring  moves it to a spot in front of you in the arena (an ordinary, undoable move).
## Only parts with geometry in the arena can be taken: on a sub-assembly row both are greyed with the reason (open it and take one of its parts).
## It is a child of the console, so it moves with it; its own grab handle still moves it separately, and its X puts it away
## until the table is next opened.
##
## Pulling a row out by dragging it is not built: the laser freezes the pointer while the trigger is held (laser_surface.gd, so
## a shaky squeeze can't cancel a button press), so a drag from a row would need a second gesture of its own.

var table ## design_table.gd
var _new_part_button: Button
var _tab_build: Button
var _tab_parts: Button
var _parts_pane: Control ## the one pane: the shared component's list and bar (both tabs draw into it)
var _tab := "parts"
var _build_dirty := false
var _build_open := {} ## the live part's open folder keys (spec 13: they start closed)
var _build_key := NO_KEY ## the selected row that is not a feature or a body: "" the part's own row, a folder's or a default plane's key
var _build_seen_sel := "" ## the feature / body selection the last `changed` saw: only a change of it (a pick in 3D, the drawer) clears a pressed folder or plane row (C8-3)
var _build_srows: Array = [] ## the rows listed at the last rebuild
var _tab_scroll := {} ## tab -> the list's scroll position when it was left
var _build_part_seen := "" ## the Part the open folders and the selection belong to
var _pending_feature := {} ## C9: {part_id, id, node}: Table was pressed on a feature row; the feature is selected in BUILD once the part's features have been read
const NO_KEY := "-" ## (no such row key: nothing of the other kinds is selected)
const ORIGIN_KINDS := ["origin_point", "origin_axis", "default_plane"] ## tree contract 7: the Origin folder's rows; their eyes are the drawer's two switches and work on any backend
@export var dock_position := Vector3(-0.50, 0.20, 0.06) ## in the console's frame
@export var dock_yaw_degrees: float = 24.0 ## turns the panel in towards the slab

const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const Visibility := preload("res://scripts/design_table/visibility.gd")


func setup_for_table(p_table, left: XRController3D, right: XRController3D, camera: XRCamera3D, main: Node) -> void:
	table = p_table
	scope = Scope.for_table(p_table)
	setup_tree(left, right, camera, main)
	panel_title = "Table tree"
	set_title("Table tree")
	panel_size = Vector2(0.30, 0.40)
	viewport_size = Vector2i(516, 688)
	_apply_panel_size(panel_size, true)
	_base_width = panel_size.x
	# "+" in the header beside the close button: a new empty part on the table (the same as the tablet's Table page > New part).
	var plus := add_header_button("", func() -> void: table.new_part(), false)
	plus.icon = UiIcons.texture("plus", 64)
	plus.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plus.expand_icon = false
	plus.theme_type_variation = &"ButtonAccent"
	_header.move_child(plus, _header.get_child_count() - 2) # between the title and the close button
	_new_part_button = plus


func attach_build(build) -> void:
	## The table's Build tree state (table_build.gd) is what the Build tab shows; the tab redraws whenever it changes, and the
	## window opens on it as soon as a part goes on the table.
	build.changed.connect(_on_build_changed)
	table.editor.state_changed.connect(func(_state: String) -> void: _on_build_changed()) # the sketch rows offer "Lines" while curves are being picked
	build.visibility.changed.connect(_on_build_changed) # (a reference-plane switch moved: the Planes folder's rows follow it)
	table.part_seated.connect(func(_part: Node3D) -> void: show_tab("build"))
	table.part_lifted.connect(func(_part: Node3D) -> void: _pending_feature = {})
	table.part_edited.connect(note_part_edited) # (C9: a feature added or taken back: the feature rows under the PARTS tab's parts are read again)


func show_tab(which: String) -> void:
	## One list serves both tabs (C8): switching draws the other tab's rows into it, with its own bar. A Find query belongs to the tab it was typed on.
	if _rows_scroll != null:
		_tab_scroll[_tab] = _rows_scroll.scroll_vertical # (each tab keeps its own place in the one list)
	_tab = which
	_bar_row = {} # (the other tab's bar line, and a "Placed N times" count still being read for it, must not land on this tab's bar)
	_bar_uses = ""
	_uses_cache = {}
	_uses_gen += 1
	if _parts_pane == null:
		return
	_tab_parts.set_pressed_no_signal(which == "parts")
	_tab_build.set_pressed_no_signal(which == "build")
	_query = ""
	_unknown_tokens = []
	if which == "build":
		_build_dirty = false # (the rebuild below draws it fresh)
	_toolbar.visible = which == "parts" # (Refresh, Collapse and To selection are the assembly tree's)
	_sync_fold_button() # (the grouping switch is the assembly tree's: hidden on BUILD)
	if which == "parts":
		_set_status("")
	_rebuild_rows() # (B6: the list draws only the rows on screen; what it drew while hidden was laid out for a box with no size)
	_restore_scroll(which)


func _restore_scroll(which: String) -> void:
	## The list is laid out a frame after it is rebuilt: only then can the tab's own scroll position be set. Back on PARTS, a row revealed meanwhile is scrolled into view.
	if _rows_scroll == null or not is_inside_tree():
		return
	await get_tree().process_frame
	if _tab != which or _rows_scroll == null:
		return
	_rows_scroll.scroll_vertical = int(_tab_scroll.get(which, 0))
	_layout_pool()
	if which == "parts" and not _deferred_scroll_path.is_empty():
		var path := _deferred_scroll_path
		_deferred_scroll_path = []
		_scroll_to_row(path)


func current_tab() -> String:
	return _tab


func _on_build_changed() -> void:
	_apply_pending_feature()
	if table.seated == null and _tab == "build":
		show_tab("parts") # the part left the table: back to choosing one
		return
	if table.build != null:
		var sel: String = "%s|%s" % [table.build.selected_id, table.build.selected_body]
		if sel != "|" and sel != _build_seen_sel:
			_build_key = NO_KEY # (a pick in 3D or the drawer selected a feature or body: a folder or plane row pressed earlier is no longer the selection. C8-3: only a new selection does; any other change, a hide or a refresh with a feature still selected, keeps the folder that was pressed)
		_build_seen_sel = sel
	if _tab == "build":
		_redraw_build()
	else:
		_build_dirty = true
	if _tab == "parts":
		_rebuild_bar() # (C6: the bar's Table / Bring read the seat: a part lifted off or put on the table changes them)


func _on_opened() -> void:
	super._on_opened()
	if _build_dirty:
		_build_dirty = false
		_redraw_build()


func _build_content() -> Control:
	## Two tabs over one list: Build (the part on the table as the live part) and Parts (the assembly's parts, to put one on the table or bring it to you). Both are
	## the shared component's list and bottom bar (C8).
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 8)
	var group := ButtonGroup.new()
	_tab_build = _tab_button("Build", "cat_feature", group, "build")
	_tab_parts = _tab_button("Parts", "assembly", group, "parts")
	tabs.add_child(_tab_build)
	tabs.add_child(_tab_parts)
	column.add_child(tabs)
	_parts_pane = super._build_content() # the shared list and bar: sets _status_label, _rows_box, _rows_scroll and scroll_target
	_parts_pane.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_parts_pane)
	_tab_parts.set_pressed_no_signal(_tab == "parts") # (a part seated before the content was built has already chosen the tab)
	_tab_build.set_pressed_no_signal(_tab == "build")
	_toolbar.visible = _tab == "parts"
	return column


func _tab_button(text: String, icon_name: String, group: ButtonGroup, which: String) -> Button:
	var b := Button.new()
	b.text = text
	b.icon = UiIcons.texture(icon_name, 28)
	b.toggle_mode = true
	b.button_group = group
	b.theme_type_variation = &"ButtonRail"
	b.custom_minimum_size = Vector2(0, 56)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_stylebox_override("pressed", tokens.selected_box(tokens.accent))
	b.add_theme_stylebox_override("hover_pressed", tokens.selected_box(tokens.accent))
	b.pressed.connect(func() -> void: show_tab(which))
	return b


# --- The Build tab: the part on the table as the live part (spec 13) ----------------------------------------------------------------------

func _build_mode() -> bool:
	return _tab == "build"


func _set_status(text: String) -> void:
	## The status line is the BUILD tab's title while it shows: the assembly tree's answers and actions must not overwrite it.
	if _tab == "build":
		return
	super._set_status(text)


func _redraw_build() -> void:
	if _rows_box == null or table == null or table.build == null:
		return
	_rebuild_rows()


func _live() -> Dictionary:
	## Spec 13's `live` input for the part on the table (BuildTree.live_part); {} with nothing on it.
	var build = table.build
	if table.seated == null:
		return {}
	var planes_hidden: bool = not build.visibility.is_on(Visibility.REFERENCE_PLANES)
	var origin_hidden: bool = not build.visibility.is_on(Visibility.ORIGIN_AXES)
	return BuildTree.live_part(build.features, build.names, build.body_ids(), build.hidden_ids(), build.rollback_excluded(), planes_hidden, origin_hidden)


func _build_response() -> Dictionary:
	## The part opened on its own, as the assembly-tree call would answer for it: its row is the root (key ""), the live row.
	return {"part_id": str(table.editor.part_id), "part_name": str(table.build.part_name()), "kind": "part", "children": []}


func _add_build_rows() -> void:
	var build = table.build if table != null else null
	_build_srows = []
	if build == null:
		return
	if table.seated == null:
		_status_label.text = "Nothing is on the table.\nCarry a part over the slab, pick one in Parts, or press + for a new one."
		return
	if _build_part_seen != str(table.editor.part_id):
		_build_part_seen = str(table.editor.part_id) # (another part: its folders start closed again, and nothing of the last one stays selected)
		_build_open = {}
		_build_key = NO_KEY
	var notes: PackedStringArray = []
	notes.append("%d feature(s)%s" % [build.features.size(), "  (rolled back)" if build.is_rolled_back_any() else ""])
	if build.is_rolled_back_any():
		notes.append("Rolled back: %d feature(s) skipped on the table. Save, export and mass properties use the whole part." % build.rollback_excluded().size())
	if build.features.is_empty():
		notes.append("Nothing built yet. Pick a plane on the part and sketch.")
	if not build.view_filters_ok:
		notes.append("Hide / Show and Roll back are off: this backend is older than DIDSA-CAD 2026-10-03 and would ignore them. Update the backend to use them.")
	_status_label.text = "%s: %s" % [build.part_name(), "\n".join(notes)]
	var live := _live()
	var response := _build_response()
	var filtering := _filtering()
	var rows: Array
	if filtering:
		var found := Model.filtered_rows(response, _query, _build_open.keys(), false, [], {}, live)
		rows = found["rows"]
		_unknown_tokens = found["unknown"]
		var found_ids := {}
		for r in rows:
			if bool(r["match"]):
				found_ids[id_of(r) if id_of(r) != "" else str(r["key"])] = true # (a plane feature is listed twice: once in Planes, once in build order; it is one match)
		_match_count = found_ids.size()
	else:
		rows = Model.visible_rows(response, _build_open.keys(), false, [], {}, {"live": live})
	_build_srows = rows
	for srow in rows:
		_descs.append({"kind": "build", "srow": srow, "inert": filtering, "dim": filtering and not bool(srow.get("match", false)) and str(srow["kind"]) != "root"})


func _build_query_hint() -> String:
	var hints: PackedStringArray = []
	hints.append("%d match%s." % [_match_count, "" if _match_count == 1 else "es"] if _match_count > 0 else "No matches.")
	for token in _unknown_tokens:
		hints.append("Unknown filter %s." % str(token))
	return " ".join(hints)


static func origin_item(key: String) -> String:
	## Which of the Origin folder's seven a row key names: "xy" / "xz" / "yz" / "origin" / "x" / "y" / "z", "" for none of them.
	for item in Model.ORIGIN_ITEMS:
		if key.ends_with("#" + str(item[3])):
			return str(item[0])
	return ""


static func id_of(srow: Dictionary) -> String:
	## The feature, body, surface or curve id a row of the live part (key `#feature:<id>`, `#plane:feature:<id>`, `#body:<id>`...) stands for; "" for the rest. The live row's
	## key is "" here (the part alone), so a prefix is all there is to strip.
	var key := str(srow.get("key", ""))
	for prefix in ["#plane:feature:", "#feature:", "#body:", "#surface:", "#curve:"]:
		if key.begins_with(prefix):
			return key.trim_prefix(prefix)
	return ""


func _build_row_selected(srow: Dictionary) -> bool:
	var build = table.build
	var id := id_of(srow)
	match str(srow["kind"]):
		"feature":
			return build.selected_id == id
		"body", "surface", "curve":
			return build.selected_body == id # (a hidden feature's body row selects the feature, so it is the feature's own row that lights)
	return _build_key == str(srow["key"])


func _on_build_arrow(srow: Dictionary) -> void:
	if _filtering() or not str(srow["kind"]).ends_with("_folder"):
		return
	var key := str(srow["key"])
	if _build_open.has(key):
		_build_open.erase(key)
	else:
		_build_open[key] = true
	_rebuild_rows()


func _on_build_name(srow: Dictionary) -> void:
	var build = table.build
	var id := id_of(srow)
	match str(srow["kind"]):
		"feature":
			_build_key = NO_KEY
			build.select(id)
			table.editor.select_build_row(id) # T6: the selection drawer offers what the row can do
		"body", "surface", "curve":
			_build_key = NO_KEY
			if build.index_of(id) >= 0: # (a hidden feature's own row: its body is not in the table's copy, so it selects the feature)
				build.select(id)
				table.editor.select_build_row(id)
			else:
				build.select_body(id)
				table.editor.select_body_row(id)
		_:
			_build_key = str(srow["key"])
			if str(srow["kind"]) in ["default_plane", "origin_point", "origin_axis"]:
				build.select_origin(origin_item(str(srow["key"]))) # (one that is switched off is drawn see-through while its row is selected)
			elif build.selected_id != "" or build.selected_body != "" or build.selected_origin != "":
				build.select("") # (clears the lit faces; the redraw follows its `changed`)
			else:
				_rebuild_rows()


func _on_build_eye(srow: Dictionary) -> void:
	_do_hide(srow)


func _bind_build_line(line: HBoxContainer, d: Dictionary) -> void:
	var build = table.build
	var srow: Dictionary = d["srow"]
	var kind := str(srow["kind"])
	var arrow: Button = line.get_child(1)
	var nb: Button = line.get_child(2)
	var folder: Label = line.get_meta("folder")
	var eye: Button = line.get_child(5)
	var is_folder := kind.ends_with("_folder")
	var id := id_of(srow)
	(line.get_child(0) as Control).custom_minimum_size.x = maxi(int(srow["depth"]) - 1, 0) * INDENT_PX
	_show_arrow(arrow, is_folder, bool(srow["open"]), bool(d.get("inert", false)))
	folder.visible = false
	nb.visible = true
	nb.toggle_mode = true
	nb.set_pressed_no_signal(_build_row_selected(srow))
	nb.icon = null if kind == "rollback_bar" else UiIcons.texture(_build_glyph(srow, build), 28)
	nb.text = _build_text(srow, build)
	if kind == "rollback_bar":
		nb.add_theme_color_override("font_color", tokens.accent) # (the bar: the rows below it are skipped; drawn as a full row, the pool's rows are one height)
	var state := str(srow["state"])
	match state:
		"lost_reference":
			nb.add_theme_color_override("font_color", tokens.danger)
		"moved_reference":
			nb.add_theme_color_override("font_color", tokens.warn)
	if bool(srow["hidden"]) or state == "rolled_back" or bool(d.get("dim", false)):
		nb.modulate = Color(1, 1, 1, 0.5)
	_bind_bubble(line, null)
	var key := str(srow["key"])
	line.set_meta("key", "build:" + key)
	# The eye: one tap hides or shows a row without selecting it first; a folder's shows how much of its kind is visible and acts on the whole kind.
	var eye_state := ""
	if is_folder:
		eye_state = _folder_eye(kind, build)
	elif ["feature", "body", "surface", "curve", "default_plane", "origin_point", "origin_axis"].has(kind):
		eye_state = "none" if bool(srow["hidden"]) else "all"
	eye.visible = eye_state != ""
	if eye.visible:
		eye.icon = UiIcons.texture({"all": "eye", "some": "eye_half"}.get(eye_state, "eye_off"), 28)
		eye.disabled = not build.view_filters_ok and not ORIGIN_KINDS.has(kind)
		eye.tooltip_text = "Hide or show"


func _build_glyph(srow: Dictionary, build) -> String:
	match str(srow["kind"]):
		"root":
			return "assembly"
		"feature":
			var f: Dictionary = build.row(id_of(srow))
			return BuildTree.glyph(str(f.get("type", srow.get("type", ""))))
		"default_plane":
			return "feat_plane"
		"origin_point":
			return "feat_origin_point"
		"origin_axis":
			return "feat_origin_axis"
		"body", "surface", "curve":
			return "assembly"
		"origin_folder", "planes_folder":
			return "feat_plane"
	return "cat_feature"


func _build_text(srow: Dictionary, build) -> String:
	## "Extrude 1   Boss 5 mm" and what is wrong or off about it: hidden (or the sketch a feature used up), rolled back, the lost reference's words (all as the old list).
	var kind := str(srow["kind"])
	if kind == "rollback_bar":
		var skipped: int = build.rollback_excluded().size()
		return "━━ Rollback bar ━━" + (("  · %d skipped" % skipped) if skipped > 0 else "")
	if kind.ends_with("_folder"):
		return "%s (%d)" % [str(srow["label"]), int(srow["count"])]
	if kind != "feature":
		return str(srow["label"]) + ("  · hidden" if bool(srow["hidden"]) else "")
	var id := id_of(srow)
	var i: int = build.index_of(id)
	if i < 0:
		return str(srow["label"])
	var is_open: bool = table.editor.sketch3d.is_open() and table.editor.sketch3d.session.feature_id == id or table.editor.frame.is_open() and table.editor.frame.run.feature_id == id # (its row is as it was when it was opened)
	var text := "%s   %s" % [srow["label"], "open" if is_open else BuildTree.summary(build.features, i)]
	if bool(srow["hidden"]):
		var seed_note: String = build.auto_note(id)
		text += "  · %s" % (seed_note if seed_note != "" else "hidden")
	if build.is_rolled_back(id):
		text += "  · rolled back"
	var note := BuildTree.reference_note(build.features[i])
	if note != "":
		text += "  · %s" % note
	return text


func _folder_eye(kind: String, build) -> String:
	## "all" / "some" / "none": how much of the folder's kind is visible ("" = nothing in it to hide).
	if kind == "origin_folder":
		var planes: bool = build.visibility.is_on(Visibility.REFERENCE_PLANES)
		var axes: bool = build.visibility.is_on(Visibility.ORIGIN_AXES)
		return "all" if planes and axes else ("none" if not planes and not axes else "some") # (X11, spec 13 v4, version 7: the point and the axes are the "Origin, axes" switch, the three planes the "Ref. planes" one; Planes holds only the plane features)
	var category := _folder_category(kind)
	var state: Dictionary = build.category_state(category)
	return str(state["state"]) if int(state["total"]) > 0 else ""


static func _folder_category(kind: String) -> String:
	return {"bodies_folder": Visibility.BODIES, "planes_folder": Visibility.PLANES, "surfaces_folder": Visibility.SURFACES, "curves_folder": Visibility.CURVES}.get(kind, "")


# --- The Build tab's bottom bar ------------------------------------------------------------------------------------------------------------------

func _selected_build_row() -> Dictionary:
	## The selected row of the live part, whether or not its folder is open (looked up in the rows with everything open).
	var build = table.build
	if table == null or build == null or table.seated == null:
		return {}
	var everything: Array = Model.visible_rows(_build_response(), [], false, [], {}, {"all": true, "live": _live()})
	for srow in everything:
		if str(srow["kind"]) == "root" and _build_key == "":
			return srow
	for srow in everything:
		if str(srow["kind"]) != "root" and _build_row_selected(srow):
			return srow
	return {}


func _build_ctx(srow: Dictionary) -> Dictionary:
	var build = table.build
	var id := id_of(srow)
	var ctx := {"filters_ok": build.view_filters_ok}
	match str(srow["kind"]):
		"feature":
			ctx["can_edit"] = build.can_edit(id)
			ctx["fixable"] = not BuildTree.fix_target(build.row(id)).is_empty()
			ctx["last"] = build.index_of(id) >= build.features.size() - 1
			ctx["rolled_here"] = build.rollback_to == id
			ctx["armed"] = build.armed(id)
			var picks = table.editor.sketch_picks if table.editor.state == "pick_curves" else null
			if picks != null and is_instance_valid(picks) and picks.sketches.has(id):
				ctx["lines"] = "on" if bool(picks.sketches[id]["included"]) else "off"
		"rollback_bar":
			ctx["rolled"] = build.is_rolled_back_any()
		"root":
			ctx["can_rename"] = table.seated != null and table.editor.part_id != ""
			var sketches: Dictionary = build.category_state(Visibility.SKETCHES)
			ctx["has_sketches"] = int(sketches["total"]) > 0
			ctx["sketches"] = str(sketches["state"])
			var any_visible: bool = build.visibility.is_on(Visibility.REFERENCE_PLANES)
			for category in Visibility.FEATURE_CATEGORIES:
				var st: Dictionary = build.category_state(category)
				any_visible = any_visible or (int(st["total"]) > 0 and str(st["state"]) != "none")
			ctx["any_visible"] = any_visible
		_:
			if str(srow["kind"]).ends_with("_folder"):
				ctx["category"] = _folder_eye(str(srow["kind"]), build)
	return ctx


func _rebuild_bar() -> void:
	if _tab != "build":
		super._rebuild_bar()
		return
	_rebuild_build_bar()


func _rebuild_build_bar() -> void:
	if _bar_buttons == null:
		return
	for child in _bar_buttons.get_children():
		_bar_buttons.remove_child(child)
		child.queue_free()
	_bar_hint.remove_theme_color_override("font_color")
	_bar_row = {}
	_bar_uses = ""
	_bar_greyed = ""
	var srow := _selected_build_row()
	if srow.is_empty():
		_bar_hint.text = "Select a feature, a body or a folder to edit, hide or roll back to it." if table != null and table.seated != null else ""
		return
	var greyed: PackedStringArray = []
	for action in Model.build_actions(srow, _build_ctx(srow)):
		var b := Button.new()
		b.text = str(action["label"])
		b.custom_minimum_size = Vector2(0, ROW_HEIGHT * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", tokens.font_small)
		b.disabled = not bool(action["enabled"])
		if str(action["id"]) == "delete":
			b.theme_type_variation = &"ButtonDanger"
		elif str(action["id"]) == "fix":
			b.theme_type_variation = &"ButtonAccent" # a flagged reference: re-pick it
		if b.disabled:
			greyed.append("%s: %s" % [action["label"], action["why"]])
		b.pressed.connect(_on_build_action.bind(str(action["id"]), srow))
		_bar_buttons.add_child(b)
	var detail := _build_detail(srow)
	var hint := "%s%s%s" % [str(srow["label"]), ("  ·  " + detail) if detail != "" else "", ("  ·  " + "; ".join(greyed)) if not greyed.is_empty() else ""]
	_bar_hint.text = hint
	match str(srow["state"]):
		"lost_reference":
			_bar_hint.add_theme_color_override("font_color", tokens.danger)
		"moved_reference":
			_bar_hint.add_theme_color_override("font_color", tokens.warn)
	_bar_greyed = "; ".join(greyed)
	_bar_row = srow


func _build_detail(srow: Dictionary) -> String:
	## What the selected row says about itself in the bar: a feature's summary and why its state is what it is (the lost reference's words), a folder's size.
	var build = table.build
	var parts: PackedStringArray = []
	match str(srow["kind"]):
		"feature":
			var i: int = build.index_of(id_of(srow))
			if i >= 0:
				var summary := BuildTree.summary(build.features, i)
				if summary != "":
					parts.append(summary)
				var note := BuildTree.reference_note(build.features[i])
				if note != "":
					parts.append(("%s: %s" % [note, BuildTree.mend_text(build.features[i])]) if str(srow["state"]) == "lost_reference" else note)
			if bool(srow["hidden"]):
				var seed_note: String = build.auto_note(id_of(srow))
				parts.append(seed_note if seed_note != "" else "hidden")
			if str(srow["state"]) == "rolled_back":
				parts.append("rolled back")
		"default_plane":
			parts.append("hidden" if bool(srow["hidden"]) else "shown")
			parts.append("the three reference planes show and hide together")
		"origin_point", "origin_axis":
			parts.append("hidden" if bool(srow["hidden"]) else "shown")
			parts.append("the origin point and the three axes show and hide together")
		"root":
			parts.append("%d feature(s)" % build.features.size())
		"rollback_bar":
			parts.append("rolled back: the features below it are skipped" if build.is_rolled_back_any() else "nothing is rolled back; Roll back to here is on a feature's bar")
	return ", ".join(parts)


func _on_build_action(action_id: String, srow: Dictionary) -> void:
	var build = table.build
	match action_id:
		"edit":
			build.edit_selected()
		"fix":
			build.fix_selected()
		"lines":
			var picks = table.editor.sketch_picks
			var id := id_of(srow)
			if picks != null and is_instance_valid(picks) and picks.sketches.has(id):
				picks.set_included(id, not bool(picks.sketches[id]["included"])) # a finished sketch's lines are picked for a Loft / Sweep / Pattern; off leaves them out
				_rebuild_rows()
		"hide":
			_do_hide(srow)
		"rollback":
			build.toggle_rollback_selected()
		"roll_forward":
			build.roll_forward()
		"delete":
			build.delete_selected()
		"rename":
			table.rename_part()
		"sketches":
			build.toggle_category(Visibility.SKETCHES)
		"hide_all":
			var any_visible: bool = _build_ctx(srow).get("any_visible", true)
			build.set_all_visible(not any_visible)


func _do_hide(srow: Dictionary) -> void:
	## Hide or show what a row stands for, without selecting it: a feature, the feature a body came from, the three reference planes, or a folder's whole kind.
	var build = table.build
	var id := id_of(srow)
	match str(srow["kind"]):
		"feature", "body", "surface", "curve":
			build.toggle_hidden(BuildTree.base_id(id) if str(srow["kind"]) != "feature" else id)
		"default_plane":
			build.visibility.toggle(Visibility.REFERENCE_PLANES)
		"origin_point", "origin_axis":
			build.visibility.toggle(Visibility.ORIGIN_AXES) # (the drawer's "Origin, axes" tile: the point and the three axes are one switch)
		_:
			var kind := str(srow["kind"])
			if not kind.ends_with("_folder"):
				return
			if kind == "origin_folder":
				var show := _folder_eye(kind, build) != "all" # (all seven off when all are on, else all seven on)
				build.visibility.set_on(Visibility.REFERENCE_PLANES, show)
				build.visibility.set_on(Visibility.ORIGIN_AXES, show)
			else:
				build.toggle_category(_folder_category(kind))


func _place_in_front_of_camera() -> void:
	## Docked at the console's left instead of in front of the camera.
	transform = Transform3D(Basis(Vector3.UP, deg_to_rad(dock_yaw_degrees)), dock_position)


func _sync_fold_button() -> void:
	## Find works on both tabs (C8: spec 13's filter on the live part). The grouping switch is the World tree's: it is one saved setting both trees follow, and the docked header has no
	## room for it beside Find, + and the title.
	super._sync_fold_button()
	if _fold_button != null:
		_fold_button.visible = false


func _on_scope_action(action_id: String, row: Dictionary) -> void:
	match action_id:
		"table":
			_take_to_table(row.get("path", []))
		"bring":
			_bring(row.get("path", []))


func _on_feature_action(action_id: String, sel: Dictionary) -> void:
	## C9: Table on a feature row (VR's analogue of the flat app's Edit in context): the feature's part goes on the table and the feature is selected in the BUILD tab.
	if action_id != "table" or table == null:
		return
	var part_id := str(sel.get("part_id", ""))
	var feature_id := str(sel.get("id", ""))
	if table.seated != null and is_instance_valid(table.seated) and str(table.editor.part_id) == part_id:
		_pending_feature = {"part_id": part_id, "id": feature_id, "node": table.seated}
		_apply_pending_feature() # (C9-1: the part is on the table already, but its features may still be being read: wait for them, as for a part just seated)
		return
	var owner := _owner_row(str(sel.get("owner_key", "")))
	var node: Node3D = scope.table_node(_main, owner.get("path", [])) if not owner.is_empty() else null
	if node == null:
		_set_status("That part isn't in the arena (hidden, or a sub-assembly with no body of its own).")
		return
	var reason: String = table.seat_node(node)
	_set_status(reason)
	if table.seated == node:
		_pending_feature = {"part_id": part_id, "id": feature_id, "node": node}
		_apply_pending_feature() # (a part whose features are already read, e.g. one put back on the table)
	_rebuild_rows()


func _apply_pending_feature() -> void:
	## The seated part's features have been read (the editor resolved its Part, the build tree loaded it): select the feature Table was pressed on, once. A part lifted off
	## meanwhile, another one on the table, or a feature that is gone ends it.
	if _pending_feature.is_empty():
		return
	var pending := _pending_feature
	if table.seated == null or table.seated != pending["node"]:
		_pending_feature = {}
		return
	var build = table.build
	if build == null or str(build.loaded_part) != str(pending["part_id"]):
		return # (still reading)
	_pending_feature = {}
	if build.index_of(str(pending["id"])) < 0:
		table.set_status("That feature is no longer in the part.") # (the table's line: the BUILD tab's own status line says what the part holds)
		return
	_select_build_feature(str(pending["id"]))


func _select_build_feature(feature_id: String) -> void:
	if table.build == null or table.build.index_of(feature_id) < 0:
		table.set_status("That feature is not in the part on the table.")
		return
	_build_key = NO_KEY
	table.build.select(feature_id)
	show_tab("build")


func _take_to_table(path: Array) -> void:
	if table == null:
		return
	var node: Node3D = scope.table_node(_main, path)
	if node == null:
		_set_status("That part isn't in the arena (hidden, or a sub-assembly with no body of its own).")
		return
	var reason: String = table.seat_node(node)
	_set_status(reason)
	_rebuild_rows()


func _bring(path: Array) -> void:
	if table == null:
		return
	var node: Node3D = scope.table_node(_main, path)
	if node == null:
		_set_status("That part isn't in the arena (hidden, or a sub-assembly with no body of its own).")
		return
	_set_status(table.bring_part(node))
	_rebuild_bar()
