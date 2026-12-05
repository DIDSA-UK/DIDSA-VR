extends "res://scripts/tree/occurrence_tree_view.gd"
## A room's docked tree (Tree C7, docs/feature-tree-review-2026-11-11.md R6, section 4 of the assembly-tree scope): the one occurrence tree component
## (scripts/tree/occurrence_tree_view.gd) in the Room scope (occurrence_tree_scope.gd), beside the room's console in the room's colour. A child of the console, so it
## moves with it until the person carries it by its own handle: then it stays where it was put (H-5: `top_level`, still the console's child); the console's Tree button opens and puts it away, and closing the room takes it away.
##   * Rooted at the room's Part (room.part_id); its rows stand for the room's own parts (RoomRegistry.parts_in_room), never the world's hidden copy of them.
##   * Fix / Float, Rename and Delete write to the Part that owns the row (the room's Part for its top-level rows, as room_edit.gd and the room's mates do); Hide and
##     Isolate are view-only (owner, 11 Nov).
##   * The context strip above the rows: the room's name, one read-only line "in Rover > Mast" (where the room's Part is first placed in the world, "+1 more" when it is
##     placed more than once), and, when it is placed more than once, the console's own "Placed N times: editing it here changes all of them". The crumbs do not act
##     (owner, 25 Nov, answer 9).
##   * A pick in the room reveals its row, a press on a row selects the room's node; its open rows are remembered per room's Part (the scope's key).

var room: Node3D
var manager: Node
var _name_label: Label
var _in_label: Label
var _used_label: Label
var _context_gen := 0 ## bumped by every read of the room's placements: an older answer is dropped
var _context_read_gen := -1 ## the document generation (_uses_gen) the last read was made under: the placements are read fresh only when it has moved (C7-3)
var detached := false ## H-5: carried by its handle at least once, so it no longer follows the console (room.gd's move_box still carries it with the room)
var _docked := false ## the first open puts the tree at the console's left; a later one leaves it where the person carried it (C7-2)
@export var dock_position := Vector3(-0.34, 0.06, 0.02) ## in the console's frame: at its left, the top edges level
@export var dock_yaw_degrees: float = 18.0 ## turns the panel in towards the console


func setup_for_room(p_room: Node3D, p_manager: Node, main: Node, left: XRController3D, right: XRController3D, camera: XRCamera3D) -> void:
	room = p_room
	manager = p_manager
	scope = Scope.for_room(room)
	setup_tree(left, right, camera, main)
	panel_title = "Room tree"
	set_title("Room tree")
	if _title_label != null:
		_title_label.add_theme_color_override("font_color", room.colour)
	panel_size = Vector2(0.30, 0.40) # (as the table's: a taller docked tree sat in the keyboard's line of sight, C6)
	viewport_size = Vector2i(516, 688)
	_apply_panel_size(panel_size, true)
	_base_width = panel_size.x
	if handle != null and not handle.grabbed.is_connected(_on_handle_grabbed):
		handle.grabbed.connect(_on_handle_grabbed)
	if manager != null and manager.has_method("backend_url"):
		configure_backend(manager.backend_url(), manager.api_key())


func _on_handle_grabbed(_hand: XRController3D) -> void:
	## H-5 (device check, 3 Dec): once the person carries the tree, moving the console no longer moves it. It stays the console's child (nothing leaves the
	## scene tree, so its selection and armed actions are kept, and it is hidden with the console), but takes its pose in world space from here on.
	if detached or not is_visible_in_tree():
		return
	var at := global_transform
	top_level = true
	global_transform = at
	detached = true


func _build_content() -> Control:
	var box := super._build_content()
	var strip := PanelContainer.new() # the context strip: the room's name in its colour, where it sits, how often it is used
	var style := StyleBoxFlat.new()
	var colour: Color = room.colour if room != null else Color.WHITE
	style.bg_color = Color(colour.r, colour.g, colour.b, 0.12)
	style.border_color = colour
	style.border_width_left = 6
	style.content_margin_left = 14
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	strip.add_theme_stylebox_override("panel", style)
	var lines := VBoxContainer.new()
	lines.add_theme_constant_override("separation", 2)
	strip.add_child(lines)
	_name_label = Label.new()
	_name_label.text = room.label if room != null else ""
	_name_label.clip_text = true
	_name_label.add_theme_color_override("font_color", colour)
	lines.add_child(_name_label)
	_in_label = Label.new()
	_in_label.theme_type_variation = &"LabelDim"
	_in_label.clip_text = true
	_in_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	lines.add_child(_in_label)
	_used_label = Label.new()
	_used_label.theme_type_variation = &"LabelDim"
	_used_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_used_label.visible = false
	lines.add_child(_used_label)
	box.add_child(strip)
	box.move_child(strip, 0)
	return box


func _place_in_front_of_camera() -> void:
	## Docked at the console's left instead of in front of the camera: on the first open only (C7-2: a tree carried elsewhere with its handle stays there).
	if _docked:
		return
	_docked = true
	transform = Transform3D(Basis(Vector3.UP, deg_to_rad(dock_yaw_degrees)), dock_position)


func _sync_fold_button() -> void:
	## Find is here, the grouping switch is the World tree's (one saved setting; the docked header has no room for it beside Find and the title).
	super._sync_fold_button()
	if _fold_button != null:
		_fold_button.visible = false


func _on_opened() -> void:
	super._on_opened()
	refresh_context()


func _adopt_response(resp: Dictionary) -> void:
	super._adopt_response(resp)
	refresh_context() # (a tree answer: the room may have been edited, or the world around it)


func context_lines() -> Array:
	## What the strip says now, [name, "in ...", "Placed N times..." or ""] (tests read it).
	return [_name_label.text if _name_label != null else "", _in_label.text if _in_label != null else "", _used_label.text if _used_label != null and _used_label.visible else ""]


func refresh_context() -> void:
	## "in Rover > Mast" and the placements count, read from the backend (room_edit.gd: the same cached occurrence lists the console's count uses). A read made before
	## a newer one, or for a room that has gone, is dropped.
	_context_gen += 1
	var gen := _context_gen
	if _in_label == null:
		return
	var e = manager.edit_api() if manager != null and manager.has_method("edit_api") else null
	var root_id := str(_main.current_root_part_id()) if _main != null and _main.has_method("current_root_part_id") else "" # (the world's root: the room's own is the scope's)
	if e == null or root_id == "" or not is_instance_valid(room):
		_set_context("", -2)
		return
	if str(room.part_id) == root_id:
		_set_context("the whole assembly", -2)
		return
	var fresh := _uses_gen != _context_read_gen # (C7-3: the lists are read again only after the document changed (mark_stale, a tree answer), not on every open or status answer)
	_context_read_gen = _uses_gen
	var count: int = await e.instance_count(root_id, str(room.part_id), fresh)
	if gen != _context_gen or not is_instance_valid(self) or not is_instance_valid(room):
		return
	var chain: Array = await e.first_placement(root_id, str(room.part_id)) if count > 0 else []
	if gen != _context_gen or not is_instance_valid(self) or not is_instance_valid(room):
		return
	var where := ""
	if count == 0:
		where = "not placed in the assembly"
	elif count > 0 and not chain.is_empty():
		where = "in " + " > ".join(PackedStringArray(chain.map(func(n) -> String: return str(n)))) + ("" if count < 2 else "  +%d more" % (count - 1))
	_set_context(where, count)


func _set_context(where: String, count: int) -> void:
	_in_label.text = where
	_in_label.visible = where != ""
	_used_label.visible = count > 1
	_used_label.text = RoomConsole.uses_text(count) if count > 1 else ""
