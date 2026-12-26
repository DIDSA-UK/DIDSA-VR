extends "res://scripts/diegetic_panel.gd"
## C6: the one occurrence tree component (docs/feature-tree-review-2026-11-11.md R1). Everything an occurrence tree does lives here: the rows (GET
## /parts/{id}/assembly-tree, or one level at a time from an older backend), the pooled row build (B6), the bottom action bar, Find (B7), the remembered open
## rows (B7), the room context (B8), refresh in place (B4) and selection both ways (V-7). A window gives it a SCOPE (occurrence_tree_scope.gd): what its root
## is, which world nodes a row stands for, and which actions the bar adds. occurrence_tree_model.gd stays the pure rules.
##
##   scripts/assembly_tree_window.gd             the World window (the tablet's Assembly Tree)
##   scripts/design_table/table_tree_window.gd   the design table's tree: its PARTS tab is this component with the Table scope (its BUILD tab is its own)
##
## It is a panel base class rather than a control put inside one: each tree is a window of its own (floating, docked at the table, beside a room's console in
## C7), and the windows' members stay where the tests and main.gd reach them.
##
## Only LEAF placed Occurrences (the ones with their own rendered geometry) have a body of their own: a sub-assembly row selects all of its parts as a group,
## and the root row the whole assembly (main.select_tree_row).

const RoomConsole := preload("res://scripts/room/room_console.gd")
const WorldSketches := preload("res://scripts/world_sketches.gd")
const BackendSession := preload("res://scripts/backend_session.gd") ## the API key and this app's own X-Document-Session on every call
const Model := preload("res://scripts/tree/occurrence_tree_model.gd") ## rows, instance names, state icons, the bar's actions (pure, tests/occurrence_tree_model.gd)
const API_PREFIX := "/document"
const ROW_HEIGHT := 56.0
const REFRESH_DELAY_S := 0.4 ## live refresh: a burst of changes (a mate, then its solve) is one refresh
const Scope := preload("res://scripts/tree/occurrence_tree_scope.gd")
const Items := preload("res://scripts/tree/occurrence_tree_items.gd") ## D8: the level folders' items, the hover, the leader line and Frame (pure)
const OriginPick := preload("res://scripts/origin_pick.gd") ## O5b: an Origin row's item and owner, and what a pick of it is on the wire
const Cues := preload("res://scripts/tree/occurrence_tree_cues.gd") ## D8: the hover light, the leader line, Frame's comfort pulse (drawn in the world)
const Nav := preload("res://scripts/session/session_navigation.gd") ## (yaw_of: Frame turns you as Go to presenter does)
const LASER_TOOLS := ["mates_tool_active", "measure_tool_active", "hide_tool_active", "paint_active", "drive_tool_active"] ## a hand whose laser one of these owns: no hover linking
const HOVER_THROTTLE_MS := 100 ## D8: the laser's hover (on a row or on a part) is acted on at most this often

var scope: RefCounted = Scope.world() ## C6: what this tree is a tree of (occurrence_tree_scope.gd); a window sets it before setup_tree

var backend_url := ""
var api_key := ""
var _main: Node
var _root_part_id := ""
var _tree: Array = [] ## top-level rows: [{id, name, resolved_part_id, children: Array|null, expanded: bool}, ...]
var _stale := true
var _busy := false
var _mutation_seq := 0 ## bumped by every Fix / Float made here: a tree answer to a request sent before one describes the old document and is dropped (a fresh read follows)
var _refresh_token := 0 ## bumped by every _refresh_root(), so a slower earlier fetch can't overwrite a newer one (mark_stale() + _on_opened() can both fire)
var _part_names: Dictionary = {} ## resolved_part_id -> the Part's own name (GET /parts/{id}), so rows read "Assy Test Peg" instead of "Occurrence d3c102e0"

var _status_label: Label
var _rows_box: VBoxContainer
var _selected: Array = [] ## V-7: the path of the selected row (the occurrence ids from the root; [] = the root row) ...
var _has_selected := false ## ... valid only while this is true
const SET_COLOURS := [Color(0.35, 0.65, 1.0), Color(1.0, 0.55, 0.35), Color(0.45, 0.8, 0.5), Color(0.75, 0.5, 0.9), Color(0.95, 0.85, 0.3), Color(0.3, 0.8, 0.85)]
var _constraint: Dictionary = {} ## Part id -> {occurrence id: {status, dof}} from GET /parts/{id}/constraint-status
var _row_controls: Dictionary = {} ## path key -> the row's Control, for the rows now drawn (B6: only the visible ones exist)
var _bar: Control ## the bottom action bar (never scrolls away)
var _bar_buttons: HFlowContainer ## (wraps: the Table scope adds Table and Bring to the six)
var _bar_hint: Label
var _origin_mates := -1 ## see origin_mates_known()
var _origin_mates_asking := false ## O7: the question to the backend (does /health list `origin.mates`?) is out
var _origin_mates_retry_ms := 0 ## O7: an unanswered /health is asked again no sooner than this (Time.get_ticks_msec; a bar is rebuilt on every selection)
var _origin_mates_gen := 0 ## O7: bumped when another server is set, so an answer from the old one is dropped
var _bar_row: Dictionary = {} ## the row the bar describes (B8: its hint is composed in _set_bar_hint)
var _bar_uses := "" ## "Placed N times..." for a row whose room is open
var _bar_greyed := ""
var _uses_cache: Dictionary = {} ## {key (row, Part, assembly), count, fresh}: the last "Placed N times" count; `fresh` ends with the next tree answer
var _uses_gen := 0 ## bumped by every document change (mark_stale, a tree answer): a count read before it is dropped
var _uses_read_gen := 0 ## the generation the last count was asked under
var _uses_reading := "" ## the key of the count being read now ("" = none): the same count is not asked for twice at once
var _refresh_timer: SceneTreeTimer = null
var _levels_token := 0
var _rename_keyboard_row: Dictionary = {}
var _resp: Dictionary = {} ## A5: the last GET /parts/{id}/assembly-tree answer (the structure, then the same with ?status=true merged in); {} when the per-level fallback is in use
var _endpoint_missing := false ## the backend answered 404 to the tree call (an older backend): read one level at a time instead
var _open_groups: Dictionary = {} ## group row key -> true (a "Bolt M4 x4" row that is open)
var _grouping_local := true ## the "fold repeats" switch when there is no main (tests); with a main it lives in app_settings.gd
var _fold_button: Button
var _find_button: Button
var _query := "" ## B7 (spec section 11): the words typed into Find ("" = no filter); only the view is narrowed, the open rows are never changed by it
var _query_key := "" ## the document key the query was typed under (a different one clears it)
var _status_unavailable := false ## the ?status=true call failed: the constraint states are not coming (the hint says so, not "still loading")
var _unknown_tokens: Array = [] ## the filter's unknown ":tokens" of the last draw, for the hint
var _query_box: Control
var _query_label: Label
var _query_hint: Label
var _doc_serial := 0 ## bumped when another document replaces this one (document_replaced(), or a different file key at mark_stale()): a reveal still fetching a level stops
var _mark_key := "" ## the document key at the last mark_stale()
var _doc_key := "" ## B7 (spec section 12): the document key the tree shown belongs to; "" = none whose open rows can be stored (a file-less session, or a tree still loading)
var _load_key := "" ## the document key when the load now in flight was requested
var _restore_due := false ## the first tree answer after a new document restores its remembered open rows (once)
var _open_touched := false ## the person opened or closed rows since the document's load began: a restore never overwrites that
var _toolbar: Control

const INDENT_PX := 24.0
const ORIGIN_ITEM_ICONS := {"origin_point": "feat_origin_point", "origin_axis": "feat_origin_axis", "default_plane": "feat_plane"} ## tree contract 7: the Origin folder's rows
const DELETE_CONFIRM_MS := 4000 ## how long a first press on Delete waits for its second

var _delete_armed := "" ## the occurrence whose Delete has been pressed once
var _delete_armed_until_ms := 0
var _delete_used := 0 ## how many times the owner Part of a nested row is placed (read when Delete was armed): more than one warns that every placement changes
var _delete_mates := 0 ## how many Mates deleting it would take with it (read when it was armed)
var _features: Dictionary = {} ## C9: owning row key -> {part_id, rows: [{id, label, type}], gen, failed}: the features read from GET /parts/{id}/features (spec section 7), once per row per generation
var _features_gen := 0 ## bumped when what was read may be out of date (another document, a feature added or removed on the table): an open row reads its list again
var _part_edits: Dictionary = {} ## Part id -> how many times it was edited on the table since the document opened (C9-3): only the lists read for that Part are out of date
var _features_loading: Dictionary = {} ## owning row key -> "<key>|<Part>|<gen>|<edits>": the read in flight (the same one is not asked for twice)
var _feature_sel: Dictionary = {} ## the selected feature row: {key, owner_key, part_id, id, type, label}; {} = none (it and a selected occurrence row are never both set)
var feature_fetches := 0 ## how many feature lists were asked for (tests read it)
# D8 (spec 14, R7): the Mates and Patterns folders open, their items read from the level's listings
var _open_folders: Dictionary = {} ## level folder key (`<owner key>#mates` / `#patterns`) -> true: the open ones (open keys, spec 12)
var _items: Dictionary = {} ## "<Part id>|mates" / "|patterns" -> {gen, rows (the model's items), raw (the listing), failed}: one read per Part per tree answer, shared by every placement
var _items_gen := 0 ## bumped by every structure tree answer and another document: a listing read before it is read again when its folder is open, and an answer to an older one is dropped
var _items_loading: Dictionary = {} ## "<Part id>|<what>" -> the read in flight's tag
var item_fetches := 0 ## how many listings were asked for (tests read it)
var _item_sel: Dictionary = {} ## the selected mate or pattern row: {key, folder_key, owner_key, part_id, what, id, label}; {} = none (never set with an occurrence or feature row)
var _ufolder_sel: Dictionary = {} ## D9: the selected user folder (spec 15): {key, owner_key, part_id, id, name, count}; {} = none (never set with an occurrence, feature or item row)
var _move_pick: Dictionary = {} ## D9: the bar is choosing a folder for this occurrence ("Move to folder"): {path, id, owner}; {} = not choosing
var _folder_ids: Dictionary = {} ## D9: a folder's old id -> the id it has now (an undo that puts a deleted folder back makes a new one: the older steps still name the old id)
var _folder_busy := false ## a folder call is out: another waits (one edit at a time, as the room manager's)
var folder_calls := 0 ## how many folder calls were sent (tests read it)
var _item_delete_armed := "" ## the mate row key whose Delete was pressed once
var _item_delete_until_ms := 0
var _cues: Node3D ## D8: occurrence_tree_cues.gd, what this tree draws in the world
var _hover_key := "" ## the row the laser is on (its desc id), lit in the world
var _hover_mark := "" ## the row marked because the laser is on its part in the world (its desc id)
var _laser_was_on_panel := false ## the laser was on this panel last frame (leaving it ends a row hover)
var _aimed: Dictionary = {} ## hand -> the part its laser is on (D8: each hand's own; the right hand's wins, then the left's)
var _hover_want := {} ## the hover waiting for the throttle: {"row": desc id} or {"part": node}
var _hover_last_ms := -100000
var _hover_timer := false
var hover_applies := 0 ## how many hover changes were acted on (tests read it)


func setup_tree(left: XRController3D, right: XRController3D, camera: XRCamera3D, main: Node) -> void:
	_main = main
	if main != null and main.get("room_manager") != null:
		main.room_manager.rooms_changed.connect(_on_rooms_changed) # a row's Room button reads Close while its room is open
	if main != null and main.get("_mates_tool") != null:
		watch_mates(main._mates_tool)
	for hand_name in ["LeftController", "RightController"]:
		var hand = left if hand_name == "LeftController" else right
		if hand != null and hand.has_signal("selection_changed"):
			hand.selection_changed.connect(_on_world_selection)
		if hand != null and hand.has_signal("aim_hover_changed"):
			hand.aim_hover_changed.connect(_on_hand_aim.bind(hand)) # (D8: the laser on a part marks its row)
	panel_title = "Assembly Tree"
	panel_size = Vector2(0.28, 0.42)
	viewport_size = Vector2i(480, 740)
	open_distance = 0.55
	open_lateral_offset = -0.22
	super.setup(left, right, camera)
	if _uses_tree_endpoint():
		# Find (B7: the popup keyboard, spec section 11) and the grouping switch (spec section 4) live in the window header, between the title and the close button.
		_find_button = add_header_button("", _open_find, false) # (an icon: the title still fits beside it)
		_find_button.icon = UiIcons.texture("search", 40)
		_find_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_find_button.expand_icon = false
		_find_button.tooltip_text = "Find in the tree"
		_header.move_child(_find_button, _header.get_child_count() - 2)
		# The grouping switch is saved with the other user settings.
		_fold_button = add_header_button("Fold x4", func() -> void: _set_grouping(not _grouping()), false)
		_fold_button.toggle_mode = true
		_fold_button.set_pressed_no_signal(_grouping())
		_header.move_child(_fold_button, _header.get_child_count() - 2)


func configure_backend(url: String, key: String) -> void:
	backend_url = url
	api_key = key
	_endpoint_missing = false
	forget_backend_features()
	_sync_fold_button()


func forget_backend_features() -> void:
	## Another server may list other `api_features`: ask again (an answer still on its way from the old one is dropped).
	_origin_mates = -1
	_origin_mates_retry_ms = 0
	_origin_mates_asking = false
	_origin_mates_gen += 1


func mark_stale() -> void:
	## Called by main.gd whenever the loaded assembly changes (a new file
	## opened, a component added) - see that script's own _show_model().
	## Doesn't refetch immediately: only pays the network cost if/when the
	## tree is actually being looked at, per this window's own docstring
	## above on why it's a lazy client to GET .../occurrences rather than
	## an eager assembly-mesh JSON fetch.
	_stale = true
	_uses_cache = {}
	_uses_gen += 1
	var doc_key := _document_key()
	if doc_key != _mark_key:
		_mark_key = doc_key
		_doc_serial += 1 # (another file: whatever was going on for the old one ends)
	_refresh_token += 1 # (an answer still in flight describes the document that is going: it is dropped, open or not)
	_status_unavailable = false
	if _query != "" and _document_key() != _query_key:
		_query = "" # (a different file: the old words would hide it)
	_doc_key = ""
	_restore_due = true # (the first answer for this document restores what it had open)
	_open_touched = false
	_restored_any = false
	_tree = []
	_has_selected = false
	_selected = []
	_forget_features()
	_resp = {}
	_endpoint_missing = false # (a new document: ask the tree call again)
	_sync_fold_button()
	_open_groups.clear()
	_open_folders.clear()
	_constraint.clear()
	if is_open():
		_refresh_root()


func _root_moved() -> bool:
	## The scope's root is not the one the rows shown were read for: main.gd sets the root early in an import and returns before _show_model (which marks the trees
	## stale) when the import or its mesh fails, so a tree can be holding the last document's rows.
	return _main != null and not _stale and _root_part_id != "" and scope.root_part_id(_main) != _root_part_id


func _on_opened() -> void:
	if _root_moved():
		mark_stale() # (reads the new root now: the window is open)
	elif _stale:
		_refresh_root()
	elif _stale_levels:
		_refresh_levels()
	_rebuild_bar()


func _refresh_root() -> void:
	_refresh_token += 1
	var token := _refresh_token
	_load_key = _document_key()
	_status_unavailable = false
	_root_part_id = scope.root_part_id(_main)
	if _root_part_id == "":
		_set_status("No assembly loaded yet.")
		return
	_set_status("Loading...")
	if _uses_tree_endpoint():
		if await _load_endpoint(token):
			return
		if token != _refresh_token:
			return
	var result := await _list_occurrences(_root_part_id)
	if token != _refresh_token:
		return # a newer refresh started while this one was in flight
	if not result["ok"]:
		_set_status("Couldn't load the assembly tree: %s" % result["error"])
		return
	var occurrence_rows := _occurrences_to_rows(result["json"])
	# The root Part itself is the tree's top row (its placed Occurrences are its
	# children), so a part opened on its own, or an assembly's own root
	# content, is visible too — not only what was added onto it.
	var old_children: Array = (_tree[0]["children"] as Array) if not _tree.is_empty() and _tree[0].get("children") != null else []
	_tree = [{
		"id": "",
		"name": _part_names.get(_root_part_id, "Assembly"),
		"base_name": _part_names.get(_root_part_id, "Assembly"),
		"override": false,
		"named": true,
		"resolved_part_id": _root_part_id,
		"children": Model.merge_children(old_children, occurrence_rows), # (B4: a refresh keeps what was open)
		"expanded": true,
		"fixed": false, "backend_hidden": false, "suppressed": false, "missing": false,
		"path": [],
		"status": "",
	}]
	_stale = false
	_set_status("" if not occurrence_rows.is_empty() else "This assembly has no placed occurrences.")
	_rebuild_rows()
	await _apply_part_names(_tree)
	# mark_stale() empties _tree and starts a newer refresh while this one is awaiting: stop, the newer one fills it.
	if token != _refresh_token or _tree.is_empty():
		return
	await _load_status(_root_part_id)
	if token != _refresh_token or _tree.is_empty():
		return
	_apply_status(_tree[0]["children"], _root_part_id)
	_rebuild_rows()


func _apply_part_names(rows: Array) -> void:
	## Fills in real Part names (one cached GET /parts/{id} per distinct Part):
	## an Occurrence with no name_override would otherwise only ever read as
	## "Occurrence <uuid prefix>", which says nothing about which part it is.
	var token := _refresh_token
	var changed := false
	for row in rows:
		var part_id: String = row["resolved_part_id"]
		if part_id != "" and (not row.get("named", false) or row["id"] == ""):
			if not _part_names.has(part_id):
				var fetched := await _get_json("/parts/%s" % part_id)
				if token != _refresh_token:
					return
				if fetched["ok"] and fetched["json"] is Dictionary:
					_part_names[part_id] = str(fetched["json"].get("name", ""))
				else:
					_part_names[part_id] = ""
			var part_name: String = _part_names[part_id]
			if part_name != "":
				if row["id"] == "" or not bool(row.get("override", false)):
					row["base_name"] = part_name
					row["name"] = part_name
					row["placeholder"] = false
				row["named"] = true
				changed = true
		if row["children"] != null:
			await _apply_part_names(row["children"])
			if token != _refresh_token:
				return
	Model.apply_instance_names(rows) # ("Bolt <1>", "Bolt <2>": a Part placed twice under one parent)
	if changed:
		_rebuild_rows()


static func _occurrences_to_rows(occurrences: Array, parent_path: Array = []) -> Array:
	## Pure (no network): OccurrenceResponse-shaped dicts -> this window's own row shape (scripts/tree/occurrence_tree_model.gd). Kept under this name for
	## tests/assembly_tree_window.gd and the design table's tree, which subclasses this window.
	return Model.rows_from_occurrences(occurrences, parent_path)


static func _row_label(occ: Dictionary) -> String:
	var override_name = occ.get("name_override")
	if override_name != null and str(override_name) != "":
		return str(override_name)
	return "Component" # (the placeholder before a Part's name arrives is "Component N" with N the place among its siblings: occurrence_tree_model.gd)


var _expand_dropped := false ## the last _expand_row threw its answer away because the tree was read again meanwhile (a reveal asks once more)


