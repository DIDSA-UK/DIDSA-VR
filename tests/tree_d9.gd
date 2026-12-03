extends SceneTree
## Tree D9 (docs/assembly-tree-overhaul-scope.md 14.6, on main in DIDSA-CAD): vectors v5, user folders (spec 15) in the World and Table PARTS trees, and what the bar does with them.
##   1. pure: the folder rules the vectors do not spell out (an id the answer lists twice or not at all, a group that does not span a folder's edge, a folder in a room), the bar row's
##      actions, the bar's place in the rows, and CadApi's `insert_before` (which calls take it, the query, only when /health lists it, not on the job routes)
##   2. the World tree: a folder is listed where its first member is, opens to its members, its bar is Rename and Delete; Move to folder into a folder, out of one (No folder), New
##      folder (with the member in it, and empty from an assembly row's bar); Rename; Delete (members back); each one undo step (and a redo); an undo of a delete puts the folder back
##   3. a delete's undo carries the occurrence's folder and the sibling that followed it; folder keys are open keys; `:errors` finds a broken part inside a collapsed folder
##   4. the Table PARTS tab lists and opens the same folder
## NOT covered: the headset; a Room tree (its scope and view are the same code, its walkers are checked in 1; no room is built here); the real backend (the answers are the test's: spec 15's
## rules are the backend's own tests). Run: "$GODOT" --headless --path . --script res://tests/tree_d9.gd  (see tests/README.md)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const CadApi := preload("res://scripts/design_table/cad_api.gd")
const RoomEdit := preload("res://scripts/room/room_edit.gd")

var main
var world
var folders: Array = []
var broken_hub := false
var log: Array = []


class StubApi extends "res://scripts/design_table/cad_api.gd":
	var seen: Array = []
	var api_features: Array = ["feature.insert_before"]
	func _send(method: int, path: String, _body, _want_bytes: bool = false) -> Dictionary:
		seen.append(path)
		if path == "/health":
			return {"ok": true, "code": 200, "json": {"api_features": api_features}, "bytes": PackedByteArray(), "error": ""}
		return {"ok": true, "code": 200, "json": {}, "bytes": PackedByteArray(), "error": ""}
	func is_configured() -> bool:
		return true


class SlowApi extends StubApi:
	func _send(method: int, path: String, body, want_bytes: bool = false) -> Dictionary:
		if path == "/health":
			await Engine.get_main_loop().process_frame
			await Engine.get_main_loop().process_frame
		return await super._send(method, path, body, want_bytes)


class RestoreApi extends RefCounted:
	var bodies: Array = []
	func request(_method: int, _path: String, body = null) -> Dictionary:
		bodies.append(body.duplicate())
		if body.has("folder_id") and body["folder_id"] != "f9":
			return {"ok": false, "error": "404"}
		return {"ok": true, "error": ""}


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


func part(id: String, part_id: String, name: String, broken: int = 0) -> Dictionary:
	return {
		"occurrence_id": id, "path": [id], "external_ref": null, "ref_part_id": part_id, "resolved_part_id": part_id, "part_name": name, "name_override": null,
		"kind": "part", "fixed": false, "hidden": false, "suppressed": false, "color": null,
		"constraint": {"status": "under_constrained", "dof": 1, "broken_mates": broken, "near_mates": 0, "rigid_set": null} if true else null,
		"feature_count": 0, "placements": 1, "cycle": false, "truncated": false, "status_failed": false, "mates": null, "patterns": null, "problems": null, "children": [], "folders": [],
	}


