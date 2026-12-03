extends SceneTree
## NEEDS A REAL RENDER, not --headless (Xvfb + Mesa llvmpipe). Tree C7: a room's docked tree (scripts/room/room_tree_window.gd) drawn for real beside its console: the context
## strip (name, "in Rover > Mast  +1 more", "Placed 2 times...") above the rows, the rows, and the bottom bar for a selected row. Asserts what the drawn controls carry (the strip's
## lines fit and are not cut off, the rows get a list taller than three rows, the bar is whole), not how it looks. TREE_RENDER_DIR=/some/dir also writes tree_c7_room.png (the tree's own
## panel) and tree_c7_room_selected.png. A Mesa software render of the panel's own viewport, not what the headset shows (how it stands beside the console, whether it is in the keyboard's
## line of sight, and how legible it is at arm's length are the headset check's: docs/status.md).
## Run: xvfb-run -a "$GODOT" --path . --script res://tests/tree_c7_render.gd  (ci_render.sh)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const RoomEdit := preload("res://scripts/room/room_edit.gd")
const RoomRegistry := preload("res://scripts/room/room_registry.gd")
const FakeApi := preload("res://tests/fake_room_api.gd")
const RoomManagerTest := preload("res://tests/room_manager.gd")

var main
var tree


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func node(id: String, part: String, name: String, children: Array, prefix: Array) -> Dictionary:
	return {
		"occurrence_id": id, "path": prefix + [id], "external_ref": null, "ref_part_id": part, "resolved_part_id": part, "part_name": name, "name_override": null,
		"kind": "assembly" if not children.is_empty() else "part", "fixed": false, "hidden": false, "suppressed": false, "color": null,
		"constraint": {"status": "under_constrained", "dof": 2, "rigid_set": null, "broken_mates": 0, "near_mates": 0},
		"feature_count": 0, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": null, "patterns": null, "problems": null, "children": children,
	}


func answer(method: int, path: String, _body) -> Dictionary:
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/S/assembly-tree"):
		return {"ok": true, "json": {
			"part_id": "S", "part_name": "Mast", "kind": "assembly", "feature_count": 0, "status_included": path.contains("status=true"),
			"mates": {"count": 0, "suppressed": 0, "broken": 0, "near": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0},
			"problems": {"missing": 0, "cycles": 0, "broken": 0, "over_constrained": 0, "near": 0},
			"children": [node("k1", "K", "Bolt M4", [], []), node("sub", "T", "Plate group", [node("p1", "P", "Plate", [], ["sub"])], []), node("k2", "K", "Bolt M4", [], [])],
			"truncated": false, "node_count": 4, "max_depth": 32, "max_nodes": 10000, "truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
		}, "error": ""}
	return {"ok": false, "json": null, "code": 404, "error": "404"}


func shoot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var dir := OS.get_environment("TREE_RENDER_DIR")
	if dir == "":
		return
	DirAccess.make_dir_recursive_absolute(dir)
	tree._viewport.get_texture().get_image().save_png("%s/%s.png" % [dir, name])


func clipped(l: Label) -> bool:
	var w: float = l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
	return l.autowrap_mode == TextServer.AUTOWRAP_OFF and w > l.size.x + 1.0


func _initialize() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	RoomRegistry.clear()
	RoomRegistry.set_max_rooms(4)
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main._resolved_part_id = "R"
	var fake := FakeApi.new()
	fake.occurrences = {"R": [fake.row("m1", "M"), fake.row("m2", "M")], "M": [fake.row("s1", "S")], "S": [fake.row("k1", "K"), fake.row("sub", "T"), fake.row("k2", "K")], "T": [fake.row("p1", "P")], "K": [], "P": []}
	fake.names = {"R": "Rover", "M": "Mast", "S": "Sub", "K": "Bolt M4", "T": "Plate group", "P": "Plate"}
	var manager = main.room_manager
	manager.edit = RoomEdit.new(fake)
	manager.configure_backend("http://example.invalid", "k")
	var glb: PackedByteArray = RoomManagerTest.new().glb_for([
		{"pos": Vector3(-200, 0, 0), "size": Vector3(100, 100, 100), "owner": "S", "occ": "k1"},
		{"pos": Vector3(0, 0, 0), "size": Vector3(100, 100, 100), "owner": "T", "occ": "p1"},
		{"pos": Vector3(200, 0, 0), "size": Vector3(100, 100, 100), "owner": "S", "occ": "k2"},
	])
	var room = manager.open_from_bytes(glb, "S", "Mast")
	manager.activate(room)
	await manager.index_room(room)
	for i in 6:
		await process_frame
	room.console.button_named("Tree").pressed.emit()
	tree = room.tree_window
	tree.request_hook = Callable(self, "answer")
	tree.mark_stale()
	for i in 40:
		await process_frame
	await shoot("tree_c7_room")
	var lines: Array = tree.context_lines()
	check("the strip says the room's name, where it sits and how often it is used (%s)" % str(lines), lines[0] == "Mast" and lines[1] == "in Rover > Mast  +1 more" and lines[2].begins_with("Placed 2 times"))
	check("...none of its one-line labels is cut off in the 516 px panel", not clipped(tree._name_label) and not clipped(tree._in_label))
	var list_h: float = tree._rows_scroll.size.y
	check("the list beside the strip and the bar's prompt is %d px tall (%d rows of %d px)" % [int(list_h), int(list_h / (tree.ROW_HEIGHT + tree.ROW_SEPARATION)), int(tree.ROW_HEIGHT)], list_h >= 3.0 * (tree.ROW_HEIGHT + tree.ROW_SEPARATION))
	tree._selected = ["k1"]
	tree._has_selected = true
	tree._rebuild_rows()
	tree._rebuild_bar()
	for i in 8:
		await process_frame
	var list_selected: float = tree._rows_scroll.size.y
	check("with a row selected the bar takes its lines and the list is %d px (%d rows)" % [int(list_selected), int(list_selected / (tree.ROW_HEIGHT + tree.ROW_SEPARATION))], list_selected >= 2.0 * (tree.ROW_HEIGHT + tree.ROW_SEPARATION))
	var widest := 0.0
	for b in tree._bar_buttons.get_children():
		widest = maxf(widest, (b as Button).position.x + (b as Button).size.x)
	check("the bar's buttons fit the panel's width", widest <= tree._bar_buttons.size.x + 1.0 and tree._bar_buttons.get_child_count() == 7) # (D8 added Frame, D9 Move to folder)
	await shoot("tree_c7_room_selected")
	main.queue_free()
	await process_frame
	quit(0)
