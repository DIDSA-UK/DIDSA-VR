extends SceneTree
## Tree C7: the room's docked tree (scripts/room/room_tree_window.gd) in the Room scope of the one occurrence tree component, with its context strip; and the two
## C6 nits addressed to C7 (C6-1: Table and Bring's "nothing of it is in the arena"). Full scene (main.tscn) with a real room manager and room console, a fake
## backend (tests/fake_room_api.gd for the room editor, a hook for the tree's own calls) and a recording stand-in for the mates tool.
##   1. the console's Tree button makes the tree a child of the console, docked at its left, no taller than the console, in the Room scope; pressing it again puts it away
##   2. it is rooted at the room's Part and lists that Part's children; its rows resolve to the ROOM's nodes (never the world's hidden copy of the same Part)
##   3. a press on a row selects the room's node; a pick in the room reveals its row (the row above it opens); a pick in the world marks nothing; its bar has no Room
##   4. Fix / Float PATCHes the room's Part, Rename PATCHes the room's Part, Delete (two presses) deletes from the room's Part; Hide and Isolate are view-only and undoable
##   5. the context strip: the room's name, "in Rover > Mast" for a Part placed once, "in Rover > Mast  +1 more" and the console's "Placed 2 times..." line when placed twice,
##      "the whole assembly" for the world's own Part
##   6. its open rows are remembered per room's Part under the file (key <file>#room:<Part id>, C7-1) and restored for a new window of the same room; a file-less session
##      stores nothing
##   7. closing the room closes its tree
##   8. C6-1: a sub-assembly row with a single part, read one level at a time (children not fetched), greys Table and Bring as "a sub-assembly"; a nested part before the
##      world has been indexed is found by its occurrence id, and after indexing one the index does not find is not taken for another placement's part
## NOT covered: the headset (how the tree stands beside the console, whether it blocks the keyboard's line of sight, the strip's look: the render check's scenario r).
## Run: "$GODOT" --headless --path . --script res://tests/tree_c7.gd  (see tests/README.md)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const Scope := preload("res://scripts/tree/occurrence_tree_scope.gd")
const RoomEdit := preload("res://scripts/room/room_edit.gd")
const RoomRegistry := preload("res://scripts/room/room_registry.gd")
const FakeApi := preload("res://tests/fake_room_api.gd")
const RoomManagerTest := preload("res://tests/room_manager.gd")
const ROOM_KEY := "user://tree_c7.didsa#room:S"

var main
var manager
var fake
var calls: Array = []
var tree_doc := "full" ## which fake document the room's tree answers for


class FakeMates extends "res://scripts/mates_tool.gd":
	var patches: Array = []

	func _api_request(method: int, path: String, body_dict) -> Dictionary:
		if method == HTTPClient.METHOD_PATCH:
			patches.append({"path": path, "body": body_dict})
			return {"ok": true, "code": 200, "json": {}, "error": ""}
		return {"ok": false, "code": 404, "json": {}, "error": "404"}


class SlowEdit extends "res://scripts/room/room_edit.gd":
	func mates_naming(owner_id: String, occurrence_id: String) -> int:
		await Engine.get_main_loop().process_frame
		return await super.mates_naming(owner_id, occurrence_id)


class FakeRows extends Node:
	var nodes: Array = []

	func tree_row_nodes(_path: Array) -> Array:
		return nodes


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func frames(n: int = 3) -> void:
	for i in n:
		await physics_frame
		await process_frame


func until(condition: Callable, seconds: float = 4.0) -> bool:
	var end := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not condition.call() and Time.get_ticks_msec() < end:
		await process_frame
	return condition.call()


func node(id: String, part: String, name: String, children: Array, prefix: Array) -> Dictionary:
	return {
		"occurrence_id": id, "path": prefix + [id], "external_ref": null, "ref_part_id": part, "resolved_part_id": part, "part_name": name, "name_override": null,
		"kind": "assembly" if not children.is_empty() else "part", "fixed": false, "hidden": false, "suppressed": false, "color": null, "constraint": null,
		"feature_count": 0, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": null, "patterns": null, "problems": null, "children": children,
	}


