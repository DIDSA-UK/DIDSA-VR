extends SceneTree
## Tree X11 (docs/assembly-tree-overhaul-scope.md 13.6): the VR client on vectors v4. The vectors themselves are run by occurrence_tree_model.gd; this file holds what they cannot pin.
##   1. pure: the Origin folder is the live row's FIRST child (above its child occurrences, also for a live row nested in an assembly), Planes lists only the plane features and is
##      absent without any; a level's Mates folder is listed under an open assembly row and moves the row's bubble to itself; C8-1 (`ex#10` after `ex#2`) and C8-2 (bodies of a
##      feature that is not listed come after the listed ones, in the order given) in BuildTree.live_part
##   2. the root row's name: "Rover (Rig)" in the World and the Table PARTS trees for a document saved as Rover.didsa, the Part's own name without a file, relabelled by a Save As,
##      kept while Find narrows the rows; a room's tree (scope) gets no document name
##   3. C9-2: a failed feature read of an OPEN row is asked for again by pressing its arrow, and the row stays open
##   4. C9-3: an edit of one Part re-reads only the lists read for that Part; one of a Part nothing was read for reads nothing; no Part named still re-reads every list
##   5. C9-4: the bar's feature action acts on the feature selected when it is pressed, not the one the bar was last built for; `:sketches` on the PARTS tab says why it finds nothing
## NOT covered: the headset (how the Origin folder and the longer root name read at arm's length); a real laser press; a live backend.
## Run: "$GODOT" --headless --path . --script res://tests/tree_x11.gd  (see tests/README.md)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const Scope := preload("res://scripts/tree/occurrence_tree_scope.gd")

var main
var table
var box: MeshInstance3D
var cyl: MeshInstance3D
var calls: Array = []
var box_features: Array = [{"id": "f1", "type": "sketch"}, {"id": "f2", "type": "extrude"}, {"id": "f3", "type": "fillet"}]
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


func node(id: String, part: String, name: String, children: Array, prefix: Array, features: int, mates = null) -> Dictionary:
	return {
		"occurrence_id": id, "path": prefix + [id], "external_ref": null, "ref_part_id": part, "resolved_part_id": part, "part_name": name, "name_override": null,
		"kind": "assembly" if not children.is_empty() else "part", "fixed": false, "hidden": false, "suppressed": false, "color": null, "constraint": null,
		"feature_count": features, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": mates, "patterns": null, "problems": null, "children": children,
	}


func tree_answer(with_status: bool) -> Dictionary:
	var children := [
		node("s1", "SUB", "Sub", [node("occ_box", "PART_BOX", "Box", [], ["s1"], 3), node("occ_cyl", "PART_CYL", "Cylinder", [], ["s1"], 2)], [], 0),
	]
	return {
		"part_id": "R", "part_name": "Rig", "kind": "assembly", "feature_count": 0, "status_included": with_status,
		"mates": {"count": 0, "suppressed": 0, "broken": 0, "near": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0},
		"problems": {"missing": 0, "cycles": 0, "broken": 0, "over_constrained": 0, "near": 0},
		"children": children, "truncated": false, "node_count": 4, "max_depth": 32, "max_nodes": 10000,
		"truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
	}


func answer(method: int, path: String, _body) -> Dictionary:
	calls.append(path)
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/R/assembly-tree"):
		return {"ok": true, "json": tree_answer(path.contains("status=true")), "error": ""}
	if method == HTTPClient.METHOD_GET and path == "/parts/PART_BOX/features":
		if box_features_fail:
			return {"ok": false, "json": null, "code": 500, "detail": "", "error": "blip"}
		return {"ok": true, "json": box_features.duplicate(true), "error": ""}
	if method == HTTPClient.METHOD_GET and path == "/parts/PART_CYL/features":
		return {"ok": true, "json": [{"id": "c1", "type": "sketch"}, {"id": "c2", "type": "revolve"}], "error": ""}
	return {"ok": false, "json": null, "code": 404, "detail": "Not Found", "error": "404"}


func reads(part: String) -> int:
	return calls.filter(func(c): return str(c) == "/parts/%s/features" % part).size()


func feature_labels(win) -> Array:
	var out: Array = []
	for d in win._descs:
		if str(d["kind"]) == "feature":
			out.append(str(d["srow"]["label"]))
	return out


func ensure_open(win, path: Array) -> void:
	var row := Model.find_row(win._tree, path)
	if not row.is_empty() and not bool(row["expanded"]):
		win._open_touched = true
		await win._expand_row(row)


