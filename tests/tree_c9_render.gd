extends SceneTree
## NEEDS A REAL RENDER, not --headless (Xvfb + Mesa llvmpipe). Tree C9: the design table's PARTS tab with a part opened to its features (spec section 7, read-only) and a feature row
## selected, so the bar offers Table. Asserts what the drawn controls carry (the feature rows are drawn one level under the part's row with their names whole, the bar's Table button is
## whole and fits the panel), not how it looks. TREE_RENDER_DIR=/some/dir also writes tree_c9_features.png (the tree's own panel). A Mesa software render of the panel's own viewport,
## not what the headset shows (how the rows read at arm's length is the headset check's: docs/status.md).
## Run: xvfb-run -a "$GODOT" --path . --script res://tests/tree_c9_render.gd  (ci_render.sh)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")

var main
var tree


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func node(id: String, part: String, name: String, children: Array, prefix: Array, features: int) -> Dictionary:
	return {
		"occurrence_id": id, "path": prefix + [id], "external_ref": null, "ref_part_id": part, "resolved_part_id": part, "part_name": name, "name_override": null,
		"kind": "assembly" if not children.is_empty() else "part", "fixed": false, "hidden": false, "suppressed": false, "color": null,
		"constraint": {"status": "under_constrained", "dof": 2, "rigid_set": null, "broken_mates": 0, "near_mates": 0},
		"feature_count": features, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": null, "patterns": null, "problems": null, "children": children,
	}


func answer(method: int, path: String, _body) -> Dictionary:
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/R/assembly-tree"):
		return {"ok": true, "json": {
			"part_id": "R", "part_name": "Rig", "kind": "assembly", "feature_count": 0, "status_included": path.contains("status=true"),
			"mates": {"count": 0, "suppressed": 0, "broken": 0, "near": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0},
			"problems": {"missing": 0, "cycles": 0, "broken": 0, "over_constrained": 0, "near": 0},
			"children": [node("p1", "BRACKET", "Bracket with a long name", [], [], 5), node("p2", "PIN", "Pin", [], [], 1)],
			"truncated": false, "node_count": 3, "max_depth": 32, "max_nodes": 10000, "truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
		}, "error": ""}
	if method == HTTPClient.METHOD_GET and path == "/parts/BRACKET/features":
		return {"ok": true, "json": [{"id": "a", "type": "sketch"}, {"id": "b", "type": "extrude"}, {"id": "c", "type": "fillet"}, {"id": "d", "type": "chamfer"}, {"id": "e", "type": "shell"}], "error": ""}
	return {"ok": false, "json": null, "code": 404, "error": "404"}


func shoot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var dir := OS.get_environment("TREE_RENDER_DIR")
	if dir == "":
		return
	DirAccess.make_dir_recursive_absolute(dir)
	tree._viewport.get_texture().get_image().save_png("%s/%s.png" % [dir, name])


func _initialize() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = ""
	tree = main.design_table.tree
	tree.request_hook = Callable(self, "answer")
	tree.backend_url = "http://example.invalid"
	tree.api_key = "k"
	main.design_table.open()
	for i in 40:
		await process_frame
	tree._open_touched = true
	await tree._expand_row(Model.find_row(tree._tree, ["p1"]))
	for i in 20:
		await process_frame
	var d: Dictionary = {}
	for dd in tree._descs:
		if str(dd["kind"]) == "feature" and str(dd["srow"]["key"]) == "p1#feature:b":
			d = dd
	tree._on_feature_pressed(d)
	for i in 12:
		await process_frame
	await shoot("tree_c9_features")
	var feature_lines: Array = tree.visible_lines().filter(func(l): return str((l as Control).get_meta("desc", {}).get("kind", "")) == "feature")
	check("five feature rows are drawn under the bracket (%d)" % feature_lines.size(), feature_lines.size() == 5)
	var names_whole := true
	for l in feature_lines:
		var b: Button = l.get_child(2)
		names_whole = names_whole and b.visible and b.size.x > 100.0 and b.text != "" and b.icon != null
	check("...each with its icon and a name button wide enough to read (names %s)" % str(feature_lines.map(func(l): return (l.get_child(2) as Button).text)), names_whole)
	var arrow_x: float = (feature_lines[0].get_child(0) as Control).custom_minimum_size.x
	var part_x := 0.0
	for l in tree.visible_lines():
		var dd: Dictionary = l.get_meta("desc", {})
		if not dd.is_empty() and str(dd["kind"]) == "row" and str((dd["row"] as Dictionary).get("id", "")) == "p1":
			part_x = (l.get_child(0) as Control).custom_minimum_size.x
	check("the feature rows are indented one level under the part's row (%d px against %d px)" % [int(arrow_x), int(part_x)], arrow_x > part_x)
	var table_button: Button = tree._bar_buttons.get_child(0) if tree._bar_buttons.get_child_count() > 0 else null
	check("the bar offers Table, whole and inside the panel's width, and the hint names the feature and its part (%s)" % tree._bar_hint.text, table_button != null and table_button.text == "Table" and table_button.size.x > 40.0 and table_button.position.x + table_button.size.x <= tree._bar_buttons.size.x + 1.0 and tree._bar_hint.text.contains("Extrude 1") and tree._bar_hint.text.contains("Bracket"))
	var list_h: float = tree._rows_scroll.size.y
	check("the list beside the bar is %d px tall (%d rows)" % [int(list_h), int(list_h / (tree.ROW_HEIGHT + tree.ROW_SEPARATION))], list_h >= 2.0 * (tree.ROW_HEIGHT + tree.ROW_SEPARATION))
	main.queue_free()
	await process_frame
	quit(0)
