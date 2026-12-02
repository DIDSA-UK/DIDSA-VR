extends RefCounted
## What an occurrence tree is a tree OF (C6, docs/feature-tree-review-2026-11-11.md R1): the Part at its root, the world nodes a row stands for, and the
## actions its bottom bar adds to the ones every tree has (Model.actions_for). The view (occurrence_tree_view.gd) is one component; a window gives it a scope.
##
##   World        the Assembly Tree window: root main.current_root_part_id(), nodes RoomRegistry.world_parts (main.tree_row_nodes), adds Room; it remembers
##                its open rows per document (spec section 12) and dims what is outside an open room (B8).
##   Table PARTS  the design table's PARTS tab: the world's root and nodes, adds Table and Bring (and keeps Room and Delete: the review's B5). It neither
##                remembers rows (the world tree owns the document's entry: two windows writing one entry would undo each other) nor shows room context
##                (as before C6).
##   Room         C7: the room's own Part (room.part_id) as the root and the room's parts (RoomRegistry.parts_in_room: never the world's hidden copy), docked beside the
##                room's console. Fix / Float, Rename and Delete write to the room's Part (the tree's rows say which Part owns them: `parent_part_id`); Hide and Isolate
##                are view-only. It remembers its open rows per room's Part (key `room:<Part id>`), shows no room context (it is inside one) and offers no Room button.
##
## The parts of a scope that need no scene are static and pure (table_actions), tested in tests/tree_c6.gd.

const GroupIndex := preload("res://scripts/group_index.gd")
const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const RoomRegistry := preload("res://scripts/room/room_registry.gd")

const WORLD := "world"
const TABLE := "table"
const ROOM := "room"

var kind := WORLD
var offers_room := true ## the bar's Room / Close room (Model.actions_for's room_text)
var room_context := true ## rows outside an open room are dimmed, the inside ones wear the rail (B8)
var remembers_rows := true ## the open rows are stored and restored per document (B7)
var table ## design_table.gd, for the Table scope
var room ## room.gd, for the Room scope
var index_builds := 0 ## how many times room_below_index walked the world (a test reads it: once per rebuild, not once per row)


static func world() -> RefCounted:
	return load("res://scripts/tree/occurrence_tree_scope.gd").new()


static func for_table(p_table) -> RefCounted:
	var s = load("res://scripts/tree/occurrence_tree_scope.gd").new()
	s.kind = TABLE
	s.table = p_table
	s.room_context = false
	s.remembers_rows = false
	return s


static func for_room(p_room) -> RefCounted:
	var s = load("res://scripts/tree/occurrence_tree_scope.gd").new()
	s.kind = ROOM
	s.room = p_room
	s.offers_room = false # (a room inside a room: not built, docs/assembly-tree-overhaul-scope.md C7 "Left for later")
	s.room_context = false # (this tree IS the room: nothing is outside it to dim)
	return s


func bar_prompt() -> String:
	## The bar's line while no row is selected.
	if kind == ROOM:
		return "Select a row to Fix, Hide, Isolate, Rename or Delete it. Fix, Rename and Delete change the room's assembly."
	if kind == TABLE:
		return "Select a part to put it on the table or bring it to you; or to Fix, Hide, Isolate, Rename or Delete it."
	return "Select a row to Fix, Hide, Isolate, Rename or Delete it."


# --- the world this scope's rows stand for --------------------------------------------------------------------------------------------------------------------

func root_part_id(main) -> String:
	if kind == ROOM:
		return str(room.part_id) if is_instance_valid(room) else ""
	return str(main.current_root_part_id()) if main != null and main.has_method("current_root_part_id") else ""


func shares_root_part(main = null) -> bool:
	## Is the tree's root Part placed elsewhere too (a room's Part is, in the world)? Then a delete from a top-level row edits every placement of it, as a nested one does.
	## (C7-5: not a room opened on the world's own root Part, which is placed nowhere else; the world's root unknown counts as shared, so the check is made, not skipped.)
	if kind != ROOM:
		return false
	var world_root := str(main.current_root_part_id()) if main != null and main.has_method("current_root_part_id") else ""
	return world_root == "" or not is_instance_valid(room) or str(room.part_id) != world_root


func count_root(main, own_root: String) -> String:
	## The Part to count placements from: the world's root for a room's tree (how often its Part, and the sub-assemblies in it, are placed), the tree's own otherwise.
	## "" for a room's tree when the world's root is not known: the count is unknown then (C7-5: it used to fall back to the room's own Part and count 0).
	if kind == ROOM:
		return str(main.current_root_part_id()) if main != null and main.has_method("current_root_part_id") else ""
	return own_root