func room_answer(with_status: bool) -> Dictionary:
	# The room's Part S: a bolt k1 and a sub-assembly "sub" (T) holding p1.
	var children := [node("k1", "K", "Bolt", [], []), node("sub", "T", "Plate group", [node("p1", "P", "Plate", [], ["sub"])], [])]
	return {
		"part_id": "S", "part_name": "Mast", "kind": "assembly", "feature_count": 0, "status_included": with_status,
		"mates": {"count": 0, "suppressed": 0, "broken": 0, "near": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0},
		"problems": {"missing": 0, "cycles": 0, "broken": 0, "over_constrained": 0, "near": 0},
		"children": children, "truncated": false, "node_count": 4, "max_depth": 32, "max_nodes": 10000,
		"truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
	}


func answer(method: int, path: String, body) -> Dictionary:
	calls.append({"method": method, "path": path, "body": body})
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/S/assembly-tree"):
		return {"ok": true, "json": room_answer(path.contains("status=true")), "error": ""}
	if method == HTTPClient.METHOD_PATCH:
		return {"ok": true, "json": {}, "error": ""}
	return {"ok": false, "json": null, "code": 404, "detail": "Not Found", "error": "404"}


func bar_texts(win) -> Array:
	return win._bar_buttons.get_children().map(func(b): return (b as Button).text)


func bar_button(win, text: String) -> Button:
	for b in win._bar_buttons.get_children():
		if (b as Button).text == text:
			return b
	return null


func select(win, path: Array) -> void:
	win._selected = path
	win._has_selected = true
	win._rebuild_bar()


func patches_to(path: String) -> Array:
	return calls.filter(func(c): return c["method"] == HTTPClient.METHOD_PATCH and c["path"] == path)


func doc(placements: int) -> void:
	## Rover (R) places Mast (M) `placements` times; Mast places S (the room's Part); S holds K (the bolt, k1) and T (the plate group, sub) which holds P.
	var rows: Array = []
	for i in placements:
		rows.append(fake.row("m%d" % (i + 1), "M"))
	rows.append(fake.row("b0", "B"))
	fake.occurrences = {
		"R": rows,
		"M": [fake.row("s1", "S")],
		"S": [fake.row("k1", "K"), fake.row("sub", "T")],
		"T": [fake.row("p1", "P")],
		"K": [], "P": [], "B": [],
	}
	fake.names = {"R": "Rover", "M": "Mast", "S": "Sub", "K": "Bolt", "T": "Plate group", "P": "Plate", "B": "Base"}
	manager.edit.forget("R")
	manager.edit = RoomEdit.new(fake)