func _expand_row(row: Dictionary) -> void:
	_expand_dropped = false
	if row["resolved_part_id"] == "" or _busy:
		return
	if row["children"] != null: # already fetched: just toggle
		row["expanded"] = not row["expanded"]
		_rebuild_rows()
		return
	_busy = true
	var serial := _doc_serial
	var token := _refresh_token
	var result := await _list_occurrences(row["resolved_part_id"])
	_busy = false
	if serial != _doc_serial:
		return # (another document replaced this one while the level was read: it is that document's rows now)
	if token != _refresh_token:
		_expand_dropped = true
		return # (the document was read again while this level was in flight, a mark_stale() or a refresh: the answer may predate it; children stay null and the next press asks again)
	var live := Model.find_row(_tree, row.get("path", [])) if not _tree.is_empty() else {}
	if live.is_empty() or str(live.get("resolved_part_id", "")) != str(row["resolved_part_id"]):
		return # (the row went while its level was read: a document switch, or a refresh that no longer has it)
	row = live # (a refresh that came meanwhile built the row again: the level belongs to the one shown)
	if not result["ok"]:
		_set_status("Couldn't load children: %s" % result["error"]) # (the row stays closed with its children not fetched: pressing it again asks again, and a reveal counts no change)
		return
	row["children"] = _occurrences_to_rows(result["json"], row.get("path", []))
	row["expanded"] = true
	_rebuild_rows()
	await _apply_part_names(row["children"])
	await _load_status(row["resolved_part_id"])
	_apply_status(row["children"], row["resolved_part_id"])
	_rebuild_rows()


func _load_status(part_id: String) -> void:
	## One GET /parts/{id}/constraint-status per level: the state icon's lock / open lock / warning. A failure leaves the rows on the `fixed` flag.
	if part_id == "":
		return
	var result := await _get_json("/parts/%s/constraint-status" % part_id)
	if result["ok"] and result["json"] is Dictionary:
		_constraint[part_id] = result["json"]


func _apply_status(rows: Array, part_id: String) -> void:
	var by_occ: Dictionary = _constraint.get(part_id, {})
	for row in rows:
		var entry = by_occ.get(str(row["id"]))
		row["status"] = str(entry.get("status", "")) if entry is Dictionary else ""
		row["dof"] = int(entry.get("dof", -1)) if entry is Dictionary else -1
		row["rigid_set"] = str(entry["rigid_set"]) if entry is Dictionary and entry.get("rigid_set") is String else "" # M5: an older backend omits it
	for row in rows:
		row["set_note"] = Model.set_note(rows, row)
		row["set_slot"] = Model.set_colour_index(rows, str(row["rigid_set"]))


func _on_row_selected(row: Dictionary) -> void:
	## Tree -> world: the row's part (or its whole sub-assembly, or the whole assembly for the root row) is selected in the world and pulses; pressing the
	## selected row again clears it. A row with nothing on screen says so.
	if _main == null:
		return
	_feature_sel = {} # (an occurrence row and a feature row are never both selected)
	_clear_item_selection()
	var path: Array = row.get("path", [])
	var result: Dictionary = scope.select_row(_main, path, str(row.get("name", "")))
	match str(result.get("kind", "none")):
		"none":
			_set_status("Nothing of %s is on screen (hidden, suppressed, or it has no body of its own)." % str(row.get("name", "that")))
			_selected = path
			_has_selected = true
		"cleared":
			_has_selected = false
			_selected = []
			_set_status("")
		"group":
			_selected = path
			_has_selected = true
			_set_status("Selected %s (%d parts)." % [str(row.get("name", "")), int(result.get("count", 0))])
		_:
			_selected = path
			_has_selected = true
			_set_status("")
	_rebuild_rows()
	if str(result.get("kind", "none")) == "group" or str(result.get("kind", "none")) == "part":
		_leader_to(scope.row_nodes(_main, path), "r:" + Model.path_key(path)) # (D8, R3: a part out of view or far gets a line from its row)


func _on_world_selection(node: Node3D, level: Dictionary) -> void:
	## World -> tree: the laser (or a tree press) selected something. Expands the rows above it, marks its row and scrolls it into view.
	if node == null or not scope.owns_node(node):
		if _has_selected: # (C7: a pick in another room, or in the world, is not a row of this tree: the pick moved off what was marked here)
			_has_selected = false
			_selected = []
			call_deferred("_rebuild_rows")
		return
	var path: Array = (level["prefix"] as Array) if level.has("prefix") else (node.get_meta("group_path", []) as Array)
	if path.is_empty() and not level.has("prefix"):
		var occ := str(node.get_meta("occurrence_id", ""))
		if occ == "":
			return # (a root's own body: no row of its own)
		path = [occ]
	if _has_selected and _selected == path:
		return # (the tree's own press: already shown)
	_selected = path
	_has_selected = true
	_feature_sel = {}
	_clear_item_selection()
	if _filtering():
		call_deferred("_rebuild_rows") # (a filter does not change the open rows: clearing it reveals the selection)
	elif is_open():
		_reveal(path)


func _reveal(path: Array, force: bool = false) -> void:
	## Expands every fetched-or-fetchable row above `path` (a level at a time), then redraws with the row marked and in view. A selection that needs nothing opened changes
	## nothing and stores nothing; `force` (the To selection button) counts as the person's choice even then.
	if _tree.is_empty():
		return
	var changed := force
	var serial := _doc_serial # (a document switch while a level is fetched ends this reveal: it must not touch the new document; a Refresh of the same one does not)
	if _endpoint_active():
		for key in Model.reveal_keys(_resp, path, _grouping()):
			if str(key).contains("#folder:") and not _open_folders.has(key):
				_open_folders[key] = true # (a user folder holding the part opens too, or the row stays unlisted)
				changed = true
			elif str(key).contains("#group:") and not _open_groups.has(key):
				_open_groups[key] = true # (the group a row sits in opens too; the ancestors open below. mark_stale() clears _open_groups, so a switch during the awaits drops these)
				changed = true
	for ancestor in Model.ancestors_paths(path):
		var row := Model.find_row(_tree, ancestor)
		if row.is_empty():
			break
		if row["children"] == null:
			await _expand_row(row)
			if serial != _doc_serial or _tree.is_empty():
				return
			row = Model.find_row(_tree, ancestor) # (a Refresh meanwhile built the rows again)
			if not row.is_empty() and row["children"] == null and _expand_dropped:
				await _expand_row(row) # (that Refresh made the answer stale and it was dropped: ask once more on the row now shown)
				if serial != _doc_serial or _tree.is_empty():
					return
				row = Model.find_row(_tree, ancestor)
			if row.is_empty():
				break
			if row["children"] != null: # (counted only when the expand really fetched: a busy window or a gone row opened nothing)
				changed = true
		elif not bool(row["expanded"]):
			row["expanded"] = true
			changed = true
	if changed:
		_open_touched = true
	_rebuild_rows()
	if changed:
		_store_open_keys()
	await get_tree().process_frame # (the list's height settles: the spacers stand in for the rows that are not drawn)
	_scroll_to_row(path)


func _scroll_to_row(path: Array) -> void:
	## Brings the row at `path` into view (the least scrolling that shows it, with a row of context) and draws it. Rows are a fixed height, so no control is needed to know where it is.
	if _rows_scroll == null:
		return
	if _build_mode():
		_deferred_scroll_path = path # (the list shows another tab's rows: the row is scrolled to when its tab is back)
		return
	var key := Model.path_key(path)
	var index := -1
	for i in _descs.size():
		var d: Dictionary = _descs[i]
		if str(d["kind"]) == "row" and Model.path_key((d["row"] as Dictionary).get("path", [])) == key:
			index = i
			break
	if index < 0:
		return
	var step := ROW_HEIGHT + ROW_SEPARATION
	var top := index * step
	var view := _view_height()
	var now := float(_rows_scroll.scroll_vertical)
	if top < now:
		_rows_scroll.scroll_vertical = int(maxf(0.0, top - step))
	elif top + ROW_HEIGHT > now + view:
		_rows_scroll.scroll_vertical = int(top + ROW_HEIGHT - view + step)
	_layout_pool()


func _set_status(text: String) -> void:
	if _status_label:
		_status_label.text = text


func _build_content() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status_label)

	_query_box = VBoxContainer.new() # B7: the words being searched for, under the title, with a clear button (shown only while there are some)
	_query_box.visible = false
	var query_line := HBoxContainer.new()
	query_line.add_theme_constant_override("separation", 6)
	_query_label = Label.new()
	_query_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_query_label.clip_text = true
	query_line.add_child(_query_label)
	var clear := Button.new()
	clear.text = "Clear"
	clear.pressed.connect(clear_query)
	query_line.add_child(clear)
	_query_box.add_child(query_line)
	_query_hint = Label.new()
	_query_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_query_hint.theme_type_variation = &"LabelDim"
	_query_box.add_child(_query_hint)
	box.add_child(_query_box)
	box.move_child(_query_box, 0)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 4)
	_toolbar = toolbar
	var refresh := Button.new()
	refresh.text = "Refresh"
	refresh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	refresh.pressed.connect(func() -> void:
		_stale = true
		_refresh_root()
	)
	toolbar.add_child(refresh)
	var collapse := Button.new()
	collapse.text = "Collapse"
	collapse.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	collapse.pressed.connect(collapse_all)
	toolbar.add_child(collapse)
	var to_selection := Button.new()
	to_selection.text = "To selection"
	to_selection.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	to_selection.pressed.connect(expand_to_selection)
	toolbar.add_child(to_selection)
	box.add_child(toolbar)

	var rows_scroll := ScrollContainer.new()
	rows_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(rows_scroll)
	_rows_scroll = rows_scroll
	scroll_target = rows_scroll # right thumbstick scrolls the rows while the laser is on the window
	_rows_box = VBoxContainer.new()
	_rows_box.add_theme_constant_override("separation", 4)
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows_scroll.add_child(_rows_box)
	_top_spacer = Control.new() # B6: stand in for the rows above and below the drawn ones, so the scroll bar is the whole list's (rows are a fixed height)
	_top_spacer.visible = false
	_rows_box.add_child(_top_spacer)
	_bottom_spacer = Control.new()
	_bottom_spacer.visible = false
	_rows_box.add_child(_bottom_spacer)
	_none_label = Label.new()
	_none_label.text = "Nothing to show."
	_none_label.visible = false
	_rows_box.add_child(_none_label)
	rows_scroll.get_v_scroll_bar().value_changed.connect(_on_scrolled)
	rows_scroll.resized.connect(_on_list_resized)

	_bar = VBoxContainer.new() # (every tree has the bar since C6: the PARTS tab's inline Table / Bring moved into it)
	_bar.add_theme_constant_override("separation", 4)
	_bar_hint = Label.new()
	_bar_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bar_hint.theme_type_variation = &"LabelDim"
	_bar.add_child(_bar_hint)
	_bar_buttons = HFlowContainer.new()
	_bar_buttons.add_theme_constant_override("h_separation", 4)
	_bar_buttons.add_theme_constant_override("v_separation", 4)
	_bar.add_child(_bar_buttons)
	box.add_child(_bar) # (a fixed bar at the bottom: it never scrolls away and the rows don't jump)

	return box


var _theme_rev := 0 ## bumped by every apply_theme: a row control bound under an older one is bound again when it is on screen


func apply_theme() -> void:
	## B8.1: a theme change redraws the rows in place too (the room rail's colour and the state tints are the theme's, set when a row is bound). C6 (10.8 VR
	## leftover 2): only the rows on screen are bound again now; the pool's margin rows are bound again when a scroll brings them on (_rebind_stale_on_screen).
	super.apply_theme()
	_theme_rev += 1
	_rebind_stale_on_screen()


func _on_screen_range() -> Vector2i:
	## The indices into _descs of the rows the list shows now (first, last inclusive), from the scroll position: rows are a fixed height.
	var step := ROW_HEIGHT + ROW_SEPARATION
	var scroll := float(_rows_scroll.scroll_vertical) if _rows_scroll != null else 0.0
	return Vector2i(int(floor(scroll / step)), int(ceil((scroll + _view_height()) / step)) - 1)


func _rebind_stale_on_screen() -> int:
	## Binds again every pooled row control that is on screen and was bound under an older theme. Returns how many.
	if _rows_box == null:
		return 0
	var shown := _on_screen_range()
	var n := 0
	for i in _pool.size():
		var index := _first + i
		if index < shown.x or index > shown.y or index >= _descs.size():
			continue
		var line: HBoxContainer = _pool[i]
		if int(line.get_meta("theme_rev", -1)) != _theme_rev:
			_bind_line(line, index)
			n += 1
	return n


func _rebuild_rows() -> void:
	## B6: lists what the open rows are (_descs, cheap: no controls), then draws only the rows on screen (_layout_pool).
	if _rows_box == null:
		return
	_descs.clear()
	if _build_mode():
		_add_build_rows()
	elif _endpoint_active():
		_add_spec_rows()
	else:
		_add_rows(_tree, 0, "")
		_mark_fallback_room_rows()
	_none_label.visible = _tree.is_empty() and not _build_mode()
	_sync_query_row()
	if _hover_mark != "" or _aimed_part() != null:
		_hover_mark = _part_mark(_aimed_part()) if _laser_free() and is_open() else "" # (D8: the rows changed under a resting laser: the band follows to the row listed now)
	_layout_pool(true)
	_rebuild_bar()


func row_count() -> int:
	## How many rows the open levels list (drawn or not).
	return _descs.size()


func pool_size() -> int:
	## How many row controls exist (the visible rows plus a margin, however long the list is).
	return _pool.size() + _spare.size()


func visible_lines() -> Array:
	## The row controls now showing, top to bottom.
	return _pool.duplicate()


func _add_rows(rows: Array, depth: int, parent_part_id: String) -> void:
	## The per-level fallback's rendering (an older backend without the tree call, and the design table's PARTS tab): a row opens when it has a Part.
	for row in rows:
		row["parent_part_id"] = parent_part_id # the Part that holds this occurrence: how a room finds the world's copy
		var is_expandable: bool = row["resolved_part_id"] != ""
		_add_row_line(row, depth, is_expandable)
		if is_expandable and row["expanded"] and row["children"] != null:
			_add_rows(row["children"], depth + 1, row["resolved_part_id"])


func _mark_fallback_room_rows() -> void:
	## B8.1: the per-level fallback has no tree answer, so the room context comes from the rows listed: a row that is a placement of an open room's Part, and every row
	## listed below it, is inside; a row with an inside row below it is the way to it; the rest is dimmed. C6 (10.8 VR leftover 1): below a CLOSED row (its children
	## fetched or not) the rows it has read and the world's own nodes say whether the room is there (_fallback_room_below); when neither can say, the row stays
	## dimmed and the bar says why (_row_detail).
	var room_parts := _room_part_ids()
	_room_index = {}
	if room_parts.is_empty():
		return # (none open, or a scope without room context: _room_part_ids)
	_room_index = scope.room_below_index(_main, _root_part_id, room_parts) # (once per rebuild: one walk over the world, not one per row)
	var everything := room_parts.has(_root_part_id) and _root_part_id != ""
	var inside_depth := -1
	for d in _descs:
		if str(d["kind"]) != "row":
			continue
		var depth := int(d["depth"])
		if inside_depth >= 0 and depth <= inside_depth:
			inside_depth = -1
		if inside_depth < 0 and room_parts.has(str((d["row"] as Dictionary).get("resolved_part_id", ""))):
			inside_depth = depth
			d["room_in"] = true
		else:
			d["room_in"] = everything or inside_depth >= 0
		d["room_way"] = false
	var seen: Dictionary = {} # (walking up the list: depth -> an inside row lies below the row now reached, within its own subtree)
	for i in range(_descs.size() - 1, -1, -1):
		var d: Dictionary = _descs[i]
		if str(d["kind"]) != "row":
			continue
		var depth := int(d["depth"])
		var lit: bool = bool(d["room_in"])
		var way: bool = not lit and bool(seen.get(depth, false))
		var row: Dictionary = d["row"]
		if not lit and not way and not _lists_below(row):
			way = _fallback_room_below(row, room_parts) == 1
		d["room_way"] = way
		d["room_dim"] = not lit and not way # (a row whose children are not fetched is dimmed too: the fallback cannot tell a leaf from an assembly until it is opened)
		for k in seen.keys():
			if int(k) >= depth:
				seen.erase(k) # (this row's own subtree is done)
		if lit or way:
			for k in range(depth):
				seen[k] = true


var _room_index: Dictionary = {} ## Scope.room_below_index for the rooms open at the last rebuild (the fallback only)


static func _lists_below(row: Dictionary) -> bool:
	## The fallback lists this row's children under it (it is open and they were read): what is below it is in the list.
	return bool(row.get("expanded", false)) and row.get("children") != null


func _fallback_room_below(row: Dictionary, room_parts: Array) -> int:
	## Whether a placement of an open room's Part lies below a row the list does not open: 1 yes, 0 no, -1 can't tell. The levels already read under it come first
	## (a closed row keeps what it read), then the world's own nodes (Scope.room_below_index, built once per rebuild: every leaf knows the Parts its path resolves to).
	var read := _read_room_below(row, room_parts)
	if read == 1:
		return 1
	if _room_index.get("parts", null) != room_parts:
		_room_index = scope.room_below_index(_main, _root_part_id, room_parts)
	var world: int = Scope.room_below_in(_room_index, row.get("path", []))
	return world if world != -1 else read


static func _read_room_below(row: Dictionary, room_parts: Array) -> int:
	## From the fetched rows only: 1 = a row below is a placement of a room's Part; 0 = every level below was read and none is; -1 = a level below was never read.
	var children = row.get("children")
	if children == null:
		return 0 if str(row.get("resolved_part_id", "")) == "" else -1 # (a missing file has nothing below it)
	var unread := false
	for child in children:
		if room_parts.has(str(child.get("resolved_part_id", ""))):
			return 1
		var below := _read_room_below(child, room_parts)
		if below == 1:
			return 1
		unread = unread or below == -1
	return -1 if unread else 0


func _room_unknown_below(row: Dictionary) -> bool:
	## The bar's "can't tell" (C6, 10.8 VR leftover 1): a fallback row outside the open rooms, not open, whose levels below were not read and that the world's nodes
	## cannot answer for either. The tree call's answer always knows (Model.room_way_keys).
	if _endpoint_active() or _tree.is_empty() or (row.get("path", []) as Array).is_empty() or _lists_below(row):
		return false
	var room_parts := _room_part_ids()
	if room_parts.is_empty():
		return false
	_room_index = {} # (asked fresh: the world may have been indexed since the last rebuild)
	for d in _descs:
		if str(d["kind"]) == "row" and (d["row"] as Dictionary).get("path", []) == row.get("path", []):
			return bool(d.get("room_dim", false)) and _fallback_room_below(row, room_parts) == -1
	return false


func _add_row_line(row: Dictionary, depth: int, is_expandable: bool, bubble = null, show_arrow: bool = true) -> void:
	_descs.append({"kind": "row", "row": row, "depth": depth, "expandable": is_expandable and show_arrow, "bubble": bubble})


# --- the row pool (B6): fixed-height rows, only the visible ones (plus a margin) exist as controls, reused as the list scrolls ------------------------------------

const ROW_SEPARATION := 4
const RAIL_WIDTH := 5.0
const POOL_MARGIN := 3 ## rows kept above and below the visible ones
const DEFAULT_VIEW_H := 900.0 ## the list's height before it has been laid out
const LINE_BASE := 6 ## spacer, arrow, name, bubble, folder label, eye: a line has nothing else (C6: the PARTS tab's inline Table / Bring moved into the bar; C8: the eye is the BUILD tab's)

var _descs: Array = [] ## what the open rows are, in order: {kind: "row" | "group" | "folder", ...}
var _pool: Array = [] ## the row controls in use, in display order; _pool[i] shows _descs[_first + i]
var _spare: Array = [] ## controls the list no longer needs (hidden, kept for when it grows again)
var _first := 0
var _top_spacer: Control
var _bottom_spacer: Control
var _deferred_scroll_path: Array = [] ## a row to scroll to once the assembly rows are listed again (C8)
var _rows_scroll: ScrollContainer ## the rows' own scroll box (scroll_target can point elsewhere: the design table's Build tab)
var _none_label: Label


