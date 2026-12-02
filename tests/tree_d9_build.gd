extends SceneTree
## Tree D9, the BUILD tab (docs/assembly-tree-overhaul-scope.md 14.6, C8-4): the rollback bar row (spec 13, vectors v5) at the table's `rollback_to`, Roll forward on it, the
## Rolled back note (Save and export use the whole part), and a feature made while rolled back: the bar moves to sit just below the new feature (`insert_before` itself is
## checked in tests/tree_d9.gd, on CadApi).
## NOT covered: the headset; the bar drawn thin (the pool's rows are one height: it is a full-height row, accent-coloured); a live backend that really inserts at the bar.
## Run: "$GODOT" --headless --path . --script res://tests/tree_d9_build.gd  (see tests/README.md)

const Rig := preload("res://tests/helpers/table_rig.gd")
const Model := preload("res://scripts/tree/occurrence_tree_model.gd")


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func keys(tree) -> Array:
	return tree._build_srows.map(func(r): return str(r["key"]))


func bar_button(tree, text: String) -> Button:
	for b in tree._bar_buttons.get_children():
		if not b.is_queued_for_deletion() and (b as Button).text == text:
			return b
	return null


func _initialize() -> void:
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
	await rig.frames(3)
	var tree = table.tree
	var build = table.build
	var tail := func(k: Array) -> Array: return k.slice(k.find("#feature:sk_a"))
	check("nothing rolled back: the bar is the last row, after the last feature (%s)" % str(tail.call(keys(tree))), tail.call(keys(tree)) == ["#feature:sk_a", "#feature:ex_a", "#feature:ch_a", "#feature:fi_a", "#rollback"] and build.insert_point() == "")
	build.rollback_to = "ex_a"
	build.changed.emit()
	await rig.frames(3)
	check("rolled back to Extrude 1: the bar sits right below it, before the first skipped feature (%s)" % str(tail.call(keys(tree))), tail.call(keys(tree)) == ["#feature:sk_a", "#feature:ex_a", "#rollback", "#feature:ch_a", "#feature:fi_a"] and build.insert_point() == "ch_a")
	check("...the status line says the part is rolled back and that Save and export use the whole part (%s)" % tree._status_label.text, tree._status_label.text.contains("Rolled back: 2 feature(s) skipped") and tree._status_label.text.contains("whole part"))
	var bar_line: HBoxContainer = null
	for line in tree.visible_lines():
		var nb: Button = line.get_child(2)
		if nb.visible and nb.text.contains("Rollback bar"):
			bar_line = line
	check("...the bar row is drawn (no eye, no chevron, how many are skipped) (%s)" % (bar_line.get_child(2).text if bar_line != null else "missing"), bar_line != null and bar_line.get_child(2).text.contains("2 skipped") and not (bar_line.get_child(5) as Button).visible)
	bar_line.get_child(2).pressed.emit()
	await rig.frames(3)
	check("pressing it selects it: the bar is Roll forward (nothing else) and says the features below are skipped (%s)" % tree._bar_hint.text, tree._bar_buttons.get_children().map(func(b): return b.text) == ["Roll forward"] and tree._bar_hint.text.contains("skipped"))
	bar_button(tree, "Roll forward").pressed.emit()
	await rig.frames(4)
	check("Roll forward: the whole part is built again and the bar is last (%s)" % str(tail.call(keys(tree))), build.rollback_to == "" and tail.call(keys(tree)).back() == "#rollback" and not build.is_rolled_back_any())
	build.select("ex_a")
	await rig.frames(3)
	check("a feature's own bar still has Roll back (to here)", bar_button(tree, "Roll back") != null)
	bar_button(tree, "Roll back").pressed.emit()
	await rig.frames(4)
	check("...and rolls back to it (the bar moves below it)", build.rollback_to == "ex_a" and tail.call(keys(tree)).find("#rollback") == 2)
	# a feature made while rolled back: the backend puts it just before the first skipped one; the bar follows it
	await rig.frames(12) # (the reads the press itself set going have finished)
	var rows: Array = fake.feature_rows["PART_BOX"].duplicate() # (a copy: the fake hands out its own array, the real backend a fresh one each time)
	rows.insert(2, {"type": "fillet", "id": "new_f", "edge_refs": [{"body_id": "ex_a", "shape_type": "edge", "index": 2}], "radius": 0.5, "lost_references": [], "moved_references": []})
	fake.feature_rows["PART_BOX"] = rows
	await build.reload()
	await rig.frames(3)
	check("a feature inserted at the bar: the bar moves below it, the later features stay rolled back (%s)" % str(tail.call(keys(tree))), build.rollback_to == "new_f" and tail.call(keys(tree)) == ["#feature:sk_a", "#feature:ex_a", "#feature:new_f", "#rollback", "#feature:ch_a", "#feature:fi_a"] and build.rollback_excluded() == ["ch_a", "fi_a"])
	await build.reload()
	check("...a reload with nothing new leaves the bar where it is", build.rollback_to == "new_f")
	rows = rows.duplicate()
	rows.append({"type": "fillet", "id": "end_f", "edge_refs": [{"body_id": "ex_a", "shape_type": "edge", "index": 2}], "radius": 0.5, "lost_references": [], "moved_references": []})
	fake.feature_rows["PART_BOX"] = rows
	await build.reload()
	check("...a feature appended after the bar (an older backend) reads as rolling forward through it (%s)" % build.rollback_to, build.rollback_to == "end_f" and not build.is_rolled_back_any())
	tree.set_query("fillet")
	await rig.frames(3)
	check("the bar is not listed while a filter is on", not keys(tree).has("#rollback"))
	tree.clear_query()
	table.close()
	await rig.frames(2)
	quit()