func _initialize() -> void:
	RoomRegistry.clear()
	RoomRegistry.set_max_rooms(4)
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main.get_node("XROrigin3D/XRCamera3D").position = Vector3(0, 1.6, 0)
	main._show_model(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"), "", 0.001)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = "user://tree_c7.didsa"
	main._settings.tree_open_docs = []
	fake = FakeApi.new()
	manager = main.room_manager
	manager.edit = RoomEdit.new(fake)
	manager.configure_backend("http://example.invalid", "k")
	doc(1)
	# the world's own copy of the Part: the same occurrences, under the Rover's paths (the fixture's two bodies)
	var world_box: MeshInstance3D
	var world_cyl: MeshInstance3D
	for p in get_nodes_in_group("grabbable_parts"):
		var occ := str(p.get_meta("occurrence_id", ""))
		p.set_meta("owner_part_id", "S")
		p.set_meta("group_root", "R")
		p.set_meta("group_path", ["m1", "s1", "k1" if occ == "occ_box" else "p1"])
		p.set_meta("group_parts", ["M", "S", "K" if occ == "occ_box" else "P"])
		if occ == "occ_box":
			world_box = p
		else:
			world_cyl = p
	var glb: PackedByteArray = RoomManagerTest.new().glb_for([
		{"pos": Vector3(-200, 0, 0), "size": Vector3(100, 100, 100), "owner": "S", "occ": "k1"},
		{"pos": Vector3(200, 0, 0), "size": Vector3(100, 100, 100), "owner": "T", "occ": "p1"},
	])
	fake.glb = glb
	var room = manager.open_from_bytes(glb, "S", "Sub")
	manager.activate(room)
	await manager.index_room(room)
	await frames(4)
	var console = room.console
	var room_k1: Node3D
	var room_p1: Node3D
	for p in room.parts:
		if str(p.get_meta("occurrence_id", "")) == "k1":
			room_k1 = p
		else:
			room_p1 = p

	# --- 1. the Tree button
	check("1. (setup) the room has a console and its parts are indexed under the room's Part (k1: %s, p1: %s)" % [str(room_k1.get_meta("group_path", [])), str(room_p1.get_meta("group_path", []))], console != null and room_k1.get_meta("group_path", []) == ["k1"] and room_p1.get_meta("group_path", []) == ["sub", "p1"])
	check("1. the console has a Tree button and the room has no tree yet", console.button_named("Tree") != null and room.tree_window == null)
	console.button_named("Tree").pressed.emit()
	var tree = room.tree_window
	check("1. pressing Tree makes the room's tree: a child of the console, open, in the Room scope", tree != null and tree.get_parent() == console and tree.is_open() and tree.scope.kind == Scope.ROOM)
	check("1. ...docked at the console's left, its top edge level with the console's and no taller than it", tree.position.x < 0.0 and absf((tree.position.y + tree.panel_size.y * 0.5) - (console.panel_size.y * 0.5)) < 0.07 and tree.panel_size.y <= console.panel_size.y)
	check("1. ...it shows no grouping switch (the World tree's), and the Room scope neither remembers a room's dim nor offers a Room button", not tree._fold_button.visible and not tree.scope.room_context and not tree.scope.offers_room)
	tree.request_hook = Callable(self, "answer")
	tree.mark_stale()
	var loaded: bool = await until(func() -> bool: return tree._endpoint_active())

	# --- 2. rooted at the room's Part; rows resolve to the room's nodes
	check("2. the tree reads the room's Part (S), not the world's root (%s)" % str(calls.slice(0, 2).map(func(c): return c["path"])), loaded and tree._root_part_id == "S" and calls.any(func(c): return str(c["path"]).begins_with("/parts/S/assembly-tree")) and not calls.any(func(c): return str(c["path"]).begins_with("/parts/R/")))
	tree._open_touched = true
	check("2. ...and lists the root, the bolt and the plate group (%d rows)" % tree.row_count(), tree.row_count() == 3)
	var k1_nodes: Array = tree.scope.row_nodes(main, ["k1"])
	check("2. a row resolves to the room's node, not the world's copy of the same Part", k1_nodes.size() == 1 and k1_nodes[0] == room_k1 and not k1_nodes.has(world_box))
	var sub_nodes: Array = tree.scope.row_nodes(main, ["sub"])
	check("2. ...a sub-assembly row to the room's parts under it, the root row to every part of the room", sub_nodes == [room_p1] and tree.scope.row_nodes(main, []).size() == 2 and not tree.scope.row_nodes(main, []).has(world_cyl))
	var bare := Node3D.new() # (a room's part before its paths are worked out: only the identity the mesh carries)
	bare.set_meta("occurrence_id", "k9")
	bare.set_meta("owner_part_id", "S")
	var other := Node3D.new()
	other.set_meta("occurrence_id", "k9")
	other.set_meta("owner_part_id", "ELSEWHERE")
	check("2. (pure) Scope.room_members: a top-level row of a room not yet indexed is found by its occurrence id and owner, not by the id alone", Scope.room_members([bare, other], "S", 1, ["k9"]) == [bare] and Scope.room_members([bare], "S", 1, ["a", "k9"]).is_empty())
	bare.free()
	other.free()

	# --- 3. selection both ways
	select(tree, ["k1"])
	check("3. the bar for a room row: Fix / Hide / Isolate / Frame / Rename / Move to folder / Delete, with no Room button (D8 added Frame, D9 Move to folder) (%s)" % str(bar_texts(tree)), bar_texts(tree) == ["Fix", "Hide", "Isolate", "Frame", "Rename", "Move to folder", "Delete"])
	tree._on_row_selected(Model.find_row(tree._tree, ["k1"]))
	check("3. a press on a row selects the ROOM's node", main.current_selected_part() == room_k1 and tree._selected == ["k1"])
	main.clear_tree_selection()
	await frames(2)
	check("3. ...and clearing the pick clears the mark", not tree._has_selected)
	var sub_row: Dictionary = Model.find_row(tree._tree, ["sub"])
	check("3. (setup) the plate group starts closed", not bool(sub_row["expanded"]))
	main.get_node("XROrigin3D/RightController").select_external(room_p1, room_p1.global_position)
	var revealed: bool = await until(func() -> bool: return tree._has_selected and tree._selected == ["sub", "p1"])
	await frames(3)
	check("3. a pick in the room reveals its row: the plate group opens and the plate is marked (%s)" % str(tree._selected), revealed and bool(Model.find_row(tree._tree, ["sub"])["expanded"]))
	main.get_node("XROrigin3D/RightController").select_external(world_box, world_box.global_position)
	await frames(3)
	check("3. a pick in the world (its path is another document's: m1/s1/k1) marks nothing in the room's tree", not tree._has_selected)
	var world_tree = main._assembly_tree_window
	check("3. ...and a pick in the room marks nothing in the World tree", (func() -> bool:
		main.get_node("XROrigin3D/RightController").select_external(room_k1, room_k1.global_position)
		return not world_tree._has_selected or world_tree._selected != ["k1"]).call())
	main.clear_tree_selection()

	# --- 4. the bar's actions write to the room's Part
	var mates := FakeMates.new()
	mates.command_stack = main.command_stack
	mates.backend_url = "http://example.invalid"
	mates.api_key = "k"
	main.add_child(mates)
	await process_frame
	mates._other_states["S"] = {"occurrences": {"k1": {"fixed": false}}, "mated": {}}
	main._mates_tool = mates
	select(tree, ["k1"])
	bar_button(tree, "Fix").pressed.emit()
	await frames(4)
	check("4. Fix PATCHes the occurrence on the ROOM's Part (%s)" % str(mates.patches), mates.patches.size() == 1 and mates.patches[0]["path"] == "/parts/S/occurrences/k1" and mates.patches[0]["body"] == {"fixed": true})
	var k1_row: Dictionary = Model.find_row(tree._tree, ["k1"])
	await tree._apply_rename(k1_row, "S", "k1", "Peg", "")
	check("4. Rename PATCHes name_override on the room's Part", patches_to("/parts/S/occurrences/k1").size() == 1 and patches_to("/parts/S/occurrences/k1")[0]["body"] == {"name_override": "Peg"})
	var writes_before := calls.filter(func(c): return c["method"] != HTTPClient.METHOD_GET).size()
	var world_box_shown: bool = world_box.visible # (opening the room hid the world's own copy of its Part: what matters is that nothing here changes it)
	var world_cyl_shown: bool = world_cyl.visible
	select(tree, ["k1"])
	bar_button(tree, "Hide").pressed.emit()
	await frames(2)
	check("4. Hide is view-only: the room's node goes, the world's copy stays, nothing is sent to the backend", not room_k1.visible and world_box.visible == world_box_shown and calls.filter(func(c): return c["method"] != HTTPClient.METHOD_GET).size() == writes_before and main.command_stack.can_undo())
	main.command_stack.undo()
	await frames(1)
	check("4. ...one undo shows it again", room_k1.visible)
	select(tree, ["sub", "p1"])
	bar_button(tree, "Isolate").pressed.emit()
	await frames(2)
	check("4. Isolate keeps only the plate of the ROOM visible (the room's other part hides, the world's parts are not touched)", room_p1.visible and not room_k1.visible and world_box.visible == world_box_shown and world_cyl.visible == world_cyl_shown)
	main.command_stack.undo()
	await frames(1)
	check("4. ...and undoes in one step", room_k1.visible and room_p1.visible)
	# (the high review's finding: a room's Part placed twice, Delete on one of its rows edits both, and the bar must say so)
	doc(2)
	select(tree, ["k1"])
	(tree._bar_buttons.get_children().back() as Button).pressed.emit()
	await until(func() -> bool: return tree._bar_hint.text.contains("placements"))
	check("4. Delete on a row of a room whose Part is placed twice says it edits both placements (%s)" % tree._bar_hint.text, tree._bar_hint.text.contains("edits all 2 placements") and tree._delete_used == 2)
	tree._delete_armed = ""
	doc(1)
	select(tree, ["k1"])
	(tree._bar_buttons.get_children().back() as Button).pressed.emit()
	await frames(6)
	check("4. ...and says nothing when the Part is placed once (%s)" % tree._bar_hint.text, not tree._bar_hint.text.contains("placements") and tree._delete_used == 1)
	tree._delete_armed = ""
	var top_row := {"id": "k1", "path": ["k1"], "parent_part_id": "S"}
	check("4. (pure) a top-level row warns only when its owner is shared, and an unreadable count says so then", Model.delete_warning(top_row, 2) == "" and Model.delete_warning(top_row, 2, true).contains("2 placements") and Model.delete_hint(top_row, -1, true) != "" and Model.delete_hint(top_row, -1) == "")
	select(tree, ["k1"])
	var del: Button = tree._bar_buttons.get_children().back() # (Delete is the bar's last button; its text changes when armed)
	del.pressed.emit()
	await frames(3)
	del = tree._bar_buttons.get_children().back()
	check("4. Delete asks twice (the first press arms it: %s)" % del.text, del.text.begins_with("Sure?") and fake.count(HTTPClient.METHOD_DELETE, "/occurrences/") == 0)
	del.pressed.emit()
	await until(func() -> bool: return fake.count(HTTPClient.METHOD_DELETE, "/occurrences/") > 0)
	check("4. ...the second deletes it from the room's Part (%s)" % str(fake.last(HTTPClient.METHOD_DELETE, "/occurrences/").get("path", "")), fake.last(HTTPClient.METHOD_DELETE, "/occurrences/").get("path", "") == "/document/parts/S/occurrences/k1")
	await frames(6)

	# --- 5. the context strip
	await tree.refresh_context()
	await frames(2)
	var lines: Array = tree.context_lines()
	check("5. the strip names the room, and where its Part is placed once: 'in Rover > Mast' (%s)" % str(lines), lines[0] == "Sub" and lines[1] == "in Rover > Mast" and lines[2] == "")
	doc(2)
	await tree.refresh_context()
	lines = tree.context_lines()
	check("5. a Part placed twice: '+1 more' and the console's own line (%s)" % str(lines), lines[1] == "in Rover > Mast  +1 more" and lines[2].begins_with("Placed 2 times"))
	main.room_manager.edit.forget("R")
	var gen_before: int = tree._context_gen
	var slow = tree.refresh_context() # (not awaited) ...and an older read that finishes after a newer one is dropped
	tree.refresh_context()
	await slow
	await frames(2)
	check("5. two reads in flight: the newer one stands (generation %d -> %d, the line is not blanked)" % [gen_before, tree._context_gen], tree._context_gen == gen_before + 2 and tree.context_lines()[1] == "in Rover > Mast  +1 more")
	var saved_root: String = main._resolved_part_id
	main._resolved_part_id = "S"
	await tree.refresh_context()
	check("5. the world's own Part says 'the whole assembly'", tree.context_lines()[1] == "the whole assembly")
	main._resolved_part_id = saved_root
	doc(1)
	await tree.refresh_context()

	# --- 6. remembered per room's Part
	check("6. the scope's key is the room's Part under the file, and nothing without a file", tree.scope.document_key(main) == "user://tree_c7.didsa#room:S" and (func() -> bool:
		main._opened_native_path = ""
		var none: bool = tree.scope.document_key(main) == ""
		main._opened_native_path = "user://tree_c7.didsa"
		return none).call())
	main._settings.tree_open_docs = []
	tree.mark_stale()
	await until(func() -> bool: return tree._endpoint_active() and tree._doc_key == ROOM_KEY)
	await frames(2)
	tree._open_touched = true
	check("6. (setup) with nothing remembered the plate group is closed", not bool(Model.find_row(tree._tree, ["sub"])["expanded"]))
	await tree._expand_row(Model.find_row(tree._tree, ["sub"]))
	tree._store_open_keys()
	check("6. opening a row stores it under %s (%s), not under the file" % [ROOM_KEY, str(main._settings.tree_open_keys(ROOM_KEY))], main._settings.tree_open_keys(ROOM_KEY) == ["sub"] and main._settings.tree_open_keys("user://tree_c7.didsa") == null)
	tree.queue_free()
	await frames(2)
	console.tree_window = null
	room.tree_window = null
	console.button_named("Tree").pressed.emit()
	var again = room.tree_window
	again.request_hook = Callable(self, "answer")
	again.mark_stale()
	await until(func() -> bool: return again._endpoint_active() and again._doc_key == ROOM_KEY)
	await frames(2)
	check("6. a new tree window for the same room restores what was open (the plate group)", bool(Model.find_row(again._tree, ["sub"])["expanded"]) and again.row_count() == 4)

	# --- 7. closing the room closes its tree
	manager.close_room(room)
	await frames(4)
	check("7. closing the room takes its tree away with its console", not is_instance_valid(again))

	# --- 7b. the C7 nits (C9 took them: 12.8 C7-1 to C7-5)
	doc(1)
	var room2 = manager.open_from_bytes(glb, "S", "Sub")
	manager.activate(room2)
	await manager.index_room(room2)
	await frames(4)
	room2.console.button_named("Tree").pressed.emit()
	var t2 = room2.tree_window
	t2.request_hook = Callable(self, "answer")
	t2.mark_stale()
	await until(func() -> bool: return t2._endpoint_active() and t2._doc_key == ROOM_KEY)
	await frames(2)
	# C7-1: the key carries the file; a Save As moves the room tree's rows with it
	main._settings.tree_open_docs = []
	t2._open_touched = true
	if not bool(Model.find_row(t2._tree, ["sub"])["expanded"]): # (the first window's rows were restored: only open what is closed)
		await t2._expand_row(Model.find_row(t2._tree, ["sub"]))
	t2._store_open_keys()
	check("7b. C7-1: a room's rows are stored under <file>#room:<Part> (%s); another file with the same Part id has its own" % str(main._settings.tree_open_keys(ROOM_KEY)), main._settings.tree_open_keys(ROOM_KEY) == ["sub"] and t2.scope.key_for_document("user://other.didsa") == "user://other.didsa#room:S" and t2.scope.key_for_document("") == "")
	main._opened_native_path = "user://tree_c7_b.didsa"
	manager.note_document_changed("user://tree_c7.didsa")
	check("7b. C7-1: Save As carries the open room tree's rows to the new file's key (%s)" % str(main._settings.tree_open_keys("user://tree_c7_b.didsa#room:S")), main._settings.tree_open_keys("user://tree_c7_b.didsa#room:S") == ["sub"] and t2._doc_key == "user://tree_c7_b.didsa#room:S")
	main._opened_native_path = "user://tree_c7.didsa"
	t2._doc_key = ROOM_KEY
	# (C9's review) a feature added on the table reaches an open room tree too, not only the table's own
	var edits_before: int = t2._edit_gen("K")
	main.design_table.part_edited.emit("K")
	check("7b. a part edited on the design table reaches the room tree, which marks the lists read for that Part out of date (X11, C9-3: per Part; edits %d -> %d)" % [edits_before, t2._edit_gen("K")], t2._edit_gen("K") == edits_before + 1)
	# C7-2: docked on the first open only
	check("7b. C7-2: the first open docked the tree at the console's left", t2.position.x < 0.0)
	t2.transform = Transform3D(Basis(), Vector3(1.0, 2.0, 3.0))
	t2.toggle()
	t2.toggle()
	check("7b. C7-2: put away and brought back, a tree carried elsewhere stays where it was put (%s)" % str(t2.position), t2.is_open() and t2.position.is_equal_approx(Vector3(1.0, 2.0, 3.0)))
	# H-5 (device check, 3 Dec): carried by its handle, the tree no longer follows the console; a docked tree is put away by minimise too
	room2.minimise()
	check("7b. H-5: minimising the room closes a docked, open tree (not left open and grippable while hidden)", not t2.is_open())
	room2.restore()
	check("7b. H-5: restoring the room opens it again", t2.is_open())
	check("7b. H-5: before it is carried the tree follows the console", not t2.detached and not t2.top_level and t2.get_parent() == room2.console)
	t2._item_sel = {"key": "h5-probe"} # stands for a selected mate row: carrying the tree must not clear it
	var carried_at: Vector3 = t2.global_position
	t2.handle.grabbed.emit(main.get_node("XROrigin3D/RightController"))
	check("7b. H-5: grabbed by its handle, the tree is detached in place, still the console's child, its selection kept (%s -> %s)" % [str(carried_at), str(t2.global_position)], t2.detached and t2.top_level and t2.get_parent() == room2.console and t2.global_position.is_equal_approx(carried_at) and t2._item_sel.get("key", "") == "h5-probe")
	t2._item_sel = {}
	room2.console.position += Vector3(0.5, 0.0, 0.0)
	check("7b. H-5: moving the console now leaves the carried tree where it is", t2.global_position.is_equal_approx(carried_at))
	room2.set_box(room2.volume.xform.translated(Vector3(0.5, 0.0, 0.0)), room2.volume.half + Vector3(0.5, 0.0, 0.0))
	check("7b. H-5: a wall dragged (the box's centre moves) leaves the carried tree where it is", t2.global_position.is_equal_approx(carried_at))
	room2.move_box(room2.volume.xform.translated(Vector3(0.0, 0.0, 1.0)))
	check("7b. H-5: carrying the whole room carries the tree with it (%s)" % str(t2.global_position), t2.global_position.is_equal_approx(carried_at + Vector3(0.0, 0.0, 1.0)))
	carried_at = t2.global_position
	room2.console.button_named("Tree").pressed.emit()
	room2.console.button_named("Tree").pressed.emit()
	check("7b. H-5: the console's Tree button still puts it away and brings it back, in its place", t2.is_open() and t2.global_position.is_equal_approx(carried_at))
	room2.minimise()
	check("7b. H-5: minimising the room puts the carried tree away with the console", not t2.is_open())
	room2.restore()
	check("7b. H-5: restoring the room brings the carried tree back, in its place", t2.is_open() and t2.global_position.is_equal_approx(carried_at))
	room2.minimise()
	var home: Transform3D = room2._restore["xform"]
	room2.bring_to(home.translated(Vector3(3.0, 0.0, 0.0))) # (3 m along, clear of the test's other room)
	check("7b. H-5: Bring to me on a minimised room brings the carried tree with it, open (%s)" % str(t2.global_position), not room2.minimised and t2.is_open() and t2.global_position.is_equal_approx(carried_at + Vector3(3.0, 0.0, 0.0)))
	# C7-3: the placements are read fresh only after the document changed
	await t2.refresh_context()
	var reads_before: int = fake.count(HTTPClient.METHOD_GET, "/occurrences")
	await t2.refresh_context()
	await t2.refresh_context()
	check("7b. C7-3: the strip read again with nothing changed asks the backend for nothing more (%d reads)" % (fake.count(HTTPClient.METHOD_GET, "/occurrences") - reads_before), fake.count(HTTPClient.METHOD_GET, "/occurrences") == reads_before)
	t2._note_placements_may_change()
	await t2.refresh_context()
	check("7b. C7-3: ...and a tree answer (the document may have changed) reads them fresh (%d reads)" % (fake.count(HTTPClient.METHOD_GET, "/occurrences") - reads_before), fake.count(HTTPClient.METHOD_GET, "/occurrences") > reads_before)
	# C7-4: a failed read on the way makes "the first placement" unknown
	var order := RoomEdit.new(fake)
	fake.occurrences = {"R": [fake.row("b0", "B"), fake.row("m1", "M")], "M": [fake.row("s1", "S")], "S": [], "B": []}
	fake.unreadable = []
	var chain: Array = await order.first_placement("R", "S")
	check("7b. C7-4: with every read answered the first placement is 'Rover > Mast' (%s)" % str(chain), chain == ["Rover", "Mast"])
	fake.unreadable = ["B"]
	order = RoomEdit.new(fake)
	chain = await order.first_placement("R", "S")
	check("7b. C7-4: with a branch before it unreadable it is unknown, not the one found after it (%s)" % str(chain), chain.is_empty())
	fake.unreadable = []
	doc(2)
	# C7-5: Delete's answers belong to the row that was armed; the count is read fresh; a root not known is a count not known
	manager.edit = SlowEdit.new(fake) # (its reads take a frame, so there is a moment to disarm in)
	select(t2, ["k1"])
	(t2._bar_buttons.get_children().back() as Button).pressed.emit()
	t2._delete_armed = "" # (disarmed, or another row armed, while the reads are out)
	await frames(8)
	check("7b. C7-5: a disarmed Delete takes none of its late answers (mates %d, placements %d)" % [t2._delete_mates, t2._delete_used], t2._delete_mates == 0 and t2._delete_used == 0)
	select(t2, ["k1"])
	(t2._bar_buttons.get_children().back() as Button).pressed.emit()
	await until(func() -> bool: return t2._delete_used == 2)
	manager.edit = RoomEdit.new(fake)
	check("7b. C7-5: ...and the one still armed reads its placements (%d)" % t2._delete_used, t2._delete_used == 2)
	t2._delete_armed = ""
	var saved_root2: String = main._resolved_part_id
	check("7b. C7-5: a room whose Part is the world's own root shares it with nothing", (func() -> bool:
		main._resolved_part_id = "S"
		var own: bool = not t2.scope.shares_root_part(main)
		main._resolved_part_id = saved_root2
		return own).call() and t2.scope.shares_root_part(main))
	check("7b. C7-5: a world root that is not known is a count that is not known, not the room's own Part", Scope.for_room(room2).count_root(null, "S") == "" and Scope.for_room(room2).shares_root_part(null) and t2.scope.count_root(main, "S") == "R")
	manager.close_room(room2)
	await frames(4)

	# --- 8. C6-1
	var table = main.design_table
	var sub_row2 := {"id": "s1", "path": ["s1"], "name": "Sub", "children": null, "resolved_part_id": "SUB", "missing": false}
	world_box.set_meta("group_path", ["s1", "occ_box"])
	world_box.set_meta("group_parts", ["SUB", "PART_BOX"])
	world_box.set_meta("group_root", "R")
	world_cyl.set_meta("group_path", ["other", "occ_cyl"])
	world_cyl.set_meta("group_parts", ["OTHER", "PART_CYL"])
	world_cyl.set_meta("group_root", "R")
	table.open()
	var scope := Scope.for_table(table)
	var actions: Array = scope.extra_actions(main, sub_row2)
	check("8. a closed sub-assembly with ONE part, children not fetched (the per-level fallback): Table and Bring say 'a sub-assembly', not 'nothing of it is in the arena' (%s)" % str(actions[1]["why"]), not actions[0]["enabled"] and str(actions[1]["why"]) == "a sub-assembly: take one of its parts")
	var kind_actions: Array = Scope.table_actions({"id": "s1", "path": ["s1"], "node_kind": "assembly", "children": null}, {"node": false, "members": 0})
	check("8. (pure) a row of the sub-assembly kind says so whatever the world holds", str(kind_actions[1]["why"]) == "a sub-assembly: take one of its parts")
	var plain: Array = Scope.table_actions({"id": "p", "path": ["p"], "children": null}, {"node": false, "members": 0})
	check("8. (pure) a part row with nothing in the arena still says so", str(plain[1]["why"]) == "nothing of it is in the arena")
	# a nested part before the world has been indexed
	for p in [world_box, world_cyl]:
		for key in ["group_path", "group_parts", "group_root"]:
			p.remove_meta(key)
	world_box.set_meta("owner_part_id", "SUB")
	var nested_row := {"id": "occ_box", "path": ["s1", "occ_box"], "name": "Box", "children": null, "resolved_part_id": "PART_BOX", "missing": false}
	check("8. a nested part before the world is indexed is found by its occurrence id (before C6 it was)", scope.table_node(main, ["s1", "occ_box"]) == world_box and scope.extra_actions(main, nested_row)[0]["enabled"])
	world_box.set_meta("group_path", ["s1", "occ_box"])
	world_box.set_meta("group_parts", ["SUB", "PART_BOX"])
	world_box.set_meta("group_root", "R")
	check("8. ...but once the world is indexed, a path the index does not find is not another placement's part with the same id", scope.table_node(main, ["zz", "occ_box"]) == null and scope.table_node(main, ["s1", "occ_box"]) == world_box)
	table.close()
	quit()