func document_key(main) -> String:
	## What the open rows are remembered under (the view's _document_key): the document's file path for the World tree, "" when it has none (nothing is stored);
	## a room's tree uses the room's Part under the document's path (C7-1: `<file>#room:<Part id>`, so two files with the same Part id do not share open rows and a Save As can
	## move them), and likewise stores nothing in a session with no file.
	return key_for_document(str(main.tree_document_key()) if main != null and main.has_method("tree_document_key") else "")


func document_name(main) -> String:
	## The `document_name` input of spec 3 (the root row's "Rover <Part 1>"): given only for a tree rooted at the document's root Part, so not for a room's tree (rooted at the
	## room's Part, which keeps its own name). "" = none.
	if kind == ROOM:
		return ""
	return str(main.tree_document_name()) if main != null and main.has_method("tree_document_name") else ""


func key_for_document(doc: String) -> String:
	## The key this scope's rows are remembered under for the document `doc` (a file path; "" = none).
	if doc == "":
		return ""
	if kind == ROOM:
		return "" if not is_instance_valid(room) else "%s#room:%s" % [doc, str(room.part_id)]
	return doc


func owns_node(node: Node) -> bool:
	## Does a selected world node belong to the tree this scope draws? The World tree's rows are the world's parts, a room's tree's its own room's: a pick in another
	## room (its paths are that room's) must not mark or open rows here.
	if node == null:
		return true
	if kind == ROOM:
		return is_instance_valid(room) and int(node.get_meta("room_id", 0)) == room.get_instance_id()
	return not node.has_meta("room_id")


func _room_scene_tree(main) -> SceneTree:
	if is_instance_valid(room) and room.is_inside_tree():
		return room.get_tree()
	return main.get_tree() if main != null and main.is_inside_tree() else null


func row_nodes(main, path: Array) -> Array:
	## The parts a row stands for (its own node, every part under a sub-assembly, the whole scope for the root): the world's, or for a room's tree the room's own
	## (never the world's hidden copy of the same Part).
	if kind == ROOM:
		var tree := _room_scene_tree(main)
		if tree == null or not is_instance_valid(room):
			return []
		return room_members(RoomRegistry.parts_in_room(tree, room.get_instance_id()), str(room.part_id), room.get_instance_id(), path)
	return main.tree_row_nodes(path) if main != null and main.has_method("tree_row_nodes") else []


static func room_members(nodes: Array, root: String, room_id: int, path: Array) -> Array:
	## Pure: main.tree_row_nodes's rule for a room's nodes. A row's own node, every part under a sub-assembly, every part of the room for the root; a room that was
	## not indexed into paths yet answers a top-level row by its occurrence id (unique among the room Part's own parts).
	var live: Array = nodes.filter(func(n) -> bool: return is_instance_valid(n))
	if path.is_empty():
		return live
	var members := GroupIndex.members_of(live, root, path, room_id)
	if not members.is_empty():
		return members
	if path.size() == 1:
		return live.filter(func(n) -> bool: return not n.has_meta("group_path") and str(n.get_meta("occurrence_id", "")) == str(path[0]) and str(n.get_meta("owner_part_id", "")) == root)
	return []


func select_row(main, path: Array, label: String) -> Dictionary:
	if kind == ROOM:
		return main.select_tree_members(path, row_nodes(main, path), label) if main != null and main.has_method("select_tree_members") else {"ok": false, "kind": "none", "count": 0}
	return main.select_tree_row(path, label) if main != null and main.has_method("select_tree_row") else {"ok": false, "kind": "none", "count": 0}


func row_hidden(main, path: Array) -> bool:
	if kind == ROOM:
		var nodes := row_nodes(main, path)
		return not nodes.is_empty() and nodes.all(func(n: Node3D) -> bool: return not n.visible)
	return main != null and main.has_method("tree_row_hidden") and main.tree_row_hidden(path)


func set_row_visible(main, path: Array, vis: bool, label: String) -> void:
	## View-only (owner, 11 Nov): never the backend's `hidden` flag, never saved.
	if kind == ROOM:
		if main != null and main.has_method("set_tree_members_visible"):
			main.set_tree_members_visible(row_nodes(main, path), vis, label)
	elif main != null and main.has_method("set_tree_row_visible"):
		main.set_tree_row_visible(path, vis, label)