func _make_line() -> HBoxContainer:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", ROW_SEPARATION)
	line.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	var indent := Control.new()
	var rail := ColorRect.new() # B8: the thin bar a row inside an open room wears at the line's left edge
	rail.color = tokens.accent
	rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rail.visible = false
	rail.anchor_bottom = 1.0
	rail.offset_right = RAIL_WIDTH
	indent.add_child(rail)
	line.set_meta("rail", rail)
	line.add_child(indent) # 0: the indent
	var arrow := Button.new()
	arrow.custom_minimum_size = Vector2(44, ROW_HEIGHT)
	arrow.button_down.connect(_note_press.bind(line))
	arrow.pressed.connect(_on_line_arrow.bind(line))
	line.add_child(arrow) # 1
	var name_button := Button.new()
	name_button.theme_type_variation = &"ButtonRail"
	name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_button.clip_text = true
	name_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS # (a name too long even alone ends in "...", not mid-letter)
	name_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_button.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	name_button.button_down.connect(_note_press.bind(line))
	name_button.pressed.connect(_on_line_name.bind(line))
	name_button.resized.connect(_on_line_resized.bind(line))
	name_button.mouse_entered.connect(_on_line_hover.bind(line, true)) # (D8: the laser on a row lights its parts; LaserSurface's push leaves no exit when the laser slides off the panel: _process)
	name_button.mouse_exited.connect(_on_line_hover.bind(line, false))
	var mark := ColorRect.new() # D8: the band a row wears while the laser is on its part in the world
	mark.name = "HoverMark"
	mark.color = Color(tokens.accent, 0.22)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mark.show_behind_parent = true
	mark.set_anchors_preset(Control.PRESET_FULL_RECT)
	mark.visible = false
	name_button.add_child(mark)
	line.set_meta("mark", mark)
	line.add_child(name_button) # 2
	var bubble := Label.new()
	bubble.custom_minimum_size = Vector2(40, 0)
	bubble.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bubble.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(bubble) # 3
	var folder := Label.new()
	folder.theme_type_variation = &"LabelDim"
	folder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	folder.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(folder) # 4
	var eye := Button.new() # 5: the BUILD tab's one-tap Hide / Show (C8); hidden on every other row
	eye.name = "Eye"
	eye.flat = true
	eye.custom_minimum_size = Vector2(52, ROW_HEIGHT)
	eye.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	eye.expand_icon = false
	eye.visible = false
	eye.button_down.connect(_note_press.bind(line))
	eye.pressed.connect(_on_line_eye.bind(line))
	line.add_child(eye)
	line.set_meta("bubble", bubble)
	line.set_meta("folder", folder)
	return line


func _view_height() -> float:
	var h := _rows_scroll.size.y if _rows_scroll != null else 0.0
	return h if h > 1.0 else DEFAULT_VIEW_H


func _layout_pool(force: bool = false) -> void:
	_layout_pool_rows(force)
	_rebind_stale_on_screen() # (C6: a row bound under an older theme that a scroll, a resize or a rebuild brings on screen is bound again)


func _layout_pool_rows(force: bool = false) -> void:
	## Draws the rows that are on screen: the pool is as long as the visible rows plus a margin, and each control is re-bound to the row now at its place.
	## A scroll of k rows re-binds k controls (the ones that left one end are moved to the other); `force` (a rebuild, a resize) re-binds them all.
	if _rows_box == null or _top_spacer == null:
		return
	var n := _descs.size()
	var step := ROW_HEIGHT + ROW_SEPARATION
	var need := mini(n, int(ceil(_view_height() / step)) + 1 + 2 * POOL_MARGIN)
	var scroll := _rows_scroll.scroll_vertical if _rows_scroll != null else 0
	var first := clampi(int(floor(scroll / step)) - POOL_MARGIN, 0, maxi(0, n - need))
	if need != _pool.size():
		force = true
	if not force and first == _first:
		return
	if force or absi(first - _first) >= need:
		while _pool.size() < need:
			var line: HBoxContainer
			if _spare.is_empty():
				line = _make_line()
				_rows_box.add_child(line)
			else:
				line = _spare.pop_back()
				line.visible = true
			_rows_box.move_child(line, _bottom_spacer.get_index())
			_pool.append(line)
		while _pool.size() > need:
			var gone: HBoxContainer = _pool.pop_back()
			_forget_line(gone)
			gone.set_meta("down_id", "") # (a press that went down on it is over: it holds no row)
			gone.visible = false
			_rows_box.move_child(gone, _rows_box.get_child_count() - 1)
			_spare.append(gone)
		for i in need:
			_bind_line(_pool[i], first + i)
	elif first > _first:
		for j in first - _first:
			var line: HBoxContainer = _pool.pop_front()
			_pool.append(line)
			_rows_box.move_child(line, _pool.size())
			_bind_line(line, first + need - (first - _first) + j)
	else:
		for j in _first - first:
			var line: HBoxContainer = _pool.pop_back()
			_pool.push_front(line)
			_rows_box.move_child(line, 1)
			_bind_line(line, _first - 1 - j)
	_first = first
	_top_spacer.visible = first > 0
	_top_spacer.custom_minimum_size.y = maxf(0.0, first * step - ROW_SEPARATION)
	var rest := n - first - need
	_bottom_spacer.visible = rest > 0
	_bottom_spacer.custom_minimum_size.y = maxf(0.0, rest * step - ROW_SEPARATION)


func _on_scrolled(_value: float) -> void:
	_layout_pool()


func _on_list_resized() -> void:
	_layout_pool()


func _forget_line(line: Control) -> void:
	var old := str(line.get_meta("key", ""))
	if old != "" and _row_controls.get(old) == line:
		_row_controls.erase(old)
	line.set_meta("key", "")
	line.set_meta("desc", {}) # (unbound)


func _bind_line(line: HBoxContainer, index: int) -> void:
	## Everything a row shows is set here, every time: a re-used control keeps nothing of the row it showed before (text, icon, tint, dimming, selection, bubble, hint).
	_forget_line(line)
	var d: Dictionary = _descs[index]
	line.set_meta("desc", d)
	line.set_meta("theme_rev", _theme_rev) # (C6: bound under the current theme; apply_theme re-binds only the rows on screen and the rest as they come on)
	var arrow: Button = line.get_child(1)
	var nb: Button = line.get_child(2)
	var folder: Label = line.get_meta("folder")
	var bubble_label: Label = line.get_meta("bubble")
	var is_folder := str(d["kind"]) == "folder"
	(line.get_child(5) as Button).visible = false # (the BUILD tab's binder shows it)
	line.move_child(folder if is_folder else bubble_label, 3) # (a folder's count and health come after its label, as other rows wear their bubble after the name)
	line.move_child(bubble_label if is_folder else folder, 4)
	nb.remove_theme_color_override("font_color")
	nb.modulate = Color.WHITE
	line.modulate = Color(1, 1, 1, 0.5) if bool(d.get("room_dim", false)) else Color.WHITE # (B8: outside the open room)
	var rail: ColorRect = line.get_meta("rail")
	var way := bool(d.get("room_way", false)) # (B8.1: the way to a room below this row: a fainter rail)
	rail.visible = bool(d.get("room_in", false)) or way # (inside it)
	rail.color = Color(tokens.accent, 0.4 if way else 1.0) # (the current theme's accent, set on every bind: a theme change reaches the controls already built)
	nb.icon = null
	nb.tooltip_text = ""
	var mark: ColorRect = line.get_meta("mark")
	mark.color = Color(tokens.accent, 0.22)
	mark.visible = _hover_mark != "" and _desc_id(d) == _hover_mark
	match str(d["kind"]):
		"build":
			_bind_build_line(line, d)
		"feature":
			var srow: Dictionary = d["srow"]
			(line.get_child(0) as Control).custom_minimum_size.x = int(srow["depth"]) * INDENT_PX
			_show_arrow(arrow, false, false)
			folder.visible = false
			nb.visible = true
			nb.toggle_mode = true
			nb.set_pressed_no_signal(str(_feature_sel.get("key", "")) == str(srow["key"]))
			nb.icon = UiIcons.texture(Model.BuildTree.glyph(str(d["info"]["type"])), 28)
			nb.text = str(srow["label"])
			if bool(d.get("dim", false)):
				nb.modulate = Color(1, 1, 1, 0.5)
			_bind_bubble(line, null)
		"folder":
			var srow: Dictionary = d["srow"]
			(line.get_child(0) as Control).custom_minimum_size.x = int(srow["depth"]) * INDENT_PX
			_show_arrow(arrow, true, bool(srow["open"]), bool(d.get("inert", false))) # (D8: a level folder opens to its items)
			folder.visible = false
			nb.visible = true
			nb.toggle_mode = false
			nb.set_pressed_no_signal(false)
			nb.text = "%s (%d)%s" % [str(srow["label"]), int(srow["count"]), _folder_note(srow)]
			if bool(d.get("dim", false)):
				nb.modulate = Color(1, 1, 1, 0.5)
			_bind_bubble(line, srow["bubble"])
		"item":
			var srow: Dictionary = d["srow"]
			(line.get_child(0) as Control).custom_minimum_size.x = int(srow["depth"]) * INDENT_PX
			_show_arrow(arrow, false, false)
			folder.visible = false
			nb.visible = true
			nb.toggle_mode = true
			nb.set_pressed_no_signal(str(_item_sel.get("key", "")) == str(srow["key"]))
			var hint := item_hint(str(srow["state"]))
			nb.text = str(srow["label"]) + (("  · " + hint) if hint != "" else "")
			_tint_state(nb, {"state": srow["state"]})
			if bool(srow["suppressed"]) or bool(d.get("dim", false)):
				nb.modulate = Color(1, 1, 1, 0.5)
			_bind_bubble(line, null)
		"origin":
			var srow: Dictionary = d["srow"]
			(line.get_child(0) as Control).custom_minimum_size.x = int(srow["depth"]) * INDENT_PX
			_show_arrow(arrow, true, bool(srow["open"]), bool(d.get("inert", false)))
			folder.visible = false
			nb.visible = true
			nb.toggle_mode = false
			nb.set_pressed_no_signal(false)
			nb.icon = UiIcons.texture("feat_plane", 28)
			nb.text = "%s (%d)" % [str(srow["label"]), int(srow["count"])]
			if bool(d.get("dim", false)):
				nb.modulate = Color(1, 1, 1, 0.5)
			_bind_bubble(line, null)
		"plane":
			var srow: Dictionary = d["srow"]
			(line.get_child(0) as Control).custom_minimum_size.x = int(srow["depth"]) * INDENT_PX
			_show_arrow(arrow, false, false)
			folder.visible = false
			nb.visible = true
			nb.toggle_mode = false # (read-only: pressing it selects nothing and offers nothing, except while the Mates tool or Measure is picking: O5b, D5)
			nb.set_pressed_no_signal(false)
			nb.icon = UiIcons.texture(ORIGIN_ITEM_ICONS.get(str(srow["kind"]), "feat_plane"), 28)
			nb.text = str(srow["label"])
			if bool(d.get("dim", false)):
				nb.modulate = Color(1, 1, 1, 0.5)
			_bind_bubble(line, null)
		"ufolder":
			var srow: Dictionary = d["srow"]
			(line.get_child(0) as Control).custom_minimum_size.x = int(srow["depth"]) * INDENT_PX
			_show_arrow(arrow, bool(srow["expandable"]), bool(srow["open"]), bool(d.get("inert", false)))
			folder.visible = false
			nb.visible = true
			nb.toggle_mode = true
			nb.set_pressed_no_signal(str(_ufolder_sel.get("key", "")) == str(srow["key"]))
			nb.icon = UiIcons.texture("files", 28)
			nb.text = "%s (%d)" % [str(srow["label"]), int(srow["count"])]
			var uhint := Model.state_hint_short(str(srow["state"]))
			if uhint != "":
				nb.text += "  · %s" % uhint
			_tint_state(nb, {"state": srow["state"]})
			if bool(srow["suppressed"]) or bool(srow["hidden"]) or bool(d.get("dim", false)):
				nb.modulate = Color(1, 1, 1, 0.5)
			_bind_bubble(line, srow["bubble"])
		"group":
			var srow: Dictionary = d["srow"]
			(line.get_child(0) as Control).custom_minimum_size.x = int(srow["depth"]) * INDENT_PX
			_show_arrow(arrow, true, bool(srow["open"]), bool(d.get("inert", false)))
			folder.visible = false
			nb.visible = true
			nb.toggle_mode = false
			nb.set_pressed_no_signal(false)
			var icon_name := Model.state_icon_for(str(srow["state"]))
			if icon_name != "":
				nb.icon = UiIcons.texture(icon_name, 28)
			nb.text = str(srow["label"])
			var hint := Model.state_hint_short(str(srow["state"]))
			if hint != "":
				nb.text += "  · %s" % hint
			_tint_state(nb, {"state": srow["state"]})
			if bool(srow["suppressed"]) or bool(srow["hidden"]) or bool(d.get("dim", false)):
				nb.modulate = Color(1, 1, 1, 0.5)
			_bind_bubble(line, srow["bubble"])
		_:
			var row: Dictionary = d["row"]
			var path: Array = row.get("path", [])
			(line.get_child(0) as Control).custom_minimum_size.x = int(d["depth"]) * INDENT_PX
			_show_arrow(arrow, bool(d["expandable"]), bool(d.get("open", row["expanded"])), bool(d.get("inert", false)))
			folder.visible = false
			nb.visible = true
			nb.toggle_mode = true
			nb.set_pressed_no_signal(_has_selected and _selected == path)
			var icon_name := Model.state_icon(row)
			if icon_name != "":
				nb.icon = UiIcons.texture(icon_name, 28)
			nb.text = str(row["name"]) # (the extras are added by _fit_row_text, now if the button has been laid out, and again when it is resized)
			_tint_state(nb, row)
			if int(row.get("set_slot", -1)) >= 0 and Model.state_level(str(row.get("state", ""))) == "":
				nb.add_theme_color_override("font_color", SET_COLOURS[int(row["set_slot"]) % SET_COLOURS.size()]) # M5: one colour per rigid set (the bracket in the flat app)
			if bool(row.get("suppressed", false)) or _row_view_hidden(row) or bool(d.get("dim", false)):
				nb.modulate = Color(1, 1, 1, 0.5) # dimmed: suppressed, or hidden in the view (view-only, never saved); under a filter, a row listed only because a match is below it
			_bind_bubble(line, d["bubble"])
			var key := Model.path_key(path)
			line.set_meta("key", key)
			_row_controls[key] = line
			_fit_row_text(nb, row)
	var hovered := str(line.get_meta("hover_id", ""))
	if hovered != "" and hovered != _desc_id(d):
		line.set_meta("hover_id", _desc_id(d)) # (re-bound under the laser: the row now under it is the hovered one)
		hover_row(_desc_id(d))


func _show_arrow(arrow: Button, expandable: bool, open: bool, inert: bool = false) -> void:
	## A row that cannot open keeps the arrow's width, invisible and inert (the names stay in line). While a filter is on every chevron is inert: shown dim, as the filter has them.
	arrow.visible = true
	arrow.text = ("v" if open else ">") if expandable else "" # (a text expander: the state icon is on the name)
	arrow.modulate = (Color(1, 1, 1, 0.4) if inert else Color.WHITE) if expandable else Color(1, 1, 1, 0)
	arrow.mouse_filter = Control.MOUSE_FILTER_STOP if expandable and not inert else Control.MOUSE_FILTER_IGNORE
	arrow.focus_mode = Control.FOCUS_ALL if expandable and not inert else Control.FOCUS_NONE


func _bind_bubble(line: HBoxContainer, bubble) -> void:
	## The one problem count a row wears (spec section 6): red for errors, amber for "near", dim for unsaved.
	var label: Label = line.get_meta("bubble")
	label.remove_theme_color_override("font_color")
	label.theme_type_variation = &""
	if not (bubble is Dictionary):
		label.visible = false
		return
	label.visible = true
	label.text = str(int(bubble["count"]))
	match str(bubble["level"]):
		"error":
			label.add_theme_color_override("font_color", tokens.danger)
		"warning":
			label.add_theme_color_override("font_color", tokens.warn)
		_:
			label.theme_type_variation = &"LabelDim"


static func _desc_id(d: Dictionary) -> String:
	## Which row a control shows, whatever it was re-bound since: an occurrence row's path, a group's or folder's key.
	if d.is_empty():
		return ""
	match str(d["kind"]):
		"row":
			return "r:" + Model.path_key((d["row"] as Dictionary).get("path", []))
		"group":
			return "g:" + str(d["srow"]["key"])
		"build":
			return "b:" + str(d["srow"]["key"])
		"feature":
			return "x:" + str(d["srow"]["key"])
		"item":
			return "i:" + str(d["srow"]["key"])
		"ufolder":
			return "u:" + str(d["srow"]["key"])
		"origin":
			return "o:" + str(d["srow"]["key"])
		"plane":
			return "p:" + str(d["srow"]["key"])
	return "f:" + str(d["srow"]["key"])


func _note_press(line: HBoxContainer) -> void:
	## A press is acted on when it is released; remember which row the control showed when it went down.
	line.set_meta("down_id", _desc_id(line.get_meta("desc", {})))


func _press_is_stale(line: HBoxContainer) -> bool:
	## True when the control shows another row than the one the press went down on (a scroll or a refresh moved the rows under the laser): the release must not act on the
	## new row, and a toggle button Godot has already flipped goes back to its row's real state. A re-bind to the same row (a status answer, a rename, a part name) is not
	## stale. The record ends here, on release; a press with no record (keyboard, programmatic) is taken as it is.
	var down := str(line.get_meta("down_id", ""))
	line.set_meta("down_id", "")
	var d: Dictionary = line.get_meta("desc", {})
	if down == "" or down == _desc_id(d):
		return false
	var nb: Button = line.get_child(2)
	if nb.toggle_mode:
		nb.set_pressed_no_signal(not d.is_empty() and ((str(d["kind"]) == "row" and _has_selected and _selected == (d["row"] as Dictionary).get("path", [])) or (str(d["kind"]) == "build" and _build_row_selected(d["srow"])) or (str(d["kind"]) == "feature" and str(_feature_sel.get("key", "")) == str(d["srow"]["key"])) or (str(d["kind"]) == "item" and str(_item_sel.get("key", "")) == str(d["srow"]["key"])) or (str(d["kind"]) == "ufolder" and str(_ufolder_sel.get("key", "")) == str(d["srow"]["key"]))))
	return true


func _on_line_arrow(line: HBoxContainer) -> void:
	var d: Dictionary = line.get_meta("desc", {})
	if d.is_empty() or _press_is_stale(line) or _filtering():
		return # (the chevrons are inert while a filter is on, spec section 11)
	if str(d["kind"]) == "build":
		_on_build_arrow(d["srow"])
		return
	_open_touched = true
	if str(d["kind"]) == "row":
		var row_key := Model.path_key((d["row"] as Dictionary).get("path", []))
		var failed: Dictionary = _features.get(row_key, {})
		if bool(failed.get("failed", false)):
			_features.erase(row_key) # (a list that could not be read is asked for again when the row is pressed)
			if bool((d["row"] as Dictionary).get("expanded", false)):
				_rebuild_rows() # (C9-2: an open row whose read failed asks again and stays open: the press must not also close it)
				return
		await _expand_row(d["row"])
	elif str(d["kind"]) == "group":
		_toggle_group(str(d["srow"]["key"]))
	elif str(d["kind"]) == "folder":
		_toggle_folder(str(d["srow"]["key"]))
	elif str(d["kind"]) == "ufolder":
		_toggle_ufolder(str(d["srow"]["key"]))
	elif str(d["kind"]) == "origin":
		_toggle_ufolder(str(d["srow"]["key"])) # (E4: the Origin folder's key is an open key, kept with the folders')
	_store_open_keys()


func _on_line_name(line: HBoxContainer) -> void:
	var d: Dictionary = line.get_meta("desc", {})
	if d.is_empty() or _press_is_stale(line):
		return
	if str(d["kind"]) == "build":
		_on_build_name(d["srow"])
		return
	if str(d["kind"]) == "row":
		_on_row_selected(d["row"])
	elif str(d["kind"]) == "feature":
		_on_feature_pressed(d)
	elif str(d["kind"]) == "item":
		_on_item_pressed(d)
	elif str(d["kind"]) == "ufolder":
		_on_ufolder_pressed(d)
	elif str(d["kind"]) == "group" and not _filtering():
		_open_touched = true
		_toggle_group(str(d["srow"]["key"])) # (a group's name opens it too: it is not a selection)
		_store_open_keys()
	elif str(d["kind"]) == "folder" and not _filtering():
		_open_touched = true
		_toggle_folder(str(d["srow"]["key"])) # (D8: as a group's: a folder's name opens it)
		_store_open_keys()
	elif str(d["kind"]) == "origin" and not _filtering():
		_open_touched = true
		_toggle_ufolder(str(d["srow"]["key"])) # (E4: the Origin's name opens it, as a folder's)
		_store_open_keys()
	elif str(d["kind"]) == "plane":
		_on_origin_item_pressed(d)


