extends SceneTree
## O5b (DIDSA-CAD docs/origin-scope.md section 10, owner decision D5): the Origin rows of the World tree are read-only EXCEPT while the Mates tool (a mate's side) or Measure picks.
##   1. neither tool on: pressing an Origin row selects nothing, sends nothing and says what would make it pickable
##   2. the Mates tool on: a row of any placed component's Origin is the next pick, with the row's own occurrence id (a point, an axis, a plane), and a second row of another
##      component completes the pair; the mate's body carries point_ref / axis_ref / plane_ref
##   3. Measure on: the same rows are its picks (`origin_item`); Measure with local_only keeps them closed
##   4. the tools off again: read-only again
##   5. the bar of a selected part row offers Mate to origin (enabled for a free top-level component, greyed with the reason for a grounded one)
## Full scene (main.tscn) against a small fake backend (the tree call). NOT covered: the laser pressing a row on a headset, the live backend (tests/e2e_origin_mate.gd).
## Run: "$GODOT" --headless --path . --script res://tests/origin_tree_picks.gd  (see tests/README.md)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")

var main
var calls: Array = []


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


func press_item(win, owner_key: String, item_key: String) -> bool:
	## Presses the drawn row of an Origin item (`owner#axis:x`): the control the hand's laser would press.
	var key := owner_key + "#" + item_key
	for i in win._pool.size():
		var d: Dictionary = win._pool[i].get_meta("desc", {})
		if not d.is_empty() and str(d.get("kind", "")) == "plane" and str(d["srow"]["key"]) == key and win._pool[i].visible:
			(win._pool[i].get_child(2) as Button).pressed.emit()
			return true
	return false


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = "user://Rover.didsa"
	main._settings.tree_open_docs = []
	var win = main._assembly_tree_window
	win.request_hook = Callable(self, "answer")
	win.backend_url = "http://example.invalid"
	win.api_key = "k"
	win.mark_stale()
	win.open()
	var loaded: bool = await until(func() -> bool: return win._endpoint_active() and win._tree.size() > 0 and not win._stale)
	await frames(2)
	check("setup: the tree has loaded", loaded)
	await open_row(win, ["occ_bare"])
	await open_row(win, ["occ_pin1"])
	await frames(2)
	open_origin(win, "occ_bare")
	open_origin(win, "occ_pin1")
	await frames(2)

	var mates = main._mates_tool
	var measure = main._measure_tool
	mates.request_hook = func(_m: int, path: String, _b) -> Dictionary:
		return {"ok": true, "code": 200, "json": {"converged": true} if path.contains("preview") else {}, "error": ""}
	mates.backend_url = "http://example.invalid"

	# --- 1. neither tool on
	check("1. neither the Mates tool nor Measure is picking", not bool(mates.active) and not bool(measure.active) and win.origin_pick_tool() == null)
	var pressed := press_item(win, "occ_bare", "axis:x")
	await frames(1)
	check("1. the X axis row is drawn and was pressed: it picks nothing (read-only), saying what would make it pickable", pressed and mates.picked_origins().is_empty() and measure.picked_origins().is_empty() and str(win._status_label.text).contains("Mates tool"))

	# --- 2. the Mates tool
	mates.set_active(true)
	check("2. with the Mates tool on, it is the tool the rows are picked for", win.origin_pick_tool() == mates)
	check("2. the X axis row of one component is a pick, with its own occurrence id", press_item(win, "occ_bare", "axis:x") and mates.picked_origins().size() == 1 and mates.picked_origins()[0]["occurrence_id"] == "occ_bare" and mates.picked_origins()[0]["item"] == "x")
	var second := press_item(win, "occ_pin1", "point:origin")
	check("2. a row of another component completes the pair (%s, %s)" % [str(second), mates.status_text()], second and mates.picked_origins().size() == 2 and mates.picked_origins()[1]["occurrence_id"] == "occ_pin1")
	var refs: Array = mates.build_create_payload()["references"]
	check("2. the mate's body: axis_ref {fixed_axis x} and point_ref {fixed_point origin}, with the two occurrence ids (the tree's root part is the owner)", refs == [{"occurrence_id": "occ_bare", "axis_ref": {"fixed_axis": "x"}}, {"occurrence_id": "occ_pin1", "point_ref": {"fixed_point": "origin"}}])
	mates.clear_picks()
	check("2. an Origin plane row and a point row are picks too: plane_ref {fixed_plane XY}, point_ref {fixed_point origin}", press_item(win, "occ_bare", "plane:xy") and press_item(win, "occ_pin1", "point:origin")
		and (mates.build_create_payload()["references"] as Array) == [{"occurrence_id": "occ_bare", "plane_ref": {"fixed_plane": "XY"}}, {"occurrence_id": "occ_pin1", "point_ref": {"fixed_point": "origin"}}])
	mates.clear_picks()
	mates.set_active(false)

	# --- 3. Measure
	measure.set_active(true)
	check("3. with Measure on, it is the tool the rows are picked for", win.origin_pick_tool() == measure)
	press_item(win, "occ_bare", "plane:xz")
	await frames(2)
	check("3. a row is a Measure pick with origin_item (not a subshape_ref)", measure.picked_origins().size() == 1 and measure.picked_origins()[0]["item"] == "XZ" and measure.picked_origins()[0]["occurrence_id"] == "occ_bare")
	measure.clear_picks()
	measure.local_only = true
	check("3. Measure on a local-only document (no backend to ask) keeps the rows closed", win.origin_pick_tool() == null)
	measure.local_only = false
	measure.set_active(false)

	# --- 4. off again
	check("4. both tools off again: read-only again", win.origin_pick_tool() == null and press_item(win, "occ_bare", "axis:y") and mates.picked_origins().is_empty() and measure.picked_origins().is_empty())

	# --- 5. Mate to origin on the bar
	var rows: Array = win._tree[0]["children"]
	var free_row: Dictionary = Model.find_row(rows, ["occ_bare"])
	var ok_action := Model.actions_for(free_row, {"has_nodes": true, "relaxed": false}).filter(func(a): return a["id"] == "mate_origin")
	var fixed_row: Dictionary = free_row.duplicate()
	fixed_row["fixed"] = true
	var fixed_action := Model.actions_for(fixed_row, {"has_nodes": true, "relaxed": false}).filter(func(a): return a["id"] == "mate_origin")
	var nested_action := Model.actions_for({"id": "k", "path": ["a", "k"], "fixed": false}, {"has_nodes": true}).filter(func(a): return a["id"] == "mate_origin")
	check("5. Mate to origin is on the bar of a free top-level component, enabled", ok_action.size() == 1 and ok_action[0]["enabled"] and ok_action[0]["label"] == "Mate to origin")
	check("5. ...greyed with 'Float it first' for a grounded one (D1: the first component stays grounded), and for a nested one with its reason", fixed_action[0]["enabled"] == false and str(fixed_action[0]["why"]).contains("Float it first") and nested_action[0]["enabled"] == false and str(nested_action[0]["why"]).contains("sub-assembly"))
	# --- the bar itself: the World tree's has the button, another scope's (the table's PARTS tab, a room's tree: no room for another label) does not
	win._selected = ["occ_bare"]
	win._has_selected = true
	win._rebuild_rows()
	var world_texts: Array = win._bar_buttons.get_children().map(func(b) -> String: return (b as Button).text)
	win.scope.kind = "table"
	win._rebuild_rows()
	var table_texts: Array = win._bar_buttons.get_children().map(func(b) -> String: return (b as Button).text)
	win.scope.kind = "world"
	win._rebuild_rows()
	check("5. the World tree's bar has a Mate to origin button, after Frame (%s)" % str(world_texts), world_texts.has("Mate to origin") and world_texts.find("Mate to origin") == world_texts.find("Frame") + 1)
	check("5. ...a scope that is not the World's has none (the table's PARTS bar and a room's have no room for another label)", not table_texts.has("Mate to origin") and table_texts.has("Frame"))

	# --- ...and pressing it makes the call
	var posted: Array = []
	mates.request_hook = func(method: int, path: String, _b) -> Dictionary:
		posted.append("%d %s" % [method, path])
		if path.ends_with("/mate-to-origin"):
			return {"ok": true, "code": 201, "json": [{"id": "a"}, {"id": "b"}, {"id": "c"}], "error": ""}
		return {"ok": true, "code": 200, "json": [] if method == HTTPClient.METHOD_GET else {}, "error": ""}
	await win._on_bar_action("mate_origin", free_row, {})
	check("5. pressing Mate to origin posts to the occurrence's mate-to-origin route, and the bar says it is done (%s)" % str(posted), posted.any(func(c): return str(c) == "%d /parts/R/occurrences/occ_bare/mate-to-origin" % HTTPClient.METHOD_POST) and str(win._status_label.text).contains("mated to the origin"))
	posted.clear()
	mates._current_owner_part_id = "R"
	mates.occurrences = {"occ_bare": {"fixed": true}} # (the mates tool's own state: this component is grounded)
	await win._on_bar_action("mate_origin", fixed_row, {})
	check("5. ...a grounded one posts nothing and the bar says why", posted.is_empty() and str(win._status_label.text).contains("Float it first"))

	# --- 6. O7: a backend whose /health does not list `origin.mates` (an older one) is not offered the button (the tree window asks for itself, at the server's root)
	var asked: Array = []
	var health := {"answer": {"ok": true, "code": 200, "json": {"api_features": ["feature.insert_before", "origin.references"]}, "error": ""}}
	win.request_hook = func(method: int, path: String, _b) -> Dictionary:
		asked.append("%d %s" % [method, path])
		if path == "/health":
			return health["answer"]
		return {"ok": true, "code": 200, "json": [] if method == HTTPClient.METHOD_GET else {}, "error": ""}
	win.forget_backend_features()
	check("6. nothing is known about origin.mates before the bar asks (%d); the earlier 404 on /health had said nothing" % win.origin_mates_known(), win.origin_mates_known() == -1)
	win._rebuild_bar()
	await frames(3)
	var old_texts: Array = win._bar_buttons.get_children().map(func(b) -> String: return (b as Button).text)
	check("6. a /health without origin.mates: the World tree's bar has no Mate to origin, the rest of the bar stays (%s)" % str(old_texts), win.origin_mates_known() == 0 and not old_texts.has("Mate to origin") and old_texts.has("Frame") and old_texts.has("Isolate"))
	win._rebuild_bar()
	await frames(2)
	check("6. ...asked once, and remembered (%s)" % str(asked), asked.count("%d /health" % HTTPClient.METHOD_GET) == 1)
	# a backend that lists it: the button is back (asked again after configure_backend: another server)
	health["answer"] = {"ok": true, "code": 200, "json": {"api_features": ["origin.mates"]}, "error": ""}
	win.configure_backend("http://example.invalid", "k")
	win._rebuild_bar()
	await frames(3)
	var new_texts: Array = win._bar_buttons.get_children().map(func(b) -> String: return (b as Button).text)
	check("6. another server that lists origin.mates: the button is back (%s)" % str(new_texts), win.origin_mates_known() == 1 and new_texts.has("Mate to origin"))
	# an unanswered question (no network) hides nothing and is not remembered
	health["answer"] = {"ok": false, "code": 0, "json": null, "error": "network error"}
	win.forget_backend_features()
	win._rebuild_bar()
	await frames(3)
	var offline_texts: Array = win._bar_buttons.get_children().map(func(b) -> String: return (b as Button).text)
	check("6. a /health that cannot be reached hides nothing and keeps no answer (%s)" % str(offline_texts), win.origin_mates_known() == -1 and offline_texts.has("Mate to origin"))
	asked.clear()
	win._rebuild_bar()
	win._rebuild_bar()
	await frames(2)
	check("6. ...and a bar rebuilt on every selection does not send it again at once (%s)" % str(asked), asked.is_empty())
	win._origin_mates_retry_ms = 0 # (the wait is over: asked again, and now answered)
	health["answer"] = {"ok": true, "code": 200, "json": {"api_features": ["origin.mates"]}, "error": ""}
	win.request_hook = func(method: int, path: String, _b) -> Dictionary:
		asked.append("%d %s" % [method, path])
		return health["answer"] if path == "/health" else {"ok": true, "code": 200, "json": {}, "error": ""}
	win._rebuild_bar()
	await frames(2)
	check("6. ...but again when the wait is over, and it is then known (%d)" % win.origin_mates_known(), win.origin_mates_known() == 1 and asked.has("%d /health" % HTTPClient.METHOD_GET))
	# an answer still on its way from the old server is not taken for the new one's; the new one is asked
	var late := {"release": false, "calls": 0}
	win.request_hook = func(_m: int, path: String, _b) -> Dictionary:
		if path == "/health":
			late["calls"] += 1
			if late["calls"] == 1: # the OLD server: slow, and no origin.mates
				while not late["release"]:
					await win.get_tree().process_frame
				return {"ok": true, "code": 200, "json": {"api_features": []}, "error": ""}
			return {"ok": true, "code": 200, "json": {"api_features": ["origin.mates"]}, "error": ""} # the NEW one lists it
		return {"ok": true, "code": 200, "json": {}, "error": ""}
	win.forget_backend_features()
	win._rebuild_bar()
	await frames(2)
	win.configure_backend("http://example.invalid", "k") # another server meanwhile
	win._rebuild_bar()
	await frames(2)
	late["release"] = true
	await frames(4)
	var late_texts: Array = win._bar_buttons.get_children().map(func(b) -> String: return (b as Button).text)
	check("6. a /health answer from the server that was set aside is dropped, the new one is asked and its own answer kept (%d, %s)" % [win.origin_mates_known(), str(late_texts)], win.origin_mates_known() == 1 and late_texts.has("Mate to origin") and late["calls"] == 2)
	# the table's PARTS tab and a room's tree never ask (their bars have no such button)
	asked.clear()
	win.forget_backend_features()
	win.scope.kind = "table"
	win._rebuild_bar()
	await frames(2)
	win.scope.kind = "world"
	check("6. a scope that is not the World's does not ask (%s)" % str(asked), not asked.has("%d /health" % HTTPClient.METHOD_GET))
	quit(0)
