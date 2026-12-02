extends SceneTree
## Tree D8 (docs/assembly-tree-overhaul-scope.md 14.6, on main in DIDSA-CAD; VR T3: R3 and R7 of docs/feature-tree-review-2026-11-11.md): the level folders' items, laser hover
## both ways, the leader line and Frame.
##   1. pure (occurrence_tree_items.gd): keys, the items from the listings (spec 14's names and fields), the placement paths, the leader rule, Frame's spot (and inside a room)
##   2. a nested level's Mates folder reads its listing once, and a sub-assembly placed twice shares it; a broken mate is red; a new tree answer reads it once more
##   3. `:mates` finds the fetched mates and the hint says how many levels are not read yet
##   4. a late listing for another document is dropped
##   5. a mate row lights the SECOND placement's parts only (the one whose row was pressed); a pattern row lights its copies there
##   6. the bar: Delete (two presses) on the scope's own level; Room on another level
##   7. laser hover: a row lights its parts and clears, without selecting; a part marks a collapsed row's ancestor without opening anything; off while a grip is held
##   8. the leader line: made for a far selection, not for a near one, gone after 2 s
##   9. Frame moves the rig: the target in front, within the distance; the comfort pulse; the World window comes along
## NOT covered: the headset (how the light, the line and Frame look and feel; whether the pulse is comfortable); a real laser on a row (Godot's mouse_entered from the
## laser surface is not driven here: hover_row is called as the signal would); a live backend (the answers are the test's).
## Run: "$GODOT" --headless --path . --script res://tests/tree_d8.gd  (see tests/README.md)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const Items := preload("res://scripts/tree/occurrence_tree_items.gd")
const RoomVolume := preload("res://scripts/room/room_volume.gd")


class FakeRooms extends Node:
	signal rooms_changed
	var toggled: Array = []
	func is_open_for(_p) -> bool: return false
	func is_placing_for(_p) -> bool: return false
	func open_part_ids() -> Array: return []
	func toggle_room(a, b, c = "", d = "") -> void: toggled.append([a, b, c, d])


var main
var world
var box: MeshInstance3D
var cyl: MeshInstance3D
var box2: MeshInstance3D
var cyl2: MeshInstance3D
var copy2: MeshInstance3D
var calls: Array = []
var mate_calls: Array = []
var gate_patterns := false
var root_mates: Array = [{"id": "rm1", "type": "coincident", "status": "ok", "references": [{"occurrence_id": "s1/occ_box", "subshape_ref": {"shape_type": "face", "body_id": "b", "index": 0}}, {"occurrence_id": "s2/occ_box", "subshape_ref": {"shape_type": "face", "body_id": "b", "index": 0}}]}]
signal release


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


func wait_ms(ms: int) -> void:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		await process_frame


func counts(n: int, broken: int = 0) -> Dictionary:
	return {"count": n, "suppressed": 0, "broken": broken, "near": 0, "held": 0, "lost": 0}


func node(id: String, part: String, name: String, children: Array, prefix: Array, mates = null, patterns = null) -> Dictionary:
	return {
		"occurrence_id": id, "path": prefix + [id], "external_ref": null, "ref_part_id": part, "resolved_part_id": part, "part_name": name, "name_override": null,
		"kind": "assembly" if not children.is_empty() else "part", "fixed": false, "hidden": false, "suppressed": false, "color": null, "constraint": null,
		"feature_count": 0, "placements": 2, "cycle": false, "truncated": false, "status_failed": false, "mates": mates, "patterns": patterns, "problems": null, "children": children,
	}


func sub(id: String) -> Dictionary:
	return node(id, "SUB", "Sub", [node("occ_box", "PART_BOX", "Box", [], [id]), node("occ_cyl", "PART_CYL", "Cylinder", [], [id])], [], counts(1, 1), {"count": 1, "suppressed": 0})


func tree_answer(with_status: bool) -> Dictionary:
	return {
		"part_id": "R", "part_name": "Rig", "kind": "assembly", "feature_count": 0, "status_included": with_status,
		"mates": counts(root_mates.size()), "patterns": {"count": 0, "suppressed": 0},
		"problems": {"missing": 0, "cycles": 0, "broken": 0, "over_constrained": 0, "near": 0},
		"children": [sub("s1"), sub("s2")], "truncated": false, "node_count": 7, "max_depth": 32, "max_nodes": 10000,
		"truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
	}