func origin_pick_tool() -> Object:
	## O5b, owner decision D5: the tool an Origin row is picked for, or null. The rows of any part's Origin are read-only EXCEPT while the Mates tool (a mate's side) or Measure is
	## picking; a feature picker (the design table's) keeps them locked, as a feature can only reference its own part's.
	if _main == null or not is_instance_valid(_main):
		return null
	var mates = _main.get("_mates_tool")
	if mates != null and bool(mates.get("active")):
		return mates
	var measure = _main.get("_measure_tool")
	if measure != null and bool(measure.get("active")) and not bool(measure.get("local_only")):
		return measure
	return null


func _on_origin_item_pressed(d: Dictionary) -> void:
	## A press on an Origin row (the point, an axis or a plane of the assembly's own Origin or a component's): with the Mates tool or Measure picking it is the next pick, with
	## the row's own occurrence id; with neither the row stays read-only and says what would make it pickable.
	var key := str(d["srow"]["key"])
	var item := OriginPick.item_of_key(key)
	if item == "":
		return
	var tool := origin_pick_tool()
	if tool == null:
		_set_status("An Origin is read-only here. Turn on the Mates tool or Measure to pick it.")
		return
	var occ := OriginPick.owner_of_key(key)
	var label := "Assembly origin"
	if occ != "" and not _tree.is_empty():
		var found := Model.find_row(_tree[0]["children"] as Array, occ.split("/") as Array)
		label = str(found.get("name", occ)) if not found.is_empty() else occ
	if tool.has_method("pick_origin_item") and tool == _main.get("_mates_tool"):
		if tool.pick_origin_item(_root_part_id, occ, item, label):
			_set_status("")
		else:
			_set_status(str(tool.status_text()))
	else:
		if await tool.pick_origin_item(_root_part_id, occ, item, label):
			_set_status("")
		else:
			_set_status(str(tool.status_text()))


func _on_line_eye(line: HBoxContainer) -> void:
	var d: Dictionary = line.get_meta("desc", {})
	if d.is_empty() or _press_is_stale(line) or str(d["kind"]) != "build":
		return
	_on_build_eye(d["srow"])


# --- features under a part row (C9, spec section 7): read-only names, read when the row first opens ---------------------------------------------------------------

func _forget_features() -> void:
	## Another document (or none): nothing read for the old one is kept, and a read still out for it is dropped when it answers.
	_features.clear()
	_features_loading.clear()
	_part_edits.clear()
	_feature_sel = {}
	_features_gen += 1
	_forget_items()


func _forget_items() -> void:
	## D8: another document (or none): no listing read for the old one is kept, and a read still out for it is dropped when it answers.
	_items.clear()
	_items_loading.clear()
	_items_gen += 1
	_clear_item_selection()


func _edit_gen(part_id: String) -> int:
	return int(_part_edits.get(part_id, 0))


func note_part_edited(part_id: String = "") -> void:
	## Features were added, changed or taken away (on the design table): the lists read for THAT Part are out of date (C9-3: not every open row's). The open rows of it read their
	## lists again; the ones shown stay until then. No Part named: every list is out of date.
	if part_id == "":
		_features_gen += 1
	else:
		_part_edits[part_id] = _edit_gen(part_id) + 1
		var affected := _features.values().any(func(e): return str(e.get("part_id", "")) == part_id) or _features_loading.values().any(func(tag): return str(tag).split("|")[1] == part_id)
		if not affected:
			return # (nothing read or being read for it: the next open row reads it fresh)
	if not _tree.is_empty():
		_rebuild_rows()


func _owner_row(key: String) -> Dictionary:
	if _tree.is_empty():
		return {}
	if key == "":
		return _tree[0]
	return Model.index_rows(_tree[0]["children"] as Array).get(key, {})


func _feature_inputs(index: Dictionary) -> Dictionary:
	## Section 7's per-row feature lists, for the rows that still stand for the Part the list was read for.
	var out := {}
	for key in _features:
		var row: Dictionary = _tree[0] if key == "" else index.get(key, {})
		if row.is_empty() or str(row.get("resolved_part_id", "")) != str(_features[key]["part_id"]):
			continue
		out[key] = _features[key]["rows"]
	return out


func _request_features(spec_rows: Array, index: Dictionary) -> void:
	## Asks for the feature list of every open row that has features and none read in this generation (and not already being read): the first open of a row reads once.
	for srow in spec_rows:
		var key := str(srow["key"])
		var kind := str(srow["kind"])
		var row: Dictionary
		if kind == "root":
			if int(_resp.get("feature_count", 0)) <= 0:
				continue
			row = _tree[0]
		elif (kind == "part" or kind == "assembly") and bool(srow["open"]):
			row = index.get(key, {})
			if row.is_empty() or int(row.get("feature_count", 0)) <= 0:
				continue
		else:
			continue
		var part_id := str(row.get("resolved_part_id", ""))
		if part_id == "":
			continue
		var entry: Dictionary = _features.get(key, {})
		if not entry.is_empty() and str(entry["part_id"]) == part_id and int(entry["gen"]) == _features_gen and int(entry.get("edits", 0)) == _edit_gen(part_id):
			continue
		var tag := "%s|%s|%d|%d" % [key, part_id, _features_gen, _edit_gen(part_id)]
		if str(_features_loading.get(key, "")) == tag:
			continue
		_features_loading[key] = tag
		_fetch_features.call_deferred(key, part_id, tag)


func _fetch_features(key: String, part_id: String, tag: String) -> void:
	var serial := _doc_serial
	var gen := _features_gen
	var edits := _edit_gen(part_id)
	feature_fetches += 1
	var result := await _get_json("/parts/%s/features" % part_id)
	if not is_instance_valid(self):
		return
	if serial != _doc_serial or gen != _features_gen or edits != _edit_gen(part_id):
		return # (another document replaced this one, or the list is out of date again: a stale answer is dropped; the open row asks again under the new generation)
	if str(_features_loading.get(key, "")) == tag:
		_features_loading.erase(key)
	var row := _owner_row(key)
	if row.is_empty() or str(row.get("resolved_part_id", "")) != part_id:
		return # (the row went while its list was read)
	if result["ok"] and result["json"] is Array:
		_features[key] = {"part_id": part_id, "rows": Model.feature_rows(result["json"]), "gen": gen, "edits": edits, "failed": false}
	else:
		_features[key] = {"part_id": part_id, "rows": [], "gen": gen, "edits": edits, "failed": true}
		_set_status("Couldn't load the features of %s: %s" % [str(row.get("name", "that part")), _reason(result)])
	_rebuild_rows()


func _on_feature_pressed(d: Dictionary) -> void:
	## A press on a feature row marks it (read-only: nothing else happens); pressing it again clears it. The bar says what it can do.
	var info: Dictionary = d["info"]
	var key := str(d["srow"]["key"])
	if str(_feature_sel.get("key", "")) == key:
		_feature_sel = {}
	else:
		_clear_item_selection()
		_feature_sel = {"key": key, "owner_key": info["owner_key"], "part_id": info["part_id"], "id": info["id"], "type": info["type"], "label": str(d["srow"]["label"])}
		_has_selected = false
		_selected = []
	_set_status("")
	_rebuild_rows()


# --- the level folders' items (D8, spec 14): read from the level's listing when its folder first opens -------------------------------------------------------------

static func item_hint(state: String) -> String:
	## The short word an item row wears after its name (spec 14's item states; the tint says the level).
	return {"lost": "lost reference", "held": "held: check it", "broken": "broken", "near": "near", "suppressed": "suppressed"}.get(state, "")


func _folder_note(srow: Dictionary) -> String:
	## An open level folder whose listing is not read yet says so (spec 14: "a client may show progress on the folder"); one that could not be read says that.
	if not bool(srow["open"]) or _tree.is_empty():
		return ""
	var fkey := str(srow["key"])
	var part := _owner_part(Items.folder_owner(fkey), Model.index_rows(_tree[0]["children"] as Array))
	var entry: Dictionary = _items.get("%s|%s" % [part, Items.folder_what(fkey)], {})
	if bool(entry.get("failed", false)):
		return "  · couldn't read: press to retry"
	return "  · reading..." if entry.is_empty() else ""


func _owner_part(owner_key: String, index: Dictionary) -> String:
	## The Part whose listing a level folder shows: the root's own, or the owning row's resolved Part ("" when the row is not in the tree).
	if owner_key == "":
		return _root_part_id
	var row: Dictionary = index.get(owner_key, {})
	return str(row.get("resolved_part_id", "")) if not row.is_empty() else ""


func _item_inputs(index: Dictionary, everywhere: bool) -> Dictionary:
	## Spec 14's items per folder key, from the listings read: for the open folders, or (`everywhere`, the filter) for every folder of every level whose Part was read,
	## so ":mates" and a mate's name find what has been read (only fetched items can match).
	var out := {}
	var keys: Array = []
	if everywhere:
		for owner_key in [""] + index.keys():
			for what in [Items.MATES, Items.PATTERNS]:
				keys.append(Items.folder_key(str(owner_key), what))
	else:
		keys = _open_folders.keys().filter(func(k) -> bool: return Items.folder_what(str(k)) != "") # (a user folder's key is not a level folder's)
	for fkey in keys:
		var part := _owner_part(Items.folder_owner(str(fkey)), index)
		var entry: Dictionary = _items.get("%s|%s" % [part, Items.folder_what(str(fkey))], {})
		if part != "" and not entry.is_empty():
			out[fkey] = entry["rows"]
	return out


func _items_read(part_id: String, what: String) -> bool:
	## Has this Part's listing been read under the current tree answer?
	var entry: Dictionary = _items.get("%s|%s" % [part_id, what], {})
	return not entry.is_empty() and int(entry["gen"]) == _items_gen


func _request_items(spec_rows: Array, index: Dictionary) -> void:
	## Asks for the listing of every open level folder whose Part has none read under this tree answer (and none being read): once per Part, whichever placement opened it.
	for srow in spec_rows:
		var kind := str(srow["kind"])
		if (kind != "mates_folder" and kind != "patterns_folder") or not bool(srow["open"]):
			continue
		var fkey := str(srow["key"])
		var what := Items.folder_what(fkey)
		var part := _owner_part(Items.folder_owner(fkey), index)
		if part == "" or _items_read(part, what):
			continue
		var lk := "%s|%s" % [part, what]
		var entry: Dictionary = _items.get(lk, {})
		if bool(entry.get("failed", false)) and int(entry["gen"]) == _items_gen:
			continue # (a read that failed is asked again when the folder is pressed, not on every redraw)
		var tag := "%s|%d" % [lk, _items_gen]
		if str(_items_loading.get(lk, "")) == tag:
			continue
		_items_loading[lk] = tag
		_fetch_items.call_deferred(part, what, tag)


func _fetch_items(part_id: String, what: String, tag: String) -> void:
	var serial := _doc_serial
	var gen := _items_gen
	var lk := "%s|%s" % [part_id, what]
	item_fetches += 1
	var result := await _get_json(("/parts/%s/mates" if what == Items.MATES else "/parts/%s/component-patterns") % part_id)
	if not is_instance_valid(self):
		return
	if str(_items_loading.get(lk, "")) == tag:
		_items_loading.erase(lk)
	if serial != _doc_serial or gen != _items_gen:
		return # (another document, or a newer tree answer: this listing may be out of date. Dropped; the open folder asks again under the new answer)
	if result["ok"] and result["json"] is Array:
		var raw: Array = result["json"]
		_items[lk] = {"gen": gen, "rows": Items.mate_items(raw) if what == Items.MATES else Items.pattern_items(raw), "raw": raw, "failed": false}
	else:
		var old: Dictionary = _items.get(lk, {})
		_items[lk] = {"gen": gen, "rows": old.get("rows", []), "raw": old.get("raw", []), "failed": true} # (what was shown stays; the folder says it could not be read)
		_set_status("Couldn't read the %s of %s: %s" % [what, _part_names.get(part_id, "that level"), _reason(result)])
	_rebuild_rows()


func _toggle_folder(key: String) -> void:
	var index := Model.index_rows(_tree[0]["children"] as Array) if not _tree.is_empty() else {}
	var lk := "%s|%s" % [_owner_part(Items.folder_owner(key), index), Items.folder_what(key)]
	if bool((_items.get(lk, {}) as Dictionary).get("failed", false)):
		_items.erase(lk) # (a listing that could not be read is asked for again when its folder is pressed)
		if _open_folders.has(key):
			_rebuild_rows()
			return
	if _open_folders.has(key):
		_open_folders.erase(key)
	else:
		_open_folders[key] = true
	_rebuild_rows()


func _item_raw(sel: Dictionary) -> Dictionary:
	## The listing entry an item row stands for ({} when it is not in the listing read).
	for m in (_items.get("%s|%s" % [sel["part_id"], sel["what"]], {}) as Dictionary).get("raw", []):
		if m is Dictionary and str(m.get("id", "")) == str(sel["id"]):
			return m
	return {}


func _item_nodes(sel: Dictionary) -> Array:
	## What an item row stands for in the world: a mate's parts under the placement whose row it is under; a pattern's copies there.
	var raw := _item_raw(sel)
	if raw.is_empty() or _main == null:
		return []
	var nodes: Array = scope.row_nodes(_main, [])
	var room_id: int = scope.room.get_instance_id() if scope.kind == Scope.ROOM and is_instance_valid(scope.room) else 0
	var placement := Items.owner_path(str(sel["owner_key"]))
	if str(sel["what"]) == Items.MATES:
		return Items.mate_parts(raw, nodes, _root_part_id, placement, room_id)
	return Items.pattern_copies(nodes, _root_part_id, placement, str(sel["id"]), room_id)


func _clear_item_selection() -> void:
	_ufolder_sel = {} # (D9: every place that ends a selection ends a folder's too; so does a pending Move to folder)
	_move_pick = {}
	if _item_sel.is_empty():
		return
	var key := str(_item_sel.get("key", ""))
	_item_sel = {}
	_item_delete_armed = ""
	_clear_mate_light(key)
	if _cues != null and is_instance_valid(_cues):
		_cues.light([], "select")


func _clear_mate_light(key: String = "") -> void:
	## Puts out the mate light this tree made for its item row `key` (the one selected), never another tree's or the tablet's.
	var mates = _main.get("_mates_tool") if _main != null and is_instance_valid(_main) else null
	if mates != null and is_instance_valid(mates) and bool(mates.get("highlight_external")) and key != "" and str(mates.get("highlight_id")) == key:
		mates.clear_highlight()


func _on_item_pressed(d: Dictionary) -> void:
	## D8: a mate row selects and lights the mate (its referenced faces in the pick colours, its parts pulsed); a pattern row selects and lights its copies (the light-only
	## overlay). Pressing it again clears it. The bar says what it can do.
	var key := str(d["srow"]["key"])
	var was := str(_item_sel.get("key", ""))
	_clear_item_selection()
	if was == key:
		_set_status("")
		_rebuild_rows()
		return
	var fkey := Items.item_folder(key)
	var owner_key := Items.folder_owner(fkey)
	var index := Model.index_rows(_tree[0]["children"] as Array)
	_item_sel = {"key": key, "folder_key": fkey, "owner_key": owner_key, "part_id": _owner_part(owner_key, index), "what": Items.folder_what(fkey), "id": Items.item_id(key), "label": str(d["srow"]["label"])}
	_feature_sel = {}
	_has_selected = false
	_selected = []
	var nodes := _item_nodes(_item_sel)
	_light_item(_item_sel)
	_set_status("" if not nodes.is_empty() else "Nothing of %s is on screen." % str(_item_sel["label"]))
	_rebuild_rows()
	_leader_to(nodes, "i:" + key)


func _light_item(sel: Dictionary) -> void:
	var mates = _main.get("_mates_tool") if _main != null else null
	if str(sel["what"]) == Items.MATES:
		if mates == null:
			return
		var raw := _item_raw(sel)
		var room_id: int = scope.room.get_instance_id() if scope.kind == Scope.ROOM and is_instance_valid(scope.room) else 0
		var placement := Items.owner_path(str(sel["owner_key"]))
		mates.highlight_resolved(str(sel["key"]), raw, [], Items.resolver(scope.row_nodes(_main, []), _root_part_id, placement, room_id))
	else:
		_cues_node().light(_item_nodes(sel), "select")


# --- Frame, the leader line and the laser hover (D8, R3) ---------------------------------------------------------------------------------------------------------

func _cues_node() -> Node3D:
	if _cues == null or not is_instance_valid(_cues):
		_cues = Cues.new()
		add_child(_cues)
	return _cues


func _head_camera() -> Node3D:
	if _main != null and _main.has_method("session_camera"):
		return _main.session_camera()
	return _camera


func frame_nodes(nodes: Array, label: String) -> bool:
	## Frame: moves you (the rig) so the parts fill the view at a comfortable distance, facing them, with the comfort vignette's short pulse (as Go to presenter's jump).
	## Inside a room's tree you stay inside the room's walls. The World tree's window comes with you (it would be left behind); a docked one stays at its table or console.
	var live: Array = nodes.filter(func(n) -> bool: return is_instance_valid(n) and n is Node3D)
	if live.is_empty():
		_set_status("Nothing of %s is on screen to frame." % label)
		return false
	var cam := _head_camera()
	var rig: Node3D = _main.session_rig() if _main != null and _main.has_method("session_rig") else null
	if cam == null or rig == null:
		return false
	var volume = scope.room.volume if scope.kind == Scope.ROOM and is_instance_valid(scope.room) else null
	var spot := Items.frame_spot(Items.bounds_of(live), cam.global_transform, volume)
	var before := rig.global_transform
	var delta := wrapf(float(spot["yaw"]) - Nav.yaw_of(cam.global_transform.basis), -PI, PI)
	var pivot := cam.global_position
	rig.global_position = pivot + (rig.global_position - pivot).rotated(Vector3.UP, delta)
	rig.rotate_y(delta)
	rig.global_position += (spot["position"] as Vector3) - cam.global_position
	if scope.kind == Scope.WORLD:
		global_transform = (rig.global_transform * before.affine_inverse()) * global_transform
	_cues_node().pulse_vignette(cam)
	_cues_node().hide_leader() # (the line was drawn from where you stood)
	_set_status("Framed %s." % label)
	return true


func _leader_to(nodes: Array, desc_id: String) -> void:
	## R3: a tree selection whose part is out of view or far (Items.needs_leader) gets a thin line from the row's edge to it, for 2 s.
	var cam := _head_camera()
	var live: Array = nodes.filter(func(n) -> bool: return is_instance_valid(n) and n is Node3D)
	if cam == null or live.is_empty() or not is_inside_tree():
		return
	var point := Items.bounds_of(live).get_center()
	if Items.needs_leader(cam.global_transform, point):
		_cues_node().show_leader(row_edge(desc_id), point)


func row_edge(desc_id: String) -> Vector3:
	## The world point at the right edge of a row (its middle), or of the list's middle when the row is not listed: where a leader line starts.
	var py := viewport_size.y * 0.5
	if _rows_scroll != null:
		var rect := _rows_scroll.get_global_rect()
		py = rect.get_center().y
		for i in _descs.size():
			if _desc_id(_descs[i]) == desc_id:
				var y := rect.position.y + i * (ROW_HEIGHT + ROW_SEPARATION) - _rows_scroll.scroll_vertical + ROW_HEIGHT * 0.5
				py = clampf(y, rect.position.y, rect.end.y)
				break
	return global_transform * Vector3(panel_size.x * 0.5, panel_size.y * 0.5 - py / float(viewport_size.y) * panel_size.y, 0.0)


