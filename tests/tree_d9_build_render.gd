extends SceneTree
## NEEDS A REAL RENDER, not --headless (Xvfb + Mesa llvmpipe). Tree D9: the design table's BUILD tab rolled back to a feature: the rollback bar row between the last built feature and the
## first skipped one, accent-coloured, with how many are skipped, and the skipped features dimmed. TREE_RENDER_DIR=/some/dir also writes tree_d9_build.png (the tree's own panel). A Mesa
## software render, not the headset.
## Run: xvfb-run -a "$GODOT" --path . --script res://tests/tree_d9_build_render.gd  (ci_render.sh)

const Rig := preload("res://tests/helpers/table_rig.gd")


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func _initialize() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var rig = Rig.new()
	await rig.boot(self)
	var table = rig.table
	var fake = rig.fake
	fake.filtered_mesh_bytes = fake.mesh_bytes
	fake.feature_rows = {"PART_BOX": [
		{"type": "sketch", "id": "sk_a", "sketch_id": "sA", "plane_feature_id": null},
		{"type": "extrude", "id": "ex_a", "sketch_feature_id": "sk_a", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 12.0},
		{"type": "chamfer", "id": "ch_a", "edge_refs": [{"body_id": "ex_a", "shape_type": "edge", "index": 3}], "distance": 2.0, "lost_references": [], "moved_references": []},
		{"type": "fillet", "id": "fi_a", "edge_refs": [{"body_id": "ex_a", "shape_type": "edge", "index": 1}], "radius": 1.0, "lost_references": [], "moved_references": []},
	]}
	rig.main.visibility_ruled_parts.clear()
	await table.build.reload()
	table.tree.show_tab("build")
	table.build.rollback_to = "ex_a"
	table.build.changed.emit()
	for i in 30:
		await process_frame
	await RenderingServer.frame_post_draw
	var tree = table.tree
	var image: Image = tree._viewport.get_texture().get_image()
	var dir := OS.get_environment("TREE_RENDER_DIR")
	if dir != "":
		DirAccess.make_dir_recursive_absolute(dir)
		image.save_png("%s/tree_d9_build.png" % dir)
	var texts: Array = []
	for l in tree.visible_lines():
		var nb: Button = l.get_child(2)
		if nb.visible:
			texts.append(nb.text)
	var bar_at := -1
	for i in texts.size():
		if str(texts[i]).contains("Rollback bar"):
			bar_at = i
	check("the bar row is drawn between Extrude 1 and Chamfer 1 with the skipped count (%s)" % str(texts), bar_at > 0 and str(texts[bar_at - 1]).begins_with("Extrude 1") and str(texts[bar_at + 1]).begins_with("Chamfer 1") and str(texts[bar_at]).contains("2 skipped"))
	var bar_line: HBoxContainer = tree.visible_lines()[bar_at]
	check("...in the accent colour; the skipped rows are dimmed, the built one is not", (bar_line.get_child(2) as Button).get_theme_color("font_color") == tree.tokens.accent and (tree.visible_lines()[bar_at + 1].get_child(2) as Button).modulate.a < 1.0 and (tree.visible_lines()[bar_at - 1].get_child(2) as Button).modulate.a == 1.0)
	check("the panel rendered (%dx%d)" % [image.get_width(), image.get_height()], image.get_width() > 0 and not image.is_invisible())
	quit(0)