func tree_answer(with_status: bool) -> Dictionary:
	return {
		"part_id": "R", "part_name": "Rig", "kind": "assembly", "feature_count": 0, "status_included": with_status,
		"mates": {"count": 0, "suppressed": 0, "broken": 0, "near": 0, "held": 0, "lost": 0}, "patterns": {"count": 0, "suppressed": 0},
		"problems": {"missing": 0, "cycles": 0, "broken": 1 if broken_hub else 0, "over_constrained": 0, "near": 0},
		"children": [part("s1", "WHEEL", "Wheel"), part("s2", "AXLE", "Axle"), part("s3", "HUB", "Hub", 1 if broken_hub else 0)],
		"folders": folders.duplicate(true), "truncated": false, "node_count": 4, "max_depth": 32, "max_nodes": 10000,
		"truncated_depth": false, "truncated_nodes": false, "status_failed": false, "status_incomplete": false,
	}


var next_folder := 2
const ORDER := ["s1", "s2", "s3"]


func in_part_order(ids: Array) -> Array:
	return ORDER.filter(func(o): return ids.has(o))


func answer(method: int, path: String, body) -> Dictionary:
	if method == HTTPClient.METHOD_GET and path.begins_with("/parts/R/assembly-tree"):
		return {"ok": true, "json": tree_answer(path.contains("status=true")), "error": ""}
	if path == "/parts/R/tree-folders" and method == HTTPClient.METHOD_POST:
		log.append("POST %s %s" % [path, JSON.stringify(body)])
		var f := {"id": "f%d" % next_folder, "name": str(body["name"]), "occurrence_ids": in_part_order(body.get("occurrence_ids", []))}
		next_folder += 1
		for other in folders:
			other["occurrence_ids"] = (other["occurrence_ids"] as Array).filter(func(o): return not f["occurrence_ids"].has(o))
		folders.append(f)
		return {"ok": true, "json": f.duplicate(true), "code": 201, "error": ""}
	if path.begins_with("/parts/R/tree-folders/"):
		log.append("%s %s %s" % [{HTTPClient.METHOD_PATCH: "PATCH", HTTPClient.METHOD_DELETE: "DELETE"}.get(method, str(method)), path, JSON.stringify(body)])
		var id := path.trim_prefix("/parts/R/tree-folders/")
		var at := -1
		for i in folders.size():
			if folders[i]["id"] == id:
				at = i
		if at < 0:
			return {"ok": false, "json": null, "code": 404, "detail": "folder_not_found", "error": "404"}
		if method == HTTPClient.METHOD_DELETE:
			folders.remove_at(at)
			return {"ok": true, "json": null, "code": 204, "error": ""}
		if body.has("name"):
			folders[at]["name"] = str(body["name"])
		if body.has("occurrence_ids"):
			var ids := in_part_order(body["occurrence_ids"])
			for other in folders:
				other["occurrence_ids"] = (other["occurrence_ids"] as Array).filter(func(o): return not ids.has(o))
			folders[at]["occurrence_ids"] = ids
		return {"ok": true, "json": folders[at].duplicate(true), "code": 200, "error": ""}
	return {"ok": false, "json": null, "code": 404, "detail": "Not Found", "error": "404"}


func keys_of(win) -> Array:
	return win._descs.filter(func(d): return d.has("srow")).map(func(d): return str(d["srow"]["key"]))


func desc_of(win, key: String) -> Dictionary:
	for d in win._descs:
		if d.has("srow") and str(d["srow"]["key"]) == key:
			return d
	return {}


func row_keys(win) -> Array:
	## Every listed row's key in order, the occurrence rows' too (their descs carry the row, not a spec row).
	return win._descs.map(func(d): return str(d["srow"]["key"]) if d.has("srow") else Model.path_key((d["row"] as Dictionary).get("path", [])))


func bar_labels(win) -> Array:
	return win._bar_buttons.get_children().filter(func(b): return not b.is_queued_for_deletion()).map(func(b): return str(b.text))


func press_bar(win, label: String) -> void:
	for b in win._bar_buttons.get_children():
		if not b.is_queued_for_deletion() and str(b.text) == label:
			b.pressed.emit()
			return


func select_row(win, path: Array) -> void:
	win._clear_item_selection()
	win._selected = path
	win._has_selected = true
	win._rebuild_rows()


func folder_ids(id: String) -> Array:
	for f in folders:
		if f["id"] == id:
			return f["occurrence_ids"]
	return []