func _laser_free() -> bool:
	## Hover linking is off while a grip holds something or a tool owns the laser.
	for hand in [_left, _right]:
		if hand == null or not is_instance_valid(hand):
			continue
		if hand.get("held_node") != null:
			return false
		for prop in LASER_TOOLS:
			if hand.get(prop) == true:
				return false
	return true


func _on_line_hover(line: HBoxContainer, inside: bool) -> void:
	## The id the laser entered is kept on the line: the pool may re-bind the line to another row under the laser (a scroll, a refresh), and the exit must match what was lit.
	var id := _desc_id(line.get_meta("desc", {}))
	if inside:
		line.set_meta("hover_id", id)
		hover_row(id)
		return
	var entered := str(line.get_meta("hover_id", ""))
	line.set_meta("hover_id", "")
	if entered != _hover_key and str(_hover_want.get("row", "")) != entered:
		return # (the laser left a row other than the lit one: already moved on)
	hover_row("")


func _process(delta: float) -> void:
	super(delta)
	var on_panel: bool = surface != null and bool(surface.get("hovering")) and is_open()
	if _laser_was_on_panel and not on_panel:
		_forget_row_hover()
		if _hover_key != "" or str(_hover_want.get("row", "")) != "":
			hover_row("") # (the laser left the panel: no row will see it go)
	_laser_was_on_panel = on_panel


func _forget_row_hover() -> void:
	## The laser is off the panel: no line is under it, and the viewport is told so (a motion outside it), so the row it was on gets its exit and a return onto that same
	## row its entry again (LaserSurface pushes motion only while the laser is on the panel).
	for line in _pool:
		line.set_meta("hover_id", "")
	if _viewport != null and is_instance_valid(_viewport):
		var away := InputEventMouseMotion.new()
		away.position = Vector2(-10, -10)
		away.global_position = away.position
		_viewport.push_input(away)


func hover_row(desc_id: String) -> void:
	## The laser is on the row `desc_id` ("" = on none): its parts are lit (throttled).
	_queue_hover({"row": desc_id})


func _on_hand_aim(node: Node3D, hand: Node) -> void:
	_aimed[hand] = node
	_on_aim_hover(_aimed_part())


func _aimed_part() -> Node3D:
	## The part a laser is on: the right hand's first, else the left's (each hand's own, so one hand sweeping off a part does not clear what the other points at).
	for hand in [_right, _left]:
		var n = _aimed.get(hand)
		if n != null and is_instance_valid(n):
			return n
	return null


func _on_aim_hover(node: Node3D) -> void:
	_queue_hover({"part": node})


func _queue_hover(want: Dictionary) -> void:
	for k in want:
		_hover_want[k] = want[k]
	var waited := Time.get_ticks_msec() - _hover_last_ms
	if waited >= HOVER_THROTTLE_MS:
		_apply_hover()
	elif not _hover_timer and is_inside_tree():
		_hover_timer = true
		get_tree().create_timer((HOVER_THROTTLE_MS - waited) / 1000.0).timeout.connect(func() -> void:
			_hover_timer = false
			_apply_hover())


func _apply_hover() -> void:
	_hover_last_ms = Time.get_ticks_msec()
	var want := _hover_want
	_hover_want = {}
	var free := _laser_free() and is_open()
	if want.has("row"):
		var id: String = str(want["row"]) if free else ""
		if id != _hover_key:
			_hover_key = id
			_cues_node().light(_hover_nodes(id))
			hover_applies += 1
	if want.has("part"):
		var mark := _part_mark(want["part"]) if free else ""
		if mark != _hover_mark:
			_hover_mark = mark
			hover_applies += 1
			for line in _pool:
				(line.get_meta("mark") as ColorRect).visible = mark != "" and _desc_id(line.get_meta("desc", {})) == mark


func hover_lit() -> Array:
	return _cues_node().lit_nodes()


func hover_mark() -> String:
	return _hover_mark


func _hover_nodes(desc_id: String) -> Array:
	## What a hovered row stands for: a part row its part, a sub-assembly its parts, a group or a folder its members, a mate its two parts, a pattern its copies. The root
	## row (the whole assembly) and features light nothing.
	if desc_id == "" or _main == null:
		return []
	var d := {}
	for desc in _descs:
		if _desc_id(desc) == desc_id:
			d = desc
			break
	if d.is_empty():
		return []
	match str(d["kind"]):
		"row":
			var path: Array = (d["row"] as Dictionary).get("path", [])
			return [] if path.is_empty() else scope.row_nodes(_main, path)
		"group":
			var out: Array = []
			for p in Items.group_member_paths(_resp, str(d["srow"]["key"])):
				out.append_array(scope.row_nodes(_main, p))
			return out
		"folder", "item":
			var key := str(d["srow"]["key"])
			var fkey := key if str(d["kind"]) == "folder" else Items.item_folder(key)
			var owner_key := Items.folder_owner(fkey)
			var sel := {"owner_key": owner_key, "part_id": _owner_part(owner_key, Model.index_rows(_tree[0]["children"] as Array)), "what": Items.folder_what(fkey), "id": Items.item_id(key)}
			if str(d["kind"]) == "item":
				return _item_nodes(sel)
			var out: Array = []
			for raw in (_items.get("%s|%s" % [sel["part_id"], sel["what"]], {}) as Dictionary).get("raw", []):
				if raw is Dictionary:
					sel["id"] = str(raw.get("id", ""))
					for n in _item_nodes(sel):
						if not out.has(n):
							out.append(n)
			return out
	return []


func _part_mark(node) -> String:
	## World -> tree: the desc id of the row to mark for the part under the laser (its own row, or the nearest listed ancestor); never opens, scrolls or selects.
	if node == null or not is_instance_valid(node) or not scope.owns_node(node) or _tree.is_empty() or _build_mode():
		return ""
	var path: Array = node.get_meta("group_path", []) as Array
	if path.is_empty():
		var occ := str(node.get_meta("occurrence_id", ""))
		if occ == "":
			return ""
		path = [occ]
	var keys := {}
	for d in _descs:
		match str(d["kind"]):
			"row":
				keys[Model.path_key((d["row"] as Dictionary).get("path", []))] = true
			"group":
				keys[str(d["srow"]["key"])] = true
	var key := Items.listed_ancestor(keys, _resp, path, _grouping())
	if key == "":
		return ""
	return ("g:" if key.contains("#group:") else "r:") + key


func _on_closed() -> void:
	## Nothing this tree lit stays lit when it is put away, and its mate or pattern selection ends with it (only its own mate light: another tree's stays).
	if _cues != null and is_instance_valid(_cues):
		_cues.clear_light()
		_cues.hide_leader()
	_hover_key = ""
	_hover_want = {}
	_hover_mark = ""
	_forget_row_hover()
	var had_item := not _item_sel.is_empty()
	_clear_item_selection()
	if had_item:
		_layout_pool(true) # (the row drawn pressed is drawn plain again: it is not selected when the tree opens next)
		_rebuild_bar()


func _exit_tree() -> void:
	_clear_item_selection() # (a room's tree is freed with its room, not closed)


# --- the BUILD tab's hooks (C8): the design table's window draws the part on the table as the live part (spec 13) through this list, pool and bar ------------------------------

func _build_mode() -> bool:
	## True while the rows are the live part's, not the assembly's (the design table's BUILD tab).
	return false


func _add_build_rows() -> void:
	pass # (a window that has a BUILD mode lists its rows into _descs as {"kind": "build", "srow": a spec row})


func _bind_build_line(_line: HBoxContainer, _desc: Dictionary) -> void:
	pass


func _build_row_selected(_srow: Dictionary) -> bool:
	return false


func _build_query_hint() -> String:
	return ""


func _on_build_arrow(_srow: Dictionary) -> void:
	pass


func _on_build_name(_srow: Dictionary) -> void:
	pass


func _on_build_eye(_srow: Dictionary) -> void:
	pass


func _on_line_resized(line: HBoxContainer) -> void:
	var d: Dictionary = line.get_meta("desc", {})
	if not d.is_empty() and str(d["kind"]) == "row":
		_fit_row_text(line.get_child(2), d["row"])


func _toggle_group(key: String) -> void:
	if _open_groups.has(key):
		_open_groups.erase(key)
	else:
		_open_groups[key] = true
	_rebuild_rows()


func _tint_state(button: Button, row: Dictionary) -> void:
	## Red for an error state, amber for "near", from the spec's state slot; the per-level fallback only knows a missing file (amber, as before).
	if row.has("state"):
		match Model.state_level(str(row["state"])):
			"error":
				button.add_theme_color_override("font_color", tokens.danger)
			"warning":
				button.add_theme_color_override("font_color", tokens.warn)
	elif bool(row.get("missing", false)):
		button.add_theme_color_override("font_color", tokens.warn)


# --- B7: Find (spec section 11), Collapse, To selection, and the remembered open rows (spec section 12) ----------------------------------------------------------

var _match_count := 0
var _restored_any := false ## the document's remembered rows were applied to this tree (so a Save As carries them to the new file's entry)


func _filtering() -> bool:
	return _query != "" and (_endpoint_active() or _build_mode())


func current_query() -> String:
	return _query


func _open_find() -> void:
	if _main == null:
		return
	_main.open_keyboard_for(_query, func(text: String) -> void: set_query(text),
		{"mode": "full", "title": "Find in the tree (e.g. bolt :errors  :missing  :hidden  :unsaved)", "confirm_label": "Find"})


func set_query(text: String) -> void:
	## Narrows the tree to the rows that match (and what is above them): words match names, ":errors" and the other tokens match states (Model.filtered_rows). The open rows are
	## not changed. An empty text clears it.
	var words := " ".join(PackedStringArray(Model.query_words(text, true))) # (the model's own whitespace, the typed case kept: what the query row shows and the keyboard reopens with)
	if words == "":
		clear_query()
		return
	_query = words
	_query_key = _document_key()
	if _rows_scroll != null:
		_rows_scroll.scroll_vertical = 0
	_rebuild_rows()


func clear_query() -> void:
	## Back to the open rows as they were; the selected row, if any, is revealed (spec section 11).
	if _query == "":
		return
	_query = ""
	_unknown_tokens = []
	_rebuild_rows()
	if _has_selected and not _selected.is_empty() and not _tree.is_empty() and not _build_mode():
		await _reveal(_selected)


func _sync_query_row() -> void:
	if _query_box == null:
		return
	_query_box.visible = _query != ""
	if _query == "":
		return
	_query_label.text = "Find: %s" % _query
	if _build_mode():
		_query_hint.text = _build_query_hint()
		return
	var hints: PackedStringArray = []
	if not _filtering():
		hints.append("The filter applies once the tree has loaded.")
	else:
		hints.append("%d match%s." % [_match_count, "" if _match_count == 1 else "es"] if _match_count > 0 else "No matches.")
		for token in _unknown_tokens:
			hints.append("Unknown filter %s." % str(token))
		var words: Array = Model.query_words(_query)
		if (words.has(":errors") or words.has(":warnings")) and not bool(_resp.get("status_included", false)):
			hints.append("Constraint states are unavailable." if _status_unavailable or bool(_resp.get("status_failed", false)) else "Constraint states are still loading.")
		if words.has(":sketches"):
			hints.append(":sketches finds sketches on the BUILD tab only: the features read under a part have no type.") # (C9-4: spec 7 gives them none, so none can match)
		if words.has(":mates"):
			var unread := Items.unfetched_levels(_resp, _fetched_mate_parts())
			if unread > 0:
				hints.append("The mates of %d level%s are not read yet: open %s Mates folder%s to search them." % [unread, "" if unread == 1 else "s", "its" if unread == 1 else "their", "" if unread == 1 else "s"])
		hints.append("Part and assembly names, the features of parts already opened, and the mates and patterns of folders already opened.")
	_query_hint.text = " ".join(hints)


func _fetched_mate_parts() -> Dictionary:
	var out := {}
	for lk in _items:
		var parts := str(lk).split("|")
		if parts.size() == 2 and parts[1] == Items.MATES and not bool(_items[lk].get("failed", false)):
			out[parts[0]] = true
	return out


func collapse_all() -> void:
	## Every row closed (the root stays open); stored.
	if _tree.is_empty():
		return
	_open_touched = true
	_collapse_rows(_tree[0]["children"] as Array)
	_open_groups.clear()
	_open_folders.clear()
	_rebuild_rows()
	_store_open_keys()


func _collapse_rows(rows: Array) -> void:
	for row in rows:
		row["expanded"] = false
		if row.get("children") != null:
			_collapse_rows(row["children"])


func expand_to_selection() -> void:
	## Opens what is above the selected row (spec section 8's reveal keys) and scrolls to it; stored.
	if _tree.is_empty():
		return
	_open_touched = true # (even when there is nothing to add: the person has chosen their rows)
	if not _has_selected or _selected.is_empty():
		_set_status("Nothing selected: pick a part first.")
		return
	await _reveal(_selected, true)


func _document_key() -> String:
	## The one place the remembered rows' key is decided (the scope's: the document's file path, or a room's Part), or "" when there is none (then nothing is stored or
	## restored).
	return scope.document_key(_main)


func _restore_open_rows(resp: Dictionary, rows: Array) -> void:
	## The first tree answer of a document: its remembered open rows (Model.restore_open_keys: the ones that still exist). Not applied when the person has already opened or
	## closed rows, or when the document is not the one the request was for. Does not move the selection or the camera.
	var key := _document_key()
	_doc_key = key
	_restored_any = false
	if key == "" or key != _load_key or _open_touched or not scope.remembers_rows:
		return # (C6: a scope that does not remember rows, the table's PARTS tab, neither restores nor stores: the World tree owns the document's entry)
	var stored = _main.tree_open_keys_for(key)
	if not (stored is Array):
		return
	var index := Model.index_rows(rows)
	for k in Model.restore_open_keys(resp, stored):
		if str(k).contains("#group:"):
			_open_groups[k] = true
		elif str(k).contains("#folder:") or str(k).ends_with("#origin"):
			_open_folders[k] = true # (D9: a user folder, spec 15: its key is an open key; E4: so is a part row's Origin, spec 13 v6)
		elif Items.folder_what(str(k)) != "":
			_open_folders[k] = true # (D8: a Mates / Patterns folder, spec 14: folder keys are open keys)
		elif index.has(k):
			index[k]["expanded"] = true
		else:
			continue
		_restored_any = true


func _store_open_keys() -> void:
	## Writes the open rows of the document shown, only after the person changed them (never from a refresh or a load), in the spec's order and within its limit.
	if not scope.remembers_rows or _doc_key == "" or _doc_key != _document_key() or _tree.is_empty() or _resp.is_empty() or _main == null or not _main.has_method("set_tree_open_keys"):
		return
	_main.set_tree_open_keys(_doc_key, Model.restore_open_keys(_resp, _spec_open_keys()))


func note_document_changed(old_doc: String) -> void:
	## The document got a new file key without being replaced (Save As): its remembered rows follow it. With the tree loaded and changed by the person, what is open now is
	## stored under the new file; otherwise (the tree stale, never opened, or untouched) the old file's entry is copied as it is.
	if not _tree.is_empty():
		_rebuild_rows() # (the root row's name follows the file: a Save As relabels it)
	var key := _document_key()
	var old_key: String = scope.key_for_document(old_doc) # (C7-1: a room's tree remembers under `<file>#room:<Part>`, so the old name is the old file's)
	if key == "" or key == old_key:
		return
	_mark_key = key # (the same document under a new name: nothing in flight for it ends)
	if _query_key == old_key:
		_query_key = key # (the words typed are still for this document: the next mark_stale() must not clear them)
	if _load_key == old_key:
		_load_key = key # (a load in flight for the old file restores under the new one)
	if not _tree.is_empty() and not _resp.is_empty() and not _stale and _doc_key == old_key:
		_doc_key = key
		if _open_touched and scope.remembers_rows:
			_store_open_keys()
			return
	if scope.remembers_rows and _main != null and _main.has_method("copy_tree_open_keys"):
		_main.copy_tree_open_keys(old_key, key)


func document_replaced() -> void:
	## A different document is being loaded (not a re-read of the same one): the words typed for the old one are cleared, whatever the two files are called.
	_doc_serial += 1
	_forget_features()
	_query = ""
	_query_key = ""
	_sync_query_row()


# --- the tree call's rendering (A5): the spec's visible rows (Model.visible_rows), listed with the same kinds as above ---------------------------------------------

func _room_part_ids() -> Array:
	## The Parts whose rooms are open now (B8: the world tree dims every row outside them); none for a scope without room context (the table's PARTS tab).
	if not scope.room_context:
		return []
	var manager = _main.get("room_manager") if _main != null else null
	return manager.open_part_ids() if manager != null and manager.has_method("open_part_ids") else []


func _add_spec_rows() -> void:
	var filtering := _filtering()
	var room_parts := _room_part_ids()
	var inside: Dictionary = Model.room_keys(_resp, room_parts, _spec_open_set(), _grouping(), filtering) if not room_parts.is_empty() else {}
	var ways: Dictionary = Model.room_way_keys(_resp, room_parts, _grouping()) if not room_parts.is_empty() else {}
	var index := Model.index_rows(_tree[0]["children"] as Array)
	var feats := _feature_inputs(index)
	var feature_info := {} # row key -> what the row stands for (the list read for its owner)
	for owner_key in feats:
		for f in feats[owner_key]:
			feature_info["%s#feature:%s" % [owner_key, f["id"]]] = {"owner_key": owner_key, "part_id": str(_features[owner_key]["part_id"]), "id": f["id"], "type": f["type"]}
	var spec_rows: Array
	var doc_name: String = scope.document_name(_main) # (spec 3, vectors v6: "Rover (Part 1)" for the World and Table trees; a room's tree keeps its Part's name)
	var items := _item_inputs(index, filtering)
	if filtering:
		var found := Model.filtered_rows(_resp, _query, _spec_open_keys(), _grouping(), _unsaved_part_ids(), feats, {}, items, doc_name)
		spec_rows = found["rows"]
		_unknown_tokens = found["unknown"]
		_match_count = spec_rows.filter(func(r): return bool(r["match"])).size()
	else:
		spec_rows = Model.visible_rows(_resp, _spec_open_keys(), _grouping(), _unsaved_part_ids(), feats, {"document_name": doc_name, "items": items})
		_unknown_tokens = []
		_request_features(spec_rows, index)
		_request_items(spec_rows, index)
	var first_desc := _descs.size()
	for srow in spec_rows:
		var depth := int(srow["depth"])
		var dim: bool = filtering and not bool(srow["match"]) and str(srow["kind"]) != "root" # (listed only because a match is below it)
		match str(srow["kind"]):
			"root":
				_tree[0]["state"] = srow["state"]
				_tree[0]["name"] = srow["label"] # (the model's root name: the document's name and the Part's, spec 3; base_name stays the Part's own name)
				_add_row_line(_tree[0], 0, false, null)
			"group":
				_descs.append({"kind": "group", "srow": srow, "inert": filtering, "dim": dim})
			"mates_folder", "patterns_folder":
				_descs.append({"kind": "folder", "srow": srow, "inert": filtering, "dim": dim}) # (D8: they open; their items are read from the level's listing when they do)
			"mate", "pattern":
				_descs.append({"kind": "item", "srow": srow, "inert": filtering, "dim": dim})
			"folder":
				_descs.append({"kind": "ufolder", "srow": srow, "inert": filtering, "dim": dim}) # (D9, spec 15: a user folder)
			"rollback_bar":
				pass # (the BUILD tab's: _add_build_rows; the spec's World, Table and Room rows have no live part)
			"origin_folder":
				_descs.append({"kind": "origin", "srow": srow, "inert": filtering, "dim": dim}) # (E4, spec 13 v6: every part row opens to its Origin folder, read-only)
			"origin_point", "origin_axis", "default_plane":
				_descs.append({"kind": "plane", "srow": srow, "inert": filtering, "dim": dim}) # (E4: a default plane away from the live part: no actions, no eye; tree contract 7: the origin point and the axes are the same read-only rows)
			"feature":
				var info: Dictionary = feature_info.get(str(srow["key"]), {})
				if not info.is_empty():
					_descs.append({"kind": "feature", "srow": srow, "info": info, "inert": filtering, "dim": dim})
			_:
				var row: Dictionary = index.get(str(srow["key"]), {})
				if row.is_empty():
					continue
				row["state"] = srow["state"] # (drawn from the latest unsaved set, not the one the row was built with)
				var has_children := not (row["children"] as Array).is_empty() or int(row.get("feature_count", 0)) > 0 or bool(row.get("has_folders", false)) or str(srow["kind"]) == "part" # (C9: a part with features opens to them; D9: a level with folders; E4: a part always opens, to its Origin)
				_add_row_line(row, depth, bool(srow["expandable"]) and has_children, srow["bubble"])
				if filtering:
					var d: Dictionary = _descs.back()
					d["open"] = srow["open"]
					d["inert"] = true
					d["dim"] = dim
	if not room_parts.is_empty():
		_mark_room_rows(first_desc, inside, ways)