func isolate_row(main, path: Array, label: String) -> void:
	if kind == ROOM:
		var tree := _room_scene_tree(main)
		if tree != null and is_instance_valid(room) and main != null and main.has_method("isolate_tree_members"):
			main.isolate_tree_members(row_nodes(main, path), RoomRegistry.parts_in_room(tree, room.get_instance_id()), label)
	elif main != null and main.has_method("isolate_tree_row"):
		main.isolate_tree_row(path, label)


func room_below_index(main, root: String, room_parts: Array) -> Dictionary:
	## C6 (10.8 VR leftover 1): which rows have a placement of an open room's Part BELOW them, read once from the world's own nodes (each leaf carries the Parts its
	## path resolves to, group_index.gd `group_parts`), so it is known for a closed row whose children were never fetched. {parts, known: {row key: true} (a leaf
	## of the world lies under that row), below: {row key: true}}. One walk over the world per call (nodes x depth); the view asks once per rebuild.
	index_builds += 1
	var known := {}
	var below := {}
	for n in row_nodes(main, []):
		if not is_instance_valid(n) or not n.has_meta("group_path") or not n.has_meta("group_parts") or str(n.get_meta("group_root", "")) != root:
			continue
		var p: Array = n.get_meta("group_path")
		var parts: Array = n.get_meta("group_parts")
		var deepest := -1 # (the deepest place on the leaf's path that resolves to a room's Part: every row above that place has the room below it)
		for i in parts.size():
			if room_parts.has(str(parts[i])):
				deepest = i
		known[""] = true # (the root row: every leaf is below it)
		if deepest >= 0:
			below[""] = true
		for k in range(1, p.size() + 1):
			var key := Model.path_key(p.slice(0, k))
			known[key] = true
			if deepest >= k:
				below[key] = true
	return {"parts": room_parts.duplicate(), "known": known, "below": below}


static func room_below_in(index: Dictionary, path: Array) -> int:
	## From room_below_index: 1 = a room's Part is below the row at `path`, 0 = no, -1 = the world cannot say (nothing of the row is on screen with a path: not
	## indexed, left out of the mesh, suppressed).
	var key := Model.path_key(path)
	if (index.get("below", {}) as Dictionary).has(key):
		return 1
	return 0 if (index.get("known", {}) as Dictionary).has(key) else -1


# --- Table / Bring (the Table scope) --------------------------------------------------------------------------------------------------------------------------

func extra_actions(main, row: Dictionary) -> Array:
	## The actions this scope puts in front of the shared ones, [{id, label, enabled, why}] as Model.actions_for.
	if kind != TABLE:
		return []
	var path: Array = row.get("path", [])
	var members := row_nodes(main, path) if not path.is_empty() else [] # (read once: the world is walked for it, and this runs on every bar rebuild)
	var hidden := not members.is_empty() and members.all(func(n) -> bool: return is_instance_valid(n) and not n.visible)
	var deeper := members.any(func(n) -> bool: return is_instance_valid(n) and GroupIndex.path_of(n).size() > path.size())
	return table_actions(row, {
		"assembly": deeper, # (C6-1: a body of the world sits below the row; the row's own kind is read in table_actions)
		"node": table_node(main, path, members) != null,
		"on_table": on_table(path),
		"members": members.size(),
		"hidden": hidden,
		"open": table != null and bool(table.get("_open")),
	})


static func table_actions(row: Dictionary, ctx: Dictionary) -> Array:
	## Pure. `ctx`: {node: bool (one body of its own in the arena that can be taken), on_table: bool (it is the part on the table now), members: int (world parts
	## under the row), assembly: bool (the row is a sub-assembly: its kind says so, or a body sits below it), hidden: bool (every one of them is hidden), open: bool
	## (the table is open)}. Table and Bring work on one part with geometry; a greyed one says why.
	var path: Array = row.get("path", [])
	var why := ""
	if path.is_empty() or str(row.get("id", "")) == "":
		why = "the assembly itself can't be taken"
	elif bool(ctx.get("on_table", false)):
		why = "it is on the table"
	elif bool(row.get("missing", false)):
		why = "its file is missing"
	elif bool(ctx.get("hidden", false)):
		why = "it is hidden: show it first"
	elif not bool(ctx.get("node", false)):
		var children = row.get("children")
		var sub: bool = str(row.get("node_kind", "")) == "assembly" or bool(ctx.get("assembly", false)) or int(ctx.get("members", 0)) > 1 or (children is Array and not (children as Array).is_empty())
		why = "a sub-assembly: take one of its parts" if sub else "nothing of it is in the arena"
	var table_why := why if why != "" or bool(ctx.get("open", true)) else "open the table first"
	return [
		{"id": "table", "label": "Table", "enabled": table_why == "", "why": table_why},
		{"id": "bring", "label": "Bring", "enabled": why == "", "why": why},
	]


