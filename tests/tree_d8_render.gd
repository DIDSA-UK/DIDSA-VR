extends SceneTree
## NEEDS A REAL RENDER, not --headless (Xvfb + Mesa llvmpipe). Tree D8: the World tree with a sub-assembly's Mates folder open (a red broken mate, an ok one) and the leader
## line drawn from a row to a part 10 m away. Asserts what is drawn (the folder row with its chevron open and count, the two item rows with their names, the leader line's
## pixels in the view), not how it looks. TREE_RENDER_DIR=/some/dir also writes tree_d8_mates.png (the tree's own panel) and tree_d8_leader.png (the 3D view). A Mesa software
## render, not the headset: how they read at arm's length is the headset check's (docs/status.md).
## Run: xvfb-run -a "$GODOT" --path . --script res://tests/tree_d8_render.gd  (ci_render.sh)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const Cues := preload("res://scripts/tree/occurrence_tree_cues.gd")

var main
var world


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func counts(n: int, broken: int) -> Dictionary:
	return {"count": n, "suppressed": 0, "broken": broken, "near": 0, "held": 0, "lost": 0}


func node(id: String, part: String, name: String, children: Array, prefix: Array, mates = null) -> Dictionary:
	return {
		"occurrence_id": id, "path": prefix + [id], "external_ref": null, "ref_part_id": part, "resolved_part_id": part, "part_name": name, "name_override": null,
		"kind": "assembly" if not children.is_empty() else "part", "fixed": false, "hidden": false, "suppressed": false, "color": null, "constraint": null,
		"feature_count": 0, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": mates, "patterns": {"count": 0, "suppressed": 0} if mates != null else null, "problems": null, "children": children,
	}


func answer(method: int, path: String, _body) -> Dictionary:
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/R/assembly-tree"):
		return {"ok": true, "json": {
			"part_id": "R", "part_name": "Rig", "kind": "assembly", "feature_count": 0, "status_included": path.contains("status=true"),
			"mates": counts(0, 0), "patterns": {"count": 0, "suppressed": 0}, "problems": {"missing": 0, "cycles": 0, "broken": 0, "over_constrained": 0, "near": 0},
			"children": [node("arm", "ARM", "Arm", [node("occ_box", "PART_BOX", "Box", [], ["arm"]), node("occ_cyl", "PART_CYL", "Cylinder", [], ["arm"])], [], counts(2, 1))],
			"truncated": false, "node_count": 4, "max_depth": 32, "max_nodes": 10000, "truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
		}, "error": ""}
	if path == "/parts/ARM/mates":
		var face := {"shape_type": "face", "body_id": "b", "index": 0}
		return {"ok": true, "json": [
			{"id": "m1", "type": "coincident", "status": "broken", "references": [{"occurrence_id": "occ_box", "subshape_ref": face}, {"occurrence_id": "occ_cyl", "subshape_ref": face}]},
			{"id": "m2", "type": "distance", "status": "ok", "references": [{"occurrence_id": "occ_box", "subshape_ref": face}, {"occurrence_id": "occ_cyl", "subshape_ref": face}]},
		], "error": ""}
	return {"ok": false, "json": null, "code": 404, "detail": "Not Found", "error": "404"}


func shoot(name: String, viewport: Viewport) -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	var dir := OS.get_environment("TREE_RENDER_DIR")
	if dir != "":
		DirAccess.make_dir_recursive_absolute(dir)
		image.save_png("%s/%s.png" % [dir, name])
	return image


func _initialize() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	var cam: XRCamera3D = main.get_node("XROrigin3D/XRCamera3D")
	cam.position = Vector3(0, 1.6, 0)
	main._show_model(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"), "", 0.001)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = ""
	var far: MeshInstance3D = null
	for p in get_nodes_in_group("grabbable_parts"):
		var occ := str(p.get_meta("occurrence_id", ""))
		p.set_meta("owner_part_id", "ARM")
		p.set_meta("group_root", "R")
		p.set_meta("group_path", ["arm", occ])
		if occ == "occ_cyl":
			far = p
	far.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), Vector3(6, 1.2, -4)) # (off to the right and 7 m away)
	world = main._assembly_tree_window
	world.request_hook = Callable(self, "answer")
	world.backend_url = "http://example.invalid"
	world.api_key = "k"
	world.mark_stale()
	world.open()
	for i in 40:
		await process_frame
	world._open_touched = true
	await world._expand_row(Model.find_row(world._tree, ["arm"]))
	world._toggle_folder("arm#mates")
	for i in 30:
		await process_frame
	var panel := await shoot("tree_d8_mates", world._viewport)
	var folder_line = null
	var item_lines: Array = []
	for l in world.visible_lines():
		var d: Dictionary = l.get_meta("desc", {})
		if d.is_empty():
			continue
		if str(d["kind"]) == "folder" and str(d["srow"]["key"]) == "arm#mates":
			folder_line = l
		elif str(d["kind"]) == "item":
			item_lines.append(l)
	check("the Mates folder row is drawn open, with its count (%s)" % (str((folder_line.get_child(2) as Button).text) if folder_line != null else "none"),
		folder_line != null and (folder_line.get_child(1) as Button).text == "v" and (folder_line.get_child(2) as Button).text.begins_with("Mates (2)"))
	check("its two mates are drawn under it, named (%s)" % str(item_lines.map(func(l): return (l.get_child(2) as Button).text)),
		item_lines.size() == 2 and (item_lines[0].get_child(2) as Button).text.begins_with("Coincident 1") and (item_lines[1].get_child(2) as Button).text.begins_with("Distance 1")
		and (item_lines[0].get_child(0) as Control).custom_minimum_size.x > (folder_line.get_child(0) as Control).custom_minimum_size.x)
	check("the panel rendered (%dx%d)" % [panel.get_width(), panel.get_height()], panel.get_width() > 0 and not panel.is_invisible())

	# The leader line: the far part selected from its row.
	world._on_row_selected(Model.find_row(world._tree, ["arm", "occ_cyl"]))
	for i in 4:
		await process_frame
	check("selecting the far part from its row draws the leader line", world._cues.leader_visible())
	var view := await shoot("tree_d8_leader", root.get_viewport())
	var hits := 0
	for y in view.get_height():
		for x in view.get_width():
			var c := view.get_pixel(x, y)
			if c.r > 0.7 and c.g > 0.65 and c.r - c.b > 0.2: # (a 1-pixel yellow line: every pixel is looked at)
				hits += 1
	check("the line's yellow shows in the view (%d pixels)" % hits, hits > 20)
	main.queue_free()
	await process_frame
	quit(0)