func _mark_room_rows(first_desc: int, inside: Dictionary, ways: Dictionary) -> void:
	## B8: while a room is open every row outside it is dimmed ("room_dim") and the rows inside wear the rail ("room_in"). B8.1: a row or group outside it that has a
	## placement of the room's Part below it ("room_way": an ancestor, a closed group) is not dimmed and wears a fainter rail, so the way to the room shows.
	var everything := inside.has("")
	for i in range(first_desc, _descs.size()):
		var d: Dictionary = _descs[i]
		var key := ""
		match str(d["kind"]):
			"row":
				key = Model.path_key((d["row"] as Dictionary).get("path", []))
			"group":
				key = str(d["srow"]["key"])
			"feature":
				key = str(d["info"]["owner_key"]) # (a part's features are in the room when the part is)
			"origin", "plane":
				key = str(d["srow"]["key"]).get_slice("#", 0) # (E4: a part's Origin and its planes are in the room when the part is)
			"ufolder":
				key = str(d["srow"]["key"]) # (D9: lit when one of its members is the room's Part, as a group is)
			_:
				pass # (the Mates and Patterns folders belong to the assembly, not to a room)
		var level_item := str(d["kind"]) == "folder" or str(d["kind"]) == "item"
		var in_room: bool = everything or (not level_item and key != "" and inside.has(key))
		var way: bool = not in_room and not level_item and ways.has(key) # ("" is the root row)
		d["room_in"] = in_room
		d["room_way"] = way
		d["room_dim"] = not in_room and not way


func _spec_open_set() -> Dictionary:
	var open := {} # (not `set`: that would shadow Object.set())
	for k in _spec_open_keys():
		open[k] = true
	return open


func _spec_open_keys() -> Array:
	## The open row keys the spec lists rows for: every expanded occurrence row (its key is its path), and every open group.
	var keys: Array = []
	_collect_open(_tree[0]["children"] as Array, keys)
	for k in _open_groups:
		keys.append(k)
	for k in _open_folders:
		keys.append(k)
	return keys


func _collect_open(rows: Array, keys: Array) -> void:
	for row in rows:
		if bool(row.get("expanded", false)):
			keys.append(Model.path_key(row["path"]))
		if row.get("children") != null:
			_collect_open(row["children"], keys)


func _unsaved_part_ids() -> Array:
	## Spec "unsaved" is client state. This client only knows the whole document is unsaved, so that marks the root Part (the root row), not every row.
	return [_root_part_id] if _main != null and bool(_main.get("document_dirty")) and _root_part_id != "" else []


func _grouping() -> bool:
	return _main.tree_grouping() if _main != null and _main.has_method("tree_grouping") else _grouping_local


func _set_grouping(on: bool) -> void:
	if _main != null and _main.has_method("set_tree_grouping"):
		_main.set_tree_grouping(on)
	_grouping_local = on
	if _fold_button != null:
		_fold_button.set_pressed_no_signal(on)
	_rebuild_rows()


func _uses_tree_endpoint() -> bool:
	## Every tree reads the whole hierarchy in one call (the PARTS tab too, since C6); an older backend without it is read one level at a time.
	return not _endpoint_missing


func _endpoint_active() -> bool:
	return not _resp.is_empty() and not _tree.is_empty()


func _load_endpoint(token: int) -> bool:
	## GET /parts/{id}/assembly-tree: the structure first (fast at any size), drawn at once, then the same call with ?status=true merged in (spec section 2).
	## True = handled (loaded, or an error shown); false = the backend has no such call (404): the caller falls back to one request per level.
	var base := "/parts/%s/assembly-tree" % _root_part_id
	var seq := _mutation_seq
	var result := await _get_json(base)
	if token != _refresh_token:
		return true
	if seq != _mutation_seq:
		# (a Fix / Float was done while this was in flight: this answer may predate it. Read again; never show it.)
		if _tree.is_empty():
			_refresh_root.call_deferred() # (nothing is shown yet, so request_refresh would do nothing: start the load again)
		else:
			request_refresh()
		return true
	if not result["ok"]:
		if _route_missing(result):
			_endpoint_missing = true # an older backend: no such route (not "Part not found", which is an answer from a backend that has the call)
			_resp = {}
			_restore_due = false # (open rows are remembered from the tree call's keys only)
			_query = ""
			_sync_fold_button()
			return false
		_structure_failed()
		_set_status("Couldn't load the assembly tree: %s" % _reason(result))
		return true
	if not (result["json"] is Dictionary):
		_structure_failed()
		_set_status("Couldn't load the assembly tree: unexpected answer.")
		return true
	_adopt_response(result["json"])
	_stale = false
	_set_status(_tree_note(false))
	_rebuild_rows()
	seq = _mutation_seq
	var was_unavailable := _status_unavailable
	_status_unavailable = false # (one failed status call must not stick: this load asks again; a failed structure call above leaves the last answer's flag alone)
	var with_status := await _get_json(base + "?status=true")
	if token != _refresh_token or _tree.is_empty():
		return true
	if seq != _mutation_seq:
		_status_unavailable = was_unavailable # (this answer is dropped and no status call is pending: if the refresh below fails too, the hint stays as it was)
		request_refresh()
		return true
	if with_status["ok"] and with_status["json"] is Dictionary:
		_adopt_response(with_status["json"])
		_set_status(_tree_note(true))
		_rebuild_rows()
	else:
		_status_unavailable = true
		Model.clear_pending(_resp) # (no fresh status is coming: fall back to the flag-based state rather than "updating" for good)
		_rebuild_rows()
		_set_status((_tree_note(false) + " Constraint states unavailable: %s" % _reason(with_status)).strip_edges())
	return true


func _structure_failed() -> void:
	## The structure call failed and the answer shown stays. If that answer never had its states (a status answer dropped for a Fix / Float or a token, or one that failed),
	## no status is coming for it: say "unavailable" whatever the flag was, and let a floated row stop reading "updating".
	if _resp.is_empty() or _tree.is_empty() or bool(_resp.get("status_included", false)):
		return
	_status_unavailable = true
	Model.clear_pending(_resp)
	_rebuild_rows()


static func _route_missing(result: Dictionary) -> bool:
	## The framework's own 404 for an unknown route ({"detail": "Not Found"}); the backend's "Part not found" is a real answer and says nothing about the route.
	return int(result.get("code", 0)) == 404 and str(result.get("detail", "")) == "Not Found"


static func _reason(result: Dictionary) -> String:
	var text := str(result.get("error", ""))
	return text if text != "" else ("no answer (HTTP %d)" % int(result.get("code", 0)) if int(result.get("code", 0)) > 0 else "no answer")


func _sync_fold_button() -> void:
	if _fold_button != null:
		_fold_button.visible = _uses_tree_endpoint() # (grouping is the tree call's: the per-level fallback has nothing to fold)
	if _find_button != null:
		_find_button.visible = _uses_tree_endpoint() # (so is the filter)


func _tree_note(status_done: bool) -> String:
	var notes: PackedStringArray = []
	if (_resp.get("children", []) as Array).is_empty():
		notes.append("This assembly has no placed occurrences.")
	if bool(_resp.get("truncated_depth", false)) or bool(_resp.get("truncated_nodes", false)):
		notes.append("The tree is cut off at %d parts / %d levels; counts cover what is listed." % [int(_resp.get("max_nodes", 0)), int(_resp.get("max_depth", 0))])
	if status_done and bool(_resp.get("status_incomplete", false)):
		notes.append("Some levels' constraint states could not be read (marked on their rows).")
	return " ".join(notes)


func _note_placements_may_change() -> void:
	## A tree answer (or, in the per-level fallback, a re-read of the levels): a count read before it is dropped, and the one shown is read again once. This is the one
	## place an unreadable count (-1) is given another try (B8.1): not on every bar rebuild.
	_uses_gen += 1
	if not _uses_cache.is_empty():
		_uses_cache["fresh"] = false


func _adopt_response(resp: Dictionary) -> void:
	## Takes a tree answer as the current one and rebuilds the rows from it, keeping what was open (spec section 8).
	Model.normalise_tree(resp)
	if not bool(resp.get("status_included", false)):
		_note_placements_may_change()
		Model.carry_status(resp, _resp)
		_items_gen += 1 # (D8: the level listings are read again, once, when their folders are open; the ones shown stay until then)
	_resp = resp
	var old_children: Array = (_tree[0]["children"] as Array) if not _tree.is_empty() and _tree[0].get("children") != null else []
	var rows := Model.merge_expanded(old_children, Model.rows_from_tree(resp.get("children", []), [], _root_part_id, bool(resp.get("status_failed", false)), _unsaved_part_ids()))
	if _restore_due:
		_restore_due = false
		_restore_open_rows(resp, rows)
	var root_name := str(resp.get("part_name", ""))
	if root_name == "":
		root_name = str(_part_names.get(_root_part_id, "Assembly"))
	_part_names[_root_part_id] = root_name
	_tree = [{
		"id": "", "name": root_name, "base_name": root_name, "override": false, "named": true, "resolved_part_id": _root_part_id,
		"children": rows, "expanded": true, "fixed": false, "backend_hidden": false, "suppressed": false, "missing": false,
		"path": [], "status": "", "state": "none", "parent_part_id": "",
	}]


func _row_text(row: Dictionary, button: Button = null) -> String:
	## The name first, then short extras in order of importance (state, hidden, rigid-set note, no status). With a `button`, each extra is added only while the text
	## still fits that button as laid out (its real width, its own theme font, icon and padding: so the problem bubble and any row buttons beside it are already
	## taken out); without one, all of them. What is left out is in the bottom bar when the row is selected (_row_detail), and the icon and tint still show the state.
	var text := str(row["name"])
	var extras := row_extras(row)
	for extra in extras:
		var longer: String = text + "  · %s" % str(extra)
		if button != null and _text_width(longer, button) > _text_room(button):
			break # (in priority order: once one does not fit, the rest are left for the bar)
		text = longer
	return text


const PROBLEM_STATES := ["missing", "cycle", "broken", "over_constrained", "near"]


func row_extras(row: Dictionary) -> Array:
	## The short words a row may wear after its name, in the order they are kept when the row is narrow (B8, the owner's order, 21 Nov): a problem state's word first
	## (missing, loop, broken, over, near); then "suppressed" (a suppressed part is not solved, so its state means little); the rigid-set note; the other state word
	## (unsaved, under n, full, fixed, updating); "no status"; "hidden" last. The bottom bar keeps the full reasons (_row_detail).
	var problem := ""
	var state_word := ""
	if bool(row.get("missing", false)):
		problem = "missing"
	elif row.has("state"):
		var state := str(row["state"])
		if PROBLEM_STATES.has(state):
			problem = Model.state_hint_short(state)
		else:
			state_word = Model.state_hint_short(state, int(row.get("dof", -1)))
	else:
		var status_word := _legacy_hint_short({"status": row.get("status", ""), "dof": row.get("dof", -1), "fixed": row.get("fixed", false)})
		if status_word == "over":
			problem = status_word
		else:
			state_word = status_word
	var extras: Array = [problem]
	if bool(row.get("suppressed", false)):
		extras.append("suppressed")
	extras.append(str(row.get("set_note", "")))
	extras.append(state_word)
	if bool(row.get("status_unavailable", false)):
		extras.append("no status")
	if _row_view_hidden(row):
		extras.append("hidden")
	return extras.filter(func(e): return str(e) != "")


static func _text_room(button: Button) -> float:
	## The width the button's text can use: its size less the stylebox's padding and the icon with its gap.
	var room := button.size.x - button.get_theme_stylebox("normal").get_minimum_size().x
	if button.icon != null:
		room -= button.icon.get_width() + button.get_theme_constant("h_separation")
	return room


static func _text_width(text: String, button: Button) -> float:
	return button.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, button.get_theme_font_size("font_size")).x


func _fit_row_text(button: Button, row: Dictionary) -> void:
	## Once the button has its real size (and again when it changes: the panel is resized), the extras are fitted to it. The text change does not change the size
	## (the button expands to fill and clips), so this settles at once.
	if button.size.x < 40.0:
		return
	var text := _row_text(row, button)
	if text != button.text:
		button.text = text


static func _legacy_hint_short(row: Dictionary) -> String:
	## The per-level fallback's rows carry no `state`: the same short words from the constraint status.
	if bool(row.get("suppressed", false)):
		return "suppressed"
	match str(row.get("status", "")):
		"fixed":
			return "fixed"
		"fully_constrained":
			return "full"
		"under_constrained":
			return "under" + (" %d" % int(row.get("dof", -1)) if int(row.get("dof", -1)) >= 0 else "")
		"over_constrained":
			return "over"
	return "fixed" if bool(row.get("fixed", false)) else ""


func _row_detail(row: Dictionary) -> String:
	## The whole reason, for the bottom bar: "missing file: lost_bracket", "under-constrained (2 DOF)", "hidden in the view", the rigid set's note, and so on.
	var parts: PackedStringArray = []
	var hint := Model.state_hint(row, int(row.get("dof", -1)))
	if bool(row.get("missing", false)):
		parts.append("missing file") # (the bar's line starts with the name)
	elif hint != "":
		parts.append(hint)
	if _room_unknown_below(row):
		parts.append("can't tell whether the open room's part is inside: its rows have not been read (open it to see)")
	if _row_view_hidden(row):
		parts.append("hidden in the view")
	if bool(row.get("status_unavailable", false)):
		parts.append("constraint status unavailable")
	if str(row.get("set_note", "")) != "":
		parts.append(str(row["set_note"]))
	return ", ".join(parts)


func _row_view_hidden(row: Dictionary) -> bool:
	return not bool(row.get("missing", false)) and scope.row_hidden(_main, row.get("path", []))


static func room_action(row: Dictionary, manager) -> Dictionary:
	## What a row's Room button does, or {} when it has none: not on the root row (that is the world itself) nor on a row with nothing behind it.
	## {text, part_id, label, parent_part_id, occurrence_id}; the text says Close room while that Part's room is open or being opened.
	var part_id := str(row.get("resolved_part_id", ""))
	if str(row.get("id", "")) == "" or part_id == "" or manager == null:
		return {}
	return {
		"text": "Cancel" if manager.has_method("is_placing_for") and manager.is_placing_for(part_id) else ("Close room" if manager.is_open_for(part_id) else "Room"),
		"part_id": part_id,
		"label": str(row.get("name", "")),
		"parent_part_id": str(row.get("parent_part_id", "")),
		"occurrence_id": str(row["id"]),
	}


# --- the bottom action bar ---------------------------------------------------------------------------------------------

func _selected_row() -> Dictionary:
	return Model.find_row(_tree, _selected) if _has_selected and not _tree.is_empty() else {}


