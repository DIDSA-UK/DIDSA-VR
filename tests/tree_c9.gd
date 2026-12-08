extends SceneTree
## Tree C9: a part row opens to its features (spec section 7, read-only) in the World, Room and Table trees, and Table from a feature row. Full scene (main.tscn, the
## design table) against a small fake backend (the tree call and GET /parts/{id}/features).
##   1. a part row with features opens: the features are read once, on the first open (not while it is closed, not again when it is closed and opened), and listed
##      under it in build order with the client's names ("Sketch 1", "Extrude 1"); a part with no features opens to its Origin only (E4: spec 13 v6; tests/tree_e4.gd)
##   2. a stale answer is dropped: a list still out when another document replaces this one is never shown, and one still out when the part is edited on the table is
##      read again (the newer list stands); a failed read says so, shows nothing, and is asked for again when the row is pressed
##   3. a feature row can be selected (read-only): it clears an occurrence selection and is cleared by one; the World tree's bar has no action, it says read-only
##   4. the Table tree (PARTS tab): a feature row's bar offers Table; it puts the part on the table and selects the feature in BUILD once the part's features are read;
##      with the part already on the table it only selects the feature; another part on the table greys it with the reason; a part lifted off first cancels it
##   5. the pure rules: Model.feature_rows (names, a row with no id left out), visible_rows with the features, the filter's :features, Scope.feature_table_action
## NOT covered: the headset (how the rows read at arm's length, a real laser press); a live backend (no e2e is added: the call is the one the design table makes);
## how the features of a root Part that has some look (the render check shows a part's).
## Run: "$GODOT" --headless --path . --script res://tests/tree_c9.gd  (see tests/README.md)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const Scope := preload("res://scripts/tree/occurrence_tree_scope.gd")

var main
var table
var tree
var box: MeshInstance3D
var cyl: MeshInstance3D
var calls: Array = []
var hold := false ## while true the box's feature list is not answered
var box_features: Array = [
	{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "fillet"},
]
var cyl_features_fail := false
var box_features_fail := false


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


func node(id: String, part: String, name: String, children: Array, prefix: Array, features: int) -> Dictionary:
	return {
		"occurrence_id": id, "path": prefix + [id], "external_ref": null, "ref_part_id": part, "resolved_part_id": part, "part_name": name, "name_override": null,
		"kind": "assembly" if not children.is_empty() else "part", "fixed": false, "hidden": false, "suppressed": false, "color": null, "constraint": null,
		"feature_count": features, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": null, "patterns": null, "problems": null, "children": children,
	}


func tree_answer(with_status: bool) -> Dictionary:
	# Sub (s1) holding the box (3 features) and the cylinder (2 features); a bare part with none.
	var children := [
		node("s1", "SUB", "Sub", [node("occ_box", "PART_BOX", "Box", [], ["s1"], 3), node("occ_cyl", "PART_CYL", "Cylinder", [], ["s1"], 2)], [], 0),
		node("occ_bare", "PART_BARE", "Bare", [], [], 0),
		node("occ_top", "PART_TOP", "Top", [], [], 1),
	]
	return {
		"part_id": "R", "part_name": "Rig", "kind": "assembly", "feature_count": 0, "status_included": with_status,
		"mates": {"count": 0, "suppressed": 0, "broken": 0, "near": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0},
		"problems": {"missing": 0, "cycles": 0, "broken": 0, "over_constrained": 0, "near": 0},
		"children": children, "truncated": false, "node_count": 6, "max_depth": 32, "max_nodes": 10000,
		"truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
	}


func answer(method: int, path: String, _body) -> Dictionary:
	calls.append(path)
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/R/assembly-tree"):
		return {"ok": true, "json": tree_answer(path.contains("status=true")), "error": ""}
	if method == HTTPClient.METHOD_GET and path == "/parts/PART_BOX/features":
		if box_features_fail:
			return {"ok": false, "json": null, "code": 500, "detail": "", "error": "blip"}
		var snapshot := box_features.duplicate(true) # (the list as it was when the request went out: a held answer is a stale one)
		while hold:
			await process_frame
		return {"ok": true, "json": snapshot, "error": ""}
	if method == HTTPClient.METHOD_GET and path == "/parts/PART_CYL/features":
		if cyl_features_fail:
			return {"ok": false, "json": null, "code": 500, "detail": "", "error": "boom"}
		return {"ok": true, "json": [{"id": "c1", "type": "sketch"}, {"id": "c2", "type": "revolve"}], "error": ""}
	if method == HTTPClient.METHOD_GET and path == "/parts/PART_TOP/features":
		return {"ok": true, "json": [{"id": "t1", "type": "extrude"}], "error": ""}
	return {"ok": false, "json": null, "code": 404, "detail": "Not Found", "error": "404"}