func answer(method: int, path: String, _body) -> Dictionary:
	calls.append(path)
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/R/assembly-tree"):
		return {"ok": true, "json": tree_answer(path.contains("status=true")), "error": ""}
	if path == "/parts/SUB/mates":
		return {"ok": true, "json": [{"id": "m1", "type": "coincident", "status": "broken", "suppressed": false, "held": false, "lost_references": [],
			"references": [{"occurrence_id": "occ_box", "subshape_ref": {"shape_type": "face", "body_id": "b", "index": 0}}, {"occurrence_id": "occ_cyl", "subshape_ref": {"shape_type": "face", "body_id": "b", "index": 0}}]}], "error": ""}
	if path == "/parts/SUB/component-patterns":
		if gate_patterns:
			await release
		return {"ok": true, "json": [{"id": "p1", "pattern_type": "linear", "suppressed": false}], "error": ""}
	if path == "/parts/R/mates":
		return {"ok": true, "json": root_mates.duplicate(true), "error": ""}
	return {"ok": false, "json": null, "code": 404, "detail": "Not Found", "error": "404"}


func mates_answer(method: int, path: String, _body) -> Dictionary:
	mate_calls.append("%d %s" % [method, path])
	if method == HTTPClient.METHOD_DELETE and path == "/parts/R/mates/rm1":
		root_mates = []
		return {"ok": true, "code": 204, "json": null, "error": ""}
	if method == HTTPClient.METHOD_GET and path == "/parts/R/mates":
		return {"ok": true, "code": 200, "json": root_mates.duplicate(true), "error": ""}
	return {"ok": true, "code": 200, "json": {}, "error": ""}


func reads(path: String) -> int:
	return calls.filter(func(c): return str(c) == path).size()


func desc_of(key: String) -> Dictionary:
	for d in world._descs:
		if d.has("srow") and str(d["srow"]["key"]) == key:
			return d
	return {}


func row_of(path: Array) -> Dictionary:
	return Model.find_row(world._tree, path)


func open_row(path: Array) -> void:
	var row := row_of(path)
	if not row.is_empty() and not bool(row["expanded"]):
		await world._expand_row(row)


func tag(n: MeshInstance3D, path: Array, owner: String) -> void:
	n.set_meta("occurrence_id", str(path.back()))
	n.set_meta("owner_part_id", owner)
	n.set_meta("group_root", "R")
	n.set_meta("group_path", path)
	n.set_meta("group_parts", ["SUB", "PART_BOX"])


func bar_labels() -> Array:
	return world._bar_buttons.get_children().filter(func(b): return not b.is_queued_for_deletion()).map(func(b): return str(b.text))


func press_bar(label: String) -> void:
	for b in world._bar_buttons.get_children():
		if not b.is_queued_for_deletion() and str(b.text) == label:
			b.pressed.emit()
			return


