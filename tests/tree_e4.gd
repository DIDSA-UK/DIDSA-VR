extends SceneTree
## Tree E4 (VR on vectors v6): rows named by their file first with the Part's name in round brackets, the root "Rover (Part 1)", and an Origin folder with the three default
## planes under every part row (spec 3, 7 and 13), in the World tree and the design table's PARTS tab (the Room scope is the same component: tests/tree_c7.gd opens it). Full scene
## (main.tscn) against a small fake backend (the tree call and GET /parts/{id}/features).
##   1. names: a Part saved as top.didsa and named "Mount plate" reads "top (Mount plate)"; one whose name is its file's reads the file alone; placed twice "<1>" / "<2>" after
##      the bracket; the root of Rover.didsa reads "Rover (Part 1)"
##   2. a part row with NO features opens (it has a chevron) to its Origin folder and nothing else: no features are read for it; the Origin opens to its 7 items (point, three axes, three planes; the view draws all of them with the row kind "plane")
##   3. a part row with features lists its Origin first, then its features
##   4. the planes away from the table's part are read-only: pressing one selects nothing and the bar offers nothing; the Origin's key is an open key the view keeps
##   5. the same in the Table tree (PARTS tab)
## NOT covered: the headset (how the Origin reads at arm's length, a real laser press); a live backend; the Room scope (the same component; see tests/tree_c7.gd).
## Run: "$GODOT" --headless --path . --script res://tests/tree_e4.gd  (see tests/README.md)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")

var main
var calls: Array = []


const ORIGIN_KINDS: Array = ["plane", "plane", "plane", "plane", "plane", "plane", "plane"] ## v7: Origin point, X / Y / Z axis, XY / XZ / YZ plane all draw as "plane" rows
const ORIGIN_LABELS: Array = ["Origin point", "X axis", "Y axis", "Z axis", "XY plane", "XZ plane", "YZ plane"]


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


func node(id: String, part: String, part_name: String, file, features: int) -> Dictionary:
	return {
		"occurrence_id": id, "path": [id], "external_ref": file, "ref_part_id": part, "resolved_part_id": part, "part_name": part_name, "name_override": null,
		"kind": "part", "fixed": false, "hidden": false, "suppressed": false, "color": null, "constraint": null,
		"feature_count": features, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": null, "patterns": null, "problems": null, "children": [],
	}


func tree_answer(with_status: bool) -> Dictionary:
	var children := [
		node("occ_bare", "PART_BARE", "bare", "parts/bare.didsa", 0), # (a new component: its name is its file's, no features)
		node("occ_top", "PART_TOP", "Mount plate", "parts/top.didsa", 1),
		node("occ_pin1", "PART_PIN", "Pin", "pin.didsa", 0),
		node("occ_pin2", "PART_PIN", "Pin", "pin.didsa", 0),
	]
	return {
		"part_id": "R", "part_name": "Part 1", "kind": "assembly", "feature_count": 0, "status_included": with_status,
		"mates": {"count": 0, "suppressed": 0, "broken": 0, "near": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0},
		"problems": {"missing": 0, "cycles": 0, "broken": 0, "over_constrained": 0, "near": 0},
		"children": children, "truncated": false, "node_count": 5, "max_depth": 32, "max_nodes": 10000,
		"truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
	}


func answer(method: int, path: String, _body) -> Dictionary:
	calls.append(path)
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/R/assembly-tree"):
		return {"ok": true, "json": tree_answer(path.contains("status=true")), "error": ""}
	if method == HTTPClient.METHOD_GET and path == "/parts/PART_TOP/features":
		return {"ok": true, "json": [{"id": "t1", "type": "sketch"}], "error": ""}
	return {"ok": false, "json": null, "code": 404, "detail": "Not Found", "error": "404"}


func kinds_under(win, owner_row_id: String) -> Array:
	## The kinds of the descs listed after a part row (up to the next row of the same depth or less).
	var out: Array = []
	var inside := false
	var depth := -1
	for d in win._descs:
		if str(d["kind"]) == "row":
			var here := int(d["depth"])
			if inside and here <= depth:
				break
			if str((d["row"] as Dictionary).get("id", "")) == owner_row_id:
				inside = true
				depth = here
				continue
		elif inside:
			out.append(str(d["kind"]))
	return out


func labels_of(win, kind: String) -> Array:
	return win._descs.filter(func(d): return str(d["kind"]) == kind).map(func(d): return str(d["srow"]["label"]))


func row_chevron(win, row_id: String) -> bool:
	for d in win._descs:
		if str(d["kind"]) == "row" and str((d["row"] as Dictionary).get("id", "")) == row_id:
			return bool(d["expandable"])
	return false


func open_row(win, path: Array) -> void:
	win._open_touched = true
	await win._expand_row(Model.find_row(win._tree, path))
	win._store_open_keys()