func line_of_row(win, id: String) -> HBoxContainer:
	for l in win._pool:
		var d: Dictionary = l.get_meta("desc", {})
		if not d.is_empty() and str(d["kind"]) == "row" and str((d["row"] as Dictionary).get("id", "")) == id:
			return l
	return null


func root_text(win) -> String:
	for l in win._pool:
		var d: Dictionary = l.get_meta("desc", {})
		if not d.is_empty() and str(d["kind"]) == "row" and (d["row"] as Dictionary).get("path", [1]) == []:
			return (l.get_child(2) as Button).text
	return ""


func select_feature(win, key: String) -> void:
	for d in win._descs:
		if str(d["kind"]) == "feature" and str(d["srow"]["key"]) == key:
			win._on_feature_pressed(d)
			return


func _initialize() -> void:
	# --- 1. pure
	var live := {"key": "", "features": [{"id": "p1", "label": "Plane 1", "type": "create_plane"}, {"id": "e1", "label": "Extrude 1", "type": "extrude"}], "bodies": [], "surfaces": [], "curves": [],
		"origin_items_hidden": {"origin": false, "x": false, "y": false, "z": false, "xy": false, "xz": false, "yz": false}}
	var asm := {"part_id": "A", "part_name": "Asm", "kind": "assembly", "children": [node("c1", "PC", "Child", [], [], 0)],
		"mates": {"count": 2, "broken": 1, "near": 0, "suppressed": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0}}
	Model.normalise_tree(asm)
	var at_root: Array = Model.visible_rows(asm, [], false, [], {}, {"live": live})
	check("1. a live root lists Origin first (above its child occurrences), then the children, the Mates folder, Planes (plane features only), the features and (v5) the rollback bar after them (%s)" % str(at_root.map(func(r): return r["kind"])),
		at_root.map(func(r): return r["kind"]) == ["root", "origin_folder", "part", "mates_folder", "planes_folder", "feature", "feature", "rollback_bar"] and at_root[1]["count"] == 7 and at_root[4]["count"] == 1)
	var opened: Array = Model.visible_rows(asm, ["#origin"], false, [], {}, {"live": live})
	check("...Origin holds the point, the three axes (v7: #point:origin, #axis:x / y / z) and the three default planes with the old keys (#plane:xy / xz / yz), under it", opened.slice(1, 9).map(func(r): return r["key"]) == ["#origin", "#point:origin", "#axis:x", "#axis:y", "#axis:z", "#plane:xy", "#plane:xz", "#plane:yz"] and opened[2]["depth"] == 2)
	var no_plane_features := live.duplicate(true)
	no_plane_features["features"] = [{"id": "e1", "label": "Extrude 1", "type": "extrude"}]
	check("...no plane feature, no Planes folder (like Bodies)", not Model.visible_rows(asm, [], false, [], {}, {"live": no_plane_features}).any(func(r): return r["kind"] == "planes_folder"))
	var nested := {"part_id": "A", "part_name": "Asm", "kind": "assembly", "children": [node("sub", "SUBP", "Sub", [node("leaf", "LEAF", "Leaf", [], ["sub"], 0)], [], 0)]}
	Model.normalise_tree(nested)
	var live_nested := live.duplicate(true)
	live_nested["key"] = "sub"
	var nested_rows: Array = Model.visible_rows(nested, ["sub"], false, [], {}, {"live": live_nested})
	check("...a live row inside an assembly lists Origin before its child occurrences (%s)" % str(nested_rows.map(func(r): return r["key"])), nested_rows.map(func(r): return r["key"]).slice(0, 4) == ["", "sub", "sub#origin", "sub/leaf"] and nested_rows[2]["depth"] == 2)
	var plain: Array = Model.visible_rows(asm, [], false, [])
	check("a level's Mates folder: the root has one (counts and health), no Origin without a live part (%s)" % str(plain.map(func(r): return r["kind"])), plain.map(func(r): return r["kind"]) == ["root", "part", "mates_folder"] and plain[2]["bubble"] == {"level": "error", "count": 1})
	var two_level := {"part_id": "A", "part_name": "Asm", "kind": "assembly", "children": [node("sub", "SUBP", "Sub", [node("leaf", "LEAF", "Leaf", [], ["sub"], 0)], [], 0,
		{"count": 1, "broken": 1, "near": 0, "suppressed": 0, "held": 0, "lost": 0})]}
	two_level["children"][0]["problems"] = {"missing": 0, "cycles": 0, "broken": 1, "over_constrained": 0, "near": 0}
	Model.normalise_tree(two_level)
	var closed_rows: Array = Model.visible_rows(two_level, [], false, [])
	var open_rows: Array = Model.visible_rows(two_level, ["sub"], false, [])
	check("an open assembly row's bubble moves to its own Mates folder; collapsed it keeps its roll-up (%s)" % str(open_rows.map(func(r): return r["bubble"])),
		closed_rows[1]["bubble"] == {"level": "error", "count": 1} and open_rows[1]["bubble"] == null and open_rows[3]["kind"] == "mates_folder" and open_rows[3]["key"] == "sub#mates" and open_rows[3]["bubble"] == {"level": "error", "count": 1})
	# C8-1 / C8-2
	var feats := [{"type": "extrude", "id": "ex"}, {"type": "extrude", "id": "ey"}]
	var made: Array = BuildTree.live_part(feats, BuildTree.names(feats), ["ex#2", "ex#10", "ex", "ey"], [], [], false)["bodies"]
	check("C8-1: a feature's split bodies are ordered by their number (ex, ex#2, ex#10), not as text (%s)" % str(made.map(func(b): return b["id"])), made.map(func(b): return b["id"]) == ["ex", "ex#2", "ex#10", "ey"] and made.map(func(b): return b["label"]) == ["Body 1", "Body 2", "Body 3", "Body 4"])
	var unlisted: Array = BuildTree.live_part(feats, BuildTree.names(feats), ["zz", "aa#2", "ey", "aa#10", "ex"], [], [], false)["bodies"]
	check("C8-2: bodies of a feature that is not listed come after the listed ones, in the order given (and a feature's own together), not by the text of their ids (%s)" % str(unlisted.map(func(b): return b["id"])),
		unlisted.map(func(b): return b["id"]) == ["ex", "ey", "zz", "aa#2", "aa#10"])

	# --- the scene
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main.get_node("XROrigin3D/XRCamera3D").position = Vector3(0, 1.6, 0)
	main._show_model(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"), "", 0.001)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = "user://Rover.didsa"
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

	# --- 2. the root row's name
	check("2. (setup) the World tree has loaded", loaded)
	check("2. a document saved as Rover.didsa: the World tree's root reads \"Rover (Rig)\" (%s)" % str(world._tree[0]["name"]), world._tree[0]["name"] == "Rover (Rig)" and root_text(world).begins_with("Rover (Rig)"))
	check("2. ...base_name stays the Part's own name (it is what Rename starts from)", world._tree[0]["base_name"] == "Rig")
	world.set_query("box")
	await frames(2)
	check("2. ...the root keeps its name while Find narrows the rows (%s)" % str(world._tree[0]["name"]), world._tree[0]["name"] == "Rover (Rig)")
	world.clear_query()
	main._opened_native_path = "user://Other.didsa"
	world.note_document_changed("user://Rover.didsa")
	await frames(2)
	check("2. a Save As relabels the root (%s)" % str(world._tree[0]["name"]), world._tree[0]["name"] == "Other (Rig)")
	main._opened_native_path = "user://rig.didsa"
	world.note_document_changed("user://Other.didsa")
	await frames(2)
	check("2. a document named like the Part (ignoring case) shows the name once (%s)" % str(world._tree[0]["name"]), world._tree[0]["name"] == "rig")
	main._opened_native_path = ""
	world.note_document_changed("user://rig.didsa")
	await frames(2)
	check("2. no file: the Part's own name, as before (%s)" % str(world._tree[0]["name"]), world._tree[0]["name"] == "Rig")
	main._opened_native_path = "user://Rover.didsa"
	check("2. the scopes: World and Table pass the document's name, a room's tree none (it is rooted at the room's Part)", Scope.world().document_name(main) == "Rover" and Scope.for_table(null).document_name(main) == "Rover" and Scope.for_room(null).document_name(main) == "")
	var tree = table.tree
	tree.request_hook = Callable(self, "answer")
	tree.backend_url = "http://example.invalid"
	tree.api_key = "k"
	table.open()
	await until(func() -> bool: return tree._endpoint_active())
	await frames(2)
	check("2. the table's PARTS tab reads the same (%s)" % str(tree._tree[0]["name"]), tree._tree[0]["name"] == "Rover (Rig)")

	# --- 3. C9-2: a failed read of an open row, asked for again without closing it
	box_features_fail = true
	await ensure_open(world, ["s1"])
	await ensure_open(world, ["s1", "occ_box"])
	await frames(6)
	check("3. (setup) the box's read failed and its row is open (%s)" % str(world._features.get("s1/occ_box", {}).get("failed", null)), bool(world._features.get("s1/occ_box", {}).get("failed", false)) and bool(Model.find_row(world._tree, ["s1", "occ_box"])["expanded"]))
	box_features_fail = false
	var before := reads("PART_BOX")
	await world._on_line_arrow(line_of_row(world, "occ_box"))
	await until(func() -> bool: return feature_labels(world).size() >= 3)
	check("3. C9-2: one press of the arrow asks again, the row stays open and the list appears (%d reads, %s)" % [reads("PART_BOX") - before, str(feature_labels(world))], reads("PART_BOX") == before + 1 and bool(Model.find_row(world._tree, ["s1", "occ_box"])["expanded"]) and feature_labels(world).size() == 3)
	await world._on_line_arrow(line_of_row(world, "occ_box"))
	check("3. ...and the next press closes it as ever", not bool(Model.find_row(world._tree, ["s1", "occ_box"])["expanded"]))
	await world._on_line_arrow(line_of_row(world, "occ_box"))
	await until(func() -> bool: return feature_labels(world).size() >= 3)

	# --- 4. C9-3: an edit re-reads only that Part's lists
	await ensure_open(world, ["s1", "occ_cyl"])
	await until(func() -> bool: return feature_labels(world).size() >= 5)
	var box_before := reads("PART_BOX")
	var cyl_before := reads("PART_CYL")
	var gen_before: int = world._features_gen
	world.note_part_edited("PART_BOX")
	await until(func() -> bool: return reads("PART_BOX") == box_before + 1)
	await frames(4)
	check("4. C9-3: an edit of the box reads the box's list again and not the cylinder's (box %d -> %d, cylinder %d -> %d)" % [box_before, reads("PART_BOX"), cyl_before, reads("PART_CYL")], reads("PART_BOX") == box_before + 1 and reads("PART_CYL") == cyl_before and world._features_gen == gen_before)
	world.note_part_edited("PART_NOWHERE")
	await frames(4)
	check("4. ...an edit of a Part nothing was read for reads nothing", reads("PART_BOX") == box_before + 1 and reads("PART_CYL") == cyl_before)
	world.note_part_edited("")
	await until(func() -> bool: return reads("PART_BOX") == box_before + 2 and reads("PART_CYL") == cyl_before + 1)
	check("4. ...no Part named: every open row's list is read again (box %d, cylinder %d)" % [reads("PART_BOX") - box_before, reads("PART_CYL") - cyl_before], reads("PART_BOX") == box_before + 2 and reads("PART_CYL") == cyl_before + 1)

	# --- 5. C9-4
	world.set_query(":sketches")
	await frames(3)
	check("5. C9-4: :sketches on the PARTS tab says why it finds nothing (%s)" % world._query_hint.text, world._query_hint.text.contains(":sketches finds sketches on the BUILD tab"))
	world.clear_query()
	await ensure_open(tree, ["s1"])
	await ensure_open(tree, ["s1", "occ_box"])
	await ensure_open(tree, ["s1", "occ_cyl"])
	await until(func() -> bool: return feature_labels(tree).size() >= 5)
	select_feature(tree, "s1/occ_box#feature:f2")
	await frames(2)
	var table_button: Button
	for b in tree._bar_buttons.get_children():
		if (b as Button).text == "Table":
			table_button = b
	# the selection moves to the cylinder's feature without the bar being rebuilt: the press must act on the selection of the moment
	var key := "s1/occ_cyl#feature:c2"
	var info := {}
	for d in tree._descs:
		if str(d["kind"]) == "feature" and str(d["srow"]["key"]) == key:
			info = d["info"]
	tree._feature_sel = {"key": key, "owner_key": info["owner_key"], "part_id": info["part_id"], "id": info["id"], "type": info["type"], "label": "Revolve 1"}
	table_button.pressed.emit()
	await frames(3)
	check("5. C9-4: the Table button acts on the feature selected NOW (the cylinder's), not the one the bar was built for (seated %s)" % str(table.seated), table.seated == cyl and str(tree._pending_feature.get("part_id", "")) == "PART_CYL")
	table.return_part()
	await frames(2)
	tree._feature_sel = {}
	var seated_before = table.seated
	tree._press_feature_action("table")
	await frames(2)
	check("5. ...and with nothing selected a late press does nothing", table.seated == seated_before)
	quit()