func _initialize() -> void:
	# --- 1. pure
	check("1. folder keys: `s1#mates` is s1's Mates folder, `#patterns` the root's Patterns folder", Items.folder_what("s1#mates") == "mates" and Items.folder_owner("s1#mates") == "s1" and Items.folder_what("#patterns") == "patterns" and Items.folder_owner("#patterns") == "" and Items.folder_what("s1") == "")
	check("1. item keys: `a/b#mates#item:m3` -> its folder and id", Items.item_folder("a/b#mates#item:m3") == "a/b#mates" and Items.item_id("a/b#mates#item:m3") == "m3")
	var items := Items.mate_items([
		{"id": "a", "type": "coincident", "status": "ok"},
		{"id": "b", "type": "coincident", "status": "broken", "lost_references": ["references[0].subshape_ref"]},
		{"id": "c", "type": "distance", "status": "broken", "held": true},
		{"id": "d", "type": "coincident", "status": "near", "suppressed": true, "references": [{"midplane": {}}, {"occurrence_id": "x"}]},
	])
	check("1. mate items: spec 14's labels (Coincident 1, Coincident 2, Distance 1, Symmetric 1) (%s)" % str(items.map(func(i): return i["label"])), items.map(func(i): return i["label"]) == ["Coincident 1", "Coincident 2", "Distance 1", "Symmetric 1"])
	check("1. ...and states: none, lost (lost_references not empty), held (amber even when broken), near (%s)" % str(items.map(func(i): return Model.item_state(i))), items.map(func(i): return Model.item_state(i)) == ["none", "lost", "held", "near"])
	check("1. pattern items: Linear 1, Circular 1, Linear 2", Items.pattern_items([{"id": "1", "pattern_type": "linear"}, {"id": "2", "pattern_type": "circular"}, {"id": "3", "pattern_type": "linear", "suppressed": true}]).map(func(i): return i["label"]) == ["Linear 1", "Circular 1", "Linear 2"])
	check("1. a reference `outer/inner` under the placement [s2] is the path [s2, outer, inner]; the level's own content ('') is the placement", Items.ref_path(["s2"], "outer/inner") == ["s2", "outer", "inner"] and Items.ref_path(["s2"], "") == ["s2"])
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	check("1. the leader rule: a part 1 m in front needs none; 4 m in front, or 1 m behind or to the side, needs one",
		not Items.needs_leader(head, Vector3(0, 1.6, -1)) and Items.needs_leader(head, Vector3(0, 1.6, -4)) and Items.needs_leader(head, Vector3(0, 1.6, 1)) and Items.needs_leader(head, Vector3(1, 1.6, 0)))
	var spot := Items.frame_spot(AABB(Vector3(9.9, 1.4, -0.1), Vector3(0.2, 0.2, 0.2)), head)
	check("1. Frame's spot: on the line from you to the part, at least %.1f m from it, at your eye height, facing it (%s)" % [Items.FRAME_MIN_M, str(spot)],
		absf(float(spot["distance"]) - Items.FRAME_MIN_M) < 0.01 and absf((spot["position"] as Vector3).y - 1.6) < 0.001 and (spot["position"] as Vector3).x < 10.0 and absf(float(spot["yaw"]) - atan2(-1.0, 0.0)) < 0.01)
	var room := RoomVolume.make(Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 0)), Vector3(3, 3, 3))
	var in_room := Items.frame_spot(AABB(Vector3(1.0, 1.0, -0.5), Vector3(4, 4, 4)), Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 6)), room)
	check("1. ...inside a room the spot stays inside its walls (%s)" % str(in_room["position"]), room.contains(in_room["position"]))
	var unread_resp := tree_answer(false)
	Model.normalise_tree(unread_resp)
	check("1. levels with mates not read: the root and SUB (counted once for two placements), 1 once SUB is read", Items.unfetched_levels(unread_resp, {}) == 2 and Items.unfetched_levels(unread_resp, {"SUB": true}) == 1)
	check("1. the item bar: Frame and Delete on the scope's level, Frame and Room on another, Frame alone for a pattern",
		Items.item_actions(true, true, {"has_nodes": true}).map(func(a): return a["id"]) == ["frame", "delete_mate"]
		and Items.item_actions(false, true, {"has_nodes": true, "room_text": "Room"}).map(func(a): return a["id"]) == ["frame", "item_room"]
		and Items.item_actions(false, false, {"has_nodes": false}).map(func(a): return [a["id"], a["enabled"]]) == [["frame", false]])

	# --- the scene: the fixture's box and cylinder are s1's; copies of them are s2's (10 m off to the right), and a pattern copy of s2's box
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	var cam: XRCamera3D = main.get_node("XROrigin3D/XRCamera3D")
	cam.position = Vector3(0, 1.6, 0)
	main._show_model(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"), "", 0.001)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = "user://Rig.didsa"
	main._settings.tree_open_docs = []
	for p in get_nodes_in_group("grabbable_parts"):
		if str(p.get_meta("occurrence_id", "")) == "occ_box":
			box = p
		else:
			cyl = p
	box2 = box.duplicate()
	cyl2 = cyl.duplicate()
	copy2 = box.duplicate()
	for n in [box2, cyl2, copy2]:
		box.get_parent().add_child(n)
	tag(box, ["s1", "occ_box"], "SUB")
	tag(cyl, ["s1", "occ_cyl"], "SUB")
	tag(box2, ["s2", "occ_box"], "SUB")
	tag(cyl2, ["s2", "occ_cyl"], "SUB")
	tag(copy2, ["s2", "occ_box#pattern:p1:1"], "SUB")
	var mm := Basis.IDENTITY.scaled(Vector3.ONE * 0.001) # (the fixture's meshes are in millimetres)
	box.global_transform = Transform3D(mm, Vector3(0, 1.45, -1))
	cyl.global_transform = Transform3D(mm, Vector3(0.3, 1.45, -1))
	box2.global_transform = Transform3D(mm, Vector3(10, 1.45, 0))
	cyl2.global_transform = Transform3D(mm, Vector3(10.3, 1.45, 0))
	copy2.global_transform = Transform3D(mm, Vector3(10.6, 1.45, 0))
	main._mates_tool.request_hook = Callable(self, "mates_answer")
	main._mates_tool.backend_url = "http://example.invalid"
	main._mates_tool.api_key = "k"
	world = main._assembly_tree_window
	world.request_hook = Callable(self, "answer")
	world.backend_url = "http://example.invalid"
	world.api_key = "k"
	world.mark_stale()
	world.open()
	var loaded: bool = await until(func() -> bool: return world._endpoint_active() and world._tree.size() > 0 and not world._stale and bool(world._resp.get("status_included", false)))
	check("(setup) the World tree has loaded", loaded)
	await open_row(["s1"])
	await open_row(["s2"])
	await frames(2)

	# --- 2. a nested level's Mates folder
	check("2. an open sub-assembly lists its Mates and Patterns folders, closed", not desc_of("s1#mates").is_empty() and not bool(desc_of("s1#mates")["srow"]["open"]) and not desc_of("s1#patterns").is_empty())
	world._toggle_folder("s1#mates")
	await until(func() -> bool: return not desc_of("s1#mates#item:m1").is_empty())
	check("2. opening s1's Mates folder reads SUB's listing once and lists its mate under it (%d read)" % reads("/parts/SUB/mates"), reads("/parts/SUB/mates") == 1 and not desc_of("s1#mates#item:m1").is_empty())
	world._toggle_folder("s2#mates")
	await frames(3)
	check("2. ...the second placement's folder shares the read: still one read, its own item row s2#mates#item:m1 (%d)" % reads("/parts/SUB/mates"), reads("/parts/SUB/mates") == 1 and not desc_of("s2#mates#item:m1").is_empty())
	var m1: Dictionary = desc_of("s2#mates#item:m1")["srow"]
	check("2. ...the broken mate reads 'Coincident 1', state broken (red) (%s, %s)" % [str(m1["label"]), str(m1["state"])], str(m1["label"]) == "Coincident 1" and str(m1["state"]) == "broken" and Model.state_level("broken") == "error")
	check("2. ...folder keys are open keys: stored with the document's open rows", world._spec_open_keys().has("s1#mates") and world._spec_open_keys().has("s2#mates"))

	# --- 3. :mates
	world.set_query(":mates")
	await frames(2)
	check("3. `:mates` finds the fetched mates (both placements' item rows) (%d)" % world._match_count, world._match_count == 2 and not desc_of("s1#mates#item:m1").is_empty())
	check("3. ...and says the root's mates are not read yet (%s)" % world._query_hint.text, world._query_hint.text.contains("mates of 1 level are not read yet"))
	world.clear_query()
	await frames(2)

	# --- 4. a late listing for another document
	gate_patterns = true
	world._toggle_folder("s2#patterns")
	await frames(2)
	check("4. (setup) the Patterns listing is being read", reads("/parts/SUB/component-patterns") == 1)
	world.document_replaced()
	gate_patterns = false
	release.emit()
	await frames(3)
	check("4. its answer, landing after another document replaced this one, is dropped (nothing kept for SUB's patterns)", not world._items.has("SUB|patterns"))
	world.mark_stale() # (the same document read again: it is what is open)
	await until(func() -> bool: return world._endpoint_active() and not world._stale and bool(world._resp.get("status_included", false)))
	await open_row(["s1"])
	await open_row(["s2"])
	world._toggle_folder("s2#mates")
	world._toggle_folder("s2#patterns")
	world._toggle_folder("#mates")
	await until(func() -> bool: return not desc_of("s2#patterns#item:p1").is_empty() and not desc_of("#mates#item:rm1").is_empty())
	check("4. ...opened again, the listing is read again and lists Linear 1 (%s)" % str(desc_of("s2#patterns#item:p1").get("srow", {}).get("label", "")), str(desc_of("s2#patterns#item:p1").get("srow", {}).get("label", "")) == "Linear 1")
	var mate_reads := reads("/parts/SUB/mates")
	world.request_refresh()
	await until(func() -> bool: return reads("/parts/SUB/mates") > mate_reads, 3.0)
	await frames(4)
	check("2. a new tree answer reads the open folder's listing once more (%d -> %d)" % [mate_reads, reads("/parts/SUB/mates")], reads("/parts/SUB/mates") == mate_reads + 1)

	# --- 5. a mate row lights the second placement's parts only
	world._on_item_pressed(desc_of("s2#mates#item:m1"))
	await frames(2)
	var lit_parts: Array = main._mates_tool.mate_highlight_entries().map(func(e): return e["part"])
	check("5. the mate row under s2 lights s2's box and cylinder, not s1's (%d entries)" % lit_parts.size(), lit_parts.size() == 2 and lit_parts.has(box2) and lit_parts.has(cyl2) and not lit_parts.has(box) and not lit_parts.has(cyl))
	check("5. ...it is the selection: no occurrence row is selected, the row is pressed", not world._has_selected and str(world._item_sel.get("key", "")) == "s2#mates#item:m1")
	main._mates_tool.refresh_mates("R")
	await frames(2)
	check("5. ...a re-read of the root's mates does not put it out (it is not one of them)", main._mates_tool.mate_highlight_entries().size() == 2)
	world._on_item_pressed(desc_of("s2#patterns#item:p1"))
	await frames(2)
	check("5. a pattern row lights its copies at that placement (the copy only) and puts the mate out", world._cues.lit_nodes("select") == [copy2] and main._mates_tool.mate_highlight_entries().is_empty())

	# --- 6. the bar
	var rooms := FakeRooms.new()
	var real_rooms = main.room_manager
	main.room_manager = rooms
	world._on_item_pressed(desc_of("s2#mates#item:m1"))
	await frames(2)
	check("6. a mate on another level: Frame and Room (%s)" % str(bar_labels()), bar_labels() == ["Frame", "Room"])
	press_bar("Room")
	check("6. ...Room opens that level's room (SUB, placed as s2 in R) (%s)" % str(rooms.toggled), rooms.toggled.size() == 1 and rooms.toggled[0][0] == "SUB" and rooms.toggled[0][2] == "R" and rooms.toggled[0][3] == "s2")
	main.room_manager = real_rooms
	rooms.free()
	world._on_item_pressed(desc_of("#mates#item:rm1"))
	await frames(2)
	check("6. a mate on the scope's own level (the root): Frame and Delete (%s)" % str(bar_labels()), bar_labels() == ["Frame", "Delete"])
	press_bar("Delete")
	await frames(2)
	check("6. ...the first press only asks (Sure?), nothing sent (%s)" % str(bar_labels()), bar_labels() == ["Frame", "Sure?"] and not mate_calls.any(func(c): return str(c).begins_with("%d " % HTTPClient.METHOD_DELETE)))
	press_bar("Sure?")
	await until(func() -> bool: return mate_calls.has("%d /parts/R/mates/rm1" % HTTPClient.METHOD_DELETE))
	await frames(4)
	check("6. ...the second deletes it on the root Part (%s)" % str(mate_calls), mate_calls.has("%d /parts/R/mates/rm1" % HTTPClient.METHOD_DELETE) and world._item_sel.is_empty())

	# --- 7. laser hover
	world.hover_row("r:s1/occ_box")
	await wait_ms(150)
	check("7. the laser on a part row lights that part (light only)", world.hover_lit() == [box])
	check("7. ...and selects nothing", not world._has_selected and world._item_sel.is_empty() and main._mates_tool.mate_highlight_entries().is_empty())
	world.hover_row("f:s1#mates")
	await wait_ms(150)
	var folder_lit: Array = world.hover_lit()
	check("7. the laser on s1's Mates folder lights the parts its mates reach, at s1 (%d)" % folder_lit.size(), folder_lit.size() == 2 and folder_lit.has(box) and folder_lit.has(cyl))
	world.hover_row("")
	await wait_ms(150)
	check("7. ...leaving the row clears the light", world.hover_lit().is_empty())
	var right: Node = main.get_node("XROrigin3D/RightController")
	row_of(["s2"])["expanded"] = false
	world._rebuild_rows()
	var scroll_before: int = world._rows_scroll.scroll_vertical
	world._on_hand_aim(cyl2, right)
	await wait_ms(150)
	check("7. the laser on a part inside the collapsed s2 marks s2's row (%s)" % world.hover_mark(), world.hover_mark() == "r:s2")
	check("7. ...and opens, scrolls and selects nothing", not bool(row_of(["s2"])["expanded"]) and world._rows_scroll.scroll_vertical == scroll_before and not world._has_selected)
	world._on_hand_aim(null, right)
	await wait_ms(150)
	check("7. ...the mark goes with the laser", world.hover_mark() == "")
	var dummy := Node3D.new() # (not a real part: the controller carries what it holds)
	right.held_node = dummy
	world.hover_row("r:s1/occ_cyl")
	await wait_ms(150)
	check("7. while a grip holds something, a row hover lights nothing", world.hover_lit().is_empty())
	right.held_node = null
	dummy.free()
	right.mates_tool_active = true
	world._on_hand_aim(cyl, right)
	await wait_ms(150)
	check("7. ...nor while a tool owns the laser does a part mark its row", world.hover_mark() == "")
	right.mates_tool_active = false
	var applied: int = world.hover_applies
	for i in 10:
		world.hover_row("r:s1/occ_box" if i % 2 == 0 else "r:s1/occ_cyl")
	var burst: int = world.hover_applies - applied
	await wait_ms(150)
	check("7. a burst of hovers is throttled: at most one acted on at once, the last one after (%d at once)" % burst, burst <= 1 and world.hover_lit() == [cyl])
	world.hover_row("")
	await wait_ms(150)
	# (review fixes)
	for l in world._pool:
		if world._desc_id(l.get_meta("desc", {})) == "r:s1/occ_box":
			world._on_line_hover(l, true) # (the laser enters the row, as mouse_entered would)
	await wait_ms(150)
	check("7. (setup) entering a row through its line lights it", world.hover_lit() == [box])
	world._laser_was_on_panel = true # (the laser was on the panel; the next frame finds it gone, as when it slides off the edge)
	await frames(2)
	await wait_ms(150)
	check("7. the laser sliding off the panel's edge (no row sees it go) puts the light out", world.hover_lit().is_empty())
	check("7. ...and no line still counts as under the laser (a return onto the same row is an entry again)", world._pool.all(func(l): return str(l.get_meta("hover_id", "")) == ""))
	var line: HBoxContainer = null
	var other := -1
	for l in world._pool:
		if world._desc_id(l.get_meta("desc", {})) == "r:s1/occ_box":
			line = l
	for i in world._descs.size():
		if world._desc_id(world._descs[i]) == "r:s1/occ_cyl":
			other = i
	world._on_line_hover(line, true)
	await wait_ms(150)
	world._bind_line(line, other) # (a scroll or a refresh re-binds the line under the resting laser)
	await wait_ms(150)
	check("7. a line re-bound under the laser lights the row now under it", world.hover_lit() == [cyl])
	world._on_line_hover(line, false)
	await wait_ms(150)
	check("7. ...and leaving it puts that out (nothing stays lit)", world.hover_lit().is_empty())
	world._rebuild_rows()
	world.hover_row("r:s1/occ_box")
	await wait_ms(150)
	var overlay: MeshInstance3D = box.get_children().filter(func(c): return str(c.name).begins_with("TreeLight"))[0]
	check("7. the light is clipped like the part (the section plane, the sketch window, the room walls: tree_light_clip shader, the part's room slot)",
		(overlay.material_override as ShaderMaterial).shader == preload("res://shaders/tree_light_clip.gdshader") and overlay.has_meta("highlight_kind"))
	world.hover_row("")
	await wait_ms(150)
	var left: Node = main.get_node("XROrigin3D/LeftController")
	world._on_hand_aim(cyl, right)
	world._on_hand_aim(box, left)
	await wait_ms(150)
	world._on_hand_aim(null, left)
	await wait_ms(150)
	check("7. one hand sweeping off a part does not clear the other hand's mark (%s)" % world.hover_mark(), world.hover_mark() == "r:s1/occ_cyl")
	world._on_hand_aim(null, right)
	row_of(["s2"])["expanded"] = false
	world._rebuild_rows()
	world._on_hand_aim(cyl2, right)
	await wait_ms(150)
	row_of(["s2"])["expanded"] = true
	world._rebuild_rows()
	check("7. the rows changing under a resting laser move the band to the row listed now (%s)" % world.hover_mark(), world.hover_mark() == "r:s2/occ_cyl")
	world._on_hand_aim(null, right)
	await wait_ms(150)
	row_of(["s2"])["expanded"] = false
	world._rebuild_rows()

	# --- 8. the leader line
	world._cues.hide_leader()
	var drawn: int = world._cues.leader_count
	world._on_row_selected(row_of(["s1", "occ_box"]))
	await frames(2)
	check("8. a selection 1 m in front draws no leader line", world._cues.leader_count == drawn)
	world._on_row_selected(row_of(["s1", "occ_box"])) # (clears)
	row_of(["s2"])["expanded"] = true
	world._rebuild_rows()
	world._on_row_selected(row_of(["s2", "occ_cyl"]))
	await frames(2)
	var ends: Array = world._cues.leader_ends
	check("8. a selection 10 m away draws one, from the row's edge to the part (%s)" % str(ends), world._cues.leader_count == drawn + 1 and world._cues.leader_visible()
		and (ends[1] as Vector3).distance_to(cyl2.global_transform * cyl2.get_aabb().get_center()) < 0.01 and (ends[0] as Vector3).distance_to(world.global_position) < 0.5)
	world._cues.advance(1.0)
	check("8. ...still there after 1 s", world._cues.leader_visible())
	world._cues.advance(1.1)
	check("8. ...gone after 2 s", not world._cues.leader_visible())

	# --- 9. Frame
	var rig: Node3D = main.get_node("XROrigin3D")
	var window_from_head: Transform3D = cam.global_transform.affine_inverse() * world.global_transform
	var target: Vector3 = cyl2.global_transform * cyl2.get_aabb().get_center()
	check("9. (setup) the target starts far off to the right", cam.global_position.distance_to(target) > 5.0)
	var framed: bool = world.frame_nodes([cyl2], "Cylinder")
	var to_target: Vector3 = target - cam.global_position
	var flat := Vector2(to_target.x, to_target.z)
	var fwd := -cam.global_transform.basis.z
	check("9. Frame moves the rig: the target is in front (%.3f) and within the distance (%.2f m)" % [Vector2(fwd.x, fwd.z).normalized().dot(flat.normalized()), flat.length()],
		framed and Vector2(fwd.x, fwd.z).normalized().dot(flat.normalized()) > 0.99 and flat.length() >= Items.FRAME_MIN_M - 0.01 and flat.length() <= 1.5)
	check("9. ...the eye height is kept (%.3f)" % cam.global_position.y, absf(cam.global_position.y - 1.6) < 0.001)
	check("9. ...with the comfort vignette's pulse (%.2f)" % world._cues.vignette_strength(), world._cues.vignette_strength() > 0.9)
	check("9. ...and the World window comes along (it keeps its place in front of you)", (cam.global_transform.affine_inverse() * world.global_transform).origin.distance_to(window_from_head.origin) < 0.001)
	world._cues.advance(0.5)
	check("9. ...the pulse fades", world._cues.vignette_strength() < 0.01)
	check("9. Frame with nothing on screen says so and moves nothing", not world.frame_nodes([], "Nothing"))

	# --- review fix: closing a tree puts out only its own mate light
	row_of(["s2"])["expanded"] = true
	world._rebuild_rows()
	world._on_item_pressed(desc_of("s2#mates#item:m1"))
	await frames(2)
	var table_tree = main.design_table.tree
	table_tree._on_closed()
	check("10. closing another tree leaves this tree's mate light on", main._mates_tool.mate_highlight_entries().size() == 2)
	world.close()
	await frames(2)
	check("10. closing this tree puts it out and ends the item selection", main._mates_tool.mate_highlight_entries().is_empty() and world._item_sel.is_empty())
	var pressed_items := 0
	for l in world._pool:
		var dd: Dictionary = l.get_meta("desc", {})
		if not dd.is_empty() and str(dd["kind"]) == "item" and (l.get_child(2) as Button).button_pressed:
			pressed_items += 1
	check("10. ...its row is drawn plain again (not pressed when the tree opens next)", pressed_items == 0 and not desc_of("s2#mates#item:m1").is_empty())
	check("10. ...and no line keeps a hover from before the close", world._pool.all(func(l): return str(l.get_meta("hover_id", "")) == ""))

	main.queue_free()
	await frames(2)
	quit()