func _rebuild_bar() -> void:
	if _bar_buttons == null:
		return
	for child in _bar_buttons.get_children():
		_bar_buttons.remove_child(child)
		child.queue_free()
	var row := _selected_row()
	if row.is_empty() and not _item_sel.is_empty():
		_rebuild_item_bar()
		return
	if row.is_empty() and not _feature_sel.is_empty():
		_rebuild_feature_bar()
		return
	if row.is_empty() and not _ufolder_sel.is_empty():
		_rebuild_ufolder_bar()
		return
	if not row.is_empty() and not _move_pick.is_empty() and _move_pick["path"] == row.get("path", []):
		_rebuild_move_bar(row)
		return
	if row.is_empty():
		_bar_row = {}
		_bar_uses = ""
		_bar_greyed = ""
		_bar_hint.text = scope.bar_prompt()
		return
	var manager = _main.get("room_manager") if _main != null and scope.offers_room else null
	var room := room_action(row, manager)
	var nodes: Array = scope.row_nodes(_main, row.get("path", []))
	var mates_for_bar = _main.get("_mates_tool") if _main != null else null
	var ctx := {"has_nodes": not nodes.is_empty(), "hidden": scope.row_hidden(_main, row.get("path", [])), "room_text": str(room.get("text", "")),
		"sketches": _sketches_action(nodes),
		"relaxed": mates_for_bar != null and mates_for_bar.has_method("in_sandbox") and bool(mates_for_bar.in_sandbox())}
	var greyed: PackedStringArray = []
	var extras: Array = scope.extra_actions(_main, row)
	var extra_why := ""
	if extras.size() > 1 and extras.all(func(a) -> bool: return not bool(a["enabled"]) and str(a["why"]) == str(extras[0]["why"])):
		extra_why = str(extras[0]["why"]) # (Table and Bring greyed for one reason: said once, "Table, Bring: ...", so the hint stays short on the PARTS tab's narrow bar)
		greyed.append("%s: %s" % [", ".join(PackedStringArray(extras.map(func(a) -> String: return str(a["label"])))), extra_why])
	var actions: Array = Model.actions_for(row, ctx)
	if str(scope.kind) != "world" or (actions.any(func(a) -> bool: return str(a["id"]) == "mate_origin") and _origin_mates_missing()):
		actions = actions.filter(func(a) -> bool: return str(a["id"]) != "mate_origin") # (O5b: Mate to origin is the World tree's; the table's PARTS tab and a room's tree keep their bars, which have no room for another label. O7: nor is it offered by a backend whose /health does not list `origin.mates`)
	var at_delete := actions.map(func(a) -> String: return str(a["id"])).find("delete")
	for fa in _folder_row_actions(row): # (D9: before Delete, which stays the bar's last button)
		actions.insert(at_delete if at_delete >= 0 else actions.size(), fa)
		at_delete += 1 if at_delete >= 0 else 0
	var at_isolate := actions.map(func(a) -> String: return str(a["id"])).find("isolate")
	actions.insert(at_isolate + 1, {"id": "frame", "label": "Frame", "enabled": not nodes.is_empty(), "why": "" if not nodes.is_empty() else "nothing of it is on screen"}) # (D8, R3: after Isolate)
	for action in extras + actions: # (C6: the scope's own first: the Table scope's Table and Bring)
		var b := Button.new()
		b.text = _bar_label(action, row)
		b.custom_minimum_size = Vector2(0, ROW_HEIGHT * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", tokens.font_small)
		b.disabled = not bool(action["enabled"])
		if str(action["id"]) == "delete":
			b.theme_type_variation = &"ButtonDanger"
		elif str(action["id"]) == "table":
			b.theme_type_variation = &"ButtonAccent"
		if b.disabled and not (extra_why != "" and extras.has(action)):
			greyed.append("%s: %s" % [action["label"], action["why"]])
		b.pressed.connect(_on_bar_action.bind(str(action["id"]), row, room))
		_bar_buttons.add_child(b)
	_bar_greyed = "; ".join(greyed)
	_bar_uses = ""
	_bar_row = row
	_set_bar_hint()
	if str(room.get("text", "")) == "Close room":
		_refresh_bar_uses(row, str(room["part_id"]))


func _sketches_action(nodes: Array) -> String:
	## The bar's word for the sketches of what the row stands for, "" when nothing is drawn on it (or the PARTS tab's narrow bar has no room for it).
	if _main == null or _main.get("view_modes") == null or str(scope.kind) == "table":
		return ""
	var drawn_on := nodes.filter(WorldSketches.may_show)
	return "" if drawn_on.is_empty() else "Hide sketches" if drawn_on.any(WorldSketches.shown) else "Show sketches"


const ORIGIN_MATES_RETRY_MS := 30000


func origin_mates_known() -> int:
	## What the backend's /health said about `origin.mates` (DIDSA-CAD O4, the Mate to origin route): 1 it lists it, 0 it answered without it (an older one), -1 not asked yet or the question could not be answered (no network, no server: not remembered).
	return _origin_mates


func _origin_mates_missing() -> bool:
	## O7: true when the backend answered /health without `origin.mates` (an older one has no Mate to origin route). Until it has answered the button stays: it is asked once, here, and the bar is rebuilt if the answer is "no".
	if _origin_mates < 0 and not _origin_mates_asking and Time.get_ticks_msec() >= _origin_mates_retry_ms and str(scope.kind) == "world":
		_ask_origin_mates() # (a fake answers at once: the answer is read again below)
	return _origin_mates == 0


func _ask_origin_mates() -> void:
	_origin_mates_asking = true
	var gen := _origin_mates_gen
	var r: Dictionary = await _request_json(HTTPClient.METHOD_GET, "/health", null, true)
	if not is_instance_valid(self):
		return
	if gen != _origin_mates_gen: # (another server was set meanwhile: this answer is not about it; the bar asks the new one)
		if is_inside_tree():
			_rebuild_bar.call_deferred()
		return
	_origin_mates_asking = false
	if not bool(r.get("ok", false)) or not (r.get("json") is Dictionary): # (not answered: nothing hidden, no answer kept, asked again in a while)
		_origin_mates_retry_ms = Time.get_ticks_msec() + ORIGIN_MATES_RETRY_MS
		return
	var feats = (r["json"] as Dictionary).get("api_features")
	var listed: bool = (feats is Array and (feats as Array).has("origin.mates")) or (feats is Dictionary and (feats as Dictionary).has("origin.mates"))
	_origin_mates = 1 if listed else 0
	if not listed and is_instance_valid(self) and is_inside_tree():
		_rebuild_bar.call_deferred() # (not at once: the answer may have come inside the very rebuild that asked)


func _rebuild_feature_bar() -> void:
	## C9: the bar of a selected feature row: its name and the part it belongs to, read-only; the Table scope adds Table (the part on the table, the feature selected in BUILD).
	var owner := _owner_row(str(_feature_sel["owner_key"]))
	if owner.is_empty() or str(owner.get("resolved_part_id", "")) != str(_feature_sel["part_id"]):
		_feature_sel = {} # (the row went: a refresh, another document)
		_bar_row = {}
		_bar_hint.text = scope.bar_prompt()
		return
	var entry: Dictionary = _features.get(str(_feature_sel["owner_key"]), {})
	if not entry.is_empty() and not bool(entry.get("failed", false)): # (a read that failed says nothing about the feature: the selection and its label stay)
		var current := {}
		for f in entry["rows"]:
			if str(f["id"]) == str(_feature_sel["id"]):
				current = f
		if current.is_empty():
			_feature_sel = {} # (the list was read again and the feature is not in it: taken back on the table, or the part went)
			_bar_row = {}
			_bar_hint.text = scope.bar_prompt()
			return
		_feature_sel["label"] = str(current["label"]) # (a feature before it was taken back renumbers the ones after it)
	var sel := _feature_sel
	var greyed: PackedStringArray = []
	for action in scope.feature_actions(_main, owner):
		var b := Button.new()
		b.text = str(action["label"])
		b.custom_minimum_size = Vector2(0, ROW_HEIGHT * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", tokens.font_small)
		b.disabled = not bool(action["enabled"])
		b.theme_type_variation = &"ButtonAccent"
		if b.disabled:
			greyed.append("%s: %s" % [action["label"], action["why"]])
		b.pressed.connect(_press_feature_action.bind(str(action["id"])))
		_bar_buttons.add_child(b)
	_bar_row = {} # (not an occurrence row: _set_bar_hint and the placements count have nothing to say)
	_bar_uses = ""
	_bar_greyed = "; ".join(greyed)
	var note := "read-only here: edit it on the design table" if scope.kind != Scope.TABLE else ""
	_bar_hint.text = "%s  ·  of %s%s%s" % [str(sel["label"]), str(owner.get("name", "")), ("  ·  " + note) if note != "" else "", ("  ·  " + _bar_greyed) if _bar_greyed != "" else ""]


func _rebuild_item_bar() -> void:
	## D8: the bar of a selected mate or pattern row (Items.item_actions): Frame; a mate on the scope's own level Delete (two presses); a mate on another level Room.
	var sel := _item_sel
	var index := Model.index_rows(_tree[0]["children"] as Array) if not _tree.is_empty() else {}
	var entry: Dictionary = _items.get("%s|%s" % [sel["part_id"], sel["what"]], {})
	if _tree.is_empty() or _owner_part(str(sel["owner_key"]), index) != str(sel["part_id"]) or (not bool(entry.get("failed", true)) and _item_raw(sel).is_empty()):
		_clear_item_selection() # (the row went: a refresh without it, the mate deleted, another document)
		_bar_row = {}
		_bar_hint.text = scope.bar_prompt()
		return
	var is_mate := str(sel["what"]) == Items.MATES
	var own_level := str(sel["owner_key"]) == ""
	var owner: Dictionary = _tree[0] if own_level else index.get(str(sel["owner_key"]), {})
	var room_text := ""
	var room_why := ""
	var room := {}
	if is_mate and not own_level:
		var manager = _main.get("room_manager") if _main != null and scope.offers_room else null
		room = room_action(owner, manager)
		room_text = str(room.get("text", ""))
		if not scope.offers_room:
			room_why = "a room inside a room is not built: edit it in the world's tree"
		elif room.is_empty():
			room_why = "no room for this level"
	var nodes := _item_nodes(sel)
	var greyed: PackedStringArray = []
	var armed := _item_delete_armed == str(sel["key"]) and Time.get_ticks_msec() < _item_delete_until_ms
	for action in Items.item_actions(own_level, is_mate, {"has_nodes": not nodes.is_empty(), "room_text": room_text, "room_why": room_why}):
		var b := Button.new()
		b.text = "Sure?" if str(action["id"]) == "delete_mate" and armed else str(action["label"])
		b.custom_minimum_size = Vector2(0, ROW_HEIGHT * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", tokens.font_small)
		b.disabled = not bool(action["enabled"])
		if str(action["id"]) == "delete_mate":
			b.theme_type_variation = &"ButtonDanger"
		if b.disabled:
			greyed.append("%s: %s" % [action["label"], action["why"]])
		b.pressed.connect(_on_item_action.bind(str(action["id"]), room))
		_bar_buttons.add_child(b)
	_bar_row = {}
	_bar_uses = ""
	_bar_greyed = "; ".join(greyed)
	var note := ""
	if is_mate and not own_level:
		note = "a mate of %s: edit it in its room" % str(owner.get("name", "that level"))
	elif not is_mate:
		note = "read-only here"
	_bar_hint.text = "%s  ·  of %s%s%s" % [str(sel["label"]), str(owner.get("name", "")), ("  ·  " + note) if note != "" else "", ("  ·  " + _bar_greyed) if _bar_greyed != "" else ""]


func _on_item_action(action_id: String, room: Dictionary) -> void:
	## The selected item row NOW (as _press_feature_action): a press after the selection moved acts on the current one.
	if _item_sel.is_empty():
		return
	var sel := _item_sel.duplicate()
	match action_id:
		"frame":
			frame_nodes(_item_nodes(sel), str(sel["label"]))
		"item_room":
			if not room.is_empty() and _main != null and _main.get("room_manager") != null:
				_main.room_manager.toggle_room(room["part_id"], room["label"], room["parent_part_id"], room["occurrence_id"])
		"delete_mate":
			var now := Time.get_ticks_msec()
			if _item_delete_armed != str(sel["key"]) or now >= _item_delete_until_ms:
				_item_delete_armed = str(sel["key"]) # (the first press: the button asks "Sure?" for DELETE_CONFIRM_MS, as the tablet's confirm)
				_item_delete_until_ms = now + DELETE_CONFIRM_MS
				_set_status("Press Delete again to delete %s." % str(sel["label"]))
				_rebuild_bar()
				return
			_item_delete_armed = ""
			var mates = _main.get("_mates_tool") if _main != null else null
			if mates == null or str(sel["owner_key"]) != "":
				return
			_clear_item_selection()
			_items.erase("%s|%s" % [sel["part_id"], Items.MATES]) # (the listing is read again: the mate is gone and the others may be renumbered)
			var ok: bool = await mates.delete_mate(str(sel["part_id"]), str(sel["id"]))
			if not is_instance_valid(self):
				return
			_set_status("Deleted %s." % str(sel["label"]) if ok else "Couldn't delete %s." % str(sel["label"]))
			request_refresh()
			_rebuild_rows()


# --- user folders (D9, spec 15): the bar's actions on D1's calls, one undo step each --------------------------------------------------------------------------------

func _folders_ok() -> bool:
	return _endpoint_active() and not _endpoint_missing


func _folder_row_actions(row: Dictionary) -> Array:
	## Move to folder on an occurrence row, New folder on the root and on an assembly row (the owner Part is the level's own).
	var out: Array = []
	if not _folders_ok():
		return out # (the per-level fallback of an older backend has no folders: nothing is offered, so no greyed note either)
	if str(row.get("id", "")) != "":
		out.append({"id": "move_folder", "label": "Move to folder", "enabled": true, "why": ""})
	if str(row.get("id", "")) == "" or str(row.get("node_kind", "")) == "assembly":
		out.append({"id": "new_folder", "label": "New folder", "enabled": true, "why": ""})
	return out


func _level_owner(row: Dictionary) -> String:
	## The Part whose level a row's own children are: the root's, or the row's resolved Part ("" = not known).
	return _root_part_id if str(row.get("id", "")) == "" else str(row.get("resolved_part_id", ""))


func _fid(id: String) -> String:
	var guard := 0
	while _folder_ids.has(id) and guard < 100:
		id = str(_folder_ids[id])
		guard += 1
	return id


func _folder_call(method: int, owner: String, folder_id: String, body) -> Dictionary:
	## One of spec 15's calls on the level's Part; the answer is what a failure says. A success drops every tree answer read before it (a fresh read follows) and the
	## listings that may now differ.
	folder_calls += 1
	var path := "/parts/%s/tree-folders" % owner + ("/" + _fid(folder_id) if folder_id != "" else "")
	var result := await _request_json(method, path, body)
	if not is_instance_valid(self):
		return {"ok": false, "error": ""}
	if result["ok"]:
		_mutation_seq += 1
		request_refresh()
	else:
		_set_status("Couldn't change the folder: %s" % (str(result.get("detail", "")) if str(result.get("detail", "")) != "" else str(result["error"])))
	return result


func _push_folder_undo(label: String, undo: Callable, redo: Callable) -> void:
	var stack = _main.get("command_stack") if _main != null else null
	if stack != null:
		stack.push(label, undo, redo, true) # (the stack marks the document unsaved)
	elif _main != null and _main.has_method("mark_dirty"):
		_main.mark_dirty()


func _clean_folder_name(text: String) -> String:
	var t := Model._trim(text)
	return t.left(80) if t.length() > 80 else t


func _make_folder(owner: String, fname: String, ids: Array, old_id: String = "") -> String:
	## Creates a folder; returns its id ("" on a failure). `old_id` (a redo or an undo of a delete): the folder it stands for is now this one.
	var r := await _folder_call(HTTPClient.METHOD_POST, owner, "", {"name": fname, "occurrence_ids": ids})
	if not r["ok"] or not (r["json"] is Dictionary):
		return ""
	var id := str(r["json"].get("id", ""))
	if old_id != "" and id != "":
		_folder_ids[old_id] = id
	return id


func _new_folder_from(row: Dictionary) -> void:
	## New folder on the root / an assembly row: an empty folder in that level. New folder through Move to folder (below) makes it with the occurrence in it.
	var owner := _level_owner(row)
	if owner == "" or _main == null:
		return
	_ask_folder_name("Folder", "New folder", "Create", func(fname: String) -> void:
		await _create_folder(owner, fname, []))


var name_hook := Callable() ## tests only: (initial, title) -> the name typed, answered instead of the popup keyboard


func _ask_folder_name(initial: String, title: String, confirm: String, on_name: Callable) -> void:
	if name_hook.is_valid():
		var typed := _clean_folder_name(str(name_hook.call(initial, title)))
		if typed != "":
			await on_name.call(typed)
		return
	_main.open_keyboard_for(initial, func(text: String) -> void:
		var fname := _clean_folder_name(text)
		if fname == "":
			return
		await on_name.call(fname),
		{"mode": "full", "title": title, "confirm_label": confirm})


func _create_folder(owner: String, fname: String, ids: Array, from_id: String = "", from_ids: Array = []) -> String:
	if _folder_busy:
		_set_status("Still working on the last folder change, try again in a moment.")
		return ""
	_folder_busy = true
	var id := await _make_folder(owner, fname, ids)
	_folder_busy = false
	if id == "":
		return ""
	_set_status("Made folder %s." % fname)
	_push_folder_undo("new folder %s" % fname,
		func() -> void:
			await _folder_call(HTTPClient.METHOD_DELETE, owner, id, null)
			if from_id != "":
				var now := _folder_members_now(from_id, from_ids) # (its members as the tree shows them now, not as they were: others may have been added since)
				if not now.is_empty():
					for o in ids:
						if not now.has(o):
							now.append(o)
					await _folder_call(HTTPClient.METHOD_PATCH, owner, from_id, {"occurrence_ids": now}), # (it was in another folder: back there; a folder that is gone stays gone)
		func() -> void:
			await _make_folder(owner, fname, ids, id))
	return id


func _folder_members_now(id: String, fallback: Array, node: Dictionary = {}) -> Array:
	## The member list the tree currently shows for folder `id` (looked for through the whole answer), [] if no level has it; `fallback` if the answer is not there to read.
	if _tree.is_empty() or _resp.is_empty():
		return fallback.duplicate()
	var level: Dictionary = _resp if node.is_empty() else node
	for f in Model.node_folders(level):
		if _fid(str(f.get("id", ""))) == _fid(id):
			return (f.get("occurrence_ids", []) as Array).duplicate()
	for child in Model.children_of(level):
		var found := _folder_members_now(id, [], child)
		if not found.is_empty():
			return found
	return []


func _rebuild_ufolder_bar() -> void:
	## The bar of a selected user folder: Rename and Delete (its parts stay where they are).
	var sel := _ufolder_sel
	var node := Model.node_at(_resp, Items.owner_path(str(sel["owner_key"]))) if _folders_ok() else {}
	var folder := {}
	for f in Model.node_folders(node):
		if _fid(str(f.get("id", ""))) == _fid(str(sel["id"])):
			folder = f
	if folder.is_empty():
		_clear_item_selection() # (the folder went: a refresh without it, deleted, another document)
		_bar_row = {}
		_bar_hint.text = scope.bar_prompt()
		return
	sel["name"] = str(folder.get("name", ""))
	sel["count"] = (Model.folder_members(node).filter(func(m): return m["folder"] == folder)[0]["members"] as Array).size()
	for def in [["rename_folder", "Rename"], ["delete_folder", "Delete"]]:
		var b := Button.new()
		b.text = str(def[1])
		b.custom_minimum_size = Vector2(0, ROW_HEIGHT * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", tokens.font_small)
		if str(def[0]) == "delete_folder":
			b.theme_type_variation = &"ButtonDanger"
		b.pressed.connect(_on_ufolder_action.bind(str(def[0])))
		_bar_buttons.add_child(b)
	_bar_row = {}
	_bar_uses = ""
	_bar_greyed = ""
	var used := int(sel.get("placements", 1))
	_bar_hint.text = "%s  ·  folder, %d part%s  ·  Delete keeps the parts%s" % [str(sel["name"]), int(sel["count"]), "" if int(sel["count"]) == 1 else "s", ("  ·  shown under all %d placements of its assembly" % used) if used > 1 else ""]


func _on_ufolder_pressed(d: Dictionary) -> void:
	## A folder's name selects it (the bar: Rename, Delete) and opens or closes it; pressing the selected one again clears the selection.
	var key := str(d["srow"]["key"])
	var was := str(_ufolder_sel.get("key", ""))
	_clear_item_selection()
	_feature_sel = {}
	_has_selected = false
	_selected = []
	if was != key:
		var at := key.rfind("#folder:")
		var owner_key := key.left(at)
		var index := Model.index_rows(_tree[0]["children"] as Array)
		var owner_row: Dictionary = _tree[0] if owner_key == "" else index.get(owner_key, {})
		_ufolder_sel = {"key": key, "owner_key": owner_key, "part_id": _owner_part(owner_key, index), "id": key.substr(at + "#folder:".length()), "name": str(d["srow"]["label"]), "count": int(d["srow"]["count"]),
			"placements": maxi(1, int(owner_row.get("placements", 1)))}
	if not _filtering():
		_open_touched = true
		_toggle_ufolder(key)
		_store_open_keys()
	else:
		_rebuild_rows()


func _toggle_ufolder(key: String) -> void:
	if _open_folders.has(key):
		_open_folders.erase(key)
	else:
		_open_folders[key] = true
	_rebuild_rows()


func _on_ufolder_action(action_id: String) -> void:
	## The selected folder NOW (a press after the selection moved acts on the current one).
	if _ufolder_sel.is_empty() or _folder_busy:
		return
	var sel := _ufolder_sel.duplicate()
	var owner := str(sel["part_id"])
	var id := str(sel["id"])
	var fname := str(sel["name"])
	if owner == "":
		return
	match action_id:
		"rename_folder":
			_ask_folder_name(fname, "Rename %s" % fname, "Rename", func(text: String) -> void:
				if text == fname:
					return
				_folder_busy = true
				var r := await _folder_call(HTTPClient.METHOD_PATCH, owner, id, {"name": text})
				_folder_busy = false
				if not r["ok"]:
					return
				_push_folder_undo("rename folder %s" % text,
					func() -> void:
						await _folder_call(HTTPClient.METHOD_PATCH, owner, id, {"name": fname}),
					func() -> void:
						await _folder_call(HTTPClient.METHOD_PATCH, owner, id, {"name": text})))
		"delete_folder":
			var node := Model.node_at(_resp, Items.owner_path(str(sel["owner_key"])))
			var ids: Array = []
			for f in Model.node_folders(node):
				if _fid(str(f.get("id", ""))) == _fid(id):
					ids = (f.get("occurrence_ids", []) as Array).duplicate()
			_folder_busy = true
			var r := await _folder_call(HTTPClient.METHOD_DELETE, owner, id, null)
			_folder_busy = false
			if not r["ok"]:
				return
			_clear_item_selection()
			_open_folders.erase(str(sel["key"]))
			_set_status("Deleted folder %s; its %d part%s stay%s where they are." % [fname, ids.size(), "" if ids.size() == 1 else "s", "s" if ids.size() == 1 else ""])
			_push_folder_undo("delete folder %s" % fname,
				func() -> void:
					await _make_folder(owner, fname, ids, id),
				func() -> void:
					await _folder_call(HTTPClient.METHOD_DELETE, owner, id, null))
			_rebuild_rows()


func _rebuild_move_bar(row: Dictionary) -> void:
	## "Move to folder": the bar lists this level's folders, New folder, No folder (when it is in one) and Cancel.
	var path: Array = row.get("path", [])
	var node := Model.node_at(_resp, path.slice(0, path.size() - 1))
	var occ := str(row.get("id", ""))
	var here := str(Model.folder_of(node, occ).get("id", ""))
	var choices: Array = []
	for f in Model.node_folders(node):
		if str(f.get("id", "")) != here:
			choices.append(["to:" + str(f.get("id", "")), str(f.get("name", ""))])
	choices.append(["new", "New folder..."])
	if here != "":
		choices.append(["none", "No folder"])
	choices.append(["cancel", "Cancel"])
	for c in choices:
		var b := Button.new()
		b.text = str(c[1])
		b.custom_minimum_size = Vector2(0, ROW_HEIGHT * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", tokens.font_small)
		b.pressed.connect(_on_move_choice.bind(str(c[0]), row))
		_bar_buttons.add_child(b)
	_bar_row = {}
	_bar_uses = ""
	_bar_greyed = ""
	_bar_hint.text = "Move %s to a folder%s" % [str(row.get("name", "")), ("  ·  now in " + str(Model.folder_of(node, occ).get("name", ""))) if here != "" else ""]


func _on_move_choice(choice: String, row: Dictionary) -> void:
	if _move_pick.is_empty() or _move_pick["path"] != row.get("path", []) or _folder_busy:
		return
	var pick := _move_pick.duplicate()
	_move_pick = {}
	var owner := str(pick["owner"])
	var occ := str(pick["id"])
	var path: Array = pick["path"]
	var node := Model.node_at(_resp, path.slice(0, path.size() - 1))
	if choice == "cancel" or owner == "" or node.is_empty():
		_rebuild_bar()
		return
	if choice == "new":
		var src := Model.folder_of(node, occ)
		var src_id := str(src.get("id", ""))
		var src_ids: Array = (src.get("occurrence_ids", []) as Array).duplicate()
		_ask_folder_name("Folder", "New folder for %s" % str(row.get("name", "")), "Create", func(fname: String) -> void:
			await _create_folder(owner, fname, [occ], src_id, src_ids))
		_rebuild_bar()
		return
	var from_f := Model.folder_of(node, occ)
	var from_id := str(from_f.get("id", ""))
	var from_ids: Array = (from_f.get("occurrence_ids", []) as Array).duplicate()
	var to_id := choice.trim_prefix("to:") if choice.begins_with("to:") else ""
	var to_ids: Array = []
	for f in Model.node_folders(node):
		if str(f.get("id", "")) == to_id:
			to_ids = (f.get("occurrence_ids", []) as Array).duplicate()
	if to_id == from_id:
		_rebuild_bar()
		return
	var fname := str(row.get("name", "the part"))
	var do_it := func() -> bool:
		if to_id != "":
			var added: Array = to_ids.duplicate()
			added.append(occ) # (adding a member takes it out of any other folder: spec 15)
			return bool((await _folder_call(HTTPClient.METHOD_PATCH, owner, to_id, {"occurrence_ids": added}))["ok"])
		var kept := from_ids.filter(func(x) -> bool: return str(x) != occ)
		return bool((await _folder_call(HTTPClient.METHOD_PATCH, owner, from_id, {"occurrence_ids": kept}))["ok"])
	var undo_it := func() -> void:
		if from_id != "":
			await _folder_call(HTTPClient.METHOD_PATCH, owner, from_id, {"occurrence_ids": from_ids}) # (back in its old folder, so out of the other)
		else:
			await _folder_call(HTTPClient.METHOD_PATCH, owner, to_id, {"occurrence_ids": to_ids})
	_folder_busy = true
	var ok: bool = await do_it.call()
	_folder_busy = false
	if not ok:
		_rebuild_bar()
		return
	_set_status("Moved %s %s." % [fname, "into a folder" if to_id != "" else "out of its folder"])
	_push_folder_undo("move %s to a folder" % fname, undo_it, func() -> void: await do_it.call())
	_rebuild_bar()


func _occurrence_place(row: Dictionary) -> Dictionary:
	## What a delete's undo needs to put the occurrence back where it was (spec 15): its folder and the sibling that followed it.
	if not _endpoint_active():
		return {}
	var path: Array = row.get("path", [])
	var node := Model.node_at(_resp, path.slice(0, maxi(0, path.size() - 1)))
	var occ := str(row.get("id", ""))
	var out := {}
	var kids := Model.children_of(node)
	for i in kids.size():
		if str(kids[i].get("occurrence_id", "")) == occ and i + 1 < kids.size():
			out["before"] = str(kids[i + 1].get("occurrence_id", ""))
	var folder := Model.folder_of(node, occ)
	if not folder.is_empty():
		out["folder_id"] = str(folder.get("id", ""))
	return out


func _press_feature_action(action_id: String) -> void:
	## C9-4: the feature row selected NOW, not the one the bar was last built for: a press that comes after the selection moved (a refresh, another row) acts on the current one, or on
	## nothing when none is selected.
	if _feature_sel.is_empty():
		return
	_on_feature_action(action_id, _feature_sel.duplicate())


func _on_feature_action(_action_id: String, _sel: Dictionary) -> void:
	## A window acts on the actions its scope adds to a feature row (Scope.feature_actions): the table's Table.
	pass


func _set_bar_hint() -> void:
	var row := _bar_row
	if row.is_empty() or _build_mode():
		return
	var detail := _row_detail(row)
	_bar_hint.text = "%s%s%s%s" % [str(row["name"]), ("  ·  " + detail) if detail != "" else "", ("  ·  " + _bar_uses) if _bar_uses != "" else "", ("  ·  " + _bar_greyed) if _bar_greyed != "" else ""]


func _refresh_bar_uses(row: Dictionary, part_id: String) -> void:
	## B8: a row whose room is open says how many times its Part is placed, as the room console does ("Placed N times: editing it here changes all of them"). The last
	## count for the same row, Part and assembly is kept and shown at once; it is read again only after a tree answer (the placements may have changed) and never on
	## every bar rebuild. A count that could not be read (-1) shows nothing, and is asked for again only after the next tree answer, like any other.
	var manager = _main.get("room_manager") if _main != null else null
	var e = manager.edit_api() if manager != null and manager.has_method("edit_api") else null
	if e == null or _root_part_id == "":
		return
	var path: Array = row.get("path", [])
	var root := _root_part_id
	var key := "%s|%s|%s" % [Model.path_key(path), part_id, root]
	if str(_uses_cache.get("key", "")) == key:
		_bar_uses = RoomConsole.uses_text(int(_uses_cache["count"]))
		_set_bar_hint()
		if bool(_uses_cache["fresh"]):
			return
	else:
		_uses_cache = {}
	var reading := "%s#%d" % [key, _uses_gen]
	if _uses_reading == reading:
		return # (this very count is being read already: its answer fills the bar)
	_uses_reading = reading
	var fresh := _uses_gen != _uses_read_gen # (the document changed since the last read: not from RoomEdit's cached lists; otherwise the cache is the cheap answer)
	_uses_read_gen = _uses_gen
	var count: int = await e.instance_count(root, part_id, fresh)
	if not is_instance_valid(self):
		return
	if _uses_reading == reading:
		_uses_reading = ""
	if reading != "%s#%d" % [key, _uses_gen]:
		if _has_selected and _selected == path:
			call_deferred("_refresh_bar_uses", row, part_id) # (the document changed while this was read: the answer may predate it, so ask again now)
		return
	if not _has_selected or _selected != path or root != _root_part_id or not is_instance_valid(manager) or not manager.is_open_for(part_id):
		return # (the selection, the document or the room moved on while this was read)
	_uses_cache = {"key": key, "count": count, "fresh": true} # (B8.1: an unreadable count, -1, shows nothing and is read again once per tree answer, not on every bar rebuild: _adopt_response ends `fresh`)
	_bar_uses = RoomConsole.uses_text(count)
	_set_bar_hint()


func _bar_label(action: Dictionary, row: Dictionary) -> String:
	if str(action["id"]) != "delete":
		return str(action["label"])
	var occ := str(row.get("id", ""))
	var armed := _delete_armed == occ and Time.get_ticks_msec() < _delete_armed_until_ms
	return delete_label(armed, _delete_mates)


func _on_bar_action(action_id: String, row: Dictionary, room: Dictionary) -> void:
	var owner := str(row.get("parent_part_id", ""))
	var occ := str(row.get("id", ""))
	var label := str(row.get("name", "the part"))
	var path: Array = row.get("path", [])
	match action_id:
		"fix":
			var mates = _main.get("_mates_tool")
			if mates != null and await mates.toggle_fixed_occurrence(owner, occ, label):
				row["fixed"] = mates.group_fixed(owner, occ)
				note_fixed_changed(path, bool(row["fixed"]))
		"mate_origin":
			var mates_o = _main.get("_mates_tool")
			if mates_o != null:
				var made: Dictionary = await mates_o.mate_to_origin(owner, occ, label)
				if bool(made.get("ok", false)):
					_set_status("%s is mated to the origin." % label)
					request_refresh()
				else:
					_set_status("Couldn't mate %s to the origin: %s." % [label, str(made.get("error", ""))])
		"hide":
			scope.set_row_visible(_main, path, scope.row_hidden(_main, path), label)
			_rebuild_rows()
		"sketches":
			var drawn_on: Array = scope.row_nodes(_main, path).filter(WorldSketches.may_show)
			_main.view_modes.show_sketches_of(drawn_on, not drawn_on.any(WorldSketches.shown))
			_rebuild_bar()
		"isolate":
			scope.isolate_row(_main, path, label)
			_rebuild_rows()
		"rename":
			_rename(row)
		"room":
			if not room.is_empty() and _main.get("room_manager") != null:
				_main.room_manager.toggle_room(room["part_id"], room["label"], room["parent_part_id"], room["occurrence_id"])
		"delete":
			_on_delete_pressed(row)
		"move_folder":
			_move_pick = {"path": path, "id": occ, "owner": owner}
			_rebuild_bar()
		"new_folder":
			_new_folder_from(row)
		"frame":
			frame_nodes(scope.row_nodes(_main, path), label)
		_:
			_on_scope_action(action_id, row)


func _on_scope_action(_action_id: String, _row: Dictionary) -> void:
	## A window acts on the actions its scope adds (Scope.extra_actions): the table's Table and Bring.
	pass


func watch_mates(tool) -> void:
	## Live without losing what is open (V-7), and every Fix / Float the tool makes, from wherever (this window's bar, the tablet, an undo or a redo).
	tool.mates_changed.connect(request_refresh)
	tool.document_changed.connect(request_refresh)
	if tool.has_signal("occurrence_fixed_changed"):
		tool.occurrence_fixed_changed.connect(_on_occurrence_fixed)


func _on_occurrence_fixed(owner_part_id: String, occurrence_id: String, fixed: bool) -> void:
	## Every row of that occurrence (a sub-assembly placed twice shows it twice) is marked as the bar's Fix / Float marks it.
	var paths: Array = []
	if not _tree.is_empty():
		for row in Model.index_rows(_tree[0]["children"] as Array).values():
			if str(row.get("id", "")) == occurrence_id and str(row.get("parent_part_id", "")) == owner_part_id:
				paths.append(row["path"])
	if paths.is_empty():
		_mutation_seq += 1 # (not shown here: any read in flight still predates it)
		request_refresh()
		return
	for path in paths:
		note_fixed_changed(path, fixed)


func note_fixed_changed(path: Array, fixed: bool) -> void:
	## A Fix / Float the backend has accepted: shown at once (a pin, or "updating" for a Float until fresh status says what the part is now), any tree read still in
	## flight is made stale (it may predate this), and a fresh read is queued.
	_mutation_seq += 1
	if _endpoint_active():
		Model.set_node_fixed(_resp, path, fixed)
		if not fixed:
			_resp["status_included"] = false # (the floated part's status is not in the answer held any more: if the read that follows fails, _structure_failed settles it)
	var row := Model.find_row(_tree, path)
	if not row.is_empty():
		row["fixed"] = fixed
	_rebuild_rows()
	request_refresh()


func _rename(row: Dictionary) -> void:
	var owner := str(row.get("parent_part_id", ""))
	var occ := str(row.get("id", ""))
	if owner == "" or occ == "" or _main == null:
		return
	var previous := str(row.get("base_name", "")) if bool(row.get("override", false)) else ""
	_main.open_keyboard_for(str(row.get("name", "")), func(text: String) -> void:
		await _apply_rename(row, owner, occ, text.strip_edges(), previous),
		{"mode": "full", "title": "Rename %s" % str(row.get("name", "")), "confirm_label": "Rename"})


func _apply_rename(row: Dictionary, owner: String, occ: String, text: String, previous: String) -> void:
	if text == "" or text == str(row.get("name", "")):
		return
	if not await _set_name_override(owner, occ, text):
		return
	row["base_name"] = text
	row["name"] = text
	row["override"] = true
	row["named"] = true
	var stack = _main.get("command_stack")
	if stack != null:
		stack.push("rename %s" % text,
			func() -> void:
				if await _set_name_override(owner, occ, previous):
					request_refresh(),
			func() -> void:
				if await _set_name_override(owner, occ, text):
					request_refresh(),
			true)
	if _endpoint_active():
		request_refresh() # (the spec's names and groups are worked out from the answer: "Bolt <n>" renumber there)
	else:
		Model.apply_instance_names(_siblings_of(row))
	_rebuild_rows()


func _set_name_override(owner: String, occ: String, text: String) -> bool:
	var result := await _request_json(HTTPClient.METHOD_PATCH, "/parts/%s/occurrences/%s" % [owner, occ], {"name_override": text})
	if not result["ok"]:
		_set_status("Couldn't rename: %s" % result["error"])
	return result["ok"]


func _siblings_of(row: Dictionary) -> Array:
	var path: Array = row.get("path", [])
	if path.size() <= 1:
		return _tree[0]["children"] if not _tree.is_empty() and _tree[0].get("children") != null else []
	var parent := Model.find_row(_tree, path.slice(0, path.size() - 1))
	return parent.get("children", []) if not parent.is_empty() and parent.get("children") != null else []


# --- keeping the tree current without losing your place (B4) -------------------------------------------------------------

var _stale_levels := false


func request_refresh() -> void:
	## A mate, a fix, a move, a delete or a room edit changed the assembly: re-read the open levels in place (what is expanded and what is selected stay),
	## once, shortly after the last change.
	if _tree.is_empty() or not is_inside_tree():
		return
	if not is_open():
		_stale_levels = true
		return
	if _refresh_timer != null:
		return
	_refresh_timer = get_tree().create_timer(REFRESH_DELAY_S)
	_refresh_timer.timeout.connect(func() -> void:
		_refresh_timer = null
		_refresh_levels())


func _on_rooms_changed() -> void:
	_rebuild_rows()
	if scope.room_context: # (the Table scope shows nothing about rooms: opening or closing one changes none of its rows, so it is not re-read from the server)
		request_refresh()


func _refresh_levels() -> void:
	if _tree.is_empty() or _root_part_id == "":
		return
	_stale_levels = false
	if _root_moved():
		mark_stale() # (a refresh of a tree whose root has gone reads the new one whole)
		return
	if _endpoint_active():
		_refresh_token += 1 # (the whole tree is one call: re-read it in place; what is open and selected stays)
		if await _load_endpoint(_refresh_token):
			return
		# the backend turned out not to have the call: the rows already here are re-read a level at a time below
	_note_placements_may_change() # (the fallback has no tree answer: its re-read of the levels is the same moment)
	_levels_token += 1
	var token := _levels_token
	await _refresh_row_level(_tree[0], token)
	if token != _levels_token:
		return
	_rebuild_rows()


func _refresh_row_level(row: Dictionary, token: int) -> void:
	## Re-reads the children of `row` (and of every expanded child below it), merging them into what is there.
	if row.get("children") == null or str(row["resolved_part_id"]) == "":
		return
	var part_id := str(row["resolved_part_id"])
	var result := await _list_occurrences(part_id)
	if token != _levels_token or not result["ok"]:
		return
	row["children"] = Model.merge_children(row["children"], _occurrences_to_rows(result["json"], row.get("path", [])))
	await _load_status(part_id)
	if token != _levels_token:
		return
	await _apply_part_names(row["children"])
	_apply_status(row["children"], part_id)
	for child in row["children"]:
		if bool(child.get("expanded", false)):
			await _refresh_row_level(child, token)
			if token != _levels_token:
				return


static func delete_label(armed: bool, mates: int) -> String:
	## Delete asks twice: the first press turns the button into "Sure?" (naming the Mates that would go with the part), the second does it.
	if not armed:
		return "Delete"
	return "Sure?" if mates == 0 else "Sure? (%d mate%s)" % [mates, "" if mates == 1 else "s"]


func _on_delete_pressed(row: Dictionary) -> void:
	var occ := str(row.get("id", ""))
	var owner := str(row.get("parent_part_id", ""))
	if occ == "" or owner == "" or _main == null or _main.get("room_manager") == null:
		return
	var now := Time.get_ticks_msec()
	if _delete_armed == occ and now < _delete_armed_until_ms:
		_delete_armed = ""
		_delete_mates = 0
		_delete_used = 0
		_main.room_manager.folder_remap = Callable(self, "_fid")
		await _main.room_manager.delete_occurrence(owner, occ, str(row.get("name", "that part")), _occurrence_place(row)) # (D9: its folder and place go with the undo)
		_has_selected = false
		_selected = []
		request_refresh()
		_rebuild_rows()
		return
	_delete_armed = occ
	_delete_armed_until_ms = now + DELETE_CONFIRM_MS
	var armed_until := _delete_armed_until_ms
	_delete_mates = 0
	_delete_used = 0
	_rebuild_rows()
	var e = _main.room_manager.edit_api()
	if e != null:
		var mates: int = await e.mates_naming(owner, occ)
		if not _delete_still_armed(occ, armed_until):
			return # (C7-5: another row was armed, or this press ran out, while the read was out: its answer is not this row's)
		_delete_mates = mates
		var shared: bool = scope.shares_root_part(_main)
		var used := 0
		if Model.kind_of(row) == Model.KIND_NESTED or shared:
			var count_from: String = scope.count_root(_main, _root_part_id) # (C7: a room's tree counts from the WORLD's root: its own Part is placed too)
			used = -1 if count_from == "" else await e.instance_count(count_from, owner, true) # (C7-5: read fresh, the document may have changed; a root not known is a count not known) B3: a nested delete edits the sub-assembly's Part, so every placement of it
			if not _delete_still_armed(occ, armed_until):
				return
		_delete_used = used
		_rebuild_rows()
		var hint := Model.delete_hint(row, _delete_used, shared)
		if hint != "" and _bar_hint != null:
			_bar_hint.text = "%s  ·  %s" % [str(row.get("name", "")), hint]


func _delete_still_armed(occ: String, armed_until: int) -> bool:
	## C7-5: the Delete this read was made for is still the armed one (not disarmed, re-armed, or another row's).
	return is_instance_valid(self) and _delete_armed == occ and _delete_armed_until_ms == armed_until


func _list_occurrences(part_id: String) -> Dictionary:
	return await _get_json("/parts/%s/occurrences" % part_id)


func _get_json(path: String) -> Dictionary:
	return await _request_json(HTTPClient.METHOD_GET, path, null)


var request_hook := Callable() ## tests only: (method, path, body) -> {ok, json, error}, answered instead of the backend


func _request_json(method: int, path: String, body, at_root := false) -> Dictionary:
	## `at_root`: the path is the server's own (`/health`), not under `/document`.
	if request_hook.is_valid():
		return await request_hook.call(method, path, body)
	## Same fresh-HTTPRequest-per-call pattern as appearance_tool.gd/mates_tool.gd's
	## own _api_request - see either for the docstring this mirrors.
	if backend_url.is_empty() or api_key.is_empty(): # the server was switched away while a fetch was still going
		return {"ok": false, "json": null, "code": 0, "error": "no backend configured"}
	var req := HTTPRequest.new()
	add_child(req)
	var headers := BackendSession.headers(api_key, body != null)
	var err := req.request(backend_url + ("" if at_root else API_PREFIX) + path, headers, method, JSON.stringify(body) if body != null else "")
	if err != OK:
		req.queue_free()
		return {"ok": false, "json": null, "code": 0, "error": "request failed to start (error %d)" % err}
	var result: Array = await req.request_completed
	req.queue_free()
	var result_code: int = result[0]
	var response_code: int = result[1]
	var raw: PackedByteArray = result[3]
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "json": null, "code": 0, "error": "network error (result %d)" % result_code}
	var parsed = JSON.parse_string(raw.get_string_from_utf8()) if raw.size() > 0 else null
	var ok: bool = response_code >= 200 and response_code < 300
	return {"ok": ok, "json": (parsed if ok else null), "code": response_code, "detail": (str(parsed.get("detail", "")) if parsed is Dictionary else ""), "error": ("" if ok else str(parsed))}