func feature_count_in(path_fragment: String) -> int:
	return calls.filter(func(c): return str(c) == path_fragment).size()


func feature_labels(win) -> Array:
	var out: Array = []
	for d in win._descs:
		if str(d["kind"]) == "feature":
			out.append(str(d["srow"]["label"]))
	return out


func bar_texts(win) -> Array:
	return win._bar_buttons.get_children().map(func(b): return (b as Button).text)


func bar_button(win, text: String) -> Button:
	for b in win._bar_buttons.get_children():
		if (b as Button).text == text:
			return b
	return null


func open_row(win, path: Array) -> void:
	win._open_touched = true
	await win._expand_row(Model.find_row(win._tree, path))
	win._store_open_keys()


func ensure_open(win, path: Array) -> void:
	var row := Model.find_row(win._tree, path)
	if not row.is_empty() and not bool(row["expanded"]):
		await open_row(win, path)


func select_feature(win, key: String) -> void:
	if str(win._feature_sel.get("key", "")) != key:
		press_feature(win, key)


func press_feature(win, key: String) -> void:
	for d in win._descs:
		if str(d["kind"]) == "feature" and str(d["srow"]["key"]) == key:
			win._on_feature_pressed(d)
			return


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main.get_node("XROrigin3D/XRCamera3D").position = Vector3(0, 1.6, 0)
	main._show_model(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"), "", 0.001)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = "user://tree_c9.didsa"
	main._settings.tree_open_docs = []
	for p in get_nodes_in_group("grabbable_parts"):
		var occ := str(p.get_meta("occurrence_id", ""))
		p.set_meta("owner_part_id", "SUB")
		p.set_meta("group_root", "R")
		p.set_meta("group_path", ["s1", occ])
		p.set_meta("group_parts", ["SUB", "PART_BOX" if occ == "occ_box" else "PART_CYL"])
		if occ == "occ_box":
			box = p
		else:
			cyl = p
	table = main.design_table
	var world = main._assembly_tree_window
	world.request_hook = Callable(self, "answer")
	world.backend_url = "http://example.invalid"
	world.api_key = "k"
	world.mark_stale()
	world.open()
	var loaded: bool = await until(func() -> bool: return world._endpoint_active() and world._tree.size() > 0 and not world._stale)
	await frames(2)

	# --- 1. open a part: read once, listed in build order
	check("1. (setup) the World tree has loaded and no feature list was asked for yet (%s)" % str(calls.filter(func(c): return str(c).contains("/features"))), loaded and not calls.any(func(c): return str(c).contains("/features")))
	await open_row(world, ["s1"])
	await frames(2)
	check("1. a closed row reads nothing: Sub opened, Box and Cylinder closed, still no feature read", not calls.any(func(c): return str(c).contains("/features")) and world.feature_fetches == 0)
	var box_row: Dictionary = Model.find_row(world._tree, ["s1", "occ_box"])
	check("1. a part row with features and no children opens (it has an arrow); so does a part with none (E4, spec 13 v6: to its Origin, no features to read)", int(box_row["feature_count"]) == 3 and world._descs.any(func(d): return str(d["kind"]) == "row" and (d["row"] as Dictionary).get("id", "") == "occ_box" and bool(d["expandable"])) and world._descs.any(func(d): return str(d["kind"]) == "row" and (d["row"] as Dictionary).get("id", "") == "occ_bare" and bool(d["expandable"])))
	await open_row(world, ["s1", "occ_box"])
	var listed: bool = await until(func() -> bool: return feature_labels(world).size() == 3)
	check("1. opening Box reads its features once and lists them in build order with the client's names (%s)" % str(feature_labels(world)), listed and feature_labels(world) == ["Sketch 1", "Extrude 1", "Fillet 1"] and feature_count_in("/parts/PART_BOX/features") == 1 and world.feature_fetches == 1)
	var depths: Array = world._descs.filter(func(d): return str(d["kind"]) == "feature").map(func(d): return int(d["srow"]["depth"]))
	var box_depth: int = 0
	for d in world._descs:
		if str(d["kind"]) == "row" and str((d["row"] as Dictionary).get("id", "")) == "occ_box":
			box_depth = int(d["depth"])
	check("1. ...one level under the part row (%s under %d)" % [str(depths), box_depth], depths == [box_depth + 1, box_depth + 1, box_depth + 1])
	await open_row(world, ["s1", "occ_box"])
	await open_row(world, ["s1", "occ_box"])
	await frames(3)
	check("1. closing and opening it again reads nothing more (%d reads), the list is kept" % feature_count_in("/parts/PART_BOX/features"), feature_count_in("/parts/PART_BOX/features") == 1 and feature_labels(world).size() == 3)
	await open_row(world, ["s1", "occ_cyl"])
	await until(func() -> bool: return feature_labels(world).size() == 5)
	check("1. a second part reads its own list, once (%s)" % str(feature_labels(world)), feature_count_in("/parts/PART_CYL/features") == 1 and feature_labels(world).slice(3) == ["Sketch 1", "Revolve 1"])
	var pool_rows: int = world._pool.size()
	check("1. the list is drawn through the pool as any row (%d controls for %d rows)" % [pool_rows, world.row_count()], world.row_count() >= 9 and pool_rows > 0)

	# --- 3. selecting a feature row
	var sel_key := "s1/occ_box#feature:f2"
	press_feature(world, sel_key)
	await frames(2)
	check("3. pressing a feature row selects it (the bar names it and its part): %s" % world._bar_hint.text, str(world._feature_sel.get("key", "")) == sel_key and world._bar_hint.text.contains("Extrude 1") and world._bar_hint.text.contains("Box"))
	check("3. ...the World tree's bar has no action and says it is read-only", world._bar_buttons.get_child_count() == 0 and world._bar_hint.text.contains("read-only"))
	world._on_row_selected(Model.find_row(world._tree, ["occ_bare"]))
	check("3. selecting an occurrence row clears the feature selection, and the bar is that row's", world._feature_sel.is_empty() and world._bar_buttons.get_child_count() > 0)
	press_feature(world, sel_key)
	press_feature(world, sel_key)
	check("3. pressing the selected feature row again clears it", world._feature_sel.is_empty())
	press_feature(world, sel_key)
	await world._refresh_levels()
	await frames(2)
	check("3. a refresh keeps the selected feature (the row is still there)", str(world._feature_sel.get("key", "")) == sel_key)

	# --- 2. stale answers
	var before_edit: int = feature_count_in("/parts/PART_BOX/features")
	box_features = [{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "fillet"}, {"id": "f4", "type": "chamfer"}]
	table.part_edited.emit("PART_BOX") # (main hears the table's edit and tells the World tree: a tree that is not the table's own)
	var refreshed: bool = await until(func() -> bool: return feature_labels(world).size() == 6)
	check("2. a part edited on the table is read again (one more read: %d -> %d) and the new list stands (%s)" % [before_edit, feature_count_in("/parts/PART_BOX/features"), str(feature_labels(world))], refreshed and feature_count_in("/parts/PART_BOX/features") == before_edit + 1 and feature_labels(world).slice(0, 4) == ["Sketch 1", "Extrude 1", "Fillet 1", "Chamfer 1"])
	# the selected feature is checked against the list read again
	var chk := [{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "extrude"}]
	box_features = chk
	table.part_edited.emit("PART_BOX")
	await until(func() -> bool: return feature_labels(world).size() == 5)
	select_feature(world, "s1/occ_box#feature:f3")
	check("2. (setup) the third feature is 'Extrude 2' and the bar says so: %s" % world._bar_hint.text, str(world._feature_sel.get("label", "")) == "Extrude 2" and world._bar_hint.text.contains("Extrude 2"))
	box_features = [chk[0], chk[2]]
	table.part_edited.emit("PART_BOX")
	await until(func() -> bool: return feature_labels(world).size() == 4)
	await frames(2)
	check("2. the second extrude was taken back: the selected feature is now 'Extrude 1' on its row and in the bar (%s)" % world._bar_hint.text, str(world._feature_sel.get("label", "")) == "Extrude 1" and world._bar_hint.text.contains("Extrude 1") and not world._bar_hint.text.contains("Extrude 2"))
	box_features = [chk[0]]
	table.part_edited.emit("PART_BOX")
	await until(func() -> bool: return feature_labels(world).size() == 3)
	await frames(2)
	check("2. the selected feature taken back: the selection and its bar action go (%s)" % world._bar_hint.text, world._feature_sel.is_empty() and world._bar_buttons.get_child_count() == 0 and world._bar_hint.text == world.scope.bar_prompt())
	box_features = [{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "fillet"}, {"id": "f4", "type": "chamfer"}]
	table.part_edited.emit("PART_BOX")
	await until(func() -> bool: return feature_labels(world).size() == 6)
	# a re-read that fails says nothing about the selected feature
	select_feature(world, "s1/occ_box#feature:f2")
	box_features_fail = true
	table.part_edited.emit("PART_BOX")
	await until(func() -> bool: return bool(world._features.get("s1/occ_box", {}).get("failed", false)))
	await frames(2)
	check("2. a re-read that fails keeps the selected feature and its bar (%s)" % world._bar_hint.text, str(world._feature_sel.get("id", "")) == "f2" and world._bar_hint.text.contains("Extrude 1"))
	box_features_fail = false
	table.part_edited.emit("PART_BOX")
	await until(func() -> bool: return feature_labels(world).size() == 6)
	await frames(2)
	check("2. ...and the list that is read next lists it again, still selected", str(world._feature_sel.get("id", "")) == "f2" and feature_labels(world).has("Extrude 1"))
	hold = true
	var old_list := box_features.duplicate(true)
	box_features = [{"id": "g1", "type": "gear"}]
	world.note_part_edited("PART_BOX") # (a read goes out and is held)
	await frames(3)
	box_features = old_list + [{"id": "f5", "type": "shell"}]
	world.note_part_edited("PART_BOX") # (a second, newer read; the first is still held)
	await frames(2)
	hold = false
	var settled: bool = await until(func() -> bool: return feature_labels(world).size() == 7)
	await frames(3)
	check("2. a list still out when the part was edited again is dropped: the newer one stands (%s)" % str(feature_labels(world)), settled and not feature_labels(world).has("Gear 1") and feature_labels(world).slice(0, 5) == ["Sketch 1", "Extrude 1", "Fillet 1", "Chamfer 1", "Shell 1"])
	# another document replaces this one while a list is out
	hold = true
	box_features = [{"id": "z1", "type": "gear"}]
	world.note_part_edited("PART_BOX")
	await frames(3)
	var fetches_out: int = world.feature_fetches
	world.document_replaced()
	hold = false
	await frames(8)
	check("2. a list still out when another document replaces this one is never shown (%d reads, %s)" % [fetches_out, str(feature_labels(world))], not feature_labels(world).has("Gear 1") and world._features.get("s1/occ_box", {}).is_empty() and world._feature_sel.is_empty())
	# a failed read (the document is read again: the rows the file remembered open come back, and each reads its list)
	cyl_features_fail = true
	box_features = [{"id": "f1", "type": "sketch"}]
	world.mark_stale()
	await until(func() -> bool: return world._endpoint_active() and not world._stale)
	await frames(8)
	await ensure_open(world, ["s1"])
	await ensure_open(world, ["s1", "occ_cyl"])
	await frames(8)
	var failed: bool = bool(world._features.get("s1/occ_cyl", {}).get("failed", false))
	check("2. a failed read says so and lists nothing under that part (%s; the box's one feature is all that shows: %s)" % [world._status_label.text, str(feature_labels(world))], failed and world._status_label.text.contains("Couldn't load the features of Cylinder") and feature_labels(world).size() == 1)
	var cyl_reads: int = feature_count_in("/parts/PART_CYL/features")
	await frames(6)
	check("2. ...and is not asked again by itself (%d reads)" % cyl_reads, feature_count_in("/parts/PART_CYL/features") == cyl_reads)
	cyl_features_fail = false
	var cyl_line: HBoxContainer
	for l in world._pool:
		var d: Dictionary = l.get_meta("desc", {})
		if not d.is_empty() and str(d["kind"]) == "row" and str((d["row"] as Dictionary).get("id", "")) == "occ_cyl":
			cyl_line = l
	if cyl_line != null:
		await world._on_line_arrow(cyl_line) # (X11, C9-2: one press asks again and the open row stays open; it used to close it, so a retry took two presses)
	var retried: bool = await until(func() -> bool: return feature_labels(world).size() == 3)
	check("2. ...pressing the row's arrow asks again without closing it, and the list then appears (%s)" % str(feature_labels(world)), cyl_line != null and retried and bool(Model.find_row(world._tree, ["s1", "occ_cyl"])["expanded"]))

	# --- 4. the Table tree
	tree = table.tree
	tree.request_hook = Callable(self, "answer")
	tree.backend_url = "http://example.invalid"
	tree.api_key = "k"
	table.open()
	await until(func() -> bool: return tree._endpoint_active())
	await frames(2)
	box_features = [{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "fillet"}]
	await ensure_open(tree, ["s1"])
	await ensure_open(tree, ["s1", "occ_box"])
	await until(func() -> bool: return feature_labels(tree).size() >= 3)
	select_feature(tree, "s1/occ_box#feature:f2")
	await frames(2)
	check("4. on the Table tree a feature row's bar offers Table, enabled for a part in the arena (%s)" % str(bar_texts(tree)), bar_texts(tree) == ["Table"] and not bar_button(tree, "Table").disabled)
	check("4. ...the hint names the feature and its part: %s" % tree._bar_hint.text, tree._bar_hint.text.contains("Extrude 1") and tree._bar_hint.text.contains("Box"))
	bar_button(tree, "Table").pressed.emit()
	await frames(3)
	check("4. Table seats the feature's part, found by its path", table.seated == box)
	check("4. ...the feature is not selected until the part's features are read (BUILD has nothing yet)", table.build.selected_id == "" and not tree._pending_feature.is_empty())
	# the build tree reads the part's features (the editor resolved its Part): stand in for that read
	table.editor.part_id = "PART_BOX"
	table.build.features = [{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "fillet"}]
	table.build.names = ["Sketch 1", "Extrude 1", "Fillet 1"]
	table.build.loaded_part = "PART_BOX"
	table.build.changed.emit()
	await frames(2)
	check("4. once they are read the feature is selected in BUILD and BUILD shows (selected %s, tab %s)" % [table.build.selected_id, tree.current_tab()], table.build.selected_id == "f2" and tree.current_tab() == "build" and tree._pending_feature.is_empty())
	# the part is on the table: another feature of the same part only selects it
	tree.show_tab("parts")
	await frames(2)
	select_feature(tree, "s1/occ_box#feature:f3")
	await frames(2)
	check("4. with the part already on the table, Table is enabled (it only selects the feature): %s" % tree._bar_hint.text, bar_texts(tree) == ["Table"] and not bar_button(tree, "Table").disabled)
	var seated_before = table.seated
	bar_button(tree, "Table").pressed.emit()
	await frames(2)
	check("4. ...and pressing it selects that feature in BUILD without seating anything", table.seated == seated_before and table.build.selected_id == "f3" and tree.current_tab() == "build")
	# X11, C9-1: the part is on the table but its features are not read yet (just seated): Table waits for them instead of saying the feature is not in the part
	tree.show_tab("parts")
	await frames(2)
	table.build.clear()
	await frames(2)
	select_feature(tree, "s1/occ_box#feature:f1")
	await frames(2)
	bar_button(tree, "Table").pressed.emit()
	await frames(2)
	check("4. C9-1: Table on a feature of the part just seated waits (pending, no 'not in the part' on the table's line: %s)" % table._status, not tree._pending_feature.is_empty() and not table._status.contains("not in the part") and table.build.selected_id == "")
	table.editor.part_id = "PART_BOX"
	table.build.features = [{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "fillet"}]
	table.build.names = ["Sketch 1", "Extrude 1", "Fillet 1"]
	table.build.loaded_part = "PART_BOX"
	table.build.changed.emit()
	await frames(2)
	check("4. ...and selects the feature in BUILD once the part's features are read", table.build.selected_id == "f1" and tree.current_tab() == "build" and tree._pending_feature.is_empty())
	tree.show_tab("parts")
	await ensure_open(tree, ["s1", "occ_cyl"])
	await until(func() -> bool: return feature_labels(tree).size() >= 5)
	select_feature(tree, "s1/occ_cyl#feature:c2")
	await frames(2)
	check("4. another part on the table greys Table with the reason (%s)" % tree._bar_hint.text, bar_button(tree, "Table").disabled and tree._bar_hint.text.contains("the table holds another part"))
	table.return_part()
	await frames(2)
	check("4. (setup) the part is back in the arena and the table is empty", table.seated == null and box.visible)
	select_feature(tree, "s1/occ_cyl#feature:c2")
	await frames(2)
	bar_button(tree, "Table").pressed.emit()
	await frames(2)
	check("4. Table on the cylinder's feature seats the cylinder and waits for its features", table.seated == cyl and not tree._pending_feature.is_empty())
	table.return_part()
	await frames(2)
	table.editor.part_id = "PART_CYL"
	table.build.features = [{"id": "c1", "type": "sketch"}, {"id": "c2", "type": "revolve"}]
	table.build.names = ["Sketch 1", "Revolve 1"]
	table.build.loaded_part = "PART_CYL"
	table.build.changed.emit()
	await frames(2)
	check("4. a part lifted off before its features were read cancels the wait: nothing is selected later", tree._pending_feature.is_empty() and table.build.selected_id != "c2")
	table.build.clear() # (the stand-in read belonged to a part that is not on the table: as lifting a part does)
	# a feature that is gone
	select_feature(tree, "s1/occ_cyl#feature:c2")
	await frames(2)
	bar_button(tree, "Table").pressed.emit()
	await frames(2)
	table.editor.part_id = "PART_CYL"
	table.build.features = [{"id": "c1", "type": "sketch"}]
	table.build.names = ["Sketch 1"]
	table.build.loaded_part = "PART_CYL"
	table.build.changed.emit()
	await frames(2)
	check("4. a feature that is no longer in the part says so on the table's line and selects nothing (%s)" % table._status, table._status.contains("no longer") and table.build.selected_id == "" and tree._pending_feature.is_empty())
	table.return_part()
	await frames(2)
	# the table's open state in the pure rule
	var closed: Dictionary = Scope.feature_table_action({"id": "p", "path": ["p"]}, {"node": true, "open": false})
	check("4. (pure) with the table closed Table is greyed 'open the table first'", not closed["enabled"] and str(closed["why"]) == "open the table first")

	# --- 5. the pure rules
	check("5. Model.feature_rows names by type and count, in build order, and leaves out a row with no id", Model.feature_rows([{"id": "a", "type": "sketch"}, {"type": "extrude"}, {"id": "b", "type": "sketch"}, {"id": "c", "type": "extrude"}]).map(func(r): return r["label"]) == ["Sketch 1", "Sketch 2", "Extrude 2"])
	var resp := tree_answer(true)
	Model.normalise_tree(resp)
	var three := [{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "fillet"}]
	var feats := {"s1/occ_box": Model.feature_rows(three)}
	var rows := Model.visible_rows(resp, ["s1", "s1/occ_box"], false, [], feats)
	var keys: Array = rows.map(func(r): return str(r["key"]))
	check("5. visible_rows lists an open part's Origin folder, then its fetched features under it (%s)" % str(keys.filter(func(k): return k.contains("#feature:"))), keys.has("s1/occ_box#feature:f1") and keys[keys.find("s1/occ_box") + 1] == "s1/occ_box#origin" and keys.find("s1/occ_box#feature:f1") == keys.find("s1/occ_box") + 2) # (E4: the Origin folder comes first, spec 13 v6)
	var closed_rows := Model.visible_rows(resp, ["s1"], false, [], feats)
	check("5. ...and none while it is closed, or while its list is not fetched", not closed_rows.any(func(r): return str(r["key"]).contains("#feature:")) and not Model.visible_rows(resp, ["s1", "s1/occ_box"], false, []).any(func(r): return str(r["key"]).contains("#feature:")))
	var found := Model.filtered_rows(resp, ":features", ["s1", "s1/occ_box"], false, [], feats)
	check("5. the filter's :features finds fetched features, with their part and Sub above them (%d rows)" % (found["rows"] as Array).size(), (found["rows"] as Array).filter(func(r): return bool(r["match"])).size() == 3)
	var same_part: Dictionary = Scope.feature_table_action({"id": "p", "path": ["p"], "resolved_part_id": "P"}, {"same_part_on_table": true, "table_busy": true, "node": false})
	var busy: Dictionary = Scope.feature_table_action({"id": "p", "path": ["p"]}, {"table_busy": true, "node": true})
	var root_row: Dictionary = Scope.feature_table_action({"id": "", "path": []}, {"node": false})
	check("5. Scope.feature_table_action: the same part on the table enables it; another part greys it; the assembly itself is greyed", same_part["enabled"] and not busy["enabled"] and str(busy["why"]).contains("another part") and not root_row["enabled"] and str(root_row["why"]).contains("the assembly itself"))
	quit()