func feature_actions(main, owner_row: Dictionary) -> Array:
	## C9: what the bar of a selected FEATURE row offers, [{id, label, enabled, why}] as extra_actions. Features are read-only in the tree; only the Table scope has an
	## action: Table, which puts the feature's part on the table and selects the feature in the BUILD tab (VR's analogue of the flat app's Edit in context).
	if kind != TABLE:
		return []
	var path: Array = owner_row.get("path", [])
	var members := row_nodes(main, path) if not path.is_empty() else []
	var deeper := members.any(func(n) -> bool: return is_instance_valid(n) and GroupIndex.path_of(n).size() > path.size())
	var seated = table.get("seated") if table != null else null
	return [feature_table_action(owner_row, {
		"assembly": deeper,
		"node": table_node(main, path, members) != null,
		"members": members.size(),
		"hidden": not members.is_empty() and members.all(func(n) -> bool: return is_instance_valid(n) and not n.visible),
		"open": table != null and bool(table.get("_open")),
		"same_part_on_table": on_table_part(str(owner_row.get("resolved_part_id", ""))),
		"table_busy": seated != null and is_instance_valid(seated),
	})]


static func feature_table_action(owner_row: Dictionary, ctx: Dictionary) -> Dictionary:
	## Pure. The Table button of a feature row: enabled when the table already holds this very Part (it only selects the feature) or when the part can be seated (the rules
	## of table_actions for the owning row, on_table aside); greyed with the reason otherwise. `ctx` is table_actions's plus same_part_on_table and table_busy (another part is on it).
	if bool(ctx.get("same_part_on_table", false)):
		return {"id": "table", "label": "Table", "enabled": true, "why": ""}
	if bool(ctx.get("table_busy", false)):
		return {"id": "table", "label": "Table", "enabled": false, "why": "the table holds another part: lift it off first"}
	var plain := ctx.duplicate()
	plain["on_table"] = false
	return table_actions(owner_row, plain)[0]


func on_table_part(part_id: String) -> bool:
	## Is the Part (a definition, not a placement) the one on the table now? The editor knows which Part it resolved for the seated node.
	if table == null or part_id == "":
		return false
	var seated = table.get("seated")
	var editor = table.get("editor")
	return seated != null and is_instance_valid(seated) and editor != null and str(editor.get("part_id")) == part_id


func table_node(main, path: Array, row_members = null) -> Node3D:
	## The one arena part a row stands for that can be taken to the table or brought (visible, not held, not in a room, not already on the table), found by PATH
	## (a part inside the second placement of a sub-assembly is not the one inside the first). A world without paths (not indexed yet) falls back to the occurrence
	## id, which is unique only among the root's own parts.
	if table == null or path.is_empty():
		return null
	var nodes: Array = row_members if row_members is Array else row_nodes(main, path) # (a caller that already read the row's nodes passes them: no second walk of the world)
	var exact: Array = nodes.filter(func(n) -> bool: return is_instance_valid(n) and n is MeshInstance3D and n.has_meta("group_path") and GroupIndex.path_of(n) == path and _takeable(n))
	if exact.size() == 1:
		return exact[0]
	if not exact.is_empty():
		return null
	var any_indexed := nodes.any(func(n) -> bool: return is_instance_valid(n) and n.has_meta("group_path"))
	if path.size() == 1 and not any_indexed:
		return table.node_for_occurrence(str(path[0]))
	if path.size() > 1 and not world_indexed(main):
		return table.node_for_occurrence(str(path.back())) # (C6-1: a nested part before the world has been indexed into paths; before C6 the occurrence id alone found it)
	return null


func world_indexed(main) -> bool:
	## Has the world been indexed into paths at all (group_index.gd)? A nested row's occurrence id stands for its part only while nothing has paths: after that a
	## row the index does not find is a part that is not on screen, and another placement's part with the same id must not be taken for it.
	return row_nodes(main, []).any(func(n) -> bool: return is_instance_valid(n) and n.has_meta("group_path"))


func on_table(path: Array) -> bool:
	var seated = table.get("seated") if table != null else null
	if seated == null or not is_instance_valid(seated) or path.is_empty():
		return false
	if seated.has_meta("group_path"):
		return GroupIndex.path_of(seated) == path
	return path.size() == 1 and str(seated.get_meta("occurrence_id", "")) == str(path[0])


static func _takeable(n: Node3D) -> bool:
	return n.visible and not n.has_meta("on_table") and not n.has_meta("room_id") and not n.get_meta("held", false)
