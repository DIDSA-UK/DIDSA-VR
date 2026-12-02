extends SceneTree
## NEEDS A REAL RENDER, not --headless (Xvfb + Mesa llvmpipe). Tree D9: the World tree with a user folder (spec 15) open and selected: its row (folder icon, name, count, chevron open),
## its members one level in, the loose part after it, and the bar's Rename / Delete. Asserts what is drawn, not how it looks. TREE_RENDER_DIR=/some/dir also writes tree_d9_folder.png (the
## tree's own panel). A Mesa software render, not the headset.
## Run: xvfb-run -a "$GODOT" --path . --script res://tests/tree_d9_render.gd  (ci_render.sh)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func part(id: String, part_id: String, name: String, broken: int = 0) -> Dictionary:
	return {
		"occurrence_id": id, "path": [id], "external_ref": null, "ref_part_id": part_id, "resolved_part_id": part_id, "part_name": name, "name_override": null,
		"kind": "part", "fixed": false, "hidden": false, "suppressed": false, "color": null,
		"constraint": {"status": "under_constrained", "dof": 1, "broken_mates": broken, "near_mates": 0, "rigid_set": null},
		"feature_count": 0, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": null, "patterns": null, "problems": null, "children": [], "folders": [],
	}


func answer(method: int, path: String, _body) -> Dictionary:
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/R/assembly-tree"):
		return {"ok": true, "json": {
			"part_id": "R", "part_name": "Rig", "kind": "assembly", "feature_count": 0, "status_included": path.contains("status=true"),
			"mates": {"count": 0, "suppressed": 0, "broken": 0, "near": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0}, "problems": {"missing": 0, "cycles": 0, "broken": 1, "over_constrained": 0, "near": 0},
			"children": [part("s1", "WHEEL", "Wheel"), part("s2", "AXLE", "Axle"), part("s3", "HUB", "Hub", 1)],
			"folders": [{"id": "f1", "name": "Wheels", "occurrence_ids": ["s1", "s3"]}],
			"truncated": false, "node_count": 4, "max_depth": 32, "max_nodes": 10000, "truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
		}, "error": ""}
	return {"ok": false, "json": null, "code": 404, "detail": "Not Found", "error": "404"}


func _initialize() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = ""
	var world = main._assembly_tree_window
	world.request_hook = Callable(self, "answer")
	world.backend_url = "http://example.invalid"
	world.api_key = "k"
	world.mark_stale()
	world.open()
	for i in 40:
		await process_frame
	for d in world._descs:
		if d.has("srow") and str(d["srow"]["key"]) == "#folder:f1":
			world._on_ufolder_pressed(d)
	for i in 30:
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = world._viewport.get_texture().get_image()
	var dir := OS.get_environment("TREE_RENDER_DIR")
	if dir != "":
		DirAccess.make_dir_recursive_absolute(dir)
		image.save_png("%s/tree_d9_folder.png" % dir)
	var texts: Array = []
	var arrows: Array = []
	for l in world.visible_lines():
		var d: Dictionary = l.get_meta("desc", {})
		if d.is_empty():
			continue
		texts.append((l.get_child(2) as Button).text)
		arrows.append((l.get_child(1) as Button).text)
	check("the folder row is drawn open, with its icon and count, its members one level in and the loose part after (%s)" % str(texts), texts.size() == 5 and texts[1].begins_with("Wheels (2)") and arrows[1] == "v" and texts[2].begins_with("Wheel") and texts[3].begins_with("Hub") and texts[4].begins_with("Axle"))
	var folder_line: HBoxContainer = world.visible_lines()[1]
	var member_line: HBoxContainer = world.visible_lines()[2]
	check("...the members are indented past the folder, the folder is the selection", (member_line.get_child(0) as Control).custom_minimum_size.x > (folder_line.get_child(0) as Control).custom_minimum_size.x and (folder_line.get_child(2) as Button).button_pressed)
	check("...its bar is Rename and Delete", world._bar_buttons.get_children().filter(func(b): return not b.is_queued_for_deletion()).map(func(b): return b.text) == ["Rename", "Delete"])
	check("the panel rendered (%dx%d)" % [image.get_width(), image.get_height()], image.get_width() > 0 and not image.is_invisible())
	main.queue_free()
	await process_frame
	quit(0)