func open_origin(win, owner_key: String) -> void:
	for d in win._descs:
		if str(d["kind"]) == "origin" and str(d["srow"]["key"]) == owner_key + "#origin":
			win._open_touched = true
			win._toggle_ufolder(str(d["srow"]["key"]))
			return


func run_tree(win, label: String) -> void:
	var tag := "(%s) " % label
	var loaded: bool = await until(func() -> bool: return win._endpoint_active() and win._tree.size() > 0 and not win._stale)
	await frames(2)
	check(tag + "setup: the tree has loaded", loaded)

	# --- 1. names
	var names: Array = win._descs.filter(func(d): return str(d["kind"]) == "row").map(func(d): return str((d["row"] as Dictionary).get("name", "")))
	check(tag + "1. a Part named Mount plate saved as top.didsa reads 'top (Mount plate)'; a Part named as its file reads the file alone; placed twice, '<1>' and '<2>' after the name (%s)" % str(names),
		names.has("top (Mount plate)") and names.has("bare") and names.has("pin <1>") and names.has("pin <2>"))

	# --- 2. no features: opens to Origin
	check(tag + "2. a part with no features has a chevron", row_chevron(win, "occ_bare"))
	var before := calls.size()
	await open_row(win, ["occ_bare"])
	await frames(2)
	check(tag + "2. opened, it lists its Origin folder (closed) and nothing else (%s)" % str(kinds_under(win, "occ_bare")), kinds_under(win, "occ_bare") == ["origin"])
	open_origin(win, "occ_bare")
	await frames(2)
	check(tag + "2. the Origin opens to its 7 items: point, X / Y / Z axis, XY / XZ / YZ plane (%s)" % str(labels_of(win, "plane")), kinds_under(win, "occ_bare") == ["origin"] + ORIGIN_KINDS and labels_of(win, "plane") == ORIGIN_LABELS)
	check(tag + "2. ...and no feature list was read for it", not calls.slice(before).any(func(c): return str(c).contains("/features")))
	var plane_depths: Array = win._descs.filter(func(d): return str(d["kind"]) == "plane").map(func(d): return int(d["srow"]["depth"]))
	var origin_depth: int = int(win._descs.filter(func(d): return str(d["kind"]) == "origin")[0]["srow"]["depth"])
	check(tag + "2. ...one level under the Origin (%s under %d)" % [str(plane_depths), origin_depth], plane_depths == [origin_depth + 1, origin_depth + 1, origin_depth + 1, origin_depth + 1, origin_depth + 1, origin_depth + 1, origin_depth + 1])

	# --- 4. read-only
	var plane_desc: Dictionary = win._descs.filter(func(d): return str(d["kind"]) == "plane")[0]
	var sel_before: Array = win._selected.duplicate()
	var has_before: bool = win._has_selected
	var pressed := 0
	for i in win._pool.size():
		if win._pool[i].get_meta("desc", {}) == plane_desc:
			(win._pool[i].get_child(2) as Button).pressed.emit()
			pressed += 1
	await frames(1)
	check(tag + "4. (a drawn row control was pressed: %d)" % pressed, pressed == 1)
	check(tag + "4. pressing a default plane selects nothing (read-only): no occurrence, feature or item selection changes", win._selected == sel_before and win._has_selected == has_before and win._feature_sel.is_empty() and win._item_sel.is_empty())
	check(tag + "4. the Origin's key is an open key the view keeps (stored with its folders)", win._spec_open_keys().has("occ_bare#origin"))

	# --- 3. features: Origin first
	await open_row(win, ["occ_top"])
	var listed: bool = await until(func() -> bool: return kinds_under(win, "occ_top").has("feature"))
	check(tag + "3. a part with features lists its Origin first, then its features (%s)" % str(kinds_under(win, "occ_top")), listed and kinds_under(win, "occ_top") == ["origin", "feature"])

	# --- origin closes again, and a refresh keeps it
	await win._refresh_levels()
	await frames(2)
	check(tag + "4. a refresh keeps the Origin open", kinds_under(win, "occ_bare") == ["origin"] + ORIGIN_KINDS)
	open_origin(win, "occ_bare")
	await frames(2)
	check(tag + "4. pressing the Origin again closes it (the chevron toggles it)", kinds_under(win, "occ_bare") == ["origin"])


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = "user://Rover.didsa"
	main._settings.tree_open_docs = []
	var world = main._assembly_tree_window
	world.request_hook = Callable(self, "answer")
	world.backend_url = "http://example.invalid"
	world.api_key = "k"
	world.mark_stale()
	world.open()
	await run_tree(world, "World")
	check("1. the root of Rover.didsa (a Part named Part 1) reads 'Rover (Part 1)'", str(world._tree[0]["name"]) == "Rover (Part 1)")

	var table = main.design_table
	var parts = table.tree
	parts.request_hook = Callable(self, "answer")
	parts.backend_url = "http://example.invalid"
	parts.api_key = "k"
	parts.mark_stale()
	parts.open()
	await run_tree(parts, "Table PARTS")
	quit(0)