func settle(win) -> void:
	## The tree read that follows a folder call has landed.
	await frames(2)
	await until(func() -> bool: return JSON.stringify(win._resp.get("folders", [])) == JSON.stringify(folders), 4.0)
	await frames(2)


func _initialize() -> void:
	# --- 1. pure
	var node := {"children": [
		{"occurrence_id": "a", "path": ["a"], "resolved_part_id": "P", "part_name": "Bolt", "kind": "part"}, {"occurrence_id": "b", "path": ["b"], "resolved_part_id": "P", "part_name": "Bolt", "kind": "part"},
		{"occurrence_id": "c", "path": ["c"], "resolved_part_id": "P", "part_name": "Bolt", "kind": "part"}, {"occurrence_id": "d", "path": ["d"], "resolved_part_id": "P", "part_name": "Bolt", "kind": "part"},
		{"occurrence_id": "e", "path": ["e"], "resolved_part_id": "P", "part_name": "Bolt", "kind": "part"}, {"occurrence_id": "f", "path": ["f"], "resolved_part_id": "Q", "part_name": "Nut", "kind": "part"}],
		"folders": [{"id": "x", "name": "Fasteners", "occurrence_ids": ["a", "b", "zz", "c", "d"]}, {"id": "y", "name": "Again", "occurrence_ids": ["a", "f"]}, {"id": "z", "name": "Empty", "occurrence_ids": []}]}
	var fm := Model.folder_members(node)
	check("1. folder members: an id that names no child is skipped, one listed in two folders is in the first only, members in sibling order (%s)" % str(fm.map(func(m): return m["members"])), fm.map(func(m): return m["members"]) == [[0, 1, 2, 3], [5], []])
	var plan := Model.level_plan(node, true)
	check("1. the plan: Fasteners (4 Bolts: a group inside it, the 5th Bolt outside it is no group), then the loose Bolt e, then Again where its first member is, Empty last (%s)" % str(plan.map(func(e): return "folder" if e.has("folder") else ("group" if e["group"] else "row"))),
		plan.map(func(e): return "folder" if e.has("folder") else ("group" if e["group"] else "row")) == ["folder", "row", "folder", "folder"] and plan[0]["items"].size() == 1 and plan[0]["items"][0]["group"] and (plan[0]["items"][0]["members"] as Array).size() == 4)
	var rows: Array = Model.visible_rows({"part_id": "R", "part_name": "R", "kind": "assembly", "children": node["children"], "folders": node["folders"]}, ["#folder:x"], true, [])
	check("1. ...as rows: the folder (count 4), its group x4 at depth 2, e at depth 1; an open key on the empty folder is ignored (%s)" % str(rows.map(func(r): return r["key"])),
		rows.map(func(r): return r["key"]) == ["", "#folder:x", "#group:a", "e", "#folder:y", "#folder:z"] and rows[1]["count"] == 4 and rows[2]["depth"] == 2 and not rows[5]["expandable"])
	var live_part := {"key": "", "features": [{"id": "f1", "label": "Sketch 1", "type": "sketch"}, {"id": "f2", "label": "Extrude 1", "type": "extrude", "rolled_back": true}]}
	var bar_rows: Array = Model.visible_rows({"part_id": "P", "part_name": "P", "kind": "part", "children": []}, [], false, [], {}, {"live": live_part})
	check("1. the rollback bar sits before the first rolled-back feature (%s) and after the last when nothing is rolled back" % str(bar_rows.map(func(r): return r["key"])), bar_rows.map(func(r): return r["key"]).slice(-3) == ["#feature:f1", "#rollback", "#feature:f2"]
		and Model.visible_rows({"part_id": "P", "part_name": "P", "kind": "part", "children": []}, [], false, [], {}, {"live": {"key": "", "features": [{"id": "f1", "label": "S", "type": "sketch"}]}}).back()["kind"] == "rollback_bar"
		and bar_rows.filter(func(r): return r["kind"] == "rollback_bar")[0]["expandable"] == false)
	check("1. ...it is not listed while a filter is on", not Model.filtered_rows({"part_id": "P", "part_name": "P", "kind": "part", "children": []}, "extrude", [], false, [], {}, live_part)["rows"].any(func(r): return r["kind"] == "rollback_bar"))
	check("1. ...its actions: Roll forward, greyed with a reason while nothing is rolled back and on an old backend",
		Model.build_actions({"kind": "rollback_bar"}, {"filters_ok": true, "rolled": true}).map(func(a): return [a["id"], a["enabled"]]) == [["roll_forward", true]]
		and not Model.build_actions({"kind": "rollback_bar"}, {"filters_ok": true, "rolled": false})[0]["enabled"] and not Model.build_actions({"kind": "rollback_bar"}, {"filters_ok": false, "rolled": true})[0]["enabled"])
	var room_tree := {"part_id": "R", "part_name": "R", "kind": "assembly", "children": [
		{"occurrence_id": "k1", "path": ["k1"], "resolved_part_id": "K", "part_name": "Knob", "kind": "part", "children": []}, {"occurrence_id": "m1", "path": ["m1"], "resolved_part_id": "M", "part_name": "Mast", "kind": "part", "children": []}],
		"folders": [{"id": "g", "name": "Knobs", "occurrence_ids": ["k1"]}, {"id": "h", "name": "Masts", "occurrence_ids": ["m1"]}]}
	var inside := Model.room_keys(room_tree, ["K"], {"#folder:g": true, "#folder:h": true}, true)
	check("1. a room's Part inside a folder: the folder is lit with it, the other folder is not, and a closed folder's member is not walked (%s)" % str(inside.keys()), inside.has("#folder:g") and inside.has("k1") and not inside.has("#folder:h") and not Model.room_keys(room_tree, ["K"], {}, true).has("k1"))
	var ways := Model.room_way_keys({"part_id": "R", "part_name": "R", "kind": "assembly", "folders": [{"id": "g", "name": "Parts", "occurrence_ids": ["w"]}], "children": [
		{"occurrence_id": "w", "path": ["w"], "resolved_part_id": "W", "kind": "assembly", "part_name": "W", "children": [{"occurrence_id": "k", "path": ["w", "k"], "resolved_part_id": "K", "part_name": "Knob", "kind": "part", "children": []}]}]}, ["K"], true)
	check("1. ...and a folder whose member holds the room's Part below it is on the way to it (%s)" % str(ways.keys()), ways.has("#folder:g") and ways.has("w"))

	check("1. insert_before: which calls take it (every create, its preview, the sketch, the single delete; not the cascade, a job, a GET or the mates)",
		CadApi.creates_feature(HTTPClient.METHOD_POST, "/document/parts/P/extrude-features") and CadApi.creates_feature(HTTPClient.METHOD_POST, "/document/parts/P/loft-features/coarse-preview?x=1")
		and CadApi.creates_feature(HTTPClient.METHOD_POST, "/document/parts/P/features/sketch") and CadApi.creates_feature(HTTPClient.METHOD_DELETE, "/document/parts/P/features/f9")
		and not CadApi.creates_feature(HTTPClient.METHOD_DELETE, "/document/parts/P/features/f9/cascade") and not CadApi.creates_feature(HTTPClient.METHOD_POST, "/document/parts/P/bevel-pair-features/jobs")
		and not CadApi.creates_feature(HTTPClient.METHOD_GET, "/document/parts/P/features") and not CadApi.creates_feature(HTTPClient.METHOD_POST, "/document/parts/P/mates") and not CadApi.creates_feature(HTTPClient.METHOD_PATCH, "/document/parts/P/extrude-features/f1"))
	check("1. ...the query joins an existing one", CadApi.with_insert_before("/a/b", "f 1") == "/a/b?insert_before=f%201" and CadApi.with_insert_before("/a/b?x=1", "f2") == "/a/b?x=1&insert_before=f2")
	var api := StubApi.new()
	root.add_child(api)
	var at := ["f2"]
	api.insert_before_provider = func() -> String: return at[0]
	await api.request(HTTPClient.METHOD_POST, "/document/parts/P/extrude-features", {})
	await api.request(HTTPClient.METHOD_POST, "/document/parts/P/extrude-features/coarse-preview", {})
	await api.request(HTTPClient.METHOD_POST, "/document/parts/P/mates", {})
	at[0] = ""
	await api.request(HTTPClient.METHOD_POST, "/document/parts/P/fillet-features", {})
	check("1. a create while rolled back is sent with insert_before=<the first rolled-back feature>, its preview too, a mate not, a create with nothing rolled back not, /health asked once (%s)" % str(api.seen),
		api.seen == ["/health", "/document/parts/P/extrude-features?insert_before=f2", "/document/parts/P/extrude-features/coarse-preview?insert_before=f2", "/document/parts/P/mates", "/document/parts/P/fillet-features"])
	var old := StubApi.new()
	old.api_features = []
	root.add_child(old)
	old.insert_before_provider = func() -> String: return "f2"
	await old.request(HTTPClient.METHOD_POST, "/document/parts/P/extrude-features", {})
	check("1. a backend whose /health does not list feature.insert_before is sent nothing extra (it would append, as before D9) (%s)" % str(old.seen), old.seen == ["/health", "/document/parts/P/extrude-features"])

	var slow := SlowApi.new()
	root.add_child(slow)
	slow.insert_before_provider = func() -> String: return "f2"
	var done := [0]
	var run := func(p: String) -> void:
		await slow.request(HTTPClient.METHOD_POST, p, {})
		done[0] += 1
	run.call("/document/parts/P/extrude-features")
	run.call("/document/parts/P/mates")
	for i in 20:
		await process_frame
	check("1. review: a create waiting on /health does not let a call asked after it overtake it (%s)" % str(slow.seen), done[0] == 2 and slow.seen == ["/health", "/document/parts/P/extrude-features?insert_before=f2", "/document/parts/P/mates"])
	slow.configure("http://x", "k")
	check("1. review: pointing the api at a backend forgets what the last one's /health said", slow._insert_ok == -1)
	var rapi := RestoreApi.new()
	var redit := RoomEdit.new(rapi)
	var rr: Dictionary = await redit.restore_occurrence("P", {"id": "o1", "folder_id": "f1", "before": "o2"})
	check("review: a restore whose folder or sibling is gone is asked again without them, so the part still comes back (%s)" % str(rapi.bodies), rr["ok"] and rapi.bodies.size() == 2 and rapi.bodies[1] == {"id": "o1"})

	# --- the scene
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main.get_node("XROrigin3D/XRCamera3D").position = Vector3(0, 1.6, 0)
	main._show_model(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"), "", 0.001)
	await process_frame
	main._resolved_part_id = "R"
	main._opened_native_path = "user://Rig_d9.didsa"
	main._settings.tree_open_docs = []
	folders = [{"id": "f1", "name": "Wheels", "occurrence_ids": ["s1", "s3"]}]
	world = main._assembly_tree_window
	world.request_hook = Callable(self, "answer")
	world.backend_url = "http://example.invalid"
	world.api_key = "k"
	world.name_hook = func(initial: String, _title: String) -> String: return "Axles" if initial == "Folder" else "Tyres"
	world.mark_stale()
	world.open()
	var loaded: bool = await until(func() -> bool: return world._endpoint_active() and world._tree.size() > 0 and not world._stale and bool(world._resp.get("status_included", false)))
	check("(setup) the World tree has loaded", loaded)
	await frames(2)

	# --- 2. the World tree
	check("2. the folder is listed where its first member is, closed; its members are not (%s)" % str(row_keys(world)), row_keys(world) == ["", "#folder:f1", "s2"] and desc_of(world, "#folder:f1")["kind"] == "ufolder" and int(desc_of(world, "#folder:f1")["srow"]["count"]) == 2 and not bool(desc_of(world, "#folder:f1")["srow"]["open"]))
	world._on_ufolder_pressed(desc_of(world, "#folder:f1"))
	await frames(2)
	check("2. pressing its name selects and opens it: the members at depth 2, then the loose Axle (%s)" % str(row_keys(world)), row_keys(world) == ["", "#folder:f1", "s1", "s3", "s2"] and bool(desc_of(world, "#folder:f1")["srow"]["open"]))
	check("2. ...its bar is Rename and Delete, and says its parts stay (%s)" % world._bar_hint.text, bar_labels(world) == ["Rename", "Delete"] and world._bar_hint.text.contains("Wheels") and world._bar_hint.text.contains("2 parts") and world._bar_hint.text.contains("keeps the parts"))
	check("2. ...an open folder is an open key, stored with the document's rows", world._spec_open_keys().has("#folder:f1") and Model.restore_open_keys(world._resp, ["#folder:f1", "#folder:gone", "s9"]) == ["#folder:f1"])

	# Move to folder: Axle into Wheels
	select_row(world, ["s2"])
	check("2. an occurrence's bar offers Move to folder (before Delete); the root's and an assembly's also New folder (%s)" % str(bar_labels(world)), bar_labels(world).has("Move to folder") and bar_labels(world).back() == "Delete" and not bar_labels(world).has("New folder"))
	press_bar(world, "Move to folder")
	await frames(1)
	check("2. ...which lists the level's folders, New folder... and Cancel (%s)" % str(bar_labels(world)), bar_labels(world) == ["Wheels", "New folder...", "Cancel"])
	press_bar(world, "Cancel")
	await frames(1)
	check("2. ...Cancel goes back to the row's bar", bar_labels(world).has("Move to folder") and world._move_pick.is_empty())
	press_bar(world, "Move to folder")
	await frames(1)
	press_bar(world, "Wheels")
	await until(func() -> bool: return folder_ids("f1") == ["s1", "s2", "s3"])
	await settle(world)
	check("2. Move to folder: one PATCH with the whole member list (%s)" % str(log.back()), log.back() == 'PATCH /parts/R/tree-folders/f1 {"occurrence_ids":["s1","s3","s2"]}' and folder_ids("f1") == ["s1", "s2", "s3"])
	await until(func() -> bool: return row_keys(world) == ["", "#folder:f1", "s1", "s2", "s3"])
	check("2. ...the next tree read lists Axle inside the folder (%s)" % str(row_keys(world)), row_keys(world) == ["", "#folder:f1", "s1", "s2", "s3"])
	check("2. ...and it is one undo step", main.command_stack.undo_label() == "move Axle to a folder")
	main.command_stack.undo()
	await until(func() -> bool: return folder_ids("f1") == ["s1", "s3"])
	check("2. ...undone: the folder is as it was (%s)" % str(folders), folder_ids("f1") == ["s1", "s3"])
	main.command_stack.redo()
	await until(func() -> bool: return folder_ids("f1") == ["s1", "s2", "s3"])
	check("2. ...and redone", folder_ids("f1") == ["s1", "s2", "s3"])
	main.command_stack.undo()
	await until(func() -> bool: return folder_ids("f1") == ["s1", "s3"])
	await settle(world)

	# No folder: Wheel out of Wheels
	select_row(world, ["s1"])
	press_bar(world, "Move to folder")
	await frames(1)
	check("2. a member's choices end with No folder (%s)" % str(bar_labels(world)), bar_labels(world) == ["New folder...", "No folder", "Cancel"])
	press_bar(world, "No folder")
	await until(func() -> bool: return folder_ids("f1") == ["s3"])
	check("2. No folder: the PATCH keeps the others (%s)" % str(log.back()), log.back() == 'PATCH /parts/R/tree-folders/f1 {"occurrence_ids":["s3"]}')
	main.command_stack.undo()
	await until(func() -> bool: return folder_ids("f1") == ["s1", "s3"])
	check("2. ...undone: back in its folder", folder_ids("f1") == ["s1", "s3"])
	await settle(world)

	# New folder with the member in it, undo, redo (the new id)
	var made: String = await world._create_folder("R", "Axles", ["s2"])
	check("2. New folder: a POST with the name and the member (%s)" % str(log.back()), made == "f2" and log.back() == 'POST /parts/R/tree-folders {"name":"Axles","occurrence_ids":["s2"]}' and folder_ids("f2") == ["s2"])
	check("2. ...one undo step", main.command_stack.undo_label() == "new folder Axles")
	main.command_stack.undo()
	await until(func() -> bool: return not folders.any(func(f): return f["id"] == "f2"))
	check("2. ...undone: the folder is deleted (%s)" % str(log.back()), log.back().begins_with("DELETE /parts/R/tree-folders/f2") and folders.size() == 1)
	main.command_stack.redo()
	await until(func() -> bool: return folders.size() == 2)
	check("2. ...redone: made again under a new id, which the older steps follow (%s)" % str(world._folder_ids), folders[1]["id"] == "f3" and world._fid("f2") == "f3" and folder_ids("f3") == ["s2"])
	main.command_stack.undo()
	await until(func() -> bool: return folders.size() == 1)
	var from_f1: String = await world._create_folder("R", "Solo", ["s1"], "f1", ["s1", "s3"])
	check("2. review: New folder from a member of another folder takes it out of that one (%s)" % str(folders.map(func(f): return f["occurrence_ids"])), from_f1 != "" and folder_ids("f1") == ["s3"])
	var f1: Dictionary = folders.filter(func(f): return f["id"] == "f1")[0]
	f1["occurrence_ids"] = ["s3", "s2"] # (someone adds Axle to Wheels meanwhile)
	world.mark_stale()
	world.open()
	await settle(world)
	main.command_stack.undo()
	await until(func() -> bool: return folder_ids("f1") == ["s1", "s2", "s3"])
	check("2. review: ...and its undo puts the part back in the folder it came from, not loose, and keeps what was added meanwhile (%s)" % str(folder_ids("f1")), folder_ids("f1") == ["s1", "s2", "s3"])
	await until(func() -> bool: return folders.size() == 1)
	await settle(world)

	# New folder from the root row's bar (empty), and Rename
	select_row(world, [])
	check("2. the root row's bar offers New folder (%s)" % str(bar_labels(world)), bar_labels(world).has("New folder") and not bar_labels(world).has("Move to folder"))
	press_bar(world, "New folder")
	await until(func() -> bool: return folders.size() == 2)
	check("2. ...an empty folder named by the keyboard (%s)" % str(log.back()), log.back() == 'POST /parts/R/tree-folders {"name":"Axles","occurrence_ids":[]}' and folders[1]["occurrence_ids"] == [])
	await settle(world)
	check("2. ...listed after the loose children (%s)" % str(row_keys(world)), row_keys(world).back() == "#folder:%s" % folders[1]["id"] and not bool(desc_of(world, "#folder:%s" % folders[1]["id"])["srow"]["expandable"]))
	world._on_ufolder_pressed(desc_of(world, "#folder:f1"))
	await frames(2)
	world._on_ufolder_action("rename_folder")
	await until(func() -> bool: return folders[0]["name"] == "Tyres")
	check("2. Rename: a PATCH with the new name (%s); undo puts the old one back" % str(log.back()), log.back() == 'PATCH /parts/R/tree-folders/f1 {"name":"Tyres"}')
	main.command_stack.undo()
	await until(func() -> bool: return folders[0]["name"] == "Wheels")
	check("2. ...undone: Wheels", folders[0]["name"] == "Wheels")
	await settle(world)

	# Delete: members stay; undo makes it again with them
	world._ufolder_sel = {}
	world._on_ufolder_pressed(desc_of(world, "#folder:f1"))
	await frames(2)
	if not bool(desc_of(world, "#folder:f1")["srow"]["open"]):
		world._on_ufolder_pressed(desc_of(world, "#folder:f1")) # (pressed twice: the first closed it)
	var before_ids := folder_ids("f1").duplicate()
	press_bar(world, "Delete")
	await until(func() -> bool: return not folders.any(func(f): return f["id"] == "f1"))
	await settle(world)
	check("2. Delete: the folder is gone and the members are still listed in the level (%s)" % str(row_keys(world)), row_keys(world).has("s1") and row_keys(world).has("s3") and not row_keys(world).has("#folder:f1") and world._ufolder_sel.is_empty())
	main.command_stack.undo()
	await until(func() -> bool: return folders.any(func(f): return f["name"] == "Wheels"))
	var back: Dictionary = folders.filter(func(f): return f["name"] == "Wheels")[0]
	check("2. ...undone: a POST makes the folder again with its name and its members (%s)" % str(log.slice(-1)), back["occurrence_ids"] == before_ids and str(log[-1]).contains('"name":"Wheels"') and world._fid("f1") == back["id"])
	await settle(world)

	# --- 3. a delete's undo carries its folder and place; :errors finds a broken part in a collapsed folder
	var place: Dictionary = world._occurrence_place(Model.find_row(world._tree, ["s1"]))
	check("3. a delete's undo carries the occurrence's folder and the sibling that followed it (%s)" % str(place), place == {"before": "s2", "folder_id": back["id"]})
	check("3. ...a loose last occurrence carries neither", world._occurrence_place({"id": "s2", "path": ["s2"]}).get("before", "") == "s3" and world._occurrence_place(Model.find_row(world._tree, ["s3"])).get("before", "x") == "x")
	world._open_folders.clear()
	await world._reveal(["s1"], true)
	check("3. review: revealing a part inside a collapsed folder opens the folder (%s)" % str(world._open_folders), world._open_folders.has("#folder:%s" % back["id"]))
	broken_hub = true
	world._open_folders.clear()
	world.mark_stale()
	world.open()
	await until(func() -> bool: return world._endpoint_active() and not world._stale and bool(world._resp.get("status_included", false)))
	await frames(2)
	world.set_query(":errors")
	await frames(3)
	var listed := row_keys(world)
	check("3. :errors finds the broken Hub inside the collapsed folder: the folder is listed open with it, the Wheel is not (%s)" % str(listed), listed.has("s3") and listed.any(func(k): return str(k).begins_with("#folder:")) and not listed.has("s1"))
	world.clear_query()
	broken_hub = false
	world.collapse_all()
	await frames(2)
	check("3. Collapse all closes folders too", world._open_folders.is_empty())

	# --- 4. the Table PARTS tab
	var table = main.design_table
	var parts_tree = table.tree
	parts_tree.request_hook = Callable(self, "answer")
	parts_tree.backend_url = "http://example.invalid"
	parts_tree.api_key = "k"
	table.open()
	await until(func() -> bool: return parts_tree._endpoint_active())
	await frames(2)
	var key := "#folder:%s" % back["id"]
	check("4. the PARTS tab lists the folder too (%s)" % str(row_keys(parts_tree)), not desc_of(parts_tree, key).is_empty() and parts_tree.scope.kind == preload("res://scripts/tree/occurrence_tree_scope.gd").TABLE)
	parts_tree._on_ufolder_pressed(desc_of(parts_tree, key))
	await frames(2)
	check("4. ...and opens it to its members (%s)" % str(row_keys(parts_tree)), row_keys(parts_tree).slice(0, 5) == ["", key, "s1", "s2", "s3"] and parts_tree._bar_buttons.get_child_count() == 2)
	check("4. (wiring) the table's real CadApi asks its build tree for the insert point: none while nothing is rolled back", table.api.insert_before_provider.is_valid() and str(table.api.insert_before_provider.call()) == "")
	table.close()
	await frames(2)
	quit()
